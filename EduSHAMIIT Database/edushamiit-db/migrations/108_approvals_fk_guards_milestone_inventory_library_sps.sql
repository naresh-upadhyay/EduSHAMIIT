-- ============================================================================
-- Migration 108: Cross-Org Approval Profile Resolver (FK Guard), XP Milestone
--                Reject SP, Inventory PO & Library Request SPs + Inbox Polish
-- ============================================================================
BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Helper: Safely resolve any actor UUID (profiles / platform_users) to an
--    existing public.profiles.id, or NULL so FK columns referencing
--    profiles(id) never fail with 23503 when Platform/Partner admins act.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_resolve_approval_profile_id(
    p_actor_id UUID,
    p_institute_id UUID DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_pid UUID;
    v_email TEXT;
BEGIN
    IF p_actor_id IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT id INTO v_pid
    FROM public.profiles
    WHERE id = p_actor_id
    LIMIT 1;
    IF v_pid IS NOT NULL THEN
        RETURN v_pid;
    END IF;

    SELECT LOWER(TRIM(email)) INTO v_email
    FROM public.platform_users
    WHERE id = p_actor_id AND deleted_at IS NULL
    LIMIT 1;

    IF v_email IS NOT NULL AND v_email <> '' THEN
        SELECT id INTO v_pid
        FROM public.profiles
        WHERE LOWER(TRIM(email)) = v_email
          AND (p_institute_id IS NULL OR institute_id = p_institute_id)
        ORDER BY CASE WHEN institute_id = p_institute_id THEN 0 ELSE 1 END, created_at ASC
        LIMIT 1;
        IF v_pid IS NOT NULL THEN
            RETURN v_pid;
        END IF;
    END IF;

    RETURN NULL;
END;
$function$;

-- ----------------------------------------------------------------------------
-- 2. Upgrade fn_finance_decide_voucher with FK-safe profile resolution
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_finance_decide_voucher(
    p_institute_id UUID,
    p_voucher_id UUID,
    p_action TEXT,
    p_actor_id UUID,
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_row public.finance_manual_entries%ROWTYPE;
    v_act TEXT := UPPER(TRIM(COALESCE(p_action, '')));
    v_new_status TEXT;
    v_clean_reason TEXT := NULLIF(TRIM(COALESCE(p_reason, '')), '');
    v_profile_actor UUID := public.fn_resolve_approval_profile_id(p_actor_id, p_institute_id);
BEGIN
    SELECT * INTO v_row
    FROM public.finance_manual_entries
    WHERE id = p_voucher_id AND institute_id = p_institute_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Financial voucher not found');
    END IF;

    IF v_act IN ('APPROVE', 'APPROVED') THEN
        IF v_row.created_by IS NOT NULL AND (v_row.created_by = p_actor_id OR v_row.created_by = v_profile_actor) THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Creator cannot self-approve a financial voucher');
        END IF;
        v_new_status := 'Approved';
    ELSIF v_act IN ('REJECT', 'REJECTED') THEN
        IF v_clean_reason IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is required');
        END IF;
        v_new_status := 'Rejected';
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Action must be approve or reject');
    END IF;

    UPDATE public.finance_manual_entries
    SET status = v_new_status,
        rejection_reason = CASE WHEN v_new_status = 'Rejected' THEN v_clean_reason ELSE rejection_reason END,
        approved_by = CASE WHEN v_new_status = 'Approved' THEN v_profile_actor ELSE approved_by END,
        approved_at = CASE WHEN v_new_status = 'Approved' THEN NOW() ELSE approved_at END,
        updated_by = v_profile_actor,
        updated_at = NOW()
    WHERE id = p_voucher_id
    RETURNING * INTO v_row;

    IF v_row.created_by IS NOT NULL AND v_row.created_by <> p_actor_id AND (v_profile_actor IS NULL OR v_row.created_by <> v_profile_actor) THEN
        PERFORM public.fn_emit_notification(
            p_institute_id,
            v_row.created_by,
            'Voucher ' || v_new_status || ': ' || v_row.title,
            'Your ' || v_row.entry_type || ' voucher (' || COALESCE(v_row.reference_no, v_row.title) || ') was ' || LOWER(v_new_status) ||
                CASE WHEN v_clean_reason IS NOT NULL THEN ': ' || v_clean_reason ELSE '.' END,
            'voucher_approval',
            'Finance',
            CASE WHEN v_new_status = 'Rejected' THEN 'high' ELSE 'normal' END,
            p_voucher_id,
            'voucher',
            '/admin/finance?tab=4&id=' || p_voucher_id::TEXT,
            'all',
            p_actor_id,
            NULL
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$function$;

-- ----------------------------------------------------------------------------
-- 3. Upgrade fn_hr_decide_policy, fn_calendar_decide_schedule,
--    fn_decide_document_approval & fn_approve_reject_notice with FK guard
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_hr_decide_policy(
    p_institute_id UUID,
    p_policy_id UUID,
    p_action TEXT,
    p_actor_id UUID,
    p_actor_email TEXT,
    p_actor_role TEXT DEFAULT 'admin',
    p_comments_or_reason TEXT DEFAULT NULL,
    p_allow_self_approve BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_pol public.hr_policies%ROWTYPE;
    v_act TEXT := LOWER(TRIM(COALESCE(p_action, '')));
    v_clean_text TEXT := NULLIF(TRIM(COALESCE(p_comments_or_reason, '')), '');
    v_target_status TEXT;
    v_profile_actor UUID := public.fn_resolve_approval_profile_id(p_actor_id, p_institute_id);
BEGIN
    SELECT * INTO v_pol
    FROM public.hr_policies
    WHERE id = p_policy_id AND institute_id = p_institute_id AND COALESCE(is_deleted, FALSE) = FALSE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Policy not found.');
    END IF;

    IF v_act = 'approve' THEN
        IF UPPER(COALESCE(v_pol.status, '')) <> 'PENDING_REVIEW' THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Only PENDING_REVIEW policies can be approved (current: ' || COALESCE(v_pol.status, 'UNKNOWN') || ').');
        END IF;
        IF NOT p_allow_self_approve AND v_pol.created_by IS NOT NULL AND (v_pol.created_by = p_actor_id OR v_pol.created_by = v_profile_actor) THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Policy author cannot approve their own policy submission.');
        END IF;
        v_target_status := 'APPROVED';
        UPDATE public.hr_policies
        SET status = 'APPROVED',
            approved_at = NOW(),
            approved_by = v_profile_actor,
            approved_by_name = COALESCE(NULLIF(TRIM(p_actor_email), ''), 'Reviewer'),
            updated_at = NOW(),
            updated_by = v_profile_actor
        WHERE id = p_policy_id AND institute_id = p_institute_id
        RETURNING * INTO v_pol;
    ELSIF v_act = 'reject' THEN
        IF v_clean_text IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is mandatory.');
        END IF;
        v_target_status := 'REJECTED';
        UPDATE public.hr_policies
        SET status = 'REJECTED',
            rejection_reason = v_clean_text,
            updated_at = NOW(),
            updated_by = v_profile_actor
        WHERE id = p_policy_id AND institute_id = p_institute_id
        RETURNING * INTO v_pol;
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Invalid action.');
    END IF;

    INSERT INTO public.hr_policy_approvals (
        institute_id, policy_id, version_number, from_status, to_status,
        performed_by, performer_name, performer_role, comments
    ) VALUES (
        p_institute_id, p_policy_id, COALESCE(v_pol.current_version, '1.0'),
        'PENDING_REVIEW', v_target_status, v_profile_actor, p_actor_email, p_actor_role, v_clean_text
    );

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_pol), 'created_by', v_pol.created_by, 'title', v_pol.title);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_calendar_decide_schedule(
    p_schedule_id UUID,
    p_action TEXT,
    p_actor_id UUID,
    p_reason TEXT DEFAULT NULL,
    p_allow_self_approve BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_sch public.schedules%ROWTYPE;
    v_act TEXT := LOWER(TRIM(COALESCE(p_action, '')));
    v_clean_reason TEXT := NULLIF(TRIM(COALESCE(p_reason, '')), '');
    v_new_status TEXT;
    v_profile_actor UUID;
BEGIN
    SELECT * INTO v_sch FROM public.schedules WHERE id = p_schedule_id AND deleted_at IS NULL LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Schedule not found.');
    END IF;

    v_profile_actor := public.fn_resolve_approval_profile_id(p_actor_id, v_sch.institute_id);

    IF v_act = 'approve' THEN
        IF NOT p_allow_self_approve AND v_sch.created_by IS NOT NULL AND (v_sch.created_by = p_actor_id OR v_sch.created_by = v_profile_actor) THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Schedule requester cannot approve their own schedule request.');
        END IF;
        v_new_status := 'scheduled';
    ELSIF v_act = 'reject' THEN
        IF v_clean_reason IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is mandatory when rejecting a schedule.');
        END IF;
        v_new_status := 'rejected';
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Invalid decision.');
    END IF;

    UPDATE public.schedules
    SET status = v_new_status,
        approval_status = CASE WHEN v_act = 'approve' THEN 'approved' ELSE 'rejected' END,
        approved_by = v_profile_actor,
        approved_at = NOW(),
        updated_at = NOW()
    WHERE id = p_schedule_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'schedule_id', p_schedule_id,
        'status', v_new_status,
        'title', v_sch.title,
        'created_by', v_sch.created_by,
        'institute_id', v_sch.institute_id
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_decide_document_approval(
    p_institute_id TEXT,
    p_doc_id UUID,
    p_actor_id UUID,
    p_action TEXT,
    p_comments_or_reason TEXT DEFAULT NULL,
    p_allow_self_approve BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_pending RECORD;
    v_act TEXT := LOWER(TRIM(COALESCE(p_action, '')));
    v_clean_text TEXT := NULLIF(TRIM(COALESCE(p_comments_or_reason, '')), '');
    v_target_status TEXT;
    v_req_uid UUID;
    v_profile_actor UUID;
    v_inst_uuid UUID;
BEGIN
    SELECT da.id AS approval_id, da.requester_id, d.title, d.owner_id, d.is_deleted
    INTO v_pending
    FROM public.document_approvals da
    JOIN public.user_documents d ON d.id = da.document_id
    WHERE da.document_id = p_doc_id
      AND da.institute_id = p_institute_id
      AND LOWER(COALESCE(da.status, '')) IN ('pending', 'in review')
    ORDER BY da.submitted_at DESC NULLS LAST
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Document has no pending approval request');
    END IF;
    IF COALESCE(v_pending.is_deleted, FALSE) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Cannot process a document that is in Trash. Restore it first.');
    END IF;

    BEGIN
        v_inst_uuid := p_institute_id::UUID;
    EXCEPTION WHEN OTHERS THEN
        v_inst_uuid := NULL;
    END;
    v_profile_actor := public.fn_resolve_approval_profile_id(p_actor_id, v_inst_uuid);
    v_req_uid := COALESCE(v_pending.requester_id, v_pending.owner_id);

    IF v_act = 'approve' THEN
        IF NOT p_allow_self_approve AND v_req_uid IS NOT NULL AND (v_req_uid = p_actor_id OR v_req_uid = v_profile_actor) THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Requester cannot approve their own document submission');
        END IF;
        v_target_status := 'Approved';
    ELSIF v_act = 'reject' THEN
        IF v_clean_text IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is mandatory');
        END IF;
        v_target_status := 'Rejected';
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Invalid document decision action');
    END IF;

    UPDATE public.user_documents
    SET approval_status = v_target_status,
        approval_notes = COALESCE(v_clean_text, v_target_status),
        updated_at = NOW()
    WHERE id = p_doc_id AND institute_id = p_institute_id;

    UPDATE public.document_approvals
    SET status = v_target_status,
        approver_id = v_profile_actor,
        reviewed_at = NOW(),
        comments = CASE WHEN v_target_status = 'Approved' THEN COALESCE(v_clean_text, 'Approved') ELSE comments END,
        rejection_reason = CASE WHEN v_target_status = 'Rejected' THEN v_clean_text ELSE rejection_reason END
    WHERE id = v_pending.approval_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'status', v_target_status,
        'title', COALESCE(v_pending.title, 'Document'),
        'requester_id', v_req_uid
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_approve_reject_notice(
    p_institute_id UUID,
    p_notice_id UUID,
    p_approver_id UUID,
    p_action TEXT,
    p_reason TEXT DEFAULT NULL::text
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_approver_name TEXT;
    v_approver_role TEXT;
    v_new_status TEXT;
    v_new_approval_status TEXT;
    v_profile_actor UUID := public.fn_resolve_approval_profile_id(p_approver_id, p_institute_id);
BEGIN
    SELECT full_name, COALESCE(role, 'principal')
    INTO v_approver_name, v_approver_role
    FROM public.profiles
    WHERE id = COALESCE(v_profile_actor, p_approver_id)
    LIMIT 1;

    IF v_approver_name IS NULL THEN
        SELECT full_name, COALESCE(role, 'platform_owner')
        INTO v_approver_name, v_approver_role
        FROM public.platform_users
        WHERE id = p_approver_id AND deleted_at IS NULL
        LIMIT 1;
    END IF;
    v_approver_name := COALESCE(v_approver_name, 'Platform Approver');
    v_approver_role := COALESCE(v_approver_role, 'principal');

    IF p_action = 'approve' THEN
        v_new_status := 'published';
        v_new_approval_status := 'approved';
    ELSIF p_action = 'reject' THEN
        IF p_reason IS NULL OR TRIM(p_reason) = '' THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Rejection reason is mandatory');
        END IF;
        v_new_status := 'rejected';
        v_new_approval_status := 'rejected';
    ELSIF p_action = 'request_changes' THEN
        IF p_reason IS NULL OR TRIM(p_reason) = '' THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Comment/reason for changes is mandatory');
        END IF;
        v_new_status := 'draft';
        v_new_approval_status := 'changes_requested';
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid approval action');
    END IF;

    UPDATE public.notices
    SET
        status = v_new_status,
        approval_status = v_new_approval_status,
        approved_by = v_profile_actor,
        approved_at = NOW(),
        rejection_reason = p_reason,
        published_at = CASE WHEN v_new_status = 'published' AND published_at IS NULL THEN NOW() ELSE published_at END,
        updated_at = NOW()
    WHERE id = p_notice_id AND (institute_id = p_institute_id OR institute_id IS NULL);

    INSERT INTO public.notice_audit_logs (
        institute_id, notice_id, user_id, user_name, user_role, action, details
    ) VALUES (
        p_institute_id, p_notice_id, v_profile_actor, v_approver_name, v_approver_role, p_action,
        jsonb_build_object('status', v_new_status, 'approval_status', v_new_approval_status, 'reason', p_reason)
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'notice_id', p_notice_id,
        'status', v_new_status,
        'approval_status', v_new_approval_status
    );
END;
$function$;

-- ----------------------------------------------------------------------------
-- 4. Upgrade fn_xp_approve_milestone + Add fn_xp_reject_milestone SP
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_xp_approve_milestone(
    p_institute_id UUID,
    p_user_id UUID,
    p_goal_id UUID,
    p_milestone_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_ms RECORD;
    v_goal RECORD;
    v_profile_actor UUID := public.fn_resolve_approval_profile_id(p_user_id, p_institute_id);
BEGIN
    UPDATE public.xp_goal_milestones
    SET status = 'APPROVED',
        approved_by = v_profile_actor,
        approved_at = NOW(),
        xp_awarded = TRUE
    WHERE id = p_milestone_id AND goal_id = p_goal_id AND institute_id = p_institute_id
    RETURNING * INTO v_ms;
    IF v_ms.id IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT * INTO v_goal FROM public.xp_goals WHERE id = p_goal_id;
    IF COALESCE(v_ms.xp_reward, 0) > 0 AND v_goal.owner_id IS NOT NULL THEN
        PERFORM public.fn_xp_award_event(
            p_institute_id,
            v_goal.owner_id,
            v_ms.xp_reward,
            'goal_milestone',
            p_milestone_id,
            'Milestone reached: ' || v_ms.title,
            NULL,
            'GOALS_OKRS',
            COALESCE(v_profile_actor, p_user_id),
            'goal_ms:' || p_milestone_id::TEXT
        );
    END IF;
    RETURN to_jsonb(v_ms);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_xp_reject_milestone(
    p_institute_id UUID,
    p_user_id UUID,
    p_goal_id UUID,
    p_milestone_id UUID,
    p_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_ms RECORD;
    v_goal RECORD;
    v_clean_reason TEXT := NULLIF(TRIM(COALESCE(p_reason, '')), '');
    v_profile_actor UUID := public.fn_resolve_approval_profile_id(p_user_id, p_institute_id);
BEGIN
    IF v_clean_reason IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is mandatory');
    END IF;

    UPDATE public.xp_goal_milestones
    SET status = 'REJECTED',
        approved_by = v_profile_actor,
        approved_at = NOW(),
        xp_awarded = FALSE
    WHERE id = p_milestone_id AND goal_id = p_goal_id AND institute_id = p_institute_id
    RETURNING * INTO v_ms;
    IF v_ms.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Milestone not found');
    END IF;

    SELECT * INTO v_goal FROM public.xp_goals WHERE id = p_goal_id;
    IF v_goal.owner_id IS NOT NULL AND v_goal.owner_id <> p_user_id AND (v_profile_actor IS NULL OR v_goal.owner_id <> v_profile_actor) THEN
        PERFORM public.fn_emit_notification(
            p_institute_id,
            v_goal.owner_id,
            'Milestone Rejected: ' || COALESCE(v_ms.title, 'Goal Milestone'),
            'Milestone for goal "' || COALESCE(v_goal.title, 'Goal') || '" was rejected: ' || v_clean_reason,
            'work_approval',
            'Recognition',
            'high',
            p_milestone_id,
            'xp_goal_milestone',
            '/admin/leaderboard?tab=3',
            'all',
            p_user_id,
            NULL
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_ms));
END;
$function$;

-- ----------------------------------------------------------------------------
-- 5. Stored Procedures for Inventory Purchase Orders & Library Requests
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_inventory_decide_purchase_order(
    p_institute_id UUID,
    p_po_id_or_number TEXT,
    p_action TEXT,
    p_actor_id UUID,
    p_allow_self_approve BOOLEAN DEFAULT FALSE,
    p_comments_or_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_po public.inventory_purchase_orders%ROWTYPE;
    v_act TEXT := LOWER(TRIM(COALESCE(p_action, '')));
    v_clean_text TEXT := NULLIF(TRIM(COALESCE(p_comments_or_reason, '')), '');
    v_profile_actor UUID := public.fn_resolve_approval_profile_id(p_actor_id, p_institute_id);
BEGIN
    SELECT * INTO v_po
    FROM public.inventory_purchase_orders
    WHERE institute_id = p_institute_id
      AND (
          id::TEXT = TRIM(COALESCE(p_po_id_or_number, ''))
          OR po_number = TRIM(COALESCE(p_po_id_or_number, ''))
      )
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Purchase order not found.');
    END IF;

    IF v_act = 'approve' THEN
        IF NOT p_allow_self_approve AND v_po.requested_by IS NOT NULL AND (v_po.requested_by = p_actor_id OR v_po.requested_by = v_profile_actor) THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Purchase order requester cannot self-approve their own PO.');
        END IF;
        UPDATE public.inventory_purchase_orders
        SET status = 'Approved',
            approved_by = v_profile_actor,
            approved_at = NOW(),
            updated_at = NOW()
        WHERE id = v_po.id AND institute_id = p_institute_id
        RETURNING * INTO v_po;
    ELSIF v_act = 'reject' THEN
        IF v_clean_text IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is mandatory.');
        END IF;
        UPDATE public.inventory_purchase_orders
        SET status = 'Rejected',
            notes = COALESCE(NULLIF(notes, '') || E'\n', '') || 'Rejected: ' || v_clean_text,
            updated_at = NOW()
        WHERE id = v_po.id AND institute_id = p_institute_id
        RETURNING * INTO v_po;
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Invalid action.');
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'po_id', v_po.id::TEXT,
        'status', v_po.status,
        'requested_by', v_po.requested_by::TEXT,
        'po_number', v_po.po_number
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_library_decide_request(
    p_institute_id UUID,
    p_request_id UUID,
    p_approved BOOLEAN,
    p_actor_id UUID,
    p_comments TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_lr public.library_requests%ROWTYPE;
    v_appr_status TEXT := CASE WHEN p_approved THEN 'APPROVED' ELSE 'REJECTED' END;
    v_req_status TEXT := CASE WHEN p_approved THEN 'IN_PROGRESS' ELSE 'REJECTED' END;
    v_profile_actor UUID := public.fn_resolve_approval_profile_id(p_actor_id, p_institute_id);
    v_clean_comments TEXT := NULLIF(TRIM(COALESCE(p_comments, '')), '');
BEGIN
    UPDATE public.library_requests
    SET approval_status = v_appr_status,
        approved_by = v_profile_actor,
        approved_at = NOW(),
        approval_comments = COALESCE(v_clean_comments, approval_comments),
        status = v_req_status,
        updated_by = v_profile_actor,
        updated_at = NOW()
    WHERE id = p_request_id AND institute_id = p_institute_id
    RETURNING * INTO v_lr;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Library request not found');
    END IF;

    INSERT INTO public.library_request_status_history (
        institute_id, request_id, from_status, to_status, changed_by, action, comment, created_at
    ) VALUES (
        p_institute_id, p_request_id, 'PENDING_APPROVAL', v_req_status, v_profile_actor,
        v_appr_status, COALESCE(v_clean_comments, 'Request ' || v_appr_status), NOW()
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'request_id', v_lr.id::TEXT,
        'approval_status', v_appr_status,
        'status', v_req_status,
        'title', v_lr.title,
        'uid', COALESCE(v_lr.requester_user_id, v_lr.student_id)::TEXT
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_resolve_notification_action_url(
    p_reference_type TEXT,
    p_reference_id UUID DEFAULT NULL::uuid,
    p_type TEXT DEFAULT NULL::text,
    p_category TEXT DEFAULT NULL::text,
    p_portal_scope TEXT DEFAULT 'all'::text,
    p_metadata JSONB DEFAULT '{}'::jsonb
) RETURNS TEXT
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_ref_type TEXT := LOWER(TRIM(COALESCE(p_reference_type, '')));
    v_type TEXT := LOWER(TRIM(COALESCE(p_type, '')));
    v_cat TEXT := LOWER(TRIM(COALESCE(p_category, '')));
    v_scope TEXT := LOWER(TRIM(COALESCE(p_portal_scope, 'all')));
    v_ref TEXT := COALESCE(p_reference_id::text, NULLIF(TRIM(COALESCE(p_metadata->>'entity_id', '')), ''));
    v_tab TEXT := NULLIF(TRIM(COALESCE(p_metadata->>'tab', '')), '');
BEGIN
    IF NULLIF(TRIM(COALESCE(p_metadata->>'action_url', '')), '') IS NOT NULL THEN
        RETURN p_metadata->>'action_url';
    END IF;

    IF v_scope = 'platform' THEN
        IF v_ref_type IN ('platform_work_item', 'platform_work_comment', 'work_item', 'work_review') OR v_type IN ('work_assigned', 'work_updated', 'work_comment', 'work_approval', 'work_review') THEN
            RETURN '/platform/work/board' || CASE WHEN v_ref IS NOT NULL THEN '?item_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_calendar_event', 'platform_calendar_rsvp', 'schedule', 'calendar_event', 'schedule_approval') OR v_type IN ('calendar_schedule', 'calendar_invite', 'calendar_rsvp', 'schedule_approval') THEN
            RETURN '/platform/calendar' || CASE WHEN v_ref IS NOT NULL THEN '?event_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_message_thread', 'platform_message', 'message') OR v_type IN ('platform_message', 'message', 'direct_message') THEN
            RETURN '/platform/messages' || CASE WHEN v_ref IS NOT NULL THEN '?chat_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('module_request') OR v_type = 'module_request' THEN
            RETURN '/platform/modules?tab=3' || CASE WHEN v_ref IS NOT NULL THEN '&request_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('data_deletion_request', 'dpdp_deletion') OR v_type IN ('data_deletion', 'dpdp_deletion') THEN
            RETURN '/platform/data-management/deletions' || CASE WHEN v_ref IS NOT NULL THEN '?request_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('backup_record') OR v_type = 'backup_failed' THEN
            RETURN '/platform/backups';
        ELSIF v_ref_type IN ('it_support_ticket', 'ticket', 'support_ticket') OR v_type IN ('ticket', 'support_ticket') THEN
            RETURN '/platform/tickets' || CASE WHEN v_ref IS NOT NULL THEN '?ticket_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('support_session', 'support_access_approval') THEN
            RETURN '/platform/support-sessions' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('institute', 'partner') THEN
            RETURN '/platform/institutes' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_announcement', 'announcement', 'notice', 'notice_approval') OR v_cat = 'announcement' OR v_type = 'notice_approval' THEN
            RETURN '/platform/announcements' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
        END IF;
        RETURN '/platform/notifications';
    END IF;

    IF v_scope IN ('student', 'parent') THEN
        IF v_ref_type IN ('transport', 'route', 'trip', 'stop', 'vehicle_live_alert') OR v_cat IN ('transport', 'trip_updates', 'delays', 'route_changes', 'emergency') OR v_type IN ('transport', 'trip_updates', 'bus_stoppage') THEN
            RETURN '/student/transport' || CASE WHEN v_ref IS NOT NULL THEN '?trip_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('student_fee_invoice', 'payment_intent', 'fee') OR v_cat IN ('payments', 'fee') OR v_type IN ('fee_pending', 'fee_overdue', 'payment_received') THEN
            RETURN '/student/fees' || CASE WHEN v_ref IS NOT NULL THEN '?invoice_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('group_message', 'direct_message', 'message') OR v_type IN ('message', 'direct_message', 'group_message') THEN
            RETURN '/student/messaging' || CASE WHEN v_ref IS NOT NULL THEN '?chat_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('work_item', 'homework', 'assignment') OR v_type IN ('work_assigned', 'homework') THEN
            RETURN '/student/work' || CASE WHEN v_ref IS NOT NULL THEN '?item_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('exam', 'exam_result') OR v_type IN ('exam', 'exam_result', 'result_published') THEN
            RETURN CASE WHEN v_ref IS NOT NULL THEN '/student/exams/result/' || v_ref ELSE '/student/results' END;
        ELSIF v_ref_type IN ('leave_application', 'hostel_leave_outing_request') OR v_type IN ('leave_decision', 'hostel_outing') THEN
            RETURN '/student/leave-application' || CASE WHEN v_ref IS NOT NULL THEN '?id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('notice', 'announcement') OR v_cat IN ('announcement', 'notice') THEN
            RETURN '/student/notices' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('schedule', 'calendar_event') OR v_type IN ('calendar_schedule', 'calendar_invite') THEN
            RETURN '/student/calendar' || CASE WHEN v_ref IS NOT NULL THEN '?event_id=' || v_ref ELSE '' END;
        END IF;
        RETURN '/student/alerts-notifications';
    END IF;

    IF v_ref_type IN ('group_message', 'direct_message', 'message') OR v_type IN ('message', 'direct_message', 'group_message') THEN
        RETURN '/admin/messaging' || CASE WHEN v_ref IS NOT NULL THEN '?chat_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('live_chat', 'live_chat_conversation') OR v_type = 'live_chat' THEN
        RETURN '/admin/live-chat' || CASE WHEN v_ref IS NOT NULL THEN '?conv_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('work_item', 'work_item_comment', 'work_approval', 'work_review', 'homework') OR v_type IN ('work_assigned', 'work_updated', 'work_comment', 'work_approval', 'work_review', 'homework') THEN
        RETURN '/admin/work' || CASE WHEN v_ref IS NOT NULL THEN '?item_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('schedule', 'calendar_event', 'schedule_participant', 'schedule_approval') OR v_type IN ('calendar_schedule', 'calendar_invite', 'calendar_rsvp', 'schedule_approval') THEN
        RETURN '/admin/calendar' || CASE WHEN v_ref IS NOT NULL THEN '?event_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('leave_application', 'leave') OR v_type IN ('leave_request', 'leave_decision', 'leave_application') THEN
        RETURN '/admin/attendance?tab=2' || CASE WHEN v_ref IS NOT NULL THEN '&leave_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('document_approval', 'user_document', 'document') OR v_type = 'document_approval' THEN
        RETURN '/admin/documents' || CASE WHEN v_ref IS NOT NULL THEN '?doc_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('hr_document', 'hr_policy', 'hr_acknowledgement') OR v_cat = 'hr' OR v_type = 'hr_policy' THEN
        RETURN '/admin/hr/policies' || CASE WHEN v_ref IS NOT NULL THEN '?policy_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('recruitment', 'candidate', 'interview', 'onboarding') THEN
        RETURN '/admin/hr/recruitment' || CASE WHEN v_ref IS NOT NULL THEN '?id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('space_booking', 'booking') OR v_type = 'space_booking' THEN
        RETURN '/admin/space-booking' || CASE WHEN v_ref IS NOT NULL THEN '?booking_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('maintenance_request') THEN
        RETURN '/admin/maintenance' || CASE WHEN v_ref IS NOT NULL THEN '?request_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('hostel_leave_outing_request', 'hostel_outing', 'hostel_complaint', 'hostel_refund') THEN
        RETURN '/admin/hostel' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab ELSE CASE WHEN v_ref_type IN ('hostel_leave_outing_request', 'hostel_outing') THEN '?tab=outing' WHEN v_ref_type = 'hostel_refund' THEN '?tab=refunds' ELSE '' END END || CASE WHEN v_ref IS NOT NULL THEN CASE WHEN v_ref_type = 'hostel_refund' THEN '&refund_id=' || v_ref ELSE '&request_id=' || v_ref END ELSE '' END;
    ELSIF v_ref_type IN ('library_request', 'book_loan') THEN
        RETURN '/admin/library' || CASE WHEN v_ref IS NOT NULL THEN '?request_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('inventory_po', 'purchase_order') THEN
        RETURN '/admin/inventory' || CASE WHEN v_ref IS NOT NULL THEN '?po_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('visitor_appointment') THEN
        RETURN '/admin/visitors' || CASE WHEN v_ref IS NOT NULL THEN '?appointment_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('transport', 'route', 'trip', 'vehicle_live_alert') OR v_cat IN ('transport', 'trip_updates', 'delays', 'route_changes') THEN
        RETURN '/admin/vehicle-dashboard' || CASE WHEN v_ref IS NOT NULL THEN '?trip_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('notice', 'announcement', 'notice_approval') OR v_cat IN ('announcement', 'notice') OR v_type IN ('announcement', 'notice', 'notice_approval') THEN
        RETURN '/admin/notices' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('voucher', 'budget', 'salary_advance', 'finance_voucher') OR v_type IN ('voucher_approval', 'finance_voucher') THEN
        RETURN '/admin/finance?tab=' || COALESCE(v_tab, '4') || CASE WHEN v_ref IS NOT NULL THEN '&id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('student_fee_invoice', 'payment_intent', 'fee') OR v_cat IN ('payments', 'finance') OR v_type IN ('fee_pending', 'fee_overdue', 'payment_received', 'payment_verification') THEN
        RETURN '/admin/fees' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab ELSE '' END || CASE WHEN v_ref IS NOT NULL THEN (CASE WHEN v_tab IS NOT NULL THEN '&id=' ELSE '?id=' END) || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('exam', 'exam_result') THEN
        RETURN '/admin/results-assessment' || CASE WHEN v_ref IS NOT NULL THEN '?examId=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('xp_transaction', 'xp_goal', 'xp_goal_milestone') OR v_type IN ('xp_awarded', 'xp_transaction', 'xp_goal_milestone') THEN
        RETURN '/admin/leaderboard' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab WHEN v_ref_type = 'xp_goal_milestone' THEN '?tab=3' ELSE '?tab=approvals' END;
    ELSIF v_ref_type IN ('it_support_ticket', 'ticket') OR v_type IN ('ticket', 'support_ticket') THEN
        RETURN '/admin/tickets' || CASE WHEN v_ref IS NOT NULL THEN '?ticket_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('contact_query', 'website_enquiry') OR v_type IN ('contact_query', 'inquiry') THEN
        RETURN '/admin/parent-requests' || CASE WHEN v_ref IS NOT NULL THEN '?query_id=' || v_ref ELSE '' END;
    END IF;

    RETURN '/admin/alerts-notifications';
END;
$function$;

GRANT EXECUTE ON FUNCTION public.fn_resolve_notification_action_url(TEXT, UUID, TEXT, TEXT, TEXT, JSONB) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_resolve_approval_profile_id(UUID, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_finance_decide_voucher(UUID, UUID, TEXT, UUID, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_hr_decide_policy(UUID, UUID, TEXT, UUID, TEXT, TEXT, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_calendar_decide_schedule(UUID, TEXT, UUID, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_decide_document_approval(TEXT, UUID, UUID, TEXT, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_approve_reject_notice(UUID, UUID, UUID, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_xp_approve_milestone(UUID, UUID, UUID, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_xp_reject_milestone(UUID, UUID, UUID, UUID, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_inventory_decide_purchase_order(UUID, TEXT, TEXT, UUID, BOOLEAN, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_library_decide_request(UUID, UUID, BOOLEAN, UUID, TEXT) TO service_role;

COMMIT;
