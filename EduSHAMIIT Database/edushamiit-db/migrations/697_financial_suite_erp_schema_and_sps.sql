-- Migration 697: Institutional Financial Suite Schema & Cross-Module Stored Procedures
-- Unifies Student Fees, Hostel Billing, Staff Payroll, Fleet Expenses, Campus Utilities/Maintenance,
-- Inventory Procurement & Sales, Library Fines, Departmental Budgets, General Vouchers, and Multi-Year P&L.

-- ============================================================================
-- 1. TABLES FOR GENERAL VOUCHERS & DEPARTMENT BUDGETS
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.finance_manual_entries (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id uuid NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    entry_type text NOT NULL CHECK (entry_type IN ('Income', 'Expense')),
    category text NOT NULL,
    department text NOT NULL DEFAULT 'General Administration',
    academic_year text NOT NULL DEFAULT '2026-27',
    title text NOT NULL,
    description text,
    amount numeric(14,2) NOT NULL CHECK (amount > 0),
    tax_amount numeric(14,2) NOT NULL DEFAULT 0 CHECK (tax_amount >= 0),
    payment_method text NOT NULL DEFAULT 'Bank Transfer',
    reference_no text,
    vendor_or_party text,
    entry_date date NOT NULL DEFAULT CURRENT_DATE,
    status text NOT NULL DEFAULT 'Posted' CHECK (status IN ('Posted', 'Approved', 'Pending', 'Cancelled')),
    is_capex boolean NOT NULL DEFAULT false,
    created_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at timestamp with time zone NOT NULL DEFAULT now(),
    updated_at timestamp with time zone NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_finance_manual_school_date
    ON public.finance_manual_entries (school_id, entry_date DESC);
CREATE INDEX IF NOT EXISTS idx_finance_manual_school_ay
    ON public.finance_manual_entries (school_id, academic_year);
CREATE INDEX IF NOT EXISTS idx_finance_manual_school_type
    ON public.finance_manual_entries (school_id, entry_type, status);

CREATE TABLE IF NOT EXISTS public.finance_budgets (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id uuid NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    academic_year text NOT NULL,
    department text NOT NULL,
    budget_type text NOT NULL DEFAULT 'Expense' CHECK (budget_type IN ('Expense', 'Revenue')),
    allocated_amount numeric(14,2) NOT NULL CHECK (allocated_amount >= 0),
    alert_threshold_pct integer NOT NULL DEFAULT 85 CHECK (alert_threshold_pct BETWEEN 50 AND 100),
    notes text,
    status text NOT NULL DEFAULT 'Active' CHECK (status IN ('Active', 'Archived')),
    created_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at timestamp with time zone NOT NULL DEFAULT now(),
    updated_at timestamp with time zone NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_finance_budgets_school_ay_dept
    ON public.finance_budgets (school_id, academic_year, LOWER(department), budget_type);

CREATE INDEX IF NOT EXISTS idx_finance_budgets_school_ay
    ON public.finance_budgets (school_id, academic_year);

ALTER TABLE public.finance_manual_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.finance_budgets ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies WHERE tablename = 'finance_manual_entries' AND policyname = 'service_role_all_finance_manual'
    ) THEN
        CREATE POLICY service_role_all_finance_manual ON public.finance_manual_entries
            TO service_role USING (true) WITH CHECK (true);
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies WHERE tablename = 'finance_budgets' AND policyname = 'service_role_all_finance_budgets'
    ) THEN
        CREATE POLICY service_role_all_finance_budgets ON public.finance_budgets
            TO service_role USING (true) WITH CHECK (true);
    END IF;
END $$;

-- ============================================================================
-- 2. ACADEMIC YEAR HELPER FUNCTIONS
-- ============================================================================

CREATE OR REPLACE FUNCTION public._fn_finance_date_to_ay(p_dt date)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
AS $function$
DECLARE
    v_yr int;
    v_mo int;
    v_start_yr int;
BEGIN
    IF p_dt IS NULL THEN
        RETURN NULL;
    END IF;
    v_yr := EXTRACT(YEAR FROM p_dt)::int;
    v_mo := EXTRACT(MONTH FROM p_dt)::int;
    IF v_mo >= 4 THEN
        v_start_yr := v_yr;
    ELSE
        v_start_yr := v_yr - 1;
    END IF;
    RETURN v_start_yr::text || '-' || LPAD(((v_start_yr + 1) % 100)::text, 2, '0');
END;
$function$;

CREATE OR REPLACE FUNCTION public._fn_finance_ay_start(p_ay text)
RETURNS date
LANGUAGE plpgsql
IMMUTABLE
AS $function$
DECLARE
    v_yr int;
BEGIN
    IF p_ay IS NULL OR p_ay = 'All' OR p_ay !~ '^\d{4}-\d{2}$' THEN
        RETURN NULL;
    END IF;
    v_yr := SUBSTRING(p_ay FROM 1 FOR 4)::int;
    RETURN make_date(v_yr, 4, 1);
END;
$function$;

CREATE OR REPLACE FUNCTION public._fn_finance_ay_end(p_ay text)
RETURNS date
LANGUAGE plpgsql
IMMUTABLE
AS $function$
DECLARE
    v_yr int;
BEGIN
    IF p_ay IS NULL OR p_ay = 'All' OR p_ay !~ '^\d{4}-\d{2}$' THEN
        RETURN NULL;
    END IF;
    v_yr := SUBSTRING(p_ay FROM 1 FOR 4)::int;
    RETURN make_date(v_yr + 1, 3, 31);
END;
$function$;

