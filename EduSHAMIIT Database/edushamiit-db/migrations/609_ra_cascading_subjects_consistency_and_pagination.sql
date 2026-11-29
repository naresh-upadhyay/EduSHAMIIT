-- ============================================================================
-- Migration 609: Cascading Class->Section->Subject Offerings,
-- Filter Consistency across KPIs/Charts/Grids, & Server-side Pagination + Sorting
-- ============================================================================

-- 1. Extend fn_ra_get_filter_options with section-wise subject_offerings from Class Management SSOT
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
        'access_security', s.access_security_policies,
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
        'id', id, 'code', type_code, 'label', type_name, 'category', category,
        'default_weightage', default_weightage, 'default_max_marks', default_max_marks,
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

    -- Deduplicated master subjects from academic_subjects + subjects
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

    -- Cascading Class -> Section -> Subject offerings directly from class_subject_assignments + academic_subjects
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

-- 2. Consistent KPIs & Charts in fn_ra_list_assessments (Charts strictly use active filters)
CREATE OR REPLACE FUNCTION public.fn_ra_list_assessments(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT NULL,
    p_term_code TEXT DEFAULT NULL,
    p_assessment_source TEXT DEFAULT 'ALL',
    p_assessment_type_code TEXT DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL,
    p_subject_name TEXT DEFAULT NULL,
    p_evaluation_status TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'assessment_date',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 10,
    p_actor_id UUID DEFAULT NULL,
    p_actor_role TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_total INTEGER := 0;
    v_rows JSONB := '[]'::jsonb;
    v_kpis JSONB;
    v_by_class JSONB;
    v_by_subject JSONB;
    v_by_evaluator JSONB;
    v_sort_col TEXT;
    v_sort_dir TEXT := CASE WHEN lower(COALESCE(p_sort_order,'desc')) = 'asc' THEN 'ASC' ELSE 'DESC' END;
    v_sql TEXT;
BEGIN
    v_sort_col := CASE lower(COALESCE(p_sort_by,'assessment_date'))
        WHEN 'title' THEN 'a.title'
        WHEN 'max_marks' THEN 'a.max_marks'
        WHEN 'class_name' THEN 'a.class_name'
        WHEN 'subject_name' THEN 'a.subject_name'
        WHEN 'evaluation_status' THEN 'a.evaluation_status'
        WHEN 'moderation_status' THEN 'a.moderation_status'
        ELSE 'a.assessment_date'
    END;

    WITH filtered AS (
        SELECT a.*,
            COALESCE((SELECT COUNT(*) FROM public.student_class_assignments sca
                      JOIN public.academic_classes ac ON ac.id = sca.class_id
                      LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
                      WHERE sca.school_id = a.school_id AND lower(ac.name) = lower(a.class_name)
                        AND (a.section_name IS NULL OR a.section_name IN ('All','') OR lower(sec.name) = lower(a.section_name) OR lower(sec.name) LIKE '%' || lower(a.section_name))
            ), 0) AS target_students_count,
            COALESCE((SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> 'PENDING'), 0) AS evaluated_count
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id
          AND a.is_archived = FALSE
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR a.term_code = p_term_code)
          AND (p_assessment_source IS NULL OR upper(btrim(p_assessment_source)) IN ('','ALL') OR a.assessment_source = upper(btrim(p_assessment_source)))
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL')
               OR lower(a.section_name) IN ('all', lower(p_section_name))
               OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
          AND (p_evaluation_status IS NULL OR btrim(p_evaluation_status) IN ('','ALL') OR a.evaluation_status = upper(btrim(p_evaluation_status)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR a.title ILIKE '%' || btrim(p_search) || '%' OR a.assessment_code ILIKE '%' || btrim(p_search) || '%' OR a.subject_name ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT
        COUNT(*),
        jsonb_build_object(
            'total_assessments', COUNT(*),
            'pending_evaluation', COUNT(*) FILTER (WHERE evaluation_status IN ('DRAFT','IN_PROGRESS','RETURNED')),
            'in_progress', COUNT(*) FILTER (WHERE evaluation_status = 'IN_PROGRESS'),
            'completed_evaluations', COUNT(*) FILTER (WHERE evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')),
            'pending_verification', COUNT(*) FILTER (WHERE evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION')),
            'overdue_evaluations', COUNT(*) FILTER (WHERE evaluation_deadline IS NOT NULL AND evaluation_deadline < now() AND evaluation_status IN ('DRAFT','IN_PROGRESS','RETURNED')),
            'total_mark_entries', COALESCE(SUM(evaluated_count), 0),
            'pending_mark_entries', COALESCE(SUM(GREATEST(0, target_students_count - evaluated_count)), 0),
            'completion_pct', CASE WHEN COALESCE(SUM(target_students_count),0) > 0 THEN ROUND((SUM(evaluated_count)::NUMERIC / SUM(target_students_count)) * 100.0, 1) ELSE 0 END
        )
    INTO v_total, v_kpis
    FROM filtered;

    v_sql := format($q$
        SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb), '[]'::jsonb)
        FROM (
            SELECT a.id, a.school_id, a.exam_id, a.work_item_id, a.assessment_source,
                   a.assessment_code, a.title, a.assessment_type_code, a.academic_year, a.term_code,
                   a.class_name, a.section_name, a.subject_id, a.subject_name,
                   a.max_marks, a.passing_marks, a.weightage_pct, a.assessment_date,
                   a.evaluation_deadline, a.instructions, a.evaluation_method,
                   a.assigned_evaluator_id, COALESCE(a.assigned_evaluator_name, 'Unassigned') AS assigned_evaluator_name,
                   a.evaluation_status, a.moderation_status, a.is_locked,
                   COALESCE((SELECT COUNT(*) FROM public.student_class_assignments sca
                             JOIN public.academic_classes ac ON ac.id = sca.class_id
                             LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
                             WHERE sca.school_id = a.school_id AND lower(ac.name) = lower(a.class_name)
                               AND (a.section_name IS NULL OR a.section_name IN ('All','') OR lower(sec.name) = lower(a.section_name) OR lower(sec.name) LIKE '%%' || lower(a.section_name))
                   ), 0) AS total_students,
                   COALESCE((SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> 'PENDING'), 0) AS evaluated_students,
                   COALESCE((SELECT ROUND(AVG(sm.percentage), 1) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.attendance_status = 'PRESENT' AND sm.percentage IS NOT NULL), 0) AS avg_percentage
            FROM public.ra_assessments a
            WHERE a.school_id = $1
              AND a.is_archived = FALSE
              AND ($2 IS NULL OR a.academic_year = $2)
              AND ($3 IS NULL OR btrim($3) IN ('','ALL') OR a.term_code = $3)
              AND ($4 IS NULL OR upper(btrim($4)) IN ('','ALL') OR a.assessment_source = upper(btrim($4)))
              AND ($5 IS NULL OR btrim($5) IN ('','ALL') OR a.assessment_type_code = $5)
              AND ($6 IS NULL OR btrim($6) IN ('','All Classes','ALL') OR lower(a.class_name) = lower($6))
              AND ($7 IS NULL OR btrim($7) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower($7)) OR lower(a.section_name) LIKE '%%' || lower($7))
              AND ($8 IS NULL OR btrim($8) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower($8))
              AND ($9 IS NULL OR btrim($9) IN ('','ALL') OR a.evaluation_status = upper(btrim($9)))
              AND ($10 IS NULL OR btrim($10) = '' OR a.title ILIKE '%%' || btrim($10) || '%%' OR a.assessment_code ILIKE '%%' || btrim($10) || '%%' OR a.subject_name ILIKE '%%' || btrim($10) || '%%')
            ORDER BY %s %s, a.created_at DESC
            LIMIT $11 OFFSET $12
        ) t
    $q$, v_sort_col, v_sort_dir);

    EXECUTE v_sql INTO v_rows USING
        p_school_id, v_fy, p_term_code, p_assessment_source, p_assessment_type_code,
        p_class_name, p_section_name, p_subject_name, p_evaluation_status, p_search, v_limit, v_offset;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY label), '[]'::jsonb)
    INTO v_by_class
    FROM (
        SELECT a.class_name AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE a.evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR a.term_code = p_term_code)
          AND (p_assessment_source IS NULL OR upper(btrim(p_assessment_source)) IN ('','ALL') OR a.assessment_source = upper(btrim(p_assessment_source)))
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
          AND (p_search IS NULL OR btrim(p_search) = '' OR a.title ILIKE '%' || btrim(p_search) || '%' OR a.assessment_code ILIKE '%' || btrim(p_search) || '%' OR a.subject_name ILIKE '%' || btrim(p_search) || '%')
        GROUP BY a.class_name
    ) c;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY label), '[]'::jsonb)
    INTO v_by_subject
    FROM (
        SELECT a.subject_name AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE a.evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR a.term_code = p_term_code)
          AND (p_assessment_source IS NULL OR upper(btrim(p_assessment_source)) IN ('','ALL') OR a.assessment_source = upper(btrim(p_assessment_source)))
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
          AND (p_search IS NULL OR btrim(p_search) = '' OR a.title ILIKE '%' || btrim(p_search) || '%' OR a.assessment_code ILIKE '%' || btrim(p_search) || '%' OR a.subject_name ILIKE '%' || btrim(p_search) || '%')
        GROUP BY a.subject_name
    ) s;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY total DESC), '[]'::jsonb)
    INTO v_by_evaluator
    FROM (
        SELECT COALESCE(a.assigned_evaluator_name,'Unassigned') AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE a.evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR a.term_code = p_term_code)
          AND (p_assessment_source IS NULL OR upper(btrim(p_assessment_source)) IN ('','ALL') OR a.assessment_source = upper(btrim(p_assessment_source)))
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
          AND (p_search IS NULL OR btrim(p_search) = '' OR a.title ILIKE '%' || btrim(p_search) || '%' OR a.assessment_code ILIKE '%' || btrim(p_search) || '%' OR a.subject_name ILIKE '%' || btrim(p_search) || '%')
        GROUP BY COALESCE(a.assigned_evaluator_name,'Unassigned')
    ) e;

    RETURN jsonb_build_object(
        'items', v_rows,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis,
        'charts', jsonb_build_object(
            'by_class', v_by_class,
            'by_subject', v_by_subject,
            'by_evaluator', v_by_evaluator
        )
    );
