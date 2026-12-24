-- Migration 043: Stored Procedures & N+1 Batching for EduSHAMIIT FastAPI Endpoints
-- Eliminates multi-query sequential round-trips and loop N+1 calls while preserving
-- 100% identical JSON response shapes AND strict partner/institute tenant isolation.

-- 1. Contact Admin Lookups (replaces 8 sequential queries with 1 DB call)
CREATE OR REPLACE FUNCTION public.fn_contact_get_admin_lookups(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_statuses JSONB := '[]'::jsonb;
    v_priorities JSONB := '[]'::jsonb;
    v_categories JSONB := '[]'::jsonb;
    v_channels JSONB := '[]'::jsonb;
    v_assign_modes JSONB := '[]'::jsonb;
    v_departments JSONB := '[]'::jsonb;
    v_campuses JSONB := '[]'::jsonb;
    v_staff JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'CONTACT_STATUS', FALSE)->'values', '[]'::jsonb) INTO v_statuses;
    SELECT COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'CONTACT_PRIORITY', FALSE)->'values', '[]'::jsonb) INTO v_priorities;
    SELECT COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'CONTACT_ENQUIRY_CATEGORY', FALSE)->'values', '[]'::jsonb) INTO v_categories;
    SELECT COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'CONTACT_SOURCE_CHANNEL', FALSE)->'values', '[]'::jsonb) INTO v_channels;
    SELECT COALESCE(public.fn_get_lookup_by_code(p_institute_id, 'CONTACT_ASSIGN_MODE', FALSE)->'values', '[]'::jsonb) INTO v_assign_modes;
    SELECT COALESCE(public.fn_get_standard_departments(p_institute_id)->'data', '[]'::jsonb) INTO v_departments;

    SELECT COALESCE(jsonb_agg(to_jsonb(c)), '[]'::jsonb) INTO v_campuses
    FROM (
        SELECT id::text, name, code, city, state, status, metadata
        FROM public.campuses
        WHERE (p_institute_id IS NULL OR institute_id = p_institute_id)
          AND deleted_at IS NULL
        ORDER BY created_at ASC
    ) c;

    SELECT COALESCE(jsonb_agg(to_jsonb(s)), '[]'::jsonb) INTO v_staff
    FROM (
        SELECT id::text, full_name, email, role, avatar_url
        FROM public.profiles
        WHERE (p_institute_id IS NULL OR institute_id = p_institute_id)
          AND LOWER(role) IN ('super_admin', 'admin', 'director', 'principal', 'staff', 'accountant', 'hr', 'teacher')
          AND COALESCE(status, 'Active') IN ('Active', 'ACTIVE', 'active')
        ORDER BY full_name ASC
    ) s;

    RETURN jsonb_build_object(
        'statuses', v_statuses,
        'priorities', v_priorities,
        'categories', v_categories,
        'channels', v_channels,
        'assign_modes', v_assign_modes,
        'departments', v_departments,
        'campuses', v_campuses,
        'staff', v_staff
    );
END;
$$;