-- ============================================================================
-- 3. EXECUTIVE FINANCIAL OVERVIEW, MULTI-YEAR P&L & INSIGHTS
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_finance_get_executive_overview(
    p_school_id uuid,
    p_academic_year text DEFAULT 'All',
    p_from_date date DEFAULT NULL,
    p_to_date date DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_ay text := COALESCE(NULLIF(TRIM(COALESCE(p_academic_year, '')), ''), 'All');
    v_eff_from date := COALESCE(p_from_date, public._fn_finance_ay_start(v_ay));
    v_eff_to date := COALESCE(p_to_date, public._fn_finance_ay_end(v_ay));

    -- Realized Revenue Streams (Cash Collected)
    v_tuition_collected numeric := 0;
    v_transport_fee_collected numeric := 0;
    v_other_student_fee_collected numeric := 0;
    v_fee_refunds numeric := 0;
    v_hostel_collected numeric := 0;
    v_hostel_deposits_retained numeric := 0;
    v_hostel_refunds numeric := 0;
    v_library_fines_collected numeric := 0;
    v_inv_sales_collected numeric := 0;
    v_inv_sales_invoiced numeric := 0;
    v_manual_income numeric := 0;

    -- Billed & Receivables
    v_student_fee_billed numeric := 0;
    v_student_fee_pending numeric := 0;
    v_student_concessions numeric := 0;
    v_hostel_billed numeric := 0;
    v_hostel_pending numeric := 0;
    v_inv_sales_pending numeric := 0;

    -- Realized Expenses & Payables
    v_payroll_paid numeric := 0;
    v_payroll_pending numeric := 0;
    v_salary_advances_outstanding numeric := 0;
    v_inv_po_spend numeric := 0;
    v_inv_po_pending numeric := 0;
    v_fleet_maint_spend numeric := 0;
    v_fleet_fuel_spend numeric := 0;
    v_utilities_paid numeric := 0;
    v_utilities_pending numeric := 0;
    v_campus_maint_spend numeric := 0;
    v_hostel_maint_spend numeric := 0;
    v_manual_opex numeric := 0;
    v_manual_capex numeric := 0;

    -- Rollups
    v_total_revenue numeric := 0;
    v_total_invoiced_revenue numeric := 0;
    v_total_expenses numeric := 0;
    v_net_profit numeric := 0;
    v_net_margin_pct numeric := 0;
    v_receivables_total numeric := 0;
    v_payables_total numeric := 0;
    v_collection_rate_pct numeric := 0;
    v_payroll_ratio_pct numeric := 0;

    v_academic_years jsonb;
    v_monthly_trend jsonb;
    v_revenue_breakdown jsonb;
    v_expense_breakdown jsonb;
    v_pnl_statement jsonb;
    v_ay_comparison jsonb;
    v_receivables_aging jsonb;
    v_dept_budgets jsonb;
    v_profit_insights jsonb := '[]'::jsonb;
    v_budget_ay text;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;

    -- Discover all academic years present across institute data
    SELECT COALESCE(jsonb_agg(ay ORDER BY ay DESC), '["2026-27"]'::jsonb)
    INTO v_academic_years
    FROM (
        SELECT DISTINCT academic_year AS ay FROM public.student_fee_invoices WHERE school_id = p_school_id AND academic_year IS NOT NULL
        UNION
        SELECT DISTINCT academic_year FROM public.hostel_invoices WHERE school_id = p_school_id AND deleted_at IS NULL AND academic_year IS NOT NULL
        UNION
        SELECT DISTINCT public._fn_finance_date_to_ay(COALESCE(payment_date, created_at)::date) FROM public.student_fee_payments WHERE school_id = p_school_id
        UNION
        SELECT DISTINCT public._fn_finance_date_to_ay(paid_at::date) FROM public.hostel_payments WHERE school_id = p_school_id
        UNION
        SELECT DISTINCT public._fn_finance_date_to_ay(make_date(year, GREATEST(1, LEAST(12, month)), 1)) FROM public.staff_salary_payouts WHERE school_id = p_school_id AND year IS NOT NULL AND month IS NOT NULL
        UNION
        SELECT DISTINCT public._fn_finance_date_to_ay(order_date) FROM public.inventory_purchase_orders WHERE school_id = p_school_id AND order_date IS NOT NULL
        UNION
        SELECT DISTINCT public._fn_finance_date_to_ay(order_date) FROM public.inventory_sales_orders WHERE school_id = p_school_id AND order_date IS NOT NULL
        UNION
        SELECT DISTINCT academic_year FROM public.finance_manual_entries WHERE school_id = p_school_id
        UNION
        SELECT DISTINCT academic_year FROM public.finance_budgets WHERE school_id = p_school_id
        UNION
        SELECT public._fn_finance_date_to_ay(CURRENT_DATE)
    ) sub
    WHERE ay IS NOT NULL AND TRIM(ay) <> '';

    -- Student Fee Payments grouped by fee_type
    SELECT
        COALESCE(SUM(CASE WHEN COALESCE(sfi.fee_type, 'Tuition Fee') ILIKE '%tuition%' THEN sfp.amount_paid ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN COALESCE(sfi.fee_type, '') ILIKE '%transport%' THEN sfp.amount_paid ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN COALESCE(sfi.fee_type, 'Tuition Fee') NOT ILIKE '%tuition%' AND COALESCE(sfi.fee_type, '') NOT ILIKE '%transport%' THEN sfp.amount_paid ELSE 0 END), 0)
    INTO v_tuition_collected, v_transport_fee_collected, v_other_student_fee_collected
    FROM public.student_fee_payments sfp
    LEFT JOIN public.student_fee_invoices sfi ON sfi.id = sfp.invoice_id
    WHERE sfp.school_id = p_school_id
      AND UPPER(COALESCE(sfp.status, '')) IN ('SUCCESS', 'COMPLETED', 'PAID')
      AND (v_eff_from IS NULL OR COALESCE(sfp.payment_date, sfp.created_at)::date >= v_eff_from)
      AND (v_eff_to IS NULL OR COALESCE(sfp.payment_date, sfp.created_at)::date <= v_eff_to);

    SELECT COALESCE(SUM(r.amount), 0)
    INTO v_fee_refunds
    FROM public.student_fee_refunds r
    WHERE r.school_id = p_school_id
      AND UPPER(COALESCE(r.status, 'COMPLETED')) NOT IN ('REJECTED', 'CANCELLED', 'FAILED')
      AND (v_eff_from IS NULL OR r.created_at::date >= v_eff_from)
      AND (v_eff_to IS NULL OR r.created_at::date <= v_eff_to);

    -- Student Fee Invoices (Billed, Pending, Concessions)
    SELECT
        COALESCE(SUM(sfi.total_billed), 0),
        COALESCE(SUM(GREATEST(0, COALESCE(sfi.balance_amount, 0))), 0),
        COALESCE(SUM(COALESCE(sfi.concession_amount, 0)), 0)
    INTO v_student_fee_billed, v_student_fee_pending, v_student_concessions
    FROM public.student_fee_invoices sfi
    WHERE sfi.school_id = p_school_id
      AND UPPER(COALESCE(sfi.status, '')) <> 'CANCELLED'
      AND (
          (v_ay <> 'All' AND sfi.academic_year = v_ay AND p_from_date IS NULL AND p_to_date IS NULL)
          OR (
              (p_from_date IS NOT NULL OR p_to_date IS NOT NULL OR v_ay = 'All' OR sfi.academic_year IS NULL)
              AND (v_eff_from IS NULL OR COALESCE(sfi.billing_date, sfi.created_at::date) >= v_eff_from)
              AND (v_eff_to IS NULL OR COALESCE(sfi.billing_date, sfi.created_at::date) <= v_eff_to)
          )
      );

    -- Hostel Payments, Deposits, Refunds & Invoices
    SELECT COALESCE(SUM(hp.amount), 0)
    INTO v_hostel_collected
    FROM public.hostel_payments hp
    WHERE hp.school_id = p_school_id
      AND UPPER(COALESCE(hp.status, '')) IN ('COMPLETED', 'SUCCESS', 'PAID')
      AND (v_eff_from IS NULL OR COALESCE(hp.paid_at, hp.created_at)::date >= v_eff_from)
      AND (v_eff_to IS NULL OR COALESCE(hp.paid_at, hp.created_at)::date <= v_eff_to);

    SELECT COALESCE(SUM(GREATEST(0, COALESCE(hsd.paid_amount, 0) - COALESCE(hsd.refunded_amount, 0))), 0)
    INTO v_hostel_deposits_retained
    FROM public.hostel_security_deposits hsd
    WHERE hsd.school_id = p_school_id
      AND (v_eff_from IS NULL OR hsd.created_at::date >= v_eff_from)
      AND (v_eff_to IS NULL OR hsd.created_at::date <= v_eff_to);

    SELECT COALESCE(SUM(hrr.amount), 0)
    INTO v_hostel_refunds
    FROM public.hostel_refund_requests hrr
    WHERE hrr.school_id = p_school_id
      AND UPPER(COALESCE(hrr.status, '')) IN ('APPROVED', 'PROCESSED', 'COMPLETED')
      AND (v_eff_from IS NULL OR COALESCE(hrr.processed_at, hrr.created_at)::date >= v_eff_from)
      AND (v_eff_to IS NULL OR COALESCE(hrr.processed_at, hrr.created_at)::date <= v_eff_to);

    SELECT
        COALESCE(SUM(hi.net_amount), 0),
        COALESCE(SUM(GREATEST(0, COALESCE(hi.balance_amount, 0))), 0)
    INTO v_hostel_billed, v_hostel_pending
    FROM public.hostel_invoices hi
    WHERE hi.school_id = p_school_id
      AND hi.deleted_at IS NULL
      AND UPPER(COALESCE(hi.status, '')) <> 'CANCELLED'
      AND (
          (v_ay <> 'All' AND hi.academic_year = v_ay AND p_from_date IS NULL AND p_to_date IS NULL)
          OR (
              (p_from_date IS NOT NULL OR p_to_date IS NOT NULL OR v_ay = 'All' OR hi.academic_year IS NULL)
              AND (v_eff_from IS NULL OR COALESCE(hi.invoice_date, hi.created_at::date) >= v_eff_from)
              AND (v_eff_to IS NULL OR COALESCE(hi.invoice_date, hi.created_at::date) <= v_eff_to)
          )
      );

    -- Library Fine Payments
    SELECT COALESCE(SUM(lfp.amount_paid), 0)
    INTO v_library_fines_collected
    FROM public.library_fine_payments lfp
    WHERE lfp.school_id = p_school_id
      AND (v_eff_from IS NULL OR lfp.created_at::date >= v_eff_from)
      AND (v_eff_to IS NULL OR lfp.created_at::date <= v_eff_to);

    -- Inventory Sales Orders (Cash Collected vs Invoiced Sales Value)
    SELECT
        COALESCE(SUM(COALESCE(iso.paid_amount, 0)), 0),
        COALESCE(SUM(COALESCE(iso.total_amount, 0)), 0),
        COALESCE(SUM(GREATEST(0, COALESCE(iso.total_amount, 0) - COALESCE(iso.paid_amount, 0))), 0)
    INTO v_inv_sales_collected, v_inv_sales_invoiced, v_inv_sales_pending
    FROM public.inventory_sales_orders iso
    WHERE iso.school_id = p_school_id
      AND LOWER(COALESCE(iso.status, '')) <> 'cancelled'
      AND (v_eff_from IS NULL OR COALESCE(iso.order_date, iso.created_at::date) >= v_eff_from)
      AND (v_eff_to IS NULL OR COALESCE(iso.order_date, iso.created_at::date) <= v_eff_to);

    -- General Manual Vouchers (Income & OpEx/CapEx)
    SELECT
        COALESCE(SUM(CASE WHEN e.entry_type = 'Income' THEN e.amount + COALESCE(e.tax_amount, 0) ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN e.entry_type = 'Expense' AND NOT e.is_capex THEN e.amount + COALESCE(e.tax_amount, 0) ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN e.entry_type = 'Expense' AND e.is_capex THEN e.amount + COALESCE(e.tax_amount, 0) ELSE 0 END), 0)
    INTO v_manual_income, v_manual_opex, v_manual_capex
    FROM public.finance_manual_entries e
    WHERE e.school_id = p_school_id
      AND e.status IN ('Posted', 'Approved')
      AND (v_eff_from IS NULL OR e.entry_date >= v_eff_from)
      AND (v_eff_to IS NULL OR e.entry_date <= v_eff_to);

    -- Staff Salary Payouts (Paid vs Pending/On Hold) & Advances
    SELECT
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(sp.payment_status, '')) = 'paid' THEN sp.net_pay ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(sp.payment_status, '')) <> 'paid' THEN sp.net_pay ELSE 0 END), 0)
    INTO v_payroll_paid, v_payroll_pending
    FROM public.staff_salary_payouts sp
    WHERE sp.school_id = p_school_id
      AND (v_eff_from IS NULL OR COALESCE(sp.payment_date::date, make_date(sp.year, GREATEST(1, LEAST(12, sp.month)), 1)) >= v_eff_from)
      AND (v_eff_to IS NULL OR COALESCE(sp.payment_date::date, make_date(sp.year, GREATEST(1, LEAST(12, sp.month)), 1)) <= v_eff_to);

    SELECT COALESCE(SUM(GREATEST(0, COALESCE(sa.amount, 0) - COALESCE(sa.amount_repaid, 0))), 0)
    INTO v_salary_advances_outstanding
    FROM public.staff_salary_advances sa
    WHERE sa.school_id = p_school_id
      AND LOWER(COALESCE(sa.status, '')) IN ('disbursed', 'approved', 'active')
      AND (v_eff_from IS NULL OR COALESCE(sa.disbursed_at, sa.created_at)::date >= v_eff_from)
      AND (v_eff_to IS NULL OR COALESCE(sa.disbursed_at, sa.created_at)::date <= v_eff_to);

    -- Inventory Purchase Orders
    SELECT
        COALESCE(SUM(po.total_amount), 0),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(po.status, '')) IN ('pending', 'partial') THEN po.total_amount ELSE 0 END), 0)
    INTO v_inv_po_spend, v_inv_po_pending
    FROM public.inventory_purchase_orders po
    WHERE po.school_id = p_school_id
      AND LOWER(COALESCE(po.status, '')) <> 'cancelled'
      AND (v_eff_from IS NULL OR COALESCE(po.order_date, po.created_at::date) >= v_eff_from)
      AND (v_eff_to IS NULL OR COALESCE(po.order_date, po.created_at::date) <= v_eff_to);

    -- Fleet Maintenance & Fuel
    SELECT COALESCE(SUM(COALESCE(vm.cost, 0)), 0)
    INTO v_fleet_maint_spend
    FROM public.vehicle_maintenance vm
    WHERE vm.school_id = p_school_id
      AND LOWER(COALESCE(vm.status, '')) <> 'cancelled'
      AND (v_eff_from IS NULL OR COALESCE(vm.service_date, vm.created_at::date) >= v_eff_from)
      AND (v_eff_to IS NULL OR COALESCE(vm.service_date, vm.created_at::date) <= v_eff_to);

    SELECT COALESCE(SUM(COALESCE(vf.total_cost, 0)), 0)
    INTO v_fleet_fuel_spend
    FROM public.vehicle_fuel_logs vf
    WHERE vf.school_id = p_school_id
      AND (v_eff_from IS NULL OR COALESCE(vf.filled_at, vf.created_at::date) >= v_eff_from)
      AND (v_eff_to IS NULL OR COALESCE(vf.filled_at, vf.created_at::date) <= v_eff_to);

    -- Campus Utilities Bills (Paid vs Pending)
    SELECT
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(ub.status, '')) = 'paid' THEN COALESCE(ub.amount_inr, 0) ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(ub.status, '')) <> 'paid' THEN COALESCE(ub.amount_inr, 0) ELSE 0 END), 0)
    INTO v_utilities_paid, v_utilities_pending
    FROM public.campus_utility_bills ub
    WHERE ub.school_id = p_school_id
      AND (v_eff_from IS NULL OR COALESCE(ub.billing_period_end, ub.due_date, ub.created_at::date) >= v_eff_from)
      AND (v_eff_to IS NULL OR COALESCE(ub.billing_period_end, ub.due_date, ub.created_at::date) <= v_eff_to);

    -- Campus & Hostel Maintenance Costs
    SELECT COALESCE(SUM(COALESCE(mr.actual_cost, mr.estimated_cost, 0)), 0)
    INTO v_campus_maint_spend
    FROM public.maintenance_requests mr
    WHERE mr.school_id = p_school_id
      AND mr.deleted_at IS NULL
      AND LOWER(COALESCE(mr.status, '')) <> 'cancelled'
      AND (v_eff_from IS NULL OR COALESCE(mr.resolved_at, mr.created_at)::date >= v_eff_from)
      AND (v_eff_to IS NULL OR COALESCE(mr.resolved_at, mr.created_at)::date <= v_eff_to);

    SELECT COALESCE(SUM(COALESCE(hm.actual_cost, hm.estimated_cost, 0)), 0)
    INTO v_hostel_maint_spend
    FROM public.hostel_maintenance_tickets hm
    WHERE hm.school_id = p_school_id
      AND hm.deleted_at IS NULL
      AND LOWER(COALESCE(hm.status, '')) <> 'cancelled'
      AND (v_eff_from IS NULL OR COALESCE(hm.resolved_at, hm.created_at)::date >= v_eff_from)
      AND (v_eff_to IS NULL OR COALESCE(hm.resolved_at, hm.created_at)::date <= v_eff_to);

    -- Totals
    v_total_revenue := GREATEST(0,
        v_tuition_collected + v_transport_fee_collected + v_other_student_fee_collected
        - v_fee_refunds
        + v_hostel_collected - v_hostel_refunds
        + v_library_fines_collected
        + v_inv_sales_collected
        + v_manual_income
    );

    v_total_invoiced_revenue := GREATEST(0,
        v_student_fee_billed + v_hostel_billed + v_inv_sales_invoiced + v_library_fines_collected + v_manual_income
        - v_fee_refunds - v_hostel_refunds
    );

    -- Include all recognized institutional expenses (paid payroll + pending utility bills/POs committed + fleet + maintenance + manual)
    v_total_expenses := (
        v_payroll_paid + v_payroll_pending
        + v_inv_po_spend
        + v_fleet_maint_spend + v_fleet_fuel_spend
        + v_utilities_paid + v_utilities_pending
        + v_campus_maint_spend + v_hostel_maint_spend
        + v_manual_opex + v_manual_capex
    );

    v_net_profit := v_total_revenue - v_total_expenses;
    v_net_margin_pct := CASE WHEN v_total_revenue > 0 THEN ROUND((v_net_profit / v_total_revenue) * 100.0, 2) ELSE 0 END;

    v_receivables_total := v_student_fee_pending + v_hostel_pending + v_inv_sales_pending;
    v_payables_total := v_payroll_pending + v_utilities_pending + v_inv_po_pending;

    v_collection_rate_pct := CASE
        WHEN (v_student_fee_billed + v_hostel_billed) > 0 THEN
            ROUND(((v_tuition_collected + v_transport_fee_collected + v_other_student_fee_collected + v_hostel_collected) / (v_student_fee_billed + v_hostel_billed)) * 100.0, 1)
        ELSE 0
    END;

    v_payroll_ratio_pct := CASE
        WHEN v_total_expenses > 0 THEN ROUND(((v_payroll_paid + v_payroll_pending) / v_total_expenses) * 100.0, 1)
        ELSE 0
    END;

    -- Monthly Cashflow & Profit/Loss Series
    WITH all_flows AS (
        SELECT
            to_char(COALESCE(sfp.payment_date, sfp.created_at), 'YYYY-MM') AS ym,
            sfp.amount_paid AS rev,
            0::numeric AS exp,
            sfp.amount_paid AS fee_rev,
            0::numeric AS hostel_rev,
            0::numeric AS payroll_exp,
            0::numeric AS ops_exp
        FROM public.student_fee_payments sfp
        WHERE sfp.school_id = p_school_id
          AND UPPER(COALESCE(sfp.status, '')) IN ('SUCCESS', 'COMPLETED', 'PAID')
          AND (v_eff_from IS NULL OR COALESCE(sfp.payment_date, sfp.created_at)::date >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(sfp.payment_date, sfp.created_at)::date <= v_eff_to)

        UNION ALL
        SELECT
            to_char(COALESCE(hp.paid_at, hp.created_at), 'YYYY-MM'),
            hp.amount, 0, 0, hp.amount, 0, 0
        FROM public.hostel_payments hp
        WHERE hp.school_id = p_school_id
          AND UPPER(COALESCE(hp.status, '')) IN ('COMPLETED', 'SUCCESS', 'PAID')
          AND (v_eff_from IS NULL OR COALESCE(hp.paid_at, hp.created_at)::date >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(hp.paid_at, hp.created_at)::date <= v_eff_to)

        UNION ALL
        SELECT
            to_char(COALESCE(iso.order_date, iso.created_at::date), 'YYYY-MM'),
            COALESCE(iso.paid_amount, 0), 0, 0, 0, 0, 0
        FROM public.inventory_sales_orders iso
        WHERE iso.school_id = p_school_id
          AND COALESCE(iso.paid_amount, 0) > 0
          AND LOWER(COALESCE(iso.status, '')) <> 'cancelled'
          AND (v_eff_from IS NULL OR COALESCE(iso.order_date, iso.created_at::date) >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(iso.order_date, iso.created_at::date) <= v_eff_to)

        UNION ALL
        SELECT
            to_char(lfp.created_at, 'YYYY-MM'),
            lfp.amount_paid, 0, 0, 0, 0, 0
        FROM public.library_fine_payments lfp
        WHERE lfp.school_id = p_school_id
          AND (v_eff_from IS NULL OR lfp.created_at::date >= v_eff_from)
          AND (v_eff_to IS NULL OR lfp.created_at::date <= v_eff_to)

        UNION ALL
        SELECT
            sp.year::text || '-' || LPAD(GREATEST(1, LEAST(12, sp.month))::text, 2, '0'),
            0, sp.net_pay, 0, 0, sp.net_pay, 0
        FROM public.staff_salary_payouts sp
        WHERE sp.school_id = p_school_id
          AND sp.year IS NOT NULL AND sp.month IS NOT NULL
          AND (v_eff_from IS NULL OR COALESCE(sp.payment_date::date, make_date(sp.year, GREATEST(1, LEAST(12, sp.month)), 1)) >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(sp.payment_date::date, make_date(sp.year, GREATEST(1, LEAST(12, sp.month)), 1)) <= v_eff_to)

        UNION ALL
        SELECT
            to_char(COALESCE(po.order_date, po.created_at::date), 'YYYY-MM'),
            0, po.total_amount, 0, 0, 0, po.total_amount
        FROM public.inventory_purchase_orders po
        WHERE po.school_id = p_school_id
          AND LOWER(COALESCE(po.status, '')) <> 'cancelled'
          AND (v_eff_from IS NULL OR COALESCE(po.order_date, po.created_at::date) >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(po.order_date, po.created_at::date) <= v_eff_to)

        UNION ALL
        SELECT
            to_char(COALESCE(vm.service_date, vm.created_at::date), 'YYYY-MM'),
            0, COALESCE(vm.cost, 0), 0, 0, 0, COALESCE(vm.cost, 0)
        FROM public.vehicle_maintenance vm
        WHERE vm.school_id = p_school_id
          AND LOWER(COALESCE(vm.status, '')) <> 'cancelled'
          AND (v_eff_from IS NULL OR COALESCE(vm.service_date, vm.created_at::date) >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(vm.service_date, vm.created_at::date) <= v_eff_to)

        UNION ALL
        SELECT
            to_char(COALESCE(vf.filled_at, vf.created_at::date), 'YYYY-MM'),
            0, COALESCE(vf.total_cost, 0), 0, 0, 0, COALESCE(vf.total_cost, 0)
        FROM public.vehicle_fuel_logs vf
        WHERE vf.school_id = p_school_id
          AND (v_eff_from IS NULL OR COALESCE(vf.filled_at, vf.created_at::date) >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(vf.filled_at, vf.created_at::date) <= v_eff_to)

        UNION ALL
        SELECT
            to_char(COALESCE(ub.billing_period_end, ub.due_date, ub.created_at::date), 'YYYY-MM'),
            0, COALESCE(ub.amount_inr, 0), 0, 0, 0, COALESCE(ub.amount_inr, 0)
        FROM public.campus_utility_bills ub
        WHERE ub.school_id = p_school_id
          AND (v_eff_from IS NULL OR COALESCE(ub.billing_period_end, ub.due_date, ub.created_at::date) >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(ub.billing_period_end, ub.due_date, ub.created_at::date) <= v_eff_to)

        UNION ALL
        SELECT
            to_char(COALESCE(mr.resolved_at, mr.created_at), 'YYYY-MM'),
            0, COALESCE(mr.actual_cost, mr.estimated_cost, 0), 0, 0, 0, COALESCE(mr.actual_cost, mr.estimated_cost, 0)
        FROM public.maintenance_requests mr
        WHERE mr.school_id = p_school_id AND mr.deleted_at IS NULL AND COALESCE(mr.actual_cost, mr.estimated_cost, 0) > 0
          AND (v_eff_from IS NULL OR COALESCE(mr.resolved_at, mr.created_at)::date >= v_eff_from)
          AND (v_eff_to IS NULL OR COALESCE(mr.resolved_at, mr.created_at)::date <= v_eff_to)

        UNION ALL
        SELECT
            to_char(e.entry_date, 'YYYY-MM'),
            CASE WHEN e.entry_type = 'Income' THEN e.amount + COALESCE(e.tax_amount, 0) ELSE 0 END,
            CASE WHEN e.entry_type = 'Expense' THEN e.amount + COALESCE(e.tax_amount, 0) ELSE 0 END,
            0, 0, 0,
            CASE WHEN e.entry_type = 'Expense' THEN e.amount + COALESCE(e.tax_amount, 0) ELSE 0 END
        FROM public.finance_manual_entries e
        WHERE e.school_id = p_school_id AND e.status IN ('Posted', 'Approved')
          AND (v_eff_from IS NULL OR e.entry_date >= v_eff_from)
          AND (v_eff_to IS NULL OR e.entry_date <= v_eff_to)
    ),
    agg_months AS (
        SELECT
            ym,
            to_char(to_date(ym || '-01', 'YYYY-MM-DD'), 'Mon YY') AS label,
            ROUND(SUM(rev), 2) AS revenue,
            ROUND(SUM(exp), 2) AS expense,
            ROUND(SUM(rev) - SUM(exp), 2) AS net_profit,
            ROUND(SUM(fee_rev), 2) AS fee_income,
            ROUND(SUM(hostel_rev), 2) AS hostel_income,
            ROUND(SUM(payroll_exp), 2) AS payroll_expense,
            ROUND(SUM(ops_exp), 2) AS ops_expense
        FROM all_flows
        WHERE ym IS NOT NULL
        GROUP BY ym
        ORDER BY ym ASC
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(agg_months.*)), '[]'::jsonb)
    INTO v_monthly_trend
    FROM agg_months;

    -- Revenue Breakdown
    v_revenue_breakdown := jsonb_build_array(
        jsonb_build_object('category', 'Tuition & Academic Fees', 'amount', ROUND(v_tuition_collected + v_other_student_fee_collected, 2), 'pct', CASE WHEN v_total_revenue > 0 THEN ROUND(((v_tuition_collected + v_other_student_fee_collected) / v_total_revenue) * 100.0, 1) ELSE 0 END),
        jsonb_build_object('category', 'Hostel Fees', 'amount', ROUND(v_hostel_collected, 2), 'pct', CASE WHEN v_total_revenue > 0 THEN ROUND((v_hostel_collected / v_total_revenue) * 100.0, 1) ELSE 0 END),
        jsonb_build_object('category', 'Transport Fees', 'amount', ROUND(v_transport_fee_collected, 2), 'pct', CASE WHEN v_total_revenue > 0 THEN ROUND((v_transport_fee_collected / v_total_revenue) * 100.0, 1) ELSE 0 END),
        jsonb_build_object('category', 'Inventory Sales (Paid)', 'amount', ROUND(v_inv_sales_collected, 2), 'pct', CASE WHEN v_total_revenue > 0 THEN ROUND((v_inv_sales_collected / v_total_revenue) * 100.0, 1) ELSE 0 END),
        jsonb_build_object('category', 'Library & Misc Income', 'amount', ROUND(v_library_fines_collected + v_manual_income, 2), 'pct', CASE WHEN v_total_revenue > 0 THEN ROUND(((v_library_fines_collected + v_manual_income) / v_total_revenue) * 100.0, 1) ELSE 0 END)
    );

    -- Expense Breakdown
    v_expense_breakdown := jsonb_build_array(
        jsonb_build_object('category', 'Staff Payroll', 'amount', ROUND(v_payroll_paid + v_payroll_pending, 2), 'pct', CASE WHEN v_total_expenses > 0 THEN ROUND(((v_payroll_paid + v_payroll_pending) / v_total_expenses) * 100.0, 1) ELSE 0 END),
        jsonb_build_object('category', 'Inventory Procurement', 'amount', ROUND(v_inv_po_spend, 2), 'pct', CASE WHEN v_total_expenses > 0 THEN ROUND((v_inv_po_spend / v_total_expenses) * 100.0, 1) ELSE 0 END),
        jsonb_build_object('category', 'Campus Utilities & Maint.', 'amount', ROUND(v_utilities_paid + v_utilities_pending + v_campus_maint_spend, 2), 'pct', CASE WHEN v_total_expenses > 0 THEN ROUND(((v_utilities_paid + v_utilities_pending + v_campus_maint_spend) / v_total_expenses) * 100.0, 1) ELSE 0 END),
        jsonb_build_object('category', 'Fleet Maint. & Fuel', 'amount', ROUND(v_fleet_maint_spend + v_fleet_fuel_spend, 2), 'pct', CASE WHEN v_total_expenses > 0 THEN ROUND(((v_fleet_maint_spend + v_fleet_fuel_spend) / v_total_expenses) * 100.0, 1) ELSE 0 END),
        jsonb_build_object('category', 'Hostel & General Ops/CapEx', 'amount', ROUND(v_hostel_maint_spend + v_manual_opex + v_manual_capex, 2), 'pct', CASE WHEN v_total_expenses > 0 THEN ROUND(((v_hostel_maint_spend + v_manual_opex + v_manual_capex) / v_total_expenses) * 100.0, 1) ELSE 0 END)
    );

    -- Structured P&L Statement Rows
    v_pnl_statement := jsonb_build_array(
        jsonb_build_object('section', 'REVENUE', 'line_item', 'Tuition & Academic Fees Collected', 'amount', ROUND(v_tuition_collected + v_other_student_fee_collected, 2), 'is_total', false),
        jsonb_build_object('section', 'REVENUE', 'line_item', 'Hostel Accommodation & Mess Fees', 'amount', ROUND(v_hostel_collected, 2), 'is_total', false),
        jsonb_build_object('section', 'REVENUE', 'line_item', 'Student Transport Fees', 'amount', ROUND(v_transport_fee_collected, 2), 'is_total', false),
        jsonb_build_object('section', 'REVENUE', 'line_item', 'Inventory & Store Sales Collected', 'amount', ROUND(v_inv_sales_collected, 2), 'is_total', false),
        jsonb_build_object('section', 'REVENUE', 'line_item', 'Library Fines, Grants & Misc Receipts', 'amount', ROUND(v_library_fines_collected + v_manual_income, 2), 'is_total', false),
        jsonb_build_object('section', 'REVENUE', 'line_item', 'Less: Fee & Hostel Refunds', 'amount', ROUND(-(v_fee_refunds + v_hostel_refunds), 2), 'is_total', false),
        jsonb_build_object('section', 'REVENUE', 'line_item', 'Total Realized Operating Revenue', 'amount', ROUND(v_total_revenue, 2), 'is_total', true),

        jsonb_build_object('section', 'EXPENSE', 'line_item', 'Staff Salaries, Allowances & Bonuses', 'amount', ROUND(v_payroll_paid + v_payroll_pending, 2), 'is_total', false),
        jsonb_build_object('section', 'EXPENSE', 'line_item', 'Inventory Procurement & Store POs', 'amount', ROUND(v_inv_po_spend, 2), 'is_total', false),
        jsonb_build_object('section', 'EXPENSE', 'line_item', 'Campus Electricity & Utility Bills', 'amount', ROUND(v_utilities_paid + v_utilities_pending, 2), 'is_total', false),
        jsonb_build_object('section', 'EXPENSE', 'line_item', 'Fleet Service, Repairs & Fuel', 'amount', ROUND(v_fleet_maint_spend + v_fleet_fuel_spend, 2), 'is_total', false),
        jsonb_build_object('section', 'EXPENSE', 'line_item', 'Campus & Hostel Maintenance Tickets', 'amount', ROUND(v_campus_maint_spend + v_hostel_maint_spend, 2), 'is_total', false),
        jsonb_build_object('section', 'EXPENSE', 'line_item', 'General Operating Vouchers (OpEx)', 'amount', ROUND(v_manual_opex, 2), 'is_total', false),
        jsonb_build_object('section', 'EXPENSE', 'line_item', 'Infrastructure & Capital Spend (CapEx)', 'amount', ROUND(v_manual_capex, 2), 'is_total', false),
        jsonb_build_object('section', 'EXPENSE', 'line_item', 'Total Institutional Expenditure', 'amount', ROUND(v_total_expenses, 2), 'is_total', true),

        jsonb_build_object('section', 'NET', 'line_item', 'Net Operating Profit / (Loss)', 'amount', ROUND(v_net_profit, 2), 'is_total', true)
    );

    -- Multi-Year P&L Comparison (across ALL Academic Years for this institute)
    WITH ay_flows AS (
        SELECT public._fn_finance_date_to_ay(COALESCE(sfp.payment_date, sfp.created_at)::date) AS ay,
               sfp.amount_paid AS rev, 0::numeric AS inv_rev, 0::numeric AS exp
        FROM public.student_fee_payments sfp
        WHERE sfp.school_id = p_school_id AND UPPER(COALESCE(sfp.status, '')) IN ('SUCCESS', 'COMPLETED', 'PAID')

        UNION ALL
        SELECT COALESCE(NULLIF(TRIM(sfi.academic_year), ''), public._fn_finance_date_to_ay(COALESCE(sfi.billing_date, sfi.created_at::date))),
               0, sfi.total_billed, 0
        FROM public.student_fee_invoices sfi
        WHERE sfi.school_id = p_school_id AND UPPER(COALESCE(sfi.status, '')) <> 'CANCELLED'

        UNION ALL
        SELECT public._fn_finance_date_to_ay(COALESCE(hp.paid_at, hp.created_at)::date),
               hp.amount, 0, 0
        FROM public.hostel_payments hp
        WHERE hp.school_id = p_school_id AND UPPER(COALESCE(hp.status, '')) IN ('COMPLETED', 'SUCCESS', 'PAID')

        UNION ALL
        SELECT COALESCE(NULLIF(TRIM(hi.academic_year), ''), public._fn_finance_date_to_ay(COALESCE(hi.invoice_date, hi.created_at::date))),
               0, hi.net_amount, 0
        FROM public.hostel_invoices hi
        WHERE hi.school_id = p_school_id AND hi.deleted_at IS NULL AND UPPER(COALESCE(hi.status, '')) <> 'CANCELLED'

        UNION ALL
        SELECT public._fn_finance_date_to_ay(COALESCE(iso.order_date, iso.created_at::date)),
               COALESCE(iso.paid_amount, 0), COALESCE(iso.total_amount, 0), 0
        FROM public.inventory_sales_orders iso
        WHERE iso.school_id = p_school_id AND LOWER(COALESCE(iso.status, '')) <> 'cancelled'

        UNION ALL
        SELECT public._fn_finance_date_to_ay(COALESCE(sp.payment_date::date, make_date(sp.year, GREATEST(1, LEAST(12, sp.month)), 1))),
               0, 0, sp.net_pay
        FROM public.staff_salary_payouts sp
        WHERE sp.school_id = p_school_id AND sp.year IS NOT NULL AND sp.month IS NOT NULL

        UNION ALL
        SELECT public._fn_finance_date_to_ay(COALESCE(po.order_date, po.created_at::date)),
               0, 0, po.total_amount
        FROM public.inventory_purchase_orders po
        WHERE po.school_id = p_school_id AND LOWER(COALESCE(po.status, '')) <> 'cancelled'

        UNION ALL
        SELECT public._fn_finance_date_to_ay(COALESCE(vm.service_date, vm.created_at::date)),
               0, 0, COALESCE(vm.cost, 0)
        FROM public.vehicle_maintenance vm
        WHERE vm.school_id = p_school_id AND LOWER(COALESCE(vm.status, '')) <> 'cancelled'

        UNION ALL
        SELECT public._fn_finance_date_to_ay(COALESCE(vf.filled_at, vf.created_at::date)),
               0, 0, COALESCE(vf.total_cost, 0)
        FROM public.vehicle_fuel_logs vf
        WHERE vf.school_id = p_school_id

        UNION ALL
        SELECT public._fn_finance_date_to_ay(COALESCE(ub.billing_period_end, ub.due_date, ub.created_at::date)),
               0, 0, COALESCE(ub.amount_inr, 0)
        FROM public.campus_utility_bills ub
        WHERE ub.school_id = p_school_id

        UNION ALL
        SELECT e.academic_year,
               CASE WHEN e.entry_type = 'Income' THEN e.amount + COALESCE(e.tax_amount, 0) ELSE 0 END,
               CASE WHEN e.entry_type = 'Income' THEN e.amount + COALESCE(e.tax_amount, 0) ELSE 0 END,
               CASE WHEN e.entry_type = 'Expense' THEN e.amount + COALESCE(e.tax_amount, 0) ELSE 0 END
        FROM public.finance_manual_entries e
        WHERE e.school_id = p_school_id AND e.status IN ('Posted', 'Approved')
    ),
    ay_agg AS (
        SELECT
            ay AS academic_year,
            ROUND(SUM(rev), 2) AS revenue,
            ROUND(SUM(inv_rev), 2) AS invoiced,
            ROUND(SUM(exp), 2) AS expenses,
            ROUND(SUM(rev) - SUM(exp), 2) AS net_profit,
            CASE WHEN SUM(rev) > 0 THEN ROUND(((SUM(rev) - SUM(exp)) / SUM(rev)) * 100.0, 1) ELSE 0 END AS margin_pct
        FROM ay_flows
        WHERE ay IS NOT NULL
        GROUP BY ay
        ORDER BY ay ASC
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(ay_agg.*)), '[]'::jsonb)
    INTO v_ay_comparison
    FROM ay_agg;

    -- Receivables Aging Buckets (Student Fees + Hostel Invoices)
    WITH open_dues AS (
        SELECT
            GREATEST(0, CURRENT_DATE - COALESCE(sfi.due_date, sfi.billing_date, sfi.created_at::date)) AS days_past,
            GREATEST(0, COALESCE(sfi.balance_amount, 0)) AS bal
        FROM public.student_fee_invoices sfi
        WHERE sfi.school_id = p_school_id
          AND COALESCE(sfi.balance_amount, 0) > 0
          AND UPPER(COALESCE(sfi.status, '')) <> 'CANCELLED'
          AND (v_ay = 'All' OR sfi.academic_year = v_ay)

        UNION ALL
        SELECT
            GREATEST(0, CURRENT_DATE - COALESCE(hi.due_date, hi.invoice_date, hi.created_at::date)),
            GREATEST(0, COALESCE(hi.balance_amount, 0))
        FROM public.hostel_invoices hi
        WHERE hi.school_id = p_school_id
          AND hi.deleted_at IS NULL
          AND COALESCE(hi.balance_amount, 0) > 0
          AND UPPER(COALESCE(hi.status, '')) <> 'CANCELLED'
          AND (v_ay = 'All' OR hi.academic_year = v_ay)
    ),
    buckets AS (
        SELECT
            CASE
                WHEN days_past <= 30 THEN '0-30 Days'
                WHEN days_past <= 60 THEN '31-60 Days'
                WHEN days_past <= 90 THEN '61-90 Days'
                ELSE '90+ Days'
            END AS bucket,
            CASE
                WHEN days_past <= 30 THEN 1
                WHEN days_past <= 60 THEN 2
                WHEN days_past <= 90 THEN 3
                ELSE 4
            END AS sort_ord,
            COUNT(*) AS count,
            ROUND(SUM(bal), 2) AS amount
        FROM open_dues
        GROUP BY 1, 2
        ORDER BY sort_ord
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', count, 'amount', amount)), '[]'::jsonb)
    INTO v_receivables_aging
    FROM buckets;

    -- Department Budgets vs Actuals
    v_budget_ay := CASE WHEN v_ay = 'All' THEN public._fn_finance_date_to_ay(CURRENT_DATE) ELSE v_ay END;

    WITH actual_by_dept AS (
        SELECT 'Staff Payroll'::text AS department, ROUND(v_payroll_paid + v_payroll_pending, 2) AS actual_amount
        UNION ALL
        SELECT 'Inventory & Procurement', ROUND(v_inv_po_spend, 2)
        UNION ALL
        SELECT 'Campus Utilities & Maintenance', ROUND(v_utilities_paid + v_utilities_pending + v_campus_maint_spend, 2)
        UNION ALL
        SELECT 'Fleet & Transport', ROUND(v_fleet_maint_spend + v_fleet_fuel_spend, 2)
        UNION ALL
        SELECT 'Hostel Operations', ROUND(v_hostel_maint_spend, 2)
        UNION ALL
        SELECT 'General Administration & CapEx', ROUND(v_manual_opex + v_manual_capex, 2)
    ),
    configured_budgets AS (
        SELECT b.id, b.department, b.budget_type, b.allocated_amount, b.alert_threshold_pct, b.notes, b.academic_year
        FROM public.finance_budgets b
        WHERE b.school_id = p_school_id
          AND b.status = 'Active'
          AND (v_ay = 'All' OR b.academic_year = v_ay)
    ),
    merged_budgets AS (
        SELECT
            cb.id::text AS id,
            COALESCE(cb.department, a.department) AS department,
            COALESCE(cb.budget_type, 'Expense') AS budget_type,
            COALESCE(cb.academic_year, v_budget_ay) AS academic_year,
            ROUND(COALESCE(cb.allocated_amount, 0), 2) AS allocated_amount,
            ROUND(COALESCE(a.actual_amount, 0), 2) AS actual_amount,
            COALESCE(cb.alert_threshold_pct, 85) AS alert_threshold_pct,
            cb.notes
        FROM actual_by_dept a
        FULL OUTER JOIN configured_budgets cb
            ON LOWER(cb.department) = LOWER(a.department) AND cb.budget_type = 'Expense'
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', id,
            'department', department,
            'budget_type', budget_type,
            'academic_year', academic_year,
            'allocated_amount', allocated_amount,
            'actual_amount', actual_amount,
            'utilization_pct', CASE WHEN allocated_amount > 0 THEN ROUND((actual_amount / allocated_amount) * 100.0, 1) ELSE 0 END,
            'alert_threshold_pct', alert_threshold_pct,
            'status', CASE
                WHEN allocated_amount <= 0 THEN 'Unbudgeted'
                WHEN actual_amount > allocated_amount THEN 'Overrun'
                WHEN (actual_amount / allocated_amount) * 100.0 >= alert_threshold_pct THEN 'Warning'
                ELSE 'Healthy'
            END,
            'notes', notes
        )
        ORDER BY actual_amount DESC
    ), '[]'::jsonb)
    INTO v_dept_budgets
    FROM merged_budgets;

    -- Data-driven Profit Growth & Loss Minimization Recommendations
    IF (v_student_fee_pending + v_hostel_pending) > 0 THEN
        v_profit_insights := v_profit_insights || jsonb_build_array(jsonb_build_object(
            'id', 'recover_fee_dues',
            'severity', CASE WHEN (v_student_fee_pending + v_hostel_pending) > v_total_revenue * 0.25 THEN 'high' ELSE 'medium' END,
            'title', 'Accelerate Pending Fee Recovery',
            'impact_amount', ROUND((v_student_fee_pending + v_hostel_pending) * 0.80, 2),
            'metric', ROUND(v_student_fee_pending + v_hostel_pending, 2),
            'recommendation', 'Collecting 80% of outstanding student and hostel invoices adds immediate liquidity and lifts Net Margin.',
            'action_tab', 3
        ));
    END IF;

    IF v_inv_sales_pending > 0 THEN
        v_profit_insights := v_profit_insights || jsonb_build_array(jsonb_build_object(
            'id', 'reconcile_inventory_sales',
            'severity', 'high',
            'title', 'Reconcile Inventory Sales Collections',
            'impact_amount', ROUND(v_inv_sales_pending, 2),
            'metric', ROUND(v_inv_sales_pending, 2),
            'recommendation', 'Record payments against Delivered/Processing inventory sales orders to convert billed store revenue into cash.',
            'action_tab', 3
        ));
    END IF;

    IF v_payroll_ratio_pct > 55 THEN
        v_profit_insights := v_profit_insights || jsonb_build_array(jsonb_build_object(
            'id', 'payroll_efficiency',
            'severity', 'medium',
            'title', 'Optimize Payroll-to-Spend Ratio',
            'impact_amount', ROUND((v_payroll_paid + v_payroll_pending) * 0.05, 2),
            'metric', v_payroll_ratio_pct,
            'recommendation', 'Payroll represents ' || v_payroll_ratio_pct::text || '% of total expenses. Optimizing shift overtime and schedules by 5% saves costs directly.',
            'action_tab', 4
        ));
    END IF;

    IF v_inv_po_spend > 0 THEN
        v_profit_insights := v_profit_insights || jsonb_build_array(jsonb_build_object(
            'id', 'vendor_procurement_savings',
            'severity', 'low',
            'title', 'Negotiate Bulk Supplier PO Discounts',
            'impact_amount', ROUND(v_inv_po_spend * 0.06, 2),
            'metric', ROUND(v_inv_po_spend, 2),
            'recommendation', 'Consolidating supplier Purchase Orders with a 6% volume discount reduces recurring procurement outflow.',
            'action_tab', 4
        ));
    END IF;

    IF v_utilities_pending > 0 OR v_utilities_paid > 0 THEN
        v_profit_insights := v_profit_insights || jsonb_build_array(jsonb_build_object(
            'id', 'energy_utility_audit',
            'severity', CASE WHEN v_utilities_pending > 0 THEN 'medium' ELSE 'low' END,
            'title', 'Clear Pending Utility Bills & Audit Usage',
            'impact_amount', ROUND((v_utilities_paid + v_utilities_pending) * 0.08, 2),
            'metric', ROUND(v_utilities_paid + v_utilities_pending, 2),
            'recommendation', 'Review campus utility bills before due dates to avoid late surcharges and target 8% HVAC/solar efficiency savings.',
            'action_tab', 4
        ));
    END IF;

    RETURN jsonb_build_object(
        'school_id', p_school_id,
        'academic_year', v_ay,
        'academic_years', v_academic_years,
        'kpis', jsonb_build_object(
            'total_revenue', ROUND(v_total_revenue, 2),
            'total_invoiced_revenue', ROUND(v_total_invoiced_revenue, 2),
            'total_expenses', ROUND(v_total_expenses, 2),
            'net_profit', ROUND(v_net_profit, 2),
            'net_margin_pct', v_net_margin_pct,
            'is_profitable', v_net_profit >= 0,
            'fee_collected', ROUND(v_tuition_collected + v_transport_fee_collected + v_other_student_fee_collected, 2),
            'tuition_collected', ROUND(v_tuition_collected, 2),
            'transport_fee_collected', ROUND(v_transport_fee_collected, 2),
            'fee_billed', ROUND(v_student_fee_billed, 2),
            'fee_pending', ROUND(v_student_fee_pending, 2),
            'collection_rate_pct', v_collection_rate_pct,
            'hostel_collected', ROUND(v_hostel_collected, 2),
            'hostel_billed', ROUND(v_hostel_billed, 2),
            'hostel_pending', ROUND(v_hostel_pending, 2),
            'hostel_deposits_retained', ROUND(v_hostel_deposits_retained, 2),
            'library_fines_collected', ROUND(v_library_fines_collected, 2),
            'inventory_sales_collected', ROUND(v_inv_sales_collected, 2),
            'inventory_sales_invoiced', ROUND(v_inv_sales_invoiced, 2),
            'inventory_sales_pending', ROUND(v_inv_sales_pending, 2),
            'other_income', ROUND(v_manual_income, 2),
            'payroll_paid', ROUND(v_payroll_paid, 2),
            'payroll_pending', ROUND(v_payroll_pending, 2),
            'payroll_ratio_pct', v_payroll_ratio_pct,
            'salary_advances_outstanding', ROUND(v_salary_advances_outstanding, 2),
            'inventory_po_spend', ROUND(v_inv_po_spend, 2),
            'inventory_po_pending', ROUND(v_inv_po_pending, 2),
            'fleet_spend', ROUND(v_fleet_maint_spend + v_fleet_fuel_spend, 2),
            'utilities_spend', ROUND(v_utilities_paid + v_utilities_pending, 2),
            'utilities_pending', ROUND(v_utilities_pending, 2),
            'campus_maintenance_spend', ROUND(v_campus_maint_spend, 2),
            'hostel_maintenance_spend', ROUND(v_hostel_maint_spend, 2),
            'manual_opex', ROUND(v_manual_opex, 2),
            'manual_capex', ROUND(v_manual_capex, 2),
            'receivables_total', ROUND(v_receivables_total, 2),
            'payables_total', ROUND(v_payables_total, 2),
            'concessions_total', ROUND(v_student_concessions, 2),
            'refunds_total', ROUND(v_fee_refunds + v_hostel_refunds, 2)
        ),
        'monthly_trend', v_monthly_trend,
        'revenue_breakdown', v_revenue_breakdown,
        'expense_breakdown', v_expense_breakdown,
        'pnl_statement', v_pnl_statement,
        'academic_year_comparison', v_ay_comparison,
        'receivables_aging', v_receivables_aging,
        'department_budgets', v_dept_budgets,
        'profit_insights', v_profit_insights
    );
