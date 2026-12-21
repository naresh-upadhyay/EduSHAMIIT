-- ============================================================================
-- Migration 030: Partner-Scoped Dashboard & Analytics Stored Procedures
-- ============================================================================
DROP FUNCTION IF EXISTS public.fn_platform_get_dashboard_summary(integer, timestamp with time zone, timestamp with time zone, text, text);
CREATE OR REPLACE FUNCTION public.fn_platform_get_dashboard_summary(p_days integer DEFAULT 30, p_start_date timestamp with time zone DEFAULT NULL::timestamp with time zone, p_end_date timestamp with time zone DEFAULT NULL::timestamp with time zone, p_sort_by text DEFAULT 'students'::text, p_sort_order text DEFAULT 'DESC'::text, p_partner_id uuid DEFAULT NULL::uuid, p_is_root boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_global BOOLEAN := (p_is_root = TRUE AND p_partner_id IS NULL);
    v_start TIMESTAMPTZ := COALESCE(p_start_date, NOW() - make_interval(days => GREATEST(COALESCE(p_days, 30), 1)));
    v_end TIMESTAMPTZ := COALESCE(p_end_date, NOW());
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'students');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_order, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_total_institutes INT := 0;
    v_active_institutes INT := 0;
    v_trial_institutes INT := 0;
    v_suspended_institutes INT := 0;
    v_inactive_institutes INT := 0;
    v_grace_institutes INT := 0;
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
    v_institute_comparison JSONB := '[]'::jsonb;
    v_system_health JSONB := '[]'::jsonb;
