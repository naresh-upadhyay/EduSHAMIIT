-- ============================================================================
-- Migration: 653_fees_wallet_autoadjust_and_bridge_sync.sql
-- Purpose:
--   1. Exact single-source-of-truth Student Wallet balance calculation
--      (`fn_get_student_wallet_balance`) that excludes internal Wallet transfers
--      ('Advance Credit Wallet', etc.) so wallet credits NEVER double-count
--      after automatic adjustment on new invoices.
--   2. Atomic Payment Bridge intent settlement stored procedure
--      (`fn_settle_payment_intent_from_bridge`) supporting single-invoice,
--      multi-invoice FIFO checkout, unique-paise/overpayment -> Wallet credit,
--      existing WAITING_CONFIRMATION payment promotion, & audit logging.
--   3. Update `fn_student_self_pay_fees` & `fn_collect_student_fee_payment` to
--      support overpayments -> automatic Wallet credit + Wallet top-up when no
--      open invoices exist.
--   4. Update ALL invoice-creation stored procedures
--      (`fn_create_student_fee_invoice`, `fn_bulk_generate_student_invoices_v2`,
--       `fn_execute_fee_schedule_rule`, plus `fn_settle_invoice_from_advance` &
--       `fn_settle_student_invoices_from_advance`) to use exact Wallet balance
--      and automatically deduct available Wallet credit onto new invoices.
--   5. Sync Portal, Admin Summary, Roster, Account Details, List Invoices &
--      Payment Verification SPs (`fn_get_student_fee_portal`,
--      `fn_student_fee_dashboard_kpis`, `fn_student_fee_roster`,
--      `fn_student_fee_account_details`, `fn_list_all_student_invoices`,
--      `fn_refund_student_fee`, `fn_update_student_payment_verification_status`).
-- ============================================================================

BEGIN;

-- 1. Helper: Identify internal Wallet settlement methods (not external cash inflows)
CREATE OR REPLACE FUNCTION public.fn_is_wallet_payment_method(p_method TEXT)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT LOWER(TRIM(COALESCE(p_method, ''))) LIKE 'advance credit%'
        OR LOWER(TRIM(COALESCE(p_method, ''))) IN ('wallet', 'wallet adjustment', 'student wallet');
$$;


-- 2. Single Source of Truth: Exact Available Student Wallet / Overpayment Credit
--    Invariance:
--      Gross Overpayment = Sum of per-invoice (paid_amount - total_billed > 0)
--                        + Sum of unallocated settled non-wallet payments (invoice_id IS NULL)
--      Consumed Wallet   = Sum of settled internal wallet payments (Advance Credit Wallet, etc.)
--      Wallet Balance    = GREATEST(0.0, Gross Overpayment - Consumed Wallet)
CREATE OR REPLACE FUNCTION public.fn_get_student_wallet_balance(
    p_school_id UUID,
    p_student_id UUID
)
RETURNS NUMERIC(12,2)
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_inv_overpay NUMERIC(14,2) := 0.0;
    v_unalloc_cash NUMERIC(14,2) := 0.0;
    v_wallet_consumed NUMERIC(14,2) := 0.0;
BEGIN
    SELECT COALESCE(SUM(GREATEST(0.0, i.paid_amount - i.total_billed)), 0.0)
    INTO v_inv_overpay
    FROM public.student_fee_invoices i
    WHERE i.school_id = p_school_id
      AND i.student_id = p_student_id
      AND COALESCE(i.status, '') <> 'Cancelled';

    SELECT
        COALESCE(SUM(pay.amount_paid) FILTER (
            WHERE pay.invoice_id IS NULL
              AND NOT public.fn_is_wallet_payment_method(pay.payment_method)
        ), 0.0),
        COALESCE(SUM(pay.amount_paid) FILTER (
            WHERE public.fn_is_wallet_payment_method(pay.payment_method)
        ), 0.0)
    INTO v_unalloc_cash, v_wallet_consumed
    FROM public.student_fee_payments pay
    WHERE pay.school_id = p_school_id
      AND pay.student_id = p_student_id
      AND UPPER(COALESCE(pay.status, 'SUCCESS')) IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS');

    RETURN GREATEST(0.0, ROUND((v_inv_overpay + v_unalloc_cash - v_wallet_consumed)::numeric, 2));
END;
$$;


-- 3. Stored Procedure: Create Dynamic UPI QR Payment Intent (supports single/multi invoice & Wallet top-up)
CREATE OR REPLACE FUNCTION public.fn_create_student_fee_payment_intent(
    p_school_id UUID,
    p_student_id UUID,
    p_invoice_id UUID DEFAULT NULL,
    p_invoice_ids UUID[] DEFAULT NULL,
    p_amount NUMERIC(12,2) DEFAULT 0.0,
    p_payment_method TEXT DEFAULT 'UPI',
    p_notes TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL,
    p_actor_name TEXT DEFAULT 'User',
    p_actor_email TEXT DEFAULT '',
    p_actor_role TEXT DEFAULT 'student'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_student_name TEXT := 'Student';
    v_qr_mins INT := 5;
    v_grace_mins INT := 2;
    v_win_mins INT := 10;
    v_max_extra INT := 99;
    v_unique_enabled BOOLEAN := TRUE;
    v_inst_name TEXT := 'EduSHAMIIT Academy';
    v_vpa TEXT;
    v_beneficiary TEXT;
    v_base_paise BIGINT;
    v_extra_paise INT := 0;
    v_total_paise BIGINT;
    v_total_amount NUMERIC(12,2);
    v_intent_ref TEXT;
    v_now TIMESTAMPTZ := NOW();
    v_expires_at TIMESTAMPTZ;
    v_grace_expires_at TIMESTAMPTZ;
    v_primary_inv_id UUID := p_invoice_id;
    v_target_ids UUID[] := p_invoice_ids;
    v_intent_id UUID;
    v_rec_num TEXT;
    v_upi_uri TEXT;
    v_metadata JSONB;
BEGIN
    IF p_amount IS NULL OR p_amount <= 0 THEN
        RETURN jsonb_build_object('success', false, 'message', 'Payment amount must be greater than zero');
    END IF;

    SELECT COALESCE(full_name, 'Student') INTO v_student_name
    FROM public.profiles
    WHERE id = p_student_id AND school_id = p_school_id
    LIMIT 1;

    SELECT COALESCE(name, 'EduSHAMIIT Academy') INTO v_inst_name
    FROM public.schools
    WHERE id = p_school_id
    LIMIT 1;

    SELECT
        COALESCE(qr_validity_minutes, 5),
        COALESCE(grace_period_minutes, 2),
        COALESCE(unique_paise_window_minutes, 10),
        COALESCE(max_additional_paise, 99),
        COALESCE(unique_paise_enabled, TRUE),
        COALESCE(NULLIF(TRIM(institution_display_name), ''), v_inst_name)
    INTO v_qr_mins, v_grace_mins, v_win_mins, v_max_extra, v_unique_enabled, v_inst_name
    FROM public.institution_payment_settings
    WHERE school_id = p_school_id
    LIMIT 1;

    SELECT vpa, COALESCE(NULLIF(TRIM(beneficiary_name), ''), v_inst_name)
    INTO v_vpa, v_beneficiary
    FROM public.school_upi_accounts
    WHERE school_id = p_school_id AND is_active = TRUE
    ORDER BY is_default DESC, created_at ASC
    LIMIT 1;

    IF v_vpa IS NULL THEN
        SELECT upi_id, COALESCE(NULLIF(TRIM(account_holder_name), ''), v_inst_name)
        INTO v_vpa, v_beneficiary
        FROM public.school_payment_configs
        WHERE school_id = p_school_id
        LIMIT 1;
    END IF;

    v_vpa := COALESCE(NULLIF(TRIM(v_vpa), ''), 'edushamiit@okaxis');
    v_beneficiary := COALESCE(NULLIF(TRIM(v_beneficiary), ''), v_inst_name);

    -- Normalize target invoice IDs
    IF v_primary_inv_id IS NOT NULL AND (v_target_ids IS NULL OR CARDINALITY(v_target_ids) = 0) THEN
        v_target_ids := ARRAY[v_primary_inv_id];
    ELSIF v_primary_inv_id IS NULL AND v_target_ids IS NOT NULL AND CARDINALITY(v_target_ids) > 0 THEN
        v_primary_inv_id := v_target_ids[1];
    END IF;

    IF v_primary_inv_id IS NULL THEN
        SELECT id INTO v_primary_inv_id
        FROM public.student_fee_invoices
        WHERE school_id = p_school_id
          AND student_id = p_student_id
          AND COALESCE(status, '') <> 'Cancelled'
          AND balance_amount > 0
        ORDER BY due_date ASC NULLS LAST, created_at ASC
        LIMIT 1;
    END IF;

    -- Concurrency-safe unique paise allocation inside rolling window
    v_base_paise := ROUND(p_amount * 100)::BIGINT;
    IF v_unique_enabled AND v_max_extra > 0 THEN
        SELECT candidate INTO v_extra_paise
        FROM generate_series(1, LEAST(v_max_extra, 99)) AS candidate
        WHERE NOT EXISTS (
            SELECT 1
            FROM public.payment_intents pi
            WHERE pi.school_id = p_school_id
              AND pi.total_amount_paise = (v_base_paise + candidate)
              AND pi.status IN ('PENDING', 'AWAITING_VERIFICATION', 'VERIFYING')
              AND pi.created_at >= (v_now - make_interval(mins => GREATEST(v_win_mins, 1)))
        )
        ORDER BY candidate ASC
        LIMIT 1;

        v_extra_paise := COALESCE(v_extra_paise, 0);
    END IF;

    v_total_paise := v_base_paise + v_extra_paise;
    v_total_amount := ROUND(v_total_paise / 100.0, 2);

    v_intent_ref := 'EDU' || TO_CHAR(v_now AT TIME ZONE 'UTC', 'YYYYMMDDHH24MI') || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 4));
    v_expires_at := v_now + make_interval(mins => GREATEST(v_qr_mins, 1));
    v_grace_expires_at := v_expires_at + make_interval(mins => GREATEST(v_grace_mins, 1));

    v_metadata := jsonb_build_object(
        'notes', COALESCE(NULLIF(TRIM(p_notes), ''), 'Student Fee Collection'),
        'student_name', v_student_name,
        'payment_method', COALESCE(NULLIF(TRIM(p_payment_method), ''), 'UPI'),
        'base_amount', ROUND(p_amount, 2),
        'unique_paise', v_extra_paise,
        'total_amount', v_total_amount,
        'invoice_ids', CASE WHEN v_target_ids IS NOT NULL AND CARDINALITY(v_target_ids) > 0 THEN to_jsonb(v_target_ids) ELSE '[]'::jsonb END
    );

    INSERT INTO public.payment_intents (
        school_id, student_id, invoice_id, intent_reference, base_amount_paise,
        total_amount_paise, unique_paise, currency, upi_vpa, payment_method, status,
        expires_at, grace_expires_at, metadata, created_at, updated_at
    ) VALUES (
        p_school_id, p_student_id, v_primary_inv_id, v_intent_ref, v_base_paise,
        v_total_paise, v_extra_paise, 'INR', v_vpa, COALESCE(NULLIF(TRIM(p_payment_method), ''), 'UPI'),
        'PENDING', v_expires_at, v_grace_expires_at, v_metadata, v_now, v_now
    ) RETURNING id INTO v_intent_id;

    -- Track waiting confirmation entry in student_fee_payments so Student & Admin see live QR state
    v_rec_num := 'REC-UPI-' || LPAD((FLOOR(RANDOM() * 89999 + 10000))::INT::TEXT, 5, '0');
    INSERT INTO public.student_fee_payments (
        school_id, student_id, invoice_id, receipt_number, amount_paid,
        payment_method, transaction_reference, status, status_remarks, remarks, recorded_by, created_at, updated_at
    ) VALUES (
        p_school_id, p_student_id, v_primary_inv_id, v_rec_num, v_total_amount,
        'UPI', v_intent_ref, 'WAITING_CONFIRMATION',
        'Dynamic UPI QR generated (' || v_intent_ref || ') — awaiting Payment Bridge / bank confirmation',
        COALESCE(NULLIF(TRIM(p_notes), ''), 'Dynamic UPI QR payment intent'),
        COALESCE(p_actor_id, p_student_id), v_now, v_now
    );

    INSERT INTO public.student_fee_audit_logs (
        school_id, student_id, entity_type, entity_id, action,
        description, old_status, new_status, amount,
        performed_by_id, performed_by_name, performed_by_email, performed_by_role, created_at
    ) VALUES (
        p_school_id, p_student_id, 'PAYMENT', v_intent_id, 'UPI_QR_CREATED',
        'Dynamic UPI QR created for ₹' || TO_CHAR(v_total_amount, 'FM99,99,990.00') || ' (Ref: ' || v_intent_ref || '). Waiting confirmation.',
        'Pending', 'WAITING_CONFIRMATION', v_total_amount,
        p_actor_id, p_actor_name, p_actor_email, p_actor_role, v_now
    );

    v_upi_uri := 'upi://pay?pa=' || v_vpa
        || '&pn=' || REPLACE(v_beneficiary, ' ', '%20')
        || '&am=' || TO_CHAR(v_total_amount, 'FM9999990.00')
        || '&cu=INR'
        || '&tr=' || v_intent_ref
        || '&tn=Fee%20Payment%20' || v_intent_ref;

    RETURN jsonb_build_object(
        'success', true,
        'intent_id', v_intent_id,
        'intent_reference', v_intent_ref,
        'student_id', p_student_id,
        'student_name', v_student_name,
        'invoice_id', v_primary_inv_id,
        'base_amount', ROUND(p_amount, 2),
        'unique_paise', v_extra_paise,
        'extra_paise_amount', ROUND(v_extra_paise / 100.0, 2),
        'total_amount', v_total_amount,
        'total_amount_paise', v_total_paise,
        'currency', 'INR',
        'upi_vpa', v_vpa,
        'payee_name', v_beneficiary,
        'upi_uri', v_upi_uri,
        'qr_timer_seconds', GREATEST(v_qr_mins, 1) * 60,
        'grace_timer_seconds', GREATEST(v_grace_mins, 1) * 60,
        'total_window_seconds', (GREATEST(v_qr_mins, 1) + GREATEST(v_grace_mins, 1)) * 60,
        'created_at', v_now,
        'expires_at', v_expires_at,
        'grace_expires_at', v_grace_expires_at,
        'status', 'PENDING'
    );
