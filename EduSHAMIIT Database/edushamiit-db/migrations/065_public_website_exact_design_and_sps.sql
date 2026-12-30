-- =============================================================================
-- Migration 065: Public Website Exact Design Schema Extensions + Complete
--                Stored Procedures / Functions (Zero Direct SQL in FastAPI)
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Schema Extensions for Full Dynamic Public Website + 7-Step Admissions
-- -----------------------------------------------------------------------------
ALTER TABLE public.website_themes
    ADD COLUMN IF NOT EXISTS brand_name TEXT NULL,
    ADD COLUMN IF NOT EXISTS tagline TEXT NULL,
    ADD COLUMN IF NOT EXISTS logo_url TEXT NULL,
    ADD COLUMN IF NOT EXISTS favicon_url TEXT NULL,
    ADD COLUMN IF NOT EXISTS subpage_banner_image_url TEXT NULL,
    ADD COLUMN IF NOT EXISTS contact_address TEXT NULL,
    ADD COLUMN IF NOT EXISTS contact_phone TEXT NULL,
    ADD COLUMN IF NOT EXISTS contact_email TEXT NULL,
    ADD COLUMN IF NOT EXISTS admissions_phone TEXT NULL,
    ADD COLUMN IF NOT EXISTS admissions_email TEXT NULL,
    ADD COLUMN IF NOT EXISTS working_hours JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS map_config JSONB NOT NULL DEFAULT '{}'::jsonb;

ALTER TABLE public.website_pages
    ADD COLUMN IF NOT EXISTS hero_icon TEXT NULL,
    ADD COLUMN IF NOT EXISTS eyebrow TEXT NULL,
    ADD COLUMN IF NOT EXISTS metadata JSONB NOT NULL DEFAULT '{}'::jsonb;

ALTER TABLE public.admission_applications
    ADD COLUMN IF NOT EXISTS admission_type TEXT NOT NULL DEFAULT 'New Admission',
    ADD COLUMN IF NOT EXISTS student_photo_url TEXT NULL,
    ADD COLUMN IF NOT EXISTS preferred_stream TEXT NULL,
    ADD COLUMN IF NOT EXISTS preferred_term TEXT NULL,
    ADD COLUMN IF NOT EXISTS last_reviewed_at TIMESTAMPTZ NULL;

ALTER TABLE public.admission_offers
    ADD COLUMN IF NOT EXISTS offer_number TEXT NULL,
    ADD COLUMN IF NOT EXISTS offer_valid_until DATE NULL;

-- Ensure public storage bucket for website media assets
DO $$
BEGIN
    IF to_regclass('storage.buckets') IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='storage' AND table_name='buckets' AND column_name='allowed_mime_types') THEN
            INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
            VALUES (
                'website-media',
                'website-media',
                TRUE,
                10485760,
                ARRAY['image/png', 'image/jpeg', 'image/webp', 'image/svg+xml', 'application/pdf']
            )
            ON CONFLICT (id) DO UPDATE SET public = TRUE;
        ELSIF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='storage' AND table_name='buckets' AND column_name='public') THEN
            INSERT INTO storage.buckets (id, name, public)
            VALUES ('website-media', 'website-media', TRUE)
            ON CONFLICT (id) DO UPDATE SET public = TRUE;
        ELSE
            INSERT INTO storage.buckets (id, name)
            VALUES ('website-media', 'website-media')
            ON CONFLICT (id) DO NOTHING;
        END IF;
    END IF;
END $$;

-- Ensure public.events has time_label / banner_url / category / is_registration_open if missing
ALTER TABLE public.events
    ADD COLUMN IF NOT EXISTS time_label TEXT NULL,
    ADD COLUMN IF NOT EXISTS category TEXT NULL,
    ADD COLUMN IF NOT EXISTS banner_url TEXT NULL,
    ADD COLUMN IF NOT EXISTS gradient_colors JSONB NULL,
    ADD COLUMN IF NOT EXISTS is_registration_open BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS registration_deadline TIMESTAMPTZ NULL,
    ADD COLUMN IF NOT EXISTS max_participants INTEGER NULL,
    ADD COLUMN IF NOT EXISTS current_participants INTEGER NOT NULL DEFAULT 0;

