-- ============================================================================
-- Migration 675: Platform Compat Schemas & Stored Procedures for 1:1 UI Parity
-- ============================================================================
-- Extends isolated `platform_*` tables and adds PostgreSQL `fn_platform_compat_*`
-- stored procedures so the Platform Owner Console can reuse the exact rich UI
-- screens (AI Chat, Work Management, Calendar, Messages, My Profile, Lookups,
-- Announcements, Vault Secrets, Infra Monitor, API Gateway, Schools Directory)
-- backed strictly by Platform Identity & isolated `platform_*` tables.
-- ============================================================================

BEGIN;

-- 1. Extend platform_users with rich ProfileScreen fields + platform_user_documents
ALTER TABLE public.platform_users
    ADD COLUMN IF NOT EXISTS date_of_birth TEXT DEFAULT '01/01/1990',
    ADD COLUMN IF NOT EXISTS gender TEXT DEFAULT 'Prefer not to say',
    ADD COLUMN IF NOT EXISTS blood_group TEXT DEFAULT 'O+',
    ADD COLUMN IF NOT EXISTS nationality TEXT DEFAULT 'Indian',
    ADD COLUMN IF NOT EXISTS religion TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS category TEXT DEFAULT 'General',
    ADD COLUMN IF NOT EXISTS address TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS address_line1 TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS address_line2 TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS city TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS state TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS pincode TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS country TEXT DEFAULT 'India',
    ADD COLUMN IF NOT EXISTS alternative_email TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS alternative_phone TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS emergency_contact_name TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS emergency_contact_relation TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS emergency_contact_phone TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS email_notifications BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS sms_alerts BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS push_notifications BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS weekly_reports BOOLEAN DEFAULT TRUE;

CREATE TABLE IF NOT EXISTS public.platform_user_documents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    document_type TEXT NOT NULL DEFAULT 'Identity',
    file_name TEXT NOT NULL,
    file_url TEXT NOT NULL,
    verification_status TEXT NOT NULL DEFAULT 'Verified',
    rejection_reason TEXT,
    file_size BIGINT DEFAULT 0,
    mime_type TEXT DEFAULT 'application/pdf',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. Platform Lookup Keys & Values enhancements for 2-Panel LookupManagementScreen
ALTER TABLE public.platform_lookup_keys
    ADD COLUMN IF NOT EXISTS key_type TEXT NOT NULL DEFAULT 'CUSTOM',
    ADD COLUMN IF NOT EXISTS icon TEXT NOT NULL DEFAULT 'folder_outlined',
    ADD COLUMN IF NOT EXISTS version INT NOT NULL DEFAULT 1,
    ADD COLUMN IF NOT EXISTS created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

UPDATE public.platform_lookup_keys
SET key_type = CASE WHEN COALESCE(is_system, FALSE) THEN 'SYSTEM' ELSE 'CUSTOM' END
WHERE key_type IS DISTINCT FROM CASE WHEN COALESCE(is_system, FALSE) THEN 'SYSTEM' ELSE 'CUSTOM' END;

ALTER TABLE public.platform_lookup_values
    ADD COLUMN IF NOT EXISTS created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Seed WORK_BOARD & WORK_CATEGORY keys if missing for WorkManagementScreen boards dropdown
INSERT INTO public.platform_lookup_keys (key_code, key_name, description, is_system, key_type, status)
VALUES
    ('WORK_BOARD', 'Platform Work Boards', 'Kanban & Sprint boards in Platform Work Management', TRUE, 'SYSTEM', 'ACTIVE'),
    ('WORK_CATEGORY', 'Platform Work Categories', 'Engineering & SaaS operations work categories', TRUE, 'SYSTEM', 'ACTIVE')
ON CONFLICT (key_code) DO NOTHING;

DO $$
DECLARE v_board_id UUID; v_cat_id UUID;
BEGIN
    SELECT id INTO v_board_id FROM public.platform_lookup_keys WHERE key_code = 'WORK_BOARD';
    IF v_board_id IS NOT NULL THEN
        INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order, status)
        VALUES
            (v_board_id, 'PLATFORM_ENG', 'Platform Engineering', 1, 'ACTIVE'),
            (v_board_id, 'TENANT_OPS', 'Tenant Operations', 2, 'ACTIVE'),
            (v_board_id, 'SECURITY_COMPLIANCE', 'Security & Audits', 3, 'ACTIVE')
        ON CONFLICT (lookup_key_id, value_code) DO NOTHING;
    END IF;
    SELECT id INTO v_cat_id FROM public.platform_lookup_keys WHERE key_code = 'WORK_CATEGORY';
    IF v_cat_id IS NOT NULL THEN
        INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order, status)
        VALUES
            (v_cat_id, 'Infrastructure', 'Infrastructure', 1, 'ACTIVE'),
            (v_cat_id, 'Onboarding', 'School Onboarding', 2, 'ACTIVE'),
            (v_cat_id, 'Billing', 'Billing & Subscriptions', 3, 'ACTIVE'),
            (v_cat_id, 'Compliance', 'Compliance & DPDP', 4, 'ACTIVE')
        ON CONFLICT (lookup_key_id, value_code) DO NOTHING;
    END IF;
END $$;

