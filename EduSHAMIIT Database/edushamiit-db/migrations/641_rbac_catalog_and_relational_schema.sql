-- ============================================================================
-- Migration 641: Enterprise Dynamic RBAC Schema, Catalog & Multi-Tenant Roles
-- Description:
--   1. Enhances public.app_roles with is_system_root, portal_access,
--      default_scope, perm_version, and tenant-scoped unique constraints.
--   2. Adds profiles.role_id + bidirectional sync trigger with profiles.role.
--   3. Creates public.rbac_permission_catalog (Modules -> Screens -> Tabs ->
--      Features -> CRUD), public.rbac_role_permissions (draft/published +
--      allow/deny + data scopes), public.rbac_user_overrides, and
--      public.rbac_role_versions.
--   4. Fixes tenant_iso_app_roles RLS to permit reading global templates.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Enhance public.app_roles for Enterprise Multi-Tenant Dynamic RBAC
-- ----------------------------------------------------------------------------
ALTER TABLE public.app_roles
    ADD COLUMN IF NOT EXISTS is_system_root BOOLEAN NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS portal_access TEXT[] NOT NULL DEFAULT ARRAY['ADMIN']::text[],
    ADD COLUMN IF NOT EXISTS default_scope TEXT NOT NULL DEFAULT 'INSTITUTE',
    ADD COLUMN IF NOT EXISTS perm_version INT NOT NULL DEFAULT 1;

UPDATE public.app_roles
SET is_system_root = TRUE,
    portal_access = ARRAY['ADMIN', 'ACADEMIC', 'DRIVER']::text[],
    default_scope = 'ALL_INSTITUTES'
WHERE LOWER(name) = 'super_admin';

UPDATE public.app_roles
SET portal_access = ARRAY['ACADEMIC']::text[],
    default_scope = CASE WHEN LOWER(name) = 'teacher' THEN 'CLASS_SECTION' ELSE 'SELF' END
WHERE LOWER(name) IN ('student', 'parent', 'teacher');

UPDATE public.app_roles
SET portal_access = ARRAY['DRIVER', 'ADMIN']::text[],
    default_scope = 'ASSIGNED'
WHERE LOWER(name) = 'driver';

-- Drop global UNIQUE(name)/(code) and global FK so institutions can create
-- isolated custom roles with their own names/codes cleanly.
ALTER TABLE public.profiles
    DROP CONSTRAINT IF EXISTS profiles_role_fkey;

ALTER TABLE public.app_roles
    DROP CONSTRAINT IF EXISTS app_roles_name_key,
    DROP CONSTRAINT IF EXISTS app_roles_code_key;

DROP INDEX IF EXISTS public.app_roles_name_key;
DROP INDEX IF EXISTS public.app_roles_code_key;

CREATE UNIQUE INDEX IF NOT EXISTS uq_app_roles_tenant_name
    ON public.app_roles (COALESCE(school_id, '00000000-0000-0000-0000-000000000000'::uuid), LOWER(TRIM(name)));

CREATE UNIQUE INDEX IF NOT EXISTS uq_app_roles_tenant_code
    ON public.app_roles (COALESCE(school_id, '00000000-0000-0000-0000-000000000000'::uuid), LOWER(TRIM(code)));

-- Fix 640 RLS policy so global templates (school_id IS NULL) remain readable
DROP POLICY IF EXISTS tenant_iso_app_roles ON public.app_roles;
CREATE POLICY tenant_iso_app_roles ON public.app_roles
    FOR SELECT TO authenticated
    USING (
        school_id IS NULL
        OR school_id = (SELECT p.school_id FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1)
    );

-- ----------------------------------------------------------------------------
-- 2. Add profiles.role_id + Sync Trigger
-- ----------------------------------------------------------------------------
ALTER TABLE public.profiles
    ADD COLUMN IF NOT EXISTS role_id UUID REFERENCES public.app_roles(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_profiles_role_id
    ON public.profiles(role_id);

-- Backfill role_id from existing profiles.role
UPDATE public.profiles p
SET role_id = (
    SELECT r.id
    FROM public.app_roles r
    WHERE LOWER(r.name) = LOWER(p.role)
      AND (r.school_id = p.school_id OR r.school_id IS NULL)
    ORDER BY (r.school_id IS NOT NULL) DESC
    LIMIT 1
)
WHERE p.role_id IS NULL AND p.role IS NOT NULL;

CREATE OR REPLACE FUNCTION public.fn_profiles_sync_role_id()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_role RECORD;
BEGIN
    IF NEW.role_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.role_id IS DISTINCT FROM OLD.role_id) THEN
        SELECT id, name INTO v_role FROM public.app_roles WHERE id = NEW.role_id LIMIT 1;
        IF v_role.id IS NOT NULL THEN
            NEW.role := v_role.name;
        END IF;
    ELSIF NEW.role IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.role IS DISTINCT FROM OLD.role OR NEW.role_id IS NULL) THEN
        SELECT id, name INTO v_role
        FROM public.app_roles
        WHERE LOWER(name) = LOWER(NEW.role)
          AND (school_id = NEW.school_id OR school_id IS NULL)
        ORDER BY (school_id IS NOT NULL) DESC
        LIMIT 1;
        IF v_role.id IS NOT NULL THEN
            NEW.role_id := v_role.id;
            NEW.role := v_role.name;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_profiles_sync_role_id ON public.profiles;
CREATE TRIGGER trg_profiles_sync_role_id
    BEFORE INSERT OR UPDATE OF role, role_id, school_id ON public.profiles
    FOR EACH ROW
    EXECUTE FUNCTION public.fn_profiles_sync_role_id();

