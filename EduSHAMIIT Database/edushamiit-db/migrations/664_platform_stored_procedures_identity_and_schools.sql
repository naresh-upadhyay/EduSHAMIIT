-- ============================================================================
-- Migration 664: Platform Stored Procedures — Identity, Lookups, Dashboard,
--                Schools, Platform Users & Platform RBAC
-- Description:
--   Moves all Platform Owner queries and mutations into PostgreSQL functions
--   (`fn_platform_*`) so FastAPI routes invoke stored procedures cleanly.
-- ============================================================================

BEGIN;

-- 1. Database-Driven Lookup Resolver (Dropdowns & Filters)
CREATE OR REPLACE FUNCTION public.fn_platform_get_lookups(
    p_key_code TEXT DEFAULT NULL,
    p_include_inactive BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT CASE
        WHEN p_key_code IS NOT NULL THEN
            COALESCE((
                SELECT jsonb_build_object(
                    'key_code', k.key_code,
                    'key_name', k.key_name,
                    'values', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'id', v.id,
                            'code', v.value_code,
                            'label', v.value_name,
                            'description', v.description,
                            'sort_order', v.sort_order,
                            'status', v.status,
                            'metadata', v.metadata
                        ) ORDER BY v.sort_order, v.value_name)
                        FROM public.platform_lookup_values v
                        WHERE v.lookup_key_id = k.id
                          AND (p_include_inactive OR v.status = 'ACTIVE')
                    ), '[]'::jsonb)
                )
                FROM public.platform_lookup_keys k
                WHERE UPPER(k.key_code) = UPPER(TRIM(p_key_code))
                  AND (p_include_inactive OR k.status = 'ACTIVE')
                LIMIT 1
            ), jsonb_build_object('key_code', p_key_code, 'values', '[]'::jsonb))
        ELSE
            jsonb_build_object(
                'keys', COALESCE((
                    SELECT jsonb_agg(jsonb_build_object(
                        'id', k.id,
                        'key_code', k.key_code,
                        'key_name', k.key_name,
                        'description', k.description,
                        'status', k.status,
                        'values', COALESCE((
                            SELECT jsonb_agg(jsonb_build_object(
                                'id', v.id,
                                'code', v.value_code,
                                'label', v.value_name,
                                'description', v.description,
                                'sort_order', v.sort_order,
                                'status', v.status
                            ) ORDER BY v.sort_order, v.value_name)
                            FROM public.platform_lookup_values v
                            WHERE v.lookup_key_id = k.id
                              AND (p_include_inactive OR v.status = 'ACTIVE')
                        ), '[]'::jsonb)
                    ) ORDER BY k.key_code)
                    FROM public.platform_lookup_keys k
                    WHERE (p_include_inactive OR k.status = 'ACTIVE')
                ), '[]'::jsonb)
            )
    END;
$$;

-- 2. Resolve Platform Identity & Effective Permissions
CREATE OR REPLACE FUNCTION public.fn_platform_resolve_identity(p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_user RECORD;
    v_roles JSONB := '[]'::jsonb;
    v_perms TEXT[] := ARRAY[]::text[];
    v_scopes UUID[] := ARRAY[]::uuid[];
    v_is_owner BOOLEAN := FALSE;
BEGIN
    SELECT * INTO v_user
    FROM public.platform_users
    WHERE id = p_user_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('is_platform_user', FALSE);
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id,
        'code', r.code,
        'name', r.name,
        'display_name', r.display_name,
        'hierarchy_level', r.hierarchy_level,
        'is_system_owner', r.is_system_owner
    ) ORDER BY r.hierarchy_level, r.code), '[]'::jsonb)
    INTO v_roles
    FROM public.platform_user_roles pur
    JOIN public.platform_roles r ON r.id = pur.role_id
    WHERE pur.platform_user_id = p_user_id
      AND pur.is_active = TRUE
      AND r.is_active = TRUE;

    v_is_owner := COALESCE(v_user.is_platform_owner, FALSE) OR EXISTS (
        SELECT 1
        FROM public.platform_user_roles pur
        JOIN public.platform_roles r ON r.id = pur.role_id
        WHERE pur.platform_user_id = p_user_id
          AND pur.is_active = TRUE
          AND r.is_active = TRUE
          AND r.is_system_owner = TRUE
    );

    IF v_is_owner THEN
        SELECT COALESCE(ARRAY_AGG(permission_key ORDER BY display_order), ARRAY[]::text[])
        INTO v_perms
        FROM public.platform_permissions;
    ELSE
        SELECT COALESCE(ARRAY_AGG(DISTINCT rp.permission_key), ARRAY[]::text[])
        INTO v_perms
        FROM public.platform_user_roles pur
        JOIN public.platform_roles r ON r.id = pur.role_id AND r.is_active = TRUE
        JOIN public.platform_role_permissions rp ON rp.role_id = r.id AND rp.effect = 'allow'
        WHERE pur.platform_user_id = p_user_id
          AND pur.is_active = TRUE
          AND NOT EXISTS (
              SELECT 1
              FROM public.platform_user_roles pur2
              JOIN public.platform_role_permissions rp2 ON rp2.role_id = pur2.role_id
              WHERE pur2.platform_user_id = p_user_id
                AND pur2.is_active = TRUE
                AND rp2.permission_key = rp.permission_key
                AND rp2.effect = 'deny'
          );
    END IF;

    SELECT COALESCE(ARRAY_AGG(school_id), ARRAY[]::uuid[])
    INTO v_scopes
    FROM public.platform_user_school_scopes
    WHERE platform_user_id = p_user_id;

    RETURN jsonb_build_object(
        'is_platform_user', TRUE,
        'id', v_user.id,
        'email', v_user.email,
        'full_name', v_user.full_name,
        'phone', v_user.phone,
        'avatar_url', v_user.avatar_url,
        'department', v_user.department,
        'designation', v_user.designation,
        'status', v_user.status,
        'is_platform_owner', v_is_owner,
        'mfa_enabled', v_user.mfa_enabled,
        'mfa_enforced', v_user.mfa_enforced,
        'all_schools_scope', v_user.all_schools_scope,
        'scoped_school_ids', to_jsonb(v_scopes),
        'roles', v_roles,
        'permissions', to_jsonb(v_perms),
        'last_login_at', v_user.last_login_at
    );
