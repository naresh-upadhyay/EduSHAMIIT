-- ============================================================================
-- Migration 097: EduSHAMIIT Call Aliases & Institute Group Call Sessions
-- Enables 1-to-1 + Group calls across Institute ERP (`call_sessions`) and
-- Partner/Platform (`platform_call_sessions`) with full alias fanout across
-- platform_users, central_identities, and profiles.
-- ============================================================================

ALTER TABLE public.call_sessions
    ADD COLUMN IF NOT EXISTS group_id UUID REFERENCES public.groups(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS is_group BOOLEAN NOT NULL DEFAULT FALSE;

CREATE INDEX IF NOT EXISTS idx_call_sessions_group ON public.call_sessions(group_id, started_at DESC);

CREATE OR REPLACE FUNCTION public.fn_resolve_call_user_aliases(
    p_user_id UUID,
    p_mode TEXT DEFAULT 'platform'
)
RETURNS UUID[]
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $$
DECLARE
    v_email TEXT;
    v_aliases UUID[];
BEGIN
    IF p_user_id IS NULL THEN
        RETURN ARRAY[]::UUID[];
    END IF;

    IF LOWER(COALESCE(p_mode, 'platform')) = 'institute' THEN
        SELECT COALESCE(
            (SELECT LOWER(BTRIM(email)) FROM public.profiles WHERE id = p_user_id LIMIT 1),
            (SELECT LOWER(BTRIM(email)) FROM public.central_identities WHERE (id = p_user_id OR auth_user_id = p_user_id) AND deleted_at IS NULL LIMIT 1)
        ) INTO v_email;

        SELECT ARRAY(
            SELECT DISTINCT u FROM (
                SELECT p_user_id AS u
                UNION ALL
                SELECT p.id FROM public.profiles p
                WHERE p.id = p_user_id OR (v_email IS NOT NULL AND LOWER(BTRIM(p.email)) = v_email)
                UNION ALL
                SELECT ci.id FROM public.central_identities ci
                WHERE ci.deleted_at IS NULL
                  AND (ci.id = p_user_id OR ci.auth_user_id = p_user_id OR (v_email IS NOT NULL AND LOWER(BTRIM(ci.email)) = v_email))
                UNION ALL
                SELECT ci.auth_user_id FROM public.central_identities ci
                WHERE ci.deleted_at IS NULL AND ci.auth_user_id IS NOT NULL
                  AND (ci.id = p_user_id OR ci.auth_user_id = p_user_id OR (v_email IS NOT NULL AND LOWER(BTRIM(ci.email)) = v_email))
            ) s WHERE u IS NOT NULL
        ) INTO v_aliases;
    ELSE
        SELECT COALESCE(
            (SELECT LOWER(BTRIM(email)) FROM public.platform_users WHERE id = p_user_id AND deleted_at IS NULL LIMIT 1),
            (SELECT LOWER(BTRIM(email)) FROM public.central_identities WHERE (id = p_user_id OR auth_user_id = p_user_id) AND deleted_at IS NULL LIMIT 1)
        ) INTO v_email;

        SELECT ARRAY(
            SELECT DISTINCT u FROM (
                SELECT p_user_id AS u
                UNION ALL
                SELECT pu.id FROM public.platform_users pu
                WHERE pu.deleted_at IS NULL
                  AND (pu.id = p_user_id OR (v_email IS NOT NULL AND LOWER(BTRIM(pu.email)) = v_email))
                UNION ALL
                SELECT ci.id FROM public.central_identities ci
                WHERE ci.deleted_at IS NULL
                  AND (ci.id = p_user_id OR ci.auth_user_id = p_user_id OR (v_email IS NOT NULL AND LOWER(BTRIM(ci.email)) = v_email))
                UNION ALL
                SELECT ci.auth_user_id FROM public.central_identities ci
                WHERE ci.deleted_at IS NULL AND ci.auth_user_id IS NOT NULL
                  AND (ci.id = p_user_id OR ci.auth_user_id = p_user_id OR (v_email IS NOT NULL AND LOWER(BTRIM(ci.email)) = v_email))
            ) s WHERE u IS NOT NULL
        ) INTO v_aliases;
    END IF;

    RETURN COALESCE(v_aliases, ARRAY[p_user_id]);
END;
$$;
