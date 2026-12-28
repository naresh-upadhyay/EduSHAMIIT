-- =============================================================================
-- Migration 069: Complete Stored Procedures for Enterprise Website CMS
--                & Live Dynamic Public Website Sync
--
-- 100% Stored-Procedure driven (zero direct SQL in FastAPI routes).
-- Owned safely by current role (postgres) without touching other owners.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- Helper: Write CMS Audit Log safely into public.audit_logs
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_write_audit_log(
    p_institute_id UUID,
    p_actor_id UUID,
    p_action TEXT,
    p_resource TEXT,
    p_resource_type TEXT,
    p_changes JSONB DEFAULT '{}'::jsonb
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_user RECORD;
BEGIN
    IF p_actor_id IS NOT NULL THEN
        SELECT full_name, email, role INTO v_user
        FROM public.profiles
        WHERE id = p_actor_id OR user_id = p_actor_id::text
        LIMIT 1;
    END IF;

    INSERT INTO public.audit_logs (
        institute_id, user_id, user_email, user_name, user_role,
        event_type, module, action, resource, resource_type,
        status, changes, created_by
    ) VALUES (
        p_institute_id,
        p_actor_id,
        v_user.email,
        COALESCE(NULLIF(BTRIM(v_user.full_name), ''), 'Administrator'),
        COALESCE(NULLIF(BTRIM(v_user.role), ''), 'admin'),
        'cms_change',
        'WEBSITE_CMS',
        LEFT(COALESCE(p_action, 'update'), 100),
        LEFT(COALESCE(p_resource, ''), 240),
        LEFT(COALESCE(p_resource_type, 'website_cms'), 80),
        'success',
        COALESCE(p_changes, '{}'::jsonb),
        p_actor_id
    );
EXCEPTION WHEN OTHERS THEN
    -- Audit logging should never block primary transactional saves
    NULL;
END;
$$;

-- -----------------------------------------------------------------------------
-- 1. Rich Website CMS Dashboard
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_get_dashboard_full(
    p_institute_id UUID,
    p_days INTEGER DEFAULT 30
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_days INTEGER := LEAST(GREATEST(COALESCE(p_days, 30), 1), 365);
    v_inst RECORD;
    v_theme RECORD;
    v_settings RECORD;
    v_home RECORD;
    v_stats JSONB;
    v_sections JSONB := '[]'::jsonb;
    v_traffic JSONB := '[]'::jsonb;
    v_recent_activity JSONB := '[]'::jsonb;
    v_recent_enquiries JSONB := '[]'::jsonb;
    v_last_seo RECORD;
    v_total_enq INTEGER := 0;
BEGIN
    PERFORM public.fn_website_seed_defaults(p_institute_id);
    PERFORM public.fn_cms_seed_lookups(p_institute_id);

    SELECT id, name, logo_url INTO v_inst
    FROM public.institutes
    WHERE id = p_institute_id AND deleted_at IS NULL LIMIT 1;

    SELECT * INTO v_theme
    FROM public.website_themes
    WHERE institute_id = p_institute_id AND campus_id IS NULL LIMIT 1;

    SELECT * INTO v_settings
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND campus_id IS NULL LIMIT 1;

    SELECT slug, title, updated_at INTO v_home
    FROM public.website_pages
    WHERE institute_id = p_institute_id AND is_homepage = TRUE AND deleted_at IS NULL LIMIT 1;

    SELECT score, created_at INTO v_last_seo
    FROM public.website_seo_audits
    WHERE institute_id = p_institute_id
    ORDER BY created_at DESC LIMIT 1;

    v_total_enq :=
        (SELECT COUNT(*) FROM public.contact_queries WHERE institute_id = p_institute_id AND COALESCE(is_archived, FALSE) = FALSE)
        + (SELECT COUNT(*) FROM public.website_form_submissions WHERE institute_id = p_institute_id AND status <> 'spam');

    SELECT jsonb_build_object(
        'total_pages', (SELECT COUNT(*) FROM public.website_pages WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'published_pages', (SELECT COUNT(*) FROM public.website_pages WHERE institute_id = p_institute_id AND workflow_status = 'published' AND deleted_at IS NULL),
        'draft_pages', (SELECT COUNT(*) FROM public.website_pages WHERE institute_id = p_institute_id AND workflow_status = 'draft' AND deleted_at IS NULL),
        'in_review_pages', (SELECT COUNT(*) FROM public.website_pages WHERE institute_id = p_institute_id AND workflow_status = 'in_review' AND deleted_at IS NULL),
        'scheduled_pages', (SELECT COUNT(*) FROM public.website_pages WHERE institute_id = p_institute_id AND schedule_publish_at IS NOT NULL AND workflow_status <> 'published' AND deleted_at IS NULL),
        'media_count', (SELECT COUNT(*) FROM public.media_assets WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'media_bytes', (SELECT COALESCE(SUM(file_size_bytes), 0) FROM public.media_assets WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'content_items', (SELECT COUNT(*) FROM public.website_content_items WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'total_enquiries', v_total_enq,
        'total_visitors', (SELECT COUNT(DISTINCT COALESCE(session_hash, id::text)) FROM public.website_analytics_events WHERE institute_id = p_institute_id AND created_at >= NOW() - (v_days || ' days')::interval),
        'unique_visitors', (SELECT COUNT(DISTINCT session_hash) FROM public.website_analytics_events WHERE institute_id = p_institute_id AND session_hash IS NOT NULL AND created_at >= NOW() - (v_days || ' days')::interval),
        'page_views', (SELECT COUNT(*) FROM public.website_analytics_events WHERE institute_id = p_institute_id AND created_at >= NOW() - (v_days || ' days')::interval),
        'seo_score', v_last_seo.score
    ) INTO v_stats;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'page_group', x.grp,
        'count', x.cnt
    ) ORDER BY x.cnt DESC), '[]'::jsonb) INTO v_sections FROM (
        SELECT COALESCE(NULLIF(BTRIM(page_group), ''), 'other') AS grp, COUNT(*) AS cnt
        FROM public.website_pages
        WHERE institute_id = p_institute_id AND deleted_at IS NULL
        GROUP BY 1
    ) x;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'day', TO_CHAR(d.day, 'Mon DD'),
        'date', TO_CHAR(d.day, 'YYYY-MM-DD'),
        'views', COALESCE(e.views, 0),
        'unique_visitors', COALESCE(e.uniq, 0)
    ) ORDER BY d.day), '[]'::jsonb) INTO v_traffic
    FROM generate_series((CURRENT_DATE - LEAST(v_days - 1, 29)), CURRENT_DATE, INTERVAL '1 day') AS d(day)
    LEFT JOIN (
        SELECT created_at::date AS dt, COUNT(*) AS views, COUNT(DISTINCT COALESCE(session_hash, id::text)) AS uniq
        FROM public.website_analytics_events
        WHERE institute_id = p_institute_id AND created_at >= (CURRENT_DATE - LEAST(v_days - 1, 29))
        GROUP BY 1
    ) e ON e.dt = d.day::date;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_recent_activity FROM (
        SELECT id::text AS id, action, resource, resource_type, user_name, created_at
        FROM public.audit_logs
        WHERE institute_id = p_institute_id AND module = 'WEBSITE_CMS'
        ORDER BY created_at DESC LIMIT 8
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_recent_enquiries FROM (
        SELECT id::text AS id, COALESCE(reference_number, '') AS reference_number,
               COALESCE(full_name, 'Visitor') AS full_name,
               COALESCE(email, '') AS email,
               COALESCE(subject, form_type, 'Website Enquiry') AS subject,
               COALESCE(status, 'new') AS status,
               COALESCE(assigned_team, department_code, '') AS department,
               created_at
        FROM public.contact_queries
        WHERE institute_id = p_institute_id AND COALESCE(is_archived, FALSE) = FALSE
        ORDER BY created_at DESC LIMIT 6
    ) x;

    RETURN jsonb_build_object(
        'stats', v_stats,
        'overview', jsonb_build_object(
            'website_name', COALESCE(NULLIF(BTRIM(v_theme.brand_name), ''), v_inst.name),
            'logo_url', COALESCE(NULLIF(BTRIM(v_theme.logo_url), ''), v_inst.logo_url),
            'status', CASE WHEN COALESCE(v_theme.is_published, TRUE) THEN 'Published' ELSE 'Draft' END,
            'homepage_title', COALESCE(v_home.title, 'Home'),
            'homepage_slug', '/',
            'last_modified_at', COALESCE(v_home.updated_at, v_theme.updated_at),
            'last_published_at', COALESCE(v_settings.last_published_at, v_theme.updated_at),
            'active_theme', COALESCE(v_theme.theme_name, 'Institutional Blue'),
            'academic_session', COALESCE(v_settings.general_settings ->> 'academic_session', '2026-27'),
            'sitemap_count', (SELECT COUNT(*) FROM public.website_pages WHERE institute_id = p_institute_id AND workflow_status = 'published' AND deleted_at IS NULL),
            'seo_score', v_last_seo.score,
            'seo_audited_at', v_last_seo.created_at
        ),
        'section_breakdown', v_sections,
        'traffic_series', v_traffic,
        'recent_activity', v_recent_activity,
        'recent_enquiries', v_recent_enquiries
    );
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. Pages Management + Page Editor + Visual Builder SPs
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_list_pages_filtered(
    p_institute_id UUID,
    p_search TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_campus_id UUID DEFAULT NULL,
    p_page_type TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_search TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_status TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_status, ''))), '');
    v_ptype TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_page_type, ''))), '');
