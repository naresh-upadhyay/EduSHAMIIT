-- ============================================================================
-- Migration 115: Comprehensive Approval Workflows, Maker-Checker Governance,
--                Tenant Consent, Self-Approval Standardization & Student Hub
--                (EDUSHAMIIT DATABASE)
-- ============================================================================
BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Schema Extensions for Maker-Checker & Audit Governance (Idempotent)
-- ----------------------------------------------------------------------------
ALTER TABLE public.student_fee_concessions
    ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'APPROVED',
    ADD COLUMN IF NOT EXISTS requested_by UUID,
    ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS rejection_reason TEXT;

ALTER TABLE public.student_fee_refunds
    ADD COLUMN IF NOT EXISTS requested_by UUID,
    ADD COLUMN IF NOT EXISTS approved_by UUID,
    ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS rejection_reason TEXT;

ALTER TABLE public.hostel_concessions
    ADD COLUMN IF NOT EXISTS requested_by UUID,
    ADD COLUMN IF NOT EXISTS rejection_reason TEXT;

ALTER TABLE public.communication_message_queue
    ADD COLUMN IF NOT EXISTS approved_by UUID,
    ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS rejected_by UUID,
    ADD COLUMN IF NOT EXISTS rejected_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS rejection_reason TEXT;

ALTER TABLE public.recruitment_offers
    DROP CONSTRAINT IF EXISTS recruitment_offers_status_check;
ALTER TABLE public.recruitment_offers
    ADD CONSTRAINT recruitment_offers_status_check CHECK (
        status = ANY (ARRAY[
            'Draft'::text,
            'Pending Approval'::text,
            'Approved'::text,
            'Approval Rejected'::text,
            'Sent'::text,
            'Accepted'::text,
            'Rejected'::text,
            'Expired'::text,
            'Withdrawn'::text
        ])
    );

ALTER TABLE public.recruitment_offers
    ADD COLUMN IF NOT EXISTS approval_requested_by UUID,
    ADD COLUMN IF NOT EXISTS approval_requested_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS approved_by UUID,
    ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS approval_notes TEXT;

ALTER TABLE public.maintenance_requests
    ADD COLUMN IF NOT EXISTS approval_status TEXT NOT NULL DEFAULT 'NOT_REQUIRED',
    ADD COLUMN IF NOT EXISTS cost_approved_by UUID,
    ADD COLUMN IF NOT EXISTS cost_approved_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS cost_approval_notes TEXT;

ALTER TABLE public.safety_incidents
    ADD COLUMN IF NOT EXISTS override_signed_by UUID,
    ADD COLUMN IF NOT EXISTS override_signed_by_name TEXT,
    ADD COLUMN IF NOT EXISTS override_signed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS sign_off_notes TEXT;

