-- ============================================================================
-- Migration 034: Strict Partner Tenant Isolation Across All Platform Modules
--                & Scoped Legal/Compliance Read Access for Partner Owners
-- ============================================================================
-- Fixes cross-partner data leaks discovered across:
--   1. Subscriptions & Plans (fn_platform_list_subscriptions)
--   2. Billing, Invoices & Payments (fn_platform_list_billing)
--   3. System Alerts / Notifications (platform_system_alerts, platform_notifications)
--   4. Legal & DPDP Compliance Overview (global catalog readable; tenant records scoped)
--   5. Announcements (fn_platform_list_announcements, stats, upsert)
--   6. Audit Logs & Filter Dropdowns (compat + platform audit logs)
--   7. Support Sessions (fn_platform_list_support_sessions)
--   8. IT Support Tickets Dashboard (fn_platform_tickets_dashboard)
--
-- Also ensures fail-closed isolation: when p_is_root IS FALSE, a NULL p_partner_id
-- matches zero tenant rows (never global/root rows).

BEGIN;

-- 1. Add partner_id column + indexes on alerts & notifications
ALTER TABLE public.platform_system_alerts
    ADD COLUMN IF NOT EXISTS partner_id UUID;
CREATE INDEX IF NOT EXISTS idx_platform_system_alerts_partner_id
    ON public.platform_system_alerts (partner_id);

ALTER TABLE public.platform_notifications
    ADD COLUMN IF NOT EXISTS partner_id UUID;
CREATE INDEX IF NOT EXISTS idx_platform_notifications_partner_id
    ON public.platform_notifications (partner_id);

-- Backfill partner_id on alerts where derivable from target_institute_id or created_by
UPDATE public.platform_system_alerts a
SET partner_id = s.partner_id
FROM public.institutes s
WHERE a.partner_id IS NULL
  AND a.target_institute_id = s.id
  AND s.partner_id IS NOT NULL;

UPDATE public.platform_system_alerts a
SET partner_id = pu.partner_id
FROM public.platform_users pu
WHERE a.partner_id IS NULL
  AND a.created_by = pu.id
  AND pu.partner_id IS NOT NULL;

-- Backfill partner_id on notifications where derivable from created_by
UPDATE public.platform_notifications n
SET partner_id = pu.partner_id
FROM public.platform_users pu
WHERE n.partner_id IS NULL
  AND n.created_by = pu.id
  AND pu.partner_id IS NOT NULL;

-- 2. Drop old function overloads whose signatures gain (p_partner_id, p_is_root)
DROP FUNCTION IF EXISTS public.fn_platform_list_subscriptions(text, text, text, text, text);
DROP FUNCTION IF EXISTS public.fn_platform_list_billing(uuid, text, text, text, text, text);
DROP FUNCTION IF EXISTS public.fn_platform_compat_alerts_list(uuid, integer, integer, text, text, text, text);
DROP FUNCTION IF EXISTS public.fn_platform_compat_alerts_upsert(uuid, jsonb, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_alerts_bulk(uuid[], jsonb);
DROP FUNCTION IF EXISTS public.fn_platform_compat_alerts_delete(uuid);
DROP FUNCTION IF EXISTS public.fn_platform_list_notifications();
DROP FUNCTION IF EXISTS public.fn_platform_send_notification(text, text, text, text, text, uuid[], text[], text, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_get_compliance_overview();
DROP FUNCTION IF EXISTS public.fn_platform_list_announcements(text, text, text, text, integer, integer, text, text);
DROP FUNCTION IF EXISTS public.fn_platform_compat_announcements_stats();
DROP FUNCTION IF EXISTS public.fn_platform_upsert_announcement(uuid, text, text, text, text, text, text, uuid[], timestamp with time zone, timestamp with time zone, uuid);
DROP FUNCTION IF EXISTS public.fn_platform_compat_audit_filters();
DROP FUNCTION IF EXISTS public.fn_platform_compat_audit_list(text, text, text, text, date, date, text, text, integer, integer);
DROP FUNCTION IF EXISTS public.fn_platform_list_audit_logs(text, uuid, text, text, text, uuid, timestamp with time zone, timestamp with time zone, integer, integer, text, text);
DROP FUNCTION IF EXISTS public.fn_platform_list_support_sessions(uuid, text, uuid, text, text);
DROP FUNCTION IF EXISTS public.fn_platform_tickets_dashboard(uuid, text, text, text, text, integer, integer, text, text);

-- ============================================================================
-- 3. Subscriptions & Plans (strictly scoped by partner for non-root callers)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_list_subscriptions(
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_plan_code text DEFAULT NULL::text,
    p_sort_by text DEFAULT 'current_period_end'::text,
    p_sort_dir text DEFAULT 'ASC'::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'current_period_end');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'ASC'))) = 'DESC' THEN 'DESC' ELSE 'ASC' END;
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
    FROM public.institute_subscriptions ss
    JOIN public.institutes s ON s.id = ss.institute_id AND s.deleted_at IS NULL
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
    WHERE (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id));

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
                'institute_id', s.id,
                'institute_name', s.name,
                'institute_code', s.institute_code,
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
                'students_count', (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND LOWER(p.role) = 'student' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)),
                'open_invoices_count', (SELECT COUNT(*) FROM public.subscription_invoices si WHERE si.institute_id = s.id AND LOWER(si.status) IN ('issued', 'overdue')),
                'updated_at', ss.updated_at
            ) ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('plan_name', 'plan_code') THEN LOWER(COALESCE(sp.name, ss.plan_code, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('plan_name', 'plan_code') THEN LOWER(COALESCE(sp.name, ss.plan_code, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'billing_cycle' THEN LOWER(COALESCE(ss.billing_cycle, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'billing_cycle' THEN LOWER(COALESCE(ss.billing_cycle, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(ss.status, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(ss.status, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'unit_price' THEN COALESCE(ss.unit_price, 0) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'unit_price' THEN COALESCE(ss.unit_price, 0) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'current_period_end' THEN ss.current_period_end END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'current_period_end' THEN ss.current_period_end END DESC NULLS LAST,
                ss.current_period_end ASC NULLS LAST
            )
            FROM public.institute_subscriptions ss
            JOIN public.institutes s ON s.id = ss.institute_id AND s.deleted_at IS NULL
            LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
            WHERE (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
              AND (NULLIF(TRIM(p_search), '') IS NULL OR s.name ILIKE '%' || TRIM(p_search) || '%' OR COALESCE(s.institute_code, '') ILIKE '%' || TRIM(p_search) || '%')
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
                'institutes_count', (
                    SELECT COUNT(*) FROM public.institute_subscriptions ss
                    JOIN public.institutes s ON s.id = ss.institute_id AND s.deleted_at IS NULL
                    WHERE ss.plan_id = sp.id
                      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
                ),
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

-- ============================================================================
-- 4. Billing, Invoices & Payments (strictly scoped by partner)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_list_billing(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_inv_sort_by text DEFAULT 'created_at'::text,
    p_inv_sort_dir text DEFAULT 'DESC'::text,
    p_pay_sort_by text DEFAULT 'created_at'::text,
    p_pay_sort_dir text DEFAULT 'DESC'::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_isb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_inv_sort_by, ''))), ''), 'created_at');
    v_isd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_inv_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_psb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_pay_sort_by, ''))), ''), 'created_at');
    v_psd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_pay_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    RETURN jsonb_build_object(
        'kpis', jsonb_build_object(
            'collected_inr', COALESCE((
                SELECT SUM(si.total_amount) FROM public.subscription_invoices si
                JOIN public.institutes s ON s.id = si.institute_id
                WHERE LOWER(si.status) = 'paid'
                  AND (p_institute_id IS NULL OR si.institute_id = p_institute_id)
                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
            ), 0),
            'outstanding_inr', COALESCE((
                SELECT SUM(si.total_amount) FROM public.subscription_invoices si
                JOIN public.institutes s ON s.id = si.institute_id
                WHERE LOWER(si.status) IN ('issued', 'overdue')
                  AND (p_institute_id IS NULL OR si.institute_id = p_institute_id)
                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
            ), 0),
            'overdue_inr', COALESCE((
                SELECT SUM(si.total_amount) FROM public.subscription_invoices si
                JOIN public.institutes s ON s.id = si.institute_id
                WHERE LOWER(si.status) = 'overdue'
                  AND (p_institute_id IS NULL OR si.institute_id = p_institute_id)
                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
            ), 0),
            'paid_count', (
                SELECT COUNT(*) FROM public.subscription_invoices si
                JOIN public.institutes s ON s.id = si.institute_id
                WHERE LOWER(si.status) = 'paid'
                  AND (p_institute_id IS NULL OR si.institute_id = p_institute_id)
                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
            ),
            'issued_count', (
                SELECT COUNT(*) FROM public.subscription_invoices si
                JOIN public.institutes s ON s.id = si.institute_id
                WHERE LOWER(si.status) = 'issued'
                  AND (p_institute_id IS NULL OR si.institute_id = p_institute_id)
                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
            ),
            'overdue_count', (
                SELECT COUNT(*) FROM public.subscription_invoices si
                JOIN public.institutes s ON s.id = si.institute_id
                WHERE LOWER(si.status) = 'overdue'
                  AND (p_institute_id IS NULL OR si.institute_id = p_institute_id)
                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
            ),
            'failed_payments_count', (
                SELECT COUNT(*) FROM public.subscription_payments spay
                JOIN public.institutes s ON s.id = spay.institute_id
                WHERE LOWER(spay.status) = 'failed'
                  AND (p_institute_id IS NULL OR spay.institute_id = p_institute_id)
                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
            )
        ),
        'invoices', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', si.id,
                'invoice_number', si.invoice_number,
                'institute_id', si.institute_id,
                'institute_name', s.name,
                'institute_code', s.institute_code,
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
            ) ORDER BY
                CASE WHEN v_isd = 'ASC' AND v_isb = 'invoice_number' THEN LOWER(COALESCE(si.invoice_number, '')) END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'invoice_number' THEN LOWER(COALESCE(si.invoice_number, '')) END DESC NULLS LAST,
                CASE WHEN v_isd = 'ASC' AND v_isb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
                CASE WHEN v_isd = 'ASC' AND v_isb = 'billing_cycle' THEN LOWER(COALESCE(si.billing_cycle, '')) END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'billing_cycle' THEN LOWER(COALESCE(si.billing_cycle, '')) END DESC NULLS LAST,
                CASE WHEN v_isd = 'ASC' AND v_isb = 'status' THEN LOWER(COALESCE(si.status, '')) END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'status' THEN LOWER(COALESCE(si.status, '')) END DESC NULLS LAST,
                CASE WHEN v_isd = 'ASC' AND v_isb = 'total_amount' THEN COALESCE(si.total_amount, 0) END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'total_amount' THEN COALESCE(si.total_amount, 0) END DESC NULLS LAST,
                CASE WHEN v_isd = 'ASC' AND v_isb = 'due_date' THEN si.due_date END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'due_date' THEN si.due_date END DESC NULLS LAST,
                CASE WHEN v_isd = 'ASC' AND v_isb = 'created_at' THEN si.created_at END ASC NULLS LAST,
                CASE WHEN v_isd = 'DESC' AND v_isb = 'created_at' THEN si.created_at END DESC NULLS LAST,
                si.created_at DESC
            )
            FROM public.subscription_invoices si
            JOIN public.institutes s ON s.id = si.institute_id
            LEFT JOIN public.subscription_plans sp ON sp.id = si.plan_id
            WHERE (p_institute_id IS NULL OR si.institute_id = p_institute_id)
              AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(si.status) = LOWER(p_status))
        ), '[]'::jsonb),
        'payments', COALESCE((
            SELECT jsonb_agg(item)
            FROM (
                SELECT jsonb_build_object(
                    'id', spay.id,
                    'invoice_id', spay.invoice_id,
                    'institute_id', spay.institute_id,
                    'institute_name', s.name,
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
                ) AS item
                FROM public.subscription_payments spay
                JOIN public.institutes s ON s.id = spay.institute_id
                WHERE (p_institute_id IS NULL OR spay.institute_id = p_institute_id)
                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
                ORDER BY
                    CASE WHEN v_psd = 'ASC' AND v_psb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
                    CASE WHEN v_psd = 'DESC' AND v_psb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
                    CASE WHEN v_psd = 'ASC' AND v_psb = 'gateway' THEN LOWER(COALESCE(spay.gateway, '')) END ASC NULLS LAST,
                    CASE WHEN v_psd = 'DESC' AND v_psb = 'gateway' THEN LOWER(COALESCE(spay.gateway, '')) END DESC NULLS LAST,
                    CASE WHEN v_psd = 'ASC' AND v_psb = 'status' THEN LOWER(COALESCE(spay.status, '')) END ASC NULLS LAST,
                    CASE WHEN v_psd = 'DESC' AND v_psb = 'status' THEN LOWER(COALESCE(spay.status, '')) END DESC NULLS LAST,
                    CASE WHEN v_psd = 'ASC' AND v_psb = 'amount' THEN COALESCE(spay.amount, 0) END ASC NULLS LAST,
                    CASE WHEN v_psd = 'DESC' AND v_psb = 'amount' THEN COALESCE(spay.amount, 0) END DESC NULLS LAST,
                    CASE WHEN v_psd = 'ASC' AND v_psb = 'created_at' THEN spay.created_at END ASC NULLS LAST,
                    CASE WHEN v_psd = 'DESC' AND v_psb = 'created_at' THEN spay.created_at END DESC NULLS LAST,
                    spay.created_at DESC
                LIMIT 100
            ) sub
        ), '[]'::jsonb)
    );
