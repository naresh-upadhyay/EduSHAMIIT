-- ============================================================================
-- 682_platform_billing_dunning_and_kpis_suite.sql
-- Forward-only migration: Enterprise SaaS Subscription & Billing KPIs,
-- Plan Clone/Delete/Toggle, Invoice Void/Overdue/Dunning Reminder SPs,
-- School Directory integration metrics & sample invoices/payments baseline.
-- ============================================================================

-- 1. Seed realistic initial invoices & payments ONLY if subscription_invoices is empty
DO $$
DECLARE
    v_s1 RECORD;
    v_s2 RECORD;
    v_s3 RECORD;
    v_inv1 UUID := gen_random_uuid();
    v_inv2 UUID := gen_random_uuid();
    v_inv3 UUID := gen_random_uuid();
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.subscription_invoices LIMIT 1) THEN
        SELECT ss.school_id, ss.id AS sub_id, ss.plan_id, COALESCE(sp.price_per_year, 11999) AS amt
        INTO v_s1
        FROM public.school_subscriptions ss
        LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
        ORDER BY ss.created_at ASC
        LIMIT 1;

        SELECT ss.school_id, ss.id AS sub_id, ss.plan_id, COALESCE(sp.price_per_month, 1199) AS amt
        INTO v_s2
        FROM public.school_subscriptions ss
        LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
        ORDER BY ss.created_at ASC
        LIMIT 1 OFFSET 1;

        SELECT ss.school_id, ss.id AS sub_id, ss.plan_id, COALESCE(sp.price_per_year, 4999) AS amt
        INTO v_s3
        FROM public.school_subscriptions ss
        LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
        ORDER BY ss.created_at ASC
        LIMIT 1 OFFSET 2;

        IF v_s1.school_id IS NOT NULL THEN
            INSERT INTO public.subscription_invoices (
                id, invoice_number, school_id, subscription_id, plan_id, billing_cycle,
                subtotal, tax_amount, discount_amount, total_amount, currency, status, due_date, paid_at, notes
            )
            VALUES (
                v_inv1, 'INV-2026-0101', v_s1.school_id, v_s1.sub_id, v_s1.plan_id, 'yearly',
                v_s1.amt, ROUND(v_s1.amt * 0.18, 2), 0, ROUND(v_s1.amt * 1.18, 2), 'INR', 'paid',
                NOW() - INTERVAL '25 days', NOW() - INTERVAL '27 days', 'Annual SaaS Subscription (Paid via Razorpay UPI)'
            );

            INSERT INTO public.subscription_payments (
                invoice_id, school_id, gateway, gateway_order_id, gateway_payment_id, idempotency_key,
                amount, currency, status, webhook_verified
            )
            VALUES (
                v_inv1, v_s1.school_id, 'razorpay', 'order_E2E_0101', 'pay_E2E_0101', 'seed:razorpay:0101',
                ROUND(v_s1.amt * 1.18, 2), 'INR', 'captured', TRUE
            );
        END IF;

        IF v_s2.school_id IS NOT NULL THEN
            INSERT INTO public.subscription_invoices (
                id, invoice_number, school_id, subscription_id, plan_id, billing_cycle,
                subtotal, tax_amount, discount_amount, total_amount, currency, status, due_date, notes
            )
            VALUES (
                v_inv2, 'INV-2026-0102', v_s2.school_id, v_s2.sub_id, v_s2.plan_id, 'monthly',
                v_s2.amt, ROUND(v_s2.amt * 0.18, 2), 0, ROUND(v_s2.amt * 1.18, 2), 'INR', 'issued',
                NOW() + INTERVAL '10 days', 'Monthly Renewal Invoice (GST 18% included)'
            );
        END IF;

        IF v_s3.school_id IS NOT NULL THEN
            INSERT INTO public.subscription_invoices (
                id, invoice_number, school_id, subscription_id, plan_id, billing_cycle,
                subtotal, tax_amount, discount_amount, total_amount, currency, status, due_date, notes
            )
            VALUES (
                v_inv3, 'INV-2026-0103', v_s3.school_id, v_s3.sub_id, v_s3.plan_id, 'yearly',
                v_s3.amt, ROUND(v_s3.amt * 0.18, 2), 0, ROUND(v_s3.amt * 1.18, 2), 'INR', 'overdue',
                NOW() - INTERVAL '5 days', 'Overdue Renewal — Dunning Notification Pending'
            );
        END IF;
    END IF;
