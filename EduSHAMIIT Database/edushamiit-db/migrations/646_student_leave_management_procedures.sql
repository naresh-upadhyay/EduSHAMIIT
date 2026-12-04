-- ============================================================================
-- Migration 646: Student Leave Management Stored Procedures, RBAC & Portal Sync
-- ============================================================================
-- Description:
--   1. Seeds student-applicable leave types (Family Event, Urgent Work,
--      Sports Competition, Others) across all schools without overwriting
--      existing custom configurations.
--   2. Backfills billable_days and leave_type_id on historical leave_applications.
--   3. Registers RBAC permission 'attendance.screen.main.tab.students_leave.view'
--      and grants it to roles holding 'attendance.screen.main.tab.leaves.view'.
--   4. Enhances fn_process_leave_action to support cancelling approved leaves
--      with automatic daily/staff attendance ON_LEAVE cleanup and balance sync.
--   5. Adds dedicated PostgreSQL stored procedures/functions for:
--      - fn_get_student_leave_dashboard (Admin Students Leave Management tab)
--      - fn_get_student_leave_balances  (Admin Student Leave Balances sub-tab)
--      - fn_get_students_for_leave_picker (Admin Apply Leave Student Picker)
--      - fn_get_my_leave_portal         (Student/Teacher Leave Portal GET)
--      - fn_update_my_leave_request     (Student/Teacher Leave Portal PATCH)
--      - fn_cancel_or_delete_my_leave_request (Student/Teacher Portal DELETE)
-- ============================================================================

-- 1. SEED STUDENT-FRIENDLY LEAVE TYPES PER SCHOOL (idempotent)
DO $$
DECLARE
    r_school RECORD;
BEGIN
    FOR r_school IN (SELECT id FROM public.schools) LOOP
        INSERT INTO public.leave_types (
            school_id, name, code, category, annual_entitlement,
            carry_forward_allowed, max_carry_forward, doc_required, doc_required_after_days,
            allow_half_day, applicable_roles, color_hex, is_active
        ) VALUES
            (r_school.id, 'Family Event', 'FE', 'PAID', 10.0, FALSE, 0.0, FALSE, 3.0, TRUE, ARRAY['student'], '#8B5CF6', TRUE),
            (r_school.id, 'Urgent Work', 'UW', 'PAID', 8.0, FALSE, 0.0, FALSE, 2.0, TRUE, ARRAY['student'], '#06B6D4', TRUE),
            (r_school.id, 'Sports Competition', 'SC', 'SPECIAL', 15.0, FALSE, 0.0, TRUE, 1.0, FALSE, ARRAY['student'], '#EC4899', TRUE),
            (r_school.id, 'Others', 'OTH', 'PAID', 10.0, FALSE, 0.0, FALSE, 3.0, TRUE, ARRAY['student'], '#64748B', TRUE)
        ON CONFLICT (school_id, code) DO NOTHING;
    END LOOP;
END $$;

-- Remove 'student' from staff-only leave types (Maternity, Paternity, Earned, Comp Off)
UPDATE public.leave_types
SET applicable_roles = array_remove(applicable_roles, 'student'),
    updated_at = NOW()
WHERE UPPER(code) IN ('MAT', 'PAT', 'EL', 'CO')
  AND 'student' = ANY(applicable_roles);

-- 2. BACKFILL leave_type_id & billable_days ON HISTORICAL APPLICATIONS
UPDATE public.leave_applications la
SET leave_type_id = lt.id,
    leave_type = lt.name
FROM public.leave_types lt
WHERE la.leave_type_id IS NULL
  AND (lt.school_id = la.school_id OR lt.school_id IS NULL)
  AND (
      UPPER(lt.name) = UPPER(la.leave_type)
      OR UPPER(lt.code) = UPPER(la.leave_type)
      OR (LOWER(TRIM(la.leave_type)) = 'sick' AND UPPER(lt.code) = 'SL')
      OR (LOWER(TRIM(la.leave_type)) = 'casual' AND UPPER(lt.code) = 'CL')
      OR (LOWER(TRIM(la.leave_type)) = 'medical' AND UPPER(lt.code) = 'ML')
      OR (LOWER(TRIM(la.leave_type)) IN ('other', 'others') AND UPPER(lt.code) = 'OTH')
  );

UPDATE public.leave_applications
SET billable_days = CASE
    WHEN half_day_type IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5
    ELSE GREATEST(1, (end_date - start_date + 1))::NUMERIC(5, 1)
END
WHERE billable_days IS NULL;

-- 3. RBAC CATALOG & ROLE PERMISSIONS FOR 'Students Leave' TAB
INSERT INTO public.rbac_permission_catalog (
    permission_key, module_id, module_name, portal, pillar, screen_key,
    tab_key, resource_type, action, label, route_pattern, parent_key,
    display_order, is_sensitive, available_scopes, endpoint_patterns
)
VALUES (
    'attendance.screen.main.tab.students_leave.view',
    'attendance',
    'Attendance Hub',
    'ADMIN',
    'Academic & Campus',
    'main',
    'students_leave',
    'TAB',
    'view',
    'Students Leave',
    '/admin/attendance',
    'attendance.screen.main.view',
    477,
    FALSE,
    ARRAY['ALL_INSTITUTES','INSTITUTE','CAMPUS','DEPARTMENT','CLASS_SECTION','SELF']::text[],
    '["GET /attendance/student-leave/*"]'::jsonb
)
ON CONFLICT (permission_key) DO UPDATE SET
    label = EXCLUDED.label,
    tab_key = EXCLUDED.tab_key,
    parent_key = EXCLUDED.parent_key,
    route_pattern = EXCLUDED.route_pattern;

INSERT INTO public.rbac_role_permissions (role_id, permission_key, effect, scope_level, is_draft)
SELECT DISTINCT rrp.role_id, 'attendance.screen.main.tab.students_leave.view', rrp.effect, rrp.scope_level, rrp.is_draft
FROM public.rbac_role_permissions rrp
WHERE rrp.permission_key = 'attendance.screen.main.tab.leaves.view'
  AND NOT EXISTS (
      SELECT 1 FROM public.rbac_role_permissions existing
      WHERE existing.role_id = rrp.role_id
        AND existing.permission_key = 'attendance.screen.main.tab.students_leave.view'
        AND existing.is_draft = rrp.is_draft
  );

-- 4. ENHANCE fn_process_leave_action (support cancelling approved leaves + preserve allocated_days)
CREATE OR REPLACE FUNCTION public.fn_process_leave_action(
    p_school_id UUID,
    p_leave_id UUID,
    p_action VARCHAR,
    p_actor_id UUID,
    p_remarks TEXT DEFAULT NULL
)
RETURNS JSONB AS $function$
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
    v_eff_school UUID;