END;
$$;


-- 4. Atomic Bridge Settlement SP: settles payment_intent across single/multi invoices
--    and credits ANY excess/overpayment directly to Student Wallet!
CREATE OR REPLACE FUNCTION public.fn_settle_payment_intent_from_bridge(
    p_school_id UUID,
    p_intent_id UUID,
    p_amount_paise BIGINT DEFAULT NULL,
    p_utr TEXT DEFAULT NULL,
    p_receipt_number TEXT DEFAULT NULL,
    p_source_app TEXT DEFAULT 'Payment Bridge',
    p_actor_name TEXT DEFAULT 'EduSHAMIIT Payment Bridge'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_intent RECORD;
    v_remaining NUMERIC(12,2);
    v_total_paid_tx NUMERIC(12,2);
    v_target_ids UUID[] := ARRAY[]::UUID[];
    v_inv RECORD;
    v_alloc NUMERIC(12,2);
    v_new_paid NUMERIC(12,2);
    v_new_bal NUMERIC(12,2);
    v_new_status TEXT;
    v_first_receipt TEXT := NULLIF(TRIM(p_receipt_number), '');
    v_rec_num TEXT;
    v_utr TEXT;
    v_waiting_id UUID;
    v_pay_id UUID;
    v_wallet_credited NUMERIC(12,2) := 0.0;
    v_new_wallet NUMERIC(12,2) := 0.0;
    v_inv_updated INT := 0;
BEGIN
    SELECT * INTO v_intent
    FROM public.payment_intents
    WHERE id = p_intent_id AND school_id = p_school_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'message', 'Payment intent not found');
    END IF;

    IF v_intent.status IN ('VERIFIED_SUCCESS', 'COMPLETED', 'PAID') THEN
        RETURN jsonb_build_object(
            'success', true,
            'already_settled', true,
            'receipt_number', COALESCE(v_intent.receipt_number, ''),
            'utr', COALESCE(v_intent.utr_number, v_intent.intent_reference),
            'wallet_credited', 0.0,
            'new_wallet_balance', public.fn_get_student_wallet_balance(p_school_id, v_intent.student_id)
        );
    END IF;

    v_total_paid_tx := ROUND(COALESCE(NULLIF(p_amount_paise, 0), v_intent.total_amount_paise, 0) / 100.0, 2);
    IF v_total_paid_tx <= 0 THEN
        RETURN jsonb_build_object('success', false, 'message', 'Invalid bridge settlement amount');
    END IF;
    v_remaining := v_total_paid_tx;
    v_utr := COALESCE(NULLIF(TRIM(p_utr), ''), NULLIF(TRIM(v_intent.utr_number), ''), v_intent.intent_reference);

    -- Gather explicit invoice IDs from metadata->invoice_ids or intent.invoice_id
    IF v_intent.metadata IS NOT NULL AND jsonb_typeof(v_intent.metadata->'invoice_ids') = 'array' THEN
        SELECT ARRAY_AGG(elem::UUID)
        INTO v_target_ids
        FROM jsonb_array_elements_text(v_intent.metadata->'invoice_ids') AS elem
        WHERE elem ~* '^[0-9a-f-]{36}$';
    END IF;
    IF (v_target_ids IS NULL OR CARDINALITY(v_target_ids) = 0) AND v_intent.invoice_id IS NOT NULL THEN
        v_target_ids := ARRAY[v_intent.invoice_id];
    END IF;

    -- Find existing WAITING_CONFIRMATION / PENDING_MANUAL_VERIFICATION payment row created when intent started
    SELECT id INTO v_waiting_id
    FROM public.student_fee_payments
    WHERE school_id = p_school_id
      AND student_id = v_intent.student_id
      AND (transaction_reference = v_intent.intent_reference OR transaction_reference = v_utr)
      AND UPPER(COALESCE(status, '')) IN ('WAITING_CONFIRMATION', 'PENDING_MANUAL_VERIFICATION')
    ORDER BY created_at DESC
    LIMIT 1;

    -- Allocate FIFO across targeted open invoices (if any)
    IF v_target_ids IS NOT NULL AND CARDINALITY(v_target_ids) > 0 THEN
        FOR v_inv IN
            SELECT *
            FROM public.student_fee_invoices
            WHERE school_id = p_school_id
              AND student_id = v_intent.student_id
              AND id = ANY(v_target_ids)
              AND COALESCE(status, '') <> 'Cancelled'
              AND balance_amount > 0
            ORDER BY due_date ASC NULLS LAST, created_at ASC
            FOR UPDATE
        LOOP
            EXIT WHEN v_remaining <= 0;
            v_alloc := LEAST(v_inv.balance_amount, v_remaining);
            v_remaining := ROUND(v_remaining - v_alloc, 2);
            v_inv_updated := v_inv_updated + 1;

            v_new_paid := ROUND(v_inv.paid_amount + v_alloc, 2);
            v_new_bal := GREATEST(0.0, ROUND(v_inv.total_billed - v_new_paid, 2));
            v_new_status := CASE WHEN v_new_bal <= 0.0 AND v_inv.total_billed > 0 THEN 'Paid' ELSE 'Partial' END;

            UPDATE public.student_fee_invoices
            SET paid_amount = v_new_paid,
                balance_amount = v_new_bal,
                status = v_new_status,
                updated_at = NOW()
            WHERE id = v_inv.id AND school_id = p_school_id;

            IF v_waiting_id IS NOT NULL THEN
                v_rec_num := COALESCE(v_first_receipt, public.fn_next_student_fee_receipt_number(p_school_id));
                UPDATE public.student_fee_payments
                SET invoice_id = v_inv.id,
                    receipt_number = v_rec_num,
                    amount_paid = v_alloc,
                    transaction_reference = v_utr,
                    payment_date = NOW(),
                    status = 'SUCCESS',
                    status_remarks = 'Auto-verified via ' || p_actor_name || ' (' || COALESCE(p_source_app, 'UPI') || ')',
                    updated_at = NOW()
                WHERE id = v_waiting_id;
                v_pay_id := v_waiting_id;
                v_waiting_id := NULL;
            ELSE
                v_rec_num := public.fn_next_student_fee_receipt_number(p_school_id);
                INSERT INTO public.student_fee_payments (
                    school_id, student_id, invoice_id, receipt_number, amount_paid,
                    payment_method, transaction_reference, payment_date, status, status_remarks, remarks, created_at, updated_at
                ) VALUES (
                    p_school_id, v_intent.student_id, v_inv.id, v_rec_num, v_alloc,
                    'UPI', v_utr, NOW(), 'SUCCESS',
                    'Auto-verified via ' || p_actor_name || ' (' || COALESCE(p_source_app, 'UPI') || ')',
                    'UPI QR verified for ' || v_inv.invoice_number, NOW(), NOW()
                ) RETURNING id INTO v_pay_id;
            END IF;

            IF v_first_receipt IS NULL THEN
                v_first_receipt := v_rec_num;
            END IF;
        END LOOP;
    END IF;

    -- Credit ANY remaining surplus / overpayment directly to Student Wallet!
    IF v_remaining > 0 THEN
        v_wallet_credited := v_remaining;
        IF v_waiting_id IS NOT NULL THEN
            v_rec_num := COALESCE(v_first_receipt, public.fn_next_student_fee_receipt_number(p_school_id));
            UPDATE public.student_fee_payments
            SET invoice_id = NULL,
                receipt_number = v_rec_num,
                amount_paid = v_wallet_credited,
                transaction_reference = v_utr,
                payment_date = NOW(),
                status = 'SUCCESS',
                status_remarks = 'Overpayment surplus credited to Student Wallet via ' || p_actor_name,
                remarks = 'Overpayment surplus ₹' || TO_CHAR(v_wallet_credited, 'FM99,99,990.00') || ' credited to Student Wallet (auto-applies to next invoice)',
                updated_at = NOW()
            WHERE id = v_waiting_id;
            v_pay_id := v_waiting_id;
            v_waiting_id := NULL;
        ELSE
            v_rec_num := public.fn_next_student_fee_receipt_number(p_school_id);
            INSERT INTO public.student_fee_payments (
                school_id, student_id, invoice_id, receipt_number, amount_paid,
                payment_method, transaction_reference, payment_date, status, status_remarks, remarks, created_at, updated_at
            ) VALUES (
                p_school_id, v_intent.student_id, NULL, v_rec_num, v_wallet_credited,
                'UPI', v_utr, NOW(), 'SUCCESS',
                'Overpayment surplus credited to Student Wallet via ' || p_actor_name,
                'Overpayment surplus ₹' || TO_CHAR(v_wallet_credited, 'FM99,99,990.00') || ' credited to Student Wallet (auto-applies to next invoice)',
                NOW(), NOW()
            ) RETURNING id INTO v_pay_id;
        END IF;

        IF v_first_receipt IS NULL THEN
            v_first_receipt := v_rec_num;
        END IF;

        INSERT INTO public.student_fee_audit_logs (
            school_id, student_id, entity_type, entity_id, action,
            description, old_status, new_status, amount,
            performed_by_id, performed_by_name, performed_by_role, created_at
        ) VALUES (
            p_school_id, v_intent.student_id, 'WALLET', v_pay_id, 'WALLET_CREDIT',
            'Overpayment / surplus of ₹' || TO_CHAR(v_wallet_credited, 'FM99,99,990.00') || ' credited to Student Wallet (Ref: ' || v_utr || ')',
            'PENDING', 'SUCCESS', v_wallet_credited,
            NULL, p_actor_name, 'Automated Gateway', NOW()
        );
    END IF;

    v_first_receipt := COALESCE(v_first_receipt, public.fn_next_student_fee_receipt_number(p_school_id));

    -- Mark intent VERIFIED_SUCCESS
    UPDATE public.payment_intents
    SET status = 'VERIFIED_SUCCESS',
        receipt_number = v_first_receipt,
        utr_number = v_utr,
        paid_at = NOW(),
        updated_at = NOW()
    WHERE id = p_intent_id AND school_id = p_school_id;

    -- Approve any pending manual reviews for this intent
    UPDATE public.payment_manual_reviews
    SET status = 'APPROVED',
        reviewer_notes = 'Auto-verified via ' || p_actor_name,
        reviewed_at = NOW()
    WHERE school_id = p_school_id
      AND intent_id = p_intent_id
      AND status = 'PENDING';

    INSERT INTO public.student_fee_audit_logs (
        school_id, student_id, entity_type, entity_id, action,
        description, old_status, new_status, amount,
        performed_by_id, performed_by_name, performed_by_role, created_at
    ) VALUES (
        p_school_id, v_intent.student_id, 'PAYMENT', COALESCE(v_pay_id, p_intent_id), 'PAYMENT_CONFIRMED',
        'UPI payment ' || v_first_receipt || ' verified for ₹' || TO_CHAR(v_total_paid_tx, 'FM99,99,990.00')
        || ' (Ref: ' || v_utr || ')'
        || CASE WHEN v_wallet_credited > 0 THEN ' [₹' || TO_CHAR(v_wallet_credited, 'FM99,99,990.00') || ' credited to Wallet]' ELSE '' END,
        'WAITING_CONFIRMATION', 'SUCCESS', v_total_paid_tx,
        NULL, p_actor_name, 'Automated Gateway', NOW()
    );

    v_new_wallet := public.fn_get_student_wallet_balance(p_school_id, v_intent.student_id);

    RETURN jsonb_build_object(
        'success', true,
        'already_settled', false,
        'intent_id', p_intent_id,
        'student_id', v_intent.student_id,
        'receipt_number', v_first_receipt,
        'utr', v_utr,
        'total_paid', v_total_paid_tx,
        'invoices_updated', v_inv_updated,
        'wallet_credited', v_wallet_credited,
        'new_wallet_balance', v_new_wallet
    );
END;
$$;


