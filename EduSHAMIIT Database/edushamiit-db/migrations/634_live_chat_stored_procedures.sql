-- Migration 634: Enterprise Live Chat & Public Support Stored Procedures
-- EduSHAMIIT — Shami Innovation and Technologies LLP

BEGIN;

-- =========================================================================
-- 1. Generate Conversation Reference Number (CHT-YYYY-NNNNNN)
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_lc_generate_reference()
RETURNS TEXT
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN 'CHT-' || to_char(NOW(), 'YYYY') || '-' || lpad(nextval('public.seq_live_chat_ref')::TEXT, 6, '0');
END;
$$;

-- =========================================================================
-- 2. Public Bootstrap (Widget Config + Institution + Agent Online + Visitor History)
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_lc_get_public_bootstrap(
    p_school_id UUID DEFAULT NULL,
    p_session_token TEXT DEFAULT NULL,
    p_source_page TEXT DEFAULT '/'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_school_id UUID := p_school_id;
    v_school RECORD;
    v_cfg JSONB := '{}'::jsonb;
    v_sys RECORD;
    v_visitor RECORD;
    v_visitor_json JSONB := NULL;
    v_convs JSONB := '[]'::jsonb;
    v_cats JSONB := '[]'::jsonb;
    v_online_agents INTEGER := 0;
BEGIN
    IF v_school_id IS NULL THEN
        SELECT id INTO v_school_id FROM public.schools ORDER BY created_at ASC LIMIT 1;
    END IF;

    SELECT id, name, logo_url, phone, owner_email INTO v_school FROM public.schools WHERE id = v_school_id LIMIT 1;
    SELECT contact_email, contact_phone INTO v_sys FROM public.system_configurations WHERE school_id = v_school_id LIMIT 1;

    SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
    INTO v_cfg
    FROM public.live_chat_configs
    WHERE school_id = v_school_id
    LIMIT 1;

    SELECT COUNT(*) INTO v_online_agents
    FROM public.live_chat_agent_profiles
    WHERE school_id = v_school_id
      AND is_enabled = TRUE
      AND availability = 'Available';

    SELECT COALESCE((public.fn_get_lookup_by_code(v_school_id, 'CONTACT_ENQUIRY_CATEGORY', FALSE)->'values'), '[]'::jsonb)
    INTO v_cats;

    IF NULLIF(TRIM(COALESCE(p_session_token, '')), '') IS NOT NULL THEN
        SELECT * INTO v_visitor
        FROM public.live_chat_visitors
        WHERE session_token = TRIM(p_session_token)
          AND school_id = v_school_id
        LIMIT 1;

        IF v_visitor.id IS NOT NULL THEN
            UPDATE public.live_chat_visitors
            SET is_online = TRUE,
                current_page = COALESCE(NULLIF(TRIM(p_source_page), ''), current_page),
                last_seen_at = NOW(),
                updated_at = NOW()
            WHERE id = v_visitor.id;

            SELECT COALESCE(jsonb_agg(
                jsonb_build_object(
                    'id', c.id,
                    'reference_number', c.reference_number,
                    'mode', c.mode,
                    'status', c.status,
                    'handover_status', c.handover_status,
                    'category_code', c.category_code,
                    'last_message_preview', c.last_message_preview,
                    'last_activity_at', c.last_activity_at,
                    'unread_visitor_count', c.unread_visitor_count,
                    'created_at', c.created_at
                ) ORDER BY c.last_activity_at DESC
            ), '[]'::jsonb)
            INTO v_convs
            FROM public.live_chat_conversations c
            WHERE c.visitor_id = v_visitor.id;

            v_visitor_json := jsonb_build_object(
                'id', v_visitor.id,
                'anonymous_code', v_visitor.anonymous_code,
                'full_name', v_visitor.full_name,
                'email', v_visitor.email,
                'mobile_number', v_visitor.mobile_number,
                'is_blocked', v_visitor.is_blocked
            );
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'school_id', v_school_id,
        'institution', jsonb_build_object(
            'id', v_school.id,
            'name', COALESCE(v_school.name, 'School ERP'),
            'logo_url', v_school.logo_url,
            'support_email', COALESCE(v_sys.contact_email, v_school.owner_email, 'support@schoolerp.com'),
            'support_phone', COALESCE(v_sys.contact_phone, v_school.phone, '+91 98765 43210')
        ),
        'config', jsonb_build_object(
            'widget', COALESCE(v_cfg->'widget', '{}'::jsonb),
            'ai', jsonb_build_object(
                'enabled', COALESCE((v_cfg->'ai'->>'enabled')::BOOLEAN, TRUE),
                'maintenance_mode', COALESCE((v_cfg->'ai'->>'maintenance_mode')::BOOLEAN, FALSE),
                'fallback_message', v_cfg->'ai'->>'fallback_message',
                'assistant_name', COALESCE(v_cfg->'ai'->>'assistant_name', 'EduAI'),
                'supported_languages', COALESCE(v_cfg->'ai'->'supported_languages', '["English"]'::jsonb)
            ),
            'operations', jsonb_build_object(
                'live_chat_online', COALESCE((v_cfg->'operations'->>'live_chat_online')::BOOLEAN, TRUE) AND (v_online_agents > 0),
                'available_agents_count', v_online_agents,
                'max_attachment_mb', COALESCE((v_cfg->'operations'->>'max_attachment_mb')::INTEGER, 5),
                'allowed_extensions', COALESCE(v_cfg->'operations'->'allowed_extensions', '["pdf","jpg","jpeg","png","doc","docx"]'::jsonb)
            )
        ),
        'visitor', v_visitor_json,
        'previous_conversations', v_convs,
        'categories', v_cats
    );
