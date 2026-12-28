BEGIN;

-- 1. Neutralize legacy seeded Greenwood contact/email/map defaults in website_themes & website_cms_settings
UPDATE public.website_themes wt
SET
    admissions_email = CASE
        WHEN LOWER(COALESCE(wt.admissions_email, '')) LIKE '%greenwoodschool%' THEN NULL
        ELSE wt.admissions_email
    END,
    contact_email = CASE
        WHEN LOWER(COALESCE(wt.contact_email, '')) LIKE '%greenwoodschool%' THEN NULL
        ELSE wt.contact_email
    END,
    map_config = public.fn_public_localize_jsonb(
        COALESCE(wt.map_config, '{}'::jsonb),
        COALESCE(NULLIF(BTRIM(wt.brand_name), ''), i.name, 'Institute Campus')
    )
FROM public.institutes i
WHERE i.id = wt.institute_id;

UPDATE public.website_cms_settings wcs
SET contact_social_settings = CASE
    WHEN LOWER(COALESCE(wcs.contact_social_settings->>'email', '')) LIKE '%greenwoodschool%' THEN
        wcs.contact_social_settings || jsonb_build_object(
            'email',
            COALESCE(
                NULLIF(BTRIM((SELECT sc.contact_email FROM public.system_configurations sc WHERE sc.institute_id = wcs.institute_id LIMIT 1)), ''),
                NULLIF(BTRIM((SELECT i.institute_email FROM public.institutes i WHERE i.id = wcs.institute_id LIMIT 1)), ''),
                'info@institute.edu'
            )
        )
    ELSE wcs.contact_social_settings
END
WHERE wcs.contact_social_settings IS NOT NULL;

-- 2. Upgrade fn_public_get_contact_info so map_config is localized per institute and legacy seed domains never leak
CREATE OR REPLACE FUNCTION public.fn_public_get_contact_info(p_institute_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_cfg RECORD;
    v_theme RECORD;
    v_campuses JSONB := '[]'::jsonb;
    v_inst_name TEXT;
    v_general_email TEXT;
    v_adm_email TEXT;
BEGIN
    SELECT i.name, i.address, i.phone, i.institute_email AS email,
           sc.contact_email, sc.contact_phone, sc.contact_address, sc.live_chat_info
    INTO v_cfg
    FROM public.institutes i
    LEFT JOIN public.system_configurations sc ON sc.institute_id = i.id
    WHERE i.id = p_institute_id AND i.deleted_at IS NULL
    LIMIT 1;

    SELECT * INTO v_theme
    FROM public.website_themes
    WHERE institute_id = p_institute_id AND campus_id IS NULL
    LIMIT 1;

    v_inst_name := COALESCE(NULLIF(BTRIM(v_theme.brand_name), ''), v_cfg.name, 'Institute Portal');
    v_general_email := COALESCE(
        NULLIF(BTRIM(v_theme.contact_email), ''),
        NULLIF(BTRIM(v_cfg.contact_email), ''),
        NULLIF(BTRIM(v_cfg.email), '')
    );
    v_adm_email := COALESCE(
        NULLIF(BTRIM(v_theme.admissions_email), ''),
        v_general_email
    );

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id::text, 'name', name, 'code', code, 'address', address,
        'city', city, 'state', state, 'country', country, 'postal_code', postal_code, 'metadata', metadata
    ) ORDER BY name ASC), '[]'::jsonb)
    INTO v_campuses
    FROM public.campuses
    WHERE institute_id = p_institute_id AND deleted_at IS NULL AND UPPER(COALESCE(status, 'ACTIVE')) = 'ACTIVE';

    RETURN jsonb_build_object(
        'institute_name', v_inst_name,
        'email', v_general_email,
        'phone', COALESCE(NULLIF(BTRIM(v_theme.contact_phone), ''), v_cfg.contact_phone, v_cfg.phone),
        'address', COALESCE(NULLIF(BTRIM(v_theme.contact_address), ''), v_cfg.contact_address, v_cfg.address),
        'admissions_email', v_adm_email,
        'admissions_phone', COALESCE(NULLIF(BTRIM(v_theme.admissions_phone), ''), v_theme.contact_phone, v_cfg.contact_phone, v_cfg.phone),
        'working_hours', COALESCE(v_theme.working_hours, '[]'::jsonb),
        'social_links', COALESCE(v_theme.social_links, '[]'::jsonb),
        'map_config', public.fn_public_localize_jsonb(COALESCE(v_theme.map_config, '{}'::jsonb), v_inst_name),
        'live_chat_info', v_cfg.live_chat_info,
        'campuses', v_campuses
    );
END;
$function$;

COMMIT;