END;
$$;

-- 3. Record Immutable Platform Audit Log
CREATE OR REPLACE FUNCTION public.fn_platform_record_audit(
    p_actor_id UUID,
    p_actor_type TEXT,
    p_actor_email TEXT,
    p_actor_name TEXT,
    p_target_school_id UUID,
    p_target_user_id UUID,
    p_action TEXT,
    p_resource TEXT,
    p_resource_id TEXT,
    p_support_session_id UUID DEFAULT NULL,
    p_reason TEXT DEFAULT NULL,
    p_correlation_id TEXT DEFAULT NULL,
    p_ip_address TEXT DEFAULT NULL,
    p_user_agent TEXT DEFAULT NULL,
    p_status TEXT DEFAULT 'success',
    p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS UUID
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID;
BEGIN
    INSERT INTO public.platform_audit_logs (
        actor_id, actor_type, actor_email, actor_name, target_school_id, target_user_id,
        action, resource, resource_id, support_session_id, reason, correlation_id,
        ip_address, user_agent, status, metadata
    )
    VALUES (
        p_actor_id, COALESCE(p_actor_type, 'platform_user'), p_actor_email, p_actor_name,
        p_target_school_id, p_target_user_id, p_action, p_resource, p_resource_id,
        p_support_session_id, p_reason, p_correlation_id, p_ip_address, p_user_agent,
        COALESCE(p_status, 'success'), COALESCE(p_metadata, '{}'::jsonb)
    )
    RETURNING id INTO v_id;

    RETURN v_id;
END;
$$;

-- 4. Platform Dashboard Summary (100% Real Database Aggregates)
CREATE OR REPLACE FUNCTION public.fn_platform_get_dashboard_summary(
    p_days INT DEFAULT 30,
    p_start_date TIMESTAMPTZ DEFAULT NULL,
    p_end_date TIMESTAMPTZ DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_start TIMESTAMPTZ := COALESCE(p_start_date, NOW() - make_interval(days => GREATEST(COALESCE(p_days, 30), 1)));
    v_end TIMESTAMPTZ := COALESCE(p_end_date, NOW());
    v_total_schools INT := 0;
    v_active_schools INT := 0;
    v_trial_schools INT := 0;
    v_suspended_schools INT := 0;
    v_inactive_schools INT := 0;
    v_grace_schools INT := 0;
    v_total_students INT := 0;
    v_total_teachers INT := 0;
    v_total_parents INT := 0;
    v_active_subs INT := 0;
    v_expiring_subs INT := 0;
    v_mrr NUMERIC := 0;
    v_arr NUMERIC := 0;
    v_pending_payments NUMERIC := 0;
    v_failed_payments NUMERIC := 0;
    v_pending_payments_count INT := 0;
    v_failed_payments_count INT := 0;
    v_storage_used_mb NUMERIC := 0;
    v_storage_quota_mb NUMERIC := 0;
    v_api_calls_period BIGINT := 0;
    v_api_errors_period BIGINT := 0;
    v_active_support_sessions INT := 0;
    v_open_tickets INT := 0;
    v_recent_registrations JSONB := '[]'::jsonb;
    v_recent_activity JSONB := '[]'::jsonb;
    v_growth_chart JSONB := '[]'::jsonb;
    v_revenue_chart JSONB := '[]'::jsonb;
    v_sub_breakdown JSONB := '[]'::jsonb;
    v_school_comparison JSONB := '[]'::jsonb;
    v_system_health JSONB := '[]'::jsonb;
BEGIN
    SELECT
        COUNT(*) FILTER (WHERE deleted_at IS NULL),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, 'active')) = 'active'),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, '')) IN ('trial', 'pending')),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, '')) = 'suspended'),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, '')) IN ('inactive', 'expired', 'cancelled')),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, '')) = 'grace_period')
    INTO v_total_schools, v_active_schools, v_trial_schools, v_suspended_schools, v_inactive_schools, v_grace_schools
    FROM public.schools;

    SELECT
        COUNT(*) FILTER (WHERE LOWER(role) = 'student' AND COALESCE(status, 'Active') = 'Active'),
        COUNT(*) FILTER (WHERE LOWER(role) = 'teacher' AND COALESCE(status, 'Active') = 'Active'),
        COUNT(*) FILTER (WHERE LOWER(role) = 'parent' AND COALESCE(status, 'Active') = 'Active')
    INTO v_total_students, v_total_teachers, v_total_parents
    FROM public.profiles p
    WHERE NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id);

    SELECT
        COUNT(*) FILTER (WHERE ss.status = 'active'),
        COUNT(*) FILTER (WHERE ss.status IN ('active', 'trial', 'grace_period') AND ss.current_period_end BETWEEN NOW() AND NOW() + INTERVAL '30 days'),
        COALESCE(SUM(
            CASE
                WHEN ss.status = 'active' AND ss.billing_cycle = 'monthly' THEN COALESCE(sp.price_per_month, ss.unit_price, 0)
                WHEN ss.status = 'active' AND ss.billing_cycle = 'yearly' THEN COALESCE(sp.price_per_year, ss.unit_price, 0) / 12.0
                WHEN ss.status = 'active' THEN COALESCE(ss.unit_price, 0) / 12.0
                ELSE 0
            END
        ), 0),
        COALESCE(SUM(
            CASE
                WHEN ss.status = 'active' AND ss.billing_cycle = 'monthly' THEN COALESCE(sp.price_per_month, ss.unit_price, 0) * 12.0
                WHEN ss.status = 'active' AND ss.billing_cycle = 'yearly' THEN COALESCE(sp.price_per_year, ss.unit_price, 0)
                WHEN ss.status = 'active' THEN COALESCE(ss.unit_price, 0)
                ELSE 0
            END
        ), 0)
    INTO v_active_subs, v_expiring_subs, v_mrr, v_arr
    FROM public.school_subscriptions ss
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id;

    SELECT
        COALESCE(SUM(total_amount) FILTER (WHERE status IN ('issued', 'overdue')), 0),
        COUNT(*) FILTER (WHERE status IN ('issued', 'overdue'))
    INTO v_pending_payments, v_pending_payments_count
    FROM public.subscription_invoices;

    SELECT
        COALESCE(SUM(amount) FILTER (WHERE status = 'failed'), 0),
        COUNT(*) FILTER (WHERE status = 'failed')
    INTO v_failed_payments, v_failed_payments_count
    FROM public.subscription_payments;

    SELECT
        COALESCE(SUM(file_storage_mb + db_size_mb), 0),
        GREATEST(COALESCE(SUM(quota_mb), 0), 1)
    INTO v_storage_used_mb, v_storage_quota_mb
    FROM public.school_storage_usage;

    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE status_code >= 500)
    INTO v_api_calls_period, v_api_errors_period
    FROM public.api_request_logs
    WHERE created_at BETWEEN v_start AND v_end;

    SELECT COUNT(*) INTO v_active_support_sessions
    FROM public.support_sessions
    WHERE status = 'active' AND (expires_at IS NULL OR expires_at > NOW());

    SELECT COUNT(*) INTO v_open_tickets
    FROM public.it_support_tickets
    WHERE status NOT IN ('Resolved', 'Closed');

    -- Recent school registrations
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_recent_registrations
    FROM (
        SELECT s.id, s.name, s.school_code, s.subscription_status, s.subscription_tier, s.owner_email, s.created_at,
               (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = s.id AND LOWER(p.role) = 'student') AS students_count
        FROM public.schools s
        WHERE s.deleted_at IS NULL
        ORDER BY s.created_at DESC
        LIMIT 8
    ) t;

    -- Recent platform activity (from platform_audit_logs + fallback audit_logs)
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_recent_activity
    FROM (
        SELECT id, actor_email, actor_name, actor_type, action, resource, resource_id, target_school_id, status, created_at
        FROM public.platform_audit_logs
        ORDER BY created_at DESC
        LIMIT 12
    ) t;

    -- Monthly Growth Chart (last 6 months schools & students)
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'month', TO_CHAR(m.month_dt, 'Mon YY'),
        'schools', (SELECT COUNT(*) FROM public.schools s WHERE s.deleted_at IS NULL AND s.created_at <= m.month_dt + INTERVAL '1 month' - INTERVAL '1 second'),
        'new_schools', (SELECT COUNT(*) FROM public.schools s WHERE s.deleted_at IS NULL AND date_trunc('month', s.created_at) = m.month_dt),
        'students', (SELECT COUNT(*) FROM public.profiles p WHERE LOWER(p.role) = 'student' AND p.created_at <= m.month_dt + INTERVAL '1 month' - INTERVAL '1 second')
    ) ORDER BY m.month_dt), '[]'::jsonb)
    INTO v_growth_chart
    FROM generate_series(
        date_trunc('month', NOW()) - INTERVAL '5 months',
        date_trunc('month', NOW()),
        INTERVAL '1 month'
    ) AS m(month_dt);

    -- Revenue Chart (last 6 months captured payments + active invoices)
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'month', TO_CHAR(m.month_dt, 'Mon YY'),
        'revenue', COALESCE((
            SELECT SUM(sp.amount)
            FROM public.subscription_payments sp
            WHERE sp.status = 'captured' AND date_trunc('month', sp.created_at) = m.month_dt
        ), 0),
        'invoiced', COALESCE((
            SELECT SUM(si.total_amount)
            FROM public.subscription_invoices si
            WHERE si.status <> 'void' AND date_trunc('month', si.created_at) = m.month_dt
        ), 0)
    ) ORDER BY m.month_dt), '[]'::jsonb)
    INTO v_revenue_chart
    FROM generate_series(
        date_trunc('month', NOW()) - INTERVAL '5 months',
        date_trunc('month', NOW()),
        INTERVAL '1 month'
    ) AS m(month_dt);

    -- Subscription Breakdown by Plan
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'plan_code', COALESCE(ss.plan_code, 'unassigned'),
        'plan_name', COALESCE(sp.name, INITCAP(COALESCE(ss.plan_code, 'Custom'))),
        'count', cnt,
        'active_count', active_cnt
    )), '[]'::jsonb)
    INTO v_sub_breakdown
    FROM (
        SELECT plan_code, plan_id, COUNT(*) AS cnt, COUNT(*) FILTER (WHERE status = 'active') AS active_cnt
        FROM public.school_subscriptions
        GROUP BY plan_code, plan_id
    ) ss
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id;

    -- School Comparison (top 10 schools by user count)
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_school_comparison
    FROM (
        SELECT s.id, s.name, s.school_code, s.subscription_status, s.subscription_tier,
               COUNT(p.id) FILTER (WHERE LOWER(p.role) = 'student') AS students,
               COUNT(p.id) FILTER (WHERE LOWER(p.role) = 'teacher') AS teachers,
               COUNT(p.id) FILTER (WHERE LOWER(p.role) = 'parent') AS parents,
               COALESCE(su.file_storage_mb + su.db_size_mb, 0) AS storage_mb
        FROM public.schools s
        LEFT JOIN public.profiles p ON p.school_id = s.id AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)
        LEFT JOIN public.school_storage_usage su ON su.school_id = s.id
        WHERE s.deleted_at IS NULL
        GROUP BY s.id, s.name, s.school_code, s.subscription_status, s.subscription_tier, su.file_storage_mb, su.db_size_mb
        ORDER BY students DESC, s.name ASC
        LIMIT 10
    ) t;

    -- System Health
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'service_name', isv.name,
        'status', isv.status,
        'uptime_percent', isv.uptime_percentage,
        'last_checked', isv.updated_at
    ) ORDER BY isv.name), '[]'::jsonb)
    INTO v_system_health
    FROM public.infra_services isv;

    RETURN jsonb_build_object(
        'kpis', jsonb_build_object(
            'total_schools', v_total_schools,
            'active_schools', v_active_schools,
            'trial_schools', v_trial_schools,
            'suspended_schools', v_suspended_schools,
            'inactive_schools', v_inactive_schools,
            'grace_schools', v_grace_schools,
            'total_students', v_total_students,
            'total_teachers', v_total_teachers,
            'total_parents', v_total_parents,
            'active_subscriptions', v_active_subs,
            'expiring_subscriptions', v_expiring_subs,
            'mrr', ROUND(v_mrr, 2),
            'arr', ROUND(v_arr, 2),
            'pending_payments_amount', ROUND(v_pending_payments, 2),
            'pending_payments_count', v_pending_payments_count,
            'failed_payments_amount', ROUND(v_failed_payments, 2),
            'failed_payments_count', v_failed_payments_count,
            'storage_used_mb', ROUND(v_storage_used_mb, 2),
            'storage_quota_mb', ROUND(v_storage_quota_mb, 2),
            'storage_utilization_pct', ROUND((v_storage_used_mb / v_storage_quota_mb) * 100.0, 1),
            'api_calls_period', v_api_calls_period,
            'api_errors_period', v_api_errors_period,
            'active_support_sessions', v_active_support_sessions,
            'open_tickets', v_open_tickets
        ),
        'recent_registrations', v_recent_registrations,
        'recent_activity', v_recent_activity,
        'growth_chart', v_growth_chart,
        'revenue_chart', v_revenue_chart,
        'subscription_breakdown', v_sub_breakdown,
        'school_comparison', v_school_comparison,
        'system_health', v_system_health,
        'filter_window', jsonb_build_object('start_date', v_start, 'end_date', v_end)
    );