END;
$$;

-- =========================================================================
-- 3. Create/Resume Visitor Session & Conversation
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_lc_start_or_resume_conversation(p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_school_id UUID := NULLIF(p_payload->>'school_id', '')::UUID;
    v_session_token TEXT := TRIM(COALESCE(p_payload->>'session_token', ''));
    v_conv_id UUID := NULLIF(p_payload->>'conversation_id', '')::UUID;
    v_mode TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'mode'), ''), 'HYBRID'));
    v_category_code TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'category_code'), ''), 'GENERAL'));
    v_source_page TEXT := COALESCE(NULLIF(TRIM(p_payload->>'source_page'), ''), '/');
    v_visitor RECORD;
    v_conv RECORD;
    v_has_conv BOOLEAN := FALSE;
    v_cfg JSONB := '{}'::jsonb;
    v_ref TEXT;
    v_messages JSONB := '[]'::jsonb;
    v_welcome TEXT;
BEGIN
    IF v_school_id IS NULL THEN
        SELECT id INTO v_school_id FROM public.schools ORDER BY created_at ASC LIMIT 1;
    END IF;
    IF v_session_token = '' THEN
        v_session_token := encode(gen_random_bytes(24), 'hex');
    END IF;

    SELECT * INTO v_visitor FROM public.live_chat_visitors WHERE session_token = v_session_token LIMIT 1;

    IF v_visitor.id IS NULL THEN
        INSERT INTO public.live_chat_visitors (
            school_id, session_token, anonymous_code, full_name, email, mobile_number, country,
            visitor_type, current_page, entry_page, user_agent, device_type
        ) VALUES (
            v_school_id, v_session_token,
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
        SELECT * INTO v_conv
        FROM public.live_chat_conversations
        WHERE id = v_conv_id AND visitor_id = v_visitor.id
        LIMIT 1;
        IF FOUND THEN
            v_has_conv := TRUE;
        END IF;
    END IF;

    IF NOT v_has_conv AND COALESCE((p_payload->>'force_new')::BOOLEAN, FALSE) = FALSE THEN
        SELECT * INTO v_conv
        FROM public.live_chat_conversations
        WHERE visitor_id = v_visitor.id AND status NOT IN ('Resolved', 'Closed')
        ORDER BY last_activity_at DESC
        LIMIT 1;
        IF FOUND THEN
            v_has_conv := TRUE;
        END IF;
    END IF;

    IF NOT v_has_conv THEN
        v_ref := public.fn_lc_generate_reference();
        INSERT INTO public.live_chat_conversations (
            school_id, visitor_id, reference_number, mode, status, handover_status,
            category_code, source_page, ai_handled, agent_handled, sla_due_at, last_activity_at
        ) VALUES (
            v_school_id, v_visitor.id, v_ref, v_mode, 'Open',
            CASE WHEN v_mode = 'LIVE_AGENT' THEN 'CONNECTING' ELSE 'AI_ACTIVE' END,
            v_category_code, v_source_page, (v_mode <> 'LIVE_AGENT'), FALSE,
            NOW() + INTERVAL '15 minutes', NOW()
        )
        RETURNING * INTO v_conv;

        SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
        INTO v_cfg
        FROM public.live_chat_configs WHERE school_id = v_school_id LIMIT 1;

        v_welcome := COALESCE(v_cfg->'widget'->>'welcome_message', 'Hi there! I''m EduAI, your virtual assistant. How can I help you today?');

        INSERT INTO public.live_chat_messages (
            conversation_id, school_id, sender_type, is_internal, sender_name, body_text, quick_actions
        ) VALUES (
            v_conv.id, v_school_id, 'AI', FALSE,
            COALESCE(v_cfg->'ai'->>'assistant_name', 'EduAI'),
            v_welcome,
            COALESCE(v_cfg->'widget'->'quick_topics', '[]'::jsonb)
        );
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', m.id,
            'sender_type', m.sender_type,
            'sender_name', CASE
                WHEN m.sender_type IN ('AGENT', 'STAFF') THEN COALESCE(NULLIF(TRIM(p.full_name), ''), CASE WHEN m.sender_name LIKE '%@%' THEN 'Support Agent' ELSE NULLIF(TRIM(m.sender_name), '') END, 'Support Agent')
                ELSE m.sender_name
            END,
            'body_text', m.body_text,
            'body_html', m.body_html,
            'attachments', m.attachments,
            'quick_actions', m.quick_actions,
            'knowledge_sources', m.knowledge_sources,
            'feedback', m.feedback,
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
            'id', v_visitor.id,
            'anonymous_code', v_visitor.anonymous_code,
            'full_name', v_visitor.full_name,
            'email', v_visitor.email,
            'mobile_number', v_visitor.mobile_number
        ),
        'conversation', jsonb_build_object(
            'id', v_conv.id,
            'school_id', v_conv.school_id,
            'reference_number', v_conv.reference_number,
            'mode', v_conv.mode,
            'status', v_conv.status,
            'handover_status', v_conv.handover_status,
            'category_code', v_conv.category_code,
            'assigned_agent_id', v_conv.assigned_agent_id,
            'created_at', v_conv.created_at
        ),
        'messages', v_messages
    );
