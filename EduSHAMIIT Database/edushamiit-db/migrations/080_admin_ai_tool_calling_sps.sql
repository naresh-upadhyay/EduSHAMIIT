-- Migration 080: Stored Procedures for Role- & Permission-Gated Admin AI Tool Calling
-- Replaces direct Python Supabase table queries and eliminates all fabricated/hardcoded fallback numbers.
-- Every function enforces strict `p_institute_id` tenant scoping and read-only safety.

-- ============================================================================
-- 1. Fee Collection Report (Real Student Fee Invoices + Legacy Fees Fallback)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_fee_collection_report(
    p_institute_id UUID,
    p_class_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
DECLARE
    v_class_filter TEXT := NULLIF(BTRIM(COALESCE(p_class_name, '')), '');
    v_total_billed NUMERIC := 0;
    v_total_collected NUMERIC := 0;
    v_total_pending NUMERIC := 0;
    v_invoice_count INT := 0;
    v_overdue_count INT := 0;
    v_rate NUMERIC := 0;
    v_class_breakdown JSONB := '[]'::jsonb;
BEGIN
    IF v_class_filter IS NOT NULL AND LOWER(v_class_filter) IN ('all', 'all classes') THEN
        v_class_filter := NULL;
    END IF;

    SELECT
        COALESCE(SUM(COALESCE(i.total_billed, 0)), 0),
        COALESCE(SUM(COALESCE(i.paid_amount, 0)), 0),
        COALESCE(SUM(GREATEST(0, COALESCE(i.balance_amount, 0))), 0),
        COUNT(*)::int,
        COUNT(*) FILTER (WHERE LOWER(COALESCE(i.status, '')) = 'overdue' OR (i.due_date IS NOT NULL AND i.due_date < CURRENT_DATE AND COALESCE(i.balance_amount, 0) > 0))::int
    INTO v_total_billed, v_total_collected, v_total_pending, v_invoice_count, v_overdue_count
    FROM public.student_fee_invoices i
    LEFT JOIN public.profiles p ON p.id = i.student_id
    WHERE i.institute_id = p_institute_id
      AND (v_class_filter IS NULL OR COALESCE(p.class, '') ILIKE '%' || v_class_filter || '%');

    -- Supplement from legacy `fees` table only when student_fee_invoices has zero rows
    IF v_invoice_count = 0 THEN
        SELECT
            COALESCE(SUM(COALESCE(f.amount, 0)), 0),
            COALESCE(SUM(COALESCE(f.amount_paid, 0)), 0),
            COALESCE(SUM(GREATEST(0, COALESCE(f.amount, 0) - COALESCE(f.amount_paid, 0))), 0),
            COUNT(*)::int,
            COUNT(*) FILTER (WHERE LOWER(COALESCE(f.status, '')) = 'overdue')::int
        INTO v_total_billed, v_total_collected, v_total_pending, v_invoice_count, v_overdue_count
        FROM public.fees f
        LEFT JOIN public.profiles p ON p.id = f.student_id
        WHERE f.institute_id = p_institute_id
          AND (v_class_filter IS NULL OR COALESCE(p.class, '') ILIKE '%' || v_class_filter || '%');
    END IF;

    IF v_total_billed > 0 THEN
        v_rate := ROUND((v_total_collected / v_total_billed) * 100.0, 1);
    END IF;

    SELECT COALESCE(jsonb_agg(to_jsonb(sub)), '[]'::jsonb)
    INTO v_class_breakdown
    FROM (
        SELECT
            COALESCE(NULLIF(BTRIM(p.class), ''), 'Unassigned') AS class_name,
            COALESCE(SUM(COALESCE(i.total_billed, 0)), 0)::numeric(14,2) AS billed,
            COALESCE(SUM(COALESCE(i.paid_amount, 0)), 0)::numeric(14,2) AS collected,
            COALESCE(SUM(GREATEST(0, COALESCE(i.balance_amount, 0))), 0)::numeric(14,2) AS pending,
            COUNT(*)::int AS invoices
        FROM public.student_fee_invoices i
        LEFT JOIN public.profiles p ON p.id = i.student_id
        WHERE i.institute_id = p_institute_id
          AND (v_class_filter IS NULL OR COALESCE(p.class, '') ILIKE '%' || v_class_filter || '%')
        GROUP BY COALESCE(NULLIF(BTRIM(p.class), ''), 'Unassigned')
        ORDER BY pending DESC
        LIMIT 10
    ) sub;

    RETURN jsonb_build_object(
        'total_billed', ROUND(v_total_billed, 2),
        'total_collected', ROUND(v_total_collected, 2),
        'total_pending', ROUND(v_total_pending, 2),
        'collection_rate', v_rate,
        'invoice_count', v_invoice_count,
        'overdue_count', v_overdue_count,
        'class_filter', v_class_filter,
        'class_breakdown', v_class_breakdown
    );
END;
$fn$;


-- ============================================================================
-- 2. Pending Fee Students Roster (Strict Tenant Scope + Pagination Cap)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_pending_fee_students(
    p_institute_id UUID,
    p_class_name TEXT DEFAULT NULL,
    p_limit INT DEFAULT 50
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
DECLARE
    v_class_filter TEXT := NULLIF(BTRIM(COALESCE(p_class_name, '')), '');
    v_lim INT := GREATEST(1, LEAST(COALESCE(p_limit, 50), 100));
    v_rows JSONB := '[]'::jsonb;
    v_total_students INT := 0;
    v_total_pending NUMERIC := 0;
    v_highest NUMERIC := 0;
    v_lowest NUMERIC := 0;
BEGIN
    IF v_class_filter IS NOT NULL AND LOWER(v_class_filter) IN ('all', 'all classes') THEN
        v_class_filter := NULL;
    END IF;

    WITH inv AS (
        SELECT
            COALESCE(p.full_name, 'Student') AS name,
            COALESCE(NULLIF(BTRIM(p.class), ''), 'General') AS class,
            COALESCE(NULLIF(BTRIM(p.roll_number::text), ''), '-') AS roll,
            COALESCE(NULLIF(BTRIM(p.admission_number), ''), 'ADM-' || LEFT(i.student_id::text, 6)) AS adm_no,
            COALESCE(NULLIF(BTRIM(i.fee_type), ''), 'Tuition Fee') AS fee_type,
            COALESCE(i.total_billed, 0)::numeric(14,2) AS billed,
            COALESCE(i.paid_amount, 0)::numeric(14,2) AS paid,
            COALESCE(i.balance_amount, 0)::numeric(14,2) AS balance,
            COALESCE(i.status, 'Pending') AS status,
            COALESCE(i.due_date::text, '-') AS due_date
        FROM public.student_fee_invoices i
        JOIN public.profiles p ON p.id = i.student_id
        WHERE i.institute_id = p_institute_id
          AND p.institute_id = p_institute_id
          AND COALESCE(i.balance_amount, 0) > 0
          AND LOWER(COALESCE(i.status, '')) IN ('pending', 'partial', 'overdue')
          AND (v_class_filter IS NULL OR COALESCE(p.class, '') ILIKE '%' || v_class_filter || '%')
        ORDER BY i.balance_amount DESC
    )
    SELECT
        COUNT(DISTINCT name || '|' || adm_no)::int,
        COALESCE(SUM(balance), 0),
        COALESCE(MAX(balance), 0),
        COALESCE(MIN(balance), 0),
        COALESCE((SELECT jsonb_agg(to_jsonb(r)) FROM (SELECT * FROM inv LIMIT v_lim) r), '[]'::jsonb)
    INTO v_total_students, v_total_pending, v_highest, v_lowest, v_rows
    FROM inv;

    RETURN jsonb_build_object(
        'total_students', v_total_students,
        'total_pending_dues', ROUND(v_total_pending, 2),
        'highest_amount', ROUND(v_highest, 2),
        'lowest_amount', ROUND(v_lowest, 2),
        'rows', v_rows
    );
END;
$fn$;


-- ============================================================================
-- 3. Institute & Class Attendance Summary (Student + Staff Real Records)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_attendance_summary(
    p_institute_id UUID,
    p_target_date DATE DEFAULT CURRENT_DATE,
    p_class_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
DECLARE
    v_class_filter TEXT := NULLIF(BTRIM(COALESCE(p_class_name, '')), '');
    v_total INT := 0;
    v_present INT := 0;
    v_absent INT := 0;
    v_late INT := 0;
    v_leave INT := 0;
    v_rate NUMERIC := 0;
    v_staff_total INT := 0;
    v_staff_present INT := 0;
    v_class_stats JSONB := '[]'::jsonb;
BEGIN
    IF v_class_filter IS NOT NULL AND LOWER(v_class_filter) IN ('all', 'all classes') THEN
        v_class_filter := NULL;
    END IF;

    -- Primary source: attendance_daily_records
    SELECT
        COUNT(*)::int,
        COUNT(*) FILTER (WHERE UPPER(COALESCE(a.status, '')) IN ('PRESENT', 'P'))::int,
        COUNT(*) FILTER (WHERE UPPER(COALESCE(a.status, '')) IN ('ABSENT', 'A'))::int,
        COUNT(*) FILTER (WHERE UPPER(COALESCE(a.status, '')) = 'LATE')::int,
        COUNT(*) FILTER (WHERE UPPER(COALESCE(a.status, '')) IN ('ON_LEAVE', 'LEAVE'))::int
    INTO v_total, v_present, v_absent, v_late, v_leave
    FROM public.attendance_daily_records a
    LEFT JOIN public.profiles p ON p.id = a.student_id
    WHERE a.institute_id = p_institute_id
      AND a.attendance_date = p_target_date
      AND (v_class_filter IS NULL OR COALESCE(p.class, '') ILIKE '%' || v_class_filter || '%');

    -- Fallback source: legacy attendance table
    IF v_total = 0 THEN
        SELECT
            COUNT(*)::int,
            COUNT(*) FILTER (WHERE LOWER(COALESCE(a.status, '')) IN ('present', 'p'))::int,
            COUNT(*) FILTER (WHERE LOWER(COALESCE(a.status, '')) IN ('absent', 'a'))::int,
            COUNT(*) FILTER (WHERE LOWER(COALESCE(a.status, '')) = 'late')::int,
            COUNT(*) FILTER (WHERE LOWER(COALESCE(a.status, '')) IN ('on_leave', 'leave'))::int
        INTO v_total, v_present, v_absent, v_late, v_leave
        FROM public.attendance a
        LEFT JOIN public.profiles p ON p.id = a.student_id
        WHERE a.institute_id = p_institute_id
          AND a.date = p_target_date
          AND (v_class_filter IS NULL OR COALESCE(a.class, p.class, '') ILIKE '%' || v_class_filter || '%');
    END IF;

    IF v_total > 0 THEN
        v_rate := ROUND((v_present::numeric / v_total::numeric) * 100.0, 1);
    END IF;

    -- Staff attendance on same date
    SELECT
        COUNT(*)::int,
        COUNT(*) FILTER (WHERE UPPER(COALESCE(status, '')) IN ('PRESENT', 'WFH', 'P'))::int
    INTO v_staff_total, v_staff_present
    FROM public.attendance_staff_records
    WHERE institute_id = p_institute_id
      AND attendance_date = p_target_date;

    SELECT COALESCE(jsonb_agg(to_jsonb(c)), '[]'::jsonb)
    INTO v_class_stats
    FROM (
        SELECT
            COALESCE(NULLIF(BTRIM(p.class), ''), 'Unassigned') AS class_name,
            COUNT(*)::int AS total,
            COUNT(*) FILTER (WHERE UPPER(COALESCE(a.status, '')) IN ('PRESENT', 'P'))::int AS present,
            ROUND((COUNT(*) FILTER (WHERE UPPER(COALESCE(a.status, '')) IN ('PRESENT', 'P'))::numeric / GREATEST(1, COUNT(*))::numeric) * 100.0, 1) AS rate
        FROM public.attendance_daily_records a
        LEFT JOIN public.profiles p ON p.id = a.student_id
        WHERE a.institute_id = p_institute_id
          AND a.attendance_date = p_target_date
        GROUP BY COALESCE(NULLIF(BTRIM(p.class), ''), 'Unassigned')
        ORDER BY rate ASC
        LIMIT 10
    ) c;

    RETURN jsonb_build_object(
        'target_date', p_target_date,
        'class_filter', v_class_filter,
        'total_students', v_total,
        'present', v_present,
        'absent', v_absent,
        'late', v_late,
        'on_leave', v_leave,
        'attendance_rate', v_rate,
        'staff_total_marked', v_staff_total,
        'staff_present', v_staff_present,
        'class_breakdown', v_class_stats
    );
END;
$fn$;


-- ============================================================================
-- 4. Student Enrollment Overview
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_student_enrollment_overview(
    p_institute_id UUID,
    p_class_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
    WITH scoped AS (
        SELECT id, COALESCE(NULLIF(BTRIM(class), ''), 'Unassigned') AS class_name,
               LOWER(COALESCE(status, 'Active')) AS st_status
        FROM public.profiles
        WHERE institute_id = p_institute_id
          AND LOWER(COALESCE(role, '')) = 'student'
          AND (NULLIF(BTRIM(COALESCE(p_class_name, '')), '') IS NULL
               OR COALESCE(class, '') ILIKE '%' || BTRIM(p_class_name) || '%')
    ),
    adm AS (
        SELECT
            COUNT(*)::int AS total_apps,
            COUNT(*) FILTER (WHERE LOWER(COALESCE(status, '')) IN ('submitted', 'under_review', 'shortlisted', 'interview_scheduled'))::int AS pending_apps,
            COUNT(*) FILTER (WHERE LOWER(COALESCE(status, '')) = 'enrolled')::int AS enrolled_apps
        FROM public.admission_applications
        WHERE institute_id = p_institute_id
    )
    SELECT jsonb_build_object(
        'total_enrolled', (SELECT COUNT(*)::int FROM scoped),
        'active_profiles', (SELECT COUNT(*)::int FROM scoped WHERE st_status = 'active'),
        'inactive_profiles', (SELECT COUNT(*)::int FROM scoped WHERE st_status <> 'active'),
        'pending_admissions', (SELECT pending_apps FROM adm),
        'enrolled_admissions', (SELECT enrolled_apps FROM adm),
        'class_breakdown', COALESCE((
            SELECT jsonb_agg(to_jsonb(cb)) FROM (
                SELECT class_name, COUNT(*)::int AS count
                FROM scoped
                GROUP BY class_name
                ORDER BY count DESC, class_name ASC
                LIMIT 15
            ) cb
        ), '[]'::jsonb)
    );
$fn$;


-- ============================================================================
-- 5. Hostel Status Summary (Real Rooms, Beds & Complaints)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_hostel_summary(
    p_institute_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
    SELECT jsonb_build_object(
        'total_rooms', (SELECT COUNT(*)::int FROM public.hostel_rooms WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'total_beds', (SELECT COUNT(*)::int FROM public.hostel_beds WHERE institute_id = p_institute_id AND deleted_at IS NULL),
        'occupied_beds', (SELECT COUNT(*)::int FROM public.hostel_beds WHERE institute_id = p_institute_id AND deleted_at IS NULL AND LOWER(COALESCE(status, '')) = 'occupied'),
        'vacant_beds', (SELECT COUNT(*)::int FROM public.hostel_beds WHERE institute_id = p_institute_id AND deleted_at IS NULL AND LOWER(COALESCE(status, '')) IN ('available', 'vacant')),
        'active_admissions', (SELECT COUNT(*)::int FROM public.hostel_admissions WHERE institute_id = p_institute_id AND deleted_at IS NULL AND LOWER(COALESCE(admission_status, '')) IN ('active', 'approved', 'checked_in')),
        'open_complaints', (SELECT COUNT(*)::int FROM public.hostel_complaints WHERE institute_id = p_institute_id AND deleted_at IS NULL AND LOWER(COALESCE(status, '')) IN ('pending', 'open', 'in_progress', 'in progress', 'escalated'))
    );
$fn$;


-- ============================================================================
-- 6. Library Circulation & Stock Summary
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_library_summary(
    p_institute_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
    SELECT jsonb_build_object(
        'total_titles', (SELECT COUNT(*)::int FROM public.library_books WHERE institute_id = p_institute_id AND archived_at IS NULL),
        'total_copies', COALESCE((SELECT SUM(COALESCE(total_copies, 1))::int FROM public.library_books WHERE institute_id = p_institute_id AND archived_at IS NULL), 0),
        'available_copies', COALESCE((SELECT SUM(COALESCE(available_copies, 0))::int FROM public.library_books WHERE institute_id = p_institute_id AND archived_at IS NULL), 0),
        'currently_issued', (SELECT COUNT(*)::int FROM public.library_borrows WHERE institute_id = p_institute_id AND COALESCE(is_returned, FALSE) = FALSE AND LOWER(COALESCE(status, '')) IN ('issued', 'borrowed', 'overdue')),
        'overdue_count', (SELECT COUNT(*)::int FROM public.library_borrows WHERE institute_id = p_institute_id AND COALESCE(is_returned, FALSE) = FALSE AND (LOWER(COALESCE(status, '')) = 'overdue' OR (due_date IS NOT NULL AND due_date < CURRENT_DATE)))
    );
$fn$;


-- ============================================================================
-- 7. Transport Fleet & Routes Summary (Real `transport_routes` + `vehicles`)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_transport_summary(
    p_institute_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
    SELECT jsonb_build_object(
        'total_routes', (SELECT COUNT(*)::int FROM public.transport_routes WHERE institute_id = p_institute_id),
        'active_routes', (SELECT COUNT(*)::int FROM public.transport_routes WHERE institute_id = p_institute_id AND LOWER(COALESCE(status, 'active')) = 'active'),
        'total_vehicles', (SELECT COUNT(*)::int FROM public.vehicles WHERE institute_id = p_institute_id),
        'active_vehicles', (SELECT COUNT(*)::int FROM public.vehicles WHERE institute_id = p_institute_id AND LOWER(COALESCE(status, 'active')) = 'active'),
        'on_route_vehicles', (SELECT COUNT(*)::int FROM public.vehicles WHERE institute_id = p_institute_id AND LOWER(COALESCE(live_status, '')) IN ('moving', 'on_route', 'active', 'running')),
        'students_on_board', COALESCE((SELECT SUM(COALESCE(students_on_board, 0))::int FROM public.vehicles WHERE institute_id = p_institute_id), 0),
        'routes_preview', COALESCE((
            SELECT jsonb_agg(to_jsonb(r)) FROM (
                SELECT route_code, route_name, area_zone, status, COALESCE(students_on_board, 0) AS students_on_board, COALESCE(delay_minutes, 0) AS delay_minutes
                FROM public.transport_routes
                WHERE institute_id = p_institute_id
                ORDER BY route_name ASC
                LIMIT 10
            ) r
        ), '[]'::jsonb)
    );
$fn$;


-- ============================================================================
-- 8. HR, Staff, Recruitment, Onboarding & Policies Summary
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_hr_workforce_summary(
    p_institute_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
    SELECT jsonb_build_object(
        'total_staff', (SELECT COUNT(*)::int FROM public.profiles WHERE institute_id = p_institute_id AND LOWER(COALESCE(role, '')) NOT IN ('student', 'parent')),
        'teaching_staff', (SELECT COUNT(*)::int FROM public.profiles WHERE institute_id = p_institute_id AND LOWER(COALESCE(role, '')) = 'teacher'),
        'pending_leaves', (SELECT COUNT(*)::int FROM public.leave_applications WHERE institute_id = p_institute_id AND LOWER(COALESCE(status, '')) IN ('pending', 'submitted')),
        'staff_present_today', (SELECT COUNT(*)::int FROM public.attendance_staff_records WHERE institute_id = p_institute_id AND attendance_date = CURRENT_DATE AND UPPER(COALESCE(status, '')) IN ('PRESENT', 'WFH', 'P')),
        'active_job_openings', (SELECT COUNT(*)::int FROM public.recruitment_jobs WHERE institute_id = p_institute_id AND COALESCE(is_deleted, FALSE) = FALSE AND publishing_status = 'Active'),
        'open_applications', (SELECT COUNT(*)::int FROM public.recruitment_applications WHERE institute_id = p_institute_id AND COALESCE(is_deleted, FALSE) = FALSE AND current_stage NOT IN ('Hired', 'Rejected', 'Withdrawn')),
        'active_onboardings', (SELECT COUNT(*)::int FROM public.employee_onboarding WHERE institute_id = p_institute_id AND COALESCE(is_deleted, FALSE) = FALSE AND status IN ('Pending', 'In Progress')),
        'published_policies', (SELECT COUNT(*)::int FROM public.hr_policies WHERE institute_id = p_institute_id AND COALESCE(is_deleted, FALSE) = FALSE AND status IN ('PUBLISHED', 'ACTIVE'))
    );
$fn$;


-- ============================================================================
-- 9. Cross-Module Attendance vs. Fee Correlation (100% Live Data)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_attendance_fee_correlation(
    p_institute_id UUID,
    p_class_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
    WITH students AS (
        SELECT id, full_name, class
        FROM public.profiles
        WHERE institute_id = p_institute_id
          AND LOWER(COALESCE(role, '')) = 'student'
          AND (NULLIF(BTRIM(COALESCE(p_class_name, '')), '') IS NULL
               OR COALESCE(class, '') ILIKE '%' || BTRIM(p_class_name) || '%')
    ),
    att AS (
        SELECT
            student_id,
            COUNT(*)::int AS total_days,
            COUNT(*) FILTER (WHERE UPPER(COALESCE(status, '')) IN ('PRESENT', 'P'))::int AS present_days
        FROM public.attendance_daily_records
        WHERE institute_id = p_institute_id
          AND attendance_date >= (CURRENT_DATE - INTERVAL '60 days')::date
        GROUP BY student_id
    ),
    dues AS (
        SELECT student_id, COALESCE(SUM(GREATEST(0, COALESCE(balance_amount, 0))), 0) AS pending_due
        FROM public.student_fee_invoices
        WHERE institute_id = p_institute_id
        GROUP BY student_id
    ),
    joined AS (
        SELECT
            s.id,
            COALESCE(d.pending_due, 0) > 0 AS has_due,
            CASE WHEN COALESCE(a.total_days, 0) > 0 THEN (a.present_days::numeric / a.total_days::numeric) * 100.0 ELSE NULL END AS att_pct
        FROM students s
        LEFT JOIN att a ON a.student_id = s.id
        LEFT JOIN dues d ON d.student_id = s.id
    )
    SELECT jsonb_build_object(
        'analyzed_students', (SELECT COUNT(*)::int FROM joined),
        'with_attendance_data', (SELECT COUNT(*)::int FROM joined WHERE att_pct IS NOT NULL),
        'cleared_regular', (SELECT COUNT(*)::int FROM joined WHERE NOT has_due AND att_pct >= 80),
        'cleared_low_att', (SELECT COUNT(*)::int FROM joined WHERE NOT has_due AND att_pct IS NOT NULL AND att_pct < 80),
        'due_regular', (SELECT COUNT(*)::int FROM joined WHERE has_due AND (att_pct IS NULL OR att_pct >= 80)),
        'due_low_att', (SELECT COUNT(*)::int FROM joined WHERE has_due AND att_pct IS NOT NULL AND att_pct < 80)
    );
$fn$;


-- ============================================================================
-- 10. Safe Student Directory Search (Non-PII/Non-Sensitive Fields Only)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_student_search(
    p_institute_id UUID,
    p_query TEXT DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
    p_limit INT DEFAULT 15
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
    WITH matches AS (
        SELECT
            id::text AS id,
            full_name,
            COALESCE(class, '-') AS class,
            COALESCE(roll_number::text, '-') AS roll_number,
            COALESCE(admission_number, '-') AS admission_number,
            COALESCE(status, 'Active') AS status,
            COALESCE(xp_points, 0) AS xp_points
        FROM public.profiles
        WHERE institute_id = p_institute_id
          AND LOWER(COALESCE(role, '')) = 'student'
          AND (NULLIF(BTRIM(COALESCE(p_class_name, '')), '') IS NULL OR COALESCE(class, '') ILIKE '%' || BTRIM(p_class_name) || '%')
          AND (
              NULLIF(BTRIM(COALESCE(p_query, '')), '') IS NULL
              OR COALESCE(full_name, '') ILIKE '%' || BTRIM(p_query) || '%'
              OR COALESCE(admission_number, '') ILIKE '%' || BTRIM(p_query) || '%'
              OR COALESCE(roll_number::text, '') ILIKE '%' || BTRIM(p_query) || '%'
          )
        ORDER BY full_name ASC
    )
    SELECT jsonb_build_object(
        'total_matching', (SELECT COUNT(*)::int FROM matches),
        'students', COALESCE((SELECT jsonb_agg(to_jsonb(r)) FROM (SELECT * FROM matches LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 15), 50))) r), '[]'::jsonb)
    );
$fn$;


-- ============================================================================
-- 11. Admission Pipeline Summary
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_admission_pipeline(
    p_institute_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
    SELECT jsonb_build_object(
        'total_applications', (SELECT COUNT(*)::int FROM public.admission_applications WHERE institute_id = p_institute_id),
        'by_status', COALESCE((
            SELECT jsonb_agg(to_jsonb(s)) FROM (
                SELECT COALESCE(status, 'unknown') AS status, COUNT(*)::int AS count
                FROM public.admission_applications
                WHERE institute_id = p_institute_id
                GROUP BY COALESCE(status, 'unknown')
                ORDER BY count DESC
            ) s
        ), '[]'::jsonb),
        'by_grade', COALESCE((
            SELECT jsonb_agg(to_jsonb(g)) FROM (
                SELECT COALESCE(applying_grade, 'Unspecified') AS grade, COUNT(*)::int AS count
                FROM public.admission_applications
                WHERE institute_id = p_institute_id
                GROUP BY COALESCE(applying_grade, 'Unspecified')
                ORDER BY count DESC
                LIMIT 10
            ) g
        ), '[]'::jsonb)
    );
$fn$;


-- ============================================================================
-- 12. Exam & Results Schedule Overview
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_exam_schedule_overview(
    p_institute_id UUID,
    p_class_name TEXT DEFAULT NULL,
    p_limit INT DEFAULT 15
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
    WITH scoped AS (
        SELECT
            id::text AS id,
            title,
            COALESCE(subject_name, '-') AS subject_name,
            COALESCE(exam_type, 'Exam') AS exam_type,
            exam_date,
            COALESCE(status, 'scheduled') AS status,
            COALESCE(total_marks, 100) AS total_marks,
            COALESCE(is_published, FALSE) AS is_published,
            pass_percentage,
            average_score
        FROM public.exams
        WHERE institute_id = p_institute_id
          AND deleted_at IS NULL
          AND COALESCE(is_archived, FALSE) = FALSE
          AND (NULLIF(BTRIM(COALESCE(p_class_name, '')), '') IS NULL
               OR COALESCE(target_classes::text, '') ILIKE '%' || BTRIM(p_class_name) || '%')
        ORDER BY exam_date DESC NULLS LAST, created_at DESC
    )
    SELECT jsonb_build_object(
        'total_exams', (SELECT COUNT(*)::int FROM scoped),
        'upcoming_exams', (SELECT COUNT(*)::int FROM scoped WHERE exam_date IS NOT NULL AND exam_date >= CURRENT_DATE),
        'published_exams', (SELECT COUNT(*)::int FROM scoped WHERE is_published = TRUE),
        'exams', COALESCE((SELECT jsonb_agg(to_jsonb(r)) FROM (SELECT * FROM scoped LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 15), 30))) r), '[]'::jsonb)
    );
$fn$;


-- ============================================================================
-- 13. Logged-in User Profile & Safe Context Helper
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_ai_admin_my_profile_summary(
    p_institute_id UUID,
    p_user_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_catalog'
AS $fn$
    SELECT COALESCE((
        SELECT jsonb_build_object(
            'id', id::text,
            'full_name', full_name,
            'role', role,
            'class', class,
            'roll_number', roll_number,
            'admission_number', admission_number,
            'department', department,
            'designation', designation,
            'employee_id', employee_id,
            'ward_student_id', ward_student_id::text,
            'institute_id', institute_id::text
        )
        FROM public.profiles
        WHERE institute_id = p_institute_id AND id = p_user_id
        LIMIT 1
    ), '{}'::jsonb);
$fn$;
