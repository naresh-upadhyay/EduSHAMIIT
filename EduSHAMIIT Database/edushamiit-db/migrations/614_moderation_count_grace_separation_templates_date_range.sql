-- ============================================================================
-- MIGRATION 614: Moderation Roster Parity, Cumulative Grace Separation,
-- Revaluation Sync, Result Date-Range Config, & Institutional Report Templates
-- ============================================================================
BEGIN;

-- 1. Extend ra_report_templates with curation / standard-recommendation metadata
ALTER TABLE public.ra_report_templates
    ADD COLUMN IF NOT EXISTS template_code VARCHAR(64),
    ADD COLUMN IF NOT EXISTS recommended_for VARCHAR(160) DEFAULT 'All Classes • Standard School Report',
    ADD COLUMN IF NOT EXISTS institution_tier VARCHAR(60) DEFAULT 'SCHOOL',
    ADD COLUMN IF NOT EXISTS description TEXT DEFAULT '';

CREATE UNIQUE INDEX IF NOT EXISTS uq_ra_report_templates_school_code
    ON public.ra_report_templates (school_id, template_code)
    WHERE template_code IS NOT NULL;

-- 2. Shared targeted roster counter used consistently by Evaluation & Moderation
CREATE OR REPLACE FUNCTION public.fn_ra_target_student_count(p_assessment_id uuid)
RETURNS INTEGER
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_ass public.ra_assessments%ROWTYPE;
    v_assignee_cnt INTEGER := 0;
    v_roster_cnt INTEGER := 0;
    v_marks_cnt INTEGER := 0;
BEGIN
    SELECT * INTO v_ass FROM public.ra_assessments WHERE id = p_assessment_id;
    IF v_ass.id IS NULL THEN
        RETURN 0;
    END IF;

    SELECT COUNT(*) INTO v_marks_cnt
    FROM public.ra_student_marks sm
    WHERE sm.assessment_id = v_ass.id;

    -- For Work Assignments that explicitly assign specific students, honor that targeted subset
    IF v_ass.work_item_id IS NOT NULL THEN
        SELECT COUNT(DISTINCT wia.user_id) INTO v_assignee_cnt
        FROM public.work_item_assignees wia
        JOIN public.profiles p ON p.id = wia.user_id
        WHERE wia.work_item_id = v_ass.work_item_id
          AND LOWER(COALESCE(p.role, '')) = 'student';
    END IF;

    IF v_assignee_cnt > 0 THEN
        RETURN GREATEST(v_assignee_cnt, v_marks_cnt);
    END IF;

    SELECT COUNT(DISTINCT sca.student_id) INTO v_roster_cnt
    FROM public.student_class_assignments sca
    JOIN public.academic_classes ac ON ac.id = sca.class_id
    LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
    WHERE sca.school_id = v_ass.school_id
      AND COALESCE(sca.status, 'ACTIVE') = 'ACTIVE'
      AND LOWER(ac.name) = LOWER(v_ass.class_name)
      AND (
          v_ass.section_name IS NULL
          OR BTRIM(v_ass.section_name) IN ('', 'All', 'ALL', 'All Sections')
          OR LOWER(COALESCE(sec.name, '')) = LOWER(BTRIM(v_ass.section_name))
          OR LOWER(COALESCE(sec.name, '')) LIKE '%' || LOWER(BTRIM(v_ass.section_name))
      );

    RETURN GREATEST(v_roster_cnt, v_marks_cnt);
END;
$$;

-- 3. Sync fn_ra_list_assessments to use fn_ra_target_student_count cleanly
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
AS $$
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
          AND (p_exam_id IS NULL OR a.exam_id = p_exam_id)
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR upper(btrim(p_term_code)) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
        GROUP BY a.class_name
    ) bc;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY label), '[]'::jsonb)
    INTO v_by_subject
    FROM (
        SELECT a.subject_name AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE a.evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND (p_exam_id IS NULL OR a.exam_id = p_exam_id)
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR upper(btrim(p_term_code)) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
        GROUP BY a.subject_name
    ) bs;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('label', label, 'total', total, 'completed', completed) ORDER BY total DESC), '[]'::jsonb)
    INTO v_by_evaluator
    FROM (
        SELECT COALESCE(a.assigned_evaluator_name, 'Unassigned') AS label, COUNT(*) AS total,
               COUNT(*) FILTER (WHERE a.evaluation_status IN ('SUBMITTED','VERIFICATION','MODERATION','APPROVED')) AS completed
        FROM public.ra_assessments a
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND (p_exam_id IS NULL OR a.exam_id = p_exam_id)
          AND (v_fy IS NULL OR a.academic_year = v_fy)
          AND (p_term_code IS NULL OR upper(btrim(p_term_code)) IN ('','ALL','OPTIONAL') OR a.term_code IS NULL OR a.term_code = p_term_code)
          AND (p_assessment_type_code IS NULL OR btrim(p_assessment_type_code) IN ('','ALL') OR a.assessment_type_code = p_assessment_type_code)
          AND (p_class_name IS NULL OR btrim(p_class_name) IN ('','All Classes','ALL') OR lower(a.class_name) = lower(p_class_name))
          AND (p_section_name IS NULL OR btrim(p_section_name) IN ('','All','ALL') OR lower(a.section_name) IN ('all', lower(p_section_name)) OR lower(a.section_name) LIKE '%' || lower(p_section_name))
          AND (p_subject_name IS NULL OR btrim(p_subject_name) IN ('','All Subjects','ALL') OR lower(a.subject_name) = lower(p_subject_name))
        GROUP BY COALESCE(a.assigned_evaluator_name, 'Unassigned')
        LIMIT 8
    ) be;

    RETURN jsonb_build_object(
        'items', v_rows,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis,
        'by_class', v_by_class,
        'by_subject', v_by_subject,
        'by_evaluator', v_by_evaluator
    );
END;
$$;

-- 4. Fix fn_ra_list_moderation_queue so total_students uses fn_ra_target_student_count(a.id)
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
AS $$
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
$$;

-- 5. Fix Gradebook Grid to respect counts_toward_result, return grace marks + final, and normalize section/term filters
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
    p_page_size integer DEFAULT 10
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_academic_year), '2026-27');
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page,1) - 1) * GREATEST(1, COALESCE(p_page_size,10)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size,10)));
    v_columns JSONB;
    v_rows JSONB;
    v_weightages JSONB;
    v_total INTEGER := 0;
    v_kpis JSONB;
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
    scored AS (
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
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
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
        'percentage', CASE WHEN total_max > 0 THEN ROUND((total_obtained / total_max) * 100.0, 2) ELSE 0 END,
        'grade', (public.fn_ra_resolve_grade(p_school_id, CASE WHEN total_max > 0 THEN ROUND((total_obtained / total_max) * 100.0, 2) ELSE 0 END, NULL) ->> 'grade'),
        'completed_cells', completed_cells,
        'total_cells', total_cells
    ) ORDER BY LPAD(regexp_replace(roll_number, '[^0-9]', '', 'g'), 8, '0'), student_name), '[]'::jsonb)
    INTO v_rows
    FROM (SELECT * FROM scored ORDER BY LPAD(regexp_replace(roll_number, '[^0-9]', '', 'g'), 8, '0'), student_name LIMIT v_limit OFFSET v_offset) page_s;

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
$$;

