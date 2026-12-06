-- ============================================================================
-- Migration 660: Secure Controlled School Support Sessions & Approvals
-- Description:
--   Implements zero-password-impersonation, time-bound, permission-scoped,
--   approval-gated, fully audited support sessions for troubleshooting schools.
-- ============================================================================

BEGIN;

-- 1. Support Sessions
CREATE TABLE IF NOT EXISTS public.support_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    session_code TEXT NOT NULL UNIQUE,
    platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    target_context_role TEXT NOT NULL DEFAULT 'school_support_viewer',
    target_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    reason TEXT NOT NULL CHECK (char_length(trim(reason)) >= 10),
    ticket_id UUID REFERENCES public.it_support_tickets(id) ON DELETE SET NULL,
    status TEXT NOT NULL DEFAULT 'active' CHECK (
        status IN ('pending_approval', 'active', 'expired', 'revoked', 'ended', 'rejected')
    ),
    requires_approval BOOLEAN NOT NULL DEFAULT FALSE,
    duration_minutes INT NOT NULL DEFAULT 30 CHECK (duration_minutes BETWEEN 5 AND 240),
    started_at TIMESTAMPTZ,
    expires_at TIMESTAMPTZ,
    ended_at TIMESTAMPTZ,
    ended_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    revoke_reason TEXT,
    ip_address TEXT,
    user_agent TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_support_sessions_actor
    ON public.support_sessions(platform_user_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_support_sessions_school
    ON public.support_sessions(school_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_support_sessions_active_expiry
    ON public.support_sessions(status, expires_at) WHERE status = 'active';

-- 2. Support Session Scoped Permissions
CREATE TABLE IF NOT EXISTS public.support_session_permissions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id UUID NOT NULL REFERENCES public.support_sessions(id) ON DELETE CASCADE,
    permission_key TEXT NOT NULL,
    is_sensitive BOOLEAN NOT NULL DEFAULT FALSE,
    granted BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (session_id, permission_key)
);

CREATE INDEX IF NOT EXISTS idx_support_session_perms_session
    ON public.support_session_permissions(session_id, granted);

-- 3. Support Access Approvals (Mandatory when sensitive permissions are requested)
CREATE TABLE IF NOT EXISTS public.support_access_approvals (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id UUID NOT NULL UNIQUE REFERENCES public.support_sessions(id) ON DELETE CASCADE,
    requested_by UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    approved_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
    decision_note TEXT,
    decided_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 4. Support Session Action Events (Every privileged action taken inside a support session)
CREATE TABLE IF NOT EXISTS public.support_session_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id UUID NOT NULL REFERENCES public.support_sessions(id) ON DELETE CASCADE,
    platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    http_method TEXT NOT NULL,
    endpoint_path TEXT NOT NULL,
    action TEXT NOT NULL,
    resource TEXT NOT NULL,
    resource_id TEXT,
    status_code INT NOT NULL DEFAULT 200,
    correlation_id TEXT,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_support_session_events_session
    ON public.support_session_events(session_id, created_at DESC);

-- 5. Support Session Permission Catalog (Data-driven for UI selection)
CREATE TABLE IF NOT EXISTS public.support_permission_definitions (
    permission_key TEXT PRIMARY KEY,
    label TEXT NOT NULL,
    category TEXT NOT NULL,
    description TEXT,
    is_sensitive BOOLEAN NOT NULL DEFAULT FALSE,
    maps_to_school_keys TEXT[] NOT NULL DEFAULT ARRAY[]::text[],
    display_order INT NOT NULL DEFAULT 0
);

INSERT INTO public.support_permission_definitions (permission_key, label, category, description, is_sensitive, maps_to_school_keys, display_order)
VALUES
    ('school.profile.read', 'View School Profile & Config', 'General', 'Read institute profile, modules, and general settings.', FALSE, ARRAY['dashboard.screen.main.view', 'system_config.screen.main.view', 'system_config.screen.main.read'], 10),
    ('students.read', 'View Students Directory', 'Academics', 'Read student rosters and academic enrollment info.', FALSE, ARRAY['students_admin.screen.main.view', 'students_admin.screen.main.read', 'classes.screen.main.view'], 20),
    ('attendance.read', 'View Attendance Records', 'Academics', 'Inspect student and staff attendance logs.', FALSE, ARRAY['attendance.screen.main.view', 'attendance.screen.main.read'], 30),
    ('attendance.troubleshoot', 'Troubleshoot & Fix Attendance', 'Academics', 'Correct attendance sync discrepancies during support.', FALSE, ARRAY['attendance.screen.main.update', 'attendance.feature.mark_attendance'], 31),
    ('fees.read', 'View Fee Structures & Ledgers', 'Finance', 'Inspect fee structures and payment statuses (read-only).', FALSE, ARRAY['payment_management.screen.main.view', 'student_fees.screen.main.view'], 40),
    ('reports.read', 'View Exams & Assessment Reports', 'Academics', 'Inspect exam schedules, marksheets, and templates.', FALSE, ARRAY['exams.screen.main.view', 'results_assessment.screen.main.view'], 50),
    ('configuration.read', 'Inspect Roles, Lookups & Modules', 'Configuration', 'Inspect school RBAC roles, lookups, and module toggles.', FALSE, ARRAY['roles_permissions.screen.main.view', 'lookups.screen.main.view', 'modules_mgmt.screen.main.view'], 60),
    ('fees.manage', 'Modify Financial & Fee Records', 'Sensitive', 'Create/adjust invoices, fee waivers, or payment reconciliations.', TRUE, ARRAY['payment_management.screen.main.update', 'student_fees.screen.main.update'], 70),
    ('bulk.export', 'Bulk Export School Data', 'Sensitive', 'Export CSV/XLSX datasets from the school environment.', TRUE, ARRAY['students_admin.feature.export', 'attendance.feature.export', 'users.feature.export'], 80),
    ('records.delete', 'Delete School Records', 'Sensitive', 'Delete corrupted or duplicate records inside the school tenant.', TRUE, ARRAY['students_admin.screen.main.delete', 'classes.screen.main.delete'], 90)
ON CONFLICT (permission_key) DO UPDATE SET
    label = EXCLUDED.label,
    category = EXCLUDED.category,
    description = EXCLUDED.description,
    is_sensitive = EXCLUDED.is_sensitive,
    maps_to_school_keys = EXCLUDED.maps_to_school_keys,
    display_order = EXCLUDED.display_order;

COMMIT;
