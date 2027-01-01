-- 120_comprehensive_critic_fixes_and_quotas_sp.sql
-- Comprehensive Critic Audit Fixes across EduSHAMIIT Multi-Tenant Platform:
--   1. Public Onboarding OTP Verification + Coupon Engine + 18% GST + Pending Activation Payment Gate
--   2. Runtime AI Token Quota & Storage Quota (Server GB * 1024) Enforcement in Entitlements
--   3. Federated Partner Quota Sync (`max_institutes_quota`, `max_students_quota`, `plan_code`) & Enforcement + `fn_sync_partner_tenant_state` SP
--   4. Plan & Discount Deadline Support (`discount_expires_at`, `expires_at`)
--   5. Daily Per-User-Per-Day Metering + Trial/Grace Dunning Automation SP
--   6. Partner-Level Live Chat Automation Rules (`partner_id` support in rules, logs & runtime engine)
--   7. Alerts & Notifications Stored Procedures (`fn_alerts_*`)

BEGIN;

-- ============================================================================
-- 1. Schema Upgrades (Multi-Tenant Safe & Idempotent)
-- ============================================================================
ALTER TABLE public.federated_partners
    ADD COLUMN IF NOT EXISTS max_institutes_quota INT DEFAULT 25,
    ADD COLUMN IF NOT EXISTS max_students_quota INT DEFAULT 5000,
    ADD COLUMN IF NOT EXISTS plan_code TEXT DEFAULT 'edushamiit_premium';

ALTER TABLE public.subscription_plans
    ADD COLUMN IF NOT EXISTS discount_expires_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ;

ALTER TABLE public.institute_subscriptions
    ADD COLUMN IF NOT EXISTS coupon_code TEXT,
    ADD COLUMN IF NOT EXISTS discount_applied NUMERIC(12,2) DEFAULT 0;

CREATE TABLE IF NOT EXISTS public.public_onboarding_otp_challenges (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email TEXT NOT NULL,
    partner_id UUID,
    otp_hash TEXT NOT NULL,
    attempts INT NOT NULL DEFAULT 0,
    verified BOOLEAN NOT NULL DEFAULT FALSE,
    verification_token TEXT,
    expires_at TIMESTAMPTZ NOT NULL,
    verified_at TIMESTAMPTZ,
    consumed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_pub_onb_otp_email ON public.public_onboarding_otp_challenges (LOWER(email), created_at DESC);

CREATE TABLE IF NOT EXISTS public.subscription_coupons (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    partner_id UUID,
    code TEXT NOT NULL,
    title TEXT NOT NULL,
    description TEXT,
    discount_type TEXT NOT NULL DEFAULT 'percentage',
    discount_value NUMERIC(12,2) NOT NULL DEFAULT 0,
    max_discount_inr NUMERIC(12,2),
    min_order_amount_inr NUMERIC(12,2) DEFAULT 0,
    applicable_plan_codes JSONB DEFAULT '[]'::jsonb,
    max_redemptions INT,
    per_applicant_limit INT DEFAULT 1,
    redeemed_count INT NOT NULL DEFAULT 0,
    valid_from TIMESTAMPTZ DEFAULT NOW(),
    valid_until TIMESTAMPTZ,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_by UUID,
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_sub_coupons_scope_code
    ON public.subscription_coupons (COALESCE(partner_id, '00000000-0000-0000-0000-000000000000'::uuid), UPPER(code));

CREATE TABLE IF NOT EXISTS public.subscription_coupon_redemptions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    coupon_id UUID NOT NULL REFERENCES public.subscription_coupons(id) ON DELETE CASCADE,
    coupon_code TEXT NOT NULL,
    institute_id UUID REFERENCES public.institutes(id) ON DELETE CASCADE,
    invoice_id UUID REFERENCES public.subscription_invoices(id) ON DELETE SET NULL,
    partner_id UUID,
    applicant_email TEXT,
    currency TEXT DEFAULT 'INR',
    discount_applied NUMERIC(12,2) NOT NULL DEFAULT 0,
    redeemed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Seed default global coupons idempotently if missing
INSERT INTO public.subscription_coupons (partner_id, code, title, description, discount_type, discount_value, max_discount_inr, min_order_amount_inr, is_active)
SELECT NULL, seed.code, seed.title, seed.descr, seed.dtype, seed.dval, seed.max_d, 1000, TRUE
FROM (
    VALUES
        ('EDU10', 'Welcome 10% Off', 'Flat 10% institutional onboarding discount (up to Rs 25,000)', 'percentage', 10.0, 25000.0),
        ('LAUNCH20', 'Campus Launch 20% Off', 'Special launch offer 20% off first annual subscription (up to Rs 50,000)', 'percentage', 20.0, 50000.0)
) AS seed(code, title, descr, dtype, dval, max_d)
WHERE NOT EXISTS (
    SELECT 1 FROM public.subscription_coupons sc
    WHERE sc.partner_id IS NULL AND UPPER(sc.code) = seed.code
);

CREATE TABLE IF NOT EXISTS public.subscription_daily_metering (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    subscription_id UUID REFERENCES public.institute_subscriptions(id) ON DELETE SET NULL,
    partner_id UUID,
    meter_date DATE NOT NULL DEFAULT CURRENT_DATE,
    active_users_count INT NOT NULL DEFAULT 0,
    rate_per_user_per_day NUMERIC(10,2) NOT NULL DEFAULT 2.00,
    daily_charge NUMERIC(12,2) NOT NULL DEFAULT 0,
    currency TEXT NOT NULL DEFAULT 'INR',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (institute_id, meter_date)
);

ALTER TABLE public.live_chat_automation_rules
    ALTER COLUMN institute_id DROP NOT NULL;
ALTER TABLE public.live_chat_automation_rules
    ADD COLUMN IF NOT EXISTS partner_id UUID;
ALTER TABLE public.live_chat_automation_logs
    ADD COLUMN IF NOT EXISTS partner_id UUID;
CREATE INDEX IF NOT EXISTS idx_lc_auto_rules_partner
    ON public.live_chat_automation_rules (partner_id, trigger_event, is_active);

-- ============================================================================
-- 2. Public Onboarding OTP Challenge SPs
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_public_onboarding_otp_send(
    p_email TEXT,
    p_partner_id UUID DEFAULT NULL,
    p_otp_hash TEXT DEFAULT '',
    p_ttl_minutes INT DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_email TEXT := LOWER(TRIM(COALESCE(p_email, '')));
    v_recent RECORD;
    v_id UUID := gen_random_uuid();
BEGIN
    IF v_email = '' OR v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Valid email address is required');
    END IF;
    IF NULLIF(BTRIM(p_otp_hash), '') IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'OTP hash is required');
    END IF;

    SELECT * INTO v_recent
    FROM public.public_onboarding_otp_challenges
    WHERE LOWER(email) = v_email
      AND created_at > NOW() - INTERVAL '30 seconds'
    ORDER BY created_at DESC
    LIMIT 1;

    IF FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 429, 'error', 'Please wait 30 seconds before requesting another OTP');
    END IF;

    INSERT INTO public.public_onboarding_otp_challenges (
        id, email, partner_id, otp_hash, attempts, verified, expires_at
    ) VALUES (
        v_id, v_email, p_partner_id, p_otp_hash, 0, FALSE, NOW() + make_interval(mins => GREATEST(COALESCE(p_ttl_minutes, 10), 2))
    );

    RETURN jsonb_build_object('success', TRUE, 'challenge_id', v_id, 'email', v_email, 'expires_in_minutes', GREATEST(COALESCE(p_ttl_minutes, 10), 2));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_onboarding_otp_verify(
    p_email TEXT,
    p_otp_hash TEXT,
    p_partner_id UUID DEFAULT NULL,
    p_verification_token TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_email TEXT := LOWER(TRIM(COALESCE(p_email, '')));
    v_row RECORD;
    v_token TEXT := COALESCE(NULLIF(BTRIM(p_verification_token), ''), replace(gen_random_uuid()::TEXT || gen_random_uuid()::TEXT, '-', ''));
BEGIN
    IF v_email = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Email is required');
    END IF;

    SELECT * INTO v_row
    FROM public.public_onboarding_otp_challenges
    WHERE LOWER(email) = v_email
      AND consumed_at IS NULL
    ORDER BY created_at DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'No active OTP challenge found. Request a new code.');
    END IF;

    IF v_row.expires_at < NOW() THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'OTP code has expired. Please request a new code.');
    END IF;

    IF COALESCE(v_row.attempts, 0) >= 5 THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 429, 'error', 'Too many failed OTP attempts. Request a new OTP code.');
    END IF;

    IF v_row.otp_hash <> COALESCE(p_otp_hash, '') THEN
        UPDATE public.public_onboarding_otp_challenges
        SET attempts = attempts + 1, updated_at = NOW()
        WHERE id = v_row.id;
        IF COALESCE(v_row.attempts, 0) + 1 >= 5 THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 429, 'error', 'Too many failed OTP attempts. Account verification locked; request a new OTP.');
        END IF;
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Invalid OTP code');
    END IF;

    UPDATE public.public_onboarding_otp_challenges
    SET verified = TRUE,
        verification_token = v_token,
        verified_at = NOW(),
        updated_at = NOW()
    WHERE id = v_row.id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'email', v_email,
        'email_verified', TRUE,
        'otp_verification_token', v_token
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_onboarding_consume_token(
    p_email TEXT,
    p_token TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_email TEXT := LOWER(TRIM(COALESCE(p_email, '')));
    v_tok TEXT := TRIM(COALESCE(p_token, ''));
    v_row RECORD;
BEGIN
    IF v_email = '' OR v_tok = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Verified email OTP token is required before creating an institute.');
    END IF;

    SELECT * INTO v_row
    FROM public.public_onboarding_otp_challenges
    WHERE LOWER(email) = v_email
      AND verification_token = v_tok
      AND verified = TRUE
      AND consumed_at IS NULL
      AND verified_at > NOW() - INTERVAL '60 minutes'
    ORDER BY verified_at DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Email verification token is invalid or expired. Please verify your email OTP again.');
    END IF;

    UPDATE public.public_onboarding_otp_challenges
    SET consumed_at = NOW(), updated_at = NOW()
    WHERE id = v_row.id;

    RETURN jsonb_build_object('success', TRUE, 'email', v_email, 'challenge_id', v_row.id);
END;
$$;

-- ============================================================================
-- 3. Coupons CRUD & Public Validation SPs (Partner Multi-Tenant Scoped)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_list_coupons(
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', sc.id,
        'partner_id', sc.partner_id::text,
        'code', sc.code,
        'title', sc.title,
        'description', sc.description,
        'discount_type', sc.discount_type,
        'discount_value', sc.discount_value,
        'max_discount_inr', sc.max_discount_inr,
        'min_order_amount_inr', COALESCE(sc.min_order_amount_inr, 0),
        'applicable_plan_codes', COALESCE(sc.applicable_plan_codes, '[]'::jsonb),
        'max_redemptions', sc.max_redemptions,
        'per_applicant_limit', COALESCE(sc.per_applicant_limit, 1),
        'redeemed_count', COALESCE(sc.redeemed_count, 0),
        'valid_from', sc.valid_from,
        'valid_until', sc.valid_until,
        'is_active', sc.is_active,
        'created_at', sc.created_at
    ) ORDER BY sc.created_at DESC), '[]'::jsonb)
    FROM public.subscription_coupons sc
    WHERE (p_is_root = TRUE AND sc.partner_id IS NULL)
       OR (p_partner_id IS NOT NULL AND sc.partner_id = p_partner_id)
       OR (p_is_root = TRUE AND p_partner_id IS NOT NULL AND sc.partner_id = p_partner_id);
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_coupon(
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
    v_id UUID := NULLIF(BTRIM(p_payload ->> 'id'), '')::UUID;
    v_code TEXT := UPPER(REGEXP_REPLACE(TRIM(COALESCE(p_payload ->> 'code', '')), '[^A-Za-z0-9_-]+', '', 'g'));
    v_title TEXT := TRIM(COALESCE(p_payload ->> 'title', ''));
    v_desc TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'description', '')), '');
    v_dtype TEXT := CASE WHEN LOWER(COALESCE(p_payload ->> 'discount_type', 'percentage')) = 'fixed' THEN 'fixed' ELSE 'percentage' END;
    v_dval NUMERIC(12,2) := GREATEST(COALESCE((p_payload ->> 'discount_value')::NUMERIC, 0), 0);
    v_max_d NUMERIC(12,2) := NULLIF((p_payload ->> 'max_discount_inr')::NUMERIC, 0);
    v_min_ord NUMERIC(12,2) := GREATEST(COALESCE((p_payload ->> 'min_order_amount_inr')::NUMERIC, 0), 0);
    v_max_red INT := NULLIF((p_payload ->> 'max_redemptions')::INT, 0);
    v_per_app INT := GREATEST(COALESCE((p_payload ->> 'per_applicant_limit')::INT, 1), 1);
    v_valid_until TIMESTAMPTZ := NULLIF(BTRIM(p_payload ->> 'valid_until'), '')::TIMESTAMPTZ;
    v_is_active BOOLEAN := COALESCE((p_payload ->> 'is_active')::BOOLEAN, TRUE);
    v_plans JSONB := COALESCE(p_payload -> 'applicable_plan_codes', '[]'::jsonb);
    v_owner_partner UUID := CASE WHEN p_is_root AND p_partner_id IS NULL THEN NULL ELSE p_partner_id END;
    v_existing RECORD;
