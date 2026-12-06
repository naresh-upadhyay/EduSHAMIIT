-- ============================================================================
-- Migration 667: Additional Stored Procedures for Complete Platform CRUD
-- ============================================================================

BEGIN;

-- 1. Lookup Key / Value CRUD
CREATE OR REPLACE FUNCTION public.fn_platform_upsert_lookup_value(
    p_key_code TEXT,
    p_value_id UUID,
    p_value_code TEXT,
    p_value_name TEXT,
    p_description TEXT,
    p_sort_order INT,
    p_status TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_key_id UUID;
    v_id UUID := COALESCE(p_value_id, gen_random_uuid());
BEGIN
    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE UPPER(key_code) = UPPER(TRIM(p_key_code));
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Lookup key not found');
    END IF;

    IF p_value_id IS NOT NULL THEN
        UPDATE public.platform_lookup_values
        SET value_code = COALESCE(NULLIF(TRIM(p_value_code), ''), value_code),
            value_name = COALESCE(NULLIF(TRIM(p_value_name), ''), value_name),
            description = COALESCE(p_description, description),
            sort_order = COALESCE(p_sort_order, sort_order),
            status = COALESCE(NULLIF(UPPER(TRIM(p_status)), ''), status),
            updated_at = NOW()
        WHERE id = p_value_id AND lookup_key_id = v_key_id;
    ELSE
        INSERT INTO public.platform_lookup_values (id, lookup_key_id, value_code, value_name, description, sort_order, status)
        VALUES (v_id, v_key_id, TRIM(p_value_code), TRIM(p_value_name), p_description, COALESCE(p_sort_order, 10), COALESCE(NULLIF(UPPER(TRIM(p_status)), ''), 'ACTIVE'))
        ON CONFLICT (lookup_key_id, value_code) DO UPDATE SET
            value_name = EXCLUDED.value_name,
            description = EXCLUDED.description,
            sort_order = EXCLUDED.sort_order,
            status = EXCLUDED.status,
            updated_at = NOW()
        RETURNING id INTO v_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

-- 2. Rollback Global Setting to Historical Version
CREATE OR REPLACE FUNCTION public.fn_platform_rollback_setting(
    p_setting_key TEXT,
    p_version INT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_ver RECORD;
BEGIN
    SELECT * INTO v_ver
    FROM public.platform_setting_versions
    WHERE setting_key = p_setting_key AND version = p_version
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Setting version not found');
    END IF;

    RETURN public.fn_platform_save_setting(
        p_setting_key,
        v_ver.value_json,
        'Rollback to v' || p_version,
        p_actor_id
    );
END;
$$;

-- 3. Agreements, Versions & Acceptances CRUD
CREATE OR REPLACE FUNCTION public.fn_platform_upsert_agreement(
    p_agreement_id UUID,
    p_code TEXT,
    p_agreement_type TEXT,
    p_title TEXT,
    p_summary TEXT,
    p_is_mandatory BOOLEAN,
    p_status TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := COALESCE(p_agreement_id, gen_random_uuid());
BEGIN
    IF p_agreement_id IS NOT NULL THEN
        UPDATE public.school_agreements
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            summary = COALESCE(p_summary, summary),
            agreement_type = COALESCE(NULLIF(TRIM(p_agreement_type), ''), agreement_type),
            is_mandatory = COALESCE(p_is_mandatory, is_mandatory),
            status = COALESCE(NULLIF(TRIM(p_status), ''), status),
            updated_at = NOW()
        WHERE id = p_agreement_id;
    ELSE
        INSERT INTO public.school_agreements (id, code, agreement_type, title, summary, is_mandatory, status, created_by)
        VALUES (v_id, UPPER(TRIM(p_code)), p_agreement_type, TRIM(p_title), p_summary, COALESCE(p_is_mandatory, TRUE), COALESCE(p_status, 'active'), p_actor_id);
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_publish_agreement_version(
    p_agreement_id UUID,
    p_version_number TEXT,
    p_content_markdown TEXT,
    p_jurisdiction TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := gen_random_uuid();
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.school_agreements WHERE id = p_agreement_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Agreement not found');
    END IF;

    UPDATE public.agreement_versions SET is_current = FALSE WHERE agreement_id = p_agreement_id;

    INSERT INTO public.agreement_versions (id, agreement_id, version_number, content_markdown, jurisdiction, is_current, published_by)
    VALUES (v_id, p_agreement_id, TRIM(p_version_number), p_content_markdown, COALESCE(NULLIF(TRIM(p_jurisdiction), ''), 'India (DPDP Act 2023)'), TRUE, p_actor_id);

    RETURN jsonb_build_object('success', TRUE, 'version_id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_record_agreement_acceptance(
    p_school_id UUID,
    p_agreement_id UUID,
    p_version_id UUID,
    p_accepted_by_user_id UUID,
    p_accepted_by_name TEXT,
    p_accepted_by_email TEXT,
    p_accepted_by_role TEXT,
    p_ip_address TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := gen_random_uuid();
BEGIN
    INSERT INTO public.agreement_acceptances (
        id, school_id, agreement_id, version_id, accepted_by_user_id,
        accepted_by_name, accepted_by_email, accepted_by_role, ip_address
    )
    VALUES (
        v_id, p_school_id, p_agreement_id, p_version_id, p_accepted_by_user_id,
        p_accepted_by_name, p_accepted_by_email, p_accepted_by_role, p_ip_address
    )
    ON CONFLICT (school_id, version_id) DO UPDATE SET
        accepted_at = NOW(),
        accepted_by_name = EXCLUDED.accepted_by_name,
        accepted_by_email = EXCLUDED.accepted_by_email
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('success', TRUE, 'acceptance_id', v_id);
END;
$$;

-- 4. DPDP Data Access / Correction / Deletion / Breach / Retention CRUD
CREATE OR REPLACE FUNCTION public.fn_platform_upsert_dpdp_request(
    p_request_id UUID,
    p_school_id UUID,
    p_subject_email TEXT,
    p_subject_type TEXT,
    p_request_type TEXT,
    p_status TEXT,
    p_description TEXT,
    p_guardian_verification_status TEXT,
    p_resolution_notes TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := COALESCE(p_request_id, gen_random_uuid());
    v_code TEXT := 'DPDP-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', '') FROM 1 FOR 6));
BEGIN
    IF p_request_id IS NOT NULL THEN
        UPDATE public.data_access_requests
        SET status = COALESCE(p_status, status),
            guardian_verification_status = COALESCE(p_guardian_verification_status, guardian_verification_status),
            resolution_notes = COALESCE(p_resolution_notes, resolution_notes),
            handled_by = p_actor_id,
            completed_at = CASE WHEN LOWER(COALESCE(p_status, '')) = 'completed' THEN NOW() ELSE completed_at END,
            updated_at = NOW()
        WHERE id = p_request_id;
    ELSE
        INSERT INTO public.data_access_requests (
            id, request_code, school_id, subject_email, subject_type, request_type, status,
            description, guardian_verification_status, handled_by
        )
        VALUES (
            v_id, v_code, p_school_id, LOWER(TRIM(p_subject_email)), COALESCE(p_subject_type, 'parent_guardian'),
            COALESCE(p_request_type, 'access'), COALESCE(p_status, 'submitted'),
            p_description, COALESCE(p_guardian_verification_status, 'pending'), p_actor_id
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_create_deletion_request(
    p_school_id UUID,
    p_target_scope TEXT,
    p_target_user_id UUID,
    p_target_email TEXT,
    p_requester_name TEXT,
    p_requester_email TEXT,
    p_reason TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := gen_random_uuid();
    v_code TEXT := 'DEL-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', '') FROM 1 FOR 6));
BEGIN
    INSERT INTO public.data_deletion_requests (
        id, request_code, school_id, target_scope, target_user_id, target_email,
        requester_name, requester_email, reason, status
    )
    VALUES (
        v_id, v_code, p_school_id, COALESCE(p_target_scope, 'user'), p_target_user_id,
        p_target_email, p_requester_name, p_requester_email, p_reason, 'pending_review'
    );

    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'request_code', v_code);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_breach_incident(
    p_incident_id UUID,
    p_title TEXT,
    p_severity TEXT,
    p_status TEXT,
    p_affected_school_ids UUID[],
    p_affected_records_estimate INT,
    p_includes_children_data BOOLEAN,
    p_summary TEXT,
    p_containment_actions TEXT,
    p_dpdp_board_notified BOOLEAN,
    p_principals_notified BOOLEAN,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := COALESCE(p_incident_id, gen_random_uuid());
    v_code TEXT := 'INC-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', '') FROM 1 FOR 6));
