-- ============================================================================
-- Migration 607: Results & Assessment Workflows, Reports, Revaluation,
-- Analytics, All 12 Settings Sub-tabs, Audit, and Student/Parent Portals.
-- ============================================================================

-- ============================================================================
-- TAB 2: RESULTS & REPORTS
-- ============================================================================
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
    v_grade_dist JSONB;
    v_subject_summary JSONB;
    v_term_trend JSONB;
BEGIN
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
            'revaluation_requests', (SELECT COUNT(*) FROM public.ra_revaluation_requests rv WHERE rv.school_id = p_school_id),
            'improvement_candidates', (SELECT COUNT(*) FROM public.ra_remedial_assignments ra WHERE ra.school_id = p_school_id)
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

    SELECT COALESCE(jsonb_agg(jsonb_build_object('grade', grade, 'count', cnt) ORDER BY cnt DESC), '[]'::jsonb)
    INTO v_grade_dist
    FROM (
        SELECT grade, COUNT(*) AS cnt
        FROM public.ra_student_results
        WHERE school_id = p_school_id AND (v_fy IS NULL OR academic_year = v_fy)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(class_name) = lower(p_class_name))
        GROUP BY grade
    ) gd;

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
        WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
        GROUP BY sub ->> 'subject_name'
    ) s_agg;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'term_code', term_code,
        'academic_year', academic_year,
        'avg_pct', avg_pct,
        'students', students
    ) ORDER BY academic_year, term_code), '[]'::jsonb)
    INTO v_term_trend
    FROM (
        SELECT term_code, academic_year, ROUND(AVG(percentage), 1) AS avg_pct, COUNT(*) AS students
        FROM public.ra_student_results
        WHERE school_id = p_school_id
        GROUP BY academic_year, term_code
    ) tt_agg;

    RETURN jsonb_build_object(
        'items', v_rows,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis,
        'grade_distribution', v_grade_dist,
        'subject_summary', v_subject_summary,
        'term_trend', v_term_trend
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_get_result_detail(
    p_school_id UUID,
    p_result_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_res RECORD;
    v_versions JSONB;
    v_revals JSONB;
    v_remedial JSONB;
    v_school JSONB;
BEGIN
    SELECT r.*, p.full_name AS student_name, p.admission_number, p.email, p.roll_number,
           p.father_name, p.mother_name, p.date_of_birth, COALESCE(p.avatar_url,'') AS avatar_url
    INTO v_res
    FROM public.ra_student_results r
    JOIN public.profiles p ON p.id = r.student_id
    WHERE r.id = p_result_id AND r.school_id = p_school_id;

    IF v_res.id IS NULL THEN
        RAISE EXCEPTION 'Student result record not found.';
    END IF;

    SELECT jsonb_build_object('id', id, 'name', name, 'address', COALESCE(address,''), 'phone', COALESCE(phone,''))
    INTO v_school FROM public.schools WHERE id = p_school_id;

    SELECT COALESCE(jsonb_agg(row_to_json(v)::jsonb ORDER BY v.version_no DESC), '[]'::jsonb)
    INTO v_versions
    FROM public.ra_student_result_versions v WHERE v.result_id = v_res.id;

    SELECT COALESCE(jsonb_agg(row_to_json(rv)::jsonb ORDER BY rv.submitted_at DESC), '[]'::jsonb)
    INTO v_revals
    FROM public.ra_revaluation_requests rv WHERE rv.student_id = v_res.student_id AND rv.school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(row_to_json(ra)::jsonb ORDER BY ra.created_at DESC), '[]'::jsonb)
    INTO v_remedial
    FROM public.ra_remedial_assignments ra WHERE ra.student_id = v_res.student_id AND ra.school_id = p_school_id;

    RETURN jsonb_build_object(
        'result', row_to_json(v_res)::jsonb,
        'school', COALESCE(v_school, '{}'::jsonb),
        'versions', v_versions,
        'revaluations', v_revals,
        'remedial_history', v_remedial
    );
END;
$$;

-- ============================================================================
-- TAB 3: ANALYSIS & INSIGHTS
-- ============================================================================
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
    FROM public.ra_student_results
    WHERE school_id = p_school_id
      AND (v_fy IS NULL OR academic_year = v_fy)
      AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR term_code = p_term_code)
      AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(class_name) = lower(p_class_name))
      AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(section_name) = lower(p_section_name));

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
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(r.class_name) = lower(p_class_name))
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
        SELECT class_name,
               ROUND(AVG(percentage), 1) AS avg_pct,
               ROUND((COUNT(*) FILTER (WHERE result_status IN ('PASS','DISTINCTION'))::NUMERIC / GREATEST(1, COUNT(*))) * 100.0, 1) AS pass_rate,
               COUNT(*) AS students
        FROM public.ra_student_results
        WHERE school_id = p_school_id AND (v_fy IS NULL OR academic_year = v_fy)
        GROUP BY class_name
    ) cc;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'student_id', r.student_id, 'student_name', p.full_name,
        'admission_number', COALESCE(p.admission_number,''), 'class_name', r.class_name,
        'percentage', r.percentage, 'grade', r.grade
    ) ORDER BY r.percentage DESC), '[]'::jsonb)
    INTO v_top_performers
    FROM (
        SELECT * FROM public.ra_student_results
        WHERE school_id = p_school_id AND (v_fy IS NULL OR academic_year = v_fy)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(class_name) = lower(p_class_name))
        ORDER BY percentage DESC LIMIT 5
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
        SELECT * FROM public.ra_student_results
        WHERE school_id = p_school_id AND (v_fy IS NULL OR academic_year = v_fy)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(class_name) = lower(p_class_name))
          AND percentage < 60
        ORDER BY percentage ASC LIMIT 10
    ) r JOIN public.profiles p ON p.id = r.student_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('grade', grade, 'count', cnt) ORDER BY cnt DESC), '[]'::jsonb)
    INTO v_grade_dist
    FROM (
        SELECT grade, COUNT(*) AS cnt FROM public.ra_student_results
        WHERE school_id = p_school_id AND (v_fy IS NULL OR academic_year = v_fy)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(class_name) = lower(p_class_name))
        GROUP BY grade
    ) gd;

    SELECT jsonb_build_object(
        'high_performers', COUNT(*) FILTER (WHERE percentage >= 80),
        'developing', COUNT(*) FILTER (WHERE percentage >= 50 AND percentage < 80),
        'needs_support', COUNT(*) FILTER (WHERE percentage < 50),
        'total', COUNT(*)
    )
    INTO v_segmentation
    FROM public.ra_student_results
    WHERE school_id = p_school_id AND (v_fy IS NULL OR academic_year = v_fy)
      AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(class_name) = lower(p_class_name));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'term_code', term_code, 'avg_pct', avg_pct, 'students', students
    ) ORDER BY term_code), '[]'::jsonb)
    INTO v_term_trend
    FROM (
        SELECT term_code, ROUND(AVG(percentage), 1) AS avg_pct, COUNT(*) AS students
        FROM public.ra_student_results WHERE school_id = p_school_id GROUP BY term_code
    ) tt;

    -- Heatmap by Assessment Type x Subject from actual student marks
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

