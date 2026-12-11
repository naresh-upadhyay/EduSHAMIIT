-- ============================================================================
-- EduSHAMIIT Consolidated Baseline Migration
-- ============================================================================
SET statement_timeout = 0;
SET lock_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SET check_function_bodies = false;
SET search_path TO public, auth, extensions, storage;

-- Core Tenants, Auth, RBAC, Lookups & Governance (44 tables)

CREATE TABLE public.agreement_acceptances (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    agreement_id uuid NOT NULL,
    version_id uuid NOT NULL,
    accepted_by_user_id uuid,
    accepted_by_name text NOT NULL,
    accepted_by_email text NOT NULL,
    accepted_by_role text,
    ip_address text,
    user_agent text,
    consent_metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    accepted_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.agreement_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    agreement_id uuid NOT NULL,
    version_number text NOT NULL,
    content_markdown text NOT NULL,
    effective_from timestamp with time zone DEFAULT now() NOT NULL,
    jurisdiction text DEFAULT 'India (DPDP Act 2023)'::text NOT NULL,
    is_current boolean DEFAULT false NOT NULL,
    published_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    change_summary text,
    approved_by_legal text
);

CREATE TABLE public.app_roles (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name character varying(50) NOT NULL,
    description text,
    permissions text[] DEFAULT '{}'::text[] NOT NULL,
    is_custom boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()),
    code character varying(100) NOT NULL,
    status character varying(20) DEFAULT 'Active'::character varying,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()),
    draft_permissions text[] DEFAULT '{}'::text[],
    created_by uuid,
    updated_by uuid,
    display_name character varying(150),
    parent_role_id uuid,
    level integer DEFAULT 1,
    role_type character varying(30) DEFAULT 'SYSTEM'::character varying,
    inherit_permissions boolean DEFAULT true,
    institute_id uuid,
    display_order integer DEFAULT 0,
    is_system_root boolean DEFAULT false NOT NULL,
    portal_access text[] DEFAULT ARRAY['ADMIN'::text] NOT NULL,
    default_scope text DEFAULT 'INSTITUTE'::text NOT NULL,
    perm_version integer DEFAULT 1 NOT NULL
);

CREATE TABLE public.audit_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    user_email text,
    user_name text,
    user_role text,
    event_type text NOT NULL,
    module text NOT NULL,
    action text NOT NULL,
    resource text,
    resource_type text,
    ip_address text,
    status text NOT NULL,
    changes jsonb,
    user_agent text,
    session_id text,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT audit_logs_status_check CHECK ((status = ANY (ARRAY['Success'::text, 'Failed'::text])))
);

CREATE TABLE public.blocked_users (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    blocker_id uuid NOT NULL,
    blocked_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now(),
    institute_id uuid,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT blocked_users_self_check CHECK ((blocker_id <> blocked_id))
);

CREATE TABLE public.building_floors (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    building_id uuid NOT NULL,
    name character varying(100) NOT NULL,
    floor_code character varying(50) NOT NULL,
    floor_level integer DEFAULT 0 NOT NULL,
    floor_order integer DEFAULT 0 NOT NULL,
    floor_type character varying(50) DEFAULT 'Standard'::character varying,
    area numeric(12,2) DEFAULT 0,
    description text,
    floor_plan_url text,
    status character varying(30) DEFAULT 'Active'::character varying NOT NULL,
    notes text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by uuid
);

CREATE TABLE public.buildings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    campus_id uuid,
    name character varying(150) NOT NULL,
    code character varying(50) NOT NULL,
    building_type character varying(50) DEFAULT 'Academic'::character varying NOT NULL,
    description text,
    purpose text,
    address text,
    latitude numeric(10,7),
    longitude numeric(10,7),
    total_floors integer DEFAULT 1 NOT NULL,
    total_area numeric(12,2) DEFAULT 0,
    area_unit character varying(20) DEFAULT 'sq ft'::character varying NOT NULL,
    construction_year integer,
    num_entrances integer DEFAULT 1,
    num_emergency_exits integer DEFAULT 1,
    manager_name character varying(150),
    manager_contact character varying(50),
    manager_user_id uuid,
    department character varying(100),
    image_url text,
    fire_safety_cert_expiry date,
    occupancy_cert_expiry date,
    status character varying(30) DEFAULT 'Active'::character varying NOT NULL,
    notes text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by uuid
);

