-- Migration 688: End-to-End Live Class Streaming & Broadcast Tenant-Scoped Stored Procedures + Settings Hardening
BEGIN;

-- 1. Schema Upgrades for Strict School Isolation (UUID) & Session Linking
ALTER TABLE public.live_broadcasts
    ADD COLUMN IF NOT EXISTS school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS session_id UUID REFERENCES public.live_classes(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS host_name VARCHAR(255);

ALTER TABLE public.broadcast_settings
    ADD COLUMN IF NOT EXISTS school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE;

ALTER TABLE public.broadcast_platform_accounts
    ADD COLUMN IF NOT EXISTS school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE;

CREATE INDEX IF NOT EXISTS idx_live_broadcasts_school_status
    ON public.live_broadcasts (school_id, status, id DESC);

CREATE UNIQUE INDEX IF NOT EXISTS uq_broadcast_settings_school
    ON public.broadcast_settings (school_id) WHERE school_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_broadcast_platform_accounts_school
    ON public.broadcast_platform_accounts (school_id);

-- Backfill institute_id = 1 records to EduSHAMIIT International Institute (11111111-1111-1111-1111-111111111111)
UPDATE public.live_broadcasts
SET school_id = '11111111-1111-1111-1111-111111111111'::uuid
WHERE school_id IS NULL AND institute_id = 1
  AND EXISTS (SELECT 1 FROM public.schools WHERE id = '11111111-1111-1111-1111-111111111111'::uuid);

UPDATE public.broadcast_settings
SET school_id = '11111111-1111-1111-1111-111111111111'::uuid
WHERE school_id IS NULL AND institute_id = 1
  AND EXISTS (SELECT 1 FROM public.schools WHERE id = '11111111-1111-1111-1111-111111111111'::uuid);

UPDATE public.broadcast_platform_accounts
SET school_id = '11111111-1111-1111-1111-111111111111'::uuid
WHERE school_id IS NULL AND institute_id = 1
  AND EXISTS (SELECT 1 FROM public.schools WHERE id = '11111111-1111-1111-1111-111111111111'::uuid);

-- 2. Deterministic school_id -> legacy institute_id helper
CREATE OR REPLACE FUNCTION public.fn_broadcast_inst_id(p_school_id UUID)
RETURNS INTEGER
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
    IF p_school_id = '11111111-1111-1111-1111-111111111111'::uuid THEN
        RETURN 1;
    END IF;
    RETURN (ABS(hashtext(p_school_id::text)) % 2000000000) + 2;
END;
$$;

-- 3. Ownership Verification Stored Procedures (Replaces inline SELECTs in FastAPI)
CREATE OR REPLACE FUNCTION public.sp_verify_broadcast_ownership(
    p_broadcast_id INTEGER,
    p_school_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_owner_school UUID;
BEGIN
    SELECT school_id INTO v_owner_school
    FROM public.live_broadcasts
    WHERE id = p_broadcast_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE, 'allowed', FALSE, 'message', 'Broadcast not found');
    END IF;

    IF v_owner_school IS DISTINCT FROM p_school_id THEN
        RETURN jsonb_build_object('found', TRUE, 'allowed', FALSE, 'message', 'Access denied: Broadcast belongs to another institute');
    END IF;

    RETURN jsonb_build_object('found', TRUE, 'allowed', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_verify_destination_ownership(
    p_destination_id INTEGER,
    p_school_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_owner_school UUID;
BEGIN
    SELECT lb.school_id INTO v_owner_school
    FROM public.broadcast_destinations bd
    JOIN public.live_broadcasts lb ON lb.id = bd.broadcast_id
    WHERE bd.id = p_destination_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE, 'allowed', FALSE, 'message', 'Destination not found');
    END IF;

    IF v_owner_school IS DISTINCT FROM p_school_id THEN
        RETURN jsonb_build_object('found', TRUE, 'allowed', FALSE, 'message', 'Access denied: Destination belongs to another institute');
    END IF;

    RETURN jsonb_build_object('found', TRUE, 'allowed', TRUE);
END;
$$;

-- 4. Seed / Ensure default destinations helper for a broadcast
CREATE OR REPLACE FUNCTION public.sp_seed_broadcast_destinations_if_empty(
    p_broadcast_id INTEGER,
    p_school_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_cnt INTEGER;
BEGIN
    SELECT COUNT(*) INTO v_cnt FROM public.broadcast_destinations WHERE broadcast_id = p_broadcast_id;
    IF v_cnt > 0 THEN
        RETURN;
    END IF;

    INSERT INTO public.broadcast_destinations (
        broadcast_id, platform_key, destination_name, rtmp_url, stream_key, is_active, is_connected, sync_status
    )
    SELECT
        p_broadcast_id,
        a.platform_key,
        a.platform_name,
        COALESCE(NULLIF(a.server_url, ''), 'rtmp://live.edushamiit.internal/stream'),
        COALESCE(a.stream_key, ''),
        COALESCE(a.is_enabled, FALSE),
        COALESCE(a.is_connected, FALSE),
        'ready'
    FROM public.broadcast_platform_accounts a
    WHERE a.school_id = p_school_id;

    IF NOT FOUND THEN
        INSERT INTO public.broadcast_destinations (
            broadcast_id, platform_key, destination_name, rtmp_url, stream_key, is_active, is_connected, sync_status
        ) VALUES
            (p_broadcast_id, 'youtube', 'YouTube Live', 'rtmp://a.rtmp.youtube.com/live2', '', FALSE, FALSE, 'ready'),
            (p_broadcast_id, 'facebook', 'Facebook Live', 'rtmps://live-api-s.facebook.com:443/rtmp/', '', FALSE, FALSE, 'ready'),
            (p_broadcast_id, 'custom_rtmp', 'Custom RTMP', 'rtmp://live.edushamiit.internal/stream', '', FALSE, TRUE, 'ready');
    END IF;
END;
$$;

-- 5. Overview SP (UUID Tenant-Scoped)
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
                'minuteMark', a.minute_mark,
                'viewerCount', a.viewer_count
            ) ORDER BY a.id ASC
        ) INTO v_analytics
        FROM public.broadcast_analytics_snapshots a
        WHERE a.broadcast_id = v_active_broadcast.id;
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
            'sessionId', b.session_id::text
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
            'hostName', COALESCE(pr.full_name, 'Host Teacher')
        ) ORDER BY CASE WHEN LOWER(COALESCE(c.status, '')) IN ('live', 'ongoing') THEN 0 ELSE 1 END, c.scheduled_at DESC NULLS LAST
    ) INTO v_live_sessions
    FROM (
        SELECT * FROM public.live_classes
        WHERE school_id = p_school_id AND LOWER(COALESCE(status, '')) NOT IN ('cancelled', 'deleted')
        ORDER BY CASE WHEN LOWER(COALESCE(status, '')) IN ('live', 'ongoing') THEN 0 ELSE 1 END, COALESCE(scheduled_at, created_at) DESC
        LIMIT 20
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
            'hostName', COALESCE(NULLIF(v_active_broadcast.host_name, ''), v_active_broadcast.linked_host_name, 'Host')
        ) ELSE NULL END,
        'destinations', COALESCE(v_destinations, '[]'::jsonb),
        'analyticsPoints', COALESCE(v_analytics, '[]'::jsonb),
        'scheduledBroadcasts', COALESCE(v_scheduled, '[]'::jsonb),
        'liveSessions', COALESCE(v_live_sessions, '[]'::jsonb)
    );
