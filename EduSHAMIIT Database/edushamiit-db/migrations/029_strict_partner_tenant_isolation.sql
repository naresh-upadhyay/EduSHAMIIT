-- ============================================================================
-- Migration 029: Strict Partner-Level Tenant Isolation for EduSHAMIIT Partners
-- ============================================================================
-- Ensures every Partner organization running on a custom domain (e.g.
-- new.printperch.com) sees and mutates ONLY its own platform users, institutes,
-- domains, roles, audit logs, announcements, work items, calendars, and sessions.
-- Global/root system owners (partner_id IS NULL AND is_platform_owner = TRUE)
-- retain global cross-partner visibility.
-- ============================================================================

-- 1. Add partner_id UUID column + indexes to all partner-scoped platform tables
DO $$
DECLARE
    v_tbl TEXT;
    v_tables TEXT[] := ARRAY[
        'platform_users',
        'institutes',
        'platform_roles',
        'platform_audit_logs',
        'platform_announcements',
        'platform_work_items',
        'platform_work_teams',
        'platform_work_boards',
        'platform_work_sprints',
        'platform_calendars',
        'platform_calendar_events',
        'platform_login_history',
        'platform_admin_sessions'
    ];
BEGIN
    FOREACH v_tbl IN ARRAY v_tables LOOP
        IF to_regclass('public.' || v_tbl) IS NOT NULL THEN
            EXECUTE format('ALTER TABLE public.%I ADD COLUMN IF NOT EXISTS partner_id UUID;', v_tbl);
            EXECUTE format('CREATE INDEX IF NOT EXISTS idx_%I_partner_id ON public.%I (partner_id);', v_tbl, v_tbl);
        END IF;
    END LOOP;
END $$;

-- 2. Backfill platform_users.partner_id from federated_partner_users (excluding root sys admin)
UPDATE public.platform_users pu
SET partner_id = sub.partner_id,
    all_institutes_scope = FALSE,
    updated_at = NOW()
FROM (
    SELECT DISTINCT ON (fpu.platform_user_id)
        fpu.platform_user_id,
        fpu.partner_id
    FROM public.federated_partner_users fpu
    WHERE fpu.platform_user_id <> '00000000-0000-0000-0000-000000000001'::uuid
    ORDER BY fpu.platform_user_id, fpu.updated_at DESC NULLS LAST
) sub
WHERE pu.id = sub.platform_user_id
  AND pu.partner_id IS NULL
  AND pu.id <> '00000000-0000-0000-0000-000000000001'::uuid;

-- Ensure root system admin stays global (partner_id IS NULL)
UPDATE public.platform_users
SET partner_id = NULL,
    all_institutes_scope = TRUE
WHERE id = '00000000-0000-0000-0000-000000000001'::uuid;

-- 3. Deduplicate stale primary_domain bindings in federated_partners
-- Keep only the most recently updated row for each normalized primary_domain
WITH ranked AS (
    SELECT id,
           ROW_NUMBER() OVER (
               PARTITION BY LOWER(TRIM(primary_domain))
               ORDER BY updated_at DESC NULLS LAST, id DESC
           ) AS rn
    FROM public.federated_partners
    WHERE NULLIF(TRIM(COALESCE(primary_domain, '')), '') IS NOT NULL
)
UPDATE public.federated_partners fp
SET primary_domain = NULL,
    updated_at = NOW()
FROM ranked r
WHERE fp.id = r.id
  AND r.rn > 1;

-- 4. Update fn_platform_resolve_identity to return partner_id & is_root_platform_owner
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
        FROM public.platform_permissions;
    ELSE
        SELECT COALESCE(ARRAY_AGG(DISTINCT rp.permission_key), ARRAY[]::text[])
        INTO v_perms
        FROM public.platform_user_roles pur
        JOIN public.platform_roles r ON r.id = pur.role_id AND r.is_active = TRUE
        JOIN public.platform_role_permissions rp ON rp.role_id = r.id AND rp.effect = 'allow'
        WHERE pur.platform_user_id = p_user_id
          AND pur.is_active = TRUE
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

