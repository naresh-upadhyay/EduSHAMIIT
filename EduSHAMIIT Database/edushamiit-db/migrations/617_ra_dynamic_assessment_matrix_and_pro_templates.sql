-- ============================================================================
-- Migration 617: Dynamic Multi-Assessment Matrix & Executive CBSE/HEI Templates
-- 1. Fixes fn_ra_get_result_detail so marksheet_matrix.columns contains ONLY
--    assessment types actually included/evaluated in the active calculation
--    (v_included_ids / date range / FY), eliminating phantom empty columns.
-- 2. Filters unevaluated 0-max subjects when selective assessments are chosen
--    so Total Max/Obtained matches Final % cleanly.
-- 3. Upgrades Studio showcase templates to executive CBSE/ICSE/University/Coaching
--    multi-assessment formats with Part I (Scholastic Multi-Assessment Matrix),
--    Part II (Co-Scholastic & Discipline Matrix), Grading Scale Legend,
--    Detailed Attendance Breakdown, Remarks, Conditional Honors & 3-Role Seals.
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.fn_ra_get_result_detail(
    p_school_id uuid,
    p_result_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_res RECORD;
    v_versions JSONB;
    v_revals JSONB;
    v_remedial JSONB;
    v_school JSONB;
    v_template JSONB;
    v_attendance JSONB;
    v_class_id UUID;
    v_section_id UUID;
    v_fy TEXT;
    v_scheme_id UUID;
    v_min_pass NUMERIC := 40.0;
    v_included_ids UUID[] := NULL;
    v_date_from DATE := NULL;
    v_date_to DATE := NULL;
    v_tpl_id UUID := NULL;
    v_att_total INTEGER := 0;
    v_att_present INTEGER := 0;
    v_columns JSONB;
    v_rows JSONB;
    v_has_grace BOOLEAN := FALSE;
    v_total_grace NUMERIC := 0;
    v_immutable_doc JSONB;
BEGIN
    SELECT r.*, p.full_name AS student_name, p.admission_number, p.email, p.roll_number,
           p.father_name, p.mother_name, p.date_of_birth, p.gender, COALESCE(p.avatar_url, '') AS avatar_url
    INTO v_res
    FROM public.ra_student_results r
    JOIN public.profiles p ON p.id = r.student_id
    WHERE r.id = p_result_id AND r.school_id = p_school_id;

    IF v_res.id IS NULL THEN
        RAISE EXCEPTION 'Student result record not found.';
    END IF;

    v_fy := COALESCE(public.fn_ra_normalize_fy(v_res.academic_year), '2026-27');
    v_scheme_id := v_res.grading_scheme_id;

    SELECT COALESCE((general_settings ->> 'min_pass_percentage')::NUMERIC, 40.0)
    INTO v_min_pass FROM public.ra_module_settings WHERE school_id = p_school_id LIMIT 1;

    IF v_res.calculation_config_snapshot ? 'included_assessment_ids'
       AND jsonb_typeof(v_res.calculation_config_snapshot -> 'included_assessment_ids') = 'array' THEN
        SELECT ARRAY(SELECT (elem #>> '{}')::UUID FROM jsonb_array_elements(v_res.calculation_config_snapshot -> 'included_assessment_ids') elem) INTO v_included_ids;
    END IF;
    v_date_from := NULLIF(BTRIM(COALESCE(v_res.calculation_config_snapshot ->> 'date_from', '')), '')::DATE;
    v_date_to := NULLIF(BTRIM(COALESCE(v_res.calculation_config_snapshot ->> 'date_to', '')), '')::DATE;
    IF NULLIF(BTRIM(COALESCE(v_res.calculation_config_snapshot ->> 'template_id', '')), '') IS NOT NULL THEN
        BEGIN
            v_tpl_id := (v_res.calculation_config_snapshot ->> 'template_id')::UUID;
        EXCEPTION WHEN OTHERS THEN
            v_tpl_id := NULL;
        END;
    END IF;

    SELECT row_to_json(gd)::jsonb INTO v_immutable_doc
    FROM public.ra_generated_documents gd
    WHERE gd.result_id = v_res.id AND gd.school_id = p_school_id AND gd.result_version_no = v_res.current_version_no AND gd.status = 'GENERATED'
    ORDER BY gd.generated_at DESC LIMIT 1;

    IF v_tpl_id IS NULL THEN
        v_tpl_id := public.fn_ra_resolve_template_for_student(p_school_id, v_fy, v_res.class_name, v_res.section_name, NULL, COALESCE(v_res.assessment_type_code, 'ALL'));
    END IF;

    SELECT sca.class_id, sca.section_id
    INTO v_class_id, v_section_id
    FROM public.student_class_assignments sca
    WHERE sca.student_id = v_res.student_id AND sca.school_id = p_school_id AND COALESCE(sca.status, 'ACTIVE') = 'ACTIVE'
    ORDER BY sca.assigned_at DESC NULLS LAST LIMIT 1;

    IF v_class_id IS NULL THEN
        SELECT id INTO v_class_id FROM public.academic_classes
        WHERE school_id = p_school_id AND LOWER(name) = LOWER(v_res.class_name) AND deleted_at IS NULL LIMIT 1;
    END IF;
    IF v_section_id IS NULL THEN
        SELECT id INTO v_section_id FROM public.academic_sections
        WHERE school_id = p_school_id AND (v_class_id IS NULL OR class_id = v_class_id)
          AND (LOWER(name) = LOWER(v_res.section_name) OR LOWER(v_res.section_name) LIKE '%' || LOWER(name))
          AND deleted_at IS NULL LIMIT 1;
    END IF;

    SELECT jsonb_build_object('id', id, 'name', name, 'address', COALESCE(address, ''), 'phone', COALESCE(phone, ''), 'board', COALESCE(board, 'CBSE'), 'logo_url', COALESCE(logo_url, ''))
    INTO v_school FROM public.schools WHERE id = p_school_id;

    IF v_tpl_id IS NOT NULL THEN
        SELECT row_to_json(t)::jsonb INTO v_template
        FROM public.ra_report_templates t WHERE t.id = v_tpl_id AND t.school_id = p_school_id LIMIT 1;
    END IF;
    IF v_template IS NULL THEN
        SELECT row_to_json(t)::jsonb INTO v_template
        FROM public.ra_report_templates t
        WHERE t.school_id = p_school_id AND t.deleted_at IS NULL AND t.status IN ('Active','Published')
        ORDER BY t.is_default DESC, t.updated_at DESC LIMIT 1;
    END IF;

    SELECT COUNT(*), COUNT(*) FILTER (WHERE UPPER(status) IN ('PRESENT', 'LATE', 'HALF_DAY', 'EXCUSED'))
    INTO v_att_total, v_att_present FROM public.attendance_daily_records WHERE school_id = p_school_id AND student_id = v_res.student_id;

    IF v_att_total = 0 THEN
        SELECT COUNT(*), COUNT(*) FILTER (WHERE UPPER(status) IN ('PRESENT', 'LATE', 'HALF_DAY', 'EXCUSED'))
        INTO v_att_total, v_att_present FROM public.attendance WHERE school_id = p_school_id AND student_id = v_res.student_id;
    END IF;

    v_attendance := jsonb_build_object(
        'present_days', v_att_present, 'total_days', v_att_total,
        'absent_days', GREATEST(0, v_att_total - v_att_present),
        'percentage', CASE WHEN v_att_total > 0 THEN ROUND((v_att_present::NUMERIC / v_att_total) * 100.0, 1) ELSE v_res.attendance_pct END
    );

    SELECT COALESCE(jsonb_agg(row_to_json(v)::jsonb ORDER BY v.version_no DESC), '[]'::jsonb)
    INTO v_versions FROM public.ra_student_result_versions v WHERE v.result_id = v_res.id;

    SELECT COALESCE(jsonb_agg(row_to_json(rv)::jsonb ORDER BY rv.submitted_at DESC), '[]'::jsonb)
    INTO v_revals FROM public.ra_revaluation_requests rv WHERE rv.student_id = v_res.student_id AND rv.school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(row_to_json(ra)::jsonb ORDER BY ra.created_at DESC), '[]'::jsonb)
    INTO v_remedial FROM public.ra_remedial_assignments ra WHERE ra.student_id = v_res.student_id AND ra.school_id = p_school_id;

    WITH assigned_subs AS (
        SELECT DISTINCT ON (LOWER(BTRIM(s.name)))
               s.id AS subject_id, BTRIM(s.name) AS subject_name, COALESCE(s.code, '') AS subject_code,
               COALESCE(s.periods_per_week, 4) AS credits, TRUE AS is_assigned
        FROM public.class_subject_assignments csa
        JOIN public.academic_subjects s ON s.id = csa.subject_id AND s.deleted_at IS NULL
        WHERE csa.school_id = p_school_id AND v_class_id IS NOT NULL AND csa.class_id = v_class_id
          AND (csa.section_id IS NULL OR v_section_id IS NULL OR csa.section_id = v_section_id)
          AND UPPER(COALESCE(csa.status, 'ACTIVE')) = 'ACTIVE' AND UPPER(COALESCE(s.status, 'ACTIVE')) = 'ACTIVE'
          AND (csa.academic_year IS NULL OR public.fn_ra_normalize_fy(csa.academic_year) = v_fy)
        ORDER BY LOWER(BTRIM(s.name))
    ),
    evaluated_marks AS (
        SELECT a.id AS assessment_id, BTRIM(a.subject_name) AS subject_name, a.assessment_type_code AS type_code,
               COALESCE(sm.obtained_marks, 0) AS obtained_marks, COALESCE(sm.grace_marks, 0) AS grace_marks,
               LEAST(a.max_marks, COALESCE(sm.obtained_marks, 0) + COALESCE(sm.grace_marks, 0)) AS final_marks,
               a.max_marks, COALESCE(sm.attendance_status, 'PRESENT') AS attendance_status
        FROM public.ra_assessments a
        JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = v_res.student_id
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND a.academic_year = v_fy
          AND (v_included_ids IS NULL OR a.id = ANY(v_included_ids))
          AND (v_date_from IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) >= v_date_from)
          AND (v_date_to IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) <= v_date_to)
    ),
    scope_type_stats AS (
        -- Only assessment types with evaluated marks in the active Configure & Calculate scope
        SELECT a.assessment_type_code AS type_code,
               ROUND(COALESCE(AVG(a.max_marks), 0), 1) AS avg_type_max
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND a.academic_year = v_fy
          AND LOWER(a.class_name) = LOWER(v_res.class_name)
          AND (v_included_ids IS NULL OR a.id = ANY(v_included_ids))
          AND (v_date_from IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) >= v_date_from)
          AND (v_date_to IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) <= v_date_to)
          AND EXISTS (SELECT 1 FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id)
        GROUP BY a.assessment_type_code
    ),
    class_benchmarks AS (
        SELECT LOWER(BTRIM(a.subject_name)) AS sub_key, ROUND(AVG(sm.percentage), 1) AS class_avg_pct, ROUND(MAX(sm.percentage), 1) AS class_highest_pct
        FROM public.ra_assessments a JOIN public.ra_student_marks sm ON sm.assessment_id = a.id
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND a.academic_year = v_fy AND LOWER(a.class_name) = LOWER(v_res.class_name)
          AND (v_included_ids IS NULL OR a.id = ANY(v_included_ids))
          AND (v_date_from IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) >= v_date_from)
          AND (v_date_to IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) <= v_date_to)
          AND COALESCE(sm.attendance_status, 'PRESENT') = 'PRESENT' AND sm.percentage IS NOT NULL
        GROUP BY LOWER(BTRIM(a.subject_name))
    ),
    all_subs AS (
        SELECT DISTINCT ON (LOWER(subject_name)) subject_id, subject_name, subject_code, credits, is_assigned
        FROM (
            SELECT subject_id, subject_name, subject_code, credits, is_assigned, 0 AS prio FROM assigned_subs
            UNION ALL
            SELECT NULL::UUID, subject_name, '', 4, FALSE, 1 AS prio FROM evaluated_marks
        ) u
        WHERE BTRIM(COALESCE(subject_name, '')) <> ''
          AND (
              v_included_ids IS NULL
              OR EXISTS (SELECT 1 FROM evaluated_marks em WHERE LOWER(em.subject_name) = LOWER(u.subject_name))
          )
        ORDER BY LOWER(subject_name), prio ASC
    ),
    col_types AS (
        SELECT tc.type_code, tc.label, tc.weightage_pct, tc.avg_type_max, tc.sort_order
        FROM (
            SELECT DISTINCT ON (t.type_code) t.type_code, t.type_name AS label,
                   COALESCE(wr.weightage_pct, t.default_weightage, 0) AS weightage_pct,
                   COALESCE(wr.is_included, t.include_in_final, TRUE) AS type_included,
                   sts.avg_type_max,
                   COALESCE(t.sort_order, 99) AS sort_order
            FROM public.ra_assessment_type_configs t
            JOIN scope_type_stats sts ON sts.type_code = t.type_code
            LEFT JOIN LATERAL (
                SELECT w.weightage_pct, w.is_included FROM public.ra_weightage_rules w
                WHERE w.school_id = p_school_id AND w.assessment_type_code = t.type_code
                  AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
                  AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_res.class_name))
                  AND (w.section_name IS NULL OR UPPER(w.section_name) IN ('ALL', 'ALL SECTIONS', '')
                       OR LOWER(w.section_name) = LOWER(v_res.section_name) OR LOWER(v_res.section_name) LIKE '%' || LOWER(w.section_name))
                  AND UPPER(COALESCE(w.subject_name, 'All Subjects')) IN ('ALL', 'ALL SUBJECTS')
                ORDER BY CASE WHEN LOWER(COALESCE(w.section_name, '')) NOT IN ('all', 'all sections', '') THEN 0 ELSE 1 END,
                         CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_res.class_name) THEN 0 ELSE 1 END, w.sort_order ASC NULLS LAST
                LIMIT 1
            ) wr ON TRUE
            WHERE t.school_id = p_school_id
        ) tc WHERE tc.weightage_pct > 0 AND tc.type_included = TRUE
    ),
    cell_agg AS (
        SELECT BTRIM(em.subject_name) AS sub_name, LOWER(em.subject_name) AS sub_key, em.type_code,
               ROUND(SUM(em.obtained_marks) FILTER (WHERE em.attendance_status = 'PRESENT'), 2) AS raw_obt_no_grace,
               ROUND(SUM(em.grace_marks) FILTER (WHERE em.attendance_status = 'PRESENT'), 2) AS grace_sum,
               ROUND(SUM(em.final_marks) FILTER (WHERE em.attendance_status = 'PRESENT'), 2) AS eff_obt,
               ROUND(SUM(em.max_marks) FILTER (WHERE em.attendance_status <> 'EXEMPTED'), 2) AS raw_max,
               COUNT(*) AS cnt, BOOL_OR(em.attendance_status = 'ABSENT') AS any_absent
        FROM evaluated_marks em GROUP BY BTRIM(em.subject_name), LOWER(em.subject_name), em.type_code
    ),
    cell_weighted AS (
        SELECT c.sub_key, c.type_code, COALESCE(c.raw_obt_no_grace, 0) AS raw_obt_no_grace, COALESCE(c.grace_sum, 0) AS grace_sum,
               COALESCE(c.eff_obt, 0) AS eff_obt, COALESCE(c.raw_max, 0) AS raw_max, c.cnt, c.any_absent,
               COALESCE(sub_wr.weightage_pct, ct.weightage_pct, 0) AS wt_pct, COALESCE(sub_wr.is_included, TRUE) AS cell_included,
               CASE WHEN COALESCE(c.raw_max, 0) > 0 THEN ROUND((COALESCE(c.raw_obt_no_grace, 0) / c.raw_max) * 100.0, 2) ELSE 0 END AS raw_pct,
               CASE WHEN COALESCE(c.raw_max, 0) > 0 THEN ROUND((COALESCE(c.eff_obt, 0) / c.raw_max) * 100.0, 2) ELSE 0 END AS eff_pct,
               CASE WHEN COALESCE(c.raw_max, 0) > 0 AND COALESCE(sub_wr.weightage_pct, ct.weightage_pct, 0) > 0
                    THEN ROUND(((COALESCE(c.eff_obt, 0) / c.raw_max) * COALESCE(sub_wr.weightage_pct, ct.weightage_pct, 0)), 2) ELSE 0 END AS weighted_marks
        FROM cell_agg c
        JOIN col_types ct ON ct.type_code = c.type_code
        LEFT JOIN LATERAL (
            SELECT w.weightage_pct, w.is_included FROM public.ra_weightage_rules w
            WHERE w.school_id = p_school_id AND w.assessment_type_code = c.type_code
              AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
              AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_res.class_name))
              AND (w.section_name IS NULL OR UPPER(w.section_name) IN ('ALL', 'ALL SECTIONS', '')
                   OR LOWER(w.section_name) = LOWER(v_res.section_name) OR LOWER(v_res.section_name) LIKE '%' || LOWER(w.section_name))
              AND (w.subject_name IS NULL OR UPPER(w.subject_name) IN ('ALL', 'ALL SUBJECTS') OR LOWER(w.subject_name) = c.sub_key)
            ORDER BY CASE WHEN LOWER(COALESCE(w.subject_name, '')) = c.sub_key THEN 0 ELSE 1 END,
                     CASE WHEN LOWER(COALESCE(w.section_name, '')) NOT IN ('all', 'all sections', '') THEN 0 ELSE 1 END,
                     CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_res.class_name) THEN 0 ELSE 1 END, w.sort_order ASC NULLS LAST
            LIMIT 1
        ) sub_wr ON TRUE
    ),
    row_totals AS (
        SELECT s.subject_id, s.subject_name, s.subject_code, s.credits, s.is_assigned,
               COALESCE((
                   SELECT jsonb_object_agg(cw.type_code, jsonb_build_object(
                       'raw_obtained', cw.raw_obt_no_grace, 'grace_marks', cw.grace_sum, 'effective_obtained', cw.eff_obt,
                       'raw_max', cw.raw_max, 'raw_percentage', cw.raw_pct, 'percentage', cw.eff_pct,
                       'weightage_pct', cw.wt_pct, 'weighted_score', cw.weighted_marks, 'assessments_count', cw.cnt, 'any_absent', cw.any_absent
                   ))
                   FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE
               ), '{}'::jsonb) AS cells,
               COALESCE((SELECT SUM(cw.raw_obt_no_grace) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 0) AS total_raw_obt,
               COALESCE((SELECT ROUND(SUM(cw.grace_sum), 2) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 0) AS total_grace,
               COALESCE((SELECT SUM(cw.raw_max) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 0) AS total_raw_max,
               (
                   SELECT CASE
                       WHEN SUM(cw.wt_pct) FILTER (WHERE cw.raw_max > 0 AND cw.wt_pct > 0 AND cw.cell_included = TRUE) > 0 THEN
                           ROUND(SUM(cw.eff_pct * cw.wt_pct) FILTER (WHERE cw.raw_max > 0 AND cw.wt_pct > 0 AND cw.cell_included = TRUE)
                                 / SUM(cw.wt_pct) FILTER (WHERE cw.raw_max > 0 AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 2)
                       ELSE NULL
                   END
                   FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name)
               ) AS final_pct,
               cb.class_avg_pct, cb.class_highest_pct
        FROM all_subs s LEFT JOIN class_benchmarks cb ON cb.sub_key = LOWER(s.subject_name)
    )
    SELECT
        (SELECT COALESCE(jsonb_agg(jsonb_build_object('type_code', ct.type_code, 'label', ct.label, 'weightage_pct', ct.weightage_pct, 'max_marks', ct.avg_type_max) ORDER BY ct.sort_order, ct.label), '[]'::jsonb) FROM col_types ct),
        (SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'subject_id', rt.subject_id, 'subject_name', rt.subject_name, 'subject_code', rt.subject_code,
            'credits', rt.credits, 'is_assigned', rt.is_assigned, 'cells', rt.cells,
            'raw_obtained', rt.total_raw_obt, 'grace_marks', rt.total_grace, 'raw_max', rt.total_raw_max,
            'percentage', rt.final_pct, 'class_avg_pct', rt.class_avg_pct, 'class_highest_pct', rt.class_highest_pct,
            'grade', CASE WHEN rt.final_pct IS NULL THEN '-' ELSE (public.fn_ra_resolve_grade(p_school_id, rt.final_pct, v_scheme_id) ->> 'grade') END,
            'grade_point', CASE WHEN rt.final_pct IS NULL THEN 0 ELSE COALESCE((public.fn_ra_resolve_grade(p_school_id, rt.final_pct, v_scheme_id) ->> 'grade_point')::NUMERIC, 0) END,
            'is_pass', CASE WHEN rt.final_pct IS NULL THEN NULL ELSE rt.final_pct >= v_min_pass END,
            'status', CASE WHEN rt.final_pct IS NULL THEN 'PENDING' WHEN rt.final_pct >= 75 THEN 'DISTINCTION' WHEN rt.final_pct >= v_min_pass THEN 'PASS' ELSE 'FAIL' END
        ) ORDER BY rt.subject_name), '[]'::jsonb) FROM row_totals rt),
        COALESCE((SELECT ROUND(SUM(rt.total_grace), 2) FROM row_totals rt), 0),
        COALESCE((SELECT BOOL_OR(rt.total_grace > 0) FROM row_totals rt), FALSE)
    INTO v_columns, v_rows, v_total_grace, v_has_grace;

    RETURN jsonb_build_object(
        'result', row_to_json(v_res)::jsonb,
        'school', COALESCE(v_school, '{}'::jsonb),
        'active_template', COALESCE(v_template, '{}'::jsonb),
        'immutable_document', COALESCE(v_immutable_doc, '{}'::jsonb),
        'attendance', v_attendance,
        'marksheet_matrix', jsonb_build_object(
            'academic_year', v_fy, 'class_name', v_res.class_name, 'section_name', v_res.section_name,
            'has_grace', v_has_grace, 'total_grace_marks', v_total_grace,
            'evaluation_scope', CASE WHEN v_included_ids IS NOT NULL THEN 'SELECTED_ASSESSMENTS' ELSE 'FULL_SESSION' END,
            'result_title', NULLIF(v_res.calculation_config_snapshot ->> 'result_title', ''),
            'date_from', NULLIF(v_res.calculation_config_snapshot ->> 'date_from', ''),
            'date_to', NULLIF(v_res.calculation_config_snapshot ->> 'date_to', ''),
            'columns', v_columns, 'rows', v_rows
        ),
        'versions', v_versions,
        'revaluations', v_revals,
        'remedial_history', v_remedial
    );