BEGIN
    PERFORM public.fn_cms_seed_lookups(p_institute_id);

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', p.id::text,
            'institute_id', p.institute_id::text,
            'campus_id', p.campus_id::text,
            'campus_name', COALESCE(c.name, 'All Campuses'),
            'slug', p.slug,
            'title', p.title,
            'subtitle', p.subtitle,
            'page_group', p.page_group,
            'page_type', COALESCE(NULLIF(p.page_type, ''), CASE WHEN p.is_homepage THEN 'homepage' ELSE 'standard' END),
            'layout_template', p.layout_template,
            'hero_image_url', p.hero_image_url,
            'hero_icon', p.hero_icon,
            'eyebrow', p.eyebrow,
            'is_homepage', p.is_homepage,
            'is_system_page', p.is_system_page,
            'is_visible', COALESCE(p.is_visible, TRUE),
            'workflow_status', p.workflow_status,
            'schedule_publish_at', p.schedule_publish_at,
            'academic_session', p.academic_session,
            'seo_title', p.seo_title,
            'seo_description', p.seo_description,
            'canonical_url', p.canonical_url,
            'og_image_url', p.og_image_url,
            'robots_directive', p.robots_directive,
            'indexing_enabled', COALESCE(p.indexing_enabled, TRUE),
            'target_keywords', to_jsonb(COALESCE(p.target_keywords, '{}'::text[])),
            'section_count', (SELECT COUNT(*) FROM public.website_page_sections s WHERE s.page_id = p.id),
            'version_count', (SELECT COUNT(*) FROM public.website_page_versions v WHERE v.page_id = p.id),
            'seo_score', (
                (CASE WHEN COALESCE(LENGTH(BTRIM(p.seo_title)), 0) >= 10 THEN 35 ELSE 10 END) +
                (CASE WHEN COALESCE(LENGTH(BTRIM(p.seo_description)), 0) >= 30 THEN 35 ELSE 10 END) +
                (CASE WHEN COALESCE(p.indexing_enabled, TRUE) THEN 15 ELSE 0 END) +
                (CASE WHEN COALESCE(LENGTH(BTRIM(p.hero_image_url)), 0) > 0 THEN 15 ELSE 5 END)
            ),
            'modified_by_name', COALESCE(pr.full_name, 'Admin'),
            'published_at', p.published_at,
            'created_at', p.created_at,
            'updated_at', p.updated_at
        ) ORDER BY p.is_homepage DESC, p.page_group ASC, p.slug ASC)
        FROM public.website_pages p
        LEFT JOIN public.campuses c ON c.id = p.campus_id
        LEFT JOIN public.profiles pr ON pr.id = p.updated_by
        WHERE p.institute_id = p_institute_id
          AND p.deleted_at IS NULL
          AND (v_cat IS NULL OR v_cat = 'all' OR LOWER(p.page_group) = v_cat)
          AND (v_status IS NULL OR v_status = 'all' OR LOWER(p.workflow_status) = v_status)
          AND (v_ptype IS NULL OR v_ptype = 'all' OR LOWER(COALESCE(p.page_type, 'standard')) = v_ptype)
          AND (p_campus_id IS NULL OR p.campus_id = p_campus_id OR p.campus_id IS NULL)
          AND (
              v_search IS NULL
              OR LOWER(p.title) LIKE '%' || v_search || '%'
              OR LOWER(p.slug) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(p.seo_title, '')) LIKE '%' || v_search || '%'
          )
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_save_page_full(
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
    v_existing public.website_pages%ROWTYPE;
    v_next_ver INTEGER;
    v_slug TEXT;
    v_title TEXT;
    v_status TEXT;
    v_sections JSONB;
BEGIN
    SELECT * INTO v_existing
    FROM public.website_pages
    WHERE id = p_page_id AND institute_id = p_institute_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Page not found', 'status_code', 404);
    END IF;

    -- Save version snapshot prior to update
    SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_next_ver
    FROM public.website_page_versions
    WHERE page_id = p_page_id;

    SELECT COALESCE(jsonb_agg(to_jsonb(s) ORDER BY s.sort_order), '[]'::jsonb)
    INTO v_sections
    FROM public.website_page_sections s
    WHERE s.page_id = p_page_id;

    INSERT INTO public.website_page_versions (
        institute_id, page_id, version_number, snapshot, change_note, workflow_status, created_by
    ) VALUES (
        p_institute_id, p_page_id, v_next_ver,
        jsonb_build_object('page', to_jsonb(v_existing), 'sections', v_sections),
        COALESCE(NULLIF(BTRIM(p_payload ->> 'change_note'), ''), 'Saved update'),
        v_existing.workflow_status,
        p_actor_id
    );

    v_title := COALESCE(NULLIF(LEFT(BTRIM(p_payload ->> 'title'), 180), ''), v_existing.title);
    v_slug := COALESCE(
        NULLIF(TRIM(BOTH '/' FROM LOWER(BTRIM(COALESCE(p_payload ->> 'slug', '')))), ''),
        v_existing.slug
    );
    IF v_existing.is_homepage THEN
        v_slug := v_existing.slug;
    END IF;
    v_status := LOWER(COALESCE(NULLIF(p_payload ->> 'workflow_status', ''), v_existing.workflow_status));
    IF v_status NOT IN ('draft', 'in_review', 'approved', 'published', 'archived') THEN
        v_status := v_existing.workflow_status;
    END IF;

    UPDATE public.website_pages
    SET title = v_title,
        slug = v_slug,
        subtitle = CASE WHEN p_payload ? 'subtitle' THEN p_payload ->> 'subtitle' ELSE subtitle END,
        page_group = COALESCE(NULLIF(BTRIM(p_payload ->> 'page_group'), ''), page_group),
        page_type = COALESCE(NULLIF(BTRIM(p_payload ->> 'page_type'), ''), page_type),
        layout_template = COALESCE(NULLIF(BTRIM(p_payload ->> 'layout_template'), ''), layout_template),
        campus_id = CASE
            WHEN NOT (p_payload ? 'campus_id') THEN campus_id
            WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id', '')), '') IS NULL THEN NULL
            ELSE (p_payload ->> 'campus_id')::uuid
        END,
        hero_image_url = CASE WHEN p_payload ? 'hero_image_url' THEN p_payload ->> 'hero_image_url' ELSE hero_image_url END,
        hero_icon = CASE WHEN p_payload ? 'hero_icon' THEN p_payload ->> 'hero_icon' ELSE hero_icon END,
        eyebrow = CASE WHEN p_payload ? 'eyebrow' THEN p_payload ->> 'eyebrow' ELSE eyebrow END,
        is_visible = CASE WHEN p_payload ? 'is_visible' THEN COALESCE((p_payload ->> 'is_visible')::boolean, TRUE) ELSE is_visible END,
        academic_session = CASE WHEN p_payload ? 'academic_session' THEN p_payload ->> 'academic_session' ELSE academic_session END,
        schedule_publish_at = CASE
            WHEN NOT (p_payload ? 'schedule_publish_at') THEN schedule_publish_at
            WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'schedule_publish_at', '')), '') IS NULL THEN NULL
            ELSE (p_payload ->> 'schedule_publish_at')::timestamptz
        END,
        workflow_status = v_status,
        published_at = CASE WHEN v_status = 'published' THEN COALESCE(published_at, NOW()) ELSE published_at END,
        published_by = CASE WHEN v_status = 'published' THEN COALESCE(p_actor_id, published_by) ELSE published_by END,
        seo_title = CASE WHEN p_payload ? 'seo_title' THEN p_payload ->> 'seo_title' ELSE seo_title END,
        seo_description = CASE WHEN p_payload ? 'seo_description' THEN p_payload ->> 'seo_description' ELSE seo_description END,
        seo_keywords = CASE WHEN p_payload ? 'seo_keywords' THEN p_payload ->> 'seo_keywords' ELSE seo_keywords END,
        canonical_url = CASE WHEN p_payload ? 'canonical_url' THEN p_payload ->> 'canonical_url' ELSE canonical_url END,
        og_title = CASE WHEN p_payload ? 'og_title' THEN p_payload ->> 'og_title' ELSE og_title END,
        og_description = CASE WHEN p_payload ? 'og_description' THEN p_payload ->> 'og_description' ELSE og_description END,
        og_image_url = CASE WHEN p_payload ? 'og_image_url' THEN p_payload ->> 'og_image_url' ELSE og_image_url END,
        robots_directive = COALESCE(NULLIF(BTRIM(p_payload ->> 'robots_directive'), ''), robots_directive),
        indexing_enabled = CASE WHEN p_payload ? 'indexing_enabled' THEN COALESCE((p_payload ->> 'indexing_enabled')::boolean, TRUE) ELSE indexing_enabled END,
        target_keywords = CASE
            WHEN p_payload ? 'target_keywords' AND jsonb_typeof(p_payload -> 'target_keywords') = 'array'
            THEN ARRAY(SELECT jsonb_array_elements_text(p_payload -> 'target_keywords'))
            ELSE target_keywords
        END,
        sidebar_config = CASE WHEN p_payload ? 'sidebar_config' THEN COALESCE(p_payload -> 'sidebar_config', sidebar_config) ELSE sidebar_config END,
        right_rail_config = CASE WHEN p_payload ? 'right_rail_config' THEN COALESCE(p_payload -> 'right_rail_config', right_rail_config) ELSE right_rail_config END,
        metadata = CASE WHEN p_payload ? 'metadata' THEN COALESCE(p_payload -> 'metadata', metadata) ELSE metadata END,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_page_id
    RETURNING * INTO v_existing;

    PERFORM public.fn_cms_write_audit_log(
        p_institute_id, p_actor_id, 'Updated Page', v_existing.title, 'website_page',
        jsonb_build_object('page_id', p_page_id, 'slug', v_existing.slug, 'status', v_existing.workflow_status)
    );

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_existing));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_duplicate_page(
    p_institute_id UUID,
    p_page_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_src public.website_pages%ROWTYPE;
    v_new_id UUID;
    v_new_slug TEXT;
BEGIN
    SELECT * INTO v_src
    FROM public.website_pages
    WHERE id = p_page_id AND institute_id = p_institute_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Source page not found', 'status_code', 404);
    END IF;

    v_new_slug := v_src.slug || '-copy-' || SUBSTRING(gen_random_uuid()::text, 1, 5);

    INSERT INTO public.website_pages (
        institute_id, campus_id, slug, title, subtitle, page_group, page_type,
        layout_template, hero_image_url, hero_icon, eyebrow, is_homepage, is_system_page,
        is_visible, workflow_status, seo_title, seo_description, seo_keywords,
        og_image_url, robots_directive, indexing_enabled, sidebar_config, right_rail_config,
        metadata, created_by, updated_by
    ) VALUES (
        p_institute_id, v_src.campus_id, v_new_slug, v_src.title || ' (Copy)', v_src.subtitle,
        v_src.page_group, COALESCE(v_src.page_type, 'standard'), v_src.layout_template,
        v_src.hero_image_url, v_src.hero_icon, v_src.eyebrow, FALSE, FALSE,
        TRUE, 'draft', v_src.seo_title, v_src.seo_description, v_src.seo_keywords,
        v_src.og_image_url, v_src.robots_directive, v_src.indexing_enabled,
        v_src.sidebar_config, v_src.right_rail_config, v_src.metadata, p_actor_id, p_actor_id
    ) RETURNING id INTO v_new_id;

    INSERT INTO public.website_page_sections (
        institute_id, page_id, section_type, title, config, style_config, is_visible, sort_order
    )
    SELECT p_institute_id, v_new_id, section_type, title, config, style_config, is_visible, sort_order
    FROM public.website_page_sections
    WHERE page_id = p_page_id
    ORDER BY sort_order ASC;

    PERFORM public.fn_cms_write_audit_log(
        p_institute_id, p_actor_id, 'Duplicated Page', v_src.title || ' (Copy)', 'website_page',
        jsonb_build_object('source_id', p_page_id, 'new_id', v_new_id, 'slug', v_new_slug)
    );

    RETURN jsonb_build_object('success', TRUE, 'data', (SELECT to_jsonb(p) FROM public.website_pages p WHERE id = v_new_id));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_archive_restore_delete_page(
    p_institute_id UUID,
    p_page_id UUID,
    p_action TEXT,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_act TEXT := LOWER(BTRIM(COALESCE(p_action, 'archive')));
    v_page public.website_pages%ROWTYPE;
    v_menu_refs INTEGER;
BEGIN
    SELECT * INTO v_page
    FROM public.website_pages
    WHERE id = p_page_id AND institute_id = p_institute_id AND deleted_at IS NULL
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Page not found', 'status_code', 404);
    END IF;

    IF v_act = 'delete' THEN
        IF v_page.is_homepage OR v_page.is_system_page THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'System/Homepage pages cannot be permanently deleted; you may hide or unpublish them.', 'status_code', 409);
        END IF;
        SELECT COUNT(*) INTO v_menu_refs
        FROM public.website_navigation_items ni
        WHERE ni.institute_id = p_institute_id
          AND TRIM(BOTH '/' FROM LOWER(ni.target_url)) = TRIM(BOTH '/' FROM LOWER(v_page.slug));
        IF v_menu_refs > 0 THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'This page is linked by ' || v_menu_refs || ' navigation menu item(s). Remove or relink them first.', 'status_code', 409);
        END IF;
        UPDATE public.website_pages SET deleted_at = NOW(), updated_by = p_actor_id, updated_at = NOW() WHERE id = p_page_id;
    ELSIF v_act = 'restore' THEN
        UPDATE public.website_pages SET workflow_status = 'draft', updated_by = p_actor_id, updated_at = NOW() WHERE id = p_page_id;
    ELSE
        IF v_page.is_homepage THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Homepage cannot be archived.', 'status_code', 409);
        END IF;
        UPDATE public.website_pages SET workflow_status = 'archived', updated_by = p_actor_id, updated_at = NOW() WHERE id = p_page_id;
    END IF;

    PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, INITCAP(v_act) || ' Page', v_page.title, 'website_page', jsonb_build_object('page_id', p_page_id));
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_bulk_save_page_sections(
    p_institute_id UUID,
    p_page_id UUID,
    p_sections JSONB,
    p_change_note TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_page public.website_pages%ROWTYPE;
    v_next_ver INTEGER;
    v_old_sections JSONB;
    v_item JSONB;
    v_idx INTEGER := 0;
    v_sid UUID;
    v_keep_ids UUID[] := ARRAY[]::UUID[];
BEGIN
    SELECT * INTO v_page
    FROM public.website_pages
    WHERE id = p_page_id AND institute_id = p_institute_id AND deleted_at IS NULL
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Page not found', 'status_code', 404);
    END IF;

    SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_next_ver
    FROM public.website_page_versions WHERE page_id = p_page_id;

    SELECT COALESCE(jsonb_agg(to_jsonb(s) ORDER BY s.sort_order), '[]'::jsonb)
    INTO v_old_sections
    FROM public.website_page_sections s WHERE s.page_id = p_page_id;

    INSERT INTO public.website_page_versions (
        institute_id, page_id, version_number, snapshot, change_note, workflow_status, created_by
    ) VALUES (
        p_institute_id, p_page_id, v_next_ver,
        jsonb_build_object('page', to_jsonb(v_page), 'sections', v_old_sections),
        COALESCE(NULLIF(BTRIM(p_change_note), ''), 'Page Builder layout save'),
        v_page.workflow_status, p_actor_id
    );

    FOR v_item IN SELECT jsonb_array_elements(COALESCE(p_sections, '[]'::jsonb))
    LOOP
        v_idx := v_idx + 1;
        v_sid := CASE
            WHEN NULLIF(BTRIM(COALESCE(v_item ->> 'id', '')), '') ~* '^[0-9a-f-]{36}$'
            THEN (v_item ->> 'id')::uuid ELSE NULL
        END;

        IF v_sid IS NOT NULL AND EXISTS (SELECT 1 FROM public.website_page_sections WHERE id = v_sid AND page_id = p_page_id) THEN
            UPDATE public.website_page_sections
            SET section_type = COALESCE(NULLIF(v_item ->> 'section_type', ''), section_type),
                title = v_item ->> 'title',
                config = COALESCE(v_item -> 'config', config),
                style_config = COALESCE(v_item -> 'style_config', style_config),
                is_visible = COALESCE((v_item ->> 'is_visible')::boolean, TRUE),
                sort_order = v_idx,
                schedule_start = CASE WHEN NULLIF(BTRIM(COALESCE(v_item ->> 'schedule_start', '')), '') IS NOT NULL THEN (v_item ->> 'schedule_start')::timestamptz ELSE NULL END,
                schedule_end = CASE WHEN NULLIF(BTRIM(COALESCE(v_item ->> 'schedule_end', '')), '') IS NOT NULL THEN (v_item ->> 'schedule_end')::timestamptz ELSE NULL END,
                updated_at = NOW()
            WHERE id = v_sid;
            v_keep_ids := array_append(v_keep_ids, v_sid);
        ELSE
            INSERT INTO public.website_page_sections (
                institute_id, page_id, section_type, title, config, style_config, is_visible, sort_order
            ) VALUES (
                p_institute_id, p_page_id,
                COALESCE(NULLIF(v_item ->> 'section_type', ''), 'rich_text'),
                v_item ->> 'title',
                COALESCE(v_item -> 'config', '{}'::jsonb),
                COALESCE(v_item -> 'style_config', '{}'::jsonb),
                COALESCE((v_item ->> 'is_visible')::boolean, TRUE),
                v_idx
            )
            RETURNING id INTO v_sid;
            v_keep_ids := array_append(v_keep_ids, v_sid);
        END IF;
    END LOOP;

    DELETE FROM public.website_page_sections
    WHERE page_id = p_page_id AND NOT (id = ANY(v_keep_ids));

    UPDATE public.website_pages SET updated_by = p_actor_id, updated_at = NOW() WHERE id = p_page_id;

    PERFORM public.fn_cms_write_audit_log(
        p_institute_id, p_actor_id, 'Updated Page Builder Layout', v_page.title, 'website_page',
        jsonb_build_object('page_id', p_page_id, 'section_count', v_idx)
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'sections', COALESCE((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.sort_order) FROM public.website_page_sections s WHERE s.page_id = p_page_id), '[]'::jsonb)
    );
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Content Management Overview & Approval Workflows
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_get_content_stats(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_counts JSONB;
BEGIN
    SELECT jsonb_object_agg(ct, cnt) INTO v_counts FROM (
        SELECT content_type AS ct, COUNT(*) AS cnt
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND deleted_at IS NULL
        GROUP BY content_type
    ) x;

    RETURN jsonb_build_object(
        'by_type', COALESCE(v_counts, '{}'::jsonb),
        'total_content', (SELECT COUNT(*) FROM public.website_content_items WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'published', (SELECT COUNT(*) FROM public.website_content_items WHERE institute_id = p_institute_id AND workflow_status = 'published' AND deleted_at IS NULL),
        'draft', (SELECT COUNT(*) FROM public.website_content_items WHERE institute_id = p_institute_id AND workflow_status = 'draft' AND deleted_at IS NULL),
        'in_review', (SELECT COUNT(*) FROM public.website_content_items WHERE institute_id = p_institute_id AND workflow_status = 'in_review' AND deleted_at IS NULL),
        'archived', (SELECT COUNT(*) FROM public.website_content_items WHERE institute_id = p_institute_id AND workflow_status = 'archived' AND deleted_at IS NULL),
        'events_count', (SELECT COUNT(*) FROM public.events WHERE institute_id = p_institute_id),
        'programmes_count', (SELECT COUNT(*) FROM public.website_programmes WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'facilities_count', (SELECT COUNT(*) FROM public.website_facilities WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'campus_life_count', (SELECT COUNT(*) FROM public.website_campus_life_items WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'gallery_albums_count', (SELECT COUNT(*) FROM public.website_gallery_albums WHERE institute_id = p_institute_id AND deleted_at IS NULL)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_content_filtered(
    p_institute_id UUID,
    p_content_type TEXT,
    p_status TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_campus_id UUID DEFAULT NULL,
    p_search TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_ct TEXT := LOWER(BTRIM(COALESCE(p_content_type, 'news')));
    v_st TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_status, ''))), '');
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(to_jsonb(w) || jsonb_build_object(
            'campus_name', COALESCE(c.name, 'All Campuses'),
            'updated_by_name', COALESCE(pr.full_name, w.author_name, 'Admin')
        ) ORDER BY w.is_featured DESC, w.sort_order ASC, w.created_at DESC)
        FROM public.website_content_items w
        LEFT JOIN public.campuses c ON c.id = w.campus_id
        LEFT JOIN public.profiles pr ON pr.id = w.updated_by
        WHERE w.institute_id = p_institute_id
          AND w.content_type = v_ct
          AND w.deleted_at IS NULL
          AND (v_st IS NULL OR v_st = 'all' OR LOWER(w.workflow_status) = v_st)
          AND (v_cat IS NULL OR v_cat = 'all' OR LOWER(COALESCE(w.category, '')) = v_cat)
          AND (p_campus_id IS NULL OR w.campus_id = p_campus_id OR w.campus_id IS NULL)
          AND (v_q IS NULL OR LOWER(w.title) LIKE '%' || v_q || '%' OR LOWER(COALESCE(w.summary, '')) LIKE '%' || v_q || '%')
        LIMIT 250
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_transition_content_workflow(
    p_institute_id UUID,
    p_content_type TEXT,
    p_item_id UUID,
    p_status TEXT,
    p_reason TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_st TEXT := LOWER(BTRIM(COALESCE(p_status, 'draft')));
    v_row public.website_content_items%ROWTYPE;
BEGIN
    IF v_st NOT IN ('draft', 'in_review', 'approved', 'published', 'archived') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid workflow status', 'status_code', 400);
    END IF;

    UPDATE public.website_content_items
    SET workflow_status = v_st,
        rejection_reason = CASE WHEN v_st = 'draft' AND p_reason IS NOT NULL THEN p_reason ELSE rejection_reason END,
        approved_by = CASE WHEN v_st IN ('approved', 'published') THEN COALESCE(p_actor_id, approved_by) ELSE approved_by END,
        approved_at = CASE WHEN v_st IN ('approved', 'published') THEN COALESCE(approved_at, NOW()) ELSE approved_at END,
        published_at = CASE WHEN v_st = 'published' THEN COALESCE(published_at, NOW()) ELSE published_at END,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_item_id AND institute_id = p_institute_id AND content_type = LOWER(BTRIM(p_content_type)) AND deleted_at IS NULL
    RETURNING * INTO v_row;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Content item not found', 'status_code', 404);
    END IF;

    PERFORM public.fn_cms_write_audit_log(
        p_institute_id, p_actor_id, INITCAP(REPLACE(v_st, '_', ' ')) || ' Content', v_row.title, p_content_type,
        jsonb_build_object('item_id', p_item_id, 'status', v_st, 'reason', p_reason)
    );

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. Media Library Folders, Metadata, Usage Check & Consent SPs
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_list_media_folders(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.fn_cms_seed_lookups(p_institute_id);

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', f.id::text,
            'parent_id', f.parent_id::text,
            'name', f.name,
            'slug', f.slug,
            'sort_order', f.sort_order,
            'asset_count', (SELECT COUNT(*) FROM public.media_assets m WHERE m.folder_id = f.id AND m.deleted_at IS NULL)
        ) ORDER BY f.sort_order ASC, f.name ASC)
        FROM public.media_folders f
        WHERE f.institute_id = p_institute_id
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_media_folder(
    p_institute_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_fid UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'id', '')), '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_name TEXT := LEFT(BTRIM(COALESCE(p_payload ->> 'name', '')), 80);
    v_row public.media_folders%ROWTYPE;
BEGIN
    IF v_name = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Folder name is required', 'status_code', 400);
    END IF;

    IF v_fid IS NOT NULL THEN
        UPDATE public.media_folders
        SET name = v_name,
            slug = TRIM(BOTH '-' FROM REGEXP_REPLACE(LOWER(v_name), '[^a-z0-9]+', '-', 'g')),
            updated_at = NOW()
        WHERE id = v_fid AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.media_folders (institute_id, name, slug, sort_order)
        VALUES (
            p_institute_id,
            v_name,
            TRIM(BOTH '-' FROM REGEXP_REPLACE(LOWER(v_name), '[^a-z0-9]+', '-', 'g')),
            COALESCE((p_payload ->> 'sort_order')::integer, 99)
        )
        RETURNING * INTO v_row;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_media_filtered(
    p_institute_id UUID,
    p_media_group TEXT DEFAULT NULL,
    p_folder_id UUID DEFAULT NULL,
    p_campus_id UUID DEFAULT NULL,
    p_search TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_grp TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_media_group, ''))), '');
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
    v_items JSONB := '[]'::jsonb;
    v_summary JSONB;
