-- ============================================================================
-- Migration 595: Unique Meeting URL Resolution, Org-Scoped Authorization,
-- and Calendar <-> Live Class Bidirectional Sync Stored Procedures
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_generate_unique_meet_code()
RETURNS TEXT
LANGUAGE plpgsql
AS $$
DECLARE
    v_chars TEXT := 'abcdefghjkmnpqrstuvwxyz23456789';
    v_len INT := 30;
    v_p1 TEXT := '';
    v_p2 TEXT := '';
    i INT;
BEGIN
    FOR i IN 1..4 LOOP
        v_p1 := v_p1 || SUBSTRING(v_chars FROM (1 + FLOOR(RANDOM() * v_len)::INT) FOR 1);
        v_p2 := v_p2 || SUBSTRING(v_chars FROM (1 + FLOOR(RANDOM() * v_len)::INT) FOR 1);
    END LOOP;
    RETURN 'edu-' || v_p1 || '-' || v_p2;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_extract_meeting_ref(p_raw_ref TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_clean TEXT;
BEGIN
    IF p_raw_ref IS NULL THEN
        RETURN NULL;
    END IF;
    v_clean := TRIM(SPLIT_PART(p_raw_ref, '?', 1));
    v_clean := REGEXP_REPLACE(v_clean, '/+$', '');
    IF v_clean = '' THEN
        RETURN NULL;
    END IF;
    IF POSITION('/' IN v_clean) > 0 THEN
        v_clean := TRIM(REGEXP_REPLACE(v_clean, '^.*/', ''));
    END IF;
    RETURN NULLIF(v_clean, '');
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_sync_schedule_to_live_class(
    p_schedule_id UUID,
    p_school_id UUID DEFAULT NULL,
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_sched public.schedules%ROWTYPE;
    v_sched_type TEXT;
    v_class_id UUID := NULL;
    v_section_id UUID := NULL;
    v_subject_id UUID := NULL;
    v_target_class TEXT := NULL;
    v_teacher_id UUID := NULL;
    v_duration_min INT := 45;
    v_max_participants INT := 1;
    v_lc_status TEXT := 'scheduled';
    v_existing RECORD;
    v_new_id UUID;
    v_room_code VARCHAR(32);
    v_meeting_link TEXT;
    v_vurl TEXT;
    v_first_t JSONB;
    v_updated_by UUID;
BEGIN
    IF p_schedule_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Schedule ID is required');
    END IF;

    SELECT * INTO v_sched
    FROM public.schedules
    WHERE id = p_schedule_id
      AND (p_school_id IS NULL OR school_id = p_school_id)
    LIMIT 1;

    IF v_sched.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Schedule not found');
    END IF;

    IF v_sched.deleted_at IS NOT NULL THEN
        DELETE FROM public.live_classes
        WHERE schedule_id = p_schedule_id AND school_id = v_sched.school_id;
        RETURN jsonb_build_object('success', TRUE, 'action', 'deleted');
    END IF;

    v_sched_type := LOWER(TRIM(COALESCE(v_sched.schedule_type, '')));
    IF v_sched_type != 'class' THEN
        DELETE FROM public.live_classes
        WHERE schedule_id = p_schedule_id
          AND school_id = v_sched.school_id
          AND COALESCE(status, 'scheduled') = 'scheduled'
          AND COALESCE(is_live, FALSE) = FALSE;
        RETURN jsonb_build_object('success', TRUE, 'action', 'skipped_non_class');
    END IF;

    -- Resolve cohort from target_class_sections JSONB
    IF v_sched.target_class_sections IS NOT NULL
       AND jsonb_typeof(v_sched.target_class_sections) = 'array'
       AND jsonb_array_length(v_sched.target_class_sections) > 0 THEN
        v_first_t := v_sched.target_class_sections->0;
        IF (v_first_t->>'class_id') ~ '^[0-9a-fA-F-]{36}$' THEN
            v_class_id := (v_first_t->>'class_id')::UUID;
        END IF;
        IF (v_first_t->>'section_id') ~ '^[0-9a-fA-F-]{36}$' THEN
            v_section_id := (v_first_t->>'section_id')::UUID;
        END IF;
        IF (v_first_t->>'subject_id') ~ '^[0-9a-fA-F-]{36}$' THEN
            v_subject_id := (v_first_t->>'subject_id')::UUID;
        END IF;
        v_target_class := COALESCE(
            NULLIF(TRIM(v_first_t->>'display_name'), ''),
            NULLIF(TRIM(CONCAT_WS(' - ', v_first_t->>'class_name', v_first_t->>'section_name')), '')
        );
    END IF;

    -- Fallback cohort resolution from schedule_participants
    IF v_class_id IS NULL AND v_section_id IS NULL AND v_subject_id IS NULL THEN
        SELECT sp.class_id, sp.section_id, sp.target_subject_id,
               NULLIF(TRIM(CONCAT_WS(' - ', sp.target_class, sp.target_section)), '')
        INTO v_class_id, v_section_id, v_subject_id, v_target_class
        FROM public.schedule_participants sp
        WHERE sp.schedule_id = p_schedule_id
          AND (sp.class_id IS NOT NULL OR sp.section_id IS NOT NULL OR sp.target_subject_id IS NOT NULL OR sp.target_class IS NOT NULL)
        LIMIT 1;
    END IF;

    -- Resolve host teacher from Assign People teacher participant, else organizer/creator
    SELECT sp.user_id INTO v_teacher_id
    FROM public.schedule_participants sp
    JOIN public.profiles pr ON pr.id = sp.user_id
    WHERE sp.schedule_id = p_schedule_id
      AND LOWER(COALESCE(pr.role, '')) = 'teacher'
    LIMIT 1;

    v_teacher_id := COALESCE(v_teacher_id, v_sched.organizer_id, v_sched.created_by, p_user_id);
    v_updated_by := COALESCE(p_user_id, v_teacher_id);

    IF v_sched.start_time IS NOT NULL AND v_sched.end_time IS NOT NULL THEN
        v_duration_min := GREATEST(FLOOR(EXTRACT(EPOCH FROM (v_sched.end_time - v_sched.start_time)) / 60)::INT, 15);
    END IF;

    BEGIN
        v_max_participants := GREATEST(
            public.fn_compute_live_class_targeted_count(
                v_sched.school_id, p_schedule_id, v_class_id, v_section_id,
                v_teacher_id, NULL, NULL, NULL, v_sched.visibility
            ),
            1
        );
    EXCEPTION WHEN OTHERS THEN
        v_max_participants := 1;
    END;

    IF LOWER(COALESCE(v_sched.status, '')) = 'cancelled' THEN
        v_lc_status := 'cancelled';
    ELSIF LOWER(COALESCE(v_sched.status, '')) = 'completed' THEN
        v_lc_status := 'completed';
    ELSE
        v_lc_status := 'scheduled';
    END IF;

    v_vurl := NULLIF(TRIM(COALESCE(v_sched.virtual_meeting_url, '')), '');

    SELECT id, status, is_live, room_code, meeting_link
    INTO v_existing
    FROM public.live_classes
    WHERE schedule_id = p_schedule_id AND school_id = v_sched.school_id
    LIMIT 1;

    IF v_existing.id IS NOT NULL THEN
        UPDATE public.live_classes
        SET title = COALESCE(v_sched.title, title),
            description = COALESCE(v_sched.description, ''),
            class_id = COALESCE(v_class_id, class_id),
            section_id = COALESCE(v_section_id, section_id),
            subject_id = COALESCE(v_subject_id, subject_id),
            target_class = COALESCE(v_target_class, target_class),
            teacher_id = COALESCE(v_teacher_id, teacher_id),
            scheduled_at = COALESCE(v_sched.start_time, scheduled_at),
            duration_minutes = v_duration_min,
            max_participants = v_max_participants,
            meeting_link = COALESCE(v_vurl, meeting_link),
            status = CASE
                WHEN v_lc_status = 'cancelled' THEN 'cancelled'
                WHEN v_existing.is_live OR LOWER(COALESCE(v_existing.status, '')) = 'live' THEN v_existing.status
                ELSE v_lc_status
            END,
            is_live = CASE
                WHEN v_lc_status = 'cancelled' THEN FALSE
                ELSE COALESCE(v_existing.is_live, FALSE)
            END,
            updated_by = COALESCE(v_updated_by, updated_by),
            updated_at = NOW()
        WHERE id = v_existing.id AND school_id = v_sched.school_id;

        RETURN jsonb_build_object('success', TRUE, 'action', 'updated', 'live_class_id', v_existing.id);
    END IF;

    v_new_id := gen_random_uuid();
    IF v_vurl IS NOT NULL AND (LOWER(v_vurl) LIKE '%/meet/%' OR LOWER(v_vurl) LIKE '%/cls/%') THEN
        v_room_code := LEFT(COALESCE(public.fn_extract_meeting_ref(v_vurl), public.fn_generate_unique_meet_code()), 32);
    ELSE
        v_room_code := public.fn_generate_unique_meet_code();
    END IF;
    v_meeting_link := COALESCE(v_vurl, '/meet/' || v_room_code);

    INSERT INTO public.live_classes (
        id, school_id, schedule_id, class_id, section_id, subject_id, target_class,
        teacher_id, title, description, duration_minutes, scheduled_at,
        platform, is_live, status, viewer_count, max_participants, room_code,
        meeting_link, recording_enabled, waiting_room_enabled,
        allow_student_share, allow_student_mic, allow_student_cam,
        allow_chat, allow_reactions, created_by, updated_by, created_at, updated_at
    ) VALUES (
        v_new_id, v_sched.school_id, p_schedule_id, v_class_id, v_section_id, v_subject_id, v_target_class,
        v_teacher_id, COALESCE(v_sched.title, 'Live Class Session'), COALESCE(v_sched.description, ''),
        v_duration_min, COALESCE(v_sched.start_time, NOW()),
        'In-App', FALSE, v_lc_status, 0, v_max_participants, v_room_code,
        v_meeting_link, TRUE, FALSE,
        FALSE, TRUE, TRUE,
        TRUE, TRUE, v_updated_by, v_updated_by, NOW(), NOW()
    );

    IF v_vurl IS NULL THEN
        UPDATE public.schedules
        SET virtual_meeting_url = v_meeting_link
        WHERE id = p_schedule_id
          AND (virtual_meeting_url IS NULL OR TRIM(virtual_meeting_url) = '');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'action', 'created', 'live_class_id', v_new_id, 'room_code', v_room_code);
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_sync_school_calendar_classes(
    p_school_id UUID,
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_row RECORD;
    v_synced_count INT := 0;
BEGIN
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'synced', 0);
    END IF;

    DELETE FROM public.live_classes lc
    USING public.schedules s
    WHERE lc.schedule_id = s.id
      AND lc.school_id = p_school_id
      AND s.deleted_at IS NOT NULL;

    UPDATE public.live_classes lc
    SET status = 'cancelled', is_live = FALSE, updated_at = NOW()
    FROM public.schedules s
    WHERE lc.schedule_id = s.id
      AND lc.school_id = p_school_id
      AND s.deleted_at IS NULL
      AND LOWER(COALESCE(s.status, '')) = 'cancelled'
      AND COALESCE(LOWER(lc.status), '') != 'cancelled';

    FOR v_row IN
        SELECT s.id
        FROM public.schedules s
        LEFT JOIN public.live_classes lc ON lc.schedule_id = s.id AND lc.school_id = s.school_id
        WHERE s.school_id = p_school_id
          AND LOWER(COALESCE(s.schedule_type, '')) = 'class'
          AND s.deleted_at IS NULL
          AND (
              lc.id IS NULL
              OR (s.updated_at IS NOT NULL AND lc.updated_at IS NOT NULL AND s.updated_at > lc.updated_at)
          )
        ORDER BY s.start_time DESC
        LIMIT 100
    LOOP
        PERFORM public.sp_sync_schedule_to_live_class(v_row.id, p_school_id, p_user_id);
        v_synced_count := v_synced_count + 1;
    END LOOP;

    RETURN jsonb_build_object('success', TRUE, 'synced', v_synced_count);
END;
$$;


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
BEGIN
    IF (p_payload->>'schedule_id') IS NOT NULL AND (p_payload->>'schedule_id') ~ '^[0-9a-fA-F-]{36}$' THEN
        v_schedule_id := (p_payload->>'schedule_id')::UUID;
    END IF;

    IF v_schedule_id IS NOT NULL THEN
        SELECT id INTO v_existing_id
        FROM public.live_classes
        WHERE schedule_id = v_schedule_id AND school_id = p_school_id
        LIMIT 1;

        IF v_existing_id IS NOT NULL THEN
            PERFORM public.sp_manage_live_class_crud(p_school_id, p_user_id, 'UPDATE', v_existing_id, p_payload);
            UPDATE public.live_classes
            SET recording_enabled = COALESCE((p_payload->>'recording_enabled')::BOOLEAN, recording_enabled),
                waiting_room_enabled = COALESCE((p_payload->>'waiting_room_enabled')::BOOLEAN, waiting_room_enabled),
                allow_student_share = COALESCE((p_payload->>'allow_student_share')::BOOLEAN, allow_student_share),
                allow_student_mic = COALESCE((p_payload->>'allow_student_mic')::BOOLEAN, allow_student_mic),
                allow_student_cam = COALESCE((p_payload->>'allow_student_cam')::BOOLEAN, allow_student_cam),
                allow_chat = COALESCE((p_payload->>'allow_chat')::BOOLEAN, allow_chat),
                allow_reactions = COALESCE((p_payload->>'allow_reactions')::BOOLEAN, allow_reactions),
                updated_at = NOW()
            WHERE id = v_existing_id AND school_id = p_school_id;

            RETURN jsonb_build_object('id', v_existing_id, 'session_id', v_existing_id, 'schedule_id', v_schedule_id);
        END IF;
    END IF;

    RETURN public.sp_create_instant_live_class(p_school_id, p_user_id, p_payload);
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_sync_live_class_to_schedule(
    p_school_id UUID,
    p_session_ids UUID[],
    p_action TEXT,
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_sched_ids UUID[];
    v_affected INT := 0;
BEGIN
    IF p_session_ids IS NULL OR ARRAY_LENGTH(p_session_ids, 1) IS NULL THEN
        RETURN jsonb_build_object('success', TRUE, 'affected', 0);
    END IF;

    SELECT ARRAY_AGG(DISTINCT schedule_id) INTO v_sched_ids
    FROM public.live_classes
    WHERE school_id = p_school_id
      AND id = ANY(p_session_ids)
      AND schedule_id IS NOT NULL;

    IF v_sched_ids IS NULL OR ARRAY_LENGTH(v_sched_ids, 1) IS NULL THEN
        RETURN jsonb_build_object('success', TRUE, 'affected', 0);
    END IF;

    IF UPPER(TRIM(p_action)) = 'DELETE' THEN
        UPDATE public.schedules
        SET deleted_at = NOW(), status = 'cancelled', updated_at = NOW()
        WHERE school_id = p_school_id AND id = ANY(v_sched_ids);
        GET DIAGNOSTICS v_affected = ROW_COUNT;
    ELSIF UPPER(TRIM(p_action)) = 'CANCEL' THEN
        UPDATE public.schedules
        SET status = 'cancelled',
            cancellation_reason = COALESCE(p_reason, cancellation_reason),
            updated_at = NOW()
        WHERE school_id = p_school_id AND id = ANY(v_sched_ids);
        GET DIAGNOSTICS v_affected = ROW_COUNT;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'affected', v_affected);
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_update_live_class_schedule_and_capacity(
    p_school_id UUID,
    p_session_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_sched_id UUID := NULL;
BEGIN
    IF (p_payload->>'schedule_id') IS NOT NULL AND (p_payload->>'schedule_id') ~ '^[0-9a-fA-F-]{36}$' THEN
        v_sched_id := (p_payload->>'schedule_id')::UUID;
        UPDATE public.live_classes
        SET schedule_id = v_sched_id, updated_at = NOW()
        WHERE id = p_session_id AND school_id = p_school_id;
    END IF;

    IF p_payload ?| ARRAY['schedule_id', 'class_id', 'section_id', 'target_roles', 'target_class_sections', 'target_user_ids', 'visibility'] THEN
        UPDATE public.live_classes lc
        SET max_participants = GREATEST(
                public.fn_compute_live_class_targeted_count(
                    lc.school_id,
                    lc.schedule_id,
                    lc.class_id,
                    lc.section_id,
                    lc.teacher_id,
                    p_payload->'target_roles',
                    p_payload->'target_class_sections',
                    p_payload->'target_user_ids',
                    p_payload->>'visibility'
                ),
                1
            ),
            updated_at = NOW()
        WHERE lc.id = p_session_id AND lc.school_id = p_school_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE);
END;
$$;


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
    v_clean_ref TEXT;
    v_ref_uuid UUID := NULL;
    v_role TEXT := LOWER(TRIM(COALESCE(p_user_role, 'student')));
    v_lc RECORD;
    v_other_exists BOOLEAN := FALSE;
    v_authorized BOOLEAN := FALSE;
    v_is_host BOOLEAN := FALSE;
    v_vis TEXT := '';
    v_curr_status TEXT;
    v_is_live BOOLEAN := FALSE;
    v_room_code VARCHAR(32);
    v_meeting_link TEXT;
BEGIN
    PERFORM public.sp_sync_school_calendar_classes(p_school_id, p_user_id);

    v_clean_ref := public.fn_extract_meeting_ref(p_meeting_ref);
    IF v_clean_ref IS NULL THEN
        RETURN jsonb_build_object('authorized', FALSE, 'http_status', 404, 'error', 'Meeting reference is required.');
    END IF;

    IF v_clean_ref ~ '^[0-9a-fA-F-]{36}$' THEN
        v_ref_uuid := v_clean_ref::UUID;
    END IF;

    SELECT c.*,
           ac.name AS class_name,
           sec.name AS section_name,
           COALESCE(ac.name || ' - ' || sec.name, c.target_class, 'General Class') AS resolved_class_section,
           COALESCE(s.name, 'General') AS subject_name,
           COALESCE(s.icon, '📚') AS subject_icon,
           COALESCE(p.full_name, 'Instructor') AS teacher_name,
           COALESCE(p.role, 'teacher') AS teacher_role,
           sch.deleted_at AS schedule_deleted_at
    INTO v_lc
    FROM public.live_classes c
    LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
    LEFT JOIN public.academic_sections sec ON sec.id = c.section_id
    LEFT JOIN public.subjects s ON s.id = c.subject_id
    LEFT JOIN public.profiles p ON p.id = c.teacher_id
    LEFT JOIN public.schedules sch ON sch.id = c.schedule_id
    WHERE c.school_id = p_school_id
      AND (
          (v_ref_uuid IS NOT NULL AND (c.id = v_ref_uuid OR c.schedule_id = v_ref_uuid))
          OR UPPER(COALESCE(c.room_code, '')) = UPPER(v_clean_ref)
          OR LOWER(COALESCE(c.meeting_link, '')) LIKE LOWER('%/' || v_clean_ref)
      )
    ORDER BY c.updated_at DESC NULLS LAST, c.created_at DESC NULLS LAST
    LIMIT 1;

    IF v_lc.id IS NULL THEN
        SELECT EXISTS (
            SELECT 1 FROM public.live_classes c2
            WHERE (v_ref_uuid IS NOT NULL AND (c2.id = v_ref_uuid OR c2.schedule_id = v_ref_uuid))
               OR UPPER(COALESCE(c2.room_code, '')) = UPPER(v_clean_ref)
               OR LOWER(COALESCE(c2.meeting_link, '')) LIKE LOWER('%/' || v_clean_ref)
        ) INTO v_other_exists;

        IF v_other_exists THEN
            RETURN jsonb_build_object(
                'authorized', FALSE,
                'http_status', 403,
                'error', 'Access denied: Outside organization users cannot join this meeting.'
            );
        END IF;

        RETURN jsonb_build_object(
            'authorized', FALSE,
            'http_status', 404,
            'error', 'Meeting not found or has been removed.'
        );
    END IF;

    IF LOWER(COALESCE(v_lc.status, '')) = 'cancelled' OR v_lc.schedule_deleted_at IS NOT NULL THEN
        RETURN jsonb_build_object(
            'authorized', FALSE,
            'http_status', 403,
            'error', 'This meeting has been cancelled.'
        );
    END IF;

    -- Organization-scoped role & participant verification
    IF v_role IN ('admin', 'super_admin', 'superadmin', 'owner', 'director', 'principal', 'academic_admin', 'teacher_admin') THEN
        v_authorized := TRUE;
        v_is_host := TRUE;
    ELSIF v_role = 'teacher' THEN
        v_is_host := TRUE;
        IF p_user_id IN (v_lc.teacher_id, v_lc.co_host_id, v_lc.created_by) THEN
            v_authorized := TRUE;
        ELSIF v_lc.schedule_id IS NOT NULL AND EXISTS (
            SELECT 1 FROM public.schedules sch
            WHERE sch.id = v_lc.schedule_id
              AND sch.school_id = p_school_id
              AND sch.deleted_at IS NULL
              AND (
                  sch.organizer_id = p_user_id
                  OR sch.created_by = p_user_id
                  OR LOWER(COALESCE(sch.visibility, '')) = 'institution_wide'
                  OR EXISTS (
                      SELECT 1 FROM public.schedule_participants sp
                      WHERE sp.schedule_id = sch.id
                        AND (sp.user_id = p_user_id OR LOWER(TRIM(COALESCE(sp.target_role, ''))) = 'teacher')
                  )
              )
        ) THEN
            v_authorized := TRUE;
        ELSIF (v_lc.class_id IS NOT NULL OR v_lc.section_id IS NOT NULL) AND (
            EXISTS (
                SELECT 1 FROM public.class_teacher_assignments cta
                WHERE cta.teacher_id = p_user_id
                  AND ((v_lc.section_id IS NOT NULL AND cta.section_id = v_lc.section_id) OR (v_lc.section_id IS NULL AND cta.class_id = v_lc.class_id))
            )
            OR EXISTS (
                SELECT 1 FROM public.section_subject_teachers sst
                WHERE sst.teacher_id = p_user_id
                  AND ((v_lc.section_id IS NOT NULL AND sst.section_id = v_lc.section_id) OR (v_lc.section_id IS NULL AND sst.class_id = v_lc.class_id))
            )
        ) THEN
            v_authorized := TRUE;
        ELSIF v_lc.class_id IS NULL AND v_lc.section_id IS NULL THEN
            v_authorized := TRUE;
        END IF;
    ELSE
        IF v_lc.schedule_id IS NOT NULL THEN
            SELECT LOWER(COALESCE(sch.visibility, '')) INTO v_vis
            FROM public.schedules sch
            WHERE sch.id = v_lc.schedule_id AND sch.school_id = p_school_id AND sch.deleted_at IS NULL
            LIMIT 1;

            IF v_vis = 'institution_wide' THEN
                v_authorized := TRUE;
            ELSIF EXISTS (
                SELECT 1 FROM public.schedule_participants sp
                WHERE sp.schedule_id = v_lc.schedule_id
                  AND (sp.user_id = p_user_id OR LOWER(TRIM(COALESCE(sp.target_role, ''))) = v_role)
            ) THEN
                v_authorized := TRUE;
            END IF;
        END IF;

        IF NOT v_authorized AND v_vis != 'private' AND v_role = 'student' AND (v_lc.class_id IS NOT NULL OR v_lc.section_id IS NOT NULL) THEN
            SELECT EXISTS (
                SELECT 1 FROM public.student_class_assignments sca
                WHERE sca.student_id = p_user_id
                  AND (sca.status = 'ACTIVE' OR sca.status IS NULL)
                  AND ((v_lc.section_id IS NOT NULL AND sca.section_id = v_lc.section_id) OR (v_lc.section_id IS NULL AND sca.class_id = v_lc.class_id))
            ) INTO v_authorized;
        ELSIF NOT v_authorized AND v_vis != 'private' AND v_lc.class_id IS NULL AND v_lc.section_id IS NULL THEN
            v_authorized := TRUE;
        END IF;
    END IF;

    IF NOT v_authorized THEN
        RETURN jsonb_build_object(
            'authorized', FALSE,
            'http_status', 403,
            'error', 'Access denied: You are not assigned to this organization meeting.'
        );
    END IF;

    v_curr_status := LOWER(TRIM(COALESCE(v_lc.status, 'scheduled')));
    v_is_live := COALESCE(v_lc.is_live, FALSE) OR (v_curr_status = 'live');

    IF p_start_if_host AND v_is_host AND v_curr_status IN ('scheduled', 'upcoming') THEN
        UPDATE public.live_classes
        SET status = 'live',
            is_live = TRUE,
            actual_start_at = COALESCE(actual_start_at, NOW()),
            updated_at = NOW()
        WHERE id = v_lc.id AND school_id = p_school_id;
        v_curr_status := 'live';
        v_is_live := TRUE;
    END IF;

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
            'viewer_count', COALESCE(v_lc.viewer_count, 0),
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