CREATE TABLE public.campuses (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    name character varying(150) NOT NULL,
    code character varying(50) NOT NULL,
    address text,
    city character varying(100),
    state character varying(100),
    country character varying(100) DEFAULT 'India'::character varying,
    postal_code character varying(30),
    status character varying(30) DEFAULT 'ACTIVE'::character varying NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by uuid
);

CREATE TABLE public.profiles (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id text NOT NULL,
    full_name text NOT NULL,
    role text DEFAULT 'student'::text NOT NULL,
    class text,
    department text,
    designation text,
    roll_number integer,
    employee_id text,
    gender text,
    date_of_birth date,
    blood_group text,
    email text,
    phone text,
    admission_number text,
    nationality text DEFAULT 'Indian'::text,
    religion text,
    category text,
    address text,
    house text,
    avatar_url text,
    father_name text,
    father_occupation text,
    father_phone text,
    mother_name text,
    mother_occupation text,
    mother_phone text,
    local_guardian text,
    qualification text,
    experience_years integer DEFAULT 0,
    rating numeric(2,1) DEFAULT 0.0,
    xp_points integer DEFAULT 0,
    learning_streak integer DEFAULT 0,
    best_streak integer DEFAULT 0,
    last_login timestamp with time zone DEFAULT CURRENT_DATE,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now(),
    session text,
    bio text,
    joining_date date DEFAULT now(),
    specialization text,
    failed_login_attempts integer DEFAULT 0 NOT NULL,
    lockout_until timestamp with time zone,
    status text DEFAULT 'Active'::text,
    last_failed_login timestamp with time zone,
    two_factor_enabled boolean DEFAULT false,
    alternative_email text,
    alternative_phone character varying(50),
    emergency_contact_name text,
    emergency_contact_phone character varying(50),
    email_notifications boolean DEFAULT true,
    sms_alerts boolean DEFAULT false,
    push_notifications boolean DEFAULT true,
    weekly_reports boolean DEFAULT true,
    system_alert_sounds boolean DEFAULT false,
    created_by uuid,
    updated_by uuid,
    manager_id uuid,
    is_verified boolean DEFAULT false,
    is_online boolean DEFAULT false,
    last_seen_at timestamp with time zone DEFAULT now(),
    ward_student_id uuid,
    preferred_language character varying(50) DEFAULT 'English (US)'::character varying,
    timezone character varying(100) DEFAULT '(GMT +05:30) Asia/Kolkata'::character varying,
    preferred_theme character varying(20) DEFAULT 'system'::character varying,
    address_line1 text,
    address_line2 text,
    city character varying(100),
    state character varying(100),
    pincode character varying(20),
    country character varying(100) DEFAULT 'India'::character varying,
    guardian_relationship character varying(50),
    guardian_phone character varying(30),
    guardian_email character varying(255),
    guardian_address text,
    two_factor_secret text,
    two_factor_backup_codes jsonb DEFAULT '[]'::jsonb,
    email_verified boolean DEFAULT false,
    phone_verified boolean DEFAULT false,
    emergency_contact_relation character varying(50),
    pan_number character varying(50),
    bank_name character varying(150),
    account_number character varying(100),
    ifsc_code character varying(50),
    role_id uuid,
    preferred_primary_color text,
    CONSTRAINT profiles_gender_check CHECK ((gender = ANY (ARRAY['Male'::text, 'Female'::text, 'Other'::text]))),
    CONSTRAINT profiles_status_check CHECK ((status = ANY (ARRAY['Active'::text, 'Inactive'::text, 'Locked'::text])))
);

