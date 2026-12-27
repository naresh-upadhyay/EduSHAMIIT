-- =============================================================================
-- Migration 064: Multi-Tenant Institute Public Website + Advanced Website CMS
--              + Complete 7-Step Online Admission Journey
--
-- Extends existing EduSHAMIIT architecture (reuses public.institutes,
-- public.campuses, public.institute_domains, public.system_configurations,
-- public.public_website_configs, public.academic_classes,
-- public.student_fee_structures, public.campus_facilities, public.events,
-- public.notices, public.contact_queries, public.profiles, public.knowledge_base).
--
-- ZERO hardcoded school-specific data. Only structural section templates &
-- empty skeleton helpers are seeded idempotently.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Themes & Branding Overrides (per institute, optional campus override)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.website_themes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE CASCADE,
    theme_name TEXT NOT NULL DEFAULT 'Institutional Blue',
    primary_color TEXT NOT NULL DEFAULT '#1D63DC',
    primary_dark_color TEXT NOT NULL DEFAULT '#0B3A82',
    secondary_color TEXT NOT NULL DEFAULT '#2563EB',
    accent_color TEXT NOT NULL DEFAULT '#F59E0B',
    surface_color TEXT NOT NULL DEFAULT '#FFFFFF',
    muted_bg_color TEXT NOT NULL DEFAULT '#F4F7FC',
    font_heading TEXT NOT NULL DEFAULT 'Plus Jakarta Sans',
    font_body TEXT NOT NULL DEFAULT 'Inter',
    border_radius_px INTEGER NOT NULL DEFAULT 14,
    utility_bar_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    utility_bar_links JSONB NOT NULL DEFAULT '[]'::jsonb,
    portal_login_links JSONB NOT NULL DEFAULT '[
        {"label": "Parent Login", "route": "/login?role=parent", "icon": "family_restroom"},
        {"label": "Student Login", "route": "/login?role=student", "icon": "school"},
        {"label": "Staff Login", "route": "/login?role=teacher", "icon": "badge"}
    ]'::jsonb,
    header_cta_label TEXT NOT NULL DEFAULT 'Apply Now',
    header_cta_route TEXT NOT NULL DEFAULT '/admissions/apply',
    header_style TEXT NOT NULL DEFAULT 'sticky_clean',
    footer_layout JSONB NOT NULL DEFAULT '{}'::jsonb,
    social_links JSONB NOT NULL DEFAULT '[]'::jsonb,
    seo_defaults JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_published BOOLEAN NOT NULL DEFAULT TRUE,
    updated_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_website_themes_institute
    ON public.website_themes (institute_id)
    WHERE campus_id IS NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_website_themes_campus
    ON public.website_themes (institute_id, campus_id)
    WHERE campus_id IS NOT NULL;

