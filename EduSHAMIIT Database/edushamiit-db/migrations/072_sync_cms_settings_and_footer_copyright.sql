-- =============================================================================
-- Migration 072: Dynamic Footer Copyright Localization & CMS Contact Settings Sync
-- =============================================================================

BEGIN;

-- 1. Un-shadow un-customized footer_layout copyright & CMS contact_social placeholders
UPDATE public.website_themes wt
SET footer_layout = wt.footer_layout - 'copyright'
WHERE (wt.footer_layout ->> 'copyright') ILIKE '%Greenwood%'
  AND COALESCE((wt.website_options ->> 'explicit_brand_override')::BOOLEAN, FALSE) = FALSE;

UPDATE public.website_cms_settings wcs
SET contact_social_settings = jsonb_strip_nulls(
        wcs.contact_social_settings
        || jsonb_build_object(
            'email', COALESCE(NULLIF(BTRIM(i.institute_email), ''), wcs.contact_social_settings ->> 'email'),
            'phone', COALESCE(NULLIF(BTRIM(i.phone), ''), wcs.contact_social_settings ->> 'phone'),
            'address', COALESCE(NULLIF(BTRIM(i.address), ''), wcs.contact_social_settings ->> 'address')
        )
    )
FROM public.institutes i
WHERE i.id = wcs.institute_id
  AND (
    (wcs.contact_social_settings ->> 'email') = 'info@greenwoodschool.edu.in'
    OR (wcs.contact_social_settings ->> 'phone') = '+91 120 456 7890'
    OR REPLACE((wcs.contact_social_settings ->> 'address'), '–', '-') = 'Sector 12, Noida, UP - 201301'
  );

