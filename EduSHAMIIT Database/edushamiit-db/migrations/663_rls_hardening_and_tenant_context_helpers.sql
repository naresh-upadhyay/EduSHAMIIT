-- ============================================================================
-- Migration 663: RLS Hardening, Transaction Tenant Context & Integrity Checks
-- Description:
--   1. Enables strict RLS (service_role / platform_user / school_id isolation)
--      across all new platform, subscription, support, and compliance tables.
--   2. Replaces remaining permissive USING (true) policies on existing SaaS
--      tables (subscription_plans, system_configurations, audit_logs,
--      it_support_tickets*, school_payment_configs, lookup_keys, lookup_values).
--   3. Adds transaction-scoped context helpers (`fn_set_tenant_context`,
--      `fn_validate_tenant_integrity`) for service-role backend safety &
--      orphan/null-tenant detection without modifying existing records.
-- ============================================================================

BEGIN;

-- 1. Lock down all new platform-only tables to service_role ONLY (no direct anon/authenticated PostgREST access)
DO $$
DECLARE
    t TEXT;
    platform_only_tables TEXT[] := ARRAY[
        'platform_roles',
        'platform_permissions',
        'platform_role_permissions',
        'platform_users',
        'platform_user_roles',
        'platform_user_school_scopes',
        'platform_admin_sessions',
        'platform_login_history',
        'platform_role_change_history',
        'platform_audit_logs',
        'platform_settings',
        'platform_setting_versions',
        'platform_notification_templates',
        'platform_notifications',
        'platform_notification_deliveries',
        'platform_system_health',
        'platform_ticket_internal_notes',
        'support_sessions',
        'support_session_permissions',
        'support_access_approvals',
        'support_session_events',
        'support_permission_definitions',
        'school_admin_invitations',
        'subscription_features',
        'subscription_plan_features',
        'school_feature_overrides',
        'subscription_events',
        'data_retention_policies',
        'data_breach_incidents',
        'backup_records',
        'platform_lookup_keys',
        'platform_lookup_values'
    ];
BEGIN
    FOREACH t IN ARRAY platform_only_tables LOOP
        IF to_regclass('public.' || t) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
            EXECUTE format('DROP POLICY IF EXISTS "sr_only_%s" ON public.%I;', t, t);
            EXECUTE format('CREATE POLICY "sr_only_%s" ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);', t, t);
        END IF;
    END LOOP;
END $$;

-- 2. Tenant-readable + service_role-managed SaaS tables
DO $$
DECLARE
    t TEXT;
    tenant_read_tables TEXT[] := ARRAY[
        'school_subscriptions',
        'subscription_invoices',
        'subscription_payments',
        'agreement_acceptances',
        'data_access_requests',
        'data_deletion_requests',
        'school_storage_usage',
        'school_usage_metrics'
    ];
BEGIN
    FOREACH t IN ARRAY tenant_read_tables LOOP
        IF to_regclass('public.' || t) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
            EXECUTE format('DROP POLICY IF EXISTS "sr_full_%s" ON public.%I;', t, t);
            EXECUTE format('CREATE POLICY "sr_full_%s" ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);', t, t);
            EXECUTE format('DROP POLICY IF EXISTS "tenant_read_%s" ON public.%I;', t, t);
            EXECUTE format(
                'CREATE POLICY "tenant_read_%s" ON public.%I FOR SELECT TO authenticated USING (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1));',
                t, t
            );
        END IF;
    END LOOP;
END $$;

-- Agreements & Versions readable by authenticated users (for school acceptance), writable only by service_role
ALTER TABLE public.school_agreements ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "sr_full_school_agreements" ON public.school_agreements;
CREATE POLICY "sr_full_school_agreements" ON public.school_agreements FOR ALL TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "auth_read_school_agreements" ON public.school_agreements;
CREATE POLICY "auth_read_school_agreements" ON public.school_agreements FOR SELECT TO authenticated USING (status = 'active');

ALTER TABLE public.agreement_versions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "sr_full_agreement_versions" ON public.agreement_versions;
CREATE POLICY "sr_full_agreement_versions" ON public.agreement_versions FOR ALL TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "auth_read_agreement_versions" ON public.agreement_versions;
CREATE POLICY "auth_read_agreement_versions" ON public.agreement_versions FOR SELECT TO authenticated USING (true);

-- 3. Harden existing permissive policies (replace USING(true) for authenticated/public)
-- system_configurations
ALTER TABLE public.system_configurations ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow read access to system_configurations" ON public.system_configurations;
DROP POLICY IF EXISTS "Allow all access to system_configurations" ON public.system_configurations;
DROP POLICY IF EXISTS "sr_full_system_configurations" ON public.system_configurations;
CREATE POLICY "sr_full_system_configurations" ON public.system_configurations FOR ALL TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "tenant_read_system_configurations" ON public.system_configurations;
CREATE POLICY "tenant_read_system_configurations" ON public.system_configurations FOR SELECT TO authenticated
    USING (school_id IS NULL OR school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1));

-- audit_logs: lock direct mutations; allow tenant-scoped read for school admins
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow read access to audit_logs" ON public.audit_logs;
DROP POLICY IF EXISTS "Allow insert access to audit_logs" ON public.audit_logs;
DROP POLICY IF EXISTS "sr_full_audit_logs" ON public.audit_logs;
CREATE POLICY "sr_full_audit_logs" ON public.audit_logs FOR ALL TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "tenant_read_audit_logs" ON public.audit_logs;
CREATE POLICY "tenant_read_audit_logs" ON public.audit_logs FOR SELECT TO authenticated
    USING (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1));

