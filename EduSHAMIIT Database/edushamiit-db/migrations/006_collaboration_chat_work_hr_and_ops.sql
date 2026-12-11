-- ============================================================================
-- EduSHAMIIT Consolidated Baseline Migration
-- ============================================================================
SET statement_timeout = 0;
SET lock_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SET check_function_bodies = false;
SET search_path TO public, auth, extensions, storage;

-- Work Management, Calendars, Messaging, AI, HR, Support, Compliance & Infra (283 tables)

CREATE TABLE public.achievements (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    name text NOT NULL,
    description text,
    icon text,
    badge_color jsonb,
    xp_reward integer DEFAULT 0,
    criteria text,
    rarity text DEFAULT 'common'::text,
    created_at timestamp with time zone DEFAULT now(),
    target_class text,
    rule_type text,
    rule_params jsonb,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    category_code text DEFAULT 'ACADEMIC'::text,
    recipient_type text DEFAULT 'STUDENT'::text,
    eligibility_rules jsonb DEFAULT '{}'::jsonb,
    is_automatic boolean DEFAULT true,
    requires_evidence boolean DEFAULT false,
    requires_approval boolean DEFAULT false,
    max_recipients integer,
    valid_from date,
    valid_until date,
    visibility text DEFAULT 'PUBLIC'::text,
    is_featured boolean DEFAULT false,
    is_active boolean DEFAULT true,
    notification_template text
);

CREATE TABLE public.ai_attachments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    session_id uuid,
    message_id uuid,
    file_name text NOT NULL,
    file_type text,
    file_size bigint,
    file_url text,
    storage_path text,
    extracted_text text,
    metadata jsonb DEFAULT '{}'::jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.ai_chat_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    session_id uuid,
    role text,
    content text NOT NULL,
    tool_calls jsonb,
    created_at timestamp with time zone DEFAULT now(),
    message text,
    response text,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    feedback_rating integer DEFAULT 0,
    feedback_text text,
    status text DEFAULT 'completed'::text,
    tokens_used integer DEFAULT 0,
    duration_ms integer DEFAULT 0,
    metadata jsonb DEFAULT '{}'::jsonb,
    parent_message_id uuid,
    attachment_url text,
    attachment_type text,
    attachment_name text,
    thought_process jsonb DEFAULT '[]'::jsonb,
    model_used text DEFAULT 'groq-llama-3.3-70b'::text,
    CONSTRAINT ai_chat_history_role_check CHECK ((role = ANY (ARRAY['user'::text, 'assistant'::text])))
);

CREATE TABLE public.ai_conversations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    title text DEFAULT 'New Conversation'::text NOT NULL,
    context_module text DEFAULT 'general'::text,
    is_pinned boolean DEFAULT false NOT NULL,
    is_archived boolean DEFAULT false NOT NULL,
    model text DEFAULT 'gemini-1.5-flash'::text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    pinned_at timestamp with time zone,
    archived_at timestamp with time zone,
    last_message text,
    last_message_at timestamp with time zone DEFAULT now(),
    message_count integer DEFAULT 0,
    active_context text DEFAULT 'general'::text
);

CREATE TABLE public.ai_feedback (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    session_id uuid,
    message_id uuid,
    rating integer NOT NULL,
    feedback_text text,
    category text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ai_feedback_rating_check CHECK ((rating = ANY (ARRAY['-1'::integer, 1])))
);

CREATE TABLE public.ai_insights (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    title text NOT NULL,
    description text NOT NULL,
    type text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT ai_insights_type_check CHECK ((type = ANY (ARRAY['positive'::text, 'critical'::text, 'warning'::text, 'info'::text])))
);

CREATE TABLE public.ai_predictions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    title text NOT NULL,
    description text NOT NULL,
    probability integer NOT NULL,
    expected_date date,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT ai_predictions_probability_check CHECK (((probability >= 0) AND (probability <= 100)))
);

CREATE TABLE public.ai_provider_configs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    provider_name text NOT NULL,
    model_name text NOT NULL,
    display_name text NOT NULL,
    is_default boolean DEFAULT false,
    is_enabled boolean DEFAULT true,
    settings jsonb DEFAULT '{}'::jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.ai_recommendations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    title text NOT NULL,
    description text NOT NULL,
    category text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT ai_recommendations_category_check CHECK ((category = ANY (ARRAY['Server'::text, 'Fee'::text, 'Attendance'::text, 'Content'::text])))
);

CREATE TABLE public.ai_tool_executions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    session_id uuid,
    message_id uuid,
    tool_name text NOT NULL,
    input_params jsonb DEFAULT '{}'::jsonb NOT NULL,
    output_result jsonb,
    status text DEFAULT 'completed'::text NOT NULL,
    confirmed_by uuid,
    confirmed_at timestamp with time zone,
    execution_time_ms integer DEFAULT 0,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.ai_usage_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    session_id uuid,
    provider text DEFAULT 'google'::text NOT NULL,
    model text DEFAULT 'gemini-1.5-flash'::text NOT NULL,
    prompt_tokens integer DEFAULT 0 NOT NULL,
    completion_tokens integer DEFAULT 0 NOT NULL,
    total_tokens integer DEFAULT 0 NOT NULL,
    estimated_cost numeric(10,6) DEFAULT 0,
    duration_ms integer DEFAULT 0,
    status text DEFAULT 'success'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.api_request_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    path text NOT NULL,
    method text NOT NULL,
    status_code integer NOT NULL,
    response_time_ms double precision NOT NULL,
    ip_address text,
    user_id uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.api_gateway_configs (
    path_prefix text NOT NULL,
    api_name text NOT NULL,
    category text NOT NULL,
    version text DEFAULT 'v1.0'::text NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    created_by uuid,
    updated_by uuid
);

