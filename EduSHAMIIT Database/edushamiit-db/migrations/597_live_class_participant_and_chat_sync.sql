-- ============================================================================
-- Migration 597: Live Class Real-Time Participant & Chat Consistency
--   1. Registers/updates joining users in public.live_class_participants via
--      sp_register_live_class_participant and marks leave via
--      sp_leave_live_class_participant.
--   2. Fixes sp_authorize_meeting_join so ONLY the session host (teacher_id)
--      or host-starter gets is_host=TRUE, and every joining user is persisted in
--      live_class_participants so all participants see each other consistently.
--   3. Adds sp_save_live_class_chat_message & sp_get_live_class_chat_history
--      so chat messages persist and sync across all users in the meeting.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.sp_register_live_class_participant(
    p_live_class_id UUID,
    p_user_id UUID,
    p_school_id UUID DEFAULT NULL,
    p_role TEXT DEFAULT 'student'
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_teacher_id UUID;
    v_school_id UUID;
    v_part_role TEXT;
    v_existing_id UUID;
BEGIN
    SELECT teacher_id, school_id INTO v_teacher_id, v_school_id
    FROM public.live_classes
    WHERE id = p_live_class_id
    LIMIT 1;

    IF v_school_id IS NULL THEN
        v_school_id := p_school_id;
    END IF;

    IF p_user_id = v_teacher_id THEN
        v_part_role := 'host';
    ELSE
        v_part_role := COALESCE(NULLIF(LOWER(TRIM(p_role)), ''), 'student');
    END IF;

    SELECT id INTO v_existing_id
    FROM public.live_class_participants
    WHERE live_class_id = p_live_class_id
      AND user_id = p_user_id
      AND leave_time IS NULL
    ORDER BY join_time DESC NULLS LAST
    LIMIT 1;

    IF v_existing_id IS NOT NULL THEN
        UPDATE public.live_class_participants
        SET participant_role = v_part_role,
            attendance_status = 'Present',
            updated_at = NOW()
        WHERE id = v_existing_id;
    ELSE
        INSERT INTO public.live_class_participants (
            live_class_id, user_id, school_id, participant_role,
            join_time, first_join_at, attendance_status,
            is_hand_raised, is_mic_muted, is_cam_off, connection_quality,
            created_by, updated_by
        ) VALUES (
            p_live_class_id, p_user_id, v_school_id, v_part_role,
            NOW(), NOW(), 'Present',
            FALSE, TRUE, TRUE, 'excellent',
            p_user_id, p_user_id
        );
    END IF;
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_leave_live_class_participant(
    p_live_class_id UUID,
    p_user_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
    UPDATE public.live_class_participants
    SET leave_time = NOW(),
        last_leave_at = NOW(),
        duration = GREATEST(COALESCE(EXTRACT(EPOCH FROM (NOW() - join_time))::INT, 0), 0),
        updated_by = p_user_id,
        updated_at = NOW()
    WHERE live_class_id = p_live_class_id
      AND user_id = p_user_id
      AND leave_time IS NULL;
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_save_live_class_chat_message(
    p_live_class_id UUID,
    p_sender_id UUID,
    p_message TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_id UUID;
    v_created_at TIMESTAMPTZ;
    v_sender_name TEXT;
    v_sender_role TEXT;
BEGIN
    INSERT INTO public.live_class_chats (live_class_id, sender_id, message)
    VALUES (p_live_class_id, p_sender_id, p_message)
    RETURNING id, created_at INTO v_id, v_created_at;

    SELECT COALESCE(NULLIF(TRIM(full_name), ''), 'User'), COALESCE(NULLIF(TRIM(role), ''), 'student')
    INTO v_sender_name, v_sender_role
    FROM public.profiles
    WHERE id = p_sender_id
    LIMIT 1;

    RETURN jsonb_build_object(
        'id', v_id,
        'live_class_id', p_live_class_id,
        'sender_id', p_sender_id,
        'sender_name', COALESCE(v_sender_name, 'User'),
        'sender_role', COALESCE(v_sender_role, 'student'),
        'text', p_message,
        'message', p_message,
        'time', v_created_at,
        'created_at', v_created_at
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_get_live_class_chat_history(
    p_live_class_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_chats JSONB := '[]'::JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', c.id,
            'live_class_id', c.live_class_id,
            'sender_id', c.sender_id,
            'sender_name', COALESCE(NULLIF(TRIM(p.full_name), ''), 'User'),
            'sender_role', COALESCE(NULLIF(TRIM(p.role), ''), 'student'),
            'text', c.message,
            'message', c.message,
            'time', c.created_at,
            'created_at', c.created_at
        ) ORDER BY c.created_at ASC
    ), '[]'::JSONB)
    INTO v_chats
    FROM public.live_class_chats c
    LEFT JOIN public.profiles p ON p.id = c.sender_id
    WHERE c.live_class_id = p_live_class_id;

    RETURN v_chats;
END;
$$;


DROP FUNCTION IF EXISTS public.sp_authorize_meeting_join(TEXT, UUID, UUID, TEXT, BOOLEAN);

CREATE OR REPLACE FUNCTION public.sp_authorize_meeting_join(
    p_school_id UUID,
    p_user_id UUID,
    p_user_role TEXT,
    p_meeting_ref TEXT,
    p_start_if_host BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_ref TEXT := public.fn_extract_meeting_ref(p_meeting_ref);
    v_lc RECORD;
    v_role TEXT := LOWER(TRIM(COALESCE(p_user_role, 'student')));
    v_authorized BOOLEAN := FALSE;
    v_is_host BOOLEAN := FALSE;
    v_curr_status TEXT;
    v_is_live BOOLEAN;
    v_room_code TEXT;
    v_meeting_link TEXT;
    v_vis TEXT := '';
    v_active_count INT := 0;
    v_sched RECORD;
BEGIN
    IF p_user_id IS NULL OR p_school_id IS NULL THEN
        RETURN jsonb_build_object(
            'authorized', FALSE,
            'http_status', 401,
            'error', 'Authentication and organization context required.'
        );
    END IF;

    IF v_ref = '' THEN
        RETURN jsonb_build_object(
            'authorized', FALSE,
            'http_status', 404,
            'error', 'Invalid meeting link or code.'
        );
    END IF;

    SELECT
        lc.*,
        COALESCE(s.name, 'General') AS subject_name,
        COALESCE(s.icon, '📚') AS subject_icon,
        COALESCE(ac.name, '') AS class_name,
        COALESCE(sec.name, '') AS section_name,
        COALESCE(NULLIF(TRIM(CONCAT_WS(' - ', ac.name, NULLIF(sec.name, ''))), ''), lc.target_class, 'General Class') AS resolved_class_section,
        COALESCE(p.full_name, 'Instructor') AS teacher_name,
        COALESCE(p.role, 'teacher') AS teacher_role
    INTO v_lc
    FROM public.live_classes lc
    LEFT JOIN public.subjects s ON s.id = lc.subject_id
    LEFT JOIN public.academic_classes ac ON ac.id = lc.class_id
    LEFT JOIN public.academic_sections sec ON sec.id = lc.section_id
    LEFT JOIN public.profiles p ON p.id = lc.teacher_id
    WHERE (
        (v_ref ~ '^[0-9a-fA-F-]{36}$' AND lc.id = v_ref::UUID)
        OR LOWER(COALESCE(lc.room_code, '')) = LOWER(v_ref)
        OR LOWER(public.fn_extract_meeting_ref(lc.meeting_link)) = LOWER(v_ref)
    )
    ORDER BY (lc.school_id = p_school_id) DESC, lc.updated_at DESC NULLS LAST
    LIMIT 1;

    IF v_lc.id IS NULL THEN
        -- Fallback: resolve any Calendar schedule (Meeting, Training, Event, Class, etc.) using this /meet/<ref> Auto Link
        SELECT sch.*
        INTO v_sched
        FROM public.schedules sch
        WHERE sch.deleted_at IS NULL
          AND (
              LOWER(COALESCE(public.fn_extract_meeting_ref(sch.virtual_meeting_url), '')) = LOWER(v_ref)
              OR (v_ref ~ '^[0-9a-fA-F-]{36}$' AND sch.id = v_ref::UUID)
          )
        ORDER BY (sch.school_id = p_school_id) DESC, sch.updated_at DESC NULLS LAST
        LIMIT 1;

        IF v_sched.id IS NULL THEN
            RETURN jsonb_build_object(
                'authorized', FALSE,
                'http_status', 404,
                'error', 'Meeting not found.'
            );
        END IF;

        IF v_sched.school_id IS DISTINCT FROM p_school_id THEN
            RETURN jsonb_build_object(
                'authorized', FALSE,
                'http_status', 403,
                'error', 'Access denied: Outside organization users cannot join this meeting.'
            );
        END IF;

        -- Provision runtime live_classes session linked 1-to-1 to this Calendar schedule
        INSERT INTO public.live_classes (
            school_id, schedule_id, title, description,
            teacher_id, scheduled_at, duration_minutes,
            status, is_live, room_code, meeting_link,
            created_by, updated_by, created_at, updated_at
        ) VALUES (
            v_sched.school_id, v_sched.id, v_sched.title, COALESCE(v_sched.description, ''),
            COALESCE(v_sched.organizer_id, v_sched.created_by, p_user_id),
            v_sched.start_time,
            GREATEST(COALESCE(EXTRACT(EPOCH FROM (v_sched.end_time - v_sched.start_time))::INT / 60, 45), 5),
            CASE WHEN LOWER(COALESCE(v_sched.status, '')) = 'cancelled' THEN 'cancelled' ELSE 'scheduled' END,
            FALSE, v_ref, COALESCE(NULLIF(TRIM(v_sched.virtual_meeting_url), ''), '/meet/' || v_ref),
            COALESCE(v_sched.created_by, p_user_id), p_user_id, NOW(), NOW()
        )
        ON CONFLICT (schedule_id) WHERE schedule_id IS NOT NULL DO UPDATE
        SET room_code = COALESCE(NULLIF(TRIM(public.live_classes.room_code), ''), EXCLUDED.room_code),
            meeting_link = COALESCE(NULLIF(TRIM(public.live_classes.meeting_link), ''), EXCLUDED.meeting_link),
            updated_at = NOW();

        SELECT
            lc.*,
            COALESCE(s.name, INITCAP(COALESCE(v_sched.schedule_type, 'Meeting'))) AS subject_name,
            COALESCE(s.icon, '📚') AS subject_icon,
            COALESCE(ac.name, '') AS class_name,
            COALESCE(sec.name, '') AS section_name,
            COALESCE(NULLIF(TRIM(CONCAT_WS(' - ', ac.name, NULLIF(sec.name, ''))), ''), lc.target_class, INITCAP(COALESCE(v_sched.schedule_type, 'Meeting'))) AS resolved_class_section,
            COALESCE(p.full_name, 'Organizer') AS teacher_name,
            COALESCE(p.role, 'teacher') AS teacher_role
        INTO v_lc
        FROM public.live_classes lc
        LEFT JOIN public.subjects s ON s.id = lc.subject_id
        LEFT JOIN public.academic_classes ac ON ac.id = lc.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = lc.section_id
        LEFT JOIN public.profiles p ON p.id = lc.teacher_id
        WHERE lc.schedule_id = v_sched.id
        LIMIT 1;
    END IF;

    IF v_lc.school_id IS DISTINCT FROM p_school_id THEN
        RETURN jsonb_build_object(
            'authorized', FALSE,
            'http_status', 403,
            'error', 'Access denied: Outside organization users cannot join this meeting.'
        );
    END IF;

    IF v_lc.schedule_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.schedules sch_del
        WHERE sch_del.id = v_lc.schedule_id AND sch_del.deleted_at IS NOT NULL
    ) THEN
        RETURN jsonb_build_object(
            'authorized', FALSE,
            'http_status', 404,
            'error', 'This meeting has been deleted.'
        );
    END IF;

    IF LOWER(COALESCE(v_lc.status, '')) = 'cancelled' THEN
        RETURN jsonb_build_object(
            'authorized', FALSE,
            'http_status', 403,
            'error', 'This meeting has been cancelled.'
        );
    END IF;

    IF v_lc.schedule_id IS NOT NULL THEN
        SELECT LOWER(COALESCE(sch.visibility, '')) INTO v_vis
        FROM public.schedules sch
        WHERE sch.id = v_lc.schedule_id AND sch.school_id = p_school_id AND sch.deleted_at IS NULL
        LIMIT 1;
    END IF;

    IF v_role IN ('admin', 'super_admin', 'superadmin', 'owner', 'director', 'principal', 'academic_admin', 'teacher_admin') THEN
        v_authorized := TRUE;
        v_is_host := (p_user_id = v_lc.teacher_id) OR p_start_if_host;
    ELSIF v_role = 'teacher' THEN
        v_is_host := (p_user_id = v_lc.teacher_id) OR (p_start_if_host AND p_user_id IN (v_lc.teacher_id, v_lc.co_host_id, v_lc.created_by));
        IF v_vis != 'private' OR p_user_id IN (v_lc.teacher_id, v_lc.co_host_id, v_lc.created_by) THEN
            v_authorized := TRUE;
        ELSIF v_lc.schedule_id IS NOT NULL AND public.fn_is_user_invited_to_class_schedule(v_lc.schedule_id, p_user_id, v_lc.teacher_id, v_lc.co_host_id) THEN
            v_authorized := TRUE;
        END IF;
    ELSE
        -- Any authenticated user in the same organization can join via meeting link (unless visibility is 'private')
        IF v_vis != 'private' THEN
            v_authorized := TRUE;
        ELSIF v_lc.schedule_id IS NOT NULL AND public.fn_is_user_invited_to_class_schedule(v_lc.schedule_id, p_user_id, v_lc.teacher_id, v_lc.co_host_id) THEN
            v_authorized := TRUE;
        END IF;
    END IF;

    IF NOT v_authorized THEN
        RETURN jsonb_build_object(
            'authorized', FALSE,
            'http_status', 403,
            'error', 'Access denied: This meeting is private and restricted to invited participants.'
        );
    END IF;

    v_curr_status := LOWER(TRIM(COALESCE(v_lc.status, 'scheduled')));
    v_is_live := COALESCE(v_lc.is_live, FALSE) OR (v_curr_status = 'live');

    IF p_start_if_host AND v_is_host AND v_curr_status IN ('scheduled', 'upcoming', 'recorded', 'completed') THEN
        UPDATE public.live_classes
        SET status = 'live',
            is_live = TRUE,
            actual_start_at = COALESCE(actual_start_at, NOW()),
            actual_end_at = NULL,
            updated_at = NOW()
        WHERE id = v_lc.id AND school_id = p_school_id;
        v_curr_status := 'live';
        v_is_live := TRUE;
    END IF;

    -- Register/refresh joining user in live_class_participants so ALL users see consistent participant list
    PERFORM public.sp_register_live_class_participant(v_lc.id, p_user_id, p_school_id, v_role);

    SELECT COUNT(*) INTO v_active_count
    FROM public.live_class_participants
    WHERE live_class_id = v_lc.id AND leave_time IS NULL;

    UPDATE public.live_classes
    SET viewer_count = GREATEST(v_active_count, 1),
        updated_at = NOW()
    WHERE id = v_lc.id;

    v_room_code := NULLIF(TRIM(COALESCE(v_lc.room_code, '')), '');
    IF v_room_code IS NULL THEN
        v_room_code := public.fn_generate_unique_meet_code();
        UPDATE public.live_classes SET room_code = v_room_code, updated_at = NOW() WHERE id = v_lc.id;
    END IF;

    v_meeting_link := NULLIF(TRIM(COALESCE(v_lc.meeting_link, '')), '');
    IF v_meeting_link IS NULL OR LOWER(v_meeting_link) LIKE '%meet.edushamiit.com%' THEN
        v_meeting_link := '/meet/' || v_room_code;
    END IF;

    RETURN jsonb_build_object(
        'authorized', TRUE,
        'http_status', 200,
        'is_host', v_is_host,
        'live_class_id', v_lc.id,
        'room_code', v_room_code,
        'session', jsonb_build_object(
            'id', v_lc.id,
            'title', COALESCE(v_lc.title, 'Live Class Session'),
            'description', COALESCE(v_lc.description, ''),
            'subject', COALESCE(v_lc.subject_name, 'General'),
            'subject_icon', COALESCE(v_lc.subject_icon, '📚'),
            'class_name', COALESCE(v_lc.class_name, ''),
            'section_name', COALESCE(v_lc.section_name, ''),
            'class_section', COALESCE(v_lc.resolved_class_section, 'General Class'),
            'teacher_id', v_lc.teacher_id,
            'teacher_name', COALESCE(v_lc.teacher_name, 'Instructor'),
            'teacher_role', COALESCE(v_lc.teacher_role, 'teacher'),
            'duration_minutes', COALESCE(v_lc.duration_minutes, 45),
            'status', CASE WHEN v_is_live THEN 'Live' ELSE INITCAP(v_curr_status) END,
            'is_live', v_is_live,
            'recording_status', COALESCE(v_lc.recording_status, 'IDLE'),
            'recording_enabled', COALESCE(v_lc.recording_enabled, TRUE),
            'room_code', v_room_code,
            'meeting_link', v_meeting_link,
            'viewer_count', GREATEST(v_active_count, COALESCE(v_lc.viewer_count, 0), 1),
            'max_participants', COALESCE(v_lc.max_participants, 1),
            'allow_student_mic', COALESCE(v_lc.allow_student_mic, TRUE),
            'allow_student_cam', COALESCE(v_lc.allow_student_cam, TRUE),
            'allow_student_share', COALESCE(v_lc.allow_student_share, FALSE),
            'allow_chat', COALESCE(v_lc.allow_chat, TRUE),
            'allow_reactions', COALESCE(v_lc.allow_reactions, TRUE),
            'waiting_room_enabled', COALESCE(v_lc.waiting_room_enabled, FALSE)
        )
    );
END;
$$;
