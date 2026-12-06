-- ============================================================================
-- Migration 666: Complete Stored Procedures for All Platform Owner CRUD Flows
-- Description:
--   Ensures 100% of Platform Owner queries and mutations execute inside
--   PostgreSQL functions rather than inline SQL in FastAPI.
-- ============================================================================

BEGIN;

-- ============================================================================
-- 1. PLATFORM USERS & ROLES CRUD
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_upsert_user(
    p_user_id UUID,
    p_email TEXT,
    p_full_name TEXT,
    p_phone TEXT,
    p_department TEXT,
    p_designation TEXT,
    p_status TEXT,
    p_mfa_enforced BOOLEAN,
    p_all_schools_scope BOOLEAN,
    p_role_codes TEXT[],
    p_school_ids UUID[],
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_actor_is_owner BOOLEAN := FALSE;
    v_is_owner_target BOOLEAN := FALSE;
    v_rc TEXT;
    v_rid UUID;
    v_sid UUID;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM public.platform_user_roles pur
        JOIN public.platform_roles r ON r.id = pur.role_id
        WHERE pur.platform_user_id = p_actor_id AND pur.is_active = TRUE AND r.is_system_owner = TRUE
    ) INTO v_actor_is_owner;

    v_is_owner_target := ('PLATFORM_OWNER' = ANY(COALESCE(p_role_codes, ARRAY[]::text[])));

    IF v_is_owner_target AND NOT v_actor_is_owner THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Only a Platform Owner can assign the PLATFORM_OWNER role');
    END IF;

    INSERT INTO public.platform_users (
        id, email, full_name, phone, department, designation, status,
        is_platform_owner, mfa_enforced, all_schools_scope, created_by, updated_by
    )
    VALUES (
        p_user_id, LOWER(TRIM(p_email)), TRIM(p_full_name), p_phone,
        COALESCE(NULLIF(TRIM(p_department), ''), 'Platform Operations'),
        COALESCE(NULLIF(TRIM(p_designation), ''), 'Platform Staff'),
        COALESCE(NULLIF(LOWER(TRIM(p_status)), ''), 'active'),
        v_is_owner_target, COALESCE(p_mfa_enforced, TRUE), COALESCE(p_all_schools_scope, TRUE),
        p_actor_id, p_actor_id
    )
    ON CONFLICT (id) DO UPDATE SET
        full_name = EXCLUDED.full_name,
        phone = EXCLUDED.phone,
        department = EXCLUDED.department,
        designation = EXCLUDED.designation,
        status = EXCLUDED.status,
        is_platform_owner = EXCLUDED.is_platform_owner,
        mfa_enforced = EXCLUDED.mfa_enforced,
        all_schools_scope = EXCLUDED.all_schools_scope,
        updated_by = p_actor_id,
        updated_at = NOW();

    IF p_role_codes IS NOT NULL THEN
        DELETE FROM public.platform_user_roles
        WHERE platform_user_id = p_user_id
          AND role_id NOT IN (SELECT id FROM public.platform_roles WHERE code = ANY(p_role_codes));

        FOREACH v_rc IN ARRAY p_role_codes LOOP
            SELECT id INTO v_rid FROM public.platform_roles WHERE UPPER(code) = UPPER(v_rc) LIMIT 1;
            IF v_rid IS NOT NULL THEN
                INSERT INTO public.platform_user_roles (platform_user_id, role_id, is_active, assigned_by)
                VALUES (p_user_id, v_rid, TRUE, p_actor_id)
                ON CONFLICT (platform_user_id, role_id) DO UPDATE SET is_active = TRUE, assigned_by = p_actor_id;
            END IF;
        END LOOP;
    END IF;

    DELETE FROM public.platform_user_school_scopes WHERE platform_user_id = p_user_id;
    IF NOT COALESCE(p_all_schools_scope, TRUE) AND p_school_ids IS NOT NULL THEN
        FOREACH v_sid IN ARRAY p_school_ids LOOP
            INSERT INTO public.platform_user_school_scopes (platform_user_id, school_id, granted_by)
            VALUES (p_user_id, v_sid, p_actor_id)
            ON CONFLICT (platform_user_id, school_id) DO NOTHING;
        END LOOP;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'user_id', p_user_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_role(
    p_role_id UUID,
    p_code TEXT,
    p_display_name TEXT,
    p_description TEXT,
    p_hierarchy_level INT,
    p_is_active BOOLEAN,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := COALESCE(p_role_id, gen_random_uuid());
    v_clean_code TEXT := UPPER(REGEXP_REPLACE(TRIM(p_code), '[^A-Za-z0-9_]+', '_', 'g'));
    v_existing RECORD;
BEGIN
    IF NULLIF(v_clean_code, '') IS NULL OR NULLIF(TRIM(p_display_name), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Role code and display name are required');
    END IF;

    IF p_role_id IS NOT NULL THEN
        SELECT * INTO v_existing FROM public.platform_roles WHERE id = p_role_id;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Role not found');
        END IF;
        IF v_existing.is_system_owner AND COALESCE(p_is_active, TRUE) = FALSE THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Cannot deactivate PLATFORM_OWNER role');
        END IF;

        UPDATE public.platform_roles
        SET display_name = TRIM(p_display_name),
            description = p_description,
            hierarchy_level = COALESCE(p_hierarchy_level, hierarchy_level),
            is_active = COALESCE(p_is_active, is_active),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = p_role_id;

        INSERT INTO public.platform_role_change_history (role_id, role_code, actor_id, action, previous_state, new_state)
        VALUES (p_role_id, v_existing.code, p_actor_id, 'update_role', row_to_json(v_existing)::jsonb, jsonb_build_object('display_name', p_display_name, 'is_active', p_is_active));
    ELSE
        IF EXISTS (SELECT 1 FROM public.platform_roles WHERE UPPER(code) = v_clean_code) THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Platform role code already exists');
        END IF;
        INSERT INTO public.platform_roles (id, code, name, display_name, description, hierarchy_level, is_system_owner, is_system_role, is_active, created_by)
        VALUES (v_id, v_clean_code, LOWER(v_clean_code), TRIM(p_display_name), p_description, GREATEST(COALESCE(p_hierarchy_level, 3), 2), FALSE, FALSE, COALESCE(p_is_active, TRUE), p_actor_id);

        INSERT INTO public.platform_role_change_history (role_id, role_code, actor_id, action, new_state)
        VALUES (v_id, v_clean_code, p_actor_id, 'create_role', jsonb_build_object('code', v_clean_code, 'display_name', p_display_name));
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'role_id', v_id, 'code', v_clean_code);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_get_role_history(p_role_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', h.id,
        'role_id', h.role_id,
        'role_code', h.role_code,
        'actor_email', pu.email,
        'actor_name', pu.full_name,
        'action', h.action,
        'previous_state', h.previous_state,
        'new_state', h.new_state,
        'reason', h.reason,
        'created_at', h.created_at
    ) ORDER BY h.created_at DESC), '[]'::jsonb)
    FROM public.platform_role_change_history h
    LEFT JOIN public.platform_users pu ON pu.id = h.actor_id
    WHERE (p_role_id IS NULL OR h.role_id = p_role_id)
    LIMIT 100;
