-- ============================================================================
-- Migration 665: Platform Stored Procedures — Support Sessions, Subscriptions,
--                Entitlements, Config, Audit, Data/Backups, DPDP Compliance,
--                Notifications, Security & Analytics
-- ============================================================================

BEGIN;

-- ============================================================================
-- A. SUPPORT SESSIONS (Zero-Password-Impersonation, Scoped & Audited)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_create_support_session(
    p_platform_user_id UUID,
    p_school_id UUID,
    p_reason TEXT,
    p_permission_keys TEXT[],
    p_duration_minutes INT DEFAULT 30,
    p_target_context_role TEXT DEFAULT 'school_support_viewer',
    p_ticket_id UUID DEFAULT NULL,
    p_ip_address TEXT DEFAULT NULL,
    p_user_agent TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_user RECORD;
    v_school RECORD;
    v_session_id UUID := gen_random_uuid();
    v_code TEXT := 'SUP-' || UPPER(SUBSTRING(REPLACE(v_session_id::text, '-', '') FROM 1 FOR 8));
    v_has_sensitive BOOLEAN := FALSE;
    v_requires_approval BOOLEAN := FALSE;
    v_status TEXT := 'active';
    v_dur INT := LEAST(GREATEST(COALESCE(p_duration_minutes, 30), 5), 120);
    v_started TIMESTAMPTZ := NOW();
    v_expires TIMESTAMPTZ := NOW() + make_interval(mins => v_dur);
    v_key TEXT;
    v_is_sens BOOLEAN;
BEGIN
    IF NULLIF(TRIM(p_reason), '') IS NULL OR char_length(TRIM(p_reason)) < 10 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'A descriptive support reason (min 10 chars) is mandatory');
    END IF;

    SELECT * INTO v_user FROM public.platform_users WHERE id = p_platform_user_id AND status = 'active' AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Active platform user not found');
    END IF;

    -- Enforce staff school scope restriction
    IF NOT v_user.all_schools_scope AND NOT v_user.is_platform_owner THEN
        IF NOT EXISTS (
            SELECT 1 FROM public.platform_user_school_scopes
            WHERE platform_user_id = p_platform_user_id AND school_id = p_school_id
        ) THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'You are not authorized to access this school');
        END IF;
    END IF;

    SELECT * INTO v_school FROM public.schools WHERE id = p_school_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Target school not found');
    END IF;

    IF p_permission_keys IS NULL OR COALESCE(array_length(p_permission_keys, 1), 0) = 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Select at least one support permission');
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM public.support_permission_definitions
        WHERE permission_key = ANY(p_permission_keys) AND is_sensitive = TRUE
    ) INTO v_has_sensitive;

    IF v_has_sensitive AND NOT v_user.is_platform_owner THEN
        v_requires_approval := TRUE;
        v_status := 'pending_approval';
        v_started := NULL;
        v_expires := NULL;
    END IF;

    INSERT INTO public.support_sessions (
        id, session_code, platform_user_id, school_id, target_context_role, reason,
        ticket_id, status, requires_approval, duration_minutes, started_at, expires_at,
        ip_address, user_agent
    )
    VALUES (
        v_session_id, v_code, p_platform_user_id, p_school_id,
        COALESCE(NULLIF(TRIM(p_target_context_role), ''), 'school_support_viewer'),
        TRIM(p_reason), p_ticket_id, v_status, v_requires_approval, v_dur,
        v_started, v_expires, p_ip_address, p_user_agent
    );

    FOREACH v_key IN ARRAY p_permission_keys LOOP
        SELECT COALESCE(is_sensitive, FALSE) INTO v_is_sens
        FROM public.support_permission_definitions WHERE permission_key = v_key;
        IF FOUND THEN
            INSERT INTO public.support_session_permissions (session_id, permission_key, is_sensitive, granted)
            VALUES (v_session_id, v_key, v_is_sens, TRUE)
            ON CONFLICT (session_id, permission_key) DO NOTHING;
        END IF;
    END LOOP;

    IF v_requires_approval THEN
        INSERT INTO public.support_access_approvals (session_id, requested_by, status)
        VALUES (v_session_id, p_platform_user_id, 'pending');
    END IF;

    PERFORM public.fn_platform_record_audit(
        p_platform_user_id, 'platform_user', v_user.email, v_user.full_name,
        p_school_id, NULL, 'SUPPORT_SESSION_CREATE', 'support_sessions', v_session_id::text,
        v_session_id, TRIM(p_reason), NULL, p_ip_address, p_user_agent, 'success',
        jsonb_build_object('permissions', to_jsonb(p_permission_keys), 'requires_approval', v_requires_approval, 'status', v_status)
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'session', jsonb_build_object(
            'id', v_session_id,
            'session_code', v_code,
            'school_id', p_school_id,
            'school_name', v_school.name,
            'platform_user_id', p_platform_user_id,
            'actor_name', v_user.full_name,
            'actor_email', v_user.email,
            'reason', TRIM(p_reason),
            'status', v_status,
            'requires_approval', v_requires_approval,
            'duration_minutes', v_dur,
            'started_at', v_started,
            'expires_at', v_expires,
            'permissions', to_jsonb(p_permission_keys)
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_decide_support_session(
    p_session_id UUID,
    p_approver_id UUID,
    p_decision TEXT,
    p_note TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_sess RECORD;
    v_approver RECORD;
BEGIN
    SELECT * INTO v_sess FROM public.support_sessions WHERE id = p_session_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Support session not found');
    END IF;
    IF v_sess.status <> 'pending_approval' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Session is not awaiting approval');
    END IF;
    IF v_sess.platform_user_id = p_approver_id THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Requester cannot self-approve sensitive support access');
    END IF;

    SELECT * INTO v_approver FROM public.platform_users WHERE id = p_approver_id AND status = 'active' AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Approver account not active');
    END IF;

    IF LOWER(p_decision) = 'approve' THEN
        UPDATE public.support_sessions
        SET status = 'active',
            started_at = NOW(),
            expires_at = NOW() + make_interval(mins => v_sess.duration_minutes),
            updated_at = NOW()
        WHERE id = p_session_id;

        UPDATE public.support_access_approvals
        SET status = 'approved', approved_by = p_approver_id, decision_note = p_note, decided_at = NOW()
        WHERE session_id = p_session_id;
    ELSIF LOWER(p_decision) = 'reject' THEN
        UPDATE public.support_sessions
        SET status = 'rejected', ended_at = NOW(), ended_by = p_approver_id, revoke_reason = p_note, updated_at = NOW()
        WHERE id = p_session_id;

        UPDATE public.support_access_approvals
        SET status = 'rejected', approved_by = p_approver_id, decision_note = p_note, decided_at = NOW()
        WHERE session_id = p_session_id;
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'error', 'Decision must be approve or reject');
    END IF;

    PERFORM public.fn_platform_record_audit(
        p_approver_id, 'platform_user', v_approver.email, v_approver.full_name,
        v_sess.school_id, NULL, 'SUPPORT_SESSION_' || UPPER(p_decision), 'support_sessions', p_session_id::text,
        p_session_id, p_note, NULL, NULL, NULL, 'success', '{}'::jsonb
    );

    RETURN jsonb_build_object('success', TRUE, 'decision', LOWER(p_decision));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_validate_support_session(
    p_session_id UUID,
    p_platform_user_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_sess RECORD;
    v_school RECORD;
    v_user RECORD;
    v_perms TEXT[];
    v_mapped TEXT[];
BEGIN
    SELECT * INTO v_sess
    FROM public.support_sessions
    WHERE id = p_session_id AND platform_user_id = p_platform_user_id
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Support session not found for actor');
    END IF;

    SELECT * INTO v_user FROM public.platform_users WHERE id = p_platform_user_id AND status = 'active' AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Platform actor account is inactive or deleted');
    END IF;

    IF v_sess.status = 'active' AND v_sess.expires_at IS NOT NULL AND v_sess.expires_at <= NOW() THEN
        UPDATE public.support_sessions SET status = 'expired', ended_at = v_sess.expires_at, updated_at = NOW()
        WHERE id = p_session_id;
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Support session has expired');
    END IF;

    IF v_sess.status <> 'active' THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Support session is ' || v_sess.status);
    END IF;

    SELECT id, name, school_code, subscription_status INTO v_school
    FROM public.schools WHERE id = v_sess.school_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Target school not found');
    END IF;

    SELECT COALESCE(ARRAY_AGG(ssp.permission_key), ARRAY[]::text[])
    INTO v_perms
    FROM public.support_session_permissions ssp
    WHERE ssp.session_id = p_session_id AND ssp.granted = TRUE;

    SELECT COALESCE(ARRAY_AGG(DISTINCT k), ARRAY[]::text[])
    INTO v_mapped
    FROM public.support_permission_definitions spd
    CROSS JOIN LATERAL unnest(spd.maps_to_school_keys) AS k
    WHERE spd.permission_key = ANY(v_perms);

    RETURN jsonb_build_object(
        'valid', TRUE,
        'session_id', v_sess.id,
        'session_code', v_sess.session_code,
        'school_id', v_sess.school_id,
        'school_name', v_school.name,
        'school_code', v_school.school_code,
        'platform_user_id', v_user.id,
        'actor_name', v_user.full_name,
        'actor_email', v_user.email,
        'reason', v_sess.reason,
        'started_at', v_sess.started_at,
        'expires_at', v_sess.expires_at,
        'support_permissions', to_jsonb(v_perms),
        'mapped_school_keys', to_jsonb(v_mapped)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_end_support_session(
    p_session_id UUID,
    p_actor_id UUID,
    p_action TEXT DEFAULT 'end',
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_sess RECORD;
    v_actor RECORD;
    v_new_status TEXT := CASE WHEN LOWER(p_action) = 'revoke' THEN 'revoked' ELSE 'ended' END;
BEGIN
    SELECT * INTO v_sess FROM public.support_sessions WHERE id = p_session_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Support session not found');
    END IF;

    UPDATE public.support_sessions
    SET status = v_new_status,
        ended_at = NOW(),
        ended_by = p_actor_id,
        revoke_reason = COALESCE(p_reason, revoke_reason),
        updated_at = NOW()
    WHERE id = p_session_id;

    SELECT email, full_name INTO v_actor FROM public.platform_users WHERE id = p_actor_id;

    PERFORM public.fn_platform_record_audit(
        p_actor_id, 'platform_user', v_actor.email, v_actor.full_name,
        v_sess.school_id, NULL, 'SUPPORT_SESSION_' || UPPER(v_new_status), 'support_sessions', p_session_id::text,
        p_session_id, p_reason, NULL, NULL, NULL, 'success', '{}'::jsonb
    );

    RETURN jsonb_build_object('success', TRUE, 'status', v_new_status);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_list_support_sessions(
    p_school_id UUID DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    -- Auto-expire stale active sessions
    UPDATE public.support_sessions
    SET status = 'expired', ended_at = expires_at, updated_at = NOW()
    WHERE status = 'active' AND expires_at IS NOT NULL AND expires_at <= NOW();

    RETURN jsonb_build_object(
        'sessions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', ss.id,
                'session_code', ss.session_code,
                'school_id', ss.school_id,
                'school_name', s.name,
                'school_code', s.school_code,
                'platform_user_id', ss.platform_user_id,
                'actor_name', pu.full_name,
                'actor_email', pu.email,
                'reason', ss.reason,
                'status', ss.status,
                'requires_approval', ss.requires_approval,
                'duration_minutes', ss.duration_minutes,
                'started_at', ss.started_at,
                'expires_at', ss.expires_at,
                'ended_at', ss.ended_at,
                'created_at', ss.created_at,
                'permissions', COALESCE((
                    SELECT jsonb_agg(ssp.permission_key)
                    FROM public.support_session_permissions ssp
                    WHERE ssp.session_id = ss.id AND ssp.granted = TRUE
                ), '[]'::jsonb),
                'events_count', (SELECT COUNT(*) FROM public.support_session_events se WHERE se.session_id = ss.id)
            ) ORDER BY ss.created_at DESC)
            FROM public.support_sessions ss
            JOIN public.schools s ON s.id = ss.school_id
            JOIN public.platform_users pu ON pu.id = ss.platform_user_id
            WHERE (p_school_id IS NULL OR ss.school_id = p_school_id)
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(ss.status) = LOWER(p_status))
              AND (p_actor_id IS NULL OR ss.platform_user_id = p_actor_id)
        ), '[]'::jsonb),
        'permission_definitions', COALESCE((
            SELECT jsonb_agg(row_to_json(d) ORDER BY d.display_order)
            FROM public.support_permission_definitions d
        ), '[]'::jsonb)
    );
END;
$$;

-- ============================================================================
-- B. SUBSCRIPTION ENTITLEMENTS, LIMITS, LIFECYCLE & IDEMPOTENT BILLING
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_check_school_entitlement(
    p_school_id UUID,
    p_feature_key TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_sub RECORD;
    v_school RECORD;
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
            'limit', COALESCE(sfo.limit_override, spf.limit_value, sf.default_limit)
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
        'plan_code', COALESCE(v_sub.plan_code, v_school.subscription_tier, 'premium'),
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

CREATE OR REPLACE FUNCTION public.fn_platform_change_school_subscription(
    p_school_id UUID,
    p_action TEXT,
    p_plan_code TEXT DEFAULT NULL,
    p_billing_cycle TEXT DEFAULT NULL,
    p_reason TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_sub RECORD;
    v_plan RECORD;
    v_prev_plan TEXT;
    v_prev_status TEXT;
    v_new_status TEXT;
    v_cycle TEXT;
    v_new_end TIMESTAMPTZ;
    v_grace_end TIMESTAMPTZ := NULL;
BEGIN
    SELECT * INTO v_sub FROM public.school_subscriptions WHERE school_id = p_school_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Subscription record not found for school');
    END IF;

    v_prev_plan := v_sub.plan_code;
    v_prev_status := v_sub.status;
    v_cycle := LOWER(COALESCE(p_billing_cycle, v_sub.billing_cycle, 'yearly'));

    IF p_plan_code IS NOT NULL THEN
        SELECT * INTO v_plan FROM public.subscription_plans WHERE LOWER(code) = LOWER(p_plan_code) LIMIT 1;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Target subscription plan not found');
        END IF;
    ELSE
        SELECT * INTO v_plan FROM public.subscription_plans WHERE id = v_sub.plan_id LIMIT 1;
    END IF;

    IF LOWER(p_action) IN ('activate', 'renew', 'upgrade', 'downgrade') THEN
        v_new_status := 'active';
        v_new_end := CASE
            WHEN v_cycle = 'monthly' THEN GREATEST(COALESCE(v_sub.current_period_end, NOW()), NOW()) + INTERVAL '30 days'
            WHEN v_cycle = 'trial' THEN NOW() + make_interval(days => COALESCE(v_plan.trial_days, 14))
            ELSE GREATEST(COALESCE(v_sub.current_period_end, NOW()), NOW()) + INTERVAL '365 days'
        END;
        IF LOWER(p_action) IN ('upgrade', 'downgrade') THEN
            v_new_end := CASE WHEN v_cycle = 'monthly' THEN NOW() + INTERVAL '30 days' ELSE NOW() + INTERVAL '365 days' END;
        END IF;
    ELSIF LOWER(p_action) = 'grace_period' THEN
        v_new_status := 'grace_period';
        v_new_end := v_sub.current_period_end;
        v_grace_end := NOW() + make_interval(days => COALESCE(v_sub.grace_period_days, 7));
    ELSIF LOWER(p_action) = 'cancel' THEN
        v_new_status := 'cancelled';
        v_new_end := v_sub.current_period_end;
    ELSIF LOWER(p_action) = 'expire' THEN
        v_new_status := 'expired';
        v_new_end := NOW();
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'error', 'Unsupported subscription action');
    END IF;

    UPDATE public.school_subscriptions
    SET plan_id = COALESCE(v_plan.id, plan_id),
        plan_code = COALESCE(v_plan.code, plan_code),
        billing_cycle = v_cycle,
        status = v_new_status,
        current_period_end = v_new_end,
        grace_period_ends_at = v_grace_end,
        cancelled_at = CASE WHEN v_new_status = 'cancelled' THEN NOW() ELSE cancelled_at END,
        cancel_reason = CASE WHEN v_new_status = 'cancelled' THEN p_reason ELSE cancel_reason END,
        unit_price = CASE WHEN v_cycle = 'monthly' THEN COALESCE(v_plan.price_per_month, unit_price) ELSE COALESCE(v_plan.price_per_year, unit_price) END,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE school_id = p_school_id;

    UPDATE public.schools
    SET subscription_status = v_new_status,
        subscription_tier = COALESCE(v_plan.code, subscription_tier),
        subscription_end_date = v_new_end,
        max_students = COALESCE(v_plan.max_students, max_students),
        updated_at = NOW()
    WHERE id = p_school_id;

    UPDATE public.school_storage_usage
    SET quota_mb = COALESCE(v_plan.max_storage_mb, quota_mb)
    WHERE school_id = p_school_id;

    INSERT INTO public.subscription_events (
        school_id, subscription_id, event_type, previous_plan, new_plan, previous_status, new_status, actor_id, reason
    )
    VALUES (
        p_school_id, v_sub.id, LOWER(p_action), v_prev_plan, COALESCE(v_plan.code, v_prev_plan), v_prev_status, v_new_status, p_actor_id, p_reason
    );

    RETURN jsonb_build_object('success', TRUE, 'status', v_new_status, 'plan_code', COALESCE(v_plan.code, v_prev_plan), 'period_end', v_new_end);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_record_payment_idempotent(
    p_school_id UUID,
    p_invoice_id UUID,
    p_gateway TEXT,
    p_gateway_order_id TEXT,
    p_gateway_payment_id TEXT,
    p_idempotency_key TEXT,
    p_amount NUMERIC,
    p_status TEXT,
    p_webhook_verified BOOLEAN,
    p_failure_reason TEXT DEFAULT NULL,
    p_raw_event JSONB DEFAULT '{}'::jsonb,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_existing RECORD;
    v_payment_id UUID;
BEGIN
    SELECT * INTO v_existing FROM public.subscription_payments WHERE idempotency_key = p_idempotency_key LIMIT 1;
    IF FOUND THEN
        RETURN jsonb_build_object('success', TRUE, 'duplicate', TRUE, 'payment_id', v_existing.id, 'status', v_existing.status);
    END IF;

    INSERT INTO public.subscription_payments (
        invoice_id, school_id, gateway, gateway_order_id, gateway_payment_id, idempotency_key,
        amount, status, webhook_verified, failure_reason, raw_event, recorded_by
    )
    VALUES (
        p_invoice_id, p_school_id, p_gateway, p_gateway_order_id, p_gateway_payment_id, p_idempotency_key,
        p_amount, LOWER(p_status), p_webhook_verified, p_failure_reason, COALESCE(p_raw_event, '{}'::jsonb), p_actor_id
    )
    RETURNING id INTO v_payment_id;

    IF LOWER(p_status) = 'captured' AND p_webhook_verified = TRUE THEN
        IF p_invoice_id IS NOT NULL THEN
            UPDATE public.subscription_invoices
            SET status = 'paid', paid_at = NOW(), updated_at = NOW()
            WHERE id = p_invoice_id;
        END IF;

        PERFORM public.fn_platform_change_school_subscription(
            p_school_id, 'renew', NULL, NULL, 'Verified payment captured: ' || COALESCE(p_gateway_payment_id, p_idempotency_key), p_actor_id
        );
    ELSIF LOWER(p_status) = 'failed' AND p_invoice_id IS NOT NULL THEN
        UPDATE public.subscription_invoices
        SET status = 'failed', updated_at = NOW()
        WHERE id = p_invoice_id AND status <> 'paid';
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'duplicate', FALSE, 'payment_id', v_payment_id, 'status', LOWER(p_status));
END;
$$;

-- ============================================================================
-- C. GLOBAL SETTINGS, AUDIT LOGS, DATA/STORAGE, COMPLIANCE, NOTIFICATIONS & ANALYTICS
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_save_setting(
    p_setting_key TEXT,
    p_value_json JSONB,
    p_change_note TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row RECORD;
    v_new_ver INT;
    v_existing_val JSONB;
    v_merged JSONB;
    v_k TEXT;
BEGIN
    SELECT * INTO v_row FROM public.platform_settings WHERE setting_key = p_setting_key;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Setting key not found');
    END IF;

    v_existing_val := COALESCE(v_row.value_json, '{}'::jsonb);
    v_merged := v_existing_val || COALESCE(p_value_json, '{}'::jsonb);
    v_new_ver := v_row.version + 1;

    -- Strip raw secrets before persisting in settings (store only masked flag)
    FOREACH v_k IN ARRAY v_row.secret_masked_fields LOOP
        IF v_merged ? v_k AND NULLIF(TRIM(v_merged->>v_k), '') IS NOT NULL AND (v_merged->>v_k) <> '********' THEN
            v_merged := (v_merged - v_k) || jsonb_build_object('has_' || v_k, TRUE);
        ELSIF v_merged ? v_k THEN
            v_merged := v_merged - v_k;
        END IF;
    END LOOP;

    UPDATE public.platform_settings
    SET value_json = v_merged, version = v_new_ver, updated_by = p_actor_id, updated_at = NOW()
    WHERE id = v_row.id;

    INSERT INTO public.platform_setting_versions (setting_id, setting_key, version, value_json, change_note, changed_by)
    VALUES (v_row.id, p_setting_key, v_new_ver, v_merged, p_change_note, p_actor_id);

    RETURN jsonb_build_object('success', TRUE, 'setting_key', p_setting_key, 'version', v_new_ver, 'value_json', v_merged);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_list_audit_logs(
    p_search TEXT DEFAULT NULL,
    p_school_id UUID DEFAULT NULL,
    p_actor_type TEXT DEFAULT NULL,
    p_action TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_support_session_id UUID DEFAULT NULL,
    p_start_date TIMESTAMPTZ DEFAULT NULL,
    p_end_date TIMESTAMPTZ DEFAULT NULL,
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
        SELECT l.*, s.name AS target_school_name, s.school_code AS target_school_code
        FROM public.platform_audit_logs l
        LEFT JOIN public.schools s ON s.id = l.target_school_id
        WHERE (p_school_id IS NULL OR l.target_school_id = p_school_id)
          AND (NULLIF(TRIM(p_actor_type), '') IS NULL OR LOWER(p_actor_type) = 'all' OR LOWER(l.actor_type) = LOWER(p_actor_type))
          AND (NULLIF(TRIM(p_action), '') IS NULL OR LOWER(p_action) = 'all' OR l.action ILIKE '%' || TRIM(p_action) || '%')
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(l.status) = LOWER(p_status))
          AND (p_support_session_id IS NULL OR l.support_session_id = p_support_session_id)
          AND (p_start_date IS NULL OR l.created_at >= p_start_date)
          AND (p_end_date IS NULL OR l.created_at <= p_end_date)
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR COALESCE(l.actor_email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(l.actor_name, '') ILIKE '%' || TRIM(p_search) || '%'
              OR l.action ILIKE '%' || TRIM(p_search) || '%'
              OR l.resource ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(l.reason, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(l.correlation_id, '') ILIKE '%' || TRIM(p_search) || '%'
          )
    )
    SELECT
        (SELECT COUNT(*) FROM filtered),
        COALESCE((SELECT jsonb_agg(row_to_json(t)) FROM (SELECT * FROM filtered ORDER BY created_at DESC LIMIT v_limit OFFSET v_offset) t), '[]'::jsonb)
    INTO v_total, v_items;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', GREATEST(COALESCE(p_page, 1), 1), 'page_size', v_limit);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_get_analytics(
    p_days INT DEFAULT 90
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_school_growth JSONB;
    v_churn_summary JSONB;
    v_feature_adoption JSONB;
    v_payment_failures JSONB;
    v_storage_top JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'month', TO_CHAR(m.dt, 'Mon YYYY'),
        'total_schools', (SELECT COUNT(*) FROM public.schools s WHERE s.deleted_at IS NULL AND s.created_at <= m.dt + INTERVAL '1 month'),
        'new_schools', (SELECT COUNT(*) FROM public.schools s WHERE s.deleted_at IS NULL AND date_trunc('month', s.created_at) = m.dt),
        'students', (SELECT COUNT(*) FROM public.profiles p WHERE LOWER(p.role) = 'student' AND p.created_at <= m.dt + INTERVAL '1 month'),
        'teachers', (SELECT COUNT(*) FROM public.profiles p WHERE LOWER(p.role) = 'teacher' AND p.created_at <= m.dt + INTERVAL '1 month'),
        'revenue', COALESCE((SELECT SUM(sp.amount) FROM public.subscription_payments sp WHERE sp.status = 'captured' AND date_trunc('month', sp.created_at) = m.dt), 0)
    ) ORDER BY m.dt), '[]'::jsonb)
    INTO v_school_growth
    FROM generate_series(date_trunc('month', NOW()) - INTERVAL '5 months', date_trunc('month', NOW()), INTERVAL '1 month') AS m(dt);

    SELECT jsonb_build_object(
        'active', COUNT(*) FILTER (WHERE status = 'active'),
        'trial', COUNT(*) FILTER (WHERE status = 'trial'),
        'grace_period', COUNT(*) FILTER (WHERE status = 'grace_period'),
        'expired', COUNT(*) FILTER (WHERE status = 'expired'),
        'suspended', COUNT(*) FILTER (WHERE status = 'suspended'),
        'cancelled', COUNT(*) FILTER (WHERE status = 'cancelled'),
        'churn_rate_pct', ROUND(
            CASE WHEN COUNT(*) = 0 THEN 0
            ELSE (COUNT(*) FILTER (WHERE status IN ('cancelled', 'expired'))::numeric / COUNT(*)::numeric) * 100.0 END, 2
        )
    ) INTO v_churn_summary FROM public.school_subscriptions;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'module_id', m.id,
        'module_name', m.name,
        'globally_enabled', m.is_enabled,
        'enabled_schools', (
            SELECT COUNT(*) FROM public.schools s
            WHERE s.deleted_at IS NULL AND COALESCE((s.module_toggles ->> m.id)::boolean, m.is_enabled) = TRUE
        )
    ) ORDER BY m.name), '[]'::jsonb)
    INTO v_feature_adoption
    FROM public.modules m;

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_payment_failures
    FROM (
        SELECT sp.id, sp.school_id, s.name AS school_name, sp.amount, sp.gateway, sp.failure_reason, sp.created_at
        FROM public.subscription_payments sp
        JOIN public.schools s ON s.id = sp.school_id
        WHERE sp.status = 'failed'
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

    RETURN jsonb_build_object(
        'monthly_trends', v_school_growth,
        'subscription_lifecycle', v_churn_summary,
        'feature_adoption', v_feature_adoption,
        'payment_failures', v_payment_failures,
        'storage_top_schools', v_storage_top
    );
END;
$$;

COMMIT;
