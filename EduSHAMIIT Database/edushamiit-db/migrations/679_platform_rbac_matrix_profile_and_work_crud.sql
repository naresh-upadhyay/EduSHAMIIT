-- ============================================================================
-- Migration 679: Platform RBAC Matrix/Drafts/Versions/Overrides, MyProfile
-- CamelCase+Document SPs, and Full Work Item/Sprint/Comment/Checklist CRUD
-- Forward-only migration (no rollback script).
-- ============================================================================

-- 1. Platform Roles & Permissions Hierarchy/Matrix Metadata
ALTER TABLE public.platform_roles
    ADD COLUMN IF NOT EXISTS perm_version INT NOT NULL DEFAULT 1;

ALTER TABLE public.platform_permissions
    ADD COLUMN IF NOT EXISTS portal TEXT NOT NULL DEFAULT 'ADMIN',
    ADD COLUMN IF NOT EXISTS pillar TEXT NOT NULL DEFAULT 'Platform Administration',
    ADD COLUMN IF NOT EXISTS screen_key TEXT,
    ADD COLUMN IF NOT EXISTS tab_key TEXT,
    ADD COLUMN IF NOT EXISTS feature_key TEXT,
    ADD COLUMN IF NOT EXISTS resource_type TEXT NOT NULL DEFAULT 'FEATURE',
    ADD COLUMN IF NOT EXISTS route_pattern TEXT,
    ADD COLUMN IF NOT EXISTS parent_key TEXT,
    ADD COLUMN IF NOT EXISTS available_scopes TEXT[] NOT NULL DEFAULT ARRAY['PLATFORM', 'OWN']::text[];

-- Backfill richer hierarchy metadata on existing platform_permissions
UPDATE public.platform_permissions p
SET
    portal = 'ADMIN',
    pillar = CASE
        WHEN p.module_key IN ('dashboard', 'analytics') THEN 'Command & Intelligence'
        WHEN p.module_key IN ('schools', 'subscriptions', 'tickets', 'support') THEN 'Tenant & Commercial Ops'
        WHEN p.module_key IN ('users', 'roles', 'audit', 'compliance') THEN 'Governance & Security'
        ELSE 'Infrastructure & Workspace'
    END,
    screen_key = COALESCE(p.screen_key, p.module_key || '.main'),
    resource_type = COALESCE(
        NULLIF(p.resource_type, ''),
        CASE
            WHEN p.action IN ('read', 'view') THEN 'SCREEN'
            ELSE 'FEATURE'
        END
    ),
    route_pattern = COALESCE(p.route_pattern, '/platform/' || p.module_key)
WHERE p.screen_key IS NULL OR p.route_pattern IS NULL;

-- Ensure additional granular platform permissions exist for full module coverage
INSERT INTO public.platform_permissions
    (permission_key, module_key, module_name, action, label, description, is_sensitive, display_order, portal, pillar, screen_key, resource_type, route_pattern)
VALUES
    ('platform.work.read', 'work', 'Work Management', 'read', 'View Work Management', 'Browse platform sprints, boards, backlog, and tasks.', FALSE, 15, 'ADMIN', 'Command & Intelligence', 'work.main', 'SCREEN', '/platform/work'),
    ('platform.work.manage', 'work', 'Work Management', 'manage', 'Manage Work Items & Sprints', 'Create, update, transition, and delete work items and sprints.', FALSE, 16, 'ADMIN', 'Command & Intelligence', 'work.main', 'FEATURE', '/platform/work'),
    ('platform.calendar.read', 'calendar', 'Operations Calendar', 'read', 'View Operations Calendar', 'View platform schedules, releases, and maintenance windows.', FALSE, 17, 'ADMIN', 'Command & Intelligence', 'calendar.main', 'SCREEN', '/platform/calendar'),
    ('platform.calendar.manage', 'calendar', 'Operations Calendar', 'manage', 'Manage Operations Calendar', 'Create, update, and cancel platform calendar schedules.', FALSE, 18, 'ADMIN', 'Command & Intelligence', 'calendar.main', 'FEATURE', '/platform/calendar'),
    ('platform.messages.read', 'messages', 'Team Messages', 'read', 'Access Team Messaging', 'Send messages and participate in platform channels.', FALSE, 19, 'ADMIN', 'Command & Intelligence', 'messages.main', 'SCREEN', '/platform/messages'),
    ('platform.ai.use', 'ai', 'AI Intelligence Chat', 'use', 'Use Platform AI Copilot', 'Query executive SaaS KPIs via Platform AI Assistant.', FALSE, 14, 'ADMIN', 'Command & Intelligence', 'ai.main', 'SCREEN', '/platform/ai-chat'),
    ('platform.vault.read', 'vault', 'Vault & API Keys', 'read', 'View Platform Vault Secrets', 'List and inspect masked platform secret metadata.', TRUE, 82, 'ADMIN', 'Infrastructure & Workspace', 'vault.main', 'SCREEN', '/platform/vault'),
    ('platform.vault.manage', 'vault', 'Vault & API Keys', 'manage', 'Manage Platform Vault Secrets', 'Create, rotate, decrypt, and revoke platform secrets.', TRUE, 83, 'ADMIN', 'Infrastructure & Workspace', 'vault.main', 'FEATURE', '/platform/vault'),
    ('platform.lookups.manage', 'lookups', 'Lookup Management', 'manage', 'Manage Platform Lookups', 'Create, edit, and deactivate dynamic lookup tables and values.', FALSE, 84, 'ADMIN', 'Infrastructure & Workspace', 'lookups.main', 'FEATURE', '/platform/lookups'),
    ('platform.data.read', 'data', 'Data & Backups', 'read', 'View Storage & Backups', 'Monitor school storage usage, backups, and tenant integrity.', FALSE, 85, 'ADMIN', 'Infrastructure & Workspace', 'data.main', 'SCREEN', '/platform/data-management'),
    ('platform.data.manage', 'data', 'Data & Backups', 'manage', 'Execute Backups & Deletions', 'Trigger platform backups and approve data deletion workflows.', TRUE, 86, 'ADMIN', 'Infrastructure & Workspace', 'data.main', 'FEATURE', '/platform/backups')
