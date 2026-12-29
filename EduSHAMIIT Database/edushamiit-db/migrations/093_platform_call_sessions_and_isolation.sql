-- ============================================================================
-- Migration 093: Platform & Partner WebRTC Call Sessions & Tenant Isolation
-- Preserves Admin App public.call_sessions completely intact while adding
-- dedicated partner-isolated platform_call_sessions & SPs for Partner/Platform.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.platform_call_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    partner_id UUID,
    caller_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    callee_id UUID REFERENCES public.platform_users(id) ON DELETE CASCADE,
    group_id UUID REFERENCES public.platform_message_threads(id) ON DELETE SET NULL,
    is_group BOOLEAN NOT NULL DEFAULT FALSE,
    call_type TEXT NOT NULL CHECK (call_type IN ('audio', 'video')),
    status TEXT NOT NULL DEFAULT 'ringing' CHECK (status IN ('ringing', 'answered', 'ended', 'rejected', 'missed')),
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    answered_at TIMESTAMPTZ,
    ended_at TIMESTAMPTZ,
    duration_seconds INTEGER GENERATED ALWAYS AS (
        CASE
            WHEN ended_at IS NOT NULL AND answered_at IS NOT NULL
            THEN EXTRACT(EPOCH FROM (ended_at - answered_at))::INTEGER
            ELSE NULL
        END
    ) STORED,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_pcs_partner ON public.platform_call_sessions(partner_id, started_at DESC);
CREATE INDEX IF NOT EXISTS idx_pcs_caller ON public.platform_call_sessions(caller_id, started_at DESC);
CREATE INDEX IF NOT EXISTS idx_pcs_callee ON public.platform_call_sessions(callee_id, started_at DESC);
CREATE INDEX IF NOT EXISTS idx_pcs_group ON public.platform_call_sessions(group_id, started_at DESC);

ALTER TABLE public.platform_call_sessions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS sr_full_platform_call_sessions ON public.platform_call_sessions;
CREATE POLICY sr_full_platform_call_sessions ON public.platform_call_sessions FOR ALL TO service_role USING (TRUE) WITH CHECK (TRUE);

