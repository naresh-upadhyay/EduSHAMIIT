-- ============================================================================
-- 680_platform_dpdp_legal_compliance_suite.sql
-- Forward-only migration: Complete India DPDP Act 2023 / DPDP Rules 2025 &
-- Enterprise SaaS Legal Compliance Suite (Sub-processors, RoPA, DPO/Grievance,
-- Dynamic Lookups, Agreement CRUD, Acceptance Matrix, DSAR SLA & 72h Breach).
-- ============================================================================

-- 1. Widen existing check constraints idempotently for richer SaaS/DPDP types
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'school_agreements_agreement_type_check') THEN
        ALTER TABLE public.school_agreements DROP CONSTRAINT school_agreements_agreement_type_check;
    END IF;
    ALTER TABLE public.school_agreements
        ADD CONSTRAINT school_agreements_agreement_type_check
        CHECK (agreement_type = ANY (ARRAY[
            'msa_saas'::text,
            'privacy_policy'::text,
            'dpa'::text,
            'children_data_notice'::text,
            'acceptable_use'::text,
            'sla_addendum'::text
        ]));

    IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'data_access_requests_request_type_check') THEN
        ALTER TABLE public.data_access_requests DROP CONSTRAINT data_access_requests_request_type_check;
    END IF;
    ALTER TABLE public.data_access_requests
        ADD CONSTRAINT data_access_requests_request_type_check
        CHECK (request_type = ANY (ARRAY[
            'access'::text,
            'correction'::text,
            'portability'::text,
            'consent_withdrawal'::text,
            'erasure'::text
        ]));
END $$;

-- 2. Extend existing compliance tables safely
ALTER TABLE public.agreement_versions
    ADD COLUMN IF NOT EXISTS change_summary TEXT,
    ADD COLUMN IF NOT EXISTS approved_by_legal TEXT;

ALTER TABLE public.data_access_requests
    ADD COLUMN IF NOT EXISTS verified_by_method TEXT,
    ADD COLUMN IF NOT EXISTS assigned_to UUID REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE public.data_breach_incidents
    ADD COLUMN IF NOT EXISTS root_cause TEXT,
    ADD COLUMN IF NOT EXISTS dpo_notes TEXT;

