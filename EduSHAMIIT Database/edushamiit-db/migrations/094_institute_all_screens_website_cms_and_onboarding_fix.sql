-- Migration 094: Ensure All New & Existing Institutes Have Full Access to All Institute Screens
-- (Including Website CMS, My Approvals, System Config, Lookups, AI Insights, Audit Logs, etc.)
-- Fixes:
--   1. Register missing institute modules ('website_cms', 'approvals') in public.modules and remove stray e2e rows.
--   2. Grant INSTITUTION_ADMIN ('admin'), DIRECTOR, and ACADEMIC_ADMIN ('principal') all non-platform-only
--      ADMIN permissions (both live is_draft=FALSE and draft is_draft=TRUE), including missing CRUD .read keys
--      and all 24 Website CMS + 5 Approvals permissions.
--   3. Bump app_roles.perm_version so RBAC caches invalidate immediately across API workers.
--   4. Upgrade fn_rbac_get_effective_permissions to normalize role aliases ('institute_admin',
--      'institution_admin', 'school_admin' -> 'admin') and keep core modules + website_cms + approvals
--      visible unless explicitly toggled FALSE on the institute.
--   5. Upgrade fn_cms_ensure_default_permissions and fn_cms_check_permission so all institute admin
--      role aliases work seamlessly in Website CMS.
--   6. Add fn_get_default_institute_module_toggles() and integrate full module + website CMS seeding into
--      fn_onboard_create_institute_record, fn_platform_register_institute_and_invite,
--      fn_platform_accept_institute_invitation, and fn_provision_institute_private_workspace.
--   7. Backfill module_toggles, fn_website_seed_defaults, and fn_cms_ensure_default_permissions for ALL
--      existing non-deleted institutes.

-- 1. Register missing institute modules in public.modules & remove leftover e2e_mod test rows
DELETE FROM public.modules
WHERE id LIKE 'e2e\_mod\_%' ESCAPE '\';

INSERT INTO public.modules (
    id, name, description, icon, screens, endpoints, is_enabled, category, type, version, developed_by
)
VALUES
(
    'website_cms',
    'Website CMS',
    'Institutional public website builder, pages, news & events CMS, media library, navigation, forms, themes, and SEO suite',
    'web',
    '["/admin/website","/admin/website/pages","/admin/website/builder","/admin/website/content","/admin/website/news-events/announcements","/admin/website/news-events/announcement-categories","/admin/website/news-events/announcement-details","/admin/website/news-events/achievements","/admin/website/news-events/achievement-categories","/admin/website/news-events/achievement-levels","/admin/website/news-events/achievement-gallery","/admin/website/news-events/achievement-settings","/admin/website/media","/admin/website/navigation","/admin/website/theme","/admin/website/forms","/admin/website/seo","/admin/website/settings"]'::jsonb,
    '["/api/admin/website"]'::jsonb,
    TRUE,
    'System Administration & Dev',
    'Feature',
    'v1.0.0',
    'Institute ERP Team'
),
(
    'approvals',
    'My Approvals',
    'Centralized institute workflow approvals, leave/expense/admission/content sign-offs',
    'approval',
    '["/admin/approvals"]'::jsonb,
    '["/api/approvals"]'::jsonb,
    TRUE,
    'Executive Hub',
    'Feature',
    'v1.0.0',
    'Institute ERP Team'
)
ON CONFLICT (id) DO UPDATE SET
    name = EXCLUDED.name,
    description = EXCLUDED.description,
    screens = EXCLUDED.screens,
    endpoints = EXCLUDED.endpoints,
    is_enabled = TRUE,
    category = EXCLUDED.category,
    updated_at = NOW();

-- Ensure every non-platform institute module in public.modules is enabled
UPDATE public.modules
SET is_enabled = TRUE,
    updated_at = NOW()
WHERE id NOT IN ('infra_monitor', 'institutes_tenants', 'modules_mgmt', 'platform', 'vault_secrets')
  AND is_enabled IS DISTINCT FROM TRUE;


