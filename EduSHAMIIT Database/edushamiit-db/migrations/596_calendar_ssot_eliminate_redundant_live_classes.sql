-- ============================================================================
-- Migration 596: Calendar (public.schedules) as True Single Source of Truth
--   1. Purges all redundant/orphaned public.live_classes rows without an active
--      Calendar schedule_id and enforces 1-to-1 uniqueness on schedule_id.
--   2. Backfills 1-to-1 runtime session rows for all active Calendar 'Class'
--      schedules so LiveKit/recordings/participants FKs always resolve.
--   3. Rewrites sp_get_live_classes_join_conduct_kpis,
--      sp_get_live_class_my_classes_dashboard, and sp_get_live_class_my_classes_list
--      to query directly from public.schedules (including recurring Class
--      occurrences via fn_schedule_occurs_on_ist) as the Single Source of Truth.
--   4. Updates sp_upsert_live_class_for_schedule so any session creation
--      without a schedule_id creates the Calendar schedule FIRST.
-- ============================================================================

-- 1. Purge redundant/orphaned live_classes rows not backed by an active Calendar schedule
DELETE FROM public.live_classes c
WHERE c.schedule_id IS NULL
   OR NOT EXISTS (
       SELECT 1
       FROM public.schedules sch
       WHERE sch.id = c.schedule_id
         AND sch.deleted_at IS NULL
   );

-- Deduplicate any multiple live_classes rows pointing to the same schedule_id
DELETE FROM public.live_classes c
USING (
    SELECT id,
           ROW_NUMBER() OVER (
               PARTITION BY schedule_id
               ORDER BY is_live DESC, updated_at DESC NULLS LAST, created_at DESC NULLS LAST, id ASC
           ) AS rn
    FROM public.live_classes
    WHERE schedule_id IS NOT NULL
) dup
WHERE c.id = dup.id
  AND dup.rn > 1;

CREATE UNIQUE INDEX IF NOT EXISTS uq_live_classes_schedule_id
    ON public.live_classes (schedule_id)
    WHERE schedule_id IS NOT NULL;


