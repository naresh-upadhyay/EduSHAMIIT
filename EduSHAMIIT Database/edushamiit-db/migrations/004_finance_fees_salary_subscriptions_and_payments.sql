-- ============================================================================
-- EduSHAMIIT Consolidated Baseline Migration
-- ============================================================================
SET statement_timeout = 0;
SET lock_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SET check_function_bodies = false;
SET search_path TO public, auth, extensions, storage;

-- Student Fees, Payroll, Subscriptions & Payment Bridge (49 tables)

CREATE TABLE public.fees (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    student_id uuid,
    fee_type text NOT NULL,
    amount numeric(10,2) NOT NULL,
    due_date date,
    fee_period text,
    status text DEFAULT 'pending'::text,
    academic_year text,
    created_at timestamp with time zone DEFAULT now(),
    amount_paid numeric(10,2) DEFAULT 0,
    discount numeric(10,2) DEFAULT 0,
    late_fine numeric(10,2) DEFAULT 0,
    currency text DEFAULT 'INR'::text NOT NULL,
    description text,
    paid_at timestamp with time zone,
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid
);

CREATE TABLE public.finance_budgets (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    academic_year text NOT NULL,
    department text NOT NULL,
    budget_type text DEFAULT 'Expense'::text NOT NULL,
    allocated_amount numeric(14,2) NOT NULL,
    alert_threshold_pct integer DEFAULT 85 NOT NULL,
    notes text,
    status text DEFAULT 'Active'::text NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT finance_budgets_alert_threshold_pct_check CHECK (((alert_threshold_pct >= 50) AND (alert_threshold_pct <= 100))),
    CONSTRAINT finance_budgets_allocated_amount_check CHECK ((allocated_amount >= (0)::numeric)),
    CONSTRAINT finance_budgets_budget_type_check CHECK ((budget_type = ANY (ARRAY['Expense'::text, 'Revenue'::text]))),
    CONSTRAINT finance_budgets_status_check CHECK ((status = ANY (ARRAY['Active'::text, 'Archived'::text])))
);

CREATE TABLE public.finance_manual_entries (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    entry_type text NOT NULL,
    category text NOT NULL,
    department text DEFAULT 'General Administration'::text NOT NULL,
    academic_year text DEFAULT '2026-27'::text NOT NULL,
    title text NOT NULL,
    description text,
    amount numeric(14,2) NOT NULL,
    tax_amount numeric(14,2) DEFAULT 0 NOT NULL,
    payment_method text DEFAULT 'Bank Transfer'::text NOT NULL,
    reference_no text,
    vendor_or_party text,
    entry_date date DEFAULT CURRENT_DATE NOT NULL,
    status text DEFAULT 'Posted'::text NOT NULL,
    is_capex boolean DEFAULT false NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT finance_manual_entries_amount_check CHECK ((amount > (0)::numeric)),
    CONSTRAINT finance_manual_entries_entry_type_check CHECK ((entry_type = ANY (ARRAY['Income'::text, 'Expense'::text]))),
    CONSTRAINT finance_manual_entries_status_check CHECK ((status = ANY (ARRAY['Posted'::text, 'Approved'::text, 'Pending'::text, 'Cancelled'::text]))),
    CONSTRAINT finance_manual_entries_tax_amount_check CHECK ((tax_amount >= (0)::numeric))
);