BEGIN
    SELECT la.*, COALESCE(la.applicant_role, p.role) AS resolved_role, p.full_name AS applicant_name
    INTO v_leave
    FROM public.leave_applications la
    JOIN public.profiles p ON p.id = la.applicant_id
    WHERE la.id = p_leave_id;

    IF v_leave.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'message', 'Leave application not found');
    END IF;

    IF UPPER(p_action) = 'APPROVE' THEN
        v_new_status := 'approved';
    ELSIF UPPER(p_action) = 'REJECT' THEN
        v_new_status := 'rejected';
    ELSIF UPPER(p_action) = 'CANCEL' THEN
        v_new_status := 'cancelled';
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'message', 'Invalid action: ' || p_action);
    END IF;

    IF LOWER(v_leave.status) = 'pending' THEN
        NULL; -- Approve, Reject, Cancel all valid
    ELSIF LOWER(v_leave.status) = 'approved' AND v_new_status = 'cancelled' THEN
        NULL; -- Allow admin to cancel/withdraw an approved leave
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'message', 'Leave application has already been ' || v_leave.status);
    END IF;

    v_eff_school := COALESCE(p_school_id, v_leave.school_id, '11111111-1111-1111-1111-111111111111'::UUID);

    -- 1. Update Current Application Status
    UPDATE public.leave_applications
    SET status = v_new_status,
        approved_by = CASE WHEN v_new_status = 'approved' THEN p_actor_id ELSE approved_by END,
        approved_at = CASE WHEN v_new_status = 'approved' THEN NOW() ELSE approved_at END,
        reviewed_by = p_actor_id,
        reviewed_at = NOW(),
        rejection_reason = CASE WHEN v_new_status = 'rejected' THEN p_remarks ELSE rejection_reason END,
        remarks = CASE WHEN p_remarks IS NOT NULL AND TRIM(p_remarks) != '' THEN p_remarks ELSE remarks END,
        updated_at = NOW()
    WHERE id = p_leave_id;

    -- 2. If an approved leave was cancelled, clear ON_LEAVE attendance lock for those dates
    IF LOWER(v_leave.status) = 'approved' AND v_new_status = 'cancelled' THEN
        IF LOWER(COALESCE(v_leave.resolved_role, '')) = 'student' THEN
            DELETE FROM public.attendance_daily_records
            WHERE student_id = v_leave.applicant_id
              AND (school_id = v_eff_school OR school_id IS NULL)
              AND attendance_date BETWEEN v_leave.start_date AND v_leave.end_date
              AND UPPER(status) = 'ON_LEAVE'
              AND COALESCE(is_overridden, FALSE) = FALSE;
        ELSE
            DELETE FROM public.attendance_staff_records
            WHERE employee_id = v_leave.applicant_id
              AND (school_id = v_eff_school OR school_id IS NULL)
              AND attendance_date BETWEEN v_leave.start_date AND v_leave.end_date
              AND UPPER(status) = 'ON_LEAVE';
        END IF;
    END IF;

    -- 3. Dynamically Recalculate All Active Applications for Applicant (Auto-Absorb Freed Days!)
    PERFORM public.fn_recalculate_applicant_leave_applications(v_leave.applicant_id, v_eff_school);

    -- 4. Resolve Academic Year
    v_acad_year := public.fn_resolve_academic_year(v_leave.start_date, v_leave.school_id);

    -- 5. Synchronize & Recalculate Leave Balances (preserving custom allocated_days)
    FOR v_lt IN (
        SELECT id, name, annual_entitlement
        FROM public.leave_types
        WHERE (school_id = v_eff_school OR school_id IS NULL)
          AND is_active = TRUE
    ) LOOP
        SELECT COALESCE(SUM(la.billable_days), 0.0)
        INTO v_actual_used
        FROM public.leave_applications la
        WHERE la.applicant_id = v_leave.applicant_id
          AND (la.leave_type_id = v_lt.id OR UPPER(la.leave_type) = UPPER(v_lt.name))
          AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
          AND LOWER(la.status) = 'approved';

        SELECT COALESCE(SUM(la.billable_days), 0.0)
        INTO v_actual_pending
        FROM public.leave_applications la
        WHERE la.applicant_id = v_leave.applicant_id
          AND (la.leave_type_id = v_lt.id OR UPPER(la.leave_type) = UPPER(v_lt.name))
          AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
          AND LOWER(la.status) = 'pending';

        INSERT INTO public.leave_balances (
            school_id, user_id, leave_type_id, academic_year,
            allocated_days, used_days, pending_days, carried_forward_days, updated_at
        )
        VALUES (
            v_eff_school,
            v_leave.applicant_id,
            v_lt.id,
            v_acad_year,
            COALESCE(v_lt.annual_entitlement, 12.0),
            v_actual_used,
            v_actual_pending,
            0.0,
            NOW()
        )
        ON CONFLICT (school_id, user_id, leave_type_id, academic_year)
        DO UPDATE SET
            used_days = EXCLUDED.used_days,
            pending_days = EXCLUDED.pending_days,
            updated_at = NOW();
    END LOOP;

    -- 6. Synchronize with Daily Attendance if Approved
    IF v_new_status = 'approved' THEN
        IF LOWER(COALESCE(v_leave.resolved_role, '')) = 'student' THEN
            SELECT class_id, section_id INTO v_class_id, v_section_id
            FROM public.student_class_assignments
            WHERE student_id = v_leave.applicant_id
              AND (school_id = v_eff_school OR school_id IS NULL)
            ORDER BY (LOWER(COALESCE(status, 'active')) = 'active') DESC, assigned_at DESC NULLS LAST
            LIMIT 1;

            v_cur_date := v_leave.start_date;
            WHILE v_cur_date <= v_leave.end_date LOOP
                INSERT INTO public.attendance_daily_records (
                    school_id, student_id, class_id, section_id, attendance_date, status, remarks, is_locked, is_all_day, created_by, updated_by
                )
                VALUES (
                    v_eff_school, v_leave.applicant_id, v_class_id, v_section_id, v_cur_date, 'ON_LEAVE',
                    'Approved Leave: ' || v_leave.leave_type || ' (' || COALESCE(v_leave.reason, '') || ')', TRUE, TRUE, p_actor_id, p_actor_id
                )
                ON CONFLICT (school_id, student_id, attendance_date)
                DO UPDATE SET status = 'ON_LEAVE', remarks = EXCLUDED.remarks, is_locked = TRUE, updated_by = p_actor_id, updated_at = NOW();

                v_cur_date := v_cur_date + 1;
            END LOOP;
        ELSE
            v_cur_date := v_leave.start_date;
            WHILE v_cur_date <= v_leave.end_date LOOP
                INSERT INTO public.attendance_staff_records (
                    school_id, employee_id, attendance_date, status, remarks, created_by, updated_by
                )
                VALUES (
                    v_eff_school, v_leave.applicant_id, v_cur_date, 'ON_LEAVE',
                    'Approved Leave: ' || v_leave.leave_type || ' (' || COALESCE(v_leave.reason, '') || ')', p_actor_id, p_actor_id
                )
                ON CONFLICT (school_id, employee_id, attendance_date)
                DO UPDATE SET status = 'ON_LEAVE', remarks = EXCLUDED.remarks, updated_by = p_actor_id, updated_at = NOW();

                v_cur_date := v_cur_date + 1;
            END LOOP;
        END IF;
    END IF;

    -- 7. Insert Immutable Audit Log
    INSERT INTO public.attendance_audit_logs (
        school_id, user_id, action, record_type, record_id,
        new_value, reason
    )
    VALUES (
        v_eff_school, v_leave.applicant_id,
        'LEAVE_' || UPPER(v_new_status), 'LEAVE_APPLICATION', p_leave_id,
        jsonb_build_object('request_code', v_leave.request_code, 'action', p_action, 'actor_id', p_actor_id),
        p_remarks
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'message', 'Leave request ' || v_new_status || ' successfully',
        'data', jsonb_build_object(
            'id', p_leave_id,
            'status', v_new_status,
            'request_code', v_leave.request_code
        )
    );