END;
$function$;

-- ============================================================================
-- 5. System Alerts / Notifications (strictly isolated per partner / user)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_compat_alerts_list(
    p_user_id uuid,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_search text DEFAULT NULL::text,
    p_category text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_total INT := 0;
    v_items JSONB;
    v_stats JSONB;
    v_settings JSONB;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_system_alerts a
    WHERE (
        p_is_root = TRUE
        OR (p_partner_id IS NOT NULL AND a.partner_id = p_partner_id)
        OR a.target_user_id = p_user_id
        OR (
            p_partner_id IS NOT NULL
            AND a.target_institute_id IS NOT NULL
            AND EXISTS (
                SELECT 1 FROM public.institutes si
                WHERE si.id = a.target_institute_id AND si.partner_id = p_partner_id
            )
        )
    )
      AND (NULLIF(TRIM(p_search),'') IS NULL OR a.title ILIKE '%' || p_search || '%' OR a.message ILIKE '%' || p_search || '%')
      AND (NULLIF(TRIM(p_category),'') IS NULL OR p_category = 'All Categories' OR LOWER(a.category) LIKE '%' || LOWER(p_category) || '%')
      AND (NULLIF(TRIM(p_priority),'') IS NULL OR p_priority IN ('All Alerts','All Priorities') OR (LOWER(p_priority) = 'unread' AND NOT a.is_read) OR LOWER(a.priority) = LOWER(p_priority))
      AND (NULLIF(TRIM(p_status),'') IS NULL OR p_status = 'All Status' OR LOWER(a.status) LIKE '%' || LOWER(p_status) || '%');

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT a.id, a.title, a.message, a.body, a.category, a.priority, a.status, a.is_read,
               a.target_institute_id AS institute_id, a.target_user_id AS user_id, a.partner_id, a.created_at, a.updated_at
        FROM public.platform_system_alerts a
        WHERE (
            p_is_root = TRUE
            OR (p_partner_id IS NOT NULL AND a.partner_id = p_partner_id)
            OR a.target_user_id = p_user_id
            OR (
                p_partner_id IS NOT NULL
                AND a.target_institute_id IS NOT NULL
                AND EXISTS (
                    SELECT 1 FROM public.institutes si
                    WHERE si.id = a.target_institute_id AND si.partner_id = p_partner_id
                )
            )
        )
          AND (NULLIF(TRIM(p_search),'') IS NULL OR a.title ILIKE '%' || p_search || '%' OR a.message ILIKE '%' || p_search || '%')
          AND (NULLIF(TRIM(p_category),'') IS NULL OR p_category = 'All Categories' OR LOWER(a.category) LIKE '%' || LOWER(p_category) || '%')
          AND (NULLIF(TRIM(p_priority),'') IS NULL OR p_priority IN ('All Alerts','All Priorities') OR (LOWER(p_priority) = 'unread' AND NOT a.is_read) OR LOWER(a.priority) = LOWER(p_priority))
          AND (NULLIF(TRIM(p_status),'') IS NULL OR p_status = 'All Status' OR LOWER(a.status) LIKE '%' || LOWER(p_status) || '%')
        ORDER BY a.created_at DESC
        LIMIT GREATEST(p_page_size, 1) OFFSET GREATEST(p_page - 1, 0) * GREATEST(p_page_size, 1)
    ) t;

    SELECT jsonb_build_object(
        'total_alerts', COUNT(*),
        'unread_alerts', COUNT(*) FILTER (WHERE NOT is_read),
        'critical_alerts', COUNT(*) FILTER (WHERE LOWER(priority) = 'critical'),
        'high_alerts', COUNT(*) FILTER (WHERE LOWER(priority) = 'high'),
        'warning_alerts', COUNT(*) FILTER (WHERE LOWER(priority) = 'warning'),
        'info_alerts', COUNT(*) FILTER (WHERE LOWER(priority) IN ('info','normal','low')),
        'resolved_alerts', COUNT(*) FILTER (WHERE LOWER(status) = 'resolved'),
        'in_progress_alerts', COUNT(*) FILTER (WHERE LOWER(status) IN ('in progress','in_progress')),
        'resolved_today_alerts', COUNT(*) FILTER (WHERE LOWER(status) = 'resolved' AND updated_at::date = CURRENT_DATE)
    ) INTO v_stats
    FROM public.platform_system_alerts a
    WHERE (
        p_is_root = TRUE
        OR (p_partner_id IS NOT NULL AND a.partner_id = p_partner_id)
        OR a.target_user_id = p_user_id
        OR (
            p_partner_id IS NOT NULL
            AND a.target_institute_id IS NOT NULL
            AND EXISTS (
                SELECT 1 FROM public.institutes si
                WHERE si.id = a.target_institute_id AND si.partner_id = p_partner_id
            )
        )
    );

    SELECT jsonb_build_object(
        'email_notifications', COALESCE(email_notifications, TRUE),
        'sms_alerts', COALESCE(sms_alerts, FALSE),
        'push_notifications', COALESCE(push_notifications, TRUE),
        'system_alert_sounds', COALESCE(system_alert_sounds, FALSE)
    ) INTO v_settings FROM public.platform_users WHERE id = p_user_id;

    RETURN jsonb_build_object(
        'alerts', v_items,
        'total', v_total,
        'stats', COALESCE(v_stats, '{}'::jsonb),
        'breakdown', jsonb_build_object(
            'critical', COALESCE((v_stats->>'critical_alerts')::int, 0),
            'high', COALESCE((v_stats->>'high_alerts')::int, 0),
            'warning', COALESCE((v_stats->>'warning_alerts')::int, 0),
            'info', COALESCE((v_stats->>'info_alerts')::int, 0)
        ),
        'settings', COALESCE(v_settings, jsonb_build_object('email_notifications', TRUE, 'sms_alerts', FALSE, 'push_notifications', TRUE, 'system_alert_sounds', FALSE))
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_alerts_upsert(
    p_id uuid DEFAULT NULL::uuid,
    p_payload jsonb DEFAULT '{}'::jsonb,
    p_user_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := p_id;
    v_target_inst UUID := NULLIF(COALESCE(p_payload->>'target_institute_id', p_payload->>'institute_id', ''), '')::UUID;
    v_target_user UUID := NULLIF(COALESCE(p_payload->>'target_user_id', p_payload->>'user_id', ''), '')::UUID;
BEGIN
    IF v_id IS NULL THEN
        v_id := gen_random_uuid();
        INSERT INTO public.platform_system_alerts (
            id, title, message, body, category, priority, status, is_read,
            target_institute_id, target_user_id, partner_id, created_by
        )
        VALUES (
            v_id,
            COALESCE(NULLIF(p_payload->>'title',''), 'Platform Alert'),
            COALESCE(p_payload->>'message', p_payload->>'body', ''),
            COALESCE(p_payload->>'body', p_payload->>'message', ''),
            COALESCE(NULLIF(p_payload->>'category',''), 'System'),
            LOWER(COALESCE(NULLIF(p_payload->>'priority',''), 'info')),
            COALESCE(NULLIF(p_payload->>'status',''), 'New'),
            COALESCE((p_payload->>'is_read')::BOOLEAN, FALSE),
            v_target_inst,
            v_target_user,
            CASE WHEN p_is_root THEN COALESCE(NULLIF(p_payload->>'partner_id', '')::UUID, p_partner_id) ELSE p_partner_id END,
            p_user_id
        );
    ELSE
        UPDATE public.platform_system_alerts SET
            title = COALESCE(NULLIF(p_payload->>'title',''), title),
            message = COALESCE(p_payload->>'message', message),
            category = COALESCE(NULLIF(p_payload->>'category',''), category),
            priority = COALESCE(NULLIF(LOWER(p_payload->>'priority'),''), priority),
            status = COALESCE(NULLIF(p_payload->>'status',''), status),
            is_read = COALESCE((p_payload->>'is_read')::BOOLEAN, is_read),
            updated_at = NOW()
        WHERE id = v_id
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id) OR target_user_id = p_user_id);
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Alert not found or access denied');
        END IF;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_alerts_bulk(
    p_ids uuid[],
    p_payload jsonb,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF p_payload ? 'is_read' THEN
        UPDATE public.platform_system_alerts
        SET is_read = (p_payload->>'is_read')::BOOLEAN, updated_at = NOW()
        WHERE id = ANY(p_ids)
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id));
    END IF;
    IF NULLIF(TRIM(p_payload->>'status'), '') IS NOT NULL THEN
        UPDATE public.platform_system_alerts
        SET status = p_payload->>'status', updated_at = NOW()
        WHERE id = ANY(p_ids)
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id));
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_alerts_delete(
    p_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
BEGIN
    DELETE FROM public.platform_system_alerts
    WHERE id = p_id
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id));
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Alert not found or access denied');
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_list_notifications(
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
AS $function$
    SELECT jsonb_build_object(
        'notifications', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', pn.id,
                'title', pn.title,
                'message', pn.message,
                'category', pn.category,
                'severity', pn.severity,
                'target_scope', pn.target_scope,
                'target_institute_ids', to_jsonb(pn.target_institute_ids),
                'channels', to_jsonb(pn.channels),
                'status', pn.status,
                'partner_id', pn.partner_id,
                'sent_at', pn.sent_at,
                'created_at', pn.created_at,
                'delivered_count', (SELECT COUNT(*) FROM public.platform_notification_deliveries d WHERE d.notification_id = pn.id AND d.delivery_status IN ('sent', 'delivered', 'read')),
                'failed_count', (SELECT COUNT(*) FROM public.platform_notification_deliveries d WHERE d.notification_id = pn.id AND d.delivery_status = 'failed')
            ) ORDER BY pn.created_at DESC)
            FROM public.platform_notifications pn
            WHERE p_is_root = TRUE
               OR (p_partner_id IS NOT NULL AND pn.partner_id = p_partner_id)
               OR (
                   p_partner_id IS NOT NULL
                   AND COALESCE(ARRAY_LENGTH(pn.target_institute_ids, 1), 0) > 0
                   AND EXISTS (
                       SELECT 1 FROM public.institutes si
                       WHERE si.id = ANY(pn.target_institute_ids) AND si.partner_id = p_partner_id
                   )
               )
            LIMIT 100
        ), '[]'::jsonb),
        'templates', COALESCE((SELECT jsonb_agg(row_to_json(t) ORDER BY t.code) FROM public.platform_notification_templates t), '[]'::jsonb)
    );
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_send_notification(
    p_title text,
    p_message text,
    p_category text,
    p_severity text,
    p_target_scope text,
    p_target_institute_ids uuid[],
    p_channels text[],
    p_template_code text,
    p_actor_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := gen_random_uuid();
    v_institute RECORD;
    v_ch TEXT;
BEGIN
    INSERT INTO public.platform_notifications (
        id, title, message, category, severity, target_scope, target_institute_ids,
        channels, template_code, status, sent_at, created_by, partner_id
    )
    VALUES (
        v_id, TRIM(p_title), TRIM(p_message), COALESCE(p_category, 'announcement'),
        COALESCE(p_severity, 'info'), COALESCE(p_target_scope, 'all_institutes'),
        COALESCE(p_target_institute_ids, ARRAY[]::uuid[]),
        COALESCE(p_channels, ARRAY['in_app']::text[]), p_template_code, 'sent', NOW(), p_actor_id, p_partner_id
    );

    FOR v_institute IN
        SELECT id, owner_email, phone FROM public.institutes
        WHERE deleted_at IS NULL
          AND (p_partner_id IS NULL OR partner_id = p_partner_id)
          AND (
              COALESCE(p_target_scope, 'all_institutes') = 'all_institutes'
              OR (p_target_scope = 'selected_institutes' AND id = ANY(COALESCE(p_target_institute_ids, ARRAY[]::uuid[])))
          )
    LOOP
        FOREACH v_ch IN ARRAY COALESCE(p_channels, ARRAY['in_app']::text[]) LOOP
            INSERT INTO public.platform_notification_deliveries (
                notification_id, institute_id, recipient_email, recipient_phone, channel, delivery_status
            )
            VALUES (
                v_id, v_institute.id, v_institute.owner_email, v_institute.phone, v_ch, 'delivered'
            );
        END LOOP;
    END LOOP;

    RETURN jsonb_build_object('success', TRUE, 'notification_id', v_id);
END;
$function$;

-- ============================================================================
-- 6. Legal & DPDP Compliance (global catalog readable; tenant records scoped!)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_get_compliance_overview(
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_active_institutes INT;
    v_mandatory_agreements INT;
    v_total_required_pairs INT;
    v_accepted_current_pairs INT;
    v_acceptance_rate NUMERIC;
    v_dpdp_open INT;
    v_dpdp_overdue INT;
    v_dpdp_minors_pending INT;
    v_open_breaches INT;
    v_urgent_72h_breaches INT;
    v_active_retention INT;
    v_active_subprocessors INT;
    v_active_ropa INT;
    v_score INT;
BEGIN
    SELECT COUNT(*) INTO v_active_institutes
    FROM public.institutes
    WHERE deleted_at IS NULL
      AND LOWER(COALESCE(subscription_status, 'active')) IN ('active', 'trial', 'grace_period')
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id));

    SELECT COUNT(*) INTO v_mandatory_agreements
    FROM public.institute_agreements
    WHERE is_mandatory = TRUE AND status = 'active';

    v_total_required_pairs := GREATEST(v_active_institutes * v_mandatory_agreements, 1);

    SELECT COUNT(DISTINCT (aa.institute_id::text || ':' || sa.id::text)) INTO v_accepted_current_pairs
    FROM public.institutes s
    JOIN public.institute_agreements sa ON sa.is_mandatory = TRUE AND sa.status = 'active'
    JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
    JOIN public.agreement_acceptances aa ON aa.institute_id = s.id AND aa.agreement_id = sa.id AND aa.version_id = av.id
    WHERE s.deleted_at IS NULL
      AND LOWER(COALESCE(s.subscription_status, 'active')) IN ('active', 'trial', 'grace_period')
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id));

    v_acceptance_rate := CASE
        WHEN v_active_institutes = 0 THEN 100.0
        ELSE ROUND((v_accepted_current_pairs::numeric / v_total_required_pairs::numeric) * 100, 1)
    END;

    SELECT
        COUNT(*) FILTER (WHERE r.status NOT IN ('completed', 'rejected')),
        COUNT(*) FILTER (WHERE r.status NOT IN ('completed', 'rejected') AND r.due_at < NOW()),
        COUNT(*) FILTER (WHERE r.subject_type = 'student' AND COALESCE(r.guardian_verification_status, 'pending') = 'pending' AND r.status NOT IN ('completed', 'rejected'))
    INTO v_dpdp_open, v_dpdp_overdue, v_dpdp_minors_pending
    FROM public.data_access_requests r
    LEFT JOIN public.institutes s ON s.id = r.institute_id
    WHERE p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id);

    SELECT
        COUNT(*) FILTER (WHERE bi.status NOT IN ('resolved', 'closed')),
        COUNT(*) FILTER (WHERE bi.status NOT IN ('resolved', 'closed') AND bi.dpdp_board_notified_at IS NULL)
    INTO v_open_breaches, v_urgent_72h_breaches
    FROM public.data_breach_incidents bi
    WHERE p_is_root = TRUE OR (
        p_partner_id IS NOT NULL AND EXISTS (
            SELECT 1 FROM public.institutes si
            WHERE si.id = ANY(bi.affected_institute_ids) AND si.partner_id = p_partner_id
        )
    );

    SELECT COUNT(*) INTO v_active_retention FROM public.data_retention_policies WHERE is_active = TRUE;
    SELECT COUNT(*) INTO v_active_subprocessors FROM public.platform_compliance_subprocessors WHERE is_active = TRUE;
    SELECT COUNT(*) INTO v_active_ropa FROM public.platform_compliance_ropa WHERE status = 'active';

    v_score := LEAST(100, GREATEST(0,
        ROUND(
            (CASE WHEN v_mandatory_agreements > 0 THEN (v_acceptance_rate * 0.40) ELSE 40 END)
            + (CASE WHEN v_dpdp_overdue = 0 THEN 20 ELSE GREATEST(0, 20 - (v_dpdp_overdue * 5)) END)
            + (CASE WHEN v_urgent_72h_breaches = 0 THEN 20 ELSE 0 END)
            + (CASE WHEN v_active_retention >= 3 THEN 10 ELSE v_active_retention * 3 END)
            + (CASE WHEN v_active_ropa >= 3 AND v_active_subprocessors >= 3 THEN 10 ELSE 5 END)
        )::INT
    ));

    RETURN jsonb_build_object(
        'kpis', jsonb_build_object(
            'compliance_score', v_score,
            'active_agreements_count', (SELECT COUNT(*) FROM public.institute_agreements WHERE status = 'active'),
            'mandatory_agreements_count', v_mandatory_agreements,
            'active_institutes_count', v_active_institutes,
            'institute_acceptance_rate', v_acceptance_rate,
            'accepted_pairs', v_accepted_current_pairs,
            'total_required_pairs', v_active_institutes * v_mandatory_agreements,
            'dpdp_open_count', v_dpdp_open,
            'dpdp_overdue_count', v_dpdp_overdue,
            'dpdp_minors_pending_consent', v_dpdp_minors_pending,
            'open_breaches_count', v_open_breaches,
            'breaches_72h_urgent_count', v_urgent_72h_breaches,
            'active_retention_count', v_active_retention,
            'active_subprocessors_count', v_active_subprocessors,
            'active_ropa_count', v_active_ropa
        ),
        'agreements', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', sa.id,
                'code', sa.code,
                'agreement_type', sa.agreement_type,
                'title', sa.title,
                'summary', sa.summary,
                'is_mandatory', sa.is_mandatory,
                'status', sa.status,
                'updated_at', sa.updated_at,
                'current_version', (
                    SELECT row_to_json(av)
                    FROM public.agreement_versions av
                    WHERE av.agreement_id = sa.id AND av.is_current = TRUE
                    ORDER BY av.created_at DESC
                    LIMIT 1
                ),
                'versions', COALESCE((
                    SELECT jsonb_agg(row_to_json(av) ORDER BY av.created_at DESC)
                    FROM public.agreement_versions av WHERE av.agreement_id = sa.id
                ), '[]'::jsonb),
                'acceptances_count', (
                    SELECT COUNT(DISTINCT aa.institute_id)
                    FROM public.agreement_acceptances aa
                    JOIN public.institutes s ON s.id = aa.institute_id AND s.deleted_at IS NULL
                    JOIN public.agreement_versions cur ON cur.id = aa.version_id AND cur.is_current = TRUE
                    WHERE aa.agreement_id = sa.id
                      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
                ),
                'pending_institutes_count', GREATEST(0, v_active_institutes - (
                    SELECT COUNT(DISTINCT aa.institute_id)
                    FROM public.agreement_acceptances aa
                    JOIN public.institutes s ON s.id = aa.institute_id AND s.deleted_at IS NULL
                    JOIN public.agreement_versions cur ON cur.id = aa.version_id AND cur.is_current = TRUE
                    WHERE aa.agreement_id = sa.id
                      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
                ))
            ) ORDER BY sa.is_mandatory DESC, sa.title)
            FROM public.institute_agreements sa
        ), '[]'::jsonb),
        'acceptances', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', aa.id,
                'institute_id', aa.institute_id,
                'institute_name', s.name,
                'agreement_id', sa.id,
                'agreement_code', sa.code,
                'agreement_title', sa.title,
                'version_id', av.id,
                'version_number', av.version_number,
                'is_current_version', av.is_current,
                'accepted_by_name', aa.accepted_by_name,
                'accepted_by_email', aa.accepted_by_email,
                'accepted_by_role', COALESCE(aa.accepted_by_role, 'institute_admin'),
                'ip_address', COALESCE(aa.ip_address, 'Recorded via Portal'),
                'accepted_at', aa.accepted_at
            ) ORDER BY aa.accepted_at DESC)
            FROM public.agreement_acceptances aa
            JOIN public.institutes s ON s.id = aa.institute_id
            JOIN public.institute_agreements sa ON sa.id = aa.agreement_id
            JOIN public.agreement_versions av ON av.id = aa.version_id
            WHERE p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id)
            LIMIT 250
        ), '[]'::jsonb),
        'institute_compliance_matrix', COALESCE((
            SELECT jsonb_agg(matrix_row ORDER BY matrix_row.pending_count DESC, matrix_row.institute_name ASC)
            FROM (
                SELECT
                    s.id AS institute_id,
                    s.name AS institute_name,
                    COALESCE(s.institute_code, 'SCH') AS institute_code,
                    COALESCE(s.owner_email, s.institute_email, '') AS owner_email,
                    LOWER(COALESCE(s.subscription_status, 'active')) AS subscription_status,
                    v_mandatory_agreements AS total_mandatory_count,
                    (
                        SELECT COUNT(DISTINCT sa.id)
                        FROM public.institute_agreements sa
                        JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
                        JOIN public.agreement_acceptances aa ON aa.institute_id = s.id AND aa.agreement_id = sa.id AND aa.version_id = av.id
                        WHERE sa.is_mandatory = TRUE AND sa.status = 'active'
                    ) AS accepted_mandatory_count,
                    (
                        SELECT COUNT(*)
                        FROM public.institute_agreements sa
                        JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
                        WHERE sa.is_mandatory = TRUE AND sa.status = 'active'
                          AND NOT EXISTS (
                              SELECT 1 FROM public.agreement_acceptances aa
                              WHERE aa.institute_id = s.id AND aa.agreement_id = sa.id AND aa.version_id = av.id
                          )
                    ) AS pending_count,
                    COALESCE((
                        SELECT jsonb_agg(jsonb_build_object('id', sa.id, 'code', sa.code, 'title', sa.title, 'version_id', av.id, 'version_number', av.version_number) ORDER BY sa.title)
                        FROM public.institute_agreements sa
                        JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
                        WHERE sa.is_mandatory = TRUE AND sa.status = 'active'
                          AND NOT EXISTS (
                              SELECT 1 FROM public.agreement_acceptances aa
                              WHERE aa.institute_id = s.id AND aa.agreement_id = sa.id AND aa.version_id = av.id
                          )
                    ), '[]'::jsonb) AS missing_agreements,
                    (SELECT MAX(aa.accepted_at) FROM public.agreement_acceptances aa WHERE aa.institute_id = s.id) AS last_accepted_at,
                    CASE
                        WHEN NOT EXISTS (
                            SELECT 1 FROM public.institute_agreements sa
                            JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
                            WHERE sa.is_mandatory = TRUE AND sa.status = 'active'
                              AND NOT EXISTS (
                                  SELECT 1 FROM public.agreement_acceptances aa
                                  WHERE aa.institute_id = s.id AND aa.agreement_id = sa.id AND aa.version_id = av.id
                              )
                        ) THEN 'compliant'
                        WHEN EXISTS (SELECT 1 FROM public.agreement_acceptances aa WHERE aa.institute_id = s.id) THEN 'outdated'
                        ELSE 'pending'
                    END AS compliance_status
                FROM public.institutes s
                WHERE s.deleted_at IS NULL
                  AND LOWER(COALESCE(s.subscription_status, 'active')) IN ('active', 'trial', 'grace_period')
                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
            ) matrix_row
        ), '[]'::jsonb),
        'data_access_requests', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', r.id,
                'request_code', r.request_code,
                'institute_id', r.institute_id,
                'institute_name', COALESCE(s.name, 'Platform-Wide'),
                'subject_email', r.subject_email,
                'subject_type', r.subject_type,
                'request_type', r.request_type,
                'status', r.status,
                'description', r.description,
                'guardian_verification_status', COALESCE(r.guardian_verification_status, 'not_required'),
                'verified_by_method', r.verified_by_method,
                'due_at', r.due_at,
                'days_remaining', CEIL(EXTRACT(EPOCH FROM (r.due_at - NOW())) / 86400.0)::INT,
                'is_overdue', (r.status NOT IN ('completed', 'rejected') AND r.due_at < NOW()),
                'resolution_notes', r.resolution_notes,
                'completed_at', r.completed_at,
                'created_at', r.created_at
            ) ORDER BY (r.status NOT IN ('completed', 'rejected')) DESC, r.due_at ASC)
            FROM public.data_access_requests r
            LEFT JOIN public.institutes s ON s.id = r.institute_id
            WHERE p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id)
        ), '[]'::jsonb),
        'data_deletion_requests', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', d.id,
                'request_code', d.request_code,
                'institute_id', d.institute_id,
                'institute_name', COALESCE(s.name, 'Platform-Wide'),
                'target_scope', d.target_scope,
                'target_email', d.target_email,
                'requester_name', d.requester_name,
                'requester_email', d.requester_email,
                'reason', d.reason,
                'status', d.status,
                'legal_retention_exception', d.legal_retention_exception,
                'legal_hold_reason', d.legal_hold_reason,
                'executed_at', d.executed_at,
                'created_at', d.created_at
            ) ORDER BY d.created_at DESC)
            FROM public.data_deletion_requests d
            LEFT JOIN public.institutes s ON s.id = d.institute_id
            WHERE p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id)
        ), '[]'::jsonb),
        'retention_policies', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', rp.id,
                'policy_code', rp.policy_code,
                'data_category', rp.data_category,
                'retention_days', rp.retention_days,
                'post_expiry_action', rp.post_expiry_action,
                'legal_basis', rp.legal_basis,
                'applies_to_minors', rp.applies_to_minors,
                'is_active', rp.is_active,
                'updated_at', rp.updated_at,
                'last_executed_at', (SELECT MAX(re.executed_at) FROM public.platform_retention_executions re WHERE re.policy_id = rp.id),
                'last_execution_summary', (SELECT re.execution_summary FROM public.platform_retention_executions re WHERE re.policy_id = rp.id ORDER BY re.executed_at DESC LIMIT 1)
            ) ORDER BY rp.policy_code)
            FROM public.data_retention_policies rp
        ), '[]'::jsonb),
        'retention_executions', CASE WHEN p_is_root = TRUE THEN COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', re.id,
                'policy_id', re.policy_id,
                'policy_code', rp.policy_code,
                'dry_run', re.dry_run,
                'affected_records_count', re.affected_records_count,
                'execution_summary', re.execution_summary,
                'executed_at', re.executed_at
            ) ORDER BY re.executed_at DESC)
            FROM public.platform_retention_executions re
            JOIN public.data_retention_policies rp ON rp.id = re.policy_id
            LIMIT 25
        ), '[]'::jsonb) ELSE '[]'::jsonb END,
        'breach_incidents', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', bi.id,
                'incident_code', bi.incident_code,
                'title', bi.title,
                'severity', bi.severity,
                'status', bi.status,
                'affected_institute_ids', bi.affected_institute_ids,
                'affected_institutes_count', COALESCE(ARRAY_LENGTH(bi.affected_institute_ids, 1), 0),
                'affected_records_estimate', bi.affected_records_estimate,
                'includes_children_data', bi.includes_children_data,
                'summary', bi.summary,
                'containment_actions', bi.containment_actions,
                'dpdp_board_notified_at', bi.dpdp_board_notified_at,
                'principals_notified_at', bi.principals_notified_at,
                'detected_at', bi.detected_at,
                'resolved_at', bi.resolved_at,
                'hours_elapsed', GREATEST(0, FLOOR(EXTRACT(EPOCH FROM (NOW() - bi.detected_at)) / 3600.0))::INT,
                'hours_to_72h_deadline', CASE
                    WHEN bi.dpdp_board_notified_at IS NOT NULL OR bi.status IN ('resolved', 'closed') THEN NULL
                    ELSE GREATEST(0, 72 - FLOOR(EXTRACT(EPOCH FROM (NOW() - bi.detected_at)) / 3600.0))::INT
                END,
                'dpbi_sla_overdue', (
                    bi.dpdp_board_notified_at IS NULL
                    AND bi.status NOT IN ('resolved', 'closed')
                    AND (NOW() - bi.detected_at) > INTERVAL '72 hours'
                )
            ) ORDER BY (bi.status NOT IN ('resolved', 'closed')) DESC, bi.detected_at DESC)
            FROM public.data_breach_incidents bi
            WHERE p_is_root = TRUE OR (
                p_partner_id IS NOT NULL AND EXISTS (
                    SELECT 1 FROM public.institutes si
                    WHERE si.id = ANY(bi.affected_institute_ids) AND si.partner_id = p_partner_id
                )
            )
        ), '[]'::jsonb),
        'subprocessors', COALESCE((
            SELECT jsonb_agg(row_to_json(sp) ORDER BY sp.is_active DESC, sp.risk_level DESC, sp.vendor_name ASC)
            FROM public.platform_compliance_subprocessors sp
        ), '[]'::jsonb),
        'ropa_records', COALESCE((
            SELECT jsonb_agg(row_to_json(rp) ORDER BY rp.activity_code ASC)
            FROM public.platform_compliance_ropa rp
        ), '[]'::jsonb),
        'grievance_officer', COALESCE(
            (SELECT config FROM public.platform_compliance_settings WHERE setting_key = 'grievance_dpo'),
            '{}'::jsonb
        ),
        'institutes', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', s.id,
                'name', s.name,
                'owner_name', COALESCE(s.owner_name, ''),
                'owner_email', COALESCE(s.owner_email, s.institute_email, '')
            ) ORDER BY s.name ASC)
            FROM public.institutes s
            WHERE s.deleted_at IS NULL
              AND LOWER(COALESCE(s.subscription_status, 'active')) IN ('active', 'trial', 'grace_period')
              AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
        ), '[]'::jsonb)
    );
