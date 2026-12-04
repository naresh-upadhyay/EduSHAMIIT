-- ============================================================================
-- Migration: 648_student_examinations_portal_procedures.sql
-- Purpose:
--   1. Stored-procedure-driven Student Examinations Portal synced with Admin
--      Examinations Management.
--   2. Strict student eligibility helper matching student ID, class & section
--      assignments, plus scheduled/published lifecycle checks (excludes drafts).
--   3. Strict result visibility & post-exam review gating so students can ONLY
--      view scores/results when the exam window is over or results are published.
-- ============================================================================

BEGIN;

-- 1. Helper: Normalize class/section tokens ('Class 10' -> '10', 'Class 5-A' -> '5a')
CREATE OR REPLACE FUNCTION public.fn_exam_norm_token(p_val TEXT)
RETURNS TEXT
LANGUAGE SQL
IMMUTABLE
AS $$
    SELECT LOWER(
        REGEXP_REPLACE(
            REGEXP_REPLACE(TRIM(COALESCE(p_val, '')), '^class\s*', '', 'i'),
            '[\s\-_]+',
            '',
            'g'
        )
    );
$$;


-- 2. Strict Student Eligibility Check for an Exam
CREATE OR REPLACE FUNCTION public.fn_is_student_eligible_for_exam(
    p_school_id UUID,
    p_student_id UUID,
    p_exam_id UUID
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_exam RECORD;
    v_stu RECORD;
    v_class_name TEXT := '';
    v_sec_name TEXT := '';
    v_class_id UUID;
    v_section_id UUID;
    v_cls_tok TEXT := '';
    v_sec_tok TEXT := '';
    v_st_raw TEXT;
    v_st_sched TEXT;
    v_tc_list JSONB;
    v_sec_list JSONB;
    v_stu_list JSONB;
    v_scope TEXT;
    v_class_match BOOLEAN := FALSE;
    v_sec_match BOOLEAN := FALSE;
    v_item TEXT;
    v_item_tok TEXT;
BEGIN
    SELECT * INTO v_exam
    FROM public.exams
    WHERE id = p_exam_id
      AND school_id = p_school_id
      AND deleted_at IS NULL
      AND COALESCE(is_archived, FALSE) = FALSE;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    v_st_raw := LOWER(TRIM(COALESCE(v_exam.status, 'draft')));
    v_st_sched := LOWER(TRIM(COALESCE(v_exam.schedule_status, v_st_raw)));

    -- Must NOT be purely a draft unless explicitly published
    IF NOT COALESCE(v_exam.is_published, FALSE)
       AND v_st_raw NOT IN ('published', 'scheduled', 'ready', 'ongoing', 'in_progress', 'completed', 'active')
       AND v_st_sched NOT IN ('scheduled', 'ongoing', 'in_progress', 'completed', 'published', 'active') THEN
        RETURN FALSE;
    END IF;

    -- Fetch student profile & active class/section assignment
    SELECT p.id, p.class
    INTO v_stu
    FROM public.profiles p
    WHERE p.id = p_student_id AND p.school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    SELECT sca.class_id, sca.section_id, COALESCE(ac.name, v_stu.class, ''), COALESCE(asec.name, '')
    INTO v_class_id, v_section_id, v_class_name, v_sec_name
    FROM public.student_class_assignments sca
    LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
    LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id
    WHERE sca.student_id = p_student_id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
    LIMIT 1;

    IF v_class_name IS NULL OR TRIM(v_class_name) = '' THEN
        v_class_name := COALESCE(NULLIF(TRIM(v_stu.class), ''), '');
    END IF;

    v_cls_tok := public.fn_exam_norm_token(v_class_name);
    v_sec_tok := public.fn_exam_norm_token(v_sec_name);
    v_scope := LOWER(TRIM(COALESCE(v_exam.scope, '')));

    -- A. Direct Student Targeting Check
    v_stu_list := CASE
        WHEN v_exam.target_students IS NOT NULL AND jsonb_typeof(v_exam.target_students) = 'array'
        THEN v_exam.target_students
        ELSE '[]'::jsonb
    END;

    IF (v_exam.target_student_ids IS NOT NULL AND CARDINALITY(v_exam.target_student_ids) > 0)
       OR jsonb_array_length(v_stu_list) > 0 THEN
        IF (v_exam.target_student_ids IS NOT NULL AND p_student_id = ANY(v_exam.target_student_ids))
           OR EXISTS (
               SELECT 1 FROM jsonb_array_elements_text(v_stu_list) el
               WHERE TRIM(el) = p_student_id::TEXT
           ) THEN
            RETURN TRUE;
        END IF;

        IF v_scope IN ('targeted users', 'specific students', 'selected students', 'targeted students') THEN
            RETURN FALSE;
        END IF;
    END IF;

    -- B. Class Targeting Check
    v_tc_list := CASE
        WHEN v_exam.target_classes IS NOT NULL AND jsonb_typeof(v_exam.target_classes) = 'array'
        THEN v_exam.target_classes
        ELSE '[]'::jsonb
    END;

    IF jsonb_array_length(v_tc_list) = 0 OR v_scope = 'all students' THEN
        IF jsonb_array_length(v_tc_list) = 0 THEN
            v_class_match := TRUE;
        END IF;
    END IF;

    IF NOT v_class_match AND jsonb_array_length(v_tc_list) > 0 THEN
        FOR v_item IN SELECT jsonb_array_elements_text(v_tc_list)
        LOOP
            v_item_tok := public.fn_exam_norm_token(v_item);
            IF v_item_tok IN ('all', 'allclasses', '') THEN
                v_class_match := TRUE;
                EXIT;
            END IF;
            IF v_cls_tok <> '' THEN
                IF v_cls_tok = v_item_tok
                   OR (v_sec_tok <> '' AND (v_cls_tok || v_sec_tok) = v_item_tok)
                   OR (v_sec_tok = '' AND v_item_tok ~ ('^' || v_cls_tok || '[a-z]+$'))
                   OR (v_cls_tok ~ ('^' || v_item_tok || '[a-z]+$')) THEN
                    v_class_match := TRUE;
                    EXIT;
                END IF;
            END IF;
        END LOOP;
    END IF;

    IF NOT v_class_match THEN
        RETURN FALSE;
    END IF;

    -- C. Section Targeting Check
    IF v_exam.target_section_ids IS NOT NULL AND CARDINALITY(v_exam.target_section_ids) > 0 THEN
        IF v_section_id IS NULL OR NOT (v_section_id = ANY(v_exam.target_section_ids)) THEN
            RETURN FALSE;
        END IF;
        RETURN TRUE;
    END IF;

    v_sec_list := CASE
        WHEN v_exam.applicable_sections IS NOT NULL AND jsonb_typeof(v_exam.applicable_sections) = 'array'
        THEN v_exam.applicable_sections
        ELSE '[]'::jsonb
    END;

    IF jsonb_array_length(v_sec_list) > 0 THEN
        IF EXISTS (
            SELECT 1 FROM jsonb_array_elements_text(v_sec_list) el
            WHERE public.fn_exam_norm_token(el) IN ('all', 'allsections', '')
        ) THEN
            v_sec_match := TRUE;
        ELSIF v_sec_tok <> '' THEN
            FOR v_item IN SELECT jsonb_array_elements_text(v_sec_list)
            LOOP
                v_item_tok := public.fn_exam_norm_token(v_item);
                IF v_item_tok = v_sec_tok
                   OR v_item_tok = (v_cls_tok || v_sec_tok)
                   OR (v_cls_tok <> '' AND RIGHT(v_item_tok, LENGTH(v_sec_tok)) = v_sec_tok AND LENGTH(v_item_tok) > LENGTH(v_sec_tok)) THEN
                    v_sec_match := TRUE;
                    EXIT;
                END IF;
            END LOOP;
            IF NOT v_sec_match THEN
                RETURN FALSE;
            END IF;
        ELSE
            RETURN FALSE;
        END IF;
    END IF;

    RETURN TRUE;
END;
$$;


-- 3. Student Examinations Portal Listing, KPIs, Tab Counts, Calendar & Filters
CREATE OR REPLACE FUNCTION public.fn_get_student_exams_portal(
    p_school_id UUID,
    p_student_id UUID,
    p_status_tab TEXT DEFAULT 'all',
    p_type TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_search TEXT DEFAULT '',
    p_start_date DATE DEFAULT NULL,
    p_end_date DATE DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'date',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_clean_tab TEXT := LOWER(TRIM(COALESCE(p_status_tab, 'all')));
    v_clean_type TEXT := TRIM(COALESCE(p_type, ''));
    v_clean_status TEXT := TRIM(COALESCE(p_status, ''));
    v_clean_search TEXT := TRIM(COALESCE(p_search, ''));
    v_clean_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_clean_size INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 10)));
    v_offset INT := (v_clean_page - 1) * v_clean_size;

    v_total_exams INT := 0;
    v_upcoming_cnt INT := 0;
    v_ongoing_cnt INT := 0;
    v_completed_cnt INT := 0;
    v_attempted_cnt INT := 0;
    v_eval_cnt INT := 0;
    v_pass_cnt INT := 0;
    v_avg_score NUMERIC(6,2) := 0.0;
    v_pass_pct NUMERIC(6,2) := 0.0;
    v_filtered_total INT := 0;
    v_total_pages INT := 1;

    v_exams JSONB := '[]'::jsonb;
    v_calendar_dates JSONB := '[]'::jsonb;
    v_types JSONB := '[]'::jsonb;