CREATE TABLE public.attendance (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    student_id uuid,
    subject_id uuid,
    class text NOT NULL,
    date date NOT NULL,
    status text DEFAULT 'present'::text NOT NULL,
    remarks text,
    marked_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    teacher_id uuid,
    corrected_by uuid,
    corrected_at timestamp with time zone,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.attendance_audit_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    record_type character varying(50) NOT NULL,
    record_id uuid,
    user_id uuid,
    action character varying(50) NOT NULL,
    old_value jsonb,
    new_value jsonb,
    reason text,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.attendance_correction_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    request_code character varying(40) DEFAULT ''::character varying NOT NULL,
    student_id uuid NOT NULL,
    class_id uuid,
    section_id uuid,
    attendance_date date NOT NULL,
    scope character varying(20) DEFAULT 'DAILY'::character varying NOT NULL,
    period_number integer,
    subject_id uuid,
    subject_name character varying(200),
    current_status character varying(30) DEFAULT 'NOT_MARKED'::character varying,
    requested_status character varying(30) DEFAULT 'PRESENT'::character varying NOT NULL,
    reason text NOT NULL,
    evidence_url text,
    status character varying(20) DEFAULT 'PENDING'::character varying NOT NULL,
    admin_remarks text,
    reviewed_by uuid,
    reviewed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.attendance_daily_records (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    class_id uuid,
    section_id uuid,
    attendance_date date NOT NULL,
    status character varying(20) DEFAULT 'PRESENT'::character varying NOT NULL,
    remarks text,
    is_locked boolean DEFAULT false,
    locked_by uuid,
    locked_at timestamp with time zone,
    is_all_day boolean DEFAULT true,
    is_overridden boolean DEFAULT false,
    override_reason text,
    academic_year character varying(20) DEFAULT '2026-27'::character varying,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.attendance_period_records (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    daily_record_id uuid,
    student_id uuid NOT NULL,
    class_id uuid,
    section_id uuid,
    schedule_id uuid,
    timetable_id uuid,
    subject_id uuid,
    attendance_date date NOT NULL,
    period_number integer DEFAULT 1 NOT NULL,
    status character varying(20) DEFAULT 'PRESENT'::character varying NOT NULL,
    remarks text,
    is_locked boolean DEFAULT false,
    locked_by_all_day boolean DEFAULT false,
    is_overridden boolean DEFAULT false,
    override_reason text,
    overridden_by uuid,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.attendance_settings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    allow_late boolean DEFAULT true,
    late_cutoff_minutes integer DEFAULT 15,
    require_absent_remark boolean DEFAULT false,
    require_late_remark boolean DEFAULT false,
    auto_mark_approved_leave boolean DEFAULT true,
    lock_after_hours integer DEFAULT 24,
    allow_teacher_override_locked boolean DEFAULT false,
    enable_notifications boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.attendance_staff_records (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    attendance_date date NOT NULL,
    status character varying(20) DEFAULT 'PRESENT'::character varying NOT NULL,
    check_in_time time without time zone,
    check_out_time time without time zone,
    is_wfh boolean DEFAULT false,
    remarks text,
    manager_id uuid,
    approved_by uuid,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.backup_records (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    backup_code text NOT NULL,
    scope text DEFAULT 'full_platform'::text NOT NULL,
    institute_id uuid,
    backup_type text DEFAULT 'automated'::text NOT NULL,
    status text DEFAULT 'completed'::text NOT NULL,
    size_mb numeric(12,2) DEFAULT 0.00 NOT NULL,
    storage_location text,
    checksum_sha256 text,
    retention_until timestamp with time zone DEFAULT (now() + '30 days'::interval) NOT NULL,
    triggered_by uuid,
    started_at timestamp with time zone DEFAULT now() NOT NULL,
    completed_at timestamp with time zone,
    notes text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    verified_at timestamp with time zone,
    verified_by uuid,
    rto_drill_seconds integer,
    last_drill_at timestamp with time zone,
    CONSTRAINT backup_records_backup_type_check CHECK ((backup_type = ANY (ARRAY['automated'::text, 'manual'::text, 'pre_migration'::text]))),
    CONSTRAINT backup_records_scope_check CHECK ((scope = ANY (ARRAY['full_platform'::text, 'single_institute'::text, 'schema_only'::text]))),
    CONSTRAINT backup_records_status_check CHECK ((status = ANY (ARRAY['queued'::text, 'running'::text, 'completed'::text, 'failed'::text, 'verified'::text])))
);

CREATE TABLE public.calendar_members (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    calendar_id uuid NOT NULL,
    user_id uuid,
    role_name text,
    department text,
    permission text DEFAULT 'view_details'::text,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.calendar_resources (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    name text NOT NULL,
    code text NOT NULL,
    type text NOT NULL,
    capacity integer DEFAULT 1,
    building text,
    room_number text,
    is_exclusive boolean DEFAULT true,
    is_active boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.calendars (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    name text NOT NULL,
    description text,
    color text DEFAULT '#4F46E5'::text,
    type text DEFAULT 'personal'::text,
    is_system boolean DEFAULT false,
    is_default boolean DEFAULT false,
    is_archived boolean DEFAULT false,
    owner_id uuid,
    visibility text DEFAULT 'shared'::text,
    default_view text DEFAULT 'week'::text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    deleted_at timestamp with time zone
);

CREATE TABLE public.call_sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    caller_id uuid NOT NULL,
    callee_id uuid NOT NULL,
    call_type text NOT NULL,
    status text DEFAULT 'ringing'::text NOT NULL,
    started_at timestamp with time zone DEFAULT now() NOT NULL,
    answered_at timestamp with time zone,
    ended_at timestamp with time zone,
    duration_seconds integer GENERATED ALWAYS AS (
CASE
    WHEN ((ended_at IS NOT NULL) AND (answered_at IS NOT NULL)) THEN (EXTRACT(epoch FROM (ended_at - answered_at)))::integer
    ELSE NULL::integer
END) STORED,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT call_sessions_call_type_check CHECK ((call_type = ANY (ARRAY['audio'::text, 'video'::text]))),
    CONSTRAINT call_sessions_status_check CHECK ((status = ANY (ARRAY['ringing'::text, 'answered'::text, 'ended'::text, 'rejected'::text, 'missed'::text])))
);

ALTER TABLE ONLY public.call_sessions REPLICA IDENTITY FULL;

CREATE TABLE public.categories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    type character varying(50) DEFAULT 'schedule'::character varying NOT NULL,
    name character varying(100) NOT NULL,
    label character varying(100) NOT NULL,
    color character varying(20) DEFAULT '#4F46E5'::character varying,
    description text,
    is_system boolean DEFAULT true,
    sort_order integer DEFAULT 0,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.communication_channel_configs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    channel character varying(30) NOT NULL,
    provider_code character varying(60) DEFAULT 'DEFAULT'::character varying NOT NULL,
    provider_name character varying(120) DEFAULT 'Default Provider'::character varying NOT NULL,
    is_enabled boolean DEFAULT true NOT NULL,
    is_configured boolean DEFAULT false NOT NULL,
    connection_status character varying(40) DEFAULT 'NOT_CONFIGURED'::character varying NOT NULL,
    sender_email character varying(255),
    sender_name character varying(150),
    reply_to_email character varying(255),
    smtp_host character varying(255),
    smtp_port integer DEFAULT 587,
    smtp_encryption character varying(30) DEFAULT 'STARTTLS'::character varying,
    smtp_user character varying(255),
    smtp_password_enc text,
    sms_sender_number character varying(40),
    sms_gateway_device_id character varying(120),
    sms_gateway_subscription_id integer,
    whatsapp_sender_number character varying(40),
    whatsapp_api_endpoint character varying(255),
    rate_limit_count integer DEFAULT 60 NOT NULL,
    rate_limit_interval character varying(20) DEFAULT 'MINUTE'::character varying NOT NULL,
    daily_quota integer DEFAULT 5000 NOT NULL,
    monthly_quota integer DEFAULT 100000 NOT NULL,
    daily_budget numeric(12,4) DEFAULT 500.0000 NOT NULL,
    monthly_budget numeric(12,4) DEFAULT 10000.0000 NOT NULL,
    cost_per_unit numeric(10,4) DEFAULT 0.0000 NOT NULL,
    currency_code character varying(10) DEFAULT 'INR'::character varying NOT NULL,
    last_tested_at timestamp with time zone,
    last_test_status character varying(30),
    last_test_message text,
    extra_config jsonb DEFAULT '{}'::jsonb NOT NULL,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.communication_delivery_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    queue_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    event_type character varying(60) NOT NULL,
    title character varying(200) NOT NULL,
    description text,
    actor_id uuid,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.communication_delivery_rules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    message_type character varying(60) DEFAULT 'DEFAULT'::character varying NOT NULL,
    channel character varying(30) DEFAULT 'ALL'::character varying NOT NULL,
    delivery_mode character varying(30) DEFAULT 'INSTANT'::character varying NOT NULL,
    scheduled_time character varying(20),
    frequency character varying(30) DEFAULT 'ONE_TIME'::character varying NOT NULL,
    send_rate integer DEFAULT 100 NOT NULL,
    rate_interval character varying(20) DEFAULT 'MINUTE'::character varying NOT NULL,
    max_concurrent_workers integer DEFAULT 2 NOT NULL,
    daily_quota integer DEFAULT 5000 NOT NULL,
    monthly_quota integer DEFAULT 100000 NOT NULL,
    daily_budget numeric(12,4) DEFAULT 1000.0000 NOT NULL,
    monthly_budget numeric(12,4) DEFAULT 25000.0000 NOT NULL,
    budget_policy character varying(30) DEFAULT 'PAUSE'::character varying NOT NULL,
    institution_timezone character varying(80) DEFAULT 'Asia/Kolkata'::character varying NOT NULL,
    enable_queue_processing boolean DEFAULT true NOT NULL,
    enable_priority_queue boolean DEFAULT true NOT NULL,
    enable_quiet_hours boolean DEFAULT false NOT NULL,
    quiet_hours_start character varying(10) DEFAULT '21:00'::character varying,
    quiet_hours_end character varying(10) DEFAULT '07:00'::character varying,
    enable_auto_retry boolean DEFAULT true NOT NULL,
    max_retries integer DEFAULT 3 NOT NULL,
    retry_delay_seconds integer DEFAULT 60 NOT NULL,
    default_priority character varying(20) DEFAULT 'NORMAL'::character varying NOT NULL,
    sender_override character varying(255),
    is_active boolean DEFAULT true NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.communication_message_attempts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    queue_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    attempt_number integer NOT NULL,
    channel character varying(30) NOT NULL,
    provider character varying(120),
    sender_identity character varying(255),
    started_at timestamp with time zone DEFAULT now() NOT NULL,
    completed_at timestamp with time zone,
    attempt_status character varying(40) NOT NULL,
    http_status integer,
    failure_category character varying(60),
    failure_code character varying(80),
    failure_message text,
    provider_message_id character varying(200),
    provider_response jsonb DEFAULT '{}'::jsonb NOT NULL,
    worker_id character varying(120)
);

CREATE TABLE public.communication_message_queue (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    queue_code character varying(32) DEFAULT ('MQ-'::text || lpad((nextval('public.seq_comm_queue_code'::regclass))::text, 6, '0'::text)) NOT NULL,
    institute_id uuid NOT NULL,
    campus_id uuid,
    batch_id uuid,
    schedule_id uuid,
    source_module character varying(60) DEFAULT 'ANNOUNCEMENTS'::character varying NOT NULL,
    source_entity_id uuid,
    message_type character varying(60) DEFAULT 'DEFAULT'::character varying NOT NULL,
    channel character varying(30) NOT NULL,
    sender_identity character varying(255),
    recipient_user_id uuid,
    recipient_name character varying(200) NOT NULL,
    recipient_type character varying(40) DEFAULT 'USER'::character varying NOT NULL,
    recipient_contact character varying(255),
    recipient_class character varying(80),
    recipient_section character varying(80),
    recipient_department character varying(120),
    message_title character varying(300) NOT NULL,
    email_subject character varying(300),
    message_body text NOT NULL,
    html_body text,
    template_id uuid,
    dynamic_variables jsonb DEFAULT '{}'::jsonb NOT NULL,
    attachments jsonb DEFAULT '[]'::jsonb NOT NULL,
    deep_link text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    schedule_mode character varying(30) DEFAULT 'INSTANT'::character varying NOT NULL,
    scheduled_at timestamp with time zone DEFAULT now() NOT NULL,
    next_attempt_at timestamp with time zone DEFAULT now() NOT NULL,
    frequency character varying(30) DEFAULT 'ONE_TIME'::character varying NOT NULL,
    priority character varying(20) DEFAULT 'NORMAL'::character varying NOT NULL,
    status character varying(40) DEFAULT 'QUEUED'::character varying NOT NULL,
    suppression_reason text,
    attempt_count integer DEFAULT 0 NOT NULL,
    max_attempts integer DEFAULT 3 NOT NULL,
    retry_delay_seconds integer DEFAULT 60 NOT NULL,
    idempotency_key character varying(220),
    provider_name character varying(120),
    provider_message_id character varying(200),
    provider_response jsonb DEFAULT '{}'::jsonb NOT NULL,
    failure_category character varying(60),
    failure_reason text,
    estimated_cost numeric(10,4) DEFAULT 0.0000 NOT NULL,
    actual_cost numeric(10,4),
    worker_id character varying(120),
    locked_until timestamp with time zone,
    approved_by uuid,
    approved_at timestamp with time zone,
    processing_started_at timestamp with time zone,
    submitted_at timestamp with time zone,
    delivered_at timestamp with time zone,
    read_at timestamp with time zone,
    failed_at timestamp with time zone,
    cancelled_at timestamp with time zone,
    expired_at timestamp with time zone,
    last_attempt_at timestamp with time zone,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.communication_queue_batches (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    batch_code character varying(40) NOT NULL,
    institute_id uuid NOT NULL,
    campus_id uuid,
    message_type character varying(60) DEFAULT 'GENERAL_BROADCAST'::character varying NOT NULL,
    channel character varying(30) NOT NULL,
    title character varying(300) NOT NULL,
    audience_type character varying(40),
    audience_summary text,
    total_recipients integer DEFAULT 0 NOT NULL,
    queued_count integer DEFAULT 0 NOT NULL,
    suppressed_count integer DEFAULT 0 NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.communication_rate_limit_windows (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    channel character varying(30) NOT NULL,
    message_type character varying(60) DEFAULT 'DEFAULT'::character varying NOT NULL,
    window_key character varying(80) NOT NULL,
    dispatched_count integer DEFAULT 0 NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.communication_schedules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    schedule_code character varying(40) NOT NULL,
    institute_id uuid NOT NULL,
    campus_id uuid,
    message_type character varying(60) DEFAULT 'GENERAL_BROADCAST'::character varying NOT NULL,
    channel character varying(30) NOT NULL,
    title character varying(300) NOT NULL,
    email_subject character varying(300),
    message_body text NOT NULL,
    html_body text,
    template_id uuid,
    audience_filter jsonb DEFAULT '{}'::jsonb NOT NULL,
    dynamic_variables jsonb DEFAULT '{}'::jsonb NOT NULL,
    frequency character varying(30) DEFAULT 'WEEKLY'::character varying NOT NULL,
    interval_value integer DEFAULT 1 NOT NULL,
    weekdays jsonb DEFAULT '[]'::jsonb NOT NULL,
    day_of_month integer,
    timezone character varying(80) DEFAULT 'Asia/Kolkata'::character varying NOT NULL,
    start_at timestamp with time zone DEFAULT now() NOT NULL,
    end_at timestamp with time zone,
    max_occurrences integer,
    occurrences_created integer DEFAULT 0 NOT NULL,
    next_run_at timestamp with time zone,
    last_run_at timestamp with time zone,
    status character varying(30) DEFAULT 'ACTIVE'::character varying NOT NULL,
    send_rate integer DEFAULT 100 NOT NULL,
    rate_interval character varying(20) DEFAULT 'MINUTE'::character varying NOT NULL,
    priority character varying(20) DEFAULT 'NORMAL'::character varying NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.communication_templates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    template_code character varying(80) NOT NULL,
    template_name character varying(160) NOT NULL,
    message_type character varying(60) DEFAULT 'GENERAL_BROADCAST'::character varying NOT NULL,
    channel character varying(30) DEFAULT 'ALL'::character varying NOT NULL,
    language character varying(30) DEFAULT 'English'::character varying NOT NULL,
    subject character varying(300),
    body text NOT NULL,
    html_body text,
    available_variables jsonb DEFAULT '[]'::jsonb NOT NULL,
    provider_template_id character varying(120),
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.compliance_certificates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    certificate_code character varying(50) NOT NULL,
    title character varying(255) NOT NULL,
    category character varying(60) DEFAULT 'Fire Safety'::character varying NOT NULL,
    issuing_authority character varying(200) NOT NULL,
    certificate_number character varying(100) NOT NULL,
    building_id uuid,
    location_display character varying(150) DEFAULT 'All Campus Buildings'::character varying NOT NULL,
    issue_date date NOT NULL,
    expiry_date date NOT NULL,
    status character varying(30) DEFAULT 'Valid'::character varying NOT NULL,
    document_url text,
    notes text,
    reminder_days_before integer DEFAULT 30 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by uuid
);

CREATE TABLE public.contact_assignment_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    query_id uuid NOT NULL,
    institute_id uuid,
    previous_assigned_to uuid,
    new_assigned_to uuid,
    previous_team character varying(120),
    new_team character varying(120),
    previous_department character varying(80),
    new_department character varying(80),
    assigned_by uuid,
    reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.contact_automation_rules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    rule_name character varying(160) NOT NULL,
    description text,
    trigger_event character varying(60) DEFAULT 'ON_ENQUIRY_SUBMITTED'::character varying NOT NULL,
    condition_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    action_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    execution_order integer DEFAULT 10 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.contact_department_mappings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    department_code character varying(80) NOT NULL,
    category_code character varying(80) NOT NULL,
    subject_label character varying(160) NOT NULL,
    description text,
    head_profile_id uuid,
    team_name character varying(120),
    default_priority character varying(30) DEFAULT 'Medium'::character varying NOT NULL,
    auto_assign_mode character varying(40) DEFAULT 'DEPARTMENT_HEAD'::character varying NOT NULL,
    notification_emails jsonb DEFAULT '[]'::jsonb NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.contact_enquiry_attachments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    query_id uuid,
    message_id uuid,
    institute_id uuid,
    original_filename text NOT NULL,
    stored_filename text NOT NULL,
    storage_path text NOT NULL,
    mime_type character varying(120) NOT NULL,
    file_size bigint NOT NULL,
    sha256_hash character varying(64) NOT NULL,
    is_public boolean DEFAULT true NOT NULL,
    uploaded_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.contact_enquiry_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    query_id uuid NOT NULL,
    institute_id uuid,
    entry_type character varying(40) DEFAULT 'REPLY'::character varying NOT NULL,
    is_internal boolean DEFAULT false NOT NULL,
    is_draft boolean DEFAULT false NOT NULL,
    sender_type character varying(30) DEFAULT 'STAFF'::character varying NOT NULL,
    sender_profile_id uuid,
    sender_name text,
    sender_email text,
    recipient_email text,
    subject text,
    body_html text,
    body_text text,
    attachments jsonb DEFAULT '[]'::jsonb NOT NULL,
    template_id uuid,
    scheduled_at timestamp with time zone,
    mq_message_id uuid,
    delivery_status character varying(40) DEFAULT 'SENT'::character varying,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.contact_page_configs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    draft_config jsonb DEFAULT '{}'::jsonb NOT NULL,
    published_config jsonb DEFAULT '{}'::jsonb NOT NULL,
    published_at timestamp with time zone,
    published_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.contact_queries (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    full_name text NOT NULL,
    email text NOT NULL,
    subject text NOT NULL,
    message text NOT NULL,
    status text DEFAULT 'Pending'::text NOT NULL,
    response text,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    created_by uuid,
    updated_by uuid,
    institute_id uuid,
    campus_id uuid,
    reference_number character varying(64),
    country_code character varying(16) DEFAULT '+91'::character varying,
    mobile_number character varying(32),
    category_code character varying(80) DEFAULT 'GENERAL'::character varying,
    department_code character varying(80) DEFAULT 'GENERAL'::character varying,
    form_type character varying(80) DEFAULT 'GENERAL'::character varying,
    priority character varying(30) DEFAULT 'Medium'::character varying,
    source_channel character varying(50) DEFAULT 'Public Contact Form'::character varying,
    assigned_to uuid,
    assigned_team character varying(120),
    assigned_by uuid,
    assigned_at timestamp with time zone,
    first_response_due_at timestamp with time zone,
    resolution_due_at timestamp with time zone,
    first_responded_at timestamp with time zone,
    resolved_at timestamp with time zone,
    closed_at timestamp with time zone,
    sla_status character varying(40) DEFAULT 'On Track'::character varying,
    sla_reminder_sent_at timestamp with time zone,
    sla_escalated_at timestamp with time zone,
    is_spam boolean DEFAULT false NOT NULL,
    is_duplicate boolean DEFAULT false NOT NULL,
    duplicate_of_id uuid,
    is_archived boolean DEFAULT false NOT NULL,
    internal_notes_summary text,
    draft_reply text,
    visitor_ip character varying(64),
    user_agent text,
    language_code character varying(20) DEFAULT 'en'::character varying,
    consent_accepted boolean DEFAULT true NOT NULL,
    reopened_count integer DEFAULT 0 NOT NULL,
    last_activity_at timestamp with time zone DEFAULT now(),
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL
);

CREATE TABLE public.contact_rate_limits (
    identifier_key character varying(200) NOT NULL,
    request_count integer DEFAULT 1 NOT NULL,
    window_start timestamp with time zone DEFAULT now() NOT NULL,
    blocked_until timestamp with time zone
);

CREATE TABLE public.contact_saved_views (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    owner_profile_id uuid,
    view_name character varying(120) NOT NULL,
    is_shared boolean DEFAULT false NOT NULL,
    filters_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    columns_json jsonb DEFAULT '[]'::jsonb NOT NULL,
    is_default boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.contact_sla_policies (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    campus_id uuid,
    policy_name character varying(150) NOT NULL,
    category_code character varying(80),
    department_code character varying(80),
    priority character varying(30),
    first_response_minutes integer DEFAULT 1440 NOT NULL,
    resolution_minutes integer DEFAULT 2880 NOT NULL,
    reminder_before_minutes integer DEFAULT 60 NOT NULL,
    escalate_after_breach_minutes integer DEFAULT 60 NOT NULL,
    escalation_target_profile_id uuid,
    working_hours_only boolean DEFAULT true NOT NULL,
    working_days jsonb DEFAULT '[1, 2, 3, 4, 5, 6]'::jsonb NOT NULL,
    work_start_time time without time zone DEFAULT '09:00:00'::time without time zone NOT NULL,
    work_end_time time without time zone DEFAULT '18:00:00'::time without time zone NOT NULL,
    timezone character varying(64) DEFAULT 'Asia/Kolkata'::character varying NOT NULL,
    holidays jsonb DEFAULT '[]'::jsonb NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    is_default boolean DEFAULT false NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.contact_tracking_otps (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    query_id uuid NOT NULL,
    reference_number character varying(64) NOT NULL,
    contact_identifier text NOT NULL,
    otp_hash character varying(128) NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    verified_at timestamp with time zone,
    attempt_count integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.data_access_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    request_code text NOT NULL,
    institute_id uuid,
    subject_user_id uuid,
    subject_email text NOT NULL,
    subject_type text DEFAULT 'parent_guardian'::text NOT NULL,
    request_type text NOT NULL,
    status text DEFAULT 'submitted'::text NOT NULL,
    description text NOT NULL,
    guardian_verification_status text DEFAULT 'not_required'::text,
    due_at timestamp with time zone DEFAULT (now() + '30 days'::interval) NOT NULL,
    resolution_notes text,
    export_file_path text,
    handled_by uuid,
    completed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    verified_by_method text,
    assigned_to uuid,
    CONSTRAINT data_access_requests_request_type_check CHECK ((request_type = ANY (ARRAY['access'::text, 'correction'::text, 'portability'::text, 'consent_withdrawal'::text, 'erasure'::text]))),
    CONSTRAINT data_access_requests_status_check CHECK ((status = ANY (ARRAY['submitted'::text, 'verifying'::text, 'in_progress'::text, 'completed'::text, 'rejected'::text]))),
    CONSTRAINT data_access_requests_subject_type_check CHECK ((subject_type = ANY (ARRAY['student'::text, 'parent_guardian'::text, 'teacher'::text, 'staff'::text, 'institute_admin'::text])))
);

CREATE TABLE public.data_breach_incidents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    incident_code text NOT NULL,
    title text NOT NULL,
    severity text DEFAULT 'medium'::text NOT NULL,
    status text DEFAULT 'investigating'::text NOT NULL,
    affected_institute_ids uuid[] DEFAULT ARRAY[]::uuid[] NOT NULL,
    affected_records_estimate integer DEFAULT 0 NOT NULL,
    includes_children_data boolean DEFAULT false NOT NULL,
    summary text NOT NULL,
    containment_actions text,
    dpdp_board_notified_at timestamp with time zone,
    principals_notified_at timestamp with time zone,
    reported_by uuid,
    assigned_to uuid,
    detected_at timestamp with time zone DEFAULT now() NOT NULL,
    resolved_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    root_cause text,
    dpo_notes text,
    CONSTRAINT data_breach_incidents_severity_check CHECK ((severity = ANY (ARRAY['low'::text, 'medium'::text, 'high'::text, 'critical'::text]))),
    CONSTRAINT data_breach_incidents_status_check CHECK ((status = ANY (ARRAY['investigating'::text, 'contained'::text, 'notified_board'::text, 'notified_principals'::text, 'resolved'::text, 'closed'::text])))
);

CREATE TABLE public.data_deletion_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    request_code text NOT NULL,
    institute_id uuid,
    target_scope text DEFAULT 'user'::text NOT NULL,
    target_user_id uuid,
    target_email text,
    requester_name text NOT NULL,
    requester_email text NOT NULL,
    reason text NOT NULL,
    status text DEFAULT 'pending_review'::text NOT NULL,
    dependency_report jsonb DEFAULT '{}'::jsonb NOT NULL,
    legal_retention_exception boolean DEFAULT false NOT NULL,
    legal_hold_reason text,
    approved_by uuid,
    executed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT data_deletion_requests_status_check CHECK ((status = ANY (ARRAY['pending_review'::text, 'dependency_checked'::text, 'legal_hold'::text, 'approved'::text, 'executing'::text, 'completed'::text, 'rejected'::text]))),
    CONSTRAINT data_deletion_requests_target_scope_check CHECK ((target_scope = ANY (ARRAY['user'::text, 'institute_tenant'::text, 'module_records'::text])))
);

CREATE TABLE public.data_retention_policies (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    policy_code text NOT NULL,
    data_category text NOT NULL,
    retention_days integer NOT NULL,
    post_expiry_action text DEFAULT 'anonymize'::text NOT NULL,
    legal_basis text NOT NULL,
    applies_to_minors boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT data_retention_policies_post_expiry_action_check CHECK ((post_expiry_action = ANY (ARRAY['anonymize'::text, 'archive'::text, 'hard_delete'::text]))),
    CONSTRAINT data_retention_policies_retention_days_check CHECK ((retention_days >= 1))
);

CREATE TABLE public.document_activity_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id text NOT NULL,
    document_id uuid,
    folder_id uuid,
    user_id uuid,
    action text NOT NULL,
    action_details jsonb DEFAULT '{}'::jsonb,
    ip_address text,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.document_approvals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    document_id uuid NOT NULL,
    institute_id text NOT NULL,
    requester_id uuid NOT NULL,
    approver_id uuid,
    approver_role text,
    status text DEFAULT 'Pending'::text NOT NULL,
    comments text,
    rejection_reason text,
    submitted_at timestamp with time zone DEFAULT now(),
    reviewed_at timestamp with time zone,
    CONSTRAINT document_approvals_status_check CHECK ((status = ANY (ARRAY['Pending'::text, 'In Review'::text, 'Approved'::text, 'Rejected'::text, 'Changes Requested'::text])))
);

CREATE TABLE public.document_favorites (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id text NOT NULL,
    user_id uuid NOT NULL,
    document_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.document_folders (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id text NOT NULL,
    parent_id uuid,
    name text NOT NULL,
    description text,
    category text,
    color text DEFAULT '#2563EB'::text,
    icon text DEFAULT 'folder'::text,
    owner_id uuid,
    is_system boolean DEFAULT false,
    is_deleted boolean DEFAULT false,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.document_recent_activity (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id text NOT NULL,
    user_id uuid NOT NULL,
    document_id uuid NOT NULL,
    activity_type text DEFAULT 'viewed'::text NOT NULL,
    accessed_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.document_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id text NOT NULL,
    requester_id uuid NOT NULL,
    assigned_to_id uuid,
    title text NOT NULL,
    description text,
    category text NOT NULL,
    priority text DEFAULT 'Medium'::text,
    required_by_date date,
    status text DEFAULT 'New'::text NOT NULL,
    fulfilled_document_id uuid,
    response_notes text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT document_requests_priority_check CHECK ((priority = ANY (ARRAY['Low'::text, 'Medium'::text, 'High'::text, 'Urgent'::text]))),
    CONSTRAINT document_requests_status_check CHECK ((status = ANY (ARRAY['New'::text, 'In Progress'::text, 'Awaiting Information'::text, 'Fulfilled'::text, 'Rejected'::text, 'Cancelled'::text])))
);

CREATE TABLE public.document_shares (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    document_id uuid,
    folder_id uuid,
    institute_id text NOT NULL,
    shared_by_id uuid NOT NULL,
    share_type text DEFAULT 'user'::text NOT NULL,
    target_id text,
    target_name text,
    permission_level text DEFAULT 'Viewer'::text NOT NULL,
    allow_download boolean DEFAULT true,
    allow_print boolean DEFAULT true,
    expiry_date timestamp with time zone,
    access_token text,
    password_hash text,
    message text,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT document_shares_permission_level_check CHECK ((permission_level = ANY (ARRAY['Viewer'::text, 'Commenter'::text, 'Editor'::text, 'Manager'::text]))),
    CONSTRAINT document_shares_share_type_check CHECK ((share_type = ANY (ARRAY['user'::text, 'role'::text, 'department'::text, 'class'::text, 'public'::text])))
);

CREATE TABLE public.document_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    document_id uuid NOT NULL,
    version_number integer NOT NULL,
    file_url text NOT NULL,
    file_name text NOT NULL,
    file_size bigint DEFAULT 0,
    mime_type text,
    storage_path text,
    checksum text,
    change_summary text,
    uploaded_by_id uuid,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.documents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    document_type text NOT NULL,
    file_url text NOT NULL,
    file_name text,
    verification_status text DEFAULT 'pending'::text,
    uploaded_at timestamp with time zone DEFAULT now(),
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    rejection_reason text,
    file_size bigint,
    mime_type character varying(100)
);

CREATE TABLE public.emergency_alerts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    user_name text,
    user_role text,
    user_phone text,
    alert_type text DEFAULT 'SOS'::text NOT NULL,
    title text NOT NULL,
    description text,
    address text,
    latitude double precision,
    longitude double precision,
    status text DEFAULT 'Active'::text NOT NULL,
    severity text DEFAULT 'Critical'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    resolved_at timestamp with time zone,
    resolved_by uuid,
    created_by uuid,
    updated_by uuid
);

CREATE TABLE public.emergency_contacts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    title text NOT NULL,
    role_name text NOT NULL,
    phone_number text NOT NULL,
    is_primary boolean DEFAULT false,
    icon_type text DEFAULT 'admin'::text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid
);

CREATE TABLE public.employee_onboarding (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    candidate_id uuid,
    employee_profile_id uuid,
    status text DEFAULT 'Pending'::text NOT NULL,
    joining_date date NOT NULL,
    checklist jsonb DEFAULT '[{"task": "Collect National ID & Address Proof", "completed": false}, {"task": "Background & Credential Verification", "completed": false}, {"task": "Sign Employment Contract & Code of Conduct", "completed": false}, {"task": "Create ERP Profile & Official Email", "completed": false}, {"task": "Assign Institute Timetable & Classes", "completed": false}, {"task": "Issue Biometric & ID Card", "completed": false}]'::jsonb,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    onboarding_code text,
    department text DEFAULT 'Academics'::text,
    designation text DEFAULT 'Teacher'::text,
    employment_type text DEFAULT 'Full-time'::text,
    stage text DEFAULT 'Offer Accepted'::text,
    expected_joining_date date,
    actual_joining_date date,
    reporting_time text DEFAULT '09:00 AM'::text,
    reporting_location text DEFAULT 'Main Campus - HR Dept'::text,
    reporting_manager_id uuid,
    hr_owner_id uuid,
    probation_period_months integer DEFAULT 6,
    work_location text DEFAULT 'Main Campus'::text,
    shift text DEFAULT 'General Shift'::text,
    joining_status text DEFAULT 'Expected'::text,
    reschedule_reason text,
    no_show_reason text,
    satisfaction_score numeric(4,1) DEFAULT 92.0,
    template_name text DEFAULT 'General Staff'::text,
    notes text,
    is_deleted boolean DEFAULT false,
    completed_at timestamp with time zone,
    completion_override_reason text,
    CONSTRAINT chk_employee_onboarding_stage CHECK ((stage = ANY (ARRAY['Offer Accepted'::text, 'Document Collection'::text, 'Orientation'::text, 'IT Setup'::text, 'Training'::text, 'Completed'::text, 'On Hold'::text, 'Cancelled'::text]))),
    CONSTRAINT employee_onboarding_status_check CHECK ((status = ANY (ARRAY['Pending'::text, 'In Progress'::text, 'Completed'::text, 'On Hold'::text, 'Cancelled'::text])))
);

CREATE TABLE public.enterprise_audit_dashboard_metrics (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    total_logs integer DEFAULT 24860 NOT NULL,
    device_commands integer DEFAULT 12430 NOT NULL,
    access_changes integer DEFAULT 1820 NOT NULL,
    configuration_changes integer DEFAULT 3610 NOT NULL,
    system_events integer DEFAULT 5720 NOT NULL,
    security_events integer DEFAULT 280 NOT NULL,
    trend_data jsonb DEFAULT '[]'::jsonb NOT NULL,
    top_activities jsonb DEFAULT '[]'::jsonb NOT NULL,
    user_summary jsonb DEFAULT '[]'::jsonb NOT NULL,
    device_summary jsonb DEFAULT '[]'::jsonb NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.enterprise_audit_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    event_id character varying(64) NOT NULL,
    correlation_id character varying(128) NOT NULL,
    causation_id character varying(128),
    institute_id uuid,
    occurred_at timestamp with time zone DEFAULT now() NOT NULL,
    actor_user_id uuid,
    actor_name character varying(128) NOT NULL,
    actor_role character varying(128) DEFAULT 'Administrator'::character varying,
    event_type character varying(64) NOT NULL,
    event_category character varying(64) NOT NULL,
    action character varying(128) NOT NULL,
    target_type character varying(64) NOT NULL,
    target_name character varying(255) NOT NULL,
    location_name character varying(255) DEFAULT 'Academic Block (A)'::character varying,
    details text NOT NULL,
    result character varying(32) DEFAULT 'Success'::character varying NOT NULL,
    source character varying(32) DEFAULT 'Web'::character varying NOT NULL,
    ip_address character varying(64) DEFAULT '192.168.1.100'::character varying,
    user_agent text DEFAULT 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'::text,
    device_code character varying(64),
    previous_state jsonb DEFAULT '{}'::jsonb,
    new_state jsonb DEFAULT '{}'::jsonb,
    metadata jsonb DEFAULT '{}'::jsonb,
    hash character varying(128),
    previous_hash character varying(128),
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.enterprise_audit_reports (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    report_title character varying(255) NOT NULL,
    report_type character varying(64) NOT NULL,
    requested_by character varying(128) NOT NULL,
    format character varying(16) DEFAULT 'CSV'::character varying NOT NULL,
    date_range character varying(64) NOT NULL,
    records_count integer DEFAULT 0 NOT NULL,
    file_size character varying(32) DEFAULT '0 KB'::character varying NOT NULL,
    download_url text,
    status character varying(32) DEFAULT 'Completed'::character varying NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.enterprise_audit_retention_policies (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    policy_name character varying(128) NOT NULL,
    category character varying(64) NOT NULL,
    retention_days integer DEFAULT 365 NOT NULL,
    auto_archive boolean DEFAULT true NOT NULL,
    archive_storage character varying(128) DEFAULT 'Cold Storage / S3 Glacier'::character varying,
    is_immutable boolean DEFAULT true NOT NULL,
    last_archived_at timestamp with time zone,
    status character varying(32) DEFAULT 'Active'::character varying NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.enterprise_data_operations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    operation_id character varying(64) NOT NULL,
    operation_type character varying(16) NOT NULL,
    module_name character varying(64) NOT NULL,
    file_name character varying(255) NOT NULL,
    file_format character varying(16) NOT NULL,
    file_size_bytes bigint DEFAULT 0,
    records_count integer DEFAULT 0 NOT NULL,
    success_count integer DEFAULT 0 NOT NULL,
    failed_count integer DEFAULT 0 NOT NULL,
    user_id uuid,
    user_name character varying(128) NOT NULL,
    started_at timestamp with time zone DEFAULT now() NOT NULL,
    completed_at timestamp with time zone,
    duration_sec integer DEFAULT 0,
    status character varying(32) DEFAULT 'Completed'::character varying NOT NULL,
    configuration jsonb DEFAULT '{}'::jsonb,
    errors_summary jsonb DEFAULT '[]'::jsonb,
    download_url text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT enterprise_data_operations_file_format_check CHECK (((file_format)::text = ANY ((ARRAY['XLSX'::character varying, 'CSV'::character varying, 'JSON'::character varying, 'ZIP'::character varying])::text[]))),
    CONSTRAINT enterprise_data_operations_operation_type_check CHECK (((operation_type)::text = ANY ((ARRAY['Import'::character varying, 'Export'::character varying])::text[]))),
    CONSTRAINT enterprise_data_operations_status_check CHECK (((status)::text = ANY ((ARRAY['Completed'::character varying, 'Processing'::character varying, 'Failed'::character varying, 'Cancelled'::character varying])::text[])))
);

CREATE TABLE public.enterprise_data_templates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    template_name character varying(128) NOT NULL,
    template_type character varying(16) NOT NULL,
    module_name character varying(64) NOT NULL,
    file_format character varying(16) DEFAULT 'XLSX'::character varying NOT NULL,
    description text,
    required_columns jsonb DEFAULT '[]'::jsonb,
    optional_columns jsonb DEFAULT '[]'::jsonb,
    version character varying(16) DEFAULT 'v1.0'::character varying,
    download_url text,
    is_active boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT enterprise_data_templates_template_type_check CHECK (((template_type)::text = ANY ((ARRAY['Import'::character varying, 'Export'::character varying])::text[])))
);

CREATE TABLE public.enterprise_import_export_metrics (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    total_operations integer DEFAULT 482 NOT NULL,
    imports_count integer DEFAULT 268 NOT NULL,
    imports_percentage numeric(5,2) DEFAULT 55.60 NOT NULL,
    exports_count integer DEFAULT 214 NOT NULL,
    exports_percentage numeric(5,2) DEFAULT 44.40 NOT NULL,
    successful_count integer DEFAULT 460 NOT NULL,
    successful_percentage numeric(5,2) DEFAULT 95.40 NOT NULL,
    failed_count integer DEFAULT 22 NOT NULL,
    failed_percentage numeric(5,2) DEFAULT 4.60 NOT NULL,
    last_operation_at timestamp with time zone DEFAULT '2025-01-10 14:18:00+00'::timestamp with time zone,
    trend_history jsonb DEFAULT '[]'::jsonb,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.enterprise_mapping_profiles (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    profile_name character varying(128) NOT NULL,
    module_name character varying(64) NOT NULL,
    mappings jsonb DEFAULT '{}'::jsonb,
    value_transformers jsonb DEFAULT '{}'::jsonb,
    validation_rules jsonb DEFAULT '[]'::jsonb,
    is_default boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.enterprise_scheduled_exports (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    schedule_name character varying(128) NOT NULL,
    module_name character varying(64) NOT NULL,
    file_format character varying(16) DEFAULT 'XLSX'::character varying NOT NULL,
    recurrence character varying(32) DEFAULT 'Daily'::character varying NOT NULL,
    cron_expression character varying(64),
    destination character varying(64) DEFAULT 'Storage & Email'::character varying,
    recipient_email character varying(255),
    is_enabled boolean DEFAULT true,
    last_run_at timestamp with time zone,
    next_run_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.event_registrations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    event_id uuid,
    student_id uuid,
    registered_at timestamp with time zone DEFAULT now(),
    status text DEFAULT 'registered'::text,
    created_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    title text NOT NULL,
    description text,
    event_date date,
    event_time time without time zone,
    venue text,
    banner_url text,
    gradient_colors jsonb,
    max_participants integer,
    current_participants integer DEFAULT 0,
    registration_deadline date,
    is_registration_open boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT now(),
    category text DEFAULT 'General'::text,
    is_mandatory boolean DEFAULT false,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.group_members (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    group_id uuid,
    member_id uuid,
    role text DEFAULT 'member'::text,
    joined_at timestamp with time zone DEFAULT now(),
    institute_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    user_id uuid
);

CREATE TABLE public.groups (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    name text NOT NULL,
    description text,
    created_by uuid,
    avatar_url text,
    is_active boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    is_private boolean DEFAULT false,
    updated_by uuid,
    group_level text DEFAULT 'institute'::text,
    class_name text
);

CREATE TABLE public.hr_document_access (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    document_id uuid NOT NULL,
    grantee_type text NOT NULL,
    grantee_id text NOT NULL,
    can_view boolean DEFAULT true,
    can_download boolean DEFAULT true,
    can_edit boolean DEFAULT false,
    granted_by uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT hr_document_access_grantee_type_check CHECK ((grantee_type = ANY (ARRAY['USER'::text, 'ROLE'::text, 'DEPARTMENT'::text])))
);

CREATE TABLE public.hr_document_activity (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    entity_type text NOT NULL,
    entity_id uuid NOT NULL,
    action text NOT NULL,
    old_value jsonb,
    new_value jsonb,
    performed_by uuid,
    performer_name text,
    performer_role text,
    ip_address text,
    user_agent text,
    summary text NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT hr_document_activity_entity_type_check CHECK ((entity_type = ANY (ARRAY['POLICY'::text, 'DOCUMENT'::text, 'ACKNOWLEDGEMENT'::text, 'TEMPLATE'::text, 'CATEGORY'::text])))
);

CREATE TABLE public.hr_document_categories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    name text NOT NULL,
    code text NOT NULL,
    description text,
    icon text DEFAULT 'folder_outlined'::text,
    color_hex text DEFAULT '#4F46E5'::text,
    bg_color_hex text DEFAULT '#EEF2FF'::text,
    sort_order integer DEFAULT 0,
    is_active boolean DEFAULT true,
    is_system boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.hr_document_templates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    template_code text NOT NULL,
    template_name text NOT NULL,
    template_type text DEFAULT 'Offer Letter'::text NOT NULL,
    description text,
    category_id uuid,
    category_name text DEFAULT 'General'::text,
    content_html text,
    variables jsonb DEFAULT '[]'::jsonb,
    is_active boolean DEFAULT true,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    is_preset boolean DEFAULT false,
    is_system boolean DEFAULT false
);

CREATE TABLE public.hr_document_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    document_id uuid NOT NULL,
    version_number text NOT NULL,
    file_name text NOT NULL,
    file_extension text,
    file_size_bytes bigint DEFAULT 0,
    storage_path text NOT NULL,
    change_summary text,
    uploaded_by uuid,
    uploaded_by_name text,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.hr_documents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    document_name text NOT NULL,
    document_code text,
    document_type text DEFAULT 'HR Document'::text NOT NULL,
    category_id uuid,
    category_name text DEFAULT 'General'::text NOT NULL,
    description text,
    owner_id uuid,
    owner_name text,
    department text DEFAULT 'All Departments'::text,
    linked_employee_id uuid,
    linked_employee_name text,
    linked_policy_id uuid,
    current_version text DEFAULT '1.0'::text NOT NULL,
    file_name text,
    file_extension text,
    file_type text DEFAULT 'PDF'::text,
    file_size_bytes bigint DEFAULT 0,
    storage_path text,
    download_url text,
    access_level text DEFAULT 'INSTITUTE_WIDE'::text NOT NULL,
    tags text[] DEFAULT '{}'::text[],
    issue_date date,
    expiry_date date,
    review_date date,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    is_archived boolean DEFAULT false,
    archived_at timestamp with time zone,
    is_deleted boolean DEFAULT false,
    deleted_at timestamp with time zone,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT hr_documents_access_level_check CHECK ((access_level = ANY (ARRAY['PRIVATE'::text, 'HR_ONLY'::text, 'MANAGEMENT'::text, 'DEPARTMENT'::text, 'SELECTED_USERS'::text, 'INSTITUTE_WIDE'::text]))),
    CONSTRAINT hr_documents_document_type_check CHECK ((document_type = ANY (ARRAY['Employee Document'::text, 'HR Document'::text, 'Compliance Document'::text, 'Certificate'::text, 'Contract'::text, 'Joining Document'::text, 'Identity/Verification'::text, 'Training Certificate'::text, 'Medical/Fitness'::text, 'Legal Document'::text, 'Template'::text, 'Other'::text]))),
    CONSTRAINT hr_documents_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'EXPIRING_SOON'::text, 'EXPIRED'::text, 'REVIEW_DUE'::text, 'ARCHIVED'::text])))
);

CREATE TABLE public.hr_policies (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    policy_code text NOT NULL,
    title text NOT NULL,
    category_id uuid,
    category_name text DEFAULT 'General'::text NOT NULL,
    description text,
    department text DEFAULT 'All Departments'::text,
    policy_owner_id uuid,
    policy_owner_name text,
    current_version text DEFAULT '1.0'::text NOT NULL,
    status text DEFAULT 'DRAFT'::text NOT NULL,
    rejection_reason text,
    effective_date date,
    review_date date,
    expiry_date date,
    review_frequency_months integer DEFAULT 12,
    audience_type text DEFAULT 'Entire Institute'::text,
    acknowledgement_required boolean DEFAULT false,
    acknowledgement_mandatory boolean DEFAULT false,
    acknowledgement_deadline date,
    allow_digital_acknowledgement boolean DEFAULT true,
    published_at timestamp with time zone,
    scheduled_publish_at timestamp with time zone,
    archived_at timestamp with time zone,
    is_deleted boolean DEFAULT false,
    deleted_at timestamp with time zone,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    reviewer_id uuid,
    reviewer_name text,
    reviewer_role text,
    audience_target text,
    submitted_for_review_at timestamp with time zone,
    approved_at timestamp with time zone,
    approved_by uuid,
    approved_by_name text,
    CONSTRAINT hr_policies_audience_type_check CHECK ((audience_type = ANY (ARRAY['Entire Institute'::text, 'Specific Branch'::text, 'Department'::text, 'Role'::text, 'Designation'::text, 'Employment Type'::text, 'Selected Users'::text]))),
    CONSTRAINT hr_policies_status_check CHECK ((status = ANY (ARRAY['DRAFT'::text, 'PENDING_REVIEW'::text, 'APPROVED'::text, 'PUBLISHED'::text, 'ACTIVE'::text, 'SCHEDULED'::text, 'EXPIRED'::text, 'ARCHIVED'::text, 'REJECTED'::text])))
);

CREATE TABLE public.hr_policy_acknowledgements (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    policy_id uuid NOT NULL,
    version_number text NOT NULL,
    user_id uuid NOT NULL,
    user_name text,
    user_email text,
    user_role text,
    department text,
    assigned_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    deadline date,
    status text DEFAULT 'PENDING'::text NOT NULL,
    is_mandatory boolean DEFAULT true,
    viewed_at timestamp with time zone,
    acknowledged_at timestamp with time zone,
    signature_text text,
    ip_address text,
    user_agent text,
    comment text,
    reminder_count integer DEFAULT 0,
    last_reminder_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT hr_policy_acknowledgements_status_check CHECK ((status = ANY (ARRAY['PENDING'::text, 'VIEWED'::text, 'ACKNOWLEDGED'::text, 'OVERDUE'::text, 'DECLINED'::text])))
);

CREATE TABLE public.hr_policy_approvals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    policy_id uuid NOT NULL,
    version_number text NOT NULL,
    from_status text NOT NULL,
    to_status text NOT NULL,
    performed_by uuid,
    performer_name text,
    performer_role text,
    comments text,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.hr_policy_attachments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    policy_id uuid NOT NULL,
    version_id uuid,
    file_name text NOT NULL,
    file_type text DEFAULT 'PDF'::text NOT NULL,
    file_size_bytes bigint DEFAULT 0,
    storage_path text NOT NULL,
    download_url text,
    created_by uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.hr_policy_audience (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    policy_id uuid NOT NULL,
    target_type text NOT NULL,
    target_value text NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.hr_policy_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    policy_id uuid NOT NULL,
    version_number text NOT NULL,
    title text NOT NULL,
    description text,
    content_html text,
    content_json jsonb DEFAULT '{}'::jsonb,
    change_summary text,
    status text DEFAULT 'DRAFT'::text NOT NULL,
    effective_date date,
    created_by uuid,
    created_by_name text,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.hr_training_activity (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    entity_type text NOT NULL,
    entity_id text NOT NULL,
    action text NOT NULL,
    summary text,
    details text,
    old_value jsonb DEFAULT '{}'::jsonb,
    new_value jsonb DEFAULT '{}'::jsonb,
    performed_by uuid,
    performer_name text,
    performer_role text,
    user_id uuid,
    user_name text,
    user_role text,
    ip_address text,
    user_agent text,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.hr_training_attendance (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    session_id uuid NOT NULL,
    enrollment_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    status text DEFAULT 'Present'::text NOT NULL,
    check_in_time timestamp with time zone,
    marked_by uuid,
    notes text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    attendance_status text,
    recorded_by uuid,
    recorded_at timestamp with time zone DEFAULT now(),
    remarks text
);

CREATE TABLE public.hr_training_categories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    name text NOT NULL,
    code text NOT NULL,
    description text,
    icon text DEFAULT 'institute_outlined'::text,
    color_hex text DEFAULT '#4F46E5'::text,
    is_system boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid
);

CREATE TABLE public.hr_training_certificates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    certificate_number text NOT NULL,
    program_id uuid NOT NULL,
    enrollment_id uuid,
    employee_id uuid NOT NULL,
    employee_name text NOT NULL,
    program_title text NOT NULL,
    issue_date date DEFAULT CURRENT_DATE NOT NULL,
    expiry_date date,
    status text DEFAULT 'VALID'::text,
    certificate_url text,
    issued_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.hr_training_enrollments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    program_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    employee_code text,
    employee_name text NOT NULL,
    employee_email text,
    department text,
    designation text,
    avatar_url text,
    assigned_at timestamp with time zone DEFAULT now(),
    assigned_by uuid,
    assignment_source text DEFAULT 'Manual'::text,
    status text DEFAULT 'Assigned'::text,
    progress_pct numeric(5,2) DEFAULT 0.0,
    attended_sessions_count integer DEFAULT 0,
    assessment_score numeric(5,2),
    assessment_status text DEFAULT 'Pending'::text,
    completed_at timestamp with time zone,
    certificate_id uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    progress_percentage numeric DEFAULT 0.0,
    is_mandatory boolean DEFAULT false,
    enrolled_at timestamp with time zone DEFAULT now(),
    attendance_status text DEFAULT 'PENDING'::text,
    certificate_status text DEFAULT 'NOT_ISSUED'::text
);

CREATE TABLE public.hr_training_feedback (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    program_id uuid NOT NULL,
    employee_id uuid NOT NULL,
    employee_name text,
    rating integer NOT NULL,
    trainer_rating integer,
    content_rating integer,
    feedback_text text,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT hr_training_feedback_content_rating_check CHECK (((content_rating >= 1) AND (content_rating <= 5))),
    CONSTRAINT hr_training_feedback_rating_check CHECK (((rating >= 1) AND (rating <= 5))),
    CONSTRAINT hr_training_feedback_trainer_rating_check CHECK (((trainer_rating >= 1) AND (trainer_rating <= 5)))
);

CREATE TABLE public.hr_training_learning_path_courses (
    learning_path_id uuid NOT NULL,
    program_id uuid NOT NULL,
    sequence_order integer DEFAULT 1
);

CREATE TABLE public.hr_training_learning_paths (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    title text NOT NULL,
    subtitle text,
    icon text DEFAULT 'institute_outlined'::text,
    color_hex text DEFAULT '#4F46E5'::text,
    target_audience text,
    total_courses integer DEFAULT 20,
    completed_courses integer DEFAULT 15,
    progress_percentage integer DEFAULT 75,
    enrolled_count integer DEFAULT 0,
    status text DEFAULT 'ACTIVE'::text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid
);

CREATE TABLE public.hr_training_materials (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    program_id uuid NOT NULL,
    title text NOT NULL,
    material_type text DEFAULT 'PDF'::text,
    file_url text NOT NULL,
    external_link text,
    file_size_bytes bigint DEFAULT 0,
    file_size_display text DEFAULT '1.5 MB'::text,
    uploaded_by uuid,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.hr_training_programs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    program_code text NOT NULL,
    title text NOT NULL,
    category_id uuid,
    category_name text,
    training_type text DEFAULT 'Professional Development'::text,
    description text,
    is_mandatory boolean DEFAULT false,
    trainer_type text DEFAULT 'Internal'::text,
    trainer_name text,
    trainer_id uuid,
    provider_name text,
    target_audience text DEFAULT 'All Staff'::text,
    target_departments jsonb DEFAULT '[]'::jsonb,
    target_designations jsonb DEFAULT '[]'::jsonb,
    mode text DEFAULT 'Online'::text,
    location_or_link text,
    start_date date NOT NULL,
    end_date date,
    start_time time without time zone,
    end_time time without time zone,
    duration_hours numeric(5,1) DEFAULT 2.0,
    duration_display text DEFAULT '2 Hours'::text,
    capacity integer DEFAULT 50,
    enrolled_count integer DEFAULT 0,
    completed_count integer DEFAULT 0,
    completion_rate numeric(5,2) DEFAULT 0.0,
    assessment_type text DEFAULT 'None'::text,
    has_certificate boolean DEFAULT true,
    certificate_validity_type text DEFAULT 'Permanent'::text,
    certificate_validity_months integer DEFAULT 12,
    budget_cost numeric(12,2) DEFAULT 0.0,
    budget_category text,
    status text DEFAULT 'UPCOMING'::text,
    notes text,
    is_deleted boolean DEFAULT false,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    passing_score numeric(5,2) DEFAULT 70.0
);

CREATE TABLE public.hr_training_sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    program_id uuid NOT NULL,
    session_title text NOT NULL,
    session_date date NOT NULL,
    start_time time without time zone,
    end_time time without time zone,
    time_display text DEFAULT '10:00 AM - 12:00 PM'::text,
    trainer_name text,
    location_or_link text,
    mode text DEFAULT 'Offline'::text,
    capacity integer DEFAULT 50,
    enrolled_count integer DEFAULT 0,
    attendance_count integer DEFAULT 0,
    status text DEFAULT 'Scheduled'::text,
    notes text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid
);

CREATE TABLE public.hr_training_skill_gaps (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    department text NOT NULL,
    designation text DEFAULT 'All'::text,
    skill_area text NOT NULL,
    required_training_title text NOT NULL,
    topic text,
    required_proficiency text DEFAULT 'Intermediate'::text,
    current_proficiency text DEFAULT 'Beginner'::text,
    employees_count integer DEFAULT 1,
    identified_employees_count integer DEFAULT 1,
    urgency text DEFAULT 'Medium'::text,
    priority text DEFAULT 'MEDIUM'::text,
    status text DEFAULT 'Identified'::text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.infra_alerts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    title text NOT NULL,
    severity character varying(20) DEFAULT 'warning'::character varying NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.infra_institute_metrics (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    log_date date DEFAULT CURRENT_DATE NOT NULL,
    avg_response_time_ms integer DEFAULT 100 NOT NULL,
    request_count_24h bigint DEFAULT 0 NOT NULL,
    storage_used_bytes bigint DEFAULT 0 NOT NULL,
    storage_total_bytes bigint DEFAULT '214748364800'::bigint NOT NULL,
    status character varying(20) DEFAULT 'healthy'::character varying NOT NULL,
    uptime_percentage double precision DEFAULT 100.0 NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.infra_servers (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name character varying(100) NOT NULL,
    ip_address character varying(45) NOT NULL,
    region character varying(50) NOT NULL,
    status character varying(20) DEFAULT 'healthy'::character varying NOT NULL,
    cpu_usage double precision DEFAULT 0.0 NOT NULL,
    memory_usage double precision DEFAULT 0.0 NOT NULL,
    disk_usage double precision DEFAULT 0.0 NOT NULL,
    network_in_out double precision DEFAULT 0.0 NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.infra_services (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name character varying(100) NOT NULL,
    status character varying(20) DEFAULT 'operational'::character varying NOT NULL,
    uptime_percentage double precision DEFAULT 100.0 NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.institution_xp_wallets (
    institute_id uuid NOT NULL,
    available_xp integer DEFAULT 0 NOT NULL,
    lifetime_xp integer DEFAULT 0 NOT NULL,
    spent_xp integer DEFAULT 0 NOT NULL,
    reserved_xp integer DEFAULT 0 NOT NULL,
    normalized_score numeric(10,2) DEFAULT 0.0 NOT NULL,
    participation_rate numeric(5,2) DEFAULT 0.0 NOT NULL,
    engagement_score numeric(5,2) DEFAULT 0.0 NOT NULL,
    current_level_number integer DEFAULT 1 NOT NULL,
    current_level_name character varying(100) DEFAULT 'Silver Institution'::character varying,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT institution_xp_wallets_available_xp_check CHECK ((available_xp >= 0)),
    CONSTRAINT institution_xp_wallets_lifetime_xp_check CHECK ((lifetime_xp >= 0)),
    CONSTRAINT institution_xp_wallets_reserved_xp_check CHECK ((reserved_xp >= 0)),
    CONSTRAINT institution_xp_wallets_spent_xp_check CHECK ((spent_xp >= 0))
);

CREATE TABLE public.invigilator_actions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    exam_id uuid NOT NULL,
    session_id uuid,
    candidate_id uuid,
    actor_id uuid,
    actor_name text,
    actor_role text,
    action_type character varying(50) NOT NULL,
    scope character varying(20) DEFAULT 'candidate'::character varying NOT NULL,
    reason text,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    idempotency_key character varying(120),
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.it_support_ticket_attachments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    ticket_id uuid NOT NULL,
    file_name text NOT NULL,
    file_url text NOT NULL,
    file_type text,
    file_size integer NOT NULL,
    uploaded_by uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.it_support_ticket_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    ticket_id uuid NOT NULL,
    sender_id uuid NOT NULL,
    message text NOT NULL,
    message_type text DEFAULT 'conversation'::text NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT it_support_ticket_messages_message_type_check CHECK ((message_type = ANY (ARRAY['conversation'::text, 'note'::text])))
);

CREATE TABLE public.it_support_tickets (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    ticket_code character varying(50) NOT NULL,
    institute_id uuid,
    subject text NOT NULL,
    description text,
    category text NOT NULL,
    priority text NOT NULL,
    status text DEFAULT 'Open'::text NOT NULL,
    requested_by_id uuid NOT NULL,
    assigned_to_id uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    created_by uuid,
    updated_by uuid,
    sla_due_at timestamp with time zone,
    escalated_to_platform_user_id uuid,
    escalation_level integer DEFAULT 0 NOT NULL,
    resolution_summary text,
    resolved_at timestamp with time zone,
    first_response_at timestamp with time zone,
    source_portal text DEFAULT 'institute'::text NOT NULL,
    CONSTRAINT it_support_tickets_category_check CHECK ((category = ANY (ARRAY['Login / Access'::text, 'Academics'::text, 'Fees'::text, 'Documents'::text, 'Notifications'::text, 'Library'::text, 'Transport'::text, 'Performance'::text, 'User Management'::text, 'System'::text, 'Others'::text]))),
    CONSTRAINT it_support_tickets_priority_check CHECK ((priority = ANY (ARRAY['Low'::text, 'Medium'::text, 'High'::text, 'Critical'::text]))),
    CONSTRAINT it_support_tickets_status_check CHECK ((status = ANY (ARRAY['Open'::text, 'In Progress'::text, 'Pending User'::text, 'Escalated'::text, 'Resolved'::text, 'Closed'::text])))
);

CREATE TABLE public.knowledge_base (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    subject text,
    grade text,
    source text,
    content text,
    embedding public.vector(1536),
    metadata jsonb,
    created_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    title text,
    category text,
    is_public boolean DEFAULT false NOT NULL,
    content_type character varying(50) DEFAULT 'HELP_ARTICLE'::character varying NOT NULL,
    status character varying(30) DEFAULT 'PUBLISHED'::character varying NOT NULL,
    summary text,
    tags jsonb DEFAULT '[]'::jsonb NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    indexing_status character varying(30) DEFAULT 'INDEXED'::character varying NOT NULL
);

CREATE TABLE public.leave_applications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    applicant_id uuid,
    applicant_role text,
    leave_type text NOT NULL,
    start_date date NOT NULL,
    end_date date NOT NULL,
    reason text NOT NULL,
    attachment_url text,
    status text DEFAULT 'pending'::text,
    approved_by uuid,
    approved_at timestamp with time zone,
    remarks text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    rejection_reason text,
    reviewed_by uuid,
    reviewed_at timestamp with time zone,
    duration_days integer GENERATED ALWAYS AS (((end_date - start_date) + 1)) STORED,
    created_by uuid,
    updated_by uuid,
    request_code character varying(50),
    leave_type_id uuid,
    half_day_type character varying(50) DEFAULT 'FULL_DAY'::character varying,
    manager_id uuid,
    contact_number character varying(50),
    applied_at timestamp with time zone DEFAULT now(),
    billable_days numeric(5,1) DEFAULT NULL::numeric,
    holidays_count integer DEFAULT 0,
    overlap_days_count integer DEFAULT 0,
    CONSTRAINT leave_applications_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text, 'cancelled'::text])))
);

