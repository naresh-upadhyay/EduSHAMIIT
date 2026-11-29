-- ============================================================================
-- Migration 620: Enterprise Message Queue & Communication Delivery Management
-- Multi-tenant persistent outbound message queue, per-message-type rules,
-- channel/sender configurations, recurring schedules, rate-limit windows,
-- delivery attempts, timeline events, templates, and dynamic lookup seeding.
-- ============================================================================

-- 1. Sequences for Human-Readable Reference Codes
CREATE SEQUENCE IF NOT EXISTS public.seq_comm_queue_code START 1001;
CREATE SEQUENCE IF NOT EXISTS public.seq_comm_schedule_code START 101;
CREATE SEQUENCE IF NOT EXISTS public.seq_comm_batch_code START 101;

-- ============================================================================
-- 2. Channel & Sender Configuration Table
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.communication_channel_configs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    channel VARCHAR(30) NOT NULL, -- EMAIL, SMS, WHATSAPP, IN_APP, PUSH, OTHER
    provider_code VARCHAR(60) NOT NULL DEFAULT 'DEFAULT',
    provider_name VARCHAR(120) NOT NULL DEFAULT 'Default Provider',
    is_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    is_configured BOOLEAN NOT NULL DEFAULT FALSE,
    connection_status VARCHAR(40) NOT NULL DEFAULT 'NOT_CONFIGURED', -- CONNECTED, DISCONNECTED, ERROR, NOT_CONFIGURED
    -- Email / SMTP Sender Settings
    sender_email VARCHAR(255),
    sender_name VARCHAR(150),
    reply_to_email VARCHAR(255),
    smtp_host VARCHAR(255),
    smtp_port INTEGER DEFAULT 587,
    smtp_encryption VARCHAR(30) DEFAULT 'STARTTLS', -- STARTTLS, SSL_TLS, NONE
    smtp_user VARCHAR(255),
    smtp_password_enc TEXT, -- Stored confidentially, never returned raw to frontend
    -- SMS / SHAMIIT SMS Gateway Sender Settings
    sms_sender_number VARCHAR(40),
    sms_gateway_device_id VARCHAR(120),
    sms_gateway_subscription_id INTEGER,
    -- WhatsApp / Push Sender Settings
    whatsapp_sender_number VARCHAR(40),
    whatsapp_api_endpoint VARCHAR(255),
    -- Throttling & Budget Defaults
    rate_limit_count INTEGER NOT NULL DEFAULT 60,
    rate_limit_interval VARCHAR(20) NOT NULL DEFAULT 'MINUTE', -- SECOND, MINUTE, HOUR, DAY, WEEK, MONTH
    daily_quota INTEGER NOT NULL DEFAULT 5000,
    monthly_quota INTEGER NOT NULL DEFAULT 100000,
    daily_budget NUMERIC(12,4) NOT NULL DEFAULT 500.0000,
    monthly_budget NUMERIC(12,4) NOT NULL DEFAULT 10000.0000,
    cost_per_unit NUMERIC(10,4) NOT NULL DEFAULT 0.0000,
    currency_code VARCHAR(10) NOT NULL DEFAULT 'INR',
    last_tested_at TIMESTAMPTZ,
    last_test_status VARCHAR(30),
    last_test_message TEXT,
    extra_config JSONB NOT NULL DEFAULT '{}'::JSONB,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_comm_channel_cfg_global
    ON public.communication_channel_configs (channel)
    WHERE school_id IS NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_comm_channel_cfg_school
    ON public.communication_channel_configs (school_id, channel)
    WHERE school_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_comm_channel_cfg_school
    ON public.communication_channel_configs (school_id, channel, is_enabled);

