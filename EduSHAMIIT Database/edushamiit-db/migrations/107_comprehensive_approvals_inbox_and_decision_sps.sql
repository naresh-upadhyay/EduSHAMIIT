-- ============================================================================
-- Migration 107: Comprehensive Pending Approvals Inbox, Decision Stored Procedures
--                & Corrected Deep-Link Action URLs for EduSHAMIIT
-- ============================================================================
BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Upgrade fn_resolve_notification_action_url (fix /platform/data-backups,
--    /platform/modules?tab=3, /admin/finance?tab=4&id=, /admin/documents?doc_id=)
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
        IF v_ref_type IN ('platform_work_item', 'platform_work_comment', 'work_item') OR v_type IN ('work_assigned', 'work_updated', 'work_comment', 'work_approval') THEN
            RETURN '/platform/work/board' || CASE WHEN v_ref IS NOT NULL THEN '?item_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_calendar_event', 'platform_calendar_rsvp', 'schedule', 'calendar_event') OR v_type IN ('calendar_schedule', 'calendar_invite', 'calendar_rsvp') THEN
            RETURN '/platform/calendar' || CASE WHEN v_ref IS NOT NULL THEN '?event_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_message_thread', 'platform_message', 'message') OR v_type IN ('platform_message', 'message', 'direct_message') THEN
            RETURN '/platform/messages' || CASE WHEN v_ref IS NOT NULL THEN '?chat_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('module_request') OR v_type = 'module_request' THEN
            RETURN '/platform/modules?tab=3' || CASE WHEN v_ref IS NOT NULL THEN '&request_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('data_deletion_request') OR v_type = 'data_deletion' THEN
            RETURN '/platform/data-management/deletions' || CASE WHEN v_ref IS NOT NULL THEN '?request_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('backup_record') OR v_type = 'backup_failed' THEN
            RETURN '/platform/backups';
        ELSIF v_ref_type IN ('it_support_ticket', 'ticket', 'support_ticket') OR v_type IN ('ticket', 'support_ticket') THEN
            RETURN '/platform/tickets' || CASE WHEN v_ref IS NOT NULL THEN '?ticket_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('support_session', 'support_access_approval') THEN
            RETURN '/platform/support-sessions' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('institute', 'partner') THEN
            RETURN '/platform/institutes' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_announcement', 'announcement', 'notice') OR v_cat = 'announcement' THEN
            RETURN '/platform/announcements';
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

    -- Institute Admin / Staff routes
    IF v_ref_type IN ('group_message', 'direct_message', 'message') OR v_type IN ('message', 'direct_message', 'group_message') THEN
        RETURN '/admin/messaging' || CASE WHEN v_ref IS NOT NULL THEN '?chat_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('live_chat', 'live_chat_conversation') OR v_type = 'live_chat' THEN
        RETURN '/admin/live-chat' || CASE WHEN v_ref IS NOT NULL THEN '?conv_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('work_item', 'work_item_comment', 'work_approval', 'homework') OR v_type IN ('work_assigned', 'work_updated', 'work_comment', 'work_approval', 'homework') THEN
        RETURN '/admin/work' || CASE WHEN v_ref IS NOT NULL THEN '?item_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('schedule', 'calendar_event', 'schedule_participant') OR v_type IN ('calendar_schedule', 'calendar_invite', 'calendar_rsvp') THEN
        RETURN '/admin/calendar' || CASE WHEN v_ref IS NOT NULL THEN '?event_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('leave_application', 'leave') OR v_type IN ('leave_request', 'leave_decision') THEN
        RETURN '/admin/attendance?tab=2' || CASE WHEN v_ref IS NOT NULL THEN '&leave_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('document_approval', 'user_document', 'document') THEN
        RETURN '/admin/documents' || CASE WHEN v_ref IS NOT NULL THEN '?doc_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('hr_document', 'hr_policy', 'hr_acknowledgement') OR v_cat = 'hr' THEN
        RETURN '/admin/hr/policies' || CASE WHEN v_ref IS NOT NULL THEN '?policy_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('recruitment', 'candidate', 'interview', 'onboarding') THEN
        RETURN '/admin/hr/recruitment' || CASE WHEN v_ref IS NOT NULL THEN '?id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('space_booking', 'booking') THEN
        RETURN '/admin/space-booking' || CASE WHEN v_ref IS NOT NULL THEN '?booking_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('maintenance_request') THEN
        RETURN '/admin/maintenance' || CASE WHEN v_ref IS NOT NULL THEN '?request_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('hostel_leave_outing_request', 'hostel_outing', 'hostel_complaint', 'hostel_refund') THEN
        RETURN '/admin/hostel' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab ELSE CASE WHEN v_ref_type IN ('hostel_leave_outing_request', 'hostel_outing') THEN '?tab=outing' WHEN v_ref_type = 'hostel_refund' THEN '?tab=refunds' ELSE '' END END;
    ELSIF v_ref_type IN ('library_request', 'book_loan') THEN
        RETURN '/admin/library';
    ELSIF v_ref_type IN ('inventory_po', 'purchase_order') THEN
        RETURN '/admin/inventory' || CASE WHEN v_ref IS NOT NULL THEN '?po_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('visitor_appointment') THEN
        RETURN '/admin/visitors' || CASE WHEN v_ref IS NOT NULL THEN '?appointment_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('transport', 'route', 'trip', 'vehicle_live_alert') OR v_cat IN ('transport', 'trip_updates', 'delays', 'route_changes') THEN
        RETURN '/admin/vehicle-dashboard' || CASE WHEN v_ref IS NOT NULL THEN '?trip_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('notice', 'announcement') OR v_cat IN ('announcement', 'notice') OR v_type IN ('announcement', 'notice', 'notice_approval') THEN
        RETURN '/admin/notices' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('voucher', 'budget', 'salary_advance') OR v_type = 'voucher_approval' THEN
        RETURN '/admin/finance?tab=' || COALESCE(v_tab, '4') || CASE WHEN v_ref IS NOT NULL THEN '&id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('student_fee_invoice', 'payment_intent', 'fee') OR v_cat IN ('payments', 'finance') OR v_type IN ('fee_pending', 'fee_overdue', 'payment_received', 'payment_verification') THEN
        RETURN '/admin/fees' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab ELSE '' END || CASE WHEN v_ref IS NOT NULL THEN (CASE WHEN v_tab IS NOT NULL THEN '&id=' ELSE '?id=' END) || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('exam', 'exam_result') THEN
        RETURN '/admin/results-assessment' || CASE WHEN v_ref IS NOT NULL THEN '?examId=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('xp_transaction', 'xp_goal', 'xp_goal_milestone') OR v_type = 'xp_awarded' THEN
        RETURN '/admin/leaderboard' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab ELSE '?tab=approvals' END;
    ELSIF v_ref_type IN ('it_support_ticket', 'ticket') OR v_type IN ('ticket', 'support_ticket') THEN
        RETURN '/admin/tickets' || CASE WHEN v_ref IS NOT NULL THEN '?ticket_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('contact_query', 'website_enquiry') OR v_type IN ('contact_query', 'inquiry') THEN
        RETURN '/admin/parent-requests' || CASE WHEN v_ref IS NOT NULL THEN '?query_id=' || v_ref ELSE '' END;
    END IF;

    RETURN '/admin/alerts-notifications';
