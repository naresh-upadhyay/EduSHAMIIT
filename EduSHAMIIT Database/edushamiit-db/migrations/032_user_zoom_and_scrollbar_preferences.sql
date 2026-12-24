-- ============================================================================
-- Migration 032: Per-User Desktop Zoom, Horizontal Scrollbar Preferences &
-- Enhanced Scoped Global Command Search (Partner + Institute Admin Portals)
-- ============================================================================

BEGIN;

-- 1. Columns on public.platform_users
ALTER TABLE public.platform_users
    ADD COLUMN IF NOT EXISTS preferred_zoom_scale numeric(4,2) NOT NULL DEFAULT 1.00,
    ADD COLUMN IF NOT EXISTS preferred_hide_horizontal_scrollbar boolean NOT NULL DEFAULT FALSE;

ALTER TABLE public.platform_users
    DROP CONSTRAINT IF EXISTS chk_platform_users_zoom_scale;
ALTER TABLE public.platform_users
    ADD CONSTRAINT chk_platform_users_zoom_scale
    CHECK (preferred_zoom_scale >= 0.50 AND preferred_zoom_scale <= 1.50);

-- 2. Columns on public.profiles
ALTER TABLE public.profiles
    ADD COLUMN IF NOT EXISTS preferred_zoom_scale numeric(4,2) NOT NULL DEFAULT 1.00,
    ADD COLUMN IF NOT EXISTS preferred_hide_horizontal_scrollbar boolean NOT NULL DEFAULT FALSE;

ALTER TABLE public.profiles
    DROP CONSTRAINT IF EXISTS chk_profiles_zoom_scale;
ALTER TABLE public.profiles
    ADD CONSTRAINT chk_profiles_zoom_scale
    CHECK (preferred_zoom_scale >= 0.50 AND preferred_zoom_scale <= 1.50);

-- 3. Update fn_platform_resolve_identity to return zoom & scrollbar preferences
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
        'preferred_zoom_scale', COALESCE(v_user.preferred_zoom_scale, 1.00),
        'preferred_hide_horizontal_scrollbar', COALESCE(v_user.preferred_hide_horizontal_scrollbar, FALSE),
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

-- 4. Update fn_platform_update_profile cleanly with zoom & horizontal scrollbar args
DROP FUNCTION IF EXISTS public.fn_platform_update_profile(
    uuid, text, text, text, text, text, text, text, text, text
);

