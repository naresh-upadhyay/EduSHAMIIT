-- ============================================================================
-- Migration 056: Security, Cross-Tenant IDORs, Multi-User Approval State Machines
-- & Missing Requester Notifications for EduSHAMIIT
-- ============================================================================
BEGIN;

ALTER TABLE public.module_requests
    ADD COLUMN IF NOT EXISTS rejection_reason TEXT;

ALTER TABLE public.data_deletion_requests
    ADD COLUMN IF NOT EXISTS rejection_reason TEXT;

ALTER TABLE public.finance_manual_entries
    ADD COLUMN IF NOT EXISTS rejection_reason TEXT,
    ADD COLUMN IF NOT EXISTS approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ;

DO $$
BEGIN
    ALTER TABLE public.finance_manual_entries
        DROP CONSTRAINT IF EXISTS finance_manual_entries_status_check;
    ALTER TABLE public.finance_manual_entries
        ADD CONSTRAINT finance_manual_entries_status_check
        CHECK (status = ANY (ARRAY['Posted'::text, 'Approved'::text, 'Pending'::text, 'Rejected'::text, 'Cancelled'::text]));
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

-- Fix Action URL Resolver (?tab=2&leave_id=, ?policy_id=, /platform/backups)
CREATE OR REPLACE FUNCTION public.fn_resolve_notification_action_url(
    p_reference_type text,
    p_reference_id uuid DEFAULT NULL::uuid,
    p_type text DEFAULT NULL::text,
    p_category text DEFAULT NULL::text,
    p_portal_scope text DEFAULT 'all'::text,
    p_metadata jsonb DEFAULT '{}'::jsonb
)
RETURNS text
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
        IF v_ref_type IN ('platform_work_item', 'work_item') OR v_type IN ('work_assigned', 'work_updated') THEN
            RETURN '/platform/work' || CASE WHEN v_ref IS NOT NULL THEN '?item_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('module_request') OR v_type = 'module_request' THEN
            RETURN '/platform/modules';
        ELSIF v_ref_type IN ('data_deletion_request', 'backup_record') OR v_type IN ('data_deletion', 'backup_failed') THEN
            RETURN '/platform/data-backups';
        ELSIF v_ref_type IN ('support_session', 'support_access_approval') THEN
            RETURN '/platform/support-sessions' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('it_support_ticket', 'ticket', 'support_ticket') OR v_type IN ('ticket', 'support_ticket') THEN
            RETURN '/platform/tickets' || CASE WHEN v_ref IS NOT NULL THEN '?ticket_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('institute', 'partner') THEN
            RETURN '/platform/institutes' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('leave_application', 'leave') OR v_type IN ('leave_request', 'leave_decision') THEN
            RETURN '/admin/attendance?tab=2' || CASE WHEN v_ref IS NOT NULL THEN '&leave_id=' || v_ref ELSE '' END;
        END IF;
        RETURN '/platform/notifications';
    END IF;

    IF v_ref_type IN ('leave_application', 'leave') OR v_type IN ('leave_request', 'leave_decision') THEN
        RETURN '/admin/attendance?tab=2' || CASE WHEN v_ref IS NOT NULL THEN '&leave_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('hr_document', 'hr_policy', 'hr_acknowledgement') OR v_cat = 'hr' THEN
        RETURN '/admin/hr/policies' || CASE WHEN v_ref IS NOT NULL THEN '?policy_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('document_approval', 'user_document') THEN
        RETURN '/admin/documents' || CASE WHEN v_ref IS NOT NULL THEN '?doc_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('notice', 'announcement') OR v_type IN ('announcement', 'notice', 'notice_approval') THEN
        RETURN '/admin/notices' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('space_booking', 'booking') THEN
        RETURN '/admin/space-booking' || CASE WHEN v_ref IS NOT NULL THEN '?booking_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('maintenance_request') THEN
        RETURN '/admin/maintenance' || CASE WHEN v_ref IS NOT NULL THEN '?request_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('hostel_leave_outing_request', 'hostel_outing') THEN
        RETURN '/admin/hostel?tab=outing';
    ELSIF v_ref_type IN ('student_fee_invoice', 'fee', 'voucher', 'salary_advance') OR v_cat IN ('payments', 'finance') THEN
        RETURN '/admin/fees' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab ELSE '' END || CASE WHEN v_ref IS NOT NULL THEN (CASE WHEN v_tab IS NOT NULL THEN '&id=' ELSE '?id=' END) || v_ref ELSE '' END;
    END IF;
    RETURN '/admin/alerts-notifications';
END;
$function$;