-- -----------------------------------------------------------------------------
-- 2. Updated Atomic Public Website Bundle & Page Renderers
-- -----------------------------------------------------------------------------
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
    v_campuses JSONB := '[]'::jsonb;
    v_nav_items JSONB := '[]'::jsonb;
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
    v_brand_name TEXT;
    v_tagline TEXT;
    v_logo TEXT;
    v_favicon TEXT;
    v_address TEXT;
    v_phone TEXT;
    v_email TEXT;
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

    SELECT *
    INTO v_theme
    FROM public.website_themes
    WHERE institute_id = p_institute_id
      AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC
    LIMIT 1;

    v_brand_name := COALESCE(NULLIF(BTRIM(v_theme.brand_name), ''), NULLIF(BTRIM(v_cfg.system_name), ''), v_inst.name);
    v_tagline := COALESCE(NULLIF(BTRIM(v_theme.tagline), ''), NULLIF(BTRIM(v_cfg.system_title), ''), '');
    v_logo := COALESCE(NULLIF(BTRIM(v_theme.logo_url), ''), NULLIF(BTRIM(v_cfg.system_logo), ''), v_inst.logo_url);
    v_favicon := COALESCE(NULLIF(BTRIM(v_theme.favicon_url), ''), NULLIF(BTRIM(v_cfg.favicon), ''), v_logo);
    v_address := COALESCE(NULLIF(BTRIM(v_theme.contact_address), ''), NULLIF(BTRIM(v_cfg.contact_address), ''), v_inst.address);
    v_phone := COALESCE(NULLIF(BTRIM(v_theme.contact_phone), ''), NULLIF(BTRIM(v_cfg.contact_phone), ''), v_inst.phone);
    v_email := COALESCE(NULLIF(BTRIM(v_theme.contact_email), ''), NULLIF(BTRIM(v_cfg.contact_email), ''), v_inst.email);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id,
        'name', c.name,
        'code', c.code,
        'address', c.address,
        'city', c.city,
        'state', c.state,
        'country', c.country,
        'postal_code', c.postal_code,
        'metadata', c.metadata
    ) ORDER BY c.name), '[]'::jsonb)
    INTO v_campuses
    FROM public.campuses c
    WHERE c.institute_id = p_institute_id
      AND c.deleted_at IS NULL
      AND UPPER(COALESCE(c.status, 'ACTIVE')) = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ni.id,
        'parent_id', ni.parent_id,
        'label', ni.label,
        'icon_name', ni.icon_name,
        'link_type', ni.link_type,
        'target_url', ni.target_url,
        'open_in_new_tab', ni.open_in_new_tab,
        'show_on_desktop', ni.show_on_desktop,
        'show_on_mobile', ni.show_on_mobile,
        'is_highlighted', ni.is_highlighted,
        'sort_order', ni.sort_order
    ) ORDER BY ni.parent_id NULLS FIRST, ni.sort_order), '[]'::jsonb)
    INTO v_nav_items
    FROM public.website_navigation_items ni
    JOIN public.website_navigation_menus nm ON nm.id = ni.menu_id
    WHERE nm.institute_id = p_institute_id
      AND nm.menu_key = 'header'
      AND nm.is_active = TRUE
      AND ni.is_visible = TRUE
      AND (nm.campus_id = p_campus_id OR nm.campus_id IS NULL);

    SELECT id, title, subtitle, seo_title, seo_description, og_image_url, json_ld
    INTO v_home_page
    FROM public.website_pages
    WHERE institute_id = p_institute_id
      AND is_homepage = TRUE
      AND workflow_status = 'published'
      AND deleted_at IS NULL
      AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC
    LIMIT 1;

    IF v_home_page.id IS NOT NULL THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', s.id,
            'section_type', s.section_type,
            'title', s.title,
            'config', s.config,
            'style_config', s.style_config,
            'sort_order', s.sort_order
        ) ORDER BY s.sort_order), '[]'::jsonb)
        INTO v_home_sections
        FROM public.website_page_sections s
        WHERE s.page_id = v_home_page.id
          AND s.is_visible = TRUE
          AND (s.schedule_start IS NULL OR s.schedule_start <= NOW())
          AND (s.schedule_end IS NULL OR s.schedule_end >= NOW());
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'slug', p.slug,
        'title', p.title,
        'subtitle', p.subtitle,
        'page_group', p.page_group,
        'hero_image_url', p.hero_image_url,
        'hero_icon', p.hero_icon,
        'eyebrow', p.eyebrow
    ) ORDER BY p.slug), '[]'::jsonb)
    INTO v_pages_meta
    FROM public.website_pages p
    WHERE p.institute_id = p_institute_id
      AND p.workflow_status = 'published'
      AND p.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_news FROM (
        SELECT id, slug, category, title, subtitle, summary, body_md, image_url, published_at, effective_date, author_name, is_featured, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'news'
          AND workflow_status = 'published' AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
          AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE)
        ORDER BY is_featured DESC, sort_order ASC, COALESCE(effective_date, published_at::date, created_at::date) DESC
        LIMIT 12
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_announcements FROM (
        SELECT id, category, title, summary, body_md, document_url, effective_date, published_at, is_featured, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'announcement'
          AND workflow_status = 'published' AND deleted_at IS NULL
          AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE)
        ORDER BY is_featured DESC, sort_order ASC, created_at DESC
        LIMIT 12
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_events FROM (
        SELECT id, title, description, event_date, COALESCE(time_label, TO_CHAR(event_time, 'HH12:MI AM')) AS event_time, venue, banner_url, category, is_registration_open
        FROM public.events
        WHERE institute_id = p_institute_id
        ORDER BY (event_date >= CURRENT_DATE) DESC, event_date ASC NULLS LAST
        LIMIT 24
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_grades FROM (
        SELECT id, slug, name, age_group, accent_color, icon_name, summary, description_md,
               subjects, learning_objectives, teaching_methodology, activities, assessment_approach, resources, image_url, sort_order
        FROM public.website_grades
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
        ORDER BY sort_order ASC, name ASC
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_programmes FROM (
        SELECT id, slug, name, board_curriculum, academic_level, duration, summary, description_md,
               subjects, learning_outcomes, eligibility, min_age_years, max_age_years, required_documents,
               image_url, brochure_url, is_featured, sort_order
        FROM public.website_programmes
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
        ORDER BY sort_order ASC, is_featured DESC, name ASC
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_facilities FROM (
        SELECT id, slug, category, title, subtitle, summary, description_md, highlights, safety_notes,
               image_url, gallery_urls, virtual_tour_url, is_featured, metadata, sort_order
        FROM public.website_facilities
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
        ORDER BY sort_order ASC, is_featured DESC
        LIMIT 40
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_testimonials FROM (
        SELECT id, title, subtitle, summary, body_md, author_name, image_url, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'testimonial'
          AND workflow_status = 'published' AND consent_verified = TRUE AND deleted_at IS NULL
        ORDER BY is_featured DESC, sort_order ASC
        LIMIT 12
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_achievements FROM (
        SELECT id, category, title, subtitle, summary, body_md, image_url, effective_date, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'achievement'
          AND workflow_status = 'published' AND deleted_at IS NULL
        ORDER BY is_featured DESC, sort_order ASC, created_at DESC
        LIMIT 20
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_gallery FROM (
        SELECT id, slug, title, category, academic_session, description, cover_image_url, is_featured
        FROM public.website_gallery_albums
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
        ORDER BY is_featured DESC, sort_order ASC, created_at DESC
        LIMIT 20
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_important_dates FROM (
        SELECT id, category, title, subtitle, summary, effective_date, expiry_date, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'important_date'
          AND workflow_status = 'published' AND deleted_at IS NULL
          AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE - INTERVAL '365 days')
        ORDER BY sort_order ASC, effective_date ASC NULLS LAST
        LIMIT 20
    ) x;

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute', jsonb_build_object(
            'id', v_inst.id,
            'name', v_brand_name,
            'code', v_inst.code,
            'tagline', v_tagline,
            'logo_url', v_logo,
            'favicon_url', v_favicon,
            'address', v_address,
            'phone', v_phone,
            'email', v_email,
            'admissions_phone', COALESCE(NULLIF(BTRIM(v_theme.admissions_phone), ''), v_phone),
            'admissions_email', COALESCE(NULLIF(BTRIM(v_theme.admissions_email), ''), v_email),
            'working_hours', COALESCE(v_theme.working_hours, '[]'::jsonb),
            'map_config', COALESCE(v_theme.map_config, '{}'::jsonb)
        ),
        'theme', CASE WHEN v_theme.id IS NOT NULL THEN to_jsonb(v_theme) ELSE jsonb_build_object(
            'primary_color', COALESCE(NULLIF(BTRIM(v_cfg.appearance_settings ->> 'primary_color'), ''), '#1D63DC'),
            'primary_dark_color', '#0B3A82',
            'secondary_color', '#2563EB',
            'accent_color', '#F59E0B',
            'surface_color', '#FFFFFF',
            'muted_bg_color', '#F4F7FC',
            'utility_bar_enabled', TRUE,
            'header_cta_label', 'Apply Now',
            'header_cta_route', '/admissions/apply',
            'subpage_banner_image_url', NULL,
            'portal_login_links', '[
                {"label": "Parent Login", "route": "/login?role=parent", "icon": "family_restroom"},
                {"label": "Student Login", "route": "/login?role=student", "icon": "school"},
                {"label": "Staff Login", "route": "/login?role=teacher", "icon": "badge"}
            ]'::jsonb
        ) END,
        'campuses', v_campuses,
        'navigation', v_nav_items,
        'pages_meta', v_pages_meta,
        'homepage', jsonb_build_object(
            'title', v_home_page.title,
            'seo_title', v_home_page.seo_title,
            'seo_description', v_home_page.seo_description,
            'og_image_url', v_home_page.og_image_url,
            'json_ld', COALESCE(v_home_page.json_ld, '{}'::jsonb),
            'sections', v_home_sections
        ),
        'feeds', jsonb_build_object(
            'news', v_news,
            'announcements', v_announcements,
            'events', v_events,
            'grades', v_grades,
            'programmes', v_programmes,
            'facilities', v_facilities,
            'testimonials', v_testimonials,
            'achievements', v_achievements,
            'gallery', v_gallery,
            'important_dates', v_important_dates
        )
    );
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Public Website Stored Procedures (Replacing all direct SQL in FastAPI)
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.fn_public_resolve_local_institute()
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_row RECORD;
BEGIN
    SELECT id::text AS institute_id, name AS institute_name, institute_code
    INTO v_row
    FROM public.institutes
    WHERE deleted_at IS NULL
      AND LOWER(COALESCE(subscription_status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
    ORDER BY created_at ASC
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'No active institute configured for this host');
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', v_row.institute_id,
        'institute_name', v_row.institute_name,
        'institute_code', v_row.institute_code
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_ensure_seeded(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_has BOOLEAN;
BEGIN
    SELECT EXISTS(
        SELECT 1 FROM public.website_pages
        WHERE institute_id = p_institute_id AND is_homepage = TRUE AND deleted_at IS NULL
    ) INTO v_has;

    IF NOT v_has THEN
        RETURN public.fn_website_seed_defaults(p_institute_id);
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'already_seeded', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_navigation(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL,
    p_menu_key TEXT DEFAULT 'header'
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_items JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ni.id::text,
        'parent_id', ni.parent_id::text,
        'label', ni.label,
        'icon_name', ni.icon_name,
        'link_type', ni.link_type,
        'target_url', ni.target_url,
        'open_in_new_tab', ni.open_in_new_tab,
        'show_on_desktop', ni.show_on_desktop,
        'show_on_mobile', ni.show_on_mobile,
        'is_highlighted', ni.is_highlighted,
        'sort_order', ni.sort_order
    ) ORDER BY ni.parent_id NULLS FIRST, ni.sort_order ASC), '[]'::jsonb)
    INTO v_items
    FROM public.website_navigation_items ni
    JOIN public.website_navigation_menus nm ON nm.id = ni.menu_id
    WHERE nm.institute_id = p_institute_id
      AND nm.menu_key = COALESCE(NULLIF(BTRIM(p_menu_key), ''), 'header')
      AND nm.is_active = TRUE
      AND ni.is_visible = TRUE
      AND (nm.campus_id = p_campus_id OR nm.campus_id IS NULL);

    RETURN jsonb_build_object('menu_key', COALESCE(p_menu_key, 'header'), 'items', v_items);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_redirect(
    p_institute_id UUID,
    p_slug TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_clean TEXT := LOWER(TRIM(BOTH '/' FROM COALESCE(p_slug, '')));
    v_row RECORD;
BEGIN
    SELECT to_path, status_code
    INTO v_row
    FROM public.website_redirects
    WHERE institute_id = p_institute_id AND is_active = TRUE
      AND (LOWER(from_path) = '/' || v_clean OR LOWER(from_path) = v_clean)
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    RETURN jsonb_build_object('to_path', v_row.to_path, 'status_code', v_row.status_code);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_content_list(
    p_institute_id UUID,
    p_content_type TEXT,
    p_campus_id UUID DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_limit INTEGER DEFAULT 50
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_type TEXT := LOWER(BTRIM(COALESCE(p_content_type, '')));
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_like TEXT := CASE WHEN NULLIF(BTRIM(COALESCE(p_search, '')), '') IS NOT NULL
                        THEN '%' || BTRIM(p_search) || '%' ELSE NULL END;
    v_lim INTEGER := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
    v_items JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT id::text AS id, content_type, category, slug, title, subtitle, summary,
               body_md, image_url, document_url, external_url, author_name,
               version_label, effective_date, expiry_date, is_featured, metadata, published_at
        FROM public.website_content_items
        WHERE institute_id = p_institute_id
          AND content_type = v_type
          AND workflow_status = 'published'
          AND deleted_at IS NULL
          AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE)
          AND (v_type <> 'testimonial' OR consent_verified = TRUE)
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
          AND (v_cat IS NULL OR LOWER(COALESCE(category, '')) = v_cat)
          AND (v_like IS NULL OR title ILIKE v_like OR COALESCE(summary, '') ILIKE v_like OR COALESCE(body_md, '') ILIKE v_like)
        ORDER BY is_featured DESC, sort_order ASC, COALESCE(effective_date, created_at::date) DESC
        LIMIT v_lim
    ) t;

    RETURN jsonb_build_object('items', v_items, 'count', jsonb_array_length(v_items));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_news_detail(
    p_institute_id UUID,
    p_slug TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_row RECORD;
BEGIN
    SELECT id::text AS id, content_type, category, slug, title, subtitle, summary,
           body_md, image_url, document_url, external_url, author_name,
           effective_date, published_at, metadata
    INTO v_row
    FROM public.website_content_items
    WHERE institute_id = p_institute_id
      AND content_type IN ('news', 'announcement')
      AND workflow_status = 'published'
      AND deleted_at IS NULL
      AND (LOWER(slug) = LOWER(BTRIM(p_slug)) OR id::text = BTRIM(p_slug))
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_events(
    p_institute_id UUID,
    p_category TEXT DEFAULT NULL,
    p_limit INTEGER DEFAULT 50
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_lim INTEGER := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
    v_events JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
    INTO v_events
    FROM (
        SELECT id::text AS id, title, description, event_date, COALESCE(time_label, TO_CHAR(event_time, 'HH12:MI AM')) AS event_time,
               venue, banner_url, gradient_colors, category, is_registration_open,
               registration_deadline, max_participants, current_participants
        FROM public.events
        WHERE institute_id = p_institute_id
          AND (v_cat IS NULL OR LOWER(COALESCE(category, '')) = v_cat)
        ORDER BY (event_date >= CURRENT_DATE) DESC, event_date ASC NULLS LAST
        LIMIT v_lim
    ) t;

    RETURN jsonb_build_object('events', v_events, 'count', jsonb_array_length(v_events));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_academics(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_progs JSONB := '[]'::jsonb;
    v_grades JSONB := '[]'::jsonb;
    v_classes JSONB := '[]'::jsonb;
    v_teaching JSONB := '[]'::jsonb;
    v_support JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_progs FROM (
        SELECT id::text AS id, slug, name, board_curriculum, academic_level, duration,
               summary, description_md, subjects, learning_outcomes, eligibility,
               min_age_years, max_age_years, required_documents, image_url, brochure_url, is_featured
        FROM public.website_programmes
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
        ORDER BY sort_order ASC, is_featured DESC, name ASC
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_grades FROM (
        SELECT id::text AS id, slug, name, age_group, accent_color, icon_name, summary,
               description_md, subjects, learning_objectives, teaching_methodology,
               activities, assessment_approach, resources, image_url, sort_order
        FROM public.website_grades
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
        ORDER BY sort_order ASC, name ASC
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_classes FROM (
        SELECT id::text AS id, name, code, stage, academic_year
        FROM public.academic_classes
        WHERE institute_id = p_institute_id AND deleted_at IS NULL AND UPPER(COALESCE(status, 'ACTIVE')) = 'ACTIVE'
        ORDER BY display_order ASC, name ASC
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_teaching FROM (
        SELECT id::text AS id, category, title, subtitle, summary, body_md, image_url, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'teaching_item'
          AND workflow_status = 'published' AND deleted_at IS NULL
        ORDER BY sort_order ASC
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_support FROM (
        SELECT id::text AS id, category, title, subtitle, summary, body_md, image_url, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'support_service'
          AND workflow_status = 'published' AND deleted_at IS NULL
        ORDER BY sort_order ASC
    ) t;

    RETURN jsonb_build_object(
        'programmes', v_progs,
        'grades', v_grades,
        'classes', v_classes,
        'teaching_items', v_teaching,
        'support_services', v_support
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_admissions(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_progs JSONB := '[]'::jsonb;
    v_fees JSONB := '[]'::jsonb;
    v_docs JSONB := '[]'::jsonb;
    v_dates JSONB := '[]'::jsonb;
    v_downloads JSONB := '[]'::jsonb;
    v_faqs JSONB := '[]'::jsonb;
    v_classes JSONB := '[]'::jsonb;
    v_campuses JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_progs FROM (
        SELECT id::text AS id, slug, name, board_curriculum, academic_level, eligibility,
               min_age_years, max_age_years, required_documents, summary
        FROM public.website_programmes
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
        ORDER BY sort_order ASC, name ASC
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_fees FROM (
        SELECT id::text AS id, fee_name, fee_type, class_grade, billing_cycle,
               amount, description, is_mandatory, frequency_type
        FROM public.student_fee_structures
        WHERE institute_id = p_institute_id AND UPPER(COALESCE(status, 'ACTIVE')) = 'ACTIVE'
        ORDER BY class_grade ASC, fee_type ASC, fee_name ASC
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_docs FROM (
        SELECT id::text AS id, programme_id::text AS programme_id, grade_label,
               doc_code, doc_label, description, allowed_mimes, max_size_mb, is_mandatory, sort_order
        FROM public.admission_document_requirements
        WHERE institute_id = p_institute_id
        ORDER BY sort_order ASC, doc_label ASC
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_dates FROM (
        SELECT id::text AS id, category, title, subtitle, summary, effective_date, expiry_date, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'important_date'
          AND workflow_status = 'published' AND deleted_at IS NULL
          AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE - INTERVAL '365 days')
        ORDER BY sort_order ASC, effective_date ASC NULLS LAST
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_downloads FROM (
        SELECT id::text AS id, category, title, subtitle, summary, document_url, version_label, effective_date, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'download'
          AND workflow_status = 'published' AND deleted_at IS NULL
        ORDER BY sort_order ASC, title ASC
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_faqs FROM (
        SELECT id::text AS id, category, title AS question, body_md AS answer, is_featured, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'faq'
          AND workflow_status = 'published' AND deleted_at IS NULL
        ORDER BY sort_order ASC, is_featured DESC
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_classes FROM (
        SELECT id::text AS id, name, stage, academic_year
        FROM public.academic_classes
        WHERE institute_id = p_institute_id AND deleted_at IS NULL AND UPPER(COALESCE(status, 'ACTIVE')) = 'ACTIVE'
        ORDER BY display_order ASC, name ASC
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_campuses FROM (
        SELECT id::text AS id, name, code, address, city, state
        FROM public.campuses
        WHERE institute_id = p_institute_id AND deleted_at IS NULL AND UPPER(COALESCE(status, 'ACTIVE')) = 'ACTIVE'
          AND (p_campus_id IS NULL OR id = p_campus_id)
        ORDER BY name ASC
    ) t;

    RETURN jsonb_build_object(
        'programmes', v_progs,
        'classes', v_classes,
        'campuses', v_campuses,
        'fee_structure', v_fees,
        'document_requirements', v_docs,
        'important_dates', v_dates,
        'downloads', v_downloads,
        'faqs', v_faqs
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_facilities(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL,
    p_category TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_list JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
    INTO v_list
    FROM (
        SELECT id::text AS id, campus_id::text AS campus_id, slug, category, title,
               subtitle, summary, description_md, highlights, safety_notes,
               image_url, gallery_urls, virtual_tour_url, is_featured, metadata, sort_order
        FROM public.website_facilities
        WHERE institute_id = p_institute_id
          AND is_published = TRUE AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
          AND (v_cat IS NULL OR LOWER(category) = v_cat)
        ORDER BY sort_order ASC, is_featured DESC, title ASC
    ) t;

    RETURN jsonb_build_object('facilities', v_list, 'count', jsonb_array_length(v_list));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_campus_life(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL,
    p_section_type TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_sec TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_section_type, ''))), '');
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_list JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
    INTO v_list
    FROM (
        SELECT id::text AS id, campus_id::text AS campus_id, section_type, category, sub_type,
               title, summary, description_md, coordinator_name, schedule_text, eligibility,
               achievements, impact_stats, image_url, gallery_urls, is_featured, metadata, sort_order
        FROM public.website_campus_life_items
        WHERE institute_id = p_institute_id
          AND is_published = TRUE AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
          AND (v_sec IS NULL OR LOWER(section_type) = v_sec)
          AND (v_cat IS NULL OR LOWER(COALESCE(category, '')) = v_cat)
        ORDER BY sort_order ASC, is_featured DESC, title ASC
    ) t;

    RETURN jsonb_build_object('items', v_list, 'count', jsonb_array_length(v_list));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_galleries(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_academic_session TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_sess TEXT := NULLIF(BTRIM(COALESCE(p_academic_session, '')), '');
    v_albums JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
    INTO v_albums
    FROM (
        SELECT a.id::text AS id, a.slug, a.title, a.category, a.academic_session,
               a.description, a.cover_image_url, a.is_featured,
               (SELECT COUNT(*) FROM public.website_gallery_media m WHERE m.album_id = a.id AND m.consent_verified = TRUE) AS media_count,
               (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                   'id', m.id::text, 'media_type', m.media_type, 'media_url', m.media_url,
                   'thumbnail_url', m.thumbnail_url, 'caption', m.caption, 'alt_text', m.alt_text
               ) ORDER BY m.sort_order ASC), '[]'::jsonb)
                FROM public.website_gallery_media m WHERE m.album_id = a.id AND m.consent_verified = TRUE) AS media
        FROM public.website_gallery_albums a
        WHERE a.institute_id = p_institute_id AND a.is_published = TRUE AND a.deleted_at IS NULL
          AND (p_campus_id IS NULL OR a.campus_id IS NULL OR a.campus_id = p_campus_id)
          AND (v_cat IS NULL OR LOWER(COALESCE(a.category, '')) = v_cat)
          AND (v_sess IS NULL OR a.academic_session = v_sess)
        ORDER BY a.sort_order ASC, a.is_featured DESC, a.created_at DESC
    ) t;

    RETURN jsonb_build_object('albums', v_albums);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_gallery_detail(
    p_institute_id UUID,
    p_slug TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_album RECORD;
    v_media JSONB := '[]'::jsonb;
BEGIN
    SELECT id::text AS id, slug, title, category, academic_session, description, cover_image_url
    INTO v_album
    FROM public.website_gallery_albums
    WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
      AND (LOWER(slug) = LOWER(BTRIM(p_slug)) OR id::text = BTRIM(p_slug))
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id::text, 'media_type', media_type, 'media_url', media_url,
        'thumbnail_url', thumbnail_url, 'caption', caption, 'alt_text', alt_text, 'sort_order', sort_order
    ) ORDER BY sort_order ASC, created_at ASC), '[]'::jsonb)
    INTO v_media
    FROM public.website_gallery_media
    WHERE album_id = v_album.id::uuid AND consent_verified = TRUE;

    RETURN to_jsonb(v_album) || jsonb_build_object('media', v_media);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_contact_info(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cfg RECORD;
    v_theme RECORD;
    v_campuses JSONB := '[]'::jsonb;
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

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id::text, 'name', name, 'code', code, 'address', address,
        'city', city, 'state', state, 'country', country, 'postal_code', postal_code, 'metadata', metadata
    ) ORDER BY name ASC), '[]'::jsonb)
    INTO v_campuses
    FROM public.campuses
    WHERE institute_id = p_institute_id AND deleted_at IS NULL AND UPPER(COALESCE(status, 'ACTIVE')) = 'ACTIVE';

    RETURN jsonb_build_object(
        'institute_name', COALESCE(NULLIF(BTRIM(v_theme.brand_name), ''), v_cfg.name),
        'email', COALESCE(NULLIF(BTRIM(v_theme.contact_email), ''), v_cfg.contact_email, v_cfg.email),
        'phone', COALESCE(NULLIF(BTRIM(v_theme.contact_phone), ''), v_cfg.contact_phone, v_cfg.phone),
        'address', COALESCE(NULLIF(BTRIM(v_theme.contact_address), ''), v_cfg.contact_address, v_cfg.address),
        'admissions_email', COALESCE(NULLIF(BTRIM(v_theme.admissions_email), ''), v_theme.contact_email, v_cfg.contact_email, v_cfg.email),
        'admissions_phone', COALESCE(NULLIF(BTRIM(v_theme.admissions_phone), ''), v_theme.contact_phone, v_cfg.contact_phone, v_cfg.phone),
        'working_hours', COALESCE(v_theme.working_hours, '[]'::jsonb),
        'social_links', COALESCE(v_theme.social_links, '[]'::jsonb),
        'map_config', COALESCE(v_theme.map_config, '{}'::jsonb),
        'live_chat_info', v_cfg.live_chat_info,
        'campuses', v_campuses
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_subscribe_newsletter(
    p_institute_id UUID,
    p_email TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    INSERT INTO public.website_newsletter_subscriptions (institute_id, email, is_active)
    VALUES (p_institute_id, LOWER(BTRIM(p_email)), TRUE)
    ON CONFLICT (institute_id, LOWER(email)) DO UPDATE SET is_active = TRUE;

    RETURN jsonb_build_object('success', TRUE, 'message', 'Subscribed successfully');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_form(
    p_institute_id UUID,
    p_slug TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_form RECORD;
    v_fields JSONB := '[]'::jsonb;
BEGIN
    SELECT id::text AS id, slug, title, description, submit_label, success_message
    INTO v_form
    FROM public.website_form_definitions
    WHERE institute_id = p_institute_id AND LOWER(slug) = LOWER(BTRIM(p_slug)) AND is_active = TRUE
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id::text, 'field_key', field_key, 'label', label, 'field_type', field_type,
        'placeholder', placeholder, 'options', options, 'is_required', is_required, 'sort_order', sort_order
    ) ORDER BY sort_order ASC), '[]'::jsonb)
    INTO v_fields
    FROM public.website_form_fields
    WHERE form_id = v_form.id::uuid;

    RETURN to_jsonb(v_form) || jsonb_build_object('fields', v_fields);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_submit_form(
    p_institute_id UUID,
    p_slug TEXT,
    p_payload JSONB,
    p_submitter_ip TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_form RECORD;
    v_f RECORD;
    v_sub_id UUID;
    v_val TEXT;
    v_email TEXT;
BEGIN
    SELECT id, success_message
    INTO v_form
    FROM public.website_form_definitions
    WHERE institute_id = p_institute_id AND LOWER(slug) = LOWER(BTRIM(p_slug)) AND is_active = TRUE
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Form not found', 'status_code', 404);
    END IF;

    FOR v_f IN SELECT field_key, label, is_required FROM public.website_form_fields WHERE form_id = v_form.id ORDER BY sort_order ASC LOOP
        v_val := NULLIF(BTRIM(COALESCE(p_payload ->> v_f.field_key, '')), '');
        IF v_f.is_required AND v_val IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', v_f.label || ' is required', 'status_code', 400);
        END IF;
    END LOOP;

    v_email := NULLIF(LOWER(BTRIM(COALESCE(p_payload ->> 'email', ''))), '');
    INSERT INTO public.website_form_submissions (institute_id, form_id, payload, submitter_email, submitter_ip)
    VALUES (p_institute_id, v_form.id, COALESCE(p_payload, '{}'::jsonb), v_email, LEFT(COALESCE(p_submitter_ip, 'unknown'), 64))
    RETURNING id INTO v_sub_id;

    RETURN jsonb_build_object('success', TRUE, 'submission_id', v_sub_id::text, 'message', v_form.success_message);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_track_analytics(
    p_institute_id UUID,
    p_campus_id UUID,
    p_event_type TEXT,
    p_page_path TEXT,
    p_referrer TEXT,
    p_device_type TEXT,
    p_session_hash TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    INSERT INTO public.website_analytics_events (
        institute_id, campus_id, event_type, page_path, referrer, device_type, session_hash
    ) VALUES (
        p_institute_id,
        p_campus_id,
        LEFT(COALESCE(NULLIF(BTRIM(p_event_type), ''), 'page_view'), 64),
        LEFT(COALESCE(NULLIF(BTRIM(p_page_path), ''), '/'), 500),
        NULLIF(LEFT(COALESCE(p_referrer, ''), 500), ''),
        NULLIF(LEFT(COALESCE(p_device_type, ''), 32), ''),
        LEFT(COALESCE(p_session_hash, ''), 64)
    );
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_sitemap_slugs(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_slugs JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('slug', slug, 'updated_at', updated_at)), '[]'::jsonb)
    INTO v_slugs
    FROM public.website_pages
    WHERE institute_id = p_institute_id AND workflow_status = 'published' AND deleted_at IS NULL AND is_homepage = FALSE;
    RETURN v_slugs;
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. Public Admissions Stored Procedures (Replacing all direct SQL in FastAPI)
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.fn_admission_create_draft(
    p_institute_id UUID,
    p_campus_id UUID,
    p_academic_session TEXT,
    p_programme_id UUID,
    p_applying_grade TEXT,
    p_applicant_info JSONB,
    p_app_number TEXT,
    p_token_hash TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_row public.admission_applications%ROWTYPE;
    v_name TEXT := LEFT(BTRIM(COALESCE(p_applicant_info ->> 'full_name', '')), 150);
    v_dob TEXT := NULLIF(BTRIM(COALESCE(p_applicant_info ->> 'dob', '')), '');
    v_email TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_applicant_info ->> 'email', ''))), '');
    v_phone TEXT := NULLIF(BTRIM(COALESCE(p_applicant_info ->> 'phone', '')), '');
    v_adm_type TEXT := COALESCE(NULLIF(BTRIM(p_applicant_info ->> 'admission_type'), ''), 'New Admission');
BEGIN
    INSERT INTO public.admission_applications (
        institute_id, campus_id, application_number, tracking_token_hash,
        academic_session, programme_id, applying_grade, admission_type, current_step, status,
        applicant_info, applicant_full_name, applicant_email, applicant_phone, applicant_dob
    ) VALUES (
        p_institute_id, p_campus_id, p_app_number, p_token_hash,
        LEFT(COALESCE(NULLIF(BTRIM(p_academic_session), ''), '2026-27'), 32),
        p_programme_id,
        NULLIF(LEFT(BTRIM(COALESCE(p_applying_grade, '')), 100), ''),
        v_adm_type,
        1, 'draft',
        COALESCE(p_applicant_info, '{}'::jsonb),
        v_name, LEFT(v_email, 200), LEFT(v_phone, 40),
        CASE WHEN v_dob IS NOT NULL AND v_dob ~ '^\d{4}-\d{2}-\d{2}' THEN SUBSTRING(v_dob, 1, 10)::date ELSE NULL END
    )
    RETURNING * INTO v_row;

    INSERT INTO public.admission_application_timeline (
        institute_id, application_id, status, title, description, is_public
    ) VALUES (
        p_institute_id, v_row.id, 'draft', 'Application Started', 'Draft application created online.', TRUE
    );

    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admission_get_by_number(
    p_institute_id UUID,
    p_app_number TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_row public.admission_applications%ROWTYPE;
BEGIN
    SELECT * INTO v_row
    FROM public.admission_applications
    WHERE institute_id = p_institute_id
      AND UPPER(application_number) = UPPER(BTRIM(p_app_number))
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admission_update_draft(
    p_institute_id UUID,
    p_app_number TEXT,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_row public.admission_applications%ROWTYPE;
    v_ai JSONB;
    v_pi JSONB;
    v_dob TEXT;
BEGIN
    SELECT * INTO v_row
    FROM public.admission_applications
    WHERE institute_id = p_institute_id
      AND UPPER(application_number) = UPPER(BTRIM(p_app_number))
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Admission application not found', 'status_code', 404);
    END IF;

    IF v_row.status NOT IN ('draft', 'documents_required') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Application is already submitted and cannot be edited directly', 'status_code', 409);
    END IF;

    v_ai := CASE WHEN p_payload ? 'applicant_info' AND jsonb_typeof(p_payload -> 'applicant_info') = 'object'
                 THEN p_payload -> 'applicant_info' ELSE v_row.applicant_info END;
    v_pi := CASE WHEN p_payload ? 'parent_info' AND jsonb_typeof(p_payload -> 'parent_info') = 'object'
                 THEN p_payload -> 'parent_info' ELSE v_row.parent_info END;
    v_dob := NULLIF(BTRIM(COALESCE(v_ai ->> 'dob', '')), '');

    UPDATE public.admission_applications
    SET applicant_info = v_ai,
        parent_info = v_pi,
        address_info = CASE WHEN p_payload ? 'address_info' AND jsonb_typeof(p_payload -> 'address_info') = 'object'
                            THEN p_payload -> 'address_info' ELSE address_info END,
        academic_background = CASE WHEN p_payload ? 'academic_background' AND jsonb_typeof(p_payload -> 'academic_background') = 'object'
                                   THEN p_payload -> 'academic_background' ELSE academic_background END,
        additional_info = CASE WHEN p_payload ? 'additional_info' AND jsonb_typeof(p_payload -> 'additional_info') = 'object'
                               THEN p_payload -> 'additional_info' ELSE additional_info END,
        applicant_full_name = COALESCE(NULLIF(LEFT(BTRIM(COALESCE(v_ai ->> 'full_name', '')), 150), ''), applicant_full_name),
        applicant_dob = CASE WHEN v_dob IS NOT NULL AND v_dob ~ '^\d{4}-\d{2}-\d{2}' THEN SUBSTRING(v_dob, 1, 10)::date ELSE applicant_dob END,
        applicant_email = COALESCE(NULLIF(LEFT(LOWER(BTRIM(COALESCE(v_pi ->> 'email', v_ai ->> 'email', ''))), 200), ''), applicant_email),
        applicant_phone = COALESCE(NULLIF(LEFT(BTRIM(COALESCE(v_pi ->> 'phone', v_ai ->> 'phone', '')), 40), ''), applicant_phone),
        applying_grade = CASE WHEN p_payload ? 'applying_grade' THEN NULLIF(LEFT(BTRIM(COALESCE(p_payload ->> 'applying_grade', '')), 100), '') ELSE applying_grade END,
        academic_session = CASE WHEN p_payload ? 'academic_session' THEN COALESCE(NULLIF(LEFT(BTRIM(COALESCE(p_payload ->> 'academic_session', '')), 32), ''), academic_session) ELSE academic_session END,
        admission_type = COALESCE(NULLIF(BTRIM(COALESCE(p_payload ->> 'admission_type', v_ai ->> 'admission_type', '')), ''), admission_type),
        preferred_stream = CASE WHEN p_payload ? 'preferred_stream' THEN NULLIF(BTRIM(COALESCE(p_payload ->> 'preferred_stream', '')), '') ELSE preferred_stream END,
        preferred_term = CASE WHEN p_payload ? 'preferred_term' THEN NULLIF(BTRIM(COALESCE(p_payload ->> 'preferred_term', '')), '') ELSE preferred_term END,
        programme_id = CASE WHEN p_payload ? 'programme_id' AND NULLIF(BTRIM(COALESCE(p_payload ->> 'programme_id', '')), '') IS NOT NULL
                            THEN (p_payload ->> 'programme_id')::uuid ELSE programme_id END,
        campus_id = CASE WHEN p_payload ? 'campus_id' AND NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id', '')), '') IS NOT NULL
                         THEN (p_payload ->> 'campus_id')::uuid ELSE campus_id END,
        current_step = CASE WHEN p_payload ? 'current_step'
                            THEN LEAST(7, GREATEST(1, COALESCE((p_payload ->> 'current_step')::integer, current_step)))
                            ELSE current_step END,
        declaration_accepted = CASE WHEN p_payload ? 'declaration_accepted'
                                    THEN COALESCE((p_payload ->> 'declaration_accepted')::boolean, declaration_accepted)
                                    ELSE declaration_accepted END,
        updated_at = NOW()
    WHERE id = v_row.id
    RETURNING * INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'application', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admission_record_document(
    p_institute_id UUID,
    p_app_id UUID,
    p_doc_code TEXT,
    p_doc_label TEXT,
    p_file_name TEXT,
    p_storage_path TEXT,
    p_public_url TEXT,
    p_mime_type TEXT,
    p_file_size BIGINT,
    p_v_status TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_doc RECORD;
BEGIN
    INSERT INTO public.admission_application_documents (
        institute_id, application_id, doc_code, doc_label, file_name,
        storage_path, public_url, mime_type, file_size_bytes, verification_status
    ) VALUES (
        p_institute_id, p_app_id, p_doc_code, LEFT(p_doc_label, 120), LEFT(p_file_name, 180),
        p_storage_path, p_public_url, p_mime_type, p_file_size, p_v_status
    )
    RETURNING id::text AS id, doc_code, doc_label, file_name, public_url, mime_type, file_size_bytes, verification_status, uploaded_at
    INTO v_doc;

    IF p_doc_code = 'student_photo' THEN
        UPDATE public.admission_applications
        SET student_photo_url = p_public_url, updated_at = NOW()
        WHERE id = p_app_id AND institute_id = p_institute_id;
    END IF;

    RETURN to_jsonb(v_doc);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admission_submit_application(
    p_institute_id UUID,
    p_app_number TEXT,
    p_declaration_accepted BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_row public.admission_applications%ROWTYPE;
    v_missing TEXT[];
BEGIN
    SELECT * INTO v_row
    FROM public.admission_applications
    WHERE institute_id = p_institute_id AND UPPER(application_number) = UPPER(BTRIM(p_app_number))
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Admission application not found', 'status_code', 404);
    END IF;

    IF v_row.status = 'submitted' THEN
        RETURN jsonb_build_object('success', TRUE, 'idempotent', TRUE, 'application', to_jsonb(v_row));
    END IF;

    IF v_row.status NOT IN ('draft', 'documents_required') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Application cannot be resubmitted in this state', 'status_code', 409);
    END IF;

    IF NOT COALESCE(p_declaration_accepted, v_row.declaration_accepted, FALSE) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Please accept the declaration before submitting', 'status_code', 400);
    END IF;

    SELECT ARRAY_AGG(r.doc_label)
    INTO v_missing
    FROM public.admission_document_requirements r
    WHERE r.institute_id = p_institute_id
      AND r.is_mandatory = TRUE
      AND (r.programme_id IS NULL OR r.programme_id = v_row.programme_id)
      AND NOT EXISTS (
          SELECT 1 FROM public.admission_application_documents d
          WHERE d.application_id = v_row.id AND d.doc_code = r.doc_code
      );

    IF v_missing IS NOT NULL AND array_length(v_missing, 1) > 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Missing mandatory documents: ' || array_to_string(v_missing, ', '), 'status_code', 400);
    END IF;

    UPDATE public.admission_applications
    SET status = 'submitted',
        current_step = 7,
        declaration_accepted = TRUE,
        submitted_at = COALESCE(submitted_at, NOW()),
        updated_at = NOW()
    WHERE id = v_row.id
    RETURNING * INTO v_row;

    INSERT INTO public.admission_application_timeline (
        institute_id, application_id, status, title, description, is_public
    ) VALUES (
        p_institute_id, v_row.id, 'submitted', 'Application Submitted',
        'Your admission application has been received successfully.', TRUE
    );

    RETURN jsonb_build_object('success', TRUE, 'idempotent', FALSE, 'application', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admission_track_bundle(
    p_institute_id UUID,
    p_app_number TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_app public.admission_applications%ROWTYPE;
    v_docs JSONB := '[]'::jsonb;
    v_timeline JSONB := '[]'::jsonb;
    v_interaction JSONB := NULL;
    v_offer JSONB := NULL;
    v_payments JSONB := '[]'::jsonb;
BEGIN
    SELECT * INTO v_app
    FROM public.admission_applications
    WHERE institute_id = p_institute_id AND UPPER(application_number) = UPPER(BTRIM(p_app_number))
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id::text, 'doc_code', doc_code, 'doc_label', doc_label, 'file_name', file_name,
        'public_url', public_url, 'mime_type', mime_type, 'file_size_bytes', file_size_bytes,
        'verification_status', verification_status, 'reviewer_note', reviewer_note, 'uploaded_at', uploaded_at
    ) ORDER BY uploaded_at DESC), '[]'::jsonb)
    INTO v_docs
    FROM public.admission_application_documents
    WHERE application_id = v_app.id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'status', status, 'title', title, 'description', description, 'created_at', created_at
    ) ORDER BY created_at ASC), '[]'::jsonb)
    INTO v_timeline
    FROM public.admission_application_timeline
    WHERE application_id = v_app.id AND is_public = TRUE;

    SELECT to_jsonb(x) INTO v_interaction FROM (
        SELECT id::text AS id, interaction_type, scheduled_at, venue, instructions,
               required_documents, reschedule_allowed, applicant_confirmed, attendance_status, notes
        FROM public.admission_interactions
        WHERE application_id = v_app.id
        ORDER BY created_at DESC LIMIT 1
    ) x;

    SELECT to_jsonb(x) INTO v_offer FROM (
        SELECT id::text AS id, decision_status, offer_number, offer_valid_until, offered_programme, offered_grade,
               academic_session, offer_letter_md, conditions, fee_breakdown,
               discount_amount, tax_amount, total_payable, currency,
               payment_deadline, accepted_by_applicant, accepted_at, issued_at
        FROM public.admission_offers
        WHERE application_id = v_app.id LIMIT 1
    ) x;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id::text, 'receipt_number', receipt_number, 'gateway_order_id', gateway_order_id,
        'gateway_payment_id', gateway_payment_id, 'amount', amount, 'currency', currency,
        'payment_method', payment_method, 'status', status, 'verified_via_webhook', verified_via_webhook,
        'paid_at', paid_at, 'created_at', created_at
    ) ORDER BY created_at DESC), '[]'::jsonb)
    INTO v_payments
    FROM public.admission_payments
    WHERE application_id = v_app.id;

    RETURN jsonb_build_object(
        'application', to_jsonb(v_app),
        'documents', v_docs,
        'timeline', v_timeline,
        'interaction', v_interaction,
        'offer', v_offer,
        'payments', v_payments
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admission_confirm_or_reschedule_interaction(
    p_institute_id UUID,
    p_app_number TEXT,
    p_action TEXT,
    p_requested_at TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_app_id UUID;
    v_inter RECORD;
BEGIN
    SELECT id INTO v_app_id
    FROM public.admission_applications
    WHERE institute_id = p_institute_id AND UPPER(application_number) = UPPER(BTRIM(p_app_number))
    LIMIT 1;
    IF v_app_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Application not found', 'status_code', 404);
    END IF;

    SELECT * INTO v_inter FROM public.admission_interactions WHERE application_id = v_app_id ORDER BY created_at DESC LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'No scheduled interaction found', 'status_code', 404);
    END IF;

    IF LOWER(COALESCE(p_action, 'confirm')) = 'reschedule' THEN
        IF NOT v_inter.reschedule_allowed THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Rescheduling is not enabled for this slot', 'status_code', 403);
        END IF;
        IF NULLIF(BTRIM(COALESCE(p_requested_at, '')), '') IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Preferred reschedule date/time is required', 'status_code', 400);
        END IF;
        UPDATE public.admission_interactions
        SET attendance_status = 'reschedule_requested',
            requested_reschedule_at = p_requested_at::timestamptz,
            updated_at = NOW()
        WHERE id = v_inter.id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'reschedule_requested');
    END IF;

    UPDATE public.admission_interactions
    SET applicant_confirmed = TRUE, attendance_status = 'confirmed', updated_at = NOW()
    WHERE id = v_inter.id;

    RETURN jsonb_build_object('success', TRUE, 'status', 'confirmed');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admission_accept_offer(
    p_institute_id UUID,
    p_app_number TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_app_id UUID;
    v_offer RECORD;
BEGIN
    SELECT id INTO v_app_id
    FROM public.admission_applications
    WHERE institute_id = p_institute_id AND UPPER(application_number) = UPPER(BTRIM(p_app_number))
    LIMIT 1;
    IF v_app_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Application not found', 'status_code', 404);
    END IF;

    SELECT * INTO v_offer FROM public.admission_offers WHERE application_id = v_app_id LIMIT 1;
    IF NOT FOUND OR v_offer.decision_status <> 'accepted' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'No active admission offer found', 'status_code', 404);
    END IF;

    UPDATE public.admission_offers
    SET accepted_by_applicant = TRUE, accepted_at = COALESCE(accepted_at, NOW()), updated_at = NOW()
    WHERE id = v_offer.id;

    UPDATE public.admission_applications
    SET status = CASE WHEN status = 'enrolled' THEN 'enrolled' ELSE 'fee_pending' END,
        updated_at = NOW()
    WHERE id = v_app_id;

    RETURN jsonb_build_object('success', TRUE, 'status', 'fee_pending', 'total_payable', COALESCE(v_offer.total_payable, 0));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admission_initiate_payment(
    p_institute_id UUID,
    p_app_number TEXT,
    p_gateway_provider TEXT,
    p_payment_method TEXT,
    p_idem_key TEXT,
    p_order_id TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_app_id UUID;
    v_offer RECORD;
    v_existing RECORD;
    v_row RECORD;
    v_amount NUMERIC(12,2);
    v_idem TEXT;
BEGIN
    SELECT id INTO v_app_id
    FROM public.admission_applications
    WHERE institute_id = p_institute_id AND UPPER(application_number) = UPPER(BTRIM(p_app_number))
    LIMIT 1;
    IF v_app_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Application not found', 'status_code', 404);
    END IF;

    SELECT * INTO v_offer FROM public.admission_offers WHERE application_id = v_app_id LIMIT 1;
    IF NOT FOUND OR v_offer.decision_status <> 'accepted' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Admission offer must be accepted before payment', 'status_code', 400);
    END IF;

    v_amount := COALESCE(v_offer.total_payable, 0);
    IF v_amount <= 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'No payable fee amount on this offer', 'status_code', 400);
    END IF;

    v_idem := LEFT(COALESCE(NULLIF(BTRIM(p_idem_key), ''), v_app_id::text || ':' || v_offer.id::text || ':' || ROUND(v_amount * 100)::text), 120);

    SELECT id::text AS id, gateway_order_id, amount, currency, status, receipt_number, payment_method, paid_at
    INTO v_existing
    FROM public.admission_payments
    WHERE idempotency_key = v_idem
    LIMIT 1;

    IF FOUND THEN
        RETURN jsonb_build_object('success', TRUE, 'idempotent', TRUE, 'data', to_jsonb(v_existing));
    END IF;

    INSERT INTO public.admission_payments (
        institute_id, application_id, offer_id, idempotency_key,
        gateway_provider, gateway_order_id, amount, currency, payment_method, status
    ) VALUES (
        p_institute_id, v_app_id, v_offer.id, v_idem,
        LEFT(COALESCE(NULLIF(BTRIM(p_gateway_provider), ''), 'payment_bridge'), 40),
        p_order_id,
        v_amount,
        COALESCE(v_offer.currency, 'INR'),
        LEFT(COALESCE(NULLIF(BTRIM(p_payment_method), ''), 'online'), 40),
        'pending'
    )
    RETURNING id::text AS id, gateway_order_id, amount, currency, status, receipt_number, payment_method, created_at
    INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'idempotent', FALSE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admission_lookup_payment_by_order(p_gateway_order_id TEXT)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_row RECORD;
BEGIN
    SELECT id::text AS id, institute_id::text AS institute_id, application_id::text AS application_id, status
    INTO v_row
    FROM public.admission_payments
    WHERE gateway_order_id = BTRIM(p_gateway_order_id)
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admission_mark_payment_failed(
    p_payment_id UUID,
    p_webhook_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    UPDATE public.admission_payments
    SET status = 'failed', webhook_payload = p_webhook_payload, updated_at = NOW()
    WHERE id = p_payment_id;
    RETURN jsonb_build_object('success', TRUE, 'status', 'failed');
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. Website CMS Admin Stored Procedures (Replacing all direct SQL in FastAPI)
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.fn_cms_get_dashboard(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_stats JSONB;
    v_domains JSONB := '[]'::jsonb;
BEGIN
    PERFORM public.fn_public_ensure_seeded(p_institute_id);

    SELECT jsonb_build_object(
        'total_pages', (SELECT COUNT(*) FROM public.website_pages WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'published_pages', (SELECT COUNT(*) FROM public.website_pages WHERE institute_id = p_institute_id AND workflow_status = 'published' AND deleted_at IS NULL),
        'pending_pages', (SELECT COUNT(*) FROM public.website_pages WHERE institute_id = p_institute_id AND workflow_status IN ('draft', 'in_review') AND deleted_at IS NULL),
        'content_items', (SELECT COUNT(*) FROM public.website_content_items WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'gallery_albums', (SELECT COUNT(*) FROM public.website_gallery_albums WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'media_count', (SELECT COUNT(*) FROM public.media_assets WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'media_bytes', (SELECT COALESCE(SUM(file_size_bytes), 0) FROM public.media_assets WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'total_applications', (SELECT COUNT(*) FROM public.admission_applications WHERE institute_id = p_institute_id AND status <> 'draft'),
        'pending_applications', (SELECT COUNT(*) FROM public.admission_applications WHERE institute_id = p_institute_id AND status = 'submitted'),
        'enrolled_count', (SELECT COUNT(*) FROM public.admission_applications WHERE institute_id = p_institute_id AND status = 'enrolled'),
        'new_submissions', (SELECT COUNT(*) FROM public.website_form_submissions WHERE institute_id = p_institute_id AND status = 'new'),
        'views_30d', (SELECT COUNT(*) FROM public.website_analytics_events WHERE institute_id = p_institute_id AND created_at >= NOW() - INTERVAL '30 days')
    ) INTO v_stats;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id::text, 'domain', domain, 'portal_type', portal_type,
        'is_primary', is_primary, 'is_active', is_active, 'dns_status', dns_status, 'tls_status', tls_status
    ) ORDER BY is_primary DESC, domain ASC), '[]'::jsonb)
    INTO v_domains
    FROM public.institute_domains
    WHERE institute_id = p_institute_id;

    RETURN jsonb_build_object('stats', v_stats, 'domains', v_domains);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_theme(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_row public.website_themes%ROWTYPE;
BEGIN
    SELECT * INTO v_row
    FROM public.website_themes
    WHERE institute_id = p_institute_id AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC LIMIT 1;

    IF NOT FOUND THEN
        RETURN '{}'::jsonb;
    END IF;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_theme(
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
    v_cid UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id', '')), '') IS NOT NULL THEN (p_payload ->> 'campus_id')::uuid ELSE NULL END;
    v_id UUID;
    v_row public.website_themes%ROWTYPE;
BEGIN
    SELECT id INTO v_id
    FROM public.website_themes
    WHERE institute_id = p_institute_id
      AND ((v_cid IS NULL AND campus_id IS NULL) OR campus_id = v_cid)
    LIMIT 1;

    IF v_id IS NULL THEN
        INSERT INTO public.website_themes (
            institute_id, campus_id, theme_name, primary_color, primary_dark_color,
            secondary_color, accent_color, surface_color, muted_bg_color, font_heading,
            font_body, border_radius_px, utility_bar_enabled, utility_bar_links,
            portal_login_links, header_cta_label, header_cta_route, footer_layout,
            social_links, seo_defaults, is_published, updated_by,
            brand_name, tagline, logo_url, favicon_url, subpage_banner_image_url,
            contact_address, contact_phone, contact_email, admissions_phone, admissions_email,
            working_hours, map_config
        ) VALUES (
            p_institute_id, v_cid,
            LEFT(COALESCE(NULLIF(p_payload ->> 'theme_name', ''), 'Institutional Blue'), 80),
            LEFT(COALESCE(NULLIF(p_payload ->> 'primary_color', ''), '#1D63DC'), 20),
            LEFT(COALESCE(NULLIF(p_payload ->> 'primary_dark_color', ''), '#0B3A82'), 20),
            LEFT(COALESCE(NULLIF(p_payload ->> 'secondary_color', ''), '#2563EB'), 20),
            LEFT(COALESCE(NULLIF(p_payload ->> 'accent_color', ''), '#F59E0B'), 20),
            LEFT(COALESCE(NULLIF(p_payload ->> 'surface_color', ''), '#FFFFFF'), 20),
            LEFT(COALESCE(NULLIF(p_payload ->> 'muted_bg_color', ''), '#F4F7FC'), 20),
            LEFT(COALESCE(NULLIF(p_payload ->> 'font_heading', ''), 'Plus Jakarta Sans'), 80),
            LEFT(COALESCE(NULLIF(p_payload ->> 'font_body', ''), 'Inter'), 80),
            LEAST(32, GREATEST(0, COALESCE((p_payload ->> 'border_radius_px')::integer, 14))),
            COALESCE((p_payload ->> 'utility_bar_enabled')::boolean, TRUE),
            COALESCE(p_payload -> 'utility_bar_links', '[]'::jsonb),
            COALESCE(p_payload -> 'portal_login_links', '[]'::jsonb),
            LEFT(COALESCE(NULLIF(p_payload ->> 'header_cta_label', ''), 'Apply Now'), 60),
            LEFT(COALESCE(NULLIF(p_payload ->> 'header_cta_route', ''), '/admissions/apply'), 200),
            COALESCE(p_payload -> 'footer_layout', '{}'::jsonb),
            COALESCE(p_payload -> 'social_links', '[]'::jsonb),
            COALESCE(p_payload -> 'seo_defaults', '{}'::jsonb),
            COALESCE((p_payload ->> 'is_published')::boolean, TRUE),
            p_actor_id,
            p_payload ->> 'brand_name',
            p_payload ->> 'tagline',
            p_payload ->> 'logo_url',
            p_payload ->> 'favicon_url',
            p_payload ->> 'subpage_banner_image_url',
            p_payload ->> 'contact_address',
            p_payload ->> 'contact_phone',
            p_payload ->> 'contact_email',
            p_payload ->> 'admissions_phone',
            p_payload ->> 'admissions_email',
            COALESCE(p_payload -> 'working_hours', '[]'::jsonb),
            COALESCE(p_payload -> 'map_config', '{}'::jsonb)
        )
        RETURNING * INTO v_row;
    ELSE
        UPDATE public.website_themes
        SET theme_name = COALESCE(NULLIF(LEFT(p_payload ->> 'theme_name', 80), ''), theme_name),
            primary_color = COALESCE(NULLIF(LEFT(p_payload ->> 'primary_color', 20), ''), primary_color),
            primary_dark_color = COALESCE(NULLIF(LEFT(p_payload ->> 'primary_dark_color', 20), ''), primary_dark_color),
            secondary_color = COALESCE(NULLIF(LEFT(p_payload ->> 'secondary_color', 20), ''), secondary_color),
            accent_color = COALESCE(NULLIF(LEFT(p_payload ->> 'accent_color', 20), ''), accent_color),
            surface_color = COALESCE(NULLIF(LEFT(p_payload ->> 'surface_color', 20), ''), surface_color),
            muted_bg_color = COALESCE(NULLIF(LEFT(p_payload ->> 'muted_bg_color', 20), ''), muted_bg_color),
            font_heading = COALESCE(NULLIF(LEFT(p_payload ->> 'font_heading', 80), ''), font_heading),
            font_body = COALESCE(NULLIF(LEFT(p_payload ->> 'font_body', 80), ''), font_body),
            border_radius_px = CASE WHEN p_payload ? 'border_radius_px' THEN LEAST(32, GREATEST(0, COALESCE((p_payload ->> 'border_radius_px')::integer, border_radius_px))) ELSE border_radius_px END,
            utility_bar_enabled = CASE WHEN p_payload ? 'utility_bar_enabled' THEN COALESCE((p_payload ->> 'utility_bar_enabled')::boolean, utility_bar_enabled) ELSE utility_bar_enabled END,
            utility_bar_links = CASE WHEN p_payload ? 'utility_bar_links' THEN COALESCE(p_payload -> 'utility_bar_links', utility_bar_links) ELSE utility_bar_links END,
            portal_login_links = CASE WHEN p_payload ? 'portal_login_links' THEN COALESCE(p_payload -> 'portal_login_links', portal_login_links) ELSE portal_login_links END,
            header_cta_label = COALESCE(NULLIF(LEFT(p_payload ->> 'header_cta_label', 60), ''), header_cta_label),
            header_cta_route = COALESCE(NULLIF(LEFT(p_payload ->> 'header_cta_route', 200), ''), header_cta_route),
            footer_layout = CASE WHEN p_payload ? 'footer_layout' THEN COALESCE(p_payload -> 'footer_layout', footer_layout) ELSE footer_layout END,
            social_links = CASE WHEN p_payload ? 'social_links' THEN COALESCE(p_payload -> 'social_links', social_links) ELSE social_links END,
            seo_defaults = CASE WHEN p_payload ? 'seo_defaults' THEN COALESCE(p_payload -> 'seo_defaults', seo_defaults) ELSE seo_defaults END,
            is_published = CASE WHEN p_payload ? 'is_published' THEN COALESCE((p_payload ->> 'is_published')::boolean, is_published) ELSE is_published END,
            brand_name = CASE WHEN p_payload ? 'brand_name' THEN p_payload ->> 'brand_name' ELSE brand_name END,
            tagline = CASE WHEN p_payload ? 'tagline' THEN p_payload ->> 'tagline' ELSE tagline END,
            logo_url = CASE WHEN p_payload ? 'logo_url' THEN p_payload ->> 'logo_url' ELSE logo_url END,
            favicon_url = CASE WHEN p_payload ? 'favicon_url' THEN p_payload ->> 'favicon_url' ELSE favicon_url END,
            subpage_banner_image_url = CASE WHEN p_payload ? 'subpage_banner_image_url' THEN p_payload ->> 'subpage_banner_image_url' ELSE subpage_banner_image_url END,
            contact_address = CASE WHEN p_payload ? 'contact_address' THEN p_payload ->> 'contact_address' ELSE contact_address END,
            contact_phone = CASE WHEN p_payload ? 'contact_phone' THEN p_payload ->> 'contact_phone' ELSE contact_phone END,
            contact_email = CASE WHEN p_payload ? 'contact_email' THEN p_payload ->> 'contact_email' ELSE contact_email END,
            admissions_phone = CASE WHEN p_payload ? 'admissions_phone' THEN p_payload ->> 'admissions_phone' ELSE admissions_phone END,
            admissions_email = CASE WHEN p_payload ? 'admissions_email' THEN p_payload ->> 'admissions_email' ELSE admissions_email END,
            working_hours = CASE WHEN p_payload ? 'working_hours' THEN COALESCE(p_payload -> 'working_hours', working_hours) ELSE working_hours END,
            map_config = CASE WHEN p_payload ? 'map_config' THEN COALESCE(p_payload -> 'map_config', map_config) ELSE map_config END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id
        RETURNING * INTO v_row;
    END IF;

    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_navigation(
    p_institute_id UUID,
    p_menu_key TEXT DEFAULT 'header'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_items JSONB := '[]'::jsonb;
BEGIN
    PERFORM public.fn_public_ensure_seeded(p_institute_id);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ni.id::text, 'menu_id', ni.menu_id::text, 'parent_id', ni.parent_id::text,
        'label', ni.label, 'icon_name', ni.icon_name, 'link_type', ni.link_type,
        'target_url', ni.target_url, 'open_in_new_tab', ni.open_in_new_tab,
        'show_on_desktop', ni.show_on_desktop, 'show_on_mobile', ni.show_on_mobile,
        'is_highlighted', ni.is_highlighted, 'is_visible', ni.is_visible, 'sort_order', ni.sort_order
    ) ORDER BY ni.parent_id NULLS FIRST, ni.sort_order ASC), '[]'::jsonb)
    INTO v_items
    FROM public.website_navigation_items ni
    JOIN public.website_navigation_menus nm ON nm.id = ni.menu_id
    WHERE nm.institute_id = p_institute_id AND nm.menu_key = COALESCE(NULLIF(BTRIM(p_menu_key), ''), 'header');

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_navigation(
    p_institute_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_menu_key TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'menu_key'), ''), 'header');
    v_menu_id UUID;
    v_item_id UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'id', '')), '') IS NOT NULL THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_parent_id UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'parent_id', '')), '') IS NOT NULL THEN (p_payload ->> 'parent_id')::uuid ELSE NULL END;
    v_label TEXT := LEFT(BTRIM(COALESCE(p_payload ->> 'label', '')), 80);
    v_row public.website_navigation_items%ROWTYPE;
BEGIN
    IF v_label = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Label is required', 'status_code', 400);
    END IF;

    SELECT id INTO v_menu_id
    FROM public.website_navigation_menus
    WHERE institute_id = p_institute_id AND menu_key = v_menu_key AND campus_id IS NULL
    LIMIT 1;

    IF v_menu_id IS NULL THEN
        INSERT INTO public.website_navigation_menus (institute_id, menu_key, title)
        VALUES (p_institute_id, v_menu_key, INITCAP(REPLACE(v_menu_key, '_', ' ')))
        RETURNING id INTO v_menu_id;
    END IF;

    IF v_item_id IS NOT NULL THEN
        UPDATE public.website_navigation_items
        SET parent_id = v_parent_id,
            label = v_label,
            icon_name = p_payload ->> 'icon_name',
            link_type = COALESCE(NULLIF(p_payload ->> 'link_type', ''), 'internal'),
            target_url = COALESCE(NULLIF(p_payload ->> 'target_url', ''), '/'),
            open_in_new_tab = COALESCE((p_payload ->> 'open_in_new_tab')::boolean, FALSE),
            show_on_desktop = COALESCE((p_payload ->> 'show_on_desktop')::boolean, TRUE),
            show_on_mobile = COALESCE((p_payload ->> 'show_on_mobile')::boolean, TRUE),
            is_highlighted = COALESCE((p_payload ->> 'is_highlighted')::boolean, FALSE),
            is_visible = COALESCE((p_payload ->> 'is_visible')::boolean, TRUE),
            sort_order = COALESCE((p_payload ->> 'sort_order')::integer, 0),
            updated_at = NOW()
        WHERE id = v_item_id AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.website_navigation_items (
            institute_id, menu_id, parent_id, label, icon_name, link_type, target_url,
            open_in_new_tab, show_on_desktop, show_on_mobile, is_highlighted, is_visible, sort_order
        ) VALUES (
            p_institute_id, v_menu_id, v_parent_id, v_label, p_payload ->> 'icon_name',
            COALESCE(NULLIF(p_payload ->> 'link_type', ''), 'internal'),
            COALESCE(NULLIF(p_payload ->> 'target_url', ''), '/'),
            COALESCE((p_payload ->> 'open_in_new_tab')::boolean, FALSE),
            COALESCE((p_payload ->> 'show_on_desktop')::boolean, TRUE),
            COALESCE((p_payload ->> 'show_on_mobile')::boolean, TRUE),
            COALESCE((p_payload ->> 'is_highlighted')::boolean, FALSE),
            COALESCE((p_payload ->> 'is_visible')::boolean, TRUE),
            COALESCE((p_payload ->> 'sort_order')::integer, 0)
        )
        RETURNING * INTO v_row;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_delete_navigation(
    p_institute_id UUID,
    p_item_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    DELETE FROM public.website_navigation_items WHERE id = p_item_id AND institute_id = p_institute_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_section_templates()
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'section_type', section_type, 'display_name', display_name,
            'category', category, 'description', description, 'default_config', default_config
        ) ORDER BY sort_order ASC)
        FROM public.website_section_templates
        WHERE is_active = TRUE
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_pages(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.fn_public_ensure_seeded(p_institute_id);

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', p.id::text, 'slug', p.slug, 'title', p.title, 'subtitle', p.subtitle,
            'page_group', p.page_group, 'layout_template', p.layout_template,
            'hero_image_url', p.hero_image_url, 'is_homepage', p.is_homepage,
            'is_system_page', p.is_system_page, 'workflow_status', p.workflow_status,
            'seo_title', p.seo_title, 'seo_description', p.seo_description,
            'published_at', p.published_at, 'updated_at', p.updated_at,
            'section_count', (SELECT COUNT(*) FROM public.website_page_sections s WHERE s.page_id = p.id)
        ) ORDER BY p.is_homepage DESC, p.updated_at DESC)
        FROM public.website_pages p
        WHERE p.institute_id = p_institute_id AND p.deleted_at IS NULL
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_create_page(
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
    v_title TEXT := LEFT(BTRIM(COALESCE(p_payload ->> 'title', '')), 160);
    v_slug TEXT;
    v_status TEXT := LOWER(COALESCE(NULLIF(p_payload ->> 'workflow_status', ''), 'draft'));
    v_row public.website_pages%ROWTYPE;
BEGIN
    IF v_title = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Page title is required', 'status_code', 400);
    END IF;
    IF v_status NOT IN ('draft', 'in_review', 'approved', 'published', 'archived') THEN
        v_status := 'draft';
    END IF;
    v_slug := TRIM(BOTH '-' FROM REGEXP_REPLACE(LOWER(COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), v_title)), '[^a-z0-9/]+', '-', 'g'));
    IF v_slug = '' THEN
        v_slug := 'page-' || SUBSTRING(gen_random_uuid()::text, 1, 6);
    END IF;

    INSERT INTO public.website_pages (
        institute_id, campus_id, slug, title, subtitle, page_group, layout_template,
        hero_image_url, workflow_status, seo_title, seo_description, og_image_url,
        created_by, updated_by, published_at
    ) VALUES (
        p_institute_id,
        CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id', '')), '') IS NOT NULL THEN (p_payload ->> 'campus_id')::uuid ELSE NULL END,
        v_slug, v_title, p_payload ->> 'subtitle',
        LEFT(COALESCE(NULLIF(p_payload ->> 'page_group', ''), 'custom'), 60),
        LEFT(COALESCE(NULLIF(p_payload ->> 'layout_template', ''), 'standard_subpage'), 60),
        p_payload ->> 'hero_image_url', v_status, p_payload ->> 'seo_title',
        p_payload ->> 'seo_description', p_payload ->> 'og_image_url',
        p_actor_id, p_actor_id, CASE WHEN v_status = 'published' THEN NOW() ELSE NULL END
    )
    RETURNING * INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_page_detail(
    p_institute_id UUID,
    p_page_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_page public.website_pages%ROWTYPE;
    v_sections JSONB := '[]'::jsonb;
BEGIN
    SELECT * INTO v_page
    FROM public.website_pages
    WHERE id = p_page_id AND institute_id = p_institute_id AND deleted_at IS NULL
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    SELECT COALESCE(jsonb_agg(to_jsonb(s) ORDER BY s.sort_order ASC), '[]'::jsonb)
    INTO v_sections
    FROM public.website_page_sections s
    WHERE s.page_id = v_page.id;

    RETURN jsonb_build_object('page', to_jsonb(v_page), 'sections', v_sections);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_update_page(
    p_institute_id UUID,
    p_page_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_page public.website_pages%ROWTYPE;
    v_secs JSONB := '[]'::jsonb;
    v_next_ver INTEGER;
BEGIN
    SELECT * INTO v_page
    FROM public.website_pages
    WHERE id = p_page_id AND institute_id = p_institute_id AND deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Page not found', 'status_code', 404);
    END IF;

    SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_next_ver
    FROM public.website_page_versions WHERE page_id = p_page_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'section_type', section_type, 'title', title, 'config', config,
        'style_config', style_config, 'is_visible', is_visible, 'sort_order', sort_order
    ) ORDER BY sort_order ASC), '[]'::jsonb)
    INTO v_secs
    FROM public.website_page_sections WHERE page_id = p_page_id;

    INSERT INTO public.website_page_versions (
        institute_id, page_id, version_number, snapshot, change_note, workflow_status, created_by
    ) VALUES (
        p_institute_id, p_page_id, v_next_ver,
        jsonb_build_object('page', to_jsonb(v_page), 'sections', v_secs),
        LEFT(COALESCE(NULLIF(p_payload ->> 'change_note', ''), 'Updated via CMS'), 200),
        v_page.workflow_status, p_actor_id
    );

    UPDATE public.website_pages
    SET title = COALESCE(NULLIF(BTRIM(COALESCE(p_payload ->> 'title', '')), ''), title),
        subtitle = CASE WHEN p_payload ? 'subtitle' THEN p_payload ->> 'subtitle' ELSE subtitle END,
        hero_image_url = CASE WHEN p_payload ? 'hero_image_url' THEN p_payload ->> 'hero_image_url' ELSE hero_image_url END,
        seo_title = CASE WHEN p_payload ? 'seo_title' THEN p_payload ->> 'seo_title' ELSE seo_title END,
        seo_description = CASE WHEN p_payload ? 'seo_description' THEN p_payload ->> 'seo_description' ELSE seo_description END,
        seo_keywords = CASE WHEN p_payload ? 'seo_keywords' THEN p_payload ->> 'seo_keywords' ELSE seo_keywords END,
        og_image_url = CASE WHEN p_payload ? 'og_image_url' THEN p_payload ->> 'og_image_url' ELSE og_image_url END,
        layout_template = COALESCE(NULLIF(BTRIM(COALESCE(p_payload ->> 'layout_template', '')), ''), layout_template),
        sidebar_config = CASE WHEN p_payload ? 'sidebar_config' THEN COALESCE(p_payload -> 'sidebar_config', sidebar_config) ELSE sidebar_config END,
        right_rail_config = CASE WHEN p_payload ? 'right_rail_config' THEN COALESCE(p_payload -> 'right_rail_config', right_rail_config) ELSE right_rail_config END,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_page_id AND institute_id = p_institute_id
    RETURNING * INTO v_page;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_page));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_transition_page_workflow(
    p_institute_id UUID,
    p_page_id UUID,
    p_status TEXT,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_target TEXT := LOWER(BTRIM(COALESCE(p_status, '')));
    v_row RECORD;
BEGIN
    IF v_target NOT IN ('draft', 'in_review', 'approved', 'published', 'archived') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid workflow status', 'status_code', 400);
    END IF;

    UPDATE public.website_pages
    SET workflow_status = v_target,
        published_at = CASE WHEN v_target = 'published' THEN NOW() ELSE published_at END,
        published_by = CASE WHEN v_target = 'published' THEN p_actor_id ELSE published_by END,
        updated_at = NOW()
    WHERE id = p_page_id AND institute_id = p_institute_id AND deleted_at IS NULL
    RETURNING id::text AS id, slug, title, workflow_status, published_at
    INTO v_row;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Page not found', 'status_code', 404);
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_page_section(
    p_institute_id UUID,
    p_page_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_sec_id UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'id', '')), '') IS NOT NULL THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_sec_type TEXT := LEFT(COALESCE(NULLIF(BTRIM(p_payload ->> 'section_type'), ''), 'rich_text'), 60);
    v_row public.website_page_sections%ROWTYPE;
