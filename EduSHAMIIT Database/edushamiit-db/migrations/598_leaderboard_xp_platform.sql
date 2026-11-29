-- ============================================================================
-- Migration 598: Enterprise Leaderboard, XP, Competitions, Goals & OKRs,
-- Achievements, Rewards, Analytics & Governance Platform
-- Reuses: schools, campuses, profiles, academic_classes, academic_sections,
--       lookup_keys, lookup_values, app_roles, modules, notifications, documents
-- ============================================================================

-- 1. Extend existing achievements & student_achievements non-destructively
ALTER TABLE public.achievements
    ADD COLUMN IF NOT EXISTS category_code TEXT DEFAULT 'ACADEMIC',
    ADD COLUMN IF NOT EXISTS recipient_type TEXT DEFAULT 'STUDENT',
    ADD COLUMN IF NOT EXISTS eligibility_rules JSONB DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS is_automatic BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS requires_evidence BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS requires_approval BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS max_recipients INT NULL,
    ADD COLUMN IF NOT EXISTS valid_from DATE NULL,
    ADD COLUMN IF NOT EXISTS valid_until DATE NULL,
    ADD COLUMN IF NOT EXISTS visibility TEXT DEFAULT 'PUBLIC',
    ADD COLUMN IF NOT EXISTS is_featured BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS is_active BOOLEAN DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS notification_template TEXT NULL;

ALTER TABLE public.student_achievements
    ADD COLUMN IF NOT EXISTS recipient_type TEXT DEFAULT 'STUDENT',
    ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'UNLOCKED',
    ADD COLUMN IF NOT EXISTS nominated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS revoked_at TIMESTAMPTZ NULL,
    ADD COLUMN IF NOT EXISTS revoked_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS revoke_reason TEXT NULL,
    ADD COLUMN IF NOT EXISTS evidence_url TEXT NULL,
    ADD COLUMN IF NOT EXISTS certificate_id UUID NULL;