-- 2. Recruitment KPI Stats (replaces 6 sequential queries with 1 DB call)
CREATE OR REPLACE FUNCTION public.fn_recruitment_get_stats(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_active_positions INT := 0;
    v_total_applicants INT := 0;
    v_new_apps_week INT := 0;
    v_scheduled_interviews INT := 0;
    v_avg_hire_days INT := 0;
    v_stages JSONB := '{}'::jsonb;
BEGIN
    SELECT COUNT(*)::int INTO v_active_positions
    FROM public.recruitment_jobs
    WHERE institute_id = p_institute_id AND publishing_status = 'Active' AND is_deleted = FALSE;

    SELECT
        COUNT(*)::int,
        COUNT(*) FILTER (WHERE applied_date >= NOW() - INTERVAL '7 days')::int,
        COALESCE(ROUND(AVG(DATE_PART('day', updated_at - applied_date)) FILTER (WHERE current_stage = 'Hired')), 0)::int
    INTO v_total_applicants, v_new_apps_week, v_avg_hire_days
    FROM public.recruitment_applications
    WHERE institute_id = p_institute_id AND is_deleted = FALSE;

    SELECT COALESCE(jsonb_object_agg(current_stage, cnt), '{}'::jsonb) INTO v_stages
    FROM (
        SELECT current_stage, COUNT(*)::int AS cnt
        FROM public.recruitment_applications
        WHERE institute_id = p_institute_id AND is_deleted = FALSE AND current_stage IS NOT NULL
        GROUP BY current_stage
    ) s;

    SELECT COUNT(*)::int INTO v_scheduled_interviews
    FROM public.recruitment_interviews
    WHERE institute_id = p_institute_id AND status = 'Scheduled' AND is_deleted = FALSE;

    RETURN jsonb_build_object(
        'active_positions', v_active_positions,
        'total_applicants', v_total_applicants,
        'new_applications_this_week', v_new_apps_week,
        'applied', COALESCE((v_stages->>'Applied')::int, 0),
        'screening', COALESCE((v_stages->>'Screening')::int, 0),
        'shortlisted', COALESCE((v_stages->>'Shortlisted')::int, 0),
        'assessment', COALESCE((v_stages->>'Assessment')::int, 0),
        'interviews', COALESCE((v_stages->>'Interview')::int, 0),
        'scheduled_interviews', v_scheduled_interviews,
        'selected', COALESCE((v_stages->>'Selected')::int, 0),
        'offers_pending', COALESCE((v_stages->>'Offer')::int, 0),
        'hired', COALESCE((v_stages->>'Hired')::int, 0),
        'avg_time_to_hire_days', v_avg_hire_days
    );
END;
$$;

-- 3. Library Requests Dropdown Options (replaces 6 sequential queries with 1 DB call)
CREATE OR REPLACE FUNCTION public.fn_library_requests_options(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_categories JSONB;
    v_types JSONB;
    v_formats JSONB;
    v_priorities JSONB;
    v_roles JSONB;
    v_librarians JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(lv.value_name ORDER BY lv.sort_order ASC), '[]'::jsonb) INTO v_categories
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lv.lookup_key_id = lk.id
    WHERE (lv.institute_id = p_institute_id OR lv.institute_id IS NULL)
      AND lk.key_code IN ('LIBRARY_REQUEST_CATEGORY', 'BOOK_CATEGORY')
      AND lv.status = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(lv.value_name ORDER BY lv.sort_order ASC), '[]'::jsonb) INTO v_types
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lv.lookup_key_id = lk.id
    WHERE (lv.institute_id = p_institute_id OR lv.institute_id IS NULL)
      AND lk.key_code = 'LIBRARY_REQUEST_TYPE'
      AND lv.status = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(lv.value_name ORDER BY lv.sort_order ASC), '[]'::jsonb) INTO v_formats
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lv.lookup_key_id = lk.id
    WHERE (lv.institute_id = p_institute_id OR lv.institute_id IS NULL)
      AND lk.key_code = 'BOOK_TYPE'
      AND lv.status = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(lv.value_name ORDER BY lv.sort_order ASC), '[]'::jsonb) INTO v_priorities
    FROM public.lookup_values lv
    JOIN public.lookup_keys lk ON lv.lookup_key_id = lk.id
    WHERE (lv.institute_id = p_institute_id OR lv.institute_id IS NULL)
      AND lk.key_code IN ('LIBRARY_REQUEST_PRIORITY', 'PRIORITY_LEVEL')
      AND lv.status = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(role_name ORDER BY role_name ASC), '[]'::jsonb) INTO v_roles
    FROM (
        SELECT DISTINCT COALESCE(display_name, INITCAP(name)) AS role_name
        FROM public.app_roles
        WHERE (institute_id = p_institute_id OR institute_id IS NULL)
          AND UPPER(COALESCE(status, 'ACTIVE')) = 'ACTIVE'
    ) r;

    SELECT COALESCE(jsonb_agg(to_jsonb(s)), '[]'::jsonb) INTO v_librarians
    FROM (
        SELECT id::text, full_name, role, avatar_url
        FROM public.profiles
        WHERE institute_id = p_institute_id
          AND LOWER(role) IN ('librarian', 'library_manager', 'teacher', 'admin', 'super_admin', 'director')
        ORDER BY full_name ASC
    ) s;

    RETURN jsonb_build_object(
        'categories', v_categories,
        'request_types', v_types,
        'formats', v_formats,
        'priorities', v_priorities,
        'roles', v_roles,
        'librarians', v_librarians
    );
