-- ============================================================================
-- Migration 119: ABP Multi-Tenant Per-User/Day Plans, Partner Contact & Live Chat Fixes,
--                Public Institute Onboarding SPs (EduSHAMIIT)
-- Fixes Defect 3 (ABP Per-User/Day SaaS plans, Server type & GB allocation, AI tokens, Max Users),
--       Defect 4 (Contact enquiry 500 from unassigned RECORD v_sla on partner domains),
--       Defect 5 & 6 (Live Chat 500 on Send Message & Request Real Agent on partner domains),
--       Defect 9 (End-to-end Self-Serve & Partner Institute Onboarding SPs + Availability).
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Upgrade subscription_plans & institute_subscriptions for Multi-Tenant ABP Plans
-- ----------------------------------------------------------------------------
ALTER TABLE IF EXISTS public.subscription_plans
    ADD COLUMN IF NOT EXISTS partner_id UUID NULL,
    ADD COLUMN IF NOT EXISTS price_per_user_per_day NUMERIC(12,2) NOT NULL DEFAULT 2.00,
    ADD COLUMN IF NOT EXISTS currency TEXT NOT NULL DEFAULT 'INR',
    ADD COLUMN IF NOT EXISTS server_type TEXT NOT NULL DEFAULT 'professional',
    ADD COLUMN IF NOT EXISTS server_size_gb INTEGER NOT NULL DEFAULT 50,
    ADD COLUMN IF NOT EXISTS server_spec TEXT NOT NULL DEFAULT '4 vCPU / 8 GB RAM / SSD',
    ADD COLUMN IF NOT EXISTS ai_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS ai_token_limit BIGINT NOT NULL DEFAULT 1000000,
    ADD COLUMN IF NOT EXISTS billing_model TEXT NOT NULL DEFAULT 'per_user_per_day';

ALTER TABLE IF EXISTS public.subscription_plans
    DROP CONSTRAINT IF EXISTS subscription_plans_code_key;

DROP INDEX IF EXISTS public.uq_subscription_plans_scope_code;
CREATE UNIQUE INDEX uq_subscription_plans_scope_code
    ON public.subscription_plans (
        COALESCE(partner_id, '00000000-0000-0000-0000-000000000000'::uuid),
        LOWER(code)
    );

ALTER TABLE IF EXISTS public.institute_subscriptions
    ADD COLUMN IF NOT EXISTS partner_id UUID NULL,
    ADD COLUMN IF NOT EXISTS price_per_user_per_day NUMERIC(12,2) NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS max_users INTEGER NOT NULL DEFAULT 600,
    ADD COLUMN IF NOT EXISTS server_type TEXT NOT NULL DEFAULT 'professional',
    ADD COLUMN IF NOT EXISTS server_size_gb INTEGER NOT NULL DEFAULT 50,
    ADD COLUMN IF NOT EXISTS ai_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS ai_token_limit BIGINT NOT NULL DEFAULT 1000000;

-- Derive reasonable default per-user-per-day on existing global catalog plans where zero
UPDATE public.subscription_plans
SET price_per_user_per_day = CASE
        WHEN COALESCE(price_per_user_per_day, 0) > 0 THEN price_per_user_per_day
        WHEN COALESCE(max_users, 600) > 0 AND COALESCE(price_per_year, 0) > 0
            THEN GREATEST(1.00, ROUND((price_per_year / (GREATEST(max_users, 1) * 365.0))::numeric, 2))
        ELSE 2.00
    END,
    server_size_gb = GREATEST(COALESCE(NULLIF(server_size_gb, 0), ROUND(COALESCE(max_storage_mb, 5120) / 1024.0)::int, 50), 10),
    billing_model = 'per_user_per_day';

-- Ensure feature catalog includes limit.max_users, limit.server_size_gb, limit.ai_token_limit, module.ai_assistant
INSERT INTO public.subscription_features (feature_key, feature_name, category, value_type, default_limit, display_order)
VALUES
    ('limit.max_users', 'Maximum Users Capacity', 'Limits & Infrastructure', 'limit', 500, 91),
    ('limit.server_size_gb', 'Allocated Server Storage (GB)', 'Limits & Infrastructure', 'limit', 100, 92),
    ('limit.ai_token_limit', 'Monthly AI Tokens Quota', 'AI & Automation', 'limit', 1000000, 93),
    ('module.ai_assistant', 'Shami AI Assistant & RAG', 'AI & Automation', 'boolean', NULL, 5)
ON CONFLICT (feature_key) DO NOTHING;

-- ----------------------------------------------------------------------------
-- 2. Upgrade fn_platform_list_subscriptions (Partner-Scoped Plans & Subscriptions)
-- ----------------------------------------------------------------------------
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
                WHEN LOWER(ss.status) = 'active' AND LOWER(ss.billing_cycle) = 'yearly'
                    THEN COALESCE(NULLIF(ss.unit_price, 0), NULLIF(sp.price_per_year, 0), ROUND(COALESCE(sp.price_per_user_per_day, 2) * COALESCE(NULLIF(sp.max_users, 0), 500) * 365.0, 2), 0) / 12.0
                WHEN LOWER(ss.status) = 'active' AND LOWER(ss.billing_cycle) IN ('per_user_per_day', 'daily')
                    THEN COALESCE(NULLIF(ss.unit_price, 0), ROUND(COALESCE(sp.price_per_user_per_day, 2) * COALESCE(NULLIF(ss.max_users, 0), sp.max_users, 500) * 30.0, 2), 0)
                WHEN LOWER(ss.status) = 'active'
                    THEN COALESCE(NULLIF(ss.unit_price, 0), sp.price_per_month, 0)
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
            'active_plans_count', (
                SELECT COUNT(*) FROM public.subscription_plans spc
                WHERE spc.is_active = TRUE
                  AND (
                      (p_is_root = TRUE AND spc.partner_id IS NULL)
                      OR (p_partner_id IS NOT NULL AND spc.partner_id = p_partner_id)
                  )
            )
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
                'price_per_user_per_day', COALESCE(NULLIF(ss.price_per_user_per_day, 0), sp.price_per_user_per_day, 2.00),
                'server_type', COALESCE(NULLIF(ss.server_type, ''), sp.server_type, 'professional'),
                'server_size_gb', COALESCE(NULLIF(ss.server_size_gb, 0), sp.server_size_gb, 50),
                'ai_enabled', COALESCE(ss.ai_enabled, sp.ai_enabled, TRUE),
                'ai_token_limit', COALESCE(ss.ai_token_limit, sp.ai_token_limit, 1000000),
                'currency', ss.currency,
                'trial_ends_at', ss.trial_ends_at,
                'current_period_start', ss.current_period_start,
                'current_period_end', ss.current_period_end,
                'grace_period_days', ss.grace_period_days,
                'grace_period_ends_at', ss.grace_period_ends_at,
                'auto_renew', ss.auto_renew,
                'max_users', COALESCE(NULLIF(ss.max_users, 0), sp.max_users, 600),
                'users_count', (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)),
                'open_invoices_count', (SELECT COUNT(*) FROM public.subscription_invoices si WHERE si.institute_id = s.id AND LOWER(si.status) IN ('issued', 'overdue')),
                'updated_at', ss.updated_at
            ) ORDER BY
                CASE WHEN v_sd = 'ASC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb = 'institute_name' THEN LOWER(COALESCE(s.name, '')) END DESC NULLS LAST,
                CASE WHEN v_sd = 'ASC' AND v_sb IN ('plan_name', 'plan_code') THEN LOWER(COALESCE(sp.name, ss.plan_code, '')) END ASC NULLS LAST,
                CASE WHEN v_sd = 'DESC' AND v_sb IN ('plan_name', 'plan_code') THEN LOWER(COALESCE(sp.name, ss.plan_code, '')) END DESC NULLS LAST,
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
                'partner_id', sp.partner_id::text,
                'is_partner_plan', (sp.partner_id IS NOT NULL),
                'name', sp.name,
                'code', sp.code,
                'plan_type', sp.plan_type,
                'description', sp.description,
                'billing_model', COALESCE(NULLIF(sp.billing_model, ''), 'per_user_per_day'),
                'price_per_user_per_day', COALESCE(sp.price_per_user_per_day, 2.00),
                'currency', COALESCE(NULLIF(sp.currency, ''), 'INR'),
                'price_per_year', sp.price_per_year,
                'discount_percent', sp.discount_percent,
                'offer_text', sp.offer_text,
                'trial_days', sp.trial_days,
                'grace_period_days', sp.grace_period_days,
                'max_users', COALESCE(NULLIF(sp.max_users, 0), 500),
                'server_type', COALESCE(NULLIF(sp.server_type, ''), 'professional'),
                'server_size_gb', COALESCE(NULLIF(sp.server_size_gb, 0), 50),
                'server_spec', COALESCE(NULLIF(sp.server_spec, ''), CASE WHEN sp.server_type = 'bare_metal' THEN 'Dedicated Bare Metal NVMe' ELSE 'Managed Professional Cloud' END),
                'max_storage_mb', sp.max_storage_mb,
                'ai_enabled', COALESCE(sp.ai_enabled, TRUE),
                'ai_token_limit', COALESCE(sp.ai_token_limit, 1000000),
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
            ) ORDER BY (sp.partner_id IS NOT NULL) DESC, sp.sort_order NULLS LAST, sp.price_per_user_per_day ASC)
            FROM public.subscription_plans sp
            WHERE (p_is_root = TRUE AND sp.partner_id IS NULL)
               OR (p_partner_id IS NOT NULL AND sp.partner_id = p_partner_id)
        ), '[]'::jsonb),
        'global_plans', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', sp.id, 'name', sp.name, 'code', sp.code, 'plan_type', sp.plan_type,
                'description', sp.description,
                'price_per_user_per_day', COALESCE(sp.price_per_user_per_day, 2.00),
                'currency', COALESCE(NULLIF(sp.currency, ''), 'INR'),
                'max_users', COALESCE(NULLIF(sp.max_users, 0), 500),
                'server_type', COALESCE(NULLIF(sp.server_type, ''), 'professional'),
                'server_size_gb', COALESCE(NULLIF(sp.server_size_gb, 0), 50),
                'server_spec', sp.server_spec,
                'ai_enabled', COALESCE(sp.ai_enabled, TRUE),
                'ai_token_limit', COALESCE(sp.ai_token_limit, 1000000),
                'trial_days', sp.trial_days,
                'grace_period_days', sp.grace_period_days
            ) ORDER BY sp.sort_order NULLS LAST)
            FROM public.subscription_plans sp
            WHERE sp.partner_id IS NULL AND sp.is_active = TRUE
        ), '[]'::jsonb),
        'features_catalog', COALESCE((
            SELECT jsonb_agg(row_to_json(sf) ORDER BY sf.display_order)
            FROM public.subscription_features sf
        ), '[]'::jsonb)
    );