END;
$function$ LANGUAGE plpgsql;

-- 5. STORED PROCEDURE: fn_get_student_leave_dashboard
DROP FUNCTION IF EXISTS public.fn_get_student_leave_dashboard;
CREATE OR REPLACE FUNCTION public.fn_get_student_leave_dashboard(
    p_school_id UUID,
    p_class_filter VARCHAR DEFAULT 'ALL',
    p_section_filter VARCHAR DEFAULT 'ALL',
    p_status VARCHAR DEFAULT 'ALL',
    p_leave_type VARCHAR DEFAULT 'ALL',
    p_search VARCHAR DEFAULT '',
    p_from_date DATE DEFAULT NULL,
    p_to_date DATE DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10,
    p_academic_year VARCHAR DEFAULT NULL
)
RETURNS JSONB AS $function$
DECLARE
    v_acad_year VARCHAR;
    v_offset INT;
    v_search_pattern TEXT;
    v_kpi JSONB;
    v_requests JSONB;
    v_class_breakdown JSONB;
    v_upcoming JSONB;
    v_available_classes JSONB;
    v_available_sections JSONB;
    v_total_requests INT := 0;
BEGIN
    IF p_academic_year IS NOT NULL AND UPPER(TRIM(p_academic_year)) != 'ALL' AND TRIM(p_academic_year) != '' THEN
        v_acad_year := public.fn_normalize_academic_year(p_academic_year);
    ELSE
        v_acad_year := NULL;
    END IF;

    v_offset := GREATEST(0, (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1));
    v_search_pattern := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';

    -- 1. KPI Summary for Students (filtered by class & section & academic year if provided)
    WITH student_apps AS (
        SELECT
            la.id,
            la.applicant_id,
            la.status,
            la.start_date,
            la.end_date,
            COALESCE(ac.id::TEXT, '') AS class_id_str,
            COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS resolved_class_name,
            COALESCE(asec.id::TEXT, '') AS section_id_str,
            COALESCE(asec.name, '—') AS resolved_section_name
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id
        LEFT JOIN LATERAL (
            SELECT sca.class_id, sca.section_id, sca.roll_number
            FROM public.student_class_assignments sca
            WHERE sca.student_id = p.id
              AND (sca.school_id = la.school_id OR p_school_id IS NULL OR sca.school_id = p_school_id)
            ORDER BY (LOWER(COALESCE(sca.status, 'active')) = 'active') DESC, sca.assigned_at DESC NULLS LAST
            LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id
        WHERE (p_school_id IS NULL OR la.school_id = p_school_id OR la.school_id IS NULL)
          AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student'
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
    ),
    scoped_apps AS (
        SELECT * FROM student_apps sa
        WHERE (UPPER(COALESCE(p_class_filter, 'ALL')) = 'ALL'
               OR sa.class_id_str = p_class_filter
               OR LOWER(sa.resolved_class_name) = LOWER(p_class_filter))
          AND (UPPER(COALESCE(p_section_filter, 'ALL')) = 'ALL'
               OR sa.section_id_str = p_section_filter
               OR LOWER(sa.resolved_section_name) = LOWER(p_section_filter))
    )
    SELECT jsonb_build_object(
        'total_requests', COUNT(*),
        'approved_leaves', COUNT(*) FILTER (WHERE LOWER(status) = 'approved'),
        'pending_requests', COUNT(*) FILTER (WHERE LOWER(status) = 'pending'),
        'rejected_leaves', COUNT(*) FILTER (WHERE LOWER(status) = 'rejected'),
        'cancelled_leaves', COUNT(*) FILTER (WHERE LOWER(status) = 'cancelled'),
        'on_leave_today', COUNT(DISTINCT applicant_id) FILTER (
            WHERE LOWER(status) = 'approved'
              AND CURRENT_DATE BETWEEN start_date AND end_date
        ),
        'approved_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(status) = 'approved')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'pending_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(status) = 'pending')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'rejected_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(status) = 'rejected')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'cancelled_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(status) = 'cancelled')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1)
    )
    INTO v_kpi
    FROM scoped_apps;

    -- 2. Class-wise Leave Breakdown for Sidebar
    WITH class_stats AS (
        SELECT
            COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
            COUNT(*)::INT AS total_requests,
            COUNT(*) FILTER (WHERE LOWER(la.status) = 'pending')::INT AS pending_count,
            COUNT(*) FILTER (WHERE LOWER(la.status) = 'approved')::INT AS approved_count
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id
        LEFT JOIN LATERAL (
            SELECT sca.class_id
            FROM public.student_class_assignments sca
            WHERE sca.student_id = p.id
            ORDER BY (LOWER(COALESCE(sca.status, 'active')) = 'active') DESC, sca.assigned_at DESC NULLS LAST
            LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        WHERE (p_school_id IS NULL OR la.school_id = p_school_id OR la.school_id IS NULL)
          AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student'
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
        GROUP BY COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned')
        ORDER BY COUNT(*) DESC, class_name ASC
        LIMIT 8
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(cs)), '[]'::jsonb)
    INTO v_class_breakdown
    FROM class_stats cs;

    -- 3. Filtered Paginated Student Leave Requests
    WITH filtered_apps AS (
        SELECT
            la.id,
            COALESCE(NULLIF(la.request_code, ''), 'LV-' || UPPER(SUBSTRING(la.id::TEXT FROM 1 FOR 6))) AS request_code,
            la.applicant_id,
            p.full_name AS student_name,
            p.full_name AS applicant_name,
            p.avatar_url,
            COALESCE(NULLIF(TRIM(sca.roll_number), ''), p.roll_number::TEXT, '') AS roll_number,
            COALESCE(p.admission_number, '') AS admission_number,
            COALESCE(ac.id::TEXT, '') AS class_id,
            COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
            COALESCE(asec.id::TEXT, '') AS section_id,
            COALESCE(asec.name, '—') AS section_name,
            COALESCE(NULLIF(TRIM(la.contact_number), ''), NULLIF(TRIM(p.guardian_phone), ''), NULLIF(TRIM(p.father_phone), ''), NULLIF(TRIM(p.mother_phone), ''), p.phone, '') AS guardian_phone,
            p.email AS student_email,
            'student'::TEXT AS applicant_role,
            la.leave_type_id,
            COALESCE(lt.name, la.leave_type) AS leave_type,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex,
            COALESCE(lt.color_hex, '#4F46E5') AS leave_type_color,
            la.start_date,
            la.end_date,
            COALESCE(
                la.billable_days,
                la.duration_days::NUMERIC(5, 1),
                CASE
                    WHEN la.half_day_type IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5
                    ELSE GREATEST(1, (la.end_date - la.start_date + 1))::NUMERIC(5, 1)
                END
            ) AS billable_days,
            COALESCE(
                la.billable_days,
                la.duration_days::NUMERIC(5, 1),
                CASE
                    WHEN la.half_day_type IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5
                    ELSE GREATEST(1, (la.end_date - la.start_date + 1))::NUMERIC(5, 1)
                END
            ) AS days_count,
            GREATEST(1, (la.end_date - la.start_date + 1))::INT AS total_calendar_days,
            COALESCE(la.holidays_count, 0) AS holidays_count,
            COALESCE(la.overlap_days_count, 0) AS overlap_days_count,
            COALESCE(la.half_day_type, 'FULL_DAY') AS half_day_type,
            la.reason,
            LOWER(COALESCE(la.status, 'pending')) AS status,
            la.attachment_url,
            la.contact_number,
            la.remarks,
            la.rejection_reason,
            COALESCE(ap.full_name, rev.full_name) AS approved_by_name,
            COALESCE(la.applied_at, la.created_at) AS applied_at,
            la.created_at,
            la.approved_at
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id
        LEFT JOIN LATERAL (
            SELECT sca2.class_id, sca2.section_id, sca2.roll_number
            FROM public.student_class_assignments sca2
            WHERE sca2.student_id = p.id
              AND (sca2.school_id = la.school_id OR p_school_id IS NULL OR sca2.school_id = p_school_id)
            ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST
            LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex
            FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type))
              AND (lt2.school_id = la.school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id IS NOT NULL) DESC
            LIMIT 1
        ) lt ON TRUE
        LEFT JOIN public.profiles ap ON ap.id = la.approved_by
        LEFT JOIN public.profiles rev ON rev.id = la.reviewed_by
        WHERE (p_school_id IS NULL OR la.school_id = p_school_id OR la.school_id IS NULL)
          AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student'
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
          AND (
              UPPER(COALESCE(p_class_filter, 'ALL')) = 'ALL'
              OR COALESCE(ac.id::TEXT, '') = p_class_filter
              OR LOWER(COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned')) = LOWER(p_class_filter)
          )
          AND (
              UPPER(COALESCE(p_section_filter, 'ALL')) = 'ALL'
              OR COALESCE(asec.id::TEXT, '') = p_section_filter
              OR LOWER(COALESCE(asec.name, '—')) = LOWER(p_section_filter)
          )
          AND (UPPER(COALESCE(p_status, 'ALL')) = 'ALL' OR LOWER(la.status) = LOWER(p_status))
          AND (
              UPPER(COALESCE(p_leave_type, 'ALL')) = 'ALL'
              OR UPPER(COALESCE(lt.name, la.leave_type)) = UPPER(p_leave_type)
              OR UPPER(la.leave_type) = UPPER(p_leave_type)
              OR (la.leave_type_id IS NOT NULL AND la.leave_type_id::TEXT = p_leave_type)
          )
          AND (p_from_date IS NULL OR la.end_date >= p_from_date)
          AND (p_to_date IS NULL OR la.start_date <= p_to_date)
          AND (
              p_search IS NULL OR TRIM(p_search) = '' OR
              LOWER(COALESCE(la.request_code, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(p.full_name, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(p.admission_number, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(sca.roll_number, p.roll_number::TEXT, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(ac.name, p.class, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(la.leave_type, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(la.reason, '')) LIKE v_search_pattern
          )
    ),
    paged_apps AS (
        SELECT * FROM filtered_apps
        ORDER BY
            CASE WHEN LOWER(status) = 'pending' THEN 0 ELSE 1 END ASC,
            created_at DESC
        LIMIT GREATEST(p_page_size, 1) OFFSET v_offset
    )
    SELECT
        (SELECT COUNT(*)::INT FROM filtered_apps),
        COALESCE((SELECT jsonb_agg(to_jsonb(pa)) FROM paged_apps pa), '[]'::jsonb)
    INTO v_total_requests, v_requests;

    -- 4. Students On Leave Today / Upcoming (next 30 days)
    SELECT COALESCE(jsonb_agg(u), '[]'::jsonb)
    INTO v_upcoming
    FROM (
        SELECT
            la.id,
            la.applicant_id,
            p.full_name AS student_name,
            p.full_name AS applicant_name,
            p.avatar_url,
            COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
            COALESCE(asec.name, '—') AS section_name,
            COALESCE(lt.name, la.leave_type) AS leave_type,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex,
            la.start_date,
            la.end_date,
            (CURRENT_DATE BETWEEN la.start_date AND la.end_date) AS is_on_leave_today,
            CASE
                WHEN la.start_date = la.end_date THEN TO_CHAR(la.start_date, 'DD Mon')
                WHEN TO_CHAR(la.start_date, 'Mon') = TO_CHAR(la.end_date, 'Mon') THEN TO_CHAR(la.start_date, 'DD') || ' - ' || TO_CHAR(la.end_date, 'DD Mon')
                ELSE TO_CHAR(la.start_date, 'DD Mon') || ' - ' || TO_CHAR(la.end_date, 'DD Mon')
            END AS date_range_formatted,
            COALESCE(la.billable_days, la.duration_days::NUMERIC(5,1), 1.0) AS billable_days,
            la.status
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id
        LEFT JOIN LATERAL (
            SELECT sca2.class_id, sca2.section_id
            FROM public.student_class_assignments sca2
            WHERE sca2.student_id = p.id
            ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST
            LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex
            FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type))
              AND (lt2.school_id = la.school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id IS NOT NULL) DESC
            LIMIT 1
        ) lt ON TRUE
        WHERE (p_school_id IS NULL OR la.school_id = p_school_id OR la.school_id IS NULL)
          AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student'
          AND LOWER(la.status) = 'approved'
          AND la.end_date >= CURRENT_DATE
          AND la.start_date <= (CURRENT_DATE + INTERVAL '30 days')
        ORDER BY (CURRENT_DATE BETWEEN la.start_date AND la.end_date) DESC, la.start_date ASC
        LIMIT 10
    ) u;

    -- 5. Available Classes & Sections for Filter Dropdowns
    SELECT COALESCE(jsonb_agg(to_jsonb(c) ORDER BY c.display_order ASC, c.name ASC), '[]'::jsonb)
    INTO v_available_classes
    FROM (
        SELECT ac.id::TEXT AS id, ac.name, COALESCE(ac.display_order, 999) AS display_order
        FROM public.academic_classes ac
        WHERE (p_school_id IS NULL OR ac.school_id = p_school_id)
          AND ac.deleted_at IS NULL
          AND UPPER(COALESCE(ac.status, 'ACTIVE')) = 'ACTIVE'
    ) c;

    SELECT COALESCE(jsonb_agg(to_jsonb(s) ORDER BY s.display_order ASC, s.name ASC), '[]'::jsonb)
    INTO v_available_sections
    FROM (
        SELECT asec.id::TEXT AS id, asec.name, asec.class_id::TEXT AS class_id,
               COALESCE(asec.display_order, 999) AS display_order
        FROM public.academic_sections asec
        WHERE (p_school_id IS NULL OR asec.school_id = p_school_id)
          AND asec.deleted_at IS NULL
          AND UPPER(COALESCE(asec.status, 'ACTIVE')) = 'ACTIVE'
    ) s;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'academic_year', COALESCE(v_acad_year, public.fn_resolve_academic_year(CURRENT_DATE, p_school_id)),
            'kpi', COALESCE(v_kpi, '{}'::jsonb),
            'requests', COALESCE(v_requests, '[]'::jsonb),
            'class_breakdown', COALESCE(v_class_breakdown, '[]'::jsonb),
            'upcoming_leaves', COALESCE(v_upcoming, '[]'::jsonb),
            'available_classes', COALESCE(v_available_classes, '[]'::jsonb),
            'available_sections', COALESCE(v_available_sections, '[]'::jsonb),
            'page', GREATEST(p_page, 1),
            'page_size', GREATEST(p_page_size, 1),
            'total_count', v_total_requests,
            'total_pages', GREATEST(1, CEIL(GREATEST(v_total_requests, 1)::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC))
        )
    );
END;
$function$ LANGUAGE plpgsql;

-- 6. STORED PROCEDURE: fn_get_student_leave_balances
DROP FUNCTION IF EXISTS public.fn_get_student_leave_balances;
CREATE OR REPLACE FUNCTION public.fn_get_student_leave_balances(
    p_school_id UUID,
    p_academic_year VARCHAR DEFAULT '2026-2027',
    p_class_filter VARCHAR DEFAULT 'ALL',
    p_section_filter VARCHAR DEFAULT 'ALL',
    p_search VARCHAR DEFAULT '',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10
)
RETURNS JSONB AS $function$
DECLARE
    v_acad_year VARCHAR;
    v_offset INT;
    v_search_pattern TEXT;
    v_total_students INT := 0;
    v_students JSONB;
BEGIN
    v_acad_year := COALESCE(public.fn_normalize_academic_year(p_academic_year), public.fn_resolve_academic_year(CURRENT_DATE, p_school_id));
    v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1);
    v_search_pattern := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';

    WITH matching_students AS (
        SELECT
            p.id,
            p.full_name,
            p.avatar_url,
            COALESCE(NULLIF(TRIM(sca.roll_number), ''), p.roll_number::TEXT, 'STU') AS roll_number,
            COALESCE(p.admission_number, '') AS admission_number,
            COALESCE(ac.id::TEXT, '') AS class_id,
            COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
            COALESCE(asec.id::TEXT, '') AS section_id,
            COALESCE(asec.name, '—') AS section_name
        FROM public.profiles p
        LEFT JOIN LATERAL (
            SELECT sca2.class_id, sca2.section_id, sca2.roll_number
            FROM public.student_class_assignments sca2
            WHERE sca2.student_id = p.id
              AND (p_school_id IS NULL OR sca2.school_id = p_school_id)
            ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST
            LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id
        WHERE (p_school_id IS NULL OR p.school_id = p_school_id)
          AND LOWER(COALESCE(p.role, '')) = 'student'
          AND LOWER(COALESCE(p.status, 'active')) = 'active'
          AND (
              UPPER(COALESCE(p_class_filter, 'ALL')) = 'ALL'
              OR COALESCE(ac.id::TEXT, '') = p_class_filter
              OR LOWER(COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned')) = LOWER(p_class_filter)
          )
          AND (
              UPPER(COALESCE(p_section_filter, 'ALL')) = 'ALL'
              OR COALESCE(asec.id::TEXT, '') = p_section_filter
              OR LOWER(COALESCE(asec.name, '—')) = LOWER(p_section_filter)
          )
          AND (
              p_search IS NULL OR TRIM(p_search) = '' OR
              LOWER(COALESCE(p.full_name, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(p.email, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(p.admission_number, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(sca.roll_number, p.roll_number::TEXT, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(ac.name, p.class, '')) LIKE v_search_pattern
          )
    ),
    paged_students AS (
        SELECT * FROM matching_students
        ORDER BY class_name ASC, full_name ASC, id ASC
        LIMIT GREATEST(p_page_size, 1) OFFSET v_offset
    ),
    student_leave_types AS (
        SELECT DISTINCT ON (LOWER(lt.code))
            lt.id, lt.name, lt.code, lt.color_hex, lt.annual_entitlement
        FROM public.leave_types lt
        WHERE (p_school_id IS NULL OR lt.school_id = p_school_id OR lt.school_id IS NULL)
          AND lt.is_active = TRUE
          AND (
              lt.applicable_roles IS NULL
              OR array_length(lt.applicable_roles, 1) IS NULL
              OR array_length(lt.applicable_roles, 1) = 0
              OR 'all' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r))
              OR 'student' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r))
          )
        ORDER BY LOWER(lt.code) ASC, (CASE WHEN lt.school_id = p_school_id THEN 0 ELSE 1 END) ASC
    ),
    computed_balances AS (
        SELECT
            ps.id AS user_id,
            ps.full_name,
            ps.avatar_url,
            ps.roll_number,
            ps.admission_number,
            ps.class_id,
            ps.class_name,
            ps.section_id,
            ps.section_name,
            COALESCE(
                jsonb_agg(
                    jsonb_build_object(
                        'id', COALESCE(lb.id, gen_random_uuid()),
                        'leave_type_id', slt.id,
                        'leave_type_name', slt.name,
                        'leave_type_code', slt.code,
                        'color_hex', COALESCE(slt.color_hex, '#4F46E5'),
                        'allocated_days', COALESCE(lb.allocated_days, slt.annual_entitlement),
                        'used_days', COALESCE(app_agg.used_days, lb.used_days, 0.0),
                        'pending_days', COALESCE(app_agg.pending_days, lb.pending_days, 0.0),
                        'carried_forward_days', COALESCE(lb.carried_forward_days, 0.0),
                        'available_days', GREATEST(
                            0.0,
                            COALESCE(lb.allocated_days, slt.annual_entitlement)
                            + COALESCE(lb.carried_forward_days, 0.0)
                            - COALESCE(app_agg.used_days, lb.used_days, 0.0)
                            - COALESCE(app_agg.pending_days, lb.pending_days, 0.0)
                        )
                    ) ORDER BY slt.name ASC, slt.id ASC
                ) FILTER (WHERE slt.id IS NOT NULL),
                '[]'::jsonb
            ) AS balances,
            COALESCE(SUM(COALESCE(lb.allocated_days, slt.annual_entitlement) + COALESCE(lb.carried_forward_days, 0.0)), 0.0) AS total_allocated,
            COALESCE(SUM(COALESCE(app_agg.used_days, lb.used_days, 0.0)), 0.0) AS total_used,
            COALESCE(SUM(COALESCE(app_agg.pending_days, lb.pending_days, 0.0)), 0.0) AS total_pending,
            COALESCE(SUM(GREATEST(
                0.0,
                COALESCE(lb.allocated_days, slt.annual_entitlement)
                + COALESCE(lb.carried_forward_days, 0.0)
                - COALESCE(app_agg.used_days, lb.used_days, 0.0)
                - COALESCE(app_agg.pending_days, lb.pending_days, 0.0)
            )), 0.0) AS total_available
        FROM paged_students ps
        CROSS JOIN student_leave_types slt
        LEFT JOIN public.leave_balances lb
               ON lb.leave_type_id = slt.id
              AND lb.user_id = ps.id
              AND public.fn_normalize_academic_year(lb.academic_year) = v_acad_year
        LEFT JOIN LATERAL (
            SELECT
                COALESCE(SUM(COALESCE(la.billable_days, la.duration_days::NUMERIC(5,1), 1.0)) FILTER (WHERE LOWER(la.status) = 'approved'), 0.0) AS used_days,
                COALESCE(SUM(COALESCE(la.billable_days, la.duration_days::NUMERIC(5,1), 1.0)) FILTER (WHERE LOWER(la.status) = 'pending'), 0.0) AS pending_days
            FROM public.leave_applications la
            WHERE la.applicant_id = ps.id
              AND (la.leave_type_id = slt.id OR UPPER(la.leave_type) = UPPER(slt.name))
              AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
        ) app_agg ON TRUE
        GROUP BY ps.id, ps.full_name, ps.avatar_url, ps.roll_number, ps.admission_number,
                 ps.class_id, ps.class_name, ps.section_id, ps.section_name
        ORDER BY ps.class_name ASC, ps.full_name ASC, ps.id ASC
    )
    SELECT
        (SELECT COUNT(*)::INT FROM matching_students),
        COALESCE((SELECT jsonb_agg(to_jsonb(cb)) FROM computed_balances cb), '[]'::jsonb)
    INTO v_total_students, v_students;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'academic_year', v_acad_year,
            'students', v_students,
            'page', GREATEST(p_page, 1),
            'page_size', GREATEST(p_page_size, 1),
            'total_count', v_total_students,
            'total_pages', GREATEST(1, CEIL(GREATEST(v_total_students, 1)::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC))
        )
    );
END;
$function$ LANGUAGE plpgsql;

-- 7. STORED PROCEDURE: fn_get_students_for_leave_picker
DROP FUNCTION IF EXISTS public.fn_get_students_for_leave_picker;
CREATE OR REPLACE FUNCTION public.fn_get_students_for_leave_picker(
    p_school_id UUID,
    p_search VARCHAR DEFAULT ''
)
RETURNS JSONB AS $function$
DECLARE
    v_search_pattern TEXT;
    v_students JSONB;
BEGIN
    v_search_pattern := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';

    SELECT COALESCE(jsonb_agg(to_jsonb(s)), '[]'::jsonb)
    INTO v_students
    FROM (
        SELECT
            p.id::TEXT AS id,
            p.full_name,
            p.avatar_url,
            COALESCE(NULLIF(TRIM(sca.roll_number), ''), p.roll_number::TEXT, '') AS roll_number,
            COALESCE(p.admission_number, '') AS admission_number,
            COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
            COALESCE(asec.name, '—') AS section_name,
            COALESCE(NULLIF(TRIM(p.guardian_phone), ''), NULLIF(TRIM(p.father_phone), ''), p.phone, '') AS guardian_phone
        FROM public.profiles p
        LEFT JOIN LATERAL (
            SELECT sca2.class_id, sca2.section_id, sca2.roll_number
            FROM public.student_class_assignments sca2
            WHERE sca2.student_id = p.id
            ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST
            LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id
        WHERE (p_school_id IS NULL OR p.school_id = p_school_id)
          AND LOWER(COALESCE(p.role, '')) = 'student'
          AND LOWER(COALESCE(p.status, 'active')) = 'active'
          AND (
              p_search IS NULL OR TRIM(p_search) = '' OR
              LOWER(COALESCE(p.full_name, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(p.admission_number, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(sca.roll_number, p.roll_number::TEXT, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(ac.name, p.class, '')) LIKE v_search_pattern
          )
        ORDER BY p.full_name ASC
        LIMIT 200
    ) s;

    RETURN jsonb_build_object('success', TRUE, 'data', jsonb_build_object('students', v_students));
END;
$function$ LANGUAGE plpgsql;

-- 8. STORED PROCEDURE: fn_get_my_leave_portal (Student / Teacher self-portal)
DROP FUNCTION IF EXISTS public.fn_get_my_leave_portal;
CREATE OR REPLACE FUNCTION public.fn_get_my_leave_portal(
    p_school_id UUID,
    p_user_id UUID,
    p_status VARCHAR DEFAULT 'ALL',
    p_leave_type VARCHAR DEFAULT 'ALL',
    p_search VARCHAR DEFAULT '',
    p_from_date DATE DEFAULT NULL,
    p_to_date DATE DEFAULT NULL,
    p_academic_year VARCHAR DEFAULT NULL
)
RETURNS JSONB AS $function$
DECLARE
    v_user_role VARCHAR;
    v_acad_year VARCHAR;
    v_search_pattern TEXT;
    v_applications JSONB;
    v_leave_types JSONB;
    v_balances JSONB;
    v_stats JSONB;
    v_total_quota NUMERIC(6, 1) := 0.0;
    v_used_days NUMERIC(6, 1) := 0.0;
    v_pending_days NUMERIC(6, 1) := 0.0;
    v_available_days NUMERIC(6, 1) := 0.0;
    v_pending_count INT := 0;
    v_approved_count INT := 0;
    v_rejected_count INT := 0;
    v_cancelled_count INT := 0;
    v_total_count INT := 0;
BEGIN
    SELECT LOWER(COALESCE(role, 'student')) INTO v_user_role FROM public.profiles WHERE id = p_user_id;
    v_user_role := COALESCE(v_user_role, 'student');
    v_acad_year := COALESCE(
        public.fn_normalize_academic_year(p_academic_year),
        public.fn_resolve_academic_year(CURRENT_DATE, p_school_id)
    );
    v_search_pattern := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';

    -- 1. Applicable active leave types for this user's role
    SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY t.name ASC), '[]'::jsonb)
    INTO v_leave_types
    FROM (
        SELECT DISTINCT ON (LOWER(lt.code))
            lt.id::TEXT AS id,
            lt.name,
            lt.code,
            lt.category,
            lt.annual_entitlement,
            lt.allow_half_day,
            lt.doc_required,
            lt.doc_required_after_days,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex
        FROM public.leave_types lt
        WHERE (p_school_id IS NULL OR lt.school_id = p_school_id OR lt.school_id IS NULL)
          AND lt.is_active = TRUE
          AND (
              lt.applicable_roles IS NULL
              OR array_length(lt.applicable_roles, 1) IS NULL
              OR array_length(lt.applicable_roles, 1) = 0
              OR 'all' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r))
              OR v_user_role = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r))
          )
        ORDER BY LOWER(lt.code) ASC, (CASE WHEN lt.school_id = p_school_id THEN 0 ELSE 1 END) ASC
    ) t;

    -- 2. Per-type Leave Balances for current academic year
    WITH role_types AS (
        SELECT DISTINCT ON (LOWER(lt.code))
            lt.id, lt.name, lt.code, lt.color_hex, lt.annual_entitlement, lt.allow_half_day,
            lt.doc_required, lt.doc_required_after_days
        FROM public.leave_types lt
        WHERE (p_school_id IS NULL OR lt.school_id = p_school_id OR lt.school_id IS NULL)
          AND lt.is_active = TRUE
          AND (
              lt.applicable_roles IS NULL
              OR array_length(lt.applicable_roles, 1) IS NULL
              OR array_length(lt.applicable_roles, 1) = 0
              OR 'all' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r))
              OR v_user_role = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r))
          )
        ORDER BY LOWER(lt.code) ASC, (CASE WHEN lt.school_id = p_school_id THEN 0 ELSE 1 END) ASC
    ),
    bal_rows AS (
        SELECT
            rt.id::TEXT AS leave_type_id,
            rt.name AS leave_type_name,
            rt.code AS leave_type_code,
            COALESCE(rt.color_hex, '#4F46E5') AS color_hex,
            COALESCE(lb.allocated_days, rt.annual_entitlement, 12.0) AS allocated_days,
            COALESCE(lb.carried_forward_days, 0.0) AS carried_forward_days,
            COALESCE((
                SELECT SUM(COALESCE(la.billable_days, la.duration_days::NUMERIC(5,1), GREATEST(1, (la.end_date - la.start_date + 1))::NUMERIC(5,1)))
                FROM public.leave_applications la
                WHERE la.applicant_id = p_user_id
                  AND (la.leave_type_id = rt.id OR UPPER(la.leave_type) = UPPER(rt.name))
                  AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                  AND LOWER(la.status) = 'approved'
            ), 0.0) AS used_days,
            COALESCE((
                SELECT SUM(COALESCE(la.billable_days, la.duration_days::NUMERIC(5,1), GREATEST(1, (la.end_date - la.start_date + 1))::NUMERIC(5,1)))
                FROM public.leave_applications la
                WHERE la.applicant_id = p_user_id
                  AND (la.leave_type_id = rt.id OR UPPER(la.leave_type) = UPPER(rt.name))
                  AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                  AND LOWER(la.status) = 'pending'
            ), 0.0) AS pending_days
        FROM role_types rt
        LEFT JOIN public.leave_balances lb
               ON lb.leave_type_id = rt.id
              AND lb.user_id = p_user_id
              AND public.fn_normalize_academic_year(lb.academic_year) = v_acad_year
    )
    SELECT
        COALESCE(jsonb_agg(
            jsonb_build_object(
                'leave_type_id', br.leave_type_id,
                'leave_type_name', br.leave_type_name,
                'leave_type_code', br.leave_type_code,
                'color_hex', br.color_hex,
                'allocated_days', br.allocated_days,
                'carried_forward_days', br.carried_forward_days,
                'used_days', br.used_days,
                'pending_days', br.pending_days,
                'available_days', GREATEST(0.0, br.allocated_days + br.carried_forward_days - br.used_days - br.pending_days)
            ) ORDER BY br.leave_type_name ASC
        ), '[]'::jsonb),
        COALESCE(SUM(br.allocated_days + br.carried_forward_days), 0.0),
        COALESCE(SUM(br.used_days), 0.0),
        COALESCE(SUM(br.pending_days), 0.0),
        COALESCE(SUM(GREATEST(0.0, br.allocated_days + br.carried_forward_days - br.used_days - br.pending_days)), 0.0)
    INTO v_balances, v_total_quota, v_used_days, v_pending_days, v_available_days
    FROM bal_rows br;

    -- 3. Filtered applications list for current user
    SELECT COALESCE(jsonb_agg(to_jsonb(a)), '[]'::jsonb)
    INTO v_applications
    FROM (
        SELECT
            la.id::TEXT AS id,
            COALESCE(NULLIF(la.request_code, ''), 'LV-' || UPPER(SUBSTRING(la.id::TEXT FROM 1 FOR 6))) AS request_code,
            la.leave_type_id::TEXT AS leave_type_id,
            COALESCE(lt.name, la.leave_type) AS leave_type,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex,
            la.start_date::TEXT AS start_date,
            la.end_date::TEXT AS end_date,
            COALESCE(
                la.billable_days,
                la.duration_days::NUMERIC(5,1),
                CASE
                    WHEN la.half_day_type IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5
                    ELSE GREATEST(1, (la.end_date - la.start_date + 1))::NUMERIC(5,1)
                END
            ) AS billable_days,
            COALESCE(
                la.duration_days,
                GREATEST(1, (la.end_date - la.start_date + 1))::INT
            ) AS duration_days,
            COALESCE(la.holidays_count, 0) AS holidays_count,
            COALESCE(la.overlap_days_count, 0) AS overlap_days_count,
            COALESCE(la.half_day_type, 'FULL_DAY') AS half_day_type,
            la.reason,
            LOWER(COALESCE(la.status, 'pending')) AS status,
            la.attachment_url,
            la.contact_number,
            la.rejection_reason,
            la.remarks,
            COALESCE(ap.full_name, rev.full_name) AS approved_by_name,
            COALESCE(la.applied_at, la.created_at) AS applied_at,
            la.created_at,
            la.updated_at
        FROM public.leave_applications la
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex
            FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type))
              AND (lt2.school_id = la.school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id IS NOT NULL) DESC
            LIMIT 1
        ) lt ON TRUE
        LEFT JOIN public.profiles ap ON ap.id = la.approved_by
        LEFT JOIN public.profiles rev ON rev.id = la.reviewed_by
        WHERE la.applicant_id = p_user_id
          AND (p_school_id IS NULL OR la.school_id = p_school_id OR la.school_id IS NULL)
          AND (UPPER(COALESCE(p_status, 'ALL')) = 'ALL' OR LOWER(la.status) = LOWER(p_status))
          AND (
              UPPER(COALESCE(p_leave_type, 'ALL')) = 'ALL'
              OR UPPER(COALESCE(lt.name, la.leave_type)) = UPPER(p_leave_type)
              OR UPPER(la.leave_type) = UPPER(p_leave_type)
          )
          AND (p_from_date IS NULL OR la.end_date >= p_from_date)
          AND (p_to_date IS NULL OR la.start_date <= p_to_date)
          AND (
              p_search IS NULL OR TRIM(p_search) = '' OR
              LOWER(COALESCE(la.request_code, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(la.leave_type, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(la.reason, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(la.remarks, '')) LIKE v_search_pattern
          )
        ORDER BY la.created_at DESC
    ) a;

    -- 4. Overall application counts for current user (unfiltered by status/search so KPIs stay truthful)
    SELECT
        COUNT(*)::INT,
        COUNT(*) FILTER (WHERE LOWER(status) = 'pending')::INT,
        COUNT(*) FILTER (WHERE LOWER(status) = 'approved')::INT,
        COUNT(*) FILTER (WHERE LOWER(status) = 'rejected')::INT,
        COUNT(*) FILTER (WHERE LOWER(status) = 'cancelled')::INT
    INTO v_total_count, v_pending_count, v_approved_count, v_rejected_count, v_cancelled_count
    FROM public.leave_applications
    WHERE applicant_id = p_user_id
      AND (p_school_id IS NULL OR school_id = p_school_id OR school_id IS NULL);

    v_stats := jsonb_build_object(
        'academic_year', v_acad_year,
        'total_quota', v_total_quota,
        'used', v_used_days,
        'pending_days', v_pending_days,
        'pending', v_pending_count,
        'approved_count', v_approved_count,
        'rejected_count', v_rejected_count,
        'cancelled_count', v_cancelled_count,
        'total_count', v_total_count,
        'balance', v_available_days
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'applications', v_applications,
        'stats', v_stats,
        'leave_types', v_leave_types,
        'balances', v_balances
    );
END;
$function$ LANGUAGE plpgsql;

-- 9. STORED PROCEDURE: fn_update_my_leave_request
DROP FUNCTION IF EXISTS public.fn_update_my_leave_request;
CREATE OR REPLACE FUNCTION public.fn_update_my_leave_request(
    p_school_id UUID,
    p_user_id UUID,
    p_leave_id UUID,
    p_leave_type VARCHAR DEFAULT NULL,
    p_start_date DATE DEFAULT NULL,
    p_end_date DATE DEFAULT NULL,
    p_reason TEXT DEFAULT NULL,
    p_half_day_type VARCHAR DEFAULT NULL,
    p_attachment_url TEXT DEFAULT NULL,
    p_contact_number VARCHAR DEFAULT NULL
)
RETURNS JSONB AS $function$
DECLARE
    v_existing RECORD;
    v_new_leave_type VARCHAR;
    v_new_leave_type_id UUID;
    v_new_start DATE;
    v_new_end DATE;
    v_new_reason TEXT;
    v_new_half VARCHAR;
    v_new_attachment TEXT;
    v_new_contact VARCHAR;
    v_total_days INT;
    v_billable NUMERIC(5, 1);
    v_updated RECORD;
BEGIN
    SELECT * INTO v_existing
    FROM public.leave_applications
    WHERE id = p_leave_id
      AND applicant_id = p_user_id
      AND (p_school_id IS NULL OR school_id = p_school_id OR school_id IS NULL);

    IF v_existing.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'message', 'Leave application not found');
    END IF;

    IF LOWER(v_existing.status) != 'pending' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'message', 'Only pending leave applications can be edited');
    END IF;

    v_new_start := COALESCE(p_start_date, v_existing.start_date);
    v_new_end := COALESCE(p_end_date, v_existing.end_date);
    IF v_new_end < v_new_start THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'message', 'End date must be on or after start date');
    END IF;

    v_new_half := COALESCE(p_half_day_type, v_existing.half_day_type, 'FULL_DAY');
    IF v_new_half IN ('FIRST_HALF', 'SECOND_HALF') AND v_new_start != v_new_end THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'message', 'Half-day leave can only be applied for a single calendar day');
    END IF;

    v_new_leave_type := COALESCE(NULLIF(TRIM(p_leave_type), ''), v_existing.leave_type);
    SELECT id, name INTO v_new_leave_type_id, v_new_leave_type
    FROM public.leave_types
    WHERE (school_id = COALESCE(p_school_id, v_existing.school_id) OR school_id IS NULL)
      AND (UPPER(name) = UPPER(v_new_leave_type) OR UPPER(code) = UPPER(v_new_leave_type) OR id::TEXT = v_new_leave_type)
      AND is_active = TRUE
    ORDER BY (school_id = COALESCE(p_school_id, v_existing.school_id)) DESC, school_id NULLS LAST
    LIMIT 1;

    IF v_new_leave_type_id IS NULL THEN
        v_new_leave_type := COALESCE(NULLIF(TRIM(p_leave_type), ''), v_existing.leave_type);
        v_new_leave_type_id := v_existing.leave_type_id;
    END IF;

    v_new_reason := COALESCE(NULLIF(TRIM(p_reason), ''), v_existing.reason);
    v_new_attachment := CASE
        WHEN p_attachment_url IS NULL THEN v_existing.attachment_url
        WHEN TRIM(p_attachment_url) = '' THEN NULL
        ELSE p_attachment_url
    END;
    v_new_contact := COALESCE(p_contact_number, v_existing.contact_number);

    v_total_days := GREATEST(1, (v_new_end - v_new_start + 1));
    v_billable := CASE
        WHEN v_new_half IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5
        ELSE v_total_days::NUMERIC(5, 1)
    END;

    UPDATE public.leave_applications
    SET leave_type = v_new_leave_type,
        leave_type_id = v_new_leave_type_id,
        start_date = v_new_start,
        end_date = v_new_end,
        half_day_type = v_new_half,
        reason = v_new_reason,
        attachment_url = v_new_attachment,
        contact_number = v_new_contact,
        billable_days = v_billable,
        updated_at = NOW()
    WHERE id = p_leave_id
    RETURNING * INTO v_updated;

    -- Recalculate holidays/overlaps & balances cleanly
    PERFORM public.fn_recalculate_applicant_leave_applications(p_user_id, COALESCE(p_school_id, v_existing.school_id));

    SELECT * INTO v_updated FROM public.leave_applications WHERE id = p_leave_id;

    INSERT INTO public.attendance_audit_logs (
        school_id, user_id, action, record_type, record_id,
        new_value, reason
    )
    VALUES (
        COALESCE(p_school_id, v_existing.school_id), p_user_id,
        'LEAVE_EDIT', 'LEAVE_APPLICATION', p_leave_id,
        jsonb_build_object('leave_type', v_updated.leave_type, 'start_date', v_updated.start_date, 'end_date', v_updated.end_date, 'billable_days', v_updated.billable_days),
        v_new_reason
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'message', 'Leave application updated successfully',
        'application', to_jsonb(v_updated)
    );
