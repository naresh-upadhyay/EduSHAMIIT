-- Migration 692: Attendance Hub & Leave Management Strict Institute Isolation & Stored Procedures
-- Fixes:
-- 1) Staff Attendance full-day school-wide summary counts (invariant across pagination/sorting)
-- 2) Employee Leave Balances strict school isolation, staff-only filtering, exact total_count = grid rows
-- 3) Leave Dashboard, Student Leave Dashboard, Student Leave Balances, Picker strict school isolation
-- 4) Converts all remaining direct SQL in attendance.py into PostgreSQL Stored Procedures + Bulk Staff/Class support

BEGIN;

-- ============================================================================
-- 1. STAFF ATTENDANCE ROSTER WITH FULL-DAY INSTITUTE-WIDE SUMMARY COUNTS
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_get_staff_attendance_roster(
    p_school_id UUID,
    p_date DATE,
    p_department VARCHAR DEFAULT 'ALL',
    p_role VARCHAR DEFAULT 'ALL',
    p_status VARCHAR DEFAULT 'ALL',
    p_search TEXT DEFAULT '',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10,
    p_manager_id UUID DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'full_name',
    p_sort_order TEXT DEFAULT 'ASC'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_total_count INT := 0;
    v_offset INT;
    v_staff JSONB := '[]'::jsonb;
    v_summary JSONB := '{}'::jsonb;
BEGIN
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'data', jsonb_build_object(
                'staff', '[]'::jsonb,
                'total_count', 0,
                'page', GREATEST(p_page, 1),
                'page_size', GREATEST(p_page_size, 1),
                'total_pages', 0,
                'summary', jsonb_build_object(
                    'total_staff', 0, 'present_count', 0, 'absent_count', 0,
                    'late_count', 0, 'on_leave_count', 0, 'half_day_count', 0,
                    'wfh_count', 0, 'not_marked_count', 0, 'marked_count', 0
                )
            )
        );
    END IF;

    v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1);

    -- Full-day school-wide status breakdown across ALL matching staff (independent of pagination & status pill filter)
    WITH base_staff AS (
        SELECT
            p.id,
            UPPER(COALESCE(asr.status, CASE
                WHEN EXISTS (
                    SELECT 1 FROM public.leave_applications la
                    WHERE la.school_id = p_school_id
                      AND la.applicant_id = p.id
                      AND LOWER(COALESCE(la.status, '')) = 'approved'
                      AND p_date BETWEEN la.start_date AND la.end_date
                ) THEN 'ON_LEAVE'
                ELSE 'NOT_MARKED'
            END)) AS effective_status,
            COALESCE(asr.is_wfh, FALSE) AS is_wfh
        FROM public.profiles p
        LEFT JOIN public.attendance_staff_records asr
               ON asr.employee_id = p.id
              AND asr.attendance_date = p_date
              AND asr.school_id = p_school_id
        WHERE p.school_id = p_school_id
          AND LOWER(COALESCE(p.role, '')) IN (
              'teacher', 'faculty', 'instructor', 'staff', 'admin', 'principal',
              'driver', 'librarian', 'accountant', 'security', 'hr', 'finance',
              'transport', 'support', 'director', 'exam_ctrl', 'hostel', 'facility_manager'
          )
          AND (p.status IS NULL OR LOWER(p.status) <> 'deleted')
          AND (UPPER(COALESCE(p_department, 'ALL')) = 'ALL' OR COALESCE(p.department, 'General') = p_department)
          AND (UPPER(COALESCE(p_role, 'ALL')) = 'ALL' OR LOWER(p.role) = LOWER(p_role))
          AND (p_manager_id IS NULL OR p.manager_id = p_manager_id)
          AND (
              COALESCE(TRIM(p_search), '') = ''
              OR p.full_name ILIKE '%' || TRIM(p_search) || '%'
              OR p.email ILIKE '%' || TRIM(p_search) || '%'
              OR p.employee_id ILIKE '%' || TRIM(p_search) || '%'
          )
    )
    SELECT jsonb_build_object(
        'total_staff', COUNT(*)::INT,
        'present_count', COUNT(*) FILTER (WHERE effective_status = 'PRESENT')::INT,
        'absent_count', COUNT(*) FILTER (WHERE effective_status = 'ABSENT')::INT,
        'late_count', COUNT(*) FILTER (WHERE effective_status = 'LATE')::INT,
        'on_leave_count', COUNT(*) FILTER (WHERE effective_status IN ('ON_LEAVE', 'LEAVE'))::INT,
        'half_day_count', COUNT(*) FILTER (WHERE effective_status = 'HALF_DAY')::INT,
        'wfh_count', COUNT(*) FILTER (WHERE effective_status IN ('WFH', 'WORK_FROM_HOME') OR is_wfh = TRUE)::INT,
        'not_marked_count', COUNT(*) FILTER (WHERE effective_status = 'NOT_MARKED')::INT,
        'marked_count', COUNT(*) FILTER (WHERE effective_status <> 'NOT_MARKED')::INT
    )
    INTO v_summary
    FROM base_staff;

    -- Filtered total_count (includes p_status filter when active)
    SELECT COUNT(*)::INT
    INTO v_total_count
    FROM public.profiles p
    LEFT JOIN public.attendance_staff_records asr
           ON asr.employee_id = p.id
          AND asr.attendance_date = p_date
          AND asr.school_id = p_school_id
    WHERE p.school_id = p_school_id
      AND LOWER(COALESCE(p.role, '')) IN (
          'teacher', 'faculty', 'instructor', 'staff', 'admin', 'principal',
          'driver', 'librarian', 'accountant', 'security', 'hr', 'finance',
          'transport', 'support', 'director', 'exam_ctrl', 'hostel', 'facility_manager'
      )
      AND (p.status IS NULL OR LOWER(p.status) <> 'deleted')
      AND (UPPER(COALESCE(p_department, 'ALL')) = 'ALL' OR COALESCE(p.department, 'General') = p_department)
      AND (UPPER(COALESCE(p_role, 'ALL')) = 'ALL' OR LOWER(p.role) = LOWER(p_role))
      AND (
          UPPER(COALESCE(p_status, 'ALL')) = 'ALL'
          OR UPPER(COALESCE(asr.status, CASE
              WHEN EXISTS (
                  SELECT 1 FROM public.leave_applications la
                  WHERE la.school_id = p_school_id
                    AND la.applicant_id = p.id
                    AND LOWER(COALESCE(la.status, '')) = 'approved'
                    AND p_date BETWEEN la.start_date AND la.end_date
              ) THEN 'ON_LEAVE'
              ELSE 'NOT_MARKED'
          END)) = UPPER(p_status)
      )
      AND (p_manager_id IS NULL OR p.manager_id = p_manager_id)
      AND (
          COALESCE(TRIM(p_search), '') = ''
          OR p.full_name ILIKE '%' || TRIM(p_search) || '%'
          OR p.email ILIKE '%' || TRIM(p_search) || '%'
          OR p.employee_id ILIKE '%' || TRIM(p_search) || '%'
      );

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', p.id,
                'employee_id', p.id,
                'employee_code', COALESCE(p.employee_id, ''),
                'full_name', p.full_name,
                'email', p.email,
                'avatar_url', p.avatar_url,
                'role', p.role,
                'department', COALESCE(p.department, 'General'),
                'designation', COALESCE(p.designation, p.role),
                'status', COALESCE(asr.status, CASE
                    WHEN EXISTS (
                        SELECT 1 FROM public.leave_applications la
                        WHERE la.school_id = p_school_id
                          AND la.applicant_id = p.id
                          AND LOWER(COALESCE(la.status, '')) = 'approved'
                          AND p_date BETWEEN la.start_date AND la.end_date
                    ) THEN 'ON_LEAVE'
                    ELSE 'NOT_MARKED'
                END),
                'check_in_time', asr.check_in_time,
                'check_out_time', asr.check_out_time,
                'is_wfh', COALESCE(asr.is_wfh, FALSE),
                'remarks', COALESCE(asr.remarks, ''),
                'manager_name', (SELECT m.full_name FROM public.profiles m WHERE m.id = p.manager_id AND m.school_id = p_school_id LIMIT 1),
                'last_updated_at', asr.updated_at,
                'updated_by_name', (SELECT u.full_name FROM public.profiles u WHERE u.id = asr.updated_by LIMIT 1)
            ) ORDER BY p.sort_rn ASC
        ),
        '[]'::JSONB
    )
    INTO v_staff
    FROM (
        SELECT p.*, ROW_NUMBER() OVER (
            ORDER BY
                CASE WHEN LOWER(COALESCE(p_sort_by, 'full_name')) = 'employee_code' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN LOWER(COALESCE(p.employee_id, '')) END ASC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'full_name')) = 'employee_code' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN LOWER(COALESCE(p.employee_id, '')) END DESC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'full_name')) = 'department' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN LOWER(COALESCE(p.department, 'General')) END ASC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'full_name')) = 'department' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN LOWER(COALESCE(p.department, 'General')) END DESC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'full_name')) = 'status' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN LOWER(COALESCE(asr.status, 'NOT_MARKED')) END ASC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'full_name')) = 'status' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN LOWER(COALESCE(asr.status, 'NOT_MARKED')) END DESC,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'full_name')) = 'check_in' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN asr.check_in_time END ASC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'full_name')) = 'check_in' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN asr.check_in_time END DESC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'full_name')) = 'check_out' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'ASC' THEN asr.check_out_time END ASC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'full_name')) = 'check_out' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN asr.check_out_time END DESC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'full_name')) = 'full_name' AND UPPER(COALESCE(p_sort_order, 'ASC')) = 'DESC' THEN LOWER(COALESCE(p.full_name, '')) END DESC,
                LOWER(COALESCE(p.full_name, '')) ASC,
                p.id ASC
        ) AS sort_rn
        FROM public.profiles p
        LEFT JOIN public.attendance_staff_records asr
               ON asr.employee_id = p.id
              AND asr.attendance_date = p_date
              AND asr.school_id = p_school_id
        WHERE p.school_id = p_school_id
          AND LOWER(COALESCE(p.role, '')) IN (
              'teacher', 'faculty', 'instructor', 'staff', 'admin', 'principal',
              'driver', 'librarian', 'accountant', 'security', 'hr', 'finance',
              'transport', 'support', 'director', 'exam_ctrl', 'hostel', 'facility_manager'
          )
          AND (p.status IS NULL OR LOWER(p.status) <> 'deleted')
          AND (UPPER(COALESCE(p_department, 'ALL')) = 'ALL' OR COALESCE(p.department, 'General') = p_department)
          AND (UPPER(COALESCE(p_role, 'ALL')) = 'ALL' OR LOWER(p.role) = LOWER(p_role))
          AND (
              UPPER(COALESCE(p_status, 'ALL')) = 'ALL'
              OR UPPER(COALESCE(asr.status, CASE
                  WHEN EXISTS (
                      SELECT 1 FROM public.leave_applications la
                      WHERE la.school_id = p_school_id
                        AND la.applicant_id = p.id
                        AND LOWER(COALESCE(la.status, '')) = 'approved'
                        AND p_date BETWEEN la.start_date AND la.end_date
                  ) THEN 'ON_LEAVE'
                  ELSE 'NOT_MARKED'
              END)) = UPPER(p_status)
          )
          AND (p_manager_id IS NULL OR p.manager_id = p_manager_id)
          AND (
              COALESCE(TRIM(p_search), '') = ''
              OR p.full_name ILIKE '%' || TRIM(p_search) || '%'
              OR p.email ILIKE '%' || TRIM(p_search) || '%'
              OR p.employee_id ILIKE '%' || TRIM(p_search) || '%'
          )
        ORDER BY sort_rn ASC
        LIMIT GREATEST(p_page_size, 1) OFFSET v_offset
    ) p
    LEFT JOIN public.attendance_staff_records asr
           ON asr.employee_id = p.id
          AND asr.attendance_date = p_date
          AND asr.school_id = p_school_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'staff', v_staff,
            'total_count', v_total_count,
            'page', GREATEST(p_page, 1),
            'page_size', GREATEST(p_page_size, 1),
            'total_pages', CEIL(v_total_count::FLOAT / GREATEST(p_page_size, 1)),
            'summary', COALESCE(v_summary, '{}'::jsonb)
        )
    );
