-- =============================================================================
-- Migration 063: Dynamic Partner & Institute Public Website CMS Configuration
-- Allows Partners (custom domains) and Institutes to customize every public page
-- section (Home, Hero, Trusted, Stats, Modules, Benefits, Testimonials, CTA, FAQ,
-- Help Center, User Guides, Privacy Policy, Terms & Conditions, Contact, Get
-- Started, Careers, Footer, Login Banner) with strict tenant isolation & DB SSOT.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.public_website_configs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    scope_type TEXT NOT NULL CHECK (scope_type IN ('global', 'partner', 'institute')),
    scope_id UUID NULL,
    brand_name TEXT,
    brand_tagline TEXT,
    logo_url TEXT,
    favicon_url TEXT,
    primary_color TEXT,
    secondary_color TEXT,
    section_visibility JSONB NOT NULL DEFAULT '{}'::jsonb,
    hero_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    trusted_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    stats_config JSONB NOT NULL DEFAULT '[]'::jsonb,
    modules_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    benefits_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    testimonials_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    cta_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    faq_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    help_center_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    user_guides_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    privacy_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    terms_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    contact_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    get_started_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    careers_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    footer_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    login_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_published BOOLEAN NOT NULL DEFAULT TRUE,
    updated_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_pwc_scope_id_consistency CHECK (
        (scope_type = 'global' AND scope_id IS NULL) OR
        (scope_type IN ('partner', 'institute') AND scope_id IS NOT NULL)
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_pwc_global
    ON public.public_website_configs ((1))
    WHERE scope_type = 'global';

CREATE UNIQUE INDEX IF NOT EXISTS uq_pwc_scope_id
    ON public.public_website_configs (scope_type, scope_id)
    WHERE scope_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_pwc_scope_lookup
    ON public.public_website_configs (scope_type, scope_id, is_published);

-- Seed canonical global defaults idempotently
INSERT INTO public.public_website_configs (
    scope_type,
    scope_id,
    brand_name,
    brand_tagline,
    primary_color,
    secondary_color,
    section_visibility,
    hero_config,
    trusted_config,
    stats_config,
    modules_config,
    benefits_config,
    testimonials_config,
    cta_config,
    faq_config,
    help_center_config,
    user_guides_config,
    privacy_config,
    terms_config,
    contact_config,
    get_started_config,
    careers_config,
    footer_config,
    login_config,
    is_published
)
VALUES (
    'global',
    NULL,
    'EduSHAMIIT',
    'Smart Management. Better Education.',
    '#4F46E5',
    '#6366F1',
    '{
        "hero": true,
        "trusted": true,
        "stats": true,
        "modules": true,
        "benefits": true,
        "testimonials": true,
        "cta": true,
        "careers_nav": true,
        "contact_nav": true,
        "get_started_btn": true,
        "faq": true,
        "help_center": true,
        "user_guides": true,
        "privacy": true,
        "terms": true
    }'::jsonb,
    '{
        "badge": "All-in-One Education & Institute Management Solution",
        "headline_line1": "Manage Your Institution",
        "headline_highlight": "Smarter, Faster & Better",
        "subtitle": "Simplify academic administration, unify parent-teacher communication, automate fees & attendance, and scale multi-campus growth — all in one integrated platform.",
        "primary_cta_label": "Request Demo",
        "primary_cta_route": "/contact",
        "secondary_cta_label": "Explore Features",
        "secondary_cta_section": "features",
        "image_url": "",
        "highlights": [
            {"title": "Secure & Reliable", "subtitle": "Enterprise-grade data isolation", "icon": "verified_user"},
            {"title": "Easy to Use", "subtitle": "Intuitive & role-aware workflows", "icon": "thumb_up"},
            {"title": "24/7 Support", "subtitle": "Dedicated onboarding & helpdesk", "icon": "support_agent"}
        ]
    }'::jsonb,
    '{
        "title": "TRUSTED BY PROGRESSIVE CAMPUSES & EDUCATION NETWORKS",
        "logos": [
            "SUNRISE PUBLIC INSTITUTE",
            "GREENFIELD ACADEMY",
            "HOLY CROSS INSTITUTE",
            "BRIGHT FUTURE INSTITUTE",
            "WISDOM WORLD INSTITUTE",
            "PINE GROVE ACADEMY"
        ]
    }'::jsonb,
    '[
        {"value": "500+", "label": "Institutions", "icon": "apartment"},
        {"value": "50,000+", "label": "Students", "icon": "school"},
        {"value": "5,000+", "label": "Educators", "icon": "groups"},
        {"value": "99.9%", "label": "Platform Uptime", "icon": "analytics"}
    ]'::jsonb,
    '{
        "title": "Everything You Need in One Platform",
        "subtitle": "Powerful modules engineered to streamline every academic, financial, and operational workflow.",
        "cta_label": "View All Modules",
        "items": [
            {"title": "Student & Admissions", "description": "Manage student lifecycle, digital admissions, documents, and unified academic profiles effortlessly.", "icon": "people"},
            {"title": "Attendance & Timetable", "description": "Track real-time class & staff attendance with automated alerts, leave workflows, and period analytics.", "icon": "how_to_reg"},
            {"title": "Online Exams & Results", "description": "Conduct proctored assessments, automate objective grading, and publish custom report cards.", "icon": "assignment"},
            {"title": "Fee & Finance Suite", "description": "Automate invoicing, scholarships, online payment collection, GST receipts, and reconciliation.", "icon": "receipt_long"},
            {"title": "Transport & Fleet", "description": "Manage bus routes, live GPS telemetry, driver assignments, and parent stoppage alerts.", "icon": "directions_bus"},
            {"title": "Library & Live Classes", "description": "Combine digital cataloging with HD virtual classrooms, interactive whiteboards, and recordings.", "icon": "local_library"}
        ]
    }'::jsonb,
    '{
        "title": "Why Institutions Choose Our Platform",
        "image_url": "",
        "items": [
            {"title": "Centralized Data", "description": "Unify campus operations in a single source of truth accessible anywhere."},
            {"title": "Save Time & Effort", "description": "Automate repetitive administrative routines and eliminate paperwork."},
            {"title": "Better Communication", "description": "Connect students, parents, teachers, and leadership seamlessly."},
            {"title": "Insightful Reports", "description": "Make confident decisions with real-time academic and financial analytics."},
            {"title": "Scalable Architecture", "description": "Engineered to grow from a single campus to nationwide education networks."},
            {"title": "Secure & Compliant", "description": "Tenant-isolated security, audit trails, and role-based access controls."}
        ]
    }'::jsonb,
    '{
        "title": "What Our Partners & Campuses Say",
        "subtitle": "Discover how academic leaders elevate operations with our unified ERP.",
        "items": [
            {"quote": "This platform completely transformed how we manage daily operations across all departments with dependable support.", "name": "Rohit Sharma", "role": "Principal, Sunrise Public Institute"},
            {"quote": "Automated fee invoicing and real-time attendance tracking saved dozens of staff hours every single week.", "name": "Neha Verma", "role": "Administrator, Greenfield Academy"},
            {"quote": "An all-in-one campus solution covering admissions through report cards—parents love the transparency.", "name": "Amit Patel", "role": "Director, Bright Future Institute"}
        ]
    }'::jsonb,
    '{
        "title": "Ready to Transform Your Academic Ecosystem?",
        "subtitle": "Launch a dedicated portal for your institutions and experience unified modern administration.",
        "primary_label": "Request Demo",
        "primary_route": "/contact",
        "secondary_label": "Get Started Now",
        "secondary_route": "/get-started"
    }'::jsonb,
    '{
        "title": "Frequently Asked Questions",
        "subtitle": "Quick answers on onboarding, security, academics, billing, and partner operations.",
        "illustration_url": "",
        "items": [
            {"category": "Getting Started", "question": "How do I onboard my institution?", "answer": "Click Get Started or Contact Us to submit your organization profile and select a plan. Once verified, your branded portal activates immediately."},
            {"category": "Getting Started", "question": "Can we import existing student and staff records?", "answer": "Yes. Built-in Excel/CSV bulk importers allow seamless migration of students, faculty, fee structures, and timetables."},
            {"category": "Account & Security", "question": "Does the platform support role-based access and MFA?", "answer": "Yes. Granular Role-Based Access Control (RBAC), TOTP authenticator MFA, and email OTP login protect every workspace."},
            {"category": "Features & Modules", "question": "Are live classes and online examinations included?", "answer": "Yes. Interactive live classes, digital whiteboards, proctored online exams, and automated report card builders are natively integrated."},
            {"category": "Billing & Payments", "question": "How are fee receipts and online payments tracked?", "answer": "Each transaction generates GST-ready downloadable receipts with real-time ledger reconciliation and overdue reminders."}
        ]
    }'::jsonb,
    '{
        "title": "How Can We Help You?",
        "subtitle": "Browse setup guides, troubleshooting playbooks, and best practices for your portal.",
        "illustration_url": "",
        "topics": [
            {"title": "Getting Started", "summary": "Initial workspace setup, branding, and academic session configuration.", "category": "Getting Started"},
            {"title": "Users & Security", "summary": "Configure roles, granular permissions, MFA, and team invitations.", "category": "User Management"},
            {"title": "Academics & LMS", "summary": "Courses, timetables, attendance, live classes, and online exams.", "category": "Student Management"},
            {"title": "Fees & Billing", "summary": "Fee structures, invoices, receipts, scholarships, and payment gateways.", "category": "Fee Management"},
            {"title": "Governance & Compliance", "summary": "Audit logs, DPDP requests, backups, and tenant domain policies.", "category": "Settings & Configuration"},
            {"title": "Support Desk", "summary": "Submit priority tickets, track requests, or start live support chat.", "category": "FAQ"}
        ],
        "popular_articles": [
            {"title": "Quick-Start Onboarding Checklist", "summary": "Configure academic year, classes, and staff accounts in minutes.", "category": "Getting Started", "article": "welcome"},
            {"title": "Configuring Custom Domain & Branding", "summary": "Bind your custom domain, logo, theme colors, and public pages.", "category": "Settings & Configuration", "article": "create-account"}
        ],
        "popular_guides": [
            {"title": "Welcome & Portal Tour", "desc": "Complete walkthrough", "category": "Getting Started"},
            {"title": "Managing Staff Roles", "desc": "RBAC best practices", "category": "User Management"}
        ]
    }'::jsonb,
    '{
        "title": "Platform User Guides",
        "subtitle": "Step-by-step documentation to help administrators, staff, students, and partners succeed.",
        "illustration_url": "",
        "video_illustration_url": "",
        "articles": [
            {
                "id": "welcome",
                "category": "Getting Started",
                "title": "Welcome to Your Portal",
                "readTime": "3 min read",
                "summary": "Overview of your workspace modules and personalized tools.",
                "content": "# Welcome to $name\n\nManage academics, admissions, finances, live classes, and partner operations from a unified cloud workspace.\n\n## Core Highlights\n1. **Unified Campus & Partner Control**: Operate seamlessly across departments.\n2. **Real-Time Collaboration**: Built-in live chat, calendar schedules, and notifications.\n3. **Custom Branding**: Personalize domains, colors, login pages, and public portals."
            },
            {
                "id": "create-account",
                "category": "Getting Started",
                "title": "Account & Domain Setup",
                "readTime": "4 min read",
                "summary": "Configure security policies, custom domains, and portal appearance.",
                "content": "# Account & Domain Setup\n\nNavigate to Configuration in your dashboard to set your portal title, logo, contact details, custom domain DNS, and public website pages."
            }
        ],
        "videos": []
    }'::jsonb,
    '{
        "title": "Privacy Policy",
        "subtitle": "How $name collects, safeguards, and processes data responsibly.",
        "last_updated": "December 2026",
        "intro": "This Privacy Policy explains how $name collects, processes, stores, and protects personal and institutional data across our public pages and authenticated portals.",
        "illustration_url": "",
        "sections": [
            {"title": "Information We Collect", "content": "We collect institutional profile details, authorized user account identifiers, academic and operational records, and technical audit logs strictly necessary to deliver platform services."},
            {"title": "How We Use Information", "content": "Data is used solely to operate requested educational, administrative, billing, security, and support workflows."},
            {"title": "Data Security & Isolation", "content": "All tenant records are strictly isolated using role-based access control, TLS encryption in transit, and hashed credentials at rest."},
            {"title": "Your Rights & Contact", "content": "Authorized administrators and data principals may request access, correction, or deletion of personal records via $email or our DPDP desk."}
        ]
    }'::jsonb,
    '{
        "title": "Terms & Conditions",
        "subtitle": "Governing terms of access and responsible platform usage for $name.",
        "last_updated": "December 2026",
        "intro": "By accessing or using the $name portal and associated services, you agree to comply with these Terms & Conditions and applicable data protection regulations.",
        "illustration_url": "",
        "sections": [
            {"title": "Acceptance of Terms", "content": "Accessing the public site or logging into any tenant portal constitutes acceptance of these terms on behalf of yourself or your organization."},
            {"title": "Authorized Access & Security", "content": "Users must maintain confidentiality of credentials and MFA tokens and immediately report unauthorized account activity."},
            {"title": "Intellectual Property & Branding", "content": "Platform software remains the property of its licensor, while each organization retains ownership of its uploaded brand assets and institutional records."},
            {"title": "Contact Information", "content": "For contractual or legal inquiries regarding $name, contact $email."}
        ]
    }'::jsonb,
    '{
        "title": "Contact Us",
        "subtitle": "Reach out to our team for onboarding, product demos, or technical assistance.",
        "support_hours": "Mon - Sat: 9:00 AM - 6:00 PM"
    }'::jsonb,
    '{
        "title": "Get Started with $name",
        "subtitle": "Onboard your institution in 3 quick steps and unlock modern campus operations."
    }'::jsonb,
    '{
        "title": "Careers at $name",
        "subtitle": "Join our mission to build impactful education and enterprise technology."
    }'::jsonb,
    '{}'::jsonb,
    '{}'::jsonb,
    TRUE
)
ON CONFLICT DO NOTHING;