CREATE TABLE public.lookup_keys (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    key_name character varying(150) NOT NULL,
    key_code character varying(150) NOT NULL,
    description text,
    key_type character varying(20) DEFAULT 'CUSTOM'::character varying NOT NULL,
    icon character varying(100) DEFAULT 'folder_outlined'::character varying,
    status character varying(20) DEFAULT 'ACTIVE'::character varying NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by uuid
);

CREATE TABLE public.lookup_usage_registry (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    lookup_key_id uuid NOT NULL,
    lookup_value_id uuid,
    module_name character varying(100) NOT NULL,
    table_name character varying(100) NOT NULL,
    record_count integer DEFAULT 0 NOT NULL,
    last_synced_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.lookup_values (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    lookup_key_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    value_name character varying(150) NOT NULL,
    value_code character varying(150) NOT NULL,
    description text,
    status character varying(20) DEFAULT 'ACTIVE'::character varying NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by uuid
);

CREATE TABLE public.password_resets (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    otp text NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    status text DEFAULT 'pending'::text,
    created_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    CONSTRAINT password_resets_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'verified'::text, 'used'::text])))
);

CREATE TABLE public.permission_requests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    request_code character varying(50),
    applicant_id uuid NOT NULL,
    applicant_role character varying(50) DEFAULT 'teacher'::character varying,
    permission_type character varying(100) NOT NULL,
    permission_date date NOT NULL,
    start_time time without time zone NOT NULL,
    end_time time without time zone NOT NULL,
    duration_hours numeric(4,2) DEFAULT 1.0,
    reason text NOT NULL,
    status character varying(50) DEFAULT 'PENDING'::character varying,
    approved_by uuid,
    approved_at timestamp with time zone,
    rejection_reason text,
    remarks text,
    created_at timestamp with time zone DEFAULT now(),
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.platform_admin_sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    platform_user_id uuid NOT NULL,
    token_jti text NOT NULL,
    ip_address text,
    user_agent text,
    device_name text,
    browser_name text,
    location text,
    mfa_verified boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    revoked_at timestamp with time zone,
    revoked_by uuid,
    revoke_reason text,
    last_seen_at timestamp with time zone DEFAULT now() NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_audit_logs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    actor_id uuid,
    actor_type text DEFAULT 'platform_user'::text NOT NULL,
    actor_email text,
    actor_name text,
    target_institute_id uuid,
    target_user_id uuid,
    action text NOT NULL,
    resource text NOT NULL,
    resource_id text,
    support_session_id uuid,
    reason text,
    correlation_id text,
    ip_address text,
    user_agent text,
    status text DEFAULT 'success'::text NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_audit_logs_actor_type_check CHECK ((actor_type = ANY (ARRAY['platform_user'::text, 'institute_user'::text, 'system'::text, 'webhook'::text]))),
    CONSTRAINT platform_audit_logs_status_check CHECK ((status = ANY (ARRAY['success'::text, 'failed'::text, 'denied'::text])))
);

CREATE TABLE public.platform_login_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    platform_user_id uuid,
    email text NOT NULL,
    status text NOT NULL,
    failure_reason text,
    ip_address text,
    user_agent text,
    location text,
    is_suspicious boolean DEFAULT false NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_login_history_status_check CHECK ((status = ANY (ARRAY['success'::text, 'failed'::text, 'mfa_failed'::text, 'locked'::text, 'suspicious'::text, 'logout'::text])))
);

CREATE TABLE public.platform_lookup_keys (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    key_code text NOT NULL,
    key_name text NOT NULL,
    description text,
    is_system boolean DEFAULT true NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    key_type text DEFAULT 'CUSTOM'::text NOT NULL,
    icon text DEFAULT 'folder_outlined'::text NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    created_by uuid,
    deleted_at timestamp with time zone,
    CONSTRAINT platform_lookup_keys_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'INACTIVE'::text])))
);