END;
$function$;

-- ----------------------------------------------------------------------------
-- 3. Scoped Subscription Plan CRUD SPs (Per-User/Day, Server Type/Size, AI Tokens, Max Users)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_upsert_plan_scoped(
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_plan_id UUID := NULLIF(BTRIM(p_payload ->> 'plan_id'), '')::UUID;
    v_name TEXT := TRIM(COALESCE(p_payload ->> 'name', ''));
    v_code TEXT := LOWER(REGEXP_REPLACE(TRIM(COALESCE(p_payload ->> 'code', '')), '[^a-z0-9_-]+', '_', 'g'));
    v_plan_type TEXT := LOWER(COALESCE(NULLIF(TRIM(p_payload ->> 'plan_type'), ''), 'erp'));
    v_desc TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'description', '')), '');
    v_offer TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'offer_text', '')), '');
    v_currency TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload ->> 'currency'), ''), 'INR'));
    v_rate_day NUMERIC(12,2) := GREATEST(COALESCE((p_payload ->> 'price_per_user_per_day')::NUMERIC, 0), 0);
    v_price_year NUMERIC(12,2) := GREATEST(COALESCE((p_payload ->> 'price_per_year')::NUMERIC, 0), 0);
    v_disc NUMERIC(5,2) := GREATEST(LEAST(COALESCE((p_payload ->> 'discount_percent')::NUMERIC, 0), 95), 0);
    v_trial INT := GREATEST(COALESCE((p_payload ->> 'trial_days')::INT, 14), 0);
    v_grace INT := GREATEST(COALESCE((p_payload ->> 'grace_period_days')::INT, 7), 0);
    v_max_users INT := GREATEST(COALESCE((p_payload ->> 'max_users')::INT, 500), 1);
    v_server_type TEXT := CASE WHEN LOWER(COALESCE(p_payload ->> 'server_type', '')) IN ('bare_metal', 'bare-metal', 'baremetal') THEN 'bare_metal' ELSE 'professional' END;
    v_server_gb INT := GREATEST(COALESCE((p_payload ->> 'server_size_gb')::INT, 50), 10);
    v_server_spec TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'server_spec', '')), '');
    v_ai_enabled BOOLEAN := COALESCE((p_payload ->> 'ai_enabled')::BOOLEAN, TRUE);
    v_ai_tokens BIGINT := CASE WHEN COALESCE((p_payload ->> 'ai_enabled')::BOOLEAN, TRUE) THEN GREATEST(COALESCE((p_payload ->> 'ai_token_limit')::BIGINT, 1000000), 0) ELSE 0 END;
    v_is_active BOOLEAN := COALESCE((p_payload ->> 'is_active')::BOOLEAN, TRUE);
    v_features JSONB := COALESCE(p_payload -> 'features', '[]'::jsonb);
    v_plan_features JSONB := COALESCE(p_payload -> 'plan_features', '[]'::jsonb);
    v_owner_partner UUID := CASE WHEN p_is_root AND p_partner_id IS NULL THEN NULL ELSE p_partner_id END;
    v_eff_year NUMERIC(12,2);
    v_existing RECORD;
    v_pf JSONB;