-- 5. Strict partner-scoped fn_platform_list_users
DROP FUNCTION IF EXISTS public.fn_platform_list_users(text, text, text, text, text);
CREATE OR REPLACE FUNCTION public.fn_platform_list_users(
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_role_code text DEFAULT NULL::text,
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
    v_res JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', pu.id,
        'email', pu.email,
        'full_name', pu.full_name,
        'phone', pu.phone,
        'department', pu.department,
        'designation', pu.designation,
        'status', pu.status,
        'is_platform_owner', pu.is_platform_owner,
        'partner_id', pu.partner_id,
        'mfa_enabled', pu.mfa_enabled,
        'mfa_enforced', pu.mfa_enforced,
        'all_institutes_scope', pu.all_institutes_scope,
        'last_login_at', pu.last_login_at,
        'last_login_ip', pu.last_login_ip,
        'created_at', pu.created_at,
        'roles', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('id', r.id, 'code', r.code, 'display_name', r.display_name, 'is_system_owner', r.is_system_owner))
            FROM public.platform_user_roles pur
            JOIN public.platform_roles r ON r.id = pur.role_id
            WHERE pur.platform_user_id = pu.id AND pur.is_active = TRUE
        ), '[]'::jsonb),
        'scoped_institutes', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'institute_code', s.institute_code))
            FROM public.platform_user_institute_scopes uss
            JOIN public.institutes s ON s.id = uss.institute_id
            WHERE uss.platform_user_id = pu.id
              AND (p_is_root = TRUE OR p_partner_id IS NULL OR s.partner_id = p_partner_id)
        ), '[]'::jsonb),
        'active_sessions_count', (
            SELECT COUNT(*) FROM public.platform_admin_sessions pas
            WHERE pas.platform_user_id = pu.id AND pas.is_active = TRUE AND pas.expires_at > NOW()
        )
    ) ORDER BY
        CASE WHEN v_sd = 'ASC' AND v_sb = 'full_name' THEN LOWER(COALESCE(pu.full_name, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'full_name' THEN LOWER(COALESCE(pu.full_name, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'email' THEN LOWER(COALESCE(pu.email, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'email' THEN LOWER(COALESCE(pu.email, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'department' THEN LOWER(COALESCE(pu.department, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'department' THEN LOWER(COALESCE(pu.department, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(pu.status, '')) END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(pu.status, '')) END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'last_login_at' THEN pu.last_login_at END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'last_login_at' THEN pu.last_login_at END DESC NULLS LAST,
        CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN pu.created_at END ASC NULLS LAST,
        CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN pu.created_at END DESC NULLS LAST,
        pu.is_platform_owner DESC, pu.created_at DESC
    ), '[]'::jsonb)
    INTO v_res
    FROM public.platform_users pu
    WHERE pu.deleted_at IS NULL
      AND (
          (p_is_root = TRUE AND p_partner_id IS NULL)
          OR (
              p_partner_id IS NOT NULL
              AND pu.id <> '00000000-0000-0000-0000-000000000001'::uuid
              AND (
                  pu.partner_id = p_partner_id
                  OR EXISTS (
                      SELECT 1 FROM public.federated_partner_users fpu
                      WHERE fpu.platform_user_id = pu.id AND fpu.partner_id = p_partner_id
                  )
              )
          )
      )
      AND (
          NULLIF(TRIM(p_search), '') IS NULL
          OR pu.full_name ILIKE '%' || TRIM(p_search) || '%'
          OR pu.email ILIKE '%' || TRIM(p_search) || '%'
      )
      AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(pu.status) = LOWER(p_status))
      AND (
          NULLIF(TRIM(p_role_code), '') IS NULL
          OR LOWER(p_role_code) = 'all'
          OR EXISTS (
              SELECT 1 FROM public.platform_user_roles pur
              JOIN public.platform_roles r ON r.id = pur.role_id
              WHERE pur.platform_user_id = pu.id AND pur.is_active = TRUE AND UPPER(r.code) = UPPER(p_role_code)
          )
      );
    RETURN v_res;
END;
$function$;

-- 6. Strict partner-scoped fn_platform_compat_users_list (also filters deleted_at IS NULL)
DROP FUNCTION IF EXISTS public.fn_platform_compat_users_list(text, text, text, text, integer, integer);
CREATE OR REPLACE FUNCTION public.fn_platform_compat_users_list(
    p_q text DEFAULT NULL::text,
    p_role text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_department text DEFAULT NULL::text,
    p_limit integer DEFAULT 200,
    p_offset integer DEFAULT 0,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_items JSONB;
    v_org_name TEXT := 'EduSHAMIIT Cloud';
BEGIN
    IF p_partner_id IS NOT NULL THEN
        SELECT COALESCE(NULLIF(TRIM(fp.company_name), ''), 'Partner Portal')
        INTO v_org_name
        FROM public.federated_partners fp
        WHERE fp.id = p_partner_id
        LIMIT 1;
        IF v_org_name IS NULL THEN
            v_org_name := 'Partner Portal';
        END IF;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', pu.id,
        'full_name', pu.full_name,
        'email', pu.email,
        'phone', COALESCE(pu.phone, ''),
        'avatar_url', pu.avatar_url,
        'role', COALESCE(r_top.name, 'platform_support'),
        'role_code', COALESCE(r_top.code, 'PLATFORM_SUPPORT'),
        'role_display', COALESCE(r_top.display_name, 'Platform Support'),
        'department', COALESCE(pu.department, 'Platform Administration'),
        'designation', COALESCE(pu.designation, 'Platform Staff'),
        'status', CASE WHEN LOWER(pu.status) = 'active' THEN 'Active' WHEN LOWER(pu.status) = 'locked' THEN 'Locked' ELSE 'Inactive' END,
        'is_active', (LOWER(pu.status) = 'active'),
        'is_platform_owner', COALESCE(pu.is_platform_owner, FALSE),
        'partner_id', COALESCE(p_partner_id, pu.partner_id),
        'institute_id', COALESCE(p_partner_id::text, pu.partner_id::text, ''),
        'institute_name', COALESCE(fp_u.company_name, v_org_name),
        'mfa_enabled', COALESCE(pu.mfa_enabled, FALSE),
        'last_login_at', pu.last_login_at,
        'created_at', pu.created_at
    ) ORDER BY pu.created_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_users pu
    LEFT JOIN public.federated_partners fp_u ON fp_u.id = COALESCE(p_partner_id, pu.partner_id)
    LEFT JOIN LATERAL (
        SELECT r.id, r.name, r.code, r.display_name
        FROM public.platform_user_roles pur
        JOIN public.platform_roles r ON r.id = pur.role_id
        WHERE pur.platform_user_id = pu.id AND pur.is_active = TRUE
        ORDER BY r.hierarchy_level ASC
        LIMIT 1
    ) r_top ON TRUE
    WHERE pu.deleted_at IS NULL
      AND (
          (p_is_root = TRUE AND p_partner_id IS NULL)
          OR (
              p_partner_id IS NOT NULL
              AND pu.id <> '00000000-0000-0000-0000-000000000001'::uuid
              AND (
                  pu.partner_id = p_partner_id
                  OR EXISTS (
                      SELECT 1 FROM public.federated_partner_users fpu
                      WHERE fpu.platform_user_id = pu.id AND fpu.partner_id = p_partner_id
                  )
              )
          )
      )
      AND (NULLIF(TRIM(p_q), '') IS NULL OR pu.full_name ILIKE '%' || p_q || '%' OR pu.email ILIKE '%' || p_q || '%' OR COALESCE(pu.department,'') ILIKE '%' || p_q || '%')
      AND (NULLIF(TRIM(p_role), '') IS NULL OR LOWER(p_role) = 'all' OR LOWER(COALESCE(r_top.name, '')) = LOWER(p_role) OR LOWER(COALESCE(r_top.code, '')) = LOWER(p_role))
      AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(pu.status) = LOWER(p_status))
      AND (NULLIF(TRIM(p_department), '') IS NULL OR LOWER(p_department) = 'all' OR LOWER(COALESCE(pu.department, '')) = LOWER(p_department))
    LIMIT COALESCE(p_limit, 200) OFFSET COALESCE(p_offset, 0);

    RETURN v_items;
END;
$function$;

-- 7. Strict partner-scoped fn_platform_compat_users_bulk
DROP FUNCTION IF EXISTS public.fn_platform_compat_users_bulk(uuid, uuid[], text, text, text, boolean);
CREATE OR REPLACE FUNCTION public.fn_platform_compat_users_bulk(
    p_actor_id uuid,
    p_user_ids uuid[],
    p_status text DEFAULT NULL::text,
    p_department text DEFAULT NULL::text,
    p_role text DEFAULT NULL::text,
    p_delete boolean DEFAULT false,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_role_id UUID;
    v_uid UUID;
    v_allowed_ids UUID[];
BEGIN
    IF p_user_ids IS NULL OR array_length(p_user_ids, 1) IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'No users specified');
    END IF;

    SELECT ARRAY_AGG(pu.id) INTO v_allowed_ids
    FROM public.platform_users pu
    WHERE pu.id = ANY(p_user_ids)
      AND pu.deleted_at IS NULL
      AND (
          (p_is_root = TRUE AND p_partner_id IS NULL)
          OR (
              p_partner_id IS NOT NULL
              AND pu.id <> '00000000-0000-0000-0000-000000000001'::uuid
              AND (
                  pu.partner_id = p_partner_id
                  OR EXISTS (
                      SELECT 1 FROM public.federated_partner_users fpu
                      WHERE fpu.platform_user_id = pu.id AND fpu.partner_id = p_partner_id
                  )
              )
          )
      );

    IF v_allowed_ids IS NULL OR array_length(v_allowed_ids, 1) IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'No authorized users found in your organization');
    END IF;

    IF p_delete THEN
        UPDATE public.platform_users
        SET status = 'disabled', updated_at = NOW()
        WHERE id = ANY(v_allowed_ids) AND id <> p_actor_id;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    IF NULLIF(TRIM(p_status), '') IS NOT NULL THEN
        UPDATE public.platform_users
        SET status = CASE LOWER(TRIM(p_status)) WHEN 'active' THEN 'active' WHEN 'locked' THEN 'locked' ELSE 'disabled' END,
            updated_at = NOW()
        WHERE id = ANY(v_allowed_ids);
    END IF;

    IF NULLIF(TRIM(p_department), '') IS NOT NULL THEN
        UPDATE public.platform_users SET department = p_department, updated_at = NOW()
        WHERE id = ANY(v_allowed_ids);
    END IF;

    IF NULLIF(TRIM(p_role), '') IS NOT NULL THEN
        SELECT id INTO v_role_id FROM public.platform_roles
        WHERE (LOWER(name) = LOWER(p_role) OR LOWER(code) = LOWER(p_role))
          AND (partner_id IS NULL OR partner_id = p_partner_id OR p_is_root = TRUE)
        LIMIT 1;
        IF v_role_id IS NOT NULL THEN
            FOREACH v_uid IN ARRAY v_allowed_ids LOOP
                DELETE FROM public.platform_user_roles WHERE platform_user_id = v_uid;
                INSERT INTO public.platform_user_roles (platform_user_id, role_id, assigned_by)
                VALUES (v_uid, v_role_id, p_actor_id)
                ON CONFLICT DO NOTHING;
            END LOOP;
        END IF;
    END IF;

    RETURN jsonb_build_object('success', TRUE);
END;
$function$;

-- 8. Strict partner-scoped fn_platform_list_institutes
DROP FUNCTION IF EXISTS public.fn_platform_list_institutes(text, text, text, text, timestamp with time zone, timestamp with time zone, text, text, integer, integer, uuid);
CREATE OR REPLACE FUNCTION public.fn_platform_list_institutes(
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_subscription_status text DEFAULT NULL::text,
    p_plan_code text DEFAULT NULL::text,
    p_reg_from timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_reg_to timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'desc'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 20,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_all_institutes BOOLEAN := FALSE;
    v_actor_partner_id UUID := p_partner_id;
    v_is_root BOOLEAN := FALSE;
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 20), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 20), 1), 200);
    v_total BIGINT := 0;
    v_items JSONB := '[]'::jsonb;
BEGIN
    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(all_institutes_scope, FALSE),
               COALESCE(v_actor_partner_id, partner_id),
               (COALESCE(is_platform_owner, FALSE) AND COALESCE(v_actor_partner_id, partner_id) IS NULL)
        INTO v_all_institutes, v_actor_partner_id, v_is_root
        FROM public.platform_users WHERE id = p_actor_id LIMIT 1;
    ELSIF p_partner_id IS NULL THEN
        v_is_root := TRUE;
        v_all_institutes := TRUE;
    END IF;

    WITH scoped AS (
        SELECT
            s.id,
            s.name,
            s.institute_code,
            s.institute_email,
            s.phone,
            s.address,
            s.board,
            s.logo_url,
            s.custom_domain,
            s.owner_name,
            s.owner_email,
            s.partner_id,
            COALESCE(ss.status, s.subscription_status, 'active') AS status,
            COALESCE(ss.plan_code, s.subscription_tier, 'premium') AS plan_code,
            COALESCE(sp.name, INITCAP(COALESCE(ss.plan_code, s.subscription_tier, 'Premium'))) AS plan_name,
            ss.billing_cycle,
            ss.current_period_start,
            ss.current_period_end,
            ss.grace_period_ends_at,
            s.max_students,
            s.suspended_reason,
            s.suspended_at,
            s.created_at,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND LOWER(p.role) = 'student' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS students_count,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND LOWER(p.role) = 'teacher' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS teachers_count,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS total_users_count,
            COALESCE(su.file_storage_mb + su.db_size_mb, 0) AS storage_used_mb
        FROM public.institutes s
        LEFT JOIN public.institute_subscriptions ss ON ss.institute_id = s.id
        LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
        LEFT JOIN public.institute_storage_usage su ON su.institute_id = s.id
        WHERE s.deleted_at IS NULL
          AND (
              (v_is_root = TRUE AND v_actor_partner_id IS NULL)
              OR (v_actor_partner_id IS NOT NULL AND s.partner_id = v_actor_partner_id)
          )
          AND (
              v_is_root = TRUE
              OR v_actor_partner_id IS NOT NULL
              OR v_all_institutes = TRUE
              OR EXISTS (
                  SELECT 1 FROM public.platform_user_institute_scopes uss
                  WHERE uss.platform_user_id = p_actor_id AND uss.institute_id = s.id
              )
          )
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR s.name ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.institute_code, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.owner_email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.institute_email, '') ILIKE '%' || TRIM(p_search) || '%'
          )
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(COALESCE(ss.status, s.subscription_status, 'active')) = LOWER(p_status))
          AND (NULLIF(TRIM(p_subscription_status), '') IS NULL OR LOWER(p_subscription_status) = 'all' OR LOWER(COALESCE(ss.status, s.subscription_status, 'active')) = LOWER(p_subscription_status))
          AND (NULLIF(TRIM(p_plan_code), '') IS NULL OR LOWER(p_plan_code) = 'all' OR LOWER(COALESCE(ss.plan_code, s.subscription_tier, '')) = LOWER(p_plan_code))
          AND (p_reg_from IS NULL OR s.created_at >= p_reg_from)
          AND (p_reg_to IS NULL OR s.created_at <= p_reg_to)
    )
    SELECT
        (SELECT COUNT(*) FROM scoped),
        COALESCE((
            SELECT jsonb_agg(row_to_json(paged))
            FROM (
                SELECT *
                FROM scoped
                ORDER BY
                    CASE WHEN LOWER(p_sort_by) = 'name' AND LOWER(p_sort_dir) = 'asc' THEN name END ASC,
                    CASE WHEN LOWER(p_sort_by) = 'name' AND LOWER(p_sort_dir) <> 'asc' THEN name END DESC,
                    CASE WHEN LOWER(p_sort_by) = 'students_count' AND LOWER(p_sort_dir) = 'asc' THEN students_count END ASC,
                    CASE WHEN LOWER(p_sort_by) = 'students_count' AND LOWER(p_sort_dir) <> 'asc' THEN students_count END DESC,
                    CASE WHEN LOWER(p_sort_by) = 'status' AND LOWER(p_sort_dir) = 'asc' THEN status END ASC,
                    CASE WHEN LOWER(p_sort_by) = 'status' AND LOWER(p_sort_dir) <> 'asc' THEN status END DESC,
                    CASE WHEN LOWER(p_sort_dir) = 'asc' THEN created_at END ASC,
                    created_at DESC
                LIMIT v_limit OFFSET v_offset
            ) paged
        ), '[]'::jsonb)
    INTO v_total, v_items;

    RETURN jsonb_build_object(
        'items', v_items,
        'total', v_total,
        'page', GREATEST(COALESCE(p_page, 1), 1),
        'page_size', v_limit
    );