BEGIN
    IF v_sec_id IS NOT NULL THEN
        UPDATE public.website_page_sections
        SET section_type = v_sec_type,
            title = p_payload ->> 'title',
            config = COALESCE(p_payload -> 'config', '{}'::jsonb),
            style_config = COALESCE(p_payload -> 'style_config', '{}'::jsonb),
            is_visible = COALESCE((p_payload ->> 'is_visible')::boolean, TRUE),
            sort_order = COALESCE((p_payload ->> 'sort_order')::integer, 0),
            updated_at = NOW()
        WHERE id = v_sec_id AND page_id = p_page_id AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.website_page_sections (
            institute_id, page_id, section_type, title, config, style_config, is_visible, sort_order
        ) VALUES (
            p_institute_id, p_page_id, v_sec_type, p_payload ->> 'title',
            COALESCE(p_payload -> 'config', '{}'::jsonb),
            COALESCE(p_payload -> 'style_config', '{}'::jsonb),
            COALESCE((p_payload ->> 'is_visible')::boolean, TRUE),
            COALESCE((p_payload ->> 'sort_order')::integer, 0)
        )
        RETURNING * INTO v_row;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_delete_page_section(
    p_institute_id UUID,
    p_page_id UUID,
    p_section_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    DELETE FROM public.website_page_sections
    WHERE id = p_section_id AND page_id = p_page_id AND institute_id = p_institute_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_page_versions(
    p_institute_id UUID,
    p_page_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', id::text, 'version_number', version_number,
            'change_note', change_note, 'workflow_status', workflow_status, 'created_at', created_at
        ) ORDER BY version_number DESC)
        FROM public.website_page_versions
        WHERE page_id = p_page_id AND institute_id = p_institute_id
        LIMIT 50
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_rollback_page_version(
    p_institute_id UUID,
    p_page_id UUID,
    p_version_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_snap JSONB;
    v_sec JSONB;
    v_idx INTEGER := 0;
BEGIN
    SELECT snapshot INTO v_snap
    FROM public.website_page_versions
    WHERE id = p_version_id AND page_id = p_page_id AND institute_id = p_institute_id
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Version not found', 'status_code', 404);
    END IF;

    DELETE FROM public.website_page_sections WHERE page_id = p_page_id AND institute_id = p_institute_id;

    FOR v_sec IN SELECT * FROM jsonb_array_elements(COALESCE(v_snap -> 'sections', '[]'::jsonb)) LOOP
        INSERT INTO public.website_page_sections (
            institute_id, page_id, section_type, title, config, style_config, is_visible, sort_order
        ) VALUES (
            p_institute_id, p_page_id,
            COALESCE(NULLIF(v_sec ->> 'section_type', ''), 'rich_text'),
            v_sec ->> 'title',
            COALESCE(v_sec -> 'config', '{}'::jsonb),
            COALESCE(v_sec -> 'style_config', '{}'::jsonb),
            COALESCE((v_sec ->> 'is_visible')::boolean, TRUE),
            COALESCE((v_sec ->> 'sort_order')::integer, v_idx)
        );
        v_idx := v_idx + 1;
    END LOOP;

    RETURN jsonb_build_object('success', TRUE, 'restored_sections', v_idx);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_content(
    p_institute_id UUID,
    p_content_type TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(to_jsonb(c) ORDER BY c.is_featured DESC, c.sort_order ASC, c.created_at DESC)
        FROM public.website_content_items c
        WHERE c.institute_id = p_institute_id
          AND c.content_type = LOWER(BTRIM(p_content_type))
          AND c.deleted_at IS NULL
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_content(
    p_institute_id UUID,
    p_content_type TEXT,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_ct TEXT := LOWER(BTRIM(p_content_type));
    v_title TEXT := LEFT(BTRIM(COALESCE(p_payload ->> 'title', '')), 240);
    v_status TEXT := LOWER(COALESCE(NULLIF(p_payload ->> 'workflow_status', ''), 'published'));
    v_item_id UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'id', '')), '') IS NOT NULL THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_campus_id UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id', '')), '') IS NOT NULL THEN (p_payload ->> 'campus_id')::uuid ELSE NULL END;
    v_slug TEXT;
    v_eff TEXT := NULLIF(BTRIM(COALESCE(p_payload ->> 'effective_date', '')), '');
    v_exp TEXT := NULLIF(BTRIM(COALESCE(p_payload ->> 'expiry_date', '')), '');
    v_row public.website_content_items%ROWTYPE;