-- 2. Ensure fn_public_render_institute_website localizes theme (including footer_layout)
--    and resolves fallback contact_social fields per tenant without hardcoding Greenwood.
CREATE OR REPLACE FUNCTION public.fn_public_render_institute_website(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_inst RECORD;
    v_cfg RECORD;
    v_theme RECORD;
    v_cms_set RECORD;
    v_campuses JSONB := '[]'::jsonb;
    v_nav_items JSONB := '[]'::jsonb;
    v_footer_menus JSONB := '{}'::jsonb;
    v_home_page RECORD;
    v_home_sections JSONB := '[]'::jsonb;
    v_pages_meta JSONB := '[]'::jsonb;
    v_news JSONB := '[]'::jsonb;
    v_announcements JSONB := '[]'::jsonb;
    v_events JSONB := '[]'::jsonb;
    v_grades JSONB := '[]'::jsonb;
    v_programmes JSONB := '[]'::jsonb;
    v_facilities JSONB := '[]'::jsonb;
    v_testimonials JSONB := '[]'::jsonb;
    v_achievements JSONB := '[]'::jsonb;
    v_gallery JSONB := '[]'::jsonb;
    v_important_dates JSONB := '[]'::jsonb;
    v_theme_json JSONB;
    v_brand_name TEXT;
    v_tagline TEXT;
    v_logo TEXT;
    v_favicon TEXT;
    v_address TEXT;
    v_phone TEXT;
    v_email TEXT;
    v_explicit BOOLEAN;
    v_contact_social JSONB;
BEGIN
    SELECT id, name, institute_code AS code, logo_url, address, phone, institute_email AS email, branding, subscription_status
    INTO v_inst
    FROM public.institutes
    WHERE id = p_institute_id AND deleted_at IS NULL
    LIMIT 1;

    IF v_inst.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Institute not found');
    END IF;

    SELECT system_name, system_title, system_logo, favicon, contact_email, contact_phone, contact_address, appearance_settings
    INTO v_cfg
    FROM public.system_configurations
    WHERE institute_id = p_institute_id
    LIMIT 1;

    SELECT * INTO v_theme
    FROM public.website_themes
    WHERE institute_id = p_institute_id AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC LIMIT 1;

    SELECT * INTO v_cms_set
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC LIMIT 1;

    v_explicit := COALESCE((v_theme.website_options ->> 'explicit_brand_override')::BOOLEAN, FALSE);

    v_brand_name := CASE
        WHEN v_explicit AND NULLIF(BTRIM(v_theme.brand_name), '') IS NOT NULL THEN v_theme.brand_name
        WHEN NULLIF(BTRIM(v_theme.brand_name), '') IS NOT NULL AND BTRIM(v_theme.brand_name) <> 'Greenwood Public School' THEN v_theme.brand_name
        ELSE COALESCE(NULLIF(BTRIM(v_inst.name), ''), NULLIF(BTRIM(v_cfg.system_name), ''), NULLIF(BTRIM(v_theme.brand_name), ''), 'Greenwood Public School')
    END;

    v_tagline := COALESCE(NULLIF(BTRIM(v_theme.tagline), ''), NULLIF(BTRIM(v_cfg.system_title), ''), 'Learn • Grow • Lead');

    v_logo := CASE
        WHEN v_explicit AND NULLIF(BTRIM(v_theme.logo_url), '') IS NOT NULL THEN v_theme.logo_url
        WHEN NULLIF(BTRIM(v_theme.logo_url), '') IS NOT NULL AND v_theme.logo_url <> '/api/v1/public/media-asset/brand_crest_logo.png' THEN v_theme.logo_url
        ELSE COALESCE(NULLIF(BTRIM(v_inst.logo_url), ''), NULLIF(BTRIM(v_cfg.system_logo), ''), NULLIF(BTRIM(v_theme.logo_url), ''), '/api/v1/public/media-asset/brand_crest_logo.png')
    END;

    v_favicon := COALESCE(NULLIF(BTRIM(v_theme.favicon_url), ''), NULLIF(BTRIM(v_cfg.favicon), ''), v_logo);

    v_address := CASE
        WHEN v_explicit AND NULLIF(BTRIM(v_theme.contact_address), '') IS NOT NULL THEN v_theme.contact_address
        WHEN NULLIF(BTRIM(v_theme.contact_address), '') IS NOT NULL AND REPLACE(BTRIM(v_theme.contact_address), '–', '-') <> 'Sector 12, Noida, UP - 201301' THEN v_theme.contact_address
        ELSE COALESCE(NULLIF(BTRIM(v_inst.address), ''), NULLIF(BTRIM(v_cfg.contact_address), ''), NULLIF(BTRIM(v_theme.contact_address), ''), 'Sector 12, Noida, UP – 201301')
    END;

    v_phone := CASE
        WHEN v_explicit AND NULLIF(BTRIM(v_theme.contact_phone), '') IS NOT NULL THEN v_theme.contact_phone
        WHEN NULLIF(BTRIM(v_theme.contact_phone), '') IS NOT NULL AND BTRIM(v_theme.contact_phone) <> '+91 120 456 7890' THEN v_theme.contact_phone
        ELSE COALESCE(NULLIF(BTRIM(v_inst.phone), ''), NULLIF(BTRIM(v_cfg.contact_phone), ''), NULLIF(BTRIM(v_theme.contact_phone), ''), '+91 120 456 7890')
    END;

    v_email := CASE
        WHEN v_explicit AND NULLIF(BTRIM(v_theme.contact_email), '') IS NOT NULL THEN v_theme.contact_email
        WHEN NULLIF(BTRIM(v_theme.contact_email), '') IS NOT NULL AND BTRIM(v_theme.contact_email) <> 'info@greenwoodschool.edu.in' THEN v_theme.contact_email
        ELSE COALESCE(NULLIF(BTRIM(v_inst.email), ''), NULLIF(BTRIM(v_cfg.contact_email), ''), NULLIF(BTRIM(v_theme.contact_email), ''), 'info@institute.edu.in')
    END;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id, 'name', c.name, 'code', c.code, 'address', c.address,
        'city', c.city, 'state', c.state, 'country', c.country, 'postal_code', c.postal_code,
        'metadata', c.metadata
    ) ORDER BY c.name), '[]'::jsonb)
    INTO v_campuses
    FROM public.campuses c
    WHERE c.institute_id = p_institute_id AND c.deleted_at IS NULL AND UPPER(COALESCE(c.status, 'ACTIVE')) = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ni.id, 'parent_id', ni.parent_id, 'label', ni.label, 'icon_name', ni.icon_name,
        'link_type', ni.link_type, 'target_url', ni.target_url, 'open_in_new_tab', ni.open_in_new_tab,
        'show_on_desktop', ni.show_on_desktop, 'show_on_mobile', ni.show_on_mobile,
        'is_highlighted', ni.is_highlighted, 'sort_order', ni.sort_order
    ) ORDER BY ni.parent_id NULLS FIRST, ni.sort_order), '[]'::jsonb)
    INTO v_nav_items
    FROM public.website_navigation_items ni
    JOIN public.website_navigation_menus nm ON nm.id = ni.menu_id
    WHERE nm.institute_id = p_institute_id AND nm.menu_key = 'header' AND nm.is_active = TRUE
      AND ni.is_visible = TRUE AND (nm.campus_id = p_campus_id OR nm.campus_id IS NULL);

    SELECT COALESCE(jsonb_object_agg(menu_key, items), '{}'::jsonb) INTO v_footer_menus FROM (
        SELECT nm.menu_key,
               COALESCE(jsonb_agg(jsonb_build_object('label', ni.label, 'target_url', ni.target_url, 'open_in_new_tab', ni.open_in_new_tab) ORDER BY ni.sort_order), '[]'::jsonb) AS items
        FROM public.website_navigation_menus nm
        JOIN public.website_navigation_items ni ON ni.menu_id = nm.id AND ni.is_visible = TRUE AND ni.parent_id IS NULL
        WHERE nm.institute_id = p_institute_id AND nm.is_active = TRUE AND nm.menu_key IN ('utility', 'footer_quick', 'footer_academics', 'footer_admissions', 'mobile')
        GROUP BY nm.menu_key
    ) m;

    SELECT id, title, subtitle, seo_title, seo_description, og_image_url, json_ld
    INTO v_home_page
    FROM public.website_pages
    WHERE institute_id = p_institute_id AND is_homepage = TRUE AND workflow_status = 'published'
      AND COALESCE(is_visible, TRUE) = TRUE AND deleted_at IS NULL
      AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC LIMIT 1;

    IF v_home_page.id IS NOT NULL THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', s.id, 'section_type', s.section_type, 'title', s.title,
            'config', s.config, 'style_config', s.style_config, 'is_visible', s.is_visible, 'sort_order', s.sort_order
        ) ORDER BY s.sort_order), '[]'::jsonb)
        INTO v_home_sections
        FROM public.website_page_sections s
        WHERE s.page_id = v_home_page.id AND s.is_visible = TRUE
          AND (s.schedule_start IS NULL OR s.schedule_start <= NOW())
          AND (s.schedule_end IS NULL OR s.schedule_end >= NOW());
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'slug', p.slug, 'title', p.title, 'subtitle', p.subtitle, 'page_group', p.page_group,
        'hero_image_url', p.hero_image_url, 'hero_icon', p.hero_icon, 'eyebrow', p.eyebrow
    ) ORDER BY p.slug), '[]'::jsonb)
    INTO v_pages_meta
    FROM public.website_pages p
    WHERE p.institute_id = p_institute_id AND p.workflow_status = 'published'
      AND COALESCE(p.is_visible, TRUE) = TRUE AND p.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_news FROM (
        SELECT id, slug, category, title, subtitle, summary, body_md, image_url, published_at, effective_date, author_name, is_featured, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'news' AND workflow_status = 'published' AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
          AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE)
        ORDER BY is_featured DESC, sort_order ASC, COALESCE(effective_date, published_at::date, created_at::date) DESC LIMIT 12
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_announcements FROM (
        SELECT id, category, title, summary, body_md, document_url, effective_date, published_at, is_featured, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'announcement' AND workflow_status = 'published' AND deleted_at IS NULL
          AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE)
        ORDER BY is_featured DESC, sort_order ASC, created_at DESC LIMIT 12
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_events FROM (
        SELECT id, title, description, event_date, COALESCE(time_label, TO_CHAR(event_time, 'HH12:MI AM')) AS event_time, venue, banner_url, category, is_registration_open
        FROM public.events
        WHERE institute_id = p_institute_id
        ORDER BY (event_date >= CURRENT_DATE) DESC, event_date ASC NULLS LAST LIMIT 24
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_grades FROM (
        SELECT id, slug, name, age_group, accent_color, icon_name, summary, description_md,
               subjects, learning_objectives, teaching_methodology, activities, assessment_approach, resources, image_url, sort_order
        FROM public.website_grades
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
        ORDER BY sort_order ASC, name ASC
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_programmes FROM (
        SELECT id, slug, name, board_curriculum, academic_level, duration, summary, image_url, is_featured
        FROM public.website_programmes
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
        ORDER BY is_featured DESC, sort_order ASC, name ASC
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_facilities FROM (
        SELECT id, slug, category, title, subtitle, summary, image_url, is_featured
        FROM public.website_facilities
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
        ORDER BY is_featured DESC, sort_order ASC LIMIT 12
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_testimonials FROM (
        SELECT id, title, subtitle, summary, body_md, author_name, image_url, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'testimonial'
          AND workflow_status = 'published' AND consent_verified = TRUE AND deleted_at IS NULL
        ORDER BY is_featured DESC, sort_order ASC LIMIT 8
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_achievements FROM (
        SELECT id, category, title, summary, image_url, effective_date, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'achievement'
          AND workflow_status = 'published' AND deleted_at IS NULL
        ORDER BY is_featured DESC, sort_order ASC, created_at DESC LIMIT 8
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_gallery FROM (
        SELECT id, slug, title, category, academic_session, cover_image_url, is_featured
        FROM public.website_gallery_albums
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
        ORDER BY is_featured DESC, sort_order ASC, created_at DESC LIMIT 6
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_important_dates FROM (
        SELECT id, category, title, summary, effective_date, expiry_date, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'important_date'
          AND workflow_status = 'published' AND deleted_at IS NULL
          AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE)
        ORDER BY effective_date ASC NULLS LAST, sort_order ASC LIMIT 8
    ) x;

    v_theme_json := CASE WHEN v_theme.id IS NOT NULL THEN to_jsonb(v_theme) ELSE jsonb_build_object(
        'primary_color', COALESCE(NULLIF(BTRIM(v_cfg.appearance_settings ->> 'primary_color'), ''), '#1D63DC'),
        'primary_dark_color', '#0B3A82', 'secondary_color', '#2563EB', 'accent_color', '#F59E0B',
        'surface_color', '#FFFFFF', 'muted_bg_color', '#F4F7FC', 'utility_bar_enabled', TRUE,
        'header_cta_label', 'Apply Now', 'header_cta_route', '/admissions/apply'
    ) END;

    v_theme_json := public.fn_public_localize_jsonb(
        v_theme_json || jsonb_build_object(
            'brand_name', v_brand_name,
            'tagline', v_tagline,
            'logo_url', v_logo,
            'favicon_url', v_favicon,
            'contact_address', v_address,
            'contact_phone', v_phone,
            'contact_email', v_email
        ),
        v_brand_name
    );

    v_contact_social := COALESCE(v_cms_set.contact_social_settings, '{}'::jsonb);
    IF NOT v_explicit THEN
        v_contact_social := v_contact_social || jsonb_build_object(
            'address', CASE WHEN REPLACE(COALESCE(v_contact_social ->> 'address', ''), '–', '-') = 'Sector 12, Noida, UP - 201301' THEN v_address ELSE COALESCE(NULLIF(v_contact_social ->> 'address', ''), v_address) END,
            'phone', CASE WHEN COALESCE(v_contact_social ->> 'phone', '') = '+91 120 456 7890' THEN v_phone ELSE COALESCE(NULLIF(v_contact_social ->> 'phone', ''), v_phone) END,
            'email', CASE WHEN COALESCE(v_contact_social ->> 'email', '') = 'info@greenwoodschool.edu.in' THEN v_email ELSE COALESCE(NULLIF(v_contact_social ->> 'email', ''), v_email) END
        );
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute', jsonb_build_object(
            'id', v_inst.id, 'name', v_brand_name, 'code', v_inst.code, 'tagline', v_tagline,
            'logo_url', v_logo, 'favicon_url', v_favicon,
            'address', v_address, 'phone', v_phone, 'email', v_email,
            'admissions_phone', COALESCE(NULLIF(BTRIM(v_theme.admissions_phone), ''), v_phone),
            'admissions_email', COALESCE(NULLIF(BTRIM(v_theme.admissions_email), ''), v_email),
            'working_hours', COALESCE(v_theme.working_hours, '[]'::jsonb),
            'map_config', COALESCE(v_theme.map_config, '{}'::jsonb)
        ),
        'theme', v_theme_json,
        'cms_settings', CASE WHEN v_cms_set.id IS NOT NULL THEN jsonb_build_object(
            'general', v_cms_set.general_settings,
            'display', v_cms_set.content_display_settings,
            'contact_social', v_contact_social,
            'seo', v_cms_set.default_seo_settings
        ) ELSE '{}'::jsonb END,
        'campuses', v_campuses,
        'navigation', v_nav_items,
        'menus', v_footer_menus,
        'pages_meta', public.fn_public_localize_jsonb(v_pages_meta, v_brand_name),
        'homepage', public.fn_public_localize_jsonb(jsonb_build_object(
            'title', v_home_page.title,
            'seo_title', v_home_page.seo_title,
            'seo_description', v_home_page.seo_description,
            'og_image_url', v_home_page.og_image_url,
            'json_ld', COALESCE(v_home_page.json_ld, '{}'::jsonb),
            'sections', v_home_sections
        ), v_brand_name),
        'feeds', public.fn_public_localize_jsonb(jsonb_build_object(
            'news', v_news, 'announcements', v_announcements, 'events', v_events,
            'grades', v_grades, 'programmes', v_programmes, 'facilities', v_facilities,
            'testimonials', v_testimonials, 'achievements', v_achievements,
            'gallery', v_gallery, 'important_dates', v_important_dates
        ), v_brand_name)
    );
END;
$$;

COMMIT;
