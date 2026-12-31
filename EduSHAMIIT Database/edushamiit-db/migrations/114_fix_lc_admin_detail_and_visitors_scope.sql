-- Migration 114: Fix fn_lc_admin_get_detail non-existent visitor columns (source_page/device/browser),
-- add partner_id tenant isolation to fn_lc_admin_list_visitors & related enquiries,
-- and isolate session_token per tenant in fn_lc_start_or_resume_conversation.

CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_detail(
    p_conversation_id UUID,
    p_institute_id UUID DEFAULT NULL::UUID,
    p_partner_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_c RECORD;
    v_v RECORD;
    v_agent_name TEXT;
    v_team_name TEXT;
    v_msgs JSONB := '[]'::jsonb;
    v_assigns JSONB := '[]'::jsonb;
    v_prev_convs JSONB := '[]'::jsonb;
    v_related_enq JSONB := '[]'::jsonb;
BEGIN
    SELECT * INTO v_c FROM public.live_chat_conversations
    WHERE id = p_conversation_id
      AND (
          (p_institute_id IS NOT NULL AND institute_id = p_institute_id)
          OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND partner_id = p_partner_id AND institute_id IS NULL)
          OR (p_institute_id IS NULL AND p_partner_id IS NULL)
      )
    LIMIT 1;
    IF v_c.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    SELECT * INTO v_v FROM public.live_chat_visitors WHERE id = v_c.visitor_id LIMIT 1;
    SELECT COALESCE(
        (SELECT NULLIF(TRIM(full_name), '') FROM public.profiles WHERE id = v_c.assigned_agent_id LIMIT 1),
        (SELECT NULLIF(TRIM(full_name), '') FROM public.platform_users WHERE id = v_c.assigned_agent_id LIMIT 1)
    ) INTO v_agent_name;
    IF v_agent_name IS NOT NULL AND v_agent_name LIKE '%@%' THEN
        v_agent_name := 'Support Agent';
    END IF;
    SELECT team_name INTO v_team_name FROM public.live_chat_teams WHERE id = v_c.assigned_team_id LIMIT 1;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', m.id,
            'sender_type', UPPER(COALESCE(m.sender_type, 'VISITOR')),
            'is_internal', m.is_internal,
            'sender_agent_id', m.sender_agent_id,
            'sender_name', CASE
                WHEN UPPER(COALESCE(m.sender_type, '')) IN ('AGENT', 'STAFF')
                    THEN COALESCE(NULLIF(TRIM(p.full_name), ''), NULLIF(TRIM(pu.full_name), ''), CASE WHEN m.sender_name LIKE '%@%' THEN 'Support Agent' ELSE NULLIF(TRIM(m.sender_name), '') END, 'Support Agent')
                ELSE m.sender_name
            END,
            'body_text', m.body_text,
            'body_html', m.body_html,
            'attachments', m.attachments,
            'quick_actions', m.quick_actions,
            'knowledge_sources', m.knowledge_sources,
            'ai_model', m.ai_model,
            'feedback', m.feedback,
            'created_at', m.created_at
        ) ORDER BY m.created_at ASC, m.id ASC
    ), '[]'::jsonb)
    INTO v_msgs
    FROM public.live_chat_messages m
    LEFT JOIN public.profiles p ON p.id = m.sender_agent_id
    LEFT JOIN public.platform_users pu ON pu.id = m.sender_agent_id
    WHERE m.conversation_id = v_c.id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', h.id,
            'previous_agent_name', COALESCE(pp.full_name, ppu.full_name),
            'new_agent_name', COALESCE(np.full_name, npu.full_name),
            'strategy', h.strategy,
            'reason', h.reason,
            'created_at', h.created_at
        ) ORDER BY h.created_at DESC
    ), '[]'::jsonb)
    INTO v_assigns
    FROM public.live_chat_assignment_history h
    LEFT JOIN public.profiles pp ON pp.id = h.previous_agent_id
    LEFT JOIN public.platform_users ppu ON ppu.id = h.previous_agent_id
    LEFT JOIN public.profiles np ON np.id = h.new_agent_id
    LEFT JOIN public.platform_users npu ON npu.id = h.new_agent_id
    WHERE h.conversation_id = v_c.id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object('id', oc.id, 'reference_number', oc.reference_number, 'status', oc.status, 'created_at', oc.created_at)
        ORDER BY oc.created_at DESC
    ), '[]'::jsonb)
    INTO v_prev_convs
    FROM public.live_chat_conversations oc
    WHERE oc.visitor_id = v_c.visitor_id AND oc.id <> v_c.id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object('id', cq.id, 'reference_number', cq.reference_number, 'subject', cq.subject, 'status', cq.status, 'created_at', cq.created_at)
        ORDER BY cq.created_at DESC
    ), '[]'::jsonb)
    INTO v_related_enq
    FROM public.contact_queries cq
    WHERE cq.id = v_c.linked_contact_query_id
       OR (
           v_v.email IS NOT NULL AND LOWER(cq.email) = LOWER(v_v.email)
           AND (
               (v_c.institute_id IS NOT NULL AND cq.institute_id = v_c.institute_id)
               OR (v_c.institute_id IS NULL AND v_c.partner_id IS NOT NULL AND cq.partner_id = v_c.partner_id AND cq.institute_id IS NULL)
               OR (v_c.institute_id IS NULL AND v_c.partner_id IS NULL)
           )
       );

    RETURN jsonb_build_object(
        'success', TRUE,
        'conversation', jsonb_build_object(
            'id', v_c.id,
            'institute_id', v_c.institute_id,
            'partner_id', v_c.partner_id,
            'reference_number', v_c.reference_number,
            'mode', v_c.mode,
            'status', v_c.status,
            'handover_status', v_c.handover_status,
            'priority', v_c.priority,
            'category_code', v_c.category_code,
            'department_code', v_c.department_code,
            'assigned_agent_id', v_c.assigned_agent_id,
            'assigned_agent_name', v_agent_name,
            'assigned_team_id', v_c.assigned_team_id,
            'assigned_team_name', v_team_name,
            'ai_handled', v_c.ai_handled,
            'agent_handled', v_c.agent_handled,
            'ai_summary', v_c.ai_summary,
            'ai_summary_verified', v_c.ai_summary_verified,
            'source_page', v_c.source_page,
            'linked_contact_query_id', v_c.linked_contact_query_id,
            'ring_status', v_c.ring_status,
            'ring_started_at', v_c.ring_started_at,
            'ring_expires_at', v_c.ring_expires_at,
            'ring_target_agent_ids', COALESCE(
                (SELECT jsonb_agg(x::TEXT) FROM unnest(v_c.ring_target_agent_ids) AS x),
                '[]'::jsonb
            ),
            'created_at', v_c.created_at
        ),
        'visitor', jsonb_build_object(
            'id', v_v.id,
            'anonymous_code', v_v.anonymous_code,
            'full_name', COALESCE(NULLIF(v_v.full_name, ''), v_v.anonymous_code),
            'email', v_v.email,
            'mobile_number', v_v.mobile_number,
            'visitor_type', v_v.visitor_type,
            'source_page', COALESCE(NULLIF(v_v.current_page, ''), v_c.source_page, '/'),
            'current_page', COALESCE(NULLIF(v_v.current_page, ''), '/'),
            'entry_page', COALESCE(NULLIF(v_v.entry_page, ''), '/'),
            'country', v_v.country,
            'device', COALESCE(NULLIF(v_v.device_type, ''), v_v.metadata->>'device'),
            'browser', COALESCE(NULLIF(v_v.metadata->>'browser', ''), NULLIF(v_v.user_agent, '')),
            'is_online', v_v.is_online,
            'is_blocked', v_v.is_blocked,
            'first_visit_at', v_v.first_visit_at,
            'last_seen_at', v_v.last_seen_at
        ),
        'messages', v_msgs,
        'assignment_history', v_assigns,
        'previous_conversations', v_prev_convs,
        'related_enquiries', v_related_enq
    );
