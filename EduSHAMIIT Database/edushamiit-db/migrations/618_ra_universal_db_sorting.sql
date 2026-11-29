-- Migration 618: Universal Server/DB Sorting across ALL Results & Assessment, Gradebook,
-- Moderation, Results, Publication Batches, Revaluation, Audit Logs, Weightage Rules,
-- Grading Schemes, Notification Rules, Role Scopes, Remedial Data & Studio Templates/Assignments Grids.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. fn_ra_list_assessments: support sorting by EVERY displayed grid column
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_ra_list_assessments(
    p_school_id uuid,
    p_academic_year text DEFAULT NULL::text,
    p_term_code text DEFAULT NULL::text,
    p_assessment_source text DEFAULT 'ALL'::text,
    p_assessment_type_code text DEFAULT NULL::text,
    p_class_name text DEFAULT NULL::text,
    p_section_name text DEFAULT NULL::text,
    p_subject_name text DEFAULT NULL::text,
    p_evaluation_status text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'assessment_date'::text,
    p_sort_order text DEFAULT 'desc'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_actor_role text DEFAULT ''::text,
    p_exam_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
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
        WHEN 'assessment_code' THEN 'a.assessment_code'
        WHEN 'code' THEN 'a.assessment_code'
        WHEN 'assessment_source' THEN 'a.assessment_source'
        WHEN 'source' THEN 'a.assessment_source'
        WHEN 'title' THEN 'a.title'
        WHEN 'class_name' THEN 'a.class_name || '' '' || COALESCE(a.subject_name, '''')'
        WHEN 'subject_name' THEN 'a.subject_name'
        WHEN 'max_marks' THEN 'a.max_marks'
        WHEN 'weightage_pct' THEN 'a.weightage_pct'
        WHEN 'evaluator' THEN 'COALESCE(a.assigned_evaluator_name, ''Unassigned'')'
        WHEN 'assigned_evaluator_name' THEN 'COALESCE(a.assigned_evaluator_name, ''Unassigned'')'
        WHEN 'progress' THEN '(CASE WHEN public.fn_ra_target_student_count(a.id) > 0 THEN COALESCE((SELECT COUNT(*)::NUMERIC FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> ''PENDING''), 0) / public.fn_ra_target_student_count(a.id)::NUMERIC ELSE 0 END)'
        WHEN 'evaluation_status' THEN 'a.evaluation_status'
        WHEN 'status' THEN 'a.evaluation_status'
        WHEN 'moderation_status' THEN 'a.moderation_status'
        ELSE 'a.assessment_date'
    END;

    WITH filtered AS (
        SELECT a.*,
            public.fn_ra_target_student_count(a.id) AS target_students_count,
            COALESCE((SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> 'PENDING'), 0) AS evaluated_count
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id
          AND a.is_archived = FALSE
          AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND (p_exam_id IS NULL OR a.exam_id = p_exam_id)
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR upper(btrim(p_term_code)) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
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
                   a.assessment_code, a.title, a.assessment_type_code, a.academic_year, COALESCE(a.term_code, '') AS term_code,
                   a.class_name, a.section_name, a.subject_id, a.subject_name,
                   a.max_marks, a.passing_marks, a.weightage_pct, a.assessment_date,
                   a.evaluation_deadline, a.instructions, a.evaluation_method,
                   a.assigned_evaluator_id, COALESCE(a.assigned_evaluator_name, 'Unassigned') AS assigned_evaluator_name,
                   a.evaluation_status, a.moderation_status, a.is_locked,
                   public.fn_ra_target_student_count(a.id) AS total_students,
                   COALESCE((SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> 'PENDING'), 0) AS evaluated_students,
                   COALESCE((SELECT ROUND(AVG(sm.percentage), 1) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.attendance_status = 'PRESENT' AND sm.percentage IS NOT NULL), 0) AS avg_percentage
            FROM public.ra_assessments a
            WHERE a.school_id = $1
              AND a.is_archived = FALSE
              AND COALESCE(a.counts_toward_result, TRUE) = TRUE
              AND ($13 IS NULL OR a.exam_id = $13)
              AND ($2 IS NULL OR a.academic_year = $2)
              AND ($3 IS NULL OR upper(btrim($3)) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = $3)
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
        p_class_name, p_section_name, p_subject_name, p_evaluation_status, p_search, v_limit, v_offset, p_exam_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY label), '[]'::jsonb)
    INTO v_by_class
    FROM (
        SELECT a.class_name AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE a.evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND (v_fy IS NULL OR a.academic_year = v_fy)
        GROUP BY a.class_name
    ) c;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY total DESC), '[]'::jsonb)
    INTO v_by_subject
    FROM (
        SELECT a.subject_name AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE a.evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND (v_fy IS NULL OR a.academic_year = v_fy)
        GROUP BY a.subject_name
    ) s;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY total DESC), '[]'::jsonb)
    INTO v_by_evaluator
    FROM (
        SELECT COALESCE(a.assigned_evaluator_name,'Unassigned') AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE a.evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND (v_fy IS NULL OR a.academic_year = v_fy)
        GROUP BY COALESCE(a.assigned_evaluator_name,'Unassigned')
    ) ev;

    RETURN jsonb_build_object(
        'items', v_rows,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis,
        'charts', jsonb_build_object('by_class', v_by_class, 'by_subject', v_by_subject, 'by_evaluator', v_by_evaluator)
    );
END;
$function$;

-- ---------------------------------------------------------------------------
-- 2. fn_ra_list_student_marks: sort every column across pages
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_ra_list_student_marks(
    p_school_id uuid,
    p_assessment_id uuid,
    p_search text DEFAULT NULL::text,
    p_status_filter text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'roll_number'::text,
    p_sort_order text DEFAULT 'asc'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_ass public.ra_assessments%ROWTYPE;
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_total INTEGER := 0;
    v_rows JSONB := '[]'::jsonb;
    v_summary JSONB;
    v_grade_dist JSONB;
    v_recent_activity JSONB;
    v_sb TEXT := lower(COALESCE(p_sort_by, 'roll_number'));
    v_asc BOOLEAN := lower(COALESCE(p_sort_order, 'asc')) = 'asc';
BEGIN
    SELECT * INTO v_ass FROM public.ra_assessments WHERE id = p_assessment_id AND school_id = p_school_id;
    IF v_ass.id IS NULL THEN
        RAISE EXCEPTION 'Assessment not found.';
    END IF;

    WITH class_roster AS (
        SELECT DISTINCT ON (p.id)
            p.id AS student_id,
            COALESCE(p.full_name, 'Student') AS student_name,
            COALESCE(p.admission_number, 'ADM-' || upper(substr(p.id::TEXT,1,6))) AS admission_number,
            COALESCE(NULLIF(sca.roll_number,''), p.roll_number::TEXT, '0') AS roll_number,
            COALESCE(p.avatar_url, '') AS avatar_url,
            COALESCE(ac.name, p.class, v_ass.class_name) AS class_name,
            COALESCE(sec.name, 'A') AS section_name
        FROM public.profiles p
        LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
        WHERE p.school_id = p_school_id
          AND p.role = 'student'
          AND (
              lower(COALESCE(ac.name, p.class,'')) = lower(v_ass.class_name)
              OR EXISTS (SELECT 1 FROM public.ra_student_marks sm0 WHERE sm0.assessment_id = v_ass.id AND sm0.student_id = p.id)
          )
          AND (
              v_ass.section_name IS NULL OR v_ass.section_name IN ('All','')
              OR lower(COALESCE(sec.name,'')) = lower(v_ass.section_name)
              OR lower(COALESCE(sec.name,'')) LIKE '%' || lower(v_ass.section_name)
              OR sec.name IS NULL
          )
    ),
    merged AS (
        SELECT
            r.*,
            sm.id AS mark_id,
            COALESCE(sm.attendance_status, 'PRESENT') AS attendance_status,
            sm.obtained_marks,
            COALESCE(sm.grace_marks, 0) AS grace_marks,
            sm.final_marks,
            COALESCE(sm.max_marks, v_ass.max_marks) AS max_marks,
            sm.percentage,
            COALESCE(sm.grade, '—') AS grade,
            COALESCE(sm.grade_point, 0) AS grade_point,
            COALESCE(sm.evaluation_status, 'PENDING') AS evaluation_status,
            COALESCE(sm.remarks, '') AS remarks,
            COALESCE(sm.evidence_url, '') AS evidence_url,
            COALESCE(sm.is_locked, v_ass.is_locked) AS is_locked,
            sm.evaluated_at
        FROM class_roster r
        LEFT JOIN public.ra_student_marks sm ON sm.assessment_id = v_ass.id AND sm.student_id = r.student_id
    ),
    filtered AS (
        SELECT * FROM merged
        WHERE (p_status_filter IS NULL OR btrim(p_status_filter) IN ('','ALL') OR evaluation_status = upper(btrim(p_status_filter)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR student_name ILIKE '%' || btrim(p_search) || '%' OR admission_number ILIKE '%' || btrim(p_search) || '%' OR roll_number ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT
        COUNT(*),
        jsonb_build_object(
            'total_students', COUNT(*),
            'evaluated', COUNT(*) FILTER (WHERE evaluation_status <> 'PENDING'),
            'pending', COUNT(*) FILTER (WHERE evaluation_status = 'PENDING'),
            'avg_marks', COALESCE(ROUND(AVG(final_marks) FILTER (WHERE attendance_status = 'PRESENT' AND final_marks IS NOT NULL), 1), 0),
            'avg_percentage', COALESCE(ROUND(AVG(percentage) FILTER (WHERE attendance_status = 'PRESENT' AND percentage IS NOT NULL), 1), 0),
            'highest', COALESCE(MAX(final_marks) FILTER (WHERE attendance_status = 'PRESENT'), 0),
            'lowest', COALESCE(MIN(final_marks) FILTER (WHERE attendance_status = 'PRESENT'), 0),
            'pass_rate', CASE
                WHEN COUNT(*) FILTER (WHERE evaluation_status <> 'PENDING' AND attendance_status = 'PRESENT') > 0
                THEN ROUND((COUNT(*) FILTER (WHERE evaluation_status <> 'PENDING' AND attendance_status = 'PRESENT' AND COALESCE(final_marks,0) >= v_ass.passing_marks)::NUMERIC /
                            COUNT(*) FILTER (WHERE evaluation_status <> 'PENDING' AND attendance_status = 'PRESENT')) * 100.0, 1)
                ELSE 0 END
        )
    INTO v_total, v_summary
    FROM filtered;

    WITH class_roster AS (
        SELECT DISTINCT ON (p.id)
            p.id AS student_id,
            COALESCE(p.full_name, 'Student') AS student_name,
            COALESCE(p.admission_number, 'ADM-' || upper(substr(p.id::TEXT,1,6))) AS admission_number,
            COALESCE(NULLIF(sca.roll_number,''), p.roll_number::TEXT, '0') AS roll_number,
            COALESCE(p.avatar_url, '') AS avatar_url,
            COALESCE(ac.name, p.class, v_ass.class_name) AS class_name,
            COALESCE(sec.name, 'A') AS section_name
        FROM public.profiles p
        LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
        WHERE p.school_id = p_school_id AND p.role = 'student'
          AND (lower(COALESCE(ac.name, p.class,'')) = lower(v_ass.class_name)
               OR EXISTS (SELECT 1 FROM public.ra_student_marks sm0 WHERE sm0.assessment_id = v_ass.id AND sm0.student_id = p.id))
          AND (v_ass.section_name IS NULL OR v_ass.section_name IN ('All','')
               OR lower(COALESCE(sec.name,'')) = lower(v_ass.section_name)
               OR lower(COALESCE(sec.name,'')) LIKE '%' || lower(v_ass.section_name)
               OR sec.name IS NULL)
    ),
    merged AS (
        SELECT r.*, sm.id AS mark_id, COALESCE(sm.attendance_status, 'PRESENT') AS attendance_status,
               sm.obtained_marks, COALESCE(sm.grace_marks, 0) AS grace_marks, sm.final_marks,
               COALESCE(sm.max_marks, v_ass.max_marks) AS max_marks, sm.percentage,
               COALESCE(sm.grade, '—') AS grade, COALESCE(sm.grade_point, 0) AS grade_point,
               COALESCE(sm.evaluation_status, 'PENDING') AS evaluation_status,
               COALESCE(sm.remarks, '') AS remarks, COALESCE(sm.evidence_url, '') AS evidence_url,
               COALESCE(sm.is_locked, v_ass.is_locked) AS is_locked, sm.evaluated_at
        FROM class_roster r
        LEFT JOIN public.ra_student_marks sm ON sm.assessment_id = v_ass.id AND sm.student_id = r.student_id
        WHERE (p_status_filter IS NULL OR btrim(p_status_filter) IN ('','ALL') OR COALESCE(sm.evaluation_status, 'PENDING') = upper(btrim(p_status_filter)))
          AND (p_search IS NULL OR btrim(p_search) = '' OR r.student_name ILIKE '%' || btrim(p_search) || '%' OR r.admission_number ILIKE '%' || btrim(p_search) || '%' OR r.roll_number ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb), '[]'::jsonb) INTO v_rows
    FROM (
        SELECT * FROM merged
        ORDER BY
            CASE WHEN v_sb = 'admission_number' AND v_asc THEN admission_number END ASC,
            CASE WHEN v_sb = 'admission_number' AND NOT v_asc THEN admission_number END DESC,
            CASE WHEN v_sb = 'student_name' AND v_asc THEN student_name END ASC,
            CASE WHEN v_sb = 'student_name' AND NOT v_asc THEN student_name END DESC,
            CASE WHEN v_sb = 'attendance_status' AND v_asc THEN attendance_status END ASC,
            CASE WHEN v_sb = 'attendance_status' AND NOT v_asc THEN attendance_status END DESC,
            CASE WHEN v_sb IN ('obtained_marks','final_marks') AND v_asc THEN COALESCE(obtained_marks, -1) END ASC,
            CASE WHEN v_sb IN ('obtained_marks','final_marks') AND NOT v_asc THEN COALESCE(obtained_marks, -1) END DESC,
            CASE WHEN v_sb = 'grace_marks' AND v_asc THEN COALESCE(grace_marks, 0) END ASC,
            CASE WHEN v_sb = 'grace_marks' AND NOT v_asc THEN COALESCE(grace_marks, 0) END DESC,
            CASE WHEN v_sb = 'percentage' AND v_asc THEN COALESCE(percentage, -1) END ASC,
            CASE WHEN v_sb = 'percentage' AND NOT v_asc THEN COALESCE(percentage, -1) END DESC,
            CASE WHEN v_sb = 'grade' AND v_asc THEN grade END ASC,
            CASE WHEN v_sb = 'grade' AND NOT v_asc THEN grade END DESC,
            CASE WHEN v_sb = 'evaluation_status' AND v_asc THEN evaluation_status END ASC,
            CASE WHEN v_sb = 'evaluation_status' AND NOT v_asc THEN evaluation_status END DESC,
            CASE WHEN v_sb = 'remarks' AND v_asc THEN remarks END ASC,
            CASE WHEN v_sb = 'remarks' AND NOT v_asc THEN remarks END DESC,
            CASE WHEN v_sb = 'roll_number' AND NOT v_asc THEN LPAD(regexp_replace(roll_number, '[^0-9]', '', 'g'), 8, '0') END DESC,
            LPAD(regexp_replace(roll_number, '[^0-9]', '', 'g'), 8, '0') ASC,
            student_name ASC
        LIMIT v_limit OFFSET v_offset
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('grade', grade, 'count', cnt) ORDER BY cnt DESC), '[]'::jsonb)
    INTO v_grade_dist
    FROM (
        SELECT COALESCE(grade,'Pending') AS grade, COUNT(*) AS cnt
        FROM public.ra_student_marks WHERE assessment_id = v_ass.id AND evaluation_status <> 'PENDING'
        GROUP BY COALESCE(grade,'Pending')
    ) g;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', h.id, 'student_id', h.student_id, 'student_name', p.full_name,
        'old_marks', h.old_obtained_marks, 'new_marks', h.new_obtained_marks,
        'change_source', h.change_source, 'reason', h.reason,
        'changed_by', COALESCE(h.changed_by_name,'Faculty'), 'changed_at', h.changed_at
    ) ORDER BY h.changed_at DESC), '[]'::jsonb)
    INTO v_recent_activity
    FROM (SELECT * FROM public.ra_mark_change_history WHERE assessment_id = v_ass.id ORDER BY changed_at DESC LIMIT 8) h
    LEFT JOIN public.profiles p ON p.id = h.student_id;

    RETURN jsonb_build_object(
        'assessment', row_to_json(v_ass)::jsonb,
        'items', v_rows,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'summary', v_summary,
        'grade_distribution', v_grade_dist,
        'recent_activity', v_recent_activity
    );
END;
$function$;

-- ---------------------------------------------------------------------------
-- 3. fn_ra_get_gradebook_grid: add p_sort_by + p_sort_order (including dynamic ass:<uuid>)
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_ra_get_gradebook_grid(uuid,text,text,text,text,text,text,text,integer,integer);

CREATE OR REPLACE FUNCTION public.fn_ra_get_gradebook_grid(
    p_school_id uuid,
    p_academic_year text DEFAULT '2026-27'::text,
    p_term_code text DEFAULT 'ALL'::text,
    p_class_name text DEFAULT 'Class 10'::text,
    p_section_name text DEFAULT 'All'::text,
    p_subject_name text DEFAULT NULL::text,
    p_assessment_type_code text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_sort_by text DEFAULT 'roll_number'::text,
    p_sort_order text DEFAULT 'asc'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_academic_year), '2026-27');
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_columns JSONB;
    v_rows JSONB;
    v_weightages JSONB;
    v_total INTEGER := 0;
    v_kpis JSONB;
    v_sb TEXT := COALESCE(p_sort_by, 'roll_number');
    v_asc BOOLEAN := lower(COALESCE(p_sort_order, 'asc')) = 'asc';
    v_ass_sort_id TEXT := CASE WHEN COALESCE(p_sort_by,'') LIKE 'ass:%' THEN substr(p_sort_by, 5) ELSE NULL END;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'assessment_id', a.id, 'title', a.title, 'assessment_code', a.assessment_code,
        'assessment_type_code', a.assessment_type_code,
        'category', COALESCE(atc.category, 'Summative'),
        'max_marks', a.max_marks, 'weightage_pct', a.weightage_pct,
        'subject_name', a.subject_name, 'is_locked', a.is_locked,
        'evaluation_status', a.evaluation_status
    ) ORDER BY COALESCE(atc.sort_order, 9), a.assessment_date), '[]'::jsonb)
    INTO v_columns
    FROM public.ra_assessments a
    LEFT JOIN public.ra_assessment_type_configs atc ON atc.school_id = a.school_id AND atc.type_code = a.assessment_type_code
    WHERE a.school_id = p_school_id AND a.is_archived = FALSE
      AND COALESCE(a.counts_toward_result, TRUE) = TRUE
      AND a.academic_year = v_fy
      AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
      AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
      AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL')
           OR lower(a.section_name) IN ('all', lower(p_section_name))
           OR lower(a.section_name) LIKE '%' || lower(p_section_name))
      AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
      AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id, 'assessment_type_code', assessment_type_code, 'assessment_label', assessment_label,
        'weightage_pct', weightage_pct, 'max_marks', max_marks, 'is_included', is_included
    ) ORDER BY sort_order), '[]'::jsonb)
    INTO v_weightages
    FROM public.ra_weightage_rules
    WHERE school_id = p_school_id AND (academic_year IS NULL OR public.fn_ra_normalize_fy(academic_year) = v_fy)
      AND (class_name IN ('All Classes', COALESCE(p_class_name,'All Classes')))
      AND (subject_name IN ('All Subjects', COALESCE(p_subject_name,'All Subjects')));

    WITH students AS (
        SELECT DISTINCT ON (p.id)
            p.id AS student_id,
            COALESCE(p.full_name, 'Student') AS student_name,
            COALESCE(p.admission_number, 'ADM-' || upper(substr(p.id::TEXT,1,6))) AS admission_number,
            COALESCE(NULLIF(sca.roll_number,''), p.roll_number::TEXT, '0') AS roll_number,
            COALESCE(p.avatar_url, '') AS avatar_url,
            COALESCE(ac.name, p.class, 'Class 10') AS class_name,
            COALESCE(sec.name, 'A') AS section_name
        FROM public.profiles p
        LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
        WHERE p.school_id = p_school_id AND p.role = 'student'
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(COALESCE(ac.name, p.class,'')) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL')
               OR lower(COALESCE(sec.name,'')) = lower(p_section_name)
               OR lower(COALESCE(sec.name,'')) LIKE '%' || lower(p_section_name)
               OR sec.name IS NULL)
          AND (p_search IS NULL OR btrim(p_search) = '' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR COALESCE(p.admission_number,'') ILIKE '%' || btrim(p_search) || '%')
    )
    SELECT COUNT(*) INTO v_total FROM students;

    WITH students AS (
        SELECT DISTINCT ON (p.id)
            p.id AS student_id,
            COALESCE(p.full_name, 'Student') AS student_name,
            COALESCE(p.admission_number, 'ADM-' || upper(substr(p.id::TEXT,1,6))) AS admission_number,
            COALESCE(NULLIF(sca.roll_number,''), p.roll_number::TEXT, '0') AS roll_number,
            COALESCE(p.avatar_url, '') AS avatar_url,
            COALESCE(ac.name, p.class, 'Class 10') AS class_name,
            COALESCE(sec.name, 'A') AS section_name
        FROM public.profiles p
        LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
        WHERE p.school_id = p_school_id AND p.role = 'student'
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(COALESCE(ac.name, p.class,'')) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL')
               OR lower(COALESCE(sec.name,'')) = lower(p_section_name)
               OR lower(COALESCE(sec.name,'')) LIKE '%' || lower(p_section_name)
               OR sec.name IS NULL)
          AND (p_search IS NULL OR btrim(p_search) = '' OR p.full_name ILIKE '%' || btrim(p_search) || '%' OR COALESCE(p.admission_number,'') ILIKE '%' || btrim(p_search) || '%')
    ),
    ass_scope AS (
        SELECT a.id, a.max_marks, a.weightage_pct
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE
          AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND a.academic_year = v_fy
          AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL')
               OR lower(a.section_name) IN ('all', lower(p_section_name))
               OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
    ),
    scored_raw AS (
        SELECT s.*,
            COALESCE((
                SELECT jsonb_object_agg(a.id::TEXT, jsonb_build_object(
                    'obtained', sm.obtained_marks,
                    'grace', COALESCE(sm.grace_marks, 0),
                    'final', sm.final_marks,
                    'max_marks', a.max_marks,
                    'status', COALESCE(sm.attendance_status,'PRESENT'),
                    'eval_status', COALESCE(sm.evaluation_status,'PENDING'),
                    'is_locked', COALESCE(sm.is_locked, FALSE),
                    'remarks', COALESCE(sm.remarks,'')
                ))
                FROM ass_scope a
                LEFT JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id
            ), '{}'::jsonb) AS marks_map,
            COALESCE((SELECT SUM(COALESCE(sm.obtained_marks, 0)) FROM ass_scope a JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id WHERE sm.attendance_status = 'PRESENT' AND sm.obtained_marks IS NOT NULL), 0) AS total_raw_obtained,
            COALESCE((SELECT SUM(COALESCE(sm.grace_marks, 0)) FROM ass_scope a JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id WHERE sm.attendance_status = 'PRESENT'), 0) AS total_grace,
            COALESCE((SELECT SUM(sm.final_marks) FROM ass_scope a JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id WHERE sm.attendance_status = 'PRESENT' AND sm.final_marks IS NOT NULL), 0) AS total_obtained,
            COALESCE((SELECT SUM(a.max_marks) FROM ass_scope a LEFT JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id WHERE COALESCE(sm.attendance_status,'PRESENT') NOT IN ('EXEMPTED')), 0) AS total_max,
            (SELECT COUNT(*) FROM ass_scope a JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = s.student_id WHERE sm.evaluation_status <> 'PENDING') AS completed_cells,
            (SELECT COUNT(*) FROM ass_scope) AS total_cells
        FROM students s
    ),
    scored AS (
        SELECT sr.*,
            CASE WHEN sr.total_max > 0 THEN ROUND((sr.total_obtained / sr.total_max) * 100.0, 2) ELSE 0 END AS percentage,
            COALESCE((public.fn_ra_resolve_grade(p_school_id, CASE WHEN sr.total_max > 0 THEN ROUND((sr.total_obtained / sr.total_max) * 100.0, 2) ELSE 0 END, NULL) ->> 'grade'), '—') AS grade
        FROM scored_raw sr
    )
    SELECT COALESCE(jsonb_agg(row_json), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT jsonb_build_object(
            'student_id', student_id,
            'student_name', student_name,
            'admission_number', admission_number,
            'roll_number', roll_number,
            'class_name', class_name,
            'section_name', section_name,
            'marks_map', marks_map,
            'total_raw_obtained', total_raw_obtained,
            'total_grace', total_grace,
            'total_obtained', total_obtained,
            'total_max', total_max,
            'percentage', percentage,
            'grade', grade,
            'completed_cells', completed_cells,
            'total_cells', total_cells
        ) AS row_json
        FROM scored
        ORDER BY
            CASE WHEN lower(v_sb) = 'admission_number' AND v_asc THEN admission_number END ASC,
            CASE WHEN lower(v_sb) = 'admission_number' AND NOT v_asc THEN admission_number END DESC,
            CASE WHEN lower(v_sb) = 'student_name' AND v_asc THEN student_name END ASC,
            CASE WHEN lower(v_sb) = 'student_name' AND NOT v_asc THEN student_name END DESC,
            CASE WHEN lower(v_sb) IN ('total_obtained','total') AND v_asc THEN total_obtained END ASC,
            CASE WHEN lower(v_sb) IN ('total_obtained','total') AND NOT v_asc THEN total_obtained END DESC,
            CASE WHEN lower(v_sb) = 'percentage' AND v_asc THEN percentage END ASC,
            CASE WHEN lower(v_sb) = 'percentage' AND NOT v_asc THEN percentage END DESC,
            CASE WHEN lower(v_sb) = 'grade' AND v_asc THEN grade END ASC,
            CASE WHEN lower(v_sb) = 'grade' AND NOT v_asc THEN grade END DESC,
            CASE WHEN v_ass_sort_id IS NOT NULL AND v_asc THEN COALESCE(NULLIF((marks_map -> v_ass_sort_id ->> 'final'), '')::NUMERIC, -1) END ASC,
            CASE WHEN v_ass_sort_id IS NOT NULL AND NOT v_asc THEN COALESCE(NULLIF((marks_map -> v_ass_sort_id ->> 'final'), '')::NUMERIC, -1) END DESC,
            CASE WHEN lower(v_sb) = 'roll_number' AND NOT v_asc THEN LPAD(regexp_replace(roll_number, '[^0-9]', '', 'g'), 8, '0') END DESC,
            LPAD(regexp_replace(roll_number, '[^0-9]', '', 'g'), 8, '0') ASC,
            student_name ASC
        LIMIT v_limit OFFSET v_offset
    ) page_s;

    v_kpis := jsonb_build_object(
        'total_students', v_total,
        'assessments_count', jsonb_array_length(v_columns),
        'locked_gradebooks', (SELECT COUNT(*) FROM public.ra_assessments a WHERE a.school_id = p_school_id AND a.is_locked = TRUE AND a.is_archived = FALSE),
        'completed_marks', (SELECT COUNT(*) FROM public.ra_student_marks sm JOIN public.ra_assessments a ON a.id = sm.assessment_id WHERE a.school_id = p_school_id AND a.academic_year = v_fy AND COALESCE(a.counts_toward_result, TRUE) = TRUE AND sm.evaluation_status <> 'PENDING')
    );

    RETURN jsonb_build_object(
        'columns', v_columns,
        'items', v_rows,
        'weightages', v_weightages,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis
    );
END;
$function$;

-- ---------------------------------------------------------------------------
-- 4. fn_ra_list_moderation_queue: support sorting on every column
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_ra_list_moderation_queue(
    p_school_id uuid,
    p_academic_year text DEFAULT NULL::text,
    p_term_code text DEFAULT NULL::text,
    p_class_name text DEFAULT NULL::text,
    p_section_name text DEFAULT NULL::text,
    p_subject_name text DEFAULT NULL::text,
    p_status_filter text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'updated_at'::text,
    p_sort_order text DEFAULT 'desc'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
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
        WHEN 'class_name' THEN 'a.class_name || '' '' || COALESCE(a.subject_name, '''')'
        WHEN 'subject_name' THEN 'a.subject_name'
        WHEN 'evaluated_count' THEN '(SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> ''PENDING'')'
        WHEN 'class_avg' THEN 'COALESCE((SELECT ROUND(AVG(sm.final_marks), 1) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.attendance_status = ''PRESENT''), 0)'
        WHEN 'evaluator_name' THEN 'COALESCE(a.assigned_evaluator_name, ''Unassigned'')'
        WHEN 'moderation_status' THEN 'a.moderation_status'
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
      AND COALESCE(a.counts_toward_result, TRUE) = TRUE
      AND (v_fy IS NULL OR a.academic_year = v_fy)
      AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
      AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
      AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
      AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
      AND (p_search IS NULL OR btrim(p_search) = '' OR a.title ILIKE '%' || btrim(p_search) || '%' OR a.subject_name ILIKE '%' || btrim(p_search) || '%');

    SELECT COUNT(*)
    INTO v_total
    FROM public.ra_assessments a
    WHERE a.school_id = p_school_id AND a.is_archived = FALSE
      AND COALESCE(a.counts_toward_result, TRUE) = TRUE
      AND (v_fy IS NULL OR a.academic_year = v_fy)
      AND (p_term_code IS NULL OR btrim(p_term_code) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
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
                   public.fn_ra_target_student_count(a.id) AS total_students,
                   COALESCE((SELECT ROUND(AVG(sm.final_marks), 1) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.attendance_status = 'PRESENT'), 0) AS class_avg,
                   COALESCE((SELECT jsonb_agg(jsonb_build_object('action', aa.action, 'actor', aa.actor_name, 'remarks', aa.remarks, 'created_at', aa.created_at) ORDER BY aa.created_at DESC)
                             FROM public.ra_approval_actions aa WHERE aa.entity_id = a.id), '[]'::jsonb) AS history
            FROM public.ra_assessments a
            WHERE a.school_id = $1 AND a.is_archived = FALSE
              AND COALESCE(a.counts_toward_result, TRUE) = TRUE
              AND ($2 IS NULL OR a.academic_year = $2)
              AND ($3 IS NULL OR btrim($3) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = $3)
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
$function$;

-- ---------------------------------------------------------------------------
-- 5. fn_ra_list_results: support sorting on every column across pages
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_ra_list_results(
    p_school_id uuid,
    p_academic_year text DEFAULT '2026-27'::text,
    p_term_code text DEFAULT 'ALL'::text,
    p_class_name text DEFAULT NULL::text,
    p_section_name text DEFAULT NULL::text,
    p_subject_name text DEFAULT NULL::text,
    p_result_status text DEFAULT NULL::text,
    p_publication_filter text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'percentage'::text,
    p_sort_order text DEFAULT 'desc'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_exam_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_is_all_terms BOOLEAN := (p_term_code IS NULL OR UPPER(BTRIM(p_term_code)) IN ('', 'ALL', 'OPTIONAL'));
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page, 1) - 1) * GREATEST(1, COALESCE(p_page_size, 10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size, 10)));
    v_total INTEGER := 0;
    v_rows JSONB := '[]'::jsonb;
    v_kpis JSONB;
    v_grade_dist JSONB;
    v_subject_summary JSONB;
    v_term_trend JSONB;
    v_sb TEXT := lower(COALESCE(p_sort_by, 'percentage'));
    v_asc BOOLEAN := lower(COALESCE(p_sort_order, 'desc')) = 'asc';