END $$;

-- 2. Plan Lifecycle SPs (Clone, Delete, Toggle Active)
CREATE OR REPLACE FUNCTION public.fn_platform_clone_plan(
    p_plan_id UUID,
    p_new_code TEXT,
    p_new_name TEXT,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_src RECORD;
    v_new_id UUID := gen_random_uuid();
    v_code TEXT := LOWER(TRIM(COALESCE(p_new_code, '')));
BEGIN
    SELECT * INTO v_src FROM public.subscription_plans WHERE id = p_plan_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Source plan not found');
    END IF;
    IF v_code = '' THEN
        v_code := LOWER(v_src.code || '_copy_' || SUBSTRING(REPLACE(v_new_id::text, '-', '') FROM 1 FOR 4));
    END IF;
    IF EXISTS (SELECT 1 FROM public.subscription_plans WHERE LOWER(code) = v_code) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Plan code already exists');
    END IF;

    INSERT INTO public.subscription_plans (
        id, name, code, plan_type, description, price_per_month, price_per_year,
        discount_percent, offer_text, trial_days, grace_period_days,
        max_students, max_teachers, max_users, max_storage_mb, is_active, features, sort_order
    )
    VALUES (
        v_new_id,
        COALESCE(NULLIF(TRIM(p_new_name), ''), v_src.name || ' Copy'),
        v_code,
        v_src.plan_type,
        v_src.description,
        v_src.price_per_month,
        v_src.price_per_year,
        v_src.discount_percent,
        v_src.offer_text,
        v_src.trial_days,
        v_src.grace_period_days,
        v_src.max_students,
        v_src.max_teachers,
        v_src.max_users,
        v_src.max_storage_mb,
        TRUE,
        v_src.features,
        v_src.sort_order + 5
    );

    INSERT INTO public.subscription_plan_features (plan_id, feature_key, is_enabled, limit_value)
    SELECT v_new_id, feature_key, is_enabled, limit_value
    FROM public.subscription_plan_features
    WHERE plan_id = p_plan_id;

    RETURN jsonb_build_object('success', TRUE, 'plan_id', v_new_id, 'code', v_code);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_plan(p_plan_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_used_count INT := 0;
BEGIN
    SELECT COUNT(*) INTO v_used_count FROM public.school_subscriptions WHERE plan_id = p_plan_id;
    IF v_used_count > 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', format('Cannot delete plan assigned to %s school(s). Reassign or archive it instead.', v_used_count));
    END IF;

    DELETE FROM public.subscription_plans WHERE id = p_plan_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Plan not found');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'plan_id', p_plan_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_toggle_plan_status(
    p_plan_id UUID,
    p_is_active BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
BEGIN
    UPDATE public.subscription_plans
    SET is_active = COALESCE(p_is_active, NOT is_active),
        updated_at = NOW()
    WHERE id = p_plan_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Plan not found');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'plan_id', p_plan_id);
END;
$function$;

-- 3. Invoice Lifecycle Update & Dunning Reminder SPs
CREATE OR REPLACE FUNCTION public.fn_platform_update_invoice_status(
    p_invoice_id UUID,
    p_status TEXT,
    p_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_status TEXT := LOWER(TRIM(COALESCE(p_status, '')));
BEGIN
    IF v_status NOT IN ('draft', 'issued', 'paid', 'failed', 'void', 'refunded', 'overdue') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid invoice status');
    END IF;

    UPDATE public.subscription_invoices
    SET status = v_status,
        paid_at = CASE WHEN v_status = 'paid' THEN COALESCE(paid_at, NOW()) ELSE paid_at END,
        notes = COALESCE(NULLIF(TRIM(COALESCE(p_notes, '')), ''), notes),
        updated_at = NOW()
    WHERE id = p_invoice_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invoice not found');
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'invoice_id', p_invoice_id, 'status', v_status);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_send_invoice_dunning_reminder(
    p_invoice_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_inv RECORD;
BEGIN
    SELECT si.*, s.name AS school_name, COALESCE(s.owner_email, s.school_email) AS contact_email
    INTO v_inv
    FROM public.subscription_invoices si
    JOIN public.schools s ON s.id = si.school_id
    WHERE si.id = p_invoice_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invoice not found');
    END IF;

    INSERT INTO public.platform_notifications (
        title, message, category, severity, target_scope, target_school_ids, channels, status, sent_at, created_by
    )
    VALUES (
        format('Payment Reminder: %s (%s)', v_inv.invoice_number, v_inv.school_name),
        format('Dunning Notice: Invoice %s for INR %s (%s cycle) is due/overdue since %s. Please settle via Razorpay/UPI or bank transfer to avoid grace-period interruption.', v_inv.invoice_number, v_inv.total_amount, v_inv.billing_cycle, TO_CHAR(v_inv.due_date, 'YYYY-MM-DD')),
        'subscription',
        CASE WHEN LOWER(v_inv.status) = 'overdue' THEN 'critical' ELSE 'warning' END,
        'selected_schools',
        ARRAY[v_inv.school_id],
        ARRAY['in_app', 'email'],
        'sent',
        NOW(),
        p_actor_id
    );

    RETURN jsonb_build_object('success', TRUE, 'invoice_id', p_invoice_id, 'school_name', v_inv.school_name, 'contact_email', v_inv.contact_email);
END;
$function$;

-- 4. Upgrade fn_platform_list_subscriptions with Commercial MRR/ARR & Tenant Counts KPI
CREATE OR REPLACE FUNCTION public.fn_platform_list_subscriptions(
    p_search TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_plan_code TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_mrr NUMERIC := 0;
    v_active_cnt INT := 0;
    v_trial_cnt INT := 0;
    v_grace_cnt INT := 0;
    v_expiring_7d INT := 0;
    v_total_subs INT := 0;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE LOWER(ss.status) = 'active'),
        COUNT(*) FILTER (WHERE LOWER(ss.status) = 'trial'),
        COUNT(*) FILTER (WHERE LOWER(ss.status) = 'grace_period'),
        COUNT(*) FILTER (WHERE LOWER(ss.status) = 'trial' AND ss.trial_ends_at IS NOT NULL AND ss.trial_ends_at <= NOW() + INTERVAL '7 days'),
        COALESCE(ROUND(SUM(
            CASE
                WHEN LOWER(ss.status) = 'active' AND LOWER(ss.billing_cycle) = 'yearly' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_year, 0) / 12.0
                WHEN LOWER(ss.status) = 'active' AND LOWER(ss.billing_cycle) = 'monthly' THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_month, 0)
                ELSE 0
            END
        ), 2), 0)
    INTO v_total_subs, v_active_cnt, v_trial_cnt, v_grace_cnt, v_expiring_7d, v_mrr
    FROM public.school_subscriptions ss
    JOIN public.schools s ON s.id = ss.school_id AND s.deleted_at IS NULL
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id;

    RETURN jsonb_build_object(
        'kpis', jsonb_build_object(
            'mrr_inr', v_mrr,
            'arr_inr', ROUND(v_mrr * 12, 2),
            'total_subscriptions', v_total_subs,
            'active_count', v_active_cnt,
            'trial_count', v_trial_cnt,
            'grace_period_count', v_grace_cnt,
            'trials_expiring_7d', v_expiring_7d,
            'active_plans_count', (SELECT COUNT(*) FROM public.subscription_plans WHERE is_active = TRUE)
        ),
        'subscriptions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', ss.id,
                'school_id', s.id,
                'school_name', s.name,
                'school_code', s.school_code,
                'owner_email', s.owner_email,
                'plan_id', ss.plan_id,
                'plan_code', ss.plan_code,
                'plan_name', COALESCE(sp.name, INITCAP(ss.plan_code)),
                'billing_cycle', ss.billing_cycle,
                'status', ss.status,
                'unit_price', ss.unit_price,
                'currency', ss.currency,
                'trial_ends_at', ss.trial_ends_at,
                'current_period_start', ss.current_period_start,
                'current_period_end', ss.current_period_end,
                'grace_period_days', ss.grace_period_days,
                'grace_period_ends_at', ss.grace_period_ends_at,
                'auto_renew', ss.auto_renew,
                'max_students', COALESCE(sp.max_students, s.max_students, 500),
                'max_teachers', COALESCE(sp.max_teachers, 50),
                'students_count', (SELECT COUNT(*) FROM public.profiles p WHERE p.school_id = s.id AND LOWER(p.role) = 'student' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)),
                'open_invoices_count', (SELECT COUNT(*) FROM public.subscription_invoices si WHERE si.school_id = s.id AND LOWER(si.status) IN ('issued', 'overdue')),
                'updated_at', ss.updated_at
            ) ORDER BY ss.current_period_end ASC NULLS LAST)
            FROM public.school_subscriptions ss
            JOIN public.schools s ON s.id = ss.school_id AND s.deleted_at IS NULL
            LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
            WHERE (NULLIF(TRIM(p_search), '') IS NULL OR s.name ILIKE '%' || TRIM(p_search) || '%' OR COALESCE(s.school_code, '') ILIKE '%' || TRIM(p_search) || '%')
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(ss.status) = LOWER(p_status))
              AND (NULLIF(TRIM(p_plan_code), '') IS NULL OR LOWER(p_plan_code) = 'all' OR LOWER(ss.plan_code) = LOWER(p_plan_code))
        ), '[]'::jsonb),
        'plans', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', sp.id,
                'name', sp.name,
                'code', sp.code,
                'plan_type', sp.plan_type,
                'description', sp.description,
                'price_per_month', sp.price_per_month,
                'price_per_year', sp.price_per_year,
                'discount_percent', sp.discount_percent,
                'offer_text', sp.offer_text,
                'trial_days', sp.trial_days,
                'grace_period_days', sp.grace_period_days,
                'max_students', sp.max_students,
                'max_teachers', sp.max_teachers,
                'max_users', sp.max_users,
                'max_storage_mb', sp.max_storage_mb,
                'is_active', sp.is_active,
                'features', sp.features,
                'schools_count', (SELECT COUNT(*) FROM public.school_subscriptions ss JOIN public.schools s ON s.id = ss.school_id AND s.deleted_at IS NULL WHERE ss.plan_id = sp.id),
                'plan_features', COALESCE((
                    SELECT jsonb_agg(jsonb_build_object(
                        'feature_key', sf.feature_key,
                        'feature_name', sf.feature_name,
                        'category', sf.category,
                        'value_type', sf.value_type,
                        'is_enabled', COALESCE(spf.is_enabled, FALSE),
                        'limit_value', spf.limit_value
                    ) ORDER BY sf.display_order)
                    FROM public.subscription_features sf
                    LEFT JOIN public.subscription_plan_features spf ON spf.plan_id = sp.id AND spf.feature_key = sf.feature_key
                ), '[]'::jsonb)
            ) ORDER BY sp.sort_order, sp.price_per_month)
            FROM public.subscription_plans sp
        ), '[]'::jsonb),
        'features_catalog', COALESCE((
            SELECT jsonb_agg(row_to_json(sf) ORDER BY sf.display_order)
            FROM public.subscription_features sf
        ), '[]'::jsonb)
    );
