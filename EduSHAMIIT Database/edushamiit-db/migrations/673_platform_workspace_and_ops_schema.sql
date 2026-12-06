-- ============================================================================
-- Migration 673: Platform Owner Workspace Schema (Work, Vault, Calendar,
--                Announcements, Messages, AI Chat, Preferences & Extended Lookups)
-- Description:
--   Dedicated multi-tenant-isolated tables for Platform Owner internal
--   operations so School ERP modules remain completely untouched.
-- ============================================================================

BEGIN;

-- 1. Platform User Profile & Theme Preferences
ALTER TABLE public.platform_users
    ADD COLUMN IF NOT EXISTS preferred_theme TEXT NOT NULL DEFAULT 'Light',
    ADD COLUMN IF NOT EXISTS preferred_primary_color TEXT NOT NULL DEFAULT '#10B981',
    ADD COLUMN IF NOT EXISTS bio TEXT,
    ADD COLUMN IF NOT EXISTS avatar_url TEXT,
    ADD COLUMN IF NOT EXISTS timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
    ADD COLUMN IF NOT EXISTS language TEXT NOT NULL DEFAULT 'English (US)';

UPDATE public.platform_users
SET preferred_theme = COALESCE(NULLIF(preferred_theme, ''), 'Light'),
    preferred_primary_color = COALESCE(NULLIF(preferred_primary_color, ''), '#10B981');

-- 2. Platform Work Management
CREATE TABLE IF NOT EXISTS public.platform_work_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    item_code TEXT NOT NULL UNIQUE,
    title TEXT NOT NULL,
    description TEXT,
    item_type TEXT NOT NULL DEFAULT 'task' CHECK (item_type IN ('epic', 'story', 'task', 'bug', 'incident')),
    status TEXT NOT NULL DEFAULT 'todo' CHECK (status IN ('backlog', 'todo', 'in_progress', 'in_review', 'done', 'blocked')),
    priority TEXT NOT NULL DEFAULT 'medium' CHECK (priority IN ('low', 'medium', 'high', 'critical')),
    assignee_id UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    reporter_id UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    target_school_id UUID REFERENCES public.schools(id) ON DELETE SET NULL,
    due_date TIMESTAMPTZ,
    story_points INT NOT NULL DEFAULT 2,
    tags TEXT[] NOT NULL DEFAULT ARRAY[]::text[],
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_plat_work_status ON public.platform_work_items(status, priority, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_plat_work_assignee ON public.platform_work_items(assignee_id);

CREATE TABLE IF NOT EXISTS public.platform_work_comments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    work_item_id UUID NOT NULL REFERENCES public.platform_work_items(id) ON DELETE CASCADE,
    author_id UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    comment TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 3. Platform Vault Secrets & Audited Versions
CREATE TABLE IF NOT EXISTS public.platform_vault_secrets (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    secret_name TEXT NOT NULL UNIQUE,
    secret_path TEXT NOT NULL DEFAULT 'platform/prod',
    secret_type TEXT NOT NULL DEFAULT 'api_key' CHECK (secret_type IN ('api_key', 'database', 'webhook', 'oauth', 'smtp', 'encryption', 'certificate', 'other')),
    environment TEXT NOT NULL DEFAULT 'production' CHECK (environment IN ('production', 'staging', 'development', 'sandbox')),
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'rotating', 'expired', 'revoked')),
    description TEXT,
    encrypted_value BYTEA NOT NULL,
    masked_preview TEXT NOT NULL DEFAULT '••••••••',
    version INT NOT NULL DEFAULT 1,
    rotated_at TIMESTAMPTZ,
    expires_at TIMESTAMPTZ,
    created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_vault_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    secret_id UUID NOT NULL REFERENCES public.platform_vault_secrets(id) ON DELETE CASCADE,
    version INT NOT NULL,
    encrypted_value BYTEA NOT NULL,
    masked_preview TEXT NOT NULL DEFAULT '••••••••',
    change_note TEXT,
    changed_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (secret_id, version)
);

-- 4. Platform Calendar Events
CREATE TABLE IF NOT EXISTS public.platform_calendar_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title TEXT NOT NULL,
    description TEXT,
    event_type TEXT NOT NULL DEFAULT 'operations' CHECK (event_type IN ('operations', 'maintenance', 'onboarding', 'compliance', 'release', 'meeting')),
    status TEXT NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled', 'in_progress', 'completed', 'cancelled')),
    start_at TIMESTAMPTZ NOT NULL,
    end_at TIMESTAMPTZ NOT NULL,
    all_day BOOLEAN NOT NULL DEFAULT FALSE,
    target_school_id UUID REFERENCES public.schools(id) ON DELETE SET NULL,
    location TEXT,
    meeting_url TEXT,
    color_hex TEXT NOT NULL DEFAULT '#10B981',
    organizer_id UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_plat_cal_range ON public.platform_calendar_events(start_at, end_at);