CREATE TABLE public.platform_lookup_values (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    lookup_key_id uuid NOT NULL,
    value_code text NOT NULL,
    value_name text NOT NULL,
    description text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    sort_order integer DEFAULT 10 NOT NULL,
    status text DEFAULT 'ACTIVE'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    created_by uuid,
    deleted_at timestamp with time zone,
    CONSTRAINT platform_lookup_values_status_check CHECK ((status = ANY (ARRAY['ACTIVE'::text, 'INACTIVE'::text])))
);

CREATE TABLE public.platform_permissions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    permission_key text NOT NULL,
    module_key text NOT NULL,
    module_name text NOT NULL,
    action text NOT NULL,
    label text NOT NULL,
    description text,
    is_sensitive boolean DEFAULT false NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    portal text DEFAULT 'ADMIN'::text NOT NULL,
    pillar text DEFAULT 'Platform Administration'::text NOT NULL,
    screen_key text,
    tab_key text,
    feature_key text,
    resource_type text DEFAULT 'FEATURE'::text NOT NULL,
    route_pattern text,
    parent_key text,
    available_scopes text[] DEFAULT ARRAY['PLATFORM'::text, 'OWN'::text] NOT NULL
);

CREATE TABLE public.platform_role_change_history (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    role_id uuid,
    role_code text,
    actor_id uuid,
    action text NOT NULL,
    previous_state jsonb DEFAULT '{}'::jsonb NOT NULL,
    new_state jsonb DEFAULT '{}'::jsonb NOT NULL,
    reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_role_permission_drafts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    role_id uuid NOT NULL,
    permission_key text NOT NULL,
    effect text NOT NULL,
    scope_level text DEFAULT 'PLATFORM'::text NOT NULL,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_role_permission_drafts_effect_check CHECK ((effect = ANY (ARRAY['allow'::text, 'deny'::text])))
);

CREATE TABLE public.platform_role_permissions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    role_id uuid NOT NULL,
    permission_id uuid,
    permission_key text NOT NULL,
    effect text DEFAULT 'allow'::text NOT NULL,
    granted_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    scope_level text DEFAULT 'PLATFORM'::text NOT NULL,
    CONSTRAINT platform_role_permissions_effect_check CHECK ((effect = ANY (ARRAY['allow'::text, 'deny'::text])))
);

CREATE TABLE public.platform_role_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    role_id uuid NOT NULL,
    version_num integer DEFAULT 1 NOT NULL,
    note text,
    snapshot jsonb DEFAULT '[]'::jsonb NOT NULL,
    published_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_roles (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    code text NOT NULL,
    name text NOT NULL,
    display_name text NOT NULL,
    description text,
    hierarchy_level integer DEFAULT 3 NOT NULL,
    is_system_owner boolean DEFAULT false NOT NULL,
    is_system_role boolean DEFAULT true NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    parent_role_id uuid,
    role_type text DEFAULT 'SYSTEM'::text NOT NULL,
    portal_access text DEFAULT 'ADMIN'::text NOT NULL,
    default_scope text DEFAULT 'PLATFORM'::text NOT NULL,
    inherit_permissions boolean DEFAULT true NOT NULL,
    perm_version integer DEFAULT 1 NOT NULL
);

CREATE TABLE public.platform_setting_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    setting_id uuid NOT NULL,
    setting_key text NOT NULL,
    version integer NOT NULL,
    value_json jsonb NOT NULL,
    change_note text,
    changed_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_settings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    setting_key text NOT NULL,
    category text DEFAULT 'general'::text NOT NULL,
    value_json jsonb DEFAULT '{}'::jsonb NOT NULL,
    secret_masked_fields text[] DEFAULT ARRAY[]::text[] NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    description text,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_user_documents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    platform_user_id uuid NOT NULL,
    document_type text DEFAULT 'Identity'::text NOT NULL,
    file_name text NOT NULL,
    file_url text NOT NULL,
    verification_status text DEFAULT 'Verified'::text NOT NULL,
    rejection_reason text,
    file_size bigint DEFAULT 0,
    mime_type text DEFAULT 'application/pdf'::text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_user_permission_overrides (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    permission_key text NOT NULL,
    effect text DEFAULT 'allow'::text NOT NULL,
    scope_level text DEFAULT 'PLATFORM'::text NOT NULL,
    expires_at timestamp with time zone,
    reason text,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT platform_user_permission_overrides_effect_check CHECK ((effect = ANY (ARRAY['allow'::text, 'deny'::text])))
);