CREATE TABLE public.leave_audit_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    action character varying(100) NOT NULL,
    entity_type character varying(50) NOT NULL,
    entity_id uuid,
    actor_id uuid,
    old_value jsonb,
    new_value jsonb,
    reason text,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.leave_balances (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid NOT NULL,
    leave_type_id uuid NOT NULL,
    academic_year character varying(20) DEFAULT '2026-2027'::character varying,
    allocated_days numeric(5,1) DEFAULT 12.0,
    used_days numeric(5,1) DEFAULT 0.0,
    pending_days numeric(5,1) DEFAULT 0.0,
    carried_forward_days numeric(5,1) DEFAULT 0.0,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.leave_types (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    name character varying(100) NOT NULL,
    code character varying(20) NOT NULL,
    category character varying(50) DEFAULT 'PAID'::character varying,
    annual_entitlement numeric(5,1) DEFAULT 12.0,
    monthly_accrual boolean DEFAULT false,
    carry_forward_allowed boolean DEFAULT true,
    max_carry_forward numeric(5,1) DEFAULT 5.0,
    encashment_allowed boolean DEFAULT false,
    max_encashable numeric(5,1) DEFAULT 0.0,
    doc_required boolean DEFAULT false,
    doc_required_after_days numeric(4,1) DEFAULT 2.0,
    min_notice_days integer DEFAULT 0,
    max_consecutive_days integer DEFAULT 15,
    allow_half_day boolean DEFAULT true,
    applicable_roles text[] DEFAULT ARRAY['teacher'::text, 'staff'::text, 'admin'::text, 'driver'::text, 'librarian'::text, 'hr'::text, 'student'::text],
    color_hex character varying(20) DEFAULT '#4F46E5'::character varying,
    is_active boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.live_broadcasts (
    id integer NOT NULL,
    broadcast_code character varying(50) NOT NULL,
    legacy_inst_num integer DEFAULT 1 NOT NULL,
    live_class_id integer,
    title character varying(255) NOT NULL,
    description text,
    category character varying(100) DEFAULT 'Education'::character varying,
    privacy character varying(50) DEFAULT 'Public'::character varying,
    stream_quality character varying(50) DEFAULT '1080p (Full HD)'::character varying,
    bitrate_mode character varying(50) DEFAULT 'Auto (Recommended)'::character varying,
    target_bitrate_kbps integer DEFAULT 4500,
    target_fps integer DEFAULT 30,
    status character varying(50) DEFAULT 'scheduled'::character varying NOT NULL,
    started_at timestamp with time zone,
    ended_at timestamp with time zone,
    current_duration_seconds integer DEFAULT 0,
    current_viewers integer DEFAULT 0,
    total_views integer DEFAULT 0,
    peak_viewers integer DEFAULT 0,
    likes_count integer DEFAULT 0,
    stream_health character varying(50) DEFAULT 'Good'::character varying,
    resolution character varying(50) DEFAULT '1080p'::character varying,
    actual_bitrate_kbps integer DEFAULT 4500,
    actual_fps integer DEFAULT 30,
    egress_id character varying(100),
    recording_id integer,
    recording_url character varying(500),
    scheduled_start_time timestamp with time zone,
    class_subject_label character varying(150),
    metadata jsonb DEFAULT '{}'::jsonb,
    created_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP,
    institute_id uuid,
    session_id uuid,
    host_name character varying(255),
    meeting_mode character varying(32) DEFAULT 'online'::character varying,
    source_mode character varying(32) DEFAULT 'camera'::character varying,
    livekit_room_name character varying(180),
    is_mic_active boolean DEFAULT false,
    is_cam_active boolean DEFAULT false,
    is_screen_active boolean DEFAULT false,
    is_whiteboard_active boolean DEFAULT false,
    egress_status character varying(64) DEFAULT 'idle'::character varying,
    rtmp_egress_id character varying(150)
);

CREATE TABLE public.live_chat_agent_profiles (
    profile_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    availability character varying(30) DEFAULT 'Available'::character varying NOT NULL,
    is_enabled boolean DEFAULT true NOT NULL,
    max_concurrent_chats integer DEFAULT 5 NOT NULL,
    departments jsonb DEFAULT '["GENERAL", "STUDENT_AFFAIRS", "ACCOUNTS_FINANCE", "IT_INFRA"]'::jsonb NOT NULL,
    working_hours jsonb DEFAULT '{"end": "18:00", "days": [1, 2, 3, 4, 5, 6], "start": "09:00"}'::jsonb NOT NULL,
    notification_prefs jsonb DEFAULT '{"email": true, "sound": true, "in_app": true}'::jsonb NOT NULL,
    last_assigned_at timestamp with time zone,
    last_seen_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.live_chat_assignment_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    conversation_id uuid NOT NULL,
    institute_id uuid,
    previous_agent_id uuid,
    new_agent_id uuid,
    previous_team_id uuid,
    new_team_id uuid,
    strategy character varying(40),
    assigned_by uuid,
    reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.live_chat_attachments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    conversation_id uuid,
    institute_id uuid,
    original_filename text NOT NULL,
    stored_filename text NOT NULL,
    storage_path text NOT NULL,
    mime_type character varying(120) NOT NULL,
    file_size bigint NOT NULL,
    sha256_hash character varying(64) NOT NULL,
    uploaded_by_visitor_id uuid,
    uploaded_by_agent_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.live_chat_automation_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    rule_id uuid,
    conversation_id uuid,
    institute_id uuid,
    trigger_event character varying(60) NOT NULL,
    execution_key character varying(160) NOT NULL,
    action_result jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.live_chat_automation_rules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    campus_id uuid,
    rule_name character varying(160) NOT NULL,
    description text,
    trigger_event character varying(60) DEFAULT 'ON_MESSAGE'::character varying NOT NULL,
    condition_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    action_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    execution_order integer DEFAULT 10 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.live_chat_configs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    draft_config jsonb DEFAULT '{}'::jsonb NOT NULL,
    published_config jsonb DEFAULT '{}'::jsonb NOT NULL,
    prompt_history jsonb DEFAULT '[]'::jsonb NOT NULL,
    published_at timestamp with time zone,
    published_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.live_chat_conversations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    campus_id uuid,
    visitor_id uuid NOT NULL,
    reference_number character varying(64) NOT NULL,
    mode character varying(30) DEFAULT 'AI_ASSISTANT'::character varying NOT NULL,
    status character varying(40) DEFAULT 'Open'::character varying NOT NULL,
    handover_status character varying(50) DEFAULT 'AI_ACTIVE'::character varying NOT NULL,
    priority character varying(30) DEFAULT 'Medium'::character varying NOT NULL,
    category_code character varying(80) DEFAULT 'GENERAL'::character varying,
    department_code character varying(80) DEFAULT 'GENERAL'::character varying,
    source_channel character varying(50) DEFAULT 'Website Chat'::character varying NOT NULL,
    source_page text DEFAULT '/'::text,
    assigned_agent_id uuid,
    assigned_team_id uuid,
    assigned_at timestamp with time zone,
    agent_joined_at timestamp with time zone,
    ai_handled boolean DEFAULT true NOT NULL,
    agent_handled boolean DEFAULT false NOT NULL,
    ai_summary jsonb,
    ai_summary_verified boolean DEFAULT false NOT NULL,
    first_response_at timestamp with time zone,
    first_response_by character varying(30),
    resolved_at timestamp with time zone,
    closed_at timestamp with time zone,
    sla_due_at timestamp with time zone,
    sla_status character varying(40) DEFAULT 'On Track'::character varying NOT NULL,
    linked_contact_query_id uuid,
    csat_rating integer,
    csat_comment text,
    unread_agent_count integer DEFAULT 0 NOT NULL,
    unread_visitor_count integer DEFAULT 0 NOT NULL,
    last_message_preview text,
    last_activity_at timestamp with time zone DEFAULT now() NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    ring_status character varying(30) DEFAULT 'NONE'::character varying NOT NULL,
    ring_started_at timestamp with time zone,
    ring_expires_at timestamp with time zone,
    ring_target_agent_ids uuid[] DEFAULT ARRAY[]::uuid[] NOT NULL
);

CREATE TABLE public.live_chat_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    conversation_id uuid NOT NULL,
    institute_id uuid,
    sender_type character varying(25) DEFAULT 'VISITOR'::character varying NOT NULL,
    is_internal boolean DEFAULT false NOT NULL,
    sender_agent_id uuid,
    sender_name text DEFAULT 'Visitor'::text NOT NULL,
    body_text text NOT NULL,
    body_html text,
    attachments jsonb DEFAULT '[]'::jsonb NOT NULL,
    quick_actions jsonb DEFAULT '[]'::jsonb NOT NULL,
    knowledge_sources jsonb DEFAULT '[]'::jsonb NOT NULL,
    ai_model text,
    prompt_tokens integer DEFAULT 0,
    completion_tokens integer DEFAULT 0,
    latency_ms integer DEFAULT 0,
    feedback character varying(20),
    feedback_comment text,
    is_read_by_visitor boolean DEFAULT false NOT NULL,
    is_read_by_agent boolean DEFAULT false NOT NULL,
    client_msg_id character varying(100),
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.live_chat_team_members (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    team_id uuid NOT NULL,
    profile_id uuid NOT NULL,
    role_in_team character varying(40) DEFAULT 'AGENT'::character varying NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.live_chat_teams (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    team_name character varying(150) NOT NULL,
    department_code character varying(80) DEFAULT 'GENERAL'::character varying,
    description text,
    max_capacity integer DEFAULT 25 NOT NULL,
    sla_response_minutes integer DEFAULT 15 NOT NULL,
    is_available boolean DEFAULT true NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.live_chat_visitors (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    session_token character varying(128) NOT NULL,
    anonymous_code character varying(40) NOT NULL,
    full_name text,
    email text,
    mobile_number text,
    country text,
    visitor_type character varying(30) DEFAULT 'Anonymous'::character varying NOT NULL,
    current_page text DEFAULT '/'::text,
    entry_page text DEFAULT '/'::text,
    user_agent text,
    device_type character varying(30),
    is_online boolean DEFAULT true NOT NULL,
    is_blocked boolean DEFAULT false NOT NULL,
    visit_count integer DEFAULT 1 NOT NULL,
    first_visit_at timestamp with time zone DEFAULT now() NOT NULL,
    last_seen_at timestamp with time zone DEFAULT now() NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    sender_id uuid,
    receiver_id uuid,
    group_id uuid,
    content text NOT NULL,
    attachment_url text,
    is_read boolean DEFAULT false,
    read_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    message_type character varying(32) DEFAULT 'text'::character varying,
    file_name text,
    file_size bigint,
    reply_to_id uuid,
    reactions jsonb DEFAULT '{}'::jsonb,
    is_pinned boolean DEFAULT false,
    is_edited boolean DEFAULT false,
    edited_at timestamp with time zone,
    deleted_for uuid[] DEFAULT ARRAY[]::uuid[]
);

ALTER TABLE ONLY public.messages REPLICA IDENTITY FULL;

CREATE TABLE public.module_categories (
    name text NOT NULL,
    description text,
    status text DEFAULT 'Active'::text NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.module_requests (
    id text NOT NULL,
    module_id text NOT NULL,
    institute_id uuid NOT NULL,
    requested_by_name text NOT NULL,
    requested_by_email text NOT NULL,
    reason text,
    additional_notes text,
    required_for text,
    expected_users text,
    priority text DEFAULT 'Medium'::text,
    status text DEFAULT 'Pending'::text,
    created_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.modules (
    id text NOT NULL,
    name text NOT NULL,
    description text,
    icon text,
    screens jsonb DEFAULT '[]'::jsonb NOT NULL,
    endpoints jsonb DEFAULT '[]'::jsonb NOT NULL,
    is_enabled boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    category text DEFAULT 'Core'::text,
    type text DEFAULT 'Feature'::text,
    version text DEFAULT 'v1.0.0'::text,
    developed_by text DEFAULT 'Institute ERP Team'::text,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.notice_audit_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    notice_id uuid,
    user_id uuid,
    user_name text,
    user_role text,
    action text NOT NULL,
    details jsonb DEFAULT '{}'::jsonb,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.notice_categories (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    name text NOT NULL,
    code text NOT NULL,
    description text,
    icon text DEFAULT 'notifications'::text,
    color text DEFAULT '#3B82F6'::text,
    is_active boolean DEFAULT true,
    sort_order integer DEFAULT 0,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.notice_recipients (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    notice_id uuid,
    user_id uuid,
    recipient_type text DEFAULT 'individual'::text,
    recipient_role text,
    recipient_class text,
    delivery_status text DEFAULT 'sent'::text,
    delivery_failure_reason text,
    is_read boolean DEFAULT false,
    read_at timestamp with time zone,
    is_acknowledged boolean DEFAULT false,
    acknowledged_at timestamp with time zone,
    acknowledgement_status text DEFAULT 'pending'::text,
    decline_reason text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.notice_registrations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    notice_id uuid,
    student_id uuid,
    registered_at timestamp with time zone DEFAULT now(),
    status text DEFAULT 'registered'::text,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.notices (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    title text NOT NULL,
    content text NOT NULL,
    category text NOT NULL,
    author_id uuid,
    author_name text,
    target_audience text DEFAULT 'all'::text,
    attachment_url text,
    is_pinned boolean DEFAULT false,
    is_urgent boolean DEFAULT false,
    status text DEFAULT 'published'::text,
    scheduled_at timestamp with time zone,
    published_at timestamp with time zone DEFAULT now(),
    expires_at timestamp with time zone,
    target_classes jsonb,
    target_student_ids uuid[],
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    priority text DEFAULT 'normal'::text,
    author_role text DEFAULT 'staff'::text,
    target_scope text DEFAULT 'entire_institute'::text,
    target_roles jsonb DEFAULT '[]'::jsonb,
    target_departments jsonb DEFAULT '[]'::jsonb,
    target_user_ids jsonb DEFAULT '[]'::jsonb,
    timezone text DEFAULT 'Asia/Kolkata'::text,
    requires_acknowledgement boolean DEFAULT false,
    acknowledgement_deadline timestamp with time zone,
    notification_channels jsonb DEFAULT '["in_app"]'::jsonb,
    send_notification_immediately boolean DEFAULT true,
    attachments jsonb DEFAULT '[]'::jsonb,
    links jsonb DEFAULT '[]'::jsonb,
    approval_status text DEFAULT 'approved'::text,
    approved_by uuid,
    approved_at timestamp with time zone,
    rejection_reason text,
    is_recurring boolean DEFAULT false,
    recurrence_rule jsonb,
    parent_notice_id uuid,
    view_count integer DEFAULT 0,
    ack_count integer DEFAULT 0,
    recipient_count integer DEFAULT 0,
    deleted_at timestamp with time zone
);

CREATE TABLE public.notifications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    title text NOT NULL,
    body text NOT NULL,
    type text NOT NULL,
    reference_id uuid,
    reference_type text,
    is_read boolean DEFAULT false,
    priority text DEFAULT 'normal'::text,
    created_at timestamp with time zone DEFAULT now(),
    message text,
    category text,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    status character varying(50) DEFAULT 'New'::character varying
);

CREATE TABLE public.onboarding_activities (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    onboarding_id uuid NOT NULL,
    user_id uuid,
    action text NOT NULL,
    description text NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.onboarding_documents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    onboarding_id uuid NOT NULL,
    document_name text NOT NULL,
    required_for text DEFAULT 'All Employees'::text,
    is_mandatory boolean DEFAULT true,
    status text DEFAULT 'Pending'::text,
    file_url text,
    file_name text,
    file_size_bytes bigint,
    uploaded_at timestamp with time zone,
    verified_by uuid,
    verified_at timestamp with time zone,
    rejection_reason text,
    remarks text,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT onboarding_documents_status_check CHECK ((status = ANY (ARRAY['Not Requested'::text, 'Requested'::text, 'Pending'::text, 'Uploaded'::text, 'Under Review'::text, 'Verified'::text, 'Rejected'::text])))
);

CREATE TABLE public.onboarding_tasks (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    onboarding_id uuid NOT NULL,
    title text NOT NULL,
    category text DEFAULT 'HR'::text,
    assigned_to_id uuid,
    assigned_team text DEFAULT 'HR Team'::text,
    due_date date,
    priority text DEFAULT 'Medium'::text,
    status text DEFAULT 'Pending'::text,
    is_mandatory boolean DEFAULT true,
    completed_at timestamp with time zone,
    completed_by uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT onboarding_tasks_category_check CHECK ((category = ANY (ARRAY['HR'::text, 'IT'::text, 'Administration'::text, 'Department'::text, 'Security'::text]))),
    CONSTRAINT onboarding_tasks_priority_check CHECK ((priority = ANY (ARRAY['Low'::text, 'Medium'::text, 'High'::text, 'Urgent'::text]))),
    CONSTRAINT onboarding_tasks_status_check CHECK ((status = ANY (ARRAY['To Do'::text, 'Pending'::text, 'In Progress'::text, 'Completed'::text, 'Blocked'::text, 'Cancelled'::text, 'Overdue'::text])))
);

CREATE TABLE public.onboarding_templates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    name text NOT NULL,
    department text DEFAULT 'General'::text,
    description text,
    default_tasks jsonb DEFAULT '[]'::jsonb,
    default_documents jsonb DEFAULT '[]'::jsonb,
    is_active boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.platform_ai_conversations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    platform_user_id uuid NOT NULL,
    title text DEFAULT 'Platform Intelligence Session'::text NOT NULL,
    context_mode text DEFAULT 'saas_ops'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    is_pinned boolean DEFAULT false NOT NULL,
    is_archived boolean DEFAULT false NOT NULL,
    last_message text DEFAULT ''::text
);

CREATE TABLE public.platform_ai_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    conversation_id uuid NOT NULL,
    role text NOT NULL,
    content text NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    feedback_rating integer DEFAULT 0 NOT NULL,
    scratchpad_steps jsonb DEFAULT '[]'::jsonb NOT NULL,
    CONSTRAINT platform_ai_messages_role_check CHECK ((role = ANY (ARRAY['user'::text, 'assistant'::text])))
);

CREATE TABLE public.platform_announcements (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    body text NOT NULL,
    category text DEFAULT 'platform_update'::text NOT NULL,
    priority text DEFAULT 'normal'::text NOT NULL,
    status text DEFAULT 'published'::text NOT NULL,
    target_scope text DEFAULT 'all_institutes'::text NOT NULL,
    target_institute_ids uuid[] DEFAULT ARRAY[]::uuid[] NOT NULL,
    scheduled_at timestamp with time zone,
    published_at timestamp with time zone DEFAULT now(),
    expires_at timestamp with time zone,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_announcements_priority_check CHECK ((priority = ANY (ARRAY['low'::text, 'normal'::text, 'high'::text, 'urgent'::text]))),
    CONSTRAINT platform_announcements_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'scheduled'::text, 'published'::text, 'archived'::text]))),
    CONSTRAINT platform_announcements_target_scope_check CHECK ((target_scope = ANY (ARRAY['all_institutes'::text, 'selected_institutes'::text, 'internal_staff'::text])))
);

CREATE TABLE public.platform_backup_policies (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    policy_name text NOT NULL,
    auto_backup_enabled boolean DEFAULT true NOT NULL,
    schedule_frequency text DEFAULT 'daily'::text NOT NULL,
    schedule_time_ist text DEFAULT '02:00 IST'::text NOT NULL,
    rpo_target_minutes integer DEFAULT 60 NOT NULL,
    rto_target_minutes integer DEFAULT 45 NOT NULL,
    default_retention_days integer DEFAULT 30 NOT NULL,
    pitr_wal_enabled boolean DEFAULT true NOT NULL,
    encryption_algorithm text DEFAULT 'AES-256-GCM'::text NOT NULL,
    storage_bucket text DEFAULT 'supabase-backups/ap-south-1'::text NOT NULL,
    last_drill_at timestamp with time zone,
    last_drill_rto_seconds integer,
    last_drill_status text DEFAULT 'not_run'::text NOT NULL,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_backup_policies_last_drill_status_check CHECK ((last_drill_status = ANY (ARRAY['not_run'::text, 'passed'::text, 'warning'::text, 'failed'::text]))),
    CONSTRAINT platform_backup_policies_schedule_frequency_check CHECK ((schedule_frequency = ANY (ARRAY['hourly'::text, 'every_6h'::text, 'daily'::text, 'weekly'::text])))
);

CREATE TABLE public.platform_calendar_comments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    event_id uuid NOT NULL,
    author_id uuid,
    author_name text DEFAULT 'Platform Admin'::text,
    comment text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_calendar_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    description text,
    event_type text DEFAULT 'operations'::text NOT NULL,
    status text DEFAULT 'scheduled'::text NOT NULL,
    start_at timestamp with time zone NOT NULL,
    end_at timestamp with time zone NOT NULL,
    all_day boolean DEFAULT false NOT NULL,
    target_institute_id uuid,
    location text,
    meeting_url text,
    color_hex text DEFAULT '#10B981'::text NOT NULL,
    organizer_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    calendar_id uuid,
    category text DEFAULT 'Operations'::text,
    priority text DEFAULT 'normal'::text,
    visibility text DEFAULT 'shared'::text,
    deleted_at timestamp with time zone,
    CONSTRAINT platform_calendar_events_event_type_check CHECK ((event_type = ANY (ARRAY['operations'::text, 'maintenance'::text, 'onboarding'::text, 'compliance'::text, 'release'::text, 'meeting'::text]))),
    CONSTRAINT platform_calendar_events_status_check CHECK ((status = ANY (ARRAY['scheduled'::text, 'in_progress'::text, 'completed'::text, 'cancelled'::text])))
);

CREATE TABLE public.platform_calendars (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    description text,
    color text DEFAULT '#10B981'::text NOT NULL,
    type text DEFAULT 'operations'::text NOT NULL,
    is_system boolean DEFAULT false NOT NULL,
    is_default boolean DEFAULT false NOT NULL,
    is_archived boolean DEFAULT false NOT NULL,
    owner_id uuid,
    visibility text DEFAULT 'shared'::text NOT NULL,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_compliance_reminders (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    agreement_id uuid,
    recipient_email text,
    message text NOT NULL,
    sent_by uuid,
    sent_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_compliance_ropa (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    activity_code text NOT NULL,
    activity_name text NOT NULL,
    platform_role text DEFAULT 'data_processor'::text NOT NULL,
    purpose_of_processing text NOT NULL,
    lawful_basis text DEFAULT 'Institute Contract & Explicit Consent (DPDP Sec. 4 & 6)'::text NOT NULL,
    data_subjects text DEFAULT 'Students (<18), Parents/Guardians, Teachers & Staff'::text NOT NULL,
    personal_data_categories text NOT NULL,
    processes_children_data boolean DEFAULT false NOT NULL,
    parental_consent_required boolean DEFAULT false NOT NULL,
    retention_period text DEFAULT 'As per active Retention Policy'::text NOT NULL,
    security_controls text DEFAULT 'AES-256 at rest, TLS 1.3 in transit, Row-Level Tenant Isolation'::text NOT NULL,
    cross_border_transfer text DEFAULT 'None (Stored in India Region)'::text NOT NULL,
    status text DEFAULT 'active'::text NOT NULL,
    last_reviewed_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_compliance_ropa_platform_role_check CHECK ((platform_role = ANY (ARRAY['data_processor'::text, 'data_fiduciary'::text, 'joint_fiduciary'::text]))),
    CONSTRAINT platform_compliance_ropa_status_check CHECK ((status = ANY (ARRAY['active'::text, 'under_review'::text, 'archived'::text])))
);

CREATE TABLE public.platform_compliance_settings (
    setting_key text NOT NULL,
    config jsonb DEFAULT '{}'::jsonb NOT NULL,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_compliance_subprocessors (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    vendor_name text NOT NULL,
    service_purpose text NOT NULL,
    data_categories text DEFAULT 'Tenant Metadata'::text NOT NULL,
    data_region text DEFAULT 'Mumbai (ap-south-1)'::text NOT NULL,
    transfer_mechanism text DEFAULT 'India Data Residency (DPDP Sec. 16 Compliant)'::text NOT NULL,
    certifications text DEFAULT 'ISO 27001, SOC 2 Type II'::text NOT NULL,
    risk_level text DEFAULT 'low'::text NOT NULL,
    status text DEFAULT 'active'::text NOT NULL,
    notice_period_days integer DEFAULT 30 NOT NULL,
    dpa_signed_at timestamp with time zone,
    last_notice_sent_at timestamp with time zone,
    contact_email text,
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_compliance_subprocessors_notice_period_days_check CHECK ((notice_period_days >= 1)),
    CONSTRAINT platform_compliance_subprocessors_risk_level_check CHECK ((risk_level = ANY (ARRAY['low'::text, 'medium'::text, 'high'::text]))),
    CONSTRAINT platform_compliance_subprocessors_status_check CHECK ((status = ANY (ARRAY['active'::text, 'under_review'::text, 'deprecated'::text])))
);

CREATE TABLE public.platform_message_participants (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    thread_id uuid NOT NULL,
    platform_user_id uuid NOT NULL,
    last_read_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.platform_message_threads (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text,
    is_group boolean DEFAULT false NOT NULL,
    created_by uuid,
    last_message_at timestamp with time zone DEFAULT now() NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    description text DEFAULT ''::text,
    avatar_url text
);

CREATE TABLE public.platform_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    thread_id uuid NOT NULL,
    sender_id uuid,
    content text NOT NULL,
    attachments jsonb DEFAULT '[]'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    message_type text DEFAULT 'text'::text NOT NULL,
    attachment_url text,
    file_name text,
    file_size integer,
    reply_to_id uuid,
    reactions jsonb DEFAULT '{}'::jsonb NOT NULL,
    is_pinned boolean DEFAULT false NOT NULL,
    deleted_at timestamp with time zone
);

CREATE TABLE public.platform_notification_deliveries (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    notification_id uuid NOT NULL,
    institute_id uuid,
    recipient_email text,
    recipient_phone text,
    channel text NOT NULL,
    delivery_status text DEFAULT 'delivered'::text NOT NULL,
    error_message text,
    delivered_at timestamp with time zone DEFAULT now(),
    read_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_notification_deliveries_channel_check CHECK ((channel = ANY (ARRAY['in_app'::text, 'email'::text, 'sms'::text]))),
    CONSTRAINT platform_notification_deliveries_delivery_status_check CHECK ((delivery_status = ANY (ARRAY['queued'::text, 'sent'::text, 'delivered'::text, 'failed'::text, 'read'::text])))
);

CREATE TABLE public.platform_notification_templates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    code text NOT NULL,
    name text NOT NULL,
    category text DEFAULT 'announcement'::text NOT NULL,
    channels text[] DEFAULT ARRAY['in_app'::text, 'email'::text] NOT NULL,
    subject_template text NOT NULL,
    body_template text NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_notifications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    message text NOT NULL,
    category text DEFAULT 'announcement'::text NOT NULL,
    severity text DEFAULT 'info'::text NOT NULL,
    target_scope text DEFAULT 'all_institutes'::text NOT NULL,
    target_institute_ids uuid[] DEFAULT ARRAY[]::uuid[] NOT NULL,
    channels text[] DEFAULT ARRAY['in_app'::text] NOT NULL,
    template_code text,
    status text DEFAULT 'sent'::text NOT NULL,
    scheduled_at timestamp with time zone,
    sent_at timestamp with time zone,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_notifications_category_check CHECK ((category = ANY (ARRAY['announcement'::text, 'maintenance'::text, 'subscription'::text, 'security'::text, 'onboarding'::text]))),
    CONSTRAINT platform_notifications_severity_check CHECK ((severity = ANY (ARRAY['info'::text, 'warning'::text, 'critical'::text, 'success'::text]))),
    CONSTRAINT platform_notifications_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'scheduled'::text, 'sent'::text, 'failed'::text]))),
    CONSTRAINT platform_notifications_target_scope_check CHECK ((target_scope = ANY (ARRAY['all_institutes'::text, 'selected_institutes'::text, 'platform_staff'::text])))
);

