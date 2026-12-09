-- ============================================================================
-- Migration 706: System-Wide Security, RLS, Trigger & Index Hardening
-- Fixes:
--   1. Revokes schema CREATE and schema_migrations privileges from anon/authenticated
--   2. Drops remaining permissive USING(true)/WITH CHECK(true) policies missed
--      by mismatched DROP POLICY names in prior hardening migrations
--   3. Enforces tenant (school_id) isolation + role guards on sensitive tables
--      (e.g., question_bank correct_answer protection from students,
--       school_payment_configs, api_gateway_configs, audit_logs, iot_*, etc.)
--   4. Fixes broken rpc_get_user_notifications aggregate ordering
--   5. Sets explicit search_path on all SECURITY DEFINER functions in public
--   6. Adds missing school_id and HNSW vector index on knowledge_base
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Lock down public schema DDL & migration ledger from untrusted roles
-- ----------------------------------------------------------------------------
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
REVOKE CREATE ON SCHEMA public FROM anon;
REVOKE CREATE ON SCHEMA public FROM authenticated;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

DO $$
BEGIN
    IF to_regclass('public.schema_migrations') IS NOT NULL THEN
        REVOKE ALL ON TABLE public.schema_migrations FROM PUBLIC, anon, authenticated;
        GRANT ALL ON TABLE public.schema_migrations TO postgres, supabase_admin, service_role;
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 2. Service-role-only internal gateway & log tables
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    t TEXT;
    pol RECORD;
BEGIN
    FOREACH t IN ARRAY ARRAY['api_gateway_configs', 'api_request_logs'] LOOP
        IF to_regclass('public.' || t) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
            FOR pol IN
                SELECT policyname FROM pg_policies
                WHERE schemaname = 'public' AND tablename = t
                  AND roles::text NOT LIKE '%service_role%'
            LOOP
                EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', pol.policyname, t);
            END LOOP;
            EXECUTE format('DROP POLICY IF EXISTS "sr_only_%s" ON public.%I;', t, t);
            EXECUTE format('CREATE POLICY "sr_only_%s" ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);', t, t);
        END IF;
    END LOOP;
END $$;

-- ----------------------------------------------------------------------------
-- 3. Public catalog tables (read-only for authenticated/anon, write service_role)
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    pol RECORD;
BEGIN
    IF to_regclass('public.subscription_plans') IS NOT NULL THEN
        ALTER TABLE public.subscription_plans ENABLE ROW LEVEL SECURITY;
        FOR pol IN
            SELECT policyname FROM pg_policies
            WHERE schemaname = 'public' AND tablename = 'subscription_plans'
              AND roles::text NOT LIKE '%service_role%'
        LOOP
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.subscription_plans;', pol.policyname);
        END LOOP;
        DROP POLICY IF EXISTS "sr_full_subscription_plans" ON public.subscription_plans;
        CREATE POLICY "sr_full_subscription_plans" ON public.subscription_plans
            FOR ALL TO service_role USING (true) WITH CHECK (true);
        DROP POLICY IF EXISTS "public_read_subscription_plans" ON public.subscription_plans;
        CREATE POLICY "public_read_subscription_plans" ON public.subscription_plans
            FOR SELECT TO anon, authenticated USING (true);
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 4. Drop remaining USING(true)/WITH CHECK(true) policies on school_id tables
--    and replace with tenant-scoped authenticated policies + service_role full
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    t TEXT;
    pol RECORD;
    tenant_rw_tables TEXT[] := ARRAY[
        'audit_logs',
        'campus_iot_gateways',
        'course_chapters',
        'course_topics',
        'device_diagnostic_sessions',
        'device_health_rules',
        'device_health_snapshots',
        'device_recovery_operations',
        'employee_onboarding',
        'iot_certificates',
        'iot_discovered_devices',
        'iot_gateway_operations',
        'iot_integration_logs',
        'iot_integrations',
        'iot_protocols',
        'iot_webhooks',
        'it_support_tickets',
        'library_books',
        'live_class_attendance',
        'live_class_breakout_rooms',
        'live_class_chapters',
        'live_class_chats',
        'live_class_comments',
        'live_class_likes',
        'live_class_notes',
        'live_class_participants',
        'live_class_polls',
        'live_class_questions',
        'live_class_ratings',
        'live_class_recordings',
        'live_class_resources',
        'live_class_settings',
        'live_class_whiteboards',
        'maintenance_parts_consumed',
        'maintenance_plans',
        'maintenance_requests',
        'maintenance_status_history',
        'maintenance_vendors',
        'notice_registrations',
        'recruitment_activities',
        'recruitment_assessments',
        'recruitment_candidate_documents',
        'recruitment_interview_feedback',
        'recruitment_notes',
        'recruitment_stage_history',
        'school_payment_configs',
        'student_topic_progress',
        'study_materials',
        'system_configurations',
        'vehicle_maintenance',
        'vehicles',
        'whiteboard_assets',
        'whiteboard_audit_logs',
        'whiteboard_exports',
        'whiteboard_objects',
        'whiteboard_operations',
        'whiteboard_pages',
        'whiteboard_permissions',
        'whiteboard_shares',
        'whiteboard_snapshots',
        'whiteboard_versions'
    ];
    read_only_tenant_tables TEXT[] := ARRAY[
        'audit_logs',
        'school_payment_configs',
        'system_configurations'
    ];