BEGIN
    IF v_name = '' OR v_code = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Plan name and slug code are required');
    END IF;
    IF NOT p_is_root AND v_owner_partner IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Partner context required to create subscription plans');
    END IF;
    IF v_rate_day <= 0 AND v_price_year <= 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Price per user per day must be greater than 0');
    END IF;

    IF v_server_spec IS NULL THEN
        v_server_spec := CASE WHEN v_server_type = 'bare_metal'
            THEN 'Dedicated Bare Metal • ' || v_server_gb::text || ' GB NVMe'
            ELSE 'Professional Managed Cloud • ' || v_server_gb::text || ' GB SSD'
        END;
    END IF;

    v_eff_year := CASE
        WHEN v_price_year > 0 THEN v_price_year
        ELSE ROUND(v_rate_day * v_max_users * 365.0 * (1.0 - v_disc / 100.0), 2)
    END;

    IF v_plan_id IS NOT NULL THEN
        SELECT * INTO v_existing FROM public.subscription_plans WHERE id = v_plan_id LIMIT 1;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Subscription plan not found');
        END IF;
        IF NOT p_is_root AND v_existing.partner_id IS DISTINCT FROM v_owner_partner THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Cannot modify a plan outside your partner tenant');
        END IF;

        UPDATE public.subscription_plans
        SET name = v_name,
            code = v_code,
            plan_type = v_plan_type,
            description = v_desc,
            billing_model = 'per_user_per_day',
            price_per_user_per_day = v_rate_day,
            currency = v_currency,
            price_per_month = ROUND(v_rate_day * v_max_users * 30.0, 2),
            price_per_year = v_eff_year,
            discount_percent = v_disc,
            offer_text = v_offer,
            trial_days = v_trial,
            grace_period_days = v_grace,
            max_users = v_max_users,
            server_type = v_server_type,
            server_size_gb = v_server_gb,
            server_spec = v_server_spec,
            max_storage_mb = LEAST(2147483647, v_server_gb * 1024),
            ai_enabled = v_ai_enabled,
            ai_token_limit = v_ai_tokens,
            is_active = v_is_active,
            features = v_features,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_plan_id;
    ELSE
        IF EXISTS (
            SELECT 1 FROM public.subscription_plans sp
            WHERE COALESCE(sp.partner_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(v_owner_partner, '00000000-0000-0000-0000-000000000000'::uuid)
              AND LOWER(sp.code) = v_code
        ) THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'A plan with slug code "' || v_code || '" already exists');
        END IF;

        v_plan_id := gen_random_uuid();
        INSERT INTO public.subscription_plans (
            id, partner_id, name, code, plan_type, description, billing_model,
            price_per_user_per_day, currency, price_per_month, price_per_year,
            discount_percent, offer_text, trial_days, grace_period_days,
            max_students, max_teachers, max_users, max_storage_mb,
            server_type, server_size_gb, server_spec, ai_enabled, ai_token_limit,
            is_active, features, created_by
        )
        VALUES (
            v_plan_id, v_owner_partner, v_name, v_code, v_plan_type, v_desc, 'per_user_per_day',
            v_rate_day, v_currency, ROUND(v_rate_day * v_max_users * 30.0, 2), v_eff_year,
            v_disc, v_offer, v_trial, v_grace,
            v_max_users, GREATEST(ROUND(v_max_users * 0.1)::INT, 10), v_max_users,
            LEAST(2147483647, v_server_gb * 1024),
            v_server_type, v_server_gb, v_server_spec, v_ai_enabled, v_ai_tokens,
            v_is_active, v_features, p_actor_id
        );
    END IF;

    -- Sync normalized plan_features cleanly
    IF jsonb_typeof(v_plan_features) = 'array' THEN
        FOR v_pf IN SELECT * FROM jsonb_array_elements(v_plan_features) LOOP
            INSERT INTO public.subscription_plan_features (plan_id, feature_key, is_enabled, limit_value)
            VALUES (
                v_plan_id,
                v_pf ->> 'feature_key',
                COALESCE((v_pf ->> 'is_enabled')::BOOLEAN, TRUE),
                NULLIF(v_pf ->> 'limit_value', '')::INT
            )
            ON CONFLICT (plan_id, feature_key) DO UPDATE SET
                is_enabled = EXCLUDED.is_enabled,
                limit_value = EXCLUDED.limit_value;
        END LOOP;
    END IF;

    -- Enforce server/users/AI entitlements in normalized table
    INSERT INTO public.subscription_plan_features (plan_id, feature_key, is_enabled, limit_value)
    VALUES
        (v_plan_id, 'limit.max_users', TRUE, v_max_users),
        (v_plan_id, 'limit.server_size_gb', TRUE, v_server_gb),
        (v_plan_id, 'limit.ai_token_limit', v_ai_enabled, LEAST(2147483647, v_ai_tokens)::INT),
        (v_plan_id, 'module.ai_assistant', v_ai_enabled, NULL)
    ON CONFLICT (plan_id, feature_key) DO UPDATE SET
        is_enabled = EXCLUDED.is_enabled,
        limit_value = EXCLUDED.limit_value;

    RETURN jsonb_build_object(
        'success', TRUE,
        'plan_id', v_plan_id,
        'partner_id', v_owner_partner,
        'price_per_user_per_day', v_rate_day,
        'max_users', v_max_users,
        'server_type', v_server_type,
        'server_size_gb', v_server_gb,
        'ai_enabled', v_ai_enabled,
        'ai_token_limit', v_ai_tokens
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_clone_plan_scoped(
    p_plan_id UUID,
    p_new_name TEXT DEFAULT NULL,
    p_new_code TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_src RECORD;
    v_new_id UUID := gen_random_uuid();
    v_target_partner UUID := CASE WHEN p_is_root AND p_partner_id IS NULL THEN NULL ELSE p_partner_id END;
    v_code TEXT;
    v_name TEXT;
BEGIN
    SELECT * INTO v_src FROM public.subscription_plans WHERE id = p_plan_id LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Source plan not found');
    END IF;
    IF NOT p_is_root AND v_src.partner_id IS NOT NULL AND v_src.partner_id IS DISTINCT FROM v_target_partner THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Access denied to clone another partner plan');
    END IF;

    v_name := COALESCE(NULLIF(TRIM(p_new_name), ''), v_src.name || ' Copy');
    v_code := LOWER(REGEXP_REPLACE(COALESCE(NULLIF(TRIM(p_new_code), ''), v_src.code || '_copy_' || SUBSTRING(REPLACE(v_new_id::text, '-', '') FROM 1 FOR 4)), '[^a-z0-9_-]+', '_', 'g'));

    INSERT INTO public.subscription_plans (
        id, partner_id, name, code, plan_type, description, billing_model,
        price_per_user_per_day, currency, price_per_month, price_per_year,
        discount_percent, offer_text, trial_days, grace_period_days,
        max_students, max_teachers, max_users, max_storage_mb,
        server_type, server_size_gb, server_spec, ai_enabled, ai_token_limit,
        is_active, features, created_by
    )
    VALUES (
        v_new_id, v_target_partner, v_name, v_code, v_src.plan_type, v_src.description, v_src.billing_model,
        v_src.price_per_user_per_day, v_src.currency, v_src.price_per_month, v_src.price_per_year,
        v_src.discount_percent, v_src.offer_text, v_src.trial_days, v_src.grace_period_days,
        v_src.max_students, v_src.max_teachers, v_src.max_users, v_src.max_storage_mb,
        v_src.server_type, v_src.server_size_gb, v_src.server_spec, v_src.ai_enabled, v_src.ai_token_limit,
        TRUE, v_src.features, p_actor_id
    );

    INSERT INTO public.subscription_plan_features (plan_id, feature_key, is_enabled, limit_value)
    SELECT v_new_id, feature_key, is_enabled, limit_value
    FROM public.subscription_plan_features
    WHERE plan_id = p_plan_id;

    RETURN jsonb_build_object('success', TRUE, 'plan_id', v_new_id, 'code', v_code, 'name', v_name);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_plan_scoped(
    p_plan_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_src RECORD;
BEGIN
    SELECT * INTO v_src FROM public.subscription_plans WHERE id = p_plan_id LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Plan not found');
    END IF;
    IF NOT p_is_root AND v_src.partner_id IS DISTINCT FROM p_partner_id THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Cannot delete a plan outside your partner tenant');
    END IF;
    IF EXISTS (SELECT 1 FROM public.institute_subscriptions WHERE plan_id = p_plan_id) THEN
        UPDATE public.subscription_plans SET is_active = FALSE, updated_at = NOW() WHERE id = p_plan_id;
        RETURN jsonb_build_object('success', TRUE, 'archived', TRUE, 'message', 'Plan is attached to active subscriptions and was deactivated cleanly.');
    END IF;
    DELETE FROM public.subscription_plan_features WHERE plan_id = p_plan_id;
    DELETE FROM public.subscription_plans WHERE id = p_plan_id;
    RETURN jsonb_build_object('success', TRUE, 'deleted', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_toggle_plan_scoped(
    p_plan_id UUID,
    p_is_active BOOLEAN,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_src RECORD;
BEGIN
    SELECT * INTO v_src FROM public.subscription_plans WHERE id = p_plan_id LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Plan not found');
    END IF;
    IF NOT p_is_root AND v_src.partner_id IS DISTINCT FROM p_partner_id THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Cannot modify a plan outside your partner tenant');
    END IF;
    UPDATE public.subscription_plans
    SET is_active = COALESCE(p_is_active, TRUE),
        updated_at = NOW()
    WHERE id = p_plan_id;
    RETURN jsonb_build_object('success', TRUE, 'plan_id', p_plan_id, 'is_active', COALESCE(p_is_active, TRUE));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_list_onboarding_plans(
    p_partner_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_has_partner_plans BOOLEAN := FALSE;
BEGIN
    IF p_partner_id IS NOT NULL THEN
        SELECT EXISTS (
            SELECT 1 FROM public.subscription_plans
            WHERE partner_id = p_partner_id AND is_active = TRUE AND COALESCE(plan_type, 'erp') = 'erp'
        ) INTO v_has_partner_plans;
    END IF;

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', sp.id,
            'partner_id', sp.partner_id::text,
            'name', sp.name,
            'code', sp.code,
            'plan_type', sp.plan_type,
            'description', sp.description,
            'billing_model', COALESCE(NULLIF(sp.billing_model, ''), 'per_user_per_day'),
            'price_per_user_per_day', COALESCE(sp.price_per_user_per_day, 2.00),
            'currency', COALESCE(NULLIF(sp.currency, ''), 'INR'),
            'price_per_month', sp.price_per_month,
            'price_per_year', sp.price_per_year,
            'discount_percent', sp.discount_percent,
            'offer_text', sp.offer_text,
            'trial_days', COALESCE(sp.trial_days, 14),
            'grace_period_days', COALESCE(sp.grace_period_days, 7),
            'max_users', COALESCE(NULLIF(sp.max_users, 0), 500),
            'server_type', COALESCE(NULLIF(sp.server_type, ''), 'professional'),
            'server_size_gb', COALESCE(NULLIF(sp.server_size_gb, 0), 50),
            'server_spec', COALESCE(NULLIF(sp.server_spec, ''), 'Managed Cloud Infrastructure'),
            'ai_enabled', COALESCE(sp.ai_enabled, TRUE),
            'ai_token_limit', COALESCE(sp.ai_token_limit, 1000000),
            'features', COALESCE(sp.features, '[]'::jsonb),
            'plan_features', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'feature_key', sf.feature_key,
                    'feature_name', sf.feature_name,
                    'is_enabled', COALESCE(spf.is_enabled, FALSE),
                    'limit_value', spf.limit_value
                ) ORDER BY sf.display_order)
                FROM public.subscription_features sf
                LEFT JOIN public.subscription_plan_features spf ON spf.plan_id = sp.id AND spf.feature_key = sf.feature_key
            ), '[]'::jsonb)
        ) ORDER BY sp.sort_order NULLS LAST, sp.price_per_user_per_day ASC)
        FROM public.subscription_plans sp
        WHERE sp.is_active = TRUE
          AND COALESCE(sp.plan_type, 'erp') = 'erp'
          AND (
              (v_has_partner_plans AND sp.partner_id = p_partner_id)
              OR (NOT v_has_partner_plans AND sp.partner_id IS NULL)
          )
    ), '[]'::jsonb);
END;
$$;

-- ----------------------------------------------------------------------------
-- 4. Defect 4 Fix: Safe fn_contact_submit_enquiry (no unassigned RECORD v_sla!)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_contact_submit_enquiry(p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_partner_id UUID := NULLIF(p_payload->>'partner_id', '')::UUID;
    v_institute_id UUID := NULLIF(p_payload->>'institute_id', '')::UUID;
    v_campus_id UUID := NULLIF(p_payload->>'campus_id', '')::UUID;
    v_full_name TEXT := TRIM(COALESCE(p_payload->>'full_name', ''));
    v_email TEXT := LOWER(TRIM(COALESCE(p_payload->>'email', '')));
    v_country_code TEXT := COALESCE(NULLIF(TRIM(p_payload->>'country_code'), ''), '+91');
    v_mobile_number TEXT := NULLIF(TRIM(COALESCE(p_payload->>'mobile_number', '')), '');
    v_category_code TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'category_code'), ''), 'GENERAL'));
    v_department_code TEXT := NULLIF(UPPER(TRIM(COALESCE(p_payload->>'department_code', ''))), '');
    v_subject TEXT := TRIM(COALESCE(p_payload->>'subject', ''));
    v_message TEXT := TRIM(COALESCE(p_payload->>'message', ''));
    v_form_type TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'form_type'), ''), v_category_code));
    v_source_channel TEXT := COALESCE(NULLIF(TRIM(p_payload->>'source_channel'), ''), 'Public Contact Form');
    v_language_code TEXT := COALESCE(NULLIF(TRIM(p_payload->>'language_code'), ''), 'en');
    v_visitor_ip TEXT := NULLIF(TRIM(COALESCE(p_payload->>'visitor_ip', '')), '');
    v_user_agent TEXT := NULLIF(TRIM(COALESCE(p_payload->>'user_agent', '')), '');
    v_consent BOOLEAN := COALESCE((p_payload->>'consent_accepted')::BOOLEAN, TRUE);
    v_cfg JSONB := '{}'::jsonb;
    v_pw_cfg JSONB := '{}'::jsonb;
    v_dup_window INTEGER := 5;
    v_existing_dup RECORD;
    v_has_dup BOOLEAN := FALSE;
    v_status TEXT := 'New';
    v_priority TEXT := 'Medium';
    v_assigned_to UUID := NULL;
    v_assigned_team TEXT := NULL;
    v_mapping RECORD;
    v_rule RECORD;
    v_sla RECORD;
    v_has_sla BOOLEAN := FALSE;
    v_now TIMESTAMPTZ := NOW();
    v_first_due TIMESTAMPTZ;
    v_res_due TIMESTAMPTZ;
    v_ref TEXT;
    v_query_id UUID;
    v_msg_id UUID;
    v_cat_label TEXT;
