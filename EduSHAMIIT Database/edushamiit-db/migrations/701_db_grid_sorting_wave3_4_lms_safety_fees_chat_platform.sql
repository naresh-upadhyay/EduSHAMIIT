-- Migration 701: DB-backed Grid Sorting Wave 3 & 4 (Fees, Platform/Infra, Safety, Live Chat, LMS Studio & Reports)

-- Safe idempotent DROP of old signatures + typed CASE WHEN NULLS LAST ordering.


DROP FUNCTION IF EXISTS public.fn_lc_admin_list_visitors(uuid);
CREATE OR REPLACE FUNCTION public.fn_lc_admin_list_visitors(
    p_school_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'last_seen_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_data JSONB := '[]'::jsonb;
    v_sb TEXT := LOWER(TRIM(COALESCE(NULLIF(p_sort_by, ''), 'last_seen_at')));
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    SELECT COALESCE(jsonb_agg(sub.row_obj ORDER BY sub.rn), '[]'::jsonb)
    INTO v_data
    FROM (
        SELECT to_jsonb(v) || jsonb_build_object(
            'conversation_count', COUNT(c.id),
            'active_conversation_id', MAX(c.id::TEXT) FILTER (WHERE c.status NOT IN ('Resolved', 'Closed')),
            'active_handover_status', MAX(c.handover_status) FILTER (WHERE c.status NOT IN ('Resolved', 'Closed')),
            'duration_minutes', ROUND(EXTRACT(EPOCH FROM (v.last_seen_at - v.first_visit_at)) / 60.0, 1)
        ) AS row_obj,
        ROW_NUMBER() OVER (ORDER BY
            CASE WHEN v_sb IN ('full_name', 'visitor_name', 'name') AND v_sd = 'ASC' THEN LOWER(COALESCE(NULLIF(v.full_name, ''), v.anonymous_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sb IN ('full_name', 'visitor_name', 'name') AND v_sd = 'DESC' THEN LOWER(COALESCE(NULLIF(v.full_name, ''), v.anonymous_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'anonymous_code' AND v_sd = 'ASC' THEN LOWER(COALESCE(v.anonymous_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'anonymous_code' AND v_sd = 'DESC' THEN LOWER(COALESCE(v.anonymous_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'email' AND v_sd = 'ASC' THEN LOWER(COALESCE(v.email, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'email' AND v_sd = 'DESC' THEN LOWER(COALESCE(v.email, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'mobile_number' AND v_sd = 'ASC' THEN LOWER(COALESCE(v.mobile_number, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'mobile_number' AND v_sd = 'DESC' THEN LOWER(COALESCE(v.mobile_number, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'conversation_count' AND v_sd = 'ASC' THEN COUNT(c.id) END ASC NULLS LAST,
            CASE WHEN v_sb = 'conversation_count' AND v_sd = 'DESC' THEN COUNT(c.id) END DESC NULLS LAST,
            CASE WHEN v_sb = 'duration_minutes' AND v_sd = 'ASC' THEN EXTRACT(EPOCH FROM (v.last_seen_at - v.first_visit_at)) END ASC NULLS LAST,
            CASE WHEN v_sb = 'duration_minutes' AND v_sd = 'DESC' THEN EXTRACT(EPOCH FROM (v.last_seen_at - v.first_visit_at)) END DESC NULLS LAST,
            CASE WHEN v_sb IN ('is_online', 'online', 'status') AND v_sd = 'ASC' THEN COALESCE(v.is_online, FALSE) END ASC NULLS LAST,
            CASE WHEN v_sb IN ('is_online', 'online', 'status') AND v_sd = 'DESC' THEN COALESCE(v.is_online, FALSE) END DESC NULLS LAST,
            CASE WHEN v_sb = 'first_visit_at' AND v_sd = 'ASC' THEN v.first_visit_at END ASC NULLS LAST,
            CASE WHEN v_sb = 'first_visit_at' AND v_sd = 'DESC' THEN v.first_visit_at END DESC NULLS LAST,
            CASE WHEN v_sb = 'last_seen_at' AND v_sd = 'ASC' THEN v.last_seen_at END ASC NULLS LAST,
            v.last_seen_at DESC NULLS LAST, v.id ASC
        ) AS rn
        FROM public.live_chat_visitors v
        LEFT JOIN public.live_chat_conversations c ON c.visitor_id = v.id
        WHERE (p_school_id IS NULL OR v.school_id = p_school_id)
        GROUP BY v.id
        ORDER BY rn
        LIMIT 100
    ) sub;

    RETURN v_data;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.fn_list_all_student_invoices(p_school_id uuid, p_search text DEFAULT NULL::text, p_status text DEFAULT NULL::text, p_page integer DEFAULT 1, p_page_size integer DEFAULT 15, p_sort_by text DEFAULT 'created_at'::text, p_sort_order text DEFAULT 'DESC'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_clean_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_clean_size INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 15)));
    v_offset INT := (v_clean_page - 1) * v_clean_size;
    v_total_items INT := 0;
    v_total_pages INT := 1;
    v_invoices JSONB := '[]'::jsonb;
BEGIN
    WITH filtered AS (
        SELECT
            i.id, i.invoice_number, i.title, i.fee_type, i.fee_plan, i.due_date,
            i.total_billed, i.paid_amount, i.balance_amount, i.status,
            i.student_id, p.full_name AS student_name, p.roll_number, p.class AS class_name,
            i.created_at,
            public.fn_get_student_wallet_balance(p_school_id, i.student_id) AS student_advance_balance
        FROM public.student_fee_invoices i
        JOIN public.profiles p ON i.student_id = p.id
        WHERE i.school_id = p_school_id
          AND (p_status IS NULL OR p_status IN ('All Status', 'All', '') OR i.status = p_status)
          AND (
              p_search IS NULL OR p_search = '' OR (
                  i.invoice_number ILIKE '%' || p_search || '%' OR
                  p.full_name ILIKE '%' || p_search || '%' OR
                  p.roll_number::text ILIKE '%' || p_search || '%' OR
                  i.title ILIKE '%' || p_search || '%'
              )
          )
    ),
    counted AS (
        SELECT COUNT(*) AS total_count FROM filtered
    ),
    sorted_page AS (
        SELECT f.*, c.total_count
        FROM filtered f
        CROSS JOIN counted c
        ORDER BY
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'invoice_number' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN LOWER(COALESCE(f.invoice_number, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'invoice_number' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN LOWER(COALESCE(f.invoice_number, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'student_name' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN LOWER(COALESCE(f.student_name, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'student_name' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN LOWER(COALESCE(f.student_name, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'title' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN LOWER(COALESCE(f.title, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'title' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN LOWER(COALESCE(f.title, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'due_date' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN f.due_date END ASC NULLS LAST,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'due_date' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN f.due_date END DESC NULLS LAST,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'total_billed' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN COALESCE(f.total_billed, 0) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'total_billed' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN COALESCE(f.total_billed, 0) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'paid_amount' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN COALESCE(f.paid_amount, 0) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'paid_amount' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN COALESCE(f.paid_amount, 0) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'balance_amount' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN COALESCE(f.balance_amount, 0) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'balance_amount' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN COALESCE(f.balance_amount, 0) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'status' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN LOWER(COALESCE(f.status, '')) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'status' AND UPPER(COALESCE(p_sort_order, 'DESC')) <> 'ASC' THEN LOWER(COALESCE(f.status, '')) END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'created_at' AND UPPER(COALESCE(p_sort_order, 'DESC')) = 'ASC' THEN f.created_at END ASC,
            f.created_at DESC, f.id ASC
        LIMIT v_clean_size OFFSET v_offset
    )
    SELECT
        MAX(sp.total_count),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'id', sp.id,
                    'invoice_number', sp.invoice_number,
                    'title', sp.title,
                    'fee_type', sp.fee_type,
                    'fee_plan', sp.fee_plan,
                    'due_date', sp.due_date,
                    'total_billed', sp.total_billed,
                    'paid_amount', sp.paid_amount,
                    'balance_amount', sp.balance_amount,
                    'status', sp.status,
                    'student_id', sp.student_id,
                    'student_name', sp.student_name,
                    'roll_number', sp.roll_number,
                    'class_name', sp.class_name,
                    'created_at', sp.created_at,
                    'student_advance_balance', sp.student_advance_balance
                )
            ), '[]'::jsonb
        ) INTO v_total_items, v_invoices
    FROM sorted_page sp;

    v_total_items := COALESCE(v_total_items, 0);
    IF v_total_items > 0 THEN
        v_total_pages := CEIL(v_total_items::numeric / v_clean_size);
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'invoices', v_invoices,
        'pagination', jsonb_build_object(
            'page', v_clean_page,
            'page_size', v_clean_size,
            'total_items', v_total_items,
            'total_pages', v_total_pages
        )
    );
END;
$function$
;

DROP FUNCTION IF EXISTS public.fn_list_student_fee_structures(uuid);
DROP FUNCTION IF EXISTS public.fn_list_student_fee_structures(uuid, text, text, text, text);
CREATE OR REPLACE FUNCTION public.fn_list_student_fee_structures(
    p_school_id uuid,
    p_class_grade text DEFAULT NULL::text,
    p_section_name text DEFAULT NULL::text,
    p_frequency_type text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'default'::text,
    p_sort_order text DEFAULT 'ASC'::text
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_structures JSONB := '[]'::jsonb;
    v_summary JSONB;
    v_total_annual NUMERIC(14,2) := 0.0;
    v_monthly_annual NUMERIC(14,2) := 0.0;
    v_quarterly_annual NUMERIC(14,2) := 0.0;
    v_half_yearly_annual NUMERIC(14,2) := 0.0;
    v_annual_total NUMERIC(14,2) := 0.0;
    v_one_time_total NUMERIC(14,2) := 0.0;
    v_total_heads INT := 0;
    v_sb TEXT := LOWER(TRIM(COALESCE(NULLIF(p_sort_by, ''), 'default')));
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_order, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    WITH matching_heads AS (
        SELECT
            s.id,
            s.school_id,
            s.fee_name,
            s.fee_type,
            COALESCE(s.class_grade, 'All Classes') AS class_grade,
            COALESCE(s.section_name, 'All Sections') AS section_name,
            COALESCE(s.billing_cycle, 'Monthly') AS billing_cycle,
            COALESCE(s.frequency_type, 'Monthly') AS frequency_type,
            COALESCE(s.amount, 0.0) AS amount,
            -- Calculate annual commitment based on custom installment count if present, else standard multiplier
            CASE 
                WHEN s.installment_dates IS NOT NULL AND jsonb_array_length(s.installment_dates) > 0 
                    THEN COALESCE(s.amount, 0.0) * jsonb_array_length(s.installment_dates)
                WHEN COALESCE(s.frequency_type, 'Monthly') = 'One-Time' THEN COALESCE(s.amount, 0.0)
                WHEN COALESCE(s.frequency_type, 'Monthly') = 'Monthly' THEN COALESCE(s.amount, 0.0) * 12.0
                WHEN COALESCE(s.frequency_type, 'Monthly') = 'Quarterly' THEN COALESCE(s.amount, 0.0) * 4.0
                WHEN COALESCE(s.frequency_type, 'Monthly') = 'Half-Yearly' THEN COALESCE(s.amount, 0.0) * 2.0
                WHEN COALESCE(s.frequency_type, 'Monthly') = 'Annual' THEN COALESCE(s.amount, 0.0)
                ELSE COALESCE(s.amount, 0.0) * 12.0
            END AS annual_commitment,
            COALESCE(s.due_day_of_cycle, 10) AS due_day_of_cycle,
            COALESCE(s.grace_period_days, 5) AS grace_period_days,
            COALESCE(s.late_fine_amount, 0.0) AS late_fine_amount,
            COALESCE(s.late_fine_type, 'FLAT') AS late_fine_type,
            COALESCE(s.is_mandatory, true) AS is_mandatory,
            COALESCE(s.is_refundable, false) AS is_refundable,
            s.description,
            COALESCE(s.status, 'ACTIVE') AS status,
            COALESCE(s.academic_year, '2026-27') AS academic_year,
            COALESCE(s.academic_start_date, '2026-04-01'::date) AS academic_start_date,
            COALESCE(s.installment_dates, '[]'::jsonb) AS installment_dates,
            COALESCE(s.reminder_stages, '{"d_10": true, "d_5": true, "d_2": true, "d_1": true, "d_due": true, "d_overdue": true}'::jsonb) AS reminder_stages,
            CASE 
                WHEN s.installment_dates IS NOT NULL AND jsonb_array_length(s.installment_dates) > 0 
                    THEN jsonb_array_length(s.installment_dates)
                WHEN COALESCE(s.frequency_type, 'Monthly') = 'Monthly' THEN 12
                WHEN COALESCE(s.frequency_type, 'Monthly') = 'Quarterly' THEN 4
                WHEN COALESCE(s.frequency_type, 'Monthly') = 'Half-Yearly' THEN 2
                ELSE 1
            END AS installment_count,
            s.created_at,
            s.updated_at
        FROM public.student_fee_structures s
        WHERE s.school_id = p_school_id
          AND s.status = 'ACTIVE'
          AND (p_class_grade IS NULL OR p_class_grade = '' OR p_class_grade = 'All Classes' 
               OR s.class_grade = 'All Classes' OR s.class_grade = p_class_grade)
          AND (p_section_name IS NULL OR p_section_name = '' OR p_section_name = 'All Sections' 
               OR s.section_name = 'All Sections' OR s.section_name = p_section_name)
          AND (p_frequency_type IS NULL OR p_frequency_type = '' OR p_frequency_type = 'All' 
               OR s.frequency_type = p_frequency_type)
          AND (p_search IS NULL OR p_search = '' 
               OR s.fee_name ILIKE '%' || p_search || '%' 
               OR s.fee_type ILIKE '%' || p_search || '%'
               OR s.class_grade ILIKE '%' || p_search || '%')
    ),
    ordered_heads AS (
        SELECT m.*,
            ROW_NUMBER() OVER (ORDER BY
                CASE WHEN v_sb IN ('fee_name', 'name') AND v_sd = 'ASC' THEN LOWER(COALESCE(m.fee_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sb IN ('fee_name', 'name') AND v_sd = 'DESC' THEN LOWER(COALESCE(m.fee_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'fee_type' AND v_sd = 'ASC' THEN LOWER(COALESCE(m.fee_type, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'fee_type' AND v_sd = 'DESC' THEN LOWER(COALESCE(m.fee_type, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'class_grade' AND v_sd = 'ASC' THEN LOWER(COALESCE(m.class_grade, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'class_grade' AND v_sd = 'DESC' THEN LOWER(COALESCE(m.class_grade, '')) END DESC NULLS LAST,
                CASE WHEN v_sb IN ('frequency_type', 'billing_cycle') AND v_sd = 'ASC' THEN LOWER(COALESCE(m.frequency_type, '')) END ASC NULLS LAST,
                CASE WHEN v_sb IN ('frequency_type', 'billing_cycle') AND v_sd = 'DESC' THEN LOWER(COALESCE(m.frequency_type, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'amount' AND v_sd = 'ASC' THEN COALESCE(m.amount, 0) END ASC NULLS LAST,
                CASE WHEN v_sb = 'amount' AND v_sd = 'DESC' THEN COALESCE(m.amount, 0) END DESC NULLS LAST,
                CASE WHEN v_sb = 'annual_commitment' AND v_sd = 'ASC' THEN COALESCE(m.annual_commitment, 0) END ASC NULLS LAST,
                CASE WHEN v_sb = 'annual_commitment' AND v_sd = 'DESC' THEN COALESCE(m.annual_commitment, 0) END DESC NULLS LAST,
                CASE WHEN v_sb = 'installment_count' AND v_sd = 'ASC' THEN COALESCE(m.installment_count, 0) END ASC NULLS LAST,
                CASE WHEN v_sb = 'installment_count' AND v_sd = 'DESC' THEN COALESCE(m.installment_count, 0) END DESC NULLS LAST,
                CASE WHEN v_sb = 'due_day_of_cycle' AND v_sd = 'ASC' THEN COALESCE(m.due_day_of_cycle, 0) END ASC NULLS LAST,
                CASE WHEN v_sb = 'due_day_of_cycle' AND v_sd = 'DESC' THEN COALESCE(m.due_day_of_cycle, 0) END DESC NULLS LAST,
                CASE WHEN v_sb = 'created_at' AND v_sd = 'ASC' THEN m.created_at END ASC NULLS LAST,
                CASE WHEN v_sb = 'created_at' AND v_sd = 'DESC' THEN m.created_at END DESC NULLS LAST,
                CASE WHEN m.class_grade = 'All Classes' THEN 2 ELSE 1 END ASC,
                LOWER(COALESCE(m.fee_name, '')) ASC,
                m.id ASC
            ) AS _rn
        FROM matching_heads m
    )
    SELECT
        COALESCE(jsonb_agg(to_jsonb(m) - '_rn' ORDER BY m._rn), '[]'::jsonb),
        COUNT(*),
        COALESCE(SUM(m.annual_commitment), 0.0),
        COALESCE(SUM(CASE WHEN m.frequency_type = 'Monthly' THEN m.annual_commitment ELSE 0.0 END), 0.0),
        COALESCE(SUM(CASE WHEN m.frequency_type = 'Quarterly' THEN m.annual_commitment ELSE 0.0 END), 0.0),
        COALESCE(SUM(CASE WHEN m.frequency_type = 'Half-Yearly' THEN m.annual_commitment ELSE 0.0 END), 0.0),
        COALESCE(SUM(CASE WHEN m.frequency_type = 'Annual' THEN m.annual_commitment ELSE 0.0 END), 0.0),
        COALESCE(SUM(CASE WHEN m.frequency_type = 'One-Time' THEN m.annual_commitment ELSE 0.0 END), 0.0)
    INTO
        v_structures,
        v_total_heads,
        v_total_annual,
        v_monthly_annual,
        v_quarterly_annual,
        v_half_yearly_annual,
        v_annual_total,
        v_one_time_total
    FROM ordered_heads m;

    v_summary := jsonb_build_object(
        'cohort_class', COALESCE(p_class_grade, 'All Classes'),
        'cohort_section', COALESCE(p_section_name, 'All Sections'),
        'total_fee_heads', v_total_heads,
        'total_annual_liability', v_total_annual,
        'monthly_annual_total', v_monthly_annual,
        'monthly_rate', ROUND(v_monthly_annual / 12.0, 2),
        'quarterly_annual_total', v_quarterly_annual,
        'quarterly_rate', ROUND(v_quarterly_annual / 4.0, 2),
        'half_yearly_annual_total', v_half_yearly_annual,
        'annual_charges_total', v_annual_total,
        'one_time_admission_total', v_one_time_total
    );

    RETURN jsonb_build_object(
        'success', true,
        'structures', v_structures,
        'summary', v_summary
    );
END;
$function$
;

DROP FUNCTION IF EXISTS public.fn_platform_module_categories_list();
DROP FUNCTION IF EXISTS public.fn_platform_module_categories_list(text, text);
CREATE OR REPLACE FUNCTION public.fn_platform_module_categories_list(
    p_sort_by text DEFAULT 'name'::text,
    p_sort_dir text DEFAULT 'ASC'::text
)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
AS $function$
    SELECT COALESCE(
        jsonb_agg(
            row_to_json(c)
            ORDER BY
                CASE WHEN LOWER(COALESCE(p_sort_by, 'name')) = 'name' AND UPPER(COALESCE(p_sort_dir, 'ASC')) = 'ASC' THEN LOWER(COALESCE(c.name, '')) END ASC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'name')) = 'name' AND UPPER(COALESCE(p_sort_dir, 'ASC')) <> 'ASC' THEN LOWER(COALESCE(c.name, '')) END DESC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'name')) = 'description' AND UPPER(COALESCE(p_sort_dir, 'ASC')) = 'ASC' THEN LOWER(COALESCE(c.description, '')) END ASC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'name')) = 'description' AND UPPER(COALESCE(p_sort_dir, 'ASC')) <> 'ASC' THEN LOWER(COALESCE(c.description, '')) END DESC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'name')) = 'status' AND UPPER(COALESCE(p_sort_dir, 'ASC')) = 'ASC' THEN LOWER(COALESCE(c.status, '')) END ASC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'name')) = 'status' AND UPPER(COALESCE(p_sort_dir, 'ASC')) <> 'ASC' THEN LOWER(COALESCE(c.status, '')) END DESC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'name')) = 'created_at' AND UPPER(COALESCE(p_sort_dir, 'ASC')) = 'ASC' THEN c.created_at END ASC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'name')) = 'created_at' AND UPPER(COALESCE(p_sort_dir, 'ASC')) <> 'ASC' THEN c.created_at END DESC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'name')) = 'updated_at' AND UPPER(COALESCE(p_sort_dir, 'ASC')) = 'ASC' THEN c.updated_at END ASC NULLS LAST,
                CASE WHEN LOWER(COALESCE(p_sort_by, 'name')) = 'updated_at' AND UPPER(COALESCE(p_sort_dir, 'ASC')) <> 'ASC' THEN c.updated_at END DESC NULLS LAST,
                LOWER(COALESCE(c.name, '')) ASC
        ),
        '[]'::jsonb
    )
    FROM public.module_categories c;
$function$
;

DROP FUNCTION IF EXISTS public.fn_platform_get_infra_overview(text, text, text);
CREATE OR REPLACE FUNCTION public.fn_platform_get_infra_overview(
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_region text DEFAULT NULL::text,
    p_ep_sort_by text DEFAULT 'hits'::text,
    p_ep_sort_dir text DEFAULT 'DESC'::text,
    p_inst_sort_by text DEFAULT 'requests_24h'::text,
    p_inst_sort_dir text DEFAULT 'DESC'::text
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
DECLARE
    v_servers JSONB;
    v_alerts JSONB;
    v_schools JSONB;
    v_chart_data JSONB;
    v_hourly_chart JSONB;
    v_http_24h JSONB;
    v_top_endpoints JSONB;
    v_recent_errors JSONB;
    v_pg_health JSONB;
    v_active_queries JSONB;
    v_backups_health JSONB;
    v_total_schools INT := 0;
    v_active_schools INT := 0;
    v_req_24h BIGINT := 0;
    v_req_7d BIGINT := 0;
    v_err_5xx_24h BIGINT := 0;
    v_err_4xx_24h BIGINT := 0;
    v_avg_ms_24h NUMERIC := 0;
    v_p95_ms_24h NUMERIC := 0;
    v_p99_ms_24h NUMERIC := 0;
    v_rpm NUMERIC := 0;
    v_ep_sb TEXT := LOWER(TRIM(COALESCE(NULLIF(p_ep_sort_by, ''), 'hits')));
    v_ep_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_ep_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_inst_sb TEXT := LOWER(TRIM(COALESCE(NULLIF(p_inst_sort_by, ''), 'requests_24h')));
    v_inst_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_inst_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    -- 1. Registered server nodes (enriched by Python live Docker/psutil telemetry)
    SELECT COALESCE(jsonb_agg(row_to_json(s) ORDER BY s.name), '[]'::jsonb)
    INTO v_servers
    FROM public.infra_servers s
    WHERE (p_search IS NULL OR s.name ILIKE '%' || p_search || '%' OR s.ip_address ILIKE '%' || p_search || '%')
      AND (p_status IS NULL OR LOWER(p_status) IN ('all', 'all status') OR LOWER(s.status) = LOWER(p_status))
      AND (p_region IS NULL OR LOWER(p_region) IN ('all', 'all regions') OR LOWER(s.region) = LOWER(p_region));

    -- 2. Active infrastructure alerts (properly coalesce institute name)
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', a.id,
        'school_id', a.school_id,
        'school_name', COALESCE(sc.name, 'Platform Cluster'),
        'institute', COALESCE(sc.name, 'Platform Cluster'),
        'title', a.title,
        'severity', COALESCE(a.severity, 'warning'),
        'source', 'database',
        'is_active', a.is_active,
        'created_at', a.created_at
    ) ORDER BY a.created_at DESC), '[]'::jsonb)
    INTO v_alerts
    FROM public.infra_alerts a
    LEFT JOIN public.schools sc ON sc.id = a.school_id
    WHERE a.is_active = TRUE;

    -- 3. School counts & live per-school telemetry from api_request_logs + school_storage_usage
    SELECT
        COUNT(*) FILTER (WHERE sc.deleted_at IS NULL),
        COUNT(*) FILTER (WHERE sc.deleted_at IS NULL AND LOWER(COALESCE(sc.subscription_status, 'active')) IN ('active', 'trial'))
    INTO v_total_schools, v_active_schools
    FROM public.schools sc;

    WITH req_by_school AS (
        SELECT
            p.school_id,
            COUNT(l.id)::bigint AS req_count_24h,
            ROUND(COALESCE(AVG(l.response_time_ms), 0)::numeric, 1) AS avg_ms,
            ROUND(COALESCE(PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY l.response_time_ms), 0)::numeric, 1) AS p95_ms,
            COUNT(*) FILTER (WHERE l.status_code >= 500)::bigint AS err_5xx,
            COUNT(*) FILTER (WHERE l.status_code >= 400 AND l.status_code < 500)::bigint AS err_4xx,
            COUNT(DISTINCT l.user_id) FILTER (WHERE l.created_at >= NOW() - INTERVAL '15 minutes')::int AS active_users_15m
        FROM public.api_request_logs l
        JOIN public.profiles p ON p.id = l.user_id
        WHERE l.created_at >= NOW() - INTERVAL '24 hours'
          AND p.school_id IS NOT NULL
        GROUP BY p.school_id
    ),
    alert_by_school AS (
        SELECT school_id, COUNT(*)::int AS alert_cnt
        FROM public.infra_alerts
        WHERE is_active = TRUE AND school_id IS NOT NULL
        GROUP BY school_id
    ),
    school_rows AS (
        SELECT
            sc.id AS school_id,
            sc.name,
            COALESCE(sc.school_code, '') AS school_code,
            LOWER(COALESCE(sc.subscription_status, 'active')) AS subscription_status,
            COALESCE(r.req_count_24h, 0) AS requests_24h,
            COALESCE(r.avg_ms, 0) AS response_ms,
            COALESCE(r.p95_ms, 0) AS p95_ms,
            COALESCE(r.err_5xx, 0) AS err_5xx_24h,
            COALESCE(r.err_4xx, 0) AS err_4xx_24h,
            COALESCE(r.active_users_15m, 0) AS active_users_15m,
            ROUND((COALESCE(su.file_storage_mb, 0) + COALESCE(su.db_size_mb, 0))::numeric, 2) AS used_mb,
            ROUND(COALESCE(su.quota_mb, 5120)::numeric, 0) AS quota_mb,
            COALESCE(su.db_rows_estimate, 0) AS db_rows_estimate,
            COALESCE(al.alert_cnt, 0) AS alerts_count,
            CASE
                WHEN LOWER(COALESCE(sc.subscription_status, 'active')) NOT IN ('active', 'trial') OR COALESCE(r.err_5xx, 0) > 25 THEN 'critical'
                WHEN COALESCE(al.alert_cnt, 0) > 0 OR COALESCE(r.avg_ms, 0) > 500 OR COALESCE(r.err_5xx, 0) > 0 THEN 'warning'
                ELSE 'healthy'
            END AS computed_status,
            CASE
                WHEN COALESCE(r.req_count_24h, 0) > 0
                    THEN GREATEST(95.0, LEAST(100.0, ROUND(((1.0 - (COALESCE(r.err_5xx, 0)::numeric / GREATEST(r.req_count_24h, 1))) * 100.0)::numeric, 2)))
                ELSE 100.0
            END AS uptime_pct
        FROM public.schools sc
        LEFT JOIN req_by_school r ON r.school_id = sc.id
        LEFT JOIN public.school_storage_usage su ON su.school_id = sc.id
        LEFT JOIN alert_by_school al ON al.school_id = sc.id
        WHERE sc.deleted_at IS NULL
          AND (p_search IS NULL OR sc.name ILIKE '%' || p_search || '%' OR COALESCE(sc.school_code, '') ILIKE '%' || p_search || '%')
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', sr.school_id,
        'school_id', sr.school_id,
        'name', sr.name,
        'school_code', sr.school_code,
        'subscription_status', sr.subscription_status,
        'status', INITCAP(sr.computed_status),
        'uptime', sr.uptime_pct,
        'response_ms', sr.response_ms,
        'p95_ms', sr.p95_ms,
        'requests_24h', sr.requests_24h,
        'err_5xx_24h', sr.err_5xx_24h,
        'err_4xx_24h', sr.err_4xx_24h,
        'active_users_15m', sr.active_users_15m,
        'storage_mb', sr.used_mb,
        'quota_mb', sr.quota_mb,
        'db_rows_estimate', sr.db_rows_estimate,
        'alerts', sr.alerts_count
    ) ORDER BY
        CASE WHEN v_inst_sb IN ('name', 'school_name', 'institute') AND v_inst_sd = 'ASC' THEN LOWER(COALESCE(sr.name, '')) END ASC NULLS LAST,
        CASE WHEN v_inst_sb IN ('name', 'school_name', 'institute') AND v_inst_sd = 'DESC' THEN LOWER(COALESCE(sr.name, '')) END DESC NULLS LAST,
        CASE WHEN v_inst_sb = 'school_code' AND v_inst_sd = 'ASC' THEN LOWER(COALESCE(sr.school_code, '')) END ASC NULLS LAST,
        CASE WHEN v_inst_sb = 'school_code' AND v_inst_sd = 'DESC' THEN LOWER(COALESCE(sr.school_code, '')) END DESC NULLS LAST,
        CASE WHEN v_inst_sb IN ('status', 'computed_status') AND v_inst_sd = 'ASC' THEN LOWER(COALESCE(sr.computed_status, '')) END ASC NULLS LAST,
        CASE WHEN v_inst_sb IN ('status', 'computed_status') AND v_inst_sd = 'DESC' THEN LOWER(COALESCE(sr.computed_status, '')) END DESC NULLS LAST,
        CASE WHEN v_inst_sb IN ('uptime', 'uptime_pct') AND v_inst_sd = 'ASC' THEN COALESCE(sr.uptime_pct, 0) END ASC NULLS LAST,
        CASE WHEN v_inst_sb IN ('uptime', 'uptime_pct') AND v_inst_sd = 'DESC' THEN COALESCE(sr.uptime_pct, 0) END DESC NULLS LAST,
        CASE WHEN v_inst_sb IN ('response_ms', 'latency') AND v_inst_sd = 'ASC' THEN COALESCE(sr.response_ms, 0) END ASC NULLS LAST,
        CASE WHEN v_inst_sb IN ('response_ms', 'latency') AND v_inst_sd = 'DESC' THEN COALESCE(sr.response_ms, 0) END DESC NULLS LAST,
        CASE WHEN v_inst_sb = 'p95_ms' AND v_inst_sd = 'ASC' THEN COALESCE(sr.p95_ms, 0) END ASC NULLS LAST,
        CASE WHEN v_inst_sb = 'p95_ms' AND v_inst_sd = 'DESC' THEN COALESCE(sr.p95_ms, 0) END DESC NULLS LAST,
        CASE WHEN v_inst_sb = 'requests_24h' AND v_inst_sd = 'ASC' THEN COALESCE(sr.requests_24h, 0) END ASC NULLS LAST,
        CASE WHEN v_inst_sb = 'requests_24h' AND v_inst_sd = 'DESC' THEN COALESCE(sr.requests_24h, 0) END DESC NULLS LAST,
        CASE WHEN v_inst_sb IN ('err_5xx_24h', 'errors') AND v_inst_sd = 'ASC' THEN COALESCE(sr.err_5xx_24h, 0) END ASC NULLS LAST,
        CASE WHEN v_inst_sb IN ('err_5xx_24h', 'errors') AND v_inst_sd = 'DESC' THEN COALESCE(sr.err_5xx_24h, 0) END DESC NULLS LAST,
        CASE WHEN v_inst_sb IN ('active_users_15m', 'active_users') AND v_inst_sd = 'ASC' THEN COALESCE(sr.active_users_15m, 0) END ASC NULLS LAST,
        CASE WHEN v_inst_sb IN ('active_users_15m', 'active_users') AND v_inst_sd = 'DESC' THEN COALESCE(sr.active_users_15m, 0) END DESC NULLS LAST,
        CASE WHEN v_inst_sb IN ('storage_mb', 'used_mb', 'storage') AND v_inst_sd = 'ASC' THEN COALESCE(sr.used_mb, 0) END ASC NULLS LAST,
        CASE WHEN v_inst_sb IN ('storage_mb', 'used_mb', 'storage') AND v_inst_sd = 'DESC' THEN COALESCE(sr.used_mb, 0) END DESC NULLS LAST,
        CASE WHEN v_inst_sb = 'alerts' AND v_inst_sd = 'ASC' THEN COALESCE(sr.alerts_count, 0) END ASC NULLS LAST,
        CASE WHEN v_inst_sb = 'alerts' AND v_inst_sd = 'DESC' THEN COALESCE(sr.alerts_count, 0) END DESC NULLS LAST,
        sr.requests_24h DESC, sr.name ASC), '[]'::jsonb)
    INTO v_schools
    FROM school_rows sr
    WHERE (p_status IS NULL OR LOWER(p_status) IN ('all', 'all status') OR LOWER(sr.computed_status) = LOWER(p_status));

    -- 4. Real HTTP RED Telemetry (Last 24h & Last 7d from api_request_logs)
    SELECT
        COUNT(*) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours')::bigint,
        COUNT(*)::bigint,
        COUNT(*) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours' AND status_code >= 500)::bigint,
        COUNT(*) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours' AND status_code >= 400 AND status_code < 500)::bigint,
        ROUND(COALESCE(AVG(response_time_ms) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours'), 0)::numeric, 1),
        ROUND(COALESCE(PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY response_time_ms) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours'), 0)::numeric, 1),
        ROUND(COALESCE(PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY response_time_ms) FILTER (WHERE created_at >= NOW() - INTERVAL '24 hours'), 0)::numeric, 1),
        ROUND((COUNT(*) FILTER (WHERE created_at >= NOW() - INTERVAL '15 minutes')::numeric / 15.0), 1)
    INTO v_req_24h, v_req_7d, v_err_5xx_24h, v_err_4xx_24h, v_avg_ms_24h, v_p95_ms_24h, v_p99_ms_24h, v_rpm
    FROM public.api_request_logs
    WHERE created_at >= NOW() - INTERVAL '7 days';

    v_http_24h := jsonb_build_object(
        'requests_24h', COALESCE(v_req_24h, 0),
        'requests_7d', COALESCE(v_req_7d, 0),
        'err_5xx_24h', COALESCE(v_err_5xx_24h, 0),
        'err_4xx_24h', COALESCE(v_err_4xx_24h, 0),
        'error_rate_pct', CASE WHEN COALESCE(v_req_24h, 0) > 0 THEN ROUND((v_err_5xx_24h::numeric / v_req_24h) * 100.0, 2) ELSE 0.0 END,
        'avg_response_ms', COALESCE(v_avg_ms_24h, 0),
        'p95_response_ms', COALESCE(v_p95_ms_24h, 0),
        'p99_response_ms', COALESCE(v_p99_ms_24h, 0),
        'rpm', COALESCE(v_rpm, 0),
        'est_transfer_bytes_24h', COALESCE(v_req_24h, 0) * 18432
    );

    -- 5. Top API Endpoints in Last 24h (RED breakdown)
    SELECT COALESCE(jsonb_agg(row_to_json(ep) ORDER BY ep._rn), '[]'::jsonb)
    INTO v_top_endpoints
    FROM (
        SELECT
            sub.*,
            ROW_NUMBER() OVER (ORDER BY
                CASE WHEN v_ep_sb = 'path' AND v_ep_sd = 'ASC' THEN LOWER(COALESCE(sub.path, '')) END ASC NULLS LAST,
                CASE WHEN v_ep_sb = 'path' AND v_ep_sd = 'DESC' THEN LOWER(COALESCE(sub.path, '')) END DESC NULLS LAST,
                CASE WHEN v_ep_sb = 'method' AND v_ep_sd = 'ASC' THEN LOWER(COALESCE(sub.method, '')) END ASC NULLS LAST,
                CASE WHEN v_ep_sb = 'method' AND v_ep_sd = 'DESC' THEN LOWER(COALESCE(sub.method, '')) END DESC NULLS LAST,
                CASE WHEN v_ep_sb = 'hits' AND v_ep_sd = 'ASC' THEN sub.hits END ASC NULLS LAST,
                CASE WHEN v_ep_sb = 'hits' AND v_ep_sd = 'DESC' THEN sub.hits END DESC NULLS LAST,
                CASE WHEN v_ep_sb = 'err_5xx' AND v_ep_sd = 'ASC' THEN sub.err_5xx END ASC NULLS LAST,
                CASE WHEN v_ep_sb = 'err_5xx' AND v_ep_sd = 'DESC' THEN sub.err_5xx END DESC NULLS LAST,
                CASE WHEN v_ep_sb = 'err_4xx' AND v_ep_sd = 'ASC' THEN sub.err_4xx END ASC NULLS LAST,
                CASE WHEN v_ep_sb = 'err_4xx' AND v_ep_sd = 'DESC' THEN sub.err_4xx END DESC NULLS LAST,
                CASE WHEN v_ep_sb IN ('avg_ms', 'latency') AND v_ep_sd = 'ASC' THEN sub.avg_ms END ASC NULLS LAST,
                CASE WHEN v_ep_sb IN ('avg_ms', 'latency') AND v_ep_sd = 'DESC' THEN sub.avg_ms END DESC NULLS LAST,
                CASE WHEN v_ep_sb = 'p95_ms' AND v_ep_sd = 'ASC' THEN sub.p95_ms END ASC NULLS LAST,
                CASE WHEN v_ep_sb = 'p95_ms' AND v_ep_sd = 'DESC' THEN sub.p95_ms END DESC NULLS LAST,
                sub.hits DESC, sub.path ASC
            ) AS _rn
        FROM (
            SELECT
                path,
                method,
                COUNT(*)::bigint AS hits,
                COUNT(*) FILTER (WHERE status_code >= 500)::bigint AS err_5xx,
                COUNT(*) FILTER (WHERE status_code >= 400 AND status_code < 500)::bigint AS err_4xx,
                ROUND(AVG(response_time_ms)::numeric, 1) AS avg_ms,
                ROUND(PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY response_time_ms)::numeric, 1) AS p95_ms
            FROM public.api_request_logs
            WHERE created_at >= NOW() - INTERVAL '24 hours'
            GROUP BY path, method
        ) sub
        ORDER BY _rn
        LIMIT 25
    ) ep;

    -- 6. Recent HTTP 5xx Error Trace Feed (Last 24h)
    SELECT COALESCE(jsonb_agg(row_to_json(er)), '[]'::jsonb)
    INTO v_recent_errors
    FROM (
        SELECT
            path,
            method,
            status_code,
            ROUND(response_time_ms::numeric, 1) AS response_time_ms,
            ip_address,
            created_at
        FROM public.api_request_logs
        WHERE created_at >= NOW() - INTERVAL '24 hours'
          AND status_code >= 500
        ORDER BY created_at DESC
        LIMIT 10
    ) er;

    -- 7. 7-Day Daily Request & Latency Time-Series from live api_request_logs
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'date', agg.day_date,
        'label', TO_CHAR(agg.day_date, 'Mon DD'),
        'requests', agg.reqs,
        'err_5xx', agg.err_5xx,
        'avg_response_ms', agg.avg_ms,
        'p95_response_ms', agg.p95_ms
    ) ORDER BY agg.day_date), '[]'::jsonb)
    INTO v_chart_data
    FROM (
        SELECT
            d::date AS day_date,
            COUNT(l.id)::bigint AS reqs,
            COUNT(l.id) FILTER (WHERE l.status_code >= 500)::bigint AS err_5xx,
            ROUND(COALESCE(AVG(l.response_time_ms), 0)::numeric, 1) AS avg_ms,
            ROUND(COALESCE(PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY l.response_time_ms), 0)::numeric, 1) AS p95_ms
        FROM generate_series(NOW()::date - INTERVAL '6 days', NOW()::date, INTERVAL '1 day') AS d
        LEFT JOIN public.api_request_logs l ON l.created_at >= d::date AND l.created_at < d::date + INTERVAL '1 day'
        GROUP BY d::date
    ) agg;

    -- 8. Last 24h Hourly Bucket Series (real hourly resolution)
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'hour', TO_CHAR(agg.hr AT TIME ZONE 'Asia/Kolkata', 'HH24:00'),
        'requests', agg.reqs,
        'err_5xx', agg.err_5xx,
        'avg_response_ms', agg.avg_ms,
        'p95_response_ms', agg.p95_ms
    ) ORDER BY agg.hr), '[]'::jsonb)
    INTO v_hourly_chart
    FROM (
        SELECT
            h AS hr,
            COUNT(l.id)::bigint AS reqs,
            COUNT(l.id) FILTER (WHERE l.status_code >= 500)::bigint AS err_5xx,
            ROUND(COALESCE(AVG(l.response_time_ms), 0)::numeric, 1) AS avg_ms,
            ROUND(COALESCE(PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY l.response_time_ms), 0)::numeric, 1) AS p95_ms
        FROM generate_series(DATE_TRUNC('hour', NOW() - INTERVAL '23 hours'), DATE_TRUNC('hour', NOW()), INTERVAL '1 hour') AS h
        LEFT JOIN public.api_request_logs l ON l.created_at >= h AND l.created_at < h + INTERVAL '1 hour'
        GROUP BY h
    ) agg;

    -- 9. Live PostgreSQL Health & Connection Pool Saturation
    SELECT jsonb_build_object(
        'db_name', d.datname,
        'db_size_bytes', pg_database_size(d.datname),
        'db_size_pretty', pg_size_pretty(pg_database_size(d.datname)),
        'numbackends', d.numbackends,
        'active_connections', (SELECT COUNT(*) FROM pg_stat_activity WHERE datname = current_database() AND state = 'active'),
        'idle_connections', (SELECT COUNT(*) FROM pg_stat_activity WHERE datname = current_database() AND state = 'idle'),
        'waiting_connections', (SELECT COUNT(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event IS NOT NULL AND state = 'active'),
        'max_connections', COALESCE(NULLIF(current_setting('max_connections', true), '')::int, 100),
        'cache_hit_ratio_pct', CASE WHEN (d.blks_hit + d.blks_read) > 0 THEN ROUND((d.blks_hit::numeric / (d.blks_hit + d.blks_read)) * 100.0, 2) ELSE 100.0 END,
        'xact_commit', d.xact_commit,
        'xact_rollback', d.xact_rollback,
        'deadlocks', d.deadlocks
    )
    INTO v_pg_health
    FROM pg_stat_database d
    WHERE d.datname = current_database()
    LIMIT 1;

    -- 10. Top Active Queries in PostgreSQL (live operational introspection)
    SELECT COALESCE(jsonb_agg(row_to_json(q)), '[]'::jsonb)
    INTO v_active_queries
    FROM (
        SELECT
            pid,
            COALESCE(usename, 'postgres') AS username,
            COALESCE(application_name, '') AS app,
            COALESCE(state, 'unknown') AS state,
            COALESCE(wait_event, '') AS wait_event,
            ROUND((EXTRACT(EPOCH FROM (NOW() - query_start)) * 1000.0)::numeric, 1) AS duration_ms,
            LEFT(REGEXP_REPLACE(COALESCE(query, ''), '\s+', ' ', 'g'), 140) AS query_preview
        FROM pg_stat_activity
        WHERE datname = current_database()
          AND pid <> pg_backend_pid()
          AND state = 'active'
          AND query_start IS NOT NULL
        ORDER BY duration_ms DESC
        LIMIT 8
    ) q;

    -- 11. Real Backup Pipeline Health
    SELECT jsonb_build_object(
        'total_backups', COUNT(*)::int,
        'verified_backups', COUNT(*) FILTER (WHERE status = 'verified')::int,
        'failed_backups', COUNT(*) FILTER (WHERE status = 'failed')::int,
        'last_backup_at', MAX(created_at),
        'last_status', COALESCE((SELECT status FROM public.backup_records ORDER BY created_at DESC LIMIT 1), 'none'),
        'last_size_mb', COALESCE((SELECT size_mb FROM public.backup_records ORDER BY created_at DESC LIMIT 1), 0)
    )
    INTO v_backups_health
    FROM public.backup_records;

    RETURN jsonb_build_object(
        'servers', v_servers,
        'alerts', v_alerts,
        'schools_summary', jsonb_build_object(
            'total', v_total_schools,
            'active', v_active_schools,
            'inactive', GREATEST(0, v_total_schools - v_active_schools)
        ),
        'institutions', v_schools,
        'http_telemetry', v_http_24h,
        'top_endpoints', v_top_endpoints,
        'recent_errors', v_recent_errors,
        'chart_data', v_chart_data,
        'hourly_chart', v_hourly_chart,
        'pg_health', COALESCE(v_pg_health, '{}'::jsonb),
        'active_queries', v_active_queries,
        'backups_health', COALESCE(v_backups_health, '{}'::jsonb)
    );
END;
$function$
;

DROP FUNCTION IF EXISTS public.sp_list_compliance_certificates(uuid, character varying, character varying, character varying, integer, integer);
CREATE OR REPLACE FUNCTION public.sp_list_compliance_certificates(
    p_school_id uuid,
    p_category character varying DEFAULT NULL::character varying,
    p_status character varying DEFAULT NULL::character varying,
    p_search character varying DEFAULT NULL::character varying,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_sort_by character varying DEFAULT 'expiry_date'::character varying,
    p_sort_dir character varying DEFAULT 'ASC'::character varying
)
 RETURNS TABLE(total_count bigint, records jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_offset INT;
    v_total BIGINT;
    v_records JSONB;
    v_sb TEXT := LOWER(TRIM(COALESCE(NULLIF(p_sort_by, ''), 'expiry_date')));
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
BEGIN
    v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1);

    SELECT COUNT(*)
    INTO v_total
    FROM public.compliance_certificates cc
    WHERE cc.school_id = p_school_id
      AND cc.deleted_at IS NULL
      AND (p_category IS NULL OR p_category = '' OR p_category ILIKE 'All%' OR cc.category ILIKE p_category)
      AND (p_status IS NULL OR p_status = '' OR p_status ILIKE 'All%' OR cc.status ILIKE p_status)
      AND (p_search IS NULL OR p_search = '' OR 
           cc.certificate_code ILIKE '%' || p_search || '%' OR
           cc.title ILIKE '%' || p_search || '%' OR
           cc.issuing_authority ILIKE '%' || p_search || '%' OR
           cc.certificate_number ILIKE '%' || p_search || '%');

    SELECT COALESCE(jsonb_agg(sub.r ORDER BY sub._rn), '[]'::JSONB)
    INTO v_records
    FROM (
        SELECT jsonb_build_object(
            'id', cc.id,
            'certificate_code', cc.certificate_code,
            'title', cc.title,
            'category', cc.category,
            'issuing_authority', cc.issuing_authority,
            'certificate_number', cc.certificate_number,
            'building_id', cc.building_id,
            'location_display', cc.location_display,
            'issue_date', cc.issue_date,
            'expiry_date', cc.expiry_date,
            'status', cc.status,
            'days_to_expiry', (cc.expiry_date - CURRENT_DATE),
            'document_url', cc.document_url,
            'notes', cc.notes,
            'created_at', cc.created_at
        ) AS r,
        ROW_NUMBER() OVER (ORDER BY
            CASE WHEN v_sb = 'certificate_code' AND v_sd = 'ASC' THEN LOWER(COALESCE(cc.certificate_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'certificate_code' AND v_sd = 'DESC' THEN LOWER(COALESCE(cc.certificate_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(cc.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(cc.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'category' AND v_sd = 'ASC' THEN LOWER(COALESCE(cc.category, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'category' AND v_sd = 'DESC' THEN LOWER(COALESCE(cc.category, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'issuing_authority' AND v_sd = 'ASC' THEN LOWER(COALESCE(cc.issuing_authority, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'issuing_authority' AND v_sd = 'DESC' THEN LOWER(COALESCE(cc.issuing_authority, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'certificate_number' AND v_sd = 'ASC' THEN LOWER(COALESCE(cc.certificate_number, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'certificate_number' AND v_sd = 'DESC' THEN LOWER(COALESCE(cc.certificate_number, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'issue_date' AND v_sd = 'ASC' THEN cc.issue_date END ASC NULLS LAST,
            CASE WHEN v_sb = 'issue_date' AND v_sd = 'DESC' THEN cc.issue_date END DESC NULLS LAST,
            CASE WHEN v_sb IN ('expiry_date', 'days_to_expiry') AND v_sd = 'ASC' THEN cc.expiry_date END ASC NULLS LAST,
            CASE WHEN v_sb IN ('expiry_date', 'days_to_expiry') AND v_sd = 'DESC' THEN cc.expiry_date END DESC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(cc.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(cc.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'created_at' AND v_sd = 'ASC' THEN cc.created_at END ASC NULLS LAST,
            CASE WHEN v_sb = 'created_at' AND v_sd = 'DESC' THEN cc.created_at END DESC NULLS LAST,
            cc.expiry_date ASC NULLS LAST, cc.id ASC
        ) AS _rn
        FROM public.compliance_certificates cc
        WHERE cc.school_id = p_school_id
          AND cc.deleted_at IS NULL
          AND (p_category IS NULL OR p_category = '' OR p_category ILIKE 'All%' OR cc.category ILIKE p_category)
          AND (p_status IS NULL OR p_status = '' OR p_status ILIKE 'All%' OR cc.status ILIKE p_status)
          AND (p_search IS NULL OR p_search = '' OR 
               cc.certificate_code ILIKE '%' || p_search || '%' OR
               cc.title ILIKE '%' || p_search || '%' OR
               cc.issuing_authority ILIKE '%' || p_search || '%' OR
               cc.certificate_number ILIKE '%' || p_search || '%')
        ORDER BY _rn
        LIMIT p_page_size OFFSET v_offset
    ) sub;

    RETURN QUERY SELECT v_total, v_records;
END;
$function$
;

DROP FUNCTION IF EXISTS public.sp_list_safety_drills(uuid, character varying, integer, integer);
CREATE OR REPLACE FUNCTION public.sp_list_safety_drills(
    p_school_id uuid,
    p_status character varying DEFAULT NULL::character varying,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_sort_by character varying DEFAULT 'scheduled_date'::character varying,
    p_sort_dir character varying DEFAULT 'DESC'::character varying
)
 RETURNS TABLE(total_count bigint, records jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_offset INT;
    v_total BIGINT;
    v_records JSONB;
    v_sb TEXT := LOWER(TRIM(COALESCE(NULLIF(p_sort_by, ''), 'scheduled_date')));
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1);

    SELECT COUNT(*)
    INTO v_total
    FROM public.safety_drills sd
    WHERE sd.school_id = p_school_id
      AND sd.deleted_at IS NULL
      AND (p_status IS NULL OR p_status = '' OR p_status ILIKE 'All%' OR sd.status ILIKE p_status);

    SELECT COALESCE(jsonb_agg(sub.r ORDER BY sub._rn), '[]'::JSONB)
    INTO v_records
    FROM (
        SELECT jsonb_build_object(
            'id', sd.id,
            'drill_code', sd.drill_code,
            'title', sd.title,
            'drill_type', sd.drill_type,
            'building_id', sd.building_id,
            'location_display', sd.location_display,
            'scheduled_date', sd.scheduled_date,
            'conducted_date', sd.conducted_date,
            'status', sd.status,
            'participants_count', sd.participants_count,
            'evacuation_time_seconds', sd.evacuation_time_seconds,
            'target_time_seconds', sd.target_time_seconds,
            'coordinator_name', sd.coordinator_name,
            'coordinator_role', sd.coordinator_role,
            'performance_rating', sd.performance_rating,
            'observations', sd.observations
        ) AS r,
        ROW_NUMBER() OVER (ORDER BY
            CASE WHEN v_sb = 'drill_code' AND v_sd = 'ASC' THEN LOWER(COALESCE(sd.drill_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'drill_code' AND v_sd = 'DESC' THEN LOWER(COALESCE(sd.drill_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(sd.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(sd.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'drill_type' AND v_sd = 'ASC' THEN LOWER(COALESCE(sd.drill_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'drill_type' AND v_sd = 'DESC' THEN LOWER(COALESCE(sd.drill_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'location_display' AND v_sd = 'ASC' THEN LOWER(COALESCE(sd.location_display, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'location_display' AND v_sd = 'DESC' THEN LOWER(COALESCE(sd.location_display, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'scheduled_date' AND v_sd = 'ASC' THEN sd.scheduled_date END ASC NULLS LAST,
            CASE WHEN v_sb = 'scheduled_date' AND v_sd = 'DESC' THEN sd.scheduled_date END DESC NULLS LAST,
            CASE WHEN v_sb = 'conducted_date' AND v_sd = 'ASC' THEN sd.conducted_date END ASC NULLS LAST,
            CASE WHEN v_sb = 'conducted_date' AND v_sd = 'DESC' THEN sd.conducted_date END DESC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(sd.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(sd.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'participants_count' AND v_sd = 'ASC' THEN COALESCE(sd.participants_count, 0) END ASC NULLS LAST,
            CASE WHEN v_sb = 'participants_count' AND v_sd = 'DESC' THEN COALESCE(sd.participants_count, 0) END DESC NULLS LAST,
            CASE WHEN v_sb = 'evacuation_time_seconds' AND v_sd = 'ASC' THEN COALESCE(sd.evacuation_time_seconds, 0) END ASC NULLS LAST,
            CASE WHEN v_sb = 'evacuation_time_seconds' AND v_sd = 'DESC' THEN COALESCE(sd.evacuation_time_seconds, 0) END DESC NULLS LAST,
            CASE WHEN v_sb = 'performance_rating' AND v_sd = 'ASC' THEN LOWER(COALESCE(sd.performance_rating, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'performance_rating' AND v_sd = 'DESC' THEN LOWER(COALESCE(sd.performance_rating, '')) END DESC NULLS LAST,
            sd.scheduled_date DESC NULLS LAST, sd.id ASC
        ) AS _rn
        FROM public.safety_drills sd
        WHERE sd.school_id = p_school_id
          AND sd.deleted_at IS NULL
          AND (p_status IS NULL OR p_status = '' OR p_status ILIKE 'All%' OR sd.status ILIKE p_status)
        ORDER BY _rn
        LIMIT p_page_size OFFSET v_offset
    ) sub;

    RETURN QUERY SELECT v_total, v_records;
END;
$function$
;

DROP FUNCTION IF EXISTS public.sp_list_safety_incidents(uuid, character varying, character varying, character varying, integer, integer);
CREATE OR REPLACE FUNCTION public.sp_list_safety_incidents(
    p_school_id uuid,
    p_severity character varying DEFAULT NULL::character varying,
    p_status character varying DEFAULT NULL::character varying,
    p_search character varying DEFAULT NULL::character varying,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_sort_by character varying DEFAULT 'incident_time'::character varying,
    p_sort_dir character varying DEFAULT 'DESC'::character varying
)
 RETURNS TABLE(total_count bigint, records jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_offset INT;
    v_total BIGINT;
    v_records JSONB;
    v_sb TEXT := LOWER(TRIM(COALESCE(NULLIF(p_sort_by, ''), 'incident_time')));
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1);

    SELECT COUNT(*)
    INTO v_total
    FROM public.safety_incidents si
    WHERE si.school_id = p_school_id
      AND si.deleted_at IS NULL
      AND (p_severity IS NULL OR p_severity = '' OR p_severity ILIKE 'All%' OR si.severity ILIKE p_severity)
      AND (p_status IS NULL OR p_status = '' OR p_status ILIKE 'All%' OR si.status ILIKE p_status)
      AND (p_search IS NULL OR p_search = '' OR 
           si.incident_code ILIKE '%' || p_search || '%' OR
           si.title ILIKE '%' || p_search || '%' OR
           si.location_display ILIKE '%' || p_search || '%' OR
           si.reported_by_name ILIKE '%' || p_search || '%');

    SELECT COALESCE(jsonb_agg(sub.r ORDER BY sub._rn), '[]'::JSONB)
    INTO v_records
    FROM (
        SELECT jsonb_build_object(
            'id', si.id,
            'incident_code', si.incident_code,
            'title', si.title,
            'severity', si.severity,
            'incident_type', si.incident_type,
            'building_id', si.building_id,
            'location_display', si.location_display,
            'reported_by_name', si.reported_by_name,
            'reported_by_role', si.reported_by_role,
            'incident_time', si.incident_time,
            'status', si.status,
            'description', si.description,
            'immediate_action_taken', si.immediate_action_taken,
            'preventive_measures', si.preventive_measures,
            'victims_count', si.victims_count,
            'first_aid_provided', si.first_aid_provided,
            'resolved_at', si.resolved_at,
            'resolved_by_name', si.resolved_by_name
        ) AS r,
        ROW_NUMBER() OVER (ORDER BY
            CASE WHEN v_sb = 'incident_code' AND v_sd = 'ASC' THEN LOWER(COALESCE(si.incident_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'incident_code' AND v_sd = 'DESC' THEN LOWER(COALESCE(si.incident_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(si.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(si.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'severity' AND v_sd = 'ASC' THEN LOWER(COALESCE(si.severity, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'severity' AND v_sd = 'DESC' THEN LOWER(COALESCE(si.severity, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'incident_type' AND v_sd = 'ASC' THEN LOWER(COALESCE(si.incident_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'incident_type' AND v_sd = 'DESC' THEN LOWER(COALESCE(si.incident_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'location_display' AND v_sd = 'ASC' THEN LOWER(COALESCE(si.location_display, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'location_display' AND v_sd = 'DESC' THEN LOWER(COALESCE(si.location_display, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'reported_by_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(si.reported_by_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'reported_by_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(si.reported_by_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'incident_time' AND v_sd = 'ASC' THEN si.incident_time END ASC NULLS LAST,
            CASE WHEN v_sb = 'incident_time' AND v_sd = 'DESC' THEN si.incident_time END DESC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(si.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(si.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'victims_count' AND v_sd = 'ASC' THEN COALESCE(si.victims_count, 0) END ASC NULLS LAST,
            CASE WHEN v_sb = 'victims_count' AND v_sd = 'DESC' THEN COALESCE(si.victims_count, 0) END DESC NULLS LAST,
            si.incident_time DESC NULLS LAST, si.id ASC
        ) AS _rn
        FROM public.safety_incidents si
        WHERE si.school_id = p_school_id
          AND si.deleted_at IS NULL
          AND (p_severity IS NULL OR p_severity = '' OR p_severity ILIKE 'All%' OR si.severity ILIKE p_severity)
          AND (p_status IS NULL OR p_status = '' OR p_status ILIKE 'All%' OR si.status ILIKE p_status)
          AND (p_search IS NULL OR p_search = '' OR 
               si.incident_code ILIKE '%' || p_search || '%' OR
               si.title ILIKE '%' || p_search || '%' OR
               si.location_display ILIKE '%' || p_search || '%' OR
               si.reported_by_name ILIKE '%' || p_search || '%')
        ORDER BY _rn
        LIMIT p_page_size OFFSET v_offset
    ) sub;

    RETURN QUERY SELECT v_total, v_records;
END;
$function$
;

DROP FUNCTION IF EXISTS public.sp_list_safety_inspections(uuid, character varying, character varying, uuid, character varying, integer, integer);
CREATE OR REPLACE FUNCTION public.sp_list_safety_inspections(
    p_school_id uuid,
    p_category character varying DEFAULT NULL::character varying,
    p_status character varying DEFAULT NULL::character varying,
    p_building_id uuid DEFAULT NULL::uuid,
    p_search character varying DEFAULT NULL::character varying,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_sort_by character varying DEFAULT 'inspection_date'::character varying,
    p_sort_dir character varying DEFAULT 'DESC'::character varying
)
 RETURNS TABLE(total_count bigint, records jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_offset INT;
    v_total BIGINT;
    v_records JSONB;
    v_sb TEXT := LOWER(TRIM(COALESCE(NULLIF(p_sort_by, ''), 'inspection_date')));
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_page_size, 1);

    SELECT COUNT(*)
    INTO v_total
    FROM public.safety_inspections si
    WHERE si.school_id = p_school_id
      AND si.deleted_at IS NULL
      AND (p_category IS NULL OR p_category = '' OR p_category ILIKE 'All%' OR si.category ILIKE p_category)
      AND (p_status IS NULL OR p_status = '' OR p_status ILIKE 'All%' OR si.status ILIKE p_status)
      AND (p_building_id IS NULL OR si.building_id = p_building_id)
      AND (p_search IS NULL OR p_search = '' OR 
           si.inspection_code ILIKE '%' || p_search || '%' OR
           si.title ILIKE '%' || p_search || '%' OR
           si.location_display ILIKE '%' || p_search || '%' OR
           si.inspector_name ILIKE '%' || p_search || '%');

    SELECT COALESCE(jsonb_agg(sub.r ORDER BY sub._rn), '[]'::JSONB)
    INTO v_records
    FROM (
        SELECT jsonb_build_object(
            'id', si.id,
            'inspection_code', si.inspection_code,
            'title', si.title,
            'category', si.category,
            'building_id', si.building_id,
            'building_name', b.name,
            'location_display', si.location_display,
            'inspector_name', si.inspector_name,
            'inspector_role', si.inspector_role,
            'inspector_user_id', si.inspector_user_id,
            'inspection_date', si.inspection_date,
            'status', si.status,
            'compliance_score', si.compliance_score,
            'findings', si.findings,
            'action_items', si.action_items,
            'next_inspection_date', si.next_inspection_date,
            'created_at', si.created_at
        ) AS r,
        ROW_NUMBER() OVER (ORDER BY
            CASE WHEN v_sb = 'inspection_code' AND v_sd = 'ASC' THEN LOWER(COALESCE(si.inspection_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'inspection_code' AND v_sd = 'DESC' THEN LOWER(COALESCE(si.inspection_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(si.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(si.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'category' AND v_sd = 'ASC' THEN LOWER(COALESCE(si.category, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'category' AND v_sd = 'DESC' THEN LOWER(COALESCE(si.category, '')) END DESC NULLS LAST,
            CASE WHEN v_sb IN ('building_name', 'location_display') AND v_sd = 'ASC' THEN LOWER(COALESCE(b.name, si.location_display, '')) END ASC NULLS LAST,
            CASE WHEN v_sb IN ('building_name', 'location_display') AND v_sd = 'DESC' THEN LOWER(COALESCE(b.name, si.location_display, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'inspector_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(si.inspector_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'inspector_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(si.inspector_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'inspection_date' AND v_sd = 'ASC' THEN si.inspection_date END ASC NULLS LAST,
            CASE WHEN v_sb = 'inspection_date' AND v_sd = 'DESC' THEN si.inspection_date END DESC NULLS LAST,
            CASE WHEN v_sb = 'next_inspection_date' AND v_sd = 'ASC' THEN si.next_inspection_date END ASC NULLS LAST,
            CASE WHEN v_sb = 'next_inspection_date' AND v_sd = 'DESC' THEN si.next_inspection_date END DESC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(si.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(si.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'compliance_score' AND v_sd = 'ASC' THEN COALESCE(si.compliance_score, 0) END ASC NULLS LAST,
            CASE WHEN v_sb = 'compliance_score' AND v_sd = 'DESC' THEN COALESCE(si.compliance_score, 0) END DESC NULLS LAST,
            CASE WHEN v_sb = 'created_at' AND v_sd = 'ASC' THEN si.created_at END ASC NULLS LAST,
            CASE WHEN v_sb = 'created_at' AND v_sd = 'DESC' THEN si.created_at END DESC NULLS LAST,
            si.inspection_date DESC NULLS LAST, si.created_at DESC NULLS LAST, si.id ASC
        ) AS _rn
        FROM public.safety_inspections si
        LEFT JOIN public.buildings b ON si.building_id = b.id
        WHERE si.school_id = p_school_id
          AND si.deleted_at IS NULL
          AND (p_category IS NULL OR p_category = '' OR p_category ILIKE 'All%' OR si.category ILIKE p_category)
          AND (p_status IS NULL OR p_status = '' OR p_status ILIKE 'All%' OR si.status ILIKE p_status)
          AND (p_building_id IS NULL OR si.building_id = p_building_id)
          AND (p_search IS NULL OR p_search = '' OR 
               si.inspection_code ILIKE '%' || p_search || '%' OR
               si.title ILIKE '%' || p_search || '%' OR
               si.location_display ILIKE '%' || p_search || '%' OR
               si.inspector_name ILIKE '%' || p_search || '%')
        ORDER BY _rn
        LIMIT p_page_size OFFSET v_offset
    ) sub;

    RETURN QUERY SELECT v_total, v_records;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_get_inbox(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_role TEXT := LOWER(COALESCE(p_actor_role, ''));
    v_view_all BOOLEAN := v_role IN ('super_admin', 'admin', 'director', 'principal');
    v_tab TEXT := UPPER(COALESCE(NULLIF(p_filters->>'tab', ''), 'ALL'));
    v_search TEXT := NULLIF(TRIM(COALESCE(p_filters->>'search', '')), '');
    v_status TEXT := NULLIF(TRIM(COALESCE(p_filters->>'status', '')), '');
    v_priority TEXT := NULLIF(TRIM(COALESCE(p_filters->>'priority', '')), '');
    v_page INTEGER := GREATEST(COALESCE((p_filters->>'page')::INTEGER, 1), 1);
    v_page_size INTEGER := LEAST(GREATEST(COALESCE((p_filters->>'page_size')::INTEGER, 15), 1), 100);
    v_offset INTEGER := (v_page - 1) * v_page_size;
    v_kpis JSONB;
    v_rows JSONB := '[]'::jsonb;
    v_total BIGINT := 0;
    v_sb TEXT := LOWER(TRIM(COALESCE(NULLIF(p_filters->>'sort_by', ''), 'last_activity_at')));
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_filters->>'sort_dir', p_filters->>'sort_order', 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    SELECT jsonb_build_object(
        'total_conversations', COUNT(*),
        'handled_by_agents', COUNT(*) FILTER (WHERE agent_handled = TRUE),
        'handled_by_ai', COUNT(*) FILTER (WHERE ai_handled = TRUE),
        'open_count', COUNT(*) FILTER (WHERE status IN ('Open', 'New', 'In Progress')),
        'waiting_in_queue', COUNT(*) FILTER (WHERE status = 'Waiting' OR handover_status = 'WAITING_FOR_AGENT'),
        'assigned_to_me', COUNT(*) FILTER (WHERE assigned_agent_id = p_actor_id),
        'unassigned_count', COUNT(*) FILTER (WHERE assigned_agent_id IS NULL AND status NOT IN ('Resolved', 'Closed')),
        'resolved_count', COUNT(*) FILTER (WHERE status IN ('Resolved', 'Closed')),
        'resolution_rate_pct', CASE WHEN COUNT(*) = 0 THEN 100.0 ELSE ROUND((100.0 * COUNT(*) FILTER (WHERE status IN ('Resolved', 'Closed')) / COUNT(*))::NUMERIC, 1) END,
        'avg_first_response_seconds', ROUND(COALESCE(AVG(EXTRACT(EPOCH FROM (first_response_at - created_at))) FILTER (WHERE first_response_at IS NOT NULL), 0)::NUMERIC, 0),
        'avg_csat', ROUND(COALESCE(AVG(csat_rating) FILTER (WHERE csat_rating IS NOT NULL), 0)::NUMERIC, 2),
        'active_visitors', (SELECT COUNT(*) FROM public.live_chat_visitors v WHERE (p_school_id IS NULL OR v.school_id = p_school_id) AND v.is_online = TRUE AND v.last_seen_at >= NOW() - INTERVAL '15 minutes')
    )
    INTO v_kpis
    FROM public.live_chat_conversations c
    WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
      AND (v_view_all OR c.assigned_agent_id = p_actor_id OR c.assigned_agent_id IS NULL);

    WITH filtered AS (
        SELECT
            c.*,
            v.anonymous_code,
            COALESCE(NULLIF(v.full_name, ''), v.anonymous_code) AS visitor_name,
            v.email AS visitor_email,
            v.mobile_number AS visitor_mobile,
            v.country AS visitor_country,
            v.is_online AS visitor_online,
            ap.full_name AS assigned_agent_name,
            t.team_name AS assigned_team_name
        FROM public.live_chat_conversations c
        JOIN public.live_chat_visitors v ON v.id = c.visitor_id
        LEFT JOIN public.profiles ap ON ap.id = c.assigned_agent_id
        LEFT JOIN public.live_chat_teams t ON t.id = c.assigned_team_id
        WHERE (p_school_id IS NULL OR c.school_id = p_school_id)
          AND (v_view_all OR c.assigned_agent_id = p_actor_id OR c.assigned_agent_id IS NULL)
          AND (
              v_tab = 'ALL'
              OR v_tab = 'OPEN' AND c.status IN ('Open', 'New', 'In Progress')
              OR v_tab = 'NEW' AND c.status = 'New'
              OR v_tab = 'WAITING' AND (c.status = 'Waiting' OR c.handover_status = 'WAITING_FOR_AGENT')
              OR v_tab = 'ASSIGNED_TO_ME' AND c.assigned_agent_id = p_actor_id
              OR v_tab = 'UNASSIGNED' AND c.assigned_agent_id IS NULL AND c.status NOT IN ('Resolved', 'Closed')
              OR v_tab = 'AI_HANDLED' AND c.ai_handled = TRUE AND c.agent_handled = FALSE
              OR v_tab = 'AGENT_HANDLED' AND c.agent_handled = TRUE
              OR v_tab = 'RESOLVED' AND c.status = 'Resolved'
              OR v_tab = 'CLOSED' AND c.status = 'Closed'
          )
          AND (v_status IS NULL OR LOWER(c.status) = LOWER(v_status))
          AND (v_priority IS NULL OR LOWER(c.priority) = LOWER(v_priority))
          AND (v_search IS NULL OR (
                COALESCE(v.full_name, '') ILIKE ('%' || v_search || '%')
                OR v.anonymous_code ILIKE ('%' || v_search || '%')
                OR COALESCE(v.email, '') ILIKE ('%' || v_search || '%')
                OR COALESCE(v.mobile_number, '') ILIKE ('%' || v_search || '%')
                OR c.reference_number ILIKE ('%' || v_search || '%')
                OR COALESCE(c.last_message_preview, '') ILIKE ('%' || v_search || '%')
          ))
    ),
    numbered AS (
        SELECT *, COUNT(*) OVER() AS total_cnt,
            ROW_NUMBER() OVER (ORDER BY
                CASE WHEN v_sb = 'reference_number' AND v_sd = 'ASC' THEN LOWER(COALESCE(reference_number, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'reference_number' AND v_sd = 'DESC' THEN LOWER(COALESCE(reference_number, '')) END DESC NULLS LAST,
                CASE WHEN v_sb IN ('visitor_name', 'visitor') AND v_sd = 'ASC' THEN LOWER(COALESCE(visitor_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sb IN ('visitor_name', 'visitor') AND v_sd = 'DESC' THEN LOWER(COALESCE(visitor_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'priority' AND v_sd = 'ASC' THEN LOWER(COALESCE(priority, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'priority' AND v_sd = 'DESC' THEN LOWER(COALESCE(priority, '')) END DESC NULLS LAST,
                CASE WHEN v_sb IN ('assigned_agent_name', 'assigned_to', 'agent') AND v_sd = 'ASC' THEN LOWER(COALESCE(assigned_agent_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sb IN ('assigned_agent_name', 'assigned_to', 'agent') AND v_sd = 'DESC' THEN LOWER(COALESCE(assigned_agent_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'assigned_team_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(assigned_team_name, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'assigned_team_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(assigned_team_name, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'sla_status' AND v_sd = 'ASC' THEN LOWER(COALESCE(sla_status, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'sla_status' AND v_sd = 'DESC' THEN LOWER(COALESCE(sla_status, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'created_at' AND v_sd = 'ASC' THEN created_at END ASC NULLS LAST,
                CASE WHEN v_sb = 'created_at' AND v_sd = 'DESC' THEN created_at END DESC NULLS LAST,
                CASE WHEN v_sb = 'last_activity_at' AND v_sd = 'ASC' THEN last_activity_at END ASC NULLS LAST,
                last_activity_at DESC NULLS LAST, id ASC
            ) AS _rn
        FROM filtered
        ORDER BY _rn
        LIMIT v_page_size OFFSET v_offset
    )
    SELECT
        COALESCE(MAX(total_cnt), 0),
        COALESCE(jsonb_agg(
            jsonb_build_object(
                'id', n.id,
                'reference_number', n.reference_number,
                'visitor_id', n.visitor_id,
                'visitor_name', n.visitor_name,
                'visitor_email', n.visitor_email,
                'visitor_mobile', n.visitor_mobile,
                'visitor_online', n.visitor_online,
                'mode', n.mode,
                'status', n.status,
                'handover_status', n.handover_status,
                'priority', n.priority,
                'category_code', n.category_code,
                'department_code', n.department_code,
                'assigned_agent_id', n.assigned_agent_id,
                'assigned_agent_name', n.assigned_agent_name,
                'assigned_team_name', n.assigned_team_name,
                'ai_handled', n.ai_handled,
                'agent_handled', n.agent_handled,
                'unread_agent_count', n.unread_agent_count,
                'last_message_preview', n.last_message_preview,
                'last_activity_at', n.last_activity_at,
                'sla_status', n.sla_status,
                'linked_contact_query_id', n.linked_contact_query_id,
                'created_at', n.created_at
            )
            ORDER BY n._rn
        ), '[]'::jsonb)
    INTO v_total, v_rows
    FROM numbered n;

    RETURN jsonb_build_object(
        'success', TRUE,
        'kpis', v_kpis,
        'data', v_rows,
        'total', v_total,
        'page', v_page,
        'page_size', v_page_size
    );
END;
$function$
;

CREATE OR REPLACE FUNCTION public.fn_lms_content_health_engine(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
    v_act TEXT := LOWER(COALESCE(p_action, 'scan_and_overview'));
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_days INT := GREATEST(7, COALESCE((p_payload->>'date_range_days')::INT, 30));
    v_issue_id UUID := NULLIF(p_payload->>'issue_id', '')::UUID;
    v_tab TEXT := LOWER(COALESCE(p_payload->>'tab', 'overview'));
    v_sev_filter TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'severity', ''))), '');
    v_status_filter TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_kpis JSONB;
    v_content_by_type JSONB := '[]'::jsonb;
    v_pub_status JSONB := '[]'::jsonb;
    v_pillars JSONB := '[]'::jsonb;
    v_usage_trend JSONB := '[]'::jsonb;
    v_course_health JSONB := '[]'::jsonb;
    v_modules_health JSONB := '[]'::jsonb;
    v_lessons_health JSONB := '[]'::jsonb;
    v_resources_health JSONB := '[]'::jsonb;
    v_issues JSONB := '[]'::jsonb;
    v_alerts JSONB := '[]'::jsonb;
    v_insights JSONB := '[]'::jsonb;
    v_rules JSONB := '[]'::jsonb;
    v_active_keys TEXT[] := '{}'::text[];
    v_health_score INT := 100;
    v_pen_completion NUMERIC := 0;
    v_pen_links NUMERIC := 0;
    v_pen_files NUMERIC := 0;
    v_pen_meta NUMERIC := 0;
    v_pen_usage NUMERIC := 0;
    v_iss RECORD;
    v_still_invalid BOOLEAN;
    v_elem_text TEXT;
    v_resolved_cnt INT := 0;
    v_failed_cnt INT := 0;
    v_sb TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'sort_by', ''))), '');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_payload->>'sort_dir', p_payload->>'sort_order', 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act IN ('scan_and_overview', 'overview') THEN
        -- Step 1: Deterministic rule-driven health evaluation into lms_content_health_issues
        WITH detected AS (
            -- Course empty curriculum
            SELECT
                'COURSE_EMPTY_CURRICULUM' AS rule_code,
                'course_empty_' || c.id::TEXT AS issue_key,
                'Empty Course Curriculum' AS issue_title,
                'Course "' || c.title || '" has no modules or lessons.' AS description,
                'critical' AS severity, 'content_completion' AS pillar,
                'course' AS entity_type, c.id AS entity_id, c.title AS entity_title,
                c.id AS course_id, NULL::UUID AS chapter_id, NULL::UUID AS topic_id, NULL::UUID AS resource_id,
                'Add modules and lessons to this course curriculum.' AS recommended_action,
                'curriculum' AS fix_target_tab
            FROM public.courses c
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (SELECT COUNT(*) FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL) = 0

            UNION ALL
            -- Course missing thumbnail
            SELECT
                'COURSE_MISSING_THUMBNAIL', 'course_thumb_' || c.id::TEXT,
                'Missing Course Cover Image',
                'Course "' || c.title || '" has no thumbnail cover image.',
                'warning', 'metadata_quality', 'course', c.id, c.title,
                c.id, NULL::UUID, NULL::UUID, NULL::UUID,
                'Upload or set a cover image in Course Details.', 'details'
            FROM public.courses c
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND COALESCE(TRIM(c.thumbnail_url), '') = ''

            UNION ALL
            -- Course missing learning objectives
            SELECT
                'COURSE_MISSING_OBJECTIVES', 'course_obj_' || c.id::TEXT,
                'Missing Learning Objectives',
                'Course "' || c.title || '" has no documented learning objectives.',
                'recommendation', 'metadata_quality', 'course', c.id, c.title,
                c.id, NULL::UUID, NULL::UUID, NULL::UUID,
                'Add learning objectives in Course Details.', 'details'
            FROM public.courses c
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND COALESCE(jsonb_array_length(c.learning_objectives), 0) = 0

            UNION ALL
            -- Empty module
            SELECT
                'MODULE_EMPTY', 'module_empty_' || ch.id::TEXT,
                'Empty Module Without Lessons',
                'Module "' || ch.title || '" in "' || c.title || '" contains 0 lessons.',
                'critical', 'content_completion', 'module', ch.id, ch.title,
                c.id, ch.id, NULL::UUID, NULL::UUID,
                'Add or import lessons inside this module.', 'curriculum'
            FROM public.course_chapters ch
            JOIN public.courses c ON c.id = ch.course_id
            WHERE ch.school_id = p_school_id AND ch.deleted_at IS NULL AND c.deleted_at IS NULL
              AND (SELECT COUNT(*) FROM public.course_topics ct WHERE ct.chapter_id = ch.id AND ct.deleted_at IS NULL) = 0

            UNION ALL
            -- Lesson missing content / video / pdf media
            SELECT
                'LESSON_MISSING_CONTENT', 'lesson_content_' || ct.id::TEXT,
                CASE LOWER(COALESCE(ct.lesson_type, 'text'))
                    WHEN 'video' THEN 'Missing Video Media'
                    WHEN 'pdf' THEN 'Missing PDF File'
                    WHEN 'audio' THEN 'Missing Audio Track'
                    ELSE 'Lesson Missing Content'
                END,
                'Lesson "' || ct.title || '" (' || UPPER(COALESCE(ct.lesson_type, 'text')) || ') has missing content or media file.',
                'critical', 'file_accessibility', 'lesson', ct.id, ct.title,
                ct.course_id, ct.chapter_id, ct.id, NULL::UUID,
                'Open lesson editor at Content section and upload media or write lesson body.', 'lesson_content'
            FROM public.course_topics ct
            JOIN public.courses c ON c.id = ct.course_id
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL
              AND LOWER(COALESCE(ct.lesson_type, 'text')) <> 'quiz'
              AND (
                  (LOWER(COALESCE(ct.lesson_type, 'text')) IN ('text', 'interactive') AND LENGTH(TRIM(COALESCE(ct.content, ''))) < 15 AND COALESCE(TRIM(ct.media_url), '') = '')
                  OR (LOWER(COALESCE(ct.lesson_type, 'text')) IN ('video', 'pdf', 'audio', 'presentation') AND COALESCE(TRIM(ct.media_url), '') = '' AND ct.document_id IS NULL)
              )

            UNION ALL
            -- Lesson missing summary
            SELECT
                'LESSON_MISSING_SUMMARY', 'lesson_sum_' || ct.id::TEXT,
                'Missing Lesson Description',
                'Lesson "' || ct.title || '" lacks a concise summary/description.',
                'warning', 'metadata_quality', 'lesson', ct.id, ct.title,
                ct.course_id, ct.chapter_id, ct.id, NULL::UUID,
                'Open lesson editor and add a clear description.', 'lesson_description'
            FROM public.course_topics ct
            JOIN public.courses c ON c.id = ct.course_id
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL
              AND LENGTH(TRIM(COALESCE(ct.summary, ''))) < 8

            UNION ALL
            -- Lesson missing learning outcomes
            SELECT
                'LESSON_MISSING_OBJECTIVES', 'lesson_obj_' || ct.id::TEXT,
                'Missing Lesson Learning Objectives',
                'Lesson "' || ct.title || '" has no defined learning outcomes.',
                'recommendation', 'metadata_quality', 'lesson', ct.id, ct.title,
                ct.course_id, ct.chapter_id, ct.id, NULL::UUID,
                'Define learning objectives inside the lesson editor.', 'lesson_objectives'
            FROM public.course_topics ct
            JOIN public.courses c ON c.id = ct.course_id
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL
              AND COALESCE(jsonb_array_length(ct.learning_outcomes), 0) = 0

            UNION ALL
            -- Quiz lesson missing exam / questions
            SELECT
                'LESSON_QUIZ_INVALID', 'lesson_quiz_' || ct.id::TEXT,
                'Quiz Lesson Missing Questions',
                'Quiz lesson "' || ct.title || '" is not linked to an assessment with active questions.',
                'critical', 'link_validity', 'lesson', ct.id, ct.title,
                ct.course_id, ct.chapter_id, ct.id, NULL::UUID,
                'Link a Question Bank quiz or add questions in Paper Builder.', 'lesson_quiz'
            FROM public.course_topics ct
            JOIN public.courses c ON c.id = ct.course_id
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL
              AND LOWER(COALESCE(ct.lesson_type, '')) = 'quiz'
              AND (ct.exam_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.exam_questions eq WHERE eq.exam_id = ct.exam_id))

            UNION ALL
            -- Broken or missing resource link
            SELECT
                'RESOURCE_BROKEN_LINK', 'res_link_' || r.id::TEXT,
                'Broken or Inaccessible Resource File',
                'Resource "' || r.title || '" lacks a valid file URL, external URL or Document Vault reference.',
                'critical', 'link_validity', 'resource', r.id, r.title,
                r.course_id, r.chapter_id, r.topic_id, r.id,
                'Open resource in Content Library and upload or replace its file.', 'resource_library'
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND NOT COALESCE(r.is_archived, FALSE)
              AND COALESCE(TRIM(r.file_url), '') = '' AND COALESCE(TRIM(r.external_url), '') = '' AND r.document_id IS NULL

            UNION ALL
            -- Resource missing metadata
            SELECT
                'RESOURCE_MISSING_METADATA', 'res_meta_' || r.id::TEXT,
                'Incomplete Resource Metadata',
                'Resource "' || r.title || '" has missing description or search tags.',
                'warning', 'metadata_quality', 'resource', r.id, r.title,
                r.course_id, r.chapter_id, r.topic_id, r.id,
                'Edit resource metadata in Content Library to add description and tags.', 'resource_library'
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND NOT COALESCE(r.is_archived, FALSE)
              AND (LENGTH(TRIM(COALESCE(r.description, ''))) < 6 OR COALESCE(array_length(r.tags, 1), 0) = 0)

            UNION ALL
            -- Resource large file > 500MB
            SELECT
                'RESOURCE_LARGE_FILE', 'res_large_' || r.id::TEXT,
                'Large File Size (> 500 MB)',
                'Resource "' || r.title || '" exceeds 500 MB and may slow mobile playback.',
                'warning', 'file_accessibility', 'resource', r.id, r.title,
                r.course_id, r.chapter_id, r.topic_id, r.id,
                'Optimize or compress media file for faster student loading.', 'resource_library'
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND NOT COALESCE(r.is_archived, FALSE)
              AND COALESCE(r.file_size_bytes, 0) > 524288000

            UNION ALL
            -- Unused content
            SELECT
                'RESOURCE_UNUSED_CONTENT', 'res_unused_' || r.id::TEXT,
                'Unused Resource (0 Views & Unlinked)',
                'Resource "' || r.title || '" has 0 views and is not linked to any lesson.',
                'recommendation', 'usage_engagement', 'resource', r.id, r.title,
                r.course_id, r.chapter_id, r.topic_id, r.id,
                'Link this resource to relevant courses or archive it if obsolete.', 'resource_library'
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND NOT COALESCE(r.is_archived, FALSE)
              AND COALESCE(r.views_count, 0) = 0 AND COALESCE(r.usage_count, 0) = 0
              AND r.course_id IS NULL
              AND NOT EXISTS (SELECT 1 FROM public.lms_course_resource_links l WHERE l.resource_id = r.id AND l.deleted_at IS NULL)

            UNION ALL
            -- Unpublished lesson inside a live published course
            SELECT
                'LESSON_UNPUBLISHED_IN_LIVE_COURSE', 'les_unpub_' || ct.id::TEXT,
                'Unpublished Lesson in Published Course',
                'Lesson "' || ct.title || '" is still unpublished inside published course "' || c.title || '".',
                'warning', 'content_completion', 'lesson', ct.id, ct.title,
                c.id, ch.id, ct.id, NULL::UUID,
                'Publish or delete this draft lesson so enrolled students do not encounter gaps.', 'curriculum'
            FROM public.course_topics ct
            JOIN public.course_chapters ch ON ch.id = ct.chapter_id
            JOIN public.courses c ON c.id = ch.course_id
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND ch.deleted_at IS NULL AND c.deleted_at IS NULL
              AND LOWER(COALESCE(c.publication_status, 'draft')) = 'published'
              AND NOT COALESCE(ct.is_published, TRUE)

            UNION ALL
            -- Failed media processing resource
            SELECT
                'RESOURCE_PROCESSING_FAILED', 'res_proc_' || r.id::TEXT,
                'Media Processing Failed',
                'Resource "' || r.title || '" reported failed/corrupt processing status.',
                'critical', 'file_accessibility', 'resource', r.id, r.title,
                r.course_id, r.chapter_id, r.topic_id, r.id,
                'Re-upload the media file in Content Library.', 'resource_library'
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND NOT COALESCE(r.is_archived, FALSE)
              AND LOWER(COALESCE(r.processing_status, 'ready')) = 'failed'
        ),
        active_filtered AS (
            SELECT d.*
            FROM detected d
            JOIN public.lms_health_validation_rules r ON r.school_id = p_school_id AND r.rule_code = d.rule_code AND r.is_active = TRUE
        ),
        upserted AS (
            INSERT INTO public.lms_content_health_issues (
                school_id, rule_code, issue_key, issue_title, description, severity, pillar,
                entity_type, entity_id, entity_title, course_id, chapter_id, topic_id, resource_id,
                recommended_action, fix_target_tab, status, last_checked_at
            )
            SELECT
                p_school_id, rule_code, issue_key, issue_title, description, severity, pillar,
                entity_type, entity_id, entity_title, course_id, chapter_id, topic_id, resource_id,
                recommended_action, fix_target_tab, 'open', NOW()
            FROM active_filtered
            ON CONFLICT (school_id, issue_key) DO UPDATE SET
                issue_title = EXCLUDED.issue_title,
                description = EXCLUDED.description,
                severity = EXCLUDED.severity,
                pillar = EXCLUDED.pillar,
                course_id = EXCLUDED.course_id,
                chapter_id = EXCLUDED.chapter_id,
                topic_id = EXCLUDED.topic_id,
                recommended_action = EXCLUDED.recommended_action,
                fix_target_tab = EXCLUDED.fix_target_tab,
                status = CASE WHEN public.lms_content_health_issues.status = 'ignored' THEN 'ignored' ELSE 'open' END,
                resolved_at = CASE WHEN public.lms_content_health_issues.status = 'ignored' THEN public.lms_content_health_issues.resolved_at ELSE NULL END,
                last_checked_at = NOW()
            RETURNING issue_key
        )
        SELECT COALESCE(array_agg(issue_key), '{}'::text[]) INTO v_active_keys FROM upserted;

        -- Auto-resolve issues that are no longer detected!
        UPDATE public.lms_content_health_issues
        SET status = 'resolved',
            resolved_at = COALESCE(resolved_at, NOW()),
            last_checked_at = NOW()
        WHERE school_id = p_school_id
          AND status IN ('open', 'in_review')
          AND NOT (issue_key = ANY(v_active_keys));

        -- Compute KPIs & Pillar scores dynamically
        SELECT jsonb_build_object(
            'total_courses', (
                SELECT COUNT(*)::INT FROM public.courses c
                WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
                  AND (v_session IS NULL OR COALESCE(c.academic_session, '2026-27') = v_session)
                  AND (v_course_id IS NULL OR c.id = v_course_id)
                  AND (v_subject_id IS NULL OR c.subject_id = v_subject_id OR c.academic_subject_id = v_subject_id)
            ),
            'total_modules', (
                SELECT COUNT(*)::INT FROM public.course_chapters ch
                JOIN public.courses c ON c.id = ch.course_id
                WHERE ch.school_id = p_school_id AND ch.deleted_at IS NULL AND c.deleted_at IS NULL
                  AND (v_session IS NULL OR COALESCE(c.academic_session, '2026-27') = v_session)
                  AND (v_course_id IS NULL OR c.id = v_course_id)
                  AND (v_subject_id IS NULL OR c.subject_id = v_subject_id OR c.academic_subject_id = v_subject_id)
            ),
            'total_lessons', (
                SELECT COUNT(*)::INT FROM public.course_topics ct
                JOIN public.courses c ON c.id = ct.course_id
                WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL
                  AND (v_session IS NULL OR COALESCE(c.academic_session, '2026-27') = v_session)
                  AND (v_course_id IS NULL OR c.id = v_course_id)
                  AND (v_subject_id IS NULL OR c.subject_id = v_subject_id OR c.academic_subject_id = v_subject_id)
            ),
            'total_resources', (
                SELECT COUNT(*)::INT FROM public.lms_course_resources r
                WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
                  AND (v_session IS NULL OR COALESCE(r.academic_session, '2026-27') = v_session)
                  AND (v_course_id IS NULL OR r.course_id = v_course_id)
                  AND (v_subject_id IS NULL OR r.subject_id = v_subject_id OR r.academic_subject_id = v_subject_id)
            ),
            'published_content', (
                SELECT COUNT(*)::INT FROM public.lms_course_resources r
                WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND LOWER(COALESCE(r.publication_status, 'published')) = 'published' AND NOT COALESCE(r.is_archived, FALSE)
            ),
            'draft_content', (
                SELECT COUNT(*)::INT FROM public.lms_course_resources r
                WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND LOWER(COALESCE(r.publication_status, '')) = 'draft' AND NOT COALESCE(r.is_archived, FALSE)
            ),
            'under_review_content', (
                SELECT COUNT(*)::INT FROM public.lms_course_resources r
                WHERE r.school_id = p_school_id AND r.deleted_at IS NULL AND LOWER(COALESCE(r.review_status, '')) IN ('pending_review', 'changes_requested', 'in_review', 'under_review')
            ),
            'linked_in_courses', (
                SELECT COUNT(*)::INT FROM public.lms_course_resource_links l
                WHERE l.school_id = p_school_id AND l.deleted_at IS NULL
            ),
            'storage_used_bytes', (
                SELECT COALESCE(SUM(COALESCE(r.file_size_bytes, 0)), 0)::BIGINT FROM public.lms_course_resources r
                WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
            ),
            'critical_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.school_id = p_school_id AND i.status IN ('open','in_review') AND i.severity = 'critical'),
            'warnings', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.school_id = p_school_id AND i.status IN ('open','in_review') AND i.severity = 'warning'),
            'recommendations', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.school_id = p_school_id AND i.status IN ('open','in_review') AND i.severity = 'recommendation'),
            'resolved_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.school_id = p_school_id AND i.status = 'resolved')
        ) INTO v_kpis;

        SELECT
            COALESCE(SUM(r.weight_penalty) FILTER (WHERE i.pillar = 'content_completion'), 0),
            COALESCE(SUM(r.weight_penalty) FILTER (WHERE i.pillar = 'link_validity'), 0),
            COALESCE(SUM(r.weight_penalty) FILTER (WHERE i.pillar = 'file_accessibility'), 0),
            COALESCE(SUM(r.weight_penalty) FILTER (WHERE i.pillar = 'metadata_quality'), 0),
            COALESCE(SUM(r.weight_penalty) FILTER (WHERE i.pillar = 'usage_engagement'), 0)
        INTO v_pen_completion, v_pen_links, v_pen_files, v_pen_meta, v_pen_usage
        FROM public.lms_content_health_issues i
        JOIN public.lms_health_validation_rules r ON r.school_id = i.school_id AND r.rule_code = i.rule_code
        WHERE i.school_id = p_school_id AND i.status IN ('open', 'in_review')
          AND (v_course_id IS NULL OR i.course_id = v_course_id);

        v_health_score := GREATEST(20, LEAST(100, ROUND(100 - LEAST(35, v_pen_completion * 0.45) - LEAST(25, v_pen_links * 0.5) - LEAST(20, v_pen_files * 0.4) - LEAST(15, v_pen_meta * 0.3) - LEAST(5, v_pen_usage * 0.2))));
        v_kpis := v_kpis || jsonb_build_object('health_score', v_health_score);

        v_pillars := jsonb_build_array(
            jsonb_build_object('code', 'content_completion', 'label', 'Content Completion', 'score', GREATEST(30, LEAST(100, ROUND(100 - v_pen_completion * 0.8)))),
            jsonb_build_object('code', 'link_validity', 'label', 'Link Validity', 'score', GREATEST(30, LEAST(100, ROUND(100 - v_pen_links * 1.1)))),
            jsonb_build_object('code', 'file_accessibility', 'label', 'File Accessibility', 'score', GREATEST(30, LEAST(100, ROUND(100 - v_pen_files * 0.9)))),
            jsonb_build_object('code', 'metadata_quality', 'label', 'Metadata Quality', 'score', GREATEST(30, LEAST(100, ROUND(100 - v_pen_meta * 0.7)))),
            jsonb_build_object('code', 'usage_engagement', 'label', 'Usage & Engagement', 'score', GREATEST(40, LEAST(100, ROUND(100 - v_pen_usage * 0.6))))
        );

        -- Content by type (Resources + Lessons combined cleanly)
        SELECT COALESCE(jsonb_agg(jsonb_build_object('type', t.rtype, 'count', t.cnt)), '[]'::jsonb)
        INTO v_content_by_type
        FROM (
            SELECT LOWER(COALESCE(r.resource_type, 'document')) AS rtype, COUNT(*)::INT AS cnt
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
            GROUP BY 1 ORDER BY 2 DESC
        ) t;

        -- Publication status distribution
        SELECT jsonb_build_array(
            jsonb_build_object('status', 'published', 'label', 'Published', 'count', (SELECT COUNT(*)::INT FROM public.lms_course_resources WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status,'published')) = 'published' AND NOT COALESCE(is_archived, FALSE))),
            jsonb_build_object('status', 'draft', 'label', 'Draft', 'count', (SELECT COUNT(*)::INT FROM public.lms_course_resources WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(publication_status,'')) = 'draft' AND NOT COALESCE(is_archived, FALSE))),
            jsonb_build_object('status', 'under_review', 'label', 'Under Review', 'count', (SELECT COUNT(*)::INT FROM public.lms_course_resources WHERE school_id = p_school_id AND deleted_at IS NULL AND LOWER(COALESCE(review_status,'')) IN ('pending_review','changes_requested','under_review'))),
            jsonb_build_object('status', 'archived', 'label', 'Archived', 'count', (SELECT COUNT(*)::INT FROM public.lms_course_resources WHERE school_id = p_school_id AND deleted_at IS NULL AND (COALESCE(is_archived,FALSE) OR LOWER(COALESCE(publication_status,'')) = 'archived')))
        ) INTO v_pub_status;

        -- Content usage trend from student_topic_progress & resource activity across days window
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'label', TO_CHAR(d.day, 'Mon DD'),
            'views', COALESCE((SELECT COUNT(*)::INT FROM public.student_topic_progress stp JOIN public.courses c_stp ON c_stp.id = stp.course_id WHERE c_stp.school_id = p_school_id AND stp.updated_at::DATE = d.day::DATE), 0) + COALESCE((SELECT COUNT(*)::INT FROM public.lms_course_resources r WHERE r.created_at::DATE = d.day::DATE AND r.school_id = p_school_id), 0),
            'downloads', COALESCE((SELECT COUNT(*)::INT FROM public.lms_course_resource_links l WHERE l.linked_at::DATE = d.day::DATE AND l.school_id = p_school_id), 0)
        ) ORDER BY d.day), '[]'::jsonb)
        INTO v_usage_trend
        FROM generate_series(NOW()::DATE - LEAST(30, v_days), NOW()::DATE, INTERVAL '3 days') AS d(day);

        -- Course Health comparison
        SELECT COALESCE(jsonb_agg(subq.row_obj), '[]'::jsonb)
        INTO v_course_health
        FROM (
            SELECT
                jsonb_build_object(
                    'course_id', c.id,
                    'title', c.title,
                    'subject_name', COALESCE(sub.name, asub.name, 'General'),
                    'publication_status', COALESCE(c.publication_status, 'draft'),
                    'module_count', (SELECT COUNT(*)::INT FROM public.course_chapters ch WHERE ch.course_id = c.id AND ch.deleted_at IS NULL),
                    'lesson_count', (SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.course_id = c.id AND ct.deleted_at IS NULL),
                    'open_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review')),
                    'critical_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review') AND i.severity = 'critical'),
                    'health_score', GREATEST(25, 100 - COALESCE((SELECT COUNT(*)::INT * 12 FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review') AND i.severity = 'critical'), 0) - COALESCE((SELECT COUNT(*)::INT * 4 FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review') AND i.severity = 'warning'), 0))
                ) AS row_obj,
                (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review')) AS oi
            FROM public.courses c
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (v_session IS NULL OR COALESCE(c.academic_session, '2026-27') = v_session)
              AND (v_course_id IS NULL OR c.id = v_course_id)
              AND (v_subject_id IS NULL OR c.subject_id = v_subject_id OR c.academic_subject_id = v_subject_id)
            ORDER BY
                CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(c.title, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(c.title, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'subject_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(sub.name, asub.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'subject_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(sub.name, asub.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'publication_status' AND v_sd = 'ASC' THEN LOWER(COALESCE(c.publication_status, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'publication_status' AND v_sd = 'DESC' THEN LOWER(COALESCE(c.publication_status, '')) END DESC NULLS LAST,
                CASE WHEN v_sb IN ('open_issues', 'oi') AND v_sd = 'ASC' THEN (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review')) END ASC NULLS LAST,
                CASE WHEN v_sb IN ('open_issues', 'oi') AND v_sd = 'DESC' THEN (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'health_score' AND v_sd = 'ASC' THEN GREATEST(25, 100 - COALESCE((SELECT COUNT(*)::INT * 12 FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review') AND i.severity = 'critical'), 0) - COALESCE((SELECT COUNT(*)::INT * 4 FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review') AND i.severity = 'warning'), 0)) END ASC NULLS LAST,
                CASE WHEN v_sb = 'health_score' AND v_sd = 'DESC' THEN GREATEST(25, 100 - COALESCE((SELECT COUNT(*)::INT * 12 FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review') AND i.severity = 'critical'), 0) - COALESCE((SELECT COUNT(*)::INT * 4 FROM public.lms_content_health_issues i WHERE i.course_id = c.id AND i.status IN ('open','in_review') AND i.severity = 'warning'), 0)) END DESC NULLS LAST,
                oi DESC, c.title ASC
        ) subq;

        -- Modules Health
        SELECT COALESCE(jsonb_agg(subq.row_obj), '[]'::jsonb)
        INTO v_modules_health
        FROM (
            SELECT
                jsonb_build_object(
                    'module_id', ch.id,
                    'title', ch.title,
                    'course_id', c.id,
                    'course_title', c.title,
                    'lesson_count', (SELECT COUNT(*)::INT FROM public.course_topics ct WHERE ct.chapter_id = ch.id AND ct.deleted_at IS NULL),
                    'open_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.chapter_id = ch.id AND i.status IN ('open','in_review')),
                    'is_published', COALESCE(ch.is_published, TRUE)
                ) AS row_obj,
                (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.chapter_id = ch.id AND i.status IN ('open','in_review')) AS oi
            FROM public.course_chapters ch
            JOIN public.courses c ON c.id = ch.course_id
            WHERE ch.school_id = p_school_id AND ch.deleted_at IS NULL AND c.deleted_at IS NULL
              AND (v_course_id IS NULL OR c.id = v_course_id)
            ORDER BY
                CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(ch.title, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(ch.title, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'course_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(c.title, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'course_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(c.title, '')) END DESC NULLS LAST,
                CASE WHEN v_sb IN ('open_issues', 'oi') AND v_sd = 'ASC' THEN (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.chapter_id = ch.id AND i.status IN ('open','in_review')) END ASC NULLS LAST,
                CASE WHEN v_sb IN ('open_issues', 'oi') AND v_sd = 'DESC' THEN (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.chapter_id = ch.id AND i.status IN ('open','in_review')) END DESC NULLS LAST,
                oi DESC, ch.chapter_order ASC
        ) subq;

        -- Lessons Health
        SELECT COALESCE(jsonb_agg(subq.row_obj), '[]'::jsonb)
        INTO v_lessons_health
        FROM (
            SELECT
                jsonb_build_object(
                    'topic_id', ct.id,
                    'title', ct.title,
                    'lesson_type', LOWER(COALESCE(ct.lesson_type, 'text')),
                    'course_id', c.id,
                    'course_title', c.title,
                    'chapter_id', ch.id,
                    'chapter_title', ch.title,
                    'is_published', COALESCE(ct.is_published, TRUE),
                    'open_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.topic_id = ct.id AND i.status IN ('open','in_review'))
                ) AS row_obj,
                (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.topic_id = ct.id AND i.status IN ('open','in_review')) AS oi
            FROM public.course_topics ct
            JOIN public.course_chapters ch ON ch.id = ct.chapter_id
            JOIN public.courses c ON c.id = ch.course_id
            WHERE ct.school_id = p_school_id AND ct.deleted_at IS NULL AND c.deleted_at IS NULL
              AND (v_course_id IS NULL OR c.id = v_course_id)
            ORDER BY
                CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(ct.title, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(ct.title, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'course_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(c.title, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'course_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(c.title, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'lesson_type' AND v_sd = 'ASC' THEN LOWER(COALESCE(ct.lesson_type, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'lesson_type' AND v_sd = 'DESC' THEN LOWER(COALESCE(ct.lesson_type, '')) END DESC NULLS LAST,
                CASE WHEN v_sb IN ('open_issues', 'oi') AND v_sd = 'ASC' THEN (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.topic_id = ct.id AND i.status IN ('open','in_review')) END ASC NULLS LAST,
                CASE WHEN v_sb IN ('open_issues', 'oi') AND v_sd = 'DESC' THEN (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.topic_id = ct.id AND i.status IN ('open','in_review')) END DESC NULLS LAST,
                oi DESC, ct.topic_order ASC
        ) subq;

        -- Resources Health
        SELECT COALESCE(jsonb_agg(subq.row_obj), '[]'::jsonb)
        INTO v_resources_health
        FROM (
            SELECT
                jsonb_build_object(
                    'resource_id', r.id,
                    'title', r.title,
                    'resource_type', LOWER(r.resource_type),
                    'file_size_bytes', COALESCE(r.file_size_bytes, 0),
                    'processing_status', COALESCE(r.processing_status, 'ready'),
                    'review_status', COALESCE(r.review_status, 'approved'),
                    'open_issues', (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.resource_id = r.id AND i.status IN ('open','in_review'))
                ) AS row_obj,
                (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.resource_id = r.id AND i.status IN ('open','in_review')) AS oi
            FROM public.lms_course_resources r
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
              AND (v_course_id IS NULL OR r.course_id = v_course_id)
            ORDER BY
                CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(r.title, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(r.title, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'resource_type' AND v_sd = 'ASC' THEN LOWER(COALESCE(r.resource_type, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'resource_type' AND v_sd = 'DESC' THEN LOWER(COALESCE(r.resource_type, '')) END DESC NULLS LAST,
                CASE WHEN v_sb = 'file_size_bytes' AND v_sd = 'ASC' THEN COALESCE(r.file_size_bytes, 0) END ASC NULLS LAST,
                CASE WHEN v_sb = 'file_size_bytes' AND v_sd = 'DESC' THEN COALESCE(r.file_size_bytes, 0) END DESC NULLS LAST,
                CASE WHEN v_sb = 'processing_status' AND v_sd = 'ASC' THEN LOWER(COALESCE(r.processing_status, '')) END ASC NULLS LAST,
                CASE WHEN v_sb = 'processing_status' AND v_sd = 'DESC' THEN LOWER(COALESCE(r.processing_status, '')) END DESC NULLS LAST,
                CASE WHEN v_sb IN ('open_issues', 'oi') AND v_sd = 'ASC' THEN (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.resource_id = r.id AND i.status IN ('open','in_review')) END ASC NULLS LAST,
                CASE WHEN v_sb IN ('open_issues', 'oi') AND v_sd = 'DESC' THEN (SELECT COUNT(*)::INT FROM public.lms_content_health_issues i WHERE i.resource_id = r.id AND i.status IN ('open','in_review')) END DESC NULLS LAST,
                oi DESC, r.created_at DESC
        ) subq;

        -- Issues list (filtered by tab/severity/status/search)
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', i.id,
            'rule_code', i.rule_code,
            'issue_title', i.issue_title,
            'description', i.description,
            'severity', i.severity,
            'pillar', i.pillar,
            'entity_type', i.entity_type,
            'entity_id', i.entity_id,
            'entity_title', i.entity_title,
            'course_id', i.course_id,
            'course_title', COALESCE(c.title, '-'),
            'chapter_id', i.chapter_id,
            'chapter_title', COALESCE(ch.title, '-'),
            'topic_id', i.topic_id,
            'resource_id', i.resource_id,
            'recommended_action', i.recommended_action,
            'fix_target_tab', i.fix_target_tab,
            'status', i.status,
            'assigned_to', i.assigned_to,
            'assignee_name', COALESCE(pr.full_name, 'Unassigned'),
            'ignore_reason', COALESCE(i.ignore_reason, ''),
            'detected_at', i.detected_at,
            'resolved_at', i.resolved_at,
            'history', COALESCE(i.history, '[]'::jsonb)
        ) ORDER BY
            CASE WHEN v_sb = 'issue_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(i.issue_title, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'issue_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(i.issue_title, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'severity' AND v_sd = 'ASC' THEN CASE i.severity WHEN 'critical' THEN 1 WHEN 'warning' THEN 2 ELSE 3 END END ASC NULLS LAST,
            CASE WHEN v_sb = 'severity' AND v_sd = 'DESC' THEN CASE i.severity WHEN 'critical' THEN 1 WHEN 'warning' THEN 2 ELSE 3 END END DESC NULLS LAST,
            CASE WHEN v_sb = 'entity_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(i.entity_title, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'entity_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(i.entity_title, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'course_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(c.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'course_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(c.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(i.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(i.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sb = 'detected_at' AND v_sd = 'ASC' THEN i.detected_at END ASC NULLS LAST,
            CASE WHEN v_sb = 'detected_at' AND v_sd = 'DESC' THEN i.detected_at END DESC NULLS LAST,
            CASE i.severity WHEN 'critical' THEN 1 WHEN 'warning' THEN 2 ELSE 3 END ASC, i.detected_at DESC), '[]'::jsonb)
        INTO v_issues
        FROM public.lms_content_health_issues i
        LEFT JOIN public.courses c ON c.id = i.course_id
        LEFT JOIN public.course_chapters ch ON ch.id = i.chapter_id
        LEFT JOIN public.profiles pr ON pr.id = i.assigned_to
        WHERE i.school_id = p_school_id
          AND (v_course_id IS NULL OR i.course_id = v_course_id)
          AND (
              (v_tab = 'resolved' AND i.status = 'resolved')
              OR (v_tab = 'review_queue' AND i.status = 'in_review')
              OR (v_tab = 'critical' AND i.status IN ('open', 'in_review') AND i.severity = 'critical')
              OR (v_tab = 'warnings' AND i.status IN ('open', 'in_review') AND i.severity = 'warning')
              OR (v_tab NOT IN ('resolved', 'review_queue', 'critical', 'warnings') AND (v_status_filter IS NULL OR i.status = v_status_filter))
          )
          AND (v_sev_filter IS NULL OR i.severity = v_sev_filter)
          AND (v_search IS NULL OR LOWER(i.issue_title || ' ' || i.description || ' ' || i.entity_title || ' ' || COALESCE(c.title, '')) LIKE '%' || v_search || '%');

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'rule_code', a.rule_code,
            'label', a.issue_title,
            'severity', a.sev,
            'count', a.cnt
        ) ORDER BY a.cnt DESC), '[]'::jsonb)
        INTO v_alerts
        FROM (
            SELECT i.rule_code, i.issue_title, MAX(i.severity) AS sev, COUNT(*)::INT AS cnt
            FROM public.lms_content_health_issues i
            WHERE i.school_id = p_school_id AND i.status IN ('open', 'in_review')
            GROUP BY i.rule_code, i.issue_title
        ) a;

        v_insights := jsonb_build_array(
            jsonb_build_object('severity', CASE WHEN v_health_score >= 85 THEN 'success' ELSE 'warning' END, 'text', v_health_score || '% overall curriculum health across active resources and courses.'),
            jsonb_build_object('severity', CASE WHEN COALESCE((v_kpis->>'critical_issues')::INT, 0) > 0 THEN 'critical' ELSE 'success' END, 'text', COALESCE((v_kpis->>'critical_issues')::INT, 0) || ' critical issues require content or link remediation.'),
            jsonb_build_object('severity', 'warning', 'text', COALESCE((v_kpis->>'under_review_content')::INT, 0) || ' resources currently in editorial review queue.'),
            jsonb_build_object('severity', 'info', 'text', COALESCE((v_kpis->>'draft_content')::INT, 0) || ' draft resources pending publication.')
        );

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', r.id, 'rule_code', r.rule_code, 'title', r.title,
            'description', r.description, 'severity', r.severity,
            'pillar', r.pillar, 'weight_penalty', r.weight_penalty, 'is_active', r.is_active
        ) ORDER BY r.severity, r.title), '[]'::jsonb)
        INTO v_rules FROM public.lms_health_validation_rules r WHERE r.school_id = p_school_id;

        RETURN jsonb_build_object(
            'kpis', v_kpis,
            'content_by_type', v_content_by_type,
            'publication_status', v_pub_status,
            'pillars', v_pillars,
            'usage_trend', v_usage_trend,
            'course_health', v_course_health,
            'modules_health', v_modules_health,
            'lessons_health', v_lessons_health,
            'resources_health', v_resources_health,
            'issues', v_issues,
            'alerts', v_alerts,
            'insights', v_insights,
            'rules', v_rules
        );

    ELSIF v_act = 'assign_reviewer' THEN
        UPDATE public.lms_content_health_issues
        SET assigned_to = NULLIF(p_payload->>'reviewer_id', '')::UUID,
            status = CASE WHEN status = 'open' THEN 'in_review' ELSE status END,
            history = COALESCE(history, '[]'::jsonb) || jsonb_build_array(jsonb_build_object('action', 'assigned', 'by', p_actor_id, 'at', NOW())),
            last_checked_at = NOW()
        WHERE id = v_issue_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'ignore_issue' THEN
        IF LENGTH(TRIM(COALESCE(p_payload->>'reason', ''))) < 3 THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Ignore reason is required';
        END IF;
        UPDATE public.lms_content_health_issues
        SET status = 'ignored',
            ignore_reason = TRIM(p_payload->>'reason'),
            history = COALESCE(history, '[]'::jsonb) || jsonb_build_array(jsonb_build_object('action', 'ignored', 'reason', TRIM(p_payload->>'reason'), 'by', p_actor_id, 'at', NOW())),
            last_checked_at = NOW()
        WHERE id = v_issue_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'mark_resolved' THEN
        SELECT * INTO v_iss FROM public.lms_content_health_issues WHERE id = v_issue_id AND school_id = p_school_id LIMIT 1;
        IF v_iss.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Issue not found'; END IF;

        -- Strictly verify the underlying defect is actually fixed!
        v_still_invalid := FALSE;
        IF v_iss.rule_code = 'COURSE_MISSING_THUMBNAIL' THEN
            SELECT COALESCE(TRIM(thumbnail_url), '') = '' INTO v_still_invalid FROM public.courses WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'COURSE_MISSING_OBJECTIVES' THEN
            SELECT COALESCE(jsonb_array_length(learning_objectives), 0) = 0 INTO v_still_invalid FROM public.courses WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'COURSE_EMPTY_CURRICULUM' THEN
            SELECT (SELECT COUNT(*) FROM public.course_topics ct WHERE ct.course_id = v_iss.entity_id AND ct.school_id = p_school_id AND ct.deleted_at IS NULL) = 0 INTO v_still_invalid;
        ELSIF v_iss.rule_code = 'MODULE_EMPTY' THEN
            SELECT (SELECT COUNT(*) FROM public.course_topics ct WHERE ct.chapter_id = v_iss.entity_id AND ct.school_id = p_school_id AND ct.deleted_at IS NULL) = 0 INTO v_still_invalid;
        ELSIF v_iss.rule_code = 'LESSON_MISSING_SUMMARY' THEN
            SELECT LENGTH(TRIM(COALESCE(summary, ''))) < 8 INTO v_still_invalid FROM public.course_topics WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'LESSON_MISSING_OBJECTIVES' THEN
            SELECT COALESCE(jsonb_array_length(learning_outcomes), 0) = 0 INTO v_still_invalid FROM public.course_topics WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'LESSON_MISSING_CONTENT' THEN
            SELECT (LOWER(COALESCE(lesson_type, 'text')) IN ('text','interactive') AND LENGTH(TRIM(COALESCE(content, ''))) < 15 AND COALESCE(TRIM(media_url), '') = '')
                OR (LOWER(COALESCE(lesson_type, 'text')) IN ('video','pdf','audio','presentation') AND COALESCE(TRIM(media_url), '') = '' AND document_id IS NULL)
            INTO v_still_invalid FROM public.course_topics WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'LESSON_QUIZ_INVALID' THEN
            SELECT (exam_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.exam_questions eq WHERE eq.exam_id = course_topics.exam_id)) INTO v_still_invalid FROM public.course_topics WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'LESSON_UNPUBLISHED_IN_LIVE_COURSE' THEN
            SELECT (NOT COALESCE(ct.is_published, TRUE) AND LOWER(COALESCE(c.publication_status, '')) = 'published') INTO v_still_invalid
            FROM public.course_topics ct JOIN public.courses c ON c.id = ct.course_id WHERE ct.id = v_iss.entity_id AND ct.school_id = p_school_id AND ct.deleted_at IS NULL;
        ELSIF v_iss.rule_code = 'RESOURCE_BROKEN_LINK' THEN
            SELECT COALESCE(TRIM(file_url), '') = '' AND COALESCE(TRIM(external_url), '') = '' AND document_id IS NULL INTO v_still_invalid FROM public.lms_course_resources WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'RESOURCE_MISSING_METADATA' THEN
            SELECT LENGTH(TRIM(COALESCE(description, ''))) < 6 OR COALESCE(array_length(tags, 1), 0) = 0 INTO v_still_invalid FROM public.lms_course_resources WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'RESOURCE_LARGE_FILE' THEN
            SELECT COALESCE(file_size_bytes, 0) > 524288000 AND NOT COALESCE(is_archived, FALSE) INTO v_still_invalid FROM public.lms_course_resources WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'RESOURCE_UNUSED_CONTENT' THEN
            SELECT COALESCE(views_count, 0) = 0 AND COALESCE(usage_count, 0) = 0 AND course_id IS NULL AND NOT COALESCE(is_archived, FALSE)
                   AND NOT EXISTS (SELECT 1 FROM public.lms_course_resource_links l WHERE l.resource_id = v_iss.entity_id AND l.deleted_at IS NULL)
            INTO v_still_invalid FROM public.lms_course_resources WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'RESOURCE_PROCESSING_FAILED' THEN
            SELECT LOWER(COALESCE(processing_status, 'ready')) = 'failed' AND NOT COALESCE(is_archived, FALSE) INTO v_still_invalid FROM public.lms_course_resources WHERE id = v_iss.entity_id AND school_id = p_school_id;
        END IF;

        IF COALESCE(v_still_invalid, FALSE) THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Cannot mark resolved â€” underlying content defect still exists for "%". Fix content first.', v_iss.entity_title;
        END IF;

        UPDATE public.lms_content_health_issues
        SET status = 'resolved', resolved_by = p_actor_id, resolved_at = NOW(), last_checked_at = NOW(),
            history = COALESCE(history, '[]'::jsonb) || jsonb_build_array(jsonb_build_object('action', 'resolved_verified', 'by', p_actor_id, 'at', NOW()))
        WHERE id = v_issue_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'update_rule' THEN
        UPDATE public.lms_health_validation_rules
        SET is_active = COALESCE((p_payload->>'is_active')::BOOLEAN, is_active),
            severity = COALESCE(NULLIF(LOWER(p_payload->>'severity'), ''), severity),
            weight_penalty = COALESCE((p_payload->>'weight_penalty')::NUMERIC, weight_penalty),
            updated_at = NOW()
        WHERE school_id = p_school_id AND rule_code = p_payload->>'rule_code';
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'auto_fix' THEN
        SELECT * INTO v_iss FROM public.lms_content_health_issues WHERE id = v_issue_id AND school_id = p_school_id LIMIT 1;
        IF v_iss.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Issue not found'; END IF;

        IF v_iss.rule_code = 'LESSON_MISSING_SUMMARY' THEN
            UPDATE public.course_topics
            SET summary = 'Lesson overview: ' || title, updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_iss.entity_id AND school_id = p_school_id AND LENGTH(TRIM(COALESCE(summary, ''))) < 8;
        ELSIF v_iss.rule_code = 'LESSON_MISSING_OBJECTIVES' THEN
            UPDATE public.course_topics
            SET learning_outcomes = jsonb_build_array('Understand key concepts covered in ' || title), updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_iss.entity_id AND school_id = p_school_id AND COALESCE(jsonb_array_length(learning_outcomes), 0) = 0;
        ELSIF v_iss.rule_code = 'COURSE_MISSING_OBJECTIVES' THEN
            UPDATE public.courses
            SET learning_objectives = jsonb_build_array('Master core concepts and skills in ' || title), updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_iss.entity_id AND school_id = p_school_id AND COALESCE(jsonb_array_length(learning_objectives), 0) = 0;
        ELSIF v_iss.rule_code = 'LESSON_UNPUBLISHED_IN_LIVE_COURSE' THEN
            UPDATE public.course_topics
            SET is_published = TRUE, updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'RESOURCE_MISSING_METADATA' THEN
            UPDATE public.lms_course_resources
            SET description = CASE WHEN LENGTH(TRIM(COALESCE(description, ''))) < 6 THEN 'Course resource: ' || title ELSE description END,
                tags = CASE WHEN COALESCE(array_length(tags, 1), 0) = 0 THEN ARRAY[LOWER(COALESCE(resource_type, 'resource'))] ELSE tags END,
                updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSIF v_iss.rule_code = 'RESOURCE_UNUSED_CONTENT' THEN
            UPDATE public.lms_course_resources
            SET is_archived = TRUE, publication_status = 'archived', archived_at = NOW(), archived_by = p_actor_id, updated_at = NOW()
            WHERE id = v_iss.entity_id AND school_id = p_school_id;
        ELSE
            RAISE EXCEPTION 'VALIDATION_ERROR: Automatic fix is not available for % — please remediate inside Content Studio.', v_iss.rule_code;
        END IF;

        UPDATE public.lms_content_health_issues
        SET status = 'resolved', resolved_by = p_actor_id, resolved_at = NOW(), last_checked_at = NOW(),
            history = COALESCE(history, '[]'::jsonb) || jsonb_build_array(jsonb_build_object('action', 'auto_fixed', 'by', p_actor_id, 'at', NOW()))
        WHERE id = v_issue_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE, 'auto_fixed', TRUE);

    ELSIF v_act = 'bulk_action' THEN
        FOR v_elem_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'issue_ids', '[]'::jsonb)) LOOP
            IF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'assign' THEN
                UPDATE public.lms_content_health_issues
                SET assigned_to = NULLIF(p_payload->>'reviewer_id', '')::UUID, status = 'in_review', last_checked_at = NOW()
                WHERE id = v_elem_text::UUID AND school_id = p_school_id;
                v_resolved_cnt := v_resolved_cnt + 1;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'review' THEN
                UPDATE public.lms_content_health_issues SET status = 'in_review', last_checked_at = NOW() WHERE id = v_elem_text::UUID AND school_id = p_school_id;
                v_resolved_cnt := v_resolved_cnt + 1;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'reopen' THEN
                UPDATE public.lms_content_health_issues SET status = 'open', resolved_at = NULL, last_checked_at = NOW() WHERE id = v_elem_text::UUID AND school_id = p_school_id;
                v_resolved_cnt := v_resolved_cnt + 1;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'ignore' THEN
                UPDATE public.lms_content_health_issues SET status = 'ignored', ignore_reason = COALESCE(NULLIF(TRIM(p_payload->>'reason'), ''), 'Bulk ignored by reviewer'), last_checked_at = NOW()
                WHERE id = v_elem_text::UUID AND school_id = p_school_id;
                v_resolved_cnt := v_resolved_cnt + 1;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'resolve' THEN
                BEGIN
                    PERFORM public.fn_lms_content_health_engine(p_school_id, p_actor_id, p_actor_role, 'mark_resolved', jsonb_build_object('issue_id', v_elem_text));
                    v_resolved_cnt := v_resolved_cnt + 1;
                EXCEPTION WHEN OTHERS THEN
                    v_failed_cnt := v_failed_cnt + 1;
                END;
            END IF;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE, 'updated_count', v_resolved_cnt, 'failed_count', v_failed_cnt);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported content health op %', v_act;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.fn_lms_content_library_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
    v_act TEXT := LOWER(COALESCE(p_action, 'overview'));
    v_res_id UUID := NULLIF(p_payload->>'resource_id', '')::UUID;
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_chapter_id UUID := NULLIF(p_payload->>'chapter_id', '')::UUID;
    v_topic_id UUID := NULLIF(p_payload->>'topic_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_uploaded_by UUID := NULLIF(p_payload->>'uploaded_by', '')::UUID;
    v_tab TEXT := LOWER(COALESCE(p_payload->>'tab', 'all'));
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_category TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'category_code', ''))), '');
    v_pub_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'publication_status', ''))), '');
    v_rev_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'review_status', ''))), '');
    v_tag TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'tag', ''))), '');
    v_sort TEXT := LOWER(COALESCE(p_payload->>'sort', 'recently_added'));
    v_sb TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'sort_by', ''))), '');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_payload->>'sort_dir', p_payload->>'sort_order', 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 15)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_min_size BIGINT := COALESCE((p_payload->>'min_size_bytes')::BIGINT, 0);
    v_max_size BIGINT := COALESCE((p_payload->>'max_size_bytes')::BIGINT, 0);
    v_date_from TIMESTAMPTZ := NULLIF(p_payload->>'date_from', '')::TIMESTAMPTZ;
    v_date_to TIMESTAMPTZ := NULLIF(p_payload->>'date_to', '')::TIMESTAMPTZ;
    v_types TEXT[];
    v_statuses TEXT[];
    v_tags TEXT[];
    v_kpis JSONB;
    v_items JSONB := '[]'::jsonb;
    v_total INT := 0;
    v_id UUID;
    v_ver INT;
    v_dup_id UUID;
    v_use_cnt INT;
    v_elem JSONB;
    v_rid_text TEXT;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF jsonb_typeof(p_payload->'resource_types') = 'array' AND jsonb_array_length(p_payload->'resource_types') > 0 THEN
        SELECT array_agg(LOWER(x)) INTO v_types FROM jsonb_array_elements_text(p_payload->'resource_types') x;
    ELSIF NULLIF(TRIM(COALESCE(p_payload->>'resource_type', '')), '') IS NOT NULL THEN
        v_types := ARRAY[LOWER(TRIM(p_payload->>'resource_type'))];
    END IF;

    IF jsonb_typeof(p_payload->'statuses') = 'array' AND jsonb_array_length(p_payload->'statuses') > 0 THEN
        SELECT array_agg(LOWER(x)) INTO v_statuses FROM jsonb_array_elements_text(p_payload->'statuses') x;
    END IF;

    IF jsonb_typeof(p_payload->'tags') = 'array' THEN
        SELECT COALESCE(array_agg(TRIM(x)), '{}'::text[]) INTO v_tags FROM jsonb_array_elements_text(p_payload->'tags') x WHERE TRIM(x) <> '';
    ELSE
        v_tags := '{}'::text[];
    END IF;

    IF v_act = 'overview' THEN
        SELECT jsonb_build_object(
            'total_resources', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE)),
            'videos', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('video', 'mp4')),
            'documents', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('document', 'pdf', 'doc', 'docx', 'worksheet')),
            'images', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('image', 'png', 'jpg', 'diagram')),
            'audio', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('audio', 'mp3')),
            'presentations', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('presentation', 'ppt', 'slides')),
            'interactive', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('interactive', 'simulation', 'quiz')),
            'scorm_xapi', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(r.resource_type) IN ('scorm', 'scorm_xapi', 'xapi')),
            'my_uploads', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND COALESCE(r.owner_id, r.created_by) = p_actor_id),
            'shared_resources', COUNT(*) FILTER (WHERE NOT COALESCE(r.is_archived, FALSE) AND LOWER(COALESCE(r.visibility, 'shared')) IN ('shared', 'public', 'institution')),
            'archived_resources', COUNT(*) FILTER (WHERE COALESCE(r.is_archived, FALSE) OR LOWER(COALESCE(r.publication_status, '')) = 'archived'),
            'storage_used_bytes', COALESCE(SUM(COALESCE(r.file_size_bytes, 0)), 0),
            'recently_added_7d', COUNT(*) FILTER (WHERE r.created_at >= NOW() - INTERVAL '7 days')
        )
        INTO v_kpis
        FROM public.lms_course_resources r
        WHERE r.school_id = p_school_id AND r.deleted_at IS NULL;

        WITH filtered AS (
            SELECT
                r.*,
                COALESCE(pr.full_name, 'Faculty') AS uploader_name,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COALESCE((
                    SELECT COUNT(DISTINCT l.course_id)::INT
                    FROM public.lms_course_resource_links l
                    WHERE l.resource_id = r.id AND l.deleted_at IS NULL
                ), CASE WHEN r.course_id IS NOT NULL THEN 1 ELSE 0 END) AS linked_courses_count,
                COALESCE((
                    SELECT COUNT(*)::INT
                    FROM public.lms_course_resource_links l
                    WHERE l.resource_id = r.id AND l.deleted_at IS NULL
                ), CASE WHEN r.topic_id IS NOT NULL THEN 1 ELSE 0 END) AS linked_lessons_count
            FROM public.lms_course_resources r
            LEFT JOIN public.profiles pr ON pr.id = COALESCE(r.owner_id, r.created_by)
            LEFT JOIN public.subjects sub ON sub.id = r.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = r.academic_subject_id
            WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
              AND (
                  (v_tab = 'archived' AND (COALESCE(r.is_archived, FALSE) OR LOWER(COALESCE(r.publication_status, '')) = 'archived'))
                  OR (v_tab <> 'archived' AND NOT COALESCE(r.is_archived, FALSE) AND LOWER(COALESCE(r.publication_status, '')) <> 'archived')
              )
              AND (
                  v_tab IN ('all', 'archived')
                  OR (v_tab = 'video' AND LOWER(r.resource_type) IN ('video', 'mp4'))
                  OR (v_tab = 'document' AND LOWER(r.resource_type) IN ('document', 'pdf', 'doc', 'docx', 'worksheet'))
                  OR (v_tab = 'image' AND LOWER(r.resource_type) IN ('image', 'png', 'jpg', 'diagram'))
                  OR (v_tab = 'audio' AND LOWER(r.resource_type) IN ('audio', 'mp3'))
                  OR (v_tab = 'presentation' AND LOWER(r.resource_type) IN ('presentation', 'ppt', 'slides'))
                  OR (v_tab = 'interactive' AND LOWER(r.resource_type) IN ('interactive', 'simulation', 'quiz'))
                  OR (v_tab = 'scorm_xapi' AND LOWER(r.resource_type) IN ('scorm', 'scorm_xapi', 'xapi'))
                  OR (v_tab = 'my_uploads' AND COALESCE(r.owner_id, r.created_by) = p_actor_id)
                  OR (v_tab = 'shared' AND LOWER(COALESCE(r.visibility, 'shared')) IN ('shared', 'public', 'institution'))
              )
              AND (v_session IS NULL OR COALESCE(r.academic_session, '2026-27') = v_session)
              AND (v_subject_id IS NULL OR r.subject_id = v_subject_id OR r.academic_subject_id = v_subject_id)
              AND (v_course_id IS NULL OR r.course_id = v_course_id OR EXISTS (SELECT 1 FROM public.lms_course_resource_links l WHERE l.resource_id = r.id AND l.course_id = v_course_id AND l.deleted_at IS NULL))
              AND (v_chapter_id IS NULL OR r.chapter_id = v_chapter_id OR EXISTS (SELECT 1 FROM public.lms_course_resource_links l WHERE l.resource_id = r.id AND l.chapter_id = v_chapter_id AND l.deleted_at IS NULL))
              AND (v_topic_id IS NULL OR r.topic_id = v_topic_id OR EXISTS (SELECT 1 FROM public.lms_course_resource_links l WHERE l.resource_id = r.id AND l.topic_id = v_topic_id AND l.deleted_at IS NULL))
              AND (v_types IS NULL OR LOWER(r.resource_type) = ANY(v_types))
              AND (v_statuses IS NULL OR LOWER(COALESCE(r.publication_status, 'published')) = ANY(v_statuses))
              AND (v_pub_status IS NULL OR LOWER(COALESCE(r.publication_status, 'published')) = v_pub_status)
              AND (v_rev_status IS NULL OR LOWER(COALESCE(r.review_status, 'approved')) = v_rev_status)
              AND (v_category IS NULL OR LOWER(COALESCE(r.category_code, '')) = v_category)
              AND (v_uploaded_by IS NULL OR COALESCE(r.owner_id, r.created_by) = v_uploaded_by)
              AND (v_tag IS NULL OR EXISTS (SELECT 1 FROM unnest(COALESCE(r.tags, '{}'::text[])) t WHERE LOWER(t) LIKE '%' || v_tag || '%'))
              AND (v_min_size <= 0 OR COALESCE(r.file_size_bytes, 0) >= v_min_size)
              AND (v_max_size <= 0 OR COALESCE(r.file_size_bytes, 0) <= v_max_size)
              AND (v_date_from IS NULL OR r.created_at >= v_date_from)
              AND (v_date_to IS NULL OR r.created_at <= v_date_to)
              AND (
                  v_search IS NULL OR LOWER(
                      r.title || ' ' || COALESCE(r.description, '') || ' ' || COALESCE(r.file_name, '') || ' ' ||
                      COALESCE(array_to_string(r.tags, ' '), '') || ' ' || COALESCE(pr.full_name, '')
                  ) LIKE '%' || v_search || '%'
              )
        )
        SELECT
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg(to_jsonb(p_row) - '_rn' ORDER BY p_row._rn)
                FROM (
                    SELECT
                        f.id, f.course_id, f.chapter_id, f.topic_id, f.document_id,
                        f.title, COALESCE(f.description, '') AS description,
                        LOWER(f.resource_type) AS resource_type,
                        COALESCE(f.category_code, '') AS category_code,
                        COALESCE(f.academic_session, '2026-27') AS academic_session,
                        f.subject_id, f.subject_name,
                        COALESCE(f.file_url, f.external_url, '') AS file_url,
                        COALESCE(f.external_url, '') AS external_url,
                        COALESCE(f.file_name, '') AS file_name,
                        COALESCE(f.file_size_bytes, 0) AS file_size_bytes,
                        COALESCE(f.duration_seconds, 0) AS duration_seconds,
                        COALESCE(f.thumbnail_url, '') AS thumbnail_url,
                        COALESCE(f.tags, '{}'::text[]) AS tags,
                        COALESCE(f.difficulty_level, 'basic') AS difficulty_level,
                        COALESCE(f.language_code, 'EN') AS language_code,
                        COALESCE(f.visibility, 'shared') AS visibility,
                        COALESCE(f.copyright_attribution, '') AS copyright_attribution,
                        COALESCE(f.access_permissions, '{}'::jsonb) AS access_permissions,
                        COALESCE(f.publication_status, 'published') AS publication_status,
                        COALESCE(f.review_status, 'approved') AS review_status,
                        COALESCE(f.processing_status, 'ready') AS processing_status,
                        COALESCE(f.version_number, 1) AS version_number,
                        GREATEST(COALESCE(f.usage_count, 0), f.linked_lessons_count) AS usage_count,
                        COALESCE(f.views_count, 0) AS views_count,
                        COALESCE(f.downloads_count, 0) AS downloads_count,
                        f.linked_courses_count,
                        f.linked_lessons_count,
                        f.uploader_name,
                        f.is_downloadable,
                        f.is_published,
                        COALESCE(f.is_archived, FALSE) AS is_archived,
                        f.created_at,
                        f.updated_at,
                        ROW_NUMBER() OVER (ORDER BY
                            CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.title, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.title, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'resource_type' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.resource_type, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'resource_type' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.resource_type, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'subject_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.subject_name, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'subject_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.subject_name, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'file_size_bytes' AND v_sd = 'ASC' THEN COALESCE(f.file_size_bytes, 0) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'file_size_bytes' AND v_sd = 'DESC' THEN COALESCE(f.file_size_bytes, 0) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'usage_count' AND v_sd = 'ASC' THEN GREATEST(COALESCE(f.usage_count, 0), f.linked_lessons_count) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'usage_count' AND v_sd = 'DESC' THEN GREATEST(COALESCE(f.usage_count, 0), f.linked_lessons_count) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'views_count' AND v_sd = 'ASC' THEN COALESCE(f.views_count, 0) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'views_count' AND v_sd = 'DESC' THEN COALESCE(f.views_count, 0) END DESC NULLS LAST,
                            CASE WHEN v_sb IN ('publication_status', 'status') AND v_sd = 'ASC' THEN LOWER(COALESCE(f.publication_status, 'published')) END ASC NULLS LAST,
                            CASE WHEN v_sb IN ('publication_status', 'status') AND v_sd = 'DESC' THEN LOWER(COALESCE(f.publication_status, 'published')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'uploader_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.uploader_name, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'uploader_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.uploader_name, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'created_at' AND v_sd = 'ASC' THEN f.created_at END ASC NULLS LAST,
                            CASE WHEN v_sb = 'created_at' AND v_sd = 'DESC' THEN f.created_at END DESC NULLS LAST,
                            CASE WHEN v_sb IS NULL AND v_sort = 'title_asc' THEN LOWER(COALESCE(f.title, '')) END ASC,
                            CASE WHEN v_sb IS NULL AND v_sort = 'most_used' THEN GREATEST(COALESCE(f.usage_count, 0), f.linked_lessons_count) END DESC,
                            CASE WHEN v_sb IS NULL AND v_sort = 'largest_size' THEN COALESCE(f.file_size_bytes, 0) END DESC,
                            f.created_at DESC NULLS LAST, f.id ASC
                        ) AS _rn
                    FROM filtered f
                    ORDER BY _rn
                    LIMIT v_page_size OFFSET v_offset
                ) p_row
            ), '[]'::jsonb)
        INTO v_total, v_items;

        RETURN jsonb_build_object(
            'kpis', v_kpis,
            'items', v_items,
            'total', v_total,
            'page', v_page,
            'page_size', v_page_size
        );

    ELSIF v_act = 'create_resource' THEN
        IF NULLIF(TRIM(COALESCE(p_payload->>'title', '')), '') IS NULL THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Resource title is required';
        END IF;

        IF NULLIF(TRIM(COALESCE(p_payload->>'checksum_sha256', '')), '') IS NOT NULL AND NOT COALESCE((p_payload->>'allow_duplicate')::BOOLEAN, FALSE) THEN
            SELECT id INTO v_dup_id FROM public.lms_course_resources
            WHERE school_id = p_school_id AND deleted_at IS NULL AND checksum_sha256 = TRIM(p_payload->>'checksum_sha256') LIMIT 1;
            IF v_dup_id IS NOT NULL THEN
                RETURN jsonb_build_object('duplicate_detected', TRUE, 'existing_resource_id', v_dup_id);
            END IF;
        END IF;

        INSERT INTO public.lms_course_resources (
            school_id, course_id, chapter_id, topic_id, document_id, title, description, resource_type,
            file_url, external_url, file_name, file_size_bytes, mime_type, duration_seconds, thumbnail_url,
            checksum_sha256, academic_session, subject_id, category_code, tags, difficulty_level,
            language_code, visibility, owner_id, copyright_attribution, access_permissions,
            publication_status, review_status, processing_status, is_downloadable, is_published, created_by
        )
        VALUES (
            p_school_id, v_course_id, v_chapter_id, v_topic_id, NULLIF(p_payload->>'document_id', '')::UUID,
            TRIM(p_payload->>'title'),
            COALESCE(p_payload->>'description', ''),
            COALESCE(NULLIF(LOWER(TRIM(p_payload->>'resource_type')), ''), 'document'),
            NULLIF(TRIM(p_payload->>'file_url'), ''),
            NULLIF(TRIM(p_payload->>'external_url'), ''),
            NULLIF(TRIM(p_payload->>'file_name'), ''),
            COALESCE((p_payload->>'file_size_bytes')::BIGINT, 0),
            NULLIF(TRIM(p_payload->>'mime_type'), ''),
            COALESCE((p_payload->>'duration_seconds')::INT, 0),
            NULLIF(TRIM(p_payload->>'thumbnail_url'), ''),
            NULLIF(TRIM(p_payload->>'checksum_sha256'), ''),
            COALESCE(v_session, '2026-27'),
            v_subject_id,
            NULLIF(LOWER(TRIM(p_payload->>'category_code')), ''),
            v_tags,
            COALESCE(NULLIF(LOWER(p_payload->>'difficulty_level'), ''), 'basic'),
            COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), 'EN'),
            COALESCE(NULLIF(LOWER(p_payload->>'visibility'), ''), 'shared'),
            COALESCE(NULLIF(p_payload->>'owner_id', '')::UUID, p_actor_id),
            NULLIF(TRIM(p_payload->>'copyright_attribution'), ''),
            COALESCE(p_payload->'access_permissions', '{"roles":["teacher","admin","student"],"allow_download":true}'::jsonb),
            COALESCE(v_pub_status, 'published'),
            COALESCE(v_rev_status, 'approved'),
            COALESCE(NULLIF(LOWER(p_payload->>'processing_status'), ''), 'ready'),
            COALESCE((p_payload->>'is_downloadable')::BOOLEAN, TRUE),
            COALESCE(v_pub_status, 'published') = 'published',
            p_actor_id
        )
        RETURNING id INTO v_id;

        INSERT INTO public.lms_resource_versions (
            school_id, resource_id, version_number, file_url, external_url, document_id,
            file_name, file_size_bytes, checksum_sha256, uploaded_by, notes, is_current
        )
        VALUES (
            p_school_id, v_id, 1,
            NULLIF(TRIM(p_payload->>'file_url'), ''),
            NULLIF(TRIM(p_payload->>'external_url'), ''),
            NULLIF(p_payload->>'document_id', '')::UUID,
            NULLIF(TRIM(p_payload->>'file_name'), ''),
            COALESCE((p_payload->>'file_size_bytes')::BIGINT, 0),
            NULLIF(TRIM(p_payload->>'checksum_sha256'), ''),
            p_actor_id,
            'Initial upload',
            TRUE
        );

        IF v_course_id IS NOT NULL THEN
            INSERT INTO public.lms_course_resource_links (
                school_id, resource_id, course_id, chapter_id, topic_id, usage_type, linked_by
            )
            VALUES (
                p_school_id, v_id, v_course_id, v_chapter_id, v_topic_id,
                CASE WHEN v_topic_id IS NOT NULL THEN 'lesson_attachment' ELSE 'course_resource' END,
                p_actor_id
            ) ON CONFLICT DO NOTHING;
            UPDATE public.lms_course_resources SET usage_count = 1 WHERE id = v_id;
        END IF;

        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'create_resource', 'lms_resource', p_payload->>'title', 'Added resource to Content Library');
        RETURN jsonb_build_object('success', TRUE, 'resource_id', v_id);

    ELSIF v_act = 'update_resource' THEN
        UPDATE public.lms_course_resources
        SET title = COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), title),
            description = CASE WHEN p_payload ? 'description' THEN COALESCE(p_payload->>'description', '') ELSE description END,
            resource_type = COALESCE(NULLIF(LOWER(TRIM(p_payload->>'resource_type')), ''), resource_type),
            category_code = CASE WHEN p_payload ? 'category_code' THEN NULLIF(LOWER(TRIM(p_payload->>'category_code')), '') ELSE category_code END,
            academic_session = CASE WHEN p_payload ? 'academic_session' THEN NULLIF(TRIM(p_payload->>'academic_session'), '') ELSE academic_session END,
            subject_id = CASE WHEN p_payload ? 'subject_id' THEN v_subject_id ELSE subject_id END,
            tags = CASE WHEN p_payload ? 'tags' THEN v_tags ELSE tags END,
            difficulty_level = COALESCE(NULLIF(LOWER(p_payload->>'difficulty_level'), ''), difficulty_level),
            language_code = COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), language_code),
            visibility = COALESCE(NULLIF(LOWER(p_payload->>'visibility'), ''), visibility),
            copyright_attribution = CASE WHEN p_payload ? 'copyright_attribution' THEN NULLIF(TRIM(p_payload->>'copyright_attribution'), '') ELSE copyright_attribution END,
            access_permissions = COALESCE(p_payload->'access_permissions', access_permissions),
            publication_status = COALESCE(v_pub_status, publication_status),
            review_status = COALESCE(v_rev_status, review_status),
            duration_seconds = COALESCE((p_payload->>'duration_seconds')::INT, duration_seconds),
            thumbnail_url = CASE WHEN p_payload ? 'thumbnail_url' THEN NULLIF(TRIM(p_payload->>'thumbnail_url'), '') ELSE thumbnail_url END,
            is_downloadable = COALESCE((p_payload->>'is_downloadable')::BOOLEAN, is_downloadable),
            is_published = CASE WHEN v_pub_status IS NOT NULL THEN (v_pub_status = 'published') ELSE is_published END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_res_id AND school_id = p_school_id AND deleted_at IS NULL;
        IF NOT FOUND THEN RAISE EXCEPTION 'NOT_FOUND: Resource not found'; END IF;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'update_resource', 'lms_resource', v_res_id::TEXT, 'Updated resource metadata');
        RETURN jsonb_build_object('success', TRUE, 'resource_id', v_res_id);

    ELSIF v_act = 'replace_file' THEN
        SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_ver
        FROM public.lms_resource_versions WHERE resource_id = v_res_id AND school_id = p_school_id;

        UPDATE public.lms_resource_versions SET is_current = FALSE WHERE resource_id = v_res_id AND school_id = p_school_id;

        INSERT INTO public.lms_resource_versions (
            school_id, resource_id, version_number, file_url, external_url, document_id,
            file_name, file_size_bytes, checksum_sha256, uploaded_by, notes, is_current
        )
        VALUES (
            p_school_id, v_res_id, v_ver,
            NULLIF(TRIM(p_payload->>'file_url'), ''),
            NULLIF(TRIM(p_payload->>'external_url'), ''),
            NULLIF(p_payload->>'document_id', '')::UUID,
            NULLIF(TRIM(p_payload->>'file_name'), ''),
            COALESCE((p_payload->>'file_size_bytes')::BIGINT, 0),
            NULLIF(TRIM(p_payload->>'checksum_sha256'), ''),
            p_actor_id,
            COALESCE(NULLIF(TRIM(p_payload->>'notes'), ''), 'Replaced resource file'),
            TRUE
        );

        UPDATE public.lms_course_resources
        SET file_url = COALESCE(NULLIF(TRIM(p_payload->>'file_url'), ''), file_url),
            external_url = CASE WHEN p_payload ? 'external_url' THEN NULLIF(TRIM(p_payload->>'external_url'), '') ELSE external_url END,
            document_id = COALESCE(NULLIF(p_payload->>'document_id', '')::UUID, document_id),
            file_name = COALESCE(NULLIF(TRIM(p_payload->>'file_name'), ''), file_name),
            file_size_bytes = COALESCE((p_payload->>'file_size_bytes')::BIGINT, file_size_bytes),
            checksum_sha256 = COALESCE(NULLIF(TRIM(p_payload->>'checksum_sha256'), ''), checksum_sha256),
            version_number = v_ver,
            processing_status = 'ready',
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_res_id AND school_id = p_school_id AND deleted_at IS NULL;

        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'replace_resource_file', 'lms_resource', v_res_id::TEXT, 'Uploaded v' || v_ver);
        RETURN jsonb_build_object('success', TRUE, 'version_number', v_ver);

    ELSIF v_act = 'restore_version' THEN
        SELECT MAX(version_number) + 1 INTO v_ver FROM public.lms_resource_versions WHERE resource_id = v_res_id;
        INSERT INTO public.lms_resource_versions (
            school_id, resource_id, version_number, file_url, external_url, document_id,
            file_name, file_size_bytes, checksum_sha256, uploaded_by, notes, is_current
        )
        SELECT school_id, resource_id, COALESCE(v_ver, 1), file_url, external_url, document_id,
               file_name, file_size_bytes, checksum_sha256, p_actor_id, 'Restored from v' || version_number, TRUE
        FROM public.lms_resource_versions WHERE id = NULLIF(p_payload->>'version_id', '')::UUID AND resource_id = v_res_id AND school_id = p_school_id;

        IF NOT FOUND THEN RAISE EXCEPTION 'NOT_FOUND: Version record not found'; END IF;
        UPDATE public.lms_resource_versions SET is_current = FALSE WHERE resource_id = v_res_id AND version_number < COALESCE(v_ver, 1);

        UPDATE public.lms_course_resources r
        SET file_url = v.file_url, external_url = v.external_url, document_id = v.document_id,
            file_name = v.file_name, file_size_bytes = v.file_size_bytes, checksum_sha256 = v.checksum_sha256,
            version_number = v.version_number, updated_by = p_actor_id, updated_at = NOW()
        FROM public.lms_resource_versions v
        WHERE v.resource_id = r.id AND v.version_number = COALESCE(v_ver, 1) AND r.id = v_res_id;

        RETURN jsonb_build_object('success', TRUE, 'version_number', COALESCE(v_ver, 1));

    ELSIF v_act = 'version_history' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', v.id,
            'version_number', v.version_number,
            'file_url', COALESCE(v.file_url, v.external_url, ''),
            'file_name', COALESCE(v.file_name, ''),
            'file_size_bytes', v.file_size_bytes,
            'uploaded_by', COALESCE(pr.full_name, 'Faculty'),
            'notes', COALESCE(v.notes, ''),
            'is_current', v.is_current,
            'created_at', v.created_at
        ) ORDER BY v.version_number DESC), '[]'::jsonb)
        INTO v_items
        FROM public.lms_resource_versions v
        LEFT JOIN public.profiles pr ON pr.id = v.uploaded_by
        WHERE v.resource_id = v_res_id AND v.school_id = p_school_id;
        RETURN jsonb_build_object('versions', v_items);

    ELSIF v_act = 'usage_detail' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'link_id', l.id,
            'course_id', c.id,
            'course_title', c.title,
            'chapter_id', ch.id,
            'chapter_title', COALESCE(ch.title, 'Course Level'),
            'topic_id', ct.id,
            'topic_title', COALESCE(ct.title, '-'),
            'content_position', l.content_position,
            'usage_type', l.usage_type,
            'linked_at', l.linked_at,
            'linked_by', COALESCE(pr.full_name, 'Faculty'),
            'status', l.status
        ) ORDER BY l.linked_at DESC), '[]'::jsonb)
        INTO v_items
        FROM public.lms_course_resource_links l
        JOIN public.courses c ON c.id = l.course_id
        LEFT JOIN public.course_chapters ch ON ch.id = l.chapter_id
        LEFT JOIN public.course_topics ct ON ct.id = l.topic_id
        LEFT JOIN public.profiles pr ON pr.id = l.linked_by
        WHERE l.resource_id = v_res_id AND l.school_id = p_school_id AND l.deleted_at IS NULL AND c.deleted_at IS NULL;
        RETURN jsonb_build_object('usages', v_items);

    ELSIF v_act = 'link_to_lessons' THEN
        IF jsonb_typeof(p_payload->'targets') = 'array' AND jsonb_array_length(p_payload->'targets') > 0 THEN
            FOR v_elem IN SELECT jsonb_array_elements(p_payload->'targets') LOOP
                INSERT INTO public.lms_course_resource_links (
                    school_id, resource_id, course_id, chapter_id, topic_id, usage_type, linked_by
                )
                VALUES (
                    p_school_id, v_res_id,
                    NULLIF(v_elem->>'course_id', '')::UUID,
                    NULLIF(v_elem->>'chapter_id', '')::UUID,
                    NULLIF(v_elem->>'topic_id', '')::UUID,
                    COALESCE(NULLIF(v_elem->>'usage_type', ''), 'lesson_attachment'),
                    p_actor_id
                ) ON CONFLICT DO NOTHING;
            END LOOP;
        ELSIF v_course_id IS NOT NULL THEN
            INSERT INTO public.lms_course_resource_links (
                school_id, resource_id, course_id, chapter_id, topic_id, usage_type, linked_by
            )
            VALUES (
                p_school_id, v_res_id, v_course_id, v_chapter_id, v_topic_id,
                CASE WHEN v_topic_id IS NOT NULL THEN 'lesson_attachment' ELSE 'course_resource' END,
                p_actor_id
            ) ON CONFLICT DO NOTHING;
        END IF;
        SELECT COUNT(*)::INT INTO v_use_cnt FROM public.lms_course_resource_links WHERE resource_id = v_res_id AND deleted_at IS NULL;
        UPDATE public.lms_course_resources SET usage_count = v_use_cnt, updated_at = NOW() WHERE id = v_res_id;
        RETURN jsonb_build_object('success', TRUE, 'usage_count', v_use_cnt);

    ELSIF v_act = 'unlink_from_lesson' THEN
        UPDATE public.lms_course_resource_links SET deleted_at = NOW()
        WHERE id = NULLIF(p_payload->>'link_id', '')::UUID AND resource_id = v_res_id AND school_id = p_school_id;
        SELECT COUNT(*)::INT INTO v_use_cnt FROM public.lms_course_resource_links WHERE resource_id = v_res_id AND deleted_at IS NULL;
        UPDATE public.lms_course_resources SET usage_count = v_use_cnt WHERE id = v_res_id;
        RETURN jsonb_build_object('success', TRUE, 'usage_count', v_use_cnt);

    ELSIF v_act = 'duplicate_metadata' THEN
        INSERT INTO public.lms_course_resources (
            school_id, document_id, title, description, resource_type, file_url, external_url,
            file_name, file_size_bytes, mime_type, duration_seconds, thumbnail_url, checksum_sha256,
            academic_session, subject_id, category_code, tags, difficulty_level, language_code,
            visibility, owner_id, copyright_attribution, access_permissions, publication_status,
            review_status, processing_status, is_downloadable, is_published, created_by
        )
        SELECT school_id, document_id, title || ' (Copy)', description, resource_type, file_url, external_url,
               file_name, file_size_bytes, mime_type, duration_seconds, thumbnail_url, checksum_sha256,
               academic_session, subject_id, category_code, tags, difficulty_level, language_code,
               visibility, p_actor_id, copyright_attribution, access_permissions, 'draft',
               'approved', processing_status, is_downloadable, FALSE, p_actor_id
        FROM public.lms_course_resources WHERE id = v_res_id AND school_id = p_school_id AND deleted_at IS NULL
        RETURNING id INTO v_id;
        RETURN jsonb_build_object('success', TRUE, 'resource_id', v_id);

    ELSIF v_act = 'archive' THEN
        UPDATE public.lms_course_resources SET is_archived = TRUE, publication_status = 'archived', is_published = FALSE, archived_at = NOW(), archived_by = p_actor_id, updated_at = NOW()
        WHERE id = v_res_id AND school_id = p_school_id AND deleted_at IS NULL;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'restore' THEN
        UPDATE public.lms_course_resources SET is_archived = FALSE, publication_status = 'published', is_published = TRUE, archived_at = NULL, updated_at = NOW()
        WHERE id = v_res_id AND school_id = p_school_id AND deleted_at IS NULL;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'delete' THEN
        SELECT COUNT(*)::INT INTO v_use_cnt FROM public.lms_course_resource_links WHERE resource_id = v_res_id AND deleted_at IS NULL;
        IF v_use_cnt > 0 AND NOT COALESCE((p_payload->>'force_unlink')::BOOLEAN, FALSE) THEN
            RAISE EXCEPTION 'PRECONDITION_FAILED: Resource is currently linked to % course/lesson(s). Unlink or archive instead.', v_use_cnt;
        END IF;
        UPDATE public.lms_course_resource_links SET deleted_at = NOW() WHERE resource_id = v_res_id AND school_id = p_school_id;
        UPDATE public.lms_course_resources SET deleted_at = NOW(), updated_by = p_actor_id WHERE id = v_res_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act IN ('track_view', 'track_download') THEN
        UPDATE public.lms_course_resources
        SET views_count = views_count + CASE WHEN v_act = 'track_view' THEN 1 ELSE 0 END,
            downloads_count = downloads_count + CASE WHEN v_act = 'track_download' THEN 1 ELSE 0 END
        WHERE id = v_res_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'bulk_action' THEN
        v_id := NULL;
        FOR v_rid_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'resource_ids', '[]'::jsonb)) LOOP
            IF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'archive' THEN
                UPDATE public.lms_course_resources SET is_archived = TRUE, publication_status = 'archived', is_published = FALSE, archived_at = NOW(), archived_by = p_actor_id WHERE id = v_rid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'restore' THEN
                UPDATE public.lms_course_resources SET is_archived = FALSE, publication_status = 'published', is_published = TRUE, archived_at = NULL WHERE id = v_rid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'categorize' THEN
                UPDATE public.lms_course_resources SET category_code = NULLIF(LOWER(TRIM(p_payload->>'category_code')), ''), updated_at = NOW() WHERE id = v_rid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'tag' THEN
                UPDATE public.lms_course_resources SET tags = (SELECT COALESCE(array_agg(DISTINCT t), '{}'::text[]) FROM unnest(COALESCE(tags, '{}'::text[]) || v_tags) t), updated_at = NOW() WHERE id = v_rid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'link_course' AND v_course_id IS NOT NULL THEN
                INSERT INTO public.lms_course_resource_links (school_id, resource_id, course_id, chapter_id, topic_id, usage_type, linked_by)
                VALUES (p_school_id, v_rid_text::UUID, v_course_id, v_chapter_id, v_topic_id, CASE WHEN v_topic_id IS NOT NULL THEN 'lesson_attachment' ELSE 'course_resource' END, p_actor_id)
                ON CONFLICT DO NOTHING;
                UPDATE public.lms_course_resources r SET usage_count = (SELECT COUNT(*)::INT FROM public.lms_course_resource_links l WHERE l.resource_id = r.id AND l.deleted_at IS NULL) WHERE r.id = v_rid_text::UUID;
            END IF;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported content library operation %', v_act;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.fn_lms_studio_enrolments_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
    v_act TEXT := LOWER(COALESCE(p_action, 'list'));
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_new_course_id UUID := NULLIF(p_payload->>'new_course_id', '')::UUID;
    v_class_id UUID := NULLIF(p_payload->>'class_id', '')::UUID;
    v_section_id UUID := NULLIF(p_payload->>'section_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_scope TEXT := LOWER(COALESCE(p_payload->>'scope', 'all'));
    v_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_etype TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'enrollment_type', ''))), '');
    v_vis TEXT := NULLIF(UPPER(TRIM(COALESCE(p_payload->>'visibility', ''))), '');
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 15)));
    v_kpis JSONB;
    v_items JSONB := '[]'::jsonb;
    v_total_count INT := 0;
    v_added INT := 0;
    v_sid_text TEXT;
    v_enid_text TEXT;
    v_sb TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'sort_by', ''))), '');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_payload->>'sort_dir', p_payload->>'sort_order', 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'list' THEN
        WITH base AS (
            SELECT
                en.id, en.course_id, c.title AS course_title,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                c.subject_id, c.visibility, c.academic_session,
                en.student_id, pr.full_name AS student_name,
                COALESCE(pr.admission_number, UPPER(LEFT(pr.id::TEXT, 8))) AS admission_number,
                pr.avatar_url,
                sca.class_id, COALESCE(ac.name, pr.class, '-') AS class_name,
                sca.section_id, COALESCE(sec.name, '-') AS section_name,
                COALESCE(en.enrollment_type, 'manual') AS enrollment_type,
                en.enrollment_source,
                ROUND(COALESCE(en.completion_pct, 0))::INT AS completion_pct,
                en.enrolled_at, en.last_accessed_at, en.completed_at, en.status, en.deleted_at
            FROM public.lms_course_enrollments en
            JOIN public.courses c ON c.id = en.course_id
            JOIN public.profiles pr ON pr.id = en.student_id
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.student_class_assignments sca ON sca.student_id = pr.id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
            LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
            LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
            WHERE en.school_id = p_school_id AND c.deleted_at IS NULL
        ),
        kpis_cte AS (
            SELECT
                COUNT(*) FILTER (WHERE deleted_at IS NULL)::INT AS total_enrolled,
                COUNT(*) FILTER (WHERE deleted_at IS NULL AND status = 'active')::INT AS active_count,
                COUNT(*) FILTER (WHERE deleted_at IS NULL AND status = 'pending')::INT AS pending_count,
                COUNT(*) FILTER (WHERE deleted_at IS NULL AND status = 'suspended')::INT AS suspended_count,
                COUNT(*) FILTER (WHERE deleted_at IS NULL AND status = 'completed')::INT AS completed_count,
                COUNT(*) FILTER (WHERE deleted_at IS NOT NULL OR status IN ('dropped', 'removed'))::INT AS removed_count
            FROM base
        ),
        filtered AS (
            SELECT * FROM base b
            WHERE (v_session IS NULL OR b.academic_session = v_session)
              AND (v_course_id IS NULL OR b.course_id = v_course_id)
              AND (v_subject_id IS NULL OR b.subject_id = v_subject_id)
              AND (v_class_id IS NULL OR b.class_id = v_class_id)
              AND (v_section_id IS NULL OR b.section_id = v_section_id)
              AND (v_etype IS NULL OR b.enrollment_type = v_etype)
              AND (v_vis IS NULL OR UPPER(COALESCE(b.visibility, 'PUBLIC')) = v_vis)
              AND (
                    CASE WHEN v_scope = 'pending' THEN b.deleted_at IS NULL AND b.status = 'pending'
                         WHEN v_scope = 'manual' THEN b.deleted_at IS NULL AND b.enrollment_type = 'manual'
                         WHEN v_scope = 'completed' THEN b.deleted_at IS NULL AND b.status = 'completed'
                         WHEN v_scope = 'suspended' THEN b.deleted_at IS NULL AND b.status = 'suspended'
                         WHEN v_scope = 'history' THEN TRUE
                         ELSE (v_status IS NOT NULL OR b.deleted_at IS NULL)
                    END
                  )
              AND (v_status IS NULL OR (v_status = 'removed' AND (b.deleted_at IS NOT NULL OR b.status IN ('dropped', 'removed'))) OR b.status = v_status)
              AND (v_search IS NULL OR LOWER(b.student_name || ' ' || b.course_title || ' ' || b.admission_number || ' ' || b.class_name) LIKE '%' || v_search || '%')
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg((row_to_json(pg)::jsonb) - '_rn' ORDER BY pg._rn)
                FROM (
                    SELECT *,
                        ROW_NUMBER() OVER (ORDER BY
                            CASE WHEN v_sb = 'student_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(student_name, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'student_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(student_name, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'admission_number' AND v_sd = 'ASC' THEN LOWER(COALESCE(admission_number, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'admission_number' AND v_sd = 'DESC' THEN LOWER(COALESCE(admission_number, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'class_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(class_name, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'class_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(class_name, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'course_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(course_title, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'course_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(course_title, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'subject_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(subject_name, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'subject_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(subject_name, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'enrollment_type' AND v_sd = 'ASC' THEN LOWER(COALESCE(enrollment_type, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'enrollment_type' AND v_sd = 'DESC' THEN LOWER(COALESCE(enrollment_type, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'completion_pct' AND v_sd = 'ASC' THEN COALESCE(completion_pct, 0) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'completion_pct' AND v_sd = 'DESC' THEN COALESCE(completion_pct, 0) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'last_accessed_at' AND v_sd = 'ASC' THEN last_accessed_at END ASC NULLS LAST,
                            CASE WHEN v_sb = 'last_accessed_at' AND v_sd = 'DESC' THEN last_accessed_at END DESC NULLS LAST,
                            CASE WHEN v_sb = 'enrolled_at' AND v_sd = 'ASC' THEN enrolled_at END ASC NULLS LAST,
                            enrolled_at DESC NULLS LAST, id ASC
                        ) AS _rn
                    FROM filtered
                    ORDER BY _rn
                    LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)
                ) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_total_count, v_items;

        RETURN jsonb_build_object(
            'kpis', v_kpis,
            'enrolments', v_items,
            'total_count', v_total_count,
            'page', v_page,
            'page_size', v_page_size,
            'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT)
        );

    ELSIF v_act = 'enroll_students' THEN
        FOR v_sid_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'student_ids', '[]'::jsonb)) LOOP
            INSERT INTO public.lms_course_enrollments (school_id, course_id, student_id, academic_session, enrollment_source, enrollment_type, status, created_by)
            VALUES (
                p_school_id, v_course_id, v_sid_text::UUID, COALESCE(v_session, '2026-27'),
                COALESCE(p_payload->>'enrollment_source', 'teacher_assigned'),
                COALESCE(v_etype, 'manual'), 'active', p_actor_id
            )
            ON CONFLICT (course_id, student_id) DO UPDATE
            SET deleted_at = NULL, status = 'active', enrollment_type = COALESCE(v_etype, lms_course_enrollments.enrollment_type), updated_by = p_actor_id, updated_at = NOW();
            v_added := v_added + 1;
        END LOOP;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'enroll_students', 'lms_course', v_course_id::TEXT, 'Enrolled ' || v_added || ' students');
        RETURN jsonb_build_object('success', TRUE, 'enrolled_count', v_added);

    ELSIF v_act = 'enroll_class_section' THEN
        IF v_course_id IS NULL OR v_class_id IS NULL THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Course and Class are required';
        END IF;
        INSERT INTO public.lms_course_enrollments (school_id, course_id, student_id, academic_session, enrollment_source, enrollment_type, status, created_by)
        SELECT p_school_id, v_course_id, sca.student_id, COALESCE(v_session, '2026-27'), 'class_auto', 'automatic', 'active', p_actor_id
        FROM public.student_class_assignments sca
        WHERE sca.school_id = p_school_id AND sca.class_id = v_class_id
          AND (v_section_id IS NULL OR sca.section_id = v_section_id)
          AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
        ON CONFLICT (course_id, student_id) DO UPDATE
        SET deleted_at = NULL, status = 'active', enrollment_type = 'automatic', updated_by = p_actor_id, updated_at = NOW();
        GET DIAGNOSTICS v_added = ROW_COUNT;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'enroll_class_section', 'lms_course', v_course_id::TEXT, 'Auto-enrolled class/section learners (' || v_added || ')');
        RETURN jsonb_build_object('success', TRUE, 'enrolled_count', v_added);

    ELSIF v_act = 'update_status' THEN
        UPDATE public.lms_course_enrollments
        SET status = COALESCE(v_status, 'active'),
            deleted_at = CASE WHEN v_status IN ('removed', 'dropped') THEN NOW() ELSE NULL END,
            suspended_at = CASE WHEN v_status = 'suspended' THEN NOW() ELSE suspended_at END,
            suspended_reason = COALESCE(p_payload->>'reason', suspended_reason),
            completed_at = CASE WHEN v_status = 'completed' AND completed_at IS NULL THEN NOW() ELSE completed_at END,
            updated_by = p_actor_id, updated_at = NOW()
        WHERE id = NULLIF(p_payload->>'enrolment_id', '')::UUID AND school_id = p_school_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'update_enrolment_status', 'lms_course_enrollment', p_payload->>'enrolment_id', 'Status changed to ' || COALESCE(v_status, 'active'));
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'bulk_status' THEN
        FOR v_enid_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'enrolment_ids', '[]'::jsonb)) LOOP
            UPDATE public.lms_course_enrollments
            SET status = COALESCE(v_status, 'active'),
                deleted_at = CASE WHEN v_status IN ('removed', 'dropped') THEN NOW() ELSE NULL END,
                updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_enid_text::UUID AND school_id = p_school_id;
            v_added := v_added + 1;
        END LOOP;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'bulk_enrolment_status', 'lms_course_enrollment', 'Bulk (' || v_added || ')', 'Bulk updated status to ' || COALESCE(v_status, 'active'));
        RETURN jsonb_build_object('success', TRUE, 'updated_count', v_added);

    ELSIF v_act = 'transfer_course' THEN
        IF v_new_course_id IS NULL THEN RAISE EXCEPTION 'VALIDATION_ERROR: Target course is required'; END IF;
        UPDATE public.lms_course_enrollments
        SET course_id = v_new_course_id, updated_by = p_actor_id, updated_at = NOW()
        WHERE id = NULLIF(p_payload->>'enrolment_id', '')::UUID AND school_id = p_school_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'transfer_enrolment', 'lms_course_enrollment', p_payload->>'enrolment_id', 'Transferred learner to course ' || v_new_course_id::TEXT);
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'remove_enrolment' THEN
        UPDATE public.lms_course_enrollments
        SET deleted_at = NOW(), status = 'removed', updated_by = p_actor_id, updated_at = NOW()
        WHERE id = NULLIF(p_payload->>'enrolment_id', '')::UUID AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'list_students' THEN
        SELECT COALESCE(jsonb_agg(row_to_json(st)::jsonb), '[]'::jsonb)
        INTO v_items
        FROM (
            SELECT pr.id, pr.full_name,
                   COALESCE(pr.admission_number, '') AS admission_number,
                   sca.class_id, COALESCE(ac.name, pr.class, '') AS class_name,
                   sca.section_id, COALESCE(sec.name, '') AS section_name
            FROM public.profiles pr
            LEFT JOIN public.student_class_assignments sca ON sca.student_id = pr.id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
            LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
            LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
            WHERE pr.school_id = p_school_id AND LOWER(COALESCE(pr.role, '')) = 'student'
              AND (v_class_id IS NULL OR sca.class_id = v_class_id)
              AND (v_section_id IS NULL OR sca.section_id = v_section_id)
              AND (v_search IS NULL OR LOWER(pr.full_name || ' ' || COALESCE(pr.admission_number, '')) LIKE '%' || v_search || '%')
            ORDER BY pr.full_name
            LIMIT LEAST(10000, GREATEST(1, COALESCE((p_payload->>'limit')::INT, 150)))
        ) st;
        RETURN jsonb_build_object('students', v_items);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported enrolment action %', v_act;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.fn_lms_studio_qb_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
    v_act TEXT := LOWER(COALESCE(p_action, 'overview'));
    v_qid UUID := NULLIF(p_payload->>'question_id', '')::UUID;
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_chapter_id UUID := NULLIF(p_payload->>'chapter_id', '')::UUID;
    v_topic_id UUID := NULLIF(p_payload->>'topic_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_created_by UUID := NULLIF(p_payload->>'created_by', '')::UUID;
    v_tab TEXT := LOWER(COALESCE(p_payload->>'tab', 'all'));
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_qtype TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'question_type', ''))), '');
    v_diff TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'difficulty', ''))), '');
    v_cat TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'category_code', ''))), '');
    v_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_tag TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'tag', ''))), '');
    v_chapter_txt TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'chapter', ''))), '');
    v_used_filter TEXT := LOWER(TRIM(COALESCE(p_payload->>'used_filter', '')));
    v_sort TEXT := LOWER(COALESCE(p_payload->>'sort', 'recently_added'));
    v_sb TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'sort_by', ''))), '');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_payload->>'sort_dir', p_payload->>'sort_order', 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 15)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_date_from TIMESTAMPTZ := NULLIF(p_payload->>'date_from', '')::TIMESTAMPTZ;
    v_date_to TIMESTAMPTZ := NULLIF(p_payload->>'date_to', '')::TIMESTAMPTZ;
    v_kpis JSONB;
    v_items JSONB := '[]'::jsonb;
    v_total INT := 0;
    v_src RECORD;
    v_new_id UUID;
    v_ver INT;
    v_has_attempts BOOLEAN := FALSE;
    v_use_cnt INT := 0;
    v_qid_text TEXT;
    v_tags_json JSONB;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'overview' THEN
        SELECT jsonb_build_object(
            'total_questions', COUNT(*),
            'published', COUNT(*) FILTER (WHERE LOWER(COALESCE(qb.status, 'approved')) IN ('approved', 'active', 'published')),
            'draft', COUNT(*) FILTER (WHERE LOWER(COALESCE(qb.status, '')) = 'draft'),
            'under_review', COUNT(*) FILTER (WHERE LOWER(COALESCE(qb.status, '')) IN ('under_review', 'pending_review', 'in_review')),
            'archived', COUNT(*) FILTER (WHERE LOWER(COALESCE(qb.status, '')) = 'archived'),
            'categories_count', (SELECT COUNT(DISTINCT COALESCE(NULLIF(qb2.category_code, ''), 'general')) FROM public.question_bank qb2 WHERE qb2.school_id = p_school_id AND qb2.deleted_at IS NULL),
            'subjects_covered', COUNT(DISTINCT qb.subject_id) FILTER (WHERE qb.subject_id IS NOT NULL),
            'used_in_assessments', COUNT(*) FILTER (WHERE GREATEST(COALESCE(qb.usage_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.question_bank_id = qb.id)) > 0),
            'usage_rate_pct', CASE WHEN COUNT(*) = 0 THEN 0 ELSE ROUND((COUNT(*) FILTER (WHERE GREATEST(COALESCE(qb.usage_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.question_bank_id = qb.id)) > 0)::NUMERIC / COUNT(*)) * 100, 1) END
        )
        INTO v_kpis
        FROM public.question_bank qb
        WHERE qb.school_id = p_school_id AND qb.deleted_at IS NULL;

        WITH filtered AS (
            SELECT
                qb.*,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COALESCE(c.title, '') AS course_title,
                COALESCE(ch.title, qb.chapter, '') AS module_title,
                COALESCE(pr.full_name, 'Faculty') AS author_name,
                GREATEST(COALESCE(qb.usage_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.question_bank_id = qb.id)) AS live_usage_count
            FROM public.question_bank qb
            LEFT JOIN public.subjects sub ON sub.id = qb.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = qb.subject_id
            LEFT JOIN public.courses c ON c.id = qb.course_id
            LEFT JOIN public.course_chapters ch ON ch.id = qb.chapter_id
            LEFT JOIN public.profiles pr ON pr.id = COALESCE(qb.created_by, qb.teacher_id)
            WHERE qb.school_id = p_school_id AND qb.deleted_at IS NULL
              AND (
                  (v_tab = 'archived' AND LOWER(COALESCE(qb.status, '')) = 'archived')
                  OR (v_tab <> 'archived' AND LOWER(COALESCE(qb.status, 'approved')) <> 'archived')
              )
              AND (
                  v_tab IN ('all', 'by_subject', 'by_course', 'by_module', 'by_difficulty', 'by_type', 'archived')
                  OR (v_tab = 'my_questions' AND COALESCE(qb.created_by, qb.teacher_id) = p_actor_id)
                  OR (v_tab = 'shared' AND LOWER(COALESCE(qb.visibility, 'shared')) IN ('shared', 'public', 'institution'))
                  OR (v_tab = 'draft' AND LOWER(COALESCE(qb.status, '')) = 'draft')
                  OR (v_tab = 'under_review' AND LOWER(COALESCE(qb.status, '')) IN ('under_review', 'pending_review', 'in_review'))
                  OR (v_tab = 'published' AND LOWER(COALESCE(qb.status, 'approved')) IN ('approved', 'active', 'published'))
              )
              AND (v_session IS NULL OR COALESCE(qb.academic_session, '2026-27') = v_session)
              AND (v_course_id IS NULL OR qb.course_id = v_course_id)
              AND (v_chapter_id IS NULL OR qb.chapter_id = v_chapter_id)
              AND (v_topic_id IS NULL OR qb.topic_id = v_topic_id)
              AND (v_subject_id IS NULL OR qb.subject_id = v_subject_id)
              AND (v_qtype IS NULL OR LOWER(COALESCE(qb.question_type, '')) = v_qtype)
              AND (v_diff IS NULL OR LOWER(COALESCE(qb.difficulty, '')) = v_diff)
              AND (v_cat IS NULL OR LOWER(COALESCE(qb.category_code, '')) = v_cat)
              AND (
                  v_status IS NULL
                  OR (v_status IN ('approved', 'active', 'published') AND LOWER(COALESCE(qb.status, 'approved')) IN ('approved', 'active', 'published'))
                  OR LOWER(COALESCE(qb.status, '')) = v_status
              )
              AND (v_created_by IS NULL OR COALESCE(qb.created_by, qb.teacher_id) = v_created_by)
              AND (v_chapter_txt IS NULL OR LOWER(COALESCE(qb.chapter, '') || ' ' || COALESCE(qb.topic, '')) LIKE '%' || v_chapter_txt || '%')
              AND (v_tag IS NULL OR LOWER(COALESCE(qb.tags::TEXT, '')) LIKE '%' || v_tag || '%')
              AND (v_date_from IS NULL OR qb.created_at >= v_date_from)
              AND (v_date_to IS NULL OR qb.created_at <= v_date_to)
              AND (
                  v_used_filter = '' OR v_used_filter = 'all'
                  OR (v_used_filter = 'used' AND GREATEST(COALESCE(qb.usage_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.question_bank_id = qb.id)) > 0)
                  OR (v_used_filter = 'unused' AND GREATEST(COALESCE(qb.usage_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.question_bank_id = qb.id)) = 0)
              )
              AND (
                  v_search IS NULL OR LOWER(
                      COALESCE(qb.title, '') || ' ' || qb.question_text || ' ' || COALESCE(qb.chapter, '') || ' ' ||
                      COALESCE(qb.topic, '') || ' ' || COALESCE(qb.tags::TEXT, '') || ' ' || COALESCE(sub.name, '')
                  ) LIKE '%' || v_search || '%'
              )
        )
        SELECT
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg(to_jsonb(p_row) - '_rn' ORDER BY p_row._rn)
                FROM (
                    SELECT
                        f.id, f.question_code, COALESCE(f.title, '') AS title, f.question_text,
                        LOWER(COALESCE(f.question_type, 'mcq')) AS question_type,
                        COALESCE(f.options, '[]'::jsonb) AS options,
                        f.correct_answer,
                        LOWER(COALESCE(f.difficulty, 'medium')) AS difficulty,
                        COALESCE(f.marks, 1) AS marks,
                        COALESCE(f.negative_marks, 0) AS negative_marks,
                        COALESCE(f.partial_marks, 0) AS partial_marks,
                        COALESCE(f.evaluation_method, 'auto') AS evaluation_method,
                        f.numeric_tolerance, f.numeric_unit, f.decimal_precision, f.case_sensitive,
                        f.subject_id, f.subject_name, f.course_id, f.course_title,
                        f.chapter_id, f.module_title, f.topic_id,
                        COALESCE(f.chapter, '') AS chapter,
                        COALESCE(f.topic, '') AS topic,
                        COALESCE(f.category_code, '') AS category_code,
                        COALESCE(f.academic_session, '2026-27') AS academic_session,
                        COALESCE(f.language_code, 'EN') AS language_code,
                        COALESCE(f.learning_outcome, '') AS learning_outcome,
                        COALESCE(f.visibility, 'shared') AS visibility,
                        COALESCE(f.explanation, '') AS explanation,
                        COALESCE(f.model_answer, '') AS model_answer,
                        COALESCE(f.rubric, '{}'::jsonb) AS rubric,
                        COALESCE(f.tags, '[]'::jsonb) AS tags,
                        COALESCE(f.attachments, '[]'::jsonb) AS attachments,
                        COALESCE(f.child_questions, '[]'::jsonb) AS child_questions,
                        CASE
                            WHEN LOWER(COALESCE(f.status, 'approved')) IN ('approved', 'active', 'published') THEN 'approved'
                            ELSE LOWER(COALESCE(f.status, 'draft'))
                        END AS status,
                        f.version_number,
                        f.live_usage_count AS usage_count,
                        f.author_name AS created_by_name,
                        f.created_at,
                        f.updated_at,
                        ROW_NUMBER() OVER (ORDER BY
                            CASE WHEN v_sb = 'question_code' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.question_code, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'question_code' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.question_code, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb IN ('title', 'question_text') AND v_sd = 'ASC' THEN LOWER(COALESCE(NULLIF(f.title, ''), f.question_text, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb IN ('title', 'question_text') AND v_sd = 'DESC' THEN LOWER(COALESCE(NULLIF(f.title, ''), f.question_text, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'question_type' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.question_type, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'question_type' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.question_type, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'subject_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.subject_name, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'subject_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.subject_name, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'difficulty' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.difficulty, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'difficulty' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.difficulty, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'marks' AND v_sd = 'ASC' THEN COALESCE(f.marks, 1) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'marks' AND v_sd = 'DESC' THEN COALESCE(f.marks, 1) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'usage_count' AND v_sd = 'ASC' THEN f.live_usage_count END ASC NULLS LAST,
                            CASE WHEN v_sb = 'usage_count' AND v_sd = 'DESC' THEN f.live_usage_count END DESC NULLS LAST,
                            CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.status, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.status, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'created_at' AND v_sd = 'ASC' THEN f.created_at END ASC NULLS LAST,
                            CASE WHEN v_sb = 'created_at' AND v_sd = 'DESC' THEN f.created_at END DESC NULLS LAST,
                            CASE WHEN v_sb IS NULL AND v_sort = 'most_used' THEN f.live_usage_count END DESC,
                            CASE WHEN v_sb IS NULL AND v_sort = 'marks_desc' THEN COALESCE(f.marks, 1) END DESC,
                            CASE WHEN v_sb IS NULL AND v_sort = 'difficulty' THEN f.difficulty END ASC,
                            f.created_at DESC NULLS LAST, f.id ASC
                        ) AS _rn
                    FROM filtered f
                    ORDER BY _rn
                    LIMIT v_page_size OFFSET v_offset
                ) p_row
            ), '[]'::jsonb)
        INTO v_total, v_items;

        RETURN jsonb_build_object('kpis', v_kpis, 'items', v_items, 'total', v_total, 'page', v_page, 'page_size', v_page_size);

    ELSIF v_act = 'save_question' THEN
        IF LENGTH(TRIM(COALESCE(p_payload->>'question_text', ''))) < 3 THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Question text is required';
        END IF;

        IF jsonb_typeof(p_payload->'tags') = 'array' THEN
            v_tags_json := p_payload->'tags';
        ELSE
            v_tags_json := '[]'::jsonb;
        END IF;

        IF v_qid IS NULL THEN
            INSERT INTO public.question_bank (
                school_id, teacher_id, created_by, subject_id, course_id, chapter_id, topic_id,
                academic_session, class_name, chapter, topic, question_code, title, question_text,
                question_type, options, correct_answer, difficulty, marks, negative_marks, partial_marks,
                evaluation_method, numeric_tolerance, numeric_unit, decimal_precision, case_sensitive,
                language_code, category_code, learning_outcome, visibility, explanation, model_answer,
                rubric, tags, attachments, child_questions, status
            )
            VALUES (
                p_school_id, p_actor_id, p_actor_id, v_subject_id, v_course_id, v_chapter_id, v_topic_id,
                COALESCE(v_session, '2026-27'), NULLIF(TRIM(p_payload->>'class_name'), ''),
                NULLIF(TRIM(p_payload->>'chapter'), ''), NULLIF(TRIM(p_payload->>'topic'), ''),
                COALESCE(NULLIF(TRIM(p_payload->>'question_code'), ''), 'QB-' || UPPER(LEFT(gen_random_uuid()::TEXT, 6))),
                NULLIF(TRIM(p_payload->>'title'), ''),
                TRIM(p_payload->>'question_text'),
                COALESCE(NULLIF(LOWER(TRIM(p_payload->>'question_type')), ''), 'mcq'),
                COALESCE(p_payload->'options', '[]'::jsonb),
                p_payload->>'correct_answer',
                COALESCE(NULLIF(LOWER(TRIM(p_payload->>'difficulty')), ''), 'medium'),
                GREATEST(1, COALESCE((p_payload->>'marks')::INT, 1)),
                COALESCE((p_payload->>'negative_marks')::NUMERIC, 0.0),
                COALESCE((p_payload->>'partial_marks')::NUMERIC, 0.0),
                COALESCE(NULLIF(LOWER(p_payload->>'evaluation_method'), ''), 'auto'),
                NULLIF(p_payload->>'numeric_tolerance', '')::NUMERIC,
                NULLIF(TRIM(p_payload->>'numeric_unit'), ''),
                NULLIF(p_payload->>'decimal_precision', '')::INT,
                COALESCE((p_payload->>'case_sensitive')::BOOLEAN, FALSE),
                COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), 'EN'),
                NULLIF(LOWER(TRIM(p_payload->>'category_code')), ''),
                NULLIF(TRIM(p_payload->>'learning_outcome'), ''),
                COALESCE(NULLIF(LOWER(p_payload->>'visibility'), ''), 'shared'),
                NULLIF(TRIM(p_payload->>'explanation'), ''),
                NULLIF(TRIM(p_payload->>'model_answer'), ''),
                COALESCE(p_payload->'rubric', '{}'::jsonb),
                v_tags_json,
                COALESCE(p_payload->'attachments', '[]'::jsonb),
                COALESCE(p_payload->'child_questions', '[]'::jsonb),
                COALESCE(v_status, 'approved')
            )
            RETURNING id INTO v_new_id;

            INSERT INTO public.question_bank_history (question_id, school_id, action, comments, performed_by)
            VALUES (v_new_id, p_school_id, 'created', 'Created from LMS Studio Question Bank', p_actor_id);

            RETURN jsonb_build_object('success', TRUE, 'question_id', v_new_id, 'version_number', 1);
        ELSE
            SELECT * INTO v_src FROM public.question_bank WHERE id = v_qid AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
            IF v_src.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Question not found'; END IF;

            -- Protect historical examination attempts by snapshotting previous version cleanly!
            SELECT EXISTS(
                SELECT 1 FROM public.exam_questions eq
                JOIN public.exam_submissions es ON es.exam_id = eq.exam_id
                WHERE eq.question_bank_id = v_qid
            ) INTO v_has_attempts;

            v_ver := COALESCE(v_src.version_number, 1) + 1;
            INSERT INTO public.question_bank_versions (question_id, school_id, version_number, snapshot, changed_by, change_summary)
            VALUES (
                v_qid, p_school_id, COALESCE(v_src.version_number, 1),
                to_jsonb(v_src), p_actor_id,
                CASE WHEN v_has_attempts THEN 'Preserved historical attempt snapshot before edit' ELSE 'Edited in LMS Question Bank' END
            );

            UPDATE public.question_bank
            SET subject_id = CASE WHEN p_payload ? 'subject_id' THEN v_subject_id ELSE subject_id END,
                course_id = CASE WHEN p_payload ? 'course_id' THEN v_course_id ELSE course_id END,
                chapter_id = CASE WHEN p_payload ? 'chapter_id' THEN v_chapter_id ELSE chapter_id END,
                topic_id = CASE WHEN p_payload ? 'topic_id' THEN v_topic_id ELSE topic_id END,
                academic_session = COALESCE(v_session, academic_session),
                chapter = CASE WHEN p_payload ? 'chapter' THEN NULLIF(TRIM(p_payload->>'chapter'), '') ELSE chapter END,
                topic = CASE WHEN p_payload ? 'topic' THEN NULLIF(TRIM(p_payload->>'topic'), '') ELSE topic END,
                title = CASE WHEN p_payload ? 'title' THEN NULLIF(TRIM(p_payload->>'title'), '') ELSE title END,
                question_text = TRIM(p_payload->>'question_text'),
                question_type = COALESCE(v_qtype, question_type),
                options = COALESCE(p_payload->'options', options),
                correct_answer = CASE WHEN p_payload ? 'correct_answer' THEN p_payload->>'correct_answer' ELSE correct_answer END,
                difficulty = COALESCE(v_diff, difficulty),
                marks = GREATEST(1, COALESCE((p_payload->>'marks')::INT, marks)),
                negative_marks = COALESCE((p_payload->>'negative_marks')::NUMERIC, negative_marks),
                partial_marks = COALESCE((p_payload->>'partial_marks')::NUMERIC, partial_marks),
                evaluation_method = COALESCE(NULLIF(LOWER(p_payload->>'evaluation_method'), ''), evaluation_method),
                numeric_tolerance = CASE WHEN p_payload ? 'numeric_tolerance' THEN NULLIF(p_payload->>'numeric_tolerance', '')::NUMERIC ELSE numeric_tolerance END,
                numeric_unit = CASE WHEN p_payload ? 'numeric_unit' THEN NULLIF(TRIM(p_payload->>'numeric_unit'), '') ELSE numeric_unit END,
                decimal_precision = CASE WHEN p_payload ? 'decimal_precision' THEN NULLIF(p_payload->>'decimal_precision', '')::INT ELSE decimal_precision END,
                case_sensitive = COALESCE((p_payload->>'case_sensitive')::BOOLEAN, case_sensitive),
                language_code = COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), language_code),
                category_code = CASE WHEN p_payload ? 'category_code' THEN v_cat ELSE category_code END,
                learning_outcome = CASE WHEN p_payload ? 'learning_outcome' THEN NULLIF(TRIM(p_payload->>'learning_outcome'), '') ELSE learning_outcome END,
                visibility = COALESCE(NULLIF(LOWER(p_payload->>'visibility'), ''), visibility),
                explanation = CASE WHEN p_payload ? 'explanation' THEN NULLIF(TRIM(p_payload->>'explanation'), '') ELSE explanation END,
                model_answer = CASE WHEN p_payload ? 'model_answer' THEN NULLIF(TRIM(p_payload->>'model_answer'), '') ELSE model_answer END,
                rubric = COALESCE(p_payload->'rubric', rubric),
                tags = COALESCE(p_payload->'tags', tags),
                attachments = COALESCE(p_payload->'attachments', attachments),
                child_questions = COALESCE(p_payload->'child_questions', child_questions),
                status = COALESCE(v_status, status),
                version_number = v_ver,
                updated_by = p_actor_id,
                updated_at = NOW()
            WHERE id = v_qid AND school_id = p_school_id;

            INSERT INTO public.question_bank_history (question_id, school_id, action, comments, performed_by)
            VALUES (v_qid, p_school_id, 'updated', 'Updated to v' || v_ver, p_actor_id);

            RETURN jsonb_build_object('success', TRUE, 'question_id', v_qid, 'version_number', v_ver, 'preserved_historical_attempts', v_has_attempts);
        END IF;

    ELSIF v_act = 'duplicate' THEN
        SELECT * INTO v_src FROM public.question_bank WHERE id = v_qid AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_src.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Question not found'; END IF;
        INSERT INTO public.question_bank (
            school_id, teacher_id, created_by, subject_id, course_id, chapter_id, topic_id,
            academic_session, class_name, chapter, topic, question_code, title, question_text,
            question_type, options, correct_answer, difficulty, marks, negative_marks, partial_marks,
            evaluation_method, numeric_tolerance, numeric_unit, decimal_precision, case_sensitive,
            language_code, category_code, learning_outcome, visibility, explanation, model_answer,
            rubric, tags, attachments, child_questions, status
        )
        VALUES (
            p_school_id, p_actor_id, p_actor_id, v_src.subject_id, v_src.course_id, v_src.chapter_id, v_src.topic_id,
            v_src.academic_session, v_src.class_name, v_src.chapter, v_src.topic,
            'QB-' || UPPER(LEFT(gen_random_uuid()::TEXT, 6)),
            COALESCE(v_src.title || ' (Copy)', NULL),
            v_src.question_text || ' (Copy)',
            v_src.question_type, v_src.options, v_src.correct_answer, v_src.difficulty, v_src.marks, v_src.negative_marks, v_src.partial_marks,
            v_src.evaluation_method, v_src.numeric_tolerance, v_src.numeric_unit, v_src.decimal_precision, v_src.case_sensitive,
            v_src.language_code, v_src.category_code, v_src.learning_outcome, v_src.visibility, v_src.explanation, v_src.model_answer,
            v_src.rubric, v_src.tags, v_src.attachments, v_src.child_questions, 'draft'
        )
        RETURNING id INTO v_new_id;
        RETURN jsonb_build_object('success', TRUE, 'question_id', v_new_id);

    ELSIF v_act = 'change_status' THEN
        UPDATE public.question_bank
        SET status = COALESCE(v_status, 'approved'),
            approved_by = CASE WHEN v_status = 'approved' THEN p_actor_id ELSE approved_by END,
            approved_at = CASE WHEN v_status = 'approved' THEN NOW() ELSE approved_at END,
            updated_by = p_actor_id, updated_at = NOW()
        WHERE id = v_qid AND school_id = p_school_id AND deleted_at IS NULL;
        INSERT INTO public.question_bank_history (question_id, school_id, action, comments, performed_by)
        VALUES (v_qid, p_school_id, 'status_change', 'Changed status to ' || COALESCE(v_status, 'approved'), p_actor_id);
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'delete' THEN
        SELECT COUNT(*)::INT INTO v_use_cnt FROM public.exam_questions eq WHERE eq.question_bank_id = v_qid;
        IF v_use_cnt > 0 THEN
            RAISE EXCEPTION 'PRECONDITION_FAILED: Question is used in % paper/quiz(zes). Archive it instead to protect historical assessments.', v_use_cnt;
        END IF;
        UPDATE public.question_bank SET deleted_at = NOW(), is_active = FALSE, updated_by = p_actor_id WHERE id = v_qid AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'usage_history' THEN
        SELECT COALESCE(jsonb_agg(row_obj ORDER BY row_obj->>'used_at' DESC), '[]'::jsonb)
        INTO v_items
        FROM (
            SELECT jsonb_build_object(
                'exam_id', e.id,
                'title', e.title,
                'assessment_type', LOWER(COALESCE(e.exam_type, 'paper')),
                'course_title', COALESCE(c.title, '-'),
                'subject_name', COALESCE(sub.name, e.subject_name, 'General'),
                'used_at', COALESCE(eq.created_at, e.created_at),
                'status', COALESCE(e.paper_status, e.status, 'Draft'),
                'attempt_count', (SELECT COUNT(*)::INT FROM public.exam_submissions es WHERE es.exam_id = e.id)
            ) AS row_obj
            FROM public.exam_questions eq
            JOIN public.exams e ON e.id = eq.exam_id
            LEFT JOIN public.courses c ON c.id = e.course_id
            LEFT JOIN public.subjects sub ON sub.id = e.subject_id
            WHERE eq.question_bank_id = v_qid AND e.school_id = p_school_id
        ) u;
        RETURN jsonb_build_object('usages', v_items);

    ELSIF v_act = 'version_history' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', v.id,
            'version_number', v.version_number,
            'change_summary', COALESCE(v.change_summary, ''),
            'changed_by', COALESCE(pr.full_name, 'Faculty'),
            'created_at', v.created_at,
            'question_text', COALESCE(v.snapshot->>'question_text', '')
        ) ORDER BY v.version_number DESC), '[]'::jsonb)
        INTO v_items
        FROM public.question_bank_versions v
        LEFT JOIN public.profiles pr ON pr.id = v.changed_by
        WHERE v.question_id = v_qid AND v.school_id = p_school_id;
        RETURN jsonb_build_object('versions', v_items);

    ELSIF v_act = 'bulk_action' THEN
        FOR v_qid_text IN SELECT jsonb_array_elements_text(COALESCE(p_payload->'question_ids', '[]'::jsonb)) LOOP
            IF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'publish' THEN
                UPDATE public.question_bank SET status = 'approved', approved_by = p_actor_id, approved_at = NOW(), updated_at = NOW() WHERE id = v_qid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'review' THEN
                UPDATE public.question_bank SET status = 'under_review', updated_at = NOW() WHERE id = v_qid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'archive' THEN
                UPDATE public.question_bank SET status = 'archived', updated_at = NOW() WHERE id = v_qid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'restore' THEN
                UPDATE public.question_bank SET status = 'draft', updated_at = NOW() WHERE id = v_qid_text::UUID AND school_id = p_school_id;
            ELSIF LOWER(COALESCE(p_payload->>'bulk_op', '')) = 'difficulty' AND v_diff IS NOT NULL THEN
                UPDATE public.question_bank SET difficulty = v_diff, updated_at = NOW() WHERE id = v_qid_text::UUID AND school_id = p_school_id;
            END IF;
        END LOOP;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported question bank op %', v_act;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.fn_lms_studio_paper_builder_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
    v_act TEXT := LOWER(COALESCE(p_action, 'overview'));
    v_exam_id UUID := NULLIF(p_payload->>'exam_id', '')::UUID;
    v_tpl_id UUID := NULLIF(p_payload->>'template_id', '')::UUID;
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_chapter_id UUID := NULLIF(p_payload->>'chapter_id', '')::UUID;
    v_topic_id UUID := NULLIF(p_payload->>'topic_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_created_by UUID := NULLIF(p_payload->>'created_by', '')::UUID;
    v_tab TEXT := LOWER(COALESCE(p_payload->>'tab', 'all'));
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_assess_type TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'assessment_type', ''))), '');
    v_diff TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'difficulty', ''))), '');
    v_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_sort TEXT := LOWER(COALESCE(p_payload->>'sort', 'recently_updated'));
    v_sb TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'sort_by', ''))), '');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_payload->>'sort_dir', p_payload->>'sort_order', 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 15)));
    v_offset INT := (v_page - 1) * v_page_size;
    v_kpis JSONB;
    v_items JSONB := '[]'::jsonb;
    v_total INT := 0;
    v_exam_row RECORD;
    v_sec RECORD;
    v_sec_json JSONB;
    v_q_json JSONB;
    v_sec_id UUID;
    v_qb RECORD;
    v_q_idx INT := 1;
    v_sec_idx INT := 1;
    v_calc_marks NUMERIC := 0;
    v_ver INT := 1;
    v_new_id UUID;
    v_sub_cnt INT := 0;
    v_arr_ids UUID[];
    v_arr_st UUID[];
    v_exclude_ids UUID[];
    v_pick_cnt INT;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'overview' THEN
        SELECT jsonb_build_object(
            'total_papers', COUNT(*) FILTER (WHERE NOT COALESCE(e.is_archived, FALSE)),
            'total_quizzes', COUNT(*) FILTER (WHERE NOT COALESCE(e.is_archived, FALSE) AND LOWER(COALESCE(e.exam_type, '')) IN ('quiz', 'online_quiz', 'lms_quiz')),
            'question_papers', COUNT(*) FILTER (WHERE NOT COALESCE(e.is_archived, FALSE) AND LOWER(COALESCE(e.exam_type, '')) NOT IN ('quiz', 'online_quiz', 'lms_quiz')),
            'published', COUNT(*) FILTER (WHERE NOT COALESCE(e.is_archived, FALSE) AND (COALESCE(e.is_published, FALSE) OR LOWER(COALESCE(e.paper_status, e.status, '')) = 'published')),
            'drafts', COUNT(*) FILTER (WHERE NOT COALESCE(e.is_archived, FALSE) AND NOT COALESCE(e.is_published, FALSE) AND LOWER(COALESCE(e.paper_status, e.status, 'draft')) IN ('draft', 'in review', 'in_review')),
            'scheduled', COUNT(*) FILTER (WHERE NOT COALESCE(e.is_archived, FALSE) AND LOWER(COALESCE(e.schedule_status, e.status, '')) = 'scheduled'),
            'archived', COUNT(*) FILTER (WHERE COALESCE(e.is_archived, FALSE) OR LOWER(COALESCE(e.paper_status, e.status, '')) = 'archived'),
            'total_attempts', COALESCE((SELECT COUNT(*)::INT FROM public.exam_submissions es JOIN public.exams ex ON ex.id = es.exam_id WHERE ex.school_id = p_school_id AND ex.deleted_at IS NULL), 0)
        )
        INTO v_kpis
        FROM public.exams e
        WHERE e.school_id = p_school_id AND e.deleted_at IS NULL;

        WITH filtered AS (
            SELECT
                e.*,
                COALESCE(sub.name, e.subject_name, 'General') AS resolved_subject_name,
                COALESCE(c.title, '') AS course_title,
                COALESCE(ch.title, '') AS module_title,
                COALESCE(pr.full_name, 'Faculty') AS creator_name,
                GREATEST(COALESCE(e.total_questions_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.exam_id = e.id)) AS live_q_count,
                (SELECT COUNT(*)::INT FROM public.exam_submissions es WHERE es.exam_id = e.id) AS attempt_count
            FROM public.exams e
            LEFT JOIN public.subjects sub ON sub.id = e.subject_id
            LEFT JOIN public.courses c ON c.id = e.course_id
            LEFT JOIN public.course_chapters ch ON ch.id = e.chapter_id
            LEFT JOIN public.profiles pr ON pr.id = COALESCE(e.created_by, e.teacher_id)
            WHERE e.school_id = p_school_id AND e.deleted_at IS NULL
              AND (
                  (v_tab = 'archived' AND (COALESCE(e.is_archived, FALSE) OR LOWER(COALESCE(e.paper_status, e.status, '')) = 'archived'))
                  OR (v_tab <> 'archived' AND NOT COALESCE(e.is_archived, FALSE) AND LOWER(COALESCE(e.paper_status, e.status, '')) <> 'archived')
              )
              AND (
                  v_tab IN ('all', 'archived')
                  OR (v_tab = 'quizzes' AND LOWER(COALESCE(e.exam_type, '')) IN ('quiz', 'online_quiz', 'lms_quiz'))
                  OR (v_tab = 'papers' AND LOWER(COALESCE(e.exam_type, '')) NOT IN ('quiz', 'online_quiz', 'lms_quiz'))
                  OR (v_tab = 'drafts' AND NOT COALESCE(e.is_published, FALSE) AND LOWER(COALESCE(e.paper_status, e.status, 'draft')) = 'draft')
                  OR (v_tab = 'published' AND (COALESCE(e.is_published, FALSE) OR LOWER(COALESCE(e.paper_status, e.status, '')) = 'published'))
                  OR (v_tab = 'scheduled' AND LOWER(COALESCE(e.schedule_status, e.status, '')) = 'scheduled')
              )
              AND (v_session IS NULL OR COALESCE(e.academic_session, '2026-27') = v_session)
              AND (v_course_id IS NULL OR e.course_id = v_course_id)
              AND (v_chapter_id IS NULL OR e.chapter_id = v_chapter_id)
              AND (v_subject_id IS NULL OR e.subject_id = v_subject_id)
              AND (v_assess_type IS NULL OR LOWER(COALESCE(e.exam_type, '')) = v_assess_type OR LOWER(COALESCE(e.paper_type, '')) = v_assess_type)
              AND (v_diff IS NULL OR LOWER(COALESCE(e.difficulty_level, 'medium')) = v_diff)
              AND (v_status IS NULL OR LOWER(COALESCE(e.paper_status, e.status, 'draft')) = v_status)
              AND (v_created_by IS NULL OR COALESCE(e.created_by, e.teacher_id) = v_created_by)
              AND (
                  v_search IS NULL OR LOWER(
                      e.title || ' ' || COALESCE(e.description, '') || ' ' || COALESCE(sub.name, e.subject_name, '') || ' ' || COALESCE(c.title, '')
                  ) LIKE '%' || v_search || '%'
              )
        )
        SELECT
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg(to_jsonb(p_row) - '_rn' ORDER BY p_row._rn)
                FROM (
                    SELECT
                        f.id, f.title, COALESCE(f.description, '') AS description,
                        LOWER(COALESCE(f.exam_type, 'paper')) AS exam_type,
                        CASE WHEN LOWER(COALESCE(f.exam_type, '')) IN ('quiz', 'online_quiz', 'lms_quiz') THEN 'Quiz' ELSE 'Paper' END AS kind_label,
                        COALESCE(f.paper_type, 'Unit Test') AS paper_type,
                        COALESCE(f.exam_category, 'Assessment') AS exam_category,
                        f.course_id, f.course_title, f.chapter_id, f.module_title, f.topic_id,
                        f.subject_id, f.resolved_subject_name AS subject_name,
                        COALESCE(f.academic_session, '2026-27') AS academic_session,
                        COALESCE(f.difficulty_level, 'medium') AS difficulty_level,
                        COALESCE(f.duration_minutes, 60) AS duration_minutes,
                        COALESCE(f.total_marks, 100) AS total_marks,
                        COALESCE(f.passing_marks, 40) AS passing_marks,
                        f.live_q_count AS question_count,
                        COALESCE(f.total_sections, 0) AS section_count,
                        f.creator_name AS created_by_name,
                        COALESCE(f.paper_status, INITCAP(COALESCE(f.status, 'draft'))) AS status_label,
                        LOWER(COALESCE(f.status, 'draft')) AS status,
                        COALESCE(f.is_published, FALSE) AS is_published,
                        COALESCE(f.is_archived, FALSE) AS is_archived,
                        f.start_time, f.end_time, f.exam_date,
                        f.attempt_count,
                        COALESCE(f.xp_reward, 0) AS xp_reward,
                        COALESCE(f.updated_at, f.created_at) AS updated_at,
                        f.created_at,
                        ROW_NUMBER() OVER (ORDER BY
                            CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.title, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.title, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'exam_type' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.exam_type, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'exam_type' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.exam_type, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'subject_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.resolved_subject_name, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'subject_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.resolved_subject_name, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'course_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.course_title, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'course_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.course_title, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'total_marks' AND v_sd = 'ASC' THEN COALESCE(f.total_marks, 0) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'total_marks' AND v_sd = 'DESC' THEN COALESCE(f.total_marks, 0) END DESC NULLS LAST,
                            CASE WHEN v_sb IN ('live_q_count', 'question_count') AND v_sd = 'ASC' THEN f.live_q_count END ASC NULLS LAST,
                            CASE WHEN v_sb IN ('live_q_count', 'question_count') AND v_sd = 'DESC' THEN f.live_q_count END DESC NULLS LAST,
                            CASE WHEN v_sb = 'attempt_count' AND v_sd = 'ASC' THEN f.attempt_count END ASC NULLS LAST,
                            CASE WHEN v_sb = 'attempt_count' AND v_sd = 'DESC' THEN f.attempt_count END DESC NULLS LAST,
                            CASE WHEN v_sb = 'difficulty_level' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.difficulty_level, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'difficulty_level' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.difficulty_level, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(f.paper_status, f.status, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(f.paper_status, f.status, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'updated_at' AND v_sd = 'ASC' THEN COALESCE(f.updated_at, f.created_at) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'updated_at' AND v_sd = 'DESC' THEN COALESCE(f.updated_at, f.created_at) END DESC NULLS LAST,
                            CASE WHEN v_sb IS NULL AND v_sort = 'most_attempts' THEN f.attempt_count END DESC,
                            CASE WHEN v_sb IS NULL AND v_sort = 'total_marks' THEN COALESCE(f.total_marks, 0) END DESC,
                            COALESCE(f.updated_at, f.created_at) DESC NULLS LAST, f.id ASC
                        ) AS _rn
                    FROM filtered f
                    ORDER BY _rn
                    LIMIT v_page_size OFFSET v_offset
                ) p_row
            ), '[]'::jsonb)
        INTO v_total, v_items;

        RETURN jsonb_build_object('kpis', v_kpis, 'items', v_items, 'total', v_total, 'page', v_page, 'page_size', v_page_size);

    ELSIF v_act = 'get_detail' THEN
        SELECT * INTO v_exam_row FROM public.exams WHERE id = v_exam_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_exam_row.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Paper/Quiz not found'; END IF;

        RETURN jsonb_build_object(
            'exam', to_jsonb(v_exam_row),
            'sections', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', s.id,
                    'name', s.name,
                    'section_code', s.section_code,
                    'instructions', COALESCE(s.instructions, ''),
                    'sequence_number', s.sequence_number,
                    'marks_per_question', s.marks_per_question,
                    'max_marks', s.max_marks,
                    'is_optional', s.is_optional,
                    'min_attempt', s.min_attempt,
                    'max_attempt', s.max_attempt
                ) ORDER BY s.sequence_number)
                FROM public.exam_sections s WHERE s.exam_id = v_exam_id
            ), '[]'::jsonb),
            'questions', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', eq.id,
                    'question_bank_id', eq.question_bank_id,
                    'section_id', eq.section_id,
                    'section_name', eq.section_name,
                    'question_text', eq.question_text,
                    'question_type', LOWER(COALESCE(eq.question_type, 'mcq')),
                    'options', COALESCE(eq.options, '[]'::jsonb),
                    'correct_answer', eq.correct_answer,
                    'marks', COALESCE(eq.marks, 1),
                    'negative_marks', COALESCE(eq.negative_marks, 0),
                    'order_number', eq.order_number,
                    'difficulty', COALESCE(eq.difficulty, 'Medium'),
                    'chapter', COALESCE(eq.chapter, ''),
                    'topic', COALESCE(eq.topic, ''),
                    'explanation', COALESCE(eq.explanation, ''),
                    'model_answer', COALESCE(eq.model_answer, ''),
                    'is_mandatory', COALESCE(eq.is_mandatory, TRUE)
                ) ORDER BY eq.order_number)
                FROM public.exam_questions eq WHERE eq.exam_id = v_exam_id
            ), '[]'::jsonb),
            'versions', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', pv.id, 'version_number', pv.version_number,
                    'paper_title', pv.paper_title, 'notes', COALESCE(pv.notes, ''), 'created_at', pv.created_at
                ) ORDER BY pv.version_number DESC)
                FROM public.exam_paper_versions pv WHERE pv.exam_id = v_exam_id
            ), '[]'::jsonb)
        );

    ELSIF v_act = 'auto_pick_questions' THEN
        v_pick_cnt := GREATEST(1, LEAST(50, COALESCE((p_payload->>'count')::INT, 5)));
        IF jsonb_typeof(p_payload->'exclude_ids') = 'array' THEN
            SELECT COALESCE(array_agg(x::UUID), '{}'::uuid[]) INTO v_exclude_ids FROM jsonb_array_elements_text(p_payload->'exclude_ids') x;
        ELSE
            v_exclude_ids := '{}'::uuid[];
        END IF;

        SELECT COALESCE(jsonb_agg(to_jsonb(r_q)), '[]'::jsonb) INTO v_items
        FROM (
            SELECT
                qb.id AS question_bank_id, qb.question_text, LOWER(COALESCE(qb.question_type, 'mcq')) AS question_type,
                COALESCE(qb.options, '[]'::jsonb) AS options, qb.correct_answer,
                COALESCE(qb.marks, 1) AS marks, COALESCE(qb.negative_marks, 0) AS negative_marks,
                COALESCE(qb.difficulty, 'Medium') AS difficulty, COALESCE(qb.chapter, '') AS chapter,
                COALESCE(qb.topic, '') AS topic, COALESCE(qb.explanation, '') AS explanation
            FROM public.question_bank qb
            WHERE qb.school_id = p_school_id AND qb.deleted_at IS NULL
              AND LOWER(COALESCE(qb.status, 'approved')) IN ('approved', 'active', 'published')
              AND NOT (qb.id = ANY(v_exclude_ids))
              AND (v_subject_id IS NULL OR qb.subject_id = v_subject_id)
              AND (v_course_id IS NULL OR qb.course_id = v_course_id)
              AND (v_diff IS NULL OR LOWER(COALESCE(qb.difficulty, '')) = v_diff)
              AND (v_qtype IS NULL OR LOWER(COALESCE(qb.question_type, '')) = v_qtype)
            ORDER BY RANDOM()
            LIMIT v_pick_cnt
        ) r_q;
        RETURN jsonb_build_object('questions', v_items);

    ELSIF v_act = 'save_full_assessment' THEN
        IF LENGTH(TRIM(COALESCE(p_payload->>'title', ''))) < 2 THEN
            RAISE EXCEPTION 'VALIDATION_ERROR: Assessment title is required';
        END IF;

        IF jsonb_typeof(p_payload->'target_section_ids') = 'array' THEN
            SELECT COALESCE(array_agg(x::UUID), '{}'::uuid[]) INTO v_arr_ids FROM jsonb_array_elements_text(p_payload->'target_section_ids') x WHERE x <> '';
        ELSE v_arr_ids := '{}'::uuid[];
        END IF;
        IF jsonb_typeof(p_payload->'target_student_ids') = 'array' THEN
            SELECT COALESCE(array_agg(x::UUID), '{}'::uuid[]) INTO v_arr_st FROM jsonb_array_elements_text(p_payload->'target_student_ids') x WHERE x <> '';
        ELSE v_arr_st := '{}'::uuid[];
        END IF;

        IF v_exam_id IS NULL THEN
            v_exam_id := gen_random_uuid();
            INSERT INTO public.exams (
                id, school_id, subject_id, subject_name, teacher_id, created_by, course_id, chapter_id, topic_id,
                title, description, academic_session, exam_type, exam_mode, exam_category, paper_type,
                paper_status, status, schedule_status, instructions, difficulty_level, language_code,
                duration_minutes, total_marks, passing_marks, max_attempts, negative_marking,
                shuffle_questions, shuffle_options, auto_submit_on_timer, allow_back_navigation,
                show_timer, save_answers_auto, show_correct_answers, show_explanations,
                result_visibility, late_access_allowed, timezone_name, start_time, end_time,
                target_classes, target_section_ids, target_student_ids, xp_reward, blueprint_rules,
                is_published, counts_toward_result
            )
            VALUES (
                v_exam_id, p_school_id, v_subject_id, NULLIF(TRIM(p_payload->>'subject_name'), ''),
                p_actor_id, p_actor_id, v_course_id, v_chapter_id, v_topic_id,
                TRIM(p_payload->>'title'),
                COALESCE(p_payload->>'description', ''),
                COALESCE(v_session, '2026-27'),
                COALESCE(NULLIF(LOWER(TRIM(p_payload->>'exam_type')), ''), 'quiz'),
                COALESCE(NULLIF(LOWER(TRIM(p_payload->>'exam_mode')), ''), 'online'),
                COALESCE(NULLIF(TRIM(p_payload->>'exam_category'), ''), 'LMS Assessment'),
                COALESCE(NULLIF(TRIM(p_payload->>'paper_type'), ''), 'Practice Quiz'),
                CASE WHEN COALESCE(p_payload->>'publish_mode', 'draft') = 'publish' THEN 'Published'
                     WHEN COALESCE(p_payload->>'publish_mode', 'draft') = 'schedule' THEN 'Scheduled'
                     ELSE 'Draft' END,
                CASE WHEN COALESCE(p_payload->>'publish_mode', 'draft') = 'publish' THEN 'ongoing'
                     WHEN COALESCE(p_payload->>'publish_mode', 'draft') = 'schedule' THEN 'scheduled'
                     ELSE 'draft' END,
                CASE WHEN COALESCE(p_payload->>'publish_mode', 'draft') = 'publish' THEN 'published'
                     WHEN COALESCE(p_payload->>'publish_mode', 'draft') = 'schedule' THEN 'scheduled'
                     ELSE 'draft' END,
                COALESCE(p_payload->>'instructions', ''),
                COALESCE(v_diff, 'medium'),
                COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), 'EN'),
                GREATEST(5, COALESCE((p_payload->>'duration_minutes')::INT, 30)),
                GREATEST(1, COALESCE((p_payload->>'total_marks')::INT, 20)),
                GREATEST(0, COALESCE((p_payload->>'passing_marks')::INT, 8)),
                GREATEST(1, COALESCE((p_payload->>'max_attempts')::INT, 1)),
                COALESCE((p_payload->>'negative_marking')::BOOLEAN, FALSE),
                COALESCE((p_payload->>'shuffle_questions')::BOOLEAN, FALSE),
                COALESCE((p_payload->>'shuffle_options')::BOOLEAN, FALSE),
                COALESCE((p_payload->>'auto_submit_on_timer')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'allow_back_navigation')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'show_timer')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'save_answers_auto')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'show_correct_answers')::BOOLEAN, TRUE),
                COALESCE((p_payload->>'show_explanations')::BOOLEAN, TRUE),
                COALESCE(NULLIF(p_payload->>'result_visibility', ''), 'after_submit'),
                COALESCE((p_payload->>'late_access_allowed')::BOOLEAN, FALSE),
                COALESCE(NULLIF(p_payload->>'timezone_name', ''), 'Asia/Kolkata'),
                NULLIF(p_payload->>'start_time', '')::TIMESTAMPTZ,
                NULLIF(p_payload->>'end_time', '')::TIMESTAMPTZ,
                COALESCE(p_payload->'target_classes', '[]'::jsonb),
                v_arr_ids, v_arr_st,
                COALESCE((p_payload->>'xp_reward')::INT, 100),
                COALESCE(p_payload->'blueprint_rules', '{}'::jsonb),
                COALESCE(p_payload->>'publish_mode', 'draft') = 'publish',
                COALESCE((p_payload->>'counts_toward_result')::BOOLEAN, FALSE)
            );
        ELSE
            UPDATE public.exams
            SET subject_id = CASE WHEN p_payload ? 'subject_id' THEN v_subject_id ELSE subject_id END,
                subject_name = COALESCE(NULLIF(TRIM(p_payload->>'subject_name'), ''), subject_name),
                course_id = CASE WHEN p_payload ? 'course_id' THEN v_course_id ELSE course_id END,
                chapter_id = CASE WHEN p_payload ? 'chapter_id' THEN v_chapter_id ELSE chapter_id END,
                topic_id = CASE WHEN p_payload ? 'topic_id' THEN v_topic_id ELSE topic_id END,
                title = TRIM(p_payload->>'title'),
                description = COALESCE(p_payload->>'description', description),
                academic_session = COALESCE(v_session, academic_session),
                exam_type = COALESCE(NULLIF(LOWER(TRIM(p_payload->>'exam_type')), ''), exam_type),
                paper_type = COALESCE(NULLIF(TRIM(p_payload->>'paper_type'), ''), paper_type),
                instructions = COALESCE(p_payload->>'instructions', instructions),
                difficulty_level = COALESCE(v_diff, difficulty_level),
                language_code = COALESCE(NULLIF(UPPER(p_payload->>'language_code'), ''), language_code),
                duration_minutes = GREATEST(5, COALESCE((p_payload->>'duration_minutes')::INT, duration_minutes)),
                passing_marks = GREATEST(0, COALESCE((p_payload->>'passing_marks')::INT, passing_marks)),
                max_attempts = GREATEST(1, COALESCE((p_payload->>'max_attempts')::INT, max_attempts)),
                negative_marking = COALESCE((p_payload->>'negative_marking')::BOOLEAN, negative_marking),
                shuffle_questions = COALESCE((p_payload->>'shuffle_questions')::BOOLEAN, shuffle_questions),
                shuffle_options = COALESCE((p_payload->>'shuffle_options')::BOOLEAN, shuffle_options),
                auto_submit_on_timer = COALESCE((p_payload->>'auto_submit_on_timer')::BOOLEAN, auto_submit_on_timer),
                allow_back_navigation = COALESCE((p_payload->>'allow_back_navigation')::BOOLEAN, allow_back_navigation),
                show_timer = COALESCE((p_payload->>'show_timer')::BOOLEAN, show_timer),
                save_answers_auto = COALESCE((p_payload->>'save_answers_auto')::BOOLEAN, save_answers_auto),
                show_correct_answers = COALESCE((p_payload->>'show_correct_answers')::BOOLEAN, show_correct_answers),
                show_explanations = COALESCE((p_payload->>'show_explanations')::BOOLEAN, show_explanations),
                result_visibility = COALESCE(NULLIF(p_payload->>'result_visibility', ''), result_visibility),
                late_access_allowed = COALESCE((p_payload->>'late_access_allowed')::BOOLEAN, late_access_allowed),
                start_time = CASE WHEN p_payload ? 'start_time' THEN NULLIF(p_payload->>'start_time', '')::TIMESTAMPTZ ELSE start_time END,
                end_time = CASE WHEN p_payload ? 'end_time' THEN NULLIF(p_payload->>'end_time', '')::TIMESTAMPTZ ELSE end_time END,
                target_classes = COALESCE(p_payload->'target_classes', target_classes),
                target_section_ids = CASE WHEN p_payload ? 'target_section_ids' THEN v_arr_ids ELSE target_section_ids END,
                target_student_ids = CASE WHEN p_payload ? 'target_student_ids' THEN v_arr_st ELSE target_student_ids END,
                xp_reward = COALESCE((p_payload->>'xp_reward')::INT, xp_reward),
                blueprint_rules = COALESCE(p_payload->'blueprint_rules', blueprint_rules),
                paper_status = CASE WHEN p_payload->>'publish_mode' = 'publish' THEN 'Published'
                                    WHEN p_payload->>'publish_mode' = 'schedule' THEN 'Scheduled'
                                    ELSE paper_status END,
                status = CASE WHEN p_payload->>'publish_mode' = 'publish' THEN 'ongoing'
                              WHEN p_payload->>'publish_mode' = 'schedule' THEN 'scheduled'
                              ELSE status END,
                is_published = CASE WHEN p_payload->>'publish_mode' = 'publish' THEN TRUE ELSE is_published END,
                updated_by = p_actor_id,
                updated_at = NOW()
            WHERE id = v_exam_id AND school_id = p_school_id AND deleted_at IS NULL;
        END IF;

        -- Sync Sections & Selected Question Bank Questions cleanly (zero duplicate QB records)
        IF jsonb_typeof(p_payload->'sections') = 'array' THEN
            SELECT COUNT(*)::INT INTO v_sub_cnt FROM public.exam_submissions WHERE exam_id = v_exam_id AND school_id = p_school_id;
            IF v_sub_cnt > 0 THEN
                RAISE EXCEPTION 'CONFLICT: Assessment already has % student submission(s). Duplicate it as a new version before changing questions.', v_sub_cnt;
            END IF;
            DELETE FROM public.exam_questions WHERE exam_id = v_exam_id AND school_id = p_school_id;
            DELETE FROM public.exam_sections WHERE exam_id = v_exam_id AND school_id = p_school_id;

            v_sec_idx := 1;
            v_q_idx := 1;
            v_calc_marks := 0;

            FOR v_sec_json IN SELECT jsonb_array_elements(p_payload->'sections') LOOP
                v_sec_id := gen_random_uuid();
                INSERT INTO public.exam_sections (
                    id, school_id, exam_id, name, section_code, instructions,
                    sequence_number, marks_per_question, is_optional
                )
                VALUES (
                    v_sec_id, p_school_id, v_exam_id,
                    COALESCE(NULLIF(TRIM(v_sec_json->>'name'), ''), 'Section ' || CHR(64 + v_sec_idx)),
                    COALESCE(NULLIF(TRIM(v_sec_json->>'section_code'), ''), CHR(64 + v_sec_idx)),
                    COALESCE(v_sec_json->>'instructions', ''),
                    v_sec_idx,
                    COALESCE((v_sec_json->>'marks_per_question')::NUMERIC, 1.0),
                    COALESCE((v_sec_json->>'is_optional')::BOOLEAN, FALSE)
                );

                IF jsonb_typeof(v_sec_json->'questions') = 'array' THEN
                    FOR v_q_json IN SELECT jsonb_array_elements(v_sec_json->'questions') LOOP
                        SELECT * INTO v_qb FROM public.question_bank
                        WHERE id = NULLIF(v_q_json->>'question_bank_id', '')::UUID AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;

                        IF v_qb.id IS NOT NULL THEN
                            INSERT INTO public.exam_questions (
                                school_id, exam_id, section_id, section_name, question_bank_id,
                                question_text, question_type, options, correct_answer, marks, negative_marks,
                                order_number, difficulty, chapter, topic, explanation, model_answer, is_mandatory
                            )
                            VALUES (
                                p_school_id, v_exam_id, v_sec_id,
                                COALESCE(NULLIF(TRIM(v_sec_json->>'name'), ''), 'Section ' || CHR(64 + v_sec_idx)),
                                v_qb.id, v_qb.question_text, COALESCE(v_qb.question_type, 'mcq'),
                                COALESCE(v_qb.options, '[]'::jsonb), v_qb.correct_answer,
                                GREATEST(1, COALESCE((v_q_json->>'marks')::INT, COALESCE(v_qb.marks, 1))),
                                COALESCE((v_q_json->>'negative_marks')::NUMERIC, COALESCE(v_qb.negative_marks, 0)),
                                v_q_idx,
                                COALESCE(v_qb.difficulty, 'Medium'), v_qb.chapter, v_qb.topic,
                                v_qb.explanation, v_qb.model_answer,
                                COALESCE((v_q_json->>'is_mandatory')::BOOLEAN, TRUE)
                            );
                            UPDATE public.question_bank SET usage_count = GREATEST(COALESCE(usage_count, 0), (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.question_bank_id = v_qb.id))
                            WHERE id = v_qb.id;

                            INSERT INTO public.question_bank_usage (question_id, school_id, exam_id, paper_title, academic_session)
                            VALUES (v_qb.id, p_school_id, v_exam_id, TRIM(p_payload->>'title'), COALESCE(v_session, '2026-27'))
                            ON CONFLICT DO NOTHING;

                            v_calc_marks := v_calc_marks + GREATEST(1, COALESCE((v_q_json->>'marks')::INT, COALESCE(v_qb.marks, 1)));
                            v_q_idx := v_q_idx + 1;
                        END IF;
                    END LOOP;
                END IF;

                UPDATE public.exam_sections s
                SET max_marks = COALESCE((SELECT SUM(eq.marks) FROM public.exam_questions eq WHERE eq.section_id = s.id), 0)
                WHERE s.id = v_sec_id;

                v_sec_idx := v_sec_idx + 1;
            END LOOP;

            UPDATE public.exams
            SET total_sections = GREATEST(0, v_sec_idx - 1),
                total_questions_count = GREATEST(0, v_q_idx - 1),
                total_marks = GREATEST(1, COALESCE(NULLIF(v_calc_marks::INT, 0), COALESCE((p_payload->>'total_marks')::INT, total_marks)))
            WHERE id = v_exam_id;
        END IF;

        IF v_topic_id IS NOT NULL THEN
            UPDATE public.course_topics
            SET exam_id = v_exam_id, lesson_type = 'quiz', updated_by = p_actor_id, updated_at = NOW()
            WHERE id = v_topic_id AND school_id = p_school_id;
        END IF;

        -- Snapshot paper version cleanly
        SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_ver FROM public.exam_paper_versions WHERE exam_id = v_exam_id;
        INSERT INTO public.exam_paper_versions (exam_id, school_id, version_number, paper_title, snapshot, saved_by, notes)
        VALUES (v_exam_id, p_school_id, v_ver, TRIM(p_payload->>'title'), p_payload, p_actor_id, 'Saved in LMS Paper / Quiz Builder');

        RETURN jsonb_build_object('success', TRUE, 'exam_id', v_exam_id, 'total_questions', GREATEST(0, v_q_idx - 1), 'total_marks', v_calc_marks);

    ELSIF v_act IN ('publish', 'schedule', 'unpublish', 'archive', 'restore') THEN
        IF v_act IN ('publish', 'schedule') AND NOT EXISTS (
            SELECT 1 FROM public.exam_questions eq WHERE eq.exam_id = v_exam_id
        ) THEN
            RAISE EXCEPTION 'PRECONDITION_FAILED: Add at least 1 question before publishing or scheduling this assessment';
        END IF;
        UPDATE public.exams
        SET is_published = CASE WHEN v_act IN ('publish', 'schedule') THEN TRUE WHEN v_act IN ('unpublish', 'archive') THEN FALSE ELSE is_published END,
            is_archived = CASE WHEN v_act = 'archive' THEN TRUE WHEN v_act = 'restore' THEN FALSE ELSE is_archived END,
            archived_at = CASE WHEN v_act = 'archive' THEN NOW() WHEN v_act = 'restore' THEN NULL ELSE archived_at END,
            paper_status = CASE v_act WHEN 'publish' THEN 'Published' WHEN 'schedule' THEN 'Scheduled' WHEN 'archive' THEN 'Archived' ELSE 'Draft' END,
            status = CASE v_act WHEN 'publish' THEN 'ongoing' WHEN 'schedule' THEN 'scheduled' WHEN 'archive' THEN 'archived' ELSE 'draft' END,
            schedule_status = CASE v_act WHEN 'publish' THEN 'published' WHEN 'schedule' THEN 'scheduled' WHEN 'archive' THEN 'archived' ELSE 'draft' END,
            start_time = CASE WHEN v_act = 'schedule' AND p_payload ? 'start_time' THEN NULLIF(p_payload->>'start_time', '')::TIMESTAMPTZ ELSE start_time END,
            end_time = CASE WHEN v_act = 'schedule' AND p_payload ? 'end_time' THEN NULLIF(p_payload->>'end_time', '')::TIMESTAMPTZ ELSE end_time END,
            updated_by = p_actor_id, updated_at = NOW()
        WHERE id = v_exam_id AND school_id = p_school_id AND deleted_at IS NULL;
        IF NOT FOUND THEN RAISE EXCEPTION 'NOT_FOUND: Assessment not found'; END IF;
        RETURN jsonb_build_object('success', TRUE, 'status', v_act);

    ELSIF v_act = 'duplicate' THEN
        SELECT * INTO v_exam_row FROM public.exams WHERE id = v_exam_id AND school_id = p_school_id AND deleted_at IS NULL LIMIT 1;
        IF v_exam_row.id IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Assessment not found'; END IF;
        v_new_id := gen_random_uuid();
        INSERT INTO public.exams (
            id, school_id, subject_id, subject_name, teacher_id, created_by, course_id, chapter_id,
            title, description, academic_session, exam_type, exam_mode, exam_category, paper_type,
            paper_status, status, schedule_status, instructions, difficulty_level, language_code,
            duration_minutes, total_marks, passing_marks, max_attempts, negative_marking,
            shuffle_questions, shuffle_options, auto_submit_on_timer, total_sections, total_questions_count,
            is_published
        )
        VALUES (
            v_new_id, p_school_id, v_exam_row.subject_id, v_exam_row.subject_name, p_actor_id, p_actor_id,
            v_exam_row.course_id, v_exam_row.chapter_id, v_exam_row.title || ' (Copy)', v_exam_row.description,
            v_exam_row.academic_session, v_exam_row.exam_type, v_exam_row.exam_mode, v_exam_row.exam_category, v_exam_row.paper_type,
            'Draft', 'draft', 'draft', v_exam_row.instructions, v_exam_row.difficulty_level, v_exam_row.language_code,
            v_exam_row.duration_minutes, v_exam_row.total_marks, v_exam_row.passing_marks, v_exam_row.max_attempts,
            v_exam_row.negative_marking, v_exam_row.shuffle_questions, v_exam_row.shuffle_options, v_exam_row.auto_submit_on_timer,
            v_exam_row.total_sections, v_exam_row.total_questions_count, FALSE
        );
        -- Preserve exam sections & map duplicated questions to cloned sections cleanly
        FOR v_sec_json IN
            SELECT jsonb_build_object('old_id', es.id, 'name', es.name, 'section_code', es.section_code, 'instructions', es.instructions,
                                      'sequence_number', es.sequence_number, 'marks_per_question', es.marks_per_question, 'max_marks', es.max_marks, 'is_optional', es.is_optional)
            FROM public.exam_sections es WHERE es.exam_id = v_exam_id AND es.school_id = p_school_id ORDER BY es.sequence_number
        LOOP
            v_sec_id := gen_random_uuid();
            INSERT INTO public.exam_sections (id, school_id, exam_id, name, section_code, instructions, sequence_number, marks_per_question, max_marks, is_optional)
            VALUES (v_sec_id, p_school_id, v_new_id, v_sec_json->>'name', v_sec_json->>'section_code', v_sec_json->>'instructions',
                    COALESCE((v_sec_json->>'sequence_number')::INT, 1), COALESCE((v_sec_json->>'marks_per_question')::NUMERIC, 1),
                    (v_sec_json->>'max_marks')::NUMERIC, COALESCE((v_sec_json->>'is_optional')::BOOLEAN, FALSE));
            INSERT INTO public.exam_questions (
                school_id, exam_id, section_id, section_name, question_bank_id, question_text, question_type,
                options, correct_answer, marks, negative_marks, order_number, difficulty, chapter, topic, explanation, model_answer, is_mandatory
            )
            SELECT p_school_id, v_new_id, v_sec_id, section_name, question_bank_id, question_text, question_type,
                   options, correct_answer, marks, negative_marks, order_number, difficulty, chapter, topic, explanation, model_answer, is_mandatory
            FROM public.exam_questions WHERE exam_id = v_exam_id AND section_id = (v_sec_json->>'old_id')::UUID;
        END LOOP;
        -- Copy any unsectioned questions
        INSERT INTO public.exam_questions (
            school_id, exam_id, section_name, question_bank_id, question_text, question_type,
            options, correct_answer, marks, negative_marks, order_number, difficulty, chapter, topic, explanation, model_answer, is_mandatory
        )
        SELECT p_school_id, v_new_id, section_name, question_bank_id, question_text, question_type,
               options, correct_answer, marks, negative_marks, order_number, difficulty, chapter, topic, explanation, model_answer, is_mandatory
        FROM public.exam_questions WHERE exam_id = v_exam_id AND section_id IS NULL;
        RETURN jsonb_build_object('success', TRUE, 'exam_id', v_new_id);

    ELSIF v_act = 'delete' THEN
        SELECT COUNT(*)::INT INTO v_sub_cnt FROM public.exam_submissions WHERE exam_id = v_exam_id;
        IF v_sub_cnt > 0 THEN
            RAISE EXCEPTION 'PRECONDITION_FAILED: Assessment has % student submission(s). Archive instead.', v_sub_cnt;
        END IF;
        UPDATE public.exams SET deleted_at = NOW(), is_published = FALSE, updated_by = p_actor_id WHERE id = v_exam_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    -- Template Library (reuses public.exam_paper_blueprints)
    ELSIF v_act = 'list_templates' THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', bp.id,
            'title', bp.title,
            'template_kind', COALESCE(bp.template_kind, 'paper'),
            'description', COALESCE(bp.description, ''),
            'class_name', COALESCE(bp.class_name, 'All Classes'),
            'subject_name', COALESCE(bp.subject_name, 'All Subjects'),
            'difficulty_level', COALESCE(bp.difficulty_level, 'medium'),
            'total_marks', bp.total_marks,
            'duration_minutes', bp.duration_minutes,
            'sections_config', COALESCE(bp.sections_config, bp.distribution, '[]'::jsonb),
            'settings_config', COALESCE(bp.settings_config, '{}'::jsonb),
            'usage_count', COALESCE(bp.usage_count, 0),
            'created_at', bp.created_at
        ) ORDER BY bp.created_at DESC), '[]'::jsonb)
        INTO v_items
        FROM public.exam_paper_blueprints bp
        WHERE bp.school_id = p_school_id AND bp.deleted_at IS NULL;
        RETURN jsonb_build_object('templates', v_items);

    ELSIF v_act = 'save_template' THEN
        INSERT INTO public.exam_paper_blueprints (
            school_id, title, template_kind, description, class_name, subject_name,
            difficulty_level, total_marks, duration_minutes, sections_config, distribution, settings_config, created_by
        )
        VALUES (
            p_school_id,
            COALESCE(NULLIF(TRIM(p_payload->>'title'), ''), 'Untitled Template'),
            COALESCE(NULLIF(LOWER(p_payload->>'template_kind'), ''), 'paper'),
            NULLIF(TRIM(p_payload->>'description'), ''),
            NULLIF(TRIM(p_payload->>'class_name'), ''),
            NULLIF(TRIM(p_payload->>'subject_name'), ''),
            COALESCE(v_diff, 'medium'),
            GREATEST(1, COALESCE((p_payload->>'total_marks')::NUMERIC, 50)),
            GREATEST(5, COALESCE((p_payload->>'duration_minutes')::INT, 60)),
            COALESCE(p_payload->'sections_config', '[]'::jsonb),
            COALESCE(p_payload->'sections_config', '[]'::jsonb),
            COALESCE(p_payload->'settings_config', '{}'::jsonb),
            p_actor_id
        )
        RETURNING id INTO v_new_id;
        RETURN jsonb_build_object('success', TRUE, 'template_id', v_new_id);

    ELSIF v_act = 'duplicate_template' THEN
        INSERT INTO public.exam_paper_blueprints (
            school_id, title, template_kind, description, class_name, subject_name,
            difficulty_level, total_marks, duration_minutes, sections_config, distribution, settings_config, created_by
        )
        SELECT school_id, title || ' (Copy)', template_kind, description, class_name, subject_name,
               difficulty_level, total_marks, duration_minutes, sections_config, distribution, settings_config, p_actor_id
        FROM public.exam_paper_blueprints WHERE id = v_tpl_id AND school_id = p_school_id AND deleted_at IS NULL
        RETURNING id INTO v_new_id;
        RETURN jsonb_build_object('success', TRUE, 'template_id', v_new_id);

    ELSIF v_act = 'delete_template' THEN
        UPDATE public.exam_paper_blueprints SET deleted_at = NOW() WHERE id = v_tpl_id AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported paper builder op %', v_act;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.fn_lms_studio_discussions_ops(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
    v_act TEXT := LOWER(COALESCE(p_action, 'list'));
    v_scope TEXT := LOWER(COALESCE(p_payload->>'scope', 'all'));
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_class_id UUID := NULLIF(p_payload->>'class_id', '')::UUID;
    v_section_id UUID := NULLIF(p_payload->>'section_id', '')::UUID;
    v_dtype TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'discussion_type', ''))), '');
    v_dstatus TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_only_unresolved BOOLEAN := COALESCE((p_payload->>'unresolved_only')::BOOLEAN, FALSE);
    v_did UUID := NULLIF(p_payload->>'discussion_id', '')::UUID;
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 15)));
    v_posts JSONB := '[]'::jsonb;
    v_issues JSONB := '[]'::jsonb;
    v_kpis JSONB := '{}'::jsonb;
    v_replies JSONB := '[]'::jsonb;
    v_thread JSONB := '{}'::jsonb;
    v_total_count INT := 0;
    v_new_id UUID;
    v_sb TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'sort_by', ''))), '');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_payload->>'sort_dir', p_payload->>'sort_order', 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    IF NOT v_is_staff AND v_act NOT IN ('list', 'detail', 'create', 'reply') THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff role required';
    END IF;

    IF v_act = 'list' THEN
        WITH base AS (
            SELECT
                d.id, c.id AS course_id, c.title AS course_title,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COALESCE(d.subject_id, c.subject_id) AS subject_id,
                d.topic_id, COALESCE(ct.title, '') AS topic_title,
                d.chapter_id, COALESCE(ch.title, '') AS module_title,
                d.class_id, COALESCE(ac.name, '') AS class_name,
                d.section_id, COALESCE(sec.name, '') AS section_name,
                d.author_id, COALESCE(ap.full_name, 'User') AS author_name,
                COALESCE(ap.role, 'student') AS author_role,
                ap.avatar_url AS author_avatar,
                d.post_kind, COALESCE(d.discussion_type, 'general') AS discussion_type,
                COALESCE(d.title, LEFT(d.body, 80)) AS title, d.body,
                COALESCE(d.views_count, 0) AS views_count,
                d.is_pinned, d.is_answered, d.is_hidden, d.is_reported, COALESCE(d.is_locked, FALSE) AS is_locked,
                COALESCE(d.status, CASE WHEN d.is_answered THEN 'resolved' ELSE 'open' END) AS status,
                COALESCE(d.tags, '{}'::text[]) AS tags,
                (SELECT COUNT(*)::INT FROM public.lms_discussions r WHERE r.parent_id = d.id AND r.deleted_at IS NULL) AS replies_count,
                (SELECT pr2.full_name FROM public.lms_discussions r2 JOIN public.profiles pr2 ON pr2.id = r2.author_id WHERE r2.parent_id = d.id AND r2.deleted_at IS NULL ORDER BY r2.created_at DESC LIMIT 1) AS last_reply_by,
                COALESCE((SELECT MAX(r2.created_at) FROM public.lms_discussions r2 WHERE r2.parent_id = d.id AND r2.deleted_at IS NULL), d.updated_at, d.created_at) AS last_activity_at,
                d.created_at
            FROM public.lms_discussions d
            JOIN public.courses c ON c.id = d.course_id
            LEFT JOIN public.subjects sub ON sub.id = COALESCE(d.subject_id, c.subject_id)
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.course_topics ct ON ct.id = d.topic_id
            LEFT JOIN public.course_chapters ch ON ch.id = COALESCE(d.chapter_id, ct.chapter_id)
            LEFT JOIN public.academic_classes ac ON ac.id = COALESCE(d.class_id, c.class_id)
            LEFT JOIN public.academic_sections sec ON sec.id = COALESCE(d.section_id, c.section_id)
            LEFT JOIN public.profiles ap ON ap.id = d.author_id
            WHERE d.school_id = p_school_id AND d.parent_id IS NULL AND d.deleted_at IS NULL
        ),
        kpis_cte AS (
            SELECT
                COUNT(*)::INT AS total_threads,
                COALESCE(SUM(replies_count), 0)::INT AS total_replies,
                COALESCE((SELECT COUNT(DISTINCT author_id)::INT FROM public.lms_discussions WHERE school_id = p_school_id AND deleted_at IS NULL), 0) AS participants,
                COALESCE(SUM(views_count), 0)::INT AS total_views,
                COUNT(*) FILTER (WHERE status = 'open')::INT AS open_count,
                COUNT(*) FILTER (WHERE replies_count = 0 AND is_answered = FALSE)::INT AS unanswered_count,
                CASE WHEN COUNT(*) > 0 THEN ROUND(100.0 * COUNT(*) FILTER (WHERE replies_count > 0 OR is_answered = TRUE) / COUNT(*))::INT ELSE 100 END AS response_rate
            FROM base
        ),
        filtered AS (
            SELECT * FROM base b
            WHERE (v_course_id IS NULL OR b.course_id = v_course_id)
              AND (v_subject_id IS NULL OR b.subject_id = v_subject_id)
              AND (v_class_id IS NULL OR b.class_id = v_class_id)
              AND (v_section_id IS NULL OR b.section_id = v_section_id)
              AND (v_dtype IS NULL OR b.discussion_type = v_dtype)
              AND (v_dstatus IS NULL OR b.status = v_dstatus)
              AND (NOT v_only_unresolved OR (b.post_kind = 'qa' AND b.is_answered = FALSE))
              AND ((v_scope = 'moderation' AND v_is_staff) OR NOT COALESCE(b.is_hidden, FALSE))
              AND (
                    v_scope = 'all'
                    OR (v_scope = 'my' AND b.author_id = p_actor_id)
                    OR (v_scope = 'course' AND b.discussion_type IN ('general', 'lesson'))
                    OR (v_scope = 'class' AND b.class_id IS NOT NULL)
                    OR (v_scope = 'qa' AND (b.post_kind = 'qa' OR b.discussion_type = 'doubt_qa'))
                    OR (v_scope = 'unanswered' AND b.replies_count = 0 AND b.is_answered = FALSE)
                    OR (v_scope = 'pinned' AND b.is_pinned = TRUE)
                    OR (v_scope = 'moderation' AND (b.is_reported = TRUE OR b.is_hidden = TRUE OR b.status = 'pending_moderation'))
                  )
              AND (v_search IS NULL OR LOWER(COALESCE(b.title, '') || ' ' || b.body || ' ' || b.course_title || ' ' || b.author_name) LIKE '%' || v_search || '%')
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg((row_to_json(pg)::jsonb) - '_rn' ORDER BY pg._rn)
                FROM (
                    SELECT *,
                        ROW_NUMBER() OVER (ORDER BY
                            CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(title, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(title, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'course_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(course_title, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'course_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(course_title, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'author_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(author_name, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'author_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(author_name, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'discussion_type' AND v_sd = 'ASC' THEN LOWER(COALESCE(discussion_type, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'discussion_type' AND v_sd = 'DESC' THEN LOWER(COALESCE(discussion_type, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'replies_count' AND v_sd = 'ASC' THEN COALESCE(replies_count, 0) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'replies_count' AND v_sd = 'DESC' THEN COALESCE(replies_count, 0) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'views_count' AND v_sd = 'ASC' THEN COALESCE(views_count, 0) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'views_count' AND v_sd = 'DESC' THEN COALESCE(views_count, 0) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'status' AND v_sd = 'ASC' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'status' AND v_sd = 'DESC' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'last_activity_at' AND v_sd = 'ASC' THEN last_activity_at END ASC NULLS LAST,
                            CASE WHEN v_sb = 'last_activity_at' AND v_sd = 'DESC' THEN last_activity_at END DESC NULLS LAST,
                            CASE WHEN v_sb = 'created_at' AND v_sd = 'ASC' THEN created_at END ASC NULLS LAST,
                            CASE WHEN v_sb = 'created_at' AND v_sd = 'DESC' THEN created_at END DESC NULLS LAST,
                            is_pinned DESC, last_activity_at DESC NULLS LAST, id ASC
                        ) AS _rn
                    FROM filtered
                    ORDER BY _rn
                    LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)
                ) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_total_count, v_posts;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', ir.id, 'course_title', COALESCE(c.title, '-'),
            'topic_title', COALESCE(ct.title, '-'),
            'reporter_name', COALESCE(rp.full_name, 'Student'),
            'issue_type', ir.issue_type, 'description', ir.description,
            'status', ir.status, 'created_at', ir.created_at
        ) ORDER BY ir.created_at DESC), '[]'::jsonb)
        INTO v_issues
        FROM public.lms_content_issue_reports ir
        LEFT JOIN public.courses c ON c.id = ir.course_id
        LEFT JOIN public.course_topics ct ON ct.id = ir.topic_id
        LEFT JOIN public.profiles rp ON rp.id = ir.reporter_id
        WHERE ir.school_id = p_school_id;

        RETURN jsonb_build_object(
            'kpis', v_kpis,
            'posts', v_posts,
            'issue_reports', v_issues,
            'total_count', v_total_count,
            'page', v_page,
            'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT)
        );

    ELSIF v_act = 'detail' THEN
        UPDATE public.lms_discussions SET views_count = COALESCE(views_count, 0) + 1 WHERE id = v_did AND school_id = p_school_id;

        SELECT row_to_json(t)::jsonb INTO v_thread
        FROM (
            SELECT d.*, c.title AS course_title, COALESCE(ct.title, '') AS topic_title,
                   COALESCE(pr.full_name, 'User') AS author_name, COALESCE(pr.role, 'student') AS author_role
            FROM public.lms_discussions d
            JOIN public.courses c ON c.id = d.course_id
            LEFT JOIN public.course_topics ct ON ct.id = d.topic_id
            LEFT JOIN public.profiles pr ON pr.id = d.author_id
            WHERE d.id = v_did AND d.school_id = p_school_id AND d.deleted_at IS NULL
        ) t;
        IF v_thread IS NULL THEN RAISE EXCEPTION 'NOT_FOUND: Discussion not found'; END IF;

        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', r.id, 'body', r.body, 'author_id', r.author_id,
            'author_name', COALESCE(pr.full_name, 'User'), 'author_role', COALESCE(pr.role, 'student'),
            'is_answered', r.is_answered, 'likes_count', r.likes_count, 'useful_count', r.useful_count,
            'attachments', COALESCE(r.attachments, '[]'::jsonb), 'created_at', r.created_at
        ) ORDER BY r.is_answered DESC, r.created_at ASC), '[]'::jsonb)
        INTO v_replies
        FROM public.lms_discussions r
        LEFT JOIN public.profiles pr ON pr.id = r.author_id
        WHERE r.parent_id = v_did AND r.deleted_at IS NULL;

        RETURN jsonb_build_object('thread', v_thread, 'replies', v_replies);

    ELSIF v_act = 'create' THEN
        IF v_course_id IS NULL THEN RAISE EXCEPTION 'VALIDATION_ERROR: Course is required'; END IF;
        INSERT INTO public.lms_discussions (
            school_id, course_id, chapter_id, topic_id, class_id, section_id, subject_id,
            author_id, post_kind, discussion_type, title, body, is_pinned, status, tags, attachments, created_by
        )
        VALUES (
            p_school_id, v_course_id, NULLIF(p_payload->>'chapter_id', '')::UUID, NULLIF(p_payload->>'topic_id', '')::UUID,
            v_class_id, v_section_id, v_subject_id, p_actor_id,
            CASE WHEN COALESCE(v_dtype, 'general') = 'doubt_qa' THEN 'qa' ELSE 'discussion' END,
            COALESCE(v_dtype, 'general'),
            TRIM(p_payload->>'title'),
            TRIM(p_payload->>'body'),
            COALESCE((p_payload->>'is_pinned')::BOOLEAN, FALSE),
            'open',
            COALESCE((SELECT array_agg(x) FROM jsonb_array_elements_text(COALESCE(p_payload->'tags', '[]'::jsonb)) x), '{}'::text[]),
            COALESCE(p_payload->'attachments', '[]'::jsonb),
            p_actor_id
        )
        RETURNING id INTO v_new_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'create_discussion', 'lms_discussion', TRIM(p_payload->>'title'), 'Created discussion thread');
        RETURN jsonb_build_object('success', TRUE, 'discussion_id', v_new_id);

    ELSIF v_act = 'reply' THEN
        IF NOT EXISTS (SELECT 1 FROM public.lms_discussions WHERE id = v_did AND school_id = p_school_id AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'NOT_FOUND: Discussion thread not found';
        END IF;
        INSERT INTO public.lms_discussions (
            school_id, course_id, parent_id, author_id, post_kind, body, attachments, created_by
        )
        SELECT d.school_id, d.course_id, d.id, p_actor_id, d.post_kind, TRIM(p_payload->>'body'), COALESCE(p_payload->'attachments', '[]'::jsonb), p_actor_id
        FROM public.lms_discussions d WHERE d.id = v_did AND d.school_id = p_school_id
        RETURNING id INTO v_new_id;
        UPDATE public.lms_discussions SET updated_at = NOW(), is_answered = CASE WHEN v_is_staff AND post_kind = 'qa' THEN TRUE ELSE is_answered END WHERE id = v_did AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE, 'reply_id', v_new_id);

    ELSIF v_act = 'resolve_issue' THEN
        UPDATE public.lms_content_issue_reports
        SET status = COALESCE(NULLIF(LOWER(p_payload->>'status'), ''), 'resolved'), resolved_by = p_actor_id, resolved_at = NOW(), updated_at = NOW()
        WHERE id = NULLIF(p_payload->>'issue_id', '')::UUID AND school_id = p_school_id;
        RETURN jsonb_build_object('success', TRUE);

    ELSIF v_act = 'moderate' THEN
        UPDATE public.lms_discussions
        SET is_pinned = CASE WHEN p_payload->>'mod_op' = 'pin' THEN NOT is_pinned ELSE is_pinned END,
            is_locked = CASE WHEN p_payload->>'mod_op' = 'lock' THEN NOT COALESCE(is_locked, FALSE) ELSE COALESCE(is_locked, FALSE) END,
            is_hidden = CASE WHEN p_payload->>'mod_op' = 'hide' THEN NOT is_hidden ELSE is_hidden END,
            is_answered = CASE WHEN p_payload->>'mod_op' = 'resolve' THEN TRUE WHEN p_payload->>'mod_op' = 'reopen' THEN FALSE ELSE is_answered END,
            status = CASE WHEN p_payload->>'mod_op' = 'resolve' THEN 'resolved'
                          WHEN p_payload->>'mod_op' = 'reopen' THEN 'open'
                          WHEN p_payload->>'mod_op' = 'close' THEN 'closed' ELSE status END,
            resolved_by = CASE WHEN p_payload->>'mod_op' = 'resolve' THEN p_actor_id ELSE resolved_by END,
            resolved_at = CASE WHEN p_payload->>'mod_op' = 'resolve' THEN NOW() ELSE resolved_at END,
            is_reported = CASE WHEN p_payload->>'mod_op' = 'dismiss_report' THEN FALSE ELSE is_reported END,
            report_count = CASE WHEN p_payload->>'mod_op' = 'dismiss_report' THEN 0 ELSE report_count END,
            deleted_at = CASE WHEN p_payload->>'mod_op' = 'delete' THEN NOW() ELSE deleted_at END,
            updated_at = NOW()
        WHERE id = v_did AND school_id = p_school_id;
        PERFORM public.fn_lms_record_audit(p_school_id, p_actor_id, p_actor_role, 'moderate_discussion', 'lms_discussion', v_did::TEXT, 'Moderation: ' || COALESCE(p_payload->>'mod_op', 'update'));
        RETURN jsonb_build_object('success', TRUE);
    END IF;

    RAISE EXCEPTION 'INVALID_ACTION: Unsupported discussions op %', v_act;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.fn_lms_reports_overview(p_school_id uuid, p_actor_id uuid, p_actor_role text, p_report_kind text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_is_staff BOOLEAN := public.fn_lms_is_teaching_staff(p_actor_role);
    v_kind TEXT := LOWER(COALESCE(p_report_kind, 'course_progress'));
    v_session TEXT := NULLIF(TRIM(COALESCE(p_payload->>'academic_session', '')), '');
    v_course_id UUID := NULLIF(p_payload->>'course_id', '')::UUID;
    v_subject_id UUID := NULLIF(p_payload->>'subject_id', '')::UUID;
    v_class_id UUID := NULLIF(p_payload->>'class_id', '')::UUID;
    v_section_id UUID := NULLIF(p_payload->>'section_id', '')::UUID;
    v_chapter_id UUID := NULLIF(p_payload->>'chapter_id', '')::UUID;
    v_teacher_id UUID := NULLIF(p_payload->>'teacher_id', '')::UUID;
    v_student_id UUID := NULLIF(p_payload->>'student_id', '')::UUID;
    v_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'status', ''))), '');
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'search', ''))), '');
    v_date_from DATE := NULLIF(LEFT(COALESCE(p_payload->>'date_from', ''), 10), '')::DATE;
    v_date_to DATE := NULLIF(LEFT(COALESCE(p_payload->>'date_to', ''), 10), '')::DATE;
    v_page INT := GREATEST(1, COALESCE((p_payload->>'page')::INT, 1));
    v_page_size INT := LEAST(100, GREATEST(5, COALESCE((p_payload->>'page_size')::INT, 12)));
    v_kpis JSONB := '{}'::jsonb;
    v_charts JSONB := '{}'::jsonb;
    v_rows JSONB := '[]'::jsonb;
    v_extra JSONB := '{}'::jsonb;
    v_total_count INT := 0;
    v_sb TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload->>'sort_by', ''))), '');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_payload->>'sort_dir', p_payload->>'sort_order', 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    IF NOT v_is_staff THEN
        RAISE EXCEPTION 'ACCESS_DENIED: Staff authorization required for institutional LMS reports';
    END IF;

    -- ------------------------------------------------------------------------
    -- REPORT 1: COURSE PROGRESS (Screenshot 3)
    -- ------------------------------------------------------------------------
    IF v_kind = 'course_progress' THEN
        WITH course_rows AS (
            SELECT
                c.id, c.title, c.thumbnail_url, c.academic_session,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COALESCE(ac.name, 'All Classes') AS class_name,
                c.publication_status,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL)::INT AS enrolled_count,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) = 0)::INT AS not_started_count,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) > 0 AND COALESCE(en.completion_pct, 0) < 100)::INT AS in_progress_count,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) >= 100)::INT AS completed_count,
                COALESCE(ROUND(AVG(en.completion_pct) FILTER (WHERE en.deleted_at IS NULL), 1), 0) AS completion_rate,
                COALESCE((
                    SELECT ROUND(AVG(sub_t.tot_sec) / 60.0)::INT
                    FROM (
                        SELECT SUM(stp.time_spent_seconds) AS tot_sec
                        FROM public.student_topic_progress stp
                        WHERE stp.course_id = c.id
                        GROUP BY stp.student_id
                    ) sub_t
                ), 0) AS avg_time_minutes
            FROM public.courses c
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
            LEFT JOIN public.lms_course_enrollments en ON en.course_id = c.id
            LEFT JOIN public.student_class_assignments sca ON sca.student_id = en.student_id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (v_session IS NULL OR c.academic_session = v_session)
              AND (v_course_id IS NULL OR c.id = v_course_id)
              AND (v_subject_id IS NULL OR c.subject_id = v_subject_id OR c.academic_subject_id = v_subject_id)
              AND (v_class_id IS NULL OR c.class_id = v_class_id OR sca.class_id = v_class_id)
              AND (v_section_id IS NULL OR c.section_id = v_section_id OR sca.section_id = v_section_id)
              AND (v_teacher_id IS NULL OR c.teacher_id = v_teacher_id)
              AND (v_status IS NULL OR LOWER(COALESCE(c.publication_status, 'draft')) = v_status)
              AND (v_search IS NULL OR LOWER(c.title || ' ' || COALESCE(sub.name, '')) LIKE '%' || v_search || '%')
            GROUP BY c.id, sub.name, asub.name, ac.name
        ),
        kpis_cte AS (
            SELECT
                COUNT(*)::INT AS total_courses,
                COALESCE(SUM(enrolled_count), 0)::INT AS enrolled_students,
                COALESCE(SUM(in_progress_count + completed_count), 0)::INT AS active_learners,
                COALESCE(SUM(completed_count), 0)::INT AS completed_courses,
                COALESCE(ROUND(AVG(completion_rate), 1), 0) AS avg_completion_rate,
                COALESCE(ROUND(AVG(avg_time_minutes))::INT, 0) AS avg_learning_minutes,
                COALESCE((SELECT COUNT(*) FROM public.lms_course_enrollments e2 WHERE e2.school_id = p_school_id AND e2.deleted_at IS NULL AND COALESCE(e2.completion_pct, 0) < 25 AND (e2.last_accessed_at IS NULL OR e2.last_accessed_at < NOW() - INTERVAL '14 days')), 0)::INT AS at_risk_learners,
                COALESCE((SELECT SUM(amount)::INT FROM public.xp_transactions xt WHERE xt.school_id = p_school_id AND LOWER(COALESCE(xt.source_type, '')) LIKE 'lms%'), 0) AS total_xp_earned
            FROM course_rows
        ),
        content_types AS (
            SELECT
                LOWER(COALESCE(ct.lesson_type, 'text')) AS ctype,
                COALESCE(ROUND(AVG(CASE WHEN stp.completed THEN 100 ELSE COALESCE(stp.progress_pct, 0) END), 1), 0) AS avg_pct
            FROM public.course_topics ct
            JOIN public.courses c ON c.id = ct.course_id
            LEFT JOIN public.student_topic_progress stp ON stp.topic_id = ct.id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ct.deleted_at IS NULL
              AND (v_course_id IS NULL OR c.id = v_course_id)
            GROUP BY LOWER(COALESCE(ct.lesson_type, 'text'))
        ),
        trend AS (
            SELECT
                TO_CHAR(gs::DATE, 'Mon DD') AS label,
                COALESCE((SELECT ROUND(AVG(stp.progress_pct), 1) FROM public.student_topic_progress stp WHERE stp.school_id = p_school_id AND stp.updated_at::DATE <= gs::DATE), 0) AS value
            FROM generate_series(
                COALESCE(v_date_from, CURRENT_DATE - INTERVAL '24 days')::DATE,
                COALESCE(v_date_to, CURRENT_DATE)::DATE,
                INTERVAL '4 days'
            ) gs
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            jsonb_build_object(
                'completion_donut', jsonb_build_object(
                    'completed', COALESCE((SELECT SUM(completed_count) FROM course_rows), 0),
                    'in_progress', COALESCE((SELECT SUM(in_progress_count) FROM course_rows), 0),
                    'not_started', COALESCE((SELECT SUM(not_started_count) FROM course_rows), 0),
                    'avg_rate', COALESCE((SELECT avg_completion_rate FROM kpis_cte), 0)
                ),
                'trend', COALESCE((SELECT jsonb_agg(row_to_json(t)::jsonb) FROM trend t), '[]'::jsonb),
                'by_content_type', COALESCE((SELECT jsonb_agg(row_to_json(ct)::jsonb) FROM content_types ct), '[]'::jsonb)
            ),
            (SELECT COUNT(*)::INT FROM course_rows),
            COALESCE((
                SELECT jsonb_agg((row_to_json(pg)::jsonb) - '_rn' ORDER BY pg._rn)
                FROM (
                    SELECT *, ROW_NUMBER() OVER (ORDER BY
                        CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(title, '')) END ASC NULLS LAST,
                        CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(title, '')) END DESC NULLS LAST,
                        CASE WHEN v_sb = 'subject_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(subject_name, '')) END ASC NULLS LAST,
                        CASE WHEN v_sb = 'subject_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(subject_name, '')) END DESC NULLS LAST,
                        CASE WHEN v_sb = 'enrolled_count' AND v_sd = 'ASC' THEN enrolled_count END ASC NULLS LAST,
                        CASE WHEN v_sb = 'enrolled_count' AND v_sd = 'DESC' THEN enrolled_count END DESC NULLS LAST,
                        CASE WHEN v_sb = 'in_progress_count' AND v_sd = 'ASC' THEN in_progress_count END ASC NULLS LAST,
                        CASE WHEN v_sb = 'in_progress_count' AND v_sd = 'DESC' THEN in_progress_count END DESC NULLS LAST,
                        CASE WHEN v_sb = 'completed_count' AND v_sd = 'ASC' THEN completed_count END ASC NULLS LAST,
                        CASE WHEN v_sb = 'completed_count' AND v_sd = 'DESC' THEN completed_count END DESC NULLS LAST,
                        CASE WHEN v_sb = 'completion_rate' AND v_sd = 'ASC' THEN completion_rate END ASC NULLS LAST,
                        CASE WHEN v_sb = 'completion_rate' AND v_sd = 'DESC' THEN completion_rate END DESC NULLS LAST,
                        CASE WHEN v_sb = 'avg_time_minutes' AND v_sd = 'ASC' THEN avg_time_minutes END ASC NULLS LAST,
                        CASE WHEN v_sb = 'avg_time_minutes' AND v_sd = 'DESC' THEN avg_time_minutes END DESC NULLS LAST,
                        enrolled_count DESC, title ASC, id ASC
                    ) AS _rn
                    FROM course_rows ORDER BY _rn LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)
                ) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_charts, v_total_count, v_rows;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'charts', v_charts, 'rows', v_rows, 'total_count', v_total_count, 'page', v_page, 'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT));

    -- ------------------------------------------------------------------------
    -- REPORT 2: STUDENT PROGRESS + INDIVIDUAL STUDENT DETAIL (Screenshot 4)
    -- ------------------------------------------------------------------------
    ELSIF v_kind = 'student_progress' THEN
        IF v_student_id IS NOT NULL THEN
            -- Detailed 7-tab view for one selected student
            RETURN jsonb_build_object(
                'report_kind', v_kind,
                'student_detail', jsonb_build_object(
                    'profile', (
                        SELECT jsonb_build_object(
                            'id', p.id, 'full_name', p.full_name,
                            'admission_number', COALESCE(p.admission_number, UPPER(LEFT(p.id::TEXT, 8))),
                            'avatar_url', p.avatar_url,
                            'class_name', COALESCE(ac.name, p.class, '-'),
                            'section_name', COALESCE(sec.name, '-'),
                            'xp_points', COALESCE(p.xp_points, 0),
                            'learning_streak', COALESCE(p.learning_streak, 0),
                            'status', COALESCE(p.status, 'Active')
                        )
                        FROM public.profiles p
                        LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
                        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
                        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
                        WHERE p.id = v_student_id AND p.school_id = p_school_id LIMIT 1
                    ),
                    'courses', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'course_id', c.id, 'title', c.title,
                            'subject_name', COALESCE(sub.name, asub.name, 'General'),
                            'progress_pct', ROUND(COALESCE(en.completion_pct, 0)),
                            'status', CASE WHEN COALESCE(en.completion_pct, 0) >= 100 THEN 'Completed' WHEN COALESCE(en.completion_pct, 0) > 0 THEN 'In Progress' ELSE 'Not Started' END,
                            'time_spent_minutes', COALESCE((SELECT ROUND(SUM(stp.time_spent_seconds) / 60.0)::INT FROM public.student_topic_progress stp WHERE stp.course_id = c.id AND stp.student_id = v_student_id), 0),
                            'xp_earned', COALESCE((SELECT SUM(stp.xp_amount_awarded)::INT FROM public.student_topic_progress stp WHERE stp.course_id = c.id AND stp.student_id = v_student_id), 0)
                        ) ORDER BY en.last_accessed_at DESC NULLS LAST)
                        FROM public.lms_course_enrollments en
                        JOIN public.courses c ON c.id = en.course_id
                        LEFT JOIN public.subjects sub ON sub.id = c.subject_id
                        LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
                        WHERE en.school_id = p_school_id AND en.student_id = v_student_id AND en.deleted_at IS NULL
                    ), '[]'::jsonb),
                    'lessons', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'topic_id', ct.id, 'title', ct.title, 'course_title', c.title,
                            'lesson_type', ct.lesson_type, 'completed', COALESCE(stp.completed, FALSE),
                            'progress_pct', ROUND(COALESCE(stp.progress_pct, 0)),
                            'time_spent_seconds', COALESCE(stp.time_spent_seconds, 0),
                            'last_accessed_at', stp.last_accessed_at
                        ) ORDER BY stp.last_accessed_at DESC NULLS LAST)
                        FROM public.student_topic_progress stp
                        JOIN public.course_topics ct ON ct.id = stp.topic_id
                        JOIN public.courses c ON c.id = stp.course_id
                        WHERE stp.school_id = p_school_id AND stp.student_id = v_student_id LIMIT 50
                    ), '[]'::jsonb),
                    'assignments', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'work_item_id', wi.id, 'title', wi.title, 'due_date', wi.due_date,
                            'max_marks', COALESCE(wi.max_marks, 100),
                            'submission_status', COALESCE(whs.submission_status, 'NOT_SUBMITTED'),
                            'marks_obtained', whs.marks_obtained,
                            'teacher_feedback', whs.teacher_feedback,
                            'submitted_at', whs.submitted_at
                        ) ORDER BY wi.due_date DESC NULLS LAST)
                        FROM public.work_items wi
                        LEFT JOIN public.work_homework_submissions whs ON whs.work_item_id = wi.id AND whs.student_id = v_student_id
                        WHERE wi.school_id = p_school_id AND wi.deleted_at IS NULL
                          AND UPPER(COALESCE(wi.work_type, '')) IN ('ASSIGNMENT', 'HOMEWORK', 'CLASSWORK')
                        LIMIT 30
                    ), '[]'::jsonb),
                    'quizzes', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'exam_id', e.id, 'title', e.title, 'score', es.score,
                            'total_marks', e.total_marks, 'is_pass', COALESCE(es.is_pass, FALSE),
                            'status', es.status, 'submitted_at', es.submitted_at
                        ) ORDER BY es.submitted_at DESC NULLS LAST)
                        FROM public.exam_submissions es
                        JOIN public.exams e ON e.id = es.exam_id
                        WHERE es.school_id = p_school_id AND es.student_id = v_student_id LIMIT 30
                    ), '[]'::jsonb),
                    'xp_ledger', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'id', xt.id, 'amount', xt.amount, 'source_type', xt.source_type,
                            'description', xt.description, 'created_at', xt.created_at
                        ) ORDER BY xt.created_at DESC)
                        FROM public.xp_transactions xt
                        WHERE xt.school_id = p_school_id AND xt.student_id = v_student_id LIMIT 30
                    ), '[]'::jsonb),
                    'activity_log', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'event', 'Completed / Viewed Lesson: ' || ct.title,
                            'course', c.title, 'timestamp', stp.last_accessed_at,
                            'progress_pct', ROUND(COALESCE(stp.progress_pct, 0))
                        ) ORDER BY stp.last_accessed_at DESC NULLS LAST)
                        FROM public.student_topic_progress stp
                        JOIN public.course_topics ct ON ct.id = stp.topic_id
                        JOIN public.courses c ON c.id = stp.course_id
                        WHERE stp.school_id = p_school_id AND stp.student_id = v_student_id LIMIT 25
                    ), '[]'::jsonb)
                )
            );
        END IF;

        WITH stu AS (
            SELECT
                pr.id, pr.full_name,
                COALESCE(pr.admission_number, UPPER(LEFT(pr.id::TEXT, 8))) AS admission_number,
                pr.avatar_url,
                sca.class_id, COALESCE(ac.name, pr.class, '-') AS class_name,
                sca.section_id, COALESCE(sec.name, '-') AS section_name,
                COUNT(DISTINCT en.course_id) FILTER (WHERE en.deleted_at IS NULL)::INT AS enrolled_courses,
                COUNT(DISTINCT en.course_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) >= 100)::INT AS completed_courses,
                COALESCE(ROUND(AVG(en.completion_pct) FILTER (WHERE en.deleted_at IS NULL), 1), 0) AS overall_progress,
                COALESCE((SELECT ROUND(SUM(stp.time_spent_seconds) / 60.0)::INT FROM public.student_topic_progress stp WHERE stp.student_id = pr.id), 0) AS learning_minutes,
                COALESCE((SELECT ROUND(AVG(es.score * 100.0 / NULLIF(e.total_marks, 0)), 1) FROM public.exam_submissions es JOIN public.exams e ON e.id = es.exam_id WHERE es.student_id = pr.id), 0) AS avg_score,
                COALESCE((SELECT SUM(xt.amount)::INT FROM public.xp_transactions xt WHERE xt.school_id = p_school_id AND xt.student_id = pr.id AND LOWER(COALESCE(xt.source_type, '')) LIKE 'lms%'), 0) AS lms_xp,
                MAX(en.last_accessed_at) AS last_active_at,
                CASE
                    WHEN MAX(en.last_accessed_at) >= NOW() - INTERVAL '14 days' AND COALESCE(AVG(en.completion_pct), 0) >= 40 THEN 'active'
                    WHEN COUNT(en.id) > 0 AND COALESCE(AVG(en.completion_pct), 0) < 25 THEN 'at_risk'
                    ELSE 'needs_attention'
                END AS learner_status
            FROM public.profiles pr
            LEFT JOIN public.student_class_assignments sca ON sca.student_id = pr.id AND sca.school_id = p_school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
            LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
            LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
            LEFT JOIN public.lms_course_enrollments en ON en.student_id = pr.id AND en.deleted_at IS NULL
            WHERE pr.school_id = p_school_id AND LOWER(COALESCE(pr.role, '')) = 'student'
              AND (v_class_id IS NULL OR sca.class_id = v_class_id)
              AND (v_section_id IS NULL OR sca.section_id = v_section_id)
              AND (v_course_id IS NULL OR en.course_id = v_course_id)
              AND (v_search IS NULL OR LOWER(pr.full_name || ' ' || COALESCE(pr.admission_number, '')) LIKE '%' || v_search || '%')
            GROUP BY pr.id, sca.class_id, ac.name, sca.section_id, sec.name
        ),
        kpis_cte AS (
            SELECT
                COUNT(*)::INT AS total_students,
                COUNT(*) FILTER (WHERE enrolled_courses > 0)::INT AS active_learners,
                COUNT(*) FILTER (WHERE completed_courses > 0)::INT AS completed_at_least_one,
                COALESCE(ROUND(AVG(overall_progress), 1), 0) AS avg_course_completion,
                COALESCE(ROUND(AVG(learning_minutes))::INT, 0) AS avg_learning_minutes,
                COALESCE(SUM(lms_xp), 0)::INT AS total_xp_earned,
                COUNT(*) FILTER (WHERE learner_status = 'at_risk')::INT AS at_risk_count
            FROM stu
        ),
        filtered AS (
            SELECT * FROM stu WHERE v_status IS NULL OR learner_status = v_status
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            (SELECT COUNT(*)::INT FROM filtered),
            COALESCE((
                SELECT jsonb_agg((row_to_json(pg)::jsonb) - '_rn' ORDER BY pg._rn)
                FROM (
                    SELECT *, ROW_NUMBER() OVER (ORDER BY
                        CASE WHEN v_sb = 'full_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(full_name, '')) END ASC NULLS LAST,
                        CASE WHEN v_sb = 'full_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(full_name, '')) END DESC NULLS LAST,
                        CASE WHEN v_sb = 'class_name' AND v_sd = 'ASC' THEN LOWER(COALESCE(class_name, '')) END ASC NULLS LAST,
                        CASE WHEN v_sb = 'class_name' AND v_sd = 'DESC' THEN LOWER(COALESCE(class_name, '')) END DESC NULLS LAST,
                        CASE WHEN v_sb = 'enrolled_courses' AND v_sd = 'ASC' THEN enrolled_courses END ASC NULLS LAST,
                        CASE WHEN v_sb = 'enrolled_courses' AND v_sd = 'DESC' THEN enrolled_courses END DESC NULLS LAST,
                        CASE WHEN v_sb = 'completed_courses' AND v_sd = 'ASC' THEN completed_courses END ASC NULLS LAST,
                        CASE WHEN v_sb = 'completed_courses' AND v_sd = 'DESC' THEN completed_courses END DESC NULLS LAST,
                        CASE WHEN v_sb = 'overall_progress' AND v_sd = 'ASC' THEN overall_progress END ASC NULLS LAST,
                        CASE WHEN v_sb = 'overall_progress' AND v_sd = 'DESC' THEN overall_progress END DESC NULLS LAST,
                        CASE WHEN v_sb = 'learning_minutes' AND v_sd = 'ASC' THEN learning_minutes END ASC NULLS LAST,
                        CASE WHEN v_sb = 'learning_minutes' AND v_sd = 'DESC' THEN learning_minutes END DESC NULLS LAST,
                        CASE WHEN v_sb = 'avg_score' AND v_sd = 'ASC' THEN avg_score END ASC NULLS LAST,
                        CASE WHEN v_sb = 'avg_score' AND v_sd = 'DESC' THEN avg_score END DESC NULLS LAST,
                        CASE WHEN v_sb = 'lms_xp' AND v_sd = 'ASC' THEN lms_xp END ASC NULLS LAST,
                        CASE WHEN v_sb = 'lms_xp' AND v_sd = 'DESC' THEN lms_xp END DESC NULLS LAST,
                        CASE WHEN v_sb = 'learner_status' AND v_sd = 'ASC' THEN LOWER(COALESCE(learner_status, '')) END ASC NULLS LAST,
                        CASE WHEN v_sb = 'learner_status' AND v_sd = 'DESC' THEN LOWER(COALESCE(learner_status, '')) END DESC NULLS LAST,
                        overall_progress DESC, full_name ASC, id ASC
                    ) AS _rn
                    FROM filtered ORDER BY _rn LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)
                ) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_total_count, v_rows;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'rows', v_rows, 'total_count', v_total_count, 'page', v_page, 'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT));

    -- ------------------------------------------------------------------------
    -- REPORT 3: LESSON & MODULE PROGRESS (Strictly Content-Level Aggregates Only)
    -- ------------------------------------------------------------------------
    ELSIF v_kind = 'lesson_module_progress' THEN
        -- Pick default course if omitted so module hierarchy always populates meaningfully
        IF v_course_id IS NULL THEN
            SELECT c.id INTO v_course_id FROM public.courses c
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
            ORDER BY (SELECT COUNT(*) FROM public.course_chapters ch WHERE ch.course_id = c.id AND ch.deleted_at IS NULL) DESC, c.created_at DESC
            LIMIT 1;
        END IF;

        WITH mod_base AS (
            SELECT
                ch.id, ch.title, ch.chapter_order, ch.course_id, ch.is_published, ch.updated_at,
                COALESCE(ch.estimated_duration_minutes, 30) AS est_minutes,
                COUNT(DISTINCT ct.id) FILTER (WHERE ct.deleted_at IS NULL)::INT AS lesson_count,
                COUNT(DISTINCT ct.id) FILTER (WHERE ct.deleted_at IS NULL AND ct.is_published = TRUE)::INT AS published_lessons,
                COALESCE(ROUND(AVG(CASE WHEN stp.completed THEN 100 ELSE COALESCE(stp.progress_pct, 0) END), 1), 0) AS completion_rate,
                COALESCE(ROUND(AVG(stp.time_spent_seconds) / 60.0)::INT, 0) AS avg_time_minutes,
                COALESCE((
                    SELECT jsonb_agg(jsonb_build_object(
                        'id', t.id, 'title', t.title, 'topic_order', t.topic_order,
                        'lesson_type', LOWER(COALESCE(t.lesson_type, 'text')),
                        'duration_minutes', GREATEST(5, ROUND(COALESCE(t.media_duration_seconds, 600) / 60.0)::INT),
                        'is_published', t.is_published,
                        'views_count', (SELECT COUNT(*)::INT FROM public.student_topic_progress stp2 WHERE stp2.topic_id = t.id),
                        'completions_count', (SELECT COUNT(*)::INT FROM public.student_topic_progress stp2 WHERE stp2.topic_id = t.id AND stp2.completed = TRUE),
                        'completion_pct', COALESCE((SELECT ROUND(AVG(CASE WHEN stp2.completed THEN 100 ELSE COALESCE(stp2.progress_pct, 0) END), 1) FROM public.student_topic_progress stp2 WHERE stp2.topic_id = t.id), 0),
                        'avg_time_minutes', COALESCE((SELECT ROUND(AVG(stp2.time_spent_seconds) / 60.0)::INT FROM public.student_topic_progress stp2 WHERE stp2.topic_id = t.id), 0),
                        'dropoff_pct', COALESCE((SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE stp2.completed = FALSE) / NULLIF(COUNT(*), 0), 1) FROM public.student_topic_progress stp2 WHERE stp2.topic_id = t.id), 0)
                    ) ORDER BY t.topic_order ASC)
                    FROM public.course_topics t
                    WHERE t.chapter_id = ch.id AND t.deleted_at IS NULL
                ), '[]'::jsonb) AS lessons
            FROM public.course_chapters ch
            LEFT JOIN public.course_topics ct ON ct.chapter_id = ch.id AND ct.deleted_at IS NULL
            LEFT JOIN public.student_topic_progress stp ON stp.topic_id = ct.id
            WHERE ch.school_id = p_school_id AND ch.deleted_at IS NULL
              AND (v_course_id IS NULL OR ch.course_id = v_course_id)
            GROUP BY ch.id
            ORDER BY ch.chapter_order ASC
        ),
        kpis_cte AS (
            SELECT
                (SELECT COUNT(*)::INT FROM public.courses WHERE school_id = p_school_id AND deleted_at IS NULL) AS total_courses,
                COUNT(*)::INT AS total_modules,
                COALESCE(SUM(lesson_count), 0)::INT AS total_lessons,
                COALESCE(SUM(published_lessons), 0)::INT AS published_lessons,
                GREATEST(0, COALESCE(SUM(lesson_count - published_lessons), 0))::INT AS draft_lessons,
                COUNT(*) FILTER (WHERE completion_rate >= 100)::INT AS completed_modules,
                COUNT(*) FILTER (WHERE completion_rate > 0 AND completion_rate < 100)::INT AS in_progress_modules,
                COUNT(*) FILTER (WHERE completion_rate = 0)::INT AS not_started_modules,
                COALESCE(ROUND(AVG(completion_rate), 1), 0) AS module_completion_rate,
                COALESCE(ROUND(AVG(avg_time_minutes))::INT, 0) AS avg_time_minutes
            FROM mod_base
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            COALESCE((SELECT jsonb_agg(row_to_json(m)::jsonb) FROM mod_base m), '[]'::jsonb),
            (SELECT row_to_json(cinfo)::jsonb FROM (
                SELECT c.id, c.title, COALESCE(sub.name, asub.name, 'General') AS subject_name
                FROM public.courses c
                LEFT JOIN public.subjects sub ON sub.id = c.subject_id
                LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
                WHERE c.id = v_course_id
            ) cinfo)
        INTO v_kpis, v_rows, v_extra;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'modules', v_rows, 'course', COALESCE(v_extra, '{}'::jsonb));

    -- ------------------------------------------------------------------------
    -- REPORT 4: ASSIGNMENT REPORTS (Aggregated over Work Management `work_items`)
    -- ------------------------------------------------------------------------
    ELSIF v_kind = 'assignment_reports' THEN
        WITH base AS (
            SELECT
                wi.id, wi.title, wi.course_id, COALESCE(c.title, 'Work Management') AS course_title,
                COALESCE(ch.title, 'General Module') AS module_title,
                COALESCE(wi.assignment_type_code, wi.work_type, 'WORKSHEET') AS assignment_type,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COALESCE(ac.name, 'All Classes') AS class_name,
                wi.due_date, COALESCE(wi.max_marks, 100) AS max_marks,
                COALESCE((
                    SELECT COUNT(DISTINCT sca.student_id)::INT FROM public.student_class_assignments sca
                    WHERE sca.school_id = wi.school_id AND UPPER(COALESCE(sca.status, 'ACTIVE')) = 'ACTIVE'
                      AND (wi.class_id IS NULL OR sca.class_id = wi.class_id)
                      AND (wi.section_id IS NULL OR sca.section_id = wi.section_id)
                ), 0) AS assigned_count,
                COALESCE((SELECT COUNT(*)::INT FROM public.work_homework_submissions whs WHERE whs.work_item_id = wi.id AND whs.submission_status IN ('SUBMITTED', 'LATE', 'UNDER_REVIEW', 'EVALUATED')), 0) AS submitted_count,
                COALESCE((SELECT COUNT(*)::INT FROM public.work_homework_submissions whs WHERE whs.work_item_id = wi.id AND whs.submission_status = 'EVALUATED'), 0) AS evaluated_count,
                COALESCE((SELECT ROUND(AVG(whs.marks_obtained * 100.0 / NULLIF(wi.max_marks, 0)), 1) FROM public.work_homework_submissions whs WHERE whs.work_item_id = wi.id AND whs.marks_obtained IS NOT NULL), 0) AS avg_score_pct,
                (wi.due_date IS NOT NULL AND wi.due_date < CURRENT_DATE AND wi.status NOT IN ('COMPLETED', 'RESOLVED', 'DONE')) AS is_overdue
            FROM public.work_items wi
            LEFT JOIN public.courses c ON c.id = wi.course_id
            LEFT JOIN public.course_chapters ch ON ch.id = wi.chapter_id
            LEFT JOIN public.subjects sub ON sub.id = COALESCE(wi.subject_id, c.subject_id)
            LEFT JOIN public.academic_subjects asub ON asub.id = COALESCE(wi.subject_id, c.academic_subject_id)
            LEFT JOIN public.academic_classes ac ON ac.id = wi.class_id
            WHERE wi.school_id = p_school_id AND wi.deleted_at IS NULL
              AND UPPER(COALESCE(wi.work_type, '')) IN ('ASSIGNMENT', 'HOMEWORK', 'CLASSWORK')
              AND (v_course_id IS NULL OR wi.course_id = v_course_id)
              AND (v_subject_id IS NULL OR wi.subject_id = v_subject_id)
              AND (v_class_id IS NULL OR wi.class_id = v_class_id)
              AND (v_section_id IS NULL OR wi.section_id = v_section_id)
              AND (v_search IS NULL OR LOWER(wi.title || ' ' || COALESCE(c.title, '')) LIKE '%' || v_search || '%')
        ),
        kpis_cte AS (
            SELECT
                COUNT(*)::INT AS total_assignments,
                COALESCE(SUM(assigned_count), 0)::INT AS assigned_students,
                COALESCE(SUM(submitted_count), 0)::INT AS submitted_count,
                COALESCE(SUM(GREATEST(0, assigned_count - submitted_count)), 0)::INT AS pending_count,
                COALESCE(SUM(CASE WHEN is_overdue THEN GREATEST(0, assigned_count - submitted_count) ELSE 0 END), 0)::INT AS overdue_count,
                COALESCE(ROUND(AVG(NULLIF(avg_score_pct, 0)), 1), 0) AS average_score,
                CASE WHEN SUM(assigned_count) > 0 THEN ROUND(100.0 * SUM(submitted_count) / SUM(assigned_count), 1) ELSE 0 END AS completion_rate
            FROM base
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            jsonb_build_object(
                'submission_donut', (SELECT jsonb_build_object('submitted', submitted_count, 'pending', pending_count, 'overdue', overdue_count, 'rate', completion_rate) FROM kpis_cte),
                'performance_bars', COALESCE((SELECT jsonb_agg(jsonb_build_object('label', LEFT(b.title, 18), 'score', b.avg_score_pct, 'completion', CASE WHEN b.assigned_count > 0 THEN ROUND(100.0 * b.submitted_count / b.assigned_count, 1) ELSE 0 END)) FROM (SELECT * FROM base LIMIT 8) b), '[]'::jsonb)
            ),
            (SELECT COUNT(*)::INT FROM base),
            COALESCE((
                SELECT jsonb_agg((row_to_json(pg)::jsonb) - '_rn' ORDER BY pg._rn)
                FROM (
                    SELECT b.*, GREATEST(0, b.assigned_count - b.submitted_count) AS pending_count,
                        CASE WHEN b.assigned_count > 0 THEN ROUND(100.0 * b.submitted_count / b.assigned_count, 1) ELSE 0 END AS completion_pct,
                        ROW_NUMBER() OVER (ORDER BY
                            CASE WHEN v_sb = 'title' AND v_sd = 'ASC' THEN LOWER(COALESCE(b.title, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'title' AND v_sd = 'DESC' THEN LOWER(COALESCE(b.title, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'course_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(b.course_title, '')) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'course_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(b.course_title, '')) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'due_date' AND v_sd = 'ASC' THEN b.due_date END ASC NULLS LAST,
                            CASE WHEN v_sb = 'due_date' AND v_sd = 'DESC' THEN b.due_date END DESC NULLS LAST,
                            CASE WHEN v_sb = 'submitted_count' AND v_sd = 'ASC' THEN b.submitted_count END ASC NULLS LAST,
                            CASE WHEN v_sb = 'submitted_count' AND v_sd = 'DESC' THEN b.submitted_count END DESC NULLS LAST,
                            CASE WHEN v_sb = 'pending_count' AND v_sd = 'ASC' THEN GREATEST(0, b.assigned_count - b.submitted_count) END ASC NULLS LAST,
                            CASE WHEN v_sb = 'pending_count' AND v_sd = 'DESC' THEN GREATEST(0, b.assigned_count - b.submitted_count) END DESC NULLS LAST,
                            CASE WHEN v_sb = 'avg_score_pct' AND v_sd = 'ASC' THEN b.avg_score_pct END ASC NULLS LAST,
                            CASE WHEN v_sb = 'avg_score_pct' AND v_sd = 'DESC' THEN b.avg_score_pct END DESC NULLS LAST,
                            CASE WHEN v_sb = 'completion_pct' AND v_sd = 'ASC' THEN CASE WHEN b.assigned_count > 0 THEN 100.0 * b.submitted_count / b.assigned_count ELSE 0 END END ASC NULLS LAST,
                            CASE WHEN v_sb = 'completion_pct' AND v_sd = 'DESC' THEN CASE WHEN b.assigned_count > 0 THEN 100.0 * b.submitted_count / b.assigned_count ELSE 0 END END DESC NULLS LAST,
                            b.due_date DESC NULLS LAST, b.id ASC
                        ) AS _rn
                    FROM base b
                    ORDER BY _rn
                    LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)
                ) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_charts, v_total_count, v_rows;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'charts', v_charts, 'rows', v_rows, 'total_count', v_total_count, 'page', v_page, 'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT));

    -- ------------------------------------------------------------------------
    -- REPORT 5: QUIZ & ASSESSMENT REPORTS (Reuses exams, exam_questions, exam_submissions)
    -- ------------------------------------------------------------------------
    ELSIF v_kind = 'quiz_reports' THEN
        WITH qz AS (
            SELECT
                e.id AS exam_id, e.title AS assessment_title,
                COALESCE(e.exam_type, 'quiz') AS assessment_type,
                COALESCE(c.title, 'Standalone / Exam') AS course_title,
                COALESCE(ch.title, 'General Module') AS module_title,
                COALESCE(sub.name, asub.name, e.subject_name, 'General') AS subject_name,
                COALESCE(e.total_marks, 100) AS total_marks,
                (SELECT COUNT(*)::INT FROM public.exam_questions eq WHERE eq.exam_id = e.id) AS total_questions,
                COALESCE((SELECT COUNT(DISTINCT en.student_id)::INT FROM public.lms_course_enrollments en WHERE c.id IS NOT NULL AND en.course_id = c.id AND en.deleted_at IS NULL), 0) AS assigned_count,
                COUNT(es.id)::INT AS attempts_count,
                COUNT(es.id) FILTER (WHERE es.is_pass = TRUE)::INT AS pass_count,
                COALESCE(ROUND(AVG(es.score * 100.0 / NULLIF(e.total_marks, 0)), 1), 0) AS avg_score_pct,
                COALESCE(ROUND(100.0 * COUNT(es.id) FILTER (WHERE es.is_pass = TRUE) / NULLIF(COUNT(es.id), 0), 1), 0) AS pass_rate_pct
            FROM public.exams e
            LEFT JOIN public.course_topics ct ON ct.exam_id = e.id AND ct.deleted_at IS NULL
            LEFT JOIN public.course_chapters ch ON ch.id = ct.chapter_id
            LEFT JOIN public.courses c ON c.id = ct.course_id
            LEFT JOIN public.subjects sub ON sub.id = e.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = e.subject_id
            LEFT JOIN public.exam_submissions es ON es.exam_id = e.id
            WHERE e.school_id = p_school_id
              AND (v_course_id IS NULL OR c.id = v_course_id)
              AND (v_subject_id IS NULL OR e.subject_id = v_subject_id)
              AND (v_search IS NULL OR LOWER(e.title || ' ' || COALESCE(c.title, '')) LIKE '%' || v_search || '%')
            GROUP BY e.id, c.id, c.title, ch.title, sub.name, asub.name
        ),
        sub_dist AS (
            SELECT
                COUNT(*) FILTER (WHERE (es.score * 100.0 / NULLIF(e.total_marks, 0)) >= 90)::INT AS excellent,
                COUNT(*) FILTER (WHERE (es.score * 100.0 / NULLIF(e.total_marks, 0)) >= 75 AND (es.score * 100.0 / NULLIF(e.total_marks, 0)) < 90)::INT AS good,
                COUNT(*) FILTER (WHERE (es.score * 100.0 / NULLIF(e.total_marks, 0)) >= 50 AND (es.score * 100.0 / NULLIF(e.total_marks, 0)) < 75)::INT AS average,
                COUNT(*) FILTER (WHERE (es.score * 100.0 / NULLIF(e.total_marks, 0)) < 50)::INT AS needs_support
            FROM public.exam_submissions es
            JOIN public.exams e ON e.id = es.exam_id
            WHERE e.school_id = p_school_id
        ),
        q_analysis AS (
            SELECT
                eq.id, eq.question_text, COALESCE(eq.question_type, 'mcq') AS question_type,
                COALESCE(eq.difficulty, 'Medium') AS difficulty,
                e.title AS exam_title,
                COUNT(es.id)::INT AS attempts_count,
                COUNT(es.id) FILTER (WHERE es.answers ? eq.id::TEXT AND LOWER(TRIM(COALESCE(es.answers->>eq.id::TEXT, ''))) = LOWER(TRIM(COALESCE(eq.correct_answer, ''))))::INT AS correct_count,
                COUNT(es.id) FILTER (WHERE NOT (es.answers ? eq.id::TEXT) OR TRIM(COALESCE(es.answers->>eq.id::TEXT, '')) = '')::INT AS skipped_count
            FROM public.exam_questions eq
            JOIN public.exams e ON e.id = eq.exam_id
            LEFT JOIN public.exam_submissions es ON es.exam_id = e.id
            WHERE e.school_id = p_school_id
            GROUP BY eq.id, e.title
            ORDER BY attempts_count DESC, eq.order_number ASC
            LIMIT 40
        ),
        kpis_cte AS (
            SELECT
                COUNT(*)::INT AS total_assessments,
                COALESCE(SUM(GREATEST(assigned_count, attempts_count)), 0)::INT AS assigned_students,
                COALESCE(SUM(attempts_count), 0)::INT AS completed_attempts,
                COALESCE(SUM(GREATEST(0, assigned_count - attempts_count)), 0)::INT AS not_attempted,
                COALESCE(ROUND(AVG(NULLIF(avg_score_pct, 0)), 1), 0) AS average_score,
                COALESCE(ROUND(AVG(NULLIF(pass_rate_pct, 0)), 1), 0) AS pass_rate,
                COALESCE((SELECT SUM(amount)::INT FROM public.xp_transactions WHERE school_id = p_school_id AND LOWER(COALESCE(source_type, '')) IN ('lms_quiz', 'exam')), 0) AS total_xp_awarded
            FROM qz
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            jsonb_build_object(
                'performance_donut', (SELECT row_to_json(sd)::jsonb FROM sub_dist sd),
                'question_analysis', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                    'id', qa.id, 'question_text', qa.question_text, 'question_type', qa.question_type,
                    'difficulty', qa.difficulty, 'exam_title', qa.exam_title,
                    'attempts', qa.attempts_count, 'correct', qa.correct_count,
                    'skipped', qa.skipped_count,
                    'incorrect', GREATEST(0, qa.attempts_count - qa.correct_count - qa.skipped_count),
                    'accuracy_pct', CASE WHEN qa.attempts_count > 0 THEN ROUND(100.0 * qa.correct_count / qa.attempts_count, 1) ELSE 0 END
                )) FROM q_analysis qa), '[]'::jsonb)
            ),
            (SELECT COUNT(*)::INT FROM qz),
            COALESCE((
                SELECT jsonb_agg((row_to_json(pg)::jsonb) - '_rn' ORDER BY pg._rn)
                FROM (
                    SELECT *, ROW_NUMBER() OVER (ORDER BY
                        CASE WHEN v_sb = 'assessment_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(assessment_title, '')) END ASC NULLS LAST,
                        CASE WHEN v_sb = 'assessment_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(assessment_title, '')) END DESC NULLS LAST,
                        CASE WHEN v_sb = 'course_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(course_title, '')) END ASC NULLS LAST,
                        CASE WHEN v_sb = 'course_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(course_title, '')) END DESC NULLS LAST,
                        CASE WHEN v_sb = 'total_questions' AND v_sd = 'ASC' THEN total_questions END ASC NULLS LAST,
                        CASE WHEN v_sb = 'total_questions' AND v_sd = 'DESC' THEN total_questions END DESC NULLS LAST,
                        CASE WHEN v_sb = 'attempts_count' AND v_sd = 'ASC' THEN attempts_count END ASC NULLS LAST,
                        CASE WHEN v_sb = 'attempts_count' AND v_sd = 'DESC' THEN attempts_count END DESC NULLS LAST,
                        CASE WHEN v_sb = 'avg_score_pct' AND v_sd = 'ASC' THEN avg_score_pct END ASC NULLS LAST,
                        CASE WHEN v_sb = 'avg_score_pct' AND v_sd = 'DESC' THEN avg_score_pct END DESC NULLS LAST,
                        CASE WHEN v_sb = 'pass_rate_pct' AND v_sd = 'ASC' THEN pass_rate_pct END ASC NULLS LAST,
                        CASE WHEN v_sb = 'pass_rate_pct' AND v_sd = 'DESC' THEN pass_rate_pct END DESC NULLS LAST,
                        attempts_count DESC, assessment_title ASC, exam_id ASC
                    ) AS _rn
                    FROM qz ORDER BY _rn LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)
                ) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_charts, v_total_count, v_rows;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'charts', v_charts, 'rows', v_rows, 'total_count', v_total_count, 'page', v_page, 'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT));

    -- ------------------------------------------------------------------------
    -- REPORT 6: ENGAGEMENT & ACTIVITY (Strictly Real LMS Events)
    -- ------------------------------------------------------------------------
    ELSIF v_kind = 'engagement_activity' THEN
        WITH eng_course AS (
            SELECT
                c.id, c.title AS course_title,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL)::INT AS enrolled,
                COUNT(DISTINCT stp.student_id) FILTER (WHERE stp.last_accessed_at >= NOW() - INTERVAL '30 days')::INT AS active_learners,
                COUNT(stp.id)::INT AS lesson_views,
                COALESCE(ROUND(AVG(stp.time_spent_seconds) / 60.0)::INT, 0) AS avg_minutes_learner,
                COALESCE(SUM(stp.xp_amount_awarded), 0)::INT AS xp_earned,
                CASE WHEN COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL) > 0
                     THEN ROUND(100.0 * COUNT(DISTINCT stp.student_id) FILTER (WHERE stp.last_accessed_at >= NOW() - INTERVAL '30 days') / COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL), 1)
                     ELSE 0 END AS engagement_rate
            FROM public.courses c
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.lms_course_enrollments en ON en.course_id = c.id
            LEFT JOIN public.student_topic_progress stp ON stp.course_id = c.id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (v_course_id IS NULL OR c.id = v_course_id)
              AND (v_search IS NULL OR LOWER(c.title) LIKE '%' || v_search || '%')
            GROUP BY c.id, sub.name, asub.name
        ),
        type_views AS (
            SELECT
                LOWER(COALESCE(ct.lesson_type, 'text')) AS content_type,
                COUNT(stp.id)::INT AS views_count
            FROM public.course_topics ct
            JOIN public.courses c ON c.id = ct.course_id
            LEFT JOIN public.student_topic_progress stp ON stp.topic_id = ct.id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL AND ct.deleted_at IS NULL
            GROUP BY LOWER(COALESCE(ct.lesson_type, 'text'))
        ),
        trend AS (
            SELECT
                TO_CHAR(gs::DATE, 'Mon DD') AS label,
                COALESCE((SELECT COUNT(*)::INT FROM public.student_topic_progress stp WHERE stp.school_id = p_school_id AND stp.last_accessed_at::DATE = gs::DATE), 0) AS value
            FROM generate_series(CURRENT_DATE - INTERVAL '12 days', CURRENT_DATE, INTERVAL '2 days') gs
        ),
        kpis_cte AS (
            SELECT
                COALESCE(SUM(enrolled), 0)::INT AS assigned_learners,
                COALESCE(SUM(active_learners), 0)::INT AS active_learners,
                COALESCE(ROUND(AVG(avg_minutes_learner))::INT, 0) AS avg_learning_minutes,
                COALESCE(SUM(lesson_views), 0)::INT AS total_sessions,
                COALESCE(SUM(lesson_views), 0)::INT AS lesson_views,
                COALESCE(ROUND(AVG(engagement_rate), 1), 0) AS engagement_rate,
                COALESCE(SUM(xp_earned), 0)::INT AS total_xp_earned,
                COALESCE((SELECT COUNT(DISTINCT student_id)::INT FROM public.student_topic_progress WHERE school_id = p_school_id AND last_accessed_at >= CURRENT_DATE - INTERVAL '1 day'), 0) AS daily_active_learners
            FROM eng_course
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            jsonb_build_object(
                'activity_trend', COALESCE((SELECT jsonb_agg(row_to_json(t)::jsonb) FROM trend t), '[]'::jsonb),
                'content_breakdown', COALESCE((SELECT jsonb_agg(row_to_json(tv)::jsonb) FROM type_views tv), '[]'::jsonb),
                'activity_timeline', COALESCE((
                    SELECT jsonb_agg(jsonb_build_object(
                        'activity', 'Lesson ' || CASE WHEN stp.completed THEN 'Completed' ELSE 'Viewed' END,
                        'lesson_title', ct.title, 'course_title', c.title,
                        'event_type', LOWER(COALESCE(ct.lesson_type, 'text')),
                        'student_name', pr.full_name, 'timestamp', stp.last_accessed_at
                    ) ORDER BY stp.last_accessed_at DESC NULLS LAST)
                    FROM public.student_topic_progress stp
                    JOIN public.course_topics ct ON ct.id = stp.topic_id
                    JOIN public.courses c ON c.id = stp.course_id
                    JOIN public.profiles pr ON pr.id = stp.student_id
                    WHERE stp.school_id = p_school_id LIMIT 25
                ), '[]'::jsonb)
            ),
            (SELECT COUNT(*)::INT FROM eng_course),
            COALESCE((
                SELECT jsonb_agg((row_to_json(pg)::jsonb) - '_rn' ORDER BY pg._rn)
                FROM (
                    SELECT *, ROW_NUMBER() OVER (ORDER BY
                        CASE WHEN v_sb = 'course_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(course_title, '')) END ASC NULLS LAST,
                        CASE WHEN v_sb = 'course_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(course_title, '')) END DESC NULLS LAST,
                        CASE WHEN v_sb = 'enrolled' AND v_sd = 'ASC' THEN enrolled END ASC NULLS LAST,
                        CASE WHEN v_sb = 'enrolled' AND v_sd = 'DESC' THEN enrolled END DESC NULLS LAST,
                        CASE WHEN v_sb = 'active_learners' AND v_sd = 'ASC' THEN active_learners END ASC NULLS LAST,
                        CASE WHEN v_sb = 'active_learners' AND v_sd = 'DESC' THEN active_learners END DESC NULLS LAST,
                        CASE WHEN v_sb = 'lesson_views' AND v_sd = 'ASC' THEN lesson_views END ASC NULLS LAST,
                        CASE WHEN v_sb = 'lesson_views' AND v_sd = 'DESC' THEN lesson_views END DESC NULLS LAST,
                        CASE WHEN v_sb = 'avg_minutes_learner' AND v_sd = 'ASC' THEN avg_minutes_learner END ASC NULLS LAST,
                        CASE WHEN v_sb = 'avg_minutes_learner' AND v_sd = 'DESC' THEN avg_minutes_learner END DESC NULLS LAST,
                        CASE WHEN v_sb = 'xp_earned' AND v_sd = 'ASC' THEN xp_earned END ASC NULLS LAST,
                        CASE WHEN v_sb = 'xp_earned' AND v_sd = 'DESC' THEN xp_earned END DESC NULLS LAST,
                        CASE WHEN v_sb = 'engagement_rate' AND v_sd = 'ASC' THEN engagement_rate END ASC NULLS LAST,
                        CASE WHEN v_sb = 'engagement_rate' AND v_sd = 'DESC' THEN engagement_rate END DESC NULLS LAST,
                        lesson_views DESC, enrolled DESC, id ASC
                    ) AS _rn
                    FROM eng_course ORDER BY _rn LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)
                ) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_charts, v_total_count, v_rows;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'charts', v_charts, 'rows', v_rows, 'total_count', v_total_count, 'page', v_page, 'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT));

    -- ------------------------------------------------------------------------
    -- REPORT 7: COMPLETION & CERTIFICATES (Screenshot 9)
    -- ------------------------------------------------------------------------
    ELSIF v_kind = 'completion_certificates' THEN
        WITH comp_rows AS (
            SELECT
                c.id AS course_id, c.title AS course_title,
                COALESCE(sub.name, asub.name, 'General') AS subject_name,
                COALESCE(ac.name, 'All Classes') AS class_name,
                c.enable_certificates, c.certificate_eligibility_rules, c.certificate_template_id,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL)::INT AS enrolled,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) >= 100)::INT AS completed,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) > 0 AND COALESCE(en.completion_pct, 0) < 100)::INT AS in_progress,
                COUNT(DISTINCT en.student_id) FILTER (WHERE en.deleted_at IS NULL AND COALESCE(en.completion_pct, 0) = 0)::INT AS not_started,
                COALESCE(ROUND(AVG(en.completion_pct) FILTER (WHERE en.deleted_at IS NULL), 1), 0) AS completion_rate,
                (SELECT COUNT(*)::INT FROM public.lms_certificates lc WHERE lc.course_id = c.id AND lc.school_id = p_school_id AND lc.status = 'issued' AND lc.deleted_at IS NULL) AS certificates_issued,
                (SELECT COALESCE(SUM(lc.download_count), 0)::INT FROM public.lms_certificates lc WHERE lc.course_id = c.id AND lc.school_id = p_school_id AND lc.deleted_at IS NULL) AS certificates_downloaded,
                COALESCE(SUM(CASE WHEN COALESCE(en.course_xp_awarded, FALSE) THEN COALESCE(c.xp_reward, 0) ELSE 0 END) FILTER (WHERE en.deleted_at IS NULL), 0)::INT AS xp_earned
            FROM public.courses c
            LEFT JOIN public.subjects sub ON sub.id = c.subject_id
            LEFT JOIN public.academic_subjects asub ON asub.id = c.academic_subject_id
            LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
            LEFT JOIN public.lms_course_enrollments en ON en.course_id = c.id
            WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
              AND (v_course_id IS NULL OR c.id = v_course_id)
              AND (v_search IS NULL OR LOWER(c.title) LIKE '%' || v_search || '%')
            GROUP BY c.id, sub.name, asub.name, ac.name
        ),
        certs_list AS (
            SELECT
                lc.id, lc.certificate_number, lc.verification_token, lc.certificate_title,
                lc.course_id, c.title AS course_title,
                lc.student_id, pr.full_name AS student_name,
                COALESCE(pr.admission_number, '') AS admission_number,
                lc.completion_pct, lc.final_score_pct, lc.xp_earned, lc.status,
                lc.issued_at, lc.revoked_at, lc.revoke_reason, lc.download_count
            FROM public.lms_certificates lc
            JOIN public.courses c ON c.id = lc.course_id
            JOIN public.profiles pr ON pr.id = lc.student_id
            WHERE lc.school_id = p_school_id AND lc.deleted_at IS NULL
              AND (v_course_id IS NULL OR lc.course_id = v_course_id)
            ORDER BY lc.issued_at DESC
            LIMIT 80
        ),
        kpis_cte AS (
            SELECT
                COALESCE(SUM(enrolled), 0)::INT AS enrolled_learners,
                COALESCE(SUM(completed), 0)::INT AS completed_courses,
                COALESCE(SUM(in_progress), 0)::INT AS in_progress,
                COALESCE(SUM(not_started), 0)::INT AS not_started,
                COALESCE((SELECT COUNT(*)::INT FROM public.lms_certificates WHERE school_id = p_school_id AND status = 'issued' AND deleted_at IS NULL), 0) AS certificates_issued,
                COALESCE((SELECT COUNT(*)::INT FROM public.lms_certificates WHERE school_id = p_school_id AND status = 'revoked' AND deleted_at IS NULL), 0) AS certificates_revoked,
                COALESCE((SELECT SUM(download_count)::INT FROM public.lms_certificates WHERE school_id = p_school_id AND deleted_at IS NULL), 0) AS certificates_downloaded,
                COALESCE(SUM(xp_earned), 0)::INT AS total_xp_earned,
                COALESCE(ROUND(AVG(completion_rate), 1), 0) AS overall_completion_rate
            FROM comp_rows
        )
        SELECT
            (SELECT row_to_json(k)::jsonb FROM kpis_cte k),
            jsonb_build_object(
                'completion_donut', (SELECT jsonb_build_object('completed', completed_courses, 'in_progress', in_progress, 'not_started', not_started, 'rate', overall_completion_rate) FROM kpis_cte),
                'certificates', COALESCE((SELECT jsonb_agg(row_to_json(cl)::jsonb) FROM certs_list cl), '[]'::jsonb)
            ),
            (SELECT COUNT(*)::INT FROM comp_rows),
            COALESCE((
                SELECT jsonb_agg((row_to_json(pg)::jsonb) - '_rn' ORDER BY pg._rn)
                FROM (
                    SELECT *, ROW_NUMBER() OVER (ORDER BY
                        CASE WHEN v_sb = 'course_title' AND v_sd = 'ASC' THEN LOWER(COALESCE(course_title, '')) END ASC NULLS LAST,
                        CASE WHEN v_sb = 'course_title' AND v_sd = 'DESC' THEN LOWER(COALESCE(course_title, '')) END DESC NULLS LAST,
                        CASE WHEN v_sb = 'enrolled' AND v_sd = 'ASC' THEN enrolled END ASC NULLS LAST,
                        CASE WHEN v_sb = 'enrolled' AND v_sd = 'DESC' THEN enrolled END DESC NULLS LAST,
                        CASE WHEN v_sb = 'completed' AND v_sd = 'ASC' THEN completed END ASC NULLS LAST,
                        CASE WHEN v_sb = 'completed' AND v_sd = 'DESC' THEN completed END DESC NULLS LAST,
                        CASE WHEN v_sb = 'completion_rate' AND v_sd = 'ASC' THEN completion_rate END ASC NULLS LAST,
                        CASE WHEN v_sb = 'completion_rate' AND v_sd = 'DESC' THEN completion_rate END DESC NULLS LAST,
                        CASE WHEN v_sb = 'certificates_issued' AND v_sd = 'ASC' THEN certificates_issued END ASC NULLS LAST,
                        CASE WHEN v_sb = 'certificates_issued' AND v_sd = 'DESC' THEN certificates_issued END DESC NULLS LAST,
                        CASE WHEN v_sb = 'xp_earned' AND v_sd = 'ASC' THEN xp_earned END ASC NULLS LAST,
                        CASE WHEN v_sb = 'xp_earned' AND v_sd = 'DESC' THEN xp_earned END DESC NULLS LAST,
                        completed DESC, course_title ASC, course_id ASC
                    ) AS _rn
                    FROM comp_rows ORDER BY _rn LIMIT v_page_size OFFSET ((v_page - 1) * v_page_size)
                ) pg
            ), '[]'::jsonb)
        INTO v_kpis, v_charts, v_total_count, v_rows;

        RETURN jsonb_build_object('report_kind', v_kind, 'kpis', v_kpis, 'charts', v_charts, 'rows', v_rows, 'total_count', v_total_count, 'page', v_page, 'total_pages', GREATEST(1, CEIL(v_total_count::NUMERIC / v_page_size::NUMERIC)::INT));
    END IF;

    RAISE EXCEPTION 'INVALID_REPORT_KIND: Unsupported LMS report %', v_kind;
END;
$function$
;
