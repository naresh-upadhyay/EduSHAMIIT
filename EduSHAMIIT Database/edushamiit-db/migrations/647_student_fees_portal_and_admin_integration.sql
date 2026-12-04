-- ============================================================================
-- Migration: 647_student_fees_portal_and_admin_integration.sql
-- Purpose:
--   1. Unified Student Fee Portal stored procedures reading & writing the same
--      authoritative tables as Admin Student Fee Management
--      (student_fee_invoices, student_fee_payments, student_fee_concessions,
--       student_fee_penalties, student_fee_refunds, student_fee_structures,
--       student_fee_audit_logs, payment_intents, payment_manual_reviews).
--   2. Student Self-Pay atomic stored procedure (supports single & multi-invoice
--      payments, instant settlement & UTR verification submission).
--   3. Stored procedures for UTR submission & Admin payment verification status
--      updates (no raw SQL in FastAPI).
--   4. Enhanced fn_list_all_student_payments & fn_student_fee_account_details
--      with verification status support & invoice linkage.
-- ============================================================================

BEGIN;

-- 1. Safe Receipt Number Helper for Student Fee Payments
CREATE OR REPLACE FUNCTION public.fn_next_student_fee_receipt_number(p_school_id UUID)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_max_seq INT := 0;
    v_yr TEXT := EXTRACT(YEAR FROM CURRENT_DATE)::TEXT;
BEGIN
    SELECT COALESCE(MAX(
        CASE
            WHEN receipt_number ~ '^REC-[0-9]{4}-[0-9]+$'
            THEN SUBSTRING(receipt_number FROM 10)::INT
            ELSE 0
        END
    ), 0)
    INTO v_max_seq
    FROM public.student_fee_payments
    WHERE school_id = p_school_id;

    RETURN 'REC-' || v_yr || '-' || LPAD((v_max_seq + 1)::TEXT, 5, '0');
END;
$$;