-- ----------------------------------------------------------------------------
-- 3. Permission Catalog (Modules -> Screens -> Tabs -> Features -> CRUD)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.rbac_permission_catalog (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    permission_key TEXT NOT NULL UNIQUE,
    module_id TEXT NOT NULL,
    module_name TEXT NOT NULL,
    portal TEXT NOT NULL DEFAULT 'ADMIN' CHECK (portal IN ('ADMIN', 'ACADEMIC', 'DRIVER', 'SHARED')),
    pillar TEXT NOT NULL DEFAULT 'General',
    screen_key TEXT NOT NULL,
    tab_key TEXT,
    feature_key TEXT,
    resource_type TEXT NOT NULL CHECK (resource_type IN ('MODULE', 'SCREEN', 'TAB', 'FEATURE', 'CRUD')),
    action TEXT NOT NULL,
    label TEXT NOT NULL,
    description TEXT,
    route_pattern TEXT,
    parent_key TEXT,
    display_order INT NOT NULL DEFAULT 0,
    is_sensitive BOOLEAN NOT NULL DEFAULT false,
    available_scopes TEXT[] NOT NULL DEFAULT ARRAY['ALL_INSTITUTES', 'INSTITUTE', 'CAMPUS', 'DEPARTMENT', 'CLASS_SECTION', 'ASSIGNED', 'SELF']::text[],
    endpoint_patterns JSONB NOT NULL DEFAULT '[]'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_rbac_catalog_portal_module
    ON public.rbac_permission_catalog(portal, pillar, module_id, display_order);
CREATE INDEX IF NOT EXISTS idx_rbac_catalog_screen
    ON public.rbac_permission_catalog(screen_key, resource_type);
CREATE INDEX IF NOT EXISTS idx_rbac_catalog_parent
    ON public.rbac_permission_catalog(parent_key);

-- ----------------------------------------------------------------------------
-- 4. Relational Role Permissions (Published & Draft + Scope)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.rbac_role_permissions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    role_id UUID NOT NULL REFERENCES public.app_roles(id) ON DELETE CASCADE,
    permission_key TEXT NOT NULL REFERENCES public.rbac_permission_catalog(permission_key) ON DELETE CASCADE,
    effect TEXT NOT NULL CHECK (effect IN ('allow', 'deny')),
    scope_level TEXT NOT NULL DEFAULT 'INSTITUTE' CHECK (
        scope_level IN ('ALL_INSTITUTES', 'INSTITUTE', 'CAMPUS', 'DEPARTMENT', 'CLASS_SECTION', 'ASSIGNED', 'SELF')
    ),
    is_draft BOOLEAN NOT NULL DEFAULT false,
    conditions JSONB NOT NULL DEFAULT '{}'::jsonb,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (role_id, permission_key, is_draft)
);

CREATE INDEX IF NOT EXISTS idx_rbac_role_perms_lookup
    ON public.rbac_role_permissions(role_id, is_draft);
CREATE INDEX IF NOT EXISTS idx_rbac_role_perms_key
    ON public.rbac_role_permissions(permission_key);

-- ----------------------------------------------------------------------------
-- 5. Per-User Permission Overrides (Exceptions & Time-Bound Grants)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.rbac_user_overrides (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    permission_key TEXT NOT NULL REFERENCES public.rbac_permission_catalog(permission_key) ON DELETE CASCADE,
    effect TEXT NOT NULL CHECK (effect IN ('allow', 'deny')),
    scope_level TEXT CHECK (
        scope_level IS NULL OR scope_level IN ('ALL_INSTITUTES', 'INSTITUTE', 'CAMPUS', 'DEPARTMENT', 'CLASS_SECTION', 'ASSIGNED', 'SELF')
    ),
    expires_at TIMESTAMPTZ,
    reason TEXT,
    granted_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (user_id, permission_key)
);

CREATE INDEX IF NOT EXISTS idx_rbac_user_overrides_user
    ON public.rbac_user_overrides(user_id, expires_at);

-- ----------------------------------------------------------------------------
-- 6. Role Permission Version Snapshots (Rollback & Compliance History)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.rbac_role_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    role_id UUID NOT NULL REFERENCES public.app_roles(id) ON DELETE CASCADE,
    school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    version_num INT NOT NULL,
    snapshot JSONB NOT NULL,
    published_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    note TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_rbac_role_versions_role
    ON public.rbac_role_versions(role_id, version_num DESC);

-- Enable RLS safely with service_role full access
ALTER TABLE public.rbac_permission_catalog ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rbac_role_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rbac_user_overrides ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rbac_role_versions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS sr_rbac_catalog ON public.rbac_permission_catalog;
CREATE POLICY sr_rbac_catalog ON public.rbac_permission_catalog FOR ALL TO service_role USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS auth_read_rbac_catalog ON public.rbac_permission_catalog;
CREATE POLICY auth_read_rbac_catalog ON public.rbac_permission_catalog FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS sr_rbac_role_perms ON public.rbac_role_permissions;
CREATE POLICY sr_rbac_role_perms ON public.rbac_role_permissions FOR ALL TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS sr_rbac_user_overrides ON public.rbac_user_overrides;
CREATE POLICY sr_rbac_user_overrides ON public.rbac_user_overrides FOR ALL TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS sr_rbac_role_versions ON public.rbac_role_versions;
CREATE POLICY sr_rbac_role_versions ON public.rbac_role_versions FOR ALL TO service_role USING (true) WITH CHECK (true);

COMMIT;