CREATE TABLE public.platform_user_roles (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    platform_user_id uuid NOT NULL,
    role_id uuid NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    assigned_by uuid,
    assigned_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_user_institute_scopes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    platform_user_id uuid NOT NULL,
    institute_id uuid NOT NULL,
    granted_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.platform_users (
    id uuid NOT NULL,
    email text NOT NULL,
    full_name text NOT NULL,
    phone text,
    avatar_url text,
    department text DEFAULT 'Platform Operations'::text,
    designation text DEFAULT 'Platform Administrator'::text,
    status text DEFAULT 'active'::text NOT NULL,
    is_platform_owner boolean DEFAULT false NOT NULL,
    mfa_enabled boolean DEFAULT false NOT NULL,
    mfa_enforced boolean DEFAULT true NOT NULL,
    mfa_secret_enc text,
    mfa_backup_codes jsonb DEFAULT '[]'::jsonb NOT NULL,
    all_institutes_scope boolean DEFAULT true NOT NULL,
    failed_login_attempts integer DEFAULT 0 NOT NULL,
    locked_until timestamp with time zone,
    last_login_at timestamp with time zone,
    last_login_ip text,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    preferred_theme text DEFAULT 'Light'::text NOT NULL,
    preferred_primary_color text DEFAULT '#10B981'::text NOT NULL,
    bio text,
    timezone text DEFAULT 'Asia/Kolkata'::text NOT NULL,
    language text DEFAULT 'English (US)'::text NOT NULL,
    date_of_birth text DEFAULT '01/01/1990'::text,
    gender text DEFAULT 'Prefer not to say'::text,
    blood_group text DEFAULT 'O+'::text,
    nationality text DEFAULT 'Indian'::text,
    religion text DEFAULT ''::text,
    category text DEFAULT 'General'::text,
    address text DEFAULT ''::text,
    address_line1 text DEFAULT ''::text,
    address_line2 text DEFAULT ''::text,
    city text DEFAULT ''::text,
    state text DEFAULT ''::text,
    pincode text DEFAULT ''::text,
    country text DEFAULT 'India'::text,
    alternative_email text DEFAULT ''::text,
    alternative_phone text DEFAULT ''::text,
    emergency_contact_name text DEFAULT ''::text,
    emergency_contact_relation text DEFAULT ''::text,
    emergency_contact_phone text DEFAULT ''::text,
    email_notifications boolean DEFAULT true,
    sms_alerts boolean DEFAULT false,
    push_notifications boolean DEFAULT true,
    weekly_reports boolean DEFAULT true,
    system_alert_sounds boolean DEFAULT false NOT NULL,
    CONSTRAINT platform_users_status_check CHECK ((status = ANY (ARRAY['active'::text, 'inactive'::text, 'suspended'::text])))
);

CREATE TABLE public.rbac_permission_catalog (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    permission_key text NOT NULL,
    module_id text NOT NULL,
    module_name text NOT NULL,
    portal text DEFAULT 'ADMIN'::text NOT NULL,
    pillar text DEFAULT 'General'::text NOT NULL,
    screen_key text NOT NULL,
    tab_key text,
    feature_key text,
    resource_type text NOT NULL,
    action text NOT NULL,
    label text NOT NULL,
    description text,
    route_pattern text,
    parent_key text,
    display_order integer DEFAULT 0 NOT NULL,
    is_sensitive boolean DEFAULT false NOT NULL,
    available_scopes text[] DEFAULT ARRAY['ALL_INSTITUTES'::text, 'INSTITUTE'::text, 'CAMPUS'::text, 'DEPARTMENT'::text, 'CLASS_SECTION'::text, 'ASSIGNED'::text, 'SELF'::text] NOT NULL,
    endpoint_patterns jsonb DEFAULT '[]'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT rbac_permission_catalog_portal_check CHECK ((portal = ANY (ARRAY['ADMIN'::text, 'ACADEMIC'::text, 'DRIVER'::text, 'SHARED'::text]))),
    CONSTRAINT rbac_permission_catalog_resource_type_check CHECK ((resource_type = ANY (ARRAY['MODULE'::text, 'SCREEN'::text, 'TAB'::text, 'FEATURE'::text, 'CRUD'::text])))
);

CREATE TABLE public.rbac_role_permissions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    role_id uuid NOT NULL,
    permission_key text NOT NULL,
    effect text NOT NULL,
    scope_level text DEFAULT 'INSTITUTE'::text NOT NULL,
    is_draft boolean DEFAULT false NOT NULL,
    conditions jsonb DEFAULT '{}'::jsonb NOT NULL,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT rbac_role_permissions_effect_check CHECK ((effect = ANY (ARRAY['allow'::text, 'deny'::text]))),
    CONSTRAINT rbac_role_permissions_scope_level_check CHECK ((scope_level = ANY (ARRAY['ALL_INSTITUTES'::text, 'INSTITUTE'::text, 'CAMPUS'::text, 'DEPARTMENT'::text, 'CLASS_SECTION'::text, 'ASSIGNED'::text, 'SELF'::text])))
);

