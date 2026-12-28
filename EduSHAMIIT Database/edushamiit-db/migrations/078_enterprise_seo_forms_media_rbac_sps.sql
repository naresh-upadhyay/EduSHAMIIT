-- =============================================================================
-- Migration 078: Enterprise CMS RBAC Enforcement, Workflow Gates, Full Custom
--                Forms Validation, Media Dedup/Replace, Analytics Enrichment,
--                Private Admission Documents & 100% Dynamic SEO / SSR / IndexNow SPs
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1. GRANULAR CMS RBAC MATRIX & PERMISSION CHECKS
-- =============================================================================
CREATE OR REPLACE FUNCTION public.fn_cms_ensure_default_permissions(p_institute_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    INSERT INTO public.website_cms_role_permissions (
        institute_id, role_code, role_label,
        can_view_pages, can_create_pages, can_edit_pages, can_publish_pages,
        can_create_content, can_approve_content, can_manage_media,
        can_manage_forms, can_manage_seo, can_manage_settings
    ) VALUES
        (p_institute_id, 'super_admin', 'Super Admin', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'platform_admin', 'Platform Admin', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'platform_owner', 'Platform Owner', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'admin', 'Institute Admin', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'director', 'Director', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'principal', 'Principal', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'student_admin', 'Student Admin', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, FALSE),
        (p_institute_id, 'approver', 'Content Approver', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, FALSE),
        (p_institute_id, 'editor', 'Website Editor', TRUE, TRUE, TRUE, FALSE, TRUE, FALSE, TRUE, TRUE, TRUE, FALSE),
        (p_institute_id, 'content_manager', 'Content Manager', TRUE, TRUE, TRUE, FALSE, TRUE, FALSE, TRUE, FALSE, TRUE, FALSE),
        (p_institute_id, 'admissions_officer', 'Admissions Officer', TRUE, FALSE, FALSE, FALSE, TRUE, FALSE, FALSE, TRUE, FALSE, FALSE),
        (p_institute_id, 'staff', 'Staff', TRUE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE),
        (p_institute_id, 'viewer', 'Read-Only Viewer', TRUE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE)
    ON CONFLICT (institute_id, lower(role_code)) DO NOTHING;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_role_permissions(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    PERFORM public.fn_cms_ensure_default_permissions(p_institute_id);
    RETURN COALESCE((
        SELECT jsonb_agg(to_jsonb(rp) ORDER BY rp.role_code ASC)
        FROM public.website_cms_role_permissions rp
        WHERE rp.institute_id = p_institute_id
    ), '[]'::jsonb);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_cms_check_permission(
    p_institute_id UUID,
    p_role TEXT,
    p_permission TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_role TEXT := LOWER(BTRIM(COALESCE(p_role, '')));
    v_perm TEXT := LOWER(BTRIM(COALESCE(p_permission, 'can_view_pages')));
    v_rp public.website_cms_role_permissions%ROWTYPE;
BEGIN
    IF v_role IN ('super_admin', 'platform_admin', 'platform_owner') THEN
        RETURN TRUE;
    END IF;
    IF v_role = '' THEN
        RETURN FALSE;
    END IF;

    PERFORM public.fn_cms_ensure_default_permissions(p_institute_id);

    SELECT * INTO v_rp
    FROM public.website_cms_role_permissions
    WHERE institute_id = p_institute_id AND LOWER(role_code) = v_role
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    RETURN CASE v_perm
        WHEN 'can_view_pages' THEN v_rp.can_view_pages
        WHEN 'view_pages' THEN v_rp.can_view_pages
        WHEN 'can_create_pages' THEN v_rp.can_create_pages
        WHEN 'create_pages' THEN v_rp.can_create_pages
        WHEN 'can_edit_pages' THEN v_rp.can_edit_pages
        WHEN 'edit_pages' THEN v_rp.can_edit_pages
        WHEN 'can_publish_pages' THEN v_rp.can_publish_pages
        WHEN 'publish_pages' THEN v_rp.can_publish_pages
        WHEN 'can_create_content' THEN v_rp.can_create_content
        WHEN 'create_content' THEN v_rp.can_create_content
        WHEN 'can_approve_content' THEN v_rp.can_approve_content
        WHEN 'approve_content' THEN v_rp.can_approve_content
        WHEN 'can_manage_media' THEN v_rp.can_manage_media
        WHEN 'manage_media' THEN v_rp.can_manage_media
        WHEN 'can_manage_forms' THEN v_rp.can_manage_forms
        WHEN 'manage_forms' THEN v_rp.can_manage_forms
        WHEN 'can_manage_seo' THEN v_rp.can_manage_seo
        WHEN 'manage_seo' THEN v_rp.can_manage_seo
        WHEN 'can_manage_settings' THEN v_rp.can_manage_settings
        WHEN 'manage_settings' THEN v_rp.can_manage_settings
        ELSE FALSE
    END;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_settings(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_row public.website_cms_settings%ROWTYPE;
    v_theme RECORD;
    v_inst RECORD;
BEGIN
    PERFORM public.fn_cms_seed_lookups(p_institute_id);
    PERFORM public.fn_cms_ensure_default_permissions(p_institute_id);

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
$function$;

-- =============================================================================
-- 2. APPROVAL WORKFLOW ENFORCEMENT (Pages & Content)
-- =============================================================================
DROP FUNCTION IF EXISTS public.fn_cms_transition_page_workflow(uuid, uuid, text, uuid);
CREATE OR REPLACE FUNCTION public.fn_cms_transition_page_workflow(
    p_institute_id UUID,
    p_page_id UUID,
    p_status TEXT,
    p_actor_id UUID DEFAULT NULL::UUID,
    p_actor_role TEXT DEFAULT 'admin'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_target TEXT := LOWER(BTRIM(COALESCE(p_status, '')));
    v_old RECORD;
    v_row RECORD;
    v_approval_req BOOLEAN := FALSE;
    v_can_publish BOOLEAN := FALSE;
BEGIN
    IF v_target NOT IN ('draft', 'in_review', 'approved', 'published', 'archived') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid workflow status', 'status_code', 400);
    END IF;

    SELECT id, workflow_status INTO v_old
    FROM public.website_pages
    WHERE id = p_page_id AND institute_id = p_institute_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Page not found', 'status_code', 404);
    END IF;

    IF v_target = 'published' THEN
        v_can_publish := public.fn_cms_check_permission(p_institute_id, p_actor_role, 'can_publish_pages');
        IF NOT v_can_publish THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Your role does not have permission to publish pages.', 'status_code', 403);
        END IF;

        SELECT COALESCE((workflow_settings->>'page_approval_required')::BOOLEAN, FALSE)
        INTO v_approval_req
        FROM public.website_cms_settings
        WHERE institute_id = p_institute_id AND campus_id IS NULL
        LIMIT 1;

        IF v_approval_req AND v_old.workflow_status = 'draft' AND LOWER(COALESCE(p_actor_role, '')) NOT IN ('super_admin', 'platform_admin', 'platform_owner', 'director', 'principal', 'approver') THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Page approval is required before publishing. Submit the page for review first.', 'status_code', 403);
        END IF;
    END IF;

    UPDATE public.website_pages
    SET workflow_status = v_target,
        published_at = CASE WHEN v_target = 'published' THEN NOW() ELSE published_at END,
        published_by = CASE WHEN v_target = 'published' THEN p_actor_id ELSE published_by END,
        updated_at = NOW()
    WHERE id = p_page_id AND institute_id = p_institute_id AND deleted_at IS NULL
    RETURNING id::text AS id, slug, title, workflow_status, published_at, indexing_enabled
    INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_cms_transition_content_workflow(uuid, text, uuid, text, text, uuid);
CREATE OR REPLACE FUNCTION public.fn_cms_transition_content_workflow(
    p_institute_id UUID,
    p_content_type TEXT,
    p_item_id UUID,
    p_status TEXT,
    p_reason TEXT DEFAULT NULL::TEXT,
    p_actor_id UUID DEFAULT NULL::UUID,
    p_actor_role TEXT DEFAULT 'admin'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_st TEXT := LOWER(BTRIM(COALESCE(p_status, 'draft')));
    v_old public.website_content_items%ROWTYPE;
    v_row public.website_content_items%ROWTYPE;
    v_approval_req BOOLEAN := FALSE;
BEGIN
    IF v_st NOT IN ('draft', 'in_review', 'approved', 'published', 'archived') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid workflow status', 'status_code', 400);
    END IF;

    SELECT * INTO v_old
    FROM public.website_content_items
    WHERE id = p_item_id AND institute_id = p_institute_id AND content_type = LOWER(BTRIM(p_content_type)) AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Content item not found', 'status_code', 404);
    END IF;

    IF v_st IN ('approved', 'published') THEN
        IF NOT public.fn_cms_check_permission(p_institute_id, p_actor_role, 'can_approve_content') THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Your role does not have permission to approve or publish content.', 'status_code', 403);
        END IF;

        SELECT COALESCE((workflow_settings->>'content_approval_required')::BOOLEAN, FALSE)
        INTO v_approval_req
        FROM public.website_cms_settings
        WHERE institute_id = p_institute_id AND campus_id IS NULL
        LIMIT 1;

        IF v_approval_req AND v_st = 'published' AND v_old.workflow_status = 'draft' AND LOWER(COALESCE(p_actor_role, '')) NOT IN ('super_admin', 'platform_admin', 'platform_owner', 'director', 'principal', 'approver') THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Content approval is required before publishing. Move to Review/Approved first.', 'status_code', 403);
        END IF;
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

    PERFORM public.fn_cms_write_audit_log(
        p_institute_id, p_actor_id, INITCAP(REPLACE(v_st, '_', ' ')) || ' Content', v_row.title, p_content_type,
        jsonb_build_object('item_id', p_item_id, 'status', v_st, 'reason', p_reason)
    );

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$function$;

-- =============================================================================
-- 3. PUBLIC INTEGRATIONS FLAGS & SERVER-SIDE SECRET RETRIEVAL SPs
-- =============================================================================
CREATE OR REPLACE FUNCTION public.fn_public_get_integrations(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_s public.website_cms_settings%ROWTYPE;
    v_ic JSONB;
    v_gs JSONB;
    v_key TEXT;
BEGIN
    SELECT * INTO v_s
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND campus_id IS NULL
    LIMIT 1;

    v_ic := COALESCE(v_s.integrations_config, '{}'::jsonb);
    v_gs := COALESCE(v_s.general_settings, '{}'::jsonb);
    v_key := NULLIF(BTRIM(COALESCE(v_ic #>> '{indexnow,key}', '')), '');

    IF v_key IS NULL AND FOUND THEN
        v_key := REPLACE(gen_random_uuid()::text, '-', '');
        UPDATE public.website_cms_settings
        SET integrations_config = jsonb_set(
            COALESCE(integrations_config, '{}'::jsonb),
            '{indexnow}',
            jsonb_build_object('enabled', TRUE, 'auto_ping', TRUE, 'key', v_key)
        )
        WHERE id = v_s.id;
    END IF;

    RETURN jsonb_build_object(
        'ga4_enabled', COALESCE((v_ic #>> '{ga4,enabled}')::BOOLEAN, FALSE),
        'ga4_measurement_id', COALESCE(v_ic #>> '{ga4,measurement_id}', ''),
        'recaptcha_enabled', COALESCE((v_ic #>> '{recaptcha,enabled}')::BOOLEAN, FALSE),
        'recaptcha_site_key', COALESCE(v_ic #>> '{recaptcha,site_key}', ''),
        'google_site_verification', COALESCE(v_ic #>> '{search_console,verification_token}', ''),
        'bing_site_verification', COALESCE(v_ic #>> '{bing_webmaster,verification_token}', ''),
        'indexnow_enabled', COALESCE((v_ic #>> '{indexnow,enabled}')::BOOLEAN, TRUE),
        'indexnow_key', COALESCE(v_key, REPLACE(p_institute_id::text, '-', '')),
        'cookie_consent', COALESCE((v_gs ->> 'cookie_consent')::BOOLEAN, TRUE),
        'maintenance_mode', COALESCE((v_gs ->> 'maintenance_mode')::BOOLEAN, FALSE),
        'custom_head_meta', COALESCE(v_s.custom_code_sandbox ->> 'head_meta', ''),
        'footer_note', COALESCE(v_s.custom_code_sandbox ->> 'footer_note', '')
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_integration_secrets(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_s public.website_cms_settings%ROWTYPE;
BEGIN
    SELECT * INTO v_s
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND campus_id IS NULL
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN '{}'::jsonb;
    END IF;
    RETURN jsonb_build_object(
        'integrations_config', v_s.integrations_config,
        'webhooks_config', v_s.webhooks_config,
        'security_settings', v_s.security_settings,
        'notification_preferences', v_s.notification_preferences
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_indexnow_payload(
    p_institute_id UUID,
    p_slug TEXT DEFAULT NULL::TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_int JSONB;
    v_paths JSONB := '[]'::jsonb;
    v_clean TEXT := NULLIF(REGEXP_REPLACE(LOWER(BTRIM(COALESCE(p_slug, ''))), '^/+|/+$', '', 'g'), '');
BEGIN
    v_int := public.fn_public_get_integrations(p_institute_id);

    IF v_clean IS NOT NULL THEN
        SELECT COALESCE(jsonb_agg(u), '[]'::jsonb) INTO v_paths FROM (
            SELECT CASE WHEN is_homepage THEN '/' ELSE '/' || slug END AS path
            FROM public.website_pages
            WHERE institute_id = p_institute_id
              AND deleted_at IS NULL
              AND workflow_status = 'published'
              AND is_visible = TRUE
              AND COALESCE(indexing_enabled, TRUE) = TRUE
              AND COALESCE(robots_directive, 'index, follow') NOT ILIKE '%noindex%'
              AND ((v_clean IN ('home', '') AND is_homepage = TRUE) OR LOWER(slug) = v_clean)
        ) sub(u);
    ELSE
        SELECT COALESCE(jsonb_agg(u), '[]'::jsonb) INTO v_paths FROM (
            SELECT CASE WHEN is_homepage THEN '/' ELSE '/' || slug END AS path
            FROM public.website_pages
            WHERE institute_id = p_institute_id
              AND deleted_at IS NULL
              AND workflow_status = 'published'
              AND is_visible = TRUE
              AND COALESCE(indexing_enabled, TRUE) = TRUE
              AND COALESCE(robots_directive, 'index, follow') NOT ILIKE '%noindex%'
            UNION
            SELECT '/news-events/' || slug AS path
            FROM public.website_content_items
            WHERE institute_id = p_institute_id
              AND content_type = 'news'
              AND workflow_status = 'published'
              AND deleted_at IS NULL
              AND COALESCE(NULLIF(BTRIM(slug), ''), '') <> ''
            LIMIT 200
        ) sub(u);
    END IF;

    RETURN jsonb_build_object(
        'enabled', COALESCE((v_int ->> 'indexnow_enabled')::BOOLEAN, TRUE),
        'key', v_int ->> 'indexnow_key',
        'paths', v_paths
    );
END;
$function$;

-- =============================================================================
-- 4. SCHEMA-DRIVEN CUSTOM FORMS (Full Fields, Conditional Logic & Validation)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.fn_cms_ensure_default_forms(p_institute_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_contact_id UUID;
    v_adm_id UUID;
BEGIN
    SELECT id INTO v_contact_id
    FROM public.website_form_definitions
    WHERE institute_id = p_institute_id AND LOWER(slug) = 'contact-enquiry'
    LIMIT 1;

    IF v_contact_id IS NULL THEN
        INSERT INTO public.website_form_definitions (
            institute_id, slug, title, description, form_type, submit_label,
            success_message, is_active, workflow_status, consent_required
        ) VALUES (
            p_institute_id, 'contact-enquiry', 'General & Website Enquiry',
            'Send us a message regarding admissions, academics, transport, or campus visits.',
            'general', 'Send Message',
            'Thank you! Your message has been routed to our office.',
            TRUE, 'published', TRUE
        ) RETURNING id INTO v_contact_id;

        INSERT INTO public.website_form_fields (form_id, field_key, label, field_type, placeholder, is_required, width_cols, sort_order)
        VALUES
            (v_contact_id, 'name', 'Full Name', 'text', 'Enter your full name', TRUE, 6, 1),
            (v_contact_id, 'email', 'Email Address', 'email', 'name@example.com', TRUE, 6, 2),
            (v_contact_id, 'phone', 'Phone Number', 'phone', 'Enter 10-digit mobile number', FALSE, 6, 3),
            (v_contact_id, 'subject', 'Subject', 'text', 'How can we help you?', FALSE, 6, 4),
            (v_contact_id, 'message', 'Message', 'textarea', 'Type your enquiry here...', TRUE, 12, 5);
    END IF;

    SELECT id INTO v_adm_id
    FROM public.website_form_definitions
    WHERE institute_id = p_institute_id AND LOWER(slug) = 'admission-enquiry'
    LIMIT 1;

    IF v_adm_id IS NULL THEN
        INSERT INTO public.website_form_definitions (
            institute_id, slug, title, description, form_type, submit_label,
            success_message, is_active, workflow_status, consent_required
        ) VALUES (
            p_institute_id, 'admission-enquiry', 'Admissions Enquiry Form',
            'Connect directly with our Admissions Office for grade eligibility, fee schedules, and campus tours.',
            'admission', 'Submit Enquiry',
            'Enquiry submitted! Our admissions team will reach out within 1 working day.',
            TRUE, 'published', TRUE
        ) RETURNING id INTO v_adm_id;

        INSERT INTO public.website_form_fields (form_id, field_key, label, field_type, placeholder, is_required, width_cols, sort_order)
        VALUES
            (v_adm_id, 'parent_name', 'Parent / Guardian Name', 'text', 'Enter parent full name', TRUE, 6, 1),
            (v_adm_id, 'phone', 'Mobile Number', 'phone', 'Enter 10-digit mobile number', TRUE, 6, 2),
            (v_adm_id, 'email', 'Email Address', 'email', 'parent@example.com', FALSE, 6, 3),
            (v_adm_id, 'child_name', 'Student Name', 'text', 'Enter child name', FALSE, 6, 4),
            (v_adm_id, 'grade_applying', 'Class / Grade Seeking', 'text', 'e.g. Class I', FALSE, 6, 5),
            (v_adm_id, 'session', 'Academic Session', 'text', '2026-27', FALSE, 6, 6),
            (v_adm_id, 'message', 'Query / Notes', 'textarea', 'Any specific questions for Admissions...', FALSE, 12, 7);
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_forms_full(
    p_institute_id UUID,
    p_form_type TEXT DEFAULT NULL::TEXT,
    p_status TEXT DEFAULT NULL::TEXT,
    p_search TEXT DEFAULT NULL::TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_ft TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_form_type, ''))), '');
    v_st TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_status, ''))), '');
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
BEGIN
    PERFORM public.fn_cms_ensure_default_forms(p_institute_id);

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
$function$;

CREATE OR REPLACE FUNCTION public.fn_public_get_form(p_institute_id UUID, p_slug TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_form RECORD;
    v_fields JSONB := '[]'::jsonb;
    v_int JSONB;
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

    RETURN to_jsonb(v_form) || jsonb_build_object(
        'fields', v_fields,
        'recaptcha_site_key', CASE WHEN COALESCE(v_form.captcha_enabled, FALSE) AND COALESCE((v_int ->> 'recaptcha_enabled')::BOOLEAN, FALSE) THEN v_int ->> 'recaptcha_site_key' ELSE '' END
    );
END;
$function$;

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
AS $function$
DECLARE
    v_form RECORD;
    v_f RECORD;
    v_sub_id UUID;
    v_val TEXT;
    v_email TEXT;
    v_num NUMERIC;
    v_cond JSONB;
    v_cond_key TEXT;
    v_cond_op TEXT;
    v_cond_val TEXT;
    v_cond_actual TEXT;
    v_visible BOOLEAN;
    v_opt TEXT;
    v_sub_count INTEGER;
    v_err TEXT;
BEGIN
    PERFORM public.fn_cms_ensure_default_forms(p_institute_id);

    SELECT id, success_message, submission_limit, consent_required
    INTO v_form
    FROM public.website_form_definitions
    WHERE institute_id = p_institute_id AND LOWER(slug) = LOWER(BTRIM(p_slug)) AND is_active = TRUE
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Form not found or inactive', 'status_code', 404);
    END IF;

    IF v_form.submission_limit IS NOT NULL AND v_form.submission_limit > 0 THEN
        SELECT COUNT(*) INTO v_sub_count
        FROM public.website_form_submissions
        WHERE form_id = v_form.id AND status <> 'spam';
        IF v_sub_count >= v_form.submission_limit THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Submission limit reached for this form', 'status_code', 409);
        END IF;
    END IF;

    IF COALESCE(v_form.consent_required, FALSE)
       AND EXISTS (SELECT 1 FROM public.website_form_fields WHERE form_id = v_form.id AND field_type = 'consent') = FALSE
       AND LOWER(COALESCE(p_payload ->> '_consent', 'true')) IN ('false', '0', 'no') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Consent confirmation is required', 'status_code', 400);
    END IF;

    FOR v_f IN
        SELECT * FROM public.website_form_fields
        WHERE form_id = v_form.id
        ORDER BY step_number ASC, sort_order ASC
    LOOP
        IF v_f.field_type IN ('heading', 'paragraph', 'divider') THEN
            CONTINUE;
        END IF;

        -- Evaluate conditional_logic ({action: 'show'|'hide', field_key, operator, value})
        v_visible := TRUE;
        v_cond := COALESCE(v_f.conditional_logic, '{}'::jsonb);
        v_cond_key := NULLIF(BTRIM(COALESCE(v_cond ->> 'field_key', '')), '');
        IF v_cond_key IS NOT NULL THEN
            v_cond_op := LOWER(COALESCE(v_cond ->> 'operator', 'equals'));
            v_cond_val := COALESCE(v_cond ->> 'value', '');
            v_cond_actual := COALESCE(p_payload ->> v_cond_key, '');
            IF v_cond_op = 'equals' THEN
                v_visible := (LOWER(v_cond_actual) = LOWER(v_cond_val));
            ELSIF v_cond_op = 'not_equals' THEN
                v_visible := (LOWER(v_cond_actual) <> LOWER(v_cond_val));
            ELSIF v_cond_op = 'contains' THEN
                v_visible := (POSITION(LOWER(v_cond_val) IN LOWER(v_cond_actual)) > 0);
            ELSIF v_cond_op = 'greater_than' AND v_cond_actual ~ '^-?[0-9]+(\.[0-9]+)?$' AND v_cond_val ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
                v_visible := (v_cond_actual::numeric > v_cond_val::numeric);
            ELSIF v_cond_op = 'less_than' AND v_cond_actual ~ '^-?[0-9]+(\.[0-9]+)?$' AND v_cond_val ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
                v_visible := (v_cond_actual::numeric < v_cond_val::numeric);
            END IF;
            IF LOWER(COALESCE(v_cond ->> 'action', 'show')) = 'hide' THEN
                v_visible := NOT v_visible;
            END IF;
        END IF;

        IF NOT v_visible THEN
            CONTINUE;
        END IF;

        v_val := NULLIF(BTRIM(COALESCE(p_payload ->> v_f.field_key, '')), '');
        v_err := NULLIF(BTRIM(COALESCE(v_f.error_message, '')), '');

        IF v_f.is_required AND (
            v_val IS NULL
            OR (v_f.field_type IN ('consent', 'checkbox') AND LOWER(v_val) IN ('false', '0', 'no'))
        ) THEN
            RETURN jsonb_build_object('success', FALSE, 'error', COALESCE(v_err, v_f.label || ' is required'), 'status_code', 400);
        END IF;

        IF v_val IS NULL THEN
            CONTINUE;
        END IF;

        IF v_f.min_length IS NOT NULL AND CHAR_LENGTH(v_val) < v_f.min_length THEN
            RETURN jsonb_build_object('success', FALSE, 'error', COALESCE(v_err, v_f.label || ' must be at least ' || v_f.min_length || ' characters'), 'status_code', 400);
        END IF;
        IF v_f.max_length IS NOT NULL AND CHAR_LENGTH(v_val) > v_f.max_length THEN
            RETURN jsonb_build_object('success', FALSE, 'error', COALESCE(v_err, v_f.label || ' cannot exceed ' || v_f.max_length || ' characters'), 'status_code', 400);
        END IF;

        IF v_f.field_type = 'email' AND v_val !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
            RETURN jsonb_build_object('success', FALSE, 'error', COALESCE(v_err, 'Please enter a valid email address for ' || v_f.label), 'status_code', 400);
        END IF;
        IF v_f.field_type = 'url' AND v_val !~* '^https?://[^\s]+' THEN
            RETURN jsonb_build_object('success', FALSE, 'error', COALESCE(v_err, 'Please enter a valid URL starting with http:// or https:// for ' || v_f.label), 'status_code', 400);
        END IF;
        IF v_f.field_type = 'number' THEN
            IF v_val !~ '^-?[0-9]+(\.[0-9]+)?$' THEN
                RETURN jsonb_build_object('success', FALSE, 'error', COALESCE(v_err, v_f.label || ' must be a valid number'), 'status_code', 400);
            END IF;
            v_num := v_val::numeric;
            IF v_f.min_value IS NOT NULL AND v_num < v_f.min_value THEN
                RETURN jsonb_build_object('success', FALSE, 'error', COALESCE(v_err, v_f.label || ' must be at least ' || v_f.min_value), 'status_code', 400);
            END IF;
            IF v_f.max_value IS NOT NULL AND v_num > v_f.max_value THEN
                RETURN jsonb_build_object('success', FALSE, 'error', COALESCE(v_err, v_f.label || ' cannot exceed ' || v_f.max_value), 'status_code', 400);
            END IF;
        END IF;

        IF v_f.field_type IN ('select', 'radio') AND jsonb_typeof(v_f.options) = 'array' AND jsonb_array_length(v_f.options) > 0 THEN
            IF NOT EXISTS (
                SELECT 1
                FROM jsonb_array_elements(v_f.options) opt
                WHERE LOWER(BTRIM(COALESCE(opt ->> 'value', opt #>> '{}'))) = LOWER(BTRIM(v_val))
                   OR LOWER(BTRIM(COALESCE(opt ->> 'label', opt #>> '{}'))) = LOWER(BTRIM(v_val))
            ) THEN
                RETURN jsonb_build_object('success', FALSE, 'error', COALESCE(v_err, 'Invalid selection for ' || v_f.label), 'status_code', 400);
            END IF;
        END IF;
    END LOOP;

    v_email := NULLIF(LOWER(BTRIM(COALESCE(p_payload ->> 'email', ''))), '');
    INSERT INTO public.website_form_submissions (institute_id, form_id, payload, submitter_email, submitter_ip)
    VALUES (p_institute_id, v_form.id, COALESCE(p_payload, '{}'::jsonb), v_email, LEFT(COALESCE(p_submitter_ip, 'unknown'), 64))
    RETURNING id INTO v_sub_id;

    RETURN jsonb_build_object('success', TRUE, 'submission_id', v_sub_id::text, 'message', v_form.success_message);
END;
$function$;

-- =============================================================================
-- 5. SITEMAP & DYNAMIC CRAWLER SSR ENGINE (Googlebot, Bingbot, Social, AI)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.fn_public_get_sitemap_slugs(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_slugs JSONB := '[]'::jsonb;
BEGIN
    PERFORM public.fn_public_ensure_seeded(p_institute_id);

    SELECT COALESCE(jsonb_agg(item ORDER BY priority DESC, slug ASC), '[]'::jsonb)
    INTO v_slugs
    FROM (
        SELECT
            CASE WHEN p.is_homepage THEN '/' ELSE '/' || REGEXP_REPLACE(p.slug, '^/+|/+$', '', 'g') END AS slug,
            p.is_homepage,
            p.page_group,
            p.title,
            p.updated_at,
            CASE WHEN p.is_homepage THEN '1.0' ELSE '0.85' END AS priority
        FROM public.website_pages p
        WHERE p.institute_id = p_institute_id
          AND p.deleted_at IS NULL
          AND p.workflow_status = 'published'
          AND p.is_visible = TRUE
          AND COALESCE(p.indexing_enabled, TRUE) = TRUE
          AND COALESCE(p.robots_directive, 'index, follow') NOT ILIKE '%noindex%'
          AND COALESCE(p.metadata ->> 'exclude_sitemap', 'false') <> 'true'
          AND NOT EXISTS (
              SELECT 1 FROM public.website_redirects r
              WHERE r.institute_id = p_institute_id
                AND LOWER(TRIM(BOTH '/' FROM r.from_path)) = LOWER(TRIM(BOTH '/' FROM p.slug))
          )
        UNION ALL
        SELECT
            '/news-events/' || c.slug AS slug,
            FALSE AS is_homepage,
            'news' AS page_group,
            c.title,
            c.updated_at,
            '0.75' AS priority
        FROM public.website_content_items c
        WHERE c.institute_id = p_institute_id
          AND c.content_type = 'news'
          AND c.workflow_status = 'published'
          AND c.deleted_at IS NULL
          AND COALESCE(NULLIF(BTRIM(c.slug), ''), '') <> ''
    ) item;

    RETURN v_slugs;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_public_seo_render_data(
    p_institute_id UUID,
    p_path TEXT DEFAULT '/'::TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_clean TEXT := TRIM(BOTH '/' FROM SPLIT_PART(SPLIT_PART(COALESCE(p_path, '/'), '?', 1), '#', 1));
    v_redirect RECORD;
    v_page public.website_pages%ROWTYPE;
    v_page_found BOOLEAN := FALSE;
    v_news public.website_content_items%ROWTYPE;
    v_news_found BOOLEAN := FALSE;
    v_inst RECORD;
    v_theme RECORD;
    v_int JSONB;
    v_sections JSONB := '[]'::jsonb;
    v_nav JSONB := '[]'::jsonb;
    v_faqs JSONB := '[]'::jsonb;
    v_news_list JSONB := '[]'::jsonb;
    v_progs JSONB := '[]'::jsonb;
    v_events JSONB := '[]'::jsonb;
BEGIN
    PERFORM public.fn_public_ensure_seeded(p_institute_id);

    -- Check explicit redirects first
    SELECT to_path, status_code INTO v_redirect
    FROM public.website_redirects
    WHERE institute_id = p_institute_id
      AND LOWER(TRIM(BOTH '/' FROM from_path)) = LOWER(v_clean)
    LIMIT 1;
    IF FOUND THEN
        RETURN jsonb_build_object(
            'redirect', jsonb_build_object('to_path', v_redirect.to_path, 'status_code', COALESCE(v_redirect.status_code, 301))
        );
    END IF;

    SELECT i.id, i.name, i.logo_url, i.address, i.phone, i.institute_email
    INTO v_inst
    FROM public.institutes i
    WHERE i.id = p_institute_id AND i.deleted_at IS NULL
    LIMIT 1;

    SELECT * INTO v_theme
    FROM public.website_themes
    WHERE institute_id = p_institute_id AND campus_id IS NULL
    LIMIT 1;

    IF v_clean = '' OR LOWER(v_clean) = 'home' THEN
        SELECT * INTO v_page
        FROM public.website_pages
        WHERE institute_id = p_institute_id AND is_homepage = TRUE AND deleted_at IS NULL
        LIMIT 1;
        v_page_found := FOUND;
    ELSE
        SELECT * INTO v_page
        FROM public.website_pages
        WHERE institute_id = p_institute_id
          AND deleted_at IS NULL
          AND (LOWER(TRIM(BOTH '/' FROM slug)) = LOWER(v_clean) OR LOWER(TRIM(BOTH '/' FROM slug)) = LOWER(REGEXP_REPLACE(v_clean, '^page/', '')))
        ORDER BY is_system_page DESC, updated_at DESC
        LIMIT 1;
        v_page_found := FOUND;
    END IF;

    -- News article detail lookup (/news-events/<slug> or /news/<slug>)
    IF NOT v_page_found AND (v_clean ILIKE 'news-events/%' OR v_clean ILIKE 'news/%') THEN
        SELECT * INTO v_news
        FROM public.website_content_items
        WHERE institute_id = p_institute_id
          AND content_type = 'news'
          AND workflow_status = 'published'
          AND deleted_at IS NULL
          AND LOWER(slug) = LOWER(SPLIT_PART(v_clean, '/', 2))
        LIMIT 1;
        v_news_found := FOUND;
    END IF;

    IF v_page_found THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'section_type', s.section_type,
            'title', s.title,
            'subtitle', COALESCE(s.config ->> 'subtitle', s.config ->> 'subheading', ''),
            'content', COALESCE(s.config ->> 'description', s.config ->> 'body', ''),
            'config', s.config
        ) ORDER BY s.sort_order ASC), '[]'::jsonb)
        INTO v_sections
        FROM public.website_page_sections s
        WHERE s.page_id = v_page.id AND s.is_visible = TRUE;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'url_path', target_url) ORDER BY sort_order ASC), '[]'::jsonb)
    INTO v_nav
    FROM public.website_navigation_items
    WHERE institute_id = p_institute_id AND is_visible = TRUE AND show_on_desktop = TRUE
    LIMIT 60;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('title', title, 'summary', summary, 'slug', slug, 'published_at', published_at) ORDER BY published_at DESC NULLS LAST), '[]'::jsonb)
    INTO v_news_list
    FROM (
        SELECT title, summary, slug, published_at
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'news' AND workflow_status = 'published' AND deleted_at IS NULL
        ORDER BY published_at DESC NULLS LAST LIMIT 12
    ) n;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('question', title, 'answer', COALESCE(body_md, summary)) ORDER BY sort_order ASC), '[]'::jsonb)
    INTO v_faqs
    FROM public.website_content_items
    WHERE institute_id = p_institute_id AND content_type = 'faq' AND workflow_status = 'published' AND deleted_at IS NULL
    LIMIT 25;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('title', name, 'level', academic_level, 'description', summary) ORDER BY sort_order ASC), '[]'::jsonb)
    INTO v_progs
    FROM public.website_programmes
    WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
    LIMIT 20;

    v_int := public.fn_public_get_integrations(p_institute_id);

    RETURN jsonb_build_object(
        'found', (v_page_found OR v_news_found),
        'is_news_detail', v_news_found,
        'institute', jsonb_build_object(
            'id', p_institute_id::text,
            'name', COALESCE(NULLIF(BTRIM(v_theme.brand_name), ''), v_inst.name, 'Institute Portal'),
            'tagline', COALESCE(v_theme.tagline, 'Learn · Grow · Lead'),
            'logo_url', COALESCE(NULLIF(BTRIM(v_theme.logo_url), ''), v_inst.logo_url, ''),
            'address', COALESCE(NULLIF(BTRIM(v_theme.contact_address), ''), v_inst.address, ''),
            'phone', COALESCE(NULLIF(BTRIM(v_theme.contact_phone), ''), v_inst.phone, ''),
            'email', COALESCE(NULLIF(BTRIM(v_theme.contact_email), ''), v_inst.institute_email, ''),
            'social_links', COALESCE(v_theme.social_links, '[]'::jsonb)
        ),
        'page', CASE WHEN v_page_found THEN to_jsonb(v_page) ELSE NULL END,
        'news_item', CASE WHEN v_news_found THEN to_jsonb(v_news) ELSE NULL END,
        'sections', v_sections,
        'nav_links', v_nav,
        'recent_news', v_news_list,
        'faqs', v_faqs,
        'programmes', v_progs,
        'integrations', v_int
    );
END;
$function$;

-- =============================================================================
-- 6. MEDIA DEDUPLICATION, VARIANTS & URL-PRESERVING REPLACE
-- =============================================================================
CREATE OR REPLACE FUNCTION public.fn_cms_record_media_asset(
    p_institute_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_row public.media_assets%ROWTYPE;
    v_folder UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'folder_id', '')), '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'folder_id')::uuid ELSE NULL END;
    v_campus UUID := CASE WHEN NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id', '')), '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'campus_id')::uuid ELSE NULL END;
BEGIN
    INSERT INTO public.media_assets (
        institute_id, campus_id, folder_id, file_name, storage_path, public_url, mime_type,
        file_size_bytes, width_px, height_px, dimensions_label, media_group,
        alt_text, caption, tags, consent_required, consent_verified,
        sha256_hash, thumbnail_url, webp_url, uploaded_by
    ) VALUES (
        p_institute_id,
        v_campus,
        v_folder,
        LEFT(COALESCE(p_payload ->> 'file_name', 'asset.bin'), 180),
        COALESCE(p_payload ->> 'storage_path', ''),
        COALESCE(p_payload ->> 'public_url', ''),
        COALESCE(p_payload ->> 'mime_type', 'application/octet-stream'),
        COALESCE((p_payload ->> 'file_size_bytes')::bigint, 0),
        (p_payload ->> 'width_px')::integer,
        (p_payload ->> 'height_px')::integer,
        p_payload ->> 'dimensions_label',
        COALESCE(NULLIF(BTRIM(p_payload ->> 'media_group'), ''), 'image'),
        p_payload ->> 'alt_text',
        p_payload ->> 'caption',
        CASE WHEN jsonb_typeof(p_payload -> 'tags') = 'array' THEN ARRAY(SELECT jsonb_array_elements_text(p_payload -> 'tags')) ELSE '{}'::text[] END,
        COALESCE((p_payload ->> 'consent_required')::boolean, FALSE),
        COALESCE((p_payload ->> 'consent_verified')::boolean, FALSE),
        NULLIF(BTRIM(p_payload ->> 'sha256_hash'), ''),
        NULLIF(BTRIM(p_payload ->> 'thumbnail_url'), ''),
        NULLIF(BTRIM(p_payload ->> 'webp_url'), ''),
        p_actor_id
    )
    RETURNING * INTO v_row;

    RETURN to_jsonb(v_row);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_cms_find_media_by_hash(
    p_institute_id UUID,
    p_sha256 TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_row public.media_assets%ROWTYPE;
BEGIN
    SELECT * INTO v_row
    FROM public.media_assets
    WHERE institute_id = p_institute_id
      AND sha256_hash = p_sha256
      AND deleted_at IS NULL
    ORDER BY created_at ASC
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    RETURN to_jsonb(v_row);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_cms_replace_media_asset(
    p_institute_id UUID,
    p_asset_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_row public.media_assets%ROWTYPE;
BEGIN
    UPDATE public.media_assets
    SET file_name = COALESCE(NULLIF(BTRIM(p_payload ->> 'file_name'), ''), file_name),
        storage_path = COALESCE(NULLIF(BTRIM(p_payload ->> 'storage_path'), ''), storage_path),
        public_url = COALESCE(NULLIF(BTRIM(p_payload ->> 'public_url'), ''), public_url),
        mime_type = COALESCE(NULLIF(BTRIM(p_payload ->> 'mime_type'), ''), mime_type),
        file_size_bytes = COALESCE((p_payload ->> 'file_size_bytes')::bigint, file_size_bytes),
        width_px = COALESCE((p_payload ->> 'width_px')::integer, width_px),
        height_px = COALESCE((p_payload ->> 'height_px')::integer, height_px),
        dimensions_label = COALESCE(NULLIF(BTRIM(p_payload ->> 'dimensions_label'), ''), dimensions_label),
        sha256_hash = COALESCE(NULLIF(BTRIM(p_payload ->> 'sha256_hash'), ''), sha256_hash),
        thumbnail_url = COALESCE(NULLIF(BTRIM(p_payload ->> 'thumbnail_url'), ''), thumbnail_url),
        webp_url = COALESCE(NULLIF(BTRIM(p_payload ->> 'webp_url'), ''), webp_url),
        updated_at = NOW()
    WHERE id = p_asset_id AND institute_id = p_institute_id AND deleted_at IS NULL
    RETURNING * INTO v_row;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Media asset not found', 'status_code', 404);
    END IF;
    PERFORM public.fn_cms_write_audit_log(p_institute_id, p_actor_id, 'Replaced Media File', v_row.file_name, 'media_asset', jsonb_build_object('asset_id', p_asset_id));
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$function$;

-- =============================================================================
-- 7. ENRICHED ANALYTICS TELEMETRY (Session Duration, Bounce & Referrers)
-- =============================================================================
DROP FUNCTION IF EXISTS public.fn_public_track_analytics(uuid, uuid, text, text, text, text, text);
CREATE OR REPLACE FUNCTION public.fn_public_track_analytics(
    p_institute_id UUID,
    p_campus_id UUID,
    p_event_type TEXT,
    p_page_path TEXT,
    p_referrer TEXT,
    p_device_type TEXT,
    p_session_hash TEXT,
    p_duration_ms INTEGER DEFAULT NULL::INTEGER,
    p_is_bounce BOOLEAN DEFAULT NULL::BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    INSERT INTO public.website_analytics_events (
        institute_id, campus_id, event_type, page_path, referrer,
        device_type, session_hash, duration_ms, is_bounce
    ) VALUES (
        p_institute_id,
        p_campus_id,
        LEFT(COALESCE(NULLIF(BTRIM(p_event_type), ''), 'page_view'), 64),
        LEFT(COALESCE(NULLIF(BTRIM(p_page_path), ''), '/'), 500),
        NULLIF(LEFT(BTRIM(COALESCE(p_referrer, '')), 500), ''),
        NULLIF(LEFT(BTRIM(COALESCE(p_device_type, '')), 32), ''),
        NULLIF(LEFT(BTRIM(COALESCE(p_session_hash, '')), 64), ''),
        p_duration_ms,
        p_is_bounce
    );
    RETURN jsonb_build_object('success', TRUE);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_analytics(
    p_institute_id UUID,
    p_days INTEGER DEFAULT 30
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_days INTEGER := LEAST(GREATEST(COALESCE(p_days, 30), 1), 365);
    v_top JSONB := '[]'::jsonb;
    v_devices JSONB := '[]'::jsonb;
    v_refs JSONB := '[]'::jsonb;
    v_avg_sec NUMERIC := 0;
    v_bounce NUMERIC := 0;
BEGIN
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_top FROM (
        SELECT page_path, COUNT(*) AS views, COUNT(DISTINCT COALESCE(session_hash, id::text)) AS unique_visitors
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

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_refs FROM (
        SELECT COALESCE(NULLIF(referrer, ''), 'Direct / Organic') AS referrer, COUNT(*) AS visits
        FROM public.website_analytics_events
        WHERE institute_id = p_institute_id AND created_at >= NOW() - (v_days || ' days')::interval
        GROUP BY 1 ORDER BY 2 DESC LIMIT 10
    ) t;

    WITH sess AS (
        SELECT COALESCE(session_hash, id::text) AS s,
               COUNT(*) AS hits,
               COALESCE(MAX(duration_ms), EXTRACT(EPOCH FROM (MAX(created_at) - MIN(created_at))) * 1000)::numeric AS dur_ms
        FROM public.website_analytics_events
        WHERE institute_id = p_institute_id AND created_at >= NOW() - (v_days || ' days')::interval
        GROUP BY 1
    )
    SELECT COALESCE(ROUND(AVG(dur_ms) / 1000.0, 1), 0),
           CASE WHEN COUNT(*) > 0 THEN ROUND(100.0 * COUNT(*) FILTER (WHERE hits <= 1 AND dur_ms < 5000) / COUNT(*), 1) ELSE 0 END
    INTO v_avg_sec, v_bounce
    FROM sess;

    RETURN jsonb_build_object(
        'top_pages', v_top,
        'devices', v_devices,
        'top_referrers', v_refs,
        'avg_session_duration_sec', v_avg_sec,
        'bounce_rate_pct', v_bounce,
        'days', v_days
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_seo_overview(
    p_institute_id UUID,
    p_days INTEGER DEFAULT 30,
    p_campus_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_days INTEGER := LEAST(GREATEST(COALESCE(p_days, 30), 1), 365);
    v_audit JSONB;
    v_top_pages JSONB;
    v_devices JSONB;
    v_series JSONB;
    v_redirects JSONB;
    v_keywords JSONB;
    v_refs JSONB;
    v_views INTEGER;
    v_uniq INTEGER;
    v_avg_sec NUMERIC := 0;
    v_bounce NUMERIC := 0;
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

    WITH sess AS (
        SELECT COALESCE(session_hash, id::text) AS s,
               COUNT(*) AS hits,
               COALESCE(MAX(duration_ms), EXTRACT(EPOCH FROM (MAX(created_at) - MIN(created_at))) * 1000)::numeric AS dur_ms
        FROM public.website_analytics_events
        WHERE institute_id = p_institute_id AND created_at >= NOW() - (v_days || ' days')::interval
          AND (p_campus_id IS NULL OR campus_id = p_campus_id)
        GROUP BY 1
    )
    SELECT COALESCE(ROUND(AVG(dur_ms) / 1000.0, 1), 0),
           CASE WHEN COUNT(*) > 0 THEN ROUND(100.0 * COUNT(*) FILTER (WHERE hits <= 1 AND dur_ms < 5000) / COUNT(*), 1) ELSE 0 END
    INTO v_avg_sec, v_bounce
    FROM sess;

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

    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_refs FROM (
        SELECT COALESCE(NULLIF(referrer, ''), 'Direct / Organic') AS referrer, COUNT(*) AS visits
        FROM public.website_analytics_events
        WHERE institute_id = p_institute_id AND created_at >= NOW() - (v_days || ' days')::interval
          AND (p_campus_id IS NULL OR campus_id = p_campus_id)
        GROUP BY 1 ORDER BY 2 DESC LIMIT 10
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
            'avg_session_duration_sec', v_avg_sec,
            'bounce_rate_pct', v_bounce,
            'top_pages', v_top_pages,
            'devices', v_devices,
            'top_referrers', v_refs,
            'traffic_series', v_series
        ),
        'redirects', v_redirects,
        'keywords', v_keywords
    );
END;
$function$;

-- =============================================================================
-- 8. PRIVATE ADMISSION DOCUMENTS ACCESS HELPER SP
-- =============================================================================
CREATE OR REPLACE FUNCTION public.fn_admission_get_document_for_access(
    p_institute_id UUID,
    p_app_number TEXT,
    p_doc_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_row RECORD;
BEGIN
    SELECT d.id::text AS id, d.storage_path, d.public_url, d.file_name, d.mime_type,
           a.tracking_token_hash, a.applicant_email, a.applicant_dob
    INTO v_row
    FROM public.admission_application_documents d
    JOIN public.admission_applications a ON a.id = d.application_id
    WHERE d.id = p_doc_id
      AND d.institute_id = p_institute_id
      AND UPPER(a.application_number) = UPPER(BTRIM(p_app_number))
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    RETURN to_jsonb(v_row);
END;
$function$;

-- =============================================================================
-- 9. DOMAIN-NEUTRAL COMPATIBILITY IN LEGACY fn_cms_get_dashboard
-- =============================================================================
CREATE OR REPLACE FUNCTION public.fn_cms_get_dashboard(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_stats JSONB;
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

    RETURN jsonb_build_object('stats', v_stats);
END;
$function$;

COMMIT;