BEGIN
    IF v_code = '' OR v_title = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Coupon code and title are required');
    END IF;
    IF v_dval <= 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Discount value must be greater than 0');
    END IF;
    IF v_dtype = 'percentage' AND v_dval > 95 THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Percentage discount cannot exceed 95%');
    END IF;

    IF v_id IS NOT NULL THEN
        SELECT * INTO v_existing FROM public.subscription_coupons WHERE id = v_id LIMIT 1;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Coupon not found');
        END IF;
        IF NOT p_is_root AND v_existing.partner_id IS DISTINCT FROM v_owner_partner THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Cannot modify coupon outside your partner tenant');
        END IF;
        UPDATE public.subscription_coupons SET
            code = v_code,
            title = v_title,
            description = v_desc,
            discount_type = v_dtype,
            discount_value = v_dval,
            max_discount_inr = v_max_d,
            min_order_amount_inr = v_min_ord,
            applicable_plan_codes = v_plans,
            max_redemptions = v_max_red,
            per_applicant_limit = v_per_app,
            valid_until = v_valid_until,
            is_active = v_is_active,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id;
    ELSE
        IF EXISTS (
            SELECT 1 FROM public.subscription_coupons sc
            WHERE COALESCE(sc.partner_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(v_owner_partner, '00000000-0000-0000-0000-000000000000'::uuid)
              AND UPPER(sc.code) = v_code
        ) THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 409, 'error', 'Coupon code "' || v_code || '" already exists');
        END IF;
        v_id := gen_random_uuid();
        INSERT INTO public.subscription_coupons (
            id, partner_id, code, title, description, discount_type, discount_value,
            max_discount_inr, min_order_amount_inr, applicable_plan_codes,
            max_redemptions, per_applicant_limit, valid_until, is_active, created_by
        ) VALUES (
            v_id, v_owner_partner, v_code, v_title, v_desc, v_dtype, v_dval,
            v_max_d, v_min_ord, v_plans,
            v_max_red, v_per_app, v_valid_until, v_is_active, p_actor_id
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'coupon_id', v_id, 'code', v_code);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_coupon(
    p_coupon_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_existing RECORD;
BEGIN
    SELECT * INTO v_existing FROM public.subscription_coupons WHERE id = p_coupon_id LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Coupon not found');
    END IF;
    IF NOT p_is_root AND v_existing.partner_id IS DISTINCT FROM p_partner_id THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Cannot delete coupon outside your partner tenant');
    END IF;
    DELETE FROM public.subscription_coupons WHERE id = p_coupon_id;
    RETURN jsonb_build_object('success', TRUE, 'coupon_id', p_coupon_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_validate_coupon(
    p_coupon_code TEXT,
    p_plan_code TEXT DEFAULT NULL,
    p_subtotal NUMERIC DEFAULT 0,
    p_partner_id UUID DEFAULT NULL,
    p_email TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_code TEXT := UPPER(TRIM(COALESCE(p_coupon_code, '')));
    v_coupon RECORD;
    v_subtotal NUMERIC(12,2) := GREATEST(COALESCE(p_subtotal, 0), 0);
    v_discount NUMERIC(12,2) := 0;
    v_used_by_email INT := 0;
BEGIN
    IF v_code = '' THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Enter a coupon code');
    END IF;

    SELECT * INTO v_coupon
    FROM public.subscription_coupons sc
    WHERE UPPER(sc.code) = v_code
      AND sc.is_active = TRUE
      AND (sc.partner_id IS NULL OR sc.partner_id = p_partner_id)
    ORDER BY (sc.partner_id IS NOT DISTINCT FROM p_partner_id) DESC NULLS LAST, sc.partner_id DESC NULLS LAST
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Invalid or inactive coupon code');
    END IF;
    IF v_coupon.valid_from IS NOT NULL AND v_coupon.valid_from > NOW() THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Coupon is not active yet');
    END IF;
    IF v_coupon.valid_until IS NOT NULL AND v_coupon.valid_until < NOW() THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Coupon has expired');
    END IF;
    IF v_coupon.max_redemptions IS NOT NULL AND COALESCE(v_coupon.redeemed_count, 0) >= v_coupon.max_redemptions THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Coupon redemption limit reached');
    END IF;
    IF COALESCE(v_coupon.min_order_amount_inr, 0) > 0 AND v_subtotal > 0 AND v_subtotal < v_coupon.min_order_amount_inr THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Minimum order amount is INR ' || v_coupon.min_order_amount_inr::TEXT);
    END IF;
    IF jsonb_typeof(v_coupon.applicable_plan_codes) = 'array' AND jsonb_array_length(v_coupon.applicable_plan_codes) > 0 AND NULLIF(TRIM(COALESCE(p_plan_code, '')), '') IS NOT NULL THEN
        IF NOT EXISTS (
            SELECT 1 FROM jsonb_array_elements_text(v_coupon.applicable_plan_codes) pc
            WHERE LOWER(pc) = LOWER(TRIM(p_plan_code))
        ) THEN
            RETURN jsonb_build_object('valid', FALSE, 'error', 'Coupon does not apply to the selected plan');
        END IF;
    END IF;
    IF NULLIF(LOWER(TRIM(COALESCE(p_email, ''))), '') IS NOT NULL THEN
        SELECT COUNT(*) INTO v_used_by_email
        FROM public.subscription_coupon_redemptions scr
        WHERE scr.coupon_id = v_coupon.id AND LOWER(scr.applicant_email) = LOWER(TRIM(p_email));
        IF v_used_by_email >= COALESCE(v_coupon.per_applicant_limit, 1) THEN
            RETURN jsonb_build_object('valid', FALSE, 'error', 'You have already redeemed this coupon');
        END IF;
    END IF;

    IF v_coupon.discount_type = 'fixed' THEN
        v_discount := LEAST(v_subtotal, COALESCE(v_coupon.discount_value, 0));
    ELSE
        v_discount := ROUND(v_subtotal * (COALESCE(v_coupon.discount_value, 0) / 100.0), 2);
        IF v_coupon.max_discount_inr IS NOT NULL AND v_coupon.max_discount_inr > 0 THEN
            v_discount := LEAST(v_discount, v_coupon.max_discount_inr);
        END IF;
        v_discount := LEAST(v_subtotal, v_discount);
    END IF;

    RETURN jsonb_build_object(
        'valid', TRUE,
        'coupon_id', v_coupon.id,
        'code', v_coupon.code,
        'title', v_coupon.title,
        'discount_type', v_coupon.discount_type,
        'discount_value', v_coupon.discount_value,
        'discount_applied', COALESCE(v_discount, 0)
    );
END;
$$;

-- ============================================================================
-- 4. Upgrade Plan Upsert, List & Public Plans for Deadlines & Coupons
-- ============================================================================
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
    v_disc_exp TIMESTAMPTZ := NULLIF(BTRIM(p_payload ->> 'discount_expires_at'), '')::TIMESTAMPTZ;
    v_plan_exp TIMESTAMPTZ := NULLIF(BTRIM(p_payload ->> 'expires_at'), '')::TIMESTAMPTZ;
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
            discount_expires_at = v_disc_exp,
            expires_at = v_plan_exp,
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
            discount_percent, discount_expires_at, expires_at, offer_text, trial_days, grace_period_days,
            max_students, max_teachers, max_users, max_storage_mb,
            server_type, server_size_gb, server_spec, ai_enabled, ai_token_limit,
            is_active, features, created_by
        )
        VALUES (
            v_plan_id, v_owner_partner, v_name, v_code, v_plan_type, v_desc, 'per_user_per_day',
            v_rate_day, v_currency, ROUND(v_rate_day * v_max_users * 30.0, 2), v_eff_year,
            v_disc, v_disc_exp, v_plan_exp, v_offer, v_trial, v_grace,
            v_max_users, GREATEST(ROUND(v_max_users * 0.1)::INT, 10), v_max_users,
            LEAST(2147483647, v_server_gb * 1024),
            v_server_type, v_server_gb, v_server_spec, v_ai_enabled, v_ai_tokens,
            v_is_active, v_features, p_actor_id
        );
    END IF;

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

    INSERT INTO public.subscription_plan_features (plan_id, feature_key, is_enabled, limit_value)
    VALUES
        (v_plan_id, 'limit.max_users', TRUE, v_max_users),
        (v_plan_id, 'limit.server_size_gb', TRUE, v_server_gb),
        (v_plan_id, 'limit.max_storage_mb', TRUE, LEAST(2147483647, v_server_gb * 1024)::INT),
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
                  AND (spc.expires_at IS NULL OR spc.expires_at > NOW())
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
                'coupon_code', ss.coupon_code,
                'discount_applied', COALESCE(ss.discount_applied, 0),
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
                'effective_discount_percent', CASE WHEN sp.discount_expires_at IS NULL OR sp.discount_expires_at > NOW() THEN COALESCE(sp.discount_percent, 0) ELSE 0 END,
                'discount_expires_at', sp.discount_expires_at,
                'expires_at', sp.expires_at,
                'is_expired', (sp.expires_at IS NOT NULL AND sp.expires_at <= NOW()),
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
        'coupons', public.fn_platform_list_coupons(p_partner_id, p_is_root),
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
            WHERE partner_id = p_partner_id
              AND is_active = TRUE
              AND (expires_at IS NULL OR expires_at > NOW())
              AND COALESCE(plan_type, 'erp') = 'erp'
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
            'discount_percent', CASE WHEN sp.discount_expires_at IS NULL OR sp.discount_expires_at > NOW() THEN COALESCE(sp.discount_percent, 0) ELSE 0 END,
            'discount_expires_at', sp.discount_expires_at,
            'expires_at', sp.expires_at,
            'offer_text', CASE WHEN sp.discount_expires_at IS NULL OR sp.discount_expires_at > NOW() THEN sp.offer_text ELSE NULL END,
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
          AND (sp.expires_at IS NULL OR sp.expires_at > NOW())
          AND COALESCE(sp.plan_type, 'erp') = 'erp'
          AND (
              (v_has_partner_plans AND sp.partner_id = p_partner_id)
              OR (NOT v_has_partner_plans AND sp.partner_id IS NULL)
          )
    ), '[]'::jsonb);
END;
$$;