BEGIN
    SELECT jsonb_build_object(
        'total_count', COUNT(*),
        'total_bytes', COALESCE(SUM(file_size_bytes), 0),
        'quota_bytes', 53687091200::bigint,
        'images_count', COUNT(*) FILTER (WHERE mime_type LIKE 'image/%'),
        'videos_count', COUNT(*) FILTER (WHERE mime_type LIKE 'video/%'),
        'documents_count', COUNT(*) FILTER (WHERE mime_type = 'application/pdf' OR mime_type LIKE '%document%' OR mime_type LIKE 'text/%'),
        'other_count', COUNT(*) FILTER (WHERE mime_type NOT LIKE 'image/%' AND mime_type NOT LIKE 'video/%' AND mime_type <> 'application/pdf' AND mime_type NOT LIKE '%document%' AND mime_type NOT LIKE 'text/%')
    ) INTO v_summary
    FROM public.media_assets
    WHERE institute_id = p_institute_id AND deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(to_jsonb(m) || jsonb_build_object(
        'folder_name', COALESCE(f.name, 'General'),
        'campus_name', COALESCE(c.name, 'All Campuses'),
        'usage_count', (SELECT COUNT(*) FROM public.media_usage u WHERE u.media_asset_id = m.id)
            + (SELECT COUNT(*) FROM public.website_pages wp WHERE wp.institute_id = p_institute_id AND wp.deleted_at IS NULL AND wp.hero_image_url = m.public_url)
            + (SELECT COUNT(*) FROM public.website_content_items wc WHERE wc.institute_id = p_institute_id AND wc.deleted_at IS NULL AND (wc.image_url = m.public_url OR wc.document_url = m.public_url))
    ) ORDER BY m.created_at DESC), '[]'::jsonb) INTO v_items
    FROM public.media_assets m
    LEFT JOIN public.media_folders f ON f.id = m.folder_id
    LEFT JOIN public.campuses c ON c.id = m.campus_id
    WHERE m.institute_id = p_institute_id
      AND m.deleted_at IS NULL
      AND (p_folder_id IS NULL OR m.folder_id = p_folder_id)
      AND (p_campus_id IS NULL OR m.campus_id = p_campus_id OR m.campus_id IS NULL)
      AND (
          v_grp IS NULL OR v_grp = 'all'
          OR (v_grp = 'image' AND m.mime_type LIKE 'image/%')
          OR (v_grp = 'video' AND m.mime_type LIKE 'video/%')
          OR (v_grp = 'document' AND (m.mime_type = 'application/pdf' OR m.mime_type LIKE '%document%' OR m.mime_type LIKE 'text/%'))
          OR (v_grp = 'other' AND m.mime_type NOT LIKE 'image/%' AND m.mime_type NOT LIKE 'video/%' AND m.mime_type <> 'application/pdf')
      )
      AND (
          v_q IS NULL
          OR LOWER(m.file_name) LIKE '%' || v_q || '%'
          OR LOWER(COALESCE(m.alt_text, '')) LIKE '%' || v_q || '%'
          OR LOWER(COALESCE(m.caption, '')) LIKE '%' || v_q || '%'
          OR EXISTS (SELECT 1 FROM unnest(m.tags) t WHERE LOWER(t) LIKE '%' || v_q || '%')
      )
    LIMIT 300;

    RETURN jsonb_build_object('summary', v_summary, 'items', v_items);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_update_media_asset(
    p_institute_id UUID,
    p_asset_id UUID,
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
    UPDATE public.media_assets
    SET file_name = COALESCE(NULLIF(LEFT(BTRIM(p_payload ->> 'file_name'), 180), ''), file_name),
        alt_text = CASE WHEN p_payload ? 'alt_text' THEN p_payload ->> 'alt_text' ELSE alt_text END,
        caption = CASE WHEN p_payload ? 'caption' THEN p_payload ->> 'caption' ELSE caption END,
        folder_id = CASE
            WHEN NOT (p_payload ? 'folder_id') THEN folder_id
            WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'folder_id', '')), '') IS NULL THEN NULL
            ELSE (p_payload ->> 'folder_id')::uuid
        END,
        campus_id = CASE
            WHEN NOT (p_payload ? 'campus_id') THEN campus_id
            WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id', '')), '') IS NULL THEN NULL
            ELSE (p_payload ->> 'campus_id')::uuid
        END,
        tags = CASE
            WHEN p_payload ? 'tags' AND jsonb_typeof(p_payload -> 'tags') = 'array'
            THEN ARRAY(SELECT jsonb_array_elements_text(p_payload -> 'tags'))
            ELSE tags
        END,
        consent_verified = CASE WHEN p_payload ? 'consent_verified' THEN COALESCE((p_payload ->> 'consent_verified')::boolean, FALSE) ELSE consent_verified END
    WHERE id = p_asset_id AND institute_id = p_institute_id AND deleted_at IS NULL
    RETURNING * INTO v_row;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Media asset not found', 'status_code', 404);
    END IF;

    PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, 'Updated Media Metadata', v_row.file_name, 'media_asset', '{}'::jsonb);
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. Navigation & Menus Management SPs
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_list_menus(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.fn_website_seed_defaults(p_institute_id);

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', nm.id::text,
            'menu_key', nm.menu_key,
            'title', nm.title,
            'campus_id', nm.campus_id::text,
            'is_active', nm.is_active,
            'item_count', (SELECT COUNT(*) FROM public.website_navigation_items ni WHERE ni.menu_id = nm.id),
            'updated_at', nm.updated_at
        ) ORDER BY nm.menu_key = 'header' DESC, nm.title ASC)
        FROM public.website_navigation_menus nm
        WHERE nm.institute_id = p_institute_id
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_menu(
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
    v_id UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'id', '')), '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_key TEXT := LOWER(TRIM(BOTH '_' FROM REGEXP_REPLACE(COALESCE(NULLIF(BTRIM(p_payload ->> 'menu_key'), ''), BTRIM(p_payload ->> 'title'), 'custom_menu'), '[^a-zA-Z0-9]+', '_', 'g')));
    v_title TEXT := LEFT(BTRIM(COALESCE(p_payload ->> 'title', '')), 120);
    v_row public.website_navigation_menus%ROWTYPE;