-- 2. Complete Student Fee Portal (360 view + filters + settings + fee structure)
CREATE OR REPLACE FUNCTION public.fn_get_student_fee_portal(
    p_school_id UUID,
    p_student_id UUID,
    p_academic_year TEXT DEFAULT NULL,
    p_status TEXT DEFAULT 'ALL',
    p_fee_type TEXT DEFAULT 'ALL',
    p_search TEXT DEFAULT '',
    p_from_date DATE DEFAULT NULL,
    p_to_date DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_student_row RECORD;
    v_class_name TEXT := '';
    v_section_name TEXT := '';
    v_school_name TEXT := 'EduSHAMIIT Academy';
    v_filter_year TEXT := TRIM(COALESCE(p_academic_year, ''));
    v_use_year BOOLEAN := FALSE;
    v_clean_status TEXT := UPPER(TRIM(COALESCE(p_status, 'ALL')));
    v_clean_type TEXT := TRIM(COALESCE(p_fee_type, 'ALL'));
    v_clean_search TEXT := TRIM(COALESCE(p_search, ''));

    v_total_billed NUMERIC(14,2) := 0.0;
    v_total_paid NUMERIC(14,2) := 0.0;
    v_balance NUMERIC(14,2) := 0.0;
    v_overdue_amt NUMERIC(14,2) := 0.0;
    v_global_billed NUMERIC(14,2) := 0.0;
    v_global_paid NUMERIC(14,2) := 0.0;
    v_advance NUMERIC(14,2) := 0.0;
    v_total_concessions NUMERIC(14,2) := 0.0;
    v_total_penalties NUMERIC(14,2) := 0.0;
    v_total_refunded NUMERIC(14,2) := 0.0;
    v_collection_rate NUMERIC(6,2) := 0.0;

    v_invoices_count INT := 0;
    v_paid_count INT := 0;
    v_partial_count INT := 0;
    v_pending_count INT := 0;
    v_overdue_count INT := 0;
    v_payments_count INT := 0;
    v_waiting_verif_count INT := 0;
    v_overall_status TEXT := 'Unbilled';

    v_upi_vpa TEXT := 'edushamiit@okaxis';
    v_beneficiary TEXT := 'EduSHAMIIT Academy';
    v_settings JSONB;
    v_invoices JSONB := '[]'::jsonb;
    v_pending_invoices JSONB := '[]'::jsonb;
    v_payments JSONB := '[]'::jsonb;
    v_concessions JSONB := '[]'::jsonb;
    v_penalties JSONB := '[]'::jsonb;
    v_refunds JSONB := '[]'::jsonb;
    v_audit_logs JSONB := '[]'::jsonb;
    v_academic_years JSONB := '[]'::jsonb;
    v_fee_types JSONB := '[]'::jsonb;
    v_category_breakdown JSONB := '[]'::jsonb;
    v_fee_structure JSONB := '{}'::jsonb;
BEGIN
    -- Expire stale waiting UPI QR payments safely
    BEGIN
        PERFORM public.fn_expire_waiting_upi_payments(p_school_id);
    EXCEPTION WHEN OTHERS THEN
        NULL;
    END;

    -- Check academic year filter
    IF v_filter_year <> '' AND UPPER(v_filter_year) NOT IN ('ALL', 'ALL YEARS', 'ALL_YEARS') THEN
        v_use_year := TRUE;
    END IF;

    -- Fetch student profile & school
    SELECT p.id, p.full_name, p.email, p.phone, p.class, p.roll_number, p.admission_number, p.avatar_url,
           COALESCE(s.name, 'EduSHAMIIT Academy') AS school_name
    INTO v_student_row
    FROM public.profiles p
    LEFT JOIN public.schools s ON s.id = p.school_id
    WHERE p.id = p_student_id AND p.school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'message', 'Student profile not found');
    END IF;

    v_school_name := v_student_row.school_name;
    v_beneficiary := v_school_name;

    -- Resolve canonical Class & Section
    SELECT COALESCE(ac.name, v_student_row.class, 'Unassigned'),
           COALESCE(asec.name, '')
    INTO v_class_name, v_section_name
    FROM public.student_class_assignments sca
    LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
    LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id
    WHERE sca.student_id = p_student_id AND sca.school_id = p_school_id AND sca.status = 'ACTIVE'
    LIMIT 1;

    IF v_class_name IS NULL OR TRIM(v_class_name) = '' THEN
        v_class_name := COALESCE(NULLIF(TRIM(v_student_row.class), ''), 'Unassigned');
    END IF;

    -- Payment settings + UPI info
    SELECT vpa, COALESCE(NULLIF(beneficiary_name, ''), display_name, v_school_name)
    INTO v_upi_vpa, v_beneficiary
    FROM public.school_upi_accounts
    WHERE school_id = p_school_id AND is_active = TRUE
    ORDER BY is_default DESC, created_at ASC
    LIMIT 1;

    IF v_upi_vpa IS NULL THEN
        SELECT upi_id, COALESCE(NULLIF(account_holder_name, ''), v_school_name)
        INTO v_upi_vpa, v_beneficiary
        FROM public.school_payment_configs
        WHERE school_id = p_school_id
        LIMIT 1;
    END IF;

    SELECT jsonb_build_object(
        'online_collection_enabled', COALESCE(ips.online_collection_enabled, TRUE),
        'allow_partial_payments', COALESCE(ips.allow_partial_payments, TRUE),
        'allow_advance_payments', COALESCE(ips.allow_advance_payments, FALSE),
        'allow_multiple_payments', COALESCE(ips.allow_multiple_payments, TRUE),
        'allow_student_self_pay', COALESCE(ips.allow_student_self_pay, TRUE),
        'direct_bank_transfer_enabled', COALESCE(ips.direct_bank_transfer_enabled, TRUE),
        'qr_validity_minutes', COALESCE(ips.qr_validity_minutes, 5),
        'grace_period_minutes', COALESCE(ips.grace_period_minutes, 2),
        'refund_policy_days', COALESCE(ips.refund_policy_days, 7),
        'upi_vpa', COALESCE(v_upi_vpa, 'edushamiit@okaxis'),
        'beneficiary_name', COALESCE(v_beneficiary, v_school_name)
    )
    INTO v_settings
    FROM (SELECT 1) dummy
    LEFT JOIN public.institution_payment_settings ips ON ips.school_id = p_school_id;

    -- Global totals for true Advance Credit Wallet calculation
    SELECT
        COALESCE(SUM(i.total_billed), 0.0),
        COALESCE(SUM(i.paid_amount), 0.0) + COALESCE((
            SELECT SUM(pay.amount_paid)
            FROM public.student_fee_payments pay
            WHERE pay.student_id = p_student_id AND pay.school_id = p_school_id
              AND pay.invoice_id IS NULL
              AND (pay.status IS NULL OR UPPER(pay.status) IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS'))
        ), 0.0)
    INTO v_global_billed, v_global_paid
    FROM public.student_fee_invoices i
    WHERE i.student_id = p_student_id AND i.school_id = p_school_id
      AND COALESCE(i.status, '') <> 'Cancelled';

    v_advance := GREATEST(0.0, v_global_paid - v_global_billed);

    -- Year-scoped KPI summary
    SELECT
        COALESCE(SUM(i.total_billed), 0.0),
        COALESCE(SUM(i.paid_amount), 0.0),
        COALESCE(SUM(i.balance_amount), 0.0),
        COALESCE(SUM(CASE WHEN i.balance_amount > 0 AND i.due_date < CURRENT_DATE THEN i.balance_amount ELSE 0.0 END), 0.0),
        COALESCE(SUM(i.concession_amount), 0.0),
        COALESCE(SUM(i.penalty_amount), 0.0),
        COUNT(*)::INT,
        COUNT(*) FILTER (WHERE i.balance_amount <= 0 AND i.total_billed > 0 OR LOWER(COALESCE(i.status, '')) IN ('paid', 'overpaid'))::INT,
        COUNT(*) FILTER (WHERE i.balance_amount > 0 AND i.paid_amount > 0)::INT,
        COUNT(*) FILTER (WHERE i.balance_amount > 0 AND i.paid_amount <= 0 AND i.due_date >= CURRENT_DATE)::INT,
        COUNT(*) FILTER (WHERE i.balance_amount > 0 AND i.due_date < CURRENT_DATE)::INT
    INTO
        v_total_billed, v_total_paid, v_balance, v_overdue_amt,
        v_total_concessions, v_total_penalties,
        v_invoices_count, v_paid_count, v_partial_count, v_pending_count, v_overdue_count
    FROM public.student_fee_invoices i
    WHERE i.student_id = p_student_id AND i.school_id = p_school_id
      AND COALESCE(i.status, '') <> 'Cancelled'
      AND (NOT v_use_year OR i.academic_year = v_filter_year);

    IF NOT v_use_year THEN
        v_total_paid := v_global_paid;
        v_balance := GREATEST(0.0, v_global_billed - v_global_paid);
    END IF;

    IF v_total_billed > 0 THEN
        v_collection_rate := LEAST(100.0, ROUND((v_total_paid / v_total_billed) * 100.0, 1));
    END IF;

    SELECT COALESCE(SUM(r.amount), 0.0)
    INTO v_total_refunded
    FROM public.student_fee_refunds r
    WHERE r.student_id = p_student_id AND r.school_id = p_school_id
      AND UPPER(COALESCE(r.status, 'PROCESSED')) IN ('PROCESSED', 'APPROVED', 'COMPLETED', 'SUCCESS');

    SELECT
        COUNT(*)::INT,
        COUNT(*) FILTER (WHERE UPPER(COALESCE(status, '')) IN ('WAITING_CONFIRMATION', 'PENDING_MANUAL_VERIFICATION'))::INT
    INTO v_payments_count, v_waiting_verif_count
    FROM public.student_fee_payments
    WHERE student_id = p_student_id AND school_id = p_school_id;

    IF v_total_billed = 0.0 AND v_total_paid = 0.0 THEN
        v_overall_status := 'Unbilled';
    ELSIF v_advance > 0 AND v_balance <= 0 THEN
        v_overall_status := 'Overpaid';
    ELSIF v_balance <= 0.0 AND v_total_billed > 0 THEN
        v_overall_status := 'Paid';
    ELSIF v_overdue_count > 0 THEN
        v_overall_status := 'Overdue';
    ELSIF v_total_paid > 0 THEN
        v_overall_status := 'Partial';
    ELSE
        v_overall_status := 'Pending';
    END IF;

    -- Academic years & fee types lists
    SELECT COALESCE(jsonb_agg(yr ORDER BY yr DESC), '[]'::jsonb)
    INTO v_academic_years
    FROM (
        SELECT DISTINCT academic_year AS yr
        FROM public.student_fee_invoices
        WHERE student_id = p_student_id AND school_id = p_school_id AND academic_year IS NOT NULL AND academic_year <> ''
        UNION SELECT '2026 - 2027'
        UNION SELECT '2025 - 2026'
    ) yrs;

    SELECT COALESCE(jsonb_agg(ft ORDER BY ft), '[]'::jsonb)
    INTO v_fee_types
    FROM (
        SELECT DISTINCT COALESCE(NULLIF(TRIM(fee_type), ''), 'Tuition Fee') AS ft
        FROM public.student_fee_invoices
        WHERE student_id = p_student_id AND school_id = p_school_id
    ) fts;

    -- Category breakdown
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'fee_type', grp.fee_type,
                'count', grp.cnt,
                'total_billed', grp.billed,
                'paid_amount', grp.paid,
                'balance_amount', grp.bal
            ) ORDER BY grp.bal DESC, grp.billed DESC
        ), '[]'::jsonb
    )
    INTO v_category_breakdown
    FROM (
        SELECT
            COALESCE(NULLIF(TRIM(i.fee_type), ''), 'Tuition Fee') AS fee_type,
            COUNT(*)::INT AS cnt,
            COALESCE(SUM(i.total_billed), 0.0) AS billed,
            COALESCE(SUM(i.paid_amount), 0.0) AS paid,
            COALESCE(SUM(i.balance_amount), 0.0) AS bal
        FROM public.student_fee_invoices i
        WHERE i.student_id = p_student_id AND i.school_id = p_school_id
          AND COALESCE(i.status, '') <> 'Cancelled'
          AND (NOT v_use_year OR i.academic_year = v_filter_year)
        GROUP BY COALESCE(NULLIF(TRIM(i.fee_type), ''), 'Tuition Fee')
    ) grp;

    -- Filtered Invoices
    WITH enriched_inv AS (
        SELECT
            i.*,
            fs.fee_name AS structure_fee_name,
            CASE
                WHEN i.balance_amount <= 0 AND i.paid_amount > i.total_billed AND i.total_billed > 0 THEN 'Overpaid'
                WHEN i.balance_amount <= 0 AND i.total_billed > 0 THEN 'Paid'
                WHEN i.balance_amount > 0 AND i.due_date < CURRENT_DATE THEN 'Overdue'
                WHEN i.balance_amount > 0 AND i.paid_amount > 0 THEN 'Partial'
                ELSE COALESCE(NULLIF(TRIM(i.status), ''), 'Pending')
            END AS effective_status,
            lp.receipt_number AS latest_receipt_number,
            lp.payment_method AS latest_payment_method,
            lp.transaction_reference AS latest_transaction_reference,
            lp.payment_date AS latest_payment_date,
            lp.status AS latest_payment_status
        FROM public.student_fee_invoices i
        LEFT JOIN public.student_fee_structures fs ON fs.id = i.fee_structure_id
        LEFT JOIN LATERAL (
            SELECT pay.receipt_number, pay.payment_method, pay.transaction_reference, pay.payment_date, pay.status
            FROM public.student_fee_payments pay
            WHERE pay.invoice_id = i.id AND pay.school_id = p_school_id
            ORDER BY (UPPER(COALESCE(pay.status, '')) IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS')) DESC, pay.created_at DESC
            LIMIT 1
        ) lp ON TRUE
        WHERE i.student_id = p_student_id
          AND i.school_id = p_school_id
          AND COALESCE(i.status, '') <> 'Cancelled'
          AND (NOT v_use_year OR i.academic_year = v_filter_year)
    )
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', inv.id,
                'invoice_number', inv.invoice_number,
                'title', inv.title,
                'fee_type', COALESCE(inv.fee_type, 'Tuition Fee'),
                'fee_plan', COALESCE(inv.fee_plan, 'Monthly'),
                'academic_year', COALESCE(inv.academic_year, '2026 - 2027'),
                'billing_date', inv.billing_date,
                'due_date', inv.due_date,
                'subtotal', inv.subtotal,
                'concession_amount', COALESCE(inv.concession_amount, 0.0),
                'penalty_amount', COALESCE(inv.penalty_amount, 0.0),
                'total_billed', inv.total_billed,
                'paid_amount', inv.paid_amount,
                'balance_amount', inv.balance_amount,
                'status', inv.status,
                'effective_status', inv.effective_status,
                'notes', inv.notes,
                'payment_token', inv.payment_token,
                'fee_structure_id', inv.fee_structure_id,
                'structure_fee_name', inv.structure_fee_name,
                'latest_payment', CASE WHEN inv.latest_receipt_number IS NOT NULL THEN jsonb_build_object(
                    'receipt_number', inv.latest_receipt_number,
                    'payment_method', inv.latest_payment_method,
                    'transaction_reference', inv.latest_transaction_reference,
                    'payment_date', inv.latest_payment_date,
                    'status', inv.latest_payment_status
                ) ELSE NULL END,
                'created_at', inv.created_at
            )
            ORDER BY
                CASE WHEN inv.balance_amount > 0 AND inv.due_date < CURRENT_DATE THEN 0
                     WHEN inv.balance_amount > 0 THEN 1
                     ELSE 2 END ASC,
                inv.due_date ASC NULLS LAST,
                inv.created_at DESC
        ), '[]'::jsonb
    )
    INTO v_invoices
    FROM enriched_inv inv
    WHERE (
        v_clean_status IN ('', 'ALL', 'ALL STATUS', 'ALL INVOICES')
        OR (v_clean_status = 'RECEIPTS' AND LOWER(inv.effective_status) IN ('paid', 'overpaid'))
        OR (v_clean_status = 'DUE' AND inv.balance_amount > 0)
        OR LOWER(inv.effective_status) = LOWER(v_clean_status)
        OR LOWER(COALESCE(inv.status, '')) = LOWER(v_clean_status)
    )
    AND (
        v_clean_type IN ('', 'ALL', 'All Types', 'All')
        OR LOWER(COALESCE(inv.fee_type, '')) = LOWER(v_clean_type)
    )
    AND (
        v_clean_search = ''
        OR COALESCE(inv.invoice_number, '') ILIKE '%' || v_clean_search || '%'
        OR COALESCE(inv.title, '') ILIKE '%' || v_clean_search || '%'
        OR COALESCE(inv.fee_type, '') ILIKE '%' || v_clean_search || '%'
        OR COALESCE(inv.notes, '') ILIKE '%' || v_clean_search || '%'
        OR COALESCE(inv.latest_receipt_number, '') ILIKE '%' || v_clean_search || '%'
        OR COALESCE(inv.latest_transaction_reference, '') ILIKE '%' || v_clean_search || '%'
    )
    AND (p_from_date IS NULL OR inv.due_date >= p_from_date)
    AND (p_to_date IS NULL OR inv.due_date <= p_to_date);

    -- Quick Open/Pending Invoices (always unfiltered by status pill so Pay Now works anywhere)
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', i.id,
                'invoice_number', i.invoice_number,
                'title', i.title,
                'fee_type', COALESCE(i.fee_type, 'Tuition Fee'),
                'academic_year', COALESCE(i.academic_year, '2026 - 2027'),
                'due_date', i.due_date,
                'total_billed', i.total_billed,
                'paid_amount', i.paid_amount,
                'balance_amount', i.balance_amount,
                'status', CASE WHEN i.due_date < CURRENT_DATE THEN 'Overdue' ELSE i.status END,
                'payment_token', i.payment_token
            ) ORDER BY i.due_date ASC, i.created_at ASC
        ), '[]'::jsonb
    )
    INTO v_pending_invoices
    FROM public.student_fee_invoices i
    WHERE i.student_id = p_student_id AND i.school_id = p_school_id
      AND COALESCE(i.status, '') <> 'Cancelled'
      AND i.balance_amount > 0;

    -- All Payment Receipts
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', pay.id,
                'invoice_id', pay.invoice_id,
                'invoice_number', inv.invoice_number,
                'invoice_title', inv.title,
                'fee_type', COALESCE(inv.fee_type, 'Fee Payment'),
                'academic_year', inv.academic_year,
                'receipt_number', pay.receipt_number,
                'amount_paid', pay.amount_paid,
                'payment_method', pay.payment_method,
                'transaction_reference', pay.transaction_reference,
                'payment_date', COALESCE(pay.payment_date, pay.created_at),
                'status', pay.status,
                'status_remarks', pay.status_remarks,
                'remarks', pay.remarks,
                'recorded_by_name', COALESCE(rec.full_name, 'System'),
                'created_at', pay.created_at
            ) ORDER BY COALESCE(pay.payment_date, pay.created_at) DESC, pay.created_at DESC
        ), '[]'::jsonb
    )
    INTO v_payments
    FROM public.student_fee_payments pay
    LEFT JOIN public.student_fee_invoices inv ON inv.id = pay.invoice_id
    LEFT JOIN public.profiles rec ON rec.id = pay.recorded_by
    WHERE pay.student_id = p_student_id AND pay.school_id = p_school_id;

    -- Concessions
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', c.id,
                'invoice_id', c.invoice_id,
                'concession_type', c.concession_type,
                'amount', c.amount,
                'reason', c.reason,
                'created_at', c.created_at
            ) ORDER BY c.created_at DESC
        ), '[]'::jsonb
    )
    INTO v_concessions
    FROM public.student_fee_concessions c
    WHERE c.student_id = p_student_id AND c.school_id = p_school_id;

    -- Penalties
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', pen.id,
                'invoice_id', pen.invoice_id,
                'penalty_type', pen.penalty_type,
                'amount', pen.amount,
                'reason', pen.reason,
                'created_at', pen.created_at
            ) ORDER BY pen.created_at DESC
        ), '[]'::jsonb
    )
    INTO v_penalties
    FROM public.student_fee_penalties pen
    WHERE pen.student_id = p_student_id AND pen.school_id = p_school_id;

    -- Refunds
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', r.id,
                'refund_number', r.refund_number,
                'amount', r.amount,
                'refund_mode', r.refund_mode,
                'reference_number', r.reference_number,
                'reason', r.reason,
                'refunded_by_name', r.refunded_by_name,
                'status', r.status,
                'created_at', r.created_at
            ) ORDER BY r.created_at DESC
        ), '[]'::jsonb
    )
    INTO v_refunds
    FROM public.student_fee_refunds r
    WHERE r.student_id = p_student_id AND r.school_id = p_school_id;

    -- Recent Audit Logs
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', a.id,
                'entity_type', a.entity_type,
                'action', a.action,
                'description', a.description,
                'old_status', a.old_status,
                'new_status', a.new_status,
                'amount', a.amount,
                'performed_by_name', COALESCE(NULLIF(p.full_name, ''), a.performed_by_name, 'System'),
                'performed_by_role', COALESCE(NULLIF(p.role, ''), a.performed_by_role, 'Staff'),
                'created_at', a.created_at
            ) ORDER BY a.created_at DESC
        ), '[]'::jsonb
    )
    INTO v_audit_logs
    FROM (
        SELECT *
        FROM public.student_fee_audit_logs
        WHERE student_id = p_student_id AND school_id = p_school_id
        ORDER BY created_at DESC
        LIMIT 60
    ) a
    LEFT JOIN public.profiles p ON p.id = a.performed_by_id;

    -- Assigned Class/Section Fee Structure
    BEGIN
        v_fee_structure := COALESCE(public.fn_get_student_applicable_fee_structure(p_school_id, p_student_id), '{}'::jsonb);
    EXCEPTION WHEN OTHERS THEN
        v_fee_structure := '{}'::jsonb;
    END;

    RETURN jsonb_build_object(
        'success', true,
        'student', jsonb_build_object(
            'id', v_student_row.id,
            'full_name', COALESCE(v_student_row.full_name, 'Student'),
            'email', COALESCE(v_student_row.email, ''),
            'phone', COALESCE(v_student_row.phone, ''),
            'class_name', v_class_name,
            'section_name', v_section_name,
            'roll_number', COALESCE(v_student_row.roll_number::TEXT, '-'),
            'admission_number', COALESCE(v_student_row.admission_number, ''),
            'avatar_url', v_student_row.avatar_url,
            'school_name', v_school_name,
            'status', v_overall_status
        ),
        'summary', jsonb_build_object(
            'academic_year', CASE WHEN v_use_year THEN v_filter_year ELSE 'All Years' END,
            'total_billed', v_total_billed,
            'total_paid', v_total_paid,
            'total_outstanding', v_balance,
            'balance_amount', v_balance,
            'overdue_amount', v_overdue_amt,
            'advance_amount', v_advance,
            'total_concessions', v_total_concessions,
            'total_penalties', v_total_penalties,
            'total_refunded', v_total_refunded,
            'collection_rate', v_collection_rate,
            'invoices_count', v_invoices_count,
            'paid_count', v_paid_count,
            'partial_count', v_partial_count,
            'pending_count', v_pending_count,
            'overdue_count', v_overdue_count,
            'payments_count', v_payments_count,
            'waiting_verification_count', v_waiting_verif_count
        ),
        'academic_years', v_academic_years,
        'fee_types', v_fee_types,
        'payment_settings', v_settings,
        'category_breakdown', v_category_breakdown,
        'applicable_fee_structure', v_fee_structure,
        'invoices', v_invoices,
        'pending_invoices', v_pending_invoices,
        'payments', v_payments,
        'concessions', v_concessions,
        'penalties', v_penalties,
        'refunds', v_refunds,
        'audit_logs', v_audit_logs
    );