-- 2. Complete RBAC Role Permissions for INSTITUTION_ADMIN, DIRECTOR, and ACADEMIC_ADMIN
-- Note: Platform-only modules ('infra_monitor', 'platform', 'vault_secrets', 'institutes_tenants', 'modules_mgmt')
-- remain restricted to Platform Owner / Root Super Admin.
DO $$
DECLARE
    v_role_id UUID;
BEGIN
    SELECT id INTO v_role_id FROM public.app_roles WHERE code = 'INSTITUTION_ADMIN' LIMIT 1;
    IF v_role_id IS NOT NULL THEN
        INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
        SELECT
            v_role_id,
            c.permission_key,
            'allow',
            CASE
                WHEN 'INSTITUTE' = ANY(c.available_scopes) THEN 'INSTITUTE'
                ELSE COALESCE(c.available_scopes[1], 'INSTITUTE')
            END,
            v_draft
        FROM public.rbac_permission_catalog c
        CROSS JOIN (VALUES (FALSE), (TRUE)) AS d(v_draft)
        WHERE c.portal = 'ADMIN'
          AND c.module_id NOT IN ('infra_monitor', 'platform', 'vault_secrets', 'institutes_tenants', 'modules_mgmt')
        ON CONFLICT (role_id, permission_key, is_draft) DO UPDATE SET
            effect = 'allow',
            scope_level = EXCLUDED.scope_level,
            updated_at = NOW();
    END IF;

    -- Also ensure DIRECTOR and ACADEMIC_ADMIN ('principal') have full Website CMS, Approvals, AI Insights,
    -- Audit Logs .read, and Dashboard .read permissions.
    FOR v_role_id IN
        SELECT id FROM public.app_roles WHERE code IN ('DIRECTOR', 'ACADEMIC_ADMIN')
    LOOP
        INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
        SELECT
            v_role_id,
            c.permission_key,
            'allow',
            CASE
                WHEN 'INSTITUTE' = ANY(c.available_scopes) THEN 'INSTITUTE'
                ELSE COALESCE(c.available_scopes[1], 'INSTITUTE')
            END,
            v_draft
        FROM public.rbac_permission_catalog c
        CROSS JOIN (VALUES (FALSE), (TRUE)) AS d(v_draft)
        WHERE c.portal = 'ADMIN'
          AND (
              c.module_id IN ('website_cms', 'approvals', 'ai_insights')
              OR c.permission_key IN ('audit_logs.screen.main.read', 'dashboard.screen.main.read')
          )
        ON CONFLICT (role_id, permission_key, is_draft) DO UPDATE SET
            effect = 'allow',
            scope_level = EXCLUDED.scope_level,
            updated_at = NOW();
    END LOOP;
END $$;

UPDATE public.app_roles
SET perm_version = COALESCE(perm_version, 1) + 1,
    updated_at = NOW()
WHERE code IN ('INSTITUTION_ADMIN', 'DIRECTOR', 'ACADEMIC_ADMIN', 'SUPER_ADMIN', 'CAMPUS_ADMIN', 'DEPT_HEAD');


