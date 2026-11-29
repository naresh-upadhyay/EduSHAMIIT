-- ============================================================================
-- Migration 610: Rich Settings Payloads, Section Key Consistency,
-- & Full Delete CRUD Helpers (Remedial Programs, Notification Rules)
-- ============================================================================

-- 0. Allow Practical, Internal, and Project categories alongside Formative/Summative/Co-Scholastic
ALTER TABLE public.ra_assessment_type_configs
    DROP CONSTRAINT IF EXISTS ra_assessment_type_configs_category_check;
ALTER TABLE public.ra_assessment_type_configs
    ADD CONSTRAINT ra_assessment_type_configs_category_check
    CHECK (category IN ('Formative', 'Summative', 'Co-Scholastic', 'Practical', 'Internal', 'Project'));

-- 1. Ensure fn_ra_get_filter_options returns ALL assessment_type_configs fields
--    AND both canonical/alias keys for notifications & access policies
DROP FUNCTION IF EXISTS public.fn_ra_get_filter_options(UUID, UUID, TEXT);
DROP FUNCTION IF EXISTS public.fn_ra_get_filter_options(UUID, TEXT, UUID);
CREATE OR REPLACE FUNCTION public.fn_ra_get_filter_options(
    p_school_id UUID,
    p_role TEXT DEFAULT '',
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_role TEXT := lower(btrim(COALESCE(p_role, '')));
    v_is_super BOOLEAN := v_role IN ('super_admin','superadmin','platform_admin');
    v_fy JSONB;
    v_terms JSONB;
    v_modes JSONB;
    v_absent JSONB;
    v_rounding JSONB;
    v_calc JSONB;
    v_reval_types JSONB;
    v_remedial_types JSONB;
    v_result_statuses JSONB;
    v_types JSONB;
    v_classes JSONB;
    v_sections JSONB;
    v_subjects JSONB;
    v_subject_offerings JSONB;
    v_evaluators JSONB;
    v_schemes JSONB;
    v_campuses JSONB;
    v_institutions JSONB;
    v_roles JSONB;
    v_settings JSONB;
BEGIN
    SELECT jsonb_build_object(
        'general', s.general_settings,
        'result_publication', s.result_publication_settings,
        'moderation', s.moderation_settings,
        'revaluation', s.revaluation_settings,
        'remedial', s.remedial_settings,
        'notification', s.notification_global_settings,
        'notifications', s.notification_global_settings,
        'access_security', s.access_security_policies,
        'access', s.access_security_policies,
        'audit', s.audit_policies
    )
    INTO v_settings
    FROM public.ra_module_settings s
    WHERE s.school_id = p_school_id
    ORDER BY s.updated_at DESC
    LIMIT 1;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order, lv.value_name DESC), '[]'::jsonb)
    INTO v_fy
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'FINANCIAL_YEAR' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_terms
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'ASSESSMENT_TERM' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_modes
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'MARKS_ENTRY_MODE' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_absent
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'ABSENT_CODE' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_rounding
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'ROUNDING_METHOD' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_calc
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'CALCULATION_METHOD' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_reval_types
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'REVALUATION_TYPE' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_remedial_types
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'REMEDIAL_PROGRAM_TYPE' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('code', lv.value_code, 'label', lv.value_name) ORDER BY lv.sort_order), '[]'::jsonb)
    INTO v_result_statuses
    FROM public.lookup_keys lk
    JOIN public.lookup_values lv ON lv.lookup_key_id = lk.id AND lv.deleted_at IS NULL AND lv.status = 'ACTIVE'
    WHERE lk.school_id = p_school_id AND lk.key_code = 'RESULT_STATUS' AND lk.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id,
        'code', type_code,
        'type_code', type_code,
        'label', type_name,
        'type_name', type_name,
        'category', category,
        'description', description,
        'default_weightage', default_weightage,
        'default_max_marks', default_max_marks,
        'marks_entry_mode', marks_entry_mode,
        'calculation_mode', calculation_mode,
        'include_in_final', include_in_final,
        'all_classes', all_classes,
        'all_subjects', all_subjects,
        'allow_multiple_instances', allow_multiple_instances,
        'include_in_grade_calculation', include_in_grade_calculation,
        'show_in_report_card', show_in_report_card,
        'allow_remarks', allow_remarks,
        'require_moderation', require_moderation,
        'allow_revaluation', allow_revaluation,
        'status', status
    ) ORDER BY sort_order, type_name), '[]'::jsonb)
    INTO v_types
    FROM public.ra_assessment_type_configs
    WHERE school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name) ORDER BY display_order, name), '[]'::jsonb)
    INTO v_classes
    FROM public.academic_classes
    WHERE school_id = p_school_id AND deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(DISTINCT jsonb_build_object('name', s.name, 'class_name', c.name) ORDER BY jsonb_build_object('name', s.name, 'class_name', c.name)), '[]'::jsonb)
    INTO v_sections
    FROM public.academic_sections s
    JOIN public.academic_classes c ON c.id = s.class_id AND c.deleted_at IS NULL
    WHERE s.school_id = p_school_id AND s.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'code', code) ORDER BY name), '[]'::jsonb)
    INTO v_subjects
    FROM (
        SELECT DISTINCT ON (lower(btrim(name))) id, btrim(name) AS name, COALESCE(code,'') AS code
        FROM (
            SELECT id, name, COALESCE(code,'') AS code, created_at FROM public.academic_subjects WHERE school_id = p_school_id AND deleted_at IS NULL AND COALESCE(status,'ACTIVE') = 'ACTIVE'
            UNION ALL
            SELECT id, name, ''::TEXT AS code, created_at FROM public.subjects WHERE school_id = p_school_id
        ) raw_sub
        WHERE btrim(COALESCE(name,'')) <> ''
        ORDER BY lower(btrim(name)), created_at DESC
    ) sub;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'subject_id', subject_id,
        'subject_name', subject_name,
        'subject_code', subject_code,
        'class_name', class_name,
        'section_name', section_name,
        'academic_year', academic_year
    ) ORDER BY class_name, section_name, subject_name), '[]'::jsonb)
    INTO v_subject_offerings
    FROM (
        SELECT DISTINCT ON (lower(c.name), lower(COALESCE(sec.name, 'ALL_SECTIONS')), lower(s.name))
               s.id AS subject_id,
               btrim(s.name) AS subject_name,
               COALESCE(s.code,'') AS subject_code,
               btrim(c.name) AS class_name,
               COALESCE(btrim(sec.name), 'ALL_SECTIONS') AS section_name,
               COALESCE(csa.academic_year, '2026-27') AS academic_year
        FROM public.class_subject_assignments csa
        JOIN public.academic_classes c ON c.id = csa.class_id AND c.deleted_at IS NULL
        LEFT JOIN public.academic_sections sec ON sec.id = csa.section_id AND sec.deleted_at IS NULL
        JOIN public.academic_subjects s ON s.id = csa.subject_id AND s.deleted_at IS NULL
        WHERE csa.school_id = p_school_id
          AND UPPER(COALESCE(csa.status, 'ACTIVE')) = 'ACTIVE'
          AND UPPER(COALESCE(s.status, 'ACTIVE')) = 'ACTIVE'
    ) off_q;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', full_name, 'role', role, 'department', COALESCE(department,'')) ORDER BY full_name), '[]'::jsonb)
    INTO v_evaluators
    FROM public.profiles
    WHERE school_id = p_school_id AND role IN ('teacher','teacher_admin','admin','super_admin','hr');

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'is_default', is_default, 'status', status) ORDER BY is_default DESC, name), '[]'::jsonb)
    INTO v_schemes
    FROM public.exam_grading_schemes
    WHERE school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name) ORDER BY name), '[]'::jsonb)
    INTO v_campuses
    FROM public.campuses
    WHERE school_id = p_school_id;

    IF v_is_super THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name) ORDER BY name), '[]'::jsonb)
        INTO v_institutions
        FROM public.schools;
    ELSE
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name)), '[]'::jsonb)
        INTO v_institutions
        FROM public.schools WHERE id = p_school_id;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', role_name, 'display_name', display_name) ORDER BY role_name), '[]'::jsonb)
    INTO v_roles
    FROM public.ra_role_scopes
    WHERE school_id = p_school_id AND status = 'Active';

    RETURN jsonb_build_object(
        'financial_years', v_fy,
        'terms', v_terms,
        'marks_entry_modes', v_modes,
        'absent_codes', v_absent,
        'rounding_methods', v_rounding,
        'calculation_methods', v_calc,
        'revaluation_types', v_reval_types,
        'remedial_types', v_remedial_types,
        'result_statuses', v_result_statuses,
        'assessment_types', v_types,
        'classes', v_classes,
        'sections', v_sections,
        'subjects', v_subjects,
        'subject_offerings', v_subject_offerings,
        'evaluators', v_evaluators,
        'grading_schemes', v_schemes,
        'campuses', v_campuses,
        'institutions', v_institutions,
        'roles', v_roles,
        'settings', COALESCE(v_settings, '{}'::jsonb)
    );
