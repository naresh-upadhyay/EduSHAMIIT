-- ============================================================================
-- 681_platform_school_360_and_onboarding_suite.sql
-- Forward-only migration: School Tenant 360 Detail Telemetry & Lifecycle SPs,
-- Subdomain/Code Availability Check, Invite Issue/Revoke, Trial Extension,
-- Feature Override Revert, Configuration Editor & DPDP Agreement Auto-Version.
-- ============================================================================

-- 1. Fix agreement acceptance to resolve current version automatically if omitted/mismatched
CREATE OR REPLACE FUNCTION public.fn_platform_record_agreement_acceptance(
    p_school_id UUID,
    p_agreement_id UUID,
    p_version_id UUID,
    p_accepted_by_user_id UUID,
    p_accepted_by_name TEXT,
    p_accepted_by_email TEXT,
    p_accepted_by_role TEXT,
    p_ip_address TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := gen_random_uuid();
    v_ver_id UUID := p_version_id;
BEGIN
    IF v_ver_id IS NULL OR v_ver_id = p_agreement_id OR NOT EXISTS (
        SELECT 1 FROM public.agreement_versions WHERE id = v_ver_id AND agreement_id = p_agreement_id
    ) THEN
        SELECT av.id INTO v_ver_id
        FROM public.agreement_versions av
        WHERE av.agreement_id = p_agreement_id AND av.is_current = TRUE
        ORDER BY av.created_at DESC
        LIMIT 1;
    END IF;

    IF v_ver_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'No active version found for agreement');
    END IF;

    INSERT INTO public.agreement_acceptances (
        id, school_id, agreement_id, version_id, accepted_by_user_id,
        accepted_by_name, accepted_by_email, accepted_by_role, ip_address
    )
    VALUES (
        v_id, p_school_id, p_agreement_id, v_ver_id, p_accepted_by_user_id,
        p_accepted_by_name, p_accepted_by_email, p_accepted_by_role, p_ip_address
    )
    ON CONFLICT (school_id, version_id) DO UPDATE SET
        accepted_at = NOW(),
        accepted_by_name = EXCLUDED.accepted_by_name,
        accepted_by_email = EXCLUDED.accepted_by_email,
        ip_address = COALESCE(EXCLUDED.ip_address, agreement_acceptances.ip_address)
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('success', TRUE, 'acceptance_id', v_id, 'version_id', v_ver_id);
END;
$function$;

