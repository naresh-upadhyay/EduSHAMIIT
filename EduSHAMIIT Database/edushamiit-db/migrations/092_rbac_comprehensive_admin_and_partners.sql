-- ============================================================================
-- Migration 092: Comprehensive 5-Dimension RBAC for Admin & Partners Portals
-- Covers every Partner & Admin screen, subscreen, tab, feature, CRUD action,
-- role inheritance, draft/publish isolation, user overrides, and tenant scoping.
-- All database mutations run via stored procedures (no inline API RBAC SQL).
-- ============================================================================

BEGIN;

-- 1. Allow 'inherit' marker in platform_role_permission_drafts so draft edits
--    can revert a published permission back to 'inherit' without mutating
--    live platform_role_permissions prior to Publish.
DO $$
BEGIN
    ALTER TABLE public.platform_role_permission_drafts
        DROP CONSTRAINT IF EXISTS platform_role_permission_drafts_effect_check;
    ALTER TABLE public.platform_role_permission_drafts
        ADD CONSTRAINT platform_role_permission_drafts_effect_check
        CHECK (effect = ANY (ARRAY['allow'::text, 'deny'::text, 'inherit'::text]));
EXCEPTION WHEN others THEN NULL;
END $$;

-- Ensure rbac_role_permissions (Admin draft rows) also accept 'inherit' cleanly
DO $$
BEGIN
    ALTER TABLE public.rbac_role_permissions
        DROP CONSTRAINT IF EXISTS rbac_role_permissions_effect_check;
    ALTER TABLE public.rbac_role_permissions
        ADD CONSTRAINT rbac_role_permissions_effect_check
        CHECK (effect = ANY (ARRAY['allow'::text, 'deny'::text, 'inherit'::text]));
EXCEPTION WHEN others THEN NULL;
END $$;

-- Normalize platform_permissions resource_type constraint if present
DO $$
BEGIN
    ALTER TABLE public.platform_permissions
        DROP CONSTRAINT IF EXISTS platform_permissions_resource_type_check;
    ALTER TABLE public.platform_permissions
        ADD CONSTRAINT platform_permissions_resource_type_check
        CHECK (resource_type = ANY (ARRAY['MODULE'::text, 'SCREEN'::text, 'TAB'::text, 'FEATURE'::text, 'CRUD'::text]));
EXCEPTION WHEN others THEN NULL;
END $$;

-- Ensure every legacy platform_permissions row has sensible defaults
UPDATE public.platform_permissions SET
    screen_key = COALESCE(screen_key, module_key || '.main'),
    route_pattern = COALESCE(route_pattern, CASE module_key
        WHEN 'ai' THEN '/platform/ai-chat'
        WHEN 'work' THEN '/platform/work'
        WHEN 'data_storage' THEN '/platform/data-management'
        WHEN 'configuration' THEN '/platform/config'
        WHEN 'audit' THEN '/platform/audit-logs'
        WHEN 'support' THEN '/platform/support-sessions'
        ELSE '/platform/' || module_key
    END),
    available_scopes = ARRAY['PLATFORM'::text, 'PARTNER'::text, 'OWN'::text]
WHERE TRUE;

