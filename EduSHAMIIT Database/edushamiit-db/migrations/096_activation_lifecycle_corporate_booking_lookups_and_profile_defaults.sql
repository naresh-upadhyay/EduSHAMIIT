-- ============================================================================
-- Migration 096:
--   1. Remove synthetic placeholder profile column defaults ('01/01/1990',
--      'Prefer not to say', 'O+', 'Indian', 'General') and update
--      fn_platform_compat_my_profile so blank optional fields stay blank.
--   2. Seed CORPORATE_BOOKING_PURPOSE & CORPORATE_ORGANIZER_ROLE lookups for
--      Partner/Platform Space Booking (zero academic fields in corporate mode).
--   3. Institute Pending-Activation Lifecycle:
--      fn_platform_register_institute_and_invite starts institutes as
--      'pending_activation' when p_require_activation = TRUE, and
--      fn_platform_accept_institute_invitation activates them upon token use.
-- ============================================================================

BEGIN;

-- 1. Drop hardcoded optional profile column defaults (best-effort if table owned by supabase_admin)
DO $$
BEGIN
    ALTER TABLE public.platform_users ALTER COLUMN date_of_birth DROP DEFAULT;
    ALTER TABLE public.platform_users ALTER COLUMN gender DROP DEFAULT;
    ALTER TABLE public.platform_users ALTER COLUMN blood_group DROP DEFAULT;
    ALTER TABLE public.platform_users ALTER COLUMN nationality DROP DEFAULT;
    ALTER TABLE public.platform_users ALTER COLUMN category DROP DEFAULT;
    ALTER TABLE public.profiles ALTER COLUMN nationality DROP DEFAULT;
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[096] Skipping ALTER TABLE DROP DEFAULT due to table ownership: %', SQLERRM;
END $$;

-- Clear auto-populated sentinel placeholder DOB/Gender rows when still untouched
UPDATE public.platform_users
SET date_of_birth = CASE WHEN date_of_birth = '01/01/1990' THEN NULL ELSE date_of_birth END,
    gender = CASE WHEN gender = 'Prefer not to say' AND blood_group IS NULL AND category IS NULL THEN NULL ELSE gender END
WHERE date_of_birth = '01/01/1990'
   OR (gender = 'Prefer not to say' AND blood_group IS NULL AND category IS NULL);

-- Return empty string instead of synthetic defaults in fn_platform_compat_my_profile
DO $$
DECLARE
    v_fn_def TEXT;
    v_patched TEXT;
BEGIN
    SELECT pg_get_functiondef(p.oid)
    INTO v_fn_def
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'fn_platform_compat_my_profile'
    LIMIT 1;

    IF v_fn_def IS NOT NULL THEN
        v_patched := REPLACE(v_fn_def, $q$COALESCE(v_user.date_of_birth, '01/01/1990')$q$, $q$COALESCE(NULLIF(v_user.date_of_birth, '01/01/1990'), '')$q$);
        v_patched := REPLACE(v_patched, $q$COALESCE(v_user.gender, 'Prefer not to say')$q$, $q$COALESCE(NULLIF(v_user.gender, 'Prefer not to say'), '')$q$);
        v_patched := REPLACE(v_patched, $q$COALESCE(v_user.blood_group, 'O+')$q$, $q$COALESCE(v_user.blood_group, '')$q$);
        v_patched := REPLACE(v_patched, $q$COALESCE(v_user.nationality, 'Indian')$q$, $q$COALESCE(v_user.nationality, '')$q$);
        v_patched := REPLACE(v_patched, $q$COALESCE(v_user.category, 'General')$q$, $q$COALESCE(v_user.category, '')$q$);
        IF v_patched <> v_fn_def THEN
            EXECUTE v_patched;
        END IF;
    END IF;
END $$;


-- 2. Seed CORPORATE_BOOKING_PURPOSE & CORPORATE_ORGANIZER_ROLE lookups
DO $$
DECLARE
    v_pk_id UUID;
    v_lk_id UUID;
    v_hq_id UUID := '00000000-0000-0000-0000-000000000001'::uuid;
    v_key_rec RECORD;
    v_val_rec RECORD;
    v_inst_id UUID;