-- ----------------------------------------------------------------------------
-- 2. Support Sessions: Helper SPs & Institute Tenant Admin Consent SP
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_get_support_approvers()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_ids JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(id::TEXT), '[]'::jsonb)
    INTO v_ids
    FROM (
        SELECT DISTINCT pu.id
        FROM public.platform_users pu
        LEFT JOIN public.platform_user_roles pur
               ON pur.platform_user_id = pu.id AND COALESCE(pur.is_active, TRUE) = TRUE
        LEFT JOIN public.platform_roles pr
               ON pr.id = pur.role_id AND COALESCE(pr.is_active, TRUE) = TRUE
        WHERE pu.deleted_at IS NULL
          AND LOWER(COALESCE(pu.status, 'active')) = 'active'
          AND (
              COALESCE(pu.is_platform_owner, FALSE) = TRUE
              OR COALESCE(pr.is_system_owner, FALSE) = TRUE
              OR UPPER(COALESCE(pr.code, '')) IN ('COMPANY_OWNER', 'PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'SUPER_ADMIN', 'PARTNER_OWNER', 'OWNER')
          )
        LIMIT 25
    ) q;
    RETURN v_ids;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_get_support_session_meta(p_session_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_row RECORD;
BEGIN
    SELECT id, platform_user_id, institute_id, status, requires_approval, reason
    INTO v_row
    FROM public.support_sessions
    WHERE id = p_session_id
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;
    RETURN jsonb_build_object(
        'found', TRUE,
        'id', v_row.id::TEXT,
        'requested_by', v_row.platform_user_id::TEXT,
        'institute_id', v_row.institute_id::TEXT,
        'status', v_row.status,
        'requires_approval', COALESCE(v_row.requires_approval, FALSE),
        'reason', v_row.reason
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_admin_decide_support_session(
    p_session_id UUID,
    p_institute_id UUID,
    p_actor_id UUID,
    p_decision TEXT,
    p_note TEXT DEFAULT NULL::text
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_sess RECORD;
    v_actor RECORD;
    v_dec TEXT := LOWER(TRIM(COALESCE(p_decision, '')));
    v_clean_note TEXT := NULLIF(TRIM(COALESCE(p_note, '')), '');
BEGIN
    SELECT * INTO v_sess
    FROM public.support_sessions
    WHERE id = p_session_id AND institute_id = p_institute_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Support session not found for this institute');
    END IF;
    IF v_sess.status <> 'pending_approval' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Support session is not awaiting approval');
    END IF;
    IF v_sess.platform_user_id = p_actor_id THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Requester cannot self-approve support access');
    END IF;

    SELECT id, email, full_name, role
    INTO v_actor
    FROM public.profiles
    WHERE id = p_actor_id
      AND (institute_id = p_institute_id OR institute_id IS NULL)
      AND LOWER(COALESCE(role, '')) NOT IN ('student', 'parent')
    LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Authorized institute approver profile not found');
    END IF;

    IF v_dec IN ('approve', 'approved') THEN
        v_dec := 'approve';
        UPDATE public.support_sessions
        SET status = 'active',
            started_at = NOW(),
            expires_at = NOW() + make_interval(mins => v_sess.duration_minutes),
            updated_at = NOW()
        WHERE id = p_session_id;

        UPDATE public.support_access_approvals
        SET status = 'approved',
            approved_by = p_actor_id,
            decision_note = COALESCE(v_clean_note, 'Approved by Institute Admin'),
            decided_at = NOW()
        WHERE session_id = p_session_id;
    ELSIF v_dec IN ('reject', 'rejected') THEN
        IF v_clean_note IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is mandatory');
        END IF;
        v_dec := 'reject';
        UPDATE public.support_sessions
        SET status = 'rejected',
            ended_at = NOW(),
            ended_by = p_actor_id,
            revoke_reason = v_clean_note,
            updated_at = NOW()
        WHERE id = p_session_id;

        UPDATE public.support_access_approvals
        SET status = 'rejected',
            approved_by = p_actor_id,
            decision_note = v_clean_note,
            decided_at = NOW()
        WHERE session_id = p_session_id;
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Decision must be approve or reject');
    END IF;

    IF v_sess.platform_user_id IS NOT NULL THEN
        PERFORM public.fn_emit_notification(
            p_institute_id,
            v_sess.platform_user_id,
            'Support Access ' || CASE WHEN v_dec = 'approve' THEN 'Approved' ELSE 'Rejected' END,
            COALESCE(v_clean_note, 'Institute Admin ' || v_dec || 'd your support session (' || v_sess.session_code || ').'),
            'support_access_approval',
            'Support',
            'high',
            p_session_id,
            'support_session',
            '/platform/support-sessions/' || p_session_id::TEXT,
            'platform',
            p_actor_id,
            v_actor.full_name
        );
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'decision', v_dec,
        'session_id', p_session_id::TEXT,
        'requested_by', v_sess.platform_user_id::TEXT
    );
END;
$function$;

-- ----------------------------------------------------------------------------
-- 3. Upgrade fn_resolve_notification_action_url across ALL 4 Portals
-- ----------------------------------------------------------------------------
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
        ELSIF v_ref_type IN ('institute', 'partner', 'institute_onboarding') THEN
            RETURN '/platform/institutes' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_announcement', 'announcement', 'notice', 'notice_approval') OR v_cat = 'announcement' OR v_type = 'notice_approval' THEN
            RETURN '/platform/announcements' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
        END IF;
        RETURN '/platform/notifications';
    END IF;

    IF v_scope IN ('student', 'parent') THEN
        IF v_ref_type IN ('hostel_leave_outing_request', 'hostel_outing', 'hostel_refund') THEN
            RETURN '/student/hostel' || CASE WHEN v_ref IS NOT NULL THEN '?request_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('transport', 'route', 'trip', 'stop', 'vehicle_live_alert', 'transport_change_request') OR v_cat IN ('transport', 'trip_updates', 'delays', 'route_changes', 'emergency') OR v_type IN ('transport', 'trip_updates', 'bus_stoppage') THEN
            RETURN '/student/transport' || CASE WHEN v_ref IS NOT NULL THEN '?trip_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('student_fee_invoice', 'payment_intent', 'fee', 'fee_concession', 'fee_refund') OR v_cat IN ('payments', 'fee') OR v_type IN ('fee_pending', 'fee_overdue', 'payment_received', 'fee_refund') THEN
            RETURN '/student/fees' || CASE WHEN v_ref IS NOT NULL THEN '?invoice_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('group_message', 'direct_message', 'message') OR v_type IN ('message', 'direct_message', 'group_message') THEN
            RETURN '/student/messaging' || CASE WHEN v_ref IS NOT NULL THEN '?chat_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('work_item', 'homework', 'assignment') OR v_type IN ('work_assigned', 'homework') THEN
            RETURN '/student/work' || CASE WHEN v_ref IS NOT NULL THEN '?item_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('revaluation_request', 'exam_result', 'exam') OR v_type IN ('exam', 'exam_result', 'result_published') THEN
            RETURN CASE WHEN v_ref_type = 'revaluation_request' THEN '/student/results?tab=4' WHEN v_ref IS NOT NULL THEN '/student/exams/result/' || v_ref ELSE '/student/results' END;
        ELSIF v_ref_type IN ('leave_application') OR v_type IN ('leave_decision') THEN
            RETURN '/student/leave-application' || CASE WHEN v_ref IS NOT NULL THEN '?id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('attendance_correction') THEN
            RETURN '/student/attendance';
        ELSIF v_ref_type IN ('library_request', 'book_loan') THEN
            RETURN '/student/library';
        ELSIF v_ref_type IN ('xp_reward_redemption', 'xp_appeal', 'xp_transaction') THEN
            RETURN '/student/achievements';
        ELSIF v_ref_type IN ('notice', 'announcement') OR v_cat IN ('announcement', 'notice') THEN
            RETURN '/student/notices' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('schedule', 'calendar_event') OR v_type IN ('calendar_schedule', 'calendar_invite') THEN
            RETURN '/student/calendar' || CASE WHEN v_ref IS NOT NULL THEN '?event_id=' || v_ref ELSE '' END;
        END IF;
        RETURN '/student/alerts-notifications';
    END IF;

    IF v_ref_type IN ('support_session', 'support_access_approval') THEN
        RETURN '/admin/approvals';
    ELSIF v_ref_type IN ('group_message', 'direct_message', 'message') OR v_type IN ('message', 'direct_message', 'group_message') THEN
        RETURN '/admin/messaging' || CASE WHEN v_ref IS NOT NULL THEN '?chat_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('live_chat', 'live_chat_conversation') OR v_type = 'live_chat' THEN
        RETURN '/admin/live-chat' || CASE WHEN v_ref IS NOT NULL THEN '?conv_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('work_item', 'work_item_comment', 'work_approval', 'work_review', 'homework') OR v_type IN ('work_assigned', 'work_updated', 'work_comment', 'work_approval', 'work_review', 'homework') THEN
        RETURN '/admin/work' || CASE WHEN v_ref IS NOT NULL THEN '?item_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('schedule', 'calendar_event', 'schedule_participant', 'schedule_approval') OR v_type IN ('calendar_schedule', 'calendar_invite', 'calendar_rsvp', 'schedule_approval') THEN
        RETURN '/admin/calendar' || CASE WHEN v_ref IS NOT NULL THEN '?event_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('driver_leave') THEN
        RETURN '/admin/driver-management?tab=5' || CASE WHEN v_ref IS NOT NULL THEN '&leave_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('leave_application', 'leave', 'permission_request') OR v_type IN ('leave_request', 'leave_decision', 'leave_application') THEN
        RETURN '/admin/attendance?tab=2' || CASE WHEN v_ref IS NOT NULL THEN '&leave_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('attendance_correction') THEN
        RETURN '/admin/attendance?tab=3' || CASE WHEN v_ref IS NOT NULL THEN '&request_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('document_approval', 'user_document', 'document') OR v_type = 'document_approval' THEN
        RETURN '/admin/documents' || CASE WHEN v_ref IS NOT NULL THEN '?doc_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('recruitment', 'candidate', 'interview', 'onboarding', 'onboarding_document', 'recruitment_offer') THEN
        RETURN CASE WHEN v_ref_type IN ('onboarding', 'onboarding_document') THEN '/admin/hr/onboarding' ELSE '/admin/hr/recruitment' END || CASE WHEN v_ref IS NOT NULL THEN '?id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('salary_advance', 'staff_salary_advance') THEN
        RETURN '/admin/staff-salary' || CASE WHEN v_ref IS NOT NULL THEN '?tab=1&id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('hr_document', 'hr_policy', 'hr_acknowledgement') OR v_type = 'hr_policy' OR (v_cat = 'hr' AND v_ref_type NOT IN ('recruitment', 'candidate', 'interview', 'onboarding', 'onboarding_document', 'recruitment_offer', 'salary_advance', 'staff_salary_advance', 'leave_application', 'leave', 'permission_request', 'attendance_correction', 'driver_leave')) THEN
        RETURN '/admin/hr/policies' || CASE WHEN v_ref IS NOT NULL THEN '?policy_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('space_booking', 'booking') OR v_type = 'space_booking' THEN
        RETURN '/admin/space-booking' || CASE WHEN v_ref IS NOT NULL THEN '?booking_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('maintenance_request', 'maintenance_cost') THEN
        RETURN '/admin/maintenance' || CASE WHEN v_ref IS NOT NULL THEN '?request_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('hostel_leave_outing_request', 'hostel_outing', 'hostel_complaint', 'hostel_refund', 'hostel_staff_leave', 'hostel_concession') THEN
        RETURN '/admin/hostel' || CASE
            WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab
            WHEN v_ref_type IN ('hostel_leave_outing_request', 'hostel_outing') THEN '?tab=outing'
            WHEN v_ref_type = 'hostel_refund' THEN '?tab=refunds'
            ELSE ''
        END || CASE WHEN v_ref IS NOT NULL THEN CASE WHEN v_ref_type = 'hostel_refund' THEN '&refund_id=' || v_ref ELSE '&request_id=' || v_ref END ELSE '' END;
    ELSIF v_ref_type IN ('library_request', 'book_loan') THEN
        RETURN '/admin/library' || CASE WHEN v_ref IS NOT NULL THEN '?request_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('inventory_po', 'purchase_order') THEN
        RETURN '/admin/inventory' || CASE WHEN v_ref IS NOT NULL THEN '?po_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('visitor_appointment') THEN
        RETURN '/admin/visitors' || CASE WHEN v_ref IS NOT NULL THEN '?appointment_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('transport_change_request') THEN
        RETURN '/admin/route-management?tab=4' || CASE WHEN v_ref IS NOT NULL THEN '&request_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('transport', 'route', 'trip', 'vehicle_live_alert') OR v_cat IN ('transport', 'trip_updates', 'delays', 'route_changes') THEN
        RETURN '/admin/vehicle-dashboard' || CASE WHEN v_ref IS NOT NULL THEN '?trip_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('notice', 'announcement', 'notice_approval', 'message_queue', 'message_queue_approval') OR v_cat IN ('announcement', 'notice') OR v_type IN ('announcement', 'notice', 'notice_approval') THEN
        RETURN '/admin/notices' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('salary_advance', 'staff_salary_advance') THEN
        RETURN '/admin/staff-salary' || CASE WHEN v_ref IS NOT NULL THEN '?tab=1&id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('voucher', 'budget', 'finance_voucher') OR v_type IN ('voucher_approval', 'finance_voucher') THEN
        RETURN '/admin/finance?tab=' || COALESCE(v_tab, '4') || CASE WHEN v_ref IS NOT NULL THEN '&id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('student_fee_invoice', 'payment_intent', 'fee', 'fee_concession', 'fee_refund') OR v_cat IN ('payments', 'finance') OR v_type IN ('fee_pending', 'fee_overdue', 'payment_received', 'payment_verification', 'fee_refund') THEN
        RETURN '/admin/fees' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab ELSE '' END || CASE WHEN v_ref IS NOT NULL THEN (CASE WHEN v_tab IS NOT NULL THEN '&id=' ELSE '?id=' END) || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('exam', 'exam_result', 'marks_moderation', 'revaluation_request', 'publication_batch', 'report_template_approval') THEN
        RETURN '/admin/results-assessment' || CASE WHEN v_ref IS NOT NULL THEN '?examId=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('question_bank', 'question_issue') THEN
        RETURN '/admin/exams/question-bank';
    ELSIF v_ref_type IN ('xp_transaction', 'xp_goal', 'xp_goal_milestone', 'xp_reward_redemption', 'xp_appeal') OR v_type IN ('xp_awarded', 'xp_transaction', 'xp_goal_milestone') THEN
        RETURN '/admin/leaderboard-xp' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab WHEN v_ref_type = 'xp_goal_milestone' THEN '?tab=3' WHEN v_ref_type = 'xp_reward_redemption' THEN '?tab=6' ELSE '?tab=approvals' END;
    ELSIF v_ref_type IN ('it_support_ticket', 'ticket') OR v_type IN ('ticket', 'support_ticket') THEN
        RETURN '/admin/tickets' || CASE WHEN v_ref IS NOT NULL THEN '?ticket_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('contact_query', 'website_enquiry') OR v_type IN ('contact_query', 'inquiry') THEN
        RETURN '/admin/parent-requests' || CASE WHEN v_ref IS NOT NULL THEN '?query_id=' || v_ref ELSE '' END;
    END IF;

    RETURN '/admin/alerts-notifications';
END;
$function$;

-- ----------------------------------------------------------------------------
-- 4. Upgrade Unified Approvals Inbox across Platform (Partner) & Institute Admin
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_get_pending_approvals_inbox(
    p_actor_id UUID,
    p_institute_id UUID DEFAULT NULL,
    p_scope TEXT DEFAULT 'admin'
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_items JSONB := '[]'::jsonb;
    v_scope TEXT := LOWER(TRIM(COALESCE(p_scope, 'admin')));
    v_partner_filter UUID := CASE WHEN v_scope = 'platform' THEN p_institute_id ELSE NULL END;
BEGIN
    SELECT COALESCE(jsonb_agg(item ORDER BY created_at DESC NULLS LAST), '[]'::jsonb)
    INTO v_items
    FROM (
        -- A. Support Sessions (BOTH Platform & Institute Admin Consent)
        SELECT jsonb_build_object(
            'id', s.id::TEXT,
            'domain', 'support_session',
            'domain_label', CASE WHEN v_scope = 'platform' THEN 'Support Access' ELSE 'Support Consent' END,
            'title', 'Support Access (' || s.session_code || '): ' || COALESCE(i.name, 'Institute'),
            'subtitle', COALESCE(s.reason, 'Sensitive support access request'),
            'requester_name', COALESCE(pu.full_name, pu.email, 'Support Engineer'),
            'priority', 'high',
            'status', s.status,
            'institute_id', s.institute_id::TEXT,
            'created_at', s.created_at,
            'action_url', CASE WHEN v_scope = 'platform' THEN '/platform/support-sessions/' || s.id::TEXT ELSE '/admin/approvals' END
        ) AS item, s.created_at
        FROM public.support_sessions s
        LEFT JOIN public.institutes i ON i.id = s.institute_id
        LEFT JOIN public.platform_users pu ON pu.id = s.platform_user_id
        WHERE s.status = 'pending_approval'
          AND (
              (v_scope = 'platform' AND (v_partner_filter IS NULL OR i.partner_id = v_partner_filter))
              OR (v_scope <> 'platform' AND COALESCE(s.requires_approval, TRUE) = TRUE AND p_institute_id IS NOT NULL AND s.institute_id = p_institute_id)
          )

        UNION ALL
        -- B. Institute Onboarding Approvals (Platform / Partner Console)
        SELECT jsonb_build_object(
            'id', inst.id::TEXT,
            'domain', 'institute_onboarding',
            'domain_label', 'Institute Onboarding',
            'title', 'Activate Institute: ' || inst.name,
            'subtitle', COALESCE(inst.institute_code || ' • ', '') || COALESCE(inst.institute_email, inst.owner_email, 'Awaiting verification'),
            'requester_name', COALESCE(inst.owner_name, inst.owner_email, 'Institute Owner'),
            'priority', 'high',
            'status', inst.subscription_status,
            'institute_id', inst.id::TEXT,
            'created_at', inst.created_at,
            'action_url', '/platform/institutes/' || inst.id::TEXT
        ) AS item, inst.created_at
        FROM public.institutes inst
        WHERE inst.deleted_at IS NULL
          AND LOWER(COALESCE(inst.subscription_status, '')) = 'new'
          AND v_scope = 'platform'
          AND (v_partner_filter IS NULL OR inst.partner_id = v_partner_filter)

        UNION ALL
        -- C. Module Requests (Platform / Partner Console -> Tab 3)
        SELECT jsonb_build_object(
            'id', mr.id::TEXT,
            'domain', 'module_request',
            'domain_label', 'Module Request',
            'title', 'Enable Module: ' || COALESCE(m.name, mr.module_id),
            'subtitle', COALESCE(i.name, '') || COALESCE(' — ' || NULLIF(mr.reason, ''), ''),
            'requester_name', COALESCE(mr.requested_by_name, 'Requester'),
            'priority', LOWER(COALESCE(mr.priority, 'medium')),
            'status', mr.status,
            'institute_id', mr.institute_id::TEXT,
            'created_at', mr.created_at,
            'action_url', '/platform/modules?tab=3&request_id=' || mr.id::TEXT
        ) AS item, mr.created_at
        FROM public.module_requests mr
        LEFT JOIN public.modules m ON m.id = mr.module_id
        LEFT JOIN public.institutes i ON i.id = mr.institute_id
        WHERE LOWER(COALESCE(mr.status, '')) = 'pending'
          AND v_scope = 'platform'
          AND (v_partner_filter IS NULL OR i.partner_id = v_partner_filter)

        UNION ALL
        -- D. DPDP Deletion Requests (Platform / Partner Console)
        SELECT jsonb_build_object(
            'id', dr.id::TEXT,
            'domain', 'dpdp_deletion',
            'domain_label', 'DPDP Erasure',
            'title', 'Data Deletion (' || dr.request_code || '): ' || dr.target_scope,
            'subtitle', COALESCE(dr.target_email, '') || ' — ' || dr.reason,
            'requester_name', dr.requester_name,
            'priority', 'high',
            'status', dr.status,
            'institute_id', dr.institute_id::TEXT,
            'created_at', dr.created_at,
            'action_url', '/platform/data-management/deletions?request_id=' || dr.id::TEXT
        ) AS item, dr.created_at
        FROM public.data_deletion_requests dr
        LEFT JOIN public.institutes i ON i.id = dr.institute_id
        WHERE dr.status IN ('pending_review', 'dependency_checked')
          AND v_scope = 'platform'
          AND (v_partner_filter IS NULL OR i.partner_id = v_partner_filter)

        UNION ALL
        -- E. Platform Work Reviews (Partner Console)
        SELECT jsonb_build_object(
            'id', w.id::TEXT,
            'domain', 'work_review',
            'domain_label', 'Work Review',
            'title', COALESCE(w.item_code || ' ', '') || w.title,
            'subtitle', 'Awaiting reviewer sign-off',
            'requester_name', COALESCE(pu.full_name, pu2.full_name, 'Assignee'),
            'priority', LOWER(COALESCE(w.priority, 'medium')),
            'status', w.status,
            'institute_id', w.target_institute_id::TEXT,
            'created_at', w.updated_at,
            'action_url', '/platform/work/board?item_id=' || w.id::TEXT,
            'metadata', jsonb_build_object('work_scope', 'platform')
        ) AS item, w.updated_at AS created_at
        FROM public.platform_work_items w
        LEFT JOIN public.platform_users pu ON pu.id = w.assignee_id
        LEFT JOIN public.platform_users pu2 ON pu2.id = w.reporter_id
        WHERE w.deleted_at IS NULL
          AND LOWER(COALESCE(w.status, '')) = 'in_review'
          AND v_scope = 'platform'
          AND (v_partner_filter IS NULL OR w.partner_id = v_partner_filter)

        UNION ALL
        -- F. Leave Applications & Driver Leaves (Admin distinguishes Driver Leave cleanly)
        SELECT jsonb_build_object(
            'id', la.id::TEXT,
            'domain', CASE WHEN drv.id IS NOT NULL THEN 'driver_leave' ELSE 'leave_application' END,
            'domain_label', CASE WHEN drv.id IS NOT NULL THEN 'Driver Leave' ELSE 'Leave Approval' END,
            'title', CASE WHEN drv.id IS NOT NULL THEN 'Driver Leave (' || COALESCE(drv.driver_code, 'DRV') || '): ' || la.leave_type ELSE 'Leave (' || COALESCE(la.request_code, 'LV') || '): ' || la.leave_type END,
            'subtitle', la.start_date::TEXT || ' to ' || la.end_date::TEXT || ' (' || COALESCE(la.billable_days, la.duration_days, 1) || 'd)',
            'requester_name', COALESCE(pr.full_name, 'Applicant'),
            'priority', CASE WHEN drv.id IS NOT NULL THEN 'high' ELSE 'normal' END,
            'status', la.status,
            'institute_id', la.institute_id::TEXT,
            'created_at', la.created_at,
            'action_url', CASE
                WHEN v_scope = 'platform' THEN '/platform/institutes/' || la.institute_id::TEXT
                WHEN drv.id IS NOT NULL THEN '/admin/driver-management?tab=5&leave_id=' || la.id::TEXT
                ELSE '/admin/attendance?tab=2&leave_id=' || la.id::TEXT
            END
        ) AS item, la.created_at
        FROM public.leave_applications la
        LEFT JOIN public.profiles pr ON pr.id = la.applicant_id
        LEFT JOIN public.drivers drv ON drv.profile_id = la.applicant_id AND drv.institute_id = la.institute_id
        LEFT JOIN public.institutes i ON i.id = la.institute_id
        WHERE LOWER(COALESCE(la.status, '')) = 'pending'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR la.institute_id = p_institute_id)

        UNION ALL
        -- G. Short Permission Requests
        SELECT jsonb_build_object(
            'id', pm.id::TEXT,
            'domain', 'permission_request',
            'domain_label', 'Short Permission',
            'title', 'Permission (' || COALESCE(pm.request_code, 'PRM') || '): ' || pm.permission_type,
            'subtitle', pm.permission_date::TEXT || ' • ' || pm.start_time::TEXT || ' - ' || pm.end_time::TEXT,
            'requester_name', COALESCE(pr.full_name, 'Staff'),
            'priority', 'normal',
            'status', pm.status,
            'institute_id', pm.institute_id::TEXT,
            'created_at', pm.created_at,
            'action_url', '/admin/attendance?tab=2&request_id=' || pm.id::TEXT
        ) AS item, pm.created_at
        FROM public.permission_requests pm
        LEFT JOIN public.profiles pr ON pr.id = pm.applicant_id
        WHERE UPPER(COALESCE(pm.status, '')) = 'PENDING'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR pm.institute_id = p_institute_id)

        UNION ALL
        -- H. Attendance Correction Requests
        SELECT jsonb_build_object(
            'id', ac.id::TEXT,
            'domain', 'attendance_correction',
            'domain_label', 'Attendance Correction',
            'title', 'Correction (' || COALESCE(ac.request_code, 'COR') || '): ' || COALESCE(ac.requested_status, 'PRESENT'),
            'subtitle', ac.attendance_date::TEXT || ' • ' || COALESCE(NULLIF(ac.reason, ''), 'Regularization'),
            'requester_name', COALESCE(pr.full_name, 'Student'),
            'priority', 'normal',
            'status', ac.status,
            'institute_id', ac.institute_id::TEXT,
            'created_at', ac.created_at,
            'action_url', '/admin/attendance?tab=3&request_id=' || ac.id::TEXT
        ) AS item, ac.created_at
        FROM public.attendance_correction_requests ac
        LEFT JOIN public.profiles pr ON pr.id = ac.student_id
        WHERE UPPER(COALESCE(ac.status, '')) = 'PENDING'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR ac.institute_id = p_institute_id)

        UNION ALL
        -- I. Notice Approvals
        SELECT jsonb_build_object(
            'id', n.id::TEXT,
            'domain', 'notice_approval',
            'domain_label', 'Notice Approval',
            'title', n.title,
            'subtitle', 'Category: ' || COALESCE(n.category, 'General'),
            'requester_name', COALESCE(n.author_name, 'Author'),
            'priority', LOWER(COALESCE(n.priority, 'normal')),
            'status', n.status,
            'institute_id', n.institute_id::TEXT,
            'created_at', n.created_at,
            'action_url', CASE WHEN v_scope = 'platform' THEN '/platform/announcements?notice_id=' || n.id::TEXT ELSE '/admin/notices?notice_id=' || n.id::TEXT END
        ) AS item, n.created_at
        FROM public.notices n
        LEFT JOIN public.institutes i ON i.id = n.institute_id
        WHERE n.deleted_at IS NULL
          AND LOWER(COALESCE(n.status, '')) IN ('pending_approval', 'pending approval', 'pending')
          AND (
              (v_scope <> 'platform' AND (p_institute_id IS NULL OR n.institute_id = p_institute_id))
              OR (v_scope = 'platform' AND (v_partner_filter IS NULL OR i.partner_id = v_partner_filter))
          )

        UNION ALL
        -- J. Communication Message Queue Awaiting Approval
        SELECT jsonb_build_object(
            'id', mq.id::TEXT,
            'domain', 'message_queue_approval',
            'domain_label', 'Broadcast Approval',
            'title', COALESCE(mq.queue_code || ': ', '') || mq.message_title,
            'subtitle', UPPER(mq.channel) || ' • To: ' || mq.recipient_name,
            'requester_name', COALESCE(mq.sender_identity, 'Messaging Desk'),
            'priority', LOWER(COALESCE(mq.priority, 'normal')),
            'status', mq.status,
            'institute_id', mq.institute_id::TEXT,
            'created_at', mq.created_at,
            'action_url', '/admin/notices?tab=queue&queue_id=' || mq.id::TEXT
        ) AS item, mq.created_at
        FROM public.communication_message_queue mq
        WHERE UPPER(COALESCE(mq.status, '')) = 'AWAITING_APPROVAL'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR mq.institute_id = p_institute_id)

        UNION ALL
        -- K. Finance Vouchers, Salary Advances, Fee Concessions & Fee Refunds
        SELECT jsonb_build_object(
            'id', f.id::TEXT,
            'domain', 'finance_voucher',
            'domain_label', 'Voucher Approval',
            'title', f.entry_type || ' Voucher: ' || f.title,
            'subtitle', COALESCE(NULLIF(f.reference_no, '') || ' • ', '') || 'INR ' || f.amount::TEXT,
            'requester_name', COALESCE(pr.full_name, 'Finance Staff'),
            'priority', CASE WHEN f.amount >= 50000 THEN 'high' ELSE 'normal' END,
            'status', f.status,
            'institute_id', f.institute_id::TEXT,
            'created_at', f.created_at,
            'action_url', '/admin/finance?tab=4&id=' || f.id::TEXT
        ) AS item, f.created_at
        FROM public.finance_manual_entries f
        LEFT JOIN public.profiles pr ON pr.id = f.created_by
        WHERE LOWER(COALESCE(f.status, '')) = 'pending'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR f.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', sa.id::TEXT,
            'domain', 'salary_advance',
            'domain_label', 'Salary Advance',
            'title', 'Salary Advance: INR ' || sa.amount::TEXT || ' (' || sa.purpose_type || ')',
            'subtitle', COALESCE(NULLIF(sa.reason, ''), sa.repayment_months::TEXT || ' monthly installments'),
            'requester_name', COALESCE(pr.full_name, 'Staff'),
            'priority', CASE WHEN sa.amount >= 50000 THEN 'high' ELSE 'normal' END,
            'status', sa.status,
            'institute_id', sa.institute_id::TEXT,
            'created_at', sa.created_at,
            'action_url', '/admin/staff-salary?tab=1&id=' || sa.id::TEXT
        ) AS item, sa.created_at
        FROM public.staff_salary_advances sa
        LEFT JOIN public.profiles pr ON pr.id = sa.staff_id
        WHERE LOWER(COALESCE(sa.status, '')) = 'pending'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR sa.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', sfc.id::TEXT,
            'domain', 'fee_concession',
            'domain_label', 'Fee Concession',
            'title', 'Fee Waiver (' || sfc.concession_type || '): INR ' || sfc.amount::TEXT,
            'subtitle', COALESCE(sfc.reason, 'Student concession request'),
            'requester_name', COALESCE(pr.full_name, 'Student'),
            'priority', CASE WHEN sfc.amount >= 25000 THEN 'high' ELSE 'normal' END,
            'status', sfc.status,
            'institute_id', sfc.institute_id::TEXT,
            'created_at', sfc.created_at,
            'action_url', '/admin/fees?id=' || sfc.student_id::TEXT
        ) AS item, sfc.created_at
        FROM public.student_fee_concessions sfc
        LEFT JOIN public.profiles pr ON pr.id = sfc.student_id
        WHERE UPPER(COALESCE(sfc.status, 'APPROVED')) = 'PENDING'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR sfc.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', sfr.id::TEXT,
            'domain', 'fee_refund',
            'domain_label', 'Fee Refund',
            'title', COALESCE(sfr.refund_number || ': ', '') || 'INR ' || sfr.amount::TEXT,
            'subtitle', COALESCE(sfr.reason, sfr.refund_mode),
            'requester_name', COALESCE(pr.full_name, 'Student'),
            'priority', 'high',
            'status', sfr.status,
            'institute_id', sfr.institute_id::TEXT,
            'created_at', sfr.created_at,
            'action_url', '/admin/fees?tab=refunds&id=' || sfr.student_id::TEXT
        ) AS item, sfr.created_at
        FROM public.student_fee_refunds sfr
        LEFT JOIN public.profiles pr ON pr.id = sfr.student_id
        WHERE UPPER(COALESCE(sfr.status, '')) IN ('PENDING', 'PENDING_APPROVAL')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR sfr.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', hc.id::TEXT,
            'domain', 'hostel_concession',
            'domain_label', 'Hostel Concession',
            'title', 'Hostel Concession: INR ' || hc.concession_amount::TEXT,
            'subtitle', COALESCE(hc.reason, 'Hostel fee waiver request'),
            'requester_name', COALESCE(pr.full_name, 'Student'),
            'priority', 'normal',
            'status', hc.status,
            'institute_id', hc.institute_id::TEXT,
            'created_at', hc.created_at,
            'action_url', '/admin/hostel?tab=fees'
        ) AS item, hc.created_at
        FROM public.hostel_concessions hc
        LEFT JOIN public.profiles pr ON pr.id = hc.student_id
        WHERE UPPER(COALESCE(hc.status, 'APPROVED')) = 'PENDING'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR hc.institute_id = p_institute_id)

        UNION ALL
        -- L. HR Policies, Onboarding Docs & Recruitment Offers
        SELECT jsonb_build_object(
            'id', hp.id::TEXT,
            'domain', 'hr_policy',
            'domain_label', 'HR Policy',
            'title', 'Policy (' || COALESCE(hp.policy_code, 'POL') || '): ' || hp.title,
            'subtitle', COALESCE(hp.category_name, 'General') || ' • v' || COALESCE(hp.current_version, '1.0'),
            'requester_name', COALESCE(hp.policy_owner_name, pr.full_name, 'HR Team'),
            'priority', 'normal',
            'status', hp.status,
            'institute_id', hp.institute_id::TEXT,
            'created_at', COALESCE(hp.updated_at, hp.created_at),
            'action_url', '/admin/hr/policies?policy_id=' || hp.id::TEXT
        ) AS item, COALESCE(hp.updated_at, hp.created_at) AS created_at
        FROM public.hr_policies hp
        LEFT JOIN public.profiles pr ON pr.id = hp.created_by
        WHERE COALESCE(hp.is_deleted, FALSE) = FALSE
          AND hp.deleted_at IS NULL
          AND UPPER(COALESCE(hp.status, '')) = 'PENDING_REVIEW'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR hp.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', od.id::TEXT,
            'domain', 'onboarding_document',
            'domain_label', 'Onboarding Doc',
            'title', 'Verify Doc: ' || od.document_name,
            'subtitle', COALESCE(eo.onboarding_code, 'Onboarding') || ' • ' || COALESCE(eo.designation, 'Staff'),
            'requester_name', COALESCE(pr.full_name, 'Candidate'),
            'priority', CASE WHEN COALESCE(od.is_mandatory, TRUE) THEN 'high' ELSE 'normal' END,
            'status', od.status,
            'institute_id', od.institute_id::TEXT,
            'created_at', COALESCE(od.uploaded_at, od.created_at),
            'action_url', '/admin/hr/onboarding?doc_id=' || od.id::TEXT
        ) AS item, COALESCE(od.uploaded_at, od.created_at) AS created_at
        FROM public.onboarding_documents od
        JOIN public.employee_onboarding eo ON eo.id = od.onboarding_id
        LEFT JOIN public.profiles pr ON pr.id = eo.employee_profile_id
        WHERE COALESCE(eo.is_deleted, FALSE) = FALSE
          AND od.status IN ('Uploaded', 'Under Review')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR od.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', ro.id::TEXT,
            'domain', 'recruitment_offer',
            'domain_label', 'Offer Approval',
            'title', 'Job Offer: INR ' || ro.salary::TEXT || ' / ' || COALESCE(ro.employment_type, 'Full-time'),
            'subtitle', 'Joining: ' || ro.joining_date::TEXT,
            'requester_name', COALESCE(pr.full_name, 'HR Recruiter'),
            'priority', 'high',
            'status', ro.status,
            'institute_id', ro.institute_id::TEXT,
            'created_at', COALESCE(ro.approval_requested_at, ro.created_at),
            'action_url', '/admin/hr/recruitment?id=' || ro.application_id::TEXT
        ) AS item, COALESCE(ro.approval_requested_at, ro.created_at) AS created_at
        FROM public.recruitment_offers ro
        LEFT JOIN public.profiles pr ON pr.id = COALESCE(ro.approval_requested_by, ro.created_by)
        WHERE ro.status = 'Pending Approval'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR ro.institute_id = p_institute_id)

        UNION ALL
        -- M. Institute Work Reviews, Document Approvals, Space Bookings, Maintenance & Schedules
        SELECT jsonb_build_object(
            'id', wi.id::TEXT,
            'domain', 'work_review',
            'domain_label', 'Work Review',
            'title', COALESCE(wi.item_number || ' ', '') || wi.title,
            'subtitle', 'Awaiting reviewer sign-off',
            'requester_name', COALESCE(pr.full_name, 'Team Member'),
            'priority', LOWER(COALESCE(wi.priority, 'medium')),
            'status', wi.status,
            'institute_id', wi.institute_id::TEXT,
            'created_at', wi.updated_at,
            'action_url', '/admin/work?item_id=' || wi.id::TEXT,
            'metadata', jsonb_build_object('work_scope', 'institute')
        ) AS item, wi.updated_at AS created_at
        FROM public.work_items wi
        LEFT JOIN public.profiles pr ON pr.id = wi.created_by
        WHERE wi.deleted_at IS NULL
          AND COALESCE(wi.is_archived, FALSE) = FALSE
          AND UPPER(COALESCE(wi.status, '')) = 'IN_REVIEW'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR wi.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', d.id::TEXT,
            'domain', 'document_approval',
            'domain_label', 'Document Approval',
            'title', 'Document: ' || d.title,
            'subtitle', COALESCE(NULLIF(da.comments, ''), COALESCE(d.category, 'Document') || ' • Awaiting approval'),
            'requester_name', COALESCE(pr.full_name, 'Document Owner'),
            'priority', 'normal',
            'status', da.status,
            'institute_id', d.institute_id::TEXT,
            'created_at', da.submitted_at,
            'action_url', '/admin/documents?doc_id=' || d.id::TEXT,
            'metadata', jsonb_build_object('approval_id', da.id::TEXT, 'document_id', d.id::TEXT)
        ) AS item, da.submitted_at AS created_at
        FROM public.document_approvals da
        JOIN public.user_documents d ON d.id = da.document_id
        LEFT JOIN public.profiles pr ON pr.id = da.requester_id
        WHERE COALESCE(d.is_deleted, FALSE) = FALSE
          AND d.deleted_at IS NULL
          AND LOWER(COALESCE(da.status, '')) IN ('pending', 'in review')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR d.institute_id = p_institute_id::TEXT)

        UNION ALL
        SELECT jsonb_build_object(
            'id', sb.id::TEXT,
            'domain', 'space_booking',
            'domain_label', 'Space Booking',
            'title', COALESCE(sb.booking_ref || ': ', '') || sb.title,
            'subtitle', COALESCE(sb.booking_date::TEXT, '') || COALESCE(' • ' || NULLIF(sb.purpose, ''), ''),
            'requester_name', COALESCE(sb.organizer_name, 'Requester'),
            'priority', LOWER(COALESCE(sb.priority, 'normal')),
            'status', sb.status,
            'institute_id', sb.institute_id::TEXT,
            'created_at', sb.created_at,
            'action_url', '/admin/space-booking?booking_id=' || sb.id::TEXT
        ) AS item, sb.created_at
        FROM public.space_bookings sb
        WHERE sb.deleted_at IS NULL
          AND LOWER(COALESCE(sb.status, '')) IN ('pending', 'pending_approval')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR sb.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', mrq.id::TEXT,
            'domain', 'maintenance_cost',
            'domain_label', 'Maintenance Cost',
            'title', COALESCE(mrq.request_code || ': ', '') || mrq.title,
            'subtitle', 'Cost: INR ' || COALESCE(mrq.actual_cost, mrq.estimated_cost, 0)::TEXT || ' • ' || mrq.location_display,
            'requester_name', mrq.reported_by_name,
            'priority', LOWER(COALESCE(mrq.priority, 'medium')),
            'status', mrq.approval_status,
            'institute_id', mrq.institute_id::TEXT,
            'created_at', mrq.updated_at,
            'action_url', '/admin/maintenance?request_id=' || mrq.id::TEXT
        ) AS item, mrq.updated_at AS created_at
        FROM public.maintenance_requests mrq
        WHERE UPPER(COALESCE(mrq.approval_status, '')) = 'PENDING_APPROVAL'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR mrq.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', sc.id::TEXT,
            'domain', 'schedule_approval',
            'domain_label', 'Schedule Approval',
            'title', sc.title,
            'subtitle', COALESCE(sc.category, sc.schedule_type, 'Event') || COALESCE(' • ' || to_char(sc.start_time, 'YYYY-MM-DD HH24:MI'), ''),
            'requester_name', COALESCE(pr.full_name, 'Organizer'),
            'priority', LOWER(COALESCE(sc.priority, 'normal')),
            'status', sc.status,
            'institute_id', sc.institute_id::TEXT,
            'created_at', sc.created_at,
            'action_url', CASE WHEN v_scope = 'platform' THEN '/platform/calendar?event_id=' || sc.id::TEXT ELSE '/admin/calendar?event_id=' || sc.id::TEXT END
        ) AS item, sc.created_at
        FROM public.schedules sc
        LEFT JOIN public.profiles pr ON pr.id = sc.created_by
        LEFT JOIN public.institutes i ON i.id = sc.institute_id
        WHERE sc.deleted_at IS NULL
          AND LOWER(COALESCE(sc.status, '')) IN ('pending_approval', 'pending')
          AND (
              (v_scope <> 'platform' AND (p_institute_id IS NULL OR sc.institute_id = p_institute_id))
              OR (v_scope = 'platform' AND (v_partner_filter IS NULL OR i.partner_id = v_partner_filter))
          )

        UNION ALL
        -- N. XP Transactions, Goal Milestones, Reward Redemptions & Appeals
        SELECT jsonb_build_object(
            'id', xt.id::TEXT,
            'domain', 'xp_transaction',
            'domain_label', 'XP Approval',
            'title', 'XP Award Request (+' || xt.amount::TEXT || ' XP)',
            'subtitle', COALESCE(NULLIF(xt.description, ''), xt.category_code, 'XP Recognition'),
            'requester_name', COALESCE(pr_aw.full_name, 'Awarder'),
            'priority', 'normal',
            'status', xt.approval_status,
            'institute_id', xt.institute_id::TEXT,
            'created_at', xt.created_at,
            'action_url', '/admin/leaderboard-xp?tab=approvals'
        ) AS item, xt.created_at
        FROM public.xp_transactions xt
        LEFT JOIN public.profiles pr_aw ON pr_aw.id = xt.awarded_by
        WHERE COALESCE(xt.is_reversed, FALSE) = FALSE
          AND UPPER(COALESCE(xt.approval_status, '')) = 'PENDING'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR xt.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', gm.id::TEXT,
            'domain', 'xp_goal_milestone',
            'domain_label', 'Goal Milestone',
            'title', COALESCE(g.title || ': ', '') || gm.title,
            'subtitle', 'Reward: +' || COALESCE(gm.xp_reward, 0)::TEXT || ' XP • Awaiting approval',
            'requester_name', COALESCE(pr.full_name, 'Goal Owner'),
            'priority', 'normal',
            'status', gm.status,
            'institute_id', gm.institute_id::TEXT,
            'created_at', gm.created_at,
            'action_url', '/admin/leaderboard-xp?tab=3',
            'metadata', jsonb_build_object('goal_id', gm.goal_id::TEXT, 'milestone_id', gm.id::TEXT)
        ) AS item, gm.created_at
        FROM public.xp_goal_milestones gm
        JOIN public.xp_goals g ON g.id = gm.goal_id
        LEFT JOIN public.profiles pr ON pr.id = g.owner_id
        WHERE g.deleted_at IS NULL
          AND UPPER(COALESCE(gm.status, '')) IN ('SUBMITTED', 'PENDING_APPROVAL')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR gm.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', rr.id::TEXT,
            'domain', 'xp_reward_redemption',
            'domain_label', 'XP Redemption',
            'title', 'Redeem: ' || COALESCE(rw.title, 'Reward') || ' (' || rr.xp_cost_total::TEXT || ' XP)',
            'subtitle', 'Qty: ' || rr.quantity::TEXT,
            'requester_name', COALESCE(pr.full_name, 'Student'),
            'priority', 'normal',
            'status', rr.status_code,
            'institute_id', rr.institute_id::TEXT,
            'created_at', rr.created_at,
            'action_url', '/admin/leaderboard-xp?tab=6'
        ) AS item, rr.created_at
        FROM public.xp_reward_redemptions rr
        LEFT JOIN public.xp_rewards rw ON rw.id = rr.reward_id
        LEFT JOIN public.profiles pr ON pr.id = rr.recipient_id
        WHERE UPPER(COALESCE(rr.status_code, '')) IN ('PENDING_APPROVAL', 'PENDING')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR rr.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', xa.id::TEXT,
            'domain', 'xp_appeal',
            'domain_label', 'XP Appeal',
            'title', 'XP Appeal (' || xa.entity_type || ')',
            'subtitle', xa.reason,
            'requester_name', COALESCE(pr.full_name, 'Appellant'),
            'priority', 'normal',
            'status', xa.status,
            'institute_id', xa.institute_id::TEXT,
            'created_at', xa.created_at,
            'action_url', '/admin/leaderboard-xp?tab=approvals'
        ) AS item, xa.created_at
        FROM public.xp_appeals xa
        LEFT JOIN public.profiles pr ON pr.id = xa.appellant_id
        WHERE UPPER(COALESCE(xa.status, '')) IN ('OPEN', 'PENDING')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR xa.institute_id = p_institute_id)

        UNION ALL
        -- O. Campus Ops: Inventory PO, Hostel Outings/Refunds/Staff Leaves, Visitors, Library, Transport Changes
        SELECT jsonb_build_object(
            'id', po.id::TEXT,
            'domain', 'inventory_po',
            'domain_label', 'Purchase Order',
            'title', COALESCE(po.po_number || ': ', '') || po.supplier_name,
            'subtitle', po.total_items::TEXT || ' item(s) • INR ' || po.total_amount::TEXT,
            'requester_name', COALESCE(pr.full_name, 'Procurement'),
            'priority', CASE WHEN po.total_amount >= 50000 THEN 'high' ELSE 'normal' END,
            'status', po.status,
            'institute_id', po.institute_id::TEXT,
            'created_at', po.created_at,
            'action_url', '/admin/inventory?po_id=' || po.id::TEXT
        ) AS item, po.created_at
        FROM public.inventory_purchase_orders po
        LEFT JOIN public.profiles pr ON pr.id = po.requested_by
        WHERE UPPER(COALESCE(po.status, '')) IN ('PENDING', 'PENDING_APPROVAL', 'SUBMITTED')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR po.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', hl.id::TEXT,
            'domain', 'hostel_outing',
            'domain_label', 'Hostel Outing',
            'title', COALESCE(hl.request_number || ': ', '') || hl.request_type || ' — ' || hl.destination,
            'subtitle', COALESCE(hl.reason, ''),
            'requester_name', COALESCE(pr.full_name, 'Student'),
            'priority', 'normal',
            'status', hl.status,
            'institute_id', hl.institute_id::TEXT,
            'created_at', hl.created_at,
            'action_url', '/admin/hostel?tab=outing&request_id=' || hl.id::TEXT
        ) AS item, hl.created_at
        FROM public.hostel_leave_outing_requests hl
        LEFT JOIN public.profiles pr ON pr.id = hl.student_id
        WHERE UPPER(COALESCE(hl.status, '')) IN ('PENDING', 'PENDING_WARDEN', 'PENDING_APPROVAL')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR hl.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', hr.id::TEXT,
            'domain', 'hostel_refund',
            'domain_label', 'Hostel Refund',
            'title', COALESCE(hr.refund_number || ': ', '') || 'INR ' || hr.amount::TEXT,
            'subtitle', COALESCE(hr.reason, hr.refund_type),
            'requester_name', COALESCE(pr.full_name, 'Student'),
            'priority', 'high',
            'status', hr.status,
            'institute_id', hr.institute_id::TEXT,
            'created_at', hr.created_at,
            'action_url', '/admin/hostel?tab=refunds&refund_id=' || hr.id::TEXT
        ) AS item, hr.created_at
        FROM public.hostel_refund_requests hr
        LEFT JOIN public.profiles pr ON pr.id = hr.student_id
        WHERE UPPER(COALESCE(hr.status, '')) IN ('REQUESTED', 'PENDING', 'PENDING_APPROVAL')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR hr.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', hsl.id::TEXT,
            'domain', 'hostel_staff_leave',
            'domain_label', 'Hostel Staff Leave',
            'title', 'Hostel Staff Leave: ' || hsl.leave_type,
            'subtitle', hsl.start_date::TEXT || ' to ' || hsl.end_date::TEXT || ' (' || COALESCE(hsl.days_count, 1)::TEXT || 'd)',
            'requester_name', COALESCE(pr.full_name, 'Hostel Staff'),
            'priority', 'normal',
            'status', hsl.status,
            'institute_id', hsl.institute_id::TEXT,
            'created_at', hsl.created_at,
            'action_url', '/admin/hostel?tab=staff'
        ) AS item, hsl.created_at
        FROM public.hostel_staff_leaves hsl
        LEFT JOIN public.profiles pr ON pr.id = hsl.profile_id
        WHERE hsl.deleted_at IS NULL
          AND UPPER(COALESCE(hsl.status, '')) IN ('PENDING', 'PENDING_APPROVAL')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR hsl.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', va.id::TEXT,
            'domain', 'visitor_appointment',
            'domain_label', 'Visitor Request',
            'title', COALESCE(va.appointment_number || ': ', '') || va.purpose,
            'subtitle', 'Host: ' || COALESCE(va.host_name, 'Staff') || ' • ' || COALESCE(va.scheduled_date::TEXT, ''),
            'requester_name', COALESCE(va.host_name, 'Visitor'),
            'priority', 'normal',
            'status', va.status,
            'institute_id', va.institute_id::TEXT,
            'created_at', va.created_at,
            'action_url', '/admin/visitors?appointment_id=' || va.id::TEXT
        ) AS item, va.created_at
        FROM public.visitor_appointments va
        WHERE UPPER(COALESCE(va.status, '')) IN ('AWAITING_APPROVAL', 'PENDING')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR va.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', lr.id::TEXT,
            'domain', 'library_request',
            'domain_label', 'Library Request',
            'title', 'Library: ' || lr.title,
            'subtitle', COALESCE(NULLIF(lr.reason, ''), lr.request_type, 'Book request'),
            'requester_name', COALESCE(pr.full_name, 'Member'),
            'priority', LOWER(COALESCE(lr.priority, 'normal')),
            'status', lr.status,
            'institute_id', lr.institute_id::TEXT,
            'created_at', lr.created_at,
            'action_url', '/admin/library?request_id=' || lr.id::TEXT
        ) AS item, lr.created_at
        FROM public.library_requests lr
        LEFT JOIN public.profiles pr ON pr.id = COALESCE(lr.requester_user_id, lr.student_id)
        WHERE (LOWER(COALESCE(lr.status, '')) IN ('pending', 'pending_approval') OR UPPER(COALESCE(lr.approval_status, '')) = 'PENDING')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR lr.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', tcr.id::TEXT,
            'domain', 'transport_change_request',
            'domain_label', 'Transport Change',
            'title', 'Transport Change Request (' || COALESCE(tr.route_name, 'Route') || ')',
            'subtitle', 'Effective ' || tcr.effective_from::TEXT || ' • ' || LEFT(tcr.reason, 120),
            'requester_name', COALESCE(pr.full_name, 'Student'),
            'priority', 'normal',
            'status', tcr.status,
            'institute_id', tcr.institute_id::TEXT,
            'created_at', tcr.created_at,
            'action_url', '/admin/route-management?tab=4'
        ) AS item, tcr.created_at
        FROM public.student_transport_change_requests tcr
        LEFT JOIN public.transport_routes tr ON tr.id = tcr.requested_route_id
        LEFT JOIN public.profiles pr ON pr.id = tcr.student_id
        WHERE LOWER(COALESCE(tcr.status, '')) IN ('submitted', 'under_review')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR tcr.institute_id = p_institute_id)

        UNION ALL
        -- P. Academics, Assessments, Question Bank, Templates, Courses, CMS & Admissions
        SELECT jsonb_build_object(
            'id', ra.id::TEXT,
            'domain', 'marks_moderation',
            'domain_label', 'Marks Moderation',
            'title', 'Moderation: ' || ra.title,
            'subtitle', ra.class_name || COALESCE(' ' || ra.section_name, '') || ' • ' || COALESCE(ra.subject_name, ''),
            'requester_name', COALESCE(ra.assigned_evaluator_name, 'Evaluator'),
            'priority', 'high',
            'status', ra.moderation_status,
            'institute_id', ra.institute_id::TEXT,
            'created_at', COALESCE(ra.updated_at, ra.created_at),
            'action_url', '/admin/results-assessment?tab=5'
        ) AS item, COALESCE(ra.updated_at, ra.created_at) AS created_at
        FROM public.ra_assessments ra
        WHERE COALESCE(ra.is_archived, FALSE) = FALSE
          AND COALESCE(ra.counts_toward_result, TRUE) = TRUE
          AND UPPER(COALESCE(ra.moderation_status, '')) IN ('PENDING', 'IN_REVIEW')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR ra.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', rv.id::TEXT,
            'domain', 'revaluation_request',
            'domain_label', 'Revaluation Appeal',
            'title', COALESCE(rv.request_no || ': ', '') || rv.subject_name || ' (' || rv.request_type || ')',
            'subtitle', rv.class_name || ' • ' || rv.exam_label,
            'requester_name', COALESCE(pr.full_name, 'Student'),
            'priority', 'high',
            'status', rv.status,
            'institute_id', rv.institute_id::TEXT,
            'created_at', rv.submitted_at,
            'action_url', '/admin/results-assessment?tab=6'
        ) AS item, rv.submitted_at AS created_at
        FROM public.ra_revaluation_requests rv
        LEFT JOIN public.profiles pr ON pr.id = rv.student_id
        WHERE UPPER(COALESCE(rv.status, '')) IN ('SUBMITTED', 'UNDER_REVIEW', 'ESCALATED')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR rv.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', pb.id::TEXT,
            'domain', 'publication_batch',
            'domain_label', 'Result Publish',
            'title', 'Publish Results (' || pb.publication_code || '): ' || pb.title,
            'subtitle', pb.academic_year || ' • ' || pb.term_code || ' • ' || pb.total_students::TEXT || ' students',
            'requester_name', COALESCE(pb.published_by_name, 'Exam Cell'),
            'priority', 'high',
            'status', pb.status,
            'institute_id', pb.institute_id::TEXT,
            'created_at', pb.created_at,
            'action_url', '/admin/results-assessment?tab=7'
        ) AS item, pb.created_at
        FROM public.ra_publication_batches pb
        WHERE UPPER(COALESCE(pb.status, '')) IN ('VALIDATED', 'PENDING_APPROVAL')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR pb.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', qb.id::TEXT,
            'domain', 'question_bank_approval',
            'domain_label', 'Question Bank',
            'title', COALESCE(qb.question_code || ': ', '') || COALESCE(NULLIF(qb.title, ''), LEFT(qb.question_text, 90)),
            'subtitle', COALESCE(qb.difficulty, 'Medium') || ' • ' || COALESCE(qb.marks, 1)::TEXT || ' marks',
            'requester_name', COALESCE(pr.full_name, 'Teacher'),
            'priority', 'normal',
            'status', qb.status,
            'institute_id', qb.institute_id::TEXT,
            'created_at', qb.created_at,
            'action_url', '/admin/exams/question-bank'
        ) AS item, qb.created_at
        FROM public.question_bank qb
        LEFT JOIN public.profiles pr ON pr.id = COALESCE(qb.teacher_id, qb.created_by)
        WHERE qb.deleted_at IS NULL
          AND LOWER(COALESCE(qb.status, '')) IN ('pending', 'pending_approval', 'submitted')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR qb.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', eqr.id::TEXT,
            'domain', 'exam_issue_report',
            'domain_label', 'Question Issue',
            'title', 'Exam Issue (' || eqr.issue_type || ')',
            'subtitle', LEFT(eqr.description, 120),
            'requester_name', COALESCE(pr.full_name, 'Student'),
            'priority', 'high',
            'status', eqr.status,
            'institute_id', eqr.institute_id::TEXT,
            'created_at', eqr.created_at,
            'action_url', '/admin/results-assessment',
            'metadata', jsonb_build_object('exam_id', eqr.exam_id::TEXT)
        ) AS item, eqr.created_at
        FROM public.exam_question_issue_reports eqr
        LEFT JOIN public.profiles pr ON pr.id = eqr.student_id
        WHERE eqr.deleted_at IS NULL
          AND LOWER(COALESCE(eqr.status, '')) IN ('open', 'under_review')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR eqr.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', rrt.id::TEXT,
            'domain', 'report_template_approval',
            'domain_label', 'Report Template',
            'title', 'Template: ' || rrt.template_name,
            'subtitle', rrt.report_type || ' • ' || rrt.academic_year,
            'requester_name', COALESCE(pr.full_name, 'Designer'),
            'priority', 'normal',
            'status', rrt.approval_status,
            'institute_id', rrt.institute_id::TEXT,
            'created_at', rrt.updated_at,
            'action_url', '/admin/results-assessment'
        ) AS item, rrt.updated_at AS created_at
        FROM public.ra_report_templates rrt
        LEFT JOIN public.profiles pr ON pr.id = rrt.created_by
        WHERE rrt.deleted_at IS NULL
          AND COALESCE(rrt.is_archived, FALSE) = FALSE
          AND UPPER(COALESCE(rrt.approval_status, '')) IN ('IN_REVIEW', 'PENDING_APPROVAL', 'SUBMITTED')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR rrt.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', crs.id::TEXT,
            'domain', 'lms_course',
            'domain_label', 'Course Approval',
            'title', COALESCE(crs.course_code || ': ', '') || crs.title,
            'subtitle', COALESCE(crs.approval_notes, 'Course submitted for review'),
            'requester_name', COALESCE(pr.full_name, 'Instructor'),
            'priority', 'normal',
            'status', crs.publication_status,
            'institute_id', crs.institute_id::TEXT,
            'created_at', COALESCE(crs.updated_at, crs.created_at),
            'action_url', '/admin/lms'
        ) AS item, COALESCE(crs.updated_at, crs.created_at) AS created_at
        FROM public.courses crs
        LEFT JOIN public.profiles pr ON pr.id = COALESCE(crs.teacher_id, crs.created_by)
        WHERE crs.deleted_at IS NULL
          AND LOWER(COALESCE(crs.publication_status, '')) = 'pending_approval'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR crs.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', wci.id::TEXT,
            'domain', 'cms_content_approval',
            'domain_label', 'Website Content',
            'title', 'CMS (' || wci.content_type || '): ' || wci.title,
            'subtitle', 'Awaiting website content approval',
            'requester_name', COALESCE(wci.author_name, 'Editor'),
            'priority', 'normal',
            'status', wci.workflow_status,
            'institute_id', wci.institute_id::TEXT,
            'created_at', wci.updated_at,
            'action_url', '/admin/website',
            'metadata', jsonb_build_object('content_type', wci.content_type)
        ) AS item, wci.updated_at AS created_at
        FROM public.website_content_items wci
        WHERE wci.deleted_at IS NULL
          AND wci.workflow_status = 'in_review'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR wci.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', wp.id::TEXT,
            'domain', 'cms_page_approval',
            'domain_label', 'Website Page',
            'title', 'Website Page: ' || wp.title,
            'subtitle', '/' || wp.slug || ' • In Review',
            'requester_name', 'Website Editor',
            'priority', 'normal',
            'status', wp.workflow_status,
            'institute_id', wp.institute_id::TEXT,
            'created_at', wp.updated_at,
            'action_url', '/admin/website'
        ) AS item, wp.updated_at AS created_at
        FROM public.website_pages wp
        WHERE wp.deleted_at IS NULL
          AND wp.workflow_status = 'in_review'
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR wp.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', adm.id::TEXT,
            'domain', 'admission_application',
            'domain_label', 'Admission Review',
            'title', adm.application_number || ': ' || COALESCE(NULLIF(adm.applicant_full_name, ''), 'Applicant'),
            'subtitle', COALESCE(adm.applying_grade, 'Program') || ' • ' || UPPER(REPLACE(adm.status, '_', ' ')),
            'requester_name', COALESCE(NULLIF(adm.applicant_full_name, ''), adm.applicant_email, 'Applicant'),
            'priority', 'high',
            'status', adm.status,
            'institute_id', adm.institute_id::TEXT,
            'created_at', COALESCE(adm.submitted_at, adm.created_at),
            'action_url', '/admin/website'
        ) AS item, COALESCE(adm.submitted_at, adm.created_at) AS created_at
        FROM public.admission_applications adm
        WHERE adm.status IN ('submitted', 'under_review', 'decision_pending')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR adm.institute_id = p_institute_id)
    ) q;

    RETURN jsonb_build_object('items', v_items, 'total', jsonb_array_length(v_items));