ON CONFLICT (permission_key) DO NOTHING;

-- Drafted matrix rules, published snapshots, and per-user overrides
CREATE TABLE IF NOT EXISTS public.platform_role_permission_drafts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    role_id UUID NOT NULL REFERENCES public.platform_roles(id) ON DELETE CASCADE,
    permission_key TEXT NOT NULL REFERENCES public.platform_permissions(permission_key) ON DELETE CASCADE,
    effect TEXT NOT NULL CHECK (effect IN ('allow', 'deny')),
    scope_level TEXT NOT NULL DEFAULT 'PLATFORM',
    updated_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (role_id, permission_key)
);

ALTER TABLE public.platform_role_permissions
    ADD COLUMN IF NOT EXISTS scope_level TEXT NOT NULL DEFAULT 'PLATFORM';

CREATE TABLE IF NOT EXISTS public.platform_role_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    role_id UUID NOT NULL REFERENCES public.platform_roles(id) ON DELETE CASCADE,
    version_num INT NOT NULL DEFAULT 1,
    note TEXT,
    snapshot JSONB NOT NULL DEFAULT '[]'::jsonb,
    published_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_user_permission_overrides (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    permission_key TEXT NOT NULL REFERENCES public.platform_permissions(permission_key) ON DELETE CASCADE,
    effect TEXT NOT NULL DEFAULT 'allow' CHECK (effect IN ('allow', 'deny')),
    scope_level TEXT NOT NULL DEFAULT 'PLATFORM',
    expires_at TIMESTAMPTZ,
    reason TEXT,
    created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (user_id, permission_key)
);

-- ============================================================================
-- 2. Fix fn_platform_compat_roles_upsert: Honor Explicit Level Changes
-- ============================================================================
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

    -- Honor explicit level/hierarchy_level first, fallback to parent level + 1
    v_level := COALESCE(
        NULLIF((p_payload->>'level')::INT, 0),
        NULLIF((p_payload->>'hierarchy_level')::INT, 0),
        CASE WHEN v_parent_lvl IS NOT NULL THEN LEAST(v_parent_lvl + 1, 10) END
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
            IF NOT (p_payload ? 'parent_role_id') THEN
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

        v_name := LOWER(v_raw_code);
        v_role_type := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'role_type')), ''), 'CUSTOM');
        v_portal := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'portal_access')), ''), 'ADMIN');
        v_scope := COALESCE(NULLIF(UPPER(TRIM(p_payload->>'default_scope')), ''), 'PLATFORM');
        v_inherit := COALESCE((p_payload->>'inherit_permissions')::BOOLEAN, TRUE);
        v_level := COALESCE(v_level, 3);

        INSERT INTO public.platform_roles (
            code, name, display_name, description, hierarchy_level, parent_role_id,
            role_type, portal_access, default_scope, inherit_permissions,
            is_system_owner, is_system_role, is_active, created_by, updated_by
        )
        VALUES (
            v_raw_code, v_name, v_display_name, p_payload->>'description', v_level, v_parent_id,
            v_role_type, v_portal, v_scope, v_inherit,
            FALSE, (v_role_type = 'SYSTEM'), COALESCE(v_is_active, TRUE), p_actor_id, p_actor_id
        )
        RETURNING id INTO v_id;

        INSERT INTO public.platform_role_change_history (role_id, role_code, actor_id, action, new_state)
        VALUES (v_id, v_raw_code, p_actor_id, 'create_role', jsonb_build_object('code', v_raw_code, 'display_name', v_display_name, 'hierarchy_level', v_level));
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'role_id', v_id, 'code', v_raw_code, 'level', v_level);
END;
$$;

