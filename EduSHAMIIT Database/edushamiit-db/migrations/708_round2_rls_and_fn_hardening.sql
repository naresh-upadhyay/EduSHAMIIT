-- ============================================================================
-- Migration 708: Round 2 Critic Audit Hardening (System-Wide RLS + RPC Fix)
-- Fixes:
--   1. Revokes direct public table privileges from anon (preserving read-only
--      SELECT on public subscription_plans) + hardens default privileges.
--   2. Removes `OR (auth.uid() IS NULL)` leaks on ai_* tables.
--   3. Adds explicit service_role + user/tenant policies to all 13 RLS-enabled
--      tables that previously had zero policies.
--   4. Enables Row Level Security on all remaining ~463 public base tables,
--      locking sensitive credential/OTP/payroll/audit/bank/child tables to
--      service_role only and scoping remaining school_id/user tables cleanly.
--   5. Replaces public.fn_get_import_export_dashboard to remove hardcoded 482
--      fallback metrics, fake '10 Jan 2025, 02:18 PM' timestamps, and synthetic
--      Dec/Jan trends when real enterprise data operations are sparse/empty.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Revoke direct table access from anon across public (except catalog plans)
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    tbl RECORD;
BEGIN
    FOR tbl IN
        SELECT c.relname, c.relkind
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relkind IN ('r', 'v', 'm', 'p')
    LOOP
        IF tbl.relname = 'subscription_plans' AND tbl.relkind = 'r' THEN
            EXECUTE 'REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON TABLE public.subscription_plans FROM anon;';
        ELSE
            EXECUTE format('REVOKE ALL ON TABLE public.%I FROM anon;', tbl.relname);
        END IF;
    END LOOP;
END $$;

ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON TABLES FROM anon;

-- ----------------------------------------------------------------------------
-- 2. Fix ai_* policies containing OR (auth.uid() IS NULL)
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    t TEXT;
    pol RECORD;
    ai_tables TEXT[] := ARRAY[
        'ai_conversations',
        'ai_attachments',
        'ai_tool_executions',
        'ai_usage_logs',
        'ai_feedback'
    ];
BEGIN
    FOREACH t IN ARRAY ai_tables LOOP
        IF to_regclass('public.' || t) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
            FOR pol IN
                SELECT policyname FROM pg_policies
                WHERE schemaname = 'public' AND tablename = t
            LOOP
                EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', pol.policyname, t);
            END LOOP;
            EXECUTE format(
                'CREATE POLICY %I ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);',
                'sr_full_' || t, t
            );
            IF EXISTS (
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = t AND column_name = 'user_id'
            ) THEN
                EXECUTE format(
                    'CREATE POLICY %I ON public.%I FOR ALL TO authenticated USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);',
                    'own_' || t, t
                );
            END IF;
        END IF;
    END LOOP;
END $$;

-- ----------------------------------------------------------------------------
-- 3. Add explicit policies for the 13 RLS-enabled tables that had 0 policies
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    t TEXT;
    zero_pol_tables TEXT[] := ARRAY[
        'call_sessions',
        'event_registrations',
        'exam_sessions',
        'iot_control_log',
        'iot_device_states',
        'iot_devices',
        'iot_scheduled_actions',
        'onboarding_activities',
        'onboarding_templates',
        'payments',
        'student_achievements',
        'user_documents',
        'user_settings'
    ];
BEGIN
    FOREACH t IN ARRAY zero_pol_tables LOOP
        IF to_regclass('public.' || t) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', 'sr_full_' || t, t);
            EXECUTE format(
                'CREATE POLICY %I ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);',
                'sr_full_' || t, t
            );
        END IF;
    END LOOP;
END $$;