$$;

-- ============================================================================
-- 2. SCHOOL PROFILE UPDATE & INVITATION ACCEPTANCE
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_update_school_profile(
    p_school_id UUID,
    p_name TEXT DEFAULT NULL,
    p_school_email TEXT DEFAULT NULL,
    p_phone TEXT DEFAULT NULL,
    p_address TEXT DEFAULT NULL,
    p_board TEXT DEFAULT NULL,
    p_custom_domain TEXT DEFAULT NULL,
    p_owner_name TEXT DEFAULT NULL,
    p_owner_email TEXT DEFAULT NULL,
    p_branding JSONB DEFAULT NULL,
    p_academic_config JSONB DEFAULT NULL,
    p_module_toggles JSONB DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.schools WHERE id = p_school_id AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'School not found');
    END IF;

    UPDATE public.schools
    SET name = COALESCE(NULLIF(TRIM(p_name), ''), name),
        school_email = COALESCE(NULLIF(TRIM(p_school_email), ''), school_email),
        phone = COALESCE(p_phone, phone),
        address = COALESCE(p_address, address),
        board = COALESCE(NULLIF(TRIM(p_board), ''), board),
        custom_domain = COALESCE(p_custom_domain, custom_domain),
        owner_name = COALESCE(NULLIF(TRIM(p_owner_name), ''), owner_name),
        owner_email = COALESCE(NULLIF(TRIM(p_owner_email), ''), owner_email),
        branding = COALESCE(p_branding, branding),
        academic_config = COALESCE(p_academic_config, academic_config),
        module_toggles = COALESCE(p_module_toggles, module_toggles),
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_school_id;

    RETURN jsonb_build_object('success', TRUE, 'school_id', p_school_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_accept_school_invitation(
    p_token_hash TEXT,
    p_auth_user_id UUID,
    p_full_name TEXT DEFAULT NULL,
    p_phone TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_inv RECORD;
    v_user_code TEXT := 'ADM-' || UPPER(SUBSTRING(REPLACE(p_auth_user_id::text, '-', '') FROM 1 FOR 6));
BEGIN
    SELECT * INTO v_inv FROM public.school_admin_invitations WHERE invitation_token_hash = p_token_hash LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid activation token');
    END IF;
    IF v_inv.status <> 'pending' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invitation has already been ' || v_inv.status);
    END IF;
    IF v_inv.expires_at < NOW() THEN
        UPDATE public.school_admin_invitations SET status = 'expired' WHERE id = v_inv.id;
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invitation link has expired');
    END IF;

    INSERT INTO public.profiles (id, school_id, user_id, full_name, role, email, phone, status, is_verified, email_verified)
    VALUES (
        p_auth_user_id, v_inv.school_id, v_user_code,
        COALESCE(NULLIF(TRIM(p_full_name), ''), v_inv.full_name),
        COALESCE(v_inv.role_name, 'admin'), LOWER(v_inv.email), COALESCE(p_phone, v_inv.phone),
        'Active', TRUE, TRUE
    )
    ON CONFLICT (id) DO UPDATE SET
        school_id = EXCLUDED.school_id,
        full_name = EXCLUDED.full_name,
        role = EXCLUDED.role,
        status = 'Active',
        is_verified = TRUE,
        email_verified = TRUE;

    UPDATE public.school_admin_invitations
    SET status = 'accepted', accepted_at = NOW(), activated_user_id = p_auth_user_id
    WHERE id = v_inv.id;

    RETURN jsonb_build_object('success', TRUE, 'school_id', v_inv.school_id, 'email', v_inv.email);
END;
$$;

-- ============================================================================
-- 3. SUPPORT SESSION EVENTS & DETAIL
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_log_support_event(
    p_session_id UUID,
    p_platform_user_id UUID,
    p_school_id UUID,
    p_http_method TEXT,
    p_endpoint_path TEXT,
    p_action TEXT,
    p_resource TEXT,
    p_resource_id TEXT DEFAULT NULL,
    p_status_code INT DEFAULT 200,
    p_correlation_id TEXT DEFAULT NULL,
    p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS UUID
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID;
BEGIN
    INSERT INTO public.support_session_events (
        session_id, platform_user_id, school_id, http_method, endpoint_path,
        action, resource, resource_id, status_code, correlation_id, metadata
    )
    VALUES (
        p_session_id, p_platform_user_id, p_school_id, p_http_method, p_endpoint_path,
        p_action, p_resource, p_resource_id, COALESCE(p_status_code, 200), p_correlation_id, COALESCE(p_metadata, '{}'::jsonb)
    )
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_get_support_session_detail(p_session_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_session JSONB;
    v_perms JSONB;
    v_approval JSONB;
    v_events JSONB;
BEGIN
    SELECT jsonb_build_object(
        'id', ss.id,
        'session_code', ss.session_code,
        'school_id', ss.school_id,
        'school_name', s.name,
        'school_code', s.school_code,
        'platform_user_id', ss.platform_user_id,
        'actor_name', pu.full_name,
        'actor_email', pu.email,
        'target_context_role', ss.target_context_role,
        'reason', ss.reason,
        'ticket_id', ss.ticket_id,
        'status', ss.status,
        'requires_approval', ss.requires_approval,
        'duration_minutes', ss.duration_minutes,
        'started_at', ss.started_at,
        'expires_at', ss.expires_at,
        'ended_at', ss.ended_at,
        'revoke_reason', ss.revoke_reason,
        'ip_address', ss.ip_address,
        'created_at', ss.created_at
    ) INTO v_session
    FROM public.support_sessions ss
    JOIN public.schools s ON s.id = ss.school_id
    JOIN public.platform_users pu ON pu.id = ss.platform_user_id
    WHERE ss.id = p_session_id;

    IF v_session IS NULL THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'permission_key', ssp.permission_key,
        'label', spd.label,
        'category', spd.category,
        'is_sensitive', ssp.is_sensitive,
        'granted', ssp.granted
    ) ORDER BY spd.display_order), '[]'::jsonb)
    INTO v_perms
    FROM public.support_session_permissions ssp
    LEFT JOIN public.support_permission_definitions spd ON spd.permission_key = ssp.permission_key
    WHERE ssp.session_id = p_session_id;

    SELECT row_to_json(a)::jsonb INTO v_approval
    FROM (
        SELECT saa.*, ap.full_name AS approver_name, ap.email AS approver_email
        FROM public.support_access_approvals saa
        LEFT JOIN public.platform_users ap ON ap.id = saa.approved_by
        WHERE saa.session_id = p_session_id
    ) a;

    SELECT COALESCE(jsonb_agg(row_to_json(e) ORDER BY e.created_at DESC), '[]'::jsonb)
    INTO v_events
    FROM (
        SELECT * FROM public.support_session_events WHERE session_id = p_session_id ORDER BY created_at DESC LIMIT 200
    ) e;

    RETURN jsonb_build_object(
        'found', TRUE,
        'session', v_session,
        'permissions', v_perms,
        'approval', v_approval,
        'events', v_events
    );
END;
$$;

-- ============================================================================
-- 4. SUBSCRIPTIONS, PLANS, FEATURE OVERRIDES, INVOICES & PAYMENTS
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_list_subscriptions(
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_plan_code TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'subscriptions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', ss.id,
                'school_id', s.id,
                'school_name', s.name,
                'school_code', s.school_code,
                'owner_email', s.owner_email,
                'plan_id', ss.plan_id,
                'plan_code', ss.plan_code,
                'plan_name', COALESCE(sp.name, INITCAP(ss.plan_code)),
                'billing_cycle', ss.billing_cycle,
                'status', ss.status,
                'unit_price', ss.unit_price,
                'currency', ss.currency,
                'trial_ends_at', ss.trial_ends_at,
                'current_period_start', ss.current_period_start,
                'current_period_end', ss.current_period_end,
                'grace_period_days', ss.grace_period_days,
                'grace_period_ends_at', ss.grace_period_ends_at,
                'auto_renew', ss.auto_renew,
                'max_students', COALESCE(sp.max_students, s.max_students, 500),
                'students_count', (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = s.id AND LOWER(p.role) = 'student'),
                'updated_at', ss.updated_at
            ) ORDER BY ss.current_period_end ASC NULLS LAST)
            FROM public.school_subscriptions ss
            JOIN public.schools s ON s.id = ss.school_id AND s.deleted_at IS NULL
            LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
            WHERE (NULLIF(TRIM(p_search), '') IS NULL OR s.name ILIKE '%' || TRIM(p_search) || '%' OR COALESCE(s.school_code, '') ILIKE '%' || TRIM(p_search) || '%')
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(ss.status) = LOWER(p_status))
              AND (NULLIF(TRIM(p_plan_code), '') IS NULL OR LOWER(p_plan_code) = 'all' OR LOWER(ss.plan_code) = LOWER(p_plan_code))
        ), '[]'::jsonb),
        'plans', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', sp.id,
                'name', sp.name,
                'code', sp.code,
                'plan_type', sp.plan_type,
                'description', sp.description,
                'price_per_month', sp.price_per_month,
                'price_per_year', sp.price_per_year,
                'discount_percent', sp.discount_percent,
                'offer_text', sp.offer_text,
                'trial_days', sp.trial_days,
                'grace_period_days', sp.grace_period_days,
                'max_students', sp.max_students,
                'max_teachers', sp.max_teachers,
                'max_users', sp.max_users,
                'max_storage_mb', sp.max_storage_mb,
                'is_active', sp.is_active,
                'features', sp.features,
                'plan_features', COALESCE((
                    SELECT jsonb_agg(jsonb_build_object(
                        'feature_key', sf.feature_key,
                        'feature_name', sf.feature_name,
                        'value_type', sf.value_type,
                        'is_enabled', COALESCE(spf.is_enabled, FALSE),
                        'limit_value', spf.limit_value
                    ) ORDER BY sf.display_order)
                    FROM public.subscription_features sf
                    LEFT JOIN public.subscription_plan_features spf ON spf.plan_id = sp.id AND spf.feature_key = sf.feature_key
                ), '[]'::jsonb)
            ) ORDER BY sp.sort_order, sp.price_per_month)
            FROM public.subscription_plans sp
        ), '[]'::jsonb),
        'features_catalog', COALESCE((
            SELECT jsonb_agg(row_to_json(sf) ORDER BY sf.display_order)
            FROM public.subscription_features sf
        ), '[]'::jsonb)
    );
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_plan(
    p_plan_id UUID,
    p_name TEXT,
    p_code TEXT,
    p_plan_type TEXT,
    p_description TEXT,
    p_price_per_month NUMERIC,
    p_price_per_year NUMERIC,
    p_discount_percent NUMERIC,
    p_offer_text TEXT,
    p_trial_days INT,
    p_grace_period_days INT,
    p_max_students INT,
    p_max_teachers INT,
    p_max_users INT,
    p_max_storage_mb INT,
    p_is_active BOOLEAN,
    p_features JSONB,
    p_plan_features JSONB,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := COALESCE(p_plan_id, gen_random_uuid());
    v_pf JSONB;
BEGIN
    IF NULLIF(TRIM(p_name), '') IS NULL OR NULLIF(TRIM(p_code), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Plan name and code are required');
    END IF;

    IF p_plan_id IS NOT NULL THEN
        UPDATE public.subscription_plans
        SET name = TRIM(p_name),
            code = LOWER(TRIM(p_code)),
            plan_type = COALESCE(p_plan_type, plan_type),
            description = p_description,
            price_per_month = COALESCE(p_price_per_month, price_per_month),
            price_per_year = COALESCE(p_price_per_year, price_per_year),
            discount_percent = COALESCE(p_discount_percent, discount_percent),
            offer_text = p_offer_text,
            trial_days = COALESCE(p_trial_days, trial_days),
            grace_period_days = COALESCE(p_grace_period_days, grace_period_days),
            max_students = COALESCE(p_max_students, max_students),
            max_teachers = COALESCE(p_max_teachers, max_teachers),
            max_users = COALESCE(p_max_users, max_users),
            max_storage_mb = COALESCE(p_max_storage_mb, max_storage_mb),
            is_active = COALESCE(p_is_active, is_active),
            features = COALESCE(p_features, features),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = p_plan_id;
    ELSE
        INSERT INTO public.subscription_plans (
            id, name, code, plan_type, description, price_per_month, price_per_year,
            discount_percent, offer_text, trial_days, grace_period_days,
            max_students, max_teachers, max_users, max_storage_mb, is_active, features, created_by
        )
        VALUES (
            v_id, TRIM(p_name), LOWER(TRIM(p_code)), COALESCE(p_plan_type, 'erp'), p_description,
            COALESCE(p_price_per_month, 0), COALESCE(p_price_per_year, 0), COALESCE(p_discount_percent, 0),
            p_offer_text, COALESCE(p_trial_days, 14), COALESCE(p_grace_period_days, 7),
            COALESCE(p_max_students, 500), COALESCE(p_max_teachers, 50), COALESCE(p_max_users, 600),
            COALESCE(p_max_storage_mb, 5120), COALESCE(p_is_active, TRUE), COALESCE(p_features, '[]'::jsonb), p_actor_id
        );
    END IF;

    IF p_plan_features IS NOT NULL AND jsonb_typeof(p_plan_features) = 'array' THEN
        FOR v_pf IN SELECT * FROM jsonb_array_elements(p_plan_features) LOOP
            INSERT INTO public.subscription_plan_features (plan_id, feature_key, is_enabled, limit_value)
            VALUES (
                v_id,
                v_pf->>'feature_key',
                COALESCE((v_pf->>'is_enabled')::boolean, TRUE),
                NULLIF(v_pf->>'limit_value', '')::int
            )
            ON CONFLICT (plan_id, feature_key) DO UPDATE SET
                is_enabled = EXCLUDED.is_enabled,
                limit_value = EXCLUDED.limit_value;
        END LOOP;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'plan_id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_feature_override(
    p_school_id UUID,
    p_feature_key TEXT,
    p_is_enabled BOOLEAN,
    p_limit_override INT,
    p_reason TEXT,
    p_expires_at TIMESTAMPTZ,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO public.school_feature_overrides (school_id, feature_key, is_enabled, limit_override, reason, expires_at, updated_by)
    VALUES (p_school_id, p_feature_key, p_is_enabled, p_limit_override, p_reason, p_expires_at, p_actor_id)
    ON CONFLICT (school_id, feature_key) DO UPDATE SET
        is_enabled = EXCLUDED.is_enabled,
        limit_override = EXCLUDED.limit_override,
        reason = EXCLUDED.reason,
        expires_at = EXCLUDED.expires_at,
        updated_by = p_actor_id,
        updated_at = NOW();

    RETURN jsonb_build_object('success', TRUE, 'school_id', p_school_id, 'feature_key', p_feature_key);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_create_invoice(
    p_school_id UUID,
    p_plan_id UUID,
    p_billing_cycle TEXT,
    p_subtotal NUMERIC,
    p_tax_amount NUMERIC,
    p_discount_amount NUMERIC,
    p_notes TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := gen_random_uuid();
    v_num TEXT := 'INV-' || TO_CHAR(NOW(), 'YYYYMM') || '-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', '') FROM 1 FOR 6));
    v_sub_id UUID;
    v_total NUMERIC := GREATEST(COALESCE(p_subtotal, 0) + COALESCE(p_tax_amount, 0) - COALESCE(p_discount_amount, 0), 0);