CREATE TABLE public.institution_payment_settings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    online_collection_enabled boolean DEFAULT true NOT NULL,
    base_currency character varying(10) DEFAULT 'INR'::character varying NOT NULL,
    default_payment_method character varying(50) DEFAULT 'UPI'::character varying NOT NULL,
    institution_display_name character varying(255),
    payment_description text DEFAULT 'Institute tuition and academic fee collection'::text,
    reference_prefix character varying(50) DEFAULT 'EDU'::character varying NOT NULL,
    receipt_prefix character varying(50) DEFAULT 'REC-2026-'::character varying NOT NULL,
    allow_partial_payments boolean DEFAULT true NOT NULL,
    allow_advance_payments boolean DEFAULT false NOT NULL,
    allow_multiple_payments boolean DEFAULT true NOT NULL,
    allow_student_self_pay boolean DEFAULT true NOT NULL,
    allow_offline_entry boolean DEFAULT true NOT NULL,
    qr_validity_minutes integer DEFAULT 5 NOT NULL,
    grace_period_minutes integer DEFAULT 2 NOT NULL,
    unique_paise_enabled boolean DEFAULT true NOT NULL,
    unique_paise_window_minutes integer DEFAULT 10 NOT NULL,
    max_additional_paise integer DEFAULT 99 NOT NULL,
    refund_policy_days integer DEFAULT 7 NOT NULL,
    auto_settle_on_bridge_notification boolean DEFAULT true NOT NULL,
    direct_bank_transfer_enabled boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.payment_audit_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    entity_type character varying(100) NOT NULL,
    entity_id character varying(100) NOT NULL,
    action character varying(100) NOT NULL,
    previous_state jsonb,
    new_state jsonb,
    performed_by character varying(100) DEFAULT 'SYSTEM'::character varying NOT NULL,
    ip_address character varying(100),
    user_agent character varying(200),
    "timestamp" timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.payment_bank_transactions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    account_number character varying(100) NOT NULL,
    utr_number character varying(150) NOT NULL,
    amount_paise bigint NOT NULL,
    transaction_type character varying(20) DEFAULT 'CR'::character varying NOT NULL,
    transaction_date timestamp with time zone NOT NULL,
    value_date date,
    narration text,
    statement_file_id character varying(200),
    is_reconciled boolean DEFAULT false NOT NULL,
    reconciled_transaction_id uuid,
    imported_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.payment_bridge_custom_parsers (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    package_name character varying(200) NOT NULL,
    app_name character varying(100) DEFAULT 'Custom App'::character varying NOT NULL,
    amount_regex text,
    sender_regex text,
    reference_regex text,
    bank_regex text,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    rules_json text,
    title_match_mode character varying(50) DEFAULT 'ANY'::character varying,
    title_match_value text,
    required_keywords text,
    ignore_keywords text,
    case_sensitive boolean DEFAULT false
);

