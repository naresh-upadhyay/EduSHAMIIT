-- ============================================================================
-- Migration 662: Legal & DPDP Compliance, Storage/Backups, & Platform Lookups
-- Description:
--   1. Legal agreements, versioned documents, school acceptances, DPDP data
--      access/correction/deletion requests, retention policies, and breach
--      incident tracking (supporting India DPDP Act requirements).
--   2. Storage usage, backup records, and per-school usage metrics.
--   3. Platform-wide Lookup Key-Value engine (platform_lookup_keys &
--      platform_lookup_values) so every dropdown in Platform Owner UI is
--      database-driven.
-- ============================================================================

BEGIN;

-- 1. Legal Agreements & Versions
CREATE TABLE IF NOT EXISTS public.school_agreements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code TEXT NOT NULL UNIQUE,
    agreement_type TEXT NOT NULL CHECK (agreement_type IN ('msa_saas', 'privacy_policy', 'dpa', 'children_data_notice', 'acceptable_use')),
    title TEXT NOT NULL,
    summary TEXT,
    is_mandatory BOOLEAN NOT NULL DEFAULT TRUE,
    requires_reacceptance_on_major BOOLEAN NOT NULL DEFAULT TRUE,
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('draft', 'active', 'archived')),
    created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.agreement_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    agreement_id UUID NOT NULL REFERENCES public.school_agreements(id) ON DELETE CASCADE,
    version_number TEXT NOT NULL,
    content_markdown TEXT NOT NULL,
    effective_from TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    jurisdiction TEXT NOT NULL DEFAULT 'India (DPDP Act 2023)',
    is_current BOOLEAN NOT NULL DEFAULT FALSE,
    published_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (agreement_id, version_number)
);

CREATE TABLE IF NOT EXISTS public.agreement_acceptances (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    agreement_id UUID NOT NULL REFERENCES public.school_agreements(id) ON DELETE CASCADE,
    version_id UUID NOT NULL REFERENCES public.agreement_versions(id) ON DELETE CASCADE,
    accepted_by_user_id UUID,
    accepted_by_name TEXT NOT NULL,
    accepted_by_email TEXT NOT NULL,
    accepted_by_role TEXT,
    ip_address TEXT,
    user_agent TEXT,
    consent_metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    accepted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (school_id, version_id)
);

CREATE INDEX IF NOT EXISTS idx_agreement_acceptances_school
    ON public.agreement_acceptances(school_id, accepted_at DESC);

-- Seed baseline SaaS Legal Agreements & Versions
INSERT INTO public.school_agreements (code, agreement_type, title, summary, is_mandatory, status)
VALUES
    ('SAAS_MSA', 'msa_saas', 'SaaS Master Subscription Agreement', 'Commercial terms, service levels, and authorized platform support access disclosures.', TRUE, 'active'),
    ('PRIVACY_POLICY', 'privacy_policy', 'Platform Privacy Policy & Notice', 'Discloses data collection, processing purposes, and grievance contact under India DPDP.', TRUE, 'active'),
    ('DPDP_DPA', 'dpa', 'Data Processing Addendum (DPDP)', 'Defines School as Data Fiduciary and EduSHAMIIT Platform as Data Processor with security safeguards.', TRUE, 'active'),
    ('CHILDREN_DATA_ADDENDUM', 'children_data_notice', 'Children Personal Data Safeguards Notice', 'Verifiable parental consent and prohibition on behavioral tracking/profiling of minors.', TRUE, 'active')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.agreement_versions (agreement_id, version_number, content_markdown, is_current)
SELECT id, '1.0.0',
    '# ' || title || E'\n\nEffective Jurisdiction: India (Digital Personal Data Protection Act, 2023).\n\n1. **Roles**: The subscribing School acts as the Data Fiduciary for student, parent, and staff records. EduSHAMIIT acts as the Data Processor.\n2. **Authorized Support Access**: Platform support staff may access tenant data strictly through time-bound, permission-scoped, logged Support Sessions upon legitimate troubleshooting requests.\n3. **Children Data Protection**: No behavioral advertising, profiling, or tracking is performed on student accounts.\n4. **Retention & Erasure**: Data deletion requests respect statutory retention requirements.',
    TRUE
