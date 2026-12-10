-- ============================================================================
-- Migration 710: Multi-Tenant Custom Domains, Dynamic DNS & SSL Architecture
-- ============================================================================
-- Supports GitHub-Pages-style instant per-school custom domains configured from
-- one centralized Platform Console view or per-school Configuration tab, with
-- live DNS verification, automatic On-Demand TLS state tracking, and strict
-- domain-to-tenant login isolation.
-- ============================================================================

BEGIN;

-- 1. Seed Platform Domain Permissions
INSERT INTO public.platform_permissions (
    permission_key, module_key, module_name, action, label, description, is_sensitive, display_order
)
VALUES
    ('platform.domains.read', 'domains', 'Custom Domains & DNS', 'read', 'View Custom Domains & DNS Status', 'View tenant custom domains, live DNS instructions, and SSL health across all institutions.', FALSE, 127),
    ('platform.domains.manage', 'domains', 'Custom Domains & DNS', 'manage', 'Manage Custom Domains & HTTPS', 'Bind, update, verify DNS/HTTPS, and remove custom domains for institutions.', TRUE, 128)
ON CONFLICT (permission_key) DO UPDATE SET
    module_key = EXCLUDED.module_key,
    module_name = EXCLUDED.module_name,
    label = EXCLUDED.label,
    description = EXCLUDED.description;

INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect, scope_level)
SELECT r.id, p.id, p.permission_key, 'allow', 'PLATFORM'
FROM public.platform_roles r
JOIN public.platform_permissions p ON p.permission_key IN ('platform.domains.read', 'platform.domains.manage')
WHERE r.code IN ('PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'TECHNICAL_ADMIN')
ON CONFLICT (role_id, permission_key) DO NOTHING;

INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect, scope_level)
SELECT r.id, p.id, p.permission_key, 'allow', 'PLATFORM'
FROM public.platform_roles r
JOIN public.platform_permissions p ON p.permission_key = 'platform.domains.read'
WHERE r.code IN ('AUDITOR', 'PLATFORM_SUPPORT')
ON CONFLICT (role_id, permission_key) DO NOTHING;