END;
$$;

-- ============================================================================
-- 2. EMPLOYEE LEAVE BALANCES (STRICT SCHOOL ISOLATION, STAFF ONLY, EXACT COUNT)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_get_leave_balances_paginated(
    p_school_id UUID,
    p_academic_year VARCHAR DEFAULT NULL,
    p_department VARCHAR DEFAULT 'ALL',
    p_role VARCHAR DEFAULT 'ALL',
    p_search VARCHAR DEFAULT '',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_offset INT;
    v_search_pattern TEXT;
    v_total_employees INT := 0;
    v_employees JSONB := '[]'::jsonb;
    v_acad_year VARCHAR;
BEGIN
    IF p_academic_year IS NOT NULL AND UPPER(TRIM(p_academic_year)) <> 'ALL' AND TRIM(p_academic_year) <> '' THEN
        v_acad_year := public.fn_normalize_academic_year(p_academic_year);
    ELSE
        v_acad_year := public.fn_resolve_academic_year(CURRENT_DATE, p_school_id);
    END IF;

    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'data', jsonb_build_object(
                'academic_year', v_acad_year,
                'employees', '[]'::jsonb,
                'page', GREATEST(p_page, 1),
                'page_size', GREATEST(p_page_size, 1),
                'total_count', 0,
                'total_pages', 1
            )
        );
    END IF;

    v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1);
    v_search_pattern := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';

    WITH matching_staff AS (
        SELECT
            p.id,
            p.full_name,
            p.role,
            p.avatar_url,
            COALESCE(NULLIF(TRIM(p.employee_id), ''), 'EMP-' || UPPER(SUBSTRING(p.id::TEXT FROM 1 FOR 6))) AS employee_code,
            COALESCE(NULLIF(TRIM(p.department), ''), 'General') AS department,
            COALESCE(NULLIF(TRIM(p.designation), ''), INITCAP(REPLACE(p.role, '_', ' '))) AS designation
        FROM public.profiles p
        WHERE p.school_id = p_school_id
          AND LOWER(COALESCE(p.status, 'active')) = 'active'
          AND LOWER(COALESCE(p.role, '')) NOT IN ('student', 'parent')
          AND (UPPER(COALESCE(p_department, 'ALL')) = 'ALL' OR UPPER(COALESCE(p.department, 'General')) = UPPER(p_department))
          AND (UPPER(COALESCE(p_role, 'ALL')) = 'ALL' OR UPPER(COALESCE(p.role, 'staff')) = UPPER(p_role))
          AND (
              p_search IS NULL OR TRIM(p_search) = '' OR
              LOWER(COALESCE(p.full_name, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(p.email, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(p.employee_id, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(p.department, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(p.role, '')) LIKE v_search_pattern
          )
    ),
    paged_users AS (
        SELECT * FROM matching_staff
        ORDER BY full_name ASC, id ASC
        LIMIT GREATEST(p_page_size, 1) OFFSET v_offset
    ),
    deduped_active_leave_types AS (
        SELECT DISTINCT ON (LOWER(lt.code))
            lt.id, lt.name, lt.code, lt.annual_entitlement, lt.color_hex, lt.applicable_roles
        FROM public.leave_types lt
        WHERE (lt.school_id = p_school_id OR lt.school_id IS NULL)
          AND lt.is_active = TRUE
          AND (
              lt.applicable_roles IS NULL
              OR array_length(lt.applicable_roles, 1) IS NULL
              OR array_length(lt.applicable_roles, 1) = 0
              OR EXISTS (
                  SELECT 1 FROM unnest(lt.applicable_roles) r
                  WHERE LOWER(r) <> 'student'
              )
          )
        ORDER BY LOWER(lt.code), (lt.school_id = p_school_id) DESC, lt.id ASC
    ),
    user_balances_agg AS (
        SELECT
            u.id AS employee_id,
            u.full_name,
            u.role,
            u.avatar_url,
            u.employee_code,
            u.department,
            u.designation,
            COALESCE(
                jsonb_agg(
                    jsonb_build_object(
                        'id', COALESCE(lb.id, gen_random_uuid()),
                        'leave_type_id', lt.id,
                        'leave_type_name', lt.name,
                        'leave_type_code', lt.code,
                        'color_hex', COALESCE(lt.color_hex, '#4F46E5'),
                        'allocated_days', COALESCE(lb.allocated_days, lt.annual_entitlement),
                        'used_days', COALESCE(
                            (SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0))
                             FROM public.leave_applications la
                             WHERE la.school_id = p_school_id
                               AND la.applicant_id = u.id
                               AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name))
                               AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                               AND LOWER(la.status) = 'approved'),
                            lb.used_days,
                            0.0
                        ),
                        'pending_days', COALESCE(
                            (SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0))
                             FROM public.leave_applications la
                             WHERE la.school_id = p_school_id
                               AND la.applicant_id = u.id
                               AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name))
                               AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                               AND LOWER(la.status) = 'pending'),
                            lb.pending_days,
                            0.0
                        ),
                        'carried_forward_days', COALESCE(lb.carried_forward_days, 0.0),
                        'available_days', GREATEST(0.0,
                            (COALESCE(lb.allocated_days, lt.annual_entitlement) + COALESCE(lb.carried_forward_days, 0.0)) -
                            COALESCE(
                                (SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0))
                                 FROM public.leave_applications la
                                 WHERE la.school_id = p_school_id
                                   AND la.applicant_id = u.id
                                   AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name))
                                   AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                                   AND LOWER(la.status) = 'approved'),
                                lb.used_days,
                                0.0
                            ) -
                            COALESCE(
                                (SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0))
                                 FROM public.leave_applications la
                                 WHERE la.school_id = p_school_id
                                   AND la.applicant_id = u.id
                                   AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name))
                                   AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                                   AND LOWER(la.status) = 'pending'),
                                lb.pending_days,
                                0.0
                            )
                        )
                    )
                    ORDER BY lt.name ASC
                ) FILTER (WHERE lt.id IS NOT NULL),
                '[]'::jsonb
            ) AS balances,
            COALESCE(SUM(COALESCE(lb.allocated_days, lt.annual_entitlement) + COALESCE(lb.carried_forward_days, 0.0)), 0.0) AS total_allocated,
            COALESCE(SUM(
                COALESCE(
                    (SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0))
                     FROM public.leave_applications la
                     WHERE la.school_id = p_school_id
                       AND la.applicant_id = u.id
                       AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name))
                       AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                       AND LOWER(la.status) = 'approved'),
                    lb.used_days,
                    0.0
                )
            ), 0.0) AS total_used,
            COALESCE(SUM(
                GREATEST(0.0,
                    (COALESCE(lb.allocated_days, lt.annual_entitlement) + COALESCE(lb.carried_forward_days, 0.0)) -
                    COALESCE(
                        (SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0))
                         FROM public.leave_applications la
                         WHERE la.school_id = p_school_id
                           AND la.applicant_id = u.id
                           AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name))
                           AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                           AND LOWER(la.status) = 'approved'),
                        lb.used_days,
                        0.0
                    ) -
                    COALESCE(
                        (SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0))
                         FROM public.leave_applications la
                         WHERE la.school_id = p_school_id
                           AND la.applicant_id = u.id
                           AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name))
                           AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                           AND LOWER(la.status) = 'pending'),
                        lb.pending_days,
                        0.0
                    )
                )
            ), 0.0) AS total_available
        FROM paged_users u
        LEFT JOIN deduped_active_leave_types lt ON (
            lt.applicable_roles IS NULL
            OR array_length(lt.applicable_roles, 1) IS NULL
            OR array_length(lt.applicable_roles, 1) = 0
            OR 'all' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r))
            OR LOWER(u.role) = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r))
            OR (LOWER(u.role) IN ('super_admin', 'director', 'principal', 'hostel', 'support', 'security', 'facility_manager', 'exam_ctrl')
                AND 'staff' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r)))
        )
        LEFT JOIN public.leave_balances lb
               ON lb.user_id = u.id
              AND lb.leave_type_id = lt.id
              AND lb.school_id = p_school_id
              AND public.fn_normalize_academic_year(lb.academic_year) = v_acad_year
        GROUP BY u.id, u.full_name, u.role, u.avatar_url, u.employee_code, u.department, u.designation
        ORDER BY u.full_name ASC, u.id ASC
    )
    SELECT
        (SELECT COUNT(*)::INT FROM matching_staff),
        COALESCE((SELECT jsonb_agg(row_to_json(ub)) FROM user_balances_agg ub), '[]'::jsonb)
    INTO v_total_employees, v_employees;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'academic_year', v_acad_year,
            'employees', v_employees,
            'page', GREATEST(p_page, 1),
            'page_size', GREATEST(p_page_size, 1),
            'total_count', v_total_employees,
            'total_pages', GREATEST(1, CEIL(GREATEST(v_total_employees, 1)::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC))
        )
    );
