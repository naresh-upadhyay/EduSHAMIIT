-- ============================================================================
-- Migration 616: Stored Procedures / Functions for Bulk Upload, Export,
-- Editable Templates & Complete Institute Onboarding across All ERP Modules
--
-- Covers:
--   1. Institute Context, Auth Bulk Users Export/Import & Onboarding Helpers
--   2. Student Fees (Structures, Invoices, Roster Export & Student Lookup)
--   3. Staff Salary (Structures, Payouts, Roster Export & Staff Lookup)
--   4. Library Books & Library Members (ISBN Lookup, Atomic Book+Copies, Members)
--   5. Attendance (Student & Staff Export, Lookup & Upsert Procs)
--   6. Inventory (Stores & Items Context, Store Upsert & Default Store Helper)
--   7. Campus Management (Buildings/Floors/Facilities Context & Facility Insert)
--   8. Academics (Classes, Sections, Subjects Export & Bulk Upsert)
--   9. Fleet & Transport (Vehicles, Routes, Stops Export & Bulk Upsert)
--  10. Hostel Management (Buildings, Floors, Rooms Export & Bulk Upsert)
-- ============================================================================

BEGIN;

-- ============================================================================
-- 1. INSTITUTE CONTEXT, USERS EXPORT/IMPORT & ONE-STOP ONBOARDING PROCS
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_bulk_get_school_context(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_school RECORD;
BEGIN
    IF p_school_id IS NULL THEN
        RETURN jsonb_build_object('exists', FALSE, 'data', NULL);
    END IF;

    SELECT id, name, address, phone, logo_url, board, subscription_status, subscription_tier
    INTO v_school
    FROM public.schools
    WHERE id = p_school_id
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('exists', FALSE, 'data', NULL);
    END IF;

    RETURN jsonb_build_object(
        'exists', TRUE,
        'suspended', LOWER(COALESCE(v_school.subscription_status, '')) = 'suspended',
        'data', jsonb_build_object(
            'id', v_school.id,
            'name', v_school.name,
            'address', v_school.address,
            'phone', v_school.phone,
            'logo_url', v_school.logo_url,
            'board', v_school.board,
            'subscription_status', v_school.subscription_status,
            'subscription_tier', v_school.subscription_tier
        )
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_get_user_import_lookups()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_roles JSONB;
    v_emails JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(LOWER(TRIM(name))), '[]'::JSONB)
    INTO v_roles
    FROM public.app_roles
    WHERE name IS NOT NULL AND TRIM(name) <> '';

    SELECT COALESCE(jsonb_agg(LOWER(TRIM(email))), '[]'::JSONB)
    INTO v_emails
    FROM public.profiles
    WHERE email IS NOT NULL AND TRIM(email) <> '';

    RETURN jsonb_build_object(
        'valid_roles', v_roles,
        'existing_emails', v_emails
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_export_users(
    p_caller_role TEXT,
    p_caller_school_id UUID,
    p_filter_school_id UUID DEFAULT NULL,
    p_role TEXT DEFAULT NULL,
    p_q TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_ids TEXT[] DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_target_school UUID;
    v_rows JSONB;
BEGIN
    IF LOWER(COALESCE(p_caller_role, '')) <> 'super_admin' THEN
        v_target_school := p_caller_school_id;
    ELSE
        v_target_school := p_filter_school_id;
    END IF;

    SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
    INTO v_rows
    FROM (
        SELECT jsonb_build_object(
            'id', p.id,
            'user_id', COALESCE(p.user_id, ''),
            'full_name', COALESCE(p.full_name, ''),
            'email', COALESCE(p.email, ''),
            'phone', COALESCE(p.phone, ''),
            'role', COALESCE(p.role, ''),
            'institute_name', COALESCE(s.name, CASE WHEN p.role = 'super_admin' THEN 'System-wide' ELSE '' END),
            'class_name', COALESCE(p.class, ''),
            'department', COALESCE(p.department, ''),
            'designation', COALESCE(p.designation, ''),
            'roll_number', p.roll_number,
            'employee_id', COALESCE(p.employee_id, ''),
            'admission_number', COALESCE(p.admission_number, ''),
            'gender', COALESCE(p.gender, ''),
            'status', COALESCE(p.status, 'Active'),
            'created_at', COALESCE(LEFT(p.created_at::TEXT, 10), '')
        ) AS row_obj
        FROM public.profiles p
        LEFT JOIN public.schools s ON s.id = p.school_id
        WHERE (v_target_school IS NULL OR p.school_id = v_target_school)
          AND (p_role IS NULL OR TRIM(p_role) = '' OR LOWER(p_role) = 'all' OR LOWER(p.role) = LOWER(p_role))
          AND (p_status IS NULL OR TRIM(p_status) = '' OR LOWER(p_status) = 'all' OR LOWER(COALESCE(p.status, 'Active')) = LOWER(p_status))
          AND (p_department IS NULL OR TRIM(p_department) = '' OR LOWER(p_department) = 'all' OR LOWER(COALESCE(p.department, '')) = LOWER(p_department))
          AND (
              p_q IS NULL OR TRIM(p_q) = ''
              OR p.full_name ILIKE '%' || TRIM(p_q) || '%'
              OR p.email ILIKE '%' || TRIM(p_q) || '%'
              OR COALESCE(p.user_id, '') ILIKE '%' || TRIM(p_q) || '%'
          )
          AND (p_ids IS NULL OR array_length(p_ids, 1) IS NULL OR p.id::TEXT = ANY(p_ids))
        ORDER BY p.created_at DESC
    ) sub;

    RETURN v_rows;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_create_user_profile(
    p_id UUID,
    p_school_id UUID,
    p_user_id TEXT,
    p_full_name TEXT,
    p_email TEXT,
    p_role TEXT,
    p_class TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_designation TEXT DEFAULT NULL,
    p_roll_number INTEGER DEFAULT NULL,
    p_employee_id TEXT DEFAULT NULL,
    p_admission_number TEXT DEFAULT NULL,
    p_gender TEXT DEFAULT NULL,
    p_date_of_birth DATE DEFAULT NULL,
    p_address TEXT DEFAULT NULL,
    p_phone TEXT DEFAULT NULL,
    p_status TEXT DEFAULT 'Active'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
    INSERT INTO public.profiles (
        id, school_id, user_id, full_name, email, role,
        class, department, designation, roll_number,
        employee_id, admission_number, gender, date_of_birth,
        address, phone, status
    ) VALUES (
        p_id, p_school_id, p_user_id, p_full_name, LOWER(TRIM(p_email)), LOWER(TRIM(p_role)),
        NULLIF(TRIM(COALESCE(p_class, '')), ''),
        NULLIF(TRIM(COALESCE(p_department, '')), ''),
        NULLIF(TRIM(COALESCE(p_designation, '')), ''),
        p_roll_number,
        NULLIF(TRIM(COALESCE(p_employee_id, '')), ''),
        NULLIF(TRIM(COALESCE(p_admission_number, '')), ''),
        NULLIF(TRIM(COALESCE(p_gender, '')), ''),
        p_date_of_birth,
        NULLIF(TRIM(COALESCE(p_address, '')), ''),
        NULLIF(TRIM(COALESCE(p_phone, '')), ''),
        COALESCE(NULLIF(TRIM(p_status), ''), 'Active')
    );

    RETURN jsonb_build_object('success', TRUE, 'id', p_id, 'school_id', p_school_id);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_onboard_check_school_and_admin_available(
    p_name TEXT,
    p_admin_email TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM public.schools WHERE LOWER(TRIM(name)) = LOWER(TRIM(p_name))) THEN
        RETURN jsonb_build_object('ok', FALSE, 'error', 'An institute named ''' || TRIM(p_name) || ''' already exists.');
    END IF;
    IF EXISTS (SELECT 1 FROM public.profiles WHERE LOWER(TRIM(email)) = LOWER(TRIM(p_admin_email))) THEN
        RETURN jsonb_build_object('ok', FALSE, 'error', 'Admin email ''' || LOWER(TRIM(p_admin_email)) || ''' is already registered.');
    END IF;
    RETURN jsonb_build_object('ok', TRUE);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_onboard_create_school_record(
    p_school_id UUID,
    p_name TEXT,
    p_address TEXT DEFAULT NULL,
    p_phone TEXT DEFAULT NULL,
    p_board TEXT DEFAULT 'CBSE',
    p_subscription_status TEXT DEFAULT 'active',
    p_subscription_tier TEXT DEFAULT 'premium',
    p_pricing_model TEXT DEFAULT 'per_student',
    p_pricing_rate NUMERIC DEFAULT 10.0,
    p_max_students INTEGER DEFAULT 2000,
    p_owner_name TEXT DEFAULT NULL,
    p_owner_email TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
    INSERT INTO public.schools (
        id, name, address, phone, board,
        subscription_status, subscription_tier,
        subscription_start_date, subscription_end_date,
        pricing_model, pricing_rate, max_students,
        owner_name, owner_email, send_renewal_reminders
    ) VALUES (
        p_school_id, TRIM(p_name), p_address, p_phone, COALESCE(NULLIF(TRIM(p_board), ''), 'CBSE'),
        COALESCE(NULLIF(TRIM(p_subscription_status), ''), 'active'),
        COALESCE(NULLIF(TRIM(p_subscription_tier), ''), 'premium'),
        NOW(), NOW() + INTERVAL '365 days',
        COALESCE(NULLIF(TRIM(p_pricing_model), ''), 'per_student'),
        COALESCE(p_pricing_rate, 10.0),
        COALESCE(p_max_students, 2000),
        p_owner_name, LOWER(TRIM(COALESCE(p_owner_email, ''))), TRUE
    );

    -- Bootstrap default inventory store so immediate item imports work cleanly
    INSERT INTO public.inventory_stores (
        school_id, store_code, store_name, location, department_name, is_active
    ) VALUES (
        p_school_id, 'STR-MAIN', 'Main Campus Store', 'Main Campus', 'Administration', TRUE
    ) ON CONFLICT DO NOTHING;

    RETURN jsonb_build_object('success', TRUE, 'school_id', p_school_id);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_onboard_finalize_admin_and_mail(
    p_school_id UUID,
    p_admin_id UUID,
    p_admin_user_code TEXT,
    p_admin_full_name TEXT,
    p_admin_email TEXT,
    p_admin_phone TEXT DEFAULT NULL,
    p_enable_mail_server BOOLEAN DEFAULT FALSE,
    p_mail_plan_code TEXT DEFAULT 'mail_starter'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
    INSERT INTO public.profiles (
        id, school_id, user_id, full_name, email, phone, role, status
    ) VALUES (
        p_admin_id, p_school_id, p_admin_user_code, TRIM(p_admin_full_name),
        LOWER(TRIM(p_admin_email)), NULLIF(TRIM(COALESCE(p_admin_phone, '')), ''), 'admin', 'Active'
    );

    IF COALESCE(p_enable_mail_server, FALSE) THEN
        INSERT INTO public.school_mail_subscriptions (
            school_id, enabled, pricing_model, rate_per_unit, monthly_limit, emails_sent, mail_plan_code
        ) VALUES (
            p_school_id, TRUE, 'per_email', 0.10, 5000, 0, COALESCE(NULLIF(TRIM(p_mail_plan_code), ''), 'mail_starter')
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'admin_user_id', p_admin_id, 'school_id', p_school_id);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_onboard_rollback_school(p_school_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
    DELETE FROM public.inventory_stores WHERE school_id = p_school_id;
    DELETE FROM public.school_mail_subscriptions WHERE school_id = p_school_id;
    DELETE FROM public.profiles WHERE school_id = p_school_id;
    DELETE FROM public.schools WHERE id = p_school_id;
END;
$$;


-- ============================================================================
-- 2. STUDENT FEES & STAFF SALARY PROCS
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_bulk_export_student_fees(
    p_school_id UUID,
    p_entity TEXT DEFAULT 'roster',
    p_academic_year TEXT DEFAULT '2026 - 2027'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_rows JSONB;
BEGIN
    IF p_entity = 'structures' THEN
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'fee_name', COALESCE(fee_name, ''),
                'fee_type', COALESCE(fee_type, ''),
                'class_grade', COALESCE(class_grade, 'All Classes'),
                'section_name', COALESCE(section_name, 'All Sections'),
                'frequency_type', COALESCE(frequency_type, 'Monthly'),
                'billing_cycle', COALESCE(billing_cycle, 'Monthly'),
                'amount', COALESCE(amount, 0)::FLOAT,
                'due_day_of_cycle', COALESCE(due_day_of_cycle, 10),
                'grace_period_days', COALESCE(grace_period_days, 5),
                'late_fine_amount', COALESCE(late_fine_amount, 0)::FLOAT,
                'late_fine_type', COALESCE(late_fine_type, 'FLAT'),
                'academic_year', COALESCE(academic_year, p_academic_year),
                'is_mandatory', COALESCE(is_mandatory, TRUE),
                'is_refundable', COALESCE(is_refundable, FALSE),
                'description', COALESCE(description, '')
            ) AS row_obj
            FROM public.student_fee_structures
            WHERE school_id = p_school_id
            ORDER BY class_grade, fee_name
        ) s;
    ELSIF p_entity = 'invoices' THEN
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'invoice_number', COALESCE(i.invoice_number, ''),
                'full_name', COALESCE(p.full_name, ''),
                'email', COALESCE(p.email, ''),
                'class', COALESCE(p.class, ''),
                'title', COALESCE(i.title, ''),
                'fee_type', COALESCE(i.fee_type, ''),
                'fee_plan', COALESCE(i.fee_plan, ''),
                'academic_year', COALESCE(i.academic_year, ''),
                'total_billed', COALESCE(i.total_billed, 0)::FLOAT,
                'paid_amount', COALESCE(i.paid_amount, 0)::FLOAT,
                'balance_amount', COALESCE(i.balance_amount, 0)::FLOAT,
                'due_date', COALESCE(i.due_date::TEXT, ''),
                'status', COALESCE(i.status, '')
            ) AS row_obj
            FROM public.student_fee_invoices i
            JOIN public.profiles p ON p.id = i.student_id
            WHERE i.school_id = p_school_id
            ORDER BY i.created_at DESC
            LIMIT 2000
        ) inv;
    ELSE
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'full_name', COALESCE(p.full_name, ''),
                'email', COALESCE(p.email, ''),
                'roll_number', COALESCE(p.roll_number::TEXT, ''),
                'class_name', COALESCE(p.class, ''),
                'fee_plan', COALESCE(MAX(i.fee_plan), 'Monthly'),
                'total_billed', COALESCE(SUM(i.total_billed), 0.0)::FLOAT,
                'paid_amount', COALESCE(SUM(i.paid_amount), 0.0)::FLOAT,
                'balance_amount', COALESCE(SUM(i.balance_amount), 0.0)::FLOAT,
                'status', COALESCE(MAX(i.status), 'Pending')
            ) AS row_obj
            FROM public.profiles p
            LEFT JOIN public.student_fee_invoices i
              ON p.id = i.student_id AND i.school_id = p.school_id
             AND REPLACE(COALESCE(i.academic_year, ''), ' ', '') = REPLACE(COALESCE(p_academic_year, '2026 - 2027'), ' ', '')
            WHERE p.school_id = p_school_id AND p.role = 'student'
            GROUP BY p.id, p.full_name, p.email, p.roll_number, p.class
            ORDER BY p.full_name ASC
        ) ros;
    END IF;

    RETURN v_rows;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_get_student_lookup(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_rows JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id,
        'email', email,
        'admission_number', admission_number,
        'roll_number', roll_number,
        'full_name', full_name,
        'class', class
    )), '[]'::JSONB)
    INTO v_rows
    FROM public.profiles
    WHERE school_id = p_school_id AND role = 'student';

    RETURN v_rows;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_export_staff_salary(
    p_school_id UUID,
    p_entity TEXT DEFAULT 'roster',
    p_month_str TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_month TEXT := COALESCE(NULLIF(TRIM(p_month_str), ''), TO_CHAR(NOW(), 'YYYY-MM'));
    v_rows JSONB;
BEGIN
    IF p_entity = 'structures' THEN
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'email', COALESCE(p.email, ''),
                'employee_id', COALESCE(p.employee_id, ''),
                'basic_pay', COALESCE(ss.basic_pay, 0)::FLOAT,
                'hra', COALESCE(ss.hra, 0)::FLOAT,
                'da', COALESCE(ss.da, 0)::FLOAT,
                'ta', COALESCE(ss.ta, 0)::FLOAT,
                'special_allowance', COALESCE(ss.special_allowance, 0)::FLOAT,
                'medical_allowance', COALESCE(ss.medical_allowance, 0)::FLOAT,
                'pf_deduction', COALESCE(ss.pf_deduction, 0)::FLOAT,
                'tds', COALESCE(ss.tds, 0)::FLOAT,
                'professional_tax', COALESCE(ss.professional_tax, 200)::FLOAT,
                'insurance_deduction', COALESCE(ss.insurance_deduction, 0)::FLOAT,
                'bank_name', COALESCE(ss.bank_name, ''),
                'account_number', COALESCE(ss.account_number, ''),
                'ifsc_code', COALESCE(ss.ifsc_code, ''),
                'pan_number', COALESCE(ss.pan_number, ''),
                'payment_mode', COALESCE(ss.payment_mode, 'Direct Bank Transfer (NEFT/RTGS)')
            ) AS row_obj
            FROM public.staff_salary_structures ss
            JOIN public.profiles p ON p.id = ss.staff_id
            WHERE ss.school_id = p_school_id
            ORDER BY p.full_name ASC
        ) st;
    ELSE
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'full_name', COALESCE(s.full_name, ''),
                'email', COALESCE(s.email, ''),
                'employee_id', COALESCE(s.employee_id, ''),
                'department', COALESCE(s.department, 'Teaching'),
                'role', COALESCE(s.role, ''),
                'basic_pay', COALESCE(struct.basic_pay, 0.0)::FLOAT,
                'hra', COALESCE(struct.hra, 0.0)::FLOAT,
                'gross_salary', COALESCE(pay.gross_earnings, struct.gross_salary, 0.0)::FLOAT,
                'total_deductions', COALESCE(pay.total_deductions, struct.total_deductions, 0.0)::FLOAT,
                'net_salary', COALESCE(pay.net_pay, struct.net_salary, 0.0)::FLOAT,
                'payment_status', COALESCE(pay.payment_status, 'Pending'),
                'payment_mode', COALESCE(pay.payment_mode, struct.payment_mode, 'Direct Bank Transfer (NEFT/RTGS)'),
                'payslip_number', COALESCE(pay.payslip_number, '')
            ) AS row_obj
            FROM public.profiles s
            LEFT JOIN public.staff_salary_structures struct
              ON s.id = struct.staff_id AND s.school_id = struct.school_id
            LEFT JOIN public.staff_salary_payouts pay
              ON s.id = pay.staff_id AND s.school_id = pay.school_id AND pay.month_str = v_month
            WHERE s.school_id = p_school_id AND s.role NOT IN ('student', 'parent')
            ORDER BY s.full_name ASC
        ) ros;
    END IF;

    RETURN v_rows;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_get_staff_lookup(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_rows JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id,
        'full_name', full_name,
        'email', email,
        'employee_id', employee_id,
        'role', role
    )), '[]'::JSONB)
    INTO v_rows
    FROM public.profiles
    WHERE school_id = p_school_id AND role NOT IN ('student', 'parent');

    RETURN v_rows;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_update_salary_payout_status(
    p_school_id UUID,
    p_staff_id UUID,
    p_month_str TEXT,
    p_payment_status TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
    UPDATE public.staff_salary_payouts
    SET payment_status = p_payment_status,
        updated_at = NOW()
    WHERE school_id = p_school_id
      AND staff_id = p_staff_id
      AND month_str = p_month_str;

    RETURN jsonb_build_object('success', TRUE);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_process_staff_salary_payout_from_structure(
    p_school_id UUID,
    p_staff_id UUID,
    p_month_str TEXT,
    p_bonus NUMERIC DEFAULT 0.0,
    p_other_deductions NUMERIC DEFAULT 0.0,
    p_payment_status TEXT DEFAULT 'Paid',
    p_payment_mode TEXT DEFAULT 'Direct Bank Transfer (NEFT/RTGS)',
    p_transaction_reference TEXT DEFAULT '',
    p_remarks TEXT DEFAULT 'Bulk payroll upload',
    p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_struct RECORD;
    v_year INTEGER := SPLIT_PART(p_month_str, '-', 1)::INTEGER;
    v_month INTEGER := SPLIT_PART(p_month_str, '-', 2)::INTEGER;
    v_res JSONB;
BEGIN
    SELECT basic_pay, hra, da, ta, special_allowance, medical_allowance,
           pf_deduction, tds, professional_tax, insurance_deduction, payment_mode
    INTO v_struct
    FROM public.staff_salary_structures
    WHERE school_id = p_school_id AND staff_id = p_staff_id
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'No salary structure configured for staff member in this institute');
    END IF;

    v_res := public.fn_process_staff_salary_payout(
        p_school_id,
        p_staff_id,
        v_month,
        v_year,
        p_month_str,
        COALESCE(v_struct.basic_pay, 0),
        COALESCE(v_struct.hra, 0),
        COALESCE(v_struct.da, 0),
        COALESCE(v_struct.ta, 0),
        COALESCE(v_struct.special_allowance, 0),
        COALESCE(p_bonus, 0),
        COALESCE(v_struct.pf_deduction, 0),
        COALESCE(v_struct.tds, 0),
        COALESCE(v_struct.professional_tax, 0),
        0::NUMERIC,
        COALESCE(p_other_deductions, 0),
        COALESCE(NULLIF(TRIM(p_payment_status), ''), 'Paid'),
        COALESCE(NULLIF(TRIM(p_payment_mode), ''), v_struct.payment_mode, 'Direct Bank Transfer (NEFT/RTGS)'),
        COALESCE(p_transaction_reference, ''),
        COALESCE(p_remarks, 'Bulk payroll upload'),
        p_user_id,
        'NONE'::TEXT,
        ''::TEXT,
        ''::TEXT,
        FALSE,
        COALESCE(v_struct.medical_allowance, 0),
        COALESCE(v_struct.insurance_deduction, 0)
    );

    RETURN v_res;
END;
$$;


-- ============================================================================
-- 3. LIBRARY BOOKS & LIBRARY MEMBERS PROCS
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_bulk_get_library_existing_isbns(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_isbns JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(DISTINCT val), '[]'::JSONB)
    INTO v_isbns
    FROM (
        SELECT TRIM(isbn13) AS val FROM public.library_books WHERE school_id = p_school_id AND archived_at IS NULL AND isbn13 IS NOT NULL AND TRIM(isbn13) <> ''
        UNION
        SELECT TRIM(isbn) AS val FROM public.library_books WHERE school_id = p_school_id AND archived_at IS NULL AND isbn IS NOT NULL AND TRIM(isbn) <> ''
    ) t;

    RETURN v_isbns;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_import_library_book_with_copies(
    p_school_id UUID,
    p_user_id UUID,
    p_book JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_book_id UUID;
    v_copies INTEGER := GREATEST(1, COALESCE((p_book->>'copies_count')::INTEGER, 1));
    v_title TEXT := TRIM(COALESCE(p_book->>'title', ''));
    v_rack TEXT := COALESCE(NULLIF(TRIM(p_book->>'rack_location'), ''), 'Rack 1');
    v_shelf TEXT := COALESCE(NULLIF(TRIM(p_book->>'shelf_location'), ''), 'Shelf 1');
    v_price NUMERIC := COALESCE((p_book->>'purchase_price')::NUMERIC, 0.0);
    v_supplier TEXT := COALESCE(NULLIF(TRIM(p_book->>'supplier'), ''), 'Imported');
    v_isbn13 TEXT := NULLIF(TRIM(COALESCE(p_book->>'isbn13', '')), '');
    v_isbn10 TEXT := NULLIF(TRIM(COALESCE(p_book->>'isbn10', '')), '');
    v_prefix TEXT;
    v_seq INTEGER;
    v_acc TEXT;
    v_idx INTEGER;
BEGIN
    INSERT INTO public.library_books (
        school_id, title, subtitle, author, publisher, isbn13, isbn10, isbn,
        category_name, category, publication_year, pages, rack_location, shelf_location,
        purchase_price, supplier, total_copies, available_copies, status, created_by, updated_by
    ) VALUES (
        p_school_id,
        v_title,
        NULLIF(TRIM(COALESCE(p_book->>'subtitle', '')), ''),
        TRIM(COALESCE(p_book->>'author', '')),
        NULLIF(TRIM(COALESCE(p_book->>'publisher', '')), ''),
        v_isbn13,
        v_isbn10,
        COALESCE(v_isbn13, v_isbn10),
        COALESCE(NULLIF(TRIM(p_book->>'category_name'), ''), 'General'),
        COALESCE(NULLIF(TRIM(p_book->>'category_name'), ''), 'General'),
        COALESCE((p_book->>'publication_year')::INTEGER, 2026),
        NULLIF(p_book->>'pages', '')::INTEGER,
        v_rack,
        v_shelf,
        v_price,
        v_supplier,
        v_copies,
        v_copies,
        'ACTIVE',
        p_user_id,
        p_user_id
    )
    RETURNING id INTO v_book_id;

    v_prefix := 'ACC-' || TO_CHAR(NOW(), 'YYYY') || '-';
    SELECT COALESCE(MAX(SUBSTRING(accession_number FROM '[0-9]+$')::INTEGER), 0)
    INTO v_seq
    FROM public.library_book_copies
    WHERE school_id = p_school_id AND accession_number LIKE v_prefix || '%';

    FOR v_idx IN 1..v_copies LOOP
        v_seq := v_seq + 1;
        v_acc := v_prefix || LPAD(v_seq::TEXT, 5, '0') || '-' || UPPER(SUBSTR(MD5(gen_random_uuid()::TEXT), 1, 3));
        INSERT INTO public.library_book_copies (
            book_id, school_id, accession_number, barcode, qr_code, copy_number,
            condition, status, location, rack, shelf, purchase_price, supplier,
            acquisition_date, created_by, updated_by
        ) VALUES (
            v_book_id, p_school_id, v_acc,
            'BC' || SUBSTR(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 8),
            'QR' || SUBSTR(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 8),
            v_idx,
            'GOOD', 'AVAILABLE', v_rack || ' - ' || v_shelf, v_rack, v_shelf,
            v_price, v_supplier, CURRENT_DATE, p_user_id, p_user_id
        );
    END LOOP;

    RETURN jsonb_build_object('success', TRUE, 'book_id', v_book_id, 'copies_created', v_copies);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_get_library_members_context(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_profiles JSONB;
    v_members JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id,
        'full_name', full_name,
        'email', email,
        'phone', phone,
        'admission_number', admission_number,
        'employee_id', employee_id,
        'role', role
    )), '[]'::JSONB)
    INTO v_profiles
    FROM public.profiles
    WHERE school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(profile_id::TEXT), '[]'::JSONB)
    INTO v_members
    FROM public.library_members
    WHERE school_id = p_school_id AND archived_at IS NULL;

    RETURN jsonb_build_object('profiles', v_profiles, 'existing_profile_ids', v_members);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_import_library_member(
    p_school_id UUID,
    p_user_id UUID,
    p_profile_id UUID,
    p_membership_type TEXT,
    p_borrowing_limit INTEGER DEFAULT 3
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_code TEXT;
    v_expiry DATE := (MAKE_DATE(EXTRACT(YEAR FROM CURRENT_DATE)::INTEGER + 1, 3, 31));
    v_id UUID;
BEGIN
    IF EXISTS (
        SELECT 1 FROM public.library_members
        WHERE school_id = p_school_id AND profile_id = p_profile_id AND archived_at IS NULL
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Profile is already an active library member');
    END IF;

    v_code := 'LIBM-' || TO_CHAR(NOW(), 'YYMM') || '-' || UPPER(SUBSTR(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 5));

    INSERT INTO public.library_members (
        school_id, profile_id, member_code, membership_type,
        membership_start_date, membership_expiry_date, borrowing_limit,
        status, created_by, updated_by
    ) VALUES (
        p_school_id, p_profile_id, v_code, COALESCE(NULLIF(TRIM(p_membership_type), ''), 'Student'),
        CURRENT_DATE, v_expiry, GREATEST(1, COALESCE(p_borrowing_limit, 3)),
        'ACTIVE', p_user_id, p_user_id
    )
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('success', TRUE, 'member_id', v_id, 'member_code', v_code);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_export_library_members(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_rows JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
    INTO v_rows
    FROM (
        SELECT jsonb_build_object(
            'member_code', COALESCE(lm.member_code, ''),
            'full_name', COALESCE(p.full_name, ''),
            'email', COALESCE(p.email, ''),
            'phone', COALESCE(p.phone, ''),
            'role', COALESCE(p.role, ''),
            'membership_type', COALESCE(lm.membership_type, ''),
            'borrowing_limit', COALESCE(lm.borrowing_limit, 3),
            'status', COALESCE(lm.status, 'ACTIVE'),
            'expiry_date', COALESCE(lm.membership_expiry_date::TEXT, '')
        ) AS row_obj
        FROM public.library_members lm
        JOIN public.profiles p ON p.id = lm.profile_id
        WHERE lm.school_id = p_school_id AND lm.archived_at IS NULL
        ORDER BY p.full_name ASC
    ) s;

    RETURN v_rows;
END;
$$;


-- ============================================================================
-- 4. ATTENDANCE PROCS (STUDENT & STAFF)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_bulk_export_attendance(
    p_school_id UUID,
    p_entity TEXT DEFAULT 'student',
    p_date DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_rows JSONB;
    v_fallback_date TEXT := COALESCE(p_date::TEXT, CURRENT_DATE::TEXT);
BEGIN
    IF p_entity = 'staff' THEN
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'full_name', COALESCE(p.full_name, ''),
                'email', COALESCE(p.email, ''),
                'employee_id', COALESCE(p.employee_id, ''),
                'department', COALESCE(p.department, ''),
                'att_date', COALESCE(asr.attendance_date::TEXT, v_fallback_date),
                'status', COALESCE(asr.status, 'NOT_MARKED'),
                'check_in', COALESCE(asr.check_in_time::TEXT, ''),
                'check_out', COALESCE(asr.check_out_time::TEXT, ''),
                'is_wfh', COALESCE(asr.is_wfh, FALSE),
                'remarks', COALESCE(asr.remarks, '')
            ) AS row_obj
            FROM public.profiles p
            LEFT JOIN public.attendance_staff_records asr
              ON asr.employee_id = p.id AND asr.school_id = p.school_id
             AND (p_date IS NULL OR asr.attendance_date = p_date)
            WHERE p.school_id = p_school_id AND p.role NOT IN ('student', 'parent')
            ORDER BY p.full_name ASC
            LIMIT 2000
        ) st;
    ELSE
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'full_name', COALESCE(p.full_name, ''),
                'email', COALESCE(p.email, ''),
                'admission_number', COALESCE(p.admission_number, ''),
                'roll_number', p.roll_number,
                'class_name', COALESCE(p.class, ''),
                'att_date', COALESCE(adr.attendance_date::TEXT, v_fallback_date),
                'status', COALESCE(adr.status, 'NOT_MARKED'),
                'remarks', COALESCE(adr.remarks, '')
            ) AS row_obj
            FROM public.profiles p
            LEFT JOIN public.attendance_daily_records adr
              ON adr.student_id = p.id AND adr.school_id = p.school_id
             AND (p_date IS NULL OR adr.attendance_date = p_date)
            WHERE p.school_id = p_school_id AND p.role = 'student'
            ORDER BY p.class ASC, p.roll_number ASC NULLS LAST, p.full_name ASC
            LIMIT 3000
        ) su;
    END IF;

    RETURN v_rows;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_get_attendance_lookup(
    p_school_id UUID,
    p_entity TEXT DEFAULT 'student'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_people JSONB;
    v_classes JSONB := '[]'::JSONB;
BEGIN
    IF p_entity = 'staff' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', id,
            'full_name', full_name,
            'email', email,
            'employee_id', employee_id
        )), '[]'::JSONB)
        INTO v_people
        FROM public.profiles
        WHERE school_id = p_school_id AND role NOT IN ('student', 'parent');
    ELSE
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', id,
            'full_name', full_name,
            'email', email,
            'admission_number', admission_number,
            'roll_number', roll_number,
            'class', class
        )), '[]'::JSONB)
        INTO v_people
        FROM public.profiles
        WHERE school_id = p_school_id AND role = 'student';

        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name)), '[]'::JSONB)
        INTO v_classes
        FROM public.academic_classes
        WHERE school_id = p_school_id;
    END IF;

    RETURN jsonb_build_object('people', v_people, 'classes', v_classes);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_upsert_student_attendance(
    p_school_id UUID,
    p_user_id UUID,
    p_student_id UUID,
    p_class_id UUID,
    p_attendance_date DATE,
    p_status TEXT,
    p_remarks TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
    INSERT INTO public.attendance_daily_records (
        school_id, student_id, class_id, attendance_date, status, remarks,
        is_all_day, created_by, updated_by, updated_at
    ) VALUES (
        p_school_id, p_student_id, p_class_id, p_attendance_date, p_status, COALESCE(p_remarks, ''),
        TRUE, p_user_id, p_user_id, NOW()
    )
    ON CONFLICT (school_id, student_id, attendance_date) DO UPDATE SET
        status = EXCLUDED.status,
        remarks = EXCLUDED.remarks,
        updated_by = EXCLUDED.updated_by,
        updated_at = NOW();

    RETURN jsonb_build_object('success', TRUE);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_upsert_staff_attendance(
    p_school_id UUID,
    p_user_id UUID,
    p_employee_id UUID,
    p_attendance_date DATE,
    p_status TEXT,
    p_check_in_time TIME DEFAULT NULL,
    p_check_out_time TIME DEFAULT NULL,
    p_is_wfh BOOLEAN DEFAULT FALSE,
    p_remarks TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
    INSERT INTO public.attendance_staff_records (
        school_id, employee_id, attendance_date, status, check_in_time,
        check_out_time, is_wfh, remarks, created_by, updated_by, updated_at
    ) VALUES (
        p_school_id, p_employee_id, p_attendance_date, p_status, p_check_in_time,
        p_check_out_time, COALESCE(p_is_wfh, FALSE), COALESCE(p_remarks, ''), p_user_id, p_user_id, NOW()
    )
    ON CONFLICT (school_id, employee_id, attendance_date) DO UPDATE SET
        status = EXCLUDED.status,
        check_in_time = COALESCE(EXCLUDED.check_in_time, public.attendance_staff_records.check_in_time),
        check_out_time = COALESCE(EXCLUDED.check_out_time, public.attendance_staff_records.check_out_time),
        is_wfh = EXCLUDED.is_wfh,
        remarks = EXCLUDED.remarks,
        updated_by = EXCLUDED.updated_by,
        updated_at = NOW();

    RETURN jsonb_build_object('success', TRUE);
END;
$$;


-- ============================================================================
-- 5. INVENTORY PROCS
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_bulk_get_inventory_context(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_stores JSONB;
    v_skus JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id,
        'store_code', UPPER(store_code),
        'is_active', COALESCE(is_active, TRUE)
    )), '[]'::JSONB)
    INTO v_stores
    FROM public.inventory_stores
    WHERE school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(UPPER(sku)), '[]'::JSONB)
    INTO v_skus
    FROM public.inventory_items
    WHERE school_id = p_school_id AND sku IS NOT NULL AND TRIM(sku) <> '';

    RETURN jsonb_build_object('stores', v_stores, 'existing_skus', v_skus);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_upsert_inventory_store(
    p_school_id UUID,
    p_store JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_id UUID;
BEGIN
    INSERT INTO public.inventory_stores (
        school_id, store_code, store_name, location, building, floor,
        department_name, contact_phone, capacity_sqft, is_active
    ) VALUES (
        p_school_id,
        UPPER(TRIM(p_store->>'store_code')),
        TRIM(p_store->>'store_name'),
        COALESCE(NULLIF(TRIM(p_store->>'location'), ''), 'Main Campus'),
        COALESCE(p_store->>'building', ''),
        COALESCE(p_store->>'floor', ''),
        COALESCE(NULLIF(TRIM(p_store->>'department_name'), ''), 'General'),
        COALESCE(p_store->>'contact_phone', ''),
        GREATEST(0, COALESCE((p_store->>'capacity_sqft')::INTEGER, 500)),
        TRUE
    )
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('success', TRUE, 'store_id', v_id);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_ensure_default_inventory_store(p_school_id UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_id UUID;
BEGIN
    SELECT id INTO v_id
    FROM public.inventory_stores
    WHERE school_id = p_school_id AND is_active = TRUE
    ORDER BY created_at ASC
    LIMIT 1;

    IF v_id IS NOT NULL THEN
        RETURN v_id;
    END IF;

    INSERT INTO public.inventory_stores (
        school_id, store_code, store_name, location, department_name, is_active
    ) VALUES (
        p_school_id, 'STR-MAIN', 'Main Campus Store', 'Main Campus', 'Administration', TRUE
    )
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
        SELECT id INTO v_id
        FROM public.inventory_stores
        WHERE school_id = p_school_id
        LIMIT 1;
    END IF;

    RETURN v_id;
END;
$$;


-- ============================================================================
-- 6. CAMPUS MANAGEMENT PROCS
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_bulk_get_campus_context(p_school_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_buildings JSONB;
    v_floors JSONB;
    v_facility_codes JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'code', UPPER(code))), '[]'::JSONB)
    INTO v_buildings
    FROM public.buildings
    WHERE school_id = p_school_id AND deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'building_id', building_id, 'floor_code', UPPER(floor_code))), '[]'::JSONB)
    INTO v_floors
    FROM public.building_floors
    WHERE school_id = p_school_id AND deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(UPPER(code)), '[]'::JSONB)
    INTO v_facility_codes
    FROM public.campus_facilities
    WHERE school_id = p_school_id AND deleted_at IS NULL AND code IS NOT NULL;

    RETURN jsonb_build_object('buildings', v_buildings, 'floors', v_floors, 'facility_codes', v_facility_codes);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_insert_campus_facility(
    p_school_id UUID,
    p_user_id UUID,
    p_facility JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_id UUID;
BEGIN
    INSERT INTO public.campus_facilities (
        school_id, name, code, category, building_id, floor_id,
        capacity, area, manager_name, manager_phone, status,
        description, created_by, updated_by
    ) VALUES (
        p_school_id,
        TRIM(p_facility->>'name'),
        UPPER(TRIM(p_facility->>'code')),
        COALESCE(NULLIF(TRIM(p_facility->>'category'), ''), 'Specialized Laboratory'),
        NULLIF(p_facility->>'building_id', '')::UUID,
        NULLIF(p_facility->>'floor_id', '')::UUID,
        GREATEST(0, COALESCE((p_facility->>'capacity')::INTEGER, 50)),
        GREATEST(0.0, COALESCE((p_facility->>'area')::NUMERIC, 0.0)),
        NULLIF(TRIM(COALESCE(p_facility->>'manager_name', '')), ''),
        NULLIF(TRIM(COALESCE(p_facility->>'manager_phone', '')), ''),
        COALESCE(NULLIF(TRIM(p_facility->>'status'), ''), 'Operational'),
        NULLIF(TRIM(COALESCE(p_facility->>'description', '')), ''),
        p_user_id,
        p_user_id
    )
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('success', TRUE, 'facility_id', v_id);
END;
$$;


-- ============================================================================
-- 7. ACADEMICS PROCS (CLASSES, SECTIONS, SUBJECTS)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_bulk_export_academics(
    p_school_id UUID,
    p_entity TEXT DEFAULT 'classes',
    p_academic_year TEXT DEFAULT '2026-27'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_rows JSONB;
BEGIN
    IF p_entity = 'sections' THEN
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'class_name', COALESCE(c.name, ''),
                'section_name', COALESCE(s.name, ''),
                'section_code', COALESCE(s.code, ''),
                'capacity', COALESCE(s.capacity, 40),
                'room_number', COALESCE(s.room_number, ''),
                'academic_year', COALESCE(s.academic_year, p_academic_year),
                'status', COALESCE(s.status, 'ACTIVE')
            ) AS row_obj
            FROM public.academic_sections s
            JOIN public.academic_classes c ON c.id = s.class_id
            WHERE s.school_id = p_school_id AND s.deleted_at IS NULL
              AND (p_academic_year IS NULL OR TRIM(p_academic_year) = '' OR REPLACE(s.academic_year, ' ', '') = REPLACE(p_academic_year, ' ', ''))
            ORDER BY c.display_order ASC, s.name ASC
        ) sec;
    ELSIF p_entity = 'subjects' THEN
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'subject_name', COALESCE(name, ''),
                'code', COALESCE(code, ''),
                'type', COALESCE(type, 'Core'),
                'periods_per_week', COALESCE(periods_per_week, 5),
                'is_optional', COALESCE(is_optional, FALSE),
                'status', COALESCE(status, 'ACTIVE')
            ) AS row_obj
            FROM public.academic_subjects
            WHERE school_id = p_school_id AND deleted_at IS NULL
            ORDER BY name ASC
        ) sub;
    ELSE
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'class_name', COALESCE(name, ''),
                'code', COALESCE(code, ''),
                'stage', COALESCE(stage, 'Secondary'),
                'academic_year', COALESCE(academic_year, p_academic_year),
                'display_order', COALESCE(display_order, 1),
                'status', COALESCE(status, 'ACTIVE')
            ) AS row_obj
            FROM public.academic_classes
            WHERE school_id = p_school_id AND deleted_at IS NULL
              AND (p_academic_year IS NULL OR TRIM(p_academic_year) = '' OR REPLACE(academic_year, ' ', '') = REPLACE(p_academic_year, ' ', ''))
            ORDER BY display_order ASC, name ASC
        ) cls;
    END IF;

    RETURN v_rows;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_upsert_academic_class(
    p_school_id UUID,
    p_user_id UUID,
    p_data JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_name TEXT := TRIM(COALESCE(p_data->>'class_name', ''));
    v_code TEXT := UPPER(TRIM(COALESCE(p_data->>'code', '')));
    v_stage TEXT := COALESCE(NULLIF(TRIM(p_data->>'stage'), ''), 'Secondary');
    v_year TEXT := COALESCE(NULLIF(TRIM(p_data->>'academic_year'), ''), '2026-27');
    v_order INTEGER := GREATEST(1, COALESCE((p_data->>'display_order')::INTEGER, 1));
    v_status TEXT := UPPER(COALESCE(NULLIF(TRIM(p_data->>'status'), ''), 'ACTIVE'));
    v_id UUID;
BEGIN
    IF v_name = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Class Name is required');
    END IF;
    IF v_code = '' THEN
        v_code := UPPER(REGEXP_REPLACE(v_name, '[^A-Za-z0-9]+', '', 'g'));
    END IF;
    IF v_status NOT IN ('ACTIVE', 'INACTIVE', 'ARCHIVED') THEN
        v_status := 'ACTIVE';
    END IF;

    SELECT id INTO v_id
    FROM public.academic_classes
    WHERE school_id = p_school_id AND academic_year = v_year AND deleted_at IS NULL
      AND (UPPER(code) = UPPER(v_code) OR UPPER(name) = UPPER(v_name))
    LIMIT 1;

    IF v_id IS NOT NULL THEN
        UPDATE public.academic_classes
        SET name = v_name,
            code = v_code,
            stage = v_stage,
            display_order = v_order,
            status = v_status,
            updated_by = p_user_id,
            updated_at = NOW()
        WHERE id = v_id;
    ELSE
        INSERT INTO public.academic_classes (
            school_id, name, code, stage, academic_year, display_order, status, created_by, updated_by
        ) VALUES (
            p_school_id, v_name, v_code, v_stage, v_year, v_order, v_status, p_user_id, p_user_id
        )
        RETURNING id INTO v_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_upsert_academic_section(
    p_school_id UUID,
    p_user_id UUID,
    p_data JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_class_name TEXT := TRIM(COALESCE(p_data->>'class_name', ''));
    v_sec_name TEXT := TRIM(COALESCE(p_data->>'section_name', ''));
    v_sec_code TEXT := UPPER(TRIM(COALESCE(p_data->>'section_code', '')));
    v_year TEXT := COALESCE(NULLIF(TRIM(p_data->>'academic_year'), ''), '2026-27');
    v_cap INTEGER := GREATEST(1, COALESCE((p_data->>'capacity')::INTEGER, 40));
    v_room TEXT := NULLIF(TRIM(COALESCE(p_data->>'room_number', '')), '');
    v_status TEXT := UPPER(COALESCE(NULLIF(TRIM(p_data->>'status'), ''), 'ACTIVE'));
    v_class_id UUID;
    v_id UUID;
BEGIN
    SELECT id INTO v_class_id
    FROM public.academic_classes
    WHERE school_id = p_school_id AND deleted_at IS NULL
      AND (UPPER(name) = UPPER(v_class_name) OR UPPER(code) = UPPER(v_class_name))
      AND (academic_year = v_year OR REPLACE(academic_year, ' ', '') = REPLACE(v_year, ' ', ''))
    LIMIT 1;

    IF v_class_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Class ''' || v_class_name || ''' not found in this institute');
    END IF;
    IF v_sec_name = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Section Name is required');
    END IF;
    IF v_sec_code = '' THEN
        v_sec_code := UPPER(REGEXP_REPLACE(v_class_name || '_' || v_sec_name, '[^A-Za-z0-9]+', '_', 'g'));
    END IF;
    IF v_status NOT IN ('ACTIVE', 'INACTIVE', 'ARCHIVED') THEN
        v_status := 'ACTIVE';
    END IF;

    SELECT id INTO v_id
    FROM public.academic_sections
    WHERE school_id = p_school_id AND class_id = v_class_id AND deleted_at IS NULL
      AND (UPPER(code) = UPPER(v_sec_code) OR UPPER(name) = UPPER(v_sec_name))
    LIMIT 1;

    IF v_id IS NOT NULL THEN
        UPDATE public.academic_sections
        SET name = v_sec_name,
            code = v_sec_code,
            capacity = v_cap,
            room_number = COALESCE(v_room, room_number),
            status = v_status,
            updated_by = p_user_id,
            updated_at = NOW()
        WHERE id = v_id;
    ELSE
        INSERT INTO public.academic_sections (
            school_id, class_id, name, code, capacity, room_number, academic_year, status, created_by, updated_by
        ) VALUES (
            p_school_id, v_class_id, v_sec_name, v_sec_code, v_cap, v_room, v_year, v_status, p_user_id, p_user_id
        )
        RETURNING id INTO v_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_upsert_academic_subject(
    p_school_id UUID,
    p_user_id UUID,
    p_data JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_name TEXT := TRIM(COALESCE(p_data->>'subject_name', ''));
    v_code TEXT := UPPER(TRIM(COALESCE(p_data->>'code', '')));
    v_type TEXT := COALESCE(NULLIF(TRIM(p_data->>'type'), ''), 'Core');
    v_periods INTEGER := GREATEST(1, COALESCE((p_data->>'periods_per_week')::INTEGER, 5));
    v_optional BOOLEAN := COALESCE((p_data->>'is_optional')::BOOLEAN, FALSE);
    v_status TEXT := UPPER(COALESCE(NULLIF(TRIM(p_data->>'status'), ''), 'ACTIVE'));
    v_id UUID;
BEGIN
    IF v_name = '' OR v_code = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Subject Name and Code are required');
    END IF;
    IF v_status NOT IN ('ACTIVE', 'INACTIVE', 'ARCHIVED') THEN
        v_status := 'ACTIVE';
    END IF;

    SELECT id INTO v_id
    FROM public.academic_subjects
    WHERE school_id = p_school_id AND deleted_at IS NULL AND UPPER(code) = UPPER(v_code)
    LIMIT 1;

    IF v_id IS NOT NULL THEN
        UPDATE public.academic_subjects
        SET name = v_name,
            type = v_type,
            periods_per_week = v_periods,
            is_optional = v_optional,
            status = v_status,
            updated_by = p_user_id,
            updated_at = NOW()
        WHERE id = v_id;
    ELSE
        INSERT INTO public.academic_subjects (
            school_id, name, code, type, periods_per_week, is_optional, status, created_by, updated_by
        ) VALUES (
            p_school_id, v_name, v_code, v_type, v_periods, v_optional, v_status, p_user_id, p_user_id
        )
        RETURNING id INTO v_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;


-- ============================================================================
-- 8. FLEET & TRANSPORT PROCS (VEHICLES, ROUTES, STOPS)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_bulk_export_transport(
    p_school_id UUID,
    p_entity TEXT DEFAULT 'vehicles'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_rows JSONB;
BEGIN
    IF p_entity = 'routes' THEN
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'route_code', COALESCE(r.route_code, ''),
                'route_name', COALESCE(r.route_name, ''),
                'area_zone', COALESCE(r.area_zone, ''),
                'distance_km', COALESCE(r.distance_km, 0.0)::FLOAT,
                'start_time', COALESCE(r.start_time::TEXT, ''),
                'end_time', COALESCE(r.end_time::TEXT, ''),
                'vehicle_no', COALESCE(v.vehicle_no, ''),
                'status', COALESCE(r.status, 'Active')
            ) AS row_obj
            FROM public.transport_routes r
            LEFT JOIN public.vehicles v ON v.id = r.vehicle_id
            WHERE r.school_id = p_school_id
            ORDER BY r.route_code ASC
        ) rt;
    ELSIF p_entity = 'stops' THEN
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'route_code', COALESCE(r.route_code, ''),
                'stop_code', COALESCE(s.stop_code, ''),
                'stop_name', COALESCE(s.stop_name, ''),
                'stop_order', COALESCE(s.stop_order, 1),
                'stop_type', COALESCE(s.stop_type, 'Pickup'),
                'landmark', COALESCE(s.landmark, ''),
                'latitude', COALESCE(s.latitude, 0.0)::FLOAT,
                'longitude', COALESCE(s.longitude, 0.0)::FLOAT,
                'estimated_arrival', COALESCE(s.estimated_arrival::TEXT, ''),
                'radius_meters', COALESCE(s.radius_meters, 200),
                'status', COALESCE(s.status, 'Active')
            ) AS row_obj
            FROM public.transport_route_stops s
            JOIN public.transport_routes r ON r.id = s.route_id
            WHERE s.school_id = p_school_id
            ORDER BY r.route_code ASC, s.stop_order ASC
        ) stp;
    ELSE
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'vehicle_no', COALESCE(vehicle_no, ''),
                'bus_number', COALESCE(bus_number, ''),
                'registration_no', COALESCE(registration_no, ''),
                'make_model', COALESCE(make_model, ''),
                'year', COALESCE(year, 2024),
                'fuel_type', COALESCE(fuel_type, 'Diesel'),
                'seating_capacity', COALESCE(seating_capacity, 40),
                'chassis_no', COALESCE(chassis_no, ''),
                'engine_no', COALESCE(engine_no, ''),
                'status', COALESCE(status, 'Active')
            ) AS row_obj
            FROM public.vehicles
            WHERE school_id = p_school_id
            ORDER BY vehicle_no ASC
        ) vh;
    END IF;

    RETURN v_rows;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_upsert_transport_vehicle(
    p_school_id UUID,
    p_user_id UUID,
    p_data JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_no TEXT := UPPER(TRIM(COALESCE(p_data->>'vehicle_no', '')));
    v_id UUID;
BEGIN
    IF v_no = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Vehicle Number is required');
    END IF;

    INSERT INTO public.vehicles (
        school_id, vehicle_no, bus_number, registration_no, make_model,
        year, fuel_type, seating_capacity, chassis_no, engine_no,
        status, is_visible, created_by, updated_by
    ) VALUES (
        p_school_id,
        v_no,
        NULLIF(TRIM(COALESCE(p_data->>'bus_number', '')), ''),
        NULLIF(TRIM(COALESCE(p_data->>'registration_no', '')), ''),
        NULLIF(TRIM(COALESCE(p_data->>'make_model', '')), ''),
        NULLIF(p_data->>'year', '')::INTEGER,
        COALESCE(NULLIF(TRIM(p_data->>'fuel_type'), ''), 'Diesel'),
        GREATEST(1, COALESCE((p_data->>'seating_capacity')::INTEGER, 40)),
        NULLIF(TRIM(COALESCE(p_data->>'chassis_no', '')), ''),
        NULLIF(TRIM(COALESCE(p_data->>'engine_no', '')), ''),
        COALESCE(NULLIF(TRIM(p_data->>'status'), ''), 'Active'),
        TRUE,
        p_user_id,
        p_user_id
    )
    ON CONFLICT (school_id, vehicle_no) DO UPDATE SET
        bus_number = COALESCE(EXCLUDED.bus_number, public.vehicles.bus_number),
        registration_no = COALESCE(EXCLUDED.registration_no, public.vehicles.registration_no),
        make_model = COALESCE(EXCLUDED.make_model, public.vehicles.make_model),
        year = COALESCE(EXCLUDED.year, public.vehicles.year),
        fuel_type = EXCLUDED.fuel_type,
        seating_capacity = EXCLUDED.seating_capacity,
        status = EXCLUDED.status,
        updated_by = p_user_id,
        updated_at = NOW()
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_upsert_transport_route(
    p_school_id UUID,
    p_user_id UUID,
    p_data JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_code TEXT := UPPER(TRIM(COALESCE(p_data->>'route_code', '')));
    v_name TEXT := TRIM(COALESCE(p_data->>'route_name', ''));
    v_veh_no TEXT := UPPER(TRIM(COALESCE(p_data->>'vehicle_no', '')));
    v_vehicle_id UUID := NULL;
    v_id UUID;
BEGIN
    IF v_code = '' OR v_name = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Route Code and Route Name are required');
    END IF;

    IF v_veh_no <> '' THEN
        SELECT id INTO v_vehicle_id
        FROM public.vehicles
        WHERE school_id = p_school_id AND UPPER(vehicle_no) = v_veh_no
        LIMIT 1;
    END IF;

    INSERT INTO public.transport_routes (
        school_id, route_code, route_name, area_zone, distance_km,
        start_time, end_time, vehicle_id, status, is_visible, created_by, updated_by
    ) VALUES (
        p_school_id,
        v_code,
        v_name,
        NULLIF(TRIM(COALESCE(p_data->>'area_zone', '')), ''),
        GREATEST(0.0, COALESCE((p_data->>'distance_km')::NUMERIC, 0.0)),
        NULLIF(TRIM(COALESCE(p_data->>'start_time', '')), '')::TIME,
        NULLIF(TRIM(COALESCE(p_data->>'end_time', '')), '')::TIME,
        v_vehicle_id,
        COALESCE(NULLIF(TRIM(p_data->>'status'), ''), 'Active'),
        TRUE,
        p_user_id,
        p_user_id
    )
    ON CONFLICT (school_id, route_code) DO UPDATE SET
        route_name = EXCLUDED.route_name,
        area_zone = COALESCE(EXCLUDED.area_zone, public.transport_routes.area_zone),
        distance_km = EXCLUDED.distance_km,
        start_time = COALESCE(EXCLUDED.start_time, public.transport_routes.start_time),
        end_time = COALESCE(EXCLUDED.end_time, public.transport_routes.end_time),
        vehicle_id = COALESCE(EXCLUDED.vehicle_id, public.transport_routes.vehicle_id),
        status = EXCLUDED.status,
        updated_by = p_user_id,
        updated_at = NOW()
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_upsert_transport_stop(
    p_school_id UUID,
    p_user_id UUID,
    p_data JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_route_code TEXT := UPPER(TRIM(COALESCE(p_data->>'route_code', '')));
    v_stop_name TEXT := TRIM(COALESCE(p_data->>'stop_name', ''));
    v_stop_code TEXT := UPPER(TRIM(COALESCE(p_data->>'stop_code', '')));
    v_route_id UUID;
    v_lat NUMERIC := (p_data->>'latitude')::NUMERIC;
    v_lng NUMERIC := (p_data->>'longitude')::NUMERIC;
    v_order INTEGER := GREATEST(1, COALESCE((p_data->>'stop_order')::INTEGER, 1));
    v_id UUID;
BEGIN
    SELECT id INTO v_route_id
    FROM public.transport_routes
    WHERE school_id = p_school_id AND UPPER(route_code) = v_route_code
    LIMIT 1;

    IF v_route_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Route Code ''' || v_route_code || ''' not found in this institute');
    END IF;
    IF v_stop_name = '' OR v_lat IS NULL OR v_lng IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Stop Name, Latitude, and Longitude are required');
    END IF;

    SELECT id INTO v_id
    FROM public.transport_route_stops
    WHERE school_id = p_school_id AND route_id = v_route_id
      AND ((v_stop_code <> '' AND UPPER(stop_code) = v_stop_code) OR UPPER(stop_name) = UPPER(v_stop_name))
    LIMIT 1;

    IF v_id IS NOT NULL THEN
        UPDATE public.transport_route_stops
        SET stop_name = v_stop_name,
            stop_code = COALESCE(NULLIF(v_stop_code, ''), stop_code),
            stop_order = v_order,
            stop_type = COALESCE(NULLIF(TRIM(p_data->>'stop_type'), ''), stop_type),
            landmark = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'landmark', '')), ''), landmark),
            latitude = v_lat,
            longitude = v_lng,
            estimated_arrival = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'estimated_arrival', '')), '')::TIME, estimated_arrival),
            radius_meters = GREATEST(10, COALESCE((p_data->>'radius_meters')::INTEGER, radius_meters)),
            status = COALESCE(NULLIF(TRIM(p_data->>'status'), ''), 'Active'),
            updated_by = p_user_id,
            updated_at = NOW()
        WHERE id = v_id;
    ELSE
        INSERT INTO public.transport_route_stops (
            school_id, route_id, stop_name, stop_code, stop_type, landmark,
            latitude, longitude, stop_order, estimated_arrival, radius_meters,
            status, created_by, updated_by
        ) VALUES (
            p_school_id, v_route_id, v_stop_name, NULLIF(v_stop_code, ''),
            COALESCE(NULLIF(TRIM(p_data->>'stop_type'), ''), 'Pickup'),
            NULLIF(TRIM(COALESCE(p_data->>'landmark', '')), ''),
            v_lat, v_lng, v_order,
            NULLIF(TRIM(COALESCE(p_data->>'estimated_arrival', '')), '')::TIME,
            GREATEST(10, COALESCE((p_data->>'radius_meters')::INTEGER, 200)),
            COALESCE(NULLIF(TRIM(p_data->>'status'), ''), 'Active'),
            p_user_id::TEXT, p_user_id
        )
        RETURNING id INTO v_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;


-- ============================================================================
-- 9. HOSTEL MANAGEMENT PROCS (HOSTEL BUILDINGS, FLOORS, ROOMS)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_bulk_export_hostel(
    p_school_id UUID,
    p_entity TEXT DEFAULT 'rooms'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_rows JSONB;
BEGIN
    IF p_entity = 'buildings' THEN
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'hostel_code', COALESCE(code, ''),
                'hostel_name', COALESCE(hostel_name, name, ''),
                'gender_policy', COALESCE(gender_policy, 'BOYS'),
                'building_type', COALESCE(building_type, 'Hostel'),
                'total_floors', COALESCE(total_floors, 1),
                'address', COALESCE(address, ''),
                'description', COALESCE(description, ''),
                'status', COALESCE(operational_status, 'OPERATIONAL')
            ) AS row_obj
            FROM public.hostel_buildings
            WHERE school_id = p_school_id AND deleted_at IS NULL
            ORDER BY code ASC
        ) hb;
    ELSE
        SELECT COALESCE(jsonb_agg(row_obj), '[]'::JSONB)
        INTO v_rows
        FROM (
            SELECT jsonb_build_object(
                'hostel_code', COALESCE(hb.code, ''),
                'floor_code', COALESCE(hf.floor_code, ''),
                'floor_number', COALESCE(hf.floor_number, 0),
                'room_number', COALESCE(hr.room_number, ''),
                'room_name', COALESCE(hr.room_name, ''),
                'room_type', COALESCE(hr.room_type, 'Standard'),
                'capacity', COALESCE(hr.target_capacity, 2),
                'monthly_fee', COALESCE(hr.monthly_fee, 6000.0)::FLOAT,
                'gender_restriction', COALESCE(hr.gender_restriction, 'BOYS'),
                'status', COALESCE(hr.operational_status, 'AVAILABLE')
            ) AS row_obj
            FROM public.hostel_rooms hr
            JOIN public.hostel_buildings hb ON hb.id = hr.building_id
            JOIN public.hostel_floors hf ON hf.id = hr.floor_id
            WHERE hr.school_id = p_school_id AND hr.deleted_at IS NULL
            ORDER BY hb.code ASC, hf.floor_number ASC, hr.room_number ASC
        ) rm;
    END IF;

    RETURN v_rows;
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_upsert_hostel_building(
    p_school_id UUID,
    p_user_id UUID,
    p_data JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_code TEXT := UPPER(TRIM(COALESCE(p_data->>'hostel_code', '')));
    v_name TEXT := TRIM(COALESCE(p_data->>'hostel_name', ''));
    v_gender TEXT := UPPER(COALESCE(NULLIF(TRIM(p_data->>'gender_policy'), ''), 'BOYS'));
    v_type TEXT := COALESCE(NULLIF(TRIM(p_data->>'building_type'), ''), 'Hostel');
    v_floors INTEGER := GREATEST(1, COALESCE((p_data->>'total_floors')::INTEGER, 1));
    v_status TEXT := UPPER(COALESCE(NULLIF(TRIM(p_data->>'status'), ''), 'OPERATIONAL'));
    v_id UUID;
BEGIN
    IF v_code = '' OR v_name = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Hostel Code and Hostel Name are required');
    END IF;

    SELECT id INTO v_id
    FROM public.hostel_buildings
    WHERE school_id = p_school_id AND deleted_at IS NULL AND UPPER(code) = v_code
    LIMIT 1;

    IF v_id IS NOT NULL THEN
        UPDATE public.hostel_buildings
        SET name = v_name,
            hostel_name = v_name,
            gender_policy = v_gender,
            building_type = v_type,
            total_floors = v_floors,
            address = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'address', '')), ''), address),
            description = COALESCE(NULLIF(TRIM(COALESCE(p_data->>'description', '')), ''), description),
            operational_status = v_status,
            updated_by = p_user_id,
            updated_at = NOW()
        WHERE id = v_id;
    ELSE
        INSERT INTO public.hostel_buildings (
            school_id, code, name, hostel_name, gender_policy, building_type,
            total_floors, address, description, operational_status, created_by, updated_by
        ) VALUES (
            p_school_id, v_code, v_name, v_name, v_gender, v_type,
            v_floors, NULLIF(TRIM(COALESCE(p_data->>'address', '')), ''),
            NULLIF(TRIM(COALESCE(p_data->>'description', '')), ''),
            v_status, p_user_id, p_user_id
        )
        RETURNING id INTO v_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_bulk_upsert_hostel_room(
    p_school_id UUID,
    p_user_id UUID,
    p_data JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_hcode TEXT := UPPER(TRIM(COALESCE(p_data->>'hostel_code', '')));
    v_fcode TEXT := UPPER(TRIM(COALESCE(p_data->>'floor_code', 'G')));
    v_fnum INTEGER := COALESCE((p_data->>'floor_number')::INTEGER, 0);
    v_rnum TEXT := TRIM(COALESCE(p_data->>'room_number', ''));
    v_rname TEXT := COALESCE(NULLIF(TRIM(p_data->>'room_name'), ''), 'Room ' || v_rnum);
    v_rtype TEXT := COALESCE(NULLIF(TRIM(p_data->>'room_type'), ''), 'Standard');
    v_cap INTEGER := GREATEST(1, COALESCE((p_data->>'capacity')::INTEGER, 2));
    v_fee NUMERIC := GREATEST(0.0, COALESCE((p_data->>'monthly_fee')::NUMERIC, 6000.0));
    v_gender TEXT := UPPER(COALESCE(NULLIF(TRIM(p_data->>'gender_restriction'), ''), 'BOYS'));
    v_status TEXT := UPPER(COALESCE(NULLIF(TRIM(p_data->>'status'), ''), 'AVAILABLE'));
    v_bld_id UUID;
    v_flr_id UUID;
    v_room_code TEXT;
    v_room_id UUID;
    v_b_idx INTEGER;
BEGIN
    IF v_hcode = '' OR v_rnum = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Hostel Code and Room Number are required');
    END IF;

    SELECT id INTO v_bld_id
    FROM public.hostel_buildings
    WHERE school_id = p_school_id AND deleted_at IS NULL AND UPPER(code) = v_hcode
    LIMIT 1;

    IF v_bld_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Hostel Building ''' || v_hcode || ''' not found in this institute');
    END IF;

    -- Find or auto-create target floor on this hostel building
    SELECT id INTO v_flr_id
    FROM public.hostel_floors
    WHERE school_id = p_school_id AND building_id = v_bld_id AND deleted_at IS NULL
      AND (UPPER(floor_code) = v_fcode OR floor_number = v_fnum)
    LIMIT 1;

    IF v_flr_id IS NULL THEN
        INSERT INTO public.hostel_floors (
            school_id, building_id, floor_number, floor_code, floor_name,
            operational_status, created_by, updated_by
        ) VALUES (
            p_school_id, v_bld_id, v_fnum, v_fcode,
            CASE WHEN v_fnum = 0 THEN 'Ground Floor' ELSE 'Floor ' || v_fnum::TEXT END,
            'OPERATIONAL', p_user_id, p_user_id
        )
        RETURNING id INTO v_flr_id;
    END IF;

    v_room_code := UPPER(v_hcode || '-' || v_rnum);

    SELECT id INTO v_room_id
    FROM public.hostel_rooms
    WHERE school_id = p_school_id AND building_id = v_bld_id AND floor_id = v_flr_id
      AND deleted_at IS NULL AND UPPER(room_number) = UPPER(v_rnum)
    LIMIT 1;

    IF v_room_id IS NOT NULL THEN
        UPDATE public.hostel_rooms
        SET room_name = v_rname,
            room_type = v_rtype,
            target_capacity = v_cap,
            monthly_fee = v_fee,
            gender_restriction = v_gender,
            operational_status = v_status,
            updated_by = p_user_id,
            updated_at = NOW()
        WHERE id = v_room_id;
    ELSE
        INSERT INTO public.hostel_rooms (
            school_id, building_id, floor_id, room_number, room_code, room_name,
            room_type, is_residential, target_capacity, monthly_fee, gender_restriction,
            operational_status, created_by, updated_by
        ) VALUES (
            p_school_id, v_bld_id, v_flr_id, v_rnum, v_room_code, v_rname,
            v_rtype, TRUE, v_cap, v_fee, v_gender, v_status, p_user_id, p_user_id
        )
        RETURNING id INTO v_room_id;

        FOR v_b_idx IN 1..v_cap LOOP
            INSERT INTO public.hostel_beds (
                school_id, building_id, floor_id, room_id, bed_code, bed_type,
                condition, status, monthly_fee, created_by, updated_by
            ) VALUES (
                p_school_id, v_bld_id, v_flr_id, v_room_id, 'Bed ' || v_b_idx::TEXT,
                'Single', 'GOOD', 'AVAILABLE', v_fee, p_user_id, p_user_id
            ) ON CONFLICT DO NOTHING;
        END LOOP;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_room_id, 'room_code', v_room_code);
END;
$$;

COMMIT;