END;
$$;


-- 3. Student Self-Pay Stored Procedure (Single / Multi-Invoice + Instant or UTR Review)
CREATE OR REPLACE FUNCTION public.fn_student_self_pay_fees(
    p_school_id UUID,
    p_student_id UUID,
    p_invoice_ids UUID[] DEFAULT NULL,
    p_amount NUMERIC(12,2) DEFAULT 0.0,
    p_payment_method TEXT DEFAULT 'UPI',
    p_transaction_reference TEXT DEFAULT NULL,
    p_remarks TEXT DEFAULT NULL,
    p_submit_for_verification BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_allow_self_pay BOOLEAN := TRUE;
    v_allow_partial BOOLEAN := TRUE;
    v_student_name TEXT := 'Student';
    v_student_email TEXT := '';
    v_remaining NUMERIC(12,2) := ROUND(COALESCE(p_amount, 0.0), 2);
    v_total_due NUMERIC(12,2) := 0.0;
    v_inv RECORD;
    v_alloc NUMERIC(12,2);
    v_new_paid NUMERIC(12,2);
    v_new_bal NUMERIC(12,2);
    v_new_status TEXT;
    v_pay_status TEXT := CASE WHEN p_submit_for_verification THEN 'PENDING_MANUAL_VERIFICATION' ELSE 'SUCCESS' END;
    v_rec_num TEXT;
    v_first_rec TEXT;
    v_pay_id UUID;
    v_tx_ref TEXT;
    v_method_label TEXT := COALESCE(NULLIF(TRIM(p_payment_method), ''), 'UPI');
    v_receipts JSONB := '[]'::jsonb;
    v_inv_ids_paid UUID[] := ARRAY[]::UUID[];
    v_target_count INT := 0;
BEGIN
    SELECT COALESCE(ips.allow_student_self_pay, TRUE),
           COALESCE(ips.allow_partial_payments, TRUE)
    INTO v_allow_self_pay, v_allow_partial
    FROM (SELECT 1) d
    LEFT JOIN public.institution_payment_settings ips ON ips.school_id = p_school_id;

    IF NOT v_allow_self_pay THEN
        RETURN jsonb_build_object('success', false, 'message', 'Online self-payment is currently disabled by your institution');
    END IF;

    IF v_remaining <= 0 THEN
        RETURN jsonb_build_object('success', false, 'message', 'Payment amount must be greater than zero');
    END IF;

    SELECT full_name, COALESCE(email, '')
    INTO v_student_name, v_student_email
    FROM public.profiles
    WHERE id = p_student_id AND school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'message', 'Student profile not found');
    END IF;

    v_tx_ref := COALESCE(
        NULLIF(TRIM(p_transaction_reference), ''),
        'STU-' || TO_CHAR(NOW(), 'YYYYMMDDHH24MISS') || '-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 4))
    );

    -- Validate target invoices count & balance
    IF p_invoice_ids IS NOT NULL AND CARDINALITY(p_invoice_ids) > 0 THEN
        SELECT COUNT(*)::INT, COALESCE(SUM(balance_amount), 0.0)
        INTO v_target_count, v_total_due
        FROM public.student_fee_invoices
        WHERE school_id = p_school_id
          AND student_id = p_student_id
          AND id = ANY(p_invoice_ids)
          AND COALESCE(status, '') <> 'Cancelled'
          AND balance_amount > 0;
    ELSE
        SELECT COUNT(*)::INT, COALESCE(SUM(balance_amount), 0.0)
        INTO v_target_count, v_total_due
        FROM public.student_fee_invoices
        WHERE school_id = p_school_id
          AND student_id = p_student_id
          AND COALESCE(status, '') <> 'Cancelled'
          AND balance_amount > 0;
    END IF;

    IF v_target_count = 0 OR v_total_due <= 0 THEN
        RETURN jsonb_build_object('success', false, 'message', 'No pending invoice dues found to pay');
    END IF;

    IF NOT v_allow_partial AND v_remaining < v_total_due THEN
        RETURN jsonb_build_object('success', false, 'message', 'Partial payments are disabled. Please pay the full due amount of ₹' || TO_CHAR(v_total_due, 'FM99,99,990.00'));
    END IF;

    IF v_remaining > v_total_due THEN
        RETURN jsonb_build_object('success', false, 'message', 'Payment amount cannot exceed total balance due of ₹' || TO_CHAR(v_total_due, 'FM99,99,990.00'));
    END IF;

    -- Allocate FIFO across selected/open invoices
    FOR v_inv IN
        SELECT *
        FROM public.student_fee_invoices
        WHERE school_id = p_school_id
          AND student_id = p_student_id
          AND COALESCE(status, '') <> 'Cancelled'
          AND balance_amount > 0
          AND (p_invoice_ids IS NULL OR CARDINALITY(p_invoice_ids) = 0 OR id = ANY(p_invoice_ids))
        ORDER BY due_date ASC NULLS LAST, created_at ASC
        FOR UPDATE
    LOOP
        EXIT WHEN v_remaining <= 0;

        v_alloc := LEAST(v_inv.balance_amount, v_remaining);
        v_remaining := ROUND(v_remaining - v_alloc, 2);
        v_rec_num := public.fn_next_student_fee_receipt_number(p_school_id);
        IF v_first_rec IS NULL THEN
            v_first_rec := v_rec_num;
        END IF;

        INSERT INTO public.student_fee_payments (
            school_id, student_id, invoice_id, receipt_number, amount_paid,
            payment_method, transaction_reference, payment_date, status, status_remarks,
            remarks, recorded_by, created_at, updated_at
        ) VALUES (
            p_school_id, p_student_id, v_inv.id, v_rec_num, v_alloc,
            v_method_label, v_tx_ref, NOW(), v_pay_status,
            CASE WHEN p_submit_for_verification
                 THEN 'Student submitted payment reference (' || v_tx_ref || ') — awaiting finance verification'
                 ELSE 'Paid online by student via Student Portal (' || v_method_label || ')' END,
            COALESCE(NULLIF(TRIM(p_remarks), ''), 'Student Portal Self-Payment for ' || v_inv.invoice_number),
            p_student_id, NOW(), NOW()
        ) RETURNING id INTO v_pay_id;

        IF NOT p_submit_for_verification THEN
            v_new_paid := ROUND(v_inv.paid_amount + v_alloc, 2);
            v_new_bal := GREATEST(0.0, ROUND(v_inv.total_billed - v_new_paid, 2));
            v_new_status := CASE
                WHEN v_new_paid > v_inv.total_billed AND v_inv.total_billed > 0 THEN 'Overpaid'
                WHEN v_new_bal <= 0.0 AND v_inv.total_billed > 0 THEN 'Paid'
                ELSE 'Partial'
            END;

            UPDATE public.student_fee_invoices
            SET paid_amount = v_new_paid,
                balance_amount = v_new_bal,
                status = v_new_status,
                updated_at = NOW()
            WHERE id = v_inv.id AND school_id = p_school_id;
        ELSE
            v_new_paid := v_inv.paid_amount;
            v_new_bal := v_inv.balance_amount;
            v_new_status := v_inv.status;
        END IF;

        INSERT INTO public.student_fee_audit_logs (
            school_id, student_id, entity_type, entity_id, action,
            description, old_status, new_status, amount,
            performed_by_id, performed_by_name, performed_by_email, performed_by_role, created_at
        ) VALUES (
            p_school_id, p_student_id, 'PAYMENT', v_pay_id,
            CASE WHEN p_submit_for_verification THEN 'STUDENT_UTR_SUBMITTED' ELSE 'PAYMENT_COLLECTED' END,
            CASE WHEN p_submit_for_verification
                 THEN 'Student submitted payment proof ' || v_rec_num || ' (' || v_method_label || ', Ref: ' || v_tx_ref || ') for ₹' || TO_CHAR(v_alloc, 'FM99,99,990.00')
                 ELSE 'Student paid ' || v_rec_num || ' (' || v_method_label || ', Ref: ' || v_tx_ref || ') of ₹' || TO_CHAR(v_alloc, 'FM99,99,990.00') || ' for ' || v_inv.invoice_number END,
            v_inv.status, v_pay_status, v_alloc,
            p_student_id, v_student_name, v_student_email, 'student', NOW()
        );

        -- Queue confirmation notification safely
        IF NOT p_submit_for_verification THEN
            BEGIN
                PERFORM public.fn_mq_enqueue_fee_notification(
                    p_school_id, p_student_id, v_inv.id, p_student_id,
                    ARRAY['EMAIL'], 'PAYMENT_RECEIPT',
                    'Official payment receipt ' || v_rec_num || ' for ₹' || TO_CHAR(v_alloc, 'FM99,99,990.00') || ' received.',
                    NULL, NULL
                );
            EXCEPTION WHEN OTHERS THEN
                NULL;
            END;
        END IF;

        v_inv_ids_paid := array_append(v_inv_ids_paid, v_inv.id);
        v_receipts := v_receipts || jsonb_build_array(jsonb_build_object(
            'id', v_pay_id,
            'receipt_number', v_rec_num,
            'invoice_id', v_inv.id,
            'invoice_number', v_inv.invoice_number,
            'invoice_title', v_inv.title,
            'amount_paid', v_alloc,
            'new_invoice_status', v_new_status,
            'new_balance', v_new_bal,
            'status', v_pay_status
        ));
    END LOOP;

    RETURN jsonb_build_object(
        'success', true,
        'message', CASE WHEN p_submit_for_verification
                        THEN 'Payment reference submitted for finance verification. Receipt #' || COALESCE(v_first_rec, '') || ' queued.'
                        ELSE 'Payment of ₹' || TO_CHAR(p_amount, 'FM99,99,990.00') || ' processed successfully! Receipt #' || COALESCE(v_first_rec, '') END,
        'status', v_pay_status,
        'total_paid', ROUND(p_amount, 2),
        'transaction_id', v_tx_ref,
        'transaction_reference', v_tx_ref,
        'receipt_number', COALESCE(v_first_rec, ''),
        'receipts', v_receipts,
        'invoice_ids', to_jsonb(v_inv_ids_paid)
    );