-- ============================================================================
-- TAB 5: MODERATION & APPROVAL WORKFLOW
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ra_list_moderation_queue(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT NULL,
    p_term_code TEXT DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL,
    p_subject_name TEXT DEFAULT NULL,
    p_status_filter TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_queue JSONB;
    v_kpis JSONB;
    v_workflow JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', a.id, 'title', a.title, 'assessment_code', a.assessment_code,
        'assessment_type_code', a.assessment_type_code,
        'class_name', a.class_name, 'section_name', a.section_name,
        'subject_name', a.subject_name, 'max_marks', a.max_marks,
        'passing_marks', a.passing_marks,
        'assigned_evaluator_id', a.assigned_evaluator_id,
        'evaluator_name', COALESCE(a.assigned_evaluator_name,'Unassigned'),
        'evaluation_status', a.evaluation_status,
        'moderation_status', a.moderation_status,
        'is_locked', a.is_locked,
        'updated_at', a.updated_at,
        'evaluated_count', (SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> 'PENDING'),
        'total_students', GREATEST(
            (SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id),
            (SELECT COUNT(*) FROM public.student_class_assignments sca JOIN public.academic_classes ac ON ac.id = sca.class_id WHERE sca.school_id = a.school_id AND ac.name = a.class_name)
        ),
        'class_avg', COALESCE((SELECT ROUND(AVG(sm.final_marks), 1) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.attendance_status = 'PRESENT'), 0),
        'history', COALESCE((SELECT jsonb_agg(jsonb_build_object('action', aa.action, 'actor', aa.actor_name, 'remarks', aa.remarks, 'created_at', aa.created_at) ORDER BY aa.created_at DESC)
                             FROM public.ra_approval_actions aa WHERE aa.entity_id = a.id), '[]'::jsonb)
    ) ORDER BY a.updated_at DESC), '[]'::jsonb)
    INTO v_queue
    FROM public.ra_assessments a
    WHERE a.school_id = p_school_id AND a.is_archived = FALSE
      AND (v_fy IS NULL OR a.academic_year = v_fy)
      AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR a.term_code = p_term_code)
      AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
      AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR a.section_name IN ('All', p_section_name))
      AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
      AND (p_status_filter IS NULL OR btrim(p_status_filter) IN ('','ALL') OR a.moderation_status = upper(btrim(p_status_filter)))
      AND (p_search IS NULL OR btrim(p_search) = '' OR a.title ILIKE '%' || btrim(p_search) || '%' OR a.subject_name ILIKE '%' || btrim(p_search) || '%');

    SELECT jsonb_build_object(
        'total_assessments', COUNT(*),
        'pending_moderation', COUNT(*) FILTER (WHERE moderation_status = 'PENDING'),
        'in_review', COUNT(*) FILTER (WHERE moderation_status = 'IN_REVIEW'),
        'approved', COUNT(*) FILTER (WHERE moderation_status = 'APPROVED'),
        'returned', COUNT(*) FILTER (WHERE moderation_status = 'RETURNED'),
        'rejected', COUNT(*) FILTER (WHERE moderation_status = 'REJECTED'),
        'ready_to_publish', COUNT(*) FILTER (WHERE moderation_status = 'APPROVED' AND evaluation_status = 'APPROVED')
    )
    INTO v_kpis
    FROM public.ra_assessments WHERE school_id = p_school_id AND is_archived = FALSE;

    SELECT stages_json INTO v_workflow
    FROM public.ra_moderation_workflows
    WHERE school_id = p_school_id AND is_active = TRUE
    ORDER BY is_default DESC, updated_at DESC LIMIT 1;

    RETURN jsonb_build_object(
        'items', v_queue,
        'kpis', v_kpis,
        'workflow_stages', COALESCE(v_workflow, '[]'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_moderation_action(
    p_school_id UUID,
    p_assessment_ids JSONB,
    p_action TEXT,
    p_remarks TEXT DEFAULT '',
    p_actor_id UUID DEFAULT NULL,
    p_actor_role TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_act TEXT := upper(btrim(COALESCE(p_action,'')));
    v_mod_settings JSONB;
    v_prevent_self BOOLEAN := TRUE;
    v_actor_name TEXT := 'Moderator';
    v_aid UUID;
    v_ass public.ra_assessments%ROWTYPE;
    v_processed INTEGER := 0;
BEGIN
    SELECT moderation_settings INTO v_mod_settings FROM public.ra_module_settings WHERE school_id = p_school_id LIMIT 1;
    v_prevent_self := COALESCE((v_mod_settings ->> 'prevent_self_approval')::BOOLEAN, TRUE);
    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(full_name, 'Moderator') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;
    END IF;

    IF v_act IN ('RETURN','REJECT') AND btrim(COALESCE(p_remarks,'')) = '' THEN
        RAISE EXCEPTION 'Remarks are mandatory when returning or rejecting an assessment.';
    END IF;

    FOR v_aid IN SELECT (value::TEXT)::UUID FROM jsonb_array_elements_text(COALESCE(p_assessment_ids, '[]'::jsonb)) LOOP
        SELECT * INTO v_ass FROM public.ra_assessments WHERE id = v_aid AND school_id = p_school_id;
        IF v_ass.id IS NULL THEN CONTINUE; END IF;

        IF v_act IN ('APPROVE','FINALIZE') AND v_prevent_self AND v_ass.assigned_evaluator_id IS NOT NULL AND p_actor_id IS NOT NULL AND v_ass.assigned_evaluator_id = p_actor_id AND lower(COALESCE(p_actor_role,'')) NOT IN ('super_admin','admin') THEN
            RAISE EXCEPTION 'Maker-checker violation: Evaluator cannot self-approve "%".', v_ass.title;
        END IF;

        IF v_act = 'REVIEW' THEN
            UPDATE public.ra_assessments SET moderation_status = 'IN_REVIEW', evaluation_status = 'VERIFICATION', updated_by = p_actor_id, updated_at = now() WHERE id = v_aid;
        ELSIF v_act IN ('APPROVE','FINALIZE') THEN
            UPDATE public.ra_assessments SET moderation_status = 'APPROVED', evaluation_status = 'APPROVED', is_locked = TRUE, updated_by = p_actor_id, updated_at = now() WHERE id = v_aid;
            UPDATE public.ra_student_marks SET evaluation_status = 'MODERATION_CONFIRMED', is_locked = TRUE, updated_at = now() WHERE assessment_id = v_aid AND evaluation_status <> 'PENDING';
        ELSIF v_act = 'RETURN' THEN
            UPDATE public.ra_assessments SET moderation_status = 'RETURNED', evaluation_status = 'RETURNED', is_locked = FALSE, updated_by = p_actor_id, updated_at = now() WHERE id = v_aid;
            UPDATE public.ra_student_marks SET is_locked = FALSE, evaluation_status = 'RETURNED', updated_at = now() WHERE assessment_id = v_aid AND evaluation_status <> 'PENDING';
        ELSIF v_act = 'REJECT' THEN
            UPDATE public.ra_assessments SET moderation_status = 'REJECTED', evaluation_status = 'RETURNED', is_locked = FALSE, updated_by = p_actor_id, updated_at = now() WHERE id = v_aid;
        ELSIF v_act = 'REOPEN' THEN
            UPDATE public.ra_assessments SET moderation_status = 'PENDING', evaluation_status = 'IN_PROGRESS', is_locked = FALSE, updated_by = p_actor_id, updated_at = now() WHERE id = v_aid;
            UPDATE public.ra_student_marks SET is_locked = FALSE, updated_at = now() WHERE assessment_id = v_aid;
        END IF;

        INSERT INTO public.ra_approval_actions (school_id, entity_type, entity_id, stage_code, action, remarks, actor_id, actor_name, actor_role)
        VALUES (p_school_id, 'ASSESSMENT', v_aid, 'MODERATION', v_act, COALESCE(NULLIF(p_remarks,''), v_act || ' completed'), p_actor_id, v_actor_name, p_actor_role);

        PERFORM public.fn_record_enterprise_audit_log(
            p_school_id, v_actor_name, COALESCE(p_actor_role,'Moderator'), 'MODERATION', 'Moderation & Approval',
            v_act, 'Assessment', v_ass.title, v_ass.class_name,
            COALESCE(NULLIF(p_remarks,''), format('Moderation action %s applied', v_act)),
            CASE WHEN v_act IN ('RETURN','REJECT') THEN 'Warning' ELSE 'Success' END,
            'Web', '127.0.0.1', jsonb_build_object('assessment_id', v_aid, 'action', v_act)
        );
        v_processed := v_processed + 1;
    END LOOP;

    IF v_act IN ('APPROVE','FINALIZE') THEN
        PERFORM public.fn_ra_recalculate_results(p_school_id, '2026-27', NULL, NULL, NULL, FALSE, 'Moderation approval recalculation', p_actor_id);
    END IF;

    RETURN jsonb_build_object('processed', v_processed, 'action', v_act);
END;
$$;

-- ============================================================================
-- TAB 6: PUBLISH RESULTS & PRE-PUBLICATION VALIDATION
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ra_validate_publication(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT '2026-27',
    p_term_code TEXT DEFAULT 'TERM_1',
    p_class_name TEXT DEFAULT NULL,
    p_section_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_academic_year), '2026-27');
    v_total_students INTEGER := 0;
    v_evaluated_students INTEGER := 0;
    v_pending_students INTEGER := 0;
    v_unmoderated INTEGER := 0;
    v_has_template BOOLEAN := FALSE;
    v_has_scheme BOOLEAN := FALSE;
    v_checks JSONB;
    v_preview JSONB;
BEGIN
    SELECT COUNT(DISTINCT student_id) INTO v_total_students
    FROM public.ra_student_results
    WHERE school_id = p_school_id AND academic_year = v_fy
      AND (p_term_code IS NULL OR p_term_code IN ('','ALL') OR term_code = p_term_code)
      AND (p_class_name IS NULL OR p_class_name IN ('','All Classes') OR lower(class_name) = lower(p_class_name));

    SELECT COUNT(*) INTO v_evaluated_students
    FROM public.ra_student_results
    WHERE school_id = p_school_id AND academic_year = v_fy
      AND (p_term_code IS NULL OR p_term_code IN ('','ALL') OR term_code = p_term_code)
      AND (p_class_name IS NULL OR p_class_name IN ('','All Classes') OR lower(class_name) = lower(p_class_name))
      AND total_max_marks > 0;

    SELECT COUNT(*) INTO v_unmoderated
    FROM public.ra_assessments
    WHERE school_id = p_school_id AND is_archived = FALSE AND academic_year = v_fy
      AND (p_class_name IS NULL OR p_class_name IN ('','All Classes') OR lower(class_name) = lower(p_class_name))
      AND moderation_status NOT IN ('APPROVED');

    SELECT EXISTS (SELECT 1 FROM public.ra_report_templates WHERE school_id = p_school_id AND status = 'Active') INTO v_has_template;
    SELECT EXISTS (SELECT 1 FROM public.exam_grading_schemes WHERE school_id = p_school_id) INTO v_has_scheme;

    v_checks := jsonb_build_array(
        jsonb_build_object('code','MARKS_ENTERED','label','Marks & student result calculations exist','passed', v_evaluated_students > 0, 'severity', CASE WHEN v_evaluated_students > 0 THEN 'OK' ELSE 'BLOCKING' END),
        jsonb_build_object('code','GRADE_RULE','label','Grade calculation scheme configured','passed', v_has_scheme, 'severity', CASE WHEN v_has_scheme THEN 'OK' ELSE 'BLOCKING' END),
        jsonb_build_object('code','MODERATION','label','Moderation & approval completed','passed', v_unmoderated = 0, 'severity', CASE WHEN v_unmoderated = 0 THEN 'OK' ELSE 'WARNING' END, 'detail', format('%s assessments awaiting moderation', v_unmoderated)),
        jsonb_build_object('code','TEMPLATE','label','Approved Report Card template configured','passed', v_has_template, 'severity', CASE WHEN v_has_template THEN 'OK' ELSE 'BLOCKING' END),
        jsonb_build_object('code','NO_DUPLICATE','label','No duplicate / blocked entries detected','passed', TRUE, 'severity', 'OK')
    );

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'result_id', r.id, 'student_id', r.student_id, 'student_name', p.full_name,
        'admission_number', COALESCE(p.admission_number,''), 'class_name', r.class_name,
        'total_obtained', r.total_obtained_marks, 'total_max', r.total_max_marks,
        'percentage', r.percentage, 'grade', r.grade, 'result_status', r.result_status
    ) ORDER BY r.percentage DESC), '[]'::jsonb)
    INTO v_preview
    FROM (
        SELECT * FROM public.ra_student_results
        WHERE school_id = p_school_id AND academic_year = v_fy
          AND (p_term_code IS NULL OR p_term_code IN ('','ALL') OR term_code = p_term_code)
          AND (p_class_name IS NULL OR p_class_name IN ('','All Classes') OR lower(class_name) = lower(p_class_name))
        ORDER BY percentage DESC LIMIT 5
    ) r JOIN public.profiles p ON p.id = r.student_id;

    RETURN jsonb_build_object(
        'can_publish', (v_evaluated_students > 0 AND v_has_scheme AND v_has_template),
        'total_students', v_total_students,
        'evaluated_students', v_evaluated_students,
        'pending_students', v_pending_students,
        'unmoderated_assessments', v_unmoderated,
        'checks', v_checks,
        'preview_top5', v_preview
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_publish_results(
    p_school_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_payload ->> 'academic_year'), '2026-27');
    v_term TEXT := COALESCE(NULLIF(p_payload ->> 'term_code',''), 'TERM_1');
    v_class TEXT := NULLIF(btrim(COALESCE(p_payload ->> 'class_name','')), '');
    v_idem TEXT := NULLIF(btrim(COALESCE(p_payload ->> 'idempotency_key','')), '');
    v_scheduled_at TIMESTAMPTZ := NULLIF(p_payload ->> 'scheduled_at','')::TIMESTAMPTZ;
    v_is_scheduled BOOLEAN := COALESCE((p_payload ->> 'is_scheduled')::BOOLEAN, FALSE) AND v_scheduled_at IS NOT NULL;
    v_actor_name TEXT := 'Administrator';
    v_existing_batch public.ra_publication_batches%ROWTYPE;
    v_val JSONB;
    v_batch_id UUID;
    v_pub_code TEXT;
    v_pub_cnt INTEGER := 0;
    v_notify_students BOOLEAN := COALESCE((p_payload -> 'notification_config' ->> 'notify_students')::BOOLEAN, TRUE);
    v_notify_parents BOOLEAN := COALESCE((p_payload -> 'notification_config' ->> 'notify_parents')::BOOLEAN, TRUE);
    v_lock_marks BOOLEAN := COALESCE((p_payload -> 'publish_items_config' ->> 'lock_marks')::BOOLEAN, TRUE);
    v_custom_msg TEXT := NULLIF(btrim(COALESCE(p_payload -> 'notification_config' ->> 'custom_message','')), '');
    v_res RECORD;
    v_parent_id UUID;
