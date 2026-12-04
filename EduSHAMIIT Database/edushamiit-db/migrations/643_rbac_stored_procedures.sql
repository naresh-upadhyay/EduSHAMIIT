-- ============================================================================
-- Migration 643: Enterprise Dynamic RBAC Stored Procedures (fn_rbac_*)
-- Description: Moves all RBAC catalog, hierarchy traversal (honoring
--              inherit_permissions), DENY > ALLOW resolution, draft/publish/
--              discard/clone/rollback/simulate, and user-override queries into
--              PostgreSQL functions.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Hierarchical & Flat Catalog Reader
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_get_catalog(
    p_portal TEXT DEFAULT NULL,
    p_module_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'items', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'permission_key', c.permission_key,
                'module_id', c.module_id,
                'module_name', c.module_name,
                'portal', c.portal,
                'pillar', c.pillar,
                'screen_key', c.screen_key,
                'tab_key', c.tab_key,
                'feature_key', c.feature_key,
                'resource_type', c.resource_type,
                'action', c.action,
                'label', c.label,
                'description', c.description,
                'route_pattern', c.route_pattern,
                'parent_key', c.parent_key,
                'display_order', c.display_order,
                'is_sensitive', c.is_sensitive,
                'available_scopes', to_jsonb(c.available_scopes)
            ) ORDER BY c.display_order, c.permission_key)
            FROM public.rbac_permission_catalog c
            WHERE (p_portal IS NULL OR UPPER(c.portal) = UPPER(p_portal))
              AND (p_module_id IS NULL OR c.module_id = p_module_id)
        ), '[]'::jsonb),
        'total_count', (
            SELECT COUNT(*)
            FROM public.rbac_permission_catalog c
            WHERE (p_portal IS NULL OR UPPER(c.portal) = UPPER(p_portal))
              AND (p_module_id IS NULL OR c.module_id = p_module_id)
        )
    );
$$;

