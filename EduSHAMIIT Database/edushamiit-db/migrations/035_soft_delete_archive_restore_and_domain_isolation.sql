-- 035_soft_delete_archive_restore_and_domain_isolation.sql
-- Purpose:
--   1. Non-destructive soft-delete/archive + full restore/recovery for EduSHAMIIT Institutes and Federated Partners.
--   2. Strict 1:1 custom domain exclusivity across all non-deleted organizations (institutes & federated partners).
--   3. Block domain tenant resolution whenever an institute's parent Partner is deleted or suspended.

BEGIN;

-- 1. Columns for non-destructive archive & recovery
ALTER TABLE public.institutes
    ADD COLUMN IF NOT EXISTS archived_custom_domain TEXT,
    ADD COLUMN IF NOT EXISTS archived_status TEXT,
    ADD COLUMN IF NOT EXISTS deleted_by UUID;

ALTER TABLE public.federated_partners
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS deleted_by UUID,
    ADD COLUMN IF NOT EXISTS archived_primary_domain TEXT;

-- 2. Allow 'archived' in institute_subscriptions status constraint
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'institute_subscriptions_status_check') THEN
        ALTER TABLE public.institute_subscriptions DROP CONSTRAINT institute_subscriptions_status_check;
    END IF;
    ALTER TABLE public.institute_subscriptions
        ADD CONSTRAINT institute_subscriptions_status_check
        CHECK (status = ANY (ARRAY['trial'::text, 'active'::text, 'grace_period'::text, 'expired'::text, 'suspended'::text, 'cancelled'::text, 'archived'::text]));
END $$;