-- 2. Custom Domains Registry Table (one school may have Admin + Academic domains)
CREATE TABLE IF NOT EXISTS public.school_domains (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    domain TEXT NOT NULL,
    portal_type TEXT NOT NULL DEFAULT 'admin' CHECK (portal_type IN ('admin', 'academic')),
    is_primary BOOLEAN NOT NULL DEFAULT TRUE,
    enforce_https BOOLEAN NOT NULL DEFAULT TRUE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    verification_token TEXT NOT NULL DEFAULT encode(gen_random_bytes(12), 'hex'),
    dns_status TEXT NOT NULL DEFAULT 'pending' CHECK (dns_status IN ('pending', 'verified', 'error')),
    tls_status TEXT NOT NULL DEFAULT 'pending' CHECK (tls_status IN ('pending', 'active', 'error')),
    last_checked_at TIMESTAMPTZ,
    last_resolved_ips JSONB NOT NULL DEFAULT '[]'::jsonb,
    last_resolved_cname TEXT,
    last_error TEXT,
    verified_at TIMESTAMPTZ,
    created_by UUID,
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_school_domains_lower_domain
    ON public.school_domains (LOWER(TRIM(domain)));

CREATE INDEX IF NOT EXISTS idx_school_domains_school
    ON public.school_domains (school_id, portal_type, is_primary);

ALTER TABLE public.school_domains ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS sr_full_school_domains ON public.school_domains;
CREATE POLICY sr_full_school_domains ON public.school_domains
    TO service_role USING (TRUE) WITH CHECK (TRUE);

DROP POLICY IF EXISTS tenant_read_school_domains ON public.school_domains;
CREATE POLICY tenant_read_school_domains ON public.school_domains
    FOR SELECT TO authenticated
    USING (school_id = get_user_school_id());

DROP TRIGGER IF EXISTS trg_auto_updated_at_school_domains ON public.school_domains;
CREATE TRIGGER trg_auto_updated_at_school_domains
    BEFORE UPDATE ON public.school_domains
    FOR EACH ROW EXECUTE FUNCTION auto_set_updated_at();

-- Backfill existing schools.custom_domain into school_domains safely
INSERT INTO public.school_domains (
    school_id, domain, portal_type, is_primary, enforce_https, is_active, dns_status, tls_status
)
SELECT
    s.id,
    LOWER(REGEXP_REPLACE(SPLIT_PART(REGEXP_REPLACE(TRIM(s.custom_domain), '^https?://', '', 'i'), '/', 1), ':\d+$', '')),
    'admin',
    TRUE,
    TRUE,
    TRUE,
    'pending',
    'pending'
FROM public.schools s
WHERE s.deleted_at IS NULL
  AND NULLIF(TRIM(COALESCE(s.custom_domain, '')), '') IS NOT NULL
ORDER BY s.created_at ASC
ON CONFLICT (LOWER(TRIM(domain))) DO NOTHING;

-- 3. Domain Management Stored Procedures

CREATE OR REPLACE FUNCTION public.fn_platform_domains_list(
    p_school_id UUID DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_domains JSONB;
    v_schools JSONB;
    v_stats JSONB;
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_status, ''))), '');
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb ORDER BY t.is_primary DESC, t.created_at DESC), '[]'::jsonb)
    INTO v_domains
    FROM (
        SELECT
            d.id,
            d.school_id,
            s.name AS school_name,
            s.school_code,
            s.logo_url AS school_logo_url,
            s.subscription_status,
            d.domain,
            d.portal_type,
            d.is_primary,
            d.enforce_https,
            d.is_active,
            d.verification_token,
            d.dns_status,
            d.tls_status,
            d.last_checked_at,
            d.last_resolved_ips,
            d.last_resolved_cname,
            d.last_error,
            d.verified_at,
            d.created_at,
            d.updated_at
        FROM public.school_domains d
        JOIN public.schools s ON s.id = d.school_id
        WHERE s.deleted_at IS NULL
          AND (p_school_id IS NULL OR d.school_id = p_school_id)
          AND (
              v_search IS NULL
              OR LOWER(d.domain) LIKE '%' || v_search || '%'
              OR LOWER(s.name) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(s.school_code, '')) LIKE '%' || v_search || '%'
          )
          AND (
              v_status IS NULL
              OR v_status = 'all'
              OR LOWER(d.dns_status) = v_status
          )
    ) t;

    SELECT jsonb_build_object(
        'total', COUNT(*),
        'verified', COUNT(*) FILTER (WHERE d.dns_status = 'verified'),
        'pending', COUNT(*) FILTER (WHERE d.dns_status = 'pending'),
        'error', COUNT(*) FILTER (WHERE d.dns_status = 'error'),
        'https_active', COUNT(*) FILTER (WHERE d.tls_status = 'active'),
        'schools_with_domains', COUNT(DISTINCT d.school_id)
    )
    INTO v_stats
    FROM public.school_domains d
    JOIN public.schools s ON s.id = d.school_id
    WHERE s.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', s.id,
        'name', s.name,
        'school_code', s.school_code,
        'subscription_status', s.subscription_status,
        'custom_domain', s.custom_domain,
        'logo_url', s.logo_url
    ) ORDER BY s.name ASC), '[]'::jsonb)
    INTO v_schools
    FROM public.schools s
    WHERE s.deleted_at IS NULL;

    RETURN jsonb_build_object(
        'domains', v_domains,
        'schools', v_schools,
        'stats', v_stats
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_domain_upsert(
    p_school_id UUID,
    p_domain TEXT,
    p_portal_type TEXT DEFAULT 'admin',
    p_is_primary BOOLEAN DEFAULT TRUE,
    p_enforce_https BOOLEAN DEFAULT TRUE,
    p_is_active BOOLEAN DEFAULT TRUE,
    p_actor_id UUID DEFAULT NULL,
    p_domain_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_domain TEXT;
    v_portal TEXT;
    v_existing_id UUID;
    v_existing_school UUID;
    v_row JSONB;
    v_school RECORD;
BEGIN
    SELECT id, name, school_code, subscription_status
    INTO v_school
    FROM public.schools
    WHERE id = p_school_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'School not found');
    END IF;

    v_domain := LOWER(TRIM(COALESCE(p_domain, '')));
    v_domain := REGEXP_REPLACE(v_domain, '^https?://', '', 'i');
    v_domain := SPLIT_PART(v_domain, '/', 1);
    v_domain := SPLIT_PART(v_domain, '?', 1);
    v_domain := REGEXP_REPLACE(v_domain, ':\d+$', '');
    v_domain := REGEXP_REPLACE(v_domain, '\.+$', '');

    IF v_domain = '' OR v_domain !~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Enter a valid fully-qualified domain name (e.g. portal.school.edu or school.shamiit.com)');
    END IF;

    v_portal := LOWER(TRIM(COALESCE(p_portal_type, 'admin')));
    IF v_portal NOT IN ('admin', 'academic') THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'portal_type must be admin or academic');
    END IF;

    -- Prevent domain hijacking across institutions
    SELECT d.id, d.school_id
    INTO v_existing_id, v_existing_school
    FROM public.school_domains d
    WHERE LOWER(TRIM(d.domain)) = v_domain
    LIMIT 1;

    IF v_existing_id IS NOT NULL AND v_existing_school <> p_school_id THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', format('Domain "%s" is already bound to another institution', v_domain));
    END IF;

    IF p_domain_id IS NOT NULL AND v_existing_id IS NOT NULL AND v_existing_id <> p_domain_id THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', format('Domain "%s" already exists', v_domain));
    END IF;

    IF COALESCE(p_is_primary, TRUE) THEN
        UPDATE public.school_domains
        SET is_primary = FALSE,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE school_id = p_school_id
          AND portal_type = v_portal
          AND is_primary = TRUE
          AND (p_domain_id IS NULL OR id <> p_domain_id)
          AND LOWER(TRIM(domain)) <> v_domain;
    END IF;

    IF p_domain_id IS NOT NULL THEN
        UPDATE public.school_domains
        SET school_id = p_school_id,
            domain = v_domain,
            portal_type = v_portal,
            is_primary = COALESCE(p_is_primary, is_primary),
            enforce_https = COALESCE(p_enforce_https, enforce_https),
            is_active = COALESCE(p_is_active, is_active),
            dns_status = CASE WHEN domain <> v_domain THEN 'pending' ELSE dns_status END,
            tls_status = CASE WHEN domain <> v_domain THEN 'pending' ELSE tls_status END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = p_domain_id
        RETURNING to_jsonb(school_domains.*) INTO v_row;

        IF v_row IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Domain record not found');
        END IF;
    ELSIF v_existing_id IS NOT NULL THEN
        UPDATE public.school_domains
        SET portal_type = v_portal,
            is_primary = COALESCE(p_is_primary, is_primary),
            enforce_https = COALESCE(p_enforce_https, enforce_https),
            is_active = COALESCE(p_is_active, is_active),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_existing_id
        RETURNING to_jsonb(school_domains.*) INTO v_row;
    ELSE
        INSERT INTO public.school_domains (
            school_id, domain, portal_type, is_primary, enforce_https, is_active, created_by, updated_by
        )
        VALUES (
            p_school_id, v_domain, v_portal, COALESCE(p_is_primary, TRUE), COALESCE(p_enforce_https, TRUE), COALESCE(p_is_active, TRUE), p_actor_id, p_actor_id
        )
        RETURNING to_jsonb(school_domains.*) INTO v_row;
    END IF;

    -- Keep schools.custom_domain synchronized with primary admin domain (or first active primary domain)
    IF COALESCE(p_is_primary, TRUE) AND (v_portal = 'admin' OR NULLIF(TRIM(COALESCE((SELECT custom_domain FROM public.schools WHERE id = p_school_id), '')), '') IS NULL) THEN
        UPDATE public.schools
        SET custom_domain = v_domain,
            updated_at = NOW()
        WHERE id = p_school_id;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', v_row || jsonb_build_object(
            'school_name', v_school.name,
            'school_code', v_school.school_code,
            'subscription_status', v_school.subscription_status
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_domain_update_probe(
    p_domain_id UUID,
    p_dns_status TEXT,
    p_tls_status TEXT,
    p_resolved_ips JSONB DEFAULT '[]'::jsonb,
    p_resolved_cname TEXT DEFAULT NULL,
    p_last_error TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row JSONB;
BEGIN
    UPDATE public.school_domains
    SET dns_status = CASE WHEN p_dns_status IN ('pending', 'verified', 'error') THEN p_dns_status ELSE dns_status END,
        tls_status = CASE WHEN p_tls_status IN ('pending', 'active', 'error') THEN p_tls_status ELSE tls_status END,
        last_checked_at = NOW(),
        last_resolved_ips = COALESCE(p_resolved_ips, '[]'::jsonb),
        last_resolved_cname = p_resolved_cname,
        last_error = p_last_error,
        verified_at = CASE WHEN p_dns_status = 'verified' THEN COALESCE(verified_at, NOW()) ELSE verified_at END,
        updated_at = NOW()
    WHERE id = p_domain_id
    RETURNING to_jsonb(school_domains.*) INTO v_row;

    IF v_row IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Domain record not found');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'data', v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_domain_delete(
    p_domain_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_deleted RECORD;
    v_next_domain TEXT;
BEGIN
    DELETE FROM public.school_domains
    WHERE id = p_domain_id
    RETURNING id, school_id, domain INTO v_deleted;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Domain record not found');
    END IF;

    SELECT domain
    INTO v_next_domain
    FROM public.school_domains
    WHERE school_id = v_deleted.school_id AND is_active = TRUE
    ORDER BY (CASE WHEN portal_type = 'admin' THEN 0 ELSE 1 END), is_primary DESC, created_at ASC
    LIMIT 1;

    UPDATE public.schools
    SET custom_domain = v_next_domain,
        updated_at = NOW()
    WHERE id = v_deleted.school_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'deleted_id', v_deleted.id,
        'school_id', v_deleted.school_id,
        'domain', v_deleted.domain
    );
