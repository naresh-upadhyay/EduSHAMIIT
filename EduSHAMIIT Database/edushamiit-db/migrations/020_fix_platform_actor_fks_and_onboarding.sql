-- 020_fix_platform_actor_fks_and_onboarding.sql
-- ============================================================================
-- Fix ForeignKeyViolation when federated Partner Platform Users (`platform_users.id`)
-- onboard institutes, update institute profiles/configurations/status, or manage
-- custom domains, and harden domain clearing & cross-institute user safety.
-- ============================================================================

-- 1. Allow actor/audit UUIDs from EITHER `public.platform_users(id)` OR `public.profiles(id)`
-- on platform & tenant-configuration control tables (keeping institute_id FKs intact).
ALTER TABLE IF EXISTS public.institutes
    DROP CONSTRAINT IF EXISTS institutes_created_by_fkey,
    DROP CONSTRAINT IF EXISTS institutes_updated_by_fkey;

ALTER TABLE IF EXISTS public.system_configurations
    DROP CONSTRAINT IF EXISTS system_configurations_created_by_fkey,
    DROP CONSTRAINT IF EXISTS system_configurations_updated_by_fkey;

ALTER TABLE IF EXISTS public.subscription_plans
    DROP CONSTRAINT IF EXISTS subscription_plans_created_by_fkey,
    DROP CONSTRAINT IF EXISTS subscription_plans_updated_by_fkey;

ALTER TABLE IF EXISTS public.modules
    DROP CONSTRAINT IF EXISTS modules_created_by_fkey,
    DROP CONSTRAINT IF EXISTS modules_updated_by_fkey;

ALTER TABLE IF EXISTS public.module_categories
    DROP CONSTRAINT IF EXISTS module_categories_created_by_fkey,
    DROP CONSTRAINT IF EXISTS module_categories_updated_by_fkey;

ALTER TABLE IF EXISTS public.audit_logs
    DROP CONSTRAINT IF EXISTS audit_logs_created_by_fkey,
    DROP CONSTRAINT IF EXISTS audit_logs_updated_by_fkey,
    DROP CONSTRAINT IF EXISTS audit_logs_user_id_fkey;

ALTER TABLE IF EXISTS public.institute_payment_configs
    DROP CONSTRAINT IF EXISTS institute_payment_configs_created_by_fkey,
    DROP CONSTRAINT IF EXISTS institute_payment_configs_updated_by_fkey;

ALTER TABLE IF EXISTS public.institute_integration_connectors
    DROP CONSTRAINT IF EXISTS institute_integration_connectors_updated_by_fkey;

ALTER TABLE IF EXISTS public.institute_mail_subscriptions
    DROP CONSTRAINT IF EXISTS institute_mail_subscriptions_created_by_fkey,
    DROP CONSTRAINT IF EXISTS institute_mail_subscriptions_updated_by_fkey;

ALTER TABLE IF EXISTS public.institute_webhook_endpoints
    DROP CONSTRAINT IF EXISTS institute_webhook_endpoints_created_by_fkey;

ALTER TABLE IF EXISTS public.institute_backup_archives
    DROP CONSTRAINT IF EXISTS institute_backup_archives_created_by_fkey,
    DROP CONSTRAINT IF EXISTS institute_backup_archives_restored_by_fkey,
    DROP CONSTRAINT IF EXISTS institute_backup_archives_verified_by_fkey;

ALTER TABLE IF EXISTS public.institute_backup_schedules
    DROP CONSTRAINT IF EXISTS institute_backup_schedules_updated_by_fkey;


