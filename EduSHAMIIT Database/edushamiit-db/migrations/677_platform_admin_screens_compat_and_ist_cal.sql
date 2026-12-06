-- ============================================================================
-- Migration 677: Platform Upgrade - IST Calendar, Infra String Casts,
-- Removal of Academic Work Lookups, & 1:1 School Admin Compat SPs
-- (Users, Roles/Hierarchy/Modules, Audit Logs, System Alerts/Notifications)
-- Forward-only schema migration (no rollback scripts).
-- ============================================================================

BEGIN;

-- 1. Remove academic work types from Platform Lookups if present
DELETE FROM public.platform_lookup_values
WHERE lookup_key_id IN (
    SELECT id FROM public.platform_lookup_keys WHERE UPPER(key_code) IN ('WORK_ITEM_TYPE', 'WORK_CATEGORY')
)
  AND UPPER(value_code) IN ('HOMEWORK', 'ASSIGNMENT', 'STUDENT_ACTIVITY', 'EXAMINATION', 'ACADEMIC');

-- 2. Platform System Alerts & Notification Preferences Schema
CREATE TABLE IF NOT EXISTS public.platform_system_alerts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title TEXT NOT NULL,
    message TEXT NOT NULL DEFAULT '',
    body TEXT NOT NULL DEFAULT '',
    category TEXT NOT NULL DEFAULT 'System',
    priority TEXT NOT NULL DEFAULT 'info',
    status TEXT NOT NULL DEFAULT 'New',
    is_read BOOLEAN NOT NULL DEFAULT FALSE,
    target_user_id UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    target_school_id UUID REFERENCES public.schools(id) ON DELETE SET NULL,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_plat_sys_alerts_created ON public.platform_system_alerts (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_plat_sys_alerts_status ON public.platform_system_alerts (status, priority, is_read);

ALTER TABLE public.platform_system_alerts ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS sr_only_platform_system_alerts ON public.platform_system_alerts;
CREATE POLICY sr_only_platform_system_alerts ON public.platform_system_alerts
    FOR ALL TO service_role USING (true) WITH CHECK (true);

ALTER TABLE public.platform_users
    ADD COLUMN IF NOT EXISTS system_alert_sounds BOOLEAN NOT NULL DEFAULT FALSE;

INSERT INTO public.platform_system_alerts (title, message, body, category, priority, status)
SELECT
    'Platform Control Plane Telemetry Active',
    'All PostgreSQL stored procedures, RLS tenant isolation policies, and gateway nodes are operational.',
    'All PostgreSQL stored procedures, RLS tenant isolation policies, and gateway nodes are operational.',
    'System',
    'info',
    'New'
WHERE NOT EXISTS (SELECT 1 FROM public.platform_system_alerts);

-- 3. Fix Calendar IST (+05:30) timestamp parsing via public.parse_tz_timestamp
CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_upsert_schedule(
    p_schedule_id UUID DEFAULT NULL,
    p_payload JSONB DEFAULT '{}'::jsonb,
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := p_schedule_id;
    v_def_cal UUID;
    v_tz TEXT := COALESCE(NULLIF(TRIM(p_payload->>'timezone'), ''), 'Asia/Kolkata');
    v_raw_type TEXT := LOWER(TRIM(COALESCE(p_payload->>'schedule_type', '')));
    v_raw_status TEXT := LOWER(TRIM(COALESCE(p_payload->>'status', '')));
    v_type TEXT;
    v_status TEXT;
    v_start TIMESTAMPTZ;
    v_end TIMESTAMPTZ;
BEGIN
    SELECT id INTO v_def_cal FROM public.platform_calendars WHERE is_default = TRUE LIMIT 1;

    v_type := CASE v_raw_type
        WHEN 'meeting' THEN 'meeting'
        WHEN 'maintenance' THEN 'maintenance'
        WHEN 'onboarding' THEN 'onboarding'
        WHEN 'compliance' THEN 'compliance'
        WHEN 'release' THEN 'release'
        ELSE 'operations'
    END;
    v_status := CASE v_raw_status
        WHEN 'in_progress' THEN 'in_progress'
        WHEN 'active' THEN 'in_progress'
        WHEN 'completed' THEN 'completed'
        WHEN 'done' THEN 'completed'
        WHEN 'cancelled' THEN 'cancelled'
        ELSE 'scheduled'
    END;

    IF NULLIF(TRIM(p_payload->>'start_time'), '') IS NOT NULL THEN
        v_start := public.parse_tz_timestamp(p_payload->>'start_time', v_tz);
    END IF;
    IF NULLIF(TRIM(p_payload->>'end_time'), '') IS NOT NULL THEN
        v_end := public.parse_tz_timestamp(p_payload->>'end_time', v_tz);
    END IF;

    IF v_id IS NULL THEN
        v_id := gen_random_uuid();
        v_start := COALESCE(v_start, NOW());
        v_end := COALESCE(v_end, v_start + INTERVAL '1 hour');
        INSERT INTO public.platform_calendar_events (
            id, calendar_id, title, description, event_type, category, priority, visibility, status,
            start_at, end_at, all_day, location, meeting_url, color_hex, organizer_id
        ) VALUES (
            v_id,
            COALESCE(NULLIF(p_payload->>'calendar_id','')::UUID, v_def_cal),
            COALESCE(NULLIF(p_payload->>'title',''), 'Platform Schedule'),
            p_payload->>'description',
            v_type,
            COALESCE(NULLIF(p_payload->>'category',''), 'Operations'),
            COALESCE(NULLIF(p_payload->>'priority',''), 'normal'),
            COALESCE(NULLIF(p_payload->>'visibility',''), 'shared'),
            v_status,
            v_start,
            v_end,
            COALESCE((p_payload->>'is_all_day')::BOOLEAN, FALSE),
            p_payload->>'location_name',
            p_payload->>'virtual_meeting_url',
            COALESCE(NULLIF(p_payload->>'color',''), '#10B981'),
            p_user_id
        );
    ELSE
        UPDATE public.platform_calendar_events SET
            calendar_id = COALESCE(NULLIF(p_payload->>'calendar_id','')::UUID, calendar_id),
            title = COALESCE(NULLIF(p_payload->>'title',''), title),
            description = COALESCE(p_payload->>'description', description),
            event_type = CASE WHEN v_raw_type <> '' THEN v_type ELSE event_type END,
            category = COALESCE(NULLIF(p_payload->>'category',''), category),
            priority = COALESCE(NULLIF(p_payload->>'priority',''), priority),
            status = CASE WHEN v_raw_status <> '' THEN v_status ELSE status END,
            start_at = COALESCE(v_start, start_at),
            end_at = COALESCE(v_end, end_at),
            all_day = COALESCE((p_payload->>'is_all_day')::BOOLEAN, all_day),
            location = COALESCE(p_payload->>'location_name', location),
            meeting_url = COALESCE(p_payload->>'virtual_meeting_url', meeting_url),
            color_hex = COALESCE(NULLIF(p_payload->>'color',''), color_hex),
            updated_at = NOW()
        WHERE id = v_id AND deleted_at IS NULL;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

-- 4. Platform Users Management Compat SPs (AdminUsersScreen 1:1)
CREATE OR REPLACE FUNCTION public.fn_platform_compat_users_stats()
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_total INT := 0;
    v_active INT := 0;
    v_inactive INT := 0;
    v_locked INT := 0;
    v_month INT := 0;
    v_logins_today INT := 0;
    v_regs_today INT := 0;
    v_roles JSONB := '{}'::jsonb;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE LOWER(status) = 'active'),
        COUNT(*) FILTER (WHERE LOWER(status) IN ('inactive', 'disabled')),
        COUNT(*) FILTER (WHERE LOWER(status) = 'locked'),
        COUNT(*) FILTER (WHERE created_at >= date_trunc('month', NOW())),
        COUNT(*) FILTER (WHERE created_at::date = CURRENT_DATE)
    INTO v_total, v_active, v_inactive, v_locked, v_month, v_regs_today
    FROM public.platform_users;

    SELECT COUNT(*) INTO v_logins_today
    FROM public.platform_login_history
    WHERE created_at::date = CURRENT_DATE AND status = 'success';

    SELECT COALESCE(jsonb_object_agg(role_name, cnt), '{}'::jsonb)
    INTO v_roles
    FROM (
        SELECT COALESCE(r.name, 'platform_support') AS role_name, COUNT(*)::int AS cnt
        FROM public.platform_users pu
        LEFT JOIN public.platform_user_roles pur ON pur.platform_user_id = pu.id
        LEFT JOIN public.platform_roles r ON r.id = pur.role_id
        GROUP BY COALESCE(r.name, 'platform_support')
    ) t;

    RETURN jsonb_build_object(
        'total_users', v_total,
        'active_users', v_active,
        'inactive_users', v_inactive,
        'locked_users', v_locked,
        'new_this_month', v_month,
        'role_breakdown', v_roles,
        'activity_summary', jsonb_build_object(
            'logins_today', v_logins_today,
            'new_registrations_today', v_regs_today
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_users_list(
    p_q TEXT DEFAULT NULL,
    p_role TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_limit INT DEFAULT 200,
    p_offset INT DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', pu.id,
        'full_name', pu.full_name,
        'email', pu.email,
        'phone', COALESCE(pu.phone, ''),
        'avatar_url', pu.avatar_url,
        'role', COALESCE(r_top.name, 'platform_support'),
        'role_display', COALESCE(r_top.display_name, 'Platform Support'),
        'department', COALESCE(pu.department, 'Platform Administration'),
        'designation', COALESCE(pu.designation, 'Platform Staff'),
        'status', CASE WHEN LOWER(pu.status) = 'active' THEN 'Active' WHEN LOWER(pu.status) = 'locked' THEN 'Locked' ELSE 'Inactive' END,
        'is_active', (LOWER(pu.status) = 'active'),
        'school_id', '',
        'school_name', 'EduSHAMIIT Cloud',
        'mfa_enabled', COALESCE(pu.mfa_enabled, FALSE),
        'last_login_at', pu.last_login_at,
        'created_at', pu.created_at
    ) ORDER BY pu.created_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_users pu
    LEFT JOIN LATERAL (
        SELECT r.id, r.name, r.display_name
        FROM public.platform_user_roles pur
        JOIN public.platform_roles r ON r.id = pur.role_id
        WHERE pur.platform_user_id = pu.id
        ORDER BY r.hierarchy_level ASC
        LIMIT 1
    ) r_top ON TRUE
    WHERE (NULLIF(TRIM(p_q), '') IS NULL OR pu.full_name ILIKE '%' || p_q || '%' OR pu.email ILIKE '%' || p_q || '%' OR COALESCE(pu.department,'') ILIKE '%' || p_q || '%')
      AND (NULLIF(TRIM(p_role), '') IS NULL OR LOWER(p_role) = 'all' OR LOWER(COALESCE(r_top.name, '')) = LOWER(p_role))
      AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(pu.status) = LOWER(p_status))
      AND (NULLIF(TRIM(p_department), '') IS NULL OR LOWER(p_department) = 'all' OR LOWER(COALESCE(pu.department, '')) = LOWER(p_department))
    LIMIT COALESCE(p_limit, 200) OFFSET COALESCE(p_offset, 0);

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_users_bulk(
    p_actor_id UUID,
    p_user_ids UUID[],
    p_status TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_role TEXT DEFAULT NULL,
    p_delete BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_role_id UUID;
    v_uid UUID;
BEGIN
    IF p_user_ids IS NULL OR array_length(p_user_ids, 1) IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'No users specified');
    END IF;

    IF p_delete THEN
        UPDATE public.platform_users
        SET status = 'disabled', updated_at = NOW()
        WHERE id = ANY(p_user_ids) AND id <> p_actor_id;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    IF NULLIF(TRIM(p_status), '') IS NOT NULL THEN
        UPDATE public.platform_users
        SET status = CASE LOWER(TRIM(p_status)) WHEN 'active' THEN 'active' WHEN 'locked' THEN 'locked' ELSE 'disabled' END,
            updated_at = NOW()
        WHERE id = ANY(p_user_ids);
    END IF;

    IF NULLIF(TRIM(p_department), '') IS NOT NULL THEN
        UPDATE public.platform_users SET department = p_department, updated_at = NOW()
        WHERE id = ANY(p_user_ids);
    END IF;

    IF NULLIF(TRIM(p_role), '') IS NOT NULL THEN
        SELECT id INTO v_role_id FROM public.platform_roles WHERE LOWER(name) = LOWER(p_role) OR LOWER(code) = LOWER(p_role) LIMIT 1;
        IF v_role_id IS NOT NULL THEN
            FOREACH v_uid IN ARRAY p_user_ids LOOP
                DELETE FROM public.platform_user_roles WHERE platform_user_id = v_uid;
                INSERT INTO public.platform_user_roles (platform_user_id, role_id, assigned_by)
                VALUES (v_uid, v_role_id, p_actor_id)
                ON CONFLICT DO NOTHING;
            END LOOP;
        END IF;
    END IF;

    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- 5. Platform Roles & Modules Compat SPs (AdminRolesScreen 1:1)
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
        'role_type', CASE WHEN r.is_system_role THEN 'SYSTEM' ELSE 'CUSTOM' END,
        'level', r.hierarchy_level,
        'is_system', r.is_system_role,
        'status', CASE WHEN r.is_active THEN 'Active' ELSE 'Inactive' END,
        'user_count', (SELECT COUNT(*)::int FROM public.platform_user_roles pur WHERE pur.role_id = r.id),
        'child_roles_count', (SELECT COUNT(*)::int FROM public.platform_roles rc WHERE rc.hierarchy_level = r.hierarchy_level + 1),
        'direct_permissions_count', (SELECT COUNT(*)::int FROM public.platform_role_permissions prp WHERE prp.role_id = r.id AND prp.effect = 'allow'),
        'effective_permissions_count', (SELECT COUNT(*)::int FROM public.platform_role_permissions prp WHERE prp.role_id = r.id AND prp.effect = 'allow'),
        'parent_role_id', NULL,
        'parent_role_name', NULL,
        'parent_role_display_name', NULL,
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
    WHERE (NULLIF(TRIM(p_q), '') IS NULL OR r.display_name ILIKE '%' || p_q || '%' OR r.name ILIKE '%' || p_q || '%' OR r.code ILIKE '%' || p_q || '%')
      AND (NULLIF(TRIM(p_role_type), '') IS NULL OR UPPER(p_role_type) = 'ALL' OR (UPPER(p_role_type) = 'SYSTEM' AND r.is_system_role) OR (UPPER(p_role_type) = 'CUSTOM' AND NOT r.is_system_role))
      AND (NULLIF(TRIM(p_status), '') IS NULL OR p_status = 'All Status' OR (LOWER(p_status) = 'active' AND r.is_active) OR (LOWER(p_status) = 'inactive' AND NOT r.is_active))
      AND (p_level IS NULL OR p_level <= 0 OR r.hierarchy_level = p_level);

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_modules()
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', m.module_key,
        'name', m.module_name,
        'category', 'Platform',
        'description', 'Platform ' || m.module_name || ' permissions',
        'is_core', TRUE,
        'permissions', m.perms
    ) ORDER BY m.min_ord ASC, m.module_name ASC), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT
            pp.module_key,
            MAX(pp.module_name) AS module_name,
            MIN(pp.display_order) AS min_ord,
            jsonb_agg(jsonb_build_object(
                'key', pp.permission_key,
                'action', pp.action,
                'label', pp.label,
                'description', pp.description,
                'is_sensitive', pp.is_sensitive
            ) ORDER BY pp.display_order ASC) AS perms
        FROM public.platform_permissions pp
        GROUP BY pp.module_key
    ) m;

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_users(p_role_id UUID, p_q TEXT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', pu.id,
        'full_name', pu.full_name,
        'email', pu.email,
        'department', COALESCE(pu.department, 'Platform Administration'),
        'status', CASE WHEN LOWER(pu.status) = 'active' THEN 'Active' ELSE 'Inactive' END,
        'created_at', pu.created_at
    ) ORDER BY pu.full_name ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_user_roles pur
    JOIN public.platform_users pu ON pu.id = pur.platform_user_id
    WHERE pur.role_id = p_role_id
      AND (NULLIF(TRIM(p_q), '') IS NULL OR pu.full_name ILIKE '%' || p_q || '%' OR pu.email ILIKE '%' || p_q || '%');

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_audit(p_role_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', h.id,
        'action', h.change_type,
        'details', h.notes,
        'changed_by', COALESCE(pu.full_name, 'Platform Owner'),
        'created_at', h.created_at
    ) ORDER BY h.created_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_role_change_history h
    LEFT JOIN public.platform_users pu ON pu.id = h.changed_by
    WHERE h.role_id = p_role_id;

    RETURN v_items;