CREATE TABLE public.payment_bridge_device_credentials (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    device_pk uuid NOT NULL,
    api_key_hash character varying(255) NOT NULL,
    secret_token_hash character varying(255) NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    rotated_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.payment_bridge_device_heartbeats (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    device_pk uuid NOT NULL,
    listener_active boolean DEFAULT true NOT NULL,
    notification_access_granted boolean DEFAULT true NOT NULL,
    battery_level integer DEFAULT 100,
    pending_queue_count integer DEFAULT 0,
    memory_usage_mb numeric(10,2) DEFAULT 45.5,
    ip_address character varying(100),
    heartbeat_timestamp timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.payment_bridge_devices (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    device_id character varying(100) NOT NULL,
    device_name character varying(150) NOT NULL,
    model character varying(100) DEFAULT 'Android Device'::character varying,
    android_version character varying(50) DEFAULT 'Android 14'::character varying,
    app_version character varying(50) DEFAULT '1.0.0'::character varying,
    status character varying(50) DEFAULT 'ACTIVE'::character varying NOT NULL,
    is_online boolean DEFAULT true NOT NULL,
    battery_level integer DEFAULT 95,
    battery_optimization_disabled boolean DEFAULT true NOT NULL,
    notification_access_granted boolean DEFAULT true NOT NULL,
    listener_service_running boolean DEFAULT true NOT NULL,
    last_heartbeat_at timestamp with time zone DEFAULT now(),
    last_sync_at timestamp with time zone DEFAULT now(),
    registered_by uuid,
    metadata jsonb DEFAULT '{}'::jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.payment_bridge_monitored_apps (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    app_name character varying(100) NOT NULL,
    package_name character varying(200) NOT NULL,
    is_enabled boolean DEFAULT true NOT NULL,
    icon_name character varying(50) DEFAULT 'payment'::character varying,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    device_id character varying(100)
);

CREATE TABLE public.payment_bridge_settings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    sync_interval_seconds integer DEFAULT 30 NOT NULL,
    retry_interval_seconds integer DEFAULT 60 NOT NULL,
    duplicate_detection_window_minutes integer DEFAULT 5 NOT NULL,
    auto_start_on_boot boolean DEFAULT true NOT NULL,
    max_local_queue_size integer DEFAULT 1000 NOT NULL,
    notification_retention_days integer DEFAULT 30 NOT NULL,
    server_url character varying(255) DEFAULT 'https://erp.edushamiit.in/api/v1/payments'::character varying NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.payment_candidate_matches (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    notification_event_id uuid NOT NULL,
    payment_intent_id uuid NOT NULL,
    match_rule character varying(100) NOT NULL,
    match_score numeric(5,2) DEFAULT 100.0 NOT NULL,
    status character varying(50) DEFAULT 'CANDIDATE'::character varying NOT NULL,
    matched_at timestamp with time zone DEFAULT now() NOT NULL,
    matched_by character varying(100) DEFAULT 'SYSTEM'::character varying NOT NULL,
    review_notes text
);

CREATE TABLE public.payment_intents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    invoice_id uuid,
    intent_reference character varying(100) NOT NULL,
    base_amount_paise bigint NOT NULL,
    total_amount_paise bigint NOT NULL,
    unique_paise integer DEFAULT 0 NOT NULL,
    currency character varying(10) DEFAULT 'INR'::character varying NOT NULL,
    upi_vpa character varying(100) DEFAULT 'edushamiit@ybl'::character varying NOT NULL,
    status character varying(50) DEFAULT 'PENDING'::character varying NOT NULL,
    expires_at timestamp with time zone,
    metadata jsonb DEFAULT '{}'::jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    grace_expires_at timestamp with time zone,
    utr_number character varying(100),
    receipt_number character varying(100),
    paid_at timestamp with time zone,
    payment_method character varying(50) DEFAULT 'UPI'::character varying,
    CONSTRAINT payment_intents_base_amount_paise_check CHECK ((base_amount_paise > 0)),
    CONSTRAINT payment_intents_total_amount_paise_check CHECK ((total_amount_paise > 0)),
    CONSTRAINT payment_intents_unique_paise_check CHECK (((unique_paise >= 0) AND (unique_paise < 100)))
);

CREATE TABLE public.payment_manual_reviews (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    notification_event_id uuid,
    transaction_id uuid,
    review_reason character varying(150) NOT NULL,
    possible_matches jsonb DEFAULT '[]'::jsonb,
    assigned_to uuid,
    status character varying(50) DEFAULT 'PENDING'::character varying NOT NULL,
    reviewer_notes text,
    reviewed_by uuid,
    reviewed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    intent_id uuid
);

CREATE TABLE public.payment_notification_duplicates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    original_event_id uuid NOT NULL,
    duplicate_event_uuid uuid NOT NULL,
    device_id character varying(100),
    detected_at timestamp with time zone DEFAULT now() NOT NULL,
    reason text
);

CREATE TABLE public.payment_notification_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    event_uuid uuid NOT NULL,
    institute_id uuid NOT NULL,
    device_pk uuid,
    device_id character varying(100),
    source_package character varying(200) NOT NULL,
    source_app character varying(100) NOT NULL,
    event_type character varying(50) NOT NULL,
    amount_paise bigint NOT NULL,
    sender_name character varying(200),
    masked_sender_identifier character varying(100),
    transaction_reference character varying(150),
    notification_timestamp timestamp with time zone NOT NULL,
    raw_title text,
    raw_text text,
    parser_version character varying(50) DEFAULT '1.0.0'::character varying NOT NULL,
    confidence_score character varying(50) DEFAULT 'HIGH'::character varying NOT NULL,
    parsing_status character varying(50) DEFAULT 'PARSED'::character varying NOT NULL,
    candidate_match_status character varying(50) DEFAULT 'UNMATCHED'::character varying NOT NULL,
    matched_intent_id uuid,
    sync_status character varying(50) DEFAULT 'SYNCED'::character varying NOT NULL,
    is_duplicate boolean DEFAULT false NOT NULL,
    duplicate_of_event_id uuid,
    notes text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.payment_notification_processing_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    notification_event_id uuid NOT NULL,
    step_name character varying(100) NOT NULL,
    status character varying(50) NOT NULL,
    message text,
    metadata jsonb DEFAULT '{}'::jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.payment_reconciliation_matches (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    reconciliation_run_id uuid,
    transaction_id uuid NOT NULL,
    bank_transaction_id uuid NOT NULL,
    match_rule character varying(100) NOT NULL,
    reconciled_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.payment_reconciliation_runs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    run_type character varying(50) DEFAULT 'MANUAL_STATEMENT_IMPORT'::character varying NOT NULL,
    total_candidates_processed integer DEFAULT 0 NOT NULL,
    total_verified integer DEFAULT 0 NOT NULL,
    total_unmatched integer DEFAULT 0 NOT NULL,
    total_review_required integer DEFAULT 0 NOT NULL,
    run_by uuid,
    started_at timestamp with time zone DEFAULT now() NOT NULL,
    completed_at timestamp with time zone
);

CREATE TABLE public.payment_refunds (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    transaction_id uuid,
    student_id uuid,
    refund_reference character varying(100) NOT NULL,
    amount_paise bigint NOT NULL,
    reason text NOT NULL,
    status character varying(50) DEFAULT 'REFUND_PENDING'::character varying NOT NULL,
    initiated_by uuid,
    approved_by uuid,
    processed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT payment_refunds_amount_paise_check CHECK ((amount_paise > 0))
);

CREATE TABLE public.payment_sync_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    device_pk uuid,
    institute_id uuid,
    sync_type character varying(50) DEFAULT 'BATCH_NOTIFICATION'::character varying NOT NULL,
    batch_size integer NOT NULL,
    successful_count integer NOT NULL,
    failed_count integer DEFAULT 0 NOT NULL,
    duplicate_count integer DEFAULT 0 NOT NULL,
    duration_ms numeric(10,2) DEFAULT 0,
    error_message text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.payment_transactions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid,
    invoice_id uuid,
    payment_intent_id uuid,
    notification_event_id uuid,
    bank_transaction_id uuid,
    transaction_reference character varying(150),
    amount_paise bigint NOT NULL,
    base_fee_paise bigint NOT NULL,
    excess_paise bigint DEFAULT 0 NOT NULL,
    payment_mode character varying(50) DEFAULT 'UPI (PhonePe)'::character varying NOT NULL,
    upi_app character varying(100),
    masked_sender character varying(100),
    payment_status character varying(50) DEFAULT 'AWAITING_VERIFICATION'::character varying NOT NULL,
    received_at timestamp with time zone NOT NULL,
    matched_at timestamp with time zone,
    verified_at timestamp with time zone,
    verified_by uuid,
    reconciliation_source character varying(100) DEFAULT 'BANK_STATEMENT'::character varying,
    receipt_number character varying(100),
    notes text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT payment_transactions_amount_paise_check CHECK ((amount_paise > 0)),
    CONSTRAINT payment_transactions_base_fee_paise_check CHECK ((base_fee_paise >= 0))
);