-- 3. Upgrade fn_rbac_get_effective_permissions with role alias normalization & core module visibility
CREATE OR REPLACE FUNCTION public.fn_rbac_get_effective_permissions(
    p_user_id uuid DEFAULT NULL::uuid,
    p_institute_id uuid DEFAULT NULL::uuid,
    p_role_name text DEFAULT NULL::text,
    p_role_id uuid DEFAULT NULL::uuid,
    p_use_draft boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_prof_role TEXT := NULL;
    v_prof_role_id UUID := NULL;
    v_prof_institute_id UUID := NULL;
    v_raw_role TEXT := NULL;
    v_norm_role TEXT := NULL;
    v_role RECORD;
    v_eff_institute UUID := p_institute_id;
    v_institute_toggles JSONB := '{}'::jsonb;
    v_is_root BOOLEAN := FALSE;
    v_allowed TEXT[] := ARRAY[]::text[];
    v_denied TEXT[] := ARRAY[]::text[];
    v_scopes JSONB := '{}'::jsonb;
    v_screens TEXT[] := ARRAY[]::text[];
    v_tabs TEXT[] := ARRAY[]::text[];
    v_features TEXT[] := ARRAY[]::text[];
    v_routes TEXT[] := ARRAY[]::text[];
    v_crud JSONB := '{}'::jsonb;
    v_perm_version INT := 1;
    v_role_found BOOLEAN := FALSE;
BEGIN
    IF p_user_id IS NOT NULL THEN
        SELECT institute_id, role, role_id
        INTO v_prof_institute_id, v_prof_role, v_prof_role_id
        FROM public.profiles
        WHERE id = p_user_id
        LIMIT 1;
        v_eff_institute := COALESCE(p_institute_id, v_prof_institute_id);
    END IF;

    IF p_role_id IS NOT NULL THEN
        SELECT * INTO v_role FROM public.app_roles WHERE id = p_role_id LIMIT 1;
        v_role_found := FOUND;
    ELSIF v_prof_role_id IS NOT NULL THEN
        SELECT * INTO v_role FROM public.app_roles WHERE id = v_prof_role_id LIMIT 1;
        v_role_found := FOUND;
    END IF;

    v_raw_role := LOWER(BTRIM(COALESCE(p_role_name, v_prof_role, '')));
    v_norm_role := CASE v_raw_role
        WHEN 'institute_admin' THEN 'admin'
        WHEN 'institution_admin' THEN 'admin'
        WHEN 'school_admin' THEN 'admin'
        WHEN 'superadmin' THEN 'super_admin'
        ELSE v_raw_role
    END;

    IF NOT v_role_found AND v_raw_role <> '' THEN
        SELECT * INTO v_role
        FROM public.app_roles r
        WHERE (
            LOWER(r.name) = v_norm_role
            OR LOWER(r.code) = v_raw_role
            OR LOWER(r.code) = v_norm_role
        )
          AND (r.institute_id = v_eff_institute OR r.institute_id IS NULL)
        ORDER BY (r.institute_id IS NOT NULL) DESC, (LOWER(r.name) = v_norm_role) DESC
        LIMIT 1;
        v_role_found := FOUND;
    END IF;

    IF NOT v_role_found THEN
        RETURN jsonb_build_object(
            'role_id', NULL,
            'role_name', COALESCE(p_role_name, v_prof_role, 'unknown'),
            'is_system_root', FALSE,
            'portal_access', ARRAY['ADMIN']::text[],
            'default_scope', 'SELF',
            'perm_version', 1,
            'allowed_keys', '[]'::jsonb,
            'denied_keys', '[]'::jsonb,
            'scopes_by_key', '{}'::jsonb,
            'screens', '[]'::jsonb,
            'tabs', '[]'::jsonb,
            'features', '[]'::jsonb,
            'routes', '[]'::jsonb,
            'crud', '{}'::jsonb
        );
    END IF;

    v_is_root := COALESCE(v_role.is_system_root, FALSE) OR LOWER(v_role.name) = 'super_admin';
    v_perm_version := COALESCE(v_role.perm_version, 1);

    IF v_eff_institute IS NOT NULL THEN
        SELECT COALESCE(module_toggles, '{}'::jsonb)
        INTO v_institute_toggles
        FROM public.institutes
        WHERE id = v_eff_institute
        LIMIT 1;
    END IF;

    WITH RECURSIVE role_chain AS (
        SELECT r.id, r.parent_role_id, r.inherit_permissions, 0 AS depth, ARRAY[r.id] AS visited
        FROM public.app_roles r
        WHERE r.id = v_role.id
        UNION ALL
        SELECT p.id, p.parent_role_id, p.inherit_permissions, rc.depth + 1, rc.visited || p.id
        FROM public.app_roles p
        JOIN role_chain rc ON p.id = rc.parent_role_id
        WHERE COALESCE(rc.inherit_permissions, TRUE) = TRUE
          AND COALESCE(p.is_system_root, FALSE) = FALSE
          AND p.status = 'Active'
          AND NOT (p.id = ANY(rc.visited))
          AND rc.depth < 12
    ),
    role_entries AS (
        SELECT
            rp.permission_key,
            rp.effect,
            rp.scope_level,
            rc.depth
        FROM role_chain rc
        JOIN public.rbac_role_permissions rp
          ON rp.role_id = rc.id
         AND rp.is_draft = p_use_draft
    ),
    direct_or_inherited AS (
        SELECT DISTINCT ON (re.permission_key)
            re.permission_key,
            re.effect,
            re.scope_level
        FROM role_entries re
        ORDER BY
            re.permission_key,
            (re.depth = 0) DESC,
            (re.effect = 'deny') DESC,
            re.depth ASC
    ),
    user_ovr AS (
        SELECT
            uo.permission_key,
            uo.effect,
            COALESCE(uo.scope_level, 'INSTITUTE') AS scope_level
        FROM public.rbac_user_overrides uo
        WHERE p_user_id IS NOT NULL
          AND uo.user_id = p_user_id
          AND (uo.institute_id IS NULL OR uo.institute_id = v_eff_institute)
          AND (uo.expires_at IS NULL OR uo.expires_at > NOW())
    ),
    merged AS (
        SELECT
            c.permission_key,
            c.module_id,
            c.resource_type,
            c.screen_key,
            c.action,
            c.route_pattern,
            COALESCE(uo.effect, CASE WHEN v_is_root THEN 'allow' ELSE doi.effect END) AS final_effect,
            COALESCE(uo.scope_level, doi.scope_level, v_role.default_scope, 'INSTITUTE') AS final_scope
        FROM public.rbac_permission_catalog c
        LEFT JOIN direct_or_inherited doi ON doi.permission_key = c.permission_key
        LEFT JOIN user_ovr uo ON uo.permission_key = c.permission_key
        LEFT JOIN public.modules m ON m.id = c.module_id
        WHERE (v_is_root OR doi.effect IS NOT NULL OR uo.effect IS NOT NULL)
          AND (
              v_is_root
              OR (
                  COALESCE(m.is_enabled, TRUE) = TRUE
                  AND (
                      c.module_id IN ('dashboard', 'roles_permissions', 'platform', 'my_profile', 'approvals', 'website_cms')
                      OR COALESCE((v_institute_toggles ->> c.module_id)::boolean, TRUE) = TRUE
                  )
              )
          )
    )
    SELECT
        COALESCE(ARRAY_AGG(permission_key) FILTER (WHERE final_effect = 'allow'), ARRAY[]::text[]),
        COALESCE(ARRAY_AGG(permission_key) FILTER (WHERE final_effect = 'deny'), ARRAY[]::text[]),
        COALESCE(jsonb_object_agg(permission_key, final_scope) FILTER (WHERE final_effect = 'allow'), '{}'::jsonb),
        COALESCE(ARRAY_AGG(permission_key) FILTER (WHERE final_effect = 'allow' AND resource_type = 'SCREEN'), ARRAY[]::text[]),
        COALESCE(ARRAY_AGG(permission_key) FILTER (WHERE final_effect = 'allow' AND resource_type = 'TAB'), ARRAY[]::text[]),
        COALESCE(ARRAY_AGG(permission_key) FILTER (WHERE final_effect = 'allow' AND resource_type = 'FEATURE'), ARRAY[]::text[]),
        COALESCE(ARRAY_AGG(DISTINCT route_pattern) FILTER (WHERE final_effect = 'allow' AND resource_type = 'SCREEN' AND route_pattern IS NOT NULL), ARRAY[]::text[])
    INTO v_allowed, v_denied, v_scopes, v_screens, v_tabs, v_features, v_routes
    FROM merged;

    SELECT COALESCE(jsonb_object_agg(grp_key, actions_arr), '{}'::jsonb)
    INTO v_crud
    FROM (
        SELECT
            c.module_id || '.' || c.screen_key AS grp_key,
            jsonb_agg(c.action ORDER BY c.action) AS actions_arr
        FROM public.rbac_permission_catalog c
        WHERE c.resource_type = 'CRUD'
          AND c.permission_key = ANY(v_allowed)
        GROUP BY 1
    ) t;

    RETURN jsonb_build_object(
        'role_id', v_role.id,
        'role_name', v_role.name,
        'role_code', v_role.code,
        'display_name', COALESCE(v_role.display_name, v_role.name),
        'is_system_root', v_is_root,
        'inherit_permissions', COALESCE(v_role.inherit_permissions, TRUE),
        'portal_access', to_jsonb(COALESCE(v_role.portal_access, ARRAY['ADMIN']::text[])),
        'default_scope', COALESCE(v_role.default_scope, 'INSTITUTE'),
        'perm_version', v_perm_version,
        'allowed_keys', to_jsonb(v_allowed),
        'denied_keys', to_jsonb(v_denied),
        'scopes_by_key', v_scopes,
        'screens', to_jsonb(v_screens),
        'tabs', to_jsonb(v_tabs),
        'features', to_jsonb(v_features),
        'routes', to_jsonb(v_routes),
        'crud', v_crud
    );
END;
$function$;


-- 4. Upgrade Website CMS RBAC matrix & check helper for all admin role aliases
CREATE OR REPLACE FUNCTION public.fn_cms_ensure_default_permissions(p_institute_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    INSERT INTO public.website_cms_role_permissions (
        institute_id, role_code, role_label,
        can_view_pages, can_create_pages, can_edit_pages, can_publish_pages,
        can_create_content, can_approve_content, can_manage_media,
        can_manage_forms, can_manage_seo, can_manage_settings
    ) VALUES
        (p_institute_id, 'super_admin', 'Super Admin', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'platform_admin', 'Platform Admin', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'platform_owner', 'Platform Owner', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'owner', 'Institute Owner', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'admin', 'Institute Admin', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'institute_admin', 'Institute Admin', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'institution_admin', 'Institution Admin', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'school_admin', 'School Admin', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'director', 'Director', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'principal', 'Principal', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'academic_admin', 'Academic Admin', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'student_admin', 'Student Admin', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, FALSE),
        (p_institute_id, 'approver', 'Content Approver', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, FALSE),
        (p_institute_id, 'editor', 'Website Editor', TRUE, TRUE, TRUE, FALSE, TRUE, FALSE, TRUE, TRUE, TRUE, FALSE),
        (p_institute_id, 'content_manager', 'Content Manager', TRUE, TRUE, TRUE, FALSE, TRUE, FALSE, TRUE, FALSE, TRUE, FALSE),
        (p_institute_id, 'admissions_officer', 'Admissions Officer', TRUE, FALSE, FALSE, FALSE, TRUE, FALSE, FALSE, TRUE, FALSE, FALSE),
        (p_institute_id, 'staff', 'Staff', TRUE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE),
        (p_institute_id, 'viewer', 'Read-Only Viewer', TRUE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE, FALSE)
    ON CONFLICT (institute_id, lower(role_code)) DO NOTHING;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_cms_check_permission(p_institute_id uuid, p_role text, p_permission text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_role TEXT := LOWER(BTRIM(COALESCE(p_role, '')));
    v_perm TEXT := LOWER(BTRIM(COALESCE(p_permission, 'can_view_pages')));
    v_rp public.website_cms_role_permissions%ROWTYPE;
BEGIN
    IF v_role IN ('super_admin', 'superadmin', 'platform_admin', 'platform_owner', 'owner') THEN
        RETURN TRUE;
    END IF;
    IF v_role = '' THEN
        RETURN FALSE;
    END IF;
    IF v_role IN ('institution_admin', 'institute_admin', 'school_admin') THEN
        v_role := 'admin';
    ELSIF v_role = 'academic_admin' THEN
        v_role := 'principal';
    END IF;

    PERFORM public.fn_cms_ensure_default_permissions(p_institute_id);

    SELECT * INTO v_rp
    FROM public.website_cms_role_permissions
    WHERE institute_id = p_institute_id AND LOWER(role_code) = v_role
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    RETURN CASE v_perm
        WHEN 'can_view_pages' THEN v_rp.can_view_pages
        WHEN 'view_pages' THEN v_rp.can_view_pages
        WHEN 'can_create_pages' THEN v_rp.can_create_pages
        WHEN 'create_pages' THEN v_rp.can_create_pages
        WHEN 'can_edit_pages' THEN v_rp.can_edit_pages
        WHEN 'edit_pages' THEN v_rp.can_edit_pages
        WHEN 'can_publish_pages' THEN v_rp.can_publish_pages
        WHEN 'publish_pages' THEN v_rp.can_publish_pages
        WHEN 'can_create_content' THEN v_rp.can_create_content
        WHEN 'create_content' THEN v_rp.can_create_content
        WHEN 'can_approve_content' THEN v_rp.can_approve_content
        WHEN 'approve_content' THEN v_rp.can_approve_content
        WHEN 'can_manage_media' THEN v_rp.can_manage_media
        WHEN 'manage_media' THEN v_rp.can_manage_media
        WHEN 'can_manage_forms' THEN v_rp.can_manage_forms
        WHEN 'manage_forms' THEN v_rp.can_manage_forms
        WHEN 'can_manage_seo' THEN v_rp.can_manage_seo
        WHEN 'manage_seo' THEN v_rp.can_manage_seo
        WHEN 'can_manage_settings' THEN v_rp.can_manage_settings
        WHEN 'manage_settings' THEN v_rp.can_manage_settings
        ELSE FALSE
    END;
END;
$function$;


-- 5. Default institute module_toggles helper + onboarding & workspace provisioning upgrades
CREATE OR REPLACE FUNCTION public.fn_get_default_institute_module_toggles()
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
    SELECT COALESCE(jsonb_object_agg(id, TRUE), '{}'::jsonb)
    FROM public.modules
    WHERE is_enabled = TRUE
      AND id NOT IN ('infra_monitor', 'institutes_tenants', 'modules_mgmt', 'platform', 'vault_secrets');
$function$;

CREATE OR REPLACE FUNCTION public.fn_onboard_create_institute_record(
    p_institute_id uuid,
    p_name text,
    p_address text DEFAULT NULL::text,
    p_phone text DEFAULT NULL::text,
    p_board text DEFAULT 'CBSE'::text,
    p_subscription_status text DEFAULT 'active'::text,
    p_subscription_tier text DEFAULT 'premium'::text,
    p_pricing_model text DEFAULT 'per_student'::text,
    p_pricing_rate numeric DEFAULT 10.0,
    p_max_students integer DEFAULT 2000,
    p_owner_name text DEFAULT NULL::text,
    p_owner_email text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
BEGIN
    INSERT INTO public.institutes (
        id, name, address, phone, board,
        subscription_status, subscription_tier,
        subscription_start_date, subscription_end_date,
        pricing_model, pricing_rate, max_students,
        owner_name, owner_email, send_renewal_reminders,
        module_toggles
    ) VALUES (
        p_institute_id, TRIM(p_name), p_address, p_phone, COALESCE(NULLIF(TRIM(p_board), ''), 'CBSE'),
        COALESCE(NULLIF(TRIM(p_subscription_status), ''), 'active'),
        COALESCE(NULLIF(TRIM(p_subscription_tier), ''), 'premium'),
        NOW(), NOW() + INTERVAL '365 days',
        COALESCE(NULLIF(TRIM(p_pricing_model), ''), 'per_student'),
        COALESCE(p_pricing_rate, 10.0),
        COALESCE(p_max_students, 2000),
        p_owner_name, LOWER(TRIM(COALESCE(p_owner_email, ''))), TRUE,
        public.fn_get_default_institute_module_toggles()
    );

    INSERT INTO public.inventory_stores (
        institute_id, store_code, store_name, location, department_name, is_active
    ) VALUES (
        p_institute_id, 'STR-MAIN', 'Main Campus Store', 'Main Campus', 'Administration', TRUE
    ) ON CONFLICT DO NOTHING;

    PERFORM public.fn_website_seed_defaults(p_institute_id);
    PERFORM public.fn_cms_ensure_default_permissions(p_institute_id);

    RETURN jsonb_build_object('success', TRUE, 'institute_id', p_institute_id);
END;
$function$;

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
        owner_name, owner_email, activated_at, created_by, partner_id,
        module_toggles
    )
    VALUES (
        v_institute_id, TRIM(p_name), v_clean_code, NULLIF(TRIM(p_institute_email), ''), p_address, p_phone,
        COALESCE(NULLIF(TRIM(p_board), ''), 'CBSE'), v_clean_domain,
        COALESCE(p_branding, '{}'::jsonb), COALESCE(p_academic_config, '{}'::jsonb),
        v_status, COALESCE(v_plan.code, 'premium'), NOW(), v_period_end,
        COALESCE(v_plan.max_students, 500), TRIM(p_admin_name), v_clean_owner_email,
        NOW(), p_actor_id, v_partner_id,
        public.fn_get_default_institute_module_toggles()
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

    -- Ensure complete private workspace + public website + CMS role permissions exist immediately
    PERFORM public.fn_provision_institute_private_workspace(v_institute_id);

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

CREATE OR REPLACE FUNCTION public.fn_platform_accept_institute_invitation(
    p_token_hash text,
    p_auth_user_id uuid,
    p_full_name text DEFAULT NULL::text,
    p_phone text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_inv RECORD;
    v_user_code TEXT := 'ADM-' || UPPER(SUBSTRING(REPLACE(p_auth_user_id::text, '-', '') FROM 1 FOR 6));
    v_existing_inst UUID;
    v_existing_deleted TIMESTAMPTZ;
BEGIN
    SELECT * INTO v_inv FROM public.institute_admin_invitations WHERE invitation_token_hash = p_token_hash LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid activation token');
    END IF;
    IF v_inv.status <> 'pending' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invitation has already been ' || v_inv.status);
    END IF;
    IF v_inv.expires_at < NOW() THEN
        UPDATE public.institute_admin_invitations SET status = 'expired' WHERE id = v_inv.id;
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invitation link has expired');
    END IF;

    SELECT p.institute_id, i.deleted_at
    INTO v_existing_inst, v_existing_deleted
    FROM public.profiles p
    LEFT JOIN public.institutes i ON i.id = p.institute_id
    WHERE p.id = p_auth_user_id
    LIMIT 1;

    IF v_existing_inst IS NOT NULL AND v_existing_inst <> v_inv.institute_id AND v_existing_deleted IS NULL THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'status_code', 409,
            'error', 'This email already belongs to an active institution profile. Use a distinct administrator email.'
        );
    END IF;

    INSERT INTO public.profiles (id, institute_id, user_id, full_name, role, email, phone, status, is_verified, email_verified)
    VALUES (
        p_auth_user_id, v_inv.institute_id, v_user_code,
        COALESCE(NULLIF(TRIM(p_full_name), ''), v_inv.full_name),
        CASE
            WHEN LOWER(COALESCE(NULLIF(TRIM(v_inv.role_name), ''), 'admin')) IN ('institute_admin', 'institution_admin', 'school_admin') THEN 'admin'
            ELSE LOWER(COALESCE(NULLIF(TRIM(v_inv.role_name), ''), 'admin'))
        END,
        LOWER(TRIM(v_inv.email)), COALESCE(p_phone, v_inv.phone),
        'Active', TRUE, TRUE
    )
    ON CONFLICT (id) DO UPDATE SET
        institute_id = EXCLUDED.institute_id,
        full_name = EXCLUDED.full_name,
        email = EXCLUDED.email,
        role = CASE
            WHEN public.profiles.institute_id = EXCLUDED.institute_id AND LOWER(COALESCE(public.profiles.role, '')) NOT IN ('', 'institute_admin', 'institution_admin', 'school_admin')
                THEN public.profiles.role
            ELSE EXCLUDED.role
        END,
        status = 'Active',
        is_verified = TRUE,
        email_verified = TRUE;

    UPDATE public.institute_admin_invitations
    SET status = 'accepted', accepted_at = NOW(), activated_user_id = p_auth_user_id
    WHERE id = v_inv.id;

    RETURN jsonb_build_object('success', TRUE, 'institute_id', v_inv.institute_id, 'email', v_inv.email);
END;
$function$;

-- Extend fn_provision_institute_private_workspace to also backfill module_toggles,
-- website CMS defaults, and CMS role permissions for newly provisioned & repaired institutes.
DO $$
DECLARE
    v_fn_def TEXT;
    v_patched TEXT;
    v_extra TEXT := E'    -- 2k. Complete module_toggles, Website CMS defaults & Website CMS RBAC matrix\n'
        || E'    BEGIN\n'
        || E'        UPDATE public.institutes\n'
        || E'        SET module_toggles = public.fn_get_default_institute_module_toggles() || COALESCE(module_toggles, ''{}''::jsonb),\n'
        || E'            updated_at = NOW()\n'
        || E'        WHERE id = p_institute_id;\n'
        || E'        v_seeded := array_append(v_seeded, ''module_toggles'');\n'
        || E'    EXCEPTION WHEN OTHERS THEN\n'
        || E'        RAISE WARNING ''[provision_inst] module_toggles inst=% err=%'', p_institute_id, SQLERRM;\n'
        || E'    END;\n\n'
        || E'    BEGIN\n'
        || E'        PERFORM public.fn_website_seed_defaults(p_institute_id);\n'
        || E'        PERFORM public.fn_cms_ensure_default_permissions(p_institute_id);\n'
        || E'        v_seeded := array_append(v_seeded, ''website_cms_defaults'');\n'
        || E'    EXCEPTION WHEN OTHERS THEN\n'
        || E'        RAISE WARNING ''[provision_inst] website_cms inst=% err=%'', p_institute_id, SQLERRM;\n'
        || E'    END;\n\n';
BEGIN
    SELECT pg_get_functiondef(p.oid)
    INTO v_fn_def
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'fn_provision_institute_private_workspace'
    LIMIT 1;

    IF v_fn_def IS NOT NULL AND POSITION('website_cms_defaults' IN v_fn_def) = 0 THEN
        v_patched := REGEXP_REPLACE(
            v_fn_def,
            '([ \t]*RETURN jsonb_build_object\s*\(\s*\r?\n\s*''success'',\s*TRUE,)',
            v_extra || E'\\1'
        );
        IF v_patched <> v_fn_def THEN
            EXECUTE v_patched;
        ELSE
            RAISE EXCEPTION 'Could not locate final RETURN jsonb_build_object in fn_provision_institute_private_workspace';
        END IF;
    END IF;
END $$;


-- 6. Backfill ALL existing non-deleted institutes so every institute immediately gets all screens,
--    full module_toggles, Website CMS pages/settings/forms/nav, and Website CMS RBAC permissions
DO $$
DECLARE
    v_defaults JSONB := public.fn_get_default_institute_module_toggles();
    r RECORD;
BEGIN
    UPDATE public.institutes
    SET module_toggles = COALESCE(module_toggles, '{}'::jsonb) || v_defaults,
        updated_at = NOW()
    WHERE deleted_at IS NULL;

    FOR r IN SELECT id FROM public.institutes WHERE deleted_at IS NULL LOOP
        BEGIN
            PERFORM public.fn_website_seed_defaults(r.id);
        EXCEPTION WHEN OTHERS THEN
            RAISE WARNING '[094_backfill] fn_website_seed_defaults inst=% err=%', r.id, SQLERRM;
        END;
        BEGIN
            PERFORM public.fn_cms_ensure_default_permissions(r.id);
        EXCEPTION WHEN OTHERS THEN
            RAISE WARNING '[094_backfill] fn_cms_ensure_default_permissions inst=% err=%', r.id, SQLERRM;
        END;
    END LOOP;
END $$;

-- 7. Return module_toggles from fn_bulk_get_institute_context (/api/auth/my-institute)
CREATE OR REPLACE FUNCTION public.fn_bulk_get_institute_context(p_institute_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_institute RECORD;
BEGIN
    IF p_institute_id IS NULL THEN
        RETURN jsonb_build_object('exists', FALSE, 'data', NULL);
    END IF;

    SELECT id, name, address, phone, logo_url, board, subscription_status, subscription_tier,
           COALESCE(module_toggles, public.fn_get_default_institute_module_toggles()) AS module_toggles
    INTO v_institute
    FROM public.institutes
    WHERE id = p_institute_id
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('exists', FALSE, 'data', NULL);
    END IF;

    RETURN jsonb_build_object(
        'exists', TRUE,
        'suspended', LOWER(COALESCE(v_institute.subscription_status, '')) = 'suspended',
        'data', jsonb_build_object(
            'id', v_institute.id,
            'name', v_institute.name,
            'address', v_institute.address,
            'phone', v_institute.phone,
            'logo_url', v_institute.logo_url,
            'board', v_institute.board,
            'subscription_status', v_institute.subscription_status,
            'subscription_tier', v_institute.subscription_tier,
            'module_toggles', v_institute.module_toggles
        )
    );
END;
$function$;