BEGIN
    IF v_partner_id IS NULL AND v_institute_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.institutes WHERE id = v_institute_id AND deleted_at IS NULL)
           AND EXISTS (SELECT 1 FROM public.federated_partners WHERE id = v_institute_id AND deleted_at IS NULL) THEN
            v_partner_id := v_institute_id;
            v_institute_id := NULL;
        END IF;
    END IF;

    IF v_partner_id IS NOT NULL THEN
        IF v_campus_id = v_partner_id OR NOT EXISTS (SELECT 1 FROM public.campuses WHERE id = v_campus_id) THEN
            v_campus_id := NULL;
        END IF;
        v_institute_id := NULL;
    ELSIF v_institute_id IS NULL THEN
        SELECT id INTO v_institute_id FROM public.institutes WHERE deleted_at IS NULL ORDER BY created_at ASC LIMIT 1;
    END IF;

    IF v_full_name = '' OR v_email = '' OR v_subject = '' OR v_message = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Full name, email, subject, and message are required.');
    END IF;

    IF v_partner_id IS NOT NULL THEN
        v_pw_cfg := public.fn_get_public_website_config('partner', v_partner_id);
        v_cfg := jsonb_build_object(
            'contact_email', v_pw_cfg -> 'contact_config' ->> 'email',
            'contact_phone', v_pw_cfg -> 'contact_config' ->> 'phone',
            'support_hours', COALESCE(v_pw_cfg -> 'contact_config' ->> 'support_hours', 'Mon - Sat: 9:00 AM - 6:00 PM'),
            'default_status', 'New',
            'default_priority', 'Medium',
            'auto_ack_enabled', TRUE
        );
    ELSE
        SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
        INTO v_cfg
        FROM public.contact_page_configs
        WHERE institute_id = v_institute_id
        LIMIT 1;
    END IF;

    v_dup_window := GREATEST(COALESCE((v_cfg->>'duplicate_window_minutes')::INTEGER, 5), 1);
    v_status := COALESCE(NULLIF(v_cfg->>'default_status', ''), 'New');
    v_priority := COALESCE(NULLIF(v_cfg->>'default_priority', ''), 'Medium');

    IF NOT COALESCE((p_payload->>'allow_duplicate')::BOOLEAN, FALSE) THEN
        SELECT id, reference_number, status, created_at
        INTO v_existing_dup
        FROM public.contact_queries
        WHERE ((v_partner_id IS NOT NULL AND partner_id = v_partner_id) OR (v_partner_id IS NULL AND institute_id = v_institute_id))
          AND LOWER(email) = v_email
          AND created_at >= (v_now - make_interval(mins => v_dup_window))
          AND (
              LOWER(TRIM(subject)) = LOWER(v_subject)
              OR LOWER(TRIM(message)) = LOWER(v_message)
          )
        ORDER BY created_at DESC
        LIMIT 1;
        v_has_dup := FOUND;

        IF v_has_dup THEN
            RETURN jsonb_build_object(
                'success', FALSE,
                'is_duplicate', TRUE,
                'existing_reference', v_existing_dup.reference_number,
                'existing_id', v_existing_dup.id,
                'error', 'A matching enquiry (' || v_existing_dup.reference_number || ') was already submitted recently.'
            );
        END IF;
    END IF;

    IF v_institute_id IS NOT NULL THEN
        SELECT * INTO v_mapping
        FROM public.contact_department_mappings
        WHERE institute_id = v_institute_id AND is_active = TRUE AND category_code = v_category_code
        ORDER BY sort_order ASC LIMIT 1;

        IF FOUND THEN
            v_department_code := COALESCE(v_department_code, v_mapping.department_code);
            v_priority := COALESCE(NULLIF(p_payload->>'priority', ''), v_mapping.default_priority, v_priority);
            v_assigned_team := COALESCE(v_mapping.team_name, v_assigned_team);
            IF v_mapping.auto_assign_mode IN ('DEPARTMENT_HEAD', 'SPECIFIC_STAFF') THEN
                v_assigned_to := v_mapping.head_profile_id;
            ELSIF v_mapping.auto_assign_mode = 'LEAST_LOADED' THEN
                SELECT p.id INTO v_assigned_to
                FROM public.profiles p
                LEFT JOIN (
                    SELECT assigned_to, COUNT(*) AS open_cnt
                    FROM public.contact_queries
                    WHERE institute_id = v_institute_id AND status NOT IN ('Resolved', 'Closed', 'Spam')
                    GROUP BY assigned_to
                ) q ON q.assigned_to = p.id
                WHERE p.institute_id = v_institute_id
                  AND LOWER(p.role) IN ('admin', 'super_admin', 'staff', 'director', 'principal')
                  AND COALESCE(p.status, 'Active') IN ('Active', 'ACTIVE', 'active')
                ORDER BY COALESCE(q.open_cnt, 0) ASC, p.created_at ASC
                LIMIT 1;
            END IF;
        END IF;

        FOR v_rule IN
            SELECT * FROM public.contact_automation_rules
            WHERE institute_id = v_institute_id AND trigger_event = 'ON_ENQUIRY_SUBMITTED' AND is_active = TRUE
            ORDER BY execution_order ASC, created_at ASC
        LOOP
            IF (v_rule.condition_json->>'category_code' IS NULL OR UPPER(v_rule.condition_json->>'category_code') = v_category_code)
               AND (v_rule.condition_json->>'department_code' IS NULL OR UPPER(v_rule.condition_json->>'department_code') = COALESCE(v_department_code, 'GENERAL'))
               AND (v_rule.condition_json->>'keyword' IS NULL OR (v_subject || ' ' || v_message) ILIKE ('%' || (v_rule.condition_json->>'keyword') || '%'))
            THEN
                IF NULLIF(v_rule.action_json->>'set_priority', '') IS NOT NULL AND NULLIF(p_payload->>'priority', '') IS NULL THEN
                    v_priority := v_rule.action_json->>'set_priority';
                END IF;
                IF NULLIF(v_rule.action_json->>'set_team', '') IS NOT NULL THEN
                    v_assigned_team := v_rule.action_json->>'set_team';
                END IF;
                IF NULLIF(v_rule.action_json->>'set_department_code', '') IS NOT NULL THEN
                    v_department_code := UPPER(v_rule.action_json->>'set_department_code');
                END IF;
                IF NULLIF(v_rule.action_json->>'assign_to', '') IS NOT NULL THEN
                    v_assigned_to := (v_rule.action_json->>'assign_to')::UUID;
                END IF;
            END IF;
        END LOOP;

        SELECT * INTO v_sla
        FROM public.contact_sla_policies
        WHERE institute_id = v_institute_id AND is_active = TRUE
          AND (campus_id IS NULL OR campus_id = v_campus_id)
          AND (category_code IS NULL OR UPPER(category_code) = v_category_code)
          AND (department_code IS NULL OR UPPER(department_code) = COALESCE(v_department_code, 'GENERAL'))
          AND (priority IS NULL OR LOWER(priority) = LOWER(v_priority))
        ORDER BY
            (CASE WHEN campus_id IS NOT NULL THEN 1 ELSE 0 END) DESC,
            (CASE WHEN category_code IS NOT NULL THEN 1 ELSE 0 END) DESC,
            (CASE WHEN department_code IS NOT NULL THEN 1 ELSE 0 END) DESC,
            (CASE WHEN priority IS NOT NULL THEN 1 ELSE 0 END) DESC,
            is_default DESC, created_at DESC
        LIMIT 1;
        v_has_sla := FOUND;
    END IF;

    v_department_code := COALESCE(v_department_code, 'GENERAL');
    IF v_assigned_to IS NOT NULL AND v_status IN ('New', 'Pending') THEN
        v_status := 'Assigned';
    END IF;

    IF v_has_sla THEN
        v_first_due := public.fn_contact_add_business_minutes(
            v_now, v_sla.first_response_minutes, v_sla.working_hours_only,
            v_sla.working_days, v_sla.work_start_time, v_sla.work_end_time, v_sla.timezone, v_sla.holidays
        );
        v_res_due := public.fn_contact_add_business_minutes(
            v_now, v_sla.resolution_minutes, v_sla.working_hours_only,
            v_sla.working_days, v_sla.work_start_time, v_sla.work_end_time, v_sla.timezone, v_sla.holidays
        );
    ELSE
        v_first_due := v_now + INTERVAL '24 hours';
        v_res_due := v_now + INTERVAL '72 hours';
    END IF;

    IF v_partner_id IS NOT NULL THEN
        v_ref := 'PRT-' || to_char(v_now, 'YYYYMMDD') || '-' || upper(substr(md5(gen_random_uuid()::text), 1, 6));
    ELSE
        v_ref := public.fn_contact_generate_reference(v_institute_id);
    END IF;

    IF v_institute_id IS NOT NULL THEN
        SELECT lv.value_name INTO v_cat_label
        FROM public.lookup_values lv
        JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
        WHERE lk.institute_id = v_institute_id
          AND lk.key_code = 'CONTACT_ENQUIRY_CATEGORY'
          AND UPPER(lv.value_code) = v_category_code
        LIMIT 1;
    ELSE
        SELECT pv.value_name INTO v_cat_label
        FROM public.platform_lookup_values pv
        JOIN public.platform_lookup_keys pk ON pk.id = pv.lookup_key_id
        WHERE pk.key_code IN ('CONTACT_ENQUIRY_CATEGORY', 'CONTACT_CATEGORY')
          AND UPPER(pv.value_code) = v_category_code
        LIMIT 1;
    END IF;

    INSERT INTO public.contact_queries (
        reference_number, institute_id, partner_id, campus_id,
        full_name, email, country_code, mobile_number,
        category_code, department_code, form_type, subject, message,
        source_channel, language_code, status, priority, assigned_to, assigned_team,
        assigned_at, first_response_due_at, resolution_due_at, sla_status,
        visitor_ip, user_agent, consent_accepted, last_activity_at, metadata
    ) VALUES (
        v_ref, v_institute_id, v_partner_id, v_campus_id,
        v_full_name, v_email, v_country_code, v_mobile_number,
        v_category_code, v_department_code, v_form_type, v_subject, v_message,
        v_source_channel, v_language_code, v_status, v_priority, v_assigned_to, v_assigned_team,
        CASE WHEN v_assigned_to IS NOT NULL THEN v_now ELSE NULL END,
        v_first_due, v_res_due, 'On Track',
        v_visitor_ip, v_user_agent, v_consent, v_now,
        COALESCE(p_payload->'metadata', '{}'::jsonb) || jsonb_build_object(
            'category_label', COALESCE(v_cat_label, v_category_code),
            'portal_scope', CASE WHEN v_partner_id IS NOT NULL THEN 'partner' ELSE 'institute' END
        )
    )
    RETURNING id INTO v_query_id;

    INSERT INTO public.contact_enquiry_messages (
        query_id, institute_id, partner_id, entry_type, is_internal, sender_type, sender_name, sender_email,
        subject, body_text, delivery_status, created_at
    ) VALUES (
        v_query_id, v_institute_id, v_partner_id, 'VISITOR_SUBMISSION', FALSE, 'VISITOR', v_full_name, v_email,
        v_subject, v_message, 'RECEIVED', v_now
    )
    RETURNING id INTO v_msg_id;

    IF v_assigned_to IS NOT NULL OR v_assigned_team IS NOT NULL THEN
        INSERT INTO public.contact_assignment_history (
            query_id, institute_id, partner_id, new_assigned_to, new_team, new_department, reason
        ) VALUES (
            v_query_id, v_institute_id, v_partner_id, v_assigned_to, v_assigned_team, v_department_code, 'Automatic intake routing'
        );
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'query_id', v_query_id,
        'message_id', v_msg_id,
        'reference_number', v_ref,
        'institute_id', v_institute_id,
        'partner_id', v_partner_id,
        'status', v_status,
        'priority', v_priority,
        'category_code', v_category_code,
        'category_label', COALESCE(v_cat_label, v_category_code),
        'department_code', v_department_code,
        'assigned_to', v_assigned_to,
        'assigned_team', v_assigned_team,
        'first_response_due_at', v_first_due,
        'resolution_due_at', v_res_due,
        'auto_ack_enabled', COALESCE((v_cfg->>'auto_ack_enabled')::BOOLEAN, TRUE),
        'auto_ack_template_code', COALESCE(NULLIF(v_cfg->>'auto_ack_template_code', ''), 'CONTACT_AUTO_ACK'),
        'support_email', v_cfg->>'contact_email',
        'support_phone', v_cfg->>'contact_phone',
        'support_hours', v_cfg->>'support_hours',
        'created_at', v_now
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 5. Defects 5 & 6 Fixes: Safe Partner-Aware Live Chat SPs
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_lc_get_ai_chat_context(
    p_conversation_id UUID,
    p_institute_id UUID DEFAULT NULL,
    p_limit INTEGER DEFAULT 24
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_hist JSONB := '[]'::jsonb;
    v_sch_name TEXT := NULL;
    v_sch_phone TEXT := NULL;
    v_sch_email TEXT := NULL;
    v_has_sch BOOLEAN := FALSE;
    v_partner_id UUID := NULL;
    v_fp_name TEXT := NULL;
    v_fp_phone TEXT := NULL;
    v_fp_email TEXT := NULL;
    v_pw_name TEXT := NULL;
    v_pw_cfg JSONB := '{}'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(sub.row_obj ORDER BY sub.created_at ASC), '[]'::jsonb)
    INTO v_hist
    FROM (
        SELECT jsonb_build_object(
            'sender_type', m.sender_type,
            'body_text', m.body_text
        ) AS row_obj,
        m.created_at
        FROM public.live_chat_messages m
        WHERE m.conversation_id = p_conversation_id
          AND m.is_internal = FALSE
        ORDER BY m.created_at ASC
        LIMIT GREATEST(1, COALESCE(p_limit, 24))
    ) sub;

    IF p_institute_id IS NOT NULL THEN
        SELECT name, phone, owner_email
        INTO v_sch_name, v_sch_phone, v_sch_email
        FROM public.institutes
        WHERE id = p_institute_id
        LIMIT 1;
        v_has_sch := FOUND AND v_sch_name IS NOT NULL;
    END IF;

    IF NOT v_has_sch THEN
        SELECT c.partner_id INTO v_partner_id
        FROM public.live_chat_conversations c
        WHERE c.id = p_conversation_id
        LIMIT 1;

        IF v_partner_id IS NOT NULL THEN
            SELECT fp.company_name,
                   COALESCE(NULLIF(BTRIM(fp.support_phone), ''), NULLIF(BTRIM(fp.owner_phone), '')),
                   COALESCE(NULLIF(BTRIM(fp.support_email), ''), NULLIF(BTRIM(fp.owner_email), ''))
            INTO v_fp_name, v_fp_phone, v_fp_email
            FROM public.federated_partners fp
            WHERE fp.id = v_partner_id
            LIMIT 1;

            SELECT brand_name, COALESCE(contact_config, '{}'::jsonb)
            INTO v_pw_name, v_pw_cfg
            FROM public.public_website_configs
            WHERE scope_type = 'partner' AND scope_id = v_partner_id
            LIMIT 1;

            RETURN jsonb_build_object(
                'history', v_hist,
                'institution', jsonb_build_object(
                    'name', COALESCE(NULLIF(BTRIM(v_pw_name), ''), NULLIF(BTRIM(v_fp_name), ''), 'Partner Portal'),
                    'phone', COALESCE(NULLIF(BTRIM(v_pw_cfg ->> 'phone'), ''), v_fp_phone, ''),
                    'owner_email', COALESCE(NULLIF(BTRIM(v_pw_cfg ->> 'email'), ''), v_fp_email, '')
                )
            );
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'history', v_hist,
        'institution', CASE
            WHEN v_has_sch THEN jsonb_build_object('name', v_sch_name, 'phone', COALESCE(v_sch_phone, ''), 'owner_email', COALESCE(v_sch_email, ''))
            ELSE jsonb_build_object('name', 'Platform Portal')
        END
    );