CREATE TABLE public.rbac_role_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    role_id uuid NOT NULL,
    institute_id uuid,
    version_num integer NOT NULL,
    snapshot jsonb NOT NULL,
    published_by uuid,
    note text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE public.rbac_user_overrides (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    institute_id uuid,
    permission_key text NOT NULL,
    effect text NOT NULL,
    scope_level text,
    expires_at timestamp with time zone,
    reason text,
    granted_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT rbac_user_overrides_effect_check CHECK ((effect = ANY (ARRAY['allow'::text, 'deny'::text]))),
    CONSTRAINT rbac_user_overrides_scope_level_check CHECK (((scope_level IS NULL) OR (scope_level = ANY (ARRAY['ALL_INSTITUTES'::text, 'INSTITUTE'::text, 'CAMPUS'::text, 'DEPARTMENT'::text, 'CLASS_SECTION'::text, 'ASSIGNED'::text, 'SELF'::text]))))
);

CREATE TABLE public.rooms (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    building_id uuid NOT NULL,
    floor_id uuid NOT NULL,
    name character varying(150) NOT NULL,
    room_number character varying(50) NOT NULL,
    room_code character varying(50) NOT NULL,
    room_type character varying(50) DEFAULT 'Classroom'::character varying NOT NULL,
    description text,
    purpose text,
    area numeric(10,2) DEFAULT 0,
    area_unit character varying(20) DEFAULT 'sq ft'::character varying NOT NULL,
    length numeric(10,2) DEFAULT 0,
    width numeric(10,2) DEFAULT 0,
    height numeric(10,2) DEFAULT 0,
    max_capacity integer DEFAULT 40 NOT NULL,
    recommended_capacity integer DEFAULT 35,
    current_occupancy integer DEFAULT 0 NOT NULL,
    bed_count integer DEFAULT 0,
    seating_capacity integer DEFAULT 40,
    workstation_count integer DEFAULT 0,
    num_doors integer DEFAULT 1,
    num_windows integer DEFAULT 2,
    operational_status character varying(30) DEFAULT 'Available'::character varying NOT NULL,
    assignment_status character varying(30) DEFAULT 'Unassigned'::character varying NOT NULL,
    is_differently_abled_accessible boolean DEFAULT true NOT NULL,
    lift_proximity character varying(50) DEFAULT 'Nearby'::character varying,
    emergency_exit_proximity character varying(50) DEFAULT 'Direct Access'::character varying,
    location_notes text,
    image_url text,
    floor_plan_ref text,
    responsible_department character varying(100),
    responsible_person_name character varying(150),
    responsible_person_user_id uuid,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    deleted_at timestamp with time zone,
    deleted_by uuid,
    is_bookable boolean DEFAULT true NOT NULL,
    booking_buffer_minutes integer DEFAULT 15 NOT NULL,
    min_booking_duration_minutes integer DEFAULT 30 NOT NULL,
    max_booking_duration_minutes integer DEFAULT 480 NOT NULL,
    CONSTRAINT chk_room_bed_non_negative CHECK ((bed_count >= 0)),
    CONSTRAINT chk_room_capacity_non_negative CHECK ((max_capacity >= 0)),
    CONSTRAINT chk_room_seating_non_negative CHECK ((seating_capacity >= 0)),
    CONSTRAINT chk_room_workstation_non_negative CHECK ((workstation_count >= 0))
);

