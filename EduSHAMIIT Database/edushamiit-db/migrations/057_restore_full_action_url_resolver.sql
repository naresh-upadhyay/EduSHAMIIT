-- Migration 057: Restore full student/admin/platform routes in fn_resolve_notification_action_url
-- Preserves 055 student/parent/admin/platform routing while incorporating 056 fixes
-- (?tab=2&leave_id=, module_request, data_deletion_request, backup_record, hr_policy).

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
            RETURN '/platform/modules';
        ELSIF v_ref_type IN ('data_deletion_request', 'backup_record') OR v_type IN ('data_deletion', 'backup_failed') THEN
            RETURN '/platform/data-backups';
        ELSIF v_ref_type IN ('it_support_ticket', 'ticket', 'support_ticket') OR v_type IN ('ticket', 'support_ticket') THEN
            RETURN '/platform/tickets' || CASE WHEN v_ref IS NOT NULL THEN '?ticket_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('support_session', 'support_access_approval') THEN
            RETURN '/platform/support-sessions' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('institute', 'partner') THEN
            RETURN '/platform/institutes' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('leave_application', 'leave') OR v_type IN ('leave_request', 'leave_decision') THEN
            RETURN '/admin/attendance?tab=2' || CASE WHEN v_ref IS NOT NULL THEN '&leave_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_announcement', 'announcement') OR v_cat = 'announcement' THEN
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
    ELSIF v_ref_type IN ('document_approval', 'user_document') THEN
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
        RETURN '/admin/hostel' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab ELSE CASE WHEN v_ref_type IN ('hostel_leave_outing_request', 'hostel_outing') THEN '?tab=outing' ELSE '' END END;
    ELSIF v_ref_type IN ('library_request', 'book_loan') THEN
        RETURN '/admin/library';
    ELSIF v_ref_type IN ('transport', 'route', 'trip', 'vehicle_live_alert') OR v_cat IN ('transport', 'trip_updates', 'delays', 'route_changes') THEN
        RETURN '/admin/vehicle-dashboard' || CASE WHEN v_ref IS NOT NULL THEN '?trip_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('notice', 'announcement') OR v_cat IN ('announcement', 'notice') OR v_type IN ('announcement', 'notice', 'notice_approval') THEN
        RETURN '/admin/notices' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('student_fee_invoice', 'payment_intent', 'fee', 'voucher', 'budget', 'salary_advance') OR v_cat IN ('payments', 'finance') OR v_type IN ('fee_pending', 'fee_overdue', 'payment_received', 'payment_verification', 'voucher_approval') THEN
        RETURN '/admin/payments' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab ELSE '' END || CASE WHEN v_ref IS NOT NULL THEN (CASE WHEN v_tab IS NOT NULL THEN '&id=' ELSE '?id=' END) || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('exam', 'exam_result') THEN
        RETURN '/admin/results-assessment' || CASE WHEN v_ref IS NOT NULL THEN '?examId=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('it_support_ticket', 'ticket') OR v_type IN ('ticket', 'support_ticket') THEN
        RETURN '/admin/tickets' || CASE WHEN v_ref IS NOT NULL THEN '?ticket_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('contact_query', 'website_enquiry') OR v_type IN ('contact_query', 'inquiry') THEN
        RETURN '/admin/parent-requests' || CASE WHEN v_ref IS NOT NULL THEN '?query_id=' || v_ref ELSE '' END;
    END IF;

    RETURN '/admin/alerts-notifications';
END;
$function$;