-- 2. Real-time School Name / Code / Domain Availability & Slug Suggestion SP
CREATE OR REPLACE FUNCTION public.fn_platform_check_school_availability(
    p_name TEXT DEFAULT NULL,
    p_school_code TEXT DEFAULT NULL,
    p_custom_domain TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_clean_name TEXT := NULLIF(TRIM(COALESCE(p_name, '')), '');
    v_clean_code TEXT := NULLIF(UPPER(TRIM(COALESCE(p_school_code, ''))), '');
    v_clean_dom TEXT := NULLIF(LOWER(TRIM(COALESCE(p_custom_domain, ''))), '');
    v_slug TEXT;
    v_code_sug TEXT;
BEGIN
    v_slug := REGEXP_REPLACE(LOWER(COALESCE(v_clean_name, 'new-campus')), '[^a-z0-9]+', '-', 'g');
    v_slug := TRIM(BOTH '-' FROM v_slug);
    IF v_slug = '' THEN v_slug := 'new-campus'; END IF;

    v_code_sug := COALESCE(
        v_clean_code,
        'SCH-' || UPPER(SUBSTRING(REGEXP_REPLACE(COALESCE(v_clean_name, 'CAMPUS'), '[^A-Za-z0-9]', '', 'g') FROM 1 FOR 6))
    );

    RETURN jsonb_build_object(
        'name_available', CASE WHEN v_clean_name IS NULL THEN TRUE ELSE NOT EXISTS (
            SELECT 1 FROM public.schools WHERE LOWER(TRIM(name)) = LOWER(v_clean_name) AND deleted_at IS NULL
        ) END,
        'code_available', CASE WHEN v_clean_code IS NULL THEN TRUE ELSE NOT EXISTS (
            SELECT 1 FROM public.schools WHERE UPPER(TRIM(school_code)) = v_clean_code AND deleted_at IS NULL
        ) END,
        'domain_available', CASE WHEN v_clean_dom IS NULL THEN TRUE ELSE NOT EXISTS (
            SELECT 1 FROM public.schools WHERE LOWER(TRIM(custom_domain)) = v_clean_dom AND deleted_at IS NULL
        ) END,
        'suggested_code', v_code_sug,
        'suggested_domain', v_slug || '.edushamiit.in'
    );
END;
$function$;

-- 3. Issue / Resend & Revoke Admin Activation Invitation SPs
CREATE OR REPLACE FUNCTION public.fn_platform_resend_or_issue_school_invite(
    p_school_id UUID,
    p_email TEXT,
    p_full_name TEXT,
    p_phone TEXT,
    p_role_name TEXT,
    p_invitation_token_hash TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_school_name TEXT;
    v_inv_id UUID := gen_random_uuid();
BEGIN
    SELECT name INTO v_school_name FROM public.schools WHERE id = p_school_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'School not found');
    END IF;

    UPDATE public.school_admin_invitations
    SET status = 'revoked'
    WHERE school_id = p_school_id
      AND LOWER(email) = LOWER(TRIM(p_email))
      AND status = 'pending';

    INSERT INTO public.school_admin_invitations (
        id, school_id, email, full_name, phone, role_name, invitation_token_hash, expires_at, invited_by
    )
    VALUES (
        v_inv_id,
        p_school_id,
        LOWER(TRIM(p_email)),
        COALESCE(NULLIF(TRIM(p_full_name), ''), 'School Administrator'),
        NULLIF(TRIM(COALESCE(p_phone, '')), ''),
        COALESCE(NULLIF(TRIM(p_role_name), ''), 'admin'),
        p_invitation_token_hash,
        NOW() + INTERVAL '72 hours',
        p_actor_id
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'invitation_id', v_inv_id,
        'school_name', v_school_name,
        'email', LOWER(TRIM(p_email)),
        'expires_in_hours', 72
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_revoke_school_invite(
    p_school_id UUID,
    p_invitation_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
BEGIN
    UPDATE public.school_admin_invitations
    SET status = 'revoked'
    WHERE id = p_invitation_id AND school_id = p_school_id AND status = 'pending';

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Pending invitation not found');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'invitation_id', p_invitation_id);
END;
$function$;

-- 4. Extend Trial / Contract Period SP
CREATE OR REPLACE FUNCTION public.fn_platform_extend_school_trial(
    p_school_id UUID,
    p_extra_days INTEGER,
    p_reason TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_sub RECORD;
    v_days INT := GREATEST(1, LEAST(COALESCE(p_extra_days, 14), 365));
    v_new_end TIMESTAMPTZ;
BEGIN
    SELECT * INTO v_sub FROM public.school_subscriptions WHERE school_id = p_school_id LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Subscription not found for school');
    END IF;

    v_new_end := GREATEST(COALESCE(v_sub.trial_ends_at, v_sub.current_period_end, NOW()), NOW()) + make_interval(days => v_days);

    UPDATE public.school_subscriptions
    SET trial_ends_at = CASE WHEN LOWER(status) = 'trial' THEN v_new_end ELSE trial_ends_at END,
        current_period_end = v_new_end,
        updated_at = NOW()
    WHERE id = v_sub.id;

    UPDATE public.schools
    SET subscription_end_date = v_new_end,
        updated_at = NOW()
    WHERE id = p_school_id;

    INSERT INTO public.subscription_events (school_id, subscription_id, event_type, previous_plan, new_plan, previous_status, new_status, actor_id, reason, metadata)
    VALUES (p_school_id, v_sub.id, 'trial_extended', v_sub.plan_code, v_sub.plan_code, v_sub.status, v_sub.status, p_actor_id, COALESCE(NULLIF(TRIM(p_reason), ''), format('Extended period by %s days', v_days)), jsonb_build_object('extra_days', v_days, 'new_end', v_new_end));

    RETURN jsonb_build_object('success', TRUE, 'school_id', p_school_id, 'new_period_end', v_new_end, 'extra_days', v_days);
END;
$function$;

-- 5. School Configuration & Environment Update SP
CREATE OR REPLACE FUNCTION public.fn_platform_update_school_configuration(
    p_school_id UUID,
    p_system_name TEXT DEFAULT NULL,
    p_timezone TEXT DEFAULT NULL,
    p_date_format TEXT DEFAULT NULL,
    p_enable_two_factor BOOLEAN DEFAULT NULL,
    p_send_renewal_reminders BOOLEAN DEFAULT NULL,
    p_custom_domain TEXT DEFAULT NULL,
    p_auto_logout_minutes INTEGER DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_school_name TEXT;
BEGIN
    SELECT name INTO v_school_name FROM public.schools WHERE id = p_school_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'School not found');
    END IF;

    UPDATE public.schools
    SET send_renewal_reminders = COALESCE(p_send_renewal_reminders, send_renewal_reminders),
        custom_domain = COALESCE(NULLIF(TRIM(p_custom_domain), ''), custom_domain),
        updated_at = NOW()
    WHERE id = p_school_id;

    IF EXISTS (SELECT 1 FROM public.system_configurations WHERE school_id = p_school_id) THEN
        UPDATE public.system_configurations
        SET system_name = COALESCE(NULLIF(TRIM(p_system_name), ''), system_name),
            default_timezone = COALESCE(NULLIF(TRIM(p_timezone), ''), default_timezone),
            date_format = COALESCE(NULLIF(TRIM(p_date_format), ''), date_format),
            enable_two_factor = COALESCE(p_enable_two_factor, enable_two_factor),
            auto_logout_minutes = COALESCE(p_auto_logout_minutes, auto_logout_minutes),
            updated_at = NOW()
        WHERE school_id = p_school_id;
    ELSE
        INSERT INTO public.system_configurations (
            school_id, system_name, system_title, default_timezone, date_format, enable_two_factor, auto_logout_minutes
        )
        VALUES (
            p_school_id,
            COALESCE(NULLIF(TRIM(p_system_name), ''), v_school_name || ' ERP'),
            v_school_name || ' Digital Campus',
            COALESCE(NULLIF(TRIM(p_timezone), ''), '(UTC+05:30) Asia/Kolkata'),
            COALESCE(NULLIF(TRIM(p_date_format), ''), 'May 24, 2025 (MMM DD, YYYY)'),
            COALESCE(p_enable_two_factor, TRUE),
            COALESCE(p_auto_logout_minutes, 30)
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'school_id', p_school_id);
END;
$function$;

-- 6. Revert Feature Override back to Plan Default SP
CREATE OR REPLACE FUNCTION public.fn_platform_revert_feature_override(
    p_school_id UUID,
    p_feature_key TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
BEGIN
    DELETE FROM public.school_feature_overrides
    WHERE school_id = p_school_id AND feature_key = p_feature_key;

    RETURN jsonb_build_object('success', TRUE, 'school_id', p_school_id, 'feature_key', p_feature_key, 'reverted', TRUE);
END;
$function$;

-- 7. Upgraded Tenant 360 School Detail SP (Timeline, Payments, Audit Stream, Onboarding Checklist & Health Score)
CREATE OR REPLACE FUNCTION public.fn_platform_get_school_detail(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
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
    v_payments JSONB;
    v_sub_events JSONB;
    v_audit_logs JSONB;
    v_dpdp_summary JSONB;
    v_onboarding JSONB;
    v_students_cnt INT := 0;
    v_teachers_cnt INT := 0;
    v_parents_cnt INT := 0;
    v_staff_cnt INT := 0;
    v_has_admin_active BOOLEAN := FALSE;
    v_has_domain BOOLEAN := FALSE;
    v_has_agreements BOOLEAN := FALSE;
    v_has_active_plan BOOLEAN := FALSE;
    v_has_users BOOLEAN := FALSE;
    v_health_score INT := 0;
    v_school_rec RECORD;
BEGIN
    SELECT * INTO v_school_rec FROM public.schools WHERE id = p_school_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;
    v_school := row_to_json(v_school_rec)::jsonb;

    SELECT jsonb_build_object(
        'subscription', row_to_json(ss),
        'plan', row_to_json(sp)
    ) INTO v_sub
    FROM public.school_subscriptions ss
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
    WHERE ss.school_id = p_school_id;

    SELECT
        COUNT(*) FILTER (WHERE LOWER(p.role) = 'student'),
        COUNT(*) FILTER (WHERE LOWER(p.role) = 'teacher'),
        COUNT(*) FILTER (WHERE LOWER(p.role) = 'parent'),
        COUNT(*) FILTER (WHERE LOWER(p.role) NOT IN ('student', 'parent', 'teacher'))
    INTO v_students_cnt, v_teachers_cnt, v_parents_cnt, v_staff_cnt
    FROM public.profiles p
    WHERE p.school_id = p_school_id
      AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id);

    SELECT jsonb_build_object(
        'students', v_students_cnt,
        'teachers', v_teachers_cnt,
        'parents', v_parents_cnt,
        'staff', v_staff_cnt,
        'storage', COALESCE((SELECT row_to_json(su)::jsonb FROM public.school_storage_usage su WHERE su.school_id = p_school_id), jsonb_build_object('file_storage_mb', 0, 'db_size_mb', 0, 'quota_mb', 5120)),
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
        'is_overridden', (sfo.id IS NOT NULL),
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
        FROM (SELECT id, ticket_code, subject, category, priority, status, escalation_level, created_at, updated_at FROM public.it_support_tickets WHERE school_id = p_school_id ORDER BY created_at DESC LIMIT 50) t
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
            'agreement_id', sa.id,
            'agreement_code', sa.code,
            'title', sa.title,
            'agreement_type', sa.agreement_type,
            'is_mandatory', sa.is_mandatory,
            'version_id', av.id,
            'current_version', av.version_number,
            'accepted', (aa.id IS NOT NULL),
            'accepted_at', aa.accepted_at,
            'accepted_by_name', aa.accepted_by_name,
            'accepted_by_email', aa.accepted_by_email,
            'accepted_by_role', aa.accepted_by_role,
            'ip_address', aa.ip_address
        ) ORDER BY sa.is_mandatory DESC, sa.title)
        FROM public.school_agreements sa
        LEFT JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
        LEFT JOIN public.agreement_acceptances aa ON aa.school_id = p_school_id AND aa.agreement_id = sa.id AND aa.version_id = av.id
        WHERE sa.status = 'active'
    ), '[]'::jsonb) INTO v_agreements;

    SELECT jsonb_build_object(
        'storage', COALESCE((SELECT row_to_json(su)::jsonb FROM public.school_storage_usage su WHERE su.school_id = p_school_id), '{}'::jsonb),
        'backups', COALESCE((SELECT jsonb_agg(row_to_json(b)) FROM (SELECT * FROM public.backup_records WHERE school_id = p_school_id OR scope = 'full_platform' ORDER BY created_at DESC LIMIT 15) b), '[]'::jsonb),
        'deletion_requests', COALESCE((SELECT jsonb_agg(row_to_json(dr)) FROM (SELECT * FROM public.data_deletion_requests WHERE school_id = p_school_id ORDER BY created_at DESC LIMIT 15) dr), '[]'::jsonb),
        'access_requests', COALESCE((SELECT jsonb_agg(row_to_json(ar)) FROM (SELECT * FROM public.data_access_requests WHERE school_id = p_school_id ORDER BY created_at DESC LIMIT 15) ar), '[]'::jsonb)
    ) INTO v_data_mgmt;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(inv) ORDER BY inv.created_at DESC)
        FROM (SELECT id, email, full_name, phone, role_name, status, expires_at, accepted_at, created_at FROM public.school_admin_invitations WHERE school_id = p_school_id LIMIT 20) inv
    ), '[]'::jsonb) INTO v_invitations;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(si) ORDER BY si.created_at DESC)
        FROM (SELECT * FROM public.subscription_invoices WHERE school_id = p_school_id LIMIT 30) si
    ), '[]'::jsonb) INTO v_invoices;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(spay) ORDER BY spay.created_at DESC)
        FROM (SELECT * FROM public.subscription_payments WHERE school_id = p_school_id LIMIT 30) spay
    ), '[]'::jsonb) INTO v_payments;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(se) ORDER BY se.created_at DESC)
        FROM (SELECT * FROM public.subscription_events WHERE school_id = p_school_id ORDER BY created_at DESC LIMIT 25) se
    ), '[]'::jsonb) INTO v_sub_events;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(al) ORDER BY al.created_at DESC)
        FROM (
            SELECT id, user_email AS actor_email, event_type, module, action, resource, status, created_at
            FROM public.audit_logs
            WHERE school_id = p_school_id
            ORDER BY created_at DESC
            LIMIT 30
        ) al
    ), '[]'::jsonb) INTO v_audit_logs;

    SELECT jsonb_build_object(
        'open_dsar', (SELECT COUNT(*) FROM public.data_access_requests WHERE school_id = p_school_id AND status NOT IN ('completed', 'rejected')),
        'overdue_dsar', (SELECT COUNT(*) FROM public.data_access_requests WHERE school_id = p_school_id AND status NOT IN ('completed', 'rejected') AND due_at < NOW()),
        'mandatory_signed', (
            SELECT COUNT(DISTINCT sa.id) FROM public.school_agreements sa
            JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
            JOIN public.agreement_acceptances aa ON aa.school_id = p_school_id AND aa.agreement_id = sa.id AND aa.version_id = av.id
            WHERE sa.is_mandatory = TRUE AND sa.status = 'active'
        ),
        'mandatory_total', (SELECT COUNT(*) FROM public.school_agreements WHERE is_mandatory = TRUE AND status = 'active')
    ) INTO v_dpdp_summary;

    v_has_domain := NULLIF(TRIM(COALESCE(v_school_rec.custom_domain, '')), '') IS NOT NULL;
    v_has_admin_active := EXISTS (
        SELECT 1 FROM public.profiles p WHERE p.school_id = p_school_id AND LOWER(p.role) IN ('admin', 'super_admin', 'owner')
    ) OR EXISTS (
        SELECT 1 FROM public.school_admin_invitations inv WHERE inv.school_id = p_school_id AND inv.status = 'accepted'
    );
    v_has_agreements := NOT EXISTS (
        SELECT 1 FROM public.school_agreements sa
        JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
        WHERE sa.is_mandatory = TRUE AND sa.status = 'active'
          AND NOT EXISTS (SELECT 1 FROM public.agreement_acceptances aa WHERE aa.school_id = p_school_id AND aa.agreement_id = sa.id AND aa.version_id = av.id)
    );
    v_has_active_plan := LOWER(COALESCE(v_school_rec.subscription_status, '')) IN ('active', 'trial');
    v_has_users := (v_students_cnt + v_teachers_cnt + v_staff_cnt) > 0;

    v_health_score :=
        (CASE WHEN v_has_active_plan THEN 30 ELSE 0 END)
        + (CASE WHEN v_has_admin_active THEN 20 ELSE 5 END)
        + (CASE WHEN v_has_agreements THEN 25 ELSE 10 END)
        + (CASE WHEN v_has_users THEN 15 ELSE 0 END)
        + (CASE WHEN v_has_domain THEN 10 ELSE 5 END);

    v_onboarding := jsonb_build_object(
        'health_score', LEAST(100, v_health_score),
        'domain_configured', v_has_domain,
        'admin_activated', v_has_admin_active,
        'mandatory_agreements_signed', v_has_agreements,
        'plan_active', v_has_active_plan,
        'users_seeded', v_has_users
    );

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
        'invoices', v_invoices,
        'payments', v_payments,
        'subscription_events', v_sub_events,
        'audit_logs', v_audit_logs,
        'dpdp_summary', v_dpdp_summary,
        'onboarding_summary', v_onboarding
    );
END;
$function$;