END;
$function$;

-- ----------------------------------------------------------------------------
-- 5. Consolidate Library Decide SP (supports add_to_catalog + self-approve guard)
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_library_decide_request(UUID, UUID, BOOLEAN, UUID, TEXT);
CREATE OR REPLACE FUNCTION public.fn_library_decide_request(
    p_institute_id UUID,
    p_request_id UUID,
    p_approved BOOLEAN,
    p_actor_id UUID,
    p_comments TEXT DEFAULT NULL,
    p_add_to_catalog BOOLEAN DEFAULT FALSE,
    p_allow_self_approve BOOLEAN DEFAULT FALSE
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
    v_req_uid UUID;
    v_book_id UUID;
BEGIN
    SELECT * INTO v_lr FROM public.library_requests
    WHERE id = p_request_id AND institute_id = p_institute_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Library request not found');
    END IF;

    v_req_uid := COALESCE(v_lr.requester_user_id, v_lr.student_id);
    IF p_approved THEN
        IF NOT p_allow_self_approve AND v_req_uid IS NOT NULL AND (v_req_uid = p_actor_id OR v_req_uid = v_profile_actor) THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Requester cannot self-approve their own library request');
        END IF;
    ELSIF v_clean_comments IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection comments are mandatory');
    END IF;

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

    INSERT INTO public.library_request_status_history (
        institute_id, request_id, from_status, to_status, changed_by, action, comment, created_at
    ) VALUES (
        p_institute_id, p_request_id, 'PENDING_APPROVAL', v_req_status, v_profile_actor,
        v_appr_status, COALESCE(v_clean_comments, 'Request ' || v_appr_status), NOW()
    );

    IF p_approved AND (p_add_to_catalog OR UPPER(COALESCE(v_lr.request_type, '')) IN ('NEW_ACQUISITION', 'NEW_BOOK')) THEN
        SELECT id INTO v_book_id FROM public.library_books
        WHERE institute_id = p_institute_id AND LOWER(title) = LOWER(v_lr.title) LIMIT 1;
        IF v_book_id IS NULL THEN
            INSERT INTO public.library_books (
                institute_id, title, author, isbn, category, shelf_location, total_copies, available_copies, is_digital
            ) VALUES (
                p_institute_id, v_lr.title, COALESCE(v_lr.author, 'Unknown'), COALESCE(v_lr.isbn, ''),
                'New Acquisition', 'A-1 (Acquisition)', 1, 1, FALSE
            ) RETURNING id INTO v_book_id;
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'request_id', v_lr.id::TEXT,
        'approval_status', v_appr_status,
        'status', v_req_status,
        'title', v_lr.title,
        'uid', v_req_uid::TEXT,
        'catalog_book_id', v_book_id::TEXT
    );
