-- =============================================================================
-- 038_complete_partner_tenant_isolation.sql
-- Complete multi-tenant partner isolation across Audit Logs, Identity/Roles,
-- User Management, Ticket Assignees, Messaging Search, Work Management,
-- and Operations Calendar.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Schema adjustments & clean constraint scoping
-- ---------------------------------------------------------------------------
ALTER TABLE IF EXISTS public.platform_role_change_history
    ADD COLUMN IF NOT EXISTS partner_id UUID REFERENCES public.federated_partners(id) ON DELETE CASCADE;

CREATE INDEX IF NOT EXISTS idx_platform_role_change_history_partner_id
    ON public.platform_role_change_history (partner_id, created_at DESC);

ALTER TABLE IF EXISTS public.platform_work_teams
    DROP CONSTRAINT IF EXISTS platform_work_teams_name_key;

DROP INDEX IF EXISTS public.uq_platform_work_teams_partner_name;
CREATE UNIQUE INDEX uq_platform_work_teams_partner_name
    ON public.platform_work_teams (COALESCE(partner_id, '00000000-0000-0000-0000-000000000000'::uuid), LOWER(name));

CREATE INDEX IF NOT EXISTS idx_platform_audit_logs_partner_created
    ON public.platform_audit_logs (partner_id, created_at DESC);

-- Ensure trg_stamp_audit_partner_id uses institutes.partner_id and platform_users.partner_id accurately
CREATE OR REPLACE FUNCTION public.fn_trg_stamp_audit_partner_id()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    IF NEW.partner_id IS NULL THEN
        IF NEW.target_institute_id IS NOT NULL THEN
            SELECT i.partner_id INTO NEW.partner_id
            FROM public.institutes i
            WHERE i.id = NEW.target_institute_id
            LIMIT 1;
        END IF;
        IF NEW.partner_id IS NULL AND NEW.actor_id IS NOT NULL THEN
            SELECT pu.partner_id INTO NEW.partner_id
            FROM public.platform_users pu
            WHERE pu.id = NEW.actor_id
            LIMIT 1;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

-- Backfill partner_id ONLY for rows unambiguously tied to a partner institute.
-- Legacy root / orphan rows remain partner_id IS NULL and are never shown to non-root partners.
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM pg_trigger
        WHERE tgrelid = 'public.platform_audit_logs'::regclass
          AND tgname = 'trg_immutable_platform_audit_logs'
    ) THEN
        ALTER TABLE public.platform_audit_logs DISABLE TRIGGER trg_immutable_platform_audit_logs;
    END IF;

    UPDATE public.platform_audit_logs l
    SET partner_id = i.partner_id
    FROM public.institutes i
    WHERE l.target_institute_id = i.id
      AND l.partner_id IS NULL
      AND i.partner_id IS NOT NULL;

    IF EXISTS (
        SELECT 1 FROM pg_trigger
        WHERE tgrelid = 'public.platform_audit_logs'::regclass
          AND tgname = 'trg_immutable_platform_audit_logs'
    ) THEN
        ALTER TABLE public.platform_audit_logs ENABLE TRIGGER trg_immutable_platform_audit_logs;
    END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 2. Audit Recording & Strict Tenant-Isolated Audit Queries
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_platform_record_audit(uuid, text, text, text, uuid, uuid, text, text, text, uuid, text, text, text, text, text, jsonb);
DROP FUNCTION IF EXISTS public.fn_platform_record_audit(uuid, text, text, text, uuid, uuid, text, text, text, uuid, text, text, text, text, text, jsonb, uuid);

CREATE OR REPLACE FUNCTION public.fn_platform_record_audit(
    p_actor_id uuid,
    p_actor_type text,
    p_actor_email text,
    p_actor_name text,
    p_target_institute_id uuid,
    p_target_user_id uuid,
    p_action text,
    p_resource text,
    p_resource_id text,
    p_support_session_id uuid DEFAULT NULL::uuid,
    p_reason text DEFAULT NULL::text,
    p_correlation_id text DEFAULT NULL::text,
    p_ip_address text DEFAULT NULL::text,
    p_user_agent text DEFAULT NULL::text,
    p_status text DEFAULT 'success'::text,
    p_metadata jsonb DEFAULT '{}'::jsonb,
    p_partner_id uuid DEFAULT NULL::uuid
)
RETURNS uuid
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID;
    v_partner_id UUID := p_partner_id;
BEGIN
    IF v_partner_id IS NULL AND p_target_institute_id IS NOT NULL THEN
        SELECT i.partner_id INTO v_partner_id
        FROM public.institutes i WHERE i.id = p_target_institute_id LIMIT 1;
    END IF;
    IF v_partner_id IS NULL AND p_actor_id IS NOT NULL THEN
        SELECT pu.partner_id INTO v_partner_id
        FROM public.platform_users pu WHERE pu.id = p_actor_id LIMIT 1;
    END IF;

    INSERT INTO public.platform_audit_logs (
        actor_id, actor_type, actor_email, actor_name, target_institute_id, target_user_id,
        action, resource, resource_id, support_session_id, reason, correlation_id,
        ip_address, user_agent, status, metadata, partner_id
    )
    VALUES (
        p_actor_id, COALESCE(p_actor_type, 'platform_user'), p_actor_email, p_actor_name,
        p_target_institute_id, p_target_user_id, p_action, p_resource, p_resource_id,
        p_support_session_id, p_reason, p_correlation_id, p_ip_address, p_user_agent,
        COALESCE(p_status, 'success'), COALESCE(p_metadata, '{}'::jsonb), v_partner_id
    )
    RETURNING id INTO v_id;

    RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_audit_filters(
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_inst JSONB;
    v_users JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) ORDER BY s.name), '[]'::jsonb)
    INTO v_inst
    FROM public.institutes s
    WHERE s.deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', pu.id, 'full_name', pu.full_name, 'email', pu.email, 'name', pu.full_name
    ) ORDER BY pu.full_name), '[]'::jsonb)
    INTO v_users
    FROM public.platform_users pu
    WHERE pu.deleted_at IS NULL
      AND (p_is_root = TRUE OR (
          p_partner_id IS NOT NULL
          AND pu.id <> '00000000-0000-0000-0000-000000000001'::uuid
          AND pu.partner_id = p_partner_id
      ));

    RETURN jsonb_build_object('institutions', v_inst, 'users', v_users);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_audit_list(
    p_search text DEFAULT NULL::text,
    p_event_type text DEFAULT NULL::text,
    p_module text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_start_date date DEFAULT NULL::date,
    p_end_date date DEFAULT NULL::date,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_order text DEFAULT 'desc'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_total INT := 0;
    v_items JSONB;
    v_grand INT := 0;
    v_curr_total INT := 0;
    v_curr_failed INT := 0;
    v_curr_critical INT := 0;
    v_curr_users INT := 0;
    v_curr_changes INT := 0;
BEGIN
    SELECT COUNT(*) INTO v_grand
    FROM public.platform_audit_logs l
    WHERE p_is_root = TRUE OR (
        p_partner_id IS NOT NULL AND (
            l.partner_id = p_partner_id
            OR (
                l.partner_id IS NULL
                AND l.target_institute_id IS NOT NULL
                AND EXISTS (
                    SELECT 1 FROM public.institutes si
                    WHERE si.id = l.target_institute_id AND si.partner_id = p_partner_id
                )
            )
        )
    );

    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE LOWER(l.status) IN ('failed', 'denied', 'error')),
        COUNT(*) FILTER (WHERE l.action ILIKE '%DELETE%' OR l.action ILIKE '%REVOKE%' OR l.action ILIKE '%FAIL%'),
        COUNT(DISTINCT l.actor_id),
        COUNT(*) FILTER (WHERE l.action ILIKE '%UPDATE%' OR l.action ILIKE '%CREATE%' OR l.action ILIKE '%UPSERT%')
    INTO v_curr_total, v_curr_failed, v_curr_critical, v_curr_users, v_curr_changes
    FROM public.platform_audit_logs l
    WHERE l.created_at >= NOW() - INTERVAL '7 days'
      AND (p_is_root = TRUE OR (
          p_partner_id IS NOT NULL AND (
              l.partner_id = p_partner_id
              OR (
                  l.partner_id IS NULL
                  AND l.target_institute_id IS NOT NULL
                  AND EXISTS (
                      SELECT 1 FROM public.institutes si
                      WHERE si.id = l.target_institute_id AND si.partner_id = p_partner_id
                  )
              )
          )
      ));

    SELECT COUNT(*) INTO v_total
    FROM public.platform_audit_logs l
    WHERE (p_is_root = TRUE OR (
        p_partner_id IS NOT NULL AND (
            l.partner_id = p_partner_id
            OR (
                l.partner_id IS NULL
                AND l.target_institute_id IS NOT NULL
                AND EXISTS (
                    SELECT 1 FROM public.institutes si
                    WHERE si.id = l.target_institute_id AND si.partner_id = p_partner_id
                )
            )
        )
    ))
      AND (NULLIF(TRIM(p_search), '') IS NULL OR COALESCE(l.actor_name,'') ILIKE '%' || p_search || '%' OR COALESCE(l.actor_email,'') ILIKE '%' || p_search || '%' OR l.action ILIKE '%' || p_search || '%' OR l.resource ILIKE '%' || p_search || '%' OR COALESCE(l.ip_address,'') ILIKE '%' || p_search || '%')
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
            'institute_id', l.target_institute_id,
            'partner_id', l.partner_id,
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
        WHERE (p_is_root = TRUE OR (
            p_partner_id IS NOT NULL AND (
                l.partner_id = p_partner_id
                OR (
                    l.partner_id IS NULL
                    AND l.target_institute_id IS NOT NULL
                    AND EXISTS (
                        SELECT 1 FROM public.institutes si
                        WHERE si.id = l.target_institute_id AND si.partner_id = p_partner_id
                    )
                )
            )
        ))
          AND (NULLIF(TRIM(p_search), '') IS NULL OR COALESCE(l.actor_name,'') ILIKE '%' || p_search || '%' OR COALESCE(l.actor_email,'') ILIKE '%' || p_search || '%' OR l.action ILIKE '%' || p_search || '%' OR l.resource ILIKE '%' || p_search || '%' OR COALESCE(l.ip_address,'') ILIKE '%' || p_search || '%')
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
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_list_audit_logs(
    p_search text DEFAULT NULL::text,
    p_institute_id uuid DEFAULT NULL::uuid,
    p_actor_type text DEFAULT NULL::text,
    p_action text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_support_session_id uuid DEFAULT NULL::uuid,
    p_start_date timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_end_date timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 25,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 25), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 25), 1), 200);
    v_total BIGINT := 0;
    v_items JSONB := '[]'::jsonb;
