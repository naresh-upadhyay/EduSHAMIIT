-- ============================================================================
-- Migration 103 (EduSHAMIIT): Security Hardening, Vault session_user Guard,
-- Missing RLS, SECURITY DEFINER search_path Enforcement, Guest Secret Verification,
-- & Meeting Lock / Waiting-Room Enforcement
-- ============================================================================

CREATE OR REPLACE FUNCTION public.get_all_decrypted_secrets()
RETURNS TABLE(
    secret_id uuid,
    name text,
    secret_key_name text,
    decrypted_value text,
    scope text,
    user_id uuid
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
BEGIN
    IF session_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT
        ds.id AS secret_id,
        ds.name,
        COALESCE(m.secret_key_name, ds.name) AS secret_key_name,
        ds.decrypted_secret AS decrypted_value,
        COALESCE(m.scope, 'global') AS scope,
        m.user_id
    FROM vault.decrypted_secrets ds
    LEFT JOIN public.vault_secret_metadata m ON ds.id = m.secret_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_vault_secret_value(secret_id uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    val text;
BEGIN
    IF session_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;
    SELECT decrypted_secret INTO val FROM vault.decrypted_secrets WHERE id = secret_id;
    RETURN val;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_vault_secret_version_value(version_id uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    val text;
BEGIN
    IF session_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;
    SELECT secret_value INTO val FROM public.vault_secret_versions WHERE id = version_id;
    RETURN val;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_smart_secret_value(
    p_secret_name text,
    p_user_id uuid DEFAULT NULL::uuid
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    sec_val text;
BEGIN
    IF session_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;

    IF p_user_id IS NOT NULL THEN
        SELECT ds.decrypted_secret INTO sec_val
        FROM vault.decrypted_secrets ds
        JOIN public.vault_secret_metadata m ON ds.id = m.secret_id
        WHERE m.user_id = p_user_id
          AND m.scope = 'individual'
          AND (m.secret_key_name = p_secret_name OR ds.name = p_secret_name)
          AND m.status = 'Active'
        LIMIT 1;
        IF sec_val IS NOT NULL AND sec_val <> '' THEN
            RETURN sec_val;
        END IF;
    END IF;

    SELECT ds.decrypted_secret INTO sec_val
    FROM vault.decrypted_secrets ds
    JOIN public.vault_secret_metadata m ON ds.id = m.secret_id
    WHERE m.scope = 'global'
      AND (m.secret_key_name = p_secret_name OR ds.name = p_secret_name)
      AND m.status = 'Active'
    LIMIT 1;

    IF sec_val IS NULL THEN
        SELECT decrypted_secret INTO sec_val FROM vault.decrypted_secrets WHERE name = p_secret_name LIMIT 1;
    END IF;
    RETURN sec_val;
END;
$$;

REVOKE ALL ON FUNCTION public.get_all_decrypted_secrets() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_vault_secret_value(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_vault_secret_version_value(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_smart_secret_value(text, uuid) FROM PUBLIC, anon, authenticated;

DO $$
DECLARE
    tbl TEXT;
    target_tables TEXT[] := ARRAY[
        'document_comments',
        'notification_read_receipts',
        'platform_calendar_revisions',
        'docker_container_resource_configs',
        'public_website_configs'
    ];
    has_inst BOOLEAN;
BEGIN
    FOREACH tbl IN ARRAY target_tables LOOP
        IF to_regclass(format('public.%I', tbl)) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', tbl);
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', 'sr_full_' || tbl, tbl);
            EXECUTE format(
                'CREATE POLICY %I ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true);',
                'sr_full_' || tbl,
                tbl
            );
            SELECT EXISTS (
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = tbl AND column_name = 'institute_id'
            ) INTO has_inst;
            IF has_inst THEN
                EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', 'tenant_read_' || tbl, tbl);
                EXECUTE format(
                    'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (institute_id IS NOT NULL AND institute_id::text = public.get_user_institute_id(auth.uid())::text);',
                    'tenant_read_' || tbl,
                    tbl
                );
            END IF;
        END IF;
    END LOOP;
END $$;

ALTER TABLE public.live_class_guest_requests
    ADD COLUMN IF NOT EXISTS guest_secret_hash TEXT;

ALTER TABLE public.live_class_participants
    ADD COLUMN IF NOT EXISTS approval_status VARCHAR(50) DEFAULT 'APPROVED';

CREATE OR REPLACE FUNCTION public.sp_set_guest_request_secret_hash(
    p_request_id uuid,
    p_secret_hash text
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
BEGIN
    UPDATE public.live_class_guest_requests
    SET guest_secret_hash = NULLIF(TRIM(p_secret_hash), '')
    WHERE id = p_request_id;
    RETURN FOUND;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_compute_live_class_engagement(
    p_session_id uuid,
    p_viewer_count integer,
    p_max_participants integer,
    p_q_count integer,
    p_is_live boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_chat_users INT := 0;
    v_q_users INT := 0;
    v_poll_voters INT := 0;
    v_poll_total_votes INT := 0;
    v_unmuted_or_cam INT := 0;
    v_denom INT := GREATEST(COALESCE(p_viewer_count, 0), 1);
    v_max INT := GREATEST(COALESCE(p_max_participants, 1), 1);
    v_att_pct INT := 0;
    v_interaction_pct INT := 0;
    v_poll_pct INT := 0;
    v_focus_pct INT := 0;
    v_overall INT := 0;
BEGIN
    IF p_session_id IS NULL OR NOT COALESCE(p_is_live, FALSE) OR COALESCE(p_viewer_count, 0) <= 0 THEN
        RETURN jsonb_build_object(
            'overall_score', 0,
            'active_participants_pct', 0,
            'interaction_pct', 0,
            'poll_response_pct', 0,
            'content_focus_pct', 0,
            'attendance_rate', 0,
            'attention_score', 0,
            'poll_participation', 0,
            'questions_count', COALESCE(p_q_count, 0)
        );
    END IF;

    SELECT COUNT(DISTINCT sender_id) INTO v_chat_users
    FROM public.live_class_chats WHERE live_class_id = p_session_id;

    SELECT COUNT(DISTINCT author_id) INTO v_q_users
    FROM public.live_class_questions WHERE session_id = p_session_id AND author_id IS NOT NULL;

    SELECT COUNT(DISTINCT pr.user_id) INTO v_poll_voters
    FROM public.live_class_poll_responses pr
    JOIN public.live_class_polls pl ON pl.id = pr.poll_id
    WHERE pl.session_id = p_session_id;

    SELECT COALESCE(SUM(total_votes), 0) INTO v_poll_total_votes
    FROM public.live_class_polls WHERE session_id = p_session_id;

    SELECT COUNT(*) INTO v_unmuted_or_cam
    FROM public.live_class_participants
    WHERE live_class_id = p_session_id AND leave_time IS NULL
      AND (COALESCE(is_mic_muted, TRUE) = FALSE OR COALESCE(is_cam_off, TRUE) = FALSE OR COALESCE(is_hand_raised, FALSE) = TRUE);

    v_att_pct := LEAST(100, ROUND((p_viewer_count::NUMERIC / v_max::NUMERIC) * 100)::INT);
    v_interaction_pct := LEAST(100, ROUND((GREATEST(v_chat_users + v_q_users, 0)::NUMERIC / v_denom::NUMERIC) * 100)::INT);
    v_poll_pct := CASE WHEN v_poll_total_votes > 0 THEN LEAST(100, ROUND((GREATEST(v_poll_voters, 1)::NUMERIC / v_denom::NUMERIC) * 100)::INT) ELSE 0 END;
    v_focus_pct := LEAST(100, ROUND((GREATEST(v_unmuted_or_cam, CASE WHEN (v_chat_users + v_q_users + v_poll_voters) > 0 THEN 1 ELSE 0 END)::NUMERIC / v_denom::NUMERIC) * 100)::INT);
    v_overall := LEAST(100, ROUND(((v_att_pct * 0.4) + (v_interaction_pct * 0.3) + (v_focus_pct * 0.2) + (v_poll_pct * 0.1)))::INT);

    RETURN jsonb_build_object(
        'overall_score', v_overall,
        'active_participants_pct', v_att_pct,
        'interaction_pct', v_interaction_pct,
        'poll_response_pct', v_poll_pct,
        'content_focus_pct', v_focus_pct,
        'attendance_rate', v_att_pct,
        'attention_score', v_focus_pct,
        'poll_participation', v_poll_pct,
        'questions_count', COALESCE(p_q_count, 0)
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
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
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
    v_already_active BOOLEAN := FALSE;
    v_existing_approval TEXT;
    v_waiting_required BOOLEAN := FALSE;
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

    SELECT TRUE, COALESCE(lcp.approval_status, 'APPROVED')
    INTO v_already_active, v_existing_approval
    FROM public.live_class_participants lcp
    WHERE lcp.live_class_id = v_lc.id
      AND lcp.user_id = p_user_id
      AND lcp.leave_time IS NULL
    ORDER BY lcp.updated_at DESC NULLS LAST
    LIMIT 1;

    IF NOT (v_is_host OR v_is_co_host) AND UPPER(COALESCE(v_existing_approval, '')) = 'REMOVED' THEN
        RETURN jsonb_build_object('authorized', FALSE, 'http_status', 403, 'error', 'Access denied: You were removed from this meeting by the host.');
    END IF;

    IF COALESCE(v_lc.is_locked, FALSE) AND NOT (v_is_host OR v_is_co_host) AND NOT COALESCE(v_already_active, FALSE) THEN
        RETURN jsonb_build_object('authorized', FALSE, 'http_status', 403, 'error', 'This meeting has been locked by the host.');
    END IF;

    IF COALESCE(v_lc.waiting_room_enabled, FALSE) AND NOT (v_is_host OR v_is_co_host) THEN
        IF UPPER(COALESCE(v_existing_approval, '')) = 'APPROVED' AND COALESCE(v_already_active, FALSE) THEN
            v_waiting_required := FALSE;
        ELSE
            v_waiting_required := TRUE;
            UPDATE public.live_class_participants
            SET approval_status = 'PENDING', leave_time = NULL, updated_at = NOW()
            WHERE live_class_id = v_lc.id AND user_id = p_user_id;
            IF NOT FOUND THEN
                INSERT INTO public.live_class_participants (
                    live_class_id, user_id, institute_id, participant_role, role, attendance_status, approval_status
                ) VALUES (
                    v_lc.id, p_user_id, p_institute_id, v_role, v_role, 'Waiting', 'PENDING'
                )
                ON CONFLICT DO NOTHING;
            END IF;
        END IF;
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

    IF NOT v_waiting_required THEN
        PERFORM public.sp_register_live_class_participant(
            v_lc.id,
            p_user_id,
            p_institute_id,
            CASE WHEN v_is_host THEN 'host' WHEN v_is_co_host THEN 'co_host' ELSE v_role END
        );
        UPDATE public.live_class_participants
        SET approval_status = 'APPROVED'
        WHERE live_class_id = v_lc.id AND user_id = p_user_id;
    END IF;

    SELECT COUNT(*) INTO v_active_count
    FROM public.live_class_participants
    WHERE live_class_id = v_lc.id AND leave_time IS NULL AND COALESCE(approval_status, 'APPROVED') = 'APPROVED';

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
        'waiting_room_required', v_waiting_required,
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
            'waiting_room_enabled', COALESCE(v_lc.waiting_room_enabled, FALSE),
            'is_locked', COALESCE(v_lc.is_locked, FALSE)
        )
    );
END;
$$;

DO $$
DECLARE
    rec RECORD;
BEGIN
    FOR rec IN
        SELECT p.oid::regprocedure::text AS sig
        FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.prosecdef
          AND (
              p.proconfig IS NULL
              OR NOT EXISTS (
                  SELECT 1 FROM unnest(p.proconfig) cfg WHERE cfg LIKE 'search_path=%'
              )
          )
    LOOP
        BEGIN
            EXECUTE format(
                'ALTER FUNCTION %s SET search_path = public, auth, vault, storage, extensions, pg_catalog;',
                rec.sig
            );
        EXCEPTION WHEN OTHERS THEN
            RAISE NOTICE 'Skipped ALTER FUNCTION %: %', rec.sig, SQLERRM;
        END;
    END LOOP;
END $$;