-- 6. Upgrade fn_ra_list_eligible_assessments_for_results with Date-Time Range filtering (Term/Period selection)
DROP FUNCTION IF EXISTS public.fn_ra_list_eligible_assessments_for_results(uuid, text, text, text, text);
CREATE OR REPLACE FUNCTION public.fn_ra_list_eligible_assessments_for_results(
    p_school_id uuid,
    p_academic_year text DEFAULT '2026-27'::text,
    p_term_code text DEFAULT 'ALL'::text,
    p_class_name text DEFAULT NULL::text,
    p_section_name text DEFAULT NULL::text,
    p_date_from date DEFAULT NULL::date,
    p_date_to date DEFAULT NULL::date
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_academic_year), '2026-27');
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', a.id,
        'assessment_code', a.assessment_code,
        'title', a.title,
        'assessment_source', a.assessment_source,
        'assessment_type_code', a.assessment_type_code,
        'type_label', COALESCE(tc.type_name, a.assessment_type_code),
        'academic_year', a.academic_year,
        'class_name', a.class_name,
        'section_name', a.section_name,
        'subject_name', a.subject_name,
        'max_marks', a.max_marks,
        'weightage_pct', COALESCE(wr.weightage_pct, tc.default_weightage, a.weightage_pct, 10.0),
        'is_weightage_included', (
            COALESCE(wr.is_included, tc.include_in_final, TRUE)
            AND COALESCE(wr.weightage_pct, tc.default_weightage, a.weightage_pct, 10.0) > 0
        ),
        'assessment_date', a.assessment_date,
        'target_students', public.fn_ra_target_student_count(a.id),
        'evaluated_students', (SELECT COUNT(*) FROM public.ra_student_marks sm WHERE sm.assessment_id = a.id AND sm.evaluation_status <> 'PENDING')
    ) ORDER BY a.assessment_date DESC NULLS LAST, a.assessment_source, a.title), '[]'::jsonb)
    INTO v_items
    FROM public.ra_assessments a
    LEFT JOIN public.ra_assessment_type_configs tc
        ON tc.school_id = a.school_id AND tc.type_code = a.assessment_type_code
    LEFT JOIN LATERAL (
        SELECT w.weightage_pct, w.is_included
        FROM public.ra_weightage_rules w
        WHERE w.school_id = a.school_id
          AND w.assessment_type_code = a.assessment_type_code
          AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = a.academic_year)
          AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(a.class_name))
          AND (w.section_name IS NULL OR UPPER(w.section_name) IN ('ALL', 'ALL SECTIONS', '')
               OR LOWER(w.section_name) = LOWER(a.section_name)
               OR LOWER(a.section_name) LIKE '%' || LOWER(w.section_name))
          AND (w.subject_name IS NULL OR UPPER(w.subject_name) IN ('ALL', 'ALL SUBJECTS') OR LOWER(w.subject_name) = LOWER(a.subject_name))
        ORDER BY
            CASE WHEN LOWER(COALESCE(w.subject_name, '')) = LOWER(a.subject_name) THEN 0 ELSE 1 END,
            CASE WHEN LOWER(COALESCE(w.section_name, '')) NOT IN ('all', 'all sections', '') THEN 0 ELSE 1 END,
            CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(a.class_name) THEN 0 ELSE 1 END,
            w.sort_order ASC NULLS LAST
        LIMIT 1
    ) wr ON TRUE
    WHERE a.school_id = p_school_id
      AND COALESCE(a.is_archived, FALSE) = FALSE
      AND COALESCE(a.counts_toward_result, TRUE) = TRUE
      AND a.academic_year = v_fy
      AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(a.class_name) = LOWER(p_class_name))
      AND (p_section_name IS NULL OR BTRIM(p_section_name) IN ('', 'All', 'ALL') OR a.section_name IN ('All', p_section_name) OR LOWER(a.section_name) = LOWER(p_section_name))
      AND (p_date_from IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) >= p_date_from)
      AND (p_date_to IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) <= p_date_to);

    RETURN jsonb_build_object(
        'academic_year', v_fy,
        'date_from', p_date_from,
        'date_to', p_date_to,
        'items', v_items
    );
END;
$$;

-- 7. Upgrade fn_ra_recalculate_results: separate raw_obtained_marks vs cumulative grace_marks,
-- persist custom result_config (title, period, dates, template_id, display options)
DROP FUNCTION IF EXISTS public.fn_ra_recalculate_results(uuid, text, text, text, text, boolean, text, uuid, uuid[]);
CREATE OR REPLACE FUNCTION public.fn_ra_recalculate_results(
    p_school_id uuid,
    p_academic_year text DEFAULT '2026-27'::text,
    p_term_code text DEFAULT 'ALL'::text,
    p_class_name text DEFAULT NULL::text,
    p_section_name text DEFAULT NULL::text,
    p_create_revision boolean DEFAULT false,
    p_revision_reason text DEFAULT 'Automated result generation'::text,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_included_assessment_ids uuid[] DEFAULT NULL::uuid[],
    p_result_config jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_academic_year), '2026-27');
    v_term_key TEXT := 'ALL';
    v_settings JSONB;
    v_min_pass NUMERIC;
    v_scheme_id UUID;
    v_scheme_ver INTEGER := 1;
    v_student RECORD;
    v_subjects JSONB;
    v_tot_obt NUMERIC;
    v_tot_max NUMERIC;
    v_tot_grace NUMERIC;
    v_pct NUMERIC;
    v_grade_obj JSONB;
    v_res_status TEXT;
    v_res_id UUID;
    v_existing public.ra_student_results%ROWTYPE;
    v_ver_no INTEGER;
    v_processed INTEGER := 0;
    v_calc_snapshot JSONB;
    v_date_from DATE := NULLIF(BTRIM(COALESCE(p_result_config ->> 'date_from', '')), '')::DATE;
    v_date_to DATE := NULLIF(BTRIM(COALESCE(p_result_config ->> 'date_to', '')), '')::DATE;