BEGIN
    FOREACH t IN ARRAY tenant_rw_tables LOOP
        IF to_regclass('public.' || t) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
            -- Drop all non-service_role policies that had permissive true expressions
            FOR pol IN
                SELECT policyname FROM pg_policies
                WHERE schemaname = 'public' AND tablename = t
                  AND roles::text NOT LIKE '%service_role%'
                  AND (qual = 'true' OR with_check = 'true')
            LOOP
                EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', pol.policyname, t);
            END LOOP;

            EXECUTE format('DROP POLICY IF EXISTS "sr_full_%s" ON public.%I;', t, t);
            EXECUTE format('CREATE POLICY "sr_full_%s" ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);', t, t);

            IF t = ANY(read_only_tenant_tables) THEN
                EXECUTE format('DROP POLICY IF EXISTS "tenant_read_%s" ON public.%I;', t, t);
                EXECUTE format(
                    'CREATE POLICY "tenant_read_%s" ON public.%I FOR SELECT TO authenticated USING (school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid())));',
                    t, t
                );
            ELSE
                EXECUTE format('DROP POLICY IF EXISTS "tenant_iso_%s" ON public.%I;', t, t);
                EXECUTE format(
                    'CREATE POLICY "tenant_iso_%s" ON public.%I FOR ALL TO authenticated USING (school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))) WITH CHECK (school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid())));',
                    t, t
                );
            END IF;
        END IF;
    END LOOP;

    -- Special protection for question_bank (prevent students reading correct_answer directly via PostgREST)
    IF to_regclass('public.question_bank') IS NOT NULL THEN
        ALTER TABLE public.question_bank ENABLE ROW LEVEL SECURITY;
        FOR pol IN
            SELECT policyname FROM pg_policies
            WHERE schemaname = 'public' AND tablename = 'question_bank'
              AND roles::text NOT LIKE '%service_role%'
              AND (qual = 'true' OR with_check = 'true')
        LOOP
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.question_bank;', pol.policyname);
        END LOOP;
        DROP POLICY IF EXISTS "sr_full_question_bank" ON public.question_bank;
        CREATE POLICY "sr_full_question_bank" ON public.question_bank FOR ALL TO service_role USING (true) WITH CHECK (true);
        DROP POLICY IF EXISTS "staff_iso_question_bank" ON public.question_bank;
        CREATE POLICY "staff_iso_question_bank" ON public.question_bank FOR ALL TO authenticated
            USING (
                school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))
                AND EXISTS (
                    SELECT 1 FROM public.profiles p
                    WHERE p.id = auth.uid() AND LOWER(COALESCE(p.role, '')) NOT IN ('student', 'parent')
                )
            )
            WITH CHECK (
                school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))
                AND EXISTS (
                    SELECT 1 FROM public.profiles p
                    WHERE p.id = auth.uid() AND LOWER(COALESCE(p.role, '')) NOT IN ('student', 'parent')
                )
            );
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 5. Parent-joined child tables without school_id
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    pol RECORD;
BEGIN
    IF to_regclass('public.it_support_ticket_attachments') IS NOT NULL THEN
        ALTER TABLE public.it_support_ticket_attachments ENABLE ROW LEVEL SECURITY;
        FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='it_support_ticket_attachments' AND roles::text NOT LIKE '%service_role%' LOOP
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.it_support_ticket_attachments;', pol.policyname);
        END LOOP;
        DROP POLICY IF EXISTS "sr_full_it_support_ticket_attachments" ON public.it_support_ticket_attachments;
        CREATE POLICY "sr_full_it_support_ticket_attachments" ON public.it_support_ticket_attachments FOR ALL TO service_role USING (true) WITH CHECK (true);
        DROP POLICY IF EXISTS "tenant_iso_it_support_ticket_attachments" ON public.it_support_ticket_attachments;
        CREATE POLICY "tenant_iso_it_support_ticket_attachments" ON public.it_support_ticket_attachments FOR ALL TO authenticated
            USING (EXISTS (SELECT 1 FROM public.it_support_tickets t WHERE t.id = ticket_id AND t.school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))))
            WITH CHECK (EXISTS (SELECT 1 FROM public.it_support_tickets t WHERE t.id = ticket_id AND t.school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))));
    END IF;

    IF to_regclass('public.it_support_ticket_messages') IS NOT NULL THEN
        ALTER TABLE public.it_support_ticket_messages ENABLE ROW LEVEL SECURITY;
        FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='it_support_ticket_messages' AND roles::text NOT LIKE '%service_role%' AND (qual='true' OR with_check='true') LOOP
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.it_support_ticket_messages;', pol.policyname);
        END LOOP;
    END IF;

    IF to_regclass('public.device_diagnostic_results') IS NOT NULL THEN
        ALTER TABLE public.device_diagnostic_results ENABLE ROW LEVEL SECURITY;
        FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='device_diagnostic_results' AND roles::text NOT LIKE '%service_role%' AND (qual='true' OR with_check='true') LOOP
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.device_diagnostic_results;', pol.policyname);
        END LOOP;
        DROP POLICY IF EXISTS "sr_full_device_diagnostic_results" ON public.device_diagnostic_results;
        CREATE POLICY "sr_full_device_diagnostic_results" ON public.device_diagnostic_results FOR ALL TO service_role USING (true) WITH CHECK (true);
        DROP POLICY IF EXISTS "tenant_iso_device_diagnostic_results" ON public.device_diagnostic_results;
        CREATE POLICY "tenant_iso_device_diagnostic_results" ON public.device_diagnostic_results FOR ALL TO authenticated
            USING (EXISTS (SELECT 1 FROM public.devices d WHERE d.id = device_id AND d.school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))))
            WITH CHECK (EXISTS (SELECT 1 FROM public.devices d WHERE d.id = device_id AND d.school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))));
    END IF;

    IF to_regclass('public.recruitment_interview_panel') IS NOT NULL THEN
        ALTER TABLE public.recruitment_interview_panel ENABLE ROW LEVEL SECURITY;
        FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='recruitment_interview_panel' AND roles::text NOT LIKE '%service_role%' AND (qual='true' OR with_check='true') LOOP
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.recruitment_interview_panel;', pol.policyname);
        END LOOP;
        DROP POLICY IF EXISTS "sr_full_recruitment_interview_panel" ON public.recruitment_interview_panel;
        CREATE POLICY "sr_full_recruitment_interview_panel" ON public.recruitment_interview_panel FOR ALL TO service_role USING (true) WITH CHECK (true);
        DROP POLICY IF EXISTS "tenant_iso_recruitment_interview_panel" ON public.recruitment_interview_panel;
        CREATE POLICY "tenant_iso_recruitment_interview_panel" ON public.recruitment_interview_panel FOR ALL TO authenticated
            USING (EXISTS (SELECT 1 FROM public.recruitment_interviews ri WHERE ri.id = interview_id AND ri.school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))))
            WITH CHECK (EXISTS (SELECT 1 FROM public.recruitment_interviews ri WHERE ri.id = interview_id AND ri.school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))));
    END IF;