END;
$$;

-- ============================================================================
-- 3. LEAVE DASHBOARD & REQUESTS (STRICT SCHOOL ISOLATION + BALANCE FALLBACK)
-- ============================================================================
DROP FUNCTION IF EXISTS public.fn_get_leave_dashboard_and_requests(uuid, uuid, character varying, character varying, character varying, character varying, character varying, date, date, integer, integer, uuid);

CREATE OR REPLACE FUNCTION public.fn_get_leave_dashboard_and_requests(
    p_school_id UUID,
    p_user_id UUID,
    p_user_type VARCHAR DEFAULT 'ALL',
    p_department VARCHAR DEFAULT 'ALL',
    p_status VARCHAR DEFAULT 'ALL',
    p_leave_type VARCHAR DEFAULT 'ALL',
    p_search VARCHAR DEFAULT '',
    p_from_date DATE DEFAULT NULL,
    p_to_date DATE DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10,
    p_manager_id UUID DEFAULT NULL,
    p_academic_year VARCHAR DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_user_role VARCHAR;
    v_kpi JSONB;
    v_requests JSONB;
    v_balance_summary JSONB;
    v_upcoming JSONB;
    v_total_requests INT := 0;
    v_offset INT;
    v_search_pattern TEXT;
    v_acad_year VARCHAR;
BEGIN
    IF p_academic_year IS NOT NULL AND UPPER(TRIM(p_academic_year)) <> 'ALL' AND TRIM(p_academic_year) <> '' THEN
        v_acad_year := public.fn_normalize_academic_year(p_academic_year);
    ELSE
        v_acad_year := public.fn_resolve_academic_year(CURRENT_DATE, p_school_id);
    END IF;

    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'data', jsonb_build_object(
                'academic_year', v_acad_year,
                'kpi', '{}'::jsonb,
                'balance_summary', '[]'::jsonb,
                'requests', '[]'::jsonb,
                'upcoming_leaves', '[]'::jsonb,
                'page', GREATEST(p_page, 1),
                'page_size', GREATEST(p_page_size, 1),
                'total_count', 0,
                'total_pages', 1,
                'pagination', jsonb_build_object('page', GREATEST(p_page, 1), 'page_size', GREATEST(p_page_size, 1), 'total_count', 0, 'total_pages', 1)
            )
        );
    END IF;

    v_offset := GREATEST(0, (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1));
    v_search_pattern := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';

    SELECT LOWER(COALESCE(role, 'staff')) INTO v_user_role FROM public.profiles WHERE id = p_user_id LIMIT 1;

    -- 1. KPI Cards strictly scoped to p_school_id
    SELECT jsonb_build_object(
        'total_requests', COUNT(*),
        'approved_leaves', COUNT(*) FILTER (WHERE LOWER(la.status) = 'approved'),
        'pending_requests', COUNT(*) FILTER (WHERE LOWER(la.status) = 'pending'),
        'rejected_leaves', COUNT(*) FILTER (WHERE LOWER(la.status) = 'rejected'),
        'cancelled_leaves', COUNT(*) FILTER (WHERE LOWER(la.status) = 'cancelled'),
        'approved_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(la.status) = 'approved')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'pending_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(la.status) = 'pending')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'rejected_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(la.status) = 'rejected')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1),
        'cancelled_percentage', ROUND((COUNT(*) FILTER (WHERE LOWER(la.status) = 'cancelled')::NUMERIC / GREATEST(COUNT(*), 1)::NUMERIC) * 100, 1)
    )
    INTO v_kpi
    FROM public.leave_applications la
    JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
    WHERE la.school_id = p_school_id
      AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
      AND (p_user_type = 'ALL' OR UPPER(COALESCE(la.applicant_role, p.role)) = UPPER(p_user_type))
      AND (p_department = 'ALL' OR UPPER(COALESCE(p.department, 'General')) = UPPER(p_department))
      AND (p_manager_id IS NULL OR p.manager_id = p_manager_id OR la.applicant_id = p_manager_id);

    -- 2. Right Sidebar Balance Summary for logged-in user (falls back to staff policies for leadership/super_admin)
    SELECT COALESCE(jsonb_agg(b), '[]'::jsonb)
    INTO v_balance_summary
    FROM (
        SELECT DISTINCT ON (LOWER(lt.code))
            lt.id AS leave_type_id,
            lt.name AS leave_type_name,
            lt.code AS leave_type_code,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex,
            lt.applicable_roles,
            v_acad_year AS academic_year,
            COALESCE(lb.allocated_days, lt.annual_entitlement, 12.0) AS allocated_days,
            COALESCE(
                (SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0))
                 FROM public.leave_applications la
                 WHERE la.school_id = p_school_id
                   AND la.applicant_id = p_user_id
                   AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name))
                   AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                   AND LOWER(la.status) = 'approved'),
                lb.used_days,
                0.0
            ) AS used_days,
            COALESCE(
                (SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0))
                 FROM public.leave_applications la
                 WHERE la.school_id = p_school_id
                   AND la.applicant_id = p_user_id
                   AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name))
                   AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                   AND LOWER(la.status) = 'pending'),
                lb.pending_days,
                0.0
            ) AS pending_days,
            GREATEST(0.0,
                (COALESCE(lb.allocated_days, lt.annual_entitlement, 12.0) + COALESCE(lb.carried_forward_days, 0.0)) -
                COALESCE(
                    (SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0))
                     FROM public.leave_applications la
                     WHERE la.school_id = p_school_id
                       AND la.applicant_id = p_user_id
                       AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name))
                       AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                       AND LOWER(la.status) = 'approved'),
                    lb.used_days,
                    0.0
                ) -
                COALESCE(
                    (SELECT SUM(COALESCE(la.billable_days, la.duration_days, 1.0))
                     FROM public.leave_applications la
                     WHERE la.school_id = p_school_id
                       AND la.applicant_id = p_user_id
                       AND (la.leave_type_id = lt.id OR UPPER(la.leave_type) = UPPER(lt.name))
                       AND public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year
                       AND LOWER(la.status) = 'pending'),
                    lb.pending_days,
                    0.0
                )
            ) AS available_days
        FROM public.leave_types lt
        LEFT JOIN public.leave_balances lb
               ON lb.leave_type_id = lt.id
              AND lb.user_id = p_user_id
              AND lb.school_id = p_school_id
              AND public.fn_normalize_academic_year(lb.academic_year) = v_acad_year
        WHERE lt.is_active = TRUE
          AND (lt.school_id = p_school_id OR lt.school_id IS NULL)
          AND (
              lt.applicable_roles IS NULL
              OR array_length(lt.applicable_roles, 1) IS NULL
              OR array_length(lt.applicable_roles, 1) = 0
              OR 'all' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r))
              OR v_user_role = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r))
              OR (v_user_role IN ('super_admin', 'admin', 'director', 'principal', 'hr')
                  AND 'staff' = ANY(ARRAY(SELECT LOWER(r) FROM unnest(lt.applicable_roles) r)))
          )
        ORDER BY LOWER(lt.code), (lt.school_id = p_school_id) DESC, lt.name ASC
    ) b;

    -- 3. Filtered Requests List strictly scoped to p_school_id
    WITH filtered AS (
        SELECT
            la.id,
            la.request_code,
            la.applicant_id,
            p.full_name AS applicant_name,
            p.avatar_url,
            COALESCE(p.employee_id, SUBSTRING(p.id::TEXT FROM 1 FOR 8)) AS employee_id,
            COALESCE(p.department, 'General') AS department,
            COALESCE(la.applicant_role, p.role) AS applicant_role,
            COALESCE(la.applicant_role, p.role) AS role,
            la.leave_type_id,
            COALESCE(lt.name, la.leave_type) AS leave_type,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex,
            COALESCE(lt.color_hex, '#4F46E5') AS leave_type_color,
            la.start_date,
            la.end_date,
            COALESCE(la.billable_days, la.duration_days, 1.0) AS billable_days,
            COALESCE(la.billable_days, la.duration_days, 1.0) AS days_count,
            la.duration_days,
            la.half_day_type,
            la.reason,
            la.status,
            la.attachment_url,
            la.contact_number,
            la.created_at,
            la.applied_at,
            la.approved_at,
            la.remarks,
            ap.full_name AS approved_by_name
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex
            FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type))
              AND (lt2.school_id = p_school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id = p_school_id) DESC
            LIMIT 1
        ) lt ON TRUE
        LEFT JOIN public.profiles ap ON ap.id = la.approved_by
        WHERE la.school_id = p_school_id
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
          AND (p_user_type = 'ALL' OR UPPER(COALESCE(la.applicant_role, p.role)) = UPPER(p_user_type))
          AND (p_department = 'ALL' OR UPPER(COALESCE(p.department, 'General')) = UPPER(p_department))
          AND (p_status = 'ALL' OR LOWER(la.status) = LOWER(p_status))
          AND (p_leave_type = 'ALL' OR UPPER(la.leave_type) = UPPER(p_leave_type) OR (la.leave_type_id IS NOT NULL AND la.leave_type_id::TEXT = p_leave_type))
          AND (p_from_date IS NULL OR la.start_date >= p_from_date)
          AND (p_to_date IS NULL OR la.end_date <= p_to_date)
          AND (p_manager_id IS NULL OR p.manager_id = p_manager_id OR la.applicant_id = p_manager_id)
          AND (
              p_search IS NULL OR TRIM(p_search) = '' OR
              LOWER(COALESCE(la.request_code, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(p.full_name, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(p.employee_id, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(la.leave_type, '')) LIKE v_search_pattern OR
              LOWER(COALESCE(la.reason, '')) LIKE v_search_pattern
          )
    ),
    paged AS (
        SELECT * FROM filtered
        ORDER BY created_at DESC
        LIMIT GREATEST(p_page_size, 1) OFFSET v_offset
    )
    SELECT
        (SELECT COUNT(*)::INT FROM filtered),
        COALESCE((SELECT jsonb_agg(row_to_json(pg)) FROM paged pg), '[]'::jsonb)
    INTO v_total_requests, v_requests;

    -- 4. Upcoming Leaves strictly scoped to p_school_id
    SELECT COALESCE(jsonb_agg(u), '[]'::jsonb)
    INTO v_upcoming
    FROM (
        SELECT
            la.id,
            la.applicant_id,
            p.full_name AS employee_name,
            p.full_name AS applicant_name,
            p.avatar_url,
            COALESCE(p.employee_id, SUBSTRING(p.id::TEXT FROM 1 FOR 8)) AS employee_id,
            COALESCE(p.department, 'General') AS department,
            COALESCE(lt.name, la.leave_type) AS leave_type,
            COALESCE(lt.color_hex, '#4F46E5') AS color_hex,
            la.start_date,
            la.end_date,
            CASE
                WHEN la.start_date = la.end_date THEN TO_CHAR(la.start_date, 'DD Mon')
                WHEN TO_CHAR(la.start_date, 'Mon') = TO_CHAR(la.end_date, 'Mon') THEN TO_CHAR(la.start_date, 'DD') || ' - ' || TO_CHAR(la.end_date, 'DD Mon')
                ELSE TO_CHAR(la.start_date, 'DD Mon') || ' - ' || TO_CHAR(la.end_date, 'DD Mon')
            END AS date_range_formatted,
            COALESCE(la.billable_days, la.duration_days, 1.0) AS billable_days,
            la.status
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex
            FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type))
              AND (lt2.school_id = p_school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id = p_school_id) DESC
            LIMIT 1
        ) lt ON TRUE
        WHERE la.school_id = p_school_id
          AND LOWER(la.status) = 'approved'
          AND la.start_date >= CURRENT_DATE
          AND la.start_date <= (CURRENT_DATE + INTERVAL '30 days')
          AND (p_manager_id IS NULL OR p.manager_id = p_manager_id OR la.applicant_id = p_manager_id)
        ORDER BY la.start_date ASC
        LIMIT 10
    ) u;

    RETURN jsonb_build_object(
        'success', TRUE,
        'data', jsonb_build_object(
            'academic_year', v_acad_year,
            'kpi', COALESCE(v_kpi, '{}'::jsonb),
            'balance_summary', COALESCE(v_balance_summary, '[]'::jsonb),
            'requests', COALESCE(v_requests, '[]'::jsonb),
            'upcoming_leaves', COALESCE(v_upcoming, '[]'::jsonb),
            'page', GREATEST(p_page, 1),
            'page_size', GREATEST(p_page_size, 1),
            'total_count', v_total_requests,
            'total_pages', GREATEST(1, CEIL(GREATEST(v_total_requests, 1)::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC)),
            'pagination', jsonb_build_object(
                'page', GREATEST(p_page, 1),
                'page_size', GREATEST(p_page_size, 1),
                'total_count', v_total_requests,
                'total_pages', GREATEST(1, CEIL(GREATEST(v_total_requests, 1)::NUMERIC / GREATEST(p_page_size, 1)::NUMERIC))
            )
        )
    );