BEGIN
    SELECT
        COUNT(*) FILTER (WHERE deleted_at IS NULL),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, 'active')) = 'active'),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, '')) IN ('trial', 'pending')),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, '')) = 'suspended'),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, '')) IN ('inactive', 'expired', 'cancelled')),
        COUNT(*) FILTER (WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, '')) = 'grace_period')
    INTO v_total_institutes, v_active_institutes, v_trial_institutes, v_suspended_institutes, v_inactive_institutes, v_grace_institutes
    FROM public.institutes
    WHERE (v_global OR partner_id = p_partner_id);

    SELECT
        COUNT(*) FILTER (WHERE LOWER(role) = 'student' AND COALESCE(status, 'Active') = 'Active'),
        COUNT(*) FILTER (WHERE LOWER(role) = 'teacher' AND COALESCE(status, 'Active') = 'Active'),
        COUNT(*) FILTER (WHERE LOWER(role) = 'parent' AND COALESCE(status, 'Active') = 'Active')
    INTO v_total_students, v_total_teachers, v_total_parents
    FROM public.profiles p
    JOIN public.institutes s_pf ON s_pf.id = p.institute_id AND s_pf.deleted_at IS NULL
    WHERE NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)
      AND (v_global OR s_pf.partner_id = p_partner_id);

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
    FROM public.institute_subscriptions ss
    JOIN public.institutes s_ss ON s_ss.id = ss.institute_id AND s_ss.deleted_at IS NULL
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
    WHERE (v_global OR s_ss.partner_id = p_partner_id);

    SELECT
        COALESCE(SUM(si_t.total_amount) FILTER (WHERE si_t.status IN ('issued', 'overdue')), 0),
        COUNT(*) FILTER (WHERE si_t.status IN ('issued', 'overdue'))
    INTO v_pending_payments, v_pending_payments_count
    FROM public.subscription_invoices si_t
    JOIN public.institutes s_inv ON s_inv.id = si_t.institute_id AND s_inv.deleted_at IS NULL
    WHERE (v_global OR s_inv.partner_id = p_partner_id);

    SELECT
        COALESCE(SUM(sp_t.amount) FILTER (WHERE sp_t.status = 'failed'), 0),
        COUNT(*) FILTER (WHERE sp_t.status = 'failed')
    INTO v_failed_payments, v_failed_payments_count
    FROM public.subscription_payments sp_t
    JOIN public.institutes s_pay ON s_pay.id = sp_t.institute_id AND s_pay.deleted_at IS NULL
    WHERE (v_global OR s_pay.partner_id = p_partner_id);

    SELECT
        COALESCE(SUM(su_t.file_storage_mb + su_t.db_size_mb), 0),
        GREATEST(COALESCE(SUM(su_t.quota_mb), 0), 1)
    INTO v_storage_used_mb, v_storage_quota_mb
    FROM public.institute_storage_usage su_t
    JOIN public.institutes s_su ON s_su.id = su_t.institute_id AND s_su.deleted_at IS NULL
    WHERE (v_global OR s_su.partner_id = p_partner_id);

    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE status_code >= 500)
    INTO v_api_calls_period, v_api_errors_period
    FROM public.api_request_logs
    WHERE created_at BETWEEN v_start AND v_end;

    SELECT COUNT(*) INTO v_active_support_sessions
    FROM public.support_sessions sup_s
    JOIN public.institutes s_sup ON s_sup.id = sup_s.institute_id AND s_sup.deleted_at IS NULL
    WHERE sup_s.status = 'active' AND (sup_s.expires_at IS NULL OR sup_s.expires_at > NOW())
      AND (v_global OR s_sup.partner_id = p_partner_id);

    SELECT COUNT(*) INTO v_open_tickets
    FROM public.it_support_tickets tkt
    LEFT JOIN public.institutes s_tkt ON s_tkt.id = tkt.institute_id
    WHERE tkt.status NOT IN ('Resolved', 'Closed')
      AND (v_global OR s_tkt.partner_id = p_partner_id);

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_recent_registrations
    FROM (
        SELECT s.id, s.name, s.institute_code, s.subscription_status, s.subscription_tier, s.owner_email, s.created_at,
               (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND LOWER(p.role) = 'student') AS students_count
        FROM public.institutes s
        WHERE s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id)
        ORDER BY s.created_at DESC
        LIMIT 8
    ) t;

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_recent_activity
    FROM (
        SELECT pal.id, pal.actor_email, pal.actor_name, pal.actor_type, pal.action, pal.resource, pal.resource_id, pal.target_institute_id, pal.status, pal.created_at
        FROM public.platform_audit_logs pal
        LEFT JOIN public.institutes s_pal ON s_pal.id = pal.target_institute_id
        WHERE (v_global OR pal.partner_id = p_partner_id OR s_pal.partner_id = p_partner_id)
        ORDER BY pal.created_at DESC
        LIMIT 12
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'month', TO_CHAR(m.month_dt, 'Mon YY'),
        'institutes', (SELECT COUNT(*) FROM public.institutes s WHERE s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id) AND s.created_at <= m.month_dt + INTERVAL '1 month' - INTERVAL '1 second'),
        'new_institutes', (SELECT COUNT(*) FROM public.institutes s WHERE s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id) AND date_trunc('month', s.created_at) = m.month_dt),
        'students', (SELECT COUNT(*) FROM public.profiles p JOIN public.institutes s_gc ON s_gc.id = p.institute_id AND s_gc.deleted_at IS NULL WHERE LOWER(p.role) = 'student' AND (v_global OR s_gc.partner_id = p_partner_id) AND p.created_at <= m.month_dt + INTERVAL '1 month' - INTERVAL '1 second')
    ) ORDER BY m.month_dt), '[]'::jsonb)
    INTO v_growth_chart
    FROM generate_series(
        date_trunc('month', NOW()) - INTERVAL '5 months',
        date_trunc('month', NOW()),
        INTERVAL '1 month'
    ) AS m(month_dt);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'month', TO_CHAR(m.month_dt, 'Mon YY'),
        'revenue', COALESCE((
            SELECT SUM(sp.amount)
            FROM public.subscription_payments sp
            JOIN public.institutes s_rc ON s_rc.id = sp.institute_id AND s_rc.deleted_at IS NULL
            WHERE sp.status = 'captured' AND (v_global OR s_rc.partner_id = p_partner_id) AND date_trunc('month', sp.created_at) = m.month_dt
        ), 0),
        'invoiced', COALESCE((
            SELECT SUM(si.total_amount)
            FROM public.subscription_invoices si
            JOIN public.institutes s_ri ON s_ri.id = si.institute_id AND s_ri.deleted_at IS NULL
            WHERE si.status <> 'void' AND (v_global OR s_ri.partner_id = p_partner_id) AND date_trunc('month', si.created_at) = m.month_dt
        ), 0)
    ) ORDER BY m.month_dt), '[]'::jsonb)
    INTO v_revenue_chart
    FROM generate_series(
        date_trunc('month', NOW()) - INTERVAL '5 months',
        date_trunc('month', NOW()),
        INTERVAL '1 month'
    ) AS m(month_dt);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'plan_code', COALESCE(ss.plan_code, 'unassigned'),
        'plan_name', COALESCE(sp.name, INITCAP(COALESCE(ss.plan_code, 'Custom'))),
        'count', cnt,
        'active_count', active_cnt
    )), '[]'::jsonb)
    INTO v_sub_breakdown
    FROM (
        SELECT ss_b.plan_code, ss_b.plan_id, COUNT(*) AS cnt, COUNT(*) FILTER (WHERE ss_b.status = 'active') AS active_cnt
        FROM public.institute_subscriptions ss_b
        JOIN public.institutes s_sb ON s_sb.id = ss_b.institute_id AND s_sb.deleted_at IS NULL
        WHERE (v_global OR s_sb.partner_id = p_partner_id)
        GROUP BY ss_b.plan_code, ss_b.plan_id
    ) ss
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id;

    WITH comp AS (
        SELECT s.id, s.name, s.institute_code, s.subscription_status, s.subscription_tier,
               COUNT(p.id) FILTER (WHERE LOWER(p.role) = 'student') AS students,
               COUNT(p.id) FILTER (WHERE LOWER(p.role) = 'teacher') AS teachers,
               COUNT(p.id) FILTER (WHERE LOWER(p.role) = 'parent') AS parents,
               COALESCE(su.file_storage_mb + su.db_size_mb, 0) AS storage_mb
        FROM public.institutes s
        LEFT JOIN public.profiles p ON p.institute_id = s.id AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)
        LEFT JOIN public.institute_storage_usage su ON su.institute_id = s.id
        WHERE s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id)
        GROUP BY s.id, s.name, s.institute_code, s.subscription_status, s.subscription_tier, su.file_storage_mb, su.db_size_mb
    )
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_institute_comparison
    FROM (
        SELECT * FROM comp
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'name' THEN LOWER(COALESCE(name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'name' THEN LOWER(COALESCE(name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'institute_code' THEN LOWER(COALESCE(institute_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'institute_code' THEN LOWER(COALESCE(institute_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('status', 'subscription_status') THEN LOWER(COALESCE(subscription_status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('status', 'subscription_status') THEN LOWER(COALESCE(subscription_status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('plan', 'subscription_tier') THEN LOWER(COALESCE(subscription_tier, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('plan', 'subscription_tier') THEN LOWER(COALESCE(subscription_tier, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'students' THEN students END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'students' THEN students END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'teachers' THEN teachers END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'teachers' THEN teachers END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'parents' THEN parents END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'parents' THEN parents END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'storage_mb' THEN storage_mb END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'storage_mb' THEN storage_mb END DESC NULLS LAST,
            students DESC, name ASC
        LIMIT 10
    ) t;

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
            'total_institutes', v_total_institutes,
            'active_institutes', v_active_institutes,
            'trial_institutes', v_trial_institutes,
            'suspended_institutes', v_suspended_institutes,
            'inactive_institutes', v_inactive_institutes,
            'grace_institutes', v_grace_institutes,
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
        'institute_comparison', v_institute_comparison,
        'system_health', v_system_health,
        'filter_window', jsonb_build_object('start_date', v_start, 'end_date', v_end)
    );
END;
$function$;


DROP FUNCTION IF EXISTS public.fn_platform_get_analytics(integer);
CREATE OR REPLACE FUNCTION public.fn_platform_get_analytics(p_days integer DEFAULT 90, p_partner_id uuid DEFAULT NULL::uuid, p_is_root boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_global BOOLEAN := (p_is_root = TRUE AND p_partner_id IS NULL);
    v_months_back INT := CASE WHEN COALESCE(p_days, 90) >= 365 THEN 11 ELSE 5 END;
    v_institute_growth JSONB;
    v_churn_summary JSONB;
    v_feature_adoption JSONB;
    v_payment_failures JSONB;
    v_storage_top JSONB;
    v_rev_by_plan JSONB;
    v_mrr_movement JSONB;
    v_cohorts JSONB;
    v_top_institutes JSONB;
    v_kpis JSONB;
    v_mrr NUMERIC := 0;
    v_trial_mrr NUMERIC := 0;
    v_risk_mrr NUMERIC := 0;
    v_churn_mrr NUMERIC := 0;
    v_active_subs INT := 0;
    v_trial_subs INT := 0;
    v_total_subs INT := 0;
    v_total_institutes INT := 0;
    v_collected NUMERIC := 0;
    v_invoiced NUMERIC := 0;
    v_total_students INT := 0;
    v_total_teachers INT := 0;
    v_used_mb NUMERIC := 0;
    v_quota_mb NUMERIC := 1;
BEGIN
    SELECT COUNT(*) INTO v_total_institutes FROM public.institutes WHERE deleted_at IS NULL AND (v_global OR partner_id = p_partner_id);

    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE LOWER(ss.status) = 'active'),
        COUNT(*) FILTER (WHERE LOWER(ss.status) = 'trial'),
        COALESCE(ROUND(SUM(CASE WHEN LOWER(ss.status) = 'active' THEN (
            CASE WHEN LOWER(ss.billing_cycle) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_year, 0) / 12.0
                 ELSE COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_month, 0) END
        ) ELSE 0 END), 2), 0),
        COALESCE(ROUND(SUM(CASE WHEN LOWER(ss.status) = 'trial' THEN COALESCE(sp.price_per_month, 1199) ELSE 0 END), 2), 0),
        COALESCE(ROUND(SUM(CASE WHEN LOWER(ss.status) IN ('grace_period', 'suspended') THEN (
            CASE WHEN LOWER(ss.billing_cycle) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_year, 0) / 12.0
                 ELSE COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_month, 0) END
        ) ELSE 0 END), 2), 0),
        COALESCE(ROUND(SUM(CASE WHEN LOWER(ss.status) IN ('cancelled', 'expired') THEN (
            CASE WHEN LOWER(ss.billing_cycle) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_year, 0) / 12.0
                 ELSE COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_month, 0) END
        ) ELSE 0 END), 2), 0)
    INTO v_total_subs, v_active_subs, v_trial_subs, v_mrr, v_trial_mrr, v_risk_mrr, v_churn_mrr
    FROM public.institute_subscriptions ss
    JOIN public.institutes s ON s.id = ss.institute_id AND s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id)
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id;

    SELECT COALESCE(SUM(total_amount) FILTER (WHERE LOWER(status) = 'paid'), 0),
           COALESCE(SUM(total_amount) FILTER (WHERE LOWER(status) <> 'void'), 0)
    INTO v_collected, v_invoiced
    FROM public.subscription_invoices si_a
    JOIN public.institutes s_ina ON s_ina.id = si_a.institute_id AND s_ina.deleted_at IS NULL
    WHERE (v_global OR s_ina.partner_id = p_partner_id);

    SELECT
        COUNT(*) FILTER (WHERE LOWER(role) = 'student'),
        COUNT(*) FILTER (WHERE LOWER(role) = 'teacher')
    INTO v_total_students, v_total_teachers
    FROM public.profiles p
    JOIN public.institutes s_pa ON s_pa.id = p.institute_id AND s_pa.deleted_at IS NULL
    WHERE NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)
      AND (v_global OR s_pa.partner_id = p_partner_id);

    SELECT COALESCE(SUM(file_storage_mb + db_size_mb), 0), GREATEST(COALESCE(SUM(quota_mb), 1), 1)
    INTO v_used_mb, v_quota_mb
    FROM public.institute_storage_usage su_a
    JOIN public.institutes s_sua ON s_sua.id = su_a.institute_id AND s_sua.deleted_at IS NULL
    WHERE (v_global OR s_sua.partner_id = p_partner_id);

    -- Monthly trend series combining active MRR run-rate + collected payments + institute/student growth
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'month', TO_CHAR(m.dt, 'Mon YYYY'),
        'total_institutes', (SELECT COUNT(*) FROM public.institutes s WHERE s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id) AND s.created_at < m.dt + INTERVAL '1 month'),
        'new_institutes', (SELECT COUNT(*) FROM public.institutes s WHERE s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id) AND date_trunc('month', s.created_at) = m.dt),
        'students', (SELECT COUNT(*) FROM public.profiles p JOIN public.institutes s_ga ON s_ga.id = p.institute_id AND s_ga.deleted_at IS NULL WHERE LOWER(p.role) = 'student' AND (v_global OR s_ga.partner_id = p_partner_id) AND p.created_at < m.dt + INTERVAL '1 month'),
        'teachers', (SELECT COUNT(*) FROM public.profiles p JOIN public.institutes s_ta ON s_ta.id = p.institute_id AND s_ta.deleted_at IS NULL WHERE LOWER(p.role) = 'teacher' AND (v_global OR s_ta.partner_id = p_partner_id) AND p.created_at < m.dt + INTERVAL '1 month'),
        'collected_revenue', COALESCE((SELECT SUM(sp.amount) FROM public.subscription_payments sp JOIN public.institutes s_spa ON s_spa.id = sp.institute_id AND s_spa.deleted_at IS NULL WHERE (v_global OR s_spa.partner_id = p_partner_id) AND LOWER(sp.status) = 'captured' AND date_trunc('month', sp.created_at) = m.dt), 0),
        'mrr_run_rate', COALESCE((
            SELECT ROUND(SUM(
                CASE WHEN LOWER(ss.billing_cycle) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), spl.price_per_year, 0) / 12.0
                     ELSE COALESCE(NULLIF(ss.unit_price, 0), spl.price_per_month, 0) END
            ), 2)
            FROM public.institute_subscriptions ss
            JOIN public.institutes s ON s.id = ss.institute_id AND s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id)
            LEFT JOIN public.subscription_plans spl ON spl.id = ss.plan_id
            WHERE LOWER(ss.status) = 'active' AND s.created_at < m.dt + INTERVAL '1 month'
        ), 0),
        'revenue', COALESCE((
            SELECT GREATEST(
                COALESCE((SELECT SUM(sp.amount) FROM public.subscription_payments sp JOIN public.institutes s_spa ON s_spa.id = sp.institute_id AND s_spa.deleted_at IS NULL WHERE (v_global OR s_spa.partner_id = p_partner_id) AND LOWER(sp.status) = 'captured' AND date_trunc('month', sp.created_at) = m.dt), 0),
                COALESCE((
                    SELECT ROUND(SUM(
                        CASE WHEN LOWER(ss.billing_cycle) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), spl.price_per_year, 0) / 12.0
                             ELSE COALESCE(NULLIF(ss.unit_price, 0), spl.price_per_month, 0) END
                    ), 2)
                    FROM public.institute_subscriptions ss
                    JOIN public.institutes s ON s.id = ss.institute_id AND s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id)
                    LEFT JOIN public.subscription_plans spl ON spl.id = ss.plan_id
                    WHERE LOWER(ss.status) = 'active' AND s.created_at < m.dt + INTERVAL '1 month'
                ), 0)
            )
        ), 0)
    ) ORDER BY m.dt), '[]'::jsonb)
    INTO v_institute_growth
    FROM generate_series(date_trunc('month', NOW()) - (v_months_back || ' months')::interval, date_trunc('month', NOW()), INTERVAL '1 month') AS m(dt);

    SELECT jsonb_build_object(
        'active', COUNT(*) FILTER (WHERE LOWER(status) = 'active'),
        'trial', COUNT(*) FILTER (WHERE LOWER(status) = 'trial'),
        'grace_period', COUNT(*) FILTER (WHERE LOWER(status) = 'grace_period'),
        'expired', COUNT(*) FILTER (WHERE LOWER(status) = 'expired'),
        'suspended', COUNT(*) FILTER (WHERE LOWER(status) = 'suspended'),
        'cancelled', COUNT(*) FILTER (WHERE LOWER(status) = 'cancelled'),
        'total', COUNT(*),
        'churn_rate_pct', ROUND(
            CASE WHEN COUNT(*) = 0 THEN 0
            ELSE (COUNT(*) FILTER (WHERE LOWER(status) IN ('cancelled', 'expired', 'suspended'))::numeric / COUNT(*)::numeric) * 100.0 END, 2
        )
    ) INTO v_churn_summary
    FROM public.institute_subscriptions ss_tot
    JOIN public.institutes s_sst ON s_sst.id = ss_tot.institute_id AND s_sst.deleted_at IS NULL
    WHERE (v_global OR s_sst.partner_id = p_partner_id);

    SELECT jsonb_build_object(
        'mrr_inr', v_mrr,
        'arr_inr', ROUND(v_mrr * 12, 2),
        'arpu_inr', CASE WHEN v_active_subs > 0 THEN ROUND(v_mrr / v_active_subs, 2) ELSE 0 END,
        'nrr_pct', CASE WHEN (v_mrr + v_churn_mrr) > 0 THEN ROUND(((v_mrr) / (v_mrr + v_churn_mrr)) * 100.0, 1) ELSE 100.0 END,
        'grr_pct', CASE WHEN (v_mrr + v_churn_mrr) > 0 THEN ROUND(((GREATEST(0, v_mrr - v_risk_mrr)) / (v_mrr + v_churn_mrr)) * 100.0, 1) ELSE 100.0 END,
        'collection_rate_pct', CASE WHEN v_invoiced > 0 THEN ROUND((v_collected / v_invoiced) * 100.0, 1) ELSE 100.0 END,
        'trial_conversion_pct', CASE WHEN (v_active_subs + v_trial_subs) > 0 THEN ROUND((v_active_subs::numeric / (v_active_subs + v_trial_subs)::numeric) * 100.0, 1) ELSE 0.0 END,
        'total_institutes', v_total_institutes,
        'active_institutes', v_active_subs,
        'trial_institutes', v_trial_subs,
        'total_students', v_total_students,
        'total_teachers', v_total_teachers,
        'total_storage_mb', ROUND(v_used_mb, 2),
        'quota_storage_mb', ROUND(v_quota_mb, 2),
        'storage_utilization_pct', ROUND((v_used_mb / v_quota_mb) * 100.0, 1),
        'open_tickets_count', (SELECT COUNT(*) FROM public.it_support_tickets t_a LEFT JOIN public.institutes s_tka ON s_tka.id = t_a.institute_id WHERE (v_global OR s_tka.partner_id = p_partner_id) AND LOWER(t_a.status) NOT IN ('resolved', 'closed'))
    ) INTO v_kpis;

    -- Plan mix & revenue breakdown
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_rev_by_plan
    FROM (
        SELECT
            sp.code,
            sp.name,
            COALESCE(sp.plan_type, 'erp') AS plan_type,
            COUNT(ss.id) AS subs_count,
            COUNT(ss.id) FILTER (WHERE LOWER(ss.status) = 'active') AS active_count,
            COUNT(ss.id) FILTER (WHERE LOWER(ss.status) = 'trial') AS trial_count,
            COALESCE(ROUND(SUM(CASE WHEN LOWER(ss.status) = 'active' THEN (
                CASE WHEN LOWER(ss.billing_cycle) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_year, 0) / 12.0
                     ELSE COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_month, 0) END
            ) ELSE 0 END), 2), 0) AS mrr_inr,
            CASE WHEN v_mrr > 0 THEN ROUND((COALESCE(SUM(CASE WHEN LOWER(ss.status) = 'active' THEN (
                CASE WHEN LOWER(ss.billing_cycle) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_year, 0) / 12.0
                     ELSE COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_month, 0) END
            ) ELSE 0 END), 0) / v_mrr) * 100.0, 1) ELSE 0 END AS share_pct
        FROM public.subscription_plans sp
        LEFT JOIN public.institute_subscriptions ss ON ss.plan_id = sp.id AND EXISTS (SELECT 1 FROM public.institutes s_pl WHERE s_pl.id = ss.institute_id AND s_pl.deleted_at IS NULL AND (v_global OR s_pl.partner_id = p_partner_id))
        GROUP BY sp.id, sp.code, sp.name, sp.plan_type, sp.sort_order
        ORDER BY mrr_inr DESC, sp.sort_order ASC
    ) t;

    SELECT jsonb_build_object(
        'active_mrr', v_mrr,
        'yearly_normalized_mrr', COALESCE((SELECT ROUND(SUM(COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_year, 0) / 12.0), 2) FROM public.institute_subscriptions ss LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id WHERE LOWER(ss.status) = 'active' AND LOWER(ss.billing_cycle) = 'yearly'), 0),
        'monthly_billed_mrr', COALESCE((SELECT ROUND(SUM(COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_month, 0)), 2) FROM public.institute_subscriptions ss LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id WHERE LOWER(ss.status) = 'active' AND LOWER(ss.billing_cycle) = 'monthly'), 0),
        'trial_pipeline_mrr', v_trial_mrr,
        'at_risk_mrr', v_risk_mrr,
        'churned_mrr', v_churn_mrr
    ) INTO v_mrr_movement;

    -- Cohort conversion / retention by signup month
    SELECT COALESCE(jsonb_agg(row_to_json(c) ORDER BY c.cohort_dt DESC), '[]'::jsonb) INTO v_cohorts
    FROM (
        SELECT
            date_trunc('month', s.created_at) AS cohort_dt,
            TO_CHAR(date_trunc('month', s.created_at), 'Mon YYYY') AS cohort_month,
            COUNT(*) AS signed_up,
            COUNT(*) FILTER (WHERE LOWER(COALESCE(ss.status, s.subscription_status, 'active')) = 'active') AS currently_active,
            COUNT(*) FILTER (WHERE LOWER(COALESCE(ss.status, s.subscription_status, 'active')) = 'trial') AS still_trial,
            COUNT(*) FILTER (WHERE LOWER(COALESCE(ss.status, s.subscription_status, 'active')) IN ('suspended', 'cancelled', 'expired')) AS churned,
            ROUND((COUNT(*) FILTER (WHERE LOWER(COALESCE(ss.status, s.subscription_status, 'active')) IN ('active', 'trial'))::numeric / GREATEST(COUNT(*), 1)::numeric) * 100.0, 1) AS retention_pct
        FROM public.institutes s
        LEFT JOIN public.institute_subscriptions ss ON ss.institute_id = s.id
        WHERE s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id)
        GROUP BY date_trunc('month', s.created_at)
        LIMIT 8
    ) c;

    -- Real entitlement feature adoption across institutes (uses subscription_features + plan + per-institute overrides)
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'module_id', sf.feature_key,
        'module_name', sf.feature_name,
        'category', sf.category,
        'globally_enabled', TRUE,
        'enabled_institutes', (
            SELECT COUNT(DISTINCT s.id)
            FROM public.institutes s
            LEFT JOIN public.institute_subscriptions ss ON ss.institute_id = s.id
            LEFT JOIN public.subscription_plan_features spf ON spf.plan_id = ss.plan_id AND spf.feature_key = sf.feature_key
            LEFT JOIN public.institute_feature_overrides sfo ON sfo.institute_id = s.id AND sfo.feature_key = sf.feature_key AND (sfo.expires_at IS NULL OR sfo.expires_at > NOW())
            WHERE s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id)
              AND COALESCE(sfo.is_enabled, spf.is_enabled, FALSE) = TRUE
        ),
        'adoption_pct', ROUND((
            (SELECT COUNT(DISTINCT s.id)
             FROM public.institutes s
             LEFT JOIN public.institute_subscriptions ss ON ss.institute_id = s.id
             LEFT JOIN public.subscription_plan_features spf ON spf.plan_id = ss.plan_id AND spf.feature_key = sf.feature_key
             LEFT JOIN public.institute_feature_overrides sfo ON sfo.institute_id = s.id AND sfo.feature_key = sf.feature_key AND (sfo.expires_at IS NULL OR sfo.expires_at > NOW())
             WHERE s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id)
               AND COALESCE(sfo.is_enabled, spf.is_enabled, FALSE) = TRUE)::numeric
            / GREATEST(v_total_institutes, 1)::numeric
        ) * 100.0, 1)
    ) ORDER BY sf.display_order), '[]'::jsonb)
    INTO v_feature_adoption
    FROM public.subscription_features sf
    WHERE sf.value_type = 'boolean';

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_payment_failures
    FROM (
        SELECT sp.id, sp.institute_id, s.name AS institute_name, sp.amount, sp.gateway, sp.failure_reason, sp.created_at
        FROM public.subscription_payments sp
        JOIN public.institutes s ON s.id = sp.institute_id AND (v_global OR s.partner_id = p_partner_id)
        WHERE LOWER(sp.status) = 'failed'
        ORDER BY sp.created_at DESC
        LIMIT 20
    ) t;

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_storage_top
    FROM (
        SELECT su.institute_id, s.name AS institute_name, su.file_storage_mb, su.db_size_mb, su.quota_mb,
               ROUND(((su.file_storage_mb + su.db_size_mb) / GREATEST(su.quota_mb, 1)) * 100.0, 1) AS utilization_pct
        FROM public.institute_storage_usage su
        JOIN public.institutes s ON s.id = su.institute_id AND (v_global OR s.partner_id = p_partner_id)
        WHERE s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id)
        ORDER BY (su.file_storage_mb + su.db_size_mb) DESC
        LIMIT 15
    ) t;

    -- Comprehensive Top Institutes telemetry matrix for SaaS Analytics table
    SELECT COALESCE(jsonb_agg(row_to_json(ts)), '[]'::jsonb) INTO v_top_institutes
    FROM (
        SELECT
            s.id AS institute_id,
            s.name AS institute_name,
            COALESCE(s.institute_code, 'SCH') AS institute_code,
            COALESCE(sp.name, INITCAP(COALESCE(ss.plan_code, 'premium'))) AS plan_name,
            LOWER(COALESCE(ss.status, s.subscription_status, 'active')) AS status,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND LOWER(p.role) = 'student' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS students_count,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND LOWER(p.role) = 'teacher' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS teachers_count,
            COALESCE(sp.max_students, s.max_students, 500) AS max_students,
            COALESCE(ROUND(((su.file_storage_mb + su.db_size_mb) / GREATEST(su.quota_mb, 1)) * 100.0, 1), 0) AS storage_utilization_pct,
            COALESCE(ROUND(
                CASE WHEN LOWER(COALESCE(ss.status, '')) = 'active' AND LOWER(COALESCE(ss.billing_cycle, '')) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_year, 0) / 12.0
                     WHEN LOWER(COALESCE(ss.status, '')) = 'active' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_month, 0)
                     ELSE 0 END, 2), 0) AS mrr_inr,
            (SELECT COUNT(*) FROM public.it_support_tickets t WHERE t.institute_id = s.id AND LOWER(t.status) NOT IN ('resolved', 'closed')) AS open_tickets
        FROM public.institutes s
        LEFT JOIN public.institute_subscriptions ss ON ss.institute_id = s.id
        LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
        LEFT JOIN public.institute_storage_usage su ON su.institute_id = s.id
        WHERE s.deleted_at IS NULL AND (v_global OR s.partner_id = p_partner_id)
        ORDER BY students_count DESC, mrr_inr DESC, s.name ASC
        LIMIT 30
    ) ts;

    RETURN jsonb_build_object(
        'kpis', v_kpis,
        'monthly_trends', v_institute_growth,
        'subscription_lifecycle', v_churn_summary,
        'revenue_by_plan', v_rev_by_plan,
        'mrr_movement', v_mrr_movement,
        'cohort_conversion', v_cohorts,
        'feature_adoption', v_feature_adoption,
        'payment_failures', v_payment_failures,
        'storage_top_institutes', v_storage_top,
        'top_institutes_by_usage', v_top_institutes
    );
END;
$function$;

