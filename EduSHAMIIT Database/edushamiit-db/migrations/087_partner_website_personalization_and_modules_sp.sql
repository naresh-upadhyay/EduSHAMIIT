-- =============================================================================
-- Migration 087: Partner Public Website Personalization, Contact/Chat Scoping
--                & Dynamic Public Modules Catalog SP
-- -----------------------------------------------------------------------------
-- 1. Extends `federated_partners` with full contact metadata (phone, email,
--    address, city, state, country, pincode) synced from Master Onboarding.
-- 2. Adds `fn_seed_partner_public_website_defaults` so every newly onboarded or
--    synced partner gets personalized CMS defaults (`public_website_configs`)
--    using their own company name, email, phone, and address (never leaking
--    "EduSHAMIIT International Institute" or "support@instituteerp.com").
-- 3. Updates `fn_get_public_website_config` & `fn_public_resolve_domain_tenant`
--    so Partner contact/branding fields resolve dynamically & footer module links
--    point to `/modules`.
-- 4. Adds partner scoping to `contact_queries` & `live_chat_*` and updates
--    `fn_contact_get_public_metadata`, `fn_contact_submit_enquiry`,
--    `fn_lc_get_public_bootstrap`, and `fn_lc_start_or_resume_conversation`
--    so Partner `/contact` and live chat show 100% Partner identity & offices.
-- 5. Adds `fn_public_get_modules_catalog` to power the new `/modules` showcase
--    dynamically from `public.modules` + `public_website_configs`.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Extend federated_partners with complete onboarding contact details
-- -----------------------------------------------------------------------------
ALTER TABLE public.federated_partners
    ADD COLUMN IF NOT EXISTS owner_phone TEXT,
    ADD COLUMN IF NOT EXISTS support_email TEXT,
    ADD COLUMN IF NOT EXISTS support_phone TEXT,
    ADD COLUMN IF NOT EXISTS address TEXT,
    ADD COLUMN IF NOT EXISTS city TEXT,
    ADD COLUMN IF NOT EXISTS state TEXT,
    ADD COLUMN IF NOT EXISTS country TEXT DEFAULT 'India',
    ADD COLUMN IF NOT EXISTS pincode TEXT;

-- Also allow partner_id scoping cleanly on public Contact & Live Chat tables
ALTER TABLE public.contact_queries
    ADD COLUMN IF NOT EXISTS partner_id UUID NULL,
    ALTER COLUMN institute_id DROP NOT NULL;

ALTER TABLE public.contact_enquiry_messages
    ADD COLUMN IF NOT EXISTS partner_id UUID NULL,
    ALTER COLUMN institute_id DROP NOT NULL;

ALTER TABLE public.contact_enquiry_attachments
    ADD COLUMN IF NOT EXISTS partner_id UUID NULL,
    ALTER COLUMN institute_id DROP NOT NULL;

ALTER TABLE public.contact_assignment_history
    ADD COLUMN IF NOT EXISTS partner_id UUID NULL,
    ALTER COLUMN institute_id DROP NOT NULL;

ALTER TABLE public.live_chat_visitors
    ADD COLUMN IF NOT EXISTS partner_id UUID NULL,
    ALTER COLUMN institute_id DROP NOT NULL;

ALTER TABLE public.live_chat_conversations
    ADD COLUMN IF NOT EXISTS partner_id UUID NULL,
    ALTER COLUMN institute_id DROP NOT NULL;

ALTER TABLE public.live_chat_messages
    ADD COLUMN IF NOT EXISTS partner_id UUID NULL,
    ALTER COLUMN institute_id DROP NOT NULL;

CREATE INDEX IF NOT EXISTS idx_contact_queries_partner_id
    ON public.contact_queries (partner_id, created_at DESC)
    WHERE partner_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_live_chat_visitors_partner_id
    ON public.live_chat_visitors (partner_id, session_token)
    WHERE partner_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_live_chat_conversations_partner_id
    ON public.live_chat_conversations (partner_id, last_activity_at DESC)
    WHERE partner_id IS NOT NULL;

-- -----------------------------------------------------------------------------
-- 2. Personalize Global Footer Module Links (/modules) without destroying edits
-- -----------------------------------------------------------------------------
UPDATE public.public_website_configs
SET footer_config = jsonb_set(
        COALESCE(footer_config, '{}'::jsonb),
        '{modules}',
        '[
            {"label": "All Modules", "url": "/modules"},
            {"label": "Student Management", "url": "/modules"},
            {"label": "Attendance Management", "url": "/modules"},
            {"label": "Examination & Results", "url": "/modules"},
            {"label": "Fee & Finance Suite", "url": "/modules"},
            {"label": "Transport & Library", "url": "/modules"}
        ]'::jsonb,
        TRUE
    ),
    updated_at = NOW()
WHERE scope_type = 'global';

-- Ensure global privacy/terms/faq/guides use dynamic $name / $email tokens cleanly
UPDATE public.public_website_configs
SET contact_config = COALESCE(contact_config, '{}'::jsonb) || jsonb_build_object(
        'title', 'Contact Us',
        'subtitle', 'Reach out to our team for onboarding, product demos, or technical assistance.',
        'support_hours', 'Mon - Sat: 9:00 AM - 6:00 PM'
    ),
    updated_at = NOW()
WHERE scope_type = 'global' AND (contact_config->>'support_hours' IS NULL OR BTRIM(contact_config->>'support_hours') = '');

-- -----------------------------------------------------------------------------
-- 3. Update fn_public_resolve_domain_tenant to include partner contact fields
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_public_resolve_domain_tenant(TEXT);

CREATE OR REPLACE FUNCTION public.fn_public_resolve_domain_tenant(p_host TEXT)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_host TEXT;
    v_rec RECORD;
    v_fp RECORD;
    v_cfg JSONB;
    v_pwc RECORD;