END;
$$;

-- 5. School Directory (Paginated, Filtered, Sorted, Scope-Enforced)
CREATE OR REPLACE FUNCTION public.fn_platform_list_schools(
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_subscription_status TEXT DEFAULT NULL,
    p_plan_code TEXT DEFAULT NULL,
    p_reg_from TIMESTAMPTZ DEFAULT NULL,
    p_reg_to TIMESTAMPTZ DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_dir TEXT DEFAULT 'desc',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_all_schools BOOLEAN := TRUE;
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 20), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 20), 1), 200);
    v_total BIGINT := 0;
    v_items JSONB := '[]'::jsonb;
BEGIN
    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(all_schools_scope, TRUE) INTO v_all_schools
        FROM public.platform_users WHERE id = p_actor_id LIMIT 1;
    END IF;

    WITH scoped AS (
        SELECT
            s.id,
            s.name,
            s.school_code,
            s.school_email,
            s.phone,
            s.address,
            s.board,
            s.logo_url,
            s.custom_domain,
            s.owner_name,
            s.owner_email,
            COALESCE(ss.status, s.subscription_status, 'active') AS status,
            COALESCE(ss.plan_code, s.subscription_tier, 'premium') AS plan_code,
            COALESCE(sp.name, INITCAP(COALESCE(ss.plan_code, s.subscription_tier, 'Premium'))) AS plan_name,
            ss.billing_cycle,
            ss.current_period_start,
            ss.current_period_end,
            ss.grace_period_ends_at,
            s.max_students,
            s.suspended_reason,
            s.suspended_at,
            s.created_at,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = s.id AND LOWER(p.role) = 'student' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS students_count,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = s.id AND LOWER(p.role) = 'teacher' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS teachers_count,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = s.id AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS total_users_count,
            COALESCE(su.file_storage_mb + su.db_size_mb, 0) AS storage_used_mb
        FROM public.schools s
        LEFT JOIN public.school_subscriptions ss ON ss.school_id = s.id
        LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
        LEFT JOIN public.school_storage_usage su ON su.school_id = s.id
        WHERE s.deleted_at IS NULL
          AND (
              v_all_schools = TRUE
              OR p_actor_id IS NULL
              OR EXISTS (
                  SELECT 1 FROM public.platform_user_school_scopes uss
                  WHERE uss.platform_user_id = p_actor_id AND uss.school_id = s.id
              )
          )
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR s.name ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.school_code, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.owner_email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.school_email, '') ILIKE '%' || TRIM(p_search) || '%'
          )
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(COALESCE(ss.status, s.subscription_status, 'active')) = LOWER(p_status))
          AND (NULLIF(TRIM(p_subscription_status), '') IS NULL OR LOWER(p_subscription_status) = 'all' OR LOWER(COALESCE(ss.status, s.subscription_status, 'active')) = LOWER(p_subscription_status))
          AND (NULLIF(TRIM(p_plan_code), '') IS NULL OR LOWER(p_plan_code) = 'all' OR LOWER(COALESCE(ss.plan_code, s.subscription_tier, '')) = LOWER(p_plan_code))
          AND (p_reg_from IS NULL OR s.created_at >= p_reg_from)
          AND (p_reg_to IS NULL OR s.created_at <= p_reg_to)
    )
    SELECT
        (SELECT COUNT(*) FROM scoped),
        COALESCE((
            SELECT jsonb_agg(row_to_json(paged))
            FROM (
                SELECT *
                FROM scoped
                ORDER BY
                    CASE WHEN LOWER(p_sort_by) = 'name' AND LOWER(p_sort_dir) = 'asc' THEN name END ASC,
                    CASE WHEN LOWER(p_sort_by) = 'name' AND LOWER(p_sort_dir) <> 'asc' THEN name END DESC,
                    CASE WHEN LOWER(p_sort_by) = 'students_count' AND LOWER(p_sort_dir) = 'asc' THEN students_count END ASC,
                    CASE WHEN LOWER(p_sort_by) = 'students_count' AND LOWER(p_sort_dir) <> 'asc' THEN students_count END DESC,
                    CASE WHEN LOWER(p_sort_by) = 'status' AND LOWER(p_sort_dir) = 'asc' THEN status END ASC,
                    CASE WHEN LOWER(p_sort_by) = 'status' AND LOWER(p_sort_dir) <> 'asc' THEN status END DESC,
                    CASE WHEN LOWER(p_sort_dir) = 'asc' THEN created_at END ASC,
                    created_at DESC
                LIMIT v_limit OFFSET v_offset
            ) paged
        ), '[]'::jsonb)
    INTO v_total, v_items;

    RETURN jsonb_build_object(
        'items', v_items,
        'total', v_total,
        'page', GREATEST(COALESCE(p_page, 1), 1),
        'page_size', v_limit
    );