BEGIN
    WITH filtered AS (
        SELECT r.*,
               COALESCE(p.full_name, 'Student') AS student_name,
               COALESCE(p.admission_number, 'ADM-' || UPPER(SUBSTR(r.student_id::TEXT, 1, 6))) AS admission_number,
               COALESCE(p.avatar_url, '') AS avatar_url
        FROM public.ra_student_results r
        JOIN public.profiles p ON p.id = r.student_id
        WHERE r.school_id = p_school_id
          AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (v_is_all_terms OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(r.class_name) = LOWER(p_class_name))
          AND (p_section_name IS NULL OR BTRIM(p_section_name) IN ('', 'All', 'ALL') OR LOWER(r.section_name) = LOWER(p_section_name) OR LOWER(r.section_name) LIKE '%' || LOWER(p_section_name))
          AND (p_subject_name IS NULL OR BTRIM(p_subject_name) IN ('', 'All Subjects', 'ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE LOWER(sb ->> 'subject_name') = LOWER(p_subject_name)))
          AND (p_exam_id IS NULL OR EXISTS (
               SELECT 1 FROM public.ra_assessments a
               WHERE a.exam_id = p_exam_id AND a.school_id = p_school_id AND a.is_archived = FALSE
                 AND (EXISTS (SELECT 1 FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.student_id = r.student_id)
                      OR (LOWER(a.class_name) = LOWER(r.class_name)
                          AND (a.section_name IN ('All', '') OR LOWER(a.section_name) = LOWER(r.section_name) OR LOWER(r.section_name) LIKE '%' || LOWER(a.section_name))))
          ))
          AND (p_result_status IS NULL OR BTRIM(p_result_status) IN ('', 'ALL') OR r.result_status = UPPER(BTRIM(p_result_status)))
          AND (p_publication_filter IS NULL OR BTRIM(p_publication_filter) IN ('', 'ALL')
               OR (UPPER(BTRIM(p_publication_filter)) = 'PUBLISHED' AND r.is_published = TRUE)
               OR (UPPER(BTRIM(p_publication_filter)) = 'PENDING' AND r.is_published = FALSE)
               OR r.approval_status = UPPER(BTRIM(p_publication_filter)))
          AND (p_search IS NULL OR BTRIM(p_search) = '' OR p.full_name ILIKE '%' || BTRIM(p_search) || '%' OR COALESCE(p.admission_number, '') ILIKE '%' || BTRIM(p_search) || '%')
    ),
    base AS (
        SELECT DISTINCT ON (student_id, academic_year) *
        FROM filtered
        ORDER BY student_id, academic_year,
                 CASE WHEN v_is_all_terms AND term_code = 'ALL' THEN 0 ELSE 1 END,
                 is_published DESC, updated_at DESC
    )
    SELECT
        COUNT(*),
        jsonb_build_object(
            'total_students', COUNT(*),
            'results_generated', COUNT(*),
            'results_published', COUNT(*) FILTER (WHERE is_published = TRUE),
            'pending_results', COUNT(*) FILTER (WHERE is_published = FALSE),
            'pass_count', COUNT(*) FILTER (WHERE result_status IN ('PASS', 'DISTINCTION')),
            'fail_count', COUNT(*) FILTER (WHERE result_status = 'FAIL'),
            'distinction_count', COUNT(*) FILTER (WHERE result_status = 'DISTINCTION'),
            'pass_rate', CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE result_status IN ('PASS', 'DISTINCTION'))::NUMERIC / COUNT(*)) * 100.0, 1) ELSE 0 END,
            'fail_rate', CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE result_status = 'FAIL')::NUMERIC / COUNT(*)) * 100.0, 1) ELSE 0 END,
            'avg_percentage', COALESCE(ROUND(AVG(percentage), 1), 0),
            'highest_pct', COALESCE(MAX(percentage), 0),
            'lowest_pct', COALESCE(MIN(percentage), 0),
            'revaluation_requests', (SELECT COUNT(*) FROM public.ra_revaluation_requests rv WHERE rv.school_id = p_school_id),
            'improvement_candidates', (SELECT COUNT(*) FROM public.ra_remedial_assignments ra WHERE ra.school_id = p_school_id)
        )
    INTO v_total, v_kpis
    FROM base;

    WITH filtered AS (
        SELECT r.*,
               COALESCE(p.full_name, 'Student') AS student_name,
               COALESCE(p.admission_number, 'ADM-' || UPPER(SUBSTR(r.student_id::TEXT, 1, 6))) AS admission_number,
               COALESCE(p.avatar_url, '') AS avatar_url
        FROM public.ra_student_results r
        JOIN public.profiles p ON p.id = r.student_id
        WHERE r.school_id = p_school_id
          AND (v_fy IS NULL OR r.academic_year = v_fy)
          AND (v_is_all_terms OR r.term_code = p_term_code)
          AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(r.class_name) = LOWER(p_class_name))
          AND (p_section_name IS NULL OR BTRIM(p_section_name) IN ('', 'All', 'ALL') OR LOWER(r.section_name) = LOWER(p_section_name) OR LOWER(r.section_name) LIKE '%' || LOWER(p_section_name))
          AND (p_subject_name IS NULL OR BTRIM(p_subject_name) IN ('', 'All Subjects', 'ALL')
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(r.subject_breakdown) sb WHERE LOWER(sb ->> 'subject_name') = LOWER(p_subject_name)))
          AND (p_exam_id IS NULL OR EXISTS (
               SELECT 1 FROM public.ra_assessments a
               WHERE a.exam_id = p_exam_id AND a.school_id = p_school_id AND a.is_archived = FALSE
                 AND (EXISTS (SELECT 1 FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.student_id = r.student_id)
                      OR (LOWER(a.class_name) = LOWER(r.class_name)
                          AND (a.section_name IN ('All', '') OR LOWER(a.section_name) = LOWER(r.section_name) OR LOWER(r.section_name) LIKE '%' || LOWER(a.section_name))))
          ))
          AND (p_result_status IS NULL OR BTRIM(p_result_status) IN ('', 'ALL') OR r.result_status = UPPER(BTRIM(p_result_status)))
          AND (p_publication_filter IS NULL OR BTRIM(p_publication_filter) IN ('', 'ALL')
               OR (UPPER(BTRIM(p_publication_filter)) = 'PUBLISHED' AND r.is_published = TRUE)
               OR (UPPER(BTRIM(p_publication_filter)) = 'PENDING' AND r.is_published = FALSE)
               OR r.approval_status = UPPER(BTRIM(p_publication_filter)))
          AND (p_search IS NULL OR BTRIM(p_search) = '' OR p.full_name ILIKE '%' || BTRIM(p_search) || '%' OR COALESCE(p.admission_number, '') ILIKE '%' || BTRIM(p_search) || '%')
    ),
    base AS (
        SELECT DISTINCT ON (student_id, academic_year) *
        FROM filtered
        ORDER BY student_id, academic_year,
                 CASE WHEN v_is_all_terms AND term_code = 'ALL' THEN 0 ELSE 1 END,
                 is_published DESC, updated_at DESC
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
            CASE WHEN v_sb = 'admission_number' AND v_asc THEN admission_number END ASC,
            CASE WHEN v_sb = 'admission_number' AND NOT v_asc THEN admission_number END DESC,
            CASE WHEN v_sb = 'student_name' AND v_asc THEN student_name END ASC,
            CASE WHEN v_sb = 'student_name' AND NOT v_asc THEN student_name END DESC,
            CASE WHEN v_sb = 'class_name' AND v_asc THEN class_name || ' ' || COALESCE(section_name,'') END ASC,
            CASE WHEN v_sb = 'class_name' AND NOT v_asc THEN class_name || ' ' || COALESCE(section_name,'') END DESC,
            CASE WHEN v_sb = 'total_obtained_marks' AND v_asc THEN total_obtained_marks END ASC,
            CASE WHEN v_sb = 'total_obtained_marks' AND NOT v_asc THEN total_obtained_marks END DESC,
            CASE WHEN v_sb = 'percentage' AND v_asc THEN percentage END ASC,
            CASE WHEN v_sb = 'percentage' AND NOT v_asc THEN percentage END DESC,
            CASE WHEN v_sb IN ('grade','cgpa') AND v_asc THEN COALESCE(cgpa, 0) END ASC,
            CASE WHEN v_sb IN ('grade','cgpa') AND NOT v_asc THEN COALESCE(cgpa, 0) END DESC,
            CASE WHEN v_sb = 'result_status' AND v_asc THEN result_status END ASC,
            CASE WHEN v_sb = 'result_status' AND NOT v_asc THEN result_status END DESC,
            CASE WHEN v_sb IN ('is_published','publication') AND v_asc THEN (CASE WHEN is_published THEN 'PUBLISHED' ELSE COALESCE(approval_status,'DRAFT') END) END ASC,
            CASE WHEN v_sb IN ('is_published','publication') AND NOT v_asc THEN (CASE WHEN is_published THEN 'PUBLISHED' ELSE COALESCE(approval_status,'DRAFT') END) END DESC,
            CASE WHEN v_sb = 'class_rank' AND v_asc THEN COALESCE(class_rank, 999999) END ASC,
            CASE WHEN v_sb = 'class_rank' AND NOT v_asc THEN COALESCE(class_rank, 999999) END DESC,
            percentage DESC, student_name ASC
        LIMIT v_limit OFFSET v_offset
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('grade', grade, 'count', cnt) ORDER BY cnt DESC), '[]'::jsonb)
    INTO v_grade_dist
    FROM (
        SELECT grade, COUNT(*) AS cnt
        FROM (
            SELECT DISTINCT ON (r.student_id, r.academic_year) r.grade
            FROM public.ra_student_results r
            WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
              AND (v_is_all_terms OR r.term_code = p_term_code)
              AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(r.class_name) = LOWER(p_class_name))
            ORDER BY r.student_id, r.academic_year, CASE WHEN v_is_all_terms AND r.term_code = 'ALL' THEN 0 ELSE 1 END, r.updated_at DESC
        ) dedup_g
        GROUP BY grade
    ) gd;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'subject_name', subject_name, 'avg_pct', avg_pct, 'pass_rate', pass_rate, 'total_students', total_students
    ) ORDER BY subject_name), '[]'::jsonb)
    INTO v_subject_summary
    FROM (
        SELECT sub ->> 'subject_name' AS subject_name,
               ROUND(AVG((sub ->> 'percentage')::NUMERIC), 1) AS avg_pct,
               ROUND((COUNT(*) FILTER (WHERE COALESCE((sub ->> 'is_pass')::BOOLEAN, TRUE))::NUMERIC / GREATEST(1, COUNT(*))) * 100.0, 1) AS pass_rate,
               COUNT(*) AS total_students
        FROM (
            SELECT DISTINCT ON (r.student_id, r.academic_year) r.subject_breakdown
            FROM public.ra_student_results r
            WHERE r.school_id = p_school_id AND (v_fy IS NULL OR r.academic_year = v_fy)
              AND (v_is_all_terms OR r.term_code = p_term_code)
              AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(r.class_name) = LOWER(p_class_name))
            ORDER BY r.student_id, r.academic_year, CASE WHEN v_is_all_terms AND r.term_code = 'ALL' THEN 0 ELSE 1 END, r.updated_at DESC
        ) dedup_s, jsonb_array_elements(dedup_s.subject_breakdown) AS sub
        WHERE (p_subject_name IS NULL OR BTRIM(p_subject_name) IN ('', 'All Subjects', 'ALL') OR LOWER(sub ->> 'subject_name') = LOWER(p_subject_name))
        GROUP BY sub ->> 'subject_name'
    ) s_agg;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('term_code', term_code, 'academic_year', academic_year, 'avg_pct', avg_pct, 'students', students) ORDER BY academic_year, term_code), '[]'::jsonb)
    INTO v_term_trend
    FROM (
        SELECT term_code, academic_year, ROUND(AVG(percentage), 1) AS avg_pct, COUNT(*) AS students
        FROM public.ra_student_results WHERE school_id = p_school_id GROUP BY academic_year, term_code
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
$function$;

-- ---------------------------------------------------------------------------
-- 6. fn_ra_list_publication_batches: add p_sort_by + p_sort_order
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_ra_list_publication_batches(uuid,text,integer,integer);

CREATE OR REPLACE FUNCTION public.fn_ra_list_publication_batches(
    p_school_id uuid,
    p_academic_year text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_order text DEFAULT 'desc'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_fy TEXT := public.fn_ra_normalize_fy(p_academic_year);
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_total INTEGER := 0;
    v_items JSONB := '[]'::jsonb;
    v_kpis JSONB;
    v_sb TEXT := lower(COALESCE(p_sort_by, 'created_at'));
    v_asc BOOLEAN := lower(COALESCE(p_sort_order, 'desc')) = 'asc';
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.ra_publication_batches b
    WHERE b.school_id = p_school_id AND (v_fy IS NULL OR b.academic_year = v_fy);

    SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb), '[]'::jsonb) INTO v_items
    FROM (
        SELECT * FROM public.ra_publication_batches b
        WHERE b.school_id = p_school_id AND (v_fy IS NULL OR b.academic_year = v_fy)
        ORDER BY
            CASE WHEN v_sb = 'publication_code' AND v_asc THEN b.publication_code END ASC,
            CASE WHEN v_sb = 'publication_code' AND NOT v_asc THEN b.publication_code END DESC,
            CASE WHEN v_sb IN ('published_count','students') AND v_asc THEN b.published_count END ASC,
            CASE WHEN v_sb IN ('published_count','students') AND NOT v_asc THEN b.published_count END DESC,
            CASE WHEN v_sb = 'status' AND v_asc THEN b.status END ASC,
            CASE WHEN v_sb = 'status' AND NOT v_asc THEN b.status END DESC,
            CASE WHEN v_sb IN ('created_at','published_at') AND v_asc THEN b.created_at END ASC,
            b.created_at DESC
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
$function$;

-- ---------------------------------------------------------------------------
-- 7. fn_ra_list_revaluation_requests: add fee_status & revised_marks sort cols
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_ra_list_revaluation_requests(
    p_school_id uuid,
    p_academic_year text DEFAULT NULL::text,
    p_term_code text DEFAULT NULL::text,
    p_class_name text DEFAULT NULL::text,
    p_section_name text DEFAULT NULL::text,
    p_subject_name text DEFAULT NULL::text,
    p_request_type text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'submitted_at'::text,
    p_sort_order text DEFAULT 'desc'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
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
        WHEN 'revised_marks' THEN 'COALESCE(rv.revised_marks, rv.original_marks)'
        WHEN 'fee_status' THEN 'COALESCE(inv.status::TEXT, rv.payment_status)'
        WHEN 'status' THEN 'rv.status'
        ELSE 'rv.submitted_at'
    END;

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
$function$;

-- ---------------------------------------------------------------------------
-- 8. fn_ra_list_audit_logs: add p_sort_by + p_sort_order
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_ra_list_audit_logs(uuid,text,text,text,integer,integer);

CREATE OR REPLACE FUNCTION public.fn_ra_list_audit_logs(
    p_school_id uuid,
    p_search text DEFAULT NULL::text,
    p_category text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 25,
    p_sort_by text DEFAULT 'occurred_at'::text,
    p_sort_order text DEFAULT 'desc'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,25)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,25)));
    v_total INTEGER := 0;
    v_items JSONB;
    v_kpis JSONB;
    v_categories JSONB;
    v_sb TEXT := lower(COALESCE(p_sort_by, 'occurred_at'));
    v_asc BOOLEAN := lower(COALESCE(p_sort_order, 'desc')) = 'asc';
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
        ORDER BY
            CASE WHEN v_sb = 'actor_name' AND v_asc THEN actor_name END ASC,
            CASE WHEN v_sb = 'actor_name' AND NOT v_asc THEN actor_name END DESC,
            CASE WHEN v_sb = 'action' AND v_asc THEN action END ASC,
            CASE WHEN v_sb = 'action' AND NOT v_asc THEN action END DESC,
            CASE WHEN v_sb = 'event_category' AND v_asc THEN event_category END ASC,
            CASE WHEN v_sb = 'event_category' AND NOT v_asc THEN event_category END DESC,
            CASE WHEN v_sb = 'target_name' AND v_asc THEN target_name END ASC,
            CASE WHEN v_sb = 'target_name' AND NOT v_asc THEN target_name END DESC,
            CASE WHEN v_sb = 'result' AND v_asc THEN result END ASC,
            CASE WHEN v_sb = 'result' AND NOT v_asc THEN result END DESC,
            CASE WHEN v_sb = 'occurred_at' AND v_asc THEN occurred_at END ASC,
            occurred_at DESC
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
$function$;

