-- =============================================================================
-- Migration 075: Enterprise Page SEO Studio Scoring, Full SEO Columns Persistence
--                and Smart Tenant Auto-Optimization Stored Procedure
-- =============================================================================

BEGIN;

-- 1. Upgrade fn_cms_save_page_full to persist full SEO fields (seo_keywords,
--    og_title, og_description, og_image_url, canonical_url, robots_directive,
--    indexing_enabled, json_ld, target_keywords) atomically.
CREATE OR REPLACE FUNCTION public.fn_cms_save_page_full(
    p_institute_id UUID,
    p_page_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_old RECORD;
    v_ver_num INTEGER;
    v_slug TEXT;
BEGIN
    SELECT * INTO v_old FROM public.website_pages
    WHERE id = p_page_id AND institute_id = p_institute_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Page not found', 'status_code', 404);
    END IF;

    v_slug := COALESCE(NULLIF(LOWER(BTRIM(p_payload->>'slug')), ''), v_old.slug);
    v_slug := REGEXP_REPLACE(v_slug, '^/+|/+$', '', 'g');
    IF v_slug = '' THEN v_slug := v_old.slug; END IF;

    UPDATE public.website_pages
    SET title = COALESCE(NULLIF(BTRIM(p_payload->>'title'), ''), title),
        slug = v_slug,
        subtitle = COALESCE(p_payload->>'subtitle', subtitle),
        eyebrow = COALESCE(p_payload->>'eyebrow', eyebrow),
        hero_image_url = COALESCE(NULLIF(BTRIM(p_payload->>'hero_image_url'), ''), hero_image_url),
        page_group = COALESCE(NULLIF(BTRIM(p_payload->>'page_group'), ''), page_group),
        page_type = COALESCE(NULLIF(BTRIM(p_payload->>'page_type'), ''), page_type),
        campus_id = CASE WHEN p_payload ? 'campus_id' THEN NULLIF(BTRIM(p_payload->>'campus_id'), '')::UUID ELSE campus_id END,
        academic_session = COALESCE(p_payload->>'academic_session', academic_session),
        seo_title = COALESCE(p_payload->>'seo_title', seo_title),
        seo_description = COALESCE(p_payload->>'seo_description', seo_description),
        seo_keywords = COALESCE(p_payload->>'seo_keywords', seo_keywords),
        canonical_url = COALESCE(p_payload->>'canonical_url', canonical_url),
        og_title = COALESCE(p_payload->>'og_title', og_title),
        og_description = COALESCE(p_payload->>'og_description', og_description),
        og_image_url = COALESCE(p_payload->>'og_image_url', og_image_url),
        indexing_enabled = COALESCE((p_payload->>'indexing_enabled')::BOOLEAN, indexing_enabled),
        robots_directive = COALESCE(NULLIF(BTRIM(p_payload->>'robots_directive'), ''), robots_directive),
        json_ld = CASE WHEN jsonb_typeof(p_payload->'json_ld') = 'object' THEN p_payload->'json_ld' ELSE json_ld END,
        target_keywords = CASE
            WHEN jsonb_typeof(p_payload->'target_keywords') = 'array'
            THEN ARRAY(SELECT jsonb_array_elements_text(p_payload->'target_keywords'))
            ELSE target_keywords
        END,
        is_visible = COALESCE((p_payload->>'is_visible')::BOOLEAN, is_visible),
        schedule_publish_at = CASE WHEN p_payload ? 'schedule_publish_at' THEN NULLIF(p_payload->>'schedule_publish_at', '')::TIMESTAMPTZ ELSE schedule_publish_at END,
        workflow_status = COALESCE(NULLIF(BTRIM(p_payload->>'workflow_status'), ''), workflow_status),
        metadata = CASE WHEN jsonb_typeof(p_payload->'metadata') = 'object' THEN p_payload->'metadata' ELSE metadata END,
        right_rail_config = CASE WHEN jsonb_typeof(p_payload->'right_rail_config') = 'object' THEN p_payload->'right_rail_config' ELSE right_rail_config END,
        updated_by = COALESCE(p_actor_id, updated_by),
        updated_at = NOW()
    WHERE id = p_page_id AND institute_id = p_institute_id;

    SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_ver_num FROM public.website_page_versions WHERE page_id = p_page_id;
    INSERT INTO public.website_page_versions (page_id, institute_id, version_number, snapshot, change_note, created_by)
    VALUES (
        p_page_id, p_institute_id, v_ver_num,
        (SELECT jsonb_build_object('page', to_jsonb(p), 'sections', COALESCE((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.sort_order) FROM public.website_page_sections s WHERE s.page_id = p.id), '[]'::jsonb))
         FROM public.website_pages p WHERE p.id = p_page_id),
        COALESCE(NULLIF(p_payload->>'change_note', ''), 'Updated page & SEO settings'),
        p_actor_id
    );

    RETURN jsonb_build_object('success', TRUE, 'data', (SELECT to_jsonb(p) FROM public.website_pages p WHERE p.id = p_page_id));