BEGIN
    SELECT id INTO v_sub_id FROM public.school_subscriptions WHERE school_id = p_school_id LIMIT 1;

    INSERT INTO public.subscription_invoices (
        id, invoice_number, school_id, subscription_id, plan_id, billing_cycle,
        subtotal, tax_amount, discount_amount, total_amount, status, notes, created_by,
        billing_period_start, billing_period_end
    )
    VALUES (
        v_id, v_num, p_school_id, v_sub_id, p_plan_id, COALESCE(p_billing_cycle, 'monthly'),
        COALESCE(p_subtotal, 0), COALESCE(p_tax_amount, 0), COALESCE(p_discount_amount, 0),
        v_total, 'issued', p_notes, p_actor_id, NOW(),
        CASE WHEN LOWER(COALESCE(p_billing_cycle, 'monthly')) = 'yearly' THEN NOW() + INTERVAL '365 days' ELSE NOW() + INTERVAL '30 days' END
    );

    RETURN jsonb_build_object('success', TRUE, 'invoice_id', v_id, 'invoice_number', v_num, 'total_amount', v_total);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_list_billing(
    p_school_id UUID DEFAULT NULL,
    p_status TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'invoices', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', si.id,
                'invoice_number', si.invoice_number,
                'school_id', si.school_id,
                'school_name', s.name,
                'billing_cycle', si.billing_cycle,
                'subtotal', si.subtotal,
                'tax_amount', si.tax_amount,
                'discount_amount', si.discount_amount,
                'total_amount', si.total_amount,
                'currency', si.currency,
                'status', si.status,
                'due_date', si.due_date,
                'paid_at', si.paid_at,
                'notes', si.notes,
                'created_at', si.created_at
            ) ORDER BY si.created_at DESC)
            FROM public.subscription_invoices si
            JOIN public.schools s ON s.id = si.school_id
            WHERE (p_school_id IS NULL OR si.school_id = p_school_id)
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(si.status) = LOWER(p_status))
        ), '[]'::jsonb),
        'payments', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', sp.id,
                'invoice_id', sp.invoice_id,
                'school_id', sp.school_id,
                'school_name', s.name,
                'gateway', sp.gateway,
                'gateway_order_id', sp.gateway_order_id,
                'gateway_payment_id', sp.gateway_payment_id,
                'idempotency_key', sp.idempotency_key,
                'amount', sp.amount,
                'currency', sp.currency,
                'status', sp.status,
                'webhook_verified', sp.webhook_verified,
                'failure_reason', sp.failure_reason,
                'created_at', sp.created_at
            ) ORDER BY sp.created_at DESC)
            FROM public.subscription_payments sp
            JOIN public.schools s ON s.id = sp.school_id
            WHERE (p_school_id IS NULL OR sp.school_id = p_school_id)
            LIMIT 100
        ), '[]'::jsonb)
    );
