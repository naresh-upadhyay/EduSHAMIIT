-- =============================================================================
-- Migration 097: Multi-Tenant Owner Role Assignment & Copy-On-Write SPs
-- =============================================================================
-- Fixes Owner view-only lockouts on Assign Permissions / Role Management across:
--   1. Institute Admin Portal (public.app_roles + public.rbac_role_permissions)
--   2. Partner Console Portal (public.platform_roles + public.platform_role_permissions)
-- Uses atomic copy-on-write stored procedures so Owners can directly customize
-- and publish permissions for any non-root role cleanly within their tenant
-- without mutating global templates or affecting any other tenant.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1. Schema Enhancements: Track Source Template + Tenant-Scoped Constraints
-- ---------------------------------------------------------------------------
ALTER TABLE public.app_roles
    ADD COLUMN IF NOT EXISTS source_template_role_id UUID NULL REFERENCES public.app_roles(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_app_roles_source_template
    ON public.app_roles(source_template_role_id)
    WHERE source_template_role_id IS NOT NULL;

ALTER TABLE public.platform_roles
    ADD COLUMN IF NOT EXISTS source_template_role_id UUID NULL REFERENCES public.platform_roles(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_platform_roles_source_template
    ON public.platform_roles(source_template_role_id)
    WHERE source_template_role_id IS NOT NULL;

ALTER TABLE public.platform_roles
    DROP CONSTRAINT IF EXISTS platform_roles_code_key,
    DROP CONSTRAINT IF EXISTS platform_roles_name_key;

CREATE UNIQUE INDEX IF NOT EXISTS uq_platform_roles_tenant_code
    ON public.platform_roles (
        COALESCE(partner_id, '00000000-0000-0000-0000-000000000000'::uuid),
        UPPER(TRIM(code))
    );

CREATE UNIQUE INDEX IF NOT EXISTS uq_platform_roles_tenant_name
    ON public.platform_roles (
        COALESCE(partner_id, '00000000-0000-0000-0000-000000000000'::uuid),
        LOWER(TRIM(name))
    );

-- Remove legacy non-tenant-scoped ambiguous overloads so only canonical SPs exist
DROP FUNCTION IF EXISTS public.fn_platform_rbac_clone_role(uuid, text, text, text, text, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_roles_upsert(uuid, jsonb, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_roles_delete(uuid, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_rbac_list_user_overrides(uuid);
DROP FUNCTION IF EXISTS public.fn_platform_rbac_upsert_user_override(uuid, text, text, text, timestamp with time zone, text, uuid);

-- Ensure Institution Admin role always retains full roles_permissions matrix
INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
SELECT r.id, c.permission_key, 'allow', 'INSTITUTE', d.is_draft
FROM public.app_roles r
CROSS JOIN public.rbac_permission_catalog c
CROSS JOIN (VALUES (FALSE), (TRUE)) AS d(is_draft)
WHERE LOWER(TRIM(r.name)) = 'admin'
  AND r.institute_id IS NULL
  AND c.permission_key LIKE 'roles_permissions.%'
ON CONFLICT (role_id, permission_key, is_draft) DO UPDATE SET
    effect = 'allow',
    scope_level = 'INSTITUTE';

-- ---------------------------------------------------------------------------
-- 2. Institute Copy-On-Write Role Resolver SP
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_ensure_institute_editable_role(
    p_role_id UUID,
    p_institute_id UUID DEFAULT NULL::UUID,
    p_actor_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_role RECORD;
    v_existing_id UUID;
    v_new_id UUID;
    v_safe_actor_id UUID;
    v_eff_parent_id UUID;
BEGIN
    SELECT * INTO v_role FROM public.app_roles WHERE id = p_role_id LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Role not found');
    END IF;

    IF COALESCE(v_role.is_system_root, FALSE) OR LOWER(TRIM(v_role.name)) = 'super_admin' THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'System Root (Super Admin) retains unconditional wildcard access and cannot be restricted'
        );
    END IF;

    IF v_role.institute_id IS NOT NULL AND p_institute_id IS NOT NULL AND v_role.institute_id <> p_institute_id THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'Access denied: Role belongs to another institute'
        );
    END IF;

    -- Platform-level caller or role already scoped to this institute
    IF v_role.institute_id IS NOT NULL OR p_institute_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'resolved_role_id', v_role.id,
            'forked', FALSE
        );
    END IF;

    -- Reuse existing institute override if already forked earlier
    SELECT id INTO v_existing_id
    FROM public.app_roles
    WHERE institute_id = p_institute_id
      AND (
          source_template_role_id = v_role.id
          OR LOWER(TRIM(name)) = LOWER(TRIM(v_role.name))
          OR LOWER(TRIM(code)) = LOWER(TRIM(v_role.code))
      )
    ORDER BY (source_template_role_id = v_role.id) DESC, created_at ASC
    LIMIT 1;

    IF v_existing_id IS NOT NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'resolved_role_id', v_existing_id,
            'forked', FALSE
        );
    END IF;

    SELECT id INTO v_safe_actor_id FROM public.profiles WHERE id = p_actor_id LIMIT 1;

    v_eff_parent_id := v_role.parent_role_id;
    IF v_eff_parent_id IS NOT NULL THEN
        SELECT COALESCE((
            SELECT id FROM public.app_roles
            WHERE institute_id = p_institute_id AND source_template_role_id = v_role.parent_role_id
            LIMIT 1
        ), v_role.parent_role_id)
        INTO v_eff_parent_id;
    END IF;

    INSERT INTO public.app_roles (
        name,
        display_name,
        code,
        description,
        permissions,
        draft_permissions,
        is_custom,
        status,
        parent_role_id,
        level,
        role_type,
        inherit_permissions,
        institute_id,
        source_template_role_id,
        display_order,
        is_system_root,
        portal_access,
        default_scope,
        perm_version,
        created_by,
        updated_by
    ) VALUES (
        v_role.name,
        COALESCE(v_role.display_name, INITCAP(REPLACE(v_role.name, '_', ' '))),
        v_role.code,
        v_role.description,
        COALESCE(v_role.permissions, ARRAY[]::text[]),
        COALESCE(v_role.draft_permissions, v_role.permissions, ARRAY[]::text[]),
        COALESCE(v_role.is_custom, FALSE),
        COALESCE(v_role.status, 'Active'),
        v_eff_parent_id,
        COALESCE(v_role.level, 1),
        COALESCE(v_role.role_type, 'SYSTEM'),
        COALESCE(v_role.inherit_permissions, TRUE),
        p_institute_id,
        v_role.id,
        COALESCE(v_role.display_order, 0),
        FALSE,
        COALESCE(v_role.portal_access, ARRAY['ADMIN']::text[]),
        COALESCE(v_role.default_scope, 'INSTITUTE'),
        COALESCE(v_role.perm_version, 1),
        v_safe_actor_id,
        v_safe_actor_id
    )
    RETURNING id INTO v_new_id;

    -- Clone published and draft matrix rules
    INSERT INTO public.rbac_role_permissions (
        role_id, permission_key, effect, scope_level, is_draft, conditions, updated_by, updated_at
    )
    SELECT
        v_new_id, permission_key, effect, scope_level, is_draft, conditions, v_safe_actor_id, NOW()
    FROM public.rbac_role_permissions
    WHERE role_id = v_role.id
    ON CONFLICT (role_id, permission_key, is_draft) DO NOTHING;

    -- Clone historical versions for rollback continuity
    INSERT INTO public.rbac_role_versions (role_id, institute_id, version_num, snapshot, published_by, note, created_at)
    SELECT v_new_id, p_institute_id, version_num, snapshot, v_safe_actor_id, note, created_at
    FROM public.rbac_role_versions
    WHERE role_id = v_role.id;

    -- Re-link institute profiles matching this role
    UPDATE public.profiles
    SET role_id = v_new_id,
        updated_at = NOW()
    WHERE institute_id = p_institute_id
      AND (
          role_id = v_role.id
          OR (role_id IS NULL AND LOWER(BTRIM(role)) = LOWER(BTRIM(v_role.name)))
      );

    -- Re-link institute child roles pointing to the template
    UPDATE public.app_roles
    SET parent_role_id = v_new_id,
        updated_at = NOW()
    WHERE institute_id = p_institute_id
      AND parent_role_id = v_role.id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'resolved_role_id', v_new_id,
        'forked', TRUE
    );
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. Update Institute Scoped List & Effective Permissions SPs
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rbac_list_roles_scoped(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_include_global boolean DEFAULT true
)
RETURNS jsonb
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
        WHERE p_institute_id IS NULL OR p.institute_id = p_institute_id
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
          AND (p_institute_id IS NULL OR institute_id = p_institute_id OR institute_id IS NULL)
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
        'is_editable', NOT (COALESCE(r.is_system_root, FALSE) OR LOWER(TRIM(r.name)) = 'super_admin'),
        'level', COALESCE(r.level, 1),
        'parent_role_id', r.parent_role_id,
        'parent_role_name', pr.name,
        'parent_role_display_name', COALESCE(pr.display_name, INITCAP(REPLACE(pr.name, '_', ' ')), '—'),
        'parent_role_code', pr.code,
        'inherit_permissions', COALESCE(r.inherit_permissions, TRUE),
        'institute_id', r.institute_id,
        'institute_name', s.name,
        'source_template_role_id', r.source_template_role_id,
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
    LEFT JOIN public.institutes s ON s.id = r.institute_id
    LEFT JOIN perm_stats ps ON ps.role_id = r.id
    LEFT JOIN pending_diffs pd ON pd.role_id = r.id
    LEFT JOIN child_counts cc ON cc.parent_role_id = r.id
    WHERE (
        p_institute_id IS NULL
        OR r.institute_id = p_institute_id
        OR (
            p_include_global
            AND r.institute_id IS NULL
            AND NOT EXISTS (
                SELECT 1 FROM public.app_roles ir
                WHERE ir.institute_id = p_institute_id
                  AND (
                      ir.source_template_role_id = r.id
                      OR LOWER(TRIM(ir.name)) = LOWER(TRIM(r.name))
                      OR LOWER(TRIM(ir.code)) = LOWER(TRIM(r.code))
                  )
            )
        )
    );
$$;

CREATE OR REPLACE FUNCTION public.fn_rbac_get_effective_permissions(
    p_user_id uuid DEFAULT NULL::uuid,
    p_institute_id uuid DEFAULT NULL::uuid,
    p_role_name text DEFAULT NULL::text,
    p_role_id uuid DEFAULT NULL::uuid,
    p_use_draft boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_prof_role TEXT := NULL;
    v_prof_role_id UUID := NULL;
    v_prof_institute_id UUID := NULL;
    v_raw_role TEXT := NULL;
    v_norm_role TEXT := NULL;
    v_role RECORD;
    v_eff_institute UUID := p_institute_id;
    v_institute_toggles JSONB := '{}'::jsonb;
    v_is_root BOOLEAN := FALSE;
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
        SELECT institute_id, role, role_id
        INTO v_prof_institute_id, v_prof_role, v_prof_role_id
        FROM public.profiles
        WHERE id = p_user_id
        LIMIT 1;
        v_eff_institute := COALESCE(p_institute_id, v_prof_institute_id);
    END IF;

    IF p_role_id IS NOT NULL THEN
        SELECT * INTO v_role FROM public.app_roles WHERE id = p_role_id LIMIT 1;
        v_role_found := FOUND;
    ELSIF v_prof_role_id IS NOT NULL THEN
        SELECT * INTO v_role FROM public.app_roles WHERE id = v_prof_role_id LIMIT 1;
        v_role_found := FOUND;
    END IF;

    v_raw_role := LOWER(BTRIM(COALESCE(p_role_name, v_prof_role, '')));
    v_norm_role := CASE v_raw_role
        WHEN 'owner' THEN 'admin'
        WHEN 'institute_owner' THEN 'admin'
        WHEN 'school_owner' THEN 'admin'
        WHEN 'institute_admin' THEN 'admin'
        WHEN 'institution_admin' THEN 'admin'
        WHEN 'school_admin' THEN 'admin'
        WHEN 'superadmin' THEN 'super_admin'
        ELSE v_raw_role
    END;

    -- Prefer institute-specific forked role if caller's profile or global template matches
    IF v_role_found AND v_role.institute_id IS NULL AND v_eff_institute IS NOT NULL AND p_role_id IS NULL THEN
        SELECT r.* INTO v_role
        FROM public.app_roles r
        WHERE r.institute_id = v_eff_institute
          AND (
              r.source_template_role_id = v_role.id
              OR LOWER(TRIM(r.name)) = LOWER(TRIM(v_role.name))
              OR LOWER(TRIM(r.code)) = LOWER(TRIM(v_role.code))
          )
        ORDER BY (r.source_template_role_id = v_role.id) DESC
        LIMIT 1;
        IF NOT FOUND THEN
            SELECT * INTO v_role FROM public.app_roles WHERE id = v_prof_role_id LIMIT 1;
        END IF;
    END IF;

    IF NOT v_role_found AND v_raw_role <> '' THEN
        SELECT * INTO v_role
        FROM public.app_roles r
        WHERE (
            LOWER(r.name) = v_norm_role
            OR LOWER(r.code) = v_raw_role
            OR LOWER(r.code) = v_norm_role
        )
          AND (r.institute_id = v_eff_institute OR r.institute_id IS NULL)
        ORDER BY (r.institute_id IS NOT NULL) DESC, (LOWER(r.name) = v_norm_role) DESC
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

    IF v_eff_institute IS NOT NULL THEN
        SELECT COALESCE(module_toggles, '{}'::jsonb)
        INTO v_institute_toggles
        FROM public.institutes
        WHERE id = v_eff_institute
        LIMIT 1;
    END IF;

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
          AND (uo.institute_id IS NULL OR uo.institute_id = v_eff_institute)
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
              OR (
                  COALESCE(m.is_enabled, TRUE) = TRUE
                  AND (
                      c.module_id IN ('dashboard', 'roles_permissions', 'platform', 'my_profile', 'approvals', 'website_cms')
                      OR COALESCE((v_institute_toggles ->> c.module_id)::boolean, TRUE) = TRUE
                  )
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

-- ---------------------------------------------------------------------------
-- 4. Partner Console Copy-On-Write Role Resolver SP (platform_roles)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_rbac_ensure_partner_editable_role(
    p_role_id UUID,
    p_partner_id UUID DEFAULT NULL::UUID,
    p_actor_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_role RECORD;
    v_existing_id UUID;
    v_new_id UUID;
    v_safe_actor_id UUID;
    v_eff_parent_id UUID;
BEGIN
    SELECT * INTO v_role FROM public.platform_roles WHERE id = p_role_id LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Platform role not found');
    END IF;

    IF COALESCE(v_role.is_system_owner, FALSE) OR UPPER(TRIM(v_role.code)) = 'PLATFORM_OWNER' THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'PLATFORM_OWNER retains unconditional wildcard access and cannot be restricted'
        );
    END IF;

    IF v_role.partner_id IS NOT NULL AND p_partner_id IS NOT NULL AND v_role.partner_id <> p_partner_id THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'Access denied: Role belongs to another partner organization'
        );
    END IF;

    -- Root HQ caller or role already owned by this partner
    IF v_role.partner_id IS NOT NULL OR p_partner_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'resolved_role_id', v_role.id,
            'forked', FALSE
        );
    END IF;

    SELECT id INTO v_existing_id
    FROM public.platform_roles
    WHERE partner_id = p_partner_id
      AND (
          source_template_role_id = v_role.id
          OR UPPER(TRIM(code)) = UPPER(TRIM(v_role.code))
          OR LOWER(TRIM(name)) = LOWER(TRIM(v_role.name))
      )
    ORDER BY (source_template_role_id = v_role.id) DESC, created_at ASC
    LIMIT 1;

    IF v_existing_id IS NOT NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'resolved_role_id', v_existing_id,
            'forked', FALSE
        );
    END IF;

    SELECT id INTO v_safe_actor_id FROM public.platform_users WHERE id = p_actor_id LIMIT 1;

    v_eff_parent_id := v_role.parent_role_id;
    IF v_eff_parent_id IS NOT NULL THEN
        SELECT COALESCE((
            SELECT id FROM public.platform_roles
            WHERE partner_id = p_partner_id AND source_template_role_id = v_role.parent_role_id
            LIMIT 1
        ), v_role.parent_role_id)
        INTO v_eff_parent_id;
    END IF;

    INSERT INTO public.platform_roles (
        code,
        name,
        display_name,
        description,
        hierarchy_level,
        parent_role_id,
        role_type,
        portal_access,
        default_scope,
        inherit_permissions,
        is_system_owner,
        is_system_role,
        is_active,
        partner_id,
        source_template_role_id,
        perm_version,
        created_by,
        updated_by
    ) VALUES (
        v_role.code,
        v_role.name,
        v_role.display_name,
        v_role.description,
        v_role.hierarchy_level,
        v_eff_parent_id,
        'CUSTOM',
        COALESCE(v_role.portal_access, 'ADMIN'),
        CASE WHEN UPPER(COALESCE(v_role.default_scope, '')) = 'PLATFORM' THEN 'PARTNER' ELSE COALESCE(v_role.default_scope, 'PARTNER') END,
        COALESCE(v_role.inherit_permissions, TRUE),
        FALSE,
        FALSE,
        COALESCE(v_role.is_active, TRUE),
        p_partner_id,
        v_role.id,
        COALESCE(v_role.perm_version, 1),
        v_safe_actor_id,
        v_safe_actor_id
    )
    RETURNING id INTO v_new_id;

    -- Clone published partner-safe permissions
    INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect, scope_level, granted_by)
    SELECT
        v_new_id,
        rp.permission_id,
        rp.permission_key,
        rp.effect,
        CASE WHEN UPPER(COALESCE(rp.scope_level, '')) = 'PLATFORM' THEN 'PARTNER' ELSE rp.scope_level END,
        v_safe_actor_id
    FROM public.platform_role_permissions rp
    JOIN public.platform_permissions p ON p.permission_key = rp.permission_key
    WHERE rp.role_id = v_role.id
      AND p.module_key NOT IN ('vault')
      AND p.permission_key NOT IN ('platform.infra.feature.control_services', 'platform.security.manage')
    ON CONFLICT DO NOTHING;

    -- Clone unpublished drafts
    INSERT INTO public.platform_role_permission_drafts (role_id, permission_key, effect, scope_level, updated_by, updated_at)
    SELECT
        v_new_id,
        drf.permission_key,
        drf.effect,
        CASE WHEN UPPER(COALESCE(drf.scope_level, '')) = 'PLATFORM' THEN 'PARTNER' ELSE drf.scope_level END,
        v_safe_actor_id,
        NOW()
    FROM public.platform_role_permission_drafts drf
    JOIN public.platform_permissions p ON p.permission_key = drf.permission_key
    WHERE drf.role_id = v_role.id
      AND p.module_key NOT IN ('vault')
      AND p.permission_key NOT IN ('platform.infra.feature.control_services', 'platform.security.manage')
    ON CONFLICT (role_id, permission_key) DO NOTHING;

    -- Clone historical versions
    INSERT INTO public.platform_role_versions (role_id, version_num, note, snapshot, published_by, created_at)
    SELECT v_new_id, version_num, note, snapshot, v_safe_actor_id, created_at
    FROM public.platform_role_versions
    WHERE role_id = v_role.id;

    -- Re-link partner users assigned to the template role so changes apply immediately
    UPDATE public.platform_user_roles pur
    SET role_id = v_new_id
    FROM public.platform_users pu
    WHERE pur.platform_user_id = pu.id
      AND pur.role_id = v_role.id
      AND pu.id <> '00000000-0000-0000-0000-000000000001'::uuid
      AND (
          pu.partner_id = p_partner_id
          OR EXISTS (
              SELECT 1 FROM public.federated_partner_users fpu
              WHERE fpu.platform_user_id = pu.id AND fpu.partner_id = p_partner_id
          )
      );

    -- Re-link partner child roles
    UPDATE public.platform_roles
    SET parent_role_id = v_new_id,
        updated_at = NOW()
    WHERE partner_id = p_partner_id
      AND parent_role_id = v_role.id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'resolved_role_id', v_new_id,
        'forked', TRUE
    );
