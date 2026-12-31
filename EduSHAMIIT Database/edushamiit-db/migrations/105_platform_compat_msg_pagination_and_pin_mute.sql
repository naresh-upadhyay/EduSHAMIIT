-- 105_platform_compat_msg_pagination_and_pin_mute.sql
-- Adds partner-isolated conversation pin/mute state and cursor pagination SPs
-- for EduSHAMIIT Partner Portal Messaging (`compat.py`).

BEGIN;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM information_schema.tables
        WHERE table_schema = 'public' AND table_name = 'platform_message_participants'
    ) THEN
        ALTER TABLE public.platform_message_participants
            ADD COLUMN IF NOT EXISTS is_pinned BOOLEAN NOT NULL DEFAULT FALSE,
            ADD COLUMN IF NOT EXISTS is_muted BOOLEAN NOT NULL DEFAULT FALSE;
    END IF;
END $$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_pin_conv(
    p_chat_id UUID,
    p_user_id UUID,
    p_is_pinned BOOLEAN DEFAULT TRUE,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
    v_tid UUID := public.fn_platform_msg_resolve_thread(p_chat_id, v_uid, p_partner_id, p_is_root);
BEGIN
    IF v_uid IS NULL OR v_tid IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    UPDATE public.platform_message_participants
    SET is_pinned = COALESCE(p_is_pinned, TRUE)
    WHERE thread_id = v_tid AND platform_user_id = v_uid;

    RETURN jsonb_build_object('success', TRUE, 'thread_id', v_tid, 'is_pinned', COALESCE(p_is_pinned, TRUE));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_mute_conv(
    p_chat_id UUID,
    p_user_id UUID,
    p_is_muted BOOLEAN DEFAULT TRUE,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
    v_tid UUID := public.fn_platform_msg_resolve_thread(p_chat_id, v_uid, p_partner_id, p_is_root);
BEGIN
    IF v_uid IS NULL OR v_tid IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    UPDATE public.platform_message_participants
    SET is_muted = COALESCE(p_is_muted, TRUE)
    WHERE thread_id = v_tid AND platform_user_id = v_uid;

    RETURN jsonb_build_object('success', TRUE, 'thread_id', v_tid, 'is_muted', COALESCE(p_is_muted, TRUE));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_conversations(
    p_user_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
    v_items JSONB;
BEGIN
    IF v_uid IS NULL OR (NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL) THEN
        RETURN '[]'::jsonb;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', t.id,
        'peer_id', CASE WHEN t.is_group THEN NULL ELSE (
            SELECT mp2.platform_user_id
            FROM public.platform_message_participants mp2
            WHERE mp2.thread_id = t.id AND mp2.platform_user_id <> v_uid
            LIMIT 1
        ) END,
        'name', COALESCE(NULLIF(t.title, ''), (
            SELECT STRING_AGG(pu.full_name, ', ')
            FROM public.platform_message_participants mp2
            JOIN public.platform_users pu ON pu.id = mp2.platform_user_id
            WHERE mp2.thread_id = t.id AND mp2.platform_user_id <> v_uid
        ), 'Team Chat'),
        'avatar_url', COALESCE(t.avatar_url, (
            SELECT pu.avatar_url
            FROM public.platform_message_participants mp2
            JOIN public.platform_users pu ON pu.id = mp2.platform_user_id
            WHERE mp2.thread_id = t.id AND mp2.platform_user_id <> v_uid
            LIMIT 1
        )),
        'type', CASE WHEN t.is_group THEN 'group' ELSE 'direct' END,
        'last_message', COALESCE((
            SELECT COALESCE(
                NULLIF(BTRIM(m.content), ''),
                CASE WHEN m.file_name IS NOT NULL AND m.file_name <> '' THEN '📎 ' || m.file_name ELSE '📎 Attachment' END
            )
            FROM public.platform_messages m
            WHERE m.thread_id = t.id
              AND m.deleted_at IS NULL
              AND NOT (v_uid = ANY(COALESCE(m.deleted_for, ARRAY[]::UUID[])))
            ORDER BY m.created_at DESC
            LIMIT 1
        ), 'No messages yet'),
        'last_message_time', COALESCE((
            SELECT m.created_at
            FROM public.platform_messages m
            WHERE m.thread_id = t.id
              AND m.deleted_at IS NULL
              AND NOT (v_uid = ANY(COALESCE(m.deleted_for, ARRAY[]::UUID[])))
            ORDER BY m.created_at DESC
            LIMIT 1
        ), t.last_message_at),
        'unread_count', (
            SELECT COUNT(*)::INT
            FROM public.platform_messages m
            WHERE m.thread_id = t.id
              AND m.deleted_at IS NULL
              AND m.sender_id <> v_uid
              AND NOT (v_uid = ANY(COALESCE(m.deleted_for, ARRAY[]::UUID[])))
              AND m.created_at > COALESCE(mp_self.last_read_at, '1970-01-01'::timestamptz)
        ),
        'role', CASE WHEN t.is_group THEN 'group' ELSE COALESCE((
            SELECT COALESCE(NULLIF(BTRIM(pu.designation), ''), 'staff')
            FROM public.platform_message_participants mp2
            JOIN public.platform_users pu ON pu.id = mp2.platform_user_id
            WHERE mp2.thread_id = t.id AND mp2.platform_user_id <> v_uid
            LIMIT 1
        ), 'staff') END,
        'email', CASE WHEN t.is_group THEN NULL ELSE (
            SELECT pu.email
            FROM public.platform_message_participants mp2
            JOIN public.platform_users pu ON pu.id = mp2.platform_user_id
            WHERE mp2.thread_id = t.id AND mp2.platform_user_id <> v_uid
            LIMIT 1
        ) END,
        'phone', CASE WHEN t.is_group THEN NULL ELSE (
            SELECT pu.phone
            FROM public.platform_message_participants mp2
            JOIN public.platform_users pu ON pu.id = mp2.platform_user_id
            WHERE mp2.thread_id = t.id AND mp2.platform_user_id <> v_uid
            LIMIT 1
        ) END,
        'is_verified', TRUE,
        'is_online', TRUE,
        'is_pinned', COALESCE(mp_self.is_pinned, FALSE),
        'is_muted', COALESCE(mp_self.is_muted, FALSE),
        'description', COALESCE(t.description, '')
    ) ORDER BY COALESCE(mp_self.is_pinned, FALSE) DESC, t.last_message_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_message_threads t
    JOIN public.platform_message_participants mp_self
      ON mp_self.thread_id = t.id AND mp_self.platform_user_id = v_uid
    WHERE t.deleted_at IS NULL
      AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id));

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_chat_page(
    p_chat_id UUID,
    p_user_id UUID,
    p_before TIMESTAMPTZ DEFAULT NULL,
    p_limit INT DEFAULT 50,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
    v_tid UUID := public.fn_platform_msg_resolve_thread(p_chat_id, v_uid, p_partner_id, p_is_root);
    v_lim INT := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
    v_items JSONB := '[]'::jsonb;
    v_has_more BOOLEAN := FALSE;
    v_next_before TIMESTAMPTZ := NULL;
BEGIN
    IF v_uid IS NULL OR v_tid IS NULL THEN
        RETURN jsonb_build_object('items', '[]'::jsonb, 'has_more', FALSE, 'next_before', NULL);
    END IF;

    IF p_before IS NULL THEN
        UPDATE public.platform_message_participants
        SET last_read_at = NOW()
        WHERE thread_id = v_tid AND platform_user_id = v_uid;
    END IF;

    WITH raw_page AS (
        SELECT
            m.id,
            m.thread_id,
            m.sender_id,
            (m.sender_id = v_uid) AS is_me,
            m.content,
            m.attachment_url,
            m.file_name,
            m.file_size,
            COALESCE(m.message_type, CASE WHEN m.attachment_url IS NOT NULL THEN 'file' ELSE 'text' END) AS message_type,
            m.reply_to_id,
            COALESCE(m.reactions, '{}'::jsonb) AS reactions,
            COALESCE(m.is_pinned, FALSE) AS is_pinned,
            CASE
                WHEN m.sender_id = v_uid THEN EXISTS (
                    SELECT 1 FROM public.platform_message_participants mp_other
                    WHERE mp_other.thread_id = v_tid AND mp_other.platform_user_id <> v_uid
                      AND mp_other.last_read_at >= m.created_at
                )
                ELSE TRUE
            END AS is_read,
            m.created_at,
            jsonb_build_object(
                'id', pu.id,
                'full_name', COALESCE(pu.full_name, 'Partner Staff'),
                'avatar_url', pu.avatar_url,
                'role', COALESCE(NULLIF(BTRIM(pu.designation), ''), 'Partner Staff'),
                'email', pu.email,
                'phone', pu.phone
            ) AS profiles
        FROM public.platform_messages m
        LEFT JOIN public.platform_users pu ON pu.id = m.sender_id
        WHERE m.thread_id = v_tid
          AND m.deleted_at IS NULL
          AND NOT (v_uid = ANY(COALESCE(m.deleted_for, ARRAY[]::UUID[])))
          AND (p_before IS NULL OR m.created_at < p_before)
        ORDER BY m.created_at DESC
        LIMIT v_lim + 1
    ),
    trimmed AS (
        SELECT * FROM raw_page ORDER BY created_at DESC LIMIT v_lim
    )
    SELECT
        COALESCE((SELECT jsonb_agg(to_jsonb(t) ORDER BY t.created_at ASC) FROM trimmed t), '[]'::jsonb),
        ((SELECT COUNT(*) FROM raw_page) > v_lim),
        (SELECT MIN(created_at) FROM trimmed)
    INTO v_items, v_has_more, v_next_before;

    RETURN jsonb_build_object(
        'items', COALESCE(v_items, '[]'::jsonb),
        'has_more', COALESCE(v_has_more, FALSE),
        'next_before', v_next_before
    );
END;
$$;

INSERT INTO public.schema_migrations (version)
VALUES ('105_platform_compat_msg_pagination_and_pin_mute.sql')
ON CONFLICT (version) DO NOTHING;

COMMIT;