BEGIN
    IF v_title = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Menu title is required', 'status_code', 400);
    END IF;

    IF v_id IS NOT NULL THEN
        UPDATE public.website_navigation_menus
        SET title = v_title,
            is_active = COALESCE((p_payload ->> 'is_active')::boolean, is_active),
            updated_at = NOW()
        WHERE id = v_id AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.website_navigation_menus (institute_id, menu_key, title, is_active)
        VALUES (p_institute_id, v_key, v_title, COALESCE((p_payload ->> 'is_active')::boolean, TRUE))
        ON CONFLICT (institute_id, COALESCE(campus_id, '00000000-0000-0000-0000-000000000000'::uuid), menu_key)
        DO UPDATE SET title = EXCLUDED.title, is_active = EXCLUDED.is_active, updated_at = NOW()
        RETURNING * INTO v_row;
    END IF;

    PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, 'Saved Menu', v_row.title, 'website_menu', '{}'::jsonb);
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_reorder_navigation(
    p_institute_id UUID,
    p_items JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_it JSONB;
    v_id UUID;
    v_parent UUID;
BEGIN
    FOR v_it IN SELECT jsonb_array_elements(COALESCE(p_items, '[]'::jsonb))
    LOOP
        v_id := (v_it ->> 'id')::uuid;
        v_parent := CASE WHEN NULLIF(BTRIM(COALESCE(v_it ->> 'parent_id', '')), '') ~* '^[0-9a-f-]{36}$' THEN (v_it ->> 'parent_id')::uuid ELSE NULL END;
        UPDATE public.website_navigation_items
        SET parent_id = v_parent,
            sort_order = COALESCE((v_it ->> 'sort_order')::integer, sort_order),
            is_visible = COALESCE((v_it ->> 'is_visible')::boolean, is_visible),
            updated_at = NOW()
        WHERE id = v_id AND institute_id = p_institute_id;
    END LOOP;

    PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, 'Reordered Navigation Menu', 'Navigation Items', 'website_menu', '{}'::jsonb);
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_find_broken_nav_links(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', ni.id::text,
            'label', ni.label,
            'target_url', ni.target_url,
            'menu_id', ni.menu_id::text
        ))
        FROM public.website_navigation_items ni
        WHERE ni.institute_id = p_institute_id
          AND ni.link_type IN ('internal', 'page')
          AND ni.target_url LIKE '/%'
          AND ni.target_url NOT IN ('/', '/contact', '/news-events', '/careers', '/admissions/apply', '/admissions/track', '/admissions/pay')
          AND NOT EXISTS (
              SELECT 1 FROM public.website_pages wp
              WHERE wp.institute_id = p_institute_id
                AND wp.deleted_at IS NULL
                AND wp.workflow_status = 'published'
                AND LOWER(TRIM(BOTH '/' FROM wp.slug)) = LOWER(TRIM(BOTH '/' FROM ni.target_url))
          )
    ), '[]'::jsonb);
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. Theme Versioning & Rollback SPs
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_list_theme_versions(
    p_institute_id UUID,
    p_theme_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', v.id::text,
            'theme_id', v.theme_id::text,
            'version_number', v.version_number,
            'change_note', v.change_note,
            'created_at', v.created_at
        ) ORDER BY v.version_number DESC)
        FROM public.website_theme_versions v
        WHERE v.institute_id = p_institute_id
          AND (p_theme_id IS NULL OR v.theme_id = p_theme_id)
        LIMIT 30
    ), '[]'::jsonb);
