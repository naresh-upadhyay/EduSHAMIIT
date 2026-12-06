-- ============================================================================
-- 683_platform_analytics_bi_and_role_hierarchy_fix.sql
-- Forward-only migration:
-- 1) Fix Role Hierarchy editing with cycle detection + cascading descendant
--    hierarchy_level recalculation in fn_platform_compat_roles_upsert.
-- 2) Upgrade fn_platform_get_analytics with real MRR run-rate + collected
--    revenue trajectories, ARPU/NRR/GRR, plan revenue mix, cohort retention,
--    real module entitlement adoption %, and cross-school usage telemetry.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_upsert(
    p_role_id UUID DEFAULT NULL,
    p_payload JSONB DEFAULT '{}'::jsonb,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := p_role_id;
    v_existing RECORD;
    v_parent_id UUID;
    v_parent_lvl INT;
    v_level INT;
    v_raw_code TEXT;
    v_display_name TEXT;
    v_is_active BOOLEAN;
    v_role_type TEXT;
    v_portal TEXT;
    v_scope TEXT;
    v_inherit BOOLEAN;
    v_name TEXT;
    v_cycle BOOLEAN := FALSE;
BEGIN
    IF NULLIF(TRIM(COALESCE(p_payload->>'parent_role_id', '')), '') IS NOT NULL THEN
        v_parent_id := (p_payload->>'parent_role_id')::UUID;
        IF v_parent_id = p_role_id THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'A role cannot report to itself');
        END IF;
        -- Cycle check: ensure chosen parent is not a descendant of p_role_id
        IF p_role_id IS NOT NULL THEN
            WITH RECURSIVE tree AS (
                SELECT id, parent_role_id FROM public.platform_roles WHERE id = v_parent_id
                UNION ALL
                SELECT r.id, r.parent_role_id FROM public.platform_roles r
                JOIN tree t ON r.id = t.parent_role_id
            )
            SELECT EXISTS(SELECT 1 FROM tree WHERE id = p_role_id) INTO v_cycle;
            IF v_cycle THEN
                RETURN jsonb_build_object('success', FALSE, 'error', 'Circular hierarchy detected: chosen parent reports to this role');
            END IF;
        END IF;
    END IF;

    IF v_parent_id IS NOT NULL THEN
        SELECT hierarchy_level INTO v_parent_lvl FROM public.platform_roles WHERE id = v_parent_id;
    END IF;

    -- Prioritize parent-derived level if parent changed or explicit level was sent
    v_level := COALESCE(
        NULLIF((p_payload->>'level')::INT, 0),
        NULLIF((p_payload->>'hierarchy_level')::INT, 0),
        CASE WHEN v_parent_lvl IS NOT NULL THEN LEAST(v_parent_lvl + 1, 10) ELSE 1 END
    );
    IF v_parent_lvl IS NOT NULL AND v_level <= v_parent_lvl THEN
        v_level := LEAST(v_parent_lvl + 1, 10);
    END IF;

    v_is_active := CASE
        WHEN p_payload ? 'is_active' THEN (p_payload->>'is_active')::BOOLEAN
        WHEN NULLIF(TRIM(COALESCE(p_payload->>'status', '')), '') IS NOT NULL
            THEN LOWER(TRIM(p_payload->>'status')) = 'active'
        ELSE NULL
    END;

    IF v_id IS NOT NULL THEN
        SELECT * INTO v_existing FROM public.platform_roles WHERE id = v_id;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Role not found');
        END IF;
        IF v_existing.is_system_owner AND COALESCE(v_is_active, TRUE) = FALSE THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Cannot deactivate PLATFORM_OWNER role');
        END IF;

        v_display_name := COALESCE(NULLIF(TRIM(p_payload->>'display_name'), ''), v_existing.display_name);
        v_raw_code := COALESCE(NULLIF(UPPER(REGEXP_REPLACE(TRIM(COALESCE(p_payload->>'code', '')), '[^A-Za-z0-9_]+', '_', 'g')), ''), v_existing.code);
        v_role_type := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'role_type')), ''), v_existing.role_type);
        v_portal := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'portal_access')), ''), v_existing.portal_access);
        v_scope := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'default_scope')), ''), v_existing.default_scope);
        v_inherit := CASE WHEN p_payload ? 'inherit_permissions' THEN (p_payload->>'inherit_permissions')::BOOLEAN ELSE v_existing.inherit_permissions END;

        IF v_existing.is_system_owner THEN
            v_level := 1;
            v_parent_id := NULL;
        ELSE
            IF NOT (p_payload ? 'parent_role_id') THEN
                v_parent_id := v_existing.parent_role_id;
            END IF;
            IF v_parent_id IS NULL AND (p_payload ? 'parent_role_id') AND NULLIF((p_payload->>'level')::INT, 0) IS NULL THEN
                v_level := 1;
            END IF;
            v_level := COALESCE(v_level, v_existing.hierarchy_level);
        END IF;

        UPDATE public.platform_roles
        SET display_name = v_display_name,
            description = CASE WHEN p_payload ? 'description' THEN p_payload->>'description' ELSE description END,
            hierarchy_level = v_level,
            parent_role_id = v_parent_id,
            role_type = v_role_type,
            portal_access = v_portal,
            default_scope = v_scope,
            inherit_permissions = v_inherit,
            is_active = COALESCE(v_is_active, is_active),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id;

        -- Cascade level recalculation across all descendant child & grandchild roles
        WITH RECURSIVE descendants AS (
            SELECT id, LEAST(v_level + 1, 10) AS new_lvl
            FROM public.platform_roles
            WHERE parent_role_id = v_id
            UNION ALL
            SELECT r.id, LEAST(d.new_lvl + 1, 10) AS new_lvl
            FROM public.platform_roles r
            JOIN descendants d ON r.parent_role_id = d.id
        )
        UPDATE public.platform_roles r
        SET hierarchy_level = d.new_lvl,
            updated_at = NOW()
        FROM descendants d
        WHERE r.id = d.id AND r.is_system_owner = FALSE;

        INSERT INTO public.platform_role_change_history (role_id, role_code, actor_id, action, previous_state, new_state)
        VALUES (
            v_id, v_existing.code, p_actor_id, 'update_role',
            jsonb_build_object('hierarchy_level', v_existing.hierarchy_level, 'parent_role_id', v_existing.parent_role_id, 'display_name', v_existing.display_name),
            jsonb_build_object('hierarchy_level', v_level, 'parent_role_id', v_parent_id, 'display_name', v_display_name, 'is_active', COALESCE(v_is_active, v_existing.is_active))
        );
    ELSE
        v_display_name := NULLIF(TRIM(COALESCE(p_payload->>'display_name', p_payload->>'name', '')), '');
        v_raw_code := UPPER(REGEXP_REPLACE(TRIM(COALESCE(p_payload->>'code', p_payload->>'name', '')), '[^A-Za-z0-9_]+', '_', 'g'));
        IF NULLIF(v_raw_code, '') IS NULL OR v_display_name IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Role code and display name are required');
        END IF;
        IF EXISTS (SELECT 1 FROM public.platform_roles WHERE UPPER(code) = v_raw_code) THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Platform role code already exists');
        END IF;

        v_name := LOWER(v_raw_code);
        v_role_type := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'role_type')), ''), 'CUSTOM');
        v_portal := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'portal_access')), ''), 'ADMIN');
        v_scope := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'default_scope')), ''), 'PLATFORM');
        v_inherit := COALESCE((p_payload->>'inherit_permissions')::BOOLEAN, TRUE);
        v_level := COALESCE(v_level, CASE WHEN v_parent_lvl IS NOT NULL THEN LEAST(v_parent_lvl + 1, 10) ELSE 1 END);

        INSERT INTO public.platform_roles (
            code, name, display_name, description, hierarchy_level, parent_role_id,
            role_type, portal_access, default_scope, inherit_permissions,
            is_system_owner, is_system_role, is_active, created_by, updated_by
        )
        VALUES (
            v_raw_code, v_name, v_display_name, p_payload->>'description', v_level, v_parent_id,
            v_role_type, v_portal, v_scope, v_inherit,
            FALSE, (v_role_type = 'SYSTEM'), COALESCE(v_is_active, TRUE), p_actor_id, p_actor_id
        )
        RETURNING id INTO v_id;

        INSERT INTO public.platform_role_change_history (role_id, role_code, actor_id, action, new_state)
        VALUES (v_id, v_raw_code, p_actor_id, 'create_role', jsonb_build_object('code', v_raw_code, 'display_name', v_display_name, 'hierarchy_level', v_level, 'parent_role_id', v_parent_id));
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'role_id', v_id, 'code', v_raw_code, 'level', v_level, 'parent_role_id', v_parent_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_get_analytics(p_days INTEGER DEFAULT 90)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_months_back INT := CASE WHEN COALESCE(p_days, 90) >= 365 THEN 11 ELSE 5 END;
    v_school_growth JSONB;
    v_churn_summary JSONB;
    v_feature_adoption JSONB;
    v_payment_failures JSONB;
    v_storage_top JSONB;
    v_rev_by_plan JSONB;
    v_mrr_movement JSONB;
    v_cohorts JSONB;
    v_top_schools JSONB;
    v_kpis JSONB;
    v_mrr NUMERIC := 0;
    v_trial_mrr NUMERIC := 0;
    v_risk_mrr NUMERIC := 0;
    v_churn_mrr NUMERIC := 0;
    v_active_subs INT := 0;
    v_trial_subs INT := 0;
    v_total_subs INT := 0;
    v_total_schools INT := 0;
    v_collected NUMERIC := 0;
    v_invoiced NUMERIC := 0;
    v_total_students INT := 0;
    v_total_teachers INT := 0;
    v_used_mb NUMERIC := 0;
    v_quota_mb NUMERIC := 1;