-- Module Requests Create + Scoped List + Decide with Rejection Reason
DROP FUNCTION IF EXISTS public.fn_platform_module_requests_list(text, text);
DROP FUNCTION IF EXISTS public.fn_platform_module_requests_decide(text, text, uuid);

CREATE OR REPLACE FUNCTION public.fn_platform_module_requests_create(
    p_institute_id UUID,
    p_module_id TEXT,
    p_actor_id UUID,
    p_reason TEXT DEFAULT NULL,
    p_notes TEXT DEFAULT NULL,
    p_required_for TEXT DEFAULT NULL,
    p_expected_users TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT 'Medium'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_id TEXT := 'mreq_' || REPLACE(gen_random_uuid()::TEXT, '-', '');
    v_name TEXT := 'Administrator';
    v_email TEXT := '';
    v_row JSONB;
BEGIN
    SELECT COALESCE(NULLIF(TRIM(full_name), ''), email, 'Administrator'), COALESCE(email, '')
    INTO v_name, v_email
    FROM (
        SELECT full_name, email FROM public.platform_users WHERE id = p_actor_id
        UNION ALL
        SELECT full_name, email FROM public.profiles WHERE id = p_actor_id
    ) u LIMIT 1;

    INSERT INTO public.module_requests (
        id, module_id, institute_id, requested_by_name, requested_by_email,
        reason, additional_notes, required_for, expected_users, priority, status, created_by
    ) VALUES (
        v_id, p_module_id, p_institute_id, COALESCE(v_name, 'Administrator'), COALESCE(v_email, ''),
        NULLIF(TRIM(COALESCE(p_reason, '')), ''), NULLIF(TRIM(COALESCE(p_notes, '')), ''),
        p_required_for, p_expected_users, COALESCE(NULLIF(TRIM(p_priority), ''), 'Medium'),
        'Pending', p_actor_id
    ) RETURNING to_jsonb(module_requests.*) INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'data', v_row);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_module_requests_list(
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text,
    p_actor_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_sb TEXT := LOWER(COALESCE(NULLIF(TRIM(p_sort_by), ''), 'created_at'));
    v_sd TEXT := CASE WHEN UPPER(COALESCE(p_sort_dir, 'DESC')) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_all_scope BOOLEAN := TRUE;
    v_is_owner BOOLEAN := TRUE;
    v_scopes UUID[] := ARRAY[]::UUID[];
    v_res JSONB;
BEGIN
    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(pu.all_institutes_scope, FALSE),
               COALESCE(pu.is_platform_owner, FALSE)
        INTO v_all_scope, v_is_owner
        FROM public.platform_users pu WHERE pu.id = p_actor_id LIMIT 1;

        SELECT COALESCE(ARRAY_AGG(institute_id), ARRAY[]::UUID[])
        INTO v_scopes
        FROM public.platform_user_institute_scopes
        WHERE platform_user_id = p_actor_id;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id,
        'module_id', r.module_id,
        'module_name', m.name,
        'institute_id', r.institute_id,
        'institute_name', s.name,
        'requested_by_name', r.requested_by_name,
        'requested_by_email', r.requested_by_email,
        'reason', r.reason,
        'rejection_reason', r.rejection_reason,
        'additional_notes', r.additional_notes,
        'required_for', r.required_for,
        'expected_users', r.expected_users,
        'priority', r.priority,
        'status', r.status,
        'created_by', r.created_by,
        'created_at', r.created_at
    ) ORDER BY r.created_at DESC), '[]'::jsonb)
    INTO v_res
    FROM public.module_requests r
    LEFT JOIN public.modules m ON m.id = r.module_id
    LEFT JOIN public.institutes s ON s.id = r.institute_id
    WHERE (
        p_actor_id IS NULL
        OR v_is_owner
        OR v_all_scope
        OR r.institute_id = ANY(v_scopes)
        OR r.created_by = p_actor_id
    );
    RETURN v_res;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_module_requests_decide(
    p_request_id text,
    p_status text,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_reason text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_req RECORD;
    v_row JSONB;
    v_clean_reason TEXT := NULLIF(TRIM(COALESCE(p_reason, '')), '');
BEGIN
    IF p_status NOT IN ('Pending', 'Approved', 'Rejected') THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Invalid status');
    END IF;
    IF p_status = 'Rejected' AND v_clean_reason IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is required');
    END IF;

    SELECT * INTO v_req FROM public.module_requests WHERE id = p_request_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Request not found');
    END IF;

    IF p_actor_id IS NOT NULL AND v_req.created_by = p_actor_id AND p_status = 'Approved' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Requesters cannot self-approve their own request');
    END IF;

    UPDATE public.module_requests
    SET status = p_status,
        rejection_reason = CASE WHEN p_status = 'Rejected' THEN v_clean_reason ELSE rejection_reason END,
        updated_by = COALESCE(p_actor_id, updated_by),
        updated_at = NOW()
    WHERE id = p_request_id
    RETURNING to_jsonb(module_requests.*) INTO v_row;

    IF p_status = 'Approved' AND v_req.institute_id IS NOT NULL AND v_req.module_id IS NOT NULL THEN
        UPDATE public.institutes
        SET module_toggles = COALESCE(module_toggles, '{}'::jsonb) || jsonb_build_object(v_req.module_id, TRUE),
            updated_at = NOW()
        WHERE id = v_req.institute_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'data', v_row);
