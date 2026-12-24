-- ============================================================================
-- Migration 033: Fix Platform Compat Profile Zoom & Scrollbar Persistence + Sync
-- ============================================================================
-- Root Cause:
--   `fn_platform_compat_my_profile` omitted `preferred_zoom_scale` and
--   `preferred_hide_horizontal_scrollbar`, and `fn_platform_compat_update_my_profile`
--   silently dropped them on POST /platform/compat/admin-institutes/my-profile/preferences.
--   Additionally, updating `platform_users` did not sync matching `profiles` rows.
--
-- Fix:
--   1. Return `preferred_zoom_scale` and `preferred_hide_horizontal_scrollbar`
--      from `fn_platform_compat_my_profile`.
--   2. Safely parse and persist `preferred_zoom_scale` / `preferredZoomScale`
--      and `preferred_hide_horizontal_scrollbar` / `preferredHideHorizontalScrollbar`
--      in `fn_platform_compat_update_my_profile` using COALESCE so omitted or
--      null fields never reset existing per-user configuration.
--   3. Keep matching `public.profiles` rows (by id = p_user_id) in sync with
--      `public.platform_users` for explicitly provided appearance preferences.

BEGIN;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_my_profile(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_user RECORD;
    v_sessions JSONB;
    v_logs JSONB;
    v_docs JSONB;
    v_profile JSONB;
BEGIN
    SELECT * INTO v_user FROM public.platform_users WHERE id = p_user_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'User not found'); END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', s.id,
        'device_name', COALESCE(s.device_name, 'Web Browser'),
        'browser_name', COALESCE(s.browser_name, 'Chrome'),
        'ip_address', COALESCE(s.ip_address, '127.0.0.1'),
        'is_current', TRUE,
        'last_active_at', COALESCE(s.last_seen_at, s.created_at),
        'created_at', s.created_at
    ) ORDER BY s.created_at DESC), '[]'::jsonb)
    INTO v_sessions
    FROM public.platform_admin_sessions s
    WHERE s.platform_user_id = p_user_id AND s.revoked_at IS NULL AND s.expires_at > NOW();

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', l.id,
        'action', l.action,
        'resource', l.resource,
        'status', l.status,
        'ip_address', l.ip_address,
        'created_at', l.created_at
    ) ORDER BY l.created_at DESC), '[]'::jsonb)
    INTO v_logs
    FROM (SELECT * FROM public.platform_audit_logs WHERE actor_id = p_user_id ORDER BY created_at DESC LIMIT 20) l;

    SELECT COALESCE(jsonb_agg(row_to_json(d) ORDER BY d.created_at DESC), '[]'::jsonb)
    INTO v_docs
    FROM public.platform_user_documents d WHERE d.platform_user_id = p_user_id;

    v_profile := jsonb_build_object(
        'id', v_user.id,
        'email', v_user.email,
        'full_name', v_user.full_name,
        'phone', COALESCE(v_user.phone, ''),
        'avatar_url', v_user.avatar_url,
        'role', 'platform_owner',
        'department', COALESCE(v_user.department, 'Platform Administration'),
        'designation', COALESCE(v_user.designation, 'Platform Owner'),
        'bio', COALESCE(v_user.bio, ''),
        'date_of_birth', COALESCE(v_user.date_of_birth, '01/01/1990'),
        'gender', COALESCE(v_user.gender, 'Prefer not to say'),
        'blood_group', COALESCE(v_user.blood_group, 'O+'),
        'nationality', COALESCE(v_user.nationality, 'Indian'),
        'religion', COALESCE(v_user.religion, ''),
        'category', COALESCE(v_user.category, 'General'),
        'preferred_language', COALESCE(v_user.language, 'English (US)'),
        'timezone', COALESCE(v_user.timezone, '(GMT +05:30) Asia/Kolkata'),
        'preferred_theme', COALESCE(v_user.preferred_theme, 'Light'),
        'preferred_primary_color', COALESCE(v_user.preferred_primary_color, '#10B981'),
        'preferred_zoom_scale', COALESCE(v_user.preferred_zoom_scale, 1.00),
        'preferred_hide_horizontal_scrollbar', COALESCE(v_user.preferred_hide_horizontal_scrollbar, FALSE),
        'address', COALESCE(v_user.address, ''),
        'address_line1', COALESCE(v_user.address_line1, v_user.address, ''),
        'address_line2', COALESCE(v_user.address_line2, ''),
        'city', COALESCE(v_user.city, ''),
        'state', COALESCE(v_user.state, ''),
        'pincode', COALESCE(v_user.pincode, ''),
        'country', COALESCE(v_user.country, 'India'),
        'alternative_email', COALESCE(v_user.alternative_email, ''),
        'alternative_phone', COALESCE(v_user.alternative_phone, ''),
        'emergency_contact_name', COALESCE(v_user.emergency_contact_name, ''),
        'emergency_contact_relation', COALESCE(v_user.emergency_contact_relation, ''),
        'emergency_contact_phone', COALESCE(v_user.emergency_contact_phone, ''),
        'email_notifications', COALESCE(v_user.email_notifications, TRUE),
        'sms_alerts', COALESCE(v_user.sms_alerts, FALSE),
        'push_notifications', COALESCE(v_user.push_notifications, TRUE),
        'weekly_reports', COALESCE(v_user.weekly_reports, TRUE),
        'two_factor_enabled', COALESCE(v_user.mfa_enabled, FALSE),
        'has_2fa_secret', (v_user.mfa_secret_enc IS NOT NULL),
        'documents', v_docs
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'profile', v_profile,
        'sessions', v_sessions,
        'audit_logs', v_logs
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_update_my_profile(p_user_id uuid, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_full_name TEXT := NULLIF(COALESCE(p_payload->>'full_name', p_payload->>'fullName', ''), '');
    v_phone TEXT := COALESCE(p_payload->>'phone', NULL);
    v_avatar TEXT := NULLIF(COALESCE(p_payload->>'avatar_url', p_payload->>'avatarUrl', ''), '');
    v_bio TEXT := p_payload->>'bio';
    v_dob TEXT := COALESCE(p_payload->>'date_of_birth', p_payload->>'dateOfBirth');
    v_gender TEXT := p_payload->>'gender';
    v_blood TEXT := COALESCE(p_payload->>'blood_group', p_payload->>'bloodGroup');
    v_nat TEXT := p_payload->>'nationality';
    v_rel TEXT := p_payload->>'religion';
    v_cat TEXT := p_payload->>'category';
    v_lang TEXT := COALESCE(p_payload->>'preferred_language', p_payload->>'preferredLanguage', p_payload->>'language');
    v_tz TEXT := p_payload->>'timezone';
    v_theme TEXT := NULLIF(TRIM(COALESCE(p_payload->>'preferred_theme', p_payload->>'preferredTheme', '')), '');
    v_color TEXT := NULLIF(TRIM(COALESCE(p_payload->>'preferred_primary_color', p_payload->>'preferredPrimaryColor', '')), '');
    v_raw_zoom TEXT := NULLIF(TRIM(COALESCE(p_payload->>'preferred_zoom_scale', p_payload->>'preferredZoomScale', '')), '');
    v_zoom NUMERIC(4,2) := CASE
        WHEN v_raw_zoom IS NOT NULL AND v_raw_zoom ~ '^[0-9]+(\.[0-9]+)?$'
        THEN ROUND(LEAST(1.50, GREATEST(0.50, v_raw_zoom::NUMERIC)), 2)
        ELSE NULL
    END;
    v_raw_hide_hbar TEXT := LOWER(NULLIF(TRIM(COALESCE(p_payload->>'preferred_hide_horizontal_scrollbar', p_payload->>'preferredHideHorizontalScrollbar', '')), ''));
    v_hide_hbar BOOLEAN := CASE
        WHEN v_raw_hide_hbar IN ('true', '1', 'yes') THEN TRUE
        WHEN v_raw_hide_hbar IN ('false', '0', 'no') THEN FALSE
        ELSE NULL
    END;
    v_addr TEXT := p_payload->>'address';
    v_addr1 TEXT := COALESCE(p_payload->>'address_line1', p_payload->>'addressLine1');
    v_addr2 TEXT := COALESCE(p_payload->>'address_line2', p_payload->>'addressLine2');
    v_city TEXT := p_payload->>'city';
    v_state TEXT := p_payload->>'state';
    v_pin TEXT := p_payload->>'pincode';
    v_country TEXT := p_payload->>'country';
    v_alt_email TEXT := COALESCE(p_payload->>'alternative_email', p_payload->>'alternativeEmail');
    v_alt_phone TEXT := COALESCE(p_payload->>'alternative_phone', p_payload->>'alternativePhone');
    v_em_name TEXT := COALESCE(p_payload->>'emergency_contact_name', p_payload->>'emergencyContactName');
    v_em_rel TEXT := COALESCE(p_payload->>'emergency_contact_relation', p_payload->>'emergencyContactRelation');
    v_em_phone TEXT := COALESCE(p_payload->>'emergency_contact_phone', p_payload->>'emergencyContactPhone');
    v_em_notif BOOLEAN := COALESCE((p_payload->>'email_notifications')::BOOLEAN, (p_payload->>'emailNotifications')::BOOLEAN);
    v_sms BOOLEAN := COALESCE((p_payload->>'sms_alerts')::BOOLEAN, (p_payload->>'smsAlerts')::BOOLEAN);
    v_push BOOLEAN := COALESCE((p_payload->>'push_notifications')::BOOLEAN, (p_payload->>'pushNotifications')::BOOLEAN);
    v_weekly BOOLEAN := COALESCE((p_payload->>'weekly_reports')::BOOLEAN, (p_payload->>'weeklyReports')::BOOLEAN);
BEGIN
    UPDATE public.platform_users SET
        full_name = COALESCE(v_full_name, full_name),
        phone = COALESCE(v_phone, phone),
        avatar_url = COALESCE(v_avatar, avatar_url),
        bio = COALESCE(v_bio, bio),
        date_of_birth = COALESCE(v_dob, date_of_birth),
        gender = COALESCE(v_gender, gender),
        blood_group = COALESCE(v_blood, blood_group),
        nationality = COALESCE(v_nat, nationality),
        religion = COALESCE(v_rel, religion),
        category = COALESCE(v_cat, category),
        language = COALESCE(v_lang, language),
        timezone = COALESCE(v_tz, timezone),
        preferred_theme = COALESCE(v_theme, preferred_theme),
        preferred_primary_color = COALESCE(v_color, preferred_primary_color),
        preferred_zoom_scale = COALESCE(v_zoom, preferred_zoom_scale),
        preferred_hide_horizontal_scrollbar = COALESCE(v_hide_hbar, preferred_hide_horizontal_scrollbar),
        address = COALESCE(v_addr, address),
        address_line1 = COALESCE(v_addr1, address_line1),
        address_line2 = COALESCE(v_addr2, address_line2),
        city = COALESCE(v_city, city),
        state = COALESCE(v_state, state),
        pincode = COALESCE(v_pin, pincode),
        country = COALESCE(v_country, country),
        alternative_email = COALESCE(v_alt_email, alternative_email),
        alternative_phone = COALESCE(v_alt_phone, alternative_phone),
        emergency_contact_name = COALESCE(v_em_name, emergency_contact_name),
        emergency_contact_relation = COALESCE(v_em_rel, emergency_contact_relation),
        emergency_contact_phone = COALESCE(v_em_phone, emergency_contact_phone),
        email_notifications = COALESCE(v_em_notif, email_notifications),
        sms_alerts = COALESCE(v_sms, sms_alerts),
        push_notifications = COALESCE(v_push, push_notifications),
        weekly_reports = COALESCE(v_weekly, weekly_reports),
        updated_at = NOW()
    WHERE id = p_user_id;

    -- Keep matching public.profiles row in sync strictly for explicitly updated appearance fields
    IF v_theme IS NOT NULL OR v_color IS NOT NULL OR v_zoom IS NOT NULL OR v_hide_hbar IS NOT NULL THEN
        UPDATE public.profiles SET
            preferred_theme = COALESCE(v_theme, preferred_theme),
            preferred_primary_color = COALESCE(v_color, preferred_primary_color),
            preferred_zoom_scale = COALESCE(v_zoom, preferred_zoom_scale),
            preferred_hide_horizontal_scrollbar = COALESCE(v_hide_hbar, preferred_hide_horizontal_scrollbar),
            updated_at = NOW()
        WHERE id = p_user_id;
    END IF;

    RETURN public.fn_platform_compat_my_profile(p_user_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_update_profile(
    p_user_id uuid,
    p_full_name text DEFAULT NULL::text,
    p_phone text DEFAULT NULL::text,
    p_department text DEFAULT NULL::text,
    p_designation text DEFAULT NULL::text,
    p_bio text DEFAULT NULL::text,
    p_timezone text DEFAULT NULL::text,
    p_language text DEFAULT NULL::text,
    p_preferred_theme text DEFAULT NULL::text,
    p_preferred_primary_color text DEFAULT NULL::text,
    p_preferred_zoom_scale numeric DEFAULT NULL::numeric,
    p_preferred_hide_horizontal_scrollbar boolean DEFAULT NULL::boolean
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_theme TEXT := NULLIF(TRIM(p_preferred_theme), '');
    v_color TEXT := NULLIF(TRIM(p_preferred_primary_color), '');
    v_zoom NUMERIC(4,2) := CASE
        WHEN p_preferred_zoom_scale IS NULL THEN NULL
        ELSE ROUND(LEAST(1.50, GREATEST(0.50, p_preferred_zoom_scale))::numeric, 2)
    END;
BEGIN
    UPDATE public.platform_users
    SET full_name = COALESCE(NULLIF(TRIM(p_full_name), ''), full_name),
        phone = COALESCE(p_phone, phone),
        department = COALESCE(p_department, department),
        designation = COALESCE(p_designation, designation),
        bio = COALESCE(p_bio, bio),
        timezone = COALESCE(NULLIF(TRIM(p_timezone), ''), timezone),
        language = COALESCE(NULLIF(TRIM(p_language), ''), language),
        preferred_theme = COALESCE(v_theme, preferred_theme),
        preferred_primary_color = COALESCE(v_color, preferred_primary_color),
        preferred_zoom_scale = COALESCE(v_zoom, preferred_zoom_scale),
        preferred_hide_horizontal_scrollbar = COALESCE(
            p_preferred_hide_horizontal_scrollbar,
            preferred_hide_horizontal_scrollbar
        ),
        updated_at = NOW()
    WHERE id = p_user_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Platform user not found');
    END IF;

    IF v_theme IS NOT NULL OR v_color IS NOT NULL OR v_zoom IS NOT NULL OR p_preferred_hide_horizontal_scrollbar IS NOT NULL THEN
        UPDATE public.profiles
        SET preferred_theme = COALESCE(v_theme, preferred_theme),
            preferred_primary_color = COALESCE(v_color, preferred_primary_color),
            preferred_zoom_scale = COALESCE(v_zoom, preferred_zoom_scale),
            preferred_hide_horizontal_scrollbar = COALESCE(
                p_preferred_hide_horizontal_scrollbar,
                preferred_hide_horizontal_scrollbar
            ),
            updated_at = NOW()
        WHERE id = p_user_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'identity', public.fn_platform_resolve_identity(p_user_id));
END;
$function$;

COMMIT;
