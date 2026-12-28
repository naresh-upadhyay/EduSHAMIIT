-- =============================================================================
-- Migration 068: Complete Enterprise Multi-Tenant Website CMS Schema,
--                Section Templates & Universal Lookup Keys/Values
--
-- Extends existing tables cleanly (no duplicate CRM/institutes/campuses tables).
-- Reuses: public.institutes, public.campuses, public.system_configurations,
--         public.contact_queries, public.audit_logs, public.lookup_keys,
--         public.lookup_values, public.website_* & public.media_*.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Extend Theme, Page, Content, Media & Form Tables
-- -----------------------------------------------------------------------------
ALTER TABLE public.website_themes
    ADD COLUMN IF NOT EXISTS short_description TEXT NULL,
    ADD COLUMN IF NOT EXISTS alt_logo_dark_url TEXT NULL,
    ADD COLUMN IF NOT EXISTS browser_tab_title TEXT NULL,
    ADD COLUMN IF NOT EXISTS typography_config JSONB NOT NULL DEFAULT '{"heading_font":"Plus Jakarta Sans","body_font":"Inter","nav_font":"Inter","button_font":"Inter","h1_size":38,"body_size":14,"line_height":1.5,"letter_spacing":0}'::jsonb,
    ADD COLUMN IF NOT EXISTS component_styles JSONB NOT NULL DEFAULT '{"button_radius":10,"card_radius":14,"card_shadow":"subtle","input_radius":10,"nav_style":"clean"}'::jsonb,
    ADD COLUMN IF NOT EXISTS layout_config JSONB NOT NULL DEFAULT '{"max_width":1280,"section_spacing":48,"container_padding":24,"grid_gap":16}'::jsonb,
    ADD COLUMN IF NOT EXISTS website_options JSONB NOT NULL DEFAULT '{"show_tagline":true,"show_search":false,"sticky_header":true,"show_apply_btn":true,"dark_logo_on_dark_bg":true}'::jsonb,
    ADD COLUMN IF NOT EXISTS custom_presets JSONB NOT NULL DEFAULT '[]'::jsonb;

CREATE TABLE IF NOT EXISTS public.website_theme_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    theme_id UUID NOT NULL REFERENCES public.website_themes(id) ON DELETE CASCADE,
    version_number INTEGER NOT NULL,
    snapshot JSONB NOT NULL,
    change_note TEXT NULL,
    created_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_wtv_theme_ver
    ON public.website_theme_versions (theme_id, version_number DESC);

ALTER TABLE public.website_pages
    ADD COLUMN IF NOT EXISTS page_type TEXT NOT NULL DEFAULT 'standard',
    ADD COLUMN IF NOT EXISTS is_visible BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS schedule_publish_at TIMESTAMPTZ NULL,
    ADD COLUMN IF NOT EXISTS academic_session TEXT NULL,
    ADD COLUMN IF NOT EXISTS indexing_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS og_title TEXT NULL,
    ADD COLUMN IF NOT EXISTS og_description TEXT NULL,
    ADD COLUMN IF NOT EXISTS robots_directive TEXT NOT NULL DEFAULT 'index, follow',
    ADD COLUMN IF NOT EXISTS target_keywords TEXT[] NOT NULL DEFAULT '{}'::text[];

ALTER TABLE public.website_content_items
    ADD COLUMN IF NOT EXISTS tags TEXT[] NOT NULL DEFAULT '{}'::text[],
    ADD COLUMN IF NOT EXISTS academic_session TEXT NULL,
    ADD COLUMN IF NOT EXISTS seo_title TEXT NULL,
    ADD COLUMN IF NOT EXISTS seo_description TEXT NULL,
    ADD COLUMN IF NOT EXISTS rejection_reason TEXT NULL,
    ADD COLUMN IF NOT EXISTS approved_by UUID NULL,
    ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ NULL,
    ADD COLUMN IF NOT EXISTS views_count INTEGER NOT NULL DEFAULT 0;

ALTER TABLE public.media_folders
    ADD COLUMN IF NOT EXISTS slug TEXT NULL,
    ADD COLUMN IF NOT EXISTS sort_order INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

ALTER TABLE public.media_assets
    ADD COLUMN IF NOT EXISTS dimensions_label TEXT NULL,
    ADD COLUMN IF NOT EXISTS media_group TEXT NOT NULL DEFAULT 'image';

ALTER TABLE public.website_form_definitions
    ADD COLUMN IF NOT EXISTS form_type TEXT NOT NULL DEFAULT 'general',
    ADD COLUMN IF NOT EXISTS campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS is_multi_step BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS captcha_enabled BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS consent_required BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS submission_limit INTEGER NULL,
    ADD COLUMN IF NOT EXISTS redirect_url TEXT NULL,
    ADD COLUMN IF NOT EXISTS workflow_status TEXT NOT NULL DEFAULT 'published',
    ADD COLUMN IF NOT EXISTS updated_by UUID NULL;

ALTER TABLE public.website_form_fields
    ADD COLUMN IF NOT EXISTS help_text TEXT NULL,
    ADD COLUMN IF NOT EXISTS default_value TEXT NULL,
    ADD COLUMN IF NOT EXISTS width_cols INTEGER NOT NULL DEFAULT 6,
    ADD COLUMN IF NOT EXISTS min_length INTEGER NULL,
    ADD COLUMN IF NOT EXISTS max_length INTEGER NULL,
    ADD COLUMN IF NOT EXISTS min_value NUMERIC NULL,
    ADD COLUMN IF NOT EXISTS max_value NUMERIC NULL,
    ADD COLUMN IF NOT EXISTS error_message TEXT NULL,
    ADD COLUMN IF NOT EXISTS conditional_logic JSONB NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS step_number INTEGER NOT NULL DEFAULT 1,
    ADD COLUMN IF NOT EXISTS icon_name TEXT NULL;

ALTER TABLE public.website_form_fields DROP CONSTRAINT IF EXISTS website_form_fields_field_type_check;
ALTER TABLE public.website_form_fields ADD CONSTRAINT website_form_fields_field_type_check CHECK (
    field_type IN (
        'text','textarea','email','phone','number','url','date','time',
        'select','radio','checkbox','multi_select','yes_no','file','image',
        'heading','paragraph','divider','hidden','consent','address'
    )
);

-- Allow full CMS menu types including footer_quick, footer_academics, footer_admissions, utility, mobile, custom
ALTER TABLE public.website_navigation_menus DROP CONSTRAINT IF EXISTS website_navigation_menus_menu_key_check;