END;
$$;

-- 6. Register School + Create Subscription + Invite School Admin (No Manual Passwords)
CREATE OR REPLACE FUNCTION public.fn_platform_register_school_and_invite(
    p_name TEXT,
    p_school_code TEXT,
    p_address TEXT,
    p_phone TEXT,
    p_school_email TEXT,
    p_board TEXT,
    p_admin_name TEXT,
    p_admin_email TEXT,
    p_admin_phone TEXT,
    p_plan_code TEXT,
    p_billing_cycle TEXT,
    p_custom_domain TEXT,
    p_branding JSONB,
    p_academic_config JSONB,
    p_feature_overrides JSONB,
    p_invitation_token_hash TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_school_id UUID := gen_random_uuid();
    v_plan RECORD;
    v_sub_id UUID;
    v_status TEXT;
    v_period_end TIMESTAMPTZ;
    v_trial_end TIMESTAMPTZ := NULL;
    v_inv_id UUID;
    v_clean_code TEXT;
    v_ov JSONB;
BEGIN
    IF NULLIF(TRIM(p_name), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'School name is required');
    END IF;
    IF EXISTS (SELECT 1 FROM public.schools WHERE LOWER(TRIM(name)) = LOWER(TRIM(p_name)) AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'A school with this name already exists');
    END IF;

    v_clean_code := COALESCE(NULLIF(UPPER(TRIM(p_school_code)), ''), 'SCH-' || UPPER(SUBSTRING(REPLACE(v_school_id::text, '-', '') FROM 1 FOR 6)));
    IF EXISTS (SELECT 1 FROM public.schools WHERE UPPER(TRIM(school_code)) = v_clean_code AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'School code already exists');
    END IF;

    SELECT * INTO v_plan FROM public.subscription_plans WHERE LOWER(code) = LOWER(COALESCE(p_plan_code, 'premium')) LIMIT 1;
    IF NOT FOUND THEN
        SELECT * INTO v_plan FROM public.subscription_plans WHERE COALESCE(plan_type, 'erp') = 'erp' ORDER BY sort_order LIMIT 1;
    END IF;

    IF LOWER(COALESCE(p_billing_cycle, 'trial')) = 'trial' THEN
        v_status := 'trial';
        v_trial_end := NOW() + make_interval(days => GREATEST(COALESCE(v_plan.trial_days, 14), 1));
        v_period_end := v_trial_end;
    ELSIF LOWER(p_billing_cycle) = 'monthly' THEN
        v_status := 'active';
        v_period_end := NOW() + INTERVAL '30 days';
    ELSE
        v_status := 'active';
        v_period_end := NOW() + INTERVAL '365 days';
    END IF;

    INSERT INTO public.schools (
        id, name, school_code, school_email, address, phone, board, custom_domain,
        branding, academic_config, subscription_status, subscription_tier,
        subscription_start_date, subscription_end_date, max_students,
        owner_name, owner_email, activated_at, created_by
    )
    VALUES (
        v_school_id, TRIM(p_name), v_clean_code, NULLIF(TRIM(p_school_email), ''), p_address, p_phone,
        COALESCE(NULLIF(TRIM(p_board), ''), 'CBSE'), NULLIF(TRIM(p_custom_domain), ''),
        COALESCE(p_branding, '{}'::jsonb), COALESCE(p_academic_config, '{}'::jsonb),
        v_status, COALESCE(v_plan.code, 'premium'), NOW(), v_period_end,
        COALESCE(v_plan.max_students, 500), TRIM(p_admin_name), LOWER(TRIM(p_admin_email)),
        NOW(), p_actor_id
    );

    INSERT INTO public.school_subscriptions (
        school_id, plan_id, plan_code, billing_cycle, status,
        trial_starts_at, trial_ends_at, current_period_start, current_period_end,
        grace_period_days, unit_price, created_by
    )
    VALUES (
        v_school_id, v_plan.id, COALESCE(v_plan.code, 'premium'),
        COALESCE(LOWER(p_billing_cycle), 'trial'), v_status,
        CASE WHEN v_status = 'trial' THEN NOW() ELSE NULL END, v_trial_end,
        NOW(), v_period_end, COALESCE(v_plan.grace_period_days, 7),
        CASE WHEN LOWER(p_billing_cycle) = 'monthly' THEN COALESCE(v_plan.price_per_month, 0) ELSE COALESCE(v_plan.price_per_year, 0) END,
        p_actor_id
    )
    RETURNING id INTO v_sub_id;

    INSERT INTO public.school_storage_usage (school_id, quota_mb)
    VALUES (v_school_id, COALESCE(v_plan.max_storage_mb, 5120))
    ON CONFLICT (school_id) DO NOTHING;

    -- Optional feature overrides provided at registration
    IF p_feature_overrides IS NOT NULL AND jsonb_typeof(p_feature_overrides) = 'array' THEN
        FOR v_ov IN SELECT * FROM jsonb_array_elements(p_feature_overrides) LOOP
            INSERT INTO public.school_feature_overrides (school_id, feature_key, is_enabled, limit_override, reason, updated_by)
            VALUES (
                v_school_id,
                v_ov->>'feature_key',
                (v_ov->>'is_enabled')::boolean,
                NULLIF(v_ov->>'limit_override', '')::int,
                COALESCE(v_ov->>'reason', 'Initial onboarding configuration'),
                p_actor_id
            )
            ON CONFLICT (school_id, feature_key) DO UPDATE SET
                is_enabled = EXCLUDED.is_enabled,
                limit_override = EXCLUDED.limit_override;
        END LOOP;
    END IF;

    -- Create secure invitation record
    INSERT INTO public.school_admin_invitations (
        school_id, email, full_name, phone, role_name, invitation_token_hash, expires_at, invited_by
    )
    VALUES (
        v_school_id, LOWER(TRIM(p_admin_email)), TRIM(p_admin_name), p_admin_phone, 'admin',
        p_invitation_token_hash, NOW() + INTERVAL '72 hours', p_actor_id
    )
    RETURNING id INTO v_inv_id;

    INSERT INTO public.subscription_events (school_id, subscription_id, event_type, new_plan, new_status, actor_id, reason)
    VALUES (v_school_id, v_sub_id, 'created', COALESCE(v_plan.code, 'premium'), v_status, p_actor_id, 'School registered via Platform Portal');

    RETURN jsonb_build_object(
        'success', TRUE,
        'school_id', v_school_id,
        'school_code', v_clean_code,
        'subscription_id', v_sub_id,
        'invitation_id', v_inv_id,
        'status', v_status
    );
END;
$$;

-- 7. School Detail (All 11 Tabs Payload)
CREATE OR REPLACE FUNCTION public.fn_platform_get_school_detail(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_school JSONB;
    v_sub JSONB;
    v_usage JSONB;
    v_features JSONB;
    v_config JSONB;
    v_tickets JSONB;
    v_access_history JSONB;
    v_agreements JSONB;
    v_data_mgmt JSONB;
    v_invitations JSONB;
    v_invoices JSONB;
BEGIN
    SELECT row_to_json(s)::jsonb INTO v_school
    FROM public.schools s WHERE s.id = p_school_id AND s.deleted_at IS NULL;
    IF v_school IS NULL THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    SELECT jsonb_build_object(
        'subscription', row_to_json(ss),
        'plan', row_to_json(sp)
    ) INTO v_sub
    FROM public.school_subscriptions ss
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
    WHERE ss.school_id = p_school_id;

    SELECT jsonb_build_object(
        'students', (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = p_school_id AND LOWER(p.role) = 'student' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)),
        'teachers', (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = p_school_id AND LOWER(p.role) = 'teacher' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)),
        'parents', (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = p_school_id AND LOWER(p.role) = 'parent' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)),
        'staff', (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = p_school_id AND LOWER(p.role) NOT IN ('student', 'parent', 'teacher') AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)),
        'storage', COALESCE((SELECT row_to_json(su)::jsonb FROM public.school_storage_usage su WHERE su.school_id = p_school_id), '{}'::jsonb),
        'daily_metrics', COALESCE((
            SELECT jsonb_agg(row_to_json(m) ORDER BY m.metric_date DESC)
            FROM (SELECT * FROM public.school_usage_metrics WHERE school_id = p_school_id ORDER BY metric_date DESC LIMIT 30) m
        ), '[]'::jsonb)
    ) INTO v_usage;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'feature_key', sf.feature_key,
        'feature_name', sf.feature_name,
        'category', sf.category,
        'value_type', sf.value_type,
        'plan_enabled', COALESCE(spf.is_enabled, FALSE),
        'plan_limit', spf.limit_value,
        'override_enabled', sfo.is_enabled,
        'override_limit', sfo.limit_override,
        'effective_enabled', COALESCE(sfo.is_enabled, spf.is_enabled, FALSE),
        'effective_limit', COALESCE(sfo.limit_override, spf.limit_value, sf.default_limit),
        'override_reason', sfo.reason,
        'override_expires_at', sfo.expires_at
    ) ORDER BY sf.display_order), '[]'::jsonb)
    INTO v_features
    FROM public.subscription_features sf
    LEFT JOIN public.school_subscriptions ss ON ss.school_id = p_school_id
    LEFT JOIN public.subscription_plan_features spf ON spf.plan_id = ss.plan_id AND spf.feature_key = sf.feature_key
    LEFT JOIN public.school_feature_overrides sfo ON sfo.school_id = p_school_id AND sfo.feature_key = sf.feature_key
        AND (sfo.expires_at IS NULL OR sfo.expires_at > NOW());

    SELECT COALESCE((SELECT row_to_json(sc)::jsonb FROM public.system_configurations sc WHERE sc.school_id = p_school_id LIMIT 1), '{}'::jsonb) INTO v_config;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(t) ORDER BY t.created_at DESC)
        FROM (SELECT id, ticket_code, subject, category, priority, status, escalation_level, created_at, updated_at FROM public.it_support_tickets WHERE school_id = p_school_id ORDER BY created_at DESC LIMIT 25) t
    ), '[]'::jsonb) INTO v_tickets;

    SELECT COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', ssess.id,
            'session_code', ssess.session_code,
            'actor_name', pu.full_name,
            'actor_email', pu.email,
            'reason', ssess.reason,
            'status', ssess.status,
            'started_at', ssess.started_at,
            'expires_at', ssess.expires_at,
            'ended_at', ssess.ended_at
        ) ORDER BY ssess.created_at DESC)
        FROM public.support_sessions ssess
        JOIN public.platform_users pu ON pu.id = ssess.platform_user_id
        WHERE ssess.school_id = p_school_id
        LIMIT 30
    ), '[]'::jsonb) INTO v_access_history;

    SELECT COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'agreement_code', sa.code,
            'title', sa.title,
            'agreement_type', sa.agreement_type,
            'current_version', av.version_number,
            'accepted', (aa.id IS NOT NULL),
            'accepted_at', aa.accepted_at,
            'accepted_by_email', aa.accepted_by_email
        ) ORDER BY sa.title)
        FROM public.school_agreements sa
        LEFT JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
        LEFT JOIN public.agreement_acceptances aa ON aa.school_id = p_school_id AND aa.version_id = av.id
    ), '[]'::jsonb) INTO v_agreements;

    SELECT jsonb_build_object(
        'storage', COALESCE((SELECT row_to_json(su)::jsonb FROM public.school_storage_usage su WHERE su.school_id = p_school_id), '{}'::jsonb),
        'backups', COALESCE((SELECT jsonb_agg(row_to_json(b)) FROM (SELECT * FROM public.backup_records WHERE school_id = p_school_id OR scope = 'full_platform' ORDER BY created_at DESC LIMIT 10) b), '[]'::jsonb),
        'deletion_requests', COALESCE((SELECT jsonb_agg(row_to_json(dr)) FROM (SELECT * FROM public.data_deletion_requests WHERE school_id = p_school_id ORDER BY created_at DESC LIMIT 10) dr), '[]'::jsonb),
        'access_requests', COALESCE((SELECT jsonb_agg(row_to_json(ar)) FROM (SELECT * FROM public.data_access_requests WHERE school_id = p_school_id ORDER BY created_at DESC LIMIT 10) ar), '[]'::jsonb)
    ) INTO v_data_mgmt;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(inv) ORDER BY inv.created_at DESC)
        FROM (SELECT id, email, full_name, status, expires_at, accepted_at, created_at FROM public.school_admin_invitations WHERE school_id = p_school_id LIMIT 10) inv
    ), '[]'::jsonb) INTO v_invitations;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(si) ORDER BY si.created_at DESC)
        FROM (SELECT * FROM public.subscription_invoices WHERE school_id = p_school_id LIMIT 20) si
    ), '[]'::jsonb) INTO v_invoices;

    RETURN jsonb_build_object(
        'found', TRUE,
        'school', v_school,
        'subscription_bundle', COALESCE(v_sub, '{}'::jsonb),
        'usage', v_usage,
        'features', v_features,
        'configuration', v_config,
        'tickets', v_tickets,
        'access_history', v_access_history,
        'agreements', v_agreements,
        'data_management', v_data_mgmt,
        'invitations', v_invitations,
        'invoices', v_invoices
    );