-- ============================================================================
-- 5. Runtime AI Token Quota & Storage Quota Entitlement Checks (Gap 2)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_check_institute_entitlement(
    p_institute_id uuid,
    p_feature_key text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_institute public.institutes%ROWTYPE;
    v_sub public.institute_subscriptions%ROWTYPE;
    v_plan public.subscription_plans%ROWTYPE;
    v_effective_status TEXT;
    v_in_grace BOOLEAN := FALSE;
    v_students_count INT := 0;
    v_teachers_count INT := 0;
    v_users_count INT := 0;
    v_storage_mb NUMERIC := 0;
    v_ai_tokens_month BIGINT := 0;
    v_storage_limit_mb INT := 51200;
    v_ai_enabled BOOLEAN := TRUE;
    v_ai_token_limit BIGINT := 1000000;
    v_features JSONB := '{}'::jsonb;
    v_requested JSONB := NULL;
BEGIN
    SELECT * INTO v_institute FROM public.institutes WHERE id = p_institute_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('allowed', FALSE, 'reason', 'Institute not found');
    END IF;

    SELECT * INTO v_sub FROM public.institute_subscriptions WHERE institute_id = p_institute_id;
    IF v_sub.plan_id IS NOT NULL THEN
        SELECT * INTO v_plan FROM public.subscription_plans WHERE id = v_sub.plan_id;
    ELSIF NULLIF(TRIM(COALESCE(v_institute.subscription_tier, '')), '') IS NOT NULL THEN
        SELECT * INTO v_plan
        FROM public.subscription_plans
        WHERE LOWER(code) = LOWER(TRIM(v_institute.subscription_tier))
        LIMIT 1;
    END IF;

    v_effective_status := LOWER(COALESCE(v_sub.status, v_institute.subscription_status, 'active'));

    IF v_effective_status = 'trial' AND v_sub.trial_ends_at IS NOT NULL AND v_sub.trial_ends_at < NOW() THEN
        IF v_sub.grace_period_ends_at IS NOT NULL AND v_sub.grace_period_ends_at >= NOW() THEN
            v_effective_status := 'grace_period';
            v_in_grace := TRUE;
        ELSE
            v_effective_status := 'expired';
        END IF;
    ELSIF v_effective_status = 'active' AND v_sub.current_period_end IS NOT NULL AND v_sub.current_period_end < NOW() THEN
        IF v_sub.grace_period_ends_at IS NOT NULL AND v_sub.grace_period_ends_at >= NOW() THEN
            v_effective_status := 'grace_period';
            v_in_grace := TRUE;
        ELSIF NOW() <= v_sub.current_period_end + make_interval(days => COALESCE(v_sub.grace_period_days, 7)) THEN
            v_effective_status := 'grace_period';
            v_in_grace := TRUE;
        ELSE
            v_effective_status := 'expired';
        END IF;
    ELSIF v_effective_status = 'grace_period' THEN
        v_in_grace := TRUE;
    END IF;

    SELECT
        COUNT(*) FILTER (WHERE LOWER(role) = 'student'),
        COUNT(*) FILTER (WHERE LOWER(role) = 'teacher'),
        COUNT(*)
    INTO v_students_count, v_teachers_count, v_users_count
    FROM public.profiles p
    WHERE p.institute_id = p_institute_id
      AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id);

    SELECT COALESCE(file_storage_mb + db_size_mb, 0) INTO v_storage_mb
    FROM public.institute_storage_usage WHERE institute_id = p_institute_id;

    SELECT COALESCE(SUM(COALESCE(total_tokens, COALESCE(prompt_tokens, 0) + COALESCE(completion_tokens, 0))), 0)::BIGINT
    INTO v_ai_tokens_month
    FROM public.ai_usage_logs
    WHERE institute_id = p_institute_id
      AND created_at >= date_trunc('month', NOW())
      AND COALESCE(LOWER(status), 'success') = 'success';

    v_storage_limit_mb := LEAST(2147483647, GREATEST(
        COALESCE(NULLIF(v_sub.server_size_gb, 0) * 1024, NULLIF(v_plan.server_size_gb, 0) * 1024, v_plan.max_storage_mb, 51200),
        1024
    ));
    v_ai_enabled := COALESCE(v_sub.ai_enabled, v_plan.ai_enabled, TRUE);
    v_ai_token_limit := COALESCE(NULLIF(v_sub.ai_token_limit, 0), v_plan.ai_token_limit, 1000000);

    SELECT COALESCE(jsonb_object_agg(
        sf.feature_key,
        jsonb_build_object(
            'enabled', CASE
                WHEN sf.feature_key IN ('module.ai_assistant', 'feature.ai_chat') THEN COALESCE(sfo.is_enabled, v_ai_enabled, spf.is_enabled, TRUE)
                ELSE COALESCE(sfo.is_enabled, spf.is_enabled, (v_sub.plan_id IS NULL AND v_plan.id IS NULL))
            END,
            'limit', COALESCE(
                sfo.limit_override,
                CASE sf.feature_key
                    WHEN 'limit.max_storage_mb' THEN v_storage_limit_mb
                    WHEN 'limit.server_size_gb' THEN COALESCE(NULLIF(v_sub.server_size_gb, 0), NULLIF(v_plan.server_size_gb, 0), 50)
                    WHEN 'limit.ai_token_limit' THEN LEAST(2147483647, v_ai_token_limit)::INT
                    WHEN 'limit.max_users' THEN COALESCE(NULLIF(v_sub.max_users, 0), v_plan.max_users)
                    WHEN 'limit.max_students' THEN COALESCE(v_plan.max_students, v_institute.max_students, NULLIF(v_sub.max_users, 0))
                    WHEN 'limit.max_teachers' THEN v_plan.max_teachers
                    ELSE spf.limit_value
                END,
                spf.limit_value,
                sf.default_limit
            )
        )
    ), '{}'::jsonb)
    INTO v_features
    FROM public.subscription_features sf
    LEFT JOIN public.subscription_plan_features spf
        ON spf.plan_id = COALESCE(v_sub.plan_id, v_plan.id)
       AND spf.feature_key = sf.feature_key
    LEFT JOIN public.institute_feature_overrides sfo
        ON sfo.institute_id = p_institute_id
       AND sfo.feature_key = sf.feature_key
       AND (sfo.expires_at IS NULL OR sfo.expires_at > NOW());

    IF p_feature_key IS NOT NULL THEN
        v_requested := v_features -> p_feature_key;
    END IF;

    RETURN jsonb_build_object(
        'allowed', (v_effective_status IN ('active', 'trial', 'grace_period')),
        'status', v_effective_status,
        'in_grace_period', v_in_grace,
        'plan_code', COALESCE(v_sub.plan_code, v_plan.code, v_institute.subscription_tier, 'premium'),
        'server_type', COALESCE(NULLIF(v_sub.server_type, ''), v_plan.server_type, 'professional'),
        'server_size_gb', COALESCE(NULLIF(v_sub.server_size_gb, 0), v_plan.server_size_gb, 50),
        'ai_enabled', v_ai_enabled,
        'ai_token_limit', v_ai_token_limit,
        'usage', jsonb_build_object(
            'students', v_students_count,
            'teachers', v_teachers_count,
            'users', v_users_count,
            'storage_mb', ROUND(COALESCE(v_storage_mb, 0), 2),
            'storage_limit_mb', v_storage_limit_mb,
            'ai_tokens_month', v_ai_tokens_month,
            'ai_token_limit', v_ai_token_limit
        ),
        'features', v_features,
        'requested_feature', v_requested
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_consume_storage_quota(
    p_institute_id UUID,
    p_delta_mb NUMERIC
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_used NUMERIC;
    v_quota INT;
BEGIN
    INSERT INTO public.institute_storage_usage (institute_id, files_count, file_storage_mb, last_calculated_at)
    VALUES (p_institute_id, 1, GREATEST(COALESCE(p_delta_mb, 0), 0), NOW())
    ON CONFLICT (institute_id) DO UPDATE SET
        files_count = COALESCE(public.institute_storage_usage.files_count, 0) + 1,
        file_storage_mb = GREATEST(COALESCE(public.institute_storage_usage.file_storage_mb, 0) + COALESCE(p_delta_mb, 0), 0),
        last_calculated_at = NOW()
    RETURNING file_storage_mb, COALESCE(quota_mb, 51200) INTO v_used, v_quota;

    RETURN jsonb_build_object('success', TRUE, 'file_storage_mb', ROUND(v_used, 2), 'quota_mb', v_quota);
END;
$$;

-- ============================================================================
-- 6. Partner Quota Cap + Pending Activation Payment Gate + Sync SP
-- ============================================================================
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
    v_partner_quota INT := NULL;
    v_partner_inst_count INT := 0;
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

    -- Gap 3: Enforce partner max_institutes_quota from synced federated_partners
    IF v_partner_id IS NOT NULL THEN
        SELECT fp.max_institutes_quota INTO v_partner_quota
        FROM public.federated_partners fp
        WHERE fp.id = v_partner_id AND fp.deleted_at IS NULL
        LIMIT 1;
        IF v_partner_quota IS NOT NULL AND v_partner_quota > 0 THEN
            SELECT COUNT(*) INTO v_partner_inst_count
            FROM public.institutes i
            WHERE i.partner_id = v_partner_id
              AND i.deleted_at IS NULL
              AND COALESCE(LOWER(i.subscription_status), 'active') NOT IN ('terminated', 'cancelled', 'archived');
            IF v_partner_inst_count >= v_partner_quota THEN
                RETURN jsonb_build_object(
                    'success', FALSE,
                    'status_code', 403,
                    'error', format('Partner institute quota reached (%s / %s). Upgrade your SHAMIIT Partner Plan to onboard additional institutes.', v_partner_inst_count, v_partner_quota)
                );
            END IF;
        END IF;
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

CREATE OR REPLACE FUNCTION public.fn_platform_change_institute_subscription(
    p_institute_id uuid,
    p_action text,
    p_plan_code text DEFAULT NULL::text,
    p_billing_cycle text DEFAULT NULL::text,
    p_reason text DEFAULT NULL::text,
    p_actor_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_sub RECORD;
    v_plan RECORD;
    v_prev_plan TEXT;
    v_prev_status TEXT;
    v_new_status TEXT;
    v_cycle TEXT;
    v_new_end TIMESTAMPTZ;
    v_grace_end TIMESTAMPTZ := NULL;
BEGIN
    SELECT * INTO v_sub FROM public.institute_subscriptions WHERE institute_id = p_institute_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Subscription record not found for institute');
    END IF;

    v_prev_plan := v_sub.plan_code;
    v_prev_status := v_sub.status;
    v_cycle := LOWER(COALESCE(p_billing_cycle, v_sub.billing_cycle, 'yearly'));

    IF p_plan_code IS NOT NULL THEN
        SELECT * INTO v_plan FROM public.subscription_plans WHERE LOWER(code) = LOWER(p_plan_code) LIMIT 1;
        IF NOT FOUND THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Target subscription plan not found');
        END IF;
    ELSE
        SELECT * INTO v_plan FROM public.subscription_plans WHERE id = v_sub.plan_id LIMIT 1;
    END IF;

    IF LOWER(p_action) IN ('activate', 'renew', 'upgrade', 'downgrade') THEN
        v_new_status := 'active';
        IF LOWER(v_prev_status) = 'pending_activation' AND LOWER(p_action) = 'activate' THEN
            v_new_end := CASE WHEN v_cycle = 'monthly' THEN NOW() + INTERVAL '30 days' ELSE NOW() + INTERVAL '365 days' END;
        ELSE
            v_new_end := CASE
                WHEN v_cycle = 'monthly' THEN GREATEST(COALESCE(v_sub.current_period_end, NOW()), NOW()) + INTERVAL '30 days'
                WHEN v_cycle = 'trial' THEN NOW() + make_interval(days => COALESCE(v_plan.trial_days, 14))
                ELSE GREATEST(COALESCE(v_sub.current_period_end, NOW()), NOW()) + INTERVAL '365 days'
            END;
        END IF;
        IF LOWER(p_action) IN ('upgrade', 'downgrade') THEN
            v_new_end := CASE WHEN v_cycle = 'monthly' THEN NOW() + INTERVAL '30 days' ELSE NOW() + INTERVAL '365 days' END;
        END IF;
    ELSIF LOWER(p_action) = 'grace_period' THEN
        v_new_status := 'grace_period';
        v_new_end := v_sub.current_period_end;
        v_grace_end := NOW() + make_interval(days => COALESCE(v_sub.grace_period_days, 7));
    ELSIF LOWER(p_action) = 'cancel' THEN
        v_new_status := 'cancelled';
        v_new_end := v_sub.current_period_end;
    ELSIF LOWER(p_action) = 'expire' THEN
        v_new_status := 'expired';
        v_new_end := NOW();
    ELSIF LOWER(p_action) = 'suspend' THEN
        v_new_status := 'suspended';
        v_new_end := v_sub.current_period_end;
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'error', 'Unsupported subscription action');
    END IF;

    UPDATE public.institute_subscriptions
    SET plan_id = COALESCE(v_plan.id, plan_id),
        plan_code = COALESCE(v_plan.code, plan_code),
        billing_cycle = v_cycle,
        status = v_new_status,
        current_period_start = CASE WHEN LOWER(v_prev_status) = 'pending_activation' AND v_new_status = 'active' THEN NOW() ELSE current_period_start END,
        current_period_end = v_new_end,
        grace_period_ends_at = v_grace_end,
        cancelled_at = CASE WHEN v_new_status = 'cancelled' THEN NOW() ELSE cancelled_at END,
        cancel_reason = CASE WHEN v_new_status = 'cancelled' THEN p_reason ELSE cancel_reason END,
        unit_price = CASE WHEN v_cycle = 'monthly' THEN COALESCE(v_plan.price_per_month, unit_price) ELSE COALESCE(NULLIF(unit_price, 0), v_plan.price_per_year) END,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE institute_id = p_institute_id;

    UPDATE public.institutes
    SET subscription_status = v_new_status,
        subscription_tier = COALESCE(v_plan.code, subscription_tier),
        subscription_end_date = v_new_end,
        activated_at = CASE WHEN v_new_status = 'active' THEN COALESCE(activated_at, NOW()) ELSE activated_at END,
        max_students = COALESCE(v_plan.max_students, max_students),
        updated_at = NOW()
    WHERE id = p_institute_id;

    UPDATE public.institute_storage_usage
    SET quota_mb = LEAST(2147483647, COALESCE(NULLIF(v_plan.server_size_gb, 0) * 1024, v_plan.max_storage_mb, quota_mb))
    WHERE institute_id = p_institute_id;

    INSERT INTO public.subscription_events (
        institute_id, subscription_id, event_type, previous_plan, new_plan, previous_status, new_status, actor_id, reason
    )
    VALUES (
        p_institute_id, v_sub.id, LOWER(p_action), v_prev_plan, COALESCE(v_plan.code, v_prev_plan), v_prev_status, v_new_status, p_actor_id, p_reason
    );

    RETURN jsonb_build_object('success', TRUE, 'status', v_new_status, 'plan_code', COALESCE(v_plan.code, v_prev_plan), 'period_end', v_new_end);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_record_payment_idempotent(
    p_institute_id uuid,
    p_invoice_id uuid,
    p_gateway text,
    p_gateway_order_id text,
    p_gateway_payment_id text,
    p_idempotency_key text,
    p_amount numeric,
    p_status text,
    p_webhook_verified boolean,
    p_failure_reason text DEFAULT NULL::text,
    p_raw_event jsonb DEFAULT '{}'::jsonb,
    p_actor_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_existing RECORD;
    v_payment_id UUID;
    v_sub_status TEXT;
    v_action TEXT := 'renew';
BEGIN
    SELECT * INTO v_existing FROM public.subscription_payments WHERE idempotency_key = p_idempotency_key LIMIT 1;
    IF FOUND THEN
        RETURN jsonb_build_object('success', TRUE, 'duplicate', TRUE, 'payment_id', v_existing.id, 'status', v_existing.status);
    END IF;

    INSERT INTO public.subscription_payments (
        invoice_id, institute_id, gateway, gateway_order_id, gateway_payment_id, idempotency_key,
        amount, status, webhook_verified, failure_reason, raw_event, recorded_by
    )
    VALUES (
        p_invoice_id, p_institute_id, p_gateway, p_gateway_order_id, p_gateway_payment_id, p_idempotency_key,
        p_amount, LOWER(p_status), p_webhook_verified, p_failure_reason, COALESCE(p_raw_event, '{}'::jsonb), p_actor_id
    )
    RETURNING id INTO v_payment_id;

    IF LOWER(p_status) = 'captured' AND p_webhook_verified = TRUE THEN
        IF p_invoice_id IS NOT NULL THEN
            UPDATE public.subscription_invoices
            SET status = 'paid', paid_at = NOW(), updated_at = NOW()
            WHERE id = p_invoice_id;
        END IF;

        UPDATE public.payments
        SET status = 'success',
            gateway_ref_id = COALESCE(p_gateway_payment_id, gateway_ref_id),
            verified_at = NOW(),
            paid_at = NOW(),
            updated_at = NOW()
        WHERE institute_id = p_institute_id AND status = 'pending';

        SELECT LOWER(status) INTO v_sub_status
        FROM public.institute_subscriptions WHERE institute_id = p_institute_id LIMIT 1;
        IF v_sub_status = 'pending_activation' THEN
            v_action := 'activate';
        END IF;

        PERFORM public.fn_platform_change_institute_subscription(
            p_institute_id, v_action, NULL, NULL, 'Verified payment captured: ' || COALESCE(p_gateway_payment_id, p_idempotency_key), p_actor_id
        );
    ELSIF LOWER(p_status) = 'failed' AND p_invoice_id IS NOT NULL THEN
        UPDATE public.subscription_invoices
        SET status = 'failed', updated_at = NOW()
        WHERE id = p_invoice_id AND status <> 'paid';
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'duplicate', FALSE, 'payment_id', v_payment_id, 'status', LOWER(p_status));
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
    v_payment_method TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_payload ->> 'payment_method', ''))), ''), 'razorpay');
    v_coupon_code TEXT := NULLIF(UPPER(TRIM(COALESCE(p_payload ->> 'coupon_code', ''))), '');
    v_max_users_req INT := GREATEST(COALESCE((p_payload ->> 'max_users')::INT, 0), 0);
    v_plan RECORD;
    v_rate_day NUMERIC(12,2) := 2.00;
    v_max_users INT := 500;
    v_plan_disc NUMERIC(5,2) := 0;
    v_base_subtotal NUMERIC(12,2) := 0;
    v_coupon_res JSONB := '{}'::jsonb;
    v_coupon_id UUID := NULL;
    v_coupon_disc NUMERIC(12,2) := 0;
    v_after_coupon NUMERIC(12,2) := 0;
    v_tax_amount NUMERIC(12,2) := 0;
    v_total_amount NUMERIC(12,2) := 0;
    v_require_act BOOLEAN := TRUE;
    v_payment_ref TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload ->> 'payment_ref', '')), ''), 'TXN-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::text, '-', '') FROM 1 FOR 10)));
    v_reg_res JSONB;
    v_inst_id UUID;
    v_sub_id UUID;
    v_gen_uid TEXT := 'ADM-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::text, '-', '') FROM 1 FOR 6));
    v_inv_id UUID := NULL;
    v_inv_num TEXT := 'INV-ONB-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::text, '-', '') FROM 1 FOR 8));