END;
$$;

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
            typography_config = CASE WHEN p_payload ? 'typography_config' THEN COALESCE(p_payload -> 'typography_config', typography_config) ELSE typography_config END,
            component_styles = CASE WHEN p_payload ? 'component_styles' THEN COALESCE(p_payload -> 'component_styles', component_styles) ELSE component_styles END,
            layout_config = CASE WHEN p_payload ? 'layout_config' THEN COALESCE(p_payload -> 'layout_config', layout_config) ELSE layout_config END,
            website_options = CASE WHEN p_payload ? 'website_options' THEN COALESCE(p_payload -> 'website_options', website_options) ELSE website_options END,
            custom_presets = CASE WHEN p_payload ? 'custom_presets' THEN COALESCE(p_payload -> 'custom_presets', custom_presets) ELSE custom_presets END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_theme_id;

        SELECT to_jsonb(t) INTO v_res FROM public.website_themes t WHERE t.id = v_theme_id;

        SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_next_ver FROM public.website_theme_versions WHERE theme_id = v_theme_id;
        INSERT INTO public.website_theme_versions (institute_id, theme_id, version_number, snapshot, change_note, created_by)
        VALUES (p_institute_id, v_theme_id, v_next_ver, v_res, COALESCE(NULLIF(p_payload ->> 'change_note', ''), 'Theme updated'), p_actor_id);

        PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, 'Updated Theme & Branding', COALESCE(v_res ->> 'theme_name', 'Theme'), 'website_theme', '{}'::jsonb);
    END IF;

    RETURN v_res;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_rollback_theme_version(
    p_institute_id UUID,
    p_version_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_ver public.website_theme_versions%ROWTYPE;
BEGIN
    SELECT * INTO v_ver
    FROM public.website_theme_versions
    WHERE id = p_version_id AND institute_id = p_institute_id
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Theme version not found', 'status_code', 404);
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'data', public.fn_cms_save_theme_full(p_institute_id, v_ver.snapshot || jsonb_build_object('change_note', 'Rollback to v' || v_ver.version_number), p_actor_id));
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. Forms Builder & Unified Enquiries Management SPs
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_list_forms_full(
    p_institute_id UUID,
    p_form_type TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_ft TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_form_type, ''))), '');
    v_st TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_status, ''))), '');
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', f.id::text,
            'slug', f.slug,
            'title', f.title,
            'description', f.description,
            'form_type', COALESCE(f.form_type, 'general'),
            'campus_id', f.campus_id::text,
            'is_active', f.is_active,
            'workflow_status', COALESCE(f.workflow_status, CASE WHEN f.is_active THEN 'published' ELSE 'draft' END),
            'is_multi_step', COALESCE(f.is_multi_step, FALSE),
            'captcha_enabled', COALESCE(f.captcha_enabled, FALSE),
            'consent_required', COALESCE(f.consent_required, TRUE),
            'field_count', (SELECT COUNT(*) FROM public.website_form_fields ff WHERE ff.form_id = f.id),
            'submissions_count', (SELECT COUNT(*) FROM public.website_form_submissions fs WHERE fs.form_id = f.id AND fs.status <> 'spam'),
            'created_at', f.created_at,
            'updated_at', f.updated_at
        ) ORDER BY f.updated_at DESC)
        FROM public.website_form_definitions f
        WHERE f.institute_id = p_institute_id
          AND (v_ft IS NULL OR v_ft = 'all' OR LOWER(COALESCE(f.form_type, 'general')) = v_ft)
          AND (v_st IS NULL OR v_st = 'all' OR LOWER(COALESCE(f.workflow_status, 'published')) = v_st)
          AND (v_q IS NULL OR LOWER(f.title) LIKE '%' || v_q || '%' OR LOWER(COALESCE(f.description, '')) LIKE '%' || v_q || '%')
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_form_detail(
    p_institute_id UUID,
    p_form_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_form public.website_form_definitions%ROWTYPE;
BEGIN
    SELECT * INTO v_form
    FROM public.website_form_definitions
    WHERE id = p_form_id AND institute_id = p_institute_id
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    RETURN jsonb_build_object(
        'form', to_jsonb(v_form),
        'fields', COALESCE((SELECT jsonb_agg(to_jsonb(ff) ORDER BY ff.step_number ASC, ff.sort_order ASC) FROM public.website_form_fields ff WHERE ff.form_id = p_form_id), '[]'::jsonb),
        'recent_submissions', COALESCE((SELECT jsonb_agg(to_jsonb(fs) ORDER BY fs.created_at DESC) FROM (SELECT * FROM public.website_form_submissions WHERE form_id = p_form_id ORDER BY created_at DESC LIMIT 25) fs), '[]'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_form_full(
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
    v_fid UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'id', '')), '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_title TEXT := LEFT(BTRIM(COALESCE(p_payload ->> 'title', '')), 180);
    v_slug TEXT;
    v_row public.website_form_definitions%ROWTYPE;
    v_fld JSONB;
    v_idx INTEGER := 0;
BEGIN
    IF v_title = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Form title is required', 'status_code', 400);
    END IF;

    v_slug := TRIM(BOTH '-' FROM REGEXP_REPLACE(LOWER(COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), v_title)), '[^a-z0-9]+', '-', 'g'));
    IF v_slug = '' THEN
        v_slug := 'form-' || SUBSTRING(gen_random_uuid()::text, 1, 6);
    END IF;

    IF v_fid IS NOT NULL THEN
        UPDATE public.website_form_definitions
        SET title = v_title,
            slug = v_slug,
            description = p_payload ->> 'description',
            form_type = COALESCE(NULLIF(p_payload ->> 'form_type', ''), 'general'),
            campus_id = CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id', '')), '') IS NOT NULL THEN (p_payload ->> 'campus_id')::uuid ELSE NULL END,
            submit_label = COALESCE(NULLIF(p_payload ->> 'submit_label', ''), 'Submit'),
            success_message = COALESCE(NULLIF(p_payload ->> 'success_message', ''), 'Thank you! Your submission has been received.'),
            notification_email = p_payload ->> 'notification_email',
            is_active = COALESCE((p_payload ->> 'is_active')::boolean, TRUE),
            workflow_status = COALESCE(NULLIF(p_payload ->> 'workflow_status', ''), 'published'),
            is_multi_step = COALESCE((p_payload ->> 'is_multi_step')::boolean, FALSE),
            captcha_enabled = COALESCE((p_payload ->> 'captcha_enabled')::boolean, FALSE),
            consent_required = COALESCE((p_payload ->> 'consent_required')::boolean, TRUE),
            submission_limit = (p_payload ->> 'submission_limit')::integer,
            redirect_url = p_payload ->> 'redirect_url',
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_fid AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.website_form_definitions (
            institute_id, slug, title, description, form_type, campus_id, submit_label,
            success_message, notification_email, is_active, workflow_status, is_multi_step,
            captcha_enabled, consent_required, submission_limit, redirect_url, updated_by
        ) VALUES (
            p_institute_id, v_slug, v_title, p_payload ->> 'description',
            COALESCE(NULLIF(p_payload ->> 'form_type', ''), 'general'),
            CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id', '')), '') IS NOT NULL THEN (p_payload ->> 'campus_id')::uuid ELSE NULL END,
            COALESCE(NULLIF(p_payload ->> 'submit_label', ''), 'Submit'),
            COALESCE(NULLIF(p_payload ->> 'success_message', ''), 'Thank you! Your submission has been received.'),
            p_payload ->> 'notification_email',
            COALESCE((p_payload ->> 'is_active')::boolean, TRUE),
            COALESCE(NULLIF(p_payload ->> 'workflow_status', ''), 'published'),
            COALESCE((p_payload ->> 'is_multi_step')::boolean, FALSE),
            COALESCE((p_payload ->> 'captcha_enabled')::boolean, FALSE),
            COALESCE((p_payload ->> 'consent_required')::boolean, TRUE),
            (p_payload ->> 'submission_limit')::integer,
            p_payload ->> 'redirect_url',
            p_actor_id
        )
        RETURNING * INTO v_row;
    END IF;

    IF p_payload ? 'fields' AND jsonb_typeof(p_payload -> 'fields') = 'array' THEN
        DELETE FROM public.website_form_fields WHERE form_id = v_row.id;
        FOR v_fld IN SELECT jsonb_array_elements(p_payload -> 'fields')
        LOOP
            v_idx := v_idx + 1;
            INSERT INTO public.website_form_fields (
                form_id, field_key, label, field_type, placeholder, help_text, default_value,
                options, is_required, width_cols, min_length, max_length, min_value, max_value,
                error_message, conditional_logic, step_number, icon_name, sort_order
            ) VALUES (
                v_row.id,
                COALESCE(NULLIF(BTRIM(v_fld ->> 'field_key'), ''), 'field_' || v_idx),
                LEFT(COALESCE(NULLIF(BTRIM(v_fld ->> 'label'), ''), 'Field ' || v_idx), 160),
                COALESCE(NULLIF(BTRIM(v_fld ->> 'field_type'), ''), 'text'),
                v_fld ->> 'placeholder',
                v_fld ->> 'help_text',
                v_fld ->> 'default_value',
                COALESCE(v_fld -> 'options', '[]'::jsonb),
                COALESCE((v_fld ->> 'is_required')::boolean, FALSE),
                LEAST(12, GREATEST(3, COALESCE((v_fld ->> 'width_cols')::integer, 6))),
                (v_fld ->> 'min_length')::integer,
                (v_fld ->> 'max_length')::integer,
                (v_fld ->> 'min_value')::numeric,
                (v_fld ->> 'max_value')::numeric,
                v_fld ->> 'error_message',
                COALESCE(v_fld -> 'conditional_logic', '{}'::jsonb),
                GREATEST(1, COALESCE((v_fld ->> 'step_number')::integer, 1)),
                v_fld ->> 'icon_name',
                v_idx
            );
        END LOOP;
    END IF;

    PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, 'Saved Form Definition', v_row.title, 'website_form', jsonb_build_object('form_id', v_row.id, 'fields', v_idx));
    RETURN jsonb_build_object('success', TRUE, 'data', public.fn_cms_get_form_detail(p_institute_id, v_row.id));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_delete_form(p_institute_id UUID, p_form_id UUID, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    DELETE FROM public.website_form_definitions WHERE id = p_form_id AND institute_id = p_institute_id;
    PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, 'Deleted Form', p_form_id::text, 'website_form', '{}'::jsonb);
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_enquiries_overview(
    p_institute_id UUID,
    p_status TEXT DEFAULT NULL,
    p_form_type TEXT DEFAULT NULL,
    p_campus_id UUID DEFAULT NULL,
    p_search TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_st TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_status, ''))), '');
    v_ft TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_form_type, ''))), '');
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
    v_rows JSONB := '[]'::jsonb;
    v_stats JSONB;