-- 2. Harden fn_platform_register_institute_and_invite with resilient plan fallback
CREATE OR REPLACE FUNCTION public.fn_platform_register_institute_and_invite(
    p_name text,
    p_institute_code text,
    p_address text,
    p_phone text,
    p_institute_email text,
    p_board text,
    p_admin_name text,
    p_admin_email text,
    p_admin_phone text,
    p_plan_code text,
    p_billing_cycle text,
    p_custom_domain text,
    p_branding jsonb,
    p_academic_config jsonb,
    p_feature_overrides jsonb,
    p_invitation_token_hash text,
    p_actor_id uuid
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
DECLARE
    v_institute_id UUID := gen_random_uuid();
    v_plan RECORD;
    v_sub_id UUID;
    v_status TEXT;
    v_period_end TIMESTAMPTZ;
    v_trial_end TIMESTAMPTZ := NULL;
    v_inv_id UUID;
    v_clean_code TEXT;
    v_clean_domain TEXT;
    v_clean_owner_email TEXT;
    v_conflict_id UUID;
    v_conflict_active BOOLEAN;
    v_conflict_deleted TIMESTAMPTZ;
    v_conflict_status TEXT;
    v_domain_res JSONB;
    v_ov JSONB;
BEGIN
    IF NULLIF(TRIM(p_name), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Institute name is required');
    END IF;
    IF EXISTS (SELECT 1 FROM public.institutes WHERE LOWER(TRIM(name)) = LOWER(TRIM(p_name)) AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'An institute with this name already exists');
    END IF;

    v_clean_owner_email := LOWER(TRIM(COALESCE(p_admin_email, '')));
    IF v_clean_owner_email = '' OR v_clean_owner_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'A valid primary admin email is required');
    END IF;

    v_clean_code := COALESCE(NULLIF(UPPER(TRIM(p_institute_code)), ''), 'SCH-' || UPPER(SUBSTRING(REPLACE(v_institute_id::text, '-', '') FROM 1 FOR 6)));
    IF EXISTS (SELECT 1 FROM public.institutes WHERE UPPER(TRIM(institute_code)) = v_clean_code AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'Institute code already exists');
    END IF;

    v_clean_domain := NULLIF(LOWER(REGEXP_REPLACE(REGEXP_REPLACE(SPLIT_PART(SPLIT_PART(REGEXP_REPLACE(TRIM(COALESCE(p_custom_domain, '')), '^https?://', '', 'i'), '/', 1), '?', 1), ':\d+$', ''), '\.+$', '')), '');
    IF v_clean_domain IS NOT NULL THEN
        IF v_clean_domain !~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$' THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Enter a valid custom domain (e.g. portal.institute.edu)');
        END IF;
        SELECT d.id, d.is_active, s.deleted_at, LOWER(COALESCE(s.subscription_status, 'active'))
        INTO v_conflict_id, v_conflict_active, v_conflict_deleted, v_conflict_status
        FROM public.institute_domains d
        LEFT JOIN public.institutes s ON s.id = d.institute_id
        WHERE LOWER(TRIM(d.domain)) = v_clean_domain
        LIMIT 1;
        IF v_conflict_id IS NOT NULL
           AND COALESCE(v_conflict_active, FALSE) IS TRUE
           AND v_conflict_deleted IS NULL
           AND COALESCE(v_conflict_status, 'active') NOT IN ('terminated', 'cancelled', 'archived') THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', format('Domain "%s" is already bound to another active institution', v_clean_domain));
        END IF;
    END IF;

    SELECT * INTO v_plan FROM public.subscription_plans WHERE LOWER(code) = LOWER(COALESCE(p_plan_code, 'premium')) LIMIT 1;
    IF NOT FOUND THEN
        SELECT * INTO v_plan FROM public.subscription_plans WHERE COALESCE(plan_type, 'erp') = 'erp' ORDER BY sort_order NULLS LAST LIMIT 1;
    END IF;
    IF NOT FOUND THEN
        SELECT * INTO v_plan FROM public.subscription_plans ORDER BY sort_order NULLS LAST LIMIT 1;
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

    INSERT INTO public.institutes (
        id, name, institute_code, institute_email, address, phone, board, custom_domain,
        branding, academic_config, subscription_status, subscription_tier,
        subscription_start_date, subscription_end_date, max_students,
        owner_name, owner_email, activated_at, created_by
    )
    VALUES (
        v_institute_id, TRIM(p_name), v_clean_code, NULLIF(TRIM(p_institute_email), ''), p_address, p_phone,
        COALESCE(NULLIF(TRIM(p_board), ''), 'CBSE'), v_clean_domain,
        COALESCE(p_branding, '{}'::jsonb), COALESCE(p_academic_config, '{}'::jsonb),
        v_status, COALESCE(v_plan.code, 'premium'), NOW(), v_period_end,
        COALESCE(v_plan.max_students, 500), TRIM(p_admin_name), v_clean_owner_email,
        NOW(), p_actor_id
    );

    INSERT INTO public.institute_subscriptions (
        institute_id, plan_id, plan_code, billing_cycle, status,
        trial_starts_at, trial_ends_at, current_period_start, current_period_end,
        grace_period_days, unit_price, created_by
    )
    VALUES (
        v_institute_id, v_plan.id, COALESCE(v_plan.code, 'premium'),
        COALESCE(LOWER(p_billing_cycle), 'trial'), v_status,
        CASE WHEN v_status = 'trial' THEN NOW() ELSE NULL END, v_trial_end,
        NOW(), v_period_end, COALESCE(v_plan.grace_period_days, 7),
        CASE WHEN LOWER(p_billing_cycle) = 'monthly' THEN COALESCE(v_plan.price_per_month, 0) ELSE COALESCE(v_plan.price_per_year, 0) END,
        p_actor_id
    )
    RETURNING id INTO v_sub_id;

    INSERT INTO public.institute_storage_usage (institute_id, quota_mb)
    VALUES (v_institute_id, COALESCE(v_plan.max_storage_mb, 5120))
    ON CONFLICT (institute_id) DO NOTHING;

    IF v_clean_domain IS NOT NULL THEN
        v_domain_res := public.fn_platform_domain_upsert(
            v_institute_id,
            v_clean_domain,
            'admin',
            TRUE,
            TRUE,
            TRUE,
            p_actor_id,
            NULL
        );
        IF COALESCE((v_domain_res->>'success')::BOOLEAN, FALSE) IS FALSE THEN
            RAISE EXCEPTION USING MESSAGE = COALESCE(v_domain_res->>'error', 'Invalid or conflicting custom domain'), ERRCODE = 'P0001';
        END IF;
    END IF;

    IF p_feature_overrides IS NOT NULL AND jsonb_typeof(p_feature_overrides) = 'array' THEN
        FOR v_ov IN SELECT * FROM jsonb_array_elements(p_feature_overrides) LOOP
            INSERT INTO public.institute_feature_overrides (institute_id, feature_key, is_enabled, limit_override, reason, updated_by)
            VALUES (
                v_institute_id,
                v_ov->>'feature_key',
                (v_ov->>'is_enabled')::boolean,
                NULLIF(v_ov->>'limit_override', '')::int,
                COALESCE(v_ov->>'reason', 'Initial onboarding configuration'),
                p_actor_id
            )
            ON CONFLICT (institute_id, feature_key) DO UPDATE SET
                is_enabled = EXCLUDED.is_enabled,
                limit_override = EXCLUDED.limit_override;
        END LOOP;
    END IF;

    INSERT INTO public.institute_admin_invitations (
        institute_id, email, full_name, phone, role_name, invitation_token_hash, expires_at, invited_by
    )
    VALUES (
        v_institute_id, v_clean_owner_email, TRIM(p_admin_name), p_admin_phone, 'admin',
        p_invitation_token_hash, NOW() + INTERVAL '72 hours', p_actor_id
    )
    RETURNING id INTO v_inv_id;

    INSERT INTO public.subscription_events (institute_id, subscription_id, event_type, new_plan, new_status, actor_id, reason)
    VALUES (v_institute_id, v_sub_id, 'created', COALESCE(v_plan.code, 'premium'), v_status, p_actor_id, 'Institute registered & activation invite issued');

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', v_institute_id,
        'institute_code', v_clean_code,
        'subscription_id', v_sub_id,
        'invitation_id', v_inv_id,
        'status', v_status
    );