-- 3. Platform Work Management full Enterprise tables
CREATE TABLE IF NOT EXISTS public.platform_work_boards (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL,
    code TEXT NOT NULL UNIQUE,
    description TEXT DEFAULT '',
    board_type TEXT NOT NULL DEFAULT 'KANBAN',
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.platform_work_boards (name, code, description, board_type)
VALUES
    ('Platform Engineering', 'PLATFORM_ENG', 'Core SaaS infrastructure, APIs, & releases', 'KANBAN'),
    ('Tenant Operations', 'TENANT_OPS', 'School onboarding, billing & support escalations', 'KANBAN'),
    ('Security & Audits', 'SECURITY_COMPLIANCE', 'DPDP audits, backups & access reviews', 'KANBAN')
ON CONFLICT (code) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.platform_work_teams (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL UNIQUE,
    description TEXT DEFAULT '',
    team_type TEXT DEFAULT 'PLATFORM_STAFF',
    lead_id UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.platform_work_teams (name, description, team_type)
VALUES ('Core Platform Ops', 'Platform Owner, SRE, Security & Tenant Success team', 'PLATFORM_STAFF')
ON CONFLICT (name) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.platform_work_team_members (
    team_id UUID NOT NULL REFERENCES public.platform_work_teams(id) ON DELETE CASCADE,
    platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    role TEXT NOT NULL DEFAULT 'Member',
    PRIMARY KEY (team_id, platform_user_id)
);

CREATE TABLE IF NOT EXISTS public.platform_work_sprints (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    board_id UUID REFERENCES public.platform_work_boards(id) ON DELETE SET NULL,
    name TEXT NOT NULL,
    goal TEXT DEFAULT '',
    status TEXT NOT NULL DEFAULT 'ACTIVE', -- PLANNING, ACTIVE, COMPLETED, CANCELLED
    start_date DATE NOT NULL DEFAULT CURRENT_DATE,
    end_date DATE NOT NULL DEFAULT (CURRENT_DATE + 14),
    capacity_points INT DEFAULT 40,
    created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.platform_work_sprints (name, goal, status, start_date, end_date)
SELECT 'Platform Sprint 1', 'Deliver SaaS control plane & zero-trust tenant isolation', 'ACTIVE', CURRENT_DATE - 3, CURRENT_DATE + 11
WHERE NOT EXISTS (SELECT 1 FROM public.platform_work_sprints);

ALTER TABLE public.platform_work_items
    ADD COLUMN IF NOT EXISTS board_id UUID REFERENCES public.platform_work_boards(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS sprint_id UUID REFERENCES public.platform_work_sprints(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS team_id UUID REFERENCES public.platform_work_teams(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS parent_id UUID REFERENCES public.platform_work_items(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS category TEXT DEFAULT 'Infrastructure',
    ADD COLUMN IF NOT EXISTS severity TEXT DEFAULT 'Medium',
    ADD COLUMN IF NOT EXISTS reason TEXT,
    ADD COLUMN IF NOT EXISTS progress_percentage INT NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS rank DOUBLE PRECISION NOT NULL DEFAULT 1000.0,
    ADD COLUMN IF NOT EXISTS estimated_hours DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    ADD COLUMN IF NOT EXISTS remaining_hours DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    ADD COLUMN IF NOT EXISTS actual_hours DOUBLE PRECISION NOT NULL DEFAULT 0.0,
    ADD COLUMN IF NOT EXISTS start_date TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

CREATE TABLE IF NOT EXISTS public.platform_work_checklists (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    work_item_id UUID NOT NULL REFERENCES public.platform_work_items(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    is_completed BOOLEAN NOT NULL DEFAULT FALSE,
    sort_order INT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 4. Platform Calendars & Schedule Compatibility tables
CREATE TABLE IF NOT EXISTS public.platform_calendars (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL,
    description TEXT,
    color TEXT NOT NULL DEFAULT '#10B981',
    type TEXT NOT NULL DEFAULT 'operations',
    is_system BOOLEAN NOT NULL DEFAULT FALSE,
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    is_archived BOOLEAN NOT NULL DEFAULT FALSE,
    owner_id UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    visibility TEXT NOT NULL DEFAULT 'shared',
    deleted_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.platform_calendars (name, description, color, type, is_system, is_default)
SELECT 'Platform Operations', 'Core SaaS operations, releases & reviews', '#10B981', 'operations', TRUE, TRUE
WHERE NOT EXISTS (SELECT 1 FROM public.platform_calendars WHERE name = 'Platform Operations');

INSERT INTO public.platform_calendars (name, description, color, type, is_system, is_default)
SELECT 'Maintenance & Releases', 'Planned downtime & database migrations', '#F59E0B', 'maintenance', TRUE, FALSE
WHERE NOT EXISTS (SELECT 1 FROM public.platform_calendars WHERE name = 'Maintenance & Releases');

INSERT INTO public.platform_calendars (name, description, color, type, is_system, is_default)
SELECT 'Tenant Onboarding Calls', 'School go-live sessions & training', '#0284C7', 'school_onboarding', FALSE, FALSE
WHERE NOT EXISTS (SELECT 1 FROM public.platform_calendars WHERE name = 'Tenant Onboarding Calls');

ALTER TABLE public.platform_calendar_events
    ADD COLUMN IF NOT EXISTS calendar_id UUID REFERENCES public.platform_calendars(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS category TEXT DEFAULT 'Operations',
    ADD COLUMN IF NOT EXISTS priority TEXT DEFAULT 'normal',
    ADD COLUMN IF NOT EXISTS visibility TEXT DEFAULT 'shared',
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

CREATE TABLE IF NOT EXISTS public.platform_calendar_comments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_id UUID NOT NULL REFERENCES public.platform_calendar_events(id) ON DELETE CASCADE,
    author_id UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    author_name TEXT DEFAULT 'Platform Admin',
    comment TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 5. Platform AI Chat & Messaging compatibility columns
ALTER TABLE public.platform_ai_conversations
    ADD COLUMN IF NOT EXISTS is_pinned BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS is_archived BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS last_message TEXT DEFAULT '';

ALTER TABLE public.platform_ai_messages
    ADD COLUMN IF NOT EXISTS feedback_rating INT NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS scratchpad_steps JSONB NOT NULL DEFAULT '[]'::jsonb;

ALTER TABLE public.platform_message_threads
    ADD COLUMN IF NOT EXISTS description TEXT DEFAULT '',
    ADD COLUMN IF NOT EXISTS avatar_url TEXT;

ALTER TABLE public.platform_messages
    ADD COLUMN IF NOT EXISTS message_type TEXT NOT NULL DEFAULT 'text',
    ADD COLUMN IF NOT EXISTS attachment_url TEXT,
    ADD COLUMN IF NOT EXISTS file_name TEXT,
    ADD COLUMN IF NOT EXISTS file_size INT,
    ADD COLUMN IF NOT EXISTS reply_to_id UUID,
    ADD COLUMN IF NOT EXISTS reactions JSONB NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS is_pinned BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Enable RLS on all new tables
ALTER TABLE public.platform_user_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_work_boards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_work_teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_work_team_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_work_sprints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_work_checklists ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_calendars ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_calendar_comments ENABLE ROW LEVEL SECURITY;

DO $$
DECLARE t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY[
        'platform_user_documents',
        'platform_work_boards',
        'platform_work_teams',
        'platform_work_team_members',
        'platform_work_sprints',
        'platform_work_checklists',
        'platform_calendars',
        'platform_calendar_comments'
    ]
    LOOP
        EXECUTE format('DROP POLICY IF EXISTS service_role_all_%I ON public.%I', t, t);
        EXECUTE format('CREATE POLICY service_role_all_%I ON public.%I FOR ALL TO service_role USING (true) WITH CHECK (true)', t, t);
    END LOOP;
END $$;

-- ============================================================================
-- STORED PROCEDURES FOR 1:1 COMPATIBILITY ROUTERS
-- ============================================================================

-- A. MY PROFILE & PREFERENCES
CREATE OR REPLACE FUNCTION public.fn_platform_compat_my_profile(p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_user RECORD;
    v_sessions JSONB;
    v_logs JSONB;
    v_docs JSONB;
    v_profile JSONB;
BEGIN
    SELECT * INTO v_user FROM public.platform_users WHERE id = p_user_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'User not found'); END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', s.id,
        'device_name', COALESCE(s.device_name, 'Web Browser'),
        'browser_name', COALESCE(s.browser_name, 'Chrome'),
        'ip_address', COALESCE(s.ip_address, '127.0.0.1'),
        'is_current', TRUE,
        'last_active_at', COALESCE(s.last_seen_at, s.created_at),
        'created_at', s.created_at
    ) ORDER BY s.created_at DESC), '[]'::jsonb)
    INTO v_sessions
    FROM public.platform_admin_sessions s
    WHERE s.platform_user_id = p_user_id AND s.revoked_at IS NULL AND s.expires_at > NOW();

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', l.id,
        'action', l.action,
        'resource', l.resource,
        'status', l.status,
        'ip_address', l.ip_address,
        'created_at', l.created_at
    ) ORDER BY l.created_at DESC), '[]'::jsonb)
    INTO v_logs
    FROM (SELECT * FROM public.platform_audit_logs WHERE actor_id = p_user_id ORDER BY created_at DESC LIMIT 20) l;

    SELECT COALESCE(jsonb_agg(row_to_json(d) ORDER BY d.created_at DESC), '[]'::jsonb)
    INTO v_docs
    FROM public.platform_user_documents d WHERE d.platform_user_id = p_user_id;

    v_profile := jsonb_build_object(
        'id', v_user.id,
        'email', v_user.email,
        'full_name', v_user.full_name,
        'phone', COALESCE(v_user.phone, ''),
        'avatar_url', v_user.avatar_url,
        'role', 'platform_owner',
        'department', COALESCE(v_user.department, 'Platform Administration'),
        'designation', COALESCE(v_user.designation, 'Platform Owner'),
        'bio', COALESCE(v_user.bio, ''),
        'date_of_birth', COALESCE(v_user.date_of_birth, '01/01/1990'),
        'gender', COALESCE(v_user.gender, 'Prefer not to say'),
        'blood_group', COALESCE(v_user.blood_group, 'O+'),
        'nationality', COALESCE(v_user.nationality, 'Indian'),
        'religion', COALESCE(v_user.religion, ''),
        'category', COALESCE(v_user.category, 'General'),
        'preferred_language', COALESCE(v_user.language, 'English (US)'),
        'timezone', COALESCE(v_user.timezone, '(GMT +05:30) Asia/Kolkata'),
        'preferred_theme', COALESCE(v_user.preferred_theme, 'Light'),
        'preferred_primary_color', COALESCE(v_user.preferred_primary_color, '#10B981'),
        'address', COALESCE(v_user.address, ''),
        'address_line1', COALESCE(v_user.address_line1, v_user.address, ''),
        'address_line2', COALESCE(v_user.address_line2, ''),
        'city', COALESCE(v_user.city, ''),
        'state', COALESCE(v_user.state, ''),
        'pincode', COALESCE(v_user.pincode, ''),
        'country', COALESCE(v_user.country, 'India'),
        'alternative_email', COALESCE(v_user.alternative_email, ''),
        'alternative_phone', COALESCE(v_user.alternative_phone, ''),
        'emergency_contact_name', COALESCE(v_user.emergency_contact_name, ''),
        'emergency_contact_relation', COALESCE(v_user.emergency_contact_relation, ''),
        'emergency_contact_phone', COALESCE(v_user.emergency_contact_phone, ''),
        'email_notifications', COALESCE(v_user.email_notifications, TRUE),
        'sms_alerts', COALESCE(v_user.sms_alerts, FALSE),
        'push_notifications', COALESCE(v_user.push_notifications, TRUE),
        'weekly_reports', COALESCE(v_user.weekly_reports, TRUE),
        'two_factor_enabled', COALESCE(v_user.mfa_enabled, FALSE),
        'has_2fa_secret', (v_user.mfa_secret_enc IS NOT NULL),
        'documents', v_docs
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'profile', v_profile,
        'sessions', v_sessions,
        'audit_logs', v_logs
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_update_my_profile(p_user_id UUID, p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.platform_users SET
        full_name = COALESCE(NULLIF(p_payload->>'full_name', ''), full_name),
        phone = COALESCE(p_payload->>'phone', phone),
        avatar_url = COALESCE(NULLIF(p_payload->>'avatar_url', ''), avatar_url),
        bio = COALESCE(p_payload->>'bio', bio),
        date_of_birth = COALESCE(p_payload->>'date_of_birth', date_of_birth),
        gender = COALESCE(p_payload->>'gender', gender),
        blood_group = COALESCE(p_payload->>'blood_group', blood_group),
        nationality = COALESCE(p_payload->>'nationality', nationality),
        religion = COALESCE(p_payload->>'religion', religion),
        category = COALESCE(p_payload->>'category', category),
        language = COALESCE(COALESCE(p_payload->>'preferred_language', p_payload->>'language'), language),
        timezone = COALESCE(p_payload->>'timezone', timezone),
        preferred_theme = COALESCE(NULLIF(p_payload->>'preferred_theme', ''), preferred_theme),
        preferred_primary_color = COALESCE(NULLIF(p_payload->>'preferred_primary_color', ''), preferred_primary_color),
        address = COALESCE(p_payload->>'address', address),
        address_line1 = COALESCE(p_payload->>'address_line1', address_line1),
        address_line2 = COALESCE(p_payload->>'address_line2', address_line2),
        city = COALESCE(p_payload->>'city', city),
        state = COALESCE(p_payload->>'state', state),
        pincode = COALESCE(p_payload->>'pincode', pincode),
        country = COALESCE(p_payload->>'country', country),
        alternative_email = COALESCE(p_payload->>'alternative_email', alternative_email),
        alternative_phone = COALESCE(p_payload->>'alternative_phone', alternative_phone),
        emergency_contact_name = COALESCE(p_payload->>'emergency_contact_name', emergency_contact_name),
        emergency_contact_relation = COALESCE(p_payload->>'emergency_contact_relation', emergency_contact_relation),
        emergency_contact_phone = COALESCE(p_payload->>'emergency_contact_phone', emergency_contact_phone),
        email_notifications = COALESCE((p_payload->>'email_notifications')::BOOLEAN, email_notifications),
        sms_alerts = COALESCE((p_payload->>'sms_alerts')::BOOLEAN, sms_alerts),
        push_notifications = COALESCE((p_payload->>'push_notifications')::BOOLEAN, push_notifications),
        weekly_reports = COALESCE((p_payload->>'weekly_reports')::BOOLEAN, weekly_reports),
        updated_at = NOW()
    WHERE id = p_user_id;

    RETURN public.fn_platform_compat_my_profile(p_user_id);
END;
$$;

-- B. COMPAT LOOKUP MANAGEMENT SPs (exact LookupManagementScreen JSON)
CREATE OR REPLACE FUNCTION public.fn_platform_compat_get_lookup_keys(
    p_user_id UUID,
    p_tab TEXT DEFAULT 'all',
    p_search TEXT DEFAULT '',
    p_status TEXT DEFAULT '',
    p_created_by TEXT DEFAULT 'all',
    p_key_type TEXT DEFAULT '',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_order TEXT DEFAULT 'DESC'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_total INT := 0;
    v_items JSONB;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_lookup_keys k
    WHERE k.deleted_at IS NULL
      AND (NULLIF(TRIM(p_search), '') IS NULL OR k.key_name ILIKE '%' || p_search || '%' OR k.key_code ILIKE '%' || p_search || '%' OR COALESCE(k.description,'') ILIKE '%' || p_search || '%')
      AND (NULLIF(TRIM(p_status), '') IS NULL OR UPPER(k.status) = UPPER(p_status))
      AND (NULLIF(TRIM(p_key_type), '') IS NULL OR UPPER(k.key_type) = UPPER(p_key_type))
      AND (
          LOWER(COALESCE(p_tab, 'all')) = 'all'
          OR (LOWER(p_tab) = 'active' AND UPPER(k.status) = 'ACTIVE')
          OR (LOWER(p_tab) = 'inactive' AND UPPER(k.status) = 'INACTIVE')
          OR (LOWER(p_tab) = 'system' AND UPPER(k.key_type) = 'SYSTEM')
          OR (LOWER(p_tab) = 'custom' AND UPPER(k.key_type) = 'CUSTOM')
      )
      AND (
          LOWER(COALESCE(p_created_by, 'all')) = 'all'
          OR (LOWER(p_created_by) = 'my_keys' AND k.created_by = p_user_id)
          OR (LOWER(p_created_by) = 'system' AND UPPER(k.key_type) = 'SYSTEM')
      );

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT
            k.id,
            '' AS school_id,
            k.key_name,
            k.key_code,
            COALESCE(k.description, '') AS description,
            k.key_type,
            k.icon,
            k.status,
            k.version,
            COALESCE(k.created_by::text, '') AS created_by,
            COALESCE(pu.full_name, 'Platform System') AS creator_name,
            (k.created_by IS NULL OR k.created_by = p_user_id) AS is_owner,
            (SELECT COUNT(*) FROM public.platform_lookup_values v WHERE v.lookup_key_id = k.id AND v.deleted_at IS NULL) AS total_values_count,
            (SELECT COUNT(*) FROM public.platform_lookup_values v WHERE v.lookup_key_id = k.id AND v.deleted_at IS NULL AND UPPER(v.status) = 'ACTIVE') AS active_values_count,
            (SELECT COUNT(*) FROM public.platform_lookup_values v WHERE v.lookup_key_id = k.id AND v.deleted_at IS NULL AND UPPER(v.status) <> 'ACTIVE') AS inactive_values_count,
            k.created_at,
            k.updated_at,
            jsonb_build_object('total_records', 0, 'modules_count', 1, 'modules_summary', 'Platform Console', 'breakdown', '[]'::jsonb) AS usage
        FROM public.platform_lookup_keys k
        LEFT JOIN public.platform_users pu ON pu.id = k.created_by
        WHERE k.deleted_at IS NULL
          AND (NULLIF(TRIM(p_search), '') IS NULL OR k.key_name ILIKE '%' || p_search || '%' OR k.key_code ILIKE '%' || p_search || '%' OR COALESCE(k.description,'') ILIKE '%' || p_search || '%')
          AND (NULLIF(TRIM(p_status), '') IS NULL OR UPPER(k.status) = UPPER(p_status))
          AND (NULLIF(TRIM(p_key_type), '') IS NULL OR UPPER(k.key_type) = UPPER(p_key_type))
          AND (
              LOWER(COALESCE(p_tab, 'all')) = 'all'
              OR (LOWER(p_tab) = 'active' AND UPPER(k.status) = 'ACTIVE')
              OR (LOWER(p_tab) = 'inactive' AND UPPER(k.status) = 'INACTIVE')
              OR (LOWER(p_tab) = 'system' AND UPPER(k.key_type) = 'SYSTEM')
              OR (LOWER(p_tab) = 'custom' AND UPPER(k.key_type) = 'CUSTOM')
          )
          AND (
              LOWER(COALESCE(p_created_by, 'all')) = 'all'
              OR (LOWER(p_created_by) = 'my_keys' AND k.created_by = p_user_id)
              OR (LOWER(p_created_by) = 'system' AND UPPER(k.key_type) = 'SYSTEM')
          )
        ORDER BY
            CASE WHEN LOWER(p_sort_order) = 'asc' AND p_sort_by = 'key_name' THEN k.key_name END ASC,
            CASE WHEN LOWER(p_sort_order) <> 'asc' AND p_sort_by = 'key_name' THEN k.key_name END DESC,
            k.created_at DESC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    RETURN jsonb_build_object(
        'success', TRUE,
        'page', p_page,
        'page_size', p_page_size,
        'total_records', v_total,
        'total_pages', GREATEST(CEIL(v_total::numeric / GREATEST(p_page_size, 1))::int, 1),
        'data', v_items
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_get_lookup_detail(p_lookup_id UUID, p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_k RECORD;
    v_tot INT := 0;
    v_act INT := 0;
BEGIN
    SELECT k.*, COALESCE(pu.full_name, 'Platform System') AS creator_name
    INTO v_k
    FROM public.platform_lookup_keys k
    LEFT JOIN public.platform_users pu ON pu.id = k.created_by
    WHERE k.id = p_lookup_id AND k.deleted_at IS NULL;

    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Lookup key not found'); END IF;

    SELECT COUNT(*), COUNT(*) FILTER (WHERE UPPER(status) = 'ACTIVE')
    INTO v_tot, v_act
    FROM public.platform_lookup_values WHERE lookup_key_id = p_lookup_id AND deleted_at IS NULL;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'id', v_k.id,
            'school_id', '',
            'key_name', v_k.key_name,
            'key_code', v_k.key_code,
            'description', COALESCE(v_k.description, ''),
            'key_type', v_k.key_type,
            'icon', v_k.icon,
            'status', v_k.status,
            'version', v_k.version,
            'created_by', COALESCE(v_k.created_by::text, ''),
            'creator_name', v_k.creator_name,
            'is_owner', TRUE,
            'total_values_count', v_tot,
            'active_values_count', v_act,
            'inactive_values_count', v_tot - v_act,
            'created_at', v_k.created_at,
            'updated_at', v_k.updated_at,
            'stats', jsonb_build_object(
                'total_values', v_tot,
                'active_values', v_act,
                'inactive_values', v_tot - v_act,
                'used_in_module', 'Platform Console',
                'modules_count', 1,
                'total_records', 0,
                'key_type', v_k.key_type
            ),
            'usage', jsonb_build_object('total_records', 0, 'modules_count', 1, 'modules_summary', 'Platform Console', 'breakdown', '[]'::jsonb)
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_get_lookup_values(p_lookup_id UUID, p_search TEXT DEFAULT '', p_status TEXT DEFAULT '')
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', v.id,
        'lookup_key_id', v.lookup_key_id,
        'value_name', v.value_name,
        'value_code', v.value_code,
        'description', COALESCE(v.description, ''),
        'status', v.status,
        'sort_order', v.sort_order,
        'created_by', COALESCE(v.created_by::text, ''),
        'creator_name', COALESCE(pu.full_name, 'Platform System'),
        'created_at', v.created_at,
        'updated_at', COALESCE(v.updated_at, v.created_at),
        'usage', jsonb_build_object('total_records', 0, 'modules_count', 1, 'modules_summary', 'Platform', 'breakdown', '[]'::jsonb)
    ) ORDER BY v.sort_order ASC, v.value_name ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_lookup_values v
    LEFT JOIN public.platform_users pu ON pu.id = v.created_by
    WHERE v.lookup_key_id = p_lookup_id
      AND v.deleted_at IS NULL
      AND (NULLIF(TRIM(p_search), '') IS NULL OR v.value_name ILIKE '%' || p_search || '%' OR v.value_code ILIKE '%' || p_search || '%')
      AND (NULLIF(TRIM(p_status), '') IS NULL OR UPPER(v.status) = UPPER(p_status));

    RETURN jsonb_build_object('success', TRUE, 'data', v_items);
END;
$$;

-- C. VAULT COMPAT SPs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_vault_list()
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', v.id,
        'name', v.secret_name,
        'secret_name', v.secret_name,
        'description', COALESCE(v.description, ''),
        'secret_path', v.secret_path,
        'secret_type', v.secret_type,
        'environment', v.environment,
        'status', v.status,
        'masked_value', COALESCE(v.masked_preview, '••••••••'),
        'current_version', COALESCE(v.version, 1),
        'scope', 'global',
        'last_rotated_at', COALESCE(v.rotated_at, v.updated_at),
        'created_at', v.created_at,
        'updated_at', v.updated_at,
        'created_by_name', COALESCE(pu.full_name, 'Platform Owner')
    ) ORDER BY v.updated_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_vault_secrets v
    LEFT JOIN public.platform_users pu ON pu.id = COALESCE(v.updated_by, v.created_by);

    RETURN v_items;
END;
$$;

-- D. PLATFORM WORK MANAGEMENT COMPAT SPs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_overview(p_user_id UUID, p_board_id UUID DEFAULT NULL, p_sprint_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_tot INT := 0; v_new INT := 0; v_act INT := 0; v_rev INT := 0; v_done INT := 0; v_ovd INT := 0;
    v_mine INT := 0; v_created INT := 0;
    v_by_type JSONB; v_by_cat JSONB;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE UPPER(status) IN ('NEW', 'BACKLOG', 'TODO')),
        COUNT(*) FILTER (WHERE UPPER(status) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING')),
        COUNT(*) FILTER (WHERE UPPER(status) IN ('REVIEW', 'RESOLVED')),
        COUNT(*) FILTER (WHERE UPPER(status) IN ('DONE', 'COMPLETED', 'CLOSED')),
        COUNT(*) FILTER (WHERE due_date IS NOT NULL AND due_date < NOW() AND UPPER(status) NOT IN ('DONE', 'COMPLETED', 'CLOSED')),
        COUNT(*) FILTER (WHERE assignee_id = p_user_id),
        COUNT(*) FILTER (WHERE reporter_id = p_user_id)
    INTO v_tot, v_new, v_act, v_rev, v_done, v_ovd, v_mine, v_created
    FROM public.platform_work_items
    WHERE deleted_at IS NULL
      AND (p_board_id IS NULL OR board_id = p_board_id)
      AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id);

    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', UPPER(item_type), 'count', cnt)), '[]'::jsonb)
    INTO v_by_type
    FROM (
        SELECT COALESCE(item_type, 'TASK') AS item_type, COUNT(*) AS cnt
        FROM public.platform_work_items WHERE deleted_at IS NULL GROUP BY COALESCE(item_type, 'TASK')
    ) s;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', COALESCE(category, 'General'), 'count', cnt)), '[]'::jsonb)
    INTO v_by_cat
    FROM (
        SELECT COALESCE(category, 'General') AS category, COUNT(*) AS cnt
        FROM public.platform_work_items WHERE deleted_at IS NULL GROUP BY COALESCE(category, 'General')
    ) c;

    RETURN jsonb_build_object(
        'kpis', jsonb_build_object('total', v_tot, 'new_count', v_new, 'active_count', v_act, 'resolved_count', v_rev, 'completed_count', v_done, 'overdue_count', v_ovd),
        'overall_progress', jsonb_build_object('total', v_tot, 'completed', v_done, 'percentage', CASE WHEN v_tot > 0 THEN ROUND((v_done::numeric / v_tot::numeric) * 100) ELSE 0 END),
        'my_work_summary', jsonb_build_object('assigned_to_me', v_mine, 'created_by_me', v_created, 'overdue', v_ovd, 'due_this_week', v_act),
        'work_by_type', v_by_type,
        'work_by_category', v_by_cat,
        'recent_activity', '[]'::jsonb
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_items(
    p_board_id UUID DEFAULT NULL,
    p_sprint_id UUID DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_work_type TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_limit INT DEFAULT 100,
    p_offset INT DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_items JSONB;
    v_total INT := 0;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_work_items w
    WHERE w.deleted_at IS NULL
      AND (p_board_id IS NULL OR w.board_id = p_board_id)
      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
      AND (NULLIF(TRIM(p_search), '') IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
      AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
      AND (NULLIF(TRIM(p_work_type), '') IS NULL OR LOWER(p_work_type) = 'all' OR LOWER(w.item_type) = LOWER(p_work_type))
      AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', w.id,
        'item_number', w.item_code,
        'title', w.title,
        'description', COALESCE(w.description, ''),
        'work_type', UPPER(COALESCE(w.item_type, 'TASK')),
        'priority', UPPER(COALESCE(w.priority, 'MEDIUM')),
        'status', CASE UPPER(COALESCE(w.status, 'TODO'))
            WHEN 'TODO' THEN 'NEW'
            WHEN 'BACKLOG' THEN 'NEW'
            WHEN 'IN_PROGRESS' THEN 'ACTIVE'
            WHEN 'REVIEW' THEN 'RESOLVED'
            WHEN 'DONE' THEN 'COMPLETED'
            ELSE UPPER(COALESCE(w.status, 'NEW'))
        END,
        'category', COALESCE(w.category, 'Infrastructure'),
        'progress_percentage', COALESCE(w.progress_percentage, 0),
        'rank', COALESCE(w.rank, 1000.0),
        'estimated_hours', COALESCE(w.estimated_hours, 0),
        'remaining_hours', COALESCE(w.remaining_hours, 0),
        'actual_hours', COALESCE(w.actual_hours, 0),
        'story_points', COALESCE(w.story_points, 2),
        'severity', COALESCE(w.severity, 'Medium'),
        'board_id', w.board_id,
        'board_name', COALESCE(b.name, 'Platform Engineering'),
        'sprint_id', w.sprint_id,
        'team_id', w.team_id,
        'team_name', t.name,
        'start_date', w.start_date,
        'due_date', w.due_date,
        'is_overdue', (w.due_date IS NOT NULL AND w.due_date < NOW() AND UPPER(w.status) NOT IN ('DONE', 'COMPLETED')),
        'reporter_name', COALESCE(ur.full_name, 'Platform Owner'),
        'assignees', CASE WHEN w.assignee_id IS NOT NULL THEN jsonb_build_array(jsonb_build_object('user_id', w.assignee_id, 'full_name', COALESCE(ua.full_name, 'Staff'), 'email', ua.email, 'role', 'Platform Staff')) ELSE '[]'::jsonb END,
        'comments_count', (SELECT COUNT(*) FROM public.platform_work_comments c WHERE c.work_item_id = w.id),
        'checklist_total', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id),
        'checklist_completed', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id AND ch.is_completed),
        'labels', COALESCE(to_jsonb(w.tags), '[]'::jsonb),
        'created_at', w.created_at,
        'updated_at', w.updated_at
    ) ORDER BY w.rank ASC, w.updated_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_work_items w
    LEFT JOIN public.platform_work_boards b ON b.id = w.board_id
    LEFT JOIN public.platform_work_teams t ON t.id = w.team_id
    LEFT JOIN public.platform_users ua ON ua.id = w.assignee_id
    LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
    WHERE w.deleted_at IS NULL
      AND (p_board_id IS NULL OR w.board_id = p_board_id)
      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
      AND (NULLIF(TRIM(p_search), '') IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
      AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
      AND (NULLIF(TRIM(p_work_type), '') IS NULL OR LOWER(p_work_type) = 'all' OR LOWER(w.item_type) = LOWER(p_work_type))
      AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
    LIMIT p_limit OFFSET p_offset;

    RETURN jsonb_build_object('success', TRUE, 'items', v_items, 'total', v_total);
END;
$$;

-- E. PLATFORM CALENDAR COMPAT SPs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_list_calendars(p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id,
        'school_id', '',
        'name', c.name,
        'description', c.description,
        'color', c.color,
        'type', c.type,
        'is_system', c.is_system,
        'is_default', c.is_default,
        'is_archived', c.is_archived,
        'owner_id', COALESCE(c.owner_id, p_user_id),
        'visibility', c.visibility,
        'user_permission', 'manage_calendar',
        'event_count', (SELECT COUNT(*) FROM public.platform_calendar_events e WHERE e.calendar_id = c.id AND e.deleted_at IS NULL)
    ) ORDER BY c.is_default DESC, c.is_system DESC, c.name ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_calendars c
    WHERE c.deleted_at IS NULL;

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_list_schedules(
    p_start TIMESTAMPTZ DEFAULT NULL,
    p_end TIMESTAMPTZ DEFAULT NULL,
    p_calendar_ids UUID[] DEFAULT NULL,
    p_search TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_default_cal UUID;
    v_items JSONB;
BEGIN
    SELECT id INTO v_default_cal FROM public.platform_calendars WHERE is_default = TRUE LIMIT 1;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', e.id,
        'school_id', '',
        'calendar_id', COALESCE(e.calendar_id, v_default_cal),
        'title', e.title,
        'description', e.description,
        'schedule_type', COALESCE(e.event_type, 'Event'),
        'category', COALESCE(e.category, 'Operations'),
        'color', COALESCE(e.color_hex, '#10B981'),
        'priority', COALESCE(e.priority, 'normal'),
        'status', COALESCE(e.status, 'scheduled'),
        'start_time', e.start_at,
        'end_time', e.end_at,
        'start_time_utc', e.start_at,
        'end_time_utc', e.end_at,
        'is_all_day', COALESCE(e.all_day, FALSE),
        'timezone', 'Asia/Kolkata',
        'location_name', COALESCE(e.location, 'Virtual / HQ'),
        'virtual_meeting_url', e.meeting_url,
        'organizer_id', e.organizer_id,
        'organizer_name', COALESCE(pu.full_name, 'Platform Owner'),
        'created_by', e.organizer_id,
        'visibility', COALESCE(e.visibility, 'shared')
    ) ORDER BY e.start_at ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_calendar_events e
    LEFT JOIN public.platform_users pu ON pu.id = e.organizer_id
    WHERE e.deleted_at IS NULL
      AND (p_start IS NULL OR e.end_at >= p_start)
      AND (p_end IS NULL OR e.start_at <= p_end)
      AND (p_calendar_ids IS NULL OR COALESCE(e.calendar_id, v_default_cal) = ANY(p_calendar_ids))
      AND (NULLIF(TRIM(p_search), '') IS NULL OR e.title ILIKE '%' || p_search || '%' OR COALESCE(e.description,'') ILIKE '%' || p_search || '%');

    RETURN v_items;
END;
$$;

-- F. PLATFORM MESSAGING COMPAT SPs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_conversations(p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', t.id,
        'name', COALESCE(NULLIF(t.title, ''), (
            SELECT STRING_AGG(pu.full_name, ', ')
            FROM public.platform_message_participants mp2
            JOIN public.platform_users pu ON pu.id = mp2.platform_user_id
            WHERE mp2.thread_id = t.id AND mp2.platform_user_id <> p_user_id
        ), 'Platform Team'),
        'avatar_url', t.avatar_url,
        'type', CASE WHEN t.is_group THEN 'group' ELSE 'direct' END,
        'last_message', COALESCE((SELECT content FROM public.platform_messages m WHERE m.thread_id = t.id AND m.deleted_at IS NULL ORDER BY m.created_at DESC LIMIT 1), 'No messages yet'),
        'last_message_time', t.last_message_at,
        'unread_count', 0,
        'role', 'staff',
        'is_verified', TRUE,
        'is_online', TRUE,
        'description', COALESCE(t.description, '')
    ) ORDER BY t.last_message_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_message_threads t
    WHERE EXISTS (SELECT 1 FROM public.platform_message_participants mp WHERE mp.thread_id = t.id AND mp.platform_user_id = p_user_id);

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_chat(p_chat_id UUID, p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_items JSONB;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.platform_message_participants WHERE thread_id = p_chat_id AND platform_user_id = p_user_id) THEN
        RETURN '[]'::jsonb;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', m.id,
        'sender_id', m.sender_id,
        'content', m.content,
        'attachment_url', m.attachment_url,
        'file_name', m.file_name,
        'file_size', m.file_size,
        'message_type', COALESCE(m.message_type, 'text'),
        'reply_to_id', m.reply_to_id,
        'reactions', COALESCE(m.reactions, '{}'::jsonb),
        'is_pinned', COALESCE(m.is_pinned, FALSE),
        'is_read', TRUE,
        'created_at', m.created_at,
        'profiles', jsonb_build_object(
            'full_name', COALESCE(pu.full_name, 'Platform Staff'),
            'avatar_url', pu.avatar_url,
            'role', 'platform_owner',
            'email', pu.email,
            'phone', pu.phone
        )
    ) ORDER BY m.created_at ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_messages m
    JOIN public.platform_users pu ON pu.id = m.sender_id
    WHERE m.thread_id = p_chat_id AND m.deleted_at IS NULL;

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_send(
    p_sender_id UUID,
    p_chat_id UUID,
    p_content TEXT,
    p_msg_type TEXT DEFAULT 'text'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_tid UUID := p_chat_id;
    v_mid UUID := gen_random_uuid();
BEGIN
    -- If p_chat_id is another platform_user's id instead of a thread id, find/create direct thread
    IF NOT EXISTS (SELECT 1 FROM public.platform_message_threads WHERE id = p_chat_id) THEN
        IF EXISTS (SELECT 1 FROM public.platform_users WHERE id = p_chat_id) THEN
            SELECT t.id INTO v_tid
            FROM public.platform_message_threads t
            WHERE t.is_group = FALSE
              AND EXISTS (SELECT 1 FROM public.platform_message_participants mp1 WHERE mp1.thread_id = t.id AND mp1.platform_user_id = p_sender_id)
              AND EXISTS (SELECT 1 FROM public.platform_message_participants mp2 WHERE mp2.thread_id = t.id AND mp2.platform_user_id = p_chat_id)
            LIMIT 1;
            IF v_tid IS NULL THEN
                v_tid := gen_random_uuid();
                INSERT INTO public.platform_message_threads (id, is_group, created_by) VALUES (v_tid, FALSE, p_sender_id);
                INSERT INTO public.platform_message_participants (thread_id, platform_user_id) VALUES (v_tid, p_sender_id), (v_tid, p_chat_id) ON CONFLICT DO NOTHING;
            END IF;
        ELSE
            RETURN jsonb_build_object('success', FALSE, 'error', 'Chat thread not found');
        END IF;
    END IF;

    INSERT INTO public.platform_messages (id, thread_id, sender_id, content, message_type)
    VALUES (v_mid, v_tid, p_sender_id, p_content, COALESCE(NULLIF(p_msg_type, ''), 'text'));

    UPDATE public.platform_message_threads SET last_message_at = NOW() WHERE id = v_tid;
    RETURN jsonb_build_object('success', TRUE, 'id', v_mid, 'thread_id', v_tid);
END;
$$;

-- G. PLATFORM AI CHAT COMPAT SPs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_ai_sessions(
    p_user_id UUID,
    p_search TEXT DEFAULT NULL,
    p_archived BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id,
        'session_id', c.id,
        'title', c.title,
        'last_message_at', COALESCE(c.updated_at, c.created_at),
        'last_message', COALESCE(c.last_message, (SELECT m.content FROM public.platform_ai_messages m WHERE m.conversation_id = c.id ORDER BY m.created_at DESC LIMIT 1), ''),
        'is_pinned', COALESCE(c.is_pinned, FALSE),
        'is_archived', COALESCE(c.is_archived, FALSE),
        'context_module', COALESCE(c.context_mode, 'platform_ops')
    ) ORDER BY COALESCE(c.is_pinned, FALSE) DESC, c.updated_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_ai_conversations c
    WHERE c.platform_user_id = p_user_id
      AND COALESCE(c.is_archived, FALSE) = COALESCE(p_archived, FALSE)
      AND (NULLIF(TRIM(p_search), '') IS NULL OR c.title ILIKE '%' || p_search || '%');

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_ai_history(p_session_id UUID, p_user_id UUID, p_limit INT DEFAULT 50, p_offset INT DEFAULT 0)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_msgs JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', m.id,
        'role', m.role,
        'content', m.content,
        'created_at', m.created_at,
        'feedback_rating', COALESCE(m.feedback_rating, 0),
        'scratchpad_steps', COALESCE(m.scratchpad_steps, '[]'::jsonb)
    ) ORDER BY m.created_at ASC), '[]'::jsonb)
    INTO v_msgs
    FROM (
        SELECT m.* FROM public.platform_ai_messages m
        JOIN public.platform_ai_conversations c ON c.id = m.conversation_id
        WHERE m.conversation_id = p_session_id AND c.platform_user_id = p_user_id
        ORDER BY m.created_at DESC LIMIT p_limit OFFSET p_offset
    ) m;

    RETURN v_msgs;
END;
$$;

COMMIT;