CREATE TABLE public.payment_unmatched_transactions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    notification_event_id uuid NOT NULL,
    amount_paise bigint NOT NULL,
    transaction_reference character varying(150),
    source_app character varying(100),
    sender_info character varying(200),
    received_at timestamp with time zone NOT NULL,
    status character varying(50) DEFAULT 'OPEN'::character varying NOT NULL,
    resolution_notes text,
    resolved_by uuid,
    resolved_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.payments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    fee_id uuid,
    student_id uuid,
    amount numeric(10,2) NOT NULL,
    payment_method text,
    transaction_id text,
    status text DEFAULT 'completed'::text,
    paid_at timestamp with time zone DEFAULT now(),
    institute_id uuid,
    currency text DEFAULT 'INR'::text NOT NULL,
    description text,
    gateway_ref_id text,
    upi_transaction_id text,
    bank_ref_no text,
    payment_gateway text DEFAULT 'upi'::text,
    gateway_response jsonb,
    failure_reason text,
    verified_at timestamp with time zone,
    expires_at timestamp with time zone,
    refund_amount numeric(10,2) DEFAULT 0,
    refund_status text DEFAULT 'none'::text,
    refund_at timestamp with time zone,
    initiated_by uuid,
    remarks text,
    ip_address text,
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT payments_refund_status_check CHECK ((refund_status = ANY (ARRAY['none'::text, 'partial'::text, 'full'::text, 'processing'::text]))),
    CONSTRAINT payments_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'processing'::text, 'success'::text, 'failed'::text, 'refunded'::text, 'cancelled'::text])))
);

CREATE TABLE public.salary (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    teacher_id uuid,
    amount numeric(10,2) NOT NULL,
    month integer,
    year integer,
    status text DEFAULT 'pending'::text,
    paid_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now(),
    currency text DEFAULT 'INR'::text NOT NULL,
    description text,
    bank_ref_no text,
    transaction_id text,
    payment_method text DEFAULT 'bank_transfer'::text,
    remarks text,
    updated_at timestamp with time zone DEFAULT now(),
    basic_pay numeric(10,2) DEFAULT 0,
    hra numeric(10,2) DEFAULT 0,
    da numeric(10,2) DEFAULT 0,
    ta numeric(10,2) DEFAULT 0,
    deductions numeric(10,2) DEFAULT 0,
    net_pay numeric(10,2) DEFAULT 0,
    pay_period text,
    payment_mode text DEFAULT 'bank_transfer'::text,
    allowances numeric(12,2) DEFAULT 0,
    month_str text,
    special_allowance numeric(10,2) DEFAULT 0,
    pf_deduction numeric(10,2) DEFAULT 0,
    tds numeric(10,2) DEFAULT 0,
    professional_tax numeric(10,2) DEFAULT 0,
    miscellaneous numeric(10,2) DEFAULT 0,
    advance_deduction numeric(10,2) DEFAULT 0,
    created_by uuid,
    updated_by uuid,
    CONSTRAINT salary_month_check CHECK (((month >= 1) AND (month <= 12)))
);

CREATE TABLE public.salary_advances (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    teacher_id uuid,
    amount numeric(10,2) NOT NULL,
    purpose_type text NOT NULL,
    reason text,
    status text DEFAULT 'pending'::text,
    month integer NOT NULL,
    year integer NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid
);