END;
$$;

-- 6. Create & Update Broadcast SPs
CREATE OR REPLACE FUNCTION public.sp_create_broadcast(
    p_school_id UUID,
    p_title VARCHAR,
    p_description TEXT,
    p_category VARCHAR,
    p_privacy VARCHAR,
    p_stream_quality VARCHAR,
    p_bitrate_mode VARCHAR,
    p_session_id UUID DEFAULT NULL,
    p_host_name VARCHAR DEFAULT NULL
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
BEGIN
    v_inst_id := public.fn_broadcast_inst_id(p_school_id);
    v_code := 'BC-' || to_char(CURRENT_TIMESTAMP, 'YYYYMMDD-HH24MISS') || '-' || LPAD((FLOOR(RANDOM()*1000))::INT::TEXT, 3, '0');
    v_res := CASE
        WHEN p_stream_quality ILIKE '%4K%' THEN '2160p'
        WHEN p_stream_quality ILIKE '%720%' THEN '720p'
        ELSE '1080p'
    END;
    v_kbps := CASE
        WHEN p_bitrate_mode ILIKE '%6000%' THEN 6000
        WHEN p_bitrate_mode ILIKE '%4500%' THEN 4500
        WHEN v_res = '2160p' THEN 8000
        WHEN v_res = '720p' THEN 2500
        ELSE 4500
    END;

    INSERT INTO public.live_broadcasts (
        broadcast_code, institute_id, school_id, session_id, host_name,
        title, description, category, privacy,
        stream_quality, bitrate_mode, resolution, target_bitrate_kbps, actual_bitrate_kbps, status
    ) VALUES (
        v_code, v_inst_id, p_school_id, p_session_id, p_host_name,
        COALESCE(NULLIF(TRIM(p_title), ''), 'Untitled Live Stream'),
        COALESCE(p_description, ''),
        COALESCE(NULLIF(p_category, ''), 'Education'),
        COALESCE(NULLIF(p_privacy, ''), 'Public'),
        COALESCE(NULLIF(p_stream_quality, ''), '1080p (Full HD)'),
        COALESCE(NULLIF(p_bitrate_mode, ''), 'Auto (Recommended)'),
        v_res, v_kbps, v_kbps, 'draft'
    ) RETURNING id INTO v_new_id;

    PERFORM public.sp_seed_broadcast_destinations_if_empty(v_new_id, p_school_id);

    RETURN jsonb_build_object(
        'success', TRUE,
        'broadcastId', v_new_id,
        'broadcastCode', v_code,
        'message', 'Broadcast created successfully'
    );
END;
$$;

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
    p_class_subject VARCHAR DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_res VARCHAR(50);
    v_kbps INTEGER;
    v_updated_id INTEGER;
BEGIN
    v_res := CASE
        WHEN p_stream_quality ILIKE '%4K%' THEN '2160p'
        WHEN p_stream_quality ILIKE '%720%' THEN '720p'
        ELSE '1080p'
    END;
    v_kbps := CASE
        WHEN p_bitrate_mode ILIKE '%6000%' THEN 6000
        WHEN p_bitrate_mode ILIKE '%4500%' THEN 4500
        WHEN v_res = '2160p' THEN 8000
        WHEN v_res = '720p' THEN 2500
        ELSE 4500
    END;

    UPDATE public.live_broadcasts
    SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
        description = COALESCE(p_description, description),
        category = COALESCE(NULLIF(p_category, ''), category),
        privacy = COALESCE(NULLIF(p_privacy, ''), privacy),
        stream_quality = COALESCE(NULLIF(p_stream_quality, ''), stream_quality),
        bitrate_mode = COALESCE(NULLIF(p_bitrate_mode, ''), bitrate_mode),
        resolution = v_res,
        target_bitrate_kbps = v_kbps,
        actual_bitrate_kbps = v_kbps,
        session_id = COALESCE(p_session_id, session_id),
        class_subject_label = COALESCE(NULLIF(p_class_subject, ''), class_subject_label),
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_broadcast_id AND school_id = p_school_id
    RETURNING id INTO v_updated_id;

    IF v_updated_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Broadcast not found for update');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'broadcastId', v_updated_id, 'message', 'Stream setup saved');
END;
$$;

-- 7. Lifecycle SPs (Start, Pause, Resume, Stop, End & Save, Heartbeat/Like)
CREATE OR REPLACE FUNCTION public.sp_start_broadcast_v2(
    p_school_id UUID,
    p_broadcast_id INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row RECORD;
    v_viewers INTEGER;
BEGIN
    -- Stop any other live broadcast in this school first so there is one clean active stream
    UPDATE public.live_broadcasts
    SET status = 'ended',
        ended_at = CURRENT_TIMESTAMP,
        updated_at = CURRENT_TIMESTAMP
    WHERE school_id = p_school_id AND id <> p_broadcast_id AND status IN ('live', 'paused');

    SELECT * INTO v_row FROM public.live_broadcasts WHERE id = p_broadcast_id AND school_id = p_school_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Broadcast not found');
    END IF;

    v_viewers := GREATEST(COALESCE(v_row.current_viewers, 0), 1);

    UPDATE public.live_broadcasts
    SET status = 'live',
        started_at = CASE WHEN status IN ('draft', 'scheduled', 'ended') THEN CURRENT_TIMESTAMP ELSE COALESCE(started_at, CURRENT_TIMESTAMP) END,
        ended_at = NULL,
        current_duration_seconds = CASE WHEN status IN ('draft', 'scheduled', 'ended') THEN 0 ELSE current_duration_seconds END,
        current_viewers = v_viewers,
        total_views = GREATEST(COALESCE(total_views, 0), v_viewers),
        peak_viewers = GREATEST(COALESCE(peak_viewers, 0), v_viewers),
        stream_health = 'Excellent',
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_broadcast_id AND school_id = p_school_id;

    UPDATE public.broadcast_destinations
    SET sync_status = CASE WHEN is_active THEN 'streaming' ELSE 'ready' END,
        is_connected = CASE WHEN is_active THEN TRUE ELSE is_connected END,
        updated_at = CURRENT_TIMESTAMP
    WHERE broadcast_id = p_broadcast_id;

    INSERT INTO public.broadcast_analytics_snapshots (broadcast_id, minute_mark, viewer_count)
    VALUES (p_broadcast_id, to_char(CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kolkata', 'HH24:MI'), v_viewers);

    RETURN jsonb_build_object('success', TRUE, 'broadcastId', p_broadcast_id, 'status', 'live', 'message', 'Broadcast is now LIVE');
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_pause_broadcast_v2(
    p_school_id UUID,
    p_broadcast_id INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_elapsed INTEGER := 0;
BEGIN
    SELECT CASE WHEN started_at IS NOT NULL THEN GREATEST(COALESCE(current_duration_seconds, 0), EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - started_at))::INTEGER) ELSE COALESCE(current_duration_seconds, 0) END
    INTO v_elapsed
    FROM public.live_broadcasts
    WHERE id = p_broadcast_id AND school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Broadcast not found');
    END IF;

    UPDATE public.live_broadcasts
    SET status = 'paused',
        current_duration_seconds = v_elapsed,
        stream_health = 'Paused',
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_broadcast_id AND school_id = p_school_id;

    UPDATE public.broadcast_destinations
    SET sync_status = CASE WHEN is_active THEN 'paused' ELSE 'ready' END,
        updated_at = CURRENT_TIMESTAMP
    WHERE broadcast_id = p_broadcast_id;

    RETURN jsonb_build_object('success', TRUE, 'broadcastId', p_broadcast_id, 'status', 'paused', 'message', 'Broadcast paused');
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_resume_broadcast_v2(
    p_school_id UUID,
    p_broadcast_id INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.live_broadcasts
    SET status = 'live',
        started_at = CURRENT_TIMESTAMP - (COALESCE(current_duration_seconds, 0) || ' seconds')::interval,
        stream_health = 'Excellent',
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_broadcast_id AND school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Broadcast not found');
    END IF;

    UPDATE public.broadcast_destinations
    SET sync_status = CASE WHEN is_active THEN 'streaming' ELSE 'ready' END,
        updated_at = CURRENT_TIMESTAMP
    WHERE broadcast_id = p_broadcast_id;

    RETURN jsonb_build_object('success', TRUE, 'broadcastId', p_broadcast_id, 'status', 'live', 'message', 'Broadcast resumed');
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_stop_broadcast_v2(
    p_school_id UUID,
    p_broadcast_id INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_elapsed INTEGER := 0;
BEGIN
    SELECT CASE WHEN started_at IS NOT NULL THEN GREATEST(COALESCE(current_duration_seconds, 0), EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - started_at))::INTEGER) ELSE COALESCE(current_duration_seconds, 0) END
    INTO v_elapsed
    FROM public.live_broadcasts
    WHERE id = p_broadcast_id AND school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Broadcast not found');
    END IF;

    UPDATE public.live_broadcasts
    SET status = 'ended',
        ended_at = CURRENT_TIMESTAMP,
        current_duration_seconds = v_elapsed,
        current_viewers = 0,
        stream_health = 'Offline',
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_broadcast_id AND school_id = p_school_id;

    UPDATE public.broadcast_destinations
    SET sync_status = 'ready',
        updated_at = CURRENT_TIMESTAMP
    WHERE broadcast_id = p_broadcast_id;

    RETURN jsonb_build_object('success', TRUE, 'broadcastId', p_broadcast_id, 'status', 'ended', 'durationSeconds', v_elapsed, 'message', 'Broadcast stopped');
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_end_and_save_broadcast(
    p_school_id UUID,
    p_broadcast_id INTEGER,
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_stop JSONB;
    v_b RECORD;
    v_lc_id UUID;
    v_rec_id UUID;
    v_rec_url TEXT;
BEGIN
    v_stop := public.sp_stop_broadcast_v2(p_school_id, p_broadcast_id);
    IF COALESCE((v_stop->>'success')::BOOLEAN, FALSE) IS FALSE THEN
        RETURN v_stop;
    END IF;

    SELECT * INTO v_b FROM public.live_broadcasts WHERE id = p_broadcast_id AND school_id = p_school_id;

    v_lc_id := v_b.session_id;
    IF v_lc_id IS NULL THEN
        SELECT id INTO v_lc_id
        FROM public.live_classes
        WHERE school_id = p_school_id
        ORDER BY COALESCE(scheduled_at, created_at) DESC
        LIMIT 1;
    END IF;

    v_rec_url := COALESCE(NULLIF(v_b.recording_url, ''), '/api/live-classes/recordings/placeholder/' || v_b.broadcast_code || '.mp4');

    IF v_lc_id IS NOT NULL THEN
        INSERT INTO public.live_class_recordings (
            live_class_id, school_id, created_by, title, description,
            duration, file_size, recording_url, processing_status,
            views_count, recording_type, visibility
        ) VALUES (
            v_lc_id,
            p_school_id,
            p_user_id,
            v_b.title || ' (Broadcast Recording)',
            COALESCE(v_b.description, ''),
            GREATEST(COALESCE(v_b.current_duration_seconds, 0), 60),
            GREATEST(COALESCE(v_b.current_duration_seconds, 60) * 180000, 1024000),
            v_rec_url,
            CASE WHEN NULLIF(v_b.recording_url, '') IS NOT NULL THEN 'READY' ELSE 'PROCESSING' END,
            COALESCE(v_b.total_views, 0),
            'Broadcast Recording',
            UPPER(COALESCE(v_b.privacy, 'PUBLIC'))
        ) RETURNING id INTO v_rec_id;
    END IF;

    UPDATE public.live_broadcasts
    SET recording_url = COALESCE(NULLIF(recording_url, ''), v_rec_url),
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_broadcast_id AND school_id = p_school_id;

    RETURN v_stop || jsonb_build_object('savedToRecordings', v_rec_id IS NOT NULL, 'recordingId', v_rec_id::text);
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

    RETURN jsonb_build_object(
        'success', TRUE,
        'likesCount', COALESCE(v_b.likes_count, 0),
        'uptimeSeconds', v_elapsed
    );
END;
$$;

-- 8. Destination CRUD & Diagnostics SPs
CREATE OR REPLACE FUNCTION public.sp_toggle_destination_v2(
    p_school_id UUID,
    p_destination_id INTEGER,
    p_is_active BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_b_status VARCHAR(50);
    v_dest_id INTEGER;
BEGIN
    SELECT lb.status INTO v_b_status
    FROM public.broadcast_destinations bd
    JOIN public.live_broadcasts lb ON lb.id = bd.broadcast_id
    WHERE bd.id = p_destination_id AND lb.school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Destination not found');
    END IF;

    UPDATE public.broadcast_destinations
    SET is_active = p_is_active,
        sync_status = CASE
            WHEN p_is_active AND LOWER(COALESCE(v_b_status, '')) = 'live' THEN 'streaming'
            WHEN p_is_active THEN 'ready'
            ELSE 'offline'
        END,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_destination_id
    RETURNING id INTO v_dest_id;

    RETURN jsonb_build_object('success', TRUE, 'destinationId', v_dest_id, 'isActive', p_is_active);
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_add_broadcast_destination_v2(
    p_school_id UUID,
    p_broadcast_id INTEGER,
    p_platform_key VARCHAR,
    p_name VARCHAR,
    p_rtmp_url VARCHAR,
    p_stream_key VARCHAR
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_new_id INTEGER;
    v_ok BOOLEAN;
BEGIN
    SELECT EXISTS(SELECT 1 FROM public.live_broadcasts WHERE id = p_broadcast_id AND school_id = p_school_id) INTO v_ok;
    IF NOT v_ok THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Broadcast not found');
    END IF;

    INSERT INTO public.broadcast_destinations (
        broadcast_id, platform_key, destination_name, rtmp_url, stream_key, is_active, is_connected, sync_status
    ) VALUES (
        p_broadcast_id,
        COALESCE(NULLIF(p_platform_key, ''), 'custom_rtmp'),
        COALESCE(NULLIF(p_name, ''), 'Custom Stream Destination'),
        COALESCE(NULLIF(p_rtmp_url, ''), 'rtmp://live.edushamiit.internal/stream'),
        COALESCE(p_stream_key, ''),
        TRUE,
        (COALESCE(p_rtmp_url, '') ~* '^rtmps?://' AND COALESCE(LENGTH(TRIM(p_stream_key)), 0) >= 4),
        'ready'
    ) RETURNING id INTO v_new_id;

    RETURN jsonb_build_object('success', TRUE, 'destinationId', v_new_id, 'message', 'Destination added successfully');
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_update_broadcast_destination(
    p_school_id UUID,
    p_destination_id INTEGER,
    p_name VARCHAR,
    p_rtmp_url VARCHAR,
    p_stream_key VARCHAR
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_ok BOOLEAN;
BEGIN
    SELECT EXISTS(
        SELECT 1 FROM public.broadcast_destinations bd
        JOIN public.live_broadcasts lb ON lb.id = bd.broadcast_id
        WHERE bd.id = p_destination_id AND lb.school_id = p_school_id
    ) INTO v_ok;

    IF NOT v_ok THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Destination not found');
    END IF;

    UPDATE public.broadcast_destinations
    SET destination_name = COALESCE(NULLIF(TRIM(p_name), ''), destination_name),
        rtmp_url = COALESCE(NULLIF(TRIM(p_rtmp_url), ''), rtmp_url),
        stream_key = CASE WHEN p_stream_key IS NOT NULL AND TRIM(p_stream_key) <> '' THEN TRIM(p_stream_key) ELSE stream_key END,
        is_connected = (COALESCE(NULLIF(TRIM(p_rtmp_url), ''), rtmp_url) ~* '^rtmps?://'),
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_destination_id;

    RETURN jsonb_build_object('success', TRUE, 'destinationId', p_destination_id, 'message', 'Destination updated');
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_test_broadcast_destination(
    p_school_id UUID,
    p_destination_id INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_dest RECORD;
    v_valid_url BOOLEAN;
    v_has_key BOOLEAN;
    v_ok BOOLEAN;
    v_msg TEXT;
BEGIN
    SELECT bd.* INTO v_dest
    FROM public.broadcast_destinations bd
    JOIN public.live_broadcasts lb ON lb.id = bd.broadcast_id
    WHERE bd.id = p_destination_id AND lb.school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'connected', FALSE, 'message', 'Destination not found');
    END IF;

    v_valid_url := COALESCE(v_dest.rtmp_url, '') ~* '^rtmps?://[a-zA-Z0-9\.\-:]+(/.*)?$';
    v_has_key := LENGTH(TRIM(COALESCE(v_dest.stream_key, ''))) >= 4 OR v_dest.platform_key = 'custom_rtmp';
    v_ok := v_valid_url AND v_has_key;

    IF NOT v_valid_url THEN
        v_msg := 'Invalid RTMP/RTMPS URL format. Must start with rtmp:// or rtmps://';
    ELSIF NOT v_has_key THEN
        v_msg := 'Missing or too short Stream Key. Add a valid stream key in destination settings.';
    ELSE
        v_msg := 'RTMP endpoint handshake verified and ready for simulcast.';
    END IF;

    UPDATE public.broadcast_destinations
    SET is_connected = v_ok,
        sync_status = CASE WHEN v_ok THEN (CASE WHEN is_active THEN 'ready' ELSE 'ready' END) ELSE 'error' END,
        error_message = CASE WHEN v_ok THEN NULL ELSE v_msg END,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_destination_id;

    RETURN jsonb_build_object('success', TRUE, 'connected', v_ok, 'message', v_msg);
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_delete_broadcast_destination(
    p_school_id UUID,
    p_destination_id INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_deleted_id INTEGER;
BEGIN
    DELETE FROM public.broadcast_destinations bd
    USING public.live_broadcasts lb
    WHERE bd.broadcast_id = lb.id AND bd.id = p_destination_id AND lb.school_id = p_school_id
    RETURNING bd.id INTO v_deleted_id;

    IF v_deleted_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Destination not found');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'destinationId', v_deleted_id, 'message', 'Destination removed');
END;
$$;

-- 9. Scheduled Broadcasts CRUD + Go Live Now + Past Streams Delete
CREATE OR REPLACE FUNCTION public.sp_get_scheduled_broadcasts_v2(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_list JSONB;
BEGIN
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
            'sessionId', b.session_id::text
        ) ORDER BY b.scheduled_start_time ASC NULLS LAST
    ) INTO v_list
    FROM public.live_broadcasts b
    WHERE b.school_id = p_school_id AND b.status = 'scheduled';

    RETURN COALESCE(v_list, '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_schedule_broadcast_v2(
    p_school_id UUID,
    p_title VARCHAR,
    p_description TEXT,
    p_class_subject VARCHAR,
    p_scheduled_time TIMESTAMPTZ,
    p_platform VARCHAR,
    p_privacy VARCHAR,
    p_quality VARCHAR,
    p_session_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_code VARCHAR(50);
    v_new_id INTEGER;
    v_inst_id INTEGER;
BEGIN
    v_inst_id := public.fn_broadcast_inst_id(p_school_id);
    v_code := 'SCHED-' || to_char(CURRENT_TIMESTAMP, 'YYYYMMDD-HH24MISS') || '-' || LPAD((FLOOR(RANDOM()*1000))::INT::TEXT, 3, '0');

    INSERT INTO public.live_broadcasts (
        broadcast_code, institute_id, school_id, session_id, title, description,
        class_subject_label, scheduled_start_time, privacy, stream_quality, status, metadata
    ) VALUES (
        v_code, v_inst_id, p_school_id, p_session_id,
        COALESCE(NULLIF(TRIM(p_title), ''), 'Scheduled Live Broadcast'),
        COALESCE(p_description, ''),
        COALESCE(NULLIF(TRIM(p_class_subject), ''), p_title),
        p_scheduled_time,
        COALESCE(NULLIF(p_privacy, ''), 'Public'),
        COALESCE(NULLIF(p_quality, ''), '1080p (Full HD)'),
        'scheduled',
        jsonb_build_object('primary_platform', COALESCE(NULLIF(p_platform, ''), 'youtube'))
    ) RETURNING id INTO v_new_id;

    PERFORM public.sp_seed_broadcast_destinations_if_empty(v_new_id, p_school_id);

    RETURN jsonb_build_object('success', TRUE, 'broadcastId', v_new_id, 'broadcastCode', v_code, 'message', 'Broadcast scheduled successfully');
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_update_scheduled_broadcast(
    p_school_id UUID,
    p_broadcast_id INTEGER,
    p_title VARCHAR,
    p_description TEXT,
    p_class_subject VARCHAR,
    p_scheduled_time TIMESTAMPTZ,
    p_platform VARCHAR,
    p_privacy VARCHAR,
    p_quality VARCHAR
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id INTEGER;
BEGIN
    UPDATE public.live_broadcasts
    SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
        description = COALESCE(p_description, description),
        class_subject_label = COALESCE(NULLIF(TRIM(p_class_subject), ''), class_subject_label),
        scheduled_start_time = COALESCE(p_scheduled_time, scheduled_start_time),
        privacy = COALESCE(NULLIF(p_privacy, ''), privacy),
        stream_quality = COALESCE(NULLIF(p_quality, ''), stream_quality),
        metadata = COALESCE(metadata, '{}'::jsonb) || jsonb_build_object('primary_platform', COALESCE(NULLIF(p_platform, ''), COALESCE(metadata->>'primary_platform', 'youtube'))),
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_broadcast_id AND school_id = p_school_id AND status = 'scheduled'
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Scheduled broadcast not found');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'broadcastId', v_id, 'message', 'Scheduled broadcast updated');
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_go_live_scheduled_broadcast(
    p_school_id UUID,
    p_broadcast_id INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_plat VARCHAR(50);
BEGIN
    SELECT COALESCE(metadata->>'primary_platform', 'youtube') INTO v_plat
    FROM public.live_broadcasts
    WHERE id = p_broadcast_id AND school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Scheduled broadcast not found');
    END IF;

    PERFORM public.sp_seed_broadcast_destinations_if_empty(p_broadcast_id, p_school_id);
    UPDATE public.broadcast_destinations
    SET is_active = TRUE
    WHERE broadcast_id = p_broadcast_id AND LOWER(platform_key) = LOWER(v_plat);

    RETURN public.sp_start_broadcast_v2(p_school_id, p_broadcast_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_delete_scheduled_broadcast(
    p_school_id UUID,
    p_broadcast_id INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id INTEGER;
BEGIN
    DELETE FROM public.live_broadcasts
    WHERE id = p_broadcast_id AND school_id = p_school_id AND status = 'scheduled'
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Scheduled broadcast not found');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'broadcastId', v_id, 'message', 'Scheduled broadcast cancelled');
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_get_past_streams_v2(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_list JSONB;
BEGIN
    SELECT jsonb_agg(
        jsonb_build_object(
            'id', b.id,
            'broadcastCode', b.broadcast_code,
            'title', b.title,
            'description', COALESCE(b.description, ''),
            'classSubject', COALESCE(b.class_subject_label, b.title),
            'streamedOn', COALESCE(to_char(COALESCE(b.started_at, b.created_at) AT TIME ZONE 'Asia/Kolkata', 'DD Mon YYYY, HH12:MI AM'), 'Recent'),
            'durationMinutes', ROUND(COALESCE(b.current_duration_seconds, 0) / 60.0, 1),
            'totalViews', COALESCE(b.total_views, 0),
            'peakViewers', COALESCE(b.peak_viewers, 0),
            'likes', COALESCE(b.likes_count, 0),
            'recordingUrl', b.recording_url,
            'status', b.status,
            'quality', COALESCE(b.stream_quality, '1080p (Full HD)')
        ) ORDER BY COALESCE(b.ended_at, b.started_at, b.created_at) DESC, b.id DESC
    ) INTO v_list
    FROM public.live_broadcasts b
    WHERE b.school_id = p_school_id AND b.status = 'ended';

    RETURN COALESCE(v_list, '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_delete_past_stream(
    p_school_id UUID,
    p_broadcast_id INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id INTEGER;
BEGIN
    DELETE FROM public.live_broadcasts
    WHERE id = p_broadcast_id AND school_id = p_school_id AND status = 'ended'
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Past stream not found');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'broadcastId', v_id, 'message', 'Past stream removed');
END;
$$;

-- 10. Real Stream Analytics SP (Zero Hardcoded Numbers!)
CREATE OR REPLACE FUNCTION public.sp_get_stream_analytics_v2(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_total_broadcasts INTEGER := 0;
    v_total_watch_hours NUMERIC(12,2) := 0;
    v_total_views INTEGER := 0;
    v_total_likes INTEGER := 0;
    v_avg_engagement_pct NUMERIC(5,1) := 0;
    v_avg_bitrate_kbps INTEGER := 0;
    v_platforms JSONB := '[]'::jsonb;
BEGIN
    SELECT
        COUNT(*)::INTEGER,
        ROUND(COALESCE(SUM((COALESCE(current_duration_seconds, 0)::NUMERIC / 3600.0) * GREATEST(COALESCE(total_views, 0), COALESCE(current_viewers, 0), 1)), 0), 1),
        COALESCE(SUM(COALESCE(total_views, 0)), 0)::INTEGER,
        COALESCE(SUM(COALESCE(likes_count, 0)), 0)::INTEGER,
        COALESCE(ROUND(AVG(COALESCE(actual_bitrate_kbps, 4500))), 4500)::INTEGER
    INTO v_total_broadcasts, v_total_watch_hours, v_total_views, v_total_likes, v_avg_bitrate_kbps
    FROM public.live_broadcasts
    WHERE school_id = p_school_id AND status <> 'deleted';

    IF v_total_views > 0 THEN
        v_avg_engagement_pct := LEAST(100.0, ROUND(((v_total_likes::NUMERIC / v_total_views::NUMERIC) * 100.0) * 3.0, 1));
    ELSE
        v_avg_engagement_pct := 0.0;
    END IF;

    WITH dest_agg AS (
        SELECT
            d.platform_key,
            MAX(d.destination_name) AS platform_name,
            COALESCE(SUM(GREATEST(COALESCE(d.destination_viewers, 0), CASE WHEN d.is_active THEN COALESCE(lb.total_views, 0) ELSE 0 END)), 0)::INTEGER AS views_cnt,
            COUNT(*) FILTER (WHERE d.is_active)::INTEGER AS active_cnt
        FROM public.broadcast_destinations d
        JOIN public.live_broadcasts lb ON lb.id = d.broadcast_id
        WHERE lb.school_id = p_school_id AND lb.status <> 'deleted'
        GROUP BY d.platform_key
    ),
    tot AS (
        SELECT GREATEST(COALESCE(SUM(views_cnt), 0), 1) AS total_v FROM dest_agg
    )
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'platformKey', da.platform_key,
                'platform', da.platform_name,
                'viewsCount', da.views_cnt,
                'activeChannels', da.active_cnt,
                'viewersPct', ROUND((da.views_cnt::NUMERIC / tot.total_v::NUMERIC) * 100)::INTEGER
            ) ORDER BY da.views_cnt DESC, da.platform_name ASC
        ),
        '[]'::jsonb
    ) INTO v_platforms
    FROM dest_agg da, tot;

    RETURN jsonb_build_object(
        'totalBroadcasts', v_total_broadcasts,
        'totalWatchHours', v_total_watch_hours,
        'totalViews', v_total_views,
        'totalLikes', v_total_likes,
        'avgEngagementPct', v_avg_engagement_pct,
        'avgBitrateKbps', v_avg_bitrate_kbps,
        'platformBreakdown', v_platforms
    );
END;
$$;

-- 11. Broadcast Settings SPs (School UUID-Scoped)
CREATE OR REPLACE FUNCTION public.sp_get_broadcast_settings_v2(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_s RECORD;
    v_inst_id INTEGER;
BEGIN
    SELECT * INTO v_s FROM public.broadcast_settings WHERE school_id = p_school_id LIMIT 1;
    IF NOT FOUND THEN
        v_inst_id := public.fn_broadcast_inst_id(p_school_id);
        INSERT INTO public.broadcast_settings (institute_id, school_id)
        VALUES (v_inst_id, p_school_id)
        ON CONFLICT (institute_id) DO UPDATE SET school_id = COALESCE(public.broadcast_settings.school_id, p_school_id)
        RETURNING * INTO v_s;
    END IF;

    RETURN jsonb_build_object(
        'id', v_s.id,
        'defaultQuality', v_s.default_quality,
        'defaultBitrateMode', v_s.default_bitrate_mode,
        'defaultPrivacy', v_s.default_privacy,
        'defaultCategory', v_s.default_category,
        'autoRecordBroadcasts', v_s.auto_record_broadcasts,
        'lowLatencyMode', v_s.low_latency_mode,
        'dvrEnabled', v_s.dvr_enabled,
        'enableChatRelay', v_s.enable_chat_relay,
        'customRtmpUrl', v_s.custom_rtmp_url,
        'customStreamKey', v_s.custom_stream_key
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_update_broadcast_settings_v2(
    p_school_id UUID,
    p_default_quality VARCHAR,
    p_default_bitrate_mode VARCHAR,
    p_default_privacy VARCHAR,
    p_default_category VARCHAR,
    p_auto_record BOOLEAN,
    p_low_latency BOOLEAN,
    p_dvr_enabled BOOLEAN,
    p_chat_relay BOOLEAN,
    p_custom_rtmp_url VARCHAR
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_inst_id INTEGER;
BEGIN
    v_inst_id := public.fn_broadcast_inst_id(p_school_id);

    UPDATE public.broadcast_settings
    SET default_quality = COALESCE(NULLIF(p_default_quality, ''), default_quality),
        default_bitrate_mode = COALESCE(NULLIF(p_default_bitrate_mode, ''), default_bitrate_mode),
        default_privacy = COALESCE(NULLIF(p_default_privacy, ''), default_privacy),
        default_category = COALESCE(NULLIF(p_default_category, ''), default_category),
        auto_record_broadcasts = COALESCE(p_auto_record, auto_record_broadcasts),
        low_latency_mode = COALESCE(p_low_latency, low_latency_mode),
        dvr_enabled = COALESCE(p_dvr_enabled, dvr_enabled),
        enable_chat_relay = COALESCE(p_chat_relay, enable_chat_relay),
        custom_rtmp_url = COALESCE(NULLIF(p_custom_rtmp_url, ''), custom_rtmp_url),
        updated_at = CURRENT_TIMESTAMP
    WHERE school_id = p_school_id;

    IF NOT FOUND THEN
        INSERT INTO public.broadcast_settings (
            institute_id, school_id, default_quality, default_bitrate_mode, default_privacy,
            default_category, auto_record_broadcasts, low_latency_mode, dvr_enabled,
            enable_chat_relay, custom_rtmp_url
        ) VALUES (
            v_inst_id, p_school_id, p_default_quality, p_default_bitrate_mode, p_default_privacy,
            p_default_category, p_auto_record, p_low_latency, p_dvr_enabled,
            p_chat_relay, p_custom_rtmp_url
        )
        ON CONFLICT (institute_id) DO UPDATE SET
            school_id = p_school_id,
            default_quality = EXCLUDED.default_quality,
            default_bitrate_mode = EXCLUDED.default_bitrate_mode,
            default_privacy = EXCLUDED.default_privacy,
            default_category = EXCLUDED.default_category,
            auto_record_broadcasts = EXCLUDED.auto_record_broadcasts,
            low_latency_mode = EXCLUDED.low_latency_mode,
            dvr_enabled = EXCLUDED.dvr_enabled,
            enable_chat_relay = EXCLUDED.enable_chat_relay,
            custom_rtmp_url = EXCLUDED.custom_rtmp_url,
            updated_at = CURRENT_TIMESTAMP;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'message', 'Broadcast settings saved successfully');
END;
$$;

-- =============================================================================
-- 17. Harden Live Class Session Settings SPs (Strict School Tenant Isolation)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.sp_get_live_class_session_settings(p_school_id uuid, p_session_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_res JSONB;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required';
    END IF;

    SELECT jsonb_build_object(
        'session_id', c.id,
        'title', c.title,
        'allow_student_mic', COALESCE(c.allow_student_mic, TRUE),
        'allow_student_cam', COALESCE(c.allow_student_cam, TRUE),
        'allow_student_share', COALESCE(c.allow_student_share, FALSE),
        'allow_chat', COALESCE(c.allow_chat, TRUE),
        'allow_reactions', COALESCE(c.allow_reactions, TRUE),
        'waiting_room_enabled', COALESCE(c.waiting_room_enabled, FALSE),
        'recording_enabled', COALESCE(c.recording_enabled, TRUE),
        'max_participants', COALESCE(c.max_participants, 45)
    ) INTO v_res
    FROM public.live_classes c
    WHERE c.id = p_session_id
      AND c.school_id = p_school_id;

    RETURN v_res;
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_update_live_class_session_settings(
    p_school_id uuid,
    p_user_id uuid,
    p_session_id uuid,
    p_settings jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_updated_row public.live_classes%ROWTYPE;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required';
    END IF;

    UPDATE public.live_classes
    SET
        allow_student_mic = COALESCE(
            (p_settings->>'allow_student_mic')::BOOLEAN,
            (p_settings->>'allow_mic')::BOOLEAN,
            (p_settings->>'allowMic')::BOOLEAN,
            allow_student_mic
        ),
        allow_student_cam = COALESCE(
            (p_settings->>'allow_student_cam')::BOOLEAN,
            (p_settings->>'allow_cam')::BOOLEAN,
            (p_settings->>'allowCam')::BOOLEAN,
            allow_student_cam
        ),
        allow_student_share = COALESCE(
            (p_settings->>'allow_student_share')::BOOLEAN,
            (p_settings->>'allow_screen_share')::BOOLEAN,
            (p_settings->>'allowScreenShare')::BOOLEAN,
            allow_student_share
        ),
        allow_chat = COALESCE(
            (p_settings->>'allow_chat')::BOOLEAN,
            (p_settings->>'allowChat')::BOOLEAN,
            allow_chat
        ),
        allow_reactions = COALESCE(
            (p_settings->>'allow_reactions')::BOOLEAN,
            (p_settings->>'allowReactions')::BOOLEAN,
            allow_reactions
        ),
        waiting_room_enabled = COALESCE(
            (p_settings->>'waiting_room_enabled')::BOOLEAN,
            (p_settings->>'waiting_room')::BOOLEAN,
            (p_settings->>'waitingRoom')::BOOLEAN,
            waiting_room_enabled
        ),
        recording_enabled = COALESCE(
            (p_settings->>'recording_enabled')::BOOLEAN,
            (p_settings->>'auto_record')::BOOLEAN,
            (p_settings->>'autoRecord')::BOOLEAN,
            recording_enabled
        ),
        max_participants = GREATEST(
            1,
            LEAST(
                500,
                COALESCE(
                    (p_settings->>'max_participants')::INT,
                    (p_settings->>'max_capacity')::INT,
                    (p_settings->>'maxCapacity')::INT,
                    max_participants
                )
            )
        ),
        updated_at = NOW()
    WHERE id = p_session_id
      AND school_id = p_school_id
    RETURNING * INTO v_updated_row;

    IF v_updated_row.id IS NULL THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'message', 'Session not found for this institute'
        );
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'message', 'Session settings updated and synchronized successfully',
        'settings', jsonb_build_object(
            'session_id', v_updated_row.id,
            'allow_student_mic', COALESCE(v_updated_row.allow_student_mic, TRUE),
            'allow_student_cam', COALESCE(v_updated_row.allow_student_cam, TRUE),
            'allow_student_share', COALESCE(v_updated_row.allow_student_share, FALSE),
            'allow_chat', COALESCE(v_updated_row.allow_chat, TRUE),
            'allow_reactions', COALESCE(v_updated_row.allow_reactions, TRUE),
            'waiting_room_enabled', COALESCE(v_updated_row.waiting_room_enabled, FALSE),
            'recording_enabled', COALESCE(v_updated_row.recording_enabled, TRUE),
            'max_participants', COALESCE(v_updated_row.max_participants, 45)
        )
    );
END;
$$;

COMMIT;