CREATE OR REPLACE FUNCTION public.fn_platform_update_profile(
    p_user_id uuid,
    p_full_name text DEFAULT NULL::text,
    p_phone text DEFAULT NULL::text,
    p_department text DEFAULT NULL::text,
    p_designation text DEFAULT NULL::text,
    p_bio text DEFAULT NULL::text,
    p_timezone text DEFAULT NULL::text,
    p_language text DEFAULT NULL::text,
    p_preferred_theme text DEFAULT NULL::text,
    p_preferred_primary_color text DEFAULT NULL::text,
    p_preferred_zoom_scale numeric DEFAULT NULL::numeric,
    p_preferred_hide_horizontal_scrollbar boolean DEFAULT NULL::boolean
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_zoom numeric(4,2) := CASE
        WHEN p_preferred_zoom_scale IS NULL THEN NULL
        ELSE ROUND(LEAST(1.50, GREATEST(0.50, p_preferred_zoom_scale))::numeric, 2)
    END;
BEGIN
    UPDATE public.platform_users
    SET full_name = COALESCE(NULLIF(TRIM(p_full_name), ''), full_name),
        phone = COALESCE(p_phone, phone),
        department = COALESCE(p_department, department),
        designation = COALESCE(p_designation, designation),
        bio = COALESCE(p_bio, bio),
        timezone = COALESCE(NULLIF(TRIM(p_timezone), ''), timezone),
        language = COALESCE(NULLIF(TRIM(p_language), ''), language),
        preferred_theme = COALESCE(NULLIF(TRIM(p_preferred_theme), ''), preferred_theme),
        preferred_primary_color = COALESCE(NULLIF(TRIM(p_preferred_primary_color), ''), preferred_primary_color),
        preferred_zoom_scale = COALESCE(v_zoom, preferred_zoom_scale),
        preferred_hide_horizontal_scrollbar = COALESCE(
            p_preferred_hide_horizontal_scrollbar,
            preferred_hide_horizontal_scrollbar
        ),
        updated_at = NOW()
    WHERE id = p_user_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Platform user not found');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'identity', public.fn_platform_resolve_identity(p_user_id));
END;
$function$;

-- 5. Partner Portal Global Command Search SP (strictly partner/scope isolated)
CREATE OR REPLACE FUNCTION public.fn_platform_global_search(
    p_query TEXT,
    p_limit INT DEFAULT 5,
    p_scoped_institute_ids UUID[] DEFAULT NULL,
    p_all_institutes_scope BOOLEAN DEFAULT TRUE,
    p_partner_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_q TEXT := '%' || LOWER(COALESCE(BTRIM(p_query), '')) || '%';
    v_lim INT := GREATEST(1, LEAST(COALESCE(p_limit, 5), 15));
    v_items JSONB := '[]'::JSONB;
    v_part JSONB;
    v_unscoped BOOLEAN := (p_partner_id IS NULL AND COALESCE(p_all_institutes_scope, FALSE));
BEGIN
    IF COALESCE(BTRIM(p_query), '') = '' THEN
        RETURN jsonb_build_object('items', '[]'::JSONB);
    END IF;

    -- 1. Institutes -> /platform/institutes/:id
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::JSONB) INTO v_part
    FROM (
        SELECT
            'institutes' AS category,
            'Institute 360' AS badge,
            'institute' AS entity_type,
            i.id::text AS id,
            i.name AS title,
            COALESCE(i.institute_code, '') ||
                CASE WHEN COALESCE(i.custom_domain, '') <> '' THEN ' • ' || i.custom_domain ELSE '' END ||
                CASE WHEN COALESCE(i.owner_email, '') <> '' THEN ' • ' || i.owner_email ELSE '' END AS subtitle,
            '/platform/institutes/' || i.id::text AS route,
            COALESCE(i.subscription_status, 'active') AS status,
            'platform.institutes.read' AS permission
        FROM public.institutes i
        WHERE i.deleted_at IS NULL
          AND (
              (p_partner_id IS NOT NULL AND i.partner_id = p_partner_id)
              OR (p_partner_id IS NULL AND (v_unscoped OR i.id = ANY(COALESCE(p_scoped_institute_ids, '{}'::UUID[]))))
          )
          AND (
              LOWER(COALESCE(i.name, '')) LIKE v_q
              OR LOWER(COALESCE(i.institute_code, '')) LIKE v_q
              OR LOWER(COALESCE(i.custom_domain, '')) LIKE v_q
              OR LOWER(COALESCE(i.owner_email, '')) LIKE v_q
              OR LOWER(COALESCE(i.owner_name, '')) LIKE v_q
          )
        ORDER BY i.created_at DESC NULLS LAST
        LIMIT v_lim
    ) t;
    v_items := v_items || v_part;

    -- 2. Custom Domains -> /platform/domains
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::JSONB) INTO v_part
    FROM (
        SELECT
            'domains' AS category,
            'Custom Domain' AS badge,
            'domain' AS entity_type,
            d.id::text AS id,
            d.domain AS title,
            COALESCE(i.name, 'Unassigned') || ' • DNS: ' || COALESCE(d.dns_status, 'pending') || ' • SSL: ' || COALESCE(d.tls_status, 'pending') AS subtitle,
            '/platform/domains?institute_id=' || COALESCE(d.institute_id::text, '') AS route,
            COALESCE(d.dns_status, 'pending') AS status,
            'platform.domains.read' AS permission
        FROM public.institute_domains d
        LEFT JOIN public.institutes i ON i.id = d.institute_id
        WHERE (
              (p_partner_id IS NOT NULL AND i.partner_id = p_partner_id)
              OR (p_partner_id IS NULL AND (v_unscoped OR d.institute_id = ANY(COALESCE(p_scoped_institute_ids, '{}'::UUID[]))))
          )
          AND (
              LOWER(COALESCE(d.domain, '')) LIKE v_q
              OR LOWER(COALESCE(i.name, '')) LIKE v_q
          )
        ORDER BY d.created_at DESC NULLS LAST
        LIMIT v_lim
    ) t;
    v_items := v_items || v_part;

    -- 3. Platform Team Users -> /platform/users
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::JSONB) INTO v_part
    FROM (
        SELECT
            'users' AS category,
            CASE WHEN u.is_platform_owner THEN 'Platform Owner' ELSE 'Partner Staff' END AS badge,
            'platform_user' AS entity_type,
            u.id::text AS id,
            COALESCE(NULLIF(u.full_name, ''), u.email) AS title,
            u.email || CASE WHEN COALESCE(u.designation, '') <> '' THEN ' • ' || u.designation ELSE '' END AS subtitle,
            '/platform/users' AS route,
            COALESCE(u.status, 'active') AS status,
            'platform.users.read' AS permission
        FROM public.platform_users u
        WHERE u.deleted_at IS NULL
          AND (
              (p_partner_id IS NOT NULL AND u.partner_id = p_partner_id)
              OR (p_partner_id IS NULL)
          )
          AND (
              LOWER(COALESCE(u.full_name, '')) LIKE v_q
              OR LOWER(COALESCE(u.email, '')) LIKE v_q
              OR LOWER(COALESCE(u.designation, '')) LIKE v_q
              OR LOWER(COALESCE(u.department, '')) LIKE v_q
          )
        ORDER BY u.created_at DESC NULLS LAST
        LIMIT v_lim
    ) t;
    v_items := v_items || v_part;

    -- 4. Platform Roles -> /platform/roles
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::JSONB) INTO v_part
    FROM (
        SELECT
            'roles' AS category,
            COALESCE(r.role_type, 'ROLE') AS badge,
            'role' AS entity_type,
            r.id::text AS id,
            COALESCE(NULLIF(r.display_name, ''), r.name, r.code) AS title,
            COALESCE(r.code, '') || CASE WHEN COALESCE(r.description, '') <> '' THEN ' • ' || LEFT(r.description, 80) ELSE '' END AS subtitle,
            '/platform/roles' AS route,
            CASE WHEN COALESCE(r.is_active, TRUE) THEN 'active' ELSE 'inactive' END AS status,
            'platform.roles.read' AS permission
        FROM public.platform_roles r
        WHERE (
              (p_partner_id IS NOT NULL AND (r.partner_id = p_partner_id OR r.partner_id IS NULL))
              OR (p_partner_id IS NULL)
          )
          AND (
              LOWER(COALESCE(r.name, '')) LIKE v_q
              OR LOWER(COALESCE(r.display_name, '')) LIKE v_q
              OR LOWER(COALESCE(r.code, '')) LIKE v_q
          )
        ORDER BY r.hierarchy_level ASC NULLS LAST
        LIMIT v_lim
    ) t;
    v_items := v_items || v_part;

    -- 5. Platform Work Items -> /platform/work/list
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::JSONB) INTO v_part
    FROM (
        SELECT
            'work' AS category,
            UPPER(COALESCE(w.priority, 'MEDIUM')) AS badge,
            'work_item' AS entity_type,
            w.id::text AS id,
            COALESCE(NULLIF(w.item_code, '') || ' — ', '') || w.title AS title,
            INITCAP(REPLACE(COALESCE(w.item_type, 'task'), '_', ' ')) || ' • ' || UPPER(COALESCE(w.status, 'todo')) AS subtitle,
            '/platform/work/list' AS route,
            COALESCE(w.status, 'todo') AS status,
            NULL::TEXT AS permission
        FROM public.platform_work_items w
        WHERE w.deleted_at IS NULL
          AND (
              (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id)
              OR (p_partner_id IS NULL)
          )
          AND (
              LOWER(COALESCE(w.title, '')) LIKE v_q
              OR LOWER(COALESCE(w.item_code, '')) LIKE v_q
              OR LOWER(COALESCE(w.category, '')) LIKE v_q
          )
        ORDER BY w.updated_at DESC NULLS LAST
        LIMIT v_lim
    ) t;
    v_items := v_items || v_part;

    -- 6. Platform Lookup Keys -> /platform/lookups
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::JSONB) INTO v_part
    FROM (
        SELECT
            'lookups' AS category,
            'Lookup Key' AS badge,
            'lookup' AS entity_type,
            lk.id::text AS id,
            lk.key_name AS title,
            lk.key_code || CASE WHEN COALESCE(lk.description, '') <> '' THEN ' • ' || LEFT(lk.description, 80) ELSE '' END AS subtitle,
            '/platform/lookups' AS route,
            COALESCE(lk.status, 'active') AS status,
            NULL::TEXT AS permission
        FROM public.platform_lookup_keys lk
        WHERE lk.deleted_at IS NULL
          AND (
              LOWER(COALESCE(lk.key_name, '')) LIKE v_q
              OR LOWER(COALESCE(lk.key_code, '')) LIKE v_q
              OR LOWER(COALESCE(lk.description, '')) LIKE v_q
          )
        ORDER BY lk.key_name ASC
        LIMIT v_lim
    ) t;
    v_items := v_items || v_part;

    RETURN jsonb_build_object('items', v_items);