END;
$$;

-- 3. Consistent KPIs & Subject Summary in fn_ra_list_results (Charts removed on FE from Results & Reports)
CREATE OR REPLACE FUNCTION public.fn_ra_list_results(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT '2026-27',
    p_term_code TEXT DEFAULT 'TERM_1',
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL,
    p_subject_name TEXT DEFAULT NULL,
    p_result_status TEXT DEFAULT NULL,
    p_publication_filter TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'percentage',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_total INTEGER := 0;
    v_rows JSONB := '[]'::jsonb;
    v_kpis JSONB;
    v_subject_summary JSONB;
    v_reval_cnt INTEGER := 0;
BEGIN
    SELECT COUNT(*) INTO v_reval_cnt
    FROM public.ra_revaluation_requests rv
    WHERE rv.school_id = p_school_id
      AND (v_fy IS NULL OR rv.academic_year = v_fy)
      AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR rv.term_code = p_term_code)
      AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(rv.class_name) = lower(p_class_name))
      AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(rv.section_name) = lower(p_section_name) OR lower(rv.section_name) LIKE '%' || lower(p_section_name))
      AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(rv.subject_name) = lower(p_subject_name));

    WITH base AS (
        SELECT r.*,
               COALESCE(p.full_name,'Student') AS student_name,
               COALESCE(p.admission_number, 'ADM-' || upper(substr(r.student_id::TEXT,1,6))) AS admission_number,
               COALESCE(p.avatar_url,'') AS avatar_url
        FROM public.ra_student_results r
        JOIN public.profiles p ON p.id = r.student_id
        WHERE r.school_id = p_school_id
          AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE lower(sb ->> 'subject_name') = lower(p_subject_name)))
          AND (p_result_status IS NULL OR btrim(p_result_status) IN ('','ALL') OR r.result_status = upper(btrim(p_result_status)))
          AND (p_publication_filter IS NULL OR btrim(p_publication_filter) IN ('','ALL')
               OR (upper(btrim(p_publication_filter)) = 'PUBLISHED' AND r.is_published = TRUE)
               OR (upper(btrim(p_publication_filter)) = 'PENDING' AND r.is_published = FALSE)
               OR r.approval_status = upper(btrim(p_publication_filter)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR COALESCE(p.admission_number,'') ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT
        COUNT(*),
        jsonb_build_object(
            'total_students', COUNT(*),
            'results_generated', COUNT(*),
            'results_published', COUNT(*) FILTER (WHERE is_published = TRUE),
            'pending_results', COUNT(*) FILTER (WHERE is_published = FALSE),
            'pass_count', COUNT(*) FILTER (WHERE result_status IN ('PASS','DISTINCTION')),
            'fail_count', COUNT(*) FILTER (WHERE result_status = 'FAIL'),
            'distinction_count', COUNT(*) FILTER (WHERE result_status = 'DISTINCTION'),
            'pass_rate', CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE result_status IN ('PASS','DISTINCTION'))::NUMERIC / COUNT(*)) * 100.0, 1) ELSE 0 END,
            'fail_rate', CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE result_status = 'FAIL')::NUMERIC / COUNT(*)) * 100.0, 1) ELSE 0 END,
            'avg_percentage', COALESCE(ROUND(AVG(percentage), 1), 0),
            'highest_pct', COALESCE(MAX(percentage), 0),
            'lowest_pct', COALESCE(MIN(percentage), 0),
            'revaluation_requests', v_reval_cnt
        )
    INTO v_total, v_kpis
    FROM base;

    WITH base AS (
        SELECT r.*,
               COALESCE(p.full_name,'Student') AS student_name,
               COALESCE(p.admission_number, 'ADM-' || upper(substr(r.student_id::TEXT,1,6))) AS admission_number,
               COALESCE(p.avatar_url,'') AS avatar_url
        FROM public.ra_student_results r
        JOIN public.profiles p ON p.id = r.student_id
        WHERE r.school_id = p_school_id
          AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE lower(sb ->> 'subject_name') = lower(p_subject_name)))
          AND (p_result_status IS NULL OR btrim(p_result_status) IN ('','ALL') OR r.result_status = upper(btrim(p_result_status)))
          AND (p_publication_filter IS NULL OR btrim(p_publication_filter) IN ('','ALL')
               OR (upper(btrim(p_publication_filter)) = 'PUBLISHED' AND r.is_published = TRUE)
               OR (upper(btrim(p_publication_filter)) = 'PENDING' AND r.is_published = FALSE)
               OR r.approval_status = upper(btrim(p_publication_filter)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR COALESCE(p.admission_number,'') ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb), '[]'::jsonb) INTO v_rows
    FROM (
        SELECT id, student_id, student_name, admission_number, avatar_url, academic_year, term_code,
               class_name, section_name, total_max_marks, total_obtained_marks, percentage,
               grade, grade_point, cgpa, result_status, promotion_status, class_rank, section_rank,
               approval_status, is_published, is_locked, current_version_no, published_at,
               subject_breakdown, teacher_remarks
        FROM base
        ORDER BY
            CASE WHEN p_sort_by = 'student_name' AND p_sort_order = 'asc' THEN student_name END ASC,
            CASE WHEN p_sort_by = 'student_name' AND p_sort_order = 'desc' THEN student_name END DESC,
            CASE WHEN p_sort_by = 'percentage' AND p_sort_order = 'asc' THEN percentage END ASC,
            CASE WHEN p_sort_by = 'total_obtained_marks' AND p_sort_order = 'asc' THEN total_obtained_marks END ASC,
            CASE WHEN p_sort_by = 'total_obtained_marks' AND p_sort_order = 'desc' THEN total_obtained_marks END DESC,
            percentage DESC, student_name ASC
        LIMIT v_limit OFFSET v_offset
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'subject_name', subject_name,
        'avg_pct', avg_pct,
        'pass_rate', pass_rate,
        'total_students', total_students
    ) ORDER BY subject_name), '[]'::jsonb)
    INTO v_subject_summary
    FROM (
        SELECT sub ->> 'subject_name' AS subject_name,
               ROUND(AVG((sub ->> 'percentage')::NUMERIC), 1) AS avg_pct,
               ROUND((COUNT(*) FILTER (WHERE COALESCE((sub ->> 'is_pass')::BOOLEAN, TRUE))::NUMERIC / GREATEST(1, COUNT(*))) * 100.0, 1) AS pass_rate,
               COUNT(*) AS total_students
        FROM public.ra_student_results r, jsonb_array_elements(r.subject_breakdown) AS sub
        WHERE r.school_id = p_school_id
          AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(sub ->> 'subject_name') = lower(p_subject_name))
        GROUP BY sub ->> 'subject_name'
    ) s_agg;

    RETURN jsonb_build_object(
        'items', v_rows,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis,
        'subject_summary', v_subject_summary
    );