-- Universal resolver for Global / Partner / Institute public website config
CREATE OR REPLACE FUNCTION public.fn_get_public_website_config(
    p_scope_type TEXT DEFAULT 'global',
    p_scope_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_scope TEXT := LOWER(COALESCE(NULLIF(BTRIM(p_scope_type), ''), 'global'));
    v_global public.public_website_configs%ROWTYPE;
    v_target public.public_website_configs%ROWTYPE;
    v_partner public.federated_partners%ROWTYPE;
    v_inst public.institutes%ROWTYPE;
    v_inst_cfg public.system_configurations%ROWTYPE;
    v_brand_name TEXT;
    v_brand_tagline TEXT;
    v_logo_url TEXT;
    v_favicon_url TEXT;
    v_primary TEXT;
    v_secondary TEXT;
    v_p_branding JSONB := '{}'::jsonb;
BEGIN
    IF v_scope NOT IN ('global', 'partner', 'institute') OR (v_scope <> 'global' AND p_scope_id IS NULL) THEN
        v_scope := 'global';
    END IF;

    SELECT * INTO v_global
    FROM public.public_website_configs
    WHERE scope_type = 'global'
    LIMIT 1;

    IF v_scope <> 'global' THEN
        SELECT * INTO v_target
        FROM public.public_website_configs
        WHERE scope_type = v_scope AND scope_id = p_scope_id
        LIMIT 1;
    END IF;

    IF v_scope = 'partner' AND p_scope_id IS NOT NULL THEN
        SELECT *
        INTO v_partner
        FROM public.federated_partners
        WHERE id = p_scope_id AND deleted_at IS NULL
        LIMIT 1;
        IF FOUND THEN
            v_p_branding := COALESCE(v_partner.branding, '{}'::jsonb);
        END IF;
    ELSIF v_scope = 'institute' AND p_scope_id IS NOT NULL THEN
        SELECT *
        INTO v_inst
        FROM public.institutes
        WHERE id = p_scope_id AND deleted_at IS NULL
        LIMIT 1;

        SELECT *
        INTO v_inst_cfg
        FROM public.system_configurations
        WHERE institute_id = p_scope_id
        LIMIT 1;
    END IF;

    v_brand_name := COALESCE(
        NULLIF(BTRIM(v_target.brand_name), ''),
        CASE WHEN v_scope = 'partner' THEN NULLIF(BTRIM(v_partner.company_name), '') END,
        CASE WHEN v_scope = 'institute' THEN COALESCE(NULLIF(BTRIM(v_inst_cfg.system_name), ''), NULLIF(BTRIM(v_inst.name), '')) END,
        NULLIF(BTRIM(v_global.brand_name), ''),
        'EduSHAMIIT'
    );

    v_brand_tagline := COALESCE(
        NULLIF(BTRIM(v_target.brand_tagline), ''),
        NULLIF(BTRIM(v_p_branding ->> 'tagline'), ''),
        CASE WHEN v_scope = 'institute' THEN NULLIF(BTRIM(v_inst_cfg.system_title), '') END,
        NULLIF(BTRIM(v_global.brand_tagline), ''),
        'Smart Management. Better Education.'
    );

    v_logo_url := COALESCE(
        NULLIF(BTRIM(v_target.logo_url), ''),
        NULLIF(BTRIM(v_p_branding ->> 'logo_url'), ''),
        CASE WHEN v_scope = 'institute' THEN COALESCE(NULLIF(BTRIM(v_inst_cfg.system_logo), ''), NULLIF(BTRIM(v_inst.logo_url), '')) END,
        NULLIF(BTRIM(v_global.logo_url), '')
    );

    v_favicon_url := COALESCE(
        NULLIF(BTRIM(v_target.favicon_url), ''),
        NULLIF(BTRIM(v_p_branding ->> 'favicon_url'), ''),
        CASE WHEN v_scope = 'institute' THEN COALESCE(NULLIF(BTRIM(v_inst_cfg.favicon), ''), NULLIF(BTRIM(v_inst.logo_url), '')) END,
        NULLIF(BTRIM(v_global.favicon_url), ''),
        v_logo_url
    );

    v_primary := COALESCE(
        NULLIF(BTRIM(v_target.primary_color), ''),
        NULLIF(BTRIM(COALESCE(v_p_branding ->> 'brand_color', v_p_branding ->> 'primary_color')), ''),
        CASE WHEN v_scope = 'institute' THEN NULLIF(BTRIM(COALESCE(v_inst_cfg.appearance_settings ->> 'primary_color', v_inst.branding ->> 'primary_color')), '') END,
        NULLIF(BTRIM(v_global.primary_color), ''),
        '#4F46E5'
    );

    v_secondary := COALESCE(
        NULLIF(BTRIM(v_target.secondary_color), ''),
        NULLIF(BTRIM(v_p_branding ->> 'secondary_color'), ''),
        NULLIF(BTRIM(v_global.secondary_color), ''),
        '#6366F1'
    );

    RETURN jsonb_build_object(
        'scope_type', v_scope,
        'scope_id', p_scope_id,
        'has_custom_override', (v_target.id IS NOT NULL),
        'is_published', COALESCE(v_target.is_published, COALESCE(v_global.is_published, TRUE)),
        'brand_name', v_brand_name,
        'brand_tagline', v_brand_tagline,
        'logo_url', v_logo_url,
        'favicon_url', v_favicon_url,
        'primary_color', v_primary,
        'secondary_color', v_secondary,
        'section_visibility', COALESCE(v_global.section_visibility, '{}'::jsonb) || COALESCE(v_target.section_visibility, '{}'::jsonb),
        'hero_config', COALESCE(v_global.hero_config, '{}'::jsonb) || COALESCE(v_target.hero_config, '{}'::jsonb),
        'trusted_config', COALESCE(v_global.trusted_config, '{}'::jsonb) || COALESCE(v_target.trusted_config, '{}'::jsonb),
        'stats_config', CASE
            WHEN v_target.id IS NOT NULL AND jsonb_typeof(v_target.stats_config) = 'array' AND jsonb_array_length(v_target.stats_config) > 0
                THEN v_target.stats_config
            ELSE COALESCE(v_global.stats_config, '[]'::jsonb)
        END,
        'modules_config', COALESCE(v_global.modules_config, '{}'::jsonb) || COALESCE(v_target.modules_config, '{}'::jsonb),
        'benefits_config', COALESCE(v_global.benefits_config, '{}'::jsonb) || COALESCE(v_target.benefits_config, '{}'::jsonb),
        'testimonials_config', COALESCE(v_global.testimonials_config, '{}'::jsonb) || COALESCE(v_target.testimonials_config, '{}'::jsonb),
        'cta_config', COALESCE(v_global.cta_config, '{}'::jsonb) || COALESCE(v_target.cta_config, '{}'::jsonb),
        'faq_config', COALESCE(v_global.faq_config, '{}'::jsonb) || COALESCE(v_target.faq_config, '{}'::jsonb),
        'help_center_config', COALESCE(v_global.help_center_config, '{}'::jsonb) || COALESCE(v_target.help_center_config, '{}'::jsonb),
        'user_guides_config', COALESCE(v_global.user_guides_config, '{}'::jsonb) || COALESCE(v_target.user_guides_config, '{}'::jsonb),
        'privacy_config', COALESCE(v_global.privacy_config, '{}'::jsonb) || COALESCE(v_target.privacy_config, '{}'::jsonb),
        'terms_config', COALESCE(v_global.terms_config, '{}'::jsonb) || COALESCE(v_target.terms_config, '{}'::jsonb),
        'contact_config', COALESCE(v_global.contact_config, '{}'::jsonb)
            || CASE WHEN v_scope = 'partner' AND v_partner.owner_email IS NOT NULL THEN jsonb_build_object('email', v_partner.owner_email) ELSE '{}'::jsonb END
            || CASE WHEN v_scope = 'institute' THEN jsonb_strip_nulls(jsonb_build_object('email', NULLIF(v_inst_cfg.contact_email, ''), 'phone', NULLIF(v_inst_cfg.contact_phone, ''), 'address', NULLIF(v_inst_cfg.contact_address, ''), 'live_chat_info', NULLIF(v_inst_cfg.live_chat_info, ''))) ELSE '{}'::jsonb END
            || COALESCE(v_target.contact_config, '{}'::jsonb),
        'get_started_config', COALESCE(v_global.get_started_config, '{}'::jsonb) || COALESCE(v_target.get_started_config, '{}'::jsonb),
        'careers_config', COALESCE(v_global.careers_config, '{}'::jsonb) || COALESCE(v_target.careers_config, '{}'::jsonb),
        'footer_config', COALESCE(v_global.footer_config, '{}'::jsonb)
            || CASE WHEN v_scope = 'institute' AND v_inst_cfg.appearance_settings IS NOT NULL AND (v_inst_cfg.appearance_settings -> 'footer') IS NOT NULL
                THEN (v_inst_cfg.appearance_settings -> 'footer')
                ELSE '{}'::jsonb
            END
            || COALESCE(v_target.footer_config, '{}'::jsonb),
        'login_config', COALESCE(v_global.login_config, '{}'::jsonb)
            || CASE WHEN v_scope = 'institute' AND v_inst_cfg.appearance_settings IS NOT NULL THEN
                jsonb_strip_nulls(jsonb_build_object(
                    'login_title', v_inst_cfg.appearance_settings ->> 'login_title',
                    'login_subtitle', v_inst_cfg.appearance_settings ->> 'login_subtitle',
                    'login_desc', v_inst_cfg.appearance_settings ->> 'login_desc',
                    'login_feature1', v_inst_cfg.appearance_settings ->> 'login_feature1',
                    'login_feature2', v_inst_cfg.appearance_settings ->> 'login_feature2',
                    'login_feature3', v_inst_cfg.appearance_settings ->> 'login_feature3',
                    'login_feature4', v_inst_cfg.appearance_settings ->> 'login_feature4'
                ))
                ELSE '{}'::jsonb
            END
            || COALESCE(v_target.login_config, '{}'::jsonb),
        'updated_at', COALESCE(v_target.updated_at, v_global.updated_at)
    );
END;
$$;

-- Upsert SP for Global / Partner / Institute public website config
CREATE OR REPLACE FUNCTION public.fn_upsert_public_website_config(
    p_scope_type TEXT,
    p_scope_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_scope TEXT := LOWER(COALESCE(NULLIF(BTRIM(p_scope_type), ''), ''));
    v_id UUID;
    v_data JSONB := COALESCE(p_payload, '{}'::jsonb);
BEGIN
    IF v_scope NOT IN ('global', 'partner', 'institute') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Invalid scope_type');
    END IF;
    IF v_scope = 'global' AND p_scope_id IS NOT NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'global scope must not have scope_id');
    END IF;
    IF v_scope IN ('partner', 'institute') AND p_scope_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'scope_id is required for partner/institute');
    END IF;

    IF v_scope = 'global' THEN
        SELECT id INTO v_id FROM public.public_website_configs WHERE scope_type = 'global' LIMIT 1;
    ELSE
        SELECT id INTO v_id FROM public.public_website_configs WHERE scope_type = v_scope AND scope_id = p_scope_id LIMIT 1;
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.public_website_configs (
            scope_type, scope_id, brand_name, brand_tagline, logo_url, favicon_url,
            primary_color, secondary_color, section_visibility, hero_config, trusted_config,
            stats_config, modules_config, benefits_config, testimonials_config, cta_config,
            faq_config, help_center_config, user_guides_config, privacy_config, terms_config,
            contact_config, get_started_config, careers_config, footer_config, login_config,
            is_published, updated_by, created_at, updated_at
        ) VALUES (
            v_scope,
            p_scope_id,
            NULLIF(BTRIM(COALESCE(v_data ->> 'brand_name', '')), ''),
            NULLIF(BTRIM(COALESCE(v_data ->> 'brand_tagline', '')), ''),
            NULLIF(BTRIM(COALESCE(v_data ->> 'logo_url', '')), ''),
            NULLIF(BTRIM(COALESCE(v_data ->> 'favicon_url', '')), ''),
            NULLIF(BTRIM(COALESCE(v_data ->> 'primary_color', '')), ''),
            NULLIF(BTRIM(COALESCE(v_data ->> 'secondary_color', '')), ''),
            COALESCE(v_data -> 'section_visibility', '{}'::jsonb),
            COALESCE(v_data -> 'hero_config', '{}'::jsonb),
            COALESCE(v_data -> 'trusted_config', '{}'::jsonb),
            COALESCE(v_data -> 'stats_config', '[]'::jsonb),
            COALESCE(v_data -> 'modules_config', '{}'::jsonb),
            COALESCE(v_data -> 'benefits_config', '{}'::jsonb),
            COALESCE(v_data -> 'testimonials_config', '{}'::jsonb),
            COALESCE(v_data -> 'cta_config', '{}'::jsonb),
            COALESCE(v_data -> 'faq_config', '{}'::jsonb),
            COALESCE(v_data -> 'help_center_config', '{}'::jsonb),
            COALESCE(v_data -> 'user_guides_config', '{}'::jsonb),
            COALESCE(v_data -> 'privacy_config', '{}'::jsonb),
            COALESCE(v_data -> 'terms_config', '{}'::jsonb),
            COALESCE(v_data -> 'contact_config', '{}'::jsonb),
            COALESCE(v_data -> 'get_started_config', '{}'::jsonb),
            COALESCE(v_data -> 'careers_config', '{}'::jsonb),
            COALESCE(v_data -> 'footer_config', '{}'::jsonb),
            COALESCE(v_data -> 'login_config', '{}'::jsonb),
            COALESCE((v_data ->> 'is_published')::boolean, TRUE),
            p_actor_id,
            NOW(),
            NOW()
        )
        RETURNING id INTO v_id;
    ELSE
        UPDATE public.public_website_configs
        SET brand_name = CASE WHEN v_data ? 'brand_name' THEN NULLIF(BTRIM(COALESCE(v_data ->> 'brand_name', '')), '') ELSE brand_name END,
            brand_tagline = CASE WHEN v_data ? 'brand_tagline' THEN NULLIF(BTRIM(COALESCE(v_data ->> 'brand_tagline', '')), '') ELSE brand_tagline END,
            logo_url = CASE WHEN v_data ? 'logo_url' THEN NULLIF(BTRIM(COALESCE(v_data ->> 'logo_url', '')), '') ELSE logo_url END,
            favicon_url = CASE WHEN v_data ? 'favicon_url' THEN NULLIF(BTRIM(COALESCE(v_data ->> 'favicon_url', '')), '') ELSE favicon_url END,
            primary_color = CASE WHEN v_data ? 'primary_color' THEN NULLIF(BTRIM(COALESCE(v_data ->> 'primary_color', '')), '') ELSE primary_color END,
            secondary_color = CASE WHEN v_data ? 'secondary_color' THEN NULLIF(BTRIM(COALESCE(v_data ->> 'secondary_color', '')), '') ELSE secondary_color END,
            section_visibility = CASE WHEN v_data ? 'section_visibility' THEN COALESCE(v_data -> 'section_visibility', '{}'::jsonb) ELSE section_visibility END,
            hero_config = CASE WHEN v_data ? 'hero_config' THEN COALESCE(v_data -> 'hero_config', '{}'::jsonb) ELSE hero_config END,
            trusted_config = CASE WHEN v_data ? 'trusted_config' THEN COALESCE(v_data -> 'trusted_config', '{}'::jsonb) ELSE trusted_config END,
            stats_config = CASE WHEN v_data ? 'stats_config' THEN COALESCE(v_data -> 'stats_config', '[]'::jsonb) ELSE stats_config END,
            modules_config = CASE WHEN v_data ? 'modules_config' THEN COALESCE(v_data -> 'modules_config', '{}'::jsonb) ELSE modules_config END,
            benefits_config = CASE WHEN v_data ? 'benefits_config' THEN COALESCE(v_data -> 'benefits_config', '{}'::jsonb) ELSE benefits_config END,
            testimonials_config = CASE WHEN v_data ? 'testimonials_config' THEN COALESCE(v_data -> 'testimonials_config', '{}'::jsonb) ELSE testimonials_config END,
            cta_config = CASE WHEN v_data ? 'cta_config' THEN COALESCE(v_data -> 'cta_config', '{}'::jsonb) ELSE cta_config END,
            faq_config = CASE WHEN v_data ? 'faq_config' THEN COALESCE(v_data -> 'faq_config', '{}'::jsonb) ELSE faq_config END,
            help_center_config = CASE WHEN v_data ? 'help_center_config' THEN COALESCE(v_data -> 'help_center_config', '{}'::jsonb) ELSE help_center_config END,
            user_guides_config = CASE WHEN v_data ? 'user_guides_config' THEN COALESCE(v_data -> 'user_guides_config', '{}'::jsonb) ELSE user_guides_config END,
            privacy_config = CASE WHEN v_data ? 'privacy_config' THEN COALESCE(v_data -> 'privacy_config', '{}'::jsonb) ELSE privacy_config END,
            terms_config = CASE WHEN v_data ? 'terms_config' THEN COALESCE(v_data -> 'terms_config', '{}'::jsonb) ELSE terms_config END,
            contact_config = CASE WHEN v_data ? 'contact_config' THEN COALESCE(v_data -> 'contact_config', '{}'::jsonb) ELSE contact_config END,
            get_started_config = CASE WHEN v_data ? 'get_started_config' THEN COALESCE(v_data -> 'get_started_config', '{}'::jsonb) ELSE get_started_config END,
            careers_config = CASE WHEN v_data ? 'careers_config' THEN COALESCE(v_data -> 'careers_config', '{}'::jsonb) ELSE careers_config END,
            footer_config = CASE WHEN v_data ? 'footer_config' THEN COALESCE(v_data -> 'footer_config', '{}'::jsonb) ELSE footer_config END,
            login_config = CASE WHEN v_data ? 'login_config' THEN COALESCE(v_data -> 'login_config', '{}'::jsonb) ELSE login_config END,
            is_published = CASE WHEN v_data ? 'is_published' THEN COALESCE((v_data ->> 'is_published')::boolean, TRUE) ELSE is_published END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id;
    END IF;

    -- Keep partner branding synced cleanly when partner updates public website
    IF v_scope = 'partner' THEN
        UPDATE public.federated_partners
        SET company_name = COALESCE(NULLIF(BTRIM(COALESCE(v_data ->> 'brand_name', '')), ''), company_name),
            branding = COALESCE(branding, '{}'::jsonb) || jsonb_strip_nulls(jsonb_build_object(
                'logo_url', NULLIF(BTRIM(COALESCE(v_data ->> 'logo_url', '')), ''),
                'favicon_url', NULLIF(BTRIM(COALESCE(v_data ->> 'favicon_url', '')), ''),
                'primary_color', NULLIF(BTRIM(COALESCE(v_data ->> 'primary_color', '')), ''),
                'brand_color', NULLIF(BTRIM(COALESCE(v_data ->> 'primary_color', '')), ''),
                'secondary_color', NULLIF(BTRIM(COALESCE(v_data ->> 'secondary_color', '')), ''),
                'tagline', NULLIF(BTRIM(COALESCE(v_data ->> 'brand_tagline', '')), '')
            )),
            updated_at = NOW()
        WHERE id = p_scope_id AND deleted_at IS NULL;
    ELSIF v_scope = 'institute' THEN
        UPDATE public.system_configurations sc
        SET system_name = COALESCE(NULLIF(BTRIM(COALESCE(v_data ->> 'brand_name', '')), ''), sc.system_name),
            system_logo = CASE WHEN v_data ? 'logo_url' THEN COALESCE(NULLIF(BTRIM(COALESCE(v_data ->> 'logo_url', '')), ''), sc.system_logo) ELSE sc.system_logo END,
            favicon = CASE WHEN v_data ? 'favicon_url' THEN COALESCE(NULLIF(BTRIM(COALESCE(v_data ->> 'favicon_url', '')), ''), sc.favicon) ELSE sc.favicon END,
            contact_email = COALESCE(NULLIF(BTRIM(COALESCE(v_data -> 'contact_config' ->> 'email', '')), ''), sc.contact_email),
            contact_phone = COALESCE(NULLIF(BTRIM(COALESCE(v_data -> 'contact_config' ->> 'phone', '')), ''), sc.contact_phone),
            contact_address = COALESCE(NULLIF(BTRIM(COALESCE(v_data -> 'contact_config' ->> 'address', '')), ''), sc.contact_address),
            appearance_settings = COALESCE(sc.appearance_settings, '{}'::jsonb)
                || CASE WHEN v_data ? 'footer_config' AND jsonb_typeof(v_data -> 'footer_config') = 'object' AND v_data -> 'footer_config' <> '{}'::jsonb
                    THEN jsonb_build_object('footer', v_data -> 'footer_config') ELSE '{}'::jsonb END
                || CASE WHEN v_data ? 'primary_color' AND NULLIF(BTRIM(COALESCE(v_data ->> 'primary_color', '')), '') IS NOT NULL
                    THEN jsonb_build_object('primary_color', v_data ->> 'primary_color') ELSE '{}'::jsonb END,
            updated_at = NOW()
        WHERE sc.institute_id = p_scope_id;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'data', public.fn_get_public_website_config(v_scope, p_scope_id));
END;
$$;

COMMIT;
