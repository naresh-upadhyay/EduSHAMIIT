-- ============================================================================
-- Migration 688: Move Modules Management & IT Support Helpdesk to Platform Users
--   1. Seeds platform.modules.read / platform.modules.manage RBAC permissions
--   2. Relaxes rigid profiles(id) FKs on it_support_tickets* so Platform Users
--      can create, assign, reply to, and upload attachments on any ticket
--   3. Adds PostgreSQL stored procedures for Platform Modules Management
--      (Catalog, Categories, School Assignments, Module Requests)
--   4. Adds full Platform IT Support Helpdesk stored procedures
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Platform Permissions for Modules Management
-- ----------------------------------------------------------------------------
INSERT INTO public.platform_permissions (
    permission_key, module_key, module_name, action, label, description, is_sensitive, display_order
)
VALUES
    ('platform.modules.read', 'modules', 'Modules Management', 'read', 'View Modules Catalog & Requests', 'Browse system modules, categories, institution assignments, and module requests.', FALSE, 125),
    ('platform.modules.manage', 'modules', 'Modules Management', 'manage', 'Manage Modules & Institution Assignments', 'Create/edit/delete modules and categories, assign modules to schools, and approve/reject module requests.', TRUE, 126)
ON CONFLICT (permission_key) DO UPDATE SET
    module_key = EXCLUDED.module_key,
    module_name = EXCLUDED.module_name,
    label = EXCLUDED.label,
    description = EXCLUDED.description;

INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect, scope_level)
SELECT r.id, p.id, p.permission_key, 'allow', 'PLATFORM'
FROM public.platform_roles r
JOIN public.platform_permissions p ON p.permission_key IN ('platform.modules.read', 'platform.modules.manage')
WHERE r.code IN ('PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'TECHNICAL_ADMIN')
ON CONFLICT (role_id, permission_key) DO NOTHING;

INSERT INTO public.platform_role_permissions (role_id, permission_id, permission_key, effect, scope_level)
SELECT r.id, p.id, p.permission_key, 'allow', 'PLATFORM'
FROM public.platform_roles r
JOIN public.platform_permissions p ON p.permission_key = 'platform.modules.read'
WHERE r.code IN ('AUDITOR', 'PLATFORM_SUPPORT')
ON CONFLICT (role_id, permission_key) DO NOTHING;

-- ----------------------------------------------------------------------------
-- 2. IT Support Tickets Schema Hardening for Platform Users
-- ----------------------------------------------------------------------------
ALTER TABLE public.it_support_tickets
    DROP CONSTRAINT IF EXISTS it_support_tickets_requested_by_id_fkey,
    DROP CONSTRAINT IF EXISTS it_support_tickets_assigned_to_id_fkey,
    DROP CONSTRAINT IF EXISTS it_support_tickets_created_by_fkey,
    DROP CONSTRAINT IF EXISTS it_support_tickets_updated_by_fkey,
    DROP CONSTRAINT IF EXISTS it_support_tickets_priority_check,
    DROP CONSTRAINT IF EXISTS it_support_tickets_status_check;

ALTER TABLE public.it_support_tickets
    ADD CONSTRAINT it_support_tickets_priority_check
    CHECK (priority = ANY (ARRAY['Low'::text, 'Medium'::text, 'High'::text, 'Critical'::text]));

ALTER TABLE public.it_support_tickets
    ADD CONSTRAINT it_support_tickets_status_check
    CHECK (status = ANY (ARRAY['Open'::text, 'In Progress'::text, 'Pending User'::text, 'Escalated'::text, 'Resolved'::text, 'Closed'::text]));

ALTER TABLE public.module_requests
    DROP CONSTRAINT IF EXISTS module_requests_created_by_fkey,
    DROP CONSTRAINT IF EXISTS module_requests_updated_by_fkey;

ALTER TABLE public.it_support_ticket_messages
    DROP CONSTRAINT IF EXISTS it_support_ticket_messages_sender_id_fkey,
    DROP CONSTRAINT IF EXISTS it_support_ticket_messages_created_by_fkey,
    DROP CONSTRAINT IF EXISTS it_support_ticket_messages_updated_by_fkey;

ALTER TABLE public.it_support_ticket_attachments
    DROP CONSTRAINT IF EXISTS it_support_ticket_attachments_uploaded_by_fkey,
    DROP CONSTRAINT IF EXISTS it_support_ticket_attachments_created_by_fkey,
    DROP CONSTRAINT IF EXISTS it_support_ticket_attachments_updated_by_fkey;

-- ----------------------------------------------------------------------------
-- 3. Platform Modules Management Stored Procedures
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_modules_schools_list(
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_all_schools BOOLEAN := TRUE;
    v_items JSONB := '[]'::jsonb;
BEGIN
    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(all_schools_scope, TRUE) INTO v_all_schools
        FROM public.platform_users WHERE id = p_actor_id LIMIT 1;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', s.id,
        'name', s.name,
        'school_code', s.school_code,
        'owner_email', s.owner_email,
        'subscription_status', COALESCE(ss.status, s.subscription_status, 'active'),
        'subscription_tier', COALESCE(ss.plan_code, s.subscription_tier, 'premium'),
        'module_toggles', COALESCE(s.module_toggles, '{}'::jsonb)
    ) ORDER BY s.name ASC), '[]'::jsonb)
    INTO v_items
    FROM public.schools s
    LEFT JOIN public.school_subscriptions ss ON ss.school_id = s.id
    WHERE s.deleted_at IS NULL
      AND (
          v_all_schools = TRUE
          OR p_actor_id IS NULL
          OR EXISTS (
              SELECT 1 FROM public.platform_user_school_scopes uss
              WHERE uss.platform_user_id = p_actor_id AND uss.school_id = s.id
          )
      );

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_modules_catalog_list()
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(row_to_json(m) ORDER BY m.name ASC), '[]'::jsonb)
    FROM public.modules m;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_modules_upsert(
    p_is_create BOOLEAN,
    p_module_id TEXT,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id TEXT := COALESCE(NULLIF(TRIM(p_module_id), ''), NULLIF(TRIM(p_payload->>'id'), ''));
    v_name TEXT := NULLIF(TRIM(p_payload->>'name'), '');
    v_active_schools TEXT[];
    v_row JSONB;
BEGIN
    IF v_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Module ID is required');
    END IF;

    IF p_is_create THEN
        IF v_name IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Module Name is required');
        END IF;
        IF EXISTS (SELECT 1 FROM public.modules WHERE id = v_id) THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Module ID already exists');
        END IF;

        INSERT INTO public.modules (
            id, name, description, icon, screens, endpoints, is_enabled, category, type, version, developed_by
        )
        VALUES (
            v_id,
            v_name,
            COALESCE(p_payload->>'description', ''),
            COALESCE(NULLIF(TRIM(p_payload->>'icon'), ''), 'extension'),
            COALESCE(p_payload->'screens', '[]'::jsonb),
            COALESCE(p_payload->'endpoints', '[]'::jsonb),
            COALESCE((p_payload->>'is_enabled')::BOOLEAN, TRUE),
            COALESCE(NULLIF(TRIM(p_payload->>'category'), ''), 'Core'),
            COALESCE(NULLIF(TRIM(p_payload->>'type'), ''), 'Feature'),
            COALESCE(NULLIF(TRIM(p_payload->>'version'), ''), 'v1.0.0'),
            COALESCE(NULLIF(TRIM(p_payload->>'developed_by'), ''), 'Platform Team')
        )
        RETURNING to_jsonb(modules.*) INTO v_row;

        RETURN jsonb_build_object('success', TRUE, 'data', v_row);
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.modules WHERE id = v_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Module not found');
    END IF;

    IF (p_payload ? 'is_enabled') AND (p_payload->>'is_enabled')::BOOLEAN = FALSE THEN
        SELECT ARRAY_AGG(COALESCE(s.name, s.id::text) ORDER BY s.name)
        INTO v_active_schools
        FROM public.schools s
        WHERE s.deleted_at IS NULL
          AND COALESCE((s.module_toggles->>v_id)::BOOLEAN, FALSE) = TRUE;

        IF v_active_schools IS NOT NULL AND array_length(v_active_schools, 1) > 0 THEN
            RETURN jsonb_build_object(
                'success', FALSE,
                'status_code', 400,
                'error', 'Cannot deactivate module ''' || v_id || ''' because it is active for: ' ||
                         array_to_string(v_active_schools[1:3], ', ') ||
                         CASE WHEN array_length(v_active_schools, 1) > 3
                              THEN ' and ' || (array_length(v_active_schools, 1) - 3) || ' more'
                              ELSE '' END ||
                         '. Please deactivate it for all institutions first.'
            );
        END IF;
    END IF;

    UPDATE public.modules
    SET name = CASE WHEN p_payload ? 'name' THEN p_payload->>'name' ELSE name END,
        description = CASE WHEN p_payload ? 'description' THEN p_payload->>'description' ELSE description END,
        icon = CASE WHEN p_payload ? 'icon' THEN p_payload->>'icon' ELSE icon END,
        screens = CASE WHEN p_payload ? 'screens' THEN p_payload->'screens' ELSE screens END,
        endpoints = CASE WHEN p_payload ? 'endpoints' THEN p_payload->'endpoints' ELSE endpoints END,
        is_enabled = CASE WHEN p_payload ? 'is_enabled' THEN (p_payload->>'is_enabled')::BOOLEAN ELSE is_enabled END,
        category = CASE WHEN p_payload ? 'category' THEN p_payload->>'category' ELSE category END,
        type = CASE WHEN p_payload ? 'type' THEN p_payload->>'type' ELSE type END,
        version = CASE WHEN p_payload ? 'version' THEN p_payload->>'version' ELSE version END,
        developed_by = CASE WHEN p_payload ? 'developed_by' THEN p_payload->>'developed_by' ELSE developed_by END
    WHERE id = v_id
    RETURNING to_jsonb(modules.*) INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'data', v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_modules_delete(
    p_module_id TEXT,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_active_schools TEXT[];
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.modules WHERE id = p_module_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Module not found');
    END IF;

    SELECT ARRAY_AGG(COALESCE(s.name, s.id::text) ORDER BY s.name)
    INTO v_active_schools
    FROM public.schools s
    WHERE s.deleted_at IS NULL
      AND COALESCE((s.module_toggles->>p_module_id)::BOOLEAN, FALSE) = TRUE;

    IF v_active_schools IS NOT NULL AND array_length(v_active_schools, 1) > 0 THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'status_code', 400,
            'error', 'Cannot delete module ''' || p_module_id || ''' because it is active for: ' ||
                     array_to_string(v_active_schools[1:3], ', ') ||
                     CASE WHEN array_length(v_active_schools, 1) > 3
                          THEN ' and ' || (array_length(v_active_schools, 1) - 3) || ' more'
                          ELSE '' END ||
                     '. Please deactivate it for all institutions first.'
        );
    END IF;

    DELETE FROM public.modules WHERE id = p_module_id;
    RETURN jsonb_build_object('success', TRUE, 'message', 'Module deleted successfully');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_module_categories_list()
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(row_to_json(c) ORDER BY c.name ASC), '[]'::jsonb)
    FROM public.module_categories c;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_module_categories_upsert(
    p_name TEXT,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_target TEXT := COALESCE(NULLIF(TRIM(p_name), ''), NULLIF(TRIM(p_payload->>'name'), ''));
    v_row JSONB;
BEGIN
    IF v_target IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Category name is required');
    END IF;

    IF p_name IS NULL THEN
        IF EXISTS (SELECT 1 FROM public.module_categories WHERE name = v_target) THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Category name already exists');
        END IF;

        INSERT INTO public.module_categories (name, description, status)
        VALUES (
            v_target,
            COALESCE(p_payload->>'description', p_payload->>'desc', ''),
            COALESCE(NULLIF(TRIM(p_payload->>'status'), ''), 'Active')
        )
        RETURNING to_jsonb(module_categories.*) INTO v_row;

        RETURN jsonb_build_object('success', TRUE, 'data', v_row);
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.module_categories WHERE name = p_name) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Category not found');
    END IF;

    UPDATE public.module_categories
    SET description = CASE
            WHEN p_payload ? 'description' THEN p_payload->>'description'
            WHEN p_payload ? 'desc' THEN p_payload->>'desc'
            ELSE description
        END,
        status = CASE WHEN p_payload ? 'status' THEN p_payload->>'status' ELSE status END,
        updated_at = NOW()
    WHERE name = p_name
    RETURNING to_jsonb(module_categories.*) INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'data', v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_module_categories_delete(
    p_name TEXT,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.module_categories WHERE name = p_name) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Category not found');
    END IF;
    DELETE FROM public.module_categories WHERE name = p_name;
    RETURN jsonb_build_object('success', TRUE, 'message', 'Category deleted successfully');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_module_requests_list()
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id,
        'module_id', r.module_id,
        'school_id', r.school_id,
        'requested_by_name', r.requested_by_name,
        'requested_by_email', r.requested_by_email,
        'reason', r.reason,
        'additional_notes', r.additional_notes,
        'required_for', r.required_for,
        'expected_users', r.expected_users,
        'priority', r.priority,
        'status', r.status,
        'created_at', r.created_at,
        'updated_at', r.updated_at,
        'modules', to_jsonb(m.*),
        'schools', jsonb_build_object('id', s.id, 'name', s.name, 'school_code', s.school_code)
    ) ORDER BY r.created_at DESC), '[]'::jsonb)
    FROM public.module_requests r
    LEFT JOIN public.modules m ON m.id = r.module_id
    LEFT JOIN public.schools s ON s.id = r.school_id;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_module_requests_decide(
    p_request_id TEXT,
    p_status TEXT,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_req RECORD;
    v_row JSONB;
BEGIN
    IF p_status NOT IN ('Pending', 'Approved', 'Rejected') THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Invalid status');
    END IF;

    SELECT * INTO v_req FROM public.module_requests WHERE id = p_request_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Request not found');
    END IF;

    UPDATE public.module_requests
    SET status = p_status, updated_at = NOW()
    WHERE id = p_request_id
    RETURNING to_jsonb(module_requests.*) INTO v_row;

    IF p_status = 'Approved' AND v_req.school_id IS NOT NULL AND v_req.module_id IS NOT NULL THEN
        UPDATE public.schools
        SET module_toggles = COALESCE(module_toggles, '{}'::jsonb) || jsonb_build_object(v_req.module_id, TRUE),
            updated_at = NOW()
        WHERE id = v_req.school_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'data', v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_school_update_modules(
    p_school_id UUID,
    p_module_toggles JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_toggles JSONB;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.schools WHERE id = p_school_id AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'School not found');
    END IF;

    UPDATE public.schools
    SET module_toggles = COALESCE(p_module_toggles, '{}'::jsonb),
        updated_at = NOW()
    WHERE id = p_school_id
    RETURNING module_toggles INTO v_toggles;

    RETURN jsonb_build_object('success', TRUE, 'school_id', p_school_id, 'module_toggles', v_toggles);
END;
$$;

-- ----------------------------------------------------------------------------
-- 4. Platform IT Support Helpdesk Stored Procedures (Full Split-Pane SupportTab)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_tickets_dashboard(
    p_school_id UUID DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 10), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 10), 1), 200);
    v_stats JSONB;
    v_total BIGINT := 0;
    v_tickets JSONB := '[]'::jsonb;
BEGIN
    SELECT jsonb_build_object(
        'total', jsonb_build_object('value', COUNT(*), 'trend', '0%', 'is_up', TRUE),
        'open', jsonb_build_object('value', COUNT(*) FILTER (WHERE status = 'Open'), 'trend', '0%', 'is_up', TRUE),
        'in_progress', jsonb_build_object('value', COUNT(*) FILTER (WHERE status = 'In Progress'), 'trend', '0%', 'is_up', TRUE),
        'pending', jsonb_build_object('value', COUNT(*) FILTER (WHERE status = 'Pending User'), 'trend', '0%', 'is_up', TRUE),
        'resolved', jsonb_build_object('value', COUNT(*) FILTER (WHERE status = 'Resolved'), 'trend', '0%', 'is_up', TRUE),
        'closed', jsonb_build_object('value', COUNT(*) FILTER (WHERE status = 'Closed'), 'trend', '0%', 'is_up', TRUE)
    )
    INTO v_stats
    FROM public.it_support_tickets t
    WHERE (p_school_id IS NULL OR t.school_id = p_school_id);

    WITH filtered AS (
        SELECT
            t.id,
            t.ticket_code,
            t.school_id,
            t.subject,
            t.description,
            t.category,
            t.priority,
            t.status,
            t.requested_by_id,
            t.assigned_to_id,
            t.escalation_level,
            t.escalated_to_platform_user_id,
            t.sla_due_at,
            t.resolution_summary,
            t.created_at,
            t.updated_at,
            s.name AS school_name,
            COALESCE(req_p.full_name, req_pu.full_name, 'Support User') AS requested_by_name,
            COALESCE(req_p.email, req_pu.email) AS requested_by_email,
            COALESCE(req_p.role, CASE WHEN req_pu.id IS NOT NULL THEN 'platform_user' END) AS requested_by_role,
            req_p.avatar_url AS requested_by_avatar,
            COALESCE(asg_p.full_name, asg_pu.full_name) AS assigned_to_name,
            COALESCE(asg_p.email, asg_pu.email) AS assigned_to_email,
            COALESCE(asg_p.role, CASE WHEN asg_pu.id IS NOT NULL THEN 'platform_user' END) AS assigned_to_role,
            asg_p.avatar_url AS assigned_to_avatar,
            esc.full_name AS escalated_to_name,
            (SELECT COUNT(*) FROM public.platform_ticket_internal_notes n WHERE n.ticket_id = t.id) AS internal_notes_count
        FROM public.it_support_tickets t
        LEFT JOIN public.schools s ON s.id = t.school_id
        LEFT JOIN public.profiles req_p ON req_p.id = t.requested_by_id
        LEFT JOIN public.platform_users req_pu ON req_pu.id = t.requested_by_id
        LEFT JOIN public.profiles asg_p ON asg_p.id = t.assigned_to_id
        LEFT JOIN public.platform_users asg_pu ON asg_pu.id = t.assigned_to_id
        LEFT JOIN public.platform_users esc ON esc.id = t.escalated_to_platform_user_id
        WHERE (p_school_id IS NULL OR t.school_id = p_school_id)
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) IN ('all', 'all status') OR LOWER(t.status) = LOWER(p_status))
          AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) IN ('all', 'all priorities') OR LOWER(t.priority) = LOWER(p_priority))
          AND (NULLIF(TRIM(p_category), '') IS NULL OR LOWER(p_category) IN ('all', 'all categories') OR LOWER(t.category) = LOWER(p_category))
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR t.subject ILIKE '%' || TRIM(p_search) || '%'
              OR t.ticket_code ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(t.description, '') ILIKE '%' || TRIM(p_search) || '%'
              OR t.category ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.name, '') ILIKE '%' || TRIM(p_search) || '%'
          )
    )
    SELECT
        (SELECT COUNT(*) FROM filtered),
        COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', f.id,
                'ticket_code', f.ticket_code,
                'school_id', f.school_id,
                'school_name', f.school_name,
                'school', CASE WHEN f.school_id IS NOT NULL THEN jsonb_build_object('name', f.school_name) ELSE NULL END,
                'subject', f.subject,
                'description', f.description,
                'category', f.category,
                'priority', f.priority,
                'status', f.status,
                'requested_by_id', f.requested_by_id,
                'requested_by_name', f.requested_by_name,
                'requested_by_email', f.requested_by_email,
                'requested_by', jsonb_build_object(
                    'full_name', f.requested_by_name,
                    'email', f.requested_by_email,
                    'role', f.requested_by_role,
                    'avatar_url', f.requested_by_avatar
                ),
                'assigned_to_id', f.assigned_to_id,
                'assigned_to_name', f.assigned_to_name,
                'assigned_to', CASE WHEN f.assigned_to_id IS NOT NULL THEN jsonb_build_object(
                    'full_name', f.assigned_to_name,
                    'email', f.assigned_to_email,
                    'role', f.assigned_to_role,
                    'avatar_url', f.assigned_to_avatar
                ) ELSE NULL END,
                'escalation_level', f.escalation_level,
                'escalated_to_name', f.escalated_to_name,
                'sla_due_at', f.sla_due_at,
                'resolution_summary', f.resolution_summary,
                'internal_notes_count', f.internal_notes_count,
                'created_at', f.created_at,
                'updated_at', f.updated_at
            ) ORDER BY f.created_at DESC)
            FROM (SELECT * FROM filtered ORDER BY created_at DESC LIMIT v_limit OFFSET v_offset) f
        ), '[]'::jsonb)
    INTO v_total, v_tickets;

    RETURN jsonb_build_object(
        'tickets', v_tickets,
        'total_records', v_total,
        'stats', v_stats
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_create_ticket(
    p_school_id UUID,
    p_subject TEXT,
    p_description TEXT,
    p_category TEXT,
    p_priority TEXT,
    p_requested_by_id UUID,
    p_assigned_to_id UUID DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := gen_random_uuid();
    v_code TEXT := 'TKT-' || TO_CHAR(NOW(), 'YYYY') || '-' || LPAD((FLOOR(RANDOM() * 9000 + 1000))::INT::TEXT, 4, '0');
    v_req_id UUID := COALESCE(p_requested_by_id, p_actor_id);
    v_row JSONB;
BEGIN
    IF NULLIF(TRIM(p_subject), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Ticket subject is required');
    END IF;

    INSERT INTO public.it_support_tickets (
        id, ticket_code, school_id, subject, description, category, priority, status,
        requested_by_id, assigned_to_id, created_by, updated_by, source_portal
    )
    VALUES (
        v_id,
        v_code,
        p_school_id,
        TRIM(p_subject),
        NULLIF(TRIM(COALESCE(p_description, '')), ''),
        COALESCE(NULLIF(TRIM(p_category), ''), 'Others'),
        COALESCE(NULLIF(TRIM(p_priority), ''), 'Low'),
        'Open',
        v_req_id,
        p_assigned_to_id,
        p_actor_id,
        p_actor_id,
        'platform'
    )
    RETURNING to_jsonb(it_support_tickets.*) INTO v_row;

    IF NULLIF(TRIM(COALESCE(p_description, '')), '') IS NOT NULL THEN
        INSERT INTO public.it_support_ticket_messages (
            ticket_id, sender_id, message, message_type, created_by, updated_by
        )
        VALUES (
            v_id, v_req_id, TRIM(p_description), 'conversation', p_actor_id, p_actor_id
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'data', v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_update_ticket_full(
    p_ticket_id UUID,
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_assigned_to_id UUID DEFAULT NULL,
    p_clear_assignee BOOLEAN DEFAULT FALSE,
    p_escalated_to UUID DEFAULT NULL,
    p_escalation_level INT DEFAULT NULL,
    p_resolution_summary TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row JSONB;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.it_support_tickets WHERE id = p_ticket_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Ticket not found');
    END IF;

    UPDATE public.it_support_tickets
    SET status = COALESCE(NULLIF(TRIM(p_status), ''), status),
        priority = COALESCE(NULLIF(TRIM(p_priority), ''), priority),
        category = COALESCE(NULLIF(TRIM(p_category), ''), category),
        assigned_to_id = CASE WHEN p_clear_assignee THEN NULL ELSE COALESCE(p_assigned_to_id, assigned_to_id) END,
        escalated_to_platform_user_id = COALESCE(p_escalated_to, escalated_to_platform_user_id),
        escalation_level = COALESCE(p_escalation_level, escalation_level),
        resolution_summary = COALESCE(p_resolution_summary, resolution_summary),
        resolved_at = CASE
            WHEN LOWER(COALESCE(p_status, '')) IN ('resolved', 'closed') THEN COALESCE(resolved_at, NOW())
            ELSE resolved_at
        END,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_ticket_id
    RETURNING to_jsonb(it_support_tickets.*) INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'ticket_id', p_ticket_id, 'data', v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_ticket(
    p_ticket_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.it_support_tickets WHERE id = p_ticket_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Ticket not found');
    END IF;
    DELETE FROM public.it_support_tickets WHERE id = p_ticket_id;
    RETURN jsonb_build_object('success', TRUE, 'detail', 'Ticket deleted successfully');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_ticket_messages_list(p_ticket_id UUID)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', m.id,
        'ticket_id', m.ticket_id,
        'sender_id', m.sender_id,
        'message', m.message,
        'message_type', m.message_type,
        'created_at', m.created_at,
        'sender', jsonb_build_object(
            'full_name', COALESCE(p.full_name, pu.full_name, 'Platform Support'),
            'email', COALESCE(p.email, pu.email),
            'role', COALESCE(p.role, CASE WHEN pu.id IS NOT NULL THEN 'platform_user' END),
            'avatar_url', p.avatar_url
        )
    ) ORDER BY m.created_at ASC), '[]'::jsonb)
    FROM public.it_support_ticket_messages m
    LEFT JOIN public.profiles p ON p.id = m.sender_id
    LEFT JOIN public.platform_users pu ON pu.id = m.sender_id
    WHERE m.ticket_id = p_ticket_id;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_ticket_message_post(
    p_ticket_id UUID,
    p_sender_id UUID,
    p_message TEXT,
    p_message_type TEXT DEFAULT 'conversation'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := gen_random_uuid();
    v_type TEXT := CASE WHEN LOWER(COALESCE(p_message_type, 'conversation')) = 'note' THEN 'note' ELSE 'conversation' END;
    v_res JSONB;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.it_support_tickets WHERE id = p_ticket_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Ticket not found');
    END IF;

    INSERT INTO public.it_support_ticket_messages (
        id, ticket_id, sender_id, message, message_type, created_by, updated_by
    )
    VALUES (
        v_id, p_ticket_id, p_sender_id, TRIM(p_message), v_type, p_sender_id, p_sender_id
    );

    UPDATE public.it_support_tickets
    SET first_response_at = CASE WHEN v_type = 'conversation' THEN COALESCE(first_response_at, NOW()) ELSE first_response_at END,
        updated_by = p_sender_id,
        updated_at = NOW()
    WHERE id = p_ticket_id;

    SELECT jsonb_build_object(
        'id', m.id,
        'ticket_id', m.ticket_id,
        'sender_id', m.sender_id,
        'message', m.message,
        'message_type', m.message_type,
        'created_at', m.created_at,
        'sender', jsonb_build_object(
            'full_name', COALESCE(p.full_name, pu.full_name, 'Platform Support'),
            'email', COALESCE(p.email, pu.email),
            'role', COALESCE(p.role, CASE WHEN pu.id IS NOT NULL THEN 'platform_user' END),
            'avatar_url', p.avatar_url
        )
    )
    INTO v_res
    FROM public.it_support_ticket_messages m
    LEFT JOIN public.profiles p ON p.id = m.sender_id
    LEFT JOIN public.platform_users pu ON pu.id = m.sender_id
    WHERE m.id = v_id;

    RETURN jsonb_build_object('success', TRUE, 'data', v_res);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_ticket_attachments_list(p_ticket_id UUID)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(row_to_json(a) ORDER BY a.created_at DESC), '[]'::jsonb)
    FROM public.it_support_ticket_attachments a
    WHERE a.ticket_id = p_ticket_id;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_ticket_attachment_add(
    p_id UUID,
    p_ticket_id UUID,
    p_file_name TEXT,
    p_file_url TEXT,
    p_file_type TEXT,
    p_file_size INT,
    p_uploaded_by UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row JSONB;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.it_support_tickets WHERE id = p_ticket_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Ticket not found');
    END IF;

    INSERT INTO public.it_support_ticket_attachments (
        id, ticket_id, file_name, file_url, file_type, file_size, uploaded_by, created_by, updated_by
    )
    VALUES (
        COALESCE(p_id, gen_random_uuid()),
        p_ticket_id,
        p_file_name,
        p_file_url,
        p_file_type,
        GREATEST(COALESCE(p_file_size, 0), 0),
        p_uploaded_by,
        p_uploaded_by,
        p_uploaded_by
    )
    RETURNING to_jsonb(it_support_ticket_attachments.*) INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'data', v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_ticket_assignees_list()
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', u.id,
        'full_name', u.full_name,
        'email', u.email,
        'role', u.role
    ) ORDER BY u.sort_ord ASC, u.full_name ASC), '[]'::jsonb)
    FROM (
        SELECT pu.id, pu.full_name, pu.email, 'platform_user'::text AS role, 1 AS sort_ord
        FROM public.platform_users pu
        WHERE pu.deleted_at IS NULL AND LOWER(COALESCE(pu.status, 'active')) = 'active'
        UNION ALL
        SELECT p.id, p.full_name, p.email, COALESCE(p.role, 'admin') AS role, 2 AS sort_ord
        FROM public.profiles p
        WHERE LOWER(COALESCE(p.role, '')) IN ('super_admin', 'superadmin', 'admin', 'director')
          AND NOT EXISTS (SELECT 1 FROM public.platform_users pu2 WHERE pu2.id = p.id)
        LIMIT 100
    ) u;
$$;

COMMIT;