END;
$$;

ALTER TABLE IF EXISTS public.live_chat_messages
    ADD COLUMN IF NOT EXISTS partner_id UUID NULL;
ALTER TABLE IF EXISTS public.live_chat_assignment_history
    ADD COLUMN IF NOT EXISTS partner_id UUID NULL;

CREATE OR REPLACE FUNCTION public.fn_lc_save_ai_message(
    p_conversation_id uuid,
    p_institute_id uuid,
    p_assistant_name text,
    p_body_text text,
    p_quick_actions jsonb DEFAULT '[]'::jsonb,
    p_kb_sources jsonb DEFAULT '[]'::jsonb,
    p_ai_model text DEFAULT NULL::text,
    p_prompt_tokens integer DEFAULT 0,
    p_completion_tokens integer DEFAULT 0,
    p_latency_ms integer DEFAULT 0,
    p_mark_ai_handled boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_ai RECORD;
    v_partner_id UUID := NULL;
BEGIN
    IF p_institute_id IS NULL THEN
        SELECT partner_id INTO v_partner_id FROM public.live_chat_conversations WHERE id = p_conversation_id LIMIT 1;
    END IF;

    INSERT INTO public.live_chat_messages (
        conversation_id, institute_id, partner_id, sender_type, is_internal, sender_name, body_text,
        quick_actions, knowledge_sources, ai_model, prompt_tokens, completion_tokens, latency_ms
    ) VALUES (
        p_conversation_id, p_institute_id, v_partner_id, 'AI', FALSE, COALESCE(NULLIF(TRIM(p_assistant_name), ''), 'EduAI'), p_body_text,
        COALESCE(p_quick_actions, '[]'::jsonb), COALESCE(p_kb_sources, '[]'::jsonb), p_ai_model,
        COALESCE(p_prompt_tokens, 0), COALESCE(p_completion_tokens, 0), COALESCE(p_latency_ms, 0)
    )
    RETURNING id, sender_type, sender_name, body_text, quick_actions, knowledge_sources, ai_model, created_at
    INTO v_ai;

    IF p_ai_model IS DISTINCT FROM 'maintenance-notice' THEN
        UPDATE public.live_chat_conversations
        SET first_response_at = COALESCE(first_response_at, NOW()),
            first_response_by = COALESCE(first_response_by, 'AI'),
            ai_handled = CASE WHEN p_mark_ai_handled THEN TRUE ELSE ai_handled END,
            last_message_preview = LEFT(p_body_text, 140),
            last_activity_at = NOW()
        WHERE id = p_conversation_id;
    END IF;

    RETURN jsonb_build_object(
        'id', v_ai.id,
        'sender_type', v_ai.sender_type,
        'sender_name', v_ai.sender_name,
        'body_text', v_ai.body_text,
        'quick_actions', v_ai.quick_actions,
        'knowledge_sources', v_ai.knowledge_sources,
        'ai_model', v_ai.ai_model,
        'created_at', v_ai.created_at
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_set_handover_unavailable(
    p_conversation_id uuid,
    p_institute_id uuid,
    p_category_code text DEFAULT NULL::text,
    p_department_code text DEFAULT NULL::text,
    p_ai_summary jsonb DEFAULT NULL::jsonb,
    p_notice_msg text DEFAULT ''::text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_sys RECORD;
    v_partner_id UUID := NULL;
BEGIN
    IF p_institute_id IS NULL THEN
        SELECT partner_id INTO v_partner_id FROM public.live_chat_conversations WHERE id = p_conversation_id LIMIT 1;
    END IF;

    UPDATE public.live_chat_conversations
    SET handover_status = 'SUPPORT_UNAVAILABLE',
        mode = 'HYBRID',
        ai_handled = TRUE,
        ring_status = CASE WHEN ring_status = 'RINGING' THEN 'CANCELLED' ELSE ring_status END,
        category_code = COALESCE(NULLIF(TRIM(p_category_code), ''), category_code),
        department_code = COALESCE(NULLIF(TRIM(p_department_code), ''), department_code),
        ai_summary = COALESCE(p_ai_summary, ai_summary),
        last_activity_at = NOW(),
        updated_at = NOW()
    WHERE id = p_conversation_id;

    INSERT INTO public.live_chat_messages (
        conversation_id, institute_id, partner_id, sender_type, is_internal, sender_name, body_text
    ) VALUES (
        p_conversation_id, p_institute_id, v_partner_id, 'SYSTEM', FALSE, 'System', p_notice_msg
    )
    RETURNING id, sender_type, sender_name, body_text, created_at
    INTO v_sys;

    RETURN jsonb_build_object(
        'id', v_sys.id,
        'sender_type', v_sys.sender_type,
        'sender_name', v_sys.sender_name,
        'body_text', v_sys.body_text,
        'created_at', v_sys.created_at
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_request_human_handover(
    p_conversation_id uuid,
    p_session_token text,
    p_payload jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_conv RECORD;
    v_visitor RECORD;
    v_cfg JSONB := '{}'::jsonb;
    v_strategy TEXT := 'LEAST_ACTIVE';
    v_dept TEXT;
    v_cat TEXT;
    v_agent_id UUID := NULL;
    v_agent_name TEXT := NULL;
    v_team_id UUID := NULL;
    v_online_ok BOOLEAN := TRUE;
    v_new_handover TEXT;
    v_new_status TEXT;
    v_sys_text TEXT;
    v_summary JSONB := p_payload->'ai_summary';
BEGIN
    SELECT * INTO v_conv FROM public.live_chat_conversations WHERE id = p_conversation_id LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    SELECT * INTO v_visitor FROM public.live_chat_visitors WHERE id = v_conv.visitor_id LIMIT 1;
    IF NOT FOUND OR v_visitor.session_token <> TRIM(COALESCE(p_session_token, '')) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Session verification failed');
    END IF;

    IF NULLIF(TRIM(p_payload->>'full_name'), '') IS NOT NULL OR NULLIF(TRIM(p_payload->>'email'), '') IS NOT NULL THEN
        UPDATE public.live_chat_visitors
        SET full_name = COALESCE(NULLIF(TRIM(p_payload->>'full_name'), ''), full_name),
            email = COALESCE(NULLIF(LOWER(TRIM(p_payload->>'email')), ''), email),
            mobile_number = COALESCE(NULLIF(TRIM(p_payload->>'mobile_number'), ''), mobile_number),
            visitor_type = 'Identified',
            updated_at = NOW()
        WHERE id = v_visitor.id;
    END IF;

    v_cat := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'category_code'), ''), v_conv.category_code, 'GENERAL'));
    v_dept := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'department_code'), ''), v_conv.department_code, 'GENERAL'));

    IF v_conv.institute_id IS NOT NULL THEN
        SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
        INTO v_cfg FROM public.live_chat_configs WHERE institute_id = v_conv.institute_id LIMIT 1;

        v_online_ok := COALESCE((v_cfg->'operations'->>'live_chat_online')::BOOLEAN, TRUE);
        v_strategy := UPPER(COALESCE(v_cfg->'operations'->>'assignment_strategy', 'LEAST_ACTIVE'));

        IF v_online_ok THEN
            SELECT ap.profile_id, p.full_name
            INTO v_agent_id, v_agent_name
            FROM public.live_chat_agent_profiles ap
            JOIN public.profiles p ON p.id = ap.profile_id
            LEFT JOIN (
                SELECT assigned_agent_id, COUNT(*) AS active_cnt
                FROM public.live_chat_conversations
                WHERE institute_id = v_conv.institute_id AND status NOT IN ('Resolved', 'Closed')
                GROUP BY assigned_agent_id
            ) ac ON ac.assigned_agent_id = ap.profile_id
            WHERE ap.institute_id = v_conv.institute_id
              AND ap.is_enabled = TRUE
              AND ap.availability = 'Available'
              AND COALESCE(ac.active_cnt, 0) < ap.max_concurrent_chats
            ORDER BY
                CASE WHEN ap.departments ? v_dept THEN 0 ELSE 1 END ASC,
                CASE WHEN v_strategy = 'ROUND_ROBIN' THEN EXTRACT(EPOCH FROM COALESCE(ap.last_assigned_at, '1970-01-01'::timestamptz))
                     ELSE COALESCE(ac.active_cnt, 0)::NUMERIC END ASC,
                ap.profile_id ASC
            LIMIT 1;
        END IF;

        SELECT id INTO v_team_id
        FROM public.live_chat_teams
        WHERE institute_id = v_conv.institute_id AND is_active = TRUE
        ORDER BY (CASE WHEN department_code = v_dept THEN 0 ELSE 1 END) ASC, created_at ASC
        LIMIT 1;
    ELSIF v_conv.partner_id IS NOT NULL THEN
        -- Partner portal handover: resolve active partner team advisor from platform_users
        v_online_ok := TRUE;
        SELECT pu.id, pu.full_name
        INTO v_agent_id, v_agent_name
        FROM public.platform_users pu
        LEFT JOIN (
            SELECT assigned_agent_id, COUNT(*) AS active_cnt
            FROM public.live_chat_conversations
            WHERE partner_id = v_conv.partner_id AND status NOT IN ('Resolved', 'Closed')
            GROUP BY assigned_agent_id
        ) ac ON ac.assigned_agent_id = pu.id
        WHERE pu.partner_id = v_conv.partner_id
          AND pu.deleted_at IS NULL
          AND LOWER(COALESCE(pu.status, 'active')) IN ('active', 'approved')
        ORDER BY COALESCE(ac.active_cnt, 0) ASC, pu.created_at ASC
        LIMIT 1;
    END IF;

    IF NOT v_online_ok THEN
        v_new_handover := 'SUPPORT_UNAVAILABLE';
        v_new_status := 'Waiting';
        v_sys_text := 'Human advisors are currently offline. You can continue chatting with our AI Assistant or leave an enquiry.';
    ELSIF v_agent_id IS NOT NULL THEN
        v_new_handover := 'AGENT_ASSIGNED';
        v_new_status := 'Open';
        v_sys_text := 'Connecting you to support advisor ' || COALESCE(v_agent_name, 'Advisor') || '.';
        IF v_conv.institute_id IS NOT NULL THEN
            UPDATE public.live_chat_agent_profiles SET last_assigned_at = NOW() WHERE profile_id = v_agent_id;
        END IF;
    ELSE
        v_new_handover := 'WAITING_FOR_AGENT';
        v_new_status := 'Waiting';
        v_sys_text := 'All advisors are currently assisting other visitors. You are in the priority queue.';
    END IF;

    UPDATE public.live_chat_conversations
    SET mode = 'HYBRID',
        status = v_new_status,
        handover_status = v_new_handover,
        category_code = v_cat,
        department_code = v_dept,
        assigned_agent_id = COALESCE(v_agent_id, assigned_agent_id),
        assigned_team_id = COALESCE(v_team_id, assigned_team_id),
        assigned_at = CASE WHEN v_agent_id IS NOT NULL THEN NOW() ELSE assigned_at END,
        ai_summary = COALESCE(v_summary, ai_summary),
        last_activity_at = NOW(),
        updated_at = NOW()
    WHERE id = v_conv.id;

    INSERT INTO public.live_chat_assignment_history (
        conversation_id, institute_id, partner_id, previous_agent_id, new_agent_id, new_team_id, strategy, reason
    ) VALUES (
        v_conv.id, v_conv.institute_id, v_conv.partner_id, v_conv.assigned_agent_id, v_agent_id, v_team_id, v_strategy, 'Visitor requested human handover'
    );

    INSERT INTO public.live_chat_messages (
        conversation_id, institute_id, partner_id, sender_type, is_internal, sender_name, body_text
    ) VALUES (
        v_conv.id, v_conv.institute_id, v_conv.partner_id, 'SYSTEM', FALSE, 'System', v_sys_text
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'conversation_id', v_conv.id,
        'reference_number', v_conv.reference_number,
        'handover_status', v_new_handover,
        'status', v_new_status,
        'assigned_agent_id', v_agent_id,
        'assigned_agent_name', v_agent_name,
        'system_message', v_sys_text,
        'support_available', v_online_ok
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 6. Defect 9 Fixes: Public Self-Onboarding & Upgraded Partner Institute Onboarding SPs
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_public_institute_check_onboarding_availability(
    p_name TEXT DEFAULT NULL,
    p_admin_email TEXT DEFAULT NULL,
    p_subdomain TEXT DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_name TEXT := NULLIF(TRIM(COALESCE(p_name, '')), '');
    v_email TEXT := NULLIF(LOWER(TRIM(COALESCE(p_admin_email, ''))), '');
    v_dom TEXT := NULLIF(LOWER(REGEXP_REPLACE(TRIM(COALESCE(p_subdomain, '')), '^https?://', '', 'i')), '');
    v_name_ok BOOLEAN := TRUE;
    v_email_ok BOOLEAN := TRUE;
    v_dom_ok BOOLEAN := TRUE;
    v_suggested_code TEXT;
    v_suggested_dom TEXT;
    v_slug TEXT;
BEGIN
    IF v_name IS NOT NULL THEN
        SELECT NOT EXISTS (
            SELECT 1 FROM public.institutes i
            WHERE i.deleted_at IS NULL
              AND LOWER(TRIM(i.name)) = LOWER(v_name)
              AND (p_partner_id IS NULL OR i.partner_id = p_partner_id OR i.partner_id IS NULL)
        ) INTO v_name_ok;
    END IF;

    IF v_email IS NOT NULL THEN
        SELECT NOT EXISTS (
            SELECT 1 FROM public.profiles p WHERE LOWER(p.email) = v_email
        ) AND NOT EXISTS (
            SELECT 1 FROM public.institutes i WHERE i.deleted_at IS NULL AND LOWER(COALESCE(i.owner_email, '')) = v_email
        ) INTO v_email_ok;
    END IF;

    IF v_dom IS NOT NULL THEN
        SELECT NOT EXISTS (
            SELECT 1 FROM public.institute_domains d
            JOIN public.institutes s ON s.id = d.institute_id
            WHERE LOWER(TRIM(d.domain)) = v_dom AND d.is_active = TRUE AND s.deleted_at IS NULL
        ) AND NOT EXISTS (
            SELECT 1 FROM public.institutes s WHERE s.deleted_at IS NULL AND LOWER(COALESCE(s.custom_domain, '')) = v_dom
        ) INTO v_dom_ok;
    END IF;

    v_slug := REGEXP_REPLACE(LOWER(COALESCE(v_name, 'new-campus')), '[^a-z0-9]+', '-', 'g');
    v_slug := TRIM(BOTH '-' FROM v_slug);
    IF v_slug = '' THEN v_slug := 'new-campus'; END IF;
    v_suggested_code := 'INS-' || UPPER(SUBSTRING(REGEXP_REPLACE(v_slug, '-', '', 'g') FROM 1 FOR 4)) || '-' || SUBSTRING(UPPER(REPLACE(gen_random_uuid()::text, '-', '')) FROM 1 FOR 4);
    v_suggested_dom := v_slug || '.edushamiit.in';

    RETURN jsonb_build_object(
        'success', TRUE,
        'name_available', v_name_ok,
        'email_available', v_email_ok,
        'domain_available', v_dom_ok,
        'suggested_code', v_suggested_code,
        'suggested_domain', v_suggested_dom
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_register_institute_and_invite(
    p_name text,
    p_institute_code text,
    p_address text,
    p_phone text,
    p_institute_email text,
    p_board text,
    p_admin_name text,
    p_admin_email text,
    p_admin_phone text,
    p_plan_code text,
    p_billing_cycle text,
    p_custom_domain text,
    p_branding jsonb,
    p_academic_config jsonb,
    p_feature_overrides jsonb,
    p_invitation_token_hash text,
    p_actor_id uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_require_activation boolean DEFAULT TRUE
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_institute_id UUID := gen_random_uuid();
    v_partner_id UUID := p_partner_id;
    v_plan RECORD;
    v_sub_id UUID;
    v_status TEXT;
    v_target_active_status TEXT;
    v_period_end TIMESTAMPTZ;
    v_trial_end TIMESTAMPTZ := NULL;
    v_activated_at TIMESTAMPTZ := NULL;
    v_trial_starts_at TIMESTAMPTZ := NULL;
    v_inv_id UUID;
    v_clean_code TEXT;
    v_clean_domain TEXT;
    v_clean_owner_email TEXT;
    v_conflict_id UUID;
    v_conflict_active BOOLEAN;
    v_conflict_deleted TIMESTAMPTZ;
    v_conflict_status TEXT;
    v_domain_res JSONB;
    v_ov JSONB;
    v_unit_price NUMERIC(12,2);
    v_max_users INT;
BEGIN
    IF v_partner_id IS NULL AND p_actor_id IS NOT NULL THEN
        SELECT pu.partner_id INTO v_partner_id FROM public.platform_users pu WHERE pu.id = p_actor_id LIMIT 1;
    END IF;

    IF NULLIF(TRIM(p_name), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Institute name is required');
    END IF;
    IF EXISTS (
        SELECT 1 FROM public.institutes
        WHERE LOWER(TRIM(name)) = LOWER(TRIM(p_name))
          AND deleted_at IS NULL
          AND ((v_partner_id IS NULL AND partner_id IS NULL) OR partner_id = v_partner_id)
    ) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'An institute with this name already exists in your organization');
    END IF;

    v_clean_owner_email := LOWER(TRIM(COALESCE(p_admin_email, '')));
    IF v_clean_owner_email = '' OR v_clean_owner_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'A valid primary admin email is required');
    END IF;

    v_clean_code := COALESCE(NULLIF(UPPER(TRIM(p_institute_code)), ''), 'INS-' || UPPER(SUBSTRING(REPLACE(v_institute_id::text, '-', '') FROM 1 FOR 6)));
    IF EXISTS (SELECT 1 FROM public.institutes WHERE UPPER(TRIM(institute_code)) = v_clean_code AND deleted_at IS NULL) THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'Institute code already exists');
    END IF;

    v_clean_domain := NULLIF(LOWER(REGEXP_REPLACE(REGEXP_REPLACE(SPLIT_PART(SPLIT_PART(REGEXP_REPLACE(TRIM(COALESCE(p_custom_domain, '')), '^https?://', '', 'i'), '/', 1), '?', 1), ':\d+$', ''), '\.+$', '')), '');
    IF v_clean_domain IS NOT NULL THEN
        IF v_clean_domain !~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$' THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Enter a valid custom domain (e.g. portal.institute.edu)');
        END IF;
        SELECT d.id, d.is_active, s.deleted_at, LOWER(COALESCE(s.subscription_status, 'active'))
        INTO v_conflict_id, v_conflict_active, v_conflict_deleted, v_conflict_status
        FROM public.institute_domains d
        LEFT JOIN public.institutes s ON s.id = d.institute_id
        WHERE LOWER(TRIM(d.domain)) = v_clean_domain
        LIMIT 1;
        IF v_conflict_id IS NOT NULL
           AND COALESCE(v_conflict_active, FALSE) IS TRUE
           AND v_conflict_deleted IS NULL
           AND COALESCE(v_conflict_status, 'active') NOT IN ('terminated', 'cancelled', 'archived') THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', format('Domain "%s" is already bound to another active institution', v_clean_domain));
        END IF;
    END IF;

    -- Prefer Partner-scoped plan matching p_plan_code before falling back to Global catalog
    SELECT * INTO v_plan FROM public.subscription_plans
    WHERE LOWER(code) = LOWER(COALESCE(p_plan_code, 'premium'))
      AND (v_partner_id IS NULL OR partner_id = v_partner_id OR partner_id IS NULL)
    ORDER BY (partner_id IS NOT DISTINCT FROM v_partner_id) DESC NULLS LAST, partner_id DESC NULLS LAST
    LIMIT 1;

    IF NOT FOUND THEN
        SELECT * INTO v_plan FROM public.subscription_plans
        WHERE COALESCE(plan_type, 'erp') = 'erp'
          AND (v_partner_id IS NULL OR partner_id = v_partner_id OR partner_id IS NULL)
        ORDER BY (partner_id IS NOT DISTINCT FROM v_partner_id) DESC NULLS LAST, sort_order NULLS LAST
        LIMIT 1;
    END IF;

    IF LOWER(COALESCE(p_billing_cycle, 'trial')) = 'trial' THEN
        v_target_active_status := 'trial';
        v_trial_end := NOW() + make_interval(days => GREATEST(COALESCE(v_plan.trial_days, 14), 1));
        v_period_end := v_trial_end;
    ELSE
        v_target_active_status := 'active';
        v_period_end := NOW() + INTERVAL '365 days';
    END IF;

    IF COALESCE(p_require_activation, TRUE) THEN
        v_status := 'pending_activation';
        v_activated_at := NULL;
        v_trial_starts_at := NULL;
    ELSE
        v_status := v_target_active_status;
        v_activated_at := NOW();
        v_trial_starts_at := CASE WHEN v_status = 'trial' THEN NOW() ELSE NULL END;
    END IF;

    v_max_users := COALESCE(NULLIF((p_academic_config ->> 'max_users')::INT, 0), NULLIF(v_plan.max_users, 0), 500);
    v_unit_price := COALESCE(
        NULLIF((p_academic_config ->> 'total_amount')::NUMERIC, 0),
        NULLIF(v_plan.price_per_year, 0),
        ROUND(COALESCE(v_plan.price_per_user_per_day, 2.00) * v_max_users * 365.0, 2),
        0
    );

    INSERT INTO public.institutes (
        id, name, institute_code, institute_email, address, phone, board, custom_domain,
        branding, academic_config, subscription_status, subscription_tier,
        subscription_start_date, subscription_end_date, max_students,
        owner_name, owner_email, activated_at, created_by, partner_id,
        module_toggles
    )
    VALUES (
        v_institute_id, TRIM(p_name), v_clean_code, NULLIF(TRIM(p_institute_email), ''), p_address, p_phone,
        COALESCE(NULLIF(TRIM(p_board), ''), 'CBSE'), v_clean_domain,
        COALESCE(p_branding, '{}'::jsonb), COALESCE(p_academic_config, '{}'::jsonb),
        v_status, COALESCE(v_plan.code, p_plan_code, 'premium'), NOW(), v_period_end,
        v_max_users, TRIM(p_admin_name), v_clean_owner_email,
        v_activated_at, p_actor_id, v_partner_id,
        public.fn_get_default_institute_module_toggles()
    );

    INSERT INTO public.institute_subscriptions (
        institute_id, partner_id, plan_id, plan_code, billing_cycle, status,
        trial_starts_at, trial_ends_at, current_period_start, current_period_end,
        grace_period_days, unit_price, price_per_user_per_day, max_users,
        server_type, server_size_gb, ai_enabled, ai_token_limit, created_by
    )
    VALUES (
        v_institute_id, v_partner_id, v_plan.id, COALESCE(v_plan.code, p_plan_code, 'premium'),
        COALESCE(NULLIF(LOWER(p_billing_cycle), ''), 'yearly'), v_status,
        v_trial_starts_at, v_trial_end,
        NOW(), v_period_end, COALESCE(v_plan.grace_period_days, 7),
        v_unit_price, COALESCE(v_plan.price_per_user_per_day, 2.00), v_max_users,
        COALESCE(NULLIF(v_plan.server_type, ''), 'professional'),
        COALESCE(NULLIF(v_plan.server_size_gb, 0), 50),
        COALESCE(v_plan.ai_enabled, TRUE),
        COALESCE(v_plan.ai_token_limit, 1000000),
        p_actor_id
    )
    RETURNING id INTO v_sub_id;

    INSERT INTO public.institute_storage_usage (institute_id, quota_mb)
    VALUES (v_institute_id, LEAST(2147483647, COALESCE(NULLIF(v_plan.server_size_gb, 0) * 1024, v_plan.max_storage_mb, 51200)))
    ON CONFLICT (institute_id) DO NOTHING;

    IF v_clean_domain IS NOT NULL THEN
        v_domain_res := public.fn_platform_domain_upsert(
            v_institute_id, v_clean_domain, 'admin', TRUE, TRUE, TRUE, p_actor_id, NULL
        );
        IF COALESCE((v_domain_res->>'success')::BOOLEAN, FALSE) IS FALSE THEN
            RAISE EXCEPTION USING MESSAGE = COALESCE(v_domain_res->>'error', 'Invalid or conflicting custom domain'), ERRCODE = 'P0001';
        END IF;
    END IF;

    IF p_feature_overrides IS NOT NULL AND jsonb_typeof(p_feature_overrides) = 'array' THEN
        FOR v_ov IN SELECT * FROM jsonb_array_elements(p_feature_overrides) LOOP
            INSERT INTO public.institute_feature_overrides (institute_id, feature_key, is_enabled, limit_override, reason, updated_by)
            VALUES (
                v_institute_id,
                v_ov->>'feature_key',
                (v_ov->>'is_enabled')::boolean,
                NULLIF(v_ov->>'limit_override', '')::int,
                COALESCE(v_ov->>'reason', 'Initial onboarding configuration'),
                p_actor_id
            )
            ON CONFLICT (institute_id, feature_key) DO UPDATE SET
                is_enabled = EXCLUDED.is_enabled,
                limit_override = EXCLUDED.limit_override;
        END LOOP;
    END IF;

    INSERT INTO public.institute_admin_invitations (
        institute_id, email, full_name, phone, role_name, invitation_token_hash, expires_at, invited_by
    )
    VALUES (
        v_institute_id, v_clean_owner_email, TRIM(p_admin_name), p_admin_phone, 'admin',
        COALESCE(NULLIF(p_invitation_token_hash, ''), replace(gen_random_uuid()::TEXT || gen_random_uuid()::TEXT, '-', '')),
        NOW() + INTERVAL '72 hours',
        p_actor_id
    )
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_inv_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute_id', v_institute_id,
        'institute_code', v_clean_code,
        'subscription_id', v_sub_id,
        'invitation_id', v_inv_id,
        'custom_domain', v_clean_domain,
        'status', v_status,
        'partner_id', v_partner_id,
        'plan_code', COALESCE(v_plan.code, p_plan_code),
        'unit_price', v_unit_price,
        'max_users', v_max_users,
        'server_type', COALESCE(v_plan.server_type, 'professional'),
        'server_size_gb', COALESCE(v_plan.server_size_gb, 50),
        'ai_token_limit', COALESCE(v_plan.ai_token_limit, 1000000)
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_public_institute_self_onboard(
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_user_id UUID := NULLIF(BTRIM(p_payload ->> 'admin_user_id'), '')::UUID;
    v_partner_id UUID := NULLIF(BTRIM(p_payload ->> 'partner_id'), '')::UUID;
    v_inst_name TEXT := TRIM(COALESCE(p_payload ->> 'institute_name', ''));
    v_inst_code TEXT := NULLIF(UPPER(TRIM(COALESCE(p_payload ->> 'institute_code', ''))), '');
    v_inst_email TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_payload ->> 'institute_email', ''))), ''), LOWER(TRIM(COALESCE(p_payload ->> 'email', ''))));
    v_admin_name TEXT := TRIM(COALESCE(p_payload ->> 'full_name', 'Institute Admin'));
    v_admin_email TEXT := LOWER(TRIM(COALESCE(p_payload ->> 'email', '')));
    v_admin_phone TEXT := TRIM(COALESCE(p_payload ->> 'phone', COALESCE(p_payload ->> 'institute_phone', '')));
    v_address TEXT := TRIM(COALESCE(p_payload ->> 'institute_address', ''));
    v_board TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload ->> 'board', '')), ''), 'CBSE');
    v_domain TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload ->> 'custom_domain', ''))), '');
    v_plan_code TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_payload ->> 'plan_code', ''))), ''), 'premium');
    v_billing_cycle TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_payload ->> 'billing_cycle', ''))), ''), 'yearly');
    v_payment_method TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_payload ->> 'payment_method', ''))), ''), 'trial');
    v_payment_amount NUMERIC(12,2) := GREATEST(COALESCE((p_payload ->> 'payment_amount')::NUMERIC, 0), 0);
    v_payment_ref TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload ->> 'payment_ref', '')), ''), 'TXN-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::text, '-', '') FROM 1 FOR 10)));
    v_max_users INT := GREATEST(COALESCE((p_payload ->> 'max_users')::INT, 0), 0);
    v_reg_res JSONB;
    v_inst_id UUID;
    v_sub_id UUID;
    v_gen_uid TEXT := 'ADM-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::text, '-', '') FROM 1 FOR 6));
    v_inv_id UUID;
    v_inv_num TEXT := 'INV-ONB-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::text, '-', '') FROM 1 FOR 8));
