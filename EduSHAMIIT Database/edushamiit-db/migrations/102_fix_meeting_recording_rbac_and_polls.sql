-- ============================================================================
-- Migration 102: Fix Live Class Recording RBAC (Host & Co-Host Only),
-- Co-Host Role Persistence, & Question Upvote Session Context
-- ============================================================================

CREATE OR REPLACE FUNCTION public.sp_check_live_class_host_or_cohost(
    p_live_class_id uuid,
    p_user_id uuid,
    p_institute_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, vault, storage, extensions, pg_catalog
AS $$
DECLARE
    v_lc RECORD;
    v_is_host BOOLEAN := FALSE;
    v_is_co_host BOOLEAN := FALSE;
    v_started_by TEXT := 'Host';
BEGIN
    SELECT id, institute_id, teacher_id, co_host_id, created_by,
           COALESCE(recording_status, 'IDLE') AS recording_status,
           actual_start_at, updated_at
    INTO v_lc
    FROM public.live_classes
    WHERE id = p_live_class_id
    LIMIT 1;

    IF v_lc.id IS NULL THEN
        RETURN jsonb_build_object(
            'exists', FALSE,
            'authorized', FALSE,
            'is_host', FALSE,
            'is_co_host', FALSE,
            'can_record', FALSE
        );
    END IF;

    IF p_institute_id IS NOT NULL AND v_lc.institute_id IS DISTINCT FROM p_institute_id THEN
        RETURN jsonb_build_object(
            'exists', TRUE,
            'institute_match', FALSE,
            'authorized', FALSE,
            'is_host', FALSE,
            'is_co_host', FALSE,
            'can_record', FALSE
        );
    END IF;

    SELECT COALESCE(NULLIF(TRIM(pr.full_name), ''), 'Host')
    INTO v_started_by
    FROM public.profiles pr
    WHERE pr.id = p_user_id
    LIMIT 1;

    IF v_started_by IS NULL OR v_started_by = '' THEN
        v_started_by := 'Host';
    END IF;

    IF p_user_id = v_lc.teacher_id OR p_user_id = v_lc.created_by THEN
        v_is_host := TRUE;
    END IF;

    IF p_user_id = v_lc.co_host_id THEN
        v_is_co_host := TRUE;
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.live_class_participants lcp
        WHERE lcp.live_class_id = p_live_class_id
          AND lcp.leave_time IS NULL
          AND lcp.user_id = p_user_id
          AND LOWER(TRIM(COALESCE(NULLIF(lcp.participant_role, ''), lcp.role, ''))) = 'host'
    ) THEN
        v_is_host := TRUE;
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.live_class_participants lcp
        WHERE lcp.live_class_id = p_live_class_id
          AND lcp.leave_time IS NULL
          AND lcp.user_id = p_user_id
          AND LOWER(TRIM(COALESCE(NULLIF(lcp.participant_role, ''), lcp.role, ''))) IN ('co_host', 'co-host', 'cohost')
    ) THEN
        v_is_co_host := TRUE;
    END IF;

    RETURN jsonb_build_object(
        'exists', TRUE,
        'institute_match', TRUE,
        'authorized', (v_is_host OR v_is_co_host),
        'is_host', v_is_host,
        'is_co_host', v_is_co_host,
        'can_record', (v_is_host OR v_is_co_host),
        'recording_status', v_lc.recording_status,
        'actual_start_at', v_lc.actual_start_at,
        'updated_at', v_lc.updated_at,
        'started_by', v_started_by,
        'resolved_user_id', p_user_id
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_toggle_live_class_recording(
    p_session_id uuid,
    p_institute_id uuid,
    p_user_id uuid,
    p_action text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, vault, storage, extensions, pg_catalog
AS $$
DECLARE
    v_chk JSONB;
    v_curr_status TEXT;
    v_req_action TEXT := LOWER(TRIM(COALESCE(p_action, '')));
    v_want_stop BOOLEAN := FALSE;
    v_new_status TEXT;
    v_elapsed_sec INT := 60;
    v_start_ts TIMESTAMPTZ;
BEGIN
    v_chk := public.sp_check_live_class_host_or_cohost(p_session_id, p_user_id, p_institute_id);

    IF NOT COALESCE((v_chk->>'exists')::BOOLEAN, FALSE) OR NOT COALESCE((v_chk->>'institute_match')::BOOLEAN, TRUE) THEN
        RETURN jsonb_build_object('success', FALSE, 'http_status', 404, 'error', 'Session not found');
    END IF;

    IF NOT COALESCE((v_chk->>'can_record')::BOOLEAN, FALSE) THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'http_status', 403,
            'error', 'Only the host or co-host can start or stop recording.'
        );
    END IF;

    v_curr_status := UPPER(TRIM(COALESCE(v_chk->>'recording_status', 'IDLE')));
    IF v_req_action = 'start' THEN
        v_want_stop := FALSE;
    ELSIF v_req_action = 'stop' THEN
        v_want_stop := TRUE;
    ELSE
        v_want_stop := v_curr_status IN ('RECORDING', 'ACTIVE');
    END IF;

    IF v_want_stop THEN
        v_new_status := 'COMPLETED';
        v_start_ts := COALESCE((v_chk->>'updated_at')::TIMESTAMPTZ, (v_chk->>'actual_start_at')::TIMESTAMPTZ);
        IF v_start_ts IS NOT NULL THEN
            v_elapsed_sec := GREATEST(60, FLOOR(EXTRACT(EPOCH FROM (NOW() - v_start_ts)))::INT);
        END IF;

        UPDATE public.live_classes
        SET recording_status = 'COMPLETED',
            updated_at = NOW()
        WHERE id = p_session_id AND institute_id = p_institute_id;
    ELSE
        v_new_status := 'RECORDING';
        UPDATE public.live_classes
        SET recording_status = 'RECORDING',
            recording_enabled = TRUE,
            updated_at = NOW()
        WHERE id = p_session_id AND institute_id = p_institute_id;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'http_status', 200,
        'previous_status', v_curr_status,
        'recording_status', v_new_status,
        'is_recording', (v_new_status = 'RECORDING'),
        'elapsed_seconds', v_elapsed_sec,
        'started_by', COALESCE(v_chk->>'started_by', 'Host'),
        'started_by_id', COALESCE(p_user_id::TEXT, '')
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_reassign_live_class_host(
    p_institute_id uuid,
    p_user_id uuid,
    p_session_id uuid,
    p_target_user_id uuid,
    p_role character varying DEFAULT 'host'::character varying
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, vault, storage, extensions, pg_catalog
AS $$
DECLARE
    v_role TEXT := LOWER(TRIM(COALESCE(p_role, 'host')));
BEGIN
    IF v_role IN ('co_host', 'co-host', 'cohost') THEN
        v_role := 'co_host';
        UPDATE public.live_classes
        SET co_host_id = p_target_user_id, updated_at = NOW()
        WHERE id = p_session_id AND institute_id = p_institute_id;
    ELSIF v_role IN ('revoke', 'student', 'participant', 'attendee') THEN
        v_role := 'student';
        UPDATE public.live_classes
        SET co_host_id = CASE WHEN co_host_id = p_target_user_id THEN NULL ELSE co_host_id END,
            updated_at = NOW()
        WHERE id = p_session_id AND institute_id = p_institute_id;
    ELSE
        v_role := 'host';
        UPDATE public.live_classes
        SET teacher_id = p_target_user_id, updated_at = NOW()
        WHERE id = p_session_id AND institute_id = p_institute_id;
    END IF;

    UPDATE public.live_class_participants
    SET participant_role = v_role,
        role = v_role,
        updated_at = NOW()
    WHERE live_class_id = p_session_id
      AND user_id = p_target_user_id
      AND leave_time IS NULL;

    RETURN jsonb_build_object(
        'success', TRUE,
        'role', v_role,
        'target_user_id', p_target_user_id,
        'message', 'Host role updated successfully'
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_register_live_class_participant(
    p_live_class_id uuid,
    p_user_id uuid,
    p_institute_id uuid DEFAULT NULL::uuid,
    p_role text DEFAULT 'student'::text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, vault, storage, extensions, pg_catalog
AS $$
DECLARE
    v_teacher_id UUID;
    v_co_host_id UUID;
    v_institute_id UUID;
    v_part_role TEXT;
    v_existing_id UUID;
    v_existing_role TEXT;
BEGIN
    SELECT teacher_id, co_host_id, institute_id
    INTO v_teacher_id, v_co_host_id, v_institute_id
    FROM public.live_classes
    WHERE id = p_live_class_id
    LIMIT 1;

    IF v_institute_id IS NULL THEN
        v_institute_id := p_institute_id;
    END IF;

    SELECT id, LOWER(TRIM(COALESCE(NULLIF(participant_role, ''), role, '')))
    INTO v_existing_id, v_existing_role
    FROM public.live_class_participants
    WHERE live_class_id = p_live_class_id
      AND user_id = p_user_id
      AND leave_time IS NULL
    ORDER BY join_time DESC NULLS LAST
    LIMIT 1;

    IF p_user_id = v_teacher_id THEN
        v_part_role := 'host';
    ELSIF p_user_id = v_co_host_id OR v_existing_role IN ('host', 'co_host', 'co-host') THEN
        v_part_role := CASE WHEN v_existing_role = 'host' THEN 'host' ELSE 'co_host' END;
    ELSE
        v_part_role := COALESCE(NULLIF(LOWER(TRIM(p_role)), ''), 'student');
    END IF;

    IF v_existing_id IS NOT NULL THEN
        UPDATE public.live_class_participants
        SET participant_role = v_part_role,
            role = v_part_role,
            attendance_status = 'Present',
            updated_at = NOW()
        WHERE id = v_existing_id;
    ELSE
        INSERT INTO public.live_class_participants (
            live_class_id, user_id, institute_id, participant_role, role,
            join_time, first_join_at, attendance_status,
            is_hand_raised, is_mic_muted, is_cam_off, connection_quality,
            created_by, updated_by
        ) VALUES (
            p_live_class_id, p_user_id, v_institute_id, v_part_role, v_part_role,
            NOW(), NOW(), 'Present',
            FALSE, TRUE, TRUE, 'excellent',
            p_user_id, p_user_id
        );
    END IF;
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_upvote_live_class_question(
    p_question_id uuid,
    p_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, vault, storage, extensions, pg_catalog
AS $$
DECLARE
    v_new_votes INT;
    v_has_voted BOOLEAN;
    v_session_id UUID;
BEGIN
    SELECT session_id INTO v_session_id
    FROM public.live_class_questions
    WHERE id = p_question_id
    LIMIT 1;

    IF EXISTS (
        SELECT 1 FROM public.live_class_question_votes
        WHERE question_id = p_question_id AND user_id = p_user_id
    ) THEN
        DELETE FROM public.live_class_question_votes
        WHERE question_id = p_question_id AND user_id = p_user_id;
        v_has_voted := FALSE;
    ELSE
        INSERT INTO public.live_class_question_votes (question_id, user_id, created_at)
        VALUES (p_question_id, p_user_id, NOW())
        ON CONFLICT (question_id, user_id) DO NOTHING;
        v_has_voted := TRUE;
    END IF;

    SELECT COUNT(*) INTO v_new_votes
    FROM public.live_class_question_votes
    WHERE question_id = p_question_id;

    UPDATE public.live_class_questions
    SET upvotes_count = v_new_votes, updated_at = NOW()
    WHERE id = p_question_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'question_id', p_question_id,
        'session_id', v_session_id,
        'upvotes', v_new_votes,
        'has_upvoted', v_has_voted
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_authorize_meeting_join(
    p_institute_id uuid,
    p_user_id uuid,
    p_user_role text,
    p_meeting_ref text,
    p_start_if_host boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, vault, storage, extensions, pg_catalog
AS $$
DECLARE
    v_ref TEXT := public.fn_extract_meeting_ref(p_meeting_ref);
    v_lc RECORD;
    v_role TEXT := LOWER(TRIM(COALESCE(p_user_role, 'student')));
    v_authorized BOOLEAN := FALSE;
    v_is_host BOOLEAN := FALSE;
    v_is_co_host BOOLEAN := FALSE;
    v_curr_status TEXT;
    v_is_live BOOLEAN;
    v_room_code TEXT;
    v_meeting_link TEXT;
    v_vis TEXT := '';
    v_active_count INT := 0;
    v_sched RECORD;
BEGIN
    IF p_user_id IS NULL OR p_institute_id IS NULL THEN
        RETURN jsonb_build_object('authorized', FALSE, 'http_status', 401, 'error', 'Authentication and organization context required.');
    END IF;

    IF v_ref = '' THEN
        RETURN jsonb_build_object('authorized', FALSE, 'http_status', 404, 'error', 'Invalid meeting link or code.');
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
    ORDER BY (lc.institute_id = p_institute_id) DESC, lc.updated_at DESC NULLS LAST
    LIMIT 1;

    IF v_lc.id IS NULL THEN
        SELECT sch.*
        INTO v_sched
        FROM public.schedules sch
        WHERE sch.deleted_at IS NULL
          AND (
              LOWER(COALESCE(public.fn_extract_meeting_ref(sch.virtual_meeting_url), '')) = LOWER(v_ref)
              OR (v_ref ~ '^[0-9a-fA-F-]{36}$' AND sch.id = v_ref::UUID)
          )
        ORDER BY (sch.institute_id = p_institute_id) DESC, sch.updated_at DESC NULLS LAST
        LIMIT 1;

        IF v_sched.id IS NULL THEN
            RETURN jsonb_build_object('authorized', FALSE, 'http_status', 404, 'error', 'Meeting not found.');
        END IF;

        IF v_sched.institute_id IS DISTINCT FROM p_institute_id THEN
            RETURN jsonb_build_object('authorized', FALSE, 'http_status', 403, 'error', 'Access denied: Outside organization users cannot join this meeting.');
        END IF;

        INSERT INTO public.live_classes (
            institute_id, schedule_id, title, description,
            teacher_id, scheduled_at, duration_minutes,
            status, is_live, room_code, meeting_link,
            created_by, updated_by, created_at, updated_at
        ) VALUES (
            v_sched.institute_id, v_sched.id, v_sched.title, COALESCE(v_sched.description, ''),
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

    IF v_lc.institute_id IS DISTINCT FROM p_institute_id THEN
        RETURN jsonb_build_object('authorized', FALSE, 'http_status', 403, 'error', 'Access denied: Outside organization users cannot join this meeting.');
    END IF;

    IF v_lc.schedule_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.schedules sch_del WHERE sch_del.id = v_lc.schedule_id AND sch_del.deleted_at IS NOT NULL
    ) THEN
        RETURN jsonb_build_object('authorized', FALSE, 'http_status', 404, 'error', 'This meeting has been deleted.');
    END IF;

    IF LOWER(COALESCE(v_lc.status, '')) = 'cancelled' THEN
        RETURN jsonb_build_object('authorized', FALSE, 'http_status', 403, 'error', 'This meeting has been cancelled.');
    END IF;

    IF v_lc.schedule_id IS NOT NULL THEN
        SELECT LOWER(COALESCE(sch.visibility, '')) INTO v_vis
        FROM public.schedules sch
        WHERE sch.id = v_lc.schedule_id AND sch.deleted_at IS NULL
        LIMIT 1;
    END IF;

    v_is_host := (p_user_id = v_lc.teacher_id OR p_user_id = v_lc.created_by);
    v_is_co_host := (p_user_id = v_lc.co_host_id);

    IF NOT v_is_co_host AND EXISTS (
        SELECT 1 FROM public.live_class_participants lcp
        WHERE lcp.live_class_id = v_lc.id
          AND lcp.leave_time IS NULL
          AND lcp.user_id = p_user_id
          AND LOWER(TRIM(COALESCE(NULLIF(lcp.participant_role, ''), lcp.role, ''))) IN ('co_host', 'co-host', 'cohost')
    ) THEN
        v_is_co_host := TRUE;
    END IF;

    IF NOT v_is_host AND EXISTS (
        SELECT 1 FROM public.live_class_participants lcp
        WHERE lcp.live_class_id = v_lc.id
          AND lcp.leave_time IS NULL
          AND lcp.user_id = p_user_id
          AND LOWER(TRIM(COALESCE(NULLIF(lcp.participant_role, ''), lcp.role, ''))) = 'host'
    ) THEN
        v_is_host := TRUE;
    END IF;

    IF v_role IN ('admin', 'super_admin', 'superadmin', 'owner', 'principal', 'director', 'academic_admin', 'teacher_admin') THEN
        v_authorized := TRUE;
        v_is_host := v_is_host OR p_start_if_host;
    ELSIF v_role = 'teacher' THEN
        IF p_start_if_host AND (v_is_host OR v_is_co_host) THEN
            v_is_host := TRUE;
        END IF;
        IF v_vis != 'private' OR v_is_host OR v_is_co_host THEN
            v_authorized := TRUE;
        ELSIF v_lc.schedule_id IS NOT NULL AND public.fn_is_user_invited_to_class_schedule(v_lc.schedule_id, p_user_id, v_lc.teacher_id, v_lc.co_host_id) THEN
            v_authorized := TRUE;
        END IF;
    ELSE
        IF v_vis != 'private' OR v_is_host OR v_is_co_host THEN
            v_authorized := TRUE;
        ELSIF v_lc.schedule_id IS NOT NULL AND public.fn_is_user_invited_to_class_schedule(v_lc.schedule_id, p_user_id, v_lc.teacher_id, v_lc.co_host_id) THEN
            v_authorized := TRUE;
        END IF;
    END IF;

    IF NOT v_authorized THEN
        RETURN jsonb_build_object('authorized', FALSE, 'http_status', 403, 'error', 'Access denied: This meeting is private and restricted to invited participants.');
    END IF;

    v_curr_status := LOWER(TRIM(COALESCE(v_lc.status, 'scheduled')));
    v_is_live := COALESCE(v_lc.is_live, FALSE) OR (v_curr_status = 'live');

    IF p_start_if_host AND (v_is_host OR v_is_co_host) AND v_curr_status IN ('scheduled', 'upcoming', 'recorded', 'completed') THEN
        UPDATE public.live_classes
        SET status = 'live',
            is_live = TRUE,
            actual_start_at = COALESCE(actual_start_at, NOW()),
            actual_end_at = NULL,
            updated_at = NOW()
        WHERE id = v_lc.id AND institute_id = p_institute_id;
        v_curr_status := 'live';
        v_is_live := TRUE;
    END IF;

    PERFORM public.sp_register_live_class_participant(
        v_lc.id,
        p_user_id,
        p_institute_id,
        CASE WHEN v_is_host THEN 'host' WHEN v_is_co_host THEN 'co_host' ELSE v_role END
    );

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
        'is_co_host', v_is_co_host,
        'can_record', (v_is_host OR v_is_co_host),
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
            'co_host_id', v_lc.co_host_id,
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