CREATE TABLE public.institute_bank_accounts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    account_nickname character varying(150) NOT NULL,
    bank_name character varying(150) NOT NULL,
    branch_name character varying(150),
    account_holder_name character varying(150) NOT NULL,
    account_number character varying(100) NOT NULL,
    ifsc_code character varying(50) NOT NULL,
    account_type character varying(50) DEFAULT 'Current'::character varying NOT NULL,
    currency character varying(10) DEFAULT 'INR'::character varying NOT NULL,
    campus_name character varying(150),
    category_name character varying(150) DEFAULT 'Tuition & General Fees'::character varying,
    is_default boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    verification_status character varying(50) DEFAULT 'VERIFIED'::character varying NOT NULL,
    internal_remarks text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.institute_payment_configs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    upi_id text NOT NULL,
    bank_name text NOT NULL,
    account_number text NOT NULL,
    ifsc_code text NOT NULL,
    account_holder_name text NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid
);

CREATE TABLE public.institute_subscriptions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    plan_id uuid,
    plan_code text DEFAULT 'premium'::text NOT NULL,
    billing_cycle text DEFAULT 'yearly'::text NOT NULL,
    status text DEFAULT 'active'::text NOT NULL,
    trial_starts_at timestamp with time zone,
    trial_ends_at timestamp with time zone,
    current_period_start timestamp with time zone DEFAULT now() NOT NULL,
    current_period_end timestamp with time zone DEFAULT (now() + '365 days'::interval) NOT NULL,
    grace_period_days integer DEFAULT 7 NOT NULL,
    grace_period_ends_at timestamp with time zone,
    auto_renew boolean DEFAULT true NOT NULL,
    unit_price numeric(12,2) DEFAULT 0.00 NOT NULL,
    currency text DEFAULT 'INR'::text NOT NULL,
    cancelled_at timestamp with time zone,
    cancel_reason text,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT institute_subscriptions_billing_cycle_check CHECK ((billing_cycle = ANY (ARRAY['trial'::text, 'monthly'::text, 'yearly'::text, 'custom'::text]))),
    CONSTRAINT institute_subscriptions_status_check CHECK ((status = ANY (ARRAY['trial'::text, 'active'::text, 'grace_period'::text, 'expired'::text, 'suspended'::text, 'cancelled'::text])))
);

CREATE TABLE public.institute_upi_accounts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    vpa character varying(150) NOT NULL,
    display_name character varying(150) NOT NULL,
    beneficiary_name character varying(150) NOT NULL,
    bank_name character varying(150),
    is_default boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    qr_enabled boolean DEFAULT true NOT NULL,
    intent_enabled boolean DEFAULT true NOT NULL,
    max_amount_paise bigint DEFAULT 10000000,
    verification_status character varying(50) DEFAULT 'VERIFIED'::character varying NOT NULL,
    notes text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    device_id character varying(100)
);

CREATE TABLE public.staff_salary_advances (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    staff_id uuid NOT NULL,
    amount numeric(12,2) NOT NULL,
    purpose_type character varying(100) DEFAULT 'Medical Emergency'::character varying NOT NULL,
    reason text,
    repayment_months integer DEFAULT 3,
    monthly_deduction numeric(12,2) NOT NULL,
    amount_repaid numeric(12,2) DEFAULT 0.0,
    status character varying(50) DEFAULT 'Approved'::character varying,
    disbursed_at timestamp with time zone DEFAULT now(),
    created_at timestamp with time zone DEFAULT now(),
    approved_by uuid,
    remarks text,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.staff_salary_payouts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    staff_id uuid NOT NULL,
    payslip_number character varying(100) NOT NULL,
    month integer NOT NULL,
    year integer NOT NULL,
    month_str character varying(20) NOT NULL,
    basic_pay numeric(12,2) DEFAULT 0.0 NOT NULL,
    hra numeric(12,2) DEFAULT 0.0 NOT NULL,
    da numeric(12,2) DEFAULT 0.0 NOT NULL,
    ta numeric(12,2) DEFAULT 0.0 NOT NULL,
    special_allowance numeric(12,2) DEFAULT 0.0 NOT NULL,
    bonus numeric(12,2) DEFAULT 0.0 NOT NULL,
    gross_earnings numeric(12,2) DEFAULT 0.0 NOT NULL,
    pf_deduction numeric(12,2) DEFAULT 0.0 NOT NULL,
    tds numeric(12,2) DEFAULT 0.0 NOT NULL,
    professional_tax numeric(12,2) DEFAULT 0.0 NOT NULL,
    advance_deduction numeric(12,2) DEFAULT 0.0 NOT NULL,
    other_deductions numeric(12,2) DEFAULT 0.0 NOT NULL,
    total_deductions numeric(12,2) DEFAULT 0.0 NOT NULL,
    net_pay numeric(12,2) DEFAULT 0.0 NOT NULL,
    payment_status character varying(50) DEFAULT 'Paid'::character varying NOT NULL,
    payment_date timestamp with time zone,
    payment_mode character varying(50) DEFAULT 'Direct Bank Transfer (NEFT/RTGS)'::character varying,
    transaction_reference character varying(150),
    remarks text,
    processed_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    bank_name character varying(150),
    account_number character varying(100),
    ifsc_code character varying(50),
    pan_number character varying(50),
    upi_id character varying(100),
    cheque_number character varying(100),
    bonus_type character varying(50) DEFAULT 'NONE'::character varying,
    bonus_remarks text,
    other_deductions_remarks text,
    medical_allowance numeric(12,2) DEFAULT 0.0,
    insurance_deduction numeric(12,2) DEFAULT 0.0,
    CONSTRAINT staff_salary_payouts_month_check CHECK (((month >= 1) AND (month <= 12)))
);