END;
$function$;

-- ----------------------------------------------------------------------------
-- 6. Standardize allow_self_approve on Vouchers, Leaves, Notices, Visitors
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_finance_decide_voucher(UUID, UUID, TEXT, UUID, TEXT);
CREATE OR REPLACE FUNCTION public.fn_finance_decide_voucher(
    p_institute_id UUID,
    p_voucher_id UUID,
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
    v_row public.finance_manual_entries%ROWTYPE;
    v_act TEXT := UPPER(TRIM(COALESCE(p_action, '')));
    v_new_status TEXT;
    v_clean_reason TEXT := NULLIF(TRIM(COALESCE(p_reason, '')), '');
    v_profile_actor UUID := public.fn_resolve_approval_profile_id(p_actor_id, p_institute_id);
BEGIN
    SELECT * INTO v_row
    FROM public.finance_manual_entries
    WHERE id = p_voucher_id AND institute_id = p_institute_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Financial voucher not found');
    END IF;

    IF v_act IN ('APPROVE', 'APPROVED') THEN
        IF NOT p_allow_self_approve AND v_row.created_by IS NOT NULL AND (v_row.created_by = p_actor_id OR v_row.created_by = v_profile_actor) THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Creator cannot self-approve a financial voucher');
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
            p_institute_id, v_row.created_by,
            'Voucher ' || v_new_status || ': ' || v_row.title,
            'Your ' || v_row.entry_type || ' voucher (' || COALESCE(v_row.reference_no, v_row.title) || ') was ' || LOWER(v_new_status) ||
                CASE WHEN v_clean_reason IS NOT NULL THEN ': ' || v_clean_reason ELSE '.' END,
            'voucher_approval', 'Finance', CASE WHEN v_new_status = 'Rejected' THEN 'high' ELSE 'normal' END,
            p_voucher_id, 'voucher', '/admin/finance?tab=4&id=' || p_voucher_id::TEXT, 'all', p_actor_id, NULL
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_process_leave_action(uuid, uuid, character varying, uuid, text);
CREATE OR REPLACE FUNCTION public.fn_process_leave_action(
    p_institute_id uuid,
    p_leave_id uuid,
    p_action character varying,
    p_actor_id uuid,
    p_remarks text DEFAULT NULL::text,
    p_allow_self_approve boolean DEFAULT FALSE
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_leave RECORD;
    v_new_status VARCHAR;
    v_cur_date DATE;
    v_class_id UUID;
    v_section_id UUID;
    v_actual_used NUMERIC(5, 1);
    v_actual_pending NUMERIC(5, 1);
    v_acad_year VARCHAR;
    v_lt RECORD;
    v_eff_institute UUID;
    v_clean_remarks TEXT := NULLIF(TRIM(COALESCE(p_remarks, '')), '');
    v_profile_actor UUID := public.fn_resolve_approval_profile_id(p_actor_id, p_institute_id);
BEGIN
    SELECT la.*, COALESCE(la.applicant_role, p.role) AS resolved_role, p.full_name AS applicant_name
    INTO v_leave
    FROM public.leave_applications la
    JOIN public.profiles p ON p.id = la.applicant_id
    WHERE la.id = p_leave_id
      AND (p_institute_id IS NULL OR la.institute_id = p_institute_id);

    IF v_leave.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Leave application not found');
    END IF;

    IF UPPER(p_action) IN ('APPROVE', 'APPROVED') THEN
        IF NOT p_allow_self_approve AND (v_leave.applicant_id = p_actor_id OR v_leave.applicant_id = v_profile_actor) THEN
            RETURN jsonb_build_object('success', FALSE, 'message', 'Applicants cannot self-approve their own leave');
        END IF;
        v_new_status := 'approved';
    ELSIF UPPER(p_action) IN ('REJECT', 'REJECTED') THEN
        IF v_clean_remarks IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'message', 'Rejection remarks are required');
        END IF;
        v_new_status := 'rejected';
    ELSIF UPPER(p_action) IN ('CANCEL', 'CANCELLED') THEN
        v_new_status := 'cancelled';
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'message', 'Invalid action: ' || p_action);
    END IF;

    IF LOWER(v_leave.status) = 'pending' THEN
        NULL;
    ELSIF LOWER(v_leave.status) = 'approved' AND v_new_status = 'cancelled' THEN
        NULL;
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'message', 'Leave application has already been ' || v_leave.status);
    END IF;

    v_eff_institute := COALESCE(p_institute_id, v_leave.institute_id, '11111111-1111-1111-1111-111111111111'::UUID);
    v_profile_actor := COALESCE(v_profile_actor, p_actor_id);

    UPDATE public.leave_applications
    SET status = v_new_status,
        approved_by = CASE WHEN v_new_status = 'approved' THEN v_profile_actor ELSE approved_by END,
        approved_at = CASE WHEN v_new_status = 'approved' THEN NOW() ELSE approved_at END,
        reviewed_by = v_profile_actor,
        reviewed_at = NOW(),
        rejection_reason = CASE WHEN v_new_status = 'rejected' THEN v_clean_remarks ELSE rejection_reason END,
        remarks = COALESCE(v_clean_remarks, remarks),
        updated_at = NOW()
    WHERE id = p_leave_id AND institute_id = v_leave.institute_id;

    IF LOWER(v_leave.status) = 'approved' AND v_new_status = 'cancelled' THEN
        IF LOWER(COALESCE(v_leave.resolved_role, '')) = 'student' THEN
            DELETE FROM public.attendance_daily_records
            WHERE student_id = v_leave.applicant_id AND (institute_id = v_eff_institute OR institute_id IS NULL)
              AND attendance_date BETWEEN v_leave.start_date AND v_leave.end_date AND UPPER(status) = 'ON_LEAVE' AND COALESCE(is_overridden, FALSE) = FALSE;
        ELSE
            DELETE FROM public.attendance_staff_records
            WHERE employee_id = v_leave.applicant_id AND (institute_id = v_eff_institute OR institute_id IS NULL)
              AND attendance_date BETWEEN v_leave.start_date AND v_leave.end_date AND UPPER(status) = 'ON_LEAVE';
        END IF;
    END IF;

    PERFORM public.fn_recalculate_applicant_leave_applications(v_leave.applicant_id, v_eff_institute);
    v_acad_year := public.fn_resolve_academic_year(v_leave.start_date, v_leave.institute_id);

    FOR v_lt IN (
        SELECT id, name, annual_entitlement FROM public.leave_types WHERE (institute_id = v_eff_institute OR institute_id IS NULL) AND is_active = TRUE
    ) LOOP
        SELECT COALESCE(SUM(la.billable_days), 0.0) INTO v_actual_used FROM public.leave_applications la
        WHERE la.applicant_id = v_leave.applicant_id AND (la.leave_type_id = v_lt.id OR UPPER(la.leave_type) = UPPER(v_lt.name))
          AND public.fn_resolve_academic_year(la.start_date, la.institute_id) = v_acad_year AND LOWER(la.status) = 'approved';
        SELECT COALESCE(SUM(la.billable_days), 0.0) INTO v_actual_pending FROM public.leave_applications la
        WHERE la.applicant_id = v_leave.applicant_id AND (la.leave_type_id = v_lt.id OR UPPER(la.leave_type) = UPPER(v_lt.name))
          AND public.fn_resolve_academic_year(la.start_date, la.institute_id) = v_acad_year AND LOWER(la.status) = 'pending';

        INSERT INTO public.leave_balances (institute_id, user_id, leave_type_id, academic_year, allocated_days, used_days, pending_days, carried_forward_days, updated_at)
        VALUES (v_eff_institute, v_leave.applicant_id, v_lt.id, v_acad_year, COALESCE(v_lt.annual_entitlement, 12.0), v_actual_used, v_actual_pending, 0.0, NOW())
        ON CONFLICT (institute_id, user_id, leave_type_id, academic_year)
        DO UPDATE SET used_days = EXCLUDED.used_days, pending_days = EXCLUDED.pending_days, updated_at = NOW();
    END LOOP;

    IF v_new_status = 'approved' THEN
        IF LOWER(COALESCE(v_leave.resolved_role, '')) = 'student' THEN
            SELECT class_id, section_id INTO v_class_id, v_section_id FROM public.student_class_assignments
            WHERE student_id = v_leave.applicant_id AND (institute_id = v_eff_institute OR institute_id IS NULL)
            ORDER BY (LOWER(COALESCE(status, 'active')) = 'active') DESC, assigned_at DESC NULLS LAST LIMIT 1;
            v_cur_date := v_leave.start_date;
            WHILE v_cur_date <= v_leave.end_date LOOP
                INSERT INTO public.attendance_daily_records (institute_id, student_id, class_id, section_id, attendance_date, status, remarks, is_locked, is_all_day, created_by, updated_by)
                VALUES (v_eff_institute, v_leave.applicant_id, v_class_id, v_section_id, v_cur_date, 'ON_LEAVE', 'Approved Leave: ' || v_leave.leave_type, TRUE, TRUE, v_profile_actor, v_profile_actor)
                ON CONFLICT (institute_id, student_id, attendance_date)
                DO UPDATE SET status = 'ON_LEAVE', remarks = EXCLUDED.remarks, is_locked = TRUE, updated_by = v_profile_actor, updated_at = NOW();
                v_cur_date := v_cur_date + 1;
            END LOOP;
        ELSE
            v_cur_date := v_leave.start_date;
            WHILE v_cur_date <= v_leave.end_date LOOP
                INSERT INTO public.attendance_staff_records (institute_id, employee_id, attendance_date, status, remarks, created_by, updated_by)
                VALUES (v_eff_institute, v_leave.applicant_id, v_cur_date, 'ON_LEAVE', 'Approved Leave: ' || v_leave.leave_type, v_profile_actor, v_profile_actor)
                ON CONFLICT (institute_id, employee_id, attendance_date)
                DO UPDATE SET status = 'ON_LEAVE', remarks = EXCLUDED.remarks, updated_by = v_profile_actor, updated_at = NOW();
                v_cur_date := v_cur_date + 1;
            END LOOP;
        END IF;
    END IF;

    INSERT INTO public.attendance_audit_logs (institute_id, user_id, action, record_type, record_id, new_value, reason)
    VALUES (v_eff_institute, v_leave.applicant_id, 'LEAVE_' || UPPER(v_new_status), 'LEAVE_APPLICATION', p_leave_id, jsonb_build_object('request_code', v_leave.request_code, 'action', p_action, 'actor_id', p_actor_id), p_remarks);

    IF v_leave.applicant_id <> p_actor_id AND v_leave.applicant_id <> v_profile_actor THEN
        PERFORM public.fn_emit_notification(
            v_eff_institute, v_leave.applicant_id,
            'Leave Request ' || INITCAP(v_new_status) || ' (' || COALESCE(v_leave.request_code, 'LV') || ')',
            'Your ' || v_leave.leave_type || ' request was ' || v_new_status || CASE WHEN v_clean_remarks IS NOT NULL THEN ': ' || v_clean_remarks ELSE '.' END,
            'leave_decision', 'Leave & Attendance',
            CASE WHEN v_new_status = 'rejected' THEN 'high' ELSE 'normal' END,
            p_leave_id, 'leave_application',
            CASE WHEN LOWER(COALESCE(v_leave.resolved_role, '')) = 'student' THEN '/student/leave-application?id=' || p_leave_id::TEXT ELSE '/admin/attendance?tab=2&leave_id=' || p_leave_id::TEXT END,
            CASE WHEN LOWER(COALESCE(v_leave.resolved_role, '')) = 'student' THEN 'student' ELSE 'all' END,
            p_actor_id, NULL
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'message', 'Leave request ' || v_new_status || ' successfully', 'data', jsonb_build_object('id', p_leave_id, 'status', v_new_status, 'request_code', v_leave.request_code));
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_approve_reject_notice(UUID, UUID, UUID, TEXT, TEXT);
CREATE OR REPLACE FUNCTION public.fn_approve_reject_notice(
    p_institute_id UUID,
    p_notice_id UUID,
    p_approver_id UUID,
    p_action TEXT,
    p_reason TEXT DEFAULT NULL::text,
    p_allow_self_approve BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_notice RECORD;
    v_approver_name TEXT;
    v_approver_role TEXT;
    v_new_status TEXT;
    v_new_approval_status TEXT;
    v_profile_actor UUID := public.fn_resolve_approval_profile_id(p_approver_id, p_institute_id);
BEGIN
    SELECT * INTO v_notice FROM public.notices WHERE id = p_notice_id AND (institute_id = p_institute_id OR institute_id IS NULL) LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Notice not found');
    END IF;

    SELECT full_name, COALESCE(role, 'principal') INTO v_approver_name, v_approver_role
    FROM public.profiles WHERE id = COALESCE(v_profile_actor, p_approver_id) LIMIT 1;
    IF v_approver_name IS NULL THEN
        SELECT full_name, COALESCE(role, 'platform_owner') INTO v_approver_name, v_approver_role
        FROM public.platform_users WHERE id = p_approver_id AND deleted_at IS NULL LIMIT 1;
    END IF;
    v_approver_name := COALESCE(v_approver_name, 'Platform Approver');
    v_approver_role := COALESCE(v_approver_role, 'principal');

    IF LOWER(COALESCE(p_action, '')) = 'approve' THEN
        IF NOT p_allow_self_approve AND v_notice.author_id IS NOT NULL AND (v_notice.author_id = p_approver_id OR v_notice.author_id = v_profile_actor) THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Notice author cannot self-approve their own notice');
        END IF;
        v_new_status := 'published';
        v_new_approval_status := 'approved';
    ELSIF LOWER(COALESCE(p_action, '')) = 'reject' THEN
        IF p_reason IS NULL OR TRIM(p_reason) = '' THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Rejection reason is mandatory');
        END IF;
        v_new_status := 'rejected';
        v_new_approval_status := 'rejected';
    ELSIF LOWER(COALESCE(p_action, '')) = 'request_changes' THEN
        IF p_reason IS NULL OR TRIM(p_reason) = '' THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Comment/reason for changes is mandatory');
        END IF;
        v_new_status := 'draft';
        v_new_approval_status := 'changes_requested';
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid approval action');
    END IF;

    UPDATE public.notices
    SET status = v_new_status,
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
        p_institute_id, p_notice_id, v_profile_actor, v_approver_name, v_approver_role, LOWER(p_action),
        jsonb_build_object('status', v_new_status, 'approval_status', v_new_approval_status, 'reason', p_reason)
    );

    RETURN jsonb_build_object('success', TRUE, 'notice_id', p_notice_id, 'status', v_new_status, 'approval_status', v_new_approval_status);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_visitors_decide_appointment(UUID, UUID, VARCHAR, TEXT, VARCHAR);