BEGIN
    v_host := LOWER(TRIM(COALESCE(p_host, '')));
    v_host := REGEXP_REPLACE(v_host, '^https?://', '', 'i');
    v_host := SPLIT_PART(v_host, '/', 1);
    v_host := REGEXP_REPLACE(v_host, ':\d+$', '');
    v_host := REGEXP_REPLACE(v_host, '\.+$', '');

    IF v_host = '' THEN
        RETURN jsonb_build_object('matched', FALSE);
    END IF;

    -- 1. Try institute_domains (Institutes)
    SELECT
        d.id AS domain_id,
        d.domain,
        d.portal_type,
        d.enforce_https,
        d.is_active,
        d.dns_status,
        d.tls_status,
        s.id AS institute_id,
        s.name AS institute_name,
        s.institute_code,
        s.logo_url,
        s.address,
        s.phone,
        s.institute_email,
        s.subscription_status,
        s.branding,
        s.partner_id
    INTO v_rec
    FROM public.institute_domains d
    JOIN public.institutes s ON s.id = d.institute_id
    LEFT JOIN public.federated_partners fp ON fp.id = s.partner_id
    WHERE LOWER(TRIM(d.domain)) = v_host
      AND d.is_active = TRUE
      AND s.deleted_at IS NULL
      AND LOWER(COALESCE(s.subscription_status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
      AND (
          s.partner_id IS NULL
          OR (
              fp.id IS NOT NULL
              AND fp.deleted_at IS NULL
              AND LOWER(COALESCE(fp.status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
          )
      )
    LIMIT 1;

    IF FOUND THEN
        SELECT row_to_json(sc)::jsonb
        INTO v_cfg
        FROM public.system_configurations sc
        WHERE sc.institute_id = v_rec.institute_id
        LIMIT 1;

        RETURN jsonb_build_object(
            'matched', TRUE,
            'domain_id', v_rec.domain_id,
            'domain', v_rec.domain,
            'portal_type', COALESCE(NULLIF(v_rec.portal_type, ''), 'admin'),
            'is_partner_domain', (COALESCE(v_rec.portal_type, '') IN ('partner', 'partners_console')),
            'enforce_https', v_rec.enforce_https,
            'is_active', v_rec.is_active,
            'dns_status', v_rec.dns_status,
            'tls_status', v_rec.tls_status,
            'partner_id', v_rec.partner_id,
            'institute_id', v_rec.institute_id,
            'institute_name', v_rec.institute_name,
            'institute_code', v_rec.institute_code,
            'logo_url', v_rec.logo_url,
            'address', v_rec.address,
            'phone', v_rec.phone,
            'institute_email', v_rec.institute_email,
            'subscription_status', v_rec.subscription_status,
            'branding', COALESCE(v_rec.branding, '{}'::jsonb),
            'system_config', v_cfg
        );
    END IF;

    -- 2. Try federated_partners (Partner custom domains)
    SELECT *
    INTO v_fp
    FROM public.federated_partners fp
    WHERE LOWER(TRIM(COALESCE(fp.primary_domain, ''))) = v_host
      AND fp.deleted_at IS NULL
      AND LOWER(COALESCE(fp.status, 'active')) NOT IN ('terminated', 'cancelled', 'archived', 'suspended')
    LIMIT 1;

    IF FOUND THEN
        SELECT * INTO v_pwc
        FROM public.public_website_configs
        WHERE scope_type = 'partner' AND scope_id = v_fp.id
        LIMIT 1;

        RETURN jsonb_build_object(
            'matched', TRUE,
            'domain', v_fp.primary_domain,
            'portal_type', 'partner',
            'is_partner_domain', TRUE,
            'enforce_https', TRUE,
            'is_active', TRUE,
            'dns_status', 'verified',
            'tls_status', 'active',
            'partner_id', v_fp.id,
            'partner_code', v_fp.partner_code,
            'company_name', COALESCE(NULLIF(BTRIM(v_pwc.brand_name), ''), NULLIF(BTRIM(v_fp.company_name), ''), 'Partner Portal'),
            'institute_id', v_fp.id,
            'institute_name', COALESCE(NULLIF(BTRIM(v_pwc.brand_name), ''), NULLIF(BTRIM(v_fp.company_name), ''), 'Partner Portal'),
            'institute_code', v_fp.partner_code,
            'logo_url', COALESCE(NULLIF(BTRIM(v_pwc.logo_url), ''), NULLIF(BTRIM(v_fp.branding->>'logo_url'), '')),
            'address', COALESCE(NULLIF(BTRIM(v_pwc.contact_config->>'address'), ''), NULLIF(BTRIM(v_fp.address), ''), NULLIF(BTRIM(v_fp.branding->>'address'), '')),
            'city', COALESCE(NULLIF(BTRIM(v_fp.city), ''), NULLIF(BTRIM(v_fp.branding->>'city'), '')),
            'state', COALESCE(NULLIF(BTRIM(v_fp.state), ''), NULLIF(BTRIM(v_fp.branding->>'state'), '')),
            'country', COALESCE(NULLIF(BTRIM(v_fp.country), ''), NULLIF(BTRIM(v_fp.branding->>'country'), ''), 'India'),
            'pincode', COALESCE(NULLIF(BTRIM(v_fp.pincode), ''), NULLIF(BTRIM(v_fp.branding->>'pincode'), '')),
            'phone', COALESCE(NULLIF(BTRIM(v_pwc.contact_config->>'phone'), ''), NULLIF(BTRIM(v_fp.support_phone), ''), NULLIF(BTRIM(v_fp.owner_phone), ''), NULLIF(BTRIM(v_fp.branding->>'contact_phone'), '')),
            'institute_email', COALESCE(NULLIF(BTRIM(v_pwc.contact_config->>'email'), ''), NULLIF(BTRIM(v_fp.support_email), ''), NULLIF(BTRIM(v_fp.owner_email), ''), NULLIF(BTRIM(v_fp.branding->>'contact_email'), '')),
            'subscription_status', v_fp.status,
            'branding', COALESCE(v_fp.branding, '{}'::jsonb)
        );
    END IF;

    RETURN jsonb_build_object('matched', FALSE);
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. Partner Onboarding Personalized Website Seeder SP
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_seed_partner_public_website_defaults(
    p_partner_id UUID,
    p_seed JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_fp public.federated_partners%ROWTYPE;
    v_existing public.public_website_configs%ROWTYPE;
    v_global public.public_website_configs%ROWTYPE;
    v_seed JSONB := COALESCE(p_seed, '{}'::jsonb);
    v_brand TEXT;
    v_tagline TEXT;
    v_email TEXT;
    v_phone TEXT;
    v_address TEXT;
    v_city TEXT;
    v_state TEXT;
    v_country TEXT;
    v_pincode TEXT;
    v_primary TEXT;
    v_secondary TEXT;
    v_logo TEXT;
    v_favicon TEXT;
    v_contact JSONB;
    v_hero JSONB;
    v_cta JSONB;
    v_footer JSONB;
    v_login JSONB;
    v_get_started JSONB;
    v_careers JSONB;
    v_modules JSONB;
    v_benefits JSONB;
    v_testimonials JSONB;
    v_privacy JSONB;
    v_terms JSONB;
    v_faq JSONB;
    v_help JSONB;
    v_guides JSONB;
    v_id UUID;
BEGIN
    IF p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'p_partner_id is required');
    END IF;

    SELECT * INTO v_fp
    FROM public.federated_partners
    WHERE id = p_partner_id AND deleted_at IS NULL
    LIMIT 1;

    SELECT * INTO v_global
    FROM public.public_website_configs
    WHERE scope_type = 'global'
    LIMIT 1;

    v_brand := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'company_name'), ''),
        NULLIF(BTRIM(v_seed ->> 'brand_name'), ''),
        NULLIF(BTRIM(v_fp.company_name), ''),
        'Partner Portal'
    );
    v_tagline := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'brand_tagline'), ''),
        NULLIF(BTRIM(v_seed -> 'branding' ->> 'tagline'), ''),
        NULLIF(BTRIM(v_fp.branding ->> 'tagline'), ''),
        'Smart Management. Better Education.'
    );
    v_email := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'contact_email'), ''),
        NULLIF(BTRIM(v_seed ->> 'owner_email'), ''),
        NULLIF(BTRIM(v_seed -> 'branding' ->> 'contact_email'), ''),
        NULLIF(BTRIM(v_fp.support_email), ''),
        NULLIF(BTRIM(v_fp.owner_email), ''),
        NULLIF(BTRIM(v_fp.branding ->> 'contact_email'), ''),
        ''
    );
    v_phone := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'contact_phone'), ''),
        NULLIF(BTRIM(v_seed ->> 'owner_phone'), ''),
        NULLIF(BTRIM(v_seed -> 'branding' ->> 'contact_phone'), ''),
        NULLIF(BTRIM(v_fp.support_phone), ''),
        NULLIF(BTRIM(v_fp.owner_phone), ''),
        NULLIF(BTRIM(v_fp.branding ->> 'contact_phone'), ''),
        ''
    );
    v_city := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'city'), ''),
        NULLIF(BTRIM(v_seed -> 'branding' ->> 'city'), ''),
        NULLIF(BTRIM(v_fp.city), ''),
        NULLIF(BTRIM(v_fp.branding ->> 'city'), ''),
        ''
    );
    v_state := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'state'), ''),
        NULLIF(BTRIM(v_seed -> 'branding' ->> 'state'), ''),
        NULLIF(BTRIM(v_fp.state), ''),
        NULLIF(BTRIM(v_fp.branding ->> 'state'), ''),
        ''
    );
    v_country := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'country'), ''),
        NULLIF(BTRIM(v_seed -> 'branding' ->> 'country'), ''),
        NULLIF(BTRIM(v_fp.country), ''),
        NULLIF(BTRIM(v_fp.branding ->> 'country'), ''),
        'India'
    );
    v_pincode := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'pincode'), ''),
        NULLIF(BTRIM(v_seed -> 'branding' ->> 'pincode'), ''),
        NULLIF(BTRIM(v_fp.pincode), ''),
        NULLIF(BTRIM(v_fp.branding ->> 'pincode'), ''),
        ''
    );
    v_address := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'address'), ''),
        NULLIF(BTRIM(v_seed -> 'branding' ->> 'address'), ''),
        NULLIF(BTRIM(v_fp.address), ''),
        NULLIF(BTRIM(v_fp.branding ->> 'address'), ''),
        NULLIF(CONCAT_WS(', ', NULLIF(v_city, ''), NULLIF(v_state, ''), NULLIF(v_country, ''), NULLIF(v_pincode, '')), ''),
        v_country
    );

    v_primary := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'primary_color'), ''),
        NULLIF(BTRIM(COALESCE(v_seed -> 'branding' ->> 'primary_color', v_seed -> 'branding' ->> 'brand_color')), ''),
        NULLIF(BTRIM(COALESCE(v_fp.branding ->> 'primary_color', v_fp.branding ->> 'brand_color')), ''),
        NULLIF(BTRIM(v_global.primary_color), ''),
        '#4F46E5'
    );
    v_secondary := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'secondary_color'), ''),
        NULLIF(BTRIM(v_seed -> 'branding' ->> 'secondary_color'), ''),
        NULLIF(BTRIM(v_fp.branding ->> 'secondary_color'), ''),
        NULLIF(BTRIM(v_global.secondary_color), ''),
        '#6366F1'
    );
    v_logo := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'logo_url'), ''),
        NULLIF(BTRIM(v_seed -> 'branding' ->> 'logo_url'), ''),
        NULLIF(BTRIM(v_fp.branding ->> 'logo_url'), '')
    );
    v_favicon := COALESCE(
        NULLIF(BTRIM(v_seed ->> 'favicon_url'), ''),
        NULLIF(BTRIM(v_seed -> 'branding' ->> 'favicon_url'), ''),
        NULLIF(BTRIM(v_fp.branding ->> 'favicon_url'), ''),
        v_logo
    );

    v_contact := jsonb_strip_nulls(jsonb_build_object(
        'title', 'Contact ' || v_brand,
        'subtitle', 'Reach out to the ' || v_brand || ' team for institutional onboarding, demos, or dedicated portal support.',
        'hero_title', 'Connect with ' || v_brand,
        'hero_subtitle', 'Reach out to the ' || v_brand || ' team for admissions, institution onboarding, billing, or technical assistance.',
        'email', NULLIF(v_email, ''),
        'phone', NULLIF(v_phone, ''),
        'whatsapp_number', NULLIF(v_phone, ''),
        'address', NULLIF(v_address, ''),
        'city', NULLIF(v_city, ''),
        'state', NULLIF(v_state, ''),
        'country', NULLIF(v_country, ''),
        'postal_code', NULLIF(v_pincode, ''),
        'office_name', v_brand || ' — Head Office',
        'support_hours', 'Mon - Sat: 9:00 AM - 6:00 PM'
    ));

    v_hero := COALESCE(v_global.hero_config, '{}'::jsonb) || jsonb_build_object(
        'badge', v_brand || ' • Unified Campus & Education Cloud',
        'subtitle', v_brand || ' simplifies institutional administration, unifies parent-teacher communication, automates fees & attendance, and scales multi-campus growth — all from one dedicated platform.'
    );

    v_modules := COALESCE(v_global.modules_config, '{}'::jsonb) || jsonb_build_object(
        'title', 'Everything You Need in ' || v_brand,
        'subtitle', 'Powerful cloud modules engineered for institutions powered by ' || v_brand || '.',
        'cta_label', 'View All Modules',
        'cta_route', '/modules'
    );

    v_benefits := COALESCE(v_global.benefits_config, '{}'::jsonb) || jsonb_build_object(
        'title', 'Why Institutions Choose ' || v_brand
    );

    v_testimonials := COALESCE(v_global.testimonials_config, '{}'::jsonb) || jsonb_build_object(
        'title', 'What Institutions Love About ' || v_brand
    );

    v_cta := COALESCE(v_global.cta_config, '{}'::jsonb) || jsonb_build_object(
        'title', 'Ready to Launch with ' || v_brand || '?',
        'subtitle', 'Set up your branded digital campus workspace with ' || v_brand || ' in minutes.'
    );

    v_faq := COALESCE(v_global.faq_config, '{}'::jsonb) || jsonb_build_object(
        'title', 'Frequently Asked Questions',
        'subtitle', 'Find clear answers about onboarding, security, modules, and billing on ' || v_brand || '.'
    );

    v_help := COALESCE(v_global.help_center_config, '{}'::jsonb) || jsonb_build_object(
        'title', 'How Can ' || v_brand || ' Help You?',
        'subtitle', 'Browse setup guides, troubleshooting playbooks, and best practices for your ' || v_brand || ' workspace.'
    );

    v_guides := COALESCE(v_global.user_guides_config, '{}'::jsonb) || jsonb_build_object(
        'title', v_brand || ' User Guides',
        'subtitle', 'Step-by-step documentation for administrators, educators, students, and staff on ' || v_brand || '.'
    );

    v_privacy := COALESCE(v_global.privacy_config, '{}'::jsonb) || jsonb_build_object(
        'title', 'Privacy Policy',
        'subtitle', 'How ' || v_brand || ' collects, safeguards, and processes data responsibly.',
        'intro', 'This Privacy Policy explains how ' || v_brand || ' collects, processes, stores, and protects personal and institutional data across public pages and authenticated portals.'
    );

    v_terms := COALESCE(v_global.terms_config, '{}'::jsonb) || jsonb_build_object(
        'title', 'Terms & Conditions',
        'subtitle', 'Governing terms of access and responsible platform usage for ' || v_brand || '.',
        'intro', 'By accessing or using the ' || v_brand || ' portal and associated services, you agree to comply with these Terms & Conditions and applicable data protection regulations.'
    );

    v_get_started := COALESCE(v_global.get_started_config, '{}'::jsonb) || jsonb_build_object(
        'title', 'Get Started with ' || v_brand,
        'subtitle', 'Onboard your institution with ' || v_brand || ' in 3 quick steps and unlock modern campus operations.'
    );

    v_careers := COALESCE(v_global.careers_config, '{}'::jsonb) || jsonb_build_object(
        'title', 'Careers at ' || v_brand,
        'subtitle', 'Join ' || v_brand || ' in building impactful education and enterprise experiences.'
    );

    v_footer := jsonb_build_object(
        'description', v_brand || ' provides an integrated academic, administrative, financial, and communication cloud workspace tailored for modern institutions.',
        'copyright', '© 2026 ' || v_brand || '. All rights reserved.',
        'quick_links', '[
            {"label": "Home", "url": "/"},
            {"label": "Modules", "url": "/modules"},
            {"label": "FAQ", "url": "/faq"},
            {"label": "Help Center", "url": "/help-center"},
            {"label": "User Guides", "url": "/user-guides"},
            {"label": "Careers", "url": "/careers"},
            {"label": "Contact Us", "url": "/contact"}
        ]'::jsonb,
        'modules', '[
            {"label": "View All Modules", "url": "/modules"},
            {"label": "Student & Admissions", "url": "/modules"},
            {"label": "Attendance & Timetable", "url": "/modules"},
            {"label": "Online Exams & Results", "url": "/modules"},
            {"label": "Fee & Finance Suite", "url": "/modules"},
            {"label": "Transport & Library", "url": "/modules"}
        ]'::jsonb,
        'support', '[
            {"label": "Help Center", "url": "/help-center"},
            {"label": "User Guides", "url": "/user-guides"},
            {"label": "FAQ''s", "url": "/faq"},
            {"label": "Privacy Policy", "url": "/privacy-policy"},
            {"label": "Terms & Conditions", "url": "/terms-conditions"}
        ]'::jsonb,
        'social_links', CASE
            WHEN v_email <> '' THEN jsonb_build_array(
                jsonb_build_object('platform', 'email', 'url', 'mailto:' || v_email)
            )
            ELSE '[]'::jsonb
        END
    );

    v_login := COALESCE(v_global.login_config, '{}'::jsonb) || jsonb_build_object(
        'login_title', 'Welcome to ' || v_brand,
        'login_subtitle', 'Partner & Campus Workspace',
        'login_desc', 'Sign in to manage institutions, billing, modules, and operations on ' || v_brand || '.'
    );

    SELECT * INTO v_existing
    FROM public.public_website_configs
    WHERE scope_type = 'partner' AND scope_id = p_partner_id
    LIMIT 1;

    IF v_existing.id IS NULL THEN
        INSERT INTO public.public_website_configs (
            scope_type, scope_id, brand_name, brand_tagline, logo_url, favicon_url,
            primary_color, secondary_color, section_visibility, hero_config, trusted_config,
            stats_config, modules_config, benefits_config, testimonials_config, cta_config,
            faq_config, help_center_config, user_guides_config, privacy_config, terms_config,
            contact_config, get_started_config, careers_config, footer_config, login_config,
            is_published, created_at, updated_at
        ) VALUES (
            'partner',
            p_partner_id,
            v_brand,
            v_tagline,
            v_logo,
            v_favicon,
            v_primary,
            v_secondary,
            COALESCE(v_global.section_visibility, '{}'::jsonb),
            v_hero,
            COALESCE(v_global.trusted_config, '{}'::jsonb),
            COALESCE(v_global.stats_config, '[]'::jsonb),
            v_modules,
            v_benefits,
            v_testimonials,
            v_cta,
            v_faq,
            v_help,
            v_guides,
            v_privacy,
            v_terms,
            v_contact,
            v_get_started,
            v_careers,
            v_footer,
            v_login,
            TRUE,
            NOW(),
            NOW()
        )
        RETURNING id INTO v_id;
    ELSE
        -- Enrich missing/blank fields without overwriting explicit partner CMS edits
        UPDATE public.public_website_configs
        SET brand_name = COALESCE(NULLIF(BTRIM(brand_name), ''), v_brand),
            brand_tagline = COALESCE(NULLIF(BTRIM(brand_tagline), ''), v_tagline),
            logo_url = COALESCE(NULLIF(BTRIM(logo_url), ''), v_logo),
            favicon_url = COALESCE(NULLIF(BTRIM(favicon_url), ''), v_favicon),
            primary_color = COALESCE(NULLIF(BTRIM(primary_color), ''), v_primary),
            secondary_color = COALESCE(NULLIF(BTRIM(secondary_color), ''), v_secondary),
            contact_config = v_contact || COALESCE(contact_config, '{}'::jsonb),
            hero_config = CASE WHEN hero_config = '{}'::jsonb THEN v_hero ELSE hero_config END,
            modules_config = CASE WHEN modules_config = '{}'::jsonb THEN v_modules ELSE modules_config END,
            benefits_config = CASE WHEN benefits_config = '{}'::jsonb THEN v_benefits ELSE benefits_config END,
            testimonials_config = CASE WHEN testimonials_config = '{}'::jsonb THEN v_testimonials ELSE testimonials_config END,
            cta_config = CASE WHEN cta_config = '{}'::jsonb THEN v_cta ELSE cta_config END,
            faq_config = CASE WHEN faq_config = '{}'::jsonb THEN v_faq ELSE faq_config END,
            help_center_config = CASE WHEN help_center_config = '{}'::jsonb THEN v_help ELSE help_center_config END,
            user_guides_config = CASE WHEN user_guides_config = '{}'::jsonb THEN v_guides ELSE user_guides_config END,
            privacy_config = CASE WHEN privacy_config = '{}'::jsonb THEN v_privacy ELSE privacy_config END,
            terms_config = CASE WHEN terms_config = '{}'::jsonb THEN v_terms ELSE terms_config END,
            get_started_config = CASE WHEN get_started_config = '{}'::jsonb THEN v_get_started ELSE get_started_config END,
            careers_config = CASE WHEN careers_config = '{}'::jsonb THEN v_careers ELSE careers_config END,
            footer_config = CASE WHEN footer_config = '{}'::jsonb THEN v_footer ELSE footer_config END,
            login_config = CASE WHEN login_config = '{}'::jsonb THEN v_login ELSE login_config END,
            updated_at = NOW()
        WHERE id = v_existing.id
        RETURNING id INTO v_id;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'id', v_id,
        'partner_id', p_partner_id,
        'brand_name', v_brand,
        'contact', v_contact
    );
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. Update fn_get_public_website_config to personalize partner defaults cleanly
-- -----------------------------------------------------------------------------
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
    v_p_email TEXT;
    v_p_phone TEXT;
    v_p_addr TEXT;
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

    IF v_scope = 'partner' THEN
        v_p_email := COALESCE(
            NULLIF(BTRIM(v_partner.support_email), ''),
            NULLIF(BTRIM(v_partner.owner_email), ''),
            NULLIF(BTRIM(v_p_branding ->> 'contact_email'), '')
        );
        v_p_phone := COALESCE(
            NULLIF(BTRIM(v_partner.support_phone), ''),
            NULLIF(BTRIM(v_partner.owner_phone), ''),
            NULLIF(BTRIM(v_p_branding ->> 'contact_phone'), '')
        );
        v_p_addr := COALESCE(
            NULLIF(BTRIM(v_partner.address), ''),
            NULLIF(BTRIM(v_p_branding ->> 'address'), ''),
            NULLIF(CONCAT_WS(', ', NULLIF(BTRIM(v_partner.city), ''), NULLIF(BTRIM(v_partner.state), ''), NULLIF(BTRIM(v_partner.country), ''), NULLIF(BTRIM(v_partner.pincode), '')), '')
        );
    END IF;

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
            || CASE WHEN v_scope = 'partner' THEN jsonb_strip_nulls(jsonb_build_object(
                    'email', v_p_email,
                    'phone', v_p_phone,
                    'whatsapp_number', v_p_phone,
                    'address', v_p_addr,
                    'city', NULLIF(BTRIM(v_partner.city), ''),
                    'state', NULLIF(BTRIM(v_partner.state), ''),
                    'country', NULLIF(BTRIM(v_partner.country), ''),
                    'postal_code', NULLIF(BTRIM(v_partner.pincode), ''),
                    'office_name', CASE WHEN v_brand_name <> '' THEN v_brand_name || ' — Head Office' ELSE NULL END
                )) ELSE '{}'::jsonb END
            || CASE WHEN v_scope = 'institute' THEN jsonb_strip_nulls(jsonb_build_object(
                    'email', NULLIF(v_inst_cfg.contact_email, ''),
                    'phone', NULLIF(v_inst_cfg.contact_phone, ''),
                    'address', NULLIF(v_inst_cfg.contact_address, ''),
                    'live_chat_info', NULLIF(v_inst_cfg.live_chat_info, '')
                )) ELSE '{}'::jsonb END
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