END;
$function$;

-- ----------------------------------------------------------------------------
-- 2. Upgrade fn_get_pending_approvals_inbox across BOTH Partner Platform &
--    Institute Admin scopes, covering every module with accurate action URLs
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
        -- 1. Support Sessions (Platform Console)
        SELECT jsonb_build_object(
            'id', s.id::TEXT,
            'domain', 'support_session',
            'domain_label', 'Support Access',
            'title', 'Support Access: ' || COALESCE(i.name, 'Institute'),
            'subtitle', COALESCE(s.reason, 'Sensitive support access request'),
            'requester_name', COALESCE(pu.full_name, pu.email, 'Staff'),
            'priority', 'high',
            'status', s.status,
            'institute_id', s.institute_id::TEXT,
            'created_at', s.created_at,
            'action_url', '/platform/support-sessions/' || s.id::TEXT
        ) AS item, s.created_at
        FROM public.support_sessions s
        LEFT JOIN public.institutes i ON i.id = s.institute_id
        LEFT JOIN public.platform_users pu ON pu.id = s.platform_user_id
        WHERE s.status = 'pending_approval'
          AND v_scope = 'platform'
          AND (v_partner_filter IS NULL OR i.partner_id = v_partner_filter)

        UNION ALL
        -- 2. Module Requests (Platform Console -> Tab 3)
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
        -- 3. DPDP Deletion Requests (Platform Console)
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
        -- 4. Platform Work Reviews (Partner Console -> /platform/work/board?item_id=...)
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
        -- 5. Leave Applications
        SELECT jsonb_build_object(
            'id', la.id::TEXT,
            'domain', 'leave_application',
            'domain_label', 'Leave Approval',
            'title', 'Leave (' || COALESCE(la.request_code, 'LV') || '): ' || la.leave_type,
            'subtitle', la.start_date::TEXT || ' to ' || la.end_date::TEXT || ' (' || COALESCE(la.billable_days, la.duration_days, 1) || 'd)',
            'requester_name', COALESCE(pr.full_name, 'Applicant'),
            'priority', 'normal',
            'status', la.status,
            'institute_id', la.institute_id::TEXT,
            'created_at', la.created_at,
            'action_url', CASE WHEN v_scope = 'platform' THEN '/platform/institutes/' || la.institute_id::TEXT ELSE '/admin/attendance?tab=2&leave_id=' || la.id::TEXT END
        ) AS item, la.created_at
        FROM public.leave_applications la
        LEFT JOIN public.profiles pr ON pr.id = la.applicant_id
        LEFT JOIN public.institutes i ON i.id = la.institute_id
        WHERE LOWER(COALESCE(la.status, '')) = 'pending'
          AND (
              (v_scope <> 'platform' AND (p_institute_id IS NULL OR la.institute_id = p_institute_id))
              OR (v_scope = 'platform' AND (v_partner_filter IS NULL OR i.partner_id = v_partner_filter))
          )

        UNION ALL
        -- 6. Notice Approvals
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
            'action_url', CASE WHEN v_scope = 'platform' THEN '/platform/announcements' ELSE '/admin/notices?notice_id=' || n.id::TEXT END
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
        -- 7. Finance Vouchers (Admin -> /admin/finance?tab=4&id=...)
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
            'action_url', CASE WHEN v_scope = 'platform' THEN '/platform/institutes/' || f.institute_id::TEXT ELSE '/admin/finance?tab=4&id=' || f.id::TEXT END
        ) AS item, f.created_at
        FROM public.finance_manual_entries f
        LEFT JOIN public.profiles pr ON pr.id = f.created_by
        LEFT JOIN public.institutes i ON i.id = f.institute_id
        WHERE LOWER(COALESCE(f.status, '')) = 'pending'
          AND (
              (v_scope <> 'platform' AND (p_institute_id IS NULL OR f.institute_id = p_institute_id))
              OR (v_scope = 'platform' AND (v_partner_filter IS NULL OR i.partner_id = v_partner_filter))
          )

        UNION ALL
        -- 8. HR Policies Pending Review (Institute Admin)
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
            'action_url', CASE WHEN v_scope = 'platform' THEN '/platform/institutes/' || hp.institute_id::TEXT ELSE '/admin/hr/policies?policy_id=' || hp.id::TEXT END
        ) AS item, COALESCE(hp.updated_at, hp.created_at) AS created_at
        FROM public.hr_policies hp
        LEFT JOIN public.profiles pr ON pr.id = hp.created_by
        LEFT JOIN public.institutes i ON i.id = hp.institute_id
        WHERE COALESCE(hp.is_deleted, FALSE) = FALSE
          AND hp.deleted_at IS NULL
          AND UPPER(COALESCE(hp.status, '')) = 'PENDING_REVIEW'
          AND (
              (v_scope <> 'platform' AND (p_institute_id IS NULL OR hp.institute_id = p_institute_id))
              OR (v_scope = 'platform' AND (v_partner_filter IS NULL OR i.partner_id = v_partner_filter))
          )

        UNION ALL
        -- 9. Institute Work Reviews (Admin -> /admin/work?item_id=...)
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
        -- 10. Document Approvals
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
            'action_url', CASE WHEN v_scope = 'platform' THEN '/platform/institutes/' || d.institute_id::TEXT ELSE '/admin/documents?doc_id=' || d.id::TEXT END,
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
        -- 11. Space Bookings Pending Approval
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
        -- 12. Calendar Schedule Approvals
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
            'action_url', '/admin/calendar?event_id=' || sc.id::TEXT
        ) AS item, sc.created_at
        FROM public.schedules sc
        LEFT JOIN public.profiles pr ON pr.id = sc.created_by
        WHERE sc.deleted_at IS NULL
          AND LOWER(COALESCE(sc.status, '')) IN ('pending_approval', 'pending')
          AND v_scope <> 'platform'
          AND (p_institute_id IS NULL OR sc.institute_id = p_institute_id)

        UNION ALL
        -- 13. XP Transactions & Milestones Pending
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
            'action_url', '/admin/leaderboard?tab=approvals'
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
            'action_url', '/admin/leaderboard?tab=3',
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
        -- 14. Inventory Purchase Orders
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
        -- 15. Hostel Leave & Outing Requests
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
        -- 16. Hostel Refund Requests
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
        -- 17. Visitor Appointments Awaiting Approval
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
        -- 18. Library Requests Pending Approval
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
    ) q;

    RETURN jsonb_build_object('items', v_items, 'total', jsonb_array_length(v_items));
