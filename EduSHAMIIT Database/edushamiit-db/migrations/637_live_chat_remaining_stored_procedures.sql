-- ============================================================================
-- Migration 637: Complete Stored Procedures & Functions for Live Chat & AI Support
-- Description: Moves all inline SQL queries out of FastAPI (live_chat.py) into
--              PostgreSQL functions under public.fn_lc_*.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Resolve User Profile, Role & Default School Context
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_resolve_school_and_profile(
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_prof RECORD;
    v_default_school UUID;
BEGIN
    IF p_user_id IS NOT NULL THEN
        SELECT school_id, role, full_name
        INTO v_prof
        FROM public.profiles
        WHERE id = p_user_id
        LIMIT 1;
    END IF;

    SELECT id INTO v_default_school
    FROM public.schools
    ORDER BY created_at ASC
    LIMIT 1;

    RETURN jsonb_build_object(
        'school_id', COALESCE(v_prof.school_id, v_default_school),
        'profile_school_id', v_prof.school_id,
        'default_school_id', v_default_school,
        'role', v_prof.role,
        'full_name', v_prof.full_name
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 2. Write Live Chat Audit Log Entry (Email-Free Actor Name Safe)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_write_audit_log(
    p_school_id UUID,
    p_user_id UUID,
    p_actor_name TEXT,
    p_user_role TEXT,
    p_event_type TEXT,
    p_action TEXT,
    p_resource_type TEXT,
    p_resource TEXT,
    p_status TEXT DEFAULT 'Success',
    p_changes JSONB DEFAULT '{}'::jsonb
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_db_name TEXT;
    v_eff_name TEXT;
    v_eff_status TEXT;
BEGIN
    IF p_user_id IS NOT NULL THEN
        SELECT NULLIF(TRIM(full_name), '') INTO v_db_name
        FROM public.profiles
        WHERE id = p_user_id
        LIMIT 1;
    END IF;

    v_eff_name := COALESCE(
        CASE WHEN v_db_name IS NOT NULL AND v_db_name NOT LIKE '%@%' THEN v_db_name ELSE NULL END,
        CASE WHEN NULLIF(TRIM(p_actor_name), '') IS NOT NULL AND p_actor_name NOT LIKE '%@%' THEN TRIM(p_actor_name) ELSE NULL END,
        CASE WHEN p_user_id IS NULL THEN 'System' ELSE 'Support Agent' END
    );

    v_eff_status := CASE WHEN p_status IN ('Success', 'Failed') THEN p_status ELSE 'Success' END;

    INSERT INTO public.audit_logs (
        school_id, user_id, user_name, user_role, event_type, module,
        action, resource, resource_type, status, changes
    ) VALUES (
        p_school_id, p_user_id, v_eff_name, COALESCE(NULLIF(TRIM(p_user_role), ''), 'system'),
        p_event_type, 'LIVE_CHAT', p_action, p_resource, p_resource_type, v_eff_status,
        COALESCE(p_changes, '{}'::jsonb)
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. Verify Visitor Conversation & Visitor Session Token
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_verify_visitor_conversation(
    p_conversation_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row JSONB;
BEGIN
    SELECT to_jsonb(c) || jsonb_build_object(
        'session_token', v.session_token,
        'visitor_full_name', v.full_name,
        'visitor_email', v.email,
        'visitor_mobile', v.mobile_number,
        'anonymous_code', v.anonymous_code,
        'is_blocked', v.is_blocked
    )
    INTO v_row
    FROM public.live_chat_conversations c
    JOIN public.live_chat_visitors v ON v.id = c.visitor_id
    WHERE c.id = p_conversation_id
    LIMIT 1;

    RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_verify_visitor_session(
    p_session_token TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row RECORD;
BEGIN
    SELECT id, school_id, is_blocked
    INTO v_row
    FROM public.live_chat_visitors
    WHERE session_token = TRIM(COALESCE(p_session_token, ''))
    LIMIT 1;

    IF v_row.id IS NULL THEN
        RETURN NULL;
    END IF;

    RETURN jsonb_build_object(
        'id', v_row.id,
        'school_id', v_row.school_id,
        'is_blocked', v_row.is_blocked
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 4. Evaluate Keyword Automation Rules & Log Execution Idempotently
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_run_automation_for_message(
    p_school_id UUID,
    p_conversation_id UUID,
    p_message_text TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_lower TEXT := LOWER(COALESCE(p_message_text, ''));
    v_rule RECORD;
    v_kw TEXT;
    v_matched BOOLEAN;
    v_exec_key TEXT;
    v_inserted_id UUID;
    v_sa JSONB;
    v_actions JSONB := '[]'::jsonb;
BEGIN
    FOR v_rule IN
        SELECT *
        FROM public.live_chat_automation_rules
        WHERE school_id = p_school_id
          AND trigger_event = 'ON_VISITOR_MESSAGE'
          AND is_active = TRUE
        ORDER BY execution_order ASC
    LOOP
        v_matched := FALSE;
        FOR v_kw IN
            SELECT LOWER(value)
            FROM jsonb_array_elements_text(COALESCE(v_rule.condition_json->'keywords', '[]'::jsonb))
        LOOP
            IF v_kw <> '' AND POSITION(v_kw IN v_lower) > 0 THEN
                v_matched := TRUE;
                EXIT;
            END IF;
        END LOOP;

        IF v_matched THEN
            v_exec_key := 'RULE_' || v_rule.id::TEXT;
            v_inserted_id := NULL;
            INSERT INTO public.live_chat_automation_logs (
                rule_id, conversation_id, school_id, trigger_event, execution_key, action_result
            ) VALUES (
                v_rule.id, p_conversation_id, p_school_id, 'ON_VISITOR_MESSAGE',
                v_exec_key, COALESCE(v_rule.action_json, '{}'::jsonb)
            )
            ON CONFLICT (conversation_id, execution_key) DO NOTHING
            RETURNING id INTO v_inserted_id;

            IF v_inserted_id IS NOT NULL THEN
                FOR v_sa IN
                    SELECT value
                    FROM jsonb_array_elements(COALESCE(v_rule.action_json->'suggest_actions', '[]'::jsonb))
                LOOP
                    IF jsonb_typeof(v_sa) = 'object' THEN
                        v_actions := v_actions || jsonb_build_array(v_sa);
                    END IF;
                END LOOP;
            END IF;
        END IF;
    END LOOP;

    RETURN v_actions;
END;
$$;

-- ----------------------------------------------------------------------------
-- 5. In-App Notifications for Support Responders & Admins
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_notify_agents_in_app(
    p_school_id UUID,
    p_title TEXT,
    p_body TEXT,
    p_conversation_id UUID,
    p_target_agent_id UUID DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_targets UUID[] := ARRAY[]::UUID[];
    v_adm RECORD;
    v_uid UUID;
BEGIN
    IF p_target_agent_id IS NOT NULL THEN
        v_targets := array_append(v_targets, p_target_agent_id);
    END IF;

    FOR v_adm IN
        SELECT id
        FROM public.profiles
        WHERE school_id = p_school_id
          AND LOWER(COALESCE(role, '')) IN ('super_admin', 'admin', 'director')
        ORDER BY created_at ASC
        LIMIT 3
    LOOP
        IF NOT (v_adm.id = ANY(v_targets)) THEN
            v_targets := array_append(v_targets, v_adm.id);
        END IF;
    END LOOP;

    FOREACH v_uid IN ARRAY v_targets
    LOOP
        INSERT INTO public.notifications (
            school_id, user_id, title, body, message, type, category,
            reference_id, reference_type, priority, status
        ) VALUES (
            p_school_id, v_uid, p_title, p_body, p_body, 'live_chat', 'LIVE_CHAT_SUPPORT',
            p_conversation_id, 'live_chat_conversation', 'high', 'New'
        );
    END LOOP;
END;
$$;

-- ----------------------------------------------------------------------------
-- 6. Availability & Ringing Lifecycle Functions
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_get_availability_context(
    p_school_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_cfg JSONB := '{}'::jsonb;
    v_agents JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
    INTO v_cfg
    FROM public.live_chat_configs
    WHERE school_id = p_school_id
    LIMIT 1;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'profile_id', ap.profile_id,
            'availability', ap.availability
        ) ORDER BY ap.profile_id ASC
    ), '[]'::jsonb)
    INTO v_agents
    FROM public.live_chat_agent_profiles ap
    WHERE ap.school_id = p_school_id
      AND ap.is_enabled = TRUE;

    RETURN jsonb_build_object(
        'cfg', COALESCE(v_cfg, '{}'::jsonb),
        'agents', v_agents
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_stop_conversation_ring(
    p_conversation_id UUID,
    p_new_ring_status TEXT DEFAULT 'ACCEPTED'
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.live_chat_conversations
    SET ring_status = CASE WHEN ring_status = 'RINGING' THEN p_new_ring_status ELSE ring_status END,
        ring_expires_at = CASE WHEN ring_status = 'RINGING' THEN NOW() ELSE ring_expires_at END
    WHERE id = p_conversation_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_timeout_conversation_ring(
    p_conversation_id UUID,
    p_school_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_conv_id UUID;
    v_sys RECORD;
BEGIN
    UPDATE public.live_chat_conversations
    SET ring_status = 'TIMED_OUT'
    WHERE id = p_conversation_id
      AND ring_status = 'RINGING'
      AND handover_status IN ('WAITING_FOR_AGENT', 'AGENT_ASSIGNED', 'CONNECTING')
    RETURNING id INTO v_conv_id;

    IF v_conv_id IS NULL THEN
        RETURN jsonb_build_object('timed_out', FALSE);
    END IF;

    INSERT INTO public.live_chat_messages (
        conversation_id, school_id, sender_type, is_internal, sender_name, body_text
    ) VALUES (
        p_conversation_id, p_school_id, 'SYSTEM', FALSE, 'System',
        'No human agent was able to pick up within the wait window. EduAI Assistant will continue helping you, or you can leave a formal enquiry.'
    )
    RETURNING id, sender_type, sender_name, body_text, created_at
    INTO v_sys;

    RETURN jsonb_build_object(
        'timed_out', TRUE,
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

CREATE OR REPLACE FUNCTION public.fn_lc_start_conversation_ring(
    p_conversation_id UUID,
    p_timeout_seconds INT,
    p_target_agent_ids UUID[],
    p_wait_message TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_started TIMESTAMPTZ;
    v_expires TIMESTAMPTZ;
BEGIN
    IF NULLIF(TRIM(COALESCE(p_wait_message, '')), '') IS NOT NULL THEN
        UPDATE public.live_chat_messages
        SET body_text = p_wait_message
        WHERE id = (
            SELECT id
            FROM public.live_chat_messages
            WHERE conversation_id = p_conversation_id
              AND sender_type = 'SYSTEM'
            ORDER BY created_at DESC
            LIMIT 1
        );
    END IF;

    UPDATE public.live_chat_conversations
    SET ring_status = 'RINGING',
        ring_started_at = NOW(),
        ring_expires_at = NOW() + (GREATEST(30, LEAST(900, COALESCE(p_timeout_seconds, 300))) * INTERVAL '1 second'),
        ring_target_agent_ids = COALESCE(p_target_agent_ids, ARRAY[]::UUID[]),
        updated_at = NOW()
    WHERE id = p_conversation_id
    RETURNING ring_started_at, ring_expires_at
    INTO v_started, v_expires;

    RETURN jsonb_build_object(
        'ring_started_at', v_started,
        'ring_expires_at', v_expires
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_set_handover_unavailable(
    p_conversation_id UUID,
    p_school_id UUID,
    p_category_code TEXT DEFAULT NULL,
    p_department_code TEXT DEFAULT NULL,
    p_ai_summary JSONB DEFAULT NULL,
    p_notice_msg TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_sys RECORD;
BEGIN
    UPDATE public.live_chat_conversations
    SET handover_status = 'SUPPORT_UNAVAILABLE',
        mode = 'HYBRID',
        ai_handled = TRUE,
        ring_status = CASE WHEN ring_status = 'RINGING' THEN 'CANCELLED' ELSE ring_status END,
        category_code = COALESCE(NULLIF(TRIM(p_category_code), ''), category_code),
        department_code = COALESCE(NULLIF(TRIM(p_department_code), ''), department_code),
        ai_summary = COALESCE(p_ai_summary, ai_summary),
        last_activity_at = NOW(),
        updated_at = NOW()
    WHERE id = p_conversation_id;

    INSERT INTO public.live_chat_messages (
        conversation_id, school_id, sender_type, is_internal, sender_name, body_text
    ) VALUES (
        p_conversation_id, p_school_id, 'SYSTEM', FALSE, 'System', p_notice_msg
    )
    RETURNING id, sender_type, sender_name, body_text, created_at
    INTO v_sys;

    RETURN jsonb_build_object(
        'id', v_sys.id,
        'sender_type', v_sys.sender_type,
        'sender_name', v_sys.sender_name,
        'body_text', v_sys.body_text,
        'created_at', v_sys.created_at
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 7. Public Chat Messages, Attachments & Feedback
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_update_message_body(
    p_message_id UUID,
    p_body_text TEXT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.live_chat_messages
    SET body_text = p_body_text
    WHERE id = p_message_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_get_public_messages(
    p_conversation_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_msgs JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', m.id,
            'sender_type', m.sender_type,
            'sender_name', CASE
                WHEN m.sender_type IN ('AGENT', 'STAFF') THEN COALESCE(
                    NULLIF(TRIM(p.full_name), ''),
                    CASE WHEN m.sender_name LIKE '%@%' THEN 'Support Agent' ELSE NULLIF(TRIM(m.sender_name), '') END,
                    'Support Agent'
                )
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
    WHERE m.conversation_id = p_conversation_id
      AND m.is_internal = FALSE;

    RETURN v_msgs;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_create_attachment(
    p_conversation_id UUID,
    p_school_id UUID,
    p_original_filename TEXT,
    p_stored_filename TEXT,
    p_storage_path TEXT,
    p_mime_type TEXT,
    p_file_size BIGINT,
    p_sha256_hash TEXT,
    p_visitor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_att RECORD;
BEGIN
    INSERT INTO public.live_chat_attachments (
        conversation_id, school_id, original_filename, stored_filename, storage_path,
        mime_type, file_size, sha256_hash, uploaded_by_visitor_id
    ) VALUES (
        p_conversation_id, p_school_id, p_original_filename, p_stored_filename, p_storage_path,
        p_mime_type, p_file_size, p_sha256_hash, p_visitor_id
    )
    RETURNING id, original_filename, mime_type, file_size, created_at
    INTO v_att;

    RETURN jsonb_build_object(
        'id', v_att.id,
        'original_filename', v_att.original_filename,
        'mime_type', v_att.mime_type,
        'file_size', v_att.file_size,
        'created_at', v_att.created_at
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_record_visitor_message(
    p_conversation_id UUID,
    p_school_id UUID,
    p_sender_label TEXT,
    p_body_text TEXT,
    p_attachment_ids UUID[],
    p_client_msg_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_dup JSONB;
    v_att_list JSONB := '[]'::jsonb;
    v_msg RECORD;
    v_cfg JSONB := '{}'::jsonb;
BEGIN
    IF NULLIF(TRIM(COALESCE(p_client_msg_id, '')), '') IS NOT NULL THEN
        SELECT to_jsonb(m) INTO v_dup
        FROM public.live_chat_messages m
        WHERE m.conversation_id = p_conversation_id
          AND m.client_msg_id = p_client_msg_id
        LIMIT 1;

        IF v_dup IS NOT NULL THEN
            RETURN jsonb_build_object('duplicate', TRUE, 'message', v_dup);
        END IF;
    END IF;

    IF p_attachment_ids IS NOT NULL AND cardinality(p_attachment_ids) > 0 THEN
        SELECT COALESCE(jsonb_agg(
            jsonb_build_object(
                'id', a.id,
                'original_filename', a.original_filename,
                'mime_type', a.mime_type,
                'file_size', a.file_size
            )
        ), '[]'::jsonb)
        INTO v_att_list
        FROM public.live_chat_attachments a
        WHERE a.id = ANY(p_attachment_ids);
    END IF;

    INSERT INTO public.live_chat_messages (
        conversation_id, school_id, sender_type, is_internal, sender_name,
        body_text, attachments, client_msg_id
    ) VALUES (
        p_conversation_id, p_school_id, 'VISITOR', FALSE, p_sender_label,
        p_body_text, v_att_list, p_client_msg_id
    )
    RETURNING id, sender_type, sender_name, body_text, attachments, created_at
    INTO v_msg;

    UPDATE public.live_chat_conversations
    SET unread_agent_count = unread_agent_count + 1,
        last_message_preview = LEFT(p_body_text, 140),
        last_activity_at = NOW(),
        updated_at = NOW()
    WHERE id = p_conversation_id;

    SELECT COALESCE(published_config, '{}'::jsonb)
    INTO v_cfg
    FROM public.live_chat_configs
    WHERE school_id = p_school_id
    LIMIT 1;

    RETURN jsonb_build_object(
        'duplicate', FALSE,
        'message', jsonb_build_object(
            'id', v_msg.id,
            'sender_type', v_msg.sender_type,
            'sender_name', v_msg.sender_name,
            'body_text', v_msg.body_text,
            'attachments', v_msg.attachments,
            'created_at', v_msg.created_at
        ),
        'published_config', COALESCE(v_cfg, '{}'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_get_ai_chat_context(
    p_conversation_id UUID,
    p_school_id UUID,
    p_limit INT DEFAULT 24
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_hist JSONB := '[]'::jsonb;
    v_sch RECORD;
BEGIN
    SELECT COALESCE(jsonb_agg(sub.row_obj ORDER BY sub.created_at ASC), '[]'::jsonb)
    INTO v_hist
    FROM (
        SELECT jsonb_build_object(
            'sender_type', m.sender_type,
            'body_text', m.body_text
        ) AS row_obj,
        m.created_at
        FROM public.live_chat_messages m
        WHERE m.conversation_id = p_conversation_id
          AND m.is_internal = FALSE
        ORDER BY m.created_at ASC
        LIMIT GREATEST(1, COALESCE(p_limit, 24))
    ) sub;

    SELECT name, phone, owner_email INTO v_sch
    FROM public.schools
    WHERE id = p_school_id
    LIMIT 1;

    RETURN jsonb_build_object(
        'history', v_hist,
        'institution', CASE
            WHEN v_sch.name IS NOT NULL THEN jsonb_build_object('name', v_sch.name, 'phone', v_sch.phone, 'owner_email', v_sch.owner_email)
            ELSE jsonb_build_object('name', 'School ERP')
        END
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_save_ai_message(
    p_conversation_id UUID,
    p_school_id UUID,
    p_assistant_name TEXT,
    p_body_text TEXT,
    p_quick_actions JSONB DEFAULT '[]'::jsonb,
    p_kb_sources JSONB DEFAULT '[]'::jsonb,
    p_ai_model TEXT DEFAULT NULL,
    p_prompt_tokens INT DEFAULT 0,
    p_completion_tokens INT DEFAULT 0,
    p_latency_ms INT DEFAULT 0,
    p_mark_ai_handled BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_ai RECORD;
BEGIN
    INSERT INTO public.live_chat_messages (
        conversation_id, school_id, sender_type, is_internal, sender_name, body_text,
        quick_actions, knowledge_sources, ai_model, prompt_tokens, completion_tokens, latency_ms
    ) VALUES (
        p_conversation_id, p_school_id, 'AI', FALSE, COALESCE(NULLIF(TRIM(p_assistant_name), ''), 'EduAI'), p_body_text,
        COALESCE(p_quick_actions, '[]'::jsonb), COALESCE(p_kb_sources, '[]'::jsonb), p_ai_model,
        COALESCE(p_prompt_tokens, 0), COALESCE(p_completion_tokens, 0), COALESCE(p_latency_ms, 0)
    )
    RETURNING id, sender_type, sender_name, body_text, quick_actions, knowledge_sources, ai_model, created_at
    INTO v_ai;

    IF p_ai_model IS DISTINCT FROM 'maintenance-notice' THEN
        UPDATE public.live_chat_conversations
        SET first_response_at = COALESCE(first_response_at, NOW()),
            first_response_by = COALESCE(first_response_by, 'AI'),
            ai_handled = CASE WHEN p_mark_ai_handled THEN TRUE ELSE ai_handled END,
            last_message_preview = LEFT(p_body_text, 140),
            last_activity_at = NOW()
        WHERE id = p_conversation_id;
    END IF;

    RETURN jsonb_build_object(
        'id', v_ai.id,
        'sender_type', v_ai.sender_type,
        'sender_name', v_ai.sender_name,
        'body_text', v_ai.body_text,
        'quick_actions', v_ai.quick_actions,
        'knowledge_sources', v_ai.knowledge_sources,
        'ai_model', v_ai.ai_model,
        'created_at', v_ai.created_at
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_submit_feedback(
    p_conversation_id UUID,
    p_message_id UUID DEFAULT NULL,
    p_feedback TEXT DEFAULT NULL,
    p_csat_rating INT DEFAULT NULL,
    p_csat_comment TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_message_id IS NOT NULL AND p_feedback IS NOT NULL THEN
        UPDATE public.live_chat_messages
        SET feedback = p_feedback,
            feedback_comment = p_csat_comment
        WHERE id = p_message_id
          AND conversation_id = p_conversation_id;
    END IF;

    IF p_csat_rating IS NOT NULL THEN
        UPDATE public.live_chat_conversations
        SET csat_rating = p_csat_rating,
            csat_comment = COALESCE(p_csat_comment, csat_comment)
        WHERE id = p_conversation_id;
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_get_attachment_for_download(
    p_attachment_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row JSONB;
BEGIN
    SELECT to_jsonb(a) || jsonb_build_object('session_token', v.session_token)
    INTO v_row
    FROM public.live_chat_attachments a
    LEFT JOIN public.live_chat_conversations c ON c.id = a.conversation_id
    LEFT JOIN public.live_chat_visitors v ON v.id = COALESCE(a.uploaded_by_visitor_id, c.visitor_id)
    WHERE a.id = p_attachment_id
    LIMIT 1;

    RETURN v_row;
END;
$$;

-- ----------------------------------------------------------------------------
-- 8. Admin Lookups, Rings & Conversation Management
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_lookups(
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_statuses JSONB;
    v_avail JSONB;
    v_strategies JSONB;
    v_kb_types JSONB;
    v_priorities JSONB;
    v_categories JSONB;
    v_languages JSONB;
    v_depts JSONB;
    v_roles JSONB := '[]'::jsonb;
    v_models JSONB := '[]'::jsonb;
    v_staff JSONB := '[]'::jsonb;
    v_lang_vals JSONB := '[]'::jsonb;
BEGIN
    v_statuses := COALESCE(public.fn_get_lookup_by_code(p_school_id, 'CHAT_CONVERSATION_STATUS', FALSE)->'values', '[]'::jsonb);
    v_avail := COALESCE(public.fn_get_lookup_by_code(p_school_id, 'CHAT_AGENT_AVAILABILITY', FALSE)->'values', '[]'::jsonb);
    v_strategies := COALESCE(public.fn_get_lookup_by_code(p_school_id, 'CHAT_ASSIGN_STRATEGY', FALSE)->'values', '[]'::jsonb);
    v_kb_types := COALESCE(public.fn_get_lookup_by_code(p_school_id, 'KB_CONTENT_TYPE', FALSE)->'values', '[]'::jsonb);
    v_priorities := COALESCE(public.fn_get_lookup_by_code(p_school_id, 'CONTACT_PRIORITY', FALSE)->'values', '[]'::jsonb);
    v_categories := COALESCE(public.fn_get_lookup_by_code(p_school_id, 'CONTACT_ENQUIRY_CATEGORY', FALSE)->'values', '[]'::jsonb);
    v_languages := COALESCE(public.fn_get_lookup_by_code(p_school_id, 'CONTACT_LANGUAGE', FALSE)->'values', '[]'::jsonb);
    v_depts := COALESCE(public.fn_get_standard_departments(p_school_id)->'data', '[]'::jsonb);

    v_lang_vals := v_languages;
    IF jsonb_array_length(v_lang_vals) = 0 THEN
        v_lang_vals := '[
            {"code": "English", "label": "English"},
            {"code": "Hindi", "label": "Hindi"},
            {"code": "Spanish", "label": "Spanish"},
            {"code": "French", "label": "French"}
        ]'::jsonb;
    END IF;

    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_roles
    FROM (
        SELECT jsonb_build_object(
            'code', code,
            'name', name,
            'label', COALESCE(NULLIF(TRIM(display_name), ''), INITCAP(REPLACE(name, '_', ' ')))
        ) AS row_obj
        FROM public.app_roles
        WHERE LOWER(COALESCE(status, 'active')) = 'active'
          AND LOWER(name) NOT IN ('student', 'parent')
        ORDER BY COALESCE(NULLIF(TRIM(display_name), ''), INITCAP(REPLACE(name, '_', ' '))) ASC
    ) sub;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', id,
            'provider_name', provider_name,
            'model_name', model_name,
            'display_name', display_name,
            'is_default', is_default
        ) ORDER BY is_default DESC, display_name ASC
    ), '[]'::jsonb)
    INTO v_models
    FROM public.ai_provider_configs
    WHERE is_enabled = TRUE;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', p.id,
            'full_name', p.full_name,
            'role', p.role,
            'role_label', COALESCE(NULLIF(TRIM(ar.display_name), ''), INITCAP(REPLACE(COALESCE(p.role, 'staff'), '_', ' ')))
        ) ORDER BY p.full_name ASC
    ), '[]'::jsonb)
    INTO v_staff
    FROM public.profiles p
    LEFT JOIN public.app_roles ar
      ON LOWER(ar.name) = LOWER(p.role) OR UPPER(ar.code) = UPPER(p.role)
    WHERE (p_school_id IS NULL OR p.school_id = p_school_id)
      AND LOWER(COALESCE(p.role, '')) NOT IN ('student', 'parent', 'student_parent')
      AND COALESCE(p.status, 'Active') IN ('Active', 'ACTIVE', 'active');

    RETURN jsonb_build_object(
        'success', TRUE,
        'statuses', v_statuses,
        'availabilities', v_avail,
        'strategies', v_strategies,
        'kb_types', v_kb_types,
        'priorities', v_priorities,
        'categories', v_categories,
        'departments', v_depts,
        'roles', v_roles,
        'languages', v_lang_vals,
        'kb_statuses', '[
            {"code": "PUBLISHED", "label": "Published"},
            {"code": "DRAFT", "label": "Draft"}
        ]'::jsonb,
        'identity_collection_modes', '[
            {"code": "BEFORE_HANDOVER", "label": "Collect Identity Before Handover"},
            {"code": "BEFORE_CHAT", "label": "Collect Identity Before Chat"},
            {"code": "OPTIONAL", "label": "Optional Identity"}
        ]'::jsonb,
        'ai_models', v_models,
        'staff', v_staff
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_active_rings(
    p_school_id UUID,
    p_agent_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_expired JSONB := '[]'::jsonb;
    v_rings JSONB := '[]'::jsonb;
BEGIN
    IF p_school_id IS NOT NULL THEN
        WITH upd AS (
            UPDATE public.live_chat_conversations
            SET ring_status = 'TIMED_OUT'
            WHERE school_id = p_school_id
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
    WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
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

CREATE OR REPLACE FUNCTION public.fn_lc_admin_mark_conversation_read(
    p_conversation_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.live_chat_conversations
    SET unread_agent_count = 0
    WHERE id = p_conversation_id;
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
    RETURNING school_id, reference_number
    INTO v_conv;

    IF v_conv.school_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    INSERT INTO public.live_chat_messages (
        conversation_id, school_id, sender_type, is_internal, sender_agent_id, sender_name, body_text
    ) VALUES (
        p_conversation_id, v_conv.school_id, 'SYSTEM', FALSE, p_agent_id, 'System',
        'Support agent ' || p_agent_name || ' joined the conversation.'
    )
    RETURNING id, sender_type, sender_name, body_text, created_at
    INTO v_sys;

    PERFORM public.fn_lc_stop_conversation_ring(p_conversation_id, 'ACCEPTED');

    RETURN jsonb_build_object(
        'success', TRUE,
        'school_id', v_conv.school_id,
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
    SELECT id, school_id, assigned_agent_id, assigned_team_id, status
    INTO v_conv
    FROM public.live_chat_conversations
    WHERE id = p_conversation_id
    LIMIT 1;

    IF v_conv.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
    INTO v_cfg
    FROM public.live_chat_configs
    WHERE school_id = v_conv.school_id
    LIMIT 1;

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
        conversation_id, school_id, previous_agent_id, new_agent_id,
        previous_team_id, new_team_id, strategy, assigned_by, reason
    ) VALUES (
        p_conversation_id, v_conv.school_id, v_conv.assigned_agent_id, NULL,
        v_conv.assigned_team_id, v_conv.assigned_team_id, 'HANDOVER_TO_AI', p_actor_id, p_reason
    );

    v_sys_text := p_actor_name || ' transferred the conversation back to ' || v_ai_name || ' (AI Assistant).';
    INSERT INTO public.live_chat_messages (
        conversation_id, school_id, sender_type, is_internal, sender_agent_id, sender_name, body_text
    ) VALUES (
        p_conversation_id, v_conv.school_id, 'SYSTEM', FALSE, p_actor_id, 'System', v_sys_text
    )
    RETURNING id, sender_type, sender_name, body_text, created_at
    INTO v_sys;

    PERFORM public.fn_lc_stop_conversation_ring(p_conversation_id, 'CANCELLED');

    RETURN jsonb_build_object(
        'success', TRUE,
        'school_id', v_conv.school_id,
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

CREATE OR REPLACE FUNCTION public.fn_lc_admin_add_reply_or_note(
    p_conversation_id UUID,
    p_agent_id UUID,
    p_agent_name TEXT,
    p_body_text TEXT,
    p_body_html TEXT,
    p_is_internal BOOLEAN,
    p_mark_resolved BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_conv RECORD;
    v_msg RECORD;
    v_new_status TEXT;
    v_new_handover TEXT;
    v_stopped_ring BOOLEAN := FALSE;
BEGIN
    SELECT * INTO v_conv
    FROM public.live_chat_conversations
    WHERE id = p_conversation_id
    LIMIT 1;

    IF v_conv.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    INSERT INTO public.live_chat_messages (
        conversation_id, school_id, sender_type, is_internal, sender_agent_id, sender_name,
        body_text, body_html
    ) VALUES (
        p_conversation_id, v_conv.school_id,
        CASE WHEN p_is_internal THEN 'SYSTEM' ELSE 'AGENT' END,
        COALESCE(p_is_internal, FALSE),
        p_agent_id, p_agent_name, p_body_text, p_body_html
    )
    RETURNING id, sender_type, is_internal, sender_name, body_text, body_html, created_at
    INTO v_msg;

    IF NOT COALESCE(p_is_internal, FALSE) THEN
        v_new_status := CASE
            WHEN p_mark_resolved THEN 'Resolved'
            WHEN v_conv.status IN ('New', 'Waiting') THEN 'Open'
            ELSE v_conv.status
        END;
        v_new_handover := CASE WHEN p_mark_resolved THEN 'RESOLVED' ELSE 'AGENT_JOINED' END;

        UPDATE public.live_chat_conversations
        SET assigned_agent_id = COALESCE(assigned_agent_id, p_agent_id),
            agent_joined_at = COALESCE(agent_joined_at, NOW()),
            agent_handled = TRUE,
            handover_status = v_new_handover,
            status = v_new_status,
            resolved_at = CASE WHEN v_new_status = 'Resolved' THEN COALESCE(resolved_at, NOW()) ELSE resolved_at END,
            first_response_at = COALESCE(first_response_at, NOW()),
            first_response_by = COALESCE(first_response_by, 'AGENT'),
            unread_visitor_count = unread_visitor_count + 1,
            last_message_preview = LEFT(p_body_text, 140),
            last_activity_at = NOW(),
            updated_at = NOW()
        WHERE id = p_conversation_id;

        IF v_conv.ring_status = 'RINGING' THEN
            PERFORM public.fn_lc_stop_conversation_ring(p_conversation_id, 'ACCEPTED');
            v_stopped_ring := TRUE;
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'school_id', v_conv.school_id,
        'stopped_ring', v_stopped_ring,
        'message', jsonb_build_object(
            'id', v_msg.id,
            'sender_type', v_msg.sender_type,
            'is_internal', v_msg.is_internal,
            'sender_name', v_msg.sender_name,
            'body_text', v_msg.body_text,
            'body_html', v_msg.body_html,
            'created_at', v_msg.created_at
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_ai_suggest_context(
    p_conversation_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_conv RECORD;
    v_msgs JSONB := '[]'::jsonb;
BEGIN
    SELECT c.id, v.full_name, v.anonymous_code
    INTO v_conv
    FROM public.live_chat_conversations c
    JOIN public.live_chat_visitors v ON v.id = c.visitor_id
    WHERE c.id = p_conversation_id
    LIMIT 1;

    IF v_conv.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    SELECT COALESCE(jsonb_agg(sub.row_obj ORDER BY sub.created_at ASC), '[]'::jsonb)
    INTO v_msgs
    FROM (
        SELECT jsonb_build_object(
            'sender_type', m.sender_type,
            'body_text', m.body_text
        ) AS row_obj,
        m.created_at
        FROM public.live_chat_messages m
        WHERE m.conversation_id = p_conversation_id
          AND m.is_internal = FALSE
        ORDER BY m.created_at ASC
        LIMIT 20
    ) sub;

    RETURN jsonb_build_object(
        'success', TRUE,
        'visitor_name', COALESCE(NULLIF(TRIM(v_conv.full_name), ''), v_conv.anonymous_code, 'Visitor'),
        'messages', v_msgs
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_assign_conversation(
    p_conversation_id UUID,
    p_assigned_agent_id UUID DEFAULT NULL,
    p_assigned_team_id UUID DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL,
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_conv RECORD;
    v_agent_name TEXT;
BEGIN
    SELECT * INTO v_conv
    FROM public.live_chat_conversations
    WHERE id = p_conversation_id
    LIMIT 1;

    IF v_conv.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    IF p_assigned_agent_id IS NOT NULL THEN
        SELECT COALESCE(NULLIF(TRIM(full_name), ''), 'Support Agent')
        INTO v_agent_name
        FROM public.profiles
        WHERE id = p_assigned_agent_id
        LIMIT 1;
        IF v_agent_name IS NULL THEN
            v_agent_name := 'Support Agent';
        END IF;
    END IF;

    UPDATE public.live_chat_conversations
    SET assigned_agent_id = p_assigned_agent_id,
        assigned_team_id = COALESCE(p_assigned_team_id, assigned_team_id),
        assigned_at = NOW(),
        handover_status = CASE WHEN p_assigned_agent_id IS NOT NULL THEN 'AGENT_ASSIGNED' ELSE handover_status END,
        last_activity_at = NOW()
    WHERE id = p_conversation_id;

    INSERT INTO public.live_chat_assignment_history (
        conversation_id, school_id, previous_agent_id, new_agent_id,
        previous_team_id, new_team_id, strategy, assigned_by, reason
    ) VALUES (
        p_conversation_id, v_conv.school_id, v_conv.assigned_agent_id, p_assigned_agent_id,
        v_conv.assigned_team_id, p_assigned_team_id, 'MANUAL', p_actor_id,
        COALESCE(NULLIF(TRIM(p_reason), ''), 'Manual agent assignment')
    );

    INSERT INTO public.live_chat_messages (
        conversation_id, school_id, sender_type, is_internal, sender_agent_id, sender_name, body_text
    ) VALUES (
        p_conversation_id, v_conv.school_id, 'SYSTEM', FALSE, p_actor_id, 'System',
        'Conversation assigned to ' || COALESCE(v_agent_name, 'Support Team') || '.'
    );

    IF p_assigned_agent_id IS NOT NULL THEN
        PERFORM public.fn_lc_notify_agents_in_app(
            v_conv.school_id,
            'Chat Assigned [' || v_conv.reference_number || ']',
            'Assigned to ' || v_agent_name,
            p_conversation_id,
            p_assigned_agent_id
        );
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'school_id', v_conv.school_id,
        'assigned_agent_name', v_agent_name
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_update_conversation_status(
    p_conversation_id UUID,
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_category_code TEXT DEFAULT NULL,
    p_department_code TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row RECORD;
    v_stopped BOOLEAN := FALSE;
BEGIN
    UPDATE public.live_chat_conversations
    SET status = COALESCE(p_status, status),
        priority = COALESCE(p_priority, priority),
        category_code = COALESCE(p_category_code, category_code),
        department_code = COALESCE(p_department_code, department_code),
        resolved_at = CASE WHEN p_status = 'Resolved' THEN COALESCE(resolved_at, NOW()) ELSE resolved_at END,
        closed_at = CASE WHEN p_status = 'Closed' THEN COALESCE(closed_at, NOW()) ELSE closed_at END,
        last_activity_at = NOW(),
        updated_at = NOW()
    WHERE id = p_conversation_id
    RETURNING school_id, ring_status
    INTO v_row;

    IF v_row.school_id IS NOT NULL AND p_status IN ('Resolved', 'Closed') AND v_row.ring_status = 'RINGING' THEN
        PERFORM public.fn_lc_stop_conversation_ring(p_conversation_id, 'CANCELLED');
        v_stopped := TRUE;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'school_id', v_row.school_id,
        'stopped_ring', v_stopped
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_update_summary(
    p_conversation_id UUID,
    p_ai_summary JSONB,
    p_verified BOOLEAN DEFAULT TRUE
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.live_chat_conversations
    SET ai_summary = p_ai_summary,
        ai_summary_verified = COALESCE(p_verified, TRUE),
        updated_at = NOW()
    WHERE id = p_conversation_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_toggle_visitor_block(
    p_visitor_id UUID,
    p_is_blocked BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row RECORD;
BEGIN
    UPDATE public.live_chat_visitors
    SET is_blocked = COALESCE(p_is_blocked, TRUE),
        updated_at = NOW()
    WHERE id = p_visitor_id
    RETURNING school_id, full_name, anonymous_code
    INTO v_row;

    IF v_row.school_id IS NULL AND v_row.anonymous_code IS NULL THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    RETURN jsonb_build_object(
        'found', TRUE,
        'school_id', v_row.school_id,
        'visitor_label', COALESCE(NULLIF(TRIM(v_row.full_name), ''), v_row.anonymous_code, p_visitor_id::TEXT)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_list_visitors(
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_data JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_data
    FROM (
        SELECT to_jsonb(v) || jsonb_build_object(
            'conversation_count', COUNT(c.id),
            'active_conversation_id', MAX(c.id::TEXT) FILTER (WHERE c.status NOT IN ('Resolved', 'Closed')),
            'active_handover_status', MAX(c.handover_status) FILTER (WHERE c.status NOT IN ('Resolved', 'Closed')),
            'duration_minutes', ROUND(EXTRACT(EPOCH FROM (v.last_seen_at - v.first_visit_at)) / 60.0, 1)
        ) AS row_obj
        FROM public.live_chat_visitors v
        LEFT JOIN public.live_chat_conversations c ON c.visitor_id = v.id
        WHERE (p_school_id IS NULL OR v.school_id = p_school_id)
        GROUP BY v.id
        ORDER BY v.last_seen_at DESC
        LIMIT 100
    ) sub;

    RETURN v_data;
END;
$$;

-- ----------------------------------------------------------------------------
-- 9. Agents Roster, Bulk Staff Assignment, Teams & Team Member Management
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_agents_and_teams(
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_agents JSONB := '[]'::jsonb;
    v_staff JSONB := '[]'::jsonb;
    v_teams JSONB := '[]'::jsonb;
    v_roles JSONB := '[]'::jsonb;
    v_depts JSONB := '[]'::jsonb;
    v_avail JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_agents
    FROM (
        SELECT jsonb_build_object(
            'profile_id', p.id,
            'full_name', p.full_name,
            'role', p.role,
            'role_label', COALESCE(NULLIF(TRIM(ar.display_name), ''), INITCAP(REPLACE(COALESCE(p.role, 'staff'), '_', ' '))),
            'availability', COALESCE(ap.availability, 'Offline'),
            'is_enabled', COALESCE(ap.is_enabled, FALSE),
            'max_concurrent_chats', COALESCE(ap.max_concurrent_chats, 5),
            'departments', COALESCE(ap.departments, '["GENERAL"]'::jsonb),
            'active_chats', COUNT(c.id) FILTER (WHERE c.status NOT IN ('Resolved', 'Closed')),
            'resolved_chats', COUNT(c.id) FILTER (WHERE c.status IN ('Resolved', 'Closed')),
            'avg_response_seconds', ROUND(COALESCE(AVG(EXTRACT(EPOCH FROM (c.first_response_at - c.created_at))) FILTER (WHERE c.first_response_at IS NOT NULL), 0)::NUMERIC, 1),
            'avg_rating', ROUND(COALESCE(AVG(c.csat_rating) FILTER (WHERE c.csat_rating IS NOT NULL), 0)::NUMERIC, 2)
        ) AS row_obj
        FROM public.live_chat_agent_profiles ap
        JOIN public.profiles p ON p.id = ap.profile_id
        LEFT JOIN public.app_roles ar
          ON LOWER(ar.name) = LOWER(p.role) OR UPPER(ar.code) = UPPER(p.role)
        LEFT JOIN public.live_chat_conversations c
          ON c.assigned_agent_id = p.id
         AND (p_school_id IS NULL OR c.school_id = p_school_id)
        WHERE (p_school_id IS NULL OR COALESCE(ap.school_id, p.school_id) = p_school_id)
        GROUP BY p.id, p.full_name, p.role, ar.display_name, ap.availability, ap.is_enabled, ap.max_concurrent_chats, ap.departments
        ORDER BY ap.is_enabled DESC, p.full_name ASC
    ) sub;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'profile_id', p.id,
            'full_name', p.full_name,
            'role', p.role,
            'role_label', COALESCE(NULLIF(TRIM(ar.display_name), ''), INITCAP(REPLACE(COALESCE(p.role, 'staff'), '_', ' '))),
            'is_assigned', (ap.profile_id IS NOT NULL),
            'is_enabled', COALESCE(ap.is_enabled, FALSE),
            'availability', COALESCE(ap.availability, 'Offline'),
            'max_concurrent_chats', COALESCE(ap.max_concurrent_chats, 5),
            'departments', COALESCE(ap.departments, '["GENERAL"]'::jsonb)
        ) ORDER BY (ap.profile_id IS NOT NULL) DESC, p.full_name ASC
    ), '[]'::jsonb)
    INTO v_staff
    FROM public.profiles p
    LEFT JOIN public.app_roles ar
      ON LOWER(ar.name) = LOWER(p.role) OR UPPER(ar.code) = UPPER(p.role)
    LEFT JOIN public.live_chat_agent_profiles ap
      ON ap.profile_id = p.id
    WHERE (p_school_id IS NULL OR p.school_id = p_school_id)
      AND LOWER(COALESCE(p.role, '')) NOT IN ('student', 'parent', 'student_parent')
      AND COALESCE(p.status, 'Active') IN ('Active', 'ACTIVE', 'active');

    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_teams
    FROM (
        SELECT to_jsonb(t) || jsonb_build_object(
            'members', COALESCE(
                jsonb_agg(
                    jsonb_build_object(
                        'profile_id', p.id,
                        'full_name', p.full_name,
                        'role', p.role,
                        'role_label', COALESCE(NULLIF(TRIM(ar.display_name), ''), INITCAP(REPLACE(COALESCE(p.role, 'staff'), '_', ' '))),
                        'availability', COALESCE(ap.availability, 'Offline'),
                        'is_enabled', COALESCE(ap.is_enabled, FALSE)
                    ) ORDER BY p.full_name ASC
                ) FILTER (WHERE p.id IS NOT NULL),
                '[]'::jsonb
            )
        ) AS row_obj
        FROM public.live_chat_teams t
        LEFT JOIN public.live_chat_team_members tm ON tm.team_id = t.id
        LEFT JOIN public.profiles p ON p.id = tm.profile_id
        LEFT JOIN public.app_roles ar
          ON LOWER(ar.name) = LOWER(p.role) OR UPPER(ar.code) = UPPER(p.role)
        LEFT JOIN public.live_chat_agent_profiles ap ON ap.profile_id = p.id
        WHERE (p_school_id IS NULL OR t.school_id = p_school_id)
        GROUP BY t.id
        ORDER BY t.created_at ASC
    ) sub;

    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_roles
    FROM (
        SELECT jsonb_build_object(
            'code', code,
            'name', name,
            'label', COALESCE(NULLIF(TRIM(display_name), ''), INITCAP(REPLACE(name, '_', ' ')))
        ) AS row_obj
        FROM public.app_roles
        WHERE LOWER(COALESCE(status, 'active')) = 'active'
          AND LOWER(name) NOT IN ('student', 'parent')
        ORDER BY COALESCE(NULLIF(TRIM(display_name), ''), INITCAP(REPLACE(name, '_', ' '))) ASC
    ) sub;

    v_depts := COALESCE(public.fn_get_standard_departments(p_school_id)->'data', '[]'::jsonb);
    v_avail := COALESCE(public.fn_get_lookup_by_code(p_school_id, 'CHAT_AGENT_AVAILABILITY', FALSE)->'values', '[]'::jsonb);

    RETURN jsonb_build_object(
        'success', TRUE,
        'agents', v_agents,
        'institute_staff', v_staff,
        'teams', v_teams,
        'roles', v_roles,
        'departments', v_depts,
        'availabilities', v_avail
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_bulk_manage_agents(
    p_school_id UUID,
    p_profile_ids UUID[],
    p_action TEXT DEFAULT 'ASSIGN',
    p_is_enabled BOOLEAN DEFAULT TRUE,
    p_availability TEXT DEFAULT 'Available',
    p_max_concurrent_chats INT DEFAULT 5,
    p_departments JSONB DEFAULT '["GENERAL"]'::jsonb,
    p_remove_from_teams BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_act TEXT := UPPER(COALESCE(p_action, 'ASSIGN'));
    v_eff_enabled BOOLEAN;
    v_eff_avail TEXT;
    v_pid UUID;
    v_count INT := COALESCE(cardinality(p_profile_ids), 0);
BEGIN
    IF v_count = 0 THEN
        RETURN jsonb_build_object('success', TRUE, 'updated', 0);
    END IF;

    IF v_act = 'UNASSIGN' THEN
        DELETE FROM public.live_chat_agent_profiles
        WHERE profile_id = ANY(p_profile_ids)
          AND (p_school_id IS NULL OR school_id = p_school_id);

        IF COALESCE(p_remove_from_teams, TRUE) THEN
            DELETE FROM public.live_chat_team_members tm
            USING public.live_chat_teams t
            WHERE tm.team_id = t.id
              AND tm.profile_id = ANY(p_profile_ids)
              AND (p_school_id IS NULL OR t.school_id = p_school_id);
        END IF;
    ELSE
        v_eff_enabled := CASE WHEN v_act = 'ENABLE_BELL' THEN TRUE WHEN v_act = 'DISABLE_BELL' THEN FALSE ELSE COALESCE(p_is_enabled, TRUE) END;
        v_eff_avail := CASE WHEN v_act = 'DISABLE_BELL' THEN 'Offline' WHEN v_act = 'ENABLE_BELL' THEN 'Available' ELSE COALESCE(NULLIF(TRIM(p_availability), ''), 'Available') END;

        FOREACH v_pid IN ARRAY p_profile_ids
        LOOP
            INSERT INTO public.live_chat_agent_profiles (
                profile_id, school_id, availability, is_enabled, max_concurrent_chats, departments, last_seen_at, updated_at
            ) VALUES (
                v_pid, p_school_id, v_eff_avail, v_eff_enabled, COALESCE(p_max_concurrent_chats, 5),
                COALESCE(p_departments, '["GENERAL"]'::jsonb), NOW(), NOW()
            )
            ON CONFLICT (profile_id) DO UPDATE SET
                availability = EXCLUDED.availability,
                is_enabled = EXCLUDED.is_enabled,
                max_concurrent_chats = EXCLUDED.max_concurrent_chats,
                departments = EXCLUDED.departments,
                last_seen_at = NOW(),
                updated_at = NOW();
        END LOOP;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'updated', v_count, 'action', v_act);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_upsert_agent_profile(
    p_school_id UUID,
    p_profile_id UUID,
    p_availability TEXT DEFAULT 'Available',
    p_is_enabled BOOLEAN DEFAULT TRUE,
    p_max_concurrent_chats INT DEFAULT 5,
    p_departments JSONB DEFAULT '["GENERAL"]'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row RECORD;
BEGIN
    INSERT INTO public.live_chat_agent_profiles (
        profile_id, school_id, availability, is_enabled, max_concurrent_chats, departments, last_seen_at, updated_at
    ) VALUES (
        p_profile_id, p_school_id, COALESCE(p_availability, 'Available'), COALESCE(p_is_enabled, TRUE),
        COALESCE(p_max_concurrent_chats, 5), COALESCE(p_departments, '["GENERAL"]'::jsonb), NOW(), NOW()
    )
    ON CONFLICT (profile_id) DO UPDATE SET
        availability = EXCLUDED.availability,
        is_enabled = EXCLUDED.is_enabled,
        max_concurrent_chats = EXCLUDED.max_concurrent_chats,
        departments = EXCLUDED.departments,
        last_seen_at = NOW(),
        updated_at = NOW()
    RETURNING * INTO v_row;

    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_remove_agent_from_roster(
    p_school_id UUID,
    p_profile_id UUID,
    p_remove_from_teams BOOLEAN DEFAULT TRUE
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.live_chat_agent_profiles
    WHERE profile_id = p_profile_id
      AND (p_school_id IS NULL OR school_id = p_school_id);

    IF COALESCE(p_remove_from_teams, TRUE) THEN
        DELETE FROM public.live_chat_team_members tm
        USING public.live_chat_teams t
        WHERE tm.team_id = t.id
          AND tm.profile_id = p_profile_id
          AND (p_school_id IS NULL OR t.school_id = p_school_id);
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_save_team(
    p_school_id UUID,
    p_actor_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := NULLIF(TRIM(COALESCE(p_payload->>'id', '')), '')::UUID;
    v_name TEXT := TRIM(COALESCE(p_payload->>'team_name', ''));
    v_dept TEXT := NULLIF(TRIM(COALESCE(p_payload->>'department_code', '')), '');
    v_desc TEXT := p_payload->>'description';
    v_cap INT := COALESCE((p_payload->>'max_capacity')::INT, 25);
    v_sla INT := COALESCE((p_payload->>'sla_response_minutes')::INT, 15);
    v_avail BOOLEAN := COALESCE((p_payload->>'is_available')::BOOLEAN, TRUE);
    v_active BOOLEAN := COALESCE((p_payload->>'is_active')::BOOLEAN, TRUE);
    v_team RECORD;
    v_mid UUID;
BEGIN
    IF v_id IS NOT NULL THEN
        UPDATE public.live_chat_teams
        SET team_name = v_name,
            department_code = v_dept,
            description = v_desc,
            max_capacity = v_cap,
            sla_response_minutes = v_sla,
            is_available = v_avail,
            is_active = v_active,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id
          AND school_id = p_school_id
        RETURNING * INTO v_team;
    ELSE
        INSERT INTO public.live_chat_teams (
            school_id, team_name, department_code, description, max_capacity,
            sla_response_minutes, is_available, is_active, created_by, updated_by
        ) VALUES (
            p_school_id, v_name, v_dept, v_desc, v_cap,
            v_sla, v_avail, v_active, p_actor_id, p_actor_id
        )
        ON CONFLICT (school_id, team_name) DO UPDATE SET
            department_code = EXCLUDED.department_code,
            description = EXCLUDED.description,
            max_capacity = EXCLUDED.max_capacity,
            sla_response_minutes = EXCLUDED.sla_response_minutes,
            is_available = EXCLUDED.is_available,
            is_active = EXCLUDED.is_active
        RETURNING * INTO v_team;
    END IF;

    DELETE FROM public.live_chat_team_members WHERE team_id = v_team.id;

    FOR v_mid IN
        SELECT value::UUID
        FROM jsonb_array_elements_text(COALESCE(p_payload->'member_ids', '[]'::jsonb))
    LOOP
        INSERT INTO public.live_chat_agent_profiles (
            profile_id, school_id, availability, is_enabled, max_concurrent_chats, departments
        ) VALUES (
            v_mid, p_school_id, 'Offline', FALSE, 5,
            jsonb_build_array(COALESCE(v_dept, 'GENERAL'))
        )
        ON CONFLICT (profile_id) DO NOTHING;

        INSERT INTO public.live_chat_team_members (team_id, profile_id)
        VALUES (v_team.id, v_mid)
        ON CONFLICT DO NOTHING;
    END LOOP;

    RETURN to_jsonb(v_team);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_delete_team(
    p_school_id UUID,
    p_team_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.live_chat_teams
    WHERE id = p_team_id
      AND (p_school_id IS NULL OR school_id = p_school_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_remove_team_member(
    p_school_id UUID,
    p_team_id UUID,
    p_profile_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.live_chat_team_members tm
    USING public.live_chat_teams t
    WHERE tm.team_id = t.id
      AND tm.team_id = p_team_id
      AND tm.profile_id = p_profile_id
      AND (p_school_id IS NULL OR t.school_id = p_school_id);
END;
$$;

-- ----------------------------------------------------------------------------
-- 10. Canned Responses, Knowledge Base, Automation Rules & Configs
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_admin_list_canned_responses(
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_data JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(ct) ORDER BY ct.created_at ASC), '[]'::jsonb)
    INTO v_data
    FROM public.communication_templates ct
    WHERE (p_school_id IS NULL OR ct.school_id = p_school_id)
      AND ct.message_type = 'LIVE_CHAT_CANNED';

    RETURN v_data;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_save_canned_response(
    p_school_id UUID,
    p_actor_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_tid UUID := NULLIF(TRIM(COALESCE(p_payload->>'id', '')), '')::UUID;
    v_code TEXT := UPPER(TRIM(COALESCE(p_payload->>'template_code', '')));
    v_name TEXT := TRIM(COALESCE(p_payload->>'template_name', ''));
    v_subj TEXT := TRIM(COALESCE(p_payload->>'subject', ''));
    v_body TEXT := COALESCE(p_payload->>'body', '');
    v_lang TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'language', '')), ''), 'English');
    v_active BOOLEAN := COALESCE((p_payload->>'is_active')::BOOLEAN, TRUE);
    v_row RECORD;
BEGIN
    IF v_tid IS NOT NULL THEN
        UPDATE public.communication_templates
        SET template_code = v_code,
            template_name = v_name,
            subject = v_subj,
            body = v_body,
            language = v_lang,
            is_active = v_active,
            updated_at = NOW()
        WHERE id = v_tid
          AND school_id = p_school_id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.communication_templates (
            school_id, template_code, template_name, message_type, channel, language,
            subject, body, available_variables, is_active, created_by
        ) VALUES (
            p_school_id, v_code, v_name, 'LIVE_CHAT_CANNED', 'IN_APP', v_lang,
            v_subj, v_body,
            '["visitor_name","agent_name","institution_name","conversation_reference","support_email","support_phone"]'::jsonb,
            v_active, p_actor_id
        )
        ON CONFLICT (school_id, template_code, channel) DO UPDATE SET
            template_name = EXCLUDED.template_name,
            subject = EXCLUDED.subject,
            body = EXCLUDED.body,
            language = EXCLUDED.language,
            is_active = EXCLUDED.is_active,
            updated_at = NOW()
        RETURNING * INTO v_row;
    END IF;

    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_delete_canned_response(
    p_template_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.communication_templates
    WHERE id = p_template_id
      AND message_type = 'LIVE_CHAT_CANNED';
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_list_knowledge_base(
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_data JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', kb.id,
            'school_id', kb.school_id,
            'title', kb.title,
            'subject', kb.subject,
            'category', kb.category,
            'content_type', kb.content_type,
            'status', kb.status,
            'is_public', kb.is_public,
            'summary', kb.summary,
            'content', kb.content,
            'tags', kb.tags,
            'version', kb.version,
            'indexing_status', kb.indexing_status,
            'updated_at', kb.updated_at
        ) ORDER BY kb.updated_at DESC
    ), '[]'::jsonb)
    INTO v_data
    FROM public.knowledge_base kb
    WHERE (p_school_id IS NULL OR kb.school_id = p_school_id);

    RETURN v_data;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_save_knowledge_article(
    p_school_id UUID,
    p_actor_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_kid UUID := NULLIF(TRIM(COALESCE(p_payload->>'id', '')), '')::UUID;
    v_title TEXT := TRIM(COALESCE(p_payload->>'title', ''));
    v_subject TEXT := NULLIF(TRIM(COALESCE(p_payload->>'subject', '')), '');
    v_category TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'category', '')), ''), 'General');
    v_ctype TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'content_type', '')), ''), 'FAQ');
    v_status TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'status', '')), ''), 'PUBLISHED');
    v_is_public BOOLEAN := COALESCE((p_payload->>'is_public')::BOOLEAN, TRUE);
    v_summary TEXT := p_payload->>'summary';
    v_content TEXT := COALESCE(p_payload->>'content', '');
    v_tags JSONB := COALESCE(p_payload->'tags', '[]'::jsonb);
    v_source TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'source', '')), ''), 'kb-' || SUBSTR(md5(random()::text || clock_timestamp()::text), 1, 8));
    v_row RECORD;
BEGIN
    IF v_kid IS NOT NULL THEN
        UPDATE public.knowledge_base
        SET title = v_title,
            subject = COALESCE(v_subject, v_title),
            category = v_category,
            content_type = v_ctype,
            status = v_status,
            is_public = v_is_public,
            summary = v_summary,
            content = v_content,
            tags = v_tags,
            version = version + 1,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_kid
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.knowledge_base (
            school_id, title, subject, category, content_type, status,
            is_public, source, summary, content, tags, created_by, updated_by
        ) VALUES (
            p_school_id, v_title, COALESCE(v_subject, v_title), v_category, v_ctype, v_status,
            v_is_public, v_source, v_summary, v_content, v_tags, p_actor_id, p_actor_id
        )
        RETURNING * INTO v_row;
    END IF;

    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_delete_knowledge_article(
    p_kb_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.knowledge_base WHERE id = p_kb_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_list_automation_rules(
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_data JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(r) ORDER BY r.execution_order ASC), '[]'::jsonb)
    INTO v_data
    FROM public.live_chat_automation_rules r
    WHERE (p_school_id IS NULL OR r.school_id = p_school_id);

    RETURN v_data;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_save_automation_rule(
    p_school_id UUID,
    p_actor_id UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_rid UUID := NULLIF(TRIM(COALESCE(p_payload->>'id', '')), '')::UUID;
    v_name TEXT := TRIM(COALESCE(p_payload->>'rule_name', ''));
    v_desc TEXT := p_payload->>'description';
    v_event TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'trigger_event', '')), ''), 'ON_VISITOR_MESSAGE');
    v_cond JSONB := COALESCE(p_payload->'condition_json', '{}'::jsonb);
    v_act JSONB := COALESCE(p_payload->'action_json', '{}'::jsonb);
    v_order INT := COALESCE((p_payload->>'execution_order')::INT, 10);
    v_active BOOLEAN := COALESCE((p_payload->>'is_active')::BOOLEAN, TRUE);
    v_row RECORD;
BEGIN
    IF v_rid IS NOT NULL THEN
        UPDATE public.live_chat_automation_rules
        SET rule_name = v_name,
            description = v_desc,
            trigger_event = v_event,
            condition_json = v_cond,
            action_json = v_act,
            execution_order = v_order,
            is_active = v_active,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_rid
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.live_chat_automation_rules (
            school_id, rule_name, description, trigger_event, condition_json,
            action_json, execution_order, is_active, created_by, updated_by
        ) VALUES (
            p_school_id, v_name, v_desc, v_event, v_cond,
            v_act, v_order, v_active, p_actor_id, p_actor_id
        )
        RETURNING * INTO v_row;
    END IF;

    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_delete_automation_rule(
    p_rule_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM public.live_chat_automation_rules WHERE id = p_rule_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_config(
    p_school_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_row RECORD;
BEGIN
    SELECT * INTO v_row
    FROM public.live_chat_configs
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
    LIMIT 1;

    IF v_row.id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'draft_config', '{}'::jsonb,
            'published_config', '{}'::jsonb,
            'prompt_history', '[]'::jsonb,
            'has_unpublished_changes', FALSE
        );
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'draft_config', COALESCE(v_row.draft_config, '{}'::jsonb),
        'published_config', COALESCE(v_row.published_config, '{}'::jsonb),
        'prompt_history', COALESCE(v_row.prompt_history, '[]'::jsonb),
        'has_unpublished_changes', (COALESCE(v_row.draft_config, '{}'::jsonb) IS DISTINCT FROM COALESCE(v_row.published_config, '{}'::jsonb))
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_save_config_draft(
    p_school_id UUID,
    p_actor_id UUID,
    p_draft_config JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_draft JSONB;
    v_pub JSONB;
BEGIN
    INSERT INTO public.live_chat_configs (school_id, draft_config, updated_by)
    VALUES (p_school_id, p_draft_config, p_actor_id)
    ON CONFLICT (school_id) DO UPDATE SET
        draft_config = EXCLUDED.draft_config,
        updated_by = EXCLUDED.updated_by,
        updated_at = NOW()
    RETURNING draft_config, published_config
    INTO v_draft, v_pub;

    RETURN jsonb_build_object(
        'success', TRUE,
        'draft_config', COALESCE(v_draft, '{}'::jsonb),
        'has_unpublished_changes', (COALESCE(v_draft, '{}'::jsonb) IS DISTINCT FROM COALESCE(v_pub, '{}'::jsonb))
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_publish_config(
    p_school_id UUID,
    p_actor_id UUID,
    p_actor_name TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_pub JSONB := '{}'::jsonb;
BEGIN
    UPDATE public.live_chat_configs
    SET published_config = draft_config,
        prompt_history = COALESCE(prompt_history, '[]'::jsonb) || jsonb_build_array(
            jsonb_build_object(
                'published_at', NOW(),
                'published_by', COALESCE(NULLIF(TRIM(p_actor_name), ''), 'Admin'),
                'system_prompt', draft_config->'ai'->>'system_prompt'
            )
        ),
        published_at = NOW(),
        published_by = p_actor_id,
        updated_at = NOW()
    WHERE school_id = p_school_id
    RETURNING published_config
    INTO v_pub;

    RETURN jsonb_build_object(
        'success', TRUE,
        'published_config', COALESCE(v_pub, '{}'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_revert_config_draft(
    p_school_id UUID,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_draft JSONB := '{}'::jsonb;
BEGIN
    UPDATE public.live_chat_configs
    SET draft_config = published_config,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE school_id = p_school_id
    RETURNING draft_config
    INTO v_draft;

    RETURN jsonb_build_object(
        'success', TRUE,
        'draft_config', COALESCE(v_draft, '{}'::jsonb)
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 11. Enriched Reports & Unified Audit Log Retrieval
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_reports_enriched(
    p_school_id UUID DEFAULT NULL,
    p_from TIMESTAMPTZ DEFAULT NULL,
    p_to TIMESTAMPTZ DEFAULT NULL,
    p_days INT DEFAULT 14
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_base JSONB;
    v_trend JSONB := '[]'::jsonb;
    v_cat JSONB := '[]'::jsonb;
    v_status JSONB := '[]'::jsonb;
    v_agent JSONB := '[]'::jsonb;
    v_hourly JSONB := '[]'::jsonb;
    v_ai_perf JSONB := '{}'::jsonb;
    v_summary JSONB;
    v_total INT := 0;
    v_agent_cnt INT := 0;
    v_ai_only INT := 0;
    v_deflect NUMERIC := 0.0;
    v_win_days INT := CASE WHEN COALESCE(p_days, 14) > 0 THEN p_days ELSE 30 END;
BEGIN
    v_base := COALESCE(public.fn_lc_admin_get_reports(p_school_id, p_from, p_to), '{"success": true}'::jsonb);

    WITH bounds AS (
        SELECT
            COALESCE((p_from AT TIME ZONE 'Asia/Kolkata')::DATE, (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE - (v_win_days - 1)) AS d_start,
            COALESCE((p_to AT TIME ZONE 'Asia/Kolkata')::DATE, (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE) AS d_end
    ),
    series AS (
        SELECT generate_series((SELECT d_start FROM bounds), (SELECT d_end FROM bounds), INTERVAL '1 day')::DATE AS day_date
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'date', s.day_date::TEXT,
            'label', TO_CHAR(s.day_date, 'Mon DD'),
            'total', COALESCE(agg.total, 0),
            'ai_handled', COALESCE(agg.ai_handled, 0),
            'agent_handled', COALESCE(agg.agent_handled, 0),
            'resolved', COALESCE(agg.resolved, 0)
        ) ORDER BY s.day_date ASC
    ), '[]'::jsonb)
    INTO v_trend
    FROM series s
    LEFT JOIN (
        SELECT
            (c.created_at AT TIME ZONE 'Asia/Kolkata')::DATE AS d,
            COUNT(*) AS total,
            COUNT(*) FILTER (WHERE c.ai_handled = TRUE) AS ai_handled,
            COUNT(*) FILTER (WHERE c.agent_handled = TRUE) AS agent_handled,
            COUNT(*) FILTER (WHERE c.status IN ('Resolved', 'Closed')) AS resolved
        FROM public.live_chat_conversations c
        WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
        GROUP BY 1
    ) agg ON agg.d = s.day_date;

    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_cat
    FROM (
        SELECT jsonb_build_object(
            'category_code', COALESCE(c.category_code, 'GENERAL'),
            'category_label', COALESCE(MAX(lv.value_name), INITCAP(REPLACE(COALESCE(c.category_code, 'GENERAL'), '_', ' '))),
            'count', COUNT(*),
            'agent_count', COUNT(*) FILTER (WHERE c.agent_handled = TRUE),
            'resolved_count', COUNT(*) FILTER (WHERE c.status IN ('Resolved', 'Closed'))
        ) AS row_obj,
        COUNT(*) AS cnt
        FROM public.live_chat_conversations c
        LEFT JOIN public.lookup_keys lk
          ON lk.key_code = 'CONTACT_ENQUIRY_CATEGORY'
         AND (lk.school_id = c.school_id OR lk.school_id IS NULL)
        LEFT JOIN public.lookup_values lv
          ON lv.lookup_key_id = lk.id
         AND UPPER(lv.value_code) = UPPER(COALESCE(c.category_code, 'GENERAL'))
         AND UPPER(COALESCE(lv.status, 'ACTIVE')) = 'ACTIVE'
         AND lv.deleted_at IS NULL
        WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
          AND (p_from IS NULL OR c.created_at >= p_from)
          AND (p_to IS NULL OR c.created_at <= p_to)
        GROUP BY COALESCE(c.category_code, 'GENERAL')
        ORDER BY cnt DESC
    ) sub;

    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_status
    FROM (
        SELECT jsonb_build_object(
            'status', COALESCE(status, 'Open'),
            'count', COUNT(*)
        ) AS row_obj,
        COUNT(*) AS cnt
        FROM public.live_chat_conversations
        WHERE (p_school_id IS NULL OR school_id = p_school_id)
          AND (p_from IS NULL OR created_at >= p_from)
          AND (p_to IS NULL OR created_at <= p_to)
        GROUP BY COALESCE(status, 'Open')
        ORDER BY cnt DESC
    ) sub;

    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_agent
    FROM (
        SELECT jsonb_build_object(
            'agent_name', agg.agent_name,
            'handled', agg.handled,
            'resolved', agg.resolved,
            'avg_first_response_seconds', agg.avg_first_response_seconds,
            'avg_csat', agg.avg_csat
        ) AS row_obj
        FROM (
            SELECT
                CASE
                    WHEN p.full_name IS NOT NULL AND TRIM(p.full_name) <> '' AND p.full_name NOT LIKE '%@%'
                        THEN p.full_name
                    WHEN c.assigned_agent_id IS NOT NULL
                        THEN 'Support Agent'
                    ELSE 'Unassigned / AI Only'
                END AS agent_name,
                COUNT(*) AS handled,
                COUNT(*) FILTER (WHERE c.status IN ('Resolved', 'Closed')) AS resolved,
                ROUND(COALESCE(AVG(EXTRACT(EPOCH FROM (c.first_response_at - c.created_at))) FILTER (WHERE c.first_response_at IS NOT NULL), 0)::NUMERIC, 1) AS avg_first_response_seconds,
                ROUND(COALESCE(AVG(c.csat_rating) FILTER (WHERE c.csat_rating IS NOT NULL), 0)::NUMERIC, 2) AS avg_csat
            FROM public.live_chat_conversations c
            LEFT JOIN public.profiles p ON p.id = c.assigned_agent_id
            WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
              AND (p_from IS NULL OR c.created_at >= p_from)
              AND (p_to IS NULL OR c.created_at <= p_to)
            GROUP BY 1
            ORDER BY handled DESC
        ) agg
    ) sub;

    WITH hrs AS (SELECT generate_series(0, 23) AS hr)
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'hour', h.hr,
            'label', LPAD(h.hr::TEXT, 2, '0') || ':00',
            'count', COALESCE(agg.cnt, 0)
        ) ORDER BY h.hr ASC
    ), '[]'::jsonb)
    INTO v_hourly
    FROM hrs h
    LEFT JOIN (
        SELECT EXTRACT(HOUR FROM (created_at AT TIME ZONE 'Asia/Kolkata'))::INT AS hr,
               COUNT(*) AS cnt
        FROM public.live_chat_conversations
        WHERE (p_school_id IS NULL OR school_id = p_school_id)
          AND (p_from IS NULL OR created_at >= p_from)
          AND (p_to IS NULL OR created_at <= p_to)
        GROUP BY 1
    ) agg ON agg.hr = h.hr;

    SELECT jsonb_build_object(
        'total_ai_messages', COUNT(*),
        'helpful_count', COUNT(*) FILTER (WHERE feedback = 'HELPFUL'),
        'not_helpful_count', COUNT(*) FILTER (WHERE feedback = 'NOT_HELPFUL'),
        'avg_latency_ms', ROUND(COALESCE(AVG(latency_ms) FILTER (WHERE COALESCE(latency_ms, 0) > 0), 0)::NUMERIC, 0),
        'kb_grounded_count', COUNT(*) FILTER (WHERE jsonb_array_length(COALESCE(knowledge_sources, '[]'::jsonb)) > 0)
    )
    INTO v_ai_perf
    FROM public.live_chat_messages
    WHERE (p_school_id IS NULL OR school_id = p_school_id)
      AND sender_type = 'AI'
      AND (p_from IS NULL OR created_at >= p_from)
      AND (p_to IS NULL OR created_at <= p_to);

    v_summary := COALESCE(v_base->'summary', '{}'::jsonb);
    v_total := COALESCE((v_summary->>'total_conversations')::INT, 0);
    v_agent_cnt := COALESCE((v_summary->>'agent_handled_count')::INT, 0);
    v_ai_only := GREATEST(0, v_total - v_agent_cnt);
    v_deflect := CASE WHEN v_total > 0 THEN ROUND((100.0 * v_ai_only / v_total)::NUMERIC, 1) ELSE 0.0 END;

    v_ai_perf := COALESCE(v_ai_perf, '{}'::jsonb) || jsonb_build_object(
        'ai_only_count', v_ai_only,
        'human_handover_count', v_agent_cnt,
        'deflection_rate_pct', v_deflect
    );

    RETURN v_base || jsonb_build_object(
        'days', COALESCE(p_days, 14),
        'daily_trend', v_trend,
        'by_category', v_cat,
        'by_status', v_status,
        'by_agent', v_agent,
        'hourly_distribution', v_hourly,
        'ai_performance', v_ai_perf
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_audit_logs(
    p_school_id UUID DEFAULT NULL,
    p_limit INT DEFAULT 100,
    p_category TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_data JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(sub.row_obj), '[]'::jsonb)
    INTO v_data
    FROM (
        SELECT jsonb_build_object(
            'id', combined.id,
            'created_at', combined.created_at,
            'actor_name', combined.actor_name,
            'actor_role', combined.actor_role,
            'event_type', combined.event_type,
            'category', combined.category,
            'action', combined.action,
            'resource', combined.resource,
            'resource_type', combined.resource_type,
            'status', combined.status,
            'details', combined.details
        ) AS row_obj
        FROM (
            SELECT a.id::TEXT AS id,
                   a.created_at,
                   COALESCE(
                     NULLIF(TRIM(p.full_name), ''),
                     CASE WHEN a.user_name LIKE '%@%' THEN 'Support Admin' ELSE NULLIF(TRIM(a.user_name), '') END,
                     'System'
                   ) AS actor_name,
                   COALESCE(a.user_role, p.role, 'system') AS actor_role,
                   a.event_type,
                   CASE
                     WHEN a.event_type ILIKE '%CONFIG%' OR a.event_type ILIKE '%VISITOR%' THEN 'Settings & Security'
                     WHEN a.event_type ILIKE '%KNOWLEDGE%' OR a.event_type ILIKE '%AI%' THEN 'AI & KB'
                     WHEN a.event_type ILIKE '%AGENT%' OR a.event_type ILIKE '%ASSIGN%' OR a.event_type ILIKE '%HANDOVER%' OR a.event_type ILIKE '%TEAM%' THEN 'Routing & Handover'
                     ELSE 'Live Chat Operations'
                   END AS category,
                   a.action,
                   COALESCE(a.resource, a.resource_type, '-') AS resource,
                   COALESCE(a.resource_type, 'live_chat') AS resource_type,
                   COALESCE(a.status, 'Success') AS status,
                   COALESCE(a.changes, '{}'::jsonb) AS details
            FROM public.audit_logs a
            LEFT JOIN public.profiles p ON p.id = a.user_id
            WHERE (p_school_id IS NULL OR a.school_id = p_school_id)
              AND (
                a.module = 'LIVE_CHAT'
                OR a.event_type ILIKE '%LIVE_CHAT%'
                OR COALESCE(a.resource_type, '') ILIKE 'live_chat%'
              )

            UNION ALL

            SELECT h.id::TEXT AS id,
                   h.created_at,
                   COALESCE(
                     NULLIF(TRIM(ap.full_name), ''),
                     NULLIF(TRIM(np.full_name), ''),
                     'Auto Router'
                   ) AS actor_name,
                   COALESCE(ap.role, 'router') AS actor_role,
                   COALESCE(h.strategy, 'ASSIGNMENT') AS event_type,
                   'Routing & Handover' AS category,
                   COALESCE(h.reason, 'Conversation routing event') ||
                     CASE WHEN np.full_name IS NOT NULL THEN ' -> ' || np.full_name ELSE '' END AS action,
                   COALESCE(c.reference_number, h.conversation_id::TEXT) AS resource,
                   'live_chat_assignment_history' AS resource_type,
                   'Success' AS status,
                   jsonb_build_object(
                     'strategy', h.strategy,
                     'previous_agent_id', h.previous_agent_id,
                     'new_agent_id', h.new_agent_id,
                     'new_team_id', h.new_team_id,
                     'reason', h.reason
                   ) AS details
            FROM public.live_chat_assignment_history h
            LEFT JOIN public.live_chat_conversations c ON c.id = h.conversation_id
            LEFT JOIN public.profiles ap ON ap.id = h.assigned_by
            LEFT JOIN public.profiles np ON np.id = h.new_agent_id
            WHERE (p_school_id IS NULL OR h.school_id = p_school_id)

            UNION ALL

            SELECT al.id::TEXT AS id,
                   al.created_at,
                   'Automation Engine' AS actor_name,
                   'automation' AS actor_role,
                   al.trigger_event AS event_type,
                   'Automation' AS category,
                   COALESCE(r.rule_name, al.execution_key) AS action,
                   COALESCE(c.reference_number, al.conversation_id::TEXT, '-') AS resource,
                   'live_chat_automation_logs' AS resource_type,
                   'Success' AS status,
                   al.action_result AS details
            FROM public.live_chat_automation_logs al
            LEFT JOIN public.live_chat_automation_rules r ON r.id = al.rule_id
            LEFT JOIN public.live_chat_conversations c ON c.id = al.conversation_id
            WHERE (p_school_id IS NULL OR al.school_id = p_school_id)
        ) combined
        WHERE (p_category IS NULL OR p_category = '' OR p_category = 'ALL' OR combined.category = p_category)
        ORDER BY combined.created_at DESC
        LIMIT GREATEST(1, LEAST(500, COALESCE(p_limit, 100)))
    ) sub;

    RETURN v_data;
END;
$$;

COMMIT;