-- -----------------------------------------------------------------------------
-- 6. Partner-Aware Contact Metadata & Enquiry Submission SPs
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_contact_get_public_metadata(UUID);

CREATE OR REPLACE FUNCTION public.fn_contact_get_public_metadata(
    p_institute_id UUID DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_partner_id UUID := p_partner_id;
    v_institute_id UUID := p_institute_id;
    v_partner public.federated_partners%ROWTYPE;
    v_institute RECORD;
    v_pw_cfg JSONB := '{}'::jsonb;
    v_pw_cc JSONB := '{}'::jsonb;
    v_cfg JSONB := '{}'::jsonb;
    v_lookup_inst UUID;
    v_categories JSONB := '[]'::jsonb;
    v_dial_codes JSONB := '[]'::jsonb;
    v_channels JSONB := '[]'::jsonb;
    v_departments JSONB := '[]'::jsonb;
    v_campuses JSONB := '[]'::jsonb;
    v_dept_mappings JSONB := '[]'::jsonb;
    v_p_name TEXT;
    v_p_email TEXT;
    v_p_phone TEXT;
    v_p_addr TEXT;
    v_p_logo TEXT;
BEGIN
    -- Auto-detect partner if passed via p_institute_id when no matching institute row exists
    IF v_partner_id IS NULL AND v_institute_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.institutes WHERE id = v_institute_id AND deleted_at IS NULL)
           AND EXISTS (SELECT 1 FROM public.federated_partners WHERE id = v_institute_id AND deleted_at IS NULL) THEN
            v_partner_id := v_institute_id;
            v_institute_id := NULL;
        END IF;
    END IF;

    -- Partner Portal Metadata Resolution (strictly isolated from any institute's campuses/config)
    IF v_partner_id IS NOT NULL THEN
        SELECT * INTO v_partner
        FROM public.federated_partners
        WHERE id = v_partner_id AND deleted_at IS NULL
        LIMIT 1;

        v_pw_cfg := public.fn_get_public_website_config('partner', v_partner_id);
        v_pw_cc := COALESCE(v_pw_cfg -> 'contact_config', '{}'::jsonb);

        v_p_name := COALESCE(NULLIF(BTRIM(v_pw_cfg ->> 'brand_name'), ''), NULLIF(BTRIM(v_partner.company_name), ''), 'Partner Portal');
        v_p_email := COALESCE(NULLIF(BTRIM(v_pw_cc ->> 'email'), ''), NULLIF(BTRIM(v_partner.support_email), ''), NULLIF(BTRIM(v_partner.owner_email), ''), '');
        v_p_phone := COALESCE(NULLIF(BTRIM(v_pw_cc ->> 'phone'), ''), NULLIF(BTRIM(v_partner.support_phone), ''), NULLIF(BTRIM(v_partner.owner_phone), ''), '');
        v_p_addr := COALESCE(NULLIF(BTRIM(v_pw_cc ->> 'address'), ''), NULLIF(BTRIM(v_partner.address), ''), 'India');
        v_p_logo := COALESCE(NULLIF(BTRIM(v_pw_cfg ->> 'logo_url'), ''), NULLIF(BTRIM(v_partner.branding ->> 'logo_url'), ''));

        -- Pull lookup dictionaries only (never institutional campuses/branding)
        SELECT id INTO v_lookup_inst FROM public.institutes ORDER BY created_at ASC LIMIT 1;
        IF v_lookup_inst IS NOT NULL THEN
            SELECT COALESCE((public.fn_get_lookup_by_code(v_lookup_inst, 'CONTACT_ENQUIRY_CATEGORY', FALSE) -> 'values'), '[]'::jsonb) INTO v_categories;
            SELECT COALESCE((public.fn_get_lookup_by_code(v_lookup_inst, 'COUNTRY_DIAL_CODE', FALSE) -> 'values'), '[]'::jsonb) INTO v_dial_codes;
            SELECT COALESCE((public.fn_get_lookup_by_code(v_lookup_inst, 'CONTACT_SOURCE_CHANNEL', FALSE) -> 'values'), '[]'::jsonb) INTO v_channels;
            SELECT COALESCE((public.fn_get_standard_departments(v_lookup_inst) -> 'data'), '[]'::jsonb) INTO v_departments;
        END IF;

        v_campuses := jsonb_build_array(
            jsonb_build_object(
                'id', v_partner_id,
                'name', COALESCE(NULLIF(BTRIM(v_pw_cc ->> 'office_name'), ''), v_p_name || ' — Head Office'),
                'code', COALESCE(NULLIF(BTRIM(v_partner.partner_code), ''), 'HQ'),
                'address', v_p_addr,
                'city', COALESCE(NULLIF(BTRIM(v_pw_cc ->> 'city'), ''), v_partner.city, ''),
                'state', COALESCE(NULLIF(BTRIM(v_pw_cc ->> 'state'), ''), v_partner.state, ''),
                'country', COALESCE(NULLIF(BTRIM(v_pw_cc ->> 'country'), ''), v_partner.country, 'India'),
                'postal_code', COALESCE(NULLIF(BTRIM(v_pw_cc ->> 'postal_code'), ''), v_partner.pincode, ''),
                'status', 'ACTIVE',
                'metadata', jsonb_build_object('support_hours', COALESCE(NULLIF(BTRIM(v_pw_cc ->> 'support_hours'), ''), 'Mon - Sat: 9:00 AM - 6:00 PM'))
            )
        );

        RETURN jsonb_build_object(
            'success', TRUE,
            'is_partner', TRUE,
            'partner_id', v_partner_id,
            'institute_id', NULL,
            'institution', jsonb_build_object(
                'id', v_partner_id,
                'name', v_p_name,
                'email', v_p_email,
                'phone', v_p_phone,
                'address', v_p_addr,
                'logo_url', v_p_logo,
                'is_partner', TRUE
            ),
            'config', jsonb_strip_nulls(jsonb_build_object(
                'contact_email', NULLIF(v_p_email, ''),
                'contact_phone', NULLIF(v_p_phone, ''),
                'whatsapp_number', COALESCE(NULLIF(BTRIM(v_pw_cc ->> 'whatsapp_number'), ''), NULLIF(v_p_phone, '')),
                'contact_address', NULLIF(v_p_addr, ''),
                'support_hours', COALESCE(NULLIF(BTRIM(v_pw_cc ->> 'support_hours'), ''), 'Mon - Sat: 9:00 AM - 6:00 PM'),
                'hero_subtitle', NULLIF(BTRIM(v_pw_cc ->> 'hero_subtitle'), ''),
                'live_chat_info', NULLIF(BTRIM(v_pw_cc ->> 'live_chat_info'), ''),
                'live_chat_enabled', TRUE
            )),
            'categories', v_categories,
            'dial_codes', v_dial_codes,
            'channels', v_channels,
            'departments', v_departments,
            'campuses', v_campuses,
            'department_mappings', '[]'::jsonb
        );
    END IF;

    -- Institute Metadata Resolution
    IF v_institute_id IS NULL THEN
        SELECT id INTO v_institute_id FROM public.institutes ORDER BY created_at ASC LIMIT 1;
    END IF;

    SELECT id, name, address, phone, owner_email, institute_email, logo_url
    INTO v_institute
    FROM public.institutes
    WHERE id = v_institute_id
    LIMIT 1;

    SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
    INTO v_cfg
    FROM public.contact_page_configs
    WHERE institute_id = v_institute_id
    LIMIT 1;

    SELECT COALESCE((public.fn_get_lookup_by_code(v_institute_id, 'CONTACT_ENQUIRY_CATEGORY', FALSE)->'values'), '[]'::jsonb) INTO v_categories;
    SELECT COALESCE((public.fn_get_lookup_by_code(v_institute_id, 'COUNTRY_DIAL_CODE', FALSE)->'values'), '[]'::jsonb) INTO v_dial_codes;
    SELECT COALESCE((public.fn_get_lookup_by_code(v_institute_id, 'CONTACT_SOURCE_CHANNEL', FALSE)->'values'), '[]'::jsonb) INTO v_channels;
    SELECT COALESCE((public.fn_get_standard_departments(v_institute_id)->'data'), '[]'::jsonb) INTO v_departments;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', c.id,
            'name', c.name,
            'code', c.code,
            'address', c.address,
            'city', c.city,
            'state', c.state,
            'country', c.country,
            'postal_code', c.postal_code,
            'status', c.status,
            'metadata', c.metadata
        ) ORDER BY c.created_at ASC
    ), '[]'::jsonb)
    INTO v_campuses
    FROM public.campuses c
    WHERE c.institute_id = v_institute_id
      AND c.deleted_at IS NULL
      AND UPPER(c.status) = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'category_code', dm.category_code,
            'department_code', dm.department_code,
            'subject_label', dm.subject_label,
            'description', dm.description,
            'team_name', dm.team_name,
            'default_priority', dm.default_priority
        ) ORDER BY dm.sort_order ASC, dm.created_at ASC
    ), '[]'::jsonb)
    INTO v_dept_mappings
    FROM public.contact_department_mappings dm
    WHERE dm.institute_id = v_institute_id AND dm.is_active = TRUE;

    RETURN jsonb_build_object(
        'success', TRUE,
        'is_partner', FALSE,
        'institute_id', v_institute_id,
        'institution', jsonb_build_object(
            'id', v_institute.id,
            'name', COALESCE(v_institute.name, 'Institute Portal'),
            'email', COALESCE(NULLIF(v_cfg->>'contact_email', ''), v_institute.institute_email, v_institute.owner_email),
            'phone', COALESCE(NULLIF(v_cfg->>'contact_phone', ''), v_institute.phone),
            'address', COALESCE(NULLIF(v_cfg->>'contact_address', ''), v_institute.address),
            'logo_url', v_institute.logo_url
        ),
        'config', COALESCE(v_cfg, '{}'::jsonb),
        'categories', v_categories,
        'dial_codes', v_dial_codes,
        'channels', v_channels,
        'departments', v_departments,
        'campuses', v_campuses,
        'department_mappings', v_dept_mappings
    );
