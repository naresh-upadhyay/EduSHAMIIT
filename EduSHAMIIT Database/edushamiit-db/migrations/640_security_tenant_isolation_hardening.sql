-- ============================================================================
-- Migration 640: Security, Multi-Tenant RLS, & Function Privilege Hardening
-- ============================================================================
-- Fixes:
-- 1. Revokes PUBLIC/anon/authenticated EXECUTE on sensitive SECURITY DEFINER RPCs
--    (Vault secrets, user cascade deletion, OTP processing).
-- 2. Enables RLS and locks down sensitive auth/secret tables (password_resets,
--    user_active_sessions, vault_secret_metadata, vault_secret_versions) to service_role only.
-- 3. Replaces cross-tenant permissive RLS policies (129_fix_rls_policies_roles,
--    046_rls_policies anyone_read_*, and USING(true) policies) with school_id-scoped policies.
-- 4. Enables RLS with school_id isolation on core operational tables.
-- ============================================================================

-- 1. Revoke excessive anon schema/view privileges
DO $$
BEGIN
    REVOKE CREATE ON SCHEMA public FROM anon;
    IF to_regclass('public.student_profile_stats') IS NOT NULL THEN
        EXECUTE 'REVOKE ALL ON public.student_profile_stats FROM anon';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'Anon revoke warning: %', SQLERRM;
END $$;

-- 2. Revoke PUBLIC/anon/authenticated EXECUTE on sensitive SECURITY DEFINER functions
DO $$
DECLARE
    fn_sig TEXT;
    sensitive_fns TEXT[] := ARRAY[
        'get_vault_secrets',
        'get_vault_secret_value',
        'create_vault_secret',
        'update_vault_secret',
        'delete_vault_secret',
        'get_all_decrypted_secrets',
        'create_vault_secret_v2',
        'update_vault_secret_v2',
        'rpc_admin_delete_user_cascade',
        'rpc_process_send_login_otp',
        'rpc_process_verify_login_otp'
    ];
BEGIN
    FOR fn_sig IN
        SELECT p.oid::regprocedure::text
        FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.proname = ANY(sensitive_fns)
    LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated;', fn_sig);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role;', fn_sig);
    END LOOP;
END $$;

-- 3. Lock down Auth, Session, and Vault tables to service_role ONLY
DO $$
DECLARE
    t TEXT;
    lockdown_tables TEXT[] := ARRAY[
        'password_resets',
        'user_active_sessions',
        'vault_secret_metadata',
        'vault_secret_versions',
        'api_gateway_configs',
        'api_request_logs'
    ];
BEGIN
    FOREACH t IN ARRAY lockdown_tables LOOP
        IF to_regclass('public.' || t) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
            EXECUTE format('DROP POLICY IF EXISTS "service_role_only_%s" ON public.%I;', t, t);
            EXECUTE format('CREATE POLICY "service_role_only_%s" ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);', t, t);
        END IF;
    END LOOP;
    -- Drop permissive policies on api_gateway_configs and api_request_logs
    IF to_regclass('public.api_gateway_configs') IS NOT NULL THEN
        DROP POLICY IF EXISTS "Allow read access to api_gateway_configs" ON public.api_gateway_configs;
        DROP POLICY IF EXISTS "Allow all access to authenticated users on api_gateway_configs" ON public.api_gateway_configs;
    END IF;
    IF to_regclass('public.api_request_logs') IS NOT NULL THEN
        DROP POLICY IF EXISTS "Allow read access to api_request_logs" ON public.api_request_logs;
        DROP POLICY IF EXISTS "Allow insert access to api_request_logs" ON public.api_request_logs;
    END IF;
END $$;

-- 4. Fix cross-tenant role policies from 129_fix_rls_policies_roles.sql
DO $$
DECLARE
    t TEXT;
    role_tables TEXT[] := ARRAY['results', 'attendance', 'homework_submissions', 'exam_submissions', 'leave_applications'];
    pol RECORD;