FROM public.school_agreements sa
WHERE NOT EXISTS (SELECT 1 FROM public.agreement_versions av WHERE av.agreement_id = sa.id);

-- 2. DPDP Data Rights Requests (Access / Correction) & Deletion Requests
CREATE TABLE IF NOT EXISTS public.data_access_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    request_code TEXT NOT NULL UNIQUE,
    school_id UUID REFERENCES public.schools(id) ON DELETE SET NULL,
    subject_user_id UUID,
    subject_email TEXT NOT NULL,
    subject_type TEXT NOT NULL DEFAULT 'parent_guardian' CHECK (subject_type IN ('student', 'parent_guardian', 'teacher', 'staff', 'school_admin')),
    request_type TEXT NOT NULL CHECK (request_type IN ('access', 'correction', 'portability', 'consent_withdrawal')),
    status TEXT NOT NULL DEFAULT 'submitted' CHECK (status IN ('submitted', 'verifying', 'in_progress', 'completed', 'rejected')),
    description TEXT NOT NULL,
    guardian_verification_status TEXT DEFAULT 'not_required',
    due_at TIMESTAMPTZ NOT NULL DEFAULT (NOW() + INTERVAL '30 days'),
    resolution_notes TEXT,
    export_file_path TEXT,
    handled_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    completed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.data_deletion_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    request_code TEXT NOT NULL UNIQUE,
    school_id UUID REFERENCES public.schools(id) ON DELETE SET NULL,
    target_scope TEXT NOT NULL DEFAULT 'user' CHECK (target_scope IN ('user', 'school_tenant', 'module_records')),
    target_user_id UUID,
    target_email TEXT,
    requester_name TEXT NOT NULL,
    requester_email TEXT NOT NULL,
    reason TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending_review' CHECK (
        status IN ('pending_review', 'dependency_checked', 'legal_hold', 'approved', 'executing', 'completed', 'rejected')
    ),
    dependency_report JSONB NOT NULL DEFAULT '{}'::jsonb,
    legal_retention_exception BOOLEAN NOT NULL DEFAULT FALSE,
    legal_hold_reason TEXT,
    approved_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    executed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 3. Data Retention Policies & Breach Incident Tracking