CREATE OR REPLACE FUNCTION public.fn_visitors_decide_appointment(
    p_institute_id uuid,
    p_appointment_id uuid,
    p_decision character varying,
    p_reason text DEFAULT NULL::text,
    p_decided_by_name character varying DEFAULT 'Admin'::character varying,
    p_allow_self_approve boolean DEFAULT FALSE,
    p_actor_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
    AS $$
DECLARE
    v_appt RECORD;
    v_dec TEXT := UPPER(TRIM(COALESCE(p_decision, '')));
    v_clean_reason TEXT := NULLIF(TRIM(COALESCE(p_reason, '')), '');
BEGIN
    SELECT * INTO v_appt FROM public.visitor_appointments WHERE id = p_appointment_id AND institute_id = p_institute_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'detail', 'Appointment not found.');
    END IF;
    IF v_dec = 'REJECTED' AND v_clean_reason IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'detail', 'Rejection reason is mandatory.');
    END IF;
    IF v_dec = 'APPROVED' AND NOT p_allow_self_approve AND p_actor_id IS NOT NULL AND v_appt.host_user_id IS NOT NULL AND v_appt.host_user_id = p_actor_id THEN
        RETURN jsonb_build_object('success', FALSE, 'detail', 'Host cannot self-approve this visitor appointment.');
    END IF;

    UPDATE public.visitor_appointments
    SET status = v_dec,
        approved_by_name = p_decided_by_name,
        approved_at = NOW(),
        rejection_reason = CASE WHEN v_dec = 'REJECTED' THEN v_clean_reason ELSE NULL END,
        updated_at = NOW()
    WHERE id = p_appointment_id AND institute_id = p_institute_id;

    RETURN jsonb_build_object('success', TRUE, 'status', v_dec);