BEGIN
    FOREACH t IN ARRAY role_tables LOOP
        IF to_regclass('public.' || t) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
            FOR pol IN
                SELECT policyname FROM pg_policies
                WHERE schemaname = 'public' AND tablename = t
                  AND (policyname ILIKE '%teacher%' OR policyname ILIKE '%admin%')
            LOOP
                EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', pol.policyname, t);
            END LOOP;
            EXECUTE format(
                'CREATE POLICY "tenant_staff_access_%s" ON public.%I FOR ALL TO authenticated ' ||
                'USING (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1) ' ||
                'AND EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid() AND p.role IN (''teacher'', ''admin'', ''student_admin'', ''teacher_admin'', ''principal'', ''director''))) ' ||
                'WITH CHECK (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1) ' ||
                'AND EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid() AND p.role IN (''teacher'', ''admin'', ''student_admin'', ''teacher_admin'', ''principal'', ''director'')));',
                t, t
            );
        END IF;
    END LOOP;
END $$;

-- 5. Drop anyone_read_* (USING true) policies from 046_rls_policies.sql & enforce school_id RLS on core tables
DO $$
DECLARE
    t TEXT;
    tenant_tables TEXT[] := ARRAY[
        'subjects', 'timetable', 'notices', 'events', 'homework', 'exams',
        'exam_questions', 'achievements', 'library_books', 'bus_routes', 'bus_stops',
        'live_classes', 'study_materials', 'courses', 'drivers', 'vehicle_trips',
        'emergency_alerts', 'schedules', 'calendars', 'contact_enquiries',
        'live_chat_conversations', 'live_chat_messages'
    ];
BEGIN
    FOREACH t IN ARRAY tenant_tables LOOP
        IF to_regclass('public.' || t) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
            EXECUTE format('DROP POLICY IF EXISTS "anyone_read_%s" ON public.%I;', t, t);
            EXECUTE format('DROP POLICY IF EXISTS "tenant_read_%s" ON public.%I;', t, t);
            EXECUTE format('DROP POLICY IF EXISTS "service_role_all_%s" ON public.%I;', t, t);
            EXECUTE format(
                'CREATE POLICY "service_role_all_%s" ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);',
                t, t
            );
            IF EXISTS (
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = t AND column_name = 'school_id'
            ) THEN
                EXECUTE format(
                    'CREATE POLICY "tenant_read_%s" ON public.%I FOR SELECT TO authenticated ' ||
                    'USING (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1));',
                    t, t
                );
            END IF;
        END IF;
    END LOOP;
END $$;

-- 6. Lock down overly permissive USING (true) policies on infra, app_roles, recruitment, and subscriptions
DO $$
DECLARE
    t TEXT;
    admin_only_tables TEXT[] := ARRAY[
        'infra_servers', 'infra_alerts', 'infra_services', 'infra_school_metrics',
        'school_mail_subscriptions', 'app_roles',
        'recruitment_jobs', 'recruitment_candidates', 'recruitment_applications',
        'recruitment_interviews', 'recruitment_offers'
    ];
    pol RECORD;
BEGIN
    FOREACH t IN ARRAY admin_only_tables LOOP
        IF to_regclass('public.' || t) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
            FOR pol IN
                SELECT policyname FROM pg_policies
                WHERE schemaname = 'public' AND tablename = t
                  AND (qual = 'true' OR with_check = 'true')
            LOOP
                EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', pol.policyname, t);
            END LOOP;
            EXECUTE format(
                'CREATE POLICY "service_role_all_%s" ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);',
                t, t
            );
            IF EXISTS (
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = t AND column_name = 'school_id'
            ) THEN
                EXECUTE format(
                    'CREATE POLICY "tenant_iso_%s" ON public.%I FOR ALL TO authenticated ' ||
                    'USING (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1)) ' ||
                    'WITH CHECK (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1));',
                    t, t
                );
            END IF;
        END IF;
    END LOOP;
END $$;
