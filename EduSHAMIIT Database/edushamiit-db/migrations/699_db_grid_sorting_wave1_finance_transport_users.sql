-- Migration 699: DB-Backed Column Sorting (Wave 1)
-- Adds whitelisted dynamic ORDER BY (p_sort_by, p_sort_dir) across:
--   1. Financial Suite (Unified General Ledger & Breakdown)
--   2. Transportation & Fleet (All 16 list stored procedures)
--   3. User Management (fn_perf_get_users_list)
-- Note: Uses explicit DROP FUNCTION on prior overload signatures so zero ambiguous overloads exist.

-- ============================================================================
-- 1. FINANCIAL SUITE SORTING
-- ============================================================================

DROP FUNCTION IF EXISTS public.fn_finance_list_unified_ledger(uuid, text, text, text, text, text, date, date, int, int);

CREATE OR REPLACE FUNCTION public.fn_finance_list_unified_ledger(
    p_school_id uuid,
    p_search text DEFAULT NULL,
    p_entry_type text DEFAULT 'All',
    p_source_module text DEFAULT 'All',
    p_status text DEFAULT 'All',
    p_academic_year text DEFAULT 'All',
    p_from_date date DEFAULT NULL,
    p_to_date date DEFAULT NULL,
    p_limit int DEFAULT 50,
    p_offset int DEFAULT 0,
    p_sort_by text DEFAULT 'txn_date',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_search text := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_dir text := NULLIF(LOWER(TRIM(COALESCE(p_entry_type, ''))), '');
    v_mod text := NULLIF(LOWER(TRIM(COALESCE(p_source_module, ''))), '');
    v_status text := NULLIF(LOWER(TRIM(COALESCE(p_status, ''))), '');
    v_ay text := COALESCE(NULLIF(TRIM(COALESCE(p_academic_year, '')), ''), 'All');
    v_eff_from date := COALESCE(p_from_date, public._fn_finance_ay_start(v_ay));
    v_eff_to date := COALESCE(p_to_date, public._fn_finance_ay_end(v_ay));
    v_sort_by text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'txn_date');
    v_sort_dir text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_total_count int := 0;
    v_total_credit numeric := 0;
    v_total_debit numeric := 0;
    v_rows jsonb;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;

    WITH unified AS (
        SELECT
            sfp.id::text AS id,
            COALESCE(NULLIF(sfp.receipt_number, ''), 'FEE-' || UPPER(SUBSTRING(sfp.id::text, 1, 8))) AS ref_no,
            COALESCE(sfp.payment_date, sfp.created_at) AS txn_ts,
            COALESCE(sfp.payment_date, sfp.created_at)::date AS txn_date,
            'Credit'::text AS direction,
            'Student Fees'::text AS source_module,
            COALESCE(sfi.fee_type, 'Tuition Fee')::text AS category,
            COALESCE(p.full_name, 'Student')::text AS party_name,
            COALESCE(sfi.title, 'Student Fee Receipt')::text AS description,
            sfp.amount_paid AS amount,
            COALESCE(sfp.payment_method, 'Online')::text AS payment_method,
            INITCAP(LOWER(COALESCE(sfp.status, 'Success')))::text AS status,
            false AS is_editable
        FROM public.student_fee_payments sfp
        LEFT JOIN public.profiles p ON p.id = sfp.student_id
        LEFT JOIN public.student_fee_invoices sfi ON sfi.id = sfp.invoice_id
        WHERE sfp.school_id = p_school_id

        UNION ALL
        SELECT
            hp.id::text,
            COALESCE(NULLIF(hp.receipt_number, ''), NULLIF(hp.payment_number, ''), 'HST-' || UPPER(SUBSTRING(hp.id::text, 1, 8))),
            COALESCE(hp.paid_at, hp.created_at),
            COALESCE(hp.paid_at, hp.created_at)::date,
            'Credit', 'Hostel', 'Hostel Fee',
            COALESCE(p.full_name, 'Hostel Resident'),
            COALESCE(hi.billing_period, 'Hostel Fee Payment'),
            hp.amount,
            COALESCE(hp.payment_method, 'Cash'),
            INITCAP(LOWER(COALESCE(hp.status, 'Completed'))),
            false
        FROM public.hostel_payments hp
        LEFT JOIN public.profiles p ON p.id = hp.student_id
        LEFT JOIN public.hostel_invoices hi ON hi.id = hp.invoice_id
        WHERE hp.school_id = p_school_id

        UNION ALL
        SELECT
            sp.id::text,
            COALESCE(NULLIF(sp.payslip_number, ''), 'PAY-' || sp.year::text || LPAD(COALESCE(sp.month, 1)::text, 2, '0')),
            COALESCE(sp.payment_date, make_date(COALESCE(sp.year, 2026), GREATEST(1, LEAST(12, COALESCE(sp.month, 1))), 1)::timestamptz, sp.created_at),
            COALESCE(sp.payment_date::date, make_date(COALESCE(sp.year, 2026), GREATEST(1, LEAST(12, COALESCE(sp.month, 1))), 1)),
            'Debit', 'Staff Payroll',
            COALESCE(NULLIF(p.department, ''), 'Payroll'),
            COALESCE(p.full_name, 'Staff Member'),
            'Salary Payout (' || COALESCE(sp.month_str, sp.year::text || '-' || sp.month::text) || ')',
            sp.net_pay,
            COALESCE(sp.payment_mode, 'Bank Transfer'),
            COALESCE(sp.payment_status, 'Paid'),
            false
        FROM public.staff_salary_payouts sp
        LEFT JOIN public.profiles p ON p.id = sp.staff_id
        WHERE sp.school_id = p_school_id

        UNION ALL
        SELECT
            po.id::text,
            COALESCE(NULLIF(po.po_number, ''), 'PO-' || UPPER(SUBSTRING(po.id::text, 1, 8))),
            COALESCE(po.order_date::timestamptz, po.created_at),
            COALESCE(po.order_date, po.created_at::date),
            'Debit', 'Inventory',
            COALESCE(NULLIF(po.department, ''), 'Procurement'),
            COALESCE(po.supplier_name, 'Supplier'),
            'Purchase Order (' || COALESCE(po.total_items, 0)::text || ' items)',
            po.total_amount,
            COALESCE(po.payment_terms, 'Vendor Invoice'),
            COALESCE(po.status, 'Pending'),
            false
        FROM public.inventory_purchase_orders po
        WHERE po.school_id = p_school_id AND LOWER(COALESCE(po.status, '')) <> 'cancelled'

        UNION ALL
        SELECT
            iso.id::text,
            COALESCE(NULLIF(iso.so_number, ''), 'SO-' || UPPER(SUBSTRING(iso.id::text, 1, 8))),
            COALESCE(iso.order_date::timestamptz, iso.created_at),
            COALESCE(iso.order_date, iso.created_at::date),
            'Credit', 'Inventory', 'Store Sales',
            COALESCE(iso.customer_name, 'Customer'),
            'Sales Order (' || COALESCE(iso.total_items, 0)::text || ' items, Paid ' || ROUND(COALESCE(iso.paid_amount, 0), 0)::text || ')',
            CASE WHEN COALESCE(iso.paid_amount, 0) > 0 THEN iso.paid_amount ELSE iso.total_amount END,
            COALESCE(iso.payment_terms, 'Invoice'),
            CASE WHEN COALESCE(iso.paid_amount, 0) >= COALESCE(iso.total_amount, 0) AND iso.total_amount > 0 THEN 'Paid' ELSE COALESCE(iso.status, 'Pending') END,
            false
        FROM public.inventory_sales_orders iso
        WHERE iso.school_id = p_school_id AND LOWER(COALESCE(iso.status, '')) <> 'cancelled'

        UNION ALL
        SELECT
            vm.id::text,
            'FLT-' || UPPER(SUBSTRING(vm.id::text, 1, 8)),
            COALESCE(vm.service_date::timestamptz, vm.created_at),
            COALESCE(vm.service_date, vm.created_at::date),
            'Debit', 'Fleet & Transport',
            COALESCE(vm.service_type, 'Vehicle Maintenance'),
            COALESCE(vm.vendor_workshop, 'Fleet Workshop'),
            COALESCE(v.vehicle_no || ' — ', '') || COALESCE(vm.description, vm.service_type, 'Vehicle Service'),
            COALESCE(vm.cost, 0),
            'Workshop Invoice',
            COALESCE(vm.status, 'Completed'),
            false
        FROM public.vehicle_maintenance vm
        LEFT JOIN public.vehicles v ON v.id = vm.vehicle_id
        WHERE vm.school_id = p_school_id AND LOWER(COALESCE(vm.status, '')) <> 'cancelled'

        UNION ALL
        SELECT
            vf.id::text,
            COALESCE(NULLIF(vf.receipt_no, ''), 'FUEL-' || UPPER(SUBSTRING(vf.id::text, 1, 8))),
            COALESCE(vf.filled_at::timestamptz, vf.created_at),
            COALESCE(vf.filled_at, vf.created_at::date),
            'Debit', 'Fleet & Transport',
            'Fuel (' || COALESCE(vf.fuel_type, 'Diesel') || ')',
            COALESCE(vf.station_name, 'Fuel Station'),
            COALESCE(v.vehicle_no || ' — ', '') || ROUND(COALESCE(vf.quantity_liters, 0), 1)::text || ' L',
            COALESCE(vf.total_cost, 0),
            'Fuel Card / Cash', 'Completed', false
        FROM public.vehicle_fuel_logs vf
        LEFT JOIN public.vehicles v ON v.id = vf.vehicle_id
        WHERE vf.school_id = p_school_id

        UNION ALL
        SELECT
            ub.id::text,
            COALESCE(NULLIF(ub.bill_number, ''), 'UTL-' || UPPER(SUBSTRING(ub.id::text, 1, 8))),
            COALESCE(ub.billing_period_end::timestamptz, ub.due_date::timestamptz, ub.created_at),
            COALESCE(ub.billing_period_end, ub.due_date, ub.created_at::date),
            'Debit', 'Campus & Utilities', 'Utility Bill',
            COALESCE(ub.provider_name, 'Utility Provider'),
            'Units: ' || COALESCE(ub.units_consumed_kwh::text, '—') || ' kWh',
            COALESCE(ub.amount_inr, 0),
            'Bank / Auto-Debit',
            INITCAP(LOWER(COALESCE(ub.status, 'Pending'))),
            false
        FROM public.campus_utility_bills ub
        WHERE ub.school_id = p_school_id

        UNION ALL
        SELECT
            mr.id::text,
            COALESCE(NULLIF(mr.request_code, ''), 'MNT-' || UPPER(SUBSTRING(mr.id::text, 1, 8))),
            COALESCE(mr.resolved_at, mr.created_at),
            COALESCE(mr.resolved_at, mr.created_at)::date,
            'Debit', 'Campus & Utilities',
            COALESCE(mr.request_type, 'Maintenance'),
            COALESCE(mr.assigned_vendor_name, 'Facilities Team'),
            COALESCE(mr.title, 'Campus Maintenance'),
            COALESCE(mr.actual_cost, mr.estimated_cost, 0),
            'Vendor / Ops', COALESCE(mr.status, 'Pending'), false
        FROM public.maintenance_requests mr
        WHERE mr.school_id = p_school_id AND mr.deleted_at IS NULL AND COALESCE(mr.actual_cost, mr.estimated_cost, 0) > 0

        UNION ALL
        SELECT
            lfp.id::text,
            COALESCE(NULLIF(lfp.receipt_number, ''), 'LIB-' || UPPER(SUBSTRING(lfp.id::text, 1, 8))),
            lfp.created_at,
            lfp.created_at::date,
            'Credit', 'Library', 'Library Fine', 'Library Member',
            COALESCE(lfp.notes, 'Overdue Fine Collection'),
            lfp.amount_paid,
            COALESCE(lfp.payment_method, 'Cash'),
            'Completed', false
        FROM public.library_fine_payments lfp
        WHERE lfp.school_id = p_school_id

        UNION ALL
        SELECT
            e.id::text,
            COALESCE(NULLIF(e.reference_no, ''), 'VCH-' || UPPER(SUBSTRING(e.id::text, 1, 8))),
            e.entry_date::timestamptz,
            e.entry_date,
            CASE WHEN e.entry_type = 'Income' THEN 'Credit' ELSE 'Debit' END,
            'General Voucher', e.category,
            COALESCE(e.vendor_or_party, e.department),
            e.title,
            e.amount + COALESCE(e.tax_amount, 0),
            e.payment_method, e.status, true
        FROM public.finance_manual_entries e
        WHERE e.school_id = p_school_id AND e.status <> 'Cancelled'
    ),
    filtered AS (
        SELECT *
        FROM unified u
        WHERE (v_eff_from IS NULL OR u.txn_date >= v_eff_from)
          AND (v_eff_to IS NULL OR u.txn_date <= v_eff_to)
          AND (v_dir IS NULL OR v_dir = 'all' OR LOWER(u.direction) = v_dir)
          AND (v_mod IS NULL OR v_mod = 'all' OR LOWER(u.source_module) = v_mod)
          AND (v_status IS NULL OR v_status = 'all' OR LOWER(u.status) = v_status)
          AND (
              v_search IS NULL
              OR LOWER(COALESCE(u.ref_no, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(u.party_name, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(u.category, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(u.description, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(u.source_module, '')) LIKE '%' || v_search || '%'
          )
    ),
    stats AS (
        SELECT
            COUNT(*)::int AS cnt,
            COALESCE(SUM(CASE WHEN direction = 'Credit' THEN amount ELSE 0 END), 0) AS cr,
            COALESCE(SUM(CASE WHEN direction = 'Debit' THEN amount ELSE 0 END), 0) AS dr
        FROM filtered
    ),
    paged AS (
        SELECT *
        FROM filtered
        ORDER BY
            CASE WHEN v_sort_dir = 'ASC' AND v_sort_by = 'ref_no' THEN LOWER(COALESCE(ref_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_dir = 'DESC' AND v_sort_by = 'ref_no' THEN LOWER(COALESCE(ref_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_dir = 'ASC' AND v_sort_by = 'direction' THEN LOWER(COALESCE(direction, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_dir = 'DESC' AND v_sort_by = 'direction' THEN LOWER(COALESCE(direction, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_dir = 'ASC' AND v_sort_by = 'source_module' THEN LOWER(COALESCE(source_module, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_dir = 'DESC' AND v_sort_by = 'source_module' THEN LOWER(COALESCE(source_module, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_dir = 'ASC' AND v_sort_by = 'party_name' THEN LOWER(COALESCE(party_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_dir = 'DESC' AND v_sort_by = 'party_name' THEN LOWER(COALESCE(party_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_dir = 'ASC' AND v_sort_by = 'description' THEN LOWER(COALESCE(description, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_dir = 'DESC' AND v_sort_by = 'description' THEN LOWER(COALESCE(description, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_dir = 'ASC' AND v_sort_by = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_dir = 'DESC' AND v_sort_by = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_dir = 'ASC' AND v_sort_by = 'amount' THEN amount END ASC NULLS LAST,
            CASE WHEN v_sort_dir = 'DESC' AND v_sort_by = 'amount' THEN amount END DESC NULLS LAST,
            CASE WHEN v_sort_dir = 'ASC' AND v_sort_by = 'txn_date' THEN txn_date END ASC NULLS LAST,
            CASE WHEN v_sort_dir = 'DESC' AND v_sort_by = 'txn_date' THEN txn_date END DESC NULLS LAST,
            txn_ts DESC
        LIMIT GREATEST(1, LEAST(500, COALESCE(p_limit, 50)))
        OFFSET GREATEST(0, COALESCE(p_offset, 0))
    )
    SELECT s.cnt, ROUND(s.cr, 2), ROUND(s.dr, 2), COALESCE(jsonb_agg(to_jsonb(paged.*)) FILTER (WHERE paged.id IS NOT NULL), '[]'::jsonb)
    INTO v_total_count, v_total_credit, v_total_debit, v_rows
    FROM stats s
    LEFT JOIN paged ON TRUE
    GROUP BY s.cnt, s.cr, s.dr;

    RETURN jsonb_build_object(
        'total_count', COALESCE(v_total_count, 0),
        'total_credit', COALESCE(v_total_credit, 0),
        'total_debit', COALESCE(v_total_debit, 0),
        'net_cashflow', ROUND(COALESCE(v_total_credit, 0) - COALESCE(v_total_debit, 0), 2),
        'rows', COALESCE(v_rows, '[]'::jsonb)
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_finance_get_module_breakdown(uuid, text);

CREATE OR REPLACE FUNCTION public.fn_finance_get_module_breakdown(
    p_school_id uuid,
    p_academic_year text DEFAULT 'All',
    p_dues_sort_by text DEFAULT 'balance',
    p_dues_sort_dir text DEFAULT 'DESC',
    p_vouchers_sort_by text DEFAULT 'entry_date',
    p_vouchers_sort_dir text DEFAULT 'DESC',
    p_payables_sort_by text DEFAULT 'amount',
    p_payables_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_ay text := COALESCE(NULLIF(TRIM(COALESCE(p_academic_year, '')), ''), 'All');
    v_eff_from date := public._fn_finance_ay_start(v_ay);
    v_eff_to date := public._fn_finance_ay_end(v_ay);
    v_d_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_dues_sort_by, ''))), ''), 'balance');
    v_d_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_dues_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_vouchers_sort_by, ''))), ''), 'entry_date');
    v_v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_vouchers_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_p_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_payables_sort_by, ''))), ''), 'amount');
    v_p_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_payables_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_overdue_invoices jsonb;
    v_fee_by_class jsonb;
    v_payroll_by_dept jsonb;
    v_top_vendors jsonb;
    v_pending_payables jsonb;
    v_manual_entries jsonb;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;

    WITH dues AS (
        SELECT
            sfi.id::text AS id, 'Student Fee'::text AS source, sfi.invoice_number,
            COALESCE(p.full_name, 'Student') AS student_name,
            COALESCE(NULLIF(p.class, ''), '—') AS class_name,
            COALESCE(sfi.fee_type, 'Tuition Fee') AS category,
            sfi.due_date,
            GREATEST(0, CURRENT_DATE - COALESCE(sfi.due_date, sfi.billing_date, CURRENT_DATE))::int AS overdue_days,
            sfi.total_billed AS billed, sfi.paid_amount AS paid, sfi.balance_amount AS balance, sfi.status
        FROM public.student_fee_invoices sfi
        LEFT JOIN public.profiles p ON p.id = sfi.student_id
        WHERE sfi.school_id = p_school_id AND COALESCE(sfi.balance_amount, 0) > 0
          AND UPPER(COALESCE(sfi.status, '')) <> 'CANCELLED'
          AND (v_ay = 'All' OR sfi.academic_year = v_ay)

        UNION ALL
        SELECT
            hi.id::text, 'Hostel Fee', hi.invoice_number,
            COALESCE(p.full_name, 'Hostel Student'),
            COALESCE(NULLIF(p.class, ''), 'Hostel'),
            COALESCE(hi.billing_period, 'Hostel Billing'),
            hi.due_date,
            GREATEST(0, CURRENT_DATE - COALESCE(hi.due_date, hi.invoice_date, CURRENT_DATE))::int,
            hi.net_amount, hi.paid_amount, hi.balance_amount, hi.status
        FROM public.hostel_invoices hi
        LEFT JOIN public.profiles p ON p.id = hi.student_id
        WHERE hi.school_id = p_school_id AND hi.deleted_at IS NULL AND COALESCE(hi.balance_amount, 0) > 0
          AND UPPER(COALESCE(hi.status, '')) <> 'CANCELLED'
          AND (v_ay = 'All' OR hi.academic_year = v_ay)
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(d.*)), '[]'::jsonb)
    INTO v_overdue_invoices
    FROM (
        SELECT * FROM dues
        ORDER BY
            CASE WHEN v_d_sd = 'ASC' AND v_d_sb = 'invoice_number' THEN LOWER(COALESCE(invoice_number, '')) END ASC NULLS LAST,
            CASE WHEN v_d_sd = 'DESC' AND v_d_sb = 'invoice_number' THEN LOWER(COALESCE(invoice_number, '')) END DESC NULLS LAST,
            CASE WHEN v_d_sd = 'ASC' AND v_d_sb = 'source' THEN LOWER(COALESCE(source, '')) END ASC NULLS LAST,
            CASE WHEN v_d_sd = 'DESC' AND v_d_sb = 'source' THEN LOWER(COALESCE(source, '')) END DESC NULLS LAST,
            CASE WHEN v_d_sd = 'ASC' AND v_d_sb = 'student_name' THEN LOWER(COALESCE(student_name, '')) END ASC NULLS LAST,
            CASE WHEN v_d_sd = 'DESC' AND v_d_sb = 'student_name' THEN LOWER(COALESCE(student_name, '')) END DESC NULLS LAST,
            CASE WHEN v_d_sd = 'ASC' AND v_d_sb = 'class_name' THEN LOWER(COALESCE(class_name, '')) END ASC NULLS LAST,
            CASE WHEN v_d_sd = 'DESC' AND v_d_sb = 'class_name' THEN LOWER(COALESCE(class_name, '')) END DESC NULLS LAST,
            CASE WHEN v_d_sd = 'ASC' AND v_d_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN v_d_sd = 'DESC' AND v_d_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            CASE WHEN v_d_sd = 'ASC' AND v_d_sb = 'overdue_days' THEN overdue_days END ASC NULLS LAST,
            CASE WHEN v_d_sd = 'DESC' AND v_d_sb = 'overdue_days' THEN overdue_days END DESC NULLS LAST,
            CASE WHEN v_d_sd = 'ASC' AND v_d_sb = 'balance' THEN balance END ASC NULLS LAST,
            CASE WHEN v_d_sd = 'DESC' AND v_d_sb = 'balance' THEN balance END DESC NULLS LAST,
            balance DESC, overdue_days DESC
        LIMIT 25
    ) d;

    SELECT COALESCE(jsonb_agg(to_jsonb(c.*) ORDER BY c.billed DESC), '[]'::jsonb)
    INTO v_fee_by_class
    FROM (
        SELECT
            COALESCE(NULLIF(TRIM(p.class), ''), 'Unassigned') AS class_name,
            COUNT(DISTINCT sfi.student_id)::int AS students_count,
            ROUND(SUM(sfi.total_billed), 2) AS billed,
            ROUND(SUM(sfi.paid_amount), 2) AS collected,
            ROUND(SUM(GREATEST(0, sfi.balance_amount)), 2) AS pending,
            CASE WHEN SUM(sfi.total_billed) > 0 THEN ROUND((SUM(sfi.paid_amount) / SUM(sfi.total_billed)) * 100.0, 1) ELSE 0 END AS collection_pct
        FROM public.student_fee_invoices sfi
        LEFT JOIN public.profiles p ON p.id = sfi.student_id
        WHERE sfi.school_id = p_school_id AND UPPER(COALESCE(sfi.status, '')) <> 'CANCELLED'
          AND (v_ay = 'All' OR sfi.academic_year = v_ay)
        GROUP BY 1 ORDER BY SUM(sfi.total_billed) DESC LIMIT 12
    ) c;

    SELECT COALESCE(jsonb_agg(to_jsonb(dp.*) ORDER BY dp.total_net DESC), '[]'::jsonb)
    INTO v_payroll_by_dept
    FROM (
        SELECT
            COALESCE(NULLIF(TRIM(p.department), ''), 'General & Teaching') AS department,
            COUNT(DISTINCT sp.staff_id)::int AS staff_count,
            COUNT(*)::int AS payslips_count,
            ROUND(SUM(COALESCE(sp.gross_earnings, 0)), 2) AS total_gross,
            ROUND(SUM(COALESCE(sp.total_deductions, 0)), 2) AS total_deductions,
            ROUND(SUM(COALESCE(sp.net_pay, 0)), 2) AS total_net,
            ROUND(SUM(CASE WHEN LOWER(COALESCE(sp.payment_status, '')) = 'paid' THEN COALESCE(sp.net_pay, 0) ELSE 0 END), 2) AS paid_amount,
            ROUND(SUM(CASE WHEN LOWER(COALESCE(sp.payment_status, '')) <> 'paid' THEN COALESCE(sp.net_pay, 0) ELSE 0 END), 2) AS pending_amount
        FROM public.staff_salary_payouts sp
        LEFT JOIN public.profiles p ON p.id = sp.staff_id
        WHERE sp.school_id = p_school_id
          AND (v_eff_from IS NULL OR COALESCE(sp.payment_date::date, make_date(sp.year, GREATEST(1, LEAST(12, sp.month)), 1)) >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(sp.payment_date::date, make_date(sp.year, GREATEST(1, LEAST(12, sp.month)), 1)) <= v_eff_to)
        GROUP BY 1
    ) dp;

    WITH vendor_spend AS (
        SELECT COALESCE(NULLIF(TRIM(po.supplier_name), ''), 'General Supplier') AS vendor_name, 'Inventory Supplier'::text AS category, po.total_amount AS amount
        FROM public.inventory_purchase_orders po
        WHERE po.school_id = p_school_id AND LOWER(COALESCE(po.status, '')) <> 'cancelled'
          AND (v_eff_from IS NULL OR COALESCE(po.order_date, po.created_at::date) >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(po.order_date, po.created_at::date) <= v_eff_to)
        UNION ALL
        SELECT COALESCE(NULLIF(TRIM(vm.vendor_workshop), ''), 'Fleet Workshop'), 'Fleet Service', COALESCE(vm.cost, 0)
        FROM public.vehicle_maintenance vm
        WHERE vm.school_id = p_school_id AND LOWER(COALESCE(vm.status, '')) <> 'cancelled'
          AND (v_eff_from IS NULL OR COALESCE(vm.service_date, vm.created_at::date) >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(vm.service_date, vm.created_at::date) <= v_eff_to)
        UNION ALL
        SELECT COALESCE(NULLIF(TRIM(ub.provider_name), ''), 'Utility Provider'), 'Utilities', COALESCE(ub.amount_inr, 0)
        FROM public.campus_utility_bills ub
        WHERE ub.school_id = p_school_id
          AND (v_eff_from IS NULL OR COALESCE(ub.billing_period_end, ub.due_date, ub.created_at::date) >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(ub.billing_period_end, ub.due_date, ub.created_at::date) <= v_eff_to)
        UNION ALL
        SELECT COALESCE(NULLIF(TRIM(e.vendor_or_party), ''), e.department), e.category, e.amount + COALESCE(e.tax_amount, 0)
        FROM public.finance_manual_entries e
        WHERE e.school_id = p_school_id AND e.entry_type = 'Expense' AND e.status IN ('Posted', 'Approved')
          AND (v_eff_from IS NULL OR e.entry_date >= v_eff_from)
          AND (v_eff_to IS NULL OR e.entry_date <= v_eff_to)
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(tv.*)), '[]'::jsonb)
    INTO v_top_vendors
    FROM (
        SELECT vendor_name, MAX(category) AS category, COUNT(*)::int AS orders_count, ROUND(SUM(amount), 2) AS total_spend
        FROM vendor_spend GROUP BY vendor_name ORDER BY SUM(amount) DESC LIMIT 12
    ) tv;

    WITH payables AS (
        SELECT sp.id::text AS id, 'Staff Payroll'::text AS module, COALESCE(sp.payslip_number, 'Salary') AS ref_no,
               COALESCE(p.full_name, 'Staff') AS payee, COALESCE(sp.month_str, sp.year::text || '-' || sp.month::text) AS period_or_due,
               sp.net_pay AS amount, sp.payment_status AS status
        FROM public.staff_salary_payouts sp LEFT JOIN public.profiles p ON p.id = sp.staff_id
        WHERE sp.school_id = p_school_id AND LOWER(COALESCE(sp.payment_status, '')) <> 'paid'
        UNION ALL
        SELECT ub.id::text, 'Campus Utilities', ub.bill_number, ub.provider_name, COALESCE(ub.due_date::text, 'Due'),
               COALESCE(ub.amount_inr, 0), INITCAP(LOWER(COALESCE(ub.status, 'Pending')))
        FROM public.campus_utility_bills ub
        WHERE ub.school_id = p_school_id AND LOWER(COALESCE(ub.status, '')) <> 'paid'
        UNION ALL
        SELECT po.id::text, 'Inventory PO', po.po_number, po.supplier_name, COALESCE(po.delivery_date::text, po.order_date::text, 'Open'),
               po.total_amount, po.status
        FROM public.inventory_purchase_orders po
        WHERE po.school_id = p_school_id AND LOWER(COALESCE(po.status, '')) IN ('pending', 'partial')
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(py.*)), '[]'::jsonb)
    INTO v_pending_payables
    FROM (
        SELECT * FROM payables
        ORDER BY
            CASE WHEN v_p_sd = 'ASC' AND v_p_sb = 'module' THEN LOWER(COALESCE(module, '')) END ASC NULLS LAST,
            CASE WHEN v_p_sd = 'DESC' AND v_p_sb = 'module' THEN LOWER(COALESCE(module, '')) END DESC NULLS LAST,
            CASE WHEN v_p_sd = 'ASC' AND v_p_sb = 'ref_no' THEN LOWER(COALESCE(ref_no, '')) END ASC NULLS LAST,
            CASE WHEN v_p_sd = 'DESC' AND v_p_sb = 'ref_no' THEN LOWER(COALESCE(ref_no, '')) END DESC NULLS LAST,
            CASE WHEN v_p_sd = 'ASC' AND v_p_sb = 'payee' THEN LOWER(COALESCE(payee, '')) END ASC NULLS LAST,
            CASE WHEN v_p_sd = 'DESC' AND v_p_sb = 'payee' THEN LOWER(COALESCE(payee, '')) END DESC NULLS LAST,
            CASE WHEN v_p_sd = 'ASC' AND v_p_sb = 'period_or_due' THEN LOWER(COALESCE(period_or_due, '')) END ASC NULLS LAST,
            CASE WHEN v_p_sd = 'DESC' AND v_p_sb = 'period_or_due' THEN LOWER(COALESCE(period_or_due, '')) END DESC NULLS LAST,
            CASE WHEN v_p_sd = 'ASC' AND v_p_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN v_p_sd = 'DESC' AND v_p_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            CASE WHEN v_p_sd = 'ASC' AND v_p_sb = 'amount' THEN amount END ASC NULLS LAST,
            CASE WHEN v_p_sd = 'DESC' AND v_p_sb = 'amount' THEN amount END DESC NULLS LAST,
            amount DESC
        LIMIT 25
    ) py;

    SELECT COALESCE(jsonb_agg(to_jsonb(me.*)), '[]'::jsonb)
    INTO v_manual_entries
    FROM (
        SELECT * FROM public.finance_manual_entries me
        WHERE me.school_id = p_school_id
          AND (v_eff_from IS NULL OR me.entry_date >= v_eff_from)
          AND (v_eff_to IS NULL OR me.entry_date <= v_eff_to)
        ORDER BY
            CASE WHEN v_v_sd = 'ASC' AND v_v_sb = 'entry_type' THEN LOWER(COALESCE(me.entry_type, '')) END ASC NULLS LAST,
            CASE WHEN v_v_sd = 'DESC' AND v_v_sb = 'entry_type' THEN LOWER(COALESCE(me.entry_type, '')) END DESC NULLS LAST,
            CASE WHEN v_v_sd = 'ASC' AND v_v_sb = 'title' THEN LOWER(COALESCE(me.title, '')) END ASC NULLS LAST,
            CASE WHEN v_v_sd = 'DESC' AND v_v_sb = 'title' THEN LOWER(COALESCE(me.title, '')) END DESC NULLS LAST,
            CASE WHEN v_v_sd = 'ASC' AND v_v_sb = 'department' THEN LOWER(COALESCE(me.department, '')) END ASC NULLS LAST,
            CASE WHEN v_v_sd = 'DESC' AND v_v_sb = 'department' THEN LOWER(COALESCE(me.department, '')) END DESC NULLS LAST,
            CASE WHEN v_v_sd = 'ASC' AND v_v_sb = 'vendor_or_party' THEN LOWER(COALESCE(me.vendor_or_party, '')) END ASC NULLS LAST,
            CASE WHEN v_v_sd = 'DESC' AND v_v_sb = 'vendor_or_party' THEN LOWER(COALESCE(me.vendor_or_party, '')) END DESC NULLS LAST,
            CASE WHEN v_v_sd = 'ASC' AND v_v_sb = 'status' THEN LOWER(COALESCE(me.status, '')) END ASC NULLS LAST,
            CASE WHEN v_v_sd = 'DESC' AND v_v_sb = 'status' THEN LOWER(COALESCE(me.status, '')) END DESC NULLS LAST,
            CASE WHEN v_v_sd = 'ASC' AND v_v_sb = 'amount' THEN (me.amount + COALESCE(me.tax_amount, 0)) END ASC NULLS LAST,
            CASE WHEN v_v_sd = 'DESC' AND v_v_sb = 'amount' THEN (me.amount + COALESCE(me.tax_amount, 0)) END DESC NULLS LAST,
            CASE WHEN v_v_sd = 'ASC' AND v_v_sb = 'entry_date' THEN me.entry_date END ASC NULLS LAST,
            CASE WHEN v_v_sd = 'DESC' AND v_v_sb = 'entry_date' THEN me.entry_date END DESC NULLS LAST,
            me.entry_date DESC, me.created_at DESC
    ) me;

    RETURN jsonb_build_object(
        'overdue_invoices', v_overdue_invoices,
        'fee_by_class', v_fee_by_class,
        'payroll_by_department', v_payroll_by_dept,
        'top_vendors', v_top_vendors,
        'pending_payables', v_pending_payables,
        'manual_entries', v_manual_entries
    );
END;
$function$;

-- ============================================================================
-- 2. USER MANAGEMENT DB SORTING (fn_perf_get_users_list)
-- ============================================================================

DROP FUNCTION IF EXISTS public.fn_perf_get_users_list(text, uuid, text, text, text, integer, integer);

CREATE OR REPLACE FUNCTION public.fn_perf_get_users_list(
    p_role text DEFAULT NULL::text,
    p_school_id uuid DEFAULT NULL::uuid,
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_department text DEFAULT NULL::text,
    p_limit integer DEFAULT NULL::integer,
    p_offset integer DEFAULT 0,
    p_sort_by text DEFAULT 'created_at',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_search TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_total BIGINT := 0;
    v_users JSONB := '[]'::jsonb;
BEGIN
    SELECT COUNT(*)
    INTO v_total
    FROM public.profiles p
    WHERE (p_role IS NULL OR p.role = p_role)
      AND (p_school_id IS NULL OR p.school_id = p_school_id)
      AND (p_status IS NULL OR LOWER(CASE WHEN p.lockout_until IS NOT NULL AND p.lockout_until > NOW() THEN 'Locked' ELSE COALESCE(p.status, 'Active') END) = LOWER(p_status))
      AND (p_department IS NULL OR LOWER(COALESCE(p.department, '')) = LOWER(p_department))
      AND (
          v_search IS NULL
          OR p.full_name ILIKE '%' || v_search || '%'
          OR p.email ILIKE '%' || v_search || '%'
          OR COALESCE(p.user_id, '') ILIKE '%' || v_search || '%'
          OR COALESCE(p.phone, '') ILIKE '%' || v_search || '%'
      );

    SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb)
    INTO v_users
    FROM (
        SELECT
            jsonb_strip_nulls(jsonb_build_object(
                'id', p.id, 'user_id', p.user_id, 'school_id', p.school_id,
                'school_name', CASE WHEN s.name IS NOT NULL THEN s.name WHEN p.role = 'super_admin' THEN 'System-wide' ELSE 'Unknown' END,
                'school_status', s.subscription_status,
                'full_name', p.full_name, 'email', p.email, 'phone', p.phone, 'role', p.role,
                'class', p.class, 'department', p.department, 'designation', p.designation,
                'roll_number', p.roll_number, 'employee_id', p.employee_id,
                'gender', p.gender, 'date_of_birth', p.date_of_birth, 'blood_group', p.blood_group,
                'admission_number', p.admission_number, 'nationality', p.nationality, 'religion', p.religion,
                'category', p.category, 'address', p.address, 'house', p.house, 'avatar_url', p.avatar_url,
                'father_name', p.father_name, 'father_phone', p.father_phone,
                'mother_name', p.mother_name, 'mother_phone', p.mother_phone,
                'local_guardian', p.local_guardian, 'qualification', p.qualification,
                'experience_years', p.experience_years, 'rating', p.rating, 'xp_points', p.xp_points,
                'session', p.session, 'bio', p.bio, 'joining_date', p.joining_date,
                'specialization', p.specialization,
                'status', CASE WHEN p.lockout_until IS NOT NULL AND p.lockout_until > NOW() THEN 'Locked' ELSE COALESCE(p.status, 'Active') END,
                'lockout_until', p.lockout_until
            ) || jsonb_build_object(
                'two_factor_enabled', p.two_factor_enabled,
                'manager_id', p.manager_id,
                'manager_name', mgr.full_name, 'manager_email', mgr.email, 'manager_role', mgr.role,
                'manager_avatar_url', mgr.avatar_url, 'manager_department', mgr.department,
                'ward_student_id', p.ward_student_id, 'is_verified', p.is_verified, 'is_online', p.is_online,
                'last_login', p.last_login, 'last_seen_at', p.last_seen_at,
                'created_at', p.created_at, 'updated_at', p.updated_at,
                'city', p.city, 'state', p.state, 'country', p.country, 'pincode', p.pincode
            )) AS row_obj
        FROM public.profiles p
        LEFT JOIN public.schools s ON s.id = p.school_id
        LEFT JOIN public.profiles mgr ON mgr.id = p.manager_id
        WHERE (p_role IS NULL OR p.role = p_role)
          AND (p_school_id IS NULL OR p.school_id = p_school_id)
          AND (p_status IS NULL OR LOWER(CASE WHEN p.lockout_until IS NOT NULL AND p.lockout_until > NOW() THEN 'Locked' ELSE COALESCE(p.status, 'Active') END) = LOWER(p_status))
          AND (p_department IS NULL OR LOWER(COALESCE(p.department, '')) = LOWER(p_department))
          AND (
              v_search IS NULL
              OR p.full_name ILIKE '%' || v_search || '%'
              OR p.email ILIKE '%' || v_search || '%'
              OR COALESCE(p.user_id, '') ILIKE '%' || v_search || '%'
              OR COALESCE(p.phone, '') ILIKE '%' || v_search || '%'
          )
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('full_name', 'name', 'user') THEN LOWER(COALESCE(p.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('full_name', 'name', 'user') THEN LOWER(COALESCE(p.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'email' THEN LOWER(COALESCE(p.email, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'email' THEN LOWER(COALESCE(p.email, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'user_id' THEN LOWER(COALESCE(p.user_id, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'user_id' THEN LOWER(COALESCE(p.user_id, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'role' THEN LOWER(COALESCE(p.role, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'role' THEN LOWER(COALESCE(p.role, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'department' THEN LOWER(COALESCE(p.department, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'department' THEN LOWER(COALESCE(p.department, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('manager_name', 'manager') THEN LOWER(COALESCE(mgr.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('manager_name', 'manager') THEN LOWER(COALESCE(mgr.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(CASE WHEN p.lockout_until IS NOT NULL AND p.lockout_until > NOW() THEN 'Locked' ELSE COALESCE(p.status, 'Active') END) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(CASE WHEN p.lockout_until IS NOT NULL AND p.lockout_until > NOW() THEN 'Locked' ELSE COALESCE(p.status, 'Active') END) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'last_login' THEN p.last_login END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'last_login' THEN p.last_login END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN p.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN p.created_at END DESC NULLS LAST,
            p.created_at DESC NULLS LAST, p.id
        LIMIT CASE WHEN p_limit IS NOT NULL AND p_limit > 0 THEN p_limit ELSE NULL END
        OFFSET GREATEST(COALESCE(p_offset, 0), 0)
    ) sub;

    RETURN jsonb_build_object('users', v_users, 'count', v_total);
END;
$function$;

-- ============================================================================
-- 3. TRANSPORTATION & FLEET DB SORTING (ALL 16 LIST STORED PROCEDURES)
-- ============================================================================

DROP FUNCTION IF EXISTS public.fn_transport_list_vehicles(uuid, text, text);
CREATE OR REPLACE FUNCTION public.fn_transport_list_vehicles(
    p_school_id uuid,
    p_live_status text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'bus_number',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_rows jsonb;
    v_search text := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_ls text := NULLIF(LOWER(TRIM(COALESCE(p_live_status, ''))), '');
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'bus_number');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'school_id is required';
    END IF;

    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT
            to_jsonb(v.*)
            || jsonb_build_object(
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number),
                'vehicle_no', COALESCE(NULLIF(v.vehicle_no, ''), v.registration_no, v.bus_number),
                'category_id', COALESCE(v.category_id, vc.id),
                'category_name', COALESCE(vc.name, NULLIF(TRIM(COALESCE(v.vehicle_type, '')), '')),
                'category_code', vc.category_code,
                'vehicle_type', NULLIF(COALESCE(NULLIF(TRIM(COALESCE(v.vehicle_type, '')), ''), vc.name, ''), ''),
                'fuel_type', COALESCE(NULLIF(v.fuel_type, ''), vc.fuel_type, 'Diesel'),
                'total_capacity', COALESCE(v.total_capacity, v.seating_capacity, vc.capacity, 52),
                'seating_capacity', COALESCE(v.seating_capacity, v.total_capacity, vc.capacity, 52),
                'transmission', COALESCE(NULLIF(v.transmission, ''), vc.transmission, 'Manual'),
                'luggage_capacity', COALESCE(NULLIF(v.luggage_capacity, ''), vc.luggage_capacity, '500 L'),
                'route_id', tr.id,
                'route_name', tr.route_name,
                'route_code', tr.route_code,
                'next_stop', tr.next_stop,
                'next_stop_eta', tr.next_stop_eta,
                'driver_id', COALESCE(v.driver_id, drv.id),
                'driver_name', COALESCE(NULLIF(v.driver_name, ''), p.full_name),
                'driver_phone', COALESCE(NULLIF(v.driver_phone, ''), p.phone),
                'driver_license_no', COALESCE(NULLIF(v.driver_license_no, ''), drv.license_no),
                'current_location', COALESCE(
                    loc.loc_json,
                    CASE WHEN v.current_lat IS NOT NULL AND v.current_lng IS NOT NULL THEN
                        jsonb_build_object('vehicle_id', v.id, 'latitude', v.current_lat, 'longitude', v.current_lng, 'speed', COALESCE(v.speed, 0), 'heading', COALESCE(v.heading, 0), 'recorded_at', COALESCE(v.last_ping_at, v.updated_at))
                    ELSE NULL END
                ),
                'latest_location', COALESCE(
                    loc.loc_json,
                    CASE WHEN v.current_lat IS NOT NULL AND v.current_lng IS NOT NULL THEN
                        jsonb_build_object('vehicle_id', v.id, 'latitude', v.current_lat, 'longitude', v.current_lng, 'speed', COALESCE(v.speed, 0), 'heading', COALESCE(v.heading, 0), 'recorded_at', COALESCE(v.last_ping_at, v.updated_at))
                    ELSE NULL END
                )
            ) AS item
        FROM public.vehicles v
        LEFT JOIN public.vehicle_categories vc
            ON vc.school_id = v.school_id
            AND (vc.id = v.category_id OR (v.category_id IS NULL AND LOWER(TRIM(vc.name)) = LOWER(TRIM(COALESCE(v.vehicle_type, '')))))
        LEFT JOIN LATERAL (
            SELECT tr1.* FROM public.transport_routes tr1
            WHERE tr1.school_id = v.school_id AND tr1.vehicle_id = v.id
            ORDER BY tr1.updated_at DESC NULLS LAST LIMIT 1
        ) tr ON TRUE
        LEFT JOIN public.drivers drv
            ON drv.school_id = v.school_id
            AND (drv.id = COALESCE(v.driver_id, tr.driver_id) OR (v.driver_id IS NULL AND tr.driver_id IS NULL AND drv.assigned_vehicle_id = v.id))
        LEFT JOIN public.profiles p ON p.id = drv.profile_id
        LEFT JOIN LATERAL (
            SELECT to_jsonb(l.*) AS loc_json FROM public.vehicle_location_logs l
            WHERE l.vehicle_id = v.id AND l.school_id = v.school_id
            ORDER BY l.recorded_at DESC LIMIT 1
        ) loc ON TRUE
        WHERE v.school_id = p_school_id
          AND (v_ls IS NULL OR LOWER(COALESCE(v.live_status, 'offline')) = v_ls)
          AND (
              v_search IS NULL
              OR LOWER(COALESCE(v.bus_number, '') || ' ' || COALESCE(v.registration_no, '') || ' ' || COALESCE(v.vehicle_no, '') || ' ' || COALESCE(p.full_name, v.driver_name, '') || ' ' || COALESCE(tr.route_name, '')) LIKE '%' || v_search || '%'
          )
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'bus_number' THEN LOWER(COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'bus_number' THEN LOWER(COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'registration_no' THEN LOWER(COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'registration_no' THEN LOWER(COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('vehicle_type', 'category_name') THEN LOWER(COALESCE(vc.name, v.vehicle_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('vehicle_type', 'category_name') THEN LOWER(COALESCE(vc.name, v.vehicle_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'fuel_type' THEN LOWER(COALESCE(NULLIF(v.fuel_type, ''), vc.fuel_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'fuel_type' THEN LOWER(COALESCE(NULLIF(v.fuel_type, ''), vc.fuel_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(NULLIF(v.driver_name, ''), p.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(NULLIF(v.driver_name, ''), p.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'route_name' THEN LOWER(COALESCE(tr.route_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'route_name' THEN LOWER(COALESCE(tr.route_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'live_status' THEN LOWER(COALESCE(v.live_status, 'offline')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'live_status' THEN LOWER(COALESCE(v.live_status, 'offline')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(v.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(v.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('total_capacity', 'seating_capacity', 'capacity') THEN COALESCE(v.total_capacity, v.seating_capacity, vc.capacity, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('total_capacity', 'seating_capacity', 'capacity') THEN COALESCE(v.total_capacity, v.seating_capacity, vc.capacity, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'odometer_km' THEN COALESCE(v.odometer_km, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'odometer_km' THEN COALESCE(v.odometer_km, 0) END DESC NULLS LAST,
            COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, '') ASC
    ) sub;

    RETURN v_rows;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_categories(uuid, text);
CREATE OR REPLACE FUNCTION public.fn_transport_list_categories(
    p_school_id uuid,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'name',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'name');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(vc.*) || jsonb_build_object(
                'total_vehicles', cnt_tbl.cnt,
                'vehicle_count', cnt_tbl.cnt
            ) AS item
        FROM public.vehicle_categories vc
        CROSS JOIN LATERAL (
            SELECT COUNT(*)::int AS cnt
            FROM public.vehicles v
            WHERE v.school_id = p_school_id
              AND (
                  v.category_id = vc.id
                  OR (
                      v.category_id IS NULL
                      AND (
                          LOWER(TRIM(COALESCE(v.vehicle_type, ''))) = LOWER(TRIM(vc.name))
                          OR (
                              NULLIF(TRIM(COALESCE(vc.category_code, '')), '') IS NOT NULL
                              AND LOWER(TRIM(COALESCE(v.vehicle_type, ''))) = LOWER(TRIM(vc.category_code))
                          )
                      )
                  )
              )
        ) cnt_tbl
        WHERE vc.school_id = p_school_id
          AND (p_status IS NULL OR LOWER(vc.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'name' THEN LOWER(COALESCE(vc.name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'name' THEN LOWER(COALESCE(vc.name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'category_code' THEN LOWER(COALESCE(vc.category_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'category_code' THEN LOWER(COALESCE(vc.category_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('description', 'vehicle_type') THEN LOWER(COALESCE(vc.description, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('description', 'vehicle_type') THEN LOWER(COALESCE(vc.description, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'fuel_type' THEN LOWER(COALESCE(vc.fuel_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'fuel_type' THEN LOWER(COALESCE(vc.fuel_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'transmission' THEN LOWER(COALESCE(vc.transmission, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'transmission' THEN LOWER(COALESCE(vc.transmission, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'luggage_capacity' THEN LOWER(COALESCE(vc.luggage_capacity, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'luggage_capacity' THEN LOWER(COALESCE(vc.luggage_capacity, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(vc.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(vc.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('capacity', 'seating_capacity') THEN COALESCE(vc.capacity, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('capacity', 'seating_capacity') THEN COALESCE(vc.capacity, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('total_vehicles', 'vehicle_count') THEN cnt_tbl.cnt END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('total_vehicles', 'vehicle_count') THEN cnt_tbl.cnt END DESC NULLS LAST,
            vc.name ASC
    ) sub;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_documents(uuid, uuid, text, text);
CREATE OR REPLACE FUNCTION public.fn_transport_list_documents(
    p_school_id uuid,
    p_vehicle_id uuid DEFAULT NULL::uuid,
    p_document_type text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'expiry_date',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'expiry_date');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(d.*) || jsonb_build_object(
                'bus_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'vehicles', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'computed_status', CASE
                    WHEN d.expiry_date IS NOT NULL AND d.expiry_date < CURRENT_DATE THEN 'Expired'
                    WHEN d.expiry_date IS NOT NULL AND d.expiry_date <= CURRENT_DATE + 30 THEN 'Expiring Soon'
                    ELSE COALESCE(NULLIF(d.status, ''), 'Valid')
                END
            ) AS item
        FROM public.vehicle_documents d
        LEFT JOIN public.vehicles v ON v.id = d.vehicle_id
        WHERE d.school_id = p_school_id
          AND (p_vehicle_id IS NULL OR d.vehicle_id = p_vehicle_id)
          AND (p_document_type IS NULL OR d.document_type = p_document_type)
          AND (p_status IS NULL OR LOWER(d.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('vehicle_no', 'bus_number') THEN LOWER(COALESCE(v.bus_number, v.registration_no, v.vehicle_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('vehicle_no', 'bus_number') THEN LOWER(COALESCE(v.bus_number, v.registration_no, v.vehicle_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'document_type' THEN LOWER(COALESCE(d.document_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'document_type' THEN LOWER(COALESCE(d.document_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('document_number', 'document_no') THEN LOWER(COALESCE(d.document_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('document_number', 'document_no') THEN LOWER(COALESCE(d.document_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('status', 'computed_status') THEN LOWER(COALESCE(d.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('status', 'computed_status') THEN LOWER(COALESCE(d.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('issue_date', 'issued_date') THEN d.issued_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('issue_date', 'issued_date') THEN d.issued_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'expiry_date' THEN d.expiry_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'expiry_date' THEN d.expiry_date END DESC NULLS LAST,
            d.expiry_date ASC NULLS LAST, d.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_insurance_fitness(uuid, uuid);
CREATE OR REPLACE FUNCTION public.fn_transport_list_insurance_fitness(
    p_school_id uuid DEFAULT NULL::uuid,
    p_vehicle_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'insurance_expiry',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_school_id UUID := COALESCE(p_school_id, public.fn_transport_default_school_id());
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'insurance_expiry');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_rows JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT
            to_jsonb(inf) || jsonb_build_object(
                'transport_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v) || jsonb_build_object(
                    'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no),
                    'bus_number', COALESCE(NULLIF(v.bus_number, ''), NULLIF(v.registration_no, ''), v.vehicle_no)
                ) ELSE NULL END
            ) AS item
        FROM public.vehicle_insurance_fitness inf
        LEFT JOIN public.vehicles v ON v.id = inf.vehicle_id
        WHERE (v_school_id IS NULL OR inf.school_id = v_school_id)
          AND (p_vehicle_id IS NULL OR inf.vehicle_id = p_vehicle_id)
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'vehicle_no' THEN LOWER(COALESCE(v.registration_no, v.bus_number, v.vehicle_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'vehicle_no' THEN LOWER(COALESCE(v.registration_no, v.bus_number, v.vehicle_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('insurance_provider', 'provider') THEN LOWER(COALESCE(inf.provider, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('insurance_provider', 'provider') THEN LOWER(COALESCE(inf.provider, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'insurance_expiry' THEN inf.insurance_expiry END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'insurance_expiry' THEN inf.insurance_expiry END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'fitness_expiry' THEN inf.fitness_expiry END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'fitness_expiry' THEN inf.fitness_expiry END DESC NULLS LAST,
            inf.insurance_expiry ASC NULLS LAST, inf.created_at DESC
    ) sub;
    RETURN v_rows;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_maintenance(uuid, uuid, text);
CREATE OR REPLACE FUNCTION public.fn_transport_list_maintenance(
    p_school_id uuid,
    p_vehicle_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'service_date',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'service_date');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(m.*) || jsonb_build_object(
                'vehicle_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no),
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)
            ) AS item
        FROM public.vehicle_maintenance m
        LEFT JOIN public.vehicles v ON v.id = m.vehicle_id
        WHERE m.school_id = p_school_id
          AND (p_vehicle_id IS NULL OR m.vehicle_id = p_vehicle_id)
          AND (p_status IS NULL OR LOWER(m.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'vehicle_no' THEN LOWER(COALESCE(v.registration_no, v.bus_number, v.vehicle_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'vehicle_no' THEN LOWER(COALESCE(v.registration_no, v.bus_number, v.vehicle_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'service_type' THEN LOWER(COALESCE(m.service_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'service_type' THEN LOWER(COALESCE(m.service_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'vendor_workshop' THEN LOWER(COALESCE(m.vendor_workshop, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'vendor_workshop' THEN LOWER(COALESCE(m.vendor_workshop, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(m.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(m.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'cost' THEN COALESCE(m.cost, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'cost' THEN COALESCE(m.cost, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'service_date' THEN m.service_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'service_date' THEN m.service_date END DESC NULLS LAST,
            m.service_date DESC NULLS LAST, m.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_fuel_logs(uuid, uuid);
CREATE OR REPLACE FUNCTION public.fn_transport_list_fuel_logs(
    p_school_id uuid,
    p_vehicle_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'filled_at',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'filled_at');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(f.*) || jsonb_build_object(
                'vehicle_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no),
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)
            ) AS item
        FROM public.vehicle_fuel_logs f
        LEFT JOIN public.vehicles v ON v.id = f.vehicle_id
        WHERE f.school_id = p_school_id
          AND (p_vehicle_id IS NULL OR f.vehicle_id = p_vehicle_id)
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'vehicle_no' THEN LOWER(COALESCE(v.registration_no, v.bus_number, v.vehicle_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'vehicle_no' THEN LOWER(COALESCE(v.registration_no, v.bus_number, v.vehicle_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'fuel_type' THEN LOWER(COALESCE(f.fuel_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'fuel_type' THEN LOWER(COALESCE(f.fuel_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'station_name' THEN LOWER(COALESCE(f.station_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'station_name' THEN LOWER(COALESCE(f.station_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'quantity_liters' THEN COALESCE(f.quantity_liters, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'quantity_liters' THEN COALESCE(f.quantity_liters, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'total_cost' THEN COALESCE(f.total_cost, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'total_cost' THEN COALESCE(f.total_cost, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'odometer_km' THEN COALESCE(f.odometer_km, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'odometer_km' THEN COALESCE(f.odometer_km, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'filled_at' THEN f.filled_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'filled_at' THEN f.filled_at END DESC NULLS LAST,
            f.filled_at DESC NULLS LAST, f.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_gps_devices(uuid, uuid, text);
CREATE OR REPLACE FUNCTION public.fn_transport_list_gps_devices(
    p_school_id uuid,
    p_vehicle_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'created_at',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(g.*) || jsonb_build_object(
                'bus_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'vehicles', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END
            ) AS item
        FROM public.gps_devices g
        LEFT JOIN public.vehicles v ON v.id = g.vehicle_id
        WHERE g.school_id = p_school_id
          AND (p_vehicle_id IS NULL OR g.vehicle_id = p_vehicle_id)
          AND (p_status IS NULL OR LOWER(g.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('imei_no', 'device_id') THEN LOWER(COALESCE(g.imei_no, g.device_id, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('imei_no', 'device_id') THEN LOWER(COALESCE(g.imei_no, g.device_id, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'model' THEN LOWER(COALESCE(g.model, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'model' THEN LOWER(COALESCE(g.model, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'sim_no' THEN LOWER(COALESCE(g.sim_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'sim_no' THEN LOWER(COALESCE(g.sim_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(g.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(g.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'vehicle_no' THEN LOWER(COALESCE(v.bus_number, v.registration_no, v.vehicle_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'vehicle_no' THEN LOWER(COALESCE(v.bus_number, v.registration_no, v.vehicle_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'last_seen' THEN g.last_seen END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'last_seen' THEN g.last_seen END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN g.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN g.created_at END DESC NULLS LAST,
            g.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_alerts(uuid, uuid, text, boolean);
CREATE OR REPLACE FUNCTION public.fn_transport_list_alerts(
    p_school_id uuid,
    p_route_id uuid DEFAULT NULL::uuid,
    p_severity text DEFAULT NULL::text,
    p_is_resolved boolean DEFAULT NULL::boolean,
    p_sort_by text DEFAULT 'created_at',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(a.*) || jsonb_build_object(
                'transport_routes', CASE WHEN r.id IS NOT NULL THEN to_jsonb(r.*) ELSE NULL END,
                'bus_routes', CASE WHEN r.id IS NOT NULL THEN to_jsonb(r.*) ELSE NULL END
            ) AS item
        FROM public.vehicle_live_alerts a
        LEFT JOIN public.transport_routes r ON r.id = a.route_id
        WHERE a.school_id = p_school_id
          AND (p_route_id IS NULL OR a.route_id = p_route_id)
          AND (p_severity IS NULL OR LOWER(a.severity) = LOWER(p_severity))
          AND (p_is_resolved IS NULL OR COALESCE(a.is_resolved, FALSE) = p_is_resolved)
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'alert_type' THEN LOWER(COALESCE(a.alert_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'alert_type' THEN LOWER(COALESCE(a.alert_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'severity' THEN LOWER(COALESCE(a.severity, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'severity' THEN LOWER(COALESCE(a.severity, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'route_name' THEN LOWER(COALESCE(r.route_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'route_name' THEN LOWER(COALESCE(r.route_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN a.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN a.created_at END DESC NULLS LAST,
            a.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_trips(uuid, uuid, text, boolean);
CREATE OR REPLACE FUNCTION public.fn_transport_list_trips(
    p_school_id uuid,
    p_route_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_today boolean DEFAULT false,
    p_sort_by text DEFAULT 'created_at',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(t.*) || jsonb_build_object(
                'transport_routes', jsonb_build_object(
                    'id', COALESCE(r.id, t.route_id),
                    'route_name', COALESCE(r.route_name, 'Assigned Route'),
                    'route_code', r.route_code,
                    'vehicle_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no, '—'),
                    'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no, '—'),
                    'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.registration_no, v.vehicle_no, '—'),
                    'driver_name', COALESCE(p.full_name, v.driver_name, 'Unassigned'),
                    'driver_phone', COALESCE(p.phone, v.driver_phone)
                ),
                'bus_routes', jsonb_build_object(
                    'id', COALESCE(r.id, t.route_id),
                    'route_name', COALESCE(r.route_name, 'Assigned Route'),
                    'vehicle_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no, '—'),
                    'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no, '—'),
                    'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.registration_no, v.vehicle_no, '—'),
                    'driver_name', COALESCE(p.full_name, v.driver_name, 'Unassigned')
                )
            ) AS item
        FROM public.vehicle_trips t
        LEFT JOIN public.transport_routes r ON r.id = t.route_id
        LEFT JOIN public.vehicles v ON v.id = COALESCE(t.vehicle_id, r.vehicle_id)
        LEFT JOIN public.drivers d ON d.id = r.driver_id OR (r.driver_id IS NULL AND d.assigned_vehicle_id = v.id)
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        WHERE t.school_id = p_school_id
          AND (p_route_id IS NULL OR t.route_id = p_route_id)
          AND (p_status IS NULL OR LOWER(t.status) = LOWER(p_status))
          AND (
              NOT COALESCE(p_today, FALSE)
              OR DATE(COALESCE(t.scheduled_start, t.created_at) AT TIME ZONE 'Asia/Kolkata') = DATE(NOW() AT TIME ZONE 'Asia/Kolkata')
              OR t.start_date = TO_CHAR(NOW() AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM-DD')
              OR LOWER(t.status) IN ('in_progress', 'paused')
          )
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'route_name' THEN LOWER(COALESCE(r.route_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'route_name' THEN LOWER(COALESCE(r.route_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('vehicle_no', 'bus_number') THEN LOWER(COALESCE(v.bus_number, v.registration_no, v.vehicle_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('vehicle_no', 'bus_number') THEN LOWER(COALESCE(v.bus_number, v.registration_no, v.vehicle_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, v.driver_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, v.driver_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'trip_type' THEN LOWER(COALESCE(t.trip_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'trip_type' THEN LOWER(COALESCE(t.trip_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(t.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(t.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'delay_minutes' THEN COALESCE(t.delay_minutes, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'delay_minutes' THEN COALESCE(t.delay_minutes, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'students_count' THEN COALESCE(t.students_count, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'students_count' THEN COALESCE(t.students_count, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'scheduled_start' THEN t.scheduled_start END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'scheduled_start' THEN t.scheduled_start END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN t.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN t.created_at END DESC NULLS LAST,
            t.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_drivers(uuid, text);
CREATE OR REPLACE FUNCTION public.fn_transport_list_drivers(
    p_school_id uuid,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'name',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'name');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(d.*) || jsonb_build_object(
                'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                'full_name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                'phone', p.phone,
                'email', p.email,
                'photo_url', p.avatar_url,
                'date_of_birth', p.date_of_birth,
                'blood_group', p.blood_group,
                'address', p.address,
                'transport_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object(
                    'id', v.id,
                    'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no),
                    'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number),
                    'vehicle_no', COALESCE(NULLIF(v.vehicle_no, ''), v.registration_no, v.bus_number),
                    'vehicle_type', v.vehicle_type,
                    'route_name', r.route_name,
                    'route_code', r.route_code
                ) ELSE NULL END,
                'bus_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object(
                    'id', v.id,
                    'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, v.registration_no),
                    'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, v.bus_number),
                    'vehicle_no', COALESCE(NULLIF(v.vehicle_no, ''), v.registration_no, v.bus_number),
                    'vehicle_type', v.vehicle_type,
                    'route_name', r.route_name,
                    'route_code', r.route_code
                ) ELSE NULL END,
                'assigned_route', CASE WHEN r.id IS NOT NULL THEN jsonb_build_object(
                    'id', r.id, 'route_code', r.route_code, 'route_name', r.route_name
                ) ELSE NULL END
            ) AS item
        FROM public.drivers d
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        LEFT JOIN public.vehicles v ON v.id = d.assigned_vehicle_id
        LEFT JOIN LATERAL (
            SELECT r1.id, r1.route_code, r1.route_name
            FROM public.transport_routes r1
            WHERE r1.school_id = p_school_id AND (r1.driver_id = d.id OR (v.id IS NOT NULL AND r1.vehicle_id = v.id))
            ORDER BY CASE WHEN r1.driver_id = d.id THEN 0 ELSE 1 END, r1.updated_at DESC
            LIMIT 1
        ) r ON TRUE
        WHERE d.school_id = p_school_id
          AND (p_status IS NULL OR LOWER(d.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('name', 'full_name') THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('name', 'full_name') THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_code' THEN LOWER(COALESCE(d.driver_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_code' THEN LOWER(COALESCE(d.driver_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'phone' THEN LOWER(COALESCE(p.phone, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'phone' THEN LOWER(COALESCE(p.phone, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'license_no' THEN LOWER(COALESCE(d.license_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'license_no' THEN LOWER(COALESCE(d.license_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'license_type' THEN LOWER(COALESCE(d.license_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'license_type' THEN LOWER(COALESCE(d.license_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(d.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(d.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('assigned_vehicle', 'bus_number') THEN LOWER(COALESCE(v.bus_number, v.registration_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('assigned_vehicle', 'bus_number') THEN LOWER(COALESCE(v.bus_number, v.registration_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'experience_years' THEN COALESCE(d.experience_years, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'experience_years' THEN COALESCE(d.experience_years, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'license_expiry_date' THEN d.license_expiry_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'license_expiry_date' THEN d.license_expiry_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'joined_date' THEN d.joined_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'joined_date' THEN d.joined_date END DESC NULLS LAST,
            COALESCE(p.full_name, d.driver_code) ASC
    ) sub;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_driver_documents(uuid, uuid, text, text);
CREATE OR REPLACE FUNCTION public.fn_transport_list_driver_documents(
    p_school_id uuid,
    p_driver_id uuid DEFAULT NULL::uuid,
    p_document_type text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'expiry_date',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'expiry_date');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(dd.*) || jsonb_build_object(
                'drivers', jsonb_build_object(
                    'id', d.id,
                    'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                    'driver_code', d.driver_code,
                    'photo_url', p.avatar_url,
                    'phone', p.phone,
                    'status', d.status
                )
            ) AS item
        FROM public.driver_documents dd
        LEFT JOIN public.drivers d ON d.id = dd.driver_id
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        WHERE dd.school_id = p_school_id
          AND (p_driver_id IS NULL OR dd.driver_id = p_driver_id)
          AND (p_document_type IS NULL OR dd.document_type = p_document_type)
          AND (p_status IS NULL OR LOWER(dd.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'document_type' THEN LOWER(COALESCE(dd.document_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'document_type' THEN LOWER(COALESCE(dd.document_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('document_number', 'document_no') THEN LOWER(COALESCE(dd.document_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('document_number', 'document_no') THEN LOWER(COALESCE(dd.document_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(dd.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(dd.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('issue_date', 'issued_date') THEN dd.issued_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('issue_date', 'issued_date') THEN dd.issued_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'expiry_date' THEN dd.expiry_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'expiry_date' THEN dd.expiry_date END DESC NULLS LAST,
            dd.expiry_date ASC NULLS LAST, dd.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_driver_performance(uuid, uuid);
CREATE OR REPLACE FUNCTION public.fn_transport_list_driver_performance(
    p_school_id uuid,
    p_driver_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'updated_at',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'updated_at');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(dp.*) || jsonb_build_object(
                'vehicle_id', COALESCE(dp.vehicle_id, d.assigned_vehicle_id),
                'drivers', CASE WHEN d.id IS NOT NULL THEN jsonb_build_object(
                    'id', d.id,
                    'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                    'driver_code', d.driver_code,
                    'photo_url', p.avatar_url,
                    'phone', p.phone,
                    'status', d.status,
                    'assigned_vehicle_id', d.assigned_vehicle_id,
                    'transport_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object('id', v.id, 'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no), 'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)) ELSE NULL END,
                    'bus_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object('id', v.id, 'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no), 'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)) ELSE NULL END
                ) ELSE NULL END,
                'transport_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object('id', v.id, 'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no), 'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)) ELSE NULL END,
                'bus_routes', CASE WHEN v.id IS NOT NULL THEN jsonb_build_object('id', v.id, 'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no), 'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no)) ELSE NULL END
            ) AS item
        FROM public.driver_performance dp
        LEFT JOIN public.drivers d ON d.id = dp.driver_id
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        LEFT JOIN public.vehicles v ON v.id = COALESCE(dp.vehicle_id, d.assigned_vehicle_id)
        WHERE dp.school_id = p_school_id
          AND (p_driver_id IS NULL OR dp.driver_id = p_driver_id)
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'attendance_score' THEN COALESCE(dp.attendance_score, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'attendance_score' THEN COALESCE(dp.attendance_score, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'safety_score' THEN COALESCE(dp.safety_score, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'safety_score' THEN COALESCE(dp.safety_score, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'route_adherence_score' THEN COALESCE(dp.route_adherence_score, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'route_adherence_score' THEN COALESCE(dp.route_adherence_score, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'vehicle_care_score' THEN COALESCE(dp.vehicle_care_score, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'vehicle_care_score' THEN COALESCE(dp.vehicle_care_score, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'feedback_score' THEN COALESCE(dp.feedback_score, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'feedback_score' THEN COALESCE(dp.feedback_score, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'overall_score' THEN (COALESCE(dp.attendance_score, 0) + COALESCE(dp.safety_score, 0) + COALESCE(dp.route_adherence_score, 0) + COALESCE(dp.vehicle_care_score, 0) + COALESCE(dp.feedback_score, 0)) / 5.0 END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'overall_score' THEN (COALESCE(dp.attendance_score, 0) + COALESCE(dp.safety_score, 0) + COALESCE(dp.route_adherence_score, 0) + COALESCE(dp.vehicle_care_score, 0) + COALESCE(dp.feedback_score, 0)) / 5.0 END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'trips_completed' THEN COALESCE(dp.trips_completed, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'trips_completed' THEN COALESCE(dp.trips_completed, 0) END DESC NULLS LAST,
            dp.updated_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_driver_training(uuid, uuid, text);
CREATE OR REPLACE FUNCTION public.fn_transport_list_driver_training(
    p_school_id uuid,
    p_driver_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'start_date',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'start_date');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(dt.*) || jsonb_build_object(
                'drivers', CASE WHEN d.id IS NOT NULL THEN jsonb_build_object(
                    'id', d.id,
                    'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                    'driver_code', d.driver_code,
                    'photo_url', p.avatar_url,
                    'phone', p.phone,
                    'status', d.status
                ) ELSE NULL END
            ) AS item
        FROM public.driver_training dt
        LEFT JOIN public.drivers d ON d.id = dt.driver_id
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        WHERE dt.school_id = p_school_id
          AND (p_driver_id IS NULL OR dt.driver_id = p_driver_id)
          AND (p_status IS NULL OR LOWER(dt.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('training_program', 'training_title') THEN LOWER(COALESCE(dt.training_program, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('training_program', 'training_title') THEN LOWER(COALESCE(dt.training_program, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'training_type' THEN LOWER(COALESCE(dt.training_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'training_type' THEN LOWER(COALESCE(dt.training_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'provider' THEN LOWER(COALESCE(dt.provider, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'provider' THEN LOWER(COALESCE(dt.provider, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(dt.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(dt.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'start_date' THEN dt.start_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'start_date' THEN dt.start_date END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('next_due_date', 'due_date') THEN dt.next_due_date END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('next_due_date', 'due_date') THEN dt.next_due_date END DESC NULLS LAST,
            dt.start_date DESC NULLS LAST, dt.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_driver_violations(uuid, uuid, text, text);
CREATE OR REPLACE FUNCTION public.fn_transport_list_driver_violations(
    p_school_id uuid,
    p_driver_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_severity text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'date_time',
    p_sort_dir text DEFAULT 'DESC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'date_time');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_res jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(dv.*) || jsonb_build_object(
                'vehicle_id', COALESCE(dv.vehicle_id, d.assigned_vehicle_id),
                'drivers', CASE WHEN d.id IS NOT NULL THEN jsonb_build_object(
                    'id', d.id,
                    'name', COALESCE(p.full_name, 'Driver ' || d.driver_code),
                    'driver_code', d.driver_code,
                    'photo_url', p.avatar_url,
                    'phone', p.phone,
                    'status', d.status
                ) ELSE NULL END,
                'transport_routes', CASE WHEN COALESCE(v.id, r.id) IS NOT NULL THEN jsonb_build_object(
                    'id', COALESCE(v.id, r.id),
                    'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, r.route_code),
                    'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, r.route_name),
                    'route_name', r.route_name
                ) ELSE NULL END,
                'bus_routes', CASE WHEN COALESCE(v.id, r.id) IS NOT NULL THEN jsonb_build_object(
                    'id', COALESCE(v.id, r.id),
                    'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.vehicle_no, r.route_code),
                    'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, r.route_name)
                ) ELSE NULL END
            ) AS item
        FROM public.driver_violations dv
        LEFT JOIN public.drivers d ON d.id = dv.driver_id
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        LEFT JOIN public.vehicles v ON v.id = COALESCE(dv.vehicle_id, d.assigned_vehicle_id)
        LEFT JOIN public.transport_routes r ON r.id = dv.route_id
        WHERE dv.school_id = p_school_id
          AND (p_driver_id IS NULL OR dv.driver_id = p_driver_id)
          AND (p_status IS NULL OR LOWER(dv.status) = LOWER(p_status))
          AND (p_severity IS NULL OR LOWER(dv.severity) = LOWER(p_severity))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, d.driver_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'violation_type' THEN LOWER(COALESCE(dv.violation_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'violation_type' THEN LOWER(COALESCE(dv.violation_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'severity' THEN LOWER(COALESCE(dv.severity, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'severity' THEN LOWER(COALESCE(dv.severity, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(dv.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(dv.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'fine_amount' THEN COALESCE(dv.fine_amount, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'fine_amount' THEN COALESCE(dv.fine_amount, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('date_time', 'incident_date') THEN dv.date_time END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('date_time', 'incident_date') THEN dv.date_time END DESC NULLS LAST,
            dv.date_time DESC NULLS LAST, dv.created_at DESC
    ) sub;
    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_routes(uuid, text, text, text);
CREATE OR REPLACE FUNCTION public.fn_transport_list_routes(
    p_school_id uuid,
    p_status text DEFAULT NULL::text,
    p_area text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'route_code',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_res jsonb;
    v_s text := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_area text := NULLIF(LOWER(TRIM(COALESCE(p_area, ''))), '');
    v_stat text := NULLIF(LOWER(TRIM(COALESCE(p_status, ''))), '');
    v_sb text := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'route_code');
    v_sd text := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb)
    INTO v_res
    FROM (
        SELECT
            to_jsonb(r.*) || jsonb_build_object(
                'vehicle_id', COALESCE(r.vehicle_id, v.id),
                'bus_number', COALESCE(NULLIF(v.bus_number, ''), v.registration_no, v.vehicle_no),
                'registration_no', COALESCE(NULLIF(v.registration_no, ''), v.bus_number, v.vehicle_no),
                'bus_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'transport_routes', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'vehicles', CASE WHEN v.id IS NOT NULL THEN to_jsonb(v.*) ELSE NULL END,
                'driver_id', COALESCE(r.driver_id, d.id),
                'driver_name', COALESCE(p.full_name, v.driver_name),
                'drivers', CASE WHEN d.id IS NOT NULL THEN to_jsonb(d.*) || jsonb_build_object('name', p.full_name, 'phone', p.phone, 'email', p.email, 'photo_url', p.avatar_url) ELSE NULL END,
                'stops_count', sc.cnt,
                'students_assigned_count', stc.cnt,
                'type', COALESCE(r.route_type, 'Pickup & Drop')
            ) AS item
        FROM public.transport_routes r
        LEFT JOIN public.drivers d ON d.id = r.driver_id
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        LEFT JOIN public.vehicles v ON v.id = COALESCE(r.vehicle_id, d.assigned_vehicle_id) AND v.school_id = p_school_id
        CROSS JOIN LATERAL (
            SELECT COUNT(*)::int AS cnt FROM public.transport_route_stops s
            WHERE s.route_id = r.id AND COALESCE(s.status, 'Active') != 'Deleted'
        ) sc
        CROSS JOIN LATERAL (
            SELECT COUNT(*)::int AS cnt FROM public.student_transport st
            WHERE st.transport_route_id = r.id OR st.route_id = r.id
        ) stc
        WHERE r.school_id = p_school_id
          AND (v_stat IS NULL OR v_stat = 'all' OR LOWER(r.status) = v_stat)
          AND (v_area IS NULL OR v_area = 'all' OR LOWER(COALESCE(r.area_zone, '')) LIKE '%' || v_area || '%')
          AND (
              v_s IS NULL
              OR LOWER(COALESCE(r.route_code, '') || ' ' || COALESCE(r.route_name, '') || ' ' || COALESCE(r.area_zone, '') || ' ' || COALESCE(v.bus_number, v.registration_no, '') || ' ' || COALESCE(p.full_name, v.driver_name, '')) LIKE '%' || v_s || '%'
          )
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'route_code' THEN LOWER(COALESCE(r.route_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'route_code' THEN LOWER(COALESCE(r.route_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'route_name' THEN LOWER(COALESCE(r.route_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'route_name' THEN LOWER(COALESCE(r.route_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'area_zone' THEN LOWER(COALESCE(r.area_zone, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'area_zone' THEN LOWER(COALESCE(r.area_zone, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('route_type', 'type') THEN LOWER(COALESCE(r.route_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('route_type', 'type') THEN LOWER(COALESCE(r.route_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'bus_number' THEN LOWER(COALESCE(v.bus_number, v.registration_no, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'bus_number' THEN LOWER(COALESCE(v.bus_number, v.registration_no, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, v.driver_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'driver_name' THEN LOWER(COALESCE(p.full_name, v.driver_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(r.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(r.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'distance_km' THEN COALESCE(r.distance_km, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'distance_km' THEN COALESCE(r.distance_km, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'stops_count' THEN sc.cnt END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'stops_count' THEN sc.cnt END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('students_assigned_count', 'students_count') THEN stc.cnt END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('students_assigned_count', 'students_count') THEN stc.cnt END DESC NULLS LAST,
            COALESCE(r.route_code, r.route_name, '') ASC
    ) sub;

    RETURN v_res;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_transport_list_stops(uuid, uuid, text, text, text, boolean, integer, integer);
CREATE OR REPLACE FUNCTION public.fn_transport_list_stops(
    p_school_id uuid DEFAULT NULL::uuid,
    p_route_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_stop_type text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_include_deleted boolean DEFAULT false,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 20,
    p_sort_by text DEFAULT 'stop_order',
    p_sort_dir text DEFAULT 'ASC'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_school_id UUID := COALESCE(p_school_id, public.fn_transport_default_school_id());
    v_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_page_size INT := LEAST(500, GREATEST(1, COALESCE(p_page_size, 20)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_total INT := 0;
    v_stops JSONB := '[]'::jsonb;
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'stop_order');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    WITH enriched AS (
        SELECT
            s.*,
            COALESCE(NULLIF(s.stop_code, ''), 'ST-' || LPAD(COALESCE(s.stop_order, ROW_NUMBER() OVER (ORDER BY s.stop_order ASC))::TEXT, 3, '0')) AS computed_stop_code,
            COALESCE(v.id, dv.id) AS resolved_vehicle_id,
            COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, NULLIF(dv.registration_no, ''), dv.vehicle_no) AS bus_label,
            r.route_name,
            to_jsonb(r) AS route_json
        FROM public.transport_route_stops s
        LEFT JOIN public.transport_routes r ON r.id = s.route_id
        LEFT JOIN public.vehicles v ON v.id = r.vehicle_id
        LEFT JOIN public.drivers d ON d.id = r.driver_id
        LEFT JOIN public.vehicles dv ON dv.id = d.assigned_vehicle_id
        WHERE (v_school_id IS NULL OR s.school_id = v_school_id)
          AND (p_route_id IS NULL OR s.route_id = p_route_id)
          AND (
              (NULLIF(p_status, '') IS NOT NULL AND p_status <> 'All' AND s.status = p_status)
              OR ((NULLIF(p_status, '') IS NULL OR p_status = 'All') AND (COALESCE(p_include_deleted, FALSE) OR COALESCE(s.status, 'Active') <> 'Deleted'))
          )
          AND (NULLIF(p_stop_type, '') IS NULL OR p_stop_type = 'All' OR s.stop_type = p_stop_type)
    ),
    filtered AS (
        SELECT * FROM enriched e
        WHERE v_search IS NULL
           OR LOWER(COALESCE(e.computed_stop_code, '')) LIKE '%' || v_search || '%'
           OR LOWER(COALESCE(e.stop_name, '')) LIKE '%' || v_search || '%'
           OR LOWER(COALESCE(e.route_name, '')) LIKE '%' || v_search || '%'
    )
    SELECT COUNT(*)::INT INTO v_total FROM filtered;

    WITH enriched AS (
        SELECT
            s.*,
            COALESCE(NULLIF(s.stop_code, ''), 'ST-' || LPAD(COALESCE(s.stop_order, ROW_NUMBER() OVER (ORDER BY s.stop_order ASC))::TEXT, 3, '0')) AS computed_stop_code,
            COALESCE(v.id, dv.id) AS resolved_vehicle_id,
            COALESCE(NULLIF(v.registration_no, ''), v.vehicle_no, NULLIF(dv.registration_no, ''), dv.vehicle_no) AS bus_label,
            r.route_name,
            to_jsonb(r) AS route_json
        FROM public.transport_route_stops s
        LEFT JOIN public.transport_routes r ON r.id = s.route_id
        LEFT JOIN public.vehicles v ON v.id = r.vehicle_id
        LEFT JOIN public.drivers d ON d.id = r.driver_id
        LEFT JOIN public.vehicles dv ON dv.id = d.assigned_vehicle_id
        WHERE (v_school_id IS NULL OR s.school_id = v_school_id)
          AND (p_route_id IS NULL OR s.route_id = p_route_id)
          AND (
              (NULLIF(p_status, '') IS NOT NULL AND p_status <> 'All' AND s.status = p_status)
              OR ((NULLIF(p_status, '') IS NULL OR p_status = 'All') AND (COALESCE(p_include_deleted, FALSE) OR COALESCE(s.status, 'Active') <> 'Deleted'))
          )
          AND (NULLIF(p_stop_type, '') IS NULL OR p_stop_type = 'All' OR s.stop_type = p_stop_type)
    ),
    filtered AS (
        SELECT * FROM enriched e
        WHERE v_search IS NULL
           OR LOWER(COALESCE(e.computed_stop_code, '')) LIKE '%' || v_search || '%'
           OR LOWER(COALESCE(e.stop_name, '')) LIKE '%' || v_search || '%'
           OR LOWER(COALESCE(e.route_name, '')) LIKE '%' || v_search || '%'
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'stop_code' THEN LOWER(COALESCE(e.computed_stop_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'stop_code' THEN LOWER(COALESCE(e.computed_stop_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'stop_name' THEN LOWER(COALESCE(e.stop_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'stop_name' THEN LOWER(COALESCE(e.stop_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'route_name' THEN LOWER(COALESCE(e.route_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'route_name' THEN LOWER(COALESCE(e.route_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'stop_type' THEN LOWER(COALESCE(e.stop_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'stop_type' THEN LOWER(COALESCE(e.stop_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(e.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(e.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'estimated_arrival' THEN e.estimated_arrival END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'estimated_arrival' THEN e.estimated_arrival END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'stop_order' THEN COALESCE(e.stop_order, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'stop_order' THEN COALESCE(e.stop_order, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'travel_time_mins' THEN COALESCE(e.travel_time_mins, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'travel_time_mins' THEN COALESCE(e.travel_time_mins, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'distance_from_prev_km' THEN COALESCE(e.distance_from_prev_km, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'distance_from_prev_km' THEN COALESCE(e.distance_from_prev_km, 0) END DESC NULLS LAST,
            e.stop_order ASC, e.created_at ASC
        LIMIT v_page_size OFFSET v_offset
    )
    SELECT COALESCE(jsonb_agg(
        (to_jsonb(f) - 'route_json' - 'computed_stop_code' - 'resolved_vehicle_id' - 'bus_label' - 'route_name') || jsonb_build_object(
            'stop_code', f.computed_stop_code,
            'assigned_bus', COALESCE(f.bus_label, 'Unassigned'),
            'transport_routes', CASE WHEN f.route_json IS NOT NULL THEN f.route_json || jsonb_build_object(
                'assigned_bus', COALESCE(f.bus_label, 'Unassigned'),
                'bus_number', COALESCE(f.bus_label, 'Unassigned'),
                'vehicle_id', f.resolved_vehicle_id
            ) ELSE NULL END
        )
    ), '[]'::jsonb)
    INTO v_stops
    FROM filtered f;

    RETURN jsonb_build_object(
        'stops', v_stops,
        'total', v_total,
        'page', v_page,
        'page_size', v_page_size,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_page_size)::INT)
    );
END;
$function$;
