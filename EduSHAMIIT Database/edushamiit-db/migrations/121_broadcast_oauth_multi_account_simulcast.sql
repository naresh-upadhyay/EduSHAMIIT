-- =============================================================================
-- Migration 118: Broadcast OAuth Connected Accounts, YouTube Live API Lifecycle
-- & Multi-Platform Simulcast Support (Enterprise SP-First)
-- =============================================================================

-- 0. Ensure ID auto-increment sequences exist cleanly (self-heal if missing from baseline dump)
DO $$
DECLARE
    v_tbl text;
    v_seq text;
    v_max bigint;
BEGIN
    FOREACH v_tbl IN ARRAY ARRAY['broadcast_platform_accounts', 'broadcast_destinations', 'live_broadcasts'] LOOP
        IF to_regclass('public.' || v_tbl) IS NOT NULL
           AND pg_get_serial_sequence('public.' || v_tbl, 'id') IS NULL THEN
            v_seq := 'public.' || v_tbl || '_id_seq';
            EXECUTE format('CREATE SEQUENCE IF NOT EXISTS %s;', v_seq);
            EXECUTE format('SELECT COALESCE(MAX(id), 0) FROM public.%I;', v_tbl) INTO v_max;
            EXECUTE format('SELECT setval(%L, %s, %s);', v_seq, GREATEST(v_max, 1), CASE WHEN v_max > 0 THEN 'true' ELSE 'false' END);
            EXECUTE format('ALTER TABLE public.%I ALTER COLUMN id SET DEFAULT nextval(%L);', v_tbl, v_seq);
            EXECUTE format('ALTER SEQUENCE %s OWNED BY public.%I.id;', v_seq, v_tbl);
        END IF;
    END LOOP;
END $$;

-- 1. Extend broadcast_platform_accounts for multi-account OAuth & manual connectors
ALTER TABLE IF EXISTS public.broadcast_platform_accounts
    ADD COLUMN IF NOT EXISTS external_account_id character varying(255),
    ADD COLUMN IF NOT EXISTS channel_url character varying(500),
    ADD COLUMN IF NOT EXISTS avatar_url text,
    ADD COLUMN IF NOT EXISTS access_token_enc text,
    ADD COLUMN IF NOT EXISTS refresh_token_enc text,
    ADD COLUMN IF NOT EXISTS token_expires_at timestamp with time zone,
    ADD COLUMN IF NOT EXISTS scopes text,
    ADD COLUMN IF NOT EXISTS connected_by uuid,
    ADD COLUMN IF NOT EXISTS last_verified_at timestamp with time zone,
    ADD COLUMN IF NOT EXISTS status_message text;

CREATE UNIQUE INDEX IF NOT EXISTS idx_broadcast_platform_accounts_unique_ext
    ON public.broadcast_platform_accounts (institute_id, platform_key, external_account_id)
    WHERE external_account_id IS NOT NULL AND external_account_id <> '';

CREATE INDEX IF NOT EXISTS idx_broadcast_platform_accounts_inst_platform
    ON public.broadcast_platform_accounts (institute_id, platform_key, id DESC);