END;
$$;

-- ----------------------------------------------------------------------------
-- 7. Maker-Checker Governance SPs: Fee Concessions, Fee Refunds, Hostel Concessions,
--    Message Queue, Maintenance Cost Approval, Safety Sign-Off
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_apply_student_concession(uuid, uuid, uuid, text, numeric, text, uuid, text);
CREATE OR REPLACE FUNCTION public.fn_apply_student_concession(
    p_institute_id uuid,
    p_student_id uuid,
    p_invoice_id uuid,
    p_concession_type text,
    p_amount numeric,
    p_reason text,
    p_user_id uuid DEFAULT NULL::uuid,
    p_user_name text DEFAULT 'Admin'::text,
    p_require_approval boolean DEFAULT FALSE
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_conc_id UUID;
    v_inv_id UUID := p_invoice_id;
    v_status TEXT := CASE WHEN COALESCE(p_require_approval, FALSE) THEN 'PENDING' ELSE 'APPROVED' END;
BEGIN
    IF p_amount IS NULL OR p_amount <= 0 THEN
        RETURN jsonb_build_object('success', false, 'message', 'Concession amount must be greater than zero');
    END IF;

    IF v_inv_id IS NULL THEN
        SELECT id INTO v_inv_id
        FROM public.student_fee_invoices
        WHERE student_id = p_student_id AND institute_id = p_institute_id AND balance_amount > 0
        ORDER BY due_date ASC LIMIT 1;
    END IF;

    INSERT INTO public.student_fee_concessions (
        institute_id, student_id, invoice_id, concession_type, amount, reason,
        status, requested_by, approved_by, approved_at
    ) VALUES (
        p_institute_id, p_student_id, v_inv_id, p_concession_type, p_amount, p_reason,
        v_status, p_user_id,
        CASE WHEN v_status = 'APPROVED' THEN p_user_id ELSE NULL END,
        CASE WHEN v_status = 'APPROVED' THEN NOW() ELSE NULL END
    ) RETURNING id INTO v_conc_id;

    IF v_status = 'APPROVED' AND v_inv_id IS NOT NULL THEN
        UPDATE public.student_fee_invoices
        SET concession_amount = concession_amount + p_amount,
            total_billed = GREATEST(0.0, total_billed - p_amount),
            balance_amount = GREATEST(0.0, GREATEST(0.0, total_billed - p_amount) - paid_amount),
            status = CASE
                WHEN paid_amount >= GREATEST(0.0, total_billed - p_amount) AND GREATEST(0.0, total_billed - p_amount) > 0 THEN 'Paid'
                WHEN GREATEST(0.0, GREATEST(0.0, total_billed - p_amount) - paid_amount) = 0.0 THEN 'Paid'
                WHEN paid_amount > 0 THEN 'Partial'
                ELSE status
            END,
            updated_at = NOW()
        WHERE id = v_inv_id AND institute_id = p_institute_id;

        INSERT INTO public.student_fee_audit_logs (
            institute_id, student_id, entity_type, entity_id, action,
            description, amount, performed_by_id, performed_by_name
        ) VALUES (
            p_institute_id, p_student_id, 'CONCESSION', v_conc_id, 'CONCESSION_APPLIED',
            'Applied ' || p_concession_type || ' of INR ' || TO_CHAR(p_amount, 'FM99,99,990.00'),
            p_amount, p_user_id, p_user_name
        );
    ELSIF v_status = 'PENDING' THEN
        INSERT INTO public.student_fee_audit_logs (
            institute_id, student_id, entity_type, entity_id, action,
            description, amount, performed_by_id, performed_by_name
        ) VALUES (
            p_institute_id, p_student_id, 'CONCESSION', v_conc_id, 'CONCESSION_REQUESTED',
            'Submitted concession request (' || p_concession_type || ') for INR ' || TO_CHAR(p_amount, 'FM99,99,990.00'),
            p_amount, p_user_id, p_user_name
        );
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'concession_id', v_conc_id,
        'status', v_status,
        'message', CASE WHEN v_status = 'PENDING' THEN 'Fee concession submitted for approval' ELSE 'Fee concession applied successfully' END
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_decide_student_fee_concession(
    p_institute_id UUID,
    p_concession_id UUID,
    p_action TEXT,
    p_actor_id UUID,
    p_reason TEXT DEFAULT NULL,
    p_allow_self_approve BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_c RECORD;
    v_act TEXT := UPPER(TRIM(COALESCE(p_action, '')));
    v_clean TEXT := NULLIF(TRIM(COALESCE(p_reason, '')), '');
    v_actor_name TEXT;
BEGIN
    SELECT * INTO v_c FROM public.student_fee_concessions WHERE id = p_concession_id AND institute_id = p_institute_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Concession record not found');
    END IF;
    IF UPPER(COALESCE(v_c.status, '')) <> 'PENDING' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Concession is already ' || v_c.status);
    END IF;

    SELECT COALESCE(full_name, 'Finance Approver') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id LIMIT 1;

    IF v_act IN ('APPROVE', 'APPROVED') THEN
        IF NOT p_allow_self_approve AND v_c.requested_by IS NOT NULL AND v_c.requested_by = p_actor_id THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Requester cannot self-approve their own fee concession');
        END IF;

        UPDATE public.student_fee_concessions
        SET status = 'APPROVED', approved_by = p_actor_id, approved_at = NOW()
        WHERE id = p_concession_id;

        IF v_c.invoice_id IS NOT NULL THEN
            UPDATE public.student_fee_invoices
            SET concession_amount = concession_amount + v_c.amount,
                total_billed = GREATEST(0.0, total_billed - v_c.amount),
                balance_amount = GREATEST(0.0, GREATEST(0.0, total_billed - v_c.amount) - paid_amount),
                status = CASE
                    WHEN paid_amount >= GREATEST(0.0, total_billed - v_c.amount) AND GREATEST(0.0, total_billed - v_c.amount) > 0 THEN 'Paid'
                    WHEN GREATEST(0.0, GREATEST(0.0, total_billed - v_c.amount) - paid_amount) = 0.0 THEN 'Paid'
                    WHEN paid_amount > 0 THEN 'Partial'
                    ELSE status
                END,
                updated_at = NOW()
            WHERE id = v_c.invoice_id AND institute_id = p_institute_id;
        END IF;

        INSERT INTO public.student_fee_audit_logs (
            institute_id, student_id, entity_type, entity_id, action, description, amount, performed_by_id, performed_by_name
        ) VALUES (
            p_institute_id, v_c.student_id, 'CONCESSION', p_concession_id, 'CONCESSION_APPROVED',
            'Approved ' || v_c.concession_type || ' of INR ' || TO_CHAR(v_c.amount, 'FM99,99,990.00'), v_c.amount, p_actor_id, v_actor_name
        );

        RETURN jsonb_build_object('success', TRUE, 'status', 'APPROVED', 'concession_id', p_concession_id::TEXT);
    ELSIF v_act IN ('REJECT', 'REJECTED') THEN
        IF v_clean IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is mandatory');
        END IF;
        UPDATE public.student_fee_concessions
        SET status = 'REJECTED', approved_by = p_actor_id, approved_at = NOW(), rejection_reason = v_clean
        WHERE id = p_concession_id;

        INSERT INTO public.student_fee_audit_logs (
            institute_id, student_id, entity_type, entity_id, action, description, amount, performed_by_id, performed_by_name
        ) VALUES (
            p_institute_id, v_c.student_id, 'CONCESSION', p_concession_id, 'CONCESSION_REJECTED',
            'Rejected concession: ' || v_clean, v_c.amount, p_actor_id, v_actor_name
        );

        RETURN jsonb_build_object('success', TRUE, 'status', 'REJECTED', 'concession_id', p_concession_id::TEXT);
    END IF;
    RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Invalid action');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_execute_student_fee_refund_ledger(
    p_institute_id UUID,
    p_refund_id UUID,
    p_actor_id UUID,
    p_actor_name TEXT,
    p_actor_email TEXT,
    p_actor_role TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_rf RECORD;
    v_remaining NUMERIC(12,2);
    v_deduct NUMERIC(12,2) := 0.0;
    r_pay RECORD;
    r_inv RECORD;
    v_new_paid NUMERIC(12,2);
    v_new_bal NUMERIC(12,2);
    v_new_status TEXT;
BEGIN
    SELECT * INTO v_rf FROM public.student_fee_refunds WHERE id = p_refund_id AND institute_id = p_institute_id;
    IF NOT FOUND THEN RETURN; END IF;
    v_remaining := v_rf.amount;

    IF v_rf.payment_id IS NOT NULL THEN
        SELECT id, amount_paid, invoice_id INTO r_pay
        FROM public.student_fee_payments
        WHERE id = v_rf.payment_id AND institute_id = p_institute_id;
        IF r_pay.id IS NOT NULL THEN
            IF r_pay.amount_paid <= v_rf.amount THEN
                UPDATE public.student_fee_payments
                SET status = 'REFUNDED', status_remarks = 'Refunded: ' || COALESCE(v_rf.reason, 'Refund'), status_updated_by = p_actor_id, status_updated_at = NOW(), updated_at = NOW()
                WHERE id = r_pay.id;
                v_deduct := r_pay.amount_paid;
            ELSE
                UPDATE public.student_fee_payments
                SET amount_paid = amount_paid - v_rf.amount, status_remarks = 'Partially refunded INR ' || v_rf.amount, status_updated_by = p_actor_id, status_updated_at = NOW(), updated_at = NOW()
                WHERE id = r_pay.id;
                v_deduct := v_rf.amount;
            END IF;
            IF r_pay.invoice_id IS NOT NULL THEN
                UPDATE public.student_fee_invoices
                SET paid_amount = GREATEST(0.0, paid_amount - v_deduct),
                    balance_amount = GREATEST(0.0, total_billed - GREATEST(0.0, paid_amount - v_deduct)),
                    status = CASE WHEN GREATEST(0.0, paid_amount - v_deduct) >= total_billed THEN 'Paid' WHEN GREATEST(0.0, paid_amount - v_deduct) > 0 THEN 'Partial' ELSE 'Pending' END,
                    updated_at = NOW()
                WHERE id = r_pay.invoice_id AND institute_id = p_institute_id;
            END IF;
            v_remaining := v_remaining - v_deduct;
        END IF;
    END IF;

    IF v_rf.invoice_id IS NOT NULL AND v_remaining > 0.0 THEN
        SELECT id, total_billed, paid_amount INTO r_inv FROM public.student_fee_invoices WHERE id = v_rf.invoice_id AND institute_id = p_institute_id;
        IF r_inv.id IS NOT NULL AND r_inv.paid_amount > 0.0 THEN
            v_deduct := LEAST(r_inv.paid_amount, v_remaining);
            v_new_paid := r_inv.paid_amount - v_deduct;
            v_new_bal := GREATEST(0.0, r_inv.total_billed - v_new_paid);
            v_new_status := CASE WHEN v_new_paid >= r_inv.total_billed THEN 'Paid' WHEN v_new_paid > 0.0 THEN 'Partial' ELSE 'Pending' END;
            UPDATE public.student_fee_invoices SET paid_amount = v_new_paid, balance_amount = v_new_bal, status = v_new_status, updated_at = NOW() WHERE id = r_inv.id;
            v_remaining := v_remaining - v_deduct;
        END IF;
    END IF;

    IF v_remaining > 0.0 THEN
        FOR r_pay IN SELECT id, amount_paid FROM public.student_fee_payments
            WHERE student_id = v_rf.student_id AND institute_id = p_institute_id AND invoice_id IS NULL
              AND (status IS NULL OR status IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS'))
            ORDER BY created_at DESC
        LOOP
            IF r_pay.amount_paid <= v_remaining THEN
                UPDATE public.student_fee_payments SET status = 'REFUNDED', status_remarks = 'Refunded (Ref: ' || v_rf.refund_number || ')', status_updated_by = p_actor_id, status_updated_at = NOW(), updated_at = NOW() WHERE id = r_pay.id;
                v_deduct := r_pay.amount_paid;
            ELSE
                UPDATE public.student_fee_payments SET amount_paid = amount_paid - v_remaining, status_remarks = 'Partially refunded (Ref: ' || v_rf.refund_number || ')', status_updated_by = p_actor_id, status_updated_at = NOW(), updated_at = NOW() WHERE id = r_pay.id;
                v_deduct := v_remaining;
            END IF;
            v_remaining := v_remaining - v_deduct;
            EXIT WHEN v_remaining <= 0.0;
        END LOOP;
    END IF;

    IF v_remaining > 0.0 THEN
        FOR r_inv IN SELECT id, total_billed, paid_amount FROM public.student_fee_invoices
            WHERE student_id = v_rf.student_id AND institute_id = p_institute_id AND paid_amount > total_billed ORDER BY created_at DESC
        LOOP
            v_deduct := LEAST(r_inv.paid_amount - r_inv.total_billed, v_remaining);
            IF v_deduct <= 0.0 THEN v_deduct := LEAST(r_inv.paid_amount, v_remaining); END IF;
            v_new_paid := r_inv.paid_amount - v_deduct;
            v_new_bal := GREATEST(0.0, r_inv.total_billed - v_new_paid);
            v_new_status := CASE WHEN v_new_paid >= r_inv.total_billed THEN 'Paid' WHEN v_new_paid > 0.0 THEN 'Partial' ELSE 'Pending' END;
            UPDATE public.student_fee_invoices SET paid_amount = v_new_paid, balance_amount = v_new_bal, status = v_new_status, updated_at = NOW() WHERE id = r_inv.id;
            v_remaining := v_remaining - v_deduct;
            EXIT WHEN v_remaining <= 0.0;
        END LOOP;
    END IF;

    INSERT INTO public.student_fee_audit_logs (
        institute_id, student_id, entity_type, entity_id, action, description, old_status, new_status, amount,
        performed_by_id, performed_by_name, performed_by_email, performed_by_role, metadata, created_at
    ) VALUES (
        p_institute_id, v_rf.student_id, 'REFUND', p_refund_id, 'REFUND_PROCESSED',
        'Fee refund of INR ' || TO_CHAR(v_rf.amount, 'FM99,99,990.00') || ' processed (' || COALESCE(v_rf.refund_mode, 'Bank Transfer') || '). Voucher: ' || v_rf.refund_number,
        'OVERPAID', 'REFUNDED', v_rf.amount, p_actor_id, COALESCE(p_actor_name, 'Finance Officer'), p_actor_email, COALESCE(p_actor_role, 'Finance Officer'),
        jsonb_build_object('refund_number', v_rf.refund_number, 'refund_mode', v_rf.refund_mode), NOW()
    );
END;
$$;

DROP FUNCTION IF EXISTS public.fn_refund_student_fee(uuid, uuid, numeric, text, text, text, uuid, uuid, uuid, text, text);
CREATE OR REPLACE FUNCTION public.fn_refund_student_fee(
    p_institute_id uuid,
    p_student_id uuid,
    p_amount numeric,
    p_refund_mode text DEFAULT 'Bank Transfer'::text,
    p_reference_number text DEFAULT NULL::text,
    p_reason text DEFAULT 'Excess fee overpayment refund'::text,
    p_invoice_id uuid DEFAULT NULL::uuid,
    p_payment_id uuid DEFAULT NULL::uuid,
    p_user_id uuid DEFAULT NULL::uuid,
    p_user_name text DEFAULT 'Finance Officer'::text,
    p_user_role text DEFAULT 'Finance Officer'::text,
    p_require_approval boolean DEFAULT FALSE
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_seq INT := 0;
    v_ref_num TEXT;
    v_ref_id UUID;
    r_user RECORD;
    v_total_paid NUMERIC(12,2) := 0.0;
    v_total_billed NUMERIC(12,2) := 0.0;
    v_advance NUMERIC(12,2) := 0.0;
    v_user_name TEXT := p_user_name;
    v_user_email TEXT := NULL;
    v_user_role TEXT := p_user_role;
    v_status TEXT := CASE WHEN COALESCE(p_require_approval, FALSE) THEN 'PENDING' ELSE 'COMPLETED' END;
BEGIN
    IF p_amount <= 0.0 THEN
        RETURN jsonb_build_object('success', false, 'message', 'Refund amount must be greater than zero');
    END IF;

    IF p_user_id IS NOT NULL THEN
        SELECT full_name, email, role INTO r_user FROM public.profiles WHERE id = p_user_id;
        v_user_name := COALESCE(NULLIF(r_user.full_name, ''), v_user_name);
        v_user_email := r_user.email;
        v_user_role := COALESCE(NULLIF(r_user.role, ''), v_user_role);
    END IF;

    SELECT COALESCE(SUM(i.total_billed), 0.0),
           COALESCE(SUM(i.paid_amount), 0.0) + COALESCE((
               SELECT SUM(pay.amount_paid) FROM public.student_fee_payments pay
               WHERE pay.student_id = p_student_id AND pay.institute_id = p_institute_id AND pay.invoice_id IS NULL
                 AND (pay.status IS NULL OR pay.status IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS'))
           ), 0.0)
    INTO v_total_billed, v_total_paid
    FROM public.student_fee_invoices i
    WHERE i.student_id = p_student_id AND i.institute_id = p_institute_id;

    v_advance := GREATEST(0.0, v_total_paid - v_total_billed);
    IF p_invoice_id IS NULL AND p_payment_id IS NULL THEN
        IF v_advance <= 0.0 THEN
            RETURN jsonb_build_object('success', false, 'message', 'This student has no advance credit or overpayment surplus balance to refund.');
        END IF;
        IF p_amount > v_advance THEN
            RETURN jsonb_build_object('success', false, 'message', 'Refund amount cannot exceed available advance credit of INR ' || TO_CHAR(v_advance, 'FM99,99,999.00'));
        END IF;
    END IF;

    SELECT COUNT(*) + 1 INTO v_seq FROM public.student_fee_refunds WHERE institute_id = p_institute_id;
    v_ref_num := 'REF-' || TO_CHAR(NOW(), 'YYYY') || '-' || LPAD(v_seq::text, 5, '0');

    INSERT INTO public.student_fee_refunds (
        institute_id, student_id, invoice_id, payment_id, refund_number,
        amount, refund_mode, reference_number, reason,
        refunded_by, refunded_by_name, requested_by, approved_by, approved_at, status, created_at
    ) VALUES (
        p_institute_id, p_student_id, p_invoice_id, p_payment_id, v_ref_num,
        p_amount, COALESCE(p_refund_mode, 'Bank Transfer'), p_reference_number,
        COALESCE(p_reason, 'Overpayment refund'),
        p_user_id, COALESCE(v_user_name, 'Finance Officer'), p_user_id,
        CASE WHEN v_status = 'COMPLETED' THEN p_user_id ELSE NULL END,
        CASE WHEN v_status = 'COMPLETED' THEN NOW() ELSE NULL END,
        v_status, NOW()
    ) RETURNING id INTO v_ref_id;

    IF v_status = 'COMPLETED' THEN
        PERFORM public.fn_execute_student_fee_refund_ledger(p_institute_id, v_ref_id, p_user_id, v_user_name, v_user_email, v_user_role);
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'refund_id', v_ref_id,
        'refund_number', v_ref_num,
        'status', v_status,
        'message', CASE WHEN v_status = 'PENDING' THEN 'Fee refund request submitted for approval' ELSE 'Fee refund processed successfully' END
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_decide_student_fee_refund(
    p_institute_id UUID,
    p_refund_id UUID,
    p_action TEXT,
    p_actor_id UUID,
    p_reason TEXT DEFAULT NULL,
    p_allow_self_approve BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_rf RECORD;
    v_act TEXT := UPPER(TRIM(COALESCE(p_action, '')));
    v_clean TEXT := NULLIF(TRIM(COALESCE(p_reason, '')), '');
    r_user RECORD;
BEGIN
    SELECT * INTO v_rf FROM public.student_fee_refunds WHERE id = p_refund_id AND institute_id = p_institute_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Refund request not found');
    END IF;
    IF UPPER(COALESCE(v_rf.status, '')) NOT IN ('PENDING', 'PENDING_APPROVAL') THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Refund is already ' || v_rf.status);
    END IF;

    SELECT full_name, email, role INTO r_user FROM public.profiles WHERE id = p_actor_id LIMIT 1;

    IF v_act IN ('APPROVE', 'APPROVED') THEN
        IF NOT p_allow_self_approve AND v_rf.requested_by IS NOT NULL AND v_rf.requested_by = p_actor_id THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Requester cannot self-approve their own fee refund');
        END IF;
        UPDATE public.student_fee_refunds
        SET status = 'COMPLETED', approved_by = p_actor_id, approved_at = NOW(), refunded_by = p_actor_id,
            refunded_by_name = COALESCE(r_user.full_name, refunded_by_name)
        WHERE id = p_refund_id;
        PERFORM public.fn_execute_student_fee_refund_ledger(p_institute_id, p_refund_id, p_actor_id, r_user.full_name, r_user.email, r_user.role);
        RETURN jsonb_build_object('success', TRUE, 'status', 'COMPLETED', 'refund_id', p_refund_id::TEXT, 'refund_number', v_rf.refund_number);
    ELSIF v_act IN ('REJECT', 'REJECTED') THEN
        IF v_clean IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is mandatory');
        END IF;
        UPDATE public.student_fee_refunds
        SET status = 'REJECTED', approved_by = p_actor_id, approved_at = NOW(), rejection_reason = v_clean
        WHERE id = p_refund_id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'REJECTED', 'refund_id', p_refund_id::TEXT);
    END IF;
    RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Invalid action');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_hostel_apply_concession(p_institute_id uuid, p_user_id uuid, p_data jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_student_id UUID := (p_data->>'student_id')::UUID;
    v_invoice_id UUID := NULLIF(p_data->>'invoice_id', '')::UUID;
    v_concession_amount NUMERIC(12,2) := COALESCE((p_data->>'concession_amount')::NUMERIC, (p_data->>'concession_value')::NUMERIC, (p_data->>'amount')::NUMERIC, 0.00);
    v_reason VARCHAR := COALESCE(p_data->>'reason', 'Special Hostel Merit Concession');
    v_notes TEXT := p_data->>'notes';
    v_req_appr BOOLEAN := COALESCE((p_data->>'require_approval')::BOOLEAN, FALSE);
    v_status TEXT := CASE WHEN v_req_appr THEN 'PENDING' ELSE 'APPROVED' END;
    v_concession_id UUID;
    v_user_name VARCHAR := 'Admin';
    v_cur_balance NUMERIC(12,2) := 0;
BEGIN
    IF v_concession_amount <= 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Concession amount must be greater than zero.');
    END IF;
    SELECT COALESCE(full_name, 'Admin') INTO v_user_name FROM public.profiles WHERE id = p_user_id;

    INSERT INTO public.hostel_concessions (
        institute_id, student_id, invoice_id, concession_type,
        concession_value, concession_amount, reason, notes,
        status, requested_by, approved_by, approved_by_name, applied_at
    ) VALUES (
        p_institute_id, v_student_id, v_invoice_id, COALESCE(p_data->>'concession_type', 'FIXED'),
        v_concession_amount, v_concession_amount, v_reason, v_notes,
        v_status, p_user_id,
        CASE WHEN v_status = 'APPROVED' THEN p_user_id ELSE NULL END,
        CASE WHEN v_status = 'APPROVED' THEN v_user_name ELSE NULL END,
        NOW()
    ) RETURNING id INTO v_concession_id;

    IF v_status = 'APPROVED' THEN
        IF v_invoice_id IS NOT NULL THEN
            UPDATE public.hostel_invoices
            SET discount_amount = discount_amount + v_concession_amount,
                net_amount = GREATEST(0, net_amount - v_concession_amount),
                balance_amount = GREATEST(0, balance_amount - v_concession_amount),
                status = CASE WHEN GREATEST(0, balance_amount - v_concession_amount) = 0 THEN 'PAID' ELSE status END,
                updated_at = NOW()
            WHERE id = v_invoice_id;
        END IF;

        SELECT COALESCE(running_balance, 0) INTO v_cur_balance
        FROM public.hostel_fee_ledger WHERE institute_id = p_institute_id AND student_id = v_student_id
        ORDER BY transaction_date DESC, created_at DESC LIMIT 1;
        v_cur_balance := GREATEST(0, v_cur_balance - v_concession_amount);

        INSERT INTO public.hostel_fee_ledger (
            institute_id, student_id, entry_type, reference_id, reference_number,
            debit, credit, running_balance, description, transaction_date, created_by
        ) VALUES (
            p_institute_id, v_student_id, 'CONCESSION', v_concession_id, 'CONC-' || TO_CHAR(NOW(), 'YYYYMMDD'),
            0.00, v_concession_amount, v_cur_balance,
            'Hostel Fee Concession Applied: ' || v_reason || ' (INR ' || v_concession_amount || ')',
            NOW(), p_user_id
        );

        UPDATE public.hostel_student_accounts
        SET total_concession = total_concession + v_concession_amount,
            total_due = GREATEST(0, total_due - v_concession_amount),
            updated_at = NOW()
        WHERE institute_id = p_institute_id AND student_id = v_student_id;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'status', v_status,
        'message', CASE WHEN v_status = 'PENDING' THEN 'Hostel concession submitted for approval' ELSE 'Concession applied successfully' END,
        'concession_id', v_concession_id
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_decide_hostel_concession(
    p_institute_id UUID,
    p_concession_id UUID,
    p_action TEXT,
    p_actor_id UUID,
    p_reason TEXT DEFAULT NULL,
    p_allow_self_approve BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_hc RECORD;
    v_act TEXT := UPPER(TRIM(COALESCE(p_action, '')));
    v_clean TEXT := NULLIF(TRIM(COALESCE(p_reason, '')), '');
    v_actor_name TEXT := 'Admin';
    v_cur_balance NUMERIC(12,2) := 0;
BEGIN
    SELECT * INTO v_hc FROM public.hostel_concessions WHERE id = p_concession_id AND institute_id = p_institute_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Hostel concession not found');
    END IF;
    IF UPPER(COALESCE(v_hc.status, '')) <> 'PENDING' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Concession already processed (' || v_hc.status || ')');
    END IF;
    SELECT COALESCE(full_name, 'Admin') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;

    IF v_act IN ('APPROVE', 'APPROVED') THEN
        IF NOT p_allow_self_approve AND v_hc.requested_by IS NOT NULL AND v_hc.requested_by = p_actor_id THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Requester cannot self-approve their own hostel concession');
        END IF;
        UPDATE public.hostel_concessions
        SET status = 'APPROVED', approved_by = p_actor_id, approved_by_name = v_actor_name, applied_at = NOW()
        WHERE id = p_concession_id;

        IF v_hc.invoice_id IS NOT NULL THEN
            UPDATE public.hostel_invoices
            SET discount_amount = discount_amount + v_hc.concession_amount,
                net_amount = GREATEST(0, net_amount - v_hc.concession_amount),
                balance_amount = GREATEST(0, balance_amount - v_hc.concession_amount),
                status = CASE WHEN GREATEST(0, balance_amount - v_hc.concession_amount) = 0 THEN 'PAID' ELSE status END,
                updated_at = NOW()
            WHERE id = v_hc.invoice_id;
        END IF;

        SELECT COALESCE(running_balance, 0) INTO v_cur_balance
        FROM public.hostel_fee_ledger WHERE institute_id = p_institute_id AND student_id = v_hc.student_id
        ORDER BY transaction_date DESC, created_at DESC LIMIT 1;
        v_cur_balance := GREATEST(0, v_cur_balance - v_hc.concession_amount);

        INSERT INTO public.hostel_fee_ledger (
            institute_id, student_id, entry_type, reference_id, reference_number,
            debit, credit, running_balance, description, transaction_date, created_by
        ) VALUES (
            p_institute_id, v_hc.student_id, 'CONCESSION', p_concession_id, 'CONC-' || TO_CHAR(NOW(), 'YYYYMMDD'),
            0.00, v_hc.concession_amount, v_cur_balance,
            'Hostel Fee Concession Approved: ' || v_hc.reason || ' (INR ' || v_hc.concession_amount || ')',
            NOW(), p_actor_id
        );

        UPDATE public.hostel_student_accounts
        SET total_concession = total_concession + v_hc.concession_amount,
            total_due = GREATEST(0, total_due - v_hc.concession_amount),
            updated_at = NOW()
        WHERE institute_id = p_institute_id AND student_id = v_hc.student_id;

        RETURN jsonb_build_object('success', TRUE, 'status', 'APPROVED', 'concession_id', p_concession_id::TEXT);
    ELSIF v_act IN ('REJECT', 'REJECTED') THEN
        IF v_clean IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is mandatory');
        END IF;
        UPDATE public.hostel_concessions
        SET status = 'REJECTED', approved_by = p_actor_id, approved_by_name = v_actor_name, rejection_reason = v_clean
        WHERE id = p_concession_id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'REJECTED', 'concession_id', p_concession_id::TEXT);
    END IF;
    RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Invalid action');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_mq_decide_message(
    p_institute_id UUID,
    p_queue_id UUID,
    p_actor_id UUID,
    p_action TEXT,
    p_reason TEXT DEFAULT NULL,
    p_allow_self_approve BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_msg RECORD;
    v_act TEXT := LOWER(TRIM(COALESCE(p_action, '')));
    v_clean_reason TEXT := NULLIF(TRIM(COALESCE(p_reason, '')), '');
    v_new_status TEXT;
BEGIN
    SELECT * INTO v_msg FROM public.communication_message_queue
    WHERE id = p_queue_id AND institute_id = p_institute_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Queued message not found');
    END IF;
    IF v_msg.status <> 'AWAITING_APPROVAL' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Message is not awaiting approval');
    END IF;

    IF v_act IN ('approve', 'approved') THEN
        IF NOT p_allow_self_approve AND v_msg.created_by IS NOT NULL AND v_msg.created_by = p_actor_id THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Requester cannot self-approve their own broadcast');
        END IF;
        v_new_status := CASE WHEN v_msg.scheduled_at > NOW() + INTERVAL '5 seconds' THEN 'SCHEDULED' ELSE 'QUEUED' END;
        UPDATE public.communication_message_queue
        SET status = v_new_status, approved_by = p_actor_id, approved_at = NOW(), updated_at = NOW()
        WHERE id = p_queue_id;
        INSERT INTO public.communication_delivery_events (queue_id, institute_id, event_type, title, description, actor_id)
        VALUES (p_queue_id, p_institute_id, 'QUEUED', 'Approved for Dispatch', COALESCE(v_clean_reason, 'Approved by administrator'), p_actor_id);
    ELSIF v_act IN ('reject', 'rejected') THEN
        IF v_clean_reason IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is mandatory');
        END IF;
        v_new_status := 'REJECTED';
        UPDATE public.communication_message_queue
        SET status = 'REJECTED', rejected_by = p_actor_id, rejected_at = NOW(), rejection_reason = v_clean_reason, updated_at = NOW()
        WHERE id = p_queue_id;
        INSERT INTO public.communication_delivery_events (queue_id, institute_id, event_type, title, description, actor_id)
        VALUES (p_queue_id, p_institute_id, 'CANCELLED', 'Broadcast Rejected', v_clean_reason, p_actor_id);
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Action must be approve or reject');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'queue_id', p_queue_id::TEXT, 'status', v_new_status, 'queue_code', v_msg.queue_code);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_maintenance_decide_cost_approval(
    p_institute_id UUID,
    p_request_id UUID,
    p_actor_id UUID,
    p_action TEXT,
    p_notes TEXT DEFAULT NULL,
    p_allow_self_approve BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_req RECORD;
    v_act TEXT := LOWER(TRIM(COALESCE(p_action, '')));
    v_clean TEXT := NULLIF(TRIM(COALESCE(p_notes, '')), '');
    v_target TEXT;
BEGIN
    SELECT * INTO v_req FROM public.maintenance_requests WHERE id = p_request_id AND institute_id = p_institute_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Maintenance request not found');
    END IF;
    IF v_act IN ('approve', 'approved') THEN
        IF NOT p_allow_self_approve AND COALESCE(v_req.updated_by, v_req.created_by) = p_actor_id THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Submitter cannot self-approve maintenance cost');
        END IF;
        v_target := 'APPROVED';
    ELSIF v_act IN ('reject', 'rejected') THEN
        IF v_clean IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is mandatory');
        END IF;
        v_target := 'REJECTED';
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Invalid action');
    END IF;

    UPDATE public.maintenance_requests
    SET approval_status = v_target,
        cost_approved_by = p_actor_id,
        cost_approved_at = NOW(),
        cost_approval_notes = COALESCE(v_clean, cost_approval_notes),
        status = CASE WHEN v_target = 'APPROVED' AND status = 'Pending Cost Approval' THEN 'Resolved' WHEN v_target = 'REJECTED' THEN 'In Progress' ELSE status END,
        updated_at = NOW()
    WHERE id = p_request_id;

    INSERT INTO public.maintenance_status_history (
        institute_id, request_id, from_status, to_status, changed_by_name, changed_by_user_id, remarks
    ) VALUES (
        p_institute_id, p_request_id, v_req.status, v_target, 'Approver', p_actor_id, COALESCE(v_clean, 'Cost approval: ' || v_target)
    );

    RETURN jsonb_build_object('success', TRUE, 'request_id', p_request_id::TEXT, 'approval_status', v_target);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_safety_sign_off_override(
    p_institute_id UUID,
    p_incident_id UUID,
    p_actor_id UUID,
    p_actor_name TEXT,
    p_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_inc RECORD;
    v_clean TEXT := NULLIF(TRIM(COALESCE(p_notes, '')), '');
BEGIN
    SELECT * INTO v_inc FROM public.safety_incidents WHERE id = p_incident_id AND institute_id = p_institute_id AND deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Safety incident not found');
    END IF;
    UPDATE public.safety_incidents
    SET override_signed_by = p_actor_id,
        override_signed_by_name = COALESCE(NULLIF(TRIM(p_actor_name), ''), 'Safety Supervisor'),
        override_signed_at = NOW(),
        sign_off_notes = COALESCE(v_clean, 'Supervisor signed off'),
        updated_at = NOW()
    WHERE id = p_incident_id;
    RETURN jsonb_build_object('success', TRUE, 'incident_id', p_incident_id::TEXT, 'signed_by', p_actor_name);
END;
$function$;

-- ----------------------------------------------------------------------------
-- 8. Student Self-Service SPs: Hostel Outings & Unified "My Requests" Tracker
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_student_get_hostel_outings(
    p_institute_id UUID,
    p_student_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_adm JSONB;
    v_items JSONB := '[]'::jsonb;
BEGIN
    SELECT to_jsonb(q) INTO v_adm
    FROM (
        SELECT ha.id::TEXT AS admission_id, ha.academic_year, ha.admission_status AS status,
               ha.hostel_id::TEXT, hal.room_id::TEXT, hal.bed_id::TEXT
        FROM public.hostel_admissions ha
        LEFT JOIN public.hostel_allocations hal ON hal.student_id = ha.student_id AND hal.institute_id = ha.institute_id AND hal.deleted_at IS NULL
        WHERE ha.student_id = p_student_id AND ha.institute_id = p_institute_id AND ha.deleted_at IS NULL
        ORDER BY ha.created_at DESC LIMIT 1
    ) q;

    SELECT COALESCE(jsonb_agg(to_jsonb(r) ORDER BY r.created_at DESC), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT hl.id::TEXT, hl.request_number, hl.request_type, hl.request_subtype,
               hl.reason, hl.destination, hl.start_at, hl.expected_return_at,
               hl.actual_exit_at, hl.actual_return_at, hl.status,
               hl.guardian_confirmation_required, hl.guardian_confirmed,
               hl.approved_by_name, hl.approval_remarks, hl.rejection_reason,
               hl.cancellation_reason, hl.created_at,
               gp.pass_number, gp.verification_token, gp.status AS gatepass_status
        FROM public.hostel_leave_outing_requests hl
        LEFT JOIN public.hostel_gate_passes gp ON gp.request_id = hl.id AND gp.status = 'ACTIVE'
        WHERE hl.student_id = p_student_id AND hl.institute_id = p_institute_id AND hl.deleted_at IS NULL
        ORDER BY hl.created_at DESC LIMIT 100
    ) r;

    RETURN jsonb_build_object(
        'has_hostel_admission', (v_adm IS NOT NULL),
        'admission', COALESCE(v_adm, '{}'::jsonb),
        'requests', v_items
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_student_get_my_requests(
    p_institute_id UUID,
    p_student_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_items JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item ORDER BY created_at DESC NULLS LAST), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT jsonb_build_object(
            'id', la.id::TEXT, 'domain', 'leave', 'domain_label', 'Leave Application',
            'code', COALESCE(la.request_code, 'LV'),
            'title', la.leave_type || ' (' || la.start_date::TEXT || ' to ' || la.end_date::TEXT || ')',
            'status', UPPER(COALESCE(la.status, 'PENDING')),
            'remarks', COALESCE(la.rejection_reason, la.remarks, la.reason),
            'created_at', la.created_at,
            'route', '/student/leave-application?id=' || la.id::TEXT
        ) AS item, la.created_at
        FROM public.leave_applications la
        WHERE la.applicant_id = p_student_id AND la.institute_id = p_institute_id

        UNION ALL
        SELECT jsonb_build_object(
            'id', ac.id::TEXT, 'domain', 'attendance_correction', 'domain_label', 'Attendance Correction',
            'code', ac.request_code,
            'title', ac.attendance_date::TEXT || ' (' || ac.requested_status || ')',
            'status', UPPER(COALESCE(ac.status, 'PENDING')),
            'remarks', COALESCE(ac.admin_remarks, ac.reason),
            'created_at', ac.created_at,
            'route', '/student/attendance'
        ) AS item, ac.created_at
        FROM public.attendance_correction_requests ac
        WHERE ac.student_id = p_student_id AND ac.institute_id = p_institute_id

        UNION ALL
        SELECT jsonb_build_object(
            'id', tcr.id::TEXT, 'domain', 'transport_change', 'domain_label', 'Transport Change',
            'code', 'TRN',
            'title', COALESCE(tr.route_name, 'Route Change') || ' (from ' || tcr.effective_from::TEXT || ')',
            'status', UPPER(COALESCE(tcr.status, 'SUBMITTED')),
            'remarks', COALESCE(tcr.review_remarks, tcr.reason),
            'created_at', tcr.created_at,
            'route', '/student/transport'
        ) AS item, tcr.created_at
        FROM public.student_transport_change_requests tcr
        LEFT JOIN public.transport_routes tr ON tr.id = tcr.requested_route_id
        WHERE tcr.student_id = p_student_id AND tcr.institute_id = p_institute_id

        UNION ALL
        SELECT jsonb_build_object(
            'id', lr.id::TEXT, 'domain', 'library_request', 'domain_label', 'Library Request',
            'code', 'LIB',
            'title', lr.title,
            'status', UPPER(COALESCE(NULLIF(lr.approval_status, 'NOT_REQUIRED'), lr.status, 'PENDING')),
            'remarks', COALESCE(lr.approval_comments, lr.reason),
            'created_at', lr.created_at,
            'route', '/student/library'
        ) AS item, lr.created_at
        FROM public.library_requests lr
        WHERE COALESCE(lr.requester_user_id, lr.student_id) = p_student_id AND lr.institute_id = p_institute_id

        UNION ALL
        SELECT jsonb_build_object(
            'id', rv.id::TEXT, 'domain', 'revaluation', 'domain_label', 'Result Revaluation',
            'code', rv.request_no,
            'title', rv.subject_name || ' (' || rv.request_type || ')',
            'status', UPPER(COALESCE(rv.status, 'SUBMITTED')),
            'remarks', COALESCE(NULLIF(rv.reviewer_remarks, ''), rv.reason),
            'created_at', rv.submitted_at,
            'route', '/student/results?tab=4'
        ) AS item, rv.submitted_at AS created_at
        FROM public.ra_revaluation_requests rv
        WHERE rv.student_id = p_student_id AND rv.institute_id = p_institute_id

        UNION ALL
        SELECT jsonb_build_object(
            'id', hl.id::TEXT, 'domain', 'hostel_outing', 'domain_label', 'Hostel Outing',
            'code', hl.request_number,
            'title', hl.request_type || ' — ' || hl.destination,
            'status', UPPER(COALESCE(hl.status, 'PENDING')),
            'remarks', COALESCE(hl.rejection_reason, hl.approval_remarks, hl.reason),
            'created_at', hl.created_at,
            'route', '/student/hostel'
        ) AS item, hl.created_at
        FROM public.hostel_leave_outing_requests hl
        WHERE hl.student_id = p_student_id AND hl.institute_id = p_institute_id AND hl.deleted_at IS NULL

        UNION ALL
        SELECT jsonb_build_object(
            'id', rr.id::TEXT, 'domain', 'xp_redemption', 'domain_label', 'XP Redemption',
            'code', 'XP',
            'title', COALESCE(rw.title, 'Reward') || ' (' || rr.xp_cost_total::TEXT || ' XP)',
            'status', UPPER(COALESCE(rr.status_code, 'PENDING_APPROVAL')),
            'remarks', COALESCE(rr.approval_notes, rr.delivery_reference),
            'created_at', rr.created_at,
            'route', '/student/achievements?tab=6'
        ) AS item, rr.created_at
        FROM public.xp_reward_redemptions rr
        LEFT JOIN public.xp_rewards rw ON rw.id = rr.reward_id
        WHERE rr.recipient_id = p_student_id AND rr.institute_id = p_institute_id
    ) q;

    RETURN jsonb_build_object('items', v_items, 'total', jsonb_array_length(v_items));
END;
$function$;

GRANT EXECUTE ON FUNCTION public.fn_platform_get_support_approvers() TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_get_support_session_meta(UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_admin_decide_support_session(UUID, UUID, UUID, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_resolve_notification_action_url(TEXT, UUID, TEXT, TEXT, TEXT, JSONB) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_get_pending_approvals_inbox(UUID, UUID, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_library_decide_request(UUID, UUID, BOOLEAN, UUID, TEXT, BOOLEAN, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_finance_decide_voucher(UUID, UUID, TEXT, UUID, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_process_leave_action(UUID, UUID, VARCHAR, UUID, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_approve_reject_notice(UUID, UUID, UUID, TEXT, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_visitors_decide_appointment(UUID, UUID, VARCHAR, TEXT, VARCHAR, BOOLEAN, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_apply_student_concession(UUID, UUID, UUID, TEXT, NUMERIC, TEXT, UUID, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_decide_student_fee_concession(UUID, UUID, TEXT, UUID, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_execute_student_fee_refund_ledger(UUID, UUID, UUID, TEXT, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_refund_student_fee(UUID, UUID, NUMERIC, TEXT, TEXT, TEXT, UUID, UUID, UUID, TEXT, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_decide_student_fee_refund(UUID, UUID, TEXT, UUID, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_hostel_apply_concession(UUID, UUID, JSONB) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_decide_hostel_concession(UUID, UUID, TEXT, UUID, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_mq_decide_message(UUID, UUID, UUID, TEXT, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_maintenance_decide_cost_approval(UUID, UUID, UUID, TEXT, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_safety_sign_off_override(UUID, UUID, UUID, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_student_get_hostel_outings(UUID, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_student_get_my_requests(UUID, UUID) TO service_role;

COMMIT;