BEGIN
    SELECT * INTO v_plan FROM public.subscription_plans
    WHERE LOWER(code) = LOWER(v_plan_code)
      AND is_active = TRUE
      AND (expires_at IS NULL OR expires_at > NOW())
      AND (v_partner_id IS NULL OR partner_id = v_partner_id OR partner_id IS NULL)
    ORDER BY (partner_id IS NOT DISTINCT FROM v_partner_id) DESC NULLS LAST, partner_id DESC NULLS LAST
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Selected subscription plan is unavailable or expired');
    END IF;

    v_rate_day := COALESCE(v_plan.price_per_user_per_day, 2.00);
    v_max_users := COALESCE(NULLIF(v_max_users_req, 0), NULLIF(v_plan.max_users, 0), 500);
    v_plan_disc := CASE WHEN v_plan.discount_expires_at IS NULL OR v_plan.discount_expires_at > NOW() THEN COALESCE(v_plan.discount_percent, 0) ELSE 0 END;

    IF v_billing_cycle = 'trial' THEN
        v_base_subtotal := 0;
        v_tax_amount := 0;
        v_total_amount := 0;
        v_require_act := FALSE;
    ELSE
        v_base_subtotal := ROUND(v_rate_day * v_max_users * 365.0 * (1.0 - v_plan_disc / 100.0), 2);
        IF v_coupon_code IS NOT NULL THEN
            v_coupon_res := public.fn_public_validate_coupon(v_coupon_code, v_plan.code, v_base_subtotal, v_partner_id, v_admin_email);
            IF NOT COALESCE((v_coupon_res ->> 'valid')::BOOLEAN, FALSE) THEN
                RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', COALESCE(v_coupon_res ->> 'error', 'Invalid coupon code'));
            END IF;
            v_coupon_id := NULLIF(v_coupon_res ->> 'coupon_id', '')::UUID;
            v_coupon_disc := COALESCE((v_coupon_res ->> 'discount_applied')::NUMERIC, 0);
        END IF;
        v_after_coupon := GREATEST(v_base_subtotal - v_coupon_disc, 0);
        v_tax_amount := ROUND(v_after_coupon * 0.18, 2);
        v_total_amount := ROUND(v_after_coupon + v_tax_amount, 2);
        v_require_act := TRUE;
    END IF;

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
        v_plan.code,
        v_billing_cycle,
        v_domain,
        jsonb_build_object(
            'primary_color', COALESCE(NULLIF(p_payload ->> 'primary_color', ''), '#2563EB'),
            'institute_type', COALESCE(NULLIF(p_payload ->> 'institute_type', ''), 'Institute')
        ),
        jsonb_build_object(
            'board', v_board,
            'max_users', v_max_users,
            'subtotal', v_base_subtotal,
            'coupon_code', v_coupon_code,
            'discount_amount', v_coupon_disc,
            'tax_amount', v_tax_amount,
            'total_amount', v_total_amount,
            'payment_method', v_payment_method,
            'onboard_source', 'public_get_started'
        ),
        '[]'::jsonb,
        replace(gen_random_uuid()::TEXT || gen_random_uuid()::TEXT, '-', ''),
        NULL,
        v_partner_id,
        v_require_act
    );

    IF NOT COALESCE((v_reg_res ->> 'success')::BOOLEAN, FALSE) THEN
        RETURN v_reg_res;
    END IF;

    v_inst_id := (v_reg_res ->> 'institute_id')::UUID;
    v_sub_id := (v_reg_res ->> 'subscription_id')::UUID;

    UPDATE public.institute_subscriptions
    SET coupon_code = v_coupon_code,
        discount_applied = v_coupon_disc,
        unit_price = v_total_amount
    WHERE id = v_sub_id;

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

    INSERT INTO public.institute_mail_subscriptions (institute_id, enabled, pricing_model, rate_per_unit, monthly_limit, emails_sent)
    VALUES (v_inst_id, TRUE, 'per_email', 0.10, 5000, 0)
    ON CONFLICT DO NOTHING;

    IF v_total_amount > 0 OR v_billing_cycle <> 'trial' THEN
        INSERT INTO public.subscription_invoices (
            invoice_number, institute_id, subscription_id, plan_id, billing_cycle,
            subtotal, tax_amount, discount_amount, total_amount, currency, status,
            due_date, billing_period_start, billing_period_end, notes
        ) VALUES (
            v_inv_num, v_inst_id, v_sub_id, v_plan.id,
            v_billing_cycle,
            v_base_subtotal, v_tax_amount, v_coupon_disc, v_total_amount,
            COALESCE(NULLIF(v_plan.currency, ''), 'INR'),
            'issued',
            NOW() + INTERVAL '7 days',
            NOW(), NOW() + INTERVAL '365 days',
            'Self-Serve Institute Onboarding (' || v_payment_method || ')' || CASE WHEN v_coupon_code IS NOT NULL THEN ' • Coupon ' || v_coupon_code ELSE '' END
        )
        RETURNING id INTO v_inv_id;

        INSERT INTO public.payments (
            institute_id, amount, payment_method, status, description, initiated_by, transaction_id, currency
        ) VALUES (
            v_inst_id, v_total_amount, v_payment_method, 'pending',
            'Institute Onboarding: ' || v_plan.code || ' (' || v_billing_cycle || ')',
            v_user_id, v_payment_ref, COALESCE(NULLIF(v_plan.currency, ''), 'INR')
        );

        IF v_coupon_id IS NOT NULL THEN
            INSERT INTO public.subscription_coupon_redemptions (
                coupon_id, coupon_code, institute_id, invoice_id, partner_id, applicant_email, currency, discount_applied
            ) VALUES (
                v_coupon_id, v_coupon_code, v_inst_id, v_inv_id, v_partner_id, v_admin_email, COALESCE(NULLIF(v_plan.currency, ''), 'INR'), v_coupon_disc
            );
            UPDATE public.subscription_coupons
            SET redeemed_count = COALESCE(redeemed_count, 0) + 1, updated_at = NOW()
            WHERE id = v_coupon_id;
        END IF;
    END IF;

    RETURN v_reg_res || jsonb_build_object(
        'invoice_id', v_inv_id,
        'invoice_number', v_inv_num,
        'transaction_ref', v_payment_ref,
        'admin_user_id', v_user_id,
        'payment_required', v_require_act,
        'subtotal', v_base_subtotal,
        'coupon_code', v_coupon_code,
        'discount_amount', v_coupon_disc,
        'tax_amount', v_tax_amount,
        'total_amount', v_total_amount,
        'currency', COALESCE(NULLIF(v_plan.currency, ''), 'INR')
    );