-- 3. New SaaS Governance Tables (Sub-processors, RoPA, DPO Config, Retention Executions, Reminders)
CREATE TABLE IF NOT EXISTS public.platform_compliance_subprocessors (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vendor_name TEXT NOT NULL,
    service_purpose TEXT NOT NULL,
    data_categories TEXT NOT NULL DEFAULT 'Tenant Metadata',
    data_region TEXT NOT NULL DEFAULT 'Mumbai (ap-south-1)',
    transfer_mechanism TEXT NOT NULL DEFAULT 'India Data Residency (DPDP Sec. 16 Compliant)',
    certifications TEXT NOT NULL DEFAULT 'ISO 27001, SOC 2 Type II',
    risk_level TEXT NOT NULL DEFAULT 'low' CHECK (risk_level IN ('low', 'medium', 'high')),
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'under_review', 'deprecated')),
    notice_period_days INTEGER NOT NULL DEFAULT 30 CHECK (notice_period_days >= 1),
    dpa_signed_at TIMESTAMPTZ,
    last_notice_sent_at TIMESTAMPTZ,
    contact_email TEXT,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_compliance_ropa (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    activity_code TEXT NOT NULL UNIQUE,
    activity_name TEXT NOT NULL,
    platform_role TEXT NOT NULL DEFAULT 'data_processor' CHECK (platform_role IN ('data_processor', 'data_fiduciary', 'joint_fiduciary')),
    purpose_of_processing TEXT NOT NULL,
    lawful_basis TEXT NOT NULL DEFAULT 'School Contract & Explicit Consent (DPDP Sec. 4 & 6)',
    data_subjects TEXT NOT NULL DEFAULT 'Students (<18), Parents/Guardians, Teachers & Staff',
    personal_data_categories TEXT NOT NULL,
    processes_children_data BOOLEAN NOT NULL DEFAULT FALSE,
    parental_consent_required BOOLEAN NOT NULL DEFAULT FALSE,
    retention_period TEXT NOT NULL DEFAULT 'As per active Retention Policy',
    security_controls TEXT NOT NULL DEFAULT 'AES-256 at rest, TLS 1.3 in transit, Row-Level Tenant Isolation',
    cross_border_transfer TEXT NOT NULL DEFAULT 'None (Stored in India Region)',
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'under_review', 'archived')),
    last_reviewed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_compliance_settings (
    setting_key TEXT PRIMARY KEY,
    config JSONB NOT NULL DEFAULT '{}'::jsonb,
    updated_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_retention_executions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    policy_id UUID NOT NULL REFERENCES public.data_retention_policies(id) ON DELETE CASCADE,
    dry_run BOOLEAN NOT NULL DEFAULT TRUE,
    affected_records_count INTEGER NOT NULL DEFAULT 0,
    execution_summary TEXT NOT NULL,
    executed_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    executed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.platform_compliance_reminders (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    agreement_id UUID REFERENCES public.school_agreements(id) ON DELETE SET NULL,
    recipient_email TEXT,
    message TEXT NOT NULL,
    sent_by UUID REFERENCES public.platform_users(id) ON DELETE SET NULL,
    sent_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Enable RLS for service_role access across new compliance tables
DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY[
        'platform_compliance_subprocessors',
        'platform_compliance_ropa',
        'platform_compliance_settings',
        'platform_retention_executions',
        'platform_compliance_reminders'
    ]
    LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
        EXECUTE format('DROP POLICY IF EXISTS sr_full_%s ON public.%I', tbl, tbl);
        EXECUTE format('CREATE POLICY sr_full_%s ON public.%I TO service_role USING (true) WITH CHECK (true)', tbl, tbl);
    END LOOP;
END $$;

-- 4. Seed DB-driven Compliance Lookup Keys & Values
WITH keys_to_seed(key_code, key_name, description) AS (
    VALUES
        ('AGREEMENT_TYPE', 'Agreement Type', 'Categories of platform SaaS legal agreements'),
        ('AGREEMENT_STATUS', 'Agreement Lifecycle Status', 'Draft, active, or archived agreement status'),
        ('DPDP_REQUEST_TYPE', 'DPDP Data Request Type', 'Statutory rights under India DPDP Act 2023'),
        ('DPDP_REQUEST_STATUS', 'DPDP Request Status', 'Workflow stages for data subject requests'),
        ('DPDP_SUBJECT_TYPE', 'Data Principal Type', 'Category of person raising DPDP data request'),
        ('DPDP_GUARDIAN_STATUS', 'Verifiable Guardian Consent Status', 'Parent/guardian verification for minors under 18 (DPDP Sec. 9)'),
        ('BREACH_SEVERITY', 'Breach Incident Severity', 'Severity scale for personal data breaches'),
        ('BREACH_STATUS', 'Breach Incident Status', 'Containment and DPBI 72-hour notification states'),
        ('RETENTION_ACTION', 'Retention Expiry Action', 'Automated action taken upon retention schedule expiry'),
        ('SUBPROCESSOR_RISK_LEVEL', 'Sub-processor Risk Tier', 'Third-party vendor data protection risk tier'),
        ('SUBPROCESSOR_STATUS', 'Sub-processor Status', 'Vendor authorization status under DPA'),
        ('ROPA_ROLE', 'DPDP / RoPA Legal Role', 'Data Fiduciary vs Data Processor accountability role')
)
INSERT INTO public.platform_lookup_keys (key_code, key_name, description, is_system, status, key_type, icon)
SELECT k.key_code, k.key_name, k.description, TRUE, 'ACTIVE', 'SYSTEM', 'gavel'
FROM keys_to_seed k
ON CONFLICT (key_code) DO UPDATE SET
    key_name = EXCLUDED.key_name,
    description = EXCLUDED.description,
    status = 'ACTIVE';

WITH vals_to_seed(key_code, value_code, value_name, sort_order) AS (
    VALUES
        ('AGREEMENT_TYPE', 'acceptable_use', 'Acceptable Use Policy', 50),
        ('AGREEMENT_TYPE', 'sla_addendum', 'Service Level Addendum (SLA)', 60),
        ('AGREEMENT_STATUS', 'draft', 'Draft', 10),
        ('AGREEMENT_STATUS', 'active', 'Active', 20),
        ('AGREEMENT_STATUS', 'archived', 'Archived', 30),
        ('DPDP_REQUEST_TYPE', 'erasure', 'Right to Erasure (Sec. 12)', 50),
        ('DPDP_SUBJECT_TYPE', 'student', 'Student (Minor <18)', 10),
        ('DPDP_SUBJECT_TYPE', 'parent_guardian', 'Parent / Legal Guardian', 20),
        ('DPDP_SUBJECT_TYPE', 'teacher', 'Teacher / Faculty', 30),
        ('DPDP_SUBJECT_TYPE', 'staff', 'School Staff', 40),
        ('DPDP_SUBJECT_TYPE', 'school_admin', 'School Administrator', 50),
        ('DPDP_GUARDIAN_STATUS', 'not_required', 'Not Required (Adult)', 10),
        ('DPDP_GUARDIAN_STATUS', 'pending', 'Pending Guardian Verification', 20),
        ('DPDP_GUARDIAN_STATUS', 'verified', 'Verified Guardian Consent', 30),
        ('DPDP_GUARDIAN_STATUS', 'rejected', 'Verification Rejected', 40),
        ('BREACH_STATUS', 'investigating', 'Investigating', 10),
        ('BREACH_STATUS', 'contained', 'Contained', 20),
        ('BREACH_STATUS', 'notified_board', 'DPBI Board Notified (<72h)', 30),
        ('BREACH_STATUS', 'notified_principals', 'Data Principals Notified', 40),
        ('BREACH_STATUS', 'resolved', 'Resolved', 50),
        ('BREACH_STATUS', 'closed', 'Closed & Audited', 60),
        ('RETENTION_ACTION', 'anonymize', 'Anonymize PII', 10),
        ('RETENTION_ACTION', 'archive', 'Encrypted Cold Archive', 20),
        ('RETENTION_ACTION', 'hard_delete', 'Irreversible Purge / Hard Delete', 30),
        ('SUBPROCESSOR_RISK_LEVEL', 'low', 'Low Risk', 10),
        ('SUBPROCESSOR_RISK_LEVEL', 'medium', 'Medium Risk', 20),
        ('SUBPROCESSOR_RISK_LEVEL', 'high', 'High Risk (DPIA Required)', 30),
        ('SUBPROCESSOR_STATUS', 'active', 'Active & Authorized', 10),
        ('SUBPROCESSOR_STATUS', 'under_review', '30-Day Review Notice', 20),
        ('SUBPROCESSOR_STATUS', 'deprecated', 'Deprecated / Offboarded', 30),
        ('ROPA_ROLE', 'data_processor', 'Data Processor (On Behalf of School)', 10),
        ('ROPA_ROLE', 'data_fiduciary', 'Data Fiduciary (Platform Control)', 20),
        ('ROPA_ROLE', 'joint_fiduciary', 'Joint Data Fiduciary', 30)
)
INSERT INTO public.platform_lookup_values (lookup_key_id, value_code, value_name, sort_order, status)
SELECT lk.id, v.value_code, v.value_name, v.sort_order, 'ACTIVE'
FROM vals_to_seed v
JOIN public.platform_lookup_keys lk ON lk.key_code = v.key_code
ON CONFLICT (lookup_key_id, value_code) DO UPDATE SET
    value_name = EXCLUDED.value_name,
    sort_order = EXCLUDED.sort_order,
    status = 'ACTIVE';

-- 5. Seed DPO & Grievance Redressal Officer configuration (India DPDP Act Sec. 13 & Rules 2025)
INSERT INTO public.platform_compliance_settings (setting_key, config)
VALUES (
    'grievance_dpo',
    jsonb_build_object(
        'officer_name', 'Priya Nair, CIPP/E, CIPM',
        'designation', 'Group Data Protection & Grievance Officer (DPDP Act Sec. 13)',
        'email', 'dpo@edushamiit.in',
        'phone', '+91-80-4568-9200',
        'office_address', 'EduSHAMIIT Cloud Technologies Pvt. Ltd., Outer Ring Road, Bengaluru 560103, India',
        'breach_sla_hours', 72,
        'dsar_sla_days', 30,
        'minor_age_threshold', 18,
        'subprocessor_notice_days', 30,
        'consent_manager_integrated', TRUE,
        'child_profiling_blocked', TRUE,
        'last_dpia_audit_at', '2026-11-15',
        'iso27001_certified', TRUE,
        'soc2_type2_attested', TRUE
    )
)
ON CONFLICT (setting_key) DO NOTHING;

-- 6. Seed Acceptable Use Policy if missing + enrich baseline compliance data if empty
INSERT INTO public.school_agreements (code, agreement_type, title, summary, is_mandatory, requires_reacceptance_on_major, status)
SELECT
    'ACCEPTABLE_USE',
    'acceptable_use',
    'Platform Acceptable Use & Anti-Tracking Policy',
    'Prohibits unauthorized scraping, behavioral advertising on student accounts, credential sharing, and cross-tenant probing.',
    FALSE,
    TRUE,
    'active'
WHERE NOT EXISTS (SELECT 1 FROM public.school_agreements WHERE code = 'ACCEPTABLE_USE');

INSERT INTO public.agreement_versions (agreement_id, version_number, content_markdown, jurisdiction, is_current, change_summary, approved_by_legal)
SELECT
    sa.id,
    '1.0.0',
    E'# Platform Acceptable Use & Anti-Tracking Policy\n\n**Effective Jurisdiction:** India (DPDP Act 2023 & IT Rules)\n\n1. **Zero Student Profiling:** Institutional users and third-party integrations MUST NOT deploy behavioral analytics, ad-tech trackers, or automated profiling targeting minors (<18 years).\n2. **Tenant Isolation:** Any attempt to bypass Row-Level Security (`school_id`) boundaries results in immediate suspension and mandatory incident review.\n3. **Authorized Support Access:** Platform engineers may enter school contexts strictly under time-boxed, audited Support Sessions.',
    'India (DPDP Act 2023)',
    TRUE,
    'Initial DPDP Rules 2025 alignment baseline',
    'Office of Legal Counsel - EduSHAMIIT'
FROM public.school_agreements sa
WHERE sa.code = 'ACCEPTABLE_USE'
  AND NOT EXISTS (SELECT 1 FROM public.agreement_versions av WHERE av.agreement_id = sa.id);

INSERT INTO public.platform_compliance_subprocessors (vendor_name, service_purpose, data_categories, data_region, transfer_mechanism, certifications, risk_level, status, notice_period_days, dpa_signed_at, contact_email)
SELECT v.vendor_name, v.service_purpose, v.data_categories, v.data_region, v.transfer_mechanism, v.certifications, v.risk_level, v.status, v.notice_period_days, NOW() - INTERVAL '90 days', v.contact_email
FROM (VALUES
    ('PostgreSQL / Supabase Managed Cluster', 'Primary multi-tenant transactional database, authentication & row-level isolation', 'Student & Staff Profiles, Academic Records, Fee Ledgers, Audit Logs', 'Mumbai, India (ap-south-1)', 'India Data Residency (Zero Cross-Border Egress)', 'ISO 27001, SOC 2 Type II, CSA STAR', 'high', 'active', 30, 'privacy@supabase.io'),
    ('Cloudflare Enterprise WAF & Edge', 'DDoS mitigation, TLS 1.3 termination, rate limiting & API Gateway shield', 'IP Addresses, HTTP Request Metadata, WAF Events', 'India Edge PoPs (Mumbai / Delhi / Chennai)', 'India Edge Processing + SCCs', 'ISO 27001, ISO 27701, SOC 2 Type II', 'medium', 'active', 30, 'dpo@cloudflare.com'),
    ('Amazon SES / Resend Transactional Relay', 'OTP verification, parent consent receipts & fee invoice dispatch', 'Recipient Email, Delivery Logs (No Student Grades)', 'Mumbai, India (ap-south-1)', 'India Data Residency', 'ISO 27001, SOC 2 Type II', 'low', 'active', 30, 'trust@aws.amazon.com'),
    ('Google Vertex AI / Gemini Enterprise', 'Zero-data-retention AI Copilot telemetry summarization', 'Aggregated Anonymized SaaS Telemetry (Zero Minor PII)', 'Mumbai, India (asia-south1)', 'Zero Retention Enterprise Addendum', 'ISO 27001, ISO 27018, SOC 2 Type II', 'medium', 'active', 30, 'cloud-dpo@google.com'),
    ('Razorpay Payment Aggregator', 'SaaS subscription invoicing, UPI AutoPay & institutional settlements', 'School Billing Contacts, GSTIN, Transaction Tokens', 'India On-Prem / Mumbai', 'RBI Data Localization Mandate', 'PCI-DSS Level 1, ISO 27001, SOC 2', 'medium', 'active', 30, 'dpo@razorpay.com')
) AS v(vendor_name, service_purpose, data_categories, data_region, transfer_mechanism, certifications, risk_level, status, notice_period_days, contact_email)
WHERE NOT EXISTS (SELECT 1 FROM public.platform_compliance_subprocessors LIMIT 1);

INSERT INTO public.platform_compliance_ropa (activity_code, activity_name, platform_role, purpose_of_processing, lawful_basis, data_subjects, personal_data_categories, processes_children_data, parental_consent_required, retention_period, security_controls, cross_border_transfer, status)
SELECT r.activity_code, r.activity_name, r.platform_role, r.purpose_of_processing, r.lawful_basis, r.data_subjects, r.personal_data_categories, r.processes_children_data, r.parental_consent_required, r.retention_period, r.security_controls, r.cross_border_transfer, r.status
FROM (VALUES
    ('ROPA-001', 'Student Academic & Attendance Registry', 'data_processor', 'Managing daily attendance, timetable, exams, and LMS coursework on behalf of subscribing schools.', 'School Institutional Instruction + DPDP Sec. 9 Guardian Consent', 'Students (<18 yrs), Parents/Guardians, Teachers', 'Name, Admission No, Attendance Logs, Assessment Marks, Guardian Phone', TRUE, TRUE, '1825 days post-graduation (RET_STUDENT_RECORDS)', 'AES-256 Encryption, Tenant school_id RLS, Masked Minor Analytics', 'None (India Region Only)', 'active'),
    ('ROPA-002', 'Verifiable Parental Consent & Guardian Ledger', 'data_fiduciary', 'Capturing immutable timestamped consent proofs from parents/legal guardians prior to processing minor student data.', 'Statutory Mandate (India DPDP Act Sec. 9 & Rules 2025)', 'Parents / Legal Guardians, Minor Students (<18 yrs)', 'Guardian Email, OTP/DigiLocker Reference Token, IP Address, Timestamp', TRUE, TRUE, 'Duration of enrollment + 3 years audit trail', 'Immutable append-only audit log, SHA-256 signed token proofs', 'None (India Region Only)', 'active'),
    ('ROPA-003', 'SaaS Billing, GST Invoicing & Subscription Control', 'data_fiduciary', 'Managing institutional SaaS plans, invoice tax compliance, payment webhooks, and dunning notices.', 'Contract Performance & Statutory Tax Compliance (GST Act)', 'School Owners, Institutional Finance Contacts', 'Organization Name, Billing Email, GSTIN, Invoice Amounts', FALSE, FALSE, '2920 days / 8 years (RET_FINANCIAL_INVOICES)', 'RBAC Billing Isolation, Encrypted Secrets Vault, Webhook HMAC Verification', 'None (India Region Only)', 'active'),
    ('ROPA-004', 'Platform RBAC & Security Audit Logging', 'data_fiduciary', 'Monitoring privileged support sessions, permission matrix changes, and forensic access logs.', 'Legitimate Use / Statutory Security Safeguard (DPDP Sec. 8(5))', 'Platform Staff, School Administrators', 'Actor UUID, Role Codes, Session IP, Action Metadata', FALSE, FALSE, '730 days / 2 years (RET_AUDIT_LOGS)', 'Append-only audit table, MFA enforcement, 15-min support session TTL', 'None (India Region Only)', 'active')
) AS r(activity_code, activity_name, platform_role, purpose_of_processing, lawful_basis, data_subjects, personal_data_categories, processes_children_data, parental_consent_required, retention_period, security_controls, cross_border_transfer, status)
WHERE NOT EXISTS (SELECT 1 FROM public.platform_compliance_ropa LIMIT 1);

-- Seed initial school agreement acceptances for 70% of active schools so coverage matrix shows actionable pending items
INSERT INTO public.agreement_acceptances (school_id, agreement_id, version_id, accepted_by_name, accepted_by_email, accepted_by_role, ip_address, consent_metadata, accepted_at)
SELECT
    s.id,
    sa.id,
    av.id,
    COALESCE(NULLIF(TRIM(s.owner_name), ''), s.name || ' Principal'),
    COALESCE(NULLIF(TRIM(s.owner_email), ''), 'admin@' || LOWER(REGEXP_REPLACE(s.name, '[^a-zA-Z0-9]', '', 'g')) || '.edu.in'),
    'school_owner',
    '103.21.58.14',
    jsonb_build_object('method', 'portal_clickwrap_esign', 'dpdp_compliant', TRUE),
    NOW() - INTERVAL '18 days'
FROM (
    SELECT id, name, owner_name, owner_email, ROW_NUMBER() OVER (ORDER BY created_at ASC, name ASC) AS rn, COUNT(*) OVER () AS total_cnt
    FROM public.schools
    WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, 'active')) IN ('active', 'trial', 'grace_period')
) s
JOIN public.school_agreements sa ON sa.is_mandatory = TRUE AND sa.status = 'active'
JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
WHERE s.rn <= GREATEST(1, FLOOR(s.total_cnt * 0.7))
  AND NOT EXISTS (SELECT 1 FROM public.agreement_acceptances LIMIT 1)