BEGIN
    WITH eligible AS (
        SELECT
            e.*,
            COALESCE(NULLIF(TRIM(e.subject_name), ''), subj.name, acsubj.name, 'General') AS resolved_subject,
            COALESCE(subj.icon, '📚') AS resolved_icon,
            COALESCE(qc.q_count, e.total_questions_count, 0) AS resolved_q_count,
            COALESCE(NULLIF(qc.sum_marks, 0), e.total_marks, 100)::NUMERIC AS resolved_total_marks,
            sub.id AS submission_id,
            sub.status AS submission_status,
            sub.score AS submission_score,
            sub.is_pass AS submission_is_pass,
            sub.submitted_at,
            sub.graded_at,
            sess.id AS session_id,
            sess.status AS session_status,
            sess.monitoring_status AS session_mon_status,
            me.total_marks_obtained AS me_score,
            me.percentage AS me_pct,
            me.grade AS me_grade,
            me.result_status AS me_result_status,
            (
                LOWER(COALESCE(e.status, '')) IN ('completed', 'published')
                OR LOWER(COALESCE(e.schedule_status, '')) = 'completed'
                OR (e.end_time IS NOT NULL AND NOW() >= e.end_time)
            ) AS is_exam_over,
            (
                LOWER(COALESCE(sub.status, '')) IN ('submitted', 'graded', 'evaluated', 'auto_submitted')
            ) AS is_submitted,
            (
                e.results_published_at IS NOT NULL
                OR (COALESCE(e.is_published, FALSE) AND LOWER(COALESCE(e.status, '')) IN ('completed', 'published'))
                OR (
                    COALESCE(e.counts_toward_result, TRUE) = FALSE
                    AND LOWER(COALESCE(sub.status, '')) IN ('submitted', 'graded', 'evaluated', 'auto_submitted')
                )
            ) AS is_result_published
        FROM public.exams e
        LEFT JOIN public.subjects subj ON subj.id = e.subject_id
        LEFT JOIN public.academic_subjects acsubj ON acsubj.id = e.subject_id
        LEFT JOIN LATERAL (
            SELECT COUNT(*)::INT AS q_count, COALESCE(SUM(marks), 0)::NUMERIC AS sum_marks
            FROM public.exam_questions eq
            WHERE eq.exam_id = e.id
        ) qc ON TRUE
        LEFT JOIN LATERAL (
            SELECT s.id, s.status, s.score, s.is_pass, s.submitted_at, s.graded_at
            FROM public.exam_submissions s
            WHERE s.exam_id = e.id AND s.student_id = p_student_id
            ORDER BY s.submitted_at DESC NULLS LAST, s.created_at DESC NULLS LAST
            LIMIT 1
        ) sub ON TRUE
        LEFT JOIN LATERAL (
            SELECT es.id, es.status, es.monitoring_status
            FROM public.exam_sessions es
            WHERE es.exam_id = e.id AND es.student_id = p_student_id
            ORDER BY es.started_at DESC NULLS LAST
            LIMIT 1
        ) sess ON TRUE
        LEFT JOIN LATERAL (
            SELECT m.total_marks_obtained, m.percentage, m.grade, m.result_status
            FROM public.exam_marks_entries m
            WHERE m.exam_id = e.id AND m.student_id = p_student_id
            LIMIT 1
        ) me ON TRUE
        WHERE e.school_id = p_school_id
          AND public.fn_is_student_eligible_for_exam(p_school_id, p_student_id, e.id)
    ),
    classified AS (
        SELECT
            el.*,
            -- Effective type label matching Admin table
            CASE
                WHEN LOWER(COALESCE(el.exam_category, el.paper_type, el.exam_type, 'Unit Test')) = 'offline' THEN 'Unit Test'
                WHEN LOWER(COALESCE(el.exam_category, el.paper_type, el.exam_type, 'Unit Test')) = 'online' THEN 'Term Exam'
                WHEN LOWER(COALESCE(el.exam_category, el.paper_type, el.exam_type, 'Unit Test')) = 'lms_course_quiz' THEN 'LMS Assessment'
                ELSE COALESCE(NULLIF(TRIM(el.exam_category), ''), NULLIF(TRIM(el.paper_type), ''), 'Unit Test')
            END AS display_type,
            -- Student can view result strictly ONLY when exam is over OR result published, and student has submitted or marks exist
            (
                (el.is_exam_over OR el.is_result_published)
                AND (el.is_submitted OR el.me_score IS NOT NULL)
            ) AS can_view_result,
            (
                (el.is_exam_over OR el.is_result_published)
                AND el.is_submitted
                AND LOWER(COALESCE(el.review_policy, 'after_window_closes')) <> 'restricted'
            ) AS can_review,
            -- Student can take / resume exam when NOT submitted, NOT over, and release/start window open (or status ongoing/published/active)
            (
                NOT el.is_submitted
                AND NOT el.is_exam_over
                AND COALESCE(UPPER(el.session_mon_status), '') <> 'TERMINATED'
                AND (
                    LOWER(COALESCE(el.status, '')) IN ('ongoing', 'in_progress', 'active', 'published')
                    OR (
                        LOWER(COALESCE(el.status, '')) IN ('scheduled', 'ready')
                        AND (el.release_time IS NULL OR NOW() >= el.release_time)
                        AND (el.start_time IS NULL OR NOW() >= el.start_time)
                    )
                )
            ) AS can_take_exam,
            -- Bucket: completed / ongoing / upcoming
            CASE
                WHEN el.is_submitted OR el.is_exam_over THEN 'completed'
                WHEN (
                    LOWER(COALESCE(el.status, '')) IN ('ongoing', 'in_progress', 'active', 'published')
                    OR (
                        LOWER(COALESCE(el.status, '')) IN ('scheduled', 'ready')
                        AND (el.release_time IS NULL OR NOW() >= el.release_time)
                        AND (el.start_time IS NULL OR NOW() >= el.start_time)
                    )
                ) THEN 'ongoing'
                ELSE 'upcoming'
            END AS status_bucket,
            -- Clean UI status badge
            CASE
                WHEN el.is_submitted AND (el.is_exam_over OR el.is_result_published) AND (el.submission_score IS NOT NULL OR el.me_score IS NOT NULL)
                    THEN 'Result Published'
                WHEN el.is_submitted THEN 'Submitted'
                WHEN el.is_exam_over THEN 'Completed'
                WHEN LOWER(COALESCE(el.session_status, '')) = 'active' THEN 'In Progress'
                WHEN LOWER(COALESCE(el.status, '')) IN ('ongoing', 'in_progress', 'active', 'published')
                     OR ((el.release_time IS NULL OR NOW() >= el.release_time) AND (el.start_time IS NULL OR NOW() >= el.start_time))
                    THEN 'Ongoing'
                ELSE 'Scheduled'
            END AS display_status,
            -- Score & pass strictly masked unless can_view_result = TRUE
            COALESCE(el.me_score, el.submission_score) AS raw_score,
            COALESCE(
                el.me_pct,
                CASE WHEN el.resolved_total_marks > 0 AND COALESCE(el.me_score, el.submission_score) IS NOT NULL
                     THEN ROUND((COALESCE(el.me_score, el.submission_score) / el.resolved_total_marks) * 100.0, 1)
                     ELSE NULL END
            ) AS raw_pct,
            COALESCE(
                el.submission_is_pass,
                CASE WHEN COALESCE(el.me_score, el.submission_score) IS NOT NULL
                     THEN COALESCE(el.me_score, el.submission_score) >= COALESCE(el.passing_marks, 33)
                     ELSE NULL END
            ) AS raw_is_pass
        FROM eligible el
    ),
    stats AS (
        SELECT
            COUNT(*)::INT AS total_cnt,
            COUNT(*) FILTER (WHERE status_bucket = 'upcoming')::INT AS up_cnt,
            COUNT(*) FILTER (WHERE status_bucket = 'ongoing')::INT AS on_cnt,
            COUNT(*) FILTER (WHERE status_bucket = 'completed')::INT AS comp_cnt,
            COUNT(*) FILTER (WHERE is_submitted)::INT AS att_cnt,
            COUNT(*) FILTER (WHERE can_view_result AND raw_pct IS NOT NULL)::INT AS ev_cnt,
            COUNT(*) FILTER (WHERE can_view_result AND raw_is_pass IS TRUE)::INT AS pass_cnt,
            COALESCE(ROUND(AVG(raw_pct) FILTER (WHERE can_view_result AND raw_pct IS NOT NULL), 1), 0.0) AS avg_sc
        FROM classified
    )
    SELECT total_cnt, up_cnt, on_cnt, comp_cnt, att_cnt, ev_cnt, pass_cnt, avg_sc
    INTO v_total_exams, v_upcoming_cnt, v_ongoing_cnt, v_completed_cnt, v_attempted_cnt, v_eval_cnt, v_pass_cnt, v_avg_score
    FROM stats;

    IF v_eval_cnt > 0 THEN
        v_pass_pct := ROUND((v_pass_cnt::NUMERIC / v_eval_cnt::NUMERIC) * 100.0, 1);
    END IF;

    -- Calendar dates & filter types
    SELECT
        COALESCE(jsonb_agg(DISTINCT COALESCE(exam_date::TEXT, SUBSTRING(start_time::TEXT FROM 1 FOR 10))) FILTER (WHERE exam_date IS NOT NULL OR start_time IS NOT NULL), '[]'::jsonb)
    INTO v_calendar_dates
    FROM public.exams e
    WHERE e.school_id = p_school_id
      AND public.fn_is_student_eligible_for_exam(p_school_id, p_student_id, e.id);

    SELECT COALESCE(jsonb_agg(DISTINCT t ORDER BY t), '[]'::jsonb)
    INTO v_types
    FROM (
        SELECT CASE
            WHEN LOWER(COALESCE(e.exam_category, e.paper_type, e.exam_type, 'Unit Test')) = 'offline' THEN 'Unit Test'
            WHEN LOWER(COALESCE(e.exam_category, e.paper_type, e.exam_type, 'Unit Test')) = 'online' THEN 'Term Exam'
            WHEN LOWER(COALESCE(e.exam_category, e.paper_type, e.exam_type, 'Unit Test')) = 'lms_course_quiz' THEN 'LMS Assessment'
            ELSE COALESCE(NULLIF(TRIM(e.exam_category), ''), NULLIF(TRIM(e.paper_type), ''), 'Unit Test')
        END AS t
        FROM public.exams e
        WHERE e.school_id = p_school_id
          AND public.fn_is_student_eligible_for_exam(p_school_id, p_student_id, e.id)
    ) sub_t;

    -- Filtered + Sorted + Paged exams
    WITH eligible AS (
        SELECT
            e.*,
            COALESCE(NULLIF(TRIM(e.subject_name), ''), subj.name, acsubj.name, 'General') AS resolved_subject,
            COALESCE(subj.icon, '📚') AS resolved_icon,
            COALESCE(qc.q_count, e.total_questions_count, 0) AS resolved_q_count,
            COALESCE(NULLIF(qc.sum_marks, 0), e.total_marks, 100)::NUMERIC AS resolved_total_marks,
            sub.id AS submission_id,
            sub.status AS submission_status,
            sub.score AS submission_score,
            sub.is_pass AS submission_is_pass,
            sub.submitted_at,
            sub.graded_at,
            sess.id AS session_id,
            sess.status AS session_status,
            sess.monitoring_status AS session_mon_status,
            me.total_marks_obtained AS me_score,
            me.percentage AS me_pct,
            me.grade AS me_grade,
            me.result_status AS me_result_status,
            (
                LOWER(COALESCE(e.status, '')) IN ('completed', 'published')
                OR LOWER(COALESCE(e.schedule_status, '')) = 'completed'
                OR (e.end_time IS NOT NULL AND NOW() >= e.end_time)
            ) AS is_exam_over,
            (
                LOWER(COALESCE(sub.status, '')) IN ('submitted', 'graded', 'evaluated', 'auto_submitted')
            ) AS is_submitted,
            (
                e.results_published_at IS NOT NULL
                OR (COALESCE(e.is_published, FALSE) AND LOWER(COALESCE(e.status, '')) IN ('completed', 'published'))
                OR (
                    COALESCE(e.counts_toward_result, TRUE) = FALSE
                    AND LOWER(COALESCE(sub.status, '')) IN ('submitted', 'graded', 'evaluated', 'auto_submitted')
                )
            ) AS is_result_published
        FROM public.exams e
        LEFT JOIN public.subjects subj ON subj.id = e.subject_id
        LEFT JOIN public.academic_subjects acsubj ON acsubj.id = e.subject_id
        LEFT JOIN LATERAL (
            SELECT COUNT(*)::INT AS q_count, COALESCE(SUM(marks), 0)::NUMERIC AS sum_marks
            FROM public.exam_questions eq
            WHERE eq.exam_id = e.id
        ) qc ON TRUE
        LEFT JOIN LATERAL (
            SELECT s.id, s.status, s.score, s.is_pass, s.submitted_at, s.graded_at
            FROM public.exam_submissions s
            WHERE s.exam_id = e.id AND s.student_id = p_student_id
            ORDER BY s.submitted_at DESC NULLS LAST, s.created_at DESC NULLS LAST
            LIMIT 1
        ) sub ON TRUE
        LEFT JOIN LATERAL (
            SELECT es.id, es.status, es.monitoring_status
            FROM public.exam_sessions es
            WHERE es.exam_id = e.id AND es.student_id = p_student_id
            ORDER BY es.started_at DESC NULLS LAST
            LIMIT 1
        ) sess ON TRUE
        LEFT JOIN LATERAL (
            SELECT m.total_marks_obtained, m.percentage, m.grade, m.result_status
            FROM public.exam_marks_entries m
            WHERE m.exam_id = e.id AND m.student_id = p_student_id
            LIMIT 1
        ) me ON TRUE
        WHERE e.school_id = p_school_id
          AND public.fn_is_student_eligible_for_exam(p_school_id, p_student_id, e.id)
    ),
    classified AS (
        SELECT
            el.*,
            CASE
                WHEN LOWER(COALESCE(el.exam_category, el.paper_type, el.exam_type, 'Unit Test')) = 'offline' THEN 'Unit Test'
                WHEN LOWER(COALESCE(el.exam_category, el.paper_type, el.exam_type, 'Unit Test')) = 'online' THEN 'Term Exam'
                WHEN LOWER(COALESCE(el.exam_category, el.paper_type, el.exam_type, 'Unit Test')) = 'lms_course_quiz' THEN 'LMS Assessment'
                ELSE COALESCE(NULLIF(TRIM(el.exam_category), ''), NULLIF(TRIM(el.paper_type), ''), 'Unit Test')
            END AS display_type,
            ((el.is_exam_over OR el.is_result_published) AND (el.is_submitted OR el.me_score IS NOT NULL)) AS can_view_result,
            ((el.is_exam_over OR el.is_result_published) AND el.is_submitted AND LOWER(COALESCE(el.review_policy, 'after_window_closes')) <> 'restricted') AS can_review,
            (
                NOT el.is_submitted
                AND NOT el.is_exam_over
                AND COALESCE(UPPER(el.session_mon_status), '') <> 'TERMINATED'
                AND (
                    LOWER(COALESCE(el.status, '')) IN ('ongoing', 'in_progress', 'active', 'published')
                    OR (
                        LOWER(COALESCE(el.status, '')) IN ('scheduled', 'ready')
                        AND (el.release_time IS NULL OR NOW() >= el.release_time)
                        AND (el.start_time IS NULL OR NOW() >= el.start_time)
                    )
                )
            ) AS can_take_exam,
            CASE
                WHEN el.is_submitted OR el.is_exam_over THEN 'completed'
                WHEN (
                    LOWER(COALESCE(el.status, '')) IN ('ongoing', 'in_progress', 'active', 'published')
                    OR (
                        LOWER(COALESCE(el.status, '')) IN ('scheduled', 'ready')
                        AND (el.release_time IS NULL OR NOW() >= el.release_time)
                        AND (el.start_time IS NULL OR NOW() >= el.start_time)
                    )
                ) THEN 'ongoing'
                ELSE 'upcoming'
            END AS status_bucket,
            CASE
                WHEN el.is_submitted AND (el.is_exam_over OR el.is_result_published) AND (el.submission_score IS NOT NULL OR el.me_score IS NOT NULL)
                    THEN 'Result Published'
                WHEN el.is_submitted THEN 'Submitted'
                WHEN el.is_exam_over THEN 'Completed'
                WHEN LOWER(COALESCE(el.session_status, '')) = 'active' THEN 'In Progress'
                WHEN LOWER(COALESCE(el.status, '')) IN ('ongoing', 'in_progress', 'active', 'published')
                     OR ((el.release_time IS NULL OR NOW() >= el.release_time) AND (el.start_time IS NULL OR NOW() >= el.start_time))
                    THEN 'Ongoing'
                ELSE 'Scheduled'
            END AS display_status,
            COALESCE(el.me_score, el.submission_score) AS raw_score,
            COALESCE(
                el.me_pct,
                CASE WHEN el.resolved_total_marks > 0 AND COALESCE(el.me_score, el.submission_score) IS NOT NULL
                     THEN ROUND((COALESCE(el.me_score, el.submission_score) / el.resolved_total_marks) * 100.0, 1)
                     ELSE NULL END
            ) AS raw_pct,
            COALESCE(
                el.submission_is_pass,
                CASE WHEN COALESCE(el.me_score, el.submission_score) IS NOT NULL
                     THEN COALESCE(el.me_score, el.submission_score) >= COALESCE(el.passing_marks, 33)
                     ELSE NULL END
            ) AS raw_is_pass
        FROM eligible el
    ),
    filtered AS (
        SELECT *
        FROM classified c
        WHERE (
            v_clean_tab IN ('all', '')
            OR c.status_bucket = v_clean_tab
        )
        AND (
            v_clean_type IN ('', 'All Types', 'All')
            OR LOWER(c.display_type) = LOWER(v_clean_type)
        )
        AND (
            v_clean_status IN ('', 'All Status', 'All')
            OR LOWER(c.display_status) = LOWER(v_clean_status)
            OR LOWER(c.status_bucket) = LOWER(v_clean_status)
            OR (LOWER(v_clean_status) = 'scheduled' AND c.status_bucket = 'upcoming')
        )
        AND (
            v_clean_search = ''
            OR COALESCE(c.title, '') ILIKE '%' || v_clean_search || '%'
            OR c.resolved_subject ILIKE '%' || v_clean_search || '%'
            OR c.display_type ILIKE '%' || v_clean_search || '%'
            OR COALESCE(c.exam_code, '') ILIKE '%' || v_clean_search || '%'
            OR COALESCE(c.term_code, '') ILIKE '%' || v_clean_search || '%'
        )
        AND (p_start_date IS NULL OR COALESCE(c.exam_date, c.start_time::DATE) >= p_start_date)
        AND (p_end_date IS NULL OR COALESCE(c.exam_date, c.start_time::DATE) <= p_end_date)
    ),
    counted AS (
        SELECT COUNT(*)::INT AS cnt FROM filtered
    ),
    paged AS (
        SELECT sub_sorted.*, ROW_NUMBER() OVER () AS rn
        FROM (
            SELECT *
            FROM filtered
            ORDER BY
                CASE WHEN LOWER(COALESCE(p_sort_by, 'date')) = 'title' AND LOWER(COALESCE(p_sort_order, 'desc')) = 'asc' THEN LOWER(COALESCE(title, '')) END ASC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'date')) = 'title' AND LOWER(COALESCE(p_sort_order, 'desc')) <> 'asc' THEN LOWER(COALESCE(title, '')) END DESC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'date')) = 'subject' AND LOWER(COALESCE(p_sort_order, 'desc')) = 'asc' THEN LOWER(resolved_subject) END ASC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'date')) = 'subject' AND LOWER(COALESCE(p_sort_order, 'desc')) <> 'asc' THEN LOWER(resolved_subject) END DESC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'date')) = 'type' AND LOWER(COALESCE(p_sort_order, 'desc')) = 'asc' THEN LOWER(display_type) END ASC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'date')) = 'type' AND LOWER(COALESCE(p_sort_order, 'desc')) <> 'asc' THEN LOWER(display_type) END DESC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'date')) = 'status' AND LOWER(COALESCE(p_sort_order, 'desc')) = 'asc' THEN LOWER(display_status) END ASC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'date')) = 'status' AND LOWER(COALESCE(p_sort_order, 'desc')) <> 'asc' THEN LOWER(display_status) END DESC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'date')) = 'date' AND LOWER(COALESCE(p_sort_order, 'desc')) = 'asc' THEN COALESCE(exam_date, start_time::DATE) END ASC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'date')) = 'date' AND LOWER(COALESCE(p_sort_order, 'desc')) <> 'asc' THEN COALESCE(exam_date, start_time::DATE) END DESC NULLS LAST,
                (CASE WHEN status_bucket = 'ongoing' THEN 0 WHEN status_bucket = 'upcoming' THEN 1 ELSE 2 END) ASC,
                start_time DESC NULLS LAST,
                created_at DESC
            LIMIT v_clean_size OFFSET v_offset
        ) sub_sorted
    )
    SELECT
        (SELECT cnt FROM counted),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'id', p.id,
                    'exam_code', p.exam_code,
                    'title', p.title,
                    'description', p.description,
                    'instructions', p.instructions,
                    'syllabus', p.syllabus,
                    'subject', p.resolved_subject,
                    'subject_name', p.resolved_subject,
                    'subject_icon', p.resolved_icon,
                    'type', p.display_type,
                    'exam_category', p.display_type,
                    'exam_mode', COALESCE(p.exam_mode, p.exam_type, 'online'),
                    'term_code', p.term_code,
                    'academic_session', p.academic_session,
                    'class', CASE WHEN p.target_classes IS NOT NULL AND jsonb_array_length(p.target_classes) > 0
                                  THEN (SELECT string_agg(el, ', ') FROM jsonb_array_elements_text(p.target_classes) el)
                                  ELSE 'All Classes' END,
                    'target_classes', p.target_classes,
                    'applicable_sections', p.applicable_sections,
                    'exam_date', COALESCE(p.exam_date::TEXT, SUBSTRING(p.start_time::TEXT FROM 1 FOR 10)),
                    'date', COALESCE(p.exam_date::TEXT, SUBSTRING(p.start_time::TEXT FROM 1 FOR 10)),
                    'formatted_date', COALESCE(TO_CHAR(COALESCE(p.exam_date, p.start_time::DATE), 'Mon DD, YYYY'), '-'),
                    'start_time', p.start_time,
                    'end_time', p.end_time,
                    'release_time', p.release_time,
                    'time', COALESCE(TO_CHAR(p.start_time AT TIME ZONE 'UTC', 'HH12:MI AM'), '09:00 AM'),
                    'duration_minutes', COALESCE(p.duration_minutes, 60),
                    'total_marks', p.resolved_total_marks,
                    'passing_marks', COALESCE(p.passing_marks, 33),
                    'questions_count', p.resolved_q_count,
                    'venue', COALESCE(p.venue, 'Online Portal'),
                    'counts_toward_result', COALESCE(p.counts_toward_result, TRUE),
                    'xp_reward', COALESCE(p.xp_reward, 0),
                    'negative_marking', COALESCE(p.negative_marking, FALSE),
                    'camera_required', COALESCE(p.camera_required, FALSE),
                    'mic_required', COALESCE(p.mic_required, FALSE),
                    'has_passcode', (p.passcode IS NOT NULL AND TRIM(p.passcode) <> '')
                ) || jsonb_build_object(
                    'status', p.display_status,
                    'raw_status', p.status,
                    'status_bucket', p.status_bucket,
                    'is_exam_over', p.is_exam_over,
                    'is_submitted', p.is_submitted,
                    'is_result_published', p.is_result_published,
                    'can_take_exam', p.can_take_exam,
                    'can_view_result', p.can_view_result,
                    'can_review', p.can_review,
                    'submission_status', CASE
                        WHEN p.can_view_result THEN COALESCE(p.submission_status, 'graded')
                        WHEN p.is_submitted THEN 'submitted'
                        ELSE NULL
                    END,
                    'obtained_score', CASE WHEN p.can_view_result THEN p.raw_score ELSE NULL END,
                    'percentage', CASE WHEN p.can_view_result THEN p.raw_pct ELSE NULL END,
                    'grade', CASE WHEN p.can_view_result THEN p.me_grade ELSE NULL END,
                    'is_pass', CASE WHEN p.can_view_result THEN p.raw_is_pass ELSE NULL END,
                    'submitted_at', p.submitted_at,
                    'session_status', p.session_status,
                    'has_session', (p.session_id IS NOT NULL),
                    'results_published_at', p.results_published_at
                ) ORDER BY p.rn
            ), '[]'::jsonb
        )
    INTO v_filtered_total, v_exams
    FROM paged p;

    v_filtered_total := COALESCE(v_filtered_total, 0);
    IF v_filtered_total > 0 THEN
        v_total_pages := CEIL(v_filtered_total::NUMERIC / v_clean_size);
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'exams', v_exams,
        'total_count', v_filtered_total,
        'page', v_clean_page,
        'page_size', v_clean_size,
        'total_pages', v_total_pages,
        'tab_counts', jsonb_build_object(
            'all', v_total_exams,
            'upcoming', v_upcoming_cnt,
            'ongoing', v_ongoing_cnt,
            'completed', v_completed_cnt
        ),
        'kpis', jsonb_build_object(
            'total_exams', v_total_exams,
            'total_students_appeared', v_attempted_cnt,
            'average_score', v_avg_score,
            'pass_percentage', v_pass_pct,
            'total_exams_change', 'Assigned',
            'total_students_appeared_change', 'Attempted',
            'average_score_change', 'Published',
            'pass_percentage_change', 'Qualified'
        ),
        'calendar_dates', v_calendar_dates,
        'types', v_types
    );
END;
$$;

COMMIT;
