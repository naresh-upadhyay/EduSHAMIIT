-- =============================================================================
-- Migration 088: Default-hide horizontal scrollbars globally
-- Horizontal scrollbars are hidden by default across the application and only
-- appear when a user explicitly enables "Show Horizontal Scrollbars".
-- =============================================================================

BEGIN;

-- 1. Flip column defaults to TRUE (hidden by default)
ALTER TABLE public.platform_users
    ALTER COLUMN preferred_hide_horizontal_scrollbar SET DEFAULT TRUE;

ALTER TABLE public.profiles
    ALTER COLUMN preferred_hide_horizontal_scrollbar SET DEFAULT TRUE;

-- 2. Apply new global default to existing rows
UPDATE public.platform_users
SET preferred_hide_horizontal_scrollbar = TRUE
WHERE preferred_hide_horizontal_scrollbar IS DISTINCT FROM TRUE;

UPDATE public.profiles
SET preferred_hide_horizontal_scrollbar = TRUE
WHERE preferred_hide_horizontal_scrollbar IS DISTINCT FROM TRUE;

-- 3. Update fn_platform_resolve_identity fallback from FALSE -> TRUE
CREATE OR REPLACE FUNCTION public.fn_platform_resolve_identity(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_user RECORD;
    v_roles JSONB := '[]'::jsonb;
    v_perms TEXT[] := ARRAY[]::text[];
    v_scopes UUID[] := ARRAY[]::uuid[];
    v_is_owner BOOLEAN := FALSE;
    v_partner_id UUID := NULL;
    v_is_root BOOLEAN := FALSE;
BEGIN
    SELECT * INTO v_user
    FROM public.platform_users
    WHERE id = p_user_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('is_platform_user', FALSE);
    END IF;

    v_partner_id := v_user.partner_id;
    IF v_partner_id IS NULL AND p_user_id <> '00000000-0000-0000-0000-000000000001'::uuid THEN
        SELECT fpu.partner_id INTO v_partner_id
        FROM public.federated_partner_users fpu
        WHERE fpu.platform_user_id = p_user_id
        ORDER BY fpu.updated_at DESC NULLS LAST
        LIMIT 1;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id,
        'code', r.code,
        'name', r.name,
        'display_name', r.display_name,
        'hierarchy_level', r.hierarchy_level,
        'is_system_owner', r.is_system_owner
    ) ORDER BY r.hierarchy_level, r.code), '[]'::jsonb)
    INTO v_roles
    FROM public.platform_user_roles pur
    JOIN public.platform_roles r ON r.id = pur.role_id
    WHERE pur.platform_user_id = p_user_id
      AND pur.is_active = TRUE
      AND r.is_active = TRUE;

    v_is_owner := COALESCE(v_user.is_platform_owner, FALSE) OR EXISTS (
        SELECT 1
        FROM public.platform_user_roles pur
        JOIN public.platform_roles r ON r.id = pur.role_id
        WHERE pur.platform_user_id = p_user_id
          AND pur.is_active = TRUE
          AND r.is_active = TRUE
          AND r.is_system_owner = TRUE
    );

    v_is_root := (v_is_owner AND v_partner_id IS NULL);

    IF v_is_owner THEN
        SELECT COALESCE(ARRAY_AGG(permission_key ORDER BY display_order), ARRAY[]::text[])
        INTO v_perms
        FROM public.platform_permissions;
    ELSE
        SELECT COALESCE(ARRAY_AGG(DISTINCT rp.permission_key), ARRAY[]::text[])
        INTO v_perms
        FROM public.platform_user_roles pur
        JOIN public.platform_roles r ON r.id = pur.role_id AND r.is_active = TRUE
        JOIN public.platform_role_permissions rp ON rp.role_id = r.id AND rp.effect = 'allow'
        WHERE pur.platform_user_id = p_user_id
          AND pur.is_active = TRUE
          AND NOT EXISTS (
              SELECT 1
              FROM public.platform_user_roles pur2
              JOIN public.platform_role_permissions rp2 ON rp2.role_id = pur2.role_id
              WHERE pur2.platform_user_id = p_user_id
                AND pur2.is_active = TRUE
                AND rp2.permission_key = rp.permission_key
                AND rp2.effect = 'deny'
          );
    END IF;

    SELECT COALESCE(ARRAY_AGG(institute_id), ARRAY[]::uuid[])
    INTO v_scopes
    FROM public.platform_user_institute_scopes
    WHERE platform_user_id = p_user_id;

    RETURN jsonb_build_object(
        'is_platform_user', TRUE,
        'id', v_user.id,
        'email', v_user.email,
        'full_name', v_user.full_name,
        'phone', v_user.phone,
        'avatar_url', v_user.avatar_url,
        'department', v_user.department,
        'designation', v_user.designation,
        'bio', v_user.bio,
        'timezone', COALESCE(v_user.timezone, 'Asia/Kolkata'),
        'language', COALESCE(v_user.language, 'English (US)'),
        'preferred_theme', COALESCE(v_user.preferred_theme, 'Light'),
        'preferred_primary_color', COALESCE(v_user.preferred_primary_color, '#10B981'),
        'preferred_zoom_scale', COALESCE(v_user.preferred_zoom_scale, 1.00),
        'preferred_hide_horizontal_scrollbar', COALESCE(v_user.preferred_hide_horizontal_scrollbar, TRUE),
        'status', v_user.status,
        'is_platform_owner', v_is_owner,
        'is_root_platform_owner', v_is_root,
        'partner_id', v_partner_id,
        'mfa_enabled', v_user.mfa_enabled,
        'mfa_enforced', v_user.mfa_enforced,
        'all_institutes_scope', CASE WHEN v_partner_id IS NOT NULL THEN FALSE ELSE v_user.all_institutes_scope END,
        'scoped_institute_ids', to_jsonb(v_scopes),
        'roles', v_roles,
        'permissions', to_jsonb(v_perms),
        'last_login_at', v_user.last_login_at
    );
END;
$function$;

COMMIT;