-- 3. Strict 1:1 domain availability helper across EduSHAMIIT institutes & federated partners
CREATE OR REPLACE FUNCTION public.fn_assert_edu_domain_available(
    p_domain TEXT,
    p_exclude_institute_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_domain TEXT;
    v_conflict_id UUID;
    v_conflict_name TEXT;
    v_conflict_kind TEXT;
BEGIN
    v_domain := LOWER(TRIM(COALESCE(p_domain, '')));
    v_domain := REGEXP_REPLACE(v_domain, '^https?://', '', 'i');
    v_domain := SPLIT_PART(v_domain, '/', 1);
    v_domain := SPLIT_PART(v_domain, '?', 1);
    v_domain := REGEXP_REPLACE(v_domain, ':\d+$', '');
    v_domain := REGEXP_REPLACE(v_domain, '\.+$', '');

    IF v_domain = '' THEN
        RETURN jsonb_build_object('available', FALSE, 'error', 'Domain cannot be empty');
    END IF;

    IF v_domain !~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$' THEN
        RETURN jsonb_build_object('available', FALSE, 'error', 'Enter a valid fully-qualified domain name (e.g. portal.institute.edu or institute.shamiit.com)');
    END IF;

    -- Purge orphaned/archived institute_domains rows belonging to deleted/archived institutes
    DELETE FROM public.institute_domains d
    WHERE LOWER(TRIM(d.domain)) = v_domain
      AND (p_exclude_institute_id IS NULL OR d.institute_id <> p_exclude_institute_id)
      AND NOT EXISTS (
          SELECT 1 FROM public.institutes s
          WHERE s.id = d.institute_id
            AND s.deleted_at IS NULL
            AND LOWER(COALESCE(s.subscription_status, 'active')) NOT IN ('terminated', 'cancelled', 'archived')
      );

    -- Check institute_domains held by ANY non-deleted institute (even if paused/is_active=FALSE or suspended)
    SELECT s.id, s.name, 'institute'
    INTO v_conflict_id, v_conflict_name, v_conflict_kind
    FROM public.institute_domains d
    JOIN public.institutes s ON s.id = d.institute_id
    WHERE LOWER(TRIM(d.domain)) = v_domain
      AND s.deleted_at IS NULL
      AND LOWER(COALESCE(s.subscription_status, 'active')) <> 'archived'
      AND (p_exclude_institute_id IS NULL OR s.id <> p_exclude_institute_id)
    LIMIT 1;

    IF v_conflict_id IS NOT NULL THEN
        RETURN jsonb_build_object(
            'available', FALSE,
            'conflict_id', v_conflict_id,
            'conflict_name', v_conflict_name,
            'conflict_kind', v_conflict_kind,
            'domain', v_domain,
            'error', format('Domain "%s" is already assigned to "%s"', v_domain, COALESCE(v_conflict_name, 'another institution'))
        );
    END IF;

    -- Check institutes.custom_domain held by ANY non-deleted institute
    SELECT s.id, s.name, 'institute'
    INTO v_conflict_id, v_conflict_name, v_conflict_kind
    FROM public.institutes s
    WHERE s.deleted_at IS NULL
      AND LOWER(COALESCE(s.subscription_status, 'active')) <> 'archived'
      AND (p_exclude_institute_id IS NULL OR s.id <> p_exclude_institute_id)
      AND LOWER(TRIM(COALESCE(s.custom_domain, ''))) = v_domain
    LIMIT 1;

    IF v_conflict_id IS NOT NULL THEN
        RETURN jsonb_build_object(
            'available', FALSE,
            'conflict_id', v_conflict_id,
            'conflict_name', v_conflict_name,
            'conflict_kind', v_conflict_kind,
            'domain', v_domain,
            'error', format('Domain "%s" is already assigned to "%s"', v_domain, COALESCE(v_conflict_name, 'another institution'))
        );
    END IF;

    -- Check federated_partners.primary_domain held by ANY active/non-deleted Partner
    SELECT fp.id, fp.company_name, 'partner'
    INTO v_conflict_id, v_conflict_name, v_conflict_kind
    FROM public.federated_partners fp
    WHERE fp.deleted_at IS NULL
      AND LOWER(COALESCE(fp.status, 'active')) NOT IN ('terminated', 'cancelled', 'archived')
      AND LOWER(TRIM(COALESCE(fp.primary_domain, ''))) = v_domain
      AND (p_exclude_institute_id IS NULL OR fp.id <> p_exclude_institute_id)
    LIMIT 1;

    IF v_conflict_id IS NOT NULL THEN
        RETURN jsonb_build_object(
            'available', FALSE,
            'conflict_id', v_conflict_id,
            'conflict_name', v_conflict_name,
            'conflict_kind', v_conflict_kind,
            'domain', v_domain,
            'error', format('Domain "%s" is already assigned to Partner "%s"', v_domain, COALESCE(v_conflict_name, 'another partner'))
        );
    END IF;

    RETURN jsonb_build_object('available', TRUE, 'domain', v_domain);
END;
$$;

-- 4. Update availability check
CREATE OR REPLACE FUNCTION public.fn_platform_check_institute_availability(
    p_name TEXT DEFAULT NULL::TEXT,
    p_institute_code TEXT DEFAULT NULL::TEXT,
    p_custom_domain TEXT DEFAULT NULL::TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_clean_name TEXT := NULLIF(TRIM(COALESCE(p_name, '')), '');
    v_clean_code TEXT := NULLIF(UPPER(TRIM(COALESCE(p_institute_code, ''))), '');
    v_clean_dom TEXT := NULLIF(LOWER(TRIM(COALESCE(p_custom_domain, ''))), '');
    v_slug TEXT;
    v_code_sug TEXT;
    v_dom_check JSONB := jsonb_build_object('available', TRUE);
BEGIN
    v_slug := REGEXP_REPLACE(LOWER(COALESCE(v_clean_name, 'new-campus')), '[^a-z0-9]+', '-', 'g');
    v_slug := TRIM(BOTH '-' FROM v_slug);
    IF v_slug = '' THEN v_slug := 'new-campus'; END IF;

    v_code_sug := COALESCE(
        v_clean_code,
        'SCH-' || UPPER(SUBSTRING(REGEXP_REPLACE(COALESCE(v_clean_name, 'CAMPUS'), '[^A-Za-z0-9]', '', 'g') FROM 1 FOR 6))
    );

    IF v_clean_dom IS NOT NULL THEN
        v_dom_check := public.fn_assert_edu_domain_available(v_clean_dom, NULL);
    END IF;

    RETURN jsonb_build_object(
        'name_available', CASE WHEN v_clean_name IS NULL THEN TRUE ELSE NOT EXISTS (
            SELECT 1 FROM public.institutes WHERE LOWER(TRIM(name)) = LOWER(v_clean_name) AND deleted_at IS NULL
        ) END,
        'code_available', CASE WHEN v_clean_code IS NULL THEN TRUE ELSE NOT EXISTS (
            SELECT 1 FROM public.institutes WHERE UPPER(TRIM(institute_code)) = v_clean_code AND deleted_at IS NULL
        ) END,
        'domain_available', COALESCE((v_dom_check->>'available')::boolean, TRUE),
        'domain_conflict_message', v_dom_check->>'error',
        'suggested_code', v_code_sug,
        'suggested_domain', v_slug || '.shamiit.com'
    );
END;
$$;

-- 5. Strict domain upsert
CREATE OR REPLACE FUNCTION public.fn_platform_domain_upsert(
    p_institute_id UUID,
    p_domain TEXT,
    p_portal_type TEXT DEFAULT 'admin'::TEXT,
    p_is_primary BOOLEAN DEFAULT TRUE,
    p_enforce_https BOOLEAN DEFAULT TRUE,
    p_is_active BOOLEAN DEFAULT TRUE,
    p_actor_id UUID DEFAULT NULL::UUID,
    p_domain_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_domain TEXT;
    v_portal TEXT;
    v_existing_id UUID;
    v_dom_check JSONB;
    v_row JSONB;
    v_institute RECORD;
BEGIN
    SELECT id, name, institute_code, subscription_status
    INTO v_institute
    FROM public.institutes
    WHERE id = p_institute_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Institute not found or is archived');
    END IF;

    v_dom_check := public.fn_assert_edu_domain_available(p_domain, p_institute_id);
    IF COALESCE((v_dom_check->>'available')::boolean, FALSE) IS FALSE THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'status_code', CASE WHEN (v_dom_check->>'conflict_id') IS NOT NULL THEN 409 ELSE 400 END,
            'error', COALESCE(v_dom_check->>'error', 'Domain is unavailable')
        );
    END IF;
    v_domain := v_dom_check->>'domain';

    v_portal := LOWER(TRIM(COALESCE(p_portal_type, 'admin')));
    IF v_portal NOT IN ('admin', 'academic') THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'portal_type must be admin or academic');
    END IF;

    SELECT id INTO v_existing_id
    FROM public.institute_domains
    WHERE LOWER(TRIM(domain)) = v_domain AND institute_id = p_institute_id
    LIMIT 1;

    IF p_domain_id IS NOT NULL AND v_existing_id IS NOT NULL AND v_existing_id <> p_domain_id THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', format('Domain "%s" already exists', v_domain));
    END IF;

    IF COALESCE(p_is_primary, TRUE) THEN
        UPDATE public.institute_domains
        SET is_primary = FALSE,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE institute_id = p_institute_id
          AND portal_type = v_portal
          AND is_primary = TRUE
          AND (p_domain_id IS NULL OR id <> p_domain_id)
          AND LOWER(TRIM(domain)) <> v_domain;
    END IF;

    IF p_domain_id IS NOT NULL THEN
        UPDATE public.institute_domains
        SET institute_id = p_institute_id,
            domain = v_domain,
            portal_type = v_portal,
            is_primary = COALESCE(p_is_primary, is_primary),
            enforce_https = COALESCE(p_enforce_https, enforce_https),
            is_active = COALESCE(p_is_active, is_active),
            dns_status = CASE WHEN domain <> v_domain THEN 'pending' ELSE dns_status END,
            tls_status = CASE WHEN domain <> v_domain THEN 'pending' ELSE tls_status END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = p_domain_id AND institute_id = p_institute_id
        RETURNING to_jsonb(institute_domains.*) INTO v_row;

        IF v_row IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Domain record not found');
        END IF;
    ELSIF v_existing_id IS NOT NULL THEN
        UPDATE public.institute_domains
        SET portal_type = v_portal,
            is_primary = COALESCE(p_is_primary, is_primary),
            enforce_https = COALESCE(p_enforce_https, enforce_https),
            is_active = COALESCE(p_is_active, is_active),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_existing_id
        RETURNING to_jsonb(institute_domains.*) INTO v_row;
    ELSE
        INSERT INTO public.institute_domains (
            institute_id, domain, portal_type, is_primary, enforce_https, is_active, created_by, updated_by
        )
        VALUES (
            p_institute_id, v_domain, v_portal, COALESCE(p_is_primary, TRUE), COALESCE(p_enforce_https, TRUE), COALESCE(p_is_active, TRUE), p_actor_id, p_actor_id
        )
        RETURNING to_jsonb(institute_domains.*) INTO v_row;
    END IF;

    IF COALESCE(p_is_primary, TRUE) AND (v_portal = 'admin' OR NULLIF(TRIM(COALESCE((SELECT custom_domain FROM public.institutes WHERE id = p_institute_id), '')), '') IS NULL) THEN
        UPDATE public.institutes
        SET custom_domain = v_domain,
            archived_custom_domain = v_domain,
            updated_at = NOW()
        WHERE id = p_institute_id;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', v_row || jsonb_build_object(
            'institute_name', v_institute.name,
            'institute_code', v_institute.institute_code,
            'subscription_status', v_institute.subscription_status
        )
    );
