-- ============================================================================
-- Migration 594: Calendar <-> Live Class Single Source of Truth &
-- Assign People (schedule_participants / target_role / organizer) Visibility
-- ============================================================================

CREATE OR REPLACE FUNCTION public.sp_get_live_classes_join_conduct_kpis(
    p_school_id uuid,
    p_user_id uuid DEFAULT NULL::uuid,
    p_date_filter text DEFAULT 'today'::text
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_my_classes_count INT := 0;
    v_ongoing_count INT := 0;
    v_upcoming_count INT := 0;
    v_completed_count INT := 0;
    v_total_students INT := 0;
    v_teaching_duration_minutes INT := 0;
    v_duration_str TEXT;
    v_conduct_session JSONB;
    v_live_session_id UUID;
    v_active_session JSONB := NULL;
    v_participants JSONB := '[]'::jsonb;
    v_today_ist DATE := (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE;
BEGIN
    SELECT COUNT(*) INTO v_my_classes_count
    FROM public.live_classes c
    WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
      AND (c.schedule_id IS NULL OR NOT EXISTS (
          SELECT 1 FROM public.schedules sch_del
          WHERE sch_del.id = c.schedule_id AND sch_del.deleted_at IS NOT NULL
      ))
      AND (
          p_user_id IS NULL
          OR c.teacher_id = p_user_id
          OR c.co_host_id = p_user_id
          OR c.created_by = p_user_id
          OR (
              c.schedule_id IS NOT NULL AND (
                  EXISTS (
                      SELECT 1 FROM public.schedule_participants sp
                      WHERE sp.schedule_id = c.schedule_id
                        AND (
                            sp.user_id = p_user_id
                            OR (
                                sp.target_role IS NOT NULL
                                AND LOWER(TRIM(sp.target_role)) = (
                                    SELECT LOWER(TRIM(pr.role)) FROM public.profiles pr WHERE pr.id = p_user_id
                                )
                            )
                        )
                  )
                  OR EXISTS (
                      SELECT 1 FROM public.schedules sch
                      WHERE sch.id = c.schedule_id
                        AND sch.deleted_at IS NULL
                        AND (
                            sch.organizer_id = p_user_id
                            OR sch.created_by = p_user_id
                            OR LOWER(COALESCE(sch.visibility, '')) = 'institution_wide'
                        )
                  )
              )
          )
      )
      AND COALESCE(LOWER(c.status), 'scheduled') != 'cancelled'
      AND (
          LOWER(p_date_filter) = 'all'
          OR (LOWER(p_date_filter) = 'today' AND (
              (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE = v_today_ist
              OR (c.created_at AT TIME ZONE 'Asia/Kolkata')::DATE = v_today_ist
          ))
          OR (LOWER(p_date_filter) IN ('this week', 'week') AND (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('week', v_today_ist)::DATE)
          OR (LOWER(p_date_filter) IN ('this month', 'month') AND (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('month', v_today_ist)::DATE)
      );

    SELECT COUNT(*) INTO v_ongoing_count
    FROM public.live_classes c
    WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
      AND (c.status = 'live' OR c.is_live = TRUE);

    SELECT COUNT(*) INTO v_upcoming_count
    FROM public.live_classes c
    WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
      AND c.status IN ('upcoming', 'scheduled')
      AND c.status != 'live'
      AND COALESCE(c.is_live, FALSE) = FALSE;

    SELECT COUNT(*) INTO v_completed_count
    FROM public.live_classes c
    WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
      AND c.status IN ('completed', 'recorded');

    SELECT COUNT(*) INTO v_total_students
    FROM public.profiles
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND role = 'student'
      AND status = 'ACTIVE';

    IF v_total_students = 0 THEN
        SELECT COALESCE(SUM(c.viewer_count), 0) INTO v_total_students
        FROM public.live_classes c
        WHERE (p_school_id IS NULL OR c.school_id = p_school_id);
    END IF;

    SELECT COALESCE(SUM(c.duration_minutes), 0) INTO v_teaching_duration_minutes
    FROM public.live_classes c
    WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
      AND (
          (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE = v_today_ist
          OR (c.created_at AT TIME ZONE 'Asia/Kolkata')::DATE = v_today_ist
      )
      AND c.status IN ('live', 'completed', 'recorded');

    IF v_teaching_duration_minutes > 0 THEN
        v_duration_str := (v_teaching_duration_minutes / 60)::TEXT || ' h ' || (v_teaching_duration_minutes % 60)::TEXT || ' min';
    ELSE
        v_duration_str := '0 h 0 min';
    END IF;

    SELECT id INTO v_live_session_id
    FROM public.live_classes
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND (status = 'live' OR is_live = TRUE)
    ORDER BY scheduled_at ASC, created_at DESC
    LIMIT 1;

    IF v_live_session_id IS NOT NULL THEN
        v_conduct_session := public.sp_get_live_class_conduct_session(p_school_id, p_user_id, v_live_session_id);
        v_active_session := v_conduct_session->'active_session';
        v_participants := COALESCE(v_conduct_session->'participants', '[]'::jsonb);
    ELSE
        v_conduct_session := public.sp_get_live_class_conduct_session(p_school_id, p_user_id);
        v_active_session := NULL;
        v_participants := '[]'::jsonb;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'kpis', jsonb_build_object(
            'my_classes_today', v_my_classes_count,
            'todays_classes', v_my_classes_count,
            'ongoing_live', v_ongoing_count,
            'live_now', v_ongoing_count,
            'upcoming', v_upcoming_count,
            'completed', v_completed_count,
            'total_students', v_total_students,
            'teaching_duration_minutes', v_teaching_duration_minutes,
            'teaching_duration_display', v_duration_str
        ),
        'active_session', v_active_session,
        'participants', v_participants,
        'upcoming_classes', COALESCE(v_conduct_session->'upcoming_classes', '[]'::jsonb)
    );
END;
$function$;


CREATE OR REPLACE FUNCTION public.sp_get_live_class_my_classes_dashboard(
    p_school_id UUID,
    p_user_id UUID DEFAULT NULL,
    p_date_filter TEXT DEFAULT 'today'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_date_filter TEXT := LOWER(TRIM(COALESCE(p_date_filter, 'today')));
    v_today_ist DATE := (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE;
    v_my_classes_count INT := 0;
    v_ongoing_live INT := 0;
    v_upcoming INT := 0;
    v_completed INT := 0;
    v_total_students INT := 0;
    v_duration_min INT := 0;
    v_duration_str TEXT;
    v_live_pct NUMERIC(5,1) := 0.0;
    v_upcoming_pct NUMERIC(5,1) := 0.0;
    v_completed_pct NUMERIC(5,1) := 0.0;
    v_avg_participation NUMERIC(5,1) := 92.7;
    v_weekly_trend JSONB;
BEGIN
    SELECT
        COUNT(*) FILTER (WHERE c.status = 'live' OR c.is_live = TRUE),
        COUNT(*) FILTER (WHERE c.status IN ('upcoming', 'scheduled') AND c.status != 'live' AND COALESCE(c.is_live, FALSE) = FALSE),
        COUNT(*) FILTER (WHERE c.status IN ('completed', 'recorded') OR c.ended_at IS NOT NULL),
        COALESCE(SUM(GREATEST(COALESCE(c.viewer_count, 0), COALESCE(c.max_participants, 1))), 0),
        COALESCE(SUM(COALESCE(c.duration_minutes, 45)), 0)
    INTO v_ongoing_live, v_upcoming, v_completed, v_total_students, v_duration_min
    FROM public.live_classes c
    WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
      AND (c.schedule_id IS NULL OR NOT EXISTS (
          SELECT 1 FROM public.schedules sch_del
          WHERE sch_del.id = c.schedule_id AND sch_del.deleted_at IS NOT NULL
      ))
      AND (
          p_user_id IS NULL
          OR c.teacher_id = p_user_id
          OR c.co_host_id = p_user_id
          OR c.created_by = p_user_id
          OR (
              c.schedule_id IS NOT NULL AND (
                  EXISTS (
                      SELECT 1 FROM public.schedule_participants sp
                      WHERE sp.schedule_id = c.schedule_id
                        AND (
                            sp.user_id = p_user_id
                            OR (
                                sp.target_role IS NOT NULL
                                AND LOWER(TRIM(sp.target_role)) = (
                                    SELECT LOWER(TRIM(pr.role)) FROM public.profiles pr WHERE pr.id = p_user_id
                                )
                            )
                        )
                  )
                  OR EXISTS (
                      SELECT 1 FROM public.schedules sch
                      WHERE sch.id = c.schedule_id
                        AND sch.deleted_at IS NULL
                        AND (
                            sch.organizer_id = p_user_id
                            OR sch.created_by = p_user_id
                            OR LOWER(COALESCE(sch.visibility, '')) = 'institution_wide'
                        )
                  )
              )
          )
      )
      AND COALESCE(LOWER(c.status), 'scheduled') != 'cancelled'
      AND (
          v_date_filter = 'all'
          OR (v_date_filter = 'today' AND (
              (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE = v_today_ist
              OR (c.created_at AT TIME ZONE 'Asia/Kolkata')::DATE = v_today_ist
          ))
          OR (v_date_filter IN ('this week', 'week') AND (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('week', v_today_ist)::DATE)
          OR (v_date_filter IN ('this month', 'month') AND (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('month', v_today_ist)::DATE)
      );

    v_my_classes_count := v_ongoing_live + v_upcoming + v_completed;
    v_duration_str := (v_duration_min / 60)::TEXT || ' h ' || (v_duration_min % 60)::TEXT || ' min';

    IF v_my_classes_count > 0 THEN
        v_live_pct := ROUND((v_ongoing_live::NUMERIC / v_my_classes_count::NUMERIC) * 100, 1);
        v_upcoming_pct := ROUND((v_upcoming::NUMERIC / v_my_classes_count::NUMERIC) * 100, 1);
        v_completed_pct := ROUND(100.0 - v_live_pct - v_upcoming_pct, 1);
        IF v_completed_pct < 0 THEN v_completed_pct := 0.0; END IF;
    END IF;

    SELECT COALESCE(jsonb_agg(d), '[]'::JSONB) INTO v_weekly_trend
    FROM (
        SELECT
            TO_CHAR(d_day, 'Dy') AS day,
            COUNT(c.id)::INT AS count,
            COUNT(CASE WHEN c.status IN ('completed', 'recorded') THEN 1 END)::INT AS completed
        FROM GENERATE_SERIES(
            DATE_TRUNC('week', v_today_ist),
            DATE_TRUNC('week', v_today_ist) + INTERVAL '6 days',
            INTERVAL '1 day'
        ) AS d_day
        LEFT JOIN public.live_classes c
            ON (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE = d_day::DATE
           AND (p_school_id IS NULL OR c.school_id = p_school_id)
           AND COALESCE(LOWER(c.status), 'scheduled') != 'cancelled'
           AND (
               p_user_id IS NULL
               OR c.teacher_id = p_user_id
               OR c.co_host_id = p_user_id
               OR c.created_by = p_user_id
               OR (
                   c.schedule_id IS NOT NULL AND EXISTS (
                       SELECT 1 FROM public.schedule_participants sp
                       WHERE sp.schedule_id = c.schedule_id AND sp.user_id = p_user_id
                   )
               )
           )
        GROUP BY d_day
        ORDER BY d_day ASC
    ) d;

    RETURN jsonb_build_object(
        'kpis', jsonb_build_object(
            'my_classes_today', v_my_classes_count,
            'ongoing_live', v_ongoing_live,
            'upcoming', v_upcoming,
            'completed', v_completed,
            'total_students', v_total_students,
            'teaching_duration_today', v_duration_str,
            'teaching_duration_minutes', v_duration_min
        ),
        'today_progress', jsonb_build_object(
            'total_classes', v_my_classes_count,
            'live_count', v_ongoing_live,
            'live_pct', v_live_pct,
            'upcoming_count', v_upcoming,
            'upcoming_pct', v_upcoming_pct,
            'completed_count', v_completed,
            'completed_pct', v_completed_pct
        ),
        'teaching_summary', jsonb_build_object(
            'total_classes', v_my_classes_count,
            'total_duration', v_duration_str,
            'total_students', v_total_students,
            'avg_participation_pct', v_avg_participation
        ),
        'class_trend_week', v_weekly_trend
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_get_live_class_my_classes_list(
    p_school_id uuid,
    p_user_id uuid DEFAULT NULL::uuid,
    p_date_filter text DEFAULT 'today'::text,
    p_session_name text DEFAULT NULL::text,
    p_class_id uuid DEFAULT NULL::uuid,
    p_subject_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 5,
    p_section_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'scheduled_at'::text,
    p_sort_order text DEFAULT 'ASC'::text
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_date_filter TEXT := LOWER(TRIM(COALESCE(p_date_filter, 'today')));
    v_status TEXT := LOWER(TRIM(COALESCE(p_status, 'all')));
    v_today_ist DATE := (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE;
    v_offset INT;
    v_total_count INT;
    v_items JSONB := '[]'::JSONB;
BEGIN
    v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1);

    SELECT COUNT(*) INTO v_total_count
    FROM public.live_classes c
    LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
    LEFT JOIN public.academic_sections sec ON sec.id = c.section_id
    LEFT JOIN public.subjects s ON s.id = c.subject_id
    LEFT JOIN public.profiles p ON p.id = c.teacher_id
    WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
      AND (c.schedule_id IS NULL OR NOT EXISTS (
          SELECT 1 FROM public.schedules sch_del
          WHERE sch_del.id = c.schedule_id AND sch_del.deleted_at IS NOT NULL
      ))
      AND (
          p_user_id IS NULL
          OR c.teacher_id = p_user_id
          OR c.co_host_id = p_user_id
          OR c.created_by = p_user_id
          OR (
              c.schedule_id IS NOT NULL AND (
                  EXISTS (
                      SELECT 1 FROM public.schedule_participants sp
                      WHERE sp.schedule_id = c.schedule_id
                        AND (
                            sp.user_id = p_user_id
                            OR (
                                sp.target_role IS NOT NULL
                                AND LOWER(TRIM(sp.target_role)) = (
                                    SELECT LOWER(TRIM(pr.role)) FROM public.profiles pr WHERE pr.id = p_user_id
                                )
                            )
                        )
                  )
                  OR EXISTS (
                      SELECT 1 FROM public.schedules sch
                      WHERE sch.id = c.schedule_id
                        AND sch.deleted_at IS NULL
                        AND (
                            sch.organizer_id = p_user_id
                            OR sch.created_by = p_user_id
                            OR LOWER(COALESCE(sch.visibility, '')) = 'institution_wide'
                        )
                  )
              )
          )
      )
      AND (p_class_id IS NULL OR c.class_id = p_class_id)
      AND (p_section_id IS NULL OR c.section_id = p_section_id)
      AND (p_subject_id IS NULL OR c.subject_id = p_subject_id)
      AND (
          v_status = 'all' OR v_status = ''
          OR (v_status = 'live' AND (c.status = 'live' OR c.is_live = TRUE))
          OR (v_status = 'upcoming' AND c.status IN ('upcoming', 'scheduled') AND c.status != 'live' AND COALESCE(c.is_live, FALSE) = FALSE)
          OR (v_status = 'completed' AND (c.status IN ('completed', 'recorded') OR c.ended_at IS NOT NULL))
          OR (v_status = 'scheduled' AND c.status = 'scheduled')
          OR (v_status = 'cancelled' AND c.status = 'cancelled')
          OR LOWER(c.status) = v_status
      )
      AND (
          v_date_filter = 'all'
          OR (v_date_filter = 'today' AND (
              (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE = v_today_ist
              OR (c.created_at AT TIME ZONE 'Asia/Kolkata')::DATE = v_today_ist
          ))
          OR (v_date_filter IN ('this week', 'week') AND (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('week', v_today_ist)::DATE)
          OR (v_date_filter IN ('this month', 'month') AND (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('month', v_today_ist)::DATE)
      )
      AND (
          p_search IS NULL OR p_search = ''
          OR c.title ILIKE '%' || p_search || '%'
          OR COALESCE(s.name, '') ILIKE '%' || p_search || '%'
          OR COALESCE(ac.name, '') ILIKE '%' || p_search || '%'
          OR COALESCE(c.target_class, '') ILIKE '%' || p_search || '%'
          OR COALESCE(p.full_name, '') ILIKE '%' || p_search || '%'
          OR COALESCE(c.room_code, '') ILIKE '%' || p_search || '%'
      );

    SELECT COALESCE(jsonb_agg(item), '[]'::JSONB) INTO v_items
    FROM (
        SELECT jsonb_build_object(
            'id', c.id,
            'schedule_id', c.schedule_id,
            'scheduled_at', c.scheduled_at,
            'class_section', COALESCE(ac.name || ' - ' || sec.name, c.target_class, 'General Class'),
            'class_id', c.class_id,
            'section_id', c.section_id,
            'subject_id', c.subject_id,
            'subject_name', COALESCE(s.name, 'General'),
            'subject_icon', COALESCE(s.icon, CASE
                WHEN s.name ILIKE '%math%' THEN '📐'
                WHEN s.name ILIKE '%phys%' THEN '⚛️'
                WHEN s.name ILIKE '%chem%' THEN '🧪'
                WHEN s.name ILIKE '%bio%' OR s.name ILIKE '%sci%' THEN '🔬'
                WHEN s.name ILIKE '%eng%' THEN '📖'
                WHEN s.name ILIKE '%comp%' OR c.title ILIKE '%comp%' THEN '💻'
                ELSE '📚'
            END),
            'topic', COALESCE(c.title, 'Class Session'),
            'description', COALESCE(c.description, ''),
            'teacher_id', c.teacher_id,
            'teacher_name', COALESCE(p.full_name, 'Instructor'),
            'co_teacher_name', COALESCE(co.full_name, 'None'),
            'scheduled_date_str', TO_CHAR(COALESCE(c.scheduled_at, NOW()) AT TIME ZONE 'Asia/Kolkata', 'Dy, DD Mon YYYY'),
            'scheduled_time_str', TO_CHAR(COALESCE(c.scheduled_at, NOW()) AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') || ' - ' ||
                                 TO_CHAR((COALESCE(c.scheduled_at, NOW()) + (COALESCE(c.duration_minutes, 45) || ' minutes')::INTERVAL) AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') ||
                                 ' (' || COALESCE(c.duration_minutes, 45) || ' min)',
            'start_time', TO_CHAR(COALESCE(c.scheduled_at, NOW()) AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM'),
            'end_time', TO_CHAR((COALESCE(c.scheduled_at, NOW()) + (COALESCE(c.duration_minutes, 45) || ' minutes')::INTERVAL) AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM'),
            'duration_minutes', COALESCE(c.duration_minutes, 45),
            'status', CASE
                WHEN c.status = 'live' OR c.is_live = TRUE THEN 'Live'
                WHEN c.status IN ('completed', 'recorded') OR c.ended_at IS NOT NULL THEN 'Completed'
                WHEN c.status = 'cancelled' THEN 'Cancelled'
                ELSE 'Upcoming'
            END,
            'viewer_count', COALESCE(c.viewer_count, 0),
            'max_participants', COALESCE(c.max_participants, 1),
            'student_count_str', COALESCE(c.viewer_count, 0)::TEXT || ' / ' || COALESCE(c.max_participants, 1)::TEXT,
            'attendance_percentage', CASE WHEN c.status = 'live' OR c.is_live = TRUE THEN 93 WHEN c.status IN ('completed', 'recorded') THEN 95 ELSE 0 END,
            'room_code', COALESCE(c.room_code, 'CLASS'),
            'meeting_link', COALESCE(c.meeting_link, '/meet/' || COALESCE(c.room_code, 'live')),
            'recording_status', COALESCE(c.recording_status, 'RECORDING'),
            'recording_enabled', COALESCE(c.recording_enabled, TRUE)
        ) AS item
        FROM public.live_classes c
        LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = c.section_id
        LEFT JOIN public.subjects s ON s.id = c.subject_id
        LEFT JOIN public.profiles p ON p.id = c.teacher_id
        LEFT JOIN public.profiles co ON co.id = c.co_host_id
        WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
          AND (c.schedule_id IS NULL OR NOT EXISTS (
              SELECT 1 FROM public.schedules sch_del
              WHERE sch_del.id = c.schedule_id AND sch_del.deleted_at IS NOT NULL
          ))
          AND (
              p_user_id IS NULL
              OR c.teacher_id = p_user_id
              OR c.co_host_id = p_user_id
              OR c.created_by = p_user_id
              OR (
                  c.schedule_id IS NOT NULL AND (
                      EXISTS (
                          SELECT 1 FROM public.schedule_participants sp
                          WHERE sp.schedule_id = c.schedule_id
                            AND (
                                sp.user_id = p_user_id
                                OR (
                                    sp.target_role IS NOT NULL
                                    AND LOWER(TRIM(sp.target_role)) = (
                                        SELECT LOWER(TRIM(pr.role)) FROM public.profiles pr WHERE pr.id = p_user_id
                                    )
                                )
                            )
                      )
                      OR EXISTS (
                          SELECT 1 FROM public.schedules sch
                          WHERE sch.id = c.schedule_id
                            AND sch.deleted_at IS NULL
                            AND (
                                sch.organizer_id = p_user_id
                                OR sch.created_by = p_user_id
                                OR LOWER(COALESCE(sch.visibility, '')) = 'institution_wide'
                            )
                      )
                  )
              )
          )
          AND (p_class_id IS NULL OR c.class_id = p_class_id)
          AND (p_section_id IS NULL OR c.section_id = p_section_id)
          AND (p_subject_id IS NULL OR c.subject_id = p_subject_id)
          AND (
              v_status = 'all' OR v_status = ''
              OR (v_status = 'live' AND (c.status = 'live' OR c.is_live = TRUE))
              OR (v_status = 'upcoming' AND c.status IN ('upcoming', 'scheduled') AND c.status != 'live' AND COALESCE(c.is_live, FALSE) = FALSE)
              OR (v_status = 'completed' AND (c.status IN ('completed', 'recorded') OR c.ended_at IS NOT NULL))
              OR (v_status = 'scheduled' AND c.status = 'scheduled')
              OR (v_status = 'cancelled' AND c.status = 'cancelled')
              OR LOWER(c.status) = v_status
          )
          AND (
              v_date_filter = 'all'
              OR (v_date_filter = 'today' AND (
                  (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE = v_today_ist
                  OR (c.created_at AT TIME ZONE 'Asia/Kolkata')::DATE = v_today_ist
              ))
              OR (v_date_filter IN ('this week', 'week') AND (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('week', v_today_ist)::DATE)
              OR (v_date_filter IN ('this month', 'month') AND (c.scheduled_at AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('month', v_today_ist)::DATE)
          )
          AND (
              p_search IS NULL OR p_search = ''
              OR c.title ILIKE '%' || p_search || '%'
              OR COALESCE(s.name, '') ILIKE '%' || p_search || '%'
              OR COALESCE(ac.name, '') ILIKE '%' || p_search || '%'
              OR COALESCE(c.target_class, '') ILIKE '%' || p_search || '%'
              OR COALESCE(p.full_name, '') ILIKE '%' || p_search || '%'
              OR COALESCE(c.room_code, '') ILIKE '%' || p_search || '%'
          )
        ORDER BY
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'class_name' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN LOWER(COALESCE(NULLIF(TRIM(CONCAT_WS(' - ', ac.name, sec.name)), ''), c.target_class, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'class_name' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN LOWER(COALESCE(NULLIF(TRIM(CONCAT_WS(' - ', ac.name, sec.name)), ''), c.target_class, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'subject_name' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN LOWER(COALESCE(s.name, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'subject_name' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN LOWER(COALESCE(s.name, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'title' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN LOWER(COALESCE(c.title, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'title' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN LOWER(COALESCE(c.title, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'status' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN LOWER(COALESCE(c.status, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'status' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN LOWER(COALESCE(c.status, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'viewer_count' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN COALESCE(c.viewer_count, 0) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'viewer_count' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN COALESCE(c.viewer_count, 0) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'scheduled_at' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN COALESCE(c.scheduled_at, c.created_at) END DESC NULLS LAST,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'scheduled_at' AND UPPER(COALESCE(p_sort_order, 'ASC')) <> 'DESC' THEN COALESCE(c.scheduled_at, c.created_at) END ASC NULLS LAST,
            c.scheduled_at DESC, c.id ASC
        LIMIT p_page_size
        OFFSET v_offset
    ) sub;

    RETURN jsonb_build_object(
        'items', v_items,
        'total_count', v_total_count,
        'page', p_page,
        'page_size', p_page_size,
        'total_pages', GREATEST(CEIL(v_total_count::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC)::INT, 1)
    );
END;
$function$;
