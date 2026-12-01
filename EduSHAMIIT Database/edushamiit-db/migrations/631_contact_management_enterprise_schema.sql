-- Migration 631: Enterprise Public Contact Us & Contact Management Schema
-- EduSHAMIIT — Shami Innovation and Technologies LLP
-- Preserves existing contact_queries columns & extends with enterprise CRM, SLA, attachments,
-- configuration, templates, tracking OTP, automation rules, and DB-driven lookups.

BEGIN;

-- =========================================================================
-- 1. Sequence for Configurable Contact Reference Numbers
-- =========================================================================
CREATE SEQUENCE IF NOT EXISTS public.seq_contact_query_ref START WITH 1001 INCREMENT BY 1;

-- =========================================================================
-- 2. Extend existing public.contact_queries (preserve all existing columns)
-- =========================================================================
ALTER TABLE public.contact_queries
    ADD COLUMN IF NOT EXISTS school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS reference_number VARCHAR(64),
    ADD COLUMN IF NOT EXISTS country_code VARCHAR(16) DEFAULT '+91',
    ADD COLUMN IF NOT EXISTS mobile_number VARCHAR(32),
    ADD COLUMN IF NOT EXISTS category_code VARCHAR(80) DEFAULT 'GENERAL',
    ADD COLUMN IF NOT EXISTS department_code VARCHAR(80) DEFAULT 'GENERAL',
    ADD COLUMN IF NOT EXISTS form_type VARCHAR(80) DEFAULT 'GENERAL',
    ADD COLUMN IF NOT EXISTS priority VARCHAR(30) DEFAULT 'Medium',
    ADD COLUMN IF NOT EXISTS source_channel VARCHAR(50) DEFAULT 'Public Contact Form',
    ADD COLUMN IF NOT EXISTS assigned_to UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS assigned_team VARCHAR(120),
    ADD COLUMN IF NOT EXISTS assigned_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS assigned_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS first_response_due_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS resolution_due_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS first_responded_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS resolved_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS closed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS sla_status VARCHAR(40) DEFAULT 'On Track',
    ADD COLUMN IF NOT EXISTS sla_reminder_sent_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS sla_escalated_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS is_spam BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS is_duplicate BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS duplicate_of_id UUID REFERENCES public.contact_queries(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS is_archived BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS internal_notes_summary TEXT,
    ADD COLUMN IF NOT EXISTS draft_reply TEXT,
    ADD COLUMN IF NOT EXISTS visitor_ip VARCHAR(64),
    ADD COLUMN IF NOT EXISTS user_agent TEXT,
    ADD COLUMN IF NOT EXISTS language_code VARCHAR(20) DEFAULT 'en',
    ADD COLUMN IF NOT EXISTS consent_accepted BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS reopened_count INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS last_activity_at TIMESTAMPTZ DEFAULT NOW(),
    ADD COLUMN IF NOT EXISTS metadata JSONB NOT NULL DEFAULT '{}'::jsonb;

-- Default school_id backfill to first active school where NULL
DO $$
DECLARE
    v_default_school UUID;
    v_rec RECORD;
    v_seq BIGINT;
BEGIN
    SELECT id INTO v_default_school FROM public.schools ORDER BY created_at ASC LIMIT 1;
    FOR v_rec IN SELECT id, created_at FROM public.contact_queries WHERE reference_number IS NULL ORDER BY created_at ASC LOOP
        v_seq := nextval('public.seq_contact_query_ref');
        UPDATE public.contact_queries
        SET
            school_id = COALESCE(school_id, v_default_school),
            reference_number = 'CT-' || to_char(COALESCE(v_rec.created_at, NOW()), 'YYYY') || '-' || lpad(v_seq::TEXT, 6, '0'),
            last_activity_at = COALESCE(last_activity_at, updated_at, created_at, NOW()),
            category_code = COALESCE(NULLIF(category_code, ''), 'TECHNICAL_SUPPORT'),
            priority = COALESCE(NULLIF(priority, ''), 'Medium'),
            source_channel = COALESCE(NULLIF(source_channel, ''), 'Public Contact Form'),
            sla_status = COALESCE(NULLIF(sla_status, ''), 'On Track')
        WHERE id = v_rec.id;
    END LOOP;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS uq_contact_queries_reference_number
    ON public.contact_queries(reference_number) WHERE reference_number IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_contact_queries_school_status
    ON public.contact_queries(school_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_contact_queries_assigned_to
    ON public.contact_queries(assigned_to, status) WHERE assigned_to IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_contact_queries_sla_due
    ON public.contact_queries(school_id, sla_status, resolution_due_at);
CREATE INDEX IF NOT EXISTS idx_contact_queries_category_dept
    ON public.contact_queries(school_id, category_code, department_code);

-- =========================================================================
-- 3. Timeline / Replies / Internal Notes Table
-- =========================================================================
CREATE TABLE IF NOT EXISTS public.contact_enquiry_messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    query_id UUID NOT NULL REFERENCES public.contact_queries(id) ON DELETE CASCADE,
    school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    entry_type VARCHAR(40) NOT NULL DEFAULT 'REPLY', -- VISITOR_SUBMISSION, AUTO_ACK, REPLY, FORWARD, INTERNAL_NOTE, SYSTEM_EVENT, DRAFT, SCHEDULED_REPLY
    is_internal BOOLEAN NOT NULL DEFAULT FALSE,
    is_draft BOOLEAN NOT NULL DEFAULT FALSE,
    sender_type VARCHAR(30) NOT NULL DEFAULT 'STAFF', -- VISITOR, STAFF, SYSTEM
    sender_profile_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    sender_name TEXT,
    sender_email TEXT,
    recipient_email TEXT,
    subject TEXT,
    body_html TEXT,
    body_text TEXT,
    attachments JSONB NOT NULL DEFAULT '[]'::jsonb,
    template_id UUID REFERENCES public.communication_templates(id) ON DELETE SET NULL,
    scheduled_at TIMESTAMPTZ,
    mq_message_id UUID REFERENCES public.communication_message_queue(id) ON DELETE SET NULL,
    delivery_status VARCHAR(40) DEFAULT 'SENT',
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_contact_messages_query_time
    ON public.contact_enquiry_messages(query_id, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_contact_messages_public_filter
    ON public.contact_enquiry_messages(query_id, is_internal, is_draft, created_at ASC);

-- Backfill initial timeline entries for legacy contact_queries rows
INSERT INTO public.contact_enquiry_messages (
    query_id, school_id, entry_type, is_internal, sender_type, sender_name, sender_email, subject, body_text, delivery_status, created_at
)
SELECT
    cq.id,
    cq.school_id,
    'VISITOR_SUBMISSION',
    FALSE,
    'VISITOR',
    cq.full_name,
    cq.email,
    cq.subject,
    cq.message,
    'RECEIVED',
    cq.created_at
FROM public.contact_queries cq
WHERE NOT EXISTS (
    SELECT 1 FROM public.contact_enquiry_messages m WHERE m.query_id = cq.id AND m.entry_type = 'VISITOR_SUBMISSION'
);

-- =========================================================================
-- 4. Secure Attachment Metadata Table
-- =========================================================================
CREATE TABLE IF NOT EXISTS public.contact_enquiry_attachments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    query_id UUID REFERENCES public.contact_queries(id) ON DELETE CASCADE,
    message_id UUID REFERENCES public.contact_enquiry_messages(id) ON DELETE CASCADE,
    school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    original_filename TEXT NOT NULL,
    stored_filename TEXT NOT NULL,
    storage_path TEXT NOT NULL,
    mime_type VARCHAR(120) NOT NULL,
    file_size BIGINT NOT NULL,
    sha256_hash VARCHAR(64) NOT NULL,
    is_public BOOLEAN NOT NULL DEFAULT TRUE,
    uploaded_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_contact_attachments_query
    ON public.contact_enquiry_attachments(query_id, created_at ASC);

-- =========================================================================
-- 5. Assignment History Table
-- =========================================================================
CREATE TABLE IF NOT EXISTS public.contact_assignment_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    query_id UUID NOT NULL REFERENCES public.contact_queries(id) ON DELETE CASCADE,
    school_id UUID REFERENCES public.schools(id) ON DELETE CASCADE,
    previous_assigned_to UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    new_assigned_to UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    previous_team VARCHAR(120),
    new_team VARCHAR(120),
    previous_department VARCHAR(80),
    new_department VARCHAR(80),
    assigned_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_contact_assign_history_query
    ON public.contact_assignment_history(query_id, created_at DESC);

-- =========================================================================
-- 6. Public Contact Page Draft / Published Configuration
-- =========================================================================
CREATE TABLE IF NOT EXISTS public.contact_page_configs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    draft_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    published_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    published_at TIMESTAMPTZ,
    published_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_contact_page_configs_school UNIQUE (school_id)
);

-- =========================================================================
-- 7. Department & Subject Mapping (links to lookup DEPARTMENT, no duplicate table)
-- =========================================================================
CREATE TABLE IF NOT EXISTS public.contact_department_mappings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    department_code VARCHAR(80) NOT NULL,
    category_code VARCHAR(80) NOT NULL,
    subject_label VARCHAR(160) NOT NULL,
    description TEXT,
    head_profile_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    team_name VARCHAR(120),
    default_priority VARCHAR(30) NOT NULL DEFAULT 'Medium',
    auto_assign_mode VARCHAR(40) NOT NULL DEFAULT 'DEPARTMENT_HEAD',
    notification_emails JSONB NOT NULL DEFAULT '[]'::jsonb,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_contact_dept_cat_school UNIQUE (school_id, category_code, department_code)
);

-- =========================================================================
-- 8. SLA Policies (Working Hours, Holidays, Escalation Rules)
-- =========================================================================
CREATE TABLE IF NOT EXISTS public.contact_sla_policies (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    policy_name VARCHAR(150) NOT NULL,
    category_code VARCHAR(80),
    department_code VARCHAR(80),
    priority VARCHAR(30),
    first_response_minutes INTEGER NOT NULL DEFAULT 1440,
    resolution_minutes INTEGER NOT NULL DEFAULT 2880,
    reminder_before_minutes INTEGER NOT NULL DEFAULT 60,
    escalate_after_breach_minutes INTEGER NOT NULL DEFAULT 60,
    escalation_target_profile_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    working_hours_only BOOLEAN NOT NULL DEFAULT TRUE,
    working_days JSONB NOT NULL DEFAULT '[1,2,3,4,5,6]'::jsonb, -- 1=Mon..7=Sun
    work_start_time TIME NOT NULL DEFAULT '09:00:00',
    work_end_time TIME NOT NULL DEFAULT '18:00:00',
    timezone VARCHAR(64) NOT NULL DEFAULT 'Asia/Kolkata',
    holidays JSONB NOT NULL DEFAULT '[]'::jsonb,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_contact_sla_school_active
    ON public.contact_sla_policies(school_id, is_active, is_default);

-- =========================================================================
-- 9. Automation Rules & Saved Views
-- =========================================================================
CREATE TABLE IF NOT EXISTS public.contact_automation_rules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    rule_name VARCHAR(160) NOT NULL,
    description TEXT,
    trigger_event VARCHAR(60) NOT NULL DEFAULT 'ON_ENQUIRY_SUBMITTED',
    condition_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    action_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    execution_order INTEGER NOT NULL DEFAULT 10,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.contact_saved_views (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    owner_profile_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
    view_name VARCHAR(120) NOT NULL,
    is_shared BOOLEAN NOT NULL DEFAULT FALSE,
    filters_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    columns_json JSONB NOT NULL DEFAULT '[]'::jsonb,
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- =========================================================================
-- 10. Public Tracking OTP & Rate Limiting
-- =========================================================================
CREATE TABLE IF NOT EXISTS public.contact_tracking_otps (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    query_id UUID NOT NULL REFERENCES public.contact_queries(id) ON DELETE CASCADE,
    reference_number VARCHAR(64) NOT NULL,
    contact_identifier TEXT NOT NULL,
    otp_hash VARCHAR(128) NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    verified_at TIMESTAMPTZ,
    attempt_count INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_contact_tracking_otps_ref
    ON public.contact_tracking_otps(reference_number, created_at DESC);

CREATE TABLE IF NOT EXISTS public.contact_rate_limits (
    identifier_key VARCHAR(200) PRIMARY KEY,
    request_count INTEGER NOT NULL DEFAULT 1,
    window_start TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    blocked_until TIMESTAMPTZ
);

-- =========================================================================
-- 11. Seed DB Lookups, Templates, Configs, SLA Policies & Permissions per School
-- =========================================================================
DO $$
DECLARE
    v_school RECORD;
    v_key_id UUID;
    v_sys_cfg RECORD;
    v_default_cfg JSONB;
BEGIN
    FOR v_school IN SELECT id, name FROM public.schools LOOP
        -- 11a. CONTACT_ENQUIRY_CATEGORY
        INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
        VALUES (v_school.id, 'Contact Enquiry Categories', 'CONTACT_ENQUIRY_CATEGORY', 'Categories for public contact enquiries', 'SYSTEM', 'category_outlined', 'ACTIVE')
        ON CONFLICT (school_id, key_code) WHERE deleted_at IS NULL
        DO UPDATE SET status = 'ACTIVE', updated_at = NOW()
        RETURNING id INTO v_key_id;

        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order)
        VALUES
            (v_key_id, v_school.id, 'General Enquiry', 'GENERAL', 'General information and institution enquiries', 'ACTIVE', 1),
            (v_key_id, v_school.id, 'Admission Enquiry', 'ADMISSION', 'Admissions, eligibility, and application guidance', 'ACTIVE', 2),
            (v_key_id, v_school.id, 'Fee Enquiry', 'FEE', 'Fee structure, invoices, scholarships, and receipts', 'ACTIVE', 3),
            (v_key_id, v_school.id, 'Technical Support', 'TECHNICAL_SUPPORT', 'Portal login, password reset, and technical help', 'ACTIVE', 4),
            (v_key_id, v_school.id, 'Academic Enquiry', 'ACADEMIC', 'Curriculum, classes, timetable, and faculty', 'ACTIVE', 5),
            (v_key_id, v_school.id, 'Examination Enquiry', 'EXAMINATION', 'Exam schedule, admit cards, and results', 'ACTIVE', 6),
            (v_key_id, v_school.id, 'LMS Support', 'LMS_SUPPORT', 'Learning management system courses and assignments', 'ACTIVE', 7),
            (v_key_id, v_school.id, 'Transport Enquiry', 'TRANSPORT', 'School bus routes, GPS tracking, and stops', 'ACTIVE', 8),
            (v_key_id, v_school.id, 'Partnership', 'PARTNERSHIP', 'Institutional collaborations, vendors, and careers', 'ACTIVE', 9),
            (v_key_id, v_school.id, 'Complaint', 'COMPLAINT', 'Formal service grievance or escalation', 'ACTIVE', 10),
            (v_key_id, v_school.id, 'Feedback', 'FEEDBACK', 'Suggestions and service appreciation', 'ACTIVE', 11),
            (v_key_id, v_school.id, 'Other', 'OTHER', 'Other enquiries not covered above', 'ACTIVE', 12)
        ON CONFLICT (lookup_key_id, value_code) WHERE deleted_at IS NULL
        DO UPDATE SET value_name = EXCLUDED.value_name, status = 'ACTIVE', sort_order = EXCLUDED.sort_order;

        -- 11b. CONTACT_STATUS
        INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
        VALUES (v_school.id, 'Contact Enquiry Statuses', 'CONTACT_STATUS', 'Workflow statuses for contact enquiries', 'SYSTEM', 'flag_outlined', 'ACTIVE')
        ON CONFLICT (school_id, key_code) WHERE deleted_at IS NULL
        DO UPDATE SET status = 'ACTIVE', updated_at = NOW()
        RETURNING id INTO v_key_id;

        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order)
        VALUES
            (v_key_id, v_school.id, 'New', 'NEW', 'Newly submitted enquiry', 'ACTIVE', 1),
            (v_key_id, v_school.id, 'Pending', 'PENDING', 'Pending review / legacy submitted', 'ACTIVE', 2),
            (v_key_id, v_school.id, 'Assigned', 'ASSIGNED', 'Assigned to staff or team', 'ACTIVE', 3),
            (v_key_id, v_school.id, 'In Progress', 'IN_PROGRESS', 'Actively being worked on', 'ACTIVE', 4),
            (v_key_id, v_school.id, 'Waiting for Response', 'WAITING_FOR_RESPONSE', 'Awaiting reply from visitor', 'ACTIVE', 5),
            (v_key_id, v_school.id, 'Resolved', 'RESOLVED', 'Resolution provided to visitor', 'ACTIVE', 6),
            (v_key_id, v_school.id, 'Closed', 'CLOSED', 'Completed and closed', 'ACTIVE', 7),
            (v_key_id, v_school.id, 'Reopened', 'REOPENED', 'Reopened for follow-up', 'ACTIVE', 8),
            (v_key_id, v_school.id, 'Spam', 'SPAM', 'Marked as spam or unsolicited', 'ACTIVE', 9)
        ON CONFLICT (lookup_key_id, value_code) WHERE deleted_at IS NULL
        DO UPDATE SET value_name = EXCLUDED.value_name, status = 'ACTIVE', sort_order = EXCLUDED.sort_order;

        -- 11c. CONTACT_PRIORITY
        INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
        VALUES (v_school.id, 'Contact Priority Levels', 'CONTACT_PRIORITY', 'Priority levels for contact enquiries', 'SYSTEM', 'priority_high', 'ACTIVE')
        ON CONFLICT (school_id, key_code) WHERE deleted_at IS NULL
        DO UPDATE SET status = 'ACTIVE', updated_at = NOW()
        RETURNING id INTO v_key_id;

        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order)
        VALUES
            (v_key_id, v_school.id, 'Low', 'LOW', 'Low priority request', 'ACTIVE', 1),
            (v_key_id, v_school.id, 'Medium', 'MEDIUM', 'Standard priority request', 'ACTIVE', 2),
            (v_key_id, v_school.id, 'High', 'HIGH', 'High priority enquiry', 'ACTIVE', 3),
            (v_key_id, v_school.id, 'Urgent', 'URGENT', 'Immediate attention required', 'ACTIVE', 4)
        ON CONFLICT (lookup_key_id, value_code) WHERE deleted_at IS NULL
        DO UPDATE SET value_name = EXCLUDED.value_name, status = 'ACTIVE', sort_order = EXCLUDED.sort_order;

        -- 11d. CONTACT_SOURCE_CHANNEL
        INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
        VALUES (v_school.id, 'Contact Source Channels', 'CONTACT_SOURCE_CHANNEL', 'Submission channels for contact enquiries', 'SYSTEM', 'hub_outlined', 'ACTIVE')
        ON CONFLICT (school_id, key_code) WHERE deleted_at IS NULL
        DO UPDATE SET status = 'ACTIVE', updated_at = NOW()
        RETURNING id INTO v_key_id;

        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order)
        VALUES
            (v_key_id, v_school.id, 'Public Contact Form', 'PUBLIC_CONTACT_FORM', 'Submitted via public website contact page', 'ACTIVE', 1),
            (v_key_id, v_school.id, 'Email', 'EMAIL', 'Direct inbound support email', 'ACTIVE', 2),
            (v_key_id, v_school.id, 'Phone', 'PHONE', 'Phone call logged by front desk', 'ACTIVE', 3),
            (v_key_id, v_school.id, 'WhatsApp', 'WHATSAPP', 'WhatsApp business enquiry', 'ACTIVE', 4),
            (v_key_id, v_school.id, 'Live Chat', 'LIVE_CHAT', 'In-application or website live chat', 'ACTIVE', 5),
            (v_key_id, v_school.id, 'Website', 'WEBSITE', 'Other website enquiry widget', 'ACTIVE', 6)
        ON CONFLICT (lookup_key_id, value_code) WHERE deleted_at IS NULL
        DO UPDATE SET value_name = EXCLUDED.value_name, status = 'ACTIVE', sort_order = EXCLUDED.sort_order;

        -- 11e. CONTACT_ASSIGN_MODE
        INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
        VALUES (v_school.id, 'Contact Assignment Modes', 'CONTACT_ASSIGN_MODE', 'Routing modes for contact enquiries', 'SYSTEM', 'assignment_ind_outlined', 'ACTIVE')
        ON CONFLICT (school_id, key_code) WHERE deleted_at IS NULL
        DO UPDATE SET status = 'ACTIVE', updated_at = NOW()
        RETURNING id INTO v_key_id;

        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order)
        VALUES
            (v_key_id, v_school.id, 'Department Head', 'DEPARTMENT_HEAD', 'Assign to mapped department head', 'ACTIVE', 1),
            (v_key_id, v_school.id, 'Least Loaded Staff', 'LEAST_LOADED', 'Assign to active staff with fewest open enquiries', 'ACTIVE', 2),
            (v_key_id, v_school.id, 'Round Robin', 'ROUND_ROBIN', 'Distribute evenly in rotation across staff', 'ACTIVE', 3),
            (v_key_id, v_school.id, 'Specific Staff', 'SPECIFIC_STAFF', 'Always assign to a designated staff member', 'ACTIVE', 4),
            (v_key_id, v_school.id, 'Manual Triage', 'MANUAL', 'Leave unassigned in Contact Inbox for manual routing', 'ACTIVE', 5)
        ON CONFLICT (lookup_key_id, value_code) WHERE deleted_at IS NULL
        DO UPDATE SET value_name = EXCLUDED.value_name, status = 'ACTIVE', sort_order = EXCLUDED.sort_order;

        -- 11f. COUNTRY_DIAL_CODE
        INSERT INTO public.lookup_keys (school_id, key_name, key_code, description, key_type, icon, status)
        VALUES (v_school.id, 'Country Dial Codes', 'COUNTRY_DIAL_CODE', 'International calling prefixes', 'SYSTEM', 'call_outlined', 'ACTIVE')
        ON CONFLICT (school_id, key_code) WHERE deleted_at IS NULL
        DO UPDATE SET status = 'ACTIVE', updated_at = NOW()
        RETURNING id INTO v_key_id;

        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, status, sort_order)
        VALUES
            (v_key_id, v_school.id, '+91 (India)', '+91', 'India (+91)', 'ACTIVE', 1),
            (v_key_id, v_school.id, '+1 (US / Canada)', '+1', 'United States & Canada (+1)', 'ACTIVE', 2),
            (v_key_id, v_school.id, '+44 (United Kingdom)', '+44', 'United Kingdom (+44)', 'ACTIVE', 3),
            (v_key_id, v_school.id, '+971 (UAE)', '+971', 'United Arab Emirates (+971)', 'ACTIVE', 4),
            (v_key_id, v_school.id, '+65 (Singapore)', '+65', 'Singapore (+65)', 'ACTIVE', 5),
            (v_key_id, v_school.id, '+61 (Australia)', '+61', 'Australia (+61)', 'ACTIVE', 6)
        ON CONFLICT (lookup_key_id, value_code) WHERE deleted_at IS NULL
        DO UPDATE SET value_name = EXCLUDED.value_name, status = 'ACTIVE', sort_order = EXCLUDED.sort_order;

        -- 11g. Seed Contact Email Templates in communication_templates (reuse existing table)
        INSERT INTO public.communication_templates (
            school_id, template_code, template_name, message_type, channel, language, subject, body, html_body, available_variables, is_active
        )
        VALUES
            (
                v_school.id,
                'CONTACT_AUTO_ACK',
                'Contact Enquiry Auto-Acknowledgement',
                'CONTACT_ENQUIRY',
                'EMAIL',
                'English',
                'We received your enquiry [{{enquiry_reference}}] - {{enquiry_subject}}',
                'Dear {{visitor_name}},' || E'\n\n' ||
                'Thank you for contacting {{institution_name}}. Your enquiry has been logged with Reference Number {{enquiry_reference}}.' || E'\n\n' ||
                'Subject: {{enquiry_subject}}' || E'\n' ||
                'Our support team will review and respond within our published SLA hours.' || E'\n\n' ||
                'Need urgent assistance? Contact {{support_email}} or {{support_phone}}.' || E'\n\n' ||
                'Warm regards,' || E'\n' || '{{institution_name}} Support Desk',
                '<p>Dear <strong>{{visitor_name}}</strong>,</p><p>Thank you for contacting <strong>{{institution_name}}</strong>. Your enquiry has been logged with Reference Number <strong>{{enquiry_reference}}</strong>.</p><p><strong>Subject:</strong> {{enquiry_subject}}</p><p>Our team will review and reply within our SLA window. For urgent help, reach us at {{support_email}} or {{support_phone}}.</p><p>Warm regards,<br/>{{institution_name}} Support Desk</p>',
                '["visitor_name","enquiry_reference","enquiry_subject","institution_name","campus_name","assigned_staff","support_email","support_phone"]'::jsonb,
                TRUE
            ),
            (
                v_school.id,
                'CONTACT_ADMIN_REPLY',
                'Official Support Reply',
                'CONTACT_ENQUIRY',
                'EMAIL',
                'English',
                'Re: [{{enquiry_reference}}] {{enquiry_subject}}',
                'Dear {{visitor_name}},' || E'\n\n' ||
                'Thank you for reaching out regarding "{{enquiry_subject}}" ({{enquiry_reference}}).' || E'\n\n' ||
                'Assigned Representative: {{assigned_staff}}' || E'\n' ||
                'Warm regards,' || E'\n' || '{{institution_name}} ({{support_email}})',
                '<p>Dear <strong>{{visitor_name}}</strong>,</p><p>Thank you for reaching out regarding <strong>{{enquiry_subject}}</strong> (Reference: <code>{{enquiry_reference}}</code>).</p><p>Best regards,<br/><strong>{{assigned_staff}}</strong><br/>{{institution_name}}</p>',
                '["visitor_name","enquiry_reference","enquiry_subject","institution_name","campus_name","assigned_staff","support_email","support_phone"]'::jsonb,
                TRUE
            ),
            (
                v_school.id,
                'CONTACT_ADMISSION_FOLLOWUP',
                'Admission Brochure & Next Steps',
                'CONTACT_ENQUIRY',
                'EMAIL',
                'English',
                'Admission Information & Document Checklist [{{enquiry_reference}}]',
                'Dear {{visitor_name}},' || E'\n\n' ||
                'Thank you for your interest in admissions at {{institution_name}} ({{campus_name}}).' || E'\n' ||
                'Please keep your birth certificate, previous academic transcripts, and transfer certificate ready for verification.' || E'\n\n' ||
                'Admissions Coordinator: {{assigned_staff}} ({{support_phone}})',
                '<p>Dear <strong>{{visitor_name}}</strong>,</p><p>Thank you for your interest in admissions at <strong>{{institution_name}}</strong> ({{campus_name}}).</p><p>Please keep the student''s birth certificate, previous mark sheets, and address proof ready for counseling.</p><p>Regards,<br/>{{assigned_staff}} | Admissions Office</p>',
                '["visitor_name","enquiry_reference","enquiry_subject","institution_name","campus_name","assigned_staff","support_email","support_phone"]'::jsonb,
                TRUE
            ),
            (
                v_school.id,
                'CONTACT_RESOLVED_NOTICE',
                'Enquiry Resolution Confirmation',
                'CONTACT_ENQUIRY',
                'EMAIL',
                'English',
                'Resolved: [{{enquiry_reference}}] {{enquiry_subject}}',
                'Dear {{visitor_name}},' || E'\n\n' ||
                'Your enquiry {{enquiry_reference}} ({{enquiry_subject}}) has been marked Resolved by {{assigned_staff}}.' || E'\n' ||
                'If you still need assistance, please use your Reference Number on our Public Contact Tracking page.',
                '<p>Dear <strong>{{visitor_name}}</strong>,</p><p>Your enquiry <strong>{{enquiry_reference}}</strong> ({{enquiry_subject}}) has been marked <strong>Resolved</strong> by {{assigned_staff}}.</p><p>If you need further help, track and follow up via our Contact page.</p>',
                '["visitor_name","enquiry_reference","enquiry_subject","institution_name","campus_name","assigned_staff","support_email","support_phone"]'::jsonb,
                TRUE
            ),
            (
                v_school.id,
                'CONTACT_TRACKING_OTP',
                'Contact Enquiry Verification OTP',
                'CONTACT_ENQUIRY',
                'EMAIL',
                'English',
                'Verification Code for Enquiry {{enquiry_reference}}',
                'Your one-time verification code to track enquiry {{enquiry_reference}} is: {{otp_code}}. This code expires in 10 minutes.',
                '<p>Your one-time verification code to track enquiry <strong>{{enquiry_reference}}</strong> is: <strong>{{otp_code}}</strong>.</p><p>This code expires in 10 minutes.</p>',
                '["visitor_name","enquiry_reference","otp_code","institution_name"]'::jsonb,
                TRUE
            )
        ON CONFLICT (school_id, template_code, channel) DO NOTHING;

        -- 11h. Seed Default SLA Policy per School
        IF NOT EXISTS (SELECT 1 FROM public.contact_sla_policies WHERE school_id = v_school.id AND is_default = TRUE) THEN
            INSERT INTO public.contact_sla_policies (
                school_id, policy_name, first_response_minutes, resolution_minutes, reminder_before_minutes,
                escalate_after_breach_minutes, working_hours_only, working_days, work_start_time, work_end_time,
                timezone, holidays, is_active, is_default
            ) VALUES (
                v_school.id,
                'Standard 24h Response / 48h Resolution SLA',
                1440,
                2880,
                60,
                120,
                TRUE,
                '[1,2,3,4,5,6]'::jsonb,
                '09:00:00'::time,
                '18:00:00'::time,
                'Asia/Kolkata',
                '[]'::jsonb,
                TRUE,
                TRUE
            );
        END IF;

        -- 11i. Seed Default Department & Subject Mappings
        INSERT INTO public.contact_department_mappings (
            school_id, department_code, category_code, subject_label, description, team_name, default_priority, auto_assign_mode, sort_order
        ) VALUES
            (v_school.id, 'STUDENT_AFFAIRS', 'ADMISSION', 'Admission Enquiry', 'Admissions, enrollment, and campus tours', 'Admissions Team', 'High', 'DEPARTMENT_HEAD', 1),
            (v_school.id, 'ACCOUNTS_FINANCE', 'FEE', 'Fee Related', 'Tuition fee, invoices, and receipts', 'Accounts Team', 'Medium', 'DEPARTMENT_HEAD', 2),
            (v_school.id, 'IT_INFRA', 'TECHNICAL_SUPPORT', 'Technical Support', 'Portal access, OTP, and app troubleshooting', 'IT Helpdesk', 'Medium', 'LEAST_LOADED', 3),
            (v_school.id, 'ACADEMICS', 'ACADEMIC', 'Academic Enquiry', 'Curriculum, faculty, and academic calendar', 'Academic Cell', 'Medium', 'DEPARTMENT_HEAD', 4),
            (v_school.id, 'EXAMINATION', 'EXAMINATION', 'Examination Enquiry', 'Exam timetable, hall tickets, and marks', 'Exam Controller', 'High', 'DEPARTMENT_HEAD', 5),
            (v_school.id, 'TRANSPORT', 'TRANSPORT', 'Transport Enquiry', 'Bus routes, passes, and pickup points', 'Transport Desk', 'Medium', 'DEPARTMENT_HEAD', 6),
            (v_school.id, 'GENERAL', 'GENERAL', 'General Enquiry', 'General school information and reception', 'Front Office', 'Low', 'MANUAL', 7)
        ON CONFLICT (school_id, category_code, department_code) DO NOTHING;

        -- 11j. Seed Default Automation Rule (Fee -> Accounts, Admission -> High Priority)
        IF NOT EXISTS (SELECT 1 FROM public.contact_automation_rules WHERE school_id = v_school.id) THEN
            INSERT INTO public.contact_automation_rules (
                school_id, rule_name, description, trigger_event, condition_json, action_json, execution_order, is_active
            ) VALUES
                (
                    v_school.id,
                    'Route Admission Enquiries as High Priority',
                    'Automatically elevates Admission enquiries to High priority and assigns to Admissions Team.',
                    'ON_ENQUIRY_SUBMITTED',
                    '{"category_code": "ADMISSION"}'::jsonb,
                    '{"set_priority": "High", "set_team": "Admissions Team"}'::jsonb,
                    10,
                    TRUE
                ),
                (
                    v_school.id,
                    'Route Fee Enquiries to Accounts Team',
                    'Automatically tags Fee enquiries for the Accounts Team.',
                    'ON_ENQUIRY_SUBMITTED',
                    '{"category_code": "FEE"}'::jsonb,
                    '{"set_team": "Accounts Team", "set_department_code": "ACCOUNTS_FINANCE"}'::jsonb,
                    20,
                    TRUE
                );
        END IF;

        -- 11k. Seed Contact Page Configuration (synced with system_configurations)
        SELECT contact_email, contact_phone, contact_address, live_chat_info
        INTO v_sys_cfg
        FROM public.system_configurations
        WHERE school_id = v_school.id
        LIMIT 1;

        IF v_sys_cfg IS NULL THEN
            SELECT contact_email, contact_phone, contact_address, live_chat_info
            INTO v_sys_cfg
            FROM public.system_configurations
            ORDER BY updated_at DESC NULLS LAST
            LIMIT 1;
        END IF;

        v_default_cfg := jsonb_build_object(
            'contact_email', COALESCE(NULLIF(v_sys_cfg.contact_email, ''), 'support@schoolerp.com'),
            'contact_phone', COALESCE(NULLIF(v_sys_cfg.contact_phone, ''), '+91 98765 43210'),
            'contact_address', COALESCE(NULLIF(v_sys_cfg.contact_address, ''), 'School ERP Head Office, A-101, EduTech Park, Sector 62, Noida, Uttar Pradesh - 201309, India'),
            'support_hours', 'Mon - Sat: 9:00 AM - 6:00 PM',
            'live_chat_enabled', TRUE,
            'live_chat_info', COALESCE(NULLIF(v_sys_cfg.live_chat_info, ''), 'Available in the application'),
            'live_chat_url', '/help-center',
            'help_center_url', '/help-center',
            'whatsapp_number', '+91 98765 43210',
            'auto_ack_enabled', TRUE,
            'auto_ack_template_code', 'CONTACT_AUTO_ACK',
            'auto_ack_language', 'English',
            'reference_prefix', 'CT',
            'reference_format', 'CT-{YYYY}-{SEQ6}',
            'default_status', 'New',
            'default_priority', 'Medium',
            'default_country_code', '+91',
            'duplicate_window_minutes', 5,
            'max_attachment_mb', 5,
            'max_attachments_count', 5,
            'allowed_extensions', jsonb_build_array('pdf', 'jpg', 'jpeg', 'png', 'doc', 'docx'),
            'tracking_otp_required', TRUE,
            'privacy_policy_url', '/privacy-policy',
            'terms_url', '/terms-of-service',
            'hero_title', 'We''re Here to Help You!',
            'hero_subtitle', 'Reach out to our institution support team for admissions, fees, academic, transport, or portal assistance.',
            'fields', jsonb_build_object(
                'mobile_number', jsonb_build_object('visible', TRUE, 'required', FALSE, 'label', 'Mobile Number'),
                'category', jsonb_build_object('visible', TRUE, 'required', TRUE, 'label', 'Enquiry Category'),
                'department', jsonb_build_object('visible', TRUE, 'required', FALSE, 'label', 'Related Department'),
                'campus', jsonb_build_object('visible', TRUE, 'required', FALSE, 'label', 'Related Campus'),
                'attachments', jsonb_build_object('visible', TRUE, 'required', FALSE, 'label', 'Attachments'),
                'consent', jsonb_build_object('visible', TRUE, 'required', TRUE, 'label', 'I agree to receive enquiry updates and accept the Privacy Policy.')
            ),
            'channels', jsonb_build_object(
                'public_form', jsonb_build_object('enabled', TRUE, 'label', 'Public Contact Form', 'response_sla', 'Within 24 Hours'),
                'email', jsonb_build_object('enabled', TRUE, 'label', 'Support Email', 'address', COALESCE(NULLIF(v_sys_cfg.contact_email, ''), 'support@schoolerp.com')),
                'phone', jsonb_build_object('enabled', TRUE, 'label', 'Phone Support', 'number', COALESCE(NULLIF(v_sys_cfg.contact_phone, ''), '+91 98765 43210')),
                'whatsapp', jsonb_build_object('enabled', TRUE, 'label', 'WhatsApp Desk', 'number', '+91 98765 43210'),
                'live_chat', jsonb_build_object('enabled', TRUE, 'label', 'Live Chat', 'info', COALESCE(NULLIF(v_sys_cfg.live_chat_info, ''), 'Available in the application')),
                'website', jsonb_build_object('enabled', TRUE, 'label', 'Help Center Portal', 'url', '/help-center')
            )
        );

        INSERT INTO public.contact_page_configs (school_id, draft_config, published_config, published_at)
        VALUES (v_school.id, v_default_cfg, v_default_cfg, NOW())
        ON CONFLICT (school_id) DO NOTHING;
    END LOOP;