END;
$$;

-- 6. Strict domain validation inside institute registration
CREATE OR REPLACE FUNCTION public.fn_platform_register_institute_and_invite(
    p_name TEXT,
    p_institute_code TEXT,
    p_address TEXT,
    p_phone TEXT,
    p_institute_email TEXT,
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
    p_actor_id UUID,
    p_partner_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_institute_id UUID := gen_random_uuid();
    v_partner_id UUID := p_partner_id;
    v_plan RECORD;
    v_sub_id UUID;
    v_status TEXT;
    v_period_end TIMESTAMPTZ;
    v_trial_end TIMESTAMPTZ := NULL;
    v_inv_id UUID;
    v_clean_code TEXT;
    v_clean_domain TEXT;
    v_clean_owner_email TEXT;
    v_dom_check JSONB;
    v_domain_res JSONB;
    v_ov JSONB;
BEGIN
    IF v_partner_id IS NULL AND p_actor_id IS NOT NULL THEN
        SELECT pu.partner_id INTO v_partner_id FROM public.platform_users pu WHERE pu.id = p_actor_id LIMIT 1;
    END IF;

    IF NULLIF(TRIM(p_name), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Institute name is required');
    END IF;
    IF EXISTS (
        SELECT 1 FROM public.institutes
        WHERE LOWER(TRIM(name)) = LOWER(TRIM(p_name))
          AND deleted_at IS NULL
          AND ((v_partner_id IS NULL AND partner_id IS NULL) OR partner_id = v_partner_id)
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'An institute with this name already exists in your organization');
    END IF;

    v_clean_owner_email := LOWER(TRIM(COALESCE(p_admin_email, '')));
    IF v_clean_owner_email = '' OR v_clean_owner_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'A valid primary admin email is required');
    END IF;

    v_clean_code := COALESCE(NULLIF(UPPER(TRIM(p_institute_code)), ''), 'INS-' || UPPER(SUBSTRING(REPLACE(v_institute_id::text, '-', '') FROM 1 FOR 6)));
    IF EXISTS (SELECT 1 FROM public.institutes WHERE UPPER(TRIM(institute_code)) = v_clean_code AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'Institute code already exists');
    END IF;

    v_clean_domain := NULLIF(TRIM(COALESCE(p_custom_domain, '')), '');
    IF v_clean_domain IS NOT NULL THEN
        v_dom_check := public.fn_assert_edu_domain_available(v_clean_domain, NULL);
        IF COALESCE((v_dom_check->>'available')::boolean, FALSE) IS FALSE THEN
            RETURN jsonb_build_object(
                'success', FALSE,
                'status_code', CASE WHEN (v_dom_check->>'conflict_id') IS NOT NULL THEN 409 ELSE 400 END,
                'error', COALESCE(v_dom_check->>'error', 'Domain is unavailable')
            );
        END IF;
        v_clean_domain := v_dom_check->>'domain';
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
        id, name, institute_code, institute_email, address, phone, board, custom_domain, archived_custom_domain,
        branding, academic_config, subscription_status, subscription_tier,
        subscription_start_date, subscription_end_date, max_students,
        owner_name, owner_email, activated_at, created_by, partner_id
    )
    VALUES (
        v_institute_id, TRIM(p_name), v_clean_code, NULLIF(TRIM(p_institute_email), ''), p_address, p_phone,
        COALESCE(NULLIF(TRIM(p_board), ''), 'CBSE'), v_clean_domain, v_clean_domain,
        COALESCE(p_branding, '{}'::jsonb), COALESCE(p_academic_config, '{}'::jsonb),
        v_status, COALESCE(v_plan.code, 'premium'), NOW(), v_period_end,
        COALESCE(v_plan.max_students, 500), TRIM(p_admin_name), v_clean_owner_email,
        NOW(), p_actor_id, v_partner_id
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
        'status', v_status,
        'partner_id', v_partner_id
    );