EXCEPTION
    WHEN SQLSTATE 'P0001' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', SQLERRM);
END;
$$;


-- 3. Harden fn_platform_update_institute_profile to handle clearing domain (`''`) vs updating cleanly
CREATE OR REPLACE FUNCTION public.fn_platform_update_institute_profile(
    p_institute_id uuid,
    p_name text DEFAULT NULL::text,
    p_institute_email text DEFAULT NULL::text,
    p_phone text DEFAULT NULL::text,
    p_address text DEFAULT NULL::text,
    p_board text DEFAULT NULL::text,
    p_custom_domain text DEFAULT NULL::text,
    p_owner_name text DEFAULT NULL::text,
    p_owner_email text DEFAULT NULL::text,
    p_branding jsonb DEFAULT NULL::jsonb,
    p_academic_config jsonb DEFAULT NULL::jsonb,
    p_module_toggles jsonb DEFAULT NULL::jsonb,
    p_actor_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
DECLARE
    v_clean_domain TEXT;
    v_domain_res JSONB;
    v_clear_domain BOOLEAN := (p_custom_domain IS NOT NULL AND NULLIF(TRIM(p_custom_domain), '') IS NULL);
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.institutes WHERE id = p_institute_id AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Institute not found');
    END IF;

    IF NULLIF(TRIM(COALESCE(p_name, '')), '') IS NOT NULL THEN
        IF EXISTS (
            SELECT 1 FROM public.institutes
            WHERE LOWER(TRIM(name)) = LOWER(TRIM(p_name))
              AND id <> p_institute_id
              AND deleted_at IS NULL
        ) THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'Another institute with this name already exists');
        END IF;
    END IF;

    IF p_custom_domain IS NOT NULL AND NULLIF(TRIM(p_custom_domain), '') IS NOT NULL THEN
        v_clean_domain := LOWER(REGEXP_REPLACE(REGEXP_REPLACE(SPLIT_PART(SPLIT_PART(REGEXP_REPLACE(TRIM(p_custom_domain), '^https?://', '', 'i'), '/', 1), '?', 1), ':\d+$', ''), '\.+$', ''));
        v_domain_res := public.fn_platform_domain_upsert(p_institute_id, v_clean_domain, 'admin', TRUE, TRUE, TRUE, p_actor_id, NULL);
        IF COALESCE((v_domain_res->>'success')::BOOLEAN, FALSE) IS FALSE THEN
            RETURN v_domain_res;
        END IF;
    ELSIF v_clear_domain THEN
        UPDATE public.institute_domains
        SET is_active = FALSE, is_primary = FALSE, updated_by = p_actor_id, updated_at = NOW()
        WHERE institute_id = p_institute_id;
    END IF;

    UPDATE public.institutes
    SET name = COALESCE(NULLIF(TRIM(p_name), ''), name),
        institute_email = COALESCE(NULLIF(TRIM(p_institute_email), ''), institute_email),
        phone = COALESCE(p_phone, phone),
        address = COALESCE(p_address, address),
        board = COALESCE(NULLIF(TRIM(p_board), ''), board),
        custom_domain = CASE
            WHEN v_clear_domain THEN NULL
            ELSE COALESCE(NULLIF(TRIM(v_clean_domain), ''), custom_domain)
        END,
        owner_name = COALESCE(NULLIF(TRIM(p_owner_name), ''), owner_name),
        owner_email = COALESCE(NULLIF(LOWER(TRIM(p_owner_email)), ''), owner_email),
        branding = COALESCE(p_branding, branding),
        academic_config = COALESCE(p_academic_config, academic_config),
        module_toggles = COALESCE(p_module_toggles, module_toggles),
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_institute_id;

    RETURN jsonb_build_object('success', TRUE, 'institute_id', p_institute_id, 'custom_domain', CASE WHEN v_clear_domain THEN NULL ELSE v_clean_domain END);