END;
$$;

-- ============================================================================
-- 7. Sync Partner Tenant State SP (Gap 3 & Gap 10)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_sync_partner_tenant_state(p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_partner_id UUID := NULLIF(BTRIM(p_payload ->> 'partner_id'), '')::UUID;
    v_deleted BOOLEAN := COALESCE((p_payload ->> 'deleted')::BOOLEAN, FALSE);
    v_company TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'company_name', '')), '');
    v_code TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'partner_code', '')), '');
    v_status TEXT := LOWER(COALESCE(NULLIF(TRIM(COALESCE(p_payload ->> 'status', '')), ''), 'active'));
    v_dom TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload ->> 'custom_domain', ''))), '');
    v_email TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload ->> 'owner_email', ''))), '');
    v_owner_name TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload ->> 'owner_name', '')), ''), v_company, 'Partner Owner');
    v_owner_phone TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'owner_phone', '')), '');
    v_support_email TEXT := NULLIF(LOWER(TRIM(COALESCE(p_payload ->> 'support_email', ''))), '');
    v_support_phone TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'support_phone', '')), '');
    v_address TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'address', '')), '');
    v_city TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'city', '')), '');
    v_state TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'state', '')), '');
    v_country TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload ->> 'country', '')), ''), 'India');
    v_pincode TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'pincode', '')), '');
    v_branding JSONB := COALESCE(p_payload -> 'branding', '{}'::jsonb);
    v_max_inst INT := GREATEST(COALESCE((p_payload ->> 'max_institutes_quota')::INT, 25), 1);
    v_max_stu INT := GREATEST(COALESCE((p_payload ->> 'max_students_quota')::INT, 5000), 1);
    v_plan_code TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload ->> 'plan_code', '')), ''), 'edushamiit_premium');
BEGIN
    IF v_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'partner_id is required');
    END IF;

    IF v_deleted THEN
        INSERT INTO public.federated_partners (
            id, company_name, partner_code, status, primary_domain, owner_email, owner_name,
            owner_phone, support_email, support_phone, address, city, state, country, pincode,
            branding, max_institutes_quota, max_students_quota, plan_code, deleted_at, updated_at
        ) VALUES (
            v_partner_id, COALESCE(v_company, 'Partner'), COALESCE(v_code, 'PRT'), 'archived', NULL, v_email, v_owner_name,
            v_owner_phone, v_support_email, v_support_phone, v_address, v_city, v_state, v_country, v_pincode,
            v_branding, v_max_inst, v_max_stu, v_plan_code, NOW(), NOW()
        )
        ON CONFLICT (id) DO UPDATE SET
            status = 'archived',
            archived_primary_domain = COALESCE(NULLIF(TRIM(public.federated_partners.primary_domain), ''), public.federated_partners.archived_primary_domain),
            primary_domain = NULL,
            deleted_at = COALESCE(public.federated_partners.deleted_at, NOW()),
            updated_at = NOW();

        UPDATE public.platform_users
        SET status = 'suspended', updated_at = NOW()
        WHERE partner_id = v_partner_id AND COALESCE(is_platform_owner, FALSE) = FALSE;

        RETURN jsonb_build_object('success', TRUE, 'partner_id', v_partner_id, 'deleted', TRUE, 'status', 'archived');
    END IF;

    IF v_dom IS NOT NULL THEN
        UPDATE public.federated_partners
        SET primary_domain = NULL, updated_at = NOW()
        WHERE id <> v_partner_id
          AND LOWER(TRIM(COALESCE(primary_domain, ''))) = LOWER(v_dom);
    END IF;

    INSERT INTO public.federated_partners (
        id, company_name, partner_code, status, primary_domain, archived_primary_domain,
        owner_email, owner_name, owner_phone, support_email, support_phone,
        address, city, state, country, pincode, branding,
        max_institutes_quota, max_students_quota, plan_code, deleted_at, updated_at
    ) VALUES (
        v_partner_id, COALESCE(v_company, 'Partner'), COALESCE(v_code, 'PRT'), v_status, v_dom, v_dom,
        v_email, v_owner_name, v_owner_phone, v_support_email, v_support_phone,
        v_address, v_city, v_state, v_country, v_pincode, v_branding,
        v_max_inst, v_max_stu, v_plan_code, NULL, NOW()
    )
    ON CONFLICT (id) DO UPDATE SET
        company_name = COALESCE(NULLIF(EXCLUDED.company_name, ''), public.federated_partners.company_name),
        partner_code = COALESCE(NULLIF(EXCLUDED.partner_code, ''), public.federated_partners.partner_code),
        status = COALESCE(NULLIF(EXCLUDED.status, ''), public.federated_partners.status),
        primary_domain = CASE WHEN v_dom IS NULL THEN NULL ELSE v_dom END,
        archived_primary_domain = COALESCE(v_dom, public.federated_partners.archived_primary_domain),
        owner_email = COALESCE(NULLIF(EXCLUDED.owner_email, ''), public.federated_partners.owner_email),
        owner_name = COALESCE(NULLIF(EXCLUDED.owner_name, ''), public.federated_partners.owner_name),
        owner_phone = COALESCE(NULLIF(EXCLUDED.owner_phone, ''), public.federated_partners.owner_phone),
        support_email = COALESCE(NULLIF(EXCLUDED.support_email, ''), public.federated_partners.support_email),
        support_phone = COALESCE(NULLIF(EXCLUDED.support_phone, ''), public.federated_partners.support_phone),
        address = COALESCE(NULLIF(EXCLUDED.address, ''), public.federated_partners.address),
        city = COALESCE(NULLIF(EXCLUDED.city, ''), public.federated_partners.city),
        state = COALESCE(NULLIF(EXCLUDED.state, ''), public.federated_partners.state),
        country = COALESCE(NULLIF(EXCLUDED.country, ''), public.federated_partners.country),
        pincode = COALESCE(NULLIF(EXCLUDED.pincode, ''), public.federated_partners.pincode),
        branding = COALESCE(public.federated_partners.branding, '{}'::jsonb) || COALESCE(EXCLUDED.branding, '{}'::jsonb),
        max_institutes_quota = EXCLUDED.max_institutes_quota,
        max_students_quota = EXCLUDED.max_students_quota,
        plan_code = EXCLUDED.plan_code,
        deleted_at = NULL,
        updated_at = NOW();

    UPDATE public.platform_users pu
    SET status = CASE
            WHEN v_status IN ('suspended', 'terminated', 'archived')
             AND NOT EXISTS (
                 SELECT 1 FROM public.federated_partner_users fpu
                 JOIN public.federated_partners fp ON fp.id = fpu.partner_id
                 WHERE fpu.platform_user_id = pu.id
                   AND fpu.partner_id <> v_partner_id
                   AND fp.deleted_at IS NULL
                   AND LOWER(COALESCE(fp.status, 'active')) NOT IN ('suspended', 'terminated', 'archived')
             ) THEN 'suspended'
            WHEN v_status NOT IN ('suspended', 'terminated', 'archived') THEN 'active'
            ELSE pu.status
        END,
        updated_at = NOW()
    WHERE pu.partner_id = v_partner_id AND COALESCE(pu.is_platform_owner, FALSE) = FALSE;

    PERFORM public.fn_seed_partner_public_website_defaults(
        v_partner_id,
        jsonb_build_object(
            'company_name', v_company,
            'owner_email', v_email,
            'contact_email', v_support_email,
            'owner_phone', v_owner_phone,
            'contact_phone', v_support_phone,
            'address', v_address,
            'city', v_city,
            'state', v_state,
            'country', v_country,
            'pincode', v_pincode,
            'branding', v_branding
        )
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'partner_id', v_partner_id,
        'deleted', FALSE,
        'status', v_status,
        'max_institutes_quota', v_max_inst,
        'max_students_quota', v_max_stu,
        'plan_code', v_plan_code
    );
END;
$$;

-- ============================================================================
-- 8. Daily Per-User Metering & Trial/Grace Dunning Automation SP (Gap 7)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_platform_run_subscription_metering_and_dunning()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_metered INT := 0;
    v_to_grace INT := 0;
    v_to_expired INT := 0;
    v_sub RECORD;
BEGIN
    -- 1. Snapshot daily active user count and accrued charge per active/trial/grace institute
    INSERT INTO public.subscription_daily_metering (
        institute_id, subscription_id, partner_id, meter_date, active_users_count, rate_per_user_per_day, daily_charge, currency
    )
    SELECT
        s.id,
        ss.id,
        s.partner_id,
        CURRENT_DATE,
        GREATEST((SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND COALESCE(LOWER(p.status), 'active') = 'active' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)), 0),
        COALESCE(NULLIF(ss.price_per_user_per_day, 0), sp.price_per_user_per_day, 2.00),
        ROUND(
            GREATEST((SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND COALESCE(LOWER(p.status), 'active') = 'active' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)), 0)
            * COALESCE(NULLIF(ss.price_per_user_per_day, 0), sp.price_per_user_per_day, 2.00),
            2
        ),
        COALESCE(NULLIF(ss.currency, ''), 'INR')
    FROM public.institute_subscriptions ss
    JOIN public.institutes s ON s.id = ss.institute_id AND s.deleted_at IS NULL
    LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
    WHERE LOWER(ss.status) IN ('active', 'trial', 'grace_period')
    ON CONFLICT (institute_id, meter_date) DO UPDATE SET
        active_users_count = EXCLUDED.active_users_count,
        rate_per_user_per_day = EXCLUDED.rate_per_user_per_day,
        daily_charge = EXCLUDED.daily_charge;
    GET DIAGNOSTICS v_metered = ROW_COUNT;

    -- 2. Move expired trials / active periods past period_end into grace_period
    FOR v_sub IN
        SELECT ss.institute_id, ss.id AS subscription_id, s.partner_id, s.name AS institute_name, COALESCE(ss.grace_period_days, 7) AS grace_days
        FROM public.institute_subscriptions ss
        JOIN public.institutes s ON s.id = ss.institute_id AND s.deleted_at IS NULL
        WHERE (LOWER(ss.status) = 'trial' AND ss.trial_ends_at IS NOT NULL AND ss.trial_ends_at < NOW())
           OR (LOWER(ss.status) = 'active' AND ss.current_period_end IS NOT NULL AND ss.current_period_end < NOW())
    LOOP
        UPDATE public.institute_subscriptions
        SET status = 'grace_period',
            grace_period_ends_at = COALESCE(grace_period_ends_at, NOW() + make_interval(days => GREATEST(v_sub.grace_days, 1))),
            updated_at = NOW()
        WHERE id = v_sub.subscription_id;

        UPDATE public.institutes
        SET subscription_status = 'grace_period', updated_at = NOW()
        WHERE id = v_sub.institute_id;

        INSERT INTO public.notifications (
            partner_id, institute_id, title, body, message, type, category,
            reference_id, reference_type, action_url, portal_scope, priority, status
        ) VALUES (
            v_sub.partner_id, v_sub.institute_id,
            'Subscription Grace Period Started',
            format('%s entered its %s-day grace period. Renew now to avoid service suspension.', v_sub.institute_name, GREATEST(v_sub.grace_days, 1)),
            format('%s entered its grace period. Please renew.', v_sub.institute_name),
            'fee_overdue', 'Billing', v_sub.subscription_id, 'subscription', '/platform/subscriptions', 'platform', 'high', 'New'
        );
        v_to_grace := v_to_grace + 1;
    END LOOP;

    -- 3. Expire subscriptions whose grace period has elapsed
    FOR v_sub IN
        SELECT ss.institute_id, ss.id AS subscription_id, s.partner_id, s.name AS institute_name
        FROM public.institute_subscriptions ss
        JOIN public.institutes s ON s.id = ss.institute_id AND s.deleted_at IS NULL
        WHERE LOWER(ss.status) = 'grace_period'
          AND ss.grace_period_ends_at IS NOT NULL
          AND ss.grace_period_ends_at < NOW()
    LOOP
        UPDATE public.institute_subscriptions SET status = 'expired', updated_at = NOW() WHERE id = v_sub.subscription_id;
        UPDATE public.institutes SET subscription_status = 'expired', updated_at = NOW() WHERE id = v_sub.institute_id;
        INSERT INTO public.notifications (
            partner_id, institute_id, title, body, message, type, category,
            reference_id, reference_type, action_url, portal_scope, priority, status
        ) VALUES (
            v_sub.partner_id, v_sub.institute_id,
            'Subscription Expired',
            format('%s grace period ended and subscription expired.', v_sub.institute_name),
            format('%s subscription expired.', v_sub.institute_name),
            'fee_overdue', 'Billing', v_sub.subscription_id, 'subscription', '/platform/subscriptions', 'platform', 'critical', 'New'
        );
        v_to_expired := v_to_expired + 1;
    END LOOP;

    RETURN jsonb_build_object(
        'success', TRUE,
        'metered_institutes', v_metered,
        'moved_to_grace', v_to_grace,
        'moved_to_expired', v_to_expired
    );
