-- ============================================================================
-- Migration 661: SaaS Subscriptions, Feature Entitlements, Invoices & Onboarding
-- Description:
--   Extends schools cleanly without breaking existing columns, introduces
--   invite-based school admin onboarding, normalized school_subscriptions,
--   feature/quota entitlements, overrides, invoices, payments, and events.
-- ============================================================================

BEGIN;

-- 1. Non-destructive extensions to public.schools
ALTER TABLE public.schools
    ADD COLUMN IF NOT EXISTS school_code TEXT,
    ADD COLUMN IF NOT EXISTS school_email TEXT,
    ADD COLUMN IF NOT EXISTS custom_domain TEXT,
    ADD COLUMN IF NOT EXISTS branding JSONB NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS academic_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS suspended_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS suspended_reason TEXT,
    ADD COLUMN IF NOT EXISTS suspended_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS activated_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS retention_hold_until TIMESTAMPTZ;

-- Backfill unique school_code where missing
UPDATE public.schools
SET school_code = 'SCH-' || UPPER(SUBSTRING(REPLACE(id::text, '-', '') FROM 1 FOR 6))
WHERE school_code IS NULL OR TRIM(school_code) = '';

CREATE UNIQUE INDEX IF NOT EXISTS uq_schools_school_code
    ON public.schools (UPPER(TRIM(school_code)))
    WHERE school_code IS NOT NULL AND deleted_at IS NULL;

-- 2. School Admin Secure Invitation & Activation Tokens (No manual password creation)
CREATE TABLE IF NOT EXISTS public.school_admin_invitations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    email TEXT NOT NULL,
    full_name TEXT NOT NULL,
    phone TEXT,
    role_name TEXT NOT NULL DEFAULT 'admin',
    invitation_token_hash TEXT NOT NULL UNIQUE,
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'accepted', 'expired', 'revoked')),
    expires_at TIMESTAMPTZ NOT NULL,
    accepted_at TIMESTAMPTZ,
    activated_user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
    invited_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_school_admin_invitations_school
    ON public.school_admin_invitations(school_id, status);

-- 3. Extend subscription_plans with structured quota & trial columns
ALTER TABLE public.subscription_plans
    ADD COLUMN IF NOT EXISTS description TEXT,
    ADD COLUMN IF NOT EXISTS trial_days INT NOT NULL DEFAULT 14,
    ADD COLUMN IF NOT EXISTS grace_period_days INT NOT NULL DEFAULT 7,
    ADD COLUMN IF NOT EXISTS max_students INT NOT NULL DEFAULT 500,
    ADD COLUMN IF NOT EXISTS max_teachers INT NOT NULL DEFAULT 50,
    ADD COLUMN IF NOT EXISTS max_users INT NOT NULL DEFAULT 600,
    ADD COLUMN IF NOT EXISTS max_storage_mb INT NOT NULL DEFAULT 5120,
    ADD COLUMN IF NOT EXISTS is_active BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS sort_order INT NOT NULL DEFAULT 10;

UPDATE public.subscription_plans SET max_students = 500, max_teachers = 50, max_users = 650, max_storage_mb = 5120, sort_order = 1 WHERE LOWER(code) = 'basic';
UPDATE public.subscription_plans SET max_students = 2500, max_teachers = 250, max_users = 3000, max_storage_mb = 25600, sort_order = 2 WHERE LOWER(code) = 'premium';
UPDATE public.subscription_plans SET max_students = 50000, max_teachers = 5000, max_users = 60000, max_storage_mb = 512000, sort_order = 3 WHERE LOWER(code) = 'enterprise';