-- User/participant scoped policies for zero-policy tables
DO $$
BEGIN
    IF to_regclass('public.call_sessions') IS NOT NULL THEN
        DROP POLICY IF EXISTS "participant_read_call_sessions" ON public.call_sessions;
        CREATE POLICY "participant_read_call_sessions" ON public.call_sessions
            FOR SELECT TO authenticated
            USING (caller_id = auth.uid() OR callee_id = auth.uid() OR created_by = auth.uid());
    END IF;

    IF to_regclass('public.event_registrations') IS NOT NULL THEN
        DROP POLICY IF EXISTS "own_read_event_registrations" ON public.event_registrations;
        CREATE POLICY "own_read_event_registrations" ON public.event_registrations
            FOR SELECT TO authenticated
            USING (student_id = auth.uid() OR created_by = auth.uid() OR school_id = public.get_user_school_id());
    END IF;

    IF to_regclass('public.exam_sessions') IS NOT NULL THEN
        DROP POLICY IF EXISTS "own_read_exam_sessions" ON public.exam_sessions;
        CREATE POLICY "own_read_exam_sessions" ON public.exam_sessions
            FOR SELECT TO authenticated
            USING (student_id = auth.uid() OR school_id = public.get_user_school_id());
    END IF;

    IF to_regclass('public.payments') IS NOT NULL THEN
        DROP POLICY IF EXISTS "own_read_payments" ON public.payments;
        CREATE POLICY "own_read_payments" ON public.payments
            FOR SELECT TO authenticated
            USING (student_id = auth.uid());
    END IF;

    IF to_regclass('public.student_achievements') IS NOT NULL THEN
        DROP POLICY IF EXISTS "own_read_student_achievements" ON public.student_achievements;
        CREATE POLICY "own_read_student_achievements" ON public.student_achievements
            FOR SELECT TO authenticated
            USING (student_id = auth.uid() OR school_id = public.get_user_school_id());
    END IF;

    IF to_regclass('public.user_documents') IS NOT NULL THEN
        DROP POLICY IF EXISTS "own_read_user_documents" ON public.user_documents;
        CREATE POLICY "own_read_user_documents" ON public.user_documents
            FOR SELECT TO authenticated
            USING (owner_id = auth.uid() OR shared_with_id = auth.uid());
    END IF;

    IF to_regclass('public.user_settings') IS NOT NULL THEN
        DROP POLICY IF EXISTS "own_rw_user_settings" ON public.user_settings;
        CREATE POLICY "own_rw_user_settings" ON public.user_settings
            FOR ALL TO authenticated
            USING (user_id = auth.uid())
            WITH CHECK (user_id = auth.uid());
    END IF;
END $$;

DO $$
DECLARE
    t TEXT;
    tenant_zero_tables TEXT[] := ARRAY[
        'iot_control_log',
        'iot_device_states',
        'iot_devices',
        'iot_scheduled_actions',
        'onboarding_activities',
        'onboarding_templates'
    ];
BEGIN
    FOREACH t IN ARRAY tenant_zero_tables LOOP
        IF to_regclass('public.' || t) IS NOT NULL THEN
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', 'tenant_read_' || t, t);
            EXECUTE format(
                'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (school_id = public.get_user_school_id());',
                'tenant_read_' || t, t
            );
        END IF;
    END LOOP;
END $$;

-- ----------------------------------------------------------------------------
-- 4. Enable RLS on ALL remaining public tables (relrowsecurity = false)
--    - Sensitive credentials, OTPs, bank/UPI accounts, payroll, configs, and
--      backend-only audit/bridge/child tables -> service_role ONLY.
--    - Other school_id tables -> service_role ALL + authenticated tenant SELECT.
--    - schools -> service_role ALL + authenticated SELECT own school.
--    - Non-school_id user/student tables -> service_role ALL + authenticated own SELECT.
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    rec RECORD;
    v_school_col_type TEXT;
    v_has_user_col TEXT;
    sensitive_backend_only TEXT[] := ARRAY[
        'ai_provider_configs',
        'api_gateway_configs',
        'api_request_logs',
        'campus_device_access_delegations',
        'campus_device_access_policies',
        'campus_device_access_requests',
        'campus_device_audit_logs',
        'campus_device_role_permissions',
        'campus_device_user_access',
        'communication_channel_configs',
        'contact_rate_limits',
        'contact_tracking_otps',
        'enterprise_audit_logs',
        'payment_bridge_device_credentials',
        'payment_bridge_device_heartbeats',
        'payment_gateway_configs',
        'payment_notification_duplicates',
        'payment_notification_processing_logs',
        'payment_reconciliation_matches',
        'platform_role_permission_drafts',
        'platform_role_versions',
        'platform_user_permission_overrides',
        'schema_migrations',
        'school_bank_accounts',
        'school_payment_configs',
        'school_upi_accounts',
        'sms_gateway_devices',
        'staff_salary_payments',
        'staff_salary_payouts',
        'staff_salary_structures'
    ];