BEGIN
    FOR v_key_rec IN
        SELECT * FROM (VALUES
            ('CORPORATE_BOOKING_PURPOSE', 'Corporate Booking Purpose', 'Workspace & meeting room booking purposes for corporate & partner offices', 'business_center_outlined'),
            ('CORPORATE_ORGANIZER_ROLE', 'Corporate Organizer Role', 'Organizer roles for corporate office & workspace bookings', 'badge_outlined')
        ) AS k(key_code, key_name, description, icon)
    LOOP
        SELECT id INTO v_pk_id
        FROM public.platform_lookup_keys
        WHERE partner_id IS NULL AND UPPER(key_code) = v_key_rec.key_code
        LIMIT 1;

        IF v_pk_id IS NULL THEN
            INSERT INTO public.platform_lookup_keys (key_code, key_name, description, is_system, status, key_type, icon)
            VALUES (v_key_rec.key_code, v_key_rec.key_name, v_key_rec.description, TRUE, 'ACTIVE', 'SYSTEM', v_key_rec.icon)
            RETURNING id INTO v_pk_id;
        ELSE
            UPDATE public.platform_lookup_keys
            SET key_name = v_key_rec.key_name,
                description = v_key_rec.description,
                status = 'ACTIVE',
                deleted_at = NULL,
                updated_at = NOW()
            WHERE id = v_pk_id;
        END IF;

        IF v_key_rec.key_code = 'CORPORATE_BOOKING_PURPOSE' THEN
            INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, description, sort_order, status)
            VALUES
                (v_pk_id, 'CONFERENCE', 'Conference', 'Company conference, townhall, or large stakeholder session', 10, 'ACTIVE'),
                (v_pk_id, 'GROUP_MEETING', 'Group Meeting', 'Cross-functional team or department collaboration meeting', 20, 'ACTIVE'),
                (v_pk_id, 'CLIENT_MEETING', 'Client Meeting', 'External partner, customer, or vendor presentation', 30, 'ACTIVE'),
                (v_pk_id, 'TEAM_SYNC', 'Team Standup / Sync', 'Daily standup, sprint planning, or recurring sync', 40, 'ACTIVE'),
                (v_pk_id, 'BOARD_REVIEW', 'Board / Leadership Review', 'Executive leadership or board governance meeting', 50, 'ACTIVE'),
                (v_pk_id, 'INTERVIEW_HR', 'Interview / HR Session', 'Candidate interview, onboarding, or HR review', 60, 'ACTIVE'),
                (v_pk_id, 'TRAINING_WORKSHOP', 'Training & Enablement Workshop', 'Staff training, product workshop, or enablement bootcamp', 70, 'ACTIVE'),
                (v_pk_id, 'WORKSTATION_FOCUS', 'Desk / Workstation Focus', 'Quiet hot-desk or private pod reservation', 80, 'ACTIVE'),
                (v_pk_id, 'MAINTENANCE_OPS', 'Maintenance & Facility Ops', 'Planned IT, electrical, or facility maintenance window', 90, 'ACTIVE')
            ON CONFLICT (lookup_key_id, value_code) DO UPDATE SET
                value_name = EXCLUDED.value_name,
                description = EXCLUDED.description,
                sort_order = EXCLUDED.sort_order,
                status = 'ACTIVE',
                deleted_at = NULL,
                updated_at = NOW();
        ELSE
            INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, description, sort_order, status)
            VALUES
                (v_pk_id, 'DEPT_HEAD', 'Department Head', 'Department lead or director', 10, 'ACTIVE'),
                (v_pk_id, 'TEAM_LEAD', 'Team Lead / Manager', 'Project or team manager', 20, 'ACTIVE'),
                (v_pk_id, 'OPERATIONS', 'Operations & Facilities', 'Workplace & operations coordinator', 30, 'ACTIVE'),
                (v_pk_id, 'HR_PEOPLE', 'HR & People Ops', 'Human resources & talent acquisition', 40, 'ACTIVE'),
                (v_pk_id, 'IT_INFRA', 'IT & Network Team', 'IT systems, AV & infrastructure engineer', 50, 'ACTIVE'),
                (v_pk_id, 'EXECUTIVE', 'Executive / Leadership', 'C-suite & executive office', 60, 'ACTIVE'),
                (v_pk_id, 'EXTERNAL_CLIENT', 'Partner / Client Host', 'Partner or external client host', 70, 'ACTIVE')
            ON CONFLICT (lookup_key_id, value_code) DO UPDATE SET
                value_name = EXCLUDED.value_name,
                description = EXCLUDED.description,
                sort_order = EXCLUDED.sort_order,
                status = 'ACTIVE',
                deleted_at = NULL,
                updated_at = NOW();
        END IF;

        -- Mirror into HQ lookup_keys / lookup_values ONLY when HQ row exists in public.institutes
        IF EXISTS (SELECT 1 FROM public.institutes WHERE id = v_hq_id) THEN
            SELECT id INTO v_lk_id
            FROM public.lookup_keys
            WHERE institute_id = v_hq_id AND UPPER(key_code) = v_key_rec.key_code AND deleted_at IS NULL
            LIMIT 1;

            IF v_lk_id IS NULL THEN
                INSERT INTO public.lookup_keys (institute_id, key_name, key_code, description, key_type, icon, status)
                VALUES (v_hq_id, v_key_rec.key_name, v_key_rec.key_code, v_key_rec.description, 'SYSTEM', v_key_rec.icon, 'ACTIVE')
                RETURNING id INTO v_lk_id;
            END IF;

            FOR v_val_rec IN
                SELECT value_code, value_name, description, sort_order
                FROM public.platform_lookup_values
                WHERE lookup_key_id = v_pk_id AND partner_id IS NULL AND deleted_at IS NULL
            LOOP
                INSERT INTO public.lookup_values (lookup_key_id, institute_id, value_name, value_code, description, status, sort_order)
                SELECT v_lk_id, v_hq_id, v_val_rec.value_name, v_val_rec.value_code, v_val_rec.description, 'ACTIVE', v_val_rec.sort_order
                WHERE NOT EXISTS (
                    SELECT 1 FROM public.lookup_values lv
                    WHERE lv.lookup_key_id = v_lk_id AND lv.institute_id = v_hq_id
                      AND lv.deleted_at IS NULL AND UPPER(lv.value_code) = UPPER(v_val_rec.value_code)
                );
            END LOOP;
        END IF;
    END LOOP;