END;
$$;

-- ============================================================================
-- 9. Partner-Level Live Chat Automation Rules & Runtime SPs (Gap 8)
-- ============================================================================
DROP FUNCTION IF EXISTS public.fn_lc_run_automation_for_message(uuid, uuid, text);
CREATE OR REPLACE FUNCTION public.fn_lc_run_automation_for_message(
    p_institute_id uuid DEFAULT NULL,
    p_conversation_id uuid DEFAULT NULL,
    p_message_text text DEFAULT '',
    p_partner_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_lower TEXT := LOWER(COALESCE(p_message_text, ''));
    v_rule RECORD;
    v_kw TEXT;
    v_matched BOOLEAN;
    v_exec_key TEXT;
    v_inserted_id UUID;
    v_sa JSONB;
    v_actions JSONB := '[]'::jsonb;
BEGIN
    IF p_institute_id IS NULL AND p_partner_id IS NULL THEN
        RETURN '[]'::jsonb;
    END IF;

    FOR v_rule IN
        SELECT *
        FROM public.live_chat_automation_rules
        WHERE (
                (p_institute_id IS NOT NULL AND institute_id = p_institute_id)
                OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND partner_id = p_partner_id)
              )
          AND trigger_event = 'ON_VISITOR_MESSAGE'
          AND is_active = TRUE
        ORDER BY execution_order ASC
    LOOP
        v_matched := FALSE;
        FOR v_kw IN
            SELECT LOWER(value)
            FROM jsonb_array_elements_text(COALESCE(v_rule.condition_json->'keywords', '[]'::jsonb))
        LOOP
            IF v_kw <> '' AND POSITION(v_kw IN v_lower) > 0 THEN
                v_matched := TRUE;
                EXIT;
            END IF;
        END LOOP;

        IF v_matched THEN
            v_exec_key := 'RULE_' || v_rule.id::TEXT;
            v_inserted_id := NULL;
            INSERT INTO public.live_chat_automation_logs (
                rule_id, conversation_id, institute_id, partner_id, trigger_event, execution_key, action_result
            ) VALUES (
                v_rule.id, p_conversation_id, p_institute_id, COALESCE(p_partner_id, v_rule.partner_id),
                'ON_VISITOR_MESSAGE', v_exec_key, COALESCE(v_rule.action_json, '{}'::jsonb)
            )
            ON CONFLICT (conversation_id, execution_key) DO NOTHING
            RETURNING id INTO v_inserted_id;

            IF v_inserted_id IS NOT NULL THEN
                FOR v_sa IN
                    SELECT value
                    FROM jsonb_array_elements(COALESCE(v_rule.action_json->'suggest_actions', '[]'::jsonb))
                LOOP
                    IF jsonb_typeof(v_sa) = 'object' THEN
                        v_actions := v_actions || jsonb_build_array(v_sa);
                    END IF;
                END LOOP;
                IF COALESCE(v_rule.action_json->>'quick_action_label', '') <> '' AND COALESCE(v_rule.action_json->>'quick_action_route', '') <> '' THEN
                    v_actions := v_actions || jsonb_build_array(jsonb_build_object(
                        'label', v_rule.action_json->>'quick_action_label',
                        'route', v_rule.action_json->>'quick_action_route'
                    ));
                END IF;
            END IF;
        END IF;
    END LOOP;

    RETURN v_actions;
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_lc_admin_list_automation_rules(uuid);
CREATE OR REPLACE FUNCTION public.fn_lc_admin_list_automation_rules(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', r.id::text,
                'institute_id', r.institute_id::text,
                'partner_id', r.partner_id::text,
                'rule_name', r.rule_name,
                'description', COALESCE(r.description, ''),
                'trigger_event', r.trigger_event,
                'condition_json', COALESCE(r.condition_json, '{}'::jsonb),
                'action_json', COALESCE(r.action_json, '{}'::jsonb),
                'execution_order', r.execution_order,
                'is_active', r.is_active,
                'created_at', r.created_at
            ) ORDER BY r.execution_order ASC, r.created_at ASC
        ),
        '[]'::jsonb
    )
    FROM public.live_chat_automation_rules r
    WHERE (p_institute_id IS NULL AND p_partner_id IS NULL)
       OR (p_institute_id IS NOT NULL AND r.institute_id = p_institute_id)
       OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND r.partner_id = p_partner_id);
$function$;

DROP FUNCTION IF EXISTS public.fn_lc_admin_list_automation_logs(uuid, int);
CREATE OR REPLACE FUNCTION public.fn_lc_admin_list_automation_logs(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_limit int DEFAULT 50,
    p_partner_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', sub.id::text,
                'rule_id', sub.rule_id::text,
                'rule_name', sub.rule_name,
                'trigger_event', sub.trigger_event,
                'conversation_id', sub.conversation_id::text,
                'reference_number', sub.reference_number,
                'execution_key', sub.execution_key,
                'action_result', sub.action_result,
                'created_at', sub.created_at
            )
        ),
        '[]'::jsonb
    )
    FROM (
        SELECT
            l.id, l.rule_id, COALESCE(r.rule_name, 'Automation Rule') AS rule_name,
            COALESCE(l.trigger_event, r.trigger_event, 'ON_VISITOR_MESSAGE') AS trigger_event,
            l.conversation_id, c.reference_number, l.execution_key, l.action_result, l.created_at
        FROM public.live_chat_automation_logs l
        LEFT JOIN public.live_chat_automation_rules r ON r.id = l.rule_id
        LEFT JOIN public.live_chat_conversations c ON c.id = l.conversation_id
        WHERE (p_institute_id IS NULL AND p_partner_id IS NULL)
           OR (p_institute_id IS NOT NULL AND l.institute_id = p_institute_id)
           OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND COALESCE(l.partner_id, c.partner_id) = p_partner_id)
        ORDER BY l.created_at DESC
        LIMIT GREATEST(COALESCE(p_limit, 50), 1)
    ) sub;
$function$;

DROP FUNCTION IF EXISTS public.fn_lc_admin_save_automation_rule(uuid, uuid, jsonb);
CREATE OR REPLACE FUNCTION public.fn_lc_admin_save_automation_rule(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_payload jsonb DEFAULT '{}'::jsonb,
    p_partner_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := NULLIF(BTRIM(p_payload ->> 'id'), '')::UUID;
    v_eff_partner UUID := COALESCE(p_partner_id, NULLIF(BTRIM(p_payload ->> 'partner_id'), '')::UUID);
    v_name TEXT := TRIM(COALESCE(p_payload ->> 'rule_name', ''));
    v_desc TEXT := NULLIF(TRIM(COALESCE(p_payload ->> 'description', '')), '');
    v_event TEXT := COALESCE(NULLIF(TRIM(p_payload ->> 'trigger_event'), ''), 'ON_VISITOR_MESSAGE');
    v_cond JSONB := COALESCE(p_payload -> 'condition_json', '{}'::jsonb);
    v_act JSONB := COALESCE(p_payload -> 'action_json', '{}'::jsonb);
    v_order INT := COALESCE((p_payload ->> 'execution_order')::INT, 100);
    v_active BOOLEAN := COALESCE((p_payload ->> 'is_active')::BOOLEAN, TRUE);
    v_row public.live_chat_automation_rules%ROWTYPE;
BEGIN
    IF v_name = '' THEN
        RAISE EXCEPTION 'Rule name is required';
    END IF;
    IF v_id IS NOT NULL THEN
        UPDATE public.live_chat_automation_rules SET
            rule_name = v_name,
            description = v_desc,
            trigger_event = v_event,
            condition_json = v_cond,
            action_json = v_act,
            execution_order = v_order,
            is_active = v_active,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.live_chat_automation_rules (
            institute_id, partner_id, rule_name, description, trigger_event, condition_json,
            action_json, execution_order, is_active, created_by, updated_by
        ) VALUES (
            p_institute_id, v_eff_partner, v_name, v_desc, v_event, v_cond,
            v_act, v_order, v_active, p_actor_id, p_actor_id
        )
        RETURNING * INTO v_row;
    END IF;
    RETURN to_jsonb(v_row);
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_lc_seed_recommended_automation_rules(uuid, uuid);
CREATE OR REPLACE FUNCTION public.fn_lc_seed_recommended_automation_rules(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_eff_inst UUID := p_institute_id;
    v_eff_partner UUID := p_partner_id;
    v_inserted INT := 0;
BEGIN
    IF v_eff_inst IS NULL AND v_eff_partner IS NULL THEN
        SELECT id INTO v_eff_inst FROM public.institutes WHERE deleted_at IS NULL ORDER BY created_at ASC LIMIT 1;
    END IF;
    IF v_eff_inst IS NULL AND v_eff_partner IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'inserted', 0, 'error', 'No institute or partner context');
    END IF;

    INSERT INTO public.live_chat_automation_rules (
        institute_id, partner_id, rule_name, description, trigger_event, condition_json, action_json, execution_order, is_active, created_by, updated_by
    )
    SELECT v_eff_inst, v_eff_partner, seed.rule_name, seed.description, seed.trigger_event, seed.condition_json, seed.action_json, seed.execution_order, TRUE, p_actor_id, p_actor_id
    FROM (
        VALUES
        (
            'Plans, Pricing & Onboarding Fast-Track',
            'Surfaces Self-Onboarding link and high priority routing when visitors ask about plans or pricing.',
            'ON_VISITOR_MESSAGE',
            '{"keywords":["admission","fees","pricing","plans","onboard","get started","fee structure"]}'::jsonb,
            '{"tag":"PLANS_LEAD","priority":"High","quick_action_label":"View Plans & Onboard","quick_action_route":"/get-started"}'::jsonb,
            10
        ),
        (
            'Instant Live Advisor Handover',
            'Alerts available online advisors and surfaces live agent request.',
            'ON_VISITOR_MESSAGE',
            '{"keywords":["live agent","human","real person","talk to agent","callback","call me","speak to"]}'::jsonb,
            '{"tag":"HANDOVER_REQUESTED","priority":"Urgent","trigger_handover":true,"ring_advisors":true,"quick_action_label":"Talk to Live Agent","quick_action_route":"__handover__"}'::jsonb,
            5
        )
    ) AS seed(rule_name, description, trigger_event, condition_json, action_json, execution_order)
    WHERE NOT EXISTS (
        SELECT 1 FROM public.live_chat_automation_rules ex
        WHERE (
                (v_eff_inst IS NOT NULL AND ex.institute_id = v_eff_inst)
                OR (v_eff_inst IS NULL AND v_eff_partner IS NOT NULL AND ex.partner_id = v_eff_partner)
              )
          AND LOWER(ex.rule_name) = LOWER(seed.rule_name)
    );

    GET DIAGNOSTICS v_inserted = ROW_COUNT;

    RETURN jsonb_build_object(
        'success', TRUE,
        'inserted', v_inserted,
        'data', public.fn_lc_admin_list_automation_rules(v_eff_inst, v_eff_partner)
    );
END;
$function$;

-- ============================================================================
-- 10. Alerts & Notifications Stored Procedures (Gap 10)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_alerts_list_and_stats(
    p_user_id UUID,
    p_is_admin_view BOOLEAN DEFAULT FALSE,
    p_is_cross_inst BOOLEAN DEFAULT FALSE,
    p_eff_institute UUID DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 10,
    p_include_e2e BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 10), 1);
    v_limit INT := GREATEST(COALESCE(p_page_size, 10), 1);
    v_sort_by TEXT := LOWER(COALESCE(NULLIF(BTRIM(p_sort_by), ''), 'created_at'));
    v_sort_asc BOOLEAN := LOWER(COALESCE(p_sort_order, 'desc')) = 'asc';
    v_cat TEXT := LOWER(COALESCE(NULLIF(BTRIM(p_category), ''), ''));
    v_pri TEXT := LOWER(COALESCE(NULLIF(BTRIM(p_priority), ''), ''));
    v_stat TEXT := LOWER(COALESCE(NULLIF(BTRIM(p_status), ''), ''));
    v_kw TEXT := CASE WHEN COALESCE(BTRIM(p_search), '') <> '' THEN '%' || LOWER(BTRIM(p_search)) || '%' ELSE NULL END;
    v_stats JSONB;
    v_total BIGINT := 0;
    v_alerts JSONB := '[]'::JSONB;
    v_settings JSONB;