END;
$$;

-- Keep legacy per-school Configuration tab synchronized with school_domains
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
AS $$
DECLARE
    v_school_name TEXT;
    v_clean_domain TEXT;
    v_domain_res JSONB;
BEGIN
    SELECT name INTO v_school_name FROM public.schools WHERE id = p_school_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'School not found');
    END IF;

    IF p_custom_domain IS NOT NULL AND NULLIF(TRIM(p_custom_domain), '') IS NOT NULL THEN
        v_clean_domain := LOWER(REGEXP_REPLACE(SPLIT_PART(REGEXP_REPLACE(TRIM(p_custom_domain), '^https?://', '', 'i'), '/', 1), ':\d+$', ''));
        v_domain_res := public.fn_platform_domain_upsert(p_school_id, v_clean_domain, 'admin', TRUE, TRUE, TRUE, NULL, NULL);
        IF COALESCE((v_domain_res->>'success')::BOOLEAN, FALSE) IS FALSE THEN
            RETURN v_domain_res;
        END IF;
    END IF;

    UPDATE public.schools
    SET send_renewal_reminders = COALESCE(p_send_renewal_reminders, send_renewal_reminders),
        custom_domain = COALESCE(NULLIF(TRIM(v_clean_domain), ''), custom_domain),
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
$$;