END;
$$;

-- Update fn_contact_submit_enquiry to support partner_id without FK violation
CREATE OR REPLACE FUNCTION public.fn_contact_submit_enquiry(p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_partner_id UUID := NULLIF(p_payload->>'partner_id', '')::UUID;
    v_institute_id UUID := NULLIF(p_payload->>'institute_id', '')::UUID;
    v_campus_id UUID := NULLIF(p_payload->>'campus_id', '')::UUID;
    v_full_name TEXT := TRIM(COALESCE(p_payload->>'full_name', ''));
    v_email TEXT := LOWER(TRIM(COALESCE(p_payload->>'email', '')));
    v_country_code TEXT := COALESCE(NULLIF(TRIM(p_payload->>'country_code'), ''), '+91');
    v_mobile_number TEXT := NULLIF(TRIM(COALESCE(p_payload->>'mobile_number', '')), '');
    v_category_code TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'category_code'), ''), 'GENERAL'));
    v_department_code TEXT := NULLIF(UPPER(TRIM(COALESCE(p_payload->>'department_code', ''))), '');
    v_subject TEXT := TRIM(COALESCE(p_payload->>'subject', ''));
    v_message TEXT := TRIM(COALESCE(p_payload->>'message', ''));
    v_form_type TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'form_type'), ''), v_category_code));
    v_source_channel TEXT := COALESCE(NULLIF(TRIM(p_payload->>'source_channel'), ''), 'Public Contact Form');
    v_language_code TEXT := COALESCE(NULLIF(TRIM(p_payload->>'language_code'), ''), 'en');
    v_visitor_ip TEXT := NULLIF(TRIM(COALESCE(p_payload->>'visitor_ip', '')), '');
    v_user_agent TEXT := NULLIF(TRIM(COALESCE(p_payload->>'user_agent', '')), '');
    v_consent BOOLEAN := COALESCE((p_payload->>'consent_accepted')::BOOLEAN, TRUE);
    v_cfg JSONB := '{}'::jsonb;
    v_pw_cfg JSONB := '{}'::jsonb;
    v_dup_window INTEGER := 5;
    v_existing_dup RECORD;
    v_status TEXT := 'New';
    v_priority TEXT := 'Medium';
    v_assigned_to UUID := NULL;
    v_assigned_team TEXT := NULL;
    v_mapping RECORD;
    v_rule RECORD;
    v_sla RECORD;
    v_now TIMESTAMPTZ := NOW();
    v_first_due TIMESTAMPTZ;
    v_res_due TIMESTAMPTZ;
    v_ref TEXT;
    v_query_id UUID;
    v_msg_id UUID;
    v_cat_label TEXT;