BEGIN
    WITH base_rows AS (
        SELECT
            n.*,
            CASE WHEN n.user_id IS NULL THEN COALESCE(nrr.is_read, FALSE) ELSE COALESCE(n.is_read, FALSE) END AS eff_is_read,
            CASE WHEN n.user_id IS NULL AND COALESCE(nrr.status, '') <> '' THEN nrr.status ELSE COALESCE(n.status, 'New') END AS eff_status
        FROM public.notifications n
        LEFT JOIN public.notification_read_receipts nrr
            ON nrr.notification_id = n.id AND nrr.user_id = p_user_id
        WHERE (n.user_id IS NOT NULL OR NOT COALESCE(nrr.is_dismissed, FALSE))
          AND (p_include_e2e OR COALESCE((n.metadata ->> '_e2e_test')::boolean, FALSE) = FALSE)
          AND (
              CASE
                  WHEN p_is_admin_view THEN
                      CASE
                          WHEN NOT p_is_cross_inst AND p_eff_institute IS NOT NULL THEN
                              (LOWER(COALESCE(n.category, '')) = 'system_alert' AND (n.institute_id IS NULL OR n.institute_id = p_eff_institute))
                              OR n.user_id = p_user_id
                              OR (n.user_id IS NULL AND (n.institute_id IS NULL OR n.institute_id = p_eff_institute) AND LOWER(COALESCE(n.category, '')) IN ('system_alert', 'announcement'))
                          ELSE
                              LOWER(COALESCE(n.category, '')) = 'system_alert'
                              OR n.user_id = p_user_id
                              OR (n.user_id IS NULL AND LOWER(COALESCE(n.category, '')) IN ('system_alert', 'announcement'))
                      END
                  ELSE
                      CASE
                          WHEN p_eff_institute IS NOT NULL THEN
                              n.user_id = p_user_id
                              OR (n.user_id IS NULL AND (n.institute_id IS NULL OR n.institute_id = p_eff_institute) AND LOWER(COALESCE(n.category, '')) IN ('system_alert', 'announcement'))
                          ELSE
                              n.user_id = p_user_id
                              OR (n.user_id IS NULL AND LOWER(COALESCE(n.category, '')) IN ('system_alert', 'announcement'))
                      END
              END
          )
    ),
    filtered_rows AS (
        SELECT *
        FROM base_rows b
        WHERE (
            v_cat = '' OR v_cat = 'all categories'
            OR (v_cat = 'system' AND LOWER(COALESCE(b.category, '')) IN ('system', 'system_alert'))
            OR (v_cat = 'academic' AND (COALESCE(BTRIM(b.category), '') = '' OR LOWER(b.category) = 'academic'))
            OR (v_cat NOT IN ('system', 'academic') AND LOWER(COALESCE(b.category, '')) LIKE '%' || v_cat || '%')
        )
        AND (
            v_pri = '' OR v_pri IN ('all priorities', 'all alerts')
            OR (v_pri = 'unread' AND b.eff_is_read = FALSE)
            OR (v_pri = 'resolved' AND LOWER(b.eff_status) LIKE '%resolved%')
            OR (v_pri = 'info' AND LOWER(COALESCE(b.priority, 'normal')) IN ('info', 'normal', 'low', ''))
            OR (v_pri IN ('critical', 'high', 'warning') AND LOWER(COALESCE(b.priority, '')) LIKE '%' || v_pri || '%')
        )
        AND (
            v_stat = '' OR v_stat = 'all status'
            OR LOWER(b.eff_status) LIKE '%' || v_stat || '%'
        )
        AND (
            v_kw IS NULL
            OR LOWER(COALESCE(b.title, '')) LIKE v_kw
            OR LOWER(COALESCE(b.message, '')) LIKE v_kw
            OR LOWER(COALESCE(b.body, '')) LIKE v_kw
            OR LOWER(COALESCE(b.action_url, '')) LIKE v_kw
        )
    )
    SELECT
        (SELECT jsonb_build_object(
            'total_alerts', COUNT(*),
            'unread_alerts', COUNT(*) FILTER (WHERE eff_is_read = FALSE),
            'critical_alerts', COUNT(*) FILTER (WHERE LOWER(COALESCE(priority, '')) = 'critical'),
            'high_alerts', COUNT(*) FILTER (WHERE LOWER(COALESCE(priority, '')) = 'high'),
            'warning_alerts', COUNT(*) FILTER (WHERE LOWER(COALESCE(priority, '')) = 'warning'),
            'info_alerts', COUNT(*) FILTER (WHERE LOWER(COALESCE(priority, 'normal')) IN ('info', 'normal', 'low', '')),
            'resolved_alerts', COUNT(*) FILTER (WHERE LOWER(eff_status) = 'resolved'),
            'in_progress_alerts', COUNT(*) FILTER (WHERE LOWER(eff_status) IN ('in progress', 'in_progress')),
            'resolved_today_alerts', COUNT(*) FILTER (WHERE LOWER(eff_status) = 'resolved' AND COALESCE(updated_at, created_at)::date = CURRENT_DATE)
        ) FROM base_rows),
        (SELECT COUNT(*) FROM filtered_rows),
        COALESCE((
            SELECT jsonb_agg(sub.item)
            FROM (
                SELECT (to_jsonb(f) - 'eff_is_read' - 'eff_status') || jsonb_build_object('is_read', f.eff_is_read, 'status', f.eff_status) AS item
                FROM filtered_rows f
                ORDER BY
                    CASE WHEN v_sort_asc AND v_sort_by = 'title' THEN f.title END ASC,
                    CASE WHEN NOT v_sort_asc AND v_sort_by = 'title' THEN f.title END DESC,
                    CASE WHEN v_sort_asc AND v_sort_by = 'category' THEN COALESCE(f.category, 'Academic') END ASC,
                    CASE WHEN NOT v_sort_asc AND v_sort_by = 'category' THEN COALESCE(f.category, 'Academic') END DESC,
                    CASE WHEN v_sort_asc AND v_sort_by = 'action_url' THEN COALESCE(NULLIF(BTRIM(f.action_url), ''), '/') END ASC,
                    CASE WHEN NOT v_sort_asc AND v_sort_by = 'action_url' THEN COALESCE(NULLIF(BTRIM(f.action_url), ''), '/') END DESC,
                    CASE WHEN v_sort_asc AND v_sort_by = 'priority' THEN COALESCE(f.priority, 'normal') END ASC,
                    CASE WHEN NOT v_sort_asc AND v_sort_by = 'priority' THEN COALESCE(f.priority, 'normal') END DESC,
                    CASE WHEN v_sort_asc AND v_sort_by = 'status' THEN f.eff_status END ASC,
                    CASE WHEN NOT v_sort_asc AND v_sort_by = 'status' THEN f.eff_status END DESC,
                    CASE WHEN v_sort_asc THEN f.created_at END ASC,
                    CASE WHEN NOT v_sort_asc THEN f.created_at END DESC,
                    CASE WHEN v_sort_asc THEN f.id END ASC,
                    CASE WHEN NOT v_sort_asc THEN f.id END DESC
                LIMIT v_limit OFFSET v_offset
            ) sub
        ), '[]'::JSONB)
    INTO v_stats, v_total, v_alerts;

    SELECT jsonb_build_object(
        'email_notifications', COALESCE(email_notifications, TRUE),
        'sms_alerts', COALESCE(sms_alerts, FALSE),
        'push_notifications', COALESCE(push_notifications, TRUE),
        'system_alert_sounds', COALESCE(system_alert_sounds, FALSE)
    )
    INTO v_settings
    FROM public.profiles WHERE id = p_user_id LIMIT 1;

    IF v_settings IS NULL THEN
        SELECT jsonb_build_object(
            'email_notifications', COALESCE((preferences->>'email_notifications')::boolean, TRUE),
            'sms_alerts', COALESCE((preferences->>'sms_alerts')::boolean, FALSE),
            'push_notifications', COALESCE((preferences->>'push_notifications')::boolean, TRUE),
            'system_alert_sounds', COALESCE((preferences->>'system_alert_sounds')::boolean, FALSE)
        )
        INTO v_settings
        FROM public.platform_users WHERE id = p_user_id LIMIT 1;
    END IF;

    IF v_settings IS NULL THEN
        v_settings := jsonb_build_object(
            'email_notifications', TRUE,
            'sms_alerts', FALSE,
            'push_notifications', TRUE,
            'system_alert_sounds', FALSE
        );
    END IF;

    RETURN jsonb_build_object(
        'alerts', COALESCE(v_alerts, '[]'::JSONB),
        'total', COALESCE(v_total, 0),
        'stats', COALESCE(v_stats, '{}'::JSONB),
        'breakdown', jsonb_build_object(
            'critical', COALESCE((v_stats->>'critical_alerts')::int, 0),
            'high', COALESCE((v_stats->>'high_alerts')::int, 0),
            'warning', COALESCE((v_stats->>'warning_alerts')::int, 0),
            'info', COALESCE((v_stats->>'info_alerts')::int, 0)
        ),
        'settings', v_settings
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_alerts_create(p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_priority TEXT := LOWER(COALESCE(p_payload->>'priority', 'normal'));
    v_status TEXT := COALESCE(NULLIF(BTRIM(p_payload->>'status'), ''), 'New');
    v_row public.notifications%ROWTYPE;
BEGIN
    IF v_priority NOT IN ('critical', 'high', 'warning') THEN
        v_priority := 'normal';
    END IF;
    INSERT INTO public.notifications (
        title, message, body, type, category, institute_id, priority,
        status, is_read, action_url, created_by, created_at
    ) VALUES (
        p_payload->>'title',
        COALESCE(NULLIF(p_payload->>'description', ''), p_payload->>'title'),
        COALESCE(NULLIF(p_payload->>'description', ''), p_payload->>'title'),
        COALESCE(NULLIF(BTRIM(p_payload->>'type'), ''), 'system_alert'),
        'system_alert',
        NULLIF(p_payload->>'institute_id', '')::UUID,
        v_priority,
        v_status,
        (LOWER(v_status) = 'resolved'),
        NULLIF(BTRIM(p_payload->>'action_url'), ''),
        NULLIF(p_payload->>'created_by', '')::UUID,
        NOW()
    )
    RETURNING * INTO v_row;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_alerts_update(
    p_alert_id UUID,
    p_user_id UUID,
    p_is_admin BOOLEAN,
    p_is_cross_inst BOOLEAN,
    p_eff_institute UUID,
    p_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_target public.notifications%ROWTYPE;
    v_is_own BOOLEAN;
    v_is_broadcast BOOLEAN;
    v_has_content_edit BOOLEAN;
    v_eff_read BOOLEAN;
    v_status TEXT := NULLIF(p_payload->>'status', '');
    v_pri TEXT := CASE WHEN p_payload ? 'priority' AND p_payload->>'priority' IS NOT NULL THEN LOWER(p_payload->>'priority') ELSE NULL END;
BEGIN
    SELECT * INTO v_target FROM public.notifications WHERE id = p_alert_id LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Alert not found');
    END IF;

    v_is_own := (v_target.user_id = p_user_id);
    v_is_broadcast := (v_target.user_id IS NULL AND (v_target.institute_id IS NULL OR (p_eff_institute IS NOT NULL AND v_target.institute_id = p_eff_institute)));
    v_has_content_edit := ((p_payload ? 'title' AND p_payload->>'title' IS NOT NULL)
                        OR (p_payload ? 'description' AND p_payload->>'description' IS NOT NULL)
                        OR (p_payload ? 'priority' AND p_payload->>'priority' IS NOT NULL)
                        OR (p_payload ? 'action_url' AND p_payload->>'action_url' IS NOT NULL));

    IF v_target.user_id IS NULL AND (v_is_broadcast OR p_is_admin) AND NOT v_has_content_edit THEN
        v_eff_read := COALESCE((p_payload->>'is_read')::boolean, LOWER(COALESCE(v_status, '')) = 'resolved');
        INSERT INTO public.notification_read_receipts (notification_id, user_id, is_read, status, read_at, updated_at)
        VALUES (
            p_alert_id, p_user_id, v_eff_read,
            COALESCE(v_status, CASE WHEN v_eff_read THEN 'Resolved' ELSE 'New' END),
            CASE WHEN v_eff_read THEN NOW() ELSE NULL END, NOW()
        )
        ON CONFLICT (notification_id, user_id) DO UPDATE SET
            is_read = EXCLUDED.is_read,
            status = COALESCE(NULLIF(v_status, ''), public.notification_read_receipts.status),
            read_at = COALESCE(public.notification_read_receipts.read_at, EXCLUDED.read_at),
            updated_at = NOW();
        RETURN jsonb_build_object('success', TRUE, 'row', to_jsonb(v_target) || jsonb_build_object('is_read', v_eff_read) || CASE WHEN v_status IS NOT NULL THEN jsonb_build_object('status', v_status) ELSE '{}'::JSONB END);
    END IF;

    IF NOT p_is_admin THEN
        IF NOT v_is_own AND NOT v_is_broadcast THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'You can only update your own alerts and notifications');
        END IF;
        IF v_has_content_edit THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Only administrators can edit alert content or priority');
        END IF;
    ELSE
        IF NOT v_is_own AND NOT v_is_broadcast AND NOT p_is_cross_inst THEN
            IF p_eff_institute IS NOT NULL AND COALESCE(v_target.institute_id::text, '') <> p_eff_institute::text THEN
                RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Cross-institute alert modification is forbidden');
            END IF;
        END IF;
    END IF;

    UPDATE public.notifications SET
        updated_at = NOW(),
        updated_by = p_user_id,
        title = CASE WHEN p_is_admin AND p_payload ? 'title' AND p_payload->>'title' IS NOT NULL THEN p_payload->>'title' ELSE title END,
        message = CASE WHEN p_is_admin AND p_payload ? 'description' AND p_payload->>'description' IS NOT NULL THEN p_payload->>'description' ELSE message END,
        priority = CASE WHEN p_is_admin AND v_pri IS NOT NULL THEN CASE WHEN v_pri IN ('critical','high','warning') THEN v_pri ELSE 'normal' END ELSE priority END,
        action_url = CASE WHEN p_is_admin AND p_payload ? 'action_url' AND p_payload->>'action_url' IS NOT NULL THEN NULLIF(BTRIM(p_payload->>'action_url'), '') ELSE action_url END,
        status = COALESCE(v_status, status),
        is_read = CASE
            WHEN p_payload ? 'is_read' AND p_payload->>'is_read' IS NOT NULL THEN (p_payload->>'is_read')::boolean
            WHEN LOWER(COALESCE(v_status, '')) = 'resolved' THEN TRUE
            WHEN LOWER(COALESCE(v_status, '')) = 'new' THEN FALSE
            ELSE is_read
        END
    WHERE id = p_alert_id
    RETURNING * INTO v_target;

    RETURN jsonb_build_object('success', TRUE, 'row', to_jsonb(v_target));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_alerts_delete(
    p_alert_id UUID,
    p_user_id UUID,
    p_is_admin_del BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_user_id UUID;
BEGIN
    SELECT user_id INTO v_user_id FROM public.notifications WHERE id = p_alert_id LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 404, 'error', 'Alert not found');
    END IF;
    IF COALESCE(v_user_id::text, '') <> p_user_id::text AND NOT p_is_admin_del THEN
        RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'You can only dismiss/delete notifications addressed to you');
    END IF;
    DELETE FROM public.notifications WHERE id = p_alert_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_alerts_bulk_update(
    p_ids UUID[],
    p_action TEXT,
    p_user_id UUID,
    p_is_admin BOOLEAN,
    p_is_admin_del BOOLEAN,
    p_is_cross_inst BOOLEAN,
    p_eff_institute UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF p_ids IS NULL OR array_length(p_ids, 1) IS NULL THEN
        RETURN jsonb_build_object('success', TRUE);
    END IF;
    IF p_action = 'delete' THEN
        IF p_is_admin AND NOT p_is_admin_del THEN
            RETURN jsonb_build_object('success', FALSE, 'status_code', 403, 'error', 'Missing delete permission');
        END IF;
        DELETE FROM public.notifications n
        WHERE n.id = ANY(p_ids)
          AND (p_is_admin OR n.user_id = p_user_id)
          AND (NOT p_is_admin OR p_is_cross_inst OR p_eff_institute IS NULL OR n.institute_id = p_eff_institute);
        INSERT INTO public.notification_read_receipts (notification_id, user_id, is_read, is_dismissed, read_at)
        SELECT n.id, p_user_id, TRUE, TRUE, NOW()
        FROM public.notifications n
        WHERE n.id = ANY(p_ids) AND n.user_id IS NULL
        ON CONFLICT (notification_id, user_id) DO UPDATE SET is_dismissed = TRUE, is_read = TRUE, updated_at = NOW();
    ELSIF p_action = 'read' THEN
        UPDATE public.notifications n SET is_read = TRUE, read_at = COALESCE(n.read_at, NOW()), updated_at = NOW()
        WHERE n.id = ANY(p_ids)
          AND (p_is_admin OR n.user_id = p_user_id)
          AND (NOT p_is_admin OR p_is_cross_inst OR p_eff_institute IS NULL OR n.institute_id = p_eff_institute);
        INSERT INTO public.notification_read_receipts (notification_id, user_id, is_read, read_at)
        SELECT n.id, p_user_id, TRUE, NOW()
        FROM public.notifications n
        WHERE n.id = ANY(p_ids) AND n.user_id IS NULL
        ON CONFLICT (notification_id, user_id) DO UPDATE SET is_read = TRUE, read_at = COALESCE(public.notification_read_receipts.read_at, NOW()), updated_at = NOW();
    ELSIF p_action = 'unread' THEN
        UPDATE public.notifications n SET is_read = FALSE, updated_at = NOW()
        WHERE n.id = ANY(p_ids)
          AND (p_is_admin OR n.user_id = p_user_id)
          AND (NOT p_is_admin OR p_is_cross_inst OR p_eff_institute IS NULL OR n.institute_id = p_eff_institute);
        DELETE FROM public.notification_read_receipts WHERE notification_id = ANY(p_ids) AND user_id = p_user_id;
    ELSIF p_action = 'resolve' THEN
        UPDATE public.notifications n SET is_read = TRUE, read_at = COALESCE(n.read_at, NOW()), status = 'Resolved', updated_at = NOW()
        WHERE n.id = ANY(p_ids)
          AND (p_is_admin OR n.user_id = p_user_id)
          AND (NOT p_is_admin OR p_is_cross_inst OR p_eff_institute IS NULL OR n.institute_id = p_eff_institute);
        INSERT INTO public.notification_read_receipts (notification_id, user_id, is_read, status, read_at)
        SELECT n.id, p_user_id, TRUE, 'Resolved', NOW()
        FROM public.notifications n
        WHERE n.id = ANY(p_ids) AND n.user_id IS NULL
        ON CONFLICT (notification_id, user_id) DO UPDATE SET is_read = TRUE, status = 'Resolved', read_at = COALESCE(public.notification_read_receipts.read_at, NOW()), updated_at = NOW();
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'status_code', 400, 'error', 'Unsupported bulk action');
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_alerts_read_all(
    p_user_id UUID,
    p_eff_institute UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    UPDATE public.notifications SET is_read = TRUE, read_at = COALESCE(read_at, NOW()), updated_at = NOW()
    WHERE user_id = p_user_id AND COALESCE(is_read, FALSE) = FALSE;
    IF p_eff_institute IS NOT NULL THEN
        INSERT INTO public.notification_read_receipts (notification_id, user_id, is_read, read_at)
        SELECT n.id, p_user_id, TRUE, NOW()
        FROM public.notifications n
        WHERE n.user_id IS NULL AND (n.institute_id IS NULL OR n.institute_id = p_eff_institute)
        ON CONFLICT (notification_id, user_id) DO UPDATE SET is_read = TRUE, read_at = COALESCE(public.notification_read_receipts.read_at, NOW()), updated_at = NOW();
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_alerts_update_settings(
    p_user_id UUID,
    p_email BOOLEAN,
    p_sms BOOLEAN,
    p_push BOOLEAN,
    p_sounds BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    UPDATE public.profiles SET
        email_notifications = p_email,
        sms_alerts = p_sms,
        push_notifications = p_push,
        system_alert_sounds = p_sounds,
        updated_at = NOW()
    WHERE id = p_user_id;

    UPDATE public.platform_users SET
        preferences = COALESCE(preferences, '{}'::jsonb) || jsonb_build_object(
            'email_notifications', p_email,
            'sms_alerts', p_sms,
            'push_notifications', p_push,
            'system_alert_sounds', p_sounds
        ),
        updated_at = NOW()
    WHERE id = p_user_id;

    RETURN jsonb_build_object('success', TRUE);
END;
$$;

GRANT EXECUTE ON FUNCTION public.fn_public_onboarding_otp_send(TEXT, UUID, TEXT, INT) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_public_onboarding_otp_verify(TEXT, TEXT, UUID, TEXT) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_public_onboarding_consume_token(TEXT, TEXT) TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_list_coupons(UUID, BOOLEAN) TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_upsert_coupon(JSONB, UUID, UUID, BOOLEAN) TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_delete_coupon(UUID, UUID, BOOLEAN) TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_public_validate_coupon(TEXT, TEXT, NUMERIC, UUID, TEXT) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_consume_storage_quota(UUID, NUMERIC) TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_sync_partner_tenant_state(JSONB) TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_run_subscription_metering_and_dunning() TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_alerts_list_and_stats(UUID, BOOLEAN, BOOLEAN, UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, INT, INT, BOOLEAN) TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_alerts_create(JSONB) TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_alerts_update(UUID, UUID, BOOLEAN, BOOLEAN, UUID, JSONB) TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_alerts_delete(UUID, UUID, BOOLEAN) TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_alerts_bulk_update(UUID[], TEXT, UUID, BOOLEAN, BOOLEAN, BOOLEAN, UUID) TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_alerts_read_all(UUID, UUID) TO postgres, service_role;
GRANT EXECUTE ON FUNCTION public.fn_alerts_update_settings(UUID, BOOLEAN, BOOLEAN, BOOLEAN, BOOLEAN) TO postgres, service_role;

COMMIT;