END;
$$;

-- 8. School Status Transition (Activate / Suspend with Reason / Reactivate)
CREATE OR REPLACE FUNCTION public.fn_platform_update_school_status(
    p_school_id UUID,
    p_action TEXT,
    p_reason TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_prev_status TEXT;
    v_new_status TEXT;
BEGIN
    SELECT COALESCE(subscription_status, 'active') INTO v_prev_status
    FROM public.schools WHERE id = p_school_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'School not found');
    END IF;

    IF LOWER(p_action) = 'suspend' THEN
        IF NULLIF(TRIM(p_reason), '') IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Suspension reason is mandatory');
        END IF;
        v_new_status := 'suspended';
        UPDATE public.schools
        SET subscription_status = 'suspended',
            suspended_at = NOW(),
            suspended_reason = TRIM(p_reason),
            suspended_by = p_actor_id,
            updated_at = NOW(),
            updated_by = p_actor_id
        WHERE id = p_school_id;
    ELSIF LOWER(p_action) IN ('activate', 'reactivate') THEN
        v_new_status := 'active';
        UPDATE public.schools
        SET subscription_status = 'active',
            suspended_at = NULL,
            suspended_reason = NULL,
            suspended_by = NULL,
            activated_at = COALESCE(activated_at, NOW()),
            updated_at = NOW(),
            updated_by = p_actor_id
        WHERE id = p_school_id;
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid action. Use activate, suspend, or reactivate.');
    END IF;

    UPDATE public.school_subscriptions
    SET status = v_new_status, updated_at = NOW(), updated_by = p_actor_id
    WHERE school_id = p_school_id;

    INSERT INTO public.subscription_events (school_id, event_type, previous_status, new_status, actor_id, reason)
    VALUES (p_school_id, LOWER(p_action), v_prev_status, v_new_status, p_actor_id, p_reason);

    RETURN jsonb_build_object('success', TRUE, 'previous_status', v_prev_status, 'new_status', v_new_status);