END;
$function$;

-- Fix Process Leave Action (Institute IDOR + Self-Approval Block + Rejection Reason + Notifications)
CREATE OR REPLACE FUNCTION public.fn_process_leave_action(
    p_institute_id uuid,
    p_leave_id uuid,
    p_action character varying,
    p_actor_id uuid,
    p_remarks text DEFAULT NULL::text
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

    IF UPPER(p_action) = 'APPROVE' THEN
        IF v_leave.applicant_id = p_actor_id THEN
            RETURN jsonb_build_object('success', FALSE, 'message', 'Applicants cannot self-approve their own leave');
        END IF;
        v_new_status := 'approved';
    ELSIF UPPER(p_action) = 'REJECT' THEN
        IF v_clean_remarks IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'message', 'Rejection remarks are required');
        END IF;
        v_new_status := 'rejected';
    ELSIF UPPER(p_action) = 'CANCEL' THEN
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

    UPDATE public.leave_applications
    SET status = v_new_status,
        approved_by = CASE WHEN v_new_status = 'approved' THEN p_actor_id ELSE approved_by END,
        approved_at = CASE WHEN v_new_status = 'approved' THEN NOW() ELSE approved_at END,
        reviewed_by = p_actor_id,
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
                VALUES (v_eff_institute, v_leave.applicant_id, v_class_id, v_section_id, v_cur_date, 'ON_LEAVE', 'Approved Leave: ' || v_leave.leave_type, TRUE, TRUE, p_actor_id, p_actor_id)
                ON CONFLICT (institute_id, student_id, attendance_date)
                DO UPDATE SET status = 'ON_LEAVE', remarks = EXCLUDED.remarks, is_locked = TRUE, updated_by = p_actor_id, updated_at = NOW();
                v_cur_date := v_cur_date + 1;
            END LOOP;
        ELSE
            v_cur_date := v_leave.start_date;
            WHILE v_cur_date <= v_leave.end_date LOOP
                INSERT INTO public.attendance_staff_records (institute_id, employee_id, attendance_date, status, remarks, created_by, updated_by)
                VALUES (v_eff_institute, v_leave.applicant_id, v_cur_date, 'ON_LEAVE', 'Approved Leave: ' || v_leave.leave_type, p_actor_id, p_actor_id)
                ON CONFLICT (institute_id, employee_id, attendance_date)
                DO UPDATE SET status = 'ON_LEAVE', remarks = EXCLUDED.remarks, updated_by = p_actor_id, updated_at = NOW();
                v_cur_date := v_cur_date + 1;
            END LOOP;
        END IF;
    END IF;

    INSERT INTO public.attendance_audit_logs (institute_id, user_id, action, record_type, record_id, new_value, reason)
    VALUES (v_eff_institute, v_leave.applicant_id, 'LEAVE_' || UPPER(v_new_status), 'LEAVE_APPLICATION', p_leave_id, jsonb_build_object('request_code', v_leave.request_code, 'action', p_action, 'actor_id', p_actor_id), p_remarks);

    IF v_leave.applicant_id <> p_actor_id THEN
        PERFORM public.fn_emit_notification(
            v_eff_institute, v_leave.applicant_id,
            'Leave Request ' || INITCAP(v_new_status) || ' (' || COALESCE(v_leave.request_code, 'LV') || ')',
            'Your ' || v_leave.leave_type || ' request was ' || v_new_status || CASE WHEN v_clean_remarks IS NOT NULL THEN ': ' || v_clean_remarks ELSE '.' END,
            'leave_decision', 'Leave & Attendance',
            CASE WHEN v_new_status = 'rejected' THEN 'high' ELSE 'normal' END,
            p_leave_id, 'leave_application', '/admin/attendance?tab=2&leave_id=' || p_leave_id::TEXT, 'all', p_actor_id, NULL
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'message', 'Leave request ' || v_new_status || ' successfully', 'data', jsonb_build_object('id', p_leave_id, 'status', v_new_status, 'request_code', v_leave.request_code));
END;
$function$;

