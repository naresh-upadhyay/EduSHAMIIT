-- =============================================================================
-- Migration 082: Dynamic Institute Keyword Localization Across All Public APIs
-- Fixes un-interpolated {institute_name}, legacy Greenwood metadata quotes,
-- location text, and applies rich tenant localization to every fn_public_* SP.
-- =============================================================================

BEGIN;

-- 1. Neutralize remaining hardcoded seed quotes/cities so multi-tenant DB content is clean
UPDATE public.website_content_items
SET summary = REPLACE(REPLACE(COALESCE(summary, ''), 'Greenwood Public School', '{institute_name}'), 'Greenwood', '{institute_name}'),
    body_md = REPLACE(
        REPLACE(
            REPLACE(COALESCE(body_md, ''), 'Greenwood Public School', '{institute_name}'),
            'Greenwood', '{institute_name}'
        ),
        'across major sectors of Noida and NCR',
        'across major city and surrounding routes'
    ),
    metadata = jsonb_set(
        COALESCE(metadata, '{}'::jsonb),
        '{quote}',
        to_jsonb(
            REPLACE(
                REPLACE(COALESCE(metadata->>'quote', ''), 'Greenwood Public School', '{institute_name}'),
                'Greenwood', '{institute_name}'
            )
        ),
        TRUE
    )
WHERE content_type = 'principal_message'
   OR COALESCE(metadata->>'quote', '') ILIKE '%Greenwood%'
   OR COALESCE(body_md, '') ILIKE '%Noida and NCR%'
   OR COALESCE(body_md, '') ILIKE '%Greenwood%'
   OR COALESCE(summary, '') ILIKE '%Greenwood%';

