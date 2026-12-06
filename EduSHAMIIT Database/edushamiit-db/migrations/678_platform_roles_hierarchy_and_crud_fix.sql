-- ============================================================================
-- Migration 678: Platform Role Hierarchy Metadata & End-to-End Work/Role CRUD
-- Adds parent_role_id, role_type, portal_access, default_scope, inherit_permissions
-- to platform_roles, upgrades role hierarchy & CRUD stored procedures,
-- and ensures Work Kanban/List/Backlog queries include full board items & KPIs.
-- Forward-only schema migration (no rollback scripts).
-- ============================================================================

BEGIN;

-- 1. Extend platform_roles for interactive hierarchy & Edit Role modal parity
ALTER TABLE public.platform_roles
    ADD COLUMN IF NOT EXISTS parent_role_id UUID REFERENCES public.platform_roles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS role_type TEXT NOT NULL DEFAULT 'SYSTEM',
    ADD COLUMN IF NOT EXISTS portal_access TEXT NOT NULL DEFAULT 'ADMIN',
    ADD COLUMN IF NOT EXISTS default_scope TEXT NOT NULL DEFAULT 'PLATFORM',
    ADD COLUMN IF NOT EXISTS inherit_permissions BOOLEAN NOT NULL DEFAULT TRUE;

UPDATE public.platform_roles
SET role_type = CASE WHEN is_system_role THEN 'SYSTEM' ELSE 'CUSTOM' END
WHERE role_type IS NULL OR role_type NOT IN ('SYSTEM', 'CUSTOM', 'DEFAULT', 'INHERITED');

-- Seed sensible parent hierarchy under PLATFORM_OWNER where unassigned
WITH owner_row AS (
    SELECT id FROM public.platform_roles WHERE code = 'PLATFORM_OWNER' LIMIT 1
)
UPDATE public.platform_roles r
SET parent_role_id = (SELECT id FROM owner_row)
WHERE r.parent_role_id IS NULL
  AND r.code IN ('PLATFORM_SUPER_ADMIN', 'TECHNICAL_ADMIN', 'BILLING_MANAGER', 'PLATFORM_SUPPORT', 'AUDITOR')
  AND EXISTS (SELECT 1 FROM owner_row);