-- Fix Attendance Correction Reject Remarks Required
CREATE OR REPLACE FUNCTION public.fn_process_attendance_correction_request(
    p_institute_id uuid,
    p_admin_id uuid,
    p_request_id uuid,
    p_action text,
    p_remarks text DEFAULT ''::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_req RECORD;
    v_act TEXT := UPPER(TRIM(COALESCE(p_action, '')));
    v_new_status TEXT;
    v_clean_remarks TEXT := NULLIF(TRIM(COALESCE(p_remarks, '')), '');
    v_reason_text TEXT;
    v_daily_id UUID;
BEGIN
    IF v_act NOT IN ('APPROVE', 'APPROVED', 'REJECT', 'REJECTED') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Action must be APPROVE or REJECT');
    END IF;
    IF v_act LIKE 'REJECT%' AND v_clean_remarks IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Rejection remarks are required');
    END IF;

    SELECT * INTO v_req FROM public.attendance_correction_requests
    WHERE id = p_request_id AND institute_id = p_institute_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Correction request not found');
    END IF;
    IF UPPER(v_req.status) IN ('APPROVED', 'REJECTED') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Request has already been processed (' || v_req.status || ')');
    END IF;

    v_new_status := CASE WHEN v_act LIKE 'APPROV%' THEN 'APPROVED' ELSE 'REJECTED' END;
    v_reason_text := COALESCE(v_clean_remarks, 'Processed via Attendance Correction (' || v_req.request_code || ')');

    UPDATE public.attendance_correction_requests
    SET status = v_new_status, admin_remarks = v_clean_remarks, reviewed_by = p_admin_id, reviewed_at = NOW(), updated_at = NOW()
    WHERE id = p_request_id;

    IF v_new_status = 'APPROVED' THEN
        IF UPPER(v_req.scope) = 'PERIOD' THEN
            UPDATE public.attendance_period_records
            SET status = v_req.requested_status, is_overridden = TRUE, override_reason = v_reason_text, overridden_by = p_admin_id, updated_by = p_admin_id, updated_at = NOW()
            WHERE institute_id = p_institute_id AND student_id = v_req.student_id AND attendance_date = v_req.attendance_date
              AND (v_req.period_number IS NULL OR period_number = v_req.period_number);
        ELSE
            INSERT INTO public.attendance_daily_records (institute_id, student_id, class_id, section_id, attendance_date, status, remarks, is_all_day, is_overridden, override_reason, created_by, updated_by)
            VALUES (p_institute_id, v_req.student_id, v_req.class_id, v_req.section_id, v_req.attendance_date, v_req.requested_status, v_reason_text, TRUE, TRUE, v_reason_text, p_admin_id, p_admin_id)
            ON CONFLICT (institute_id, student_id, attendance_date)
            DO UPDATE SET status = EXCLUDED.status, remarks = EXCLUDED.remarks, is_overridden = TRUE, override_reason = EXCLUDED.override_reason, updated_by = p_admin_id, updated_at = NOW()
            RETURNING id INTO v_daily_id;
        END IF;

        INSERT INTO public.attendance_audit_logs (institute_id, record_type, record_id, user_id, action, old_value, new_value, reason)
        VALUES (p_institute_id, UPPER(v_req.scope), COALESCE(v_daily_id, v_req.id), p_admin_id, 'OVERRIDE',
                jsonb_build_object('status', v_req.current_status, 'date', v_req.attendance_date),
                jsonb_build_object('status', v_req.requested_status, 'request_code', v_req.request_code), v_reason_text);
    END IF;

    PERFORM public.fn_emit_notification(
        p_institute_id, v_req.student_id,
        'Attendance Correction ' || v_new_status || ' (' || v_req.request_code || ')',
        'Your request for ' || TO_CHAR(v_req.attendance_date, 'DD Mon YYYY') || ' was ' || LOWER(v_new_status) ||
            CASE WHEN v_clean_remarks IS NOT NULL THEN ': ' || v_clean_remarks ELSE '' END,
        'leave_decision', 'Attendance', CASE WHEN v_new_status = 'REJECTED' THEN 'high' ELSE 'normal' END,
        v_req.id, 'attendance_correction', '/student/attendance', 'student', p_admin_id, NULL
    );

    RETURN jsonb_build_object('success', TRUE, 'status', v_new_status, 'request_code', v_req.request_code, 'message', 'Correction request ' || LOWER(v_new_status));
END;
$function$;

-- Fix Maintenance Request Status Notifications
CREATE OR REPLACE FUNCTION public.sp_update_maintenance_request_status(
    p_institute_id uuid,
    p_request_id uuid,
    p_new_status character varying,
    p_changed_by_name character varying,
    p_changed_by_user_id uuid DEFAULT NULL::uuid,
    p_remarks text DEFAULT NULL::text,
    p_resolution_notes text DEFAULT NULL::text,
    p_actual_cost numeric DEFAULT NULL::numeric
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_req RECORD;
    v_now TIMESTAMPTZ := NOW();
BEGIN
    SELECT id, status, title, request_code, reported_by_user_id
    INTO v_req
    FROM public.maintenance_requests
    WHERE id = p_request_id AND institute_id = p_institute_id;

    IF v_req.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Request not found.');
    END IF;

    UPDATE public.maintenance_requests
    SET status = p_new_status,
        started_at = CASE WHEN p_new_status = 'In Progress' AND started_at IS NULL THEN v_now ELSE started_at END,
        resolved_at = CASE WHEN p_new_status IN ('Resolved', 'Closed') AND resolved_at IS NULL THEN v_now ELSE resolved_at END,
        closed_at = CASE WHEN p_new_status = 'Closed' AND closed_at IS NULL THEN v_now ELSE closed_at END,
        resolution_notes = COALESCE(p_resolution_notes, resolution_notes),
        actual_cost = COALESCE(p_actual_cost, actual_cost),
        updated_at = v_now,
        updated_by = p_changed_by_user_id
    WHERE id = p_request_id AND institute_id = p_institute_id;

    INSERT INTO public.maintenance_status_history (
        institute_id, request_id, from_status, to_status, changed_by_name, changed_by_user_id, remarks
    ) VALUES (
        p_institute_id, p_request_id, v_req.status, p_new_status, p_changed_by_name, p_changed_by_user_id, p_remarks
    );

    IF v_req.reported_by_user_id IS NOT NULL AND v_req.reported_by_user_id IS DISTINCT FROM p_changed_by_user_id THEN
        PERFORM public.fn_emit_notification(
            p_institute_id,
            v_req.reported_by_user_id,
            'Maintenance ' || p_new_status || ': ' || COALESCE(v_req.request_code, v_req.title),
            'Request "' || v_req.title || '" moved from ' || v_req.status || ' to ' || p_new_status ||
                CASE WHEN NULLIF(TRIM(COALESCE(p_remarks, '')), '') IS NOT NULL THEN ': ' || TRIM(p_remarks) ELSE '.' END,
            'maintenance_status',
            'Maintenance',
            'normal',
            p_request_id,
            'maintenance_request',
            '/admin/maintenance?request_id=' || p_request_id::TEXT,
            'all',
            p_changed_by_user_id,
            p_changed_by_name
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'request_id', p_request_id, 'old_status', v_req.status, 'new_status', p_new_status);
END;
$function$;

-- Fix Hostel Leave Outing Notifications & Activity Log on Reject
CREATE OR REPLACE FUNCTION public.fn_hostel_leave_outing_approve(
    p_institute_id uuid,
    p_actor_id uuid,
    p_request_id uuid,
    p_payload jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_req RECORD;
    v_actor_name VARCHAR(150);
    v_remarks TEXT := TRIM(COALESCE(p_payload->>'remarks', 'Approved by Warden.'));
    v_expected_version INT := (p_payload->>'version')::INT;
    v_auto_gatepass BOOLEAN := true;
    v_pass_num VARCHAR(50);
    v_token VARCHAR(100);
BEGIN
    SELECT * INTO v_req FROM public.hostel_leave_outing_requests WHERE id = p_request_id AND institute_id = p_institute_id AND deleted_at IS NULL;
    IF v_req IS NULL THEN RETURN jsonb_build_object('success', false, 'message', 'Request not found.'); END IF;
    IF v_expected_version IS NOT NULL AND v_req.version <> v_expected_version THEN RETURN jsonb_build_object('success', false, 'code', 'CONFLICT', 'message', 'This request was already updated by another user.'); END IF;
    IF v_req.status = 'APPROVED' THEN RETURN jsonb_build_object('success', false, 'message', 'Request is already approved.'); END IF;
    IF v_req.status IN ('REJECTED', 'CANCELED', 'COMPLETED') THEN RETURN jsonb_build_object('success', false, 'message', 'Cannot approve a ' || v_req.status || ' request.'); END IF;

    SELECT COALESCE(full_name, 'Hostel Warden') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;

    UPDATE public.hostel_leave_outing_requests
    SET status = 'APPROVED', approved_by = p_actor_id, approved_by_name = v_actor_name, approved_at = NOW(), approval_remarks = v_remarks,
        version = version + 1, updated_by = p_actor_id, updated_at = NOW()
    WHERE id = p_request_id;

    INSERT INTO public.hostel_leave_outing_approvals (institute_id, request_id, approval_step, approver_user_id, approver_name, approver_role, action, remarks, acted_at)
    VALUES (p_institute_id, p_request_id, 1, p_actor_id, v_actor_name, 'Warden', 'APPROVED', v_remarks, NOW());

    SELECT COALESCE(auto_gatepass_on_approval, true) INTO v_auto_gatepass FROM public.hostel_leave_outing_settings WHERE institute_id = p_institute_id;
    IF v_auto_gatepass AND NOT EXISTS (SELECT 1 FROM public.hostel_gate_passes WHERE request_id = p_request_id AND status = 'ACTIVE') THEN
        SELECT 'GP-' || TO_CHAR(NOW(), 'YYYY') || '-' || LPAD((COUNT(*) + 1)::TEXT, 5, '0') INTO v_pass_num FROM public.hostel_gate_passes WHERE institute_id = p_institute_id;
        v_token := 'EDUGP-' || REPLACE(gen_random_uuid()::TEXT, '-', '');
        INSERT INTO public.hostel_gate_passes (institute_id, request_id, student_id, pass_number, verification_token, qr_reference, status, valid_from, valid_until, generated_by, generated_by_name)
        VALUES (p_institute_id, p_request_id, v_req.student_id, v_pass_num, v_token, 'https://edushamiit.edu/gatepass/' || v_token, 'ACTIVE', v_req.start_at, v_req.expected_return_at + INTERVAL '2 hours', p_actor_id, v_actor_name);
    END IF;

    INSERT INTO public.hostel_student_activities (institute_id, student_id, admission_id, activity_type, title, description, badge_color, performed_by, performed_by_name)
    VALUES (p_institute_id, v_req.student_id, v_req.admission_id, 'LEAVE_REQUEST_APPROVED', v_req.request_type || ' request approved by ' || v_actor_name, v_remarks, 'green', p_actor_id, v_actor_name);

    PERFORM public.fn_emit_notification(
        p_institute_id, v_req.student_id,
        'Hostel ' || v_req.request_type || ' Approved',
        'Your hostel ' || LOWER(v_req.request_type) || ' request (' || v_req.request_number || ') was approved by ' || v_actor_name || '.',
        'hostel_outing', 'Hostel', 'high', p_request_id, 'hostel_leave_outing_request', '/student/hostel', 'student', p_actor_id, v_actor_name
    );

    RETURN public.fn_hostel_leave_outing_get_by_id(p_institute_id, p_request_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_hostel_leave_outing_reject(
    p_institute_id uuid,
    p_actor_id uuid,
    p_request_id uuid,
    p_payload jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_req RECORD;
    v_actor_name VARCHAR(150);
    v_reason TEXT := TRIM(COALESCE(p_payload->>'reason', p_payload->>'remarks', ''));
    v_expected_version INT := (p_payload->>'version')::INT;
BEGIN
    IF v_reason = '' THEN
        RETURN jsonb_build_object('success', false, 'message', 'Rejection reason is required.');
    END IF;

    SELECT * INTO v_req FROM public.hostel_leave_outing_requests WHERE id = p_request_id AND institute_id = p_institute_id AND deleted_at IS NULL;
    IF v_req IS NULL THEN RETURN jsonb_build_object('success', false, 'message', 'Request not found.'); END IF;
    IF v_expected_version IS NOT NULL AND v_req.version <> v_expected_version THEN RETURN jsonb_build_object('success', false, 'code', 'CONFLICT', 'message', 'This request was modified by another user.'); END IF;

    SELECT COALESCE(full_name, 'Hostel Warden') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;

    UPDATE public.hostel_leave_outing_requests
    SET status = 'REJECTED', rejection_reason = v_reason, approved_by = p_actor_id, approved_by_name = v_actor_name,
        version = version + 1, updated_by = p_actor_id, updated_at = NOW()
    WHERE id = p_request_id;

    INSERT INTO public.hostel_leave_outing_approvals (institute_id, request_id, approval_step, approver_user_id, approver_name, approver_role, action, remarks, acted_at)
    VALUES (p_institute_id, p_request_id, 1, p_actor_id, v_actor_name, 'Warden', 'REJECTED', v_reason, NOW());

    INSERT INTO public.hostel_student_activities (institute_id, student_id, admission_id, activity_type, title, description, badge_color, performed_by, performed_by_name)
    VALUES (p_institute_id, v_req.student_id, v_req.admission_id, 'LEAVE_REQUEST_REJECTED', v_req.request_type || ' request rejected by ' || v_actor_name, v_reason, 'red', p_actor_id, v_actor_name);

    PERFORM public.fn_emit_notification(
        p_institute_id, v_req.student_id,
        'Hostel ' || v_req.request_type || ' Rejected',
        'Your hostel ' || LOWER(v_req.request_type) || ' request (' || v_req.request_number || ') was rejected: ' || v_reason,
        'hostel_outing', 'Hostel', 'high', p_request_id, 'hostel_leave_outing_request', '/student/hostel', 'student', p_actor_id, v_actor_name
    );

    RETURN public.fn_hostel_leave_outing_get_by_id(p_institute_id, p_request_id);
END;
$function$;

-- Fix Staff Salary Advance Default Pending & Dynamic Notifications
CREATE OR REPLACE FUNCTION public.fn_request_staff_salary_advance(
    p_institute_id uuid,
    p_staff_id uuid,
    p_amount numeric,
    p_purpose_type text,
    p_reason text,
    p_repayment_months integer DEFAULT 3,
    p_user_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_adv_id UUID;
    v_monthly_ded NUMERIC(12,2);
    v_months INT := GREATEST(1, COALESCE(p_repayment_months, 3));
    v_staff_name TEXT;
BEGIN
    IF p_amount IS NULL OR p_amount <= 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Advance amount must be greater than zero');
    END IF;
    v_monthly_ded := ROUND(p_amount / v_months, 2);
    SELECT COALESCE(full_name, 'Staff Member') INTO v_staff_name FROM public.profiles WHERE id = p_staff_id LIMIT 1;

    INSERT INTO public.staff_salary_advances (
        institute_id, staff_id, amount, purpose_type, reason,
        repayment_months, monthly_deduction, amount_repaid, status, disbursed_at, approved_by
    ) VALUES (
        p_institute_id, p_staff_id, p_amount, p_purpose_type, p_reason,
        v_months, v_monthly_ded, 0.0, 'Pending', NULL, NULL
    ) RETURNING id INTO v_adv_id;

    PERFORM public.fn_emit_role_notifications(
        p_institute_id,
        ARRAY['admin', 'super_admin', 'owner', 'accountant'],
        ARRAY['staff_payroll.screen.main.view'],
        'Salary Advance Pending Approval: ' || COALESCE(v_staff_name, 'Staff'),
        COALESCE(v_staff_name, 'Staff') || ' requested salary advance of INR ' || p_amount::TEXT,
        'voucher_approval', 'Finance', 'normal', v_adv_id, 'salary_advance',
        '/admin/fees?tab=payroll&id=' || v_adv_id::TEXT, 'admin', p_user_id, jsonb_build_object('advance_id', v_adv_id)
    );

    RETURN jsonb_build_object('success', TRUE, 'status', 'Pending', 'message', 'Salary advance request submitted for approval', 'advance_id', v_adv_id, 'monthly_deduction', v_monthly_ded);
END;
$function$;

-- Fix Space Booking Decision (Facility Conflict + Reject Reason + Notifications)
CREATE OR REPLACE FUNCTION public.fn_space_booking_decide_approval(
    p_booking_id uuid,
    p_institute_id uuid,
    p_action character varying,
    p_user_id uuid,
    p_comments text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_old_status VARCHAR(30);
    v_new_status VARCHAR(30);
    v_user_name VARCHAR(150);
    v_booking RECORD;
    v_conflict RECORD;
    v_clean_comments TEXT := NULLIF(TRIM(COALESCE(p_comments, '')), '');
    v_requester UUID;
BEGIN
    SELECT * INTO v_booking FROM public.space_bookings WHERE id = p_booking_id AND institute_id = p_institute_id;
    IF v_booking.id IS NULL THEN RETURN jsonb_build_object('success', FALSE, 'message', 'Booking not found'); END IF;
    v_old_status := v_booking.status;
    v_requester := COALESCE(v_booking.requested_by, v_booking.created_by);
    SELECT COALESCE(full_name, 'Administrator') INTO v_user_name FROM public.profiles WHERE id = p_user_id;

    IF UPPER(p_action) = 'APPROVE' THEN
        SELECT * INTO v_conflict
        FROM public.fn_space_booking_check_conflict(
            p_institute_id, v_booking.room_id, v_booking.buffer_start_datetime, v_booking.buffer_end_datetime,
            p_booking_id, TRUE, v_booking.facility_id
        );
        IF v_conflict.has_conflict THEN
            UPDATE public.space_bookings SET status = 'Conflict', is_approved = FALSE, rejection_reason = 'Conflict with ' || COALESCE(v_conflict.conflicting_title, 'existing booking'), updated_at = NOW() WHERE id = p_booking_id;
            INSERT INTO public.space_booking_status_history (institute_id, booking_id, previous_status, new_status, changed_by, changed_by_name, remarks)
            VALUES (p_institute_id, p_booking_id, v_old_status, 'Conflict', p_user_id, v_user_name, 'Conflict detected');
            RETURN jsonb_build_object('success', FALSE, 'conflict', TRUE, 'booking_id', p_booking_id, 'new_status', 'Conflict', 'message', 'Space conflict detected');
        END IF;
        v_new_status := 'Approved';
        UPDATE public.space_bookings SET status = 'Approved', is_approved = TRUE, approved_by = p_user_id, approved_at = NOW(), updated_at = NOW() WHERE id = p_booking_id;
        UPDATE public.space_booking_approvals SET status = 'Approved', approver_user_id = p_user_id, comments = p_comments, decided_at = NOW() WHERE booking_id = p_booking_id;
    ELSIF UPPER(p_action) = 'REJECT' THEN
        IF v_clean_comments IS NULL THEN RETURN jsonb_build_object('success', FALSE, 'message', 'Rejection reason is required'); END IF;
        v_new_status := 'Rejected';
        UPDATE public.space_bookings SET status = 'Rejected', is_approved = FALSE, rejection_reason = v_clean_comments, updated_at = NOW() WHERE id = p_booking_id;
        UPDATE public.space_booking_approvals SET status = 'Rejected', approver_user_id = p_user_id, comments = v_clean_comments, decided_at = NOW() WHERE booking_id = p_booking_id;
    ELSIF UPPER(p_action) = 'CANCEL' THEN
        v_new_status := 'Cancelled';
        UPDATE public.space_bookings SET status = 'Cancelled', cancelled_by = p_user_id, cancelled_at = NOW(), cancellation_reason = p_comments, updated_at = NOW() WHERE id = p_booking_id;
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'message', 'Invalid approval action');
    END IF;

    INSERT INTO public.space_booking_status_history (institute_id, booking_id, previous_status, new_status, changed_by, changed_by_name, remarks)
    VALUES (p_institute_id, p_booking_id, v_old_status, v_new_status, p_user_id, v_user_name, p_comments);

    IF v_requester IS NOT NULL AND v_requester <> p_user_id THEN
        PERFORM public.fn_emit_notification(
            p_institute_id, v_requester,
            'Space Booking ' || v_new_status || ': ' || COALESCE(v_booking.title, v_booking.booking_ref),
            'Your booking request was ' || LOWER(v_new_status) || CASE WHEN v_clean_comments IS NOT NULL THEN ': ' || v_clean_comments ELSE '.' END,
            'booking', 'Space Booking', CASE WHEN v_new_status = 'Rejected' THEN 'high' ELSE 'normal' END,
            p_booking_id, 'space_booking', '/admin/space-booking?booking_id=' || p_booking_id::TEXT, 'all', p_user_id, v_user_name
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'conflict', FALSE, 'booking_id', p_booking_id, 'previous_status', v_old_status, 'new_status', v_new_status);
END;
$function$;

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
    SELECT * INTO v_row FROM public.finance_manual_entries WHERE id = p_voucher_id AND institute_id = p_institute_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Financial voucher not found'); END IF;

    IF v_act IN ('APPROVE', 'APPROVED') THEN
        IF v_row.created_by IS NOT NULL AND v_row.created_by = p_actor_id THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Creator cannot self-approve a financial voucher');
        END IF;
        v_new_status := 'Approved';
    ELSIF v_act IN ('REJECT', 'REJECTED') THEN
        IF v_clean_reason IS NULL THEN RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Rejection reason is required'); END IF;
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
    WHERE id = p_voucher_id RETURNING * INTO v_row;

    IF v_row.created_by IS NOT NULL AND v_row.created_by <> p_actor_id THEN
        PERFORM public.fn_emit_notification(
            p_institute_id, v_row.created_by,
            'Voucher ' || v_new_status || ': ' || v_row.title,
            'Your ' || v_row.entry_type || ' voucher was ' || LOWER(v_new_status) || CASE WHEN v_clean_reason IS NOT NULL THEN ': ' || v_clean_reason ELSE '.' END,
            'voucher_approval', 'Finance', CASE WHEN v_new_status = 'Rejected' THEN 'high' ELSE 'normal' END,
            p_voucher_id, 'voucher', '/admin/fees?id=' || p_voucher_id::TEXT, 'all', p_actor_id, NULL
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$function$;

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

INSERT INTO public.schema_migrations (version)
VALUES ('056_security_approvals_and_fixes.sql')
ON CONFLICT (version) DO NOTHING;

COMMIT;