BEGIN
    SELECT jsonb_build_object(
        'total_submissions', COUNT(*) + (SELECT COUNT(*) FROM public.website_form_submissions fs WHERE fs.institute_id = p_institute_id AND fs.status <> 'spam'),
        'new_count', COUNT(*) FILTER (WHERE LOWER(COALESCE(status, 'new')) = 'new'),
        'in_progress_count', COUNT(*) FILTER (WHERE LOWER(COALESCE(status, '')) IN ('open', 'assigned', 'in_progress', 'waiting_response')),
        'resolved_count', COUNT(*) FILTER (WHERE LOWER(COALESCE(status, '')) IN ('resolved', 'closed'))
    ) INTO v_stats
    FROM public.contact_queries
    WHERE institute_id = p_institute_id AND COALESCE(is_archived, FALSE) = FALSE;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', q.id::text,
        'source', 'contact_query',
        'reference_number', COALESCE(q.reference_number, 'ENQ-' || UPPER(SUBSTRING(q.id::text, 1, 8))),
        'full_name', q.full_name,
        'email', q.email,
        'phone', q.mobile_number,
        'subject', q.subject,
        'message', q.message,
        'form_type', COALESCE(q.form_type, 'general'),
        'status', COALESCE(q.status, 'new'),
        'assigned_team', COALESCE(q.assigned_team, q.department_code, 'Unassigned'),
        'campus_name', COALESCE(c.name, 'All Campuses'),
        'created_at', q.created_at
    ) ORDER BY q.created_at DESC), '[]'::jsonb) INTO v_rows
    FROM public.contact_queries q
    LEFT JOIN public.campuses c ON c.id = q.campus_id
    WHERE q.institute_id = p_institute_id
      AND COALESCE(q.is_archived, FALSE) = FALSE
      AND (v_st IS NULL OR v_st = 'all' OR LOWER(COALESCE(q.status, 'new')) = v_st)
      AND (v_ft IS NULL OR v_ft = 'all' OR LOWER(COALESCE(q.form_type, 'general')) = v_ft)
      AND (p_campus_id IS NULL OR q.campus_id = p_campus_id OR q.campus_id IS NULL)
      AND (
          v_q IS NULL
          OR LOWER(COALESCE(q.full_name, '')) LIKE '%' || v_q || '%'
          OR LOWER(COALESCE(q.email, '')) LIKE '%' || v_q || '%'
          OR LOWER(COALESCE(q.subject, '')) LIKE '%' || v_q || '%'
          OR LOWER(COALESCE(q.reference_number, '')) LIKE '%' || v_q || '%'
      )
    LIMIT 200;

    RETURN jsonb_build_object('stats', v_stats, 'items', v_rows);
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. SEO Health Audits, Redirects, Keywords & Analytics SPs
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_run_seo_audit(
    p_institute_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_total_pages INTEGER;
    v_missing_title INTEGER;
    v_missing_desc INTEGER;
    v_missing_img_alt INTEGER;
    v_broken_nav INTEGER;
    v_score INTEGER := 100;
    v_issues JSONB := '[]'::jsonb;
    v_row public.website_seo_audits%ROWTYPE;
BEGIN
    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE COALESCE(LENGTH(BTRIM(seo_title)), 0) < 5),
           COUNT(*) FILTER (WHERE COALESCE(LENGTH(BTRIM(seo_description)), 0) < 15)
    INTO v_total_pages, v_missing_title, v_missing_desc
    FROM public.website_pages
    WHERE institute_id = p_institute_id AND workflow_status = 'published' AND deleted_at IS NULL;

    SELECT COUNT(*) INTO v_missing_img_alt
    FROM public.media_assets
    WHERE institute_id = p_institute_id AND deleted_at IS NULL
      AND mime_type LIKE 'image/%'
      AND COALESCE(LENGTH(BTRIM(alt_text)), 0) < 3;

    SELECT jsonb_array_length(public.fn_cms_find_broken_nav_links(p_institute_id)) INTO v_broken_nav;

    v_score := GREATEST(10, 100 - LEAST(35, v_missing_title * 3) - LEAST(35, v_missing_desc * 3) - LEAST(20, v_missing_img_alt * 2) - LEAST(20, v_broken_nav * 5));

    IF v_missing_title > 0 THEN
        v_issues := v_issues || jsonb_build_object('severity', 'warning', 'check', 'Missing SEO Titles', 'count', v_missing_title, 'message', v_missing_title || ' published page(s) lack a dedicated SEO title.');
    END IF;
    IF v_missing_desc > 0 THEN
        v_issues := v_issues || jsonb_build_object('severity', 'warning', 'check', 'Missing Meta Descriptions', 'count', v_missing_desc, 'message', v_missing_desc || ' published page(s) lack a meta description.');
    END IF;
    IF v_missing_img_alt > 0 THEN
        v_issues := v_issues || jsonb_build_object('severity', 'info', 'check', 'Missing Image Alt Text', 'count', v_missing_img_alt, 'message', v_missing_img_alt || ' media image(s) need descriptive alt text.');
    END IF;
    IF v_broken_nav > 0 THEN
        v_issues := v_issues || jsonb_build_object('severity', 'error', 'check', 'Broken Navigation Links', 'count', v_broken_nav, 'message', v_broken_nav || ' menu link(s) do not resolve to a published page.');
    END IF;

    INSERT INTO public.website_seo_audits (institute_id, score, summary, issues, audited_by)
    VALUES (
        p_institute_id,
        v_score,
        jsonb_build_object(
            'published_pages', v_total_pages,
            'missing_titles', v_missing_title,
            'missing_descriptions', v_missing_desc,
            'missing_alt_text', v_missing_img_alt,
            'broken_links', v_broken_nav,
            'sitemap_active', v_total_pages > 0
        ),
        v_issues,
        p_actor_id
    )
    RETURNING * INTO v_row;

    PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, 'Ran SEO Health Audit', 'Score ' || v_score || '/100', 'seo_audit', '{}'::jsonb);
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_seo_overview(
    p_institute_id UUID,
    p_days INTEGER DEFAULT 30,
    p_campus_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_days INTEGER := LEAST(GREATEST(COALESCE(p_days, 30), 1), 365);
    v_audit JSONB;
    v_top_pages JSONB;
    v_devices JSONB;
    v_series JSONB;
    v_redirects JSONB;
    v_keywords JSONB;
    v_views INTEGER;
    v_uniq INTEGER;
BEGIN
    SELECT to_jsonb(a) INTO v_audit
    FROM public.website_seo_audits a
    WHERE a.institute_id = p_institute_id
    ORDER BY a.created_at DESC LIMIT 1;

    IF v_audit IS NULL THEN
        v_audit := (public.fn_cms_run_seo_audit(p_institute_id, NULL) -> 'data');
    END IF;

    SELECT COUNT(*), COUNT(DISTINCT COALESCE(session_hash, id::text))
    INTO v_views, v_uniq
    FROM public.website_analytics_events
    WHERE institute_id = p_institute_id
      AND created_at >= NOW() - (v_days || ' days')::interval
      AND (p_campus_id IS NULL OR campus_id = p_campus_id);

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_top_pages FROM (
        SELECT page_path, COUNT(*) AS views, COUNT(DISTINCT COALESCE(session_hash, id::text)) AS unique_visitors
        FROM public.website_analytics_events
        WHERE institute_id = p_institute_id AND created_at >= NOW() - (v_days || ' days')::interval
          AND (p_campus_id IS NULL OR campus_id = p_campus_id)
        GROUP BY page_path ORDER BY views DESC LIMIT 15
    ) t;

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_devices FROM (
        SELECT COALESCE(NULLIF(device_type, ''), 'desktop') AS device_type, COUNT(*) AS count
        FROM public.website_analytics_events
        WHERE institute_id = p_institute_id AND created_at >= NOW() - (v_days || ' days')::interval
          AND (p_campus_id IS NULL OR campus_id = p_campus_id)
        GROUP BY 1 ORDER BY 2 DESC
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'day', TO_CHAR(d.day, 'Mon DD'),
        'views', COALESCE(e.views, 0),
        'unique_visitors', COALESCE(e.uniq, 0)
    ) ORDER BY d.day), '[]'::jsonb) INTO v_series
    FROM generate_series((CURRENT_DATE - LEAST(v_days - 1, 29)), CURRENT_DATE, INTERVAL '1 day') AS d(day)
    LEFT JOIN (
        SELECT created_at::date AS dt, COUNT(*) AS views, COUNT(DISTINCT COALESCE(session_hash, id::text)) AS uniq
        FROM public.website_analytics_events
        WHERE institute_id = p_institute_id AND created_at >= (CURRENT_DATE - LEAST(v_days - 1, 29))
          AND (p_campus_id IS NULL OR campus_id = p_campus_id)
        GROUP BY 1
    ) e ON e.dt = d.day::date;

    SELECT COALESCE(jsonb_agg(to_jsonb(r) ORDER BY r.from_path), '[]'::jsonb) INTO v_redirects
    FROM public.website_redirects r WHERE r.institute_id = p_institute_id;

    SELECT COALESCE(jsonb_agg(to_jsonb(k) ORDER BY k.keyword), '[]'::jsonb) INTO v_keywords
    FROM public.website_cms_keywords k WHERE k.institute_id = p_institute_id;

    RETURN jsonb_build_object(
        'audit', v_audit,
        'analytics', jsonb_build_object(
            'days', v_days,
            'total_views', v_views,
            'unique_visitors', v_uniq,
            'top_pages', v_top_pages,
            'devices', v_devices,
            'traffic_series', v_series
        ),
        'redirects', v_redirects,
        'keywords', v_keywords
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_redirect(p_institute_id UUID, p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_from TEXT := '/' || TRIM(BOTH '/' FROM LOWER(BTRIM(COALESCE(p_payload ->> 'from_path', ''))));
    v_to TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'to_path'), ''), '/');
    v_code INTEGER := COALESCE((p_payload ->> 'status_code')::integer, 301);
    v_row public.website_redirects%ROWTYPE;