BEGIN
    IF v_partner_id IS NULL AND v_institute_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.institutes WHERE id = v_institute_id AND deleted_at IS NULL)
           AND EXISTS (SELECT 1 FROM public.federated_partners WHERE id = v_institute_id AND deleted_at IS NULL) THEN
            v_partner_id := v_institute_id;
            v_institute_id := NULL;
        END IF;
    END IF;

    IF v_partner_id IS NOT NULL THEN
        -- Partner campus ID in UI is partner's HQ ID (not in campuses table)
        IF v_campus_id = v_partner_id OR NOT EXISTS (SELECT 1 FROM public.campuses WHERE id = v_campus_id) THEN
            v_campus_id := NULL;
        END IF;
        v_institute_id := NULL;
    ELSIF v_institute_id IS NULL THEN
        SELECT id INTO v_institute_id FROM public.institutes ORDER BY created_at ASC LIMIT 1;
    END IF;

    IF v_full_name = '' OR v_email = '' OR v_subject = '' OR v_message = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Full name, email, subject, and message are required.');
    END IF;

    IF v_partner_id IS NOT NULL THEN
        v_pw_cfg := public.fn_get_public_website_config('partner', v_partner_id);
        v_cfg := jsonb_build_object(
            'contact_email', v_pw_cfg -> 'contact_config' ->> 'email',
            'contact_phone', v_pw_cfg -> 'contact_config' ->> 'phone',
            'support_hours', COALESCE(v_pw_cfg -> 'contact_config' ->> 'support_hours', 'Mon - Sat: 9:00 AM - 6:00 PM'),
            'default_status', 'New',
            'default_priority', 'Medium',
            'auto_ack_enabled', TRUE
        );
    ELSE
        SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
        INTO v_cfg
        FROM public.contact_page_configs
        WHERE institute_id = v_institute_id
        LIMIT 1;
    END IF;

    v_dup_window := GREATEST(COALESCE((v_cfg->>'duplicate_window_minutes')::INTEGER, 5), 1);
    v_status := COALESCE(NULLIF(v_cfg->>'default_status', ''), 'New');
    v_priority := COALESCE(NULLIF(v_cfg->>'default_priority', ''), 'Medium');

    IF NOT COALESCE((p_payload->>'allow_duplicate')::BOOLEAN, FALSE) THEN
        SELECT id, reference_number, status, created_at
        INTO v_existing_dup
        FROM public.contact_queries
        WHERE ((v_partner_id IS NOT NULL AND partner_id = v_partner_id) OR (v_partner_id IS NULL AND institute_id = v_institute_id))
          AND LOWER(email) = v_email
          AND created_at >= (v_now - make_interval(mins => v_dup_window))
          AND (
              LOWER(TRIM(subject)) = LOWER(v_subject)
              OR LOWER(TRIM(message)) = LOWER(v_message)
          )
        ORDER BY created_at DESC
        LIMIT 1;

        IF v_existing_dup.id IS NOT NULL THEN
            RETURN jsonb_build_object(
                'success', FALSE,
                'is_duplicate', TRUE,
                'existing_reference', v_existing_dup.reference_number,
                'existing_id', v_existing_dup.id,
                'error', 'A matching enquiry (' || v_existing_dup.reference_number || ') was already submitted recently.'
            );
        END IF;
    END IF;

    IF v_institute_id IS NOT NULL THEN
        SELECT * INTO v_mapping
        FROM public.contact_department_mappings
        WHERE institute_id = v_institute_id AND is_active = TRUE AND category_code = v_category_code
        ORDER BY sort_order ASC LIMIT 1;

        IF v_mapping.id IS NOT NULL THEN
            v_department_code := COALESCE(v_department_code, v_mapping.department_code);
            v_priority := COALESCE(NULLIF(p_payload->>'priority', ''), v_mapping.default_priority, v_priority);
            v_assigned_team := COALESCE(v_mapping.team_name, v_assigned_team);
            IF v_mapping.auto_assign_mode IN ('DEPARTMENT_HEAD', 'SPECIFIC_STAFF') THEN
                v_assigned_to := v_mapping.head_profile_id;
            ELSIF v_mapping.auto_assign_mode = 'LEAST_LOADED' THEN
                SELECT p.id INTO v_assigned_to
                FROM public.profiles p
                LEFT JOIN (
                    SELECT assigned_to, COUNT(*) AS open_cnt
                    FROM public.contact_queries
                    WHERE institute_id = v_institute_id AND status NOT IN ('Resolved', 'Closed', 'Spam')
                    GROUP BY assigned_to
                ) q ON q.assigned_to = p.id
                WHERE p.institute_id = v_institute_id
                  AND LOWER(p.role) IN ('admin', 'super_admin', 'staff', 'director', 'principal')
                  AND COALESCE(p.status, 'Active') IN ('Active', 'ACTIVE', 'active')
                ORDER BY COALESCE(q.open_cnt, 0) ASC, p.created_at ASC
                LIMIT 1;
            END IF;
        END IF;
    END IF;

    v_department_code := COALESCE(v_department_code, 'GENERAL');

    IF v_institute_id IS NOT NULL THEN
        FOR v_rule IN
            SELECT * FROM public.contact_automation_rules
            WHERE institute_id = v_institute_id AND trigger_event = 'ON_ENQUIRY_SUBMITTED' AND is_active = TRUE
            ORDER BY execution_order ASC, created_at ASC
        LOOP
            IF (v_rule.condition_json->>'category_code' IS NULL OR UPPER(v_rule.condition_json->>'category_code') = v_category_code)
               AND (v_rule.condition_json->>'department_code' IS NULL OR UPPER(v_rule.condition_json->>'department_code') = v_department_code)
               AND (v_rule.condition_json->>'keyword' IS NULL OR (v_subject || ' ' || v_message) ILIKE ('%' || (v_rule.condition_json->>'keyword') || '%'))
            THEN
                IF NULLIF(v_rule.action_json->>'set_priority', '') IS NOT NULL AND NULLIF(p_payload->>'priority', '') IS NULL THEN
                    v_priority := v_rule.action_json->>'set_priority';
                END IF;
                IF NULLIF(v_rule.action_json->>'set_team', '') IS NOT NULL THEN
                    v_assigned_team := v_rule.action_json->>'set_team';
                END IF;
                IF NULLIF(v_rule.action_json->>'set_department_code', '') IS NOT NULL THEN
                    v_department_code := UPPER(v_rule.action_json->>'set_department_code');
                END IF;
                IF NULLIF(v_rule.action_json->>'assign_to', '') IS NOT NULL THEN
                    v_assigned_to := (v_rule.action_json->>'assign_to')::UUID;
                END IF;
            END IF;
        END LOOP;
    END IF;

    IF v_assigned_to IS NOT NULL AND v_status IN ('New', 'Pending') THEN
        v_status := 'Assigned';
    END IF;

    IF v_institute_id IS NOT NULL THEN
        SELECT * INTO v_sla
        FROM public.contact_sla_policies
        WHERE institute_id = v_institute_id AND is_active = TRUE
          AND (campus_id IS NULL OR campus_id = v_campus_id)
          AND (category_code IS NULL OR UPPER(category_code) = v_category_code)
          AND (department_code IS NULL OR UPPER(department_code) = v_department_code)
          AND (priority IS NULL OR LOWER(priority) = LOWER(v_priority))
        ORDER BY
            (CASE WHEN campus_id IS NOT NULL THEN 1 ELSE 0 END) DESC,
            (CASE WHEN category_code IS NOT NULL THEN 1 ELSE 0 END) DESC,
            (CASE WHEN department_code IS NOT NULL THEN 1 ELSE 0 END) DESC,
            (CASE WHEN priority IS NOT NULL THEN 1 ELSE 0 END) DESC,
            is_default DESC, created_at DESC
        LIMIT 1;
    END IF;

    IF v_sla.id IS NOT NULL THEN
        v_first_due := public.fn_contact_add_business_minutes(
            v_now, v_sla.first_response_minutes, v_sla.working_hours_only,
            v_sla.working_days, v_sla.work_start_time, v_sla.work_end_time, v_sla.timezone, v_sla.holidays
        );
        v_res_due := public.fn_contact_add_business_minutes(
            v_now, v_sla.resolution_minutes, v_sla.working_hours_only,
            v_sla.working_days, v_sla.work_start_time, v_sla.work_end_time, v_sla.timezone, v_sla.holidays
        );
    ELSE
        v_first_due := v_now + INTERVAL '24 hours';
        v_res_due := v_now + INTERVAL '48 hours';
    END IF;

    IF v_partner_id IS NOT NULL THEN
        v_ref := 'PRT-' || to_char(v_now, 'YYYYMMDD') || '-' || upper(substr(md5(gen_random_uuid()::text), 1, 6));
    ELSE
        v_ref := public.fn_contact_generate_reference(v_institute_id);
    END IF;

    INSERT INTO public.contact_queries (
        institute_id, partner_id, campus_id, reference_number, full_name, email, country_code, mobile_number,
        category_code, department_code, form_type, subject, message, status, priority, source_channel,
        assigned_to, assigned_team, assigned_at, first_response_due_at, resolution_due_at,
        sla_status, visitor_ip, user_agent, language_code, consent_accepted, last_activity_at, metadata
    ) VALUES (
        v_institute_id, v_partner_id, v_campus_id, v_ref, v_full_name, v_email, v_country_code, v_mobile_number,
        v_category_code, v_department_code, v_form_type, v_subject, v_message, v_status, v_priority, v_source_channel,
        v_assigned_to, v_assigned_team, CASE WHEN v_assigned_to IS NOT NULL THEN v_now ELSE NULL END,
        v_first_due, v_res_due, 'On Track', v_visitor_ip, v_user_agent, v_language_code, v_consent,
        v_now, COALESCE(p_payload->'metadata', '{}'::jsonb)
    )
    RETURNING id INTO v_query_id;

    INSERT INTO public.contact_enquiry_messages (
        query_id, institute_id, partner_id, entry_type, is_internal, sender_type, sender_name, sender_email,
        subject, body_text, delivery_status, created_at
    ) VALUES (
        v_query_id, v_institute_id, v_partner_id, 'VISITOR_SUBMISSION', FALSE, 'VISITOR', v_full_name, v_email,
        v_subject, v_message, 'RECEIVED', v_now
    )
    RETURNING id INTO v_msg_id;

    IF v_assigned_to IS NOT NULL OR v_assigned_team IS NOT NULL THEN
        INSERT INTO public.contact_assignment_history (
            query_id, institute_id, partner_id, new_assigned_to, new_team, new_department, reason
        ) VALUES (
            v_query_id, v_institute_id, v_partner_id, v_assigned_to, v_assigned_team, v_department_code, 'Automatic intake routing'
        );
    END IF;

    IF v_institute_id IS NOT NULL THEN
        SELECT value_name INTO v_cat_label
        FROM public.lookup_values lv
        JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
        WHERE lk.institute_id = v_institute_id AND lk.key_code = 'CONTACT_ENQUIRY_CATEGORY' AND UPPER(lv.value_code) = v_category_code
        LIMIT 1;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'query_id', v_query_id,
        'message_id', v_msg_id,
        'institute_id', v_institute_id,
        'partner_id', v_partner_id,
        'reference_number', v_ref,
        'status', v_status,
        'priority', v_priority,
        'category_code', v_category_code,
        'category_label', COALESCE(v_cat_label, v_category_code),
        'department_code', v_department_code,
        'assigned_to', v_assigned_to,
        'assigned_team', v_assigned_team,
        'first_response_due_at', v_first_due,
        'resolution_due_at', v_res_due,
        'auto_ack_enabled', COALESCE((v_cfg->>'auto_ack_enabled')::BOOLEAN, TRUE),
        'auto_ack_template_code', COALESCE(NULLIF(v_cfg->>'auto_ack_template_code', ''), 'CONTACT_AUTO_ACK'),
        'support_email', v_cfg->>'contact_email',
        'support_phone', v_cfg->>'contact_phone',
        'support_hours', v_cfg->>'support_hours',
        'created_at', v_now
    );
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. Partner-Aware Live Chat Public Bootstrap & Conversation Starter SPs
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.fn_lc_get_public_bootstrap(UUID, TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.fn_lc_get_public_bootstrap(
    p_institute_id UUID DEFAULT NULL,
    p_session_token TEXT DEFAULT NULL,
    p_source_page TEXT DEFAULT '/',
    p_partner_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_partner_id UUID := p_partner_id;
    v_institute_id UUID := p_institute_id;
    v_partner public.federated_partners%ROWTYPE;
    v_pw_cfg JSONB := '{}'::jsonb;
    v_institute RECORD;
    v_cfg JSONB := '{}'::jsonb;
    v_sys RECORD;
    v_visitor RECORD;
    v_visitor_json JSONB := NULL;
    v_convs JSONB := '[]'::jsonb;
    v_cats JSONB := '[]'::jsonb;
    v_lookup_inst UUID;
    v_online_agents INTEGER := 0;
    v_p_name TEXT;
    v_p_email TEXT;
    v_p_phone TEXT;
    v_p_logo TEXT;
BEGIN
    IF v_partner_id IS NULL AND v_institute_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.institutes WHERE id = v_institute_id AND deleted_at IS NULL)
           AND EXISTS (SELECT 1 FROM public.federated_partners WHERE id = v_institute_id AND deleted_at IS NULL) THEN
            v_partner_id := v_institute_id;
            v_institute_id := NULL;
        END IF;
    END IF;

    IF v_partner_id IS NOT NULL THEN
        SELECT * INTO v_partner FROM public.federated_partners WHERE id = v_partner_id AND deleted_at IS NULL LIMIT 1;
        v_pw_cfg := public.fn_get_public_website_config('partner', v_partner_id);
        v_p_name := COALESCE(NULLIF(BTRIM(v_pw_cfg ->> 'brand_name'), ''), NULLIF(BTRIM(v_partner.company_name), ''), 'Partner Portal');
        v_p_email := COALESCE(NULLIF(BTRIM(v_pw_cfg -> 'contact_config' ->> 'email'), ''), NULLIF(BTRIM(v_partner.support_email), ''), NULLIF(BTRIM(v_partner.owner_email), ''), '');
        v_p_phone := COALESCE(NULLIF(BTRIM(v_pw_cfg -> 'contact_config' ->> 'phone'), ''), NULLIF(BTRIM(v_partner.support_phone), ''), NULLIF(BTRIM(v_partner.owner_phone), ''), '');
        v_p_logo := COALESCE(NULLIF(BTRIM(v_pw_cfg ->> 'logo_url'), ''), NULLIF(BTRIM(v_partner.branding ->> 'logo_url'), ''));

        SELECT id INTO v_lookup_inst FROM public.institutes ORDER BY created_at ASC LIMIT 1;
        IF v_lookup_inst IS NOT NULL THEN
            SELECT COALESCE((public.fn_get_lookup_by_code(v_lookup_inst, 'CONTACT_ENQUIRY_CATEGORY', FALSE)->'values'), '[]'::jsonb) INTO v_cats;
        END IF;

        IF NULLIF(TRIM(COALESCE(p_session_token, '')), '') IS NOT NULL THEN
            SELECT * INTO v_visitor
            FROM public.live_chat_visitors
            WHERE session_token = TRIM(p_session_token) AND partner_id = v_partner_id
            LIMIT 1;
            IF v_visitor.id IS NOT NULL THEN
                UPDATE public.live_chat_visitors
                SET is_online = TRUE,
                    current_page = COALESCE(NULLIF(TRIM(p_source_page), ''), current_page),
                    last_seen_at = NOW(), updated_at = NOW()
                WHERE id = v_visitor.id;

                SELECT COALESCE(jsonb_agg(jsonb_build_object(
                    'id', c.id, 'reference_number', c.reference_number, 'mode', c.mode,
                    'status', c.status, 'handover_status', c.handover_status, 'category_code', c.category_code,
                    'last_message_preview', c.last_message_preview, 'last_activity_at', c.last_activity_at,
                    'unread_visitor_count', c.unread_visitor_count, 'created_at', c.created_at
                ) ORDER BY c.last_activity_at DESC), '[]'::jsonb)
                INTO v_convs
                FROM public.live_chat_conversations c WHERE c.visitor_id = v_visitor.id;

                v_visitor_json := jsonb_build_object(
                    'id', v_visitor.id, 'anonymous_code', v_visitor.anonymous_code,
                    'full_name', v_visitor.full_name, 'email', v_visitor.email,
                    'mobile_number', v_visitor.mobile_number, 'is_blocked', v_visitor.is_blocked
                );
            END IF;
        END IF;

        RETURN jsonb_build_object(
            'success', TRUE,
            'is_partner', TRUE,
            'partner_id', v_partner_id,
            'institute_id', NULL,
            'institution', jsonb_build_object(
                'id', v_partner_id,
                'name', v_p_name,
                'logo_url', v_p_logo,
                'support_email', v_p_email,
                'support_phone', v_p_phone
            ),
            'config', jsonb_build_object(
                'widget', jsonb_build_object(
                    'enabled', TRUE,
                    'title', v_p_name || ' Support',
                    'subtitle', 'Ask about onboarding, modules, billing or portal help',
                    'welcome_message', 'Hi there! Welcome to ' || v_p_name || '. How can we help you today?',
                    'primary_color', COALESCE(NULLIF(BTRIM(v_pw_cfg ->> 'primary_color'), ''), '#4F46E5')
                ),
                'ai', jsonb_build_object(
                    'enabled', TRUE,
                    'assistant_name', v_p_name || ' Assistant',
                    'show_feedback_buttons', TRUE
                ),
                'operations', jsonb_build_object(
                    'support_available', FALSE,
                    'live_chat_online', FALSE,
                    'online_agents_count', 0
                )
            ),
            'visitor', v_visitor_json,
            'previous_conversations', v_convs,
            'categories', v_cats
        );
    END IF;

    IF v_institute_id IS NULL THEN
        SELECT id INTO v_institute_id FROM public.institutes ORDER BY created_at ASC LIMIT 1;
    END IF;

    SELECT id, name, logo_url, phone, owner_email INTO v_institute FROM public.institutes WHERE id = v_institute_id LIMIT 1;
    SELECT contact_email, contact_phone INTO v_sys FROM public.system_configurations WHERE institute_id = v_institute_id LIMIT 1;

    SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
    INTO v_cfg FROM public.live_chat_configs WHERE institute_id = v_institute_id LIMIT 1;

    SELECT COUNT(*) INTO v_online_agents
    FROM public.live_chat_agent_profiles
    WHERE institute_id = v_institute_id AND is_enabled = TRUE AND availability = 'Available';

    SELECT COALESCE((public.fn_get_lookup_by_code(v_institute_id, 'CONTACT_ENQUIRY_CATEGORY', FALSE)->'values'), '[]'::jsonb)
    INTO v_cats;

    IF NULLIF(TRIM(COALESCE(p_session_token, '')), '') IS NOT NULL THEN
        SELECT * INTO v_visitor
        FROM public.live_chat_visitors
        WHERE session_token = TRIM(p_session_token) AND institute_id = v_institute_id LIMIT 1;

        IF v_visitor.id IS NOT NULL THEN
            UPDATE public.live_chat_visitors
            SET is_online = TRUE,
                current_page = COALESCE(NULLIF(TRIM(p_source_page), ''), current_page),
                last_seen_at = NOW(), updated_at = NOW()
            WHERE id = v_visitor.id;

            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'id', c.id, 'reference_number', c.reference_number, 'mode', c.mode,
                'status', c.status, 'handover_status', c.handover_status, 'category_code', c.category_code,
                'last_message_preview', c.last_message_preview, 'last_activity_at', c.last_activity_at,
                'unread_visitor_count', c.unread_visitor_count, 'created_at', c.created_at
            ) ORDER BY c.last_activity_at DESC), '[]'::jsonb)
            INTO v_convs
            FROM public.live_chat_conversations c WHERE c.visitor_id = v_visitor.id;

            v_visitor_json := jsonb_build_object(
                'id', v_visitor.id, 'anonymous_code', v_visitor.anonymous_code,
                'full_name', v_visitor.full_name, 'email', v_visitor.email,
                'mobile_number', v_visitor.mobile_number, 'is_blocked', v_visitor.is_blocked
            );
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'is_partner', FALSE,
        'institute_id', v_institute_id,
        'institution', jsonb_build_object(
            'id', v_institute.id,
            'name', COALESCE(v_institute.name, 'Institute Portal'),
            'logo_url', v_institute.logo_url,
            'support_email', COALESCE(v_sys.contact_email, v_institute.owner_email, ''),
            'support_phone', COALESCE(v_sys.contact_phone, v_institute.phone, '')
        ),
        'config', jsonb_build_object(
            'widget', COALESCE(v_cfg->'widget', '{}'::jsonb),
            'ai', jsonb_build_object(
                'enabled', COALESCE((v_cfg->'ai'->>'enabled')::BOOLEAN, TRUE),
                'assistant_name', COALESCE(NULLIF(v_cfg->'ai'->>'assistant_name', ''), COALESCE(v_institute.name, 'Portal') || ' Assistant'),
                'show_feedback_buttons', COALESCE((v_cfg->'ai'->>'show_feedback_buttons')::BOOLEAN, TRUE)
            ),
            'operations', COALESCE(v_cfg->'operations', '{}'::jsonb) || jsonb_build_object(
                'online_agents_count', v_online_agents
            )
        ),
        'visitor', v_visitor_json,
        'previous_conversations', v_convs,
        'categories', v_cats
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_start_or_resume_conversation(p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_partner_id UUID := NULLIF(p_payload->>'partner_id', '')::UUID;
    v_institute_id UUID := NULLIF(p_payload->>'institute_id', '')::UUID;
    v_session_token TEXT := TRIM(COALESCE(p_payload->>'session_token', ''));
    v_conv_id UUID := NULLIF(p_payload->>'conversation_id', '')::UUID;
    v_mode TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'mode'), ''), 'HYBRID'));
    v_category_code TEXT := UPPER(COALESCE(NULLIF(TRIM(p_payload->>'category_code'), ''), 'GENERAL'));
    v_source_page TEXT := COALESCE(NULLIF(TRIM(p_payload->>'source_page'), ''), '/');
    v_visitor RECORD;
    v_conv RECORD;
    v_has_conv BOOLEAN := FALSE;
    v_cfg JSONB := '{}'::jsonb;
    v_pw_cfg JSONB := '{}'::jsonb;
    v_ref TEXT;
    v_messages JSONB := '[]'::jsonb;
    v_welcome TEXT;
    v_assistant_name TEXT := 'Support Assistant';