BEGIN
    SELECT general_settings INTO v_settings FROM public.ra_module_settings WHERE school_id = p_school_id LIMIT 1;
    v_min_pass := COALESCE((v_settings ->> 'min_pass_percentage')::NUMERIC, 40.0);

    SELECT id, COALESCE(version, 1) INTO v_scheme_id, v_scheme_ver
    FROM public.exam_grading_schemes
    WHERE school_id = p_school_id AND is_default = TRUE
    ORDER BY created_at DESC LIMIT 1;

    v_calc_snapshot := COALESCE(v_settings, '{}'::jsonb) || COALESCE(p_result_config, '{}'::jsonb) || jsonb_build_object(
        'weightage_applied', TRUE,
        'term_scope', v_term_key,
        'included_assessment_ids', COALESCE(to_jsonb(p_included_assessment_ids), 'null'::jsonb)
    );

    FOR v_student IN
        SELECT DISTINCT student_id, class_name, section_name
        FROM (
            SELECT p.id AS student_id,
                   COALESCE(ac.name, p.class, 'Class 10') AS class_name,
                   COALESCE(sec.name, 'A') AS section_name
            FROM public.profiles p
            JOIN public.ra_student_marks sm ON sm.student_id = p.id
            JOIN public.ra_assessments a ON a.id = sm.assessment_id
            LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
            LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
            LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
            WHERE p.school_id = p_school_id
              AND a.school_id = p_school_id AND a.is_archived = FALSE
              AND COALESCE(a.counts_toward_result, TRUE) = TRUE
              AND a.academic_year = v_fy
              AND (p_included_assessment_ids IS NULL OR a.id = ANY(p_included_assessment_ids))
              AND (v_date_from IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) >= v_date_from)
              AND (v_date_to IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) <= v_date_to)
              AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(a.class_name) = LOWER(p_class_name))
              AND (p_section_name IS NULL OR BTRIM(p_section_name) IN ('', 'All', 'ALL')
                   OR a.section_name IN ('All', p_section_name) OR LOWER(a.section_name) = LOWER(p_section_name))

            UNION

            SELECT r.student_id, r.class_name, r.section_name
            FROM public.ra_student_results r
            WHERE r.school_id = p_school_id
              AND r.academic_year = v_fy
              AND r.term_code = v_term_key
              AND r.assessment_type_code = 'ALL'
              AND (p_class_name IS NULL OR BTRIM(p_class_name) IN ('', 'All Classes', 'ALL') OR LOWER(r.class_name) = LOWER(p_class_name))
              AND (p_section_name IS NULL OR BTRIM(p_section_name) IN ('', 'All', 'ALL')
                   OR LOWER(r.section_name) = LOWER(p_section_name) OR LOWER(r.section_name) LIKE '%' || LOWER(p_section_name))
        ) target_students
    LOOP
        SELECT * INTO v_existing
        FROM public.ra_student_results
        WHERE school_id = p_school_id AND student_id = v_student.student_id
          AND academic_year = v_fy AND term_code = v_term_key
          AND assessment_type_code = 'ALL';

        IF v_existing.id IS NOT NULL AND v_existing.is_published = TRUE AND NOT p_create_revision THEN
            CONTINUE;
        END IF;

        -- Compute raw_obt (WITHOUT grace), grace_sum (cumulative grace), and effective_obt (LEAST(max, obt+grace)) cleanly!
        WITH raw_type_agg AS (
            SELECT
                BTRIM(a.subject_name) AS sub_name,
                a.assessment_type_code AS type_code,
                SUM(COALESCE(sm.obtained_marks, 0)) FILTER (WHERE COALESCE(sm.attendance_status, 'PRESENT') = 'PRESENT') AS raw_obt_no_grace,
                SUM(COALESCE(sm.grace_marks, 0)) FILTER (WHERE COALESCE(sm.attendance_status, 'PRESENT') = 'PRESENT') AS grace_sum,
                SUM(LEAST(a.max_marks, COALESCE(sm.obtained_marks, 0) + COALESCE(sm.grace_marks, 0))) FILTER (WHERE COALESCE(sm.attendance_status, 'PRESENT') = 'PRESENT') AS eff_obt,
                SUM(a.max_marks) FILTER (WHERE COALESCE(sm.attendance_status, 'PRESENT') <> 'EXEMPTED') AS raw_max,
                AVG(a.weightage_pct) AS avg_ass_wt,
                tc.default_weightage AS tc_default_wt,
                tc.include_in_final AS tc_include_final
            FROM public.ra_assessments a
            JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = v_student.student_id
            LEFT JOIN public.ra_assessment_type_configs tc ON tc.school_id = a.school_id AND tc.type_code = a.assessment_type_code
            WHERE a.school_id = p_school_id AND a.is_archived = FALSE
              AND COALESCE(a.counts_toward_result, TRUE) = TRUE
              AND a.academic_year = v_fy
              AND (p_included_assessment_ids IS NULL OR a.id = ANY(p_included_assessment_ids))
              AND (v_date_from IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) >= v_date_from)
              AND (v_date_to IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) <= v_date_to)
            GROUP BY BTRIM(a.subject_name), a.assessment_type_code, tc.default_weightage, tc.include_in_final
        ),
        resolved_type_agg AS (
            SELECT
                rta.sub_name,
                rta.type_code,
                rta.raw_obt_no_grace,
                rta.grace_sum,
                rta.eff_obt,
                rta.raw_max,
                COALESCE(wr.weightage_pct, rta.tc_default_wt, rta.avg_ass_wt, 10.0) AS wt_pct,
                COALESCE(wr.is_included, rta.tc_include_final, TRUE) AS type_included
            FROM raw_type_agg rta
            LEFT JOIN LATERAL (
                SELECT w.weightage_pct, w.is_included
                FROM public.ra_weightage_rules w
                WHERE w.school_id = p_school_id
                  AND w.assessment_type_code = rta.type_code
                  AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
                  AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_student.class_name))
                  AND (w.section_name IS NULL OR UPPER(w.section_name) IN ('ALL', 'ALL SECTIONS', '')
                       OR LOWER(w.section_name) = LOWER(v_student.section_name)
                       OR LOWER(v_student.section_name) LIKE '%' || LOWER(w.section_name))
                  AND (w.subject_name IS NULL OR UPPER(w.subject_name) IN ('ALL', 'ALL SUBJECTS') OR LOWER(w.subject_name) = LOWER(rta.sub_name))
                ORDER BY
                    CASE WHEN LOWER(COALESCE(w.subject_name, '')) = LOWER(rta.sub_name) THEN 0 ELSE 1 END,
                    CASE WHEN LOWER(COALESCE(w.section_name, '')) NOT IN ('all', 'all sections', '') THEN 0 ELSE 1 END,
                    CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_student.class_name) THEN 0 ELSE 1 END,
                    w.sort_order ASC NULLS LAST
                LIMIT 1
            ) wr ON TRUE
        ),
        filtered_type_agg AS (
            SELECT *,
                   CASE WHEN COALESCE(raw_max, 0) > 0 THEN (COALESCE(eff_obt, 0) / raw_max) * 100.0 ELSE 0 END AS eff_pct
            FROM resolved_type_agg
            WHERE COALESCE(type_included, TRUE) = TRUE
              AND COALESCE(wt_pct, 0) > 0
              AND COALESCE(raw_max, 0) > 0
        ),
        subj_agg AS (
            SELECT
                sub_name,
                ROUND(SUM(COALESCE(raw_obt_no_grace, 0)), 2) AS raw_obt,
                ROUND(SUM(COALESCE(grace_sum, 0)), 2) AS sub_grace,
                ROUND(SUM(COALESCE(eff_obt, 0)), 2) AS eff_obt,
                ROUND(SUM(COALESCE(raw_max, 0)), 2) AS raw_max,
                ROUND(SUM(eff_pct * wt_pct) / SUM(wt_pct), 2) AS weighted_pct,
                ROUND(SUM(wt_pct), 2) AS total_weightage_used
            FROM filtered_type_agg
            GROUP BY sub_name
        )
        SELECT
            COALESCE(jsonb_agg(jsonb_build_object(
                'subject_name', sub_name,
                'obtained_marks', weighted_pct,
                'max_marks', 100.0,
                'raw_obtained_marks', raw_obt,
                'grace_marks', sub_grace,
                'effective_obtained_marks', eff_obt,
                'raw_max_marks', raw_max,
                'weightage_used', total_weightage_used,
                'percentage', weighted_pct,
                'grade', (public.fn_ra_resolve_grade(p_school_id, weighted_pct, v_scheme_id) ->> 'grade'),
                'grade_point', COALESCE((public.fn_ra_resolve_grade(p_school_id, weighted_pct, v_scheme_id) ->> 'grade_point')::NUMERIC, 0),
                'is_pass', weighted_pct >= v_min_pass
            ) ORDER BY sub_name), '[]'::jsonb),
            COALESCE(ROUND(SUM(weighted_pct), 2), 0),
            COALESCE(COUNT(*) * 100.0, 0),
            COALESCE(ROUND(SUM(sub_grace), 2), 0)
        INTO v_subjects, v_tot_obt, v_tot_max, v_tot_grace
        FROM subj_agg;

        IF v_tot_max <= 0 THEN
            IF v_existing.id IS NOT NULL THEN
                v_ver_no := v_existing.current_version_no + CASE WHEN p_create_revision OR v_existing.is_published THEN 1 ELSE 0 END;
                UPDATE public.ra_student_results
                SET total_max_marks = 0,
                    total_obtained_marks = 0,
                    percentage = 0,
                    grade = '-',
                    grade_point = 0,
                    cgpa = 0,
                    result_status = 'WITHHELD',
                    promotion_status = 'PENDING_EVALUATION',
                    subject_breakdown = '[]'::jsonb,
                    calculation_config_snapshot = v_calc_snapshot || jsonb_build_object('total_grace_marks', 0),
                    current_version_no = v_ver_no,
                    approval_status = CASE WHEN v_existing.is_published THEN 'REVISED' ELSE approval_status END,
                    updated_by = p_actor_id,
                    updated_at = NOW()
                WHERE id = v_existing.id;
                v_processed := v_processed + 1;
            END IF;
            CONTINUE;
        END IF;

        v_pct := ROUND((v_tot_obt / v_tot_max) * 100.0, 2);
        v_grade_obj := public.fn_ra_resolve_grade(p_school_id, v_pct, v_scheme_id);
        v_res_status := CASE
            WHEN v_pct >= 75 THEN 'DISTINCTION'
            WHEN v_pct >= v_min_pass THEN 'PASS'
            ELSE 'FAIL'
        END;

        IF v_existing.id IS NULL THEN
            v_ver_no := 1;
            INSERT INTO public.ra_student_results (
                school_id, student_id, academic_year, term_code, assessment_type_code,
                class_name, section_name, total_max_marks, total_obtained_marks, percentage,
                grade, grade_point, cgpa, result_status, promotion_status,
                subject_breakdown, calculation_config_snapshot, grading_scheme_id, grading_scheme_version,
                approval_status, current_version_no, created_by, updated_by
            ) VALUES (
                p_school_id, v_student.student_id, v_fy, v_term_key, 'ALL',
                v_student.class_name, v_student.section_name, v_tot_max, v_tot_obt, v_pct,
                v_grade_obj ->> 'grade', (v_grade_obj ->> 'grade_point')::NUMERIC, (v_grade_obj ->> 'grade_point')::NUMERIC,
                v_res_status,
                CASE WHEN v_res_status = 'FAIL' THEN 'REMEDIAL_REQUIRED' ELSE 'PROMOTED / ELIGIBLE' END,
                v_subjects, v_calc_snapshot || jsonb_build_object('total_grace_marks', v_tot_grace), v_scheme_id, v_scheme_ver,
                'DRAFT', 1, p_actor_id, p_actor_id
            ) RETURNING id INTO v_res_id;
        ELSE
            v_ver_no := v_existing.current_version_no + CASE WHEN p_create_revision OR v_existing.is_published THEN 1 ELSE 0 END;
            UPDATE public.ra_student_results
            SET class_name = v_student.class_name,
                section_name = v_student.section_name,
                total_max_marks = v_tot_max,
                total_obtained_marks = v_tot_obt,
                percentage = v_pct,
                grade = v_grade_obj ->> 'grade',
                grade_point = (v_grade_obj ->> 'grade_point')::NUMERIC,
                cgpa = (v_grade_obj ->> 'grade_point')::NUMERIC,
                result_status = v_res_status,
                promotion_status = CASE WHEN v_res_status = 'FAIL' THEN 'REMEDIAL_REQUIRED' ELSE 'PROMOTED / ELIGIBLE' END,
                subject_breakdown = v_subjects,
                calculation_config_snapshot = v_calc_snapshot || jsonb_build_object('total_grace_marks', v_tot_grace),
                current_version_no = v_ver_no,
                approval_status = CASE WHEN v_existing.is_published THEN 'REVISED' ELSE approval_status END,
                updated_by = p_actor_id,
                updated_at = NOW()
            WHERE id = v_existing.id
            RETURNING id INTO v_res_id;
        END IF;

        INSERT INTO public.ra_student_result_versions (
            result_id, school_id, student_id, version_no,
            total_max_marks, total_obtained_marks, percentage, grade, grade_point,
            result_status, subject_breakdown, calculation_config_snapshot,
            revision_reason, created_by
        ) VALUES (
            v_res_id, p_school_id, v_student.student_id, v_ver_no,
            v_tot_max, v_tot_obt, v_pct, v_grade_obj ->> 'grade', (v_grade_obj ->> 'grade_point')::NUMERIC,
            v_res_status, v_subjects, v_calc_snapshot || jsonb_build_object('total_grace_marks', v_tot_grace),
            p_revision_reason, p_actor_id
        ) ON CONFLICT (result_id, version_no) DO UPDATE
        SET total_max_marks = EXCLUDED.total_max_marks,
            total_obtained_marks = EXCLUDED.total_obtained_marks,
            percentage = EXCLUDED.percentage,
            grade = EXCLUDED.grade,
            subject_breakdown = EXCLUDED.subject_breakdown,
            calculation_config_snapshot = EXCLUDED.calculation_config_snapshot,
            revision_reason = EXCLUDED.revision_reason;

        v_processed := v_processed + 1;
    END LOOP;

    WITH ranked AS (
        SELECT id,
               DENSE_RANK() OVER (PARTITION BY class_name ORDER BY percentage DESC) AS cr,
               DENSE_RANK() OVER (PARTITION BY class_name, section_name ORDER BY percentage DESC) AS sr
        FROM public.ra_student_results
        WHERE school_id = p_school_id AND academic_year = v_fy
          AND term_code = v_term_key
          AND assessment_type_code = 'ALL'
          AND total_max_marks > 0
    )
    UPDATE public.ra_student_results r
    SET class_rank = rk.cr, section_rank = rk.sr
    FROM ranked rk WHERE rk.id = r.id;

    RETURN jsonb_build_object('recalculated_students', v_processed, 'academic_year', v_fy, 'term_code', v_term_key);
