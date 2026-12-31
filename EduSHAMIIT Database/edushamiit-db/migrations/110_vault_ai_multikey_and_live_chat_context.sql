-- Migration 101: Multi-key Vault decryption, latest chronological Live Chat AI context,
-- and Partner-scoped Live Chat ringing / handover / inbox isolation.

ALTER TABLE IF EXISTS public.live_chat_conversations DROP CONSTRAINT IF EXISTS live_chat_conversations_assigned_agent_id_fkey;
ALTER TABLE IF EXISTS public.live_chat_messages DROP CONSTRAINT IF EXISTS live_chat_messages_sender_agent_id_fkey;
ALTER TABLE IF EXISTS public.live_chat_assignment_history DROP CONSTRAINT IF EXISTS live_chat_assignment_history_assigned_by_fkey;
ALTER TABLE IF EXISTS public.live_chat_assignment_history DROP CONSTRAINT IF EXISTS live_chat_assignment_history_new_agent_id_fkey;
ALTER TABLE IF EXISTS public.live_chat_assignment_history DROP CONSTRAINT IF EXISTS live_chat_assignment_history_previous_agent_id_fkey;

CREATE OR REPLACE FUNCTION public.fn_try_decrypt_vault_value(
    p_cipher BYTEA,
    p_keys TEXT[] DEFAULT ARRAY[]::TEXT[]
)
RETURNS TEXT
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'extensions', 'pg_catalog'
AS $fn$
DECLARE
    v_k TEXT;
    v_plain TEXT;
BEGIN
    IF p_cipher IS NULL THEN
        RETURN NULL;
    END IF;
    FOREACH v_k IN ARRAY COALESCE(p_keys, ARRAY[]::TEXT[])
    LOOP
        CONTINUE WHEN v_k IS NULL OR BTRIM(v_k) = '';
        BEGIN
            v_plain := pgp_sym_decrypt(p_cipher, v_k)::TEXT;
            IF v_plain IS NOT NULL THEN
                RETURN v_plain;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            NULL;
        END;
    END LOOP;
    RETURN NULL;
END;
$fn$;