CREATE TABLE public.institute_admin_invitations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    email text NOT NULL,
    full_name text NOT NULL,
    phone text,
    role_name text DEFAULT 'admin'::text NOT NULL,
    invitation_token_hash text NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    accepted_at timestamp with time zone,
    activated_user_id uuid,
    invited_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT institute_admin_invitations_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'accepted'::text, 'expired'::text, 'revoked'::text])))
);

CREATE TABLE public.institute_agreements (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    code text NOT NULL,
    agreement_type text NOT NULL,
    title text NOT NULL,
    summary text,
    is_mandatory boolean DEFAULT true NOT NULL,
    requires_reacceptance_on_major boolean DEFAULT true NOT NULL,
    status text DEFAULT 'active'::text NOT NULL,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT institute_agreements_agreement_type_check CHECK ((agreement_type = ANY (ARRAY['msa_saas'::text, 'privacy_policy'::text, 'dpa'::text, 'children_data_notice'::text, 'acceptable_use'::text, 'sla_addendum'::text]))),
    CONSTRAINT institute_agreements_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'active'::text, 'archived'::text])))
);

CREATE TABLE public.institute_domains (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid NOT NULL,
    domain text NOT NULL,
    portal_type text DEFAULT 'admin'::text NOT NULL,
    is_primary boolean DEFAULT true NOT NULL,
    enforce_https boolean DEFAULT true NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    verification_token text DEFAULT encode(extensions.gen_random_bytes(12), 'hex'::text) NOT NULL,
    dns_status text DEFAULT 'pending'::text NOT NULL,
    tls_status text DEFAULT 'pending'::text NOT NULL,
    last_checked_at timestamp with time zone,
    last_resolved_ips jsonb DEFAULT '[]'::jsonb NOT NULL,
    last_resolved_cname text,
    last_error text,
    verified_at timestamp with time zone,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT institute_domains_dns_status_check CHECK ((dns_status = ANY (ARRAY['pending'::text, 'verified'::text, 'error'::text]))),
    CONSTRAINT institute_domains_portal_type_check CHECK ((portal_type = ANY (ARRAY['admin'::text, 'academic'::text]))),
    CONSTRAINT institute_domains_tls_status_check CHECK ((tls_status = ANY (ARRAY['pending'::text, 'active'::text, 'error'::text])))
);

CREATE TABLE public.institutes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    address text,
    phone text,
    logo_url text,
    created_at timestamp with time zone DEFAULT now(),
    subscription_status text DEFAULT 'active'::text,
    subscription_tier text DEFAULT 'premium'::text,
    subscription_start_date timestamp with time zone DEFAULT now(),
    subscription_end_date timestamp with time zone DEFAULT (now() + '1 year'::interval),
    pricing_model text DEFAULT 'per_student'::text,
    pricing_rate numeric DEFAULT 10.00,
    max_students integer DEFAULT 1000,
    owner_email text,
    owner_name text,
    send_renewal_reminders boolean DEFAULT true,
    module_toggles jsonb,
    board text,
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now(),
    institute_code text,
    institute_email text,
    custom_domain text,
    branding jsonb DEFAULT '{}'::jsonb NOT NULL,
    academic_config jsonb DEFAULT '{}'::jsonb NOT NULL,
    suspended_at timestamp with time zone,
    suspended_reason text,
    suspended_by uuid,
    activated_at timestamp with time zone,
    deleted_at timestamp with time zone,
    retention_hold_until timestamp with time zone
);