END;
$function$;

-- ----------------------------------------------------------------------------
-- 3. Stored Procedure for Platform Work Item Transition (preserves notes &
--    notifies assignee/reporter)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_transition(
    p_item_id UUID,
    p_new_status TEXT,
    p_actor_id UUID DEFAULT NULL::uuid,
    p_partner_id UUID DEFAULT NULL::uuid,
    p_is_root BOOLEAN DEFAULT TRUE,
    p_notes TEXT DEFAULT NULL::text
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_res JSONB;
    v_item public.platform_work_items%ROWTYPE;
    v_actor_plat UUID := public.fn_resolve_platform_user_id(p_actor_id);
    v_actor_name TEXT;
    v_clean_notes TEXT := NULLIF(TRIM(COALESCE(p_notes, '')), '');
    v_target_user UUID;
BEGIN
    SELECT * INTO v_item
    FROM public.platform_work_items
    WHERE id = p_item_id
      AND deleted_at IS NULL
      AND (p_is_root OR partner_id = p_partner_id);
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found');
    END IF;

    v_res := public.fn_platform_compat_work_upsert_item(
        p_item_id,
        jsonb_build_object('status', p_new_status),
        p_actor_id,
        p_partner_id,
        p_is_root
    );

    IF COALESCE((v_res->>'success')::BOOLEAN, FALSE) IS NOT TRUE THEN
        RETURN v_res;
    END IF;

    SELECT full_name INTO v_actor_name FROM public.platform_users WHERE id = COALESCE(v_actor_plat, p_actor_id) LIMIT 1;

    IF v_clean_notes IS NOT NULL AND COALESCE(v_actor_plat, p_actor_id) IS NOT NULL THEN
        INSERT INTO public.platform_work_comments (work_item_id, author_id, comment)
        VALUES (
            p_item_id,
            COALESCE(v_actor_plat, p_actor_id),
            CASE
                WHEN LOWER(TRIM(COALESCE(p_new_status, ''))) IN ('in_progress', 'rejected') THEN '[Review Feedback] ' || v_clean_notes
                ELSE '[Review Approved] ' || v_clean_notes
            END
        );
    END IF;

    IF LOWER(COALESCE(v_item.status, '')) = 'in_review'
       AND LOWER(REPLACE(TRIM(COALESCE(p_new_status, '')), ' ', '_')) IN ('done', 'completed', 'resolved', 'in_progress') THEN
        v_target_user := COALESCE(v_item.assignee_id, v_item.reporter_id);
        IF v_target_user IS NOT NULL AND v_target_user <> COALESCE(v_actor_plat, p_actor_id) THEN
            PERFORM public.fn_emit_notification(
                v_item.target_institute_id,
                v_target_user,
                CASE
                    WHEN LOWER(REPLACE(TRIM(COALESCE(p_new_status, '')), ' ', '_')) IN ('done', 'completed', 'resolved')
                        THEN 'Work Approved: ' || COALESCE(v_item.item_code || ' ', '') || v_item.title
                    ELSE 'Changes Requested: ' || COALESCE(v_item.item_code || ' ', '') || v_item.title
                END,
                COALESCE(v_clean_notes, 'Status transitioned to ' || p_new_status || ' by ' || COALESCE(v_actor_name, 'Reviewer') || '.'),
                'work_approval',
                'Work Management',
                CASE WHEN LOWER(REPLACE(TRIM(COALESCE(p_new_status, '')), ' ', '_')) = 'in_progress' THEN 'high' ELSE 'normal' END,
                p_item_id,
                'platform_work_item',
                '/platform/work/board?item_id=' || p_item_id::TEXT,
                'platform',
                p_actor_id,
                v_actor_name,
                v_item.partner_id,
                jsonb_build_object('new_status', p_new_status),
                NULL
            );
        END IF;
    END IF;

    RETURN v_res;
END;
$function$;

-- ----------------------------------------------------------------------------
-- 4. Fix Voucher notification URL to point to /admin/finance?tab=4&id=...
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
BEGIN
    SELECT * INTO v_row
    FROM public.finance_manual_entries
    WHERE id = p_voucher_id AND institute_id = p_institute_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Financial voucher not found');
    END IF;

    IF v_act IN ('APPROVE', 'APPROVED') THEN
        IF v_row.created_by IS NOT NULL AND v_row.created_by = p_actor_id THEN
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
        approved_by = CASE WHEN v_new_status = 'Approved' THEN p_actor_id ELSE approved_by END,
        approved_at = CASE WHEN v_new_status = 'Approved' THEN NOW() ELSE approved_at END,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE id = p_voucher_id
    RETURNING * INTO v_row;

    IF v_row.created_by IS NOT NULL AND v_row.created_by <> p_actor_id THEN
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
-- 5. Stored Procedures for HR Policy, Calendar Schedule & Document Approvals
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
        IF NOT p_allow_self_approve AND v_pol.created_by IS NOT NULL AND v_pol.created_by = p_actor_id THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Policy author cannot approve their own policy submission.');
        END IF;
        v_target_status := 'APPROVED';
        UPDATE public.hr_policies
        SET status = 'APPROVED',
            approved_at = NOW(),
            approved_by = p_actor_id,
            approved_by_name = COALESCE(NULLIF(TRIM(p_actor_email), ''), 'Reviewer'),
            updated_at = NOW(),
            updated_by = p_actor_id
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
            updated_by = p_actor_id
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
        'PENDING_REVIEW', v_target_status, p_actor_id, p_actor_email, p_actor_role, v_clean_text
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
BEGIN
    SELECT * INTO v_sch FROM public.schedules WHERE id = p_schedule_id AND deleted_at IS NULL LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Schedule not found.');
    END IF;

    IF v_act = 'approve' THEN
        IF NOT p_allow_self_approve AND v_sch.created_by IS NOT NULL AND v_sch.created_by = p_actor_id THEN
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
        approved_by = p_actor_id,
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

    v_req_uid := COALESCE(v_pending.requester_id, v_pending.owner_id);
    IF v_act = 'approve' THEN
        IF NOT p_allow_self_approve AND v_req_uid IS NOT NULL AND v_req_uid = p_actor_id THEN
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
        approver_id = p_actor_id,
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

GRANT EXECUTE ON FUNCTION public.fn_resolve_notification_action_url(TEXT, UUID, TEXT, TEXT, TEXT, JSONB) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_get_pending_approvals_inbox(UUID, UUID, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_transition(UUID, TEXT, UUID, UUID, BOOLEAN, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_finance_decide_voucher(UUID, UUID, TEXT, UUID, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_hr_decide_policy(UUID, UUID, TEXT, UUID, TEXT, TEXT, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_calendar_decide_schedule(UUID, TEXT, UUID, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_decide_document_approval(TEXT, UUID, UUID, TEXT, TEXT, BOOLEAN) TO service_role;

COMMIT;