END;
$function$;

-- 9. Strict partner-scoped fn_platform_register_institute_and_invite
DROP FUNCTION IF EXISTS public.fn_platform_register_institute_and_invite(text, text, text, text, text, text, text, text, text, text, text, text, jsonb, jsonb, jsonb, text, uuid);
CREATE OR REPLACE FUNCTION public.fn_platform_register_institute_and_invite(
    p_name text,
    p_institute_code text,
    p_address text,
    p_phone text,
    p_institute_email text,
    p_board text,
    p_admin_name text,
    p_admin_email text,
    p_admin_phone text,
    p_plan_code text,
    p_billing_cycle text,
    p_custom_domain text,
    p_branding jsonb,
    p_academic_config jsonb,
    p_feature_overrides jsonb,
    p_invitation_token_hash text,
    p_actor_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_institute_id UUID := gen_random_uuid();
    v_partner_id UUID := p_partner_id;
    v_plan RECORD;
    v_sub_id UUID;
    v_status TEXT;
    v_period_end TIMESTAMPTZ;
    v_trial_end TIMESTAMPTZ := NULL;
    v_inv_id UUID;
    v_clean_code TEXT;
    v_clean_domain TEXT;
    v_clean_owner_email TEXT;
    v_conflict_id UUID;
    v_conflict_active BOOLEAN;
    v_conflict_deleted TIMESTAMPTZ;
    v_conflict_status TEXT;
    v_domain_res JSONB;
    v_ov JSONB;
BEGIN
    IF v_partner_id IS NULL AND p_actor_id IS NOT NULL THEN
        SELECT pu.partner_id INTO v_partner_id FROM public.platform_users pu WHERE pu.id = p_actor_id LIMIT 1;
    END IF;

    IF NULLIF(TRIM(p_name), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Institute name is required');
    END IF;
    IF EXISTS (
        SELECT 1 FROM public.institutes
        WHERE LOWER(TRIM(name)) = LOWER(TRIM(p_name))
          AND deleted_at IS NULL
          AND ((v_partner_id IS NULL AND partner_id IS NULL) OR partner_id = v_partner_id)
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'An institute with this name already exists in your organization');
    END IF;

    v_clean_owner_email := LOWER(TRIM(COALESCE(p_admin_email, '')));
    IF v_clean_owner_email = '' OR v_clean_owner_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'A valid primary admin email is required');
    END IF;

    v_clean_code := COALESCE(NULLIF(UPPER(TRIM(p_institute_code)), ''), 'INS-' || UPPER(SUBSTRING(REPLACE(v_institute_id::text, '-', '') FROM 1 FOR 6)));
    IF EXISTS (SELECT 1 FROM public.institutes WHERE UPPER(TRIM(institute_code)) = v_clean_code AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'Institute code already exists');
    END IF;

    v_clean_domain := NULLIF(LOWER(REGEXP_REPLACE(REGEXP_REPLACE(SPLIT_PART(SPLIT_PART(REGEXP_REPLACE(TRIM(COALESCE(p_custom_domain, '')), '^https?://', '', 'i'), '/', 1), '?', 1), ':\d+$', ''), '\.+$', '')), '');
    IF v_clean_domain IS NOT NULL THEN
        IF v_clean_domain !~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$' THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Enter a valid custom domain (e.g. portal.institute.edu)');
        END IF;
        SELECT d.id, d.is_active, s.deleted_at, LOWER(COALESCE(s.subscription_status, 'active'))
        INTO v_conflict_id, v_conflict_active, v_conflict_deleted, v_conflict_status
        FROM public.institute_domains d
        LEFT JOIN public.institutes s ON s.id = d.institute_id
        WHERE LOWER(TRIM(d.domain)) = v_clean_domain
        LIMIT 1;
        IF v_conflict_id IS NOT NULL
           AND COALESCE(v_conflict_active, FALSE) IS TRUE
           AND v_conflict_deleted IS NULL
           AND COALESCE(v_conflict_status, 'active') NOT IN ('terminated', 'cancelled', 'archived') THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', format('Domain "%s" is already bound to another active institution', v_clean_domain));
        END IF;
    END IF;

    SELECT * INTO v_plan FROM public.subscription_plans WHERE LOWER(code) = LOWER(COALESCE(p_plan_code, 'premium')) LIMIT 1;
    IF NOT FOUND THEN
        SELECT * INTO v_plan FROM public.subscription_plans WHERE COALESCE(plan_type, 'erp') = 'erp' ORDER BY sort_order NULLS LAST LIMIT 1;
    END IF;
    IF NOT FOUND THEN
        SELECT * INTO v_plan FROM public.subscription_plans ORDER BY sort_order NULLS LAST LIMIT 1;
    END IF;

    IF LOWER(COALESCE(p_billing_cycle, 'trial')) = 'trial' THEN
        v_status := 'trial';
        v_trial_end := NOW() + make_interval(days => GREATEST(COALESCE(v_plan.trial_days, 14), 1));
        v_period_end := v_trial_end;
    ELSIF LOWER(p_billing_cycle) = 'monthly' THEN
        v_status := 'active';
        v_period_end := NOW() + INTERVAL '30 days';
    ELSE
        v_status := 'active';
        v_period_end := NOW() + INTERVAL '365 days';
    END IF;

    INSERT INTO public.institutes (
        id, name, institute_code, institute_email, address, phone, board, custom_domain,
        branding, academic_config, subscription_status, subscription_tier,
        subscription_start_date, subscription_end_date, max_students,
        owner_name, owner_email, activated_at, created_by, partner_id
    )
    VALUES (
        v_institute_id, TRIM(p_name), v_clean_code, NULLIF(TRIM(p_institute_email), ''), p_address, p_phone,
        COALESCE(NULLIF(TRIM(p_board), ''), 'CBSE'), v_clean_domain,
        COALESCE(p_branding, '{}'::jsonb), COALESCE(p_academic_config, '{}'::jsonb),
        v_status, COALESCE(v_plan.code, 'premium'), NOW(), v_period_end,
        COALESCE(v_plan.max_students, 500), TRIM(p_admin_name), v_clean_owner_email,
        NOW(), p_actor_id, v_partner_id
    );

    INSERT INTO public.institute_subscriptions (
        institute_id, plan_id, plan_code, billing_cycle, status,
        trial_starts_at, trial_ends_at, current_period_start, current_period_end,
        grace_period_days, unit_price, created_by
    )
    VALUES (
        v_institute_id, v_plan.id, COALESCE(v_plan.code, 'premium'),
        COALESCE(LOWER(p_billing_cycle), 'trial'), v_status,
        CASE WHEN v_status = 'trial' THEN NOW() ELSE NULL END, v_trial_end,
        NOW(), v_period_end, COALESCE(v_plan.grace_period_days, 7),
        CASE WHEN LOWER(p_billing_cycle) = 'monthly' THEN COALESCE(v_plan.price_per_month, 0) ELSE COALESCE(v_plan.price_per_year, 0) END,
        p_actor_id
    )
    RETURNING id INTO v_sub_id;

    INSERT INTO public.institute_storage_usage (institute_id, quota_mb)
    VALUES (v_institute_id, COALESCE(v_plan.max_storage_mb, 5120))
    ON CONFLICT (institute_id) DO NOTHING;

    IF v_clean_domain IS NOT NULL THEN
        v_domain_res := public.fn_platform_domain_upsert(
            v_institute_id,
            v_clean_domain,
            'admin',
            TRUE,
            TRUE,
            TRUE,
            p_actor_id,
            NULL
        );
        IF COALESCE((v_domain_res->>'success')::BOOLEAN, FALSE) IS FALSE THEN
            RAISE EXCEPTION USING MESSAGE = COALESCE(v_domain_res->>'error', 'Invalid or conflicting custom domain'), ERRCODE = 'P0001';
        END IF;
    END IF;

    IF p_feature_overrides IS NOT NULL AND jsonb_typeof(p_feature_overrides) = 'array' THEN
        FOR v_ov IN SELECT * FROM jsonb_array_elements(p_feature_overrides) LOOP
            INSERT INTO public.institute_feature_overrides (institute_id, feature_key, is_enabled, limit_override, reason, updated_by)
            VALUES (
                v_institute_id,
                v_ov->>'feature_key',
                (v_ov->>'is_enabled')::boolean,
                NULLIF(v_ov->>'limit_override', '')::int,
                COALESCE(v_ov->>'reason', 'Initial onboarding configuration'),
                p_actor_id
            )
            ON CONFLICT (institute_id, feature_key) DO UPDATE SET
                is_enabled = EXCLUDED.is_enabled,
                limit_override = EXCLUDED.limit_override;
        END LOOP;
    END IF;

    INSERT INTO public.institute_admin_invitations (
        institute_id, email, full_name, phone, role_name, invitation_token_hash, expires_at, invited_by
    )
    VALUES (
        v_institute_id, v_clean_owner_email, TRIM(p_admin_name), p_admin_phone, 'admin',
        p_invitation_token_hash, NOW() + INTERVAL '72 hours', p_actor_id
    )
    RETURNING id INTO v_inv_id;

    INSERT INTO public.subscription_events (institute_id, subscription_id, event_type, new_plan, new_status, actor_id, reason)
    VALUES (v_institute_id, v_sub_id, 'created', COALESCE(v_plan.code, 'premium'), v_status, p_actor_id, 'Institute registered & activation invite issued');

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', v_institute_id,
        'institute_code', v_clean_code,
        'subscription_id', v_sub_id,
        'invitation_id', v_inv_id,
        'status', v_status,
        'partner_id', v_partner_id
    );