END;
$function$;


DROP FUNCTION IF EXISTS public.fn_lc_admin_list_visitors(UUID, TEXT, TEXT);
CREATE OR REPLACE FUNCTION public.fn_lc_admin_list_visitors(
    p_institute_id UUID DEFAULT NULL::UUID,
    p_sort_by TEXT DEFAULT 'last_seen_at'::TEXT,
    p_sort_dir TEXT DEFAULT 'DESC'::TEXT,
    p_partner_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_data JSONB := '[]'::jsonb;
    v_sb TEXT := LOWER(TRIM(COALESCE(NULLIF(p_sort_by, ''), 'last_seen_at')));
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    SELECT COALESCE(jsonb_agg(sub.row_obj ORDER BY sub.rn), '[]'::jsonb)
    INTO v_data
    FROM (
        SELECT to_jsonb(v) || jsonb_build_object(
            'conversation_count', COUNT(c.id),
            'active_conversation_id', MAX(c.id::TEXT) FILTER (WHERE c.status NOT IN ('Resolved', 'Closed')),
            'active_handover_status', MAX(c.handover_status) FILTER (WHERE c.status NOT IN ('Resolved', 'Closed')),
            'duration_minutes', ROUND(EXTRACT(EPOCH FROM (v.last_seen_at - v.first_visit_at)) / 60.0, 1)
        ) AS row_obj,
        ROW_NUMBER() OVER (ORDER BY
            CASE WHEN v_sb IN ('full_name', 'visitor_name', 'name') AND v_sd = 'ASC' THEN LOWER(COALESCE(NULLIF(v.full_name, ''), v.anonymous_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sb IN ('full_name', 'visitor_name', 'name') AND v_sd = 'DESC' THEN LOWER(COALESCE(NULLIF(v.full_name, ''), v.anonymous_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'anonymous_code' AND v_sd = 'ASC' THEN LOWER(COALESCE(v.anonymous_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'anonymous_code' AND v_sd = 'DESC' THEN LOWER(COALESCE(v.anonymous_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'email' AND v_sd = 'ASC' THEN LOWER(COALESCE(v.email, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'email' AND v_sd = 'DESC' THEN LOWER(COALESCE(v.email, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'mobile_number' AND v_sd = 'ASC' THEN LOWER(COALESCE(v.mobile_number, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'mobile_number' AND v_sd = 'DESC' THEN LOWER(COALESCE(v.mobile_number, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'current_page' AND v_sd = 'ASC' THEN LOWER(COALESCE(v.current_page, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'current_page' AND v_sd = 'DESC' THEN LOWER(COALESCE(v.current_page, '')) END DESC NULLS LAST,
            CASE WHEN v_sb IN ('is_online', 'status') AND v_sd = 'ASC' THEN (CASE WHEN v.is_blocked THEN 2 WHEN v.is_online THEN 0 ELSE 1 END) END ASC NULLS LAST,
            CASE WHEN v_sb IN ('is_online', 'status') AND v_sd = 'DESC' THEN (CASE WHEN v.is_blocked THEN 2 WHEN v.is_online THEN 0 ELSE 1 END) END DESC NULLS LAST,
            CASE WHEN v_sb = 'conversation_count' AND v_sd = 'ASC' THEN COUNT(c.id) END ASC NULLS LAST,
            CASE WHEN v_sb = 'conversation_count' AND v_sd = 'DESC' THEN COUNT(c.id) END DESC NULLS LAST,
            CASE WHEN v_sb = 'duration_minutes' AND v_sd = 'ASC' THEN EXTRACT(EPOCH FROM (v.last_seen_at - v.first_visit_at)) END ASC NULLS LAST,
            CASE WHEN v_sb = 'duration_minutes' AND v_sd = 'DESC' THEN EXTRACT(EPOCH FROM (v.last_seen_at - v.first_visit_at)) END DESC NULLS LAST,
            CASE WHEN v_sb = 'last_seen_at' AND v_sd = 'ASC' THEN v.last_seen_at END ASC NULLS LAST,
            v.last_seen_at DESC NULLS LAST, v.id ASC
        ) AS rn
        FROM public.live_chat_visitors v
        LEFT JOIN public.live_chat_conversations c ON c.visitor_id = v.id
        WHERE (
            (p_institute_id IS NOT NULL AND v.institute_id = p_institute_id)
            OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND v.partner_id = p_partner_id AND v.institute_id IS NULL)
            OR (p_institute_id IS NULL AND p_partner_id IS NULL)
        )
        GROUP BY v.id
        ORDER BY rn
        LIMIT 100
    ) sub;

    RETURN v_data;
END;
$function$;


CREATE OR REPLACE FUNCTION public.fn_lc_start_or_resume_conversation(p_payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_partner_id UUID := NULLIF(p_payload->>'partner_id', '')::UUID;
    v_institute_id UUID := NULLIF(p_payload->>'institute_id', '')::UUID;
    v_session_token TEXT := TRIM(COALESCE(p_payload->>'session_token', ''));
    v_conv_id UUID := NULLIF(p_payload->>'conversation_id', '')::UUID;
    v_mode TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'mode'), ''), 'HYBRID'));
    v_category_code TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'category_code'), ''), 'GENERAL'));
    v_source_page TEXT := COALESCE(NULLIF(TRIM(p_payload->>'source_page'), ''), '/');
    v_visitor RECORD;
    v_conv RECORD;
    v_has_conv BOOLEAN := FALSE;
    v_cfg JSONB := '{}'::jsonb;
    v_pw_cfg JSONB := '{}'::jsonb;
    v_ref TEXT;
    v_messages JSONB := '[]'::jsonb;
    v_welcome TEXT;
    v_assistant_name TEXT := 'Support Assistant';
BEGIN
    IF v_partner_id IS NULL AND v_institute_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.institutes WHERE id = v_institute_id AND deleted_at IS NULL)
           AND EXISTS (SELECT 1 FROM public.federated_partners WHERE id = v_institute_id AND deleted_at IS NULL) THEN
            v_partner_id := v_institute_id;
            v_institute_id := NULL;
        END IF;
    END IF;

    IF v_partner_id IS NOT NULL THEN
        v_institute_id := NULL;
        v_pw_cfg := public.fn_get_public_website_config('partner', v_partner_id);
        v_assistant_name := COALESCE(NULLIF(BTRIM(v_pw_cfg ->> 'brand_name'), ''), 'Partner Portal') || ' Assistant';
        v_welcome := 'Hi there! Welcome to ' || COALESCE(NULLIF(BTRIM(v_pw_cfg ->> 'brand_name'), ''), 'our portal') || '. How can I help you today?';
    ELSIF v_institute_id IS NULL THEN
        SELECT id INTO v_institute_id FROM public.institutes ORDER BY created_at ASC LIMIT 1;
    END IF;

    IF v_session_token = '' THEN
        v_session_token := encode(gen_random_bytes(24), 'hex');
    END IF;

    SELECT * INTO v_visitor FROM public.live_chat_visitors WHERE session_token = v_session_token LIMIT 1;

    -- Strictly enforce tenant isolation for stored session tokens
    IF v_visitor.id IS NOT NULL THEN
        IF (v_partner_id IS NOT NULL AND (v_visitor.partner_id IS DISTINCT FROM v_partner_id OR v_visitor.institute_id IS NOT NULL))
           OR (v_partner_id IS NULL AND v_institute_id IS NOT NULL AND v_visitor.institute_id IS DISTINCT FROM v_institute_id) THEN
            v_visitor := NULL;
            v_conv_id := NULL;
            v_session_token := encode(gen_random_bytes(24), 'hex');
        END IF;
    END IF;

    IF v_visitor.id IS NULL THEN
        INSERT INTO public.live_chat_visitors (
            institute_id, partner_id, session_token, anonymous_code, full_name, email, mobile_number, country,
            visitor_type, current_page, entry_page, user_agent, device_type
        ) VALUES (
            v_institute_id, v_partner_id, v_session_token,
            'VIS-' || upper(substr(encode(gen_random_bytes(3), 'hex'), 1, 6)),
            NULLIF(TRIM(p_payload->>'full_name'), ''),
            NULLIF(LOWER(TRIM(p_payload->>'email')), ''),
            NULLIF(TRIM(p_payload->>'mobile_number'), ''),
            NULLIF(TRIM(p_payload->>'country'), ''),
            CASE WHEN NULLIF(TRIM(p_payload->>'email'), '') IS NOT NULL THEN 'Identified' ELSE 'Anonymous' END,
            v_source_page, v_source_page,
            p_payload->>'user_agent', p_payload->>'device_type'
        )
        RETURNING * INTO v_visitor;
    ELSE
        IF v_visitor.is_blocked THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Chat access is restricted for this session.');
        END IF;

        UPDATE public.live_chat_visitors
        SET
            full_name = COALESCE(NULLIF(TRIM(p_payload->>'full_name'), ''), full_name),
            email = COALESCE(NULLIF(LOWER(TRIM(p_payload->>'email')), ''), email),
            mobile_number = COALESCE(NULLIF(TRIM(p_payload->>'mobile_number'), ''), mobile_number),
            country = COALESCE(NULLIF(TRIM(p_payload->>'country'), ''), country),
            visitor_type = CASE WHEN COALESCE(NULLIF(TRIM(p_payload->>'email'), ''), email) IS NOT NULL THEN 'Identified' ELSE visitor_type END,
            current_page = v_source_page,
            is_online = TRUE,
            last_seen_at = NOW(),
            updated_at = NOW()
        WHERE id = v_visitor.id
        RETURNING * INTO v_visitor;
    END IF;

    IF v_conv_id IS NOT NULL THEN
        SELECT * INTO v_conv FROM public.live_chat_conversations WHERE id = v_conv_id AND visitor_id = v_visitor.id LIMIT 1;
        IF FOUND THEN v_has_conv := TRUE; END IF;
    END IF;

    IF NOT v_has_conv AND COALESCE((p_payload->>'force_new')::BOOLEAN, FALSE) = FALSE THEN
        SELECT * INTO v_conv
        FROM public.live_chat_conversations
        WHERE visitor_id = v_visitor.id AND status NOT IN ('Resolved', 'Closed')
        ORDER BY last_activity_at DESC LIMIT 1;
        IF FOUND THEN v_has_conv := TRUE; END IF;
    END IF;

    IF NOT v_has_conv THEN
        v_ref := public.fn_lc_generate_reference();
        INSERT INTO public.live_chat_conversations (
            institute_id, partner_id, visitor_id, reference_number, mode, status, handover_status,
            category_code, source_page, ai_handled, agent_handled, sla_due_at, last_activity_at
        ) VALUES (
            v_institute_id, v_partner_id, v_visitor.id, v_ref, v_mode, 'Open',
            CASE WHEN v_mode = 'LIVE_AGENT' THEN 'CONNECTING' ELSE 'AI_ACTIVE' END,
            v_category_code, v_source_page, (v_mode <> 'LIVE_AGENT'), FALSE,
            NOW() + INTERVAL '15 minutes', NOW()
        )
        RETURNING * INTO v_conv;

        IF v_partner_id IS NULL AND v_institute_id IS NOT NULL THEN
            SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
            INTO v_cfg FROM public.live_chat_configs WHERE institute_id = v_institute_id LIMIT 1;
            v_assistant_name := COALESCE(NULLIF(v_cfg->'ai'->>'assistant_name', ''), 'Virtual Assistant');
            v_welcome := COALESCE(NULLIF(v_cfg->'widget'->>'welcome_message', ''), 'Hi there! How can I help you today?');
        END IF;

        INSERT INTO public.live_chat_messages (
            conversation_id, institute_id, partner_id, sender_type, is_internal, sender_name, body_text, quick_actions
        ) VALUES (
            v_conv.id, v_institute_id, v_partner_id, 'AI', FALSE,
            COALESCE(NULLIF(v_assistant_name, ''), 'Virtual Assistant'),
            COALESCE(NULLIF(v_welcome, ''), 'Hi there! How can I help you today?'),
            COALESCE(v_cfg->'widget'->'quick_topics', '[]'::jsonb)
        );
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', m.id, 'sender_type', m.sender_type,
            'sender_name', CASE
                WHEN m.sender_type IN ('AGENT', 'STAFF') THEN COALESCE(NULLIF(TRIM(p.full_name), ''), CASE WHEN m.sender_name LIKE '%@%' THEN 'Support Agent' ELSE NULLIF(TRIM(m.sender_name), '') END, 'Support Agent')
                ELSE m.sender_name
            END,
            'body_text', m.body_text, 'body_html', m.body_html,
            'attachments', m.attachments, 'quick_actions', m.quick_actions,
            'knowledge_sources', m.knowledge_sources, 'feedback', m.feedback,
            'created_at', m.created_at
        ) ORDER BY m.created_at ASC
    ), '[]'::jsonb)
    INTO v_messages
    FROM public.live_chat_messages m
    LEFT JOIN public.profiles p ON p.id = m.sender_agent_id
    WHERE m.conversation_id = v_conv.id AND m.is_internal = FALSE;

    RETURN jsonb_build_object(
        'success', TRUE,
        'session_token', v_session_token,
        'visitor', jsonb_build_object(
            'id', v_visitor.id, 'anonymous_code', v_visitor.anonymous_code,
            'full_name', v_visitor.full_name, 'email', v_visitor.email,
            'mobile_number', v_visitor.mobile_number
        ),
        'conversation', jsonb_build_object(
            'id', v_conv.id,
            'institute_id', v_conv.institute_id,
            'partner_id', v_conv.partner_id,
            'reference_number', v_conv.reference_number,
            'mode', v_conv.mode, 'status', v_conv.status,
            'handover_status', v_conv.handover_status,
            'category_code', v_conv.category_code,
            'assigned_agent_id', v_conv.assigned_agent_id,
            'created_at', v_conv.created_at
        ),
        'messages', v_messages
    );
END;
$function$;