BEGIN
    IF p_incident_id IS NOT NULL THEN
        UPDATE public.data_breach_incidents
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            severity = COALESCE(p_severity, severity),
            status = COALESCE(p_status, status),
            affected_school_ids = COALESCE(p_affected_school_ids, affected_school_ids),
            affected_records_estimate = COALESCE(p_affected_records_estimate, affected_records_estimate),
            includes_children_data = COALESCE(p_includes_children_data, includes_children_data),
            summary = COALESCE(p_summary, summary),
            containment_actions = COALESCE(p_containment_actions, containment_actions),
            dpdp_board_notified_at = CASE WHEN p_dpdp_board_notified THEN COALESCE(dpdp_board_notified_at, NOW()) ELSE dpdp_board_notified_at END,
            principals_notified_at = CASE WHEN p_principals_notified THEN COALESCE(principals_notified_at, NOW()) ELSE principals_notified_at END,
            resolved_at = CASE WHEN LOWER(COALESCE(p_status, '')) IN ('resolved', 'closed') THEN COALESCE(resolved_at, NOW()) ELSE resolved_at END,
            updated_at = NOW()
        WHERE id = p_incident_id;
    ELSE
        INSERT INTO public.data_breach_incidents (
            id, incident_code, title, severity, status, affected_school_ids, affected_records_estimate,
            includes_children_data, summary, containment_actions, reported_by
        )
        VALUES (
            v_id, v_code, TRIM(p_title), COALESCE(p_severity, 'medium'), COALESCE(p_status, 'investigating'),
            COALESCE(p_affected_school_ids, ARRAY[]::uuid[]), COALESCE(p_affected_records_estimate, 0),
            COALESCE(p_includes_children_data, FALSE), p_summary, p_containment_actions, p_actor_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_retention_policy(
    p_policy_id UUID,
    p_policy_code TEXT,
    p_data_category TEXT,
    p_retention_days INT,
    p_post_expiry_action TEXT,
    p_legal_basis TEXT,
    p_applies_to_minors BOOLEAN,
    p_is_active BOOLEAN,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := COALESCE(p_policy_id, gen_random_uuid());
BEGIN
    IF p_policy_id IS NOT NULL THEN
        UPDATE public.data_retention_policies
        SET data_category = COALESCE(NULLIF(TRIM(p_data_category), ''), data_category),
            retention_days = COALESCE(p_retention_days, retention_days),
            post_expiry_action = COALESCE(p_post_expiry_action, post_expiry_action),
            legal_basis = COALESCE(p_legal_basis, legal_basis),
            applies_to_minors = COALESCE(p_applies_to_minors, applies_to_minors),
            is_active = COALESCE(p_is_active, is_active),
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = p_policy_id;
    ELSE
        INSERT INTO public.data_retention_policies (
            id, policy_code, data_category, retention_days, post_expiry_action, legal_basis, applies_to_minors, is_active, updated_by
        )
        VALUES (
            v_id, UPPER(TRIM(p_policy_code)), TRIM(p_data_category), GREATEST(COALESCE(p_retention_days, 365), 1),
            COALESCE(p_post_expiry_action, 'anonymize'), p_legal_basis, COALESCE(p_applies_to_minors, FALSE), COALESCE(p_is_active, TRUE), p_actor_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

-- 5. Platform Tickets Update & Internal Notes (Strictly hidden from School Portal)
CREATE OR REPLACE FUNCTION public.fn_platform_get_ticket_detail(p_ticket_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_ticket JSONB;
    v_msgs JSONB;
    v_notes JSONB;
BEGIN
    SELECT jsonb_build_object(
        'id', t.id,
        'ticket_code', t.ticket_code,
        'school_id', t.school_id,
        'school_name', s.name,
        'subject', t.subject,
        'description', t.description,
        'category', t.category,
        'priority', t.priority,
        'status', t.status,
        'escalation_level', t.escalation_level,
        'sla_due_at', t.sla_due_at,
        'resolution_summary', t.resolution_summary,
        'created_at', t.created_at,
        'updated_at', t.updated_at
    ) INTO v_ticket
    FROM public.it_support_tickets t
    LEFT JOIN public.schools s ON s.id = t.school_id
    WHERE t.id = p_ticket_id;

    IF v_ticket IS NULL THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', m.id,
        'sender_id', m.sender_id,
        'sender_name', COALESCE(p.full_name, pu.full_name, 'Support'),
        'message', m.message,
        'message_type', m.message_type,
        'created_at', m.created_at
    ) ORDER BY m.created_at ASC), '[]'::jsonb)
    INTO v_msgs
    FROM public.it_support_ticket_messages m
    LEFT JOIN public.profiles p ON p.id = m.sender_id
    LEFT JOIN public.platform_users pu ON pu.id = m.sender_id
    WHERE m.ticket_id = p_ticket_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', n.id,
        'author_name', pu.full_name,
        'author_email', pu.email,
        'note', n.note,
        'is_escalation_note', n.is_escalation_note,
        'created_at', n.created_at
    ) ORDER BY n.created_at ASC), '[]'::jsonb)
    INTO v_notes
    FROM public.platform_ticket_internal_notes n
    JOIN public.platform_users pu ON pu.id = n.author_platform_user_id
    WHERE n.ticket_id = p_ticket_id;

    RETURN jsonb_build_object('found', TRUE, 'ticket', v_ticket, 'messages', v_msgs, 'internal_notes', v_notes);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_update_ticket(
    p_ticket_id UUID,
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_escalated_to UUID DEFAULT NULL,
    p_escalation_level INT DEFAULT NULL,
    p_resolution_summary TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.it_support_tickets WHERE id = p_ticket_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Ticket not found');
    END IF;

    UPDATE public.it_support_tickets
    SET status = COALESCE(p_status, status),
        priority = COALESCE(p_priority, priority),
        escalated_to_platform_user_id = COALESCE(p_escalated_to, escalated_to_platform_user_id),
        escalation_level = COALESCE(p_escalation_level, escalation_level),
        resolution_summary = COALESCE(p_resolution_summary, resolution_summary),
        resolved_at = CASE WHEN LOWER(COALESCE(p_status, '')) IN ('resolved', 'closed') THEN COALESCE(resolved_at, NOW()) ELSE resolved_at END,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_ticket_id;

    RETURN jsonb_build_object('success', TRUE, 'ticket_id', p_ticket_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_add_ticket_note(
    p_ticket_id UUID,
    p_actor_id UUID,
    p_note TEXT,
    p_is_escalation BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := gen_random_uuid();
BEGIN
    INSERT INTO public.platform_ticket_internal_notes (id, ticket_id, author_platform_user_id, note, is_escalation_note)
    VALUES (v_id, p_ticket_id, p_actor_id, p_note, COALESCE(p_is_escalation, FALSE));
    RETURN jsonb_build_object('success', TRUE, 'note_id', v_id);
END;
$$;

-- 6. Platform Auth Session Registration, Verification, Revocation & Login History
CREATE OR REPLACE FUNCTION public.fn_platform_register_login_session(
    p_platform_user_id UUID,
    p_email TEXT,
    p_token_jti TEXT,
    p_ip_address TEXT,
    p_user_agent TEXT,
    p_device_name TEXT,
    p_browser_name TEXT,
    p_mfa_verified BOOLEAN,
    p_expires_at TIMESTAMPTZ
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := gen_random_uuid();
    v_is_suspicious BOOLEAN := FALSE;
    v_prev_ip TEXT;
BEGIN
    SELECT last_login_ip INTO v_prev_ip FROM public.platform_users WHERE id = p_platform_user_id;
    IF v_prev_ip IS NOT NULL AND p_ip_address IS NOT NULL AND v_prev_ip <> p_ip_address THEN
        v_is_suspicious := TRUE;
    END IF;

    INSERT INTO public.platform_admin_sessions (
        id, platform_user_id, token_jti, ip_address, user_agent, device_name, browser_name, mfa_verified, expires_at
    )
    VALUES (
        v_id, p_platform_user_id, p_token_jti, p_ip_address, p_user_agent, p_device_name, p_browser_name, COALESCE(p_mfa_verified, FALSE), p_expires_at
    );

    UPDATE public.platform_users
    SET failed_login_attempts = 0, locked_until = NULL, last_login_at = NOW(), last_login_ip = p_ip_address, updated_at = NOW()
    WHERE id = p_platform_user_id;

    INSERT INTO public.platform_login_history (platform_user_id, email, status, ip_address, user_agent, is_suspicious)
    VALUES (p_platform_user_id, LOWER(p_email), CASE WHEN v_is_suspicious THEN 'suspicious' ELSE 'success' END, p_ip_address, p_user_agent, v_is_suspicious);

    RETURN jsonb_build_object('success', TRUE, 'session_id', v_id, 'is_suspicious', v_is_suspicious);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_verify_session_active(
    p_platform_user_id UUID,
    p_token_jti TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_user RECORD;
    v_sess RECORD;
BEGIN
    SELECT status, deleted_at INTO v_user FROM public.platform_users WHERE id = p_platform_user_id LIMIT 1;
    IF NOT FOUND OR v_user.deleted_at IS NOT NULL OR v_user.status <> 'active' THEN
        RETURN jsonb_build_object('active', FALSE, 'reason', 'Platform account is disabled or deleted');
    END IF;

    IF p_token_jti IS NOT NULL THEN
        SELECT * INTO v_sess FROM public.platform_admin_sessions WHERE token_jti = p_token_jti AND platform_user_id = p_platform_user_id LIMIT 1;
        IF FOUND THEN
            IF NOT v_sess.is_active OR v_sess.revoked_at IS NOT NULL THEN
                RETURN jsonb_build_object('active', FALSE, 'reason', 'Session has been revoked');
            END IF;
            IF v_sess.expires_at <= NOW() THEN
                RETURN jsonb_build_object('active', FALSE, 'reason', 'Session has expired');
            END IF;
            UPDATE public.platform_admin_sessions SET last_seen_at = NOW() WHERE id = v_sess.id;
        END IF;
    END IF;

    RETURN jsonb_build_object('active', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_revoke_session(
    p_session_id UUID,
    p_actor_id UUID,
    p_reason TEXT DEFAULT 'Revoked by administrator'
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.platform_admin_sessions
    SET is_active = FALSE, revoked_at = NOW(), revoked_by = p_actor_id, revoke_reason = p_reason
    WHERE id = p_session_id;
    RETURN jsonb_build_object('success', FOUND);
END;
$$;

COMMIT;