BEGIN
    SELECT COUNT(*) INTO v_total_schools FROM public.schools WHERE deleted_at IS NULL;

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
    FROM public.school_subscriptions ss
    JOIN public.schools s ON s.id = ss.school_id AND s.deleted_at IS NULL
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id;

    SELECT COALESCE(SUM(total_amount) FILTER (WHERE LOWER(status) = 'paid'), 0),
           COALESCE(SUM(total_amount) FILTER (WHERE LOWER(status) <> 'void'), 0)
    INTO v_collected, v_invoiced
    FROM public.subscription_invoices;

    SELECT
        COUNT(*) FILTER (WHERE LOWER(role) = 'student'),
        COUNT(*) FILTER (WHERE LOWER(role) = 'teacher')
    INTO v_total_students, v_total_teachers
    FROM public.profiles p
    WHERE NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id);

    SELECT COALESCE(SUM(file_storage_mb + db_size_mb), 0), GREATEST(COALESCE(SUM(quota_mb), 1), 1)
    INTO v_used_mb, v_quota_mb
    FROM public.school_storage_usage;

    -- Monthly trend series combining active MRR run-rate + collected payments + school/student growth
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'month', TO_CHAR(m.dt, 'Mon YYYY'),
        'total_schools', (SELECT COUNT(*) FROM public.schools s WHERE s.deleted_at IS NULL AND s.created_at < m.dt + INTERVAL '1 month'),
        'new_schools', (SELECT COUNT(*) FROM public.schools s WHERE s.deleted_at IS NULL AND date_trunc('month', s.created_at) = m.dt),
        'students', (SELECT COUNT(*) FROM public.profiles p WHERE LOWER(p.role) = 'student' AND p.created_at < m.dt + INTERVAL '1 month'),
        'teachers', (SELECT COUNT(*) FROM public.profiles p WHERE LOWER(p.role) = 'teacher' AND p.created_at < m.dt + INTERVAL '1 month'),
        'collected_revenue', COALESCE((SELECT SUM(sp.amount) FROM public.subscription_payments sp WHERE LOWER(sp.status) = 'captured' AND date_trunc('month', sp.created_at) = m.dt), 0),
        'mrr_run_rate', COALESCE((
            SELECT ROUND(SUM(
                CASE WHEN LOWER(ss.billing_cycle) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), spl.price_per_year, 0) / 12.0
                     ELSE COALESCE(NULLIF(ss.unit_price, 0), spl.price_per_month, 0) END
            ), 2)
            FROM public.school_subscriptions ss
            JOIN public.schools s ON s.id = ss.school_id AND s.deleted_at IS NULL
            LEFT JOIN public.subscription_plans spl ON spl.id = ss.plan_id
            WHERE LOWER(ss.status) = 'active' AND s.created_at < m.dt + INTERVAL '1 month'
        ), 0),
        'revenue', COALESCE((
            SELECT GREATEST(
                COALESCE((SELECT SUM(sp.amount) FROM public.subscription_payments sp WHERE LOWER(sp.status) = 'captured' AND date_trunc('month', sp.created_at) = m.dt), 0),
                COALESCE((
                    SELECT ROUND(SUM(
                        CASE WHEN LOWER(ss.billing_cycle) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), spl.price_per_year, 0) / 12.0
                             ELSE COALESCE(NULLIF(ss.unit_price, 0), spl.price_per_month, 0) END
                    ), 2)
                    FROM public.school_subscriptions ss
                    JOIN public.schools s ON s.id = ss.school_id AND s.deleted_at IS NULL
                    LEFT JOIN public.subscription_plans spl ON spl.id = ss.plan_id
                    WHERE LOWER(ss.status) = 'active' AND s.created_at < m.dt + INTERVAL '1 month'
                ), 0)
            )
        ), 0)
    ) ORDER BY m.dt), '[]'::jsonb)
    INTO v_school_growth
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
    FROM public.school_subscriptions;

    SELECT jsonb_build_object(
        'mrr_inr', v_mrr,
        'arr_inr', ROUND(v_mrr * 12, 2),
        'arpu_inr', CASE WHEN v_active_subs > 0 THEN ROUND(v_mrr / v_active_subs, 2) ELSE 0 END,
        'nrr_pct', CASE WHEN (v_mrr + v_churn_mrr) > 0 THEN ROUND(((v_mrr) / (v_mrr + v_churn_mrr)) * 100.0, 1) ELSE 100.0 END,
        'grr_pct', CASE WHEN (v_mrr + v_churn_mrr) > 0 THEN ROUND(((GREATEST(0, v_mrr - v_risk_mrr)) / (v_mrr + v_churn_mrr)) * 100.0, 1) ELSE 100.0 END,
        'collection_rate_pct', CASE WHEN v_invoiced > 0 THEN ROUND((v_collected / v_invoiced) * 100.0, 1) ELSE 100.0 END,
        'trial_conversion_pct', CASE WHEN (v_active_subs + v_trial_subs) > 0 THEN ROUND((v_active_subs::numeric / (v_active_subs + v_trial_subs)::numeric) * 100.0, 1) ELSE 0.0 END,
        'total_schools', v_total_schools,
        'active_schools', v_active_subs,
        'trial_schools', v_trial_subs,
        'total_students', v_total_students,
        'total_teachers', v_total_teachers,
        'total_storage_mb', ROUND(v_used_mb, 2),
        'quota_storage_mb', ROUND(v_quota_mb, 2),
        'storage_utilization_pct', ROUND((v_used_mb / v_quota_mb) * 100.0, 1),
        'open_tickets_count', (SELECT COUNT(*) FROM public.it_support_tickets WHERE LOWER(status) NOT IN ('resolved', 'closed'))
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
        LEFT JOIN public.school_subscriptions ss ON ss.plan_id = sp.id
        GROUP BY sp.id, sp.code, sp.name, sp.plan_type, sp.sort_order
        ORDER BY mrr_inr DESC, sp.sort_order ASC
    ) t;

    SELECT jsonb_build_object(
        'active_mrr', v_mrr,
        'yearly_normalized_mrr', COALESCE((SELECT ROUND(SUM(COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_year, 0) / 12.0), 2) FROM public.school_subscriptions ss LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id WHERE LOWER(ss.status) = 'active' AND LOWER(ss.billing_cycle) = 'yearly'), 0),
        'monthly_billed_mrr', COALESCE((SELECT ROUND(SUM(COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_month, 0)), 2) FROM public.school_subscriptions ss LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id WHERE LOWER(ss.status) = 'active' AND LOWER(ss.billing_cycle) = 'monthly'), 0),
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
        FROM public.schools s
        LEFT JOIN public.school_subscriptions ss ON ss.school_id = s.id
        WHERE s.deleted_at IS NULL
        GROUP BY date_trunc('month', s.created_at)
        LIMIT 8
    ) c;

    -- Real entitlement feature adoption across schools (uses subscription_features + plan + per-school overrides)
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'module_id', sf.feature_key,
        'module_name', sf.feature_name,
        'category', sf.category,
        'globally_enabled', TRUE,
        'enabled_schools', (
            SELECT COUNT(DISTINCT s.id)
            FROM public.schools s
            LEFT JOIN public.school_subscriptions ss ON ss.school_id = s.id
            LEFT JOIN public.subscription_plan_features spf ON spf.plan_id = ss.plan_id AND spf.feature_key = sf.feature_key
            LEFT JOIN public.school_feature_overrides sfo ON sfo.school_id = s.id AND sfo.feature_key = sf.feature_key AND (sfo.expires_at IS NULL OR sfo.expires_at > NOW())
            WHERE s.deleted_at IS NULL
              AND COALESCE(sfo.is_enabled, spf.is_enabled, FALSE) = TRUE
        ),
        'adoption_pct', ROUND((
            (SELECT COUNT(DISTINCT s.id)
             FROM public.schools s
             LEFT JOIN public.school_subscriptions ss ON ss.school_id = s.id
             LEFT JOIN public.subscription_plan_features spf ON spf.plan_id = ss.plan_id AND spf.feature_key = sf.feature_key
             LEFT JOIN public.school_feature_overrides sfo ON sfo.school_id = s.id AND sfo.feature_key = sf.feature_key AND (sfo.expires_at IS NULL OR sfo.expires_at > NOW())
             WHERE s.deleted_at IS NULL
               AND COALESCE(sfo.is_enabled, spf.is_enabled, FALSE) = TRUE)::numeric
            / GREATEST(v_total_schools, 1)::numeric
        ) * 100.0, 1)
    ) ORDER BY sf.display_order), '[]'::jsonb)
    INTO v_feature_adoption
    FROM public.subscription_features sf
    WHERE sf.value_type = 'boolean';

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_payment_failures
    FROM (
        SELECT sp.id, sp.school_id, s.name AS school_name, sp.amount, sp.gateway, sp.failure_reason, sp.created_at
        FROM public.subscription_payments sp
        JOIN public.schools s ON s.id = sp.school_id
        WHERE LOWER(sp.status) = 'failed'
        ORDER BY sp.created_at DESC
        LIMIT 20
    ) t;

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_storage_top
    FROM (
        SELECT su.school_id, s.name AS school_name, su.file_storage_mb, su.db_size_mb, su.quota_mb,
               ROUND(((su.file_storage_mb + su.db_size_mb) / GREATEST(su.quota_mb, 1)) * 100.0, 1) AS utilization_pct
        FROM public.school_storage_usage su
        JOIN public.schools s ON s.id = su.school_id
        WHERE s.deleted_at IS NULL
        ORDER BY (su.file_storage_mb + su.db_size_mb) DESC
        LIMIT 15
    ) t;

    -- Comprehensive Top Schools telemetry matrix for SaaS Analytics table
    SELECT COALESCE(jsonb_agg(row_to_json(ts)), '[]'::jsonb) INTO v_top_schools
    FROM (
        SELECT
            s.id AS school_id,
            s.name AS school_name,
            COALESCE(s.school_code, 'SCH') AS school_code,
            COALESCE(sp.name, INITCAP(COALESCE(ss.plan_code, 'premium'))) AS plan_name,
            LOWER(COALESCE(ss.status, s.subscription_status, 'active')) AS status,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = s.id AND LOWER(p.role) = 'student' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS students_count,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = s.id AND LOWER(p.role) = 'teacher' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS teachers_count,
            COALESCE(sp.max_students, s.max_students, 500) AS max_students,
            COALESCE(ROUND(((su.file_storage_mb + su.db_size_mb) / GREATEST(su.quota_mb, 1)) * 100.0, 1), 0) AS storage_utilization_pct,
            COALESCE(ROUND(
                CASE WHEN LOWER(COALESCE(ss.status, '')) = 'active' AND LOWER(COALESCE(ss.billing_cycle, '')) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_year, 0) / 12.0
                     WHEN LOWER(COALESCE(ss.status, '')) = 'active' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_month, 0)
                     ELSE 0 END, 2), 0) AS mrr_inr,
            (SELECT COUNT(*) FROM public.it_support_tickets t WHERE t.school_id = s.id AND LOWER(t.status) NOT IN ('resolved', 'closed')) AS open_tickets
        FROM public.schools s
        LEFT JOIN public.school_subscriptions ss ON ss.school_id = s.id
        LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
        LEFT JOIN public.school_storage_usage su ON su.school_id = s.id
        WHERE s.deleted_at IS NULL
        ORDER BY students_count DESC, mrr_inr DESC, s.name ASC
        LIMIT 30
    ) ts;

    RETURN jsonb_build_object(
        'kpis', v_kpis,
        'monthly_trends', v_school_growth,
        'subscription_lifecycle', v_churn_summary,
        'revenue_by_plan', v_rev_by_plan,
        'mrr_movement', v_mrr_movement,
        'cohort_conversion', v_cohorts,
        'feature_adoption', v_feature_adoption,
        'payment_failures', v_payment_failures,
        'storage_top_schools', v_storage_top,
        'top_schools_by_usage', v_top_schools
    );
END;
$function$;
