-- =============================================================================
-- Migration 084: Dynamic Welcome Email Context, 72h Setup OTP SPs, &
-- Complete Messaging User Search SPs (Institute Admin + Partner Portal)
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.platform_auth_otps (
    id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
    scope text NOT NULL CHECK (scope = ANY (ARRAY['master'::text, 'platform'::text])),
    purpose text NOT NULL CHECK (purpose = ANY (ARRAY['password_reset'::text, 'login'::text])),
    user_id uuid NOT NULL,
    email text NOT NULL,
    otp_code text NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL CHECK (status = ANY (ARRAY['pending'::text, 'verified'::text, 'used'::text])),
    expires_at timestamp with time zone NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_platform_auth_otps_lookup
    ON public.platform_auth_otps (scope, purpose, lower(email), status, created_at DESC);

-- -----------------------------------------------------------------------------
-- 1. Dynamic Organization Context for Welcome Emails (Institute / Partner / Platform)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_welcome_email_context(
    p_scope TEXT DEFAULT 'institute',
    p_institute_id UUID DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_request_host TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $fn$
DECLARE
    v_scope TEXT := LOWER(COALESCE(NULLIF(BTRIM(p_scope), ''), 'institute'));
    v_inst RECORD;
    v_theme RECORD;
    v_sc RECORD;
    v_partner_found BOOLEAN := FALSE;
    v_partner RECORD;
    v_dom RECORD;
    v_org_name TEXT := 'EduSHAMIIT';
    v_org_code TEXT := '';
    v_logo_url TEXT := '';
    v_brand_color TEXT := '#1D63DC';
    v_support_email TEXT := 'support@shamiit.com';
    v_support_phone TEXT := '';
    v_tagline TEXT := 'Learn • Grow • Lead';
    v_host TEXT := '';
    v_scheme TEXT := 'https';
    v_base_url TEXT := '';
BEGIN
    IF v_scope = 'institute' AND p_institute_id IS NOT NULL THEN
        SELECT id, name, institute_code, institute_email, phone, address, logo_url, custom_domain, partner_id, branding
        INTO v_inst
        FROM public.institutes
        WHERE id = p_institute_id AND deleted_at IS NULL
        LIMIT 1;

        SELECT brand_name, logo_url, primary_color, contact_email, contact_phone, tagline
        INTO v_theme
        FROM public.website_themes
        WHERE institute_id = p_institute_id
        ORDER BY (campus_id IS NULL) DESC, updated_at DESC
        LIMIT 1;

        SELECT system_name, system_title, system_logo, contact_email, contact_phone
        INTO v_sc
        FROM public.system_configurations
        WHERE institute_id = p_institute_id
        LIMIT 1;

        SELECT domain, enforce_https
        INTO v_dom
        FROM public.institute_domains
        WHERE institute_id = p_institute_id
          AND is_active = TRUE
        ORDER BY is_primary DESC, verified_at DESC NULLS LAST, created_at ASC
        LIMIT 1;

        v_org_name := COALESCE(
            NULLIF(BTRIM(v_theme.brand_name), ''),
            NULLIF(BTRIM(v_inst.name), ''),
            NULLIF(BTRIM(v_sc.system_name), ''),
            'EduSHAMIIT Institute'
        );
        IF v_org_name = 'Greenwood Public School' AND NULLIF(BTRIM(v_inst.name), '') IS NOT NULL THEN
            v_org_name := BTRIM(v_inst.name);
        END IF;
        v_org_code := COALESCE(NULLIF(BTRIM(v_inst.institute_code), ''), '');
        v_logo_url := COALESCE(
            NULLIF(BTRIM(v_theme.logo_url), ''),
            NULLIF(BTRIM(v_inst.logo_url), ''),
            NULLIF(BTRIM(v_sc.system_logo), ''),
            ''
        );
        v_brand_color := COALESCE(NULLIF(BTRIM(v_theme.primary_color), ''), '#1D63DC');
        v_support_email := COALESCE(
            NULLIF(BTRIM(v_theme.contact_email), ''),
            NULLIF(BTRIM(v_inst.institute_email), ''),
            NULLIF(BTRIM(v_sc.contact_email), ''),
            'support@shamiit.com'
        );
        v_support_phone := COALESCE(
            NULLIF(BTRIM(v_theme.contact_phone), ''),
            NULLIF(BTRIM(v_inst.phone), ''),
            NULLIF(BTRIM(v_sc.contact_phone), ''),
            ''
        );
        v_tagline := COALESCE(NULLIF(BTRIM(v_theme.tagline), ''), 'Learn • Grow • Lead');
        v_host := COALESCE(
            NULLIF(BTRIM(v_dom.domain), ''),
            NULLIF(BTRIM(v_inst.custom_domain), ''),
            NULLIF(BTRIM(p_request_host), ''),
            ''
        );
        IF v_dom.enforce_https IS FALSE OR v_host LIKE 'localhost%' OR v_host LIKE '127.0.0.1%' THEN
            v_scheme := 'http';
        END IF;
    ELSE
        IF p_partner_id IS NOT NULL THEN
            SELECT id, company_name, partner_code, primary_domain, owner_email, branding
            INTO v_partner
            FROM public.federated_partners
            WHERE id = p_partner_id AND deleted_at IS NULL
            LIMIT 1;
            v_partner_found := (v_partner.id IS NOT NULL);
        END IF;

        IF v_partner_found THEN
            v_org_name := COALESCE(NULLIF(BTRIM(v_partner.company_name), ''), 'EduSHAMIIT Partner');
            v_org_code := COALESCE(NULLIF(BTRIM(v_partner.partner_code), ''), '');
            v_support_email := COALESCE(NULLIF(BTRIM(v_partner.owner_email), ''), 'support@shamiit.com');
            v_logo_url := COALESCE(NULLIF(BTRIM(v_partner.branding ->> 'logo_url'), ''), '');
            v_brand_color := COALESCE(NULLIF(BTRIM(v_partner.branding ->> 'primary_color'), ''), '#4F46E5');
            v_tagline := COALESCE(NULLIF(BTRIM(v_partner.branding ->> 'tagline'), ''), 'SaaS Partner Control Plane');
            v_host := COALESCE(NULLIF(BTRIM(v_partner.primary_domain), ''), NULLIF(BTRIM(p_request_host), ''), '');
        ELSE
            v_org_name := 'EduSHAMIIT Cloud';
            v_org_code := 'PLATFORM';
            v_brand_color := '#4F46E5';
            v_tagline := 'SaaS Partner & Platform Operations';
            v_host := COALESCE(NULLIF(BTRIM(p_request_host), ''), 'shamiit.com');
        END IF;
        IF v_host LIKE 'localhost%' OR v_host LIKE '127.0.0.1%' THEN
            v_scheme := 'http';
        END IF;
    END IF;

    IF v_host <> '' THEN
        IF v_host ~* '^https?://' THEN
            v_base_url := REGEXP_REPLACE(v_host, '/+$', '');
        ELSE
            v_base_url := v_scheme || '://' || REGEXP_REPLACE(v_host, '/+$', '');
        END IF;
    ELSE
        v_base_url := 'https://shamiit.com';
    END IF;

    RETURN jsonb_build_object(
        'org_type', v_scope,
        'org_name', v_org_name,
        'org_code', v_org_code,
        'logo_url', v_logo_url,
        'brand_color', v_brand_color,
        'support_email', v_support_email,
        'support_phone', v_support_phone,
        'tagline', v_tagline,
        'portal_base_url', v_base_url,
        'login_url', v_base_url || '/login',
        'reset_password_url', v_base_url || '/reset-password'
    );
END;
$fn$;

-- -----------------------------------------------------------------------------
-- 2. Issue 72h Password Setup OTP on New User Creation (Zero Plaintext Logs)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_issue_welcome_password_setup_otp(
    p_scope TEXT,
    p_user_id UUID,
    p_email TEXT,
    p_institute_id UUID DEFAULT NULL,
    p_otp TEXT DEFAULT NULL,
    p_expires_hours INT DEFAULT 72
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
    v_scope TEXT := LOWER(COALESCE(NULLIF(BTRIM(p_scope), ''), 'institute'));
    v_email TEXT := LOWER(BTRIM(COALESCE(p_email, '')));
    v_otp TEXT := COALESCE(NULLIF(BTRIM(p_otp), ''), LPAD(((floor(random() * 900000) + 100000)::INT)::TEXT, 6, '0'));
    v_hrs INT := GREATEST(COALESCE(p_expires_hours, 72), 1);
    v_exp TIMESTAMPTZ := NOW() + make_interval(hours => v_hrs);
BEGIN
    IF p_user_id IS NULL OR v_email = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'user_id and email are required');
    END IF;

    IF v_scope = 'institute' THEN
        UPDATE public.password_resets
        SET status = 'used', updated_at = NOW()
        WHERE user_id = p_user_id AND status = 'pending';

        INSERT INTO public.password_resets (institute_id, user_id, otp, status, expires_at)
        VALUES (p_institute_id, p_user_id, v_otp, 'pending', v_exp);
    ELSE
        UPDATE public.platform_auth_otps
        SET status = 'used', updated_at = NOW()
        WHERE scope = 'platform'
          AND purpose = 'password_reset'
          AND LOWER(email) = v_email
          AND status = 'pending';

        INSERT INTO public.platform_auth_otps (scope, purpose, user_id, email, otp_code, status, expires_at)
        VALUES ('platform', 'password_reset', p_user_id, v_email, v_otp, 'pending', v_exp);
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'otp', v_otp,
        'expires_hours', v_hrs,
        'expires_at', v_exp
    );
END;
$fn$;

-- -----------------------------------------------------------------------------
-- 3. Upgrade Partner/Platform Messaging User Search SP (Include All Partner Users)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_users_search(
    p_query TEXT DEFAULT '',
    p_exclude_id UUID DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $fn$
DECLARE
    v_items JSONB;
    v_q TEXT := NULLIF(BTRIM(COALESCE(p_query, '')), '');
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', u.id,
        'user_id', u.id,
        'full_name', u.full_name,
        'email', u.email,
        'phone', COALESCE(u.phone, ''),
        'avatar_url', u.avatar_url,
        'department', COALESCE(NULLIF(BTRIM(u.department), ''), 'Platform Operations'),
        'designation', COALESCE(NULLIF(BTRIM(u.designation), ''), 'Platform Staff'),
        'status', COALESCE(u.status, 'active'),
        'role', COALESCE((
            SELECT LOWER(r.code)
            FROM public.platform_user_roles pur
            JOIN public.platform_roles r ON r.id = pur.role_id
            WHERE pur.platform_user_id = u.id AND pur.is_active = TRUE
            ORDER BY r.hierarchy_level ASC
            LIMIT 1
        ), CASE WHEN u.is_platform_owner THEN 'platform_owner' ELSE 'platform_staff' END)
    ) ORDER BY u.full_name), '[]'::jsonb)
    INTO v_items
    FROM public.platform_users u
    WHERE u.deleted_at IS NULL
      AND LOWER(COALESCE(u.status, 'active')) NOT IN ('disabled', 'suspended', 'inactive', 'deleted')
      AND (p_exclude_id IS NULL OR u.id <> p_exclude_id)
      AND (
          p_is_root = TRUE
          OR p_partner_id IS NULL
          OR (
              u.id <> '00000000-0000-0000-0000-000000000001'::uuid
              AND (
                  u.partner_id = p_partner_id
                  OR EXISTS (
                      SELECT 1
                      FROM public.federated_partner_users fpu
                      WHERE fpu.platform_user_id = u.id
                        AND fpu.partner_id = p_partner_id
                  )
              )
          )
      )
      AND (
          v_q IS NULL
          OR u.full_name ILIKE '%' || v_q || '%'
          OR u.email ILIKE '%' || v_q || '%'
          OR COALESCE(u.phone, '') ILIKE '%' || v_q || '%'
          OR COALESCE(u.department, '') ILIKE '%' || v_q || '%'
          OR COALESCE(u.designation, '') ILIKE '%' || v_q || '%'
      );

    RETURN v_items;
