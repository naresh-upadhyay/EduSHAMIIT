-- ============================================================================
-- Migration 071: Dynamic Multi-Tenant Institute Branding & Content Localization
-- Ensures every institute's public portal dynamically maps its real institute
-- name, logo, address, phone, and email from public.institutes /
-- system_configurations unless explicitly overridden in Website CMS, while
-- preserving full default template data as fallback and strict tenant isolation.
-- ============================================================================
BEGIN;

-- 1. Safe tenant-aware string & JSONB localizer for seeded template text
CREATE OR REPLACE FUNCTION public.fn_public_localize_text(
    p_txt TEXT,
    p_brand_name TEXT
)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_res TEXT;
BEGIN
    IF p_txt IS NULL OR p_brand_name IS NULL OR BTRIM(p_brand_name) = '' OR LOWER(BTRIM(p_brand_name)) = 'greenwood public school' THEN
        RETURN p_txt;
    END IF;
    v_res := REPLACE(p_txt, 'Greenwood Public School', BTRIM(p_brand_name));
    v_res := REGEXP_REPLACE(v_res, '\mGreenwood\M', BTRIM(p_brand_name), 'g');
    RETURN v_res;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_localize_jsonb(
    p_val JSONB,
    p_brand_name TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_kind TEXT;
BEGIN
    IF p_val IS NULL OR p_brand_name IS NULL OR BTRIM(p_brand_name) = '' OR LOWER(BTRIM(p_brand_name)) = 'greenwood public school' THEN
        RETURN p_val;
    END IF;
    v_kind := jsonb_typeof(p_val);
    IF v_kind = 'string' THEN
        RETURN to_jsonb(public.fn_public_localize_text(p_val #>> '{}', p_brand_name));
    ELSIF v_kind = 'object' THEN
        RETURN COALESCE((
            SELECT jsonb_object_agg(k, public.fn_public_localize_jsonb(v, p_brand_name))
            FROM jsonb_each(p_val) AS t(k, v)
        ), '{}'::jsonb);
    ELSIF v_kind = 'array' THEN
        RETURN COALESCE((
            SELECT jsonb_agg(public.fn_public_localize_jsonb(elem, p_brand_name))
            FROM jsonb_array_elements(p_val) AS t(elem)
        ), '[]'::jsonb);
    ELSE
        RETURN p_val;
    END IF;
END;
$$;

-- 2. Un-shadow real institute branding when seeded placeholder values sit in website_themes
UPDATE public.website_themes wt
SET brand_name = CASE
        WHEN COALESCE((wt.website_options ->> 'explicit_brand_override')::BOOLEAN, FALSE) THEN wt.brand_name
        WHEN BTRIM(COALESCE(wt.brand_name, '')) IN ('Greenwood Public School', '') AND NULLIF(BTRIM(i.name), '') IS NOT NULL THEN NULL
        ELSE wt.brand_name
    END,
    logo_url = CASE
        WHEN COALESCE((wt.website_options ->> 'explicit_brand_override')::BOOLEAN, FALSE) THEN wt.logo_url
        WHEN BTRIM(COALESCE(wt.logo_url, '')) = '/api/v1/public/media-asset/brand_crest_logo.png' AND NULLIF(BTRIM(COALESCE(i.logo_url, sc.system_logo, '')), '') IS NOT NULL THEN NULL
        ELSE wt.logo_url
    END,
    contact_address = CASE
        WHEN COALESCE((wt.website_options ->> 'explicit_brand_override')::BOOLEAN, FALSE) THEN wt.contact_address
        WHEN BTRIM(COALESCE(wt.contact_address, '')) IN ('Sector 12, Noida, UP - 201301', 'Sector 12, Noida, UP – 201301', '') AND NULLIF(BTRIM(COALESCE(i.address, sc.contact_address, '')), '') IS NOT NULL THEN NULL
        ELSE wt.contact_address
    END,
    contact_phone = CASE
        WHEN COALESCE((wt.website_options ->> 'explicit_brand_override')::BOOLEAN, FALSE) THEN wt.contact_phone
        WHEN BTRIM(COALESCE(wt.contact_phone, '')) IN ('+91 120 456 7890', '') AND NULLIF(BTRIM(COALESCE(i.phone, sc.contact_phone, '')), '') IS NOT NULL THEN NULL
        ELSE wt.contact_phone
    END,
    contact_email = CASE
        WHEN COALESCE((wt.website_options ->> 'explicit_brand_override')::BOOLEAN, FALSE) THEN wt.contact_email
        WHEN BTRIM(COALESCE(wt.contact_email, '')) IN ('info@greenwoodschool.edu.in', '') AND NULLIF(BTRIM(COALESCE(i.institute_email, sc.contact_email, '')), '') IS NOT NULL THEN NULL
        ELSE wt.contact_email
    END,
    updated_at = NOW()
FROM public.institutes i
LEFT JOIN public.system_configurations sc ON sc.institute_id = i.id
WHERE wt.institute_id = i.id AND i.deleted_at IS NULL;

-- 3. Upgrade fn_public_render_institute_website to prioritize real institute details + localize dynamic content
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
    v_home_sections JSONB := '[]'::jsonb;
    v_news JSONB := '[]'::jsonb;
    v_events JSONB := '[]'::jsonb;
    v_announcements JSONB := '[]'::jsonb;
    v_grades JSONB := '[]'::jsonb;
    v_programmes JSONB := '[]'::jsonb;
    v_facilities JSONB := '[]'::jsonb;
    v_testimonials JSONB := '[]'::jsonb;
    v_achievements JSONB := '[]'::jsonb;
    v_gallery JSONB := '[]'::jsonb;
    v_important_dates JSONB := '[]'::jsonb;
    v_pages_meta JSONB := '[]'::jsonb;
    v_home_page RECORD;
    v_explicit BOOLEAN := FALSE;
    v_brand_name TEXT;
    v_tagline TEXT;
    v_logo TEXT;
    v_favicon TEXT;
    v_address TEXT;
    v_phone TEXT;
    v_email TEXT;
    v_theme_json JSONB;
BEGIN
    SELECT id, name, institute_code AS code, logo_url, address, phone, institute_email AS email, branding, subscription_status
    INTO v_inst
    FROM public.institutes
    WHERE id = p_institute_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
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

    v_theme_json := v_theme_json || jsonb_build_object(
        'brand_name', v_brand_name,
        'tagline', v_tagline,
        'logo_url', v_logo,
        'favicon_url', v_favicon,
        'contact_address', v_address,
        'contact_phone', v_phone,
        'contact_email', v_email
    );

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
            'contact_social', v_cms_set.contact_social_settings,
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

-- 4. Upgrade fn_public_render_institute_page to also resolve & localize institute name dynamically
CREATE OR REPLACE FUNCTION public.fn_public_render_institute_page(
    p_institute_id UUID,
    p_slug TEXT,
    p_campus_id UUID DEFAULT NULL,
    p_include_draft BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_page RECORD;
    v_sections JSONB := '[]'::jsonb;
    v_inst RECORD;
    v_theme RECORD;
    v_explicit BOOLEAN := FALSE;
    v_brand_name TEXT;
    v_clean TEXT := REGEXP_REPLACE(LOWER(BTRIM(COALESCE(p_slug, ''))), '^/+|/+$', '', 'g');
BEGIN
    IF v_clean = '' THEN v_clean := 'home'; END IF;

    SELECT * INTO v_page
    FROM public.website_pages
    WHERE institute_id = p_institute_id
      AND LOWER(slug) = v_clean
      AND deleted_at IS NULL
      AND (p_include_draft OR (workflow_status = 'published' AND COALESCE(is_visible, TRUE) = TRUE))
      AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Page not found');
    END IF;

    SELECT name INTO v_inst FROM public.institutes WHERE id = p_institute_id AND deleted_at IS NULL;
    SELECT brand_name, website_options INTO v_theme
    FROM public.website_themes
    WHERE institute_id = p_institute_id AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC LIMIT 1;

    v_explicit := COALESCE((v_theme.website_options ->> 'explicit_brand_override')::BOOLEAN, FALSE);
    v_brand_name := CASE
        WHEN v_explicit AND NULLIF(BTRIM(v_theme.brand_name), '') IS NOT NULL THEN v_theme.brand_name
        WHEN NULLIF(BTRIM(v_theme.brand_name), '') IS NOT NULL AND BTRIM(v_theme.brand_name) <> 'Greenwood Public School' THEN v_theme.brand_name
        ELSE COALESCE(NULLIF(BTRIM(v_inst.name), ''), NULLIF(BTRIM(v_theme.brand_name), ''), 'Greenwood Public School')
    END;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', s.id,
        'section_type', s.section_type,
        'title', s.title,
        'config', s.config,
        'style_config', s.style_config,
        'is_visible', s.is_visible,
        'sort_order', s.sort_order
    ) ORDER BY s.sort_order), '[]'::jsonb)
    INTO v_sections
    FROM public.website_page_sections s
    WHERE s.page_id = v_page.id
      AND (p_include_draft OR s.is_visible = TRUE)
      AND (p_include_draft OR ((s.schedule_start IS NULL OR s.schedule_start <= NOW()) AND (s.schedule_end IS NULL OR s.schedule_end >= NOW())));

    RETURN jsonb_build_object(
        'success', TRUE,
        'page', public.fn_public_localize_jsonb(to_jsonb(v_page), v_brand_name),
        'sections', public.fn_public_localize_jsonb(v_sections, v_brand_name)
    );
END;
$$;

-- 5. Upgrade fn_cms_save_theme_full so Theme & Branding saves subpage banner + marks explicit_brand_override
CREATE OR REPLACE FUNCTION public.fn_cms_save_theme_full(
    p_institute_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_res JSONB;
    v_theme_id UUID;
    v_next_ver INTEGER;
BEGIN
    v_res := public.fn_cms_upsert_theme(p_institute_id, p_payload, p_actor_id);
    v_theme_id := (v_res ->> 'id')::uuid;

    IF v_theme_id IS NOT NULL THEN
        UPDATE public.website_themes
        SET short_description = CASE WHEN p_payload ? 'short_description' THEN p_payload ->> 'short_description' ELSE short_description END,
            alt_logo_dark_url = CASE WHEN p_payload ? 'alt_logo_dark_url' THEN p_payload ->> 'alt_logo_dark_url' ELSE alt_logo_dark_url END,
            browser_tab_title = CASE WHEN p_payload ? 'browser_tab_title' THEN p_payload ->> 'browser_tab_title' ELSE browser_tab_title END,
            subpage_banner_image_url = CASE WHEN p_payload ? 'subpage_banner_image_url' AND NULLIF(BTRIM(p_payload ->> 'subpage_banner_image_url'), '') IS NOT NULL THEN p_payload ->> 'subpage_banner_image_url' ELSE subpage_banner_image_url END,
            seo_defaults = CASE WHEN p_payload ? 'seo_defaults' THEN COALESCE(p_payload -> 'seo_defaults', seo_defaults) ELSE seo_defaults END,
            typography_config = CASE WHEN p_payload ? 'typography_config' THEN COALESCE(p_payload -> 'typography_config', typography_config) ELSE typography_config END,
            component_styles = CASE WHEN p_payload ? 'component_styles' THEN COALESCE(p_payload -> 'component_styles', component_styles) ELSE component_styles END,
            layout_config = CASE WHEN p_payload ? 'layout_config' THEN COALESCE(p_payload -> 'layout_config', layout_config) ELSE layout_config END,
            website_options = COALESCE(
                CASE WHEN p_payload ? 'website_options' THEN COALESCE(p_payload -> 'website_options', website_options) ELSE website_options END,
                '{}'::jsonb
            ) || CASE
                WHEN (p_payload ? 'brand_name' OR p_payload ? 'logo_url' OR p_payload ? 'contact_address' OR p_payload ? 'contact_phone' OR p_payload ? 'contact_email')
                THEN '{"explicit_brand_override": true}'::jsonb
                ELSE '{}'::jsonb
            END,
            custom_presets = CASE WHEN p_payload ? 'custom_presets' THEN COALESCE(p_payload -> 'custom_presets', custom_presets) ELSE custom_presets END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_theme_id;

        SELECT to_jsonb(wt) INTO v_res FROM public.website_themes wt WHERE wt.id = v_theme_id;

        SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_next_ver
        FROM public.website_theme_versions WHERE theme_id = v_theme_id;

        INSERT INTO public.website_theme_versions (theme_id, institute_id, version_number, snapshot, change_note, created_by)
        VALUES (
            v_theme_id, p_institute_id, v_next_ver, v_res,
            COALESCE(NULLIF(BTRIM(p_payload ->> 'change_note'), ''), 'Theme & Branding update'),
            p_actor_id
        );
    END IF;

    RETURN v_res;
END;
$$;

COMMIT;