END;
$$;


-- 4. Stored Procedure: Submit UTR against Payment Intent (syncs payment_intents + student_fee_payments + manual reviews)
CREATE OR REPLACE FUNCTION public.fn_student_submit_utr_payment(
    p_school_id UUID,
    p_intent_id UUID,
    p_utr_number TEXT,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_utr TEXT := TRIM(COALESCE(p_utr_number, ''));
    v_intent RECORD;
    v_match_event RECORD;
    v_pay_id UUID;
    v_actor_name TEXT := 'Student';
    v_actor_email TEXT := '';
    v_actor_role TEXT := 'student';
    v_rec_num TEXT;
BEGIN
    IF LENGTH(v_utr) < 6 THEN
        RETURN jsonb_build_object('success', false, 'message', 'Please enter a valid transaction reference / UTR number (minimum 6 characters)');
    END IF;

    SELECT * INTO v_intent
    FROM public.payment_intents
    WHERE id = p_intent_id AND school_id = p_school_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'message', 'Payment intent not found');
    END IF;

    UPDATE public.payment_intents
    SET utr_number = v_utr, updated_at = NOW()
    WHERE id = p_intent_id AND school_id = p_school_id;

    -- Check for matching bridge notification event first
    SELECT id, event_uuid, amount_paise, source_app, sender_name, masked_sender_identifier, notification_timestamp
    INTO v_match_event
    FROM public.payment_notification_events
    WHERE school_id = p_school_id
      AND candidate_match_status <> 'MATCHED_CANDIDATE'
      AND (
          transaction_reference = v_utr
          OR transaction_reference ILIKE '%' || v_utr || '%'
          OR v_utr ILIKE '%' || transaction_reference || '%'
      )
    ORDER BY notification_timestamp DESC
    LIMIT 1;

    IF FOUND THEN
        RETURN jsonb_build_object(
            'success', true,
            'has_matching_event', true,
            'event', jsonb_build_object(
                'id', v_match_event.id,
                'amount_paise', v_match_event.amount_paise,
                'source_app', COALESCE(v_match_event.source_app, 'UPI'),
                'masked_sender_identifier', v_match_event.masked_sender_identifier,
                'notification_timestamp', v_match_event.notification_timestamp
            )
        );
    END IF;

    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(full_name, 'User'), COALESCE(email, ''), COALESCE(role, 'student')
        INTO v_actor_name, v_actor_email, v_actor_role
        FROM public.profiles
        WHERE id = p_actor_id;
    END IF;

    UPDATE public.payment_intents
    SET status = 'PENDING_MANUAL_VERIFICATION', updated_at = NOW()
    WHERE id = p_intent_id AND school_id = p_school_id;

    -- Update linked student_fee_payments row so Admin Payments Registry & Drawer immediately see the UTR!
    UPDATE public.student_fee_payments
    SET status = 'PENDING_MANUAL_VERIFICATION',
        transaction_reference = v_utr,
        status_remarks = 'UTR ' || v_utr || ' submitted (Ref: ' || v_intent.intent_reference || ') — pending finance verification',
        updated_at = NOW()
    WHERE school_id = p_school_id
      AND student_id = v_intent.student_id
      AND (transaction_reference = v_intent.intent_reference OR transaction_reference = v_utr)
    RETURNING id, receipt_number INTO v_pay_id, v_rec_num;

    IF v_pay_id IS NULL THEN
        v_rec_num := public.fn_next_student_fee_receipt_number(p_school_id);
        INSERT INTO public.student_fee_payments (
            school_id, student_id, invoice_id, receipt_number, amount_paid,
            payment_method, transaction_reference, payment_date, status, status_remarks,
            remarks, recorded_by, created_at, updated_at
        ) VALUES (
            p_school_id, v_intent.student_id, v_intent.invoice_id, v_rec_num,
            ROUND(v_intent.total_amount_paise / 100.0, 2),
            'UPI', v_utr, NOW(), 'PENDING_MANUAL_VERIFICATION',
            'UTR ' || v_utr || ' submitted for intent ' || v_intent.intent_reference,
            'Submitted UTR awaiting manual verification', COALESCE(p_actor_id, v_intent.student_id), NOW(), NOW()
        ) RETURNING id INTO v_pay_id;
    END IF;

    INSERT INTO public.payment_manual_reviews (
        school_id, intent_id, review_reason, status, possible_matches
    ) VALUES (
        p_school_id, p_intent_id,
        'UTR ' || v_utr || ' submitted for manual verification',
        'PENDING',
        jsonb_build_object('intent_id', p_intent_id, 'payment_id', v_pay_id, 'utr', v_utr, 'receipt_number', v_rec_num)
    );

    INSERT INTO public.student_fee_audit_logs (
        school_id, student_id, entity_type, entity_id, action,
        description, old_status, new_status, amount,
        performed_by_id, performed_by_name, performed_by_email, performed_by_role, created_at
    ) VALUES (
        p_school_id, v_intent.student_id, 'PAYMENT', v_pay_id, 'UTR_SUBMITTED',
        'Submitted UTR reference ' || v_utr || ' for QR Ref ' || v_intent.intent_reference || ' (₹' || TO_CHAR(v_intent.total_amount_paise / 100.0, 'FM99,99,990.00') || ')',
        'WAITING_CONFIRMATION', 'PENDING_MANUAL_VERIFICATION', ROUND(v_intent.total_amount_paise / 100.0, 2),
        p_actor_id, v_actor_name, v_actor_email, v_actor_role, NOW()
    );

    RETURN jsonb_build_object(
        'success', true,
        'has_matching_event', false,
        'auto_verified', false,
        'payment_id', v_pay_id,
        'receipt_number', v_rec_num,
        'message', 'UTR reference submitted successfully. Our finance department will verify and update your balance. If amount was debited, your funds are safe; duplicate deductions are refunded to source within 7 business days.'
    );