END;
$fn$;

-- -----------------------------------------------------------------------------
-- 4. Institute Directory Search SP for Messaging & Collaboration
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_institute_search_users(
    p_institute_id UUID,
    p_exclude_id UUID DEFAULT NULL,
    p_query TEXT DEFAULT '',
    p_limit INT DEFAULT 250
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $fn$
DECLARE
    v_items JSONB;
    v_q TEXT := NULLIF(BTRIM(COALESCE(p_query, '')), '');
    v_lim INT := LEAST(GREATEST(COALESCE(p_limit, 250), 1), 500);
BEGIN
    SELECT COALESCE(jsonb_agg(sub ORDER BY sub.full_name), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT
            p.id::TEXT AS id,
            p.user_id,
            p.full_name,
            p.avatar_url,
            p.role,
            p.class,
            p.department,
            p.phone,
            p.email,
            COALESCE(p.status, 'Active') AS status
        FROM public.profiles p
        WHERE p.institute_id = p_institute_id
          AND (p_exclude_id IS NULL OR p.id <> p_exclude_id)
          AND LOWER(COALESCE(p.status, 'active')) NOT IN ('inactive', 'disabled', 'suspended', 'deleted')
          AND NOT EXISTS (
              SELECT 1 FROM public.blocked_users b
              WHERE (b.blocker_id = p_exclude_id AND b.blocked_id = p.id)
                 OR (b.blocker_id = p.id AND b.blocked_id = p_exclude_id)
          )
          AND (
              v_q IS NULL
              OR p.full_name ILIKE '%' || v_q || '%'
              OR COALESCE(p.email, '') ILIKE '%' || v_q || '%'
              OR COALESCE(p.user_id, '') ILIKE '%' || v_q || '%'
              OR COALESCE(p.role, '') ILIKE '%' || v_q || '%'
              OR COALESCE(p.department, '') ILIKE '%' || v_q || '%'
              OR COALESCE(p.class, '') ILIKE '%' || v_q || '%'
              OR COALESCE(p.phone, '') ILIKE '%' || v_q || '%'
          )
        ORDER BY p.full_name ASC NULLS LAST
        LIMIT v_lim
    ) sub;

    RETURN v_items;
END;
$fn$;

COMMIT;