CREATE TABLE IF NOT EXISTS public.data_retention_policies (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    policy_code TEXT NOT NULL UNIQUE,
    data_category TEXT NOT NULL,
    retention_days INT NOT NULL CHECK (retention_days >= 1),
    post_expiry_action TEXT NOT NULL DEFAULT 'anonymize' CHECK (post_expiry_action IN ('anonymize', 'archive', 'hard_delete')),
    legal_basis TEXT NOT NULL,
    applies_to_minors BOOLEAN NOT NULL DEFAULT FALSE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    updated_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.data_retention_policies (policy_code, data_category, retention_days, post_expiry_action, legal_basis, applies_to_minors)
VALUES
    ('RET_AUDIT_LOGS', 'Platform & Security Audit Logs', 730, 'archive', 'Security & statutory audit compliance', FALSE),
    ('RET_FINANCIAL_INVOICES', 'Invoices, Fee Ledgers & Tax Records', 2920, 'archive', 'Indian tax & accounting statute (8 years)', FALSE),
    ('RET_STUDENT_RECORDS', 'Inactive Student Academic Records', 1825, 'anonymize', 'School educational transcript obligations & DPDP', TRUE),
    ('RET_SUPPORT_SESSIONS', 'Support Session Event Transcripts', 365, 'archive', 'Security governance & SLA accountability', FALSE)
ON CONFLICT (policy_code) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.data_breach_incidents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    incident_code TEXT NOT NULL UNIQUE,
    title TEXT NOT NULL,
    severity TEXT NOT NULL DEFAULT 'medium' CHECK (severity IN ('low', 'medium', 'high', 'critical')),
    status TEXT NOT NULL DEFAULT 'investigating' CHECK (status IN ('investigating', 'contained', 'notified_board', 'notified_principals', 'resolved', 'closed')),
    affected_school_ids UUID[] NOT NULL DEFAULT ARRAY[]::uuid[],
    affected_records_estimate INT NOT NULL DEFAULT 0,
    includes_children_data BOOLEAN NOT NULL DEFAULT FALSE,
    summary TEXT NOT NULL,
    containment_actions TEXT,
    dpdp_board_notified_at TIMESTAMPTZ,
    principals_notified_at TIMESTAMPTZ,
    reported_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    assigned_to UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    detected_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    resolved_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 4. Storage Usage, Backup Records & Per-School Usage Metrics
CREATE TABLE IF NOT EXISTS public.school_storage_usage (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL UNIQUE REFERENCES public.schools(id) ON DELETE CASCADE,
    files_count BIGINT NOT NULL DEFAULT 0,
    file_storage_mb NUMERIC(12,2) NOT NULL DEFAULT 0.00,
    db_rows_estimate BIGINT NOT NULL DEFAULT 0,
    db_size_mb NUMERIC(12,2) NOT NULL DEFAULT 0.00,
    quota_mb NUMERIC(12,2) NOT NULL DEFAULT 5120.00,
    last_calculated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.backup_records (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    backup_code TEXT NOT NULL UNIQUE,
    scope TEXT NOT NULL DEFAULT 'full_platform' CHECK (scope IN ('full_platform', 'single_school', 'schema_only')),
    school_id UUID REFERENCES public.schools(id) ON DELETE SET NULL,
    backup_type TEXT NOT NULL DEFAULT 'automated' CHECK (backup_type IN ('automated', 'manual', 'pre_migration')),
    status TEXT NOT NULL DEFAULT 'completed' CHECK (status IN ('queued', 'running', 'completed', 'failed', 'verified')),
    size_mb NUMERIC(12,2) NOT NULL DEFAULT 0.00,
    storage_location TEXT,
    checksum_sha256 TEXT,
    retention_until TIMESTAMPTZ NOT NULL DEFAULT (NOW() + INTERVAL '30 days'),
    triggered_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ,
    notes TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.school_usage_metrics (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    metric_date DATE NOT NULL DEFAULT CURRENT_DATE,
    active_users INT NOT NULL DEFAULT 0,
    students_count INT NOT NULL DEFAULT 0,
    teachers_count INT NOT NULL DEFAULT 0,
    parents_count INT NOT NULL DEFAULT 0,
    api_calls_count BIGINT NOT NULL DEFAULT 0,
    storage_used_mb NUMERIC(12,2) NOT NULL DEFAULT 0.00,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (school_id, metric_date)
);

-- 5. Platform Lookup Key-Value Tables (Database-driven Dropdowns)
CREATE TABLE IF NOT EXISTS public.platform_lookup_keys (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    key_code TEXT NOT NULL UNIQUE,
    key_name TEXT NOT NULL,
    description TEXT,
    is_system BOOLEAN NOT NULL DEFAULT TRUE,
    status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'INACTIVE')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_lookup_values (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    lookup_key_id UUID NOT NULL REFERENCES public.platform_lookup_keys(id) ON DELETE CASCADE,
    value_code TEXT NOT NULL,
    value_name TEXT NOT NULL,
    description TEXT,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    sort_order INT NOT NULL DEFAULT 10,
    status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'INACTIVE')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (lookup_key_id, value_code)
);

CREATE INDEX IF NOT EXISTS idx_platform_lookup_values_key
    ON public.platform_lookup_values(lookup_key_id, status, sort_order);

-- Seed Platform Lookup Keys & Values for every UI dropdown & filter
INSERT INTO public.platform_lookup_keys (key_code, key_name, description) VALUES
    ('SCHOOL_STATUS', 'School Tenant Status', 'Lifecycle status options for school tenants'),
    ('SUBSCRIPTION_STATUS', 'Subscription Status', 'SaaS subscription lifecycle states'),
    ('BILLING_CYCLE', 'Billing Cycle', 'Billing frequency options'),
    ('SUSPENSION_REASON', 'School Suspension Reason', 'Standardized reasons when suspending a school'),
    ('SUPPORT_REASON', 'Support Session Reason', 'Legitimate support access reason presets'),
    ('TICKET_CATEGORY', 'Support Ticket Category', 'Categories for school support tickets'),
    ('TICKET_PRIORITY', 'Support Ticket Priority', 'Priority levels for support tickets'),
    ('TICKET_STATUS', 'Support Ticket Status', 'Workflow statuses for support tickets'),
    ('AGREEMENT_TYPE', 'Legal Agreement Type', 'Types of SaaS & DPDP legal agreements'),
    ('DPDP_REQUEST_TYPE', 'DPDP Data Rights Type', 'Types of data principal rights requests'),
    ('DPDP_REQUEST_STATUS', 'DPDP Request Status', 'Workflow statuses for data access/deletion requests'),
    ('BREACH_SEVERITY', 'Breach Incident Severity', 'Severity scale for data breach incidents'),
    ('NOTIFICATION_CHANNEL', 'Notification Channel', 'Delivery channels for platform announcements'),
    ('NOTIFICATION_CATEGORY', 'Notification Category', 'Types of platform notifications'),
    ('BACKUP_STATUS', 'Backup Status', 'Statuses for platform & school backups'),
    ('INSTITUTE_BOARD', 'Education Board / Type', 'Affiliated school board or institute type')
ON CONFLICT (key_code) DO NOTHING;

DO $$
DECLARE
    v_key_id UUID;
BEGIN
    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'SCHOOL_STATUS';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'active', 'Active', 1),
        (v_key_id, 'trial', 'Trial', 2),
        (v_key_id, 'grace_period', 'Grace Period', 3),
        (v_key_id, 'suspended', 'Suspended', 4),
        (v_key_id, 'inactive', 'Inactive', 5),
        (v_key_id, 'expired', 'Expired', 6)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'SUBSCRIPTION_STATUS';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'trial', 'Trial', 1),
        (v_key_id, 'active', 'Active', 2),
        (v_key_id, 'grace_period', 'Grace Period', 3),
        (v_key_id, 'expired', 'Expired', 4),
        (v_key_id, 'suspended', 'Suspended', 5),
        (v_key_id, 'cancelled', 'Cancelled', 6)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'BILLING_CYCLE';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'monthly', 'Monthly', 1),
        (v_key_id, 'yearly', 'Yearly', 2),
        (v_key_id, 'trial', 'Free Trial', 3),
        (v_key_id, 'custom', 'Custom Contract', 4)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'SUSPENSION_REASON';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'NON_PAYMENT', 'Subscription Non-Payment', 1),
        (v_key_id, 'TRIAL_EXPIRED', 'Trial Period Expired', 2),
        (v_key_id, 'SECURITY_RISK', 'Security / Abuse Investigation', 3),
        (v_key_id, 'TENANT_REQUEST', 'Requested by School Authority', 4),
        (v_key_id, 'COMPLIANCE_HOLD', 'Legal / Compliance Hold', 5)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'SUPPORT_REASON';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'TICKET_DIAGNOSIS', 'Investigating School Support Ticket', 1),
        (v_key_id, 'ATTENDANCE_SYNC_ISSUE', 'Troubleshooting Attendance / Biometric Sync', 2),
        (v_key_id, 'FEE_RECONCILIATION', 'Resolving Fee / Payment Gateway Issue', 3),
        (v_key_id, 'CONFIG_ASSISTANCE', 'Assisting School Admin with Configuration', 4),
        (v_key_id, 'EXAM_EMERGENCY', 'Urgent Live Exam / Result Issue', 5)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'TICKET_CATEGORY';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'Billing & Subscription', 'Billing & Subscription', 1),
        (v_key_id, 'Technical Bug', 'Technical Bug', 2),
        (v_key_id, 'RBAC & Access', 'RBAC & Access', 3),
        (v_key_id, 'Exam & Results', 'Exam & Results', 4),
        (v_key_id, 'Attendance & IoT', 'Attendance & IoT', 5),
        (v_key_id, 'Data & Compliance', 'Data & Compliance', 6)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'TICKET_PRIORITY';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'Low', 'Low', 1),
        (v_key_id, 'Medium', 'Medium', 2),
        (v_key_id, 'High', 'High', 3),
        (v_key_id, 'Critical', 'Critical', 4)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'TICKET_STATUS';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'Open', 'Open', 1),
        (v_key_id, 'In Progress', 'In Progress', 2),
        (v_key_id, 'Pending User', 'Pending School Response', 3),
        (v_key_id, 'Escalated', 'Escalated', 4),
        (v_key_id, 'Resolved', 'Resolved', 5),
        (v_key_id, 'Closed', 'Closed', 6)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'AGREEMENT_TYPE';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'msa_saas', 'SaaS Master Subscription Agreement', 1),
        (v_key_id, 'privacy_policy', 'Privacy Policy', 2),
        (v_key_id, 'dpa', 'Data Processing Addendum (DPDP)', 3),
        (v_key_id, 'children_data_notice', 'Children Data Safeguards Notice', 4),
        (v_key_id, 'acceptable_use', 'Acceptable Use Policy', 5)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'DPDP_REQUEST_TYPE';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'access', 'Data Access Summary', 1),
        (v_key_id, 'correction', 'Data Correction', 2),
        (v_key_id, 'portability', 'Data Export / Portability', 3),
        (v_key_id, 'consent_withdrawal', 'Consent Withdrawal', 4)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'DPDP_REQUEST_STATUS';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'submitted', 'Submitted', 1),
        (v_key_id, 'verifying', 'Verifying Identity / Guardian', 2),
        (v_key_id, 'in_progress', 'In Progress', 3),
        (v_key_id, 'completed', 'Completed', 4),
        (v_key_id, 'rejected', 'Rejected', 5)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'BREACH_SEVERITY';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'low', 'Low', 1),
        (v_key_id, 'medium', 'Medium', 2),
        (v_key_id, 'high', 'High', 3),
        (v_key_id, 'critical', 'Critical', 4)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'NOTIFICATION_CHANNEL';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'in_app', 'In-App Banner / Inbox', 1),
        (v_key_id, 'email', 'Email', 2),
        (v_key_id, 'sms', 'SMS', 3)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'NOTIFICATION_CATEGORY';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'announcement', 'Platform Announcement', 1),
        (v_key_id, 'maintenance', 'Scheduled Maintenance', 2),
        (v_key_id, 'subscription', 'Subscription Reminder', 3),
        (v_key_id, 'security', 'Security Alert', 4)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'BACKUP_STATUS';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'queued', 'Queued', 1),
        (v_key_id, 'running', 'Running', 2),
        (v_key_id, 'completed', 'Completed', 3),
        (v_key_id, 'verified', 'Verified', 4),
        (v_key_id, 'failed', 'Failed', 5)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;

    SELECT id INTO v_key_id FROM public.platform_lookup_keys WHERE key_code = 'INSTITUTE_BOARD';
    INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order) VALUES
        (v_key_id, 'CBSE', 'CBSE', 1),
        (v_key_id, 'ICSE', 'ICSE / ISC', 2),
        (v_key_id, 'STATE_BOARD', 'State Board', 3),
        (v_key_id, 'IB', 'International Baccalaureate (IB)', 4),
        (v_key_id, 'CAMBRIDGE', 'Cambridge (IGCSE)', 5),
        (v_key_id, 'UNIVERSITY', 'University / Higher Ed', 6)
    ON CONFLICT (lookup_key_id, value_code) DO NOTHING;
END $$;

COMMIT;