-- 2. Resolve complete dynamic tenant context JSON for localization
CREATE OR REPLACE FUNCTION public.fn_public_institute_context(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL::uuid
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_inst RECORD;
    v_sc RECORD;
    v_theme RECORD;
    v_explicit BOOLEAN := FALSE;
    v_brand TEXT;
    v_short TEXT;
    v_email TEXT;
    v_adm_email TEXT;
    v_phone TEXT;
    v_adm_phone TEXT;
    v_addr TEXT;
BEGIN
    SELECT id, name, institute_code, address, phone, institute_email, custom_domain
    INTO v_inst
    FROM public.institutes
    WHERE id = p_institute_id AND deleted_at IS NULL
    LIMIT 1;

    SELECT contact_email, contact_phone, contact_address
    INTO v_sc
    FROM public.system_configurations
    WHERE institute_id = p_institute_id
    LIMIT 1;

    SELECT *
    INTO v_theme
    FROM public.website_themes
    WHERE institute_id = p_institute_id
      AND (p_campus_id IS NULL OR campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC
    LIMIT 1;

    v_explicit := COALESCE((v_theme.website_options ->> 'explicit_brand_override')::BOOLEAN, FALSE);
    v_brand := CASE
        WHEN v_explicit AND NULLIF(BTRIM(v_theme.brand_name), '') IS NOT NULL THEN BTRIM(v_theme.brand_name)
        WHEN NULLIF(BTRIM(v_theme.brand_name), '') IS NOT NULL AND BTRIM(v_theme.brand_name) <> 'Greenwood Public School' THEN BTRIM(v_theme.brand_name)
        ELSE COALESCE(NULLIF(BTRIM(v_inst.name), ''), NULLIF(BTRIM(v_theme.brand_name), ''), 'Institute Portal')
    END;

    v_short := COALESCE(NULLIF(BTRIM(v_inst.institute_code), ''), v_brand);
    v_email := COALESCE(
        NULLIF(BTRIM(v_theme.contact_email), ''),
        NULLIF(BTRIM(v_inst.institute_email), ''),
        NULLIF(BTRIM(v_sc.contact_email), ''),
        'info@institute.edu'
    );
    v_adm_email := COALESCE(NULLIF(BTRIM(v_theme.admissions_email), ''), v_email);
    v_phone := COALESCE(
        NULLIF(BTRIM(v_theme.contact_phone), ''),
        NULLIF(BTRIM(v_inst.phone), ''),
        NULLIF(BTRIM(v_sc.contact_phone), ''),
        ''
    );
    v_adm_phone := COALESCE(NULLIF(BTRIM(v_theme.admissions_phone), ''), v_phone);
    v_addr := COALESCE(
        NULLIF(BTRIM(v_theme.contact_address), ''),
        NULLIF(BTRIM(v_inst.address), ''),
        NULLIF(BTRIM(v_sc.contact_address), ''),
        ''
    );

    RETURN jsonb_build_object(
        'institute_name', v_brand,
        'short_name', v_short,
        'tagline', COALESCE(NULLIF(BTRIM(v_theme.tagline), ''), 'Learn · Grow · Lead'),
        'address', v_addr,
        'phone', v_phone,
        'email', v_email,
        'admissions_phone', v_adm_phone,
        'admissions_email', v_adm_email,
        'website', COALESCE(NULLIF(BTRIM(v_theme.website_options ->> 'website_url'), ''), NULLIF(BTRIM(v_inst.custom_domain), ''), ''),
        'academic_session', '2026 - 2027',
        'year', EXTRACT(YEAR FROM NOW())::INT::TEXT
    );
END;
$fn$;

-- 3. Upgrade fn_public_localize_text so single-arg brand localization handles all variants cleanly
CREATE OR REPLACE FUNCTION public.fn_public_localize_text(
    p_txt TEXT,
    p_brand_name TEXT
)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $fn$
DECLARE
    v_name TEXT;
    v_res TEXT;
BEGIN
    IF p_txt IS NULL THEN RETURN NULL; END IF;
    v_name := COALESCE(NULLIF(BTRIM(p_brand_name), ''), 'our institution');
    v_res := p_txt;
    v_res := REPLACE(v_res, '{{institute_name}}', v_name);
    v_res := REPLACE(v_res, '{institute_name}', v_name);
    v_res := REPLACE(v_res, '{brand_name}', v_name);
    v_res := REPLACE(v_res, '{school_name}', v_name);
    v_res := REPLACE(v_res, '{{short_name}}', v_name);
    v_res := REPLACE(v_res, '{short_name}', v_name);
    v_res := REPLACE(v_res, '{institute_short_name}', v_name);
    v_res := REPLACE(v_res, '{year}', EXTRACT(YEAR FROM NOW())::INT::TEXT);
    IF LOWER(v_name) <> 'greenwood public school' THEN
        v_res := REPLACE(v_res, 'Greenwood Public School', v_name);
        v_res := REGEXP_REPLACE(v_res, '\mGreenwood\M', v_name, 'g');
    END IF;
    RETURN v_res;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_localize_jsonb(
    p_val JSONB,
    p_brand_name TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
IMMUTABLE
AS $fn$
DECLARE
    v_kind TEXT;
BEGIN
    IF p_val IS NULL THEN
        RETURN NULL;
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
$fn$;

-- 4. Full multi-keyword text & JSONB localizer using tenant context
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
    v_res TEXT;
BEGIN
    IF p_txt IS NULL THEN RETURN NULL; END IF;
    v_res := public.fn_public_localize_text(p_txt, v_brand);
    v_res := REPLACE(v_res, '{{short_name}}', v_short);
    v_res := REPLACE(v_res, '{short_name}', v_short);
    v_res := REPLACE(v_res, '{institute_short_name}', v_short);
    v_res := REPLACE(v_res, '{{tagline}}', COALESCE(p_ctx ->> 'tagline', ''));
    v_res := REPLACE(v_res, '{tagline}', COALESCE(p_ctx ->> 'tagline', ''));
    v_res := REPLACE(v_res, '{address}', COALESCE(p_ctx ->> 'address', ''));
    v_res := REPLACE(v_res, '{contact_address}', COALESCE(p_ctx ->> 'address', ''));
    v_res := REPLACE(v_res, '{phone}', COALESCE(p_ctx ->> 'phone', ''));
    v_res := REPLACE(v_res, '{contact_phone}', COALESCE(p_ctx ->> 'phone', ''));
    v_res := REPLACE(v_res, '{email}', COALESCE(p_ctx ->> 'email', ''));
    v_res := REPLACE(v_res, '{contact_email}', COALESCE(p_ctx ->> 'email', ''));
    v_res := REPLACE(v_res, '{admissions_phone}', COALESCE(p_ctx ->> 'admissions_phone', ''));
    v_res := REPLACE(v_res, '{admissions_email}', COALESCE(p_ctx ->> 'admissions_email', ''));
    v_res := REPLACE(v_res, '{website}', COALESCE(p_ctx ->> 'website', ''));
    v_res := REPLACE(v_res, '{academic_session}', COALESCE(p_ctx ->> 'academic_session', '2026 - 2027'));
    v_res := REPLACE(v_res, '{session}', COALESCE(p_ctx ->> 'academic_session', '2026 - 2027'));
    RETURN v_res;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_localize_jsonb_ctx(
    p_val JSONB,
    p_ctx JSONB
)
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
        RETURN to_jsonb(public.fn_public_localize_text_ctx(p_val #>> '{}', p_ctx));
    ELSIF v_kind = 'object' THEN
        RETURN COALESCE((
            SELECT jsonb_object_agg(k, public.fn_public_localize_jsonb_ctx(v, p_ctx))
            FROM jsonb_each(p_val) AS t(k, v)
        ), '{}'::jsonb);
    ELSIF v_kind = 'array' THEN
        RETURN COALESCE((
            SELECT jsonb_agg(public.fn_public_localize_jsonb_ctx(elem, p_ctx))
            FROM jsonb_array_elements(p_val) AS t(elem)
        ), '[]'::jsonb);
    ELSE
        RETURN p_val;
    END IF;
END;
$fn$;

-- 5. Update every fn_public_* query procedure to localize ALL returned strings/JSONB
CREATE OR REPLACE FUNCTION public.fn_public_get_content_list(
    p_institute_id uuid,
    p_content_type text,
    p_campus_id uuid DEFAULT NULL::uuid,
    p_category text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_limit integer DEFAULT 50
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_type TEXT := LOWER(BTRIM(COALESCE(p_content_type, '')));
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_like TEXT := CASE WHEN NULLIF(BTRIM(COALESCE(p_search, '')), '') IS NOT NULL
                        THEN '%' || BTRIM(p_search) || '%' ELSE NULL END;
    v_lim INTEGER := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
    v_items JSONB := '[]'::jsonb;
    v_ctx JSONB := public.fn_public_institute_context(p_institute_id, p_campus_id);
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

    v_items := public.fn_public_localize_jsonb_ctx(v_items, v_ctx);
    RETURN jsonb_build_object('items', v_items, 'count', jsonb_array_length(v_items));
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_get_news_detail(p_institute_id uuid, p_slug text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_row RECORD;
    v_ctx JSONB := public.fn_public_institute_context(p_institute_id, NULL);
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
    RETURN public.fn_public_localize_jsonb_ctx(to_jsonb(v_row), v_ctx);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_get_campus_life(
    p_institute_id uuid,
    p_campus_id uuid DEFAULT NULL::uuid,
    p_section_type text DEFAULT NULL::text,
    p_category text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_sec TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_section_type, ''))), '');
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_list JSONB := '[]'::jsonb;
    v_ctx JSONB := public.fn_public_institute_context(p_institute_id, p_campus_id);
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

    v_list := public.fn_public_localize_jsonb_ctx(v_list, v_ctx);
    RETURN jsonb_build_object('items', v_list, 'count', jsonb_array_length(v_list));
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_get_academics(
    p_institute_id uuid,
    p_campus_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_progs JSONB := '[]'::jsonb;
    v_grades JSONB := '[]'::jsonb;
    v_classes JSONB := '[]'::jsonb;
    v_teaching JSONB := '[]'::jsonb;
    v_support JSONB := '[]'::jsonb;
    v_ctx JSONB := public.fn_public_institute_context(p_institute_id, p_campus_id);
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

    RETURN public.fn_public_localize_jsonb_ctx(jsonb_build_object(
        'programmes', v_progs,
        'grades', v_grades,
        'classes', v_classes,
        'teaching_items', v_teaching,
        'support_services', v_support
    ), v_ctx);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_get_admissions(
    p_institute_id uuid,
    p_campus_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_progs JSONB := '[]'::jsonb;
    v_fees JSONB := '[]'::jsonb;
    v_docs JSONB := '[]'::jsonb;
    v_dates JSONB := '[]'::jsonb;
    v_downloads JSONB := '[]'::jsonb;
    v_faqs JSONB := '[]'::jsonb;
    v_classes JSONB := '[]'::jsonb;
    v_campuses JSONB := '[]'::jsonb;
    v_ctx JSONB := public.fn_public_institute_context(p_institute_id, p_campus_id);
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

    RETURN public.fn_public_localize_jsonb_ctx(jsonb_build_object(
        'programmes', v_progs,
        'classes', v_classes,
        'campuses', v_campuses,
        'fee_structure', v_fees,
        'document_requirements', v_docs,
        'important_dates', v_dates,
        'downloads', v_downloads,
        'faqs', v_faqs
    ), v_ctx);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_get_events(
    p_institute_id uuid,
    p_category text DEFAULT NULL::text,
    p_limit integer DEFAULT 50
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_lim INTEGER := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
    v_events JSONB := '[]'::jsonb;
    v_ctx JSONB := public.fn_public_institute_context(p_institute_id, NULL);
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

    v_events := public.fn_public_localize_jsonb_ctx(v_events, v_ctx);
    RETURN jsonb_build_object('events', v_events, 'count', jsonb_array_length(v_events));
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_get_facilities(
    p_institute_id uuid,
    p_campus_id uuid DEFAULT NULL::uuid,
    p_category text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_list JSONB := '[]'::jsonb;
    v_ctx JSONB := public.fn_public_institute_context(p_institute_id, p_campus_id);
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

    v_list := public.fn_public_localize_jsonb_ctx(v_list, v_ctx);
    RETURN jsonb_build_object('facilities', v_list, 'count', jsonb_array_length(v_list));
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_get_galleries(
    p_institute_id uuid,
    p_campus_id uuid DEFAULT NULL::uuid,
    p_category text DEFAULT NULL::text,
    p_academic_session text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_sess TEXT := NULLIF(BTRIM(COALESCE(p_academic_session, '')), '');
    v_albums JSONB := '[]'::jsonb;
    v_ctx JSONB := public.fn_public_institute_context(p_institute_id, p_campus_id);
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

    RETURN jsonb_build_object('albums', public.fn_public_localize_jsonb_ctx(v_albums, v_ctx));
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_get_gallery_detail(p_institute_id uuid, p_slug text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_album RECORD;
    v_media JSONB := '[]'::jsonb;
    v_ctx JSONB := public.fn_public_institute_context(p_institute_id, NULL);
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

    RETURN public.fn_public_localize_jsonb_ctx(to_jsonb(v_album) || jsonb_build_object('media', v_media), v_ctx);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_get_navigation(
    p_institute_id uuid,
    p_campus_id uuid DEFAULT NULL::uuid,
    p_menu_key text DEFAULT 'header'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_items JSONB := '[]'::jsonb;
    v_ctx JSONB := public.fn_public_institute_context(p_institute_id, p_campus_id);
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

    RETURN jsonb_build_object(
        'menu_key', COALESCE(p_menu_key, 'header'),
        'items', public.fn_public_localize_jsonb_ctx(v_items, v_ctx)
    );
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_get_form(p_institute_id uuid, p_slug text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_form RECORD;
    v_fields JSONB := '[]'::jsonb;
    v_int JSONB;
    v_ctx JSONB := public.fn_public_institute_context(p_institute_id, NULL);
BEGIN
    PERFORM public.fn_cms_ensure_default_forms(p_institute_id);

    SELECT id::text AS id, slug, title, description, form_type, submit_label, success_message,
           is_multi_step, captcha_enabled, consent_required, redirect_url
    INTO v_form
    FROM public.website_form_definitions
    WHERE institute_id = p_institute_id AND LOWER(slug) = LOWER(BTRIM(p_slug)) AND is_active = TRUE
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id::text,
        'field_key', field_key,
        'label', label,
        'field_type', field_type,
        'placeholder', placeholder,
        'help_text', help_text,
        'default_value', default_value,
        'options', options,
        'is_required', is_required,
        'width_cols', width_cols,
        'min_length', min_length,
        'max_length', max_length,
        'min_value', min_value,
        'max_value', max_value,
        'error_message', error_message,
        'conditional_logic', conditional_logic,
        'step_number', step_number,
        'icon_name', icon_name,
        'sort_order', sort_order
    ) ORDER BY step_number ASC, sort_order ASC), '[]'::jsonb)
    INTO v_fields
    FROM public.website_form_fields
    WHERE form_id = v_form.id::uuid;

    v_int := public.fn_public_get_integrations(p_institute_id);

    RETURN public.fn_public_localize_jsonb_ctx(
        to_jsonb(v_form) || jsonb_build_object(
            'fields', v_fields,
            'recaptcha_site_key', CASE WHEN COALESCE(v_form.captcha_enabled, FALSE) AND COALESCE((v_int ->> 'recaptcha_enabled')::BOOLEAN, FALSE) THEN v_int ->> 'recaptcha_site_key' ELSE '' END
        ),
        v_ctx
    );
END;
$fn$;

CREATE OR REPLACE FUNCTION public.fn_public_render_institute_page(
    p_institute_id uuid,
    p_slug text,
    p_campus_id uuid DEFAULT NULL::uuid,
    p_include_draft boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_page RECORD;
    v_sections JSONB := '[]'::jsonb;
    v_ctx JSONB := public.fn_public_institute_context(p_institute_id, p_campus_id);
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
        'page', public.fn_public_localize_jsonb_ctx(to_jsonb(v_page), v_ctx),
        'sections', public.fn_public_localize_jsonb_ctx(v_sections, v_ctx)
    );
END;
$fn$;

COMMIT;
