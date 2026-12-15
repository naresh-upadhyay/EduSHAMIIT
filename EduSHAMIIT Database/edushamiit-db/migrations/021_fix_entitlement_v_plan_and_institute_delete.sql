-- 021_fix_entitlement_v_plan_and_institute_delete.sql
-- 1. Fix fn_platform_check_institute_entitlement so v_sub / v_plan use typed %ROWTYPE
--    records instead of unassigned RECORD variables (prevents PostgreSQL runtime error
--    "record v_plan is not assigned yet" -> HTTP 503 when an institute has no
--    institute_subscriptions row or NULL plan_id).
-- 2. Add fn_platform_delete_institute for safe tenant deletion with domain reclamation
--    and session/profile cleanup.

CREATE OR REPLACE FUNCTION public.fn_platform_check_institute_entitlement(
    p_institute_id uuid,
    p_feature_key text DEFAULT NULL::text
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_institute public.institutes%ROWTYPE;
    v_sub public.institute_subscriptions%ROWTYPE;
    v_plan public.subscription_plans%ROWTYPE;
    v_effective_status TEXT;
    v_in_grace BOOLEAN := FALSE;
    v_students_count INT := 0;
    v_teachers_count INT := 0;
    v_users_count INT := 0;
    v_storage_mb NUMERIC := 0;
    v_features JSONB := '{}'::jsonb;
    v_requested JSONB := NULL;
BEGIN
    SELECT * INTO v_institute FROM public.institutes WHERE id = p_institute_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('allowed', FALSE, 'reason', 'Institute not found');
    END IF;

    SELECT * INTO v_sub FROM public.institute_subscriptions WHERE institute_id = p_institute_id;
    IF v_sub.plan_id IS NOT NULL THEN
        SELECT * INTO v_plan FROM public.subscription_plans WHERE id = v_sub.plan_id;
    ELSIF NULLIF(TRIM(COALESCE(v_institute.subscription_tier, '')), '') IS NOT NULL THEN
        SELECT * INTO v_plan
        FROM public.subscription_plans
        WHERE LOWER(code) = LOWER(TRIM(v_institute.subscription_tier))
        LIMIT 1;
    END IF;

    v_effective_status := LOWER(COALESCE(v_sub.status, v_institute.subscription_status, 'active'));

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
    WHERE p.institute_id = p_institute_id
      AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id);

    SELECT COALESCE(file_storage_mb + db_size_mb, 0) INTO v_storage_mb
    FROM public.institute_storage_usage WHERE institute_id = p_institute_id;

    SELECT COALESCE(jsonb_object_agg(
        sf.feature_key,
        jsonb_build_object(
            'enabled', COALESCE(sfo.is_enabled, spf.is_enabled, (v_sub.plan_id IS NULL AND v_plan.id IS NULL)),
            'limit', COALESCE(
                sfo.limit_override,
                spf.limit_value,
                CASE sf.feature_key
                    WHEN 'limit.max_students' THEN COALESCE(v_plan.max_students, v_institute.max_students)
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
    LEFT JOIN public.subscription_plan_features spf
        ON spf.plan_id = COALESCE(v_sub.plan_id, v_plan.id)
       AND spf.feature_key = sf.feature_key
    LEFT JOIN public.institute_feature_overrides sfo
        ON sfo.institute_id = p_institute_id
       AND sfo.feature_key = sf.feature_key
       AND (sfo.expires_at IS NULL OR sfo.expires_at > NOW());

    IF p_feature_key IS NOT NULL THEN
        v_requested := v_features -> p_feature_key;
    END IF;

    RETURN jsonb_build_object(
        'allowed', (v_effective_status IN ('active', 'trial', 'grace_period')),
        'status', v_effective_status,
        'in_grace_period', v_in_grace,
        'plan_code', COALESCE(v_sub.plan_code, v_plan.code, v_institute.subscription_tier, 'premium'),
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
$function$;


CREATE OR REPLACE FUNCTION public.fn_platform_delete_institute(
    p_institute_id uuid,
    p_actor_id uuid DEFAULT NULL::uuid
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_name TEXT;
    v_domains TEXT[];
BEGIN
    SELECT name INTO v_name
    FROM public.institutes
    WHERE id = p_institute_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Institute not found');
    END IF;

    SELECT COALESCE(array_agg(domain), ARRAY[]::TEXT[]) INTO v_domains
    FROM public.institute_domains
    WHERE institute_id = p_institute_id;

    DELETE FROM public.institute_domains
    WHERE institute_id = p_institute_id;

    IF to_regclass('public.institute_admin_invitations') IS NOT NULL THEN
        UPDATE public.institute_admin_invitations
        SET status = 'revoked'
        WHERE institute_id = p_institute_id AND status = 'pending';
    END IF;

    UPDATE public.institute_subscriptions
    SET status = 'cancelled', updated_at = NOW()
    WHERE institute_id = p_institute_id;

    DELETE FROM public.user_active_sessions
    WHERE user_id IN (
        SELECT p.id FROM public.profiles p
        WHERE p.institute_id = p_institute_id
          AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)
    );

    UPDATE public.profiles p
    SET status = 'Inactive', updated_at = NOW()
    WHERE p.institute_id = p_institute_id
      AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id);

    DELETE FROM public.platform_user_institute_scopes
    WHERE institute_id = p_institute_id;

    UPDATE public.institutes
    SET deleted_at = NOW(),
        subscription_status = 'cancelled',
        custom_domain = NULL,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_institute_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', p_institute_id,
        'name', v_name,
        'released_domains', to_jsonb(v_domains)
    );
END;
$function$;

GRANT EXECUTE ON FUNCTION public.fn_platform_check_institute_entitlement(uuid, text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_delete_institute(uuid, uuid) TO anon, authenticated, service_role;