END;
$$;

-- 8. Sync Revaluation approval back into ra_student_marks AND recalculate student results cleanly so ALL tabs agree 100%!
CREATE OR REPLACE FUNCTION public.fn_ra_review_revaluation(
    p_school_id uuid,
    p_request_id uuid,
    p_payload jsonb,
    p_actor_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_req public.ra_revaluation_requests%ROWTYPE;
    v_action TEXT := upper(COALESCE(NULLIF(p_payload ->> 'action',''), 'REVIEW'));
    v_rev_marks NUMERIC := NULLIF(btrim(COALESCE(p_payload ->> 'revised_marks','')), '')::NUMERIC;
    v_remarks TEXT := COALESCE(p_payload ->> 'reviewer_remarks','');
    v_reviewer_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'assigned_reviewer_id','')), '')::UUID;
    v_reviewer_name TEXT;
    v_actor_name TEXT := 'Reviewer';
    v_res public.ra_student_results%ROWTYPE;
    v_mark_row RECORD;
    v_delta NUMERIC := 0;
    v_new_obt_cell NUMERIC := 0;
    v_new_final_cell NUMERIC := 0;
    v_new_pct_cell NUMERIC := 0;
    v_grade_obj JSONB;
    v_new_sub JSONB;
    v_new_obt NUMERIC := 0;
    v_new_max NUMERIC := 0;
    v_new_pct NUMERIC := 0;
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

        -- Also synchronize primary ra_student_marks entry for this subject so Evaluation, Gradebook, Matrix & Results stay 100% consistent
        IF v_req.revised_marks IS NOT NULL THEN
            SELECT sm.id, sm.assessment_id, sm.obtained_marks, COALESCE(sm.grace_marks, 0) AS grace_marks, sm.final_marks, a.max_marks, a.academic_year
            INTO v_mark_row
            FROM public.ra_student_marks sm
            JOIN public.ra_assessments a ON a.id = sm.assessment_id
            WHERE sm.school_id = p_school_id
              AND sm.student_id = v_req.student_id
              AND LOWER(BTRIM(a.subject_name)) = LOWER(BTRIM(v_req.subject_name))
              AND COALESCE(a.is_archived, FALSE) = FALSE
              AND COALESCE(a.counts_toward_result, TRUE) = TRUE
              AND (v_req.academic_year IS NULL OR a.academic_year = public.fn_ra_normalize_fy(v_req.academic_year))
            ORDER BY COALESCE(a.weightage_pct, 0) DESC, sm.updated_at DESC
            LIMIT 1;

            IF v_mark_row.id IS NOT NULL AND v_req.max_marks > 0 THEN
                v_delta := ((v_req.revised_marks - COALESCE(v_req.original_marks, v_req.revised_marks)) / GREATEST(1.0, v_req.max_marks)) * v_mark_row.max_marks;
                v_new_obt_cell := GREATEST(0, LEAST(v_mark_row.max_marks, ROUND(COALESCE(v_mark_row.obtained_marks, 0) + v_delta, 2)));
                v_new_final_cell := LEAST(v_mark_row.max_marks, v_new_obt_cell + v_mark_row.grace_marks);
                v_new_pct_cell := ROUND((v_new_final_cell / GREATEST(1.0, v_mark_row.max_marks)) * 100.0, 2);
                v_grade_obj := public.fn_ra_resolve_grade(p_school_id, v_new_pct_cell, NULL);

                IF v_delta <> 0 THEN
                    UPDATE public.ra_student_marks
                    SET obtained_marks = v_new_obt_cell,
                        final_marks = v_new_final_cell,
                        percentage = v_new_pct_cell,
                        grade = v_grade_obj ->> 'grade',
                        grade_point = COALESCE((v_grade_obj ->> 'grade_point')::NUMERIC, 0),
                        evaluation_status = 'MODERATION_CONFIRMED',
                        updated_by = p_actor_id,
                        updated_at = NOW()
                    WHERE id = v_mark_row.id;

                    INSERT INTO public.ra_mark_change_history (
                        school_id, mark_id, assessment_id, student_id,
                        old_obtained_marks, new_obtained_marks, old_grace_marks, new_grace_marks,
                        old_status, new_status, change_source, reason, changed_by, changed_by_name
                    ) VALUES (
                        p_school_id, v_mark_row.id, v_mark_row.assessment_id, v_req.student_id,
                        v_mark_row.obtained_marks, v_new_obt_cell, v_mark_row.grace_marks, v_mark_row.grace_marks,
                        'MODERATION_CONFIRMED', 'MODERATION_CONFIRMED', 'REVALUATION',
                        format('Approved revaluation %s (%s -> %s)', v_req.request_no, v_req.original_marks, v_req.revised_marks),
                        p_actor_id, v_actor_name
                    );
                END IF;
            END IF;
        END IF;

        IF v_req.result_id IS NOT NULL AND v_req.revised_marks IS NOT NULL THEN
            SELECT * INTO v_res FROM public.ra_student_results WHERE id = v_req.result_id;
            IF v_res.id IS NOT NULL THEN
                SELECT COALESCE(jsonb_agg(
                    CASE WHEN lower(elem ->> 'subject_name') = lower(v_req.subject_name)
                    THEN elem || jsonb_build_object(
                        'obtained_marks', v_req.revised_marks,
                        'percentage', ROUND((v_req.revised_marks / GREATEST(1,(elem ->> 'max_marks')::NUMERIC)) * 100.0, 2)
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
                    result_status = CASE WHEN v_new_pct >= 75 THEN 'DISTINCTION' WHEN v_new_pct >= 40 THEN 'PASS' ELSE 'FAIL' END,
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

-- 9. Upgrade fn_ra_get_result_detail: separate raw_obtained vs cumulative grace_marks,
-- compute subject class avg/highest benchmarks, student attendance summary, and resolved active_template
CREATE OR REPLACE FUNCTION public.fn_ra_get_result_detail(p_school_id uuid, p_result_id uuid)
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
BEGIN
    SELECT r.*, p.full_name AS student_name, p.admission_number, p.email, p.roll_number,
           p.father_name, p.mother_name, p.date_of_birth, COALESCE(p.avatar_url, '') AS avatar_url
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
    INTO v_min_pass
    FROM public.ra_module_settings WHERE school_id = p_school_id LIMIT 1;

    IF v_res.calculation_config_snapshot ? 'included_assessment_ids'
       AND jsonb_typeof(v_res.calculation_config_snapshot -> 'included_assessment_ids') = 'array' THEN
        SELECT ARRAY(
            SELECT (elem #>> '{}')::UUID
            FROM jsonb_array_elements(v_res.calculation_config_snapshot -> 'included_assessment_ids') elem
        ) INTO v_included_ids;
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

    SELECT sca.class_id, sca.section_id
    INTO v_class_id, v_section_id
    FROM public.student_class_assignments sca
    WHERE sca.student_id = v_res.student_id AND sca.school_id = p_school_id
      AND COALESCE(sca.status, 'ACTIVE') = 'ACTIVE'
    ORDER BY sca.assigned_at DESC NULLS LAST
    LIMIT 1;

    IF v_class_id IS NULL THEN
        SELECT id INTO v_class_id FROM public.academic_classes
        WHERE school_id = p_school_id AND LOWER(name) = LOWER(v_res.class_name) AND deleted_at IS NULL LIMIT 1;
    END IF;
    IF v_section_id IS NULL THEN
        SELECT id INTO v_section_id FROM public.academic_sections
        WHERE school_id = p_school_id AND (v_class_id IS NULL OR class_id = v_class_id)
          AND (LOWER(name) = LOWER(v_res.section_name) OR LOWER(v_res.section_name) LIKE '%' || LOWER(name))
          AND deleted_at IS NULL
        LIMIT 1;
    END IF;

    SELECT jsonb_build_object(
        'id', id, 'name', name,
        'address', COALESCE(address, ''),
        'phone', COALESCE(phone, ''),
        'board', COALESCE(board, 'CBSE'),
        'logo_url', COALESCE(logo_url, '')
    ) INTO v_school FROM public.schools WHERE id = p_school_id;

    -- Resolve active report template (pinned in snapshot OR school default active OR first active)
    IF v_tpl_id IS NOT NULL THEN
        SELECT row_to_json(t)::jsonb INTO v_template
        FROM public.ra_report_templates t WHERE t.id = v_tpl_id AND t.school_id = p_school_id LIMIT 1;
    END IF;
    IF v_template IS NULL THEN
        SELECT row_to_json(t)::jsonb INTO v_template
        FROM public.ra_report_templates t
        WHERE t.school_id = p_school_id AND t.status = 'Active'
        ORDER BY t.is_default DESC, t.updated_at DESC
        LIMIT 1;
    END IF;

    -- Resolve real student attendance count from attendance_daily_records / attendance
    SELECT COUNT(*), COUNT(*) FILTER (WHERE UPPER(status) IN ('PRESENT', 'LATE', 'HALF_DAY', 'EXCUSED'))
    INTO v_att_total, v_att_present
    FROM public.attendance_daily_records
    WHERE school_id = p_school_id AND student_id = v_res.student_id;

    IF v_att_total = 0 THEN
        SELECT COUNT(*), COUNT(*) FILTER (WHERE UPPER(status) IN ('PRESENT', 'LATE', 'HALF_DAY', 'EXCUSED'))
        INTO v_att_total, v_att_present
        FROM public.attendance
        WHERE school_id = p_school_id AND student_id = v_res.student_id;
    END IF;

    v_attendance := jsonb_build_object(
        'present_days', v_att_present,
        'total_days', v_att_total,
        'percentage', CASE WHEN v_att_total > 0 THEN ROUND((v_att_present::NUMERIC / v_att_total) * 100.0, 1) ELSE v_res.attendance_pct END
    );

    SELECT COALESCE(jsonb_agg(row_to_json(v)::jsonb ORDER BY v.version_no DESC), '[]'::jsonb)
    INTO v_versions
    FROM public.ra_student_result_versions v WHERE v.result_id = v_res.id;

    SELECT COALESCE(jsonb_agg(row_to_json(rv)::jsonb ORDER BY rv.submitted_at DESC), '[]'::jsonb)
    INTO v_revals
    FROM public.ra_revaluation_requests rv WHERE rv.student_id = v_res.student_id AND rv.school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(row_to_json(ra)::jsonb ORDER BY ra.created_at DESC), '[]'::jsonb)
    INTO v_remedial
    FROM public.ra_remedial_assignments ra WHERE ra.student_id = v_res.student_id AND ra.school_id = p_school_id;

    WITH assigned_subs AS (
        SELECT DISTINCT ON (LOWER(BTRIM(s.name)))
               s.id AS subject_id,
               BTRIM(s.name) AS subject_name,
               COALESCE(s.code, '') AS subject_code,
               COALESCE(s.periods_per_week, 4) AS credits,
               TRUE AS is_assigned
        FROM public.class_subject_assignments csa
        JOIN public.academic_subjects s ON s.id = csa.subject_id AND s.deleted_at IS NULL
        WHERE csa.school_id = p_school_id
          AND v_class_id IS NOT NULL
          AND csa.class_id = v_class_id
          AND (csa.section_id IS NULL OR v_section_id IS NULL OR csa.section_id = v_section_id)
          AND UPPER(COALESCE(csa.status, 'ACTIVE')) = 'ACTIVE'
          AND UPPER(COALESCE(s.status, 'ACTIVE')) = 'ACTIVE'
          AND (csa.academic_year IS NULL OR public.fn_ra_normalize_fy(csa.academic_year) = v_fy)
        ORDER BY LOWER(BTRIM(s.name))
    ),
    evaluated_marks AS (
        SELECT
            a.id AS assessment_id,
            BTRIM(a.subject_name) AS subject_name,
            a.assessment_type_code AS type_code,
            COALESCE(sm.obtained_marks, 0) AS obtained_marks,
            COALESCE(sm.grace_marks, 0) AS grace_marks,
            LEAST(a.max_marks, COALESCE(sm.obtained_marks, 0) + COALESCE(sm.grace_marks, 0)) AS final_marks,
            a.max_marks,
            COALESCE(sm.attendance_status, 'PRESENT') AS attendance_status
        FROM public.ra_assessments a
        JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = v_res.student_id
        WHERE a.school_id = p_school_id
          AND a.is_archived = FALSE
          AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND a.academic_year = v_fy
          AND (v_included_ids IS NULL OR a.id = ANY(v_included_ids))
          AND (v_date_from IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) >= v_date_from)
          AND (v_date_to IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) <= v_date_to)
    ),
    class_benchmarks AS (
        SELECT
            LOWER(BTRIM(a.subject_name)) AS sub_key,
            ROUND(AVG(sm.percentage), 1) AS class_avg_pct,
            ROUND(MAX(sm.percentage), 1) AS class_highest_pct
        FROM public.ra_assessments a
        JOIN public.ra_student_marks sm ON sm.assessment_id = a.id
        WHERE a.school_id = p_school_id
          AND a.is_archived = FALSE
          AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND a.academic_year = v_fy
          AND LOWER(a.class_name) = LOWER(v_res.class_name)
          AND COALESCE(sm.attendance_status, 'PRESENT') = 'PRESENT'
          AND sm.percentage IS NOT NULL
        GROUP BY LOWER(BTRIM(a.subject_name))
    ),
    all_subs AS (
        SELECT DISTINCT ON (LOWER(subject_name))
               subject_id, subject_name, subject_code, credits, is_assigned
        FROM (
            SELECT subject_id, subject_name, subject_code, credits, is_assigned, 0 AS prio FROM assigned_subs
            UNION ALL
            SELECT NULL::UUID AS subject_id, subject_name, '' AS subject_code, 4 AS credits, FALSE AS is_assigned, 1 AS prio FROM evaluated_marks
        ) u
        WHERE BTRIM(COALESCE(subject_name, '')) <> ''
        ORDER BY LOWER(subject_name), prio ASC
    ),
    col_types AS (
        SELECT tc.type_code, tc.label, tc.weightage_pct, tc.sort_order
        FROM (
            SELECT DISTINCT ON (t.type_code)
                   t.type_code,
                   t.type_name AS label,
                   COALESCE(wr.weightage_pct, t.default_weightage, 0) AS weightage_pct,
                   COALESCE(wr.is_included, t.include_in_final, TRUE) AS type_included,
                   COALESCE(t.sort_order, 99) AS sort_order
            FROM public.ra_assessment_type_configs t
            LEFT JOIN LATERAL (
                SELECT w.weightage_pct, w.is_included
                FROM public.ra_weightage_rules w
                WHERE w.school_id = p_school_id AND w.assessment_type_code = t.type_code
                  AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
                  AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_res.class_name))
                  AND (w.section_name IS NULL OR UPPER(w.section_name) IN ('ALL', 'ALL SECTIONS', '')
                       OR LOWER(w.section_name) = LOWER(v_res.section_name)
                       OR LOWER(v_res.section_name) LIKE '%' || LOWER(w.section_name))
                  AND UPPER(COALESCE(w.subject_name, 'All Subjects')) IN ('ALL', 'ALL SUBJECTS')
                ORDER BY
                    CASE WHEN LOWER(COALESCE(w.section_name, '')) NOT IN ('all', 'all sections', '') THEN 0 ELSE 1 END,
                    CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_res.class_name) THEN 0 ELSE 1 END,
                    w.sort_order ASC NULLS LAST
                LIMIT 1
            ) wr ON TRUE
            WHERE t.school_id = p_school_id
              AND (UPPER(t.status) = 'ACTIVE' OR EXISTS (SELECT 1 FROM evaluated_marks em WHERE em.type_code = t.type_code))
        ) tc
        WHERE tc.weightage_pct > 0 AND tc.type_included = TRUE
    ),
    cell_agg AS (
        SELECT
            BTRIM(em.subject_name) AS sub_name,
            LOWER(em.subject_name) AS sub_key,
            em.type_code,
            ROUND(SUM(em.obtained_marks) FILTER (WHERE em.attendance_status = 'PRESENT'), 2) AS raw_obt_no_grace,
            ROUND(SUM(em.grace_marks) FILTER (WHERE em.attendance_status = 'PRESENT'), 2) AS grace_sum,
            ROUND(SUM(em.final_marks) FILTER (WHERE em.attendance_status = 'PRESENT'), 2) AS eff_obt,
            ROUND(SUM(em.max_marks) FILTER (WHERE em.attendance_status <> 'EXEMPTED'), 2) AS raw_max,
            COUNT(*) AS cnt,
            BOOL_OR(em.attendance_status = 'ABSENT') AS any_absent
        FROM evaluated_marks em
        GROUP BY BTRIM(em.subject_name), LOWER(em.subject_name), em.type_code
    ),
    cell_weighted AS (
        SELECT
            c.sub_key,
            c.type_code,
            COALESCE(c.raw_obt_no_grace, 0) AS raw_obt_no_grace,
            COALESCE(c.grace_sum, 0) AS grace_sum,
            COALESCE(c.eff_obt, 0) AS eff_obt,
            COALESCE(c.raw_max, 0) AS raw_max,
            c.cnt,
            c.any_absent,
            COALESCE(sub_wr.weightage_pct, ct.weightage_pct, 0) AS wt_pct,
            COALESCE(sub_wr.is_included, TRUE) AS cell_included,
            CASE WHEN COALESCE(c.raw_max, 0) > 0 THEN ROUND((COALESCE(c.raw_obt_no_grace, 0) / c.raw_max) * 100.0, 2) ELSE 0 END AS raw_pct,
            CASE WHEN COALESCE(c.raw_max, 0) > 0 THEN ROUND((COALESCE(c.eff_obt, 0) / c.raw_max) * 100.0, 2) ELSE 0 END AS eff_pct,
            CASE WHEN COALESCE(c.raw_max, 0) > 0 AND COALESCE(sub_wr.weightage_pct, ct.weightage_pct, 0) > 0
                 THEN ROUND(((COALESCE(c.eff_obt, 0) / c.raw_max) * COALESCE(sub_wr.weightage_pct, ct.weightage_pct, 0)), 2)
                 ELSE 0 END AS weighted_marks
        FROM cell_agg c
        JOIN col_types ct ON ct.type_code = c.type_code
        LEFT JOIN LATERAL (
            SELECT w.weightage_pct, w.is_included
            FROM public.ra_weightage_rules w
            WHERE w.school_id = p_school_id AND w.assessment_type_code = c.type_code
              AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
              AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_res.class_name))
              AND (w.section_name IS NULL OR UPPER(w.section_name) IN ('ALL', 'ALL SECTIONS', '')
                   OR LOWER(w.section_name) = LOWER(v_res.section_name)
                   OR LOWER(v_res.section_name) LIKE '%' || LOWER(w.section_name))
              AND (w.subject_name IS NULL OR UPPER(w.subject_name) IN ('ALL', 'ALL SUBJECTS') OR LOWER(w.subject_name) = c.sub_key)
            ORDER BY
                CASE WHEN LOWER(COALESCE(w.subject_name, '')) = c.sub_key THEN 0 ELSE 1 END,
                CASE WHEN LOWER(COALESCE(w.section_name, '')) NOT IN ('all', 'all sections', '') THEN 0 ELSE 1 END,
                CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_res.class_name) THEN 0 ELSE 1 END,
                w.sort_order ASC NULLS LAST
            LIMIT 1
        ) sub_wr ON TRUE
    ),
    row_totals AS (
        SELECT
            s.subject_id,
            s.subject_name,
            s.subject_code,
            s.credits,
            s.is_assigned,
            COALESCE((
                SELECT jsonb_object_agg(
                    cw.type_code,
                    jsonb_build_object(
                        'raw_obtained', cw.raw_obt_no_grace,
                        'grace_marks', cw.grace_sum,
                        'effective_obtained', cw.eff_obt,
                        'raw_max', cw.raw_max,
                        'raw_percentage', cw.raw_pct,
                        'percentage', cw.eff_pct,
                        'weightage_pct', cw.wt_pct,
                        'weighted_score', cw.weighted_marks,
                        'assessments_count', cw.cnt,
                        'any_absent', cw.any_absent
                    )
                )
                FROM cell_weighted cw
                WHERE cw.sub_key = LOWER(s.subject_name)
                  AND cw.wt_pct > 0 AND cw.cell_included = TRUE
            ), '{}'::jsonb) AS cells,
            COALESCE((SELECT SUM(cw.raw_obt_no_grace) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 0) AS total_raw_obt,
            COALESCE((SELECT ROUND(SUM(cw.grace_sum), 2) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 0) AS total_grace,
            COALESCE((SELECT SUM(cw.raw_max) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 0) AS total_raw_max,
            (
                SELECT CASE
                    WHEN SUM(cw.wt_pct) FILTER (WHERE cw.raw_max > 0 AND cw.wt_pct > 0 AND cw.cell_included = TRUE) > 0 THEN
                        ROUND(
                            SUM(cw.eff_pct * cw.wt_pct) FILTER (WHERE cw.raw_max > 0 AND cw.wt_pct > 0 AND cw.cell_included = TRUE)
                            / SUM(cw.wt_pct) FILTER (WHERE cw.raw_max > 0 AND cw.wt_pct > 0 AND cw.cell_included = TRUE),
                            2
                        )
                    ELSE NULL
                END
                FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name)
            ) AS final_pct,
            cb.class_avg_pct,
            cb.class_highest_pct
        FROM all_subs s
        LEFT JOIN class_benchmarks cb ON cb.sub_key = LOWER(s.subject_name)
    )
    SELECT
        (SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'type_code', ct.type_code,
            'label', ct.label,
            'weightage_pct', ct.weightage_pct
        ) ORDER BY ct.sort_order, ct.label), '[]'::jsonb) FROM col_types ct),
        (SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'subject_id', rt.subject_id,
            'subject_name', rt.subject_name,
            'subject_code', rt.subject_code,
            'credits', rt.credits,
            'is_assigned', rt.is_assigned,
            'cells', rt.cells,
            'raw_obtained', rt.total_raw_obt,
            'grace_marks', rt.total_grace,
            'raw_max', rt.total_raw_max,
            'percentage', rt.final_pct,
            'class_avg_pct', rt.class_avg_pct,
            'class_highest_pct', rt.class_highest_pct,
            'grade', CASE WHEN rt.final_pct IS NULL THEN '-'
                          ELSE (public.fn_ra_resolve_grade(p_school_id, rt.final_pct, v_scheme_id) ->> 'grade') END,
            'grade_point', CASE WHEN rt.final_pct IS NULL THEN 0
                                ELSE COALESCE((public.fn_ra_resolve_grade(p_school_id, rt.final_pct, v_scheme_id) ->> 'grade_point')::NUMERIC, 0) END,
            'is_pass', CASE WHEN rt.final_pct IS NULL THEN NULL ELSE rt.final_pct >= v_min_pass END,
            'status', CASE WHEN rt.final_pct IS NULL THEN 'PENDING'
                           WHEN rt.final_pct >= 75 THEN 'DISTINCTION'
                           WHEN rt.final_pct >= v_min_pass THEN 'PASS'
                           ELSE 'FAIL' END
        ) ORDER BY rt.subject_name), '[]'::jsonb) FROM row_totals rt),
        COALESCE((SELECT ROUND(SUM(rt.total_grace), 2) FROM row_totals rt), 0),
        COALESCE((SELECT BOOL_OR(rt.total_grace > 0) FROM row_totals rt), FALSE)
    INTO v_columns, v_rows, v_total_grace, v_has_grace;

    RETURN jsonb_build_object(
        'result', row_to_json(v_res)::jsonb,
        'school', COALESCE(v_school, '{}'::jsonb),
        'active_template', COALESCE(v_template, '{}'::jsonb),
        'attendance', v_attendance,
        'marksheet_matrix', jsonb_build_object(
            'academic_year', v_fy,
            'class_name', v_res.class_name,
            'section_name', v_res.section_name,
            'has_grace', v_has_grace,
            'total_grace_marks', v_total_grace,
            'result_title', NULLIF(v_res.calculation_config_snapshot ->> 'result_title', ''),
            'date_from', NULLIF(v_res.calculation_config_snapshot ->> 'date_from', ''),
            'date_to', NULLIF(v_res.calculation_config_snapshot ->> 'date_to', ''),
            'columns', v_columns,
            'rows', v_rows
        ),
        'versions', v_versions,
        'revaluations', v_revals,
        'remedial_history', v_remedial
    );
