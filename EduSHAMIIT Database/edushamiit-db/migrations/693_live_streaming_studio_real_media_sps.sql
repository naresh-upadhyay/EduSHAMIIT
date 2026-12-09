-- Migration 693: Real Media Studio Support for Live & Offline Class Broadcasting
-- Adds camera, screen share, interactive whiteboard, online/offline meeting mode,
-- LiveKit room orchestration, and honest RTMP Egress telemetry stored procedures.

ALTER TABLE public.live_broadcasts
    ADD COLUMN IF NOT EXISTS meeting_mode VARCHAR(32) DEFAULT 'online',
    ADD COLUMN IF NOT EXISTS source_mode VARCHAR(32) DEFAULT 'camera',
    ADD COLUMN IF NOT EXISTS livekit_room_name VARCHAR(180),
    ADD COLUMN IF NOT EXISTS is_mic_active BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS is_cam_active BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS is_screen_active BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS is_whiteboard_active BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS egress_status VARCHAR(64) DEFAULT 'idle',
    ADD COLUMN IF NOT EXISTS rtmp_egress_id VARCHAR(150);

UPDATE public.live_broadcasts
SET meeting_mode = CASE WHEN session_id IS NOT NULL THEN 'online' ELSE COALESCE(NULLIF(meeting_mode, ''), 'offline') END,
    source_mode = COALESCE(NULLIF(source_mode, ''), 'camera'),
    livekit_room_name = COALESCE(
        NULLIF(livekit_room_name, ''),
        session_id::text,
        'studio-' || REPLACE(COALESCE(school_id::text, 'global'), '-', '') || '-bc-' || id::text
    )
WHERE livekit_room_name IS NULL
   OR livekit_room_name = ''
   OR meeting_mode IS NULL
   OR source_mode IS NULL;