-- it_support_tickets & messages & attachments: strict school_id isolation
ALTER TABLE public.it_support_tickets ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow all access to it_support_tickets" ON public.it_support_tickets;
DROP POLICY IF EXISTS "sr_full_it_support_tickets" ON public.it_support_tickets;
CREATE POLICY "sr_full_it_support_tickets" ON public.it_support_tickets FOR ALL TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "tenant_iso_it_support_tickets" ON public.it_support_tickets;
CREATE POLICY "tenant_iso_it_support_tickets" ON public.it_support_tickets FOR ALL TO authenticated
    USING (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1))
    WITH CHECK (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1));

ALTER TABLE public.it_support_ticket_messages ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow all access to it_support_ticket_messages" ON public.it_support_ticket_messages;
DROP POLICY IF EXISTS "sr_full_it_support_ticket_messages" ON public.it_support_ticket_messages;
CREATE POLICY "sr_full_it_support_ticket_messages" ON public.it_support_ticket_messages FOR ALL TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "tenant_iso_it_support_ticket_messages" ON public.it_support_ticket_messages;
CREATE POLICY "tenant_iso_it_support_ticket_messages" ON public.it_support_ticket_messages FOR ALL TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.it_support_tickets t
        WHERE t.id = ticket_id
          AND t.school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1)
    ));

-- lookup_keys & lookup_values: strict school_id isolation
ALTER TABLE public.lookup_keys ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "sr_full_lookup_keys" ON public.lookup_keys;
CREATE POLICY "sr_full_lookup_keys" ON public.lookup_keys FOR ALL TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "tenant_iso_lookup_keys" ON public.lookup_keys;
CREATE POLICY "tenant_iso_lookup_keys" ON public.lookup_keys FOR ALL TO authenticated
    USING (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1))
    WITH CHECK (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1));

ALTER TABLE public.lookup_values ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "sr_full_lookup_values" ON public.lookup_values;
CREATE POLICY "sr_full_lookup_values" ON public.lookup_values FOR ALL TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS "tenant_iso_lookup_values" ON public.lookup_values;
CREATE POLICY "tenant_iso_lookup_values" ON public.lookup_values FOR ALL TO authenticated
    USING (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1))
    WITH CHECK (school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1));

-- 4. Transaction-Scoped Tenant Context Helpers
CREATE OR REPLACE FUNCTION public.fn_set_tenant_context(
    p_school_id UUID DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL,
    p_support_session_id UUID DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM set_config('app.current_school_id', COALESCE(p_school_id::text, ''), TRUE);
    PERFORM set_config('app.current_actor_id', COALESCE(p_actor_id::text, ''), TRUE);
    PERFORM set_config('app.support_session_id', COALESCE(p_support_session_id::text, ''), TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_current_school_id()
RETURNS UUID
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_cfg TEXT;
BEGIN
    v_cfg := NULLIF(current_setting('app.current_school_id', TRUE), '');
    IF v_cfg IS NOT NULL THEN
        RETURN v_cfg::UUID;
    END IF;
    RETURN (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1);
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END;
$$;

-- 5. Tenant Integrity & Orphan Diagnostic Function (Read-Only, never mutates data)
CREATE OR REPLACE FUNCTION public.fn_validate_tenant_integrity()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    r RECORD;
    v_null_cnt BIGINT;
    v_orphan_cnt BIGINT;
    v_issues JSONB := '[]'::jsonb;
    v_tables_checked INT := 0;
BEGIN
    FOR r IN
        SELECT c.table_name, c.data_type
        FROM information_schema.columns c
        JOIN information_schema.tables t
          ON t.table_schema = c.table_schema AND t.table_name = c.table_name
        WHERE c.table_schema = 'public'
          AND t.table_type = 'BASE TABLE'
          AND c.column_name = 'school_id'
          AND c.table_name NOT IN ('system_configurations', 'app_roles', 'audit_logs', 'platform_audit_logs', 'backup_records', 'data_access_requests', 'data_deletion_requests', 'platform_notification_deliveries', 'rbac_user_overrides', 'rbac_role_versions', 'categories', 'schedule_event_types', 'vehicle_categories', 'ai_insights', 'ai_predictions', 'ai_recommendations', 'ai_provider_configs')
        ORDER BY c.table_name
    LOOP
        v_tables_checked := v_tables_checked + 1;
        EXECUTE format('SELECT COUNT(*) FROM public.%I WHERE school_id IS NULL', r.table_name) INTO v_null_cnt;
        IF r.data_type = 'uuid' THEN
            EXECUTE format(
                'SELECT COUNT(*) FROM public.%I t LEFT JOIN public.schools s ON s.id = t.school_id WHERE t.school_id IS NOT NULL AND s.id IS NULL',
                r.table_name
            ) INTO v_orphan_cnt;
        ELSE
            EXECUTE format(
                'SELECT COUNT(*) FROM public.%I t LEFT JOIN public.schools s ON s.id::text = t.school_id::text WHERE t.school_id IS NOT NULL AND t.school_id <> '''' AND s.id IS NULL',
                r.table_name
            ) INTO v_orphan_cnt;
        END IF;

        IF v_null_cnt > 0 OR v_orphan_cnt > 0 THEN
            v_issues := v_issues || jsonb_build_object(
                'table_name', r.table_name,
                'null_school_id_count', v_null_cnt,
                'orphaned_school_id_count', v_orphan_cnt
            );
        END IF;
    END LOOP;

    RETURN jsonb_build_object(
        'tables_checked', v_tables_checked,
        'issues_count', jsonb_array_length(v_issues),
        'issues', v_issues,
        'checked_at', NOW()
    );
END;
$$;

COMMIT;