END $$;

DO $$
DECLARE
    pol RECORD;
BEGIN
    IF to_regclass('public.live_class_connection_segments') IS NOT NULL THEN
        ALTER TABLE public.live_class_connection_segments ENABLE ROW LEVEL SECURITY;
        FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='live_class_connection_segments' AND roles::text NOT LIKE '%service_role%' AND (qual='true' OR with_check='true') LOOP
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.live_class_connection_segments;', pol.policyname);
        END LOOP;
        DROP POLICY IF EXISTS "sr_full_live_class_connection_segments" ON public.live_class_connection_segments;
        CREATE POLICY "sr_full_live_class_connection_segments" ON public.live_class_connection_segments FOR ALL TO service_role USING (true) WITH CHECK (true);
        DROP POLICY IF EXISTS "tenant_iso_live_class_connection_segments" ON public.live_class_connection_segments;
        CREATE POLICY "tenant_iso_live_class_connection_segments" ON public.live_class_connection_segments FOR ALL TO authenticated
            USING (EXISTS (SELECT 1 FROM public.live_classes lc WHERE lc.id = session_id AND lc.school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))))
            WITH CHECK (EXISTS (SELECT 1 FROM public.live_classes lc WHERE lc.id = session_id AND lc.school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))));
    END IF;

    IF to_regclass('public.live_class_poll_responses') IS NOT NULL THEN
        ALTER TABLE public.live_class_poll_responses ENABLE ROW LEVEL SECURITY;
        FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='live_class_poll_responses' AND roles::text NOT LIKE '%service_role%' AND (qual='true' OR with_check='true') LOOP
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.live_class_poll_responses;', pol.policyname);
        END LOOP;
        DROP POLICY IF EXISTS "sr_full_live_class_poll_responses" ON public.live_class_poll_responses;
        CREATE POLICY "sr_full_live_class_poll_responses" ON public.live_class_poll_responses FOR ALL TO service_role USING (true) WITH CHECK (true);
        DROP POLICY IF EXISTS "tenant_iso_live_class_poll_responses" ON public.live_class_poll_responses;
        CREATE POLICY "tenant_iso_live_class_poll_responses" ON public.live_class_poll_responses FOR ALL TO authenticated
            USING (EXISTS (SELECT 1 FROM public.live_classes lc WHERE lc.id = session_id AND lc.school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))))
            WITH CHECK (EXISTS (SELECT 1 FROM public.live_classes lc WHERE lc.id = session_id AND lc.school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))));
    END IF;

    IF to_regclass('public.live_class_question_votes') IS NOT NULL THEN
        ALTER TABLE public.live_class_question_votes ENABLE ROW LEVEL SECURITY;
        FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='live_class_question_votes' AND roles::text NOT LIKE '%service_role%' AND (qual='true' OR with_check='true') LOOP
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.live_class_question_votes;', pol.policyname);
        END LOOP;
        DROP POLICY IF EXISTS "sr_full_live_class_question_votes" ON public.live_class_question_votes;
        CREATE POLICY "sr_full_live_class_question_votes" ON public.live_class_question_votes FOR ALL TO service_role USING (true) WITH CHECK (true);
        DROP POLICY IF EXISTS "tenant_iso_live_class_question_votes" ON public.live_class_question_votes;
        CREATE POLICY "tenant_iso_live_class_question_votes" ON public.live_class_question_votes FOR ALL TO authenticated
            USING (EXISTS (SELECT 1 FROM public.live_class_questions lq WHERE lq.id = question_id AND lq.school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))))
            WITH CHECK (EXISTS (SELECT 1 FROM public.live_class_questions lq WHERE lq.id = question_id AND lq.school_id = COALESCE(public.fn_current_school_id(), public.get_user_school_id(auth.uid()))));
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 6. Fix broken GROUP BY/ORDER BY in rpc_get_user_notifications
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rpc_get_user_notifications(p_user_id UUID, p_school_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
DECLARE
  v_notifs JSONB;
BEGIN
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', sub.id,
      'title', sub.title,
      'message', sub.message,
      'category', sub.category,
      'is_read', COALESCE(sub.is_read, FALSE),
      'created_at', sub.created_at
    ) ORDER BY sub.created_at DESC
  ), '[]'::jsonb) INTO v_notifs
  FROM (
    SELECT n.id, n.title, n.message, n.category, n.is_read, n.created_at
    FROM public.notifications n
    WHERE (n.user_id = p_user_id OR n.user_id IS NULL)
      AND (p_school_id IS NULL OR n.school_id = p_school_id)
    ORDER BY n.created_at DESC
    LIMIT 50
  ) sub;

  RETURN jsonb_build_object(
    'success', true,
    'notifications', v_notifs
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 7. Pin explicit search_path on all SECURITY DEFINER functions in public
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    fn RECORD;
BEGIN
    FOR fn IN
        SELECT p.oid::regprocedure AS regproc
        FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.prosecdef = TRUE
          AND p.prokind = 'f'
          AND (p.proconfig IS NULL OR NOT EXISTS (SELECT 1 FROM unnest(p.proconfig) c WHERE c LIKE 'search_path=%'))
    LOOP
        EXECUTE format('ALTER FUNCTION %s SET search_path = public, auth, vault, storage, extensions, pg_catalog;', fn.regproc);
    END LOOP;
END $$;

-- ----------------------------------------------------------------------------
-- 8. Add missing knowledge_base school index & pgvector HNSW index
-- ----------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_kb_school ON public.knowledge_base(school_id);
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'vector') THEN
        CREATE INDEX IF NOT EXISTS idx_kb_embedding_hnsw
            ON public.knowledge_base USING hnsw (embedding vector_cosine_ops);
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'Skipping HNSW index creation: %', SQLERRM;
END $$;

COMMIT;