END;
$function$ LANGUAGE plpgsql;

-- 10. STORED PROCEDURE: fn_cancel_or_delete_my_leave_request
DROP FUNCTION IF EXISTS public.fn_cancel_or_delete_my_leave_request;
CREATE OR REPLACE FUNCTION public.fn_cancel_or_delete_my_leave_request(
    p_school_id UUID,
    p_user_id UUID,
    p_leave_id UUID
)
RETURNS JSONB AS $function$
DECLARE
    v_existing RECORD;
    v_eff_school UUID;
BEGIN
    SELECT * INTO v_existing
    FROM public.leave_applications
    WHERE id = p_leave_id
      AND applicant_id = p_user_id
      AND (p_school_id IS NULL OR school_id = p_school_id OR school_id IS NULL);

    IF v_existing.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'message', 'Leave application not found');
    END IF;

    v_eff_school := COALESCE(p_school_id, v_existing.school_id, '11111111-1111-1111-1111-111111111111'::UUID);

    IF LOWER(v_existing.status) = 'pending' THEN
        UPDATE public.leave_applications
        SET status = 'cancelled',
            updated_at = NOW()
        WHERE id = p_leave_id;

        PERFORM public.fn_recalculate_applicant_leave_applications(p_user_id, v_eff_school);

        INSERT INTO public.attendance_audit_logs (
            school_id, user_id, action, record_type, record_id, new_value, reason
        ) VALUES (
            v_eff_school, p_user_id, 'LEAVE_CANCELLED', 'LEAVE_APPLICATION', p_leave_id,
            jsonb_build_object('request_code', v_existing.request_code), 'Cancelled by applicant'
        );

        RETURN jsonb_build_object('success', TRUE, 'message', 'Leave application cancelled');
    ELSIF LOWER(v_existing.status) IN ('rejected', 'cancelled') THEN
        DELETE FROM public.leave_applications WHERE id = p_leave_id AND applicant_id = p_user_id;

        INSERT INTO public.attendance_audit_logs (
            school_id, user_id, action, record_type, record_id, new_value, reason
        ) VALUES (
            v_eff_school, p_user_id, 'LEAVE_DELETED', 'LEAVE_APPLICATION', p_leave_id,
            jsonb_build_object('request_code', v_existing.request_code), 'Deleted by applicant'
        );

        RETURN jsonb_build_object('success', TRUE, 'message', 'Leave application deleted');
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'message', 'Cannot delete an approved leave. Contact admin to withdraw.');
    END IF;
END;
$function$ LANGUAGE plpgsql;