-- 2. Extend broadcast_destinations with account link, external event & telemetry fields
ALTER TABLE IF EXISTS public.broadcast_destinations
    ADD COLUMN IF NOT EXISTS account_id integer REFERENCES public.broadcast_platform_accounts(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS external_broadcast_id character varying(255),
    ADD COLUMN IF NOT EXISTS external_stream_id character varying(255),
    ADD COLUMN IF NOT EXISTS watch_url character varying(500),
    ADD COLUMN IF NOT EXISTS external_lifecycle_status character varying(64) DEFAULT 'ready',
    ADD COLUMN IF NOT EXISTS live_likes integer DEFAULT 0;

CREATE INDEX IF NOT EXISTS idx_broadcast_destinations_account_id
    ON public.broadcast_destinations (account_id)
    WHERE account_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_broadcast_destinations_ext_broadcast
    ON public.broadcast_destinations (broadcast_id, external_broadcast_id)
    WHERE external_broadcast_id IS NOT NULL;

-- 3. Upsert Connected Platform Account (OAuth or manual multi-account RTMP)
CREATE OR REPLACE FUNCTION public.sp_upsert_broadcast_platform_account(
    p_institute_id uuid,
    p_platform_key character varying,
    p_platform_name character varying,
    p_account_email character varying DEFAULT NULL::character varying,
    p_channel_name character varying DEFAULT NULL::character varying,
    p_external_account_id character varying DEFAULT NULL::character varying,
    p_channel_url character varying DEFAULT NULL::character varying,
    p_avatar_url text DEFAULT NULL::text,
    p_server_url character varying DEFAULT NULL::character varying,
    p_stream_key character varying DEFAULT NULL::character varying,
    p_access_token_enc text DEFAULT NULL::text,
    p_refresh_token_enc text DEFAULT NULL::text,
    p_token_expires_at timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_scopes text DEFAULT NULL::text,
    p_connected_by uuid DEFAULT NULL::uuid,
    p_is_connected boolean DEFAULT TRUE,
    p_is_enabled boolean DEFAULT TRUE,
    p_status_message text DEFAULT NULL::text,
    p_auth_metadata jsonb DEFAULT '{}'::jsonb,
    p_account_id integer DEFAULT NULL::integer
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
DECLARE
    v_id integer;
    v_clean_plat varchar := LOWER(COALESCE(NULLIF(TRIM(p_platform_key), ''), 'custom_rtmp'));
    v_clean_ext varchar := NULLIF(TRIM(COALESCE(p_external_account_id, '')), '');
    v_clean_name varchar := COALESCE(NULLIF(TRIM(p_platform_name), ''), INITCAP(v_clean_plat));
    v_clean_channel varchar := COALESCE(NULLIF(TRIM(p_channel_name), ''), NULLIF(TRIM(p_account_email), ''), v_clean_name);
BEGIN
    IF p_account_id IS NOT NULL THEN
        SELECT id INTO v_id
        FROM public.broadcast_platform_accounts
        WHERE id = p_account_id AND institute_id = p_institute_id;
    END IF;

    IF v_id IS NULL AND v_clean_ext IS NOT NULL THEN
        SELECT id INTO v_id
        FROM public.broadcast_platform_accounts
        WHERE institute_id = p_institute_id
          AND platform_key = v_clean_plat
          AND external_account_id = v_clean_ext
        LIMIT 1;
    END IF;

    IF v_id IS NOT NULL THEN
        UPDATE public.broadcast_platform_accounts
        SET platform_name = v_clean_name,
            account_email = COALESCE(NULLIF(TRIM(p_account_email), ''), account_email),
            channel_name = v_clean_channel,
            channel_url = COALESCE(NULLIF(TRIM(p_channel_url), ''), channel_url),
            avatar_url = COALESCE(NULLIF(TRIM(p_avatar_url), ''), avatar_url),
            server_url = COALESCE(NULLIF(TRIM(p_server_url), ''), server_url),
            stream_key = CASE
                WHEN p_stream_key IS NOT NULL AND TRIM(p_stream_key) <> '' THEN TRIM(p_stream_key)
                ELSE stream_key
            END,
            access_token_enc = COALESCE(NULLIF(p_access_token_enc, ''), access_token_enc),
            refresh_token_enc = COALESCE(NULLIF(p_refresh_token_enc, ''), refresh_token_enc),
            token_expires_at = COALESCE(p_token_expires_at, token_expires_at),
            scopes = COALESCE(NULLIF(TRIM(p_scopes), ''), scopes),
            connected_by = COALESCE(p_connected_by, connected_by),
            is_connected = COALESCE(p_is_connected, is_connected),
            is_enabled = COALESCE(p_is_enabled, is_enabled),
            last_verified_at = CURRENT_TIMESTAMP,
            status_message = p_status_message,
            auth_metadata = COALESCE(auth_metadata, '{}'::jsonb) || COALESCE(p_auth_metadata, '{}'::jsonb),
            updated_at = CURRENT_TIMESTAMP
        WHERE id = v_id;
    ELSE
        INSERT INTO public.broadcast_platform_accounts (
            institute_id, platform_key, platform_name, account_email, channel_name,
            external_account_id, channel_url, avatar_url, server_url, stream_key,
            access_token_enc, refresh_token_enc, token_expires_at, scopes,
            connected_by, is_connected, is_enabled, last_verified_at, status_message, auth_metadata
        ) VALUES (
            p_institute_id, v_clean_plat, v_clean_name, NULLIF(TRIM(p_account_email), ''), v_clean_channel,
            v_clean_ext, NULLIF(TRIM(p_channel_url), ''), NULLIF(TRIM(p_avatar_url), ''),
            NULLIF(TRIM(p_server_url), ''), NULLIF(TRIM(p_stream_key), ''),
            NULLIF(p_access_token_enc, ''), NULLIF(p_refresh_token_enc, ''), p_token_expires_at,
            NULLIF(TRIM(p_scopes), ''), p_connected_by, COALESCE(p_is_connected, TRUE),
            COALESCE(p_is_enabled, TRUE), CURRENT_TIMESTAMP, p_status_message,
            COALESCE(p_auth_metadata, '{}'::jsonb)
        )
        RETURNING id INTO v_id;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'accountId', v_id,
        'platformKey', v_clean_plat,
        'channelName', v_clean_channel
    );
END;
$$;

-- 4. List safe Connected Platform Accounts (no token ciphertext exposed to UI)
CREATE OR REPLACE FUNCTION public.sp_list_broadcast_platform_accounts(p_institute_id uuid) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(
            jsonb_build_object(
                'id', a.id,
                'platformKey', a.platform_key,
                'platformName', a.platform_name,
                'accountEmail', COALESCE(a.account_email, ''),
                'channelName', COALESCE(NULLIF(a.channel_name, ''), a.platform_name),
                'channelUrl', COALESCE(a.channel_url, ''),
                'avatarUrl', COALESCE(a.avatar_url, ''),
                'externalAccountId', COALESCE(a.external_account_id, ''),
                'serverUrl', COALESCE(a.server_url, ''),
                'hasStreamKey', (NULLIF(TRIM(COALESCE(a.stream_key, '')), '') IS NOT NULL),
                'isConnected', COALESCE(a.is_connected, FALSE),
                'isEnabled', COALESCE(a.is_enabled, TRUE),
                'hasOAuthToken', (NULLIF(COALESCE(a.refresh_token_enc, a.access_token_enc, ''), '') IS NOT NULL),
                'tokenExpiresAt', a.token_expires_at,
                'lastVerifiedAt', a.last_verified_at,
                'statusMessage', a.status_message,
                'authMetadata', COALESCE(a.auth_metadata, '{}'::jsonb),
                'createdAt', a.created_at
            ) ORDER BY a.id DESC
        )
        FROM public.broadcast_platform_accounts a
        WHERE a.institute_id = p_institute_id
    ), '[]'::jsonb);