-- ============================================================================
-- 2. Full 5-Dimension Partners & Platform Permission Catalog (platform_permissions)
-- ============================================================================
INSERT INTO public.platform_permissions (
    permission_key, module_key, module_name, action, label, description,
    is_sensitive, display_order, portal, pillar, screen_key, tab_key, feature_key,
    resource_type, route_pattern, parent_key, available_scopes
) VALUES
-- ----------------------------------------------------------------------------
-- PILLAR 1: Command & Intelligence
-- ----------------------------------------------------------------------------
-- Dashboard
('platform.dashboard.access', 'dashboard', 'Platform Dashboard', 'access', 'Access Platform Dashboard Module', 'Enable Command Center Dashboard module', FALSE, 100, 'ADMIN', 'Command & Intelligence', 'dashboard.main', NULL, NULL, 'MODULE', '/platform/dashboard', NULL, ARRAY['PLATFORM','PARTNER','OWN']),
('platform.dashboard.screen.main.view', 'dashboard', 'Platform Dashboard', 'view', 'View Platform Dashboard Screen', 'Open the Partner/Platform Dashboard overview', FALSE, 101, 'ADMIN', 'Command & Intelligence', 'dashboard.main', NULL, NULL, 'SCREEN', '/platform/dashboard', 'platform.dashboard.access', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.dashboard.screen.main.read', 'dashboard', 'Platform Dashboard', 'read', 'Read Dashboard KPIs & Telemetry', 'View live KPI cards and telemetry widgets', FALSE, 102, 'ADMIN', 'Command & Intelligence', 'dashboard.main', NULL, NULL, 'CRUD', '/platform/dashboard', 'platform.dashboard.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.feature.switch_institution', 'dashboard', 'Platform Dashboard', 'manage', 'Switch Cross-Institution Context', 'Switch active partner/institution scope across modules', TRUE, 103, 'ADMIN', 'Command & Intelligence', 'dashboard.main', NULL, 'feature.switch_institution', 'FEATURE', '/platform/dashboard', 'platform.dashboard.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.dashboard.feature.export', 'dashboard', 'Platform Dashboard', 'export', 'Export Dashboard Summary', 'Export KPI metrics and reports', FALSE, 104, 'ADMIN', 'Command & Intelligence', 'dashboard.main', NULL, 'feature.export', 'FEATURE', '/platform/dashboard', 'platform.dashboard.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Approvals
('platform.approvals.access', 'approvals', 'My Approvals', 'access', 'Access My Approvals Module', 'Enable pending approvals workbench', FALSE, 110, 'ADMIN', 'Command & Intelligence', 'approvals.main', NULL, NULL, 'MODULE', '/platform/approvals', NULL, ARRAY['PLATFORM','PARTNER','OWN']),
('platform.approvals.screen.main.view', 'approvals', 'My Approvals', 'view', 'View My Approvals Screen', 'Open unified approvals inbox', FALSE, 111, 'ADMIN', 'Command & Intelligence', 'approvals.main', NULL, NULL, 'SCREEN', '/platform/approvals', 'platform.approvals.access', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.approvals.screen.main.read', 'approvals', 'My Approvals', 'read', 'Read Pending Approvals', 'Inspect module, support, DPDP and compliance approval queues', FALSE, 112, 'ADMIN', 'Command & Intelligence', 'approvals.main', NULL, NULL, 'CRUD', '/platform/approvals', 'platform.approvals.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.approvals.screen.main.update', 'approvals', 'My Approvals', 'update', 'Update Approval Records', 'Approve or reject pending workflow requests', TRUE, 113, 'ADMIN', 'Command & Intelligence', 'approvals.main', NULL, NULL, 'CRUD', '/platform/approvals', 'platform.approvals.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.approvals.feature.decide', 'approvals', 'My Approvals', 'approve', 'Approve / Reject Requests', 'Authorize or decline approval items', TRUE, 114, 'ADMIN', 'Command & Intelligence', 'approvals.main', NULL, 'feature.decide', 'FEATURE', '/platform/approvals', 'platform.approvals.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- AI Intelligence Chat
('platform.ai.access', 'ai', 'AI Intelligence Chat', 'access', 'Access AI Intelligence Module', 'Enable AI copilot and insights', FALSE, 120, 'ADMIN', 'Command & Intelligence', 'ai.main', NULL, NULL, 'MODULE', '/platform/ai-chat', NULL, ARRAY['PLATFORM','PARTNER','OWN']),
('platform.ai.screen.main.view', 'ai', 'AI Intelligence Chat', 'view', 'View AI Intelligence Chat', 'Open AI Intelligence Chat screen', FALSE, 121, 'ADMIN', 'Command & Intelligence', 'ai.main', NULL, NULL, 'SCREEN', '/platform/ai-chat', 'platform.ai.access', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.ai.screen.main.create', 'ai', 'AI Intelligence Chat', 'create', 'Send AI Prompts & Sessions', 'Start AI conversations and send prompts', FALSE, 122, 'ADMIN', 'Command & Intelligence', 'ai.main', NULL, NULL, 'CRUD', '/platform/ai-chat', 'platform.ai.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.ai.screen.main.read', 'ai', 'AI Intelligence Chat', 'read', 'Read AI Chat History', 'View saved AI sessions and responses', FALSE, 123, 'ADMIN', 'Command & Intelligence', 'ai.main', NULL, NULL, 'CRUD', '/platform/ai-chat', 'platform.ai.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.ai.screen.main.delete', 'ai', 'AI Intelligence Chat', 'delete', 'Delete AI Sessions', 'Delete AI conversation history', FALSE, 124, 'ADMIN', 'Command & Intelligence', 'ai.main', NULL, NULL, 'CRUD', '/platform/ai-chat', 'platform.ai.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),

-- Work Management (5 tabs + full CRUD)
('platform.work.access', 'work', 'Work Management', 'access', 'Access Work Management Module', 'Enable Sprint/Kanban/Backlog module', FALSE, 130, 'ADMIN', 'Command & Intelligence', 'work.main', NULL, NULL, 'MODULE', '/platform/work', NULL, ARRAY['PLATFORM','PARTNER','OWN']),
('platform.work.screen.main.view', 'work', 'Work Management', 'view', 'View Work Management Screen', 'Open Work Management workspace', FALSE, 131, 'ADMIN', 'Command & Intelligence', 'work.main', NULL, NULL, 'SCREEN', '/platform/work', 'platform.work.access', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.work.screen.main.tab.board.view', 'work', 'Work Management', 'view', 'Tab: Board', 'View Kanban board tab', FALSE, 132, 'ADMIN', 'Command & Intelligence', 'work.main', 'board', NULL, 'TAB', '/platform/work/board', 'platform.work.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.work.screen.main.tab.list.view', 'work', 'Work Management', 'view', 'Tab: List', 'View work items list tab', FALSE, 133, 'ADMIN', 'Command & Intelligence', 'work.main', 'list', NULL, 'TAB', '/platform/work/list', 'platform.work.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.work.screen.main.tab.backlog.view', 'work', 'Work Management', 'view', 'Tab: Backlog', 'View backlog queue tab', FALSE, 134, 'ADMIN', 'Command & Intelligence', 'work.main', 'backlog', NULL, 'TAB', '/platform/work/backlog', 'platform.work.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.work.screen.main.tab.sprints.view', 'work', 'Work Management', 'view', 'Tab: Sprints', 'View sprint planning & velocity tab', FALSE, 135, 'ADMIN', 'Command & Intelligence', 'work.main', 'sprints', NULL, 'TAB', '/platform/work/sprints', 'platform.work.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.work.screen.main.tab.team.view', 'work', 'Work Management', 'view', 'Tab: Team', 'View team workload & capacity tab', FALSE, 136, 'ADMIN', 'Command & Intelligence', 'work.main', 'team', NULL, 'TAB', '/platform/work/team', 'platform.work.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.work.screen.main.create', 'work', 'Work Management', 'create', 'Create Work Items & Sprints', 'Create new tasks, stories, and sprints', FALSE, 137, 'ADMIN', 'Command & Intelligence', 'work.main', NULL, NULL, 'CRUD', '/platform/work', 'platform.work.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.work.screen.main.read', 'work', 'Work Management', 'read', 'Read Work Items & Sprints', 'Read task details, comments, and boards', FALSE, 138, 'ADMIN', 'Command & Intelligence', 'work.main', NULL, NULL, 'CRUD', '/platform/work', 'platform.work.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.work.screen.main.update', 'work', 'Work Management', 'update', 'Update Work Items & Sprints', 'Edit tasks, move status columns, start/complete sprints', FALSE, 139, 'ADMIN', 'Command & Intelligence', 'work.main', NULL, NULL, 'CRUD', '/platform/work', 'platform.work.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.work.screen.main.delete', 'work', 'Work Management', 'delete', 'Delete Work Items & Sprints', 'Delete work items or sprints', FALSE, 140, 'ADMIN', 'Command & Intelligence', 'work.main', NULL, NULL, 'CRUD', '/platform/work', 'platform.work.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),

-- Calendar
('platform.calendar.access', 'calendar', 'Operations Calendar', 'access', 'Access Operations Calendar Module', 'Enable operations calendar module', FALSE, 150, 'ADMIN', 'Command & Intelligence', 'calendar.main', NULL, NULL, 'MODULE', '/platform/calendar', NULL, ARRAY['PLATFORM','PARTNER','OWN']),
('platform.calendar.screen.main.view', 'calendar', 'Operations Calendar', 'view', 'View Operations Calendar Screen', 'Open calendar and schedules view', FALSE, 151, 'ADMIN', 'Command & Intelligence', 'calendar.main', NULL, NULL, 'SCREEN', '/platform/calendar', 'platform.calendar.access', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.calendar.screen.main.create', 'calendar', 'Operations Calendar', 'create', 'Create Calendar Events', 'Schedule new platform/partner events', FALSE, 152, 'ADMIN', 'Command & Intelligence', 'calendar.main', NULL, NULL, 'CRUD', '/platform/calendar', 'platform.calendar.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.calendar.screen.main.read', 'calendar', 'Operations Calendar', 'read', 'Read Calendar Events', 'View calendar schedules and invitations', FALSE, 153, 'ADMIN', 'Command & Intelligence', 'calendar.main', NULL, NULL, 'CRUD', '/platform/calendar', 'platform.calendar.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.calendar.screen.main.update', 'calendar', 'Operations Calendar', 'update', 'Update Calendar Events', 'Modify event schedules and RSVPs', FALSE, 154, 'ADMIN', 'Command & Intelligence', 'calendar.main', NULL, NULL, 'CRUD', '/platform/calendar', 'platform.calendar.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.calendar.screen.main.delete', 'calendar', 'Operations Calendar', 'delete', 'Delete Calendar Events', 'Cancel or delete events', FALSE, 155, 'ADMIN', 'Command & Intelligence', 'calendar.main', NULL, NULL, 'CRUD', '/platform/calendar', 'platform.calendar.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),

-- Messages
('platform.messages.access', 'messages', 'Team Messages', 'access', 'Access Team Messages Module', 'Enable internal team chat module', FALSE, 160, 'ADMIN', 'Command & Intelligence', 'messages.main', NULL, NULL, 'MODULE', '/platform/messages', NULL, ARRAY['PLATFORM','PARTNER','OWN']),
('platform.messages.screen.main.view', 'messages', 'Team Messages', 'view', 'View Team Messages Screen', 'Open team direct & group messaging', FALSE, 161, 'ADMIN', 'Command & Intelligence', 'messages.main', NULL, NULL, 'SCREEN', '/platform/messages', 'platform.messages.access', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.messages.screen.main.create', 'messages', 'Team Messages', 'create', 'Send Messages & Create Groups', 'Send direct messages and create group channels', FALSE, 162, 'ADMIN', 'Command & Intelligence', 'messages.main', NULL, NULL, 'CRUD', '/platform/messages', 'platform.messages.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.messages.screen.main.update', 'messages', 'Team Messages', 'update', 'Manage Group & Message Reactions', 'Update group settings, pin/react to messages', FALSE, 163, 'ADMIN', 'Command & Intelligence', 'messages.main', NULL, NULL, 'CRUD', '/platform/messages', 'platform.messages.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.messages.screen.main.delete', 'messages', 'Team Messages', 'delete', 'Delete Messages & Groups', 'Delete messages or remove group channels', FALSE, 164, 'ADMIN', 'Command & Intelligence', 'messages.main', NULL, NULL, 'CRUD', '/platform/messages', 'platform.messages.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),

-- ----------------------------------------------------------------------------
-- PILLAR 2: Tenant & Commercial Ops
-- ----------------------------------------------------------------------------
-- Institutes Directory, Registration, Detail
('platform.institutes.access', 'institutes', 'Institute Directory', 'access', 'Access Institutes Module', 'Enable multi-tenant institute management', FALSE, 200, 'ADMIN', 'Tenant & Commercial Ops', 'institutes.main', NULL, NULL, 'MODULE', '/platform/institutes', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.institutes.screen.main.view', 'institutes', 'Institute Directory', 'view', 'View Institute Directory', 'Open the multi-tenant institute directory', FALSE, 201, 'ADMIN', 'Tenant & Commercial Ops', 'institutes.main', NULL, NULL, 'SCREEN', '/platform/institutes', 'platform.institutes.access', ARRAY['PLATFORM','PARTNER']),
('platform.institutes.screen.register.view', 'institutes', 'Institute Directory', 'view', 'View Register Institute Screen', 'Open institute onboarding & provisioning wizard', FALSE, 202, 'ADMIN', 'Tenant & Commercial Ops', 'institutes.register', NULL, NULL, 'SCREEN', '/platform/institutes/register', 'platform.institutes.access', ARRAY['PLATFORM','PARTNER']),
('platform.institutes.screen.detail.view', 'institutes', 'Institute Directory', 'view', 'View Institute 360 Detail Screen', 'Inspect single institute 360 profile & tabs', FALSE, 203, 'ADMIN', 'Tenant & Commercial Ops', 'institutes.detail', NULL, NULL, 'SCREEN', '/platform/institutes/:id', 'platform.institutes.access', ARRAY['PLATFORM','PARTNER']),
('platform.institutes.screen.detail.tab.overview.view', 'institutes', 'Institute Directory', 'view', 'Detail Tab: Overview', 'View institute 360 overview tab', FALSE, 204, 'ADMIN', 'Tenant & Commercial Ops', 'institutes.detail', 'overview', NULL, 'TAB', '/platform/institutes/:id', 'platform.institutes.screen.detail.view', ARRAY['PLATFORM','PARTNER']),
('platform.institutes.screen.detail.tab.modules.view', 'institutes', 'Institute Directory', 'view', 'Detail Tab: Modules & Features', 'View institute enabled modules & overrides tab', FALSE, 205, 'ADMIN', 'Tenant & Commercial Ops', 'institutes.detail', 'modules', NULL, 'TAB', '/platform/institutes/:id', 'platform.institutes.screen.detail.view', ARRAY['PLATFORM','PARTNER']),
('platform.institutes.screen.detail.tab.users.view', 'institutes', 'Institute Directory', 'view', 'Detail Tab: Staff & Admins', 'View institute users & admin invites tab', FALSE, 206, 'ADMIN', 'Tenant & Commercial Ops', 'institutes.detail', 'users', NULL, 'TAB', '/platform/institutes/:id', 'platform.institutes.screen.detail.view', ARRAY['PLATFORM','PARTNER']),
('platform.institutes.screen.detail.tab.subscription.view', 'institutes', 'Institute Directory', 'view', 'Detail Tab: Subscription & Billing', 'View institute subscription & billing history tab', FALSE, 207, 'ADMIN', 'Tenant & Commercial Ops', 'institutes.detail', 'subscription', NULL, 'TAB', '/platform/institutes/:id', 'platform.institutes.screen.detail.view', ARRAY['PLATFORM','PARTNER']),
('platform.institutes.screen.detail.tab.config.view', 'institutes', 'Institute Directory', 'view', 'Detail Tab: Configuration & Domain', 'View institute white-label configuration & domain tab', FALSE, 208, 'ADMIN', 'Tenant & Commercial Ops', 'institutes.detail', 'config', NULL, 'TAB', '/platform/institutes/:id', 'platform.institutes.screen.detail.view', ARRAY['PLATFORM','PARTNER']),
('platform.institutes.screen.main.tab.audit.view', 'institutes', 'Institute Directory', 'view', 'Detail Tab: Audit & Activity', 'View institute audit & activity tab', FALSE, 209, 'ADMIN', 'Tenant & Commercial Ops', 'institutes.detail', 'audit', NULL, 'TAB', '/platform/institutes/:id', 'platform.institutes.screen.detail.view', ARRAY['PLATFORM','PARTNER']),
('platform.institutes.feature.invite_admin', 'institutes', 'Institute Directory', 'manage', 'Invite / Resend / Revoke Institute Admin', 'Issue, resend or revoke institute admin invitations', TRUE, 210, 'ADMIN', 'Tenant & Commercial Ops', 'institutes.detail', NULL, 'feature.invite_admin', 'FEATURE', '/platform/institutes/:id', 'platform.institutes.screen.detail.view', ARRAY['PLATFORM','PARTNER']),

-- Custom Domains
('platform.domains.access', 'domains', 'Custom Domains', 'access', 'Access Custom Domains Module', 'Enable custom domain & DNS/SSL management', FALSE, 220, 'ADMIN', 'Tenant & Commercial Ops', 'domains.main', NULL, NULL, 'MODULE', '/platform/domains', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.domains.screen.main.view', 'domains', 'Custom Domains', 'view', 'View Custom Domains Screen', 'Open custom domains & TLS screen', FALSE, 221, 'ADMIN', 'Tenant & Commercial Ops', 'domains.main', NULL, NULL, 'SCREEN', '/platform/domains', 'platform.domains.access', ARRAY['PLATFORM','PARTNER']),
('platform.domains.screen.main.create', 'domains', 'Custom Domains', 'create', 'Add Custom Domains', 'Bind new custom hostnames to institutes', FALSE, 222, 'ADMIN', 'Tenant & Commercial Ops', 'domains.main', NULL, NULL, 'CRUD', '/platform/domains', 'platform.domains.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.domains.screen.main.update', 'domains', 'Custom Domains', 'update', 'Update & Verify Custom Domains', 'Edit domains, run DNS probe, toggle HTTPS', TRUE, 223, 'ADMIN', 'Tenant & Commercial Ops', 'domains.main', NULL, NULL, 'CRUD', '/platform/domains', 'platform.domains.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.domains.screen.main.delete', 'domains', 'Custom Domains', 'delete', 'Delete Custom Domains', 'Remove custom domain bindings', TRUE, 224, 'ADMIN', 'Tenant & Commercial Ops', 'domains.main', NULL, NULL, 'CRUD', '/platform/domains', 'platform.domains.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Modules Management (4 tabs + CRUD)
('platform.modules.access', 'modules', 'Module Management', 'access', 'Access Module Management', 'Enable tenant module catalog & entitlement control', FALSE, 230, 'ADMIN', 'Tenant & Commercial Ops', 'modules.main', NULL, NULL, 'MODULE', '/platform/modules', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.modules.screen.main.view', 'modules', 'Module Management', 'view', 'View Module Management Screen', 'Open Module Management screen', FALSE, 231, 'ADMIN', 'Tenant & Commercial Ops', 'modules.main', NULL, NULL, 'SCREEN', '/platform/modules', 'platform.modules.access', ARRAY['PLATFORM','PARTNER']),
('platform.modules.screen.main.tab.all_modules.view', 'modules', 'Module Management', 'view', 'Tab: All Modules', 'View module catalog list', FALSE, 232, 'ADMIN', 'Tenant & Commercial Ops', 'modules.main', 'all_modules', NULL, 'TAB', '/platform/modules?tab=0', 'platform.modules.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.modules.screen.main.tab.module_categories.view', 'modules', 'Module Management', 'view', 'Tab: Module Categories', 'View module categories tab', FALSE, 233, 'ADMIN', 'Tenant & Commercial Ops', 'modules.main', 'module_categories', NULL, 'TAB', '/platform/modules?tab=1', 'platform.modules.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.modules.screen.main.tab.assign_modules.view', 'modules', 'Module Management', 'view', 'Tab: Assign Modules', 'View institute module entitlement matrix tab', FALSE, 234, 'ADMIN', 'Tenant & Commercial Ops', 'modules.main', 'assign_modules', NULL, 'TAB', '/platform/modules?tab=2', 'platform.modules.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.modules.screen.main.tab.module_requests.view', 'modules', 'Module Management', 'view', 'Tab: Module Requests', 'View incoming institute module activation requests', FALSE, 235, 'ADMIN', 'Tenant & Commercial Ops', 'modules.main', 'module_requests', NULL, 'TAB', '/platform/modules?tab=3', 'platform.modules.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.modules.screen.main.create', 'modules', 'Module Management', 'create', 'Create Modules & Categories', 'Create platform modules or categories', TRUE, 236, 'ADMIN', 'Tenant & Commercial Ops', 'modules.main', NULL, NULL, 'CRUD', '/platform/modules', 'platform.modules.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.modules.screen.main.update', 'modules', 'Module Management', 'update', 'Update & Assign Modules', 'Modify module metadata, assignments, or approve requests', TRUE, 237, 'ADMIN', 'Tenant & Commercial Ops', 'modules.main', NULL, NULL, 'CRUD', '/platform/modules', 'platform.modules.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.modules.screen.main.delete', 'modules', 'Module Management', 'delete', 'Delete Modules & Categories', 'Delete custom modules or categories', TRUE, 238, 'ADMIN', 'Tenant & Commercial Ops', 'modules.main', NULL, NULL, 'CRUD', '/platform/modules', 'platform.modules.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Subscriptions & Billing (3 tabs + CRUD + features)
('platform.subscriptions.access', 'subscriptions', 'Subscriptions & Billing', 'access', 'Access Subscriptions & Billing Module', 'Enable SaaS plans, subscriptions, and invoices', FALSE, 240, 'ADMIN', 'Tenant & Commercial Ops', 'subscriptions.main', NULL, NULL, 'MODULE', '/platform/subscriptions', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.subscriptions.screen.main.view', 'subscriptions', 'Subscriptions & Billing', 'view', 'View Subscriptions & Billing Screen', 'Open Subscriptions & Billing screen', FALSE, 241, 'ADMIN', 'Tenant & Commercial Ops', 'subscriptions.main', NULL, NULL, 'SCREEN', '/platform/subscriptions', 'platform.subscriptions.access', ARRAY['PLATFORM','PARTNER']),
('platform.subscriptions.screen.main.tab.plans.view', 'subscriptions', 'Subscriptions & Billing', 'view', 'Tab: Subscription Plans', 'View subscription plan catalog & pricing tab', FALSE, 242, 'ADMIN', 'Tenant & Commercial Ops', 'subscriptions.main', 'plans', NULL, 'TAB', '/platform/subscriptions/plans', 'platform.subscriptions.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.subscriptions.screen.main.tab.institute_subscriptions.view', 'subscriptions', 'Subscriptions & Billing', 'view', 'Tab: Institute Subscriptions', 'View active institute subscriptions & trials', FALSE, 243, 'ADMIN', 'Tenant & Commercial Ops', 'subscriptions.main', 'institute_subscriptions', NULL, 'TAB', '/platform/subscriptions', 'platform.subscriptions.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.subscriptions.screen.main.tab.billing_invoices.view', 'subscriptions', 'Subscriptions & Billing', 'view', 'Tab: Invoices & Payments', 'View invoices, dunning, and payment transactions', FALSE, 244, 'ADMIN', 'Tenant & Commercial Ops', 'subscriptions.main', 'billing_invoices', NULL, 'TAB', '/platform/billing', 'platform.subscriptions.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.subscriptions.screen.main.create', 'subscriptions', 'Subscriptions & Billing', 'create', 'Create Plans & Invoices', 'Create subscription plans or generate invoices', TRUE, 245, 'ADMIN', 'Tenant & Commercial Ops', 'subscriptions.main', NULL, NULL, 'CRUD', '/platform/subscriptions', 'platform.subscriptions.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.subscriptions.screen.main.update', 'subscriptions', 'Subscriptions & Billing', 'update', 'Update Plans, Subscriptions & Payments', 'Modify subscriptions, extend trials, record payments, send dunning', TRUE, 246, 'ADMIN', 'Tenant & Commercial Ops', 'subscriptions.main', NULL, NULL, 'CRUD', '/platform/subscriptions', 'platform.subscriptions.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.subscriptions.screen.main.delete', 'subscriptions', 'Subscriptions & Billing', 'delete', 'Delete Draft Plans or Void Invoices', 'Archive/delete non-active plans or cancel draft invoices', TRUE, 247, 'ADMIN', 'Tenant & Commercial Ops', 'subscriptions.main', NULL, NULL, 'CRUD', '/platform/subscriptions', 'platform.subscriptions.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- SaaS Analytics (2 tabs)
('platform.analytics.access', 'analytics', 'SaaS Analytics', 'access', 'Access SaaS Analytics Module', 'Enable SaaS growth and usage analytics', FALSE, 250, 'ADMIN', 'Tenant & Commercial Ops', 'analytics.main', NULL, NULL, 'MODULE', '/platform/analytics', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.analytics.screen.main.view', 'analytics', 'SaaS Analytics', 'view', 'View SaaS Analytics Screen', 'Open revenue & tenant usage analytics', FALSE, 251, 'ADMIN', 'Tenant & Commercial Ops', 'analytics.main', NULL, NULL, 'SCREEN', '/platform/analytics', 'platform.analytics.access', ARRAY['PLATFORM','PARTNER']),
('platform.analytics.screen.main.tab.revenue.view', 'analytics', 'SaaS Analytics', 'view', 'Tab: Revenue & Growth', 'View MRR/ARR growth analytics tab', FALSE, 252, 'ADMIN', 'Tenant & Commercial Ops', 'analytics.main', 'revenue', NULL, 'TAB', '/platform/analytics?tab=0', 'platform.analytics.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.analytics.screen.main.tab.usage.view', 'analytics', 'SaaS Analytics', 'view', 'Tab: Tenant Usage Telemetry', 'View tenant consumption & adoption tab', FALSE, 253, 'ADMIN', 'Tenant & Commercial Ops', 'analytics.main', 'usage', NULL, 'TAB', '/platform/analytics?tab=1', 'platform.analytics.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Support Sessions
('platform.support.access', 'support', 'Support Sessions', 'access', 'Access Support Sessions Module', 'Enable audited customer support sessions', FALSE, 260, 'ADMIN', 'Tenant & Commercial Ops', 'support.main', NULL, NULL, 'MODULE', '/platform/support-sessions', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.support.screen.main.view', 'support', 'Support Sessions', 'view', 'View Support Sessions Screen', 'Open support sessions workbench', FALSE, 261, 'ADMIN', 'Tenant & Commercial Ops', 'support.main', NULL, NULL, 'SCREEN', '/platform/support-sessions', 'platform.support.access', ARRAY['PLATFORM','PARTNER']),
('platform.support.screen.main.update', 'support', 'Support Sessions', 'update', 'Update / End Support Sessions', 'Manage active support sessions', TRUE, 262, 'ADMIN', 'Tenant & Commercial Ops', 'support.main', NULL, NULL, 'CRUD', '/platform/support-sessions', 'platform.support.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.support.screen.main.delete', 'support', 'Support Sessions', 'delete', 'Revoke / Delete Support Sessions', 'Terminate or remove pending support sessions', TRUE, 263, 'ADMIN', 'Tenant & Commercial Ops', 'support.main', NULL, NULL, 'CRUD', '/platform/support-sessions', 'platform.support.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- IT Support Helpdesk (Tickets)
('platform.tickets.access', 'tickets', 'IT Support Helpdesk', 'access', 'Access IT Support Tickets Module', 'Enable SLA helpdesk tickets', FALSE, 270, 'ADMIN', 'Tenant & Commercial Ops', 'tickets.main', NULL, NULL, 'MODULE', '/platform/tickets', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.tickets.screen.main.view', 'tickets', 'IT Support Helpdesk', 'view', 'View IT Support Tickets Screen', 'Open helpdesk tickets workbench', FALSE, 271, 'ADMIN', 'Tenant & Commercial Ops', 'tickets.main', NULL, NULL, 'SCREEN', '/platform/tickets', 'platform.tickets.access', ARRAY['PLATFORM','PARTNER']),
('platform.tickets.screen.main.create', 'tickets', 'IT Support Helpdesk', 'create', 'Create Support Tickets', 'Open new support tickets & replies', FALSE, 272, 'ADMIN', 'Tenant & Commercial Ops', 'tickets.main', NULL, NULL, 'CRUD', '/platform/tickets', 'platform.tickets.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.tickets.screen.main.update', 'tickets', 'IT Support Helpdesk', 'update', 'Update, Assign & Reply Tickets', 'Change status, assignee, priority, and post replies', FALSE, 273, 'ADMIN', 'Tenant & Commercial Ops', 'tickets.main', NULL, NULL, 'CRUD', '/platform/tickets', 'platform.tickets.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.tickets.screen.main.delete', 'tickets', 'IT Support Helpdesk', 'delete', 'Delete Support Tickets', 'Delete or archive helpdesk tickets', TRUE, 274, 'ADMIN', 'Tenant & Commercial Ops', 'tickets.main', NULL, NULL, 'CRUD', '/platform/tickets', 'platform.tickets.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Announcements
('platform.announcements.access', 'announcements', 'Announcements', 'access', 'Access Announcements Module', 'Enable platform/partner circular announcements', FALSE, 280, 'ADMIN', 'Tenant & Commercial Ops', 'announcements.main', NULL, NULL, 'MODULE', '/platform/announcements', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.announcements.screen.main.view', 'announcements', 'Announcements', 'view', 'View Announcements Screen', 'Open announcements broadcast console', FALSE, 281, 'ADMIN', 'Tenant & Commercial Ops', 'announcements.main', NULL, NULL, 'SCREEN', '/platform/announcements', 'platform.announcements.access', ARRAY['PLATFORM','PARTNER']),
('platform.announcements.screen.main.create', 'announcements', 'Announcements', 'create', 'Create Announcements', 'Draft and publish new announcements', FALSE, 282, 'ADMIN', 'Tenant & Commercial Ops', 'announcements.main', NULL, NULL, 'CRUD', '/platform/announcements', 'platform.announcements.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.announcements.screen.main.read', 'announcements', 'Announcements', 'read', 'Read Announcements & Stats', 'Read published circulars and delivery analytics', FALSE, 283, 'ADMIN', 'Tenant & Commercial Ops', 'announcements.main', NULL, NULL, 'CRUD', '/platform/announcements', 'platform.announcements.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.announcements.screen.main.update', 'announcements', 'Announcements', 'update', 'Update & Broadcast Announcements', 'Edit announcements or trigger broadcasts', FALSE, 284, 'ADMIN', 'Tenant & Commercial Ops', 'announcements.main', NULL, NULL, 'CRUD', '/platform/announcements', 'platform.announcements.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.announcements.screen.main.delete', 'announcements', 'Announcements', 'delete', 'Delete Announcements', 'Delete draft or obsolete announcements', FALSE, 285, 'ADMIN', 'Tenant & Commercial Ops', 'announcements.main', NULL, NULL, 'CRUD', '/platform/announcements', 'platform.announcements.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Alerts & Notifications
('platform.notifications.access', 'notifications', 'Alerts & Notifications', 'access', 'Access Alerts & Notifications Module', 'Enable alerts inbox and dispatch console', FALSE, 290, 'ADMIN', 'Infrastructure & Workspace', 'notifications.main', NULL, NULL, 'MODULE', '/platform/notifications', NULL, ARRAY['PLATFORM','PARTNER','OWN']),
('platform.notifications.screen.main.view', 'notifications', 'Alerts & Notifications', 'view', 'View Alerts & Notifications Screen', 'Open system alerts & notifications inbox', FALSE, 291, 'ADMIN', 'Infrastructure & Workspace', 'notifications.main', NULL, NULL, 'SCREEN', '/platform/notifications', 'platform.notifications.access', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.notifications.screen.main.create', 'notifications', 'Alerts & Notifications', 'create', 'Create & Dispatch Alerts', 'Broadcast new system alerts and notifications', FALSE, 292, 'ADMIN', 'Infrastructure & Workspace', 'notifications.main', NULL, NULL, 'CRUD', '/platform/notifications', 'platform.notifications.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.notifications.screen.main.update', 'notifications', 'Alerts & Notifications', 'update', 'Update / Resolve Alerts', 'Acknowledge, mark read, and update alert preferences', FALSE, 293, 'ADMIN', 'Infrastructure & Workspace', 'notifications.main', NULL, NULL, 'CRUD', '/platform/notifications', 'platform.notifications.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.notifications.screen.main.delete', 'notifications', 'Alerts & Notifications', 'delete', 'Delete Alerts', 'Remove resolved or dismissed alerts', FALSE, 294, 'ADMIN', 'Infrastructure & Workspace', 'notifications.main', NULL, NULL, 'CRUD', '/platform/notifications', 'platform.notifications.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- ----------------------------------------------------------------------------
-- PILLAR 3: Governance & Security
-- ----------------------------------------------------------------------------
-- Platform / Partner Users
('platform.users.access', 'users', 'Platform & Partner Users', 'access', 'Access Platform & Partner Users Module', 'Enable partner & platform team user management', FALSE, 300, 'ADMIN', 'Governance & Security', 'users.main', NULL, NULL, 'MODULE', '/platform/users', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.users.screen.main.view', 'users', 'Platform & Partner Users', 'view', 'View Platform & Partner Users Screen', 'Open team members directory', FALSE, 301, 'ADMIN', 'Governance & Security', 'users.main', NULL, NULL, 'SCREEN', '/platform/users', 'platform.users.access', ARRAY['PLATFORM','PARTNER']),
('platform.users.screen.main.create', 'users', 'Platform & Partner Users', 'create', 'Create / Invite Users', 'Invite or create new staff accounts', TRUE, 302, 'ADMIN', 'Governance & Security', 'users.main', NULL, NULL, 'CRUD', '/platform/users', 'platform.users.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.users.screen.main.update', 'users', 'Platform & Partner Users', 'update', 'Update Users & Assignments', 'Edit staff profiles, roles, scopes, MFA, or status', TRUE, 303, 'ADMIN', 'Governance & Security', 'users.main', NULL, NULL, 'CRUD', '/platform/users', 'platform.users.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.users.screen.main.delete', 'users', 'Platform & Partner Users', 'delete', 'Delete / Disable Users', 'Deactivate or remove staff user accounts', TRUE, 304, 'ADMIN', 'Governance & Security', 'users.main', NULL, NULL, 'CRUD', '/platform/users', 'platform.users.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.users.feature.bulk', 'users', 'Platform & Partner Users', 'manage', 'Bulk User Operations', 'Perform bulk enable/disable/role actions on users', TRUE, 305, 'ADMIN', 'Governance & Security', 'users.main', NULL, 'feature.bulk', 'FEATURE', '/platform/users', 'platform.users.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Roles & Permissions (5 tabs + CRUD + 6 features)
('platform.roles.access', 'roles', 'Roles & Permissions', 'access', 'Access Roles & Permissions Module', 'Enable 5-dimension RBAC console', TRUE, 310, 'ADMIN', 'Governance & Security', 'roles.main', NULL, NULL, 'MODULE', '/platform/roles', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.roles.screen.main.view', 'roles', 'Roles & Permissions', 'view', 'View Roles & Permissions Screen', 'Open Roles & Permissions workspace', TRUE, 311, 'ADMIN', 'Governance & Security', 'roles.main', NULL, NULL, 'SCREEN', '/platform/roles', 'platform.roles.access', ARRAY['PLATFORM','PARTNER']),
('platform.roles.screen.main.tab.roles_list.view', 'roles', 'Roles & Permissions', 'view', 'Tab: Roles Directory', 'View Roles list & role details tab', TRUE, 312, 'ADMIN', 'Governance & Security', 'roles.main', 'roles_list', NULL, 'TAB', '/platform/roles?tab=0', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.roles.screen.main.tab.hierarchy.view', 'roles', 'Roles & Permissions', 'view', 'Tab: Role Hierarchy', 'View interactive organizational role hierarchy tree', TRUE, 313, 'ADMIN', 'Governance & Security', 'roles.main', 'hierarchy', NULL, 'TAB', '/platform/roles?tab=1', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.roles.screen.main.tab.assign_permissions.view', 'roles', 'Roles & Permissions', 'view', 'Tab: Assign Permissions Matrix', 'Open 5-dimension matrix editor tab', TRUE, 314, 'ADMIN', 'Governance & Security', 'roles.main', 'assign_permissions', NULL, 'TAB', '/platform/roles?tab=2', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.roles.screen.main.tab.drafted_permissions.view', 'roles', 'Roles & Permissions', 'view', 'Tab: Drafted Permissions', 'Inspect pending draft diffs before publish', TRUE, 315, 'ADMIN', 'Governance & Security', 'roles.main', 'drafted_permissions', NULL, 'TAB', '/platform/roles?tab=3', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.roles.screen.main.tab.user_overrides.view', 'roles', 'Roles & Permissions', 'view', 'Tab: User Overrides', 'View & manage per-user permission overrides', TRUE, 316, 'ADMIN', 'Governance & Security', 'roles.main', 'user_overrides', NULL, 'TAB', '/platform/roles?tab=4', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.roles.screen.main.create', 'roles', 'Roles & Permissions', 'create', 'Create New Roles', 'Create custom partner/platform roles', TRUE, 317, 'ADMIN', 'Governance & Security', 'roles.main', NULL, NULL, 'CRUD', '/platform/roles', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.roles.screen.main.update', 'roles', 'Roles & Permissions', 'update', 'Edit Roles & Draft Matrix', 'Modify role metadata, hierarchy, and permission drafts', TRUE, 318, 'ADMIN', 'Governance & Security', 'roles.main', NULL, NULL, 'CRUD', '/platform/roles', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.roles.screen.main.delete', 'roles', 'Roles & Permissions', 'delete', 'Delete Custom Roles', 'Delete unassigned custom roles', TRUE, 319, 'ADMIN', 'Governance & Security', 'roles.main', NULL, NULL, 'CRUD', '/platform/roles', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.roles.feature.publish', 'roles', 'Roles & Permissions', 'manage', 'Publish Live Matrix', 'Promote drafted permissions live & record version snapshot', TRUE, 320, 'ADMIN', 'Governance & Security', 'roles.main', NULL, 'feature.publish', 'FEATURE', '/platform/roles', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.roles.feature.clone', 'roles', 'Roles & Permissions', 'manage', 'Clone Role Matrix', 'Clone existing role & full matrix into custom role', TRUE, 321, 'ADMIN', 'Governance & Security', 'roles.main', NULL, 'feature.clone', 'FEATURE', '/platform/roles', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.roles.feature.simulate', 'roles', 'Roles & Permissions', 'read', 'Simulate Effective Access', 'Preview resolved screens, tabs, features, CRUD, and denied keys', FALSE, 322, 'ADMIN', 'Governance & Security', 'roles.main', NULL, 'feature.simulate', 'FEATURE', '/platform/roles', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.roles.feature.rollback', 'roles', 'Roles & Permissions', 'manage', 'Rollback Role Version', 'Restore role permissions to a prior published snapshot', TRUE, 323, 'ADMIN', 'Governance & Security', 'roles.main', NULL, 'feature.rollback', 'FEATURE', '/platform/roles', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.roles.feature.manage_overrides', 'roles', 'Roles & Permissions', 'manage', 'Manage User Overrides', 'Grant, deny, expire, or delete per-user permission overrides', TRUE, 324, 'ADMIN', 'Governance & Security', 'roles.main', NULL, 'feature.manage_overrides', 'FEATURE', '/platform/roles', 'platform.roles.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Legal & Compliance (5 tabs + CRUD)
('platform.compliance.access', 'compliance', 'Legal & Compliance', 'access', 'Access Legal & Compliance Module', 'Enable DPDP/GDPR legal & governance workbench', FALSE, 330, 'ADMIN', 'Governance & Security', 'compliance.main', NULL, NULL, 'MODULE', '/platform/compliance/documents', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.compliance.screen.main.view', 'compliance', 'Legal & Compliance', 'view', 'View Legal & Compliance Screen', 'Open Legal & Compliance workbench', FALSE, 331, 'ADMIN', 'Governance & Security', 'compliance.main', NULL, NULL, 'SCREEN', '/platform/compliance/documents', 'platform.compliance.access', ARRAY['PLATFORM','PARTNER']),
('platform.compliance.screen.main.tab.documents.view', 'compliance', 'Legal & Compliance', 'view', 'Tab: Legal Documents & Versions', 'View legal agreement templates and versions', FALSE, 332, 'ADMIN', 'Governance & Security', 'compliance.main', 'documents', NULL, 'TAB', '/platform/compliance/documents', 'platform.compliance.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.compliance.screen.main.tab.agreements.view', 'compliance', 'Legal & Compliance', 'view', 'Tab: Institute Acceptances', 'View institute legal acceptance matrix & ledger', FALSE, 333, 'ADMIN', 'Governance & Security', 'compliance.main', 'agreements', NULL, 'TAB', '/platform/compliance/agreements', 'platform.compliance.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.compliance.screen.main.tab.data_requests.view', 'compliance', 'Legal & Compliance', 'view', 'Tab: DPDP & Data Rights', 'View DSAR & erasure request queues', TRUE, 334, 'ADMIN', 'Governance & Security', 'compliance.main', 'data_requests', NULL, 'TAB', '/platform/compliance/data-requests', 'platform.compliance.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.compliance.screen.main.tab.retention.view', 'compliance', 'Legal & Compliance', 'view', 'Tab: Retention & 72h Breaches', 'View data retention policies and 72h breach desk', TRUE, 335, 'ADMIN', 'Governance & Security', 'compliance.main', 'retention', NULL, 'TAB', '/platform/compliance/retention', 'platform.compliance.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.compliance.screen.main.tab.governance.view', 'compliance', 'Legal & Compliance', 'view', 'Tab: Sub-processors, RoPA & DPO', 'View sub-processors, RoPA ledger & grievance officer', FALSE, 336, 'ADMIN', 'Governance & Security', 'compliance.main', 'governance', NULL, 'TAB', '/platform/compliance/governance', 'platform.compliance.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.compliance.screen.main.create', 'compliance', 'Legal & Compliance', 'create', 'Create Agreements, Requests & Governance Records', 'Create legal agreements, DSARs, RoPA or sub-processor records', TRUE, 337, 'ADMIN', 'Governance & Security', 'compliance.main', NULL, NULL, 'CRUD', '/platform/compliance/documents', 'platform.compliance.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.compliance.screen.main.update', 'compliance', 'Legal & Compliance', 'update', 'Publish Versions & Execute Compliance Actions', 'Publish versions, execute retention, process DSARs/breaches', TRUE, 338, 'ADMIN', 'Governance & Security', 'compliance.main', NULL, NULL, 'CRUD', '/platform/compliance/documents', 'platform.compliance.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.compliance.screen.main.delete', 'compliance', 'Legal & Compliance', 'delete', 'Delete Draft Compliance Records', 'Delete draft agreements, requests, policies or RoPA items', TRUE, 339, 'ADMIN', 'Governance & Security', 'compliance.main', NULL, NULL, 'CRUD', '/platform/compliance/documents', 'platform.compliance.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Audit Logs
('platform.audit.access', 'audit', 'Audit Logs', 'access', 'Access Forensic Audit Logs Module', 'Enable security & platform audit trail module', FALSE, 345, 'ADMIN', 'Governance & Security', 'audit.main', NULL, NULL, 'MODULE', '/platform/audit-logs', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.audit.screen.main.view', 'audit', 'Audit Logs', 'view', 'View Audit Logs Screen', 'Open forensic audit log explorer', FALSE, 346, 'ADMIN', 'Governance & Security', 'audit.main', NULL, NULL, 'SCREEN', '/platform/audit-logs', 'platform.audit.access', ARRAY['PLATFORM','PARTNER']),

-- Vault Secrets
('platform.vault.access', 'vault', 'Vault Secrets', 'access', 'Access Vault Secrets Module', 'Enable encrypted key/secret vault (Root only unless explicitly granted)', TRUE, 350, 'ADMIN', 'Infrastructure & Workspace', 'vault.main', NULL, NULL, 'MODULE', '/platform/vault', NULL, ARRAY['PLATFORM']),
('platform.vault.screen.main.view', 'vault', 'Vault Secrets', 'view', 'View Vault Secrets Screen', 'Open encrypted credentials vault', TRUE, 351, 'ADMIN', 'Infrastructure & Workspace', 'vault.main', NULL, NULL, 'SCREEN', '/platform/vault', 'platform.vault.access', ARRAY['PLATFORM']),
('platform.vault.screen.main.tab.secrets.view', 'vault', 'Vault Secrets', 'view', 'Tab: Vault Secrets', 'View vault secrets inventory', TRUE, 352, 'ADMIN', 'Infrastructure & Workspace', 'vault.main', 'secrets', NULL, 'TAB', '/platform/vault', 'platform.vault.screen.main.view', ARRAY['PLATFORM']),
('platform.vault.screen.main.tab.versions.view', 'vault', 'Vault Secrets', 'view', 'Tab: Secret Versions & Rotation', 'View vault rotation history & versions', TRUE, 353, 'ADMIN', 'Infrastructure & Workspace', 'vault.main', 'versions', NULL, 'TAB', '/platform/vault', 'platform.vault.screen.main.view', ARRAY['PLATFORM']),
('platform.vault.screen.main.create', 'vault', 'Vault Secrets', 'create', 'Create Vault Secrets', 'Store new encrypted secrets', TRUE, 354, 'ADMIN', 'Infrastructure & Workspace', 'vault.main', NULL, NULL, 'CRUD', '/platform/vault', 'platform.vault.screen.main.view', ARRAY['PLATFORM']),
('platform.vault.screen.main.update', 'vault', 'Vault Secrets', 'update', 'Rotate / Update Vault Secrets', 'Rotate keys and edit secret metadata', TRUE, 355, 'ADMIN', 'Infrastructure & Workspace', 'vault.main', NULL, NULL, 'CRUD', '/platform/vault', 'platform.vault.screen.main.view', ARRAY['PLATFORM']),
('platform.vault.screen.main.delete', 'vault', 'Vault Secrets', 'delete', 'Delete Vault Secrets', 'Revoke and remove vault secrets', TRUE, 356, 'ADMIN', 'Infrastructure & Workspace', 'vault.main', NULL, NULL, 'CRUD', '/platform/vault', 'platform.vault.screen.main.view', ARRAY['PLATFORM']),

-- ----------------------------------------------------------------------------
-- PILLAR 4: Infrastructure & Config
-- ----------------------------------------------------------------------------
-- Infra Monitor
('platform.infra.access', 'infra', 'Infra Monitor', 'access', 'Access Infrastructure Monitor Module', 'Enable Docker/server telemetry module', FALSE, 400, 'ADMIN', 'Infrastructure & Workspace', 'infra.main', NULL, NULL, 'MODULE', '/platform/infra', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.infra.screen.main.view', 'infra', 'Infra Monitor', 'view', 'View Infrastructure Monitor Screen', 'Open live infrastructure monitor', FALSE, 401, 'ADMIN', 'Infrastructure & Workspace', 'infra.main', NULL, NULL, 'SCREEN', '/platform/infra', 'platform.infra.access', ARRAY['PLATFORM','PARTNER']),
('platform.infra.feature.control_services', 'infra', 'Infra Monitor', 'manage', 'Restart/Control Containers & Config', 'Execute Docker container control & resource edits (Root)', TRUE, 402, 'ADMIN', 'Infrastructure & Workspace', 'infra.main', NULL, 'feature.control_services', 'FEATURE', '/platform/infra', 'platform.infra.screen.main.view', ARRAY['PLATFORM']),

-- API Gateway
('platform.apis.access', 'apis', 'API Gateway', 'access', 'Access API Gateway Module', 'Enable API gateway & endpoint telemetry', FALSE, 410, 'ADMIN', 'Infrastructure & Workspace', 'apis.main', NULL, NULL, 'MODULE', '/platform/apis', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.apis.screen.main.view', 'apis', 'API Gateway', 'view', 'View API Gateway Screen', 'Open API Gateway traffic & config screen', FALSE, 411, 'ADMIN', 'Infrastructure & Workspace', 'apis.main', NULL, NULL, 'SCREEN', '/platform/apis', 'platform.apis.access', ARRAY['PLATFORM','PARTNER']),
('platform.apis.screen.main.create', 'apis', 'API Gateway', 'create', 'Create API Gateway Policies', 'Register new gateway rate limits/configs', TRUE, 412, 'ADMIN', 'Infrastructure & Workspace', 'apis.main', NULL, NULL, 'CRUD', '/platform/apis', 'platform.apis.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.apis.screen.main.update', 'apis', 'API Gateway', 'update', 'Update API Gateway Policies', 'Edit gateway configs & toggle status', TRUE, 413, 'ADMIN', 'Infrastructure & Workspace', 'apis.main', NULL, NULL, 'CRUD', '/platform/apis', 'platform.apis.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Data & Backups (4 tabs + CRUD)
('platform.data.access', 'data_storage', 'Data & Backups', 'access', 'Access Data & Backups Module', 'Enable storage, backups, deletions & RLS integrity', FALSE, 420, 'ADMIN', 'Infrastructure & Workspace', 'data_storage.main', NULL, NULL, 'MODULE', '/platform/data-management', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.data.screen.main.view', 'data_storage', 'Data & Backups', 'view', 'View Data & Backups Screen', 'Open Data & Backups workbench', FALSE, 421, 'ADMIN', 'Infrastructure & Workspace', 'data_storage.main', NULL, NULL, 'SCREEN', '/platform/data-management', 'platform.data.access', ARRAY['PLATFORM','PARTNER']),
('platform.data.screen.main.tab.storage.view', 'data_storage', 'Data & Backups', 'view', 'Tab: Storage Utilization', 'View institute storage utilization tab', FALSE, 422, 'ADMIN', 'Infrastructure & Workspace', 'data_storage.main', 'storage', NULL, 'TAB', '/platform/data-management', 'platform.data.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.data.screen.main.tab.backups.view', 'data_storage', 'Data & Backups', 'view', 'Tab: Backup & DR Console', 'View backups & DR verification console tab', TRUE, 423, 'ADMIN', 'Infrastructure & Workspace', 'data_storage.main', 'backups', NULL, 'TAB', '/platform/backups', 'platform.data.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.data.screen.main.tab.deletions.view', 'data_storage', 'Data & Backups', 'view', 'Tab: Deletion Workflows', 'View tenant deletion & export workflows tab', TRUE, 424, 'ADMIN', 'Infrastructure & Workspace', 'data_storage.main', 'deletions', NULL, 'TAB', '/platform/data-management/deletions', 'platform.data.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.data.screen.main.tab.integrity.view', 'data_storage', 'Data & Backups', 'view', 'Tab: Tenant Isolation Monitor', 'View RLS/tenant isolation integrity monitor tab', TRUE, 425, 'ADMIN', 'Infrastructure & Workspace', 'data_storage.main', 'integrity', NULL, 'TAB', '/platform/data-management/integrity', 'platform.data.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.data.screen.main.create', 'data_storage', 'Data & Backups', 'create', 'Trigger Backups & Deletion Workflows', 'Initiate backups or tenant deletion workflows', TRUE, 426, 'ADMIN', 'Infrastructure & Workspace', 'data_storage.main', NULL, NULL, 'CRUD', '/platform/data-management', 'platform.data.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.data.screen.main.update', 'data_storage', 'Data & Backups', 'update', 'Update Quotas, DR Policies & Verify Drills', 'Adjust institute storage quotas, DR policies or process deletions', TRUE, 427, 'ADMIN', 'Infrastructure & Workspace', 'data_storage.main', NULL, NULL, 'CRUD', '/platform/data-management', 'platform.data.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.data.screen.main.delete', 'data_storage', 'Data & Backups', 'delete', 'Purge Archives / Deletion Artifacts', 'Purge expired backup/deletion items', TRUE, 428, 'ADMIN', 'Infrastructure & Workspace', 'data_storage.main', NULL, NULL, 'CRUD', '/platform/data-management', 'platform.data.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Lookup Management
('platform.lookups.access', 'lookups', 'Lookup Management', 'access', 'Access Lookup Management Module', 'Enable master enum/lookup values management', FALSE, 430, 'ADMIN', 'Infrastructure & Workspace', 'lookups.main', NULL, NULL, 'MODULE', '/platform/lookups', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.lookups.screen.main.view', 'lookups', 'Lookup Management', 'view', 'View Lookup Management Screen', 'Open master lookups & dropdown options screen', FALSE, 431, 'ADMIN', 'Infrastructure & Workspace', 'lookups.main', NULL, NULL, 'SCREEN', '/platform/lookups', 'platform.lookups.access', ARRAY['PLATFORM','PARTNER']),
('platform.lookups.screen.main.read', 'lookups', 'Lookup Management', 'read', 'Read Lookup Keys & Values', 'View lookup categories and values', FALSE, 432, 'ADMIN', 'Infrastructure & Workspace', 'lookups.main', NULL, NULL, 'CRUD', '/platform/lookups', 'platform.lookups.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.lookups.screen.main.create', 'lookups', 'Lookup Management', 'create', 'Create Lookup Keys & Values', 'Create new lookup keys or enum options', FALSE, 433, 'ADMIN', 'Infrastructure & Workspace', 'lookups.main', NULL, NULL, 'CRUD', '/platform/lookups', 'platform.lookups.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.lookups.screen.main.update', 'lookups', 'Lookup Management', 'update', 'Update & Reorder Lookup Values', 'Edit or reorder lookup dropdown options', FALSE, 434, 'ADMIN', 'Infrastructure & Workspace', 'lookups.main', NULL, NULL, 'CRUD', '/platform/lookups', 'platform.lookups.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.lookups.screen.main.delete', 'lookups', 'Lookup Management', 'delete', 'Delete Lookup Values', 'Remove custom lookup values', FALSE, 435, 'ADMIN', 'Infrastructure & Workspace', 'lookups.main', NULL, NULL, 'CRUD', '/platform/lookups', 'platform.lookups.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Global Configuration (6 tabs + CRUD)
('platform.configuration.access', 'configuration', 'Global Configuration', 'access', 'Access Global Configuration Module', 'Enable system/partner settings and providers', FALSE, 440, 'ADMIN', 'Infrastructure & Workspace', 'configuration.main', NULL, NULL, 'MODULE', '/platform/config', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.configuration.screen.main.view', 'configuration', 'Global Configuration', 'view', 'View Global Configuration Screen', 'Open Global Configuration screen', FALSE, 441, 'ADMIN', 'Infrastructure & Workspace', 'configuration.main', NULL, NULL, 'SCREEN', '/platform/config', 'platform.configuration.access', ARRAY['PLATFORM','PARTNER']),
('platform.configuration.screen.main.tab.general_branding.view', 'configuration', 'Global Configuration', 'view', 'Tab: General & Branding', 'View general defaults & branding config tab', FALSE, 442, 'ADMIN', 'Infrastructure & Workspace', 'configuration.main', 'general_branding', NULL, 'TAB', '/platform/config', 'platform.configuration.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.configuration.screen.main.tab.security_api.view', 'configuration', 'Global Configuration', 'view', 'Tab: Security & API', 'View security policy & API keys config tab', TRUE, 443, 'ADMIN', 'Infrastructure & Workspace', 'configuration.main', 'security_api', NULL, 'TAB', '/platform/config', 'platform.configuration.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.configuration.screen.main.tab.providers_gateways.view', 'configuration', 'Global Configuration', 'view', 'Tab: Providers & Gateways', 'View email/SMS/payment provider integrations tab', TRUE, 444, 'ADMIN', 'Infrastructure & Workspace', 'configuration.main', 'providers_gateways', NULL, 'TAB', '/platform/config', 'platform.configuration.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.configuration.screen.main.tab.operations_flags.view', 'configuration', 'Global Configuration', 'view', 'Tab: Operations & Flags', 'View feature flags and institute overrides tab', FALSE, 445, 'ADMIN', 'Infrastructure & Workspace', 'configuration.main', 'operations_flags', NULL, 'TAB', '/platform/config', 'platform.configuration.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.configuration.screen.main.tab.version_history.view', 'configuration', 'Global Configuration', 'view', 'Tab: Version History', 'View configuration version history & rollback tab', FALSE, 446, 'ADMIN', 'Infrastructure & Workspace', 'configuration.main', 'version_history', NULL, 'TAB', '/platform/config', 'platform.configuration.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.configuration.screen.main.tab.lookups.view', 'configuration', 'Global Configuration', 'view', 'Tab: System Lookups', 'View inline lookup reference tab', FALSE, 447, 'ADMIN', 'Infrastructure & Workspace', 'configuration.main', 'lookups', NULL, 'TAB', '/platform/config', 'platform.configuration.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.configuration.screen.main.update', 'configuration', 'Global Configuration', 'update', 'Save & Rollback Configuration', 'Save settings, test providers, and rollback config versions', TRUE, 448, 'ADMIN', 'Infrastructure & Workspace', 'configuration.main', NULL, NULL, 'CRUD', '/platform/config', 'platform.configuration.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Public Website CMS
('platform.website.access', 'website', 'Public Website CMS', 'access', 'Access Public Website CMS Module', 'Enable partner/platform public website CMS', FALSE, 455, 'ADMIN', 'Infrastructure & Workspace', 'website.main', NULL, NULL, 'MODULE', '/platform/website', NULL, ARRAY['PLATFORM','PARTNER']),
('platform.website.screen.main.view', 'website', 'Public Website CMS', 'view', 'View Public Website CMS Screen', 'Open Public Website branding & CMS editor', FALSE, 456, 'ADMIN', 'Infrastructure & Workspace', 'website.main', NULL, NULL, 'SCREEN', '/platform/website', 'platform.website.access', ARRAY['PLATFORM','PARTNER']),
('platform.website.screen.main.create', 'website', 'Public Website CMS', 'create', 'Create Website Sections & FAQs', 'Add new FAQ items, testimonials, or sections', FALSE, 457, 'ADMIN', 'Infrastructure & Workspace', 'website.main', NULL, NULL, 'CRUD', '/platform/website', 'platform.website.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.website.screen.main.update', 'website', 'Public Website CMS', 'update', 'Edit & Publish Public Website', 'Update branding, hero, modules showcase, and publish site', FALSE, 458, 'ADMIN', 'Infrastructure & Workspace', 'website.main', NULL, NULL, 'CRUD', '/platform/website', 'platform.website.screen.main.view', ARRAY['PLATFORM','PARTNER']),
('platform.website.screen.main.delete', 'website', 'Public Website CMS', 'delete', 'Delete Website Items', 'Remove FAQ items or custom website blocks', FALSE, 459, 'ADMIN', 'Infrastructure & Workspace', 'website.main', NULL, NULL, 'CRUD', '/platform/website', 'platform.website.screen.main.view', ARRAY['PLATFORM','PARTNER']),

-- Account / My Profile
('platform.profile.access', 'profile', 'My Profile & Theme', 'access', 'Access My Profile & Preferences', 'Allow access to own profile & appearance preferences', FALSE, 470, 'ADMIN', 'Infrastructure & Workspace', 'profile.main', NULL, NULL, 'MODULE', '/platform/profile', NULL, ARRAY['PLATFORM','PARTNER','OWN']),
('platform.profile.screen.main.view', 'profile', 'My Profile & Theme', 'view', 'View My Profile & Theme Screen', 'Open My Profile, MFA & Appearance settings', FALSE, 471, 'ADMIN', 'Infrastructure & Workspace', 'profile.main', NULL, NULL, 'SCREEN', '/platform/profile', 'platform.profile.access', ARRAY['PLATFORM','PARTNER','OWN']),
('platform.profile.screen.main.update', 'profile', 'My Profile & Theme', 'update', 'Update Own Profile, MFA & Theme', 'Update personal info, theme, and MFA settings', FALSE, 472, 'ADMIN', 'Infrastructure & Workspace', 'profile.main', NULL, NULL, 'CRUD', '/platform/profile', 'platform.profile.screen.main.view', ARRAY['PLATFORM','PARTNER','OWN'])
ON CONFLICT (permission_key) DO UPDATE SET
    module_key = EXCLUDED.module_key,
    module_name = EXCLUDED.module_name,
    action = EXCLUDED.action,
    label = EXCLUDED.label,
    description = EXCLUDED.description,
    is_sensitive = EXCLUDED.is_sensitive,
    display_order = EXCLUDED.display_order,
    portal = EXCLUDED.portal,
    pillar = EXCLUDED.pillar,
    screen_key = EXCLUDED.screen_key,
    tab_key = EXCLUDED.tab_key,
    feature_key = EXCLUDED.feature_key,
    resource_type = EXCLUDED.resource_type,
    route_pattern = EXCLUDED.route_pattern,
    parent_key = EXCLUDED.parent_key,
    available_scopes = EXCLUDED.available_scopes;

-- Backfill canonical child permissions for existing roles based on their legacy grants
WITH alias_map(legacy_key, canonical_key) AS (
    VALUES
    ('platform.dashboard.read', 'platform.dashboard.access'),
    ('platform.dashboard.read', 'platform.dashboard.screen.main.view'),
    ('platform.dashboard.read', 'platform.dashboard.screen.main.read'),
    ('platform.ai.use', 'platform.ai.access'),
    ('platform.ai.use', 'platform.ai.screen.main.view'),
    ('platform.ai.use', 'platform.ai.screen.main.create'),
    ('platform.ai.use', 'platform.ai.screen.main.read'),
    ('platform.ai.use', 'platform.ai.screen.main.delete'),
    ('platform.work.read', 'platform.work.access'),
    ('platform.work.read', 'platform.work.screen.main.view'),
    ('platform.work.read', 'platform.work.screen.main.tab.board.view'),
    ('platform.work.read', 'platform.work.screen.main.tab.list.view'),
    ('platform.work.read', 'platform.work.screen.main.tab.backlog.view'),
    ('platform.work.read', 'platform.work.screen.main.tab.sprints.view'),
    ('platform.work.read', 'platform.work.screen.main.tab.team.view'),
    ('platform.work.read', 'platform.work.screen.main.read'),
    ('platform.work.manage', 'platform.work.screen.main.create'),
    ('platform.work.manage', 'platform.work.screen.main.update'),
    ('platform.work.manage', 'platform.work.screen.main.delete'),
    ('platform.calendar.read', 'platform.calendar.access'),
    ('platform.calendar.read', 'platform.calendar.screen.main.view'),
    ('platform.calendar.read', 'platform.calendar.screen.main.read'),
    ('platform.calendar.manage', 'platform.calendar.screen.main.create'),
    ('platform.calendar.manage', 'platform.calendar.screen.main.update'),
    ('platform.calendar.manage', 'platform.calendar.screen.main.delete'),
    ('platform.messages.read', 'platform.messages.access'),
    ('platform.messages.read', 'platform.messages.screen.main.view'),
    ('platform.messages.read', 'platform.messages.screen.main.create'),
    ('platform.messages.read', 'platform.messages.screen.main.update'),
    ('platform.messages.read', 'platform.messages.screen.main.delete'),
    ('platform.institutes.read', 'platform.institutes.access'),
    ('platform.institutes.read', 'platform.institutes.screen.main.view'),
    ('platform.institutes.read', 'platform.institutes.screen.detail.view'),
    ('platform.institutes.read', 'platform.institutes.screen.detail.tab.overview.view'),
    ('platform.institutes.read', 'platform.institutes.screen.detail.tab.modules.view'),
    ('platform.institutes.read', 'platform.institutes.screen.detail.tab.users.view'),
    ('platform.institutes.read', 'platform.institutes.screen.detail.tab.subscription.view'),
    ('platform.institutes.read', 'platform.institutes.screen.detail.tab.config.view'),
    ('platform.institutes.read', 'platform.institutes.screen.main.tab.audit.view'),
    ('platform.institutes.create', 'platform.institutes.screen.register.view'),
    ('platform.institutes.update', 'platform.institutes.feature.invite_admin'),
    ('platform.domains.read', 'platform.domains.access'),
    ('platform.domains.read', 'platform.domains.screen.main.view'),
    ('platform.domains.manage', 'platform.domains.screen.main.create'),
    ('platform.domains.manage', 'platform.domains.screen.main.update'),
    ('platform.domains.manage', 'platform.domains.screen.main.delete'),
    ('platform.modules.read', 'platform.modules.access'),
    ('platform.modules.read', 'platform.modules.screen.main.view'),
    ('platform.modules.read', 'platform.modules.screen.main.tab.all_modules.view'),
    ('platform.modules.read', 'platform.modules.screen.main.tab.module_categories.view'),
    ('platform.modules.read', 'platform.modules.screen.main.tab.assign_modules.view'),
    ('platform.modules.read', 'platform.modules.screen.main.tab.module_requests.view'),
    ('platform.modules.manage', 'platform.modules.screen.main.create'),
    ('platform.modules.manage', 'platform.modules.screen.main.update'),
    ('platform.modules.manage', 'platform.modules.screen.main.delete'),
    ('platform.subscriptions.read', 'platform.subscriptions.access'),
    ('platform.subscriptions.read', 'platform.subscriptions.screen.main.view'),
    ('platform.subscriptions.read', 'platform.subscriptions.screen.main.tab.plans.view'),
    ('platform.subscriptions.read', 'platform.subscriptions.screen.main.tab.institute_subscriptions.view'),
    ('platform.subscriptions.read', 'platform.subscriptions.screen.main.tab.billing_invoices.view'),
    ('platform.subscriptions.manage', 'platform.subscriptions.screen.main.create'),
    ('platform.subscriptions.manage', 'platform.subscriptions.screen.main.update'),
    ('platform.subscriptions.manage', 'platform.subscriptions.screen.main.delete'),
    ('platform.analytics.read', 'platform.analytics.access'),
    ('platform.analytics.read', 'platform.analytics.screen.main.view'),
    ('platform.analytics.read', 'platform.analytics.screen.main.tab.revenue.view'),
    ('platform.analytics.read', 'platform.analytics.screen.main.tab.usage.view'),
    ('platform.support.read', 'platform.support.access'),
    ('platform.support.read', 'platform.support.screen.main.view'),
    ('platform.support.approve', 'platform.support.screen.main.update'),
    ('platform.tickets.read', 'platform.tickets.access'),
    ('platform.tickets.read', 'platform.tickets.screen.main.view'),
    ('platform.tickets.manage', 'platform.tickets.screen.main.create'),
    ('platform.tickets.manage', 'platform.tickets.screen.main.update'),
    ('platform.tickets.manage', 'platform.tickets.screen.main.delete'),
    ('platform.notifications.read', 'platform.notifications.access'),
    ('platform.notifications.read', 'platform.notifications.screen.main.view'),
    ('platform.notifications.read', 'platform.announcements.access'),
    ('platform.notifications.read', 'platform.announcements.screen.main.view'),
    ('platform.notifications.read', 'platform.announcements.screen.main.read'),
    ('platform.notifications.manage', 'platform.notifications.screen.main.create'),
    ('platform.notifications.manage', 'platform.notifications.screen.main.update'),
    ('platform.notifications.manage', 'platform.notifications.screen.main.delete'),
    ('platform.notifications.manage', 'platform.announcements.screen.main.create'),
    ('platform.notifications.manage', 'platform.announcements.screen.main.update'),
    ('platform.notifications.manage', 'platform.announcements.screen.main.delete'),
    ('platform.users.read', 'platform.users.access'),
    ('platform.users.read', 'platform.users.screen.main.view'),
    ('platform.users.manage', 'platform.users.screen.main.create'),
    ('platform.users.manage', 'platform.users.screen.main.update'),
    ('platform.users.manage', 'platform.users.screen.main.delete'),
    ('platform.users.manage', 'platform.users.feature.bulk'),
    ('platform.roles.read', 'platform.roles.access'),
    ('platform.roles.read', 'platform.roles.screen.main.view'),
    ('platform.roles.read', 'platform.roles.screen.main.tab.roles_list.view'),
    ('platform.roles.read', 'platform.roles.screen.main.tab.hierarchy.view'),
    ('platform.roles.read', 'platform.roles.screen.main.tab.assign_permissions.view'),
    ('platform.roles.read', 'platform.roles.screen.main.tab.drafted_permissions.view'),
    ('platform.roles.read', 'platform.roles.screen.main.tab.user_overrides.view'),
    ('platform.roles.read', 'platform.roles.feature.simulate'),
    ('platform.roles.manage', 'platform.roles.screen.main.create'),
    ('platform.roles.manage', 'platform.roles.screen.main.update'),
    ('platform.roles.manage', 'platform.roles.screen.main.delete'),
    ('platform.roles.manage', 'platform.roles.feature.publish'),
    ('platform.roles.manage', 'platform.roles.feature.clone'),
    ('platform.roles.manage', 'platform.roles.feature.rollback'),
    ('platform.roles.manage', 'platform.roles.feature.manage_overrides'),
    ('platform.compliance.read', 'platform.compliance.access'),
    ('platform.compliance.read', 'platform.compliance.screen.main.view'),
    ('platform.compliance.read', 'platform.compliance.screen.main.tab.documents.view'),
    ('platform.compliance.read', 'platform.compliance.screen.main.tab.agreements.view'),
    ('platform.compliance.read', 'platform.compliance.screen.main.tab.data_requests.view'),
    ('platform.compliance.read', 'platform.compliance.screen.main.tab.retention.view'),
    ('platform.compliance.read', 'platform.compliance.screen.main.tab.governance.view'),
    ('platform.compliance.manage', 'platform.compliance.screen.main.create'),
    ('platform.compliance.manage', 'platform.compliance.screen.main.update'),
    ('platform.compliance.manage', 'platform.compliance.screen.main.delete'),
    ('platform.audit.read', 'platform.audit.access'),
    ('platform.audit.read', 'platform.audit.screen.main.view'),
    ('platform.vault.read', 'platform.vault.access'),
    ('platform.vault.read', 'platform.vault.screen.main.view'),
    ('platform.vault.read', 'platform.vault.screen.main.tab.secrets.view'),
    ('platform.vault.read', 'platform.vault.screen.main.tab.versions.view'),
    ('platform.vault.manage', 'platform.vault.screen.main.create'),
    ('platform.vault.manage', 'platform.vault.screen.main.update'),
    ('platform.vault.manage', 'platform.vault.screen.main.delete'),
    ('platform.security.read', 'platform.infra.access'),
    ('platform.security.read', 'platform.infra.screen.main.view'),
    ('platform.security.manage', 'platform.infra.feature.control_services'),
    ('platform.data.read', 'platform.data.access'),
    ('platform.data.read', 'platform.data.screen.main.view'),
    ('platform.data.read', 'platform.data.screen.main.tab.storage.view'),
    ('platform.data.read', 'platform.data.screen.main.tab.backups.view'),
    ('platform.data.read', 'platform.data.screen.main.tab.deletions.view'),
    ('platform.data.read', 'platform.data.screen.main.tab.integrity.view'),
    ('platform.data.manage', 'platform.data.screen.main.create'),
    ('platform.data.manage', 'platform.data.screen.main.update'),
    ('platform.data.manage', 'platform.data.screen.main.delete'),
    ('platform.lookups.manage', 'platform.lookups.access'),
    ('platform.lookups.manage', 'platform.lookups.screen.main.view'),
    ('platform.lookups.manage', 'platform.lookups.screen.main.read'),
    ('platform.lookups.manage', 'platform.lookups.screen.main.create'),
    ('platform.lookups.manage', 'platform.lookups.screen.main.update'),
    ('platform.lookups.manage', 'platform.lookups.screen.main.delete'),
    ('platform.configuration.read', 'platform.configuration.access'),
    ('platform.configuration.read', 'platform.configuration.screen.main.view'),
    ('platform.configuration.read', 'platform.configuration.screen.main.tab.general_branding.view'),
    ('platform.configuration.read', 'platform.configuration.screen.main.tab.security_api.view'),
    ('platform.configuration.read', 'platform.configuration.screen.main.tab.providers_gateways.view'),
    ('platform.configuration.read', 'platform.configuration.screen.main.tab.operations_flags.view'),
    ('platform.configuration.read', 'platform.configuration.screen.main.tab.version_history.view'),
    ('platform.configuration.read', 'platform.configuration.screen.main.tab.lookups.view'),
    ('platform.configuration.read', 'platform.apis.access'),
    ('platform.configuration.read', 'platform.apis.screen.main.view'),
    ('platform.configuration.read', 'platform.website.access'),
    ('platform.configuration.read', 'platform.website.screen.main.view'),
    ('platform.configuration.manage', 'platform.configuration.screen.main.update'),
    ('platform.configuration.manage', 'platform.apis.screen.main.create'),
    ('platform.configuration.manage', 'platform.apis.screen.main.update'),
    ('platform.configuration.manage', 'platform.website.screen.main.create'),
    ('platform.configuration.manage', 'platform.website.screen.main.update'),
    ('platform.configuration.manage', 'platform.website.screen.main.delete')
)
INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect, scope_level)
SELECT DISTINCT prp.role_id, pp.id, pp.permission_key, prp.effect, prp.scope_level
FROM public.platform_role_permissions prp
JOIN alias_map am ON am.legacy_key = prp.permission_key
JOIN public.platform_permissions pp ON pp.permission_key = am.canonical_key
ON CONFLICT (role_id, permission_key) DO NOTHING;

-- Grant baseline personal workspace (approvals & profile) to active built-in partner/platform roles
INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect, scope_level)
SELECT r.id, pp.id, pp.permission_key, 'allow', COALESCE(r.default_scope, 'PLATFORM')
FROM public.platform_roles r
JOIN public.platform_permissions pp ON pp.permission_key IN (
    'platform.profile.access', 'platform.profile.screen.main.view', 'platform.profile.screen.main.update',
    'platform.approvals.access', 'platform.approvals.screen.main.view', 'platform.approvals.screen.main.read'
)
WHERE r.is_system_role = TRUE AND COALESCE(r.is_system_owner, FALSE) = FALSE
ON CONFLICT (role_id, permission_key) DO NOTHING;

-- ============================================================================
-- 3. Complete Admin ERP Catalog Additions (rbac_permission_catalog)
--    Fill gaps: approvals, website_cms (all 18 subscreens), finance_suite tabs,
--    read CRUDs for dashboard/audit_logs/ai_insights.
-- ============================================================================
INSERT INTO public.rbac_permission_catalog (
    permission_key, module_id, module_name, portal, pillar, screen_key, tab_key, feature_key,
    resource_type, action, label, description, route_pattern, parent_key, display_order, is_sensitive, available_scopes
) VALUES
-- Approvals Inbox (Executive Hub)
('approvals.access', 'approvals', 'My Approvals', 'ADMIN', 'Executive Hub', 'main', NULL, NULL, 'MODULE', 'access', 'Access My Approvals Module', 'Enable unified approvals inbox', '/admin/approvals', NULL, 250, FALSE, ARRAY['INSTITUTE','DEPARTMENT','ASSIGNED','SELF']),
('approvals.screen.main.view', 'approvals', 'My Approvals', 'ADMIN', 'Executive Hub', 'main', NULL, NULL, 'SCREEN', 'view', 'View My Approvals Screen', 'Open My Approvals inbox screen', '/admin/approvals', 'approvals.access', 251, FALSE, ARRAY['INSTITUTE','DEPARTMENT','ASSIGNED','SELF']),
('approvals.screen.main.read', 'approvals', 'My Approvals', 'ADMIN', 'Executive Hub', 'main', NULL, NULL, 'CRUD', 'read', 'Read Pending Approvals', 'View approval requests and history', '/admin/approvals', 'approvals.screen.main.view', 252, FALSE, ARRAY['INSTITUTE','DEPARTMENT','ASSIGNED','SELF']),
('approvals.screen.main.update', 'approvals', 'My Approvals', 'ADMIN', 'Executive Hub', 'main', NULL, NULL, 'CRUD', 'update', 'Update Approval Status', 'Approve or reject pending items', '/admin/approvals', 'approvals.screen.main.view', 253, TRUE, ARRAY['INSTITUTE','DEPARTMENT']),
('approvals.feature.decide', 'approvals', 'My Approvals', 'ADMIN', 'Executive Hub', 'main', NULL, 'decide', 'FEATURE', 'approve', 'Approve / Reject Requests', 'Authorize or decline approval requests', '/admin/approvals', 'approvals.screen.main.view', 254, TRUE, ARRAY['INSTITUTE','DEPARTMENT']),

-- Finance Suite Tabs (fee_management)
('fee_management.screen.finance_suite.tab.overview.view', 'fee_management', 'Fees & Financial Suite', 'ADMIN', 'Finance & Operations', 'finance_suite', 'overview', NULL, 'TAB', 'view', 'Tab: Finance Overview', 'View Financial Suite overview tab', '/admin/finance', 'fee_management.screen.finance_suite.view', 531, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('fee_management.screen.finance_suite.tab.pnl_statement.view', 'fee_management', 'Fees & Financial Suite', 'ADMIN', 'Finance & Operations', 'finance_suite', 'pnl_statement', NULL, 'TAB', 'view', 'Tab: P&L Statement', 'View Profit & Loss statement tab', '/admin/finance', 'fee_management.screen.finance_suite.view', 532, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('fee_management.screen.finance_suite.tab.general_ledger.view', 'fee_management', 'Fees & Financial Suite', 'ADMIN', 'Finance & Operations', 'finance_suite', 'general_ledger', NULL, 'TAB', 'view', 'Tab: General Ledger', 'View general ledger transactions tab', '/admin/finance', 'fee_management.screen.finance_suite.view', 533, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('fee_management.screen.finance_suite.tab.revenue_dues.view', 'fee_management', 'Fees & Financial Suite', 'ADMIN', 'Finance & Operations', 'finance_suite', 'revenue_dues', NULL, 'TAB', 'view', 'Tab: Revenue & Dues', 'View fee collections & receivables tab', '/admin/finance', 'fee_management.screen.finance_suite.view', 534, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('fee_management.screen.finance_suite.tab.expenses_payroll.view', 'fee_management', 'Fees & Financial Suite', 'ADMIN', 'Finance & Operations', 'finance_suite', 'expenses_payroll', NULL, 'TAB', 'view', 'Tab: Expenses & Payroll', 'View expenses & salary disbursements tab', '/admin/finance', 'fee_management.screen.finance_suite.view', 535, TRUE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('fee_management.screen.finance_suite.tab.budgets_forecast.view', 'fee_management', 'Fees & Financial Suite', 'ADMIN', 'Finance & Operations', 'finance_suite', 'budgets_forecast', NULL, 'TAB', 'view', 'Tab: Budgets & Forecast', 'View annual budgets & forecasting tab', '/admin/finance', 'fee_management.screen.finance_suite.view', 536, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),

-- Dashboard, Audit & AI Insights Read CRUD
('dashboard.screen.main.read', 'dashboard', 'Executive Dashboard', 'ADMIN', 'Executive Hub', 'main', NULL, NULL, 'CRUD', 'read', 'Read Dashboard KPIs', 'View executive KPIs and analytics charts', '/admin/dashboard', 'dashboard.screen.main.view', 102, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE','DEPARTMENT','SELF']),
('audit_logs.screen.main.read', 'audit_logs', 'Security Audit Logs', 'ADMIN', 'Security & Compliance', 'main', NULL, NULL, 'CRUD', 'read', 'Read Audit Trail', 'Inspect security & operational audit records', '/admin/audit-log', 'audit_logs.screen.main.view', 702, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('ai_insights.screen.main.read', 'ai_insights', 'AI Smart Insights', 'ADMIN', 'System Administration & Dev', 'main', NULL, NULL, 'CRUD', 'read', 'Read AI Smart Insights', 'View smart institutional recommendations', '/admin/insights', 'ai_insights.screen.main.view', 882, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),

-- Website CMS (System Administration & Dev — complete screens + tabs + CRUD)
('website_cms.access', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', NULL, NULL, 'MODULE', 'access', 'Access Website CMS Module', 'Enable institutional website & portal builder', '/admin/website', NULL, 860, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', NULL, NULL, 'SCREEN', 'view', 'View Website CMS Dashboard', 'Open Website CMS dashboard & site overview', '/admin/website', 'website_cms.access', 861, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.cms_dashboard.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'cms_dashboard', NULL, 'TAB', 'view', 'Subscreen: CMS Dashboard', 'View Website CMS overview', '/admin/website', 'website_cms.screen.main.view', 862, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.pages.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'pages', NULL, 'TAB', 'view', 'Subscreen: Website Pages', 'Manage institutional pages', '/admin/website/pages', 'website_cms.screen.main.view', 863, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.page_builder.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'page_builder', NULL, 'TAB', 'view', 'Subscreen: Visual Page Builder', 'Open block-based visual page builder', '/admin/website/builder', 'website_cms.screen.main.view', 864, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.content_management.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'content_management', NULL, 'TAB', 'view', 'Subscreen: Content Management', 'Manage website sections & content items', '/admin/website/content', 'website_cms.screen.main.view', 865, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.news_announcements.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'news_announcements', NULL, 'TAB', 'view', 'Subscreen: News & Events Announcements', 'Manage public announcements feed', '/admin/website/news-events/announcements', 'website_cms.screen.main.view', 866, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.news_announcement_categories.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'news_announcement_categories', NULL, 'TAB', 'view', 'Subscreen: Announcement Categories', 'Manage public announcement categories', '/admin/website/news-events/announcement-categories', 'website_cms.screen.main.view', 867, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.news_announcement_details.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'news_announcement_details', NULL, 'TAB', 'view', 'Subscreen: Announcement Details', 'Manage public announcement detail blocks', '/admin/website/news-events/announcement-details', 'website_cms.screen.main.view', 868, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.news_achievements.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'news_achievements', NULL, 'TAB', 'view', 'Subscreen: Achievements Showcase', 'Manage institute/student achievements', '/admin/website/news-events/achievements', 'website_cms.screen.main.view', 869, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.news_achievement_categories.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'news_achievement_categories', NULL, 'TAB', 'view', 'Subscreen: Achievement Categories', 'Manage achievement categories', '/admin/website/news-events/achievement-categories', 'website_cms.screen.main.view', 870, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.news_achievement_levels.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'news_achievement_levels', NULL, 'TAB', 'view', 'Subscreen: Achievement Levels', 'Manage achievement levels', '/admin/website/news-events/achievement-levels', 'website_cms.screen.main.view', 871, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.news_achievement_gallery.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'news_achievement_gallery', NULL, 'TAB', 'view', 'Subscreen: Achievement Gallery', 'Manage public gallery showcases', '/admin/website/news-events/achievement-gallery', 'website_cms.screen.main.view', 872, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.news_achievement_settings.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'news_achievement_settings', NULL, 'TAB', 'view', 'Subscreen: Achievement & Birthday Settings', 'Manage public highlights & birthday showcase settings', '/admin/website/news-events/achievement-settings', 'website_cms.screen.main.view', 873, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.media_library.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'media_library', NULL, 'TAB', 'view', 'Subscreen: Media Library', 'Manage uploaded website media assets', '/admin/website/media', 'website_cms.screen.main.view', 874, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.navigation_menus.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'navigation_menus', NULL, 'TAB', 'view', 'Subscreen: Navigation & Menus', 'Configure public header/footer navigation menus', '/admin/website/navigation', 'website_cms.screen.main.view', 875, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.theme_branding.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'theme_branding', NULL, 'TAB', 'view', 'Subscreen: Theme & Branding', 'Customize website colors, typography, and logos', '/admin/website/theme', 'website_cms.screen.main.view', 876, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.forms_enquiries.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'forms_enquiries', NULL, 'TAB', 'view', 'Subscreen: Forms & Enquiries', 'View and manage website forms and admissions enquiries', '/admin/website/forms', 'website_cms.screen.main.view', 877, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.seo_analytics.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'seo_analytics', NULL, 'TAB', 'view', 'Subscreen: SEO & Analytics', 'Configure meta tags, sitemaps, and analytics', '/admin/website/seo', 'website_cms.screen.main.view', 878, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.tab.settings.view', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', 'settings', NULL, 'TAB', 'view', 'Subscreen: Website Settings', 'Configure domain binding & publishing mode', '/admin/website/settings', 'website_cms.screen.main.view', 879, TRUE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.create', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', NULL, NULL, 'CRUD', 'create', 'Create Website Content', 'Create pages, blocks, announcements, forms & media', '/admin/website', 'website_cms.screen.main.view', 880, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.read', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', NULL, NULL, 'CRUD', 'read', 'Read Website Content & Forms', 'View website CMS configuration and enquiries', '/admin/website', 'website_cms.screen.main.view', 881, FALSE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.update', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', NULL, NULL, 'CRUD', 'update', 'Update & Publish Website', 'Edit content and publish pages live', '/admin/website', 'website_cms.screen.main.view', 882, TRUE, ARRAY['ALL_INSTITUTES','INSTITUTE']),
('website_cms.screen.main.delete', 'website_cms', 'Website CMS', 'ADMIN', 'System Administration & Dev', 'main', NULL, NULL, 'CRUD', 'delete', 'Delete Website Pages & Items', 'Delete pages, media, forms, or announcements', '/admin/website', 'website_cms.screen.main.view', 883, TRUE, ARRAY['ALL_INSTITUTES','INSTITUTE'])
ON CONFLICT (permission_key) DO UPDATE SET
    module_id = EXCLUDED.module_id,
    module_name = EXCLUDED.module_name,
    portal = EXCLUDED.portal,
    pillar = EXCLUDED.pillar,
    screen_key = EXCLUDED.screen_key,
    tab_key = EXCLUDED.tab_key,
    feature_key = EXCLUDED.feature_key,
    resource_type = EXCLUDED.resource_type,
    action = EXCLUDED.action,
    label = EXCLUDED.label,
    description = EXCLUDED.description,
    route_pattern = EXCLUDED.route_pattern,
    parent_key = EXCLUDED.parent_key,
    display_order = EXCLUDED.display_order,
    is_sensitive = EXCLUDED.is_sensitive,
    available_scopes = EXCLUDED.available_scopes;

-- Seed new Admin catalog permissions onto Admin / Principal / Director / Finance / Support roles cleanly
INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
SELECT r.id, c.permission_key, 'allow', COALESCE(r.default_scope, 'INSTITUTE'), d.flag
FROM public.app_roles r
CROSS JOIN public.rbac_permission_catalog c
CROSS JOIN (VALUES (FALSE), (TRUE)) AS d(flag)
WHERE c.module_id IN ('approvals', 'website_cms')
  AND LOWER(r.name) IN ('admin', 'principal', 'director', 'institute_admin')
ON CONFLICT DO NOTHING;

INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
SELECT DISTINCT rp.role_id, c.permission_key, rp.effect, rp.scope_level, rp.is_draft
FROM public.rbac_role_permissions rp
JOIN public.rbac_permission_catalog c ON c.module_id = 'fee_management'
  AND c.screen_key = 'finance_suite'
  AND c.resource_type = 'TAB'
WHERE rp.permission_key = 'fee_management.screen.finance_suite.view'
ON CONFLICT DO NOTHING;

-- ============================================================================
-- 4. Upgrade fn_platform_resolve_identity
--    - Full recursive hierarchy inheritance (stop at is_system_owner = TRUE)
--    - DENY > ALLOW across inherited roles
--    - Unexpired platform_user_permission_overrides applied last
--    - Emits structured RBAC payload (screens, tabs, features, routes, crud, denied_keys, scopes_by_key)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_resolve_identity(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_user RECORD;
    v_roles JSONB := '[]'::jsonb;
    v_primary_role RECORD;
    v_is_owner BOOLEAN := FALSE;
    v_partner_id UUID := NULL;
    v_is_root BOOLEAN := FALSE;
    v_perms TEXT[] := ARRAY[]::text[];
    v_denied TEXT[] := ARRAY[]::text[];
    v_screens TEXT[] := ARRAY[]::text[];
    v_tabs TEXT[] := ARRAY[]::text[];
    v_features TEXT[] := ARRAY[]::text[];
    v_routes TEXT[] := ARRAY[]::text[];
    v_scopes_map JSONB := '{}'::jsonb;
    v_crud JSONB := '{}'::jsonb;
    v_scopes UUID[] := ARRAY[]::uuid[];
    v_perm_version INT := 1;
BEGIN
    SELECT * INTO v_user
    FROM public.platform_users
    WHERE id = p_user_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('is_platform_user', FALSE);
    END IF;

    v_partner_id := v_user.partner_id;
    IF v_partner_id IS NULL
       AND p_user_id <> '00000000-0000-0000-0000-000000000001'::uuid
       AND COALESCE(v_user.is_platform_owner, FALSE) = FALSE
    THEN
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
        'is_system_owner', r.is_system_owner,
        'default_scope', COALESCE(r.default_scope, 'PLATFORM'),
        'perm_version', COALESCE(r.perm_version, 1)
    ) ORDER BY r.hierarchy_level, r.code), '[]'::jsonb)
    INTO v_roles
    FROM public.platform_user_roles pur
    JOIN public.platform_roles r ON r.id = pur.role_id
    WHERE pur.platform_user_id = p_user_id
      AND pur.is_active = TRUE
      AND r.is_active = TRUE;

    SELECT r.* INTO v_primary_role
    FROM public.platform_user_roles pur
    JOIN public.platform_roles r ON r.id = pur.role_id
    WHERE pur.platform_user_id = p_user_id
      AND pur.is_active = TRUE
      AND r.is_active = TRUE
    ORDER BY r.hierarchy_level ASC, r.code ASC
    LIMIT 1;

    SELECT COALESCE(MAX(COALESCE(r.perm_version, 1)), 1)
    INTO v_perm_version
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

    IF v_is_root THEN
        SELECT
            COALESCE(ARRAY_AGG(permission_key ORDER BY display_order, permission_key), ARRAY[]::text[]),
            ARRAY[]::text[],
            COALESCE(ARRAY_AGG(DISTINCT screen_key) FILTER (WHERE resource_type = 'SCREEN' AND screen_key IS NOT NULL), ARRAY[]::text[]),
            COALESCE(ARRAY_AGG(DISTINCT permission_key) FILTER (WHERE resource_type = 'TAB'), ARRAY[]::text[]),
            COALESCE(ARRAY_AGG(DISTINCT permission_key) FILTER (WHERE resource_type = 'FEATURE'), ARRAY[]::text[]),
            COALESCE(ARRAY_AGG(DISTINCT route_pattern) FILTER (WHERE resource_type IN ('SCREEN','TAB') AND route_pattern IS NOT NULL), ARRAY[]::text[]),
            COALESCE(jsonb_object_agg(permission_key, 'PLATFORM'), '{}'::jsonb)
        INTO v_perms, v_denied, v_screens, v_tabs, v_features, v_routes, v_scopes_map
        FROM public.platform_permissions;
    ELSIF v_is_owner AND v_partner_id IS NOT NULL THEN
        -- Partner Owner (non-root): full access to all partner-applicable permissions,
        -- never global root Vault or Docker container service controls
        SELECT
            COALESCE(ARRAY_AGG(permission_key ORDER BY display_order, permission_key), ARRAY[]::text[]),
            ARRAY[]::text[],
            COALESCE(ARRAY_AGG(DISTINCT screen_key) FILTER (WHERE resource_type = 'SCREEN' AND screen_key IS NOT NULL), ARRAY[]::text[]),
            COALESCE(ARRAY_AGG(DISTINCT permission_key) FILTER (WHERE resource_type = 'TAB'), ARRAY[]::text[]),
            COALESCE(ARRAY_AGG(DISTINCT permission_key) FILTER (WHERE resource_type = 'FEATURE'), ARRAY[]::text[]),
            COALESCE(ARRAY_AGG(DISTINCT route_pattern) FILTER (WHERE resource_type IN ('SCREEN','TAB') AND route_pattern IS NOT NULL), ARRAY[]::text[]),
            COALESCE(jsonb_object_agg(permission_key, 'PARTNER'), '{}'::jsonb)
        INTO v_perms, v_denied, v_screens, v_tabs, v_features, v_routes, v_scopes_map
        FROM public.platform_permissions
        WHERE module_key NOT IN ('vault')
          AND permission_key NOT IN ('platform.infra.feature.control_services', 'platform.security.manage');
    ELSE
        -- Standard Platform / Partner staff role hierarchy + DENY > ALLOW + user overrides
        WITH RECURSIVE role_tree AS (
            SELECT
                r.id, r.parent_role_id, r.inherit_permissions, r.is_system_owner,
                COALESCE(r.default_scope, CASE WHEN v_partner_id IS NOT NULL THEN 'PARTNER' ELSE 'PLATFORM' END) AS role_scope,
                0 AS depth,
                ARRAY[r.id] AS visited
            FROM public.platform_user_roles pur
            JOIN public.platform_roles r ON r.id = pur.role_id
            WHERE pur.platform_user_id = p_user_id
              AND pur.is_active = TRUE
              AND r.is_active = TRUE
            UNION ALL
            SELECT
                p.id, p.parent_role_id, p.inherit_permissions, p.is_system_owner,
                COALESCE(p.default_scope, rt.role_scope) AS role_scope,
                rt.depth + 1,
                rt.visited || p.id
            FROM public.platform_roles p
            JOIN role_tree rt ON p.id = rt.parent_role_id
            WHERE COALESCE(rt.inherit_permissions, TRUE) = TRUE
              AND COALESCE(p.is_system_owner, FALSE) = FALSE
              AND NOT (p.id = ANY(rt.visited))
              AND rt.depth < 12
        ),
        role_entries AS (
            SELECT
                prp.permission_key,
                prp.effect,
                COALESCE(prp.scope_level, rt.role_scope) AS scope_level,
                rt.depth
            FROM role_tree rt
            JOIN public.platform_role_permissions prp ON prp.role_id = rt.id
            WHERE prp.effect IN ('allow', 'deny')
        ),
        role_resolved AS (
            SELECT DISTINCT ON (permission_key)
                permission_key,
                effect,
                scope_level
            FROM role_entries
            ORDER BY
                permission_key,
                (depth = 0) DESC,
                (effect = 'deny') DESC,
                depth ASC
        ),
        -- Also across multiple direct roles on same user: DENY beats ALLOW
        direct_multi_role AS (
            SELECT DISTINCT ON (permission_key)
                permission_key,
                effect,
                scope_level
            FROM role_resolved
            ORDER BY permission_key, (effect = 'deny') DESC
        ),
        user_ovr AS (
            SELECT
                permission_key,
                effect,
                COALESCE(scope_level, 'PLATFORM') AS scope_level
            FROM public.platform_user_permission_overrides
            WHERE user_id = p_user_id
              AND (expires_at IS NULL OR expires_at > NOW())
        ),
        merged AS (
            SELECT
                c.permission_key,
                c.module_key,
                c.screen_key,
                c.tab_key,
                c.resource_type,
                c.action,
                c.route_pattern,
                COALESCE(uo.effect, dmr.effect) AS final_effect,
                COALESCE(uo.scope_level, dmr.scope_level, CASE WHEN v_partner_id IS NOT NULL THEN 'PARTNER' ELSE 'PLATFORM' END) AS final_scope
            FROM public.platform_permissions c
            LEFT JOIN direct_multi_role dmr ON dmr.permission_key = c.permission_key
            LEFT JOIN user_ovr uo ON uo.permission_key = c.permission_key
            WHERE (dmr.effect IS NOT NULL OR uo.effect IS NOT NULL)
              AND (
                  v_partner_id IS NULL
                  OR (c.module_key NOT IN ('vault') AND c.permission_key NOT IN ('platform.infra.feature.control_services', 'platform.security.manage'))
              )
        )
        SELECT
            COALESCE(ARRAY_AGG(permission_key) FILTER (WHERE final_effect = 'allow'), ARRAY[]::text[]),
            COALESCE(ARRAY_AGG(permission_key) FILTER (WHERE final_effect = 'deny'), ARRAY[]::text[]),
            COALESCE(ARRAY_AGG(DISTINCT screen_key) FILTER (WHERE final_effect = 'allow' AND resource_type = 'SCREEN' AND screen_key IS NOT NULL), ARRAY[]::text[]),
            COALESCE(ARRAY_AGG(DISTINCT permission_key) FILTER (WHERE final_effect = 'allow' AND resource_type = 'TAB'), ARRAY[]::text[]),
            COALESCE(ARRAY_AGG(DISTINCT permission_key) FILTER (WHERE final_effect = 'allow' AND resource_type = 'FEATURE'), ARRAY[]::text[]),
            COALESCE(ARRAY_AGG(DISTINCT route_pattern) FILTER (WHERE final_effect = 'allow' AND resource_type IN ('SCREEN','TAB') AND route_pattern IS NOT NULL), ARRAY[]::text[]),
            COALESCE(jsonb_object_agg(permission_key, final_scope) FILTER (WHERE final_effect = 'allow'), '{}'::jsonb)
        INTO v_perms, v_denied, v_screens, v_tabs, v_features, v_routes, v_scopes_map
        FROM merged;
    END IF;

    -- Aggregate CRUD map per module_key / screen_key
    SELECT COALESCE(jsonb_object_agg(grp_key, actions_arr), '{}'::jsonb)
    INTO v_crud
    FROM (
        SELECT
            COALESCE(c.screen_key, c.module_key || '.main') AS grp_key,
            jsonb_agg(DISTINCT c.action ORDER BY c.action) AS actions_arr
        FROM public.platform_permissions c
        WHERE c.resource_type = 'CRUD'
          AND c.permission_key = ANY(v_perms)
        GROUP BY 1
    ) t;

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
        'primary_role_id', v_primary_role.id,
        'default_scope', COALESCE(v_primary_role.default_scope, CASE WHEN v_partner_id IS NOT NULL THEN 'PARTNER' ELSE 'PLATFORM' END),
        'portal_access', COALESCE(v_primary_role.portal_access, 'ADMIN'),
        'inherit_permissions', COALESCE(v_primary_role.inherit_permissions, TRUE),
        'perm_version', v_perm_version,
        'permissions', to_jsonb(v_perms),
        'allowed_keys', to_jsonb(v_perms),
        'denied_keys', to_jsonb(v_denied),
        'screens', to_jsonb(v_screens),
        'tabs', to_jsonb(v_tabs),
        'features', to_jsonb(v_features),
        'routes', to_jsonb(v_routes),
        'scopes_by_key', v_scopes_map,
        'crud', v_crud,
        'last_login_at', v_user.last_login_at
    );
END;
$function$;

-- ============================================================================
-- 5. Upgrade Platform/Partner RBAC Matrix, Draft, Publish, Simulate, List,
--    Upsert, Clone, Delete & Overrides Stored Procedures
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_rbac_get_role_matrix(p_role_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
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
          AND COALESCE(p.is_system_owner, FALSE) = FALSE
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
        WHERE a.depth > 0 AND rp.effect IN ('allow', 'deny')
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
                WHEN drf.permission_key IS NOT NULL THEN
                    CASE WHEN drf.effect = 'inherit' THEN COALESCE(inh.inherited_effect, 'not_set') ELSE drf.effect END
                ELSE COALESCE(pub.effect, inh.inherited_effect, 'not_set')
            END AS effective_draft_effect,
            CASE
                WHEN drf.permission_key IS NOT NULL AND drf.effect = 'inherit'
                    THEN COALESCE(inh.inherited_scope, v_role.default_scope, 'PLATFORM')
                ELSE COALESCE(drf.scope_level, pub.scope_level, inh.inherited_scope, v_role.default_scope, 'PLATFORM')
            END AS effective_draft_scope,
            (drf.permission_key IS NOT NULL AND (
                COALESCE(pub.effect, 'inherit') IS DISTINCT FROM COALESCE(drf.effect, 'inherit')
                OR COALESCE(pub.scope_level, '') IS DISTINCT FROM COALESCE(drf.scope_level, '')
            )) AS has_draft_change
        FROM public.platform_permissions c
        LEFT JOIN pub ON pub.permission_key = c.permission_key
        LEFT JOIN drf ON drf.permission_key = c.permission_key
        LEFT JOIN inh ON inh.permission_key = c.permission_key
        WHERE (
            v_role.partner_id IS NULL
            OR (c.module_key NOT IN ('vault') AND c.permission_key NOT IN ('platform.infra.feature.control_services', 'platform.security.manage'))
        )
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
            'role_type', COALESCE(v_role.role_type, CASE WHEN v_role.is_system_role THEN 'SYSTEM' ELSE 'CUSTOM' END),
            'is_custom', (NOT v_role.is_system_role),
            'is_system_root', COALESCE(v_role.is_system_owner, FALSE),
            'level', v_role.hierarchy_level,
            'parent_role_id', v_role.parent_role_id,
            'inherit_permissions', COALESCE(v_role.inherit_permissions, TRUE),
            'portal_access', jsonb_build_array(COALESCE(v_role.portal_access, 'ADMIN')),
            'default_scope', COALESCE(v_role.default_scope, 'PLATFORM'),
            'institute_id', v_role.partner_id,
            'partner_id', v_role.partner_id,
            'perm_version', COALESCE(v_role.perm_version, 1)
        ),
        'pending_changes_count', v_pending_count,
        'matrix', v_items
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_save_role_draft(p_role_id uuid, p_entries jsonb, p_actor_id uuid DEFAULT NULL::uuid)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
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
    IF v_role.is_system_owner OR UPPER(v_role.code) = 'PLATFORM_OWNER' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'PLATFORM_OWNER retains unconditional wildcard access');
    END IF;

    DELETE FROM public.platform_role_permission_drafts WHERE role_id = p_role_id;

    FOR v_entry IN SELECT * FROM jsonb_array_elements(COALESCE(p_entries, '[]'::jsonb)) LOOP
        v_key := v_entry->>'permission_key';
        v_effect := LOWER(COALESCE(v_entry->>'effect', 'inherit'));
        v_scope := UPPER(COALESCE(v_entry->>'scope_level', COALESCE(v_role.default_scope, 'PLATFORM')));

        IF v_effect IN ('allow', 'deny', 'inherit')
           AND EXISTS (SELECT 1 FROM public.platform_permissions WHERE permission_key = v_key)
        THEN
            -- Save ONLY in draft table; never mutate live published rules until Publish!
            INSERT INTO public.platform_role_permission_drafts (role_id, permission_key, effect, scope_level, updated_by, updated_at)
            VALUES (p_role_id, v_key, v_effect, v_scope, p_actor_id, NOW())
            ON CONFLICT (role_id, permission_key) DO UPDATE SET
                effect = EXCLUDED.effect,
                scope_level = EXCLUDED.scope_level,
                updated_by = EXCLUDED.updated_by,
                updated_at = NOW();
            v_saved := v_saved + 1;
        END IF;
    END LOOP;

    RETURN jsonb_build_object('success', TRUE, 'saved_count', v_saved);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_publish_role(p_role_id uuid, p_actor_id uuid DEFAULT NULL::uuid, p_note text DEFAULT NULL::text)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_role RECORD;
    v_ver INT;
    v_snap JSONB;
BEGIN
    SELECT * INTO v_role FROM public.platform_roles WHERE id = p_role_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Role not found');
    END IF;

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

    INSERT INTO public.platform_role_change_history (role_id, role_code, actor_id, action, new_state, reason)
    VALUES (p_role_id, v_role.code, p_actor_id, 'publish_matrix', jsonb_build_object('version_num', v_ver, 'rules_count', jsonb_array_length(v_snap)), p_note);

    RETURN jsonb_build_object('success', TRUE, 'version_num', v_ver, 'rules_count', jsonb_array_length(v_snap));
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_simulate_role(p_role_id uuid, p_use_draft boolean DEFAULT true)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_role RECORD;
    v_screens JSONB := '[]'::jsonb;
    v_tabs JSONB := '[]'::jsonb;
    v_features JSONB := '[]'::jsonb;
    v_routes JSONB := '[]'::jsonb;
    v_denied JSONB := '[]'::jsonb;
BEGIN
    SELECT * INTO v_role FROM public.platform_roles WHERE id = p_role_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('screens', '[]'::jsonb, 'tabs', '[]'::jsonb, 'features', '[]'::jsonb, 'routes', '[]'::jsonb, 'denied_keys', '[]'::jsonb);
    END IF;

    IF v_role.is_system_owner OR UPPER(v_role.code) = 'PLATFORM_OWNER' THEN
        SELECT
            COALESCE(jsonb_agg(DISTINCT screen_key) FILTER (WHERE resource_type = 'SCREEN' AND screen_key IS NOT NULL), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT permission_key) FILTER (WHERE resource_type = 'TAB'), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT permission_key) FILTER (WHERE resource_type IN ('FEATURE','CRUD')), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT route_pattern) FILTER (WHERE resource_type IN ('SCREEN','TAB') AND route_pattern IS NOT NULL), '[]'::jsonb)
        INTO v_screens, v_tabs, v_features, v_routes
        FROM public.platform_permissions;
    ELSE
        WITH RECURSIVE ancestors AS (
            SELECT r.id, r.parent_role_id, r.inherit_permissions, 0 AS depth, ARRAY[r.id] AS visited
            FROM public.platform_roles r
            WHERE r.id = v_role.id
            UNION ALL
            SELECT p.id, p.parent_role_id, p.inherit_permissions, a.depth + 1, a.visited || p.id
            FROM public.platform_roles p
            JOIN ancestors a ON p.id = a.parent_role_id
            WHERE COALESCE(a.inherit_permissions, TRUE) = TRUE
              AND COALESCE(p.is_system_owner, FALSE) = FALSE
              AND NOT (p.id = ANY(a.visited))
              AND a.depth < 12
        ),
        inh AS (
            SELECT DISTINCT ON (rp.permission_key)
                rp.permission_key, rp.effect
            FROM ancestors a
            JOIN public.platform_role_permissions rp ON rp.role_id = a.id
            WHERE a.depth > 0 AND rp.effect IN ('allow', 'deny')
            ORDER BY rp.permission_key, (rp.effect = 'deny') DESC, a.depth ASC
        ),
        eff AS (
            SELECT
                c.*,
                CASE
                    WHEN p_use_draft AND d.permission_key IS NOT NULL THEN
                        CASE WHEN d.effect = 'inherit' THEN inh.effect ELSE d.effect END
                    ELSE COALESCE(rp.effect, inh.effect)
                END AS final_effect
            FROM public.platform_permissions c
            LEFT JOIN public.platform_role_permissions rp ON rp.role_id = p_role_id AND rp.permission_key = c.permission_key
            LEFT JOIN public.platform_role_permission_drafts d ON d.role_id = p_role_id AND d.permission_key = c.permission_key
            LEFT JOIN inh ON inh.permission_key = c.permission_key
            WHERE (v_role.partner_id IS NULL OR (c.module_key NOT IN ('vault') AND c.permission_key NOT IN ('platform.infra.feature.control_services', 'platform.security.manage')))
        )
        SELECT
            COALESCE(jsonb_agg(DISTINCT screen_key) FILTER (WHERE final_effect = 'allow' AND resource_type = 'SCREEN' AND screen_key IS NOT NULL), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT permission_key) FILTER (WHERE final_effect = 'allow' AND resource_type = 'TAB'), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT permission_key) FILTER (WHERE final_effect = 'allow'), '[]'::jsonb),
            COALESCE(jsonb_agg(DISTINCT route_pattern) FILTER (WHERE final_effect = 'allow' AND resource_type IN ('SCREEN','TAB') AND route_pattern IS NOT NULL), '[]'::jsonb),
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
$function$;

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
AS $function$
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
        'is_custom', (NOT COALESCE(r.is_system_role, FALSE)),
        'partner_id', r.partner_id,
        'institute_id', r.partner_id,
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
    WHERE (r.partner_id IS NULL OR (p_is_root = TRUE AND p_partner_id IS NULL) OR r.partner_id = p_partner_id)
      AND (NULLIF(TRIM(p_q), '') IS NULL OR r.display_name ILIKE '%' || p_q || '%' OR r.name ILIKE '%' || p_q || '%' OR r.code ILIKE '%' || p_q || '%')
      AND (NULLIF(TRIM(p_role_type), '') IS NULL OR UPPER(p_role_type) = 'ALL' OR UPPER(COALESCE(r.role_type, CASE WHEN r.is_system_role THEN 'SYSTEM' ELSE 'CUSTOM' END)) = UPPER(p_role_type))
      AND (NULLIF(TRIM(p_status), '') IS NULL OR p_status = 'All Status' OR (LOWER(p_status) = 'active' AND r.is_active) OR (LOWER(p_status) = 'inactive' AND NOT r.is_active))
      AND (p_level IS NULL OR p_level <= 0 OR r.hierarchy_level = p_level);

    RETURN v_items;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_upsert(
    p_role_id uuid DEFAULT NULL::uuid,
    p_payload jsonb DEFAULT '{}'::jsonb,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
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
    v_cycle BOOLEAN := FALSE;
    v_eff_partner_id UUID := CASE WHEN p_is_root AND p_partner_id IS NULL THEN NULL ELSE p_partner_id END;
BEGIN
    IF NULLIF(TRIM(COALESCE(p_payload->>'parent_role_id', '')), '') IS NOT NULL THEN
        v_parent_id := (p_payload->>'parent_role_id')::UUID;
        IF v_parent_id = p_role_id THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'A role cannot report to itself');
        END IF;
        IF p_role_id IS NOT NULL THEN
            WITH RECURSIVE tree AS (
                SELECT id, parent_role_id FROM public.platform_roles WHERE id = v_parent_id
                UNION ALL
                SELECT r.id, r.parent_role_id FROM public.platform_roles r
                JOIN tree t ON r.id = t.parent_role_id
            )
            SELECT EXISTS(SELECT 1 FROM tree WHERE id = p_role_id) INTO v_cycle;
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
                RETURN jsonb_build_object('success', FALSE, 'error', 'Partner admins can only edit custom roles owned by their partner organization; clone global templates first');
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
            code = CASE WHEN v_existing.is_system_role THEN v_existing.code ELSE v_raw_code END,
            name = CASE WHEN v_existing.is_system_role THEN v_existing.name ELSE LOWER(REGEXP_REPLACE(v_raw_code, '[^A-Za-z0-9_]+', '_', 'g')) END,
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
              AND (partner_id IS NOT DISTINCT FROM v_eff_partner_id OR partner_id IS NULL)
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

    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'role_id', v_id, 'code', v_raw_code, 'level', v_level, 'parent_role_id', v_parent_id, 'partner_id', v_eff_partner_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_delete(
    p_role_id uuid,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_role RECORD;
    v_users INT;
BEGIN
    SELECT * INTO v_role FROM public.platform_roles WHERE id = p_role_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Role not found');
    END IF;
    IF v_role.is_system_owner OR v_role.is_system_role THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Built-in system roles cannot be deleted');
    END IF;
    IF NOT (p_is_root AND p_partner_id IS NULL) THEN
        IF v_role.partner_id IS NULL OR v_role.partner_id IS DISTINCT FROM p_partner_id THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Access denied: cannot delete role outside your partner organization');
        END IF;
    END IF;
    SELECT COUNT(*)::int INTO v_users FROM public.platform_user_roles WHERE role_id = p_role_id AND is_active = TRUE;
    IF v_users > 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', format('Reassign %s active user(s) before deleting this role', v_users));
    END IF;

    INSERT INTO public.platform_role_change_history (role_id, role_code, actor_id, action, previous_state)
    VALUES (p_role_id, v_role.code, p_actor_id, 'delete_role', jsonb_build_object('code', v_role.code, 'display_name', v_role.display_name));

    DELETE FROM public.platform_role_permission_drafts WHERE role_id = p_role_id;
    DELETE FROM public.platform_role_permissions WHERE role_id = p_role_id;
    DELETE FROM public.platform_roles WHERE id = p_role_id;
    RETURN jsonb_build_object('success', TRUE, 'id', p_role_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_clone_role(
    p_source_role_id uuid,
    p_name text DEFAULT NULL::text,
    p_display_name text DEFAULT NULL::text,
    p_code text DEFAULT NULL::text,
    p_description text DEFAULT NULL::text,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_src RECORD;
    v_new_id UUID;
    v_raw_code TEXT;
    v_disp TEXT;
    v_eff_partner_id UUID := CASE WHEN p_is_root AND p_partner_id IS NULL THEN NULL ELSE p_partner_id END;
BEGIN
    SELECT * INTO v_src FROM public.platform_roles WHERE id = p_source_role_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Source role not found');
    END IF;
    IF NOT (p_is_root AND p_partner_id IS NULL) THEN
        IF v_src.partner_id IS NOT NULL AND v_src.partner_id IS DISTINCT FROM p_partner_id THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Cannot clone a role belonging to another partner');
        END IF;
    END IF;

    v_disp := COALESCE(NULLIF(TRIM(p_display_name), ''), v_src.display_name || ' Copy');
    v_raw_code := UPPER(REGEXP_REPLACE(COALESCE(NULLIF(TRIM(p_code), ''), v_src.code || '_COPY_' || SUBSTR(gen_random_uuid()::TEXT, 1, 4)), '[^A-Za-z0-9_]+', '_', 'g'));

    INSERT INTO public.platform_roles (
        code, name, display_name, description, hierarchy_level, parent_role_id,
        role_type, portal_access, default_scope, inherit_permissions,
        is_system_owner, is_system_role, is_active, partner_id, created_by, updated_by
    ) VALUES (
        v_raw_code, LOWER(v_raw_code), v_disp, COALESCE(p_description, v_src.description),
        v_src.hierarchy_level, v_src.parent_role_id, 'CUSTOM', COALESCE(v_src.portal_access, 'ADMIN'),
        CASE WHEN v_eff_partner_id IS NOT NULL THEN COALESCE(NULLIF(v_src.default_scope, 'PLATFORM'), 'PARTNER') ELSE COALESCE(v_src.default_scope, 'PLATFORM') END,
        COALESCE(v_src.inherit_permissions, TRUE),
        FALSE, FALSE, TRUE, v_eff_partner_id, p_actor_id, p_actor_id
    ) RETURNING id INTO v_new_id;

    INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect, scope_level, granted_by)
    SELECT v_new_id, rp.permission_id, rp.permission_key, rp.effect,
           CASE WHEN v_eff_partner_id IS NOT NULL AND rp.scope_level = 'PLATFORM' THEN 'PARTNER' ELSE rp.scope_level END,
           p_actor_id
    FROM public.platform_role_permissions rp
    JOIN public.platform_permissions p ON p.permission_key = rp.permission_key
    WHERE rp.role_id = p_source_role_id
      AND (v_eff_partner_id IS NULL OR (p.module_key NOT IN ('vault') AND p.permission_key NOT IN ('platform.infra.feature.control_services', 'platform.security.manage')));

    RETURN jsonb_build_object('success', TRUE, 'id', v_new_id, 'code', v_raw_code, 'display_name', v_disp, 'partner_id', v_eff_partner_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_list_user_overrides(
    p_user_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', o.id,
        'user_id', o.user_id,
        'user_name', u.full_name,
        'user_email', u.email,
        'user_role', COALESCE((
            SELECT r.display_name FROM public.platform_user_roles pur
            JOIN public.platform_roles r ON r.id = pur.role_id
            WHERE pur.platform_user_id = u.id AND pur.is_active = TRUE
            ORDER BY r.hierarchy_level ASC LIMIT 1
        ), CASE WHEN u.partner_id IS NOT NULL THEN 'Partner Staff' ELSE 'Platform Staff' END),
        'permission_key', o.permission_key,
        'permission_label', COALESCE(p.label, o.permission_key),
        'effect', o.effect,
        'scope_level', o.scope_level,
        'expires_at', o.expires_at,
        'reason', COALESCE(o.reason, ''),
        'created_at', o.created_at
    ) ORDER BY o.created_at DESC), '[]'::jsonb)
    FROM public.platform_user_permission_overrides o
    JOIN public.platform_users u ON u.id = o.user_id AND u.deleted_at IS NULL
    LEFT JOIN public.platform_permissions p ON p.permission_key = o.permission_key
    WHERE (p_user_id IS NULL OR o.user_id = p_user_id)
      AND (
          (p_is_root = TRUE AND p_partner_id IS NULL)
          OR (
              p_partner_id IS NOT NULL
              AND u.id <> '00000000-0000-0000-0000-000000000001'::uuid
              AND (
                  u.partner_id = p_partner_id
                  OR EXISTS (SELECT 1 FROM public.federated_partner_users fpu WHERE fpu.platform_user_id = u.id AND fpu.partner_id = p_partner_id)
              )
          )
      );
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_upsert_user_override(
    p_user_id uuid,
    p_permission_key text,
    p_effect text DEFAULT 'allow'::text,
    p_scope_level text DEFAULT 'PLATFORM'::text,
    p_expires_at timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_reason text DEFAULT NULL::text,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID;
    v_allowed_user BOOLEAN := FALSE;
BEGIN
    IF NOT (p_is_root AND p_partner_id IS NULL) THEN
        IF p_user_id = '00000000-0000-0000-0000-000000000001'::uuid THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Cannot modify root owner permissions');
        END IF;
        SELECT EXISTS (
            SELECT 1 FROM public.platform_users u
            WHERE u.id = p_user_id AND u.deleted_at IS NULL
              AND p_partner_id IS NOT NULL
              AND (
                  u.partner_id = p_partner_id
                  OR EXISTS (SELECT 1 FROM public.federated_partner_users fpu WHERE fpu.platform_user_id = u.id AND fpu.partner_id = p_partner_id)
              )
        ) INTO v_allowed_user;
        IF NOT v_allowed_user THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Target user is outside your partner organization');
        END IF;
    END IF;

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
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_delete_user_override(
    p_override_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_deleted UUID;
BEGIN
    IF p_is_root AND p_partner_id IS NULL THEN
        DELETE FROM public.platform_user_permission_overrides
        WHERE id = p_override_id
        RETURNING id INTO v_deleted;
    ELSE
        DELETE FROM public.platform_user_permission_overrides o
        USING public.platform_users u
        WHERE o.id = p_override_id
          AND u.id = o.user_id
          AND p_partner_id IS NOT NULL
          AND (
              u.partner_id = p_partner_id
              OR EXISTS (SELECT 1 FROM public.federated_partner_users fpu WHERE fpu.platform_user_id = u.id AND fpu.partner_id = p_partner_id)
          )
        RETURNING o.id INTO v_deleted;
    END IF;

    IF v_deleted IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'User override not found in scope');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_deleted);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_rbac_list_versions(
    p_role_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', v.id,
        'version_num', v.version_num,
        'note', v.note,
        'created_at', v.created_at,
        'published_by_name', u.full_name,
        'permissions_count', jsonb_array_length(v.snapshot)
    ) ORDER BY v.version_num DESC), '[]'::jsonb)
    FROM public.platform_role_versions v
    JOIN public.platform_roles r ON r.id = v.role_id
    LEFT JOIN public.platform_users u ON u.id = v.published_by
    WHERE v.role_id = p_role_id
      AND (r.partner_id IS NULL OR (p_is_root = TRUE AND p_partner_id IS NULL) OR r.partner_id = p_partner_id);
$function$;

-- Also provide SP for Admin ERP override deletion & version listing so no inline SQL is needed
CREATE OR REPLACE FUNCTION public.fn_rbac_delete_user_override(
    p_override_id uuid,
    p_institute_id uuid DEFAULT NULL::uuid,
    p_is_cross boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_deleted UUID;
BEGIN
    IF p_is_cross THEN
        DELETE FROM public.rbac_user_overrides WHERE id = p_override_id RETURNING id INTO v_deleted;
    ELSE
        DELETE FROM public.rbac_user_overrides uo
        USING public.profiles p
        WHERE uo.id = p_override_id
          AND p.id = uo.user_id
          AND p.institute_id = p_institute_id
        RETURNING uo.id INTO v_deleted;
    END IF;
    IF v_deleted IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'User override not found in your institute');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_deleted);
END;
$function$;

-- Ensure fn_rbac_get_effective_permissions treats TAB routes cleanly alongside SCREEN routes
-- and includes 'approvals' & 'website_cms' in built-in module visibility when permitted.
CREATE OR REPLACE FUNCTION public.fn_rbac_list_role_versions(
    p_role_id uuid
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', v.id,
        'version_num', v.version_num,
        'note', v.note,
        'created_at', v.created_at,
        'published_by_name', p.full_name,
        'permissions_count', jsonb_array_length(v.snapshot)
    ) ORDER BY v.version_num DESC), '[]'::jsonb)
    FROM public.rbac_role_versions v
    LEFT JOIN public.profiles p ON p.id = v.published_by
    WHERE v.role_id = p_role_id;
$function$;

-- Update fn_platform_compat_roles_modules to build modules dynamically from expanded platform_permissions
CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_modules()
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', module_key,
        'name', module_name,
        'pillar', pillar,
        'screens', screens,
        'permissions_count', perms_count
    ) ORDER BY min_order), '[]'::jsonb)
    FROM (
        SELECT
            module_key,
            MAX(module_name) AS module_name,
            MAX(pillar) AS pillar,
            MIN(display_order) AS min_order,
            COUNT(*)::int AS perms_count,
            COALESCE(jsonb_agg(DISTINCT route_pattern) FILTER (WHERE route_pattern IS NOT NULL), '[]'::jsonb) AS screens
        FROM public.platform_permissions
        GROUP BY module_key
    ) m;
$function$;

COMMIT;