BEGIN
    IF v_title = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Title is required', 'status_code', 400);
    END IF;
    IF v_status NOT IN ('draft', 'in_review', 'approved', 'published', 'archived') THEN
        v_status := 'draft';
    END IF;
    IF v_ct IN ('news', 'policy', 'announcement') THEN
        v_slug := TRIM(BOTH '-' FROM REGEXP_REPLACE(LOWER(COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), v_title)), '[^a-z0-9]+', '-', 'g'));
        IF v_slug = '' THEN
            v_slug := 'item-' || SUBSTRING(gen_random_uuid()::text, 1, 6);
        END IF;
    END IF;

    IF v_item_id IS NOT NULL THEN
        UPDATE public.website_content_items
        SET campus_id = v_campus_id,
            category = p_payload ->> 'category',
            slug = COALESCE(v_slug, slug),
            title = v_title,
            subtitle = p_payload ->> 'subtitle',
            summary = p_payload ->> 'summary',
            body_md = p_payload ->> 'body_md',
            image_url = p_payload ->> 'image_url',
            document_url = p_payload ->> 'document_url',
            external_url = p_payload ->> 'external_url',
            author_name = p_payload ->> 'author_name',
            version_label = p_payload ->> 'version_label',
            effective_date = CASE WHEN v_eff IS NOT NULL THEN v_eff::date ELSE NULL END,
            expiry_date = CASE WHEN v_exp IS NOT NULL THEN v_exp::date ELSE NULL END,
            is_featured = COALESCE((p_payload ->> 'is_featured')::boolean, FALSE),
            consent_verified = COALESCE((p_payload ->> 'consent_verified')::boolean, TRUE),
            workflow_status = v_status,
            sort_order = COALESCE((p_payload ->> 'sort_order')::integer, 0),
            metadata = COALESCE(p_payload -> 'metadata', '{}'::jsonb),
            updated_by = p_actor_id,
            updated_at = NOW(),
            published_at = CASE WHEN v_status = 'published' THEN COALESCE(published_at, NOW()) ELSE published_at END
        WHERE id = v_item_id AND institute_id = p_institute_id AND content_type = v_ct
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.website_content_items (
            institute_id, content_type, campus_id, category, slug, title, subtitle, summary,
            body_md, image_url, document_url, external_url, author_name, version_label,
            effective_date, expiry_date, is_featured, consent_verified, workflow_status,
            sort_order, metadata, created_by, updated_by, published_at
        ) VALUES (
            p_institute_id, v_ct, v_campus_id, p_payload ->> 'category', v_slug, v_title,
            p_payload ->> 'subtitle', p_payload ->> 'summary', p_payload ->> 'body_md',
            p_payload ->> 'image_url', p_payload ->> 'document_url', p_payload ->> 'external_url',
            p_payload ->> 'author_name', p_payload ->> 'version_label',
            CASE WHEN v_eff IS NOT NULL THEN v_eff::date ELSE NULL END,
            CASE WHEN v_exp IS NOT NULL THEN v_exp::date ELSE NULL END,
            COALESCE((p_payload ->> 'is_featured')::boolean, FALSE),
            COALESCE((p_payload ->> 'consent_verified')::boolean, TRUE),
            v_status,
            COALESCE((p_payload ->> 'sort_order')::integer, 0),
            COALESCE(p_payload -> 'metadata', '{}'::jsonb),
            p_actor_id, p_actor_id,
            CASE WHEN v_status = 'published' THEN NOW() ELSE NULL END
        )
        RETURNING * INTO v_row;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_delete_content(
    p_institute_id UUID,
    p_content_type TEXT,
    p_item_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    UPDATE public.website_content_items
    SET deleted_at = NOW()
    WHERE id = p_item_id AND institute_id = p_institute_id AND content_type = LOWER(BTRIM(p_content_type));
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_media(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(to_jsonb(m) || jsonb_build_object(
            'usage_count', (SELECT COUNT(*) FROM public.media_usage u WHERE u.media_asset_id = m.id)
        ) ORDER BY m.created_at DESC)
        FROM public.media_assets m
        WHERE m.institute_id = p_institute_id AND m.deleted_at IS NULL
        LIMIT 200
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_record_media_asset(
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
    v_row public.media_assets%ROWTYPE;
BEGIN
    INSERT INTO public.media_assets (
        institute_id, file_name, storage_path, public_url, mime_type,
        file_size_bytes, alt_text, caption, consent_verified, uploaded_by
    ) VALUES (
        p_institute_id,
        LEFT(COALESCE(p_payload ->> 'file_name', 'asset.bin'), 180),
        COALESCE(p_payload ->> 'storage_path', ''),
        COALESCE(p_payload ->> 'public_url', ''),
        COALESCE(p_payload ->> 'mime_type', 'application/octet-stream'),
        COALESCE((p_payload ->> 'file_size_bytes')::bigint, 0),
        p_payload ->> 'alt_text',
        p_payload ->> 'caption',
        COALESCE((p_payload ->> 'consent_verified')::boolean, FALSE),
        p_actor_id
    )
    RETURNING * INTO v_row;

    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_delete_media_asset(
    p_institute_id UUID,
    p_asset_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cnt INTEGER;
BEGIN
    SELECT COUNT(*) INTO v_cnt
    FROM public.media_usage
    WHERE media_asset_id = p_asset_id AND institute_id = p_institute_id;

    IF v_cnt > 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Media asset is currently referenced by published content and cannot be deleted.', 'status_code', 409);
    END IF;

    UPDATE public.media_assets
    SET deleted_at = NOW()
    WHERE id = p_asset_id AND institute_id = p_institute_id;

    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_facilities(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(to_jsonb(f) ORDER BY f.sort_order ASC, f.title ASC)
        FROM public.website_facilities f
        WHERE f.institute_id = p_institute_id AND f.deleted_at IS NULL
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_facility(
    p_institute_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cat TEXT := LOWER(COALESCE(NULLIF(p_payload ->> 'category', ''), 'other'));
    v_title TEXT := LEFT(BTRIM(COALESCE(p_payload ->> 'title', '')), 160);
    v_fid UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'id', '')), '') IS NOT NULL THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_slug TEXT;
    v_row public.website_facilities%ROWTYPE;
BEGIN
    IF v_cat NOT IN ('classrooms', 'laboratories', 'library', 'sports', 'arts_spaces', 'technology', 'health_safety', 'transport', 'cafeteria', 'campus_security', 'other') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid facility category', 'status_code', 400);
    END IF;
    IF v_title = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Title is required', 'status_code', 400);
    END IF;
    v_slug := TRIM(BOTH '-' FROM REGEXP_REPLACE(LOWER(COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), v_title)), '[^a-z0-9]+', '-', 'g'));

    IF v_fid IS NOT NULL THEN
        UPDATE public.website_facilities
        SET category = v_cat, title = v_title, subtitle = p_payload ->> 'subtitle',
            summary = p_payload ->> 'summary', description_md = p_payload ->> 'description_md',
            highlights = COALESCE(p_payload -> 'highlights', '[]'::jsonb),
            safety_notes = p_payload ->> 'safety_notes', image_url = p_payload ->> 'image_url',
            gallery_urls = COALESCE(p_payload -> 'gallery_urls', gallery_urls),
            metadata = COALESCE(p_payload -> 'metadata', metadata),
            is_featured = COALESCE((p_payload ->> 'is_featured')::boolean, FALSE),
            is_published = COALESCE((p_payload ->> 'is_published')::boolean, TRUE),
            sort_order = COALESCE((p_payload ->> 'sort_order')::integer, 0),
            updated_at = NOW()
        WHERE id = v_fid AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.website_facilities (
            institute_id, slug, category, title, subtitle, summary, description_md,
            highlights, safety_notes, image_url, gallery_urls, metadata, is_featured, is_published, sort_order
        ) VALUES (
            p_institute_id, v_slug, v_cat, v_title, p_payload ->> 'subtitle',
            p_payload ->> 'summary', p_payload ->> 'description_md',
            COALESCE(p_payload -> 'highlights', '[]'::jsonb), p_payload ->> 'safety_notes',
            p_payload ->> 'image_url', COALESCE(p_payload -> 'gallery_urls', '[]'::jsonb),
            COALESCE(p_payload -> 'metadata', '{}'::jsonb),
            COALESCE((p_payload ->> 'is_featured')::boolean, FALSE),
            COALESCE((p_payload ->> 'is_published')::boolean, TRUE),
            COALESCE((p_payload ->> 'sort_order')::integer, 0)
        )
        RETURNING * INTO v_row;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_campus_life(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(to_jsonb(c) ORDER BY c.section_type ASC, c.sort_order ASC)
        FROM public.website_campus_life_items c
        WHERE c.institute_id = p_institute_id AND c.deleted_at IS NULL
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_campus_life(
    p_institute_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_st TEXT := LOWER(COALESCE(NULLIF(p_payload ->> 'section_type', ''), 'co_curricular'));
    v_title TEXT := LEFT(BTRIM(COALESCE(p_payload ->> 'title', '')), 160);
    v_lid UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'id', '')), '') IS NOT NULL THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_row public.website_campus_life_items%ROWTYPE;