END;
$$;


-- 5. Stored Procedure: Admin Payment Verification / Status Update
CREATE OR REPLACE FUNCTION public.fn_update_student_payment_verification_status(
    p_school_id UUID,
    p_payment_id UUID,
    p_new_status TEXT,
    p_remarks TEXT DEFAULT NULL,
    p_user_id UUID DEFAULT NULL,
    p_user_name TEXT DEFAULT 'Finance Officer',
    p_user_email TEXT DEFAULT '',
    p_user_role TEXT DEFAULT 'Finance Officer'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_pay RECORD;
    v_inv RECORD;
    v_old_status TEXT;
    v_norm_status TEXT := UPPER(TRIM(COALESCE(p_new_status, '')));
    v_amt NUMERIC(12,2);
    v_new_paid NUMERIC(12,2);
    v_new_bal NUMERIC(12,2);
    v_inv_status TEXT;
    v_desc TEXT;
BEGIN
    SELECT * INTO v_pay
    FROM public.student_fee_payments
    WHERE id = p_payment_id AND school_id = p_school_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'message', 'Payment record not found');
    END IF;

    v_old_status := UPPER(TRIM(COALESCE(v_pay.status, 'SUCCESS')));
    IF v_norm_status IN ('COMPLETED', 'SUCCESS', 'PAID', 'VERIFIED', 'APPROVE', 'APPROVED') THEN
        v_norm_status := 'SUCCESS';
    ELSIF v_norm_status IN ('WAITING', 'WAITING_CONFIRMATION', 'WAITING CONFIRMATION') THEN
        v_norm_status := 'WAITING_CONFIRMATION';
    ELSIF v_norm_status IN ('PENDING_MANUAL_VERIFICATION', 'PENDING_VERIFICATION') THEN
        v_norm_status := 'PENDING_MANUAL_VERIFICATION';
    ELSIF v_norm_status IN ('FAILED', 'FAIL', 'REJECTED', 'REJECT') THEN
        v_norm_status := 'FAILED';
    ELSIF v_norm_status IN ('REFUNDED', 'REFUND') THEN
        v_norm_status := 'REFUNDED';
    ELSE
        RETURN jsonb_build_object('success', false, 'message', 'Unsupported status: ' || p_new_status);
    END IF;

    v_amt := COALESCE(v_pay.amount_paid, 0.0);

    IF v_old_status <> v_norm_status THEN
        -- Transitioning FROM settled success state to non-settled state
        IF v_old_status IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS')
           AND v_norm_status NOT IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS')
           AND v_pay.invoice_id IS NOT NULL THEN
            SELECT * INTO v_inv
            FROM public.student_fee_invoices
            WHERE id = v_pay.invoice_id AND school_id = p_school_id
            FOR UPDATE;

            IF FOUND THEN
                v_new_paid := GREATEST(0.0, ROUND(v_inv.paid_amount - v_amt, 2));
                v_new_bal := GREATEST(0.0, ROUND(v_inv.total_billed - v_new_paid, 2));
                v_inv_status := CASE
                    WHEN v_new_paid > v_inv.total_billed AND v_inv.total_billed > 0 THEN 'Overpaid'
                    WHEN v_new_bal <= 0.0 AND v_inv.total_billed > 0 THEN 'Paid'
                    WHEN v_new_paid > 0 THEN 'Partial'
                    WHEN v_inv.due_date < CURRENT_DATE THEN 'Overdue'
                    ELSE 'Pending'
                END;

                UPDATE public.student_fee_invoices
                SET paid_amount = v_new_paid, balance_amount = v_new_bal, status = v_inv_status, updated_at = NOW()
                WHERE id = v_inv.id AND school_id = p_school_id;
            END IF;

        -- Transitioning FROM unsettled state TO SUCCESS
        ELSIF v_old_status NOT IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS')
              AND v_norm_status = 'SUCCESS'
              AND v_pay.invoice_id IS NOT NULL THEN
            SELECT * INTO v_inv
            FROM public.student_fee_invoices
            WHERE id = v_pay.invoice_id AND school_id = p_school_id
            FOR UPDATE;

            IF FOUND THEN
                v_new_paid := ROUND(v_inv.paid_amount + v_amt, 2);
                v_new_bal := GREATEST(0.0, ROUND(v_inv.total_billed - v_new_paid, 2));
                v_inv_status := CASE
                    WHEN v_new_paid > v_inv.total_billed AND v_inv.total_billed > 0 THEN 'Overpaid'
                    WHEN v_new_bal <= 0.0 AND v_inv.total_billed > 0 THEN 'Paid'
                    ELSE 'Partial'
                END;

                UPDATE public.student_fee_invoices
                SET paid_amount = v_new_paid, balance_amount = v_new_bal, status = v_inv_status, updated_at = NOW()
                WHERE id = v_inv.id AND school_id = p_school_id;
            END IF;
        END IF;

        UPDATE public.student_fee_payments
        SET status = v_norm_status,
            status_remarks = COALESCE(NULLIF(TRIM(p_remarks), ''), status_remarks),
            status_updated_by = p_user_id,
            status_updated_at = NOW(),
            updated_at = NOW()
        WHERE id = p_payment_id AND school_id = p_school_id;

        -- Sync linked payment_intents & manual_reviews if matching transaction reference
        IF v_pay.transaction_reference IS NOT NULL AND v_pay.transaction_reference <> '' THEN
            UPDATE public.payment_intents
            SET status = CASE
                    WHEN v_norm_status = 'SUCCESS' THEN 'PAID'
                    WHEN v_norm_status = 'FAILED' THEN 'FAILED'
                    ELSE status
                END,
                receipt_number = CASE WHEN v_norm_status = 'SUCCESS' THEN v_pay.receipt_number ELSE receipt_number END,
                paid_at = CASE WHEN v_norm_status = 'SUCCESS' THEN NOW() ELSE paid_at END,
                updated_at = NOW()
            WHERE school_id = p_school_id
              AND student_id = v_pay.student_id
              AND (intent_reference = v_pay.transaction_reference OR utr_number = v_pay.transaction_reference);

            UPDATE public.payment_manual_reviews
            SET status = CASE WHEN v_norm_status = 'SUCCESS' THEN 'APPROVED' WHEN v_norm_status = 'FAILED' THEN 'REJECTED' ELSE status END,
                reviewer_notes = COALESCE(NULLIF(TRIM(p_remarks), ''), reviewer_notes),
                reviewed_by = p_user_id,
                reviewed_at = NOW()
            WHERE school_id = p_school_id
              AND (
                  (possible_matches->>'payment_id') = p_payment_id::TEXT
                  OR (possible_matches->>'utr') = v_pay.transaction_reference
              );
        END IF;

        v_desc := 'Payment ' || v_pay.receipt_number || ' status changed from ' || v_old_status || ' to ' || v_norm_status || '.';
        IF NULLIF(TRIM(p_remarks), '') IS NOT NULL THEN
            v_desc := v_desc || ' Remarks: ' || TRIM(p_remarks);
        END IF;

        INSERT INTO public.student_fee_audit_logs (
            school_id, student_id, entity_type, entity_id, action,
            description, old_status, new_status, amount,
            performed_by_id, performed_by_name, performed_by_email, performed_by_role, created_at
        ) VALUES (
            p_school_id, v_pay.student_id, 'PAYMENT', p_payment_id, 'STATUS_UPDATED',
            v_desc, v_old_status, v_norm_status, v_amt,
            p_user_id, p_user_name, p_user_email, p_user_role, NOW()
        );
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'message', 'Payment status successfully updated to ' || v_norm_status,
        'new_status', v_norm_status
    );