BEGIN
    FOR rec IN
        SELECT c.relname
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relkind = 'r'
          AND c.relrowsecurity = false
        ORDER BY c.relname
    LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', rec.relname);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', 'sr_full_' || rec.relname, rec.relname);
        EXECUTE format(
            'CREATE POLICY %I ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);',
            'sr_full_' || rec.relname, rec.relname
        );

        -- Sensitive tables: strictly backend/service_role only
        IF rec.relname = ANY(sensitive_backend_only) THEN
            EXECUTE format('REVOKE ALL ON TABLE public.%I FROM anon, authenticated;', rec.relname);
            CONTINUE;
        END IF;

        -- Special case: schools table (id IS the tenant)
        IF rec.relname = 'schools' THEN
            EXECUTE 'DROP POLICY IF EXISTS "tenant_read_schools" ON public.schools;';
            EXECUTE 'CREATE POLICY "tenant_read_schools" ON public.schools FOR SELECT TO authenticated USING (id = public.get_user_school_id());';
            CONTINUE;
        END IF;

        -- Check for school_id column
        SELECT udt_name INTO v_school_col_type
        FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = rec.relname AND column_name = 'school_id'
        LIMIT 1;

        IF v_school_col_type IS NOT NULL THEN
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', 'tenant_read_' || rec.relname, rec.relname);
            IF v_school_col_type = 'uuid' THEN
                EXECUTE format(
                    'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (school_id = public.get_user_school_id());',
                    'tenant_read_' || rec.relname, rec.relname
                );
            ELSE
                EXECUTE format(
                    'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (school_id::text = public.get_user_school_id()::text);',
                    'tenant_read_' || rec.relname, rec.relname
                );
            END IF;
            CONTINUE;
        END IF;

        -- Check for user_id / student_id on non-school_id tables
        SELECT column_name INTO v_has_user_col
        FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = rec.relname AND column_name IN ('user_id', 'student_id')
        ORDER BY CASE column_name WHEN 'user_id' THEN 1 ELSE 2 END
        LIMIT 1;

        IF v_has_user_col IS NOT NULL THEN
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', 'own_read_' || rec.relname, rec.relname);
            EXECUTE format(
                'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (%I = auth.uid());',
                'own_read_' || rec.relname, rec.relname, v_has_user_col
            );
        ELSE
            -- Pure child/lookup/backend tables without tenant or user column: service_role only
            EXECUTE format('REVOKE ALL ON TABLE public.%I FROM anon, authenticated;', rec.relname);
        END IF;
    END LOOP;
END $$;