END;
$function$;

-- ============================================================================
-- 4. UNIFIED CROSS-SYSTEM GENERAL LEDGER (WITH PAGINATION & TOTALS)
-- ============================================================================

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
    p_offset int DEFAULT 0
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
    v_total_count int := 0;
    v_total_credit numeric := 0;
    v_total_debit numeric := 0;
    v_rows jsonb;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;

    WITH unified AS (
        -- 1. Student Fee Payments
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
        -- 2. Hostel Payments
        SELECT
            hp.id::text,
            COALESCE(NULLIF(hp.receipt_number, ''), NULLIF(hp.payment_number, ''), 'HST-' || UPPER(SUBSTRING(hp.id::text, 1, 8))),
            COALESCE(hp.paid_at, hp.created_at),
            COALESCE(hp.paid_at, hp.created_at)::date,
            'Credit',
            'Hostel',
            'Hostel Fee',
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
        -- 3. Staff Salary Payouts
        SELECT
            sp.id::text,
            COALESCE(NULLIF(sp.payslip_number, ''), 'PAY-' || sp.year::text || LPAD(COALESCE(sp.month, 1)::text, 2, '0')),
            COALESCE(sp.payment_date, make_date(COALESCE(sp.year, 2026), GREATEST(1, LEAST(12, COALESCE(sp.month, 1))), 1)::timestamptz, sp.created_at),
            COALESCE(sp.payment_date::date, make_date(COALESCE(sp.year, 2026), GREATEST(1, LEAST(12, COALESCE(sp.month, 1))), 1)),
            'Debit',
            'Staff Payroll',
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
        -- 4. Inventory Purchase Orders
        SELECT
            po.id::text,
            COALESCE(NULLIF(po.po_number, ''), 'PO-' || UPPER(SUBSTRING(po.id::text, 1, 8))),
            COALESCE(po.order_date::timestamptz, po.created_at),
            COALESCE(po.order_date, po.created_at::date),
            'Debit',
            'Inventory',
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
        -- 5. Inventory Sales Orders
        SELECT
            iso.id::text,
            COALESCE(NULLIF(iso.so_number, ''), 'SO-' || UPPER(SUBSTRING(iso.id::text, 1, 8))),
            COALESCE(iso.order_date::timestamptz, iso.created_at),
            COALESCE(iso.order_date, iso.created_at::date),
            'Credit',
            'Inventory',
            'Store Sales',
            COALESCE(iso.customer_name, 'Customer'),
            'Sales Order (' || COALESCE(iso.total_items, 0)::text || ' items, Paid ' || ROUND(COALESCE(iso.paid_amount, 0), 0)::text || ')',
            CASE WHEN COALESCE(iso.paid_amount, 0) > 0 THEN iso.paid_amount ELSE iso.total_amount END,
            COALESCE(iso.payment_terms, 'Invoice'),
            CASE WHEN COALESCE(iso.paid_amount, 0) >= COALESCE(iso.total_amount, 0) AND iso.total_amount > 0 THEN 'Paid' ELSE COALESCE(iso.status, 'Pending') END,
            false
        FROM public.inventory_sales_orders iso
        WHERE iso.school_id = p_school_id AND LOWER(COALESCE(iso.status, '')) <> 'cancelled'

        UNION ALL
        -- 6. Fleet Maintenance
        SELECT
            vm.id::text,
            'FLT-' || UPPER(SUBSTRING(vm.id::text, 1, 8)),
            COALESCE(vm.service_date::timestamptz, vm.created_at),
            COALESCE(vm.service_date, vm.created_at::date),
            'Debit',
            'Fleet & Transport',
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
        -- 7. Fleet Fuel Logs
        SELECT
            vf.id::text,
            COALESCE(NULLIF(vf.receipt_no, ''), 'FUEL-' || UPPER(SUBSTRING(vf.id::text, 1, 8))),
            COALESCE(vf.filled_at::timestamptz, vf.created_at),
            COALESCE(vf.filled_at, vf.created_at::date),
            'Debit',
            'Fleet & Transport',
            'Fuel (' || COALESCE(vf.fuel_type, 'Diesel') || ')',
            COALESCE(vf.station_name, 'Fuel Station'),
            COALESCE(v.vehicle_no || ' — ', '') || ROUND(COALESCE(vf.quantity_liters, 0), 1)::text || ' L',
            COALESCE(vf.total_cost, 0),
            'Fuel Card / Cash',
            'Completed',
            false
        FROM public.vehicle_fuel_logs vf
        LEFT JOIN public.vehicles v ON v.id = vf.vehicle_id
        WHERE vf.school_id = p_school_id

        UNION ALL
        -- 8. Campus Utility Bills
        SELECT
            ub.id::text,
            COALESCE(NULLIF(ub.bill_number, ''), 'UTL-' || UPPER(SUBSTRING(ub.id::text, 1, 8))),
            COALESCE(ub.billing_period_end::timestamptz, ub.due_date::timestamptz, ub.created_at),
            COALESCE(ub.billing_period_end, ub.due_date, ub.created_at::date),
            'Debit',
            'Campus & Utilities',
            'Utility Bill',
            COALESCE(ub.provider_name, 'Utility Provider'),
            'Units: ' || COALESCE(ub.units_consumed_kwh::text, '—') || ' kWh',
            COALESCE(ub.amount_inr, 0),
            'Bank / Auto-Debit',
            INITCAP(LOWER(COALESCE(ub.status, 'Pending'))),
            false
        FROM public.campus_utility_bills ub
        WHERE ub.school_id = p_school_id

        UNION ALL
        -- 9. Campus & Hostel Maintenance Requests with Cost
        SELECT
            mr.id::text,
            COALESCE(NULLIF(mr.request_code, ''), 'MNT-' || UPPER(SUBSTRING(mr.id::text, 1, 8))),
            COALESCE(mr.resolved_at, mr.created_at),
            COALESCE(mr.resolved_at, mr.created_at)::date,
            'Debit',
            'Campus & Utilities',
            COALESCE(mr.request_type, 'Maintenance'),
            COALESCE(mr.assigned_vendor_name, 'Facilities Team'),
            COALESCE(mr.title, 'Campus Maintenance'),
            COALESCE(mr.actual_cost, mr.estimated_cost, 0),
            'Vendor / Ops',
            COALESCE(mr.status, 'Pending'),
            false
        FROM public.maintenance_requests mr
        WHERE mr.school_id = p_school_id AND mr.deleted_at IS NULL AND COALESCE(mr.actual_cost, mr.estimated_cost, 0) > 0

        UNION ALL
        -- 10. Library Fine Payments
        SELECT
            lfp.id::text,
            COALESCE(NULLIF(lfp.receipt_number, ''), 'LIB-' || UPPER(SUBSTRING(lfp.id::text, 1, 8))),
            lfp.created_at,
            lfp.created_at::date,
            'Credit',
            'Library',
            'Library Fine',
            'Library Member',
            COALESCE(lfp.notes, 'Overdue Fine Collection'),
            lfp.amount_paid,
            COALESCE(lfp.payment_method, 'Cash'),
            'Completed',
            false
        FROM public.library_fine_payments lfp
        WHERE lfp.school_id = p_school_id

        UNION ALL
        -- 11. Manual General Vouchers (Editable)
        SELECT
            e.id::text,
            COALESCE(NULLIF(e.reference_no, ''), 'VCH-' || UPPER(SUBSTRING(e.id::text, 1, 8))),
            e.entry_date::timestamptz,
            e.entry_date,
            CASE WHEN e.entry_type = 'Income' THEN 'Credit' ELSE 'Debit' END,
            'General Voucher',
            e.category,
            COALESCE(e.vendor_or_party, e.department),
            e.title,
            e.amount + COALESCE(e.tax_amount, 0),
            e.payment_method,
            e.status,
            true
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
        ORDER BY txn_date DESC, txn_ts DESC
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

-- ============================================================================
-- 5. DEEP-DIVE MODULE BREAKDOWN (DUES, PAYROLL BY DEPT, VENDORS, PAYABLES)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_finance_get_module_breakdown(
    p_school_id uuid,
    p_academic_year text DEFAULT 'All'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_ay text := COALESCE(NULLIF(TRIM(COALESCE(p_academic_year, '')), ''), 'All');
    v_eff_from date := public._fn_finance_ay_start(v_ay);
    v_eff_to date := public._fn_finance_ay_end(v_ay);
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

    -- Top pending / overdue invoices (Student Fees + Hostel)
    WITH dues AS (
        SELECT
            sfi.id::text AS id,
            'Student Fee'::text AS source,
            sfi.invoice_number,
            COALESCE(p.full_name, 'Student') AS student_name,
            COALESCE(NULLIF(p.class, ''), '—') AS class_name,
            COALESCE(sfi.fee_type, 'Tuition Fee') AS category,
            sfi.due_date,
            GREATEST(0, CURRENT_DATE - COALESCE(sfi.due_date, sfi.billing_date, CURRENT_DATE))::int AS overdue_days,
            sfi.total_billed AS billed,
            sfi.paid_amount AS paid,
            sfi.balance_amount AS balance,
            sfi.status
        FROM public.student_fee_invoices sfi
        LEFT JOIN public.profiles p ON p.id = sfi.student_id
        WHERE sfi.school_id = p_school_id
          AND COALESCE(sfi.balance_amount, 0) > 0
          AND UPPER(COALESCE(sfi.status, '')) <> 'CANCELLED'
          AND (v_ay = 'All' OR sfi.academic_year = v_ay)

        UNION ALL
        SELECT
            hi.id::text,
            'Hostel Fee',
            hi.invoice_number,
            COALESCE(p.full_name, 'Hostel Student'),
            COALESCE(NULLIF(p.class, ''), 'Hostel'),
            COALESCE(hi.billing_period, 'Hostel Billing'),
            hi.due_date,
            GREATEST(0, CURRENT_DATE - COALESCE(hi.due_date, hi.invoice_date, CURRENT_DATE))::int,
            hi.net_amount,
            hi.paid_amount,
            hi.balance_amount,
            hi.status
        FROM public.hostel_invoices hi
        LEFT JOIN public.profiles p ON p.id = hi.student_id
        WHERE hi.school_id = p_school_id
          AND hi.deleted_at IS NULL
          AND COALESCE(hi.balance_amount, 0) > 0
          AND UPPER(COALESCE(hi.status, '')) <> 'CANCELLED'
          AND (v_ay = 'All' OR hi.academic_year = v_ay)
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(d.*) ORDER BY d.balance DESC, d.overdue_days DESC), '[]'::jsonb)
    INTO v_overdue_invoices
    FROM (SELECT * FROM dues ORDER BY balance DESC, overdue_days DESC LIMIT 25) d;

    -- Student Fee Summary by Class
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
        WHERE sfi.school_id = p_school_id
          AND UPPER(COALESCE(sfi.status, '')) <> 'CANCELLED'
          AND (v_ay = 'All' OR sfi.academic_year = v_ay)
        GROUP BY 1
        ORDER BY SUM(sfi.total_billed) DESC
        LIMIT 12
    ) c;

    -- Staff Payroll Breakdown by Department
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

    -- Top Vendors & Suppliers across POs, Fleet & Utilities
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
        SELECT
            vendor_name,
            MAX(category) AS category,
            COUNT(*)::int AS orders_count,
            ROUND(SUM(amount), 2) AS total_spend
        FROM vendor_spend
        GROUP BY vendor_name
        ORDER BY SUM(amount) DESC
        LIMIT 12
    ) tv;

    -- Pending Payables Queue (Unpaid Salaries, Utility Bills, Pending POs)
    WITH payables AS (
        SELECT
            sp.id::text AS id,
            'Staff Payroll'::text AS module,
            COALESCE(sp.payslip_number, 'Salary') AS ref_no,
            COALESCE(p.full_name, 'Staff') AS payee,
            COALESCE(sp.month_str, sp.year::text || '-' || sp.month::text) AS period_or_due,
            sp.net_pay AS amount,
            sp.payment_status AS status
        FROM public.staff_salary_payouts sp
        LEFT JOIN public.profiles p ON p.id = sp.staff_id
        WHERE sp.school_id = p_school_id AND LOWER(COALESCE(sp.payment_status, '')) <> 'paid'

        UNION ALL
        SELECT
            ub.id::text,
            'Campus Utilities',
            ub.bill_number,
            ub.provider_name,
            COALESCE(ub.due_date::text, 'Due'),
            COALESCE(ub.amount_inr, 0),
            INITCAP(LOWER(COALESCE(ub.status, 'Pending')))
        FROM public.campus_utility_bills ub
        WHERE ub.school_id = p_school_id AND LOWER(COALESCE(ub.status, '')) <> 'paid'

        UNION ALL
        SELECT
            po.id::text,
            'Inventory PO',
            po.po_number,
            po.supplier_name,
            COALESCE(po.delivery_date::text, po.order_date::text, 'Open'),
            po.total_amount,
            po.status
        FROM public.inventory_purchase_orders po
        WHERE po.school_id = p_school_id AND LOWER(COALESCE(po.status, '')) IN ('pending', 'partial')
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(py.*)), '[]'::jsonb)
    INTO v_pending_payables
    FROM (SELECT * FROM payables ORDER BY amount DESC LIMIT 25) py;

    -- Manual Institutional Vouchers
    SELECT COALESCE(jsonb_agg(to_jsonb(me.*) ORDER BY me.entry_date DESC, me.created_at DESC), '[]'::jsonb)
    INTO v_manual_entries
    FROM public.finance_manual_entries me
    WHERE me.school_id = p_school_id
      AND (v_eff_from IS NULL OR me.entry_date >= v_eff_from)
      AND (v_eff_to IS NULL OR me.entry_date <= v_eff_to);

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
-- 6. MANUAL VOUCHER & BUDGET CRUD STORED PROCEDURES
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_finance_upsert_manual_entry(
    p_school_id uuid,
    p_user_id uuid,
    p_payload jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id uuid;
    v_entry_type text;
    v_category text;
    v_department text;
    v_title text;
    v_description text;
    v_amount numeric;
    v_tax numeric := 0;
    v_payment_method text;
    v_reference_no text;
    v_vendor text;
    v_entry_date date;
    v_ay text;
    v_status text;
    v_is_capex boolean := false;
    v_row public.finance_manual_entries%ROWTYPE;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;

    IF NULLIF(TRIM(COALESCE(p_payload->>'id', '')), '') IS NOT NULL THEN
        BEGIN
            v_id := (TRIM(p_payload->>'id'))::uuid;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Invalid voucher ID' USING ERRCODE = '22023';
        END;
    END IF;

    v_entry_type := INITCAP(TRIM(COALESCE(p_payload->>'entry_type', 'Expense')));
    IF v_entry_type NOT IN ('Income', 'Expense') THEN
        RAISE EXCEPTION 'Entry type must be Income or Expense' USING ERRCODE = '22023';
    END IF;

    v_category := NULLIF(TRIM(COALESCE(p_payload->>'category', '')), '');
    IF v_category IS NULL OR LENGTH(v_category) > 80 THEN
        RAISE EXCEPTION 'Category is required (max 80 chars)' USING ERRCODE = '22023';
    END IF;

    v_department := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'department', '')), ''), 'General Administration');

    v_title := NULLIF(TRIM(COALESCE(p_payload->>'title', '')), '');
    IF v_title IS NULL OR LENGTH(v_title) < 3 OR LENGTH(v_title) > 150 THEN
        RAISE EXCEPTION 'Title is required (3 to 150 characters)' USING ERRCODE = '22023';
    END IF;

    v_description := NULLIF(TRIM(COALESCE(p_payload->>'description', '')), '');

    BEGIN
        v_amount := (TRIM(COALESCE(p_payload->>'amount', '0')))::numeric;
    EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION 'Amount must be a valid positive number' USING ERRCODE = '22023';
    END;
    IF v_amount IS NULL OR v_amount <= 0 OR v_amount > 1000000000 THEN
        RAISE EXCEPTION 'Amount must be greater than 0' USING ERRCODE = '22023';
    END IF;

    IF NULLIF(TRIM(COALESCE(p_payload->>'tax_amount', '')), '') IS NOT NULL THEN
        BEGIN
            v_tax := (TRIM(p_payload->>'tax_amount'))::numeric;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Tax amount must be numeric' USING ERRCODE = '22023';
        END;
        IF v_tax < 0 THEN
            RAISE EXCEPTION 'Tax amount cannot be negative' USING ERRCODE = '22023';
        END IF;
    END IF;

    v_payment_method := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'payment_method', '')), ''), 'Bank Transfer');
    v_reference_no := NULLIF(TRIM(COALESCE(p_payload->>'reference_no', '')), '');
    v_vendor := NULLIF(TRIM(COALESCE(p_payload->>'vendor_or_party', '')), '');

    BEGIN
        v_entry_date := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'entry_date', '')), '')::date, CURRENT_DATE);
    EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION 'Entry date must be in YYYY-MM-DD format' USING ERRCODE = '22023';
    END;

    v_ay := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'academic_year', '')), ''), public._fn_finance_date_to_ay(v_entry_date));

    v_status := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'status', '')), ''), 'Posted');
    IF v_status NOT IN ('Posted', 'Approved', 'Pending', 'Cancelled') THEN
        RAISE EXCEPTION 'Invalid voucher status "%"', v_status USING ERRCODE = '22023';
    END IF;

    v_is_capex := COALESCE((p_payload->>'is_capex')::boolean, false);

    IF v_id IS NOT NULL THEN
        UPDATE public.finance_manual_entries
        SET
            entry_type = v_entry_type,
            category = v_category,
            department = v_department,
            academic_year = v_ay,
            title = v_title,
            description = v_description,
            amount = ROUND(v_amount, 2),
            tax_amount = ROUND(v_tax, 2),
            payment_method = v_payment_method,
            reference_no = v_reference_no,
            vendor_or_party = v_vendor,
            entry_date = v_entry_date,
            status = v_status,
            is_capex = v_is_capex,
            updated_by = COALESCE(p_user_id, updated_by),
            updated_at = NOW()
        WHERE id = v_id AND school_id = p_school_id
        RETURNING * INTO v_row;

        IF v_row.id IS NULL THEN
            RAISE EXCEPTION 'Financial voucher not found' USING ERRCODE = 'P0002';
        END IF;
    ELSE
        INSERT INTO public.finance_manual_entries (
            school_id, entry_type, category, department, academic_year,
            title, description, amount, tax_amount, payment_method,
            reference_no, vendor_or_party, entry_date, status, is_capex,
            created_by, updated_by
        ) VALUES (
            p_school_id, v_entry_type, v_category, v_department, v_ay,
            v_title, v_description, ROUND(v_amount, 2), ROUND(v_tax, 2), v_payment_method,
            COALESCE(v_reference_no, 'VCH-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::text, '-', ''), 1, 6))),
            v_vendor, v_entry_date, v_status, v_is_capex,
            p_user_id, p_user_id
        )
        RETURNING * INTO v_row;
    END IF;

    RETURN to_jsonb(v_row);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_finance_delete_manual_entry(
    p_school_id uuid,
    p_entry_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;
    DELETE FROM public.finance_manual_entries
    WHERE id = p_entry_id AND school_id = p_school_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Financial voucher not found' USING ERRCODE = 'P0002';
    END IF;
    RETURN jsonb_build_object('deleted', true, 'id', p_entry_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_finance_upsert_budget(
    p_school_id uuid,
    p_user_id uuid,
    p_payload jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id uuid;
    v_ay text;
    v_department text;
    v_budget_type text;
    v_allocated numeric;
    v_threshold int := 85;
    v_notes text;
    v_row public.finance_budgets%ROWTYPE;
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;

    IF NULLIF(TRIM(COALESCE(p_payload->>'id', '')), '') IS NOT NULL THEN
        BEGIN
            v_id := (TRIM(p_payload->>'id'))::uuid;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Invalid budget ID' USING ERRCODE = '22023';
        END;
    END IF;

    v_ay := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'academic_year', '')), ''), public._fn_finance_date_to_ay(CURRENT_DATE));
    v_department := NULLIF(TRIM(COALESCE(p_payload->>'department', '')), '');
    IF v_department IS NULL OR LENGTH(v_department) < 2 THEN
        RAISE EXCEPTION 'Department name is required' USING ERRCODE = '22023';
    END IF;

    v_budget_type := INITCAP(COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'budget_type', '')), ''), 'Expense'));
    IF v_budget_type NOT IN ('Expense', 'Revenue') THEN
        RAISE EXCEPTION 'Budget type must be Expense or Revenue' USING ERRCODE = '22023';
    END IF;

    BEGIN
        v_allocated := (TRIM(COALESCE(p_payload->>'allocated_amount', '0')))::numeric;
    EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION 'Allocated budget must be numeric' USING ERRCODE = '22023';
    END;
    IF v_allocated IS NULL OR v_allocated < 0 THEN
        RAISE EXCEPTION 'Allocated budget must be zero or positive' USING ERRCODE = '22023';
    END IF;

    IF NULLIF(TRIM(COALESCE(p_payload->>'alert_threshold_pct', '')), '') IS NOT NULL THEN
        v_threshold := GREATEST(50, LEAST(100, (TRIM(p_payload->>'alert_threshold_pct'))::int));
    END IF;

    v_notes := NULLIF(TRIM(COALESCE(p_payload->>'notes', '')), '');

    IF v_id IS NOT NULL THEN
        UPDATE public.finance_budgets
        SET
            academic_year = v_ay,
            department = v_department,
            budget_type = v_budget_type,
            allocated_amount = ROUND(v_allocated, 2),
            alert_threshold_pct = v_threshold,
            notes = v_notes,
            updated_by = COALESCE(p_user_id, updated_by),
            updated_at = NOW()
        WHERE id = v_id AND school_id = p_school_id
        RETURNING * INTO v_row;

        IF v_row.id IS NULL THEN
            RAISE EXCEPTION 'Budget allocation not found' USING ERRCODE = 'P0002';
        END IF;
    ELSE
        INSERT INTO public.finance_budgets (
            school_id, academic_year, department, budget_type,
            allocated_amount, alert_threshold_pct, notes,
            created_by, updated_by
        ) VALUES (
            p_school_id, v_ay, v_department, v_budget_type,
            ROUND(v_allocated, 2), v_threshold, v_notes,
            p_user_id, p_user_id
        )
        ON CONFLICT (school_id, academic_year, LOWER(department), budget_type) DO UPDATE SET
            allocated_amount = EXCLUDED.allocated_amount,
            alert_threshold_pct = EXCLUDED.alert_threshold_pct,
            notes = EXCLUDED.notes,
            status = 'Active',
            updated_by = COALESCE(p_user_id, public.finance_budgets.updated_by),
            updated_at = NOW()
        RETURNING * INTO v_row;
    END IF;

    RETURN to_jsonb(v_row);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_finance_delete_budget(
    p_school_id uuid,
    p_budget_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
BEGIN
    IF p_school_id IS NULL THEN
        RAISE EXCEPTION 'Institute (school_id) is required' USING ERRCODE = '22023';
    END IF;
    DELETE FROM public.finance_budgets
    WHERE id = p_budget_id AND school_id = p_school_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Budget allocation not found' USING ERRCODE = 'P0002';
    END IF;
    RETURN jsonb_build_object('deleted', true, 'id', p_budget_id);
END;
$function$;