END;
$$;

-- 4. 100% Filter-Synchronized Analysis & Insights (No cross-class data leakage in charts)
CREATE OR REPLACE FUNCTION public.fn_ra_get_analytics_insights(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT '2026-27',
    p_term_code TEXT DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL,
    p_subject_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_kpis JSONB;
    v_subject_analysis JSONB;
    v_class_comparison JSONB;
    v_top_performers JSONB;
    v_at_risk JSONB;
    v_grade_dist JSONB;
    v_segmentation JSONB;
    v_term_trend JSONB;
    v_heatmap JSONB;
    v_recommendations JSONB;
BEGIN
    SELECT jsonb_build_object(
        'class_average', COALESCE(ROUND(AVG(percentage), 1), 0),
        'pass_rate', CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE result_status IN ('PASS','DISTINCTION'))::NUMERIC / COUNT(*)) * 100.0, 1) ELSE 0 END,
        'distinction_pct', CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE percentage >= 80)::NUMERIC / COUNT(*)) * 100.0, 1) ELSE 0 END,
        'total_students', COUNT(*),
        'at_risk_students', COUNT(*) FILTER (WHERE percentage < 60),
        'highest_marks', COALESCE(MAX(percentage), 0),
        'lowest_marks', COALESCE(MIN(percentage), 0),
        'target_average', 82.0
    )
    INTO v_kpis
    FROM public.ra_student_results r
    WHERE r.school_id = p_school_id
      AND (v_fy IS NULL OR r.academic_year = v_fy)
      AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR r.term_code = p_term_code)
      AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
      AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
      AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL')
           OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE lower(sb ->> 'subject_name') = lower(p_subject_name)));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'subject_name', subject_name,
        'avg_marks', avg_marks,
        'pass_rate', pass_rate,
        'high_achievers_pct', high_achievers_pct,
        'at_risk_count', at_risk_count,
        'student_count', student_count
    ) ORDER BY avg_marks DESC), '[]'::jsonb)
    INTO v_subject_analysis
    FROM (
        SELECT sub ->> 'subject_name' AS subject_name,
               ROUND(AVG((sub ->> 'percentage')::NUMERIC), 1) AS avg_marks,
               ROUND((COUNT(*) FILTER (WHERE (sub ->> 'percentage')::NUMERIC >= 40)::NUMERIC / GREATEST(1, COUNT(*))) * 100.0, 1) AS pass_rate,
               ROUND((COUNT(*) FILTER (WHERE (sub ->> 'percentage')::NUMERIC >= 80)::NUMERIC / GREATEST(1, COUNT(*))) * 100.0, 1) AS high_achievers_pct,
               COUNT(*) FILTER (WHERE (sub ->> 'percentage')::NUMERIC < 60) AS at_risk_count,
               COUNT(*) AS student_count
        FROM public.ra_student_results r, jsonb_array_elements(r.subject_breakdown) AS sub
        WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(sub ->> 'subject_name') = lower(p_subject_name))
        GROUP BY sub ->> 'subject_name'
    ) sa;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'class_name', class_name,
        'avg_pct', avg_pct,
        'pass_rate', pass_rate,
        'students', students
    ) ORDER BY class_name), '[]'::jsonb)
    INTO v_class_comparison
    FROM (
        SELECT r.class_name,
               ROUND(AVG(r.percentage), 1) AS avg_pct,
               ROUND((COUNT(*) FILTER (WHERE r.result_status IN ('PASS','DISTINCTION'))::NUMERIC / GREATEST(1, COUNT(*))) * 100.0, 1) AS pass_rate,
               COUNT(*) AS students
        FROM public.ra_student_results r
        WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE lower(sb ->> 'subject_name') = lower(p_subject_name)))
        GROUP BY r.class_name
    ) cc;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'student_id', r.student_id, 'student_name', p.full_name,
        'admission_number', COALESCE(p.admission_number,''), 'class_name', r.class_name,
        'percentage', r.percentage, 'grade', r.grade
    ) ORDER BY r.percentage DESC), '[]'::jsonb)
    INTO v_top_performers
    FROM (
        SELECT * FROM public.ra_student_results r
        WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE lower(sb ->> 'subject_name') = lower(p_subject_name)))
        ORDER BY r.percentage DESC LIMIT 5
    ) r JOIN public.profiles p ON p.id = r.student_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'student_id', r.student_id, 'student_name', p.full_name,
        'admission_number', COALESCE(p.admission_number,''), 'class_name', r.class_name,
        'percentage', r.percentage, 'grade', r.grade,
        'weak_subjects', COALESCE((
            SELECT string_agg(sub ->> 'subject_name', ', ')
            FROM jsonb_array_elements(r.subject_breakdown) sub
            WHERE (sub ->> 'percentage')::NUMERIC < 60
        ), r.class_name)
    ) ORDER BY r.percentage ASC), '[]'::jsonb)
    INTO v_at_risk
    FROM (
        SELECT * FROM public.ra_student_results r
        WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE lower(sb ->> 'subject_name') = lower(p_subject_name)))
          AND r.percentage < 60
        ORDER BY r.percentage ASC LIMIT 10
    ) r JOIN public.profiles p ON p.id = r.student_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('grade', grade, 'count', cnt) ORDER BY cnt DESC), '[]'::jsonb)
    INTO v_grade_dist
    FROM (
        SELECT r.grade, COUNT(*) AS cnt FROM public.ra_student_results r
        WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE lower(sb ->> 'subject_name') = lower(p_subject_name)))
        GROUP BY r.grade
    ) gd;

    SELECT jsonb_build_object(
        'high_performers', COUNT(*) FILTER (WHERE r.percentage >= 80),
        'developing', COUNT(*) FILTER (WHERE r.percentage >= 50 AND r.percentage < 80),
        'needs_support', COUNT(*) FILTER (WHERE r.percentage < 50),
        'total', COUNT(*)
    )
    INTO v_segmentation
    FROM public.ra_student_results r
    WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
      AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR r.term_code = p_term_code)
      AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
      AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
      AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL')
           OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE lower(sb ->> 'subject_name') = lower(p_subject_name)));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'term_code', term_code, 'avg_pct', avg_pct, 'students', students
    ) ORDER BY term_code), '[]'::jsonb)
    INTO v_term_trend
    FROM (
        SELECT r.term_code, ROUND(AVG(r.percentage), 1) AS avg_pct, COUNT(*) AS students
        FROM public.ra_student_results r
        WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(r.section_name) = lower(p_section_name) OR lower(r.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE lower(sb ->> 'subject_name') = lower(p_subject_name)))
        GROUP BY r.term_code
    ) tt;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'assessment_type', assessment_type,
        'subject_name', subject_name,
        'avg_pct', avg_pct,
        'band', CASE WHEN avg_pct >= 80 THEN 'STRONG' WHEN avg_pct >= 60 THEN 'MODERATE' ELSE 'NEEDS_SUPPORT' END
    )), '[]'::jsonb)
    INTO v_heatmap
    FROM (
        SELECT a.assessment_type_code AS assessment_type,
               a.subject_name,
               ROUND(AVG(sm.percentage), 1) AS avg_pct
        FROM public.ra_assessments a
        JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.attendance_status = 'PRESENT' AND sm.percentage IS NOT NULL
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR a.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
        GROUP BY a.assessment_type_code, a.subject_name
    ) hm;

    v_recommendations := jsonb_build_array(
        format('Evaluated %s student result profiles with %s%% pass rate.', COALESCE((v_kpis ->> 'total_students'),'0'), COALESCE((v_kpis ->> 'pass_rate'),'0')),
        format('%s students scored below 60%% threshold and are eligible for targeted Remedial / Improvement sessions.', COALESCE((v_kpis ->> 'at_risk_students'),'0')),
        'Monitor subject-wise assessment weightages and moderate outliers exceeding 10% class variance.'
    );

    RETURN jsonb_build_object(
        'kpis', v_kpis,
        'subject_analysis', v_subject_analysis,
        'class_comparison', v_class_comparison,
        'top_performers', v_top_performers,
        'at_risk_students', v_at_risk,
        'grade_distribution', v_grade_dist,
        'segmentation', v_segmentation,
        'term_trend', v_term_trend,
        'heatmap', v_heatmap,
        'recommendations', v_recommendations
    );