CREATE TABLE public.staff_salary_structures (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    staff_id uuid NOT NULL,
    basic_pay numeric(12,2) DEFAULT 35000.0 NOT NULL,
    hra numeric(12,2) DEFAULT 14000.0 NOT NULL,
    da numeric(12,2) DEFAULT 5000.0 NOT NULL,
    ta numeric(12,2) DEFAULT 3000.0 NOT NULL,
    special_allowance numeric(12,2) DEFAULT 4000.0 NOT NULL,
    medical_allowance numeric(12,2) DEFAULT 2000.0 NOT NULL,
    gross_salary numeric(12,2) DEFAULT 63000.0 NOT NULL,
    pf_deduction numeric(12,2) DEFAULT 4200.0 NOT NULL,
    tds numeric(12,2) DEFAULT 2500.0 NOT NULL,
    professional_tax numeric(12,2) DEFAULT 200.0 NOT NULL,
    insurance_deduction numeric(12,2) DEFAULT 1000.0 NOT NULL,
    total_deductions numeric(12,2) DEFAULT 7900.0 NOT NULL,
    net_salary numeric(12,2) DEFAULT 55100.0 NOT NULL,
    payment_mode character varying(50) DEFAULT 'Direct Bank Transfer (NEFT/RTGS)'::character varying,
    bank_name character varying(150) DEFAULT 'State Bank of India'::character varying,
    account_number character varying(100) DEFAULT '30982348912'::character varying,
    ifsc_code character varying(50) DEFAULT 'SBIN0001234'::character varying,
    pan_number character varying(50) DEFAULT 'ABCDE1234F'::character varying,
    status character varying(20) DEFAULT 'ACTIVE'::character varying,
    effective_date date DEFAULT CURRENT_DATE,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.student_fee_audit_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid,
    entity_type character varying(50) NOT NULL,
    entity_id uuid,
    action character varying(100) NOT NULL,
    description text NOT NULL,
    old_status character varying(50),
    new_status character varying(50),
    amount numeric(12,2) DEFAULT 0.0,
    performed_by_id uuid,
    performed_by_name character varying(150) DEFAULT 'System / Admin'::character varying NOT NULL,
    performed_by_role character varying(50) DEFAULT 'Registrar'::character varying,
    metadata jsonb DEFAULT '{}'::jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    performed_by_email character varying(255)
);

CREATE TABLE public.student_fee_concessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    invoice_id uuid,
    concession_type character varying(100) NOT NULL,
    amount numeric(12,2) NOT NULL,
    reason text,
    approved_by uuid,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.student_fee_invoices (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    invoice_number character varying(100) NOT NULL,
    title character varying(200) NOT NULL,
    fee_type character varying(100) DEFAULT 'Tuition Fee'::character varying NOT NULL,
    fee_plan character varying(100) DEFAULT 'Monthly'::character varying,
    academic_year character varying(50) DEFAULT '2026 - 2027'::character varying,
    billing_date date DEFAULT CURRENT_DATE,
    due_date date NOT NULL,
    subtotal numeric(12,2) DEFAULT 0.0 NOT NULL,
    concession_amount numeric(12,2) DEFAULT 0.0 NOT NULL,
    penalty_amount numeric(12,2) DEFAULT 0.0 NOT NULL,
    total_billed numeric(12,2) DEFAULT 0.0 NOT NULL,
    paid_amount numeric(12,2) DEFAULT 0.0 NOT NULL,
    balance_amount numeric(12,2) DEFAULT 0.0 NOT NULL,
    status character varying(50) DEFAULT 'Pending'::character varying NOT NULL,
    notes text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    schedule_rule_id uuid,
    payment_token character varying(64),
    payment_token_created_at timestamp with time zone DEFAULT now(),
    fee_structure_id uuid
);