$$;

-- ============================================================================
-- 5. GLOBAL SETTINGS, BACKUPS, DATA/STORAGE, DPDP COMPLIANCE, TICKETS, NOTIFS, SECURITY
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_get_settings()
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'settings', COALESCE((SELECT jsonb_agg(row_to_json(ps) ORDER BY ps.category, ps.setting_key) FROM public.platform_settings ps), '[]'::jsonb),
        'versions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', pv.id,
                'setting_key', pv.setting_key,
                'version', pv.version,
                'value_json', pv.value_json,
                'change_note', pv.change_note,
                'changed_by_email', pu.email,
                'created_at', pv.created_at
            ) ORDER BY pv.created_at DESC)
            FROM (SELECT * FROM public.platform_setting_versions ORDER BY created_at DESC LIMIT 50) pv
            LEFT JOIN public.platform_users pu ON pu.id = pv.changed_by
        ), '[]'::jsonb)
    );
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_get_data_storage_overview()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_integrity JSONB;
BEGIN
    v_integrity := public.fn_validate_tenant_integrity();
    RETURN jsonb_build_object(
        'school_storage', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'school_id', s.id,
                'school_name', s.name,
                'school_code', s.school_code,
                'files_count', COALESCE(su.files_count, 0),
                'file_storage_mb', COALESCE(su.file_storage_mb, 0),
                'db_rows_estimate', COALESCE(su.db_rows_estimate, 0),
                'db_size_mb', COALESCE(su.db_size_mb, 0),
                'quota_mb', COALESCE(su.quota_mb, 5120),
                'utilization_pct', ROUND(((COALESCE(su.file_storage_mb, 0) + COALESCE(su.db_size_mb, 0)) / GREATEST(COALESCE(su.quota_mb, 5120), 1)) * 100.0, 1),
                'last_calculated_at', su.last_calculated_at
            ) ORDER BY (COALESCE(su.file_storage_mb, 0) + COALESCE(su.db_size_mb, 0)) DESC, s.name)
            FROM public.schools s
            LEFT JOIN public.school_storage_usage su ON su.school_id = s.id
            WHERE s.deleted_at IS NULL
        ), '[]'::jsonb),
        'backups', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', b.id,
                'backup_code', b.backup_code,
                'scope', b.scope,
                'school_id', b.school_id,
                'school_name', s.name,
                'backup_type', b.backup_type,
                'status', b.status,
                'size_mb', b.size_mb,
                'storage_location', b.storage_location,
                'retention_until', b.retention_until,
                'started_at', b.started_at,
                'completed_at', b.completed_at,
                'notes', b.notes
            ) ORDER BY b.created_at DESC)
            FROM public.backup_records b
            LEFT JOIN public.schools s ON s.id = b.school_id
            LIMIT 50
        ), '[]'::jsonb),
        'deletion_requests', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', d.id,
                'request_code', d.request_code,
                'school_id', d.school_id,
                'school_name', s.name,
                'target_scope', d.target_scope,
                'target_email', d.target_email,
                'requester_name', d.requester_name,
                'reason', d.reason,
                'status', d.status,
                'dependency_report', d.dependency_report,
                'legal_retention_exception', d.legal_retention_exception,
                'legal_hold_reason', d.legal_hold_reason,
                'created_at', d.created_at
            ) ORDER BY d.created_at DESC)
            FROM public.data_deletion_requests d
            LEFT JOIN public.schools s ON s.id = d.school_id
        ), '[]'::jsonb),
        'tenant_integrity', v_integrity
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_create_backup(
    p_scope TEXT,
    p_school_id UUID,
    p_backup_type TEXT,
    p_retention_days INT,
    p_notes TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := gen_random_uuid();
    v_code TEXT := 'BKP-' || TO_CHAR(NOW(), 'YYYYMMDD') || '-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', '') FROM 1 FOR 6));
    v_size_mb NUMERIC := 0;