END;
$$;

-- 5. Moderation Queue with Server-Side Pagination + Sorting + Exact KPI Filter Matching
DROP FUNCTION IF EXISTS public.fn_ra_list_moderation_queue(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT);
CREATE OR REPLACE FUNCTION public.fn_ra_list_moderation_queue(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT NULL,
    p_term_code TEXT DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL,
    p_subject_name TEXT DEFAULT NULL,
    p_status_filter TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'updated_at',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_total INTEGER := 0;
    v_queue JSONB := '[]'::jsonb;
    v_kpis JSONB;
    v_workflow JSONB;
    v_sort_col TEXT;
    v_sort_dir TEXT := CASE WHEN lower(COALESCE(p_sort_order,'desc')) = 'asc' THEN 'ASC' ELSE 'DESC' END;
    v_sql TEXT;
BEGIN
    v_sort_col := CASE lower(COALESCE(p_sort_by,'updated_at'))
        WHEN 'title' THEN 'a.title'
        WHEN 'class_name' THEN 'a.class_name'
        WHEN 'moderation_status' THEN 'a.moderation_status'
        WHEN 'evaluator_name' THEN 'COALESCE(a.assigned_evaluator_name, ''Unassigned'')'
        ELSE 'a.updated_at'
    END;

    SELECT jsonb_build_object(
        'total_assessments', COUNT(*),
        'pending_moderation', COUNT(*) FILTER (WHERE a.moderation_status = 'PENDING'),
        'in_review', COUNT(*) FILTER (WHERE a.moderation_status = 'IN_REVIEW'),
        'approved', COUNT(*) FILTER (WHERE a.moderation_status = 'APPROVED'),
        'returned', COUNT(*) FILTER (WHERE a.moderation_status = 'RETURNED'),
        'rejected', COUNT(*) FILTER (WHERE a.moderation_status = 'REJECTED'),
        'ready_to_publish', COUNT(*) FILTER (WHERE a.moderation_status = 'APPROVED' AND a.evaluation_status = 'APPROVED')
    )
    INTO v_kpis
    FROM public.ra_assessments a
    WHERE a.school_id = p_school_id AND a.is_archived = FALSE
      AND (v_fy IS NULL OR a.academic_year = v_fy)
      AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR a.term_code = p_term_code)
      AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
      AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
      AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
      AND (p_search IS NULL OR btrim(p_search) = '' OR a.title ILIKE '%' || btrim(p_search) || '%' OR a.subject_name ILIKE '%' || btrim(p_search) || '%');

    SELECT COUNT(*)
    INTO v_total
    FROM public.ra_assessments a
    WHERE a.school_id = p_school_id AND a.is_archived = FALSE
      AND (v_fy IS NULL OR a.academic_year = v_fy)
      AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR a.term_code = p_term_code)
      AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
      AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
      AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
      AND (p_status_filter IS NULL OR btrim(p_status_filter) IN ('','ALL') OR a.moderation_status = upper(btrim(p_status_filter)))
      AND (p_search IS NULL OR btrim(p_search) = '' OR a.title ILIKE '%' || btrim(p_search) || '%' OR a.subject_name ILIKE '%' || btrim(p_search) || '%');

    v_sql := format($q$
        SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb), '[]'::jsonb)
        FROM (
            SELECT a.id, a.title, a.assessment_code, a.assessment_type_code,
                   a.class_name, a.section_name, a.subject_name, a.max_marks, a.passing_marks,
                   a.assigned_evaluator_id, COALESCE(a.assigned_evaluator_name,'Unassigned') AS evaluator_name,
                   a.evaluation_status, a.moderation_status, a.is_locked, a.updated_at,
                   (SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> 'PENDING') AS evaluated_count,
                   GREATEST(
                       (SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id),
                       (SELECT COUNT(*) FROM public.student_class_assignments sca JOIN public.academic_classes ac ON ac.id = sca.class_id WHERE sca.school_id = a.school_id AND lower(ac.name) = lower(a.class_name))
                   ) AS total_students,
                   COALESCE((SELECT ROUND(AVG(sm.final_marks), 1) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.attendance_status = 'PRESENT'), 0) AS class_avg,
                   COALESCE((SELECT jsonb_agg(jsonb_build_object('action', aa.action, 'actor', aa.actor_name, 'remarks', aa.remarks, 'created_at', aa.created_at) ORDER BY aa.created_at DESC)
                             FROM public.ra_approval_actions aa WHERE aa.entity_id = a.id), '[]'::jsonb) AS history
            FROM public.ra_assessments a
            WHERE a.school_id = $1 AND a.is_archived = FALSE
              AND ($2 IS NULL OR a.academic_year = $2)
              AND ($3 IS NULL OR btrim($3) IN ('','ALL') OR a.term_code = $3)
              AND ($4 IS NULL OR btrim($4) IN ('','All Classes','ALL') OR lower(a.class_name) = lower($4))
              AND ($5 IS NULL OR btrim($5) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower($5)) OR lower(a.section_name) LIKE '%%' || lower($5))
              AND ($6 IS NULL OR btrim($6) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower($6))
              AND ($7 IS NULL OR btrim($7) IN ('','ALL') OR a.moderation_status = upper(btrim($7)))
              AND ($8 IS NULL OR btrim($8) = '' OR a.title ILIKE '%%' || btrim($8) || '%%' OR a.subject_name ILIKE '%%' || btrim($8) || '%%')
            ORDER BY %s %s, a.created_at DESC
            LIMIT $9 OFFSET $10
        ) t
    $q$, v_sort_col, v_sort_dir);

    EXECUTE v_sql INTO v_queue USING
        p_school_id, v_fy, p_term_code, p_class_name, p_section_name, p_subject_name, p_status_filter, p_search, v_limit, v_offset;

    SELECT stages_json INTO v_workflow
    FROM public.ra_moderation_workflows
    WHERE school_id = p_school_id AND is_active = TRUE
    ORDER BY is_default DESC, updated_at DESC LIMIT 1;

    RETURN jsonb_build_object(
        'items', v_queue,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis,
        'workflow_stages', COALESCE(v_workflow, '[]'::jsonb)
    );