-- 5. Student Self-Pay Stored Procedure (Now supports Overpayment -> Student Wallet!)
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
    v_wallet_credited NUMERIC(12,2) := 0.0;
    v_new_wallet NUMERIC(12,2) := 0.0;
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

    SELECT COALESCE(full_name, 'Student'), COALESCE(email, '')
    INTO v_student_name, v_student_email
    FROM public.profiles
    WHERE id = p_student_id AND school_id = p_school_id;

    v_tx_ref := COALESCE(
        NULLIF(TRIM(p_transaction_reference), ''),
        'STU-' || TO_CHAR(NOW(), 'YYYYMMDDHH24MISS') || '-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::TEXT, '-', ''), 1, 4))
    );

    -- Check targeted open invoices (or all open invoices when p_invoice_ids IS NULL)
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

    IF v_target_count > 0 AND NOT v_allow_partial AND v_remaining < v_total_due THEN
        RETURN jsonb_build_object('success', false, 'message', 'Partial payments are disabled. Minimum required is ₹' || TO_CHAR(v_total_due, 'FM99,99,990.00'));
    END IF;

    -- 1. Allocate FIFO across selected/open invoices up to their balance_amount
    IF v_target_count > 0 THEN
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
                v_new_status := CASE WHEN v_new_bal <= 0.0 AND v_inv.total_billed > 0 THEN 'Paid' ELSE 'Partial' END;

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
    END IF;

    -- 2. Any excess above selected/open dues goes directly into Student Wallet!
    IF v_remaining > 0 THEN
        v_wallet_credited := v_remaining;
        v_rec_num := public.fn_next_student_fee_receipt_number(p_school_id);
        IF v_first_rec IS NULL THEN
            v_first_rec := v_rec_num;
        END IF;

        INSERT INTO public.student_fee_payments (
            school_id, student_id, invoice_id, receipt_number, amount_paid,
            payment_method, transaction_reference, payment_date, status, status_remarks,
            remarks, recorded_by, created_at, updated_at
        ) VALUES (
            p_school_id, p_student_id, NULL, v_rec_num, v_wallet_credited,
            v_method_label, v_tx_ref, NOW(), v_pay_status,
            CASE WHEN p_submit_for_verification
                 THEN 'Overpayment wallet top-up awaiting finance verification (Ref: ' || v_tx_ref || ')'
                 ELSE 'Overpayment surplus credited to Student Wallet (auto-applies to next invoice)' END,
            'Overpayment / Wallet Credit ₹' || TO_CHAR(v_wallet_credited, 'FM99,99,990.00') || ' (' || v_method_label || ')',
            p_student_id, NOW(), NOW()
        ) RETURNING id INTO v_pay_id;

        INSERT INTO public.student_fee_audit_logs (
            school_id, student_id, entity_type, entity_id, action,
            description, old_status, new_status, amount,
            performed_by_id, performed_by_name, performed_by_email, performed_by_role, created_at
        ) VALUES (
            p_school_id, p_student_id, 'WALLET', v_pay_id,
            CASE WHEN p_submit_for_verification THEN 'WALLET_CREDIT_PENDING' ELSE 'WALLET_CREDIT' END,
            CASE WHEN p_submit_for_verification
                 THEN 'Student submitted overpayment wallet credit ' || v_rec_num || ' of ₹' || TO_CHAR(v_wallet_credited, 'FM99,99,990.00') || ' for review'
                 ELSE 'Overpayment surplus of ₹' || TO_CHAR(v_wallet_credited, 'FM99,99,990.00') || ' credited to Student Wallet (Ref: ' || v_tx_ref || ')' END,
            'Pending', v_pay_status, v_wallet_credited,
            p_student_id, v_student_name, v_student_email, 'student', NOW()
        );

        v_receipts := v_receipts || jsonb_build_array(jsonb_build_object(
            'id', v_pay_id,
            'receipt_number', v_rec_num,
            'invoice_id', NULL,
            'invoice_number', 'WALLET-CREDIT',
            'invoice_title', 'Student Wallet Advance Credit',
            'amount_paid', v_wallet_credited,
            'new_invoice_status', 'Wallet Credited',
            'new_balance', 0.0,
            'status', v_pay_status
        ));
    END IF;

    v_new_wallet := public.fn_get_student_wallet_balance(p_school_id, p_student_id);

    RETURN jsonb_build_object(
        'success', true,
        'message', CASE
            WHEN p_submit_for_verification THEN
                'Payment reference submitted for finance verification. Receipt #' || COALESCE(v_first_rec, '') || ' queued.'
            WHEN v_wallet_credited > 0 AND CARDINALITY(v_inv_ids_paid) > 0 THEN
                'Payment of ₹' || TO_CHAR(p_amount, 'FM99,99,990.00') || ' processed! ₹' || TO_CHAR(v_wallet_credited, 'FM99,99,990.00') || ' excess credited to your Wallet.'
            WHEN v_wallet_credited > 0 THEN
                '₹' || TO_CHAR(v_wallet_credited, 'FM99,99,990.00') || ' credited to your Student Wallet! It will auto-adjust on your next invoice.'
            ELSE
                'Payment of ₹' || TO_CHAR(p_amount, 'FM99,99,990.00') || ' processed successfully! Receipt #' || COALESCE(v_first_rec, '')
        END,
        'status', v_pay_status,
        'total_paid', ROUND(p_amount, 2),
        'wallet_credited', v_wallet_credited,
        'new_wallet_balance', v_new_wallet,
        'transaction_id', v_tx_ref,
        'transaction_reference', v_tx_ref,
        'receipt_number', COALESCE(v_first_rec, ''),
        'receipts', v_receipts,
        'invoice_ids', to_jsonb(v_inv_ids_paid)
    );
END;
$$;