END;
$$;


-- 4. Harden fn_platform_update_institute_configuration for clearing or updating domain cleanly
CREATE OR REPLACE FUNCTION public.fn_platform_update_institute_configuration(
    p_institute_id uuid,
    p_system_name text DEFAULT NULL::text,
    p_timezone text DEFAULT NULL::text,
    p_date_format text DEFAULT NULL::text,
    p_enable_two_factor boolean DEFAULT NULL::boolean,
    p_send_renewal_reminders boolean DEFAULT NULL::boolean,
    p_custom_domain text DEFAULT NULL::text,
    p_auto_logout_minutes integer DEFAULT NULL::integer
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
DECLARE
    v_institute_name TEXT;
    v_clean_domain TEXT;
    v_domain_res JSONB;
    v_clear_domain BOOLEAN := (p_custom_domain IS NOT NULL AND NULLIF(TRIM(p_custom_domain), '') IS NULL);
BEGIN
    SELECT name INTO v_institute_name FROM public.institutes WHERE id = p_institute_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Institute not found');
    END IF;

    IF p_custom_domain IS NOT NULL AND NULLIF(TRIM(p_custom_domain), '') IS NOT NULL THEN
        v_clean_domain := LOWER(REGEXP_REPLACE(REGEXP_REPLACE(SPLIT_PART(SPLIT_PART(REGEXP_REPLACE(TRIM(p_custom_domain), '^https?://', '', 'i'), '/', 1), '?', 1), ':\d+$', ''), '\.+$', ''));
        v_domain_res := public.fn_platform_domain_upsert(p_institute_id, v_clean_domain, 'admin', TRUE, TRUE, TRUE, NULL, NULL);
        IF COALESCE((v_domain_res->>'success')::BOOLEAN, FALSE) IS FALSE THEN
            RETURN v_domain_res;
        END IF;
    ELSIF v_clear_domain THEN
        UPDATE public.institute_domains
        SET is_active = FALSE, is_primary = FALSE, updated_at = NOW()
        WHERE institute_id = p_institute_id;
    END IF;

    UPDATE public.institutes
    SET send_renewal_reminders = COALESCE(p_send_renewal_reminders, send_renewal_reminders),
        custom_domain = CASE
            WHEN v_clear_domain THEN NULL
            ELSE COALESCE(NULLIF(TRIM(v_clean_domain), ''), custom_domain)
        END,
        updated_at = NOW()
    WHERE id = p_institute_id;

    IF EXISTS (SELECT 1 FROM public.system_configurations WHERE institute_id = p_institute_id) THEN
        UPDATE public.system_configurations
        SET system_name = COALESCE(NULLIF(TRIM(p_system_name), ''), system_name),
            default_timezone = COALESCE(NULLIF(TRIM(p_timezone), ''), default_timezone),
            date_format = COALESCE(NULLIF(TRIM(p_date_format), ''), date_format),
            enable_two_factor = COALESCE(p_enable_two_factor, enable_two_factor),
            auto_logout_minutes = COALESCE(p_auto_logout_minutes, auto_logout_minutes),
            updated_at = NOW()
        WHERE institute_id = p_institute_id;
    ELSE
        INSERT INTO public.system_configurations (
            institute_id, system_name, system_title, default_timezone, date_format, enable_two_factor, auto_logout_minutes
        )
        VALUES (
            p_institute_id,
            COALESCE(NULLIF(TRIM(p_system_name), ''), v_institute_name || ' ERP'),
            v_institute_name || ' Digital Campus',
            COALESCE(NULLIF(TRIM(p_timezone), ''), '(UTC+05:30) Asia/Kolkata'),
            COALESCE(NULLIF(TRIM(p_date_format), ''), 'May 24, 2025 (MMM DD, YYYY)'),
            COALESCE(p_enable_two_factor, TRUE),
            COALESCE(p_auto_logout_minutes, 30)
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'institute_id', p_institute_id);
END;
$$;


-- 5. Harden fn_platform_accept_institute_invitation against cross-institute overwrite
CREATE OR REPLACE FUNCTION public.fn_platform_accept_institute_invitation(
    p_token_hash text,
    p_auth_user_id uuid,
    p_full_name text DEFAULT NULL::text,
    p_phone text DEFAULT NULL::text
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
DECLARE
    v_inv RECORD;
    v_user_code TEXT := 'ADM-' || UPPER(SUBSTRING(REPLACE(p_auth_user_id::text, '-', '') FROM 1 FOR 6));
    v_existing_inst UUID;
    v_existing_deleted TIMESTAMPTZ;
BEGIN
    SELECT * INTO v_inv FROM public.institute_admin_invitations WHERE invitation_token_hash = p_token_hash LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid activation token');
    END IF;
    IF v_inv.status <> 'pending' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invitation has already been ' || v_inv.status);
    END IF;
    IF v_inv.expires_at < NOW() THEN
        UPDATE public.institute_admin_invitations SET status = 'expired' WHERE id = v_inv.id;
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invitation link has expired');
    END IF;

    SELECT p.institute_id, i.deleted_at
    INTO v_existing_inst, v_existing_deleted
    FROM public.profiles p
    LEFT JOIN public.institutes i ON i.id = p.institute_id
    WHERE p.id = p_auth_user_id
    LIMIT 1;

    IF v_existing_inst IS NOT NULL AND v_existing_inst <> v_inv.institute_id AND v_existing_deleted IS NULL THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'status_code', 409,
            'error', 'This email already belongs to an active institution profile. Use a distinct administrator email.'
        );
    END IF;

    INSERT INTO public.profiles (id, institute_id, user_id, full_name, role, email, phone, status, is_verified, email_verified)
    VALUES (
        p_auth_user_id, v_inv.institute_id, v_user_code,
        COALESCE(NULLIF(TRIM(p_full_name), ''), v_inv.full_name),
        CASE
            WHEN LOWER(COALESCE(NULLIF(TRIM(v_inv.role_name), ''), 'admin')) IN ('institute_admin', 'school_admin') THEN 'admin'
            ELSE LOWER(COALESCE(NULLIF(TRIM(v_inv.role_name), ''), 'admin'))
        END,
        LOWER(TRIM(v_inv.email)), COALESCE(p_phone, v_inv.phone),
        'Active', TRUE, TRUE
    )
    ON CONFLICT (id) DO UPDATE SET
        institute_id = EXCLUDED.institute_id,
        full_name = EXCLUDED.full_name,
        email = EXCLUDED.email,
        role = CASE
            WHEN public.profiles.institute_id = EXCLUDED.institute_id AND LOWER(COALESCE(public.profiles.role, '')) NOT IN ('', 'institute_admin', 'school_admin')
                THEN public.profiles.role
            ELSE EXCLUDED.role
        END,
        status = 'Active',
        is_verified = TRUE,
        email_verified = TRUE;

    UPDATE public.institute_admin_invitations
    SET status = 'accepted', accepted_at = NOW(), activated_user_id = p_auth_user_id
    WHERE id = v_inv.id;

    RETURN jsonb_build_object('success', TRUE, 'institute_id', v_inv.institute_id, 'email', v_inv.email);
END;
$$;

-- Normalize any legacy 'institute_admin'/'school_admin' rows to canonical 'admin' role
UPDATE public.profiles
SET role = 'admin', updated_at = NOW()
WHERE LOWER(COALESCE(role, '')) IN ('institute_admin', 'school_admin');

GRANT EXECUTE ON FUNCTION public.fn_platform_register_institute_and_invite(
    text, text, text, text, text, text, text, text, text, text, text, text, jsonb, jsonb, jsonb, text, uuid
) TO postgres, service_role, authenticated, anon;
GRANT EXECUTE ON FUNCTION public.fn_platform_update_institute_profile(
    uuid, text, text, text, text, text, text, text, text, jsonb, jsonb, jsonb, uuid
) TO postgres, service_role, authenticated, anon;
GRANT EXECUTE ON FUNCTION public.fn_platform_update_institute_configuration(
    uuid, text, text, text, boolean, boolean, text, integer
) TO postgres, service_role, authenticated, anon;
GRANT EXECUTE ON FUNCTION public.fn_platform_accept_institute_invitation(
    text, uuid, text, text
) TO postgres, service_role, authenticated, anon;