END;
$$;

-- 6. Paginated Publication Batches
DROP FUNCTION IF EXISTS public.fn_ra_list_publication_batches(UUID, TEXT);
CREATE OR REPLACE FUNCTION public.fn_ra_list_publication_batches(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT NULL,
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_total INTEGER := 0;
    v_items JSONB := '[]'::jsonb;
    v_kpis JSONB;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.ra_publication_batches b
    WHERE b.school_id = p_school_id AND (v_fy IS NULL OR b.academic_year = v_fy);

    SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb), '[]'::jsonb) INTO v_items
    FROM (
        SELECT * FROM public.ra_publication_batches b
        WHERE b.school_id = p_school_id AND (v_fy IS NULL OR b.academic_year = v_fy)
        ORDER BY b.created_at DESC
        LIMIT v_limit OFFSET v_offset
    ) t;

    SELECT jsonb_build_object(
        'approved_results', (SELECT COUNT(*) FROM public.ra_student_results WHERE school_id = p_school_id AND (v_fy IS NULL OR academic_year = v_fy) AND approval_status = 'APPROVED'),
        'pending_publication', (SELECT COUNT(*) FROM public.ra_student_results WHERE school_id = p_school_id AND (v_fy IS NULL OR academic_year = v_fy) AND is_published = FALSE),
        'scheduled_publications', COUNT(*) FILTER (WHERE status = 'SCHEDULED'),
        'published_batches', COUNT(*) FILTER (WHERE status = 'PUBLISHED'),
        'failed_publications', COUNT(*) FILTER (WHERE status = 'FAILED'),
        'revised_results', (SELECT COUNT(*) FROM public.ra_student_results WHERE school_id = p_school_id AND (v_fy IS NULL OR academic_year = v_fy) AND approval_status = 'REVISED')
    )
    INTO v_kpis
    FROM public.ra_publication_batches WHERE school_id = p_school_id AND (v_fy IS NULL OR academic_year = v_fy);

    RETURN jsonb_build_object(
        'items', v_items,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis
    );