END $$;

-- Fall back to platform_lookup_keys / platform_lookup_values in fn_get_lookup_by_code for Partner Portals
CREATE OR REPLACE FUNCTION public.fn_get_lookup_by_code(
    p_institute_id uuid,
    p_key_code character varying,
    p_include_inactive boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_key RECORD;
    v_values JSONB;
BEGIN
    SELECT id, key_name, key_code, status, icon INTO v_key
    FROM public.lookup_keys
    WHERE institute_id = p_institute_id
      AND UPPER(key_code) = UPPER(TRIM(p_key_code))
      AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        SELECT id, key_name, key_code, status, icon INTO v_key
        FROM public.platform_lookup_keys
        WHERE UPPER(key_code) = UPPER(TRIM(p_key_code))
          AND deleted_at IS NULL
          AND (partner_id = p_institute_id OR partner_id IS NULL)
        ORDER BY (partner_id = p_institute_id) DESC NULLS LAST
        LIMIT 1;

        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Lookup code "' || p_key_code || '" not found');
        END IF;

        WITH distinct_pvals AS (
            SELECT DISTINCT ON (UPPER(TRIM(v.value_name)))
                v.id,
                v.value_code,
                v.value_name,
                v.description,
                v.status,
                v.sort_order,
                v.created_at
            FROM public.platform_lookup_values v
            WHERE v.lookup_key_id = v_key.id
              AND v.deleted_at IS NULL
              AND (v.partner_id = p_institute_id OR v.partner_id IS NULL)
              AND (p_include_inactive OR v.status = 'ACTIVE')
            ORDER BY UPPER(TRIM(v.value_name)), (v.partner_id = p_institute_id) DESC NULLS LAST, v.sort_order ASC, v.created_at ASC
        )
        SELECT COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'id', d.id,
                    'code', d.value_code,
                    'label', d.value_name,
                    'description', d.description,
                    'status', d.status,
                    'sort_order', d.sort_order
                ) ORDER BY d.sort_order ASC, d.value_name ASC
            ),
            '[]'::jsonb
        ) INTO v_values
        FROM distinct_pvals d;

        RETURN jsonb_build_object(
            'success', TRUE,
            'key', jsonb_build_object('id', v_key.id, 'key_name', v_key.key_name, 'key_code', v_key.key_code, 'status', v_key.status, 'icon', v_key.icon),
            'values', v_values
        );
    END IF;

    WITH distinct_vals AS (
        SELECT DISTINCT ON (UPPER(TRIM(v.value_name)))
            v.id,
            v.value_code,
            v.value_name,
            v.description,
            v.status,
            v.sort_order,
            v.created_at
        FROM public.lookup_values v
        WHERE v.lookup_key_id = v_key.id
          AND v.deleted_at IS NULL
          AND (p_include_inactive OR v.status = 'ACTIVE')
        ORDER BY UPPER(TRIM(v.value_name)), v.sort_order ASC, v.created_at ASC
    )
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', d.id,
                'code', d.value_code,
                'label', d.value_name,
                'description', d.description,
                'status', d.status,
                'sort_order', d.sort_order
            ) ORDER BY d.sort_order ASC, d.value_name ASC
        ),
        '[]'::jsonb
    ) INTO v_values
    FROM distinct_vals d;

    RETURN jsonb_build_object(
        'success', TRUE,
        'key', jsonb_build_object('id', v_key.id, 'key_name', v_key.key_name, 'key_code', v_key.key_code, 'status', v_key.status, 'icon', v_key.icon),
        'values', v_values
    );