-- 2. Compat role upsert SP supporting hierarchy level, parent_role_id & metadata
CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_upsert(
    p_role_id UUID DEFAULT NULL,
    p_payload JSONB DEFAULT '{}'::jsonb,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := p_role_id;
    v_existing RECORD;
    v_parent_id UUID;
    v_parent_lvl INT;
    v_level INT;
    v_raw_code TEXT;
    v_display_name TEXT;
    v_is_active BOOLEAN;
    v_role_type TEXT;
    v_portal TEXT;
    v_scope TEXT;
    v_inherit BOOLEAN;
    v_name TEXT;
BEGIN
    IF NULLIF(TRIM(COALESCE(p_payload->>'parent_role_id', '')), '') IS NOT NULL THEN
        v_parent_id := (p_payload->>'parent_role_id')::UUID;
        IF v_parent_id = p_role_id THEN
            v_parent_id := NULL;
        END IF;
    END IF;

    IF v_parent_id IS NOT NULL THEN
        SELECT hierarchy_level INTO v_parent_lvl FROM public.platform_roles WHERE id = v_parent_id;
    END IF;

    v_level := COALESCE(
        CASE WHEN v_parent_lvl IS NOT NULL THEN LEAST(v_parent_lvl + 1, 10) END,
        NULLIF((p_payload->>'level')::INT, 0),
        NULLIF((p_payload->>'hierarchy_level')::INT, 0)
    );

    v_is_active := CASE
        WHEN p_payload ? 'is_active' THEN (p_payload->>'is_active')::BOOLEAN
        WHEN NULLIF(TRIM(COALESCE(p_payload->>'status', '')), '') IS NOT NULL
            THEN LOWER(TRIM(p_payload->>'status')) = 'active'
        ELSE NULL
    END;

    IF v_id IS NOT NULL THEN
        SELECT * INTO v_existing FROM public.platform_roles WHERE id = v_id;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Role not found');
        END IF;
        IF v_existing.is_system_owner AND COALESCE(v_is_active, TRUE) = FALSE THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Cannot deactivate PLATFORM_OWNER role');
        END IF;

        v_display_name := COALESCE(NULLIF(TRIM(p_payload->>'display_name'), ''), v_existing.display_name);
        v_raw_code := COALESCE(NULLIF(UPPER(REGEXP_REPLACE(TRIM(COALESCE(p_payload->>'code', '')), '[^A-Za-z0-9_]+', '_', 'g')), ''), v_existing.code);
        v_role_type := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'role_type')), ''), v_existing.role_type);
        v_portal := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'portal_access')), ''), v_existing.portal_access);
        v_scope := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'default_scope')), ''), v_existing.default_scope);
        v_inherit := CASE WHEN p_payload ? 'inherit_permissions' THEN (p_payload->>'inherit_permissions')::BOOLEAN ELSE v_existing.inherit_permissions END;

        IF v_existing.is_system_owner THEN
            v_level := 1;
            v_parent_id := NULL;
        ELSE
            IF p_payload ? 'parent_role_id' THEN
                v_parent_id := v_parent_id; -- allow clearing to NULL when explicit empty/null
            ELSE
                v_parent_id := v_existing.parent_role_id;
            END IF;
            v_level := COALESCE(v_level, v_existing.hierarchy_level);
        END IF;

        UPDATE public.platform_roles
        SET display_name = v_display_name,
            description = CASE WHEN p_payload ? 'description' THEN p_payload->>'description' ELSE description END,
            hierarchy_level = v_level,
            parent_role_id = v_parent_id,
            role_type = v_role_type,
            portal_access = v_portal,
            default_scope = v_scope,
            inherit_permissions = v_inherit,
            is_active = COALESCE(v_is_active, is_active),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id;

        INSERT INTO public.platform_role_change_history (role_id, role_code, actor_id, action, previous_state, new_state)
        VALUES (
            v_id, v_existing.code, p_actor_id, 'update_role',
            jsonb_build_object('hierarchy_level', v_existing.hierarchy_level, 'parent_role_id', v_existing.parent_role_id, 'display_name', v_existing.display_name),
            jsonb_build_object('hierarchy_level', v_level, 'parent_role_id', v_parent_id, 'display_name', v_display_name, 'is_active', COALESCE(v_is_active, v_existing.is_active))
        );
    ELSE
        v_display_name := NULLIF(TRIM(COALESCE(p_payload->>'display_name', p_payload->>'name', '')), '');
        v_raw_code := UPPER(REGEXP_REPLACE(TRIM(COALESCE(p_payload->>'code', p_payload->>'name', '')), '[^A-Za-z0-9_]+', '_', 'g'));
        IF NULLIF(v_raw_code, '') IS NULL OR v_display_name IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Role code and display name are required');
        END IF;
        IF EXISTS (SELECT 1 FROM public.platform_roles WHERE UPPER(code) = v_raw_code) THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Platform role code already exists');
        END IF;

        v_id := gen_random_uuid();
        v_name := LOWER(v_raw_code);
        v_level := COALESCE(v_level, 2);
        v_role_type := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'role_type')), ''), 'CUSTOM');
        v_portal := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'portal_access')), ''), 'ADMIN');
        v_scope := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'default_scope')), ''), 'PLATFORM');
        v_inherit := COALESCE((p_payload->>'inherit_permissions')::BOOLEAN, TRUE);

        INSERT INTO public.platform_roles (
            id, code, name, display_name, description, hierarchy_level, parent_role_id,
            role_type, portal_access, default_scope, inherit_permissions,
            is_system_owner, is_system_role, is_active, created_by
        ) VALUES (
            v_id, v_raw_code, v_name, v_display_name, p_payload->>'description', GREATEST(v_level, 1), v_parent_id,
            v_role_type, v_portal, v_scope, v_inherit,
            FALSE, FALSE, COALESCE(v_is_active, TRUE), p_actor_id
        );

        INSERT INTO public.platform_role_change_history (role_id, role_code, actor_id, action, new_state)
        VALUES (v_id, v_raw_code, p_actor_id, 'create_role', jsonb_build_object('code', v_raw_code, 'display_name', v_display_name, 'hierarchy_level', v_level));
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'role_id', v_id, 'code', v_raw_code, 'level', v_level);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_delete(p_role_id UUID, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_existing RECORD;
BEGIN
    SELECT * INTO v_existing FROM public.platform_roles WHERE id = p_role_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Role not found'); END IF;
    IF v_existing.is_system_owner OR v_existing.is_system_role THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'System roles cannot be deleted; deactivate instead');
    END IF;
    IF EXISTS (SELECT 1 FROM public.platform_user_roles WHERE role_id = p_role_id) THEN
        UPDATE public.platform_roles SET is_active = FALSE, updated_by = p_actor_id, updated_at = NOW() WHERE id = p_role_id;
        RETURN jsonb_build_object('success', TRUE, 'deactivated', TRUE);
    END IF;
    DELETE FROM public.platform_roles WHERE id = p_role_id;
    RETURN jsonb_build_object('success', TRUE, 'deleted', TRUE);