CREATE TABLE public.platform_retention_executions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    policy_id uuid NOT NULL,
    dry_run boolean DEFAULT true NOT NULL,
    affected_records_count integer DEFAULT 0 NOT NULL,
    execution_summary text NOT NULL,
    executed_by uuid,
    executed_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_system_alerts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    message text DEFAULT ''::text NOT NULL,
    body text DEFAULT ''::text NOT NULL,
    category text DEFAULT 'System'::text NOT NULL,
    priority text DEFAULT 'info'::text NOT NULL,
    status text DEFAULT 'New'::text NOT NULL,
    is_read boolean DEFAULT false NOT NULL,
    target_user_id uuid,
    target_institute_id uuid,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_system_health (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    service_name text NOT NULL,
    status text DEFAULT 'healthy'::text NOT NULL,
    latency_ms numeric(10,2) DEFAULT 0,
    error_rate_pct numeric(5,2) DEFAULT 0,
    details jsonb DEFAULT '{}'::jsonb NOT NULL,
    checked_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_system_health_status_check CHECK ((status = ANY (ARRAY['healthy'::text, 'degraded'::text, 'down'::text])))
);

CREATE TABLE public.platform_ticket_internal_notes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    ticket_id uuid NOT NULL,
    author_platform_user_id uuid NOT NULL,
    note text NOT NULL,
    is_escalation_note boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_vault_secrets (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    secret_name text NOT NULL,
    secret_path text DEFAULT 'platform/prod'::text NOT NULL,
    secret_type text DEFAULT 'api_key'::text NOT NULL,
    environment text DEFAULT 'production'::text NOT NULL,
    status text DEFAULT 'active'::text NOT NULL,
    description text,
    encrypted_value bytea NOT NULL,
    masked_preview text DEFAULT '••••••••'::text NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    rotated_at timestamp with time zone,
    expires_at timestamp with time zone,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_vault_secrets_environment_check CHECK ((environment = ANY (ARRAY['production'::text, 'staging'::text, 'development'::text, 'sandbox'::text]))),
    CONSTRAINT platform_vault_secrets_secret_type_check CHECK ((secret_type = ANY (ARRAY['api_key'::text, 'database'::text, 'webhook'::text, 'oauth'::text, 'smtp'::text, 'encryption'::text, 'certificate'::text, 'other'::text]))),
    CONSTRAINT platform_vault_secrets_status_check CHECK ((status = ANY (ARRAY['active'::text, 'rotating'::text, 'expired'::text, 'revoked'::text])))
);