EXCEPTION
    WHEN SQLSTATE 'P0001' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', SQLERRM);
END;
$$;

-- 7. Non-destructive soft-delete -> Archive (keeps all rows, saves previous domain & status, releases domain)
CREATE OR REPLACE FUNCTION public.fn_platform_delete_institute(
    p_institute_id UUID,
    p_actor_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_name TEXT;
    v_cur_status TEXT;
    v_prev_domain TEXT;
    v_domains TEXT[];
BEGIN
    SELECT
        s.name,
        NULLIF(LOWER(TRIM(COALESCE(s.subscription_status, ''))), ''),
        COALESCE(
            NULLIF(TRIM(s.custom_domain), ''),
            (SELECT d.domain FROM public.institute_domains d WHERE d.institute_id = p_institute_id ORDER BY d.is_primary DESC, d.created_at ASC LIMIT 1)
        )
    INTO v_name, v_cur_status, v_prev_domain
    FROM public.institutes s
    WHERE s.id = p_institute_id AND s.deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Institute not found or already archived');
    END IF;

    SELECT COALESCE(array_agg(DISTINCT dom), ARRAY[]::TEXT[]) INTO v_domains
    FROM (
        SELECT domain AS dom FROM public.institute_domains WHERE institute_id = p_institute_id
        UNION ALL
        SELECT custom_domain AS dom FROM public.institutes WHERE id = p_institute_id AND NULLIF(TRIM(custom_domain), '') IS NOT NULL
    ) q
    WHERE NULLIF(TRIM(dom), '') IS NOT NULL;

    DELETE FROM public.institute_domains
    WHERE institute_id = p_institute_id;

    IF to_regclass('public.institute_admin_invitations') IS NOT NULL THEN
        UPDATE public.institute_admin_invitations
        SET status = 'revoked'
        WHERE institute_id = p_institute_id AND status = 'pending';
    END IF;

    UPDATE public.institute_subscriptions
    SET status = 'archived', updated_at = NOW()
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

    -- Preserve platform_user_institute_scopes or re-derive cleanly; only deactivate operational sessions
    UPDATE public.institutes
    SET deleted_at = NOW(),
        deleted_by = p_actor_id,
        archived_status = COALESCE(NULLIF(v_cur_status, 'archived'), archived_status, 'active'),
        archived_custom_domain = COALESCE(v_prev_domain, archived_custom_domain),
        subscription_status = 'archived',
        custom_domain = NULL,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_institute_id;

    INSERT INTO public.subscription_events (institute_id, event_type, new_status, actor_id, reason)
    VALUES (p_institute_id, 'archived', 'archived', p_actor_id, 'Institute soft-deleted / archived');

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', p_institute_id,
        'name', v_name,
        'archived_domain', v_prev_domain,
        'released_domains', to_jsonb(v_domains)
    );
END;
$$;