-- ============================================================================
-- 3. Platform RBAC Matrix, Drafts, Publish, Clone, Simulate, Versions, Overrides
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_rbac_get_catalog(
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
                'module_id', c.module_key,
                'module_name', c.module_name,
                'portal', c.portal,
                'pillar', c.pillar,
                'screen_key', COALESCE(c.screen_key, c.module_key || '.main'),
                'tab_key', c.tab_key,
                'feature_key', COALESCE(c.feature_key, c.permission_key),
                'resource_type', COALESCE(c.resource_type, 'FEATURE'),
                'action', c.action,
                'label', c.label,
                'description', COALESCE(c.description, ''),
                'route_pattern', COALESCE(c.route_pattern, '/platform/' || c.module_key),
                'parent_key', c.parent_key,
                'display_order', c.display_order,
                'is_sensitive', c.is_sensitive,
                'available_scopes', to_jsonb(c.available_scopes)
            ) ORDER BY c.display_order, c.permission_key)
            FROM public.platform_permissions c
            WHERE (p_portal IS NULL OR p_portal = 'ALL' OR UPPER(c.portal) = UPPER(p_portal))
              AND (p_module_id IS NULL OR c.module_key = p_module_id)
        ), '[]'::jsonb),
        'total_count', (
            SELECT COUNT(*)
            FROM public.platform_permissions c
            WHERE (p_portal IS NULL OR p_portal = 'ALL' OR UPPER(c.portal) = UPPER(p_portal))
              AND (p_module_id IS NULL OR c.module_key = p_module_id)
        )
    );
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_get_role_matrix(p_role_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_role RECORD;
    v_items JSONB := '[]'::jsonb;
    v_pending_count INT := 0;
BEGIN
    SELECT * INTO v_role FROM public.platform_roles WHERE id = p_role_id LIMIT 1;
    IF v_role.id IS NULL THEN
        RETURN jsonb_build_object('error', 'Role not found');
    END IF;

    WITH RECURSIVE ancestors AS (
        SELECT r.id, r.name, r.display_name, r.parent_role_id, r.inherit_permissions, 0 AS depth, ARRAY[r.id] AS visited
        FROM public.platform_roles r
        WHERE r.id = v_role.id
        UNION ALL
        SELECT p.id, p.name, p.display_name, p.parent_role_id, p.inherit_permissions, a.depth + 1, a.visited || p.id
        FROM public.platform_roles p
        JOIN ancestors a ON p.id = a.parent_role_id
        WHERE COALESCE(a.inherit_permissions, TRUE) = TRUE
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
        JOIN public.platform_role_permissions rp ON rp.role_id = a.id
        WHERE a.depth > 0
        ORDER BY rp.permission_key, (rp.effect = 'deny') DESC, a.depth ASC
    ),
    pub AS (
        SELECT permission_key, effect, scope_level
        FROM public.platform_role_permissions
        WHERE role_id = v_role.id
    ),
    drf AS (
        SELECT permission_key, effect, scope_level
        FROM public.platform_role_permission_drafts
        WHERE role_id = v_role.id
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
                WHEN COALESCE(v_role.is_system_owner, FALSE) OR UPPER(v_role.code) = 'PLATFORM_OWNER' THEN 'allow'
                ELSE COALESCE(drf.effect, pub.effect, inh.inherited_effect, 'not_set')
            END AS effective_draft_effect,
            COALESCE(drf.scope_level, pub.scope_level, inh.inherited_scope, v_role.default_scope, 'PLATFORM') AS effective_draft_scope,
            (drf.permission_key IS NOT NULL AND (
                COALESCE(pub.effect, 'inherit') IS DISTINCT FROM COALESCE(drf.effect, 'inherit')
                OR COALESCE(pub.scope_level, '') IS DISTINCT FROM COALESCE(drf.scope_level, '')
            )) AS has_draft_change
        FROM public.platform_permissions c
        LEFT JOIN pub ON pub.permission_key = c.permission_key
        LEFT JOIN drf ON drf.permission_key = c.permission_key
        LEFT JOIN inh ON inh.permission_key = c.permission_key
    )
    SELECT
        COALESCE(jsonb_agg(jsonb_build_object(
            'permission_key', permission_key,
            'module_id', module_key,
            'module_name', module_name,
            'portal', portal,
            'pillar', pillar,
            'screen_key', COALESCE(screen_key, module_key || '.main'),
            'tab_key', tab_key,
            'feature_key', COALESCE(feature_key, permission_key),
            'resource_type', COALESCE(resource_type, 'FEATURE'),
            'action', action,
            'label', label,
            'route_pattern', COALESCE(route_pattern, '/platform/' || module_key),
            'parent_key', parent_key,
            'is_sensitive', is_sensitive,
            'available_scopes', to_jsonb(available_scopes),
            'published_effect', COALESCE(published_effect, 'inherit'),
            'published_scope', published_scope,
            'draft_effect', COALESCE(draft_effect, published_effect, 'inherit'),
            'draft_scope', COALESCE(draft_scope, published_scope),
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
            'description', COALESCE(v_role.description, ''),
            'status', CASE WHEN v_role.is_active THEN 'Active' ELSE 'Inactive' END,
            'role_type', v_role.role_type,
            'is_custom', NOT v_role.is_system_role,
            'is_system_root', COALESCE(v_role.is_system_owner, FALSE),
            'level', v_role.hierarchy_level,
            'parent_role_id', v_role.parent_role_id,
            'inherit_permissions', COALESCE(v_role.inherit_permissions, TRUE),
            'portal_access', jsonb_build_array(COALESCE(v_role.portal_access, 'ADMIN')),
            'default_scope', COALESCE(v_role.default_scope, 'PLATFORM'),
            'school_id', NULL,
            'perm_version', COALESCE(v_role.perm_version, 1)
        ),
        'pending_changes_count', v_pending_count,
        'matrix', v_items
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_save_role_draft(
    p_role_id UUID,
    p_entries JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_role RECORD;
    v_entry JSONB;
    v_key TEXT;
    v_effect TEXT;
    v_scope TEXT;
    v_saved INT := 0;
BEGIN
    SELECT * INTO v_role FROM public.platform_roles WHERE id = p_role_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Role not found');
    END IF;
    IF v_role.is_system_owner THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'PLATFORM_OWNER retains unconditional wildcard access');
    END IF;

    DELETE FROM public.platform_role_permission_drafts WHERE role_id = p_role_id;

    FOR v_entry IN SELECT * FROM jsonb_array_elements(COALESCE(p_entries, '[]'::jsonb)) LOOP
        v_key := v_entry->>'permission_key';
        v_effect := LOWER(COALESCE(v_entry->>'effect', 'inherit'));
        v_scope := UPPER(COALESCE(v_entry->>'scope_level', 'PLATFORM'));

        IF EXISTS (SELECT 1 FROM public.platform_permissions WHERE permission_key = v_key) THEN
            IF v_effect IN ('allow', 'deny') THEN
                INSERT INTO public.platform_role_permission_drafts (role_id, permission_key, effect, scope_level, updated_by, updated_at)
                VALUES (p_role_id, v_key, v_effect, v_scope, p_actor_id, NOW())
                ON CONFLICT (role_id, permission_key) DO UPDATE SET
                    effect = EXCLUDED.effect,
                    scope_level = EXCLUDED.scope_level,
                    updated_by = EXCLUDED.updated_by,
                    updated_at = NOW();
                v_saved := v_saved + 1;
            ELSE
                -- Explicit inherit removal marker if published rule existed
                IF EXISTS (SELECT 1 FROM public.platform_role_permissions WHERE role_id = p_role_id AND permission_key = v_key) THEN
                    DELETE FROM public.platform_role_permissions WHERE role_id = p_role_id AND permission_key = v_key;
                    v_saved := v_saved + 1;
                END IF;
            END IF;
        END IF;
    END LOOP;

    RETURN jsonb_build_object('success', TRUE, 'saved_count', v_saved);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_discard_draft(
    p_role_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.platform_role_permission_drafts WHERE role_id = p_role_id;
    RETURN jsonb_build_object('success', TRUE, 'message', 'Draft permissions discarded');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_publish_role(
    p_role_id UUID,
    p_actor_id UUID DEFAULT NULL,
    p_note TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_role RECORD;
    v_ver INT;
    v_snap JSONB;
BEGIN
    SELECT * INTO v_role FROM public.platform_roles WHERE id = p_role_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Role not found');
    END IF;

    -- Apply any drafted entries cleanly into live platform_role_permissions
    IF EXISTS (SELECT 1 FROM public.platform_role_permission_drafts WHERE role_id = p_role_id) THEN
        DELETE FROM public.platform_role_permissions WHERE role_id = p_role_id;
        INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect, scope_level, granted_by)
        SELECT d.role_id, p.id, d.permission_key, d.effect, d.scope_level, p_actor_id
        FROM public.platform_role_permission_drafts d
        JOIN public.platform_permissions p ON p.permission_key = d.permission_key
        WHERE d.role_id = p_role_id AND d.effect IN ('allow', 'deny');

        DELETE FROM public.platform_role_permission_drafts WHERE role_id = p_role_id;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'permission_key', permission_key,
        'effect', effect,
        'scope_level', scope_level
    )), '[]'::jsonb)
    INTO v_snap
    FROM public.platform_role_permissions
    WHERE role_id = p_role_id;

    v_ver := COALESCE(v_role.perm_version, 1) + 1;
    UPDATE public.platform_roles SET perm_version = v_ver, updated_at = NOW(), updated_by = p_actor_id WHERE id = p_role_id;

    INSERT INTO public.platform_role_versions (role_id, version_num, note, snapshot, published_by)
    VALUES (p_role_id, v_ver, COALESCE(NULLIF(TRIM(p_note), ''), 'Matrix publish v' || v_ver), v_snap, p_actor_id);

    RETURN jsonb_build_object('success', TRUE, 'version_num', v_ver, 'rules_count', jsonb_array_length(v_snap));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_simulate_role(
    p_role_id UUID,
    p_use_draft BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_role RECORD;
    v_screens JSONB := '[]'::jsonb;
    v_tabs JSONB := '[]'::jsonb;
    v_features JSONB := '[]'::jsonb;
    v_routes JSONB := '[]'::jsonb;
    v_denied JSONB := '[]'::jsonb;
BEGIN
    SELECT * INTO v_role FROM public.platform_roles WHERE id = p_role_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('screens', '[]'::jsonb, 'tabs', '[]'::jsonb, 'features', '[]'::jsonb, 'routes', '[]'::jsonb, 'denied_keys', '[]'::jsonb); END IF;

    IF v_role.is_system_owner OR UPPER(v_role.code) = 'PLATFORM_OWNER' THEN
        SELECT
            COALESCE(jsonb_agg(DISTINCT screen_key) FILTER (WHERE screen_key IS NOT NULL), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT tab_key) FILTER (WHERE tab_key IS NOT NULL), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT permission_key), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT route_pattern) FILTER (WHERE route_pattern IS NOT NULL), '[]'::jsonb)
        INTO v_screens, v_tabs, v_features, v_routes
        FROM public.platform_permissions;
    ELSE
        WITH eff AS (
            SELECT
                c.*,
                CASE WHEN p_use_draft AND d.effect IS NOT NULL THEN d.effect ELSE rp.effect END AS final_effect
            FROM public.platform_permissions c
            LEFT JOIN public.platform_role_permissions rp ON rp.role_id = p_role_id AND rp.permission_key = c.permission_key
            LEFT JOIN public.platform_role_permission_drafts d ON d.role_id = p_role_id AND d.permission_key = c.permission_key
        )
        SELECT
            COALESCE(jsonb_agg(DISTINCT screen_key) FILTER (WHERE final_effect = 'allow' AND screen_key IS NOT NULL), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT tab_key) FILTER (WHERE final_effect = 'allow' AND tab_key IS NOT NULL), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT permission_key) FILTER (WHERE final_effect = 'allow'), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT route_pattern) FILTER (WHERE final_effect = 'allow' AND route_pattern IS NOT NULL), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT permission_key) FILTER (WHERE final_effect = 'deny'), '[]'::jsonb)
        INTO v_screens, v_tabs, v_features, v_routes, v_denied
        FROM eff;
    END IF;

    RETURN jsonb_build_object(
        'screens', v_screens,
        'tabs', v_tabs,
        'features', v_features,
        'routes', v_routes,
        'denied_keys', v_denied
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_clone_role(
    p_source_role_id UUID,
    p_name TEXT,
    p_display_name TEXT,
    p_code TEXT,
    p_description TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_src RECORD;
    v_new_id UUID;
    v_code TEXT;
BEGIN
    SELECT * INTO v_src FROM public.platform_roles WHERE id = p_source_role_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Source role not found'); END IF;

    v_code := UPPER(REGEXP_REPLACE(TRIM(COALESCE(p_code, p_name, v_src.code || '_COPY')), '[^A-Za-z0-9_]+', '_', 'g'));
    IF EXISTS (SELECT 1 FROM public.platform_roles WHERE UPPER(code) = v_code) THEN
        v_code := v_code || '_' || SUBSTR(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 4);
    END IF;

    INSERT INTO public.platform_roles (
        code, name, display_name, description, hierarchy_level, parent_role_id,
        role_type, portal_access, default_scope, inherit_permissions,
        is_system_owner, is_system_role, is_active, created_by, updated_by
    )
    VALUES (
        v_code, LOWER(v_code), COALESCE(NULLIF(TRIM(p_display_name), ''), v_src.display_name || ' Copy'),
        COALESCE(p_description, v_src.description), LEAST(v_src.hierarchy_level + 1, 10), p_source_role_id,
        'CUSTOM', v_src.portal_access, v_src.default_scope, TRUE,
        FALSE, FALSE, TRUE, p_actor_id, p_actor_id
    )
    RETURNING id INTO v_new_id;

    INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect, scope_level, granted_by)
    SELECT v_new_id, permission_id, permission_key, effect, scope_level, p_actor_id
    FROM public.platform_role_permissions
    WHERE role_id = p_source_role_id;

    RETURN jsonb_build_object('success', TRUE, 'id', v_new_id, 'code', v_code);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_rollback_version(
    p_role_id UUID,
    p_version_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_snap JSONB;
    v_item JSONB;
BEGIN
    SELECT snapshot INTO v_snap FROM public.platform_role_versions WHERE id = p_version_id AND role_id = p_role_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Version snapshot not found'); END IF;

    DELETE FROM public.platform_role_permissions WHERE role_id = p_role_id;
    DELETE FROM public.platform_role_permission_drafts WHERE role_id = p_role_id;

    FOR v_item IN SELECT * FROM jsonb_array_elements(COALESCE(v_snap, '[]'::jsonb)) LOOP
        INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect, scope_level, granted_by)
        SELECT p_role_id, p.id, p.permission_key, COALESCE(v_item->>'effect', 'allow'), COALESCE(v_item->>'scope_level', 'PLATFORM'), p_actor_id
        FROM public.platform_permissions p
        WHERE p.permission_key = v_item->>'permission_key'
        ON CONFLICT DO NOTHING;
    END LOOP;

    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_list_user_overrides(p_user_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', o.id,
        'user_id', o.user_id,
        'user_name', u.full_name,
        'user_email', u.email,
        'permission_key', o.permission_key,
        'permission_label', COALESCE(p.label, o.permission_key),
        'effect', o.effect,
        'scope_level', o.scope_level,
        'expires_at', o.expires_at,
        'reason', COALESCE(o.reason, ''),
        'created_at', o.created_at
    ) ORDER BY o.created_at DESC), '[]'::jsonb)
    FROM public.platform_user_permission_overrides o
    JOIN public.platform_users u ON u.id = o.user_id
    LEFT JOIN public.platform_permissions p ON p.permission_key = o.permission_key
    WHERE p_user_id IS NULL OR o.user_id = p_user_id;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_upsert_user_override(
    p_user_id UUID,
    p_permission_key TEXT,
    p_effect TEXT DEFAULT 'allow',
    p_scope_level TEXT DEFAULT 'PLATFORM',
    p_expires_at TIMESTAMPTZ DEFAULT NULL,
    p_reason TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID;
BEGIN
    INSERT INTO public.platform_user_permission_overrides
        (user_id, permission_key, effect, scope_level, expires_at, reason, created_by, updated_at)
    VALUES
        (p_user_id, p_permission_key, LOWER(COALESCE(p_effect, 'allow')), UPPER(COALESCE(p_scope_level, 'PLATFORM')), p_expires_at, p_reason, p_actor_id, NOW())
    ON CONFLICT (user_id, permission_key) DO UPDATE SET
        effect = EXCLUDED.effect,
        scope_level = EXCLUDED.scope_level,
        expires_at = EXCLUDED.expires_at,
        reason = EXCLUDED.reason,
        updated_at = NOW()
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

-- ============================================================================
-- 4. MyProfile Compat SPs: Support BOTH camelCase & snake_case + Documents + 2FA
-- ============================================================================
ALTER TABLE public.platform_users
    ADD COLUMN IF NOT EXISTS mfa_backup_codes JSONB DEFAULT '[]'::jsonb;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_update_my_profile(
    p_user_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_full_name TEXT := NULLIF(COALESCE(p_payload->>'full_name', p_payload->>'fullName', ''), '');
    v_phone TEXT := COALESCE(p_payload->>'phone', NULL);
    v_avatar TEXT := NULLIF(COALESCE(p_payload->>'avatar_url', p_payload->>'avatarUrl', ''), '');
    v_bio TEXT := p_payload->>'bio';
    v_dob TEXT := COALESCE(p_payload->>'date_of_birth', p_payload->>'dateOfBirth');
    v_gender TEXT := p_payload->>'gender';
    v_blood TEXT := COALESCE(p_payload->>'blood_group', p_payload->>'bloodGroup');
    v_nat TEXT := p_payload->>'nationality';
    v_rel TEXT := p_payload->>'religion';
    v_cat TEXT := p_payload->>'category';
    v_lang TEXT := COALESCE(p_payload->>'preferred_language', p_payload->>'preferredLanguage', p_payload->>'language');
    v_tz TEXT := p_payload->>'timezone';
    v_theme TEXT := NULLIF(COALESCE(p_payload->>'preferred_theme', p_payload->>'preferredTheme', ''), '');
    v_color TEXT := NULLIF(COALESCE(p_payload->>'preferred_primary_color', p_payload->>'preferredPrimaryColor', ''), '');
    v_addr TEXT := p_payload->>'address';
    v_addr1 TEXT := COALESCE(p_payload->>'address_line1', p_payload->>'addressLine1');
    v_addr2 TEXT := COALESCE(p_payload->>'address_line2', p_payload->>'addressLine2');
    v_city TEXT := p_payload->>'city';
    v_state TEXT := p_payload->>'state';
    v_pin TEXT := p_payload->>'pincode';
    v_country TEXT := p_payload->>'country';
    v_alt_email TEXT := COALESCE(p_payload->>'alternative_email', p_payload->>'alternativeEmail');
    v_alt_phone TEXT := COALESCE(p_payload->>'alternative_phone', p_payload->>'alternativePhone');
    v_em_name TEXT := COALESCE(p_payload->>'emergency_contact_name', p_payload->>'emergencyContactName');
    v_em_rel TEXT := COALESCE(p_payload->>'emergency_contact_relation', p_payload->>'emergencyContactRelation');
    v_em_phone TEXT := COALESCE(p_payload->>'emergency_contact_phone', p_payload->>'emergencyContactPhone');
    v_em_notif BOOLEAN := COALESCE((p_payload->>'email_notifications')::BOOLEAN, (p_payload->>'emailNotifications')::BOOLEAN);
    v_sms BOOLEAN := COALESCE((p_payload->>'sms_alerts')::BOOLEAN, (p_payload->>'smsAlerts')::BOOLEAN);
    v_push BOOLEAN := COALESCE((p_payload->>'push_notifications')::BOOLEAN, (p_payload->>'pushNotifications')::BOOLEAN);
    v_weekly BOOLEAN := COALESCE((p_payload->>'weekly_reports')::BOOLEAN, (p_payload->>'weeklyReports')::BOOLEAN);
BEGIN
    UPDATE public.platform_users SET
        full_name = COALESCE(v_full_name, full_name),
        phone = COALESCE(v_phone, phone),
        avatar_url = COALESCE(v_avatar, avatar_url),
        bio = COALESCE(v_bio, bio),
        date_of_birth = COALESCE(v_dob, date_of_birth),
        gender = COALESCE(v_gender, gender),
        blood_group = COALESCE(v_blood, blood_group),
        nationality = COALESCE(v_nat, nationality),
        religion = COALESCE(v_rel, religion),
        category = COALESCE(v_cat, category),
        language = COALESCE(v_lang, language),
        timezone = COALESCE(v_tz, timezone),
        preferred_theme = COALESCE(v_theme, preferred_theme),
        preferred_primary_color = COALESCE(v_color, preferred_primary_color),
        address = COALESCE(v_addr, address),
        address_line1 = COALESCE(v_addr1, address_line1),
        address_line2 = COALESCE(v_addr2, address_line2),
        city = COALESCE(v_city, city),
        state = COALESCE(v_state, state),
        pincode = COALESCE(v_pin, pincode),
        country = COALESCE(v_country, country),
        alternative_email = COALESCE(v_alt_email, alternative_email),
        alternative_phone = COALESCE(v_alt_phone, alternative_phone),
        emergency_contact_name = COALESCE(v_em_name, emergency_contact_name),
        emergency_contact_relation = COALESCE(v_em_rel, emergency_contact_relation),
        emergency_contact_phone = COALESCE(v_em_phone, emergency_contact_phone),
        email_notifications = COALESCE(v_em_notif, email_notifications),
        sms_alerts = COALESCE(v_sms, sms_alerts),
        push_notifications = COALESCE(v_push, push_notifications),
        weekly_reports = COALESCE(v_weekly, weekly_reports),
        updated_at = NOW()
    WHERE id = p_user_id;

    RETURN public.fn_platform_compat_my_profile(p_user_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_my_profile_add_doc(
    p_user_id UUID,
    p_doc_type TEXT,
    p_file_name TEXT,
    p_file_url TEXT,
    p_file_size INT DEFAULT 0,
    p_mime_type TEXT DEFAULT 'application/octet-stream'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID;
BEGIN
    INSERT INTO public.platform_user_documents
        (platform_user_id, document_type, file_name, file_url, file_size, mime_type)
    VALUES
        (p_user_id, COALESCE(NULLIF(TRIM(p_doc_type), ''), 'Document'), p_file_name, p_file_url, p_file_size, p_mime_type)
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'file_url', p_file_url);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_my_profile_delete_doc(
    p_user_id UUID,
    p_doc_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.platform_user_documents
    WHERE id = p_doc_id AND platform_user_id = p_user_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Document not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- ============================================================================
-- 5. Complete Work Management CRUD SPs (Single/Bulk Delete, Sprints, Checklists, Comments)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_delete_work_item(p_item_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.platform_work_items SET parent_id = NULL WHERE parent_id = p_item_id;
    DELETE FROM public.platform_work_comments WHERE work_item_id = p_item_id;
    DELETE FROM public.platform_work_checklists WHERE work_item_id = p_item_id;
    DELETE FROM public.platform_work_items WHERE id = p_item_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_bulk_delete(p_item_ids UUID[])
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_cnt INT := 0;
BEGIN
    UPDATE public.platform_work_items SET parent_id = NULL WHERE parent_id = ANY(p_item_ids);
    DELETE FROM public.platform_work_comments WHERE work_item_id = ANY(p_item_ids);
    DELETE FROM public.platform_work_checklists WHERE work_item_id = ANY(p_item_ids);
    WITH del AS (
        DELETE FROM public.platform_work_items WHERE id = ANY(p_item_ids) RETURNING id
    )
    SELECT COUNT(*) INTO v_cnt FROM del;
    RETURN jsonb_build_object('success', TRUE, 'deleted_count', v_cnt);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_bulk_update(
    p_item_ids UUID[],
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_status TEXT := CASE
        WHEN p_payload ? 'status' THEN CASE LOWER(REPLACE(TRIM(p_payload->>'status'), ' ', '_'))
            WHEN 'new' THEN 'todo'
            WHEN 'active' THEN 'in_progress'
            WHEN 'resolved' THEN 'in_review'
            WHEN 'completed' THEN 'done'
            WHEN 'done' THEN 'done'
            WHEN 'in_progress' THEN 'in_progress'
            WHEN 'in_review' THEN 'in_review'
            WHEN 'backlog' THEN 'backlog'
            ELSE 'todo'
        END
        ELSE NULL
    END;
    v_priority TEXT := CASE WHEN p_payload ? 'priority' THEN LOWER(TRIM(p_payload->>'priority')) ELSE NULL END;
    v_sprint_id UUID := CASE WHEN NULLIF(TRIM(COALESCE(p_payload->>'sprint_id', '')), '') IS NOT NULL THEN (p_payload->>'sprint_id')::UUID ELSE NULL END;
    v_assignee_id UUID := CASE WHEN NULLIF(TRIM(COALESCE(p_payload->>'assignee_id', '')), '') IS NOT NULL THEN (p_payload->>'assignee_id')::UUID ELSE NULL END;
BEGIN
    UPDATE public.platform_work_items
    SET
        status = COALESCE(v_status, status),
        priority = COALESCE(v_priority, priority),
        sprint_id = CASE WHEN p_payload ? 'sprint_id' THEN v_sprint_id ELSE sprint_id END,
        assignee_id = CASE WHEN p_payload ? 'assignee_id' THEN v_assignee_id ELSE assignee_id END,
        updated_at = NOW()
    WHERE id = ANY(p_item_ids);
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_sprint_action(
    p_sprint_id UUID,
    p_action TEXT,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_sp RECORD;
    v_new_id UUID;
BEGIN
    SELECT * INTO v_sp FROM public.platform_work_sprints WHERE id = p_sprint_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Sprint not found'); END IF;

    IF LOWER(p_action) = 'delete' THEN
        UPDATE public.platform_work_items SET sprint_id = NULL WHERE sprint_id = p_sprint_id;
        DELETE FROM public.platform_work_sprints WHERE id = p_sprint_id;
        RETURN jsonb_build_object('success', TRUE);
    ELSIF LOWER(p_action) = 'start' THEN
        UPDATE public.platform_work_sprints SET status = 'active', updated_at = NOW() WHERE id = p_sprint_id;
    ELSIF LOWER(p_action) = 'complete' THEN
        UPDATE public.platform_work_sprints SET status = 'completed', updated_at = NOW() WHERE id = p_sprint_id;
    ELSIF LOWER(p_action) = 'cancel' THEN
        UPDATE public.platform_work_sprints SET status = 'cancelled', updated_at = NOW() WHERE id = p_sprint_id;
    ELSIF LOWER(p_action) = 'duplicate' THEN
        INSERT INTO public.platform_work_sprints (name, goal, status, board_id, start_date, end_date, created_by)
        VALUES (v_sp.name || ' (Copy)', v_sp.goal, 'planned', v_sp.board_id, v_sp.start_date, v_sp.end_date, p_actor_id)
        RETURNING id INTO v_new_id;
        RETURN jsonb_build_object('success', TRUE, 'id', v_new_id);
    END IF;

    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_add_comment(
    p_item_id UUID,
    p_author_id UUID,
    p_body TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID;
BEGIN
    INSERT INTO public.platform_work_comments (work_item_id, author_id, comment)
    VALUES (p_item_id, p_author_id, p_body)
    RETURNING id INTO v_id;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_add_checklist(
    p_item_id UUID,
    p_title TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID;
BEGIN
    INSERT INTO public.platform_work_checklists (work_item_id, title, is_completed)
    VALUES (p_item_id, p_title, FALSE)
    RETURNING id INTO v_id;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_toggle_checklist(
    p_check_id UUID,
    p_is_done BOOLEAN DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.platform_work_checklists
    SET is_completed = COALESCE(p_is_done, NOT is_completed)
    WHERE id = p_check_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_delete_checklist(p_check_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.platform_work_checklists WHERE id = p_check_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;
