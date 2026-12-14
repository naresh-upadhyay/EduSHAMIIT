-- ============================================================================
-- Migration 016: Strict Dynamic Multi-Tenant Domain Lifecycle
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_public_resolve_domain_tenant(p_host text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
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
        s.branding
    INTO v_rec
    FROM public.institute_domains d
    JOIN public.institutes s ON s.id = d.institute_id
    WHERE LOWER(TRIM(d.domain)) = v_host
      AND d.is_active = TRUE
      AND s.deleted_at IS NULL
      AND LOWER(COALESCE(s.subscription_status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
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
$function$;