-- 8. Full Restore / Recovery for archived Institutes
CREATE OR REPLACE FUNCTION public.fn_platform_restore_institute(
    p_institute_id UUID,
    p_actor_id UUID DEFAULT NULL::UUID,
    p_partner_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_inst RECORD;
    v_restore_status TEXT;
    v_prev_domain TEXT;
    v_restored_domain TEXT := NULL;
    v_domain_conflict BOOLEAN := FALSE;
    v_domain_conflict_error TEXT := NULL;
    v_dom_check JSONB;
    v_upsert_res JSONB;
BEGIN
    SELECT * INTO v_inst FROM public.institutes WHERE id = p_institute_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Institute not found');
    END IF;

    IF p_partner_id IS NOT NULL AND v_inst.partner_id IS DISTINCT FROM p_partner_id THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Access denied: institute belongs to another partner');
    END IF;

    IF v_inst.deleted_at IS NULL AND LOWER(COALESCE(v_inst.subscription_status, '')) NOT IN ('archived', 'cancelled') THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'Institute is already active');
    END IF;

    v_restore_status := LOWER(COALESCE(NULLIF(v_inst.archived_status, ''), 'active'));
    IF v_restore_status NOT IN ('active', 'trial', 'suspended') THEN
        v_restore_status := 'active';
    END IF;

    v_prev_domain := NULLIF(TRIM(COALESCE(NULLIF(v_inst.archived_custom_domain, ''), v_inst.custom_domain)), '');

    UPDATE public.institutes
    SET deleted_at = NULL,
        deleted_by = NULL,
        subscription_status = v_restore_status,
        custom_domain = NULL,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_institute_id;

    UPDATE public.institute_subscriptions
    SET status = CASE WHEN v_restore_status = 'trial' THEN 'trial' ELSE 'active' END,
        updated_at = NOW()
    WHERE institute_id = p_institute_id;

    UPDATE public.profiles p
    SET status = 'Active', updated_at = NOW()
    WHERE p.institute_id = p_institute_id
      AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id);

    IF v_prev_domain IS NOT NULL THEN
        v_dom_check := public.fn_assert_edu_domain_available(v_prev_domain, p_institute_id);
        IF COALESCE((v_dom_check->>'available')::boolean, FALSE) IS TRUE THEN
            v_upsert_res := public.fn_platform_domain_upsert(
                p_institute_id,
                v_prev_domain,
                'admin',
                TRUE,
                TRUE,
                TRUE,
                p_actor_id,
                NULL
            );
            IF COALESCE((v_upsert_res->>'success')::boolean, FALSE) IS TRUE THEN
                v_restored_domain := v_dom_check->>'domain';
            ELSE
                v_domain_conflict := TRUE;
                v_domain_conflict_error := v_upsert_res->>'error';
            END IF;
        ELSE
            v_domain_conflict := TRUE;
            v_domain_conflict_error := v_dom_check->>'error';
        END IF;
    END IF;

    INSERT INTO public.subscription_events (institute_id, event_type, new_status, actor_id, reason)
    VALUES (
        p_institute_id,
        'restored',
        v_restore_status,
        p_actor_id,
        CASE
            WHEN v_domain_conflict THEN 'Restored from archive without previous domain (already reassigned elsewhere)'
            ELSE 'Restored from archive'
        END
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', p_institute_id,
        'name', v_inst.name,
        'status', v_restore_status,
        'restored_domain', v_restored_domain,
        'previous_domain', v_prev_domain,
        'domain_conflict_skipped', v_domain_conflict,
        'domain_conflict_reason', v_domain_conflict_error
    );
END;
$$;

-- 9. Update listing & detail SPs to surface archived institutes for Restore
CREATE OR REPLACE FUNCTION public.fn_platform_list_institutes(
    p_search TEXT DEFAULT NULL::TEXT,
    p_status TEXT DEFAULT NULL::TEXT,
    p_subscription_status TEXT DEFAULT NULL::TEXT,
    p_plan_code TEXT DEFAULT NULL::TEXT,
    p_reg_from TIMESTAMPTZ DEFAULT NULL::TIMESTAMPTZ,
    p_reg_to TIMESTAMPTZ DEFAULT NULL::TIMESTAMPTZ,
    p_sort_by TEXT DEFAULT 'created_at'::TEXT,
    p_sort_dir TEXT DEFAULT 'desc'::TEXT,
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 20,
    p_actor_id UUID DEFAULT NULL::UUID,
    p_partner_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_all_institutes BOOLEAN := FALSE;
    v_actor_partner_id UUID := p_partner_id;
    v_is_root BOOLEAN := FALSE;
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 20), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 20), 1), 200);
    v_want_archived BOOLEAN := (LOWER(TRIM(COALESCE(p_status, ''))) = 'archived' OR LOWER(TRIM(COALESCE(p_subscription_status, ''))) = 'archived');
    v_total BIGINT := 0;
    v_items JSONB := '[]'::jsonb;