END;
$$;

-- 9. School Users Directory Overview (Strictly excludes Platform-Only users)
CREATE OR REPLACE FUNCTION public.fn_platform_list_school_users(
    p_school_id UUID DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_role TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 25
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 25), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 25), 1), 200);
    v_total BIGINT := 0;
    v_items JSONB := '[]'::jsonb;
BEGIN
    WITH filtered AS (
        SELECT
            p.id,
            p.user_id,
            p.full_name,
            p.email,
            p.phone,
            p.role,
            p.class,
            p.department,
            p.designation,
            COALESCE(p.status, 'Active') AS status,
            p.school_id,
            s.name AS school_name,
            s.school_code,
            p.last_login,
            p.created_at
        FROM public.profiles p
        JOIN public.schools s ON s.id = p.school_id AND s.deleted_at IS NULL
        WHERE NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)
          AND LOWER(COALESCE(p.role, '')) NOT IN ('super_admin', 'superadmin', 'platform_owner')
          AND (p_school_id IS NULL OR p.school_id = p_school_id)
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR p.full_name ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(p.email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(p.user_id, '') ILIKE '%' || TRIM(p_search) || '%'
          )
          AND (NULLIF(TRIM(p_role), '') IS NULL OR LOWER(p_role) = 'all' OR LOWER(p.role) = LOWER(p_role))
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(COALESCE(p.status, 'Active')) = LOWER(p_status))
    )
    SELECT
        (SELECT COUNT(*) FROM filtered),
        COALESCE((SELECT jsonb_agg(row_to_json(t)) FROM (SELECT * FROM filtered ORDER BY created_at DESC LIMIT v_limit OFFSET v_offset) t), '[]'::jsonb)
    INTO v_total, v_items;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', GREATEST(COALESCE(p_page, 1), 1), 'page_size', v_limit);