END $$;

-- =========================================================================
-- 12. Granular Contact Management RBAC Permissions in app_roles
-- =========================================================================
DO $$
DECLARE
    v_admin_perms TEXT[] := ARRAY[
        'contact_queries.view',
        'contact_queries.view_all',
        'contact_queries.reply',
        'contact_queries.assign',
        'contact_queries.manage_status',
        'contact_queries.internal_notes',
        'contact_queries.bulk_actions',
        'contact_queries.manage_config',
        'contact_queries.manage_templates',
        'contact_queries.manage_sla',
        'contact_queries.export',
        'contact_queries.view_reports',
        'contact_queries.view_audit'
    ];
    v_staff_perms TEXT[] := ARRAY[
        'contact_queries.view',
        'contact_queries.reply',
        'contact_queries.manage_status',
        'contact_queries.internal_notes'
    ];
    v_p TEXT;
BEGIN
    FOREACH v_p IN ARRAY v_admin_perms LOOP
        UPDATE public.app_roles
        SET permissions = array_append(permissions, v_p)
        WHERE name IN ('super_admin', 'admin', 'director', 'principal')
          AND NOT (permissions @> ARRAY[v_p]::text[]);
    END LOOP;

    FOREACH v_p IN ARRAY v_staff_perms LOOP
        UPDATE public.app_roles
        SET permissions = array_append(permissions, v_p)
        WHERE name IN ('staff')
          AND NOT (permissions @> ARRAY[v_p]::text[]);
    END LOOP;
END $$;

COMMIT;