END;
$function$;

-- 2. Upgrade fn_cms_list_pages_filtered to include full SEO fields, issue count,
--    and real 100-point SEO readiness score per page.
CREATE OR REPLACE FUNCTION public.fn_cms_list_pages_filtered(
    p_institute_id UUID,
    p_search TEXT DEFAULT NULL::TEXT,
    p_category TEXT DEFAULT NULL::TEXT,
    p_status TEXT DEFAULT NULL::TEXT,
    p_campus_id UUID DEFAULT NULL::UUID,
    p_page_type TEXT DEFAULT NULL::TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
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
            'seo_keywords', p.seo_keywords,
            'og_title', p.og_title,
            'og_description', p.og_description,
            'og_image_url', p.og_image_url,
            'canonical_url', p.canonical_url,
            'robots_directive', p.robots_directive,
            'indexing_enabled', COALESCE(p.indexing_enabled, TRUE),
            'json_ld', COALESCE(p.json_ld, '{}'::jsonb),
            'metadata', COALESCE(p.metadata, '{}'::jsonb),
            'target_keywords', to_jsonb(COALESCE(p.target_keywords, '{}'::text[])),
            'section_count', (SELECT COUNT(*) FROM public.website_page_sections s WHERE s.page_id = p.id),
            'version_count', (SELECT COUNT(*) FROM public.website_page_versions v WHERE v.page_id = p.id),
            'seo_score', LEAST(100, (
                (CASE WHEN COALESCE(LENGTH(BTRIM(p.seo_title)), 0) BETWEEN 20 AND 65 THEN 25 WHEN COALESCE(LENGTH(BTRIM(p.seo_title)), 0) >= 10 THEN 15 ELSE 0 END) +
                (CASE WHEN COALESCE(LENGTH(BTRIM(p.seo_description)), 0) BETWEEN 70 AND 165 THEN 25 WHEN COALESCE(LENGTH(BTRIM(p.seo_description)), 0) >= 25 THEN 15 ELSE 0 END) +
                (CASE WHEN COALESCE(LENGTH(BTRIM(p.seo_keywords)), 0) >= 3 OR COALESCE(ARRAY_LENGTH(p.target_keywords, 1), 0) > 0 THEN 15 ELSE 0 END) +
                (CASE WHEN COALESCE(LENGTH(BTRIM(p.og_image_url)), 0) > 0 OR COALESCE(LENGTH(BTRIM(p.hero_image_url)), 0) > 0 THEN 15 ELSE 0 END) +
                (CASE WHEN COALESCE(p.indexing_enabled, TRUE) THEN 10 ELSE 0 END) +
                (CASE WHEN p.json_ld IS NOT NULL AND p.json_ld <> '{}'::jsonb THEN 10 WHEN COALESCE(LENGTH(BTRIM(p.canonical_url)), 0) > 0 THEN 5 ELSE 0 END)
            )),
            'seo_issues_count', (
                (CASE WHEN COALESCE(LENGTH(BTRIM(p.seo_title)), 0) < 10 THEN 1 ELSE 0 END) +
                (CASE WHEN COALESCE(LENGTH(BTRIM(p.seo_description)), 0) < 25 THEN 1 ELSE 0 END) +
                (CASE WHEN COALESCE(LENGTH(BTRIM(p.og_image_url)), 0) = 0 AND COALESCE(LENGTH(BTRIM(p.hero_image_url)), 0) = 0 THEN 1 ELSE 0 END) +
                (CASE WHEN COALESCE(LENGTH(BTRIM(p.seo_keywords)), 0) < 3 AND COALESCE(ARRAY_LENGTH(p.target_keywords, 1), 0) = 0 THEN 1 ELSE 0 END) +
                (CASE WHEN p.json_ld IS NULL OR p.json_ld = '{}'::jsonb THEN 1 ELSE 0 END)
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
              OR LOWER(COALESCE(p.seo_keywords, '')) LIKE '%' || v_search || '%'
          )
    ), '[]'::jsonb);