BEGIN
    IF v_partner_id IS NULL AND v_institute_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.institutes WHERE id = v_institute_id AND deleted_at IS NULL)
           AND EXISTS (SELECT 1 FROM public.federated_partners WHERE id = v_institute_id AND deleted_at IS NULL) THEN
            v_partner_id := v_institute_id;
            v_institute_id := NULL;
        END IF;
    END IF;

    IF v_partner_id IS NOT NULL THEN
        v_institute_id := NULL;
        v_pw_cfg := public.fn_get_public_website_config('partner', v_partner_id);
        v_assistant_name := COALESCE(NULLIF(BTRIM(v_pw_cfg ->> 'brand_name'), ''), 'Partner Portal') || ' Assistant';
        v_welcome := 'Hi there! Welcome to ' || COALESCE(NULLIF(BTRIM(v_pw_cfg ->> 'brand_name'), ''), 'our portal') || '. How can I help you today?';
    ELSIF v_institute_id IS NULL THEN
        SELECT id INTO v_institute_id FROM public.institutes ORDER BY created_at ASC LIMIT 1;
    END IF;

    IF v_session_token = '' THEN
        v_session_token := encode(gen_random_bytes(24), 'hex');
    END IF;

    SELECT * INTO v_visitor FROM public.live_chat_visitors WHERE session_token = v_session_token LIMIT 1;

    IF v_visitor.id IS NULL THEN
        INSERT INTO public.live_chat_visitors (
            institute_id, partner_id, session_token, anonymous_code, full_name, email, mobile_number, country,
            visitor_type, current_page, entry_page, user_agent, device_type
        ) VALUES (
            v_institute_id, v_partner_id, v_session_token,
            'VIS-' || upper(substr(encode(gen_random_bytes(3), 'hex'), 1, 6)),
            NULLIF(TRIM(p_payload->>'full_name'), ''),
            NULLIF(LOWER(TRIM(p_payload->>'email')), ''),
            NULLIF(TRIM(p_payload->>'mobile_number'), ''),
            NULLIF(TRIM(p_payload->>'country'), ''),
            CASE WHEN NULLIF(TRIM(p_payload->>'email'), '') IS NOT NULL THEN 'Identified' ELSE 'Anonymous' END,
            v_source_page, v_source_page,
            p_payload->>'user_agent', p_payload->>'device_type'
        )
        RETURNING * INTO v_visitor;
    ELSE
        IF v_visitor.is_blocked THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Chat access is restricted for this session.');
        END IF;

        UPDATE public.live_chat_visitors
        SET
            full_name = COALESCE(NULLIF(TRIM(p_payload->>'full_name'), ''), full_name),
            email = COALESCE(NULLIF(LOWER(TRIM(p_payload->>'email')), ''), email),
            mobile_number = COALESCE(NULLIF(TRIM(p_payload->>'mobile_number'), ''), mobile_number),
            country = COALESCE(NULLIF(TRIM(p_payload->>'country'), ''), country),
            visitor_type = CASE WHEN COALESCE(NULLIF(TRIM(p_payload->>'email'), ''), email) IS NOT NULL THEN 'Identified' ELSE visitor_type END,
            current_page = v_source_page,
            is_online = TRUE,
            last_seen_at = NOW(),
            updated_at = NOW()
        WHERE id = v_visitor.id
        RETURNING * INTO v_visitor;
    END IF;

    IF v_conv_id IS NOT NULL THEN
        SELECT * INTO v_conv FROM public.live_chat_conversations WHERE id = v_conv_id AND visitor_id = v_visitor.id LIMIT 1;
        IF FOUND THEN v_has_conv := TRUE; END IF;
    END IF;

    IF NOT v_has_conv AND COALESCE((p_payload->>'force_new')::BOOLEAN, FALSE) = FALSE THEN
        SELECT * INTO v_conv
        FROM public.live_chat_conversations
        WHERE visitor_id = v_visitor.id AND status NOT IN ('Resolved', 'Closed')
        ORDER BY last_activity_at DESC LIMIT 1;
        IF FOUND THEN v_has_conv := TRUE; END IF;
    END IF;

    IF NOT v_has_conv THEN
        v_ref := public.fn_lc_generate_reference();
        INSERT INTO public.live_chat_conversations (
            institute_id, partner_id, visitor_id, reference_number, mode, status, handover_status,
            category_code, source_page, ai_handled, agent_handled, sla_due_at, last_activity_at
        ) VALUES (
            v_institute_id, v_partner_id, v_visitor.id, v_ref, v_mode, 'Open',
            CASE WHEN v_mode = 'LIVE_AGENT' THEN 'CONNECTING' ELSE 'AI_ACTIVE' END,
            v_category_code, v_source_page, (v_mode <> 'LIVE_AGENT'), FALSE,
            NOW() + INTERVAL '15 minutes', NOW()
        )
        RETURNING * INTO v_conv;

        IF v_partner_id IS NULL AND v_institute_id IS NOT NULL THEN
            SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
            INTO v_cfg FROM public.live_chat_configs WHERE institute_id = v_institute_id LIMIT 1;
            v_assistant_name := COALESCE(NULLIF(v_cfg->'ai'->>'assistant_name', ''), 'Virtual Assistant');
            v_welcome := COALESCE(v_cfg->'widget'->>'welcome_message', 'Hi there! How can I help you today?');
        END IF;

        INSERT INTO public.live_chat_messages (
            conversation_id, institute_id, partner_id, sender_type, is_internal, sender_name, body_text, quick_actions
        ) VALUES (
            v_conv.id, v_institute_id, v_partner_id, 'AI', FALSE,
            v_assistant_name,
            v_welcome,
            COALESCE(v_cfg->'widget'->'quick_topics', '[]'::jsonb)
        );
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', m.id, 'sender_type', m.sender_type,
            'sender_name', CASE
                WHEN m.sender_type IN ('AGENT', 'STAFF') THEN COALESCE(NULLIF(TRIM(p.full_name), ''), CASE WHEN m.sender_name LIKE '%@%' THEN 'Support Agent' ELSE NULLIF(TRIM(m.sender_name), '') END, 'Support Agent')
                ELSE m.sender_name
            END,
            'body_text', m.body_text, 'body_html', m.body_html,
            'attachments', m.attachments, 'quick_actions', m.quick_actions,
            'knowledge_sources', m.knowledge_sources, 'feedback', m.feedback,
            'created_at', m.created_at
        ) ORDER BY m.created_at ASC
    ), '[]'::jsonb)
    INTO v_messages
    FROM public.live_chat_messages m
    LEFT JOIN public.profiles p ON p.id = m.sender_agent_id
    WHERE m.conversation_id = v_conv.id AND m.is_internal = FALSE;

    RETURN jsonb_build_object(
        'success', TRUE,
        'session_token', v_session_token,
        'visitor', jsonb_build_object(
            'id', v_visitor.id, 'anonymous_code', v_visitor.anonymous_code,
            'full_name', v_visitor.full_name, 'email', v_visitor.email,
            'mobile_number', v_visitor.mobile_number
        ),
        'conversation', jsonb_build_object(
            'id', v_conv.id,
            'institute_id', v_conv.institute_id,
            'partner_id', v_conv.partner_id,
            'reference_number', v_conv.reference_number,
            'mode', v_conv.mode, 'status', v_conv.status,
            'handover_status', v_conv.handover_status,
            'category_code', v_conv.category_code,
            'assigned_agent_id', v_conv.assigned_agent_id,
            'created_at', v_conv.created_at
        ),
        'messages', v_messages
    );
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. Dynamic Public Modules Catalog Stored Procedure (/api/public/modules)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_public_get_modules_catalog(
    p_scope_type TEXT DEFAULT 'global',
    p_scope_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cfg JSONB;
    v_modules JSONB := '[]'::jsonb;
    v_categories JSONB := '[]'::jsonb;
BEGIN
    v_cfg := public.fn_get_public_website_config(p_scope_type, p_scope_id);

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', m.id,
            'name', m.name,
            'description', COALESCE(NULLIF(BTRIM(m.description), ''), 'Enterprise-ready module integrated across web, mobile, and analytics workflows.'),
            'icon', COALESCE(NULLIF(BTRIM(m.icon), ''), 'extension'),
            'category', COALESCE(NULLIF(BTRIM(m.category), ''), 'Core'),
            'type', COALESCE(NULLIF(BTRIM(m.type), ''), 'Core'),
            'version', COALESCE(NULLIF(BTRIM(m.version), ''), 'v1.0.0'),
            'screens', COALESCE(m.screens, '[]'::jsonb),
            'screens_count', CASE WHEN jsonb_typeof(m.screens) = 'array' THEN jsonb_array_length(m.screens) ELSE 0 END,
            'is_enabled', m.is_enabled
        )
        ORDER BY
            CASE LOWER(COALESCE(m.category, ''))
                WHEN 'academic' THEN 1
                WHEN 'academics' THEN 1
                WHEN 'student' THEN 2
                WHEN 'finance' THEN 3
                WHEN 'administration' THEN 4
                WHEN 'campus' THEN 5
                WHEN 'communication' THEN 6
                ELSE 10
            END ASC,
            m.name ASC
    ), '[]'::jsonb)
    INTO v_modules
    FROM public.modules m
    WHERE COALESCE(m.is_enabled, TRUE) = TRUE;

    SELECT COALESCE(jsonb_agg(DISTINCT COALESCE(NULLIF(BTRIM(m.category), ''), 'Core')), '[]'::jsonb)
    INTO v_categories
    FROM public.modules m
    WHERE COALESCE(m.is_enabled, TRUE) = TRUE;

    RETURN jsonb_build_object(
        'success', TRUE,
        'scope_type', v_cfg ->> 'scope_type',
        'scope_id', v_cfg -> 'scope_id',
        'brand_name', v_cfg ->> 'brand_name',
        'brand_tagline', v_cfg ->> 'brand_tagline',
        'primary_color', v_cfg ->> 'primary_color',
        'secondary_color', v_cfg ->> 'secondary_color',
        'modules_config', COALESCE(v_cfg -> 'modules_config', '{}'::jsonb),
        'categories', v_categories,
        'db_modules', v_modules
    );
