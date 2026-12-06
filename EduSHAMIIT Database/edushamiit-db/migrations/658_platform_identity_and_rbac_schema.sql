-- ============================================================================
-- Migration 658: Platform Owner Identity, Roles, Permissions & Session Schema
-- Description:
--   Establishes a strict authorization boundary between SaaS Platform Staff
--   and School ERP Tenants without duplicating Supabase Auth passwords.
--   Includes last-Platform-Owner protection triggers and safe backfill of
--   existing super_admin accounts into platform_users.
-- ============================================================================

BEGIN;

-- 1. Platform Roles
CREATE TABLE IF NOT EXISTS public.platform_roles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL UNIQUE,
    display_name TEXT NOT NULL,
    description TEXT,
    hierarchy_level INT NOT NULL DEFAULT 3,
    is_system_owner BOOLEAN NOT NULL DEFAULT FALSE,
    is_system_role BOOLEAN NOT NULL DEFAULT TRUE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_by UUID,
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. Platform Permissions Catalog
CREATE TABLE IF NOT EXISTS public.platform_permissions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    permission_key TEXT NOT NULL UNIQUE,
    module_key TEXT NOT NULL,
    module_name TEXT NOT NULL,
    action TEXT NOT NULL,
    label TEXT NOT NULL,
    description TEXT,
    is_sensitive BOOLEAN NOT NULL DEFAULT FALSE,
    display_order INT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_platform_permissions_module
    ON public.platform_permissions(module_key, display_order);

-- 3. Platform Role <-> Permission Matrix
CREATE TABLE IF NOT EXISTS public.platform_role_permissions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    role_id UUID NOT NULL REFERENCES public.platform_roles(id) ON DELETE CASCADE,
    permission_id UUID REFERENCES public.platform_permissions(id) ON DELETE CASCADE,
    permission_key TEXT NOT NULL REFERENCES public.platform_permissions(permission_key) ON DELETE CASCADE,
    effect TEXT NOT NULL DEFAULT 'allow' CHECK (effect IN ('allow', 'deny')),
    granted_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (role_id, permission_key)
);

CREATE INDEX IF NOT EXISTS idx_platform_role_perms_role
    ON public.platform_role_permissions(role_id, effect);

-- 4. Platform Users (linked to auth.users, isolated from school user directories)
CREATE TABLE IF NOT EXISTS public.platform_users (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    email TEXT NOT NULL UNIQUE,
    full_name TEXT NOT NULL,
    phone TEXT,
    avatar_url TEXT,
    department TEXT DEFAULT 'Platform Operations',
    designation TEXT DEFAULT 'Platform Administrator',
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive', 'suspended')),
    is_platform_owner BOOLEAN NOT NULL DEFAULT FALSE,
    mfa_enabled BOOLEAN NOT NULL DEFAULT FALSE,
    mfa_enforced BOOLEAN NOT NULL DEFAULT TRUE,
    mfa_secret_enc TEXT,
    mfa_backup_codes JSONB NOT NULL DEFAULT '[]'::jsonb,
    all_schools_scope BOOLEAN NOT NULL DEFAULT TRUE,
    failed_login_attempts INT NOT NULL DEFAULT 0,
    locked_until TIMESTAMPTZ,
    last_login_at TIMESTAMPTZ,
    last_login_ip TEXT,
    created_by UUID,
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_platform_users_status
    ON public.platform_users(status) WHERE deleted_at IS NULL;

-- 5. Platform User Roles (Many-to-Many)
CREATE TABLE IF NOT EXISTS public.platform_user_roles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    role_id UUID NOT NULL REFERENCES public.platform_roles(id) ON DELETE RESTRICT,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    assigned_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    assigned_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (platform_user_id, role_id)
);

CREATE INDEX IF NOT EXISTS idx_platform_user_roles_user
    ON public.platform_user_roles(platform_user_id, is_active);

-- 6. Platform Staff School Scope Restrictions
CREATE TABLE IF NOT EXISTS public.platform_user_school_scopes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    granted_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (platform_user_id, school_id)
);

CREATE INDEX IF NOT EXISTS idx_platform_user_school_scopes_school
    ON public.platform_user_school_scopes(school_id);