END;
$$;

-- 4. Atomic IT Support Tickets Bulk Action (replaces 5N PostgREST loop with 1 DB call + tenant checks)
CREATE OR REPLACE FUNCTION public.fn_tickets_bulk_action(
    p_ticket_ids UUID[],
    p_action TEXT,
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_assigned_to_id UUID DEFAULT NULL,
    p_caller_institute_id UUID DEFAULT NULL,
    p_is_cross_inst BOOLEAN DEFAULT FALSE,
    p_partner_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_tid UUID;
    v_row RECORD;
    v_sla_hours INT;
    v_results JSONB := '[]'::jsonb;
BEGIN
    v_sla_hours := CASE p_priority
        WHEN 'Critical' THEN 4
        WHEN 'High' THEN 8
        WHEN 'Medium' THEN 24
        WHEN 'Low' THEN 72
        ELSE 24
    END;

    FOREACH v_tid IN ARRAY p_ticket_ids LOOP
        SELECT t.id, t.institute_id, t.status, t.created_at, i.partner_id
        INTO v_row
        FROM public.it_support_tickets t
        LEFT JOIN public.institutes i ON i.id = t.institute_id
        WHERE t.id = v_tid;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'NOT_FOUND:%', v_tid;
        END IF;

        IF NOT p_is_cross_inst AND (p_caller_institute_id IS NULL OR v_row.institute_id IS DISTINCT FROM p_caller_institute_id) THEN
            RAISE EXCEPTION 'FORBIDDEN:%', v_tid;
        END IF;

        IF p_partner_id IS NOT NULL AND v_row.partner_id IS DISTINCT FROM p_partner_id THEN
            RAISE EXCEPTION 'FORBIDDEN:%', v_tid;
        END IF;

        IF p_action = 'delete' THEN
            DELETE FROM public.it_support_tickets WHERE id = v_tid;
        ELSIF p_action = 'status' THEN
            UPDATE public.it_support_tickets
            SET status = p_status,
                updated_at = NOW(),
                resolved_at = CASE WHEN p_status IN ('Resolved', 'Closed') THEN NOW() ELSE NULL END
            WHERE id = v_tid;
        ELSIF p_action = 'priority' THEN
            UPDATE public.it_support_tickets
            SET priority = p_priority,
                updated_at = NOW(),
                sla_due_at = CASE
                    WHEN status NOT IN ('Resolved', 'Closed') AND created_at IS NOT NULL
                    THEN created_at + make_interval(hours => v_sla_hours)
                    ELSE sla_due_at
                END
            WHERE id = v_tid;
        ELSE
            UPDATE public.it_support_tickets
            SET assigned_to_id = p_assigned_to_id,
                updated_at = NOW()
            WHERE id = v_tid;
        END IF;

        v_results := v_results || jsonb_build_array(jsonb_build_object('ticket_id', v_tid::text, 'success', TRUE));
    END LOOP;

    RETURN jsonb_build_object('results', v_results, 'processed', COALESCE(array_length(p_ticket_ids, 1), 0));
END;
$$;

-- 5. Platform Bulk Action Tickets (with strict partner ownership check inside SQL)
CREATE OR REPLACE FUNCTION public.fn_platform_bulk_action_tickets(
    p_ticket_ids UUID[],
    p_action TEXT,
    p_actor_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE,
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_assigned_to_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_tid UUID;
    v_inst_pid UUID;
    v_res JSONB;
    v_results JSONB := '[]'::jsonb;
BEGIN
    FOREACH v_tid IN ARRAY p_ticket_ids LOOP
        IF NOT p_is_root THEN
            SELECT i.partner_id INTO v_inst_pid
            FROM public.it_support_tickets t
            LEFT JOIN public.institutes i ON i.id = t.institute_id
            WHERE t.id = v_tid;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'NOT_FOUND:%', v_tid;
            END IF;
            IF p_partner_id IS NULL OR v_inst_pid IS DISTINCT FROM p_partner_id THEN
                RAISE EXCEPTION 'FORBIDDEN:%', v_tid;
            END IF;
        END IF;

        IF p_action = 'delete' THEN
            v_res := COALESCE(public.fn_platform_delete_ticket(v_tid, p_actor_id), '{}'::jsonb);
        ELSIF p_action = 'status' THEN
            v_res := COALESCE(public.fn_platform_update_ticket_full(v_tid, p_status, NULL, NULL, NULL, FALSE, NULL, NULL, NULL, p_actor_id), '{}'::jsonb);
        ELSIF p_action = 'priority' THEN
            v_res := COALESCE(public.fn_platform_update_ticket_full(v_tid, NULL, p_priority, NULL, NULL, FALSE, NULL, NULL, NULL, p_actor_id), '{}'::jsonb);
        ELSE
            v_res := COALESCE(public.fn_platform_update_ticket_full(v_tid, NULL, NULL, NULL, p_assigned_to_id, (p_assigned_to_id IS NULL), NULL, NULL, NULL, p_actor_id), '{}'::jsonb);
        END IF;
        v_results := v_results || jsonb_build_array(jsonb_build_object('ticket_id', v_tid::text) || v_res);
    END LOOP;
    RETURN jsonb_build_object('results', v_results, 'processed', COALESCE(array_length(p_ticket_ids, 1), 0));
END;
$$;

-- 6. Platform Bulk Action Invoices (with strict partner ownership check inside SQL)
CREATE OR REPLACE FUNCTION public.fn_platform_bulk_action_invoices(
    p_invoice_ids UUID[],
    p_action TEXT,
    p_actor_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_iid UUID;
    v_inst_pid UUID;
    v_found BOOLEAN;
    v_res JSONB;
    v_results JSONB := '[]'::jsonb;
    v_st TEXT;
BEGIN
    FOREACH v_iid IN ARRAY p_invoice_ids LOOP
        SELECT TRUE, i.partner_id INTO v_found, v_inst_pid
        FROM public.subscription_invoices si
        LEFT JOIN public.institutes i ON i.id = si.institute_id
        WHERE si.id = v_iid;

        IF NOT COALESCE(v_found, FALSE) THEN
            v_results := v_results || jsonb_build_array(jsonb_build_object('invoice_id', v_iid::text, 'success', FALSE, 'error', 'Not found'));
            v_found := FALSE;
            CONTINUE;
        END IF;

        IF NOT p_is_root AND (p_partner_id IS NULL OR v_inst_pid IS DISTINCT FROM p_partner_id) THEN
            RAISE EXCEPTION 'FORBIDDEN:%', v_iid;
        END IF;

        IF p_action IN ('mark_paid', 'void') THEN
            v_st := CASE WHEN p_action = 'mark_paid' THEN 'paid' ELSE 'void' END;
            v_res := COALESCE(public.fn_platform_update_invoice_status(v_iid, v_st, 'Bulk ' || v_st), '{}'::jsonb);
        ELSIF p_action = 'remind' THEN
            v_res := COALESCE(public.fn_platform_send_invoice_dunning_reminder(v_iid, p_actor_id), '{}'::jsonb);
        ELSE
            DELETE FROM public.subscription_invoices WHERE id = v_iid;
            v_res := jsonb_build_object('success', TRUE);
        END IF;
        v_results := v_results || jsonb_build_array(jsonb_build_object('invoice_id', v_iid::text) || v_res);
        v_found := FALSE;
    END LOOP;
    RETURN jsonb_build_object('results', v_results, 'processed', COALESCE(array_length(p_invoice_ids, 1), 0));
END;
$$;