END;
$$;

ALTER TABLE IF EXISTS public.contact_enquiry_attachments
    ADD COLUMN IF NOT EXISTS partner_id UUID NULL;

CREATE OR REPLACE FUNCTION public.fn_lc_get_ai_chat_context(
    p_conversation_id UUID,
    p_institute_id UUID DEFAULT NULL,
    p_limit INTEGER DEFAULT 24
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_hist JSONB := '[]'::jsonb;
    v_sch RECORD;
    v_partner_id UUID;
    v_fp RECORD;
    v_pw RECORD;
BEGIN
    SELECT COALESCE(jsonb_agg(sub.row_obj ORDER BY sub.created_at ASC), '[]'::jsonb)
    INTO v_hist
    FROM (
        SELECT jsonb_build_object(
            'sender_type', m.sender_type,
            'body_text', m.body_text
        ) AS row_obj,
        m.created_at
        FROM public.live_chat_messages m
        WHERE m.conversation_id = p_conversation_id
          AND m.is_internal = FALSE
        ORDER BY m.created_at ASC
        LIMIT GREATEST(1, COALESCE(p_limit, 24))
    ) sub;

    IF p_institute_id IS NOT NULL THEN
        SELECT name, phone, owner_email INTO v_sch
        FROM public.institutes
        WHERE id = p_institute_id
        LIMIT 1;
    END IF;

    IF v_sch.name IS NULL THEN
        SELECT c.partner_id INTO v_partner_id
        FROM public.live_chat_conversations c
        WHERE c.id = p_conversation_id
        LIMIT 1;

        IF v_partner_id IS NOT NULL THEN
            SELECT fp.company_name,
                   COALESCE(NULLIF(BTRIM(fp.support_phone), ''), NULLIF(BTRIM(fp.owner_phone), '')) AS phone,
                   COALESCE(NULLIF(BTRIM(fp.support_email), ''), NULLIF(BTRIM(fp.owner_email), '')) AS owner_email
            INTO v_fp
            FROM public.federated_partners fp
            WHERE fp.id = v_partner_id
            LIMIT 1;

            SELECT brand_name, contact_config
            INTO v_pw
            FROM public.public_website_configs
            WHERE scope_type = 'partner' AND scope_id = v_partner_id
            LIMIT 1;

            RETURN jsonb_build_object(
                'history', v_hist,
                'institution', jsonb_build_object(
                    'name', COALESCE(NULLIF(BTRIM(v_pw.brand_name), ''), NULLIF(BTRIM(v_fp.company_name), ''), 'Partner Portal'),
                    'phone', COALESCE(NULLIF(BTRIM(v_pw.contact_config ->> 'phone'), ''), v_fp.phone, ''),
                    'owner_email', COALESCE(NULLIF(BTRIM(v_pw.contact_config ->> 'email'), ''), v_fp.owner_email, '')
                )
            );
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'history', v_hist,
        'institution', CASE
            WHEN v_sch.name IS NOT NULL THEN jsonb_build_object('name', v_sch.name, 'phone', v_sch.phone, 'owner_email', v_sch.owner_email)
            ELSE jsonb_build_object('name', 'Platform Portal')
        END
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_lc_get_availability_context(
    p_institute_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cfg JSONB := '{}'::jsonb;
    v_agents JSONB := '[]'::jsonb;
BEGIN
    IF p_institute_id IS NULL THEN
        RETURN jsonb_build_object('cfg', '{}'::jsonb, 'agents', '[]'::jsonb);
    END IF;

    SELECT COALESCE(published_config, draft_config, '{}'::jsonb)
    INTO v_cfg
    FROM public.live_chat_configs
    WHERE institute_id = p_institute_id
    LIMIT 1;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'profile_id', ap.profile_id,
            'availability', ap.availability
        ) ORDER BY ap.profile_id ASC
    ), '[]'::jsonb)
    INTO v_agents
    FROM public.live_chat_agent_profiles ap
    WHERE ap.institute_id = p_institute_id
      AND ap.is_enabled = TRUE;

    RETURN jsonb_build_object('cfg', COALESCE(v_cfg, '{}'::jsonb), 'agents', COALESCE(v_agents, '[]'::jsonb));
END;
$$;

-- -----------------------------------------------------------------------------
-- 9. Backfill all existing active federated partners cleanly
-- -----------------------------------------------------------------------------
DO $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN
        SELECT id
        FROM public.federated_partners
        WHERE deleted_at IS NULL
    LOOP
        PERFORM public.fn_seed_partner_public_website_defaults(r.id, '{}'::jsonb);
    END LOOP;
END $$;

COMMIT;
