-- ============================================================================
-- Migration 671: Plan Column Quota Fallback in fn_platform_check_school_entitlement
-- Description:
--   Ensures subscription_plans.(max_students, max_teachers, max_users, max_storage_mb)
--   are honored cleanly even if subscription_plan_features rows are absent.
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.fn_platform_check_school_entitlement(
    p_school_id UUID,
    p_feature_key TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_school RECORD;
    v_sub RECORD;
    v_plan RECORD;
    v_effective_status TEXT;
    v_in_grace BOOLEAN := FALSE;
    v_students_count INT := 0;
    v_teachers_count INT := 0;
    v_users_count INT := 0;
    v_storage_mb NUMERIC := 0;
    v_features JSONB := '{}'::jsonb;
    v_requested JSONB := NULL;
BEGIN
    SELECT * INTO v_school FROM public.schools WHERE id = p_school_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('allowed', FALSE, 'reason', 'School not found');
    END IF;

    SELECT * INTO v_sub FROM public.school_subscriptions WHERE school_id = p_school_id;
    IF v_sub.plan_id IS NOT NULL THEN
        SELECT * INTO v_plan FROM public.subscription_plans WHERE id = v_sub.plan_id;
    END IF;

    v_effective_status := LOWER(COALESCE(v_sub.status, v_school.subscription_status, 'active'));

    IF v_effective_status = 'trial' AND v_sub.trial_ends_at IS NOT NULL AND v_sub.trial_ends_at < NOW() THEN
        IF v_sub.grace_period_ends_at IS NOT NULL AND v_sub.grace_period_ends_at >= NOW() THEN
            v_effective_status := 'grace_period';
            v_in_grace := TRUE;
        ELSE
            v_effective_status := 'expired';
        END IF;
    ELSIF v_effective_status = 'active' AND v_sub.current_period_end IS NOT NULL AND v_sub.current_period_end < NOW() THEN
        IF v_sub.grace_period_ends_at IS NOT NULL AND v_sub.grace_period_ends_at >= NOW() THEN
            v_effective_status := 'grace_period';
            v_in_grace := TRUE;
        ELSIF NOW() <= v_sub.current_period_end + make_interval(days => COALESCE(v_sub.grace_period_days, 7)) THEN
            v_effective_status := 'grace_period';
            v_in_grace := TRUE;
        ELSE
            v_effective_status := 'expired';
        END IF;
    ELSIF v_effective_status = 'grace_period' THEN
        v_in_grace := TRUE;
    END IF;

    SELECT
        COUNT(*) FILTER (WHERE LOWER(role) = 'student'),
        COUNT(*) FILTER (WHERE LOWER(role) = 'teacher'),
        COUNT(*)
    INTO v_students_count, v_teachers_count, v_users_count
    FROM public.profiles p
    WHERE p.school_id = p_school_id
      AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id);

    SELECT COALESCE(file_storage_mb + db_size_mb, 0) INTO v_storage_mb
    FROM public.school_storage_usage WHERE school_id = p_school_id;

    SELECT COALESCE(jsonb_object_agg(
        sf.feature_key,
        jsonb_build_object(
            'enabled', COALESCE(sfo.is_enabled, spf.is_enabled, FALSE),
            'limit', COALESCE(
                sfo.limit_override,
                spf.limit_value,
                CASE sf.feature_key
                    WHEN 'limit.max_students' THEN v_plan.max_students
                    WHEN 'limit.max_teachers' THEN v_plan.max_teachers
                    WHEN 'limit.max_users' THEN v_plan.max_users
                    WHEN 'limit.max_storage_mb' THEN v_plan.max_storage_mb
                    ELSE NULL
                END,
                sf.default_limit
            )
        )
    ), '{}'::jsonb)
    INTO v_features
    FROM public.subscription_features sf
    LEFT JOIN public.subscription_plan_features spf ON spf.plan_id = v_sub.plan_id AND spf.feature_key = sf.feature_key
    LEFT JOIN public.school_feature_overrides sfo ON sfo.school_id = p_school_id AND sfo.feature_key = sf.feature_key
        AND (sfo.expires_at IS NULL OR sfo.expires_at > NOW());

    IF p_feature_key IS NOT NULL THEN
        v_requested := v_features -> p_feature_key;
    END IF;

    RETURN jsonb_build_object(
        'allowed', (v_effective_status IN ('active', 'trial', 'grace_period')),
        'status', v_effective_status,
        'in_grace_period', v_in_grace,
        'plan_code', COALESCE(v_sub.plan_code, v_plan.code, v_school.subscription_tier, 'premium'),
        'usage', jsonb_build_object(
            'students', v_students_count,
            'teachers', v_teachers_count,
            'users', v_users_count,
            'storage_mb', ROUND(COALESCE(v_storage_mb, 0), 2)
        ),
        'features', v_features,
        'requested_feature', v_requested
    );
END;
$$;

COMMIT;