BEGIN
    WITH filtered AS (
        SELECT l.*, s.name AS target_institute_name, s.institute_code AS target_institute_code
        FROM public.platform_audit_logs l
        LEFT JOIN public.institutes s ON s.id = l.target_institute_id
        WHERE (p_is_root = TRUE OR (
            p_partner_id IS NOT NULL AND (
                l.partner_id = p_partner_id
                OR (l.partner_id IS NULL AND s.partner_id = p_partner_id)
            )
        ))
          AND (p_institute_id IS NULL OR l.target_institute_id = p_institute_id)
          AND (NULLIF(TRIM(p_actor_type), '') IS NULL OR LOWER(p_actor_type) = 'all' OR LOWER(l.actor_type) = LOWER(p_actor_type))
          AND (NULLIF(TRIM(p_action), '') IS NULL OR LOWER(p_action) = 'all' OR l.action ILIKE '%' || TRIM(p_action) || '%')
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(l.status) = LOWER(p_status))
          AND (p_support_session_id IS NULL OR l.support_session_id = p_support_session_id)
          AND (p_start_date IS NULL OR l.created_at >= p_start_date)
          AND (p_end_date IS NULL OR l.created_at <= p_end_date)
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR COALESCE(l.actor_email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(l.actor_name, '') ILIKE '%' || TRIM(p_search) || '%'
              OR l.action ILIKE '%' || TRIM(p_search) || '%'
              OR l.resource ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(l.reason, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(l.correlation_id, '') ILIKE '%' || TRIM(p_search) || '%'
          )
    )
    SELECT
        (SELECT COUNT(*) FROM filtered),
        COALESCE((
            SELECT jsonb_agg(row_to_json(t))
            FROM (
                SELECT * FROM filtered
                ORDER BY
                    CASE WHEN v_sd = 'ASC' AND v_sb IN ('actor_email', 'actor') THEN LOWER(COALESCE(actor_email, actor_type, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb IN ('actor_email', 'actor') THEN LOWER(COALESCE(actor_email, actor_type, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'action' THEN LOWER(COALESCE(action, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'action' THEN LOWER(COALESCE(action, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'resource' THEN LOWER(COALESCE(resource, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'resource' THEN LOWER(COALESCE(resource, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb IN ('target_institute_name', 'institute') THEN LOWER(COALESCE(target_institute_name, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb IN ('target_institute_name', 'institute') THEN LOWER(COALESCE(target_institute_name, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN created_at END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN created_at END DESC NULLS LAST,
                    created_at DESC
                LIMIT v_limit OFFSET v_offset
            ) t
        ), '[]'::jsonb)
    INTO v_total, v_items;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', GREATEST(COALESCE(p_page, 1), 1), 'page_size', v_limit);
END;
$function$;

-- ---------------------------------------------------------------------------
-- 3. Identity & User/Role Isolation
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_resolve_identity(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_user RECORD;
    v_roles JSONB := '[]'::jsonb;
    v_perms TEXT[] := ARRAY[]::text[];
    v_scopes UUID[] := ARRAY[]::uuid[];
    v_is_owner BOOLEAN := FALSE;
    v_partner_id UUID := NULL;
    v_is_root BOOLEAN := FALSE;
BEGIN
    SELECT * INTO v_user
    FROM public.platform_users
    WHERE id = p_user_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('is_platform_user', FALSE);
    END IF;

    v_partner_id := v_user.partner_id;
    IF v_partner_id IS NULL AND p_user_id <> '00000000-0000-0000-0000-000000000001'::uuid THEN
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
        'is_system_owner', r.is_system_owner
    ) ORDER BY r.hierarchy_level, r.code), '[]'::jsonb)
    INTO v_roles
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

    IF v_is_owner THEN
        SELECT COALESCE(ARRAY_AGG(permission_key ORDER BY display_order), ARRAY[]::text[])
        INTO v_perms
        FROM public.platform_permissions
        WHERE v_is_root = TRUE OR (
            permission_key NOT LIKE 'platform.vault.%'
            AND permission_key NOT LIKE 'platform.infra.%'
            AND permission_key NOT LIKE 'platform.backups.%'
            AND permission_key NOT LIKE 'platform.data.%'
            AND permission_key NOT LIKE 'platform.lookups.%'
            AND permission_key NOT LIKE 'platform.configuration.%'
            AND permission_key NOT LIKE 'platform.apis.%'
        );
    ELSE
        SELECT COALESCE(ARRAY_AGG(DISTINCT rp.permission_key), ARRAY[]::text[])
        INTO v_perms
        FROM public.platform_user_roles pur
        JOIN public.platform_roles r ON r.id = pur.role_id AND r.is_active = TRUE
        JOIN public.platform_role_permissions rp ON rp.role_id = r.id AND rp.effect = 'allow'
        WHERE pur.platform_user_id = p_user_id
          AND pur.is_active = TRUE
          AND (
              v_is_root = TRUE OR (
                  rp.permission_key NOT LIKE 'platform.vault.%'
                  AND rp.permission_key NOT LIKE 'platform.infra.%'
                  AND rp.permission_key NOT LIKE 'platform.backups.%'
                  AND rp.permission_key NOT LIKE 'platform.data.%'
                  AND rp.permission_key NOT LIKE 'platform.lookups.%'
                  AND rp.permission_key NOT LIKE 'platform.configuration.%'
                  AND rp.permission_key NOT LIKE 'platform.apis.%'
              )
          )
          AND NOT EXISTS (
              SELECT 1
              FROM public.platform_user_roles pur2
              JOIN public.platform_role_permissions rp2 ON rp2.role_id = pur2.role_id
              WHERE pur2.platform_user_id = p_user_id
                AND pur2.is_active = TRUE
                AND rp2.permission_key = rp.permission_key
                AND rp2.effect = 'deny'
          );
    END IF;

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
        'status', v_user.status,
        'is_platform_owner', v_is_owner,
        'is_root_platform_owner', v_is_root,
        'partner_id', v_partner_id,
        'mfa_enabled', v_user.mfa_enabled,
        'mfa_enforced', v_user.mfa_enforced,
        'all_institutes_scope', CASE WHEN v_partner_id IS NOT NULL THEN FALSE ELSE v_user.all_institutes_scope END,
        'scoped_institute_ids', to_jsonb(v_scopes),
        'roles', v_roles,
        'permissions', to_jsonb(v_perms),
        'last_login_at', v_user.last_login_at
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_upsert_user(uuid, text, text, text, text, text, text, boolean, boolean, text[], uuid[], uuid);
DROP FUNCTION IF EXISTS public.fn_platform_upsert_user(uuid, text, text, text, text, text, text, boolean, boolean, text[], uuid[], uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_user(
    p_user_id uuid,
    p_email text,
    p_full_name text,
    p_phone text,
    p_department text,
    p_designation text,
    p_status text,
    p_mfa_enforced boolean,
    p_all_institutes_scope boolean,
    p_role_codes text[],
    p_institute_ids uuid[],
    p_actor_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_actor_is_root BOOLEAN := COALESCE(p_is_root, FALSE);
    v_eff_partner_id UUID := p_partner_id;
    v_existing_partner_id UUID := NULL;
    v_actor_is_owner BOOLEAN := FALSE;
    v_is_owner_target BOOLEAN := FALSE;
    v_has_priv_role BOOLEAN := FALSE;
    v_rc TEXT;
    v_rid UUID;
    v_sid UUID;
    v_eff_all_scope BOOLEAN := FALSE;
BEGIN
    IF NOT v_actor_is_root THEN
        IF v_eff_partner_id IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope is required');
        END IF;
        SELECT EXISTS (
            SELECT 1 FROM public.platform_users pu
            WHERE pu.id = p_user_id
              AND (pu.partner_id IS NULL OR pu.partner_id <> v_eff_partner_id)
        ) INTO v_actor_is_owner; -- reuse temp bool for ownership conflict check
        IF v_actor_is_owner THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Cannot modify platform user outside your organization');
        END IF;

        SELECT EXISTS (
            SELECT 1 FROM unnest(COALESCE(p_role_codes, ARRAY[]::text[])) rc
            WHERE UPPER(TRIM(rc)) IN ('PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN')
        ) INTO v_has_priv_role;
        IF v_has_priv_role THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Only root Platform Owner can assign privileged owner roles');
        END IF;
        v_is_owner_target := FALSE;
        v_eff_all_scope := FALSE;
    ELSE
        SELECT EXISTS (
            SELECT 1 FROM public.platform_user_roles pur
            JOIN public.platform_roles r ON r.id = pur.role_id
            WHERE pur.platform_user_id = p_actor_id AND pur.is_active = TRUE AND r.is_system_owner = TRUE
        ) INTO v_actor_is_owner;

        v_is_owner_target := ('PLATFORM_OWNER' = ANY(COALESCE(p_role_codes, ARRAY[]::text[])));
        IF v_is_owner_target AND NOT v_actor_is_owner THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Only a Platform Owner can assign the PLATFORM_OWNER role');
        END IF;
        v_eff_all_scope := COALESCE(p_all_institutes_scope, TRUE);
        SELECT partner_id INTO v_existing_partner_id FROM public.platform_users WHERE id = p_user_id LIMIT 1;
        v_eff_partner_id := COALESCE(p_partner_id, v_existing_partner_id);
        IF v_eff_partner_id IS NOT NULL THEN
            v_eff_all_scope := FALSE;
        END IF;
    END IF;

    INSERT INTO public.platform_users (
        id, email, full_name, phone, department, designation, status,
        is_platform_owner, mfa_enforced, all_institutes_scope, partner_id, created_by, updated_by
    )
    VALUES (
        p_user_id, LOWER(TRIM(p_email)), TRIM(p_full_name), p_phone,
        COALESCE(NULLIF(TRIM(p_department), ''), 'Platform Operations'),
        COALESCE(NULLIF(TRIM(p_designation), ''), 'Platform Staff'),
        COALESCE(NULLIF(LOWER(TRIM(p_status)), ''), 'active'),
        v_is_owner_target, COALESCE(p_mfa_enforced, TRUE), v_eff_all_scope,
        v_eff_partner_id, p_actor_id, p_actor_id
    )
    ON CONFLICT (id) DO UPDATE SET
        full_name = EXCLUDED.full_name,
        phone = EXCLUDED.phone,
        department = EXCLUDED.department,
        designation = EXCLUDED.designation,
        status = EXCLUDED.status,
        is_platform_owner = CASE WHEN COALESCE(p_is_root, FALSE) THEN EXCLUDED.is_platform_owner ELSE public.platform_users.is_platform_owner END,
        mfa_enforced = EXCLUDED.mfa_enforced,
        all_institutes_scope = EXCLUDED.all_institutes_scope,
        partner_id = COALESCE(EXCLUDED.partner_id, public.platform_users.partner_id),
        updated_by = p_actor_id,
        updated_at = NOW();

    IF v_eff_partner_id IS NOT NULL THEN
        INSERT INTO public.federated_partner_users (platform_user_id, partner_id, email, updated_at)
        VALUES (p_user_id, v_eff_partner_id, LOWER(TRIM(p_email)), NOW())
        ON CONFLICT (platform_user_id, partner_id) DO UPDATE SET email = EXCLUDED.email, updated_at = NOW();
    END IF;

    IF p_role_codes IS NOT NULL THEN
        DELETE FROM public.platform_user_roles
        WHERE platform_user_id = p_user_id
          AND role_id NOT IN (SELECT id FROM public.platform_roles WHERE UPPER(code) = ANY(SELECT UPPER(unnest(p_role_codes))));

        FOREACH v_rc IN ARRAY p_role_codes LOOP
            SELECT id INTO v_rid FROM public.platform_roles WHERE UPPER(code) = UPPER(v_rc) LIMIT 1;
            IF v_rid IS NOT NULL THEN
                INSERT INTO public.platform_user_roles (platform_user_id, role_id, is_active, assigned_by)
                VALUES (p_user_id, v_rid, TRUE, p_actor_id)
                ON CONFLICT (platform_user_id, role_id) DO UPDATE SET is_active = TRUE, assigned_by = p_actor_id;
            END IF;
        END LOOP;
    END IF;

    DELETE FROM public.platform_user_institute_scopes WHERE platform_user_id = p_user_id;
    IF NOT v_eff_all_scope AND p_institute_ids IS NOT NULL THEN
        FOREACH v_sid IN ARRAY p_institute_ids LOOP
            IF v_actor_is_root OR EXISTS (
                SELECT 1 FROM public.institutes i WHERE i.id = v_sid AND i.partner_id = v_eff_partner_id AND i.deleted_at IS NULL
            ) THEN
                INSERT INTO public.platform_user_institute_scopes (platform_user_id, institute_id, granted_by)
                VALUES (p_user_id, v_sid, p_actor_id)
                ON CONFLICT (platform_user_id, institute_id) DO NOTHING;
            END IF;
        END LOOP;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'user_id', p_user_id);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_roles_users(uuid, text);
DROP FUNCTION IF EXISTS public.fn_platform_compat_roles_users(uuid, text, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_users(
    p_role_id uuid,
    p_q text DEFAULT NULL::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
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
      AND pur.is_active = TRUE
      AND pu.deleted_at IS NULL
      AND (p_is_root = TRUE OR (
          p_partner_id IS NOT NULL
          AND pu.id <> '00000000-0000-0000-0000-000000000001'::uuid
          AND pu.partner_id = p_partner_id
      ))
      AND (NULLIF(TRIM(p_q), '') IS NULL OR pu.full_name ILIKE '%' || p_q || '%' OR pu.email ILIKE '%' || p_q || '%');

    RETURN v_items;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_roles_audit(uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_roles_audit(uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_roles_audit(
    p_role_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', h.id,
        'action', h.action,
        'details', h.reason,
        'changed_by', COALESCE(pu.full_name, 'Platform Owner'),
        'created_at', h.created_at
    ) ORDER BY h.created_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_role_change_history h
    LEFT JOIN public.platform_users pu ON pu.id = h.actor_id
    WHERE h.role_id = p_role_id
      AND (p_is_root = TRUE OR (
          p_partner_id IS NOT NULL
          AND COALESCE(h.partner_id, pu.partner_id) = p_partner_id
      ));

    RETURN v_items;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_get_role_history(uuid);
DROP FUNCTION IF EXISTS public.fn_platform_get_role_history(uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_get_role_history(
    p_role_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', h.id,
        'role_id', h.role_id,
        'role_code', h.role_code,
        'actor_email', pu.email,
        'actor_name', pu.full_name,
        'action', h.action,
        'previous_state', h.previous_state,
        'new_state', h.new_state,
        'reason', h.reason,
        'created_at', h.created_at
    ) ORDER BY h.created_at DESC), '[]'::jsonb)
    FROM public.platform_role_change_history h
    LEFT JOIN public.platform_users pu ON pu.id = h.actor_id
    WHERE (p_role_id IS NULL OR h.role_id = p_role_id)
      AND (p_is_root = TRUE OR (
          p_partner_id IS NOT NULL
          AND COALESCE(h.partner_id, pu.partner_id) = p_partner_id
      ))
    LIMIT 100;
$function$;

-- ---------------------------------------------------------------------------
-- 4. Messaging / Work User Search & Ticket Assignees Isolation
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_platform_compat_msg_users_search(text, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_msg_users_search(text, uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_users_search(
    p_query text DEFAULT ''::text,
    p_exclude_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', u.id,
        'full_name', u.full_name,
        'email', u.email,
        'phone', u.phone,
        'avatar_url', u.avatar_url,
        'role', COALESCE((
            SELECT LOWER(r.code)
            FROM public.platform_user_roles pur
            JOIN public.platform_roles r ON r.id = pur.role_id
            WHERE pur.platform_user_id = u.id AND pur.is_active = TRUE
            ORDER BY r.hierarchy_level ASC LIMIT 1
        ), CASE WHEN u.is_platform_owner THEN 'platform_owner' ELSE 'platform_staff' END)
    ) ORDER BY u.full_name), '[]'::jsonb)
    INTO v_items
    FROM public.platform_users u
    WHERE u.deleted_at IS NULL
      AND LOWER(COALESCE(u.status, 'active')) = 'active'
      AND (p_exclude_id IS NULL OR u.id <> p_exclude_id)
      AND (p_is_root = TRUE OR (
          p_partner_id IS NOT NULL
          AND u.id <> '00000000-0000-0000-0000-000000000001'::uuid
          AND u.partner_id = p_partner_id
      ))
      AND (NULLIF(TRIM(p_query),'') IS NULL OR u.full_name ILIKE '%' || p_query || '%' OR u.email ILIKE '%' || p_query || '%');
    RETURN v_items;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_ticket_assignees_list();
DROP FUNCTION IF EXISTS public.fn_platform_ticket_assignees_list(uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_ticket_assignees_list(
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', u.id,
        'full_name', u.full_name,
        'email', u.email,
        'role', u.role
    ) ORDER BY u.sort_ord ASC, u.full_name ASC), '[]'::jsonb)
    FROM (
        SELECT pu.id, pu.full_name, pu.email, 'platform_user'::text AS role, 1 AS sort_ord
        FROM public.platform_users pu
        WHERE pu.deleted_at IS NULL
          AND LOWER(COALESCE(pu.status, 'active')) = 'active'
          AND (p_is_root = TRUE OR (
              p_partner_id IS NOT NULL
              AND pu.id <> '00000000-0000-0000-0000-000000000001'::uuid
              AND pu.partner_id = p_partner_id
          ))
        UNION ALL
        SELECT p.id, p.full_name, p.email, COALESCE(p.role, 'admin') AS role, 2 AS sort_ord
        FROM public.profiles p
        JOIN public.institutes i ON i.id = p.institute_id AND i.deleted_at IS NULL
        WHERE LOWER(COALESCE(p.role, '')) IN ('super_admin', 'superadmin', 'admin', 'director')
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND i.partner_id = p_partner_id))
          AND NOT EXISTS (SELECT 1 FROM public.platform_users pu2 WHERE pu2.id = p.id)
        LIMIT 100
    ) u;
$function$;

-- ---------------------------------------------------------------------------
-- 5. Work Management Strict Partner Isolation
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_platform_compat_work_boards();
DROP FUNCTION IF EXISTS public.fn_platform_compat_work_boards(uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_boards(
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_items JSONB;
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.platform_work_boards WHERE partner_id = p_partner_id AND is_active = TRUE) THEN
            INSERT INTO public.platform_work_boards (id, name, code, description, board_type, is_active, partner_id, created_at)
            VALUES (
                gen_random_uuid(),
                'Partner Operations Board',
                'OPS-' || UPPER(SUBSTRING(REPLACE(p_partner_id::text, '-', ''), 1, 6)),
                'Tenant delivery & operations board',
                'kanban',
                TRUE,
                p_partner_id,
                NOW()
            );
        END IF;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', b.id, 'board_id', b.id, 'name', b.name, 'code', b.code,
        'description', b.description, 'board_type', b.board_type, 'is_active', b.is_active
    ) ORDER BY b.created_at ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_work_boards b
    WHERE b.is_active = TRUE
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND b.partner_id = p_partner_id));
    RETURN v_items;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_work_teams();
DROP FUNCTION IF EXISTS public.fn_platform_compat_work_teams(uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_teams(
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', t.id, 'name', t.name, 'description', t.description, 'team_type', t.team_type, 'is_active', t.is_active,
        'member_count', GREATEST(
            (SELECT COUNT(*) FROM public.platform_work_team_members tm WHERE tm.team_id = t.id),
            (SELECT COUNT(*) FROM public.platform_users pu WHERE pu.deleted_at IS NULL AND LOWER(COALESCE(pu.status, 'active')) = 'active'
                AND ((t.partner_id IS NULL AND pu.partner_id IS NULL) OR pu.partner_id = t.partner_id))
        )
    ) ORDER BY t.name), '[]'::jsonb)
    INTO v_items
    FROM public.platform_work_teams t
    WHERE t.is_active = TRUE
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND t.partner_id = p_partner_id));
    RETURN v_items;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_work_sprints(uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_work_sprints(uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_sprints(
    p_board_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', s.id, 'board_id', s.board_id, 'name', s.name, 'goal', s.goal,
        'status', s.status, 'start_date', s.start_date, 'end_date', s.end_date,
        'capacity_points', s.capacity_points,
        'total_items', (SELECT COUNT(*) FROM public.platform_work_items w WHERE w.sprint_id = s.id AND w.deleted_at IS NULL AND (p_is_root = TRUE OR w.partner_id = p_partner_id)),
        'completed_items', (SELECT COUNT(*) FROM public.platform_work_items w WHERE w.sprint_id = s.id AND w.deleted_at IS NULL AND UPPER(w.status) IN ('DONE','COMPLETED') AND (p_is_root = TRUE OR w.partner_id = p_partner_id))
    ) ORDER BY s.created_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_work_sprints s
    WHERE (p_board_id IS NULL OR s.board_id IS NULL OR s.board_id = p_board_id)
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id));
    RETURN v_items;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_work_upsert_sprint(uuid, text, text, text, date, date, uuid, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_work_upsert_sprint(uuid, text, text, text, date, date, uuid, uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_upsert_sprint(
    p_sprint_id uuid DEFAULT NULL::uuid,
    p_name text DEFAULT 'New Platform Sprint'::text,
    p_goal text DEFAULT ''::text,
    p_status text DEFAULT 'PLANNING'::text,
    p_start_date date DEFAULT NULL::date,
    p_end_date date DEFAULT NULL::date,
    p_board_id uuid DEFAULT NULL::uuid,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := p_sprint_id;
    v_board UUID := p_board_id;
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
    END IF;
    IF v_board IS NOT NULL AND NOT COALESCE(p_is_root, FALSE) THEN
        IF NOT EXISTS (SELECT 1 FROM public.platform_work_boards b WHERE b.id = v_board AND b.partner_id = p_partner_id) THEN
            v_board := NULL;
        END IF;
    END IF;

    IF v_id IS NULL THEN
        v_id := gen_random_uuid();
        INSERT INTO public.platform_work_sprints (id, board_id, name, goal, status, start_date, end_date, partner_id, created_by)
        VALUES (v_id, v_board, p_name, COALESCE(p_goal,''), UPPER(COALESCE(p_status,'PLANNING')), COALESCE(p_start_date, CURRENT_DATE), COALESCE(p_end_date, CURRENT_DATE + 14), p_partner_id, p_actor_id);
    ELSE
        UPDATE public.platform_work_sprints SET
            name = COALESCE(NULLIF(p_name,''), name),
            goal = COALESCE(p_goal, goal),
            status = COALESCE(NULLIF(UPPER(p_status),''), status),
            start_date = COALESCE(p_start_date, start_date),
            end_date = COALESCE(p_end_date, end_date),
            updated_at = NOW()
        WHERE id = v_id
          AND (p_is_root = TRUE OR partner_id = p_partner_id);
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Sprint not found');
        END IF;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_work_sprint_action(uuid, text, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_work_sprint_action(uuid, text, uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_sprint_action(
    p_sprint_id uuid,
    p_action text,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_sp RECORD;
    v_new_id UUID;
BEGIN
    SELECT * INTO v_sp
    FROM public.platform_work_sprints
    WHERE id = p_sprint_id
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id));
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Sprint not found'); END IF;

    IF LOWER(p_action) = 'delete' THEN
        UPDATE public.platform_work_items SET sprint_id = NULL WHERE sprint_id = p_sprint_id AND (p_is_root = TRUE OR partner_id = p_partner_id);
        DELETE FROM public.platform_work_sprints WHERE id = p_sprint_id AND (p_is_root = TRUE OR partner_id = p_partner_id);
        RETURN jsonb_build_object('success', TRUE);
    ELSIF LOWER(p_action) = 'start' THEN
        UPDATE public.platform_work_sprints SET status = 'active', updated_at = NOW() WHERE id = p_sprint_id AND (p_is_root = TRUE OR partner_id = p_partner_id);
    ELSIF LOWER(p_action) = 'complete' THEN
        UPDATE public.platform_work_sprints SET status = 'completed', updated_at = NOW() WHERE id = p_sprint_id AND (p_is_root = TRUE OR partner_id = p_partner_id);
    ELSIF LOWER(p_action) = 'cancel' THEN
        UPDATE public.platform_work_sprints SET status = 'cancelled', updated_at = NOW() WHERE id = p_sprint_id AND (p_is_root = TRUE OR partner_id = p_partner_id);
    ELSIF LOWER(p_action) = 'duplicate' THEN
        INSERT INTO public.platform_work_sprints (name, goal, status, board_id, start_date, end_date, partner_id, created_by)
        VALUES (v_sp.name || ' (Copy)', v_sp.goal, 'planned', v_sp.board_id, v_sp.start_date, v_sp.end_date, COALESCE(v_sp.partner_id, p_partner_id), p_actor_id)
        RETURNING id INTO v_new_id;
        RETURN jsonb_build_object('success', TRUE, 'id', v_new_id);
    END IF;

    RETURN jsonb_build_object('success', TRUE);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_work_overview(uuid, uuid, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_work_overview(uuid, uuid, uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_overview(
    p_user_id uuid,
    p_board_id uuid DEFAULT NULL::uuid,
    p_sprint_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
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
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
      AND (p_board_id IS NULL OR board_id = p_board_id)
      AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id);

    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', UPPER(item_type), 'count', cnt)), '[]'::jsonb)
    INTO v_by_type
    FROM (
        SELECT COALESCE(item_type, 'TASK') AS item_type, COUNT(*) AS cnt
        FROM public.platform_work_items
        WHERE deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
          AND (p_board_id IS NULL OR board_id = p_board_id)
          AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id)
        GROUP BY COALESCE(item_type, 'TASK')
    ) s;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', COALESCE(category, 'General'), 'count', cnt)), '[]'::jsonb)
    INTO v_by_cat
    FROM (
        SELECT COALESCE(category, 'General') AS category, COUNT(*) AS cnt
        FROM public.platform_work_items
        WHERE deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
          AND (p_board_id IS NULL OR board_id = p_board_id)
          AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id)
        GROUP BY COALESCE(category, 'General')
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
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_work_items(uuid, uuid, text, text, text, text, integer, integer);
DROP FUNCTION IF EXISTS public.fn_platform_compat_work_items(uuid, uuid, text, text, text, text, integer, integer, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_items(
    p_board_id uuid DEFAULT NULL::uuid,
    p_sprint_id uuid DEFAULT NULL::uuid,
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_work_type text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_limit integer DEFAULT 100,
    p_offset integer DEFAULT 0,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_items JSONB;
    v_total INT := 0;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_work_items w
    WHERE w.deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
      AND (p_board_id IS NULL OR w.board_id = p_board_id)
      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
      AND (NULLIF(TRIM(p_search), '') IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
      AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
      AND (NULLIF(TRIM(p_work_type), '') IS NULL OR LOWER(p_work_type) = 'all' OR LOWER(w.item_type) = LOWER(p_work_type))
      AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority));

    SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT jsonb_build_object(
            'id', w.id,
            'item_number', w.item_code,
            'item_code', w.item_code,
            'title', w.title,
            'description', COALESCE(w.description, ''),
            'work_type', UPPER(COALESCE(w.item_type, 'TASK')),
            'priority', UPPER(COALESCE(w.priority, 'MEDIUM')),
            'status', CASE UPPER(COALESCE(w.status, 'TODO'))
                WHEN 'TODO' THEN 'NEW'
                WHEN 'BACKLOG' THEN 'NEW'
                WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                WHEN 'IN_REVIEW' THEN 'RESOLVED'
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
            'board_name', COALESCE(b.name, 'Partner Operations & Delivery'),
            'sprint_id', w.sprint_id,
            'team_id', w.team_id,
            'team_name', t.name,
            'start_date', w.start_date,
            'due_date', w.due_date,
            'is_overdue', (w.due_date IS NOT NULL AND w.due_date < NOW() AND UPPER(w.status) NOT IN ('DONE', 'COMPLETED')),
            'reporter_name', COALESCE(ur.full_name, 'Platform Owner'),
            'assignees', COALESCE(
                CASE
                    WHEN COALESCE(array_length(w.assignee_ids, 1), 0) > 0 THEN (
                        SELECT jsonb_agg(jsonb_build_object('user_id', u2.id, 'full_name', u2.full_name, 'email', u2.email, 'avatar_url', u2.avatar_url))
                        FROM public.platform_users u2
                        WHERE u2.id = ANY(w.assignee_ids)
                          AND u2.deleted_at IS NULL
                          AND (p_is_root = TRUE OR u2.partner_id = p_partner_id)
                    )
                    WHEN w.assignee_id IS NOT NULL AND ua.id IS NOT NULL AND (p_is_root = TRUE OR ua.partner_id = p_partner_id) THEN
                        jsonb_build_array(jsonb_build_object('user_id', ua.id, 'full_name', ua.full_name, 'email', ua.email, 'avatar_url', ua.avatar_url))
                    ELSE '[]'::jsonb
                END, '[]'::jsonb),
            'comment_count', (SELECT COUNT(*) FROM public.platform_work_comments cm WHERE cm.work_item_id = w.id),
            'checklist_total', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id),
            'checklist_completed', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id AND ch.is_completed),
            'labels', COALESCE(to_jsonb(w.tags), '[]'::jsonb),
            'created_at', w.created_at,
            'updated_at', w.updated_at
        ) AS row_obj
        FROM public.platform_work_items w
        LEFT JOIN public.platform_work_boards b ON b.id = w.board_id
        LEFT JOIN public.platform_work_teams t ON t.id = w.team_id
        LEFT JOIN public.platform_users ua ON ua.id = w.assignee_id
        LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
        WHERE w.deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
          AND (NULLIF(TRIM(p_search), '') IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
          AND (NULLIF(TRIM(p_work_type), '') IS NULL OR LOWER(p_work_type) = 'all' OR LOWER(w.item_type) = LOWER(p_work_type))
          AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
        ORDER BY w.rank ASC, w.updated_at DESC
        LIMIT GREATEST(COALESCE(p_limit, 100), 1) OFFSET GREATEST(COALESCE(p_offset, 0), 0)
    ) sub;

    RETURN jsonb_build_object('success', TRUE, 'items', v_items, 'total', v_total);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_work_upsert_item(uuid, jsonb, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_work_upsert_item(uuid, jsonb, uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_upsert_item(
    p_item_id uuid DEFAULT NULL::uuid,
    p_payload jsonb DEFAULT '{}'::jsonb,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := p_item_id;
    v_code TEXT;
    v_default_board UUID;
    v_default_sprint UUID;
    v_actor_plat UUID := public.fn_resolve_platform_user_id(p_actor_id);
    v_board_id UUID;
    v_sprint_id UUID;
    v_team_id UUID;
    v_parent_id UUID;
    v_assignee_id UUID;
    v_assignee_ids UUID[] := ARRAY[]::UUID[];
    v_resolved UUID;
    v_elem TEXT;
    v_raw_status TEXT := UPPER(REPLACE(TRIM(COALESCE(p_payload->>'status', '')), ' ', '_'));
    v_raw_type TEXT := UPPER(TRIM(COALESCE(NULLIF(p_payload->>'work_type',''), p_payload->>'item_type', '')));
    v_raw_prio TEXT := UPPER(TRIM(COALESCE(p_payload->>'priority', '')));
    v_status TEXT;
    v_type TEXT;
    v_prio TEXT;
    v_team_name TEXT := NULLIF(TRIM(COALESCE(p_payload->>'team_name', '')), '');
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
    END IF;

    IF v_id IS NOT NULL AND NOT COALESCE(p_is_root, FALSE) THEN
        IF NOT EXISTS (SELECT 1 FROM public.platform_work_items WHERE id = v_id AND deleted_at IS NULL AND partner_id = p_partner_id) THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found in your organization');
        END IF;
    END IF;

    IF NOT COALESCE(p_is_root, FALSE) THEN
        SELECT id INTO v_default_board FROM public.platform_work_boards WHERE is_active = TRUE AND partner_id = p_partner_id ORDER BY created_at ASC LIMIT 1;
        IF v_default_board IS NULL THEN
            INSERT INTO public.platform_work_boards (id, name, code, description, board_type, is_active, partner_id, created_at)
            VALUES (gen_random_uuid(), 'Partner Operations Board', 'OPS-' || UPPER(SUBSTRING(REPLACE(p_partner_id::text, '-', ''), 1, 6)), 'Tenant delivery & operations board', 'kanban', TRUE, p_partner_id, NOW())
            RETURNING id INTO v_default_board;
        END IF;
        SELECT id INTO v_default_sprint FROM public.platform_work_sprints WHERE LOWER(status) = 'active' AND partner_id = p_partner_id ORDER BY start_date DESC NULLS LAST LIMIT 1;
    ELSE
        SELECT id INTO v_default_board FROM public.platform_work_boards WHERE is_active = TRUE AND partner_id IS NULL ORDER BY created_at ASC LIMIT 1;
        IF v_default_board IS NULL THEN
            SELECT id INTO v_default_board FROM public.platform_work_boards WHERE is_active = TRUE ORDER BY created_at ASC LIMIT 1;
        END IF;
        SELECT id INTO v_default_sprint FROM public.platform_work_sprints WHERE LOWER(status) = 'active' AND (p_partner_id IS NULL OR partner_id = p_partner_id) ORDER BY start_date DESC NULLS LAST LIMIT 1;
    END IF;

    v_board_id := public.fn_safe_uuid(p_payload->>'board_id');
    IF v_board_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.platform_work_boards WHERE id = v_board_id AND (p_is_root = TRUE OR partner_id = p_partner_id)
    ) THEN
        v_board_id := NULL;
    END IF;
    IF p_item_id IS NULL THEN
        v_board_id := COALESCE(v_board_id, v_default_board);
    END IF;

    v_sprint_id := public.fn_safe_uuid(p_payload->>'sprint_id');
    IF v_sprint_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.platform_work_sprints WHERE id = v_sprint_id AND (p_is_root = TRUE OR partner_id = p_partner_id)
    ) THEN
        v_sprint_id := NULL;
    END IF;
    IF p_item_id IS NULL AND v_sprint_id IS NULL THEN
        v_sprint_id := v_default_sprint;
    END IF;

    v_team_id := public.fn_safe_uuid(p_payload->>'team_id');
    IF v_team_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.platform_work_teams WHERE id = v_team_id AND (p_is_root = TRUE OR partner_id = p_partner_id)
    ) THEN
        v_team_id := NULL;
    END IF;
    IF v_team_id IS NULL AND v_team_name IS NOT NULL THEN
        SELECT id INTO v_team_id FROM public.platform_work_teams
        WHERE LOWER(name) = LOWER(v_team_name)
          AND (COALESCE(partner_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(p_partner_id, '00000000-0000-0000-0000-000000000000'::uuid))
        LIMIT 1;
        IF v_team_id IS NULL THEN
            INSERT INTO public.platform_work_teams (id, name, description, team_type, is_active, partner_id)
            VALUES (gen_random_uuid(), v_team_name, 'Auto-created team', 'OPERATIONS', TRUE, p_partner_id)
            RETURNING id INTO v_team_id;
        END IF;
    END IF;

    v_parent_id := public.fn_safe_uuid(p_payload->>'parent_id');
    IF v_parent_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.platform_work_items WHERE id = v_parent_id AND (p_is_root = TRUE OR partner_id = p_partner_id)
    ) THEN
        v_parent_id := NULL;
    END IF;

    IF jsonb_typeof(p_payload->'assignee_ids') = 'array' THEN
        FOR v_elem IN SELECT jsonb_array_elements_text(p_payload->'assignee_ids') LOOP
            v_resolved := public.fn_resolve_platform_user_id(public.fn_safe_uuid(v_elem));
            IF v_resolved IS NOT NULL AND (p_is_root = TRUE OR EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = v_resolved AND pu.partner_id = p_partner_id)) THEN
                IF NOT (v_resolved = ANY(v_assignee_ids)) THEN
                    v_assignee_ids := array_append(v_assignee_ids, v_resolved);
                END IF;
            END IF;
        END LOOP;
    END IF;
    v_resolved := public.fn_resolve_platform_user_id(public.fn_safe_uuid(p_payload->>'assignee_id'));
    IF v_resolved IS NOT NULL AND (p_is_root = TRUE OR EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = v_resolved AND pu.partner_id = p_partner_id)) THEN
        IF NOT (v_resolved = ANY(v_assignee_ids)) THEN
            v_assignee_ids := array_prepend(v_resolved, v_assignee_ids);
        END IF;
    END IF;
    IF COALESCE(array_length(v_assignee_ids, 1), 0) > 0 THEN
        v_assignee_id := v_assignee_ids[1];
    END IF;

    v_status := CASE v_raw_status
        WHEN 'BACKLOG' THEN 'backlog'
        WHEN 'NEW' THEN 'todo'
        WHEN 'TODO' THEN 'todo'
        WHEN 'TO_DO' THEN 'todo'
        WHEN 'OPEN' THEN 'todo'
        WHEN 'ACTIVE' THEN 'in_progress'
        WHEN 'IN_PROGRESS' THEN 'in_progress'
        WHEN 'WORKING' THEN 'in_progress'
        WHEN 'RESOLVED' THEN 'in_review'
        WHEN 'REVIEW' THEN 'in_review'
        WHEN 'IN_REVIEW' THEN 'in_review'
        WHEN 'COMPLETED' THEN 'done'
        WHEN 'DONE' THEN 'done'
        WHEN 'CLOSED' THEN 'done'
        WHEN 'BLOCKED' THEN 'blocked'
        ELSE 'todo'
    END;
    v_type := CASE v_raw_type
        WHEN 'EPIC' THEN 'epic'
        WHEN 'STORY' THEN 'story'
        WHEN 'FEATURE' THEN 'story'
        WHEN 'BUG' THEN 'bug'
        WHEN 'ISSUE' THEN 'incident'
        WHEN 'INCIDENT' THEN 'incident'
        ELSE 'task'
    END;
    v_prio := CASE v_raw_prio
        WHEN 'LOW' THEN 'low'
        WHEN 'HIGH' THEN 'high'
        WHEN 'URGENT' THEN 'critical'
        WHEN 'CRITICAL' THEN 'critical'
        ELSE 'medium'
    END;

    IF v_id IS NULL THEN
        v_id := gen_random_uuid();
        v_code := 'PLAT-' || UPPER(SUBSTRING(REPLACE(v_id::TEXT, '-', '') FROM 1 FOR 6));
        INSERT INTO public.platform_work_items (
            id, item_code, title, description, item_type, status, priority, category, severity,
            board_id, sprint_id, team_id, parent_id, assignee_id, assignee_ids, reporter_id,
            partner_id, story_points, estimated_hours, remaining_hours, progress_percentage, start_date, due_date, tags
        ) VALUES (
            v_id, v_code,
            COALESCE(NULLIF(TRIM(p_payload->>'title'),''), 'Untitled Task'),
            COALESCE(p_payload->>'description',''),
            v_type, v_status, v_prio,
            COALESCE(NULLIF(TRIM(p_payload->>'category'),''), 'Infrastructure'),
            COALESCE(NULLIF(TRIM(p_payload->>'severity'),''), 'Medium'),
            v_board_id, v_sprint_id, v_team_id, v_parent_id,
            v_assignee_id, v_assignee_ids, v_actor_plat, p_partner_id,
            GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'story_points'),''))::NUMERIC, 2)::INT),
            GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'estimated_hours'),''))::DOUBLE PRECISION, 0)),
            GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'remaining_hours'),''))::DOUBLE PRECISION, 0)),
            LEAST(100, GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'progress_percentage'),''))::INT, 0))),
            NULLIF(TRIM(COALESCE(p_payload->>'start_date','')), '')::TIMESTAMPTZ,
            NULLIF(TRIM(COALESCE(p_payload->>'due_date','')), '')::TIMESTAMPTZ,
            CASE WHEN jsonb_typeof(p_payload->'labels') = 'array'
                THEN ARRAY(SELECT jsonb_array_elements_text(p_payload->'labels'))
                ELSE '{}'::text[]
            END
        );
    ELSE
        UPDATE public.platform_work_items SET
            title = COALESCE(NULLIF(TRIM(p_payload->>'title'),''), title),
            description = COALESCE(p_payload->>'description', description),
            item_type = CASE WHEN v_raw_type <> '' THEN v_type ELSE item_type END,
            status = CASE WHEN v_raw_status <> '' THEN v_status ELSE status END,
            priority = CASE WHEN v_raw_prio <> '' THEN v_prio ELSE priority END,
            category = COALESCE(NULLIF(TRIM(p_payload->>'category'),''), category),
            severity = COALESCE(NULLIF(TRIM(p_payload->>'severity'),''), severity),
            board_id = CASE WHEN p_payload ? 'board_id' THEN COALESCE(v_board_id, board_id) ELSE board_id END,
            sprint_id = CASE WHEN p_payload ? 'sprint_id' THEN v_sprint_id ELSE sprint_id END,
            team_id = CASE WHEN (p_payload ? 'team_id' OR p_payload ? 'team_name') THEN COALESCE(v_team_id, team_id) ELSE team_id END,
            parent_id = CASE WHEN p_payload ? 'parent_id' THEN v_parent_id ELSE parent_id END,
            assignee_id = CASE WHEN (p_payload ? 'assignee_id' OR p_payload ? 'assignee_ids') THEN v_assignee_id ELSE assignee_id END,
            assignee_ids = CASE WHEN (p_payload ? 'assignee_id' OR p_payload ? 'assignee_ids') THEN v_assignee_ids ELSE assignee_ids END,
            progress_percentage = COALESCE((NULLIF(TRIM(p_payload->>'progress_percentage'),''))::INT, progress_percentage),
            story_points = COALESCE((NULLIF(TRIM(p_payload->>'story_points'),''))::NUMERIC::INT, story_points),
            estimated_hours = COALESCE((NULLIF(TRIM(p_payload->>'estimated_hours'),''))::DOUBLE PRECISION, estimated_hours),
            remaining_hours = COALESCE((NULLIF(TRIM(p_payload->>'remaining_hours'),''))::DOUBLE PRECISION, remaining_hours),
            actual_hours = COALESCE((NULLIF(TRIM(p_payload->>'actual_hours'),''))::DOUBLE PRECISION, actual_hours),
            due_date = COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'due_date','')),'')::TIMESTAMPTZ, due_date),
            tags = CASE WHEN jsonb_typeof(p_payload->'labels') = 'array'
                THEN ARRAY(SELECT jsonb_array_elements_text(p_payload->'labels'))
                ELSE tags
            END,
            updated_at = NOW()
        WHERE id = v_id AND deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id);
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_work_bulk_update(uuid[], jsonb, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_work_bulk_update(uuid[], jsonb, uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_bulk_update(
    p_item_ids uuid[],
    p_payload jsonb,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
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
    v_sprint_id UUID := public.fn_safe_uuid(p_payload->>'sprint_id');
    v_assignee_id UUID := public.fn_safe_uuid(p_payload->>'assignee_id');
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
    END IF;
    IF v_assignee_id IS NOT NULL AND NOT COALESCE(p_is_root, FALSE) THEN
        IF NOT EXISTS (SELECT 1 FROM public.platform_users WHERE id = v_assignee_id AND partner_id = p_partner_id) THEN
            v_assignee_id := NULL;
        END IF;
    END IF;
    IF v_sprint_id IS NOT NULL AND NOT COALESCE(p_is_root, FALSE) THEN
        IF NOT EXISTS (SELECT 1 FROM public.platform_work_sprints WHERE id = v_sprint_id AND partner_id = p_partner_id) THEN
            v_sprint_id := NULL;
        END IF;
    END IF;

    UPDATE public.platform_work_items
    SET
        status = COALESCE(v_status, status),
        priority = COALESCE(v_priority, priority),
        sprint_id = CASE WHEN p_payload ? 'sprint_id' THEN v_sprint_id ELSE sprint_id END,
        assignee_id = CASE WHEN p_payload ? 'assignee_id' THEN v_assignee_id ELSE assignee_id END,
        updated_at = NOW()
    WHERE id = ANY(p_item_ids)
      AND (p_is_root = TRUE OR partner_id = p_partner_id);
    RETURN jsonb_build_object('success', TRUE);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_work_bulk_delete(uuid[]);
DROP FUNCTION IF EXISTS public.fn_platform_compat_work_bulk_delete(uuid[], uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_bulk_delete(
    p_item_ids uuid[],
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_cnt INT := 0;
    v_scoped_ids UUID[];
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', TRUE, 'deleted_count', 0);
    END IF;

    SELECT ARRAY_AGG(id) INTO v_scoped_ids
    FROM public.platform_work_items
    WHERE id = ANY(p_item_ids)
      AND (p_is_root = TRUE OR partner_id = p_partner_id);

    IF v_scoped_ids IS NULL THEN
        RETURN jsonb_build_object('success', TRUE, 'deleted_count', 0);
    END IF;

    UPDATE public.platform_work_items SET parent_id = NULL WHERE parent_id = ANY(v_scoped_ids);
    DELETE FROM public.platform_work_comments WHERE work_item_id = ANY(v_scoped_ids);
    DELETE FROM public.platform_work_checklists WHERE work_item_id = ANY(v_scoped_ids);
    WITH del AS (
        DELETE FROM public.platform_work_items WHERE id = ANY(v_scoped_ids) RETURNING id
    )
    SELECT COUNT(*) INTO v_cnt FROM del;
    RETURN jsonb_build_object('success', TRUE, 'deleted_count', v_cnt);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_delete_work_item(uuid);
DROP FUNCTION IF EXISTS public.fn_platform_delete_work_item(uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_delete_work_item(
    p_item_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.platform_work_items
        WHERE id = p_item_id AND (p_is_root = TRUE OR partner_id = p_partner_id)
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found');
    END IF;

    UPDATE public.platform_work_items SET parent_id = NULL WHERE parent_id = p_item_id;
    DELETE FROM public.platform_work_comments WHERE work_item_id = p_item_id;
    DELETE FROM public.platform_work_checklists WHERE work_item_id = p_item_id;
    DELETE FROM public.platform_work_items WHERE id = p_item_id AND (p_is_root = TRUE OR partner_id = p_partner_id);
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_work_items(text, text, text, text, uuid, integer, integer, text, text);
DROP FUNCTION IF EXISTS public.fn_platform_list_work_items(text, text, text, text, uuid, integer, integer, text, text, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_list_work_items(
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_item_type text DEFAULT NULL::text,
    p_assignee_id uuid DEFAULT NULL::uuid,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 25,
    p_sort_by text DEFAULT 'updated_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'updated_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_total INT := 0;
    v_items JSONB;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_work_items w
    WHERE w.deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
      AND (p_search IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
      AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
      AND (p_priority IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
      AND (p_item_type IS NULL OR LOWER(p_item_type) = 'all' OR LOWER(w.item_type) = LOWER(p_item_type))
      AND (p_assignee_id IS NULL OR w.assignee_id = p_assignee_id);

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT w.id, w.item_code, w.title, w.description, w.item_type, w.status, w.priority,
               w.assignee_id, ua.full_name AS assignee_name, ua.email AS assignee_email,
               w.reporter_id, ur.full_name AS reporter_name,
               w.target_institute_id, sc.name AS institute_name,
               w.due_date, w.story_points, w.tags, w.created_at, w.updated_at,
               (SELECT COUNT(*) FROM public.platform_work_comments c WHERE c.work_item_id = w.id) AS comments_count
        FROM public.platform_work_items w
        LEFT JOIN public.platform_users ua ON ua.id = w.assignee_id
        LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
        LEFT JOIN public.institutes sc ON sc.id = w.target_institute_id
        WHERE w.deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
          AND (p_search IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
          AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
          AND (p_priority IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
          AND (p_item_type IS NULL OR LOWER(p_item_type) = 'all' OR LOWER(w.item_type) = LOWER(p_item_type))
          AND (p_assignee_id IS NULL OR w.assignee_id = p_assignee_id)
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'item_code' THEN LOWER(COALESCE(w.item_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'item_code' THEN LOWER(COALESCE(w.item_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'title' THEN LOWER(COALESCE(w.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'title' THEN LOWER(COALESCE(w.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'item_type' THEN LOWER(COALESCE(w.item_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'item_type' THEN LOWER(COALESCE(w.item_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'priority' THEN LOWER(COALESCE(w.priority, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'priority' THEN LOWER(COALESCE(w.priority, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(w.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(w.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'assignee_name' THEN LOWER(COALESCE(ua.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'assignee_name' THEN LOWER(COALESCE(ua.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'due_date' THEN w.due_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'due_date' THEN w.due_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'updated_at' THEN w.updated_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'updated_at' THEN w.updated_at END DESC NULLS LAST,
            w.updated_at DESC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_upsert_work_item(uuid, text, text, text, text, text, uuid, uuid, timestamp with time zone, integer, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_upsert_work_item(uuid, text, text, text, text, text, uuid, uuid, timestamp with time zone, integer, uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_work_item(
    p_item_id uuid DEFAULT NULL::uuid,
    p_title text DEFAULT NULL::text,
    p_description text DEFAULT NULL::text,
    p_item_type text DEFAULT 'task'::text,
    p_status text DEFAULT 'todo'::text,
    p_priority text DEFAULT 'medium'::text,
    p_assignee_id uuid DEFAULT NULL::uuid,
    p_target_institute_id uuid DEFAULT NULL::uuid,
    p_due_date timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_story_points integer DEFAULT 2,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_id UUID := COALESCE(p_item_id, gen_random_uuid());
    v_code TEXT;
    v_safe_assignee UUID := NULL;
    v_safe_reporter UUID := NULL;
    v_safe_inst UUID := p_target_institute_id;
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
    END IF;

    IF p_assignee_id IS NOT NULL THEN
        SELECT id INTO v_safe_assignee FROM public.platform_users
        WHERE id = p_assignee_id AND deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id)
        LIMIT 1;
    END IF;
    IF p_actor_id IS NOT NULL THEN
        SELECT id INTO v_safe_reporter FROM public.platform_users WHERE id = p_actor_id LIMIT 1;
    END IF;
    IF v_safe_inst IS NOT NULL AND NOT COALESCE(p_is_root, FALSE) THEN
        IF NOT EXISTS (SELECT 1 FROM public.institutes WHERE id = v_safe_inst AND partner_id = p_partner_id) THEN
            v_safe_inst := NULL;
        END IF;
    END IF;

    IF p_item_id IS NOT NULL THEN
        UPDATE public.platform_work_items
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            description = COALESCE(p_description, description),
            item_type = COALESCE(NULLIF(TRIM(p_item_type), ''), item_type),
            status = COALESCE(NULLIF(TRIM(p_status), ''), status),
            priority = COALESCE(NULLIF(TRIM(p_priority), ''), priority),
            assignee_id = COALESCE(v_safe_assignee, assignee_id),
            target_institute_id = COALESCE(v_safe_inst, target_institute_id),
            due_date = COALESCE(p_due_date, due_date),
            story_points = COALESCE(p_story_points, story_points),
            updated_at = NOW()
        WHERE id = p_item_id AND deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id);
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found');
        END IF;
    ELSE
        IF NULLIF(TRIM(p_title), '') IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Title is required');
        END IF;
        v_code := 'OPS-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', ''), 1, 6));
        INSERT INTO public.platform_work_items (
            id, item_code, title, description, item_type, status, priority,
            assignee_id, reporter_id, target_institute_id, due_date, story_points, partner_id
        )
        VALUES (
            v_id, v_code, TRIM(p_title), p_description,
            COALESCE(p_item_type, 'task'), COALESCE(p_status, 'todo'), COALESCE(p_priority, 'medium'),
            v_safe_assignee, v_safe_reporter, v_safe_inst, p_due_date, COALESCE(p_story_points, 2), p_partner_id
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

-- ---------------------------------------------------------------------------
-- 6. Operations Calendar Strict Partner Isolation
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_list_calendars(uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_list_calendars(uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_list_calendars(
    p_user_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE v_items JSONB;
BEGIN
    IF COALESCE(p_is_root, FALSE) THEN
        IF NOT EXISTS (SELECT 1 FROM public.platform_calendars WHERE deleted_at IS NULL AND partner_id IS NULL) THEN
            INSERT INTO public.platform_calendars (
                name, description, color, type, is_system, is_default, owner_id, visibility, partner_id
            )
            VALUES (
                'Platform Operations Calendar',
                'Default shared operations calendar for platform schedules & milestones',
                '#10B981', 'organization', TRUE, TRUE, p_user_id, 'public', NULL
            );
        END IF;
    ELSIF p_partner_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.platform_calendars WHERE deleted_at IS NULL AND partner_id = p_partner_id) THEN
            INSERT INTO public.platform_calendars (
                name, description, color, type, is_system, is_default, owner_id, visibility, partner_id
            )
            VALUES (
                'Partner Operations Calendar',
                'Default operations calendar for partner schedules & milestones',
                '#10B981', 'organization', TRUE, TRUE, p_user_id, 'shared', p_partner_id
            );
        END IF;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id,
        'institute_id', '',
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
        'event_count', (
            SELECT COUNT(*) FROM public.platform_calendar_events e
            WHERE e.calendar_id = c.id
              AND e.deleted_at IS NULL
              AND (p_is_root = TRUE OR e.partner_id = p_partner_id)
        )
    ) ORDER BY c.is_default DESC, c.is_system DESC, c.name ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_calendars c
    WHERE c.deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND c.partner_id = p_partner_id));

    RETURN v_items;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_create_calendar(jsonb, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_create_calendar(jsonb, uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_create_calendar(
    p_payload jsonb,
    p_user_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE v_id UUID := gen_random_uuid();
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
    END IF;
    INSERT INTO public.platform_calendars (id, name, description, color, type, visibility, owner_id, partner_id)
    VALUES (
        v_id,
        COALESCE(NULLIF(p_payload->>'name',''), 'Custom Calendar'),
        p_payload->>'description',
        COALESCE(NULLIF(p_payload->>'color',''), '#10B981'),
        COALESCE(NULLIF(p_payload->>'type',''), 'custom'),
        COALESCE(NULLIF(p_payload->>'visibility',''), 'shared'),
        p_user_id,
        p_partner_id
    );
    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'data', jsonb_build_object('id', v_id, 'name', COALESCE(p_payload->>'name','Custom Calendar'), 'color', COALESCE(p_payload->>'color','#10B981')));
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_update_calendar(uuid, jsonb, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_update_calendar(uuid, jsonb, uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_update_calendar(
    p_calendar_id uuid,
    p_payload jsonb,
    p_user_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_row RECORD;
BEGIN
    UPDATE public.platform_calendars
    SET name = COALESCE(NULLIF(TRIM(p_payload->>'name'), ''), name),
        description = COALESCE(p_payload->>'description', description),
        color = COALESCE(NULLIF(TRIM(p_payload->>'color'), ''), color),
        type = COALESCE(NULLIF(TRIM(p_payload->>'type'), ''), type),
        visibility = COALESCE(NULLIF(TRIM(p_payload->>'visibility'), ''), visibility),
        is_archived = COALESCE((p_payload->>'is_archived')::BOOLEAN, is_archived)
    WHERE id = p_calendar_id
      AND deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
    RETURNING * INTO v_row;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'CALENDAR_NOT_FOUND', 'error', 'Calendar not found');
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'id', v_row.id,
            'name', v_row.name,
            'description', v_row.description,
            'color', v_row.color,
            'type', v_row.type,
            'visibility', v_row.visibility,
            'is_archived', v_row.is_archived,
            'is_system', v_row.is_system,
            'is_default', v_row.is_default
        )
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_delete_calendar(uuid, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_delete_calendar(uuid, uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_delete_calendar(
    p_calendar_id uuid,
    p_user_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_cal RECORD;
    v_deleted_events INT := 0;
BEGIN
    SELECT id, name, is_system, is_default
    INTO v_cal
    FROM public.platform_calendars
    WHERE id = p_calendar_id
      AND deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'CALENDAR_NOT_FOUND', 'error', 'Calendar not found');
    END IF;

    IF COALESCE(v_cal.is_system, FALSE) OR COALESCE(v_cal.is_default, FALSE) THEN
        RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'System or default calendars cannot be deleted.');
    END IF;

    IF to_regclass('public.live_classes') IS NOT NULL THEN
        DELETE FROM public.live_classes
        WHERE schedule_id IN (
            SELECT id FROM public.platform_calendar_events
            WHERE calendar_id = p_calendar_id AND deleted_at IS NULL
              AND (p_is_root = TRUE OR partner_id = p_partner_id)
        )
        AND COALESCE(is_live, FALSE) = FALSE;
    END IF;

    WITH del_ev AS (
        UPDATE public.platform_calendar_events
        SET deleted_at = NOW(), updated_at = NOW()
        WHERE calendar_id = p_calendar_id AND deleted_at IS NULL
          AND (p_is_root = TRUE OR partner_id = p_partner_id)
        RETURNING 1
    )
    SELECT COUNT(*)::INT INTO v_deleted_events FROM del_ev;

    UPDATE public.platform_calendars
    SET deleted_at = NOW()
    WHERE id = p_calendar_id
      AND (p_is_root = TRUE OR partner_id = p_partner_id);

    RETURN jsonb_build_object(
        'success', TRUE,
        'id', p_calendar_id,
        'name', v_cal.name,
        'deleted_events', v_deleted_events,
        'message', 'Calendar deleted successfully.'
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_list_schedules(timestamp with time zone, timestamp with time zone, uuid[], text);
DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_list_schedules(timestamp with time zone, timestamp with time zone, uuid[], text, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_list_schedules(
    p_start timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_end timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_calendar_ids uuid[] DEFAULT NULL::uuid[],
    p_search text DEFAULT NULL::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_default_cal UUID;
    v_items JSONB;
BEGIN
    SELECT id INTO v_default_cal
    FROM public.platform_calendars
    WHERE is_default = TRUE AND deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
    LIMIT 1;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', e.id,
        'institute_id', '',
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
        'virtual_meeting_provider', COALESCE(
            e.meeting_provider,
            CASE
                WHEN COALESCE(e.meeting_url, '') ILIKE '%/meet/%' OR COALESCE(e.meeting_url, '') ILIKE '%edushamiit%' OR COALESCE(e.meeting_url, '') ILIKE '%shamiit.com/meet%' THEN 'edushamiit'
                WHEN COALESCE(e.meeting_url, '') ILIKE '%meet.google.com%' THEN 'google_meet'
                WHEN COALESCE(e.meeting_url, '') ILIKE '%zoom.us%' THEN 'zoom'
                WHEN COALESCE(e.meeting_url, '') ILIKE '%teams.microsoft.com%' THEN 'teams'
                WHEN COALESCE(e.meeting_url, '') <> '' THEN 'custom'
                ELSE NULL
            END
        ),
        'organizer_id', e.organizer_id,
        'organizer_name', COALESCE(pu.full_name, 'Platform Owner'),
        'created_by', e.organizer_id,
        'visibility', COALESCE(e.visibility, 'shared')
    ) ORDER BY e.start_at ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_calendar_events e
    LEFT JOIN public.platform_users pu ON pu.id = e.organizer_id
    WHERE e.deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND e.partner_id = p_partner_id))
      AND (p_start IS NULL OR e.end_at >= p_start)
      AND (p_end IS NULL OR e.start_at <= p_end)
      AND (p_calendar_ids IS NULL OR COALESCE(e.calendar_id, v_default_cal) = ANY(p_calendar_ids))
      AND (NULLIF(TRIM(p_search), '') IS NULL OR e.title ILIKE '%' || p_search || '%' OR COALESCE(e.description,'') ILIKE '%' || p_search || '%');

    RETURN v_items;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_upsert_schedule(uuid, jsonb, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_upsert_schedule(uuid, jsonb, uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_upsert_schedule(
    p_schedule_id uuid DEFAULT NULL::uuid,
    p_payload jsonb DEFAULT '{}'::jsonb,
    p_user_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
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
    v_cal_id UUID := public.fn_safe_uuid(p_payload->>'calendar_id');
    v_org_id UUID := public.fn_resolve_platform_user_id(p_user_id);
    v_provider TEXT := NULLIF(TRIM(COALESCE(p_payload->>'virtual_meeting_provider', '')), '');
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
    END IF;

    IF COALESCE(p_is_root, FALSE) THEN
        SELECT id INTO v_def_cal FROM public.platform_calendars WHERE is_default = TRUE AND deleted_at IS NULL AND partner_id IS NULL LIMIT 1;
    ELSE
        SELECT id INTO v_def_cal FROM public.platform_calendars WHERE is_default = TRUE AND deleted_at IS NULL AND partner_id = p_partner_id LIMIT 1;
        IF v_def_cal IS NULL THEN
            INSERT INTO public.platform_calendars (name, description, color, type, is_system, is_default, owner_id, visibility, partner_id)
            VALUES ('Partner Operations Calendar', 'Default operations calendar for partner schedules & milestones', '#10B981', 'organization', TRUE, TRUE, p_user_id, 'shared', p_partner_id)
            RETURNING id INTO v_def_cal;
        END IF;
    END IF;

    IF v_cal_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.platform_calendars WHERE id = v_cal_id AND deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id)
    ) THEN
        v_cal_id := v_def_cal;
    END IF;

    v_type := CASE v_raw_type
        WHEN 'meeting' THEN 'meeting'
        WHEN 'live_meeting' THEN 'meeting'
        WHEN 'live_class' THEN 'meeting'
        WHEN 'class' THEN 'meeting'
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
            start_at, end_at, all_day, location, meeting_url, meeting_provider, color_hex, organizer_id, partner_id
        ) VALUES (
            v_id, COALESCE(v_cal_id, v_def_cal),
            COALESCE(NULLIF(TRIM(p_payload->>'title'),''), 'Platform Schedule'),
            p_payload->>'description', v_type,
            COALESCE(NULLIF(TRIM(p_payload->>'category'),''), 'Operations'),
            COALESCE(NULLIF(TRIM(p_payload->>'priority'),''), 'normal'),
            COALESCE(NULLIF(TRIM(p_payload->>'visibility'),''), 'shared'),
            v_status, v_start, v_end,
            COALESCE((p_payload->>'is_all_day')::BOOLEAN, FALSE),
            p_payload->>'location_name',
            NULLIF(TRIM(COALESCE(p_payload->>'virtual_meeting_url','')), ''),
            COALESCE(v_provider, CASE WHEN COALESCE(p_payload->>'virtual_meeting_url','') ILIKE '%/meet/%' THEN 'edushamiit' ELSE NULL END),
            COALESCE(NULLIF(TRIM(p_payload->>'color'),''), '#10B981'),
            v_org_id,
            p_partner_id
        );
    ELSE
        UPDATE public.platform_calendar_events SET
            calendar_id = COALESCE(v_cal_id, calendar_id),
            title = COALESCE(NULLIF(TRIM(p_payload->>'title'),''), title),
            description = COALESCE(p_payload->>'description', description),
            event_type = CASE WHEN v_raw_type <> '' THEN v_type ELSE event_type END,
            category = COALESCE(NULLIF(TRIM(p_payload->>'category'),''), category),
            priority = COALESCE(NULLIF(TRIM(p_payload->>'priority'),''), priority),
            status = CASE WHEN v_raw_status <> '' THEN v_status ELSE status END,
            start_at = COALESCE(v_start, start_at),
            end_at = COALESCE(v_end, end_at),
            all_day = COALESCE((p_payload->>'is_all_day')::BOOLEAN, all_day),
            location = COALESCE(p_payload->>'location_name', location),
            meeting_url = COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'virtual_meeting_url','')), ''), meeting_url),
            meeting_provider = COALESCE(v_provider, meeting_provider),
            color_hex = COALESCE(NULLIF(TRIM(p_payload->>'color'),''), color_hex),
            organizer_id = COALESCE(organizer_id, v_org_id),
            updated_at = NOW()
        WHERE id = v_id AND deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id);
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Schedule not found');
        END IF;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_summary();
DROP FUNCTION IF EXISTS public.fn_platform_compat_cal_summary(uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_summary(
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE v_tot INT := 0; v_today INT := 0; v_up INT := 0;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE start_at::date = CURRENT_DATE),
        COUNT(*) FILTER (WHERE start_at > NOW() AND status <> 'cancelled')
    INTO v_tot, v_today, v_up
    FROM public.platform_calendar_events
    WHERE deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id));
    RETURN jsonb_build_object('total', v_tot, 'today', v_today, 'upcoming', v_up, 'conflicts', 0);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_list_calendar_events(timestamp with time zone, timestamp with time zone, text, text, text, text);
DROP FUNCTION IF EXISTS public.fn_platform_list_calendar_events(timestamp with time zone, timestamp with time zone, text, text, text, text, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_list_calendar_events(
    p_start_at timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_end_at timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_event_type text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'start_at'::text,
    p_sort_dir text DEFAULT 'ASC'::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'start_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', e.id,
            'title', e.title,
            'description', e.description,
            'event_type', e.event_type,
            'status', e.status,
            'start_at', e.start_at,
            'end_at', e.end_at,
            'all_day', e.all_day,
            'target_institute_id', e.target_institute_id,
            'institute_name', sc.name,
            'location', e.location,
            'meeting_url', e.meeting_url,
            'color_hex', e.color_hex,
            'organizer_name', pu.full_name,
            'created_at', e.created_at
        ) ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'title' THEN LOWER(COALESCE(e.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'title' THEN LOWER(COALESCE(e.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'event_type' THEN LOWER(COALESCE(e.event_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'event_type' THEN LOWER(COALESCE(e.event_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(e.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(e.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(sc.name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(sc.name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'start_at' THEN e.start_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'start_at' THEN e.start_at END DESC NULLS LAST,
            e.start_at ASC
        )
        FROM public.platform_calendar_events e
        LEFT JOIN public.institutes sc ON sc.id = e.target_institute_id
        LEFT JOIN public.platform_users pu ON pu.id = e.organizer_id
        WHERE e.deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND e.partner_id = p_partner_id))
          AND (p_start_at IS NULL OR e.end_at >= p_start_at)
          AND (p_end_at IS NULL OR e.start_at <= p_end_at)
          AND (p_event_type IS NULL OR LOWER(p_event_type) = 'all' OR LOWER(e.event_type) = LOWER(p_event_type))
          AND (p_search IS NULL OR e.title ILIKE '%' || p_search || '%' OR COALESCE(e.description, '') ILIKE '%' || p_search || '%')
    ), '[]'::jsonb);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_upsert_calendar_event(uuid, text, text, text, text, timestamp with time zone, timestamp with time zone, boolean, uuid, text, text, text, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_upsert_calendar_event(uuid, text, text, text, text, timestamp with time zone, timestamp with time zone, boolean, uuid, text, text, text, uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_calendar_event(
    p_event_id uuid DEFAULT NULL::uuid,
    p_title text DEFAULT NULL::text,
    p_description text DEFAULT NULL::text,
    p_event_type text DEFAULT 'operations'::text,
    p_status text DEFAULT 'scheduled'::text,
    p_start_at timestamp with time zone DEFAULT now(),
    p_end_at timestamp with time zone DEFAULT (now() + '01:00:00'::interval),
    p_all_day boolean DEFAULT false,
    p_target_institute_id uuid DEFAULT NULL::uuid,
    p_location text DEFAULT NULL::text,
    p_meeting_url text DEFAULT NULL::text,
    p_color_hex text DEFAULT '#10B981'::text,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_id UUID := COALESCE(p_event_id, gen_random_uuid());
    v_safe_actor UUID := NULL;
    v_safe_inst UUID := p_target_institute_id;
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
    END IF;
    IF p_actor_id IS NOT NULL THEN
        SELECT id INTO v_safe_actor FROM public.platform_users WHERE id = p_actor_id LIMIT 1;
    END IF;
    IF v_safe_inst IS NOT NULL AND NOT COALESCE(p_is_root, FALSE) THEN
        IF NOT EXISTS (SELECT 1 FROM public.institutes WHERE id = v_safe_inst AND partner_id = p_partner_id) THEN
            v_safe_inst := NULL;
        END IF;
    END IF;

    IF p_event_id IS NOT NULL THEN
        UPDATE public.platform_calendar_events
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            description = COALESCE(p_description, description),
            event_type = COALESCE(p_event_type, event_type),
            status = COALESCE(p_status, status),
            start_at = COALESCE(p_start_at, start_at),
            end_at = COALESCE(p_end_at, end_at),
            all_day = COALESCE(p_all_day, all_day),
            target_institute_id = COALESCE(v_safe_inst, target_institute_id),
            location = COALESCE(p_location, location),
            meeting_url = COALESCE(p_meeting_url, meeting_url),
            color_hex = COALESCE(NULLIF(TRIM(p_color_hex), ''), color_hex),
            updated_at = NOW()
        WHERE id = p_event_id AND deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id);
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Event not found');
        END IF;
    ELSE
        IF NULLIF(TRIM(p_title), '') IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Event title is required');
        END IF;
        INSERT INTO public.platform_calendar_events (
            id, title, description, event_type, status, start_at, end_at,
            all_day, target_institute_id, location, meeting_url, color_hex, organizer_id, partner_id
        )
        VALUES (
            v_id, TRIM(p_title), p_description, COALESCE(p_event_type, 'operations'),
            COALESCE(p_status, 'scheduled'), COALESCE(p_start_at, NOW()),
            COALESCE(p_end_at, NOW() + INTERVAL '1 hour'), COALESCE(p_all_day, FALSE),
            v_safe_inst, p_location, p_meeting_url, COALESCE(p_color_hex, '#10B981'), v_safe_actor, p_partner_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_delete_calendar_event(uuid);
DROP FUNCTION IF EXISTS public.fn_platform_delete_calendar_event(uuid, uuid, boolean);

CREATE OR REPLACE FUNCTION public.fn_platform_delete_calendar_event(
    p_event_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
    END IF;
    DELETE FROM public.platform_calendar_events
    WHERE id = p_event_id
      AND (p_is_root = TRUE OR partner_id = p_partner_id);
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Event not found'); END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$function$;

COMMIT;