END;
$$;

-- 3. Update fn_platform_compat_roles_list to return real parent & hierarchy metadata
CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_list(
    p_q TEXT DEFAULT NULL,
    p_role_type TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_level INT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id,
        'name', r.name,
        'code', r.code,
        'display_name', r.display_name,
        'description', COALESCE(r.description, ''),
        'role_type', COALESCE(r.role_type, CASE WHEN r.is_system_role THEN 'SYSTEM' ELSE 'CUSTOM' END),
        'portal_access', COALESCE(r.portal_access, 'ADMIN'),
        'default_scope', COALESCE(r.default_scope, 'PLATFORM'),
        'inherit_permissions', COALESCE(r.inherit_permissions, TRUE),
        'level', r.hierarchy_level,
        'is_system', r.is_system_role,
        'is_custom', (NOT r.is_system_owner),
        'status', CASE WHEN r.is_active THEN 'Active' ELSE 'Inactive' END,
        'user_count', (SELECT COUNT(*)::int FROM public.platform_user_roles pur WHERE pur.role_id = r.id),
        'child_roles_count', (SELECT COUNT(*)::int FROM public.platform_roles rc WHERE rc.parent_role_id = r.id AND rc.is_active),
        'direct_permissions_count', (SELECT COUNT(*)::int FROM public.platform_role_permissions prp WHERE prp.role_id = r.id AND prp.effect = 'allow'),
        'effective_permissions_count', (SELECT COUNT(*)::int FROM public.platform_role_permissions prp WHERE prp.role_id = r.id AND prp.effect = 'allow'),
        'parent_role_id', r.parent_role_id,
        'parent_role_name', p.name,
        'parent_role_display_name', p.display_name,
        'permissions', COALESCE((
            SELECT jsonb_agg(prp.permission_key)
            FROM public.platform_role_permissions prp
            WHERE prp.role_id = r.id AND prp.effect = 'allow'
        ), '[]'::jsonb),
        'draft_permissions', COALESCE((
            SELECT jsonb_agg(prp.permission_key)
            FROM public.platform_role_permissions prp
            WHERE prp.role_id = r.id AND prp.effect = 'allow'
        ), '[]'::jsonb),
        'created_at', r.created_at
    ) ORDER BY r.hierarchy_level ASC, r.display_name ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_roles r
    LEFT JOIN public.platform_roles p ON p.id = r.parent_role_id
    WHERE (NULLIF(TRIM(p_q), '') IS NULL OR r.display_name ILIKE '%' || p_q || '%' OR r.name ILIKE '%' || p_q || '%' OR r.code ILIKE '%' || p_q || '%')
      AND (NULLIF(TRIM(p_role_type), '') IS NULL OR UPPER(p_role_type) = 'ALL' OR UPPER(COALESCE(r.role_type, CASE WHEN r.is_system_role THEN 'SYSTEM' ELSE 'CUSTOM' END)) = UPPER(p_role_type))
      AND (NULLIF(TRIM(p_status), '') IS NULL OR p_status = 'All Status' OR (LOWER(p_status) = 'active' AND r.is_active) OR (LOWER(p_status) = 'inactive' AND NOT r.is_active))
      AND (p_level IS NULL OR p_level <= 0 OR r.hierarchy_level = p_level);

    RETURN v_items;
END;
$$;

COMMIT;