BEGIN
    IF v_st NOT IN ('co_curricular', 'sports', 'club', 'arts_culture', 'community_service', 'trip', 'student_life') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid campus life section_type', 'status_code', 400);
    END IF;
    IF v_title = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Title is required', 'status_code', 400);
    END IF;

    IF v_lid IS NOT NULL THEN
        UPDATE public.website_campus_life_items
        SET section_type = v_st, category = p_payload ->> 'category', title = v_title,
            summary = p_payload ->> 'summary', description_md = p_payload ->> 'description_md',
            coordinator_name = p_payload ->> 'coordinator_name', schedule_text = p_payload ->> 'schedule_text',
            image_url = p_payload ->> 'image_url',
            gallery_urls = COALESCE(p_payload -> 'gallery_urls', gallery_urls),
            metadata = COALESCE(p_payload -> 'metadata', metadata),
            is_featured = COALESCE((p_payload ->> 'is_featured')::boolean, FALSE),
            is_published = COALESCE((p_payload ->> 'is_published')::boolean, TRUE),
            sort_order = COALESCE((p_payload ->> 'sort_order')::integer, 0),
            updated_at = NOW()
        WHERE id = v_lid AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.website_campus_life_items (
            institute_id, section_type, category, title, summary, description_md,
            coordinator_name, schedule_text, image_url, gallery_urls, metadata, is_featured, is_published, sort_order
        ) VALUES (
            p_institute_id, v_st, p_payload ->> 'category', v_title,
            p_payload ->> 'summary', p_payload ->> 'description_md',
            p_payload ->> 'coordinator_name', p_payload ->> 'schedule_text',
            p_payload ->> 'image_url', COALESCE(p_payload -> 'gallery_urls', '[]'::jsonb),
            COALESCE(p_payload -> 'metadata', '{}'::jsonb),
            COALESCE((p_payload ->> 'is_featured')::boolean, FALSE),
            COALESCE((p_payload ->> 'is_published')::boolean, TRUE),
            COALESCE((p_payload ->> 'sort_order')::integer, 0)
        )
        RETURNING * INTO v_row;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_admissions(
    p_institute_id UUID,
    p_status TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_st TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_status, ''))), '');
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', id::text, 'application_number', application_number,
            'academic_session', academic_session, 'applying_grade', applying_grade,
            'applicant_full_name', applicant_full_name, 'applicant_email', applicant_email,
            'applicant_phone', applicant_phone, 'status', status, 'current_step', current_step,
            'submitted_at', submitted_at, 'enrollment_reference', enrollment_reference, 'created_at', created_at
        ) ORDER BY COALESCE(submitted_at, created_at) DESC)
        FROM public.admission_applications
        WHERE institute_id = p_institute_id
          AND (v_st IS NULL OR status = v_st)
        LIMIT 200
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_admission_detail(
    p_institute_id UUID,
    p_app_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_app public.admission_applications%ROWTYPE;
BEGIN
    SELECT * INTO v_app
    FROM public.admission_applications
    WHERE id = p_app_id AND institute_id = p_institute_id
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    RETURN jsonb_build_object(
        'application', to_jsonb(v_app),
        'documents', COALESCE((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.uploaded_at DESC) FROM public.admission_application_documents d WHERE d.application_id = p_app_id), '[]'::jsonb),
        'timeline', COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.created_at ASC) FROM public.admission_application_timeline t WHERE t.application_id = p_app_id), '[]'::jsonb),
        'interactions', COALESCE((SELECT jsonb_agg(to_jsonb(i) ORDER BY i.created_at DESC) FROM public.admission_interactions i WHERE i.application_id = p_app_id), '[]'::jsonb),
        'offer', (SELECT to_jsonb(o) FROM public.admission_offers o WHERE o.application_id = p_app_id LIMIT 1),
        'payments', COALESCE((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.created_at DESC) FROM public.admission_payments p WHERE p.application_id = p_app_id), '[]'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_schedule_admission_interaction(
    p_institute_id UUID,
    p_app_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_sched TEXT := NULLIF(BTRIM(COALESCE(p_payload ->> 'scheduled_at', '')), '');
    v_row public.admission_interactions%ROWTYPE;
BEGIN
    IF v_sched IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'scheduled_at is required', 'status_code', 400);
    END IF;

    INSERT INTO public.admission_interactions (
        institute_id, application_id, interaction_type, scheduled_at, venue,
        instructions, required_documents, reschedule_allowed, created_by
    ) VALUES (
        p_institute_id, p_app_id,
        COALESCE(NULLIF(p_payload ->> 'interaction_type', ''), 'Parent & Student Interaction'),
        v_sched::timestamptz,
        p_payload ->> 'venue',
        p_payload ->> 'instructions',
        COALESCE(p_payload -> 'required_documents', '[]'::jsonb),
        COALESCE((p_payload ->> 'reschedule_allowed')::boolean, FALSE),
        p_actor_id
    )
    RETURNING * INTO v_row;

    UPDATE public.admission_applications
    SET status = 'interaction_scheduled', updated_at = NOW()
    WHERE id = p_app_id AND institute_id = p_institute_id;

    INSERT INTO public.admission_application_timeline (
        institute_id, application_id, status, title, description, actor_id, is_public
    ) VALUES (
        p_institute_id, p_app_id, 'interaction_scheduled', 'Interaction / Assessment Scheduled',
        'Scheduled at ' || v_sched || ' (' || COALESCE(p_payload ->> 'venue', 'Campus') || ')',
        p_actor_id, TRUE
    );

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_issue_admission_offer(
    p_institute_id UUID,
    p_app_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_dec TEXT := LOWER(COALESCE(NULLIF(p_payload ->> 'decision_status', ''), 'accepted'));
    v_dl TEXT := NULLIF(BTRIM(COALESCE(p_payload ->> 'payment_deadline', '')), '');
    v_vt TEXT := NULLIF(BTRIM(COALESCE(p_payload ->> 'offer_valid_until', '')), '');
    v_row public.admission_offers%ROWTYPE;
BEGIN
    IF v_dec NOT IN ('accepted', 'waitlisted', 'rejected') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid decision_status', 'status_code', 400);
    END IF;

    INSERT INTO public.admission_offers (
        institute_id, application_id, decision_status, offer_number, offer_valid_until,
        offered_programme, offered_grade, academic_session, offer_letter_md, conditions,
        fee_breakdown, discount_amount, tax_amount, total_payable, currency, payment_deadline, issued_by
    ) VALUES (
        p_institute_id, p_app_id, v_dec,
        COALESCE(NULLIF(p_payload ->> 'offer_number', ''), 'OFF/' || TO_CHAR(NOW(), 'YYYY') || '/' || UPPER(SUBSTRING(p_app_id::text, 1, 6))),
        CASE WHEN v_vt IS NOT NULL THEN v_vt::date ELSE NULL END,
        p_payload ->> 'offered_programme',
        p_payload ->> 'offered_grade',
        p_payload ->> 'academic_session',
        p_payload ->> 'offer_letter_md',
        p_payload ->> 'conditions',
        COALESCE(p_payload -> 'fee_breakdown', '[]'::jsonb),
        COALESCE((p_payload ->> 'discount_amount')::numeric, 0),
        COALESCE((p_payload ->> 'tax_amount')::numeric, 0),
        COALESCE((p_payload ->> 'total_payable')::numeric, 0),
        COALESCE(NULLIF(p_payload ->> 'currency', ''), 'INR'),
        CASE WHEN v_dl IS NOT NULL THEN v_dl::date ELSE NULL END,
        p_actor_id
    )
    ON CONFLICT (application_id) DO UPDATE SET
        decision_status = EXCLUDED.decision_status,
        offer_number = EXCLUDED.offer_number,
        offer_valid_until = EXCLUDED.offer_valid_until,
        offered_programme = EXCLUDED.offered_programme,
        offered_grade = EXCLUDED.offered_grade,
        offer_letter_md = EXCLUDED.offer_letter_md,
        conditions = EXCLUDED.conditions,
        fee_breakdown = EXCLUDED.fee_breakdown,
        discount_amount = EXCLUDED.discount_amount,
        tax_amount = EXCLUDED.tax_amount,
        total_payable = EXCLUDED.total_payable,
        payment_deadline = EXCLUDED.payment_deadline,
        updated_at = NOW()
    RETURNING * INTO v_row;

    UPDATE public.admission_applications
    SET status = v_dec, updated_at = NOW()
    WHERE id = p_app_id AND institute_id = p_institute_id;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_analytics(
    p_institute_id UUID,
    p_days INTEGER DEFAULT 30
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_days INTEGER := LEAST(GREATEST(COALESCE(p_days, 30), 1), 365);
    v_top JSONB := '[]'::jsonb;
    v_devices JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_top FROM (
        SELECT page_path, COUNT(*) AS views, COUNT(DISTINCT session_hash) AS unique_visitors
        FROM public.website_analytics_events
        WHERE institute_id = p_institute_id AND created_at >= NOW() - (v_days || ' days')::interval
        GROUP BY page_path
        ORDER BY views DESC LIMIT 25
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_devices FROM (
        SELECT COALESCE(NULLIF(device_type, ''), 'desktop') AS device_type, COUNT(*) AS count
        FROM public.website_analytics_events
        WHERE institute_id = p_institute_id AND created_at >= NOW() - (v_days || ' days')::interval
        GROUP BY 1 ORDER BY 2 DESC
    ) t;

    RETURN jsonb_build_object('top_pages', v_top, 'devices', v_devices, 'days', v_days);
END;
$$;

COMMIT;
