-- Migration 669: Stored Procedures for Platform MFA & Ticket Reply
BEGIN;

CREATE OR REPLACE FUNCTION public.fn_platform_mfa_manage(
    p_user_id UUID,
    p_action TEXT,
    p_secret TEXT DEFAULT NULL,
    p_enabled BOOLEAN DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_user RECORD;
BEGIN
    SELECT id, email, mfa_enabled, mfa_secret_enc INTO v_user
    FROM public.platform_users WHERE id = p_user_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Platform user not found');
    END IF;

    IF LOWER(p_action) = 'setup' THEN
        UPDATE public.platform_users SET mfa_secret_enc = p_secret, updated_at = NOW() WHERE id = p_user_id;
        RETURN jsonb_build_object('success', TRUE, 'email', v_user.email);
    ELSIF LOWER(p_action) = 'get_secret' THEN
        RETURN jsonb_build_object('success', TRUE, 'secret', v_user.mfa_secret_enc, 'mfa_enabled', v_user.mfa_enabled);
    ELSIF LOWER(p_action) = 'enable' THEN
        UPDATE public.platform_users SET mfa_enabled = TRUE, updated_at = NOW() WHERE id = p_user_id;
        RETURN jsonb_build_object('success', TRUE, 'mfa_enabled', TRUE);
    ELSIF LOWER(p_action) = 'disable' THEN
        UPDATE public.platform_users SET mfa_enabled = FALSE, mfa_secret_enc = NULL, updated_at = NOW() WHERE id = p_user_id;
        RETURN jsonb_build_object('success', TRUE, 'mfa_enabled', FALSE);
    END IF;

    RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid MFA action');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_reply_ticket(
    p_ticket_id UUID,
    p_sender_id UUID,
    p_message TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := gen_random_uuid();
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.it_support_tickets WHERE id = p_ticket_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Ticket not found');
    END IF;
    INSERT INTO public.it_support_ticket_messages (id, ticket_id, sender_id, message, message_type)
    VALUES (v_id, p_ticket_id, p_sender_id, TRIM(p_message), 'conversation');

    UPDATE public.it_support_tickets
    SET first_response_at = COALESCE(first_response_at, NOW()),
        updated_by = p_sender_id,
        updated_at = NOW()
    WHERE id = p_ticket_id;

    RETURN jsonb_build_object('success', TRUE, 'message_id', v_id);
END;
$$;

COMMIT;
