-- Migration 091: Partner Platform Messaging Full CRUD, Attachments, Real Read/Unread & Strict Partner Tenant Isolation
-- Strictly scoped to platform_message_threads, platform_message_participants, platform_messages, platform_blocked_users
-- and fn_platform_compat_msg_* stored procedures. Leaves Admin ERP messages / shared.py tables untouched.

ALTER TABLE public.platform_message_threads
    ADD COLUMN IF NOT EXISTS partner_id UUID REFERENCES public.federated_partners(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS is_private BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS idx_pmt_partner_id ON public.platform_message_threads(partner_id);

-- Backfill existing partner threads from creator's partner_id
UPDATE public.platform_message_threads t
SET partner_id = pu.partner_id
FROM public.platform_users pu
WHERE t.partner_id IS NULL
  AND t.created_by = pu.id
  AND pu.partner_id IS NOT NULL;

ALTER TABLE public.platform_message_participants
    ADD COLUMN IF NOT EXISTS role TEXT NOT NULL DEFAULT 'member',
    ADD COLUMN IF NOT EXISTS joined_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

ALTER TABLE public.platform_messages
    ADD COLUMN IF NOT EXISTS deleted_for UUID[] NOT NULL DEFAULT ARRAY[]::UUID[],
    ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ;

CREATE TABLE IF NOT EXISTS public.platform_blocked_users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    blocker_id UUID NOT NULL,
    blocked_id UUID NOT NULL,
    partner_id UUID REFERENCES public.federated_partners(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_platform_blocked_users UNIQUE (blocker_id, blocked_id),
    CONSTRAINT chk_platform_blocked_not_self CHECK (blocker_id <> blocked_id)
);

CREATE INDEX IF NOT EXISTS idx_pbu_blocker ON public.platform_blocked_users(blocker_id);
ALTER TABLE public.platform_blocked_users ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS sr_only_platform_blocked_users ON public.platform_blocked_users;
CREATE POLICY sr_only_platform_blocked_users
    ON public.platform_blocked_users
    FOR ALL
    TO service_role
    USING (TRUE)
    WITH CHECK (TRUE);

-- Helper: Check if a platform user belongs to the active partner/root scope
CREATE OR REPLACE FUNCTION public.fn_platform_user_in_partner_scope(
    p_target_user_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_target_user_id), p_target_user_id);
BEGIN
    IF v_uid IS NULL THEN
        RETURN FALSE;
    END IF;

    IF p_is_root = TRUE THEN
        RETURN EXISTS (
            SELECT 1 FROM public.platform_users pu
            WHERE pu.id = v_uid AND pu.deleted_at IS NULL
              AND (p_partner_id IS NULL OR pu.partner_id = p_partner_id)
        );
    END IF;

    IF p_partner_id IS NULL THEN
        RETURN FALSE;
    END IF;

    RETURN EXISTS (
        SELECT 1 FROM public.platform_users pu
        WHERE pu.id = v_uid
          AND pu.deleted_at IS NULL
          AND pu.id <> '00000000-0000-0000-0000-000000000001'::uuid
          AND (
              pu.partner_id = p_partner_id
              OR EXISTS (
                  SELECT 1 FROM public.federated_partner_users fpu
                  WHERE fpu.platform_user_id = pu.id AND fpu.partner_id = p_partner_id
              )
          )
    );
END;
$$;

-- Helper: Resolve peer or thread UUID strictly within active partner scope
CREATE OR REPLACE FUNCTION public.fn_platform_msg_resolve_thread(
    p_chat_id UUID,
    p_user_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS UUID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
    v_peer_uid UUID;
    v_tid UUID;
BEGIN
    IF p_chat_id IS NULL OR v_uid IS NULL THEN
        RETURN NULL;
    END IF;
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN NULL;
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.platform_message_threads t
        JOIN public.platform_message_participants mp ON mp.thread_id = t.id AND mp.platform_user_id = v_uid
        WHERE t.id = p_chat_id
          AND t.deleted_at IS NULL
          AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
    ) THEN
        RETURN p_chat_id;
    END IF;

    v_peer_uid := COALESCE(public.fn_resolve_platform_user_id(p_chat_id), p_chat_id);
    IF NOT public.fn_platform_user_in_partner_scope(v_peer_uid, p_partner_id, p_is_root) THEN
        RETURN NULL;
    END IF;

    SELECT t.id INTO v_tid
    FROM public.platform_message_threads t
    WHERE t.is_group = FALSE
      AND t.deleted_at IS NULL
      AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
      AND EXISTS (SELECT 1 FROM public.platform_message_participants mp1 WHERE mp1.thread_id = t.id AND mp1.platform_user_id = v_uid)
      AND EXISTS (SELECT 1 FROM public.platform_message_participants mp2 WHERE mp2.thread_id = t.id AND mp2.platform_user_id = v_peer_uid)
    ORDER BY t.last_message_at DESC
    LIMIT 1;

    RETURN v_tid;