-- ----------------------------------------------------------------------------
-- 2. Effective Runtime Permission Resolver (Role Hierarchy + User Overrides)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_get_effective_permissions(
    p_user_id UUID DEFAULT NULL,
    p_school_id UUID DEFAULT NULL,
    p_role_name TEXT DEFAULT NULL,
    p_role_id UUID DEFAULT NULL,
    p_use_draft BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_prof_role TEXT := NULL;
    v_prof_role_id UUID := NULL;
    v_prof_school_id UUID := NULL;
    v_role RECORD;
    v_eff_school UUID := p_school_id;
    v_school_toggles JSONB := '{}'::jsonb;
    v_is_root BOOLEAN := FALSE;
    v_bypass_toggles BOOLEAN := FALSE;
    v_allowed TEXT[] := ARRAY[]::text[];
    v_denied TEXT[] := ARRAY[]::text[];
    v_scopes JSONB := '{}'::jsonb;
    v_screens TEXT[] := ARRAY[]::text[];
    v_tabs TEXT[] := ARRAY[]::text[];
    v_features TEXT[] := ARRAY[]::text[];
    v_routes TEXT[] := ARRAY[]::text[];
    v_crud JSONB := '{}'::jsonb;
    v_perm_version INT := 1;
    v_role_found BOOLEAN := FALSE;
BEGIN
    IF p_user_id IS NOT NULL THEN
        SELECT school_id, role, role_id
        INTO v_prof_school_id, v_prof_role, v_prof_role_id
        FROM public.profiles
        WHERE id = p_user_id
        LIMIT 1;
        v_eff_school := COALESCE(p_school_id, v_prof_school_id);
    END IF;

    IF p_role_id IS NOT NULL THEN
        SELECT * INTO v_role FROM public.app_roles WHERE id = p_role_id LIMIT 1;
        v_role_found := FOUND;
    ELSIF v_prof_role_id IS NOT NULL THEN
        SELECT * INTO v_role FROM public.app_roles WHERE id = v_prof_role_id LIMIT 1;
        v_role_found := FOUND;
    END IF;

    IF NOT v_role_found AND COALESCE(p_role_name, v_prof_role) IS NOT NULL THEN
        SELECT * INTO v_role
        FROM public.app_roles r
        WHERE LOWER(r.name) = LOWER(COALESCE(p_role_name, v_prof_role))
          AND (r.school_id = v_eff_school OR r.school_id IS NULL)
        ORDER BY (r.school_id IS NOT NULL) DESC
        LIMIT 1;
        v_role_found := FOUND;
    END IF;

    IF NOT v_role_found THEN
        RETURN jsonb_build_object(
            'role_id', NULL,
            'role_name', COALESCE(p_role_name, v_prof_role, 'unknown'),
            'is_system_root', FALSE,
            'portal_access', ARRAY['ADMIN']::text[],
            'default_scope', 'SELF',
            'perm_version', 1,
            'allowed_keys', '[]'::jsonb,
            'denied_keys', '[]'::jsonb,
            'scopes_by_key', '{}'::jsonb,
            'screens', '[]'::jsonb,
            'tabs', '[]'::jsonb,
            'features', '[]'::jsonb,
            'routes', '[]'::jsonb,
            'crud', '{}'::jsonb
        );
    END IF;

    v_is_root := COALESCE(v_role.is_system_root, FALSE) OR LOWER(v_role.name) = 'super_admin';
    v_perm_version := COALESCE(v_role.perm_version, 1);

    IF v_eff_school IS NOT NULL THEN
        SELECT COALESCE(module_toggles, '{}'::jsonb)
        INTO v_school_toggles
        FROM public.schools
        WHERE id = v_eff_school
        LIMIT 1;
    END IF;

    -- Walk role hierarchy: depth 0 is the direct role; ancestors only included if current link has inherit_permissions = TRUE
    WITH RECURSIVE role_chain AS (
        SELECT r.id, r.parent_role_id, r.inherit_permissions, 0 AS depth, ARRAY[r.id] AS visited
        FROM public.app_roles r
        WHERE r.id = v_role.id
        UNION ALL
        SELECT p.id, p.parent_role_id, p.inherit_permissions, rc.depth + 1, rc.visited || p.id
        FROM public.app_roles p
        JOIN role_chain rc ON p.id = rc.parent_role_id
        WHERE COALESCE(rc.inherit_permissions, TRUE) = TRUE
          AND COALESCE(p.is_system_root, FALSE) = FALSE
          AND p.status = 'Active'
          AND NOT (p.id = ANY(rc.visited))
          AND rc.depth < 12
    ),
    role_entries AS (
        SELECT
            rp.permission_key,
            rp.effect,
            rp.scope_level,
            rc.depth
        FROM role_chain rc
        JOIN public.rbac_role_permissions rp
          ON rp.role_id = rc.id
         AND rp.is_draft = p_use_draft
    ),
    -- For each permission_key from roles: closest depth wins, EXCEPT if any level sets explicit deny (DENY > ALLOW across inherited chain, or direct level overrides unless locked)
    -- Specifically: if depth=0 exists, depth=0 governs; otherwise among inherited ancestors (depth > 0), DENY beats ALLOW, closest depth breaks ties.
    direct_or_inherited AS (
        SELECT DISTINCT ON (re.permission_key)
            re.permission_key,
            re.effect,
            re.scope_level
        FROM role_entries re
        ORDER BY
            re.permission_key,
            (re.depth = 0) DESC,
            (re.effect = 'deny') DESC,
            re.depth ASC
    ),
    user_ovr AS (
        SELECT
            uo.permission_key,
            uo.effect,
            COALESCE(uo.scope_level, 'INSTITUTE') AS scope_level
        FROM public.rbac_user_overrides uo
        WHERE p_user_id IS NOT NULL
          AND uo.user_id = p_user_id
          AND (uo.school_id IS NULL OR uo.school_id = v_eff_school)
          AND (uo.expires_at IS NULL OR uo.expires_at > NOW())
    ),
    merged AS (
        SELECT
            c.permission_key,
            c.module_id,
            c.resource_type,
            c.screen_key,
            c.action,
            c.route_pattern,
            COALESCE(uo.effect, CASE WHEN v_is_root THEN 'allow' ELSE doi.effect END) AS final_effect,
            COALESCE(uo.scope_level, doi.scope_level, v_role.default_scope, 'INSTITUTE') AS final_scope
        FROM public.rbac_permission_catalog c
        LEFT JOIN direct_or_inherited doi ON doi.permission_key = c.permission_key
        LEFT JOIN user_ovr uo ON uo.permission_key = c.permission_key
        LEFT JOIN public.modules m ON m.id = c.module_id
        WHERE (v_is_root OR doi.effect IS NOT NULL OR uo.effect IS NOT NULL)
          AND (
              v_is_root
              OR c.module_id IN ('dashboard', 'roles_permissions', 'platform', 'my_profile')
              OR (
                  COALESCE(m.is_enabled, TRUE) = TRUE
                  AND COALESCE((v_school_toggles ->> c.module_id)::boolean, TRUE) = TRUE
              )
          )
    )
    SELECT
        COALESCE(ARRAY_AGG(permission_key) FILTER (WHERE final_effect = 'allow'), ARRAY[]::text[]),
        COALESCE(ARRAY_AGG(permission_key) FILTER (WHERE final_effect = 'deny'), ARRAY[]::text[]),
        COALESCE(jsonb_object_agg(permission_key, final_scope) FILTER (WHERE final_effect = 'allow'), '{}'::jsonb),
        COALESCE(ARRAY_AGG(permission_key) FILTER (WHERE final_effect = 'allow' AND resource_type = 'SCREEN'), ARRAY[]::text[]),
        COALESCE(ARRAY_AGG(permission_key) FILTER (WHERE final_effect = 'allow' AND resource_type = 'TAB'), ARRAY[]::text[]),
        COALESCE(ARRAY_AGG(permission_key) FILTER (WHERE final_effect = 'allow' AND resource_type = 'FEATURE'), ARRAY[]::text[]),
        COALESCE(ARRAY_AGG(DISTINCT route_pattern) FILTER (WHERE final_effect = 'allow' AND resource_type = 'SCREEN' AND route_pattern IS NOT NULL), ARRAY[]::text[])
    INTO v_allowed, v_denied, v_scopes, v_screens, v_tabs, v_features, v_routes
    FROM merged;

    -- Aggregate CRUD map per screen/module for quick client checks: {"module.screen": ["create","read",...]}
    SELECT COALESCE(jsonb_object_agg(grp_key, actions_arr), '{}'::jsonb)
    INTO v_crud
    FROM (
        SELECT
            c.module_id || '.' || c.screen_key AS grp_key,
            jsonb_agg(c.action ORDER BY c.action) AS actions_arr
        FROM public.rbac_permission_catalog c
        WHERE c.resource_type = 'CRUD'
          AND c.permission_key = ANY(v_allowed)
        GROUP BY 1
    ) t;

    RETURN jsonb_build_object(
        'role_id', v_role.id,
        'role_name', v_role.name,
        'role_code', v_role.code,
        'display_name', COALESCE(v_role.display_name, v_role.name),
        'is_system_root', v_is_root,
        'inherit_permissions', COALESCE(v_role.inherit_permissions, TRUE),
        'portal_access', to_jsonb(COALESCE(v_role.portal_access, ARRAY['ADMIN']::text[])),
        'default_scope', COALESCE(v_role.default_scope, 'INSTITUTE'),
        'perm_version', v_perm_version,
        'allowed_keys', to_jsonb(v_allowed),
        'denied_keys', to_jsonb(v_denied),
        'scopes_by_key', v_scopes,
        'screens', to_jsonb(v_screens),
        'tabs', to_jsonb(v_tabs),
        'features', to_jsonb(v_features),
        'routes', to_jsonb(v_routes),
        'crud', v_crud
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. Single Permission Check Helper
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_check_permission(
    p_user_id UUID,
    p_permission_key TEXT,
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_eff JSONB;
    v_allowed BOOLEAN := FALSE;
    v_scope TEXT := 'SELF';
BEGIN
    v_eff := public.fn_rbac_get_effective_permissions(p_user_id, p_school_id, NULL, NULL, FALSE);
    IF COALESCE((v_eff ->> 'is_system_root')::boolean, FALSE) THEN
        RETURN jsonb_build_object('allowed', TRUE, 'scope_level', 'ALL_INSTITUTES', 'reason', 'system_root');
    END IF;

    v_allowed := EXISTS (
        SELECT 1
        FROM jsonb_array_elements_text(COALESCE(v_eff -> 'allowed_keys', '[]'::jsonb)) x
        WHERE x = p_permission_key
    );
    v_scope := COALESCE(v_eff -> 'scopes_by_key' ->> p_permission_key, v_eff ->> 'default_scope', 'INSTITUTE');

    RETURN jsonb_build_object(
        'allowed', v_allowed,
        'scope_level', v_scope,
        'reason', CASE WHEN v_allowed THEN 'granted' ELSE 'denied' END
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 4. Detailed Role Matrix (Published, Draft, Inherited Provenance)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_get_role_matrix(
    p_role_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_role RECORD;
    v_items JSONB := '[]'::jsonb;
    v_pending_count INT := 0;
BEGIN
    SELECT * INTO v_role FROM public.app_roles WHERE id = p_role_id LIMIT 1;
    IF v_role.id IS NULL THEN
        RETURN jsonb_build_object('error', 'Role not found');
    END IF;

    WITH RECURSIVE ancestors AS (
        SELECT r.id, r.name, r.display_name, r.parent_role_id, r.inherit_permissions, 0 AS depth, ARRAY[r.id] AS visited
        FROM public.app_roles r
        WHERE r.id = v_role.id
        UNION ALL
        SELECT p.id, p.name, p.display_name, p.parent_role_id, p.inherit_permissions, a.depth + 1, a.visited || p.id
        FROM public.app_roles p
        JOIN ancestors a ON p.id = a.parent_role_id
        WHERE COALESCE(a.inherit_permissions, TRUE) = TRUE
          AND COALESCE(p.is_system_root, FALSE) = FALSE
          AND NOT (p.id = ANY(a.visited))
          AND a.depth < 12
    ),
    inh AS (
        SELECT DISTINCT ON (rp.permission_key)
            rp.permission_key,
            rp.effect AS inherited_effect,
            rp.scope_level AS inherited_scope,
            COALESCE(a.display_name, a.name) AS inherited_from
        FROM ancestors a
        JOIN public.rbac_role_permissions rp
          ON rp.role_id = a.id AND rp.is_draft = FALSE
        WHERE a.depth > 0
        ORDER BY rp.permission_key, (rp.effect = 'deny') DESC, a.depth ASC
    ),
    pub AS (
        SELECT permission_key, effect, scope_level
        FROM public.rbac_role_permissions
        WHERE role_id = v_role.id AND is_draft = FALSE
    ),
    drf AS (
        SELECT permission_key, effect, scope_level
        FROM public.rbac_role_permissions
        WHERE role_id = v_role.id AND is_draft = TRUE
    ),
    joined AS (
        SELECT
            c.*,
            pub.effect AS published_effect,
            pub.scope_level AS published_scope,
            drf.effect AS draft_effect,
            drf.scope_level AS draft_scope,
            inh.inherited_effect,
            inh.inherited_scope,
            inh.inherited_from,
            CASE
                WHEN COALESCE(v_role.is_system_root, FALSE) OR LOWER(v_role.name) = 'super_admin' THEN 'allow'
                ELSE COALESCE(drf.effect, inh.inherited_effect, 'not_set')
            END AS effective_draft_effect,
            COALESCE(drf.scope_level, inh.inherited_scope, v_role.default_scope, 'INSTITUTE') AS effective_draft_scope,
            (
                COALESCE(pub.effect, 'inherit') IS DISTINCT FROM COALESCE(drf.effect, 'inherit')
                OR COALESCE(pub.scope_level, '') IS DISTINCT FROM COALESCE(drf.scope_level, '')
            ) AS has_draft_change
        FROM public.rbac_permission_catalog c
        LEFT JOIN pub ON pub.permission_key = c.permission_key
        LEFT JOIN drf ON drf.permission_key = c.permission_key
        LEFT JOIN inh ON inh.permission_key = c.permission_key
    )
    SELECT
        COALESCE(jsonb_agg(jsonb_build_object(
            'permission_key', permission_key,
            'module_id', module_id,
            'module_name', module_name,
            'portal', portal,
            'pillar', pillar,
            'screen_key', screen_key,
            'tab_key', tab_key,
            'feature_key', feature_key,
            'resource_type', resource_type,
            'action', action,
            'label', label,
            'route_pattern', route_pattern,
            'parent_key', parent_key,
            'is_sensitive', is_sensitive,
            'available_scopes', to_jsonb(available_scopes),
            'published_effect', COALESCE(published_effect, 'inherit'),
            'published_scope', published_scope,
            'draft_effect', COALESCE(draft_effect, 'inherit'),
            'draft_scope', draft_scope,
            'inherited_effect', inherited_effect,
            'inherited_scope', inherited_scope,
            'inherited_from', inherited_from,
            'effective_effect', effective_draft_effect,
            'effective_scope', effective_draft_scope,
            'has_draft_change', has_draft_change
        ) ORDER BY display_order, permission_key), '[]'::jsonb),
        COUNT(*) FILTER (WHERE has_draft_change)
    INTO v_items, v_pending_count
    FROM joined;

    RETURN jsonb_build_object(
        'role', jsonb_build_object(
            'id', v_role.id,
            'name', v_role.name,
            'display_name', COALESCE(v_role.display_name, v_role.name),
            'code', v_role.code,
            'description', v_role.description,
            'status', v_role.status,
            'role_type', v_role.role_type,
            'is_custom', v_role.is_custom,
            'is_system_root', COALESCE(v_role.is_system_root, FALSE),
            'level', v_role.level,
            'parent_role_id', v_role.parent_role_id,
            'inherit_permissions', COALESCE(v_role.inherit_permissions, TRUE),
            'portal_access', to_jsonb(COALESCE(v_role.portal_access, ARRAY['ADMIN']::text[])),
            'default_scope', COALESCE(v_role.default_scope, 'INSTITUTE'),
            'school_id', v_role.school_id,
            'perm_version', COALESCE(v_role.perm_version, 1)
        ),
        'pending_changes_count', v_pending_count,
        'matrix', v_items
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 5. Save Role Draft Matrix (Atomic Delta Update + Legacy Sync)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_save_role_draft(
    p_role_id UUID,
    p_entries JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_item JSONB;
    v_key TEXT;
    v_effect TEXT;
    v_scope TEXT;
    v_draft_arr TEXT[];
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.app_roles WHERE id = p_role_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Role not found');
    END IF;

    FOR v_item IN SELECT * FROM jsonb_array_elements(COALESCE(p_entries, '[]'::jsonb)) LOOP
        v_key := v_item ->> 'permission_key';
        v_effect := LOWER(COALESCE(v_item ->> 'effect', 'inherit'));
        v_scope := COALESCE(NULLIF(TRIM(v_item ->> 'scope_level'), ''), 'INSTITUTE');

        IF v_key IS NULL OR NOT EXISTS (SELECT 1 FROM public.rbac_permission_catalog WHERE permission_key = v_key) THEN
            CONTINUE;
        END IF;

        IF v_effect IN ('inherit', 'not_set', 'none', '') THEN
            DELETE FROM public.rbac_role_permissions
            WHERE role_id = p_role_id AND permission_key = v_key AND is_draft = TRUE;
        ELSIF v_effect IN ('allow', 'deny') THEN
            INSERT INTO public.rbac_role_permissions (
                role_id, permission_key, effect, scope_level, is_draft, updated_by, updated_at
            ) VALUES (
                p_role_id, v_key, v_effect, v_scope, TRUE, p_actor_id, NOW()
            )
            ON CONFLICT (role_id, permission_key, is_draft) DO UPDATE SET
                effect = EXCLUDED.effect,
                scope_level = EXCLUDED.scope_level,
                updated_by = EXCLUDED.updated_by,
                updated_at = NOW();
        END IF;
    END LOOP;

    -- Keep app_roles.draft_permissions synced for summary counts
    SELECT COALESCE(ARRAY_AGG(permission_key || ':' || effect || ':' || scope_level ORDER BY permission_key), ARRAY[]::text[])
    INTO v_draft_arr
    FROM public.rbac_role_permissions
    WHERE role_id = p_role_id AND is_draft = TRUE;

    UPDATE public.app_roles
    SET draft_permissions = v_draft_arr,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_role_id;

    RETURN jsonb_build_object('success', TRUE, 'draft_count', array_length(v_draft_arr, 1));
END;
$$;

-- ----------------------------------------------------------------------------
-- 6. Publish Draft Permissions + Snapshot Version + Increment perm_version
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_publish_role(
    p_role_id UUID,
    p_actor_id UUID DEFAULT NULL,
    p_note TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_role RECORD;
    v_next_ver INT;
    v_pub_arr TEXT[];
    v_snapshot JSONB;
BEGIN
    SELECT * INTO v_role FROM public.app_roles WHERE id = p_role_id LIMIT 1;
    IF v_role.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Role not found');
    END IF;

    -- Replace published rows with current draft rows
    DELETE FROM public.rbac_role_permissions
    WHERE role_id = p_role_id AND is_draft = FALSE;

    INSERT INTO public.rbac_role_permissions (
        role_id, permission_key, effect, scope_level, is_draft, conditions, updated_by, updated_at
    )
    SELECT
        role_id, permission_key, effect, scope_level, FALSE, conditions, p_actor_id, NOW()
    FROM public.rbac_role_permissions
    WHERE role_id = p_role_id AND is_draft = TRUE;

    SELECT COALESCE(ARRAY_AGG(permission_key || ':' || effect || ':' || scope_level ORDER BY permission_key), ARRAY[]::text[])
    INTO v_pub_arr
    FROM public.rbac_role_permissions
    WHERE role_id = p_role_id AND is_draft = FALSE;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'permission_key', permission_key,
        'effect', effect,
        'scope_level', scope_level
    ) ORDER BY permission_key), '[]'::jsonb)
    INTO v_snapshot
    FROM public.rbac_role_permissions
    WHERE role_id = p_role_id AND is_draft = FALSE;

    v_next_ver := COALESCE(v_role.perm_version, 1) + 1;

    UPDATE public.app_roles
    SET permissions = v_pub_arr,
        draft_permissions = v_pub_arr,
        perm_version = v_next_ver,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_role_id;

    INSERT INTO public.rbac_role_versions (role_id, school_id, version_num, snapshot, published_by, note)
    VALUES (p_role_id, v_role.school_id, v_next_ver, v_snapshot, p_actor_id, COALESCE(p_note, 'Published permission changes'));

    RETURN jsonb_build_object(
        'success', TRUE,
        'perm_version', v_next_ver,
        'published_count', COALESCE(array_length(v_pub_arr, 1), 0)
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 7. Discard Draft Changes (Revert Draft to Published)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_discard_draft(
    p_role_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_pub_arr TEXT[];
BEGIN
    DELETE FROM public.rbac_role_permissions
    WHERE role_id = p_role_id AND is_draft = TRUE;

    INSERT INTO public.rbac_role_permissions (
        role_id, permission_key, effect, scope_level, is_draft, conditions, updated_by, updated_at
    )
    SELECT role_id, permission_key, effect, scope_level, TRUE, conditions, p_actor_id, NOW()
    FROM public.rbac_role_permissions
    WHERE role_id = p_role_id AND is_draft = FALSE;

    SELECT COALESCE(ARRAY_AGG(permission_key || ':' || effect || ':' || scope_level ORDER BY permission_key), ARRAY[]::text[])
    INTO v_pub_arr
    FROM public.rbac_role_permissions
    WHERE role_id = p_role_id AND is_draft = FALSE;

    UPDATE public.app_roles
    SET draft_permissions = v_pub_arr,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_role_id;

    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- ----------------------------------------------------------------------------
-- 8. Clone Role (Including Screen/Tab/Feature/CRUD/Scope Matrix)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_clone_role(
    p_source_role_id UUID,
    p_target_school_id UUID DEFAULT NULL,
    p_new_name TEXT DEFAULT NULL,
    p_new_display_name TEXT DEFAULT NULL,
    p_new_code TEXT DEFAULT NULL,
    p_description TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_src RECORD;
    v_new_id UUID := gen_random_uuid();
    v_name TEXT;
    v_display TEXT;
    v_code TEXT;
BEGIN
    SELECT * INTO v_src FROM public.app_roles WHERE id = p_source_role_id LIMIT 1;
    IF v_src.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Source role not found');
    END IF;

    v_name := LOWER(REGEXP_REPLACE(TRIM(COALESCE(p_new_name, v_src.name || '_copy_' || SUBSTRING(v_new_id::text, 1, 4))), '\s+', '_', 'g'));
    v_display := TRIM(COALESCE(p_new_display_name, COALESCE(v_src.display_name, v_src.name) || ' (Copy)'));
    v_code := UPPER(REGEXP_REPLACE(TRIM(COALESCE(p_new_code, v_name)), '[^A-Za-z0-9_]+', '_', 'g'));

    INSERT INTO public.app_roles (
        id, name, display_name, code, description, permissions, draft_permissions,
        is_custom, status, parent_role_id, level, role_type, inherit_permissions,
        school_id, portal_access, default_scope, is_system_root, created_by, updated_by
    ) VALUES (
        v_new_id, v_name, v_display, v_code,
        COALESCE(p_description, v_src.description),
        v_src.permissions, v_src.permissions,
        TRUE, 'Active', v_src.parent_role_id, COALESCE(v_src.level, 3), 'CUSTOM',
        COALESCE(v_src.inherit_permissions, TRUE),
        COALESCE(p_target_school_id, v_src.school_id),
        COALESCE(v_src.portal_access, ARRAY['ADMIN']::text[]),
        COALESCE(v_src.default_scope, 'INSTITUTE'),
        FALSE,
        p_actor_id, p_actor_id
    );

    INSERT INTO public.rbac_role_permissions (
        role_id, permission_key, effect, scope_level, is_draft, conditions, updated_by
    )
    SELECT v_new_id, permission_key, effect, scope_level, d.is_draft, conditions, p_actor_id
    FROM public.rbac_role_permissions rp
    CROSS JOIN (VALUES (false), (true)) AS d(is_draft)
    WHERE rp.role_id = p_source_role_id AND rp.is_draft = FALSE
    ON CONFLICT (role_id, permission_key, is_draft) DO NOTHING;

    RETURN jsonb_build_object('success', TRUE, 'id', v_new_id, 'name', v_name, 'code', v_code);
END;
$$;

-- ----------------------------------------------------------------------------
-- 9. Rollback Role to a Historical Published Version
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_rollback_role_version(
    p_role_id UUID,
    p_version_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_ver RECORD;
    v_item JSONB;
BEGIN
    SELECT * INTO v_ver
    FROM public.rbac_role_versions
    WHERE id = p_version_id AND role_id = p_role_id
    LIMIT 1;
    IF v_ver.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Version snapshot not found');
    END IF;

    DELETE FROM public.rbac_role_permissions WHERE role_id = p_role_id AND is_draft = TRUE;
    FOR v_item IN SELECT * FROM jsonb_array_elements(COALESCE(v_ver.snapshot, '[]'::jsonb)) LOOP
        INSERT INTO public.rbac_role_permissions (
            role_id, permission_key, effect, scope_level, is_draft, updated_by
        ) VALUES (
            p_role_id,
            v_item ->> 'permission_key',
            COALESCE(v_item ->> 'effect', 'allow'),
            COALESCE(v_item ->> 'scope_level', 'INSTITUTE'),
            TRUE,
            p_actor_id
        ) ON CONFLICT (role_id, permission_key, is_draft) DO NOTHING;
    END LOOP;

    RETURN public.fn_rbac_publish_role(p_role_id, p_actor_id, 'Rolled back to version #' || v_ver.version_num);
END;
$$;

-- ----------------------------------------------------------------------------
-- 10. Simulate Any Role (Preview Screens, Tabs, Features & CRUD)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_simulate_role(
    p_role_id UUID,
    p_school_id UUID DEFAULT NULL,
    p_use_draft BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT public.fn_rbac_get_effective_permissions(NULL, p_school_id, NULL, p_role_id, p_use_draft);
$$;

-- ----------------------------------------------------------------------------
-- 11. Tenant-Scoped Role Listing with User & Pending Diff Counts
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_list_roles_scoped(
    p_school_id UUID DEFAULT NULL,
    p_include_global BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    WITH user_counts AS (
        SELECT
            COALESCE(p.role_id::text, LOWER(p.role)) AS key_match,
            p.role_id,
            LOWER(p.role) AS role_lower,
            COUNT(*)::INT AS cnt
        FROM public.profiles p
        WHERE p_school_id IS NULL OR p.school_id = p_school_id
        GROUP BY 1, 2, 3
    ),
    perm_stats AS (
        SELECT
            rp.role_id,
            COUNT(*) FILTER (WHERE rp.is_draft = FALSE AND rp.effect = 'allow')::INT AS published_allow_count,
            COUNT(*) FILTER (WHERE rp.is_draft = TRUE AND rp.effect = 'allow')::INT AS draft_allow_count
        FROM public.rbac_role_permissions rp
        GROUP BY rp.role_id
    ),
    pending_diffs AS (
        SELECT
            r.id AS role_id,
            EXISTS (
                SELECT 1
                FROM (
                    SELECT permission_key, effect, scope_level FROM public.rbac_role_permissions WHERE role_id = r.id AND is_draft = FALSE
                ) pub
                FULL OUTER JOIN (
                    SELECT permission_key, effect, scope_level FROM public.rbac_role_permissions WHERE role_id = r.id AND is_draft = TRUE
                ) drf ON pub.permission_key = drf.permission_key
                WHERE COALESCE(pub.effect, '') IS DISTINCT FROM COALESCE(drf.effect, '')
                   OR COALESCE(pub.scope_level, '') IS DISTINCT FROM COALESCE(drf.scope_level, '')
            ) AS has_pending
        FROM public.app_roles r
    ),
    child_counts AS (
        SELECT parent_role_id, COUNT(*)::INT AS cnt
        FROM public.app_roles
        WHERE parent_role_id IS NOT NULL
        GROUP BY parent_role_id
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id,
        'name', r.name,
        'display_name', COALESCE(r.display_name, INITCAP(REPLACE(r.name, '_', ' '))),
        'code', r.code,
        'description', r.description,
        'status', COALESCE(r.status, 'Active'),
        'role_type', COALESCE(r.role_type, CASE WHEN r.is_custom THEN 'CUSTOM' ELSE 'SYSTEM' END),
        'is_custom', r.is_custom,
        'is_system_root', COALESCE(r.is_system_root, FALSE),
        'level', COALESCE(r.level, 1),
        'parent_role_id', r.parent_role_id,
        'parent_role_name', pr.name,
        'parent_role_display_name', COALESCE(pr.display_name, INITCAP(REPLACE(pr.name, '_', ' ')), '—'),
        'parent_role_code', pr.code,
        'inherit_permissions', COALESCE(r.inherit_permissions, TRUE),
        'school_id', r.school_id,
        'school_name', s.name,
        'portal_access', to_jsonb(COALESCE(r.portal_access, ARRAY['ADMIN']::text[])),
        'default_scope', COALESCE(r.default_scope, 'INSTITUTE'),
        'perm_version', COALESCE(r.perm_version, 1),
        'user_count', COALESCE((SELECT SUM(uc.cnt) FROM user_counts uc WHERE uc.role_id = r.id OR (uc.role_id IS NULL AND uc.role_lower = LOWER(r.name))), 0),
        'child_roles_count', COALESCE(cc.cnt, 0),
        'direct_permissions_count', COALESCE(ps.published_allow_count, 0),
        'effective_permissions_count', CASE WHEN COALESCE(r.is_system_root, FALSE) THEN (SELECT COUNT(*)::INT FROM public.rbac_permission_catalog) ELSE COALESCE(ps.published_allow_count, 0) END,
        'has_pending_publish', COALESCE(pd.has_pending, FALSE),
        'permissions', to_jsonb(COALESCE(r.permissions, ARRAY[]::text[])),
        'draft_permissions', to_jsonb(COALESCE(r.draft_permissions, ARRAY[]::text[])),
        'created_at', r.created_at,
        'updated_at', r.updated_at
    ) ORDER BY COALESCE(r.level, 1), r.name), '[]'::jsonb)
    FROM public.app_roles r
    LEFT JOIN public.app_roles pr ON pr.id = r.parent_role_id
    LEFT JOIN public.schools s ON s.id = r.school_id
    LEFT JOIN perm_stats ps ON ps.role_id = r.id
    LEFT JOIN pending_diffs pd ON pd.role_id = r.id
    LEFT JOIN child_counts cc ON cc.parent_role_id = r.id
    WHERE (
        p_school_id IS NULL
        OR r.school_id = p_school_id
        OR (p_include_global AND r.school_id IS NULL)
    );
$$;

-- ----------------------------------------------------------------------------
-- 12. User-Level Permission Overrides CRUD
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_list_user_overrides(
    p_school_id UUID DEFAULT NULL,
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', uo.id,
        'user_id', uo.user_id,
        'user_name', p.full_name,
        'user_email', p.email,
        'user_role', p.role,
        'school_id', COALESCE(uo.school_id, p.school_id),
        'permission_key', uo.permission_key,
        'permission_label', c.label,
        'module_name', c.module_name,
        'resource_type', c.resource_type,
        'effect', uo.effect,
        'scope_level', uo.scope_level,
        'expires_at', uo.expires_at,
        'reason', uo.reason,
        'created_at', uo.created_at
    ) ORDER BY uo.created_at DESC), '[]'::jsonb)
    FROM public.rbac_user_overrides uo
    JOIN public.profiles p ON p.id = uo.user_id
    JOIN public.rbac_permission_catalog c ON c.permission_key = uo.permission_key
    WHERE (p_school_id IS NULL OR COALESCE(uo.school_id, p.school_id) = p_school_id)
      AND (p_user_id IS NULL OR uo.user_id = p_user_id);
$$;

CREATE OR REPLACE FUNCTION public.fn_rbac_upsert_user_override(
    p_user_id UUID,
    p_permission_key TEXT,
    p_effect TEXT,
    p_scope_level TEXT DEFAULT NULL,
    p_expires_at TIMESTAMPTZ DEFAULT NULL,
    p_reason TEXT DEFAULT NULL,
    p_granted_by UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_school_id UUID;
    v_id UUID;
BEGIN
    SELECT school_id INTO v_school_id FROM public.profiles WHERE id = p_user_id LIMIT 1;
    INSERT INTO public.rbac_user_overrides (
        user_id, school_id, permission_key, effect, scope_level, expires_at, reason, granted_by
    ) VALUES (
        p_user_id, v_school_id, p_permission_key, LOWER(p_effect), p_scope_level, p_expires_at, p_reason, p_granted_by
    )
    ON CONFLICT (user_id, permission_key) DO UPDATE SET
        effect = EXCLUDED.effect,
        scope_level = EXCLUDED.scope_level,
        expires_at = EXCLUDED.expires_at,
        reason = EXCLUDED.reason,
        granted_by = EXCLUDED.granted_by
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

COMMIT;