-- -----------------------------------------------------------------------------
-- 2. New Normalized CMS Settings, Role Permissions, SEO Keywords & Audit Tables
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.website_cms_settings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE CASCADE,
    general_settings JSONB NOT NULL DEFAULT '{
        "site_language": "en",
        "timezone": "Asia/Kolkata",
        "academic_session": "2026-27",
        "maintenance_mode": false,
        "allow_site_search": true,
        "multi_language": false,
        "cookie_consent": true,
        "accessibility_tools": true
    }'::jsonb,
    contact_social_settings JSONB NOT NULL DEFAULT '{}'::jsonb,
    content_display_settings JSONB NOT NULL DEFAULT '{
        "items_per_page": 10,
        "enable_comments": false,
        "enable_sharing": true,
        "show_author": true,
        "show_published_date": true,
        "related_content_auto": true,
        "default_fallback_image": "/api/v1/public/media-asset/campus_front_banner.png"
    }'::jsonb,
    default_seo_settings JSONB NOT NULL DEFAULT '{
        "meta_title": "",
        "meta_description": "",
        "keywords": []
    }'::jsonb,
    notification_preferences JSONB NOT NULL DEFAULT '{
        "new_enquiry_email": true,
        "new_enquiry_inapp": true,
        "form_submission_email": true,
        "content_approval_alert": true,
        "content_rejection_alert": true,
        "content_publish_alert": true,
        "event_registration_alert": true,
        "media_upload_alert": false,
        "system_alert": true
    }'::jsonb,
    workflow_settings JSONB NOT NULL DEFAULT '{
        "page_approval_required": false,
        "content_approval_required": false,
        "media_approval_required": false,
        "multi_level_approval": false,
        "auto_assign_enquiries": true,
        "default_reviewer_role": "approver",
        "approval_deadline_hours": 48
    }'::jsonb,
    integrations_config JSONB NOT NULL DEFAULT '{
        "ga4": {"enabled": false, "measurement_id": "", "status": "not_configured"},
        "search_console": {"enabled": false, "property_url": "", "status": "not_configured"},
        "recaptcha": {"enabled": false, "site_key": "", "status": "not_configured"},
        "smtp": {"enabled": false, "from_email": "", "status": "not_configured"},
        "google_maps": {"enabled": false, "status": "not_configured"}
    }'::jsonb,
    security_settings JSONB NOT NULL DEFAULT '{
        "enable_two_factor_cms": true,
        "restrict_by_ip": false,
        "allowed_ips": [],
        "session_timeout_minutes": 60,
        "password_policy": "strong"
    }'::jsonb,
    webhooks_config JSONB NOT NULL DEFAULT '[]'::jsonb,
    custom_code_sandbox JSONB NOT NULL DEFAULT '{"head_meta":"","footer_note":""}'::jsonb,
    last_published_at TIMESTAMPTZ NULL,
    updated_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_wcs_scope
    ON public.website_cms_settings (institute_id, COALESCE(campus_id, '00000000-0000-0000-0000-000000000000'::uuid));

CREATE TABLE IF NOT EXISTS public.website_cms_role_permissions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    role_code TEXT NOT NULL,
    role_label TEXT NOT NULL,
    can_view_pages BOOLEAN NOT NULL DEFAULT TRUE,
    can_create_pages BOOLEAN NOT NULL DEFAULT FALSE,
    can_edit_pages BOOLEAN NOT NULL DEFAULT FALSE,
    can_publish_pages BOOLEAN NOT NULL DEFAULT FALSE,
    can_create_content BOOLEAN NOT NULL DEFAULT FALSE,
    can_approve_content BOOLEAN NOT NULL DEFAULT FALSE,
    can_manage_media BOOLEAN NOT NULL DEFAULT FALSE,
    can_manage_forms BOOLEAN NOT NULL DEFAULT FALSE,
    can_manage_seo BOOLEAN NOT NULL DEFAULT FALSE,
    can_manage_settings BOOLEAN NOT NULL DEFAULT FALSE,
    updated_by UUID NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_wcrp_inst_role
    ON public.website_cms_role_permissions (institute_id, LOWER(role_code));