END;
$$;

-- =========================================================================
-- 4. Strictly Isolated PUBLIC Knowledge Base Search (is_public = TRUE ONLY!)
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_lc_public_search_knowledge(
    p_school_id UUID,
    p_query TEXT,
    p_limit INTEGER DEFAULT 5
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_q TEXT := TRIM(COALESCE(p_query, ''));
    v_tsq TSQUERY;
    v_results JSONB := '[]'::jsonb;
BEGIN
    IF v_q = '' THEN
        RETURN '[]'::jsonb;
    END IF;

    v_tsq := websearch_to_tsquery('english', v_q);

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_results
    FROM (
        SELECT
            kb.id,
            kb.title,
            kb.subject,
            kb.category,
            kb.content_type,
            kb.source,
            kb.summary,
            kb.content,
            kb.tags,
            kb.metadata,
            (
                ts_rank(
                    to_tsvector('english', COALESCE(kb.title, '') || ' ' || COALESCE(kb.subject, '') || ' ' || COALESCE(kb.summary, '') || ' ' || COALESCE(kb.content, '')),
                    v_tsq
                ) * 10.0 +
                CASE WHEN COALESCE(kb.title, '') ILIKE ('%' || v_q || '%') THEN 5.0 ELSE 0.0 END +
                CASE WHEN COALESCE(kb.content, '') ILIKE ('%' || v_q || '%') THEN 2.0 ELSE 0.0 END
            ) AS score
        FROM public.knowledge_base kb
        WHERE kb.is_public = TRUE
          AND kb.status = 'PUBLISHED'
          AND (p_school_id IS NULL OR kb.school_id = p_school_id OR kb.school_id IS NULL)
          AND (
              to_tsvector('english', COALESCE(kb.title, '') || ' ' || COALESCE(kb.subject, '') || ' ' || COALESCE(kb.summary, '') || ' ' || COALESCE(kb.content, '')) @@ v_tsq
              OR kb.title ILIKE ('%' || v_q || '%')
              OR kb.content ILIKE ('%' || v_q || '%')
              OR EXISTS (
                  SELECT 1 FROM jsonb_array_elements_text(COALESCE(kb.tags, '[]'::jsonb)) tg
                  WHERE v_q ILIKE ('%' || tg || '%') OR tg ILIKE ('%' || v_q || '%')
              )
          )
        ORDER BY score DESC, kb.updated_at DESC
        LIMIT LEAST(GREATEST(COALESCE(p_limit, 5), 1), 10)
    ) t;

    RETURN v_results;
END;
$$;

-- =========================================================================
-- 5. Human Agent Handover + Availability Check + Auto-Assignment
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_lc_request_human_handover(
    p_conversation_id UUID,
    p_session_token TEXT,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_conv RECORD;
    v_visitor RECORD;
    v_cfg JSONB := '{}'::jsonb;
    v_strategy TEXT := 'LEAST_ACTIVE';
    v_dept TEXT;
    v_cat TEXT;
    v_agent_id UUID := NULL;
    v_agent_name TEXT := NULL;
    v_team_id UUID := NULL;
    v_online_ok BOOLEAN := TRUE;
    v_new_handover TEXT;
    v_new_status TEXT;
    v_sys_text TEXT;
    v_summary JSONB := p_payload->'ai_summary';
BEGIN
    SELECT * INTO v_conv FROM public.live_chat_conversations WHERE id = p_conversation_id LIMIT 1;
    IF v_conv.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    SELECT * INTO v_visitor FROM public.live_chat_visitors WHERE id = v_conv.visitor_id LIMIT 1;
    IF v_visitor.session_token <> TRIM(COALESCE(p_session_token, '')) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Session verification failed');
    END IF;

    -- Update visitor identity if supplied prior to handover
    IF NULLIF(TRIM(p_payload->>'full_name'), '') IS NOT NULL OR NULLIF(TRIM(p_payload->>'email'), '') IS NOT NULL THEN
        UPDATE public.live_chat_visitors
        SET
            full_name = COALESCE(NULLIF(TRIM(p_payload->>'full_name'), ''), full_name),
            email = COALESCE(NULLIF(LOWER(TRIM(p_payload->>'email')), ''), email),
            mobile_number = COALESCE(NULLIF(TRIM(p_payload->>'mobile_number'), ''), mobile_number),
            visitor_type = 'Identified',
            updated_at = NOW()
        WHERE id = v_visitor.id;
    END IF;

    v_cat := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'category_code'), ''), v_conv.category_code, 'GENERAL'));
    v_dept := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'department_code'), ''), v_conv.department_code, 'GENERAL'));

    SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
    INTO v_cfg FROM public.live_chat_configs WHERE school_id = v_conv.school_id LIMIT 1;

    v_online_ok := COALESCE((v_cfg->'operations'->>'live_chat_online')::BOOLEAN, TRUE);
    v_strategy := UPPER(COALESCE(v_cfg->'operations'->>'assignment_strategy', 'LEAST_ACTIVE'));

    IF v_online_ok THEN
        -- Find an available, enabled agent below concurrency limit
        SELECT ap.profile_id, p.full_name
        INTO v_agent_id, v_agent_name
        FROM public.live_chat_agent_profiles ap
        JOIN public.profiles p ON p.id = ap.profile_id
        LEFT JOIN (
            SELECT assigned_agent_id, COUNT(*) AS active_cnt
            FROM public.live_chat_conversations
            WHERE school_id = v_conv.school_id AND status NOT IN ('Resolved', 'Closed')
            GROUP BY assigned_agent_id
        ) ac ON ac.assigned_agent_id = ap.profile_id
        WHERE ap.school_id = v_conv.school_id
          AND ap.is_enabled = TRUE
          AND ap.availability = 'Available'
          AND COALESCE(ac.active_cnt, 0) < ap.max_concurrent_chats
        ORDER BY
            CASE WHEN ap.departments ? v_dept THEN 0 ELSE 1 END ASC,
            CASE WHEN v_strategy = 'ROUND_ROBIN' THEN EXTRACT(EPOCH FROM COALESCE(ap.last_assigned_at, '1970-01-01'::timestamptz))
                 ELSE COALESCE(ac.active_cnt, 0)::NUMERIC END ASC,
            ap.profile_id ASC
        LIMIT 1;
    END IF;

    SELECT id INTO v_team_id
    FROM public.live_chat_teams
    WHERE school_id = v_conv.school_id AND is_active = TRUE
    ORDER BY (CASE WHEN department_code = v_dept THEN 0 ELSE 1 END) ASC, created_at ASC
    LIMIT 1;

    IF NOT v_online_ok THEN
        v_new_handover := 'SUPPORT_UNAVAILABLE';
        v_new_status := 'Waiting';
        v_sys_text := 'Human agents are currently offline. You can continue chatting with EduAI or submit a formal enquiry below.';
    ELSIF v_agent_id IS NOT NULL THEN
        v_new_handover := 'AGENT_ASSIGNED';
        v_new_status := 'Open';
        v_sys_text := 'Connecting you to support agent ' || COALESCE(v_agent_name, 'Agent') || '. Wait for agent acceptance.';
        UPDATE public.live_chat_agent_profiles SET last_assigned_at = NOW() WHERE profile_id = v_agent_id;
    ELSE
        v_new_handover := 'WAITING_FOR_AGENT';
        v_new_status := 'Waiting';
        v_sys_text := 'All support agents are currently busy. You have been placed in the priority support queue.';
    END IF;

    UPDATE public.live_chat_conversations
    SET
        mode = 'HYBRID',
        status = v_new_status,
        handover_status = v_new_handover,
        category_code = v_cat,
        department_code = v_dept,
        assigned_agent_id = COALESCE(v_agent_id, assigned_agent_id),
        assigned_team_id = COALESCE(v_team_id, assigned_team_id),
        assigned_at = CASE WHEN v_agent_id IS NOT NULL THEN NOW() ELSE assigned_at END,
        ai_summary = COALESCE(v_summary, ai_summary),
        last_activity_at = NOW(),
        updated_at = NOW()
    WHERE id = v_conv.id;

    INSERT INTO public.live_chat_assignment_history (
        conversation_id, school_id, previous_agent_id, new_agent_id, new_team_id, strategy, reason
    ) VALUES (
        v_conv.id, v_conv.school_id, v_conv.assigned_agent_id, v_agent_id, v_team_id, v_strategy, 'Visitor requested human handover'
    );

    INSERT INTO public.live_chat_messages (
        conversation_id, school_id, sender_type, is_internal, sender_name, body_text
    ) VALUES (
        v_conv.id, v_conv.school_id, 'SYSTEM', FALSE, 'System', v_sys_text
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'conversation_id', v_conv.id,
        'reference_number', v_conv.reference_number,
        'handover_status', v_new_handover,
        'status', v_new_status,
        'assigned_agent_id', v_agent_id,
        'assigned_agent_name', v_agent_name,
        'system_message', v_sys_text,
        'support_available', v_online_ok
    );