CREATE TABLE public.platform_vault_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    secret_id uuid NOT NULL,
    version integer NOT NULL,
    encrypted_value bytea NOT NULL,
    masked_preview text DEFAULT '••••••••'::text NOT NULL,
    change_note text,
    changed_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_work_boards (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    code text NOT NULL,
    description text DEFAULT ''::text,
    board_type text DEFAULT 'KANBAN'::text NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_work_checklists (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    work_item_id uuid NOT NULL,
    title text NOT NULL,
    is_completed boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_work_comments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    work_item_id uuid NOT NULL,
    author_id uuid,
    comment text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_work_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    item_code text NOT NULL,
    title text NOT NULL,
    description text,
    item_type text DEFAULT 'task'::text NOT NULL,
    status text DEFAULT 'todo'::text NOT NULL,
    priority text DEFAULT 'medium'::text NOT NULL,
    assignee_id uuid,
    reporter_id uuid,
    target_institute_id uuid,
    due_date timestamp with time zone,
    story_points integer DEFAULT 2 NOT NULL,
    tags text[] DEFAULT ARRAY[]::text[] NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    board_id uuid,
    sprint_id uuid,
    team_id uuid,
    parent_id uuid,
    category text DEFAULT 'Infrastructure'::text,
    severity text DEFAULT 'Medium'::text,
    reason text,
    progress_percentage integer DEFAULT 0 NOT NULL,
    rank double precision DEFAULT 1000.0 NOT NULL,
    estimated_hours double precision DEFAULT 0.0 NOT NULL,
    remaining_hours double precision DEFAULT 0.0 NOT NULL,
    actual_hours double precision DEFAULT 0.0 NOT NULL,
    start_date timestamp with time zone,
    deleted_at timestamp with time zone,
    CONSTRAINT platform_work_items_item_type_check CHECK ((item_type = ANY (ARRAY['epic'::text, 'story'::text, 'task'::text, 'bug'::text, 'incident'::text]))),
    CONSTRAINT platform_work_items_priority_check CHECK ((priority = ANY (ARRAY['low'::text, 'medium'::text, 'high'::text, 'critical'::text]))),
    CONSTRAINT platform_work_items_status_check CHECK ((status = ANY (ARRAY['backlog'::text, 'todo'::text, 'in_progress'::text, 'in_review'::text, 'done'::text, 'blocked'::text])))
);

CREATE TABLE public.platform_work_sprints (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    board_id uuid,
    name text NOT NULL,
    goal text DEFAULT ''::text,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    start_date date DEFAULT CURRENT_DATE NOT NULL,
    end_date date DEFAULT (CURRENT_DATE + 14) NOT NULL,
    capacity_points integer DEFAULT 40,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_work_team_members (
    team_id uuid NOT NULL,
    platform_user_id uuid NOT NULL,
    role text DEFAULT 'Member'::text NOT NULL
);

CREATE TABLE public.platform_work_teams (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    description text DEFAULT ''::text,
    team_type text DEFAULT 'PLATFORM_STAFF'::text,
    lead_id uuid,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.question_bank_usage (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    question_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    exam_id uuid,
    paper_title character varying(255),
    academic_session character varying(100),
    used_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.recipient_xp_wallets (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    recipient_id uuid NOT NULL,
    recipient_type_code character varying(50) DEFAULT 'STUDENT'::character varying NOT NULL,
    campus_id uuid,
    available_xp integer DEFAULT 0 NOT NULL,
    lifetime_xp integer DEFAULT 0 NOT NULL,
    spent_xp integer DEFAULT 0 NOT NULL,
    pending_xp integer DEFAULT 0 NOT NULL,
    reserved_xp integer DEFAULT 0 NOT NULL,
    current_level_number integer DEFAULT 1 NOT NULL,
    current_level_name character varying(100) DEFAULT 'Bronze'::character varying,
    last_level_notified integer DEFAULT 1 NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT recipient_xp_wallets_available_xp_check CHECK ((available_xp >= 0)),
    CONSTRAINT recipient_xp_wallets_lifetime_xp_check CHECK ((lifetime_xp >= 0)),
    CONSTRAINT recipient_xp_wallets_pending_xp_check CHECK ((pending_xp >= 0)),
    CONSTRAINT recipient_xp_wallets_reserved_xp_check CHECK ((reserved_xp >= 0)),
    CONSTRAINT recipient_xp_wallets_spent_xp_check CHECK ((spent_xp >= 0))
);

CREATE TABLE public.recruitment_activities (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    candidate_id uuid,
    job_id uuid,
    user_id uuid,
    action text NOT NULL,
    entity text NOT NULL,
    description text NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.recruitment_applications (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    candidate_id uuid NOT NULL,
    job_id uuid NOT NULL,
    current_stage text DEFAULT 'Applied'::text NOT NULL,
    stage_status text DEFAULT 'New'::text NOT NULL,
    rejection_reason text,
    rejection_note text,
    withdrawn_reason text,
    applied_date timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    hired_date timestamp with time zone,
    is_deleted boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    application_reference text,
    custom_answers jsonb DEFAULT '{}'::jsonb,
    cover_letter text,
    why_join_us text,
    linkedin_url text,
    portfolio_url text,
    work_mode_preference text,
    notice_period_days integer DEFAULT 0,
    current_salary numeric(12,2),
    expected_salary numeric(12,2),
    CONSTRAINT recruitment_applications_current_stage_check CHECK ((current_stage = ANY (ARRAY['Applied'::text, 'Screening'::text, 'Shortlisted'::text, 'Assessment'::text, 'Interview'::text, 'Selected'::text, 'Offer'::text, 'Hired'::text, 'Rejected'::text, 'Withdrawn'::text, 'On Hold'::text]))),
    CONSTRAINT recruitment_applications_stage_status_check CHECK ((stage_status = ANY (ARRAY['All'::text, 'New'::text, 'Pending'::text, 'Completed'::text])))
);

CREATE TABLE public.recruitment_assessments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    application_id uuid NOT NULL,
    candidate_id uuid NOT NULL,
    title text NOT NULL,
    assessment_type text DEFAULT 'Teaching Demo'::text NOT NULL,
    score numeric(5,2),
    max_score numeric(5,2) DEFAULT 100.0,
    evaluator_id uuid,
    assessment_date date DEFAULT CURRENT_DATE,
    result text DEFAULT 'Pending'::text NOT NULL,
    remarks text,
    test_link text,
    instructions text,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT recruitment_assessments_assessment_type_check CHECK ((assessment_type = ANY (ARRAY['Written Test'::text, 'Technical Test'::text, 'Teaching Demo'::text, 'Practical'::text, 'Psychometric'::text, 'Other'::text]))),
    CONSTRAINT recruitment_assessments_result_check CHECK ((result = ANY (ARRAY['Passed'::text, 'Failed'::text, 'Pending'::text])))
);

CREATE TABLE public.recruitment_candidate_documents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    candidate_id uuid NOT NULL,
    document_type text NOT NULL,
    title text NOT NULL,
    file_url text NOT NULL,
    file_size_bytes bigint,
    uploaded_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.recruitment_candidates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    candidate_code text NOT NULL,
    full_name text NOT NULL,
    email text NOT NULL,
    phone text,
    profile_photo_url text,
    gender text,
    date_of_birth date,
    address text,
    city text,
    state text,
    qualification text,
    specialization text,
    experience_years numeric(4,1) DEFAULT 0.0,
    current_organization text,
    current_designation text,
    expected_salary numeric(12,2),
    notice_period_days integer DEFAULT 0,
    skills text[] DEFAULT '{}'::text[],
    resume_url text,
    source text DEFAULT 'Website'::text NOT NULL,
    recruiter_id uuid,
    notes text,
    is_deleted boolean DEFAULT false NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT recruitment_candidates_gender_check CHECK ((gender = ANY (ARRAY['Male'::text, 'Female'::text, 'Other'::text])))
);

CREATE TABLE public.recruitment_interview_feedback (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    interview_id uuid NOT NULL,
    interviewer_id uuid NOT NULL,
    technical_skills integer,
    communication integer,
    subject_knowledge integer,
    teaching_ability integer,
    problem_solving integer,
    classroom_management integer,
    leadership integer,
    overall_rating numeric(2,1),
    recommendation text NOT NULL,
    comments text,
    submitted_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT recruitment_interview_feedback_classroom_management_check CHECK (((classroom_management >= 1) AND (classroom_management <= 5))),
    CONSTRAINT recruitment_interview_feedback_communication_check CHECK (((communication >= 1) AND (communication <= 5))),
    CONSTRAINT recruitment_interview_feedback_leadership_check CHECK (((leadership >= 1) AND (leadership <= 5))),
    CONSTRAINT recruitment_interview_feedback_overall_rating_check CHECK (((overall_rating >= 1.0) AND (overall_rating <= 5.0))),
    CONSTRAINT recruitment_interview_feedback_problem_solving_check CHECK (((problem_solving >= 1) AND (problem_solving <= 5))),
    CONSTRAINT recruitment_interview_feedback_recommendation_check CHECK ((recommendation = ANY (ARRAY['Strong Hire'::text, 'Hire'::text, 'Maybe'::text, 'No Hire'::text]))),
    CONSTRAINT recruitment_interview_feedback_subject_knowledge_check CHECK (((subject_knowledge >= 1) AND (subject_knowledge <= 5))),
    CONSTRAINT recruitment_interview_feedback_teaching_ability_check CHECK (((teaching_ability >= 1) AND (teaching_ability <= 5))),
    CONSTRAINT recruitment_interview_feedback_technical_skills_check CHECK (((technical_skills >= 1) AND (technical_skills <= 5)))
);

CREATE TABLE public.recruitment_interview_panel (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    interview_id uuid NOT NULL,
    interviewer_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.recruitment_interviews (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    application_id uuid NOT NULL,
    candidate_id uuid NOT NULL,
    job_id uuid NOT NULL,
    interview_round text DEFAULT 'Round 1'::text NOT NULL,
    scheduled_date date NOT NULL,
    scheduled_time_start time without time zone NOT NULL,
    scheduled_time_end time without time zone NOT NULL,
    mode text DEFAULT 'In Person'::text NOT NULL,
    meeting_link_or_location text,
    status text DEFAULT 'Scheduled'::text NOT NULL,
    notes text,
    is_deleted boolean DEFAULT false NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT recruitment_interviews_mode_check CHECK ((mode = ANY (ARRAY['In Person'::text, 'Online'::text, 'Phone'::text]))),
    CONSTRAINT recruitment_interviews_status_check CHECK ((status = ANY (ARRAY['Scheduled'::text, 'Completed'::text, 'Cancelled'::text, 'Rescheduled'::text, 'No Show'::text])))
);

CREATE TABLE public.recruitment_jobs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    job_title text NOT NULL,
    job_code text NOT NULL,
    department text NOT NULL,
    designation text,
    employment_type text DEFAULT 'Full-time'::text NOT NULL,
    vacancies integer DEFAULT 1 NOT NULL,
    filled_vacancies integer DEFAULT 0 NOT NULL,
    location text DEFAULT 'Main Campus'::text,
    campus text DEFAULT 'Main Branch'::text,
    description text,
    responsibilities text,
    required_skills text[] DEFAULT '{}'::text[],
    preferred_skills text[] DEFAULT '{}'::text[],
    qualifications text,
    experience_required text,
    salary_min numeric(12,2),
    salary_max numeric(12,2),
    pay_frequency text DEFAULT 'Monthly'::text,
    benefits text,
    hiring_manager_id uuid,
    recruiter_id uuid,
    application_deadline date,
    job_posting_date date DEFAULT CURRENT_DATE,
    candidate_limit integer,
    is_resume_required boolean DEFAULT true,
    is_cover_letter_required boolean DEFAULT false,
    is_portfolio_required boolean DEFAULT false,
    publishing_status text DEFAULT 'Active'::text NOT NULL,
    is_deleted boolean DEFAULT false NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    is_public boolean DEFAULT true NOT NULL,
    slug text NOT NULL,
    work_mode text DEFAULT 'On-site'::text NOT NULL,
    is_salary_public boolean DEFAULT false NOT NULL,
    is_openings_public boolean DEFAULT true NOT NULL,
    is_featured boolean DEFAULT false NOT NULL,
    custom_questions jsonb DEFAULT '[]'::jsonb,
    CONSTRAINT chk_recruitment_jobs_draft_not_public CHECK (((publishing_status <> 'Draft'::text) OR (is_public = false))),
    CONSTRAINT recruitment_jobs_filled_vacancies_check CHECK ((filled_vacancies >= 0)),
    CONSTRAINT recruitment_jobs_publishing_status_check CHECK ((publishing_status = ANY (ARRAY['Draft'::text, 'Active'::text, 'Paused'::text, 'Closed'::text, 'Filled'::text]))),
    CONSTRAINT recruitment_jobs_vacancies_check CHECK ((vacancies >= 0)),
    CONSTRAINT recruitment_jobs_work_mode_check CHECK ((work_mode = ANY (ARRAY['On-site'::text, 'Hybrid'::text, 'Remote'::text])))
);

CREATE TABLE public.recruitment_notes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    candidate_id uuid NOT NULL,
    author_id uuid,
    note text NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.recruitment_offers (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    application_id uuid NOT NULL,
    candidate_id uuid NOT NULL,
    job_id uuid NOT NULL,
    salary numeric(12,2) NOT NULL,
    joining_date date NOT NULL,
    probation_period_months integer DEFAULT 6,
    benefits text,
    employment_type text DEFAULT 'Full-time'::text,
    reporting_manager_id uuid,
    offer_expiry_date date,
    terms text,
    notes text,
    status text DEFAULT 'Draft'::text NOT NULL,
    offer_letter_url text,
    sent_at timestamp with time zone,
    responded_at timestamp with time zone,
    created_by uuid,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    CONSTRAINT recruitment_offers_status_check CHECK ((status = ANY (ARRAY['Draft'::text, 'Sent'::text, 'Accepted'::text, 'Rejected'::text, 'Expired'::text, 'Withdrawn'::text])))
);

CREATE TABLE public.recruitment_stage_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    application_id uuid NOT NULL,
    candidate_id uuid NOT NULL,
    from_stage text,
    to_stage text NOT NULL,
    changed_by uuid,
    notes text,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL
);

CREATE TABLE public.resource_bookings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    schedule_id uuid NOT NULL,
    resource_id uuid NOT NULL,
    start_time timestamp with time zone NOT NULL,
    end_time timestamp with time zone NOT NULL,
    status text DEFAULT 'confirmed'::text,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.room_assignments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    room_id uuid NOT NULL,
    reference_module character varying(50) NOT NULL,
    reference_entity_id uuid,
    reference_name character varying(150),
    assignment_purpose character varying(150) DEFAULT 'General Allocation'::character varying NOT NULL,
    start_date date,
    end_date date,
    start_time time without time zone,
    end_time time without time zone,
    day_of_week integer,
    status character varying(30) DEFAULT 'Active'::character varying NOT NULL,
    assigned_to_name character varying(150),
    notes text,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone
);

CREATE TABLE public.room_equipment (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    building_id uuid NOT NULL,
    floor_id uuid NOT NULL,
    room_id uuid NOT NULL,
    equipment_name character varying(150) NOT NULL,
    equipment_category character varying(100) DEFAULT 'General Fixture'::character varying NOT NULL,
    asset_id uuid,
    quantity integer DEFAULT 1 NOT NULL,
    condition character varying(30) DEFAULT 'Good'::character varying NOT NULL,
    operational_status character varying(30) DEFAULT 'Operational'::character varying NOT NULL,
    installation_date date,
    last_service_date date,
    next_service_date date,
    remarks text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by uuid,
    CONSTRAINT chk_equipment_quantity_positive CHECK ((quantity > 0))
);

CREATE TABLE public.schedule_attachments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    schedule_id uuid NOT NULL,
    file_name text NOT NULL,
    file_url text NOT NULL,
    file_type text,
    file_size integer DEFAULT 0,
    uploaded_by uuid,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.schedule_comments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    schedule_id uuid NOT NULL,
    user_id uuid NOT NULL,
    comment_text text NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.schedule_event_types (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    name text NOT NULL,
    code text NOT NULL,
    color text DEFAULT '#4F46E5'::text,
    icon text DEFAULT 'event'::text,
    requires_approval boolean DEFAULT false,
    is_system boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.schedule_participants (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    schedule_id uuid NOT NULL,
    user_id uuid,
    target_role text,
    target_department text,
    target_class text,
    target_section text,
    participant_type text DEFAULT 'individual'::text,
    participation_role text DEFAULT 'required'::text,
    permission text DEFAULT 'can_view'::text,
    rsvp_status text DEFAULT 'pending'::text,
    decline_reason text,
    rsvp_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    class_id uuid,
    section_id uuid,
    target_subject_id uuid,
    target_subject text
);

CREATE TABLE public.schedule_recurrence (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    schedule_id uuid NOT NULL,
    frequency text NOT NULL,
    "interval" integer DEFAULT 1,
    days_of_week jsonb DEFAULT '[]'::jsonb,
    day_of_month integer,
    month_of_year integer,
    end_type text DEFAULT 'never'::text,
    end_count integer,
    end_date date,
    exceptions jsonb DEFAULT '[]'::jsonb,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.schedule_reminders (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    schedule_id uuid NOT NULL,
    user_id uuid,
    minutes_before integer NOT NULL,
    channel text DEFAULT 'in_app'::text,
    is_sent boolean DEFAULT false,
    sent_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.schedule_revisions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    schedule_id uuid NOT NULL,
    version integer NOT NULL,
    changed_by uuid,
    change_summary text NOT NULL,
    diff_data jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.schedules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    calendar_id uuid NOT NULL,
    title text NOT NULL,
    description text,
    schedule_type text NOT NULL,
    category text DEFAULT 'General'::text,
    color text DEFAULT '#4F46E5'::text,
    priority text DEFAULT 'normal'::text,
    status text DEFAULT 'scheduled'::text,
    approval_status text DEFAULT 'not_required'::text,
    approved_by uuid,
    approved_at timestamp with time zone,
    start_time timestamp with time zone NOT NULL,
    end_time timestamp with time zone NOT NULL,
    is_all_day boolean DEFAULT false,
    timezone text DEFAULT 'Asia/Kolkata'::text,
    location_name text,
    location_address text,
    building text,
    room text,
    landmark text,
    latitude double precision,
    longitude double precision,
    virtual_meeting_url text,
    virtual_meeting_provider text,
    organizer_id uuid,
    created_by uuid,
    visibility text DEFAULT 'shared'::text,
    is_recurring boolean DEFAULT false,
    parent_schedule_id uuid,
    original_start_time timestamp with time zone,
    metadata jsonb DEFAULT '{}'::jsonb,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    deleted_at timestamp with time zone,
    recurring_parent_id uuid,
    original_instance_date date,
    recurrence_exception_type character varying(30) DEFAULT 'none'::character varying,
    cancellation_reason text,
    route_id uuid,
    cancelled_by uuid,
    cancelled_at timestamp with time zone,
    target_class_sections jsonb DEFAULT '[]'::jsonb,
    audience_type text DEFAULT 'individual'::text,
    target_roles jsonb DEFAULT '[]'::jsonb,
    target_classes jsonb DEFAULT '[]'::jsonb,
    target_user_ids jsonb DEFAULT '[]'::jsonb
);

CREATE TABLE public.institute_backup_archives (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    backup_code text NOT NULL,
    backup_type text DEFAULT 'manual'::text NOT NULL,
    scope text DEFAULT 'full_institute'::text NOT NULL,
    destination_mode text DEFAULT 'server_and_minio'::text NOT NULL,
    file_name text NOT NULL,
    file_path text,
    minio_object_key text,
    size_bytes bigint DEFAULT 0 NOT NULL,
    total_tables integer DEFAULT 0 NOT NULL,
    total_rows integer DEFAULT 0 NOT NULL,
    checksum_sha256 text NOT NULL,
    is_encrypted boolean DEFAULT false NOT NULL,
    format_version text DEFAULT '2.0'::text NOT NULL,
    manifest_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    status text DEFAULT 'completed'::text NOT NULL,
    notes text,
    created_by uuid,
    verified_at timestamp with time zone,
    verified_by uuid,
    restored_at timestamp with time zone,
    restored_by uuid,
    expires_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.institute_backup_schedules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    is_enabled boolean DEFAULT true NOT NULL,
    frequency text DEFAULT 'daily'::text NOT NULL,
    run_hour_utc integer DEFAULT 2 NOT NULL,
    run_minute_utc integer DEFAULT 0 NOT NULL,
    retention_count integer DEFAULT 14 NOT NULL,
    retention_days integer DEFAULT 30 NOT NULL,
    destination_mode text DEFAULT 'server_and_minio'::text NOT NULL,
    encrypt_backups boolean DEFAULT false NOT NULL,
    backup_scope text DEFAULT 'full_institute'::text NOT NULL,
    include_sections text[] DEFAULT ARRAY['core_config'::text, 'identity_auth'::text, 'academics'::text, 'finance'::text, 'hr'::text, 'operations'::text, 'communications'::text] NOT NULL,
    auto_verify_checksum boolean DEFAULT true NOT NULL,
    notify_emails text[] DEFAULT ARRAY[]::text[] NOT NULL,
    last_run_at timestamp with time zone,
    next_run_at timestamp with time zone,
    last_status text DEFAULT 'idle'::text,
    last_backup_id uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.institute_feature_overrides (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    feature_key text NOT NULL,
    is_enabled boolean,
    limit_override integer,
    reason text,
    expires_at timestamp with time zone,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.institute_integration_connectors (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    connector_code text NOT NULL,
    category text DEFAULT 'GENERAL'::text NOT NULL,
    display_name text NOT NULL,
    is_enabled boolean DEFAULT false NOT NULL,
    config_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    secrets_enc jsonb DEFAULT '{}'::jsonb NOT NULL,
    health_status text DEFAULT 'unconfigured'::text NOT NULL,
    last_tested_at timestamp with time zone,
    last_error text,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.institute_mail_subscriptions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    enabled boolean DEFAULT true,
    pricing_model text DEFAULT 'per_email'::text,
    rate_per_unit numeric DEFAULT 0.10,
    monthly_limit integer DEFAULT 5000,
    emails_sent integer DEFAULT 0,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    mail_host text DEFAULT 'smtp.gmail.com'::text,
    mail_port integer DEFAULT 587,
    mail_username text,
    mail_password text,
    mail_server_size_limit_mb numeric DEFAULT 1024.00,
    mail_server_size_used_mb numeric DEFAULT 0.00,
    mail_plan_code text DEFAULT 'mail_starter'::text,
    created_by uuid,
    updated_by uuid
);

CREATE TABLE public.institute_storage_usage (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    files_count bigint DEFAULT 0 NOT NULL,
    file_storage_mb numeric(12,2) DEFAULT 0.00 NOT NULL,
    db_rows_estimate bigint DEFAULT 0 NOT NULL,
    db_size_mb numeric(12,2) DEFAULT 0.00 NOT NULL,
    quota_mb numeric(12,2) DEFAULT 5120.00 NOT NULL,
    last_calculated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.institute_usage_metrics (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    metric_date date DEFAULT CURRENT_DATE NOT NULL,
    active_users integer DEFAULT 0 NOT NULL,
    students_count integer DEFAULT 0 NOT NULL,
    teachers_count integer DEFAULT 0 NOT NULL,
    parents_count integer DEFAULT 0 NOT NULL,
    api_calls_count bigint DEFAULT 0 NOT NULL,
    storage_used_mb numeric(12,2) DEFAULT 0.00 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.institute_webhook_deliveries (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    webhook_id uuid NOT NULL,
    event_id text NOT NULL,
    event_type text NOT NULL,
    request_headers jsonb DEFAULT '{}'::jsonb NOT NULL,
    payload_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    status_code integer,
    latency_ms integer,
    response_body text,
    attempt_count integer DEFAULT 1 NOT NULL,
    status text DEFAULT 'PENDING'::text NOT NULL,
    error_message text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.institute_webhook_endpoints (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    name text NOT NULL,
    endpoint_url text NOT NULL,
    subscribed_events text[] DEFAULT ARRAY['*'::text] NOT NULL,
    signing_secret text NOT NULL,
    secondary_secret text,
    rotation_expires_at timestamp with time zone,
    is_active boolean DEFAULT true NOT NULL,
    consecutive_failures integer DEFAULT 0 NOT NULL,
    circuit_open boolean DEFAULT false NOT NULL,
    last_delivery_at timestamp with time zone,
    last_status_code integer,
    last_latency_ms integer,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.sms_gateway_automation_rules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    rule_name character varying(160) NOT NULL,
    application_name character varying(120) NOT NULL,
    trigger_event character varying(120) NOT NULL,
    recipient_mapping character varying(160) DEFAULT 'parent_phone'::character varying NOT NULL,
    template_id uuid,
    message_template text NOT NULL,
    preferred_sim_slot integer,
    preferred_subscription_id integer,
    priority character varying(20) DEFAULT 'NORMAL'::character varying NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    schedule_restriction jsonb DEFAULT '{}'::jsonb NOT NULL,
    webhook_url character varying(500),
    execution_count integer DEFAULT 0 NOT NULL,
    last_triggered_at timestamp with time zone,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.sms_gateway_device_heartbeats (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    device_pk uuid NOT NULL,
    institute_id uuid NOT NULL,
    is_online boolean DEFAULT true NOT NULL,
    battery_level integer DEFAULT 100,
    is_charging boolean DEFAULT false NOT NULL,
    battery_optimization_disabled boolean DEFAULT false NOT NULL,
    network_type character varying(60) DEFAULT 'UNKNOWN'::character varying,
    queue_size integer DEFAULT 0 NOT NULL,
    uptime_seconds bigint DEFAULT 0 NOT NULL,
    active_sim_slot integer,
    active_subscription_id integer,
    api_latency_ms integer,
    ip_address character varying(100),
    heartbeat_timestamp timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.sms_gateway_devices (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    device_id character varying(120) NOT NULL,
    device_name character varying(150) NOT NULL,
    model character varying(120) DEFAULT 'Android Device'::character varying,
    manufacturer character varying(100) DEFAULT ''::character varying,
    android_version character varying(50) DEFAULT 'Android'::character varying,
    app_version character varying(50) DEFAULT '1.0.0'::character varying,
    status character varying(40) DEFAULT 'ACTIVE'::character varying NOT NULL,
    is_online boolean DEFAULT false NOT NULL,
    battery_level integer DEFAULT 100,
    is_charging boolean DEFAULT false NOT NULL,
    battery_optimization_disabled boolean DEFAULT false NOT NULL,
    network_type character varying(60) DEFAULT 'UNKNOWN'::character varying,
    internet_connected boolean DEFAULT false NOT NULL,
    uptime_seconds bigint DEFAULT 0 NOT NULL,
    active_sim_slot integer,
    active_subscription_id integer,
    device_token_hash character varying(255),
    token_issued_at timestamp with time zone,
    last_heartbeat_at timestamp with time zone,
    last_sync_at timestamp with time zone,
    registered_by uuid,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.sms_gateway_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    event_uuid character varying(100) NOT NULL,
    device_id character varying(120),
    message_uuid character varying(100),
    event_type character varying(50) NOT NULL,
    title character varying(200) NOT NULL,
    description text,
    sim_slot integer,
    subscription_id integer,
    application_source character varying(120),
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    event_timestamp timestamp with time zone DEFAULT now() NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.sms_gateway_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    message_uuid character varying(100) NOT NULL,
    device_id character varying(120),
    direction character varying(20) DEFAULT 'OUTBOUND'::character varying NOT NULL,
    sender_number character varying(40),
    recipient_number character varying(40) NOT NULL,
    message_body text NOT NULL,
    encoding character varying(20) DEFAULT 'GSM7'::character varying NOT NULL,
    segment_count integer DEFAULT 1 NOT NULL,
    sending_sim_slot integer,
    sending_subscription_id integer,
    receiving_sim_slot integer,
    receiving_subscription_id integer,
    carrier_name character varying(120),
    application_source character varying(120) DEFAULT 'SMS Gateway App'::character varying NOT NULL,
    reference_id character varying(120),
    template_id uuid,
    automation_rule_id uuid,
    priority character varying(20) DEFAULT 'NORMAL'::character varying NOT NULL,
    status character varying(30) DEFAULT 'QUEUED'::character varying NOT NULL,
    delivery_report_requested boolean DEFAULT true NOT NULL,
    scheduled_at timestamp with time zone,
    expires_at timestamp with time zone,
    queued_at timestamp with time zone DEFAULT now(),
    submitted_at timestamp with time zone,
    delivered_at timestamp with time zone,
    received_at timestamp with time zone,
    retry_count integer DEFAULT 0 NOT NULL,
    max_retries integer DEFAULT 2 NOT NULL,
    failure_reason text,
    sync_status character varying(30) DEFAULT 'SYNCED'::character varying NOT NULL,
    part_statuses jsonb DEFAULT '[]'::jsonb NOT NULL,
    lease_token character varying(120),
    leased_until timestamp with time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.sms_gateway_rule_executions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    rule_id uuid NOT NULL,
    message_uuid character varying(100),
    recipient_number character varying(40),
    status character varying(40) DEFAULT 'TRIGGERED'::character varying NOT NULL,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    error_detail text,
    executed_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.sms_gateway_settings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    device_id character varying(120) DEFAULT 'DEFAULT'::character varying NOT NULL,
    preferred_sim_mode character varying(30) DEFAULT 'SIM_1'::character varying NOT NULL,
    preferred_subscription_id integer,
    preferred_sim_slot integer DEFAULT 0,
    secondary_subscription_id integer,
    secondary_sim_slot integer,
    auto_fallback_enabled boolean DEFAULT false NOT NULL,
    switch_on_unavailable boolean DEFAULT true NOT NULL,
    switch_on_network_error boolean DEFAULT false NOT NULL,
    switch_back_on_recover boolean DEFAULT true NOT NULL,
    automated_messaging_enabled boolean DEFAULT true NOT NULL,
    incoming_forwarding_enabled boolean DEFAULT true NOT NULL,
    queue_sync_enabled boolean DEFAULT true NOT NULL,
    scheduled_processing_enabled boolean DEFAULT true NOT NULL,
    polling_interval_seconds integer DEFAULT 15 NOT NULL,
    message_expiration_seconds integer DEFAULT 86400 NOT NULL,
    retention_days integer DEFAULT 90 NOT NULL,
    emergency_disabled boolean DEFAULT false NOT NULL,
    server_url character varying(255) DEFAULT 'https://eduapi.shamiit.com'::character varying NOT NULL,
    conflict_policy character varying(60) DEFAULT 'DEVICE_TRUTH_FOR_SIM_BACKEND_FOR_RULES'::character varying NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.sms_gateway_sims (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    device_id character varying(120) NOT NULL,
    subscription_id integer NOT NULL,
    sim_slot_index integer NOT NULL,
    carrier_name character varying(120) DEFAULT 'Unknown Carrier'::character varying NOT NULL,
    display_name character varying(120) DEFAULT ''::character varying NOT NULL,
    country_iso character varying(16) DEFAULT ''::character varying,
    phone_number character varying(40),
    sim_state character varying(40) DEFAULT 'UNKNOWN'::character varying NOT NULL,
    network_operator character varying(80) DEFAULT ''::character varying,
    network_type character varying(40) DEFAULT 'UNKNOWN'::character varying,
    signal_strength_dbm integer,
    signal_level integer DEFAULT 0,
    signal_label character varying(40) DEFAULT 'Unknown'::character varying,
    is_active boolean DEFAULT true NOT NULL,
    is_data_enabled boolean DEFAULT false NOT NULL,
    usage_mode character varying(30) DEFAULT 'SEND_RECEIVE'::character varying NOT NULL,
    balance_info character varying(120) DEFAULT 'Not Available'::character varying,
    validity_info character varying(120) DEFAULT 'Not Available'::character varying,
    sent_count integer DEFAULT 0 NOT NULL,
    received_count integer DEFAULT 0 NOT NULL,
    failed_count integer DEFAULT 0 NOT NULL,
    last_seen_at timestamp with time zone DEFAULT now() NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.sms_gateway_templates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    template_name character varying(150) NOT NULL,
    application_name character varying(120) DEFAULT 'EduSHAMIIT'::character varying NOT NULL,
    category character varying(80) DEFAULT 'Notification'::character varying NOT NULL,
    message_body text NOT NULL,
    available_variables jsonb DEFAULT '[]'::jsonb NOT NULL,
    required_variables jsonb DEFAULT '[]'::jsonb NOT NULL,
    dlt_template_id character varying(100),
    dlt_header character varying(40),
    default_priority character varying(20) DEFAULT 'NORMAL'::character varying NOT NULL,
    preferred_sim_slot integer,
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.sprint_action_items (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    retrospective_id uuid NOT NULL,
    title character varying(255) NOT NULL,
    description text,
    owner_id uuid,
    due_date date,
    priority character varying(50) DEFAULT 'MEDIUM'::character varying,
    status character varying(50) DEFAULT 'OPEN'::character varying,
    linked_work_item_id uuid,
    created_at timestamp with time zone DEFAULT now(),
    item_key character varying(50),
    progress_percentage integer DEFAULT 0,
    source_entry_id uuid,
    department character varying(100),
    updated_at timestamp with time zone DEFAULT now(),
    team_id uuid,
    team_name character varying(100)
);

CREATE TABLE public.sprint_blockers (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    institute_id uuid NOT NULL,
    sprint_id uuid NOT NULL,
    work_item_id uuid,
    title character varying(255) NOT NULL,
    description text,
    severity character varying(50) DEFAULT 'HIGH'::character varying,
    status character varying(50) DEFAULT 'OPEN'::character varying,
    reporter_id uuid,
    owner_id uuid,
    expected_resolution_date date,
    resolved_at timestamp with time zone,
    resolution_notes text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.sprint_daily_capacities (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    sprint_id uuid NOT NULL,
    team_name character varying(100) NOT NULL,
    date_fmt character varying(20) NOT NULL,
    full_date date NOT NULL,
    capacity_hours numeric(10,2) DEFAULT 28.0 NOT NULL,
    planned_hours numeric(10,2) DEFAULT 25.0 NOT NULL,
    actual_hours numeric(10,2) DEFAULT 21.0 NOT NULL,
    sort_order integer DEFAULT 1 NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.sprint_member_availability (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    sprint_id uuid NOT NULL,
    user_id uuid NOT NULL,
    availability_type character varying(50) NOT NULL,
    start_date date NOT NULL,
    end_date date NOT NULL,
    unavailable_hours numeric(10,2) DEFAULT 8.0 NOT NULL,
    reason text,
    source_type character varying(50) DEFAULT 'MANUAL'::character varying,
    source_record_id uuid,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.sprint_member_capacities (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    sprint_id uuid NOT NULL,
    team_id uuid,
    user_id uuid NOT NULL,
    role character varying(100),
    daily_working_hours numeric(6,2) DEFAULT 8.0,
    working_days integer DEFAULT 10,
    days_off numeric(6,2) DEFAULT 0.0,
    available_hours numeric(10,2) DEFAULT 80.0,
    override_value numeric(10,2) DEFAULT NULL::numeric,
    override_reason text,
    notes text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.sprint_members (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    institute_id uuid NOT NULL,
    sprint_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role character varying(50) DEFAULT 'Member'::character varying,
    available_hours numeric(10,2) DEFAULT 80.0,
    capacity_unit character varying(20) DEFAULT 'HOURS'::character varying,
    created_at timestamp with time zone DEFAULT now(),
    team_name character varying(100) DEFAULT 'Digital Campus Team'::character varying,
    planned_hours numeric(10,2) DEFAULT 0.0,
    actual_hours numeric(10,2) DEFAULT 0.0,
    remaining_hours numeric(10,2) DEFAULT 0.0,
    work_items_count integer DEFAULT 0,
    workload_status character varying(50) DEFAULT 'Balanced'::character varying,
    daily_working_hours numeric(5,2) DEFAULT 8.0,
    working_days integer DEFAULT 10,
    override_value numeric(10,2),
    override_reason text,
    notes text
);

CREATE TABLE public.sprint_retrospective_comments (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    entry_id uuid NOT NULL,
    author_id uuid,
    content text NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    institute_id uuid NOT NULL
);

CREATE TABLE public.sprint_retrospective_entries (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    retrospective_id uuid NOT NULL,
    category character varying(50) NOT NULL,
    content text NOT NULL,
    votes integer DEFAULT 0,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    comments_count integer DEFAULT 0,
    is_pinned boolean DEFAULT false,
    display_order integer DEFAULT 0,
    attachments jsonb DEFAULT '[]'::jsonb,
    team_id uuid,
    team_name character varying(100)
);

CREATE TABLE public.sprint_retrospective_entry_votes (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    entry_id uuid NOT NULL,
    user_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.sprint_retrospective_feedback (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    retrospective_id uuid NOT NULL,
    category character varying(50) NOT NULL,
    rating integer NOT NULL,
    content text,
    suggested_improvement text,
    is_anonymous boolean DEFAULT false,
    user_id uuid,
    created_at timestamp with time zone DEFAULT now(),
    CONSTRAINT sprint_retrospective_feedback_rating_check CHECK (((rating >= 1) AND (rating <= 5)))
);

CREATE TABLE public.sprint_retrospective_history (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    retrospective_id uuid NOT NULL,
    milestone character varying(100) NOT NULL,
    description text,
    actor_id uuid,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.sprint_retrospective_participants (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    retrospective_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role character varying(50) DEFAULT 'Member'::character varying,
    attendance_status character varying(50) DEFAULT 'ATTENDED'::character varying,
    joined_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.sprint_retrospective_templates (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    institute_id uuid NOT NULL,
    name character varying(100) NOT NULL,
    description text,
    categories jsonb DEFAULT '["What Went Well?", "What Didn''t Go Well?", "What Should Improve?"]'::jsonb,
    is_default boolean DEFAULT false,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.sprint_retrospectives (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    institute_id uuid NOT NULL,
    sprint_id uuid NOT NULL,
    facilitator_id uuid,
    summary text,
    completed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now(),
    title character varying(255) DEFAULT 'Sprint Retrospective'::character varying,
    status character varying(50) DEFAULT 'COMPLETED'::character varying,
    session_date timestamp with time zone DEFAULT now(),
    duration_minutes integer DEFAULT 60,
    session_type character varying(50) DEFAULT 'Standard Retrospective'::character varying,
    sprint_goal text,
    meeting_link text,
    visibility character varying(50) DEFAULT 'TEAM'::character varying,
    notes text,
    is_archived boolean DEFAULT false
);

CREATE TABLE public.sprint_team_capacities (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    sprint_id uuid NOT NULL,
    team_name character varying(100) NOT NULL,
    total_capacity_hours numeric(10,2) DEFAULT 280.0,
    planned_work_hours numeric(10,2) DEFAULT 257.0,
    actual_work_hours numeric(10,2) DEFAULT 217.0,
    remaining_capacity_hours numeric(10,2) DEFAULT 23.0,
    utilization_pct numeric(5,2) DEFAULT 91.8,
    over_allocation_hours numeric(10,2) DEFAULT 0.0,
    overloaded_members_count integer DEFAULT 1,
    notes text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.sprint_workload_reassignments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    sprint_id uuid NOT NULL,
    work_item_id uuid,
    from_user_id uuid,
    to_user_id uuid,
    hours_transferred numeric(10,2) DEFAULT 0.0,
    reason text,
    actor_id uuid,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.student_achievements (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    student_id uuid,
    achievement_id uuid,
    earned_at timestamp with time zone DEFAULT now(),
    progress numeric(5,2) DEFAULT 100,
    awarded_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    recipient_type text DEFAULT 'STUDENT'::text,
    status text DEFAULT 'UNLOCKED'::text,
    nominated_by uuid,
    approved_by uuid,
    revoked_at timestamp with time zone,
    revoked_by uuid,
    revoke_reason text,
    evidence_url text,
    certificate_id uuid
);

CREATE TABLE public.student_learning_bookmarks (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    item_type character varying(40) NOT NULL,
    item_id text NOT NULL,
    exam_id uuid,
    title text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.student_learning_notes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    exam_id uuid,
    question_id uuid,
    topic_name text,
    resource_id text,
    collection_name text DEFAULT 'General Revision'::text,
    title text,
    note_text text NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    course_id uuid,
    topic_id uuid,
    section_anchor text,
    highlight_text text,
    highlight_color text DEFAULT '#FEF08A'::text,
    video_timestamp_sec integer,
    is_pinned boolean DEFAULT false
);

CREATE TABLE public.student_resource_progress (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    resource_source character varying(40) NOT NULL,
    resource_id text NOT NULL,
    topic_name text,
    subject_name text,
    status character varying(30) DEFAULT 'not_started'::character varying NOT NULL,
    progress_pct numeric(5,2) DEFAULT 0.0 NOT NULL,
    playback_position_sec integer DEFAULT 0 NOT NULL,
    time_spent_sec integer DEFAULT 0 NOT NULL,
    started_at timestamp with time zone,
    completed_at timestamp with time zone,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.student_topic_practice_attempts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    source_exam_id uuid,
    subject_name text,
    topic_name text NOT NULL,
    difficulty character varying(30) DEFAULT 'mixed'::character varying,
    mode character varying(40) DEFAULT 'topic_practice'::character varying,
    question_ids jsonb DEFAULT '[]'::jsonb NOT NULL,
    questions_snapshot jsonb DEFAULT '[]'::jsonb NOT NULL,
    answers jsonb DEFAULT '{}'::jsonb NOT NULL,
    evaluation_details jsonb DEFAULT '{}'::jsonb NOT NULL,
    score numeric(8,2),
    max_marks numeric(8,2),
    correct_count integer DEFAULT 0,
    incorrect_count integer DEFAULT 0,
    unanswered_count integer DEFAULT 0,
    accuracy_pct numeric(5,2),
    status character varying(30) DEFAULT 'in_progress'::character varying NOT NULL,
    started_at timestamp with time zone DEFAULT now() NOT NULL,
    completed_at timestamp with time zone,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.student_topic_progress (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    student_id uuid,
    topic_id uuid,
    completed boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    course_id uuid,
    progress_pct numeric(5,2) DEFAULT 0,
    last_position_seconds integer DEFAULT 0,
    last_page integer DEFAULT 0,
    last_slide integer DEFAULT 0,
    time_spent_seconds integer DEFAULT 0,
    scroll_pct numeric(5,2) DEFAULT 0,
    completed_at timestamp with time zone,
    last_accessed_at timestamp with time zone DEFAULT now(),
    completion_verified boolean DEFAULT false,
    xp_awarded boolean DEFAULT false,
    xp_amount_awarded integer DEFAULT 0
);

CREATE TABLE public.student_trip_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    trip_id uuid,
    student_id uuid,
    stop_id uuid,
    status text DEFAULT 'yet_to_pick'::text NOT NULL,
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    drop_stop_id uuid,
    CONSTRAINT student_trip_logs_status_check CHECK ((status = ANY (ARRAY['yet_to_pick'::text, 'picked'::text, 'dropped'::text, 'absent'::text])))
);

CREATE TABLE public.study_assistant_conversations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    exam_id uuid,
    topic_name text,
    title text DEFAULT 'AI Study Assistant'::text,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone
);

CREATE TABLE public.study_assistant_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    conversation_id uuid NOT NULL,
    student_id uuid NOT NULL,
    role character varying(20) NOT NULL,
    content text NOT NULL,
    topic_name text,
    suggestions jsonb DEFAULT '[]'::jsonb NOT NULL,
    feedback character varying(20),
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.support_access_approvals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    session_id uuid NOT NULL,
    requested_by uuid NOT NULL,
    approved_by uuid,
    status text DEFAULT 'pending'::text NOT NULL,
    decision_note text,
    decided_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT support_access_approvals_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text])))
);

CREATE TABLE public.support_permission_definitions (
    permission_key text NOT NULL,
    label text NOT NULL,
    category text NOT NULL,
    description text,
    is_sensitive boolean DEFAULT false NOT NULL,
    maps_to_institute_keys text[] DEFAULT ARRAY[]::text[] NOT NULL,
    display_order integer DEFAULT 0 NOT NULL
);

CREATE TABLE public.support_session_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    session_id uuid NOT NULL,
    platform_user_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    http_method text NOT NULL,
    endpoint_path text NOT NULL,
    action text NOT NULL,
    resource text NOT NULL,
    resource_id text,
    status_code integer DEFAULT 200 NOT NULL,
    correlation_id text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.support_session_permissions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    session_id uuid NOT NULL,
    permission_key text NOT NULL,
    is_sensitive boolean DEFAULT false NOT NULL,
    granted boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.support_sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    session_code text NOT NULL,
    platform_user_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    target_context_role text DEFAULT 'institute_support_viewer'::text NOT NULL,
    target_user_id uuid,
    reason text NOT NULL,
    ticket_id uuid,
    status text DEFAULT 'active'::text NOT NULL,
    requires_approval boolean DEFAULT false NOT NULL,
    duration_minutes integer DEFAULT 30 NOT NULL,
    started_at timestamp with time zone,
    expires_at timestamp with time zone,
    ended_at timestamp with time zone,
    ended_by uuid,
    revoke_reason text,
    ip_address text,
    user_agent text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT support_sessions_duration_minutes_check CHECK (((duration_minutes >= 5) AND (duration_minutes <= 240))),
    CONSTRAINT support_sessions_reason_check CHECK ((char_length(TRIM(BOTH FROM reason)) >= 10)),
    CONSTRAINT support_sessions_status_check CHECK ((status = ANY (ARRAY['pending_approval'::text, 'active'::text, 'expired'::text, 'revoked'::text, 'ended'::text, 'rejected'::text])))
);

CREATE TABLE public.user_documents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id text NOT NULL,
    owner_id uuid,
    shared_with_id uuid,
    shared_by_id uuid,
    title text NOT NULL,
    description text,
    category text DEFAULT 'my_uploads'::text NOT NULL,
    file_url text,
    file_name text,
    file_size bigint,
    mime_type text,
    storage_path text,
    content text,
    source_chat_session_id text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    folder_id uuid,
    department text DEFAULT 'All'::text,
    tags text[] DEFAULT '{}'::text[],
    file_type text DEFAULT 'PDF'::text,
    access_type text DEFAULT 'Viewer'::text,
    approval_status text DEFAULT 'Approved'::text,
    approval_notes text,
    version_number integer DEFAULT 1,
    current_version_id uuid,
    is_starred boolean DEFAULT false,
    is_archived boolean DEFAULT false,
    is_deleted boolean DEFAULT false,
    deleted_at timestamp with time zone,
    deleted_by_id uuid,
    expiry_date date,
    responsible_person_id uuid,
    module_key text,
    entity_type text,
    entity_id text,
    download_count integer DEFAULT 0,
    preview_count integer DEFAULT 0
);

CREATE TABLE public.vault_secret_metadata (
    secret_id uuid NOT NULL,
    path text NOT NULL,
    secret_type text NOT NULL,
    next_rotation timestamp with time zone,
    status text DEFAULT 'Active'::text NOT NULL,
    created_by text DEFAULT 'Super Admin'::text NOT NULL,
    modified_by text DEFAULT 'System'::text NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    scope text DEFAULT 'global'::text NOT NULL,
    user_id uuid,
    secret_key_name text,
    CONSTRAINT vault_secret_metadata_scope_check CHECK ((scope = ANY (ARRAY['global'::text, 'individual'::text])))
);

CREATE TABLE public.vault_secret_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    secret_id uuid,
    version integer NOT NULL,
    secret_value text NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    created_by text DEFAULT 'Super Admin'::text NOT NULL,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.work_board_members (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    board_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role character varying(50) DEFAULT 'MEMBER'::character varying NOT NULL,
    permissions jsonb DEFAULT '[]'::jsonb,
    joined_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.work_boards (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    institute_id uuid NOT NULL,
    name character varying(255) NOT NULL,
    code character varying(50) NOT NULL,
    description text,
    board_type character varying(50) DEFAULT 'KANBAN'::character varying NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.work_homework_submissions (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    work_item_id uuid NOT NULL,
    student_id uuid NOT NULL,
    submission_status character varying(50) DEFAULT 'NOT_SUBMITTED'::character varying NOT NULL,
    submission_text text,
    attachments jsonb DEFAULT '[]'::jsonb,
    submitted_at timestamp with time zone,
    marks_obtained numeric(6,2),
    teacher_feedback text,
    evaluated_by uuid,
    evaluated_at timestamp with time zone,
    feedback_published boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    attempt_number integer DEFAULT 1,
    submission_link text,
    is_late boolean DEFAULT false,
    xp_awarded boolean DEFAULT false,
    xp_amount integer DEFAULT 0
);

CREATE TABLE public.work_item_activity_logs (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    work_item_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    actor_id uuid,
    action_type character varying(50) NOT NULL,
    field_name character varying(50),
    old_value text,
    new_value text,
    message text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.work_item_assignees (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    work_item_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role_type character varying(50) DEFAULT 'PRIMARY'::character varying NOT NULL,
    assigned_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.work_item_attachments (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    work_item_id uuid NOT NULL,
    file_name character varying(255) NOT NULL,
    file_url text NOT NULL,
    file_size_bytes bigint DEFAULT 0 NOT NULL,
    file_type character varying(100) DEFAULT 'document'::character varying NOT NULL,
    uploaded_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.work_item_checklists (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    work_item_id uuid NOT NULL,
    title character varying(300) NOT NULL,
    is_completed boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    completed_at timestamp with time zone
);

CREATE TABLE public.work_item_comments (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    work_item_id uuid NOT NULL,
    user_id uuid NOT NULL,
    comment_text text NOT NULL,
    is_internal boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.work_item_dependencies (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    work_item_id uuid NOT NULL,
    depends_on_item_id uuid NOT NULL,
    dependency_type character varying(50) DEFAULT 'BLOCKS'::character varying NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.work_item_labels (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    work_item_id uuid NOT NULL,
    label character varying(100) NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.work_items (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    institute_id uuid NOT NULL,
    board_id uuid NOT NULL,
    sprint_id uuid,
    item_number character varying(30) NOT NULL,
    title character varying(500) NOT NULL,
    description text,
    work_type character varying(50) DEFAULT 'TASK'::character varying NOT NULL,
    priority character varying(50) DEFAULT 'MEDIUM'::character varying NOT NULL,
    status character varying(50) DEFAULT 'NEW'::character varying NOT NULL,
    category character varying(100) DEFAULT 'General'::character varying NOT NULL,
    parent_id uuid,
    rank numeric(15,4) DEFAULT 1000.0000 NOT NULL,
    progress_percentage integer DEFAULT 0 NOT NULL,
    story_points numeric(6,2) DEFAULT 0,
    estimated_hours numeric(6,2) DEFAULT 0,
    actual_hours numeric(6,2) DEFAULT 0,
    remaining_hours numeric(6,2) DEFAULT 0,
    reporter_id uuid,
    start_date date,
    due_date date,
    completed_at timestamp with time zone,
    academic_year_id uuid,
    class_id uuid,
    section_id uuid,
    subject_id uuid,
    is_class_wide boolean DEFAULT true,
    max_marks numeric(6,2) DEFAULT 0,
    submission_deadline timestamp with time zone,
    submission_format character varying(50) DEFAULT 'ANY'::character varying,
    affected_module character varying(100),
    environment character varying(50),
    severity character varying(50),
    reproduction_steps text,
    expected_result text,
    actual_result text,
    resolution_notes text,
    request_category character varying(100),
    approval_status character varying(50) DEFAULT 'NONE'::character varying,
    approver_id uuid,
    is_archived boolean DEFAULT false NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    reason character varying(255),
    target_role character varying(50),
    assignment_mode character varying(30) DEFAULT 'INDIVIDUAL'::character varying,
    team_id uuid,
    team_name character varying(100),
    academic_session text DEFAULT '2026-27'::text,
    term_code character varying(40),
    counts_toward_result boolean DEFAULT true NOT NULL,
    xp_reward integer DEFAULT 0 NOT NULL,
    course_id uuid,
    chapter_id uuid,
    topic_id uuid,
    assignment_type_code text,
    assignment_mode_code text DEFAULT 'mandatory'::text,
    publication_status text DEFAULT 'published'::text,
    scheduled_publish_at timestamp with time zone,
    grace_period_hours integer DEFAULT 0,
    allow_late_submission boolean DEFAULT true,
    max_attempts integer DEFAULT 1,
    estimated_minutes integer DEFAULT 45,
    learning_outcomes jsonb DEFAULT '[]'::jsonb,
    submission_rules_json jsonb DEFAULT '{}'::jsonb,
    evaluation_rules_json jsonb DEFAULT '{}'::jsonb,
    xp_rules_json jsonb DEFAULT '{}'::jsonb,
    target_section_ids uuid[] DEFAULT '{}'::uuid[],
    target_student_ids uuid[] DEFAULT '{}'::uuid[],
    deleted_at timestamp with time zone,
    xp_disbursed boolean DEFAULT false NOT NULL,
    xp_disbursed_at timestamp with time zone,
    xp_disbursed_total integer DEFAULT 0 NOT NULL,
    xp_disbursed_per_member integer DEFAULT 0 NOT NULL,
    xp_disbursed_count integer DEFAULT 0 NOT NULL
);

CREATE TABLE public.work_saved_views (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    institute_id uuid NOT NULL,
    user_id uuid NOT NULL,
    view_name character varying(150) NOT NULL,
    view_type character varying(50) DEFAULT 'BOARD'::character varying NOT NULL,
    filters jsonb DEFAULT '{}'::jsonb NOT NULL,
    is_shared boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.work_sprint_daily_snapshots (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    sprint_id uuid NOT NULL,
    snapshot_date date NOT NULL,
    day_label character varying(30) NOT NULL,
    ideal_remaining_items integer DEFAULT 0 NOT NULL,
    actual_remaining_items integer DEFAULT 0 NOT NULL,
    ideal_remaining_hours numeric(8,2) DEFAULT 0,
    actual_remaining_hours numeric(8,2) DEFAULT 0,
    completed_items_count integer DEFAULT 0 NOT NULL,
    total_items_count integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.work_sprints (
    id uuid DEFAULT extensions.uuid_generate_v4() NOT NULL,
    institute_id uuid NOT NULL,
    board_id uuid NOT NULL,
    name character varying(255) NOT NULL,
    sprint_number integer DEFAULT 1 NOT NULL,
    goal text,
    status character varying(50) DEFAULT 'PLANNED'::character varying NOT NULL,
    team_name character varying(100) DEFAULT 'All Teams'::character varying,
    start_date date NOT NULL,
    end_date date NOT NULL,
    working_days integer DEFAULT 10 NOT NULL,
    capacity_hours numeric(10,2) DEFAULT 160.00 NOT NULL,
    total_points numeric(10,2) DEFAULT 0,
    owner_id uuid,
    retrospective_notes text,
    completed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    capacity_unit character varying(20) DEFAULT 'HOURS'::character varying,
    working_hours_per_day numeric(5,2) DEFAULT 8.0,
    calendar_configuration jsonb DEFAULT '{"working_days": ["MON", "TUE", "WED", "THU", "FRI"], "exclude_weekends": true}'::jsonb,
    color character varying(30) DEFAULT '#2563EB'::character varying,
    is_archived boolean DEFAULT false,
    deleted_at timestamp with time zone
);

CREATE TABLE public.work_team_activities (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    team_id uuid NOT NULL,
    activity_type character varying(50) NOT NULL,
    description text NOT NULL,
    actor_name character varying(150) DEFAULT 'System Admin'::character varying NOT NULL,
    actor_id uuid,
    created_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.work_team_members (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    team_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role character varying(100) DEFAULT 'Developer'::character varying,
    capacity_hours numeric(10,2) DEFAULT 40.0,
    daily_hours numeric(5,2) DEFAULT 8.0,
    is_lead boolean DEFAULT false,
    joined_at timestamp with time zone DEFAULT now(),
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.work_teams (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    name character varying(100) NOT NULL,
    department character varying(100),
    lead_id uuid,
    description text,
    icon character varying(50) DEFAULT 'groups'::character varying,
    is_active boolean DEFAULT true,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    team_key character varying(20),
    color character varying(20) DEFAULT '#2563EB'::character varying,
    visibility character varying(50) DEFAULT 'INSTITUTE'::character varying,
    status character varying(50) DEFAULT 'ACTIVE'::character varying,
    default_capacity_hours numeric(10,2) DEFAULT 280.0,
    working_days integer DEFAULT 5,
    daily_hours numeric(5,2) DEFAULT 8.0,
    tags text[] DEFAULT ARRAY['Digital Campus'::text, 'Student Portal'::text, 'Academics'::text, 'Integration'::text],
    goal text,
    is_archived boolean DEFAULT false
);

CREATE TABLE public.xp_appeals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    appellant_id uuid NOT NULL,
    entity_type character varying(60) NOT NULL,
    entity_id uuid NOT NULL,
    reason text NOT NULL,
    evidence_url text,
    status character varying(40) DEFAULT 'OPEN'::character varying NOT NULL,
    resolution_notes text,
    resolved_by uuid,
    resolved_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_approval_records (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    entity_type character varying(60) NOT NULL,
    entity_id uuid NOT NULL,
    reviewer_id uuid,
    decision character varying(30) NOT NULL,
    comments text,
    previous_status text,
    new_status text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_competition_participants (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    competition_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    participant_id uuid,
    institution_id uuid,
    participant_type_code character varying(50) DEFAULT 'STUDENT'::character varying NOT NULL,
    team_id uuid,
    status character varying(40) DEFAULT 'JOINED'::character varying NOT NULL,
    progress_pct numeric(5,2) DEFAULT 0.0 NOT NULL,
    score numeric(10,2) DEFAULT 0.0 NOT NULL,
    baseline_score numeric(10,2) DEFAULT 0.0 NOT NULL,
    rank integer,
    xp_awarded integer DEFAULT 0 NOT NULL,
    results_finalized boolean DEFAULT false NOT NULL,
    joined_at timestamp with time zone DEFAULT now() NOT NULL,
    completed_at timestamp with time zone
);

CREATE TABLE public.xp_competition_submissions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    competition_id uuid NOT NULL,
    participant_record_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    submitted_by uuid,
    title character varying(250) NOT NULL,
    notes text,
    evidence_url text,
    evidence_document_id uuid,
    erp_reference_type text,
    erp_reference_id uuid,
    status character varying(40) DEFAULT 'PENDING'::character varying NOT NULL,
    reviewer_id uuid,
    reviewer_comments text,
    score_awarded numeric(10,2),
    reviewed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_competition_team_members (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    team_id uuid NOT NULL,
    participant_id uuid NOT NULL,
    role_in_team character varying(50) DEFAULT 'MEMBER'::character varying,
    joined_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_competition_teams (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    competition_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    name character varying(150) NOT NULL,
    owner_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_competitions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    campus_id uuid,
    title character varying(250) NOT NULL,
    description text,
    image_url text,
    icon character varying(30) DEFAULT '🚀'::character varying,
    category_code character varying(100) DEFAULT 'ACADEMIC'::character varying NOT NULL,
    competition_type_code character varying(50) DEFAULT 'INDIVIDUAL'::character varying NOT NULL,
    recipient_type_code character varying(50) DEFAULT 'STUDENT'::character varying NOT NULL,
    visibility character varying(50) DEFAULT 'PUBLIC'::character varying NOT NULL,
    rules_text text,
    eligibility_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    audience_config jsonb DEFAULT '{}'::jsonb NOT NULL,
    start_at timestamp with time zone DEFAULT now() NOT NULL,
    end_at timestamp with time zone DEFAULT (now() + '30 days'::interval) NOT NULL,
    registration_deadline timestamp with time zone,
    submission_deadline timestamp with time zone,
    timezone character varying(60) DEFAULT 'Asia/Kolkata'::character varying,
    scoring_config jsonb DEFAULT '{"max_xp": 1000, "milestone_xp": 100, "completion_xp": 200, "first_place_xp": 500, "third_place_xp": 150, "second_place_xp": 300, "participation_xp": 50, "requires_approval": false}'::jsonb NOT NULL,
    max_xp integer DEFAULT 1000 NOT NULL,
    participation_mode character varying(50) DEFAULT 'INDIVIDUAL'::character varying NOT NULL,
    evidence_config jsonb DEFAULT '{"type": "NONE", "approver_role": "teacher"}'::jsonb NOT NULL,
    reward_config jsonb DEFAULT '{"xp": true, "badge": true, "certificate": true}'::jsonb NOT NULL,
    status character varying(40) DEFAULT 'ACTIVE'::character varying NOT NULL,
    is_featured boolean DEFAULT false NOT NULL,
    academic_year character varying(50) DEFAULT '2026-27'::character varying,
    term_code character varying(50) DEFAULT 'CURRENT_TERM'::character varying,
    created_by uuid,
    updated_by uuid,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_goal_assignments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    goal_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    assignee_id uuid,
    institution_id uuid,
    assignee_type_code character varying(50) DEFAULT 'STUDENT'::character varying NOT NULL,
    current_progress_pct numeric(5,2) DEFAULT 0.0 NOT NULL,
    status_code character varying(50) DEFAULT 'IN_PROGRESS'::character varying NOT NULL,
    xp_awarded integer DEFAULT 0 NOT NULL,
    assigned_at timestamp with time zone DEFAULT now() NOT NULL,
    completed_at timestamp with time zone
);

CREATE TABLE public.xp_goal_comments (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    goal_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    author_id uuid,
    comment_text text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_goal_key_results (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    goal_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    title character varying(250) NOT NULL,
    metric_source character varying(50) DEFAULT 'MANUAL'::character varying NOT NULL,
    erp_filter jsonb DEFAULT '{}'::jsonb NOT NULL,
    baseline_value numeric(10,2) DEFAULT 0.0 NOT NULL,
    target_value numeric(10,2) DEFAULT 100.0 NOT NULL,
    current_value numeric(10,2) DEFAULT 0.0 NOT NULL,
    unit character varying(50) DEFAULT '%'::character varying,
    weight numeric(6,2) DEFAULT 1.0 NOT NULL,
    progress_pct numeric(5,2) DEFAULT 0.0 NOT NULL,
    status_code character varying(50) DEFAULT 'IN_PROGRESS'::character varying,
    sort_order integer DEFAULT 0 NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_goal_milestones (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    goal_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    title character varying(200) NOT NULL,
    target_pct numeric(5,2) DEFAULT 50.0 NOT NULL,
    xp_reward integer DEFAULT 50 NOT NULL,
    due_date date,
    status character varying(40) DEFAULT 'PENDING'::character varying NOT NULL,
    approved_by uuid,
    approved_at timestamp with time zone,
    xp_awarded boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_goal_progress_updates (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    goal_id uuid NOT NULL,
    key_result_id uuid,
    institute_id uuid NOT NULL,
    updated_by uuid,
    previous_value numeric(10,2) DEFAULT 0.0,
    new_value numeric(10,2) NOT NULL,
    notes text,
    evidence_url text,
    evidence_document_id uuid,
    approval_status character varying(40) DEFAULT 'APPROVED'::character varying NOT NULL,
    reviewed_by uuid,
    reviewed_at timestamp with time zone,
    reviewer_feedback text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_goals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    campus_id uuid,
    title character varying(250) NOT NULL,
    description text,
    icon character varying(30) DEFAULT '🎯'::character varying,
    category_code character varying(100) DEFAULT 'ACADEMIC_EXCELLENCE'::character varying NOT NULL,
    recipient_type_code character varying(50) DEFAULT 'STUDENT'::character varying NOT NULL,
    academic_year character varying(50) DEFAULT '2026-27'::character varying,
    term_code character varying(50) DEFAULT 'CURRENT_TERM'::character varying,
    owner_id uuid,
    reviewer_id uuid,
    start_date date DEFAULT CURRENT_DATE NOT NULL,
    end_date date DEFAULT (CURRENT_DATE + '90 days'::interval) NOT NULL,
    priority_code character varying(50) DEFAULT 'HIGH'::character varying,
    baseline_value numeric(10,2) DEFAULT 0.0 NOT NULL,
    target_value numeric(10,2) DEFAULT 100.0 NOT NULL,
    current_value numeric(10,2) DEFAULT 0.0 NOT NULL,
    measurement_unit character varying(50) DEFAULT '%'::character varying,
    progress_pct numeric(5,2) DEFAULT 0.0 NOT NULL,
    update_frequency character varying(50) DEFAULT 'WEEKLY'::character varying,
    xp_reward integer DEFAULT 250 NOT NULL,
    bonus_conditions jsonb DEFAULT '{}'::jsonb NOT NULL,
    evidence_required boolean DEFAULT false NOT NULL,
    approval_required boolean DEFAULT false NOT NULL,
    visibility character varying(50) DEFAULT 'PUBLIC'::character varying,
    status_code character varying(50) DEFAULT 'ON_TRACK'::character varying NOT NULL,
    is_featured boolean DEFAULT false NOT NULL,
    target_scope_config jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_by uuid,
    updated_by uuid,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_leaderboard_snapshots (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    recipient_type_code character varying(50) NOT NULL,
    period_code character varying(50) NOT NULL,
    snapshot_date date DEFAULT CURRENT_DATE NOT NULL,
    recipient_id uuid,
    institution_id uuid,
    rank integer NOT NULL,
    total_xp integer DEFAULT 0 NOT NULL,
    normalized_score numeric(10,2) DEFAULT 0.0 NOT NULL,
    captured_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_levels (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    recipient_type_code character varying(50) DEFAULT 'STUDENT'::character varying NOT NULL,
    level_number integer NOT NULL,
    level_name character varying(100) NOT NULL,
    min_xp integer NOT NULL,
    max_xp integer,
    badge_icon character varying(50) DEFAULT '⭐'::character varying,
    badge_color character varying(30) DEFAULT '#6366F1'::character varying,
    description text,
    benefits jsonb DEFAULT '[]'::jsonb NOT NULL,
    progression_conditions jsonb DEFAULT '{}'::jsonb NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_module_settings (
    institute_id uuid NOT NULL,
    xp_enabled boolean DEFAULT true NOT NULL,
    leaderboard_enabled boolean DEFAULT true NOT NULL,
    competitions_enabled boolean DEFAULT true NOT NULL,
    okrs_enabled boolean DEFAULT true NOT NULL,
    achievements_enabled boolean DEFAULT true NOT NULL,
    rewards_enabled boolean DEFAULT true NOT NULL,
    public_student_ranking boolean DEFAULT true NOT NULL,
    show_full_names_public boolean DEFAULT true NOT NULL,
    allow_appeals boolean DEFAULT true NOT NULL,
    default_ranking_period character varying(50) DEFAULT 'CURRENT_TERM'::character varying,
    default_visibility character varying(50) DEFAULT 'INSTITUTION'::character varying,
    tie_handling character varying(50) DEFAULT 'COMPETITION_RANK'::character varying,
    min_participation_xp integer DEFAULT 0 NOT NULL,
    normalize_institution_scores boolean DEFAULT true NOT NULL,
    academic_year character varying(50) DEFAULT '2026-27'::character varying,
    current_term character varying(50) DEFAULT 'CURRENT_TERM'::character varying,
    approval_config jsonb DEFAULT '{"manual_xp": true, "xp_reversal": true, "goal_completion": true, "reward_redemption": true, "competition_results": true, "achievement_nomination": true}'::jsonb NOT NULL,
    notification_config jsonb DEFAULT '{"reward": true, "level_up": true, "xp_awarded": true, "achievement": true, "competition": true, "goal_milestone": true}'::jsonb NOT NULL,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_reward_redemptions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    reward_id uuid NOT NULL,
    recipient_id uuid,
    institution_id uuid,
    recipient_type_code character varying(50) DEFAULT 'STUDENT'::character varying NOT NULL,
    quantity integer DEFAULT 1 NOT NULL,
    xp_cost_total integer NOT NULL,
    status_code character varying(40) DEFAULT 'PENDING_APPROVAL'::character varying NOT NULL,
    approval_notes text,
    approved_by uuid,
    approved_at timestamp with time zone,
    delivered_by uuid,
    delivered_at timestamp with time zone,
    delivery_reference text,
    rating integer,
    feedback text,
    expires_at timestamp with time zone,
    idempotency_key text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT xp_reward_redemptions_quantity_check CHECK ((quantity > 0)),
    CONSTRAINT xp_reward_redemptions_rating_check CHECK (((rating >= 1) AND (rating <= 5))),
    CONSTRAINT xp_reward_redemptions_xp_cost_total_check CHECK ((xp_cost_total >= 0))
);

CREATE TABLE public.xp_rewards (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    campus_id uuid,
    title character varying(200) NOT NULL,
    description text,
    category_code character varying(100) DEFAULT 'ACADEMIC_REWARDS'::character varying NOT NULL,
    reward_type_code character varying(60) DEFAULT 'CERTIFICATE'::character varying NOT NULL,
    recipient_type_code character varying(50) DEFAULT 'STUDENT'::character varying NOT NULL,
    eligible_roles text[] DEFAULT '{}'::text[],
    eligible_classes text[] DEFAULT '{}'::text[],
    eligible_departments text[] DEFAULT '{}'::text[],
    image_url text,
    icon character varying(30) DEFAULT '🎁'::character varying,
    xp_cost integer NOT NULL,
    stock_quantity integer,
    reserved_stock integer DEFAULT 0 NOT NULL,
    is_physical boolean DEFAULT false NOT NULL,
    valid_from date,
    valid_until date,
    redemption_limit_per_user integer DEFAULT 0 NOT NULL,
    requires_approval boolean DEFAULT true NOT NULL,
    delivery_method character varying(100) DEFAULT 'DIGITAL_WALLET'::character varying,
    availability_status character varying(40) DEFAULT 'ACTIVE'::character varying NOT NULL,
    terms_conditions text,
    is_featured boolean DEFAULT false NOT NULL,
    rating_avg numeric(3,2) DEFAULT 4.8,
    created_by uuid,
    updated_by uuid,
    deleted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT xp_rewards_reserved_stock_check CHECK ((reserved_stock >= 0)),
    CONSTRAINT xp_rewards_xp_cost_check CHECK ((xp_cost >= 0))
);

CREATE TABLE public.xp_rules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    rule_code character varying(100) NOT NULL,
    activity_name character varying(200) NOT NULL,
    description text,
    activity_category_code character varying(100) DEFAULT 'ACADEMIC'::character varying NOT NULL,
    recipient_type_code character varying(50) DEFAULT 'STUDENT'::character varying NOT NULL,
    xp_amount integer DEFAULT 10 NOT NULL,
    calculation_mode character varying(30) DEFAULT 'FIXED'::character varying NOT NULL,
    conditions jsonb DEFAULT '{}'::jsonb NOT NULL,
    max_per_day integer,
    max_per_week integer,
    max_per_month integer,
    frequency_code character varying(50) DEFAULT 'PER_EVENT'::character varying,
    requires_approval boolean DEFAULT false NOT NULL,
    effective_from date,
    effective_until date,
    is_active boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.xp_transactions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    student_id uuid NOT NULL,
    amount integer NOT NULL,
    source_type text NOT NULL,
    source_id uuid,
    description text,
    created_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    recipient_type text DEFAULT 'STUDENT'::text,
    campus_id uuid,
    category_code text DEFAULT 'ACADEMIC'::text,
    rule_id uuid,
    awarded_by uuid,
    approval_status text DEFAULT 'APPROVED'::text NOT NULL,
    approved_by uuid,
    approved_at timestamp with time zone,
    academic_year character varying(50) DEFAULT '2026-27'::character varying,
    term_code character varying(50) DEFAULT 'CURRENT_TERM'::character varying,
    idempotency_key text,
    reversal_of_id uuid,
    is_reversed boolean DEFAULT false NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb
);

-- Sequence ownership bindings
ALTER SEQUENCE public.broadcast_analytics_snapshots_id_seq OWNED BY public.broadcast_analytics_snapshots.id;

ALTER SEQUENCE public.broadcast_destinations_id_seq OWNED BY public.broadcast_destinations.id;

ALTER SEQUENCE public.broadcast_health_snapshots_id_seq OWNED BY public.broadcast_health_snapshots.id;

ALTER SEQUENCE public.broadcast_platform_accounts_id_seq OWNED BY public.broadcast_platform_accounts.id;

ALTER SEQUENCE public.broadcast_settings_id_seq OWNED BY public.broadcast_settings.id;

ALTER SEQUENCE public.live_broadcasts_id_seq OWNED BY public.live_broadcasts.id;

-- Sequence column defaults
ALTER TABLE ONLY public.broadcast_analytics_snapshots ALTER COLUMN id SET DEFAULT nextval('public.broadcast_analytics_snapshots_id_seq'::regclass);

ALTER TABLE ONLY public.broadcast_destinations ALTER COLUMN id SET DEFAULT nextval('public.broadcast_destinations_id_seq'::regclass);

ALTER TABLE ONLY public.broadcast_health_snapshots ALTER COLUMN id SET DEFAULT nextval('public.broadcast_health_snapshots_id_seq'::regclass);

ALTER TABLE ONLY public.broadcast_platform_accounts ALTER COLUMN id SET DEFAULT nextval('public.broadcast_platform_accounts_id_seq'::regclass);

ALTER TABLE ONLY public.broadcast_settings ALTER COLUMN id SET DEFAULT nextval('public.broadcast_settings_id_seq'::regclass);

ALTER TABLE ONLY public.live_broadcasts ALTER COLUMN id SET DEFAULT nextval('public.live_broadcasts_id_seq'::regclass);