END;
$$;

-- 10. Upgrade fn_ra_upsert_report_template to persist is_default cleanly (single active default) + new metadata
CREATE OR REPLACE FUNCTION public.fn_ra_upsert_report_template(
    p_school_id uuid,
    p_payload jsonb,
    p_actor_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := NULLIF(btrim(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_is_default BOOLEAN := (p_payload ->> 'is_default')::BOOLEAN;
    v_row public.ra_report_templates%ROWTYPE;
BEGIN
    IF v_is_default IS TRUE THEN
        UPDATE public.ra_report_templates
        SET is_default = FALSE, updated_at = now()
        WHERE school_id = p_school_id AND is_default = TRUE;
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.ra_report_templates (
            school_id, template_code, template_name, report_type, format, layout, paper_size,
            header_style, footer_style, recommended_for, institution_tier, description,
            branding_config, content_options, rules_config, status, is_default, created_by, updated_by
        ) VALUES (
            p_school_id,
            NULLIF(btrim(COALESCE(p_payload ->> 'template_code','')), ''),
            COALESCE(NULLIF(btrim(p_payload ->> 'template_name'),''),'Custom Report Template'),
            COALESCE(NULLIF(p_payload ->> 'report_type',''),'Report Card'),
            COALESCE(NULLIF(p_payload ->> 'format',''),'PDF'),
            COALESCE(NULLIF(p_payload ->> 'layout',''),'Portrait'),
            COALESCE(NULLIF(p_payload ->> 'paper_size',''),'A4'),
            COALESCE(NULLIF(p_payload ->> 'header_style',''),'With Institution Logo'),
            COALESCE(NULLIF(p_payload ->> 'footer_style',''),'With Page Number'),
            COALESCE(NULLIF(p_payload ->> 'recommended_for',''),'All Classes • Standard Institutional Report'),
            COALESCE(NULLIF(p_payload ->> 'institution_tier',''),'SCHOOL'),
            COALESCE(p_payload ->> 'description',''),
            COALESCE(p_payload -> 'branding_config', '{"primary_color":"#1E3A8A","accent_color":"#4F46E5","border_style":"classic"}'::jsonb),
            COALESCE(p_payload -> 'content_options', '{}'::jsonb),
            COALESCE(p_payload -> 'rules_config', '{}'::jsonb),
            COALESCE(NULLIF(p_payload ->> 'status',''),'Active'),
            COALESCE(v_is_default, FALSE),
            p_actor_id, p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_report_templates
        SET template_code = COALESCE(NULLIF(btrim(COALESCE(p_payload ->> 'template_code','')), ''), template_code),
            template_name = COALESCE(NULLIF(btrim(p_payload ->> 'template_name'),''), template_name),
            report_type = COALESCE(NULLIF(p_payload ->> 'report_type',''), report_type),
            format = COALESCE(NULLIF(p_payload ->> 'format',''), format),
            layout = COALESCE(NULLIF(p_payload ->> 'layout',''), layout),
            paper_size = COALESCE(NULLIF(p_payload ->> 'paper_size',''), paper_size),
            header_style = COALESCE(NULLIF(p_payload ->> 'header_style',''), header_style),
            footer_style = COALESCE(NULLIF(p_payload ->> 'footer_style',''), footer_style),
            recommended_for = COALESCE(NULLIF(p_payload ->> 'recommended_for',''), recommended_for),
            institution_tier = COALESCE(NULLIF(p_payload ->> 'institution_tier',''), institution_tier),
            description = COALESCE(p_payload ->> 'description', description),
            branding_config = COALESCE(p_payload -> 'branding_config', branding_config),
            content_options = COALESCE(p_payload -> 'content_options', content_options),
            rules_config = COALESCE(p_payload -> 'rules_config', rules_config),
            status = COALESCE(NULLIF(p_payload ->> 'status',''), status),
            is_default = COALESCE(v_is_default, is_default),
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

-- 11. Reusable helper to seed the 6 curated Multi-Tier Report Card Templates (Schools, Institutes, Colleges & Universities)
CREATE OR REPLACE FUNCTION public.fn_ra_seed_curated_templates(p_school_id uuid)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO public.ra_report_templates (
        school_id, template_code, template_name, report_type, format, layout, paper_size,
        header_style, footer_style, recommended_for, institution_tier, description,
        branding_config, content_options, rules_config, status, is_default
    )
    VALUES
    (
        p_school_id, 'CBSE_CLASSIC_GRAPH',
        'CBSE / ICSE Comprehensive Progress Card (with Graph)',
        'Report Card', 'PDF', 'Landscape', 'A4',
        'Dual Crest Institutional Banner', 'Parent / Teacher / Principal Signatures',
        'Class 6 - 12 • CBSE, ICSE & State Board Schools', 'SCHOOL_SECONDARY',
        'Formal school marksheet with student profile, weighted scholastic matrix, Co-Scholastic & Discipline scales, conditional Grace column, and Highest vs Class Avg vs Obtained bar graph.',
        '{"style_key":"CBSE_CLASSIC_GRAPH","primary_color":"#1E3A8A","accent_color":"#0EA5E9","border_style":"classic_grid","show_seal":true,"footer_text":"Official Academic Performance Statement - Verify QR at portal"}'::jsonb,
        '{"include_logo":true,"include_photo":true,"include_qr":true,"include_grades":true,"include_attendance":true,"include_remarks":true,"include_signature":true,"co_scholastic":true,"discipline_grid":true,"performance_graph":true,"class_rank":true,"show_grace_if_given":true}'::jsonb,
        '{"show_highest_avg":true,"show_grading_key":true}'::jsonb,
        'Active', FALSE
    ),
    (
        p_school_id, 'ORNAMENTAL_HERITAGE',
        'Heritage International Framed Crest Sheet',
        'Report Card', 'PDF', 'Portrait', 'A4',
        'Ornamental Crimson Border + Emblem', 'Class Incharge & Principal Signature Block',
        'Class 1 - 8 • Primary & Middle International Schools', 'SCHOOL_PRIMARY',
        'Classic heritage framed layout featuring term-by-term scholastic breakdown, Co-Scholastic & Activity skills side-by-side grid, 8-point scale table, and promotion declaration.',
        '{"style_key":"ORNAMENTAL_HERITAGE","primary_color":"#991B1B","accent_color":"#B45309","border_style":"double_frame","watermark":true,"footer_text":"Promoted with institutional honors"}'::jsonb,
        '{"include_logo":true,"include_photo":true,"include_qr":true,"include_grades":true,"include_attendance":true,"include_remarks":true,"include_signature":true,"co_scholastic":true,"performance_graph":false,"class_rank":true,"show_grace_if_given":true}'::jsonb,
        '{"show_highest_avg":false,"show_grading_key":true}'::jsonb,
        'Active', FALSE
    ),
    (
        p_school_id, 'EMERALD_TRAIT_RUBRIC',
        'Holistic Traits & Competency Assessment Sheet',
        'Report Card', 'PDF', 'Portrait', 'A4',
        'Emerald Institutional Header + Stamp', 'Teacher & Principal Sign + School Seal',
        'Pre-K to Class 5 • Primary & Montessori', 'SCHOOL_EARLY',
        'Comprehensive cumulative report combining scholastic marks, term duration attendance summary, and 1-to-5 Affective & Psychomotor Skills rating rubric.',
        '{"style_key":"EMERALD_TRAIT_RUBRIC","primary_color":"#065F46","accent_color":"#059669","border_style":"solid_accent","show_seal":true,"footer_text":"Holistic development evaluation across cognitive & behavioural traits"}'::jsonb,
        '{"include_logo":true,"include_photo":true,"include_qr":true,"include_grades":true,"include_attendance":true,"include_remarks":true,"include_signature":true,"co_scholastic":true,"affective_traits":true,"performance_graph":false,"class_rank":true,"show_grace_if_given":true}'::jsonb,
        '{"show_highest_avg":true,"show_grading_key":true}'::jsonb,
        'Active', FALSE
    ),
    (
        p_school_id, 'VIOLET_ANALYTICAL',
        'Analytical Benchmark & Character Development Card',
        'Mark Sheet', 'BOTH', 'Landscape', 'A4',
        'Violet Academic Crest & Motto Header', 'Teacher & Head of Institution Remarks',
        'Class 6 - 10 • Middle & High School Analytical Review', 'SCHOOL_MIDDLE',
        'Compact subject table comparing Student Avg vs Class Avg per subject alongside Character Development & Psychomotor Skills sidebar and cumulative summary bar.',
        '{"style_key":"VIOLET_ANALYTICAL","primary_color":"#4C1D95","accent_color":"#7C3AED","border_style":"compact_grid","footer_text":"Analytical class comparison & behavioural progress sheet"}'::jsonb,
        '{"include_logo":true,"include_photo":true,"include_qr":false,"include_grades":true,"include_attendance":true,"include_remarks":true,"include_signature":true,"co_scholastic":true,"performance_graph":true,"class_rank":true,"show_grace_if_given":true}'::jsonb,
        '{"show_highest_avg":true,"show_grading_key":true}'::jsonb,
        'Active', FALSE
    ),
    (
        p_school_id, 'UNIVERSITY_CBCS_TRANSCRIPT',
        'College & University CBCS Semester Transcript (Credits / SGPA)',
        'Transcript', 'PDF', 'Portrait', 'A4',
        'University Seal + Enrollment & Program Header', 'Controller of Examinations & Registrar Sign',
        'UG / PG / Diploma • Colleges, Institutes & Universities', 'HIGHER_ED',
        'Official Higher Education Semester Grade Card featuring Course Code, Credits, Internal + End-Sem breakdown, conditional Grace column, Grade Point, Credit Points, SGPA & CGPA.',
        '{"style_key":"UNIVERSITY_CBCS_TRANSCRIPT","primary_color":"#0F172A","accent_color":"#2563EB","border_style":"transcript_ledger","show_seal":true,"footer_text":"Certified Official Semester Grade Transcript - Choice Based Credit System (CBCS)"}'::jsonb,
        '{"include_logo":true,"include_photo":false,"include_qr":true,"include_grades":true,"include_attendance":false,"include_remarks":false,"include_signature":true,"show_credits_sgpa":true,"co_scholastic":false,"performance_graph":false,"class_rank":false,"show_grace_if_given":true}'::jsonb,
        '{"show_credits":true,"show_highest_avg":false,"show_grading_key":true}'::jsonb,
        'Active', FALSE
    ),
    (
        p_school_id, 'COACHING_DIAGNOSTIC',
        'Competitive & Test-Series Diagnostic Score Card',
        'Mark Sheet', 'BOTH', 'Landscape', 'A4',
        'Banner Accent + Percentile & Rank Strip', 'Verified Analytics & Mentor Note',
        'Class 11 - 12, Coaching & Entrance Institutes', 'INSTITUTE',
        'Precision score card highlighting batch rank, percentile, subject benchmark chart (Batch Highest vs Average vs Student), component scores, and mentor feedback.',
        '{"style_key":"COACHING_DIAGNOSTIC","primary_color":"#312E81","accent_color":"#10B981","border_style":"modern_card","footer_text":"Competitive Diagnostic Performance Report"}'::jsonb,
        '{"include_logo":true,"include_photo":false,"include_qr":true,"include_grades":true,"include_attendance":true,"include_remarks":true,"include_signature":true,"co_scholastic":false,"performance_graph":true,"class_rank":true,"show_grace_if_given":true}'::jsonb,
        '{"show_highest_avg":true,"show_grading_key":true}'::jsonb,
        'Active', FALSE
    )
    ON CONFLICT (school_id, template_code) WHERE template_code IS NOT NULL DO NOTHING;
END;
$$;

-- Update fn_ra_bootstrap_school to also call fn_ra_seed_curated_templates
CREATE OR REPLACE FUNCTION public.fn_ra_bootstrap_school(p_school_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_exam RECORD;
    v_work RECORD;
    v_role RECORD;
BEGIN
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object('bootstrapped', FALSE);
    END IF;

    INSERT INTO public.ra_module_settings (school_id, academic_year)
    VALUES (p_school_id, '2026-27')
    ON CONFLICT (school_id, academic_year) DO NOTHING;

    PERFORM public.fn_ra_seed_curated_templates(p_school_id);

    FOR v_exam IN
        SELECT id FROM public.exams WHERE school_id = p_school_id
    LOOP
        PERFORM public.fn_ra_sync_single_exam(v_exam.id);
    END LOOP;

    FOR v_work IN
        SELECT w.id
        FROM public.work_items w
        JOIN public.work_boards b ON b.id = w.board_id
        WHERE w.school_id = p_school_id
          AND COALESCE(w.is_archived, FALSE) = FALSE
          AND (b.code = 'ACB' OR UPPER(COALESCE(w.work_type, '')) IN ('HOMEWORK', 'ASSIGNMENT', 'CLASSWORK') OR COALESCE(w.max_marks, 0) > 0)
          AND UPPER(COALESCE(w.work_type, '')) NOT IN ('EPIC', 'BUG', 'ISSUE')
        ORDER BY w.updated_at DESC
        LIMIT 100
    LOOP
        PERFORM public.fn_ra_sync_single_work_item(v_work.id);
    END LOOP;

    FOR v_role IN
        SELECT name,
               COALESCE(display_name, INITCAP(REPLACE(name, '_', ' '))) AS display_name,
               COALESCE(description, '') AS description,
               COALESCE(is_custom, FALSE) AS is_custom
        FROM public.app_roles WHERE status IN ('Active', 'ACTIVE')
    LOOP
        INSERT INTO public.ra_role_scopes (
            school_id, role_name, display_name, role_type, permission_group, role_scope, description, is_system
        )
        VALUES (
            p_school_id, v_role.name, v_role.display_name,
            CASE WHEN v_role.name IN ('super_admin', 'admin') THEN 'System' ELSE 'Academic' END,
            'General Access', 'All Classes & Subjects', v_role.description, NOT v_role.is_custom
        ) ON CONFLICT (school_id, role_name) DO NOTHING;
    END LOOP;

    RETURN jsonb_build_object('bootstrapped', TRUE, 'school_id', p_school_id);
END;
$$;

-- 12. Backfill existing schools with curated templates & fix existing revaluation/grace sync consistency
DO $$
DECLARE
    v_sch RECORD;
    v_rv RECORD;
    v_mark RECORD;
    v_delta NUMERIC;
    v_new_obt NUMERIC;
    v_new_final NUMERIC;
    v_new_pct NUMERIC;
    v_grade_obj JSONB;
BEGIN
    FOR v_sch IN SELECT id FROM public.schools LOOP
        PERFORM public.fn_ra_seed_curated_templates(v_sch.id);
    END LOOP;

    -- Backfill any approved revaluation delta where ra_student_marks wasn't updated yet (fixes 80 vs 84 contradiction)
    FOR v_rv IN
        SELECT rv.*
        FROM public.ra_revaluation_requests rv
        WHERE rv.status = 'APPROVED'
          AND rv.revised_marks IS NOT NULL
          AND COALESCE(rv.revised_marks, 0) <> COALESCE(rv.original_marks, 0)
          AND NOT EXISTS (
              SELECT 1 FROM public.ra_mark_change_history h
              WHERE h.student_id = rv.student_id
                AND h.change_source = 'REVALUATION'
                AND h.reason ILIKE '%' || rv.request_no || '%'
          )
    LOOP
        SELECT sm.id, sm.assessment_id, sm.obtained_marks, COALESCE(sm.grace_marks, 0) AS grace_marks, a.max_marks
        INTO v_mark
        FROM public.ra_student_marks sm
        JOIN public.ra_assessments a ON a.id = sm.assessment_id
        WHERE sm.school_id = v_rv.school_id
          AND sm.student_id = v_rv.student_id
          AND LOWER(BTRIM(a.subject_name)) = LOWER(BTRIM(v_rv.subject_name))
          AND COALESCE(a.is_archived, FALSE) = FALSE
        ORDER BY COALESCE(a.weightage_pct, 0) DESC, sm.updated_at DESC
        LIMIT 1;

        IF v_mark.id IS NOT NULL AND COALESCE(v_rv.max_marks, 0) > 0 THEN
            v_delta := ((v_rv.revised_marks - v_rv.original_marks) / v_rv.max_marks) * v_mark.max_marks;
            v_new_obt := GREATEST(0, LEAST(v_mark.max_marks, ROUND(COALESCE(v_mark.obtained_marks, 0) + v_delta, 2)));
            v_new_final := LEAST(v_mark.max_marks, v_new_obt + v_mark.grace_marks);
            v_new_pct := ROUND((v_new_final / GREATEST(1.0, v_mark.max_marks)) * 100.0, 2);
            v_grade_obj := public.fn_ra_resolve_grade(v_rv.school_id, v_new_pct, NULL);

            UPDATE public.ra_student_marks
            SET obtained_marks = v_new_obt,
                final_marks = v_new_final,
                percentage = v_new_pct,
                grade = v_grade_obj ->> 'grade',
                grade_point = COALESCE((v_grade_obj ->> 'grade_point')::NUMERIC, 0)
            WHERE id = v_mark.id;

            INSERT INTO public.ra_mark_change_history (
                school_id, mark_id, assessment_id, student_id,
                old_obtained_marks, new_obtained_marks, old_grace_marks, new_grace_marks,
                old_status, new_status, change_source, reason, changed_by_name
            ) VALUES (
                v_rv.school_id, v_mark.id, v_mark.assessment_id, v_rv.student_id,
                v_mark.obtained_marks, v_new_obt, v_mark.grace_marks, v_mark.grace_marks,
                'MODERATION_CONFIRMED', 'MODERATION_CONFIRMED', 'REVALUATION',
                format('Backfill revaluation sync %s (%s -> %s)', v_rv.request_no, v_rv.original_marks, v_rv.revised_marks),
                'Migration 614'
            );
        END IF;
    END LOOP;

    -- Recalculate all existing school results cleanly with grace separation & synced marks
    FOR v_sch IN SELECT DISTINCT school_id FROM public.ra_assessments LOOP
        PERFORM public.fn_ra_recalculate_results(
            v_sch.school_id, '2026-27', 'ALL', NULL, NULL, TRUE,
            'Migration 614 Grace & Revaluation Sync Consolidation', NULL, NULL, '{}'::jsonb
        );
    END LOOP;
END $$;

COMMIT;