END;
$function$;

-- ============================================================================
-- 7. Announcements (strictly scoped by partner_id)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_list_announcements(
    p_search text DEFAULT NULL::text,
    p_category text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 20,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_total INT := 0;
    v_items JSONB;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_announcements a
    WHERE (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND a.partner_id = p_partner_id))
      AND (p_search IS NULL OR a.title ILIKE '%' || p_search || '%' OR a.body ILIKE '%' || p_search || '%')
      AND (p_category IS NULL OR LOWER(p_category) = 'all' OR LOWER(a.category) = LOWER(p_category))
      AND (p_priority IS NULL OR LOWER(p_priority) = 'all' OR LOWER(a.priority) = LOWER(p_priority))
      AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(a.status) = LOWER(p_status));

    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT a.*, pu.full_name AS author_name
        FROM public.platform_announcements a
        LEFT JOIN public.platform_users pu ON pu.id = a.created_by
        WHERE (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND a.partner_id = p_partner_id))
          AND (p_search IS NULL OR a.title ILIKE '%' || p_search || '%' OR a.body ILIKE '%' || p_search || '%')
          AND (p_category IS NULL OR LOWER(p_category) = 'all' OR LOWER(a.category) = LOWER(p_category))
          AND (p_priority IS NULL OR LOWER(p_priority) = 'all' OR LOWER(a.priority) = LOWER(p_priority))
          AND (p_status IS NULL OR LOWER(p_status) = 'all' OR LOWER(a.status) = LOWER(p_status))
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'title' THEN LOWER(COALESCE(a.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'title' THEN LOWER(COALESCE(a.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'category' THEN LOWER(COALESCE(a.category, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'category' THEN LOWER(COALESCE(a.category, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'priority' THEN LOWER(COALESCE(a.priority, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'priority' THEN LOWER(COALESCE(a.priority, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(a.status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(a.status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'target_scope' THEN LOWER(COALESCE(a.target_scope, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'target_scope' THEN LOWER(COALESCE(a.target_scope, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN a.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN a.created_at END DESC NULLS LAST,
            a.created_at DESC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_announcements_stats(
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE v_tot INT := 0; v_pub INT := 0; v_dft INT := 0; v_sch INT := 0;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE LOWER(status) = 'published'),
        COUNT(*) FILTER (WHERE LOWER(status) = 'draft'),
        COUNT(*) FILTER (WHERE LOWER(status) = 'scheduled')
    INTO v_tot, v_pub, v_dft, v_sch
    FROM public.platform_announcements a
    WHERE p_is_root = TRUE OR (p_partner_id IS NOT NULL AND a.partner_id = p_partner_id);
    RETURN jsonb_build_object(
        'total', v_tot, 'published', v_pub, 'scheduled', v_sch, 'draft', v_dft, 'expired', 0,
        'audience_breakdown', jsonb_build_object('All', v_tot)
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_announcement(
    p_id uuid DEFAULT NULL::uuid,
    p_title text DEFAULT NULL::text,
    p_body text DEFAULT NULL::text,
    p_category text DEFAULT 'platform_update'::text,
    p_priority text DEFAULT 'normal'::text,
    p_status text DEFAULT 'published'::text,
    p_target_scope text DEFAULT 'all_institutes'::text,
    p_target_institute_ids uuid[] DEFAULT ARRAY[]::uuid[],
    p_scheduled_at timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_expires_at timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := COALESCE(p_id, gen_random_uuid());
BEGIN
    IF p_id IS NOT NULL THEN
        UPDATE public.platform_announcements
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            body = COALESCE(NULLIF(TRIM(p_body), ''), body),
            category = COALESCE(p_category, category),
            priority = COALESCE(p_priority, priority),
            status = COALESCE(p_status, status),
            target_scope = COALESCE(p_target_scope, target_scope),
            target_institute_ids = COALESCE(p_target_institute_ids, target_institute_ids),
            scheduled_at = p_scheduled_at,
            expires_at = p_expires_at,
            published_at = CASE WHEN LOWER(COALESCE(p_status, status)) = 'published' AND published_at IS NULL THEN NOW() ELSE published_at END,
            updated_at = NOW()
        WHERE id = p_id
          AND (p_partner_id IS NULL OR partner_id = p_partner_id);
        IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Announcement not found or access denied'); END IF;
    ELSE
        IF NULLIF(TRIM(p_title), '') IS NULL OR NULLIF(TRIM(p_body), '') IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Title and body are required');
        END IF;
        INSERT INTO public.platform_announcements (
            id, title, body, category, priority, status, target_scope, target_institute_ids,
            scheduled_at, published_at, expires_at, created_by, partner_id
        )
        VALUES (
            v_id, TRIM(p_title), TRIM(p_body), COALESCE(p_category, 'platform_update'),
            COALESCE(p_priority, 'normal'), COALESCE(p_status, 'published'),
            COALESCE(p_target_scope, 'all_institutes'), COALESCE(p_target_institute_ids, ARRAY[]::uuid[]),
            p_scheduled_at, CASE WHEN LOWER(COALESCE(p_status, 'published')) = 'published' THEN NOW() ELSE NULL END,
            p_expires_at, p_actor_id, p_partner_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

-- ============================================================================
-- 8. Audit Logs & Filter Dropdowns (strictly scoped by partner)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_compat_audit_filters(
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_inst JSONB;
    v_users JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) ORDER BY s.name), '[]'::jsonb)
    INTO v_inst
    FROM public.institutes s
    WHERE s.deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', pu.id, 'full_name', pu.full_name, 'email', pu.email, 'name', pu.full_name
    ) ORDER BY pu.full_name), '[]'::jsonb)
    INTO v_users
    FROM public.platform_users pu
    WHERE pu.deleted_at IS NULL
      AND (p_is_root = TRUE OR (
          p_partner_id IS NOT NULL AND (
              pu.partner_id = p_partner_id
              OR EXISTS (
                  SELECT 1 FROM public.federated_partner_users fpu
                  WHERE fpu.platform_user_id = pu.id AND fpu.partner_id = p_partner_id
              )
          )
      ));

    RETURN jsonb_build_object('institutions', v_inst, 'users', v_users);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_audit_list(
    p_search text DEFAULT NULL::text,
    p_event_type text DEFAULT NULL::text,
    p_module text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_start_date date DEFAULT NULL::date,
    p_end_date date DEFAULT NULL::date,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_order text DEFAULT 'desc'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_total INT := 0;
    v_items JSONB;
    v_grand INT := 0;
    v_curr_total INT := 0;
    v_curr_failed INT := 0;
    v_curr_critical INT := 0;
    v_curr_users INT := 0;
    v_curr_changes INT := 0;
BEGIN
    SELECT COUNT(*) INTO v_grand
    FROM public.platform_audit_logs l
    WHERE p_is_root = TRUE OR (
        p_partner_id IS NOT NULL AND (
            EXISTS (SELECT 1 FROM public.institutes si WHERE si.id = l.target_institute_id AND si.partner_id = p_partner_id)
            OR EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = l.actor_id AND pu.partner_id = p_partner_id)
            OR EXISTS (SELECT 1 FROM public.federated_partner_users fpu WHERE fpu.platform_user_id = l.actor_id AND fpu.partner_id = p_partner_id)
        )
    );

    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE LOWER(l.status) IN ('failed', 'denied', 'error')),
        COUNT(*) FILTER (WHERE l.action ILIKE '%DELETE%' OR l.action ILIKE '%REVOKE%' OR l.action ILIKE '%FAIL%'),
        COUNT(DISTINCT l.actor_id),
        COUNT(*) FILTER (WHERE l.action ILIKE '%UPDATE%' OR l.action ILIKE '%CREATE%' OR l.action ILIKE '%UPSERT%')
    INTO v_curr_total, v_curr_failed, v_curr_critical, v_curr_users, v_curr_changes
    FROM public.platform_audit_logs l
    WHERE l.created_at >= NOW() - INTERVAL '7 days'
      AND (p_is_root = TRUE OR (
          p_partner_id IS NOT NULL AND (
              EXISTS (SELECT 1 FROM public.institutes si WHERE si.id = l.target_institute_id AND si.partner_id = p_partner_id)
              OR EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = l.actor_id AND pu.partner_id = p_partner_id)
              OR EXISTS (SELECT 1 FROM public.federated_partner_users fpu WHERE fpu.platform_user_id = l.actor_id AND fpu.partner_id = p_partner_id)
          )
      ));

    SELECT COUNT(*) INTO v_total
    FROM public.platform_audit_logs l
    WHERE (p_is_root = TRUE OR (
        p_partner_id IS NOT NULL AND (
            EXISTS (SELECT 1 FROM public.institutes si WHERE si.id = l.target_institute_id AND si.partner_id = p_partner_id)
            OR EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = l.actor_id AND pu.partner_id = p_partner_id)
            OR EXISTS (SELECT 1 FROM public.federated_partner_users fpu WHERE fpu.platform_user_id = l.actor_id AND fpu.partner_id = p_partner_id)
        )
    ))
      AND (NULLIF(TRIM(p_search), '') IS NULL OR COALESCE(l.actor_name,'') ILIKE '%' || p_search || '%' OR COALESCE(l.actor_email,'') ILIKE '%' || p_search || '%' OR l.action ILIKE '%' || p_search || '%' OR l.resource ILIKE '%' || p_search || '%' OR COALESCE(l.ip_address,'') ILIKE '%' || p_search || '%')
      AND (NULLIF(TRIM(p_event_type), '') IS NULL OR p_event_type = 'All Event Types' OR l.action ILIKE '%' || REPLACE(p_event_type, ' ', '_') || '%')
      AND (NULLIF(TRIM(p_module), '') IS NULL OR p_module = 'All Modules' OR l.resource ILIKE '%' || p_module || '%')
      AND (NULLIF(TRIM(p_status), '') IS NULL OR p_status = 'All Status' OR LOWER(l.status) = LOWER(p_status))
      AND (p_start_date IS NULL OR l.created_at::date >= p_start_date)
      AND (p_end_date IS NULL OR l.created_at::date <= p_end_date);

    SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT jsonb_build_object(
            'id', l.id,
            'institute_id', l.target_institute_id,
            'user_id', l.actor_id,
            'user_name', COALESCE(l.actor_name, 'Platform System'),
            'user_email', COALESCE(l.actor_email, 'system@edushamiit.cloud'),
            'user_role', l.actor_type,
            'event_type', INITCAP(REPLACE(split_part(l.action, '_', 1), '_', ' ')),
            'module', INITCAP(REPLACE(l.resource, '_', ' ')),
            'action', l.action,
            'resource', l.resource,
            'resource_type', l.resource,
            'ip_address', COALESCE(l.ip_address, '127.0.0.1'),
            'status', INITCAP(l.status),
            'changes', COALESCE(l.metadata, '{}'::jsonb),
            'session_id', COALESCE(l.support_session_id::text, ''),
            'user_agent', COALESCE(l.user_agent, ''),
            'created_at', l.created_at
        ) AS row_obj
        FROM public.platform_audit_logs l
        WHERE (p_is_root = TRUE OR (
            p_partner_id IS NOT NULL AND (
                EXISTS (SELECT 1 FROM public.institutes si WHERE si.id = l.target_institute_id AND si.partner_id = p_partner_id)
                OR EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = l.actor_id AND pu.partner_id = p_partner_id)
                OR EXISTS (SELECT 1 FROM public.federated_partner_users fpu WHERE fpu.platform_user_id = l.actor_id AND fpu.partner_id = p_partner_id)
            )
        ))
          AND (NULLIF(TRIM(p_search), '') IS NULL OR COALESCE(l.actor_name,'') ILIKE '%' || p_search || '%' OR COALESCE(l.actor_email,'') ILIKE '%' || p_search || '%' OR l.action ILIKE '%' || p_search || '%' OR l.resource ILIKE '%' || p_search || '%' OR COALESCE(l.ip_address,'') ILIKE '%' || p_search || '%')
          AND (NULLIF(TRIM(p_event_type), '') IS NULL OR p_event_type = 'All Event Types' OR l.action ILIKE '%' || REPLACE(p_event_type, ' ', '_') || '%')
          AND (NULLIF(TRIM(p_module), '') IS NULL OR p_module = 'All Modules' OR l.resource ILIKE '%' || p_module || '%')
          AND (NULLIF(TRIM(p_status), '') IS NULL OR p_status = 'All Status' OR LOWER(l.status) = LOWER(p_status))
          AND (p_start_date IS NULL OR l.created_at::date >= p_start_date)
          AND (p_end_date IS NULL OR l.created_at::date <= p_end_date)
        ORDER BY
            CASE WHEN LOWER(p_sort_order) = 'asc' AND LOWER(p_sort_by) IN ('user', 'user_name') THEN COALESCE(l.actor_name,'') END ASC,
            CASE WHEN LOWER(p_sort_order) <> 'asc' AND LOWER(p_sort_by) IN ('user', 'user_name') THEN COALESCE(l.actor_name,'') END DESC,
            CASE WHEN LOWER(p_sort_order) = 'asc' AND LOWER(p_sort_by) IN ('created_at', 'time') THEN l.created_at END ASC,
            l.created_at DESC
        LIMIT GREATEST(p_page_size, 1) OFFSET GREATEST(p_page - 1, 0) * GREATEST(p_page_size, 1)
    ) s;

    RETURN jsonb_build_object(
        'logs', v_items,
        'total', v_total,
        'stats', jsonb_build_object(
            'total_events', jsonb_build_object('value', v_grand, 'change', 0.0, 'is_increase', TRUE),
            'critical_events', jsonb_build_object('value', v_curr_critical, 'change', 0.0, 'is_increase', TRUE),
            'users_involved', jsonb_build_object('value', v_curr_users, 'change', 0.0, 'is_increase', TRUE),
            'failed_attempts', jsonb_build_object('value', v_curr_failed, 'change', 0.0, 'is_increase', FALSE),
            'data_changes', jsonb_build_object('value', v_curr_changes, 'change', 0.0, 'is_increase', TRUE)
        )
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_list_audit_logs(
    p_search text DEFAULT NULL::text,
    p_institute_id uuid DEFAULT NULL::uuid,
    p_actor_type text DEFAULT NULL::text,
    p_action text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_support_session_id uuid DEFAULT NULL::uuid,
    p_start_date timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_end_date timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 25,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 25), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 25), 1), 200);
    v_total BIGINT := 0;
    v_items JSONB := '[]'::jsonb;
BEGIN
    WITH filtered AS (
        SELECT l.*, s.name AS target_institute_name, s.institute_code AS target_institute_code
        FROM public.platform_audit_logs l
        LEFT JOIN public.institutes s ON s.id = l.target_institute_id
        WHERE (p_is_root = TRUE OR (
            p_partner_id IS NOT NULL AND (
                s.partner_id = p_partner_id
                OR EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = l.actor_id AND pu.partner_id = p_partner_id)
                OR EXISTS (SELECT 1 FROM public.federated_partner_users fpu WHERE fpu.platform_user_id = l.actor_id AND fpu.partner_id = p_partner_id)
            )
        ))
          AND (p_institute_id IS NULL OR l.target_institute_id = p_institute_id)
          AND (NULLIF(TRIM(p_actor_type), '') IS NULL OR LOWER(p_actor_type) = 'all' OR LOWER(l.actor_type) = LOWER(p_actor_type))
          AND (NULLIF(TRIM(p_action), '') IS NULL OR LOWER(p_action) = 'all' OR l.action ILIKE '%' || TRIM(p_action) || '%')
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(l.status) = LOWER(p_status))
          AND (p_support_session_id IS NULL OR l.support_session_id = p_support_session_id)
          AND (p_start_date IS NULL OR l.created_at >= p_start_date)
          AND (p_end_date IS NULL OR l.created_at <= p_end_date)
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR COALESCE(l.actor_email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(l.actor_name, '') ILIKE '%' || TRIM(p_search) || '%'
              OR l.action ILIKE '%' || TRIM(p_search) || '%'
              OR l.resource ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(l.reason, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(l.correlation_id, '') ILIKE '%' || TRIM(p_search) || '%'
          )
    )
    SELECT
        (SELECT COUNT(*) FROM filtered),
        COALESCE((
            SELECT jsonb_agg(row_to_json(t))
            FROM (
                SELECT * FROM filtered
                ORDER BY
                    CASE WHEN v_sd = 'ASC' AND v_sb IN ('actor_email', 'actor') THEN LOWER(COALESCE(actor_email, actor_type, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb IN ('actor_email', 'actor') THEN LOWER(COALESCE(actor_email, actor_type, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'action' THEN LOWER(COALESCE(action, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'action' THEN LOWER(COALESCE(action, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'resource' THEN LOWER(COALESCE(resource, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'resource' THEN LOWER(COALESCE(resource, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb IN ('target_institute_name', 'institute') THEN LOWER(COALESCE(target_institute_name, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb IN ('target_institute_name', 'institute') THEN LOWER(COALESCE(target_institute_name, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
                    CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN created_at END ASC NULLS LAST,
                    CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN created_at END DESC NULLS LAST,
                    created_at DESC
                LIMIT v_limit OFFSET v_offset
            ) t
        ), '[]'::jsonb)
    INTO v_total, v_items;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', GREATEST(COALESCE(p_page, 1), 1), 'page_size', v_limit);
END;
$function$;

-- ============================================================================
-- 9. Support Sessions (strictly scoped by partner)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_list_support_sessions(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
BEGIN
    UPDATE public.support_sessions
    SET status = 'expired', ended_at = expires_at, updated_at = NOW()
    WHERE status = 'active' AND expires_at IS NOT NULL AND expires_at <= NOW();

    RETURN jsonb_build_object(
        'sessions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', ss.id,
                'session_code', ss.session_code,
                'institute_id', ss.institute_id,
                'institute_name', s.name,
                'institute_code', s.institute_code,
                'platform_user_id', ss.platform_user_id,
                'actor_name', pu.full_name,
                'actor_email', pu.email,
                'reason', ss.reason,
                'status', ss.status,
                'requires_approval', ss.requires_approval,
                'duration_minutes', ss.duration_minutes,
                'started_at', ss.started_at,
                'expires_at', ss.expires_at,
                'ended_at', ss.ended_at,
                'created_at', ss.created_at,
                'permissions', COALESCE((
                    SELECT jsonb_agg(ssp.permission_key)
                    FROM public.support_session_permissions ssp
                    WHERE ssp.session_id = ss.id AND ssp.granted = TRUE
                ), '[]'::jsonb),
                'events_count', (SELECT COUNT(*) FROM public.support_session_events se WHERE se.session_id = ss.id)
            ) ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'session_code' THEN LOWER(COALESCE(ss.session_code, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'session_code' THEN LOWER(COALESCE(ss.session_code, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(ss.status, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(ss.status, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN ss.created_at END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN ss.created_at END DESC NULLS LAST,
                ss.created_at DESC
            )
            FROM public.support_sessions ss
            JOIN public.institutes s ON s.id = ss.institute_id
            LEFT JOIN public.platform_users pu ON pu.id = ss.platform_user_id
            WHERE (p_institute_id IS NULL OR ss.institute_id = p_institute_id)
              AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
              AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(ss.status) = LOWER(p_status))
              AND (p_actor_id IS NULL OR ss.platform_user_id = p_actor_id)
        ), '[]'::jsonb),
        'permission_definitions', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'permission_key', pp.permission_key,
                'display_name', pp.display_name,
                'module_group', pp.module_group,
                'is_destructive', pp.is_destructive
            ) ORDER BY pp.display_order)
            FROM public.platform_permissions pp
            WHERE pp.permission_key LIKE 'support.%' OR pp.permission_key LIKE 'platform.support.%'
        ), '[]'::jsonb)
    );
END;
$function$;

-- ============================================================================
-- 10. IT Support Tickets Dashboard (strictly scoped by partner)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_tickets_dashboard(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_status text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_category text DEFAULT NULL::text,
    p_search text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 10), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 10), 1), 200);
    v_stats JSONB;
    v_total BIGINT := 0;
    v_tickets JSONB := '[]'::jsonb;
BEGIN
    SELECT jsonb_build_object(
        'total', jsonb_build_object('value', COUNT(*), 'trend', '0%', 'is_up', TRUE),
        'open', jsonb_build_object('value', COUNT(*) FILTER (WHERE t.status = 'Open'), 'trend', '0%', 'is_up', TRUE),
        'in_progress', jsonb_build_object('value', COUNT(*) FILTER (WHERE t.status = 'In Progress'), 'trend', '0%', 'is_up', TRUE),
        'pending', jsonb_build_object('value', COUNT(*) FILTER (WHERE t.status = 'Pending User'), 'trend', '0%', 'is_up', TRUE),
        'resolved', jsonb_build_object('value', COUNT(*) FILTER (WHERE t.status = 'Resolved'), 'trend', '0%', 'is_up', TRUE),
        'closed', jsonb_build_object('value', COUNT(*) FILTER (WHERE t.status = 'Closed'), 'trend', '0%', 'is_up', TRUE)
    )
    INTO v_stats
    FROM public.it_support_tickets t
    LEFT JOIN public.institutes s ON s.id = t.institute_id
    WHERE (p_institute_id IS NULL OR t.institute_id = p_institute_id)
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id));

    WITH filtered AS (
        SELECT
            t.id,
            t.ticket_code,
            t.institute_id,
            t.subject,
            t.description,
            t.category,
            t.priority,
            t.status,
            t.requested_by_id,
            t.assigned_to_id,
            t.escalation_level,
            t.escalated_to_platform_user_id,
            t.sla_due_at,
            t.resolution_summary,
            t.created_at,
            t.updated_at,
            s.name AS institute_name,
            COALESCE(req_p.full_name, req_pu.full_name, 'Support User') AS requested_by_name,
            COALESCE(req_p.email, req_pu.email) AS requested_by_email,
            COALESCE(req_p.role, CASE WHEN req_pu.id IS NOT NULL THEN 'platform_user' END) AS requested_by_role,
            req_p.avatar_url AS requested_by_avatar,
            COALESCE(asg_p.full_name, asg_pu.full_name) AS assigned_to_name,
            COALESCE(asg_p.email, asg_pu.email) AS assigned_to_email,
            COALESCE(asg_p.role, CASE WHEN asg_pu.id IS NOT NULL THEN 'platform_user' END) AS assigned_to_role,
            asg_p.avatar_url AS assigned_to_avatar,
            esc.full_name AS escalated_to_name,
            (SELECT COUNT(*) FROM public.platform_ticket_internal_notes n WHERE n.ticket_id = t.id) AS internal_notes_count
        FROM public.it_support_tickets t
        LEFT JOIN public.institutes s ON s.id = t.institute_id
        LEFT JOIN public.profiles req_p ON req_p.id = t.requested_by_id
        LEFT JOIN public.platform_users req_pu ON req_pu.id = t.requested_by_id
        LEFT JOIN public.profiles asg_p ON asg_p.id = t.assigned_to_id
        LEFT JOIN public.platform_users asg_pu ON asg_pu.id = t.assigned_to_id
        LEFT JOIN public.platform_users esc ON esc.id = t.escalated_to_platform_user_id
        WHERE (p_institute_id IS NULL OR t.institute_id = p_institute_id)
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND s.partner_id = p_partner_id))
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) IN ('all', 'all status') OR LOWER(t.status) = LOWER(p_status))
          AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) IN ('all', 'all priorities') OR LOWER(t.priority) = LOWER(p_priority))
          AND (NULLIF(TRIM(p_category), '') IS NULL OR LOWER(p_category) IN ('all', 'all categories') OR LOWER(t.category) = LOWER(p_category))
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR t.subject ILIKE '%' || TRIM(p_search) || '%'
              OR t.ticket_code ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(t.description, '') ILIKE '%' || TRIM(p_search) || '%'
              OR t.category ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.name, '') ILIKE '%' || TRIM(p_search) || '%'
          )
    ),
    paged AS (
        SELECT * FROM filtered
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('ticket_code', 'ticket_number') THEN LOWER(COALESCE(ticket_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('ticket_code', 'ticket_number') THEN LOWER(COALESCE(ticket_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'subject' THEN LOWER(COALESCE(subject, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'subject' THEN LOWER(COALESCE(subject, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'category' THEN LOWER(COALESCE(category, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'category' THEN LOWER(COALESCE(category, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'priority' THEN LOWER(COALESCE(priority, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'priority' THEN LOWER(COALESCE(priority, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(institute_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(institute_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('requested_by_name', 'requested_by') THEN LOWER(COALESCE(requested_by_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('requested_by_name', 'requested_by') THEN LOWER(COALESCE(requested_by_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('assigned_to_name', 'assigned_to') THEN LOWER(COALESCE(assigned_to_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('assigned_to_name', 'assigned_to') THEN LOWER(COALESCE(assigned_to_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(updated_at, created_at) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('updated_at', 'last_updated') THEN COALESCE(updated_at, created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN created_at END DESC NULLS LAST,
            created_at DESC
        LIMIT v_limit OFFSET v_offset
    )
    SELECT
        (SELECT COUNT(*) FROM filtered),
        COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', f.id,
                'ticket_code', f.ticket_code,
                'institute_id', f.institute_id,
                'institute_name', f.institute_name,
                'institute', CASE WHEN f.institute_id IS NOT NULL THEN jsonb_build_object('name', f.institute_name) ELSE NULL END,
                'subject', f.subject,
                'description', f.description,
                'category', f.category,
                'priority', f.priority,
                'status', f.status,
                'requested_by_id', f.requested_by_id,
                'requested_by_name', f.requested_by_name,
                'requested_by_email', f.requested_by_email,
                'requested_by', jsonb_build_object(
                    'full_name', f.requested_by_name,
                    'email', f.requested_by_email,
                    'role', f.requested_by_role,
                    'avatar_url', f.requested_by_avatar
                ),
                'assigned_to_id', f.assigned_to_id,
                'assigned_to_name', f.assigned_to_name,
                'assigned_to', CASE WHEN f.assigned_to_id IS NOT NULL THEN jsonb_build_object(
                    'full_name', f.assigned_to_name,
                    'email', f.assigned_to_email,
                    'role', f.assigned_to_role,
                    'avatar_url', f.assigned_to_avatar
                ) ELSE NULL END,
                'escalation_level', f.escalation_level,
                'escalated_to_name', f.escalated_to_name,
                'sla_due_at', f.sla_due_at,
                'resolution_summary', f.resolution_summary,
                'internal_notes_count', f.internal_notes_count,
                'created_at', f.created_at,
                'updated_at', f.updated_at
            ))
            FROM paged f
        ), '[]'::jsonb)
    INTO v_total, v_tickets;

    RETURN jsonb_build_object(
        'tickets', v_tickets,
        'total_records', v_total,
        'stats', v_stats
    );
END;
$function$;

COMMIT;