END;
$$;

-- 1. Strict Tenant-Isolated Users Search (FAIL-CLOSED when partner scope is missing for non-root!)
CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_users_search(
    p_query TEXT DEFAULT '',
    p_exclude_id UUID DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_items JSONB;
    v_q TEXT := NULLIF(BTRIM(COALESCE(p_query, '')), '');
    v_excl UUID := COALESCE(public.fn_resolve_platform_user_id(p_exclude_id), p_exclude_id);
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN '[]'::jsonb;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', u.id,
        'user_id', u.id,
        'full_name', u.full_name,
        'email', u.email,
        'phone', COALESCE(u.phone, ''),
        'avatar_url', u.avatar_url,
        'department', COALESCE(NULLIF(BTRIM(u.department), ''), 'Platform Operations'),
        'designation', COALESCE(NULLIF(BTRIM(u.designation), ''), 'Partner Staff'),
        'status', COALESCE(u.status, 'active'),
        'role', COALESCE((
            SELECT LOWER(r.code)
            FROM public.platform_user_roles pur
            JOIN public.platform_roles r ON r.id = pur.role_id
            WHERE pur.platform_user_id = u.id AND pur.is_active = TRUE
            ORDER BY r.hierarchy_level ASC
            LIMIT 1
        ), CASE WHEN u.is_platform_owner THEN 'platform_owner' ELSE 'platform_staff' END)
    ) ORDER BY u.full_name), '[]'::jsonb)
    INTO v_items
    FROM public.platform_users u
    WHERE u.deleted_at IS NULL
      AND LOWER(COALESCE(u.status, 'active')) NOT IN ('disabled', 'suspended', 'inactive', 'deleted')
      AND (p_exclude_id IS NULL OR (u.id <> p_exclude_id AND u.id <> v_excl))
      AND LOWER(COALESCE(u.email, '')) NOT LIKE '%@shamiit.test'
      AND LOWER(COALESCE(u.email, '')) NOT LIKE '%@example.%'
      AND (
          (p_is_root = TRUE AND p_partner_id IS NULL AND u.partner_id IS NULL)
          OR (
              p_partner_id IS NOT NULL
              AND u.id <> '00000000-0000-0000-0000-000000000001'::uuid
              AND (
                  u.partner_id = p_partner_id
                  OR EXISTS (
                      SELECT 1
                      FROM public.federated_partner_users fpu
                      WHERE fpu.platform_user_id = u.id
                        AND fpu.partner_id = p_partner_id
                  )
              )
          )
      )
      AND (
          v_q IS NULL
          OR u.full_name ILIKE '%' || v_q || '%'
          OR u.email ILIKE '%' || v_q || '%'
          OR COALESCE(u.phone, '') ILIKE '%' || v_q || '%'
          OR COALESCE(u.department, '') ILIKE '%' || v_q || '%'
          OR COALESCE(u.designation, '') ILIKE '%' || v_q || '%'
      );

    RETURN v_items;
END;
$$;

-- 2. Partner-Isolated Conversations List
DROP FUNCTION IF EXISTS public.fn_platform_compat_msg_conversations(UUID);
DROP FUNCTION IF EXISTS public.fn_platform_compat_msg_conversations(UUID, UUID, BOOLEAN);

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
        'description', COALESCE(t.description, '')
    ) ORDER BY t.last_message_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_message_threads t
    JOIN public.platform_message_participants mp_self
      ON mp_self.thread_id = t.id AND mp_self.platform_user_id = v_uid
    WHERE t.deleted_at IS NULL
      AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id));

    RETURN v_items;