-- Recreate sp_get_streaming_overview with studio media & room metadata
CREATE OR REPLACE FUNCTION public.sp_get_streaming_overview(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_active_broadcast RECORD;
    v_destinations JSONB;
    v_analytics JSONB;
    v_scheduled JSONB;
    v_live_sessions JSONB;
    v_duration_sec INTEGER;
    v_room_name TEXT;
BEGIN
    SELECT b.*, lc.title AS linked_session_title, p.full_name AS linked_host_name
    INTO v_active_broadcast
    FROM public.live_broadcasts b
    LEFT JOIN public.live_classes lc ON lc.id = b.session_id
    LEFT JOIN public.profiles p ON p.id = lc.teacher_id
    WHERE b.school_id = p_school_id AND b.status IN ('live', 'paused')
    ORDER BY b.id DESC LIMIT 1;

    IF v_active_broadcast.id IS NULL THEN
        SELECT b.*, lc.title AS linked_session_title, p.full_name AS linked_host_name
        INTO v_active_broadcast
        FROM public.live_broadcasts b
        LEFT JOIN public.live_classes lc ON lc.id = b.session_id
        LEFT JOIN public.profiles p ON p.id = lc.teacher_id
        WHERE b.school_id = p_school_id AND b.status <> 'deleted'
        ORDER BY b.id DESC LIMIT 1;
    END IF;

    IF v_active_broadcast.id IS NOT NULL THEN
        PERFORM public.sp_seed_broadcast_destinations_if_empty(v_active_broadcast.id, p_school_id);

        v_room_name := COALESCE(
            NULLIF(v_active_broadcast.livekit_room_name, ''),
            v_active_broadcast.session_id::text,
            'studio-' || REPLACE(p_school_id::text, '-', '') || '-bc-' || v_active_broadcast.id::text
        );

        SELECT jsonb_agg(
            jsonb_build_object(
                'id', d.id,
                'platformKey', d.platform_key,
                'destinationName', d.destination_name,
                'rtmpUrl', d.rtmp_url,
                'streamKey', COALESCE(d.stream_key, ''),
                'isActive', d.is_active,
                'isConnected', d.is_connected,
                'syncStatus', COALESCE(d.sync_status, 'ready'),
                'viewers', COALESCE(d.destination_viewers, 0),
                'errorMessage', d.error_message
            ) ORDER BY d.id ASC
        ) INTO v_destinations
        FROM public.broadcast_destinations d
        WHERE d.broadcast_id = v_active_broadcast.id;

        SELECT jsonb_agg(
            jsonb_build_object(
                'minuteMark', sub.minute_mark,
                'viewerCount', sub.viewer_count
            ) ORDER BY sub.id ASC
        ) INTO v_analytics
        FROM (
            SELECT id, minute_mark, viewer_count
            FROM public.broadcast_analytics_snapshots
            WHERE broadcast_id = v_active_broadcast.id
            ORDER BY id DESC LIMIT 24
        ) sub;
    END IF;

    SELECT jsonb_agg(
        jsonb_build_object(
            'id', b.id,
            'broadcastCode', b.broadcast_code,
            'title', b.title,
            'description', COALESCE(b.description, ''),
            'classSubject', COALESCE(b.class_subject_label, b.title),
            'scheduledDate', COALESCE(to_char(b.scheduled_start_time AT TIME ZONE 'Asia/Kolkata', 'Dy, DD Mon YYYY'), 'Unscheduled'),
            'scheduledTime', COALESCE(to_char(b.scheduled_start_time AT TIME ZONE 'Asia/Kolkata', 'HH12:MI AM'), ''),
            'scheduledIso', COALESCE(b.scheduled_start_time::text, ''),
            'platform', COALESCE(b.metadata->>'primary_platform', 'youtube'),
            'privacy', COALESCE(b.privacy, 'Public'),
            'quality', COALESCE(b.stream_quality, '1080p (Full HD)'),
            'status', b.status,
            'sessionId', b.session_id::text,
            'meetingMode', COALESCE(NULLIF(b.meeting_mode, ''), CASE WHEN b.session_id IS NOT NULL THEN 'online' ELSE 'offline' END),
            'sourceMode', COALESCE(NULLIF(b.source_mode, ''), 'camera')
        ) ORDER BY b.scheduled_start_time ASC NULLS LAST
    ) INTO v_scheduled
    FROM (
        SELECT * FROM public.live_broadcasts b
        WHERE b.school_id = p_school_id AND b.status = 'scheduled'
        ORDER BY b.scheduled_start_time ASC NULLS LAST
        LIMIT 8
    ) b;

    SELECT jsonb_agg(
        jsonb_build_object(
            'id', c.id::text,
            'title', COALESCE(c.title, 'Live Class'),
            'roomCode', COALESCE(c.room_code, ''),
            'status', LOWER(COALESCE(c.status, 'scheduled')),
            'classSection', TRIM(BOTH ' -' FROM COALESCE(ac.name, '') || CASE WHEN sec.name IS NOT NULL AND sec.name <> '' THEN ' - ' || sec.name ELSE '' END),
            'subjectName', COALESCE(s.name, 'General'),
            'hostName', COALESCE(pr.full_name, 'Host Teacher'),
            'viewersCount', COALESCE(c.viewer_count, 0)
        ) ORDER BY CASE WHEN LOWER(COALESCE(c.status, '')) IN ('live', 'ongoing') THEN 0 ELSE 1 END, c.scheduled_at DESC NULLS LAST
    ) INTO v_live_sessions
    FROM (
        SELECT * FROM public.live_classes
        WHERE school_id = p_school_id AND LOWER(COALESCE(status, '')) NOT IN ('cancelled', 'deleted')
        ORDER BY CASE WHEN LOWER(COALESCE(status, '')) IN ('live', 'ongoing') THEN 0 ELSE 1 END, COALESCE(scheduled_at, created_at) DESC
        LIMIT 25
    ) c
    LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
    LEFT JOIN public.academic_sections sec ON sec.id = c.section_id
    LEFT JOIN public.subjects s ON s.id = c.subject_id
    LEFT JOIN public.profiles pr ON pr.id = c.teacher_id;

    v_duration_sec := COALESCE(v_active_broadcast.current_duration_seconds, 0);
    IF v_active_broadcast.id IS NOT NULL AND v_active_broadcast.status = 'live' AND v_active_broadcast.started_at IS NOT NULL THEN
        v_duration_sec := GREATEST(v_duration_sec, EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - v_active_broadcast.started_at))::INTEGER);
    END IF;

    RETURN jsonb_build_object(
        'activeBroadcast', CASE WHEN v_active_broadcast.id IS NOT NULL THEN jsonb_build_object(
            'id', v_active_broadcast.id,
            'broadcastCode', v_active_broadcast.broadcast_code,
            'title', v_active_broadcast.title,
            'description', COALESCE(v_active_broadcast.description, ''),
            'category', COALESCE(v_active_broadcast.category, 'Education'),
            'privacy', COALESCE(v_active_broadcast.privacy, 'Public'),
            'streamQuality', COALESCE(v_active_broadcast.stream_quality, '1080p (Full HD)'),
            'bitrateMode', COALESCE(v_active_broadcast.bitrate_mode, 'Auto (Recommended)'),
            'status', v_active_broadcast.status,
            'uptimeSeconds', v_duration_sec,
            'currentViewers', COALESCE(v_active_broadcast.current_viewers, 0),
            'totalViews', COALESCE(v_active_broadcast.total_views, 0),
            'likesCount', COALESCE(v_active_broadcast.likes_count, 0),
            'streamHealth', COALESCE(v_active_broadcast.stream_health, 'Excellent'),
            'resolution', COALESCE(v_active_broadcast.resolution, '1080p'),
            'actualBitrateKbps', COALESCE(v_active_broadcast.actual_bitrate_kbps, 4500),
            'actualFps', COALESCE(v_active_broadcast.actual_fps, 30),
            'recordingUrl', v_active_broadcast.recording_url,
            'sessionId', v_active_broadcast.session_id::text,
            'classSubject', COALESCE(v_active_broadcast.class_subject_label, v_active_broadcast.linked_session_title, ''),
            'hostName', COALESCE(NULLIF(v_active_broadcast.host_name, ''), v_active_broadcast.linked_host_name, 'Host'),
            'meetingMode', COALESCE(NULLIF(v_active_broadcast.meeting_mode, ''), CASE WHEN v_active_broadcast.session_id IS NOT NULL THEN 'online' ELSE 'offline' END),
            'sourceMode', COALESCE(NULLIF(v_active_broadcast.source_mode, ''), 'camera'),
            'livekitRoomName', v_room_name,
            'isMicActive', COALESCE(v_active_broadcast.is_mic_active, FALSE),
            'isCamActive', COALESCE(v_active_broadcast.is_cam_active, FALSE),
            'isScreenActive', COALESCE(v_active_broadcast.is_screen_active, FALSE),
            'isWhiteboardActive', COALESCE(v_active_broadcast.is_whiteboard_active, FALSE),
            'egressStatus', COALESCE(v_active_broadcast.egress_status, 'idle'),
            'rtmpEgressId', v_active_broadcast.rtmp_egress_id
        ) ELSE NULL END,
        'destinations', COALESCE(v_destinations, '[]'::jsonb),
        'analyticsPoints', COALESCE(v_analytics, '[]'::jsonb),
        'scheduledBroadcasts', COALESCE(v_scheduled, '[]'::jsonb),
        'liveSessions', COALESCE(v_live_sessions, '[]'::jsonb)
    );