-- 5. Platform Announcements & Broadcasts
CREATE TABLE IF NOT EXISTS public.platform_announcements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    category TEXT NOT NULL DEFAULT 'platform_update',
    priority TEXT NOT NULL DEFAULT 'normal' CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
    status TEXT NOT NULL DEFAULT 'published' CHECK (status IN ('draft', 'scheduled', 'published', 'archived')),
    target_scope TEXT NOT NULL DEFAULT 'all_schools' CHECK (target_scope IN ('all_schools', 'selected_schools', 'internal_staff')),
    target_school_ids UUID[] NOT NULL DEFAULT ARRAY[]::uuid[],
    scheduled_at TIMESTAMPTZ,
    published_at TIMESTAMPTZ DEFAULT NOW(),
    expires_at TIMESTAMPTZ,
    created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 6. Platform Direct Messaging
CREATE TABLE IF NOT EXISTS public.platform_message_threads (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title TEXT,
    is_group BOOLEAN NOT NULL DEFAULT FALSE,
    created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    last_message_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_message_participants (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    thread_id UUID NOT NULL REFERENCES public.platform_message_threads(id) ON DELETE CASCADE,
    platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    last_read_at TIMESTAMPTZ DEFAULT NOW(),
    UNIQUE (thread_id, platform_user_id)
);

CREATE TABLE IF NOT EXISTS public.platform_messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    thread_id UUID NOT NULL REFERENCES public.platform_message_threads(id) ON DELETE CASCADE,
    sender_id UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    content TEXT NOT NULL,
    attachments JSONB NOT NULL DEFAULT '[]'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_plat_msgs_thread ON public.platform_messages(thread_id, created_at ASC);

-- 7. Platform AI Conversations
CREATE TABLE IF NOT EXISTS public.platform_ai_conversations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    title TEXT NOT NULL DEFAULT 'Platform Intelligence Session',
    context_mode TEXT NOT NULL DEFAULT 'saas_ops',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_ai_messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    conversation_id UUID NOT NULL REFERENCES public.platform_ai_conversations(id) ON DELETE CASCADE,
    role TEXT NOT NULL CHECK (role IN ('user', 'assistant')),
    content TEXT NOT NULL,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 8. Seed Lookup Keys & Values for All New Modules + Theme Green Presets
INSERT INTO public.platform_lookup_keys (key_code, key_name, description, is_system)
VALUES
    ('WORK_TYPE', 'Work Item Type', 'Work types for platform engineering and operations', TRUE),
    ('WORK_STATUS', 'Work Item Status', 'Workflow statuses for platform work items', TRUE),
    ('WORK_PRIORITY', 'Work Item Priority', 'Priority levels for platform tasks', TRUE),
    ('CALENDAR_EVENT_TYPE', 'Platform Calendar Event Type', 'Categories for SaaS operations calendar', TRUE),
    ('ANNOUNCEMENT_CATEGORY', 'Announcement Category', 'Categories for platform announcements', TRUE),
    ('ANNOUNCEMENT_PRIORITY', 'Announcement Priority', 'Urgency levels for platform announcements', TRUE),
    ('VAULT_SECRET_TYPE', 'Vault Secret Type', 'Classifications for platform vault secrets', TRUE),
    ('VAULT_ENVIRONMENT', 'Vault Environment', 'Deployment environment scopes for vault secrets', TRUE),
    ('API_CATEGORY', 'API Gateway Category', 'Logical API domain groupings', TRUE),
    ('THEME_COLOR_PRESET', 'Platform Theme Accent Colors', 'Primary accent color presets for profile appearance', TRUE)
ON CONFLICT (key_code) DO UPDATE SET key_name = EXCLUDED.key_name, description = EXCLUDED.description;

WITH k AS (SELECT id, key_code FROM public.platform_lookup_keys)
INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order, metadata)
SELECT k.id, v.vc, v.vn, v.so, v.meta::jsonb
FROM k
JOIN (VALUES
    ('WORK_TYPE', 'task', 'Task', 1, '{}'),
    ('WORK_TYPE', 'epic', 'Epic', 2, '{}'),
    ('WORK_TYPE', 'story', 'Story', 3, '{}'),
    ('WORK_TYPE', 'bug', 'Bug', 4, '{}'),
    ('WORK_TYPE', 'incident', 'Incident', 5, '{}'),
    ('WORK_STATUS', 'backlog', 'Backlog', 1, '{}'),
    ('WORK_STATUS', 'todo', 'To Do', 2, '{}'),
    ('WORK_STATUS', 'in_progress', 'In Progress', 3, '{}'),
    ('WORK_STATUS', 'in_review', 'In Review', 4, '{}'),
    ('WORK_STATUS', 'done', 'Done', 5, '{}'),
    ('WORK_STATUS', 'blocked', 'Blocked', 6, '{}'),
    ('WORK_PRIORITY', 'low', 'Low', 1, '{}'),
    ('WORK_PRIORITY', 'medium', 'Medium', 2, '{}'),
    ('WORK_PRIORITY', 'high', 'High', 3, '{}'),
    ('WORK_PRIORITY', 'critical', 'Critical', 4, '{}'),
    ('CALENDAR_EVENT_TYPE', 'operations', 'Operations', 1, '{}'),
    ('CALENDAR_EVENT_TYPE', 'maintenance', 'Maintenance Window', 2, '{}'),
    ('CALENDAR_EVENT_TYPE', 'onboarding', 'School Onboarding', 3, '{}'),
    ('CALENDAR_EVENT_TYPE', 'compliance', 'DPDP / Compliance Audit', 4, '{}'),
    ('CALENDAR_EVENT_TYPE', 'release', 'Platform Release', 5, '{}'),
    ('CALENDAR_EVENT_TYPE', 'meeting', 'Executive Review', 6, '{}'),
    ('ANNOUNCEMENT_CATEGORY', 'platform_update', 'Platform Update', 1, '{}'),
    ('ANNOUNCEMENT_CATEGORY', 'maintenance', 'Scheduled Maintenance', 2, '{}'),
    ('ANNOUNCEMENT_CATEGORY', 'security_advisory', 'Security Advisory', 3, '{}'),
    ('ANNOUNCEMENT_CATEGORY', 'billing_notice', 'Billing & Invoicing', 4, '{}'),
    ('ANNOUNCEMENT_PRIORITY', 'low', 'Low', 1, '{}'),
    ('ANNOUNCEMENT_PRIORITY', 'normal', 'Normal', 2, '{}'),
    ('ANNOUNCEMENT_PRIORITY', 'high', 'High', 3, '{}'),
    ('ANNOUNCEMENT_PRIORITY', 'urgent', 'Urgent', 4, '{}'),
    ('VAULT_SECRET_TYPE', 'api_key', 'API Key', 1, '{}'),
    ('VAULT_SECRET_TYPE', 'database', 'Database Credential', 2, '{}'),
    ('VAULT_SECRET_TYPE', 'webhook', 'Webhook Secret', 3, '{}'),
    ('VAULT_SECRET_TYPE', 'oauth', 'OAuth / SSO Secret', 4, '{}'),
    ('VAULT_SECRET_TYPE', 'smtp', 'SMTP Credential', 5, '{}'),
    ('VAULT_SECRET_TYPE', 'encryption', 'Encryption Key', 6, '{}'),
    ('VAULT_ENVIRONMENT', 'production', 'Production', 1, '{}'),
    ('VAULT_ENVIRONMENT', 'staging', 'Staging', 2, '{}'),
    ('VAULT_ENVIRONMENT', 'development', 'Development', 3, '{}'),
    ('VAULT_ENVIRONMENT', 'sandbox', 'Sandbox', 4, '{}'),
    ('API_CATEGORY', 'Platform', 'Platform Admin', 1, '{}'),
    ('API_CATEGORY', 'Authentication', 'Authentication', 2, '{}'),
    ('API_CATEGORY', 'Academic', 'Academic & ERP', 3, '{}'),
    ('API_CATEGORY', 'Finance', 'Billing & Finance', 4, '{}'),
    ('API_CATEGORY', 'Communication', 'Communication', 5, '{}'),
    ('API_CATEGORY', 'Others', 'Other Endpoints', 6, '{}'),
    ('THEME_COLOR_PRESET', '#10B981', 'Emerald Green (Default)', 1, '{"is_default": true}'),
    ('THEME_COLOR_PRESET', '#059669', 'Forest Green', 2, '{}'),
    ('THEME_COLOR_PRESET', '#0EA5E9', 'Sky Blue', 3, '{}'),
    ('THEME_COLOR_PRESET', '#3B82F6', 'Royal Blue', 4, '{}'),
    ('THEME_COLOR_PRESET', '#6366F1', 'Indigo', 5, '{}'),
    ('THEME_COLOR_PRESET', '#F59E0B', 'Amber Gold', 6, '{}')
) AS v(kc, vc, vn, so, meta) ON k.key_code = v.kc
ON CONFLICT (lookup_key_id, value_code) DO UPDATE SET
    value_name = EXCLUDED.value_name,
    sort_order = EXCLUDED.sort_order,
    metadata = EXCLUDED.metadata;

-- 9. Strict Service-Role RLS Policies on New Platform Tables
DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY[
        'platform_work_items',
        'platform_work_comments',
        'platform_vault_secrets',
        'platform_vault_versions',
        'platform_calendar_events',
        'platform_announcements',
        'platform_message_threads',
        'platform_message_participants',
        'platform_messages',
        'platform_ai_conversations',
        'platform_ai_messages'
    ]
    LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', 'sr_only_' || tbl, tbl);
        EXECUTE format(
            'CREATE POLICY %I ON public.%I FOR ALL USING (auth.role() = ''service_role'') WITH CHECK (auth.role() = ''service_role'')',
            'sr_only_' || tbl, tbl
        );
    END LOOP;
END $$;

COMMIT;
