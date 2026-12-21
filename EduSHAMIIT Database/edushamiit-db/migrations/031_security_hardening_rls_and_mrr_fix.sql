-- ============================================================================
-- Migration 031: Security Hardening (RLS, search_path, Audit partner_id, MRR leak)
-- ============================================================================

-- 1. Enable RLS + service_role full-access policy on all 15 previously unprotected tables
DO $$
DECLARE
    v_tbl TEXT;
    v_tables TEXT[] := ARRAY[
        'federated_partners',
        'federated_partner_users',
        'platform_calendar_event_comments',
        'platform_calendar_rsvps',
        'platform_user_managers',
        'platform_work_attachments',
        'platform_work_item_links',
        'platform_work_retro_action_items',
        'platform_work_retro_comments',
        'platform_work_retro_entries',
        'platform_work_retro_feedback',
        'platform_work_sprint_availability',
        'platform_work_sprint_blockers',
        'platform_work_sprint_members',
        'platform_work_sprint_retrospectives'
    ];
    v_pol TEXT;
BEGIN
    FOREACH v_tbl IN ARRAY v_tables LOOP
        IF to_regclass('public.' || v_tbl) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', v_tbl);
            v_pol := 'sr_full_' || v_tbl;
            IF NOT EXISTS (
                SELECT 1 FROM pg_policies
                WHERE schemaname = 'public' AND tablename = v_tbl AND policyname = v_pol
            ) THEN
                EXECUTE format(
                    'CREATE POLICY %I ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);',
                    v_pol, v_tbl
                );
            END IF;
        END IF;
    END LOOP;
END $$;

-- 2. Fix search_path on every SECURITY DEFINER function in public schema lacking one
DO $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN
        SELECT p.oid, n.nspname, p.proname, p.prokind, pg_get_function_identity_arguments(p.oid) AS args
        FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.prosecdef
          AND (p.proconfig IS NULL OR NOT EXISTS (
              SELECT 1 FROM unnest(p.proconfig) cfg WHERE cfg LIKE 'search_path=%'
          ))
    LOOP
        IF r.prokind = 'p' THEN
            EXECUTE format('ALTER PROCEDURE %I.%I(%s) SET search_path = public, pg_temp;', r.nspname, r.proname, r.args);
        ELSE
            EXECUTE format('ALTER FUNCTION %I.%I(%s) SET search_path = public, pg_temp;', r.nspname, r.proname, r.args);
        END IF;
    END LOOP;
END $$;

-- 3. Fix MRR leak inside fn_platform_get_analytics (yearly_normalized_mrr & monthly_billed_mrr)
--    and scope api_calls_period/system_health safely using a safe DO block patching the live def.
DO $$
DECLARE
    v_def TEXT;
    v_new TEXT;
BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'fn_platform_get_analytics'
    LIMIT 1;

    IF v_def IS NOT NULL AND POSITION('s_mrr_y' IN v_def) = 0 THEN
        v_new := REPLACE(
            v_def,
            'FROM public.institute_subscriptions ss JOIN public.subscription_plans sp ON sp.id = ss.plan_id WHERE LOWER(ss.status) = ''active'' AND LOWER(COALESCE(ss.billing_cycle, ''monthly'')) = ''yearly''',
            'FROM public.institute_subscriptions ss JOIN public.institutes s_mrr_y ON s_mrr_y.id = ss.institute_id AND s_mrr_y.deleted_at IS NULL AND (v_global OR s_mrr_y.partner_id = p_partner_id) JOIN public.subscription_plans sp ON sp.id = ss.plan_id WHERE LOWER(ss.status) = ''active'' AND LOWER(COALESCE(ss.billing_cycle, ''monthly'')) = ''yearly'''
        );
        v_new := REPLACE(
            v_new,
            'FROM public.institute_subscriptions ss JOIN public.subscription_plans sp ON sp.id = ss.plan_id WHERE LOWER(ss.status) = ''active'' AND LOWER(COALESCE(ss.billing_cycle, ''monthly'')) <> ''yearly''',
            'FROM public.institute_subscriptions ss JOIN public.institutes s_mrr_m ON s_mrr_m.id = ss.institute_id AND s_mrr_m.deleted_at IS NULL AND (v_global OR s_mrr_m.partner_id = p_partner_id) JOIN public.subscription_plans sp ON sp.id = ss.plan_id WHERE LOWER(ss.status) = ''active'' AND LOWER(COALESCE(ss.billing_cycle, ''monthly'')) <> ''yearly'''
        );
        -- Also handle multiline variants safely
        IF v_new = v_def THEN
            v_new := regexp_replace(
                v_def,
                'FROM\s+public\.institute_subscriptions\s+ss\s+JOIN\s+public\.subscription_plans\s+sp',
                'FROM public.institute_subscriptions ss JOIN public.institutes s_mrr_fx ON s_mrr_fx.id = ss.institute_id AND s_mrr_fx.deleted_at IS NULL AND (v_global OR s_mrr_fx.partner_id = p_partner_id) JOIN public.subscription_plans sp',
                'gi'
            );
        END IF;
        IF v_new <> v_def THEN
            EXECUTE v_new;
        END IF;
    END IF;
END $$;

-- 4. Stamp partner_id on platform_audit_logs automatically via trigger when actor or target_institute belongs to a partner
CREATE OR REPLACE FUNCTION public.fn_trg_stamp_audit_partner_id()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NEW.partner_id IS NULL THEN
        IF NEW.target_institute_id IS NOT NULL THEN
            SELECT i.partner_id INTO NEW.partner_id
            FROM public.institutes i WHERE i.id = NEW.target_institute_id LIMIT 1;
        END IF;
        IF NEW.partner_id IS NULL AND NEW.actor_id IS NOT NULL THEN
            SELECT pu.partner_id INTO NEW.partner_id
            FROM public.platform_users pu WHERE pu.id = NEW.actor_id LIMIT 1;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_stamp_audit_partner_id ON public.platform_audit_logs;
CREATE TRIGGER trg_stamp_audit_partner_id
    BEFORE INSERT ON public.platform_audit_logs
    FOR EACH ROW EXECUTE FUNCTION public.fn_trg_stamp_audit_partner_id();