-- 7. Platform Admin Sessions (Supports immediate server-side revocation)
CREATE TABLE IF NOT EXISTS public.platform_admin_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    token_jti TEXT NOT NULL UNIQUE,
    ip_address TEXT,
    user_agent TEXT,
    device_name TEXT,
    browser_name TEXT,
    location TEXT,
    mfa_verified BOOLEAN NOT NULL DEFAULT FALSE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    expires_at TIMESTAMPTZ NOT NULL,
    revoked_at TIMESTAMPTZ,
    revoked_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    revoke_reason TEXT,
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_platform_admin_sessions_user_active
    ON public.platform_admin_sessions(platform_user_id, is_active, expires_at DESC);

-- 8. Platform Login History (Success, Failures, Suspicious Login Detection)
CREATE TABLE IF NOT EXISTS public.platform_login_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform_user_id UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    email TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('success', 'failed', 'mfa_failed', 'locked', 'suspicious', 'logout')),
    failure_reason TEXT,
    ip_address TEXT,
    user_agent TEXT,
    location TEXT,
    is_suspicious BOOLEAN NOT NULL DEFAULT FALSE,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_platform_login_history_created
    ON public.platform_login_history(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_platform_login_history_user
    ON public.platform_login_history(platform_user_id, created_at DESC);

-- 9. Platform Role & Permission Change History
CREATE TABLE IF NOT EXISTS public.platform_role_change_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    role_id UUID REFERENCES public.platform_roles(id) ON DELETE SET NULL,
    role_code TEXT,
    actor_id UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    action TEXT NOT NULL,
    previous_state JSONB NOT NULL DEFAULT '{}'::jsonb,
    new_state JSONB NOT NULL DEFAULT '{}'::jsonb,
    reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_platform_role_change_history_role
    ON public.platform_role_change_history(role_id, created_at DESC);

-- 10. Trigger: Protect Final Active PLATFORM_OWNER from Deactivation/Removal
CREATE OR REPLACE FUNCTION public.fn_protect_last_platform_owner()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_owner_role_id UUID;
    v_remaining_owners INT;
BEGIN
    SELECT id INTO v_owner_role_id
    FROM public.platform_roles
    WHERE code = 'PLATFORM_OWNER'
    LIMIT 1;

    IF v_owner_role_id IS NULL THEN
        RETURN COALESCE(NEW, OLD);
    END IF;

    IF TG_TABLE_NAME = 'platform_users' THEN
        IF (TG_OP = 'DELETE' OR (TG_OP = 'UPDATE' AND (NEW.status <> 'active' OR NEW.deleted_at IS NOT NULL))) THEN
            IF EXISTS (
                SELECT 1 FROM public.platform_user_roles pur
                WHERE pur.platform_user_id = OLD.id
                  AND pur.role_id = v_owner_role_id
                  AND pur.is_active = TRUE
            ) THEN
                SELECT COUNT(DISTINCT pu.id) INTO v_remaining_owners
                FROM public.platform_users pu
                JOIN public.platform_user_roles pur ON pur.platform_user_id = pu.id
                WHERE pur.role_id = v_owner_role_id
                  AND pur.is_active = TRUE
                  AND pu.status = 'active'
                  AND pu.deleted_at IS NULL
                  AND pu.id <> OLD.id;

                IF v_remaining_owners < 1 THEN
                    RAISE EXCEPTION 'Cannot deactivate or delete the final active PLATFORM_OWNER account.';
                END IF;
            END IF;
        END IF;
    ELSIF TG_TABLE_NAME = 'platform_user_roles' THEN
        IF (TG_OP = 'DELETE' OR (TG_OP = 'UPDATE' AND (NEW.is_active = FALSE OR NEW.role_id <> v_owner_role_id))) THEN
            IF OLD.role_id = v_owner_role_id AND OLD.is_active = TRUE THEN
                SELECT COUNT(DISTINCT pu.id) INTO v_remaining_owners
                FROM public.platform_users pu
                JOIN public.platform_user_roles pur ON pur.platform_user_id = pu.id
                WHERE pur.role_id = v_owner_role_id
                  AND pur.is_active = TRUE
                  AND pu.status = 'active'
                  AND pu.deleted_at IS NULL
                  AND pur.id <> OLD.id;

                IF v_remaining_owners < 1 THEN
                    RAISE EXCEPTION 'Cannot remove the final active PLATFORM_OWNER role assignment.';
                END IF;
            END IF;
        END IF;
    END IF;

    RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_last_platform_owner_user ON public.platform_users;
CREATE TRIGGER trg_protect_last_platform_owner_user
    BEFORE UPDATE OR DELETE ON public.platform_users
    FOR EACH ROW
    EXECUTE FUNCTION public.fn_protect_last_platform_owner();

DROP TRIGGER IF EXISTS trg_protect_last_platform_owner_role ON public.platform_user_roles;
CREATE TRIGGER trg_protect_last_platform_owner_role
    BEFORE UPDATE OR DELETE ON public.platform_user_roles
    FOR EACH ROW
    EXECUTE FUNCTION public.fn_protect_last_platform_owner();

-- 11. Seed Default Platform Roles
INSERT INTO public.platform_roles (code, name, display_name, description, hierarchy_level, is_system_owner, is_system_role)
VALUES
    ('PLATFORM_OWNER', 'platform_owner', 'Platform Owner', 'Full commercial & technical ownership of the SaaS platform, including root role governance.', 1, TRUE, TRUE),
    ('PLATFORM_SUPER_ADMIN', 'platform_super_admin', 'Platform Super Admin', 'Full operational management across schools, subscriptions, support, and configuration.', 2, FALSE, TRUE),
    ('TECHNICAL_ADMIN', 'technical_admin', 'Technical Admin', 'Infrastructure, backups, API gateway, global configuration, and technical troubleshooting.', 3, FALSE, TRUE),
    ('BILLING_MANAGER', 'billing_manager', 'Billing Manager', 'Subscription plans, school billing, invoices, payments, and revenue analytics.', 3, FALSE, TRUE),
    ('PLATFORM_SUPPORT', 'platform_support', 'Platform Support', 'Ticket resolution and time-bound permission-scoped school support sessions.', 4, FALSE, TRUE),
    ('AUDITOR', 'auditor', 'Platform Auditor', 'Read-only access to audit logs, compliance records, agreements, and analytics.', 5, FALSE, TRUE)
ON CONFLICT (code) DO UPDATE SET
    display_name = EXCLUDED.display_name,
    description = EXCLUDED.description,
    hierarchy_level = EXCLUDED.hierarchy_level,
    is_system_owner = EXCLUDED.is_system_owner;

-- 12. Seed Platform Permissions Catalog
INSERT INTO public.platform_permissions (permission_key, module_key, module_name, action, label, description, is_sensitive, display_order)
VALUES
    ('platform.dashboard.read', 'dashboard', 'Platform Dashboard', 'read', 'View Platform Dashboard', 'View SaaS KPIs, revenue summary, and system health.', FALSE, 10),
    ('platform.schools.read', 'schools', 'School Management', 'read', 'View Schools', 'Browse school directory, profiles, and status.', FALSE, 20),
    ('platform.schools.create', 'schools', 'School Management', 'create', 'Register Schools', 'Create new schools and send admin invitations.', FALSE, 21),
    ('platform.schools.update', 'schools', 'School Management', 'update', 'Update Schools', 'Edit school details, domain, branding, and configuration.', FALSE, 22),
    ('platform.schools.suspend', 'schools', 'School Management', 'suspend', 'Suspend / Reactivate Schools', 'Suspend or reactivate school tenant access.', TRUE, 23),
    ('platform.schools.delete', 'schools', 'School Management', 'delete', 'Delete Schools', 'Process authorized school deletion after retention checks.', TRUE, 24),
    ('platform.users.read', 'users', 'Platform Users', 'read', 'View Platform Users', 'View internal platform staff directory and sessions.', FALSE, 30),
    ('platform.users.manage', 'users', 'Platform Users', 'manage', 'Manage Platform Users', 'Create, invite, update, scope, and deactivate platform staff.', TRUE, 31),
    ('platform.roles.read', 'roles', 'Platform Roles', 'read', 'View Platform Roles', 'View platform roles, permission matrix, and history.', FALSE, 40),
    ('platform.roles.manage', 'roles', 'Platform Roles', 'manage', 'Manage Platform Roles', 'Create/edit platform roles and permission assignments.', TRUE, 41),
    ('platform.subscriptions.read', 'subscriptions', 'Subscriptions & Billing', 'read', 'View Subscriptions & Billing', 'View plans, school subscriptions, invoices, and payments.', FALSE, 50),
    ('platform.subscriptions.manage', 'subscriptions', 'Subscriptions & Billing', 'manage', 'Manage Plans & Subscriptions', 'Create/edit plans, upgrade/downgrade/renew/cancel subscriptions.', TRUE, 51),
    ('platform.billing.manage', 'subscriptions', 'Subscriptions & Billing', 'billing', 'Manage Invoices & Payments', 'Issue invoices, reconcile payments, and process refunds.', TRUE, 52),
    ('platform.analytics.read', 'analytics', 'Analytics & Reports', 'read', 'View Platform Analytics', 'View aggregate SaaS growth, revenue, churn, and usage analytics.', FALSE, 60),
    ('platform.analytics.export', 'analytics', 'Analytics & Reports', 'export', 'Export Analytics Reports', 'Export aggregate platform reports (CSV/XLSX/PDF).', FALSE, 61),
    ('platform.audit.read', 'audit', 'Audit Logs', 'read', 'View Platform Audit Logs', 'Inspect immutable platform and support audit logs.', FALSE, 70),
    ('platform.audit.export', 'audit', 'Audit Logs', 'export', 'Export Audit Logs', 'Export platform audit trails for compliance review.', TRUE, 71),
    ('platform.support.read', 'support', 'School Support Access', 'read', 'View Support Sessions', 'View active and historical school support sessions.', FALSE, 80),
    ('platform.support.create', 'support', 'School Support Access', 'create', 'Start Support Sessions', 'Request or start audited support sessions for schools.', TRUE, 81),
    ('platform.support.approve', 'support', 'School Support Access', 'approve', 'Approve Sensitive Support Access', 'Approve or reject support session requests with sensitive scopes.', TRUE, 82),
    ('platform.support.sensitive', 'support', 'School Support Access', 'sensitive', 'Perform Sensitive Support Actions', 'Use sensitive support scopes (fees/export/delete) inside approved sessions.', TRUE, 83),
    ('platform.tickets.read', 'tickets', 'Support Tickets', 'read', 'View Support Tickets', 'View school support tickets and SLA status.', FALSE, 90),
    ('platform.tickets.manage', 'tickets', 'Support Tickets', 'manage', 'Manage Support Tickets', 'Assign, escalate, reply, and add internal notes to tickets.', FALSE, 91),
    ('platform.configuration.read', 'configuration', 'Global Configuration', 'read', 'View Global Configuration', 'View global SaaS settings, providers, and config versions.', FALSE, 100),
    ('platform.configuration.manage', 'configuration', 'Global Configuration', 'manage', 'Manage Global Configuration', 'Modify global branding, providers, maintenance mode, and secrets.', TRUE, 101),
    ('platform.data.read', 'data_storage', 'Data & Storage', 'read', 'View Storage & Backups', 'Monitor per-school storage, DB usage, and backup status.', FALSE, 110),
    ('platform.data.manage', 'data_storage', 'Data & Storage', 'manage', 'Manage Data & Backups', 'Trigger backups, exports, and deletion workflows.', TRUE, 111),
    ('platform.compliance.read', 'compliance', 'Legal & Compliance', 'read', 'View Legal & DPDP Records', 'View agreements, acceptances, DPDP requests, and incidents.', FALSE, 120),
    ('platform.compliance.manage', 'compliance', 'Legal & Compliance', 'manage', 'Manage Legal & DPDP Workflows', 'Publish agreement versions, process DPDP requests, and log incidents.', TRUE, 121),
    ('platform.notifications.read', 'notifications', 'Platform Notifications', 'read', 'View Platform Notifications', 'View announcements, reminders, and delivery logs.', FALSE, 130),
    ('platform.notifications.manage', 'notifications', 'Platform Notifications', 'manage', 'Send Platform Notifications', 'Publish announcements, maintenance alerts, and reminders.', FALSE, 131),
    ('platform.security.read', 'security', 'Security Center', 'read', 'View Security Center', 'Monitor login history, suspicious activity, and active sessions.', FALSE, 140),
    ('platform.security.manage', 'security', 'Security Center', 'manage', 'Manage Platform Security', 'Revoke sessions, enforce MFA, and manage rate-limit policies.', TRUE, 141)
ON CONFLICT (permission_key) DO UPDATE SET
    module_key = EXCLUDED.module_key,
    module_name = EXCLUDED.module_name,
    action = EXCLUDED.action,
    label = EXCLUDED.label,
    description = EXCLUDED.description,
    is_sensitive = EXCLUDED.is_sensitive,
    display_order = EXCLUDED.display_order;

-- 13. Seed Default Role -> Permission Grants
-- PLATFORM_OWNER & PLATFORM_SUPER_ADMIN get all permissions (PLATFORM_OWNER also protected as system owner)
INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect)
SELECT r.id, p.id, p.permission_key, 'allow'
FROM public.platform_roles r
CROSS JOIN public.platform_permissions p
WHERE r.code IN ('PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN')
ON CONFLICT (role_id, permission_key) DO NOTHING;