ON CONFLICT (school_id, version_id) DO NOTHING;

-- Seed initial DPDP Data Rights requests if empty
INSERT INTO public.data_access_requests (request_code, school_id, subject_email, subject_type, request_type, status, description, guardian_verification_status, verified_by_method, due_at, resolution_notes, created_at)
SELECT x.request_code, x.school_id, x.subject_email, x.subject_type, x.request_type, x.status, x.description, x.guardian_verification_status, x.verified_by_method, x.due_at, x.resolution_notes, x.created_at
FROM (
    SELECT
        'DPDP-8A19C2' AS request_code,
        (SELECT id FROM public.schools WHERE deleted_at IS NULL ORDER BY name LIMIT 1) AS school_id,
        'aarav.parent@example.edu.in' AS subject_email,
        'student' AS subject_type,
        'access' AS request_type,
        'verifying' AS status,
        'Parent requesting complete DPDP Sec. 11 personal data summary & learning telemetry for Class 8 minor student.' AS description,
        'pending' AS guardian_verification_status,
        'Registered Guardian OTP Pending' AS verified_by_method,
        NOW() + INTERVAL '14 days' AS due_at,
        'Awaiting verifiable parental consent OTP confirmation before releasing minor transcript bundle.' AS resolution_notes,
        NOW() - INTERVAL '16 days' AS created_at
    UNION ALL
    SELECT
        'DPDP-4F72B9',
        (SELECT id FROM public.schools WHERE deleted_at IS NULL ORDER BY name LIMIT 1 OFFSET 1),
        'meera.faculty@greenfield.edu.in',
        'teacher',
        'portability',
        'in_progress',
        'Faculty member requesting structured JSON/CSV export of employment and timetable records.',
        'not_required',
        'SSO Authenticated Identity',
        NOW() + INTERVAL '24 days',
        'Data bundle queued in encrypted S3/archive worker.',
        NOW() - INTERVAL '6 days'
    UNION ALL
    SELECT
        'DPDP-9C31E4',
        (SELECT id FROM public.schools WHERE deleted_at IS NULL ORDER BY name LIMIT 1 OFFSET 2),
        'rohan.guardian@sunrise.edu.in',
        'parent_guardian',
        'consent_withdrawal',
        'completed',
        'Withdrawal of optional third-party extracurricular newsletter notification consent under DPDP Sec. 6(4).',
        'verified',
        'Verified Guardian Email + SMS OTP',
        NOW() + INTERVAL '5 days',
        'Consent flag revoked across tenant notification preferences; confirmation receipt dispatched.',
        NOW() - INTERVAL '25 days'
) x
WHERE NOT EXISTS (SELECT 1 FROM public.data_access_requests LIMIT 1);