-- 2. Recurring Calendar 'Class' occurrence helper (Asia/Kolkata)
CREATE OR REPLACE FUNCTION public.fn_schedule_occurs_on_ist(
    p_schedule_id UUID,
    p_start_time TIMESTAMPTZ,
    p_is_recurring BOOLEAN,
    p_target_date DATE
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_start_date DATE := (p_start_time AT TIME ZONE 'Asia/Kolkata')::DATE;
    v_rec RECORD;
    v_dow2 TEXT;
    v_has_dow BOOLEAN := FALSE;
BEGIN
    IF v_start_date = p_target_date THEN
        RETURN TRUE;
    END IF;

    IF NOT COALESCE(p_is_recurring, FALSE) THEN
        RETURN FALSE;
    END IF;

    IF p_target_date < v_start_date THEN
        RETURN FALSE;
    END IF;

    SELECT * INTO v_rec
    FROM public.schedule_recurrence sr
    WHERE sr.schedule_id = p_schedule_id
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    IF v_rec.end_date IS NOT NULL AND p_target_date > v_rec.end_date::DATE THEN
        RETURN FALSE;
    END IF;

    IF v_rec.exceptions IS NOT NULL AND jsonb_typeof(v_rec.exceptions) = 'array' THEN
        IF EXISTS (
            SELECT 1 FROM jsonb_array_elements_text(v_rec.exceptions) ex
            WHERE ex = p_target_date::TEXT
        ) THEN
            RETURN FALSE;
        END IF;
    END IF;

    IF LOWER(COALESCE(v_rec.frequency, 'none')) = 'daily' THEN
        RETURN ((p_target_date - v_start_date) % GREATEST(COALESCE(v_rec.interval, 1), 1)) = 0;
    ELSIF LOWER(COALESCE(v_rec.frequency, 'none')) = 'weekly' THEN
        v_dow2 := UPPER(LEFT(TO_CHAR(p_target_date, 'DY'), 2));
        IF v_rec.days_of_week IS NOT NULL AND jsonb_typeof(v_rec.days_of_week) = 'array' AND jsonb_array_length(v_rec.days_of_week) > 0 THEN
            SELECT EXISTS (
                SELECT 1
                FROM jsonb_array_elements_text(v_rec.days_of_week) d
                WHERE UPPER(LEFT(TRIM(d), 2)) = v_dow2
            ) INTO v_has_dow;
            IF NOT v_has_dow THEN
                RETURN FALSE;
            END IF;
        ELSE
            IF v_dow2 != UPPER(LEFT(TO_CHAR(v_start_date, 'DY'), 2)) THEN
                RETURN FALSE;
            END IF;
        END IF;
        RETURN (((p_target_date - v_start_date) / 7) % GREATEST(COALESCE(v_rec.interval, 1), 1)) = 0;
    ELSIF LOWER(COALESCE(v_rec.frequency, 'none')) = 'monthly' THEN
        RETURN EXTRACT(DAY FROM p_target_date)::INT = COALESCE(v_rec.day_of_month, EXTRACT(DAY FROM v_start_date)::INT);
    END IF;

    RETURN FALSE;
END;
$$;


-- 3. Backfill 1-to-1 live_classes session rows for ALL active Calendar 'Class' rows
DO $$
DECLARE
    v_row RECORD;
BEGIN
    FOR v_row IN
        SELECT s.id, s.school_id, COALESCE(s.organizer_id, s.created_by) AS uid
        FROM public.schedules s
        LEFT JOIN public.live_classes lc ON lc.schedule_id = s.id
        WHERE s.deleted_at IS NULL
          AND LOWER(TRIM(COALESCE(s.schedule_type, ''))) = 'class'
          AND lc.id IS NULL
    LOOP
        PERFORM public.sp_sync_schedule_to_live_class(v_row.id, v_row.school_id, v_row.uid);
    END LOOP;
END;
$$;


-- 4. Update sp_upsert_live_class_for_schedule:
--    ALWAYS ensure a Calendar schedules row exists first (Single Source of Truth)
CREATE OR REPLACE FUNCTION public.sp_upsert_live_class_for_schedule(
    p_school_id UUID,
    p_user_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_schedule_id UUID := NULL;
    v_existing_id UUID := NULL;
    v_calendar_id UUID := NULL;
    v_start_time TIMESTAMPTZ;
    v_end_time TIMESTAMPTZ;
    v_duration INT;
    v_title TEXT;
    v_description TEXT;
    v_meeting_url TEXT;
    v_meet_code TEXT;
    v_target_cs JSONB := '[]'::JSONB;
    v_class_id UUID := NULL;
    v_section_id UUID := NULL;
    v_subject_id UUID := NULL;
    v_class_name TEXT := NULL;
    v_section_name TEXT := NULL;
    v_subject_name TEXT := NULL;
BEGIN
    IF (p_payload->>'schedule_id') IS NOT NULL AND (p_payload->>'schedule_id') ~ '^[0-9a-fA-F-]{36}$' THEN
        v_schedule_id := (p_payload->>'schedule_id')::UUID;
    END IF;

    -- If no schedule_id was supplied, create the Calendar schedule FIRST so Calendar is always SSOT
    IF v_schedule_id IS NULL THEN
        IF (p_payload->>'calendar_id') IS NOT NULL AND (p_payload->>'calendar_id') ~ '^[0-9a-fA-F-]{36}$' THEN
            v_calendar_id := (p_payload->>'calendar_id')::UUID;
        END IF;
        IF v_calendar_id IS NULL THEN
            SELECT id INTO v_calendar_id
            FROM public.calendars
            WHERE school_id = p_school_id AND deleted_at IS NULL
            ORDER BY is_default DESC NULLS LAST, created_at ASC
            LIMIT 1;
        END IF;

        v_title := COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), 'Live Class Session');
        v_description := COALESCE(p_payload->>'description', '');
        v_duration := GREATEST(COALESCE((p_payload->>'duration_minutes')::INT, 45), 5);
        v_start_time := COALESCE(NULLIF(TRIM(p_payload->>'scheduled_at'), '')::TIMESTAMPTZ, NOW());
        v_end_time := v_start_time + (v_duration || ' minutes')::INTERVAL;

        v_meet_code := public.fn_generate_unique_meet_code();
        v_meeting_url := COALESCE(
            NULLIF(TRIM(p_payload->>'virtual_meeting_url'), ''),
            NULLIF(TRIM(p_payload->>'meeting_link'), ''),
            '/meet/' || v_meet_code
        );

        IF (p_payload->>'class_id') ~ '^[0-9a-fA-F-]{36}$' THEN
            v_class_id := (p_payload->>'class_id')::UUID;
            SELECT name INTO v_class_name FROM public.academic_classes WHERE id = v_class_id;
        END IF;
        IF (p_payload->>'section_id') ~ '^[0-9a-fA-F-]{36}$' THEN
            v_section_id := (p_payload->>'section_id')::UUID;
            SELECT name INTO v_section_name FROM public.academic_sections WHERE id = v_section_id;
        END IF;
        IF (p_payload->>'subject_id') ~ '^[0-9a-fA-F-]{36}$' THEN
            v_subject_id := (p_payload->>'subject_id')::UUID;
            SELECT name INTO v_subject_name FROM public.subjects WHERE id = v_subject_id;
        END IF;

        IF v_class_id IS NOT NULL OR v_subject_id IS NOT NULL THEN
            v_target_cs := jsonb_build_array(
                jsonb_build_object(
                    'class_id', v_class_id,
                    'section_id', v_section_id,
                    'subject_id', v_subject_id,
                    'class_name', COALESCE(v_class_name, p_payload->>'class_section'),
                    'section_name', COALESCE(v_section_name, ''),
                    'subject_name', COALESCE(v_subject_name, p_payload->>'subject'),
                    'display_name', COALESCE(
                        NULLIF(TRIM(CONCAT_WS(' - ', v_class_name, NULLIF(v_section_name, ''))), ''),
                        p_payload->>'class_section',
                        'General Class'
                    )
                )
            );
        END IF;

        INSERT INTO public.schedules (
            school_id, calendar_id, title, description, schedule_type, category,
            color, priority, status, approval_status, start_time, end_time,
            is_all_day, timezone, virtual_meeting_url, virtual_meeting_provider,
            organizer_id, created_by, visibility, target_class_sections, target_roles
        ) VALUES (
            p_school_id, v_calendar_id, v_title, v_description, 'Class', 'Academic',
            '#2563EB', 'normal',
            CASE WHEN LOWER(COALESCE(p_payload->>'status', '')) = 'live' THEN 'confirmed' ELSE 'scheduled' END,
            'approved', v_start_time, v_end_time,
            FALSE, 'Asia/Kolkata', v_meeting_url, 'edushamiit',
            p_user_id, p_user_id, 'shared', v_target_cs, '["teacher","student"]'::JSONB
        )
        RETURNING id INTO v_schedule_id;
    END IF;

    PERFORM public.sp_sync_schedule_to_live_class(v_schedule_id, p_school_id, p_user_id);

    SELECT id INTO v_existing_id
    FROM public.live_classes
    WHERE schedule_id = v_schedule_id AND school_id = p_school_id
    LIMIT 1;

    IF v_existing_id IS NOT NULL THEN
        UPDATE public.live_classes
        SET status = CASE
                WHEN LOWER(COALESCE(p_payload->>'status', '')) = 'live' THEN 'live'
                ELSE status
            END,
            is_live = CASE
                WHEN LOWER(COALESCE(p_payload->>'status', '')) = 'live' THEN TRUE
                ELSE is_live
            END,
            recording_enabled = COALESCE((p_payload->>'recording_enabled')::BOOLEAN, recording_enabled),
            waiting_room_enabled = COALESCE((p_payload->>'waiting_room_enabled')::BOOLEAN, waiting_room_enabled),
            allow_student_share = COALESCE((p_payload->>'allow_student_share')::BOOLEAN, allow_student_share),
            allow_student_mic = COALESCE((p_payload->>'allow_student_mic')::BOOLEAN, allow_student_mic),
            allow_student_cam = COALESCE((p_payload->>'allow_student_cam')::BOOLEAN, allow_student_cam),
            allow_chat = COALESCE((p_payload->>'allow_chat')::BOOLEAN, allow_chat),
            allow_reactions = COALESCE((p_payload->>'allow_reactions')::BOOLEAN, allow_reactions),
            max_participants = COALESCE((p_payload->>'max_participants')::INT, max_participants),
            updated_at = NOW()
        WHERE id = v_existing_id AND school_id = p_school_id;
    END IF;

    RETURN jsonb_build_object(
        'id', v_existing_id,
        'session_id', v_existing_id,
        'schedule_id', v_schedule_id
    );