END;
$$;

-- 10. Platform Users Management
CREATE OR REPLACE FUNCTION public.fn_platform_list_users(
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_role_code TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', pu.id,
        'email', pu.email,
        'full_name', pu.full_name,
        'phone', pu.phone,
        'department', pu.department,
        'designation', pu.designation,
        'status', pu.status,
        'is_platform_owner', pu.is_platform_owner,
        'mfa_enabled', pu.mfa_enabled,
        'mfa_enforced', pu.mfa_enforced,
        'all_schools_scope', pu.all_schools_scope,
        'last_login_at', pu.last_login_at,
        'last_login_ip', pu.last_login_ip,
        'created_at', pu.created_at,
        'roles', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('id', r.id, 'code', r.code, 'display_name', r.display_name, 'is_system_owner', r.is_system_owner))
            FROM public.platform_user_roles pur
            JOIN public.platform_roles r ON r.id = pur.role_id
            WHERE pur.platform_user_id = pu.id AND pur.is_active = TRUE
        ), '[]'::jsonb),
        'scoped_schools', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'school_code', s.school_code))
            FROM public.platform_user_school_scopes uss
            JOIN public.schools s ON s.id = uss.school_id
            WHERE uss.platform_user_id = pu.id
        ), '[]'::jsonb),
        'active_sessions_count', (
            SELECT COUNT(*) FROM public.platform_admin_sessions pas
            WHERE pas.platform_user_id = pu.id AND pas.is_active = TRUE AND pas.expires_at > NOW()
        )
    ) ORDER BY pu.is_platform_owner DESC, pu.created_at DESC), '[]'::jsonb)
    FROM public.platform_users pu
    WHERE pu.deleted_at IS NULL
      AND (
          NULLIF(TRIM(p_search), '') IS NULL
          OR pu.full_name ILIKE '%' || TRIM(p_search) || '%'
          OR pu.email ILIKE '%' || TRIM(p_search) || '%'
      )
      AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(pu.status) = LOWER(p_status))
      AND (
          NULLIF(TRIM(p_role_code), '') IS NULL
          OR LOWER(p_role_code) = 'all'
          OR EXISTS (
              SELECT 1 FROM public.platform_user_roles pur
              JOIN public.platform_roles r ON r.id = pur.role_id
              WHERE pur.platform_user_id = pu.id AND pur.is_active = TRUE AND UPPER(r.code) = UPPER(p_role_code)
          )
      );