BEGIN
    IF v_from = '/' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Source path is required', 'status_code', 400);
    END IF;
    IF v_code NOT IN (301, 302, 307, 308) THEN v_code := 301; END IF;

    INSERT INTO public.website_redirects (institute_id, from_path, to_path, status_code, is_active)
    VALUES (p_institute_id, v_from, v_to, v_code, COALESCE((p_payload ->> 'is_active')::boolean, TRUE))
    ON CONFLICT (institute_id, LOWER(from_path)) DO UPDATE
    SET to_path = EXCLUDED.to_path, status_code = EXCLUDED.status_code, is_active = EXCLUDED.is_active
    RETURNING * INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_keyword(p_institute_id UUID, p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_kw TEXT := LEFT(BTRIM(COALESCE(p_payload ->> 'keyword', '')), 120);
    v_row public.website_cms_keywords%ROWTYPE;
BEGIN
    IF v_kw = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Keyword is required', 'status_code', 400);
    END IF;
    INSERT INTO public.website_cms_keywords (institute_id, keyword, category, target_url)
    VALUES (p_institute_id, v_kw, COALESCE(NULLIF(p_payload ->> 'category', ''), 'general'), COALESCE(NULLIF(p_payload ->> 'target_url', ''), '/'))
    ON CONFLICT (institute_id, LOWER(keyword)) DO UPDATE
    SET category = EXCLUDED.category, target_url = EXCLUDED.target_url, updated_at = NOW()
    RETURNING * INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

-- -----------------------------------------------------------------------------
-- 9. CMS Global Settings, Role Permissions, Config Export/Import & Audit Logs
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_get_settings(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_row public.website_cms_settings%ROWTYPE;
    v_theme RECORD;
    v_inst RECORD;
BEGIN
    PERFORM public.fn_cms_seed_lookups(p_institute_id);

    SELECT name, address, phone, institute_email INTO v_inst FROM public.institutes WHERE id = p_institute_id LIMIT 1;
    SELECT * INTO v_theme FROM public.website_themes WHERE institute_id = p_institute_id AND campus_id IS NULL LIMIT 1;

    SELECT * INTO v_row
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id
      AND ((p_campus_id IS NULL AND campus_id IS NULL) OR campus_id = p_campus_id)
    ORDER BY (campus_id IS NOT NULL) DESC LIMIT 1;

    IF NOT FOUND THEN
        INSERT INTO public.website_cms_settings (institute_id, campus_id, contact_social_settings, default_seo_settings)
        VALUES (
            p_institute_id, p_campus_id,
            jsonb_build_object(
                'phone', COALESCE(v_theme.contact_phone, v_inst.phone, ''),
                'email', COALESCE(v_theme.contact_email, v_inst.institute_email, ''),
                'address', COALESCE(v_theme.contact_address, v_inst.address, ''),
                'social_links', COALESCE(v_theme.social_links, '[]'::jsonb)
            ),
            COALESCE(v_theme.seo_defaults, '{}'::jsonb)
        )
        RETURNING * INTO v_row;
    END IF;

    RETURN jsonb_build_object(
        'settings', to_jsonb(v_row),
        'brand_title', COALESCE(v_theme.brand_name, v_inst.name, ''),
        'tagline', COALESCE(v_theme.tagline, ''),
        'role_permissions', COALESCE((
            SELECT jsonb_agg(to_jsonb(rp) ORDER BY rp.role_code)
            FROM public.website_cms_role_permissions rp WHERE rp.institute_id = p_institute_id
        ), '[]'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_save_settings(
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
    v_cid UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id', '')), '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'campus_id')::uuid ELSE NULL END;
    v_id UUID;
    v_row public.website_cms_settings%ROWTYPE;
    v_next_ver INTEGER;
BEGIN
    SELECT id INTO v_id
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND ((v_cid IS NULL AND campus_id IS NULL) OR campus_id = v_cid)
    LIMIT 1;

    IF v_id IS NULL THEN
        INSERT INTO public.website_cms_settings (institute_id, campus_id) VALUES (p_institute_id, v_cid)
        RETURNING id INTO v_id;
    END IF;

    UPDATE public.website_cms_settings
    SET general_settings = CASE WHEN p_payload ? 'general_settings' THEN COALESCE(p_payload -> 'general_settings', general_settings) ELSE general_settings END,
        contact_social_settings = CASE WHEN p_payload ? 'contact_social_settings' THEN COALESCE(p_payload -> 'contact_social_settings', contact_social_settings) ELSE contact_social_settings END,
        content_display_settings = CASE WHEN p_payload ? 'content_display_settings' THEN COALESCE(p_payload -> 'content_display_settings', content_display_settings) ELSE content_display_settings END,
        default_seo_settings = CASE WHEN p_payload ? 'default_seo_settings' THEN COALESCE(p_payload -> 'default_seo_settings', default_seo_settings) ELSE default_seo_settings END,
        notification_preferences = CASE WHEN p_payload ? 'notification_preferences' THEN COALESCE(p_payload -> 'notification_preferences', notification_preferences) ELSE notification_preferences END,
        workflow_settings = CASE WHEN p_payload ? 'workflow_settings' THEN COALESCE(p_payload -> 'workflow_settings', workflow_settings) ELSE workflow_settings END,
        integrations_config = CASE WHEN p_payload ? 'integrations_config' THEN COALESCE(p_payload -> 'integrations_config', integrations_config) ELSE integrations_config END,
        security_settings = CASE WHEN p_payload ? 'security_settings' THEN COALESCE(p_payload -> 'security_settings', security_settings) ELSE security_settings END,
        webhooks_config = CASE WHEN p_payload ? 'webhooks_config' THEN COALESCE(p_payload -> 'webhooks_config', webhooks_config) ELSE webhooks_config END,
        custom_code_sandbox = CASE WHEN p_payload ? 'custom_code_sandbox' THEN COALESCE(p_payload -> 'custom_code_sandbox', custom_code_sandbox) ELSE custom_code_sandbox END,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = v_id
    RETURNING * INTO v_row;

    -- Keep theme contact/branding fields synced if updated from Settings tab
    IF p_payload ? 'brand_title' OR p_payload ? 'tagline' OR p_payload ? 'contact_social_settings' THEN
        UPDATE public.website_themes
        SET brand_name = COALESCE(NULLIF(BTRIM(p_payload ->> 'brand_title'), ''), brand_name),
            tagline = CASE WHEN p_payload ? 'tagline' THEN p_payload ->> 'tagline' ELSE tagline END,
            contact_phone = COALESCE(NULLIF(BTRIM(v_row.contact_social_settings ->> 'phone'), ''), contact_phone),
            contact_email = COALESCE(NULLIF(BTRIM(v_row.contact_social_settings ->> 'email'), ''), contact_email),
            contact_address = COALESCE(NULLIF(BTRIM(v_row.contact_social_settings ->> 'address'), ''), contact_address),
            social_links = CASE WHEN v_row.contact_social_settings ? 'social_links' THEN COALESCE(v_row.contact_social_settings -> 'social_links', social_links) ELSE social_links END,
            updated_at = NOW()
        WHERE institute_id = p_institute_id AND ((v_cid IS NULL AND campus_id IS NULL) OR campus_id = v_cid);
    END IF;

    SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_next_ver FROM public.website_cms_config_versions WHERE institute_id = p_institute_id;
    INSERT INTO public.website_cms_config_versions (institute_id, version_number, snapshot, change_note, created_by)
    VALUES (p_institute_id, v_next_ver, to_jsonb(v_row), COALESCE(NULLIF(p_payload ->> 'change_note', ''), 'CMS settings saved'), p_actor_id);

    PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, 'Updated CMS Settings', 'Website Settings', 'website_cms_settings', '{}'::jsonb);
    RETURN jsonb_build_object('success', TRUE, 'data', public.fn_cms_get_settings(p_institute_id, v_cid));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_save_role_permission(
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
    v_role TEXT := LOWER(BTRIM(COALESCE(p_payload ->> 'role_code', '')));
    v_row public.website_cms_role_permissions%ROWTYPE;
BEGIN
    IF v_role = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'role_code required', 'status_code', 400);
    END IF;
    UPDATE public.website_cms_role_permissions
    SET can_view_pages = COALESCE((p_payload ->> 'can_view_pages')::boolean, can_view_pages),
        can_create_pages = COALESCE((p_payload ->> 'can_create_pages')::boolean, can_create_pages),
        can_edit_pages = COALESCE((p_payload ->> 'can_edit_pages')::boolean, can_edit_pages),
        can_publish_pages = COALESCE((p_payload ->> 'can_publish_pages')::boolean, can_publish_pages),
        can_create_content = COALESCE((p_payload ->> 'can_create_content')::boolean, can_create_content),
        can_approve_content = COALESCE((p_payload ->> 'can_approve_content')::boolean, can_approve_content),
        can_manage_media = COALESCE((p_payload ->> 'can_manage_media')::boolean, can_manage_media),
        can_manage_forms = COALESCE((p_payload ->> 'can_manage_forms')::boolean, can_manage_forms),
        can_manage_seo = COALESCE((p_payload ->> 'can_manage_seo')::boolean, can_manage_seo),
        can_manage_settings = COALESCE((p_payload ->> 'can_manage_settings')::boolean, can_manage_settings),
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE institute_id = p_institute_id AND LOWER(role_code) = v_role
    RETURNING * INTO v_row;

    PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, 'Updated CMS Role Permissions', v_role, 'website_cms_role_permissions', p_payload);
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_audit_logs(
    p_institute_id UUID,
    p_search TEXT DEFAULT NULL,
    p_limit INTEGER DEFAULT 50
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(to_jsonb(a) ORDER BY a.created_at DESC)
        FROM (
            SELECT id::text AS id, user_name, user_email, user_role, action, resource, resource_type, status, ip_address, changes, created_at
            FROM public.audit_logs
            WHERE institute_id = p_institute_id AND module = 'WEBSITE_CMS'
              AND (v_q IS NULL OR LOWER(COALESCE(action, '')) LIKE '%' || v_q || '%' OR LOWER(COALESCE(resource, '')) LIKE '%' || v_q || '%' OR LOWER(COALESCE(user_name, '')) LIKE '%' || v_q || '%')
            ORDER BY created_at DESC
            LIMIT LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200)
        ) a
    ), '[]'::jsonb);
END;
$$;