-- 2. Extend existing xp_transactions non-destructively
ALTER TABLE public.xp_transactions
    ADD COLUMN IF NOT EXISTS recipient_type TEXT DEFAULT 'STUDENT',
    ADD COLUMN IF NOT EXISTS campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS category_code TEXT DEFAULT 'ACADEMIC',
    ADD COLUMN IF NOT EXISTS rule_id UUID NULL,
    ADD COLUMN IF NOT EXISTS awarded_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS approval_status TEXT NOT NULL DEFAULT 'APPROVED',
    ADD COLUMN IF NOT EXISTS approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ NULL,
    ADD COLUMN IF NOT EXISTS academic_year VARCHAR(50) DEFAULT '2026-27',
    ADD COLUMN IF NOT EXISTS term_code VARCHAR(50) DEFAULT 'CURRENT_TERM',
    ADD COLUMN IF NOT EXISTS idempotency_key TEXT NULL,
    ADD COLUMN IF NOT EXISTS reversal_of_id UUID REFERENCES public.xp_transactions(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS is_reversed BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS metadata JSONB DEFAULT '{}'::jsonb;

CREATE UNIQUE INDEX IF NOT EXISTS uq_xp_transactions_idempotency
    ON public.xp_transactions (school_id, idempotency_key)
    WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_xp_transactions_recipient_status
    ON public.xp_transactions (school_id, student_id, recipient_type, approval_status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_xp_transactions_category
    ON public.xp_transactions (school_id, category_code, academic_year, term_code);

-- 3. XP Rules (Configurable per school & recipient type)
CREATE TABLE IF NOT EXISTS public.xp_rules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    rule_code VARCHAR(100) NOT NULL,
    activity_name VARCHAR(200) NOT NULL,
    description TEXT,
    activity_category_code VARCHAR(100) NOT NULL DEFAULT 'ACADEMIC',
    recipient_type_code VARCHAR(50) NOT NULL DEFAULT 'STUDENT',
    xp_amount INT NOT NULL DEFAULT 10,
    calculation_mode VARCHAR(30) NOT NULL DEFAULT 'FIXED', -- FIXED, PERCENTAGE, CONDITIONAL, MILESTONE, STREAK
    conditions JSONB NOT NULL DEFAULT '{}'::jsonb,
    max_per_day INT NULL,
    max_per_week INT NULL,
    max_per_month INT NULL,
    frequency_code VARCHAR(50) DEFAULT 'PER_EVENT',
    requires_approval BOOLEAN NOT NULL DEFAULT FALSE,
    effective_from DATE NULL,
    effective_until DATE NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INT NOT NULL DEFAULT 0,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (school_id, rule_code)
);

-- 4. XP Levels (Configurable progression per recipient type)
CREATE TABLE IF NOT EXISTS public.xp_levels (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    recipient_type_code VARCHAR(50) NOT NULL DEFAULT 'STUDENT',
    level_number INT NOT NULL,
    level_name VARCHAR(100) NOT NULL,
    min_xp INT NOT NULL,
    max_xp INT NULL,
    badge_icon VARCHAR(50) DEFAULT '⭐',
    badge_color VARCHAR(30) DEFAULT '#6366F1',
    description TEXT,
    benefits JSONB NOT NULL DEFAULT '[]'::jsonb,
    progression_conditions JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (school_id, recipient_type_code, level_number)
);

-- 5. Recipient XP Wallets & Institution XP Wallets
CREATE TABLE IF NOT EXISTS public.recipient_xp_wallets (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    recipient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    recipient_type_code VARCHAR(50) NOT NULL DEFAULT 'STUDENT',
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    available_xp INT NOT NULL DEFAULT 0 CHECK (available_xp >= 0),
    lifetime_xp INT NOT NULL DEFAULT 0 CHECK (lifetime_xp >= 0),
    spent_xp INT NOT NULL DEFAULT 0 CHECK (spent_xp >= 0),
    pending_xp INT NOT NULL DEFAULT 0 CHECK (pending_xp >= 0),
    reserved_xp INT NOT NULL DEFAULT 0 CHECK (reserved_xp >= 0),
    current_level_number INT NOT NULL DEFAULT 1,
    current_level_name VARCHAR(100) DEFAULT 'Bronze',
    last_level_notified INT NOT NULL DEFAULT 1,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (school_id, recipient_id)
);

CREATE INDEX IF NOT EXISTS idx_recipient_xp_wallets_school_type
    ON public.recipient_xp_wallets (school_id, recipient_type_code, lifetime_xp DESC);

CREATE TABLE IF NOT EXISTS public.institution_xp_wallets (
    school_id UUID PRIMARY KEY REFERENCES public.schools(id) ON DELETE CASCADE,
    available_xp INT NOT NULL DEFAULT 0 CHECK (available_xp >= 0),
    lifetime_xp INT NOT NULL DEFAULT 0 CHECK (lifetime_xp >= 0),
    spent_xp INT NOT NULL DEFAULT 0 CHECK (spent_xp >= 0),
    reserved_xp INT NOT NULL DEFAULT 0 CHECK (reserved_xp >= 0),
    normalized_score NUMERIC(10,2) NOT NULL DEFAULT 0.0,
    participation_rate NUMERIC(5,2) NOT NULL DEFAULT 0.0,
    engagement_score NUMERIC(5,2) NOT NULL DEFAULT 0.0,
    current_level_number INT NOT NULL DEFAULT 1,
    current_level_name VARCHAR(100) DEFAULT 'Silver Institution',
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 6. Module Settings
CREATE TABLE IF NOT EXISTS public.xp_module_settings (
    school_id UUID PRIMARY KEY REFERENCES public.schools(id) ON DELETE CASCADE,
    xp_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    leaderboard_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    competitions_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    okrs_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    achievements_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    rewards_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    public_student_ranking BOOLEAN NOT NULL DEFAULT TRUE,
    show_full_names_public BOOLEAN NOT NULL DEFAULT TRUE,
    allow_appeals BOOLEAN NOT NULL DEFAULT TRUE,
    default_ranking_period VARCHAR(50) DEFAULT 'CURRENT_TERM',
    default_visibility VARCHAR(50) DEFAULT 'INSTITUTION',
    tie_handling VARCHAR(50) DEFAULT 'COMPETITION_RANK',
    min_participation_xp INT NOT NULL DEFAULT 0,
    normalize_institution_scores BOOLEAN NOT NULL DEFAULT TRUE,
    academic_year VARCHAR(50) DEFAULT '2026-27',
    current_term VARCHAR(50) DEFAULT 'CURRENT_TERM',
    approval_config JSONB NOT NULL DEFAULT '{"manual_xp": true, "xp_reversal": true, "competition_results": true, "achievement_nomination": true, "reward_redemption": true, "goal_completion": true}'::jsonb,
    notification_config JSONB NOT NULL DEFAULT '{"xp_awarded": true, "level_up": true, "competition": true, "goal_milestone": true, "achievement": true, "reward": true}'::jsonb,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 7. Competitions & Participation
CREATE TABLE IF NOT EXISTS public.xp_competitions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    title VARCHAR(250) NOT NULL,
    description TEXT,
    image_url TEXT,
    icon VARCHAR(30) DEFAULT '🚀',
    category_code VARCHAR(100) NOT NULL DEFAULT 'ACADEMIC',
    competition_type_code VARCHAR(50) NOT NULL DEFAULT 'INDIVIDUAL',
    recipient_type_code VARCHAR(50) NOT NULL DEFAULT 'STUDENT',
    visibility VARCHAR(50) NOT NULL DEFAULT 'PUBLIC',
    rules_text TEXT,
    eligibility_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    audience_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    start_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    end_at TIMESTAMPTZ NOT NULL DEFAULT (NOW() + INTERVAL '30 days'),
    registration_deadline TIMESTAMPTZ NULL,
    submission_deadline TIMESTAMPTZ NULL,
    timezone VARCHAR(60) DEFAULT 'Asia/Kolkata',
    scoring_config JSONB NOT NULL DEFAULT '{"participation_xp": 50, "milestone_xp": 100, "completion_xp": 200, "first_place_xp": 500, "second_place_xp": 300, "third_place_xp": 150, "max_xp": 1000, "requires_approval": false}'::jsonb,
    max_xp INT NOT NULL DEFAULT 1000,
    participation_mode VARCHAR(50) NOT NULL DEFAULT 'INDIVIDUAL',
    evidence_config JSONB NOT NULL DEFAULT '{"type": "NONE", "approver_role": "teacher"}'::jsonb,
    reward_config JSONB NOT NULL DEFAULT '{"xp": true, "badge": true, "certificate": true}'::jsonb,
    status VARCHAR(40) NOT NULL DEFAULT 'ACTIVE',
    is_featured BOOLEAN NOT NULL DEFAULT FALSE,
    academic_year VARCHAR(50) DEFAULT '2026-27',
    term_code VARCHAR(50) DEFAULT 'CURRENT_TERM',
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    deleted_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_xp_competitions_school_status
    ON public.xp_competitions (school_id, recipient_type_code, status) WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS public.xp_competition_teams (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    competition_id UUID NOT NULL REFERENCES public.xp_competitions(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    name VARCHAR(150) NOT NULL,
    owner_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.xp_competition_team_members (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    team_id UUID NOT NULL REFERENCES public.xp_competition_teams(id) ON DELETE CASCADE,
    participant_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    role_in_team VARCHAR(50) DEFAULT 'MEMBER',
    joined_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (team_id, participant_id)
);

CREATE TABLE IF NOT EXISTS public.xp_competition_participants (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    competition_id UUID NOT NULL REFERENCES public.xp_competitions(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    participant_id UUID NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    institution_id UUID NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    participant_type_code VARCHAR(50) NOT NULL DEFAULT 'STUDENT',
    team_id UUID REFERENCES public.xp_competition_teams(id) ON DELETE SET NULL,
    status VARCHAR(40) NOT NULL DEFAULT 'JOINED', -- JOINED, SUBMITTED, APPROVED, REJECTED, COMPLETED, LEFT
    progress_pct NUMERIC(5,2) NOT NULL DEFAULT 0.0,
    score NUMERIC(10,2) NOT NULL DEFAULT 0.0,
    baseline_score NUMERIC(10,2) NOT NULL DEFAULT 0.0,
    rank INT NULL,
    xp_awarded INT NOT NULL DEFAULT 0,
    results_finalized BOOLEAN NOT NULL DEFAULT FALSE,
    joined_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_xp_comp_participant_profile
    ON public.xp_competition_participants (competition_id, participant_id)
    WHERE participant_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_xp_comp_participant_inst
    ON public.xp_competition_participants (competition_id, institution_id)
    WHERE institution_id IS NOT NULL AND participant_id IS NULL;

CREATE TABLE IF NOT EXISTS public.xp_competition_submissions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    competition_id UUID NOT NULL REFERENCES public.xp_competitions(id) ON DELETE CASCADE,
    participant_record_id UUID NOT NULL REFERENCES public.xp_competition_participants(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    submitted_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    title VARCHAR(250) NOT NULL,
    notes TEXT,
    evidence_url TEXT,
    evidence_document_id UUID REFERENCES public.documents(id) ON DELETE SET NULL,
    erp_reference_type TEXT,
    erp_reference_id UUID,
    status VARCHAR(40) NOT NULL DEFAULT 'PENDING', -- PENDING, APPROVED, REJECTED, APPEALED
    reviewer_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    reviewer_comments TEXT,
    score_awarded NUMERIC(10,2) NULL,
    reviewed_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 8. Goals & OKRs
CREATE TABLE IF NOT EXISTS public.xp_goals (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    title VARCHAR(250) NOT NULL,
    description TEXT,
    icon VARCHAR(30) DEFAULT '🎯',
    category_code VARCHAR(100) NOT NULL DEFAULT 'ACADEMIC_EXCELLENCE',
    recipient_type_code VARCHAR(50) NOT NULL DEFAULT 'STUDENT',
    academic_year VARCHAR(50) DEFAULT '2026-27',
    term_code VARCHAR(50) DEFAULT 'CURRENT_TERM',
    owner_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    reviewer_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    start_date DATE NOT NULL DEFAULT CURRENT_DATE,
    end_date DATE NOT NULL DEFAULT (CURRENT_DATE + INTERVAL '90 days'),
    priority_code VARCHAR(50) DEFAULT 'HIGH',
    baseline_value NUMERIC(10,2) NOT NULL DEFAULT 0.0,
    target_value NUMERIC(10,2) NOT NULL DEFAULT 100.0,
    current_value NUMERIC(10,2) NOT NULL DEFAULT 0.0,
    measurement_unit VARCHAR(50) DEFAULT '%',
    progress_pct NUMERIC(5,2) NOT NULL DEFAULT 0.0,
    update_frequency VARCHAR(50) DEFAULT 'WEEKLY',
    xp_reward INT NOT NULL DEFAULT 250,
    bonus_conditions JSONB NOT NULL DEFAULT '{}'::jsonb,
    evidence_required BOOLEAN NOT NULL DEFAULT FALSE,
    approval_required BOOLEAN NOT NULL DEFAULT FALSE,
    visibility VARCHAR(50) DEFAULT 'PUBLIC',
    status_code VARCHAR(50) NOT NULL DEFAULT 'ON_TRACK',
    is_featured BOOLEAN NOT NULL DEFAULT FALSE,
    target_scope_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    deleted_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.xp_goal_key_results (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    goal_id UUID NOT NULL REFERENCES public.xp_goals(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    title VARCHAR(250) NOT NULL,
    metric_source VARCHAR(50) NOT NULL DEFAULT 'MANUAL', -- MANUAL, ERP_ATTENDANCE, ERP_EXAMS, ERP_ASSIGNMENTS, ERP_TRAINING
    erp_filter JSONB NOT NULL DEFAULT '{}'::jsonb,
    baseline_value NUMERIC(10,2) NOT NULL DEFAULT 0.0,
    target_value NUMERIC(10,2) NOT NULL DEFAULT 100.0,
    current_value NUMERIC(10,2) NOT NULL DEFAULT 0.0,
    unit VARCHAR(50) DEFAULT '%',
    weight NUMERIC(6,2) NOT NULL DEFAULT 1.0,
    progress_pct NUMERIC(5,2) NOT NULL DEFAULT 0.0,
    status_code VARCHAR(50) DEFAULT 'IN_PROGRESS',
    sort_order INT NOT NULL DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.xp_goal_assignments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    goal_id UUID NOT NULL REFERENCES public.xp_goals(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    assignee_id UUID NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    institution_id UUID NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    assignee_type_code VARCHAR(50) NOT NULL DEFAULT 'STUDENT',
    current_progress_pct NUMERIC(5,2) NOT NULL DEFAULT 0.0,
    status_code VARCHAR(50) NOT NULL DEFAULT 'IN_PROGRESS',
    xp_awarded INT NOT NULL DEFAULT 0,
    assigned_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_xp_goal_assign_profile
    ON public.xp_goal_assignments (goal_id, assignee_id)
    WHERE assignee_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.xp_goal_milestones (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    goal_id UUID NOT NULL REFERENCES public.xp_goals(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    title VARCHAR(200) NOT NULL,
    target_pct NUMERIC(5,2) NOT NULL DEFAULT 50.0,
    xp_reward INT NOT NULL DEFAULT 50,
    due_date DATE NULL,
    status VARCHAR(40) NOT NULL DEFAULT 'PENDING', -- PENDING, SUBMITTED, APPROVED, REJECTED
    approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    approved_at TIMESTAMPTZ NULL,
    xp_awarded BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.xp_goal_progress_updates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    goal_id UUID NOT NULL REFERENCES public.xp_goals(id) ON DELETE CASCADE,
    key_result_id UUID REFERENCES public.xp_goal_key_results(id) ON DELETE SET NULL,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    previous_value NUMERIC(10,2) DEFAULT 0.0,
    new_value NUMERIC(10,2) NOT NULL,
    notes TEXT,
    evidence_url TEXT,
    evidence_document_id UUID REFERENCES public.documents(id) ON DELETE SET NULL,
    approval_status VARCHAR(40) NOT NULL DEFAULT 'APPROVED', -- APPROVED, PENDING, REJECTED
    reviewed_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    reviewed_at TIMESTAMPTZ NULL,
    reviewer_feedback TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.xp_goal_comments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    goal_id UUID NOT NULL REFERENCES public.xp_goals(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    author_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    comment_text TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 9. Rewards Catalogue & Redemptions
CREATE TABLE IF NOT EXISTS public.xp_rewards (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    title VARCHAR(200) NOT NULL,
    description TEXT,
    category_code VARCHAR(100) NOT NULL DEFAULT 'ACADEMIC_REWARDS',
    reward_type_code VARCHAR(60) NOT NULL DEFAULT 'CERTIFICATE',
    recipient_type_code VARCHAR(50) NOT NULL DEFAULT 'STUDENT',
    eligible_roles TEXT[] DEFAULT '{}'::text[],
    eligible_classes TEXT[] DEFAULT '{}'::text[],
    eligible_departments TEXT[] DEFAULT '{}'::text[],
    image_url TEXT,
    icon VARCHAR(30) DEFAULT '🎁',
    xp_cost INT NOT NULL CHECK (xp_cost >= 0),
    stock_quantity INT NULL, -- NULL means unlimited digital reward
    reserved_stock INT NOT NULL DEFAULT 0 CHECK (reserved_stock >= 0),
    is_physical BOOLEAN NOT NULL DEFAULT FALSE,
    valid_from DATE NULL,
    valid_until DATE NULL,
    redemption_limit_per_user INT NOT NULL DEFAULT 0, -- 0 = unlimited
    requires_approval BOOLEAN NOT NULL DEFAULT TRUE,
    delivery_method VARCHAR(100) DEFAULT 'DIGITAL_WALLET',
    availability_status VARCHAR(40) NOT NULL DEFAULT 'ACTIVE', -- ACTIVE, INACTIVE, OUT_OF_STOCK, ARCHIVED
    terms_conditions TEXT,
    is_featured BOOLEAN NOT NULL DEFAULT FALSE,
    rating_avg NUMERIC(3,2) DEFAULT 4.8,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    deleted_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.xp_reward_redemptions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    reward_id UUID NOT NULL REFERENCES public.xp_rewards(id) ON DELETE CASCADE,
    recipient_id UUID NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    institution_id UUID NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    recipient_type_code VARCHAR(50) NOT NULL DEFAULT 'STUDENT',
    quantity INT NOT NULL DEFAULT 1 CHECK (quantity > 0),
    xp_cost_total INT NOT NULL CHECK (xp_cost_total >= 0),
    status_code VARCHAR(40) NOT NULL DEFAULT 'PENDING_APPROVAL', -- PENDING_APPROVAL, APPROVED, DELIVERED, REJECTED, CANCELLED, EXPIRED
    approval_notes TEXT,
    approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    approved_at TIMESTAMPTZ NULL,
    delivered_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    delivered_at TIMESTAMPTZ NULL,
    delivery_reference TEXT,
    rating INT NULL CHECK (rating BETWEEN 1 AND 5),
    feedback TEXT,
    expires_at TIMESTAMPTZ NULL,
    idempotency_key TEXT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_xp_redemptions_idempotency
    ON public.xp_reward_redemptions (school_id, idempotency_key)
    WHERE idempotency_key IS NOT NULL;

-- 10. Unified Approvals, Leaderboard Snapshots & Appeals
CREATE TABLE IF NOT EXISTS public.xp_approval_records (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    entity_type VARCHAR(60) NOT NULL, -- XP_TRANSACTION, COMPETITION_SUBMISSION, GOAL_MILESTONE, GOAL_PROGRESS, ACHIEVEMENT_NOMINATION, REWARD_REDEMPTION, APPEAL
    entity_id UUID NOT NULL,
    reviewer_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    decision VARCHAR(30) NOT NULL, -- APPROVED, REJECTED, RETURNED
    comments TEXT,
    previous_status TEXT,
    new_status TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_xp_approvals_entity
    ON public.xp_approval_records (school_id, entity_type, entity_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.xp_leaderboard_snapshots (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    recipient_type_code VARCHAR(50) NOT NULL,
    period_code VARCHAR(50) NOT NULL,
    snapshot_date DATE NOT NULL DEFAULT CURRENT_DATE,
    recipient_id UUID NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    institution_id UUID NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    rank INT NOT NULL,
    total_xp INT NOT NULL DEFAULT 0,
    normalized_score NUMERIC(10,2) NOT NULL DEFAULT 0.0,
    captured_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_xp_snapshots_lookup
    ON public.xp_leaderboard_snapshots (school_id, recipient_type_code, period_code, snapshot_date DESC);

CREATE TABLE IF NOT EXISTS public.xp_appeals (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    appellant_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    entity_type VARCHAR(60) NOT NULL,
    entity_id UUID NOT NULL,
    reason TEXT NOT NULL,
    evidence_url TEXT,
    status VARCHAR(40) NOT NULL DEFAULT 'OPEN', -- OPEN, UNDER_REVIEW, APPROVED, REJECTED
    resolution_notes TEXT,
    resolved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    resolved_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 11. Register module in public.modules and permissions in public.app_roles
INSERT INTO public.modules (id, name, description, icon, screens, endpoints, is_enabled)
VALUES (
    'leaderboard_xp',
    'Leaderboard & XP',
    'Enterprise Performance, XP Engine, Competitions, Goals & OKRs, Achievements, Rewards & Analytics.',
    'emoji_events',
    '["/admin/leaderboard-xp", "/leaderboard-xp", "/student/achievements", "/student/leaderboard", "/teacher/achievements"]'::jsonb,
    '["/api/v1/xp", "/api/xp", "/api/v1/competitions", "/api/v1/goals", "/api/v1/achievements", "/api/v1/rewards"]'::jsonb,
    true
)
ON CONFLICT (id) DO UPDATE SET
    name = EXCLUDED.name,
    description = EXCLUDED.description,
    screens = EXCLUDED.screens,
    endpoints = EXCLUDED.endpoints;

UPDATE public.schools
SET module_toggles = COALESCE(module_toggles, '{}'::jsonb) || '{"leaderboard_xp": true}'::jsonb
WHERE module_toggles IS NULL OR NOT (module_toggles ? 'leaderboard_xp');

-- Grant appropriate XP permissions to existing app_roles
UPDATE public.app_roles
SET permissions = ARRAY(
    SELECT DISTINCT unnest(
        permissions || ARRAY[
            'xp.view', 'xp.award', 'xp.reverse', 'xp.approve',
            'xp.competitions.manage', 'xp.goals.manage',
            'xp.achievements.manage', 'xp.rewards.manage',
            'xp.rewards.redeem', 'xp.analytics.export', 'xp.settings.manage'
        ]
    )
)
WHERE name IN ('super_admin', 'admin', 'director', 'principal', 'campus_administrator');

UPDATE public.app_roles
SET permissions = ARRAY(
    SELECT DISTINCT unnest(
        permissions || ARRAY[
            'xp.view', 'xp.award', 'xp.approve',
            'xp.competitions.manage', 'xp.goals.manage',
            'xp.achievements.manage', 'xp.rewards.redeem'
        ]
    )
)
WHERE name IN ('teacher', 'department_head', 'hr', 'exam_ctrl', 'sports');

UPDATE public.app_roles
SET permissions = ARRAY(
    SELECT DISTINCT unnest(
        permissions || ARRAY['xp.view', 'xp.rewards.redeem']
    )
)
WHERE name IN ('student', 'parent', 'staff', 'support', 'library', 'hostel', 'transport', 'finance', 'security', 'facility_manager', 'maintenance_staff', 'it_iot_admin', 'device_administrator', 'driver');

-- 12. Seed Central Lookup Keys & Values for ALL schools (NO duplicate lookup tables!)
DO $$
DECLARE
    v_school RECORD;
    v_key_id UUID;
    v_key_def RECORD;
    v_val RECORD;
BEGIN
    FOR v_school IN SELECT id FROM public.schools LOOP
        -- Ensure module settings exist for every school
        INSERT INTO public.xp_module_settings (school_id) VALUES (v_school.id) ON CONFLICT (school_id) DO NOTHING;
        INSERT INTO public.institution_xp_wallets (school_id) VALUES (v_school.id) ON CONFLICT (school_id) DO NOTHING;

        -- Lookup Keys definitions
        FOR v_key_def IN SELECT * FROM (VALUES
            ('XP_ACTIVITY_CATEGORY', 'XP Activity Category', 'Categories of XP-earning activities across students, teachers, staff, and institutions', 'star_outline'),
            ('RECIPIENT_TYPE', 'XP Recipient Type', 'Target recipient groups for Performance & XP Platform', 'groups'),
            ('COMPETITION_CATEGORY', 'Competition Category', 'Categories for student, staff, and institutional competitions', 'emoji_events'),
            ('COMPETITION_TYPE', 'Competition Type', 'Participation scope for competitions', 'category'),
            ('COMPETITION_STATUS', 'Competition Status', 'Lifecycle states for competitions', 'flag'),
            ('GOAL_CATEGORY', 'Goal & OKR Category', 'Categories for objectives and key results', 'track_changes'),
            ('GOAL_STATUS', 'Goal & OKR Status', 'Tracking statuses for objectives and key results', 'check_circle_outline'),
            ('ACHIEVEMENT_CATEGORY', 'Achievement Category', 'Badge and achievement classifications', 'military_tech'),
            ('ACHIEVEMENT_RARITY', 'Achievement Rarity', 'Rarity tiers for achievement badges', 'auto_awesome'),
            ('REWARD_CATEGORY', 'Reward Category', 'Reward catalogue categories across all recipient groups', 'card_giftcard'),
            ('REWARD_TYPE', 'Reward Type', 'Physical and digital reward types', 'redeem'),
            ('REWARD_STATUS', 'Reward Redemption Status', 'Lifecycle statuses for reward redemptions', 'local_shipping'),
            ('RANKING_PERIOD', 'Ranking Period', 'Timeframe options for leaderboards and analytics', 'date_range'),
            ('ACADEMIC_TERM', 'Academic Term', 'Term selector options for Performance & XP Platform', 'calendar_today')
        ) AS k(kcode, kname, kdesc, kicon) LOOP

            SELECT id INTO v_key_id
            FROM public.lookup_keys
            WHERE school_id = v_school.id AND key_code = v_key_def.kcode AND deleted_at IS NULL
            LIMIT 1;

            IF v_key_id IS NULL THEN
                v_key_id := gen_random_uuid();
                INSERT INTO public.lookup_keys (id, school_id, key_name, key_code, description, key_type, icon, status)
                VALUES (v_key_id, v_school.id, v_key_def.kname, v_key_def.kcode, v_key_def.kdesc, 'SYSTEM', v_key_def.kicon, 'ACTIVE');
            END IF;

            -- Seed values per key_code
            IF v_key_def.kcode = 'XP_ACTIVITY_CATEGORY' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('EXAMS_TESTS', 'Exams & Tests', 1),
                    ('ASSIGNMENTS', 'Assignments & Homework', 2),
                    ('ATTENDANCE', 'Attendance & Punctuality', 3),
                    ('READING_LIBRARY', 'Reading & Library', 4),
                    ('PARTICIPATION', 'Classroom Participation', 5),
                    ('COMPETITIONS', 'Competitions & Challenges', 6),
                    ('GOALS_OKRS', 'Goals & OKRs', 7),
                    ('TEACHING_EXCELLENCE', 'Teaching Excellence', 8),
                    ('PROF_DEVELOPMENT', 'Professional Development', 9),
                    ('MENTORSHIP', 'Student Mentorship', 10),
                    ('DIGITAL_INNOVATION', 'Digital & Innovation', 11),
                    ('SERVICE_QUALITY', 'Service & Operational Efficiency', 12),
                    ('SUSTAINABILITY', 'Sustainability & Green Campus', 13),
                    ('COLLABORATION', 'Teamwork & Collaboration', 14),
                    ('SPECIAL_RECOGNITION', 'Special Recognition', 15)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'RECIPIENT_TYPE' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('STUDENT', 'Students', 1),
                    ('TEACHER', 'Teachers', 2),
                    ('NON_TEACHING_STAFF', 'Non-Teaching Staff', 3),
                    ('INSTITUTION', 'Institutions', 4)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'COMPETITION_CATEGORY' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('ACADEMIC', 'Academic Excellence', 1),
                    ('SUSTAINABILITY', 'Sustainability & Social', 2),
                    ('LEARNING', 'Reading & Learning', 3),
                    ('INNOVATION', 'Innovation & Creativity', 4),
                    ('WELLNESS', 'Sports & Wellness', 5),
                    ('TEACHING_ACADEMICS', 'Teaching & Academics', 6),
                    ('DIGITAL_INNOVATION', 'Digital & Innovation', 7),
                    ('MENTORSHIP_LEADERSHIP', 'Mentorship & Leadership', 8),
                    ('STUDENT_DEVELOPMENT', 'Student Development', 9),
                    ('OVERALL_PERFORMANCE', 'Overall Performance', 10)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'COMPETITION_TYPE' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('INDIVIDUAL', 'Individual', 1),
                    ('TEAM', 'Team', 2),
                    ('CLASS', 'Class', 3),
                    ('DEPARTMENT', 'Department', 4),
                    ('INSTITUTION', 'Institution', 5),
                    ('INTER_INSTITUTIONAL', 'Inter-Institutional', 6)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'COMPETITION_STATUS' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('DRAFT', 'Draft', 1),
                    ('SCHEDULED', 'Scheduled', 2),
                    ('REGISTRATION_OPEN', 'Registration Open', 3),
                    ('ACTIVE', 'Active', 4),
                    ('SUBMISSION_CLOSED', 'Submission Closed', 5),
                    ('UNDER_REVIEW', 'Under Review', 6),
                    ('COMPLETED', 'Completed', 7),
                    ('ARCHIVED', 'Archived', 8),
                    ('CANCELLED', 'Cancelled', 9),
                    ('SUSPENDED', 'Suspended', 10)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'GOAL_CATEGORY' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('ACADEMIC_EXCELLENCE', 'Academic Excellence', 1),
                    ('LEARNING_HABITS', 'Learning Habits', 2),
                    ('ATTENDANCE_DISCIPLINE', 'Attendance & Discipline', 3),
                    ('COCURRICULAR_SKILLS', 'Co-curricular & Skills', 4),
                    ('WELLBEING_INCLUSION', 'Wellbeing & Inclusion', 5),
                    ('TEACHING_EFFECTIVENESS', 'Teaching Effectiveness', 6),
                    ('DIGITAL_TRANSFORMATION', 'Digital Transformation', 7),
                    ('MENTORSHIP_SUPPORT', 'Mentorship & Student Support', 8),
                    ('OPERATIONS_EFFICIENCY', 'Operations & Efficiency', 9),
                    ('PROF_DEVELOPMENT', 'Professional Development', 10),
                    ('SUSTAINABILITY_CAMPUS', 'Sustainability & Campus', 11),
                    ('STUDENT_DEVELOPMENT', 'Student Development', 12)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'GOAL_STATUS' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('NOT_STARTED', 'Not Started', 1),
                    ('IN_PROGRESS', 'In Progress', 2),
                    ('ON_TRACK', 'On Track', 3),
                    ('AT_RISK', 'At Risk', 4),
                    ('OVERDUE', 'Overdue', 5),
                    ('COMPLETED', 'Completed', 6),
                    ('CANCELLED', 'Cancelled', 7)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'ACHIEVEMENT_CATEGORY' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('ACADEMIC', 'Academic', 1),
                    ('SUSTAINABILITY', 'Sustainability', 2),
                    ('COMPETITIONS', 'Competitions', 3),
                    ('LEADERSHIP', 'Leadership', 4),
                    ('SKILLS_INNOVATION', 'Skills & Innovation', 5),
                    ('WELLBEING_INCLUSION', 'Wellbeing & Inclusion', 6),
                    ('SERVICE_COMMUNITY', 'Service & Community', 7),
                    ('TEACHING_EXCELLENCE', 'Teaching Excellence', 8),
                    ('PROF_DEVELOPMENT', 'Professional Development', 9),
                    ('SPECIAL_RECOGNITION', 'Special Recognition', 10)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'ACHIEVEMENT_RARITY' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('common', 'Common', 1),
                    ('uncommon', 'Uncommon', 2),
                    ('rare', 'Rare', 3),
                    ('epic', 'Epic', 4),
                    ('legendary', 'Legendary', 5)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'REWARD_CATEGORY' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('ACADEMIC_REWARDS', 'Academic Rewards', 1),
                    ('SUSTAINABILITY_REWARDS', 'Sustainability Rewards', 2),
                    ('COMPETITION_REWARDS', 'Competition Rewards', 3),
                    ('LEADERSHIP_REWARDS', 'Leadership Rewards', 4),
                    ('SKILLS_INNOVATION_REWARDS', 'Skills & Innovation Rewards', 5),
                    ('WELLBEING_INCLUSION_REWARDS', 'Wellbeing & Inclusion Rewards', 6),
                    ('SERVICE_COMMUNITY_REWARDS', 'Service & Community Rewards', 7),
                    ('TEACHING_EXCELLENCE', 'Teaching Excellence', 8),
                    ('PROF_DEVELOPMENT', 'Professional Development', 9),
                    ('DIGITAL_INNOVATION', 'Digital Innovation', 10),
                    ('MENTORSHIP_SUPPORT', 'Mentorship & Student Support', 11),
                    ('CAMPUS_OPERATIONS', 'Campus Operations', 12),
                    ('SERVICE_EFFICIENCY', 'Service & Efficiency', 13),
                    ('SPECIAL_RECOGNITION', 'Special Recognition Rewards', 14)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'REWARD_TYPE' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('CERTIFICATE', 'Certificate of Excellence', 1),
                    ('MEDAL', 'Merit Medal', 2),
                    ('LEARNING_KIT', 'Books & Learning Kit', 3),
                    ('DIGITAL_ACCESS', 'Digital Learning Access', 4),
                    ('GREEN_KIT', 'Green Champion Kit', 5),
                    ('SPORTS_KIT', 'Sports & Fitness Kit', 6),
                    ('MERCHANDISE', 'EduSHAMIIT Merchandise', 7),
                    ('PRIVILEGE', 'Privilege Reward', 8),
                    ('COURSE_CONFERENCE', 'Course / Conference Access', 9),
                    ('TROPHY_PLAQUE', 'Special Recognition Trophy / Plaque', 10)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'REWARD_STATUS' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('PENDING_APPROVAL', 'Pending Approval', 1),
                    ('APPROVED', 'Approved', 2),
                    ('DELIVERED', 'Delivered', 3),
                    ('REJECTED', 'Rejected', 4),
                    ('CANCELLED', 'Cancelled', 5),
                    ('EXPIRED', 'Expired', 6)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'RANKING_PERIOD' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('CURRENT_TERM', 'Current Term', 1),
                    ('PREVIOUS_TERM', 'Previous Term', 2),
                    ('THIS_MONTH', 'This Month', 3),
                    ('LAST_7_DAYS', 'Last 7 Days', 4),
                    ('YEARLY', 'Full Academic Year', 5)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            ELSIF v_key_def.kcode = 'ACADEMIC_TERM' THEN
                FOR v_val IN SELECT * FROM (VALUES
                    ('CURRENT_TERM', 'Current Term (2026-27)', 1),
                    ('TERM_1', 'Term 1 (Apr - Sep)', 2),
                    ('TERM_2', 'Term 2 (Oct - Mar)', 3),
                    ('ANNUAL', 'Full Year (2026-27)', 4)
                ) AS v(vcode, vname, sord) LOOP
                    INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, status, sort_order)
                    SELECT v_key_id, v_school.id, v_val.vname, v_val.vcode, 'ACTIVE', v_val.sord
                    WHERE NOT EXISTS (SELECT 1 FROM public.lookup_values WHERE lookup_key_id = v_key_id AND value_code = v_val.vcode AND deleted_at IS NULL);
                END LOOP;
            END IF;
        END LOOP;
    END LOOP;
END $$;

-- 13. Seed Default XP Rules & Levels for Shami Innovation Academy & all existing schools (if empty)
DO $$
DECLARE
    v_school RECORD;
BEGIN
    FOR v_school IN SELECT id FROM public.schools LOOP
        -- Student Levels (Bronze, Silver, Gold, Platinum, Diamond)
        INSERT INTO public.xp_levels (school_id, recipient_type_code, level_number, level_name, min_xp, max_xp, badge_icon, badge_color, description, benefits)
        VALUES
            (v_school.id, 'STUDENT', 1, 'Bronze', 0, 999, '🥉', '#94A3B8', 'Foundation Learner', '["Access to standard competitions", "Student wallet enabled"]'::jsonb),
            (v_school.id, 'STUDENT', 2, 'Silver', 1000, 2299, '🥈', '#3B82F6', 'Consistent Achiever', '["Unlock Silver rewards", "Class leaderboard highlight"]'::jsonb),
            (v_school.id, 'STUDENT', 3, 'Gold', 2300, 2699, '🥇', '#F59E0B', 'High Performer', '["Priority club registration", "Gold badge border"]'::jsonb),
            (v_school.id, 'STUDENT', 4, 'Platinum', 2700, 4999, '👑', '#8B5CF6', 'Elite Scholar', '["Exclusive leadership challenges", "Platinum recognition"]'::jsonb),
            (v_school.id, 'STUDENT', 5, 'Diamond', 5000, NULL, '💎', '#06B6D4', 'Institutional Legend', '["Principal Honor Roll", "All premium rewards unlocked"]'::jsonb),
            -- Teacher Levels
            (v_school.id, 'TEACHER', 1, 'Bronze', 0, 1999, '🥉', '#94A3B8', 'Educator', '["Staff XP wallet"]'::jsonb),
            (v_school.id, 'TEACHER', 2, 'Silver', 2000, 3999, '🥈', '#3B82F6', 'Senior Educator', '["PD course credits"]'::jsonb),
            (v_school.id, 'TEACHER', 3, 'Gold', 4000, 4699, '🥇', '#F59E0B', 'Master Mentor', '["Innovation grant eligibility"]'::jsonb),
            (v_school.id, 'TEACHER', 4, 'Platinum', 4700, NULL, '👑', '#8B5CF6', 'Distinguished Faculty', '["Annual Excellence Award nominee"]'::jsonb),
            -- Non-teaching Staff Levels
            (v_school.id, 'NON_TEACHING_STAFF', 1, 'Bronze', 0, 1499, '🥉', '#94A3B8', 'Operations Associate', '["Staff XP wallet"]'::jsonb),
            (v_school.id, 'NON_TEACHING_STAFF', 2, 'Silver', 1500, 2999, '🥈', '#3B82F6', 'Service Specialist', '["Wellbeing & merchandise rewards"]'::jsonb),
            (v_school.id, 'NON_TEACHING_STAFF', 3, 'Gold', 3000, 4499, '🥇', '#F59E0B', 'Operations Champion', '["Extra privilege rewards"]'::jsonb),
            (v_school.id, 'NON_TEACHING_STAFF', 4, 'Platinum', 4500, NULL, '👑', '#8B5CF6', 'Excellence Pillar', '["Special institutional trophy"]'::jsonb),
            -- Institution Levels
            (v_school.id, 'INSTITUTION', 1, 'Emerging Campus', 0, 49999, '🏫', '#94A3B8', 'Developing Institution', '["Baseline tracking"]'::jsonb),
            (v_school.id, 'INSTITUTION', 2, 'Progressive Institution', 50000, 119999, '🏛️', '#3B82F6', 'Growing Excellence', '["Regional recognition"]'::jsonb),
            (v_school.id, 'INSTITUTION', 3, 'Premier Institution', 120000, NULL, '🏆', '#8B5CF6', 'Flagship Institution', '["National Excellence League"]'::jsonb)
        ON CONFLICT (school_id, recipient_type_code, level_number) DO NOTHING;

        -- Default XP Rules (configurable via Settings -> XP Rules)
        INSERT INTO public.xp_rules (school_id, rule_code, activity_name, description, activity_category_code, recipient_type_code, xp_amount, calculation_mode, max_per_day, requires_approval, sort_order)
        VALUES
            (v_school.id, 'STU_ATTENDANCE', 'Daily Class Attendance', 'Awarded for verified daily attendance', 'ATTENDANCE', 'STUDENT', 10, 'FIXED', 20, false, 1),
            (v_school.id, 'STU_HOMEWORK_GRADED', 'Assignment / Homework Graded', 'Proportional XP based on graded score', 'ASSIGNMENTS', 'STUDENT', 50, 'PERCENTAGE', 200, false, 2),
            (v_school.id, 'STU_EXAM_GRADED', 'Examination Performance', 'Proportional XP based on exam score & effort', 'EXAMS_TESTS', 'STUDENT', 150, 'PERCENTAGE', 600, false, 3),
            (v_school.id, 'STU_EVENT_PARTICIPATION', 'Co-curricular / Event Participation', 'Attending verified school events or clubs', 'PARTICIPATION', 'STUDENT', 25, 'FIXED', 100, false, 4),
            (v_school.id, 'STU_LIBRARY_RETURN', 'Book Reading & Library Return', 'Completed library borrow cycle', 'READING_LIBRARY', 'STUDENT', 20, 'FIXED', 60, false, 5),
            (v_school.id, 'TCH_LESSON_PLAN', 'Lesson Plan & Course Module Published', 'Publishing structured chapter/topic content', 'TEACHING_EXCELLENCE', 'TEACHER', 40, 'FIXED', 120, false, 6),
            (v_school.id, 'TCH_EXAM_EVALUATION', 'Timely Assessment & Grading', 'Evaluating student exam/assignment submissions', 'TEACHING_EXCELLENCE', 'TEACHER', 15, 'FIXED', 150, false, 7),
            (v_school.id, 'TCH_PD_COMPLETED', 'Professional Development Course', 'Completing verified HR training & CPD hours', 'PROF_DEVELOPMENT', 'TEACHER', 150, 'FIXED', 300, true, 8),
            (v_school.id, 'STF_TASK_RESOLVED', 'Operational Task / Ticket Resolved', 'Timely resolution of campus/support tasks', 'SERVICE_QUALITY', 'NON_TEACHING_STAFF', 30, 'FIXED', 150, false, 9),
            (v_school.id, 'STF_SAFETY_COMPLIANCE', 'Safety Inspection / Compliance Audit', 'Completed safety inspection or drill', 'SERVICE_QUALITY', 'NON_TEACHING_STAFF', 60, 'FIXED', 180, true, 10),
            (v_school.id, 'INST_COMPETITION_VERIFIED', 'Verified Institutional Initiative', 'Approved campus sustainability or academic initiative', 'SUSTAINABILITY', 'INSTITUTION', 500, 'FIXED', 2000, true, 11)
        ON CONFLICT (school_id, rule_code) DO NOTHING;
    END LOOP;
END $$;

-- 14. Backfill recipient_xp_wallets from existing profiles.xp_points safely
INSERT INTO public.recipient_xp_wallets (school_id, recipient_id, recipient_type_code, available_xp, lifetime_xp, current_level_number, current_level_name)
SELECT
    p.school_id,
    p.id,
    CASE
        WHEN p.role = 'student' THEN 'STUDENT'
        WHEN p.role = 'teacher' THEN 'TEACHER'
        ELSE 'NON_TEACHING_STAFF'
    END,
    GREATEST(COALESCE(p.xp_points, 0), 0),
    GREATEST(COALESCE(p.xp_points, 0), 0),
    CASE
        WHEN p.role = 'student' AND COALESCE(p.xp_points, 0) >= 5000 THEN 5
        WHEN p.role = 'student' AND COALESCE(p.xp_points, 0) >= 2700 THEN 4
        WHEN p.role = 'student' AND COALESCE(p.xp_points, 0) >= 2300 THEN 3
        WHEN p.role = 'student' AND COALESCE(p.xp_points, 0) >= 1000 THEN 2
        WHEN p.role = 'teacher' AND COALESCE(p.xp_points, 0) >= 4700 THEN 4
        WHEN p.role = 'teacher' AND COALESCE(p.xp_points, 0) >= 4000 THEN 3
        WHEN p.role = 'teacher' AND COALESCE(p.xp_points, 0) >= 2000 THEN 2
        ELSE 1
    END,
    CASE
        WHEN p.role = 'student' AND COALESCE(p.xp_points, 0) >= 5000 THEN 'Diamond'
        WHEN p.role = 'student' AND COALESCE(p.xp_points, 0) >= 2700 THEN 'Platinum'
        WHEN p.role = 'student' AND COALESCE(p.xp_points, 0) >= 2300 THEN 'Gold'
        WHEN p.role = 'student' AND COALESCE(p.xp_points, 0) >= 1000 THEN 'Silver'
        WHEN p.role = 'teacher' AND COALESCE(p.xp_points, 0) >= 4700 THEN 'Platinum'
        WHEN p.role = 'teacher' AND COALESCE(p.xp_points, 0) >= 4000 THEN 'Gold'
        WHEN p.role = 'teacher' AND COALESCE(p.xp_points, 0) >= 2000 THEN 'Silver'
        ELSE 'Bronze'
    END
FROM public.profiles p
WHERE p.school_id IS NOT NULL
  AND p.role NOT IN ('parent')
ON CONFLICT (school_id, recipient_id) DO NOTHING;

-- 15. Seed Default Competitions, Goals, Rewards & Achievements (idempotent per school, only if school has none)
DO $$
DECLARE
    v_school RECORD;
    v_has_comp INT;
    v_has_goal INT;
    v_has_rew INT;
    v_goal_id UUID;
BEGIN
    FOR v_school IN SELECT id, name FROM public.schools WHERE id IN (
        '11111111-1111-1111-1111-111111111111',
        '22222222-2222-2222-2222-222222222222',
        '33333333-3333-3333-3333-333333333333'
    ) LOOP
        SELECT COUNT(*) INTO v_has_comp FROM public.xp_competitions WHERE school_id = v_school.id;
        IF v_has_comp = 0 THEN
            INSERT INTO public.xp_competitions (school_id, title, description, icon, category_code, competition_type_code, recipient_type_code, max_xp, status, is_featured, scoring_config)
            VALUES
                (v_school.id, 'Inter-Class Academic Cup', 'A term-long competition between classes based on overall academic performance.', '🏆', 'ACADEMIC', 'CLASS', 'STUDENT', 1000, 'ACTIVE', true, '{"participation_xp": 100, "completion_xp": 400, "first_place_xp": 1000, "second_place_xp": 600, "third_place_xp": 350, "max_xp": 1000}'::jsonb),
                (v_school.id, 'Class 10 Excellence Challenge', 'Score higher in exams, complete assignments and climb the leaderboard!', '🚀', 'ACADEMIC', 'INDIVIDUAL', 'STUDENT', 500, 'ACTIVE', false, '{"participation_xp": 50, "completion_xp": 200, "first_place_xp": 500, "max_xp": 500}'::jsonb),
                (v_school.id, 'Green Campus Initiative', 'Lead eco-friendly activities and make your campus greener!', '🌱', 'SUSTAINABILITY', 'TEAM', 'STUDENT', 300, 'ACTIVE', false, '{"participation_xp": 50, "completion_xp": 300, "max_xp": 300}'::jsonb),
                (v_school.id, 'Reading Marathon', 'Read, learn and log your books to earn XP and badges!', '📚', 'LEARNING', 'INDIVIDUAL', 'STUDENT', 400, 'ACTIVE', false, '{"participation_xp": 40, "completion_xp": 400, "max_xp": 400}'::jsonb),
                (v_school.id, 'Innovation & Creativity Fest', 'Showcase your ideas, projects and creativity!', '💡', 'INNOVATION', 'TEAM', 'STUDENT', 800, 'ACTIVE', false, '{"participation_xp": 100, "completion_xp": 800, "max_xp": 800}'::jsonb),
                (v_school.id, 'Teaching Innovation Award', 'Design and implement a creative teaching strategy that improves student learning.', '💡', 'TEACHING_ACADEMICS', 'INDIVIDUAL', 'TEACHER', 1200, 'ACTIVE', true, '{"participation_xp": 150, "completion_xp": 600, "first_place_xp": 1200, "max_xp": 1200}'::jsonb),
                (v_school.id, 'Teaching Excellence Challenge', 'Improve teaching quality through innovation, engagement and better learning outcomes.', '🎓', 'TEACHING_ACADEMICS', 'INDIVIDUAL', 'TEACHER', 1000, 'ACTIVE', false, '{"participation_xp": 100, "completion_xp": 1000, "max_xp": 1000}'::jsonb),
                (v_school.id, 'Digital Classroom Champion', 'Integrate digital tools and create engaging tech-enabled lessons.', '💻', 'DIGITAL_INNOVATION', 'INDIVIDUAL', 'TEACHER', 750, 'ACTIVE', false, '{"participation_xp": 100, "completion_xp": 750, "max_xp": 750}'::jsonb),
                (v_school.id, 'Campus Service Excellence', 'Recognize administrative, library, lab, and operations excellence.', '🛡️', 'OVERALL_PERFORMANCE', 'DEPARTMENT', 'NON_TEACHING_STAFF', 600, 'ACTIVE', false, '{"participation_xp": 100, "completion_xp": 600, "max_xp": 600}'::jsonb),
                (v_school.id, 'Institution Excellence League', 'A comprehensive competition to recognize overall institutional excellence.', '🏛️', 'OVERALL_PERFORMANCE', 'INTER_INSTITUTIONAL', 'INSTITUTION', 20000, 'ACTIVE', true, '{"participation_xp": 1000, "completion_xp": 5000, "first_place_xp": 20000, "max_xp": 20000}'::jsonb),
                (v_school.id, 'Sustainable Campus Challenge', 'Implement green and sustainability initiatives across the campus.', '🌿', 'SUSTAINABILITY', 'INSTITUTION', 'INSTITUTION', 15000, 'ACTIVE', false, '{"participation_xp": 1000, "completion_xp": 15000, "max_xp": 15000}'::jsonb);
        END IF;

        SELECT COUNT(*) INTO v_has_goal FROM public.xp_goals WHERE school_id = v_school.id;
        IF v_has_goal = 0 THEN
            -- Student Goal
            v_goal_id := gen_random_uuid();
            INSERT INTO public.xp_goals (id, school_id, title, description, icon, category_code, recipient_type_code, baseline_value, target_value, current_value, progress_pct, xp_reward, status_code, is_featured)
            VALUES (v_goal_id, v_school.id, 'Improve Academic Performance', 'Raise overall percentage by 10% this term.', '🎓', 'ACADEMIC_EXCELLENCE', 'STUDENT', 65, 85, 80, 78.0, 500, 'ON_TRACK', true);
            INSERT INTO public.xp_goal_key_results (goal_id, school_id, title, metric_source, baseline_value, target_value, current_value, unit, weight, progress_pct, sort_order)
            VALUES
                (v_goal_id, v_school.id, 'Avg. score >= 85%', 'ERP_EXAMS', 70, 85, 82, '%', 1.0, 80.0, 1),
                (v_goal_id, v_school.id, 'Complete >= 90% assignments on time', 'ERP_ASSIGNMENTS', 60, 90, 85, '%', 1.0, 83.3, 2);

            -- Attendance Goal
            v_goal_id := gen_random_uuid();
            INSERT INTO public.xp_goals (id, school_id, title, description, icon, category_code, recipient_type_code, baseline_value, target_value, current_value, progress_pct, xp_reward, status_code)
            VALUES (v_goal_id, v_school.id, 'Maintain High Attendance', 'Ensure regular and active participation in classes.', '📅', 'ATTENDANCE_DISCIPLINE', 'STUDENT', 85, 95, 93, 93.0, 300, 'ON_TRACK');
            INSERT INTO public.xp_goal_key_results (goal_id, school_id, title, metric_source, baseline_value, target_value, current_value, unit, weight, progress_pct, sort_order)
            VALUES (v_goal_id, v_school.id, 'Attendance >= 95%', 'ERP_ATTENDANCE', 85, 95, 94, '%', 1.0, 93.0, 1);

            -- Teacher Goal
            v_goal_id := gen_random_uuid();
            INSERT INTO public.xp_goals (id, school_id, title, description, icon, category_code, recipient_type_code, baseline_value, target_value, current_value, progress_pct, xp_reward, status_code, is_featured)
            VALUES (v_goal_id, v_school.id, 'Enhance Teaching Effectiveness', 'Improve learning outcomes through better teaching practices.', '👩‍🏫', 'TEACHING_EFFECTIVENESS', 'TEACHER', 70, 90, 86, 84.0, 800, 'ON_TRACK', true);
            INSERT INTO public.xp_goal_key_results (goal_id, school_id, title, metric_source, baseline_value, target_value, current_value, unit, weight, progress_pct, sort_order)
            VALUES
                (v_goal_id, v_school.id, 'Complete 40 CPD / Training hours', 'ERP_TRAINING', 10, 40, 32, 'hrs', 1.0, 80.0, 1),
                (v_goal_id, v_school.id, 'Publish 5 digital teaching resources', 'MANUAL', 1, 5, 4, 'items', 1.0, 80.0, 2);

            -- Non-teaching Staff Goal
            v_goal_id := gen_random_uuid();
            INSERT INTO public.xp_goals (id, school_id, title, description, icon, category_code, recipient_type_code, baseline_value, target_value, current_value, progress_pct, xp_reward, status_code)
            VALUES (v_goal_id, v_school.id, 'Campus Operations & Efficiency', 'Improve service quality, safety and overall campus experience.', '⚙️', 'OPERATIONS_EFFICIENCY', 'NON_TEACHING_STAFF', 80, 95, 91, 76.0, 600, 'ON_TRACK');
            INSERT INTO public.xp_goal_key_results (goal_id, school_id, title, metric_source, baseline_value, target_value, current_value, unit, weight, progress_pct, sort_order)
            VALUES (v_goal_id, v_school.id, 'Service response rate >= 95%', 'MANUAL', 80, 95, 91, '%', 1.0, 76.0, 1);

            -- Institution Goal
            v_goal_id := gen_random_uuid();
            INSERT INTO public.xp_goals (id, school_id, title, description, icon, category_code, recipient_type_code, baseline_value, target_value, current_value, progress_pct, xp_reward, status_code, is_featured)
            VALUES (v_goal_id, v_school.id, 'Build a Sustainable Campus', 'Implement eco-friendly practices across campuses.', '🌿', 'SUSTAINABILITY_CAMPUS', 'INSTITUTION', 30, 100, 76, 76.0, 5000, 'IN_PROGRESS', true);
            INSERT INTO public.xp_goal_key_results (goal_id, school_id, title, metric_source, baseline_value, target_value, current_value, unit, weight, progress_pct, sort_order)
            VALUES (v_goal_id, v_school.id, '5 green initiatives implemented', 'MANUAL', 1, 5, 4, 'initiatives', 1.0, 80.0, 1);
        END IF;

        SELECT COUNT(*) INTO v_has_rew FROM public.xp_rewards WHERE school_id = v_school.id;
        IF v_has_rew = 0 THEN
            INSERT INTO public.xp_rewards (school_id, title, description, category_code, reward_type_code, recipient_type_code, icon, xp_cost, stock_quantity, is_physical, requires_approval, is_featured)
            VALUES
                (v_school.id, 'Star Student Badge', 'Awarded to students with consistent performance, active participation and positive contribution.', 'SPECIAL_RECOGNITION', 'CERTIFICATE', 'STUDENT', '⭐', 500, NULL, false, false, true),
                (v_school.id, 'Certificate of Excellence', 'Official digital and printed certificate signed by the Principal.', 'ACADEMIC_REWARDS', 'CERTIFICATE', 'STUDENT', '📜', 500, NULL, false, false, false),
                (v_school.id, 'Merit Medal', 'Engraved merit medal for outstanding term performance.', 'COMPETITION_REWARDS', 'MEDAL', 'STUDENT', '🏅', 1000, 100, true, true, false),
                (v_school.id, 'Books & Learning Kit', 'Curated bundle of reference books and stationery.', 'ACADEMIC_REWARDS', 'LEARNING_KIT', 'STUDENT', '📚', 1500, 50, true, true, false),
                (v_school.id, 'Digital Learning Access', 'Premium access to e-courses, labs, and digital study tools.', 'SKILLS_INNOVATION_REWARDS', 'DIGITAL_ACCESS', 'STUDENT', '🎧', 2000, NULL, false, false, false),
                (v_school.id, 'Green Champion Kit', 'Eco-friendly plant and sustainability starter kit.', 'SUSTAINABILITY_REWARDS', 'GREEN_KIT', 'STUDENT', '🌱', 1200, 60, true, true, false),
                (v_school.id, 'Sports & Fitness Kit', 'Official sports gear and fitness accessories.', 'WELLBEING_INCLUSION_REWARDS', 'SPORTS_KIT', 'STUDENT', '⚽', 2000, 40, true, true, false),
                (v_school.id, 'EduSHAMIIT Merchandise', 'Official T-shirt, cap, and backpack pack.', 'SPECIAL_RECOGNITION', 'MERCHANDISE', 'STUDENT', '🎒', 2500, 75, true, true, false),
                (v_school.id, 'Teaching Excellence Award', 'Recognizes teachers and staff showing outstanding commitment and innovation.', 'TEACHING_EXCELLENCE', 'TROPHY_PLAQUE', 'TEACHER', '🏆', 2000, 30, true, true, true),
                (v_school.id, 'Professional Development Course', 'Sponsored online/workshop certification program.', 'PROF_DEVELOPMENT', 'COURSE_CONFERENCE', 'TEACHER', '💻', 2000, NULL, false, true, false),
                (v_school.id, 'Conference / Event Access', 'Sponsored pass to national education/tech summits.', 'PROF_DEVELOPMENT', 'COURSE_CONFERENCE', 'TEACHER', '🎟️', 2500, 20, false, true, false),
                (v_school.id, 'Wellbeing Kit (Fitness / Health)', 'Wellness voucher and fitness tracker kit for staff.', 'CAMPUS_OPERATIONS', 'PRIVILEGE', 'NON_TEACHING_STAFF', '❤️', 1200, 40, true, true, false),
                (v_school.id, 'Service & Efficiency Trophy', 'Plaque honoring operational excellence.', 'SERVICE_EFFICIENCY', 'TROPHY_PLAQUE', 'NON_TEACHING_STAFF', '🏆', 1800, 25, true, true, false),
                (v_school.id, 'EduSHAMIIT Star Recognition (Institution)', 'Flagship institutional honor for holistic performance.', 'SPECIAL_RECOGNITION', 'TROPHY_PLAQUE', 'INSTITUTION', '🌟', 10000, NULL, false, true, true);
        END IF;

        -- Ensure achievements have categories & recipient types populated
        UPDATE public.achievements
        SET category_code = CASE
                WHEN rule_type = 'attendance_pct' THEN 'WELLBEING_INCLUSION'
                WHEN rule_type IN ('subject_average', 'class_topper', 'science_prodigy') THEN 'ACADEMIC'
                WHEN rule_type = 'homework_submissions' THEN 'SKILLS_INNOVATION'
                ELSE 'SPECIAL_RECOGNITION'
            END,
            recipient_type = COALESCE(recipient_type, 'STUDENT'),
            is_active = COALESCE(is_active, true)
        WHERE school_id = v_school.id;
    END LOOP;
END $$;