BEGIN
    v_reg_res := public.fn_platform_register_institute_and_invite(
        v_inst_name,
        v_inst_code,
        v_address,
        v_admin_phone,
        v_inst_email,
        v_board,
        v_admin_name,
        v_admin_email,
        v_admin_phone,
        v_plan_code,
        v_billing_cycle,
        v_domain,
        jsonb_build_object(
            'primary_color', COALESCE(NULLIF(p_payload ->> 'primary_color', ''), '#2563EB'),
            'institute_type', COALESCE(NULLIF(p_payload ->> 'institute_type', ''), 'Institute')
        ),
        jsonb_build_object(
            'board', v_board,
            'max_users', NULLIF(v_max_users, 0),
            'total_amount', NULLIF(v_payment_amount, 0),
            'payment_method', v_payment_method,
            'onboard_source', 'public_get_started'
        ),
        '[]'::jsonb,
        replace(gen_random_uuid()::TEXT || gen_random_uuid()::TEXT, '-', ''),
        NULL,
        v_partner_id,
        FALSE
    );

    IF NOT COALESCE((v_reg_res ->> 'success')::BOOLEAN, FALSE) THEN
        RETURN v_reg_res;
    END IF;

    v_inst_id := (v_reg_res ->> 'institute_id')::UUID;
    v_sub_id := (v_reg_res ->> 'subscription_id')::UUID;

    -- Provision admin profile directly when Auth User was created by the backend
    IF v_user_id IS NOT NULL THEN
        INSERT INTO public.profiles (id, institute_id, user_id, full_name, email, phone, role, status)
        VALUES (v_user_id, v_inst_id, v_gen_uid, v_admin_name, v_admin_email, NULLIF(v_admin_phone, ''), 'admin', 'Active')
        ON CONFLICT (id) DO UPDATE SET
            institute_id = EXCLUDED.institute_id,
            role = 'admin',
            status = 'Active',
            updated_at = NOW();

        UPDATE public.institute_admin_invitations
        SET status = 'accepted', accepted_at = NOW()
        WHERE institute_id = v_inst_id AND LOWER(email) = v_admin_email;
    END IF;

    -- Provision mail subscription defaults cleanly
    INSERT INTO public.institute_mail_subscriptions (institute_id, enabled, pricing_model, rate_per_unit, monthly_limit, emails_sent)
    VALUES (v_inst_id, TRUE, 'per_email', 0.10, 5000, 0)
    ON CONFLICT DO NOTHING;

    -- Issue onboarding invoice & payment record
    IF v_payment_amount > 0 OR v_billing_cycle <> 'trial' THEN
        INSERT INTO public.subscription_invoices (
            invoice_number, institute_id, subscription_id, plan_id, billing_cycle,
            subtotal, tax_amount, discount_amount, total_amount, currency, status,
            due_date, billing_period_start, billing_period_end, notes
        ) VALUES (
            v_inv_num, v_inst_id, v_sub_id, (SELECT plan_id FROM public.institute_subscriptions WHERE id = v_sub_id LIMIT 1),
            v_billing_cycle,
            COALESCE(NULLIF(v_payment_amount, 0), COALESCE((v_reg_res ->> 'unit_price')::NUMERIC, 0)),
            0, 0,
            COALESCE(NULLIF(v_payment_amount, 0), COALESCE((v_reg_res ->> 'unit_price')::NUMERIC, 0)),
            'INR',
            CASE WHEN v_billing_cycle = 'trial' THEN 'paid' ELSE 'issued' END,
            NOW() + INTERVAL '7 days',
            NOW(), NOW() + INTERVAL '365 days',
            'Self-Serve Institute Onboarding (' || v_payment_method || ')'
        )
        RETURNING id INTO v_inv_id;

        INSERT INTO public.payments (
            institute_id, amount, payment_method, status, description, initiated_by, transaction_id, currency
        ) VALUES (
            v_inst_id,
            COALESCE(NULLIF(v_payment_amount, 0), COALESCE((v_reg_res ->> 'unit_price')::NUMERIC, 0)),
            v_payment_method,
            CASE WHEN v_billing_cycle = 'trial' THEN 'completed' ELSE 'pending' END,
            'Institute Onboarding: ' || v_plan_code || ' (' || v_billing_cycle || ')',
            v_user_id, v_payment_ref, 'INR'
        );
    END IF;

    RETURN v_reg_res || jsonb_build_object(
        'invoice_id', v_inv_id,
        'invoice_number', v_inv_num,
        'transaction_ref', v_payment_ref,
        'admin_user_id', v_user_id
    );
END;
$$;

COMMIT;