BEGIN
    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(all_institutes_scope, FALSE),
               COALESCE(v_actor_partner_id, partner_id),
               (COALESCE(is_platform_owner, FALSE) AND COALESCE(v_actor_partner_id, partner_id) IS NULL)
        INTO v_all_institutes, v_actor_partner_id, v_is_root
        FROM public.platform_users WHERE id = p_actor_id LIMIT 1;
    ELSIF p_partner_id IS NULL THEN
        v_is_root := TRUE;
        v_all_institutes := TRUE;
    END IF;

    WITH scoped AS (
        SELECT
            s.id,
            s.name,
            s.institute_code,
            s.institute_email,
            s.phone,
            s.address,
            s.board,
            s.logo_url,
            s.custom_domain,
            s.archived_custom_domain,
            (s.deleted_at IS NOT NULL OR LOWER(COALESCE(s.subscription_status, '')) = 'archived') AS is_archived,
            s.deleted_at,
            s.owner_name,
            s.owner_email,
            CASE
                WHEN s.deleted_at IS NOT NULL THEN 'archived'
                ELSE COALESCE(ss.status, s.subscription_status, 'active')
            END AS status,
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
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND LOWER(p.role) = 'student' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS students_count,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND LOWER(p.role) = 'teacher' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS teachers_count,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS total_users_count,
            COALESCE(su.file_storage_mb + su.db_size_mb, 0) AS storage_used_mb
        FROM public.institutes s
        LEFT JOIN public.institute_subscriptions ss ON ss.institute_id = s.id
        LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
        LEFT JOIN public.institute_storage_usage su ON su.institute_id = s.id
        WHERE (
              (v_want_archived = TRUE AND (s.deleted_at IS NOT NULL OR LOWER(COALESCE(s.subscription_status, '')) = 'archived'))
              OR (v_want_archived = FALSE AND s.deleted_at IS NULL)
          )
          AND (
              (v_is_root = TRUE AND v_actor_partner_id IS NULL)
              OR (v_actor_partner_id IS NOT NULL AND s.partner_id = v_actor_partner_id)
          )
          AND (
              v_is_root = TRUE
              OR v_actor_partner_id IS NOT NULL
              OR v_all_institutes = TRUE
              OR EXISTS (
                  SELECT 1 FROM public.platform_user_institute_scopes uss
                  WHERE uss.platform_user_id = p_actor_id AND uss.institute_id = s.id
              )
          )
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR s.name ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.institute_code, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.owner_email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.institute_email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.custom_domain, s.archived_custom_domain, '') ILIKE '%' || TRIM(p_search) || '%'
          )
          AND (v_want_archived = TRUE OR NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(COALESCE(ss.status, s.subscription_status, 'active')) = LOWER(p_status))
          AND (v_want_archived = TRUE OR NULLIF(TRIM(p_subscription_status), '') IS NULL OR LOWER(p_subscription_status) = 'all' OR LOWER(COALESCE(ss.status, s.subscription_status, 'active')) = LOWER(p_subscription_status))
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