EXCEPTION
    WHEN SQLSTATE 'P0001' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', SQLERRM);
END;
$function$;

-- 10. Strict partner-scoped fn_platform_domains_list
DROP FUNCTION IF EXISTS public.fn_platform_domains_list(uuid, text, text);
CREATE OR REPLACE FUNCTION public.fn_platform_domains_list(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_domains JSONB;
    v_institutes JSONB;
    v_stats JSONB;
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_status, ''))), '');
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb ORDER BY t.is_primary DESC, t.created_at DESC), '[]'::jsonb)
    INTO v_domains
    FROM (
        SELECT
            d.id,
            d.institute_id,
            s.name AS institute_name,
            s.institute_code,
            s.logo_url AS institute_logo_url,
            s.subscription_status,
            d.domain,
            d.portal_type,
            d.is_primary,
            d.enforce_https,
            d.is_active,
            d.verification_token,
            d.dns_status,
            d.tls_status,
            d.last_checked_at,
            d.last_resolved_ips,
            d.last_resolved_cname,
            d.last_error,
            d.verified_at,
            d.created_at,
            d.updated_at
        FROM public.institute_domains d
        JOIN public.institutes s ON s.id = d.institute_id
        WHERE s.deleted_at IS NULL
          AND ((p_is_root = TRUE AND p_partner_id IS NULL) OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
          AND (p_institute_id IS NULL OR d.institute_id = p_institute_id)
          AND (
              v_search IS NULL
              OR LOWER(d.domain) LIKE '%' || v_search || '%'
              OR LOWER(s.name) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(s.institute_code, '')) LIKE '%' || v_search || '%'
          )
          AND (
              v_status IS NULL
              OR v_status = 'all'
              OR LOWER(d.dns_status) = v_status
          )
    ) t;

    SELECT jsonb_build_object(
        'total', COUNT(*),
        'verified', COUNT(*) FILTER (WHERE d.dns_status = 'verified'),
        'pending', COUNT(*) FILTER (WHERE d.dns_status = 'pending'),
        'error', COUNT(*) FILTER (WHERE d.dns_status = 'error'),
        'https_active', COUNT(*) FILTER (WHERE d.tls_status = 'active'),
        'institutes_with_domains', COUNT(DISTINCT d.institute_id)
    )
    INTO v_stats
    FROM public.institute_domains d
    JOIN public.institutes s ON s.id = d.institute_id
    WHERE s.deleted_at IS NULL
      AND ((p_is_root = TRUE AND p_partner_id IS NULL) OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', s.id,
        'name', s.name,
        'institute_code', s.institute_code,
        'subscription_status', s.subscription_status,
        'custom_domain', s.custom_domain,
        'logo_url', s.logo_url
    ) ORDER BY s.name ASC), '[]'::jsonb)
    INTO v_institutes
    FROM public.institutes s
    WHERE s.deleted_at IS NULL
      AND ((p_is_root = TRUE AND p_partner_id IS NULL) OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id));

    RETURN jsonb_build_object(
        'domains', v_domains,
        'institutes', v_institutes,
        'stats', v_stats
    );