REVOKE ALL ON FUNCTION public.fn_try_decrypt_vault_value(BYTEA, TEXT[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_try_decrypt_vault_value(BYTEA, TEXT[]) TO service_role, postgres;


CREATE OR REPLACE FUNCTION public.fn_lc_get_ai_chat_context(
    p_conversation_id UUID,
    p_institute_id UUID DEFAULT NULL,
    p_limit INTEGER DEFAULT 24
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_hist JSONB := '[]'::jsonb;
    v_sch RECORD;
    v_partner_id UUID;
    v_fp RECORD;
    v_pw RECORD;
BEGIN
    SELECT COALESCE(jsonb_agg(sub.row_obj ORDER BY sub.created_at ASC, sub.id ASC), '[]'::jsonb)
    INTO v_hist
    FROM (
        SELECT
            m.id,
            m.created_at,
            jsonb_build_object(
                'sender_type', UPPER(COALESCE(m.sender_type, 'VISITOR')),
                'sender_name', COALESCE(NULLIF(TRIM(m.sender_name), ''), m.sender_type, 'Participant'),
                'body_text', m.body_text
            ) AS row_obj
        FROM public.live_chat_messages m
        WHERE m.conversation_id = p_conversation_id
          AND COALESCE(m.is_internal, FALSE) = FALSE
        ORDER BY m.created_at DESC, m.id DESC
        LIMIT GREATEST(1, COALESCE(p_limit, 24))
    ) sub;

    IF p_institute_id IS NOT NULL THEN
        SELECT name, phone, owner_email INTO v_sch
        FROM public.institutes
        WHERE id = p_institute_id
        LIMIT 1;
    END IF;

    IF v_sch.name IS NULL THEN
        SELECT c.partner_id INTO v_partner_id
        FROM public.live_chat_conversations c
        WHERE c.id = p_conversation_id
        LIMIT 1;

        IF v_partner_id IS NOT NULL THEN
            SELECT fp.company_name,
                   COALESCE(NULLIF(BTRIM(fp.support_phone), ''), NULLIF(BTRIM(fp.owner_phone), '')) AS phone,
                   COALESCE(NULLIF(BTRIM(fp.support_email), ''), NULLIF(BTRIM(fp.owner_email), '')) AS owner_email
            INTO v_fp
            FROM public.federated_partners fp
            WHERE fp.id = v_partner_id
            LIMIT 1;

            SELECT brand_name, contact_config
            INTO v_pw
            FROM public.public_website_configs
            WHERE scope_type = 'partner' AND scope_id = v_partner_id
            LIMIT 1;

            RETURN jsonb_build_object(
                'history', v_hist,
                'partner_id', v_partner_id,
                'institution', jsonb_build_object(
                    'name', COALESCE(NULLIF(BTRIM(v_pw.brand_name), ''), NULLIF(BTRIM(v_fp.company_name), ''), 'Partner Portal'),
                    'support_phone', COALESCE(NULLIF(BTRIM(v_pw.contact_config ->> 'phone'), ''), v_fp.phone, ''),
                    'support_email', COALESCE(NULLIF(BTRIM(v_pw.contact_config ->> 'email'), ''), v_fp.owner_email, '')
                )
            );
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'history', v_hist,
        'institution', jsonb_build_object(
            'name', COALESCE(NULLIF(TRIM(v_sch.name), ''), 'EduSHAMIIT'),
            'support_phone', COALESCE(NULLIF(TRIM(v_sch.phone), ''), ''),
            'support_email', COALESCE(NULLIF(TRIM(v_sch.owner_email), ''), '')
        )
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lc_admin_accept_handover(
    p_conversation_id UUID,
    p_agent_id UUID,
    p_agent_name TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_conv RECORD;
    v_sys RECORD;
BEGIN
    UPDATE public.live_chat_conversations
    SET assigned_agent_id = COALESCE(assigned_agent_id, p_agent_id),
        assigned_at = COALESCE(assigned_at, NOW()),
        agent_joined_at = COALESCE(agent_joined_at, NOW()),
        handover_status = 'AGENT_JOINED',
        status = 'Open',
        agent_handled = TRUE,
        mode = 'HYBRID',
        last_activity_at = NOW()
    WHERE id = p_conversation_id
    RETURNING id, institute_id, partner_id, reference_number
    INTO v_conv;

    IF v_conv.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    INSERT INTO public.live_chat_messages (
        conversation_id, institute_id, sender_type, is_internal, sender_agent_id, sender_name, body_text
    ) VALUES (
        p_conversation_id, v_conv.institute_id, 'SYSTEM', FALSE, p_agent_id, 'System',
        'Support agent ' || COALESCE(NULLIF(TRIM(p_agent_name), ''), 'Support Advisor') || ' joined the conversation.'
    )
    RETURNING id, sender_type, sender_name, body_text, created_at
    INTO v_sys;

    PERFORM public.fn_lc_stop_conversation_ring(p_conversation_id, 'ACCEPTED');

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', v_conv.institute_id,
        'partner_id', v_conv.partner_id,
        'reference_number', v_conv.reference_number,
        'message', jsonb_build_object(
            'id', v_sys.id,
            'sender_type', v_sys.sender_type,
            'sender_name', v_sys.sender_name,
            'body_text', v_sys.body_text,
            'created_at', v_sys.created_at
        )
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lc_admin_handover_to_ai(
    p_conversation_id UUID,
    p_actor_id UUID,
    p_actor_name TEXT,
    p_reason TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_conv RECORD;
    v_cfg JSONB := '{}'::jsonb;
    v_ai_name TEXT := 'EduAI';
    v_sys RECORD;
    v_sys_text TEXT;
BEGIN
    SELECT id, institute_id, partner_id, assigned_agent_id, assigned_team_id, status
    INTO v_conv
    FROM public.live_chat_conversations
    WHERE id = p_conversation_id
    LIMIT 1;

    IF v_conv.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    IF v_conv.institute_id IS NOT NULL THEN
        SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
        INTO v_cfg
        FROM public.live_chat_configs
        WHERE institute_id = v_conv.institute_id
        LIMIT 1;
    END IF;

    v_ai_name := COALESCE(NULLIF(TRIM(v_cfg->'ai'->>'assistant_name'), ''), 'EduAI');

    UPDATE public.live_chat_conversations
    SET handover_status = 'AI_ACTIVE',
        mode = 'HYBRID',
        ai_handled = TRUE,
        assigned_agent_id = NULL,
        status = CASE WHEN status IN ('Resolved', 'Closed') THEN status ELSE 'Open' END,
        last_activity_at = NOW(),
        updated_at = NOW()
    WHERE id = p_conversation_id;

    INSERT INTO public.live_chat_assignment_history (
        conversation_id, institute_id, previous_agent_id, new_agent_id,
        previous_team_id, new_team_id, strategy, assigned_by, reason
    ) VALUES (
        p_conversation_id, v_conv.institute_id, v_conv.assigned_agent_id, NULL,
        v_conv.assigned_team_id, v_conv.assigned_team_id, 'HANDOVER_TO_AI', p_actor_id, p_reason
    );

    v_sys_text := COALESCE(NULLIF(TRIM(p_actor_name), ''), 'Support Advisor') || ' transferred the conversation back to ' || v_ai_name || ' (AI Assistant).';
    INSERT INTO public.live_chat_messages (
        conversation_id, institute_id, sender_type, is_internal, sender_agent_id, sender_name, body_text
    ) VALUES (
        p_conversation_id, v_conv.institute_id, 'SYSTEM', FALSE, p_actor_id, 'System', v_sys_text
    )
    RETURNING id, sender_type, sender_name, body_text, created_at
    INTO v_sys;

    PERFORM public.fn_lc_stop_conversation_ring(p_conversation_id, 'CANCELLED');

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', v_conv.institute_id,
        'partner_id', v_conv.partner_id,
        'assistant_name', v_ai_name,
        'message', jsonb_build_object(
            'id', v_sys.id,
            'sender_type', v_sys.sender_type,
            'sender_name', v_sys.sender_name,
            'body_text', v_sys.body_text,
            'created_at', v_sys.created_at
        )
    );
END;
$$;


DROP FUNCTION IF EXISTS public.fn_lc_admin_get_active_rings(UUID, UUID);
DROP FUNCTION IF EXISTS public.fn_lc_admin_get_active_rings(UUID, UUID, UUID);

CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_active_rings(
    p_institute_id UUID,
    p_agent_id UUID,
    p_partner_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_expired JSONB := '[]'::jsonb;
    v_rings JSONB := '[]'::jsonb;
BEGIN
    IF p_institute_id IS NOT NULL OR p_partner_id IS NOT NULL THEN
        WITH upd AS (
            UPDATE public.live_chat_conversations
            SET ring_status = 'TIMED_OUT'
            WHERE ((p_institute_id IS NOT NULL AND institute_id = p_institute_id)
                   OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND partner_id = p_partner_id AND institute_id IS NULL))
              AND ring_status = 'RINGING'
              AND ring_expires_at IS NOT NULL
              AND ring_expires_at <= NOW()
            RETURNING id
        )
        SELECT COALESCE(jsonb_agg(id::TEXT), '[]'::jsonb)
        INTO v_expired
        FROM upd;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'conversation_id', c.id::TEXT,
            'reference_number', c.reference_number,
            'source_page', c.source_page,
            'ai_summary', c.ai_summary,
            'ring_status', c.ring_status,
            'ring_started_at', c.ring_started_at,
            'ring_expires_at', c.ring_expires_at,
            'ring_target_agent_ids', COALESCE(
                (SELECT jsonb_agg(x::TEXT) FROM unnest(c.ring_target_agent_ids) AS x),
                '[]'::jsonb
            ),
            'visitor_name', COALESCE(NULLIF(TRIM(v.full_name), ''), v.anonymous_code, 'Website Visitor'),
            'visitor_contact', COALESCE(NULLIF(TRIM(v.mobile_number), ''), NULLIF(TRIM(v.email), ''), '')
        ) ORDER BY c.ring_started_at DESC NULLS LAST
    ), '[]'::jsonb)
    INTO v_rings
    FROM public.live_chat_conversations c
    JOIN public.live_chat_visitors v ON v.id = c.visitor_id
    WHERE (
          (p_institute_id IS NOT NULL AND c.institute_id = p_institute_id)
          OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND c.partner_id = p_partner_id AND c.institute_id IS NULL)
          OR (p_institute_id IS NULL AND p_partner_id IS NULL)
      )
      AND c.ring_status = 'RINGING'
      AND (c.ring_expires_at IS NULL OR c.ring_expires_at > NOW())
      AND c.handover_status IN ('WAITING_FOR_AGENT', 'AGENT_ASSIGNED', 'CONNECTING')
      AND (
          c.ring_target_agent_ids IS NULL
          OR cardinality(c.ring_target_agent_ids) = 0
          OR p_agent_id = ANY(c.ring_target_agent_ids)
      );

    RETURN jsonb_build_object(
        'expired_ids', v_expired,
        'rings', v_rings
    );