CREATE TABLE public.student_fee_payments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    invoice_id uuid,
    receipt_number character varying(100) NOT NULL,
    amount_paid numeric(12,2) NOT NULL,
    payment_method character varying(50) DEFAULT 'UPI'::character varying NOT NULL,
    transaction_reference character varying(150),
    payment_date timestamp with time zone DEFAULT now(),
    status character varying(50) DEFAULT 'COMPLETED'::character varying,
    remarks text,
    recorded_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    status_updated_by uuid,
    status_updated_at timestamp with time zone,
    status_remarks text
);

CREATE TABLE public.student_fee_penalties (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    invoice_id uuid,
    penalty_type character varying(100) DEFAULT 'Late Payment Fine'::character varying NOT NULL,
    amount numeric(12,2) NOT NULL,
    reason text,
    applied_by uuid,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.student_fee_refunds (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    invoice_id uuid,
    payment_id uuid,
    refund_number character varying(100) NOT NULL,
    amount numeric(12,2) NOT NULL,
    refund_mode character varying(50) DEFAULT 'Bank Transfer'::character varying NOT NULL,
    reference_number character varying(150),
    reason text NOT NULL,
    refunded_by uuid,
    refunded_by_name character varying(150) DEFAULT 'Finance Officer'::character varying,
    status character varying(50) DEFAULT 'COMPLETED'::character varying NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.student_fee_schedule_rules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    rule_name character varying(150) NOT NULL,
    target_type character varying(30) DEFAULT 'CLASS'::character varying NOT NULL,
    target_class character varying(50),
    target_section character varying(20),
    student_ids jsonb DEFAULT '[]'::jsonb,
    fee_type character varying(100) DEFAULT 'Tuition Fee'::character varying NOT NULL,
    fee_plan character varying(50) DEFAULT 'Monthly'::character varying NOT NULL,
    amount numeric(12,2) DEFAULT 4500.00 NOT NULL,
    title_template character varying(255) DEFAULT 'Tuition Fee - {MONTH} {YEAR}'::character varying NOT NULL,
    notes text,
    frequency character varying(30) DEFAULT 'MONTHLY'::character varying NOT NULL,
    schedule_day_of_month integer DEFAULT 25 NOT NULL,
    due_days_offset integer DEFAULT 10 NOT NULL,
    billing_period_target character varying(30) DEFAULT 'NEXT_MONTH'::character varying NOT NULL,
    academic_year character varying(30) DEFAULT '2026 - 2027'::character varying NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    last_run_at timestamp with time zone,
    next_run_at timestamp with time zone,
    total_runs integer DEFAULT 0 NOT NULL,
    total_invoices_generated integer DEFAULT 0 NOT NULL,
    total_amount_generated numeric(12,2) DEFAULT 0.00 NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    auto_deduct_advance_credit boolean DEFAULT true NOT NULL,
    send_parent_email boolean DEFAULT true NOT NULL,
    fee_structure_id uuid,
    auto_generate_all_cohort_heads boolean DEFAULT false
);

CREATE TABLE public.student_fee_schedule_runs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    rule_id uuid,
    institute_id uuid NOT NULL,
    rule_name character varying(150),
    triggered_by uuid,
    triggered_by_name character varying(150) DEFAULT 'Automated System Scheduler'::character varying,
    trigger_type character varying(30) DEFAULT 'SCHEDULED'::character varying NOT NULL,
    status character varying(30) DEFAULT 'SUCCESS'::character varying NOT NULL,
    invoices_created integer DEFAULT 0 NOT NULL,
    students_targeted integer DEFAULT 0 NOT NULL,
    duplicates_skipped integer DEFAULT 0 NOT NULL,
    total_amount_billed numeric(12,2) DEFAULT 0.00 NOT NULL,
    billing_period text,
    due_date date,
    execution_notes text,
    executed_at timestamp with time zone DEFAULT now() NOT NULL,
    target_section character varying(50) DEFAULT NULL::character varying,
    advance_credits_applied numeric(12,2) DEFAULT 0.00 NOT NULL,
    net_amount_due numeric(12,2) DEFAULT 0.00 NOT NULL,
    emails_sent integer DEFAULT 0 NOT NULL,
    fee_structure_id uuid
);