-- ============================================================================
-- 3. Per-Message-Type & Per-Channel Delivery Rules (Cost Control Engine)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.communication_delivery_rules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    message_type VARCHAR(60) NOT NULL DEFAULT 'DEFAULT', -- DEFAULT, FEE_NOTIFICATION, SALARY_NOTIFICATION, NOTICE_CIRCULAR, OTP_SECURITY, ATTENDANCE_ALERT, EXAM_RESULT, GENERAL_BROADCAST
    channel VARCHAR(30) NOT NULL DEFAULT 'ALL',          -- ALL, EMAIL, SMS, WHATSAPP, IN_APP, PUSH, OTHER
    delivery_mode VARCHAR(30) NOT NULL DEFAULT 'INSTANT', -- INSTANT, SCHEDULED, RECURRING
    scheduled_time VARCHAR(20), -- e.g. '09:00'
    frequency VARCHAR(30) NOT NULL DEFAULT 'ONE_TIME',   -- ONE_TIME, PER_SECOND, PER_MINUTE, HOURLY, DAILY, WEEKLY, MONTHLY, CUSTOM
    send_rate INTEGER NOT NULL DEFAULT 100,
    rate_interval VARCHAR(20) NOT NULL DEFAULT 'MINUTE', -- SECOND, MINUTE, HOUR, DAY, WEEK, MONTH
    max_concurrent_workers INTEGER NOT NULL DEFAULT 2,
    daily_quota INTEGER NOT NULL DEFAULT 5000,
    monthly_quota INTEGER NOT NULL DEFAULT 100000,
    daily_budget NUMERIC(12,4) NOT NULL DEFAULT 1000.0000,
    monthly_budget NUMERIC(12,4) NOT NULL DEFAULT 25000.0000,
    budget_policy VARCHAR(30) NOT NULL DEFAULT 'PAUSE', -- PAUSE, THROTTLE, WARN_ONLY
    institution_timezone VARCHAR(80) NOT NULL DEFAULT 'Asia/Kolkata',
    enable_queue_processing BOOLEAN NOT NULL DEFAULT TRUE,
    enable_priority_queue BOOLEAN NOT NULL DEFAULT TRUE,
    enable_quiet_hours BOOLEAN NOT NULL DEFAULT FALSE,
    quiet_hours_start VARCHAR(10) DEFAULT '21:00',
    quiet_hours_end VARCHAR(10) DEFAULT '07:00',
    enable_auto_retry BOOLEAN NOT NULL DEFAULT TRUE,
    max_retries INTEGER NOT NULL DEFAULT 3,
    retry_delay_seconds INTEGER NOT NULL DEFAULT 60,
    default_priority VARCHAR(20) NOT NULL DEFAULT 'NORMAL',
    sender_override VARCHAR(255),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    metadata JSONB NOT NULL DEFAULT '{}'::JSONB,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_comm_delivery_rule UNIQUE (school_id, message_type, channel)
);

CREATE INDEX IF NOT EXISTS idx_comm_delivery_rules_lookup
    ON public.communication_delivery_rules (school_id, message_type, channel, is_active);

-- ============================================================================
-- 4. Reusable Multi-Channel Message Templates
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.communication_templates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    template_code VARCHAR(80) NOT NULL,
    template_name VARCHAR(160) NOT NULL,
    message_type VARCHAR(60) NOT NULL DEFAULT 'GENERAL_BROADCAST',
    channel VARCHAR(30) NOT NULL DEFAULT 'ALL',
    language VARCHAR(30) NOT NULL DEFAULT 'English',
    subject VARCHAR(300),
    body TEXT NOT NULL,
    html_body TEXT,
    available_variables JSONB NOT NULL DEFAULT '[]'::JSONB,
    provider_template_id VARCHAR(120),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_comm_template_code UNIQUE (school_id, template_code, channel)
);

-- ============================================================================
-- 5. Queue Batches & Recurring Schedules
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.communication_queue_batches (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    batch_code VARCHAR(40) NOT NULL,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    message_type VARCHAR(60) NOT NULL DEFAULT 'GENERAL_BROADCAST',
    channel VARCHAR(30) NOT NULL,
    title VARCHAR(300) NOT NULL,
    audience_type VARCHAR(40),
    audience_summary TEXT,
    total_recipients INTEGER NOT NULL DEFAULT 0,
    queued_count INTEGER NOT NULL DEFAULT 0,
    suppressed_count INTEGER NOT NULL DEFAULT 0,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_comm_batch_code UNIQUE (school_id, batch_code)
);

CREATE TABLE IF NOT EXISTS public.communication_schedules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    schedule_code VARCHAR(40) NOT NULL,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    message_type VARCHAR(60) NOT NULL DEFAULT 'GENERAL_BROADCAST',
    channel VARCHAR(30) NOT NULL,
    title VARCHAR(300) NOT NULL,
    email_subject VARCHAR(300),
    message_body TEXT NOT NULL,
    html_body TEXT,
    template_id UUID REFERENCES public.communication_templates(id) ON DELETE SET NULL,
    audience_filter JSONB NOT NULL DEFAULT '{}'::JSONB,
    dynamic_variables JSONB NOT NULL DEFAULT '{}'::JSONB,
    frequency VARCHAR(30) NOT NULL DEFAULT 'WEEKLY', -- HOURLY, DAILY, WEEKLY, MONTHLY, CUSTOM
    interval_value INTEGER NOT NULL DEFAULT 1,
    weekdays JSONB NOT NULL DEFAULT '[]'::JSONB,
    day_of_month INTEGER,
    timezone VARCHAR(80) NOT NULL DEFAULT 'Asia/Kolkata',
    start_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    end_at TIMESTAMPTZ,
    max_occurrences INTEGER,
    occurrences_created INTEGER NOT NULL DEFAULT 0,
    next_run_at TIMESTAMPTZ,
    last_run_at TIMESTAMPTZ,
    status VARCHAR(30) NOT NULL DEFAULT 'ACTIVE', -- ACTIVE, PAUSED, COMPLETED, CANCELLED
    send_rate INTEGER NOT NULL DEFAULT 100,
    rate_interval VARCHAR(20) NOT NULL DEFAULT 'MINUTE',
    priority VARCHAR(20) NOT NULL DEFAULT 'NORMAL',
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_comm_schedule_code UNIQUE (school_id, schedule_code)
);

