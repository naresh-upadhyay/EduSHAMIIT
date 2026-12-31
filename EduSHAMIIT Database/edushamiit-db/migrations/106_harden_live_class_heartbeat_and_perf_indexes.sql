-- Migration 103: Harden Live Class Heartbeat Stored Procedures & Add Hot-Path Performance Indexes

BEGIN;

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
    v_room_status TEXT;
    v_is_live BOOLEAN;
    v_actual_end TIMESTAMPTZ;
BEGIN
    IF p_live_class_id IS NULL OR p_user_id IS NULL THEN
        RETURN;
    END IF;

    SELECT teacher_id, co_host_id, institute_id, LOWER(TRIM(COALESCE(status, ''))), COALESCE(is_live, FALSE), actual_end_at
    INTO v_teacher_id, v_co_host_id, v_institute_id, v_room_status, v_is_live, v_actual_end
    FROM public.live_classes
    WHERE id = p_live_class_id
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN;
    END IF;

    IF v_room_status IN ('recorded', 'completed', 'cancelled', 'ended')
       OR (NOT v_is_live AND v_actual_end IS NOT NULL) THEN
        RETURN;
    END IF;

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
        BEGIN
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
        EXCEPTION WHEN foreign_key_violation OR unique_violation THEN
            NULL;
        END;
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_live_class_heartbeat(
    p_live_class_id uuid,
    p_user_id uuid,
    p_institute_id uuid DEFAULT NULL::uuid,
    p_role text DEFAULT 'student'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, vault, storage, extensions, pg_catalog
AS $$
DECLARE
    v_status TEXT;
    v_is_live BOOLEAN;
    v_actual_end TIMESTAMPTZ;
BEGIN
    IF p_live_class_id IS NULL THEN
        RETURN jsonb_build_object('success', TRUE, 'session_ended', TRUE, 'status', 'not_found');
    END IF;

    SELECT LOWER(TRIM(COALESCE(status, ''))), COALESCE(is_live, FALSE), actual_end_at
    INTO v_status, v_is_live, v_actual_end
    FROM public.live_classes
    WHERE id = p_live_class_id
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', TRUE, 'session_ended', TRUE, 'status', 'not_found');
    END IF;

    IF v_status IN ('recorded', 'completed', 'cancelled', 'ended')
       OR (NOT v_is_live AND v_actual_end IS NOT NULL) THEN
        RETURN jsonb_build_object('success', TRUE, 'session_ended', TRUE, 'status', COALESCE(NULLIF(v_status, ''), 'ended'));
    END IF;

    PERFORM public.sp_register_live_class_participant(p_live_class_id, p_user_id, p_institute_id, p_role);
    RETURN jsonb_build_object('success', TRUE, 'session_ended', FALSE, 'status', COALESCE(NULLIF(v_status, ''), 'live'));
END;
$$;

GRANT EXECUTE ON FUNCTION public.sp_register_live_class_participant(uuid, uuid, uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sp_live_class_heartbeat(uuid, uuid, uuid, text) TO authenticated, service_role;

CREATE INDEX IF NOT EXISTS idx_api_request_logs_created_at_desc
    ON public.api_request_logs (created_at DESC);

CREATE INDEX IF NOT EXISTS idx_recruitment_apps_inst_stage_active
    ON public.recruitment_applications (institute_id, current_stage)
    WHERE is_deleted = false;

CREATE INDEX IF NOT EXISTS idx_notifications_user_unread_created
    ON public.notifications (user_id, created_at DESC)
    WHERE COALESCE(is_read, false) = false;

COMMIT;