END;
$$;

-- ============================================================================
-- 4. STUDENT LEAVE DASHBOARD, BALANCES & PICKER (STRICT SCHOOL ISOLATION)
-- ============================================================================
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
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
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
    IF p_academic_year IS NOT NULL AND UPPER(TRIM(p_academic_year)) <> 'ALL' AND TRIM(p_academic_year) <> '' THEN
        v_acad_year := public.fn_normalize_academic_year(p_academic_year);
    ELSE
        v_acad_year := NULL;
    END IF;

    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'data', jsonb_build_object(
                'academic_year', public.fn_resolve_academic_year(CURRENT_DATE, NULL),
                'kpi', '{}'::jsonb, 'requests', '[]'::jsonb,
                'class_breakdown', '[]'::jsonb, 'upcoming_leaves', '[]'::jsonb,
                'available_classes', '[]'::jsonb, 'available_sections', '[]'::jsonb,
                'page', 1, 'page_size', GREATEST(p_page_size, 1), 'total_count', 0, 'total_pages', 1
            )
        );
    END IF;

    v_offset := GREATEST(0, (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1));
    v_search_pattern := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';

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
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT sca.class_id, sca.section_id, sca.roll_number
            FROM public.student_class_assignments sca
            WHERE sca.student_id = p.id
              AND sca.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca.status, 'active')) = 'active') DESC, sca.assigned_at DESC NULLS LAST
            LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id AND asec.school_id = p_school_id
        WHERE la.school_id = p_school_id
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

    WITH class_stats AS (
        SELECT
            COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
            COUNT(*)::INT AS total_requests,
            COUNT(*) FILTER (WHERE LOWER(la.status) = 'pending')::INT AS pending_count,
            COUNT(*) FILTER (WHERE LOWER(la.status) = 'approved')::INT AS approved_count
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT sca.class_id
            FROM public.student_class_assignments sca
            WHERE sca.student_id = p.id AND sca.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca.status, 'active')) = 'active') DESC, sca.assigned_at DESC NULLS LAST
            LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        WHERE la.school_id = p_school_id
          AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student'
          AND (v_acad_year IS NULL OR public.fn_resolve_academic_year(la.start_date, la.school_id) = v_acad_year)
        GROUP BY COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned')
        ORDER BY COUNT(*) DESC, class_name ASC
        LIMIT 8
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(cs)), '[]'::jsonb)
    INTO v_class_breakdown
    FROM class_stats cs;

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
            COALESCE(la.billable_days, la.duration_days::NUMERIC(5, 1),
                CASE WHEN la.half_day_type IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5 ELSE GREATEST(1, (la.end_date - la.start_date + 1))::NUMERIC(5, 1) END
            ) AS billable_days,
            COALESCE(la.billable_days, la.duration_days::NUMERIC(5, 1),
                CASE WHEN la.half_day_type IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5 ELSE GREATEST(1, (la.end_date - la.start_date + 1))::NUMERIC(5, 1) END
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
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT sca2.class_id, sca2.section_id, sca2.roll_number
            FROM public.student_class_assignments sca2
            WHERE sca2.student_id = p.id AND sca2.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST
            LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id AND asec.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex
            FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type))
              AND (lt2.school_id = p_school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id = p_school_id) DESC
            LIMIT 1
        ) lt ON TRUE
        LEFT JOIN public.profiles ap ON ap.id = la.approved_by
        LEFT JOIN public.profiles rev ON rev.id = la.reviewed_by
        WHERE la.school_id = p_school_id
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
        ORDER BY CASE WHEN LOWER(status) = 'pending' THEN 0 ELSE 1 END ASC, created_at DESC
        LIMIT GREATEST(p_page_size, 1) OFFSET v_offset
    )
    SELECT
        (SELECT COUNT(*)::INT FROM filtered_apps),
        COALESCE((SELECT jsonb_agg(to_jsonb(pa)) FROM paged_apps pa), '[]'::jsonb)
    INTO v_total_requests, v_requests;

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
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT sca2.class_id, sca2.section_id
            FROM public.student_class_assignments sca2
            WHERE sca2.student_id = p.id AND sca2.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST
            LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id AND asec.school_id = p_school_id
        LEFT JOIN LATERAL (
            SELECT lt2.name, lt2.color_hex
            FROM public.leave_types lt2
            WHERE (lt2.id = la.leave_type_id OR UPPER(lt2.name) = UPPER(la.leave_type))
              AND (lt2.school_id = p_school_id OR lt2.school_id IS NULL)
            ORDER BY (lt2.id = la.leave_type_id) DESC, (lt2.school_id = p_school_id) DESC
            LIMIT 1
        ) lt ON TRUE
        WHERE la.school_id = p_school_id
          AND LOWER(COALESCE(la.applicant_role, p.role, '')) = 'student'
          AND LOWER(la.status) = 'approved'
          AND la.end_date >= CURRENT_DATE
          AND la.start_date <= (CURRENT_DATE + INTERVAL '30 days')
        ORDER BY (CURRENT_DATE BETWEEN la.start_date AND la.end_date) DESC, la.start_date ASC
        LIMIT 10
    ) u;

    SELECT COALESCE(jsonb_agg(to_jsonb(c) ORDER BY c.display_order ASC, c.name ASC), '[]'::jsonb)
    INTO v_available_classes
    FROM (
        SELECT ac.id::TEXT AS id, ac.name, COALESCE(ac.display_order, 999) AS display_order
        FROM public.academic_classes ac
        WHERE ac.school_id = p_school_id
          AND ac.deleted_at IS NULL
          AND UPPER(COALESCE(ac.status, 'ACTIVE')) = 'ACTIVE'
    ) c;

    SELECT COALESCE(jsonb_agg(to_jsonb(s) ORDER BY s.display_order ASC, s.name ASC), '[]'::jsonb)
    INTO v_available_sections
    FROM (
        SELECT asec.id::TEXT AS id, asec.name, asec.class_id::TEXT AS class_id,
               COALESCE(asec.display_order, 999) AS display_order
        FROM public.academic_sections asec
        WHERE asec.school_id = p_school_id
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
$$;

CREATE OR REPLACE FUNCTION public.fn_get_student_leave_balances(
    p_school_id UUID,
    p_academic_year VARCHAR DEFAULT '2026-2027',
    p_class_filter VARCHAR DEFAULT 'ALL',
    p_section_filter VARCHAR DEFAULT 'ALL',
    p_search VARCHAR DEFAULT '',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_acad_year VARCHAR;
    v_offset INT;
    v_search_pattern TEXT;
    v_total_students INT := 0;
    v_students JSONB := '[]'::jsonb;
BEGIN
    v_acad_year := COALESCE(public.fn_normalize_academic_year(p_academic_year), public.fn_resolve_academic_year(CURRENT_DATE, p_school_id));
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'data', jsonb_build_object('academic_year', v_acad_year, 'students', '[]'::jsonb, 'page', 1, 'page_size', GREATEST(p_page_size, 1), 'total_count', 0, 'total_pages', 1)
        );
    END IF;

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
            WHERE sca2.student_id = p.id AND sca2.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST
            LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id AND asec.school_id = p_school_id
        WHERE p.school_id = p_school_id
          AND LOWER(COALESCE(p.role, '')) = 'student'
          AND LOWER(COALESCE(p.status, 'active')) = 'active'
          AND (UPPER(COALESCE(p_class_filter, 'ALL')) = 'ALL' OR COALESCE(ac.id::TEXT, '') = p_class_filter OR LOWER(COALESCE(ac.name, NULLIF(TRIM(p.class), ''), 'Unassigned')) = LOWER(p_class_filter))
          AND (UPPER(COALESCE(p_section_filter, 'ALL')) = 'ALL' OR COALESCE(asec.id::TEXT, '') = p_section_filter OR LOWER(COALESCE(asec.name, '—')) = LOWER(p_section_filter))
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
        WHERE (lt.school_id = p_school_id OR lt.school_id IS NULL)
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
        LEFT JOIN student_leave_types slt ON TRUE
        LEFT JOIN public.leave_balances lb
               ON lb.leave_type_id = slt.id
              AND lb.user_id = ps.id
              AND lb.school_id = p_school_id
              AND public.fn_normalize_academic_year(lb.academic_year) = v_acad_year
        LEFT JOIN LATERAL (
            SELECT
                COALESCE(SUM(COALESCE(la.billable_days, la.duration_days::NUMERIC(5,1), 1.0)) FILTER (WHERE LOWER(la.status) = 'approved'), 0.0) AS used_days,
                COALESCE(SUM(COALESCE(la.billable_days, la.duration_days::NUMERIC(5,1), 1.0)) FILTER (WHERE LOWER(la.status) = 'pending'), 0.0) AS pending_days
            FROM public.leave_applications la
            WHERE la.school_id = p_school_id
              AND la.applicant_id = ps.id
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
$$;

CREATE OR REPLACE FUNCTION public.fn_get_students_for_leave_picker(
    p_school_id UUID,
    p_search VARCHAR DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_search_pattern TEXT;
    v_students JSONB := '[]'::jsonb;
BEGIN
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object('success', TRUE, 'data', jsonb_build_object('students', '[]'::jsonb));
    END IF;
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
            WHERE sca2.student_id = p.id AND sca2.school_id = p_school_id
            ORDER BY (LOWER(COALESCE(sca2.status, 'active')) = 'active') DESC, sca2.assigned_at DESC NULLS LAST
            LIMIT 1
        ) sca ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id AND ac.school_id = p_school_id
        LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id AND asec.school_id = p_school_id
        WHERE p.school_id = p_school_id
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
$$;

-- ============================================================================
-- 5. STORED PROCEDURES FOR REMAINING ATTENDANCE.PY DIRECT QUERIES
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_get_student_attendance_detail(
    p_school_id UUID,
    p_student_id UUID,
    p_date DATE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_profile JSONB;
    v_today_status TEXT := 'NOT_MARKED';
    v_today_remarks TEXT := '';
    v_periods JSONB := '[]'::jsonb;
    v_tot INT := 0;
    v_pres INT := 0;
    v_ab INT := 0;
    v_lt INT := 0;
    v_lv INT := 0;
    v_pct NUMERIC := 0.0;
BEGIN
    SELECT jsonb_build_object(
        'id', p.id, 'full_name', p.full_name, 'email', p.email, 'avatar_url', p.avatar_url,
        'admission_number', p.admission_number, 'roll_number', sca.roll_number,
        'class_id', c.id, 'class_name', c.name, 'section_id', s.id, 'section_name', s.name
    )
    INTO v_profile
    FROM public.profiles p
    LEFT JOIN LATERAL (
        SELECT sca2.class_id, sca2.section_id, sca2.roll_number
        FROM public.student_class_assignments sca2
        WHERE sca2.student_id = p.id AND sca2.school_id = p_school_id AND UPPER(COALESCE(sca2.status, 'ACTIVE')) = 'ACTIVE'
        LIMIT 1
    ) sca ON TRUE
    LEFT JOIN public.academic_classes c ON c.id = sca.class_id
    LEFT JOIN public.academic_sections s ON s.id = sca.section_id
    WHERE p.id = p_student_id AND p.school_id = p_school_id;

    IF v_profile IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT COALESCE(status, 'NOT_MARKED'), COALESCE(remarks, '')
    INTO v_today_status, v_today_remarks
    FROM public.attendance_daily_records
    WHERE school_id = p_school_id AND student_id = p_student_id AND attendance_date = p_date
    LIMIT 1;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'period_number', apr.period_number, 'status', apr.status, 'remarks', apr.remarks,
        'is_locked', apr.is_locked, 'subject_name', sub.name, 'subject_color', sub.color
    ) ORDER BY apr.period_number ASC), '[]'::jsonb)
    INTO v_periods
    FROM public.attendance_period_records apr
    LEFT JOIN public.academic_subjects sub ON sub.id = apr.subject_id
    WHERE apr.school_id = p_school_id AND apr.student_id = p_student_id AND apr.attendance_date = p_date;

    SELECT
        COUNT(*)::INT,
        COUNT(*) FILTER (WHERE UPPER(status) = 'PRESENT')::INT,
        COUNT(*) FILTER (WHERE UPPER(status) = 'ABSENT')::INT,
        COUNT(*) FILTER (WHERE UPPER(status) = 'LATE')::INT,
        COUNT(*) FILTER (WHERE UPPER(status) = 'ON_LEAVE')::INT
    INTO v_tot, v_pres, v_ab, v_lt, v_lv
    FROM public.attendance_daily_records
    WHERE school_id = p_school_id AND student_id = p_student_id AND attendance_date >= (p_date - INTERVAL '30 days');

    IF v_tot > 0 THEN
        v_pct := ROUND(((v_pres + v_lt)::NUMERIC / v_tot::NUMERIC) * 100.0, 1);
    END IF;

    RETURN jsonb_build_object(
        'profile', v_profile,
        'today', jsonb_build_object('status', COALESCE(v_today_status, 'NOT_MARKED'), 'remarks', COALESCE(v_today_remarks, ''), 'periods', v_periods),
        'monthly_metrics', jsonb_build_object('total_days', v_tot, 'present_days', v_pres, 'absent_days', v_ab, 'late_days', v_lt, 'leave_days', v_lv, 'attendance_percentage', v_pct)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_get_leave_requests(
    p_school_id UUID,
    p_status TEXT DEFAULT 'ALL',
    p_role TEXT DEFAULT 'ALL',
    p_manager_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_rows JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(q)), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT la.id, la.request_code, la.applicant_id, p.full_name AS applicant_name, p.avatar_url,
               la.applicant_role, la.leave_type, la.start_date, la.end_date, la.reason, la.status,
               la.remarks, la.created_at, ap.full_name AS approved_by_name,
               COALESCE(la.billable_days, CASE WHEN la.half_day_type IN ('FIRST_HALF', 'SECOND_HALF') THEN 0.5 ELSE (la.end_date - la.start_date + 1)::NUMERIC(5, 1) END) AS days_count,
               (la.end_date - la.start_date + 1)::INT AS total_calendar_days,
               COALESCE(la.holidays_count, 0) AS holidays_count,
               COALESCE(la.overlap_days_count, 0) AS overlap_days_count
        FROM public.leave_applications la
        JOIN public.profiles p ON p.id = la.applicant_id AND p.school_id = p_school_id
        LEFT JOIN public.profiles ap ON ap.id = la.approved_by
        WHERE la.school_id = p_school_id
          AND (LOWER(COALESCE(p_status, 'all')) = 'all' OR LOWER(la.status) = LOWER(p_status))
          AND (LOWER(COALESCE(p_role, 'all')) = 'all' OR LOWER(COALESCE(la.applicant_role, p.role)) = LOWER(p_role))
          AND (p_manager_id IS NULL OR p.manager_id = p_manager_id)
        ORDER BY la.created_at DESC
    ) q;
    RETURN v_rows;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_get_permission_requests(
    p_school_id UUID,
    p_status TEXT DEFAULT 'ALL',
    p_date DATE DEFAULT NULL,
    p_search TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_rows JSONB := '[]'::jsonb;
    v_pat TEXT := '%' || LOWER(TRIM(COALESCE(p_search, ''))) || '%';
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(q)), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT pr.id, pr.request_code, pr.applicant_id, p.full_name AS applicant_name, p.avatar_url,
               COALESCE(p.employee_id, 'EMP-' || SUBSTRING(p.id::TEXT FROM 1 FOR 4)) AS employee_code,
               COALESCE(p.department, 'General') AS department, pr.applicant_role,
               pr.permission_type, pr.permission_date, pr.start_time, pr.end_time, pr.duration_hours,
               pr.reason, pr.status, pr.rejection_reason, pr.remarks, pr.created_at,
               ap.full_name AS approved_by_name
        FROM public.permission_requests pr
        JOIN public.profiles p ON p.id = pr.applicant_id AND p.school_id = p_school_id
        LEFT JOIN public.profiles ap ON ap.id = pr.approved_by
        WHERE pr.school_id = p_school_id
          AND (UPPER(COALESCE(p_status, 'ALL')) = 'ALL' OR UPPER(pr.status) = UPPER(p_status))
          AND (p_date IS NULL OR pr.permission_date = p_date)
          AND (
              COALESCE(TRIM(p_search), '') = '' OR
              LOWER(COALESCE(p.full_name, '')) LIKE v_pat OR
              LOWER(COALESCE(pr.request_code, '')) LIKE v_pat OR
              LOWER(COALESCE(pr.reason, '')) LIKE v_pat
          )
        ORDER BY pr.created_at DESC
    ) q;
    RETURN v_rows;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_handle_permission_action(
    p_school_id UUID,
    p_permission_id UUID,
    p_actor_id UUID,
    p_action TEXT,
    p_remarks TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_new_status TEXT;
    v_row JSONB;
BEGIN
    v_new_status := CASE UPPER(COALESCE(p_action, ''))
        WHEN 'APPROVE' THEN 'APPROVED'
        WHEN 'REJECT' THEN 'REJECTED'
        ELSE 'CANCELLED'
    END;

    UPDATE public.permission_requests
    SET status = v_new_status,
        approved_by = (SELECT id FROM public.profiles WHERE id = p_actor_id LIMIT 1),
        approved_at = NOW(),
        remarks = COALESCE(p_remarks, remarks),
        rejection_reason = CASE WHEN v_new_status = 'REJECTED' THEN COALESCE(p_remarks, rejection_reason) ELSE rejection_reason END,
        updated_at = NOW()
    WHERE id = p_permission_id AND school_id = p_school_id
    RETURNING to_jsonb(permission_requests) INTO v_row;

    RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_handle_batch_permission_action(
    p_school_id UUID,
    p_actor_id UUID,
    p_action TEXT,
    p_permission_ids UUID[] DEFAULT ARRAY[]::UUID[],
    p_select_all BOOLEAN DEFAULT FALSE,
    p_status TEXT DEFAULT 'ALL',
    p_remarks TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_new_status TEXT;
    v_ids UUID[] := COALESCE(p_permission_ids, ARRAY[]::UUID[]);
    v_processed INT := 0;
BEGIN
    v_new_status := CASE UPPER(COALESCE(p_action, ''))
        WHEN 'APPROVE' THEN 'APPROVED'
        WHEN 'REJECT' THEN 'REJECTED'
        ELSE 'CANCELLED'
    END;

    IF COALESCE(p_select_all, FALSE) THEN
        SELECT COALESCE(array_agg(id), ARRAY[]::UUID[])
        INTO v_ids
        FROM public.permission_requests
        WHERE school_id = p_school_id
          AND (UPPER(COALESCE(p_status, 'ALL')) = 'ALL' OR UPPER(status) = UPPER(p_status));
    END IF;

    IF COALESCE(array_length(v_ids, 1), 0) = 0 THEN
        RETURN jsonb_build_object('processed_count', 0, 'total_count', 0);
    END IF;

    WITH upd AS (
        UPDATE public.permission_requests
        SET status = v_new_status,
            approved_by = (SELECT id FROM public.profiles WHERE id = p_actor_id LIMIT 1),
            approved_at = NOW(),
            remarks = COALESCE(p_remarks, remarks),
            rejection_reason = CASE WHEN v_new_status = 'REJECTED' THEN COALESCE(p_remarks, rejection_reason) ELSE rejection_reason END,
            updated_at = NOW()
        WHERE id = ANY(v_ids) AND school_id = p_school_id
        RETURNING id
    )
    SELECT COUNT(*)::INT INTO v_processed FROM upd;

    RETURN jsonb_build_object('processed_count', v_processed, 'total_count', array_length(v_ids, 1));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_attendance_bulk_operation(
    p_school_id UUID,
    p_actor_id UUID,
    p_operation TEXT,
    p_target_status TEXT DEFAULT 'PRESENT',
    p_class_id UUID DEFAULT NULL,
    p_section_id UUID DEFAULT NULL,
    p_attendance_date DATE DEFAULT CURRENT_DATE,
    p_student_ids UUID[] DEFAULT ARRAY[]::UUID[],
    p_remarks TEXT DEFAULT '',
    p_reason TEXT DEFAULT 'Bulk attendance update',
    p_entity_type TEXT DEFAULT 'STUDENT',
    p_department TEXT DEFAULT 'ALL',
    p_apply_entire_scope BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_op TEXT := UPPER(COALESCE(p_operation, 'MARK_STATUS'));
    v_status TEXT := UPPER(COALESCE(NULLIF(p_target_status, ''), CASE WHEN v_op IN ('PRESENT', 'ABSENT', 'LATE', 'HALF_DAY', 'ON_LEAVE', 'WFH') THEN v_op ELSE 'PRESENT' END));
    v_entity TEXT := UPPER(COALESCE(p_entity_type, 'STUDENT'));
    v_count INT := 0;
    v_target_ids UUID[] := COALESCE(p_student_ids, ARRAY[]::UUID[]);
    v_uid UUID;
BEGIN
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'school_id is required', 'processed_count', 0);
    END IF;

    IF v_entity = 'STAFF' THEN
        IF COALESCE(array_length(v_target_ids, 1), 0) = 0 OR COALESCE(p_apply_entire_scope, FALSE) THEN
            SELECT COALESCE(array_agg(p.id), ARRAY[]::UUID[])
            INTO v_target_ids
            FROM public.profiles p
            WHERE p.school_id = p_school_id
              AND LOWER(COALESCE(p.status, 'active')) = 'active'
              AND LOWER(COALESCE(p.role, '')) IN (
                  'teacher', 'faculty', 'instructor', 'staff', 'admin', 'principal',
                  'driver', 'librarian', 'accountant', 'security', 'hr', 'finance',
                  'transport', 'support', 'director', 'exam_ctrl', 'hostel', 'facility_manager'
              )
              AND (UPPER(COALESCE(p_department, 'ALL')) = 'ALL' OR UPPER(COALESCE(p.department, 'General')) = UPPER(p_department));
        END IF;

        IF v_op IN ('MARK_STATUS', 'PRESENT', 'ABSENT', 'LATE', 'HALF_DAY', 'ON_LEAVE', 'WFH') THEN
            FOREACH v_uid IN ARRAY v_target_ids
            LOOP
                INSERT INTO public.attendance_staff_records (
                    school_id, employee_id, attendance_date, status, is_wfh, remarks, created_by, updated_by
                ) VALUES (
                    p_school_id, v_uid, p_attendance_date, v_status, (v_status = 'WFH'), COALESCE(p_remarks, ''), p_actor_id, p_actor_id
                )
                ON CONFLICT (school_id, employee_id, attendance_date) DO UPDATE SET
                    status = EXCLUDED.status,
                    is_wfh = EXCLUDED.is_wfh,
                    remarks = COALESCE(NULLIF(EXCLUDED.remarks, ''), attendance_staff_records.remarks),
                    updated_by = EXCLUDED.updated_by,
                    updated_at = NOW();
                v_count := v_count + 1;
            END LOOP;
        END IF;
    ELSE
        -- STUDENT bulk target: explicit IDs OR all active students in selected class/section of p_school_id
        IF COALESCE(array_length(v_target_ids, 1), 0) = 0 OR COALESCE(p_apply_entire_scope, FALSE) THEN
            SELECT COALESCE(array_agg(sca.student_id), ARRAY[]::UUID[])
            INTO v_target_ids
            FROM public.student_class_assignments sca
            JOIN public.profiles p ON p.id = sca.student_id AND p.school_id = p_school_id
            WHERE sca.school_id = p_school_id
              AND (p_class_id IS NULL OR sca.class_id = p_class_id)
              AND (p_section_id IS NULL OR sca.section_id = p_section_id)
              AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE';
        END IF;

        IF v_op IN ('MARK_STATUS', 'PRESENT', 'ABSENT', 'LATE', 'HALF_DAY', 'ON_LEAVE') THEN
            FOREACH v_uid IN ARRAY v_target_ids
            LOOP
                INSERT INTO public.attendance_daily_records (
                    school_id, student_id, class_id, section_id, attendance_date, status, remarks, created_by, updated_by
                ) VALUES (
                    p_school_id, v_uid,
                    COALESCE(p_class_id, (SELECT class_id FROM public.student_class_assignments WHERE student_id = v_uid AND school_id = p_school_id LIMIT 1)),
                    COALESCE(p_section_id, (SELECT section_id FROM public.student_class_assignments WHERE student_id = v_uid AND school_id = p_school_id LIMIT 1)),
                    p_attendance_date, v_status, COALESCE(p_remarks, ''), p_actor_id, p_actor_id
                )
                ON CONFLICT (school_id, student_id, attendance_date) DO UPDATE SET
                    status = EXCLUDED.status,
                    remarks = COALESCE(NULLIF(EXCLUDED.remarks, ''), attendance_daily_records.remarks),
                    updated_by = EXCLUDED.updated_by,
                    updated_at = NOW();
                v_count := v_count + 1;
            END LOOP;
        ELSIF v_op IN ('LOCK', 'UNLOCK') THEN
            UPDATE public.attendance_daily_records
            SET is_locked = (v_op = 'LOCK'),
                locked_by = p_actor_id,
                locked_at = NOW(),
                updated_by = p_actor_id,
                updated_at = NOW()
            WHERE school_id = p_school_id
              AND student_id = ANY(v_target_ids)
              AND attendance_date = p_attendance_date;
            GET DIAGNOSTICS v_count = ROW_COUNT;
        END IF;
    END IF;

    INSERT INTO public.attendance_audit_logs (school_id, record_type, user_id, action, new_value, reason)
    VALUES (
        p_school_id, 'BULK', p_actor_id, v_op || '_' || v_entity,
        jsonb_build_object('count', v_count, 'date', p_attendance_date, 'status', v_status, 'entity', v_entity),
        COALESCE(NULLIF(p_reason, ''), 'Bulk attendance update')
    );

    RETURN jsonb_build_object('success', TRUE, 'processed_count', v_count, 'entity_type', v_entity, 'operation', v_op);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_attendance_export_roster(
    p_school_id UUID,
    p_attendance_date DATE,
    p_class_id UUID,
    p_section_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_rows JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(to_jsonb(r)), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT sca.roll_number, p.admission_number, p.full_name, c.name AS class_name, s.name AS section_name,
               COALESCE(adr.status, 'NOT_MARKED') AS status, COALESCE(adr.remarks, '') AS remarks, adr.updated_at
        FROM public.student_class_assignments sca
        JOIN public.profiles p ON p.id = sca.student_id AND p.school_id = p_school_id
        LEFT JOIN public.academic_classes c ON c.id = sca.class_id AND c.school_id = p_school_id
        LEFT JOIN public.academic_sections s ON s.id = sca.section_id AND s.school_id = p_school_id
        LEFT JOIN public.attendance_daily_records adr
               ON adr.student_id = p.id AND adr.attendance_date = p_attendance_date AND adr.school_id = p_school_id
        WHERE sca.school_id = p_school_id
          AND sca.class_id = p_class_id
          AND (p_section_id IS NULL OR sca.section_id = p_section_id)
        ORDER BY sca.roll_number ASC, p.full_name ASC
    ) r;
    RETURN v_rows;
END;
$$;

COMMIT;