-- Allow detail view for archived institutes as well
CREATE OR REPLACE FUNCTION public.fn_platform_get_institute_detail(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_institute JSONB;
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
    v_is_archived BOOLEAN := FALSE;
    v_institute_rec RECORD;
BEGIN
    SELECT * INTO v_institute_rec FROM public.institutes WHERE id = p_institute_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;
    v_is_archived := (v_institute_rec.deleted_at IS NOT NULL OR LOWER(COALESCE(v_institute_rec.subscription_status, '')) = 'archived');
    v_institute := row_to_json(v_institute_rec)::jsonb || jsonb_build_object('is_archived', v_is_archived);

    SELECT jsonb_build_object(
        'subscription', row_to_json(ss),
        'plan', row_to_json(sp)
    ) INTO v_sub
    FROM public.institute_subscriptions ss
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
    WHERE ss.institute_id = p_institute_id;

    SELECT
        COUNT(*) FILTER (WHERE LOWER(p.role) = 'student'),
        COUNT(*) FILTER (WHERE LOWER(p.role) = 'teacher'),
        COUNT(*) FILTER (WHERE LOWER(p.role) = 'parent'),
        COUNT(*) FILTER (WHERE LOWER(p.role) NOT IN ('student', 'parent', 'teacher'))
    INTO v_students_cnt, v_teachers_cnt, v_parents_cnt, v_staff_cnt
    FROM public.profiles p
    WHERE p.institute_id = p_institute_id
      AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id);

    SELECT jsonb_build_object(
        'students', v_students_cnt,
        'teachers', v_teachers_cnt,
        'parents', v_parents_cnt,
        'staff', v_staff_cnt,
        'storage', COALESCE((SELECT row_to_json(su)::jsonb FROM public.institute_storage_usage su WHERE su.institute_id = p_institute_id), jsonb_build_object('file_storage_mb', 0, 'db_size_mb', 0, 'quota_mb', 5120)),
        'daily_metrics', COALESCE((
            SELECT jsonb_agg(row_to_json(m) ORDER BY m.metric_date DESC)
            FROM (SELECT * FROM public.institute_usage_metrics WHERE institute_id = p_institute_id ORDER BY metric_date DESC LIMIT 30) m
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
    LEFT JOIN public.institute_subscriptions ss ON ss.institute_id = p_institute_id
    LEFT JOIN public.subscription_plan_features spf ON spf.plan_id = ss.plan_id AND spf.feature_key = sf.feature_key
    LEFT JOIN public.institute_feature_overrides sfo ON sfo.institute_id = p_institute_id AND sfo.feature_key = sf.feature_key
        AND (sfo.expires_at IS NULL OR sfo.expires_at > NOW());

    SELECT COALESCE((SELECT row_to_json(sc)::jsonb FROM public.system_configurations sc WHERE sc.institute_id = p_institute_id LIMIT 1), '{}'::jsonb) INTO v_config;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(t) ORDER BY t.created_at DESC)
        FROM (SELECT id, ticket_code, subject, category, priority, status, escalation_level, created_at, updated_at FROM public.it_support_tickets WHERE institute_id = p_institute_id ORDER BY created_at DESC LIMIT 50) t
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
        WHERE ssess.institute_id = p_institute_id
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
        FROM public.institute_agreements sa
        LEFT JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
        LEFT JOIN public.agreement_acceptances aa ON aa.institute_id = p_institute_id AND aa.agreement_id = sa.id AND aa.version_id = av.id
        WHERE sa.status = 'active'
    ), '[]'::jsonb) INTO v_agreements;

    SELECT jsonb_build_object(
        'storage', COALESCE((SELECT row_to_json(su)::jsonb FROM public.institute_storage_usage su WHERE su.institute_id = p_institute_id), '{}'::jsonb),
        'backups', COALESCE((SELECT jsonb_agg(row_to_json(b)) FROM (SELECT * FROM public.backup_records WHERE institute_id = p_institute_id OR scope = 'full_platform' ORDER BY created_at DESC LIMIT 15) b), '[]'::jsonb),
        'deletion_requests', COALESCE((SELECT jsonb_agg(row_to_json(dr)) FROM (SELECT * FROM public.data_deletion_requests WHERE institute_id = p_institute_id ORDER BY created_at DESC LIMIT 15) dr), '[]'::jsonb),
        'access_requests', COALESCE((SELECT jsonb_agg(row_to_json(ar)) FROM (SELECT * FROM public.data_access_requests WHERE institute_id = p_institute_id ORDER BY created_at DESC LIMIT 15) ar), '[]'::jsonb)
    ) INTO v_data_mgmt;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(inv) ORDER BY inv.created_at DESC)
        FROM (SELECT id, email, full_name, phone, role_name, status, expires_at, accepted_at, created_at FROM public.institute_admin_invitations WHERE institute_id = p_institute_id LIMIT 20) inv
    ), '[]'::jsonb) INTO v_invitations;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(si) ORDER BY si.created_at DESC)
        FROM (SELECT * FROM public.subscription_invoices WHERE institute_id = p_institute_id LIMIT 30) si
    ), '[]'::jsonb) INTO v_invoices;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(spay) ORDER BY spay.created_at DESC)
        FROM (SELECT * FROM public.subscription_payments WHERE institute_id = p_institute_id LIMIT 30) spay
    ), '[]'::jsonb) INTO v_payments;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(se) ORDER BY se.created_at DESC)
        FROM (SELECT * FROM public.subscription_events WHERE institute_id = p_institute_id ORDER BY created_at DESC LIMIT 25) se
    ), '[]'::jsonb) INTO v_sub_events;

    SELECT COALESCE((
        SELECT jsonb_agg(row_to_json(al) ORDER BY al.created_at DESC)
        FROM (
            SELECT id, user_email AS actor_email, event_type, module, action, resource, status, created_at
            FROM public.audit_logs
            WHERE institute_id = p_institute_id
            ORDER BY created_at DESC
            LIMIT 30
        ) al
    ), '[]'::jsonb) INTO v_audit_logs;

    SELECT jsonb_build_object(
        'open_dsar', (SELECT COUNT(*) FROM public.data_access_requests WHERE institute_id = p_institute_id AND status NOT IN ('completed', 'rejected')),
        'overdue_dsar', (SELECT COUNT(*) FROM public.data_access_requests WHERE institute_id = p_institute_id AND status NOT IN ('completed', 'rejected') AND due_at < NOW()),
        'mandatory_signed', (
            SELECT COUNT(DISTINCT sa.id) FROM public.institute_agreements sa
            JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
            JOIN public.agreement_acceptances aa ON aa.institute_id = p_institute_id AND aa.agreement_id = sa.id AND aa.version_id = av.id
            WHERE sa.is_mandatory = TRUE AND sa.status = 'active'
        ),
        'mandatory_total', (SELECT COUNT(*) FROM public.institute_agreements WHERE is_mandatory = TRUE AND status = 'active')
    ) INTO v_dpdp_summary;

    v_has_domain := NULLIF(TRIM(COALESCE(v_institute_rec.custom_domain, '')), '') IS NOT NULL;
    v_has_admin_active := EXISTS (
        SELECT 1 FROM public.profiles p WHERE p.institute_id = p_institute_id AND LOWER(p.role) IN ('admin', 'super_admin', 'owner')
    ) OR EXISTS (
        SELECT 1 FROM public.institute_admin_invitations inv WHERE inv.institute_id = p_institute_id AND inv.status = 'accepted'
    );
    v_has_agreements := NOT EXISTS (
        SELECT 1 FROM public.institute_agreements sa
        JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
        WHERE sa.is_mandatory = TRUE AND sa.status = 'active'
          AND NOT EXISTS (SELECT 1 FROM public.agreement_acceptances aa WHERE aa.institute_id = p_institute_id AND aa.agreement_id = sa.id AND aa.version_id = av.id)
    );
    v_has_active_plan := LOWER(COALESCE(v_institute_rec.subscription_status, '')) IN ('active', 'trial');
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
        'is_archived', v_is_archived,
        'institute', v_institute,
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
$$;