-- ----------------------------------------------------------------------------
-- 5. Replace public.fn_get_import_export_dashboard (remove synthetic 482 / fake dates)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_get_import_export_dashboard(
    p_school_id uuid DEFAULT '11111111-1111-1111-1111-111111111111'::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_metrics JSONB;
    v_trends JSONB;
    v_templates JSONB;
    v_result JSONB;
    v_total INT := 0;
    v_imports INT := 0;
    v_exports INT := 0;
    v_success INT := 0;
    v_failed INT := 0;
    v_last_op TIMESTAMPTZ;
    v_last_str TEXT;
BEGIN
    SELECT
        jsonb_build_object(
            'total_operations', total_operations,
            'imports_count', imports_count,
            'imports_percentage', imports_percentage,
            'exports_count', exports_count,
            'exports_percentage', exports_percentage,
            'successful_count', successful_count,
            'successful_percentage', successful_percentage,
            'failed_count', failed_count,
            'failed_percentage', failed_percentage,
            'last_operation', COALESCE(to_char(last_operation_at, 'DD Mon YYYY, HH12:MI AM'), 'No operations yet')
        ),
        trend_history
    INTO v_metrics, v_trends
    FROM public.enterprise_import_export_metrics
    WHERE school_id = p_school_id;

    -- If no pre-aggregated metrics row exists, compute strictly from real operations
    IF v_metrics IS NULL THEN
        SELECT
            COALESCE(COUNT(*), 0),
            COALESCE(COUNT(*) FILTER (WHERE operation_type = 'Import'), 0),
            COALESCE(COUNT(*) FILTER (WHERE operation_type = 'Export'), 0),
            COALESCE(COUNT(*) FILTER (WHERE status = 'Completed' AND COALESCE(failed_count, 0) = 0), 0),
            COALESCE(COUNT(*) FILTER (WHERE COALESCE(failed_count, 0) > 0 OR status = 'Failed'), 0),
            MAX(started_at)
        INTO v_total, v_imports, v_exports, v_success, v_failed, v_last_op
        FROM public.enterprise_data_operations
        WHERE school_id = p_school_id;

        v_last_str := COALESCE(to_char(v_last_op, 'DD Mon YYYY, HH12:MI AM'), 'No operations yet');

        v_metrics := jsonb_build_object(
            'total_operations', v_total,
            'imports_count', v_imports,
            'imports_percentage', COALESCE(ROUND((v_imports::numeric / NULLIF(v_total, 0) * 100), 1), 0.0),
            'exports_count', v_exports,
            'exports_percentage', COALESCE(ROUND((v_exports::numeric / NULLIF(v_total, 0) * 100), 1), 0.0),
            'successful_count', v_success,
            'successful_percentage', COALESCE(ROUND((v_success::numeric / NULLIF(v_total, 0) * 100), 1), 0.0),
            'failed_count', v_failed,
            'failed_percentage', COALESCE(ROUND((v_failed::numeric / NULLIF(v_total, 0) * 100), 1), 0.0),
            'last_operation', v_last_str
        );
    END IF;

    -- Build real daily trends from enterprise_data_operations when trend_history is absent/empty
    IF v_trends IS NULL OR jsonb_array_length(v_trends) = 0 THEN
        SELECT COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'date', to_char(op_day, 'DD Mon'),
                    'imports', imp_cnt,
                    'exports', exp_cnt
                )
                ORDER BY op_day ASC
            ),
            '[]'::jsonb
        )
        INTO v_trends
        FROM (
            SELECT
                date_trunc('day', started_at) AS op_day,
                COUNT(*) FILTER (WHERE operation_type = 'Import') AS imp_cnt,
                COUNT(*) FILTER (WHERE operation_type = 'Export') AS exp_cnt
            FROM public.enterprise_data_operations
            WHERE school_id = p_school_id
              AND started_at IS NOT NULL
            GROUP BY date_trunc('day', started_at)
            ORDER BY op_day DESC
            LIMIT 14
        ) real_days;
    END IF;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', id,
                'template_name', template_name,
                'name', template_name,
                'type', template_type,
                'module', module_name,
                'file_format', file_format,
                'description', description,
                'required_columns', required_columns,
                'version', version,
                'download_url', download_url
            )
            ORDER BY template_type ASC, template_name ASC
        ),
        '[]'::jsonb
    )
    INTO v_templates
    FROM public.enterprise_data_templates
    WHERE school_id = p_school_id AND is_active = true;

    v_result := jsonb_build_object(
        'success', true,
        'metrics', v_metrics,
        'trends', v_trends,
        'templates', v_templates,
        'supported_operations', jsonb_build_object(
            'import', jsonb_build_array(
                'Devices (Registry)',
                'Device Groups',
                'Locations & Mapping',
                'Device Types & Profiles',
                'Configuration & Settings',
                'Scenes, Presets & Automations'
            ),
            'export', jsonb_build_array(
                'Device Registry',
                'Device Groups',
                'Locations & Mapping',
                'Device Types & Profiles',
                'Schedules & Automations',
                'Energy & Usage Data',
                'Audit Logs (Selected Range)'
            )
        ),
        'file_formats', jsonb_build_array(
            jsonb_build_object('badge', 'XLSX', 'label', 'Microsoft Excel (.xlsx)', 'supported', true, 'color', '0xFF16A34A'),
            jsonb_build_object('badge', 'CSV', 'label', 'CSV (Comma Separated)', 'supported', true, 'color', '0xFF16A34A'),
            jsonb_build_object('badge', 'JSON', 'label', 'JSON (Structured Data)', 'supported', true, 'color', '0xFF2563EB'),
            jsonb_build_object('badge', 'ZIP', 'label', 'ZIP (Bulk with Multiple Files)', 'supported', true, 'color', '0xFFEA580C')
        ),
        'limits', jsonb_build_object(
            'max_file_size_mb', 50,
            'recommended_max_rows', 10000
        )
    );

    RETURN v_result;
END;
$function$;

COMMIT;