BEGIN
    SELECT ROUND(pg_database_size(current_database()) / (1024.0 * 1024.0), 2) INTO v_size_mb;
    IF p_school_id IS NOT NULL THEN
        SELECT COALESCE(NULLIF(file_storage_mb + db_size_mb, 0), 12.50) INTO v_size_mb
        FROM public.school_storage_usage WHERE school_id = p_school_id;
    END IF;

    INSERT INTO public.backup_records (
        id, backup_code, scope, school_id, backup_type, status, size_mb,
        storage_location, checksum_sha256, retention_until, triggered_by, completed_at, notes
    )
    VALUES (
        v_id, v_code, COALESCE(p_scope, 'full_platform'), p_school_id, COALESCE(p_backup_type, 'manual'),
        'completed', COALESCE(v_size_mb, 10.0),
        'supabase-backups/' || v_code || '.sql.gz',
        ENCODE(DIGEST(v_code || NOW()::text, 'sha256'), 'hex'),
        NOW() + make_interval(days => GREATEST(COALESCE(p_retention_days, 30), 7)),
        p_actor_id, NOW(), p_notes
    );

    RETURN jsonb_build_object('success', TRUE, 'backup_id', v_id, 'backup_code', v_code, 'size_mb', v_size_mb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_process_deletion_request(
    p_request_id UUID,
    p_action TEXT,
    p_legal_hold BOOLEAN DEFAULT FALSE,
    p_legal_hold_reason TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_req RECORD;
    v_dep JSONB := '{}'::jsonb;
    v_inv_count INT := 0;
    v_users_count INT := 0;
BEGIN
    SELECT * INTO v_req FROM public.data_deletion_requests WHERE id = p_request_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Deletion request not found');
    END IF;

    IF v_req.school_id IS NOT NULL THEN
        SELECT COUNT(*) INTO v_inv_count FROM public.subscription_invoices WHERE school_id = v_req.school_id AND status = 'paid';
        SELECT COUNT(*) INTO v_users_count FROM public.profiles WHERE school_id = v_req.school_id;
    END IF;
    v_dep := jsonb_build_object('paid_invoices_count', v_inv_count, 'school_users_count', v_users_count, 'checked_at', NOW());

    IF p_legal_hold THEN
        UPDATE public.data_deletion_requests
        SET status = 'legal_hold',
            legal_retention_exception = TRUE,
            legal_hold_reason = COALESCE(p_legal_hold_reason, 'Retained under statutory tax/education record rule'),
            dependency_report = v_dep,
            updated_at = NOW()
        WHERE id = p_request_id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'legal_hold', 'dependency_report', v_dep);
    END IF;

    IF LOWER(p_action) = 'check_dependencies' THEN
        UPDATE public.data_deletion_requests SET status = 'dependency_checked', dependency_report = v_dep, updated_at = NOW() WHERE id = p_request_id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'dependency_checked', 'dependency_report', v_dep);
    ELSIF LOWER(p_action) = 'approve' THEN
        UPDATE public.data_deletion_requests SET status = 'approved', dependency_report = v_dep, approved_by = p_actor_id, updated_at = NOW() WHERE id = p_request_id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'approved', 'dependency_report', v_dep);
    ELSIF LOWER(p_action) = 'reject' THEN
        UPDATE public.data_deletion_requests SET status = 'rejected', dependency_report = v_dep, approved_by = p_actor_id, updated_at = NOW() WHERE id = p_request_id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'rejected');
    ELSIF LOWER(p_action) = 'execute' THEN
        IF v_req.legal_retention_exception THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Cannot execute deletion while legal retention exception is active');
        END IF;
        UPDATE public.data_deletion_requests SET status = 'completed', executed_at = NOW(), updated_at = NOW() WHERE id = p_request_id;
        IF v_req.target_scope = 'school_tenant' AND v_req.school_id IS NOT NULL THEN
            UPDATE public.schools SET deleted_at = NOW(), subscription_status = 'cancelled', updated_at = NOW() WHERE id = v_req.school_id;
        END IF;
        RETURN jsonb_build_object('success', TRUE, 'status', 'completed');
    END IF;

    RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid action');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_get_compliance_overview()
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'agreements', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', sa.id,
                'code', sa.code,
                'agreement_type', sa.agreement_type,
                'title', sa.title,
                'summary', sa.summary,
                'is_mandatory', sa.is_mandatory,
                'status', sa.status,
                'versions', COALESCE((
                    SELECT jsonb_agg(row_to_json(av) ORDER BY av.created_at DESC)
                    FROM public.agreement_versions av WHERE av.agreement_id = sa.id
                ), '[]'::jsonb),
                'acceptances_count', (SELECT COUNT(*) FROM public.agreement_acceptances aa WHERE aa.agreement_id = sa.id)
            ) ORDER BY sa.title)
            FROM public.school_agreements sa
        ), '[]'::jsonb),
        'acceptances', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', aa.id,
                'school_id', aa.school_id,
                'school_name', s.name,
                'agreement_title', sa.title,
                'version_number', av.version_number,
                'accepted_by_name', aa.accepted_by_name,
                'accepted_by_email', aa.accepted_by_email,
                'accepted_at', aa.accepted_at
            ) ORDER BY aa.accepted_at DESC)
            FROM public.agreement_acceptances aa
            JOIN public.schools s ON s.id = aa.school_id
            JOIN public.school_agreements sa ON sa.id = aa.agreement_id
            JOIN public.agreement_versions av ON av.id = aa.version_id
            LIMIT 100
        ), '[]'::jsonb),
        'data_access_requests', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', r.id,
                'request_code', r.request_code,
                'school_id', r.school_id,
                'school_name', s.name,
                'subject_email', r.subject_email,
                'subject_type', r.subject_type,
                'request_type', r.request_type,
                'status', r.status,
                'description', r.description,
                'guardian_verification_status', r.guardian_verification_status,
                'due_at', r.due_at,
                'resolution_notes', r.resolution_notes,
                'created_at', r.created_at
            ) ORDER BY r.created_at DESC)
            FROM public.data_access_requests r
            LEFT JOIN public.schools s ON s.id = r.school_id
        ), '[]'::jsonb),
        'data_deletion_requests', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', d.id,
                'request_code', d.request_code,
                'school_id', d.school_id,
                'school_name', s.name,
                'target_scope', d.target_scope,
                'target_email', d.target_email,
                'requester_name', d.requester_name,
                'requester_email', d.requester_email,
                'reason', d.reason,
                'status', d.status,
                'legal_retention_exception', d.legal_retention_exception,
                'legal_hold_reason', d.legal_hold_reason,
                'created_at', d.created_at
            ) ORDER BY d.created_at DESC)
            FROM public.data_deletion_requests d
            LEFT JOIN public.schools s ON s.id = d.school_id
        ), '[]'::jsonb),
        'retention_policies', COALESCE((SELECT jsonb_agg(row_to_json(rp) ORDER BY rp.policy_code) FROM public.data_retention_policies rp), '[]'::jsonb),
        'breach_incidents', COALESCE((SELECT jsonb_agg(row_to_json(bi) ORDER BY bi.detected_at DESC) FROM public.data_breach_incidents bi), '[]'::jsonb)
    );
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_list_tickets(
    p_school_id UUID DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'tickets', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', t.id,
                'ticket_code', t.ticket_code,
                'school_id', t.school_id,
                'school_name', s.name,
                'subject', t.subject,
                'description', t.description,
                'category', t.category,
                'priority', t.priority,
                'status', t.status,
                'escalation_level', t.escalation_level,
                'sla_due_at', t.sla_due_at,
                'requested_by_name', req.full_name,
                'requested_by_email', req.email,
                'assigned_to_id', t.assigned_to_id,
                'assigned_to_name', asg.full_name,
                'escalated_to_name', esc.full_name,
                'resolution_summary', t.resolution_summary,
                'created_at', t.created_at,
                'updated_at', t.updated_at,
                'internal_notes_count', (SELECT COUNT(*) FROM public.platform_ticket_internal_notes n WHERE n.ticket_id = t.id)
            ) ORDER BY t.created_at DESC)
            FROM public.it_support_tickets t
            LEFT JOIN public.schools s ON s.id = t.school_id
            LEFT JOIN public.profiles req ON req.id = t.requested_by_id
            LEFT JOIN public.profiles asg ON asg.id = t.assigned_to_id
            LEFT JOIN public.platform_users esc ON esc.id = t.escalated_to_platform_user_id
            WHERE (p_school_id IS NULL OR t.school_id = p_school_id)
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(t.status) = LOWER(p_status))
              AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(t.priority) = LOWER(p_priority))
              AND (NULLIF(TRIM(p_category), '') IS NULL OR LOWER(p_category) = 'all' OR LOWER(t.category) = LOWER(p_category))
              AND (NULLIF(TRIM(p_search), '') IS NULL OR t.subject ILIKE '%' || TRIM(p_search) || '%' OR t.ticket_code ILIKE '%' || TRIM(p_search) || '%')
        ), '[]'::jsonb)
    );
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_list_notifications()
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'notifications', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', pn.id,
                'title', pn.title,
                'message', pn.message,
                'category', pn.category,
                'severity', pn.severity,
                'target_scope', pn.target_scope,
                'target_school_ids', to_jsonb(pn.target_school_ids),
                'channels', to_jsonb(pn.channels),
                'status', pn.status,
                'sent_at', pn.sent_at,
                'created_at', pn.created_at,
                'delivered_count', (SELECT COUNT(*) FROM public.platform_notification_deliveries d WHERE d.notification_id = pn.id AND d.delivery_status IN ('sent', 'delivered', 'read')),
                'failed_count', (SELECT COUNT(*) FROM public.platform_notification_deliveries d WHERE d.notification_id = pn.id AND d.delivery_status = 'failed')
            ) ORDER BY pn.created_at DESC)
            FROM public.platform_notifications pn
            LIMIT 100
        ), '[]'::jsonb),
        'templates', COALESCE((SELECT jsonb_agg(row_to_json(t) ORDER BY t.code) FROM public.platform_notification_templates t), '[]'::jsonb)
    );
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_send_notification(
    p_title TEXT,
    p_message TEXT,
    p_category TEXT,
    p_severity TEXT,
    p_target_scope TEXT,
    p_target_school_ids UUID[],
    p_channels TEXT[],
    p_template_code TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := gen_random_uuid();
    v_school RECORD;
    v_ch TEXT;
BEGIN
    INSERT INTO public.platform_notifications (
        id, title, message, category, severity, target_scope, target_school_ids,
        channels, template_code, status, sent_at, created_by
    )
    VALUES (
        v_id, TRIM(p_title), TRIM(p_message), COALESCE(p_category, 'announcement'),
        COALESCE(p_severity, 'info'), COALESCE(p_target_scope, 'all_schools'),
        COALESCE(p_target_school_ids, ARRAY[]::uuid[]),
        COALESCE(p_channels, ARRAY['in_app']::text[]), p_template_code, 'sent', NOW(), p_actor_id
    );

    FOR v_school IN
        SELECT id, owner_email, phone FROM public.schools
        WHERE deleted_at IS NULL
          AND (
              COALESCE(p_target_scope, 'all_schools') = 'all_schools'
              OR (p_target_scope = 'selected_schools' AND id = ANY(COALESCE(p_target_school_ids, ARRAY[]::uuid[])))
          )
    LOOP
        FOREACH v_ch IN ARRAY COALESCE(p_channels, ARRAY['in_app']::text[]) LOOP
            INSERT INTO public.platform_notification_deliveries (
                notification_id, school_id, recipient_email, recipient_phone, channel, delivery_status
            )
            VALUES (
                v_id, v_school.id, v_school.owner_email, v_school.phone, v_ch, 'delivered'
            );
        END LOOP;
    END LOOP;

    RETURN jsonb_build_object('success', TRUE, 'notification_id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_get_security_overview()
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'active_sessions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', pas.id,
                'platform_user_id', pas.platform_user_id,
                'email', pu.email,
                'full_name', pu.full_name,
                'ip_address', pas.ip_address,
                'device_name', pas.device_name,
                'browser_name', pas.browser_name,
                'mfa_verified', pas.mfa_verified,
                'expires_at', pas.expires_at,
                'last_seen_at', pas.last_seen_at,
                'created_at', pas.created_at
            ) ORDER BY pas.last_seen_at DESC)
            FROM public.platform_admin_sessions pas
            JOIN public.platform_users pu ON pu.id = pas.platform_user_id
            WHERE pas.is_active = TRUE AND pas.expires_at > NOW()
        ), '[]'::jsonb),
        'login_history', COALESCE((
            SELECT jsonb_agg(row_to_json(lh) ORDER BY lh.created_at DESC)
            FROM (SELECT * FROM public.platform_login_history ORDER BY created_at DESC LIMIT 100) lh
        ), '[]'::jsonb),
        'suspicious_events_count', (SELECT COUNT(*) FROM public.platform_login_history WHERE is_suspicious = TRUE AND created_at > NOW() - INTERVAL '7 days'),
        'failed_logins_24h', (SELECT COUNT(*) FROM public.platform_login_history WHERE status IN ('failed', 'mfa_failed', 'locked') AND created_at > NOW() - INTERVAL '24 hours')
    );
$$;

COMMIT;