END;
$function$;

-- 3. Stored Procedure to auto-optimize missing SEO metadata across an institute's pages
--    without overwriting pages that already have custom SEO metadata.
CREATE OR REPLACE FUNCTION public.fn_cms_auto_optimize_missing_seo(
    p_institute_id UUID,
    p_actor_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_inst_name TEXT;
    v_updated INTEGER := 0;
    v_audit JSONB;
BEGIN
    SELECT COALESCE(NULLIF(BTRIM(i.name), ''), NULLIF(BTRIM(wt.brand_name), ''), 'Our Institute')
    INTO v_inst_name
    FROM public.institutes i
    LEFT JOIN public.website_themes wt ON wt.institute_id = i.id AND wt.campus_id IS NULL
    WHERE i.id = p_institute_id
    LIMIT 1;

    UPDATE public.website_pages p
    SET seo_title = CASE
            WHEN COALESCE(LENGTH(BTRIM(p.seo_title)), 0) >= 15 THEN p.seo_title
            ELSE LEFT(CASE WHEN p.slug = 'home' THEN v_inst_name || ' — Official Website' ELSE p.title || ' | ' || v_inst_name END, 62)
        END,
        seo_description = CASE
            WHEN COALESCE(LENGTH(BTRIM(p.seo_description)), 0) >= 60 THEN p.seo_description
            ELSE LEFT(COALESCE(NULLIF(BTRIM(public.fn_public_localize_text(p.subtitle, v_inst_name)), ''), 'Explore ' || p.title || ' at ' || v_inst_name || '. Discover programmes, campus life, facilities, and admissions information.'), 158)
        END,
        seo_keywords = CASE
            WHEN COALESCE(LENGTH(BTRIM(p.seo_keywords)), 0) >= 3 THEN p.seo_keywords
            ELSE LOWER(p.title || ', ' || COALESCE(p.page_group, 'school') || ', ' || v_inst_name)
        END,
        og_title = CASE
            WHEN COALESCE(LENGTH(BTRIM(p.og_title)), 0) >= 10 THEN p.og_title
            ELSE LEFT(CASE WHEN p.slug = 'home' THEN v_inst_name ELSE p.title || ' | ' || v_inst_name END, 70)
        END,
        og_description = CASE
            WHEN COALESCE(LENGTH(BTRIM(p.og_description)), 0) >= 40 THEN p.og_description
            ELSE LEFT(COALESCE(NULLIF(BTRIM(public.fn_public_localize_text(p.subtitle, v_inst_name)), ''), 'Discover ' || p.title || ' at ' || v_inst_name || '.'), 158)
        END,
        og_image_url = COALESCE(NULLIF(BTRIM(p.og_image_url), ''), NULLIF(BTRIM(p.hero_image_url), ''), '/api/v1/public/media-asset/subpage_hero_campus.png'),
        json_ld = CASE
            WHEN p.json_ld IS NOT NULL AND p.json_ld <> '{}'::jsonb THEN p.json_ld
            ELSE jsonb_build_object(
                '@context', 'https://schema.org',
                '@type', CASE WHEN p.is_homepage THEN 'EducationalOrganization' ELSE 'WebPage' END,
                'name', CASE WHEN p.slug = 'home' THEN v_inst_name ELSE p.title END,
                'description', LEFT(COALESCE(NULLIF(BTRIM(public.fn_public_localize_text(p.subtitle, v_inst_name)), ''), p.title || ' — ' || v_inst_name), 158)
            )
        END,
        updated_by = COALESCE(p_actor_id, p.updated_by),
        updated_at = NOW()
    WHERE p.institute_id = p_institute_id
      AND p.deleted_at IS NULL
      AND (
          COALESCE(LENGTH(BTRIM(p.seo_title)), 0) < 15
          OR COALESCE(LENGTH(BTRIM(p.seo_description)), 0) < 60
          OR COALESCE(LENGTH(BTRIM(p.og_image_url)), 0) = 0
          OR p.json_ld IS NULL OR p.json_ld = '{}'::jsonb
      );

    GET DIAGNOSTICS v_updated = ROW_COUNT;
    v_audit := (public.fn_cms_run_seo_audit(p_institute_id, p_actor_id) -> 'data');
    PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, 'Auto-Optimized Page SEO', v_updated || ' page(s) enriched', 'seo', '{}'::jsonb);
    RETURN jsonb_build_object('success', TRUE, 'updated_pages', v_updated, 'audit', v_audit);
END;
$function$;

COMMIT;