-- TECHNICAL_ADMIN
INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect)
SELECT r.id, p.id, p.permission_key, 'allow'
FROM public.platform_roles r
JOIN public.platform_permissions p ON p.permission_key IN (
    'platform.dashboard.read', 'platform.schools.read', 'platform.schools.update',
    'platform.analytics.read', 'platform.audit.read',
    'platform.support.read', 'platform.support.create',
    'platform.tickets.read', 'platform.tickets.manage',
    'platform.configuration.read', 'platform.configuration.manage',
    'platform.data.read', 'platform.data.manage',
    'platform.notifications.read', 'platform.security.read', 'platform.security.manage'
)
WHERE r.code = 'TECHNICAL_ADMIN'
ON CONFLICT (role_id, permission_key) DO NOTHING;

-- BILLING_MANAGER
INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect)
SELECT r.id, p.id, p.permission_key, 'allow'
FROM public.platform_roles r
JOIN public.platform_permissions p ON p.permission_key IN (
    'platform.dashboard.read', 'platform.schools.read', 'platform.schools.suspend',
    'platform.subscriptions.read', 'platform.subscriptions.manage', 'platform.billing.manage',
    'platform.analytics.read', 'platform.analytics.export',
    'platform.notifications.read', 'platform.notifications.manage',
    'platform.tickets.read'
)
WHERE r.code = 'BILLING_MANAGER'
ON CONFLICT (role_id, permission_key) DO NOTHING;