CREATE TABLE IF NOT EXISTS public.website_cms_config_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    version_number INTEGER NOT NULL,
    snapshot JSONB NOT NULL,
    change_note TEXT NULL,
    created_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.website_cms_keywords (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID NULL REFERENCES public.campuses(id) ON DELETE SET NULL,
    keyword TEXT NOT NULL,
    category TEXT NOT NULL DEFAULT 'general',
    target_url TEXT NOT NULL DEFAULT '/',
    impressions INTEGER NULL,
    clicks INTEGER NULL,
    ctr NUMERIC(6,2) NULL,
    avg_position NUMERIC(6,2) NULL,
    last_synced_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_wck_inst_kw
    ON public.website_cms_keywords (institute_id, LOWER(keyword));

CREATE TABLE IF NOT EXISTS public.website_seo_audits (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    score INTEGER NOT NULL DEFAULT 0,
    summary JSONB NOT NULL DEFAULT '{}'::jsonb,
    issues JSONB NOT NULL DEFAULT '[]'::jsonb,
    audited_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_wsa_inst_time
    ON public.website_seo_audits (institute_id, created_at DESC);

-- -----------------------------------------------------------------------------
-- 3. Complete Visual Page Builder Section Templates (All Categories)
-- -----------------------------------------------------------------------------
INSERT INTO public.website_section_templates (section_type, display_name, category, description, default_config, sort_order)
VALUES
    ('heading_block', 'Heading', 'basic', 'Standalone section heading & eyebrow badge.', '{"eyebrow":"","title":"Section Heading","subtitle":""}'::jsonb, 101),
    ('image_block', 'Image', 'basic', 'Single responsive image with caption and alignment.', '{"image_url":"","caption":"","alt_text":"","aspect":"16:9"}'::jsonb, 102),
    ('divider_block', 'Divider', 'basic', 'Clean horizontal section divider.', '{"thickness":1,"color":"#DDE6F2"}'::jsonb, 103),
    ('spacer_block', 'Spacer', 'basic', 'Configurable vertical whitespace.', '{"height_px":32}'::jsonb, 104),
    ('button_cta', 'Button', 'basic', 'Primary or outlined action button.', '{"label":"Learn More","route":"/about","variant":"primary"}'::jsonb, 105),
    ('hero_carousel', 'Hero Carousel', 'hero', 'Multi-slide institutional hero banner with CTAs.', '{"slides":[],"highlights":[]}'::jsonb, 106),
    ('text_image', 'Text & Image', 'content', 'Text column on left with featured photo on right.', '{"title":"","body":"","bullets":[],"image_url":""}'::jsonb, 107),
    ('two_col_content', 'Two-Column Content', 'content', 'Balanced two-column editorial cards.', '{"title":"","columns":[{"title":"","body":""},{"title":"","body":""}]}'::jsonb, 108),
    ('three_col_content', 'Three-Column Content', 'content', 'Three-column card showcase grid.', '{"title":"","columns":[{"title":"","body":""},{"title":"","body":""},{"title":"","body":""}]}'::jsonb, 109),
    ('quote_block', 'Quote', 'content', 'Highlighted institutional quote & attribution.', '{"quote":"","author":"","role":""}'::jsonb, 110),
    ('achievements_grid', 'Achievements', 'institute', 'Institutional & student achievements showcase.', '{"title":"Our Achievements","limit":6}'::jsonb, 111),
    ('accreditation_grid', 'Accreditations', 'institute', 'Affiliations & recognitions grid.', '{"title":"Accreditations & Affiliations"}'::jsonb, 112),
    ('grade_cards', 'Grade Cards', 'institute', 'Stage-wise grade cards linked to curriculum.', '{"title":"Grade-wise Learning"}'::jsonb, 113),
    ('student_support', 'Student Support', 'institute', 'Counselling, mentorship and support cards.', '{"title":"Student Support"}'::jsonb, 114),
    ('sports_grid', 'Sports & Fitness', 'campus_life', 'Sports programmes & athletic facilities.', '{"title":"Sports & Fitness"}'::jsonb, 115),
    ('clubs_grid', 'Clubs & Societies', 'campus_life', 'Student clubs, societies & co-curricular groups.', '{"title":"Clubs & Societies"}'::jsonb, 116),
    ('student_life_grid', 'Campus Life', 'campus_life', 'Co-curricular activities & vibrant student life.', '{"title":"Campus Life"}'::jsonb, 117),
    ('facilities_grid', 'Facilities Showcase', 'facilities', 'Classrooms, labs, library, transport & safety facilities.', '{"title":"Campus Facilities","category":"all"}'::jsonb, 118),
    ('announcements_list', 'Announcements & Notices', 'dynamic', 'Latest published notices & circulars.', '{"title":"Announcements & Circulars","limit":6}'::jsonb, 119),
    ('enquiry_form', 'Enquiry / Custom Form', 'conversion', 'Embeds any active CMS form from Forms Builder.', '{"form_slug":"general-enquiry","title":"Send an Enquiry"}'::jsonb, 120),
    ('campus_visit_cta', 'Campus Visit Banner', 'conversion', 'Schedule a guided campus tour invitation.', '{"title":"Book a Campus Tour","cta_label":"Schedule Visit","cta_route":"/contact"}'::jsonb, 121),
    ('newsletter_box', 'Newsletter Signup', 'conversion', 'Subscription capture box connected to newsletter list.', '{"title":"Stay Updated","subtitle":"Get circulars & admissions alerts."}'::jsonb, 122)
ON CONFLICT (section_type) DO UPDATE
    SET display_name = EXCLUDED.display_name,
        category = EXCLUDED.category,
        description = EXCLUDED.description;

-- -----------------------------------------------------------------------------
-- 4. Universal Website CMS Lookup Keys & Values Seeding Function
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_seed_lookups(p_institute_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    r RECORD;
    v_key_id UUID;
BEGIN
    IF p_institute_id IS NULL THEN
        RETURN;
    END IF;

    FOR r IN
        SELECT * FROM (VALUES
        ('CMS_PAGE_CATEGORY', 'Website Page Category', 'Categories for organizing Website CMS pages.', 'folder_outlined', 'main', 'Main Pages', 10, 'Home & core landing pages'),
        ('CMS_PAGE_CATEGORY', 'Website Page Category', 'Categories for organizing Website CMS pages.', 'folder_outlined', 'about', 'About Us', 20, 'School profile, principal, leadership, history'),
        ('CMS_PAGE_CATEGORY', 'Website Page Category', 'Categories for organizing Website CMS pages.', 'folder_outlined', 'academics', 'Academics', 30, 'Curriculum, grades, assessment, calendar'),
        ('CMS_PAGE_CATEGORY', 'Website Page Category', 'Categories for organizing Website CMS pages.', 'folder_outlined', 'admissions', 'Admissions', 40, 'Process, eligibility, fees, apply, track'),
        ('CMS_PAGE_CATEGORY', 'Website Page Category', 'Categories for organizing Website CMS pages.', 'folder_outlined', 'campus_life', 'Campus Life', 50, 'Sports, clubs, arts, trips, student life'),
        ('CMS_PAGE_CATEGORY', 'Website Page Category', 'Categories for organizing Website CMS pages.', 'folder_outlined', 'facilities', 'Facilities', 60, 'Classrooms, labs, library, transport, cafeteria'),
        ('CMS_PAGE_CATEGORY', 'Website Page Category', 'Categories for organizing Website CMS pages.', 'folder_outlined', 'news_events', 'News & Events', 70, 'News, events, achievements, careers'),
        ('CMS_PAGE_CATEGORY', 'Website Page Category', 'Categories for organizing Website CMS pages.', 'folder_outlined', 'contact', 'Contact', 80, 'Contact directory, campus map & form'),
        ('CMS_PAGE_CATEGORY', 'Website Page Category', 'Categories for organizing Website CMS pages.', 'folder_outlined', 'custom', 'Custom Pages', 90, 'Custom pages built by admin'),

        ('CMS_PAGE_TYPE', 'Website Page Type', 'Structural layout type of a website page.', 'view_quilt_outlined', 'homepage', 'Homepage', 10, 'Primary institute homepage'),
        ('CMS_PAGE_TYPE', 'Website Page Type', 'Structural layout type of a website page.', 'view_quilt_outlined', 'landing', 'Landing', 20, 'Section landing page'),
        ('CMS_PAGE_TYPE', 'Website Page Type', 'Structural layout type of a website page.', 'view_quilt_outlined', 'standard', 'Standard', 30, 'Editorial / standard subpage'),
        ('CMS_PAGE_TYPE', 'Website Page Type', 'Structural layout type of a website page.', 'view_quilt_outlined', 'listing', 'Listing', 40, 'Directory or listing page'),
        ('CMS_PAGE_TYPE', 'Website Page Type', 'Structural layout type of a website page.', 'view_quilt_outlined', 'form', 'Form / Journey', 50, 'Interactive application or form page'),
        ('CMS_PAGE_TYPE', 'Website Page Type', 'Structural layout type of a website page.', 'view_quilt_outlined', 'custom', 'Custom', 60, 'Builder-composed custom page'),

        ('CMS_WORKFLOW_STATUS', 'CMS Workflow Status', 'Publishing lifecycle state for pages & content.', 'published_with_changes', 'published', 'Published', 10, 'Live on public website'),
        ('CMS_WORKFLOW_STATUS', 'CMS Workflow Status', 'Publishing lifecycle state for pages & content.', 'published_with_changes', 'draft', 'Draft', 20, 'Private editing draft'),
        ('CMS_WORKFLOW_STATUS', 'CMS Workflow Status', 'Publishing lifecycle state for pages & content.', 'published_with_changes', 'in_review', 'In Review', 30, 'Submitted for reviewer approval'),
        ('CMS_WORKFLOW_STATUS', 'CMS Workflow Status', 'Publishing lifecycle state for pages & content.', 'published_with_changes', 'approved', 'Approved', 40, 'Approved for publishing'),
        ('CMS_WORKFLOW_STATUS', 'CMS Workflow Status', 'Publishing lifecycle state for pages & content.', 'published_with_changes', 'scheduled', 'Scheduled', 50, 'Scheduled for future visibility'),
        ('CMS_WORKFLOW_STATUS', 'CMS Workflow Status', 'Publishing lifecycle state for pages & content.', 'published_with_changes', 'archived', 'Archived', 60, 'Archived and hidden from public'),

        ('CMS_SECTION_CATEGORY', 'Page Builder Section Category', 'Categories in visual builder section library.', 'widgets_outlined', 'all', 'All Sections', 10, 'Show all templates'),
        ('CMS_SECTION_CATEGORY', 'Page Builder Section Category', 'Categories in visual builder section library.', 'widgets_outlined', 'basic', 'Basic', 20, 'Headings, rich text, image, spacer, CTA'),
        ('CMS_SECTION_CATEGORY', 'Page Builder Section Category', 'Categories in visual builder section library.', 'widgets_outlined', 'hero', 'Hero', 30, 'Full/split hero banners & carousels'),
        ('CMS_SECTION_CATEGORY', 'Page Builder Section Category', 'Categories in visual builder section library.', 'widgets_outlined', 'content', 'Content', 40, 'Editorial, feature grids, stats, timelines'),
        ('CMS_SECTION_CATEGORY', 'Page Builder Section Category', 'Categories in visual builder section library.', 'widgets_outlined', 'institute', 'Institute', 50, 'Principal, leadership, accreditations, academics'),
        ('CMS_SECTION_CATEGORY', 'Page Builder Section Category', 'Categories in visual builder section library.', 'widgets_outlined', 'campus_life', 'Campus Life', 60, 'Sports, clubs, gallery, testimonials'),
        ('CMS_SECTION_CATEGORY', 'Page Builder Section Category', 'Categories in visual builder section library.', 'widgets_outlined', 'facilities', 'Facilities', 70, 'Campus facilities & infrastructure'),
        ('CMS_SECTION_CATEGORY', 'Page Builder Section Category', 'Categories in visual builder section library.', 'widgets_outlined', 'dynamic', 'Dynamic Content', 80, 'Live DB news, events, FAQs, downloads'),
        ('CMS_SECTION_CATEGORY', 'Page Builder Section Category', 'Categories in visual builder section library.', 'widgets_outlined', 'conversion', 'Conversion', 90, 'Apply CTA, forms, newsletter'),

        ('CMS_CONTENT_TYPE', 'CMS Content Type', 'Managed public website content types.', 'article_outlined', 'news', 'News & Articles', 10, 'School news stories & articles'),
        ('CMS_CONTENT_TYPE', 'CMS Content Type', 'Managed public website content types.', 'article_outlined', 'announcement', 'Announcements', 20, 'Circulars & public notices'),
        ('CMS_CONTENT_TYPE', 'CMS Content Type', 'Managed public website content types.', 'article_outlined', 'achievement', 'Achievements', 30, 'Awards & recognition'),
        ('CMS_CONTENT_TYPE', 'CMS Content Type', 'Managed public website content types.', 'article_outlined', 'leadership', 'Leadership', 40, 'Management & faculty leaders'),
        ('CMS_CONTENT_TYPE', 'CMS Content Type', 'Managed public website content types.', 'article_outlined', 'testimonial', 'Testimonials', 50, 'Parent, student & alumni quotes'),
        ('CMS_CONTENT_TYPE', 'CMS Content Type', 'Managed public website content types.', 'article_outlined', 'accreditation', 'Accreditations', 60, 'Board affiliations & certifications'),
        ('CMS_CONTENT_TYPE', 'CMS Content Type', 'Managed public website content types.', 'article_outlined', 'policy', 'Policies', 70, 'Published school policies & PDFs'),
        ('CMS_CONTENT_TYPE', 'CMS Content Type', 'Managed public website content types.', 'article_outlined', 'faq', 'FAQs', 80, 'Frequently asked questions'),
        ('CMS_CONTENT_TYPE', 'CMS Content Type', 'Managed public website content types.', 'article_outlined', 'principal_message', 'Principal Message', 90, 'Message from Head of Institution'),
        ('CMS_CONTENT_TYPE', 'CMS Content Type', 'Managed public website content types.', 'article_outlined', 'timeline', 'Our Journey', 100, 'Historical milestones timeline'),
        ('CMS_CONTENT_TYPE', 'CMS Content Type', 'Managed public website content types.', 'article_outlined', 'download', 'Download Forms', 110, 'Brochures & admission forms'),
        ('CMS_CONTENT_TYPE', 'CMS Content Type', 'Managed public website content types.', 'article_outlined', 'important_date', 'Important Dates', 120, 'Admission & academic dates'),

        ('CMS_CONTENT_CATEGORY', 'Content Classification', 'Topic category tags for CMS content.', 'label_outlined', 'Academics', 'Academics', 10, 'Academic topic'),
        ('CMS_CONTENT_CATEGORY', 'Content Classification', 'Topic category tags for CMS content.', 'label_outlined', 'Environment', 'Environment', 20, 'Green campus & sustainability'),
        ('CMS_CONTENT_CATEGORY', 'Content Classification', 'Topic category tags for CMS content.', 'label_outlined', 'Student Life', 'Student Life', 30, 'Student wellbeing & activities'),
        ('CMS_CONTENT_CATEGORY', 'Content Classification', 'Topic category tags for CMS content.', 'label_outlined', 'Sports', 'Sports', 40, 'Athletics & sports'),
        ('CMS_CONTENT_CATEGORY', 'Content Classification', 'Topic category tags for CMS content.', 'label_outlined', 'Cultural', 'Cultural', 50, 'Arts, music & cultural'),
        ('CMS_CONTENT_CATEGORY', 'Content Classification', 'Topic category tags for CMS content.', 'label_outlined', 'Achievements', 'Achievements', 60, 'Awards & competitions'),
        ('CMS_CONTENT_CATEGORY', 'Content Classification', 'Topic category tags for CMS content.', 'label_outlined', 'Admissions', 'Admissions', 70, 'Admission updates'),
        ('CMS_CONTENT_CATEGORY', 'Content Classification', 'Topic category tags for CMS content.', 'label_outlined', 'Governance', 'Governance', 80, 'Policies & compliance'),

        ('CMS_MEDIA_TYPE', 'Media Asset Type', 'Media type classification.', 'perm_media_outlined', 'image', 'Images', 10, 'PNG, JPG, WebP images'),
        ('CMS_MEDIA_TYPE', 'Media Asset Type', 'Media type classification.', 'perm_media_outlined', 'video', 'Videos', 20, 'Campus tours & event videos'),
        ('CMS_MEDIA_TYPE', 'Media Asset Type', 'Media type classification.', 'perm_media_outlined', 'document', 'Documents', 30, 'PDF brochures, policies & forms'),
        ('CMS_MEDIA_TYPE', 'Media Asset Type', 'Media type classification.', 'perm_media_outlined', 'other', 'Other Files', 40, 'General assets'),

        ('CMS_NAV_MENU_TYPE', 'Navigation Menu Type', 'Public website menu locations.', 'menu_outlined', 'header', 'Main Navigation', 10, 'Primary header menu'),
        ('CMS_NAV_MENU_TYPE', 'Navigation Menu Type', 'Public website menu locations.', 'menu_outlined', 'utility', 'Top Utility Menu', 20, 'Utility portal links bar'),
        ('CMS_NAV_MENU_TYPE', 'Navigation Menu Type', 'Public website menu locations.', 'menu_outlined', 'footer_quick', 'Footer Quick Links', 30, 'Footer company/about links'),
        ('CMS_NAV_MENU_TYPE', 'Navigation Menu Type', 'Public website menu locations.', 'menu_outlined', 'footer_academics', 'Footer Academic Links', 40, 'Footer academic links'),
        ('CMS_NAV_MENU_TYPE', 'Navigation Menu Type', 'Public website menu locations.', 'menu_outlined', 'footer_admissions', 'Footer Admission Links', 50, 'Footer admissions links'),
        ('CMS_NAV_MENU_TYPE', 'Navigation Menu Type', 'Public website menu locations.', 'menu_outlined', 'mobile', 'Mobile Menu', 60, 'Mobile drawer menu'),

        ('CMS_NAV_LINK_TYPE', 'Menu Link Type', 'Link behavior of a menu item.', 'link_rounded', 'internal', 'Internal Page', 10, 'Links to an internal CMS page'),
        ('CMS_NAV_LINK_TYPE', 'Menu Link Type', 'Link behavior of a menu item.', 'link_rounded', 'page', 'Page', 20, 'Links directly to page route'),
        ('CMS_NAV_LINK_TYPE', 'Menu Link Type', 'Link behavior of a menu item.', 'link_rounded', 'external', 'External URL', 30, 'Opens an external destination'),
        ('CMS_NAV_LINK_TYPE', 'Menu Link Type', 'Link behavior of a menu item.', 'link_rounded', 'section', 'Page Section Anchor', 40, 'Scrolls to an anchor section'),

        ('CMS_FONT_FAMILY', 'Website Font Family', 'Typography font options for Theme Builder.', 'font_download_outlined', 'Plus Jakarta Sans', 'Plus Jakarta Sans', 10, 'Clean geometric UI sans'),
        ('CMS_FONT_FAMILY', 'Website Font Family', 'Typography font options for Theme Builder.', 'font_download_outlined', 'Poppins', 'Poppins', 20, 'Modern geometric heading font'),
        ('CMS_FONT_FAMILY', 'Website Font Family', 'Typography font options for Theme Builder.', 'font_download_outlined', 'Inter', 'Inter', 30, 'High-legibility UI body font'),
        ('CMS_FONT_FAMILY', 'Website Font Family', 'Typography font options for Theme Builder.', 'font_download_outlined', 'Roboto', 'Roboto', 40, 'Classic crisp sans'),
        ('CMS_FONT_FAMILY', 'Website Font Family', 'Typography font options for Theme Builder.', 'font_download_outlined', 'Lato', 'Lato', 50, 'Warm humanist sans'),
        ('CMS_FONT_FAMILY', 'Website Font Family', 'Typography font options for Theme Builder.', 'font_download_outlined', 'Montserrat', 'Montserrat', 60, 'Bold display sans'),
        ('CMS_FONT_FAMILY', 'Website Font Family', 'Typography font options for Theme Builder.', 'font_download_outlined', 'Merriweather', 'Merriweather', 70, 'Academic editorial serif'),

        ('CMS_THEME_PRESET', 'Theme Preset', 'Starter branding color themes.', 'palette_outlined', 'classic_blue', 'Classic Blue', 10, '#1D63DC / #0B3A82'),
        ('CMS_THEME_PRESET', 'Theme Preset', 'Starter branding color themes.', 'palette_outlined', 'modern_blue', 'Modern Blue', 20, '#2563EB / #0F172A'),
        ('CMS_THEME_PRESET', 'Theme Preset', 'Starter branding color themes.', 'palette_outlined', 'emerald_green', 'Emerald Campus', 30, '#059669 / #064E3B'),
        ('CMS_THEME_PRESET', 'Theme Preset', 'Starter branding color themes.', 'palette_outlined', 'royal_purple', 'Royal Academy', 40, '#7C3AED / #4C1D95'),
        ('CMS_THEME_PRESET', 'Theme Preset', 'Starter branding color themes.', 'palette_outlined', 'warm_amber', 'Heritage Amber', 50, '#D97706 / #78350F'),
        ('CMS_THEME_PRESET', 'Theme Preset', 'Starter branding color themes.', 'palette_outlined', 'minimal_teal', 'Minimal Teal', 60, '#0D9488 / #134E4A'),

        ('CMS_FORM_TYPE', 'Website Form Type', 'Purpose classification for dynamic website forms.', 'dynamic_form_outlined', 'general', 'General Enquiry', 10, 'General enquiries'),
        ('CMS_FORM_TYPE', 'Website Form Type', 'Purpose classification for dynamic website forms.', 'dynamic_form_outlined', 'admission', 'Admission Enquiry', 20, 'Student admission leads'),
        ('CMS_FORM_TYPE', 'Website Form Type', 'Purpose classification for dynamic website forms.', 'dynamic_form_outlined', 'visit', 'Campus Visit', 30, 'Guided campus tour booking'),
        ('CMS_FORM_TYPE', 'Website Form Type', 'Purpose classification for dynamic website forms.', 'dynamic_form_outlined', 'event', 'Event Registration', 40, 'Event & competition signups'),
        ('CMS_FORM_TYPE', 'Website Form Type', 'Purpose classification for dynamic website forms.', 'dynamic_form_outlined', 'feedback', 'Feedback & Suggestions', 50, 'Parent/community feedback'),
        ('CMS_FORM_TYPE', 'Website Form Type', 'Purpose classification for dynamic website forms.', 'dynamic_form_outlined', 'contact', 'Contact Us', 60, 'Public contact form'),
        ('CMS_FORM_TYPE', 'Website Form Type', 'Purpose classification for dynamic website forms.', 'dynamic_form_outlined', 'newsletter', 'Newsletter', 70, 'Subscription form'),
        ('CMS_FORM_TYPE', 'Website Form Type', 'Purpose classification for dynamic website forms.', 'dynamic_form_outlined', 'custom', 'Custom Form', 80, 'Custom built form'),

        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'text', 'Single Line Text', 10, 'Short text input'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'textarea', 'Multi-line Text', 20, 'Long text area'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'email', 'Email Address', 30, 'Validated email input'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'phone', 'Phone Number', 40, 'Telephone number input'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'number', 'Number', 50, 'Numeric value'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'url', 'URL', 60, 'Web URL link'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'date', 'Date Picker', 70, 'Calendar date'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'time', 'Time Picker', 80, 'Clock time'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'select', 'Dropdown (Select)', 90, 'Single-choice dropdown'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'radio', 'Radio Buttons', 100, 'Single-choice radio group'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'checkbox', 'Checkboxes', 110, 'Multiple checkbox toggle'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'multi_select', 'Multi-select', 120, 'Multi-option selector'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'yes_no', 'Yes / No', 130, 'Binary choice'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'file', 'File Upload', 140, 'Document upload'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'image', 'Image Upload', 150, 'Photo upload'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'consent', 'Consent Checkbox', 160, 'Privacy / terms consent'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'address', 'Address Block', 170, 'Structured postal address'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'heading', 'Section Heading', 180, 'Visual divider heading'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'paragraph', 'Paragraph Text', 190, 'Informational notice text'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'divider', 'Divider Line', 200, 'Horizontal divider'),
        ('CMS_FORM_FIELD_TYPE', 'Form Builder Field Type', 'Supported field types in Form Builder.', 'input_rounded', 'hidden', 'Hidden Field', 210, 'Non-visible tracking field'),

        ('CMS_FORM_CONDITION_OP', 'Form Condition Operator', 'Conditional field visibility operators.', 'rule_rounded', 'equals', 'Equals', 10, 'Exact match'),
        ('CMS_FORM_CONDITION_OP', 'Form Condition Operator', 'Conditional field visibility operators.', 'rule_rounded', 'not_equals', 'Does not equal', 20, 'Non-match'),
        ('CMS_FORM_CONDITION_OP', 'Form Condition Operator', 'Conditional field visibility operators.', 'rule_rounded', 'contains', 'Contains', 30, 'Substring match'),
        ('CMS_FORM_CONDITION_OP', 'Form Condition Operator', 'Conditional field visibility operators.', 'rule_rounded', 'gt', 'Greater than', 40, 'Numeric > comparison'),
        ('CMS_FORM_CONDITION_OP', 'Form Condition Operator', 'Conditional field visibility operators.', 'rule_rounded', 'lt', 'Less than', 50, 'Numeric < comparison'),

        ('CMS_ENQUIRY_STATUS', 'Website Enquiry Status', 'Workflow status of public website enquiries.', 'mark_email_read_outlined', 'new', 'New', 10, 'Newly submitted enquiry'),
        ('CMS_ENQUIRY_STATUS', 'Website Enquiry Status', 'Workflow status of public website enquiries.', 'mark_email_read_outlined', 'open', 'Open', 20, 'Acknowledged and open'),
        ('CMS_ENQUIRY_STATUS', 'Website Enquiry Status', 'Workflow status of public website enquiries.', 'mark_email_read_outlined', 'assigned', 'Assigned', 30, 'Assigned to staff or team'),
        ('CMS_ENQUIRY_STATUS', 'Website Enquiry Status', 'Workflow status of public website enquiries.', 'mark_email_read_outlined', 'in_progress', 'In Progress', 40, 'Actively being handled'),
        ('CMS_ENQUIRY_STATUS', 'Website Enquiry Status', 'Workflow status of public website enquiries.', 'mark_email_read_outlined', 'waiting_response', 'Waiting for Response', 50, 'Awaiting parent/visitor reply'),
        ('CMS_ENQUIRY_STATUS', 'Website Enquiry Status', 'Workflow status of public website enquiries.', 'mark_email_read_outlined', 'resolved', 'Resolved', 60, 'Resolved satisfactorily'),
        ('CMS_ENQUIRY_STATUS', 'Website Enquiry Status', 'Workflow status of public website enquiries.', 'mark_email_read_outlined', 'closed', 'Closed', 70, 'Closed enquiry'),

        ('CMS_ENQUIRY_DEPARTMENT', 'Enquiry Handling Team', 'Departments/teams for assigning enquiries.', 'groups_outlined', 'Admission Team', 'Admission Team', 10, 'Admissions desk'),
        ('CMS_ENQUIRY_DEPARTMENT', 'Enquiry Handling Team', 'Departments/teams for assigning enquiries.', 'groups_outlined', 'Front Office', 'Front Office', 20, 'Reception & campus tours'),
        ('CMS_ENQUIRY_DEPARTMENT', 'Enquiry Handling Team', 'Departments/teams for assigning enquiries.', 'groups_outlined', 'Academic Desk', 'Academic Desk', 30, 'Curriculum & classes'),
        ('CMS_ENQUIRY_DEPARTMENT', 'Enquiry Handling Team', 'Departments/teams for assigning enquiries.', 'groups_outlined', 'Transport Cell', 'Transport Cell', 40, 'Bus routes & transport'),
        ('CMS_ENQUIRY_DEPARTMENT', 'Enquiry Handling Team', 'Departments/teams for assigning enquiries.', 'groups_outlined', 'Events Team', 'Events Team', 50, 'School events & competitions'),
        ('CMS_ENQUIRY_DEPARTMENT', 'Enquiry Handling Team', 'Departments/teams for assigning enquiries.', 'groups_outlined', 'Support Team', 'Support Team', 60, 'General enquiries & support'),

        ('CMS_ANALYTICS_RANGE', 'Analytics Date Range', 'Date window filter options for CMS analytics.', 'date_range_outlined', '1', 'Today', 10, 'Last 24 hours'),
        ('CMS_ANALYTICS_RANGE', 'Analytics Date Range', 'Date window filter options for CMS analytics.', 'date_range_outlined', '2', 'Yesterday', 20, 'Previous day'),
        ('CMS_ANALYTICS_RANGE', 'Analytics Date Range', 'Date window filter options for CMS analytics.', 'date_range_outlined', '7', 'Last 7 Days', 30, 'Past week'),
        ('CMS_ANALYTICS_RANGE', 'Analytics Date Range', 'Date window filter options for CMS analytics.', 'date_range_outlined', '30', 'Last 30 Days', 40, 'Past 30 days'),
        ('CMS_ANALYTICS_RANGE', 'Analytics Date Range', 'Date window filter options for CMS analytics.', 'date_range_outlined', '90', 'Last 90 Days', 50, 'Past quarter'),

        ('CMS_ROBOTS_DIRECTIVE', 'SEO Robots Directive', 'Search engine crawler directives.', 'travel_explore_outlined', 'index, follow', 'Index & Follow (Recommended)', 10, 'Allow search indexing and link crawling'),
        ('CMS_ROBOTS_DIRECTIVE', 'SEO Robots Directive', 'Search engine crawler directives.', 'travel_explore_outlined', 'noindex, follow', 'No Index, Follow', 20, 'Exclude page from search index'),
        ('CMS_ROBOTS_DIRECTIVE', 'SEO Robots Directive', 'Search engine crawler directives.', 'travel_explore_outlined', 'index, nofollow', 'Index, No Follow', 30, 'Index page without following links'),
        ('CMS_ROBOTS_DIRECTIVE', 'SEO Robots Directive', 'Search engine crawler directives.', 'travel_explore_outlined', 'noindex, nofollow', 'No Index, No Follow', 40, 'Block indexing and crawling'),

        ('CMS_LANGUAGE', 'Website Language', 'Default public portal languages.', 'language_outlined', 'en', 'English', 10, 'English (Default)'),
        ('CMS_LANGUAGE', 'Website Language', 'Default public portal languages.', 'language_outlined', 'hi', 'Hindi', 20, 'Hindi'),
        ('CMS_LANGUAGE', 'Website Language', 'Default public portal languages.', 'language_outlined', 'en-GB', 'English (UK)', 30, 'British English'),

        ('CMS_TIMEZONE', 'Website Timezone', 'Display timezone for scheduled publishing & events.', 'schedule_outlined', 'Asia/Kolkata', '(UTC+05:30) India Standard Time', 10, 'IST'),
        ('CMS_TIMEZONE', 'Website Timezone', 'Display timezone for scheduled publishing & events.', 'schedule_outlined', 'UTC', '(UTC+00:00) Coordinated Universal Time', 20, 'UTC'),
        ('CMS_TIMEZONE', 'Website Timezone', 'Display timezone for scheduled publishing & events.', 'schedule_outlined', 'Asia/Dubai', '(UTC+04:00) Gulf Standard Time', 30, 'GST'),

        ('CMS_PASSWORD_POLICY', 'CMS Security Password Policy', 'Password strength requirement for CMS administrators.', 'security_outlined', 'strong', 'Strong (Recommended)', 10, 'Min 10 chars with mixed case & symbol'),
        ('CMS_PASSWORD_POLICY', 'CMS Security Password Policy', 'Password strength requirement for CMS administrators.', 'security_outlined', 'strict', 'Strict Enterprise', 20, 'Min 12 chars + rotation + MFA'),
        ('CMS_PASSWORD_POLICY', 'CMS Security Password Policy', 'Password strength requirement for CMS administrators.', 'security_outlined', 'standard', 'Standard', 30, 'Min 8 characters'),

        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'home', 'Home', 10, 'Home icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'info_outline', 'Info', 20, 'About / Info icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'school', 'School / Academics', 30, 'Academic cap icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'how_to_reg', 'Admissions', 40, 'Registration icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'celebration', 'Campus Life', 50, 'Campus events & life'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'domain', 'Facilities', 60, 'Campus buildings & facilities'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'article', 'News & Articles', 70, 'News icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'call', 'Contact', 80, 'Contact phone icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'menu_book', 'Curriculum', 90, 'Books / curriculum icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'sports_soccer', 'Sports', 100, 'Sports & fitness icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'local_library', 'Library', 110, 'Library icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'science', 'Laboratories', 120, 'Science lab icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'calendar_month', 'Calendar', 130, 'Calendar icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'verified', 'Accreditations', 140, 'Verified seal icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'policy', 'Policies', 150, 'Policy document icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'groups', 'Leadership / Team', 160, 'People group icon'),
        ('CMS_ICON_OPTION', 'CMS Navigation & Card Icon', 'Selectable icon identifiers.', 'interests_outlined', 'rocket_launch', 'Apply / CTA', 170, 'Action CTA icon'),

        ('CMS_CMS_ROLE', 'Website CMS Role', 'Roles configurable inside CMS Settings -> Permissions.', 'admin_panel_settings_outlined', 'institute_owner', 'Institute Owner', 10, 'Full control'),
        ('CMS_CMS_ROLE', 'Website CMS Role', 'Roles configurable inside CMS Settings -> Permissions.', 'admin_panel_settings_outlined', 'website_admin', 'Website Administrator', 20, 'Full CMS management'),
        ('CMS_CMS_ROLE', 'Website CMS Role', 'Roles configurable inside CMS Settings -> Permissions.', 'admin_panel_settings_outlined', 'content_editor', 'Content Editor', 30, 'Create & edit drafts'),
        ('CMS_CMS_ROLE', 'Website CMS Role', 'Roles configurable inside CMS Settings -> Permissions.', 'admin_panel_settings_outlined', 'approver', 'Approver', 40, 'Review & approve content'),
        ('CMS_CMS_ROLE', 'Website CMS Role', 'Roles configurable inside CMS Settings -> Permissions.', 'admin_panel_settings_outlined', 'media_manager', 'Media Manager', 50, 'Upload & organize media'),
        ('CMS_CMS_ROLE', 'Website CMS Role', 'Roles configurable inside CMS Settings -> Permissions.', 'admin_panel_settings_outlined', 'admission_manager', 'Admission Manager', 60, 'Manage admissions & enquiries'),
        ('CMS_CMS_ROLE', 'Website CMS Role', 'Roles configurable inside CMS Settings -> Permissions.', 'admin_panel_settings_outlined', 'seo_manager', 'SEO Manager', 70, 'SEO, keywords & sitemaps'),

        ('CMS_FACILITY_CATEGORY', 'Website Facility Category', 'Categories for campus facilities.', 'apartment_outlined', 'classrooms', 'Classrooms', 10, 'Smart & regular classrooms'),
        ('CMS_FACILITY_CATEGORY', 'Website Facility Category', 'Categories for campus facilities.', 'apartment_outlined', 'laboratories', 'Laboratories', 20, 'Science & computer labs'),
        ('CMS_FACILITY_CATEGORY', 'Website Facility Category', 'Categories for campus facilities.', 'apartment_outlined', 'library', 'Library', 30, 'Library & digital resources'),
        ('CMS_FACILITY_CATEGORY', 'Website Facility Category', 'Categories for campus facilities.', 'apartment_outlined', 'sports', 'Sports Facilities', 40, 'Playgrounds, courts & swimming'),
        ('CMS_FACILITY_CATEGORY', 'Website Facility Category', 'Categories for campus facilities.', 'apartment_outlined', 'arts_spaces', 'Arts & Culture Spaces', 50, 'Auditorium, music & dance studios'),
        ('CMS_FACILITY_CATEGORY', 'Website Facility Category', 'Categories for campus facilities.', 'apartment_outlined', 'technology', 'Technology & ICT', 60, 'Campus Wi-Fi, robotics & ICT'),
        ('CMS_FACILITY_CATEGORY', 'Website Facility Category', 'Categories for campus facilities.', 'apartment_outlined', 'health_safety', 'Health & Safety', 70, 'Infirmary & medical care'),
        ('CMS_FACILITY_CATEGORY', 'Website Facility Category', 'Categories for campus facilities.', 'apartment_outlined', 'transport', 'Transport', 80, 'GPS school buses'),
        ('CMS_FACILITY_CATEGORY', 'Website Facility Category', 'Categories for campus facilities.', 'apartment_outlined', 'cafeteria', 'Cafeteria', 90, 'Dining hall & healthy meals'),
        ('CMS_FACILITY_CATEGORY', 'Website Facility Category', 'Categories for campus facilities.', 'apartment_outlined', 'campus_security', 'Campus & Security', 100, 'CCTV, access control & guards'),

        ('CMS_CAMPUS_LIFE_TYPE', 'Campus Life Section Type', 'Sections inside Campus Life.', 'celebration_outlined', 'co_curricular', 'Co-curricular Activities', 10, 'Co-curricular programmes'),
        ('CMS_CAMPUS_LIFE_TYPE', 'Campus Life Section Type', 'Sections inside Campus Life.', 'celebration_outlined', 'sports', 'Sports & Fitness', 20, 'Indoor & outdoor sports'),
        ('CMS_CAMPUS_LIFE_TYPE', 'Campus Life Section Type', 'Sections inside Campus Life.', 'celebration_outlined', 'club', 'Clubs & Societies', 30, 'Student clubs & societies'),
        ('CMS_CAMPUS_LIFE_TYPE', 'Campus Life Section Type', 'Sections inside Campus Life.', 'celebration_outlined', 'arts_culture', 'Arts & Culture', 40, 'Visual & performing arts'),
        ('CMS_CAMPUS_LIFE_TYPE', 'Campus Life Section Type', 'Sections inside Campus Life.', 'celebration_outlined', 'community_service', 'Community Service', 50, 'Outreach & volunteering'),
        ('CMS_CAMPUS_LIFE_TYPE', 'Campus Life Section Type', 'Sections inside Campus Life.', 'celebration_outlined', 'trip', 'Educational Trips', 60, 'Excursions & field trips'),
        ('CMS_CAMPUS_LIFE_TYPE', 'Campus Life Section Type', 'Sections inside Campus Life.', 'celebration_outlined', 'student_life', 'Student Life', 70, 'Daily student life & pastoral care')
        ) AS t(key_code, key_name, key_desc, key_icon, val_code, val_name, sort_ord, val_desc)
    LOOP
        INSERT INTO public.lookup_keys (institute_id, key_name, key_code, description, key_type, icon, status)
        VALUES (p_institute_id, r.key_name, r.key_code, r.key_desc, 'SYSTEM', r.key_icon, 'ACTIVE')
        ON CONFLICT (institute_id, key_code) WHERE deleted_at IS NULL
        DO UPDATE SET key_name = EXCLUDED.key_name, description = EXCLUDED.description, updated_at = NOW();

        SELECT id INTO v_key_id
        FROM public.lookup_keys
        WHERE institute_id = p_institute_id AND key_code = r.key_code AND deleted_at IS NULL
        LIMIT 1;

        IF v_key_id IS NOT NULL THEN
            INSERT INTO public.lookup_values (lookup_key_id, institute_id, value_name, value_code, description, status, sort_order)
            VALUES (v_key_id, p_institute_id, r.val_name, r.val_code, r.val_desc, 'ACTIVE', r.sort_ord)
            ON CONFLICT (lookup_key_id, value_code) WHERE deleted_at IS NULL
            DO UPDATE SET value_name = EXCLUDED.value_name, description = EXCLUDED.description, sort_order = EXCLUDED.sort_order, updated_at = NOW();
        END IF;
    END LOOP;

    -- Default CMS Role Permissions per institute (idempotent)
    INSERT INTO public.website_cms_role_permissions (
        institute_id, role_code, role_label, can_view_pages, can_create_pages, can_edit_pages,
        can_publish_pages, can_create_content, can_approve_content, can_manage_media,
        can_manage_forms, can_manage_seo, can_manage_settings
    )
    VALUES
        (p_institute_id, 'institute_owner', 'Institute Owner', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'website_admin', 'Website Administrator', TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE),
        (p_institute_id, 'content_editor', 'Content Editor', TRUE, TRUE, TRUE, FALSE, TRUE, FALSE, TRUE, FALSE, FALSE, FALSE),
        (p_institute_id, 'approver', 'Approver', TRUE, FALSE, TRUE, TRUE, FALSE, TRUE, FALSE, FALSE, FALSE, FALSE),
        (p_institute_id, 'media_manager', 'Media Manager', TRUE, FALSE, FALSE, FALSE, FALSE, FALSE, TRUE, FALSE, FALSE, FALSE),
        (p_institute_id, 'admission_manager', 'Admission Manager', TRUE, FALSE, TRUE, FALSE, TRUE, FALSE, FALSE, TRUE, FALSE, FALSE),
        (p_institute_id, 'seo_manager', 'SEO Manager', TRUE, FALSE, TRUE, FALSE, FALSE, FALSE, FALSE, FALSE, TRUE, FALSE)
    ON CONFLICT DO NOTHING;

    -- Default Media Folders per institute (only if none exist yet)
    IF NOT EXISTS (SELECT 1 FROM public.media_folders WHERE institute_id = p_institute_id) THEN
        INSERT INTO public.media_folders (institute_id, name, slug, sort_order) VALUES
            (p_institute_id, 'Homepage', 'homepage', 1),
            (p_institute_id, 'About Us', 'about-us', 2),
            (p_institute_id, 'Academics', 'academics', 3),
            (p_institute_id, 'Admissions', 'admissions', 4),
            (p_institute_id, 'Campus Life', 'campus-life', 5),
            (p_institute_id, 'Facilities', 'facilities', 6),
            (p_institute_id, 'News & Events', 'news-events', 7),
            (p_institute_id, 'Gallery', 'gallery', 8),
            (p_institute_id, 'Policies & Documents', 'policies-documents', 9),
            (p_institute_id, 'General', 'general', 10);
    END IF;
END;
$$;

-- Seed default CMS lookups, role permissions & media folders for all active institutes
DO $$
DECLARE
    v_inst RECORD;
BEGIN
    FOR v_inst IN SELECT id FROM public.institutes WHERE deleted_at IS NULL
    LOOP
        PERFORM public.fn_cms_seed_lookups(v_inst.id);
    END LOOP;
END;
$$;

-- New institutes receive lookups & default media folders automatically via
-- fn_cms_seed_lookups(p_institute_id) invoked inside fn_cms_get_dashboard.

COMMIT;