END;
$function$;


-- 3. Enforce pending_activation until invite token activation when no initial password is set
ALTER TABLE public.institute_subscriptions
    DROP CONSTRAINT IF EXISTS institute_subscriptions_status_check;
ALTER TABLE public.institute_subscriptions
    ADD CONSTRAINT institute_subscriptions_status_check
    CHECK (status = ANY (ARRAY[
        'pending_activation'::text, 'trial'::text, 'active'::text, 'grace_period'::text,
        'expired'::text, 'suspended'::text, 'inactive'::text, 'cancelled'::text, 'archived'::text
    ]));

DO $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN
        SELECT oid::regprocedure AS sig
        FROM pg_proc
        WHERE pronamespace = 'public'::regnamespace
          AND proname = 'fn_platform_register_institute_and_invite'
    LOOP
        EXECUTE 'DROP FUNCTION IF EXISTS ' || r.sig || ' CASCADE';
    END LOOP;
END $$;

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
    p_actor_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_require_activation boolean DEFAULT TRUE
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_institute_id UUID := gen_random_uuid();
    v_partner_id UUID := p_partner_id;
    v_plan RECORD;
    v_sub_id UUID;
    v_status TEXT;
    v_target_active_status TEXT;
    v_period_end TIMESTAMPTZ;
    v_trial_end TIMESTAMPTZ := NULL;
    v_activated_at TIMESTAMPTZ := NULL;
    v_trial_starts_at TIMESTAMPTZ := NULL;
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
        v_target_active_status := 'trial';
        v_trial_end := NOW() + make_interval(days => GREATEST(COALESCE(v_plan.trial_days, 14), 1));
        v_period_end := v_trial_end;
    ELSIF LOWER(p_billing_cycle) = 'monthly' THEN
        v_target_active_status := 'active';
        v_period_end := NOW() + INTERVAL '30 days';
    ELSE
        v_target_active_status := 'active';
        v_period_end := NOW() + INTERVAL '365 days';
    END IF;

    IF COALESCE(p_require_activation, TRUE) THEN
        v_status := 'pending_activation';
        v_activated_at := NULL;
        v_trial_starts_at := NULL;
    ELSE
        v_status := v_target_active_status;
        v_activated_at := NOW();
        v_trial_starts_at := CASE WHEN v_status = 'trial' THEN NOW() ELSE NULL END;
    END IF;

    INSERT INTO public.institutes (
        id, name, institute_code, institute_email, address, phone, board, custom_domain,
        branding, academic_config, subscription_status, subscription_tier,
        subscription_start_date, subscription_end_date, max_students,
        owner_name, owner_email, activated_at, created_by, partner_id,
        module_toggles
    )
    VALUES (
        v_institute_id, TRIM(p_name), v_clean_code, NULLIF(TRIM(p_institute_email), ''), p_address, p_phone,
        COALESCE(NULLIF(TRIM(p_board), ''), 'CBSE'), v_clean_domain,
        COALESCE(p_branding, '{}'::jsonb), COALESCE(p_academic_config, '{}'::jsonb),
        v_status, COALESCE(v_plan.code, 'premium'), NOW(), v_period_end,
        COALESCE(v_plan.max_students, 500), TRIM(p_admin_name), v_clean_owner_email,
        v_activated_at, p_actor_id, v_partner_id,
        public.fn_get_default_institute_module_toggles()
    );

    INSERT INTO public.institute_subscriptions (
        institute_id, plan_id, plan_code, billing_cycle, status,
        trial_starts_at, trial_ends_at, current_period_start, current_period_end,
        grace_period_days, unit_price, created_by
    )
    VALUES (
        v_institute_id, v_plan.id, COALESCE(v_plan.code, 'premium'),
        COALESCE(LOWER(p_billing_cycle), 'trial'), v_status,
        v_trial_starts_at, v_trial_end,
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
    VALUES (
        v_institute_id, v_sub_id, 'created', COALESCE(v_plan.code, 'premium'), v_status, p_actor_id,
        CASE WHEN v_status = 'pending_activation' THEN 'Institute registered & awaiting admin activation' ELSE 'Institute registered & provisioned' END
    );

    -- Ensure complete private workspace + public website + CMS role permissions exist immediately
    PERFORM public.fn_provision_institute_private_workspace(v_institute_id);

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
$function$;


CREATE OR REPLACE FUNCTION public.fn_platform_accept_institute_invitation(
    p_token_hash text,
    p_auth_user_id uuid,
    p_full_name text DEFAULT NULL::text,
    p_phone text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_inv RECORD;
    v_user_code TEXT := 'ADM-' || UPPER(SUBSTRING(REPLACE(p_auth_user_id::text, '-', '') FROM 1 FOR 6));
    v_existing_inst UUID;
    v_existing_deleted TIMESTAMPTZ;
    v_sub RECORD;
    v_activated_status TEXT := 'active';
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
            WHEN LOWER(COALESCE(NULLIF(TRIM(v_inv.role_name), ''), 'admin')) IN ('institute_admin', 'institution_admin', 'school_admin') THEN 'admin'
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
            WHEN public.profiles.institute_id = EXCLUDED.institute_id AND LOWER(COALESCE(public.profiles.role, '')) NOT IN ('', 'institute_admin', 'institution_admin', 'school_admin')
                THEN public.profiles.role
            ELSE EXCLUDED.role
        END,
        status = 'Active',
        is_verified = TRUE,
        email_verified = TRUE;

    UPDATE public.institute_admin_invitations
    SET status = 'accepted', accepted_at = NOW(), activated_user_id = p_auth_user_id
    WHERE id = v_inv.id;

    -- Transition pending institute & subscription to trial / active upon admin activation
    SELECT id, plan_code, billing_cycle, status
    INTO v_sub
    FROM public.institute_subscriptions
    WHERE institute_id = v_inv.institute_id
    ORDER BY created_at DESC
    LIMIT 1;

    IF FOUND AND LOWER(COALESCE(v_sub.billing_cycle, 'trial')) = 'trial' THEN
        v_activated_status := 'trial';
    ELSE
        v_activated_status := 'active';
    END IF;

    UPDATE public.institutes
    SET subscription_status = CASE
            WHEN LOWER(COALESCE(subscription_status, '')) IN ('pending_activation', 'pending', 'invited', 'new', '') THEN v_activated_status
            ELSE subscription_status
        END,
        activated_at = COALESCE(activated_at, NOW()),
        updated_at = NOW()
    WHERE id = v_inv.institute_id;

    IF v_sub.id IS NOT NULL AND LOWER(COALESCE(v_sub.status, '')) IN ('pending_activation', 'pending', 'invited', '') THEN
        UPDATE public.institute_subscriptions
        SET status = v_activated_status,
            trial_starts_at = CASE WHEN v_activated_status = 'trial' THEN COALESCE(trial_starts_at, NOW()) ELSE trial_starts_at END,
            updated_at = NOW()
        WHERE id = v_sub.id;

        INSERT INTO public.subscription_events (institute_id, subscription_id, event_type, new_plan, new_status, actor_id, reason)
        VALUES (v_inv.institute_id, v_sub.id, 'activated', v_sub.plan_code, v_activated_status, p_auth_user_id, 'Institute admin completed invitation activation');
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', v_inv.institute_id,
        'email', v_inv.email,
        'status', v_activated_status
    );
END;
$function$;

COMMIT;