END;
$$;

-- 6. Platform Audit Logs Compat SPs (AuditLogScreen 1:1)
CREATE OR REPLACE FUNCTION public.fn_platform_compat_audit_list(
    p_search TEXT DEFAULT NULL,
    p_event_type TEXT DEFAULT NULL,
    p_module TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_start_date DATE DEFAULT NULL,
    p_end_date DATE DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_total INT := 0;
    v_grand INT := 0;
    v_curr_total INT := 0;
    v_curr_failed INT := 0;
    v_curr_critical INT := 0;
    v_curr_users INT := 0;
    v_curr_changes INT := 0;
    v_items JSONB;
BEGIN
    SELECT COUNT(*) INTO v_grand FROM public.platform_audit_logs;

    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE LOWER(status) IN ('failed', 'denied')),
        COUNT(*) FILTER (WHERE LOWER(status) IN ('failed', 'denied') OR action ILIKE '%ROLE%' OR action ILIKE '%PERMISSION%' OR action ILIKE '%SUPPORT%'),
        COUNT(DISTINCT actor_email) FILTER (WHERE actor_email IS NOT NULL),
        COUNT(*) FILTER (WHERE action ILIKE '%CREATE%' OR action ILIKE '%UPDATE%' OR action ILIKE '%DELETE%' OR action ILIKE '%SAVE%' OR action ILIKE '%UPSERT%')
    INTO v_curr_total, v_curr_failed, v_curr_critical, v_curr_users, v_curr_changes
    FROM public.platform_audit_logs
    WHERE created_at >= NOW() - INTERVAL '7 days';

    SELECT COUNT(*) INTO v_total
    FROM public.platform_audit_logs l
    WHERE (NULLIF(TRIM(p_search), '') IS NULL OR COALESCE(l.actor_name,'') ILIKE '%' || p_search || '%' OR COALESCE(l.actor_email,'') ILIKE '%' || p_search || '%' OR l.action ILIKE '%' || p_search || '%' OR l.resource ILIKE '%' || p_search || '%' OR COALESCE(l.ip_address,'') ILIKE '%' || p_search || '%')
      AND (NULLIF(TRIM(p_event_type), '') IS NULL OR p_event_type = 'All Event Types' OR l.action ILIKE '%' || REPLACE(p_event_type, ' ', '_') || '%')
      AND (NULLIF(TRIM(p_module), '') IS NULL OR p_module = 'All Modules' OR l.resource ILIKE '%' || p_module || '%')
      AND (NULLIF(TRIM(p_status), '') IS NULL OR p_status = 'All Status' OR LOWER(l.status) = LOWER(p_status))
      AND (p_start_date IS NULL OR l.created_at::date >= p_start_date)
      AND (p_end_date IS NULL OR l.created_at::date <= p_end_date);

    SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT jsonb_build_object(
            'id', l.id,
            'school_id', l.target_school_id,
            'user_id', l.actor_id,
            'user_name', COALESCE(l.actor_name, 'Platform System'),
            'user_email', COALESCE(l.actor_email, 'system@edushamiit.cloud'),
            'user_role', l.actor_type,
            'event_type', INITCAP(REPLACE(split_part(l.action, '_', 1), '_', ' ')),
            'module', INITCAP(REPLACE(l.resource, '_', ' ')),
            'action', l.action,
            'resource', l.resource,
            'resource_type', l.resource,
            'ip_address', COALESCE(l.ip_address, '127.0.0.1'),
            'status', INITCAP(l.status),
            'changes', COALESCE(l.metadata, '{}'::jsonb),
            'session_id', COALESCE(l.support_session_id::text, ''),
            'user_agent', COALESCE(l.user_agent, ''),
            'created_at', l.created_at
        ) AS row_obj
        FROM public.platform_audit_logs l
        WHERE (NULLIF(TRIM(p_search), '') IS NULL OR COALESCE(l.actor_name,'') ILIKE '%' || p_search || '%' OR COALESCE(l.actor_email,'') ILIKE '%' || p_search || '%' OR l.action ILIKE '%' || p_search || '%' OR l.resource ILIKE '%' || p_search || '%' OR COALESCE(l.ip_address,'') ILIKE '%' || p_search || '%')
          AND (NULLIF(TRIM(p_event_type), '') IS NULL OR p_event_type = 'All Event Types' OR l.action ILIKE '%' || REPLACE(p_event_type, ' ', '_') || '%')
          AND (NULLIF(TRIM(p_module), '') IS NULL OR p_module = 'All Modules' OR l.resource ILIKE '%' || p_module || '%')
          AND (NULLIF(TRIM(p_status), '') IS NULL OR p_status = 'All Status' OR LOWER(l.status) = LOWER(p_status))
          AND (p_start_date IS NULL OR l.created_at::date >= p_start_date)
          AND (p_end_date IS NULL OR l.created_at::date <= p_end_date)
        ORDER BY
            CASE WHEN LOWER(p_sort_order) = 'asc' AND LOWER(p_sort_by) IN ('user', 'user_name') THEN COALESCE(l.actor_name,'') END ASC,
            CASE WHEN LOWER(p_sort_order) <> 'asc' AND LOWER(p_sort_by) IN ('user', 'user_name') THEN COALESCE(l.actor_name,'') END DESC,
            CASE WHEN LOWER(p_sort_order) = 'asc' AND LOWER(p_sort_by) IN ('created_at', 'time') THEN l.created_at END ASC,
            l.created_at DESC
        LIMIT GREATEST(p_page_size, 1) OFFSET GREATEST(p_page - 1, 0) * GREATEST(p_page_size, 1)
    ) s;

    RETURN jsonb_build_object(
        'logs', v_items,
        'total', v_total,
        'stats', jsonb_build_object(
            'total_events', jsonb_build_object('value', v_grand, 'change', 0.0, 'is_increase', TRUE),
            'critical_events', jsonb_build_object('value', v_curr_critical, 'change', 0.0, 'is_increase', TRUE),
            'users_involved', jsonb_build_object('value', v_curr_users, 'change', 0.0, 'is_increase', TRUE),
            'failed_attempts', jsonb_build_object('value', v_curr_failed, 'change', 0.0, 'is_increase', FALSE),
            'data_changes', jsonb_build_object('value', v_curr_changes, 'change', 0.0, 'is_increase', TRUE)
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_audit_filters()
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_inst JSONB;
    v_users JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) ORDER BY s.name), '[]'::jsonb)
    INTO v_inst FROM public.schools s;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', pu.id, 'full_name', pu.full_name, 'email', pu.email, 'name', pu.full_name
    ) ORDER BY pu.full_name), '[]'::jsonb)
    INTO v_users FROM public.platform_users pu;

    RETURN jsonb_build_object('institutions', v_inst, 'users', v_users);