END;
$$;

-- 2. Accept both canonical and alias section keys cleanly in fn_ra_save_module_settings
CREATE OR REPLACE FUNCTION public.fn_ra_save_module_settings(
    p_school_id UUID,
    p_section TEXT,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_sec TEXT := lower(btrim(COALESCE(p_section,'')));
    v_actor_name TEXT := 'Administrator';
    v_row public.ra_module_settings%ROWTYPE;
BEGIN
    IF v_sec = 'notification' THEN v_sec := 'notifications'; END IF;
    IF v_sec = 'access_security' THEN v_sec := 'access'; END IF;

    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(full_name,'Administrator') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;
    END IF;

    INSERT INTO public.ra_module_settings (school_id, academic_year) VALUES (p_school_id, '2026-27') ON CONFLICT DO NOTHING;

    UPDATE public.ra_module_settings
    SET general_settings = CASE WHEN v_sec = 'general' THEN p_payload ELSE general_settings END,
        result_publication_settings = CASE WHEN v_sec = 'result_publication' THEN p_payload ELSE result_publication_settings END,
        moderation_settings = CASE WHEN v_sec = 'moderation' THEN p_payload ELSE moderation_settings END,
        revaluation_settings = CASE WHEN v_sec = 'revaluation' THEN p_payload ELSE revaluation_settings END,
        remedial_settings = CASE WHEN v_sec = 'remedial' THEN p_payload ELSE remedial_settings END,
        notification_global_settings = CASE WHEN v_sec = 'notifications' THEN p_payload ELSE notification_global_settings END,
        access_security_policies = CASE WHEN v_sec = 'access' THEN p_payload ELSE access_security_policies END,
        audit_policies = CASE WHEN v_sec = 'audit' THEN p_payload ELSE audit_policies END,
        version = version + 1,
        updated_by = p_actor_id,
        updated_at = now()
    WHERE school_id = p_school_id AND academic_year = '2026-27'
    RETURNING * INTO v_row;

    PERFORM public.fn_record_enterprise_audit_log(
        p_school_id, v_actor_name, 'Admin', 'CONFIG', 'Settings',
        'Update Configuration', 'Module Settings', v_sec, 'All Campuses',
        format('Updated Results & Assessment %s settings (v%s)', v_sec, v_row.version),
        'Success', 'Web', '127.0.0.1', jsonb_build_object('section', v_sec, 'version', v_row.version)
    );

    RETURN row_to_json(v_row)::jsonb;
END;
$$;

-- 3. Add missing Delete Stored Procedures for Remedial Programs & Notification Rules
CREATE OR REPLACE FUNCTION public.fn_ra_delete_remedial_program(p_school_id UUID, p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql AS $$
BEGIN
    DELETE FROM public.ra_remedial_assignments WHERE program_id = p_id AND school_id = p_school_id;
    DELETE FROM public.ra_remedial_programs WHERE id = p_id AND school_id = p_school_id;
    RETURN jsonb_build_object('deleted', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_delete_notification_rule(p_school_id UUID, p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql AS $$
BEGIN
    DELETE FROM public.ra_notification_rules WHERE id = p_id AND school_id = p_school_id;
    RETURN jsonb_build_object('deleted', TRUE);
END;
$$;

-- 4. Bulk Revaluation / Appeal Action Helper for Top-of-Grid Bulk Bar
CREATE OR REPLACE FUNCTION public.fn_ra_bulk_revaluation_action(
    p_school_id UUID,
    p_request_ids UUID[],
    p_action TEXT,
    p_remarks TEXT DEFAULT '',
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_rid UUID;
    v_cnt INTEGER := 0;
BEGIN
    IF p_request_ids IS NULL OR array_length(p_request_ids, 1) IS NULL THEN
        RETURN jsonb_build_object('updated_count', 0);
    END IF;
    FOREACH v_rid IN ARRAY p_request_ids LOOP
        PERFORM public.fn_ra_review_revaluation(
            p_school_id,
            v_rid,
            jsonb_build_object('action', p_action, 'remarks', COALESCE(p_remarks, 'Bulk update')),
            p_actor_id
        );
        v_cnt := v_cnt + 1;
    END LOOP;
    RETURN jsonb_build_object('updated_count', v_cnt, 'action', p_action);
END;
$$;

SELECT pg_notify('pgrst', 'reload schema');