END;
$$;

-- =========================================================================
-- 6. Admin Inbox KPIs & Conversation List
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_inbox(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_role TEXT,
    p_filters JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_role TEXT := LOWER(COALESCE(p_actor_role, ''));
    v_view_all BOOLEAN := v_role IN ('super_admin', 'admin', 'director', 'principal');
    v_tab TEXT := UPPER(COALESCE(NULLIF(p_filters->>'tab', ''), 'ALL'));
    v_search TEXT := NULLIF(TRIM(COALESCE(p_filters->>'search', '')), '');
    v_status TEXT := NULLIF(TRIM(COALESCE(p_filters->>'status', '')), '');
    v_priority TEXT := NULLIF(TRIM(COALESCE(p_filters->>'priority', '')), '');
    v_page INTEGER := GREATEST(COALESCE((p_filters->>'page')::INTEGER, 1), 1);
    v_page_size INTEGER := LEAST(GREATEST(COALESCE((p_filters->>'page_size')::INTEGER, 15), 1), 100);
    v_offset INTEGER := (v_page - 1) * v_page_size;
    v_kpis JSONB;
    v_rows JSONB := '[]'::jsonb;
    v_total BIGINT := 0;
BEGIN
    SELECT jsonb_build_object(
        'total_conversations', COUNT(*),
        'handled_by_agents', COUNT(*) FILTER (WHERE agent_handled = TRUE),
        'handled_by_ai', COUNT(*) FILTER (WHERE ai_handled = TRUE),
        'open_count', COUNT(*) FILTER (WHERE status IN ('Open', 'New', 'In Progress')),
        'waiting_in_queue', COUNT(*) FILTER (WHERE status = 'Waiting' OR handover_status = 'WAITING_FOR_AGENT'),
        'assigned_to_me', COUNT(*) FILTER (WHERE assigned_agent_id = p_actor_id),
        'unassigned_count', COUNT(*) FILTER (WHERE assigned_agent_id IS NULL AND status NOT IN ('Resolved', 'Closed')),
        'resolved_count', COUNT(*) FILTER (WHERE status IN ('Resolved', 'Closed')),
        'resolution_rate_pct', CASE WHEN COUNT(*) = 0 THEN 100.0 ELSE ROUND((100.0 * COUNT(*) FILTER (WHERE status IN ('Resolved', 'Closed')) / COUNT(*))::NUMERIC, 1) END,
        'avg_first_response_seconds', ROUND(COALESCE(AVG(EXTRACT(EPOCH FROM (first_response_at - created_at))) FILTER (WHERE first_response_at IS NOT NULL), 0)::NUMERIC, 0),
        'avg_csat', ROUND(COALESCE(AVG(csat_rating) FILTER (WHERE csat_rating IS NOT NULL), 0)::NUMERIC, 2),
        'active_visitors', (SELECT COUNT(*) FROM public.live_chat_visitors v WHERE (p_school_id IS NULL OR v.school_id = p_school_id) AND v.is_online = TRUE AND v.last_seen_at >= NOW() - INTERVAL '15 minutes')
    )
    INTO v_kpis
    FROM public.live_chat_conversations c
    WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
      AND (v_view_all OR c.assigned_agent_id = p_actor_id OR c.assigned_agent_id IS NULL);

    WITH filtered AS (
        SELECT
            c.*,
            v.anonymous_code,
            COALESCE(NULLIF(v.full_name, ''), v.anonymous_code) AS visitor_name,
            v.email AS visitor_email,
            v.mobile_number AS visitor_mobile,
            v.country AS visitor_country,
            v.is_online AS visitor_online,
            ap.full_name AS assigned_agent_name,
            t.team_name AS assigned_team_name
        FROM public.live_chat_conversations c
        JOIN public.live_chat_visitors v ON v.id = c.visitor_id
        LEFT JOIN public.profiles ap ON ap.id = c.assigned_agent_id
        LEFT JOIN public.live_chat_teams t ON t.id = c.assigned_team_id
        WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
          AND (v_view_all OR c.assigned_agent_id = p_actor_id OR c.assigned_agent_id IS NULL)
          AND (
              v_tab = 'ALL'
              OR v_tab = 'OPEN' AND c.status IN ('Open', 'New', 'In Progress')
              OR v_tab = 'NEW' AND c.status = 'New'
              OR v_tab = 'WAITING' AND (c.status = 'Waiting' OR c.handover_status = 'WAITING_FOR_AGENT')
              OR v_tab = 'ASSIGNED_TO_ME' AND c.assigned_agent_id = p_actor_id
              OR v_tab = 'UNASSIGNED' AND c.assigned_agent_id IS NULL AND c.status NOT IN ('Resolved', 'Closed')
              OR v_tab = 'AI_HANDLED' AND c.ai_handled = TRUE AND c.agent_handled = FALSE
              OR v_tab = 'AGENT_HANDLED' AND c.agent_handled = TRUE
              OR v_tab = 'RESOLVED' AND c.status = 'Resolved'
              OR v_tab = 'CLOSED' AND c.status = 'Closed'
          )
          AND (v_status IS NULL OR LOWER(c.status) = LOWER(v_status))
          AND (v_priority IS NULL OR LOWER(c.priority) = LOWER(v_priority))
          AND (v_search IS NULL OR (
                COALESCE(v.full_name, '') ILIKE ('%' || v_search || '%')
                OR v.anonymous_code ILIKE ('%' || v_search || '%')
                OR COALESCE(v.email, '') ILIKE ('%' || v_search || '%')
                OR COALESCE(v.mobile_number, '') ILIKE ('%' || v_search || '%')
                OR c.reference_number ILIKE ('%' || v_search || '%')
                OR COALESCE(c.last_message_preview, '') ILIKE ('%' || v_search || '%')
          ))
    ),
    numbered AS (
        SELECT *, COUNT(*) OVER() AS total_cnt
        FROM filtered
        ORDER BY last_activity_at DESC
        LIMIT v_page_size OFFSET v_offset
    )
    SELECT
        COALESCE(MAX(total_cnt), 0),
        COALESCE(jsonb_agg(
            jsonb_build_object(
                'id', n.id,
                'reference_number', n.reference_number,
                'visitor_id', n.visitor_id,
                'visitor_name', n.visitor_name,
                'visitor_email', n.visitor_email,
                'visitor_mobile', n.visitor_mobile,
                'visitor_online', n.visitor_online,
                'mode', n.mode,
                'status', n.status,
                'handover_status', n.handover_status,
                'priority', n.priority,
                'category_code', n.category_code,
                'department_code', n.department_code,
                'assigned_agent_id', n.assigned_agent_id,
                'assigned_agent_name', n.assigned_agent_name,
                'assigned_team_name', n.assigned_team_name,
                'ai_handled', n.ai_handled,
                'agent_handled', n.agent_handled,
                'unread_agent_count', n.unread_agent_count,
                'last_message_preview', n.last_message_preview,
                'last_activity_at', n.last_activity_at,
                'sla_status', n.sla_status,
                'linked_contact_query_id', n.linked_contact_query_id,
                'created_at', n.created_at
            )
        ), '[]'::jsonb)
    INTO v_total, v_rows
    FROM numbered n;

    RETURN jsonb_build_object(
        'success', TRUE,
        'kpis', v_kpis,
        'data', v_rows,
        'total', v_total,
        'page', v_page,
        'page_size', v_page_size
    );
END;
$$;

-- =========================================================================
-- 7. Admin Full Conversation Detail (Timeline + Visitor History + Contact Link)
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_detail(
    p_conversation_id UUID,
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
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
    WHERE id = p_conversation_id AND (p_school_id IS NULL OR school_id = p_school_id)
    LIMIT 1;
    IF v_c.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    SELECT * INTO v_v FROM public.live_chat_visitors WHERE id = v_c.visitor_id LIMIT 1;
    SELECT full_name INTO v_agent_name FROM public.profiles WHERE id = v_c.assigned_agent_id LIMIT 1;
    SELECT team_name INTO v_team_name FROM public.live_chat_teams WHERE id = v_c.assigned_team_id LIMIT 1;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', m.id,
            'sender_type', m.sender_type,
            'is_internal', m.is_internal,
            'sender_agent_id', m.sender_agent_id,
            'sender_name', CASE
                WHEN m.sender_type IN ('AGENT', 'STAFF') THEN COALESCE(NULLIF(TRIM(p.full_name), ''), CASE WHEN m.sender_name LIKE '%@%' THEN 'Support Agent' ELSE NULLIF(TRIM(m.sender_name), '') END, 'Support Agent')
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
        ) ORDER BY m.created_at ASC
    ), '[]'::jsonb)
    INTO v_msgs
    FROM public.live_chat_messages m
    LEFT JOIN public.profiles p ON p.id = m.sender_agent_id
    WHERE m.conversation_id = v_c.id;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', h.id,
            'previous_agent_name', pp.full_name,
            'new_agent_name', np.full_name,
            'strategy', h.strategy,
            'reason', h.reason,
            'created_at', h.created_at
        ) ORDER BY h.created_at DESC
    ), '[]'::jsonb)
    INTO v_assigns
    FROM public.live_chat_assignment_history h
    LEFT JOIN public.profiles pp ON pp.id = h.previous_agent_id
    LEFT JOIN public.profiles np ON np.id = h.new_agent_id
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
       OR (v_v.email IS NOT NULL AND LOWER(cq.email) = LOWER(v_v.email));

    RETURN jsonb_build_object(
        'success', TRUE,
        'conversation', jsonb_build_object(
            'id', v_c.id,
            'school_id', v_c.school_id,
            'reference_number', v_c.reference_number,
            'mode', v_c.mode,
            'status', v_c.status,
            'handover_status', v_c.handover_status,
            'priority', v_c.priority,
            'category_code', v_c.category_code,
            'department_code', v_c.department_code,
            'source_channel', v_c.source_channel,
            'source_page', v_c.source_page,
            'assigned_agent_id', v_c.assigned_agent_id,
            'assigned_agent_name', v_agent_name,
            'assigned_team_id', v_c.assigned_team_id,
            'assigned_team_name', v_team_name,
            'assigned_at', v_c.assigned_at,
            'agent_joined_at', v_c.agent_joined_at,
            'ai_handled', v_c.ai_handled,
            'agent_handled', v_c.agent_handled,
            'ai_summary', v_c.ai_summary,
            'ai_summary_verified', v_c.ai_summary_verified,
            'first_response_at', v_c.first_response_at,
            'first_response_by', v_c.first_response_by,
            'resolved_at', v_c.resolved_at,
            'sla_status', v_c.sla_status,
            'sla_due_at', v_c.sla_due_at,
            'linked_contact_query_id', v_c.linked_contact_query_id,
            'csat_rating', v_c.csat_rating,
            'created_at', v_c.created_at
        ),
        'visitor', jsonb_build_object(
            'id', v_v.id,
            'anonymous_code', v_v.anonymous_code,
            'full_name', COALESCE(NULLIF(v_v.full_name, ''), v_v.anonymous_code),
            'email', v_v.email,
            'mobile_number', v_v.mobile_number,
            'country', v_v.country,
            'visitor_type', v_v.visitor_type,
            'current_page', v_v.current_page,
            'entry_page', v_v.entry_page,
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
$$;

-- =========================================================================
-- 8. Convert Live Chat Conversation -> Contact Management Enquiry (Zero Duplicate)
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_lc_convert_to_contact_enquiry(
    p_conversation_id UUID,
    p_school_id UUID,
    p_actor_id UUID DEFAULT NULL,
    p_overrides JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_c RECORD;
    v_v RECORD;
    v_transcript TEXT := '';
    v_full_name TEXT;
    v_email TEXT;
    v_mobile TEXT;
    v_subject TEXT;
    v_sub_res JSONB;
    v_query_id UUID;
BEGIN
    SELECT * INTO v_c FROM public.live_chat_conversations WHERE id = p_conversation_id LIMIT 1;
    IF v_c.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    IF v_c.linked_contact_query_id IS NOT NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'already_linked', TRUE,
            'query_id', v_c.linked_contact_query_id,
            'reference_number', (SELECT reference_number FROM public.contact_queries WHERE id = v_c.linked_contact_query_id)
        );
    END IF;

    SELECT * INTO v_v FROM public.live_chat_visitors WHERE id = v_c.visitor_id LIMIT 1;
    v_full_name := COALESCE(NULLIF(TRIM(p_overrides->>'full_name'), ''), NULLIF(TRIM(v_v.full_name), ''), v_v.anonymous_code);
    v_email := COALESCE(NULLIF(TRIM(p_overrides->>'email'), ''), NULLIF(TRIM(v_v.email), ''), '');
    v_mobile := COALESCE(NULLIF(TRIM(p_overrides->>'mobile_number'), ''), NULLIF(TRIM(v_v.mobile_number), ''), '');
    v_subject := COALESCE(NULLIF(TRIM(p_overrides->>'subject'), ''), 'Live Chat Enquiry (' || v_c.reference_number || ')');

    IF v_email = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Visitor email is required to create a formal Contact Enquiry.');
    END IF;

    SELECT string_agg('[' || sender_type || '] ' || sender_name || ': ' || body_text, E'\n' ORDER BY created_at ASC)
    INTO v_transcript
    FROM public.live_chat_messages
    WHERE conversation_id = v_c.id AND is_internal = FALSE;

    v_sub_res := public.fn_contact_submit_enquiry(jsonb_build_object(
        'school_id', COALESCE(p_school_id, v_c.school_id),
        'full_name', v_full_name,
        'email', v_email,
        'mobile_number', v_mobile,
        'category_code', COALESCE(NULLIF(TRIM(p_overrides->>'category_code'), ''), v_c.category_code, 'GENERAL'),
        'department_code', COALESCE(NULLIF(TRIM(p_overrides->>'department_code'), ''), v_c.department_code),
        'subject', v_subject,
        'message', 'Converted from Live Chat ' || v_c.reference_number || E'\n\n--- Transcript ---\n' || COALESCE(v_transcript, ''),
        'source_channel', 'Live Chat',
        'allow_duplicate', TRUE
    ));

    IF NOT COALESCE((v_sub_res->>'success')::BOOLEAN, FALSE) THEN
        RETURN v_sub_res;
    END IF;

    v_query_id := (v_sub_res->>'query_id')::UUID;

    UPDATE public.live_chat_conversations
    SET linked_contact_query_id = v_query_id, updated_at = NOW()
    WHERE id = v_c.id;

    INSERT INTO public.live_chat_messages (
        conversation_id, school_id, sender_type, is_internal, sender_agent_id, sender_name, body_text
    ) VALUES (
        v_c.id, v_c.school_id, 'SYSTEM', FALSE, p_actor_id, 'System',
        'Created formal Contact Management enquiry ' || COALESCE(v_sub_res->>'reference_number', '')
    );

    RETURN v_sub_res || jsonb_build_object('linked_conversation_id', v_c.id);
END;
$$;

-- =========================================================================
-- 9. Live Chat & AI Reports Aggregation
-- =========================================================================
CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_reports(
    p_school_id UUID,
    p_date_from TIMESTAMPTZ DEFAULT NULL,
    p_date_to TIMESTAMPTZ DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_summary JSONB;
    v_by_category JSONB := '[]'::jsonb;
    v_by_agent JSONB := '[]'::jsonb;
    v_ai_feedback JSONB;
BEGIN
    SELECT jsonb_build_object(
        'total_conversations', COUNT(*),
        'ai_handled_count', COUNT(*) FILTER (WHERE ai_handled = TRUE),
        'agent_handled_count', COUNT(*) FILTER (WHERE agent_handled = TRUE),
        'handover_rate_pct', CASE WHEN COUNT(*) = 0 THEN 0.0 ELSE ROUND((100.0 * COUNT(*) FILTER (WHERE ai_handled = TRUE AND agent_handled = TRUE) / COUNT(*))::NUMERIC, 1) END,
        'resolved_count', COUNT(*) FILTER (WHERE status IN ('Resolved', 'Closed')),
        'unanswered_count', COUNT(*) FILTER (WHERE first_response_at IS NULL),
        'enquiry_conversions', COUNT(*) FILTER (WHERE linked_contact_query_id IS NOT NULL),
        'avg_first_response_seconds', ROUND(COALESCE(AVG(EXTRACT(EPOCH FROM (first_response_at - created_at))) FILTER (WHERE first_response_at IS NOT NULL), 0)::NUMERIC, 1),
        'avg_resolution_minutes', ROUND(COALESCE(AVG(EXTRACT(EPOCH FROM (resolved_at - created_at)) / 60.0) FILTER (WHERE resolved_at IS NOT NULL), 0)::NUMERIC, 1),
        'avg_csat', ROUND(COALESCE(AVG(csat_rating) FILTER (WHERE csat_rating IS NOT NULL), 0)::NUMERIC, 2)
    )
    INTO v_summary
    FROM public.live_chat_conversations
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND (p_date_from IS NULL OR created_at >= p_date_from)
      AND (p_date_to IS NULL OR created_at <= p_date_to);

    SELECT jsonb_build_object(
        'helpful_count', COUNT(*) FILTER (WHERE feedback = 'HELPFUL'),
        'not_helpful_count', COUNT(*) FILTER (WHERE feedback = 'NOT_HELPFUL')
    )
    INTO v_ai_feedback
    FROM public.live_chat_messages
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND sender_type = 'AI'
      AND feedback IS NOT NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('category_code', k, 'count', c) ORDER BY c DESC), '[]'::jsonb)
    INTO v_by_category
    FROM (
        SELECT COALESCE(category_code, 'GENERAL') AS k, COUNT(*) AS c
        FROM public.live_chat_conversations
        WHERE (p_school_id IS NULL OR school_id = p_school_id)
        GROUP BY 1
    ) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('agent_name', n, 'handled', h, 'resolved', r) ORDER BY h DESC), '[]'::jsonb)
    INTO v_by_agent
    FROM (
        SELECT COALESCE(p.full_name, 'Unassigned') AS n, COUNT(*) AS h, COUNT(*) FILTER (WHERE c.status IN ('Resolved', 'Closed')) AS r
        FROM public.live_chat_conversations c
        LEFT JOIN public.profiles p ON p.id = c.assigned_agent_id
        WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
        GROUP BY 1
    ) t;

    RETURN jsonb_build_object(
        'success', TRUE,
        'summary', v_summary,
        'ai_feedback', v_ai_feedback,
        'by_category', v_by_category,
        'by_agent', v_by_agent
    );
END;
$$;

COMMIT;