-- Also fix notices.deleted_at filter in fn_get_pending_approvals_inbox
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
BEGIN
    SELECT COALESCE(jsonb_agg(item ORDER BY created_at DESC), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT jsonb_build_object(
            'id', la.id::TEXT, 'domain', 'leave_application', 'domain_label', 'Leave Approval',
            'title', 'Leave (' || COALESCE(la.request_code, 'LV') || '): ' || la.leave_type,
            'subtitle', la.start_date::TEXT || ' to ' || la.end_date::TEXT || ' (' || la.billable_days || 'd)',
            'requester_name', COALESCE(pr.full_name, 'Applicant'),
            'priority', 'normal', 'status', la.status, 'institute_id', la.institute_id::TEXT,
            'created_at', la.created_at, 'action_url', '/admin/attendance?tab=2&leave_id=' || la.id::TEXT
        ) AS item, la.created_at
        FROM public.leave_applications la
        LEFT JOIN public.profiles pr ON pr.id = la.applicant_id
        WHERE LOWER(COALESCE(la.status, '')) = 'pending' AND (p_institute_id IS NULL OR la.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', n.id::TEXT, 'domain', 'notice_approval', 'domain_label', 'Notice Approval',
            'title', n.title, 'subtitle', 'Category: ' || COALESCE(n.category, 'General'),
            'requester_name', COALESCE(n.author_name, 'Author'),
            'priority', LOWER(COALESCE(n.priority, 'normal')), 'status', n.status, 'institute_id', n.institute_id::TEXT,
            'created_at', n.created_at, 'action_url', '/admin/notices?notice_id=' || n.id::TEXT
        ) AS item, n.created_at
        FROM public.notices n
        WHERE n.deleted_at IS NULL AND LOWER(COALESCE(n.status, '')) IN ('pending_approval', 'pending approval', 'pending')
          AND (p_institute_id IS NULL OR n.institute_id = p_institute_id)

        UNION ALL
        SELECT jsonb_build_object(
            'id', f.id::TEXT, 'domain', 'finance_voucher', 'domain_label', 'Voucher Approval',
            'title', f.entry_type || ' Voucher: ' || f.title,
            'subtitle', COALESCE(f.reference_no || ' • ', '') || 'INR ' || f.amount::TEXT,
            'requester_name', COALESCE(pr.full_name, 'Finance Staff'),
            'priority', CASE WHEN f.amount >= 50000 THEN 'high' ELSE 'normal' END,
            'status', f.status, 'institute_id', f.institute_id::TEXT,
            'created_at', f.created_at, 'action_url', '/admin/fees?id=' || f.id::TEXT
        ) AS item, f.created_at
        FROM public.finance_manual_entries f
        LEFT JOIN public.profiles pr ON pr.id = f.created_by
        WHERE LOWER(COALESCE(f.status, '')) = 'pending' AND (p_institute_id IS NULL OR f.institute_id = p_institute_id)
    ) q;

    RETURN jsonb_build_object('items', v_items, 'total', jsonb_array_length(v_items));
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_emit_role_notifications(
    p_institute_id uuid,
    p_roles text[],
    p_permission_keys text[],
    p_title text,
    p_message text,
    p_type text,
    p_category text DEFAULT 'System'::text,
    p_priority text DEFAULT 'normal'::text,
    p_reference_id uuid DEFAULT NULL::uuid,
    p_reference_type text DEFAULT NULL::text,
    p_action_url text DEFAULT NULL::text,
    p_portal_scope text DEFAULT 'admin'::text,
    p_exclude_user_id uuid DEFAULT NULL::uuid,
    p_metadata jsonb DEFAULT '{}'::jsonb,
    p_partner_id uuid DEFAULT NULL::uuid
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_cnt INT := 0;
    v_uid UUID;
    v_norm_roles TEXT[];
    v_partner UUID := p_partner_id;
BEGIN
    SELECT ARRAY(SELECT LOWER(TRIM(x)) FROM unnest(COALESCE(p_roles, ARRAY[]::text[])) x) INTO v_norm_roles;

    IF v_partner IS NULL AND p_institute_id IS NOT NULL THEN
        SELECT partner_id INTO v_partner FROM public.institutes WHERE id = p_institute_id LIMIT 1;
    END IF;

    IF LOWER(COALESCE(p_portal_scope, 'admin')) = 'platform' THEN
        FOR v_uid IN
            SELECT DISTINCT pu.id
            FROM public.platform_users pu
            LEFT JOIN public.platform_user_roles pur ON pur.platform_user_id = pu.id
            LEFT JOIN public.platform_role_permissions prp ON prp.role_id = pur.role_id
            WHERE pu.deleted_at IS NULL
              AND LOWER(COALESCE(pu.status, 'active')) = 'active'
              AND (p_exclude_user_id IS NULL OR pu.id <> p_exclude_user_id)
              AND (
                  (v_partner IS NOT NULL AND pu.partner_id = v_partner)
                  OR (v_partner IS NULL AND pu.partner_id IS NULL AND pu.is_platform_owner = TRUE)
              )
              AND (
                  pu.is_platform_owner = TRUE
                  OR (array_length(p_permission_keys, 1) > 0 AND prp.permission_key = ANY(p_permission_keys))
              )
        LOOP
            PERFORM public.fn_emit_notification(
                p_institute_id, v_uid, p_title, p_message, p_type, p_category, p_priority,
                p_reference_id, p_reference_type, p_action_url, 'platform', p_exclude_user_id, NULL, v_partner, p_metadata, NULL
            );
            v_cnt := v_cnt + 1;
        END LOOP;
        RETURN v_cnt;
    END IF;

    IF p_institute_id IS NULL THEN
        RETURN 0;
    END IF;

    FOR v_uid IN
        SELECT DISTINCT p.id
        FROM public.profiles p
        LEFT JOIN public.app_roles ar ON ar.id = p.role_id
        LEFT JOIN public.rbac_role_permissions rrp ON rrp.role_id = p.role_id
        WHERE p.institute_id = p_institute_id
          AND LOWER(COALESCE(p.status, 'active')) = 'active'
          AND (p_exclude_user_id IS NULL OR p.id <> p_exclude_user_id)
          AND (
              (array_length(v_norm_roles, 1) > 0 AND (
                  LOWER(COALESCE(p.role, '')) = ANY(v_norm_roles)
                  OR LOWER(COALESCE(ar.name, '')) = ANY(v_norm_roles)
                  OR LOWER(COALESCE(ar.code, '')) = ANY(v_norm_roles)
              ))
              OR (array_length(p_permission_keys, 1) > 0 AND rrp.permission_key = ANY(p_permission_keys))
          )
    LOOP
        PERFORM public.fn_emit_notification(
            p_institute_id, v_uid, p_title, p_message, p_type, p_category, p_priority,
            p_reference_id, p_reference_type, p_action_url, COALESCE(p_portal_scope, 'admin'),
            p_exclude_user_id, NULL, v_partner, p_metadata, NULL
        );
        v_cnt := v_cnt + 1;
    END LOOP;
    RETURN v_cnt;
END;
$function$;

ALTER TABLE public.data_deletion_requests
    ADD COLUMN IF NOT EXISTS rejection_reason TEXT;

CREATE OR REPLACE FUNCTION public.fn_platform_process_deletion_request(
    p_request_id uuid,
    p_action text,
    p_legal_hold boolean DEFAULT false,
    p_legal_hold_reason text DEFAULT NULL::text,
    p_actor_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_req RECORD;
    v_dep JSONB := '{}'::jsonb;
    v_inv_count INT := 0;
    v_users_count INT := 0;
    v_tickets_count INT := 0;
    v_agreements_count INT := 0;
    v_storage_mb NUMERIC(12,2) := 0;
    v_receipt TEXT;
    v_redacted INT := 0;
    v_tmp INT := 0;
    v_reason TEXT := NULLIF(TRIM(COALESCE(p_legal_hold_reason, '')), '');
BEGIN
    SELECT * INTO v_req FROM public.data_deletion_requests WHERE id = p_request_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Deletion request not found');
    END IF;

    IF v_req.institute_id IS NOT NULL THEN
        SELECT COUNT(*) INTO v_inv_count FROM public.subscription_invoices WHERE institute_id = v_req.institute_id AND LOWER(status) = 'paid';
        SELECT COUNT(*) INTO v_users_count FROM public.profiles WHERE institute_id = v_req.institute_id;
        SELECT COUNT(*) INTO v_tickets_count FROM public.it_support_tickets WHERE institute_id = v_req.institute_id AND LOWER(status) NOT IN ('resolved', 'closed');
        SELECT COUNT(*) INTO v_agreements_count FROM public.agreement_acceptances WHERE institute_id = v_req.institute_id;
        SELECT COALESCE(file_storage_mb + db_size_mb, 0) INTO v_storage_mb FROM public.institute_storage_usage WHERE institute_id = v_req.institute_id;
    END IF;

    v_dep := COALESCE(v_req.dependency_report, '{}'::jsonb) || jsonb_build_object(
        'paid_invoices_count', v_inv_count,
        'institute_users_count', v_users_count,
        'open_tickets_count', v_tickets_count,
        'agreement_acceptances_count', v_agreements_count,
        'storage_used_mb', COALESCE(v_storage_mb, 0),
        'checked_at', NOW()
    );

    IF p_legal_hold OR LOWER(COALESCE(p_action, '')) = 'legal_hold' THEN
        UPDATE public.data_deletion_requests
        SET status = 'legal_hold',
            legal_retention_exception = TRUE,
            legal_hold_reason = COALESCE(v_reason, 'Retained under statutory tax & DPDP educational record rule'),
            dependency_report = v_dep,
            updated_at = NOW()
        WHERE id = p_request_id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'legal_hold', 'dependency_report', v_dep);
    END IF;

    IF LOWER(p_action) = 'release_hold' THEN
        UPDATE public.data_deletion_requests
        SET status = 'dependency_checked',
            legal_retention_exception = FALSE,
            legal_hold_reason = NULL,
            dependency_report = v_dep,
            updated_at = NOW()
        WHERE id = p_request_id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'dependency_checked', 'dependency_report', v_dep);
    ELSIF LOWER(p_action) = 'check_dependencies' THEN
        UPDATE public.data_deletion_requests SET status = 'dependency_checked', dependency_report = v_dep, updated_at = NOW() WHERE id = p_request_id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'dependency_checked', 'dependency_report', v_dep);
    ELSIF LOWER(p_action) = 'approve' THEN
        IF v_req.legal_retention_exception THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Release active legal hold before approving erasure');
        END IF;
        UPDATE public.data_deletion_requests SET status = 'approved', dependency_report = v_dep, approved_by = p_actor_id, updated_at = NOW() WHERE id = p_request_id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'approved', 'dependency_report', v_dep);
    ELSIF LOWER(p_action) = 'reject' THEN
        IF v_reason IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Rejection reason is required');
        END IF;
        UPDATE public.data_deletion_requests
        SET status = 'rejected',
            rejection_reason = v_reason,
            dependency_report = v_dep,
            approved_by = p_actor_id,
            updated_at = NOW()
        WHERE id = p_request_id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'rejected', 'rejection_reason', v_reason);
    ELSIF LOWER(p_action) = 'execute' THEN
        IF v_req.legal_retention_exception THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Cannot execute deletion while legal retention exception is active');
        END IF;
        IF LOWER(COALESCE(v_req.status, '')) <> 'approved' THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Deletion request must be approved before execution');
        END IF;
        IF v_req.target_scope = 'institute_tenant' AND v_req.institute_id IS NOT NULL THEN
            UPDATE public.institutes SET deleted_at = NOW(), subscription_status = 'cancelled', updated_at = NOW() WHERE id = v_req.institute_id;
            GET DIAGNOSTICS v_tmp = ROW_COUNT;
            v_redacted := v_redacted + v_tmp;
        ELSIF v_req.target_scope = 'user' THEN
            UPDATE public.profiles
            SET full_name = 'Redacted User',
                email = 'redacted+' || LEFT(id::TEXT, 8) || '@erased.local',
                phone = NULL,
                status = 'Inactive',
                updated_at = NOW()
            WHERE (v_req.target_user_id IS NOT NULL AND id = v_req.target_user_id)
               OR (NULLIF(TRIM(COALESCE(v_req.target_email, '')), '') IS NOT NULL AND LOWER(email) = LOWER(TRIM(v_req.target_email)));
            GET DIAGNOSTICS v_tmp = ROW_COUNT;
            v_redacted := v_redacted + v_tmp;
        END IF;
        v_receipt := ENCODE(SHA256(CONVERT_TO(v_req.request_code || COALESCE(v_req.target_email, '') || NOW()::text, 'UTF8')), 'hex');
        v_dep := v_dep || jsonb_build_object('erasure_receipt_sha256', v_receipt, 'redacted_records', v_redacted, 'executed_at', NOW());
        UPDATE public.data_deletion_requests
        SET status = 'completed',
            dependency_report = v_dep,
            executed_at = NOW(),
            approved_by = COALESCE(approved_by, p_actor_id),
            updated_at = NOW()
        WHERE id = p_request_id;
        RETURN jsonb_build_object('success', TRUE, 'status', 'completed', 'erasure_receipt_sha256', v_receipt, 'redacted_records', v_redacted, 'dependency_report', v_dep);
    END IF;

    RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid action');
END;
$function$;

INSERT INTO public.schema_migrations (version)
VALUES ('057_restore_full_action_url_resolver.sql')
ON CONFLICT (version) DO NOTHING;