END;
$$;

-- Executive Multi-Variant Template Schema Generator (CBSE Scholastic+CoScholastic+GradingScale / ICSE Heritage / CBCS University / Coaching Diagnostic / Certificate)
CREATE OR REPLACE FUNCTION public.fn_ra_build_innovative_schema(
    p_variant text DEFAULT 'CBSE_OCEAN_WAVE_PRO',
    p_primary_color text DEFAULT '#1D4ED8',
    p_accent_color text DEFAULT '#F59E0B',
    p_layout text DEFAULT 'Portrait',
    p_paper_size text DEFAULT 'A4'
)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_var TEXT := upper(COALESCE(p_variant, 'CBSE_OCEAN_WAVE_PRO'));
    v_is_land BOOLEAN := (upper(COALESCE(p_layout, 'Portrait')) = 'LANDSCAPE' OR v_var IN ('COACHING_RANK_DIAGNOSTIC', 'CERTIFICATE_ACADEMIC_MERIT'));
    v_is_univ BOOLEAN := (v_var IN ('UNIVERSITY_CBCS_SEMESTER', 'UNIVERSITY_CBCS_TRANSCRIPT'));
    v_is_cert BOOLEAN := (v_var = 'CERTIFICATE_ACADEMIC_MERIT');
    v_is_heritage BOOLEAN := (v_var = 'ICSE_HERITAGE_CLASSIC');
    v_is_holistic BOOLEAN := (v_var = 'EMERALD_HOLISTIC_RUBRIC');
    v_w NUMERIC := CASE WHEN v_is_land THEN 1123 ELSE 794 END;
    v_h NUMERIC := CASE WHEN v_is_land THEN 794 ELSE 1123 END;
    v_cw NUMERIC := v_w - 48;
    v_pages JSONB;
    v_p1 JSONB;