END;
$$;

-- Upgrade sp_create_broadcast cleanly without overload ambiguity
DROP FUNCTION IF EXISTS public.sp_create_broadcast(UUID, VARCHAR, TEXT, VARCHAR, VARCHAR, VARCHAR, VARCHAR, UUID, VARCHAR);
CREATE OR REPLACE FUNCTION public.sp_create_broadcast(
    p_school_id UUID,
    p_title VARCHAR,
    p_description TEXT,
    p_category VARCHAR,
    p_privacy VARCHAR,
    p_stream_quality VARCHAR,
    p_bitrate_mode VARCHAR,
    p_session_id UUID DEFAULT NULL,
    p_host_name VARCHAR DEFAULT NULL,
    p_meeting_mode VARCHAR DEFAULT NULL,
    p_source_mode VARCHAR DEFAULT 'camera'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_code VARCHAR(50);
    v_new_id INTEGER;
    v_inst_id INTEGER;
    v_res VARCHAR(50);
    v_kbps INTEGER;
    v_mode VARCHAR(32);
    v_src VARCHAR(32);
    v_room TEXT;
BEGIN
    v_inst_id := public.fn_broadcast_inst_id(p_school_id);
    v_code := 'BC-' || to_char(CURRENT_TIMESTAMP, 'YYYYMMDD-HH24MISS') || '-' || LPAD((FLOOR(RANDOM()*1000))::INT::TEXT, 3, '0');
    v_res := CASE
        WHEN p_stream_quality ILIKE '%4K%' THEN '2160p'
        WHEN p_stream_quality ILIKE '%720%' THEN '720p'
        WHEN p_stream_quality ILIKE '%480%' THEN '480p'
        ELSE '1080p'
    END;
    v_kbps := CASE
        WHEN p_bitrate_mode ILIKE '%6000%' THEN 6000
        WHEN p_bitrate_mode ILIKE '%3500%' THEN 3500
        WHEN p_bitrate_mode ILIKE '%1500%' THEN 1500
        WHEN v_res = '2160p' THEN 8000
        WHEN v_res = '720p' THEN 2500
        ELSE 4500
    END;
    v_mode := COALESCE(NULLIF(LOWER(TRIM(p_meeting_mode)), ''), CASE WHEN p_session_id IS NOT NULL THEN 'online' ELSE 'offline' END);
    IF v_mode NOT IN ('online', 'offline') THEN
        v_mode := CASE WHEN p_session_id IS NOT NULL THEN 'online' ELSE 'offline' END;
    END IF;
    v_src := COALESCE(NULLIF(LOWER(TRIM(p_source_mode)), ''), 'camera');
    IF v_src NOT IN ('camera', 'screen', 'whiteboard', 'camera_whiteboard', 'screen_camera') THEN
        v_src := 'camera';
    END IF;

    INSERT INTO public.live_broadcasts (
        broadcast_code, institute_id, school_id, session_id, host_name,
        title, description, category, privacy,
        stream_quality, bitrate_mode, resolution, target_bitrate_kbps, actual_bitrate_kbps,
        status, meeting_mode, source_mode,
        is_whiteboard_active
    ) VALUES (
        v_code, v_inst_id, p_school_id, p_session_id, p_host_name,
        COALESCE(NULLIF(TRIM(p_title), ''), 'Untitled Live Stream'),
        COALESCE(p_description, ''),
        COALESCE(NULLIF(p_category, ''), 'Education'),
        COALESCE(NULLIF(p_privacy, ''), 'Public'),
        COALESCE(NULLIF(p_stream_quality, ''), '1080p (Full HD)'),
        COALESCE(NULLIF(p_bitrate_mode, ''), 'Auto (Recommended)'),
        v_res, v_kbps, v_kbps,
        'draft', v_mode, v_src,
        v_src IN ('whiteboard', 'camera_whiteboard')
    ) RETURNING id INTO v_new_id;

    v_room := COALESCE(p_session_id::text, 'studio-' || REPLACE(p_school_id::text, '-', '') || '-bc-' || v_new_id::text);
    UPDATE public.live_broadcasts SET livekit_room_name = v_room WHERE id = v_new_id;

    PERFORM public.sp_seed_broadcast_destinations_if_empty(v_new_id, p_school_id);

    RETURN jsonb_build_object(
        'success', TRUE,
        'broadcastId', v_new_id,
        'broadcastCode', v_code,
        'livekitRoomName', v_room,
        'meetingMode', v_mode,
        'sourceMode', v_src,
        'message', 'Broadcast created successfully'
    );
END;
$$;

-- Upgrade sp_update_broadcast cleanly to allow switching between online session & offline studio mode
DROP FUNCTION IF EXISTS public.sp_update_broadcast(UUID, INTEGER, VARCHAR, TEXT, VARCHAR, VARCHAR, VARCHAR, VARCHAR, UUID, VARCHAR);
CREATE OR REPLACE FUNCTION public.sp_update_broadcast(
    p_school_id UUID,
    p_broadcast_id INTEGER,
    p_title VARCHAR,
    p_description TEXT,
    p_category VARCHAR,
    p_privacy VARCHAR,
    p_stream_quality VARCHAR,
    p_bitrate_mode VARCHAR,
    p_session_id UUID DEFAULT NULL,
    p_class_subject VARCHAR DEFAULT NULL,
    p_meeting_mode VARCHAR DEFAULT NULL,
    p_source_mode VARCHAR DEFAULT NULL,
    p_clear_session BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_res VARCHAR(50);
    v_kbps INTEGER;
    v_updated_id INTEGER;
    v_eff_session UUID;
    v_eff_mode VARCHAR(32);
    v_eff_src VARCHAR(32);
    v_room TEXT;
BEGIN
    v_res := CASE
        WHEN p_stream_quality ILIKE '%4K%' THEN '2160p'
        WHEN p_stream_quality ILIKE '%720%' THEN '720p'
        WHEN p_stream_quality ILIKE '%480%' THEN '480p'
        ELSE '1080p'
    END;
    v_kbps := CASE
        WHEN p_bitrate_mode ILIKE '%6000%' THEN 6000
        WHEN p_bitrate_mode ILIKE '%3500%' THEN 3500
        WHEN p_bitrate_mode ILIKE '%1500%' THEN 1500
        WHEN v_res = '2160p' THEN 8000
        WHEN v_res = '720p' THEN 2500
        ELSE 4500
    END;

    SELECT CASE
        WHEN p_clear_session THEN NULL
        ELSE COALESCE(p_session_id, session_id)
    END INTO v_eff_session
    FROM public.live_broadcasts
    WHERE id = p_broadcast_id AND school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Broadcast not found for update');
    END IF;

    v_eff_mode := CASE
        WHEN p_clear_session OR LOWER(COALESCE(p_meeting_mode, '')) = 'offline' THEN 'offline'
        WHEN v_eff_session IS NOT NULL AND LOWER(COALESCE(p_meeting_mode, '')) = '' THEN 'online'
        ELSE COALESCE(NULLIF(LOWER(TRIM(p_meeting_mode)), ''), 'online')
    END;
    IF v_eff_mode = 'offline' AND p_clear_session THEN
        v_eff_session := NULL;
    END IF;

    v_eff_src := CASE
        WHEN LOWER(TRIM(COALESCE(p_source_mode, ''))) IN ('camera', 'screen', 'whiteboard', 'camera_whiteboard', 'screen_camera')
            THEN LOWER(TRIM(p_source_mode))
        ELSE NULL
    END;

    v_room := COALESCE(v_eff_session::text, 'studio-' || REPLACE(p_school_id::text, '-', '') || '-bc-' || p_broadcast_id::text);

    UPDATE public.live_broadcasts
    SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
        description = COALESCE(p_description, description),
        category = COALESCE(NULLIF(p_category, ''), category),
        privacy = COALESCE(NULLIF(p_privacy, ''), privacy),
        stream_quality = COALESCE(NULLIF(p_stream_quality, ''), stream_quality),
        bitrate_mode = COALESCE(NULLIF(p_bitrate_mode, ''), bitrate_mode),
        resolution = CASE WHEN p_stream_quality IS NOT NULL THEN v_res ELSE resolution END,
        target_bitrate_kbps = CASE WHEN p_bitrate_mode IS NOT NULL OR p_stream_quality IS NOT NULL THEN v_kbps ELSE target_bitrate_kbps END,
        actual_bitrate_kbps = CASE WHEN p_bitrate_mode IS NOT NULL OR p_stream_quality IS NOT NULL THEN v_kbps ELSE actual_bitrate_kbps END,
        session_id = v_eff_session,
        class_subject_label = COALESCE(NULLIF(p_class_subject, ''), class_subject_label),
        meeting_mode = v_eff_mode,
        source_mode = COALESCE(v_eff_src, source_mode),
        livekit_room_name = v_room,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_broadcast_id AND school_id = p_school_id
    RETURNING id INTO v_updated_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'broadcastId', v_updated_id,
        'livekitRoomName', v_room,
        'meetingMode', v_eff_mode,
        'message', 'Stream setup saved'
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_update_broadcast_media_state(
    p_school_id UUID,
    p_broadcast_id INTEGER,
    p_meeting_mode TEXT DEFAULT NULL,
    p_source_mode TEXT DEFAULT NULL,
    p_is_mic_active BOOLEAN DEFAULT NULL,
    p_is_cam_active BOOLEAN DEFAULT NULL,
    p_is_screen_active BOOLEAN DEFAULT NULL,
    p_is_whiteboard_active BOOLEAN DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_b RECORD;
BEGIN
    UPDATE public.live_broadcasts
    SET meeting_mode = COALESCE(NULLIF(LOWER(TRIM(p_meeting_mode)), ''), meeting_mode),
        source_mode = COALESCE(NULLIF(LOWER(TRIM(p_source_mode)), ''), source_mode),
        is_mic_active = COALESCE(p_is_mic_active, is_mic_active),
        is_cam_active = COALESCE(p_is_cam_active, is_cam_active),
        is_screen_active = COALESCE(p_is_screen_active, is_screen_active),
        is_whiteboard_active = COALESCE(p_is_whiteboard_active, is_whiteboard_active),
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_broadcast_id AND school_id = p_school_id
    RETURNING * INTO v_b;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Broadcast not found');
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'broadcastId', v_b.id,
        'meetingMode', COALESCE(v_b.meeting_mode, 'online'),
        'sourceMode', COALESCE(v_b.source_mode, 'camera'),
        'isMicActive', COALESCE(v_b.is_mic_active, FALSE),
        'isCamActive', COALESCE(v_b.is_cam_active, FALSE),
        'isScreenActive', COALESCE(v_b.is_screen_active, FALSE),
        'isWhiteboardActive', COALESCE(v_b.is_whiteboard_active, FALSE),
        'livekitRoomName', COALESCE(v_b.livekit_room_name, v_b.session_id::text, 'studio-' || REPLACE(p_school_id::text, '-', '') || '-bc-' || v_b.id::text)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_get_broadcast_join_context(
    p_school_id UUID,
    p_broadcast_id INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_b RECORD;
    v_room TEXT;
    v_rtmp_urls JSONB;
BEGIN
    SELECT * INTO v_b
    FROM public.live_broadcasts
    WHERE id = p_broadcast_id AND school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE, 'message', 'Broadcast not found');
    END IF;

    v_room := COALESCE(
        NULLIF(v_b.livekit_room_name, ''),
        v_b.session_id::text,
        'studio-' || REPLACE(p_school_id::text, '-', '') || '-bc-' || v_b.id::text
    );

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', d.id,
            'platformKey', d.platform_key,
            'destinationName', d.destination_name,
            'rtmpUrl', d.rtmp_url,
            'streamKey', COALESCE(d.stream_key, ''),
            'fullRtmpUrl', RTRIM(d.rtmp_url, '/') || '/' || TRIM(COALESCE(d.stream_key, ''))
        ) ORDER BY d.id ASC
    ), '[]'::jsonb)
    INTO v_rtmp_urls
    FROM public.broadcast_destinations d
    WHERE d.broadcast_id = v_b.id
      AND d.is_active = TRUE
      AND NULLIF(TRIM(COALESCE(d.stream_key, '')), '') IS NOT NULL
      AND d.rtmp_url ~* '^rtmps?://';

    RETURN jsonb_build_object(
        'found', TRUE,
        'broadcastId', v_b.id,
        'title', v_b.title,
        'status', v_b.status,
        'meetingMode', COALESCE(v_b.meeting_mode, CASE WHEN v_b.session_id IS NOT NULL THEN 'online' ELSE 'offline' END),
        'sourceMode', COALESCE(v_b.source_mode, 'camera'),
        'sessionId', v_b.session_id::text,
        'livekitRoomName', v_room,
        'streamQuality', COALESCE(v_b.stream_quality, '1080p (Full HD)'),
        'activeRtmpDestinations', v_rtmp_urls
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_update_broadcast_egress_state(
    p_school_id UUID,
    p_broadcast_id INTEGER,
    p_egress_id TEXT DEFAULT NULL,
    p_egress_status TEXT DEFAULT 'idle',
    p_stream_health TEXT DEFAULT NULL,
    p_dest_sync_status TEXT DEFAULT NULL,
    p_dest_error TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.live_broadcasts
    SET rtmp_egress_id = COALESCE(NULLIF(p_egress_id, ''), rtmp_egress_id),
        egress_id = COALESCE(NULLIF(p_egress_id, ''), egress_id),
        egress_status = COALESCE(NULLIF(p_egress_status, ''), egress_status),
        stream_health = COALESCE(NULLIF(p_stream_health, ''), stream_health),
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_broadcast_id AND school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Broadcast not found');
    END IF;

    IF p_dest_sync_status IS NOT NULL THEN
        UPDATE public.broadcast_destinations
        SET sync_status = p_dest_sync_status,
            is_connected = (p_dest_sync_status IN ('streaming', 'connected')),
            error_message = p_dest_error,
            updated_at = CURRENT_TIMESTAMP
        WHERE broadcast_id = p_broadcast_id AND is_active = TRUE;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'broadcastId', p_broadcast_id,
        'egressStatus', p_egress_status,
        'egressId', p_egress_id
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_record_broadcast_heartbeat(
    p_school_id UUID,
    p_broadcast_id INTEGER,
    p_like_delta INTEGER DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_b RECORD;
    v_elapsed INTEGER;
    v_points JSONB;
BEGIN
    SELECT * INTO v_b FROM public.live_broadcasts WHERE id = p_broadcast_id AND school_id = p_school_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Broadcast not found');
    END IF;

    v_elapsed := CASE
        WHEN v_b.status = 'live' AND v_b.started_at IS NOT NULL THEN
            GREATEST(COALESCE(v_b.current_duration_seconds, 0), EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - v_b.started_at))::INTEGER)
        ELSE COALESCE(v_b.current_duration_seconds, 0)
    END;

    UPDATE public.live_broadcasts
    SET current_duration_seconds = v_elapsed,
        likes_count = GREATEST(0, COALESCE(likes_count, 0) + COALESCE(p_like_delta, 0)),
        total_views = CASE WHEN status = 'live' THEN GREATEST(COALESCE(total_views, 0), COALESCE(current_viewers, 0)) ELSE total_views END,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_broadcast_id AND school_id = p_school_id
    RETURNING * INTO v_b;

    IF v_b.status = 'live' THEN
        INSERT INTO public.broadcast_analytics_snapshots (broadcast_id, minute_mark, viewer_count)
        VALUES (p_broadcast_id, to_char(CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kolkata', 'HH24:MI'), COALESCE(v_b.current_viewers, 0));
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object('minuteMark', sub.minute_mark, 'viewerCount', sub.viewer_count) ORDER BY sub.id ASC
    ), '[]'::jsonb) INTO v_points
    FROM (
        SELECT id, minute_mark, viewer_count
        FROM public.broadcast_analytics_snapshots
        WHERE broadcast_id = p_broadcast_id
        ORDER BY id DESC LIMIT 24
    ) sub;

    RETURN jsonb_build_object(
        'success', TRUE,
        'likesCount', COALESCE(v_b.likes_count, 0),
        'currentViewers', COALESCE(v_b.current_viewers, 0),
        'uptimeSeconds', v_elapsed,
        'analyticsPoints', v_points
    );
END;
$$;