END;
$function$;

-- 5. Upgrade fn_platform_list_billing with Financial Receivables KPIs & Plan Metadata
CREATE OR REPLACE FUNCTION public.fn_platform_list_billing(
    p_school_id UUID DEFAULT NULL,
    p_status TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $function$
    SELECT jsonb_build_object(
        'kpis', jsonb_build_object(
            'collected_inr', COALESCE((SELECT SUM(total_amount) FROM public.subscription_invoices WHERE LOWER(status) = 'paid' AND (p_school_id IS NULL OR school_id = p_school_id)), 0),
            'outstanding_inr', COALESCE((SELECT SUM(total_amount) FROM public.subscription_invoices WHERE LOWER(status) IN ('issued', 'overdue') AND (p_school_id IS NULL OR school_id = p_school_id)), 0),
            'overdue_inr', COALESCE((SELECT SUM(total_amount) FROM public.subscription_invoices WHERE LOWER(status) = 'overdue' AND (p_school_id IS NULL OR school_id = p_school_id)), 0),
            'paid_count', (SELECT COUNT(*) FROM public.subscription_invoices WHERE LOWER(status) = 'paid' AND (p_school_id IS NULL OR school_id = p_school_id)),
            'issued_count', (SELECT COUNT(*) FROM public.subscription_invoices WHERE LOWER(status) = 'issued' AND (p_school_id IS NULL OR school_id = p_school_id)),
            'overdue_count', (SELECT COUNT(*) FROM public.subscription_invoices WHERE LOWER(status) = 'overdue' AND (p_school_id IS NULL OR school_id = p_school_id)),
            'failed_payments_count', (SELECT COUNT(*) FROM public.subscription_payments WHERE LOWER(status) = 'failed' AND (p_school_id IS NULL OR school_id = p_school_id))
        ),
        'invoices', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', si.id,
                'invoice_number', si.invoice_number,
                'school_id', si.school_id,
                'school_name', s.name,
                'school_code', s.school_code,
                'plan_name', sp.name,
                'billing_cycle', si.billing_cycle,
                'subtotal', si.subtotal,
                'tax_amount', si.tax_amount,
                'discount_amount', si.discount_amount,
                'total_amount', si.total_amount,
                'currency', si.currency,
                'status', si.status,
                'due_date', si.due_date,
                'paid_at', si.paid_at,
                'notes', si.notes,
                'created_at', si.created_at
            ) ORDER BY si.created_at DESC)
            FROM public.subscription_invoices si
            JOIN public.schools s ON s.id = si.school_id
            LEFT JOIN public.subscription_plans sp ON sp.id = si.plan_id
            WHERE (p_school_id IS NULL OR si.school_id = p_school_id)
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(si.status) = LOWER(p_status))
        ), '[]'::jsonb),
        'payments', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', spay.id,
                'invoice_id', spay.invoice_id,
                'school_id', spay.school_id,
                'school_name', s.name,
                'gateway', spay.gateway,
                'gateway_order_id', spay.gateway_order_id,
                'gateway_payment_id', spay.gateway_payment_id,
                'idempotency_key', spay.idempotency_key,
                'amount', spay.amount,
                'currency', spay.currency,
                'status', spay.status,
                'webhook_verified', spay.webhook_verified,
                'failure_reason', spay.failure_reason,
                'created_at', spay.created_at
            ) ORDER BY spay.created_at DESC)
            FROM public.subscription_payments spay
            JOIN public.schools s ON s.id = spay.school_id
            WHERE (p_school_id IS NULL OR spay.school_id = p_school_id)
            LIMIT 100
        ), '[]'::jsonb)
    );
$function$;