-- -----------------------------------------------------------------------------
-- 2. Navigation Menus & Hierarchical Items (nested dropdowns, desktop/mobile)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.website_navigation_menus (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE CASCADE,
    menu_key TEXT NOT NULL CHECK (menu_key IN ('header', 'utility', 'footer_quick', 'footer_academics', 'footer_admissions', 'mobile')),
    title TEXT NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_wnm_scope_key
    ON public.website_navigation_menus (institute_id, COALESCE(campus_id, '00000000-0000-0000-0000-000000000000'::uuid), menu_key);

CREATE TABLE IF NOT EXISTS public.website_navigation_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    menu_id UUID NOT NULL REFERENCES public.website_navigation_menus(id) ON DELETE CASCADE,
    parent_id UUID NULL REFERENCES public.website_navigation_items(id) ON DELETE CASCADE,
    label TEXT NOT NULL,
    icon_name TEXT NULL,
    link_type TEXT NOT NULL DEFAULT 'internal' CHECK (link_type IN ('internal', 'external', 'page', 'section')),
    target_url TEXT NOT NULL DEFAULT '/',
    open_in_new_tab BOOLEAN NOT NULL DEFAULT FALSE,
    show_on_desktop BOOLEAN NOT NULL DEFAULT TRUE,
    show_on_mobile BOOLEAN NOT NULL DEFAULT TRUE,
    is_highlighted BOOLEAN NOT NULL DEFAULT FALSE,
    is_visible BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_wni_menu_order
    ON public.website_navigation_items (menu_id, parent_id, sort_order);

-- -----------------------------------------------------------------------------
-- 3. Section Templates Library (Structural catalog — zero school-specific data)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.website_section_templates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    section_type TEXT NOT NULL UNIQUE,
    display_name TEXT NOT NULL,
    category TEXT NOT NULL DEFAULT 'general',
    description TEXT NOT NULL DEFAULT '',
    default_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    schema_definition JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.website_section_templates (section_type, display_name, category, description, default_config, sort_order)
VALUES
    ('split_hero', 'Split Hero Banner', 'hero', 'Full-width institutional hero with headline, CTAs, feature highlights, slide carousel, and campus photo.', '{"slides": [], "highlights": []}'::jsonb, 1),
    ('hero_banner', 'Subpage Hero Banner', 'hero', 'Deep blue diagonal-swoosh banner with title, subtitle, breadcrumbs, and campus photo.', '{"title": "", "subtitle": "", "image_url": ""}'::jsonb, 2),
    ('quick_strip', 'Quick Action Strip', 'navigation', 'Row of 4 pastel icon cards linking to key institute destinations.', '{"items": []}'::jsonb, 3),
    ('image_text', 'About / Image & Text Band', 'content', 'Multi-column editorial band with text, bullet points, CTA, photo, and optional KPI grid.', '{"title": "", "body": "", "bullets": [], "image_url": "", "stats": []}'::jsonb, 4),
    ('rich_text', 'Rich Text Content', 'content', 'Formatted markdown/sanitized rich text editorial block.', '{"title": "", "content_md": ""}'::jsonb, 5),
    ('statistics', 'Key Metrics / KPI Cards', 'data', 'Dynamic numeric highlights configured by the institute.', '{"title": "", "items": []}'::jsonb, 6),
    ('feature_cards', 'Feature Cards Grid', 'cards', 'Rounded tinted cards with icons, title, description, and optional link.', '{"title": "", "subtitle": "", "columns": 3, "items": []}'::jsonb, 7),
    ('icon_grid', 'Icon Highlights Grid', 'cards', 'Compact icon + label grid for values, facilities, or programmes.', '{"title": "", "items": []}'::jsonb, 8),
    ('programme_cards', 'Academic Programmes / Grades', 'academics', 'Dynamic cards loaded from website_programmes or website_grades.', '{"title": "", "subtitle": "", "source": "grades"}'::jsonb, 9),
    ('event_cards', 'Upcoming Events', 'dynamic', 'Live feed from public.events for this institute.', '{"title": "Upcoming Events", "limit": 4}'::jsonb, 10),
    ('news_cards', 'Latest News & Notices', 'dynamic', 'Live feed from website_content_items (news) and public notices.', '{"title": "Latest News", "limit": 4}'::jsonb, 11),
    ('testimonial_slider', 'Testimonials Carousel', 'social_proof', 'Consent-verified testimonials from website_content_items.', '{"title": "What Our Community Says", "limit": 6}'::jsonb, 12),
    ('gallery_grid', 'Campus Gallery Grid', 'media', 'Featured photo albums & media highlights from website_gallery_albums.', '{"title": "Campus Gallery", "limit": 6}'::jsonb, 13),
    ('video_gallery', 'Video Showcase', 'media', 'Embed-safe campus tours and event videos.', '{"title": "Campus Videos", "items": []}'::jsonb, 14),
    ('timeline', 'Chronological Timeline', 'about', 'Milestones rendered from website_content_items (timeline).', '{"title": "Our Journey"}'::jsonb, 15),
    ('leadership_grid', 'Leadership & Management Grid', 'about', 'Profiles rendered from website_content_items (leadership).', '{"title": "Leadership & Management"}'::jsonb, 16),
    ('principal_message', 'Principal Message Block', 'about', 'Dedicated message block with photo, quote, signature, and long-form message.', '{"title": "Message from the Principal"}'::jsonb, 17),
    ('contact_info', 'Contact & Campus Locations', 'contact', 'Dynamic address, phone, email, office hours, and campus cards.', '{"title": "Contact Us"}'::jsonb, 18),
    ('faq_accordion', 'FAQ Accordion', 'support', 'Searchable accordion powered by website_content_items (faq).', '{"title": "Frequently Asked Questions"}'::jsonb, 19),
    ('calendar', 'Academic Calendar View', 'academics', 'Session calendar events merged from public.events.', '{"title": "Academic Calendar"}'::jsonb, 20),
    ('cta_banner', 'Call-to-Action Banner', 'conversion', 'Full-width blue gradient banner with headline and action buttons.', '{"title": "", "subtitle": "", "primary_label": "Apply Now", "primary_route": "/admissions/apply"}'::jsonb, 21),
    ('downloads', 'Downloadable Documents', 'documents', 'Categorized downloadable forms, brochures, and policies.', '{"title": "Downloads"}'::jsonb, 22),
    ('map', 'Campus Map Card', 'contact', 'Interactive campus location embed/link using configured coordinates or address.', '{"title": "Find Our Campus"}'::jsonb, 23),
    ('custom_html_sandbox', 'Sandboxed Notice Block', 'advanced', 'Sanitized static HTML snippet (scripts/iframes strictly stripped server-side).', '{"html": ""}'::jsonb, 24)
ON CONFLICT (section_type) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 4. Pages, Versions, Sections & Redirects
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.website_pages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE CASCADE,
    slug TEXT NOT NULL,
    title TEXT NOT NULL,
    subtitle TEXT NULL,
    page_group TEXT NOT NULL DEFAULT 'custom',
    layout_template TEXT NOT NULL DEFAULT 'standard_subpage',
    hero_image_url TEXT NULL,
    is_homepage BOOLEAN NOT NULL DEFAULT FALSE,
    is_system_page BOOLEAN NOT NULL DEFAULT FALSE,
    workflow_status TEXT NOT NULL DEFAULT 'published'
        CHECK (workflow_status IN ('draft', 'in_review', 'approved', 'published', 'archived')),
    seo_title TEXT NULL,
    seo_description TEXT NULL,
    seo_keywords TEXT NULL,
    og_image_url TEXT NULL,
    canonical_url TEXT NULL,
    json_ld JSONB NOT NULL DEFAULT '{}'::jsonb,
    sidebar_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    right_rail_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    published_at TIMESTAMPTZ NULL,
    published_by UUID NULL,
    created_by UUID NULL,
    updated_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_website_pages_slug
    ON public.website_pages (institute_id, COALESCE(campus_id, '00000000-0000-0000-0000-000000000000'::uuid), LOWER(slug))
    WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_website_pages_lookup
    ON public.website_pages (institute_id, workflow_status, page_group)
    WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS public.website_page_sections (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    page_id UUID NOT NULL REFERENCES public.website_pages(id) ON DELETE CASCADE,
    section_type TEXT NOT NULL,
    title TEXT NULL,
    config JSONB NOT NULL DEFAULT '{}'::jsonb,
    style_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_visible BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    schedule_start TIMESTAMPTZ NULL,
    schedule_end TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_wps_page_order
    ON public.website_page_sections (page_id, sort_order);

CREATE TABLE IF NOT EXISTS public.website_page_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    page_id UUID NOT NULL REFERENCES public.website_pages(id) ON DELETE CASCADE,
    version_number INTEGER NOT NULL,
    snapshot JSONB NOT NULL,
    change_note TEXT NULL,
    workflow_status TEXT NOT NULL DEFAULT 'draft',
    created_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_wpv_page_ver
    ON public.website_page_versions (page_id, version_number DESC);

CREATE TABLE IF NOT EXISTS public.website_redirects (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    from_path TEXT NOT NULL,
    to_path TEXT NOT NULL,
    status_code INTEGER NOT NULL DEFAULT 301 CHECK (status_code IN (301, 302, 307, 308)),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_website_redirects_from
    ON public.website_redirects (institute_id, LOWER(from_path));

-- -----------------------------------------------------------------------------
-- 5. Media Library (folders, assets, usage guard, consent tracking)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.media_folders (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    parent_id UUID NULL REFERENCES public.media_folders(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.media_assets (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE SET NULL,
    folder_id UUID NULL REFERENCES public.media_folders(id) ON DELETE SET NULL,
    file_name TEXT NOT NULL,
    storage_path TEXT NOT NULL,
    public_url TEXT NOT NULL,
    mime_type TEXT NOT NULL,
    file_size_bytes BIGINT NOT NULL DEFAULT 0,
    width_px INTEGER NULL,
    height_px INTEGER NULL,
    alt_text TEXT NULL,
    caption TEXT NULL,
    tags TEXT[] NOT NULL DEFAULT '{}'::text[],
    is_public BOOLEAN NOT NULL DEFAULT TRUE,
    consent_required BOOLEAN NOT NULL DEFAULT FALSE,
    consent_verified BOOLEAN NOT NULL DEFAULT FALSE,
    uploaded_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ NULL
);

CREATE INDEX IF NOT EXISTS idx_media_assets_inst
    ON public.media_assets (institute_id, folder_id)
    WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS public.media_usage (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    media_asset_id UUID NOT NULL REFERENCES public.media_assets(id) ON DELETE RESTRICT,
    entity_type TEXT NOT NULL,
    entity_id UUID NOT NULL,
    field_name TEXT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_media_usage_asset
    ON public.media_usage (media_asset_id);

CREATE TABLE IF NOT EXISTS public.media_consent_records (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    media_asset_id UUID NULL REFERENCES public.media_assets(id) ON DELETE CASCADE,
    subject_type TEXT NOT NULL DEFAULT 'student',
    guardian_name TEXT NOT NULL,
    consent_scope TEXT NOT NULL DEFAULT 'public_website',
    consent_granted BOOLEAN NOT NULL DEFAULT FALSE,
    consent_date DATE NULL,
    expiry_date DATE NULL,
    evidence_url TEXT NULL,
    recorded_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- -----------------------------------------------------------------------------
-- 6. Unified Content Items (News, Leadership, Timeline, Policies, FAQs, etc.)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.website_content_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE SET NULL,
    content_type TEXT NOT NULL CHECK (content_type IN (
        'news', 'announcement', 'achievement', 'testimonial', 'leadership',
        'principal_message', 'timeline', 'accreditation', 'policy', 'faq',
        'download', 'important_date', 'highlight', 'teaching_item', 'support_service'
    )),
    category TEXT NULL,
    slug TEXT NULL,
    title TEXT NOT NULL,
    subtitle TEXT NULL,
    summary TEXT NULL,
    body_md TEXT NULL,
    image_url TEXT NULL,
    document_url TEXT NULL,
    external_url TEXT NULL,
    author_name TEXT NULL,
    version_label TEXT NULL,
    effective_date DATE NULL,
    expiry_date DATE NULL,
    is_featured BOOLEAN NOT NULL DEFAULT FALSE,
    consent_verified BOOLEAN NOT NULL DEFAULT TRUE,
    workflow_status TEXT NOT NULL DEFAULT 'published'
        CHECK (workflow_status IN ('draft', 'in_review', 'approved', 'published', 'archived')),
    sort_order INTEGER NOT NULL DEFAULT 0,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    published_at TIMESTAMPTZ NULL,
    created_by UUID NULL,
    updated_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ NULL
);

CREATE INDEX IF NOT EXISTS idx_wci_inst_type_status
    ON public.website_content_items (institute_id, content_type, workflow_status, sort_order)
    WHERE deleted_at IS NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_wci_slug
    ON public.website_content_items (institute_id, content_type, LOWER(slug))
    WHERE slug IS NOT NULL AND deleted_at IS NULL;

-- -----------------------------------------------------------------------------
-- 7. Academics, Facilities, Campus Life & Gallery Modules
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.website_programmes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE SET NULL,
    slug TEXT NOT NULL,
    name TEXT NOT NULL,
    board_curriculum TEXT NULL,
    academic_level TEXT NULL,
    duration TEXT NULL,
    summary TEXT NULL,
    description_md TEXT NULL,
    subjects JSONB NOT NULL DEFAULT '[]'::jsonb,
    learning_outcomes JSONB NOT NULL DEFAULT '[]'::jsonb,
    eligibility TEXT NULL,
    min_age_years NUMERIC(4,1) NULL,
    max_age_years NUMERIC(4,1) NULL,
    required_documents JSONB NOT NULL DEFAULT '[]'::jsonb,
    image_url TEXT NULL,
    brochure_url TEXT NULL,
    linked_class_ids UUID[] NOT NULL DEFAULT '{}'::uuid[],
    is_featured BOOLEAN NOT NULL DEFAULT FALSE,
    is_published BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_website_programmes_slug
    ON public.website_programmes (institute_id, LOWER(slug))
    WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS public.website_grades (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE SET NULL,
    slug TEXT NOT NULL,
    name TEXT NOT NULL,
    age_group TEXT NULL,
    accent_color TEXT NULL,
    icon_name TEXT NULL,
    summary TEXT NULL,
    description_md TEXT NULL,
    subjects JSONB NOT NULL DEFAULT '[]'::jsonb,
    learning_objectives JSONB NOT NULL DEFAULT '[]'::jsonb,
    teaching_methodology TEXT NULL,
    activities JSONB NOT NULL DEFAULT '[]'::jsonb,
    assessment_approach TEXT NULL,
    resources JSONB NOT NULL DEFAULT '[]'::jsonb,
    image_url TEXT NULL,
    linked_class_id UUID NULL REFERENCES public.academic_classes(id) ON DELETE SET NULL,
    is_published BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_website_grades_slug
    ON public.website_grades (institute_id, LOWER(slug))
    WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS public.website_facilities (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE SET NULL,
    campus_facility_id UUID NULL REFERENCES public.campus_facilities(id) ON DELETE SET NULL,
    slug TEXT NOT NULL,
    category TEXT NOT NULL CHECK (category IN (
        'classrooms', 'laboratories', 'library', 'sports', 'arts_spaces',
        'technology', 'health_safety', 'transport', 'cafeteria', 'campus_security', 'other'
    )),
    title TEXT NOT NULL,
    subtitle TEXT NULL,
    summary TEXT NULL,
    description_md TEXT NULL,
    highlights JSONB NOT NULL DEFAULT '[]'::jsonb,
    safety_notes TEXT NULL,
    image_url TEXT NULL,
    gallery_urls JSONB NOT NULL DEFAULT '[]'::jsonb,
    virtual_tour_url TEXT NULL,
    is_featured BOOLEAN NOT NULL DEFAULT FALSE,
    is_published BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_website_facilities_slug
    ON public.website_facilities (institute_id, LOWER(slug))
    WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS public.website_campus_life_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE SET NULL,
    section_type TEXT NOT NULL CHECK (section_type IN (
        'co_curricular', 'sports', 'club', 'arts_culture',
        'community_service', 'trip', 'student_life'
    )),
    category TEXT NULL,
    sub_type TEXT NULL,
    title TEXT NOT NULL,
    summary TEXT NULL,
    description_md TEXT NULL,
    coordinator_name TEXT NULL,
    schedule_text TEXT NULL,
    eligibility TEXT NULL,
    achievements JSONB NOT NULL DEFAULT '[]'::jsonb,
    impact_stats JSONB NOT NULL DEFAULT '[]'::jsonb,
    image_url TEXT NULL,
    gallery_urls JSONB NOT NULL DEFAULT '[]'::jsonb,
    is_featured BOOLEAN NOT NULL DEFAULT FALSE,
    is_published BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ NULL
);

CREATE INDEX IF NOT EXISTS idx_wcli_inst_sec
    ON public.website_campus_life_items (institute_id, section_type, sort_order)
    WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS public.website_gallery_albums (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE SET NULL,
    event_id UUID NULL REFERENCES public.events(id) ON DELETE SET NULL,
    slug TEXT NOT NULL,
    title TEXT NOT NULL,
    category TEXT NULL,
    academic_session TEXT NULL,
    description TEXT NULL,
    cover_image_url TEXT NULL,
    is_featured BOOLEAN NOT NULL DEFAULT FALSE,
    is_published BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_wga_slug
    ON public.website_gallery_albums (institute_id, LOWER(slug))
    WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS public.website_gallery_media (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    album_id UUID NOT NULL REFERENCES public.website_gallery_albums(id) ON DELETE CASCADE,
    media_asset_id UUID NULL REFERENCES public.media_assets(id) ON DELETE SET NULL,
    media_type TEXT NOT NULL DEFAULT 'image' CHECK (media_type IN ('image', 'video')),
    media_url TEXT NOT NULL,
    thumbnail_url TEXT NULL,
    caption TEXT NULL,
    alt_text TEXT NULL,
    consent_verified BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- -----------------------------------------------------------------------------
-- 8. Dynamic Form Builder & Submissions
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.website_form_definitions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    slug TEXT NOT NULL,
    title TEXT NOT NULL,
    description TEXT NULL,
    submit_label TEXT NOT NULL DEFAULT 'Submit',
    success_message TEXT NOT NULL DEFAULT 'Thank you! Your submission has been received.',
    notification_email TEXT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_wfd_slug
    ON public.website_form_definitions (institute_id, LOWER(slug));

CREATE TABLE IF NOT EXISTS public.website_form_fields (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    form_id UUID NOT NULL REFERENCES public.website_form_definitions(id) ON DELETE CASCADE,
    field_key TEXT NOT NULL,
    label TEXT NOT NULL,
    field_type TEXT NOT NULL DEFAULT 'text' CHECK (field_type IN ('text', 'email', 'phone', 'textarea', 'select', 'checkbox', 'date', 'number', 'file')),
    placeholder TEXT NULL,
    options JSONB NOT NULL DEFAULT '[]'::jsonb,
    is_required BOOLEAN NOT NULL DEFAULT FALSE,
    sort_order INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS public.website_form_submissions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    form_id UUID NOT NULL REFERENCES public.website_form_definitions(id) ON DELETE CASCADE,
    payload JSONB NOT NULL DEFAULT '{}'::jsonb,
    submitter_email TEXT NULL,
    submitter_ip TEXT NULL,
    status TEXT NOT NULL DEFAULT 'new' CHECK (status IN ('new', 'reviewed', 'archived', 'spam')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_wfs_inst_form
    ON public.website_form_submissions (institute_id, form_id, created_at DESC);

-- -----------------------------------------------------------------------------
-- 9. Complete 7-Step Online Admission Application Journey
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.admission_document_requirements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    programme_id UUID NULL REFERENCES public.website_programmes(id) ON DELETE CASCADE,
    grade_label TEXT NULL,
    doc_code TEXT NOT NULL,
    doc_label TEXT NOT NULL,
    description TEXT NULL,
    allowed_mimes TEXT[] NOT NULL DEFAULT ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp'],
    max_size_mb NUMERIC(5,2) NOT NULL DEFAULT 5.0,
    is_mandatory BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.admission_applications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE SET NULL,
    application_number TEXT NOT NULL UNIQUE,
    tracking_token_hash TEXT NOT NULL,
    academic_session TEXT NOT NULL DEFAULT '2026-27',
    programme_id UUID NULL REFERENCES public.website_programmes(id) ON DELETE SET NULL,
    applying_grade TEXT NULL,
    current_step INTEGER NOT NULL DEFAULT 1,
    status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN (
        'draft', 'submitted', 'under_review', 'documents_required', 'documents_verified',
        'interaction_scheduled', 'assessment_completed', 'decision_pending',
        'accepted', 'waitlisted', 'rejected', 'fee_pending', 'enrolled'
    )),
    applicant_info JSONB NOT NULL DEFAULT '{}'::jsonb,
    parent_info JSONB NOT NULL DEFAULT '{}'::jsonb,
    address_info JSONB NOT NULL DEFAULT '{}'::jsonb,
    academic_background JSONB NOT NULL DEFAULT '{}'::jsonb,
    additional_info JSONB NOT NULL DEFAULT '{}'::jsonb,
    declaration_accepted BOOLEAN NOT NULL DEFAULT FALSE,
    applicant_email TEXT NULL,
    applicant_phone TEXT NULL,
    applicant_dob DATE NULL,
    applicant_full_name TEXT NULL,
    submitted_at TIMESTAMPTZ NULL,
    review_notes TEXT NULL,
    enrolled_student_profile_id UUID NULL REFERENCES public.profiles(id) ON DELETE SET NULL,
    enrollment_reference TEXT NULL,
    enrolled_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_adm_app_inst_status
    ON public.admission_applications (institute_id, status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_adm_app_lookup
    ON public.admission_applications (institute_id, application_number);

CREATE TABLE IF NOT EXISTS public.admission_application_documents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    application_id UUID NOT NULL REFERENCES public.admission_applications(id) ON DELETE CASCADE,
    doc_code TEXT NOT NULL,
    doc_label TEXT NOT NULL,
    file_name TEXT NOT NULL,
    storage_path TEXT NOT NULL,
    public_url TEXT NOT NULL,
    mime_type TEXT NOT NULL,
    file_size_bytes BIGINT NOT NULL DEFAULT 0,
    verification_status TEXT NOT NULL DEFAULT 'pending' CHECK (verification_status IN ('pending', 'verified', 'rejected', 'resubmitted')),
    reviewer_note TEXT NULL,
    uploaded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    verified_at TIMESTAMPTZ NULL,
    verified_by UUID NULL
);

CREATE INDEX IF NOT EXISTS idx_aad_app
    ON public.admission_application_documents (application_id);

CREATE TABLE IF NOT EXISTS public.admission_application_timeline (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    application_id UUID NOT NULL REFERENCES public.admission_applications(id) ON DELETE CASCADE,
    status TEXT NOT NULL,
    title TEXT NOT NULL,
    description TEXT NULL,
    actor_id UUID NULL,
    is_public BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_aat_app_time
    ON public.admission_application_timeline (application_id, created_at ASC);

CREATE TABLE IF NOT EXISTS public.admission_interactions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    application_id UUID NOT NULL REFERENCES public.admission_applications(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE SET NULL,
    interaction_type TEXT NOT NULL DEFAULT 'Parent & Student Interaction',
    scheduled_at TIMESTAMPTZ NOT NULL,
    venue TEXT NULL,
    instructions TEXT NULL,
    required_documents JSONB NOT NULL DEFAULT '[]'::jsonb,
    reschedule_allowed BOOLEAN NOT NULL DEFAULT FALSE,
    applicant_confirmed BOOLEAN NOT NULL DEFAULT FALSE,
    attendance_status TEXT NOT NULL DEFAULT 'scheduled' CHECK (attendance_status IN ('scheduled', 'confirmed', 'reschedule_requested', 'completed', 'no_show', 'cancelled')),
    requested_reschedule_at TIMESTAMPTZ NULL,
    notes TEXT NULL,
    created_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.admission_offers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    application_id UUID NOT NULL UNIQUE REFERENCES public.admission_applications(id) ON DELETE CASCADE,
    decision_status TEXT NOT NULL CHECK (decision_status IN ('accepted', 'waitlisted', 'rejected')),
    offered_programme TEXT NULL,
    offered_grade TEXT NULL,
    academic_session TEXT NULL,
    offer_letter_md TEXT NULL,
    conditions TEXT NULL,
    fee_breakdown JSONB NOT NULL DEFAULT '[]'::jsonb,
    discount_amount NUMERIC(12,2) NOT NULL DEFAULT 0.0,
    tax_amount NUMERIC(12,2) NOT NULL DEFAULT 0.0,
    total_payable NUMERIC(12,2) NOT NULL DEFAULT 0.0,
    currency TEXT NOT NULL DEFAULT 'INR',
    payment_deadline DATE NULL,
    accepted_by_applicant BOOLEAN NOT NULL DEFAULT FALSE,
    accepted_at TIMESTAMPTZ NULL,
    issued_by UUID NULL,
    issued_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.admission_payments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    application_id UUID NOT NULL REFERENCES public.admission_applications(id) ON DELETE CASCADE,
    offer_id UUID NULL REFERENCES public.admission_offers(id) ON DELETE SET NULL,
    idempotency_key TEXT NOT NULL UNIQUE,
    gateway_provider TEXT NOT NULL DEFAULT 'payment_bridge',
    gateway_order_id TEXT NULL,
    gateway_payment_id TEXT NULL,
    receipt_number TEXT NULL UNIQUE,
    amount NUMERIC(12,2) NOT NULL,
    currency TEXT NOT NULL DEFAULT 'INR',
    payment_method TEXT NULL,
    status TEXT NOT NULL DEFAULT 'initiated' CHECK (status IN ('initiated', 'pending', 'verified_paid', 'failed', 'refunded')),
    verified_via_webhook BOOLEAN NOT NULL DEFAULT FALSE,
    webhook_payload JSONB NULL,
    paid_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_adm_pay_app
    ON public.admission_payments (application_id, status);

-- -----------------------------------------------------------------------------
-- 10. Newsletter & Website Analytics
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.website_newsletter_subscriptions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    email TEXT NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_wns_inst_email
    ON public.website_newsletter_subscriptions (institute_id, LOWER(email));

CREATE TABLE IF NOT EXISTS public.website_analytics_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL,
    event_type TEXT NOT NULL DEFAULT 'page_view',
    page_path TEXT NOT NULL,
    referrer TEXT NULL,
    device_type TEXT NULL,
    session_hash TEXT NULL,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_wae_inst_time
    ON public.website_analytics_events (institute_id, created_at DESC);

-- -----------------------------------------------------------------------------
-- 11. Stored Functions (Zero N+1 atomic bundles + safe admission lifecycle)
-- -----------------------------------------------------------------------------

-- Seed ONLY structural navigation skeleton for an institute (ZERO fake school copy)
CREATE OR REPLACE FUNCTION public.fn_website_seed_defaults(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_header_id UUID;
    v_about_id UUID;
    v_acad_id UUID;
    v_adm_id UUID;
    v_life_id UUID;
    v_fac_id UUID;
    v_home_id UUID;
    v_existing_count INTEGER;
BEGIN
    IF p_institute_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'institute_id required');
    END IF;

    INSERT INTO public.website_themes (institute_id)
    VALUES (p_institute_id)
    ON CONFLICT DO NOTHING;

    SELECT id INTO v_header_id
    FROM public.website_navigation_menus
    WHERE institute_id = p_institute_id AND campus_id IS NULL AND menu_key = 'header'
    LIMIT 1;

    IF v_header_id IS NULL THEN
        INSERT INTO public.website_navigation_menus (institute_id, menu_key, title)
        VALUES (p_institute_id, 'header', 'Main Navigation')
        RETURNING id INTO v_header_id;
    END IF;

    SELECT COUNT(*) INTO v_existing_count
    FROM public.website_navigation_items
    WHERE menu_id = v_header_id;

    IF v_existing_count = 0 THEN
        INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
        VALUES (p_institute_id, v_header_id, 'Home', '/', 1);

        INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
        VALUES (p_institute_id, v_header_id, 'About Us', '/about', 2)
        RETURNING id INTO v_about_id;

        INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, target_url, sort_order)
        VALUES
            (p_institute_id, v_header_id, v_about_id, 'About Overview', 'info_outline', '/about', 1),
            (p_institute_id, v_header_id, v_about_id, 'Message from Principal', 'record_voice_over', '/about/principal-message', 2),
            (p_institute_id, v_header_id, v_about_id, 'Leadership & Management', 'groups', '/about/leadership', 3),
            (p_institute_id, v_header_id, v_about_id, 'Our Journey', 'timeline', '/about/journey', 4),
            (p_institute_id, v_header_id, v_about_id, 'Accreditations & Affiliations', 'verified', '/about/accreditations', 5),
            (p_institute_id, v_header_id, v_about_id, 'Policies', 'policy', '/about/policies', 6);

        INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
        VALUES (p_institute_id, v_header_id, 'Academics', '/academics', 3)
        RETURNING id INTO v_acad_id;

        INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, target_url, sort_order)
        VALUES
            (p_institute_id, v_header_id, v_acad_id, 'Academics Overview', 'menu_book', '/academics', 1),
            (p_institute_id, v_header_id, v_acad_id, 'Curriculum & Programmes', 'auto_stories', '/academics/programmes', 2),
            (p_institute_id, v_header_id, v_acad_id, 'Grade-wise Learning', 'stairs', '/academics/grades', 3),
            (p_institute_id, v_header_id, v_acad_id, 'Assessment & Evaluation', 'assessment', '/academics/assessment', 4),
            (p_institute_id, v_header_id, v_acad_id, 'Academic Calendar', 'calendar_month', '/academics/calendar', 5),
            (p_institute_id, v_header_id, v_acad_id, 'Teaching & Learning', 'co_present', '/academics/teaching-learning', 6),
            (p_institute_id, v_header_id, v_acad_id, 'Student Support', 'support_agent', '/academics/student-support', 7);

        INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
        VALUES (p_institute_id, v_header_id, 'Admissions', '/admissions', 4)
        RETURNING id INTO v_adm_id;

        INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, target_url, sort_order)
        VALUES
            (p_institute_id, v_header_id, v_adm_id, 'Admissions Overview', 'how_to_reg', '/admissions', 1),
            (p_institute_id, v_header_id, v_adm_id, 'Admission Process', 'route', '/admissions/process', 2),
            (p_institute_id, v_header_id, v_adm_id, 'Eligibility Criteria', 'checklist', '/admissions/eligibility', 3),
            (p_institute_id, v_header_id, v_adm_id, 'Fee Structure', 'account_balance_wallet', '/admissions/fees', 4),
            (p_institute_id, v_header_id, v_adm_id, 'Important Dates', 'event_available', '/admissions/important-dates', 5),
            (p_institute_id, v_header_id, v_adm_id, 'Download Forms', 'download', '/admissions/downloads', 6),
            (p_institute_id, v_header_id, v_adm_id, 'Admissions FAQs', 'help_outline', '/admissions/faqs', 7),
            (p_institute_id, v_header_id, v_adm_id, 'Apply Online', 'edit_document', '/admissions/apply', 8),
            (p_institute_id, v_header_id, v_adm_id, 'Track Application', 'track_changes', '/admissions/track', 9),
            (p_institute_id, v_header_id, v_adm_id, 'Contact Admissions', 'call', '/admissions/contact', 10);

        INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
        VALUES (p_institute_id, v_header_id, 'Campus Life', '/campus-life', 5)
        RETURNING id INTO v_life_id;

        INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, target_url, sort_order)
        VALUES
            (p_institute_id, v_header_id, v_life_id, 'Campus Life Overview', 'celebration', '/campus-life', 1),
            (p_institute_id, v_header_id, v_life_id, 'Co-curricular Activities', 'palette', '/campus-life/co-curricular', 2),
            (p_institute_id, v_header_id, v_life_id, 'Sports & Fitness', 'sports_soccer', '/campus-life/sports', 3),
            (p_institute_id, v_header_id, v_life_id, 'Clubs & Societies', 'diversity_3', '/campus-life/clubs', 4),
            (p_institute_id, v_header_id, v_life_id, 'Arts & Culture', 'theater_comedy', '/campus-life/arts-culture', 5),
            (p_institute_id, v_header_id, v_life_id, 'Community Service', 'volunteer_activism', '/campus-life/community-service', 6),
            (p_institute_id, v_header_id, v_life_id, 'Educational Trips', 'directions_walk', '/campus-life/trips', 7),
            (p_institute_id, v_header_id, v_life_id, 'Events & Celebrations', 'event', '/campus-life/events', 8),
            (p_institute_id, v_header_id, v_life_id, 'Campus Gallery', 'photo_library', '/campus-life/gallery', 9),
            (p_institute_id, v_header_id, v_life_id, 'Student Life', 'sentiment_satisfied', '/campus-life/student-life', 10);

        INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
        VALUES (p_institute_id, v_header_id, 'Facilities', '/facilities', 6)
        RETURNING id INTO v_fac_id;

        INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, target_url, sort_order)
        VALUES
            (p_institute_id, v_header_id, v_fac_id, 'Facilities Overview', 'domain', '/facilities', 1),
            (p_institute_id, v_header_id, v_fac_id, 'Smart Classrooms', 'cast_for_education', '/facilities/classrooms', 2),
            (p_institute_id, v_header_id, v_fac_id, 'Laboratories', 'science', '/facilities/laboratories', 3),
            (p_institute_id, v_header_id, v_fac_id, 'Library', 'local_library', '/facilities/library', 4),
            (p_institute_id, v_header_id, v_fac_id, 'Sports Facilities', 'fitness_center', '/facilities/sports', 5),
            (p_institute_id, v_header_id, v_fac_id, 'Arts & Culture Spaces', 'music_note', '/facilities/arts-spaces', 6),
            (p_institute_id, v_header_id, v_fac_id, 'Technology & ICT', 'computer', '/facilities/technology', 7),
            (p_institute_id, v_header_id, v_fac_id, 'Health & Safety', 'health_and_safety', '/facilities/health-safety', 8),
            (p_institute_id, v_header_id, v_fac_id, 'Transport', 'directions_bus', '/facilities/transport', 9),
            (p_institute_id, v_header_id, v_fac_id, 'Cafeteria', 'restaurant', '/facilities/cafeteria', 10),
            (p_institute_id, v_header_id, v_fac_id, 'Campus & Security', 'shield', '/facilities/campus-security', 11);

        INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
        VALUES
            (p_institute_id, v_header_id, 'News & Events', '/news-events', 7),
            (p_institute_id, v_header_id, 'Careers', '/careers', 8),
            (p_institute_id, v_header_id, 'Contact', '/contact', 9);
    END IF;

    -- Ensure structural homepage record exists (empty dynamic sections pull from real DB records)
    SELECT id INTO v_home_id
    FROM public.website_pages
    WHERE institute_id = p_institute_id AND campus_id IS NULL AND is_homepage = TRUE AND deleted_at IS NULL
    LIMIT 1;

    IF v_home_id IS NULL THEN
        INSERT INTO public.website_pages (
            institute_id, slug, title, page_group, layout_template,
            is_homepage, is_system_page, workflow_status, published_at
        ) VALUES (
            p_institute_id, 'home', 'Home', 'home', 'homepage',
            TRUE, TRUE, 'published', NOW()
        ) RETURNING id INTO v_home_id;

        INSERT INTO public.website_page_sections (institute_id, page_id, section_type, title, sort_order)
        VALUES
            (p_institute_id, v_home_id, 'split_hero', 'Hero', 1),
            (p_institute_id, v_home_id, 'quick_strip', 'Quick Highlights', 2),
            (p_institute_id, v_home_id, 'image_text', 'About', 3),
            (p_institute_id, v_home_id, 'programme_cards', 'Academics', 4),
            (p_institute_id, v_home_id, 'event_cards', 'Upcoming Events', 5),
            (p_institute_id, v_home_id, 'news_cards', 'Latest News', 6),
            (p_institute_id, v_home_id, 'gallery_grid', 'Campus Gallery', 7),
            (p_institute_id, v_home_id, 'testimonial_slider', 'Testimonials', 8),
            (p_institute_id, v_home_id, 'cta_banner', 'Admissions CTA', 9);
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'institute_id', p_institute_id, 'homepage_id', v_home_id);
END;
$$;

-- Atomic public website bundle renderer (theme + branding + nav + campuses + homepage + feeds)
CREATE OR REPLACE FUNCTION public.fn_public_render_institute_website(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_inst RECORD;
    v_cfg RECORD;
    v_theme RECORD;
    v_campuses JSONB := '[]'::jsonb;
    v_nav_items JSONB := '[]'::jsonb;
    v_home_sections JSONB := '[]'::jsonb;
    v_news JSONB := '[]'::jsonb;
    v_events JSONB := '[]'::jsonb;
    v_announcements JSONB := '[]'::jsonb;
    v_grades JSONB := '[]'::jsonb;
    v_programmes JSONB := '[]'::jsonb;
    v_facilities JSONB := '[]'::jsonb;
    v_testimonials JSONB := '[]'::jsonb;
    v_achievements JSONB := '[]'::jsonb;
    v_gallery JSONB := '[]'::jsonb;
    v_important_dates JSONB := '[]'::jsonb;
    v_home_page RECORD;
BEGIN
    SELECT id, name, institute_code AS code, logo_url, address, phone, institute_email AS email, branding, subscription_status
    INTO v_inst
    FROM public.institutes
    WHERE id = p_institute_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Institute not found');
    END IF;

    SELECT system_name, system_title, system_logo, favicon, contact_email, contact_phone, contact_address, appearance_settings
    INTO v_cfg
    FROM public.system_configurations
    WHERE institute_id = p_institute_id
    LIMIT 1;

    SELECT *
    INTO v_theme
    FROM public.website_themes
    WHERE institute_id = p_institute_id
      AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC
    LIMIT 1;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', c.id,
        'name', c.name,
        'code', c.code,
        'address', c.address,
        'city', c.city,
        'state', c.state,
        'country', c.country,
        'postal_code', c.postal_code,
        'metadata', c.metadata
    ) ORDER BY c.name), '[]'::jsonb)
    INTO v_campuses
    FROM public.campuses c
    WHERE c.institute_id = p_institute_id
      AND c.deleted_at IS NULL
      AND UPPER(COALESCE(c.status, 'ACTIVE')) = 'ACTIVE';

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ni.id,
        'parent_id', ni.parent_id,
        'label', ni.label,
        'icon_name', ni.icon_name,
        'link_type', ni.link_type,
        'target_url', ni.target_url,
        'open_in_new_tab', ni.open_in_new_tab,
        'show_on_desktop', ni.show_on_desktop,
        'show_on_mobile', ni.show_on_mobile,
        'is_highlighted', ni.is_highlighted,
        'sort_order', ni.sort_order
    ) ORDER BY ni.parent_id NULLS FIRST, ni.sort_order), '[]'::jsonb)
    INTO v_nav_items
    FROM public.website_navigation_items ni
    JOIN public.website_navigation_menus nm ON nm.id = ni.menu_id
    WHERE nm.institute_id = p_institute_id
      AND nm.menu_key = 'header'
      AND nm.is_active = TRUE
      AND ni.is_visible = TRUE
      AND (nm.campus_id = p_campus_id OR nm.campus_id IS NULL);

    SELECT id, title, subtitle, seo_title, seo_description, og_image_url, json_ld
    INTO v_home_page
    FROM public.website_pages
    WHERE institute_id = p_institute_id
      AND is_homepage = TRUE
      AND workflow_status = 'published'
      AND deleted_at IS NULL
      AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC
    LIMIT 1;

    IF v_home_page.id IS NOT NULL THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', s.id,
            'section_type', s.section_type,
            'title', s.title,
            'config', s.config,
            'style_config', s.style_config,
            'sort_order', s.sort_order
        ) ORDER BY s.sort_order), '[]'::jsonb)
        INTO v_home_sections
        FROM public.website_page_sections s
        WHERE s.page_id = v_home_page.id
          AND s.is_visible = TRUE
          AND (s.schedule_start IS NULL OR s.schedule_start <= NOW())
          AND (s.schedule_end IS NULL OR s.schedule_end >= NOW());
    END IF;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_news FROM (
        SELECT id, slug, category, title, summary, image_url, published_at, author_name, is_featured
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'news'
          AND workflow_status = 'published' AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
          AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE)
        ORDER BY is_featured DESC, COALESCE(published_at, created_at) DESC
        LIMIT 6
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_announcements FROM (
        SELECT id, category, title, summary, document_url, published_at, is_featured
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'announcement'
          AND workflow_status = 'published' AND deleted_at IS NULL
          AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE)
        ORDER BY is_featured DESC, sort_order ASC, created_at DESC
        LIMIT 6
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_events FROM (
        SELECT id, title, description, event_date, event_time, venue, banner_url, category, is_registration_open
        FROM public.events
        WHERE institute_id = p_institute_id
        ORDER BY (event_date >= CURRENT_DATE) DESC, event_date ASC NULLS LAST
        LIMIT 6
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_grades FROM (
        SELECT id, slug, name, age_group, accent_color, icon_name, summary, image_url, sort_order
        FROM public.website_grades
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
        ORDER BY sort_order ASC, name ASC
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_programmes FROM (
        SELECT id, slug, name, board_curriculum, academic_level, duration, summary, image_url, is_featured
        FROM public.website_programmes
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
        ORDER BY is_featured DESC, sort_order ASC, name ASC
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_facilities FROM (
        SELECT id, slug, category, title, subtitle, summary, image_url, is_featured
        FROM public.website_facilities
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
        ORDER BY is_featured DESC, sort_order ASC
        LIMIT 12
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_testimonials FROM (
        SELECT id, title, summary, body_md, author_name, image_url, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'testimonial'
          AND workflow_status = 'published' AND consent_verified = TRUE AND deleted_at IS NULL
        ORDER BY is_featured DESC, sort_order ASC
        LIMIT 8
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_achievements FROM (
        SELECT id, category, title, summary, image_url, effective_date, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'achievement'
          AND workflow_status = 'published' AND deleted_at IS NULL
        ORDER BY is_featured DESC, sort_order ASC, created_at DESC
        LIMIT 8
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_gallery FROM (
        SELECT id, slug, title, category, academic_session, cover_image_url, is_featured
        FROM public.website_gallery_albums
        WHERE institute_id = p_institute_id AND is_published = TRUE AND deleted_at IS NULL
          AND (p_campus_id IS NULL OR campus_id IS NULL OR campus_id = p_campus_id)
        ORDER BY is_featured DESC, sort_order ASC, created_at DESC
        LIMIT 6
    ) x;

    SELECT COALESCE(jsonb_agg(x), '[]'::jsonb) INTO v_important_dates FROM (
        SELECT id, category, title, summary, effective_date, expiry_date, metadata
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'important_date'
          AND workflow_status = 'published' AND deleted_at IS NULL
          AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE)
        ORDER BY effective_date ASC NULLS LAST, sort_order ASC
        LIMIT 8
    ) x;

    RETURN jsonb_build_object(
        'success', TRUE,
        'institute', jsonb_build_object(
            'id', v_inst.id,
            'name', COALESCE(NULLIF(BTRIM(v_cfg.system_name), ''), v_inst.name),
            'code', v_inst.code,
            'tagline', COALESCE(NULLIF(BTRIM(v_cfg.system_title), ''), ''),
            'logo_url', COALESCE(NULLIF(BTRIM(v_cfg.system_logo), ''), v_inst.logo_url),
            'favicon_url', COALESCE(NULLIF(BTRIM(v_cfg.favicon), ''), v_inst.logo_url),
            'address', COALESCE(NULLIF(BTRIM(v_cfg.contact_address), ''), v_inst.address),
            'phone', COALESCE(NULLIF(BTRIM(v_cfg.contact_phone), ''), v_inst.phone),
            'email', COALESCE(NULLIF(BTRIM(v_cfg.contact_email), ''), v_inst.email)
        ),
        'theme', CASE WHEN v_theme.id IS NOT NULL THEN to_jsonb(v_theme) ELSE jsonb_build_object(
            'primary_color', COALESCE(NULLIF(BTRIM(v_cfg.appearance_settings ->> 'primary_color'), ''), '#1D63DC'),
            'primary_dark_color', '#0B3A82',
            'secondary_color', '#2563EB',
            'accent_color', '#F59E0B',
            'surface_color', '#FFFFFF',
            'muted_bg_color', '#F4F7FC',
            'utility_bar_enabled', TRUE,
            'header_cta_label', 'Apply Now',
            'header_cta_route', '/admissions/apply',
            'portal_login_links', '[
                {"label": "Parent Login", "route": "/login?role=parent", "icon": "family_restroom"},
                {"label": "Student Login", "route": "/login?role=student", "icon": "school"},
                {"label": "Staff Login", "route": "/login?role=teacher", "icon": "badge"}
            ]'::jsonb
        ) END,
        'campuses', v_campuses,
        'navigation', v_nav_items,
        'homepage', jsonb_build_object(
            'title', v_home_page.title,
            'seo_title', v_home_page.seo_title,
            'seo_description', v_home_page.seo_description,
            'og_image_url', v_home_page.og_image_url,
            'json_ld', COALESCE(v_home_page.json_ld, '{}'::jsonb),
            'sections', v_home_sections
        ),
        'feeds', jsonb_build_object(
            'news', v_news,
            'announcements', v_announcements,
            'events', v_events,
            'grades', v_grades,
            'programmes', v_programmes,
            'facilities', v_facilities,
            'testimonials', v_testimonials,
            'achievements', v_achievements,
            'gallery', v_gallery,
            'important_dates', v_important_dates
        )
    );
END;
$$;

-- Atomic single page + sections renderer
CREATE OR REPLACE FUNCTION public.fn_public_render_institute_page(
    p_institute_id UUID,
    p_slug TEXT,
    p_campus_id UUID DEFAULT NULL,
    p_include_draft BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_page RECORD;
    v_sections JSONB := '[]'::jsonb;
BEGIN
    SELECT *
    INTO v_page
    FROM public.website_pages
    WHERE institute_id = p_institute_id
      AND LOWER(slug) = LOWER(BTRIM(p_slug))
      AND deleted_at IS NULL
      AND (p_include_draft OR workflow_status = 'published')
      AND (campus_id = p_campus_id OR campus_id IS NULL)
    ORDER BY (campus_id IS NOT NULL) DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Page not found');
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', s.id,
        'section_type', s.section_type,
        'title', s.title,
        'config', s.config,
        'style_config', s.style_config,
        'is_visible', s.is_visible,
        'sort_order', s.sort_order
    ) ORDER BY s.sort_order), '[]'::jsonb)
    INTO v_sections
    FROM public.website_page_sections s
    WHERE s.page_id = v_page.id
      AND (p_include_draft OR s.is_visible = TRUE)
      AND (p_include_draft OR ((s.schedule_start IS NULL OR s.schedule_start <= NOW()) AND (s.schedule_end IS NULL OR s.schedule_end >= NOW())));

    RETURN jsonb_build_object(
        'success', TRUE,
        'page', to_jsonb(v_page),
        'sections', v_sections
    );
END;
$$;

-- Atomic gateway-verified admission payment settlement (idempotent)
CREATE OR REPLACE FUNCTION public.fn_admission_record_verified_payment(
    p_payment_id UUID,
    p_gateway_payment_id TEXT,
    p_payment_method TEXT,
    p_webhook_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_pay public.admission_payments%ROWTYPE;
    v_receipt TEXT;
BEGIN
    SELECT * INTO v_pay
    FROM public.admission_payments
    WHERE id = p_payment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Payment record not found');
    END IF;

    IF v_pay.status = 'verified_paid' THEN
        RETURN jsonb_build_object('success', TRUE, 'idempotent', TRUE, 'receipt_number', v_pay.receipt_number, 'status', v_pay.status);
    END IF;

    v_receipt := COALESCE(v_pay.receipt_number, 'RCP-' || TO_CHAR(NOW(), 'YYYYMMDD') || '-' || UPPER(SUBSTRING(v_pay.id::text, 1, 8)));

    UPDATE public.admission_payments
    SET status = 'verified_paid',
        gateway_payment_id = COALESCE(NULLIF(BTRIM(p_gateway_payment_id), ''), gateway_payment_id),
        payment_method = COALESCE(NULLIF(BTRIM(p_payment_method), ''), payment_method),
        receipt_number = v_receipt,
        verified_via_webhook = TRUE,
        webhook_payload = p_webhook_payload,
        paid_at = NOW(),
        updated_at = NOW()
    WHERE id = p_payment_id;

    INSERT INTO public.admission_application_timeline (
        institute_id, application_id, status, title, description, is_public
    ) VALUES (
        v_pay.institute_id, v_pay.application_id, 'fee_paid',
        'Admission Fee Verified', 'Verified receipt ' || v_receipt || ' for ' || v_pay.currency || ' ' || v_pay.amount::text, TRUE
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'idempotent', FALSE,
        'receipt_number', v_receipt,
        'payment_id', v_pay.id,
        'application_id', v_pay.application_id,
        'status', 'verified_paid'
    );
END;
$$;

-- Duplicate-safe admission -> Student Management enrollment conversion
CREATE OR REPLACE FUNCTION public.fn_admission_enroll_applicant(
    p_application_id UUID,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_app public.admission_applications%ROWTYPE;
    v_offer public.admission_offers%ROWTYPE;
    v_profile_id UUID;
    v_enroll_ref TEXT;
    v_paid_count INTEGER;
BEGIN
    SELECT * INTO v_app
    FROM public.admission_applications
    WHERE id = p_application_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Application not found');
    END IF;

    IF v_app.enrolled_student_profile_id IS NOT NULL THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'idempotent', TRUE,
            'student_profile_id', v_app.enrolled_student_profile_id,
            'enrollment_reference', v_app.enrollment_reference
        );
    END IF;

    SELECT * INTO v_offer FROM public.admission_offers WHERE application_id = p_application_id LIMIT 1;

    IF COALESCE(v_offer.total_payable, 0) > 0 THEN
        SELECT COUNT(*) INTO v_paid_count
        FROM public.admission_payments
        WHERE application_id = p_application_id AND status = 'verified_paid' AND verified_via_webhook = TRUE;

        IF v_paid_count = 0 THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Verified payment required before enrollment');
        END IF;
    END IF;

    v_enroll_ref := 'ENR-' || TO_CHAR(NOW(), 'YYYY') || '-' || UPPER(SUBSTRING(v_app.id::text, 1, 8));

    INSERT INTO public.profiles (
        institute_id, user_id, full_name, role, class, created_at
    ) VALUES (
        v_app.institute_id,
        'adm-' || v_app.id::text,
        COALESCE(NULLIF(BTRIM(v_app.applicant_full_name), ''), v_app.applicant_info ->> 'full_name', 'Student'),
        'student',
        COALESCE(v_offer.offered_grade, v_app.applying_grade),
        NOW()
    )
    RETURNING id INTO v_profile_id;

    UPDATE public.admission_applications
    SET status = 'enrolled',
        enrolled_student_profile_id = v_profile_id,
        enrollment_reference = v_enroll_ref,
        enrolled_at = NOW(),
        updated_at = NOW()
    WHERE id = p_application_id;

    INSERT INTO public.admission_application_timeline (
        institute_id, application_id, status, title, description, actor_id, is_public
    ) VALUES (
        v_app.institute_id, p_application_id, 'enrolled',
        'Enrollment Confirmed', 'Student enrolled with reference ' || v_enroll_ref, p_actor_id, TRUE
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'idempotent', FALSE,
        'student_profile_id', v_profile_id,
        'enrollment_reference', v_enroll_ref
    );
END;
$$;

COMMIT;