END;
$$;

-- 7. Platform System Alerts / Notifications Compat SPs (AlertsNotificationsScreen 1:1)
CREATE OR REPLACE FUNCTION public.fn_platform_compat_alerts_list(
    p_user_id UUID,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10,
    p_search TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_total INT := 0;
    v_items JSONB;
    v_stats JSONB;
    v_settings JSONB;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_system_alerts a
    WHERE (NULLIF(TRIM(p_search),'') IS NULL OR a.title ILIKE '%' || p_search || '%' OR a.message ILIKE '%' || p_search || '%')
      AND (NULLIF(TRIM(p_category),'') IS NULL OR p_category = 'All Categories' OR LOWER(a.category) LIKE '%' || LOWER(p_category) || '%')
      AND (NULLIF(TRIM(p_priority),'') IS NULL OR p_priority IN ('All Alerts','All Priorities') OR (LOWER(p_priority) = 'unread' AND NOT a.is_read) OR LOWER(a.priority) = LOWER(p_priority))
      AND (NULLIF(TRIM(p_status),'') IS NULL OR p_status = 'All Status' OR LOWER(a.status) LIKE '%' || LOWER(p_status) || '%');

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT a.id, a.title, a.message, a.body, a.category, a.priority, a.status, a.is_read,
               a.target_school_id AS school_id, a.target_user_id AS user_id, a.created_at, a.updated_at
        FROM public.platform_system_alerts a
        WHERE (NULLIF(TRIM(p_search),'') IS NULL OR a.title ILIKE '%' || p_search || '%' OR a.message ILIKE '%' || p_search || '%')
          AND (NULLIF(TRIM(p_category),'') IS NULL OR p_category = 'All Categories' OR LOWER(a.category) LIKE '%' || LOWER(p_category) || '%')
          AND (NULLIF(TRIM(p_priority),'') IS NULL OR p_priority IN ('All Alerts','All Priorities') OR (LOWER(p_priority) = 'unread' AND NOT a.is_read) OR LOWER(a.priority) = LOWER(p_priority))
          AND (NULLIF(TRIM(p_status),'') IS NULL OR p_status = 'All Status' OR LOWER(a.status) LIKE '%' || LOWER(p_status) || '%')
        ORDER BY a.created_at DESC
        LIMIT GREATEST(p_page_size, 1) OFFSET GREATEST(p_page - 1, 0) * GREATEST(p_page_size, 1)
    ) t;

    SELECT jsonb_build_object(
        'total_alerts', COUNT(*),
        'unread_alerts', COUNT(*) FILTER (WHERE NOT is_read),
        'critical_alerts', COUNT(*) FILTER (WHERE LOWER(priority) = 'critical'),
        'high_alerts', COUNT(*) FILTER (WHERE LOWER(priority) = 'high'),
        'warning_alerts', COUNT(*) FILTER (WHERE LOWER(priority) = 'warning'),
        'info_alerts', COUNT(*) FILTER (WHERE LOWER(priority) IN ('info','normal','low')),
        'resolved_alerts', COUNT(*) FILTER (WHERE LOWER(status) = 'resolved'),
        'in_progress_alerts', COUNT(*) FILTER (WHERE LOWER(status) IN ('in progress','in_progress')),
        'resolved_today_alerts', COUNT(*) FILTER (WHERE LOWER(status) = 'resolved' AND updated_at::date = CURRENT_DATE)
    ) INTO v_stats FROM public.platform_system_alerts;

    SELECT jsonb_build_object(
        'email_notifications', COALESCE(email_notifications, TRUE),
        'sms_alerts', COALESCE(sms_alerts, FALSE),
        'push_notifications', COALESCE(push_notifications, TRUE),
        'system_alert_sounds', COALESCE(system_alert_sounds, FALSE)
    ) INTO v_settings FROM public.platform_users WHERE id = p_user_id;

    RETURN jsonb_build_object(
        'alerts', v_items,
        'total', v_total,
        'stats', COALESCE(v_stats, '{}'::jsonb),
        'breakdown', jsonb_build_object(
            'critical', COALESCE((v_stats->>'critical_alerts')::int, 0),
            'high', COALESCE((v_stats->>'high_alerts')::int, 0),
            'warning', COALESCE((v_stats->>'warning_alerts')::int, 0),
            'info', COALESCE((v_stats->>'info_alerts')::int, 0)
        ),
        'settings', COALESCE(v_settings, jsonb_build_object('email_notifications', TRUE, 'sms_alerts', FALSE, 'push_notifications', TRUE, 'system_alert_sounds', FALSE))
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_alerts_upsert(p_id UUID DEFAULT NULL, p_payload JSONB DEFAULT '{}'::jsonb, p_user_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_id UUID := p_id;
BEGIN
    IF v_id IS NULL THEN
        v_id := gen_random_uuid();
        INSERT INTO public.platform_system_alerts (id, title, message, body, category, priority, status, is_read, created_by)
        VALUES (
            v_id,
            COALESCE(NULLIF(p_payload->>'title',''), 'Platform Alert'),
            COALESCE(p_payload->>'message', p_payload->>'body', ''),
            COALESCE(p_payload->>'body', p_payload->>'message', ''),
            COALESCE(NULLIF(p_payload->>'category',''), 'System'),
            LOWER(COALESCE(NULLIF(p_payload->>'priority',''), 'info')),
            COALESCE(NULLIF(p_payload->>'status',''), 'New'),
            COALESCE((p_payload->>'is_read')::BOOLEAN, FALSE),
            p_user_id
        );
    ELSE
        UPDATE public.platform_system_alerts SET
            title = COALESCE(NULLIF(p_payload->>'title',''), title),
            message = COALESCE(p_payload->>'message', message),
            category = COALESCE(NULLIF(p_payload->>'category',''), category),
            priority = COALESCE(NULLIF(LOWER(p_payload->>'priority'),''), priority),
            status = COALESCE(NULLIF(p_payload->>'status',''), status),
            is_read = COALESCE((p_payload->>'is_read')::BOOLEAN, is_read),
            updated_at = NOW()
        WHERE id = v_id;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_alerts_bulk(p_ids UUID[], p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_payload ? 'is_read' THEN
        UPDATE public.platform_system_alerts SET is_read = (p_payload->>'is_read')::BOOLEAN, updated_at = NOW() WHERE id = ANY(p_ids);
    END IF;
    IF NULLIF(TRIM(p_payload->>'status'), '') IS NOT NULL THEN
        UPDATE public.platform_system_alerts SET status = p_payload->>'status', updated_at = NOW() WHERE id = ANY(p_ids);
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_alerts_delete(p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.platform_system_alerts WHERE id = p_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_alerts_update_settings(p_user_id UUID, p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.platform_users SET
        email_notifications = COALESCE((p_payload->>'email_notifications')::BOOLEAN, email_notifications),
        sms_alerts = COALESCE((p_payload->>'sms_alerts')::BOOLEAN, sms_alerts),
        push_notifications = COALESCE((p_payload->>'push_notifications')::BOOLEAN, push_notifications),
        system_alert_sounds = COALESCE((p_payload->>'system_alert_sounds')::BOOLEAN, system_alert_sounds),
        updated_at = NOW()
    WHERE id = p_user_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

COMMIT;