END;
$$;

-- 3. Partner-Isolated Chat History (peer_id + thread_id resolution, read receipt, is_me)
DROP FUNCTION IF EXISTS public.fn_platform_compat_msg_chat(UUID, UUID);
DROP FUNCTION IF EXISTS public.fn_platform_compat_msg_chat(UUID, UUID, UUID, BOOLEAN);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_chat(
    p_chat_id UUID,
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
    v_tid UUID := public.fn_platform_msg_resolve_thread(p_chat_id, v_uid, p_partner_id, p_is_root);
    v_items JSONB;
BEGIN
    IF v_uid IS NULL OR v_tid IS NULL THEN
        RETURN '[]'::jsonb;
    END IF;

    UPDATE public.platform_message_participants
    SET last_read_at = NOW()
    WHERE thread_id = v_tid AND platform_user_id = v_uid;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', m.id,
        'thread_id', m.thread_id,
        'sender_id', m.sender_id,
        'is_me', (m.sender_id = v_uid),
        'content', m.content,
        'attachment_url', m.attachment_url,
        'file_name', m.file_name,
        'file_size', m.file_size,
        'message_type', COALESCE(m.message_type, CASE WHEN m.attachment_url IS NOT NULL THEN 'file' ELSE 'text' END),
        'reply_to_id', m.reply_to_id,
        'reactions', COALESCE(m.reactions, '{}'::jsonb),
        'is_pinned', COALESCE(m.is_pinned, FALSE),
        'is_read', CASE
            WHEN m.sender_id = v_uid THEN EXISTS (
                SELECT 1 FROM public.platform_message_participants mp_other
                WHERE mp_other.thread_id = v_tid AND mp_other.platform_user_id <> v_uid
                  AND mp_other.last_read_at >= m.created_at
            )
            ELSE TRUE
        END,
        'created_at', m.created_at,
        'profiles', jsonb_build_object(
            'id', pu.id,
            'full_name', COALESCE(pu.full_name, 'Partner Staff'),
            'avatar_url', pu.avatar_url,
            'role', COALESCE(NULLIF(BTRIM(pu.designation), ''), 'Partner Staff'),
            'email', pu.email,
            'phone', pu.phone
        )
    ) ORDER BY m.created_at ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_messages m
    LEFT JOIN public.platform_users pu ON pu.id = m.sender_id
    WHERE m.thread_id = v_tid
      AND m.deleted_at IS NULL
      AND NOT (v_uid = ANY(COALESCE(m.deleted_for, ARRAY[]::UUID[])));

    RETURN v_items;
END;
$$;

