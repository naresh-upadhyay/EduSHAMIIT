-- ============================================================================
-- Migration 707: Remove Hardcoded Synthetic Metrics in Campus Energy SP & Audit Cache
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.sp_get_campus_energy_overview(p_school_id uuid, p_period text DEFAULT '30d'::text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_days INTEGER := CASE
        WHEN p_period = '7d' THEN 7
        WHEN p_period = '90d' THEN 90
        ELSE 30
    END;
    v_policy RECORD;
    v_has_policy BOOLEAN := FALSE;
    v_latest RECORD;
    v_prev RECORD;
    v_monthly_kwh NUMERIC := 0.0;
    v_monthly_cost NUMERIC := 0.0;
    v_monthly_co2_t NUMERIC := 0.0;
    v_today_kwh NUMERIC := 0.0;
    v_today_cost NUMERIC := 0.0;
    v_today_trend NUMERIC := 0.0;
    v_active_cnt INTEGER := 0;
    v_idle_cnt INTEGER := 0;
    v_offline_cnt INTEGER := 0;
    v_total_devs INTEGER := 0;
    v_uptime_pct NUMERIC := 0.0;
    v_idle_pct NUMERIC := 0.0;
    v_offline_pct NUMERIC := 0.0;
    v_trend_json JSONB := '[]'::jsonb;
    v_device_types_json JSONB := '[]'::jsonb;
    v_locations_json JSONB := '[]'::jsonb;
BEGIN
    SELECT * INTO v_policy
    FROM public.campus_energy_policies
    WHERE school_id = p_school_id
    LIMIT 1;
    v_has_policy := FOUND;

    -- Real live device counts from public.devices
    SELECT
        COUNT(*)::int,
        COUNT(*) FILTER (WHERE is_online = TRUE AND power_state = TRUE)::int,
        COUNT(*) FILTER (WHERE is_online = TRUE AND COALESCE(power_state, FALSE) = FALSE)::int,
        COUNT(*) FILTER (WHERE COALESCE(is_online, FALSE) = FALSE)::int
    INTO v_total_devs, v_active_cnt, v_idle_cnt, v_offline_cnt
    FROM public.devices
    WHERE school_id = p_school_id;

    IF v_total_devs > 0 THEN
        v_uptime_pct := ROUND((v_active_cnt::numeric / v_total_devs::numeric) * 100.0, 1);
        v_idle_pct := ROUND((v_idle_cnt::numeric / v_total_devs::numeric) * 100.0, 1);
        v_offline_pct := ROUND((v_offline_cnt::numeric / v_total_devs::numeric) * 100.0, 1);
    END IF;

    -- Real aggregates from campus_energy_daily_aggregates
    SELECT
        COALESCE(SUM(total_energy_kwh), 0.0),
        COALESCE(SUM(total_cost_inr), 0.0),
        ROUND((COALESCE(SUM(total_co2_kg), 0.0) / 1000.0)::numeric, 2)
    INTO v_monthly_kwh, v_monthly_cost, v_monthly_co2_t
    FROM public.campus_energy_daily_aggregates
    WHERE school_id = p_school_id
      AND metric_date >= (CURRENT_DATE - v_days);

    SELECT total_energy_kwh, total_cost_inr INTO v_latest
    FROM public.campus_energy_daily_aggregates
    WHERE school_id = p_school_id
    ORDER BY metric_date DESC
    LIMIT 1;

    IF FOUND THEN
        v_today_kwh := COALESCE(v_latest.total_energy_kwh, 0.0);
        v_today_cost := COALESCE(v_latest.total_cost_inr, 0.0);
        SELECT total_energy_kwh INTO v_prev
        FROM public.campus_energy_daily_aggregates
        WHERE school_id = p_school_id
        ORDER BY metric_date DESC
        OFFSET 1 LIMIT 1;
        IF FOUND AND COALESCE(v_prev.total_energy_kwh, 0) > 0 THEN
            v_today_trend := ROUND(((v_today_kwh - v_prev.total_energy_kwh) / v_prev.total_energy_kwh) * 100.0, 1);
        END IF;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'date', to_char(sub.metric_date, 'YYYY-MM-DD'),
            'label', to_char(sub.metric_date, 'DD Mon'),
            'daily_kwh', ROUND(sub.total_energy_kwh::numeric, 1),
            'moving_avg_kwh', ROUND(sub.moving_avg_7d_kwh::numeric, 1),
            'cost_inr', ROUND(sub.total_cost_inr::numeric, 0),
            'co2_kg', ROUND(sub.total_co2_kg::numeric, 1)
        ) ORDER BY sub.metric_date ASC
    ), '[]'::jsonb)
    INTO v_trend_json
    FROM (
        SELECT metric_date, total_energy_kwh, moving_avg_7d_kwh, total_cost_inr, total_co2_kg
        FROM public.campus_energy_daily_aggregates
        WHERE school_id = p_school_id
          AND metric_date >= (CURRENT_DATE - v_days)
        ORDER BY metric_date DESC
        LIMIT v_days
    ) sub;

    -- Real device distribution by type
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'name', dt_name,
            'kwh', 0.0,
            'percentage', CASE WHEN v_total_devs > 0 THEN ROUND((cnt::numeric / v_total_devs::numeric) * 100.0, 1) ELSE 0.0 END,
            'color', '#2563EB',
            'count', cnt
        )
    ), '[]'::jsonb)
    INTO v_device_types_json
    FROM (
        SELECT COALESCE(dt.name, 'Other') AS dt_name, COUNT(d.id)::int AS cnt
        FROM public.devices d
        LEFT JOIN public.device_types dt ON dt.id = d.device_type_id
        WHERE d.school_id = p_school_id
        GROUP BY 1
        ORDER BY cnt DESC
    ) dt_agg;

    RETURN jsonb_build_object(
        'kpis', jsonb_build_object(
            'total_energy_today_kwh', ROUND(v_today_kwh::numeric, 1),
            'total_energy_today_trend', v_today_trend,
            'total_cost_today_inr', ROUND(v_today_cost::numeric, 0),
            'total_cost_today_trend', v_today_trend,
            'monthly_energy_kwh', ROUND(v_monthly_kwh::numeric, 1),
            'monthly_energy_trend', 0.0,
            'monthly_cost_inr', ROUND(v_monthly_cost::numeric, 0),
            'monthly_cost_trend', 0.0,
            'co2_emission_monthly_tonnes', v_monthly_co2_t,
            'co2_emission_trend', 0.0,
            'active_devices_count', v_active_cnt,
            'total_devices_count', v_total_devs,
            'uptime_pct', v_uptime_pct
        ),
        'trend', jsonb_build_object(
            'period_label', format('Last %s Days', v_days),
            'period_range', format('%s – %s', to_char(CURRENT_DATE - v_days, 'DD Mon YYYY'), to_char(CURRENT_DATE, 'DD Mon YYYY')),
            'total_kwh', ROUND(v_monthly_kwh::numeric, 1),
            'trend_vs_prev_pct', 0.0,
            'points', v_trend_json
        ),
        'device_types', v_device_types_json,
        'locations_top5', v_locations_json,
        'device_usage', jsonb_build_object(
            'uptime_pct', v_uptime_pct,
            'active_count', v_active_cnt,
            'active_pct', v_uptime_pct,
            'idle_count', v_idle_cnt,
            'idle_pct', v_idle_pct,
            'offline_count', v_offline_cnt,
            'offline_pct', v_offline_pct,
            'total_devices', v_total_devs
        ),
        'insights', '[]'::jsonb,
        'goals', jsonb_build_object(
            'monthly_target_kwh', CASE WHEN v_has_policy THEN COALESCE(v_policy.monthly_energy_target_kwh, 0.0) ELSE 0.0 END,
            'monthly_actual_kwh', ROUND(v_monthly_kwh::numeric, 1),
            'monthly_kwh_pct', CASE WHEN v_has_policy AND COALESCE(v_policy.monthly_energy_target_kwh, 0) > 0 THEN ROUND((v_monthly_kwh / v_policy.monthly_energy_target_kwh) * 100.0, 1) ELSE 0.0 END,
            'cost_target_inr', CASE WHEN v_has_policy THEN COALESCE(v_policy.monthly_cost_target_inr, 0.0) ELSE 0.0 END,
            'cost_actual_inr', ROUND(v_monthly_cost::numeric, 0),
            'cost_pct', CASE WHEN v_has_policy AND COALESCE(v_policy.monthly_cost_target_inr, 0) > 0 THEN ROUND((v_monthly_cost / v_policy.monthly_cost_target_inr) * 100.0, 1) ELSE 0.0 END,
            'emission_target_tonnes', CASE WHEN v_has_policy THEN COALESCE(v_policy.monthly_co2_target_tonnes, 0.0) ELSE 0.0 END,
            'emission_actual_tonnes', v_monthly_co2_t,
            'emission_pct', CASE WHEN v_has_policy AND COALESCE(v_policy.monthly_co2_target_tonnes, 0) > 0 THEN ROUND((v_monthly_co2_t / v_policy.monthly_co2_target_tonnes) * 100.0, 1) ELSE 0.0 END
        )
    );
END;
$function$;

-- Remove stale seeded mock audit metrics snapshot (device_management now aggregates real enterprise_audit_logs + devices)
DELETE FROM public.enterprise_audit_dashboard_metrics
WHERE user_summary::text LIKE '%Vikas Singh%';

COMMIT;