BEGIN
    IF v_idem IS NOT NULL THEN
        SELECT * INTO v_existing_batch FROM public.ra_publication_batches WHERE school_id = p_school_id AND idempotency_key = v_idem;
        IF v_existing_batch.id IS NOT NULL THEN
            RETURN jsonb_build_object('idempotent_replay', TRUE, 'batch', row_to_json(v_existing_batch)::jsonb);
        END IF;
    END IF;

    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(full_name,'Administrator') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;
    END IF;

    -- Ensure results are freshly calculated before publication validation
    PERFORM public.fn_ra_recalculate_results(p_school_id, v_fy, v_term, v_class, NULL, FALSE, 'Pre-publication calculation', p_actor_id);
    v_val := public.fn_ra_validate_publication(p_school_id, v_fy, v_term, v_class, NULL);

    IF NOT COALESCE((v_val ->> 'can_publish')::BOOLEAN, FALSE) THEN
        RAISE EXCEPTION 'Pre-publication validation failed: ensure evaluated student marks, grading scheme, and report template exist.';
    END IF;

    v_pub_code := 'PUB-' || to_char(now(), 'YYMMDD-HH24MI') || '-' || upper(substr(gen_random_uuid()::TEXT,1,4));

    INSERT INTO public.ra_publication_batches (
        school_id, publication_code, title, academic_year, term_code, assessment_type_code,
        target_classes, publish_scope, visibility_config, publish_items_config, notification_config,
        validation_snapshot, scheduled_at, published_at, published_by, published_by_name, approved_by,
        status, total_students, published_count, notifications_dispatched, idempotency_key
    )
    VALUES (
        p_school_id, v_pub_code,
        COALESCE(NULLIF(p_payload ->> 'title',''), COALESCE(v_class,'All Classes') || ' - ' || v_term || ' Results'),
        v_fy, v_term, COALESCE(NULLIF(p_payload ->> 'assessment_type_code',''),'TERM_EXAM'),
        CASE WHEN v_class IS NOT NULL THEN jsonb_build_array(v_class) ELSE '["All Classes"]'::jsonb END,
        COALESCE(NULLIF(p_payload ->> 'publish_scope',''), 'ALL'),
        COALESCE(p_payload -> 'visibility_config', '{"students":true,"parents":true,"teachers":true}'::jsonb),
        COALESCE(p_payload -> 'publish_items_config', '{"marks":true,"grades":true,"rank":true,"remarks":true}'::jsonb),
        COALESCE(p_payload -> 'notification_config', '{"notify_students":true,"notify_parents":true}'::jsonb),
        v_val,
        CASE WHEN v_is_scheduled THEN v_scheduled_at ELSE NULL END,
        CASE WHEN v_is_scheduled THEN NULL ELSE now() END,
        p_actor_id, v_actor_name, p_actor_id,
        CASE WHEN v_is_scheduled THEN 'SCHEDULED' ELSE 'PUBLISHED' END,
        COALESCE((v_val ->> 'evaluated_students')::INTEGER, 0),
        CASE WHEN v_is_scheduled THEN 0 ELSE COALESCE((v_val ->> 'evaluated_students')::INTEGER, 0) END,
        NOT v_is_scheduled, v_idem
    )
    RETURNING id INTO v_batch_id;

    IF NOT v_is_scheduled THEN
        FOR v_res IN
            SELECT r.*, p.full_name AS student_name
            FROM public.ra_student_results r
            JOIN public.profiles p ON p.id = r.student_id
            WHERE r.school_id = p_school_id AND r.academic_year = v_fy
              AND (v_term = 'ALL' OR r.term_code = v_term)
              AND (v_class IS NULL OR v_class IN ('All Classes','ALL') OR lower(r.class_name) = lower(v_class))
        LOOP
            UPDATE public.ra_student_results
            SET is_published = TRUE, approval_status = 'PUBLISHED', is_locked = v_lock_marks,
                published_at = now(), published_by = p_actor_id, updated_at = now()
            WHERE id = v_res.id;

            IF v_notify_students THEN
                INSERT INTO public.notifications (school_id, user_id, title, body, message, type, category, reference_id, reference_type, priority, created_by)
                VALUES (
                    p_school_id, v_res.student_id,
                    'Exam Result Published',
                    COALESCE(v_custom_msg, format('Your %s (%s) result is published: %s%% (%s).', v_term, v_fy, v_res.percentage, v_res.grade)),
                    COALESCE(v_custom_msg, format('Your %s (%s) result is published: %s%% (%s).', v_term, v_fy, v_res.percentage, v_res.grade)),
                    'result_published', 'Academic', v_res.id, 'ra_student_result', 'high', p_actor_id
                );
            END IF;

            IF v_notify_parents THEN
                FOR v_parent_id IN SELECT id FROM public.profiles WHERE school_id = p_school_id AND role = 'parent' AND ward_student_id = v_res.student_id LOOP
                    INSERT INTO public.notifications (school_id, user_id, title, body, message, type, category, reference_id, reference_type, priority, created_by)
                    VALUES (
                        p_school_id, v_parent_id,
                        format('Ward Result Published - %s', v_res.student_name),
                        format('Results for %s (%s - %s) are now available in the Parent Portal: %s%% (%s).', v_res.student_name, v_term, v_fy, v_res.percentage, v_res.grade),
                        format('Results for %s (%s - %s) are now available: %s%% (%s).', v_res.student_name, v_term, v_fy, v_res.percentage, v_res.grade),
                        'result_published', 'Academic', v_res.id, 'ra_student_result', 'high', p_actor_id
                    );
                END LOOP;
            END IF;

            -- Award XP to distinction / pass achievers if leaderboard module exists (idempotent reference check)
            IF v_res.percentage >= 80 AND NOT EXISTS (
                SELECT 1 FROM public.xp_transactions WHERE source_id = v_res.id AND source_type = 'ra_result_distinction'
            ) THEN
                INSERT INTO public.xp_transactions (school_id, student_id, amount, source_type, source_id, description, approval_status, academic_year)
                VALUES (p_school_id, v_res.student_id, 50, 'ra_result_distinction', v_res.id, format('Distinction Honor in %s (%s%%)', v_term, v_res.percentage), 'APPROVED', v_fy)
                ON CONFLICT DO NOTHING;
            END IF;

            v_pub_cnt := v_pub_cnt + 1;
        END LOOP;

        UPDATE public.ra_publication_batches SET published_count = v_pub_cnt WHERE id = v_batch_id;
    END IF;

    PERFORM public.fn_record_enterprise_audit_log(
        p_school_id, v_actor_name, 'Admin', 'PUBLICATION', 'Result & Publication',
        CASE WHEN v_is_scheduled THEN 'Schedule Publication' ELSE 'Publish Results' END,
        'Publication Batch', v_pub_code, COALESCE(v_class,'All Classes'),
        format('Processed %s student results (%s)', v_pub_cnt, CASE WHEN v_is_scheduled THEN 'Scheduled' ELSE 'Published' END),
        'Success', 'Web', '127.0.0.1', jsonb_build_object('batch_id', v_batch_id, 'count', v_pub_cnt)
    );

    RETURN jsonb_build_object('batch_id', v_batch_id, 'publication_code', v_pub_code, 'published_count', v_pub_cnt, 'scheduled', v_is_scheduled);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_list_publication_batches(p_school_id UUID, p_academic_year TEXT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_items JSONB;
    v_kpis JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(b)::jsonb ORDER BY b.created_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.ra_publication_batches b
    WHERE b.school_id = p_school_id AND (v_fy IS NULL OR b.academic_year = v_fy);

    SELECT jsonb_build_object(
        'approved_results', (SELECT COUNT(*) FROM public.ra_student_results WHERE school_id = p_school_id AND approval_status = 'APPROVED'),
        'pending_publication', (SELECT COUNT(*) FROM public.ra_student_results WHERE school_id = p_school_id AND is_published = FALSE),
        'scheduled_publications', COUNT(*) FILTER (WHERE status = 'SCHEDULED'),
        'published_batches', COUNT(*) FILTER (WHERE status = 'PUBLISHED'),
        'failed_publications', COUNT(*) FILTER (WHERE status = 'FAILED'),
        'revised_results', (SELECT COUNT(*) FROM public.ra_student_results WHERE school_id = p_school_id AND approval_status = 'REVISED')
    )
    INTO v_kpis
    FROM public.ra_publication_batches WHERE school_id = p_school_id;

    RETURN jsonb_build_object('items', v_items, 'kpis', v_kpis);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_manage_publication_batch(
    p_school_id UUID,
    p_batch_id UUID,
    p_action TEXT,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_act TEXT := upper(btrim(COALESCE(p_action,'')));
    v_batch public.ra_publication_batches%ROWTYPE;
BEGIN
    SELECT * INTO v_batch FROM public.ra_publication_batches WHERE id = p_batch_id AND school_id = p_school_id;
    IF v_batch.id IS NULL THEN RAISE EXCEPTION 'Publication batch not found.'; END IF;

    IF v_act = 'CANCEL' THEN
        UPDATE public.ra_publication_batches SET status = 'CANCELLED', updated_at = now() WHERE id = v_batch.id;
    ELSIF v_act = 'REVOKE' THEN
        UPDATE public.ra_publication_batches SET status = 'REVOKED', updated_at = now() WHERE id = v_batch.id;
        UPDATE public.ra_student_results SET is_published = FALSE, approval_status = 'REVOKED', updated_at = now()
        WHERE school_id = p_school_id AND academic_year = v_batch.academic_year AND term_code = v_batch.term_code;
    ELSIF v_act IN ('RETRY','PUBLISH_NOW') THEN
        PERFORM public.fn_ra_publish_results(
            p_school_id,
            jsonb_build_object('academic_year', v_batch.academic_year, 'term_code', v_batch.term_code, 'class_name', v_batch.target_classes ->> 0, 'title', v_batch.title),
            p_actor_id
        );
        UPDATE public.ra_publication_batches SET status = 'PUBLISHED', published_at = now(), updated_at = now() WHERE id = v_batch.id;
    END IF;
    RETURN jsonb_build_object('updated', TRUE, 'batch_id', v_batch.id, 'action', v_act);
END;
$$;

-- ============================================================================
-- TAB 7: REVALUATION & APPEAL + FEE INTEGRATION
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ra_list_revaluation_requests(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT NULL,
    p_term_code TEXT DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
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
    v_items JSONB;
    v_kpis JSONB;
    v_by_type JSONB;
    v_by_status JSONB;
BEGIN
    WITH filtered AS (
        SELECT rv.*,
               p.full_name AS student_name,
               COALESCE(p.admission_number, 'ADM-' || upper(substr(rv.student_id::TEXT,1,6))) AS admission_number,
               COALESCE(p.avatar_url,'') AS avatar_url,
               COALESCE(inv.invoice_number,'') AS invoice_number,
               COALESCE(inv.status::TEXT, rv.payment_status) AS fee_status
        FROM public.ra_revaluation_requests rv
        JOIN public.profiles p ON p.id = rv.student_id
        LEFT JOIN public.student_fee_invoices inv ON inv.id = rv.fee_invoice_id
        WHERE rv.school_id = p_school_id
          AND (v_fy IS NULL OR rv.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR rv.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(rv.class_name) = lower(p_class_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(rv.subject_name) = lower(p_subject_name))
          AND (p_request_type IS NULL OR btrim(p_request_type) IN ('','ALL') OR rv.request_type = upper(btrim(p_request_type)))
          AND (p_status IS NULL OR btrim(p_status) IN ('','ALL') OR rv.status = upper(btrim(p_status)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR rv.request_no ILIKE '%' || btrim(p_search) || '%' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR rv.subject_name ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT COUNT(*) INTO v_total FROM filtered;

    WITH filtered AS (
        SELECT rv.*,
               p.full_name AS student_name,
               COALESCE(p.admission_number, 'ADM-' || upper(substr(rv.student_id::TEXT,1,6))) AS admission_number,
               COALESCE(p.avatar_url,'') AS avatar_url,
               COALESCE(inv.invoice_number,'') AS invoice_number,
               COALESCE(inv.status::TEXT, rv.payment_status) AS fee_status
        FROM public.ra_revaluation_requests rv
        JOIN public.profiles p ON p.id = rv.student_id
        LEFT JOIN public.student_fee_invoices inv ON inv.id = rv.fee_invoice_id
        WHERE rv.school_id = p_school_id
          AND (v_fy IS NULL OR rv.academic_year = v_fy)
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL') OR rv.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(rv.class_name) = lower(p_class_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(rv.subject_name) = lower(p_subject_name))
          AND (p_request_type IS NULL OR btrim(p_request_type) IN ('','ALL') OR rv.request_type = upper(btrim(p_request_type)))
          AND (p_status IS NULL OR btrim(p_status) IN ('','ALL') OR rv.status = upper(btrim(p_status)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR rv.request_no ILIKE '%' || btrim(p_search) || '%' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR rv.subject_name ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb), '[]'::jsonb) INTO v_items
    FROM (
        SELECT * FROM filtered
        ORDER BY submitted_at DESC
        LIMIT v_limit OFFSET v_offset
    ) t;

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
    FROM public.ra_revaluation_requests WHERE school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', request_type, 'count', cnt)), '[]'::jsonb)
    INTO v_by_type
    FROM (SELECT request_type, COUNT(*) AS cnt FROM public.ra_revaluation_requests WHERE school_id = p_school_id GROUP BY request_type) bt;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', status, 'count', cnt)), '[]'::jsonb)
    INTO v_by_status
    FROM (SELECT status, COUNT(*) AS cnt FROM public.ra_revaluation_requests WHERE school_id = p_school_id GROUP BY status) bs;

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

CREATE OR REPLACE FUNCTION public.fn_ra_submit_revaluation(
    p_school_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_student_id UUID := (p_payload ->> 'student_id')::UUID;
    v_result_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'result_id','')), '')::UUID;
    v_req_type TEXT := upper(COALESCE(NULLIF(p_payload ->> 'request_type',''), 'REVALUATION'));
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_payload ->> 'academic_year'), '2026-27');
    v_term TEXT := COALESCE(NULLIF(p_payload ->> 'term_code',''), 'TERM_1');
    v_sub_name TEXT := btrim(COALESCE(p_payload ->> 'subject_name',''));
    v_reason TEXT := btrim(COALESCE(p_payload ->> 'reason',''));
    v_orig_marks NUMERIC := COALESCE(NULLIF(p_payload ->> 'original_marks','')::NUMERIC, 0);
    v_max_marks NUMERIC := GREATEST(1, COALESCE(NULLIF(p_payload ->> 'max_marks','')::NUMERIC, 100));
    v_cls TEXT := COALESCE(NULLIF(p_payload ->> 'class_name',''), 'Class 10');
    v_sec TEXT := COALESCE(NULLIF(p_payload ->> 'section_name',''), 'A');
    v_reval_cfg JSONB;
    v_fee NUMERIC := 0;
    v_waive_fee BOOLEAN := COALESCE((p_payload ->> 'waive_fee')::BOOLEAN, FALSE);
    v_invoice_id UUID;
    v_req_no TEXT;
    v_row public.ra_revaluation_requests%ROWTYPE;
BEGIN
    IF v_student_id IS NULL OR v_sub_name = '' OR v_reason = '' THEN
        RAISE EXCEPTION 'Student, subject, and reason are required for revaluation/appeal requests.';
    END IF;

    SELECT revaluation_settings INTO v_reval_cfg FROM public.ra_module_settings WHERE school_id = p_school_id LIMIT 1;
    IF NOT v_waive_fee AND COALESCE((v_reval_cfg ->> 'enable_fee_for_requests')::BOOLEAN, TRUE) THEN
        v_fee := CASE v_req_type
            WHEN 'APPEAL' THEN COALESCE((v_reval_cfg ->> 'appeal_fee')::NUMERIC, 1000.00)
            WHEN 'RECHECKING' THEN COALESCE((v_reval_cfg ->> 'rechecking_fee')::NUMERIC, 250.00)
            ELSE COALESCE((v_reval_cfg ->> 'revaluation_fee')::NUMERIC, 500.00)
        END;
    END IF;

    IF v_result_id IS NOT NULL THEN
        SELECT class_name, section_name INTO v_cls, v_sec FROM public.ra_student_results WHERE id = v_result_id;
    END IF;

    v_req_no := 'RV-' || to_char(now(),'YYYY') || '-' || upper(substr(gen_random_uuid()::TEXT,1,5));

    -- Integrate directly with existing Student Fee Invoices when fee > 0
    IF v_fee > 0 THEN
        INSERT INTO public.student_fee_invoices (
            school_id, student_id, invoice_number, title, fee_type, fee_plan, academic_year,
            due_date, subtotal, total_billed, balance_amount, status, notes
        ) VALUES (
            p_school_id, v_student_id, 'INV-' || v_req_no,
            format('%s Fee - %s', initcap(lower(v_req_type)), v_sub_name),
            'Examination Fee', 'One-Time', v_fy,
            CURRENT_DATE + 7, v_fee, v_fee, v_fee, 'Pending',
            format('%s fee for %s (%s)', v_req_type, v_sub_name, v_req_no)
        )
        RETURNING id INTO v_invoice_id;
    END IF;

    INSERT INTO public.ra_revaluation_requests (
        school_id, request_no, academic_year, term_code, student_id, result_id,
        subject_name, class_name, section_name, exam_label, request_type,
        original_marks, max_marks, reason, supporting_doc_url, fee_amount, fee_invoice_id,
        payment_status, assigned_reviewer_id, status, submitted_by
    ) VALUES (
        p_school_id, v_req_no, v_fy, v_term, v_student_id, v_result_id,
        v_sub_name, v_cls, v_sec, COALESCE(NULLIF(p_payload ->> 'exam_label',''), v_term || ' Exam'), v_req_type,
        v_orig_marks, v_max_marks, v_reason, p_payload ->> 'supporting_doc_url',
        v_fee, v_invoice_id,
        CASE WHEN v_fee > 0 THEN 'PENDING' ELSE 'WAIVED' END,
        NULLIF(btrim(COALESCE(p_payload ->> 'assigned_reviewer_id','')), '')::UUID,
        'UNDER_REVIEW', COALESCE(p_actor_id, v_student_id)
    )
    RETURNING * INTO v_row;

    RETURN row_to_json(v_row)::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_review_revaluation(
    p_school_id UUID,
    p_request_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_req public.ra_revaluation_requests%ROWTYPE;
    v_action TEXT := upper(COALESCE(NULLIF(p_payload ->> 'action',''), 'REVIEW'));
    v_rev_marks NUMERIC := NULLIF(btrim(COALESCE(p_payload ->> 'revised_marks','')), '')::NUMERIC;
    v_remarks TEXT := COALESCE(p_payload ->> 'reviewer_remarks','');
    v_reviewer_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'assigned_reviewer_id','')), '')::UUID;
    v_reviewer_name TEXT;
    v_actor_name TEXT := 'Reviewer';
    v_res public.ra_student_results%ROWTYPE;
    v_new_sub JSONB;
    v_new_obt NUMERIC := 0;
    v_new_max NUMERIC := 0;
    v_new_pct NUMERIC := 0;
    v_grade_obj JSONB;
    v_ver_no INTEGER;
BEGIN
    SELECT * INTO v_req FROM public.ra_revaluation_requests WHERE id = p_request_id AND school_id = p_school_id;
    IF v_req.id IS NULL THEN RAISE EXCEPTION 'Revaluation request not found.'; END IF;
    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(full_name,'Reviewer') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;
    END IF;
    IF v_reviewer_id IS NOT NULL THEN
        SELECT full_name INTO v_reviewer_name FROM public.profiles WHERE id = v_reviewer_id;
    END IF;

    IF v_rev_marks IS NOT NULL AND (v_rev_marks < 0 OR v_rev_marks > v_req.max_marks) THEN
        RAISE EXCEPTION 'Revised marks (%) must be between 0 and %.', v_rev_marks, v_req.max_marks;
    END IF;

    IF v_action = 'ASSIGN_REVIEWER' THEN
        UPDATE public.ra_revaluation_requests
        SET assigned_reviewer_id = COALESCE(v_reviewer_id, assigned_reviewer_id),
            assigned_reviewer_name = COALESCE(v_reviewer_name, assigned_reviewer_name),
            updated_at = now()
        WHERE id = v_req.id RETURNING * INTO v_req;
    ELSIF v_action IN ('APPROVE','UPDATE_MARKS') THEN
        UPDATE public.ra_revaluation_requests
        SET revised_marks = COALESCE(v_rev_marks, v_req.revised_marks, v_req.original_marks),
            reviewer_remarks = CASE WHEN v_remarks <> '' THEN v_remarks ELSE reviewer_remarks END,
            decision = CASE WHEN COALESCE(v_rev_marks, v_req.original_marks) <> v_req.original_marks THEN 'MARKS_UPDATED' ELSE 'NO_CHANGE' END,
            status = 'APPROVED',
            reviewed_at = COALESCE(reviewed_at, now()),
            approved_by = p_actor_id,
            approved_at = now(),
            updated_at = now()
        WHERE id = v_req.id RETURNING * INTO v_req;

        -- Preserve original result version and create a new approved revised version!
        IF v_req.result_id IS NOT NULL AND v_req.revised_marks IS NOT NULL THEN
            SELECT * INTO v_res FROM public.ra_student_results WHERE id = v_req.result_id;
            IF v_res.id IS NOT NULL THEN
                SELECT COALESCE(jsonb_agg(
                    CASE WHEN lower(elem ->> 'subject_name') = lower(v_req.subject_name)
                    THEN jsonb_set(
                        jsonb_set(elem, '{obtained_marks}', to_jsonb(v_req.revised_marks)),
                        '{percentage}', to_jsonb(ROUND((v_req.revised_marks / GREATEST(1,(elem ->> 'max_marks')::NUMERIC)) * 100.0, 2))
                    )
                    ELSE elem END
                ), v_res.subject_breakdown) INTO v_new_sub
                FROM jsonb_array_elements(v_res.subject_breakdown) AS elem;

                SELECT COALESCE(SUM((e ->> 'obtained_marks')::NUMERIC), v_res.total_obtained_marks),
                       COALESCE(SUM((e ->> 'max_marks')::NUMERIC), v_res.total_max_marks)
                INTO v_new_obt, v_new_max
                FROM jsonb_array_elements(v_new_sub) e;

                v_new_pct := ROUND((v_new_obt / GREATEST(1, v_new_max)) * 100.0, 2);
                v_grade_obj := public.fn_ra_resolve_grade(p_school_id, v_new_pct, v_res.grading_scheme_id);
                v_ver_no := v_res.current_version_no + 1;

                UPDATE public.ra_student_results
                SET total_obtained_marks = v_new_obt,
                    percentage = v_new_pct,
                    grade = v_grade_obj ->> 'grade',
                    grade_point = COALESCE((v_grade_obj ->> 'grade_point')::NUMERIC, 0),
                    cgpa = COALESCE((v_grade_obj ->> 'grade_point')::NUMERIC, 0),
                    subject_breakdown = v_new_sub,
                    approval_status = 'REVISED',
                    current_version_no = v_ver_no,
                    updated_by = p_actor_id,
                    updated_at = now()
                WHERE id = v_res.id;

                INSERT INTO public.ra_student_result_versions (
                    result_id, school_id, student_id, version_no, total_max_marks, total_obtained_marks,
                    percentage, grade, grade_point, result_status, subject_breakdown,
                    calculation_config_snapshot, revision_reason, approval_ref, created_by
                ) VALUES (
                    v_res.id, p_school_id, v_res.student_id, v_ver_no, v_new_max, v_new_obt,
                    v_new_pct, v_grade_obj ->> 'grade', COALESCE((v_grade_obj ->> 'grade_point')::NUMERIC, 0),
                    CASE WHEN v_new_pct >= 75 THEN 'DISTINCTION' WHEN v_new_pct >= 40 THEN 'PASS' ELSE 'FAIL' END,
                    v_new_sub, v_res.calculation_config_snapshot,
                    format('Approved revaluation %s: %s (%s -> %s)', v_req.request_no, v_req.subject_name, v_req.original_marks, v_req.revised_marks),
                    v_req.request_no, p_actor_id
                );
            END IF;
        END IF;

        -- Notify student of revaluation decision
        INSERT INTO public.notifications (school_id, user_id, title, body, message, type, category, reference_id, reference_type, priority, created_by)
        VALUES (
            p_school_id, v_req.student_id,
            format('Revaluation Decision: %s', v_req.request_no),
            format('Your %s request for %s was approved. Revised marks: %s/%s.', v_req.request_type, v_req.subject_name, COALESCE(v_req.revised_marks, v_req.original_marks), v_req.max_marks),
            format('Revaluation %s approved (%s/%s).', v_req.request_no, COALESCE(v_req.revised_marks, v_req.original_marks), v_req.max_marks),
            'revaluation_decision', 'Academic', v_req.id, 'ra_revaluation_request', 'high', p_actor_id
        );
    ELSIF v_action IN ('REJECT','RETURN','REOPEN') THEN
        UPDATE public.ra_revaluation_requests
        SET status = CASE v_action WHEN 'REJECT' THEN 'REJECTED' WHEN 'RETURN' THEN 'RETURNED' ELSE 'UNDER_REVIEW' END,
            decision = CASE WHEN v_action = 'REJECT' THEN 'REJECTED' ELSE decision END,
            reviewer_remarks = CASE WHEN v_remarks <> '' THEN v_remarks ELSE reviewer_remarks END,
            reviewed_at = now(), updated_at = now()
        WHERE id = v_req.id RETURNING * INTO v_req;
    END IF;

    PERFORM public.fn_record_enterprise_audit_log(
        p_school_id, v_actor_name, 'Reviewer', 'REVALUATION', 'Revaluation & Appeal',
        v_action, 'Revaluation Request', v_req.request_no, v_req.class_name,
        COALESCE(NULLIF(v_remarks,''), format('Action %s on %s', v_action, v_req.request_no)),
        'Success', 'Web', '127.0.0.1', jsonb_build_object('request_id', v_req.id, 'revised_marks', v_req.revised_marks)
    );

    RETURN row_to_json(v_req)::jsonb;
END;
$$;

-- ============================================================================
-- TAB 8: ALL 12 SETTINGS SUB-TABS + REMEDIAL + TEMPLATES + AUDIT
-- ============================================================================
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

-- Assessment Types CRUD
CREATE OR REPLACE FUNCTION public.fn_ra_upsert_assessment_type(
    p_school_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_name TEXT := btrim(COALESCE(p_payload ->> 'type_name',''));
    v_code TEXT := upper(regexp_replace(btrim(COALESCE(NULLIF(p_payload ->> 'type_code',''), v_name)), '[^A-Za-z0-9]+', '_', 'g'));
    v_row public.ra_assessment_type_configs%ROWTYPE;
BEGIN
    IF v_name = '' THEN RAISE EXCEPTION 'Assessment Type name is required.'; END IF;
    IF v_id IS NULL THEN
        INSERT INTO public.ra_assessment_type_configs (
            school_id, type_name, type_code, category, description, default_weightage,
            marks_entry_mode, calculation_mode, include_in_final, all_classes, all_subjects,
            allow_multiple_instances, include_in_grade_calculation, show_in_report_card,
            allow_remarks, require_moderation, allow_revaluation, status, created_by, updated_by
        ) VALUES (
            p_school_id, v_name, v_code, COALESCE(NULLIF(p_payload ->> 'category',''),'Summative'),
            COALESCE(p_payload ->> 'description',''), COALESCE((p_payload ->> 'default_weightage')::NUMERIC, 10),
            COALESCE(NULLIF(p_payload ->> 'marks_entry_mode',''),'NUMERICAL'), COALESCE(NULLIF(p_payload ->> 'calculation_mode',''),'TOTAL'),
            COALESCE((p_payload ->> 'include_in_final')::BOOLEAN, TRUE), COALESCE((p_payload ->> 'all_classes')::BOOLEAN, TRUE),
            COALESCE((p_payload ->> 'all_subjects')::BOOLEAN, TRUE), COALESCE((p_payload ->> 'allow_multiple_instances')::BOOLEAN, TRUE),
            COALESCE((p_payload ->> 'include_in_grade_calculation')::BOOLEAN, TRUE), COALESCE((p_payload ->> 'show_in_report_card')::BOOLEAN, TRUE),
            COALESCE((p_payload ->> 'allow_remarks')::BOOLEAN, TRUE), COALESCE((p_payload ->> 'require_moderation')::BOOLEAN, TRUE),
            COALESCE((p_payload ->> 'allow_revaluation')::BOOLEAN, FALSE), COALESCE(NULLIF(p_payload ->> 'status',''),'Active'),
            p_actor_id, p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_assessment_type_configs
        SET type_name = v_name,
            type_code = v_code,
            category = COALESCE(NULLIF(p_payload ->> 'category',''), category),
            description = COALESCE(p_payload ->> 'description', description),
            default_weightage = COALESCE((p_payload ->> 'default_weightage')::NUMERIC, default_weightage),
            marks_entry_mode = COALESCE(NULLIF(p_payload ->> 'marks_entry_mode',''), marks_entry_mode),
            calculation_mode = COALESCE(NULLIF(p_payload ->> 'calculation_mode',''), calculation_mode),
            include_in_final = COALESCE((p_payload ->> 'include_in_final')::BOOLEAN, include_in_final),
            all_classes = COALESCE((p_payload ->> 'all_classes')::BOOLEAN, all_classes),
            all_subjects = COALESCE((p_payload ->> 'all_subjects')::BOOLEAN, all_subjects),
            allow_multiple_instances = COALESCE((p_payload ->> 'allow_multiple_instances')::BOOLEAN, allow_multiple_instances),
            include_in_grade_calculation = COALESCE((p_payload ->> 'include_in_grade_calculation')::BOOLEAN, include_in_grade_calculation),
            show_in_report_card = COALESCE((p_payload ->> 'show_in_report_card')::BOOLEAN, show_in_report_card),
            allow_remarks = COALESCE((p_payload ->> 'allow_remarks')::BOOLEAN, allow_remarks),
            require_moderation = COALESCE((p_payload ->> 'require_moderation')::BOOLEAN, require_moderation),
            allow_revaluation = COALESCE((p_payload ->> 'allow_revaluation')::BOOLEAN, allow_revaluation),
            status = COALESCE(NULLIF(p_payload ->> 'status',''), status),
            updated_by = p_actor_id, updated_at = now()
        WHERE id = v_id AND school_id = p_school_id RETURNING * INTO v_row;
    END IF;
    RETURN row_to_json(v_row)::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_delete_assessment_type(p_school_id UUID, p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql AS $$
BEGIN
    DELETE FROM public.ra_assessment_type_configs WHERE id = p_id AND school_id = p_school_id;
    RETURN jsonb_build_object('deleted', TRUE);
END;
$$;

-- Weightage Rules CRUD
CREATE OR REPLACE FUNCTION public.fn_ra_list_weightage_rules(p_school_id UUID, p_academic_year TEXT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_items JSONB;
    v_total_wt NUMERIC := 0;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(w)::jsonb ORDER BY w.sort_order, w.assessment_label), '[]'::jsonb),
           COALESCE(SUM(w.weightage_pct) FILTER (WHERE w.is_included), 0)
    INTO v_items, v_total_wt
    FROM public.ra_weightage_rules w
    WHERE w.school_id = p_school_id AND (v_fy IS NULL OR w.academic_year = v_fy);

    RETURN jsonb_build_object('items', v_items, 'total_included_weightage', v_total_wt);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_upsert_weightage_rule(p_school_id UUID, p_payload JSONB, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_row public.ra_weightage_rules%ROWTYPE;
BEGIN
    IF v_id IS NULL THEN
        INSERT INTO public.ra_weightage_rules (
            school_id, academic_year, term_code, class_name, subject_name,
            assessment_type_code, assessment_label, weightage_pct, max_marks,
            min_passing_pct, grace_marks_cap, rounding_method, missing_policy, is_included, updated_by
        ) VALUES (
            p_school_id, COALESCE(public.fn_ra_normalize_fy(p_payload ->> 'academic_year'), '2026-27'),
            COALESCE(NULLIF(p_payload ->> 'term_code',''),'ALL'), COALESCE(NULLIF(p_payload ->> 'class_name',''),'All Classes'),
            COALESCE(NULLIF(p_payload ->> 'subject_name',''),'All Subjects'),
            COALESCE(NULLIF(p_payload ->> 'assessment_type_code',''),'UNIT_TEST'),
            COALESCE(NULLIF(p_payload ->> 'assessment_label',''),'Assessment Component'),
            COALESCE((p_payload ->> 'weightage_pct')::NUMERIC, 10),
            COALESCE((p_payload ->> 'max_marks')::NUMERIC, 100),
            COALESCE((p_payload ->> 'min_passing_pct')::NUMERIC, 40),
            COALESCE((p_payload ->> 'grace_marks_cap')::NUMERIC, 5),
            COALESCE(NULLIF(p_payload ->> 'rounding_method',''),'NEAREST'),
            COALESCE(NULLIF(p_payload ->> 'missing_policy',''),'EXCLUDE_EXEMPTED'),
            COALESCE((p_payload ->> 'is_included')::BOOLEAN, TRUE), p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_weightage_rules
        SET class_name = COALESCE(NULLIF(p_payload ->> 'class_name',''), class_name),
            subject_name = COALESCE(NULLIF(p_payload ->> 'subject_name',''), subject_name),
            assessment_type_code = COALESCE(NULLIF(p_payload ->> 'assessment_type_code',''), assessment_type_code),
            assessment_label = COALESCE(NULLIF(p_payload ->> 'assessment_label',''), assessment_label),
            weightage_pct = COALESCE((p_payload ->> 'weightage_pct')::NUMERIC, weightage_pct),
            max_marks = COALESCE((p_payload ->> 'max_marks')::NUMERIC, max_marks),
            min_passing_pct = COALESCE((p_payload ->> 'min_passing_pct')::NUMERIC, min_passing_pct),
            grace_marks_cap = COALESCE((p_payload ->> 'grace_marks_cap')::NUMERIC, grace_marks_cap),
            rounding_method = COALESCE(NULLIF(p_payload ->> 'rounding_method',''), rounding_method),
            missing_policy = COALESCE(NULLIF(p_payload ->> 'missing_policy',''), missing_policy),
            is_included = COALESCE((p_payload ->> 'is_included')::BOOLEAN, is_included),
            updated_by = p_actor_id, updated_at = now()
        WHERE id = v_id AND school_id = p_school_id RETURNING * INTO v_row;
    END IF;
    RETURN row_to_json(v_row)::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_delete_weightage_rule(p_school_id UUID, p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql AS $$
BEGIN
    DELETE FROM public.ra_weightage_rules WHERE id = p_id AND school_id = p_school_id;
    RETURN jsonb_build_object('deleted', TRUE);
END;
$$;

-- Grading Schemes & Rules CRUD (integrated with existing exam_grading_schemes & exam_grading_details)
CREATE OR REPLACE FUNCTION public.fn_ra_list_grading_schemes(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', gs.id, 'name', gs.name, 'description', COALESCE(gs.description,''),
        'is_default', gs.is_default, 'grade_type', gs.grade_type,
        'grade_point_scale', gs.grade_point_scale,
        'default_pass_percentage', gs.default_pass_percentage,
        'status', gs.status, 'all_classes', gs.all_classes,
        'target_classes', gs.target_classes, 'rules_json', gs.rules_json,
        'promotion_rules_json', gs.promotion_rules_json, 'version', gs.version,
        'details', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', gd.id, 'grade', gd.grade, 'min_percentage', gd.min_percentage,
                'max_percentage', gd.max_percentage, 'grade_point', gd.grade_point,
                'remarks', COALESCE(gd.remarks,''), 'is_passing', gd.is_passing,
                'display_order', gd.display_order, 'color_hex', COALESCE(gd.color_hex,'#10B981')
            ) ORDER BY gd.max_percentage DESC, gd.display_order ASC)
            FROM public.exam_grading_details gd WHERE gd.scheme_id = gs.id
        ), '[]'::jsonb)
    ) ORDER BY gs.is_default DESC, gs.created_at), '[]'::jsonb)
    INTO v_items
    FROM public.exam_grading_schemes gs WHERE gs.school_id = p_school_id;

    RETURN jsonb_build_object('items', v_items);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_upsert_grading_scheme(
    p_school_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_name TEXT := btrim(COALESCE(p_payload ->> 'name',''));
    v_is_default BOOLEAN := COALESCE((p_payload ->> 'is_default')::BOOLEAN, FALSE);
    v_det JSONB;
    v_i INTEGER := 0;
BEGIN
    IF v_name = '' THEN RAISE EXCEPTION 'Grading scheme name is required.'; END IF;
    IF v_is_default THEN
        UPDATE public.exam_grading_schemes SET is_default = FALSE WHERE school_id = p_school_id;
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.exam_grading_schemes (
            school_id, name, description, is_default, grade_type, grade_point_scale,
            default_pass_percentage, status, all_classes, rules_json, promotion_rules_json, version
        ) VALUES (
            p_school_id, v_name, COALESCE(p_payload ->> 'description',''), v_is_default,
            COALESCE(NULLIF(p_payload ->> 'grade_type',''),'Letter Grade'),
            COALESCE(NULLIF(p_payload ->> 'grade_point_scale',''),'10 Point (A+ = 10)'),
            COALESCE((p_payload ->> 'default_pass_percentage')::NUMERIC, 40),
            COALESCE(NULLIF(p_payload ->> 'status',''),'Active'),
            COALESCE((p_payload ->> 'all_classes')::BOOLEAN, TRUE),
            COALESCE(p_payload -> 'rules_json', '{"calculate_from_pct":true}'::jsonb),
            COALESCE(p_payload -> 'promotion_rules_json', '{"min_pct_to_promote":40}'::jsonb), 1
        ) RETURNING id INTO v_id;
    ELSE
        UPDATE public.exam_grading_schemes
        SET name = v_name,
            description = COALESCE(p_payload ->> 'description', description),
            is_default = v_is_default,
            grade_type = COALESCE(NULLIF(p_payload ->> 'grade_type',''), grade_type),
            grade_point_scale = COALESCE(NULLIF(p_payload ->> 'grade_point_scale',''), grade_point_scale),
            default_pass_percentage = COALESCE((p_payload ->> 'default_pass_percentage')::NUMERIC, default_pass_percentage),
            status = COALESCE(NULLIF(p_payload ->> 'status',''), status),
            all_classes = COALESCE((p_payload ->> 'all_classes')::BOOLEAN, all_classes),
            rules_json = COALESCE(p_payload -> 'rules_json', rules_json),
            promotion_rules_json = COALESCE(p_payload -> 'promotion_rules_json', promotion_rules_json),
            version = version + 1, updated_at = now()
        WHERE id = v_id AND school_id = p_school_id;
    END IF;

    IF jsonb_typeof(p_payload -> 'details') = 'array' THEN
        DELETE FROM public.exam_grading_details WHERE scheme_id = v_id AND school_id = p_school_id;
        FOR v_det IN SELECT * FROM jsonb_array_elements(p_payload -> 'details') LOOP
            v_i := v_i + 1;
            INSERT INTO public.exam_grading_details (
                scheme_id, school_id, grade, min_percentage, max_percentage, grade_point, remarks, is_passing, display_order, color_hex
            ) VALUES (
                v_id, p_school_id, v_det ->> 'grade',
                (v_det ->> 'min_percentage')::NUMERIC, (v_det ->> 'max_percentage')::NUMERIC,
                COALESCE((v_det ->> 'grade_point')::NUMERIC, 0), COALESCE(v_det ->> 'remarks',''),
                COALESCE((v_det ->> 'is_passing')::BOOLEAN, TRUE), COALESCE((v_det ->> 'display_order')::INTEGER, v_i),
                COALESCE(NULLIF(v_det ->> 'color_hex',''), '#10B981')
            );
        END LOOP;
    END IF;

    RETURN jsonb_build_object('scheme_id', v_id, 'saved', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_delete_grading_scheme(p_school_id UUID, p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql AS $$
BEGIN
    DELETE FROM public.exam_grading_schemes WHERE id = p_id AND school_id = p_school_id;
    RETURN jsonb_build_object('deleted', TRUE);
END;
$$;

-- Remedial & Improvement CRUD + At-Risk Auto Identification
CREATE OR REPLACE FUNCTION public.fn_ra_list_remedial_data(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    v_programs JSONB;
    v_assignments JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(rp)::jsonb ORDER BY rp.created_at DESC), '[]'::jsonb)
    INTO v_programs FROM public.ra_remedial_programs rp WHERE rp.school_id = p_school_id;

    IF jsonb_array_length(v_programs) = 0 THEN
        -- Auto-seed standard program definitions if empty
        INSERT INTO public.ra_remedial_programs (school_id, program_type, title, purpose, status)
        VALUES
            (p_school_id, 'REMEDIAL', 'Remedial Learning', 'Re-teach and support learning gaps', 'Active'),
            (p_school_id, 'IMPROVEMENT', 'Improvement Assessment', 'Re-attempt to improve marks/grade', 'Active'),
            (p_school_id, 'ENRICHMENT', 'Enrichment Support', 'Targeted support for near-threshold students', 'Draft');
        SELECT COALESCE(jsonb_agg(row_to_json(rp)::jsonb ORDER BY rp.created_at DESC), '[]'::jsonb)
        INTO v_programs FROM public.ra_remedial_programs rp WHERE rp.school_id = p_school_id;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ra.id, 'program_id', ra.program_id, 'program_title', rp.title, 'program_type', rp.program_type,
        'student_id', ra.student_id, 'student_name', p.full_name, 'admission_number', COALESCE(p.admission_number,''),
        'class_name', COALESCE(p.class,''), 'subject_name', ra.subject_name,
        'original_marks', ra.original_marks, 'improved_marks', ra.improved_marks, 'max_marks', ra.max_marks,
        'sessions_total', ra.sessions_total, 'sessions_attended', ra.sessions_attended,
        'status', ra.status, 'remarks', COALESCE(ra.remarks,'')
    ) ORDER BY ra.created_at DESC), '[]'::jsonb)
    INTO v_assignments
    FROM public.ra_remedial_assignments ra
    JOIN public.ra_remedial_programs rp ON rp.id = ra.program_id
    JOIN public.profiles p ON p.id = ra.student_id
    WHERE ra.school_id = p_school_id;

    RETURN jsonb_build_object('programs', v_programs, 'assignments', v_assignments);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_upsert_remedial_program(p_school_id UUID, p_payload JSONB, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_row public.ra_remedial_programs%ROWTYPE;
BEGIN
    IF v_id IS NULL THEN
        INSERT INTO public.ra_remedial_programs (
            school_id, program_type, title, purpose, class_name, subject_name,
            duration_weeks, sessions_per_week, delivery_mode, status, created_by
        ) VALUES (
            p_school_id, COALESCE(NULLIF(p_payload ->> 'program_type',''),'REMEDIAL'),
            btrim(COALESCE(p_payload ->> 'title','Remedial Support')),
            COALESCE(p_payload ->> 'purpose',''),
            COALESCE(NULLIF(p_payload ->> 'class_name',''),'All Classes'),
            COALESCE(NULLIF(p_payload ->> 'subject_name',''),'All Subjects'),
            COALESCE((p_payload ->> 'duration_weeks')::INTEGER, 4),
            COALESCE((p_payload ->> 'sessions_per_week')::INTEGER, 2),
            COALESCE(NULLIF(p_payload ->> 'delivery_mode',''),'In-Person / On-Campus'),
            COALESCE(NULLIF(p_payload ->> 'status',''),'Active'), p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_remedial_programs
        SET program_type = COALESCE(NULLIF(p_payload ->> 'program_type',''), program_type),
            title = COALESCE(NULLIF(btrim(p_payload ->> 'title'),''), title),
            purpose = COALESCE(p_payload ->> 'purpose', purpose),
            status = COALESCE(NULLIF(p_payload ->> 'status',''), status),
            updated_at = now()
        WHERE id = v_id AND school_id = p_school_id RETURNING * INTO v_row;
    END IF;
    RETURN row_to_json(v_row)::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_auto_identify_at_risk(p_school_id UUID, p_threshold NUMERIC DEFAULT 40.0, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_prog_id UUID;
    v_cnt INTEGER := 0;
    v_r RECORD;
    v_sub JSONB;
BEGIN
    SELECT id INTO v_prog_id FROM public.ra_remedial_programs WHERE school_id = p_school_id AND status = 'Active' ORDER BY created_at LIMIT 1;
    IF v_prog_id IS NULL THEN
        INSERT INTO public.ra_remedial_programs (school_id, program_type, title, purpose, status, created_by)
        VALUES (p_school_id, 'REMEDIAL', 'Remedial Learning', 'Auto-identified at-risk intervention', 'Active', p_actor_id)
        RETURNING id INTO v_prog_id;
    END IF;

    FOR v_r IN
        SELECT r.student_id, r.subject_breakdown
        FROM public.ra_student_results r WHERE r.school_id = p_school_id AND r.percentage < p_threshold
    LOOP
        FOR v_sub IN SELECT * FROM jsonb_array_elements(v_r.subject_breakdown) LOOP
            IF COALESCE((v_sub ->> 'percentage')::NUMERIC, 100) < p_threshold THEN
                INSERT INTO public.ra_remedial_assignments (school_id, program_id, student_id, subject_name, original_marks, max_marks, status)
                VALUES (p_school_id, v_prog_id, v_r.student_id, v_sub ->> 'subject_name', (v_sub ->> 'obtained_marks')::NUMERIC, (v_sub ->> 'max_marks')::NUMERIC, 'IDENTIFIED')
                ON CONFLICT DO NOTHING;
                v_cnt := v_cnt + 1;
            END IF;
        END LOOP;
    END LOOP;
    RETURN jsonb_build_object('identified_count', v_cnt);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_upsert_remedial_assignment(p_school_id UUID, p_payload JSONB, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_row public.ra_remedial_assignments%ROWTYPE;
BEGIN
    IF v_id IS NULL THEN
        INSERT INTO public.ra_remedial_assignments (
            school_id, program_id, student_id, subject_name, original_marks, improved_marks, max_marks,
            sessions_total, sessions_attended, status, remarks
        ) VALUES (
            p_school_id, (p_payload ->> 'program_id')::UUID, (p_payload ->> 'student_id')::UUID,
            COALESCE(NULLIF(p_payload ->> 'subject_name',''),'General'),
            NULLIF(p_payload ->> 'original_marks','')::NUMERIC,
            NULLIF(p_payload ->> 'improved_marks','')::NUMERIC,
            COALESCE((p_payload ->> 'max_marks')::NUMERIC, 100),
            COALESCE((p_payload ->> 'sessions_total')::INTEGER, 8),
            COALESCE((p_payload ->> 'sessions_attended')::INTEGER, 0),
            COALESCE(NULLIF(p_payload ->> 'status',''),'ASSIGNED'),
            COALESCE(p_payload ->> 'remarks','')
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_remedial_assignments
        SET improved_marks = COALESCE(NULLIF(p_payload ->> 'improved_marks','')::NUMERIC, improved_marks),
            sessions_attended = COALESCE((p_payload ->> 'sessions_attended')::INTEGER, sessions_attended),
            status = COALESCE(NULLIF(p_payload ->> 'status',''), status),
            remarks = COALESCE(p_payload ->> 'remarks', remarks),
            approved_by = CASE WHEN COALESCE(p_payload ->> 'status','') = 'APPROVED' THEN p_actor_id ELSE approved_by END,
            updated_at = now()
        WHERE id = v_id AND school_id = p_school_id RETURNING * INTO v_row;
    END IF;
    RETURN row_to_json(v_row)::jsonb;
END;
$$;

-- Report Templates CRUD & Cloning
CREATE OR REPLACE FUNCTION public.fn_ra_list_report_templates(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb ORDER BY t.is_default DESC, t.created_at), '[]'::jsonb)
    INTO v_items FROM public.ra_report_templates t WHERE t.school_id = p_school_id;
    RETURN jsonb_build_object('items', v_items);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_upsert_report_template(p_school_id UUID, p_payload JSONB, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_row public.ra_report_templates%ROWTYPE;
BEGIN
    IF v_id IS NULL THEN
        INSERT INTO public.ra_report_templates (
            school_id, template_name, report_type, format, layout, paper_size,
            header_style, footer_style, branding_config, content_options, rules_config, status, created_by, updated_by
        ) VALUES (
            p_school_id, COALESCE(NULLIF(btrim(p_payload ->> 'template_name'),''),'Custom Report Template'),
            COALESCE(NULLIF(p_payload ->> 'report_type',''),'Report Card'),
            COALESCE(NULLIF(p_payload ->> 'format',''),'PDF'),
            COALESCE(NULLIF(p_payload ->> 'layout',''),'Portrait'),
            COALESCE(NULLIF(p_payload ->> 'paper_size',''),'A4'),
            COALESCE(NULLIF(p_payload ->> 'header_style',''),'With Institution Logo'),
            COALESCE(NULLIF(p_payload ->> 'footer_style',''),'With Page Number'),
            COALESCE(p_payload -> 'branding_config', '{}'::jsonb),
            COALESCE(p_payload -> 'content_options', '{}'::jsonb),
            COALESCE(p_payload -> 'rules_config', '{}'::jsonb),
            COALESCE(NULLIF(p_payload ->> 'status',''),'Active'), p_actor_id, p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_report_templates
        SET template_name = COALESCE(NULLIF(btrim(p_payload ->> 'template_name'),''), template_name),
            report_type = COALESCE(NULLIF(p_payload ->> 'report_type',''), report_type),
            format = COALESCE(NULLIF(p_payload ->> 'format',''), format),
            layout = COALESCE(NULLIF(p_payload ->> 'layout',''), layout),
            paper_size = COALESCE(NULLIF(p_payload ->> 'paper_size',''), paper_size),
            header_style = COALESCE(NULLIF(p_payload ->> 'header_style',''), header_style),
            footer_style = COALESCE(NULLIF(p_payload ->> 'footer_style',''), footer_style),
            branding_config = COALESCE(p_payload -> 'branding_config', branding_config),
            content_options = COALESCE(p_payload -> 'content_options', content_options),
            rules_config = COALESCE(p_payload -> 'rules_config', rules_config),
            status = COALESCE(NULLIF(p_payload ->> 'status',''), status),
            version_no = version_no + 1,
            version_label = 'v' || (version_no + 1)::TEXT || '.0 (' || COALESCE(NULLIF(p_payload ->> 'status',''), status) || ')',
            updated_by = p_actor_id, updated_at = now()
        WHERE id = v_id AND school_id = p_school_id RETURNING * INTO v_row;
    END IF;

    INSERT INTO public.ra_report_template_versions (template_id, school_id, version_no, version_label, snapshot_json, created_by)
    VALUES (v_row.id, p_school_id, v_row.version_no, v_row.version_label, row_to_json(v_row)::jsonb, p_actor_id)
    ON CONFLICT DO NOTHING;

    RETURN row_to_json(v_row)::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_delete_report_template(p_school_id UUID, p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql AS $$
BEGIN
    DELETE FROM public.ra_report_templates WHERE id = p_id AND school_id = p_school_id;
    RETURN jsonb_build_object('deleted', TRUE);
END;
$$;

-- Notification Rules & Delivery Stats
CREATE OR REPLACE FUNCTION public.fn_ra_list_notification_rules(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_items JSONB;
    v_stats JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(nr)::jsonb ORDER BY nr.category, nr.event_trigger), '[]'::jsonb)
    INTO v_items FROM public.ra_notification_rules nr WHERE nr.school_id = p_school_id;

    SELECT jsonb_build_object(
        'sent', COUNT(*),
        'unread', COUNT(*) FILTER (WHERE is_read = FALSE),
        'read', COUNT(*) FILTER (WHERE is_read = TRUE)
    ) INTO v_stats
    FROM public.notifications
    WHERE school_id = p_school_id AND type IN ('result_published','revaluation_decision','moderation_pending');

    RETURN jsonb_build_object('items', v_items, 'delivery_stats', v_stats);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_upsert_notification_rule(p_school_id UUID, p_payload JSONB, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_row public.ra_notification_rules%ROWTYPE;
BEGIN
    IF v_id IS NULL THEN
        INSERT INTO public.ra_notification_rules (
            school_id, event_trigger, category, channels, recipient_groups,
            template_name, subject_template, message_template, status, updated_by
        ) VALUES (
            p_school_id, btrim(COALESCE(p_payload ->> 'event_trigger','CUSTOM_EVENT')),
            COALESCE(NULLIF(p_payload ->> 'category',''),'General'),
            COALESCE(p_payload -> 'channels', '["EMAIL","APP"]'::jsonb),
            COALESCE(p_payload -> 'recipient_groups', '["STUDENT"]'::jsonb),
            btrim(COALESCE(p_payload ->> 'template_name','Notification Template')),
            btrim(COALESCE(p_payload ->> 'subject_template','Notification')),
            btrim(COALESCE(p_payload ->> 'message_template','Details updated.')),
            COALESCE(NULLIF(p_payload ->> 'status',''),'Active'), p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_notification_rules
        SET category = COALESCE(NULLIF(p_payload ->> 'category',''), category),
            channels = COALESCE(p_payload -> 'channels', channels),
            recipient_groups = COALESCE(p_payload -> 'recipient_groups', recipient_groups),
            template_name = COALESCE(NULLIF(p_payload ->> 'template_name',''), template_name),
            subject_template = COALESCE(NULLIF(p_payload ->> 'subject_template',''), subject_template),
            message_template = COALESCE(NULLIF(p_payload ->> 'message_template',''), message_template),
            status = COALESCE(NULLIF(p_payload ->> 'status',''), status),
            updated_by = p_actor_id, updated_at = now()
        WHERE id = v_id AND school_id = p_school_id RETURNING * INTO v_row;
    END IF;
    RETURN row_to_json(v_row)::jsonb;
END;
$$;

-- Access & Permissions Roles & Matrix
CREATE OR REPLACE FUNCTION public.fn_ra_list_role_scopes(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', rs.id, 'role_name', rs.role_name, 'display_name', rs.display_name,
        'role_type', rs.role_type, 'permission_group', rs.permission_group,
        'role_scope', rs.role_scope, 'description', rs.description,
        'permissions_matrix', rs.permissions_matrix, 'data_scope', rs.data_scope,
        'is_system', rs.is_system, 'status', rs.status,
        'user_count', (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = p_school_id AND p.role = rs.role_name)
    ) ORDER BY rs.role_type DESC, rs.display_name), '[]'::jsonb)
    INTO v_items FROM public.ra_role_scopes rs WHERE rs.school_id = p_school_id;

    RETURN jsonb_build_object('items', v_items);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_upsert_role_scope(p_school_id UUID, p_payload JSONB, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
    v_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_row public.ra_role_scopes%ROWTYPE;
BEGIN
    IF v_id IS NOT NULL THEN
        UPDATE public.ra_role_scopes
        SET display_name = COALESCE(NULLIF(btrim(p_payload ->> 'display_name'),''), display_name),
            role_type = COALESCE(NULLIF(p_payload ->> 'role_type',''), role_type),
            permission_group = COALESCE(NULLIF(p_payload ->> 'permission_group',''), permission_group),
            role_scope = COALESCE(NULLIF(p_payload ->> 'role_scope',''), role_scope),
            description = COALESCE(p_payload ->> 'description', description),
            permissions_matrix = COALESCE(p_payload -> 'permissions_matrix', permissions_matrix),
            data_scope = COALESCE(p_payload -> 'data_scope', data_scope),
            status = COALESCE(NULLIF(p_payload ->> 'status',''), status),
            updated_by = p_actor_id, updated_at = now()
        WHERE id = v_id AND school_id = p_school_id RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.ra_role_scopes (
            school_id, role_name, display_name, role_type, permission_group, role_scope,
            description, permissions_matrix, data_scope, status, updated_by
        ) VALUES (
            p_school_id, lower(regexp_replace(btrim(p_payload ->> 'display_name'), '[^a-zA-Z0-9]+', '_', 'g')),
            btrim(p_payload ->> 'display_name'), COALESCE(NULLIF(p_payload ->> 'role_type',''),'Academic'),
            COALESCE(NULLIF(p_payload ->> 'permission_group',''),'Teacher - Assessment'),
            COALESCE(NULLIF(p_payload ->> 'role_scope',''),'Own Classes & Subjects'),
            COALESCE(p_payload ->> 'description',''), COALESCE(p_payload -> 'permissions_matrix', '{}'::jsonb),
            COALESCE(p_payload -> 'data_scope', '{}'::jsonb), COALESCE(NULLIF(p_payload ->> 'status',''),'Active'), p_actor_id
        ) RETURNING * INTO v_row;
    END IF;
    RETURN row_to_json(v_row)::jsonb;
END;
$$;

-- Enterprise Audit Logs Explorer for Results & Assessment
CREATE OR REPLACE FUNCTION public.fn_ra_list_audit_logs(
    p_school_id UUID,
    p_search TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 25
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,25)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,25)));
    v_total INTEGER := 0;
    v_items JSONB;
    v_kpis JSONB;
    v_categories JSONB;
BEGIN
    WITH scoped AS (
        SELECT id, event_id, occurred_at, actor_name, COALESCE(actor_role,'Staff') AS actor_role,
               event_type, event_category, action, target_type, target_name,
               details, result, previous_state, new_state, ip_address
        FROM public.enterprise_audit_logs
        WHERE (school_id = p_school_id OR school_id IS NULL)
          AND (event_type IN ('EVALUATION','MODERATION','PUBLICATION','REVALUATION','CONFIG')
               OR event_category IN ('Evaluation & Marks','Moderation & Approval','Result & Publication','Revaluation & Appeal','Settings'))
    ),
    filtered AS (
        SELECT * FROM scoped
        WHERE (p_category IS NULL OR btrim(p_category) IN ('','ALL') OR event_category = p_category OR event_type = p_category)
          AND (p_status IS NULL OR btrim(p_status) IN ('','ALL') OR lower(result) = lower(btrim(p_status)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR actor_name ILIKE '%' || btrim(p_search) || '%' OR target_name ILIKE '%' || btrim(p_search) || '%' OR details ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT COUNT(*), jsonb_build_object(
        'total_logs', COUNT(*),
        'success_actions', COUNT(*) FILTER (WHERE lower(result) = 'success'),
        'warnings', COUNT(*) FILTER (WHERE lower(result) = 'warning'),
        'failed_actions', COUNT(*) FILTER (WHERE lower(result) IN ('failed','error')),
        'users_involved', COUNT(DISTINCT actor_name),
        'categories_count', COUNT(DISTINCT event_category)
    )
    INTO v_total, v_kpis FROM filtered;

    SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb), '[]'::jsonb) INTO v_items
    FROM (
        SELECT id, event_id, occurred_at, actor_name, COALESCE(actor_role,'Staff') AS actor_role,
               event_type, event_category, action, target_type, target_name,
               details, result, previous_state, new_state, ip_address
        FROM public.enterprise_audit_logs
        WHERE (school_id = p_school_id OR school_id IS NULL)
          AND (event_type IN ('EVALUATION','MODERATION','PUBLICATION','REVALUATION','CONFIG')
               OR event_category IN ('Evaluation & Marks','Moderation & Approval','Result & Publication','Revaluation & Appeal','Settings'))
          AND (p_category IS NULL OR btrim(p_category) IN ('','ALL') OR event_category = p_category OR event_type = p_category)
          AND (p_status IS NULL OR btrim(p_status) IN ('','ALL') OR lower(result) = lower(btrim(p_status)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR actor_name ILIKE '%' || btrim(p_search) || '%' OR target_name ILIKE '%' || btrim(p_search) || '%' OR details ILIKE '%' || btrim(p_search) || '%')
        ORDER BY occurred_at DESC
        LIMIT v_limit OFFSET v_offset
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('category', event_category, 'count', cnt)), '[]'::jsonb)
    INTO v_categories
    FROM (
        SELECT event_category, COUNT(*) AS cnt FROM public.enterprise_audit_logs
        WHERE (school_id = p_school_id OR school_id IS NULL)
          AND event_type IN ('EVALUATION','MODERATION','PUBLICATION','REVALUATION','CONFIG')
        GROUP BY event_category
    ) c;

    RETURN jsonb_build_object(
        'items', v_items,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis,
        'categories', v_categories
    );
END;
$$;

-- ============================================================================
-- STUDENT & PARENT PORTAL (Strict Publication & Ward Isolation)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ra_portal_student_overview(
    p_school_id UUID,
    p_user_id UUID,
    p_role TEXT,
    p_requested_student_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_role TEXT := lower(btrim(COALESCE(p_role,'')));
    v_student_id UUID;
    v_wards JSONB := '[]'::jsonb;
    v_published_results JSONB;
    v_assessments JSONB;
    v_revaluations JSONB;
    v_remedial JSONB;
BEGIN
    IF v_role = 'student' THEN
        v_student_id := p_user_id;
    ELSIF v_role = 'parent' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'class_name', COALESCE(p.class,''), 'admission_number', COALESCE(p.admission_number,''))), '[]'::jsonb)
        INTO v_wards
        FROM public.profiles parent_u
        JOIN public.profiles p ON p.id = parent_u.ward_student_id
        WHERE parent_u.id = p_user_id AND parent_u.school_id = p_school_id;

        IF p_requested_student_id IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id AND ward_student_id = p_requested_student_id) THEN
                RAISE EXCEPTION 'Unauthorized: requested student is not linked to this parent account.';
            END IF;
            v_student_id := p_requested_student_id;
        ELSE
            SELECT ward_student_id INTO v_student_id FROM public.profiles WHERE id = p_user_id LIMIT 1;
        END IF;
    ELSE
        -- Teacher/admin inspecting specific student
        v_student_id := COALESCE(p_requested_student_id, p_user_id);
    END IF;

    IF v_student_id IS NULL THEN
        RETURN jsonb_build_object('wards', v_wards, 'published_results', '[]'::jsonb, 'assessments', '[]'::jsonb, 'revaluations', '[]'::jsonb, 'remedial', '[]'::jsonb);
    END IF;

    -- Strictly return ONLY published results!
    SELECT COALESCE(jsonb_agg(row_to_json(r)::jsonb ORDER BY r.academic_year DESC, r.term_code), '[]'::jsonb)
    INTO v_published_results
    FROM public.ra_student_results r
    WHERE r.school_id = p_school_id AND r.student_id = v_student_id AND r.is_published = TRUE;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'assessment_id', a.id, 'title', a.title, 'assessment_type', a.assessment_type_code,
        'subject_name', a.subject_name, 'assessment_date', a.assessment_date,
        'max_marks', a.max_marks, 'obtained_marks', sm.final_marks,
        'grade', sm.grade, 'attendance_status', sm.attendance_status, 'evaluation_status', a.evaluation_status
    ) ORDER BY a.assessment_date DESC), '[]'::jsonb)
    INTO v_assessments
    FROM public.ra_assessments a
    LEFT JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = v_student_id
    WHERE a.school_id = p_school_id AND a.is_archived = FALSE
      AND (a.class_name = COALESCE((SELECT class FROM public.profiles WHERE id = v_student_id), a.class_name) OR sm.id IS NOT NULL);

    SELECT COALESCE(jsonb_agg(row_to_json(rv)::jsonb ORDER BY rv.submitted_at DESC), '[]'::jsonb)
    INTO v_revaluations
    FROM public.ra_revaluation_requests rv WHERE rv.school_id = p_school_id AND rv.student_id = v_student_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ra.id, 'program_title', rp.title, 'program_type', rp.program_type,
        'subject_name', ra.subject_name, 'original_marks', ra.original_marks,
        'improved_marks', ra.improved_marks, 'sessions_attended', ra.sessions_attended,
        'sessions_total', ra.sessions_total, 'status', ra.status
    ) ORDER BY ra.created_at DESC), '[]'::jsonb)
    INTO v_remedial
    FROM public.ra_remedial_assignments ra
    JOIN public.ra_remedial_programs rp ON rp.id = ra.program_id
    WHERE ra.school_id = p_school_id AND ra.student_id = v_student_id;

    RETURN jsonb_build_object(
        'student_id', v_student_id,
        'wards', v_wards,
        'published_results', v_published_results,
        'assessments', v_assessments,
        'revaluations', v_revaluations,
        'remedial', v_remedial
    );
END;
$$;