-- 6. Admin Collection SP: split excess cleanly into Student Wallet when overpaying!
CREATE OR REPLACE FUNCTION public.fn_collect_student_fee_payment(
    p_school_id UUID,
    p_student_id UUID,
    p_invoice_id UUID,
    p_amount NUMERIC(12,2),
    p_payment_method TEXT,
    p_transaction_reference TEXT,
    p_remarks TEXT,
    p_user_id UUID,
    p_user_name TEXT DEFAULT 'Finance Officer',
    p_user_role TEXT DEFAULT 'Finance Officer'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_rec_num TEXT;
    v_wallet_rec_num TEXT;
    v_inv_id UUID := p_invoice_id;
    v_pay_id UUID;
    v_wallet_pay_id UUID;
    v_inv RECORD;
    v_remaining NUMERIC(12,2) := ROUND(COALESCE(p_amount, 0.0), 2);
    v_inv_apply NUMERIC(12,2) := 0.0;
    v_wallet_credited NUMERIC(12,2) := 0.0;
    v_new_paid NUMERIC(12,2);
    v_new_bal NUMERIC(12,2);
    v_new_status TEXT;
    v_tx_ref TEXT := COALESCE(NULLIF(TRIM(p_transaction_reference), ''), 'ADM-' || TO_CHAR(NOW(), 'YYYYMMDDHH24MISS'));
    v_new_wallet NUMERIC(12,2) := 0.0;
BEGIN
    IF v_remaining <= 0 THEN
        RETURN jsonb_build_object('success', false, 'message', 'Payment amount must be greater than zero');
    END IF;

    -- Auto allocate first open invoice only if not explicitly passed
    IF v_inv_id IS NULL THEN
        SELECT id INTO v_inv_id
        FROM public.student_fee_invoices
        WHERE student_id = p_student_id
          AND school_id = p_school_id
          AND COALESCE(status, '') <> 'Cancelled'
          AND balance_amount > 0
        ORDER BY due_date ASC NULLS LAST, created_at ASC
        LIMIT 1;
    END IF;

    IF v_inv_id IS NOT NULL THEN
        SELECT * INTO v_inv
        FROM public.student_fee_invoices
        WHERE id = v_inv_id AND school_id = p_school_id
        FOR UPDATE;

        IF FOUND AND v_inv.balance_amount > 0 THEN
            v_inv_apply := LEAST(v_inv.balance_amount, v_remaining);
            v_remaining := ROUND(v_remaining - v_inv_apply, 2);

            v_rec_num := public.fn_next_student_fee_receipt_number(p_school_id);
            INSERT INTO public.student_fee_payments (
                school_id, student_id, invoice_id, receipt_number, amount_paid,
                payment_method, transaction_reference, payment_date, status, status_remarks,
                remarks, recorded_by, created_at, updated_at
            ) VALUES (
                p_school_id, p_student_id, v_inv.id, v_rec_num, v_inv_apply,
                COALESCE(NULLIF(TRIM(p_payment_method), ''), 'Cash'), v_tx_ref, NOW(), 'SUCCESS',
                'Collected by ' || COALESCE(p_user_name, 'Finance Officer'),
                COALESCE(NULLIF(TRIM(p_remarks), ''), 'Fee collected for ' || v_inv.invoice_number),
                p_user_id, NOW(), NOW()
            ) RETURNING id INTO v_pay_id;

            v_new_paid := ROUND(v_inv.paid_amount + v_inv_apply, 2);
            v_new_bal := GREATEST(0.0, ROUND(v_inv.total_billed - v_new_paid, 2));
            v_new_status := CASE WHEN v_new_bal <= 0.0 AND v_inv.total_billed > 0 THEN 'Paid' ELSE 'Partial' END;

            UPDATE public.student_fee_invoices
            SET paid_amount = v_new_paid,
                balance_amount = v_new_bal,
                status = v_new_status,
                updated_at = NOW()
            WHERE id = v_inv.id AND school_id = p_school_id;

            INSERT INTO public.student_fee_audit_logs (
                school_id, student_id, entity_type, entity_id, action,
                description, old_status, new_status, amount,
                performed_by_id, performed_by_name, performed_by_role, created_at
            ) VALUES (
                p_school_id, p_student_id, 'PAYMENT', v_pay_id, 'PAYMENT_COLLECTED',
                'Collected payment ' || v_rec_num || ' (' || COALESCE(p_payment_method, 'Cash') || ') of ₹' || TO_CHAR(v_inv_apply, 'FM99,99,990.00') || ' for ' || v_inv.invoice_number,
                v_inv.status, v_new_status, v_inv_apply,
                p_user_id, p_user_name, p_user_role, NOW()
            );
        END IF;
    END IF;

    -- Credit ANY remaining surplus to Student Wallet!
    IF v_remaining > 0 THEN
        v_wallet_credited := v_remaining;
        v_wallet_rec_num := public.fn_next_student_fee_receipt_number(p_school_id);
        IF v_rec_num IS NULL THEN
            v_rec_num := v_wallet_rec_num;
        END IF;

        INSERT INTO public.student_fee_payments (
            school_id, student_id, invoice_id, receipt_number, amount_paid,
            payment_method, transaction_reference, payment_date, status, status_remarks,
            remarks, recorded_by, created_at, updated_at
        ) VALUES (
            p_school_id, p_student_id, NULL, v_wallet_rec_num, v_wallet_credited,
            COALESCE(NULLIF(TRIM(p_payment_method), ''), 'Cash'), v_tx_ref, NOW(), 'SUCCESS',
            'Overpayment surplus credited to Student Wallet (auto-applies to next invoice)',
            COALESCE(NULLIF(TRIM(p_remarks), ''), 'Overpayment wallet advance credit'),
            p_user_id, NOW(), NOW()
        ) RETURNING id INTO v_wallet_pay_id;

        IF v_pay_id IS NULL THEN
            v_pay_id := v_wallet_pay_id;
        END IF;

        INSERT INTO public.student_fee_audit_logs (
            school_id, student_id, entity_type, entity_id, action,
            description, old_status, new_status, amount,
            performed_by_id, performed_by_name, performed_by_role, created_at
        ) VALUES (
            p_school_id, p_student_id, 'WALLET', v_wallet_pay_id, 'WALLET_CREDIT',
            'Overpayment surplus of ₹' || TO_CHAR(v_wallet_credited, 'FM99,99,990.00') || ' credited to Student Wallet (' || COALESCE(p_payment_method, 'Cash') || ')',
            'Active', 'SUCCESS', v_wallet_credited,
            p_user_id, p_user_name, p_user_role, NOW()
        );
    END IF;

    v_new_wallet := public.fn_get_student_wallet_balance(p_school_id, p_student_id);

    RETURN jsonb_build_object(
        'success', true,
        'message', CASE
            WHEN v_wallet_credited > 0 AND v_inv_apply > 0 THEN
                'Payment recorded! Invoice settled & ₹' || TO_CHAR(v_wallet_credited, 'FM99,99,990.00') || ' excess credited to Student Wallet.'
            WHEN v_wallet_credited > 0 THEN
                '₹' || TO_CHAR(v_wallet_credited, 'FM99,99,990.00') || ' credited to Student Wallet.'
            ELSE
                'Payment recorded successfully'
        END,
        'wallet_credited', v_wallet_credited,
        'new_wallet_balance', v_new_wallet,
        'receipt', jsonb_build_object(
            'id', v_pay_id,
            'receipt_number', v_rec_num,
            'amount_paid', ROUND(p_amount, 2),
            'invoice_id', v_inv_id
        )
    );
END;
$$;


-- 7. Advance Credit Settlement SPs (Single Invoice + All Invoices) using exact Wallet balance
CREATE OR REPLACE FUNCTION public.fn_settle_invoice_from_advance(
    p_school_id UUID,
    p_invoice_id UUID,
    p_user_id UUID DEFAULT NULL,
    p_user_name TEXT DEFAULT 'Admin',
    p_user_email TEXT DEFAULT '',
    p_user_role TEXT DEFAULT 'Staff'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_inv RECORD;
    v_student_id UUID;
    v_advance_avail NUMERIC(12,2) := 0.0;
    v_deduct NUMERIC(12,2) := 0.0;
    v_new_paid NUMERIC(12,2);
    v_new_bal NUMERIC(12,2);
    v_new_status TEXT;
    v_receipt_num TEXT;
    v_pay_id UUID;
BEGIN
    SELECT * INTO v_inv
    FROM public.student_fee_invoices
    WHERE id = p_invoice_id AND school_id = p_school_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'message', 'Invoice not found');
    END IF;

    IF v_inv.balance_amount <= 0 OR v_inv.status = 'Paid' THEN
        RETURN jsonb_build_object('success', false, 'message', 'Invoice is already fully settled');
    END IF;

    v_student_id := v_inv.student_id;
    v_advance_avail := public.fn_get_student_wallet_balance(p_school_id, v_student_id);

    IF v_advance_avail <= 0 THEN
        RETURN jsonb_build_object(
            'success', false,
            'message', 'Student does not have any advance credit wallet balance available'
        );
    END IF;

    v_deduct := LEAST(v_inv.balance_amount, v_advance_avail);
    v_new_paid := ROUND(v_inv.paid_amount + v_deduct, 2);
    v_new_bal := GREATEST(0.0, ROUND(v_inv.total_billed - v_new_paid, 2));
    v_new_status := CASE WHEN v_new_bal <= 0 THEN 'Paid' ELSE 'Partial' END;

    UPDATE public.student_fee_invoices
    SET paid_amount = v_new_paid,
        balance_amount = v_new_bal,
        status = v_new_status,
        notes = CASE
            WHEN COALESCE(notes, '') = '' THEN 'Settled ₹' || TO_CHAR(v_deduct, 'FM99,99,990.00') || ' via Student Wallet'
            ELSE notes || E'\n[Wallet Adjusted ₹' || TO_CHAR(v_deduct, 'FM99,99,990.00') || ']'
        END,
        updated_at = NOW()
    WHERE id = p_invoice_id;

    v_receipt_num := 'REC-ADV-' || TO_CHAR(NOW(), 'YYYY') || '-' || LPAD((FLOOR(RANDOM() * 90000 + 10000))::INT::TEXT, 5, '0');

    INSERT INTO public.student_fee_payments (
        school_id, student_id, invoice_id, receipt_number, amount_paid,
        payment_method, transaction_reference, payment_date, status, status_remarks, remarks, recorded_by
    ) VALUES (
        p_school_id, v_student_id, p_invoice_id, v_receipt_num, v_deduct,
        'Advance Credit Wallet', 'ADV-WALLET-' || SUBSTRING(p_invoice_id::TEXT, 1, 8),
        NOW(), 'SUCCESS', 'Settled from Student Wallet advance balance',
        'Auto-settled ₹' || TO_CHAR(v_deduct, 'FM99,99,990.00') || ' from Student Wallet for ' || v_inv.invoice_number, p_user_id
    ) RETURNING id INTO v_pay_id;

    INSERT INTO public.student_fee_audit_logs (
        school_id, student_id, entity_type, entity_id, action,
        description, old_status, new_status, amount,
        performed_by_id, performed_by_name, performed_by_email, performed_by_role
    ) VALUES (
        p_school_id, v_student_id, 'WALLET', v_pay_id, 'WALLET_ADJUSTED',
        'Settled ₹' || TO_CHAR(v_deduct, 'FM99,99,990.00') || ' from Student Wallet for invoice ' || v_inv.invoice_number,
        v_inv.status, v_new_status, v_deduct, p_user_id, p_user_name, p_user_email, p_user_role
    );

    RETURN jsonb_build_object(
        'success', true,
        'message', 'Successfully settled ₹' || TO_CHAR(v_deduct, 'FM99,99,990.00') || ' from Student Wallet',
        'deducted_amount', v_deduct,
        'remaining_balance', v_new_bal,
        'new_status', v_new_status,
        'receipt_number', v_receipt_num,
        'remaining_advance', public.fn_get_student_wallet_balance(p_school_id, v_student_id)
    );
END;
$function$;


CREATE OR REPLACE FUNCTION public.fn_settle_student_invoices_from_advance(
    p_school_id UUID,
    p_student_id UUID,
    p_user_id UUID DEFAULT NULL,
    p_user_name TEXT DEFAULT 'Admin',
    p_user_email TEXT DEFAULT '',
    p_user_role TEXT DEFAULT 'Staff'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_inv RECORD;
    v_advance_avail NUMERIC(12,2) := 0.0;
    v_settled_count INT := 0;
    v_total_deducted NUMERIC(12,2) := 0.0;
    v_res JSONB;
BEGIN
    v_advance_avail := public.fn_get_student_wallet_balance(p_school_id, p_student_id);

    IF v_advance_avail <= 0 THEN
        RETURN jsonb_build_object(
            'success', false,
            'message', 'Student does not have any advance credit wallet balance available'
        );
    END IF;

    FOR v_inv IN (
        SELECT id, invoice_number, balance_amount
        FROM public.student_fee_invoices
        WHERE student_id = p_student_id
          AND school_id = p_school_id
          AND COALESCE(status, '') <> 'Cancelled'
          AND balance_amount > 0
        ORDER BY due_date ASC NULLS LAST, created_at ASC
    ) LOOP
        EXIT WHEN v_advance_avail <= 0;

        v_res := public.fn_settle_invoice_from_advance(
            p_school_id, v_inv.id, p_user_id, p_user_name, p_user_email, p_user_role
        );

        IF COALESCE((v_res->>'success')::BOOLEAN, FALSE) = TRUE THEN
            v_settled_count := v_settled_count + 1;
            v_total_deducted := v_total_deducted + COALESCE((v_res->>'deducted_amount')::NUMERIC, 0.0);
            v_advance_avail := COALESCE((v_res->>'remaining_advance')::NUMERIC, 0.0);
        END IF;
    END LOOP;

    RETURN jsonb_build_object(
        'success', true,
        'message', 'Settled ' || v_settled_count::TEXT || ' invoice(s) using ₹' || TO_CHAR(v_total_deducted, 'FM99,99,990.00') || ' from Student Wallet',
        'invoices_settled', v_settled_count,
        'total_deducted', v_total_deducted,
        'remaining_advance', public.fn_get_student_wallet_balance(p_school_id, p_student_id)
    );
END;
$function$;


-- 8. Single Invoice Generation SP (fixed to use exact fn_get_student_wallet_balance & auto-adjust cleanly)
CREATE OR REPLACE FUNCTION public.fn_create_student_fee_invoice(
    p_school_id uuid,
    p_student_id uuid,
    p_fee_type text,
    p_fee_plan text,
    p_academic_year text,
    p_amount numeric,
    p_due_date date,
    p_title text DEFAULT NULL::text,
    p_notes text DEFAULT NULL::text,
    p_user_id uuid DEFAULT NULL::uuid,
    p_user_name text DEFAULT 'Admin'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_seq INT := 0;
    v_inv_num TEXT;
    v_inv_id UUID;
    v_pay_token TEXT;
    v_title TEXT := COALESCE(NULLIF(TRIM(p_title), ''), p_fee_type || ' - ' || COALESCE(p_academic_year, '2026 - 2027'));
    v_advance_avail NUMERIC(12,2) := 0.0;
    v_deduct NUMERIC(12,2) := 0.0;
    v_balance NUMERIC(12,2) := ROUND(COALESCE(p_amount, 0.0), 2);
    v_status TEXT := 'Pending';
    v_notes TEXT := p_notes;
    v_receipt_num TEXT;
    v_pay_id UUID;
BEGIN
    SELECT COALESCE(
        MAX(NULLIF(regexp_replace(invoice_number, '^INV-[0-9]{4}-', ''), '')::INT),
        0
    ) + 1 INTO v_seq
    FROM public.student_fee_invoices
    WHERE school_id = p_school_id
      AND invoice_number ~ '^INV-[0-9]{4}-[0-9]+$';

    LOOP
        v_inv_num := 'INV-' || TO_CHAR(NOW(), 'YYYY') || '-' || LPAD(v_seq::TEXT, 5, '0');
        EXIT WHEN NOT EXISTS (
            SELECT 1 FROM public.student_fee_invoices
            WHERE school_id = p_school_id AND invoice_number = v_inv_num
        );
        v_seq := v_seq + 1;
    END LOOP;

    v_pay_token := 'pay_' || encode(gen_random_bytes(24), 'hex');
    v_advance_avail := public.fn_get_student_wallet_balance(p_school_id, p_student_id);

    IF v_advance_avail > 0 AND v_balance > 0 THEN
        v_deduct := LEAST(v_balance, v_advance_avail);
        v_balance := ROUND(v_balance - v_deduct, 2);
        v_status := CASE WHEN v_balance <= 0 THEN 'Paid' ELSE 'Partial' END;
        v_notes := TRIM(COALESCE(v_notes, '')) || CASE WHEN COALESCE(TRIM(v_notes), '') <> '' THEN ' ' ELSE '' END
            || '[Auto-adjusted ₹' || TO_CHAR(v_deduct, 'FM99,99,990.00') || ' from Student Wallet]';
    END IF;

    INSERT INTO public.student_fee_invoices (
        school_id, student_id, invoice_number, title, fee_type,
        fee_plan, academic_year, billing_date, due_date, subtotal,
        total_billed, paid_amount, balance_amount, status, notes, payment_token, payment_token_created_at
    ) VALUES (
        p_school_id, p_student_id, v_inv_num, v_title, p_fee_type,
        COALESCE(NULLIF(TRIM(p_fee_plan), ''), 'Monthly'), COALESCE(NULLIF(TRIM(p_academic_year), ''), '2026 - 2027'),
        CURRENT_DATE, p_due_date, p_amount,
        p_amount, v_deduct, v_balance, v_status, v_notes, v_pay_token, NOW()
    ) RETURNING id INTO v_inv_id;

    IF v_deduct > 0 THEN
        v_receipt_num := 'REC-ADV-' || TO_CHAR(NOW(), 'YYYY') || '-' || LPAD((FLOOR(RANDOM() * 90000 + 10000))::INT::TEXT, 5, '0');

        INSERT INTO public.student_fee_payments (
            school_id, student_id, invoice_id, receipt_number, amount_paid,
            payment_method, transaction_reference, payment_date, status, status_remarks, remarks, recorded_by
        ) VALUES (
            p_school_id, p_student_id, v_inv_id, v_receipt_num, v_deduct,
            'Advance Credit Wallet', 'ADV-NEW-INV-' || SUBSTRING(v_inv_id::TEXT, 1, 8),
            NOW(), 'SUCCESS', 'Auto-adjusted from Student Wallet on invoice generation',
            'Automatic Wallet deduction for invoice ' || v_inv_num, p_user_id
        ) RETURNING id INTO v_pay_id;

        INSERT INTO public.student_fee_audit_logs (
            school_id, student_id, entity_type, entity_id, action,
            description, old_status, new_status, amount, performed_by_id, performed_by_name
        ) VALUES (
            p_school_id, p_student_id, 'WALLET', v_pay_id, 'WALLET_AUTO_ADJUSTED',
            'Auto-applied ₹' || TO_CHAR(v_deduct, 'FM99,99,990.00') || ' from Student Wallet onto new invoice ' || v_inv_num,
            'Pending', v_status, v_deduct, p_user_id, p_user_name
        );
    END IF;

    INSERT INTO public.student_fee_audit_logs (
        school_id, student_id, entity_type, entity_id, action,
        description, old_status, new_status, amount, performed_by_id, performed_by_name
    ) VALUES (
        p_school_id, p_student_id, 'INVOICE', v_inv_id, 'INVOICE_GENERATED',
        'Generated invoice ' || v_inv_num || ' for ' || p_fee_type || ' of ₹' || TO_CHAR(p_amount, 'FM99,99,990.00')
        || CASE WHEN v_deduct > 0 THEN ' (Auto-adjusted ₹' || TO_CHAR(v_deduct, 'FM99,99,990.00') || ' via Student Wallet; net due ₹' || TO_CHAR(v_balance, 'FM99,99,990.00') || ')' ELSE '' END,
        NULL, v_status, p_amount, p_user_id, p_user_name
    );

    RETURN jsonb_build_object(
        'success', true,
        'message', 'Invoice generated successfully' || CASE WHEN v_deduct > 0 THEN ' and ₹' || TO_CHAR(v_deduct, 'FM99,99,990.00') || ' auto-adjusted from Wallet' ELSE '' END,
        'invoice_id', v_inv_id,
        'invoice_number', v_inv_num,
        'payment_token', v_pay_token,
        'advance_deducted', v_deduct,
        'balance_remaining', v_balance,
        'remaining_advance', public.fn_get_student_wallet_balance(p_school_id, p_student_id),
        'status', v_status
    );
END;
$function$;


-- 9. Bulk Invoicing V2 SP (updated to use fn_get_student_wallet_balance so Wallet decrements accurately)
CREATE OR REPLACE FUNCTION public.fn_bulk_generate_student_invoices_v2(
    p_school_id uuid,
    p_target_type text,
    p_target_class text,
    p_student_ids jsonb,
    p_fee_type text,
    p_fee_plan text,
    p_academic_year text,
    p_amount numeric,
    p_due_date date,
    p_title text,
    p_notes text DEFAULT NULL::text,
    p_user_id uuid DEFAULT NULL::uuid,
    p_user_name text DEFAULT 'Admin'::text,
    p_skip_duplicates boolean DEFAULT true,
    p_target_section text DEFAULT NULL::text,
    p_auto_deduct_advance boolean DEFAULT true,
    p_fee_structure_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_sid UUID;
    v_s_name TEXT;
    v_s_email TEXT;
    v_s_class TEXT;
    v_s_roll TEXT;
    v_s_adm TEXT;
    v_student_count INT := 0;
    v_invoices_created INT := 0;
    v_duplicates_skipped INT := 0;
    v_total_billed NUMERIC(12,2) := 0.0;
    v_total_advance_deducted NUMERIC(12,2) := 0.0;
    v_net_amount_due NUMERIC(12,2) := 0.0;
    v_fully_settled_count INT := 0;
    v_partial_settled_count INT := 0;
    v_pending_count INT := 0;
    v_student_advance NUMERIC(12,2) := 0.0;
    v_deduct_amount NUMERIC(12,2) := 0.0;
    v_paid NUMERIC(12,2) := 0.0;
    v_balance NUMERIC(12,2) := 0.0;
    v_status TEXT := 'Pending';
    v_inv_notes TEXT;
    v_seq INT := 0;
    v_inv_num TEXT;
    v_inv_id UUID;
    v_rec_num TEXT;
    v_pay_token TEXT;
    v_actor_name TEXT := COALESCE(p_user_name, 'Admin');
    v_actor_email TEXT := '';
    v_actor_role TEXT := 'admin';
    v_already_exists BOOLEAN;
    v_generated_invoices JSONB := '[]'::jsonb;
    v_clean_class TEXT := TRIM(COALESCE(p_target_class, ''));
    v_clean_sec TEXT := TRIM(COALESCE(p_target_section, ''));
    v_filter_section BOOLEAN := (v_clean_sec != '' AND v_clean_sec != 'All Sections' AND v_clean_sec != 'All');
BEGIN
    IF p_user_id IS NOT NULL THEN
        SELECT COALESCE(full_name, 'Admin'), COALESCE(email, ''), COALESCE(role, 'admin')
        INTO v_actor_name, v_actor_email, v_actor_role
        FROM public.profiles
        WHERE id = p_user_id;
    END IF;

    SELECT COALESCE(MAX(
        CASE
            WHEN invoice_number ~ '^INV-[0-9]{4}-[0-9]+$'
            THEN SUBSTRING(invoice_number FROM 10)::INT
            ELSE 0
        END
    ), 0) INTO v_seq
    FROM public.student_fee_invoices
    WHERE school_id = p_school_id;

    FOR v_sid, v_s_name, v_s_email, v_s_class, v_s_roll, v_s_adm IN
        SELECT
            p.id,
            p.full_name,
            COALESCE(p.email, ''),
            COALESCE(ac.name, p.class, ''),
            COALESCE(p.roll_number::text, '-'),
            COALESCE(p.admission_number, 'ADM-' || UPPER(SUBSTRING(p.id::text, 1, 6)))
        FROM public.profiles p
        LEFT JOIN public.student_class_assignments sca ON sca.student_id = p.id AND sca.school_id = p.school_id
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        WHERE p.school_id = p_school_id
          AND p.role = 'student'
          AND (
            p_target_type = 'ALL'
            OR (p_target_type = 'CLASS' AND (
                v_clean_class = '' OR v_clean_class IN ('All Classes', 'All')
                OR p.class = v_clean_class
                OR REPLACE(LOWER(COALESCE(p.class, '')), ' ', '') = REPLACE(LOWER(v_clean_class), ' ', '')
                OR ac.name = v_clean_class
                OR REPLACE(LOWER(COALESCE(ac.name, '')), ' ', '') = REPLACE(LOWER(v_clean_class), ' ', '')
                OR (
                    REGEXP_REPLACE(COALESCE(p.class, ''), '[^0-9]', '', 'g') <> ''
                    AND REGEXP_REPLACE(COALESCE(p.class, ''), '[^0-9]', '', 'g') = REGEXP_REPLACE(v_clean_class, '[^0-9]', '', 'g')
                )
            ))
            OR (p_target_type = 'INDIVIDUALS' AND (
                p_student_ids ? p.id::TEXT
            ))
          )
          AND (
            p_target_type IN ('ALL', 'INDIVIDUALS')
            OR NOT v_filter_section
            OR p.class ILIKE '%' || v_clean_sec || '%'
            OR EXISTS (
                SELECT 1
                FROM public.student_class_assignments sca_sec
                JOIN public.academic_sections sec ON sec.id = sca_sec.section_id
                WHERE sca_sec.student_id = p.id
                  AND (sec.name ILIKE v_clean_sec OR sec.code ILIKE v_clean_sec OR sec.name ILIKE '%' || v_clean_sec || '%')
            )
          )
        ORDER BY p.full_name ASC
    LOOP
        v_student_count := v_student_count + 1;

        IF p_skip_duplicates THEN
            SELECT EXISTS (
                SELECT 1 FROM public.student_fee_invoices
                WHERE student_id = v_sid
                  AND school_id = p_school_id
                  AND fee_type = p_fee_type
                  AND title = p_title
                  AND academic_year = p_academic_year
                  AND status != 'Cancelled'
            ) INTO v_already_exists;
        ELSE
            v_already_exists := FALSE;
        END IF;

        IF v_already_exists THEN
            v_duplicates_skipped := v_duplicates_skipped + 1;
        ELSE
            v_seq := v_seq + 1;
            v_inv_num := 'INV-' || TO_CHAR(NOW(), 'YYYY') || '-' || LPAD(v_seq::text, 5, '0');
            v_pay_token := 'pay_' || encode(gen_random_bytes(24), 'hex');

            v_student_advance := CASE WHEN p_auto_deduct_advance THEN public.fn_get_student_wallet_balance(p_school_id, v_sid) ELSE 0.0 END;
            v_deduct_amount := CASE WHEN v_student_advance > 0.0 THEN LEAST(p_amount, v_student_advance) ELSE 0.0 END;
            v_paid := v_deduct_amount;
            v_balance := ROUND(p_amount - v_deduct_amount, 2);

            v_status := CASE
                WHEN v_balance <= 0.0 THEN 'Paid'
                WHEN v_paid > 0.0 THEN 'Partial'
                ELSE 'Pending'
            END;

            v_inv_notes := COALESCE(p_notes, 'Bulk Invoiced by ' || v_actor_name);
            IF v_deduct_amount > 0 THEN
                v_inv_notes := v_inv_notes || ' [Auto-adjusted ₹' || TO_CHAR(v_deduct_amount, 'FM99,99,990.00') || ' from Student Wallet]';
            END IF;

            INSERT INTO public.student_fee_invoices (
                school_id, student_id, invoice_number, title, fee_type, fee_plan,
                academic_year, billing_date, due_date, subtotal, total_billed,
                paid_amount, balance_amount, status, notes, payment_token,
                payment_token_created_at, fee_structure_id, created_at, updated_at
            ) VALUES (
                p_school_id, v_sid, v_inv_num, p_title, p_fee_type, COALESCE(p_fee_plan, 'Monthly'),
                COALESCE(p_academic_year, '2026 - 2027'), CURRENT_DATE, p_due_date, p_amount, p_amount,
                v_paid, v_balance, v_status, v_inv_notes, v_pay_token,
                NOW(), p_fee_structure_id, NOW(), NOW()
            ) RETURNING id INTO v_inv_id;

            IF v_deduct_amount > 0 THEN
                v_rec_num := 'REC-ADV-' || TO_CHAR(NOW(), 'YYYY') || '-' || LPAD(ROUND(RANDOM() * 89999 + 10000)::INT::TEXT, 5, '0');

                INSERT INTO public.student_fee_payments (
                    school_id, student_id, invoice_id, receipt_number,
                    payment_date, payment_method, amount_paid, transaction_reference,
                    remarks, status, status_remarks, recorded_by, created_at, updated_at
                ) VALUES (
                    p_school_id, v_sid, v_inv_id, v_rec_num,
                    NOW(), 'Advance Credit Wallet', v_deduct_amount, 'ADV-WALLET-' || SUBSTRING(v_inv_id::text, 1, 8),
                    'Automatic Wallet adjustment against bulk invoice ' || v_inv_num, 'SUCCESS',
                    'Auto-adjusted from Student Wallet on bulk invoice generation', p_user_id, NOW(), NOW()
                );

                INSERT INTO public.student_fee_audit_logs (
                    school_id, student_id, entity_type, entity_id, action,
                    description, old_status, new_status, amount,
                    performed_by_id, performed_by_name, performed_by_email, performed_by_role
                ) VALUES (
                    p_school_id, v_sid, 'WALLET', v_inv_id, 'WALLET_AUTO_ADJUSTED',
                    'Auto-adjusted Student Wallet credit of ₹' || TO_CHAR(v_deduct_amount, 'FM99,99,990.00') || ' for invoice ' || v_inv_num,
                    'Pending', v_status, v_deduct_amount,
                    p_user_id, v_actor_name, v_actor_email, v_actor_role
                );
            END IF;

            INSERT INTO public.student_fee_audit_logs (
                school_id, student_id, entity_type, entity_id, action,
                description, old_status, new_status, amount,
                performed_by_id, performed_by_name, performed_by_email, performed_by_role
            ) VALUES (
                p_school_id, v_sid, 'INVOICE', v_inv_id, 'INVOICE_GENERATED',
                'Bulk generated invoice ' || v_inv_num || ' for ' || p_title || ' of ₹' || TO_CHAR(p_amount, 'FM99,99,990.00')
                || CASE WHEN v_deduct_amount > 0 THEN ' (Auto-adjusted ₹' || TO_CHAR(v_deduct_amount, 'FM99,99,990.00') || ' from Wallet; net due ₹' || TO_CHAR(v_balance, 'FM99,99,990.00') || ')' ELSE '' END,
                NULL, v_status, p_amount,
                p_user_id, v_actor_name, v_actor_email, v_actor_role
            );

            v_invoices_created := v_invoices_created + 1;
            v_total_billed := v_total_billed + p_amount;
            v_total_advance_deducted := v_total_advance_deducted + v_deduct_amount;
            v_net_amount_due := v_net_amount_due + v_balance;

            IF v_status = 'Paid' THEN
                v_fully_settled_count := v_fully_settled_count + 1;
            ELSIF v_status = 'Partial' THEN
                v_partial_settled_count := v_partial_settled_count + 1;
            ELSE
                v_pending_count := v_pending_count + 1;
            END IF;

            v_generated_invoices := v_generated_invoices || jsonb_build_array(
                jsonb_build_object(
                    'invoice_id', v_inv_id,
                    'invoice_number', v_inv_num,
                    'payment_token', v_pay_token,
                    'public_payment_url', '/pay/invoice/' || v_pay_token,
                    'student_id', v_sid,
                    'student_name', v_s_name,
                    'student_email', v_s_email,
                    'class_name', v_s_class,
                    'roll_number', v_s_roll,
                    'admission_number', v_s_adm,
                    'gross_amount', p_amount,
                    'advance_deducted', v_deduct_amount,
                    'net_payable', v_balance,
                    'remaining_advance', public.fn_get_student_wallet_balance(p_school_id, v_sid),
                    'due_date', p_due_date,
                    'status', v_status,
                    'fee_structure_id', p_fee_structure_id
                )
            );
        END IF;
    END LOOP;

    INSERT INTO public.student_fee_schedule_runs (
        school_id, rule_name, triggered_by, triggered_by_name, trigger_type,
        status, invoices_created, students_targeted, duplicates_skipped,
        total_amount_billed, advance_credits_applied, net_amount_due, target_section,
        billing_period, due_date, fee_structure_id, execution_notes, executed_at
    ) VALUES (
        p_school_id,
        'On-Demand Bulk Invoicing (' || COALESCE(p_target_class, p_target_type) || CASE WHEN v_filter_section THEN ' - ' || v_clean_sec ELSE '' END || ')',
        p_user_id, v_actor_name, 'BULK_EXECUTE',
        CASE WHEN v_invoices_created > 0 OR v_duplicates_skipped > 0 THEN 'SUCCESS' ELSE 'FAILED' END,
        v_invoices_created, v_student_count, v_duplicates_skipped,
        v_total_billed, v_total_advance_deducted, v_net_amount_due, v_clean_sec,
        TO_CHAR(CURRENT_DATE, 'FMMonth YYYY'), p_due_date, p_fee_structure_id,
        'Bulk generated ' || v_invoices_created || ' invoices (Gross ₹' || TO_CHAR(v_total_billed, 'FM99,99,990.00')
        || ', Wallet Adjusted ₹' || TO_CHAR(v_total_advance_deducted, 'FM99,99,990.00')
        || ', Net Due ₹' || TO_CHAR(v_net_amount_due, 'FM99,99,990.00')
        || '). Skipped ' || v_duplicates_skipped || ' duplicates.',
        NOW()
    );

    RETURN jsonb_build_object(
        'success', true,
        'invoices_created', v_invoices_created,
        'students_targeted', v_student_count,
        'duplicates_skipped', v_duplicates_skipped,
        'total_amount_billed', v_total_billed,
        'total_advance_credits_applied', v_total_advance_deducted,
        'net_amount_due', v_net_amount_due,
        'fully_settled_count', v_fully_settled_count,
        'partial_settled_count', v_partial_settled_count,
        'pending_count', v_pending_count,
        'target_section', v_clean_sec,
        'fee_structure_id', p_fee_structure_id,
        'generated_invoices', v_generated_invoices,
        'message', 'Generated ' || v_invoices_created || ' invoices (Gross ₹' || TO_CHAR(v_total_billed, 'FM99,99,990.00')
            || ', Wallet Adjusted ₹' || TO_CHAR(v_total_advance_deducted, 'FM99,99,990.00')
            || ', Net Due ₹' || TO_CHAR(v_net_amount_due, 'FM99,99,990.00')
            || '). Skipped ' || v_duplicates_skipped || ' duplicates.'
    );
END;
$function$;


-- 10. Scheduled Fee Rule SP (updated to use fn_get_student_wallet_balance)
CREATE OR REPLACE FUNCTION public.fn_execute_fee_schedule_rule(
    p_rule_id UUID,
    p_triggered_by UUID DEFAULT NULL,
    p_triggered_by_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_rule RECORD;
    v_sid UUID;
    v_s_name TEXT;
    v_s_email TEXT;
    v_s_class TEXT;
    v_s_roll TEXT;
    v_s_adm TEXT;
    v_student_count INT := 0;
    v_invoices_created INT := 0;
    v_duplicates_skipped INT := 0;
    v_total_billed NUMERIC(12,2) := 0.0;
    v_total_advance_deducted NUMERIC(12,2) := 0.0;
    v_net_amount_due NUMERIC(12,2) := 0.0;
    v_fully_settled_count INT := 0;
    v_student_advance NUMERIC(12,2) := 0.0;
    v_deduct_amount NUMERIC(12,2) := 0.0;
    v_paid NUMERIC(12,2) := 0.0;
    v_balance NUMERIC(12,2) := 0.0;
    v_status TEXT := 'Pending';
    v_inv_notes TEXT;
    v_due_date DATE;
    v_billing_period TEXT;
    v_title TEXT;
    v_next_run TIMESTAMPTZ;
    v_actor_name TEXT := COALESCE(p_triggered_by_name, 'Automated System Scheduler');
    v_actor_email TEXT := '';
    v_actor_role TEXT := 'System';
    v_trigger_type TEXT := CASE WHEN p_triggered_by IS NOT NULL THEN 'MANUAL_TRIGGER' ELSE 'SCHEDULED' END;
    v_month_name TEXT;
    v_year_name TEXT;
    v_quarter_name TEXT;
    v_seq INT := 0;
    v_inv_num TEXT;
    v_inv_id UUID;
    v_pay_token TEXT;
    v_rec_num TEXT;
    v_already_exists BOOLEAN;
    v_generated_invoices JSONB := '[]'::jsonb;
    v_clean_class TEXT;
    v_clean_sec TEXT;
    v_filter_section BOOLEAN;
BEGIN
    SELECT * INTO v_rule
    FROM public.student_fee_schedule_rules
    WHERE id = p_rule_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'message', 'Rule not found');
    END IF;

    v_clean_class := TRIM(COALESCE(v_rule.target_class, ''));
    v_clean_sec := TRIM(COALESCE(v_rule.target_section, ''));
    v_filter_section := (v_clean_sec != '' AND v_clean_sec != 'All Sections' AND v_clean_sec != 'All');

    IF p_triggered_by IS NOT NULL THEN
        SELECT COALESCE(full_name, 'Admin'), COALESCE(email, ''), COALESCE(role, 'admin')
        INTO v_actor_name, v_actor_email, v_actor_role
        FROM public.profiles
        WHERE id = p_triggered_by;
    END IF;

    IF v_rule.billing_period_target = 'NEXT_MONTH' THEN
        v_month_name := TO_CHAR(CURRENT_DATE + INTERVAL '1 month', 'FMMonth');
        v_year_name := TO_CHAR(CURRENT_DATE + INTERVAL '1 month', 'YYYY');
    ELSE
        v_month_name := TO_CHAR(CURRENT_DATE, 'FMMonth');
        v_year_name := TO_CHAR(CURRENT_DATE, 'YYYY');
    END IF;
    v_quarter_name := 'Q' || EXTRACT(QUARTER FROM CURRENT_DATE)::TEXT;
    v_billing_period := v_month_name || ' ' || v_year_name;

    v_title := v_rule.title_template;
    v_title := REPLACE(v_title, '{MONTH}', v_month_name);
    v_title := REPLACE(v_title, '{YEAR}', v_year_name);
    v_title := REPLACE(v_title, '{QUARTER}', v_quarter_name);
    v_title := REPLACE(v_title, '{CLASS}', COALESCE(v_rule.target_class, 'All'));
    v_title := REPLACE(v_title, '{SECTION}', COALESCE(v_rule.target_section, 'All'));

    v_due_date := CURRENT_DATE + (COALESCE(v_rule.due_days_offset, 10) || ' days')::INTERVAL;

    SELECT COALESCE(MAX(
        CASE
            WHEN invoice_number ~ '^INV-[0-9]{4}-[0-9]+$'
            THEN SUBSTRING(invoice_number FROM 10)::INT
            ELSE 0
        END
    ), 0) INTO v_seq
    FROM public.student_fee_invoices
    WHERE school_id = v_rule.school_id;

    FOR v_sid, v_s_name, v_s_email, v_s_class, v_s_roll, v_s_adm IN
        SELECT
            p.id, p.full_name, COALESCE(p.email, ''), COALESCE(p.class, ''),
            COALESCE(p.roll_number::text, '-'),
            COALESCE(p.admission_number, 'ADM-' || UPPER(SUBSTRING(p.id::text, 1, 6)))
        FROM public.profiles p
        WHERE p.school_id = v_rule.school_id
          AND p.role = 'student'
          AND (
            v_rule.target_type = 'ALL'
            OR (v_rule.target_type = 'CLASS' AND (
                v_clean_class = '' OR v_clean_class IN ('All Classes', 'All')
                OR p.class = v_clean_class
                OR REPLACE(LOWER(COALESCE(p.class, '')), ' ', '') = REPLACE(LOWER(v_clean_class), ' ', '')
                OR EXISTS (
                    SELECT 1
                    FROM public.student_class_assignments sca
                    JOIN public.academic_classes ac ON ac.id = sca.class_id
                    WHERE sca.student_id = p.id
                      AND (ac.name = v_clean_class OR REPLACE(LOWER(ac.name), ' ', '') = REPLACE(LOWER(v_clean_class), ' ', ''))
                )
            ))
            OR (v_rule.target_type = 'INDIVIDUALS' AND (v_rule.student_ids ? p.id::TEXT))
          )
          AND (
            NOT v_filter_section
            OR p.class ILIKE '%' || v_clean_sec || '%'
            OR EXISTS (
                SELECT 1
                FROM public.student_class_assignments sca
                JOIN public.academic_sections sec ON sec.id = sca.section_id
                WHERE sca.student_id = p.id
                  AND (sec.name ILIKE v_clean_sec OR sec.code ILIKE v_clean_sec OR sec.name ILIKE '%' || v_clean_sec || '%')
            )
          )
        ORDER BY p.full_name ASC
    LOOP
        v_student_count := v_student_count + 1;

        SELECT EXISTS (
            SELECT 1 FROM public.student_fee_invoices
            WHERE student_id = v_sid
              AND school_id = v_rule.school_id
              AND fee_type = v_rule.fee_type
              AND title = v_title
              AND academic_year = v_rule.academic_year
              AND status != 'Cancelled'
        ) INTO v_already_exists;

        IF v_already_exists THEN
            v_duplicates_skipped := v_duplicates_skipped + 1;
        ELSE
            v_student_advance := CASE WHEN COALESCE(v_rule.auto_deduct_advance_credit, TRUE)
                THEN public.fn_get_student_wallet_balance(v_rule.school_id, v_sid) ELSE 0.0 END;

            IF COALESCE(v_rule.auto_deduct_advance_credit, TRUE) AND v_student_advance > 0 THEN
                v_deduct_amount := LEAST(v_rule.amount, v_student_advance);
                v_balance := ROUND(v_rule.amount - v_deduct_amount, 2);
                v_paid := v_deduct_amount;
                v_status := CASE WHEN v_balance <= 0.0 THEN 'Paid' ELSE 'Partial' END;
                v_inv_notes := 'Auto-adjusted ₹' || TO_CHAR(v_deduct_amount, 'FM99,99,990.00')
                    || ' from Student Wallet. Net due: ₹' || TO_CHAR(v_balance, 'FM99,99,990.00')
                    || ' via recurring rule: ' || v_rule.rule_name;
            ELSE
                v_deduct_amount := 0.0;
                v_balance := v_rule.amount;
                v_paid := 0.0;
                v_status := 'Pending';
                v_inv_notes := COALESCE(v_rule.notes, 'Automated generation rule: ' || v_rule.rule_name);
            END IF;

            v_seq := v_seq + 1;
            v_inv_num := 'INV-' || TO_CHAR(NOW(), 'YYYY') || '-' || LPAD(v_seq::text, 5, '0');
            v_pay_token := 'pay_' || encode(gen_random_bytes(24), 'hex');

            INSERT INTO public.student_fee_invoices (
                school_id, student_id, invoice_number, title, fee_type, fee_plan,
                academic_year, billing_date, due_date, subtotal, total_billed,
                paid_amount, balance_amount, status, notes, schedule_rule_id,
                payment_token, payment_token_created_at, fee_structure_id,
                created_at, updated_at
            ) VALUES (
                v_rule.school_id, v_sid, v_inv_num, v_title, v_rule.fee_type, v_rule.fee_plan,
                v_rule.academic_year, CURRENT_DATE, v_due_date, v_rule.amount, v_rule.amount,
                v_paid, v_balance, v_status, v_inv_notes, v_rule.id,
                v_pay_token, NOW(), v_rule.fee_structure_id,
                NOW(), NOW()
            ) RETURNING id INTO v_inv_id;

            IF v_deduct_amount > 0 THEN
                v_rec_num := 'REC-WAL-' || TO_CHAR(CURRENT_DATE, 'YYYYMMDD') || '-' || LPAD(v_seq::text, 4, '0');

                INSERT INTO public.student_fee_payments (
                    school_id, student_id, invoice_id, receipt_number,
                    amount_paid, payment_method, payment_date, transaction_reference,
                    status, status_remarks, remarks, recorded_by, created_at, updated_at
                ) VALUES (
                    v_rule.school_id, v_sid, v_inv_id, v_rec_num,
                    v_deduct_amount, 'Advance Credit Wallet', NOW(), 'AUTO-WALLET-RULE',
                    'SUCCESS', 'Auto-adjusted from Student Wallet via rule',
                    'Auto-applied from Student Wallet via rule: ' || v_rule.rule_name,
                    p_triggered_by, NOW(), NOW()
                );
            END IF;

            INSERT INTO public.student_fee_audit_logs (
                school_id, student_id, entity_type, entity_id, action,
                description, old_status, new_status, amount,
                performed_by_id, performed_by_name, performed_by_email, performed_by_role
            ) VALUES (
                v_rule.school_id, v_sid, 'INVOICE', v_inv_id, 'INVOICE_GENERATED',
                'Generated invoice ' || v_inv_num || ' for ' || v_title || ' of ₹' || TO_CHAR(v_rule.amount, 'FM99,99,990.00')
                || CASE WHEN v_deduct_amount > 0 THEN ' (Auto-adjusted ₹' || TO_CHAR(v_deduct_amount, 'FM99,99,990.00') || ' from Wallet; net due: ₹' || TO_CHAR(v_balance, 'FM99,99,990.00') || ')' ELSE '' END
                || ' via rule: ' || v_rule.rule_name,
                NULL, v_status, v_rule.amount,
                p_triggered_by, v_actor_name, v_actor_email, v_actor_role
            );

            v_invoices_created := v_invoices_created + 1;
            v_total_billed := v_total_billed + v_rule.amount;
            v_total_advance_deducted := v_total_advance_deducted + v_deduct_amount;
            v_net_amount_due := v_net_amount_due + v_balance;

            IF v_status = 'Paid' THEN
                v_fully_settled_count := v_fully_settled_count + 1;
            END IF;

            v_generated_invoices := v_generated_invoices || jsonb_build_array(
                jsonb_build_object(
                    'invoice_id', v_inv_id,
                    'invoice_number', v_inv_num,
                    'payment_token', v_pay_token,
                    'public_payment_url', '/pay/invoice/' || v_pay_token,
                    'student_id', v_sid,
                    'student_name', v_s_name,
                    'student_email', v_s_email,
                    'class_name', v_s_class,
                    'roll_number', v_s_roll,
                    'admission_number', v_s_adm,
                    'gross_amount', v_rule.amount,
                    'advance_deducted', v_deduct_amount,
                    'net_payable', v_balance,
                    'remaining_advance', public.fn_get_student_wallet_balance(v_rule.school_id, v_sid),
                    'due_date', v_due_date,
                    'status', v_status,
                    'fee_structure_id', v_rule.fee_structure_id
                )
            );
        END IF;
    END LOOP;

    SELECT public.fn_calculate_next_fee_schedule_run(v_rule.frequency, v_rule.schedule_day_of_month, CURRENT_DATE)
    INTO v_next_run;

    INSERT INTO public.student_fee_schedule_runs (
        school_id, rule_id, rule_name, triggered_by, triggered_by_name,
        trigger_type, status, invoices_created, students_targeted,
        duplicates_skipped, total_amount_billed, advance_credits_applied,
        net_amount_due, target_section, fee_structure_id, billing_period, due_date,
        execution_notes, executed_at
    ) VALUES (
        v_rule.school_id, v_rule.id, v_rule.rule_name, p_triggered_by, v_actor_name,
        v_trigger_type,
        CASE WHEN v_invoices_created > 0 OR v_duplicates_skipped > 0 THEN 'SUCCESS' ELSE 'FAILED' END,
        v_invoices_created, v_student_count, v_duplicates_skipped,
        v_total_billed, v_total_advance_deducted, v_net_amount_due,
        v_clean_sec, v_rule.fee_structure_id, v_billing_period, v_due_date,
        'Generated ' || v_invoices_created || ' invoices (Gross ₹' || TO_CHAR(v_total_billed, 'FM99,99,990.00')
        || ', Wallet Adjusted ₹' || TO_CHAR(v_total_advance_deducted, 'FM99,99,990.00')
        || ', Net Due ₹' || TO_CHAR(v_net_amount_due, 'FM99,99,990.00')
        || '). Skipped ' || v_duplicates_skipped || ' duplicates.',
        NOW()
    );

    UPDATE public.student_fee_schedule_rules
    SET last_run_at = NOW(),
        next_run_at = v_next_run,
        total_runs = total_runs + 1,
        total_invoices_generated = total_invoices_generated + v_invoices_created,
        total_amount_generated = total_amount_generated + v_total_billed,
        updated_at = NOW()
    WHERE id = p_rule_id;

    RETURN jsonb_build_object(
        'success', true,
        'rule_id', v_rule.id,
        'rule_name', v_rule.rule_name,
        'invoices_created', v_invoices_created,
        'students_targeted', v_student_count,
        'duplicates_skipped', v_duplicates_skipped,
        'total_amount_billed', v_total_billed,
        'total_advance_credits_applied', v_total_advance_deducted,
        'net_amount_due', v_net_amount_due,
        'fully_settled_count', v_fully_settled_count,
        'due_date', v_due_date,
        'billing_period', v_billing_period,
        'next_run_at', v_next_run,
        'send_parent_email', v_rule.send_parent_email,
        'generated_invoices', v_generated_invoices,
        'message', 'Successfully generated ' || v_invoices_created || ' invoices for ' || v_rule.rule_name
    );
END;
$$;


-- 11. Student Fee Portal SP (exact Wallet + exact net real Total Paid + allow overpayment)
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
    v_unalloc_cash NUMERIC(14,2) := 0.0;
    v_wallet_used NUMERIC(14,2) := 0.0;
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
    SELECT id, full_name, email, phone, class, roll_number, admission_number, avatar_url
    INTO v_student_row
    FROM public.profiles
    WHERE id = p_student_id AND school_id = p_school_id;

    IF v_student_row.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'message', 'Student profile not found');
    END IF;

    SELECT
        COALESCE(ac.name, v_student_row.class, ''),
        COALESCE(asec.name, '')
    INTO v_class_name, v_section_name
    FROM (SELECT 1) d
    LEFT JOIN public.student_class_assignments sca
        ON sca.student_id = p_student_id AND sca.school_id = p_school_id
    LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
    LEFT JOIN public.academic_sections asec ON asec.id = sca.section_id
    ORDER BY (sca.status = 'ACTIVE') DESC NULLS LAST, sca.assigned_at DESC NULLS LAST
    LIMIT 1;

    v_class_name := COALESCE(NULLIF(TRIM(v_class_name), ''), COALESCE(v_student_row.class, 'Student'));
    SELECT COALESCE(name, 'EduSHAMIIT Academy') INTO v_school_name FROM public.schools WHERE id = p_school_id;

    v_use_year := (v_filter_year <> '' AND UPPER(v_filter_year) NOT IN ('ALL', 'ALL YEARS'));

    SELECT vpa, COALESCE(NULLIF(beneficiary_name, ''), v_school_name)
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
        'allow_advance_payments', TRUE,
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

    -- Exact Global Wallet Balance & Global Real Paid (without double counting internal wallet settlements)
    v_advance := public.fn_get_student_wallet_balance(p_school_id, p_student_id);

    SELECT
        COALESCE(SUM(pay.amount_paid) FILTER (
            WHERE pay.invoice_id IS NULL
              AND NOT public.fn_is_wallet_payment_method(pay.payment_method)
        ), 0.0),
        COALESCE(SUM(pay.amount_paid) FILTER (
            WHERE public.fn_is_wallet_payment_method(pay.payment_method)
        ), 0.0)
    INTO v_unalloc_cash, v_wallet_used
    FROM public.student_fee_payments pay
    WHERE pay.student_id = p_student_id
      AND pay.school_id = p_school_id
      AND UPPER(COALESCE(pay.status, 'SUCCESS')) IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS');

    SELECT
        COALESCE(SUM(i.total_billed), 0.0),
        GREATEST(0.0, COALESCE(SUM(i.paid_amount), 0.0) + v_unalloc_cash - v_wallet_used)
    INTO v_global_billed, v_global_paid
    FROM public.student_fee_invoices i
    WHERE i.student_id = p_student_id AND i.school_id = p_school_id
      AND COALESCE(i.status, '') <> 'Cancelled';

    -- Year-scoped KPI summary
    SELECT
        COALESCE(SUM(i.total_billed), 0.0),
        COALESCE(SUM(i.paid_amount), 0.0),
        COALESCE(SUM(i.balance_amount), 0.0),
        COALESCE(SUM(CASE WHEN i.balance_amount > 0 AND i.due_date < CURRENT_DATE THEN i.balance_amount ELSE 0.0 END), 0.0),
        COALESCE(SUM(i.concession_amount), 0.0),
        COALESCE(SUM(i.penalty_amount), 0.0),
        COUNT(*)::INT,
        COUNT(*) FILTER (WHERE (i.balance_amount <= 0 AND i.total_billed > 0) OR LOWER(COALESCE(i.status, '')) IN ('paid', 'overpaid'))::INT,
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

    IF v_total_billed = 0.0 AND v_total_paid = 0.0 AND v_advance = 0.0 THEN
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

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', pay.id,
                'invoice_id', pay.invoice_id,
                'invoice_number', COALESCE(inv.invoice_number, CASE WHEN pay.invoice_id IS NULL THEN 'WALLET-CREDIT' ELSE NULL END),
                'invoice_title', COALESCE(inv.title, CASE WHEN pay.invoice_id IS NULL THEN 'Student Wallet Advance Credit' ELSE NULL END),
                'fee_type', COALESCE(inv.fee_type, CASE WHEN pay.invoice_id IS NULL THEN 'Wallet Credit' ELSE 'Fee Payment' END),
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


-- 12. Admin Account Details SP (uses exact Wallet formula & net real paid)
CREATE OR REPLACE FUNCTION public.fn_student_fee_account_details(
    p_school_id UUID,
    p_student_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_student JSONB;
    v_invoices JSONB;
    v_payments JSONB;
    v_concessions JSONB;
    v_penalties JSONB;
    v_audit_logs JSONB;
    v_refunds JSONB;
    v_total_billed NUMERIC(12,2) := 0.0;
    v_total_paid NUMERIC(12,2) := 0.0;
    v_balance NUMERIC(12,2) := 0.0;
    v_advance NUMERIC(12,2) := 0.0;
    v_unalloc_cash NUMERIC(12,2) := 0.0;
    v_wallet_used NUMERIC(12,2) := 0.0;
    v_status TEXT := 'Pending';
BEGIN
    SELECT jsonb_build_object(
        'id', p.id,
        'name', p.full_name,
        'class_name', COALESCE(p.class, '10A'),
        'roll_number', COALESCE(p.roll_number::text, '-'),
        'admission_number', COALESCE(p.admission_number, ''),
        'email', p.email,
        'phone', p.phone,
        'avatar_url', p.avatar_url
    ) INTO v_student
    FROM public.profiles p
    WHERE p.id = p_student_id AND p.school_id = p_school_id;

    IF v_student IS NULL THEN
        RETURN jsonb_build_object('success', false, 'message', 'Student profile not found');
    END IF;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', i.id,
                'invoice_number', i.invoice_number,
                'title', i.title,
                'fee_type', i.fee_type,
                'fee_plan', i.fee_plan,
                'academic_year', i.academic_year,
                'billing_date', i.billing_date,
                'due_date', i.due_date,
                'subtotal', i.subtotal,
                'concession_amount', i.concession_amount,
                'penalty_amount', i.penalty_amount,
                'total_billed', i.total_billed,
                'paid_amount', i.paid_amount,
                'balance_amount', i.balance_amount,
                'status', i.status,
                'created_at', i.created_at
            ) ORDER BY i.created_at DESC
        ), '[]'::jsonb
    ) INTO v_invoices
    FROM public.student_fee_invoices i
    WHERE i.student_id = p_student_id AND i.school_id = p_school_id;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', pay.id,
                'receipt_number', pay.receipt_number,
                'amount_paid', pay.amount_paid,
                'payment_method', pay.payment_method,
                'transaction_reference', pay.transaction_reference,
                'status', pay.status,
                'remarks', pay.remarks,
                'created_at', pay.created_at
            ) ORDER BY pay.created_at DESC
        ), '[]'::jsonb
    ) INTO v_payments
    FROM public.student_fee_payments pay
    WHERE pay.student_id = p_student_id AND pay.school_id = p_school_id;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', c.id,
                'concession_type', c.concession_type,
                'amount', c.amount,
                'reason', c.reason,
                'created_at', c.created_at
            ) ORDER BY c.created_at DESC
        ), '[]'::jsonb
    ) INTO v_concessions
    FROM public.student_fee_concessions c
    WHERE c.student_id = p_student_id AND c.school_id = p_school_id;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', pen.id,
                'penalty_type', pen.penalty_type,
                'amount', pen.amount,
                'reason', pen.reason,
                'created_at', pen.created_at
            ) ORDER BY pen.created_at DESC
        ), '[]'::jsonb
    ) INTO v_penalties
    FROM public.student_fee_penalties pen
    WHERE pen.student_id = p_student_id AND pen.school_id = p_school_id;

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
    ) INTO v_refunds
    FROM public.student_fee_refunds r
    WHERE r.student_id = p_student_id AND r.school_id = p_school_id;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', a.id,
                'action', a.action,
                'description', a.description,
                'amount', a.amount,
                'performed_by_id', a.performed_by_id,
                'performed_by_name', COALESCE(NULLIF(p.full_name, ''), a.performed_by_name, 'System'),
                'performed_by_email', COALESCE(a.performed_by_email, p.email, ''),
                'performed_by_role', COALESCE(NULLIF(p.role, ''), a.performed_by_role, 'Staff'),
                'created_at', a.created_at
            ) ORDER BY a.created_at DESC
        ), '[]'::jsonb
    ) INTO v_audit_logs
    FROM public.student_fee_audit_logs a
    LEFT JOIN public.profiles p ON p.id = a.performed_by_id
    WHERE a.student_id = p_student_id AND a.school_id = p_school_id
    LIMIT 50;

    v_advance := public.fn_get_student_wallet_balance(p_school_id, p_student_id);

    SELECT
        COALESCE(SUM(pay.amount_paid) FILTER (
            WHERE pay.invoice_id IS NULL AND NOT public.fn_is_wallet_payment_method(pay.payment_method)
        ), 0.0),
        COALESCE(SUM(pay.amount_paid) FILTER (
            WHERE public.fn_is_wallet_payment_method(pay.payment_method)
        ), 0.0)
    INTO v_unalloc_cash, v_wallet_used
    FROM public.student_fee_payments pay
    WHERE pay.student_id = p_student_id AND pay.school_id = p_school_id
      AND UPPER(COALESCE(pay.status, 'SUCCESS')) IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS');

    SELECT
        COALESCE(SUM(i.total_billed), 0.0),
        GREATEST(0.0, COALESCE(SUM(i.paid_amount), 0.0) + v_unalloc_cash - v_wallet_used),
        COALESCE(SUM(i.balance_amount), 0.0)
    INTO v_total_billed, v_total_paid, v_balance
    FROM public.student_fee_invoices i
    WHERE i.student_id = p_student_id AND i.school_id = p_school_id
      AND COALESCE(i.status, '') <> 'Cancelled';

    IF v_total_billed = 0.0 AND v_total_paid = 0.0 AND v_advance = 0.0 THEN
        v_status := 'Unbilled';
    ELSIF v_advance > 0 AND v_balance <= 0 THEN
        v_status := 'Overpaid';
    ELSIF v_balance <= 0.0 AND v_total_billed > 0 THEN
        v_status := 'Paid';
    ELSIF v_total_paid > 0 THEN
        v_status := 'Partial';
    ELSIF EXISTS (SELECT 1 FROM public.student_fee_invoices WHERE student_id = p_student_id AND school_id = p_school_id AND due_date < CURRENT_DATE AND balance_amount > 0) THEN
        v_status := 'Overdue';
    ELSE
        v_status := 'Pending';
    END IF;

    v_student := v_student || jsonb_build_object(
        'total_billed', v_total_billed,
        'paid_amount', v_total_paid,
        'balance_amount', v_balance,
        'advance_amount', v_advance,
        'status', v_status
    );

    RETURN jsonb_build_object(
        'success', true,
        'student', v_student,
        'invoices', v_invoices,
        'payments', v_payments,
        'concessions', v_concessions,
        'penalties', v_penalties,
        'refunds', v_refunds,
        'audit_logs', v_audit_logs
    );