CREATE INDEX IF NOT EXISTS idx_comm_schedules_due
    ON public.communication_schedules (status, next_run_at)
    WHERE status = 'ACTIVE';

-- ============================================================================
-- 6. Core Persistent Outbound Message Queue Table
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.communication_message_queue (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    queue_code VARCHAR(32) NOT NULL UNIQUE DEFAULT ('MQ-' || LPAD(nextval('public.seq_comm_queue_code')::TEXT, 6, '0')),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    batch_id UUID REFERENCES public.communication_queue_batches(id) ON DELETE SET NULL,
    schedule_id UUID REFERENCES public.communication_schedules(id) ON DELETE SET NULL,
    source_module VARCHAR(60) NOT NULL DEFAULT 'ANNOUNCEMENTS', -- ANNOUNCEMENTS, STUDENT_FEES, STAFF_SALARY, SYSTEM_CONFIG
    source_entity_id UUID,
    message_type VARCHAR(60) NOT NULL DEFAULT 'DEFAULT',
    channel VARCHAR(30) NOT NULL, -- EMAIL, SMS, WHATSAPP, IN_APP, PUSH, OTHER
    sender_identity VARCHAR(255),
    recipient_user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    recipient_name VARCHAR(200) NOT NULL,
    recipient_type VARCHAR(40) NOT NULL DEFAULT 'USER', -- STUDENT, PARENT, TEACHER, STAFF, USER
    recipient_contact VARCHAR(255),
    recipient_class VARCHAR(80),
    recipient_section VARCHAR(80),
    recipient_department VARCHAR(120),
    message_title VARCHAR(300) NOT NULL,
    email_subject VARCHAR(300),
    message_body TEXT NOT NULL,
    html_body TEXT,
    template_id UUID REFERENCES public.communication_templates(id) ON DELETE SET NULL,
    dynamic_variables JSONB NOT NULL DEFAULT '{}'::JSONB,
    attachments JSONB NOT NULL DEFAULT '[]'::JSONB,
    deep_link TEXT,
    metadata JSONB NOT NULL DEFAULT '{}'::JSONB,
    schedule_mode VARCHAR(30) NOT NULL DEFAULT 'INSTANT', -- INSTANT, SCHEDULED, RECURRING
    scheduled_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    next_attempt_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    frequency VARCHAR(30) NOT NULL DEFAULT 'ONE_TIME',
    priority VARCHAR(20) NOT NULL DEFAULT 'NORMAL', -- LOW, NORMAL, HIGH, CRITICAL
    status VARCHAR(40) NOT NULL DEFAULT 'QUEUED', -- DRAFT, AWAITING_APPROVAL, SCHEDULED, QUEUED, PROCESSING, SUBMITTED_TO_PROVIDER, DELIVERED, READ, FAILED, RETRY_PENDING, CANCELLED, EXPIRED, SUPPRESSED, DEAD_LETTER
    suppression_reason TEXT,
    attempt_count INTEGER NOT NULL DEFAULT 0,
    max_attempts INTEGER NOT NULL DEFAULT 3,
    retry_delay_seconds INTEGER NOT NULL DEFAULT 60,
    idempotency_key VARCHAR(220),
    provider_name VARCHAR(120),
    provider_message_id VARCHAR(200),
    provider_response JSONB NOT NULL DEFAULT '{}'::JSONB,
    failure_category VARCHAR(60),
    failure_reason TEXT,
    estimated_cost NUMERIC(10,4) NOT NULL DEFAULT 0.0000,
    actual_cost NUMERIC(10,4),
    worker_id VARCHAR(120),
    locked_until TIMESTAMPTZ,
    approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    approved_at TIMESTAMPTZ,
    processing_started_at TIMESTAMPTZ,
    submitted_at TIMESTAMPTZ,
    delivered_at TIMESTAMPTZ,
    read_at TIMESTAMPTZ,
    failed_at TIMESTAMPTZ,
    cancelled_at TIMESTAMPTZ,
    expired_at TIMESTAMPTZ,
    last_attempt_at TIMESTAMPTZ,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_comm_mq_idempotency
    ON public.communication_message_queue (school_id, idempotency_key)
    WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_comm_mq_school_status_channel
    ON public.communication_message_queue (school_id, status, channel, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_comm_mq_worker_claim
    ON public.communication_message_queue (status, next_attempt_at, scheduled_at, priority)
    WHERE status IN ('QUEUED', 'SCHEDULED', 'RETRY_PENDING', 'PROCESSING');

CREATE INDEX IF NOT EXISTS idx_comm_mq_provider_msg
    ON public.communication_message_queue (provider_message_id)
    WHERE provider_message_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_comm_mq_source
    ON public.communication_message_queue (school_id, source_module, source_entity_id);

-- ============================================================================
-- 7. Delivery Attempts & Timeline Events (Immutable Audit Trails)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.communication_message_attempts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    queue_id UUID NOT NULL REFERENCES public.communication_message_queue(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    attempt_number INTEGER NOT NULL,
    channel VARCHAR(30) NOT NULL,
    provider VARCHAR(120),
    sender_identity VARCHAR(255),
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ,
    attempt_status VARCHAR(40) NOT NULL, -- PROCESSING, SUBMITTED_TO_PROVIDER, DELIVERED, FAILED, RETRY_PENDING
    http_status INTEGER,
    failure_category VARCHAR(60),
    failure_code VARCHAR(80),
    failure_message TEXT,
    provider_message_id VARCHAR(200),
    provider_response JSONB NOT NULL DEFAULT '{}'::JSONB,
    worker_id VARCHAR(120)
);

CREATE INDEX IF NOT EXISTS idx_comm_attempts_queue
    ON public.communication_message_attempts (queue_id, attempt_number DESC);

CREATE TABLE IF NOT EXISTS public.communication_delivery_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    queue_id UUID NOT NULL REFERENCES public.communication_message_queue(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    event_type VARCHAR(60) NOT NULL, -- CREATED, QUEUED, SCHEDULED, WORKER_CLAIMED, SUBMITTED_TO_PROVIDER, DELIVERED, READ, FAILED, RETRY_SCHEDULED, CANCELLED, EXPIRED, SUPPRESSED, DEAD_LETTER, RESCHEDULED, EDITED
    title VARCHAR(200) NOT NULL,
    description TEXT,
    actor_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    metadata JSONB NOT NULL DEFAULT '{}'::JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_comm_events_queue
    ON public.communication_delivery_events (queue_id, created_at ASC);

-- ============================================================================
-- 8. Concurrency-Safe Rate Limiting Window Buckets
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.communication_rate_limit_windows (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    channel VARCHAR(30) NOT NULL,
    message_type VARCHAR(60) NOT NULL DEFAULT 'DEFAULT',
    window_key VARCHAR(80) NOT NULL, -- e.g. '2026-11-29T11:30:05' / '2026-11-29T11:30' / '2026-11-29T11' / '2026-11-29'
    dispatched_count INTEGER NOT NULL DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_comm_rate_window UNIQUE (school_id, channel, message_type, window_key)
);

-- ============================================================================
-- 9. Seed Lookup Keys & Values (Zero Hardcoding in UI/API)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_seed_comm_lookups_for_school(p_school_id UUID)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_key_id UUID;
    v_spec JSONB;
    v_key JSONB;
    v_val JSONB;
    v_idx INT;
BEGIN
    v_spec := '[
        {
            "key_code": "COMM_CHANNEL",
            "key_name": "Communication Channel",
            "description": "Supported outbound communication channels",
            "icon": "hub_outlined",
            "values": [
                {"code": "EMAIL", "name": "Email", "desc": "SMTP / Email Dispatch"},
                {"code": "SMS", "name": "SMS", "desc": "SHAMIIT SMS Gateway / Carrier SMS"},
                {"code": "WHATSAPP", "name": "WhatsApp", "desc": "WhatsApp Business Messaging"},
                {"code": "IN_APP", "name": "In-App Notification", "desc": "Real-time In-App Notification"},
                {"code": "PUSH", "name": "Push Notification", "desc": "Mobile & Web Push"},
                {"code": "OTHER", "name": "Other Channels", "desc": "Webhook / Custom Channel"}
            ]
        },
        {
            "key_code": "COMM_MESSAGE_STATUS",
            "key_name": "Message Queue Status",
            "description": "Lifecycle status values for queued outbound messages",
            "icon": "fact_check_outlined",
            "values": [
                {"code": "DRAFT", "name": "Draft", "desc": "Saved as draft"},
                {"code": "AWAITING_APPROVAL", "name": "Awaiting Approval", "desc": "Pending administrator approval"},
                {"code": "SCHEDULED", "name": "Scheduled", "desc": "Scheduled for future dispatch"},
                {"code": "QUEUED", "name": "Queued", "desc": "Ready in outbound queue"},
                {"code": "PROCESSING", "name": "Processing", "desc": "Claimed by delivery worker"},
                {"code": "SUBMITTED_TO_PROVIDER", "name": "Submitted to Provider", "desc": "Handed off to gateway/provider, awaiting confirmation"},
                {"code": "DELIVERED", "name": "Delivered", "desc": "Confirmed delivered to recipient"},
                {"code": "READ", "name": "Read", "desc": "Confirmed read by recipient"},
                {"code": "FAILED", "name": "Failed", "desc": "Delivery failed"},
                {"code": "RETRY_PENDING", "name": "Retry Pending", "desc": "Waiting for scheduled retry"},
                {"code": "CANCELLED", "name": "Cancelled", "desc": "Cancelled before delivery"},
                {"code": "EXPIRED", "name": "Expired", "desc": "Expired before dispatch"},
                {"code": "SUPPRESSED", "name": "Suppressed", "desc": "Suppressed due to opt-out or invalid contact"},
                {"code": "DEAD_LETTER", "name": "Dead Letter", "desc": "Exhausted maximum retry attempts"}
            ]
        },
        {
            "key_code": "COMM_PRIORITY",
            "key_name": "Message Priority",
            "description": "Queue dispatch priority levels",
            "icon": "low_priority_outlined",
            "values": [
                {"code": "LOW", "name": "Low", "desc": "Low urgency"},
                {"code": "NORMAL", "name": "Normal", "desc": "Standard priority"},
                {"code": "HIGH", "name": "High", "desc": "High priority"},
                {"code": "CRITICAL", "name": "Critical", "desc": "Immediate critical dispatch"}
            ]
        },
        {
            "key_code": "COMM_DELIVERY_MODE",
            "key_name": "Delivery Mode",
            "description": "Message queue dispatch mode",
            "icon": "send_time_extension_outlined",
            "values": [
                {"code": "INSTANT", "name": "Instant (Send Now)", "desc": "Dispatch immediately subject to throttling"},
                {"code": "SCHEDULED", "name": "Scheduled", "desc": "Dispatch at scheduled date and time"},
                {"code": "RECURRING", "name": "Recurring", "desc": "Dispatch on recurring cadence"}
            ]
        },
        {
            "key_code": "COMM_FREQUENCY",
            "key_name": "Message Frequency",
            "description": "Schedule cadence options",
            "icon": "repeat_outlined",
            "values": [
                {"code": "ONE_TIME", "name": "One Time", "desc": "Single dispatch"},
                {"code": "PER_SECOND", "name": "Per Second", "desc": "Every second"},
                {"code": "PER_MINUTE", "name": "Per Minute", "desc": "Every minute"},
                {"code": "HOURLY", "name": "Hourly", "desc": "Every hour"},
                {"code": "DAILY", "name": "Daily", "desc": "Every day"},
                {"code": "WEEKLY", "name": "Weekly", "desc": "Every week"},
                {"code": "MONTHLY", "name": "Monthly", "desc": "Every month"},
                {"code": "CUSTOM", "name": "Custom", "desc": "Custom recurrence interval"}
            ]
        },
        {
            "key_code": "COMM_RATE_INTERVAL",
            "key_name": "Rate Limit Interval",
            "description": "Throttling window units for delivery cost control",
            "icon": "speed_outlined",
            "values": [
                {"code": "SECOND", "name": "Per Second", "desc": "Messages per second"},
                {"code": "MINUTE", "name": "Per Minute", "desc": "Messages per minute"},
                {"code": "HOUR", "name": "Per Hour", "desc": "Messages per hour"},
                {"code": "DAY", "name": "Per Day", "desc": "Messages per day"},
                {"code": "WEEK", "name": "Per Week", "desc": "Messages per week"},
                {"code": "MONTH", "name": "Per Month", "desc": "Messages per month"}
            ]
        },
        {
            "key_code": "COMM_AUDIENCE_TYPE",
            "key_name": "Communication Audience Type",
            "description": "Target audience segments for outbound messages",
            "icon": "groups_outlined",
            "values": [
                {"code": "STUDENT", "name": "Students", "desc": "Individual or multiple students"},
                {"code": "PARENT", "name": "Parents / Guardians", "desc": "Parents and guardians"},
                {"code": "TEACHER", "name": "Teachers", "desc": "Teaching faculty"},
                {"code": "STAFF", "name": "Non-Teaching Staff", "desc": "Administrative and support staff"},
                {"code": "ALL_STAFF", "name": "All Staff", "desc": "All teachers and staff"},
                {"code": "CLASS", "name": "Class", "desc": "Entire class cohort"},
                {"code": "SECTION", "name": "Section", "desc": "Specific class section"},
                {"code": "DEPARTMENT", "name": "Department", "desc": "Specific department"},
                {"code": "CAMPUS", "name": "Campus", "desc": "Entire campus"},
                {"code": "INSTITUTION", "name": "Institution", "desc": "Entire institution"},
                {"code": "CUSTOM_GROUP", "name": "Custom Group", "desc": "Saved or custom recipient list"}
            ]
        },
        {
            "key_code": "COMM_MESSAGE_TYPE",
            "key_name": "Message Type",
            "description": "Logical categories for separate queue & throttling rules",
            "icon": "tune_outlined",
            "values": [
                {"code": "DEFAULT", "name": "Default / General", "desc": "Fallback configuration for all message types"},
                {"code": "FEE_NOTIFICATION", "name": "Student Fee Notification", "desc": "Fee invoices, reminders, and receipts"},
                {"code": "SALARY_NOTIFICATION", "name": "Staff Salary & Payroll", "desc": "Payslips, disbursals, and payroll notices"},
                {"code": "NOTICE_CIRCULAR", "name": "Notices & Circulars", "desc": "Institutional announcements and circulars"},
                {"code": "ATTENDANCE_ALERT", "name": "Attendance Alert", "desc": "Daily absence and attendance alerts"},
                {"code": "EXAM_RESULT", "name": "Exam & Results", "desc": "Exam schedules and result publications"},
                {"code": "OTP_SECURITY", "name": "OTP & Security", "desc": "Critical verification and security alerts"},
                {"code": "GENERAL_BROADCAST", "name": "General Broadcast", "desc": "Ad-hoc bulk communications"}
            ]
        },
        {
            "key_code": "COMM_EMAIL_PROVIDER",
            "key_name": "Email Provider",
            "description": "Supported outbound email providers",
            "icon": "email_outlined",
            "values": [
                {"code": "SMTP", "name": "Custom SMTP Relay", "desc": "Standard SMTP server"},
                {"code": "GMAIL_SMTP", "name": "Gmail SMTP", "desc": "Google SMTP relay"},
                {"code": "SENDGRID", "name": "SendGrid", "desc": "SendGrid SMTP / API"},
                {"code": "AWS_SES", "name": "Amazon SES", "desc": "AWS Simple Email Service"}
            ]
        },
        {
            "key_code": "COMM_SMS_PROVIDER",
            "key_name": "SMS Provider",
            "description": "Supported outbound SMS gateway providers",
            "icon": "sms_outlined",
            "values": [
                {"code": "SHAMIIT_SMS_GATEWAY", "name": "SHAMIIT SMS Gateway (SIM)", "desc": "Android Multi-SIM SMS Gateway"},
                {"code": "TWILIO", "name": "Twilio", "desc": "Twilio Programmable SMS"},
                {"code": "MSG91", "name": "MSG91", "desc": "MSG91 DLT SMS API"},
                {"code": "AWS_SNS", "name": "Amazon SNS", "desc": "AWS Simple Notification Service"}
            ]
        },
        {
            "key_code": "COMM_SMTP_ENCRYPTION",
            "key_name": "SMTP Encryption",
            "description": "Transport encryption mode for SMTP",
            "icon": "lock_outlined",
            "values": [
                {"code": "STARTTLS", "name": "STARTTLS (Port 587)", "desc": "Opportunistic TLS upgrade"},
                {"code": "SSL_TLS", "name": "SSL / TLS (Port 465)", "desc": "Implicit SSL/TLS"},
                {"code": "NONE", "name": "None (Plain)", "desc": "Unencrypted local relay"}
            ]
        },
        {
            "key_code": "COMM_FAILURE_CATEGORY",
            "key_name": "Delivery Failure Category",
            "description": "Standardized failure classification for retry engine",
            "icon": "report_problem_outlined",
            "values": [
                {"code": "TEMPORARY_PROVIDER_ERROR", "name": "Temporary Provider Error", "desc": "Retryable upstream error"},
                {"code": "NETWORK_TIMEOUT", "name": "Network Timeout", "desc": "Retryable connection timeout"},
                {"code": "RATE_LIMIT_EXCEEDED", "name": "Rate Limit Exceeded", "desc": "Provider throttling hit"},
                {"code": "INVALID_RECIPIENT", "name": "Invalid Recipient", "desc": "Malformed or unreachable contact"},
                {"code": "INVALID_TEMPLATE", "name": "Invalid Template", "desc": "Template validation failed"},
                {"code": "AUTHENTICATION_FAILURE", "name": "Authentication Failure", "desc": "Invalid provider credentials"},
                {"code": "INSUFFICIENT_PROVIDER_BALANCE", "name": "Insufficient Provider Balance", "desc": "Quota or balance exhausted"},
                {"code": "PERMANENT_PROVIDER_REJECTION", "name": "Permanent Provider Rejection", "desc": "Rejected permanently by carrier/provider"},
                {"code": "UNKNOWN_ERROR", "name": "Unknown Error", "desc": "Unclassified failure"}
            ]
        }
    ]'::JSONB;

    FOR v_key IN SELECT * FROM jsonb_array_elements(v_spec)
    LOOP
        SELECT id INTO v_key_id
        FROM public.lookup_keys
        WHERE school_id = p_school_id AND key_code = v_key->>'key_code' AND deleted_at IS NULL
        LIMIT 1;

        IF v_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (
                school_id, key_name, key_code, description, key_type, icon, status
            ) VALUES (
                p_school_id,
                v_key->>'key_name',
                v_key->>'key_code',
                v_key->>'description',
                'SYSTEM',
                COALESCE(v_key->>'icon', 'folder_outlined'),
                'ACTIVE'
            ) RETURNING id INTO v_key_id;
        END IF;

        v_idx := 1;
        FOR v_val IN SELECT * FROM jsonb_array_elements(v_key->'values')
        LOOP
            IF NOT EXISTS (
                SELECT 1 FROM public.lookup_values
                WHERE lookup_key_id = v_key_id
                  AND deleted_at IS NULL
                  AND (value_code = v_val->>'code' OR UPPER(TRIM(value_name)) = UPPER(TRIM(v_val->>'name')))
            ) THEN
                INSERT INTO public.lookup_values (
                    lookup_key_id, school_id, value_name, value_code, description, status, sort_order
                ) VALUES (
                    v_key_id,
                    p_school_id,
                    v_val->>'name',
                    v_val->>'code',
                    v_val->>'desc',
                    'ACTIVE',
                    v_idx * 10
                );
            END IF;
            v_idx := v_idx + 1;
        END LOOP;
    END LOOP;
END;
$$;

-- Seed lookups, default channel configs, delivery rules, and templates for every existing school
DO $$
DECLARE
    r_sch RECORD;
BEGIN
    FOR r_sch IN SELECT id, name, owner_email FROM public.schools
    LOOP
        PERFORM public.fn_seed_comm_lookups_for_school(r_sch.id);

        -- Seed default channel configurations per school (non-destructive)
        INSERT INTO public.communication_channel_configs (
            school_id, channel, provider_code, provider_name, is_enabled, is_configured,
            connection_status, rate_limit_count, rate_limit_interval, daily_quota, monthly_quota, cost_per_unit
        ) VALUES
            (r_sch.id, 'EMAIL', 'GMAIL_SMTP', 'SMTP Relay', TRUE, TRUE, 'CONNECTED', 100, 'MINUTE', 10000, 200000, 0.0200),
            (r_sch.id, 'SMS', 'SHAMIIT_SMS_GATEWAY', 'SHAMIIT SMS Gateway (SIM)', TRUE, FALSE, 'NOT_CONFIGURED', 50, 'MINUTE', 5000, 100000, 0.2000),
            (r_sch.id, 'WHATSAPP', 'GUPSHUP', 'WhatsApp Business API', TRUE, FALSE, 'NOT_CONFIGURED', 20, 'MINUTE', 3000, 50000, 0.3500),
            (r_sch.id, 'IN_APP', 'EDUSHAMIIT_INAPP', 'EduSHAMIIT In-App Engine', TRUE, TRUE, 'CONNECTED', 500, 'SECOND', 50000, 1000000, 0.0050),
            (r_sch.id, 'PUSH', 'FCM_NOT_CONFIGURED', 'Push Gateway', FALSE, FALSE, 'NOT_CONFIGURED', 200, 'MINUTE', 10000, 250000, 0.0100),
            (r_sch.id, 'OTHER', 'WEBHOOK', 'Custom Webhook Channel', FALSE, FALSE, 'NOT_CONFIGURED', 30, 'MINUTE', 2000, 50000, 0.0100)
        ON CONFLICT (school_id, channel) WHERE school_id IS NOT NULL DO NOTHING;

        -- Seed separate logical rules for DEFAULT, FEE_NOTIFICATION, SALARY_NOTIFICATION, NOTICE_CIRCULAR
        INSERT INTO public.communication_delivery_rules (
            school_id, message_type, channel, delivery_mode, frequency, send_rate, rate_interval,
            daily_quota, monthly_quota, enable_queue_processing, enable_priority_queue, enable_auto_retry, max_retries, retry_delay_seconds
        ) VALUES
            (r_sch.id, 'DEFAULT', 'ALL', 'INSTANT', 'ONE_TIME', 100, 'MINUTE', 10000, 200000, TRUE, TRUE, TRUE, 3, 60),
            (r_sch.id, 'FEE_NOTIFICATION', 'ALL', 'INSTANT', 'ONE_TIME', 60, 'MINUTE', 5000, 100000, TRUE, TRUE, TRUE, 3, 60),
            (r_sch.id, 'FEE_NOTIFICATION', 'EMAIL', 'INSTANT', 'ONE_TIME', 100, 'MINUTE', 5000, 100000, TRUE, TRUE, TRUE, 3, 45),
            (r_sch.id, 'FEE_NOTIFICATION', 'SMS', 'INSTANT', 'ONE_TIME', 30, 'MINUTE', 2000, 50000, TRUE, TRUE, TRUE, 3, 60),
            (r_sch.id, 'SALARY_NOTIFICATION', 'ALL', 'INSTANT', 'ONE_TIME', 60, 'MINUTE', 3000, 50000, TRUE, TRUE, TRUE, 3, 60),
            (r_sch.id, 'SALARY_NOTIFICATION', 'EMAIL', 'INSTANT', 'ONE_TIME', 100, 'MINUTE', 3000, 50000, TRUE, TRUE, TRUE, 3, 45),
            (r_sch.id, 'SALARY_NOTIFICATION', 'SMS', 'INSTANT', 'ONE_TIME', 30, 'MINUTE', 1500, 30000, TRUE, TRUE, TRUE, 3, 60),
            (r_sch.id, 'NOTICE_CIRCULAR', 'ALL', 'INSTANT', 'ONE_TIME', 120, 'MINUTE', 10000, 200000, TRUE, TRUE, TRUE, 3, 60)
        ON CONFLICT (school_id, message_type, channel) DO NOTHING;

        -- Seed reusable communication templates
        INSERT INTO public.communication_templates (
            school_id, template_code, template_name, message_type, channel, subject, body, available_variables
        ) VALUES
            (
                r_sch.id,
                'FEE_INVOICE_GENERATED',
                'Fee Invoice Generated Alert',
                'FEE_NOTIFICATION',
                'ALL',
                'Fee Invoice Generated - {{student_name}} (Due {{due_date}})',
                'Dear {{parent_name}}, fee invoice of Rs. {{fee_amount}} for {{student_name}} ({{class_name}}) is generated. Due date: {{due_date}}. - {{institution_name}}',
                '["student_name","parent_name","class_name","section_name","admission_number","fee_amount","due_date","institution_name"]'::JSONB
            ),
            (
                r_sch.id,
                'FEE_REMINDER',
                'Student Fee Due Reminder',
                'FEE_NOTIFICATION',
                'ALL',
                'Fee Payment Reminder - {{student_name}}',
                'Dear {{parent_name}}, reminder: pending fee of Rs. {{fee_amount}} for {{student_name}} ({{class_name}}) is due on {{due_date}}. Please pay at the earliest. - {{institution_name}}',
                '["student_name","parent_name","class_name","fee_amount","due_date","institution_name"]'::JSONB
            ),
            (
                r_sch.id,
                'SALARY_PAYSLIP_ADVICE',
                'Staff Salary Disbursal Advice',
                'SALARY_NOTIFICATION',
                'ALL',
                'Salary Advice & Payslip - {{academic_year}} | {{institution_name}}',
                'Dear {{teacher_name}}, your salary of Rs. {{fee_amount}} has been processed for {{due_date}}. Check your portal for full payslip details. - {{institution_name}}',
                '["teacher_name","institution_name","fee_amount","due_date","academic_year"]'::JSONB
            ),
            (
                r_sch.id,
                'EXAM_RESULT_PUBLISHED',
                'Exam Result Notification',
                'EXAM_RESULT',
                'ALL',
                '{{exam_name}} Result Published - {{student_name}}',
                'Dear {{parent_name}}, {{exam_name}} result for {{student_name}} ({{class_name}}) is now published. View details: {{result_link}} - {{institution_name}}',
                '["student_name","parent_name","class_name","exam_name","result_link","institution_name"]'::JSONB
            )
        ON CONFLICT (school_id, template_code, channel) DO NOTHING;
    END LOOP;
END $$;

-- ============================================================================
-- 10. Grant Granular Message Queue RBAC Permissions to Admin/Finance/HR Roles
-- ============================================================================
UPDATE public.app_roles
SET permissions = ARRAY(
    SELECT DISTINCT x FROM unnest(
        COALESCE(permissions, ARRAY[]::TEXT[]) || ARRAY[
            'message_queue.view',
            'message_queue.create',
            'message_queue.edit',
            'message_queue.send',
            'message_queue.schedule',
            'message_queue.cancel',
            'message_queue.retry',
            'message_queue.manage_config',
            'message_queue.manage_rate_limits',
            'message_queue.view_reports',
            'message_queue.export',
            'message_queue.manage_schedules'
        ]
    ) AS x
)
WHERE LOWER(name) IN ('super_admin', 'admin', 'director', 'principal');

UPDATE public.app_roles
SET permissions = ARRAY(
    SELECT DISTINCT x FROM unnest(
        COALESCE(permissions, ARRAY[]::TEXT[]) || ARRAY[
            'message_queue.view',
            'message_queue.create',
            'message_queue.send',
            'message_queue.view_reports'
        ]
    ) AS x
)
WHERE LOWER(name) IN ('accountant', 'hr', 'vice_principal');