-- ---------------------------------------------------------------------------
-- 9. Studio Assignments & Templates DB sorting
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_ra_studio_list_assignments(uuid,uuid,text);

CREATE OR REPLACE FUNCTION public.fn_ra_studio_list_assignments(
    p_school_id uuid,
    p_template_id uuid DEFAULT NULL::uuid,
    p_academic_year text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'priority_score'::text,
    p_sort_order text DEFAULT 'desc'::text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_items JSONB;
    v_sb TEXT := lower(COALESCE(p_sort_by, 'priority_score'));
    v_asc BOOLEAN := lower(COALESCE(p_sort_order, 'desc')) = 'asc';
BEGIN
    SELECT COALESCE(jsonb_agg(row_json), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT jsonb_build_object(
            'id', a.id,
            'template_id', a.template_id,
            'template_name', t.template_name,
            'template_status', t.approval_status,
            'campus_id', a.campus_id,
            'campus_name', COALESCE(c.name, 'All Campuses'),
            'academic_year', a.academic_year,
            'institution_tier', a.institution_tier,
            'department_name', a.department_name,
            'programme_name', a.programme_name,
            'class_name', a.class_name,
            'section_name', a.section_name,
            'course_name', a.course_name,
            'semester_label', a.semester_label,
            'exam_id', a.exam_id,
            'exam_title', COALESCE(ex.title, 'All Exams'),
            'assessment_type_code', a.assessment_type_code,
            'student_category', a.student_category,
            'priority_score', a.priority_score,
            'effective_from', a.effective_from,
            'effective_to', a.effective_to,
            'is_active', a.is_active,
            'notes', a.notes,
            'updated_at', a.updated_at
        ) AS row_json
        FROM public.ra_template_assignments a
        JOIN public.ra_report_templates t ON t.id = a.template_id
        LEFT JOIN public.campuses c ON c.id = a.campus_id
        LEFT JOIN public.exams ex ON ex.id = a.exam_id
        WHERE a.school_id = p_school_id
          AND (p_template_id IS NULL OR a.template_id = p_template_id)
          AND (p_academic_year IS NULL OR BTRIM(p_academic_year) IN ('','ALL') OR a.academic_year = public.fn_ra_normalize_fy(p_academic_year))
        ORDER BY
            CASE WHEN v_sb = 'template_name' AND v_asc THEN t.template_name END ASC,
            CASE WHEN v_sb = 'template_name' AND NOT v_asc THEN t.template_name END DESC,
            CASE WHEN v_sb = 'class_name' AND v_asc THEN a.class_name || ' ' || COALESCE(a.section_name,'') END ASC,
            CASE WHEN v_sb = 'class_name' AND NOT v_asc THEN a.class_name || ' ' || COALESCE(a.section_name,'') END DESC,
            CASE WHEN v_sb = 'exam_title' AND v_asc THEN COALESCE(ex.title, 'All Exams') END ASC,
            CASE WHEN v_sb = 'exam_title' AND NOT v_asc THEN COALESCE(ex.title, 'All Exams') END DESC,
            CASE WHEN v_sb = 'priority_score' AND v_asc THEN a.priority_score END ASC,
            CASE WHEN v_sb = 'priority_score' AND NOT v_asc THEN a.priority_score END DESC,
            a.priority_score DESC, a.updated_at DESC
    ) sub;

    RETURN jsonb_build_object('items', v_items);
END;
$function$;

COMMIT;