END;
$$;

-- ---------------------------------------------------------------------------
-- 5. Update Partner Compat List & Upsert SPs (Shadow Overrides + CoW Edit)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_list(
    p_q text DEFAULT NULL::text,
    p_role_type text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_level integer DEFAULT NULL::integer,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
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
        'default_scope', COALESCE(r.default_scope, CASE WHEN r.partner_id IS NOT NULL THEN 'PARTNER' ELSE 'PLATFORM' END),
        'inherit_permissions', COALESCE(r.inherit_permissions, TRUE),
        'level', r.hierarchy_level,
        'is_system', r.is_system_role,
        'is_system_root', COALESCE(r.is_system_owner, FALSE),
        'is_editable', NOT (COALESCE(r.is_system_owner, FALSE) OR UPPER(TRIM(r.code)) = 'PLATFORM_OWNER'),
        'is_custom', (NOT COALESCE(r.is_system_role, FALSE)),
        'partner_id', r.partner_id,
        'institute_id', r.partner_id,
        'source_template_role_id', r.source_template_role_id,
        'status', CASE WHEN r.is_active THEN 'Active' ELSE 'Inactive' END,
        'perm_version', COALESCE(r.perm_version, 1),
        'user_count', (
            SELECT COUNT(*)::int FROM public.platform_user_roles pur
            JOIN public.platform_users pu ON pu.id = pur.platform_user_id AND pu.deleted_at IS NULL
            WHERE pur.role_id = r.id AND pur.is_active = TRUE
              AND (
                  (p_is_root = TRUE AND p_partner_id IS NULL)
                  OR (
                      p_partner_id IS NOT NULL
                      AND pu.id <> '00000000-0000-0000-0000-000000000001'::uuid
                      AND (
                          pu.partner_id = p_partner_id
                          OR EXISTS (SELECT 1 FROM public.federated_partner_users fpu WHERE fpu.platform_user_id = pu.id AND fpu.partner_id = p_partner_id)
                      )
                  )
              )
        ),
        'child_roles_count', (
            SELECT COUNT(*)::int FROM public.platform_roles rc
            WHERE rc.parent_role_id = r.id AND rc.is_active
              AND (rc.partner_id IS NULL OR rc.partner_id = p_partner_id OR (p_is_root = TRUE AND p_partner_id IS NULL))
        ),
        'direct_permissions_count', (
            SELECT COUNT(*)::int FROM public.platform_role_permissions prp
            WHERE prp.role_id = r.id AND prp.effect = 'allow'
        ),
        'effective_permissions_count', CASE
            WHEN COALESCE(r.is_system_owner, FALSE) THEN (SELECT COUNT(*)::int FROM public.platform_permissions)
            ELSE COALESCE(jsonb_array_length((public.fn_platform_rbac_simulate_role(r.id, FALSE) -> 'features')), 0)
        END,
        'has_pending_publish', EXISTS (
            SELECT 1 FROM public.platform_role_permission_drafts drf
            LEFT JOIN public.platform_role_permissions pub ON pub.role_id = drf.role_id AND pub.permission_key = drf.permission_key
            WHERE drf.role_id = r.id
              AND (
                  COALESCE(pub.effect, 'inherit') IS DISTINCT FROM COALESCE(drf.effect, 'inherit')
                  OR COALESCE(pub.scope_level, '') IS DISTINCT FROM COALESCE(drf.scope_level, '')
              )
        ),
        'parent_role_id', r.parent_role_id,
        'parent_role_name', p.name,
        'parent_role_display_name', COALESCE(p.display_name, '—'),
        'permissions', COALESCE((
            SELECT jsonb_agg(prp.permission_key)
            FROM public.platform_role_permissions prp
            WHERE prp.role_id = r.id AND prp.effect = 'allow'
        ), '[]'::jsonb),
        'draft_permissions', COALESCE((
            SELECT jsonb_agg(drf.permission_key)
            FROM public.platform_role_permission_drafts drf
            WHERE drf.role_id = r.id AND drf.effect = 'allow'
        ), '[]'::jsonb),
        'created_at', r.created_at
    ) ORDER BY r.hierarchy_level ASC, r.display_name ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_roles r
    LEFT JOIN public.platform_roles p ON p.id = r.parent_role_id
    WHERE (
        (p_is_root = TRUE AND p_partner_id IS NULL)
        OR r.partner_id = p_partner_id
        OR (
            r.partner_id IS NULL
            AND NOT EXISTS (
                SELECT 1 FROM public.platform_roles pr
                WHERE pr.partner_id = p_partner_id
                  AND (
                      pr.source_template_role_id = r.id
                      OR UPPER(TRIM(pr.code)) = UPPER(TRIM(r.code))
                      OR LOWER(TRIM(pr.name)) = LOWER(TRIM(r.name))
                  )
            )
        )
    )
      AND (NULLIF(TRIM(p_q), '') IS NULL OR r.display_name ILIKE '%' || p_q || '%' OR r.name ILIKE '%' || p_q || '%' OR r.code ILIKE '%' || p_q || '%')
      AND (NULLIF(TRIM(p_role_type), '') IS NULL OR UPPER(p_role_type) = 'ALL' OR UPPER(COALESCE(r.role_type, CASE WHEN r.is_system_role THEN 'SYSTEM' ELSE 'CUSTOM' END)) = UPPER(p_role_type))
      AND (NULLIF(TRIM(p_status), '') IS NULL OR p_status = 'All Status' OR (LOWER(p_status) = 'active' AND r.is_active) OR (LOWER(p_status) = 'inactive' AND NOT r.is_active))
      AND (p_level IS NULL OR p_level <= 0 OR r.hierarchy_level = p_level);

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_upsert(
    p_role_id uuid DEFAULT NULL::uuid,
    p_payload jsonb DEFAULT '{}'::jsonb,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := p_role_id;
    v_cow JSONB;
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
    v_cycle BOOLEAN := FALSE;
    v_eff_partner_id UUID := CASE WHEN p_is_root AND p_partner_id IS NULL THEN NULL ELSE p_partner_id END;
BEGIN
    IF v_id IS NOT NULL AND NOT (p_is_root AND p_partner_id IS NULL) AND p_partner_id IS NOT NULL THEN
        v_cow := public.fn_platform_rbac_ensure_partner_editable_role(v_id, p_partner_id, p_actor_id);
        IF NOT COALESCE((v_cow->>'success')::BOOLEAN, FALSE) THEN
            RETURN v_cow;
        END IF;
        v_id := (v_cow->>'resolved_role_id')::UUID;
    END IF;

    IF NULLIF(TRIM(COALESCE(p_payload->>'parent_role_id', '')), '') IS NOT NULL THEN
        v_parent_id := (p_payload->>'parent_role_id')::UUID;
        IF v_parent_id = v_id THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'A role cannot report to itself');
        END IF;
        IF v_id IS NOT NULL THEN
            WITH RECURSIVE tree AS (
                SELECT id, parent_role_id FROM public.platform_roles WHERE id = v_parent_id
                UNION ALL
                SELECT r.id, r.parent_role_id FROM public.platform_roles r
                JOIN tree t ON r.id = t.parent_role_id
            )
            SELECT EXISTS(SELECT 1 FROM tree WHERE id = v_id) INTO v_cycle;
            IF v_cycle THEN
                RETURN jsonb_build_object('success', FALSE, 'error', 'Circular hierarchy detected: chosen parent reports to this role');
            END IF;
        END IF;
        SELECT hierarchy_level INTO v_parent_lvl FROM public.platform_roles WHERE id = v_parent_id;
    END IF;

    IF p_payload ? 'level' AND NULLIF(TRIM(COALESCE(p_payload->>'level', '')), '') IS NOT NULL THEN
        v_level := (p_payload->>'level')::INT;
    ELSIF p_payload ? 'hierarchy_level' AND NULLIF(TRIM(COALESCE(p_payload->>'hierarchy_level', '')), '') IS NOT NULL THEN
        v_level := (p_payload->>'hierarchy_level')::INT;
    END IF;

    IF p_payload ? 'status' THEN
        v_is_active := LOWER(COALESCE(p_payload->>'status', 'active')) = 'active';
    ELSIF p_payload ? 'is_active' THEN
        v_is_active := COALESCE((p_payload->>'is_active')::BOOLEAN, TRUE);
    END IF;

    IF v_id IS NOT NULL THEN
        SELECT * INTO v_existing FROM public.platform_roles WHERE id = v_id;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Platform role not found');
        END IF;
        IF NOT (p_is_root AND p_partner_id IS NULL) THEN
            IF v_existing.partner_id IS NULL OR v_existing.partner_id IS DISTINCT FROM p_partner_id THEN
                RETURN jsonb_build_object('success', FALSE, 'error', 'Access denied: Role belongs to another partner organization');
            END IF;
        END IF;

        v_display_name := COALESCE(NULLIF(TRIM(p_payload->>'display_name'), ''), v_existing.display_name);
        v_raw_code := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'code')), ''), v_existing.code);
        v_role_type := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'role_type')), ''), v_existing.role_type);
        v_portal := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'portal_access')), ''), v_existing.portal_access);
        v_scope := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'default_scope')), ''), v_existing.default_scope);
        v_inherit := CASE WHEN p_payload ? 'inherit_permissions' THEN COALESCE((p_payload->>'inherit_permissions')::BOOLEAN, TRUE) ELSE v_existing.inherit_permissions END;

        IF v_existing.is_system_owner THEN
            v_level := v_existing.hierarchy_level;
            v_is_active := TRUE;
        ELSE
            IF p_payload ? 'parent_role_id' THEN
                IF v_parent_lvl IS NOT NULL THEN
                    v_level := COALESCE(v_level, v_parent_lvl + 1);
                ELSE
                    v_level := COALESCE(v_level, v_existing.hierarchy_level);
                END IF;
            ELSE
                v_parent_id := v_existing.parent_role_id;
                v_level := COALESCE(v_level, v_existing.hierarchy_level);
            END IF;
        END IF;

        UPDATE public.platform_roles SET
            display_name = v_display_name,
            code = CASE WHEN v_existing.is_system_role OR v_existing.source_template_role_id IS NOT NULL THEN v_existing.code ELSE v_raw_code END,
            name = CASE WHEN v_existing.is_system_role OR v_existing.source_template_role_id IS NOT NULL THEN v_existing.name ELSE LOWER(REGEXP_REPLACE(v_raw_code, '[^A-Za-z0-9_]+', '_', 'g')) END,
            description = COALESCE(p_payload->>'description', description),
            hierarchy_level = LEAST(GREATEST(v_level, 1), 10),
            parent_role_id = v_parent_id,
            role_type = v_role_type,
            portal_access = v_portal,
            default_scope = v_scope,
            inherit_permissions = v_inherit,
            is_active = COALESCE(v_is_active, is_active),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id;

        WITH RECURSIVE descendants AS (
            SELECT id, parent_role_id, LEAST(GREATEST(v_level, 1), 10) AS target_lvl
            FROM public.platform_roles WHERE parent_role_id = v_id
            UNION ALL
            SELECT r.id, r.parent_role_id, LEAST(d.target_lvl + 1, 10)
            FROM public.platform_roles r JOIN descendants d ON r.parent_role_id = d.id
        )
        UPDATE public.platform_roles r SET hierarchy_level = LEAST(d.target_lvl + 1, 10)
        FROM descendants d WHERE r.id = d.id AND r.is_system_owner = FALSE;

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
        IF v_raw_code IN ('PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN') AND NOT (p_is_root AND p_partner_id IS NULL) THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Reserved global role code cannot be created by a partner');
        END IF;
        IF EXISTS (
            SELECT 1 FROM public.platform_roles
            WHERE UPPER(code) = v_raw_code
              AND COALESCE(partner_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(v_eff_partner_id, '00000000-0000-0000-0000-000000000000'::uuid)
        ) THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Platform role code already exists');
        END IF;

        v_name := LOWER(v_raw_code);
        v_role_type := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'role_type')), ''), 'CUSTOM');
        IF NOT (p_is_root AND p_partner_id IS NULL) THEN
            v_role_type := 'CUSTOM';
        END IF;
        v_portal := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'portal_access')), ''), 'ADMIN');
        v_scope := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'default_scope')), ''), CASE WHEN v_eff_partner_id IS NOT NULL THEN 'PARTNER' ELSE 'PLATFORM' END);
        v_inherit := COALESCE((p_payload->>'inherit_permissions')::BOOLEAN, TRUE);
        v_level := COALESCE(v_level, CASE WHEN v_parent_lvl IS NOT NULL THEN LEAST(v_parent_lvl + 1, 10) ELSE 2 END);

        INSERT INTO public.platform_roles (
            code, name, display_name, description, hierarchy_level, parent_role_id,
            role_type, portal_access, default_scope, inherit_permissions,
            is_system_owner, is_system_role, is_active, partner_id, created_by, updated_by
        )
        VALUES (
            v_raw_code, v_name, v_display_name, p_payload->>'description', v_level, v_parent_id,
            v_role_type, v_portal, v_scope, v_inherit,
            FALSE, (v_role_type = 'SYSTEM' AND v_eff_partner_id IS NULL), COALESCE(v_is_active, TRUE), v_eff_partner_id, p_actor_id, p_actor_id
        )
        RETURNING id INTO v_id;

        INSERT INTO public.platform_role_change_history (role_id, role_code, actor_id, action, new_state)
        VALUES (v_id, v_raw_code, p_actor_id, 'create_role', jsonb_build_object('code', v_raw_code, 'display_name', v_display_name, 'hierarchy_level', v_level, 'parent_role_id', v_parent_id, 'partner_id', v_eff_partner_id));
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'role_id', v_id, 'resolved_role_id', v_id, 'code', v_raw_code, 'level', v_level, 'parent_role_id', v_parent_id, 'partner_id', v_eff_partner_id);
END;
$$;