END;
$$;


DROP FUNCTION IF EXISTS public.fn_lc_admin_get_detail(UUID, UUID);
DROP FUNCTION IF EXISTS public.fn_lc_admin_get_detail(UUID, UUID, UUID);

CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_detail(
    p_conversation_id UUID,
    p_institute_id UUID DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL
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
        (SELECT full_name FROM public.profiles WHERE id = v_c.assigned_agent_id LIMIT 1),
        (SELECT full_name FROM public.platform_users WHERE id = v_c.assigned_agent_id LIMIT 1)
    ) INTO v_agent_name;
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
       OR (v_v.email IS NOT NULL AND LOWER(cq.email) = LOWER(v_v.email));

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
            'source_page', v_v.source_page,
            'country', v_v.country,
            'device', v_v.device,
            'browser', v_v.browser,
            'is_online', v_v.is_online,
            'is_blocked', v_v.is_blocked,
            'last_seen_at', v_v.last_seen_at
        ),
        'messages', v_msgs,
        'assignment_history', v_assigns,
        'previous_conversations', v_prev_convs,
        'related_enquiries', v_related_enq
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_inbox(
    p_institute_id UUID,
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
    v_view_all BOOLEAN := v_role IN (
        'super_admin', 'admin', 'director', 'principal',
        'platform_owner', 'platform_super_admin', 'platform_admin',
        'platform_support', 'platform_sales', 'partner_owner', 'partner_admin', 'company_owner'
    );
    v_partner_id UUID := NULLIF(TRIM(COALESCE(p_filters->>'partner_id', '')), '')::UUID;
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
    v_sb TEXT := LOWER(TRIM(COALESCE(NULLIF(p_filters->>'sort_by', ''), 'last_activity_at')));
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_filters->>'sort_dir', p_filters->>'sort_order', 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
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
        'active_visitors', (
            SELECT COUNT(*) FROM public.live_chat_visitors v
            WHERE (
                (p_institute_id IS NOT NULL AND v.institute_id = p_institute_id)
                OR (p_institute_id IS NULL AND v_partner_id IS NOT NULL AND v.partner_id = v_partner_id AND v.institute_id IS NULL)
                OR (p_institute_id IS NULL AND v_partner_id IS NULL)
            )
              AND v.is_online = TRUE
              AND v.last_seen_at >= NOW() - INTERVAL '15 minutes'
        )
    )
    INTO v_kpis
    FROM public.live_chat_conversations c
    WHERE (
        (p_institute_id IS NOT NULL AND c.institute_id = p_institute_id)
        OR (p_institute_id IS NULL AND v_partner_id IS NOT NULL AND c.partner_id = v_partner_id AND c.institute_id IS NULL)
        OR (p_institute_id IS NULL AND v_partner_id IS NULL)
    )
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
            COALESCE(ap.full_name, pu.full_name) AS assigned_agent_name,
            t.team_name AS assigned_team_name
        FROM public.live_chat_conversations c
        JOIN public.live_chat_visitors v ON v.id = c.visitor_id
        LEFT JOIN public.profiles ap ON ap.id = c.assigned_agent_id
        LEFT JOIN public.platform_users pu ON pu.id = c.assigned_agent_id
        LEFT JOIN public.live_chat_teams t ON t.id = c.assigned_team_id
        WHERE (
            (p_institute_id IS NOT NULL AND c.institute_id = p_institute_id)
            OR (p_institute_id IS NULL AND v_partner_id IS NOT NULL AND c.partner_id = v_partner_id AND c.institute_id IS NULL)
            OR (p_institute_id IS NULL AND v_partner_id IS NULL)
        )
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
        SELECT *, COUNT(*) OVER() AS total_cnt,
            ROW_NUMBER() OVER (ORDER BY
                CASE WHEN v_sb = 'reference_number' AND v_sd = 'ASC' THEN LOWER(COALESCE(reference_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'reference_number' AND v_sd = 'DESC' THEN LOWER(COALESCE(reference_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sb IN ('visitor_name', 'visitor') AND v_sd = 'ASC' THEN LOWER(COALESCE(visitor_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sb IN ('visitor_name', 'visitor') AND v_sd = 'DESC' THEN LOWER(COALESCE(visitor_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'priority' AND v_sd = 'ASC' THEN LOWER(COALESCE(priority, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'priority' AND v_sd = 'DESC' THEN LOWER(COALESCE(priority, '')) END DESC NULLS LAST,
                CASE WHEN v_sb IN ('assigned_agent_name', 'assigned_to', 'agent') AND v_sd = 'ASC' THEN LOWER(COALESCE(assigned_agent_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sb IN ('assigned_agent_name', 'assigned_to', 'agent') AND v_sd = 'DESC' THEN LOWER(COALESCE(assigned_agent_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'assigned_team_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(assigned_team_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'assigned_team_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(assigned_team_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'sla_status' AND v_sd = 'ASC' THEN LOWER(COALESCE(sla_status, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'sla_status' AND v_sd = 'DESC' THEN LOWER(COALESCE(sla_status, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'created_at' AND v_sd = 'ASC' THEN created_at END ASC NULLS LAST,
                CASE WHEN v_sb = 'created_at' AND v_sd = 'DESC' THEN created_at END DESC NULLS LAST,
                CASE WHEN v_sb = 'last_activity_at' AND v_sd = 'ASC' THEN last_activity_at END ASC NULLS LAST,
                last_activity_at DESC NULLS LAST, id ASC
            ) AS _rn
        FROM filtered
        ORDER BY _rn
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
            ORDER BY n._rn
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
