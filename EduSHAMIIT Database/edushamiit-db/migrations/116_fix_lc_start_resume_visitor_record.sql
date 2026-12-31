-- Migration 116: Use typed %ROWTYPE records + explicit FOUND/boolean guards in
-- fn_lc_start_or_resume_conversation and fn_lc_admin_get_detail so PL/pgSQL never
-- raises ObjectNotInPrerequisiteState when a visitor record is unassigned or rotated.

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
    v_visitor public.live_chat_visitors%ROWTYPE;
    v_visitor_found BOOLEAN := FALSE;
    v_conv public.live_chat_conversations%ROWTYPE;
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
    v_visitor_found := FOUND;

    -- Strictly enforce tenant isolation for stored session tokens
    IF v_visitor_found THEN
        IF (v_partner_id IS NOT NULL AND (v_visitor.partner_id IS DISTINCT FROM v_partner_id OR v_visitor.institute_id IS NOT NULL))
           OR (v_partner_id IS NULL AND v_institute_id IS NOT NULL AND v_visitor.institute_id IS DISTINCT FROM v_institute_id) THEN
            v_visitor_found := FALSE;
            v_conv_id := NULL;
            v_session_token := encode(gen_random_bytes(24), 'hex');
        END IF;
    END IF;

    IF NOT v_visitor_found THEN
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
        v_visitor_found := TRUE;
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