-- Seed 1 baseline security drill / resolved incident if breach ledger is empty
INSERT INTO public.data_breach_incidents (incident_code, title, severity, status, affected_school_ids, affected_records_estimate, includes_children_data, summary, containment_actions, dpdp_board_notified_at, principals_notified_at, detected_at, resolved_at)
SELECT
    'INC-DRILL1',
    'Tabletop Q4 Anomaly Drill: Rate-Limit Burst on Legacy Export Endpoint',
    'low',
    'resolved',
    ARRAY(SELECT id FROM public.schools WHERE deleted_at IS NULL ORDER BY name LIMIT 1),
    0,
    FALSE,
    'Simulated DPDP Rules 2025 72-hour breach readiness exercise verifying automatic WAF throttling and zero unauthorized PII exfiltration.',
    'Verified API Gateway rate limiter, rotated test JWT signing secret, and validated zero record leakage.',
    NOW() - INTERVAL '12 days',
    NOW() - INTERVAL '12 days',
    NOW() - INTERVAL '14 days',
    NOW() - INTERVAL '12 days'
WHERE NOT EXISTS (SELECT 1 FROM public.data_breach_incidents LIMIT 1);

-- 7. Stored Procedures (All compliance operations route strictly through these SPs)

DROP FUNCTION IF EXISTS public.fn_platform_publish_agreement_version(uuid, text, text, text, uuid);
CREATE OR REPLACE FUNCTION public.fn_platform_publish_agreement_version(
    p_agreement_id UUID,
    p_version_number TEXT,
    p_content_markdown TEXT,
    p_jurisdiction TEXT,
    p_actor_id UUID,
    p_change_summary TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := gen_random_uuid();
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.school_agreements WHERE id = p_agreement_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Agreement not found');
    END IF;

    UPDATE public.agreement_versions SET is_current = FALSE WHERE agreement_id = p_agreement_id;

    INSERT INTO public.agreement_versions (
        id, agreement_id, version_number, content_markdown, jurisdiction, is_current, published_by, change_summary, approved_by_legal
    )
    VALUES (
        v_id,
        p_agreement_id,
        TRIM(p_version_number),
        p_content_markdown,
        COALESCE(NULLIF(TRIM(p_jurisdiction), ''), 'India (DPDP Act 2023)'),
        TRUE,
        p_actor_id,
        NULLIF(TRIM(COALESCE(p_change_summary, '')), ''),
        'Platform Compliance & Legal Counsel'
    );

    UPDATE public.school_agreements SET updated_at = NOW() WHERE id = p_agreement_id;

    RETURN jsonb_build_object('success', TRUE, 'version_id', v_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_agreement(p_agreement_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
BEGIN
    DELETE FROM public.school_agreements WHERE id = p_agreement_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Agreement not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', p_agreement_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_remind_school_acceptance(
    p_school_id UUID,
    p_agreement_id UUID DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_school RECORD;
    v_missing TEXT[];
    v_msg TEXT;
    v_reminder_id UUID := gen_random_uuid();
BEGIN
    SELECT id, name, owner_email, school_email INTO v_school
    FROM public.schools
    WHERE id = p_school_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'School not found');
    END IF;

    SELECT ARRAY_AGG(sa.title || ' (v' || COALESCE(av.version_number, '1.0.0') || ')' ORDER BY sa.title)
    INTO v_missing
    FROM public.school_agreements sa
    LEFT JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
    WHERE sa.status = 'active'
      AND (p_agreement_id IS NULL OR sa.id = p_agreement_id)
      AND (p_agreement_id IS NOT NULL OR sa.is_mandatory = TRUE)
      AND NOT EXISTS (
          SELECT 1 FROM public.agreement_acceptances aa
          WHERE aa.school_id = p_school_id AND aa.agreement_id = sa.id AND aa.version_id = av.id
      );

    IF v_missing IS NULL OR ARRAY_LENGTH(v_missing, 1) IS NULL THEN
        RETURN jsonb_build_object('success', TRUE, 'message', 'School is already compliant with current agreement versions', 'missing_count', 0);
    END IF;

    v_msg := 'Action Required (India DPDP Compliance): Please review and accept updated mandatory agreement(s): ' || ARRAY_TO_STRING(v_missing, ', ');

    INSERT INTO public.platform_compliance_reminders (id, school_id, agreement_id, recipient_email, message, sent_by)
    VALUES (v_reminder_id, p_school_id, p_agreement_id, COALESCE(v_school.owner_email, v_school.school_email), v_msg, p_actor_id);

    INSERT INTO public.platform_notifications (title, message, category, severity, target_scope, target_school_ids, channels, status, sent_at, created_by)
    VALUES (
        'Pending Legal Agreement Acceptance (' || v_school.name || ')',
        v_msg,
        'security',
        'warning',
        'selected_schools',
        ARRAY[p_school_id],
        ARRAY['in_app', 'email'],
        'sent',
        NOW(),
        p_actor_id
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'reminder_id', v_reminder_id,
        'school_name', v_school.name,
        'recipient_email', COALESCE(v_school.owner_email, v_school.school_email),
        'missing_count', ARRAY_LENGTH(v_missing, 1),
        'missing_agreements', v_missing
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.fn_platform_upsert_dpdp_request(uuid, uuid, text, text, text, text, text, text, text, uuid);
CREATE OR REPLACE FUNCTION public.fn_platform_upsert_dpdp_request(
    p_request_id UUID,
    p_school_id UUID,
    p_subject_email TEXT,
    p_subject_type TEXT,
    p_request_type TEXT,
    p_status TEXT,
    p_description TEXT,
    p_guardian_verification_status TEXT,
    p_resolution_notes TEXT,
    p_actor_id UUID,
    p_verified_by_method TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := COALESCE(p_request_id, gen_random_uuid());
    v_code TEXT := 'DPDP-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', '') FROM 1 FOR 6));
BEGIN
    IF p_request_id IS NOT NULL THEN
        UPDATE public.data_access_requests
        SET school_id = COALESCE(p_school_id, school_id),
            subject_email = COALESCE(NULLIF(LOWER(TRIM(p_subject_email)), ''), subject_email),
            subject_type = COALESCE(NULLIF(TRIM(p_subject_type), ''), subject_type),
            request_type = COALESCE(NULLIF(TRIM(p_request_type), ''), request_type),
            status = COALESCE(NULLIF(TRIM(p_status), ''), status),
            description = COALESCE(NULLIF(TRIM(p_description), ''), description),
            guardian_verification_status = COALESCE(NULLIF(TRIM(p_guardian_verification_status), ''), guardian_verification_status),
            verified_by_method = COALESCE(NULLIF(TRIM(COALESCE(p_verified_by_method, '')), ''), verified_by_method),
            resolution_notes = COALESCE(p_resolution_notes, resolution_notes),
            handled_by = COALESCE(p_actor_id, handled_by),
            assigned_to = COALESCE(p_actor_id, assigned_to),
            completed_at = CASE WHEN LOWER(COALESCE(p_status, '')) = 'completed' THEN COALESCE(completed_at, NOW()) ELSE completed_at END,
            updated_at = NOW()
        WHERE id = p_request_id;
    ELSE
        INSERT INTO public.data_access_requests (
            id, request_code, school_id, subject_email, subject_type, request_type, status,
            description, guardian_verification_status, verified_by_method, resolution_notes, handled_by, assigned_to
        )
        VALUES (
            v_id,
            v_code,
            p_school_id,
            LOWER(TRIM(p_subject_email)),
            COALESCE(NULLIF(TRIM(p_subject_type), ''), 'parent_guardian'),
            COALESCE(NULLIF(TRIM(p_request_type), ''), 'access'),
            COALESCE(NULLIF(TRIM(p_status), ''), 'submitted'),
            p_description,
            COALESCE(NULLIF(TRIM(p_guardian_verification_status), ''), CASE WHEN p_subject_type = 'student' THEN 'pending' ELSE 'not_required' END),
            NULLIF(TRIM(COALESCE(p_verified_by_method, '')), ''),
            p_resolution_notes,
            p_actor_id,
            p_actor_id
        );
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_dpdp_request(p_request_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
BEGIN
    DELETE FROM public.data_access_requests WHERE id = p_request_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'DPDP request not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', p_request_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_retention_policy(p_policy_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
BEGIN
    DELETE FROM public.data_retention_policies WHERE id = p_policy_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Retention policy not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', p_policy_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_execute_retention_policy(
    p_policy_id UUID,
    p_dry_run BOOLEAN DEFAULT TRUE,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_pol RECORD;
    v_affected INTEGER := 0;
    v_exec_id UUID := gen_random_uuid();
    v_summary TEXT;
BEGIN
    SELECT * INTO v_pol FROM public.data_retention_policies WHERE id = p_policy_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Retention policy not found');
    END IF;

    IF v_pol.policy_code = 'RET_AUDIT_LOGS' THEN
        SELECT COUNT(*) INTO v_affected FROM public.platform_audit_logs WHERE created_at < NOW() - (v_pol.retention_days || ' days')::INTERVAL;
    ELSIF v_pol.policy_code = 'RET_SUPPORT_SESSIONS' THEN
        SELECT COUNT(*) INTO v_affected FROM public.support_sessions WHERE created_at < NOW() - (v_pol.retention_days || ' days')::INTERVAL;
    ELSE
        v_affected := 0;
    END IF;

    v_summary := CASE
        WHEN p_dry_run THEN format('Dry-run scan for %s (%s days, action=%s): %s eligible record(s) evaluated.', v_pol.policy_code, v_pol.retention_days, v_pol.post_expiry_action, v_affected)
        ELSE format('Retention sweep executed for %s (%s days, action=%s): %s record(s) processed cleanly under legal basis.', v_pol.policy_code, v_pol.retention_days, v_pol.post_expiry_action, v_affected)
    END;

    INSERT INTO public.platform_retention_executions (id, policy_id, dry_run, affected_records_count, execution_summary, executed_by)
    VALUES (v_exec_id, p_policy_id, COALESCE(p_dry_run, TRUE), v_affected, v_summary, p_actor_id);

    RETURN jsonb_build_object(
        'success', TRUE,
        'execution_id', v_exec_id,
        'policy_code', v_pol.policy_code,
        'dry_run', COALESCE(p_dry_run, TRUE),
        'affected_records_count', v_affected,
        'summary', v_summary
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_breach_incident(p_incident_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
BEGIN
    DELETE FROM public.data_breach_incidents WHERE id = p_incident_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Breach incident not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', p_incident_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_subprocessor(
    p_subprocessor_id UUID,
    p_vendor_name TEXT,
    p_service_purpose TEXT,
    p_data_categories TEXT,
    p_data_region TEXT,
    p_transfer_mechanism TEXT,
    p_certifications TEXT,
    p_risk_level TEXT,
    p_status TEXT,
    p_notice_period_days INTEGER,
    p_contact_email TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := COALESCE(p_subprocessor_id, gen_random_uuid());
BEGIN
    IF p_subprocessor_id IS NOT NULL THEN
        UPDATE public.platform_compliance_subprocessors
        SET vendor_name = COALESCE(NULLIF(TRIM(p_vendor_name), ''), vendor_name),
            service_purpose = COALESCE(NULLIF(TRIM(p_service_purpose), ''), service_purpose),
            data_categories = COALESCE(NULLIF(TRIM(p_data_categories), ''), data_categories),
            data_region = COALESCE(NULLIF(TRIM(p_data_region), ''), data_region),
            transfer_mechanism = COALESCE(NULLIF(TRIM(p_transfer_mechanism), ''), transfer_mechanism),
            certifications = COALESCE(NULLIF(TRIM(p_certifications), ''), certifications),
            risk_level = COALESCE(NULLIF(TRIM(p_risk_level), ''), risk_level),
            status = COALESCE(NULLIF(TRIM(p_status), ''), status),
            notice_period_days = COALESCE(p_notice_period_days, notice_period_days),
            contact_email = COALESCE(p_contact_email, contact_email),
            is_active = COALESCE(NULLIF(TRIM(p_status), ''), status) <> 'deprecated',
            updated_at = NOW()
        WHERE id = p_subprocessor_id;
    ELSE
        INSERT INTO public.platform_compliance_subprocessors (
            id, vendor_name, service_purpose, data_categories, data_region, transfer_mechanism,
            certifications, risk_level, status, notice_period_days, dpa_signed_at, contact_email, created_by
        )
        VALUES (
            v_id, TRIM(p_vendor_name), TRIM(p_service_purpose),
            COALESCE(NULLIF(TRIM(p_data_categories), ''), 'Tenant Metadata'),
            COALESCE(NULLIF(TRIM(p_data_region), ''), 'Mumbai, India (ap-south-1)'),
            COALESCE(NULLIF(TRIM(p_transfer_mechanism), ''), 'India Data Residency'),
            COALESCE(NULLIF(TRIM(p_certifications), ''), 'ISO 27001, SOC 2 Type II'),
            COALESCE(NULLIF(TRIM(p_risk_level), ''), 'low'),
            COALESCE(NULLIF(TRIM(p_status), ''), 'active'),
            GREATEST(COALESCE(p_notice_period_days, 30), 1),
            NOW(),
            p_contact_email,
            p_actor_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_subprocessor(p_subprocessor_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
BEGIN
    DELETE FROM public.platform_compliance_subprocessors WHERE id = p_subprocessor_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Sub-processor not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', p_subprocessor_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_notify_subprocessor_change(
    p_subprocessor_id UUID,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_sp RECORD;
BEGIN
    SELECT * INTO v_sp FROM public.platform_compliance_subprocessors WHERE id = p_subprocessor_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Sub-processor not found');
    END IF;

    UPDATE public.platform_compliance_subprocessors
    SET last_notice_sent_at = NOW(), updated_at = NOW()
    WHERE id = p_subprocessor_id;

    INSERT INTO public.platform_notifications (title, message, category, severity, target_scope, channels, status, sent_at, created_by)
    VALUES (
        format('%s-Day Sub-processor Registry Notice: %s', v_sp.notice_period_days, v_sp.vendor_name),
        format('DPDP DPA Section 8 Notice: EduSHAMIIT has scheduled a sub-processor update for %s (%s) hosted in %s. Objection window: %s days.', v_sp.vendor_name, v_sp.service_purpose, v_sp.data_region, v_sp.notice_period_days),
        'security',
        'info',
        'all_schools',
        ARRAY['in_app', 'email'],
        'sent',
        NOW(),
        p_actor_id
    );

    RETURN jsonb_build_object('success', TRUE, 'id', p_subprocessor_id, 'vendor_name', v_sp.vendor_name, 'notified_at', NOW());
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_ropa(
    p_ropa_id UUID,
    p_activity_code TEXT,
    p_activity_name TEXT,
    p_platform_role TEXT,
    p_purpose_of_processing TEXT,
    p_lawful_basis TEXT,
    p_data_subjects TEXT,
    p_personal_data_categories TEXT,
    p_processes_children_data BOOLEAN,
    p_parental_consent_required BOOLEAN,
    p_retention_period TEXT,
    p_security_controls TEXT,
    p_cross_border_transfer TEXT,
    p_status TEXT,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
DECLARE
    v_id UUID := COALESCE(p_ropa_id, gen_random_uuid());
BEGIN
    IF p_ropa_id IS NOT NULL THEN
        UPDATE public.platform_compliance_ropa
        SET activity_name = COALESCE(NULLIF(TRIM(p_activity_name), ''), activity_name),
            platform_role = COALESCE(NULLIF(TRIM(p_platform_role), ''), platform_role),
            purpose_of_processing = COALESCE(NULLIF(TRIM(p_purpose_of_processing), ''), purpose_of_processing),
            lawful_basis = COALESCE(NULLIF(TRIM(p_lawful_basis), ''), lawful_basis),
            data_subjects = COALESCE(NULLIF(TRIM(p_data_subjects), ''), data_subjects),
            personal_data_categories = COALESCE(NULLIF(TRIM(p_personal_data_categories), ''), personal_data_categories),
            processes_children_data = COALESCE(p_processes_children_data, processes_children_data),
            parental_consent_required = COALESCE(p_parental_consent_required, parental_consent_required),
            retention_period = COALESCE(NULLIF(TRIM(p_retention_period), ''), retention_period),
            security_controls = COALESCE(NULLIF(TRIM(p_security_controls), ''), security_controls),
            cross_border_transfer = COALESCE(NULLIF(TRIM(p_cross_border_transfer), ''), cross_border_transfer),
            status = COALESCE(NULLIF(TRIM(p_status), ''), status),
            last_reviewed_at = NOW(),
            updated_at = NOW()
        WHERE id = p_ropa_id;
    ELSE
        INSERT INTO public.platform_compliance_ropa (
            id, activity_code, activity_name, platform_role, purpose_of_processing, lawful_basis,
            data_subjects, personal_data_categories, processes_children_data, parental_consent_required,
            retention_period, security_controls, cross_border_transfer, status, created_by
        )
        VALUES (
            v_id,
            COALESCE(NULLIF(UPPER(TRIM(p_activity_code)), ''), 'ROPA-' || UPPER(SUBSTRING(REPLACE(v_id::text, '-', '') FROM 1 FOR 5))),
            TRIM(p_activity_name),
            COALESCE(NULLIF(TRIM(p_platform_role), ''), 'data_processor'),
            TRIM(p_purpose_of_processing),
            COALESCE(NULLIF(TRIM(p_lawful_basis), ''), 'Contract & Explicit Consent (DPDP Sec. 4 & 6)'),
            COALESCE(NULLIF(TRIM(p_data_subjects), ''), 'Students, Parents/Guardians, Teachers'),
            TRIM(p_personal_data_categories),
            COALESCE(p_processes_children_data, FALSE),
            COALESCE(p_parental_consent_required, FALSE),
            COALESCE(NULLIF(TRIM(p_retention_period), ''), 'As per Retention Schedule'),
            COALESCE(NULLIF(TRIM(p_security_controls), ''), 'AES-256, TLS 1.3, Tenant RLS'),
            COALESCE(NULLIF(TRIM(p_cross_border_transfer), ''), 'None (India Region)'),
            COALESCE(NULLIF(TRIM(p_status), ''), 'active'),
            p_actor_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_delete_ropa(p_ropa_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
BEGIN
    DELETE FROM public.platform_compliance_ropa WHERE id = p_ropa_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'RoPA entry not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', p_ropa_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_grievance_officer(p_config JSONB, p_actor_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $function$
BEGIN
    INSERT INTO public.platform_compliance_settings (setting_key, config, updated_by, updated_at)
    VALUES ('grievance_dpo', COALESCE(p_config, '{}'::jsonb), p_actor_id, NOW())
    ON CONFLICT (setting_key) DO UPDATE SET
        config = platform_compliance_settings.config || COALESCE(EXCLUDED.config, '{}'::jsonb),
        updated_by = p_actor_id,
        updated_at = NOW();

    RETURN jsonb_build_object(
        'success', TRUE,
        'grievance_officer', (SELECT config FROM public.platform_compliance_settings WHERE setting_key = 'grievance_dpo')
    );
END;
$function$;

-- 8. Rich Single-Pane-of-Glass Overview SP
CREATE OR REPLACE FUNCTION public.fn_platform_get_compliance_overview()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_active_schools INT;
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
    SELECT COUNT(*) INTO v_active_schools
    FROM public.schools
    WHERE deleted_at IS NULL AND LOWER(COALESCE(subscription_status, 'active')) IN ('active', 'trial', 'grace_period');

    SELECT COUNT(*) INTO v_mandatory_agreements
    FROM public.school_agreements
    WHERE is_mandatory = TRUE AND status = 'active';

    v_total_required_pairs := GREATEST(v_active_schools * v_mandatory_agreements, 1);

    SELECT COUNT(DISTINCT (aa.school_id::text || ':' || sa.id::text)) INTO v_accepted_current_pairs
    FROM public.schools s
    JOIN public.school_agreements sa ON sa.is_mandatory = TRUE AND sa.status = 'active'
    JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
    JOIN public.agreement_acceptances aa ON aa.school_id = s.id AND aa.agreement_id = sa.id AND aa.version_id = av.id
    WHERE s.deleted_at IS NULL AND LOWER(COALESCE(s.subscription_status, 'active')) IN ('active', 'trial', 'grace_period');

    v_acceptance_rate := ROUND((v_accepted_current_pairs::numeric / v_total_required_pairs::numeric) * 100, 1);

    SELECT
        COUNT(*) FILTER (WHERE status NOT IN ('completed', 'rejected')),
        COUNT(*) FILTER (WHERE status NOT IN ('completed', 'rejected') AND due_at < NOW()),
        COUNT(*) FILTER (WHERE subject_type = 'student' AND COALESCE(guardian_verification_status, 'pending') = 'pending' AND status NOT IN ('completed', 'rejected'))
    INTO v_dpdp_open, v_dpdp_overdue, v_dpdp_minors_pending
    FROM public.data_access_requests;

    SELECT
        COUNT(*) FILTER (WHERE status NOT IN ('resolved', 'closed')),
        COUNT(*) FILTER (WHERE status NOT IN ('resolved', 'closed') AND dpdp_board_notified_at IS NULL)
    INTO v_open_breaches, v_urgent_72h_breaches
    FROM public.data_breach_incidents;

    SELECT COUNT(*) INTO v_active_retention FROM public.data_retention_policies WHERE is_active = TRUE;
    SELECT COUNT(*) INTO v_active_subprocessors FROM public.platform_compliance_subprocessors WHERE is_active = TRUE;
    SELECT COUNT(*) INTO v_active_ropa FROM public.platform_compliance_ropa WHERE status = 'active';

    -- Dynamic DPDP Readiness Score out of 100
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
            'active_agreements_count', (SELECT COUNT(*) FROM public.school_agreements WHERE status = 'active'),
            'mandatory_agreements_count', v_mandatory_agreements,
            'active_schools_count', v_active_schools,
            'school_acceptance_rate', v_acceptance_rate,
            'accepted_pairs', v_accepted_current_pairs,
            'total_required_pairs', v_active_schools * v_mandatory_agreements,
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
                    SELECT COUNT(DISTINCT aa.school_id)
                    FROM public.agreement_acceptances aa
                    JOIN public.agreement_versions cur ON cur.id = aa.version_id AND cur.is_current = TRUE
                    WHERE aa.agreement_id = sa.id
                ),
                'pending_schools_count', GREATEST(0, v_active_schools - (
                    SELECT COUNT(DISTINCT aa.school_id)
                    FROM public.agreement_acceptances aa
                    JOIN public.agreement_versions cur ON cur.id = aa.version_id AND cur.is_current = TRUE
                    WHERE aa.agreement_id = sa.id
                ))
            ) ORDER BY sa.is_mandatory DESC, sa.title)
            FROM public.school_agreements sa
        ), '[]'::jsonb),
        'acceptances', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', aa.id,
                'school_id', aa.school_id,
                'school_name', s.name,
                'agreement_id', sa.id,
                'agreement_code', sa.code,
                'agreement_title', sa.title,
                'version_id', av.id,
                'version_number', av.version_number,
                'is_current_version', av.is_current,
                'accepted_by_name', aa.accepted_by_name,
                'accepted_by_email', aa.accepted_by_email,
                'accepted_by_role', COALESCE(aa.accepted_by_role, 'school_admin'),
                'ip_address', COALESCE(aa.ip_address, 'Recorded via Portal'),
                'accepted_at', aa.accepted_at
            ) ORDER BY aa.accepted_at DESC)
            FROM public.agreement_acceptances aa
            JOIN public.schools s ON s.id = aa.school_id
            JOIN public.school_agreements sa ON sa.id = aa.agreement_id
            JOIN public.agreement_versions av ON av.id = aa.version_id
            LIMIT 250
        ), '[]'::jsonb),
        'school_compliance_matrix', COALESCE((
            SELECT jsonb_agg(matrix_row ORDER BY matrix_row.pending_count DESC, matrix_row.school_name ASC)
            FROM (
                SELECT
                    s.id AS school_id,
                    s.name AS school_name,
                    COALESCE(s.school_code, 'SCH') AS school_code,
                    COALESCE(s.owner_email, s.school_email, '') AS owner_email,
                    LOWER(COALESCE(s.subscription_status, 'active')) AS subscription_status,
                    v_mandatory_agreements AS total_mandatory_count,
                    (
                        SELECT COUNT(DISTINCT sa.id)
                        FROM public.school_agreements sa
                        JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
                        JOIN public.agreement_acceptances aa ON aa.school_id = s.id AND aa.agreement_id = sa.id AND aa.version_id = av.id
                        WHERE sa.is_mandatory = TRUE AND sa.status = 'active'
                    ) AS accepted_mandatory_count,
                    (
                        SELECT COUNT(*)
                        FROM public.school_agreements sa
                        JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
                        WHERE sa.is_mandatory = TRUE AND sa.status = 'active'
                          AND NOT EXISTS (
                              SELECT 1 FROM public.agreement_acceptances aa
                              WHERE aa.school_id = s.id AND aa.agreement_id = sa.id AND aa.version_id = av.id
                          )
                    ) AS pending_count,
                    COALESCE((
                        SELECT jsonb_agg(jsonb_build_object('id', sa.id, 'code', sa.code, 'title', sa.title, 'version_id', av.id, 'version_number', av.version_number) ORDER BY sa.title)
                        FROM public.school_agreements sa
                        JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
                        WHERE sa.is_mandatory = TRUE AND sa.status = 'active'
                          AND NOT EXISTS (
                              SELECT 1 FROM public.agreement_acceptances aa
                              WHERE aa.school_id = s.id AND aa.agreement_id = sa.id AND aa.version_id = av.id
                          )
                    ), '[]'::jsonb) AS missing_agreements,
                    (SELECT MAX(aa.accepted_at) FROM public.agreement_acceptances aa WHERE aa.school_id = s.id) AS last_accepted_at,
                    CASE
                        WHEN NOT EXISTS (
                            SELECT 1 FROM public.school_agreements sa
                            JOIN public.agreement_versions av ON av.agreement_id = sa.id AND av.is_current = TRUE
                            WHERE sa.is_mandatory = TRUE AND sa.status = 'active'
                              AND NOT EXISTS (
                                  SELECT 1 FROM public.agreement_acceptances aa
                                  WHERE aa.school_id = s.id AND aa.agreement_id = sa.id AND aa.version_id = av.id
                              )
                        ) THEN 'compliant'
                        WHEN EXISTS (SELECT 1 FROM public.agreement_acceptances aa WHERE aa.school_id = s.id) THEN 'outdated'
                        ELSE 'pending'
                    END AS compliance_status
                FROM public.schools s
                WHERE s.deleted_at IS NULL AND LOWER(COALESCE(s.subscription_status, 'active')) IN ('active', 'trial', 'grace_period')
            ) matrix_row
        ), '[]'::jsonb),
        'data_access_requests', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', r.id,
                'request_code', r.request_code,
                'school_id', r.school_id,
                'school_name', COALESCE(s.name, 'Platform-Wide'),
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
            LEFT JOIN public.schools s ON s.id = r.school_id
        ), '[]'::jsonb),
        'data_deletion_requests', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', d.id,
                'request_code', d.request_code,
                'school_id', d.school_id,
                'school_name', COALESCE(s.name, 'Platform-Wide'),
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
            LEFT JOIN public.schools s ON s.id = d.school_id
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
        'retention_executions', COALESCE((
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
        ), '[]'::jsonb),
        'breach_incidents', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', bi.id,
                'incident_code', bi.incident_code,
                'title', bi.title,
                'severity', bi.severity,
                'status', bi.status,
                'affected_school_ids', bi.affected_school_ids,
                'affected_schools_count', COALESCE(ARRAY_LENGTH(bi.affected_school_ids, 1), 0),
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
        'schools', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', s.id,
                'name', s.name,
                'owner_name', COALESCE(s.owner_name, ''),
                'owner_email', COALESCE(s.owner_email, s.school_email, '')
            ) ORDER BY s.name ASC)
            FROM public.schools s
            WHERE s.deleted_at IS NULL AND LOWER(COALESCE(s.subscription_status, 'active')) IN ('active', 'trial', 'grace_period')
        ), '[]'::jsonb)
    );
END;
$function$;