END;
$$;

-- 7. Filter-Consistent Revaluation Requests + Donuts + KPIs + Section Filter + Sorting
DROP FUNCTION IF EXISTS public.fn_ra_list_revaluation_requests(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER);
CREATE OR REPLACE FUNCTION public.fn_ra_list_revaluation_requests(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT NULL,
    p_term_code TEXT DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL,
    p_subject_name TEXT DEFAULT NULL,
    p_request_type TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'submitted_at',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_total INTEGER := 0;
    v_items JSONB := '[]'::jsonb;
    v_kpis JSONB;
    v_by_type JSONB;
    v_by_status JSONB;
    v_sort_col TEXT;
    v_sort_dir TEXT := CASE WHEN lower(COALESCE(p_sort_order,'desc')) = 'asc' THEN 'ASC' ELSE 'DESC' END;
    v_sql TEXT;
BEGIN
    v_sort_col := CASE lower(COALESCE(p_sort_by,'submitted_at'))
        WHEN 'request_no' THEN 'rv.request_no'
        WHEN 'student_name' THEN 'p.full_name'
        WHEN 'subject_name' THEN 'rv.subject_name'
        WHEN 'request_type' THEN 'rv.request_type'
        WHEN 'original_marks' THEN 'rv.original_marks'
        WHEN 'status' THEN 'rv.status'
        ELSE 'rv.submitted_at'
    END;

    -- Scope CTE without status pill so KPIs & Donuts always reflect active context filters accurately
    WITH scoped AS (
        SELECT rv.*,
               p.full_name AS student_name
        FROM public.ra_revaluation_requests rv
        JOIN public.profiles p ON p.id = rv.student_id
        WHERE rv.school_id = p_school_id
          AND (v_fy IS NULL OR rv.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR rv.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(rv.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL')
               OR lower(rv.section_name) = lower(p_section_name) OR lower(rv.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(rv.subject_name) = lower(p_subject_name))
          AND (p_request_type IS NULL OR btrim(p_request_type) IN ('','ALL') OR rv.request_type = upper(btrim(p_request_type)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR rv.request_no ILIKE '%' || btrim(p_search) || '%' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR rv.subject_name ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT jsonb_build_object(
        'total_requests', COUNT(*),
        'approved', COUNT(*) FILTER (WHERE status = 'APPROVED'),
        'under_review', COUNT(*) FILTER (WHERE status IN ('SUBMITTED','UNDER_REVIEW','ESCALATED')),
        'rejected', COUNT(*) FILTER (WHERE status = 'REJECTED'),
        'returned', COUNT(*) FILTER (WHERE status = 'RETURNED'),
        'awaiting_payment', COUNT(*) FILTER (WHERE payment_status = 'PENDING'),
        'marks_updated', COUNT(*) FILTER (WHERE status = 'APPROVED' AND revised_marks IS NOT NULL AND revised_marks <> original_marks),
        'avg_resolution_days', COALESCE(ROUND(AVG(EXTRACT(EPOCH FROM (COALESCE(approved_at, reviewed_at, now()) - submitted_at)) / 86400.0) FILTER (WHERE status IN ('APPROVED','REJECTED')), 1), 0)
    )
    INTO v_kpis
    FROM scoped;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', request_type, 'count', cnt)), '[]'::jsonb)
    INTO v_by_type
    FROM (
        SELECT rv.request_type, COUNT(*) AS cnt
        FROM public.ra_revaluation_requests rv
        JOIN public.profiles p ON p.id = rv.student_id
        WHERE rv.school_id = p_school_id
          AND (v_fy IS NULL OR rv.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR rv.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(rv.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL')
               OR lower(rv.section_name) = lower(p_section_name) OR lower(rv.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(rv.subject_name) = lower(p_subject_name))
          AND (p_search IS NULL OR btrim(p_search) = '' OR rv.request_no ILIKE '%' || btrim(p_search) || '%' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR rv.subject_name ILIKE '%' || btrim(p_search) || '%')
        GROUP BY rv.request_type
    ) bt;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', status, 'count', cnt)), '[]'::jsonb)
    INTO v_by_status
    FROM (
        SELECT rv.status, COUNT(*) AS cnt
        FROM public.ra_revaluation_requests rv
        JOIN public.profiles p ON p.id = rv.student_id
        WHERE rv.school_id = p_school_id
          AND (v_fy IS NULL OR rv.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR rv.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(rv.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL')
               OR lower(rv.section_name) = lower(p_section_name) OR lower(rv.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(rv.subject_name) = lower(p_subject_name))
          AND (p_search IS NULL OR btrim(p_search) = '' OR rv.request_no ILIKE '%' || btrim(p_search) || '%' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR rv.subject_name ILIKE '%' || btrim(p_search) || '%')
        GROUP BY rv.status
    ) bs;

    SELECT COUNT(*) INTO v_total
    FROM public.ra_revaluation_requests rv
    JOIN public.profiles p ON p.id = rv.student_id
    WHERE rv.school_id = p_school_id
      AND (v_fy IS NULL OR rv.academic_year = v_fy)
      AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR rv.term_code = p_term_code)
      AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(rv.class_name) = lower(p_class_name))
      AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL')
           OR lower(rv.section_name) = lower(p_section_name) OR lower(rv.section_name) LIKE '%' || lower(p_section_name))
      AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(rv.subject_name) = lower(p_subject_name))
      AND (p_request_type IS NULL OR btrim(p_request_type) IN ('','ALL') OR rv.request_type = upper(btrim(p_request_type)))
      AND (p_status IS NULL OR btrim(p_status) IN ('','ALL') OR (
          CASE WHEN upper(btrim(p_status)) = 'UNDER_REVIEW' THEN rv.status IN ('SUBMITTED','UNDER_REVIEW','ESCALATED')
               ELSE rv.status = upper(btrim(p_status)) END
      ))
      AND (p_search IS NULL OR btrim(p_search) = '' OR rv.request_no ILIKE '%' || btrim(p_search) || '%' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR rv.subject_name ILIKE '%' || btrim(p_search) || '%');

    v_sql := format($q$
        SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb), '[]'::jsonb)
        FROM (
            SELECT rv.*,
                   p.full_name AS student_name,
                   COALESCE(p.admission_number, 'ADM-' || upper(substr(rv.student_id::TEXT,1,6))) AS admission_number,
                   COALESCE(p.avatar_url,'') AS avatar_url,
                   COALESCE(inv.invoice_number,'') AS invoice_number,
                   COALESCE(inv.status::TEXT, rv.payment_status) AS fee_status
            FROM public.ra_revaluation_requests rv
            JOIN public.profiles p ON p.id = rv.student_id
            LEFT JOIN public.student_fee_invoices inv ON inv.id = rv.fee_invoice_id
            WHERE rv.school_id = $1
              AND ($2 IS NULL OR rv.academic_year = $2)
              AND ($3 IS NULL OR btrim($3) IN ('','ALL') OR rv.term_code = $3)
              AND ($4 IS NULL OR btrim($4) IN ('','All Classes','ALL') OR lower(rv.class_name) = lower($4))
              AND ($5 IS NULL OR btrim($5) IN ('','All','ALL')
                   OR lower(rv.section_name) = lower($5) OR lower(rv.section_name) LIKE '%%' || lower($5))
              AND ($6 IS NULL OR btrim($6) IN ('','All Subjects','ALL') OR lower(rv.subject_name) = lower($6))
              AND ($7 IS NULL OR btrim($7) IN ('','ALL') OR rv.request_type = upper(btrim($7)))
              AND ($8 IS NULL OR btrim($8) IN ('','ALL') OR (
                  CASE WHEN upper(btrim($8)) = 'UNDER_REVIEW' THEN rv.status IN ('SUBMITTED','UNDER_REVIEW','ESCALATED')
                       ELSE rv.status = upper(btrim($8)) END
              ))
              AND ($9 IS NULL OR btrim($9) = '' OR rv.request_no ILIKE '%%' || btrim($9) || '%%' OR p.full_name ILIKE '%%' || btrim($9) || '%%' OR rv.subject_name ILIKE '%%' || btrim($9) || '%%')
            ORDER BY %s %s, rv.id DESC
            LIMIT $10 OFFSET $11
        ) t
    $q$, v_sort_col, v_sort_dir);

    EXECUTE v_sql INTO v_items USING
        p_school_id, v_fy, p_term_code, p_class_name, p_section_name, p_subject_name,
        p_request_type, p_status, p_search, v_limit, v_offset;

    RETURN jsonb_build_object(
        'items', v_items,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis,
        'by_type', v_by_type,
        'by_status', v_by_status
    );
END;
$$;