-- 4. Partner-Isolated Send Message (with attachments, reply, block check, and peer_id auto-thread creation)
DROP FUNCTION IF EXISTS public.fn_platform_compat_msg_send(UUID, UUID, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.fn_platform_compat_msg_send(UUID, UUID, TEXT, TEXT, TEXT, TEXT, INT, UUID, UUID, BOOLEAN);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_send(
    p_sender_id UUID,
    p_chat_id UUID,
    p_content TEXT DEFAULT '',
    p_msg_type TEXT DEFAULT 'text',
    p_attachment_url TEXT DEFAULT NULL,
    p_file_name TEXT DEFAULT NULL,
    p_file_size INT DEFAULT NULL,
    p_reply_to_id UUID DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_sender UUID := COALESCE(public.fn_resolve_platform_user_id(p_sender_id), p_sender_id);
    v_tid UUID;
    v_mid UUID := gen_random_uuid();
    v_peer_id UUID;
    v_clean_content TEXT := TRIM(COALESCE(p_content, ''));
    v_clean_url TEXT := NULLIF(TRIM(COALESCE(p_attachment_url, '')), '');
    v_clean_fname TEXT := NULLIF(TRIM(COALESCE(p_file_name, '')), '');
    v_type TEXT := COALESCE(NULLIF(LOWER(TRIM(p_msg_type)), ''), CASE WHEN v_clean_url IS NOT NULL THEN 'file' ELSE 'text' END);
    v_msg JSONB;
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Partner tenant scope required');
    END IF;
    IF v_sender IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'UNAUTHORIZED', 'error', 'Sender identity invalid');
    END IF;
    IF v_clean_content = '' AND v_clean_url IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'BAD_REQUEST', 'error', 'Message content or attachment is required');
    END IF;
    IF v_clean_content = '' AND v_clean_url IS NOT NULL THEN
        v_clean_content := COALESCE(v_clean_fname, 'Attachment');
    END IF;

    IF EXISTS (SELECT 1 FROM public.platform_message_threads WHERE id = p_chat_id AND deleted_at IS NULL) THEN
        SELECT id INTO v_tid
        FROM public.platform_message_threads t
        WHERE t.id = p_chat_id
          AND t.deleted_at IS NULL
          AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
          AND EXISTS (SELECT 1 FROM public.platform_message_participants mp WHERE mp.thread_id = t.id AND mp.platform_user_id = v_sender)
        LIMIT 1;
        IF v_tid IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Thread not found in your organization');
        END IF;
        SELECT platform_user_id INTO v_peer_id
        FROM public.platform_message_participants mp
        JOIN public.platform_message_threads t ON t.id = mp.thread_id
        WHERE mp.thread_id = v_tid AND t.is_group = FALSE AND mp.platform_user_id <> v_sender
        LIMIT 1;
    ELSE
        v_peer_id := COALESCE(public.fn_resolve_platform_user_id(p_chat_id), p_chat_id);
        IF NOT public.fn_platform_user_in_partner_scope(v_peer_id, p_partner_id, p_is_root) THEN
            RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Recipient does not belong to your organization');
        END IF;

        IF EXISTS (
            SELECT 1 FROM public.platform_blocked_users
            WHERE (blocker_id = v_sender AND blocked_id = v_peer_id)
               OR (blocker_id = v_peer_id AND blocked_id = v_sender)
        ) THEN
            RETURN jsonb_build_object('success', FALSE, 'code', 'BLOCKED', 'error', 'Messaging is blocked with this user');
        END IF;

        SELECT t.id INTO v_tid
        FROM public.platform_message_threads t
        WHERE t.is_group = FALSE
          AND t.deleted_at IS NULL
          AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
          AND EXISTS (SELECT 1 FROM public.platform_message_participants mp1 WHERE mp1.thread_id = t.id AND mp1.platform_user_id = v_sender)
          AND EXISTS (SELECT 1 FROM public.platform_message_participants mp2 WHERE mp2.thread_id = t.id AND mp2.platform_user_id = v_peer_id)
        LIMIT 1;

        IF v_tid IS NULL THEN
            v_tid := gen_random_uuid();
            INSERT INTO public.platform_message_threads (id, is_group, created_by, partner_id, last_message_at)
            VALUES (v_tid, FALSE, v_sender, CASE WHEN p_is_root THEN NULL ELSE p_partner_id END, NOW());
            INSERT INTO public.platform_message_participants (thread_id, platform_user_id, role, last_read_at)
            VALUES (v_tid, v_sender, 'admin', NOW()), (v_tid, v_peer_id, 'member', '1970-01-01'::timestamptz)
            ON CONFLICT DO NOTHING;
        END IF;
    END IF;

    IF v_peer_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.platform_blocked_users
        WHERE (blocker_id = v_sender AND blocked_id = v_peer_id)
           OR (blocker_id = v_peer_id AND blocked_id = v_sender)
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'BLOCKED', 'error', 'Messaging is blocked with this user');
    END IF;

    INSERT INTO public.platform_messages (
        id, thread_id, sender_id, content, message_type, attachment_url, file_name, file_size, reply_to_id
    ) VALUES (
        v_mid, v_tid, v_sender, v_clean_content, v_type, v_clean_url, v_clean_fname, p_file_size, p_reply_to_id
    );

    UPDATE public.platform_message_threads SET last_message_at = NOW() WHERE id = v_tid;
    UPDATE public.platform_message_participants SET last_read_at = NOW() WHERE thread_id = v_tid AND platform_user_id = v_sender;

    SELECT jsonb_build_object(
        'id', m.id,
        'thread_id', m.thread_id,
        'sender_id', m.sender_id,
        'is_me', TRUE,
        'content', m.content,
        'message_type', m.message_type,
        'attachment_url', m.attachment_url,
        'file_name', m.file_name,
        'file_size', m.file_size,
        'reply_to_id', m.reply_to_id,
        'reactions', COALESCE(m.reactions, '{}'::jsonb),
        'is_pinned', COALESCE(m.is_pinned, FALSE),
        'is_read', FALSE,
        'created_at', m.created_at,
        'profiles', jsonb_build_object(
            'id', pu.id,
            'full_name', COALESCE(pu.full_name, 'Partner Staff'),
            'avatar_url', pu.avatar_url,
            'role', COALESCE(NULLIF(BTRIM(pu.designation), ''), 'Partner Staff'),
            'email', pu.email,
            'phone', pu.phone
        )
    )
    INTO v_msg
    FROM public.platform_messages m
    LEFT JOIN public.platform_users pu ON pu.id = m.sender_id
    WHERE m.id = v_mid;

    RETURN jsonb_build_object('success', TRUE, 'id', v_mid, 'thread_id', v_tid, 'data', jsonb_build_object('message', v_msg, 'thread_id', v_tid));