CREATE TABLE public.system_configurations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    system_name text DEFAULT 'Institute ERP'::text NOT NULL,
    system_title text DEFAULT 'Next Generation Institute Management'::text NOT NULL,
    system_logo text,
    favicon text,
    default_language text DEFAULT 'English'::text NOT NULL,
    default_timezone text DEFAULT '(UTC+05:30) Asia/Kolkata'::text NOT NULL,
    date_format text DEFAULT 'May 24, 2025 (MMM DD, YYYY)'::text NOT NULL,
    time_format text DEFAULT '12 Hour (hh:mm AM/PM)'::text NOT NULL,
    allow_new_registrations boolean DEFAULT true NOT NULL,
    maintenance_mode boolean DEFAULT false NOT NULL,
    multi_institution_support boolean DEFAULT true NOT NULL,
    data_anonymization boolean DEFAULT false NOT NULL,
    enable_two_factor boolean DEFAULT true NOT NULL,
    email_notifications boolean DEFAULT true NOT NULL,
    sms_notifications boolean DEFAULT true NOT NULL,
    auto_logout_minutes integer DEFAULT 30 NOT NULL,
    session_timeout_minutes integer DEFAULT 120 NOT NULL,
    login_page_message text DEFAULT 'Welcome to Institute ERP. Please login with your credentials.'::text NOT NULL,
    security_settings jsonb DEFAULT '{}'::jsonb NOT NULL,
    email_sms_settings jsonb DEFAULT '{}'::jsonb NOT NULL,
    modules_settings jsonb DEFAULT '{}'::jsonb NOT NULL,
    appearance_settings jsonb DEFAULT '{}'::jsonb NOT NULL,
    payments_settings jsonb DEFAULT '{}'::jsonb NOT NULL,
    integrations_settings jsonb DEFAULT '{}'::jsonb NOT NULL,
    backup_restore_settings jsonb DEFAULT '{}'::jsonb NOT NULL,
    advanced_settings jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    updated_at timestamp with time zone DEFAULT timezone('utc'::text, now()) NOT NULL,
    contact_email text DEFAULT 'support@instituteerp.com'::text NOT NULL,
    contact_phone text DEFAULT '+91 98765 43210'::text NOT NULL,
    contact_address text DEFAULT 'Institute ERP Solutions Pvt. Ltd., Plot No. 123, Tech Park, Sector 62, Noida, Uttar Pradesh - 201309, India'::text NOT NULL,
    live_chat_info text DEFAULT 'Available in the application'::text NOT NULL,
    created_by uuid,
    updated_by uuid
);

CREATE TABLE public.user_active_sessions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    token text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    device_name character varying(100) DEFAULT 'Unknown Device'::character varying,
    browser_name character varying(100) DEFAULT 'Unknown Browser'::character varying,
    ip_address character varying(45) DEFAULT '127.0.0.1'::character varying,
    location character varying(150) DEFAULT 'Unknown Location'::character varying,
    last_active timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now()
);

CREATE TABLE public.user_settings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    institute_id uuid,
    user_id uuid,
    push_notifications boolean DEFAULT true,
    sms_alerts boolean DEFAULT true,
    email_reports boolean DEFAULT false,
    ai_personalization boolean DEFAULT true,
    biometric_login boolean DEFAULT true,
    dark_mode boolean DEFAULT false,
    language text DEFAULT 'en'::text,
    updated_at timestamp with time zone DEFAULT now(),
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now()
);