-- 4. Subscription Features Catalog & Plan Mapping
CREATE TABLE IF NOT EXISTS public.subscription_features (
    feature_key TEXT PRIMARY KEY,
    feature_name TEXT NOT NULL,
    category TEXT NOT NULL DEFAULT 'module',
    value_type TEXT NOT NULL DEFAULT 'boolean' CHECK (value_type IN ('boolean', 'limit')),
    module_id TEXT,
    description TEXT,
    default_limit INT,
    display_order INT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.subscription_features (feature_key, feature_name, category, value_type, module_id, description, default_limit, display_order)
VALUES
    ('limit.max_students', 'Maximum Students', 'quota', 'limit', NULL, 'Maximum active student profiles allowed for the school.', 500, 10),
    ('limit.max_teachers', 'Maximum Teachers', 'quota', 'limit', NULL, 'Maximum active teacher profiles allowed for the school.', 50, 20),
    ('limit.max_users', 'Maximum Total Users', 'quota', 'limit', NULL, 'Maximum total active user accounts allowed for the school.', 600, 30),
    ('limit.max_storage_mb', 'Storage Quota (MB)', 'quota', 'limit', NULL, 'Maximum file & document storage quota in megabytes.', 5120, 40),
    ('feature.ai_chat', 'Shami AI Assistant & RAG', 'ai', 'boolean', 'ai_chat', 'Access to Shami AI tutor, assistant, and RAG knowledge base.', NULL, 50),
    ('feature.live_classes', 'Live Classes (WebRTC & Recording)', 'academics', 'boolean', 'live_classes', 'LiveKit WebRTC live classrooms and cloud recording.', NULL, 60),
    ('feature.lms', 'Enterprise LMS & Courses', 'academics', 'boolean', 'lms', 'LMS courses, modules, certificates, and SCORM/content studio.', NULL, 70),
    ('feature.fleet_gps', 'Fleet & Live GPS Tracking', 'operations', 'boolean', 'bus_tracking', 'Bus fleet, route optimization, and live GPS tracking.', NULL, 80),
    ('feature.hostel', 'Hostel & Outing Management', 'operations', 'boolean', 'hostel_mgmt', 'Hostel rooms, mess billing, and gate passes.', NULL, 90),
    ('feature.hr_payroll', 'HR Suite & Payroll', 'operations', 'boolean', 'hr_suite', 'Recruitment, onboarding, training, policies, and payroll.', NULL, 100),
    ('feature.iot_campus', 'IoT Smart Campus & Camera Attendance', 'advanced', 'boolean', 'campus', 'ESP32 MQTT automation and AI camera attendance.', NULL, 110),
    ('feature.payment_bridge', 'Automated UPI Payment Bridge', 'finance', 'boolean', 'payment_management', 'Android UPI notification reconciliation and bank statement sync.', NULL, 120),
    ('feature.sms_gateway', 'Multi-SIM SMS Gateway', 'communication', 'boolean', 'notices', 'Automated SMS dispatch via enterprise SIM terminal.', NULL, 130),
    ('feature.custom_reports', 'Report Studio & Custom Templates', 'academics', 'boolean', 'results_assessment', 'Visual report card designer and bulk PDF generation.', NULL, 140)
ON CONFLICT (feature_key) DO UPDATE SET
    feature_name = EXCLUDED.feature_name,
    category = EXCLUDED.category,
    value_type = EXCLUDED.value_type,
    module_id = EXCLUDED.module_id,
    description = EXCLUDED.description,
    default_limit = EXCLUDED.default_limit,
    display_order = EXCLUDED.display_order;

CREATE TABLE IF NOT EXISTS public.subscription_plan_features (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    plan_id UUID NOT NULL REFERENCES public.subscription_plans(id) ON DELETE CASCADE,
    feature_key TEXT NOT NULL REFERENCES public.subscription_features(feature_key) ON DELETE CASCADE,
    is_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    limit_value INT,
    UNIQUE (plan_id, feature_key)
);

-- Seed plan-feature mappings for ERP plans
INSERT INTO public.subscription_plan_features (plan_id, feature_key, is_enabled, limit_value)
SELECT sp.id, sf.feature_key,
    CASE
        WHEN LOWER(sp.code) = 'basic' AND sf.feature_key IN ('feature.ai_chat', 'feature.iot_campus', 'feature.custom_reports', 'feature.payment_bridge') THEN FALSE
        ELSE TRUE
    END,
    CASE sf.feature_key
        WHEN 'limit.max_students' THEN sp.max_students
        WHEN 'limit.max_teachers' THEN sp.max_teachers
        WHEN 'limit.max_users' THEN sp.max_users
        WHEN 'limit.max_storage_mb' THEN sp.max_storage_mb
        ELSE NULL
    END
FROM public.subscription_plans sp
CROSS JOIN public.subscription_features sf
WHERE COALESCE(sp.plan_type, 'erp') = 'erp'
ON CONFLICT (plan_id, feature_key) DO NOTHING;

-- 5. School Subscriptions (Normalized Lifecycle)
CREATE TABLE IF NOT EXISTS public.school_subscriptions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL UNIQUE REFERENCES public.schools(id) ON DELETE CASCADE,
    plan_id UUID REFERENCES public.subscription_plans(id) ON DELETE RESTRICT,
    plan_code TEXT NOT NULL DEFAULT 'premium',
    billing_cycle TEXT NOT NULL DEFAULT 'yearly' CHECK (billing_cycle IN ('trial', 'monthly', 'yearly', 'custom')),
    status TEXT NOT NULL DEFAULT 'active' CHECK (
        status IN ('trial', 'active', 'grace_period', 'expired', 'suspended', 'cancelled')
    ),
    trial_starts_at TIMESTAMPTZ,
    trial_ends_at TIMESTAMPTZ,
    current_period_start TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    current_period_end TIMESTAMPTZ NOT NULL DEFAULT (NOW() + INTERVAL '365 days'),
    grace_period_days INT NOT NULL DEFAULT 7,
    grace_period_ends_at TIMESTAMPTZ,
    auto_renew BOOLEAN NOT NULL DEFAULT TRUE,
    unit_price NUMERIC(12,2) NOT NULL DEFAULT 0.00,
    currency TEXT NOT NULL DEFAULT 'INR',
    cancelled_at TIMESTAMPTZ,
    cancel_reason TEXT,
    created_by UUID,
    updated_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_school_subscriptions_status_end
    ON public.school_subscriptions(status, current_period_end);

-- 6. School Feature Overrides
CREATE TABLE IF NOT EXISTS public.school_feature_overrides (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    feature_key TEXT NOT NULL REFERENCES public.subscription_features(feature_key) ON DELETE CASCADE,
    is_enabled BOOLEAN,
    limit_override INT,
    reason TEXT,
    expires_at TIMESTAMPTZ,
    updated_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (school_id, feature_key)
);

-- 7. Subscription Invoices
CREATE TABLE IF NOT EXISTS public.subscription_invoices (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    invoice_number TEXT NOT NULL UNIQUE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    subscription_id UUID REFERENCES public.school_subscriptions(id) ON DELETE SET NULL,
    plan_id UUID REFERENCES public.subscription_plans(id) ON DELETE SET NULL,
    billing_cycle TEXT NOT NULL DEFAULT 'monthly',
    subtotal NUMERIC(12,2) NOT NULL DEFAULT 0.00,
    tax_amount NUMERIC(12,2) NOT NULL DEFAULT 0.00,
    discount_amount NUMERIC(12,2) NOT NULL DEFAULT 0.00,
    total_amount NUMERIC(12,2) NOT NULL DEFAULT 0.00,
    currency TEXT NOT NULL DEFAULT 'INR',
    status TEXT NOT NULL DEFAULT 'issued' CHECK (status IN ('draft', 'issued', 'paid', 'failed', 'void', 'refunded', 'overdue')),
    due_date TIMESTAMPTZ NOT NULL DEFAULT (NOW() + INTERVAL '14 days'),
    paid_at TIMESTAMPTZ,
    billing_period_start TIMESTAMPTZ,
    billing_period_end TIMESTAMPTZ,
    line_items JSONB NOT NULL DEFAULT '[]'::jsonb,
    notes TEXT,
    created_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_subscription_invoices_school
    ON public.subscription_invoices(school_id, status, created_at DESC);

-- 8. Subscription Payments (Idempotent & Webhook-Verified)
CREATE TABLE IF NOT EXISTS public.subscription_payments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    invoice_id UUID REFERENCES public.subscription_invoices(id) ON DELETE SET NULL,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    gateway TEXT NOT NULL DEFAULT 'razorpay' CHECK (gateway IN ('razorpay', 'upi', 'bank_transfer', 'manual')),
    gateway_order_id TEXT,
    gateway_payment_id TEXT,
    idempotency_key TEXT NOT NULL UNIQUE,
    amount NUMERIC(12,2) NOT NULL,
    currency TEXT NOT NULL DEFAULT 'INR',
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'captured', 'failed', 'refunded')),
    webhook_verified BOOLEAN NOT NULL DEFAULT FALSE,
    failure_reason TEXT,
    raw_event JSONB NOT NULL DEFAULT '{}'::jsonb,
    recorded_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_subscription_payments_school
    ON public.subscription_payments(school_id, status, created_at DESC);