END;
$$;

-- 5. Backend-only account credential lookup (never return raw output directly to UI)
CREATE OR REPLACE FUNCTION public.sp_get_broadcast_platform_account_secret(
    p_institute_id uuid,
    p_account_id integer
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
DECLARE
    v_a public.broadcast_platform_accounts%ROWTYPE;
BEGIN
    SELECT * INTO v_a
    FROM public.broadcast_platform_accounts
    WHERE id = p_account_id AND institute_id = p_institute_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE, 'message', 'Connected account not found');
    END IF;

    RETURN jsonb_build_object(
        'found', TRUE,
        'id', v_a.id,
        'platformKey', v_a.platform_key,
        'platformName', v_a.platform_name,
        'accountEmail', COALESCE(v_a.account_email, ''),
        'channelName', COALESCE(v_a.channel_name, ''),
        'channelUrl', COALESCE(v_a.channel_url, ''),
        'externalAccountId', COALESCE(v_a.external_account_id, ''),
        'serverUrl', COALESCE(v_a.server_url, ''),
        'streamKey', COALESCE(v_a.stream_key, ''),
        'accessTokenEnc', COALESCE(v_a.access_token_enc, ''),
        'refreshTokenEnc', COALESCE(v_a.refresh_token_enc, ''),
        'tokenExpiresAt', v_a.token_expires_at,
        'isConnected', COALESCE(v_a.is_connected, FALSE),
        'authMetadata', COALESCE(v_a.auth_metadata, '{}'::jsonb)
    );
END;
$$;

-- 6. Update refreshed OAuth tokens cleanly
CREATE OR REPLACE FUNCTION public.sp_update_broadcast_account_tokens(
    p_institute_id uuid,
    p_account_id integer,
    p_access_token_enc text,
    p_refresh_token_enc text DEFAULT NULL::text,
    p_token_expires_at timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_status_message text DEFAULT NULL::text
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.broadcast_platform_accounts
    SET access_token_enc = COALESCE(NULLIF(p_access_token_enc, ''), access_token_enc),
        refresh_token_enc = COALESCE(NULLIF(p_refresh_token_enc, ''), refresh_token_enc),
        token_expires_at = COALESCE(p_token_expires_at, token_expires_at),
        last_verified_at = CURRENT_TIMESTAMP,
        status_message = p_status_message,
        is_connected = TRUE,
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_account_id AND institute_id = p_institute_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Connected account not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'accountId', p_account_id);
END;
$$;