END;
$function$;

-- 11. Partner-scoped role user counts in fn_platform_list_roles & fn_platform_compat_roles_list
DROP FUNCTION IF EXISTS public.fn_platform_list_roles(text, text);
CREATE OR REPLACE FUNCTION public.fn_platform_list_roles(
    p_sort_by text DEFAULT 'hierarchy_level'::text,
    p_sort_dir text DEFAULT 'ASC'::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'hierarchy_level');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    RETURN jsonb_build_object(
        'roles', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', r.id,
                'code', r.code,
                'name', r.name,
                'display_name', r.display_name,
                'description', r.description,
                'hierarchy_level', r.hierarchy_level,
                'is_system_owner', r.is_system_owner,
                'is_system_role', r.is_system_role,
                'is_active', r.is_active,
                'partner_id', r.partner_id,
                'users_count', (
                    SELECT COUNT(*) FROM public.platform_user_roles pur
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
                'permissions_count', (SELECT COUNT(*) FROM public.platform_role_permissions rp WHERE rp.role_id = r.id AND rp.effect = 'allow'),
                'allowed_keys', COALESCE((SELECT jsonb_agg(rp.permission_key) FROM public.platform_role_permissions rp WHERE rp.role_id = r.id AND rp.effect = 'allow'), '[]'::jsonb)
            ) ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'code' THEN LOWER(COALESCE(r.code, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'code' THEN LOWER(COALESCE(r.code, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('display_name', 'name') THEN LOWER(COALESCE(r.display_name, r.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('display_name', 'name') THEN LOWER(COALESCE(r.display_name, r.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'hierarchy_level' THEN COALESCE(r.hierarchy_level, 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'hierarchy_level' THEN COALESCE(r.hierarchy_level, 0) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'is_active' THEN (CASE WHEN r.is_active THEN 1 ELSE 0 END) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'is_active' THEN (CASE WHEN r.is_active THEN 1 ELSE 0 END) END DESC NULLS LAST,
                r.hierarchy_level ASC, r.code ASC
            )
            FROM public.platform_roles r
            WHERE (r.partner_id IS NULL OR (p_is_root = TRUE AND p_partner_id IS NULL) OR r.partner_id = p_partner_id)
        ), '[]'::jsonb),
        'catalog', COALESCE((
            SELECT jsonb_agg(row_to_json(p) ORDER BY p.display_order, p.permission_key)
            FROM public.platform_permissions p
        ), '[]'::jsonb)
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_compat_roles_list(text, text, text, integer);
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
        'default_scope', COALESCE(r.default_scope, 'PLATFORM'),
        'inherit_permissions', COALESCE(r.inherit_permissions, TRUE),
        'level', r.hierarchy_level,
        'is_system', r.is_system_role,
        'is_custom', (NOT r.is_system_owner),
        'partner_id', r.partner_id,
        'status', CASE WHEN r.is_active THEN 'Active' ELSE 'Inactive' END,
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
        'child_roles_count', (SELECT COUNT(*)::int FROM public.platform_roles rc WHERE rc.parent_role_id = r.id AND rc.is_active AND (rc.partner_id IS NULL OR rc.partner_id = p_partner_id OR (p_is_root = TRUE AND p_partner_id IS NULL))),
        'direct_permissions_count', (SELECT COUNT(*)::int FROM public.platform_role_permissions prp WHERE prp.role_id = r.id AND prp.effect = 'allow'),
        'effective_permissions_count', (SELECT COUNT(*)::int FROM public.platform_role_permissions prp WHERE prp.role_id = r.id AND prp.effect = 'allow'),
        'parent_role_id', r.parent_role_id,
        'parent_role_name', p.name,
        'parent_role_display_name', p.display_name,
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
    LEFT JOIN public.platform_roles p ON p.id = r.parent_role_id
    WHERE (r.partner_id IS NULL OR (p_is_root = TRUE AND p_partner_id IS NULL) OR r.partner_id = p_partner_id)
      AND (NULLIF(TRIM(p_q), '') IS NULL OR r.display_name ILIKE '%' || p_q || '%' OR r.name ILIKE '%' || p_q || '%' OR r.code ILIKE '%' || p_q || '%')
      AND (NULLIF(TRIM(p_role_type), '') IS NULL OR UPPER(p_role_type) = 'ALL' OR UPPER(COALESCE(r.role_type, CASE WHEN r.is_system_role THEN 'SYSTEM' ELSE 'CUSTOM' END)) = UPPER(p_role_type))
      AND (NULLIF(TRIM(p_status), '') IS NULL OR p_status = 'All Status' OR (LOWER(p_status) = 'active' AND r.is_active) OR (LOWER(p_status) = 'inactive' AND NOT r.is_active))
      AND (p_level IS NULL OR p_level <= 0 OR r.hierarchy_level = p_level);

    RETURN v_items;
END;
$function$;