-- -----------------------------------------------------------------------------
-- 10. Sync Public Website Renderer with Footer Menus & CMS Settings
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

    SELECT * INTO v_theme
    FROM public.website_themes
    WHERE institute_id = p_institute_id AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC LIMIT 1;

    SELECT * INTO v_cms_set
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC LIMIT 1;

    v_brand_name := COALESCE(NULLIF(BTRIM(v_theme.brand_name), ''), NULLIF(BTRIM(v_cfg.system_name), ''), v_inst.name);
    v_tagline := COALESCE(NULLIF(BTRIM(v_theme.tagline), ''), NULLIF(BTRIM(v_cfg.system_title), ''), '');
    v_logo := COALESCE(NULLIF(BTRIM(v_theme.logo_url), ''), NULLIF(BTRIM(v_cfg.system_logo), ''), v_inst.logo_url);
    v_favicon := COALESCE(NULLIF(BTRIM(v_theme.favicon_url), ''), NULLIF(BTRIM(v_cfg.favicon), ''), v_logo);
    v_address := COALESCE(NULLIF(BTRIM(v_theme.contact_address), ''), NULLIF(BTRIM(v_cfg.contact_address), ''), v_inst.address);
    v_phone := COALESCE(NULLIF(BTRIM(v_theme.contact_phone), ''), NULLIF(BTRIM(v_cfg.contact_phone), ''), v_inst.phone);
    v_email := COALESCE(NULLIF(BTRIM(v_theme.contact_email), ''), NULLIF(BTRIM(v_cfg.contact_email), ''), v_inst.email);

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
            'config', s.config, 'style_config', s.style_config, 'sort_order', s.sort_order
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
        'theme', CASE WHEN v_theme.id IS NOT NULL THEN to_jsonb(v_theme) ELSE jsonb_build_object(
            'primary_color', COALESCE(NULLIF(BTRIM(v_cfg.appearance_settings ->> 'primary_color'), ''), '#1D63DC'),
            'primary_dark_color', '#0B3A82', 'secondary_color', '#2563EB', 'accent_color', '#F59E0B',
            'surface_color', '#FFFFFF', 'muted_bg_color', '#F4F7FC', 'utility_bar_enabled', TRUE,
            'header_cta_label', 'Apply Now', 'header_cta_route', '/admissions/apply'
        ) END,
        'cms_settings', CASE WHEN v_cms_set.id IS NOT NULL THEN jsonb_build_object(
            'general', v_cms_set.general_settings,
            'display', v_cms_set.content_display_settings,
            'contact_social', v_cms_set.contact_social_settings,
            'seo', v_cms_set.default_seo_settings
        ) ELSE '{}'::jsonb END,
        'campuses', v_campuses,
        'navigation', v_nav_items,
        'menus', v_footer_menus,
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
            'news', v_news, 'announcements', v_announcements, 'events', v_events,
            'grades', v_grades, 'programmes', v_programmes, 'facilities', v_facilities,
            'testimonials', v_testimonials, 'achievements', v_achievements,
            'gallery', v_gallery, 'important_dates', v_important_dates
        )
    );
END;
$$;

-- -----------------------------------------------------------------------------
-- 11. Delete / Duplicate / Rollback / Specialized Content CRUD SPs
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_delete_media_folder(p_institute_id UUID, p_folder_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cnt INTEGER;
BEGIN
    SELECT COUNT(*) INTO v_cnt FROM public.media_assets WHERE institute_id = p_institute_id AND folder_id = p_folder_id AND deleted_at IS NULL;
    IF v_cnt > 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Folder contains ' || v_cnt || ' active file(s). Move them before deleting.', 'status_code', 409);
    END IF;
    DELETE FROM public.media_folders WHERE id = p_folder_id AND institute_id = p_institute_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_duplicate_menu(p_institute_id UUID, p_menu_id UUID, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_src public.website_navigation_menus%ROWTYPE;
    v_new_id UUID;
    v_new_key TEXT;
BEGIN
    SELECT * INTO v_src FROM public.website_navigation_menus WHERE id = p_menu_id AND institute_id = p_institute_id LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Menu not found', 'status_code', 404);
    END IF;
    v_new_key := v_src.menu_key || '_' || SUBSTRING(gen_random_uuid()::text, 1, 5);
    INSERT INTO public.website_navigation_menus (institute_id, campus_id, menu_key, title, is_active)
    VALUES (p_institute_id, v_src.campus_id, v_new_key, v_src.title || ' (Copy)', FALSE)
    RETURNING id INTO v_new_id;

    INSERT INTO public.website_navigation_items (institute_id, menu_id, label, icon_name, link_type, target_url, open_in_new_tab, show_on_desktop, show_on_mobile, is_highlighted, is_visible, sort_order)
    SELECT p_institute_id, v_new_id, label, icon_name, link_type, target_url, open_in_new_tab, show_on_desktop, show_on_mobile, is_highlighted, is_visible, sort_order
    FROM public.website_navigation_items WHERE menu_id = p_menu_id AND parent_id IS NULL ORDER BY sort_order;

    PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, 'Duplicated Menu', v_src.title, 'website_menu', '{}'::jsonb);
    RETURN jsonb_build_object('success', TRUE, 'data', (SELECT to_jsonb(m) FROM public.website_navigation_menus m WHERE id = v_new_id));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_delete_menu(p_institute_id UUID, p_menu_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_key TEXT;
BEGIN
    SELECT menu_key INTO v_key FROM public.website_navigation_menus WHERE id = p_menu_id AND institute_id = p_institute_id LIMIT 1;
    IF v_key = 'header' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Primary Main Navigation cannot be deleted.', 'status_code', 409);
    END IF;
    DELETE FROM public.website_navigation_menus WHERE id = p_menu_id AND institute_id = p_institute_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_delete_redirect(p_institute_id UUID, p_redirect_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    DELETE FROM public.website_redirects WHERE id = p_redirect_id AND institute_id = p_institute_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_delete_keyword(p_institute_id UUID, p_keyword_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    DELETE FROM public.website_cms_keywords WHERE id = p_keyword_id AND institute_id = p_institute_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_config_versions(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', v.id::text,
            'version_number', v.version_number,
            'change_note', v.change_note,
            'created_at', v.created_at
        ) ORDER BY v.version_number DESC)
        FROM public.website_cms_config_versions v
        WHERE v.institute_id = p_institute_id
        LIMIT 30
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_restore_config_version(p_institute_id UUID, p_version_id UUID, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_ver public.website_cms_config_versions%ROWTYPE;
BEGIN
    SELECT * INTO v_ver FROM public.website_cms_config_versions WHERE id = p_version_id AND institute_id = p_institute_id LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Version not found', 'status_code', 404);
    END IF;
    RETURN public.fn_cms_save_settings(p_institute_id, v_ver.snapshot || jsonb_build_object('change_note', 'Restored settings v' || v_ver.version_number), p_actor_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_programmes(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(to_jsonb(p) ORDER BY p.sort_order ASC, p.name ASC)
        FROM public.website_programmes p WHERE p.institute_id = p_institute_id AND p.deleted_at IS NULL
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_programme(p_institute_id UUID, p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'id', '')), '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_name TEXT := LEFT(BTRIM(COALESCE(p_payload ->> 'name', '')), 160);
    v_slug TEXT;
    v_row public.website_programmes%ROWTYPE;
BEGIN
    IF v_name = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Programme name is required', 'status_code', 400);
    END IF;
    v_slug := TRIM(BOTH '-' FROM REGEXP_REPLACE(LOWER(COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), v_name)), '[^a-z0-9]+', '-', 'g'));
    IF v_id IS NOT NULL THEN
        UPDATE public.website_programmes
        SET name = v_name, slug = v_slug, board_curriculum = p_payload ->> 'board_curriculum',
            academic_level = p_payload ->> 'academic_level', duration = p_payload ->> 'duration',
            summary = p_payload ->> 'summary', description_md = p_payload ->> 'description_md',
            image_url = p_payload ->> 'image_url', eligibility = p_payload ->> 'eligibility',
            is_featured = COALESCE((p_payload ->> 'is_featured')::boolean, is_featured),
            is_published = COALESCE((p_payload ->> 'is_published')::boolean, is_published),
            sort_order = COALESCE((p_payload ->> 'sort_order')::integer, sort_order),
            updated_at = NOW()
        WHERE id = v_id AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.website_programmes (institute_id, slug, name, board_curriculum, academic_level, duration, summary, description_md, image_url, eligibility, is_featured, is_published, sort_order)
        VALUES (p_institute_id, v_slug, v_name, p_payload ->> 'board_curriculum', p_payload ->> 'academic_level', p_payload ->> 'duration', p_payload ->> 'summary', p_payload ->> 'description_md', p_payload ->> 'image_url', p_payload ->> 'eligibility', COALESCE((p_payload ->> 'is_featured')::boolean, FALSE), COALESCE((p_payload ->> 'is_published')::boolean, TRUE), COALESCE((p_payload ->> 'sort_order')::integer, 0))
        RETURNING * INTO v_row;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_galleries(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(to_jsonb(a) || jsonb_build_object(
            'media_count', (SELECT COUNT(*) FROM public.website_gallery_media gm WHERE gm.album_id = a.id)
        ) ORDER BY a.sort_order ASC, a.created_at DESC)
        FROM public.website_gallery_albums a WHERE a.institute_id = p_institute_id AND a.deleted_at IS NULL
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_gallery(p_institute_id UUID, p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'id', '')), '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_title TEXT := LEFT(BTRIM(COALESCE(p_payload ->> 'title', '')), 160);
    v_slug TEXT;
    v_row public.website_gallery_albums%ROWTYPE;
BEGIN
    IF v_title = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Album title is required', 'status_code', 400);
    END IF;
    v_slug := TRIM(BOTH '-' FROM REGEXP_REPLACE(LOWER(COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), v_title)), '[^a-z0-9]+', '-', 'g'));
    IF v_id IS NOT NULL THEN
        UPDATE public.website_gallery_albums
        SET title = v_title, slug = v_slug, category = p_payload ->> 'category',
            academic_session = p_payload ->> 'academic_session', description = p_payload ->> 'description',
            cover_image_url = p_payload ->> 'cover_image_url',
            is_featured = COALESCE((p_payload ->> 'is_featured')::boolean, is_featured),
            is_published = COALESCE((p_payload ->> 'is_published')::boolean, is_published),
            updated_at = NOW()
        WHERE id = v_id AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.website_gallery_albums (institute_id, slug, title, category, academic_session, description, cover_image_url, is_featured, is_published)
        VALUES (p_institute_id, v_slug, v_title, p_payload ->> 'category', p_payload ->> 'academic_session', p_payload ->> 'description', p_payload ->> 'cover_image_url', COALESCE((p_payload ->> 'is_featured')::boolean, FALSE), COALESCE((p_payload ->> 'is_published')::boolean, TRUE))
        RETURNING * INTO v_row;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

COMMIT;