-- 7. Delete Connected Platform Account
CREATE OR REPLACE FUNCTION public.sp_delete_broadcast_platform_account(
    p_institute_id uuid,
    p_account_id integer
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.broadcast_platform_accounts
    WHERE id = p_account_id AND institute_id = p_institute_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Connected account not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'accountId', p_account_id);
END;
$$;

-- 8. Add Destination v3 with account & external event metadata
CREATE OR REPLACE FUNCTION public.sp_add_broadcast_destination_v3(
    p_institute_id uuid,
    p_broadcast_id integer,
    p_platform_key character varying,
    p_name character varying,
    p_rtmp_url character varying,
    p_stream_key character varying,
    p_account_id integer DEFAULT NULL::integer,
    p_external_broadcast_id text DEFAULT NULL::text,
    p_external_stream_id text DEFAULT NULL::text,
    p_watch_url text DEFAULT NULL::text,
    p_lifecycle_status text DEFAULT 'ready'::text
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
DECLARE
    v_new_id integer;
    v_ok boolean;
    v_clean_url varchar := COALESCE(NULLIF(TRIM(p_rtmp_url), ''), 'rtmp://live.shamiit.internal/stream');
    v_clean_key varchar := TRIM(COALESCE(p_stream_key, ''));
BEGIN
    SELECT EXISTS(
        SELECT 1 FROM public.live_broadcasts WHERE id = p_broadcast_id AND institute_id = p_institute_id
    ) INTO v_ok;
    IF NOT v_ok THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Broadcast not found');
    END IF;

    -- Prevent duplicate destination for the exact same connected account on the same broadcast
    IF p_account_id IS NOT NULL THEN
        SELECT id INTO v_new_id
        FROM public.broadcast_destinations
        WHERE broadcast_id = p_broadcast_id AND account_id = p_account_id
        LIMIT 1;

        IF v_new_id IS NOT NULL THEN
            UPDATE public.broadcast_destinations
            SET destination_name = COALESCE(NULLIF(TRIM(p_name), ''), destination_name),
                rtmp_url = v_clean_url,
                stream_key = CASE WHEN v_clean_key <> '' THEN v_clean_key ELSE stream_key END,
                external_broadcast_id = COALESCE(NULLIF(TRIM(p_external_broadcast_id), ''), external_broadcast_id),
                external_stream_id = COALESCE(NULLIF(TRIM(p_external_stream_id), ''), external_stream_id),
                watch_url = COALESCE(NULLIF(TRIM(p_watch_url), ''), watch_url),
                external_lifecycle_status = COALESCE(NULLIF(TRIM(p_lifecycle_status), ''), external_lifecycle_status),
                is_active = TRUE,
                is_connected = (v_clean_url ~* '^rtmps?://' AND (LENGTH(v_clean_key) >= 4 OR p_platform_key = 'custom_rtmp')),
                sync_status = 'ready',
                error_message = NULL,
                updated_at = CURRENT_TIMESTAMP
            WHERE id = v_new_id;

            RETURN jsonb_build_object('success', TRUE, 'destinationId', v_new_id, 'updated', TRUE, 'message', 'Destination updated cleanly');
        END IF;
    END IF;

    INSERT INTO public.broadcast_destinations (
        broadcast_id, platform_key, destination_name, rtmp_url, stream_key,
        is_active, is_connected, sync_status, account_id,
        external_broadcast_id, external_stream_id, watch_url, external_lifecycle_status
    ) VALUES (
        p_broadcast_id,
        COALESCE(NULLIF(TRIM(p_platform_key), ''), 'custom_rtmp'),
        COALESCE(NULLIF(TRIM(p_name), ''), 'Custom Stream Destination'),
        v_clean_url,
        v_clean_key,
        TRUE,
        (v_clean_url ~* '^rtmps?://' AND (LENGTH(v_clean_key) >= 4 OR COALESCE(p_platform_key, '') = 'custom_rtmp')),
        'ready',
        p_account_id,
        NULLIF(TRIM(p_external_broadcast_id), ''),
        NULLIF(TRIM(p_external_stream_id), ''),
        NULLIF(TRIM(p_watch_url), ''),
        COALESCE(NULLIF(TRIM(p_lifecycle_status), ''), 'ready')
    ) RETURNING id INTO v_new_id;

    RETURN jsonb_build_object('success', TRUE, 'destinationId', v_new_id, 'message', 'Destination added successfully');
END;
$$;

-- 9. Update Destination external YouTube / Platform telemetry & broadcast binding
CREATE OR REPLACE FUNCTION public.sp_update_destination_external_state(
    p_institute_id uuid,
    p_destination_id integer,
    p_rtmp_url text DEFAULT NULL::text,
    p_stream_key text DEFAULT NULL::text,
    p_external_broadcast_id text DEFAULT NULL::text,
    p_external_stream_id text DEFAULT NULL::text,
    p_watch_url text DEFAULT NULL::text,
    p_lifecycle_status text DEFAULT NULL::text,
    p_sync_status text DEFAULT NULL::text,
    p_is_connected boolean DEFAULT NULL::boolean,
    p_viewers integer DEFAULT NULL::integer,
    p_likes integer DEFAULT NULL::integer,
    p_error_message text DEFAULT NULL::text
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
DECLARE
    v_broadcast_id integer;
    v_sum_viewers integer := 0;
    v_sum_likes integer := 0;
BEGIN
    UPDATE public.broadcast_destinations bd
    SET rtmp_url = COALESCE(NULLIF(TRIM(p_rtmp_url), ''), bd.rtmp_url),
        stream_key = CASE WHEN p_stream_key IS NOT NULL AND TRIM(p_stream_key) <> '' THEN TRIM(p_stream_key) ELSE bd.stream_key END,
        external_broadcast_id = COALESCE(NULLIF(TRIM(p_external_broadcast_id), ''), bd.external_broadcast_id),
        external_stream_id = COALESCE(NULLIF(TRIM(p_external_stream_id), ''), bd.external_stream_id),
        watch_url = COALESCE(NULLIF(TRIM(p_watch_url), ''), bd.watch_url),
        external_lifecycle_status = COALESCE(NULLIF(TRIM(p_lifecycle_status), ''), bd.external_lifecycle_status),
        sync_status = COALESCE(NULLIF(TRIM(p_sync_status), ''), bd.sync_status),
        is_connected = COALESCE(p_is_connected, bd.is_connected),
        destination_viewers = CASE WHEN p_viewers IS NOT NULL THEN GREATEST(0, p_viewers) ELSE bd.destination_viewers END,
        live_likes = CASE WHEN p_likes IS NOT NULL THEN GREATEST(0, p_likes) ELSE bd.live_likes END,
        error_message = p_error_message,
        updated_at = CURRENT_TIMESTAMP
    FROM public.live_broadcasts lb
    WHERE bd.id = p_destination_id
      AND lb.id = bd.broadcast_id
      AND lb.institute_id = p_institute_id
    RETURNING bd.broadcast_id INTO v_broadcast_id;

    IF v_broadcast_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Destination not found');
    END IF;

    SELECT
        COALESCE(SUM(destination_viewers), 0),
        COALESCE(SUM(live_likes), 0)
    INTO v_sum_viewers, v_sum_likes
    FROM public.broadcast_destinations
    WHERE broadcast_id = v_broadcast_id AND is_active = TRUE;

    UPDATE public.live_broadcasts
    SET current_viewers = GREATEST(1, v_sum_viewers),
        peak_viewers = GREATEST(COALESCE(peak_viewers, 0), v_sum_viewers),
        total_views = GREATEST(COALESCE(total_views, 0), v_sum_viewers),
        likes_count = GREATEST(COALESCE(likes_count, 0), v_sum_likes),
        updated_at = CURRENT_TIMESTAMP
    WHERE id = v_broadcast_id AND institute_id = p_institute_id AND status = 'live';

    RETURN jsonb_build_object(
        'success', TRUE,
        'destinationId', p_destination_id,
        'broadcastId', v_broadcast_id,
        'totalDestinationViewers', v_sum_viewers,
        'totalDestinationLikes', v_sum_likes
    );
END;
$$;

-- 10. Fetch destination + broadcast context for single destination operations
CREATE OR REPLACE FUNCTION public.sp_get_destination_detail(
    p_institute_id uuid,
    p_destination_id integer
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
DECLARE
    v_res jsonb;
BEGIN
    SELECT jsonb_build_object(
        'found', TRUE,
        'id', d.id,
        'broadcastId', d.broadcast_id,
        'broadcastStatus', lb.status,
        'livekitRoomName', COALESCE(
            NULLIF(lb.livekit_room_name, ''),
            lb.session_id::text,
            'studio-' || REPLACE(p_institute_id::text, '-', '') || '-bc-' || lb.id::text
        ),
        'streamQuality', COALESCE(lb.stream_quality, '1080p (Full HD)'),
        'rtmpEgressId', lb.rtmp_egress_id,
        'platformKey', d.platform_key,
        'destinationName', d.destination_name,
        'rtmpUrl', d.rtmp_url,
        'streamKey', COALESCE(d.stream_key, ''),
        'fullRtmpUrl', RTRIM(d.rtmp_url, '/') || '/' || LTRIM(TRIM(COALESCE(d.stream_key, '')), '/'),
        'isActive', d.is_active,
        'accountId', d.account_id,
        'externalBroadcastId', d.external_broadcast_id,
        'externalStreamId', d.external_stream_id,
        'watchUrl', d.watch_url,
        'externalLifecycleStatus', COALESCE(d.external_lifecycle_status, 'ready')
    )
    INTO v_res
    FROM public.broadcast_destinations d
    JOIN public.live_broadcasts lb ON lb.id = d.broadcast_id
    WHERE d.id = p_destination_id AND lb.institute_id = p_institute_id;

    RETURN COALESCE(v_res, jsonb_build_object('found', FALSE));
END;
$$;

-- 11. Fetch all active/bound external destinations for a broadcast (used by orchestrator & heartbeat)
CREATE OR REPLACE FUNCTION public.sp_get_broadcast_external_destinations(
    p_institute_id uuid,
    p_broadcast_id integer
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(
            jsonb_build_object(
                'id', d.id,
                'platformKey', d.platform_key,
                'destinationName', d.destination_name,
                'rtmpUrl', d.rtmp_url,
                'streamKey', COALESCE(d.stream_key, ''),
                'fullRtmpUrl', CASE
                    WHEN NULLIF(TRIM(COALESCE(d.stream_key, '')), '') IS NOT NULL
                         AND d.rtmp_url ~* '^rtmps?://'
                    THEN RTRIM(d.rtmp_url, '/') || '/' || LTRIM(TRIM(COALESCE(d.stream_key, '')), '/')
                    ELSE ''
                END,
                'isActive', d.is_active,
                'isConnected', d.is_connected,
                'syncStatus', COALESCE(d.sync_status, 'ready'),
                'accountId', d.account_id,
                'externalBroadcastId', d.external_broadcast_id,
                'externalStreamId', d.external_stream_id,
                'watchUrl', d.watch_url,
                'externalLifecycleStatus', COALESCE(d.external_lifecycle_status, 'ready')
            ) ORDER BY d.id ASC
        )
        FROM public.broadcast_destinations d
        JOIN public.live_broadcasts lb ON lb.id = d.broadcast_id
        WHERE d.broadcast_id = p_broadcast_id AND lb.institute_id = p_institute_id
    ), '[]'::jsonb);
END;
$$;

-- 12. Upgrade sp_get_broadcast_join_context to return clean fullRtmpUrl + YouTube external IDs
CREATE OR REPLACE FUNCTION public.sp_get_broadcast_join_context(
    p_institute_id uuid,
    p_broadcast_id integer
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
DECLARE
    v_b RECORD;
    v_room text;
    v_rtmp_urls jsonb;
BEGIN
    SELECT * INTO v_b
    FROM public.live_broadcasts
    WHERE id = p_broadcast_id AND institute_id = p_institute_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE, 'message', 'Broadcast not found');
    END IF;

    v_room := COALESCE(
        NULLIF(v_b.livekit_room_name, ''),
        v_b.session_id::text,
        'studio-' || REPLACE(p_institute_id::text, '-', '') || '-bc-' || v_b.id::text
    );

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', d.id,
            'platformKey', d.platform_key,
            'destinationName', d.destination_name,
            'rtmpUrl', d.rtmp_url,
            'streamKey', COALESCE(d.stream_key, ''),
            'fullRtmpUrl', RTRIM(d.rtmp_url, '/') || '/' || LTRIM(TRIM(COALESCE(d.stream_key, '')), '/'),
            'accountId', d.account_id,
            'externalBroadcastId', d.external_broadcast_id,
            'externalStreamId', d.external_stream_id,
            'watchUrl', d.watch_url,
            'externalLifecycleStatus', COALESCE(d.external_lifecycle_status, 'ready')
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
        'description', COALESCE(v_b.description, ''),
        'privacy', COALESCE(v_b.privacy, 'Public'),
        'status', v_b.status,
        'meetingMode', COALESCE(v_b.meeting_mode, CASE WHEN v_b.session_id IS NOT NULL THEN 'online' ELSE 'offline' END),
        'sourceMode', COALESCE(v_b.source_mode, 'camera'),
        'sessionId', v_b.session_id::text,
        'livekitRoomName', v_room,
        'streamQuality', COALESCE(v_b.stream_quality, '1080p (Full HD)'),
        'rtmpEgressId', v_b.rtmp_egress_id,
        'activeRtmpDestinations', v_rtmp_urls
    );
END;
$$;

-- 13. Upgrade sp_seed_broadcast_destinations_if_empty to preserve account_id links cleanly
CREATE OR REPLACE FUNCTION public.sp_seed_broadcast_destinations_if_empty(
    p_broadcast_id integer,
    p_institute_id uuid
) RETURNS void
    LANGUAGE plpgsql
AS $$
DECLARE
    v_cnt integer;
BEGIN
    SELECT COUNT(*) INTO v_cnt FROM public.broadcast_destinations WHERE broadcast_id = p_broadcast_id;
    IF v_cnt > 0 THEN
        RETURN;
    END IF;

    INSERT INTO public.broadcast_destinations (
        broadcast_id, platform_key, destination_name, rtmp_url, stream_key,
        is_active, is_connected, sync_status, account_id
    )
    SELECT
        p_broadcast_id,
        a.platform_key,
        COALESCE(NULLIF(a.channel_name, ''), a.platform_name),
        COALESCE(NULLIF(a.server_url, ''), CASE
            WHEN a.platform_key = 'youtube' THEN 'rtmp://a.rtmp.youtube.com/live2'
            WHEN a.platform_key = 'facebook' THEN 'rtmps://live-api-s.facebook.com:443/rtmp/'
            WHEN a.platform_key = 'twitch' THEN 'rtmp://live.twitch.tv/app'
            ELSE 'rtmp://live.shamiit.internal/stream'
        END),
        COALESCE(a.stream_key, ''),
        COALESCE(a.is_enabled, FALSE) AND NULLIF(TRIM(COALESCE(a.stream_key, '')), '') IS NOT NULL,
        COALESCE(a.is_connected, FALSE),
        'ready',
        a.id
    FROM public.broadcast_platform_accounts a
    WHERE a.institute_id = p_institute_id
      AND COALESCE(a.stream_key, '') <> '';

    IF NOT FOUND THEN
        INSERT INTO public.broadcast_destinations (
            broadcast_id, platform_key, destination_name, rtmp_url, stream_key, is_active, is_connected, sync_status
        ) VALUES
            (p_broadcast_id, 'youtube', 'YouTube Live', 'rtmp://a.rtmp.youtube.com/live2', '', FALSE, FALSE, 'ready'),
            (p_broadcast_id, 'facebook', 'Facebook Live', 'rtmps://live-api-s.facebook.com:443/rtmp/', '', FALSE, FALSE, 'ready'),
            (p_broadcast_id, 'custom_rtmp', 'Custom RTMP', 'rtmp://live.shamiit.internal/stream', '', FALSE, FALSE, 'ready');
    END IF;
END;
$$;

-- 14. Upgrade sp_get_streaming_overview to include connectedAccounts & destination external watch URLs
CREATE OR REPLACE FUNCTION public.sp_get_streaming_overview(p_institute_id uuid) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
DECLARE
    v_active_broadcast RECORD;
    v_destinations jsonb;
    v_analytics jsonb;
    v_scheduled jsonb;
    v_live_sessions jsonb;
    v_accounts jsonb;
    v_duration_sec integer;
    v_room_name text;
BEGIN
    SELECT b.*, lc.title AS linked_session_title, p.full_name AS linked_host_name
    INTO v_active_broadcast
    FROM public.live_broadcasts b
    LEFT JOIN public.live_classes lc ON lc.id = b.session_id
    LEFT JOIN public.profiles p ON p.id = lc.teacher_id
    WHERE b.institute_id = p_institute_id AND b.status IN ('live', 'paused')
    ORDER BY b.id DESC LIMIT 1;

    IF v_active_broadcast.id IS NULL THEN
        SELECT b.*, lc.title AS linked_session_title, p.full_name AS linked_host_name
        INTO v_active_broadcast
        FROM public.live_broadcasts b
        LEFT JOIN public.live_classes lc ON lc.id = b.session_id
        LEFT JOIN public.profiles p ON p.id = lc.teacher_id
        WHERE b.institute_id = p_institute_id AND b.status <> 'deleted'
        ORDER BY b.id DESC LIMIT 1;
    END IF;

    IF v_active_broadcast.id IS NOT NULL THEN
        PERFORM public.sp_seed_broadcast_destinations_if_empty(v_active_broadcast.id, p_institute_id);

        v_room_name := COALESCE(
            NULLIF(v_active_broadcast.livekit_room_name, ''),
            v_active_broadcast.session_id::text,
            'studio-' || REPLACE(p_institute_id::text, '-', '') || '-bc-' || v_active_broadcast.id::text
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
                'liveLikes', COALESCE(d.live_likes, 0),
                'errorMessage', d.error_message,
                'accountId', d.account_id,
                'externalBroadcastId', d.external_broadcast_id,
                'externalStreamId', d.external_stream_id,
                'watchUrl', d.watch_url,
                'externalLifecycleStatus', COALESCE(d.external_lifecycle_status, 'ready')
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

    v_accounts := public.sp_list_broadcast_platform_accounts(p_institute_id);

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
        WHERE b.institute_id = p_institute_id AND b.status = 'scheduled'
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
        WHERE institute_id = p_institute_id AND LOWER(COALESCE(status, '')) NOT IN ('cancelled', 'deleted')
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
        'connectedAccounts', COALESCE(v_accounts, '[]'::jsonb),
        'analyticsPoints', COALESCE(v_analytics, '[]'::jsonb),
        'scheduledBroadcasts', COALESCE(v_scheduled, '[]'::jsonb),
        'liveSessions', COALESCE(v_live_sessions, '[]'::jsonb)
    );
END;
$$;

-- 15. Preserve external watch URL on end_and_save_broadcast when local MP4 recording URL is absent
CREATE OR REPLACE FUNCTION public.sp_end_and_save_broadcast(
    p_institute_id uuid,
    p_broadcast_id integer,
    p_user_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
    LANGUAGE plpgsql
AS $$
DECLARE
    v_stop jsonb;
    v_b public.live_broadcasts%ROWTYPE;
    v_lc_id uuid;
    v_rec_id uuid;
    v_rec_url text;
    v_watch_url text;
BEGIN
    v_stop := public.sp_stop_broadcast_v2(p_institute_id, p_broadcast_id);
    IF COALESCE((v_stop->>'success')::boolean, FALSE) IS FALSE THEN
        RETURN v_stop;
    END IF;

    SELECT * INTO v_b FROM public.live_broadcasts WHERE id = p_broadcast_id AND institute_id = p_institute_id;

    SELECT NULLIF(TRIM(watch_url), '')
    INTO v_watch_url
    FROM public.broadcast_destinations
    WHERE broadcast_id = p_broadcast_id AND NULLIF(TRIM(watch_url), '') IS NOT NULL
    ORDER BY id ASC
    LIMIT 1;

    v_lc_id := v_b.session_id;
    IF v_lc_id IS NULL THEN
        SELECT id INTO v_lc_id
        FROM public.live_classes
        WHERE institute_id = p_institute_id
        ORDER BY COALESCE(scheduled_at, created_at) DESC
        LIMIT 1;
    END IF;

    v_rec_url := COALESCE(
        NULLIF(v_b.recording_url, ''),
        v_watch_url,
        '/api/live-classes/recordings/placeholder/' || v_b.broadcast_code || '.mp4'
    );

    IF v_lc_id IS NOT NULL THEN
        INSERT INTO public.live_class_recordings (
            live_class_id, institute_id, created_by, title, description,
            duration, file_size, recording_url, processing_status,
            views_count, recording_type, visibility
        ) VALUES (
            v_lc_id,
            p_institute_id,
            p_user_id,
            v_b.title || ' (Broadcast Recording)',
            COALESCE(v_b.description, ''),
            GREATEST(COALESCE(v_b.current_duration_seconds, 0), 60),
            GREATEST(COALESCE(v_b.current_duration_seconds, 60) * 180000, 1024000),
            v_rec_url,
            CASE WHEN NULLIF(v_b.recording_url, '') IS NOT NULL OR v_watch_url IS NOT NULL THEN 'READY' ELSE 'PROCESSING' END,
            COALESCE(v_b.total_views, 0),
            'Broadcast Recording',
            UPPER(COALESCE(v_b.privacy, 'PUBLIC'))
        ) RETURNING id INTO v_rec_id;
    END IF;

    UPDATE public.live_broadcasts
    SET recording_url = COALESCE(NULLIF(recording_url, ''), v_rec_url),
        updated_at = CURRENT_TIMESTAMP
    WHERE id = p_broadcast_id AND institute_id = p_institute_id;

    RETURN v_stop || jsonb_build_object(
        'savedToRecordings', v_rec_id IS NOT NULL,
        'recordingId', v_rec_id::text,
        'recordingUrl', v_rec_url
    );
END;
$$;