END;
$$;

-- 6. Enhance fn_global_search_scoped for Institute Admin & Staff Portals
CREATE OR REPLACE FUNCTION public.fn_global_search_scoped(
    p_query text,
    p_institute_id uuid DEFAULT NULL::uuid,
    p_is_super_admin boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_q TEXT := '%' || TRIM(COALESCE(p_query, '')) || '%';
    v_res JSONB := '[]'::jsonb;
    v_unscoped BOOLEAN := (p_institute_id IS NULL AND p_is_super_admin);
BEGIN
    IF TRIM(COALESCE(p_query, '')) = '' THEN
        RETURN '[]'::jsonb;
    END IF;

    -- 1. Users (Students, Teachers, Staff, Admins)
    SELECT v_res || COALESCE(jsonb_agg(jsonb_build_object(
        'id', u.id::text,
        'title', COALESCE(NULLIF(TRIM(u.full_name), ''), u.email),
        'type', 'user',
        'category', 'People & Users',
        'badge', INITCAP(REPLACE(COALESCE(u.role, 'user'), '_', ' ')),
        'subtitle', COALESCE(u.email, '') ||
            CASE WHEN COALESCE(u.employee_id::text, '') <> '' THEN ' • ID ' || u.employee_id::text
                 WHEN COALESCE(u.roll_number::text, '') <> '' THEN ' • Roll ' || u.roll_number::text ELSE '' END,
        'route', CASE WHEN LOWER(COALESCE(u.role, '')) = 'student' THEN '/admin/users?role=student' ELSE '/admin/users' END
    )), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT id, full_name, email, role, employee_id, roll_number
        FROM public.profiles
        WHERE (full_name ILIKE v_q OR email ILIKE v_q OR COALESCE(employee_id::text, '') ILIKE v_q OR COALESCE(roll_number::text, '') ILIKE v_q)
          AND (v_unscoped OR institute_id = p_institute_id)
        ORDER BY updated_at DESC NULLS LAST
        LIMIT 8
    ) u;

    -- 2. Work Items & Assignments
    SELECT v_res || COALESCE(jsonb_agg(jsonb_build_object(
        'id', w.id::text,
        'title', COALESCE(NULLIF(w.item_number, '') || ' — ', '') || w.title,
        'type', 'work',
        'category', 'Work Items',
        'badge', UPPER(COALESCE(w.priority, 'MEDIUM')),
        'subtitle', INITCAP(REPLACE(COALESCE(w.work_type, 'task'), '_', ' ')) || ' • ' || UPPER(COALESCE(w.status, 'todo')),
        'route', '/admin/work'
    )), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT id, item_number, title, work_type, priority, status
        FROM public.work_items
        WHERE deleted_at IS NULL
          AND (title ILIKE v_q OR COALESCE(item_number, '') ILIKE v_q OR COALESCE(category, '') ILIKE v_q)
          AND (v_unscoped OR institute_id = p_institute_id)
        ORDER BY updated_at DESC NULLS LAST
        LIMIT 5
    ) w;

    -- 3. LMS Courses
    SELECT v_res || COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id::text,
        'title', c.title,
        'type', 'course',
        'category', 'Courses & LMS',
        'badge', COALESCE(c.course_code, 'COURSE'),
        'subtitle', 'Status: ' || INITCAP(COALESCE(c.publication_status, c.status, 'active')),
        'route', '/admin/lms'
    )), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT id, title, course_code, publication_status, status
        FROM public.courses
        WHERE deleted_at IS NULL
          AND (title ILIKE v_q OR COALESCE(course_code, '') ILIKE v_q OR COALESCE(short_description, '') ILIKE v_q)
          AND (v_unscoped OR institute_id = p_institute_id)
        ORDER BY updated_at DESC NULLS LAST
        LIMIT 5
    ) c;

    -- 4. Notices & Announcements
    SELECT v_res || COALESCE(jsonb_agg(jsonb_build_object(
        'id', n.id::text,
        'title', n.title,
        'type', 'notice',
        'category', 'Notices',
        'badge', UPPER(COALESCE(n.priority, 'NORMAL')),
        'subtitle', COALESCE(n.category, 'Notice') || ' • ' || COALESCE(n.status, 'published'),
        'route', '/admin/notices'
    )), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT id, title, category, priority, status
        FROM public.notices
        WHERE deleted_at IS NULL
          AND (title ILIKE v_q OR COALESCE(content, '') ILIKE v_q)
          AND (v_unscoped OR institute_id = p_institute_id)
        ORDER BY created_at DESC NULLS LAST
        LIMIT 5
    ) n;

    -- 5. Support & Contact Queries
    SELECT v_res || COALESCE(jsonb_agg(jsonb_build_object(
        'id', q.id::text,
        'title', COALESCE(NULLIF(q.subject, ''), q.full_name, 'Ticket'),
        'type', 'ticket',
        'category', 'Support Tickets',
        'badge', COALESCE(q.reference_number, UPPER(COALESCE(q.priority, 'NORMAL'))),
        'subtitle', COALESCE(q.full_name, '') || ' • ' || UPPER(COALESCE(q.status, 'open')),
        'route', '/admin/contact-queries'
    )), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT id, subject, full_name, reference_number, priority, status
        FROM public.contact_queries
        WHERE (COALESCE(subject, '') ILIKE v_q OR COALESCE(full_name, '') ILIKE v_q OR COALESCE(reference_number, '') ILIKE v_q OR COALESCE(email, '') ILIKE v_q)
          AND (v_unscoped OR institute_id = p_institute_id)
        ORDER BY created_at DESC NULLS LAST
        LIMIT 5
    ) q;

    -- 6. Institutes (when scoped institute matches)
    SELECT v_res || COALESCE(jsonb_agg(jsonb_build_object(
        'id', s.id::text,
        'title', s.name,
        'type', 'institute',
        'category', 'Institute',
        'badge', COALESCE(s.institute_code, 'INST'),
        'subtitle', 'Status: ' || COALESCE(s.subscription_status, 'active'),
        'route', '/admin/dashboard'
    )), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT id, name, institute_code, subscription_status
        FROM public.institutes
        WHERE deleted_at IS NULL
          AND (name ILIKE v_q OR COALESCE(institute_code, '') ILIKE v_q)
          AND (v_unscoped OR id = p_institute_id)
        LIMIT 3
    ) s;

    -- 7. Audit Logs (Recent actions)
    SELECT v_res || COALESCE(jsonb_agg(jsonb_build_object(
        'id', a.id::text,
        'title', COALESCE(NULLIF(TRIM(a.action), ''), 'Action'),
        'type', 'system',
        'category', 'Audit Activity',
        'badge', COALESCE(a.module, 'System'),
        'subtitle', COALESCE(a.user_name, 'System') || ' in ' || COALESCE(a.module, 'System'),
        'route', '/admin/audit-log'
    )), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT id, action, user_name, module
        FROM public.audit_logs
        WHERE (action ILIKE v_q OR module ILIKE v_q OR user_name ILIKE v_q)
          AND (v_unscoped OR institute_id = p_institute_id)
        ORDER BY created_at DESC
        LIMIT 4
    ) a;

    RETURN v_res;
END;
$function$;

COMMIT;
