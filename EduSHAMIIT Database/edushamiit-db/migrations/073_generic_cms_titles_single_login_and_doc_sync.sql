-- =============================================================================
-- Migration 073: Generic CMS Page Titles, Dynamic {institute_name} Localization
--                & Single Common Login Utility Link
-- =============================================================================

BEGIN;

-- 1. Upgrade fn_public_localize_text to replace BOTH legacy 'Greenwood...' defaults
--    AND explicit '{institute_name}' placeholders with the active tenant's brand name.
CREATE OR REPLACE FUNCTION public.fn_public_localize_text(
    p_txt TEXT,
    p_brand_name TEXT
)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_name TEXT;
    v_short TEXT;
    v_res TEXT;
BEGIN
    IF p_txt IS NULL THEN RETURN NULL; END IF;
    v_name := NULLIF(BTRIM(p_brand_name), '');
    IF v_name IS NULL OR v_name = 'Greenwood Public School' THEN
        RETURN REPLACE(p_txt, '{institute_name}', 'our school');
    END IF;

    v_short := v_name;
    v_res := p_txt;
    v_res := REPLACE(v_res, '{institute_name}', v_name);
    v_res := REPLACE(v_res, 'Greenwood Public School', v_name);
    v_res := REGEXP_REPLACE(v_res, '\mGreenwood\M', v_short, 'g');
    RETURN v_res;
END;
$$;

-- 2. Make seeded CMS page titles, descriptions & content items institute-agnostic
--    so CMS dropdowns and tables never display another school's hardcoded name.
UPDATE public.website_pages
SET title = 'Home',
    subtitle = REPLACE(REPLACE(COALESCE(subtitle, ''), 'Greenwood Public School', '{institute_name}'), 'Greenwood', '{institute_name}'),
    seo_title = CASE
        WHEN seo_title ILIKE '%Greenwood%' THEN '{institute_name}'
        ELSE seo_title
    END,
    seo_description = REPLACE(REPLACE(COALESCE(seo_description, ''), 'Greenwood Public School', '{institute_name}'), 'Greenwood', '{institute_name}')
WHERE slug IN ('home', '/')
   OR title ILIKE '%Greenwood%'
   OR subtitle ILIKE '%Greenwood%'
   OR seo_title ILIKE '%Greenwood%';

UPDATE public.website_page_sections
SET title = CASE
        WHEN title ILIKE '%Greenwood Public School%' THEN REPLACE(title, 'Greenwood Public School', 'Our School')
        WHEN title ~* '\mGreenwood\M' THEN REGEXP_REPLACE(title, '\mGreenwood\M', 'Our School', 'gi')
        ELSE title
    END,
    config = public.fn_public_localize_jsonb(
        config,
        '{institute_name}'
    )
WHERE title ILIKE '%Greenwood%'
   OR config::text ILIKE '%Greenwood%';

UPDATE public.website_content_items
SET title = CASE
        WHEN title ILIKE '%Greenwood Public School%' THEN REPLACE(title, 'Greenwood Public School', 'our school')
        WHEN title ~* '\mGreenwood\M' THEN REGEXP_REPLACE(title, '\mGreenwood\M', 'School', 'gi')
        ELSE title
    END,
    summary = REPLACE(REPLACE(COALESCE(summary, ''), 'Greenwood Public School', '{institute_name}'), 'Greenwood', '{institute_name}'),
    body_md = REPLACE(REPLACE(COALESCE(body_md, ''), 'Greenwood Public School', '{institute_name}'), 'Greenwood', '{institute_name}')
WHERE title ILIKE '%Greenwood%'
   OR summary ILIKE '%Greenwood%'
   OR body_md ILIKE '%Greenwood%';

-- 3. Default single common login link on website_themes unless custom links set
UPDATE public.website_themes
SET portal_login_links = jsonb_build_object('login', '/login', 'label', 'Login')
WHERE portal_login_links IS NULL
   OR portal_login_links = '{}'::jsonb
   OR portal_login_links::text ILIKE '%Parent Login%'
   OR portal_login_links::text ILIKE '%Student Login%';

-- Keep footer_layout & browser_tab_title generic where not explicitly customized
UPDATE public.website_themes
SET browser_tab_title = NULL
WHERE browser_tab_title ILIKE '%Greenwood%'
  AND COALESCE((website_options ->> 'explicit_brand_override')::BOOLEAN, FALSE) = FALSE;

COMMIT;