BEGIN
    IF v_is_cert THEN
        v_p1 := jsonb_build_array(
            jsonb_build_object(
                'id', 'cmp_cert_banner', 'type', 'institution_banner', 'category', 'Institution & Branding',
                'title', 'Ceremonial Certificate Header', 'x', 24, 'y', 22, 'w', v_cw, 'h', 142, 'z_index', 1,
                'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', p_primary_color, 'accent_color', p_accent_color, 'text_color', '#0F172A', 'wave_banner', TRUE, 'wave_style', 'modern_ribbon', 'border_radius', 10),
                'props', jsonb_build_object('report_heading', 'CERTIFICATE OF ACADEMIC MERIT', 'show_logo', TRUE, 'show_affiliation', TRUE, 'show_qr', TRUE),
                'data_binding', jsonb_build_object('field', 'institution.name', 'formatter', 'uppercase', 'fallback', 'Institution Name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
                'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
            ),
            jsonb_build_object(
                'id', 'cmp_cert_citation', 'type', 'heading', 'category', 'Layout Components',
                'title', 'Honor Citation Headline', 'x', 110, 'y', 194, 'w', v_cw - 172, 'h', 52, 'z_index', 2,
                'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', 'transparent', 'text_color', '#1E3A8A', 'font_size', 22, 'font_weight', 'bold', 'align', 'center', 'border_width', 0),
                'props', jsonb_build_object('text', 'Awarded With Distinction To:'),
                'data_binding', jsonb_build_object('field', 'student.name', 'formatter', 'uppercase', 'fallback', 'Student Name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_cert_desc', 'type', 'rich_text', 'category', 'Layout Components',
                'title', 'Merit Citation Body', 'x', 110, 'y', 268, 'w', v_cw - 172, 'h', 86, 'z_index', 3,
                'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FFFBEB', 'border_color', '#FDE68A', 'border_width', 1.2, 'border_radius', 10, 'text_color', '#1E293B', 'font_size', 13, 'align', 'center', 'padding', 14),
                'props', jsonb_build_object('text', 'In recognition of exemplary scholastic excellence and top academic standing in Class / Programme:'),
                'data_binding', jsonb_build_object('field', 'student.class_section', 'fallback', 'Class'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_cert_pct', 'type', 'summary_percentage', 'category', 'Summary Components',
                'title', 'Score Achieved', 'x', 160, 'y', 386, 'w', 240, 'h', 82, 'z_index', 4, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#EFF6FF', 'border_color', '#93C5FD', 'border_width', 1.2, 'border_radius', 10, 'accent_color', p_primary_color),
                'props', jsonb_build_object('label', 'Aggregate Percentage', 'icon', 'percent'),
                'data_binding', jsonb_build_object('field', 'results.percentage', 'decimals', 2, 'unit', '%'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_cert_rank', 'type', 'summary_rank', 'category', 'Summary Components',
                'title', 'Merit Standing', 'x', 440, 'y', 386, 'w', 240, 'h', 82, 'z_index', 5, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FEFCE8', 'border_color', '#FDE68A', 'border_width', 1.2, 'border_radius', 10, 'accent_color', p_accent_color),
                'props', jsonb_build_object('label', 'Class / Section Rank', 'icon', 'rank'),
                'data_binding', jsonb_build_object('field', 'results.rank_display', 'fallback', '#1'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_cert_status', 'type', 'summary_result_status', 'category', 'Summary Components',
                'title', 'Academic Distinction', 'x', 720, 'y', 386, 'w', 240, 'h', 82, 'z_index', 6, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#ECFDF5', 'border_color', '#A7F3D0', 'border_width', 1.2, 'border_radius', 10, 'accent_color', '#059669'),
                'props', jsonb_build_object('label', 'Academic Standing', 'icon', 'result'),
                'data_binding', jsonb_build_object('field', 'results.status', 'fallback', 'DISTINCTION'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_cert_sig', 'type', 'signature_block', 'category', 'Signature & Authentication',
                'title', 'Ceremonial Signatures', 'x', 90, 'y', v_h - 155, 'w', v_cw - 132, 'h', 110, 'z_index', 7, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('accent_color', p_primary_color, 'border_color', '#64748B', 'text_color', '#0F172A'),
                'props', jsonb_build_object('left_label', 'Academic Dean', 'center_seal', TRUE, 'right_label', 'Principal / Director', 'show_parent_signature', FALSE),
                'data_binding', jsonb_build_object('field', 'institution.name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            )
        );
        v_pages := jsonb_build_array(jsonb_build_object('id', 'page_1', 'name', 'Page 1 - Ceremonial Certificate', 'background', '#FFFFFF', 'watermark_text', 'MERIT AWARD', 'components', v_p1));
    ELSIF v_var = 'COACHING_RANK_DIAGNOSTIC' THEN
        v_p1 := jsonb_build_array(
            jsonb_build_object(
                'id', 'cmp_diag_banner', 'type', 'institution_banner', 'category', 'Institution & Branding',
                'title', 'Coaching Banner', 'x', 24, 'y', 18, 'w', v_cw, 'h', 120, 'z_index', 1, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', p_primary_color, 'accent_color', p_accent_color, 'wave_banner', TRUE, 'wave_style', 'modern_ribbon', 'border_radius', 10),
                'props', jsonb_build_object('report_heading', 'PERFORMANCE DIAGNOSTIC SCORECARD', 'show_logo', TRUE, 'show_affiliation', TRUE, 'show_qr', TRUE),
                'data_binding', jsonb_build_object('field', 'institution.name', 'formatter', 'uppercase'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_diag_info', 'type', 'student_info', 'category', 'Student Information',
                'title', 'Candidate Profile', 'x', 24, 'y', 148, 'w', v_cw, 'h', 92, 'z_index', 2, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8),
                'props', jsonb_build_object('columns', 2, 'show_dob', TRUE, 'show_parent', TRUE, 'show_attendance', TRUE),
                'data_binding', jsonb_build_object('field', 'student.name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_diag_tbl', 'type', 'subject_table', 'category', 'Marks & Academic Results',
                'title', 'Test Series Subject Breakdown', 'x', 24, 'y', 252, 'w', 630, 'h', 256, 'z_index', 3, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('header_color', p_primary_color, 'row_color', '#FFFFFF', 'alt_row_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_radius', 8),
                'props', jsonb_build_object('section_title', 'Test & Assessment Breakdown', 'table_style', 'Modern (Striped)', 'show_assessment_columns', TRUE, 'show_total_row', TRUE, 'show_percentage', TRUE, 'show_grade', TRUE, 'show_grade_point', TRUE, 'show_grace_if_given', TRUE, 'show_credits', FALSE),
                'data_binding', jsonb_build_object('field', 'results.subjects'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_diag_chart', 'type', 'chart_subject_bar', 'category', 'Charts & Visualizations',
                'title', 'Batch Comparison Chart', 'x', 668, 'y', 252, 'w', v_cw - 644, 'h', 256, 'z_index', 4, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('primary_color', p_primary_color, 'accent_color', p_accent_color, 'background_color', '#FFFFFF', 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8),
                'props', jsonb_build_object('chart_title', 'Student vs Batch Average vs Topper (%)'),
                'data_binding', jsonb_build_object('field', 'results.subjects'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_k1', 'type', 'summary_percentage', 'category', 'Summary Components', 'title', 'Score %',
                'x', 24, 'y', 524, 'w', 255, 'h', 70, 'z_index', 5, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#F5F3FF', 'border_color', '#DDD6FE', 'accent_color', '#7C3AED'),
                'props', jsonb_build_object('label', 'Aggregate %', 'icon', 'percent'),
                'data_binding', jsonb_build_object('field', 'results.percentage', 'decimals', 2, 'unit', '%'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_k2', 'type', 'summary_rank', 'category', 'Summary Components', 'title', 'Batch Rank',
                'x', 294, 'y', 524, 'w', 255, 'h', 70, 'z_index', 6, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FFF7ED', 'border_color', '#FED7AA', 'accent_color', '#EA580C'),
                'props', jsonb_build_object('label', 'Class / Batch Rank', 'icon', 'rank'),
                'data_binding', jsonb_build_object('field', 'results.rank_display'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_k3', 'type', 'summary_result_status', 'category', 'Summary Components', 'title', 'Status',
                'x', 564, 'y', 524, 'w', 255, 'h', 70, 'z_index', 7, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#ECFDF5', 'border_color', '#A7F3D0', 'accent_color', '#059669'),
                'props', jsonb_build_object('label', 'Qualification', 'icon', 'result'),
                'data_binding', jsonb_build_object('field', 'results.status'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_k4', 'type', 'summary_card', 'category', 'Summary Components', 'title', 'Attendance',
                'x', 834, 'y', 524, 'w', v_cw - 810, 'h', 70, 'z_index', 8, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#EFF6FF', 'border_color', '#BFDBFE', 'accent_color', '#2563EB'),
                'props', jsonb_build_object('label', 'Attendance'),
                'data_binding', jsonb_build_object('field', 'attendance.summary'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_sig', 'type', 'signature_block', 'category', 'Signature & Authentication', 'title', 'Signatures',
                'x', 24, 'y', v_h - 122, 'w', v_cw, 'h', 90, 'z_index', 9, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('accent_color', p_primary_color),
                'props', jsonb_build_object('left_label', 'Academic Mentor', 'center_seal', TRUE, 'right_label', 'Centre Director', 'show_parent_signature', FALSE),
                'data_binding', jsonb_build_object('field', 'institution.name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            )
        );
        v_pages := jsonb_build_array(jsonb_build_object('id', 'page_1', 'name', 'Page 1 - Diagnostic Scorecard', 'background', '#FFFFFF', 'watermark_text', '', 'components', v_p1));
    ELSE
        -- Executive CBSE / ICSE / Holistic / University CBCS 2-Page Report Card
        v_p1 := jsonb_build_array(
            jsonb_build_object(
                'id', 'cmp_header_banner', 'type', 'institution_banner', 'category', 'Institution & Branding',
                'title', 'Institution Header Banner', 'x', 20, 'y', 16, 'w', v_w - 40, 'h', 136, 'z_index', 1, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object(
                    'background_color', p_primary_color, 'accent_color', p_accent_color, 'text_color', '#0F172A',
                    'wave_banner', TRUE,
                    'wave_style', CASE WHEN v_is_heritage THEN 'classic_solid' ELSE 'modern_ribbon' END,
                    'border_radius', 8
                ),
                'props', jsonb_build_object(
                    'report_heading', CASE WHEN v_is_univ THEN 'OFFICIAL SEMESTER GRADE TRANSCRIPT' WHEN v_is_heritage THEN 'PROGRESS & STATEMENT OF MARKS' ELSE 'ACADEMIC REPORT CARD' END,
                    'show_logo', TRUE, 'show_affiliation', TRUE, 'show_qr', TRUE
                ),
                'data_binding', jsonb_build_object('field', 'institution.name', 'formatter', 'uppercase', 'fallback', 'Institution'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_student_photo', 'type', 'student_photo', 'category', 'Student Information',
                'title', 'Student Photograph', 'x', 24, 'y', 162, 'w', 104, 'h', 110, 'z_index', 2, 'locked', FALSE, 'visible', NOT v_is_univ,
                'style', jsonb_build_object('background_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_width', 1.4, 'border_radius', 8),
                'props', jsonb_build_object('shape', 'rounded'),
                'data_binding', jsonb_build_object('field', 'student.photo', 'fallback', ''),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_student_info', 'type', 'student_info', 'category', 'Student Information',
                'title', 'Student Profile Card', 'x', CASE WHEN v_is_univ THEN 24 ELSE 140 END, 'y', 162,
                'w', CASE WHEN v_is_univ THEN v_cw ELSE v_cw - 116 END, 'h', 110, 'z_index', 3, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8, 'text_color', '#0F172A'),
                'props', jsonb_build_object('columns', 2, 'show_dob', TRUE, 'show_parent', TRUE, 'show_attendance', TRUE),
                'data_binding', jsonb_build_object('field', 'student.name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_sec_scholastic', 'type', 'heading', 'category', 'Layout Components',
                'title', 'Part I Section Title', 'x', 24, 'y', 280, 'w', v_cw, 'h', 24, 'z_index', 4, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', 'transparent', 'text_color', p_primary_color, 'font_size', 11.5, 'font_weight', 'bold', 'align', 'left', 'border_width', 0, 'padding', 2),
                'props', jsonb_build_object('text', CASE WHEN v_is_univ THEN 'PART I : COURSE CREDITS & COMPONENT ASSESSMENT STATEMENT' ELSE 'PART I : SCHOLASTIC AREAS (WEIGHTED ASSESSMENT BREAKDOWN)' END),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_subject_table', 'type', 'subject_table', 'category', 'Marks & Academic Results',
                'title', 'Subject Marks Table', 'x', 24, 'y', 306, 'w', v_cw, 'h', 274, 'z_index', 5, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('header_color', p_primary_color, 'row_color', '#FFFFFF', 'alt_row_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_radius', 8),
                'props', jsonb_build_object(
                    'section_title', CASE WHEN v_is_univ THEN 'Course Credits & Grade Statement' ELSE 'Scholastic Assessment Matrix' END,
                    'table_style', CASE WHEN v_is_heritage THEN 'Classic Academic Grid' ELSE 'Modern (Striped)' END,
                    'show_assessment_columns', TRUE,
                    'show_max_obtained', TRUE,
                    'show_total_row', TRUE,
                    'auto_calculate_total', TRUE,
                    'show_percentage', TRUE,
                    'show_grade', TRUE,
                    'show_grade_point', TRUE,
                    'show_grace_if_given', TRUE,
                    'show_credits', v_is_univ
                ),
                'data_binding', jsonb_build_object('field', 'results.subjects'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_kpi_pct', 'type', 'summary_percentage', 'category', 'Summary Components',
                'title', 'Percentage Card', 'x', 24, 'y', 592, 'w', (v_cw - 36) / 4.0, 'h', 66, 'z_index', 6, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#F5F3FF', 'border_color', '#DDD6FE', 'border_width', 1, 'border_radius', 8, 'accent_color', '#7C3AED'),
                'props', jsonb_build_object('label', 'Percentage', 'icon', 'percent'),
                'data_binding', jsonb_build_object('field', 'results.percentage', 'decimals', 2, 'unit', '%'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_kpi_gpa', 'type', 'summary_gpa', 'category', 'Summary Components',
                'title', 'GPA Card', 'x', 24 + ((v_cw - 36) / 4.0) + 12, 'y', 592, 'w', (v_cw - 36) / 4.0, 'h', 66, 'z_index', 7, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FEFCE8', 'border_color', '#FDE68A', 'border_width', 1, 'border_radius', 8, 'accent_color', '#D97706'),
                'props', jsonb_build_object('label', CASE WHEN v_is_univ THEN 'SGPA / CGPA' ELSE 'GPA / CGPA' END, 'icon', 'gpa'),
                'data_binding', jsonb_build_object('field', 'results.cgpa', 'decimals', 2),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_kpi_res', 'type', 'summary_result_status', 'category', 'Summary Components',
                'title', 'Result Card', 'x', 24 + (((v_cw - 36) / 4.0) + 12) * 2, 'y', 592, 'w', (v_cw - 36) / 4.0, 'h', 66, 'z_index', 8, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#ECFDF5', 'border_color', '#A7F3D0', 'border_width', 1, 'border_radius', 8, 'accent_color', '#059669', 'text_color', '#065F46'),
                'props', jsonb_build_object('label', 'Result', 'icon', 'result'),
                'data_binding', jsonb_build_object('field', 'results.status'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_kpi_rnk', 'type', 'summary_rank', 'category', 'Summary Components',
                'title', 'Rank Card', 'x', 24 + (((v_cw - 36) / 4.0) + 12) * 3, 'y', 592, 'w', (v_cw - 36) / 4.0, 'h', 66, 'z_index', 9, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FFF7ED', 'border_color', '#FED7AA', 'border_width', 1, 'border_radius', 8, 'accent_color', '#EA580C'),
                'props', jsonb_build_object('label', CASE WHEN v_is_univ THEN 'Standing' ELSE 'Rank' END, 'icon', 'rank'),
                'data_binding', jsonb_build_object('field', CASE WHEN v_is_univ THEN 'results.promotion_status' ELSE 'results.rank_display' END),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_cosch_p1', 'type', 'co_scholastic_table', 'category', 'Marks & Academic Results',
                'title', 'Part II Co-Scholastic & Discipline', 'x', 24, 'y', 668, 'w', (v_cw * 0.56), 'h', 102, 'z_index', 10, 'locked', FALSE, 'visible', NOT v_is_univ,
                'style', jsonb_build_object('header_color', p_primary_color, 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8),
                'props', jsonb_build_object(
                    'heading', CASE WHEN v_is_holistic THEN 'PART II : NEP HOLISTIC TRAITS & LIFE SKILLS' ELSE 'PART II : CO-SCHOLASTIC AREAS & DISCIPLINE (3-PT SCALE)' END,
                    'traits', jsonb_build_array(
                        jsonb_build_object('name', 'Work Education', 'grade', 'A'),
                        jsonb_build_object('name', 'Art & Creative Education', 'grade', 'A'),
                        jsonb_build_object('name', 'Health & Physical Education', 'grade', 'A'),
                        jsonb_build_object('name', 'Discipline & Punctuality', 'grade', 'A')
                    )
                ),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_att_card_p1', 'type', 'attendance_card', 'category', 'Student Information',
                'title', 'Attendance Register Card', 'x', 24 + (v_cw * 0.56) + 12, 'y', 668, 'w', (v_cw * 0.44) - 12, 'h', 102, 'z_index', 11, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('header_color', p_primary_color, 'background_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8),
                'props', jsonb_build_object('heading', 'ATTENDANCE & PROMOTION RECORD', 'show_working', TRUE, 'show_present', TRUE, 'show_absent', TRUE),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_rem_t', 'type', 'teacher_remarks', 'category', 'Remarks & Recommendations',
                'title', 'Teacher Remarks', 'x', 24, 'y', 782, 'w', (v_cw - 12) / 2.0, 'h', 74, 'z_index', 12, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#EFF6FF', 'border_color', '#BFDBFE', 'border_width', 1, 'border_radius', 8),
                'props', jsonb_build_object('heading', 'Class Teacher Remarks'),
                'data_binding', jsonb_build_object('field', 'results.teacher_remarks', 'fallback', 'Consistent scholastic progress and commendable class participation.'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_rem_p', 'type', 'principal_remarks', 'category', 'Remarks & Recommendations',
                'title', 'Principal Remarks', 'x', 24 + ((v_cw - 12) / 2.0) + 12, 'y', 782, 'w', (v_cw - 12) / 2.0, 'h', 74, 'z_index', 13, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#F5F3FF', 'border_color', '#DDD6FE', 'border_width', 1, 'border_radius', 8),
                'props', jsonb_build_object('heading', CASE WHEN v_is_univ THEN 'Dean / Controller Remarks' ELSE 'Principal''s Remarks' END),
                'data_binding', jsonb_build_object('field', 'results.principal_remarks', 'fallback', 'Promising academic trajectory. Keep excelling!'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_grade_legend', 'type', 'grading_scale_table', 'category', 'Marks & Academic Results',
                'title', 'Grading Scale Key', 'x', 24, 'y', 866, 'w', v_cw, 'h', 52, 'z_index', 14, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#F8FAFC', 'border_color', '#CBD5E1', 'header_color', p_primary_color, 'border_width', 1, 'border_radius', 8),
                'props', jsonb_build_object('heading', CASE WHEN v_is_univ THEN 'CBCS 10-Point Grading Scale' ELSE 'Scholastic 8-Point Grading Scale Key' END, 'preset', CASE WHEN v_is_univ THEN 'CBCS_10' ELSE 'CBSE_8' END),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_cond_honor', 'type', 'heading', 'category', 'Summary Components',
                'title', 'Honor Roll Distinction Notice', 'x', 24, 'y', 926, 'w', v_cw, 'h', 28, 'z_index', 15, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FEF3C7', 'border_color', '#F59E0B', 'border_width', 1, 'border_radius', 6, 'text_color', '#92400E', 'font_size', 10.5, 'font_weight', 'bold', 'align', 'center'),
                'props', jsonb_build_object('text', 'HONOR ROLL DISTINCTION ACHIEVER (Score >= 80%)'),
                'data_binding', jsonb_build_object('field', 'results.grade', 'fallback', 'A1'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', jsonb_build_array(jsonb_build_object('field', 'results.percentage', 'operator', 'gte', 'value', '80')))
            ),
            jsonb_build_object(
                'id', 'cmp_signatures', 'type', 'signature_block', 'category', 'Signature & Authentication',
                'title', 'Signatures & Institutional Seal', 'x', 24, 'y', v_h - 134, 'w', v_cw, 'h', 96, 'z_index', 16, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('accent_color', p_primary_color, 'border_color', '#64748B', 'text_color', '#0F172A'),
                'props', jsonb_build_object(
                    'left_label', CASE WHEN v_is_univ THEN 'HOD / Faculty Advisor' ELSE 'Class Teacher' END,
                    'center_seal', TRUE,
                    'right_label', CASE WHEN v_is_univ THEN 'Controller of Examinations' ELSE 'Principal' END,
                    'show_parent_signature', NOT v_is_univ,
                    'parent_label', 'Parent / Guardian'
                ),
                'data_binding', jsonb_build_object('field', 'institution.name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            )
        );

        v_pages := jsonb_build_array(
            jsonb_build_object('id', 'page_1', 'name', 'Page 1 - Main Report Card', 'background', '#FFFFFF', 'watermark_text', '', 'components', v_p1),
            jsonb_build_object(
                'id', 'page_2', 'name', 'Page 2 - Performance Analytics & Rubric', 'background', '#FFFFFF', 'watermark_text', '',
                'components', jsonb_build_array(
                    jsonb_build_object(
                        'id', 'cmp_p2_hdr', 'type', 'heading', 'category', 'Layout Components',
                        'title', 'Page 2 Heading', 'x', 24, 'y', 24, 'w', v_cw, 'h', 34, 'z_index', 1, 'locked', FALSE, 'visible', TRUE,
                        'style', jsonb_build_object('background_color', p_primary_color, 'text_color', '#FFFFFF', 'font_size', 13, 'font_weight', 'bold', 'align', 'center', 'border_radius', 8, 'border_width', 0),
                        'props', jsonb_build_object('text', 'ACADEMIC PERFORMANCE ANALYTICS & CO-SCHOLASTIC PROFILE'),
                        'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
                    ),
                    jsonb_build_object(
                        'id', 'cmp_p2_chart', 'type', 'chart_subject_bar', 'category', 'Charts & Visualizations',
                        'title', 'Subject Benchmark Chart', 'x', 24, 'y', 74, 'w', v_cw, 'h', 300, 'z_index', 2, 'locked', FALSE, 'visible', TRUE,
                        'style', jsonb_build_object('primary_color', p_primary_color, 'accent_color', p_accent_color, 'background_color', '#FFFFFF', 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8),
                        'props', jsonb_build_object('chart_title', 'Class Highest vs Class Average vs Student Obtained (%)', 'show_highest', TRUE, 'show_average', TRUE, 'show_student', TRUE),
                        'data_binding', jsonb_build_object('field', 'results.subjects'),
                        'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
                    ),
                    jsonb_build_object(
                        'id', 'cmp_p2_coscholastic', 'type', 'co_scholastic_table', 'category', 'Marks & Academic Results',
                        'title', 'Detailed Holistic Matrix', 'x', 24, 'y', 392, 'w', v_cw, 'h', 180, 'z_index', 3, 'locked', FALSE, 'visible', NOT v_is_univ,
                        'style', jsonb_build_object('header_color', p_primary_color, 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8),
                        'props', jsonb_build_object(
                            'heading', 'Detailed Co-Scholastic & Behavioural Descriptor Rubric',
                            'traits', jsonb_build_array(
                                jsonb_build_object('name', 'Work Education & Practical Skills', 'grade', 'A'),
                                jsonb_build_object('name', 'Visual & Performing Arts', 'grade', 'A'),
                                jsonb_build_object('name', 'Health, Yoga & Physical Education', 'grade', 'A'),
                                jsonb_build_object('name', 'Regularity, Conduct & Integrity', 'grade', 'A')
                            )
                        ),
                        'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
                    ),
                    jsonb_build_object(
                        'id', 'cmp_p2_decl', 'type', 'rich_text', 'category', 'Layout Components',
                        'title', 'Institutional Verification Note', 'x', 24, 'y', 590, 'w', v_cw, 'h', 84, 'z_index', 4, 'locked', FALSE, 'visible', TRUE,
                        'style', jsonb_build_object('background_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8, 'text_color', '#334155', 'font_size', 10.5, 'padding', 12),
                        'props', jsonb_build_object('text', 'Official Verification Notice: This report card is system-generated from verified institutional examination records. Assessments with 0% configured weightage are automatically excluded from final GPA and aggregate totals. Cumulative grace (if awarded) is shown separately.'),
                        'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
                    )
                )
            )
        );
    END IF;

    RETURN jsonb_build_object(
        'schema_version', 3,
        'paper_size', COALESCE(NULLIF(upper(p_paper_size),''), 'A4'),
        'orientation', CASE WHEN v_is_land THEN 'Landscape' ELSE 'Portrait' END,
        'width_px', v_w,
        'height_px', v_h,
        'margins', jsonb_build_object('top', 24, 'right', 24, 'bottom', 24, 'left', 24),
        'header', jsonb_build_object('enabled', TRUE, 'height', 42, 'text', '', 'show_on_first', FALSE, 'show_on_subsequent', TRUE),
        'footer', jsonb_build_object('enabled', TRUE, 'height', 30, 'text', 'Verified Institutional Academic Document', 'show_page_numbers', TRUE),
        'theme_key', v_var,
        'pages', v_pages
    );
END;
$$;

-- Upgrade all seeded templates cleanly per school with distinct executive designs
DO $$
DECLARE
    v_sch RECORD;
    v_sun_th UUID;
    v_em_th UUID;
BEGIN
    FOR v_sch IN SELECT id FROM public.schools LOOP
        SELECT id INTO v_sun_th FROM public.ra_template_themes WHERE school_id = v_sch.id AND theme_code = 'CLASSIC_ACADEMIC' LIMIT 1;
        SELECT id INTO v_em_th FROM public.ra_template_themes WHERE school_id = v_sch.id AND theme_code = 'EMERALD_GREEN' LIMIT 1;

        UPDATE public.ra_report_templates
        SET document_schema = public.fn_ra_build_innovative_schema('CBSE_OCEAN_WAVE_PRO', '#1D4ED8', '#F59E0B', 'Portrait', 'A4'),
            pages_count = 2,
            updated_at = now()
        WHERE school_id = v_sch.id AND template_code = 'CBSE_OCEAN_WAVE_PRO';

        UPDATE public.ra_report_templates
        SET document_schema = public.fn_ra_build_innovative_schema('UNIVERSITY_CBCS_SEMESTER', '#0F172A', '#2563EB', 'Portrait', 'A4'),
            pages_count = 2,
            updated_at = now()
        WHERE school_id = v_sch.id AND template_code = 'UNIVERSITY_CBCS_SEMESTER';

        UPDATE public.ra_report_templates
        SET document_schema = public.fn_ra_build_innovative_schema('COACHING_RANK_DIAGNOSTIC', '#5B21B6', '#10B981', 'Landscape', 'A4'),
            updated_at = now()
        WHERE school_id = v_sch.id AND template_code = 'COACHING_RANK_DIAGNOSTIC';

        UPDATE public.ra_report_templates
        SET document_schema = public.fn_ra_build_innovative_schema('CERTIFICATE_ACADEMIC_MERIT', '#991B1B', '#F59E0B', 'Landscape', 'A4'),
            updated_at = now()
        WHERE school_id = v_sch.id AND template_code = 'CERTIFICATE_ACADEMIC_MERIT';

        UPDATE public.ra_report_templates
        SET document_schema = public.fn_ra_build_innovative_schema('ICSE_HERITAGE_CLASSIC', '#881337', '#D97706', 'Portrait', 'A4'),
            theme_id = COALESCE(theme_id, v_sun_th),
            pages_count = 2,
            updated_at = now()
        WHERE school_id = v_sch.id AND template_code IN ('CBSE_CLASSIC_GRAPH', 'ORNAMENTAL_HERITAGE');

        UPDATE public.ra_report_templates
        SET document_schema = public.fn_ra_build_innovative_schema('EMERALD_HOLISTIC_RUBRIC', '#065F46', '#10B981', 'Portrait', 'A4'),
            theme_id = COALESCE(theme_id, v_em_th),
            pages_count = 2,
            updated_at = now()
        WHERE school_id = v_sch.id AND template_code IN ('EMERALD_TRAIT_RUBRIC', 'VIOLET_ANALYTICAL');
    END LOOP;
END $$;

COMMIT;