-- PLATFORM_SUPPORT
INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect)
SELECT r.id, p.id, p.permission_key, 'allow'
FROM public.platform_roles r
JOIN public.platform_permissions p ON p.permission_key IN (
    'platform.dashboard.read', 'platform.schools.read',
    'platform.support.read', 'platform.support.create',
    'platform.tickets.read', 'platform.tickets.manage',
    'platform.notifications.read'
)
WHERE r.code = 'PLATFORM_SUPPORT'
ON CONFLICT (role_id, permission_key) DO NOTHING;

-- AUDITOR
INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect)
SELECT r.id, p.id, p.permission_key, 'allow'
FROM public.platform_roles r
JOIN public.platform_permissions p ON p.permission_key IN (
    'platform.dashboard.read', 'platform.schools.read',
    'platform.users.read', 'platform.roles.read',
    'platform.subscriptions.read', 'platform.analytics.read', 'platform.analytics.export',
    'platform.audit.read', 'platform.audit.export',
    'platform.support.read', 'platform.tickets.read',
    'platform.configuration.read', 'platform.data.read',
    'platform.compliance.read', 'platform.security.read'
)
WHERE r.code = 'AUDITOR'
ON CONFLICT (role_id, permission_key) DO NOTHING;

-- 14. Backfill existing active super_admin accounts (excluding system.daemon) into platform_users
INSERT INTO public.platform_users (
    id, email, full_name, phone, avatar_url, status, is_platform_owner, mfa_enabled, mfa_enforced, all_schools_scope
)
SELECT
    p.id,
    LOWER(TRIM(p.email)),
    COALESCE(NULLIF(TRIM(p.full_name), ''), 'Platform Owner'),
    p.phone,
    p.avatar_url,
    'active',
    TRUE,
    COALESCE(p.two_factor_enabled, FALSE),
    FALSE, -- Do not break existing dev accounts until MFA is enrolled; admins can enforce per-user/globally
    TRUE
FROM public.profiles p
JOIN auth.users au ON au.id = p.id
WHERE LOWER(p.role) IN ('super_admin', 'superadmin')
  AND LOWER(COALESCE(p.email, '')) <> 'system.daemon@edushamiit.internal'
  AND p.email IS NOT NULL
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.platform_user_roles (platform_user_id, role_id, is_active)
SELECT pu.id, pr.id, TRUE
FROM public.platform_users pu
JOIN public.platform_roles pr ON pr.code = 'PLATFORM_OWNER'
WHERE pu.is_platform_owner = TRUE
ON CONFLICT (platform_user_id, role_id) DO NOTHING;

COMMIT;