CREATE TABLE public.student_fee_structures (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    fee_name character varying(150) NOT NULL,
    fee_type character varying(100) DEFAULT 'Tuition Fee'::character varying NOT NULL,
    class_grade character varying(50) DEFAULT 'All Classes'::character varying,
    billing_cycle character varying(50) DEFAULT 'Monthly'::character varying NOT NULL,
    amount numeric(12,2) DEFAULT 0.0 NOT NULL,
    description text,
    is_mandatory boolean DEFAULT true,
    status character varying(20) DEFAULT 'ACTIVE'::character varying,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    section_name character varying(50) DEFAULT 'All Sections'::character varying,
    frequency_type character varying(50) DEFAULT 'Monthly'::character varying,
    due_day_of_cycle integer DEFAULT 10,
    grace_period_days integer DEFAULT 5,
    late_fine_amount numeric(10,2) DEFAULT 0.0,
    late_fine_type character varying(20) DEFAULT 'FLAT'::character varying,
    is_refundable boolean DEFAULT false,
    academic_year character varying(50) DEFAULT '2026 - 2027'::character varying,
    academic_start_date date DEFAULT '2026-04-01'::date,
    installment_dates jsonb DEFAULT '[]'::jsonb,
    reminder_stages jsonb DEFAULT '{"d_1": true, "d_2": true, "d_5": true, "d_10": true, "d_due": true, "d_overdue": true}'::jsonb
);

CREATE TABLE public.subscription_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    subscription_id uuid,
    event_type text NOT NULL,
    previous_plan text,
    new_plan text,
    previous_status text,
    new_status text,
    actor_id uuid,
    reason text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.subscription_features (
    feature_key text NOT NULL,
    feature_name text NOT NULL,
    category text DEFAULT 'module'::text NOT NULL,
    value_type text DEFAULT 'boolean'::text NOT NULL,
    module_id text,
    description text,
    default_limit integer,
    display_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT subscription_features_value_type_check CHECK ((value_type = ANY (ARRAY['boolean'::text, 'limit'::text])))
);

CREATE TABLE public.subscription_invoices (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    invoice_number text NOT NULL,
    institute_id uuid NOT NULL,
    subscription_id uuid,
    plan_id uuid,
    billing_cycle text DEFAULT 'monthly'::text NOT NULL,
    subtotal numeric(12,2) DEFAULT 0.00 NOT NULL,
    tax_amount numeric(12,2) DEFAULT 0.00 NOT NULL,
    discount_amount numeric(12,2) DEFAULT 0.00 NOT NULL,
    total_amount numeric(12,2) DEFAULT 0.00 NOT NULL,
    currency text DEFAULT 'INR'::text NOT NULL,
    status text DEFAULT 'issued'::text NOT NULL,
    due_date timestamp with time zone DEFAULT (now() + '14 days'::interval) NOT NULL,
    paid_at timestamp with time zone,
    billing_period_start timestamp with time zone,
    billing_period_end timestamp with time zone,
    line_items jsonb DEFAULT '[]'::jsonb NOT NULL,
    notes text,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT subscription_invoices_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'issued'::text, 'paid'::text, 'failed'::text, 'void'::text, 'refunded'::text, 'overdue'::text])))
);

CREATE TABLE public.subscription_payments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    invoice_id uuid,
    institute_id uuid NOT NULL,
    gateway text DEFAULT 'razorpay'::text NOT NULL,
    gateway_order_id text,
    gateway_payment_id text,
    idempotency_key text NOT NULL,
    amount numeric(12,2) NOT NULL,
    currency text DEFAULT 'INR'::text NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL,
    webhook_verified boolean DEFAULT false NOT NULL,
    failure_reason text,
    raw_event jsonb DEFAULT '{}'::jsonb NOT NULL,
    recorded_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT subscription_payments_gateway_check CHECK ((gateway = ANY (ARRAY['razorpay'::text, 'upi'::text, 'bank_transfer'::text, 'manual'::text]))),
    CONSTRAINT subscription_payments_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'captured'::text, 'failed'::text, 'refunded'::text])))
);

CREATE TABLE public.subscription_plan_features (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    plan_id uuid NOT NULL,
    feature_key text NOT NULL,
    is_enabled boolean DEFAULT true NOT NULL,
    limit_value integer
);

CREATE TABLE public.subscription_plans (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    code text NOT NULL,
    price_per_month numeric DEFAULT 0.00,
    price_per_year numeric DEFAULT 0.00,
    features jsonb DEFAULT '[]'::jsonb,
    discount_percent numeric DEFAULT 0.00,
    offer_text text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    plan_type text DEFAULT 'erp'::text,
    created_by uuid,
    updated_by uuid,
    description text,
    trial_days integer DEFAULT 14 NOT NULL,
    grace_period_days integer DEFAULT 7 NOT NULL,
    max_students integer DEFAULT 500 NOT NULL,
    max_teachers integer DEFAULT 50 NOT NULL,
    max_users integer DEFAULT 600 NOT NULL,
    max_storage_mb integer DEFAULT 5120 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 10 NOT NULL
);

