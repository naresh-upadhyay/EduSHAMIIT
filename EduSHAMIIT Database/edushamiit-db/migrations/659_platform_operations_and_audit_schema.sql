-- ============================================================================
-- Migration 659: Platform Operations, Immutable Audit Logs, Settings & Tickets
-- Description:
--   Creates append-only platform_audit_logs, versioned platform_settings,
--   platform_notifications & delivery tracking, platform_system_health,
--   and extends it_support_tickets with internal notes & SLA escalation.
-- ============================================================================

BEGIN;

-- 1. Immutable Platform Audit Logs
CREATE TABLE IF NOT EXISTS public.platform_audit_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_id UUID,
    actor_type TEXT NOT NULL DEFAULT 'platform_user' CHECK (actor_type IN ('platform_user', 'school_user', 'system', 'webhook')),
    actor_email TEXT,
    actor_name TEXT,
    target_school_id UUID REFERENCES public.schools(id) ON DELETE SET NULL,
    target_user_id UUID,
    action TEXT NOT NULL,
    resource TEXT NOT NULL,
    resource_id TEXT,
    support_session_id UUID,
    reason TEXT,
    correlation_id TEXT,
    ip_address TEXT,
    user_agent TEXT,
    status TEXT NOT NULL DEFAULT 'success' CHECK (status IN ('success', 'failed', 'denied')),
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_platform_audit_created
    ON public.platform_audit_logs(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_platform_audit_school
    ON public.platform_audit_logs(target_school_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_platform_audit_actor
    ON public.platform_audit_logs(actor_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_platform_audit_session
    ON public.platform_audit_logs(support_session_id) WHERE support_session_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.fn_block_platform_audit_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'platform_audit_logs is append-only and cannot be modified or deleted.';
END;
$$;

DROP TRIGGER IF EXISTS trg_immutable_platform_audit_logs ON public.platform_audit_logs;
CREATE TRIGGER trg_immutable_platform_audit_logs
    BEFORE UPDATE OR DELETE ON public.platform_audit_logs
    FOR EACH ROW
    EXECUTE FUNCTION public.fn_block_platform_audit_mutation();

-- 2. Platform Global Settings + Version History
CREATE TABLE IF NOT EXISTS public.platform_settings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    setting_key TEXT NOT NULL UNIQUE,
    category TEXT NOT NULL DEFAULT 'general',
    value_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    secret_masked_fields TEXT[] NOT NULL DEFAULT ARRAY[]::text[],
    version INT NOT NULL DEFAULT 1,
    description TEXT,
    updated_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_setting_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    setting_id UUID NOT NULL REFERENCES public.platform_settings(id) ON DELETE CASCADE,
    setting_key TEXT NOT NULL,
    version INT NOT NULL,
    value_json JSONB NOT NULL,
    change_note TEXT,
    changed_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_platform_setting_versions_key
    ON public.platform_setting_versions(setting_key, version DESC);

-- Seed default platform settings
INSERT INTO public.platform_settings (setting_key, category, value_json, secret_masked_fields, description)
VALUES
    ('branding', 'branding', '{"platform_name": "EduSHAMIIT Cloud", "tagline": "Enterprise Multi-Tenant School ERP SaaS", "support_email": "support@edushamiit.com", "primary_color": "#6366F1", "accent_color": "#06B6D4"}'::jsonb, ARRAY[]::text[], 'Platform branding & white-label identity'),
    ('email_provider', 'providers', '{"provider": "SMTP", "host": "smtp.gmail.com", "port": 587, "encryption": "TLS", "sender_name": "EduSHAMIIT Platform", "sender_email": "noreply@edushamiit.com", "has_api_secret": false}'::jsonb, ARRAY['smtp_password', 'api_key'], 'Global email provider settings (secrets stored in Vault)'),
    ('sms_provider', 'providers', '{"provider": "SHAMIIT_SMS_GATEWAY", "sender_id": "EDUSHM", "enabled": true, "has_api_secret": false}'::jsonb, ARRAY['api_key', 'auth_token'], 'Global SMS provider settings'),
    ('payment_gateway', 'billing', '{"provider": "RAZORPAY", "mode": "test", "currency": "INR", "upi_enabled": true, "tax_percent": 18.0, "has_webhook_secret": false, "has_api_secret": false}'::jsonb, ARRAY['key_secret', 'webhook_secret'], 'SaaS billing payment gateway settings'),
    ('security_defaults', 'security', '{"enforce_platform_mfa": false, "support_session_max_minutes": 120, "support_session_default_minutes": 30, "require_approval_for_sensitive": true, "max_failed_logins": 5, "lockout_minutes": 15, "rate_limit_rpm": 120}'::jsonb, ARRAY[]::text[], 'Platform-wide security & support session guardrails'),
    ('maintenance_mode', 'operations', '{"enabled": false, "message": "Scheduled platform maintenance is underway.", "allow_platform_owners": true}'::jsonb, ARRAY[]::text[], 'Global maintenance mode banner & gate'),
    ('academic_defaults', 'defaults', '{"default_academic_year": "2026-2027", "default_timezone": "Asia/Kolkata", "default_date_format": "DD/MM/YYYY", "default_trial_days": 14, "default_grace_days": 7}'::jsonb, ARRAY[]::text[], 'Default settings applied to newly registered schools'),
    ('api_settings', 'api', '{"api_version": "v1", "cors_strict": false, "webhook_retry_attempts": 3, "audit_retention_days": 365}'::jsonb, ARRAY[]::text[], 'Global API & integration policies')
ON CONFLICT (setting_key) DO NOTHING;

-- 3. Platform Notifications, Templates & Delivery Tracking
CREATE TABLE IF NOT EXISTS public.platform_notification_templates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    category TEXT NOT NULL DEFAULT 'announcement',
    channels TEXT[] NOT NULL DEFAULT ARRAY['in_app', 'email']::text[],
    subject_template TEXT NOT NULL,
    body_template TEXT NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.platform_notification_templates (code, name, category, channels, subject_template, body_template)
VALUES
    ('MAINTENANCE_NOTICE', 'Scheduled Maintenance Alert', 'maintenance', ARRAY['in_app', 'email'], 'Scheduled Maintenance: {{date}}', 'EduSHAMIIT Cloud will undergo maintenance on {{date}} from {{start_time}} to {{end_time}}.'),
    ('SUBSCRIPTION_EXPIRY', 'Subscription Renewal Reminder', 'subscription', ARRAY['in_app', 'email', 'sms'], 'Subscription Renewal Due for {{school_name}}', 'Your {{plan_name}} subscription expires on {{expiry_date}}. Please renew to avoid service interruption.'),
    ('SECURITY_ALERT', 'Platform Security Alert', 'security', ARRAY['in_app', 'email'], 'Security Notice: {{title}}', '{{message}}'),
    ('SCHOOL_INVITATION', 'School Admin Activation Invitation', 'onboarding', ARRAY['email'], 'Activate your School Admin account for {{school_name}}', 'You have been invited as primary administrator for {{school_name}}. Activation link expires on {{expires_at}}.')
ON CONFLICT (code) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.platform_notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title TEXT NOT NULL,
    message TEXT NOT NULL,
    category TEXT NOT NULL DEFAULT 'announcement' CHECK (category IN ('announcement', 'maintenance', 'subscription', 'security', 'onboarding')),
    severity TEXT NOT NULL DEFAULT 'info' CHECK (severity IN ('info', 'warning', 'critical', 'success')),
    target_scope TEXT NOT NULL DEFAULT 'all_schools' CHECK (target_scope IN ('all_schools', 'selected_schools', 'platform_staff')),
    target_school_ids UUID[] NOT NULL DEFAULT ARRAY[]::uuid[],
    channels TEXT[] NOT NULL DEFAULT ARRAY['in_app']::text[],
    template_code TEXT,
    status TEXT NOT NULL DEFAULT 'sent' CHECK (status IN ('draft', 'scheduled', 'sent', 'failed')),
    scheduled_at TIMESTAMPTZ,
    sent_at TIMESTAMPTZ,
    created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_notification_deliveries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    notification_id UUID NOT NULL REFERENCES public.platform_notifications(id) ON DELETE CASCADE,
    school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    recipient_email TEXT,
    recipient_phone TEXT,
    channel TEXT NOT NULL CHECK (channel IN ('in_app', 'email', 'sms')),
    delivery_status TEXT NOT NULL DEFAULT 'delivered' CHECK (delivery_status IN ('queued', 'sent', 'delivered', 'failed', 'read')),
    error_message TEXT,
    delivered_at TIMESTAMPTZ DEFAULT NOW(),
    read_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_platform_notif_deliveries_notif
    ON public.platform_notification_deliveries(notification_id, delivery_status);

-- 4. Platform System Health Snapshots
CREATE TABLE IF NOT EXISTS public.platform_system_health (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    service_name TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'healthy' CHECK (status IN ('healthy', 'degraded', 'down')),
    latency_ms NUMERIC(10,2) DEFAULT 0,
    error_rate_pct NUMERIC(5,2) DEFAULT 0,
    details JSONB NOT NULL DEFAULT '{}'::jsonb,
    checked_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_platform_health_checked
    ON public.platform_system_health(service_name, checked_at DESC);

-- 5. Extend Support Tickets for Platform Escalation, SLA & Strict Internal Notes
ALTER TABLE public.it_support_tickets
    ADD COLUMN IF NOT EXISTS sla_due_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS escalated_to_platform_user_id UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS escalation_level INT NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS resolution_summary TEXT,
    ADD COLUMN IF NOT EXISTS resolved_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS first_response_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS source_portal TEXT NOT NULL DEFAULT 'school';

CREATE TABLE IF NOT EXISTS public.platform_ticket_internal_notes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    ticket_id UUID NOT NULL REFERENCES public.it_support_tickets(id) ON DELETE CASCADE,
    author_platform_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    note TEXT NOT NULL,
    is_escalation_note BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_platform_ticket_notes_ticket
    ON public.platform_ticket_internal_notes(ticket_id, created_at ASC);

COMMIT;
