-- ============================================================================
-- Migration 652: Exact Exam Window Gating & Invigilator Start Grant
-- ============================================================================
-- Mathematical Rules:
--   1. Flexible timing (start_time IS NULL AND end_time IS NULL):
--      Student can click "Take Exam" and "Start Exam" at any time.
--   2. Fixed scheduled timing (start_time IS NOT NULL):
--      - "Take Exam" (Pre-Start entry) shows strictly starting 15 minutes
--        before scheduled start_time: [T_start - 15m, T_end].
--      - "Start Exam" (and POST /session/start) enables strictly during
--        the scheduled window [T_start, T_end], unless an active Invigilator
--        Start Grant exists in exam_student_grants.
--   3. Invigilator Start Grant (Live Monitoring Screen):
--      Invigilator can grant / revoke special exam start access for any
--      candidate (with or without an active exam_sessions row) so they can
--      enter & start outside the strict scheduled window.
-- ============================================================================

BEGIN;

-- 1. Invigilator Per-Candidate Exam Start Grants Table
CREATE TABLE IF NOT EXISTS public.exam_student_grants (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    exam_id UUID NOT NULL REFERENCES public.exams(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    reason TEXT DEFAULT 'Special start permission granted by invigilator',
    granted_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    granted_by_name TEXT,
    granted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    revoked_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    revoked_at TIMESTAMPTZ,
    expires_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_exam_student_grants UNIQUE (exam_id, student_id)
);

CREATE INDEX IF NOT EXISTS idx_exam_student_grants_lookup
    ON public.exam_student_grants (exam_id, student_id, is_active);

GRANT ALL ON TABLE public.exam_student_grants TO anon, authenticated, service_role, postgres;


-- 2. Single Source of Truth: Mathematical Exam Window Evaluator
CREATE OR REPLACE FUNCTION public.fn_evaluate_student_exam_timing(
    p_exam_id UUID,
    p_student_id UUID,
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_exam RECORD;
    v_profile_id UUID;
    v_auth_uid UUID;
    v_now TIMESTAMPTZ := NOW();

    v_is_flexible BOOLEAN := FALSE;
    v_start TIMESTAMPTZ := NULL;
    v_end TIMESTAMPTZ := NULL;
    v_take_opens_at TIMESTAMPTZ := NULL;

    v_has_grant BOOLEAN := FALSE;
    v_grant_reason TEXT := NULL;
    v_granted_by_name TEXT := NULL;
    v_granted_at TIMESTAMPTZ := NULL;

    v_is_submitted BOOLEAN := FALSE;
    v_is_terminated BOOLEAN := FALSE;
    v_raw_status TEXT := '';
    v_raw_sched TEXT := '';

    v_before_take BOOLEAN := FALSE;
    v_before_start BOOLEAN := FALSE;
    v_past_window BOOLEAN := FALSE;
    v_is_inactive BOOLEAN := FALSE;
    v_is_exam_over BOOLEAN := FALSE;
    v_can_take_exam BOOLEAN := FALSE;
    v_can_start_exam BOOLEAN := FALSE;

    v_sec_until_take BIGINT := 0;
    v_sec_until_start BIGINT := 0;
    v_sec_remaining BIGINT := NULL;
    v_gate_reason TEXT := '';
BEGIN
    SELECT
        e.id, e.school_id, e.status, e.schedule_status,
        e.start_time, e.end_time, e.duration_minutes
    INTO v_exam
    FROM public.exams e
    WHERE e.id = p_exam_id
      AND (p_school_id IS NULL OR e.school_id = p_school_id)
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Examination not found');
    END IF;

    -- Dual UUID resolution (profiles.id vs auth user_id)
    SELECT
        p.id,
        CASE
            WHEN p.user_id IS NOT NULL AND p.user_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
            THEN p.user_id::UUID
            ELSE NULL
        END
    INTO v_profile_id, v_auth_uid
    FROM public.profiles p
    WHERE p.id = p_student_id OR p.user_id = p_student_id::TEXT
    LIMIT 1;

    v_profile_id := COALESCE(v_profile_id, p_student_id);

    -- Active Special Start Grant from Invigilator
    SELECT TRUE, g.reason, g.granted_by_name, g.granted_at
    INTO v_has_grant, v_grant_reason, v_granted_by_name, v_granted_at
    FROM public.exam_student_grants g
    WHERE g.exam_id = p_exam_id
      AND g.student_id IN (p_student_id, v_profile_id, COALESCE(v_auth_uid, v_profile_id))
      AND g.is_active = TRUE
      AND (g.expires_at IS NULL OR g.expires_at > v_now)
    LIMIT 1;

    v_has_grant := COALESCE(v_has_grant, FALSE);

    -- Check Submission & Termination
    SELECT EXISTS (
        SELECT 1 FROM public.exam_submissions s
        WHERE s.exam_id = p_exam_id
          AND s.student_id IN (p_student_id, v_profile_id, COALESCE(v_auth_uid, v_profile_id))
          AND LOWER(COALESCE(s.status, '')) IN ('submitted', 'graded', 'evaluated', 'auto_submitted')
    ) INTO v_is_submitted;

    SELECT EXISTS (
        SELECT 1 FROM public.exam_sessions es
        WHERE es.exam_id = p_exam_id
          AND es.student_id IN (p_student_id, v_profile_id, COALESCE(v_auth_uid, v_profile_id))
          AND (
              LOWER(COALESCE(es.status, '')) = 'terminated'
              OR UPPER(COALESCE(es.monitoring_status, '')) = 'TERMINATED'
          )
    ) INTO v_is_terminated;

    -- Determine Flexible vs Scheduled Window
    v_is_flexible := (v_exam.start_time IS NULL AND v_exam.end_time IS NULL);

    IF NOT v_is_flexible THEN
        v_start := v_exam.start_time;
        IF v_exam.end_time IS NOT NULL THEN
            v_end := v_exam.end_time;
        ELSIF v_start IS NOT NULL THEN
            v_end := v_start + (GREATEST(COALESCE(v_exam.duration_minutes, 60), 1) || ' minutes')::INTERVAL;
        END IF;

        IF v_start IS NOT NULL THEN
            v_take_opens_at := v_start - INTERVAL '15 minutes';
            v_before_take := (v_now < v_take_opens_at);
            v_before_start := (v_now < v_start);
            IF v_before_take THEN
                v_sec_until_take := GREATEST(0, CEIL(EXTRACT(EPOCH FROM (v_take_opens_at - v_now)))::BIGINT);
            END IF;
            IF v_before_start THEN
                v_sec_until_start := GREATEST(0, CEIL(EXTRACT(EPOCH FROM (v_start - v_now)))::BIGINT);
            END IF;
        END IF;

        IF v_end IS NOT NULL THEN
            v_past_window := (v_now > v_end);
            IF NOT v_past_window THEN
                v_sec_remaining := GREATEST(0, FLOOR(EXTRACT(EPOCH FROM (v_end - v_now)))::BIGINT);
            ELSE
                v_sec_remaining := 0;
            END IF;
        END IF;
    END IF;

    v_raw_status := LOWER(COALESCE(v_exam.status, ''));
    v_raw_sched := LOWER(COALESCE(v_exam.schedule_status, ''));

    v_is_inactive := (
        v_raw_status IN ('completed', 'published', 'cancelled', 'draft')
        OR v_raw_sched IN ('completed', 'cancelled')
    );

    v_is_exam_over := (
        v_raw_status IN ('completed', 'published', 'cancelled')
        OR v_raw_sched IN ('completed', 'cancelled')
        OR (NOT v_is_flexible AND v_past_window AND NOT v_has_grant)
    );

    -- Entry Gate ("Take Exam"): strictly [T_start - 15m, T_end] unless flexible or granted
    v_can_take_exam := (
        NOT v_is_submitted
        AND NOT v_is_terminated
        AND NOT v_is_inactive
        AND (
            v_is_flexible
            OR v_has_grant
            OR (NOT v_before_take AND NOT v_past_window)
        )
    );

    -- Start Gate ("Start Exam" & /session/start): strictly [T_start, T_end] unless flexible or granted
    v_can_start_exam := (
        NOT v_is_submitted
        AND NOT v_is_terminated
        AND NOT v_is_inactive
        AND (
            v_is_flexible
            OR v_has_grant
            OR (NOT v_before_start AND NOT v_past_window)
        )
    );

    IF v_is_submitted THEN
        v_gate_reason := 'You have already submitted this examination.';
    ELSIF v_is_terminated THEN
        v_gate_reason := 'Your examination session was terminated by the invigilator.';
    ELSIF v_raw_status IN ('completed', 'published', 'cancelled') OR v_raw_sched IN ('completed', 'cancelled') THEN
        v_gate_reason := 'This examination is closed.';
    ELSIF v_has_grant THEN
        v_gate_reason := COALESCE(NULLIF(BTRIM(v_grant_reason), ''), 'Special start access granted by invigilator.');
    ELSIF v_is_flexible THEN
        v_gate_reason := 'Flexible window: you can start anytime.';
    ELSIF v_before_take THEN
        v_gate_reason := 'Take Exam opens 15 minutes before scheduled start time.';
    ELSIF v_before_start THEN
        v_gate_reason := 'Start Exam unlocks strictly at the scheduled start time (or with Invigilator Start Grant).';
    ELSIF v_past_window THEN
        v_gate_reason := 'The scheduled examination window has ended. Contact the invigilator for special access.';
    ELSE
        v_gate_reason := 'Scheduled examination window is currently active.';
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'server_now_iso', TO_CHAR(v_now AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'is_flexible_timing', v_is_flexible,
        'has_invigilator_grant', v_has_grant,
        'grant_reason', v_grant_reason,
        'granted_by_name', v_granted_by_name,
        'granted_at_iso', CASE WHEN v_granted_at IS NOT NULL THEN TO_CHAR(v_granted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') ELSE NULL END,
        'start_time_iso', CASE WHEN v_start IS NOT NULL THEN TO_CHAR(v_start AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') ELSE NULL END,
        'end_time_iso', CASE WHEN v_end IS NOT NULL THEN TO_CHAR(v_end AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') ELSE NULL END,
        'take_opens_at_iso', CASE WHEN v_take_opens_at IS NOT NULL THEN TO_CHAR(v_take_opens_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') ELSE NULL END,
        'before_take_window', v_before_take,
        'before_start_window', v_before_start,
        'past_end_window', v_past_window,
        'seconds_until_take', v_sec_until_take,
        'seconds_until_start', v_sec_until_start,
        'seconds_remaining_in_window', v_sec_remaining,
        'is_exam_over', v_is_exam_over,
        'is_submitted', v_is_submitted,
        'is_terminated', v_is_terminated,
        'can_take_exam', v_can_take_exam,
        'can_start_exam', v_can_start_exam,
        'start_gate_reason', v_gate_reason
    );
END;
$$;

GRANT EXECUTE ON FUNCTION public.fn_evaluate_student_exam_timing(UUID, UUID, UUID) TO anon, authenticated, service_role, postgres;


-- 3. Helper to fetch active Start Grant student UUIDs for Monitoring Screen
CREATE OR REPLACE FUNCTION public.fn_get_exam_start_grant_ids(
    p_exam_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT COALESCE(jsonb_agg(DISTINCT g.student_id::TEXT), '[]'::jsonb)
    FROM public.exam_student_grants g
    WHERE g.exam_id = p_exam_id
      AND g.is_active = TRUE
      AND (g.expires_at IS NULL OR g.expires_at > NOW());
$$;

GRANT EXECUTE ON FUNCTION public.fn_get_exam_start_grant_ids(UUID) TO anon, authenticated, service_role, postgres;


-- 3b. Fix _resolve_exam_roster text = uuid cast bug so Exam Monitoring loads roster cleanly
CREATE OR REPLACE FUNCTION public._resolve_exam_roster(
    p_school_id UUID,
    p_exam_id UUID
)
RETURNS TABLE (
    candidate_id UUID,
    full_name TEXT,
    role TEXT,
    class_name TEXT,
    roll_number INT,
    email TEXT,
    avatar_url TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_exam RECORD;
    v_has_target_students BOOLEAN := FALSE;
    v_has_target_classes BOOLEAN := FALSE;
    v_target_classes TEXT[] := ARRAY[]::TEXT[];
    v_purpose TEXT;
BEGIN
    SELECT id, school_id, target_students, target_classes, applicable_sections, exam_purpose, scope
    INTO v_exam
    FROM public.exams
    WHERE id = p_exam_id
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN;
    END IF;

    IF v_exam.target_students IS NOT NULL AND jsonb_typeof(v_exam.target_students) = 'array'
       AND jsonb_array_length(v_exam.target_students) > 0 THEN
        v_has_target_students := TRUE;
    END IF;

    IF v_exam.target_classes IS NOT NULL AND jsonb_typeof(v_exam.target_classes) = 'array'
       AND jsonb_array_length(v_exam.target_classes) > 0 THEN
        v_has_target_classes := TRUE;
        SELECT COALESCE(ARRAY_AGG(DISTINCT LOWER(BTRIM(val))), ARRAY[]::TEXT[])
        INTO v_target_classes
        FROM (
            SELECT CASE
                WHEN jsonb_typeof(elem) = 'string' THEN elem #>> '{}'
                ELSE COALESCE(elem->>'name', elem->>'class', elem->>'class_name', '')
            END AS val
            FROM jsonb_array_elements(v_exam.target_classes) elem
        ) s
        WHERE BTRIM(val) <> '';
    END IF;

    v_purpose := LOWER(COALESCE(v_exam.exam_purpose, '') || ' ' || COALESCE(v_exam.scope, ''));

    RETURN QUERY
    WITH explicit_targets AS (
        SELECT DISTINCT elem::UUID AS uid
        FROM jsonb_array_elements_text(COALESCE(v_exam.target_students, '[]'::jsonb)) elem
        WHERE v_has_target_students
          AND elem ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    ),
    participant_ids AS (
        SELECT uid FROM explicit_targets
        UNION
        SELECT es.student_id FROM public.exam_sessions es WHERE es.exam_id = p_exam_id AND es.student_id IS NOT NULL
        UNION
        SELECT ep.student_id FROM public.exam_prestart_sessions ep WHERE ep.exam_id = p_exam_id AND ep.student_id IS NOT NULL
        UNION
        SELECT sub.student_id FROM public.exam_submissions sub WHERE sub.exam_id = p_exam_id AND sub.student_id IS NOT NULL
        UNION
        SELECT g.student_id FROM public.exam_student_grants g WHERE g.exam_id = p_exam_id AND g.student_id IS NOT NULL
        UNION
        SELECT p.id
        FROM public.profiles p
        WHERE p.school_id = COALESCE(v_exam.school_id, p_school_id)
          AND (
              (v_has_target_classes AND LOWER(COALESCE(p.role, '')) = 'student' AND (
                  LOWER(BTRIM(COALESCE(p.class, ''))) = ANY(v_target_classes)
                  OR ('class ' || LOWER(BTRIM(COALESCE(p.class, '')))) = ANY(v_target_classes)
              ))
              OR (NOT v_has_target_students AND NOT v_has_target_classes AND LOWER(COALESCE(p.role, '')) = 'student'
                  AND v_purpose NOT LIKE '%onboarding%' AND v_purpose NOT LIKE '%teacher%')
          )
    )
    SELECT DISTINCT ON (p.id)
        p.id AS candidate_id,
        COALESCE(NULLIF(BTRIM(p.full_name), ''), p.email, 'Candidate') AS full_name,
        COALESCE(p.role, 'student') AS role,
        COALESCE(p.class, p.department, 'General') AS class_name,
        p.roll_number,
        p.email,
        p.avatar_url
    FROM participant_ids pid
    JOIN public.profiles p ON (p.id = pid.uid OR p.user_id = pid.uid::TEXT)
    WHERE p.school_id = COALESCE(v_exam.school_id, p_school_id)
    ORDER BY p.id;
END;
$$;


-- 4. Update fn_get_student_exams_portal to enforce 15-min pre-start Take Exam gate & return timing fields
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
            public.fn_evaluate_student_exam_timing(e.id, p_student_id, p_school_id) AS tg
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
            COALESCE((el.tg->>'is_exam_over')::BOOLEAN, FALSE) AS is_exam_over,
            COALESCE((el.tg->>'is_submitted')::BOOLEAN, FALSE) AS is_submitted,
            COALESCE((el.tg->>'can_take_exam')::BOOLEAN, FALSE) AS can_take_exam,
            COALESCE((el.tg->>'can_start_exam')::BOOLEAN, FALSE) AS can_start_exam,
            COALESCE((el.tg->>'is_flexible_timing')::BOOLEAN, FALSE) AS is_flexible_timing,
            COALESCE((el.tg->>'has_invigilator_grant')::BOOLEAN, FALSE) AS has_invigilator_grant,
            (
                el.results_published_at IS NOT NULL
                OR (COALESCE(el.is_published, FALSE) AND COALESCE((el.tg->>'is_exam_over')::BOOLEAN, FALSE))
                OR (
                    COALESCE(el.counts_toward_result, TRUE) = FALSE
                    AND COALESCE((el.tg->>'is_submitted')::BOOLEAN, FALSE)
                )
            ) AS is_result_published,
            CASE
                WHEN LOWER(COALESCE(el.exam_category, el.paper_type, el.exam_type, 'Unit Test')) = 'offline' THEN 'Unit Test'
                WHEN LOWER(COALESCE(el.exam_category, el.paper_type, el.exam_type, 'Unit Test')) = 'online' THEN 'Term Exam'
                WHEN LOWER(COALESCE(el.exam_category, el.paper_type, el.exam_type, 'Unit Test')) = 'lms_course_quiz' THEN 'LMS Assessment'
                ELSE COALESCE(NULLIF(TRIM(el.exam_category), ''), NULLIF(TRIM(el.paper_type), ''), 'Unit Test')
            END AS display_type,
            (
                (
                    COALESCE((el.tg->>'is_exam_over')::BOOLEAN, FALSE)
                    OR el.results_published_at IS NOT NULL
                    OR (COALESCE(el.counts_toward_result, TRUE) = FALSE AND COALESCE((el.tg->>'is_submitted')::BOOLEAN, FALSE))
                )
                AND (COALESCE((el.tg->>'is_submitted')::BOOLEAN, FALSE) OR el.me_score IS NOT NULL)
            ) AS can_view_result,
            (
                (
                    COALESCE((el.tg->>'is_exam_over')::BOOLEAN, FALSE)
                    OR el.results_published_at IS NOT NULL
                    OR (COALESCE(el.counts_toward_result, TRUE) = FALSE AND COALESCE((el.tg->>'is_submitted')::BOOLEAN, FALSE))
                )
                AND COALESCE((el.tg->>'is_submitted')::BOOLEAN, FALSE)
                AND LOWER(COALESCE(el.review_policy, 'after_window_closes')) <> 'restricted'
            ) AS can_review,
            CASE
                WHEN COALESCE((el.tg->>'is_submitted')::BOOLEAN, FALSE) OR COALESCE((el.tg->>'is_exam_over')::BOOLEAN, FALSE) THEN 'completed'
                WHEN COALESCE((el.tg->>'can_start_exam')::BOOLEAN, FALSE) THEN 'ongoing'
                ELSE 'upcoming'
            END AS status_bucket,
            CASE
                WHEN COALESCE((el.tg->>'is_submitted')::BOOLEAN, FALSE)
                     AND (COALESCE((el.tg->>'is_exam_over')::BOOLEAN, FALSE) OR el.results_published_at IS NOT NULL OR COALESCE(el.counts_toward_result, TRUE) = FALSE)
                     AND (el.submission_score IS NOT NULL OR el.me_score IS NOT NULL)
                    THEN 'Result Published'
                WHEN COALESCE((el.tg->>'is_submitted')::BOOLEAN, FALSE) THEN 'Submitted'
                WHEN COALESCE((el.tg->>'is_exam_over')::BOOLEAN, FALSE) THEN 'Completed'
                WHEN LOWER(COALESCE(el.session_status, '')) = 'active' THEN 'In Progress'
                WHEN COALESCE((el.tg->>'has_invigilator_grant')::BOOLEAN, FALSE) THEN 'Access Granted'
                WHEN COALESCE((el.tg->>'can_start_exam')::BOOLEAN, FALSE) THEN 'Ongoing'
                WHEN COALESCE((el.tg->>'can_take_exam')::BOOLEAN, FALSE) THEN 'Pre-Start Open'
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
    ),
    filtered AS (
        SELECT *
        FROM classified c
        WHERE (v_clean_tab IN ('all', '') OR c.status_bucket = v_clean_tab)
          AND (v_clean_type IN ('', 'All Types', 'All') OR LOWER(c.display_type) = LOWER(v_clean_type))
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
                start_time ASC NULLS LAST,
                created_at DESC
            LIMIT v_clean_size OFFSET v_offset
        ) sub_sorted
    )
    SELECT
        s.total_cnt, s.up_cnt, s.on_cnt, s.comp_cnt, s.att_cnt, s.ev_cnt, s.pass_cnt, s.avg_sc,
        (SELECT cnt FROM counted),
        COALESCE(
            (SELECT jsonb_agg(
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
                    'time', CASE
                        WHEN p.start_time IS NOT NULL THEN TO_CHAR(p.start_time AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM')
                        ELSE 'Flexible'
                    END,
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
                    'can_start_exam', p.can_start_exam,
                    'is_flexible_timing', p.is_flexible_timing,
                    'has_invigilator_grant', p.has_invigilator_grant,
                    'timing_gate', p.tg,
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
            ) FROM paged p),
            '[]'::jsonb
        )
    INTO
        v_total_exams, v_upcoming_cnt, v_ongoing_cnt, v_completed_cnt,
        v_attempted_cnt, v_eval_cnt, v_pass_cnt, v_avg_score,
        v_filtered_total, v_exams
    FROM stats s;

    IF v_eval_cnt > 0 THEN
        v_pass_pct := ROUND((v_pass_cnt::NUMERIC / v_eval_cnt::NUMERIC) * 100.0, 1);
    END IF;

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


-- 5. Update rpc_get_exam_prestart_info to include timing_gate cleanly
CREATE OR REPLACE FUNCTION public.rpc_get_exam_prestart_info(
    p_exam_id UUID,
    p_user_id UUID,
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_exam RECORD;
    v_subject_name TEXT;
    v_profile RECORD;
    v_exam_school_id UUID;
    v_can_customize BOOLEAN := FALSE;

    v_target_classes JSONB;
    v_target_scope TEXT;

    v_total_q INT := 0;
    v_calc_marks INT := 0;

    v_raw_cfg JSONB;
    v_camera_mode TEXT;
    v_mic_mode TEXT;
    v_screen_mode TEXT;
    v_device_mode TEXT;
    v_fullscreen_req BOOLEAN := TRUE;
    v_max_tab_switches INT := 3;
    v_ack_req BOOLEAN := TRUE;
    v_readiness_policy JSONB;

    v_has_custom_inst BOOLEAN := FALSE;
    v_instructions JSONB;
    v_cat TEXT;
    v_cat_arr JSONB;
    v_default_inst JSONB;
    v_plain_lines JSONB;

    v_warnings JSONB;
    v_prestart_session JSONB;
    v_is_submitted BOOLEAN := FALSE;

    v_start_time_disp TEXT;
    v_end_time_disp TEXT;
    v_exam_date_disp TEXT;
    v_computed_end TIMESTAMPTZ;
    v_timing_gate JSONB;
BEGIN
    SELECT e.*, s.name AS subj_name
    INTO v_exam
    FROM public.exams e
    LEFT JOIN public.subjects s ON e.subject_id = s.id
    WHERE e.id = p_exam_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status', 404, 'error', 'Examination not found');
    END IF;

    v_exam_school_id := COALESCE(v_exam.school_id, p_school_id);
    v_subject_name := COALESCE(NULLIF(BTRIM(v_exam.subj_name), ''), NULLIF(BTRIM(v_exam.subject_name), ''), 'General');

    SELECT id, full_name, email, role, avatar_url, class AS prof_class, roll_number AS prof_roll
    INTO v_profile
    FROM public.profiles
    WHERE id = p_user_id OR user_id = p_user_id::TEXT
    LIMIT 1;

    v_can_customize := public._can_customize_exam_prestart(
        COALESCE(v_profile.role, 'student'),
        p_user_id,
        v_exam.created_by,
        v_exam.teacher_id,
        v_exam.target_students,
        v_exam.exam_purpose
    );

    v_target_classes := CASE
        WHEN v_exam.target_classes IS NOT NULL AND jsonb_typeof(v_exam.target_classes) = 'array'
            THEN v_exam.target_classes
        ELSE '[]'::jsonb
    END;

    SELECT STRING_AGG(val, ', ') INTO v_target_scope
    FROM jsonb_array_elements_text(v_target_classes) AS t(val);
    v_target_scope := COALESCE(NULLIF(v_target_scope, ''), NULLIF(v_exam.scope, ''), 'All Candidates');

    SELECT COUNT(*)::INT, COALESCE(SUM(COALESCE(marks, 1)), 0)::INT
    INTO v_total_q, v_calc_marks
    FROM public.exam_questions
    WHERE exam_id = p_exam_id;

    IF v_total_q = 0 AND COALESCE(v_exam.total_questions_count, 0) > 0 THEN
        v_total_q := v_exam.total_questions_count;
    END IF;

    v_raw_cfg := COALESCE(v_exam.prestart_config, '{}'::jsonb);
    IF jsonb_typeof(v_raw_cfg) <> 'object' THEN
        v_raw_cfg := '{}'::jsonb;
    END IF;

    v_camera_mode := public._normalize_prestart_mode(
        CASE WHEN v_raw_cfg ? 'camera_mode' THEN v_raw_cfg->>'camera_mode' ELSE COALESCE(v_exam.camera_required::TEXT, 'true') END,
        'REQUIRED'
    );
    v_mic_mode := public._normalize_prestart_mode(
        CASE WHEN v_raw_cfg ? 'microphone_mode' THEN v_raw_cfg->>'microphone_mode' ELSE COALESCE(v_exam.mic_required::TEXT, 'true') END,
        'REQUIRED'
    );
    v_screen_mode := public._normalize_prestart_mode(
        COALESCE(
            v_raw_cfg->>'screen_share_mode',
            CASE WHEN LOWER(COALESCE(v_exam.exam_mode, '')) IN ('online', 'online / proctored') THEN 'REQUIRED' ELSE 'OPTIONAL' END
        ),
        'OPTIONAL'
    );
    v_device_mode := public._normalize_prestart_mode(COALESCE(v_raw_cfg->>'device_check_mode', 'REQUIRED'), 'REQUIRED');
    v_fullscreen_req := COALESCE((v_raw_cfg->>'fullscreen_required')::BOOLEAN, TRUE);
    v_max_tab_switches := COALESCE((v_raw_cfg->>'max_tab_switches')::INT, 3);
    v_ack_req := COALESCE((v_raw_cfg->>'acknowledgment_required')::BOOLEAN, TRUE);

    v_readiness_policy := jsonb_build_object(
        'camera_mode', v_camera_mode,
        'microphone_mode', v_mic_mode,
        'screen_share_mode', v_screen_mode,
        'device_check_mode', v_device_mode,
        'camera_required', (v_camera_mode = 'REQUIRED'),
        'microphone_required', (v_mic_mode = 'REQUIRED'),
        'screen_sharing_required', (v_screen_mode = 'REQUIRED'),
        'browser_check_required', (v_device_mode = 'REQUIRED'),
        'internet_check_required', (v_device_mode = 'REQUIRED'),
        'fullscreen_required', v_fullscreen_req,
        'max_tab_switches', v_max_tab_switches,
        'instruction_acknowledgment_required', v_ack_req
    );

    SELECT EXISTS (
        SELECT 1 FROM public.exam_instructions
        WHERE exam_id = p_exam_id AND is_active = TRUE
    ) INTO v_has_custom_inst;

    v_default_inst := jsonb_build_object(
        'general', jsonb_build_array(
            jsonb_build_object('order', 1, 'title', 'Read carefully', 'description', 'Read all questions carefully before answering.'),
            jsonb_build_object('order', 2, 'title', 'Question format', 'description', 'The exam consists of Multiple Choice, Multiple Select, Short Answer and Long Answer questions.'),
            jsonb_build_object('order', 3, 'title', 'Autosave', 'description', 'Answers are auto-saved as you attempt the questions.'),
            jsonb_build_object('order', 4, 'title', 'Question palette', 'description', 'Use the question palette to navigate between questions.'),
            jsonb_build_object('order', 5, 'title', 'Mark for review', 'description', 'You can mark a question for review and revisit it before final submission.'),
            jsonb_build_object('order', 6, 'title', 'Stable connection', 'description', 'Ensure a stable internet connection throughout the exam.'),
            jsonb_build_object('order', 7, 'title', 'Do not refresh', 'description', 'Do not refresh the page or close the browser during the exam.')
        ),
        'during_exam', jsonb_build_array(
            jsonb_build_object('order', 1, 'title', 'Live progress', 'description', 'Your progress is calculated automatically based on questions answered.'),
            jsonb_build_object('order', 2, 'title', 'Countdown timer', 'description', 'The server-authoritative timer counts down at the top right of the screen.'),
            jsonb_build_object('order', 3, 'title', 'Modify responses', 'description', 'You can change or clear your response at any time before final submission.')
        ),
        'proctoring', jsonb_build_array(
            jsonb_build_object('order', 1, 'title', 'Camera monitoring', 'description', 'Maintain a clear view of your face in front of the camera when proctoring is active.'),
            jsonb_build_object('order', 2, 'title', 'No tab switching', 'description', 'Do not switch tabs, minimize the browser or open external apps.'),
            jsonb_build_object('order', 3, 'title', 'Audio monitoring', 'description', 'Microphone monitors ambient environment for integrity compliance.')
        ),
        'technical', jsonb_build_array(
            jsonb_build_object('order', 1, 'title', 'Supported browsers', 'description', 'Supported browsers include Google Chrome, Microsoft Edge, and Firefox.'),
            jsonb_build_object('order', 2, 'title', 'Power supply', 'description', 'Keep your device connected to a reliable power source.'),
            jsonb_build_object('order', 3, 'title', 'Session storage', 'description', 'Do not clear cookies or session storage during the exam.')
        ),
        'submission', jsonb_build_array(
            jsonb_build_object('order', 1, 'title', 'Review answers', 'description', 'Review the summary of answered vs unanswered questions before confirming.'),
            jsonb_build_object('order', 2, 'title', 'Final submission', 'description', 'Final submission is irreversible and records your answers immediately.')
        )
    );

    v_instructions := '{}'::jsonb;
    FOREACH v_cat IN ARRAY ARRAY['general', 'during_exam', 'proctoring', 'technical', 'submission'] LOOP
        IF v_has_custom_inst THEN
            SELECT COALESCE(jsonb_agg(
                jsonb_build_object(
                    'id', ei.id::TEXT,
                    'title', COALESCE(ei.title, ''),
                    'description', COALESCE(ei.description, ''),
                    'order', COALESCE(ei.display_order, 0),
                    'is_mandatory', COALESCE(ei.is_mandatory, TRUE)
                ) ORDER BY ei.display_order ASC, ei.created_at ASC
            ), '[]'::jsonb)
            INTO v_cat_arr
            FROM public.exam_instructions ei
            WHERE ei.exam_id = p_exam_id AND ei.category = v_cat AND ei.is_active = TRUE;
        ELSE
            SELECT COALESCE(jsonb_agg(
                jsonb_build_object(
                    'id', ei.id::TEXT,
                    'title', COALESCE(ei.title, ''),
                    'description', COALESCE(ei.description, ''),
                    'order', COALESCE(ei.display_order, 0),
                    'is_mandatory', COALESCE(ei.is_mandatory, TRUE)
                ) ORDER BY ei.display_order ASC, ei.created_at ASC
            ), '[]'::jsonb)
            INTO v_cat_arr
            FROM public.exam_instructions ei
            WHERE ei.school_id = v_exam_school_id AND ei.exam_id IS NULL AND ei.category = v_cat AND ei.is_active = TRUE;
        END IF;

        IF jsonb_array_length(v_cat_arr) = 0 THEN
            v_cat_arr := v_default_inst->v_cat;
        END IF;

        v_instructions := jsonb_set(v_instructions, ARRAY[v_cat], v_cat_arr);
    END LOOP;

    IF NOT v_has_custom_inst AND NULLIF(BTRIM(v_exam.instructions), '') IS NOT NULL THEN
        SELECT jsonb_agg(
            jsonb_build_object('order', ordinality, 'title', 'Rule ' || ordinality, 'description', BTRIM(line))
        )
        INTO v_plain_lines
        FROM regexp_split_to_table(v_exam.instructions, E'\r?\n') WITH ORDINALITY AS t(line, ordinality)
        WHERE BTRIM(line) <> '';

        IF v_plain_lines IS NOT NULL AND jsonb_array_length(v_plain_lines) > 0 THEN
            v_instructions := jsonb_set(v_instructions, ARRAY['general'], v_plain_lines);
        END IF;
    END IF;

    IF (v_raw_cfg ? 'warnings') AND jsonb_typeof(v_raw_cfg->'warnings') = 'array' THEN
        v_warnings := v_raw_cfg->'warnings';
    ELSE
        v_warnings := public._default_prestart_warnings();
    END IF;

    SELECT to_jsonb(ps) INTO v_prestart_session
    FROM public.exam_prestart_sessions ps
    WHERE ps.exam_id = p_exam_id AND ps.student_id = p_user_id
    LIMIT 1;

    v_timing_gate := public.fn_evaluate_student_exam_timing(p_exam_id, p_user_id, v_exam_school_id);
    v_is_submitted := COALESCE((v_timing_gate->>'is_submitted')::BOOLEAN, FALSE);

    v_exam_date_disp := CASE
        WHEN v_exam.exam_date IS NOT NULL THEN TO_CHAR(v_exam.exam_date, 'Mon DD, YYYY')
        WHEN v_exam.start_time IS NOT NULL THEN TO_CHAR(v_exam.start_time AT TIME ZONE 'Asia/Kolkata', 'Mon DD, YYYY')
        ELSE '-'
    END;

    v_start_time_disp := CASE
        WHEN v_exam.start_time IS NOT NULL THEN
            TO_CHAR(v_exam.start_time AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') || ', ' || v_exam_date_disp
        ELSE 'Flexible Window'
    END;

    IF v_exam.end_time IS NOT NULL THEN
        v_end_time_disp := TO_CHAR(v_exam.end_time AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM, Mon DD, YYYY');
    ELSIF v_exam.start_time IS NOT NULL THEN
        v_computed_end := v_exam.start_time + (GREATEST(COALESCE(v_exam.duration_minutes, 60), 1) || ' minutes')::INTERVAL;
        v_end_time_disp := TO_CHAR(v_computed_end AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM, Mon DD, YYYY');
    ELSE
        v_end_time_disp := 'Self-Paced';
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'school_id', v_exam_school_id,
        'data', jsonb_build_object(
            'exam', jsonb_build_object(
                'id', v_exam.id,
                'title', COALESCE(v_exam.title, 'Untitled Examination'),
                'description', COALESCE(v_exam.description, ''),
                'subject', v_subject_name,
                'exam_category', COALESCE(NULLIF(v_exam.exam_category, ''), NULLIF(v_exam.paper_type, ''), 'Examination'),
                'exam_purpose', COALESCE(v_exam.exam_purpose, ''),
                'duration_minutes', COALESCE(v_exam.duration_minutes, 60),
                'total_marks', COALESCE(v_exam.total_marks, NULLIF(v_calc_marks, 0), 100),
                'passing_marks', COALESCE(v_exam.passing_marks, 33),
                'start_time', v_start_time_disp,
                'end_time', v_end_time_disp,
                'exam_date', v_exam_date_disp,
                'exam_mode', COALESCE(NULLIF(v_exam.exam_mode, ''), NULLIF(v_exam.exam_type, ''), 'Online'),
                'status', COALESCE(v_exam.status, 'scheduled'),
                'total_questions', v_total_q,
                'target_classes', v_target_classes,
                'target_scope', v_target_scope,
                'negative_marking', COALESCE(v_exam.negative_marking, FALSE),
                'allow_calculator', COALESCE(v_exam.allow_calculator, FALSE),
                'has_passcode', (NULLIF(BTRIM(v_exam.passcode), '') IS NOT NULL)
            ),
            'candidate', jsonb_build_object(
                'id', COALESCE(v_profile.id, p_user_id),
                'name', COALESCE(NULLIF(v_profile.full_name, ''), NULLIF(v_profile.email, ''), 'Candidate'),
                'email', v_profile.email,
                'role', COALESCE(v_profile.role, 'student'),
                'avatar_url', v_profile.avatar_url,
                'class_name', COALESCE(NULLIF(v_profile.prof_class, ''), v_target_scope),
                'section_name', NULL,
                'roll_number', COALESCE(v_profile.prof_roll::TEXT, '-')
            ),
            'permissions', jsonb_build_object(
                'can_customize', v_can_customize,
                'is_read_only', NOT v_can_customize
            ),
            'readiness_policy', v_readiness_policy,
            'timing_gate', v_timing_gate,
            'instructions', v_instructions,
            'has_custom_instructions', v_has_custom_inst,
            'warnings', v_warnings,
            'prestart_session', v_prestart_session,
            'is_submitted', v_is_submitted
        )
    );
END;
$$;


-- 6. Extend rpc_execute_invigilator_action to support grant_start & revoke_start_grant
--    (Works cleanly even before the student has an exam_sessions row!)
CREATE OR REPLACE FUNCTION public.rpc_execute_invigilator_action(
    p_school_id UUID,
    p_exam_id UUID,
    p_actor_id UUID,
    p_actor_name TEXT,
    p_actor_role TEXT,
    p_action_type TEXT,
    p_candidate_ids JSONB,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth RECORD;
    v_action TEXT := LOWER(BTRIM(COALESCE(p_action_type, '')));
    v_idem_key TEXT := NULLIF(BTRIM(p_payload->>'idempotency_key'), '');
    v_existing_action RECORD;
    v_reason TEXT := COALESCE(NULLIF(BTRIM(p_payload->>'reason'), ''), NULLIF(BTRIM(p_payload->>'message'), ''), 'Invigilator action');
    v_minutes INT := COALESCE((p_payload->>'minutes')::INT, 15);
    v_pause_policy TEXT := LOWER(COALESCE(NULLIF(p_payload->>'timer_pause_policy', ''), 'freeze'));
    v_cid UUID;
    v_session RECORD;
    v_mon RECORD;
    v_paused_delta INT := 0;
    v_results JSONB := '[]'::jsonb;
    v_affected INT := 0;
    v_errors JSONB := '[]'::jsonb;
    v_scope TEXT;
    v_exam_duration INT := 60;
    v_rem_sec INT := 0;
    v_target_user_id UUID;
    v_profile_id UUID;
BEGIN
    SELECT * INTO v_auth FROM public._can_monitor_exam(p_school_id, p_exam_id, p_actor_id, p_actor_role);
    IF NOT v_auth.allowed THEN
        RETURN jsonb_build_object('success', FALSE, 'status', v_auth.http_status, 'error', v_auth.denial_reason);
    END IF;

    IF v_action IN ('disable_cam', 'turn_off_cam') THEN
        v_action := 'force_disable_cam';
    ELSIF v_action IN ('turn_on_cam', 'enable_camera') THEN
        v_action := 'enable_cam';
    ELSIF v_action IN ('mute_mic', 'turn_off_mic') THEN
        v_action := 'force_mute_mic';
    ELSIF v_action IN ('turn_on_mic', 'enable_mic', 'unmute_microphone') THEN
        v_action := 'unmute_mic';
    ELSIF v_action IN ('allow_start', 'grant_exam_start') THEN
        v_action := 'grant_start';
    ELSIF v_action IN ('revoke_start', 'revoke_exam_start') THEN
        v_action := 'revoke_start_grant';
    END IF;

    IF v_action NOT IN (
        'warn', 'pause', 'resume', 'extend_time', 'give_chance',
        'approve_reentry', 'reject_reentry', 'terminate', 'force_submit',
        'request_camera', 'request_mic', 'request_screen_share',
        'force_mute_mic', 'unmute_mic', 'force_disable_cam', 'enable_cam',
        'escalate', 'reopen', 'grant_start', 'revoke_start_grant'
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'status', 400, 'error', format('Unsupported invigilator action: %s', p_action_type));
    END IF;

    IF v_idem_key IS NOT NULL THEN
        SELECT id, payload, created_at INTO v_existing_action
        FROM public.invigilator_actions
        WHERE exam_id = p_exam_id AND idempotency_key = v_idem_key
        LIMIT 1;
        IF FOUND THEN
            RETURN jsonb_build_object('success', TRUE, 'idempotent_replay', TRUE, 'action_id', v_existing_action.id, 'results', COALESCE(v_existing_action.payload->'results', '[]'::jsonb));
        END IF;
    END IF;

    IF p_candidate_ids IS NULL OR jsonb_typeof(p_candidate_ids) <> 'array' OR jsonb_array_length(p_candidate_ids) = 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'status', 400, 'error', 'At least one candidate_id is required');
    END IF;

    IF v_action = 'extend_time' AND (v_minutes < 1 OR v_minutes > 180) THEN
        RETURN jsonb_build_object('success', FALSE, 'status', 400, 'error', 'Additional time must be between 1 and 180 minutes');
    END IF;

    v_scope := CASE WHEN jsonb_array_length(p_candidate_ids) > 1 THEN 'bulk' ELSE 'candidate' END;
    SELECT COALESCE(duration_minutes, 60) INTO v_exam_duration FROM public.exams WHERE id = p_exam_id;
    SELECT * INTO v_mon FROM public.exam_monitoring_sessions WHERE exam_id = p_exam_id LIMIT 1;

    FOR v_cid IN
        SELECT DISTINCT elem::UUID
        FROM jsonb_array_elements_text(p_candidate_ids) elem
    LOOP
        SELECT
            p.id,
            CASE
                WHEN p.user_id IS NOT NULL AND p.user_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                THEN p.user_id::UUID
                ELSE NULL
            END
        INTO v_profile_id, v_target_user_id
        FROM public.profiles p
        WHERE p.id = v_cid OR p.user_id = v_cid::TEXT
        LIMIT 1;

        IF v_profile_id IS NULL THEN
            v_profile_id := v_cid;
        END IF;
        IF v_target_user_id IS NULL THEN
            v_target_user_id := v_cid;
        END IF;

        -- Handle grant_start / revoke_start_grant BEFORE exam_sessions check (works pre-start & in-session)
        IF v_action = 'grant_start' THEN
            INSERT INTO public.exam_student_grants (
                school_id, exam_id, student_id, is_active, reason, granted_by, granted_by_name, granted_at, revoked_by, revoked_at, expires_at, updated_at
            ) VALUES (
                COALESCE(v_auth.exam_school_id, p_school_id), p_exam_id, v_profile_id, TRUE,
                v_reason, p_actor_id, p_actor_name, NOW(), NULL, NULL, NULL, NOW()
            )
            ON CONFLICT (exam_id, student_id) DO UPDATE
            SET is_active = TRUE,
                reason = EXCLUDED.reason,
                granted_by = EXCLUDED.granted_by,
                granted_by_name = EXCLUDED.granted_by_name,
                granted_at = NOW(),
                revoked_by = NULL,
                revoked_at = NULL,
                expires_at = NULL,
                updated_at = NOW();

            INSERT INTO public.invigilator_actions (
                school_id, exam_id, candidate_id, actor_id, actor_name, actor_role, action_type, scope, reason, payload, idempotency_key
            ) VALUES (
                COALESCE(v_auth.exam_school_id, p_school_id), p_exam_id, v_profile_id,
                p_actor_id, p_actor_name, p_actor_role, v_action, v_scope, v_reason,
                COALESCE(p_payload, '{}'::jsonb) || jsonb_build_object('has_start_grant', TRUE),
                CASE WHEN v_scope = 'candidate' THEN v_idem_key ELSE NULL END
            );

            v_results := v_results || jsonb_build_object(
                'candidate_id', v_cid,
                'student_id', v_target_user_id,
                'profile_id', v_profile_id,
                'monitoring_status', 'ACCESS_GRANTED',
                'has_start_grant', TRUE,
                'teacher_message', v_reason
            );
            v_affected := v_affected + 1;
            CONTINUE;

        ELSIF v_action = 'revoke_start_grant' THEN
            UPDATE public.exam_student_grants
            SET is_active = FALSE,
                revoked_by = p_actor_id,
                revoked_at = NOW(),
                updated_at = NOW()
            WHERE exam_id = p_exam_id AND student_id IN (v_profile_id, v_cid);

            INSERT INTO public.invigilator_actions (
                school_id, exam_id, candidate_id, actor_id, actor_name, actor_role, action_type, scope, reason, payload, idempotency_key
            ) VALUES (
                COALESCE(v_auth.exam_school_id, p_school_id), p_exam_id, v_profile_id,
                p_actor_id, p_actor_name, p_actor_role, v_action, v_scope, v_reason,
                COALESCE(p_payload, '{}'::jsonb) || jsonb_build_object('has_start_grant', FALSE),
                CASE WHEN v_scope = 'candidate' THEN v_idem_key ELSE NULL END
            );

            v_results := v_results || jsonb_build_object(
                'candidate_id', v_cid,
                'student_id', v_target_user_id,
                'profile_id', v_profile_id,
                'has_start_grant', FALSE,
                'teacher_message', v_reason
            );
            v_affected := v_affected + 1;
            CONTINUE;
        END IF;

        SELECT * INTO v_session
        FROM public.exam_sessions
        WHERE exam_id = p_exam_id
          AND (
              student_id = v_cid
              OR student_id = v_profile_id
              OR (v_target_user_id IS NOT NULL AND student_id = v_target_user_id)
          )
        ORDER BY started_at DESC NULLS LAST, created_at DESC
        LIMIT 1
        FOR UPDATE;

        IF NOT FOUND THEN
            INSERT INTO public.invigilator_actions (
                school_id, exam_id, candidate_id,
                actor_id, actor_name, actor_role, action_type, scope, reason, payload, idempotency_key
            ) VALUES (
                COALESCE(v_auth.exam_school_id, p_school_id), p_exam_id, v_profile_id,
                p_actor_id, p_actor_name, p_actor_role, v_action, v_scope, v_reason,
                COALESCE(p_payload, '{}'::jsonb),
                CASE WHEN v_scope = 'candidate' THEN v_idem_key ELSE NULL END
            );

            v_results := v_results || jsonb_build_object(
                'candidate_id', v_cid,
                'student_id', v_target_user_id,
                'profile_id', v_profile_id,
                'monitoring_status', 'NOT_STARTED',
                'is_paused', (v_action = 'pause'),
                'warnings_count', CASE WHEN v_action = 'warn' THEN 1 ELSE 0 END,
                'extra_minutes', CASE WHEN v_action = 'extend_time' THEN v_minutes ELSE 0 END,
                'camera_active', (v_action = 'enable_cam'),
                'mic_active', (v_action = 'unmute_mic'),
                'teacher_message', v_reason
            );
            v_affected := v_affected + 1;
            CONTINUE;
        END IF;

        IF UPPER(COALESCE(v_session.monitoring_status, '')) IN ('TERMINATED', 'SUBMITTED', 'AUTO_SUBMITTED')
           AND v_action NOT IN ('reopen') THEN
            IF jsonb_array_length(p_candidate_ids) = 1 THEN
                RETURN jsonb_build_object(
                    'success', FALSE,
                    'status', 409,
                    'error', format('Conflict: candidate session is already %s', v_session.monitoring_status)
                );
            ELSE
                v_errors := v_errors || jsonb_build_object('candidate_id', v_cid, 'error', format('Session already %s', v_session.monitoring_status));
                CONTINUE;
            END IF;
        END IF;

        IF v_action = 'warn' THEN
            UPDATE public.exam_sessions
            SET warnings_count = COALESCE(warnings_count, 0) + 1,
                monitoring_status = CASE WHEN monitoring_status IN ('SUBMITTED', 'AUTO_SUBMITTED', 'TERMINATED') THEN monitoring_status ELSE 'WARNING' END,
                teacher_message = v_reason,
                updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

            INSERT INTO public.exam_incidents (
                school_id, exam_id, session_id, candidate_id,
                violation_type, severity, title, description, detection_source, status
            ) VALUES (
                COALESCE(v_auth.exam_school_id, p_school_id), p_exam_id, v_session.id, v_profile_id,
                'proctor_warning', 'high', 'Official Invigilator Warning', v_reason, 'invigilator', 'warned'
            );

        ELSIF v_action = 'pause' THEN
            IF COALESCE(v_session.is_paused, FALSE) = FALSE THEN
                UPDATE public.exam_sessions
                SET is_paused = TRUE, paused_at = NOW(), paused_reason = v_reason,
                    timer_pause_policy = v_pause_policy,
                    monitoring_status = CASE WHEN monitoring_status IN ('SUBMITTED', 'AUTO_SUBMITTED', 'TERMINATED') THEN monitoring_status ELSE 'PAUSED' END,
                    teacher_message = v_reason, updated_at = NOW()
                WHERE id = v_session.id
                RETURNING * INTO v_session;
            END IF;

        ELSIF v_action = 'resume' THEN
            IF COALESCE(v_session.is_paused, FALSE) = TRUE THEN
                IF v_session.paused_at IS NOT NULL AND v_session.timer_pause_policy = 'freeze' THEN
                    v_paused_delta := GREATEST(0, FLOOR(EXTRACT(EPOCH FROM (NOW() - v_session.paused_at)))::INT);
                ELSE
                    v_paused_delta := 0;
                END IF;

                UPDATE public.exam_sessions
                SET is_paused = FALSE,
                    paused_total_seconds = COALESCE(paused_total_seconds, 0) + v_paused_delta,
                    paused_at = NULL, paused_reason = NULL,
                    monitoring_status = CASE WHEN COALESCE(warnings_count, 0) > 0 THEN 'WARNING' ELSE 'ACTIVE' END,
                    teacher_message = 'Session resumed by invigilator', updated_at = NOW()
                WHERE id = v_session.id
                RETURNING * INTO v_session;
            END IF;

        ELSIF v_action = 'extend_time' THEN
            IF COALESCE(v_session.extra_minutes, 0) + v_minutes > 180 THEN
                v_errors := v_errors || jsonb_build_object('candidate_id', v_cid, 'error', 'Cumulative extra time cannot exceed 180 minutes');
                CONTINUE;
            END IF;

            UPDATE public.exam_sessions
            SET extra_minutes = COALESCE(extra_minutes, 0) + v_minutes,
                teacher_message = format('+%s min extra time granted', v_minutes),
                updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

            INSERT INTO public.candidate_time_adjustments (
                school_id, exam_id, session_id, candidate_id, minutes_added, reason, granted_by, granted_by_name
            ) VALUES (
                COALESCE(v_auth.exam_school_id, p_school_id), p_exam_id, v_session.id, v_profile_id,
                v_minutes, v_reason, p_actor_id, p_actor_name
            );

        ELSIF v_action = 'give_chance' THEN
            UPDATE public.exam_sessions
            SET warnings_count = GREATEST(0, COALESCE(warnings_count, 0) - 1),
                monitoring_status = CASE WHEN GREATEST(0, COALESCE(warnings_count, 0) - 1) > 0 THEN 'WARNING' ELSE 'ACTIVE' END,
                teacher_message = 'Extra chance granted by invigilator',
                updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

        ELSIF v_action = 'approve_reentry' THEN
            UPDATE public.exam_sessions
            SET monitoring_status = 'ACTIVE', is_online = TRUE, last_ping = NOW(),
                reentry_count = COALESCE(reentry_count, 0) + 1,
                teacher_message = 'Re-entry approved by invigilator', updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

            UPDATE public.candidate_reentry_requests
            SET status = 'approved', reviewed_by = p_actor_id, reviewed_at = NOW(), review_note = v_reason
            WHERE exam_id = p_exam_id AND (candidate_id = v_profile_id OR candidate_id = v_cid) AND status = 'pending';

        ELSIF v_action = 'reject_reentry' THEN
            UPDATE public.candidate_reentry_requests
            SET status = 'rejected', reviewed_by = p_actor_id, reviewed_at = NOW(), review_note = v_reason
            WHERE exam_id = p_exam_id AND (candidate_id = v_profile_id OR candidate_id = v_cid) AND status = 'pending';

            UPDATE public.exam_sessions
            SET teacher_message = 'Re-entry declined by invigilator', monitoring_status = 'TERMINATED', updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

        ELSIF v_action = 'terminate' THEN
            UPDATE public.exam_sessions
            SET status = 'terminated', monitoring_status = 'TERMINATED',
                ended_at = NOW(), terminated_at = NOW(), terminated_reason = v_reason,
                is_online = FALSE, camera_active = FALSE, mic_active = FALSE,
                screen_share_active = FALSE, livekit_connected = FALSE,
                camera_permission_state = 'STOPPED', mic_permission_state = 'STOPPED',
                screen_share_state = 'NOT_SHARED',
                teacher_message = 'Exam terminated by invigilator: ' || v_reason, updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

        ELSIF v_action = 'force_submit' THEN
            UPDATE public.exam_sessions
            SET status = 'completed', monitoring_status = 'SUBMITTED', ended_at = NOW(),
                is_online = FALSE, teacher_message = 'Exam submitted by invigilator', updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

            UPDATE public.exam_submissions
            SET status = 'submitted', submitted_at = NOW(), submission_type = 'proctor_forced'
            WHERE exam_id = p_exam_id AND student_id = v_session.student_id;

        ELSIF v_action = 'force_mute_mic' THEN
            UPDATE public.exam_sessions
            SET mic_active = FALSE, mic_permission_state = 'STOPPED',
                teacher_message = COALESCE(NULLIF(v_reason, 'Invigilator action'), 'Microphone muted by invigilator'),
                updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

        ELSIF v_action = 'unmute_mic' THEN
            UPDATE public.exam_sessions
            SET mic_active = TRUE, mic_permission_state = 'GRANTED',
                teacher_message = COALESCE(NULLIF(v_reason, 'Invigilator action'), 'Microphone enabled by invigilator'),
                updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

        ELSIF v_action = 'force_disable_cam' THEN
            UPDATE public.exam_sessions
            SET camera_active = FALSE, camera_permission_state = 'STOPPED',
                teacher_message = COALESCE(NULLIF(v_reason, 'Invigilator action'), 'Camera disabled by invigilator'),
                updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

        ELSIF v_action = 'enable_cam' THEN
            UPDATE public.exam_sessions
            SET camera_active = TRUE, camera_permission_state = 'GRANTED',
                teacher_message = COALESCE(NULLIF(v_reason, 'Invigilator action'), 'Camera enabled by invigilator'),
                updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

        ELSIF v_action IN ('request_camera', 'request_mic', 'request_screen_share') THEN
            UPDATE public.exam_sessions
            SET teacher_message = COALESCE(NULLIF(v_reason, 'Invigilator action'), format('Invigilator requested %s check', REPLACE(v_action, 'request_', ''))),
                updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

        ELSIF v_action = 'escalate' THEN
            UPDATE public.exam_sessions
            SET monitoring_status = CASE WHEN monitoring_status IN ('PAUSED', 'SUBMITTED', 'AUTO_SUBMITTED', 'TERMINATED') THEN monitoring_status ELSE 'UNDER_REVIEW' END,
                updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

            INSERT INTO public.exam_incidents (
                school_id, exam_id, session_id, candidate_id,
                violation_type, severity, title, description, detection_source, status, escalated_to
            ) VALUES (
                COALESCE(v_auth.exam_school_id, p_school_id), p_exam_id, v_session.id, v_profile_id,
                'invigilator_flag', 'critical', 'Escalated to Chief Invigilator', v_reason,
                'invigilator', 'escalated', NULLIF(p_payload->>'escalate_to', '')::UUID
            );

        ELSIF v_action = 'reopen' THEN
            UPDATE public.exam_sessions
            SET status = 'in_progress', monitoring_status = 'ACTIVE',
                ended_at = NULL, terminated_at = NULL, terminated_reason = NULL,
                warnings_count = 0, is_paused = FALSE,
                teacher_message = 'Exam session reopened by invigilator. You may resume.',
                updated_at = NOW()
            WHERE id = v_session.id
            RETURNING * INTO v_session;

            UPDATE public.exam_submissions
            SET status = 'in_progress', submitted_at = NULL
            WHERE exam_id = p_exam_id AND student_id = v_session.student_id;
        END IF;

        v_rem_sec := public._calculate_candidate_remaining_seconds(
            v_session.started_at, v_exam_duration, v_session.extra_minutes,
            v_session.paused_total_seconds, v_session.is_paused, v_session.paused_at,
            v_session.monitoring_status,
            COALESCE(v_mon.status = 'PAUSED', FALSE), v_mon.paused_at
        );

        INSERT INTO public.invigilator_actions (
            school_id, exam_id, session_id, candidate_id,
            actor_id, actor_name, actor_role, action_type, scope, reason, payload, idempotency_key
        ) VALUES (
            COALESCE(v_auth.exam_school_id, p_school_id), p_exam_id, v_session.id, v_profile_id,
            p_actor_id, p_actor_name, p_actor_role, v_action, v_scope, v_reason,
            COALESCE(p_payload, '{}'::jsonb) || jsonb_build_object('monitoring_status', v_session.monitoring_status, 'remaining_seconds', v_rem_sec),
            CASE WHEN v_scope = 'candidate' THEN v_idem_key ELSE NULL END
        );

        v_results := v_results || jsonb_build_object(
            'candidate_id', v_cid,
            'student_id', COALESCE(v_target_user_id, v_session.student_id),
            'session_student_id', v_session.student_id,
            'profile_id', v_profile_id,
            'session_id', v_session.id,
            'monitoring_status', v_session.monitoring_status,
            'is_paused', COALESCE(v_session.is_paused, FALSE),
            'warnings_count', COALESCE(v_session.warnings_count, 0),
            'extra_minutes', COALESCE(v_session.extra_minutes, 0),
            'remaining_seconds', v_rem_sec,
            'camera_active', COALESCE(v_session.camera_active, FALSE),
            'camera_permission_state', v_session.camera_permission_state,
            'mic_active', COALESCE(v_session.mic_active, FALSE),
            'mic_permission_state', v_session.mic_permission_state,
            'teacher_message', v_session.teacher_message
        );
        v_affected := v_affected + 1;
    END LOOP;

    IF v_affected > 0 THEN
        INSERT INTO public.exam_activity_logs (
            school_id, exam_id, action, title, description, details, performed_by, performed_by_name, icon, color
        ) VALUES (
            COALESCE(v_auth.exam_school_id, p_school_id),
            p_exam_id,
            'proctor_' || v_action,
            'Invigilator Action: ' || INITCAP(REPLACE(v_action, '_', ' ')),
            format('%s (%s candidate(s)): %s', COALESCE(p_actor_name, 'Invigilator'), v_affected, v_reason),
            jsonb_build_object('action_type', v_action, 'affected_count', v_affected, 'candidate_ids', p_candidate_ids),
            p_actor_id,
            p_actor_name,
            CASE WHEN v_action IN ('terminate', 'force_submit') THEN 'gavel' WHEN v_action = 'warn' THEN 'warning' ELSE 'security' END,
            CASE WHEN v_action IN ('terminate', 'force_submit', 'escalate') THEN 'red' WHEN v_action = 'warn' THEN 'orange' WHEN v_action = 'grant_start' THEN 'green' ELSE 'blue' END
        );
    END IF;

    RETURN jsonb_build_object(
        'success', v_affected > 0 OR jsonb_array_length(v_errors) = 0,
        'action_type', v_action,
        'affected_count', v_affected,
        'results', v_results,
        'errors', v_errors
    );
END;
$$;

GRANT EXECUTE ON FUNCTION public.rpc_execute_invigilator_action(UUID, UUID, UUID, TEXT, TEXT, TEXT, JSONB, JSONB) TO anon, authenticated, service_role, postgres;
NOTIFY pgrst, 'reload schema';

COMMIT;