-- 4. Public Host-to-Tenant Resolver SP (used by pre-login branding, Login lock, CORS, and TLS gate)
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
        s.id AS school_id,
        s.name AS school_name,
        s.school_code,
        s.logo_url,
        s.address,
        s.phone,
        s.school_email,
        s.subscription_status,
        s.branding
    INTO v_rec
    FROM public.school_domains d
    JOIN public.schools s ON s.id = d.school_id
    WHERE LOWER(TRIM(d.domain)) = v_host
      AND s.deleted_at IS NULL
    LIMIT 1;

    -- Fallback to legacy schools.custom_domain if not yet in school_domains
    IF NOT FOUND THEN
        SELECT
            NULL::uuid AS domain_id,
            LOWER(TRIM(s.custom_domain)) AS domain,
            'admin'::text AS portal_type,
            TRUE AS enforce_https,
            TRUE AS is_active,
            'pending'::text AS dns_status,
            'pending'::text AS tls_status,
            s.id AS school_id,
            s.name AS school_name,
            s.school_code,
            s.logo_url,
            s.address,
            s.phone,
            s.school_email,
            s.subscription_status,
            s.branding
        INTO v_rec
        FROM public.schools s
        WHERE LOWER(REGEXP_REPLACE(SPLIT_PART(REGEXP_REPLACE(TRIM(COALESCE(s.custom_domain, '')), '^https?://', '', 'i'), '/', 1), ':\d+$', '')) = v_host
          AND s.deleted_at IS NULL
        LIMIT 1;
    END IF;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('matched', FALSE, 'host', v_host);
    END IF;

    SELECT jsonb_build_object(
        'system_name', sc.system_name,
        'system_title', sc.system_title,
        'system_logo', sc.system_logo,
        'favicon', sc.favicon,
        'login_page_message', sc.login_page_message,
        'appearance_settings', sc.appearance_settings,
        'default_language', sc.default_language,
        'default_timezone', sc.default_timezone,
        'date_format', sc.date_format,
        'time_format', sc.time_format,
        'contact_email', sc.contact_email,
        'contact_phone', sc.contact_phone,
        'contact_address', sc.contact_address
    )
    INTO v_cfg
    FROM public.system_configurations sc
    WHERE sc.school_id = v_rec.school_id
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
        'school_id', v_rec.school_id,
        'school_name', v_rec.school_name,
        'school_code', v_rec.school_code,
        'logo_url', v_rec.logo_url,
        'address', v_rec.address,
        'phone', v_rec.phone,
        'school_email', v_rec.school_email,
        'subscription_status', v_rec.subscription_status,
        'branding', COALESCE(v_rec.branding, '{}'::jsonb),
        'system_config', v_cfg
    );
END;
$$;

COMMIT;