$$;

-- 11. Platform Roles & Permission Matrix Procedures
CREATE OR REPLACE FUNCTION public.fn_platform_list_roles()
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'roles', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', r.id,
                'code', r.code,
                'name', r.name,
                'display_name', r.display_name,
                'description', r.description,
                'hierarchy_level', r.hierarchy_level,
                'is_system_owner', r.is_system_owner,
                'is_system_role', r.is_system_role,
                'is_active', r.is_active,
                'users_count', (SELECT COUNT(*) FROM public.platform_user_roles pur WHERE pur.role_id = r.id AND pur.is_active = TRUE),
                'permissions_count', (SELECT COUNT(*) FROM public.platform_role_permissions rp WHERE rp.role_id = r.id AND rp.effect = 'allow'),
                'allowed_keys', COALESCE((SELECT jsonb_agg(rp.permission_key) FROM public.platform_role_permissions rp WHERE rp.role_id = r.id AND rp.effect = 'allow'), '[]'::jsonb)
            ) ORDER BY r.hierarchy_level, r.code)
            FROM public.platform_roles r
        ), '[]'::jsonb),
        'catalog', COALESCE((
            SELECT jsonb_agg(row_to_json(p) ORDER BY p.display_order, p.permission_key)
            FROM public.platform_permissions p
        ), '[]'::jsonb)
    );
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_save_role_matrix(
    p_role_id UUID,
    p_permission_keys TEXT[],
    p_actor_id UUID,
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_role RECORD;
    v_actor_is_owner BOOLEAN := FALSE;
    v_prev JSONB;
BEGIN
    SELECT * INTO v_role FROM public.platform_roles WHERE id = p_role_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Role not found');
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM public.platform_user_roles pur
        JOIN public.platform_roles r ON r.id = pur.role_id
        WHERE pur.platform_user_id = p_actor_id AND pur.is_active = TRUE AND r.is_system_owner = TRUE
    ) INTO v_actor_is_owner;

    IF v_role.is_system_owner AND NOT v_actor_is_owner THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Only an active Platform Owner can modify the PLATFORM_OWNER role');
    END IF;

    SELECT COALESCE(jsonb_agg(permission_key), '[]'::jsonb) INTO v_prev
    FROM public.platform_role_permissions WHERE role_id = p_role_id AND effect = 'allow';

    DELETE FROM public.platform_role_permissions WHERE role_id = p_role_id;

    INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect, granted_by)
    SELECT p_role_id, p.id, p.permission_key, 'allow', p_actor_id
    FROM public.platform_permissions p
    WHERE p.permission_key = ANY(COALESCE(p_permission_keys, ARRAY[]::text[]));

    INSERT INTO public.platform_role_change_history (role_id, role_code, actor_id, action, previous_state, new_state, reason)
    VALUES (
        p_role_id, v_role.code, p_actor_id, 'update_matrix',
        jsonb_build_object('permissions', v_prev),
        jsonb_build_object('permissions', to_jsonb(COALESCE(p_permission_keys, ARRAY[]::text[]))),
        p_reason
    );

    RETURN jsonb_build_object('success', TRUE, 'role_id', p_role_id, 'permissions_count', COALESCE(array_length(p_permission_keys, 1), 0));
END;
$$;

COMMIT;