END;
$$;

-- 5. Partner-Isolated Clear, Contact Details & Group SPs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_clear(
    p_chat_id UUID,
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
    v_tid UUID := public.fn_platform_msg_resolve_thread(p_chat_id, v_uid, p_partner_id, p_is_root);
BEGIN
    IF v_uid IS NULL OR v_tid IS NULL THEN
        RETURN jsonb_build_object('success', TRUE);
    END IF;
    UPDATE public.platform_messages
    SET deleted_for = array_append(deleted_for, v_uid)
    WHERE thread_id = v_tid
      AND NOT (v_uid = ANY(COALESCE(deleted_for, ARRAY[]::UUID[])));
    RETURN jsonb_build_object('success', TRUE, 'cleared_thread_id', v_tid);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_contact_details(
    p_contact_id UUID,
    p_user_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
    v_peer_uid UUID;
BEGIN
    IF EXISTS (
        SELECT 1 FROM public.platform_message_threads t
        WHERE t.id = p_contact_id AND t.deleted_at IS NULL
          AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
    ) THEN
        SELECT mp.platform_user_id INTO v_peer_uid
        FROM public.platform_message_participants mp
        WHERE mp.thread_id = p_contact_id AND mp.platform_user_id <> v_uid
        LIMIT 1;
    ELSE
        v_peer_uid := COALESCE(public.fn_resolve_platform_user_id(p_contact_id), p_contact_id);
    END IF;

    IF v_peer_uid IS NULL OR NOT public.fn_platform_user_in_partner_scope(v_peer_uid, p_partner_id, p_is_root) THEN
        RETURN NULL;
    END IF;

    RETURN public.fn_platform_resolve_identity(v_peer_uid);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_group_create(
    p_creator_id UUID,
    p_name TEXT,
    p_description TEXT DEFAULT '',
    p_member_ids UUID[] DEFAULT ARRAY[]::UUID[],
    p_is_private BOOLEAN DEFAULT FALSE,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_creator UUID := COALESCE(public.fn_resolve_platform_user_id(p_creator_id), p_creator_id);
    v_tid UUID := gen_random_uuid();
    v_raw UUID;
    v_mid UUID;
    v_clean_name TEXT := COALESCE(NULLIF(TRIM(p_name), ''), 'Partner Group');
    v_clean_desc TEXT := COALESCE(NULLIF(TRIM(p_description), ''), '');
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Partner tenant scope required');
    END IF;
    IF v_creator IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Unauthorized creator');
    END IF;

    INSERT INTO public.platform_message_threads (
        id, title, description, is_group, is_private, created_by, partner_id, last_message_at
    ) VALUES (
        v_tid, v_clean_name, v_clean_desc, TRUE, COALESCE(p_is_private, FALSE), v_creator,
        CASE WHEN p_is_root THEN NULL ELSE p_partner_id END, NOW()
    );

    INSERT INTO public.platform_message_participants (thread_id, platform_user_id, role, last_read_at)
    VALUES (v_tid, v_creator, 'admin', NOW())
    ON CONFLICT DO NOTHING;

    IF p_member_ids IS NOT NULL THEN
        FOREACH v_raw IN ARRAY p_member_ids LOOP
            v_mid := COALESCE(public.fn_resolve_platform_user_id(v_raw), v_raw);
            IF v_mid IS NOT NULL AND v_mid <> v_creator AND public.fn_platform_user_in_partner_scope(v_mid, p_partner_id, p_is_root) THEN
                INSERT INTO public.platform_message_participants (thread_id, platform_user_id, role, last_read_at)
                VALUES (v_tid, v_mid, 'member', '1970-01-01'::timestamptz)
                ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'thread_id', v_tid,
        'data', jsonb_build_object(
            'group', jsonb_build_object(
                'id', v_tid,
                'name', v_clean_name,
                'description', v_clean_desc,
                'type', 'group',
                'is_group', TRUE,
                'created_by', v_creator
            )
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_group_members(
    p_group_id UUID,
    p_user_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
    v_items JSONB;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.platform_message_participants mp
        JOIN public.platform_message_threads t ON t.id = mp.thread_id
        WHERE mp.thread_id = p_group_id
          AND mp.platform_user_id = v_uid
          AND t.deleted_at IS NULL
          AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
    ) THEN
        RETURN '[]'::jsonb;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', mp.platform_user_id,
        'user_id', mp.platform_user_id,
        'member_id', mp.platform_user_id,
        'role', COALESCE(NULLIF(mp.role, ''), CASE WHEN t.created_by = mp.platform_user_id THEN 'admin' ELSE 'member' END),
        'full_name', COALESCE(pu.full_name, 'Partner Staff'),
        'email', pu.email,
        'avatar_url', pu.avatar_url,
        'designation', pu.designation
    ) ORDER BY CASE WHEN mp.role = 'admin' THEN 0 ELSE 1 END, pu.full_name ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_message_participants mp
    JOIN public.platform_message_threads t ON t.id = mp.thread_id
    LEFT JOIN public.platform_users pu ON pu.id = mp.platform_user_id
    WHERE mp.thread_id = p_group_id;

    RETURN v_items;
END;
$$;

-- 6. Partner-Isolated Group Management, Delete & Block/Unblock SPs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_group_add_member(
    p_group_id UUID,
    p_actor_id UUID,
    p_member_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_actor UUID := COALESCE(public.fn_resolve_platform_user_id(p_actor_id), p_actor_id);
    v_member UUID := COALESCE(public.fn_resolve_platform_user_id(p_member_id), p_member_id);
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.platform_message_threads t
        JOIN public.platform_message_participants mp ON mp.thread_id = t.id AND mp.platform_user_id = v_actor
        WHERE t.id = p_group_id AND t.is_group = TRUE AND t.deleted_at IS NULL
          AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Group not found in your organization');
    END IF;

    IF NOT public.fn_platform_user_in_partner_scope(v_member, p_partner_id, p_is_root) THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Member does not belong to your organization');
    END IF;

    INSERT INTO public.platform_message_participants (thread_id, platform_user_id, role, last_read_at)
    VALUES (p_group_id, v_member, 'member', '1970-01-01'::timestamptz)
    ON CONFLICT (thread_id, platform_user_id) DO NOTHING;

    RETURN jsonb_build_object('success', TRUE, 'group_id', p_group_id, 'member_id', v_member);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_group_remove_member(
    p_group_id UUID,
    p_actor_id UUID,
    p_member_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_actor UUID := COALESCE(public.fn_resolve_platform_user_id(p_actor_id), p_actor_id);
    v_member UUID := COALESCE(public.fn_resolve_platform_user_id(p_member_id), p_member_id);
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.platform_message_threads t
        LEFT JOIN public.platform_message_participants mp ON mp.thread_id = t.id AND mp.platform_user_id = v_actor
        WHERE t.id = p_group_id AND t.is_group = TRUE AND t.deleted_at IS NULL
          AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
          AND (t.created_by = v_actor OR mp.role = 'admin' OR v_member = v_actor)
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Admin privileges required');
    END IF;

    DELETE FROM public.platform_message_participants
    WHERE thread_id = p_group_id AND platform_user_id = v_member;

    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_group_set_role(
    p_group_id UUID,
    p_actor_id UUID,
    p_member_id UUID,
    p_role TEXT,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_actor UUID := COALESCE(public.fn_resolve_platform_user_id(p_actor_id), p_actor_id);
    v_member UUID := COALESCE(public.fn_resolve_platform_user_id(p_member_id), p_member_id);
    v_role TEXT := CASE WHEN LOWER(COALESCE(p_role, '')) = 'admin' THEN 'admin' ELSE 'member' END;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.platform_message_threads t
        LEFT JOIN public.platform_message_participants mp ON mp.thread_id = t.id AND mp.platform_user_id = v_actor
        WHERE t.id = p_group_id AND t.is_group = TRUE AND t.deleted_at IS NULL
          AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
          AND (t.created_by = v_actor OR mp.role = 'admin')
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Admin privileges required');
    END IF;

    UPDATE public.platform_message_participants
    SET role = v_role
    WHERE thread_id = p_group_id AND platform_user_id = v_member;

    RETURN jsonb_build_object('success', TRUE, 'role', v_role);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_group_update(
    p_group_id UUID,
    p_actor_id UUID,
    p_payload JSONB,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_actor UUID := COALESCE(public.fn_resolve_platform_user_id(p_actor_id), p_actor_id);
    v_row RECORD;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.platform_message_participants mp
        JOIN public.platform_message_threads t ON t.id = mp.thread_id
        WHERE mp.thread_id = p_group_id AND mp.platform_user_id = v_actor AND t.is_group = TRUE AND t.deleted_at IS NULL
          AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Group not found in your organization');
    END IF;

    UPDATE public.platform_message_threads
    SET title = COALESCE(NULLIF(TRIM(p_payload->>'name'), ''), title),
        description = CASE WHEN p_payload ? 'description' THEN COALESCE(p_payload->>'description', '') ELSE description END,
        avatar_url = COALESCE(NULLIF(TRIM(p_payload->>'avatar_url'), ''), avatar_url)
    WHERE id = p_group_id
    RETURNING * INTO v_row;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'group', jsonb_build_object(
                'id', v_row.id,
                'name', v_row.title,
                'description', v_row.description,
                'avatar_url', v_row.avatar_url
            )
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_group_delete(
    p_group_id UUID,
    p_actor_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_actor UUID := COALESCE(public.fn_resolve_platform_user_id(p_actor_id), p_actor_id);
BEGIN
    UPDATE public.platform_message_threads t
    SET deleted_at = NOW()
    WHERE t.id = p_group_id
      AND t.is_group = TRUE
      AND t.deleted_at IS NULL
      AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
      AND (
          t.created_by = v_actor
          OR EXISTS (
              SELECT 1 FROM public.platform_message_participants mp
              WHERE mp.thread_id = t.id AND mp.platform_user_id = v_actor AND mp.role = 'admin'
          )
      );

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Group not found or admin rights required');
    END IF;

    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_block_toggle(
    p_actor_id UUID,
    p_target_id UUID,
    p_block BOOLEAN,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_actor UUID := COALESCE(public.fn_resolve_platform_user_id(p_actor_id), p_actor_id);
    v_target UUID := COALESCE(public.fn_resolve_platform_user_id(p_target_id), p_target_id);
BEGIN
    IF v_actor IS NULL OR v_target IS NULL OR v_actor = v_target THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid user');
    END IF;
    IF NOT public.fn_platform_user_in_partner_scope(v_target, p_partner_id, p_is_root) THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'User not in your organization');
    END IF;

    IF p_block THEN
        INSERT INTO public.platform_blocked_users (blocker_id, blocked_id, partner_id)
        VALUES (v_actor, v_target, CASE WHEN p_is_root THEN NULL ELSE p_partner_id END)
        ON CONFLICT (blocker_id, blocked_id) DO NOTHING;
    ELSE
        DELETE FROM public.platform_blocked_users
        WHERE blocker_id = v_actor AND blocked_id = v_target;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'blocked', p_block);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_blocked_list(p_actor_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_actor UUID := COALESCE(public.fn_resolve_platform_user_id(p_actor_id), p_actor_id);
    v_ids JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(b.blocked_id::text), '[]'::jsonb)
    INTO v_ids
    FROM public.platform_blocked_users b
    WHERE b.blocker_id = v_actor;

    RETURN jsonb_build_object('blocked_ids', COALESCE(v_ids, '[]'::jsonb));
END;
$$;