END;
$$;


-- 13. Admin Student Fee Roster, Dashboard KPIs, List Invoices & Verification Update SPs
CREATE OR REPLACE FUNCTION public.fn_student_fee_roster(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT '2026 - 2027',
    p_search TEXT DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'name',
    p_sort_order TEXT DEFAULT 'ASC',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_total_items INT := 0;
    v_total_pages INT := 1;
    v_offset INT := 0;
    v_students JSONB := '[]'::jsonb;
    v_clean_page INT := GREATEST(1, COALESCE(p_page, 1));
    v_clean_size INT := GREATEST(1, LEAST(100, COALESCE(p_page_size, 10)));
BEGIN
    v_offset := (v_clean_page - 1) * v_clean_size;

    WITH student_calc AS (
        SELECT
            p.id AS student_id,
            p.full_name AS student_name,
            COALESCE(p.email, '') AS student_email,
            COALESCE(p.phone, '') AS student_phone,
            COALESCE(NULLIF(p.class, ''), '10A') AS class_name,
            COALESCE(NULLIF(p.roll_number::text, ''), '-') AS roll_number,
            COALESCE(p.admission_number, 'ADM-' || UPPER(SUBSTRING(p.id::text, 1, 6))) AS admission_number,
            p.avatar_url,
            COALESCE(MAX(i.fee_plan), 'Monthly') AS fee_plan,
            COALESCE(SUM(i.total_billed), 0.0) AS total_billed,
            GREATEST(0.0,
                COALESCE(SUM(i.paid_amount), 0.0)
                + COALESCE((
                    SELECT SUM(pay.amount_paid)
                    FROM public.student_fee_payments pay
                    WHERE pay.student_id = p.id AND pay.school_id = p.school_id
                      AND pay.invoice_id IS NULL
                      AND NOT public.fn_is_wallet_payment_method(pay.payment_method)
                      AND UPPER(COALESCE(pay.status, 'SUCCESS')) IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS')
                ), 0.0)
                - COALESCE((
                    SELECT SUM(pay.amount_paid)
                    FROM public.student_fee_payments pay
                    WHERE pay.student_id = p.id AND pay.school_id = p.school_id
                      AND public.fn_is_wallet_payment_method(pay.payment_method)
                      AND UPPER(COALESCE(pay.status, 'SUCCESS')) IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS')
                ), 0.0)
            ) AS paid_amount,
            COALESCE(SUM(i.balance_amount), 0.0) AS balance_amount,
            public.fn_get_student_wallet_balance(p_school_id, p.id) AS advance_amount,
            MAX(i.due_date) AS max_due_date,
            MAX(i.id::text) AS latest_invoice_id,
            MAX(i.invoice_number) AS latest_invoice_number,
            COUNT(i.id) AS invoices_count
        FROM public.profiles p
        LEFT JOIN public.student_fee_invoices i
            ON p.id = i.student_id
           AND i.school_id = p.school_id
           AND COALESCE(i.status, '') <> 'Cancelled'
           AND (p_academic_year IS NULL OR p_academic_year = '' OR REPLACE(i.academic_year, ' ', '') = REPLACE(p_academic_year, ' ', ''))
        WHERE p.school_id = p_school_id
          AND p.role = 'student'
          AND (p_search IS NULL OR p_search = '' OR (
              p.full_name ILIKE '%' || p_search || '%' OR
              p.email ILIKE '%' || p_search || '%' OR
              p.roll_number::text ILIKE '%' || p_search || '%' OR
              p.admission_number ILIKE '%' || p_search || '%'
          ))
          AND (p_class_name IS NULL OR p_class_name IN ('All Classes', 'All', '') OR p.class = p_class_name)
        GROUP BY p.id, p.full_name, p.email, p.phone, p.class, p.roll_number, p.admission_number, p.avatar_url
    ),
    student_classified AS (
        SELECT
            sc.*,
            CASE
                WHEN sc.total_billed = 0.0 AND sc.paid_amount = 0.0 AND sc.advance_amount = 0.0 THEN 'Unbilled'
                WHEN sc.advance_amount > 0.0 AND sc.balance_amount <= 0.0 THEN 'Overpaid'
                WHEN sc.balance_amount <= 0.0 AND sc.total_billed > 0.0 THEN 'Paid'
                WHEN sc.max_due_date < CURRENT_DATE AND sc.balance_amount > 0.0 THEN 'Overdue'
                WHEN sc.paid_amount > 0.0 AND sc.balance_amount > 0.0 THEN 'Partial'
                ELSE 'Pending'
            END AS computed_status
        FROM student_calc sc
    ),
    filtered AS (
        SELECT * FROM student_classified
        WHERE (
            p_status IS NULL OR p_status IN ('All Status', 'All Fees', 'All', '')
            OR (LOWER(p_status) IN ('overpaid', 'over paid', 'advance', 'credit') AND (computed_status = 'Overpaid' OR advance_amount > 0))
            OR (LOWER(p_status) = 'paid' AND computed_status = 'Paid')
            OR (LOWER(p_status) = 'partial' AND computed_status = 'Partial')
            OR (LOWER(p_status) = 'pending' AND computed_status = 'Pending')
            OR (LOWER(p_status) = 'overdue' AND computed_status = 'Overdue')
            OR (LOWER(p_status) = 'unbilled' AND computed_status = 'Unbilled')
            OR (computed_status ILIKE p_status)
        )
    ),
    counted AS (
        SELECT COUNT(*) AS total_items FROM filtered
    ),
    sorted_page AS (
        SELECT *
        FROM filtered f
        ORDER BY
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'name' THEN f.student_name END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'name' THEN f.student_name END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'billed' THEN f.total_billed END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'billed' THEN f.total_billed END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'paid' THEN f.paid_amount END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'paid' THEN f.paid_amount END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'balance' THEN f.balance_amount END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'balance' THEN f.balance_amount END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'advance' THEN f.advance_amount END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'advance' THEN f.advance_amount END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'status' THEN f.computed_status END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'status' THEN f.computed_status END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'class' THEN f.class_name END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'class' THEN f.class_name END DESC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'ASC' AND LOWER(p_sort_by) = 'admission_number' THEN f.admission_number END ASC NULLS LAST,
            CASE WHEN UPPER(p_sort_order) = 'DESC' AND LOWER(p_sort_by) = 'admission_number' THEN f.admission_number END DESC NULLS LAST,
            f.student_name ASC
        LIMIT v_clean_size OFFSET v_offset
    )
    SELECT
        (SELECT total_items FROM counted),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'student_id', sp.student_id,
                    'student_name', sp.student_name,
                    'student_email', sp.student_email,
                    'student_phone', sp.student_phone,
                    'class_name', sp.class_name,
                    'roll_number', sp.roll_number,
                    'admission_number', sp.admission_number,
                    'avatar_url', sp.avatar_url,
                    'fee_plan', sp.fee_plan,
                    'total_billed', sp.total_billed,
                    'total_billed_formatted', '₹ ' || TO_CHAR(sp.total_billed, 'FM99,99,990.00'),
                    'paid_amount', sp.paid_amount,
                    'paid_amount_formatted', '₹ ' || TO_CHAR(sp.paid_amount, 'FM99,99,990.00'),
                    'balance_amount', sp.balance_amount,
                    'balance_amount_formatted', CASE WHEN sp.balance_amount = 0 THEN '₹ 0.00' ELSE '₹ ' || TO_CHAR(sp.balance_amount, 'FM99,99,990.00') END,
                    'advance_amount', sp.advance_amount,
                    'advance_amount_formatted', CASE WHEN sp.advance_amount = 0 THEN '₹ 0.00' ELSE '+₹ ' || TO_CHAR(sp.advance_amount, 'FM99,99,990.00') END,
                    'status', sp.computed_status,
                    'latest_invoice_id', sp.latest_invoice_id,
                    'latest_invoice_number', sp.latest_invoice_number,
                    'due_date', sp.max_due_date,
                    'invoices_count', sp.invoices_count
                )
            ), '[]'::jsonb
        )
    INTO v_total_items, v_students
    FROM sorted_page sp;

    v_total_items := COALESCE(v_total_items, 0);
    IF v_total_items > 0 THEN
        v_total_pages := CEIL(v_total_items::numeric / v_clean_size);
    ELSE
        v_total_pages := 1;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'students', v_students,
        'pagination', jsonb_build_object(
            'page', v_clean_page,
            'page_size', v_clean_size,
            'total_items', v_total_items,
            'total_pages', v_total_pages,
            'sort_by', p_sort_by,
            'sort_order', p_sort_order
        )
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_student_fee_dashboard_kpis(
    p_school_id UUID,
    p_academic_year TEXT DEFAULT '2026 - 2027',
    p_class_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_total_students INT := 0;
    v_total_billed NUMERIC(14,2) := 0.0;
    v_total_collected NUMERIC(14,2) := 0.0;
    v_pending_dues NUMERIC(14,2) := 0.0;
    v_overdue_amount NUMERIC(14,2) := 0.0;
    v_advance_amount NUMERIC(14,2) := 0.0;
    v_paid_count INT := 0;
    v_partial_count INT := 0;
    v_pending_count INT := 0;
    v_overdue_count INT := 0;
    v_overpaid_count INT := 0;
    v_unbilled_count INT := 0;
    v_structures_count INT := 0;
    v_invoices_count INT := 0;
    v_payments_count INT := 0;
    v_coll_rate NUMERIC(5,1) := 0.0;
BEGIN
    SELECT COUNT(*) INTO v_total_students
    FROM public.profiles
    WHERE school_id = p_school_id
      AND role = 'student'
      AND (p_class_name IS NULL OR p_class_name IN ('All Classes', 'All', '') OR class = p_class_name);

    WITH student_finances AS (
        SELECT
            p.id AS student_id,
            COALESCE(SUM(i.total_billed), 0.0) AS billed,
            GREATEST(0.0,
                COALESCE(SUM(i.paid_amount), 0.0)
                + COALESCE((
                    SELECT SUM(pay.amount_paid)
                    FROM public.student_fee_payments pay
                    WHERE pay.student_id = p.id AND pay.school_id = p.school_id
                      AND pay.invoice_id IS NULL
                      AND NOT public.fn_is_wallet_payment_method(pay.payment_method)
                      AND UPPER(COALESCE(pay.status, 'SUCCESS')) IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS')
                ), 0.0)
                - COALESCE((
                    SELECT SUM(pay.amount_paid)
                    FROM public.student_fee_payments pay
                    WHERE pay.student_id = p.id AND pay.school_id = p.school_id
                      AND public.fn_is_wallet_payment_method(pay.payment_method)
                      AND UPPER(COALESCE(pay.status, 'SUCCESS')) IN ('SUCCESS', 'COMPLETED', 'VERIFIED_SUCCESS')
                ), 0.0)
            ) AS paid,
            COALESCE(SUM(i.balance_amount), 0.0) AS balance,
            public.fn_get_student_wallet_balance(p_school_id, p.id) AS advance,
            MAX(i.due_date) AS max_due_date
        FROM public.profiles p
        LEFT JOIN public.student_fee_invoices i
            ON p.id = i.student_id
           AND i.school_id = p.school_id
           AND COALESCE(i.status, '') <> 'Cancelled'
           AND (p_academic_year IS NULL OR p_academic_year = '' OR REPLACE(i.academic_year, ' ', '') = REPLACE(p_academic_year, ' ', ''))
        WHERE p.school_id = p_school_id
          AND p.role = 'student'
          AND (p_class_name IS NULL OR p_class_name IN ('All Classes', 'All', '') OR p.class = p_class_name)
        GROUP BY p.id, p.school_id
    ),
    classified AS (
        SELECT
            student_id,
            billed,
            paid,
            balance,
            advance,
            CASE
                WHEN billed = 0.0 AND paid = 0.0 AND advance = 0.0 THEN 'Unbilled'
                WHEN advance > 0.0 AND balance <= 0.0 THEN 'Overpaid'
                WHEN balance <= 0.0 AND billed > 0.0 THEN 'Paid'
                WHEN max_due_date < CURRENT_DATE AND balance > 0.0 THEN 'Overdue'
                WHEN paid > 0.0 AND balance > 0.0 THEN 'Partial'
                ELSE 'Pending'
            END AS computed_status
        FROM student_finances
    )
    SELECT
        COALESCE(SUM(billed), 0.0),
        COALESCE(SUM(paid), 0.0),
        COALESCE(SUM(CASE WHEN computed_status IN ('Partial', 'Pending') THEN balance ELSE 0.0 END), 0.0),
        COALESCE(SUM(CASE WHEN computed_status = 'Overdue' THEN balance ELSE 0.0 END), 0.0),
        COALESCE(SUM(advance), 0.0),
        COUNT(CASE WHEN computed_status = 'Paid' THEN 1 END),
        COUNT(CASE WHEN computed_status = 'Partial' THEN 1 END),
        COUNT(CASE WHEN computed_status = 'Pending' THEN 1 END),
        COUNT(CASE WHEN computed_status = 'Overdue' THEN 1 END),
        COUNT(CASE WHEN computed_status = 'Overpaid' THEN 1 END),
        COUNT(CASE WHEN computed_status = 'Unbilled' THEN 1 END)
    INTO
        v_total_billed, v_total_collected, v_pending_dues, v_overdue_amount, v_advance_amount,
        v_paid_count, v_partial_count, v_pending_count, v_overdue_count, v_overpaid_count, v_unbilled_count
    FROM classified;

    SELECT COUNT(*) INTO v_structures_count FROM public.student_fee_structures WHERE school_id = p_school_id;

    SELECT COUNT(*) INTO v_invoices_count
    FROM public.student_fee_invoices inv
    JOIN public.profiles pr ON pr.id = inv.student_id AND pr.school_id = inv.school_id
    WHERE inv.school_id = p_school_id
      AND COALESCE(inv.status, '') <> 'Cancelled'
      AND (p_academic_year IS NULL OR p_academic_year = '' OR REPLACE(inv.academic_year, ' ', '') = REPLACE(p_academic_year, ' ', ''))
      AND (p_class_name IS NULL OR p_class_name IN ('All Classes', 'All', '') OR pr.class = p_class_name);

    SELECT COUNT(*) INTO v_payments_count
    FROM public.student_fee_payments pay
    JOIN public.profiles pr ON pr.id = pay.student_id AND pr.school_id = pay.school_id
    WHERE pay.school_id = p_school_id
      AND (p_class_name IS NULL OR p_class_name IN ('All Classes', 'All', '') OR pr.class = p_class_name);

    IF v_total_billed > 0 THEN
        v_coll_rate := ROUND((LEAST(v_total_collected, v_total_billed) / v_total_billed * 100)::numeric, 1);
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'kpis', jsonb_build_object(
            'total_billed', v_total_billed,
            'total_collected', v_total_collected,
            'pending_dues', v_pending_dues,
            'overdue_amount', v_overdue_amount,
            'advance_amount', v_advance_amount,
            'collection_rate', v_coll_rate,
            'collection_rate_formatted', v_coll_rate::text || '% Collection',
            'total_students', v_total_students,
            'paid_students_count', v_paid_count,
            'partial_students_count', v_partial_count,
            'pending_students_count', v_pending_count,
            'overdue_students_count', v_overdue_count,
            'overpaid_students_count', v_overpaid_count,
            'unbilled_students_count', v_unbilled_count,
            'fee_structures_count', v_structures_count,
            'invoices_count', v_invoices_count,
            'payments_count', v_payments_count
        )
    );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_list_all_student_invoices(
    p_school_id uuid,
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 15,
    p_sort_by text DEFAULT 'created_at',
    p_sort_order text DEFAULT 'DESC'
)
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
$function$;


-- 14. Admin Payment Verification SP: use VERIFIED_SUCCESS for payment_intents sync & handle overpayment cleanly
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

        IF v_pay.transaction_reference IS NOT NULL AND v_pay.transaction_reference <> '' THEN
            UPDATE public.payment_intents
            SET status = CASE
                    WHEN v_norm_status = 'SUCCESS' THEN 'VERIFIED_SUCCESS'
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
        'new_status', v_norm_status,
        'new_wallet_balance', public.fn_get_student_wallet_balance(p_school_id, v_pay.student_id)
    );
END;
$$;

COMMIT;