-- 1. Initiate a tenant-isolated Platform/Partner call session (DM or Group)
CREATE OR REPLACE FUNCTION public.fn_platform_call_initiate(
    p_caller_id UUID,
    p_callee_id UUID DEFAULT NULL,
    p_call_type TEXT DEFAULT 'audio',
    p_is_group BOOLEAN DEFAULT FALSE,
    p_group_id UUID DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_caller UUID := COALESCE(public.fn_resolve_platform_user_id(p_caller_id), p_caller_id);
    v_callee UUID;
    v_tid UUID := p_group_id;
    v_sid UUID := gen_random_uuid();
    v_type TEXT := CASE WHEN LOWER(COALESCE(p_call_type, 'audio')) = 'video' THEN 'video' ELSE 'audio' END;
    v_targets UUID[] := ARRAY[]::UUID[];
    v_scope_pid UUID := CASE WHEN COALESCE(p_is_root, FALSE) THEN NULL ELSE p_partner_id END;
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Partner tenant scope required');
    END IF;
    IF v_caller IS NULL OR NOT public.fn_platform_user_in_partner_scope(v_caller, p_partner_id, p_is_root) THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Unauthorized caller');
    END IF;

    -- Resolve if p_callee_id happens to be a thread/group ID
    IF v_tid IS NULL AND p_callee_id IS NOT NULL THEN
        SELECT t.id INTO v_tid
        FROM public.platform_message_threads t
        WHERE t.id = p_callee_id AND t.deleted_at IS NULL
          AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
        LIMIT 1;
    END IF;

    IF COALESCE(p_is_group, FALSE) OR (v_tid IS NOT NULL AND EXISTS (SELECT 1 FROM public.platform_message_threads t WHERE t.id = v_tid AND t.is_group = TRUE)) THEN
        IF v_tid IS NULL OR NOT EXISTS (
            SELECT 1 FROM public.platform_message_threads t
            JOIN public.platform_message_participants mp ON mp.thread_id = t.id AND mp.platform_user_id = v_caller
            WHERE t.id = v_tid AND t.deleted_at IS NULL
              AND ((p_is_root = TRUE AND t.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id))
        ) THEN
            RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Group not accessible in your organization');
        END IF;

        SELECT COALESCE(ARRAY_AGG(mp.platform_user_id), ARRAY[]::UUID[])
        INTO v_targets
        FROM public.platform_message_participants mp
        WHERE mp.thread_id = v_tid
          AND mp.platform_user_id <> v_caller
          AND public.fn_platform_user_in_partner_scope(mp.platform_user_id, p_partner_id, p_is_root)
          AND NOT EXISTS (
              SELECT 1 FROM public.platform_blocked_users b
              WHERE (b.blocker_id = v_caller AND b.blocked_id = mp.platform_user_id)
                 OR (b.blocker_id = mp.platform_user_id AND b.blocked_id = v_caller)
          );

        INSERT INTO public.platform_call_sessions (id, partner_id, caller_id, callee_id, group_id, is_group, call_type, status)
        VALUES (v_sid, v_scope_pid, v_caller, v_targets[1], v_tid, TRUE, v_type, 'ringing');

        RETURN jsonb_build_object(
            'success', TRUE,
            'session_id', v_sid,
            'caller_id', v_caller,
            'is_group', TRUE,
            'group_id', v_tid,
            'target_user_ids', to_jsonb(COALESCE(v_targets, ARRAY[]::UUID[]))
        );
    END IF;

    -- Direct 1-to-1 call: resolve peer user either from direct user ID or non-group DM thread
    IF v_tid IS NOT NULL THEN
        SELECT mp.platform_user_id INTO v_callee
        FROM public.platform_message_participants mp
        WHERE mp.thread_id = v_tid AND mp.platform_user_id <> v_caller
        LIMIT 1;
    ELSE
        v_callee := COALESCE(public.fn_resolve_platform_user_id(p_callee_id), p_callee_id);
    END IF;

    IF v_callee IS NULL OR v_callee = v_caller THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'BAD_REQUEST', 'error', 'Valid recipient user is required');
    END IF;

    IF NOT public.fn_platform_user_in_partner_scope(v_callee, p_partner_id, p_is_root) THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Cross-organization calls are not permitted');
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.platform_blocked_users b
        WHERE (b.blocker_id = v_caller AND b.blocked_id = v_callee)
           OR (b.blocker_id = v_callee AND b.blocked_id = v_caller)
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'BLOCKED', 'error', 'Cannot call blocked user');
    END IF;

    INSERT INTO public.platform_call_sessions (id, partner_id, caller_id, callee_id, is_group, call_type, status)
    VALUES (v_sid, v_scope_pid, v_caller, v_callee, FALSE, v_type, 'ringing');

    RETURN jsonb_build_object(
        'success', TRUE,
        'session_id', v_sid,
        'caller_id', v_caller,
        'callee_id', v_callee,
        'is_group', FALSE,
        'target_user_ids', jsonb_build_array(v_callee)
    );
END;
$$;

