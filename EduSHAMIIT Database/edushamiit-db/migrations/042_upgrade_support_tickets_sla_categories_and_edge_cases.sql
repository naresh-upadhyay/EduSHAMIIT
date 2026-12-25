-- Migration 036: Upgrade IT Support Tickets (Platform & SaaS Categories, SLA Auto-Calc, Collision-Proof Codes, Reopen/Empty Edge Cases)

DO $$
BEGIN
    ALTER TABLE public.it_support_tickets
        DROP CONSTRAINT IF EXISTS it_support_tickets_category_check;

    ALTER TABLE public.it_support_tickets
        ADD CONSTRAINT it_support_tickets_category_check
        CHECK (category = ANY (ARRAY[
            'Login / Access'::text,
            'Academics'::text,
            'Fees'::text,
            'Documents'::text,
            'Notifications'::text,
            'Library'::text,
            'Transport'::text,
            'Performance'::text,
            'User Management'::text,
            'System'::text,
            'Others'::text,
            'Partner Onboarding'::text,
            'Custom Domain & SSL'::text,
            'Quota & Licensing'::text,
            'Billing & RevShare'::text,
            'API & Webhooks'::text,
            'LiveKit & Media'::text,
            'Security & RBAC'::text,
            'Data & Backups'::text
        ]));
END $$;