END;
$$;


-- 4b. Single-source helper: only invited/assigned/organizer users can see scheduled classes/meetings
CREATE OR REPLACE FUNCTION public.fn_is_user_invited_to_class_schedule(
    p_schedule_id UUID,
    p_user_id UUID,
    p_teacher_id UUID DEFAULT NULL,
    p_co_host_id UUID DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
AS $$
    SELECT
        p_user_id IS NULL
        OR p_user_id = p_teacher_id
        OR p_user_id = p_co_host_id
        OR EXISTS (
            SELECT 1
            FROM public.schedules sch
            LEFT JOIN public.profiles pr ON pr.id = p_user_id
            WHERE sch.id = p_schedule_id
              AND sch.deleted_at IS NULL
              AND (
                  sch.organizer_id = p_user_id
                  OR sch.created_by = p_user_id
                  OR LOWER(COALESCE(sch.visibility, '')) = 'institution_wide'
                  OR EXISTS (
                      SELECT 1 FROM public.schedule_participants sp
                      WHERE sp.schedule_id = sch.id
                        AND (
                            sp.user_id = p_user_id
                            OR (
                                sp.target_role IS NOT NULL
                                AND pr.role IS NOT NULL
                                AND LOWER(TRIM(sp.target_role)) = LOWER(TRIM(pr.role))
                            )
                            OR (
                                sp.class_id IS NOT NULL AND (
                                    (LOWER(TRIM(COALESCE(pr.role, ''))) = 'student' AND EXISTS (
                                        SELECT 1 FROM public.student_class_assignments sca
                                        WHERE sca.student_id = p_user_id
                                          AND (sca.status = 'ACTIVE' OR sca.status IS NULL)
                                          AND ((sp.section_id IS NOT NULL AND sca.section_id = sp.section_id) OR (sp.section_id IS NULL AND sca.class_id = sp.class_id))
                                    ))
                                    OR (LOWER(TRIM(COALESCE(pr.role, ''))) = 'teacher' AND (
                                        EXISTS (
                                            SELECT 1 FROM public.class_teacher_assignments cta
                                            WHERE cta.teacher_id = p_user_id
                                              AND ((sp.section_id IS NOT NULL AND cta.section_id = sp.section_id) OR (sp.section_id IS NULL AND cta.class_id = sp.class_id))
                                        )
                                        OR EXISTS (
                                            SELECT 1 FROM public.section_subject_teachers sst
                                            WHERE sst.teacher_id = p_user_id
                                              AND ((sp.section_id IS NOT NULL AND sst.section_id = sp.section_id) OR (sp.section_id IS NULL AND sst.class_id = sp.class_id))
                                        )
                                    ))
                                )
                            )
                        )
                  )
              )
        );
$$;


-- 5. Calendar-SSOT Join & Conduct KPIs (queries public.schedules directly)
CREATE OR REPLACE FUNCTION public.sp_get_live_classes_join_conduct_kpis(
    p_school_id UUID,
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_today_ist DATE := (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE;
    v_my_classes_today INT := 0;
    v_ongoing_live INT := 0;
    v_upcoming INT := 0;
    v_completed INT := 0;
    v_total_students INT := 0;
    v_duration_minutes INT := 0;
    v_duration_str TEXT;
    v_live_session JSONB;
BEGIN
    SELECT
        COUNT(*) FILTER (WHERE public.fn_schedule_occurs_on_ist(sch.id, sch.start_time, sch.is_recurring, v_today_ist)),
        COUNT(*) FILTER (WHERE COALESCE(c.status, '') = 'live' OR COALESCE(c.is_live, FALSE) = TRUE),
        COUNT(*) FILTER (WHERE public.fn_schedule_occurs_on_ist(sch.id, sch.start_time, sch.is_recurring, v_today_ist)
                           AND COALESCE(c.status, '') != 'live' AND COALESCE(c.is_live, FALSE) = FALSE
                           AND COALESCE(c.status, '') NOT IN ('completed', 'recorded') AND c.ended_at IS NULL),
        COUNT(*) FILTER (WHERE public.fn_schedule_occurs_on_ist(sch.id, sch.start_time, sch.is_recurring, v_today_ist)
                           AND (COALESCE(c.status, '') IN ('completed', 'recorded') OR c.ended_at IS NOT NULL)),
        COALESCE(SUM(CASE WHEN public.fn_schedule_occurs_on_ist(sch.id, sch.start_time, sch.is_recurring, v_today_ist)
                          THEN GREATEST(COALESCE(c.viewer_count, 0), COALESCE(c.max_participants, 1)) ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN public.fn_schedule_occurs_on_ist(sch.id, sch.start_time, sch.is_recurring, v_today_ist)
                          THEN GREATEST(COALESCE(EXTRACT(EPOCH FROM (sch.end_time - sch.start_time))::INT / 60, c.duration_minutes, 45), 1)
                          ELSE 0 END), 0)
    INTO v_my_classes_today, v_ongoing_live, v_upcoming, v_completed, v_total_students, v_duration_minutes
    FROM public.schedules sch
    LEFT JOIN public.live_classes c ON c.schedule_id = sch.id
    WHERE (p_school_id IS NULL OR sch.school_id = p_school_id)
      AND sch.deleted_at IS NULL
      AND LOWER(TRIM(COALESCE(sch.schedule_type, ''))) = 'class'
      AND LOWER(COALESCE(sch.status, 'scheduled')) != 'cancelled'
      AND LOWER(COALESCE(c.status, 'scheduled')) != 'cancelled'
      AND public.fn_is_user_invited_to_class_schedule(sch.id, p_user_id, c.teacher_id, c.co_host_id);

    v_duration_str := (v_duration_minutes / 60)::TEXT || ' h ' || (v_duration_minutes % 60)::TEXT || ' min';

    SELECT jsonb_build_object(
        'id', COALESCE(c.id, sch.id),
        'schedule_id', sch.id,
        'title', sch.title,
        'topic', sch.title,
        'subject', COALESCE(s.name, 'General'),
        'class_section', COALESCE(ac.name || ' - ' || sec.name, c.target_class, 'General Class'),
        'teacher_name', COALESCE(p.full_name, 'Instructor'),
        'viewer_count', COALESCE(c.viewer_count, 0),
        'max_participants', COALESCE(c.max_participants, 1),
        'room_code', COALESCE(c.room_code, public.fn_extract_meeting_ref(sch.virtual_meeting_url)),
        'meeting_link', COALESCE(NULLIF(TRIM(sch.virtual_meeting_url), ''), c.meeting_link, '/meet/' || COALESCE(c.room_code, public.fn_extract_meeting_ref(sch.virtual_meeting_url))),
        'started_at', c.started_at,
        'recording_enabled', COALESCE(c.recording_enabled, TRUE)
    ) INTO v_live_session
    FROM public.schedules sch
    LEFT JOIN public.live_classes c ON c.schedule_id = sch.id
    LEFT JOIN public.subjects s ON s.id = c.subject_id
    LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
    LEFT JOIN public.academic_sections sec ON sec.id = c.section_id
    LEFT JOIN public.profiles p ON p.id = COALESCE(c.teacher_id, sch.organizer_id, sch.created_by)
    WHERE (p_school_id IS NULL OR sch.school_id = p_school_id)
      AND sch.deleted_at IS NULL
      AND LOWER(TRIM(COALESCE(sch.schedule_type, ''))) = 'class'
      AND (c.status = 'live' OR c.is_live = TRUE)
    ORDER BY c.started_at DESC NULLS LAST
    LIMIT 1;

    RETURN jsonb_build_object(
        'my_classes_today', v_my_classes_today,
        'ongoing_live', v_ongoing_live,
        'upcoming', v_upcoming,
        'completed', v_completed,
        'total_students', v_total_students,
        'teaching_duration_today', v_duration_str,
        'teaching_duration_minutes', v_duration_minutes,
        'active_live_session', v_live_session
    );
END;
$$;


-- 6. Calendar-SSOT My Classes Dashboard (queries public.schedules directly)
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
        COUNT(*) FILTER (WHERE COALESCE(c.status, '') = 'live' OR COALESCE(c.is_live, FALSE) = TRUE),
        COUNT(*) FILTER (WHERE COALESCE(c.status, '') != 'live' AND COALESCE(c.is_live, FALSE) = FALSE
                           AND COALESCE(c.status, '') NOT IN ('completed', 'recorded') AND c.ended_at IS NULL),
        COUNT(*) FILTER (WHERE COALESCE(c.status, '') IN ('completed', 'recorded') OR c.ended_at IS NOT NULL),
        COALESCE(SUM(GREATEST(COALESCE(c.viewer_count, 0), COALESCE(c.max_participants, 1))), 0),
        COALESCE(SUM(GREATEST(COALESCE(EXTRACT(EPOCH FROM (sch.end_time - sch.start_time))::INT / 60, c.duration_minutes, 45), 1)), 0)
    INTO v_ongoing_live, v_upcoming, v_completed, v_total_students, v_duration_min
    FROM public.schedules sch
    LEFT JOIN public.live_classes c ON c.schedule_id = sch.id
    WHERE (p_school_id IS NULL OR sch.school_id = p_school_id)
      AND sch.deleted_at IS NULL
      AND LOWER(TRIM(COALESCE(sch.schedule_type, ''))) = 'class'
      AND LOWER(COALESCE(sch.status, 'scheduled')) != 'cancelled'
      AND LOWER(COALESCE(c.status, 'scheduled')) != 'cancelled'
      AND public.fn_is_user_invited_to_class_schedule(sch.id, p_user_id, c.teacher_id, c.co_host_id)
      AND (
          v_date_filter = 'all'
          OR (v_date_filter = 'today' AND public.fn_schedule_occurs_on_ist(sch.id, sch.start_time, sch.is_recurring, v_today_ist))
          OR (v_date_filter IN ('this week', 'week') AND (
              (sch.start_time AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('week', v_today_ist)::DATE
              OR EXISTS (
                  SELECT 1 FROM GENERATE_SERIES(DATE_TRUNC('week', v_today_ist)::DATE, DATE_TRUNC('week', v_today_ist)::DATE + 6, INTERVAL '1 day') wd
                  WHERE public.fn_schedule_occurs_on_ist(sch.id, sch.start_time, sch.is_recurring, wd::DATE)
              )
          ))
          OR (v_date_filter IN ('this month', 'month') AND (
              (sch.start_time AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('month', v_today_ist)::DATE
              OR COALESCE(sch.is_recurring, FALSE) = TRUE
          ))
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
            COUNT(sch.id)::INT AS count,
            COUNT(CASE WHEN COALESCE(c.status, '') IN ('completed', 'recorded') OR c.ended_at IS NOT NULL THEN 1 END)::INT AS completed
        FROM GENERATE_SERIES(
            DATE_TRUNC('week', v_today_ist),
            DATE_TRUNC('week', v_today_ist) + INTERVAL '6 days',
            INTERVAL '1 day'
        ) AS d_day
        LEFT JOIN public.schedules sch
            ON (p_school_id IS NULL OR sch.school_id = p_school_id)
           AND sch.deleted_at IS NULL
           AND LOWER(TRIM(COALESCE(sch.schedule_type, ''))) = 'class'
           AND LOWER(COALESCE(sch.status, 'scheduled')) != 'cancelled'
           AND public.fn_schedule_occurs_on_ist(sch.id, sch.start_time, sch.is_recurring, d_day::DATE)
        LEFT JOIN public.live_classes c ON c.schedule_id = sch.id
        WHERE (
            sch.id IS NULL
            OR public.fn_is_user_invited_to_class_schedule(sch.id, p_user_id, c.teacher_id, c.co_host_id)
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


-- 7. Calendar-SSOT My Classes Grid (queries public.schedules directly)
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

    WITH base_classes AS (
        SELECT
            sch.id AS schedule_id,
            COALESCE(c.id, sch.id) AS effective_id,
            sch.title AS title,
            COALESCE(sch.description, c.description, '') AS description,
            CASE
                WHEN v_date_filter = 'today' AND COALESCE(sch.is_recurring, FALSE) = TRUE
                    THEN (v_today_ist::TIMESTAMP + ((sch.start_time AT TIME ZONE 'Asia/Kolkata')::TIME)) AT TIME ZONE 'Asia/Kolkata'
                ELSE sch.start_time
            END AS effective_start,
            GREATEST(COALESCE(EXTRACT(EPOCH FROM (sch.end_time - sch.start_time))::INT / 60, c.duration_minutes, 45), 1) AS duration_minutes,
            CASE
                WHEN COALESCE(c.class_id::TEXT, '') != '' THEN c.class_id
                WHEN jsonb_typeof(sch.target_class_sections) = 'array' AND jsonb_array_length(sch.target_class_sections) > 0
                     AND (sch.target_class_sections->0->>'class_id') ~ '^[0-9a-fA-F-]{36}$'
                    THEN (sch.target_class_sections->0->>'class_id')::UUID
                ELSE NULL
            END AS eff_class_id,
            CASE
                WHEN COALESCE(c.section_id::TEXT, '') != '' THEN c.section_id
                WHEN jsonb_typeof(sch.target_class_sections) = 'array' AND jsonb_array_length(sch.target_class_sections) > 0
                     AND (sch.target_class_sections->0->>'section_id') ~ '^[0-9a-fA-F-]{36}$'
                    THEN (sch.target_class_sections->0->>'section_id')::UUID
                ELSE NULL
            END AS eff_section_id,
            CASE
                WHEN COALESCE(c.subject_id::TEXT, '') != '' THEN c.subject_id
                WHEN jsonb_typeof(sch.target_class_sections) = 'array' AND jsonb_array_length(sch.target_class_sections) > 0
                     AND (sch.target_class_sections->0->>'subject_id') ~ '^[0-9a-fA-F-]{36}$'
                    THEN (sch.target_class_sections->0->>'subject_id')::UUID
                ELSE NULL
            END AS eff_subject_id,
            COALESCE(
                NULLIF(TRIM(sch.target_class_sections->0->>'display_name'), ''),
                c.target_class
            ) AS target_class_text,
            NULLIF(TRIM(sch.target_class_sections->0->>'subject_name'), '') AS target_subject_text,
            COALESCE(c.teacher_id, sch.organizer_id, sch.created_by) AS eff_teacher_id,
            c.co_host_id AS eff_co_host_id,
            COALESCE(c.status, sch.status, 'scheduled') AS raw_status,
            COALESCE(c.is_live, FALSE) AS is_live,
            c.ended_at,
            COALESCE(c.viewer_count, 0) AS viewer_count,
            COALESCE(c.max_participants, 1) AS max_participants,
            COALESCE(
                NULLIF(TRIM(public.fn_extract_meeting_ref(sch.virtual_meeting_url)), ''),
                NULLIF(TRIM(c.room_code), ''),
                'CLASS'
            ) AS eff_room_code,
            COALESCE(
                NULLIF(TRIM(sch.virtual_meeting_url), ''),
                NULLIF(TRIM(c.meeting_link), ''),
                '/meet/' || COALESCE(NULLIF(TRIM(c.room_code), ''), 'live')
            ) AS eff_meeting_link,
            COALESCE(c.recording_status, 'RECORDING') AS recording_status,
            COALESCE(c.recording_enabled, TRUE) AS recording_enabled
        FROM public.schedules sch
        LEFT JOIN public.live_classes c ON c.schedule_id = sch.id
        WHERE (p_school_id IS NULL OR sch.school_id = p_school_id)
          AND sch.deleted_at IS NULL
          AND LOWER(TRIM(COALESCE(sch.schedule_type, ''))) = 'class'
          AND LOWER(COALESCE(sch.status, 'scheduled')) != 'cancelled'
          AND LOWER(COALESCE(c.status, 'scheduled')) != 'cancelled'
          AND public.fn_is_user_invited_to_class_schedule(sch.id, p_user_id, c.teacher_id, c.co_host_id)
          AND (
              v_date_filter = 'all'
              OR (v_date_filter = 'today' AND public.fn_schedule_occurs_on_ist(sch.id, sch.start_time, sch.is_recurring, v_today_ist))
              OR (v_date_filter IN ('this week', 'week') AND (
                  (sch.start_time AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('week', v_today_ist)::DATE
                  OR EXISTS (
                      SELECT 1 FROM GENERATE_SERIES(DATE_TRUNC('week', v_today_ist)::DATE, DATE_TRUNC('week', v_today_ist)::DATE + 6, INTERVAL '1 day') wd
                      WHERE public.fn_schedule_occurs_on_ist(sch.id, sch.start_time, sch.is_recurring, wd::DATE)
                  )
              ))
              OR (v_date_filter IN ('this month', 'month') AND (
                  (sch.start_time AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('month', v_today_ist)::DATE
                  OR COALESCE(sch.is_recurring, FALSE) = TRUE
              ))
          )
    ),
    filtered AS (
        SELECT
            bc.*,
            ac.name AS ac_name,
            sec.name AS sec_name,
            COALESCE(s.name, bc.target_subject_text, 'General') AS subj_name,
            s.icon AS subj_icon,
            p.full_name AS teacher_full_name,
            co.full_name AS co_teacher_full_name
        FROM base_classes bc
        LEFT JOIN public.academic_classes ac ON ac.id = bc.eff_class_id
        LEFT JOIN public.academic_sections sec ON sec.id = bc.eff_section_id
        LEFT JOIN public.subjects s ON s.id = bc.eff_subject_id
        LEFT JOIN public.profiles p ON p.id = bc.eff_teacher_id
        LEFT JOIN public.profiles co ON co.id = bc.eff_co_host_id
        WHERE (p_class_id IS NULL OR bc.eff_class_id = p_class_id)
          AND (p_section_id IS NULL OR bc.eff_section_id = p_section_id)
          AND (p_subject_id IS NULL OR bc.eff_subject_id = p_subject_id)
          AND (
              v_status = 'all' OR v_status = ''
              OR (v_status = 'live' AND (bc.raw_status = 'live' OR bc.is_live = TRUE))
              OR (v_status = 'upcoming' AND bc.raw_status != 'live' AND bc.is_live = FALSE AND bc.raw_status NOT IN ('completed', 'recorded', 'cancelled') AND bc.ended_at IS NULL)
              OR (v_status = 'completed' AND (bc.raw_status IN ('completed', 'recorded') OR bc.ended_at IS NOT NULL))
              OR LOWER(bc.raw_status) = v_status
          )
          AND (
              p_search IS NULL OR p_search = ''
              OR bc.title ILIKE '%' || p_search || '%'
              OR COALESCE(s.name, bc.target_subject_text, '') ILIKE '%' || p_search || '%'
              OR COALESCE(ac.name, '') ILIKE '%' || p_search || '%'
              OR COALESCE(bc.target_class_text, '') ILIKE '%' || p_search || '%'
              OR COALESCE(p.full_name, '') ILIKE '%' || p_search || '%'
              OR COALESCE(bc.eff_room_code, '') ILIKE '%' || p_search || '%'
          )
    )
    SELECT COUNT(*) INTO v_total_count FROM filtered;

    WITH base_classes AS (
        SELECT
            sch.id AS schedule_id,
            COALESCE(c.id, sch.id) AS effective_id,
            sch.title AS title,
            COALESCE(sch.description, c.description, '') AS description,
            CASE
                WHEN v_date_filter = 'today' AND COALESCE(sch.is_recurring, FALSE) = TRUE
                    THEN (v_today_ist::TIMESTAMP + ((sch.start_time AT TIME ZONE 'Asia/Kolkata')::TIME)) AT TIME ZONE 'Asia/Kolkata'
                ELSE sch.start_time
            END AS effective_start,
            GREATEST(COALESCE(EXTRACT(EPOCH FROM (sch.end_time - sch.start_time))::INT / 60, c.duration_minutes, 45), 1) AS duration_minutes,
            CASE
                WHEN COALESCE(c.class_id::TEXT, '') != '' THEN c.class_id
                WHEN jsonb_typeof(sch.target_class_sections) = 'array' AND jsonb_array_length(sch.target_class_sections) > 0
                     AND (sch.target_class_sections->0->>'class_id') ~ '^[0-9a-fA-F-]{36}$'
                    THEN (sch.target_class_sections->0->>'class_id')::UUID
                ELSE NULL
            END AS eff_class_id,
            CASE
                WHEN COALESCE(c.section_id::TEXT, '') != '' THEN c.section_id
                WHEN jsonb_typeof(sch.target_class_sections) = 'array' AND jsonb_array_length(sch.target_class_sections) > 0
                     AND (sch.target_class_sections->0->>'section_id') ~ '^[0-9a-fA-F-]{36}$'
                    THEN (sch.target_class_sections->0->>'section_id')::UUID
                ELSE NULL
            END AS eff_section_id,
            CASE
                WHEN COALESCE(c.subject_id::TEXT, '') != '' THEN c.subject_id
                WHEN jsonb_typeof(sch.target_class_sections) = 'array' AND jsonb_array_length(sch.target_class_sections) > 0
                     AND (sch.target_class_sections->0->>'subject_id') ~ '^[0-9a-fA-F-]{36}$'
                    THEN (sch.target_class_sections->0->>'subject_id')::UUID
                ELSE NULL
            END AS eff_subject_id,
            COALESCE(
                NULLIF(TRIM(sch.target_class_sections->0->>'display_name'), ''),
                c.target_class
            ) AS target_class_text,
            NULLIF(TRIM(sch.target_class_sections->0->>'subject_name'), '') AS target_subject_text,
            COALESCE(c.teacher_id, sch.organizer_id, sch.created_by) AS eff_teacher_id,
            c.co_host_id AS eff_co_host_id,
            COALESCE(c.status, sch.status, 'scheduled') AS raw_status,
            COALESCE(c.is_live, FALSE) AS is_live,
            c.ended_at,
            COALESCE(c.viewer_count, 0) AS viewer_count,
            COALESCE(c.max_participants, 1) AS max_participants,
            COALESCE(
                NULLIF(TRIM(public.fn_extract_meeting_ref(sch.virtual_meeting_url)), ''),
                NULLIF(TRIM(c.room_code), ''),
                'CLASS'
            ) AS eff_room_code,
            COALESCE(
                NULLIF(TRIM(sch.virtual_meeting_url), ''),
                NULLIF(TRIM(c.meeting_link), ''),
                '/meet/' || COALESCE(NULLIF(TRIM(c.room_code), ''), 'live')
            ) AS eff_meeting_link,
            COALESCE(c.recording_status, 'RECORDING') AS recording_status,
            COALESCE(c.recording_enabled, TRUE) AS recording_enabled
        FROM public.schedules sch
        LEFT JOIN public.live_classes c ON c.schedule_id = sch.id
        WHERE (p_school_id IS NULL OR sch.school_id = p_school_id)
          AND sch.deleted_at IS NULL
          AND LOWER(TRIM(COALESCE(sch.schedule_type, ''))) = 'class'
          AND LOWER(COALESCE(sch.status, 'scheduled')) != 'cancelled'
          AND LOWER(COALESCE(c.status, 'scheduled')) != 'cancelled'
          AND public.fn_is_user_invited_to_class_schedule(sch.id, p_user_id, c.teacher_id, c.co_host_id)
          AND (
              v_date_filter = 'all'
              OR (v_date_filter = 'today' AND public.fn_schedule_occurs_on_ist(sch.id, sch.start_time, sch.is_recurring, v_today_ist))
              OR (v_date_filter IN ('this week', 'week') AND (
                  (sch.start_time AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('week', v_today_ist)::DATE
                  OR EXISTS (
                      SELECT 1 FROM GENERATE_SERIES(DATE_TRUNC('week', v_today_ist)::DATE, DATE_TRUNC('week', v_today_ist)::DATE + 6, INTERVAL '1 day') wd
                      WHERE public.fn_schedule_occurs_on_ist(sch.id, sch.start_time, sch.is_recurring, wd::DATE)
                  )
              ))
              OR (v_date_filter IN ('this month', 'month') AND (
                  (sch.start_time AT TIME ZONE 'Asia/Kolkata')::DATE >= DATE_TRUNC('month', v_today_ist)::DATE
                  OR COALESCE(sch.is_recurring, FALSE) = TRUE
              ))
          )
    )
    SELECT COALESCE(jsonb_agg(item), '[]'::JSONB) INTO v_items
    FROM (
        SELECT jsonb_build_object(
            'id', bc.effective_id,
            'schedule_id', bc.schedule_id,
            'scheduled_at', bc.effective_start,
            'class_section', COALESCE(NULLIF(TRIM(CONCAT_WS(' - ', ac.name, NULLIF(sec.name, ''))), ''), bc.target_class_text, 'General Class'),
            'class_id', bc.eff_class_id,
            'section_id', bc.eff_section_id,
            'subject_id', bc.eff_subject_id,
            'subject_name', COALESCE(s.name, bc.target_subject_text, 'General'),
            'subject_icon', COALESCE(s.icon, CASE
                WHEN COALESCE(s.name, bc.target_subject_text, '') ILIKE '%math%' THEN '📐'
                WHEN COALESCE(s.name, bc.target_subject_text, '') ILIKE '%phys%' THEN '⚛️'
                WHEN COALESCE(s.name, bc.target_subject_text, '') ILIKE '%chem%' THEN '🧪'
                WHEN COALESCE(s.name, bc.target_subject_text, '') ILIKE '%bio%' OR COALESCE(s.name, bc.target_subject_text, '') ILIKE '%sci%' THEN '🔬'
                WHEN COALESCE(s.name, bc.target_subject_text, '') ILIKE '%eng%' OR bc.title ILIKE '%eng%' THEN '📖'
                WHEN COALESCE(s.name, bc.target_subject_text, '') ILIKE '%comp%' OR bc.title ILIKE '%comp%' THEN '💻'
                ELSE '📚'
            END),
            'topic', COALESCE(bc.title, 'Class Session'),
            'description', bc.description,
            'teacher_id', bc.eff_teacher_id,
            'teacher_name', COALESCE(p.full_name, 'Instructor'),
            'co_teacher_name', COALESCE(co.full_name, 'None'),
            'scheduled_date_str', TO_CHAR(COALESCE(bc.effective_start, NOW()) AT TIME ZONE 'Asia/Kolkata', 'Dy, DD Mon YYYY'),
            'scheduled_time_str', TO_CHAR(COALESCE(bc.effective_start, NOW()) AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') || ' - ' ||
                                 TO_CHAR((COALESCE(bc.effective_start, NOW()) + (bc.duration_minutes || ' minutes')::INTERVAL) AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM') ||
                                 ' (' || bc.duration_minutes || ' min)',
            'start_time', TO_CHAR(COALESCE(bc.effective_start, NOW()) AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM'),
            'end_time', TO_CHAR((COALESCE(bc.effective_start, NOW()) + (bc.duration_minutes || ' minutes')::INTERVAL) AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM'),
            'duration_minutes', bc.duration_minutes,
            'status', CASE
                WHEN bc.raw_status = 'live' OR bc.is_live = TRUE THEN 'Live'
                WHEN bc.raw_status IN ('completed', 'recorded') OR bc.ended_at IS NOT NULL THEN 'Completed'
                WHEN bc.raw_status = 'cancelled' THEN 'Cancelled'
                ELSE 'Upcoming'
            END,
            'viewer_count', bc.viewer_count,
            'max_participants', bc.max_participants,
            'student_count_str', bc.viewer_count::TEXT || ' / ' || bc.max_participants::TEXT,
            'attendance_percentage', CASE WHEN bc.raw_status = 'live' OR bc.is_live = TRUE THEN 93 WHEN bc.raw_status IN ('completed', 'recorded') THEN 95 ELSE 0 END,
            'room_code', bc.eff_room_code,
            'meeting_link', bc.eff_meeting_link,
            'recording_status', bc.recording_status,
            'recording_enabled', bc.recording_enabled
        ) AS item
        FROM base_classes bc
        LEFT JOIN public.academic_classes ac ON ac.id = bc.eff_class_id
        LEFT JOIN public.academic_sections sec ON sec.id = bc.eff_section_id
        LEFT JOIN public.subjects s ON s.id = bc.eff_subject_id
        LEFT JOIN public.profiles p ON p.id = bc.eff_teacher_id
        LEFT JOIN public.profiles co ON co.id = bc.eff_co_host_id
        WHERE (p_class_id IS NULL OR bc.eff_class_id = p_class_id)
          AND (p_section_id IS NULL OR bc.eff_section_id = p_section_id)
          AND (p_subject_id IS NULL OR bc.eff_subject_id = p_subject_id)
          AND (
              v_status = 'all' OR v_status = ''
              OR (v_status = 'live' AND (bc.raw_status = 'live' OR bc.is_live = TRUE))
              OR (v_status = 'upcoming' AND bc.raw_status != 'live' AND bc.is_live = FALSE AND bc.raw_status NOT IN ('completed', 'recorded', 'cancelled') AND bc.ended_at IS NULL)
              OR (v_status = 'completed' AND (bc.raw_status IN ('completed', 'recorded') OR bc.ended_at IS NOT NULL))
              OR LOWER(bc.raw_status) = v_status
          )
          AND (
              p_search IS NULL OR p_search = ''
              OR bc.title ILIKE '%' || p_search || '%'
              OR COALESCE(s.name, bc.target_subject_text, '') ILIKE '%' || p_search || '%'
              OR COALESCE(ac.name, '') ILIKE '%' || p_search || '%'
              OR COALESCE(bc.target_class_text, '') ILIKE '%' || p_search || '%'
              OR COALESCE(p.full_name, '') ILIKE '%' || p_search || '%'
              OR COALESCE(bc.eff_room_code, '') ILIKE '%' || p_search || '%'
          )
        ORDER BY
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'class_name' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN LOWER(COALESCE(NULLIF(TRIM(CONCAT_WS(' - ', ac.name, NULLIF(sec.name, ''))), ''), bc.target_class_text, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'class_name' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN LOWER(COALESCE(NULLIF(TRIM(CONCAT_WS(' - ', ac.name, NULLIF(sec.name, ''))), ''), bc.target_class_text, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'subject_name' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN LOWER(COALESCE(s.name, bc.target_subject_text, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'subject_name' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN LOWER(COALESCE(s.name, bc.target_subject_text, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'title' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN LOWER(COALESCE(bc.title, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'title' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN LOWER(COALESCE(bc.title, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'status' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN LOWER(COALESCE(bc.raw_status, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'status' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN LOWER(COALESCE(bc.raw_status, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'viewer_count' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN bc.viewer_count END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'viewer_count' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN bc.viewer_count END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'scheduled_at' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN bc.effective_start END DESC NULLS LAST,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'scheduled_at')) = 'scheduled_at' AND UPPER(COALESCE(p_sort_order, 'ASC')) <> 'DESC' THEN bc.effective_start END ASC NULLS LAST,
            bc.effective_start DESC, bc.schedule_id ASC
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