-- 10. Also reject institute domain resolution if parent federated partner is deleted or suspended
CREATE OR REPLACE FUNCTION public.fn_public_resolve_domain_tenant(p_host TEXT)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_host TEXT;
    v_rec RECORD;
    v_cfg JSONB;
BEGIN
    v_host := LOWER(TRIM(COALESCE(p_host, '')));
    v_host := REGEXP_REPLACE(v_host, '^https?://', '', 'i');
    v_host := SPLIT_PART(v_host, '/', 1);
    v_host := REGEXP_REPLACE(v_host, ':\d+$', '');
    v_host := REGEXP_REPLACE(v_host, '\.+$', '');

    IF v_host = '' THEN
        RETURN jsonb_build_object('matched', FALSE);
    END IF;

    SELECT
        d.id AS domain_id,
        d.domain,
        d.portal_type,
        d.enforce_https,
        d.is_active,
        d.dns_status,
        d.tls_status,
        s.id AS institute_id,
        s.name AS institute_name,
        s.institute_code,
        s.logo_url,
        s.address,
        s.phone,
        s.institute_email,
        s.subscription_status,
        s.branding,
        s.partner_id
    INTO v_rec
    FROM public.institute_domains d
    JOIN public.institutes s ON s.id = d.institute_id
    LEFT JOIN public.federated_partners fp ON fp.id = s.partner_id
    WHERE LOWER(TRIM(d.domain)) = v_host
      AND d.is_active = TRUE
      AND s.deleted_at IS NULL
      AND LOWER(COALESCE(s.subscription_status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
      AND (
          s.partner_id IS NULL
          OR (
              fp.id IS NOT NULL
              AND fp.deleted_at IS NULL
              AND LOWER(COALESCE(fp.status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
          )
      )
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('matched', FALSE);
    END IF;

    SELECT row_to_json(sc)::jsonb
    INTO v_cfg
    FROM public.system_configurations sc
    WHERE sc.institute_id = v_rec.institute_id
    LIMIT 1;

    RETURN jsonb_build_object(
        'matched', TRUE,
        'domain_id', v_rec.domain_id,
        'domain', v_rec.domain,
        'portal_type', v_rec.portal_type,
        'enforce_https', v_rec.enforce_https,
        'is_active', v_rec.is_active,
        'dns_status', v_rec.dns_status,
        'tls_status', v_rec.tls_status,
        'institute_id', v_rec.institute_id,
        'partner_id', v_rec.partner_id,
        'institute_name', v_rec.institute_name,
        'institute_code', v_rec.institute_code,
        'logo_url', v_rec.logo_url,
        'address', v_rec.address,
        'phone', v_rec.phone,
        'institute_email', v_rec.institute_email,
        'subscription_status', v_rec.subscription_status,
        'branding', COALESCE(v_rec.branding, '{}'::jsonb),
        'system_config', COALESCE(v_cfg, '{}'::jsonb)
    );
END;
$$;

-- 11. Fix fn_platform_list_support_sessions column mapping on platform_permissions
CREATE OR REPLACE FUNCTION public.fn_platform_list_support_sessions(
    p_institute_id UUID DEFAULT NULL::UUID,
    p_status TEXT DEFAULT NULL::TEXT,
    p_actor_id UUID DEFAULT NULL::UUID,
    p_sort_by TEXT DEFAULT 'created_at'::TEXT,
    p_sort_dir TEXT DEFAULT 'DESC'::TEXT,
    p_partner_id UUID DEFAULT NULL::UUID,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    UPDATE public.support_sessions
    SET status = 'expired', ended_at = expires_at, updated_at = NOW()
    WHERE status = 'active' AND expires_at IS NOT NULL AND expires_at <= NOW();

    RETURN jsonb_build_object(
        'sessions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', ss.id,
                'session_code', ss.session_code,
                'institute_id', ss.institute_id,
                'institute_name', s.name,
                'institute_code', s.institute_code,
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
            ) ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'session_code' THEN LOWER(COALESCE(ss.session_code, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'session_code' THEN LOWER(COALESCE(ss.session_code, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(ss.status, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(ss.status, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN ss.created_at END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN ss.created_at END DESC NULLS LAST,
                ss.created_at DESC
            )
            FROM public.support_sessions ss
            JOIN public.institutes s ON s.id = ss.institute_id
            LEFT JOIN public.platform_users pu ON pu.id = ss.platform_user_id
            WHERE (p_institute_id IS NULL OR ss.institute_id = p_institute_id)
              AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(ss.status) = LOWER(p_status))
              AND (p_actor_id IS NULL OR ss.platform_user_id = p_actor_id)
        ), '[]'::jsonb),
        'permission_definitions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'permission_key', pp.permission_key,
                'display_name', pp.label,
                'module_group', pp.module_name,
                'is_destructive', pp.is_sensitive
            ) ORDER BY pp.display_order)
            FROM public.platform_permissions pp
            WHERE pp.permission_key LIKE 'support.%' OR pp.permission_key LIKE 'platform.support.%'
        ), '[]'::jsonb)
    );
END;
$$;

COMMIT;