CREATE OR REPLACE FUNCTION public.fn_platform_create_ticket(
    p_institute_id uuid,
    p_subject text,
    p_description text,
    p_category text,
    p_priority text,
    p_requested_by_id uuid,
    p_assigned_to_id uuid DEFAULT NULL::uuid,
    p_actor_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := gen_random_uuid();
    v_code TEXT;
    v_attempts INT := 0;
    v_req_id UUID := COALESCE(p_requested_by_id, p_actor_id);
    v_cat TEXT := COALESCE(NULLIF(TRIM(p_category), ''), 'Others');
    v_pri TEXT := COALESCE(NULLIF(TRIM(p_priority), ''), 'Medium');
    v_sla TIMESTAMPTZ;
    v_row JSONB;
BEGIN
    IF NULLIF(TRIM(p_subject), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Ticket subject is required');
    END IF;
    IF v_req_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Requester ID is required');
    END IF;
    IF v_pri NOT IN ('Low', 'Medium', 'High', 'Critical') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid ticket priority: ' || v_pri);
    END IF;

    v_sla := NOW() + CASE v_pri
        WHEN 'Critical' THEN INTERVAL '4 hours'
        WHEN 'High' THEN INTERVAL '8 hours'
        WHEN 'Medium' THEN INTERVAL '24 hours'
        ELSE INTERVAL '72 hours'
    END;

    LOOP
        v_attempts := v_attempts + 1;
        IF v_attempts <= 5 THEN
            v_code := 'TKT-' || TO_CHAR(NOW(), 'YYYY') || '-' || LPAD((FLOOR(RANDOM() * 9000 + 1000))::INT::TEXT, 4, '0');
        ELSE
            v_code := 'TKT-' || TO_CHAR(NOW(), 'YYYY') || '-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 6));
        END IF;
        EXIT WHEN NOT EXISTS (SELECT 1 FROM public.it_support_tickets WHERE ticket_code = v_code);
    END LOOP;

    INSERT INTO public.it_support_tickets (
        id, ticket_code, institute_id, subject, description, category, priority, status,
        requested_by_id, assigned_to_id, sla_due_at, created_by, updated_by, source_portal
    )
    VALUES (
        v_id,
        v_code,
        p_institute_id,
        TRIM(p_subject),
        NULLIF(TRIM(COALESCE(p_description, '')), ''),
        v_cat,
        v_pri,
        'Open',
        v_req_id,
        p_assigned_to_id,
        v_sla,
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
EXCEPTION WHEN check_violation THEN
    RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid ticket category or priority');
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_update_ticket_full(
    p_ticket_id uuid,
    p_status text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_category text DEFAULT NULL::text,
    p_assigned_to_id uuid DEFAULT NULL::uuid,
    p_clear_assignee boolean DEFAULT false,
    p_escalated_to uuid DEFAULT NULL::uuid,
    p_escalation_level integer DEFAULT NULL::integer,
    p_resolution_summary text DEFAULT NULL::text,
    p_actor_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_existing public.it_support_tickets%ROWTYPE;
    v_new_status TEXT;
    v_new_priority TEXT;
    v_new_sla TIMESTAMPTZ;
    v_row JSONB;
BEGIN
    SELECT * INTO v_existing FROM public.it_support_tickets WHERE id = p_ticket_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Ticket not found');
    END IF;

    v_new_status := COALESCE(NULLIF(TRIM(p_status), ''), v_existing.status);
    IF v_new_status NOT IN ('Open', 'In Progress', 'Pending User', 'Escalated', 'Resolved', 'Closed') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid ticket status: ' || v_new_status);
    END IF;

    v_new_priority := COALESCE(NULLIF(TRIM(p_priority), ''), v_existing.priority);
    IF v_new_priority NOT IN ('Low', 'Medium', 'High', 'Critical') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid ticket priority: ' || v_new_priority);
    END IF;

    -- Recalculate SLA window if priority changed while ticket is still active
    IF p_priority IS NOT NULL AND TRIM(p_priority) <> '' AND v_new_priority <> v_existing.priority
       AND v_new_status NOT IN ('Resolved', 'Closed') THEN
        v_new_sla := v_existing.created_at + CASE v_new_priority
            WHEN 'Critical' THEN INTERVAL '4 hours'
            WHEN 'High' THEN INTERVAL '8 hours'
            WHEN 'Medium' THEN INTERVAL '24 hours'
            ELSE INTERVAL '72 hours'
        END;
    ELSE
        v_new_sla := COALESCE(v_existing.sla_due_at, v_existing.created_at + CASE v_new_priority
            WHEN 'Critical' THEN INTERVAL '4 hours'
            WHEN 'High' THEN INTERVAL '8 hours'
            WHEN 'Medium' THEN INTERVAL '24 hours'
            ELSE INTERVAL '72 hours'
        END);
    END IF;

    UPDATE public.it_support_tickets
    SET status = v_new_status,
        priority = v_new_priority,
        category = COALESCE(NULLIF(TRIM(p_category), ''), category),
        assigned_to_id = CASE WHEN p_clear_assignee THEN NULL ELSE COALESCE(p_assigned_to_id, assigned_to_id) END,
        escalated_to_platform_user_id = COALESCE(p_escalated_to, escalated_to_platform_user_id),
        escalation_level = COALESCE(p_escalation_level, escalation_level),
        resolution_summary = COALESCE(p_resolution_summary, resolution_summary),
        sla_due_at = v_new_sla,
        resolved_at = CASE
            WHEN v_new_status IN ('Resolved', 'Closed') THEN COALESCE(resolved_at, NOW())
            ELSE NULL
        END,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_ticket_id
    RETURNING to_jsonb(it_support_tickets.*) INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'ticket_id', p_ticket_id, 'data', v_row);
EXCEPTION WHEN check_violation THEN
    RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid ticket category, priority, or status');
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_ticket_message_post(
    p_ticket_id uuid,
    p_sender_id uuid,
    p_message text,
    p_message_type text DEFAULT 'conversation'::text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := gen_random_uuid();
    v_type TEXT := CASE WHEN LOWER(COALESCE(p_message_type, 'conversation')) = 'note' THEN 'note' ELSE 'conversation' END;
    v_clean_msg TEXT := TRIM(COALESCE(p_message, ''));
    v_res JSONB;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.it_support_tickets WHERE id = p_ticket_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Ticket not found');
    END IF;
    IF v_clean_msg = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Message cannot be empty');
    END IF;

    INSERT INTO public.it_support_ticket_messages (
        id, ticket_id, sender_id, message, message_type, created_by, updated_by
    )
    VALUES (
        v_id, p_ticket_id, p_sender_id, v_clean_msg, v_type, p_sender_id, p_sender_id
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
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_tickets_dashboard(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_category text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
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
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 10), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 10), 1), 200);
    v_stats JSONB;
    v_total BIGINT := 0;
    v_tickets JSONB := '[]'::jsonb;
BEGIN
    SELECT jsonb_build_object(
        'total', jsonb_build_object('value', COUNT(*), 'trend', '0%', 'is_up', TRUE),
        'open', jsonb_build_object('value', COUNT(*) FILTER (WHERE t.status = 'Open'), 'trend', '0%', 'is_up', TRUE),
        'in_progress', jsonb_build_object('value', COUNT(*) FILTER (WHERE t.status = 'In Progress'), 'trend', '0%', 'is_up', TRUE),
        'pending', jsonb_build_object('value', COUNT(*) FILTER (WHERE t.status = 'Pending User'), 'trend', '0%', 'is_up', TRUE),
        'escalated', jsonb_build_object('value', COUNT(*) FILTER (WHERE t.status = 'Escalated'), 'trend', '0%', 'is_up', FALSE),
        'resolved', jsonb_build_object('value', COUNT(*) FILTER (WHERE t.status = 'Resolved'), 'trend', '0%', 'is_up', TRUE),
        'closed', jsonb_build_object('value', COUNT(*) FILTER (WHERE t.status = 'Closed'), 'trend', '0%', 'is_up', TRUE)
    )
    INTO v_stats
    FROM public.it_support_tickets t
    LEFT JOIN public.institutes s ON s.id = t.institute_id
    WHERE (p_institute_id IS NULL OR t.institute_id = p_institute_id)
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id));

    WITH filtered AS (
        SELECT
            t.id,
            t.ticket_code,
            t.institute_id,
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
            t.resolved_at,
            t.first_response_at,
            t.created_at,
            t.updated_at,
            s.name AS institute_name,
            COALESCE(req_p.full_name, req_pu.full_name, 'Support User') AS requested_by_name,
            COALESCE(req_p.email, req_pu.email) AS requested_by_email,
            COALESCE(req_p.role, CASE WHEN req_pu.id IS NOT NULL THEN 'platform_user' END) AS requested_by_role,
            req_p.avatar_url AS requested_by_avatar,
            COALESCE(asg_p.full_name, asg_pu.full_name) AS assigned_to_name,
            COALESCE(asg_p.email, asg_pu.email) AS assigned_to_email,
            COALESCE(asg_p.role, CASE WHEN asg_pu.id IS NOT NULL THEN 'platform_user' END) AS assigned_to_role,
            asg_p.avatar_url AS assigned_to_avatar,
            esc.full_name AS escalated_to_name,
            (SELECT COUNT(*) FROM public.it_support_ticket_messages m WHERE m.ticket_id = t.id AND m.message_type = 'conversation') AS messages_count,
            (SELECT COUNT(*) FROM public.it_support_ticket_messages m WHERE m.ticket_id = t.id AND m.message_type = 'note') AS notes_count,
            (SELECT COUNT(*) FROM public.it_support_ticket_attachments a WHERE a.ticket_id = t.id) AS attachments_count,
            (SELECT COUNT(*) FROM public.platform_ticket_internal_notes n WHERE n.ticket_id = t.id) AS internal_notes_count
        FROM public.it_support_tickets t
        LEFT JOIN public.institutes s ON s.id = t.institute_id
        LEFT JOIN public.profiles req_p ON req_p.id = t.requested_by_id
        LEFT JOIN public.platform_users req_pu ON req_pu.id = t.requested_by_id
        LEFT JOIN public.profiles asg_p ON asg_p.id = t.assigned_to_id
        LEFT JOIN public.platform_users asg_pu ON asg_pu.id = t.assigned_to_id
        LEFT JOIN public.platform_users esc ON esc.id = t.escalated_to_platform_user_id
        WHERE (p_institute_id IS NULL OR t.institute_id = p_institute_id)
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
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
    ),
    paged AS (
        SELECT * FROM filtered
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('ticket_code', 'ticket_number') THEN LOWER(COALESCE(ticket_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('ticket_code', 'ticket_number') THEN LOWER(COALESCE(ticket_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'subject' THEN LOWER(COALESCE(subject, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'subject' THEN LOWER(COALESCE(subject, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'category' THEN LOWER(COALESCE(category, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'category' THEN LOWER(COALESCE(category, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'priority' THEN LOWER(COALESCE(priority, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'priority' THEN LOWER(COALESCE(priority, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(institute_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(institute_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('requested_by_name', 'requested_by') THEN LOWER(COALESCE(requested_by_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('requested_by_name', 'requested_by') THEN LOWER(COALESCE(requested_by_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('assigned_to_name', 'assigned_to') THEN LOWER(COALESCE(assigned_to_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('assigned_to_name', 'assigned_to') THEN LOWER(COALESCE(assigned_to_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'sla_due_at' THEN sla_due_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'sla_due_at' THEN sla_due_at END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(updated_at, created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(updated_at, created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN created_at END DESC NULLS LAST,
            created_at DESC
        LIMIT v_limit OFFSET v_offset
    )
    SELECT
        (SELECT COUNT(*) FROM filtered),
        COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', f.id,
                'ticket_code', f.ticket_code,
                'institute_id', f.institute_id,
                'institute_name', f.institute_name,
                'institute', CASE WHEN f.institute_id IS NOT NULL THEN jsonb_build_object('name', f.institute_name) ELSE NULL END,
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
                    'id', f.assigned_to_id,
                    'full_name', f.assigned_to_name,
                    'email', f.assigned_to_email,
                    'role', f.assigned_to_role,
                    'avatar_url', f.assigned_to_avatar
                ) ELSE NULL END,
                'escalation_level', f.escalation_level,
                'escalated_to_name', f.escalated_to_name,
                'sla_due_at', f.sla_due_at,
                'is_sla_breached', (f.sla_due_at IS NOT NULL AND f.sla_due_at < NOW() AND f.status NOT IN ('Resolved', 'Closed')),
                'resolution_summary', f.resolution_summary,
                'resolved_at', f.resolved_at,
                'first_response_at', f.first_response_at,
                'messages_count', f.messages_count,
                'notes_count', f.notes_count,
                'attachments_count', f.attachments_count,
                'internal_notes_count', f.internal_notes_count,
                'created_at', f.created_at,
                'updated_at', f.updated_at
            ))
            FROM paged f
        ), '[]'::jsonb)
    INTO v_total, v_tickets;

    RETURN jsonb_build_object(
        'tickets', v_tickets,
        'total_records', v_total,
        'stats', v_stats
    );
END;
$function$;
