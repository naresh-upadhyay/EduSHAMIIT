-- =============================================================================
-- Migration 083: Full Neutralization of Legacy Greenwood Emails/Strings
-- in website_pages & website_facilities + Dynamic Email Token Resolution
-- =============================================================================

BEGIN;

-- 1. Helper SQL expression to neutralize legacy strings into dynamic tokens
CREATE OR REPLACE FUNCTION public._fn_neutralize_brand_text(p_txt TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $fn$
DECLARE
    v_res TEXT;
BEGIN
    IF p_txt IS NULL THEN RETURN NULL; END IF;
    v_res := p_txt;
    v_res := REGEXP_REPLACE(v_res, 'admissions@greenwoodschool\.edu\.in', '{admissions_email}', 'gi');
    v_res := REGEXP_REPLACE(v_res, '[A-Za-z0-9._+-]+@greenwoodschool\.edu\.in', '{email}', 'gi');
    v_res := REGEXP_REPLACE(v_res, 'greenwoodschool\.edu\.in', '{website}', 'gi');
    v_res := REPLACE(v_res, 'Greenwood Public School', '{institute_name}');
    v_res := REPLACE(v_res, 'The Greenwood Experience', '{institute_name} Experience');
    v_res := REPLACE(v_res, 'The Greenwood Journey', 'Our Journey');
    v_res := REPLACE(v_res, 'The Greenwood Library', '{institute_name} Library');
    v_res := REGEXP_REPLACE(v_res, '\mGreenwood\M', '{institute_name}', 'g');
    RETURN v_res;
END;
$fn$;

CREATE OR REPLACE FUNCTION public._fn_neutralize_brand_jsonb(p_val JSONB)
RETURNS JSONB
LANGUAGE plpgsql
IMMUTABLE
AS $fn$
DECLARE
    v_kind TEXT;
BEGIN
    IF p_val IS NULL THEN RETURN NULL; END IF;
    v_kind := jsonb_typeof(p_val);
    IF v_kind = 'string' THEN
        RETURN to_jsonb(public._fn_neutralize_brand_text(p_val #>> '{}'));
    ELSIF v_kind = 'object' THEN
        RETURN COALESCE((
            SELECT jsonb_object_agg(k, public._fn_neutralize_brand_jsonb(v))
            FROM jsonb_each(p_val) AS t(k, v)
        ), '{}'::jsonb);
    ELSIF v_kind = 'array' THEN
        RETURN COALESCE((
            SELECT jsonb_agg(public._fn_neutralize_brand_jsonb(elem))
            FROM jsonb_array_elements(p_val) AS t(elem)
        ), '[]'::jsonb);
    ELSE
        RETURN p_val;
    END IF;
END;
$fn$;

-- 2. Neutralize website_pages & website_facilities across all tenants
UPDATE public.website_pages
SET subtitle          = public._fn_neutralize_brand_text(subtitle),
    seo_title         = public._fn_neutralize_brand_text(seo_title),
    seo_description   = public._fn_neutralize_brand_text(seo_description),
    metadata          = public._fn_neutralize_brand_jsonb(metadata),
    right_rail_config = public._fn_neutralize_brand_jsonb(right_rail_config),
    updated_at        = NOW()
WHERE COALESCE(subtitle, '') ILIKE '%greenwood%'
   OR COALESCE(seo_title, '') ILIKE '%greenwood%'
   OR COALESCE(seo_description, '') ILIKE '%greenwood%'
   OR COALESCE(metadata::text, '') ILIKE '%greenwood%'
   OR COALESCE(right_rail_config::text, '') ILIKE '%greenwood%';

UPDATE public.website_facilities
SET title          = public._fn_neutralize_brand_text(title),
    subtitle       = public._fn_neutralize_brand_text(subtitle),
    summary        = public._fn_neutralize_brand_text(summary),
    description_md = public._fn_neutralize_brand_text(description_md),
    safety_notes   = public._fn_neutralize_brand_text(safety_notes),
    highlights     = public._fn_neutralize_brand_jsonb(highlights),
    metadata       = public._fn_neutralize_brand_jsonb(metadata),
    updated_at     = NOW()
WHERE COALESCE(title, '') ILIKE '%greenwood%'
   OR COALESCE(subtitle, '') ILIKE '%greenwood%'
   OR COALESCE(summary, '') ILIKE '%greenwood%'
   OR COALESCE(description_md, '') ILIKE '%greenwood%'
   OR COALESCE(safety_notes, '') ILIKE '%greenwood%'
   OR COALESCE(highlights::text, '') ILIKE '%greenwood%'
   OR COALESCE(metadata::text, '') ILIKE '%greenwood%';

DROP FUNCTION IF EXISTS public._fn_neutralize_brand_jsonb(JSONB);
DROP FUNCTION IF EXISTS public._fn_neutralize_brand_text(TEXT);

-- 3. Enhance fn_public_localize_text_ctx to handle legacy email patterns cleanly too
CREATE OR REPLACE FUNCTION public.fn_public_localize_text_ctx(
    p_txt TEXT,
    p_ctx JSONB
)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $fn$
DECLARE
    v_brand TEXT := COALESCE(NULLIF(BTRIM(p_ctx ->> 'institute_name'), ''), 'our institution');
    v_short TEXT := COALESCE(NULLIF(BTRIM(p_ctx ->> 'short_name'), ''), v_brand);
    v_email TEXT := COALESCE(NULLIF(BTRIM(p_ctx ->> 'email'), ''), 'info@institute.edu');
    v_adm_email TEXT := COALESCE(NULLIF(BTRIM(p_ctx ->> 'admissions_email'), ''), v_email);
    v_web TEXT := COALESCE(NULLIF(BTRIM(p_ctx ->> 'website'), ''), 'institute.edu');
    v_res TEXT;
BEGIN
    IF p_txt IS NULL THEN RETURN NULL; END IF;
    v_res := p_txt;
    v_res := REGEXP_REPLACE(v_res, 'admissions@greenwoodschool\.edu\.in', v_adm_email, 'gi');
    v_res := REGEXP_REPLACE(v_res, '[A-Za-z0-9._+-]+@greenwoodschool\.edu\.in', v_email, 'gi');
    v_res := REGEXP_REPLACE(v_res, 'greenwoodschool\.edu\.in', v_web, 'gi');
    v_res := public.fn_public_localize_text(v_res, v_brand);
    v_res := REPLACE(v_res, '{{short_name}}', v_short);
    v_res := REPLACE(v_res, '{short_name}', v_short);
    v_res := REPLACE(v_res, '{institute_short_name}', v_short);
    v_res := REPLACE(v_res, '{{tagline}}', COALESCE(p_ctx ->> 'tagline', ''));
    v_res := REPLACE(v_res, '{tagline}', COALESCE(p_ctx ->> 'tagline', ''));
    v_res := REPLACE(v_res, '{address}', COALESCE(p_ctx ->> 'address', ''));
    v_res := REPLACE(v_res, '{contact_address}', COALESCE(p_ctx ->> 'address', ''));
    v_res := REPLACE(v_res, '{phone}', COALESCE(p_ctx ->> 'phone', ''));
    v_res := REPLACE(v_res, '{contact_phone}', COALESCE(p_ctx ->> 'phone', ''));
    v_res := REPLACE(v_res, '{email}', v_email);
    v_res := REPLACE(v_res, '{contact_email}', v_email);
    v_res := REPLACE(v_res, '{admissions_phone}', COALESCE(p_ctx ->> 'admissions_phone', ''));
    v_res := REPLACE(v_res, '{admissions_email}', v_adm_email);
    v_res := REPLACE(v_res, '{website}', v_web);
    v_res := REPLACE(v_res, '{academic_session}', COALESCE(p_ctx ->> 'academic_session', '2026 - 2027'));
    v_res := REPLACE(v_res, '{session}', COALESCE(p_ctx ->> 'academic_session', '2026 - 2027'));
    RETURN v_res;
END;
$fn$;

COMMIT;