-- 2. Update call session status cleanly
CREATE OR REPLACE FUNCTION public.fn_platform_call_update_status(
    p_session_id UUID,
    p_user_id UUID,
    p_status TEXT,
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
    v_rec public.platform_call_sessions%ROWTYPE;
    v_status TEXT := LOWER(COALESCE(p_status, ''));
    v_is_member BOOLEAN := FALSE;
BEGIN
    IF v_status NOT IN ('answered', 'ended', 'rejected', 'missed') THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'BAD_REQUEST', 'error', 'Invalid status');
    END IF;

    SELECT * INTO v_rec
    FROM public.platform_call_sessions
    WHERE id = p_session_id
      AND ((COALESCE(p_is_root, FALSE) = TRUE AND partner_id IS NULL) OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
    LIMIT 1;

    IF v_rec.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'NOT_FOUND', 'error', 'Call session not found');
    END IF;

    v_is_member := (v_rec.caller_id = v_uid OR v_rec.callee_id = v_uid);
    IF NOT v_is_member AND v_rec.group_id IS NOT NULL THEN
        SELECT EXISTS (
            SELECT 1 FROM public.platform_message_participants mp
            WHERE mp.thread_id = v_rec.group_id AND mp.platform_user_id = v_uid
        ) INTO v_is_member;
    END IF;

    IF NOT v_is_member THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'Not authorized to update this call session');
    END IF;

    IF v_status = 'answered' THEN
        UPDATE public.platform_call_sessions
        SET status = 'answered', answered_at = COALESCE(answered_at, NOW()), updated_at = NOW()
        WHERE id = p_session_id;
    ELSE
        IF v_status = 'ended' AND v_rec.answered_at IS NULL AND v_rec.caller_id <> v_uid THEN
            v_status := 'missed';
        END IF;
        UPDATE public.platform_call_sessions
        SET status = v_status, ended_at = COALESCE(ended_at, NOW()), updated_at = NOW()
        WHERE id = p_session_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'session_id', p_session_id, 'status', v_status);
END;
$$;

-- 3. Call history for platform/partner user
CREATE OR REPLACE FUNCTION public.fn_platform_call_history(
    p_user_id UUID,
    p_limit INT DEFAULT 50,
    p_offset INT DEFAULT 0,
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
    SELECT COALESCE(jsonb_agg(item ORDER BY started_at DESC), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT
            cs.started_at,
            jsonb_build_object(
                'id', cs.id,
                'call_type', cs.call_type,
                'status', cs.status,
                'is_group', cs.is_group,
                'direction', CASE WHEN cs.caller_id = v_uid THEN 'outgoing' ELSE 'incoming' END,
                'peer_id', CASE WHEN cs.caller_id = v_uid THEN cs.callee_id ELSE cs.caller_id END,
                'peer_name', CASE
                    WHEN cs.is_group THEN COALESCE(NULLIF(t.title, ''), 'Group Call')
                    WHEN cs.caller_id = v_uid THEN COALESCE(ce.full_name, 'Partner Staff')
                    ELSE COALESCE(cr.full_name, 'Partner Staff')
                END,
                'peer_avatar', CASE
                    WHEN cs.is_group THEN t.avatar_url
                    WHEN cs.caller_id = v_uid THEN ce.avatar_url
                    ELSE cr.avatar_url
                END,
                'started_at', cs.started_at,
                'answered_at', cs.answered_at,
                'ended_at', cs.ended_at,
                'duration_seconds', cs.duration_seconds
            ) AS item
        FROM public.platform_call_sessions cs
        LEFT JOIN public.platform_users cr ON cr.id = cs.caller_id
        LEFT JOIN public.platform_users ce ON ce.id = cs.callee_id
        LEFT JOIN public.platform_message_threads t ON t.id = cs.group_id
        WHERE ((COALESCE(p_is_root, FALSE) = TRUE AND cs.partner_id IS NULL) OR (p_partner_id IS NOT NULL AND cs.partner_id = p_partner_id))
          AND (
              cs.caller_id = v_uid
              OR cs.callee_id = v_uid
              OR (cs.group_id IS NOT NULL AND EXISTS (
                  SELECT 1 FROM public.platform_message_participants mp
                  WHERE mp.thread_id = cs.group_id AND mp.platform_user_id = v_uid
              ))
          )
        ORDER BY cs.started_at DESC
        LIMIT LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200)
        OFFSET GREATEST(COALESCE(p_offset, 0), 0)
    ) sub;

    RETURN v_items;
END;
$$;