-- 9. Subscription Lifecycle Events
CREATE TABLE IF NOT EXISTS public.subscription_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    subscription_id UUID REFERENCES public.school_subscriptions(id) ON DELETE SET NULL,
    event_type TEXT NOT NULL,
    previous_plan TEXT,
    new_plan TEXT,
    previous_status TEXT,
    new_status TEXT,
    actor_id UUID,
    reason TEXT,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_subscription_events_school
    ON public.subscription_events(school_id, created_at DESC);

-- 10. Backfill school_subscriptions for existing schools without losing any data
INSERT INTO public.school_subscriptions (
    school_id, plan_id, plan_code, billing_cycle, status,
    current_period_start, current_period_end, unit_price
)
SELECT
    s.id,
    sp.id,
    COALESCE(NULLIF(LOWER(s.subscription_tier), ''), 'premium'),
    'yearly',
    CASE
        WHEN LOWER(COALESCE(s.subscription_status, 'active')) IN ('trial', 'active', 'grace_period', 'expired', 'suspended', 'cancelled')
            THEN LOWER(COALESCE(s.subscription_status, 'active'))
        WHEN LOWER(COALESCE(s.subscription_status, '')) = 'pending' THEN 'trial'
        ELSE 'active'
    END,
    COALESCE(s.subscription_start_date, s.created_at, NOW()),
    COALESCE(s.subscription_end_date, NOW() + INTERVAL '365 days'),
    COALESCE(sp.price_per_year, s.pricing_rate, 0.00)
FROM public.schools s
LEFT JOIN public.subscription_plans sp ON LOWER(sp.code) = LOWER(COALESCE(s.subscription_tier, 'premium'))
WHERE NOT EXISTS (
    SELECT 1 FROM public.school_subscriptions ss WHERE ss.school_id = s.id
);

COMMIT;