END;
$$;


-- 6. Upgrade fn_list_all_student_payments with status/method metadata & filter support
DROP FUNCTION IF EXISTS public.fn_list_all_student_payments(uuid, text, integer, integer, text, text);
CREATE OR REPLACE FUNCTION public.fn_list_all_student_payments(
    p_school_id UUID,
    p_search TEXT DEFAULT NULL,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 15,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_order TEXT DEFAULT 'DESC',
    p_status TEXT DEFAULT NULL,
    p_payment_method TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_clean_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_clean_size INT := GREATEST(1, LEAST(500, COALESCE(p_page_size, 15)));
    v_offset INT := (v_clean_page - 1) * v_clean_size;
    v_total_items INT := 0;
    v_total_pages INT := 1;
    v_pending_verif INT := 0;
    v_payments JSONB := '[]'::jsonb;
BEGIN
    SELECT COUNT(*) FILTER (WHERE UPPER(COALESCE(status, '')) IN ('WAITING_CONFIRMATION', 'PENDING_MANUAL_VERIFICATION'))::INT
    INTO v_pending_verif
    FROM public.student_fee_payments
    WHERE school_id = p_school_id;

    WITH filtered AS (
        SELECT
            pay.id, pay.student_id, pay.invoice_id, pay.receipt_number, pay.amount_paid,
            pay.payment_method, pay.transaction_reference, COALESCE(pay.payment_date, pay.created_at) AS payment_date,
            pay.status, pay.status_remarks, pay.remarks, pay.recorded_by, pay.created_at,
            p.full_name AS student_name, p.roll_number, p.class AS class_name,
            i.invoice_number,
            COALESCE(rec.role, 'staff') AS recorded_by_role
        FROM public.student_fee_payments pay
        JOIN public.profiles p ON pay.student_id = p.id
        LEFT JOIN public.student_fee_invoices i ON pay.invoice_id = i.id
        LEFT JOIN public.profiles rec ON rec.id = pay.recorded_by
        WHERE pay.school_id = p_school_id
          AND (p_search IS NULL OR p_search = '' OR (
              pay.receipt_number ILIKE '%' || p_search || '%' OR
              p.full_name ILIKE '%' || p_search || '%' OR
              COALESCE(pay.transaction_reference, '') ILIKE '%' || p_search || '%' OR
              COALESCE(i.invoice_number, '') ILIKE '%' || p_search || '%'
          ))
          AND (
              p_status IS NULL OR TRIM(p_status) = '' OR UPPER(TRIM(p_status)) IN ('ALL', 'ALL STATUSES')
              OR (UPPER(TRIM(p_status)) = 'PENDING_VERIFICATION' AND UPPER(COALESCE(pay.status, '')) IN ('WAITING_CONFIRMATION', 'PENDING_MANUAL_VERIFICATION'))
              OR UPPER(COALESCE(pay.status, '')) = UPPER(TRIM(p_status))
          )
          AND (
              p_payment_method IS NULL OR TRIM(p_payment_method) = '' OR UPPER(TRIM(p_payment_method)) IN ('ALL', 'ALL MODES')
              OR COALESCE(pay.payment_method, '') ILIKE '%' || TRIM(p_payment_method) || '%'
          )
    ),
    counted AS (
        SELECT COUNT(*) AS total_items FROM filtered
    ),
    sorted_page AS (
        SELECT * FROM filtered
        ORDER BY
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'receipt_number' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN LOWER(COALESCE(receipt_number, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'receipt_number' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN LOWER(COALESCE(receipt_number, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'student_name' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN LOWER(COALESCE(student_name, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'student_name' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN LOWER(COALESCE(student_name, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'payment_date' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN payment_date END ASC NULLS LAST,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'payment_date' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN payment_date END DESC NULLS LAST,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'payment_method' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN LOWER(COALESCE(payment_method, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'payment_method' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN LOWER(COALESCE(payment_method, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'amount_paid' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN COALESCE(amount_paid, 0) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'amount_paid' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN COALESCE(amount_paid, 0) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'status' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN LOWER(COALESCE(status, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'status' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN LOWER(COALESCE(status, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'created_at' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN created_at END ASC,
            created_at DESC, id ASC
        LIMIT v_clean_size OFFSET v_offset
    )
    SELECT
        (SELECT total_items FROM counted),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'id', sp.id,
                    'student_id', sp.student_id,
                    'invoice_id', sp.invoice_id,
                    'receipt_number', sp.receipt_number,
                    'amount_paid', sp.amount_paid,
                    'payment_method', sp.payment_method,
                    'transaction_reference', sp.transaction_reference,
                    'payment_date', sp.payment_date,
                    'status', sp.status,
                    'status_remarks', sp.status_remarks,
                    'remarks', sp.remarks,
                    'recorded_by_role', sp.recorded_by_role,
                    'created_at', sp.created_at,
                    'student_name', sp.student_name,
                    'roll_number', sp.roll_number,
                    'class_name', sp.class_name,
                    'invoice_number', sp.invoice_number
                )
            ), '[]'::jsonb
        ) INTO v_total_items, v_payments
    FROM sorted_page sp;

    v_total_items := COALESCE(v_total_items, 0);
    IF v_total_items > 0 THEN
        v_total_pages := CEIL(v_total_items::numeric / v_clean_size);
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'payments', v_payments,
        'pending_verification_count', v_pending_verif,
        'pagination', jsonb_build_object(
            'page', v_clean_page,
            'page_size', v_clean_size,
            'total_items', v_total_items,
            'total_pages', v_total_pages
        )
    );
END;
$$;

COMMIT;
