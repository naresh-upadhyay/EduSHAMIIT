-- ============================================================================
-- Migration 651: Real Data-Driven Student Dashboard Stored Procedure
-- ============================================================================
-- Replaces mock/hardcoded 100% / Rank 1st / static AI insight fallbacks with
-- 100% real data pulled from Attendance, Results & Assessment, Examinations,
-- Work Assignments & Homework, Fees, XP Ledger, Timetable/Calendar, & Notices.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_get_student_real_dashboard(
    p_school_id UUID,
    p_student_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_prof RECORD;
    v_att JSONB;
    v_att_sum JSONB;
    v_res JSONB;
    v_res_sum JSONB;
    v_exams JSONB;

    v_has_att BOOLEAN := FALSE;
    v_att_pct NUMERIC := NULL;
    v_streak INT := 0;
    v_today_att TEXT := 'NOT_MARKED';

    v_has_results BOOLEAN := FALSE;
    v_avg_score NUMERIC := NULL;
    v_overall_grade TEXT := NULL;
    v_class_rank INT := NULL;
    v_xp_points INT := 0;

    v_unread_notifs INT := 0;
    v_schedule JSONB := '[]'::JSONB;
    v_upcoming_exams JSONB := '[]'::JSONB;
    v_pending_work JSONB := '[]'::JSONB;
    v_notices JSONB := '[]'::JSONB;
    v_fee_summary JSONB := '{}'::JSONB;
    v_insights JSONB := '[]'::JSONB;

    v_outstanding_fees NUMERIC := 0;
    v_overdue_invoices INT := 0;
    v_ongoing_exams_cnt INT := 0;
    v_pending_work_cnt INT := 0;
    v_dow INT;
BEGIN
    v_dow := EXTRACT(DOW FROM CURRENT_DATE)::INT;

    -- 1. Profile & Class Assignment
    SELECT
        p.id,
        COALESCE(NULLIF(TRIM(p.full_name), ''), p.email, 'Student') AS full_name,
        p.email,
        p.avatar_url,
        p.admission_number,
        sca.class_id,
        COALESCE(ac.name, NULLIF(TRIM(p.class), ''), '') AS class_name,
        sca.section_id,
        COALESCE(asec.name, '') AS section_name,
        COALESCE(sca.roll_number::TEXT, p.roll_number::TEXT, '') AS roll_number,
        COALESCE(NULLIF(TRIM(sca.academic_year), ''), '2026-27') AS academic_year
    INTO v_prof
    FROM public.profiles p
    LEFT JOIN public.student_class_assignments sca
        ON sca.student_id = p.id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
    LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
    LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id
    WHERE p.id = p_student_id AND p.school_id = p_school_id
    LIMIT 1;

    IF v_prof.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Student profile not found');
    END IF;

    -- 2. Real Attendance Summary (using fn_get_student_attendance_portal)
    v_att := public.fn_get_student_attendance_portal(p_school_id, p_student_id);
    IF COALESCE((v_att ->> 'success')::BOOLEAN, FALSE) THEN
        v_att_sum := v_att #> '{data,summary}';
        v_has_att := COALESCE((v_att_sum ->> 'has_records')::BOOLEAN, FALSE);
        IF v_has_att THEN
            v_att_pct := (v_att_sum ->> 'overall_pct')::NUMERIC;
        END IF;
        v_streak := COALESCE((v_att_sum ->> 'current_streak')::INT, 0);
        v_today_att := COALESCE(v_att #>> '{data,today,status}', 'NOT_MARKED');
    END IF;

    -- 3. Real Academic Results, Avg Score, Rank & XP
    v_res := public.fn_get_student_academic_results_portal(p_school_id, p_student_id);
    IF COALESCE((v_res ->> 'success')::BOOLEAN, FALSE) THEN
        v_res_sum := v_res #> '{data,summary}';
        v_has_results := COALESCE((v_res_sum ->> 'has_results')::BOOLEAN, FALSE);
        IF v_has_results THEN
            v_avg_score := (v_res_sum ->> 'combined_avg')::NUMERIC;
            v_overall_grade := v_res_sum ->> 'overall_grade';
        END IF;
        v_class_rank := (v_res_sum ->> 'best_rank')::INT;
        v_xp_points := COALESCE((v_res_sum ->> 'xp_earned')::INT, 0);
    ELSE
        SELECT COALESCE(SUM(amount), 0)::INT
        INTO v_xp_points
        FROM public.xp_transactions
        WHERE school_id = p_school_id AND student_id = p_student_id AND amount > 0;
    END IF;

    -- Fallback real rank ONLY if official rank absent AND student has > 0 XP in school
    IF v_class_rank IS NULL AND v_xp_points > 0 THEN
        WITH xp_ranks AS (
            SELECT
                p.id AS sid,
                DENSE_RANK() OVER (ORDER BY COALESCE(SUM(x.amount), 0) DESC) AS rnk
            FROM public.profiles p
            LEFT JOIN public.xp_transactions x
                ON x.student_id = p.id AND x.school_id = p_school_id AND x.amount > 0
            WHERE p.school_id = p_school_id
              AND p.role = 'student'
              AND (v_prof.class_name = '' OR LOWER(COALESCE(p.class, '')) = LOWER(v_prof.class_name))
            GROUP BY p.id
            HAVING COALESCE(SUM(x.amount), 0) > 0
        )
        SELECT rnk::INT INTO v_class_rank FROM xp_ranks WHERE sid = p_student_id LIMIT 1;
    END IF;

    -- 4. Unread Notifications
    SELECT COUNT(*)::INT
    INTO v_unread_notifs
    FROM public.notifications
    WHERE user_id = p_student_id AND COALESCE(is_read, FALSE) = FALSE;

    -- 5. Today's Schedule (Timetable + Today's Academic Calendar Events)
    SELECT COALESCE(
        jsonb_agg(item_obj ORDER BY start_t ASC),
        '[]'::JSONB
    )
    INTO v_schedule
    FROM (
        SELECT
            TO_CHAR(t.start_time, 'HH24:MI') AS start_t,
            jsonb_build_object(
                'id', t.id,
                'subject', COALESCE(asub.name, sub.name, 'Class Session'),
                'icon', COALESCE(sub.icon, '📚'),
                'start_time', TO_CHAR(t.start_time, 'HH24:MI'),
                'end_time', TO_CHAR(t.end_time, 'HH24:MI'),
                'room', COALESCE(NULLIF(TRIM(t.room), ''), 'Classroom'),
                'teacher', COALESCE(pt.full_name, 'Faculty'),
                'is_now', (LOCALTIME BETWEEN t.start_time AND t.end_time),
                'source', 'TIMETABLE'
            ) AS item_obj
        FROM public.timetable t
        LEFT JOIN public.subjects sub ON sub.id = t.subject_id
        LEFT JOIN public.academic_subjects asub ON asub.id = t.subject_id
        LEFT JOIN public.profiles pt ON pt.id = t.teacher_id
        WHERE t.school_id = p_school_id
          AND t.day_of_week = v_dow
          AND v_prof.class_name <> ''
          AND LOWER(COALESCE(t.class, '')) = LOWER(v_prof.class_name)

        UNION ALL

        SELECT
            TO_CHAR((s.start_time AT TIME ZONE COALESCE(s.timezone, 'Asia/Kolkata'))::TIME, 'HH24:MI') AS start_t,
            jsonb_build_object(
                'id', s.id,
                'subject', s.title,
                'icon', '📅',
                'start_time', TO_CHAR((s.start_time AT TIME ZONE COALESCE(s.timezone, 'Asia/Kolkata'))::TIME, 'HH24:MI'),
                'end_time', TO_CHAR((s.end_time AT TIME ZONE COALESCE(s.timezone, 'Asia/Kolkata'))::TIME, 'HH24:MI'),
                'room', COALESCE(NULLIF(TRIM(s.location_name), ''), NULLIF(TRIM(s.room), ''), 'Campus / Online'),
                'teacher', COALESCE(po.full_name, 'Academic Schedule'),
                'is_now', (NOW() BETWEEN s.start_time AND s.end_time),
                'source', 'CALENDAR'
            ) AS item_obj
        FROM public.schedules s
        LEFT JOIN public.profiles po ON po.id = COALESCE(s.organizer_id, s.created_by)
        WHERE s.school_id = p_school_id
          AND s.deleted_at IS NULL
          AND COALESCE(LOWER(s.status), '') NOT IN ('cancelled', 'archived', 'draft')
          AND (s.start_time AT TIME ZONE COALESCE(s.timezone, 'Asia/Kolkata'))::DATE = CURRENT_DATE
          AND (
              LOWER(COALESCE(s.visibility, '')) IN ('institution_wide', 'public')
              OR EXISTS (
                  SELECT 1 FROM public.schedule_participants sp
                  WHERE sp.schedule_id = s.id
                    AND (
                        sp.user_id = p_student_id
                        OR UPPER(COALESCE(sp.target_role, '')) IN ('ALL', 'STUDENT', 'STUDENTS')
                        OR (
                            v_prof.class_name <> ''
                            AND LOWER(COALESCE(sp.target_class, '')) = LOWER(v_prof.class_name)
                            AND (sp.target_section IS NULL OR sp.target_section = '' OR LOWER(sp.target_section) = LOWER(v_prof.section_name))
                        )
                    )
              )
          )
    ) sched;

    -- 6. Eligible Upcoming & Ongoing Exams (reusing fn_get_student_exams_portal)
    v_exams := public.fn_get_student_exams_portal(p_school_id, p_student_id, 'all', NULL, NULL, '', NULL, NULL, 'date', 'asc', 1, 20);
    v_ongoing_exams_cnt := COALESCE((v_exams #>> '{tab_counts,ongoing}')::INT, 0);
    SELECT COALESCE(
        jsonb_agg(ex_el),
        '[]'::JSONB
    )
    INTO v_upcoming_exams
    FROM (
        SELECT el AS ex_el
        FROM jsonb_array_elements(COALESCE(v_exams -> 'exams', '[]'::JSONB)) el
        WHERE (el ->> 'status_bucket') IN ('ongoing', 'upcoming')
        LIMIT 4
    ) e_top;

    -- 7. Pending Work Assignments + Pending Homework (Unsubmitted / Active)
    WITH combined_pending AS (
        SELECT
            wi.id,
            wi.title,
            COALESCE(asub.name, sub.name, wi.category, 'Assignment') AS subject,
            COALESCE(TO_CHAR(wi.due_date, 'DD Mon YYYY'), 'No due date') AS due_label,
            wi.due_date,
            COALESCE(wi.max_marks, 0) AS max_marks,
            wi.work_type AS item_type,
            '/student/work'::TEXT AS target_route,
            wi.created_at
        FROM public.work_items wi
        LEFT JOIN public.academic_subjects asub ON asub.id = wi.subject_id
        LEFT JOIN public.subjects sub ON sub.id = wi.subject_id
        WHERE wi.school_id = p_school_id
          AND wi.is_archived = FALSE
          AND UPPER(COALESCE(wi.work_type, '')) IN ('HOMEWORK', 'ASSIGNMENT', 'CLASSWORK')
          AND UPPER(COALESCE(wi.status, '')) NOT IN ('COMPLETED', 'RESOLVED', 'CANCELLED')
          AND (
              (v_prof.class_id IS NOT NULL AND wi.class_id = v_prof.class_id AND (wi.section_id IS NULL OR wi.section_id = v_prof.section_id))
              OR EXISTS (SELECT 1 FROM public.work_item_assignees wia WHERE wia.work_item_id = wi.id AND wia.user_id = p_student_id)
          )

        UNION ALL

        SELECT
            hw.id,
            hw.title,
            COALESCE(sub.name, asub.name, 'Homework') AS subject,
            COALESCE(TO_CHAR(hw.due_date, 'DD Mon YYYY'), 'No due date') AS due_label,
            hw.due_date,
            COALESCE(hw.max_marks, 0)::NUMERIC AS max_marks,
            'HOMEWORK'::TEXT AS item_type,
            '/student/homework'::TEXT AS target_route,
            hw.created_at
        FROM public.homework hw
        LEFT JOIN public.subjects sub ON sub.id = hw.subject_id
        LEFT JOIN public.academic_subjects asub ON asub.id = hw.subject_id
        WHERE hw.school_id = p_school_id
          AND hw.status = 'active'
          AND (v_prof.class_name = '' OR hw.class IS NULL OR LOWER(hw.class) = LOWER(v_prof.class_name))
          AND NOT EXISTS (
              SELECT 1 FROM public.homework_submissions hs
              WHERE hs.homework_id = hw.id AND hs.student_id = p_student_id AND hs.status IN ('submitted', 'graded')
          )
    )
    SELECT
        (SELECT COUNT(*)::INT FROM combined_pending),
        COALESCE(
            (SELECT jsonb_agg(jsonb_build_object(
                'id', p.id,
                'title', p.title,
                'subject', p.subject,
                'due_date', p.due_label,
                'max_marks', p.max_marks,
                'item_type', p.item_type,
                'route', p.target_route,
                'icon', CASE WHEN p.item_type = 'HOMEWORK' THEN '📝' ELSE '📌' END
            )) FROM (SELECT * FROM combined_pending ORDER BY due_date ASC NULLS LAST, created_at DESC LIMIT 5) p),
            '[]'::JSONB
        )
    INTO v_pending_work_cnt, v_pending_work;

    -- 8. Real Fee Standing (from student_fee_invoices)
    SELECT
        COALESCE(SUM(GREATEST(COALESCE(balance_amount, total_billed - COALESCE(paid_amount, 0)), 0)), 0),
        COUNT(*) FILTER (WHERE UPPER(COALESCE(status, '')) = 'OVERDUE' OR (due_date < CURRENT_DATE AND COALESCE(balance_amount, total_billed - COALESCE(paid_amount, 0)) > 0))::INT
    INTO v_outstanding_fees, v_overdue_invoices
    FROM public.student_fee_invoices
    WHERE school_id = p_school_id
      AND student_id = p_student_id
      AND UPPER(COALESCE(status, '')) NOT IN ('CANCELLED', 'VOID', 'WAIVED')
      AND COALESCE(balance_amount, total_billed - COALESCE(paid_amount, 0)) > 0;

    v_fee_summary := jsonb_build_object(
        'outstanding_amount', v_outstanding_fees,
        'overdue_count', v_overdue_invoices
    );

    -- 9. Recent Published School Notices
    SELECT COALESCE(
        jsonb_agg(jsonb_build_object(
            'id', n.id,
            'title', n.title,
            'content', LEFT(COALESCE(n.content, ''), 140),
            'category', n.category,
            'is_urgent', COALESCE(n.is_urgent, FALSE),
            'published_at', TO_CHAR(n.published_at, 'DD Mon YYYY')
        )),
        '[]'::JSONB
    )
    INTO v_notices
    FROM (
        SELECT *
        FROM public.notices
        WHERE school_id = p_school_id
          AND status = 'published'
          AND LOWER(COALESCE(target_audience, 'all')) IN ('all', 'students', 'student')
        ORDER BY COALESCE(is_pinned, FALSE) DESC, COALESCE(is_urgent, FALSE) DESC, published_at DESC
        LIMIT 3
    ) n;

    -- 10. Real Data-Driven Insights (zero hardcoded fake text)
    IF v_ongoing_exams_cnt > 0 THEN
        v_insights := v_insights || jsonb_build_array(jsonb_build_object(
            'type', 'URGENT',
            'title', v_ongoing_exams_cnt || ' Exam(s) Currently Open',
            'message', 'You have ' || v_ongoing_exams_cnt || ' active examination window(s) available to attempt now.',
            'route', '/student/exams',
            'cta', 'Go to Exams'
        ));
    END IF;

    IF v_has_att AND v_att_pct < 75.0 THEN
        v_insights := v_insights || jsonb_build_array(jsonb_build_object(
            'type', 'WARNING',
            'title', 'Attendance Below 75% (' || v_att_pct || '%)',
            'message', 'Attend regularly to stay above the 75% minimum requirement.',
            'route', '/student/attendance',
            'cta', 'Check Attendance'
        ));
    END IF;

    IF v_overdue_invoices > 0 THEN
        v_insights := v_insights || jsonb_build_array(jsonb_build_object(
            'type', 'WARNING',
            'title', v_overdue_invoices || ' Overdue Fee Invoice(s)',
            'message', 'Outstanding fee dues require attention on your Fees portal.',
            'route', '/student/fees',
            'cta', 'View Fees'
        ));
    END IF;

    IF v_pending_work_cnt > 0 THEN
        v_insights := v_insights || jsonb_build_array(jsonb_build_object(
            'type', 'INFO',
            'title', v_pending_work_cnt || ' Pending Assignment(s)',
            'message', 'Review upcoming deadlines across Work Assignments & Homework.',
            'route', '/student/work',
            'cta', 'Open Work'
        ));
    END IF;

    IF v_has_results THEN
        v_insights := v_insights || jsonb_build_array(jsonb_build_object(
            'type', 'SUCCESS',
            'title', 'Academic Standing: ' || COALESCE(v_overall_grade, 'Evaluated') || ' (' || v_avg_score || '%)',
            'message', 'View your subject-wise marks and official report cards in Academic Performance.',
            'route', '/student/results',
            'cta', 'View Results'
        ));
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'school_id', p_school_id,
        'data', jsonb_build_object(
            'user', jsonb_build_object(
                'id', v_prof.id,
                'full_name', v_prof.full_name,
                'email', v_prof.email,
                'class', v_prof.class_name,
                'section', v_prof.section_name,
                'roll_no', v_prof.roll_number,
                'admission_number', v_prof.admission_number,
                'session', v_prof.academic_year,
                'avatar_url', v_prof.avatar_url,
                'learning_streak', v_streak,
                'xp_points', v_xp_points
            ),
            'stats', jsonb_build_object(
                'has_attendance', v_has_att,
                'attendance_pct', v_att_pct,
                'today_attendance', v_today_att,
                'has_results', v_has_results,
                'avg_score', v_avg_score,
                'overall_grade', v_overall_grade,
                'class_rank', v_class_rank,
                'xp_points', v_xp_points,
                'ongoing_exams_count', v_ongoing_exams_cnt,
                'pending_work_count', v_pending_work_cnt
            ),
            'unread_notifications_count', v_unread_notifs,
            'today_schedule', v_schedule,
            'upcoming_exams', v_upcoming_exams,
            'pending_homework', v_pending_work,
            'fee_summary', v_fee_summary,
            'recent_notices', v_notices,
            'insights', v_insights
        )
    );
END;
$$;
