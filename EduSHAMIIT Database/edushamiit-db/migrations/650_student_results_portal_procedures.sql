-- ============================================================================
-- Migration 650: Unified Student Results & Academic Performance Portal
-- ============================================================================
-- Integrates Admin Results & Assessment (ra_student_results, ra_assessments,
-- ra_student_marks, ra_revaluation_requests, ra_remedial_assignments),
-- Examinations (exam_submissions, exam_marks_entries, exams), Work Assignments
-- (work_items), and Homework (homework, homework_submissions) into one
-- comprehensive stored procedure backed portal for Students.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_get_student_academic_results_portal(
    p_school_id UUID,
    p_student_id UUID,
    p_academic_year TEXT DEFAULT 'ALL',
    p_term_code TEXT DEFAULT 'ALL',
    p_source_filter TEXT DEFAULT 'ALL',
    p_subject_name TEXT DEFAULT '',
    p_search TEXT DEFAULT '',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_profile RECORD;
    v_fy TEXT;
    v_term TEXT;
    v_src TEXT;
    v_sub_filter TEXT;
    v_search TEXT;
    v_page INT;
    v_size INT;
    v_offset INT;

    -- Overall Summary
    v_exam_cnt INT := 0;
    v_exam_obt NUMERIC := 0;
    v_exam_max NUMERIC := 0;
    v_exam_avg NUMERIC := 0;

    v_hw_cnt INT := 0;
    v_hw_obt NUMERIC := 0;
    v_hw_max NUMERIC := 0;
    v_hw_avg NUMERIC := 0;

    v_prac_cnt INT := 0;
    v_prac_obt NUMERIC := 0;
    v_prac_max NUMERIC := 0;
    v_prac_avg NUMERIC := 0;

    v_combined_avg NUMERIC := 0;
    v_grade_obj JSONB;
    v_overall_grade TEXT := 'N/A';
    v_overall_gpa NUMERIC := 0;
    v_pass_cnt INT := 0;
    v_distinction_cnt INT := 0;
    v_total_graded INT := 0;
    v_pass_rate NUMERIC := 0;
    v_pending_assignments INT := 0;
    v_awaiting_exam_results INT := 0;
    v_xp_earned INT := 0;
    v_best_rank INT;

    -- Collections
    v_published_results JSONB := '[]'::JSONB;
    v_subject_wise JSONB := '[]'::JSONB;
    v_term_trend JSONB := '[]'::JSONB;
    v_category_breakdown JSONB := '[]'::JSONB;
    v_grade_distribution JSONB := '[]'::JSONB;
    v_items JSONB := '[]'::JSONB;
    v_revaluations JSONB := '[]'::JSONB;
    v_remedial JSONB := '[]'::JSONB;
    v_available_years JSONB := '[]'::JSONB;
    v_available_terms JSONB := '[]'::JSONB;
    v_available_subjects JSONB := '[]'::JSONB;
    v_strongest_subject JSONB;
    v_focus_subject JSONB;
    v_total_filtered INT := 0;
    v_total_pages INT := 1;
BEGIN
    v_page := GREATEST(COALESCE(p_page, 1), 1);
    v_size := GREATEST(LEAST(COALESCE(p_page_size, 20), 100), 5);
    v_offset := (v_page - 1) * v_size;

    v_fy := UPPER(TRIM(COALESCE(NULLIF(p_academic_year, ''), 'ALL')));
    IF v_fy <> 'ALL' THEN
        v_fy := COALESCE(public.fn_ra_normalize_fy(v_fy), v_fy);
    END IF;
    v_term := UPPER(TRIM(COALESCE(NULLIF(p_term_code, ''), 'ALL')));
    v_src := UPPER(TRIM(COALESCE(NULLIF(p_source_filter, ''), 'ALL')));
    v_sub_filter := LOWER(TRIM(COALESCE(p_subject_name, '')));
    v_search := LOWER(TRIM(COALESCE(p_search, '')));

    -- 1. Student Profile & Active Class Assignment
    SELECT
        p.id,
        COALESCE(NULLIF(TRIM(p.full_name), ''), p.email, 'Student') AS full_name,
        p.email,
        p.admission_number,
        p.avatar_url,
        sca.class_id,
        COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
        sca.section_id,
        COALESCE(asec.name, '') AS section_name,
        COALESCE(sca.roll_number::TEXT, p.roll_number::TEXT, '') AS roll_number
    INTO v_profile
    FROM public.profiles p
    LEFT JOIN public.student_class_assignments sca
        ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
    LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
    LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id
    WHERE p.id = p_student_id AND p.school_id = p_school_id
    LIMIT 1;

    IF v_profile.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Student profile not found');
    END IF;

    -- 2. Materialize All Unified Graded Items for This Student Into Temp Table
    CREATE TEMP TABLE IF NOT EXISTS _tmp_stu_grade_items (
        item_id UUID,
        exam_id UUID,
        work_item_id UUID,
        assessment_id UUID,
        category_group TEXT,       -- EXAM, HOMEWORK, PRACTICAL_PROJECT, ASSESSMENT
        assessment_source TEXT,    -- RA_EXAM, RA_WORK, RA_DIRECT, ONLINE_EXAM, OFFLINE_EXAM, HOMEWORK, LEGACY_RESULT
        type_label TEXT,
        title TEXT,
        subject_name TEXT,
        academic_year TEXT,
        term_code TEXT,
        eval_date TIMESTAMPTZ,
        theory_marks NUMERIC,
        practical_marks NUMERIC,
        internal_marks NUMERIC,
        grace_marks NUMERIC,
        obtained_marks NUMERIC,
        max_marks NUMERIC,
        percentage NUMERIC,
        grade TEXT,
        grade_point NUMERIC,
        is_pass BOOLEAN,
        class_rank INT,
        remarks TEXT,
        attendance_status TEXT,
        counts_toward_result BOOLEAN,
        xp_reward INT,
        can_review_exam BOOLEAN
    ) ON COMMIT DROP;
    TRUNCATE _tmp_stu_grade_items;

    -- Source A: Results & Assessment Module (ra_assessments + ra_student_marks)
    INSERT INTO _tmp_stu_grade_items
    SELECT
        sm.id,
        a.exam_id,
        a.work_item_id,
        a.id,
        CASE
            WHEN UPPER(COALESCE(a.assessment_type_code, '')) IN ('PRACTICAL', 'PROJECT', 'ORAL_VIVA') THEN 'PRACTICAL_PROJECT'
            WHEN a.assessment_source = 'WORK_ASSIGNMENT'
                 OR UPPER(COALESCE(a.assessment_type_code, '')) IN ('ASSIGNMENT', 'CLASSWORK', 'HOMEWORK') THEN 'HOMEWORK'
            WHEN a.assessment_source = 'EXAM' THEN 'EXAM'
            ELSE 'ASSESSMENT'
        END,
        CASE
            WHEN a.assessment_source = 'EXAM' THEN 'RA_EXAM'
            WHEN a.assessment_source = 'WORK_ASSIGNMENT' THEN 'RA_WORK'
            ELSE 'RA_DIRECT'
        END,
        COALESCE(tc.type_name, INITCAP(REPLACE(COALESCE(a.assessment_type_code, 'Assessment'), '_', ' '))),
        a.title,
        COALESCE(NULLIF(TRIM(a.subject_name), ''), 'General'),
        COALESCE(public.fn_ra_normalize_fy(a.academic_year), '2026-27'),
        COALESCE(NULLIF(TRIM(a.term_code), ''), 'TERM_1'),
        COALESCE(sm.evaluated_at, a.assessment_date::TIMESTAMPTZ, sm.updated_at, a.created_at),
        COALESCE(sm.theory_marks, 0),
        COALESCE(sm.practical_marks, 0),
        COALESCE(sm.internal_marks, 0),
        COALESCE(sm.grace_marks, 0),
        COALESCE(sm.final_marks, sm.obtained_marks, 0),
        GREATEST(COALESCE(sm.max_marks, a.max_marks, 100), 1),
        COALESCE(
            sm.percentage,
            ROUND((COALESCE(sm.final_marks, sm.obtained_marks, 0) / GREATEST(COALESCE(sm.max_marks, a.max_marks, 100), 1)) * 100.0, 1)
        ),
        COALESCE(
            NULLIF(TRIM(sm.grade), ''),
            public.fn_ra_resolve_grade(
                p_school_id,
                COALESCE(sm.percentage, ROUND((COALESCE(sm.final_marks, sm.obtained_marks, 0) / GREATEST(COALESCE(sm.max_marks, a.max_marks, 100), 1)) * 100.0, 1)),
                NULL
            ) ->> 'grade',
            'N/A'
        ),
        COALESCE(
            sm.grade_point,
            (public.fn_ra_resolve_grade(
                p_school_id,
                COALESCE(sm.percentage, ROUND((COALESCE(sm.final_marks, sm.obtained_marks, 0) / GREATEST(COALESCE(sm.max_marks, a.max_marks, 100), 1)) * 100.0, 1)),
                NULL
            ) ->> 'grade_point')::NUMERIC,
            0
        ),
        (
            COALESCE(sm.final_marks, sm.obtained_marks, 0) >= COALESCE(a.passing_marks, 0.4 * GREATEST(COALESCE(sm.max_marks, a.max_marks, 100), 1))
            AND COALESCE(sm.attendance_status, 'PRESENT') NOT IN ('ABSENT', 'MALPRACTICE')
        ),
        es.class_rank,
        COALESCE(sm.remarks, ''),
        COALESCE(sm.attendance_status, 'PRESENT'),
        COALESCE(a.counts_toward_result, TRUE),
        COALESCE(a.xp_reward, 0),
        (a.exam_id IS NOT NULL)
    FROM public.ra_student_marks sm
    JOIN public.ra_assessments a ON a.id = sm.assessment_id
    LEFT JOIN public.ra_assessment_type_configs tc
        ON tc.school_id = a.school_id AND tc.type_code = a.assessment_type_code
    LEFT JOIN public.exams ex ON ex.id = a.exam_id
    LEFT JOIN public.exam_submissions es ON es.exam_id = a.exam_id AND es.student_id = p_student_id
    WHERE sm.school_id = p_school_id
      AND sm.student_id = p_student_id
      AND a.is_archived = FALSE
      AND sm.evaluation_status IN ('EVALUATED', 'SUBMITTED', 'MODERATION_CONFIRMED', 'LOCKED')
      AND (COALESCE(sm.final_marks, sm.obtained_marks) IS NOT NULL OR sm.attendance_status = 'ABSENT')
      AND (
          a.exam_id IS NULL
          OR ex.results_published_at IS NOT NULL
          OR COALESCE(ex.is_published, FALSE) = TRUE
          OR LOWER(COALESCE(ex.status, '')) IN ('completed', 'published')
          OR (ex.end_time IS NOT NULL AND ex.end_time <= NOW())
          OR sm.evaluation_status IN ('MODERATION_CONFIRMED', 'LOCKED')
          OR EXISTS (
              SELECT 1 FROM public.ra_student_results rsr
              WHERE rsr.school_id = p_school_id AND rsr.student_id = p_student_id AND rsr.is_published = TRUE
          )
      );

    -- Source B: Online Exam Submissions (not already covered by Source A via exam_id)
    INSERT INTO _tmp_stu_grade_items
    SELECT
        es.id,
        e.id,
        NULL::UUID,
        NULL::UUID,
        CASE
            WHEN LOWER(COALESCE(e.exam_category, e.exam_type, '')) LIKE '%practical%' THEN 'PRACTICAL_PROJECT'
            WHEN LOWER(COALESCE(e.exam_category, e.exam_type, '')) LIKE '%project%' THEN 'PRACTICAL_PROJECT'
            ELSE 'EXAM'
        END,
        'ONLINE_EXAM',
        COALESCE(NULLIF(TRIM(e.exam_category), ''), NULLIF(TRIM(e.exam_type), ''), 'Online Exam'),
        e.title,
        COALESCE(NULLIF(TRIM(e.subject_name), ''), sub.name, 'General'),
        COALESCE(public.fn_ra_normalize_fy(e.academic_session), '2026-27'),
        COALESCE(NULLIF(TRIM(e.term_code), ''), 'TERM_1'),
        COALESCE(e.results_published_at, es.graded_at, es.submitted_at, e.exam_date::TIMESTAMPTZ, e.created_at),
        COALESCE(es.score, 0),
        0,
        0,
        0,
        COALESCE(es.score, 0),
        GREATEST(COALESCE(e.total_marks, 100), 1),
        ROUND((COALESCE(es.score, 0) / GREATEST(COALESCE(e.total_marks, 100), 1)) * 100.0, 1),
        COALESCE(
            NULLIF(TRIM(es.grade_letter), ''),
            public.fn_ra_resolve_grade(
                p_school_id,
                ROUND((COALESCE(es.score, 0) / GREATEST(COALESCE(e.total_marks, 100), 1)) * 100.0, 1),
                NULL
            ) ->> 'grade',
            'N/A'
        ),
        COALESCE(
            (public.fn_ra_resolve_grade(
                p_school_id,
                ROUND((COALESCE(es.score, 0) / GREATEST(COALESCE(e.total_marks, 100), 1)) * 100.0, 1),
                NULL
            ) ->> 'grade_point')::NUMERIC,
            0
        ),
        COALESCE(es.is_pass, COALESCE(es.score, 0) >= COALESCE(e.passing_marks, 0.33 * GREATEST(COALESCE(e.total_marks, 100), 1))),
        es.class_rank,
        COALESCE(es.remarks, CASE WHEN COALESCE(es.is_pass, TRUE) THEN 'Passed' ELSE 'Needs Improvement' END),
        'PRESENT',
        COALESCE(e.counts_toward_result, TRUE),
        COALESCE(e.xp_reward, 0),
        TRUE
    FROM public.exam_submissions es
    JOIN public.exams e ON e.id = es.exam_id
    LEFT JOIN public.subjects sub ON sub.id = e.subject_id
    WHERE es.student_id = p_student_id
      AND e.school_id = p_school_id
      AND es.score IS NOT NULL
      AND (
          e.results_published_at IS NOT NULL
          OR COALESCE(e.is_published, FALSE) = TRUE
          OR LOWER(COALESCE(e.status, '')) IN ('completed', 'published')
          OR (e.end_time IS NOT NULL AND e.end_time <= NOW())
      )
      AND NOT EXISTS (
          SELECT 1 FROM _tmp_stu_grade_items g WHERE g.exam_id = e.id
      );

    -- Source C: Exam Marks Entries (offline/manual evaluation not yet in Source A or B)
    INSERT INTO _tmp_stu_grade_items
    SELECT
        me.id,
        e.id,
        NULL::UUID,
        NULL::UUID,
        CASE
            WHEN LOWER(COALESCE(e.exam_category, e.exam_type, '')) LIKE '%practical%' THEN 'PRACTICAL_PROJECT'
            ELSE 'EXAM'
        END,
        'OFFLINE_EXAM',
        COALESCE(NULLIF(TRIM(e.exam_category), ''), NULLIF(TRIM(e.exam_type), ''), 'Written Exam'),
        e.title,
        COALESCE(NULLIF(TRIM(e.subject_name), ''), sub.name, 'General'),
        COALESCE(public.fn_ra_normalize_fy(e.academic_session), '2026-27'),
        COALESCE(NULLIF(TRIM(e.term_code), ''), 'TERM_1'),
        COALESCE(e.results_published_at, me.updated_at, e.exam_date::TIMESTAMPTZ, me.created_at),
        COALESCE(me.theory_marks, me.total_marks_obtained, 0),
        COALESCE(me.practical_marks, 0),
        COALESCE(me.internal_marks, 0),
        0,
        COALESCE(me.total_marks_obtained, 0),
        GREATEST(COALESCE(me.max_marks, e.total_marks, 100), 1),
        COALESCE(
            me.percentage,
            ROUND((COALESCE(me.total_marks_obtained, 0) / GREATEST(COALESCE(me.max_marks, e.total_marks, 100), 1)) * 100.0, 1)
        ),
        COALESCE(
            NULLIF(TRIM(me.grade), ''),
            public.fn_ra_resolve_grade(
                p_school_id,
                COALESCE(me.percentage, ROUND((COALESCE(me.total_marks_obtained, 0) / GREATEST(COALESCE(me.max_marks, e.total_marks, 100), 1)) * 100.0, 1)),
                NULL
            ) ->> 'grade',
            'N/A'
        ),
        COALESCE(
            (public.fn_ra_resolve_grade(
                p_school_id,
                COALESCE(me.percentage, ROUND((COALESCE(me.total_marks_obtained, 0) / GREATEST(COALESCE(me.max_marks, e.total_marks, 100), 1)) * 100.0, 1)),
                NULL
            ) ->> 'grade_point')::NUMERIC,
            0
        ),
        (LOWER(COALESCE(me.result_status, 'pass')) <> 'fail' AND LOWER(COALESCE(me.attendance_status, 'present')) <> 'absent'),
        NULL::INT,
        COALESCE(me.remarks, me.result_status, ''),
        UPPER(COALESCE(me.attendance_status, 'PRESENT')),
        COALESCE(e.counts_toward_result, TRUE),
        COALESCE(e.xp_reward, 0),
        TRUE
    FROM public.exam_marks_entries me
    JOIN public.exams e ON e.id = me.exam_id
    LEFT JOIN public.subjects sub ON sub.id = e.subject_id
    WHERE me.school_id = p_school_id
      AND me.student_id = p_student_id
      AND me.total_marks_obtained IS NOT NULL
      AND (
          e.results_published_at IS NOT NULL
          OR COALESCE(e.is_published, FALSE) = TRUE
          OR LOWER(COALESCE(e.status, '')) IN ('completed', 'published')
      )
      AND NOT EXISTS (
          SELECT 1 FROM _tmp_stu_grade_items g WHERE g.exam_id = e.id
      );

    -- Source D: Graded Homework Submissions (public.homework + homework_submissions)
    INSERT INTO _tmp_stu_grade_items
    SELECT
        hs.id,
        NULL::UUID,
        NULL::UUID,
        NULL::UUID,
        'HOMEWORK',
        'HOMEWORK',
        'Homework',
        hw.title,
        COALESCE(sub.name, asub.name, 'General'),
        (
            CASE
                WHEN EXTRACT(MONTH FROM COALESCE(hs.graded_at, hs.submitted_at, hw.created_at))::INT >= 4 THEN
                    EXTRACT(YEAR FROM COALESCE(hs.graded_at, hs.submitted_at, hw.created_at))::INT::TEXT || '-' || RIGHT((EXTRACT(YEAR FROM COALESCE(hs.graded_at, hs.submitted_at, hw.created_at))::INT + 1)::TEXT, 2)
                ELSE
                    (EXTRACT(YEAR FROM COALESCE(hs.graded_at, hs.submitted_at, hw.created_at))::INT - 1)::TEXT || '-' || RIGHT(EXTRACT(YEAR FROM COALESCE(hs.graded_at, hs.submitted_at, hw.created_at))::INT::TEXT, 2)
            END
        ),
        'TERM_1',
        COALESCE(hs.graded_at, hs.submitted_at, hw.due_date::TIMESTAMPTZ, hw.created_at),
        0,
        0,
        COALESCE(hs.marks, 0),
        0,
        COALESCE(hs.marks, 0),
        GREATEST(COALESCE(hw.max_marks, 25), 1),
        ROUND((COALESCE(hs.marks, 0) / GREATEST(COALESCE(hw.max_marks, 25), 1)) * 100.0, 1),
        COALESCE(
            NULLIF(TRIM(hs.grade), ''),
            public.fn_ra_resolve_grade(
                p_school_id,
                ROUND((COALESCE(hs.marks, 0) / GREATEST(COALESCE(hw.max_marks, 25), 1)) * 100.0, 1),
                NULL
            ) ->> 'grade',
            'N/A'
        ),
        COALESCE(
            (public.fn_ra_resolve_grade(
                p_school_id,
                ROUND((COALESCE(hs.marks, 0) / GREATEST(COALESCE(hw.max_marks, 25), 1)) * 100.0, 1),
                NULL
            ) ->> 'grade_point')::NUMERIC,
            0
        ),
        (ROUND((COALESCE(hs.marks, 0) / GREATEST(COALESCE(hw.max_marks, 25), 1)) * 100.0, 1) >= 40.0),
        NULL::INT,
        COALESCE(hs.teacher_remarks, ''),
        'PRESENT',
        TRUE,
        50,
        FALSE
    FROM public.homework_submissions hs
    JOIN public.homework hw ON hw.id = hs.homework_id
    LEFT JOIN public.subjects sub ON sub.id = hw.subject_id
    LEFT JOIN public.academic_subjects asub ON asub.id = hw.subject_id
    WHERE hs.student_id = p_student_id
      AND COALESCE(hs.school_id, hw.school_id) = p_school_id
      AND (hs.status = 'graded' OR hs.marks IS NOT NULL);

    -- Source E: Legacy results table fallback
    INSERT INTO _tmp_stu_grade_items
    SELECT
        r.id,
        NULL::UUID,
        NULL::UUID,
        NULL::UUID,
        'EXAM',
        'LEGACY_RESULT',
        COALESCE(NULLIF(TRIM(r.exam_type), ''), 'Exam'),
        COALESCE(NULLIF(TRIM(r.exam_type), ''), 'Examination'),
        COALESCE(sub.name, asub.name, 'General'),
        (
            CASE
                WHEN EXTRACT(MONTH FROM COALESCE(r.published_at, r.created_at))::INT >= 4 THEN
                    EXTRACT(YEAR FROM COALESCE(r.published_at, r.created_at))::INT::TEXT || '-' || RIGHT((EXTRACT(YEAR FROM COALESCE(r.published_at, r.created_at))::INT + 1)::TEXT, 2)
                ELSE
                    (EXTRACT(YEAR FROM COALESCE(r.published_at, r.created_at))::INT - 1)::TEXT || '-' || RIGHT(EXTRACT(YEAR FROM COALESCE(r.published_at, r.created_at))::INT::TEXT, 2)
            END
        ),
        'TERM_1',
        COALESCE(r.published_at, r.created_at),
        COALESCE(r.marks_obtained, 0),
        0,
        0,
        0,
        COALESCE(r.marks_obtained, 0),
        GREATEST(COALESCE(r.total_marks, 100), 1),
        ROUND((COALESCE(r.marks_obtained, 0) / GREATEST(COALESCE(r.total_marks, 100), 1)) * 100.0, 1),
        COALESCE(
            NULLIF(TRIM(r.grade), ''),
            public.fn_ra_resolve_grade(
                p_school_id,
                ROUND((COALESCE(r.marks_obtained, 0) / GREATEST(COALESCE(r.total_marks, 100), 1)) * 100.0, 1),
                NULL
            ) ->> 'grade',
            'N/A'
        ),
        COALESCE(
            (public.fn_ra_resolve_grade(
                p_school_id,
                ROUND((COALESCE(r.marks_obtained, 0) / GREATEST(COALESCE(r.total_marks, 100), 1)) * 100.0, 1),
                NULL
            ) ->> 'grade_point')::NUMERIC,
            0
        ),
        (ROUND((COALESCE(r.marks_obtained, 0) / GREATEST(COALESCE(r.total_marks, 100), 1)) * 100.0, 1) >= 40.0),
        NULL::INT,
        COALESCE(r.remarks, ''),
        'PRESENT',
        TRUE,
        0,
        FALSE
    FROM public.results r
    LEFT JOIN public.subjects sub ON sub.id = r.subject_id
    LEFT JOIN public.academic_subjects asub ON asub.id = r.subject_id
    WHERE r.school_id = p_school_id
      AND r.student_id = p_student_id
      AND NOT EXISTS (
          SELECT 1 FROM _tmp_stu_grade_items g
          WHERE LOWER(g.title) = LOWER(COALESCE(r.exam_type, ''))
            AND LOWER(g.subject_name) = LOWER(COALESCE(sub.name, asub.name, ''))
      );

    -- 3. Available Filter Values Across All Graded Items + Published Results
    SELECT COALESCE(jsonb_agg(yr ORDER BY yr DESC), '["2026-27"]'::JSONB)
    INTO v_available_years
    FROM (
        SELECT DISTINCT academic_year AS yr FROM _tmp_stu_grade_items
        UNION
        SELECT DISTINCT academic_year AS yr FROM public.ra_student_results
        WHERE school_id = p_school_id AND student_id = p_student_id AND is_published = TRUE
    ) yrs
    WHERE yr IS NOT NULL AND yr <> '';

    SELECT COALESCE(jsonb_agg(tm ORDER BY tm), '[]'::JSONB)
    INTO v_available_terms
    FROM (
        SELECT DISTINCT term_code AS tm FROM _tmp_stu_grade_items
        UNION
        SELECT DISTINCT term_code AS tm FROM public.ra_student_results
        WHERE school_id = p_school_id AND student_id = p_student_id AND is_published = TRUE
    ) tms
    WHERE tm IS NOT NULL AND tm <> '';

    SELECT COALESCE(jsonb_agg(sub_name ORDER BY sub_name), '[]'::JSONB)
    INTO v_available_subjects
    FROM (
        SELECT DISTINCT subject_name AS sub_name FROM _tmp_stu_grade_items
    ) subs
    WHERE sub_name IS NOT NULL AND sub_name <> '';

    -- 4. Scoped Metrics Calculation (respecting Academic Year & Term filters)
    WITH scoped AS (
        SELECT * FROM _tmp_stu_grade_items g
        WHERE (v_fy = 'ALL' OR g.academic_year = v_fy)
          AND (v_term = 'ALL' OR UPPER(COALESCE(g.term_code, '')) = v_term)
    )
    SELECT
        COUNT(*)::INT,
        COUNT(*) FILTER (WHERE is_pass)::INT,
        COUNT(*) FILTER (WHERE percentage >= 75.0)::INT,
        COUNT(*) FILTER (WHERE category_group IN ('EXAM', 'ASSESSMENT'))::INT,
        COALESCE(SUM(obtained_marks) FILTER (WHERE category_group IN ('EXAM', 'ASSESSMENT')), 0),
        COALESCE(SUM(max_marks) FILTER (WHERE category_group IN ('EXAM', 'ASSESSMENT')), 0),
        COUNT(*) FILTER (WHERE category_group = 'HOMEWORK')::INT,
        COALESCE(SUM(obtained_marks) FILTER (WHERE category_group = 'HOMEWORK'), 0),
        COALESCE(SUM(max_marks) FILTER (WHERE category_group = 'HOMEWORK'), 0),
        COUNT(*) FILTER (WHERE category_group = 'PRACTICAL_PROJECT')::INT,
        COALESCE(SUM(obtained_marks) FILTER (WHERE category_group = 'PRACTICAL_PROJECT'), 0),
        COALESCE(SUM(max_marks) FILTER (WHERE category_group = 'PRACTICAL_PROJECT'), 0),
        MIN(class_rank) FILTER (WHERE class_rank IS NOT NULL AND class_rank > 0)
    INTO
        v_total_graded, v_pass_cnt, v_distinction_cnt,
        v_exam_cnt, v_exam_obt, v_exam_max,
        v_hw_cnt, v_hw_obt, v_hw_max,
        v_prac_cnt, v_prac_obt, v_prac_max,
        v_best_rank
    FROM scoped;

    IF v_exam_max > 0 THEN
        v_exam_avg := ROUND((v_exam_obt / v_exam_max) * 100.0, 1);
    END IF;
    IF v_hw_max > 0 THEN
        v_hw_avg := ROUND((v_hw_obt / v_hw_max) * 100.0, 1);
    END IF;
    IF v_prac_max > 0 THEN
        v_prac_avg := ROUND((v_prac_obt / v_prac_max) * 100.0, 1);
    END IF;

    -- Weighted composite percentage (matching RA weights or proportional when partial)
    IF (v_exam_max + v_hw_max + v_prac_max) > 0 THEN
        SELECT ROUND(
            (
                (CASE WHEN v_exam_max > 0 THEN v_exam_avg * 0.60 ELSE 0 END) +
                (CASE WHEN v_hw_max > 0 THEN v_hw_avg * 0.25 ELSE 0 END) +
                (CASE WHEN v_prac_max > 0 THEN v_prac_avg * 0.15 ELSE 0 END)
            ) /
            NULLIF(
                (CASE WHEN v_exam_max > 0 THEN 0.60 ELSE 0 END) +
                (CASE WHEN v_hw_max > 0 THEN 0.25 ELSE 0 END) +
                (CASE WHEN v_prac_max > 0 THEN 0.15 ELSE 0 END),
                0
            ),
            1
        ) INTO v_combined_avg;
    END IF;

    IF v_total_graded > 0 THEN
        v_pass_rate := ROUND((v_pass_cnt::NUMERIC / v_total_graded::NUMERIC) * 100.0, 1);
        v_grade_obj := public.fn_ra_resolve_grade(p_school_id, v_combined_avg, NULL);
        v_overall_grade := COALESCE(v_grade_obj ->> 'grade', 'N/A');
        v_overall_gpa := COALESCE((v_grade_obj ->> 'grade_point')::NUMERIC, 0);
    END IF;

    -- XP earned + Pending homework/work assignments + Awaiting submitted exams
    SELECT COALESCE(SUM(amount), 0)::INT
    INTO v_xp_earned
    FROM public.xp_transactions
    WHERE school_id = p_school_id AND student_id = p_student_id AND amount > 0;

    SELECT COUNT(*)::INT
    INTO v_pending_assignments
    FROM public.homework hw
    WHERE hw.school_id = p_school_id
      AND hw.status = 'active'
      AND (v_profile.class_name = '' OR hw.class IS NULL OR LOWER(hw.class) = LOWER(v_profile.class_name))
      AND NOT EXISTS (
          SELECT 1 FROM public.homework_submissions hs
          WHERE hs.homework_id = hw.id AND hs.student_id = p_student_id AND (hs.status = 'graded' OR hs.marks IS NOT NULL)
      );

    SELECT COUNT(*)::INT
    INTO v_awaiting_exam_results
    FROM public.exam_submissions es
    JOIN public.exams e ON e.id = es.exam_id
    WHERE es.student_id = p_student_id
      AND e.school_id = p_school_id
      AND e.results_published_at IS NULL
      AND COALESCE(e.is_published, FALSE) = FALSE
      AND LOWER(COALESCE(e.status, '')) NOT IN ('completed', 'published');

    -- 5. Subject-Wise Matrix Across Exams, Homework & Practicals
    WITH sub_rows AS (
        SELECT
            g.subject_name,
            COUNT(*)::INT AS items_count,
            ROUND(SUM(g.obtained_marks), 2) AS tot_obt,
            ROUND(SUM(g.max_marks), 2) AS tot_max,
            ROUND((SUM(g.obtained_marks) / NULLIF(SUM(g.max_marks), 0)) * 100.0, 1) AS overall_pct,
            COUNT(*) FILTER (WHERE g.category_group IN ('EXAM', 'ASSESSMENT'))::INT AS exam_cnt,
            ROUND((SUM(g.obtained_marks) FILTER (WHERE g.category_group IN ('EXAM', 'ASSESSMENT')) / NULLIF(SUM(g.max_marks) FILTER (WHERE g.category_group IN ('EXAM', 'ASSESSMENT')), 0)) * 100.0, 1) AS exam_pct,
            COUNT(*) FILTER (WHERE g.category_group = 'HOMEWORK')::INT AS hw_cnt,
            ROUND((SUM(g.obtained_marks) FILTER (WHERE g.category_group = 'HOMEWORK') / NULLIF(SUM(g.max_marks) FILTER (WHERE g.category_group = 'HOMEWORK'), 0)) * 100.0, 1) AS hw_pct,
            COUNT(*) FILTER (WHERE g.category_group = 'PRACTICAL_PROJECT')::INT AS prac_cnt,
            ROUND((SUM(g.obtained_marks) FILTER (WHERE g.category_group = 'PRACTICAL_PROJECT') / NULLIF(SUM(g.max_marks) FILTER (WHERE g.category_group = 'PRACTICAL_PROJECT'), 0)) * 100.0, 1) AS prac_pct,
            MAX(g.percentage) AS highest_pct,
            MIN(g.percentage) AS lowest_pct
        FROM _tmp_stu_grade_items g
        WHERE (v_fy = 'ALL' OR g.academic_year = v_fy)
          AND (v_term = 'ALL' OR UPPER(COALESCE(g.term_code, '')) = v_term)
        GROUP BY g.subject_name
    )
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'subject_name', sr.subject_name,
                'items_count', sr.items_count,
                'obtained_marks', sr.tot_obt,
                'max_marks', sr.tot_max,
                'percentage', COALESCE(sr.overall_pct, 0),
                'exam_count', sr.exam_cnt,
                'exam_pct', sr.exam_pct,
                'hw_count', sr.hw_cnt,
                'hw_pct', sr.hw_pct,
                'practical_count', sr.prac_cnt,
                'practical_pct', sr.prac_pct,
                'highest_pct', sr.highest_pct,
                'lowest_pct', sr.lowest_pct,
                'grade', COALESCE(public.fn_ra_resolve_grade(p_school_id, COALESCE(sr.overall_pct, 0), NULL) ->> 'grade', 'N/A'),
                'grade_point', COALESCE((public.fn_ra_resolve_grade(p_school_id, COALESCE(sr.overall_pct, 0), NULL) ->> 'grade_point')::NUMERIC, 0),
                'status', CASE
                    WHEN COALESCE(sr.overall_pct, 0) >= 75.0 THEN 'DISTINCTION'
                    WHEN COALESCE(sr.overall_pct, 0) >= 40.0 THEN 'PASS'
                    ELSE 'NEEDS_FOCUS'
                END
            ) ORDER BY COALESCE(sr.overall_pct, 0) DESC, sr.subject_name ASC
        ),
        '[]'::JSONB
    )
    INTO v_subject_wise
    FROM sub_rows sr;

    IF jsonb_array_length(v_subject_wise) > 0 THEN
        v_strongest_subject := v_subject_wise -> 0;
        v_focus_subject := v_subject_wise -> (jsonb_array_length(v_subject_wise) - 1);
    END IF;

    -- 6. Term Progression & Category Breakdown
    WITH t_agg AS (
        SELECT
            COALESCE(g.term_code, 'TERM_1') AS term_code,
            COUNT(*)::INT AS cnt,
            ROUND(SUM(g.obtained_marks), 1) AS obt,
            ROUND(SUM(g.max_marks), 1) AS mx,
            ROUND((SUM(g.obtained_marks) / NULLIF(SUM(g.max_marks), 0)) * 100.0, 1) AS pct
        FROM _tmp_stu_grade_items g
        WHERE (v_fy = 'ALL' OR g.academic_year = v_fy)
        GROUP BY COALESCE(g.term_code, 'TERM_1')
    )
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'term_code', t.term_code,
                'label', REPLACE(t.term_code, '_', ' '),
                'count', t.cnt,
                'obtained', t.obt,
                'max', t.mx,
                'pct', COALESCE(t.pct, 0)
            ) ORDER BY t.term_code
        ),
        '[]'::JSONB
    )
    INTO v_term_trend
    FROM t_agg t;

    v_category_breakdown := jsonb_build_array(
        jsonb_build_object('category', 'Exams & Tests', 'code', 'EXAM', 'count', v_exam_cnt, 'obtained', v_exam_obt, 'max', v_exam_max, 'avg_pct', v_exam_avg),
        jsonb_build_object('category', 'Homework & Assignments', 'code', 'HOMEWORK', 'count', v_hw_cnt, 'obtained', v_hw_obt, 'max', v_hw_max, 'avg_pct', v_hw_avg),
        jsonb_build_object('category', 'Practicals & Projects', 'code', 'PRACTICAL_PROJECT', 'count', v_prac_cnt, 'obtained', v_prac_obt, 'max', v_prac_max, 'avg_pct', v_prac_avg)
    );

    -- Grade Distribution
    WITH gd AS (
        SELECT COALESCE(NULLIF(TRIM(grade), ''), 'N/A') AS grade_lbl, COUNT(*)::INT AS cnt
        FROM _tmp_stu_grade_items g
        WHERE (v_fy = 'ALL' OR g.academic_year = v_fy)
          AND (v_term = 'ALL' OR UPPER(COALESCE(g.term_code, '')) = v_term)
        GROUP BY COALESCE(NULLIF(TRIM(grade), ''), 'N/A')
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object('grade', grade_lbl, 'count', cnt) ORDER BY grade_lbl), '[]'::JSONB)
    INTO v_grade_distribution
    FROM gd;

    -- 7. Filtered & Paginated Detailed Evaluations Grid
    WITH filtered AS (
        SELECT g.*
        FROM _tmp_stu_grade_items g
        WHERE (v_fy = 'ALL' OR g.academic_year = v_fy)
          AND (v_term = 'ALL' OR UPPER(COALESCE(g.term_code, '')) = v_term)
          AND (
              v_src = 'ALL'
              OR g.category_group = v_src
              OR (v_src = 'WORK_ASSIGNMENT' AND g.category_group = 'HOMEWORK')
          )
          AND (v_sub_filter = '' OR LOWER(g.subject_name) = v_sub_filter)
          AND (
              v_search = ''
              OR LOWER(g.title) LIKE '%' || v_search || '%'
              OR LOWER(g.subject_name) LIKE '%' || v_search || '%'
              OR LOWER(g.type_label) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(g.remarks, '')) LIKE '%' || v_search || '%'
          )
    ),
    counted AS (
        SELECT COUNT(*)::INT AS cnt FROM filtered
    ),
    paged AS (
        SELECT f.* FROM filtered f
        ORDER BY f.eval_date DESC NULLS LAST, f.title ASC
        LIMIT v_size OFFSET v_offset
    )
    SELECT
        COALESCE((SELECT cnt FROM counted), 0),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'id', r.item_id,
                    'exam_id', r.exam_id,
                    'work_item_id', r.work_item_id,
                    'assessment_id', r.assessment_id,
                    'category_group', r.category_group,
                    'assessment_source', r.assessment_source,
                    'type_label', r.type_label,
                    'title', r.title,
                    'subject_name', r.subject_name,
                    'academic_year', r.academic_year,
                    'term_code', r.term_code,
                    'eval_date', TO_CHAR(r.eval_date, 'YYYY-MM-DD'),
                    'formatted_date', COALESCE(TO_CHAR(r.eval_date, 'DD Mon YYYY'), '-'),
                    'theory_marks', r.theory_marks,
                    'practical_marks', r.practical_marks,
                    'internal_marks', r.internal_marks,
                    'grace_marks', r.grace_marks,
                    'obtained_marks', r.obtained_marks,
                    'max_marks', r.max_marks,
                    'percentage', r.percentage,
                    'grade', r.grade,
                    'grade_point', r.grade_point,
                    'is_pass', r.is_pass,
                    'class_rank', r.class_rank,
                    'remarks', r.remarks,
                    'attendance_status', r.attendance_status,
                    'counts_toward_result', r.counts_toward_result,
                    'xp_reward', r.xp_reward,
                    'can_review_exam', r.can_review_exam
                )
            ),
            '[]'::JSONB
        )
    INTO v_total_filtered, v_items
    FROM paged r;

    v_total_pages := CASE WHEN v_total_filtered > 0 THEN CEIL(v_total_filtered::NUMERIC / v_size)::INT ELSE 1 END;

    -- 8. Official Published Report Cards (Admin Results & Assessment)
    SELECT COALESCE(
        jsonb_agg(row_to_json(r)::jsonb ORDER BY r.academic_year DESC, r.term_code ASC),
        '[]'::JSONB
    )
    INTO v_published_results
    FROM public.ra_student_results r
    WHERE r.school_id = p_school_id
      AND r.student_id = p_student_id
      AND r.is_published = TRUE
      AND (v_fy = 'ALL' OR public.fn_ra_normalize_fy(r.academic_year) = v_fy)
      AND (v_term = 'ALL' OR UPPER(COALESCE(r.term_code, '')) = v_term);

    -- Revaluation Requests & Remedial Progress
    SELECT COALESCE(
        jsonb_agg(row_to_json(rv)::jsonb ORDER BY rv.submitted_at DESC),
        '[]'::JSONB
    )
    INTO v_revaluations
    FROM public.ra_revaluation_requests rv
    WHERE rv.school_id = p_school_id AND rv.student_id = p_student_id;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', ra.id,
                'program_title', rp.title,
                'program_type', rp.program_type,
                'subject_name', ra.subject_name,
                'original_marks', ra.original_marks,
                'improved_marks', ra.improved_marks,
                'sessions_attended', ra.sessions_attended,
                'sessions_total', ra.sessions_total,
                'status', ra.status
            ) ORDER BY ra.created_at DESC
        ),
        '[]'::JSONB
    )
    INTO v_remedial
    FROM public.ra_remedial_assignments ra
    JOIN public.ra_remedial_programs rp ON rp.id = ra.program_id
    WHERE ra.school_id = p_school_id AND ra.student_id = p_student_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'school_id', p_school_id,
        'data', jsonb_build_object(
            'profile', jsonb_build_object(
                'id', v_profile.id,
                'full_name', v_profile.full_name,
                'email', v_profile.email,
                'admission_number', v_profile.admission_number,
                'avatar_url', v_profile.avatar_url,
                'class_name', v_profile.class_name,
                'section_name', v_profile.section_name,
                'roll_number', v_profile.roll_number
            ),
            'summary', jsonb_build_object(
                'has_results', (v_total_graded > 0 OR jsonb_array_length(v_published_results) > 0),
                'combined_avg', COALESCE(v_combined_avg, 0),
                'overall_grade', v_overall_grade,
                'overall_gpa', v_overall_gpa,
                'pass_rate', v_pass_rate,
                'total_graded', v_total_graded,
                'pass_count', v_pass_cnt,
                'distinction_count', v_distinction_cnt,
                'exams_count', v_exam_cnt,
                'exams_obtained', v_exam_obt,
                'exams_max', v_exam_max,
                'exams_avg', COALESCE(v_exam_avg, 0),
                'homework_count', v_hw_cnt,
                'homework_obtained', v_hw_obt,
                'homework_max', v_hw_max,
                'homework_avg', COALESCE(v_hw_avg, 0),
                'practical_count', v_prac_cnt,
                'practical_obtained', v_prac_obt,
                'practical_max', v_prac_max,
                'practical_avg', COALESCE(v_prac_avg, 0),
                'best_rank', v_best_rank,
                'xp_earned', v_xp_earned,
                'pending_assignments', v_pending_assignments,
                'awaiting_exam_results', v_awaiting_exam_results,
                'published_report_cards_count', jsonb_array_length(v_published_results),
                'strongest_subject', v_strongest_subject,
                'focus_subject', v_focus_subject
            ),
            'filters', jsonb_build_object(
                'academic_years', v_available_years,
                'terms', v_available_terms,
                'subjects', v_available_subjects
            ),
            'subject_wise', v_subject_wise,
            'term_trend', v_term_trend,
            'category_breakdown', v_category_breakdown,
            'grade_distribution', v_grade_distribution,
            'items', v_items,
            'pagination', jsonb_build_object(
                'page', v_page,
                'page_size', v_size,
                'total_count', v_total_filtered,
                'total_pages', v_total_pages
            ),
            'published_results', v_published_results,
            'revaluations', v_revaluations,
            'remedial', v_remedial
        )
    );
END;
$$;
