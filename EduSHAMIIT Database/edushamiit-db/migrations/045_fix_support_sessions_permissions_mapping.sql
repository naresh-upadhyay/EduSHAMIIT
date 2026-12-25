-- Migration 044: Ensure fn_platform_list_support_sessions maps platform_permissions columns accurately
-- Fixes UndefinedColumn (pp.display_name) when environments had earlier 034 function definition persisted.

BEGIN;

CREATE OR REPLACE FUNCTION public.fn_platform_list_support_sessions(
    p_institute_id UUID DEFAULT NULL::UUID,
    p_status TEXT DEFAULT NULL::TEXT,
    p_actor_id UUID DEFAULT NULL::UUID,
    p_sort_by TEXT DEFAULT 'created_at'::TEXT,
    p_sort_dir TEXT DEFAULT 'DESC'::TEXT,
    p_partner_id UUID DEFAULT NULL::UUID,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    UPDATE public.support_sessions
    SET status = 'expired', ended_at = expires_at, updated_at = NOW()
    WHERE status = 'active' AND expires_at IS NOT NULL AND expires_at <= NOW();

    RETURN jsonb_build_object(
        'sessions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', ss.id,
                'session_code', ss.session_code,
                'institute_id', ss.institute_id,
                'institute_name', s.name,
                'institute_code', s.institute_code,
                'platform_user_id', ss.platform_user_id,
                'actor_name', pu.full_name,
                'actor_email', pu.email,
                'reason', ss.reason,
                'status', ss.status,
                'requires_approval', ss.requires_approval,
                'duration_minutes', ss.duration_minutes,
                'started_at', ss.started_at,
                'expires_at', ss.expires_at,
                'ended_at', ss.ended_at,
                'created_at', ss.created_at,
                'permissions', COALESCE((
                    SELECT jsonb_agg(ssp.permission_key)
                    FROM public.support_session_permissions ssp
                    WHERE ssp.session_id = ss.id AND ssp.granted = TRUE
                ), '[]'::jsonb),
                'events_count', (SELECT COUNT(*) FROM public.support_session_events se WHERE se.session_id = ss.id)
            ) ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'session_code' THEN LOWER(COALESCE(ss.session_code, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'session_code' THEN LOWER(COALESCE(ss.session_code, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(ss.status, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(ss.status, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN ss.created_at END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN ss.created_at END DESC NULLS LAST,
                ss.created_at DESC
            )
            FROM public.support_sessions ss
            JOIN public.institutes s ON s.id = ss.institute_id
            LEFT JOIN public.platform_users pu ON pu.id = ss.platform_user_id
            WHERE (p_institute_id IS NULL OR ss.institute_id = p_institute_id)
              AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(ss.status) = LOWER(p_status))
              AND (p_actor_id IS NULL OR ss.platform_user_id = p_actor_id)
        ), '[]'::jsonb),
        'permission_definitions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'permission_key', pp.permission_key,
                'display_name', pp.label,
                'module_group', pp.module_name,
                'is_destructive', pp.is_sensitive
            ) ORDER BY pp.display_order)
            FROM public.platform_permissions pp
            WHERE pp.permission_key LIKE 'support.%' OR pp.permission_key LIKE 'platform.support.%'
        ), '[]'::jsonb)
    );
END;
$$;

COMMIT;
