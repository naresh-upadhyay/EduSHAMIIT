-- =============================================================================
-- Migration 085: Enterprise News & Events (Announcements + Achievements)
--                & Campus Life Birthday Celebrations (No Future Birthdays)
-- =============================================================================
-- 100% Idempotent, Multi-Tenant Isolated (institute_id + optional campus_id),
-- Reuse-first over notifications, profiles, media_assets, media_consent_records,
-- academic_classes, academic_sections, lookup_keys/lookup_values, website_content_items.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Extend public.notifications for Public Website Announcement toggle & sync
-- -----------------------------------------------------------------------------
ALTER TABLE public.notifications
    ADD COLUMN IF NOT EXISTS is_public BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS public_category TEXT,
    ADD COLUMN IF NOT EXISTS public_slug TEXT,
    ADD COLUMN IF NOT EXISTS public_short_description TEXT,
    ADD COLUMN IF NOT EXISTS public_featured_image_url TEXT,
    ADD COLUMN IF NOT EXISTS campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS academic_session TEXT;

CREATE INDEX IF NOT EXISTS idx_notifications_public_announce
    ON public.notifications (institute_id, is_public, status, created_at DESC)
    WHERE category = 'announcement';

-- -----------------------------------------------------------------------------
-- 2. Extend public.website_content_items with rich Announcement & Achievement metadata
-- -----------------------------------------------------------------------------
ALTER TABLE public.website_content_items
    ADD COLUMN IF NOT EXISTS source_notification_id UUID REFERENCES public.notifications(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS short_description TEXT,
    ADD COLUMN IF NOT EXISTS instructions_html TEXT,
    ADD COLUMN IF NOT EXISTS featured_image_url TEXT,
    ADD COLUMN IF NOT EXISTS thumbnail_url TEXT,
    ADD COLUMN IF NOT EXISTS priority TEXT NOT NULL DEFAULT 'normal',
    ADD COLUMN IF NOT EXISTS show_as_new BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS publish_from TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS publish_until TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS posted_by_department TEXT,
    ADD COLUMN IF NOT EXISTS seo_keywords TEXT[] NOT NULL DEFAULT '{}'::text[],
    ADD COLUMN IF NOT EXISTS seo_url TEXT,
    ADD COLUMN IF NOT EXISTS og_image_url TEXT,
    ADD COLUMN IF NOT EXISTS achievement_level TEXT,
    ADD COLUMN IF NOT EXISTS class_grade TEXT,
    ADD COLUMN IF NOT EXISTS image_alt TEXT,
    ADD COLUMN IF NOT EXISTS image_caption TEXT,
    ADD COLUMN IF NOT EXISTS competition_name TEXT,
    ADD COLUMN IF NOT EXISTS organizer TEXT,
    ADD COLUMN IF NOT EXISTS competition_date DATE,
    ADD COLUMN IF NOT EXISTS venue TEXT,
    ADD COLUMN IF NOT EXISTS participation_details TEXT,
    ADD COLUMN IF NOT EXISTS position_rank TEXT,
    ADD COLUMN IF NOT EXISTS participants_count INTEGER,
    ADD COLUMN IF NOT EXISTS achievement_highlights JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS principal_message_enabled BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS principal_name TEXT,
    ADD COLUMN IF NOT EXISTS principal_designation TEXT,
    ADD COLUMN IF NOT EXISTS principal_photo_url TEXT,
    ADD COLUMN IF NOT EXISTS principal_message TEXT;

CREATE UNIQUE INDEX IF NOT EXISTS uq_wci_source_notif
    ON public.website_content_items (institute_id, source_notification_id)
    WHERE source_notification_id IS NOT NULL AND deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_wci_announce_ach_filter
    ON public.website_content_items (institute_id, content_type, workflow_status, category, achievement_level, effective_date DESC)
    WHERE deleted_at IS NULL;

-- -----------------------------------------------------------------------------
-- 3. Normalized Categories, Levels, Details, Students, Gallery, Documents, Birthday
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.cms_announcement_categories (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    slug TEXT NOT NULL,
    description TEXT,
    icon TEXT NOT NULL DEFAULT 'campaign',
    badge_color TEXT NOT NULL DEFAULT '#1D63DC',
    display_order INTEGER NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    is_public_visible BOOLEAN NOT NULL DEFAULT TRUE,
    is_system BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (institute_id, slug)
);

CREATE TABLE IF NOT EXISTS public.cms_announcement_key_info (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    announcement_id UUID NOT NULL REFERENCES public.website_content_items(id) ON DELETE CASCADE,
    info_label TEXT NOT NULL,
    info_value TEXT NOT NULL,
    icon TEXT NOT NULL DEFAULT 'check_circle',
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.cms_announcement_attachments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    announcement_id UUID NOT NULL REFERENCES public.website_content_items(id) ON DELETE CASCADE,
    media_asset_id UUID REFERENCES public.media_assets(id) ON DELETE SET NULL,
    file_name TEXT NOT NULL,
    file_type TEXT NOT NULL DEFAULT 'PDF',
    file_size_bytes BIGINT NOT NULL DEFAULT 0,
    file_url TEXT NOT NULL,
    is_downloadable BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.cms_announcement_related (
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    announcement_id UUID NOT NULL REFERENCES public.website_content_items(id) ON DELETE CASCADE,
    related_announcement_id UUID NOT NULL REFERENCES public.website_content_items(id) ON DELETE CASCADE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (announcement_id, related_announcement_id),
    CHECK (announcement_id <> related_announcement_id)
);

CREATE TABLE IF NOT EXISTS public.cms_achievement_categories (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    slug TEXT NOT NULL,
    description TEXT,
    icon TEXT NOT NULL DEFAULT 'emoji_events',
    badge_color TEXT NOT NULL DEFAULT '#1D63DC',
    display_order INTEGER NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    is_public_visible BOOLEAN NOT NULL DEFAULT TRUE,
    public_display_settings JSONB NOT NULL DEFAULT '{"show_in_tabs":true,"show_stats":true}'::jsonb,
    is_system BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (institute_id, slug)
);

CREATE TABLE IF NOT EXISTS public.cms_achievement_levels (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    slug TEXT NOT NULL,
    badge_color TEXT NOT NULL DEFAULT '#FEF3C7',
    text_color TEXT NOT NULL DEFAULT '#B45309',
    display_order INTEGER NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    is_public_visible BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (institute_id, slug)
);

CREATE TABLE IF NOT EXISTS public.cms_achievement_students (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    achievement_id UUID NOT NULL REFERENCES public.website_content_items(id) ON DELETE CASCADE,
    student_profile_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    student_name TEXT NOT NULL,
    admission_number TEXT,
    class_name TEXT,
    section_name TEXT,
    award_received TEXT,
    position_rank TEXT,
    photo_url TEXT,
    consent_verified BOOLEAN NOT NULL DEFAULT TRUE,
    is_external BOOLEAN NOT NULL DEFAULT FALSE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.cms_achievement_gallery (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    achievement_id UUID NOT NULL REFERENCES public.website_content_items(id) ON DELETE CASCADE,
    media_asset_id UUID REFERENCES public.media_assets(id) ON DELETE SET NULL,
    media_kind TEXT NOT NULL DEFAULT 'image' CHECK (media_kind IN ('image', 'video', 'certificate')),
    media_url TEXT NOT NULL,
    thumbnail_url TEXT,
    caption TEXT,
    alt_text TEXT,
    is_cover BOOLEAN NOT NULL DEFAULT FALSE,
    consent_verified BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.cms_achievement_documents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    achievement_id UUID NOT NULL REFERENCES public.website_content_items(id) ON DELETE CASCADE,
    media_asset_id UUID REFERENCES public.media_assets(id) ON DELETE SET NULL,
    doc_type TEXT NOT NULL DEFAULT 'Certificate',
    file_name TEXT NOT NULL,
    file_type TEXT NOT NULL DEFAULT 'PDF',
    file_size_bytes BIGINT NOT NULL DEFAULT 0,
    file_url TEXT NOT NULL,
    is_downloadable BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.cms_achievement_related (
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    achievement_id UUID NOT NULL REFERENCES public.website_content_items(id) ON DELETE CASCADE,
    related_achievement_id UUID NOT NULL REFERENCES public.website_content_items(id) ON DELETE CASCADE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (achievement_id, related_achievement_id),
    CHECK (achievement_id <> related_achievement_id)
);

CREATE TABLE IF NOT EXISTS public.cms_birthday_wishes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    student_profile_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
    sender_name TEXT NOT NULL,
    sender_role TEXT NOT NULL DEFAULT 'Parent / Visitor',
    message TEXT NOT NULL,
    wish_date DATE NOT NULL DEFAULT CURRENT_DATE,
    is_approved BOOLEAN NOT NULL DEFAULT TRUE,
    is_public BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.cms_birthday_gallery (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id UUID NOT NULL REFERENCES public.institutes(id) ON DELETE CASCADE,
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    media_asset_id UUID REFERENCES public.media_assets(id) ON DELETE SET NULL,
    title TEXT NOT NULL,
    caption TEXT,
    image_url TEXT NOT NULL,
    event_date DATE,
    consent_verified BOOLEAN NOT NULL DEFAULT TRUE,
    is_published BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_cms_bw_inst_date ON public.cms_birthday_wishes (institute_id, wish_date DESC, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_cms_ach_students_ach ON public.cms_achievement_students (achievement_id, sort_order);
CREATE INDEX IF NOT EXISTS idx_cms_ach_gallery_ach ON public.cms_achievement_gallery (achievement_id, sort_order);
CREATE INDEX IF NOT EXISTS idx_cms_ach_docs_ach ON public.cms_achievement_documents (achievement_id, sort_order);
CREATE INDEX IF NOT EXISTS idx_cms_ann_key_info ON public.cms_announcement_key_info (announcement_id, sort_order);
CREATE INDEX IF NOT EXISTS idx_cms_ann_attach ON public.cms_announcement_attachments (announcement_id, sort_order);

-- Enable Row Level Security cleanly on all new tables
DO $$
DECLARE
    v_tbl TEXT;
BEGIN
    FOREACH v_tbl IN ARRAY ARRAY[
        'cms_announcement_categories',
        'cms_announcement_key_info',
        'cms_announcement_attachments',
        'cms_announcement_related',
        'cms_achievement_categories',
        'cms_achievement_levels',
        'cms_achievement_students',
        'cms_achievement_gallery',
        'cms_achievement_documents',
        'cms_achievement_related',
        'cms_birthday_wishes',
        'cms_birthday_gallery'
    ] LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_tbl);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', 'sr_full_' || v_tbl, v_tbl);
        EXECUTE format('CREATE POLICY %I ON public.%I TO service_role USING (true) WITH CHECK (true)', 'sr_full_' || v_tbl, v_tbl);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', 'tenant_iso_' || v_tbl, v_tbl);
        EXECUTE format('CREATE POLICY %I ON public.%I TO authenticated USING (institute_id = public.get_user_institute_id()) WITH CHECK (institute_id = public.get_user_institute_id())', 'tenant_iso_' || v_tbl, v_tbl);
    END LOOP;
END $$;

-- -----------------------------------------------------------------------------
-- 4. Extend website_cms_settings with Announcement, Achievement & Birthday settings
-- -----------------------------------------------------------------------------
ALTER TABLE public.website_cms_settings
    ADD COLUMN IF NOT EXISTS announcement_settings JSONB NOT NULL DEFAULT '{
        "enable_announcements_page": true,
        "items_per_page": 5,
        "default_sort": "latest",
        "new_badge_days": 7,
        "hide_expired": false,
        "show_important_notices_sidebar": true,
        "show_view_count": true,
        "show_share_button": true,
        "show_print_button": true
    }'::jsonb,
    ADD COLUMN IF NOT EXISTS achievement_settings JSONB NOT NULL DEFAULT '{
        "enable_achievements_page": true,
        "enable_academic_category": true,
        "enable_sports_category": true,
        "enable_arts_category": true,
        "enable_cocurricular_category": true,
        "enable_other_category": true,
        "show_statistics": true,
        "show_featured_achievement": true,
        "show_principal_message": true,
        "show_student_names": true,
        "show_student_photos": true,
        "require_consent_for_photos": true,
        "show_class_section": true,
        "show_gallery": true,
        "show_documents": true,
        "show_related_achievements": true,
        "items_per_page": 9,
        "default_sort": "latest"
    }'::jsonb,
    ADD COLUMN IF NOT EXISTS birthday_settings JSONB NOT NULL DEFAULT '{
        "enable_birthday_page": true,
        "auto_popup_today": true,
        "show_student_photos": true,
        "require_consent_for_photos": true,
        "show_class_section": true,
        "enable_wishes": true,
        "require_wish_approval": false,
        "show_gallery": true,
        "allow_month_past_tab": true,
        "hide_future_birthdays": true,
        "wish_default_message": "Wishing you a very Happy Birthday filled with happiness, health and success!",
        "banner_title": "Birthday",
        "banner_subtitle": "Celebrating the special day of our students. Wishing them a year filled with happiness, health and success."
    }'::jsonb;

-- -----------------------------------------------------------------------------
-- 5. Helper Slugifier & Seeder for Categories, Levels, Lookups, Navigation & Pages
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_slugify(p_text TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT TRIM(BOTH '-' FROM REGEXP_REPLACE(LOWER(COALESCE(p_text, '')), '[^a-z0-9]+', '-', 'g'));
$$;

CREATE OR REPLACE FUNCTION public.fn_news_events_seed_defaults(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_lk_id UUID;
    v_menu_id UUID;
    v_cl_nav_id UUID;
    v_ne_nav_id UUID;
    v_bday_page_id UUID;
    v_ann_page_id UUID;
    v_ach_page_id UUID;
    v_acad_ach_page_id UUID;
    v_cnt INTEGER := 0;
    v_ann_1 UUID;
    v_ann_2 UUID;
    v_ann_3 UUID;
    v_ach_1 UUID;
    v_ach_2 UUID;
    v_ach_3 UUID;
BEGIN
    IF p_institute_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'institute_id required');
    END IF;

    -- 5A. Default Announcement Categories
    INSERT INTO public.cms_announcement_categories (institute_id, name, slug, description, icon, badge_color, display_order, is_system)
    VALUES
        (p_institute_id, 'Circulars', 'circulars', 'Official school circulars and administrative notices', 'description', '#1D63DC', 1, TRUE),
        (p_institute_id, 'Notices', 'notices', 'General student, parent, and staff notices', 'notifications_active', '#0EA5E9', 2, TRUE),
        (p_institute_id, 'Academic Updates', 'academic-updates', 'Curriculum, timetable, and classroom announcements', 'school', '#7C3AED', 3, TRUE),
        (p_institute_id, 'Examinations', 'examinations', 'Date sheets, exam schedules, and assessment guidelines', 'fact_check', '#D97706', 4, TRUE),
        (p_institute_id, 'Holidays', 'holidays', 'Declared holidays and vacation schedules', 'event_available', '#059669', 5, TRUE)
    ON CONFLICT (institute_id, slug) DO NOTHING;

    -- 5B. Default Achievement Categories
    INSERT INTO public.cms_achievement_categories (institute_id, name, slug, description, icon, badge_color, display_order, is_system)
    VALUES
        (p_institute_id, 'Academic', 'academic', 'Olympiads, academic competitions, merit scholarships and board toppers', 'school', '#1D63DC', 1, TRUE),
        (p_institute_id, 'Sports', 'sports', 'Inter-school, district, state, and national athletics & tournaments', 'sports', '#16A34A', 2, TRUE),
        (p_institute_id, 'Arts & Culture', 'arts-culture', 'Music, dance, theatre, debate, and fine arts recognition', 'palette', '#D97706', 3, TRUE),
        (p_institute_id, 'Co-curricular', 'co-curricular', 'Science fairs, robotics, Model UN, and quiz championships', 'psychology', '#7C3AED', 4, TRUE),
        (p_institute_id, 'Other', 'other', 'Community service, environmental leadership, and special honours', 'emoji_events', '#0284C7', 5, TRUE)
    ON CONFLICT (institute_id, slug) DO NOTHING;

    -- 5C. Default Achievement Levels
    INSERT INTO public.cms_achievement_levels (institute_id, name, slug, badge_color, text_color, display_order)
    VALUES
        (p_institute_id, 'International Level', 'international-level', '#FEF3C7', '#B45309', 1),
        (p_institute_id, 'National Level', 'national-level', '#FEE2E2', '#B91C1C', 2),
        (p_institute_id, 'State Level', 'state-level', '#DBEAFE', '#1D4ED8', 3),
        (p_institute_id, 'District Level', 'district-level', '#EDE9FE', '#6D28D9', 4),
        (p_institute_id, 'Inter-School Level', 'inter-school-level', '#D1FAE5', '#047857', 5),
        (p_institute_id, 'School Level', 'school-level', '#F1F5F9', '#334155', 6)
    ON CONFLICT (institute_id, slug) DO NOTHING;

    -- 5D. Seed Searchable Lookup Keys & Values for Website CMS News & Events
    -- ANNOUNCEMENT_CATEGORY
    INSERT INTO public.lookup_keys (institute_id, key_code, key_name, description, key_type, icon, status)
    VALUES (p_institute_id, 'ANNOUNCEMENT_CATEGORY', 'Announcement Category', 'Categories for public & CMS announcements', 'SYSTEM', 'campaign', 'ACTIVE')
    ON CONFLICT DO NOTHING;
    SELECT id INTO v_lk_id FROM public.lookup_keys WHERE institute_id = p_institute_id AND key_code = 'ANNOUNCEMENT_CATEGORY' AND deleted_at IS NULL LIMIT 1;
    IF v_lk_id IS NOT NULL THEN
        INSERT INTO public.lookup_values (lookup_key_id, institute_id, value_code, value_name, sort_order, status)
        VALUES
            (v_lk_id, p_institute_id, 'circulars', 'Circulars', 1, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'notices', 'Notices', 2, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'academic-updates', 'Academic Updates', 3, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'examinations', 'Examinations', 4, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'holidays', 'Holidays', 5, 'ACTIVE')
        ON CONFLICT DO NOTHING;
    END IF;

    -- ANNOUNCEMENT_PRIORITY
    INSERT INTO public.lookup_keys (institute_id, key_code, key_name, description, key_type, icon, status)
    VALUES (p_institute_id, 'ANNOUNCEMENT_PRIORITY', 'Announcement Priority', 'Priority levels for announcements', 'SYSTEM', 'priority_high', 'ACTIVE')
    ON CONFLICT DO NOTHING;
    SELECT id INTO v_lk_id FROM public.lookup_keys WHERE institute_id = p_institute_id AND key_code = 'ANNOUNCEMENT_PRIORITY' AND deleted_at IS NULL LIMIT 1;
    IF v_lk_id IS NOT NULL THEN
        INSERT INTO public.lookup_values (lookup_key_id, institute_id, value_code, value_name, sort_order, status)
        VALUES
            (v_lk_id, p_institute_id, 'normal', 'Normal', 1, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'important', 'Important', 2, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'urgent', 'Urgent', 3, 'ACTIVE')
        ON CONFLICT DO NOTHING;
    END IF;

    -- ACHIEVEMENT_CATEGORY
    INSERT INTO public.lookup_keys (institute_id, key_code, key_name, description, key_type, icon, status)
    VALUES (p_institute_id, 'ACHIEVEMENT_CATEGORY', 'Achievement Category', 'Categories for public & CMS achievements', 'SYSTEM', 'emoji_events', 'ACTIVE')
    ON CONFLICT DO NOTHING;
    SELECT id INTO v_lk_id FROM public.lookup_keys WHERE institute_id = p_institute_id AND key_code = 'ACHIEVEMENT_CATEGORY' AND deleted_at IS NULL LIMIT 1;
    IF v_lk_id IS NOT NULL THEN
        INSERT INTO public.lookup_values (lookup_key_id, institute_id, value_code, value_name, sort_order, status)
        VALUES
            (v_lk_id, p_institute_id, 'academic', 'Academic', 1, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'sports', 'Sports', 2, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'arts-culture', 'Arts & Culture', 3, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'co-curricular', 'Co-curricular', 4, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'other', 'Other', 5, 'ACTIVE')
        ON CONFLICT DO NOTHING;
    END IF;

    -- ACHIEVEMENT_LEVEL
    INSERT INTO public.lookup_keys (institute_id, key_code, key_name, description, key_type, icon, status)
    VALUES (p_institute_id, 'ACHIEVEMENT_LEVEL', 'Achievement Level', 'Competition scope & award levels', 'SYSTEM', 'workspace_premium', 'ACTIVE')
    ON CONFLICT DO NOTHING;
    SELECT id INTO v_lk_id FROM public.lookup_keys WHERE institute_id = p_institute_id AND key_code = 'ACHIEVEMENT_LEVEL' AND deleted_at IS NULL LIMIT 1;
    IF v_lk_id IS NOT NULL THEN
        INSERT INTO public.lookup_values (lookup_key_id, institute_id, value_code, value_name, sort_order, status)
        VALUES
            (v_lk_id, p_institute_id, 'international-level', 'International Level', 1, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'national-level', 'National Level', 2, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'state-level', 'State Level', 3, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'district-level', 'District Level', 4, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'inter-school-level', 'Inter-School Level', 5, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'school-level', 'School Level', 6, 'ACTIVE')
        ON CONFLICT DO NOTHING;
    END IF;

    -- CMS_WORKFLOW_STATUS
    INSERT INTO public.lookup_keys (institute_id, key_code, key_name, description, key_type, icon, status)
    VALUES (p_institute_id, 'CMS_WORKFLOW_STATUS', 'CMS Content Workflow Status', 'Publishing workflow statuses for Website CMS', 'SYSTEM', 'fact_check', 'ACTIVE')
    ON CONFLICT DO NOTHING;
    SELECT id INTO v_lk_id FROM public.lookup_keys WHERE institute_id = p_institute_id AND key_code = 'CMS_WORKFLOW_STATUS' AND deleted_at IS NULL LIMIT 1;
    IF v_lk_id IS NOT NULL THEN
        INSERT INTO public.lookup_values (lookup_key_id, institute_id, value_code, value_name, sort_order, status)
        VALUES
            (v_lk_id, p_institute_id, 'draft', 'Draft', 1, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'in_review', 'Pending Approval', 2, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'approved', 'Approved', 3, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'published', 'Published', 4, 'ACTIVE'),
            (v_lk_id, p_institute_id, 'archived', 'Archived', 5, 'ACTIVE')
        ON CONFLICT DO NOTHING;
    END IF;

    -- ACADEMIC_YEAR ensure current/upcoming sessions exist
    INSERT INTO public.lookup_keys (institute_id, key_code, key_name, description, key_type, icon, status)
    VALUES (p_institute_id, 'ACADEMIC_YEAR', 'Academic Session', 'Academic sessions for curriculum and announcements', 'SYSTEM', 'calendar_month', 'ACTIVE')
    ON CONFLICT DO NOTHING;
    SELECT id INTO v_lk_id FROM public.lookup_keys WHERE institute_id = p_institute_id AND key_code = 'ACADEMIC_YEAR' AND deleted_at IS NULL LIMIT 1;
    IF v_lk_id IS NOT NULL THEN
        INSERT INTO public.lookup_values (lookup_key_id, institute_id, value_code, value_name, sort_order, status)
        VALUES
            (v_lk_id, p_institute_id, '2026-27', '2026-27', 1, 'ACTIVE'),
            (v_lk_id, p_institute_id, '2025-26', '2025-26', 2, 'ACTIVE'),
            (v_lk_id, p_institute_id, '2024-25', '2024-25', 3, 'ACTIVE')
        ON CONFLICT DO NOTHING;
    END IF;

    -- 5E. Seed Default Website Pages for the 4 fixed routes (only if missing)
    IF NOT EXISTS (SELECT 1 FROM public.website_pages WHERE institute_id = p_institute_id AND slug = 'campus-life/birthday' AND deleted_at IS NULL) THEN
        INSERT INTO public.website_pages (institute_id, title, slug, page_group, page_type, subtitle, hero_image_url, seo_title, seo_description, is_system_page, is_visible, workflow_status, published_at)
        VALUES (
            p_institute_id,
            'Birthday',
            'campus-life/birthday',
            'Campus Life',
            'standard',
            'Celebrating the special day of our students. Wishing them a year filled with happiness, health and success.',
            '/api/v1/public/media-asset/life_hero_students.png',
            'Birthday Celebrations | {institute_name}',
            'Student birthday celebrations and wishes at {institute_name}.',
            TRUE, TRUE, 'published', NOW()
        ) RETURNING id INTO v_bday_page_id;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.website_pages WHERE institute_id = p_institute_id AND slug = 'news-events/announcements' AND deleted_at IS NULL) THEN
        INSERT INTO public.website_pages (institute_id, title, slug, page_group, page_type, subtitle, hero_image_url, seo_title, seo_description, is_system_page, is_visible, workflow_status, published_at)
        VALUES (
            p_institute_id,
            'Announcements',
            'news-events/announcements',
            'News & Events',
            'standard',
            'Important updates, circulars, notices and information for students, parents and staff.',
            '/api/v1/public/media-asset/subpage_hero_campus.png',
            'Announcements & Circulars | {institute_name}',
            'Official announcements, circulars, examination schedules and notices from {institute_name}.',
            TRUE, TRUE, 'published', NOW()
        ) RETURNING id INTO v_ann_page_id;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.website_pages WHERE institute_id = p_institute_id AND slug = 'news-events/achievements' AND deleted_at IS NULL) THEN
        INSERT INTO public.website_pages (institute_id, title, slug, page_group, page_type, subtitle, hero_image_url, seo_title, seo_description, is_system_page, is_visible, workflow_status, published_at)
        VALUES (
            p_institute_id,
            'Achievements',
            'news-events/achievements',
            'News & Events',
            'standard',
            'Celebrating the success, talent and excellence of our students in academics, sports, arts and beyond.',
            '/api/v1/public/media-asset/subpage_hero_campus.png',
            'Student Achievements | {institute_name}',
            'Discover academic, sports, arts and co-curricular achievements by students of {institute_name}.',
            TRUE, TRUE, 'published', NOW()
        ) RETURNING id INTO v_ach_page_id;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.website_pages WHERE institute_id = p_institute_id AND slug = 'news-events/achievements/academic' AND deleted_at IS NULL) THEN
        INSERT INTO public.website_pages (institute_id, title, slug, page_group, page_type, subtitle, hero_image_url, seo_title, seo_description, is_system_page, is_visible, workflow_status, published_at)
        VALUES (
            p_institute_id,
            'Achievements – Academic',
            'news-events/achievements/academic',
            'News & Events',
            'standard',
            'Academic excellence and outstanding performance by our students in various competitions, examinations and Olympiads.',
            '/api/v1/public/media-asset/subpage_hero_campus.png',
            'Academic Achievements | {institute_name}',
            'Academic Olympiad winners, merit scholars and competition achievements at {institute_name}.',
            TRUE, TRUE, 'published', NOW()
        ) RETURNING id INTO v_acad_ach_page_id;
    END IF;

    -- 5F. Update Header Navigation Items (Campus Life -> Birthday; News & Events -> Announcements, Achievements, Academic)
    SELECT id INTO v_menu_id
    FROM public.website_navigation_menus
    WHERE institute_id = p_institute_id AND campus_id IS NULL AND menu_key = 'header'
    LIMIT 1;

    IF v_menu_id IS NOT NULL THEN
        SELECT id INTO v_cl_nav_id
        FROM public.website_navigation_items
        WHERE menu_id = v_menu_id AND target_url = '/campus-life' AND parent_id IS NULL
        LIMIT 1;

        IF v_cl_nav_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM public.website_navigation_items
            WHERE menu_id = v_menu_id AND target_url = '/campus-life/birthday'
        ) THEN
            INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, link_type, target_url, sort_order)
            VALUES (p_institute_id, v_menu_id, v_cl_nav_id, 'Birthday Celebrations', 'cake', 'internal', '/campus-life/birthday', 11);
        END IF;

        SELECT id INTO v_ne_nav_id
        FROM public.website_navigation_items
        WHERE menu_id = v_menu_id AND target_url = '/news-events' AND parent_id IS NULL
        LIMIT 1;

        IF v_ne_nav_id IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM public.website_navigation_items WHERE menu_id = v_menu_id AND parent_id = v_ne_nav_id AND target_url = '/news-events') THEN
                INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, link_type, target_url, sort_order)
                VALUES (p_institute_id, v_menu_id, v_ne_nav_id, 'News & Events Hub', 'newspaper', 'internal', '/news-events', 1);
            END IF;
            IF NOT EXISTS (SELECT 1 FROM public.website_navigation_items WHERE menu_id = v_menu_id AND target_url = '/news-events/announcements') THEN
                INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, link_type, target_url, sort_order)
                VALUES (p_institute_id, v_menu_id, v_ne_nav_id, 'Announcements', 'campaign', 'internal', '/news-events/announcements', 2);
            END IF;
            IF NOT EXISTS (SELECT 1 FROM public.website_navigation_items WHERE menu_id = v_menu_id AND target_url = '/news-events/achievements') THEN
                INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, link_type, target_url, sort_order)
                VALUES (p_institute_id, v_menu_id, v_ne_nav_id, 'Achievements', 'emoji_events', 'internal', '/news-events/achievements', 3);
            END IF;
            IF NOT EXISTS (SELECT 1 FROM public.website_navigation_items WHERE menu_id = v_menu_id AND target_url = '/news-events/achievements/academic') THEN
                INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, link_type, target_url, sort_order)
                VALUES (p_institute_id, v_menu_id, v_ne_nav_id, 'Academic Achievements', 'school', 'internal', '/news-events/achievements/academic', 4);
            END IF;
            IF NOT EXISTS (SELECT 1 FROM public.website_navigation_items WHERE menu_id = v_menu_id AND parent_id = v_ne_nav_id AND target_url = '/campus-life/events') THEN
                INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, link_type, target_url, sort_order)
                VALUES (p_institute_id, v_menu_id, v_ne_nav_id, 'Upcoming Events', 'event', 'internal', '/campus-life/events', 5);
            END IF;
        END IF;
    END IF;

    -- 5G. Backfill slugs/fields on existing announcements & achievements
    UPDATE public.website_content_items
    SET
        slug = COALESCE(NULLIF(BTRIM(slug), ''), public.fn_cms_slugify(title) || '-' || LEFT(id::text, 6)),
        short_description = COALESCE(NULLIF(BTRIM(short_description), ''), summary),
        featured_image_url = COALESCE(NULLIF(REPLACE(BTRIM(featured_image_url), 'campus_front_banner.png', 'subpage_hero_campus.png'), ''), image_url),
        thumbnail_url = COALESCE(NULLIF(REPLACE(BTRIM(thumbnail_url), 'campus_front_banner.png', 'subpage_hero_campus.png'), ''), image_url),
        academic_session = COALESCE(NULLIF(BTRIM(academic_session), ''), '2026-27'),
        effective_date = COALESCE(effective_date, (created_at AT TIME ZONE 'Asia/Kolkata')::date)
    WHERE institute_id = p_institute_id
      AND content_type IN ('announcement', 'achievement')
      AND deleted_at IS NULL;

    -- Normalize existing achievement category slugs & default achievement levels if missing
    UPDATE public.website_content_items
    SET
        category = CASE LOWER(COALESCE(category, ''))
            WHEN 'academic' THEN 'Academic'
            WHEN 'sports' THEN 'Sports'
            WHEN 'club' THEN 'Co-curricular'
            WHEN 'co_curricular' THEN 'Co-curricular'
            WHEN 'co-curricular' THEN 'Co-curricular'
            WHEN 'arts_culture' THEN 'Arts & Culture'
            WHEN 'arts & culture' THEN 'Arts & Culture'
            WHEN 'community_service' THEN 'Other'
            WHEN 'other' THEN 'Other'
            ELSE COALESCE(NULLIF(BTRIM(category), ''), 'Academic')
        END,
        achievement_level = COALESCE(NULLIF(BTRIM(achievement_level), ''), 'Inter-School Level')
    WHERE institute_id = p_institute_id
      AND content_type = 'achievement'
      AND deleted_at IS NULL;

    -- Normalize existing announcement categories cleanly into our 5 standard buckets
    UPDATE public.website_content_items
    SET category = CASE LOWER(COALESCE(category, ''))
        WHEN 'admissions' THEN 'Circulars'
        WHEN 'circulars' THEN 'Circulars'
        WHEN 'academics' THEN 'Academic Updates'
        WHEN 'academic updates' THEN 'Academic Updates'
        WHEN 'examinations' THEN 'Examinations'
        WHEN 'holidays' THEN 'Holidays'
        ELSE COALESCE(NULLIF(BTRIM(category), ''), 'Notices')
    END
    WHERE institute_id = p_institute_id
      AND content_type = 'announcement'
      AND deleted_at IS NULL;

    -- 5H. Seed clean default announcements if < 3 exist for this institute
    SELECT COUNT(*) INTO v_cnt
    FROM public.website_content_items
    WHERE institute_id = p_institute_id AND content_type = 'announcement' AND deleted_at IS NULL;

    IF v_cnt < 3 THEN
        INSERT INTO public.website_content_items (
            institute_id, content_type, category, slug, title, short_description, summary, body_md,
            instructions_html, featured_image_url, thumbnail_url, priority, show_as_new, is_featured,
            workflow_status, academic_session, posted_by_department, effective_date, published_at
        ) VALUES (
            p_institute_id, 'announcement', 'Examinations', 'annual-examination-date-sheet-released',
            'Annual Examination Date Sheet Released',
            'The final examination timetable for Grades VI to XII is now available. Students must download the date sheet and check reporting times carefully.',
            'The final examination timetable for Grades VI to XII is now available. Students must download the date sheet and check reporting times carefully.',
            'The Annual Examination schedule for all classes from Grade VI to Grade XII has been finalized by the Examination Cell of {institute_name}. Parents and students are advised to review subject-wise dates, reporting timings, and hall ticket guidelines carefully.',
            '<ul><li>Students must arrive at least <strong>30 minutes before</strong> the commencement of the exam.</li><li>Carrying a valid School Identity Card and Admit Card is mandatory inside the examination hall.</li><li>Only transparent pouches, blue/black ballpoint pens, and permitted geometry instruments are allowed.</li><li>Electronic devices including smartwatches and mobile phones are strictly prohibited.</li></ul>',
            '/api/v1/public/media-asset/subpage_hero_campus.png',
            '/api/v1/public/media-asset/subpage_hero_campus.png',
            'urgent', TRUE, TRUE, 'published', '2026-27', 'Examination Cell', CURRENT_DATE, NOW()
        )
        ON CONFLICT DO NOTHING
        RETURNING id INTO v_ann_1;

        IF v_ann_1 IS NOT NULL THEN
            INSERT INTO public.cms_announcement_key_info (institute_id, announcement_id, info_label, info_value, sort_order) VALUES
                (p_institute_id, v_ann_1, 'Applicable Classes', 'Grades VI to XII', 1),
                (p_institute_id, v_ann_1, 'Academic Session', '2026-27', 2),
                (p_institute_id, v_ann_1, 'Reporting Time', '08:15 AM (Exam begins 08:45 AM)', 3),
                (p_institute_id, v_ann_1, 'Contact Department', 'Examination Cell · Campus Office', 4);
            INSERT INTO public.cms_announcement_attachments (institute_id, announcement_id, file_name, file_type, file_size_bytes, file_url, sort_order) VALUES
                (p_institute_id, v_ann_1, 'Annual_Examination_Date_Sheet_2026_27.pdf', 'PDF', 491520, '/api/v1/public/documents/Academic_Calendar_2026_27.pdf', 1),
                (p_institute_id, v_ann_1, 'Exam_Hall_Guidelines_Circular.pdf', 'PDF', 215040, '/api/v1/public/documents/Prospectus_2026_27.pdf', 2);
        END IF;

        INSERT INTO public.website_content_items (
            institute_id, content_type, category, slug, title, short_description, summary, body_md,
            instructions_html, priority, show_as_new, is_featured, workflow_status, academic_session,
            posted_by_department, effective_date, published_at
        ) VALUES (
            p_institute_id, 'announcement', 'Circulars', 'parent-teacher-meeting-schedule-march',
            'Parent-Teacher Meeting Schedule for Term Assessment',
            'The upcoming Parent-Teacher Meeting will be conducted on Saturday as per allotted class-wise time slots.',
            'The upcoming Parent-Teacher Meeting will be conducted on Saturday as per allotted class-wise time slots.',
            '{institute_name} invites parents and guardians to attend the upcoming Parent-Teacher Meeting to review student progress, attendance, and co-curricular participation.',
            '<ul><li>Please adhere strictly to your class teacher''s allotted 15-minute slot.</li><li>Students accompanying parents must be in proper school uniform.</li></ul>',
            'important', TRUE, TRUE, 'published', '2026-27', 'Academic Office', CURRENT_DATE - 1, NOW() - INTERVAL '1 day'
        ) ON CONFLICT DO NOTHING RETURNING id INTO v_ann_2;

        IF v_ann_2 IS NOT NULL THEN
            INSERT INTO public.cms_announcement_key_info (institute_id, announcement_id, info_label, info_value, sort_order) VALUES
                (p_institute_id, v_ann_2, 'Applicable Classes', 'Pre-Primary to Grade XII', 1),
                (p_institute_id, v_ann_2, 'Timing', '09:00 AM – 01:30 PM', 2),
                (p_institute_id, v_ann_2, 'Venue', 'Respective Classrooms', 3);
        END IF;

        INSERT INTO public.website_content_items (
            institute_id, content_type, category, slug, title, short_description, summary, body_md,
            priority, show_as_new, is_featured, workflow_status, academic_session,
            posted_by_department, effective_date, published_at
        ) VALUES (
            p_institute_id, 'announcement', 'Holidays', 'upcoming-festive-holiday-circular',
            'Holiday Notice for Academic Calendar Observance',
            'The campus will remain closed on the notified public holiday. Regular classes resume on the following working day.',
            'The campus will remain closed on the notified public holiday. Regular classes resume on the following working day.',
            'In accordance with the Academic Calendar approved for {institute_name}, all academic and administrative offices will remain closed on the notified holiday.',
            'normal', FALSE, FALSE, 'published', '2026-27', 'Administration Office', CURRENT_DATE - 3, NOW() - INTERVAL '3 days'
        ) ON CONFLICT DO NOTHING RETURNING id INTO v_ann_3;
    END IF;

    -- 5I. Seed clean default Academic Achievements if < 3 Academic exist for this institute
    SELECT COUNT(*) INTO v_cnt
    FROM public.website_content_items
    WHERE institute_id = p_institute_id AND content_type = 'achievement' AND LOWER(COALESCE(category,'')) = 'academic' AND deleted_at IS NULL;

    IF v_cnt < 3 THEN
        INSERT INTO public.website_content_items (
            institute_id, content_type, category, achievement_level, class_grade, slug, title,
            short_description, summary, body_md, featured_image_url, image_url, thumbnail_url,
            competition_name, organizer, competition_date, venue, position_rank, participants_count,
            achievement_highlights, principal_message_enabled, principal_name, principal_designation,
            principal_photo_url, principal_message,
            is_featured, workflow_status, academic_session, effective_date, published_at
        ) VALUES (
            p_institute_id, 'achievement', 'Academic', 'National Level', 'Classes VIII–X',
            'national-science-olympiad-gold-medallists',
            'National Science Olympiad Triumph — Gold Medallists',
            'Students secured top national ranks and Gold Medals at the National Science Olympiad Finals with extraordinary scientific reasoning.',
            'Students secured top national ranks and Gold Medals at the National Science Olympiad Finals.',
            'Our talented students at {institute_name} brought immense pride to the institution by winning top honors at the National Science Olympiad Finals. Selected from over 45,000 participants nationwide, the team excelled across Physics, Chemistry, Biology, and Analytical Reasoning rounds.',
            '/api/v1/public/media-asset/news_science_windmill.png',
            '/api/v1/public/media-asset/news_science_windmill.png',
            '/api/v1/public/media-asset/news_science_windmill.png',
            'National Science Olympiad (NSO)', 'Science Olympiad Foundation', CURRENT_DATE - 5, 'New Delhi Convention Centre',
            'National Rank 1 & Gold Medal', 4,
            '["Awarded National Gold Medal of Excellence", "Selected from 45,000+ nationwide finalists", "Highest practical innovation score in North Zone", "Full scholarship invitation to National Science Camp"]'::jsonb,
            TRUE, 'Principal Office', 'Principal, {institute_name}', '/api/v1/public/media-asset/principal_ritu_sharma.png',
            'We are extraordinarily proud of our young scholars whose curiosity, discipline, and dedication have shone on the national stage. Their triumph inspires the entire {institute_name} community.',
            TRUE, 'published', '2026-27', CURRENT_DATE - 5, NOW() - INTERVAL '5 days'
        ) ON CONFLICT DO NOTHING RETURNING id INTO v_ach_1;

        IF v_ach_1 IS NOT NULL THEN
            INSERT INTO public.cms_achievement_documents (institute_id, achievement_id, doc_type, file_name, file_type, file_size_bytes, file_url, sort_order) VALUES
                (p_institute_id, v_ach_1, 'Result Sheet', 'NSO_Official_Results_Certificate.pdf', 'PDF', 348160, '/api/v1/public/documents/Prospectus_2026_27.pdf', 1);
        END IF;

        INSERT INTO public.website_content_items (
            institute_id, content_type, category, achievement_level, class_grade, slug, title,
            short_description, summary, body_md, featured_image_url, image_url, thumbnail_url,
            competition_name, organizer, competition_date, venue, position_rank, participants_count,
            achievement_highlights, is_featured, workflow_status, academic_session, effective_date, published_at
        ) VALUES (
            p_institute_id, 'achievement', 'Academic', 'International Level', 'Class X',
            'international-mathematics-olympiad-honors',
            'International Mathematics Olympiad Honors',
            'Remarkable analytical performance at the International Mathematics Olympiad earning top distinction and silver medallions.',
            'Remarkable analytical performance at the International Mathematics Olympiad earning top distinction.',
            'Scholars from {institute_name} achieved International Distinction in problem solving, combinatorics, and number theory at the International Mathematics Olympiad.',
            '/api/v1/public/media-asset/subpage_hero_campus.png',
            '/api/v1/public/media-asset/subpage_hero_campus.png',
            '/api/v1/public/media-asset/subpage_hero_campus.png',
            'International Mathematics Olympiad', 'Global Math Council', CURRENT_DATE - 12, 'International Testing Centre',
            'International Distinction & Silver', 3,
            '["Top 1% International Ranking", "Distinction in Algebraic & Geometric Proofs"]'::jsonb,
            FALSE, 'published', '2026-27', CURRENT_DATE - 12, NOW() - INTERVAL '12 days'
        ) ON CONFLICT DO NOTHING RETURNING id INTO v_ach_2;

        INSERT INTO public.website_content_items (
            institute_id, content_type, category, achievement_level, class_grade, slug, title,
            short_description, summary, body_md, featured_image_url, image_url, thumbnail_url,
            competition_name, organizer, competition_date, venue, position_rank, participants_count,
            achievement_highlights, is_featured, workflow_status, academic_session, effective_date, published_at
        ) VALUES (
            p_institute_id, 'achievement', 'Academic', 'State Level', 'Class IX',
            'state-science-talent-search-merit-award',
            'State Science Talent Search Examination Scholars',
            'Recognized among the top state merit scholars for investigative research projects and STEM aptitude.',
            'Recognized among the top state merit scholars for STEM aptitude.',
            '{institute_name} students qualified at the top of the State Science Talent Search merit list following rigorous written and viva rounds.',
            '/api/v1/public/media-asset/news_debate_trophy.png',
            '/api/v1/public/media-asset/news_debate_trophy.png',
            '/api/v1/public/media-asset/news_debate_trophy.png',
            'State Science Talent Search Exam', 'State Education Board', CURRENT_DATE - 18, 'State Auditorium',
            'First Position (State Merit)', 2,
            '["First Place in State Merit List", "Best STEM Project Presentation Trophy"]'::jsonb,
            FALSE, 'published', '2026-27', CURRENT_DATE - 18, NOW() - INTERVAL '18 days'
        ) ON CONFLICT DO NOTHING RETURNING id INTO v_ach_3;
    END IF;

    RETURN jsonb_build_object('success', TRUE, 'institute_id', p_institute_id);
END;
$$;

-- Hook fn_news_events_seed_defaults into fn_cms_seed_lookups cleanly
CREATE OR REPLACE FUNCTION public.fn_cms_ensure_news_events_ready(p_institute_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.cms_announcement_categories WHERE institute_id = p_institute_id
    ) OR NOT EXISTS (
        SELECT 1 FROM public.cms_achievement_levels WHERE institute_id = p_institute_id
    ) THEN
        PERFORM public.fn_news_events_seed_defaults(p_institute_id);
    END IF;
END;
$$;

-- Seed across all existing non-deleted institutes
DO $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN SELECT id FROM public.institutes WHERE deleted_at IS NULL LOOP
        PERFORM public.fn_news_events_seed_defaults(r.id);
    END LOOP;
END $$;

-- -----------------------------------------------------------------------------
-- 6. Sync Trigger + SPs for /admin/announcements (`notifications` <-> `website_content_items`)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_sync_notification_to_website_announcement()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_slug TEXT;
    v_wf TEXT;
    v_cat TEXT;
    v_prio TEXT;
    v_short TEXT;
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.category = 'announcement' THEN
            UPDATE public.website_content_items
            SET deleted_at = NOW(), updated_at = NOW()
            WHERE source_notification_id = OLD.id AND deleted_at IS NULL;
        END IF;
        RETURN OLD;
    END IF;

    IF NEW.category IS DISTINCT FROM 'announcement' OR NEW.institute_id IS NULL THEN
        RETURN NEW;
    END IF;

    IF COALESCE(NEW.is_public, FALSE) = FALSE THEN
        UPDATE public.website_content_items
        SET workflow_status = 'archived', deleted_at = NOW(), updated_at = NOW()
        WHERE source_notification_id = NEW.id AND deleted_at IS NULL;
        RETURN NEW;
    END IF;

    v_wf := CASE LOWER(COALESCE(NEW.status, 'draft'))
        WHEN 'published' THEN 'published'
        WHEN 'active' THEN 'published'
        WHEN 'scheduled' THEN 'approved'
        WHEN 'expired' THEN 'archived'
        ELSE 'draft'
    END;

    v_cat := COALESCE(
        NULLIF(BTRIM(NEW.public_category), ''),
        NULLIF(BTRIM(NEW.metadata ->> 'public_category'), ''),
        'Notices'
    );
    v_prio := CASE LOWER(COALESCE(NEW.priority, 'normal'))
        WHEN 'high' THEN 'urgent'
        WHEN 'urgent' THEN 'urgent'
        WHEN 'important' THEN 'important'
        WHEN 'medium' THEN 'important'
        ELSE 'normal'
    END;
    v_slug := COALESCE(
        NULLIF(BTRIM(NEW.public_slug), ''),
        public.fn_cms_slugify(NEW.title) || '-' || LEFT(NEW.id::text, 6)
    );
    v_short := COALESCE(
        NULLIF(BTRIM(NEW.public_short_description), ''),
        LEFT(COALESCE(NEW.message, NEW.body, NEW.title), 240)
    );

    INSERT INTO public.website_content_items (
        institute_id, campus_id, source_notification_id, content_type, category, slug,
        title, short_description, summary, body_md, featured_image_url, thumbnail_url,
        priority, show_as_new, workflow_status, academic_session,
        effective_date, publish_from, publish_until, expiry_date,
        published_at, author_name, posted_by_department, metadata, updated_at
    ) VALUES (
        NEW.institute_id, NEW.campus_id, NEW.id, 'announcement', v_cat, v_slug,
        NEW.title, v_short, v_short, COALESCE(NEW.body, NEW.message, NEW.title),
        NEW.public_featured_image_url, NEW.public_featured_image_url,
        v_prio, TRUE, v_wf, COALESCE(NULLIF(BTRIM(NEW.academic_session), ''), '2026-27'),
        COALESCE((NULLIF(NEW.metadata ->> 'published_at', '')::timestamptz AT TIME ZONE 'Asia/Kolkata')::date, (NEW.created_at AT TIME ZONE 'Asia/Kolkata')::date, CURRENT_DATE),
        COALESCE(NULLIF(NEW.metadata ->> 'scheduled_at', '')::timestamptz, NULLIF(NEW.metadata ->> 'published_at', '')::timestamptz),
        NULLIF(NEW.metadata ->> 'expires_at', '')::timestamptz,
        (NULLIF(NEW.metadata ->> 'expires_at', '')::timestamptz AT TIME ZONE 'Asia/Kolkata')::date,
        CASE WHEN v_wf = 'published' THEN COALESCE(NULLIF(NEW.metadata ->> 'published_at', '')::timestamptz, NOW()) ELSE NULL END,
        COALESCE(NEW.actor_name, 'Administration'),
        COALESCE(NEW.metadata ->> 'department', 'Administration Office'),
        COALESCE(NEW.metadata, '{}'::jsonb) || jsonb_build_object('synced_from_announcements', TRUE),
        NOW()
    )
    ON CONFLICT (institute_id, source_notification_id)
    WHERE source_notification_id IS NOT NULL AND deleted_at IS NULL
    DO UPDATE SET
        campus_id = EXCLUDED.campus_id,
        category = EXCLUDED.category,
        title = EXCLUDED.title,
        short_description = EXCLUDED.short_description,
        summary = EXCLUDED.summary,
        body_md = EXCLUDED.body_md,
        featured_image_url = COALESCE(EXCLUDED.featured_image_url, public.website_content_items.featured_image_url),
        thumbnail_url = COALESCE(EXCLUDED.thumbnail_url, public.website_content_items.thumbnail_url),
        priority = EXCLUDED.priority,
        workflow_status = EXCLUDED.workflow_status,
        academic_session = EXCLUDED.academic_session,
        effective_date = EXCLUDED.effective_date,
        publish_from = EXCLUDED.publish_from,
        publish_until = EXCLUDED.publish_until,
        expiry_date = EXCLUDED.expiry_date,
        published_at = COALESCE(EXCLUDED.published_at, public.website_content_items.published_at),
        updated_at = NOW();

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_notif_website_announcement ON public.notifications;
CREATE TRIGGER trg_sync_notif_website_announcement
    AFTER INSERT OR UPDATE OR DELETE ON public.notifications
    FOR EACH ROW
    EXECUTE FUNCTION public.fn_sync_notification_to_website_announcement();

-- Stored Procedures replacing direct queries in announcements.py
CREATE OR REPLACE FUNCTION public.fn_admin_announcements_stats(
    p_institute_id UUID DEFAULT NULL,
    p_is_cross_inst BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_total INTEGER := 0;
    v_published INTEGER := 0;
    v_draft INTEGER := 0;
    v_scheduled INTEGER := 0;
    v_expired INTEGER := 0;
    v_public_cnt INTEGER := 0;
    v_aud JSONB := '{}'::jsonb;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE LOWER(COALESCE(status, '')) = 'published'),
        COUNT(*) FILTER (WHERE LOWER(COALESCE(status, '')) = 'draft'),
        COUNT(*) FILTER (WHERE LOWER(COALESCE(status, '')) = 'scheduled' OR ((metadata ->> 'scheduled_at') IS NOT NULL AND LOWER(COALESCE(status, '')) = 'draft')),
        COUNT(*) FILTER (WHERE (metadata ->> 'expires_at') IS NOT NULL AND (metadata ->> 'expires_at')::timestamptz < NOW()),
        COUNT(*) FILTER (WHERE is_public = TRUE)
    INTO v_total, v_published, v_draft, v_scheduled, v_expired, v_public_cnt
    FROM public.notifications
    WHERE category = 'announcement'
      AND (
          (p_is_cross_inst AND p_institute_id IS NULL)
          OR institute_id = p_institute_id
      );

    SELECT COALESCE(jsonb_object_agg(aud, cnt), jsonb_build_object('All', v_total))
    INTO v_aud
    FROM (
        SELECT COALESCE(NULLIF(BTRIM(elem), ''), 'All') AS aud, COUNT(*)::int AS cnt
        FROM public.notifications n,
        LATERAL (
            SELECT elem FROM jsonb_array_elements_text(
                CASE WHEN jsonb_typeof(n.metadata -> 'audience') = 'array' AND jsonb_array_length(n.metadata -> 'audience') > 0
                     THEN n.metadata -> 'audience' ELSE '["All"]'::jsonb END
            ) AS elem
        ) a
        WHERE n.category = 'announcement'
          AND ((p_is_cross_inst AND p_institute_id IS NULL) OR n.institute_id = p_institute_id)
        GROUP BY aud
    ) s;

    RETURN jsonb_build_object(
        'total', v_total,
        'published', v_published,
        'scheduled', v_scheduled,
        'draft', v_draft,
        'expired', v_expired,
        'public_count', v_public_cnt,
        'audience_breakdown', COALESCE(v_aud, jsonb_build_object('All', v_total))
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admin_announcements_list(
    p_institute_id UUID DEFAULT NULL,
    p_is_cross_inst BOOLEAN DEFAULT FALSE,
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_audience TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_public_only BOOLEAN DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_page INTEGER := GREATEST(COALESCE(p_page, 1), 1);
    v_size INTEGER := LEAST(GREATEST(COALESCE(p_page_size, 10), 1), 100);
    v_offset INTEGER := (v_page - 1) * v_size;
    v_st TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_status, ''))), '');
    v_pr TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_priority, ''))), '');
    v_aud TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_audience, ''))), '');
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
    v_total INTEGER := 0;
    v_rows JSONB := '[]'::jsonb;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.notifications n
    WHERE n.category = 'announcement'
      AND ((p_is_cross_inst AND p_institute_id IS NULL) OR n.institute_id = p_institute_id)
      AND (v_st IS NULL OR v_st IN ('all', 'all status') OR LOWER(COALESCE(n.status, '')) = v_st)
      AND (v_pr IS NULL OR v_pr IN ('all', 'all priority', 'all priorities') OR LOWER(COALESCE(n.priority, '')) = v_pr)
      AND (v_aud IS NULL OR v_aud IN ('all', 'all audience', 'all audiences') OR EXISTS (
          SELECT 1 FROM jsonb_array_elements_text(COALESCE(n.metadata -> 'audience', '[]'::jsonb)) x WHERE LOWER(x) = v_aud
      ))
      AND (p_public_only IS NULL OR n.is_public = p_public_only)
      AND (v_q IS NULL OR LOWER(n.title) LIKE '%' || v_q || '%' OR LOWER(COALESCE(n.message, '')) LIKE '%' || v_q || '%');

    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb) INTO v_rows
    FROM (
        SELECT jsonb_build_object(
            'id', n.id,
            'institute_id', n.institute_id,
            'campus_id', n.campus_id,
            'title', n.title,
            'message', n.message,
            'body', n.body,
            'description', n.message,
            'priority', n.priority,
            'status', n.status,
            'audience', COALESCE(n.metadata -> 'audience', '[]'::jsonb),
            'metadata', n.metadata,
            'is_public', COALESCE(n.is_public, FALSE),
            'public_category', COALESCE(n.public_category, 'Notices'),
            'public_slug', n.public_slug,
            'public_short_description', n.public_short_description,
            'academic_session', COALESCE(n.academic_session, '2026-27'),
            'scheduled_at', n.metadata ->> 'scheduled_at',
            'published_at', n.metadata ->> 'published_at',
            'expires_at', n.metadata ->> 'expires_at',
            'actor_name', n.actor_name,
            'created_at', n.created_at,
            'updated_at', n.updated_at
        ) AS item
        FROM public.notifications n
        WHERE n.category = 'announcement'
          AND ((p_is_cross_inst AND p_institute_id IS NULL) OR n.institute_id = p_institute_id)
          AND (v_st IS NULL OR v_st IN ('all', 'all status') OR LOWER(COALESCE(n.status, '')) = v_st)
          AND (v_pr IS NULL OR v_pr IN ('all', 'all priority', 'all priorities') OR LOWER(COALESCE(n.priority, '')) = v_pr)
          AND (v_aud IS NULL OR v_aud IN ('all', 'all audience', 'all audiences') OR EXISTS (
              SELECT 1 FROM jsonb_array_elements_text(COALESCE(n.metadata -> 'audience', '[]'::jsonb)) x WHERE LOWER(x) = v_aud
          ))
          AND (p_public_only IS NULL OR n.is_public = p_public_only)
          AND (v_q IS NULL OR LOWER(n.title) LIKE '%' || v_q || '%' OR LOWER(COALESCE(n.message, '')) LIKE '%' || v_q || '%')
        ORDER BY
            CASE WHEN p_sort_by = 'title' AND LOWER(p_sort_order) = 'asc' THEN n.title END ASC,
            CASE WHEN p_sort_by = 'title' AND LOWER(p_sort_order) <> 'asc' THEN n.title END DESC,
            CASE WHEN p_sort_by = 'priority' AND LOWER(p_sort_order) = 'asc' THEN n.priority END ASC,
            CASE WHEN p_sort_by = 'priority' AND LOWER(p_sort_order) <> 'asc' THEN n.priority END DESC,
            CASE WHEN p_sort_by = 'status' AND LOWER(p_sort_order) = 'asc' THEN n.status END ASC,
            CASE WHEN p_sort_by = 'status' AND LOWER(p_sort_order) <> 'asc' THEN n.status END DESC,
            CASE WHEN LOWER(p_sort_order) = 'asc' THEN n.created_at END ASC,
            n.created_at DESC
        LIMIT v_size OFFSET v_offset
    ) q;

    RETURN jsonb_build_object('announcements', v_rows, 'total_records', v_total);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admin_announcements_upsert(
    p_id UUID DEFAULT NULL,
    p_institute_id UUID DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL,
    p_actor_name TEXT DEFAULT NULL,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_title TEXT := NULLIF(BTRIM(p_payload ->> 'title'), '');
    v_desc TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'description'), ''), v_title);
    v_status TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'status'), ''), 'Published');
    v_prio TEXT := LOWER(COALESCE(NULLIF(BTRIM(p_payload ->> 'priority'), ''), 'medium'));
    v_audience JSONB := COALESCE(p_payload -> 'audience', '[]'::jsonb);
    v_is_public BOOLEAN := COALESCE((p_payload ->> 'is_public')::boolean, FALSE);
    v_pub_cat TEXT := NULLIF(BTRIM(p_payload ->> 'public_category'), '');
    v_pub_slug TEXT := NULLIF(BTRIM(p_payload ->> 'public_slug'), '');
    v_pub_short TEXT := NULLIF(BTRIM(p_payload ->> 'public_short_description'), '');
    v_pub_img TEXT := NULLIF(BTRIM(p_payload ->> 'public_featured_image_url'), '');
    v_session TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'academic_session'), ''), '2026-27');
    v_campus_id UUID := CASE WHEN COALESCE(p_payload ->> 'campus_id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'campus_id')::uuid ELSE NULL END;
    v_meta JSONB;
    v_row RECORD;
BEGIN
    -- Automatically treat 'public' in audience list as is_public = TRUE
    IF EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_audience) x WHERE LOWER(x) = 'public') THEN
        v_is_public := TRUE;
    END IF;

    v_meta := jsonb_build_object(
        'audience', v_audience,
        'public_category', COALESCE(v_pub_cat, 'Notices'),
        'scheduled_at', p_payload ->> 'scheduled_at',
        'published_at', p_payload ->> 'published_at',
        'expires_at', p_payload ->> 'expires_at'
    );

    IF p_id IS NULL THEN
        IF v_title IS NULL THEN
            RAISE EXCEPTION 'Title is required';
        END IF;
        INSERT INTO public.notifications (
            institute_id, campus_id, title, message, body, type, category, priority, status,
            reference_type, action_url, portal_scope, actor_id, actor_name,
            is_public, public_category, public_slug, public_short_description, public_featured_image_url,
            academic_session, metadata, is_read, created_at, updated_at
        ) VALUES (
            p_institute_id, v_campus_id, v_title, v_desc, v_desc, 'announcement', 'announcement',
            v_prio, v_status, 'announcement', '/admin/notices', 'all', p_actor_id, p_actor_name,
            v_is_public, COALESCE(v_pub_cat, 'Notices'), v_pub_slug, v_pub_short, v_pub_img,
            v_session, v_meta, FALSE, NOW(), NOW()
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.notifications
        SET
            title = COALESCE(v_title, title),
            message = CASE WHEN p_payload ? 'description' THEN COALESCE(v_desc, title) ELSE message END,
            body = CASE WHEN p_payload ? 'description' THEN COALESCE(v_desc, title) ELSE body END,
            priority = CASE WHEN p_payload ? 'priority' THEN v_prio ELSE priority END,
            status = CASE WHEN p_payload ? 'status' THEN v_status ELSE status END,
            campus_id = CASE WHEN p_payload ? 'campus_id' THEN v_campus_id ELSE campus_id END,
            is_public = CASE WHEN (p_payload ? 'is_public' OR p_payload ? 'audience') THEN v_is_public ELSE is_public END,
            public_category = CASE WHEN p_payload ? 'public_category' THEN COALESCE(v_pub_cat, 'Notices') ELSE public_category END,
            public_slug = CASE WHEN p_payload ? 'public_slug' THEN v_pub_slug ELSE public_slug END,
            public_short_description = CASE WHEN p_payload ? 'public_short_description' THEN v_pub_short ELSE public_short_description END,
            public_featured_image_url = CASE WHEN p_payload ? 'public_featured_image_url' THEN v_pub_img ELSE public_featured_image_url END,
            academic_session = CASE WHEN p_payload ? 'academic_session' THEN v_session ELSE academic_session END,
            metadata = metadata || jsonb_strip_nulls(v_meta),
            updated_at = NOW()
        WHERE id = p_id
          AND (p_institute_id IS NULL OR institute_id = p_institute_id)
        RETURNING * INTO v_row;

        IF NOT FOUND THEN
            RETURN jsonb_build_object('found', FALSE);
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'found', TRUE,
        'id', v_row.id,
        'institute_id', v_row.institute_id,
        'title', v_row.title,
        'message', v_row.message,
        'priority', v_row.priority,
        'status', v_row.status,
        'is_public', v_row.is_public,
        'public_category', v_row.public_category,
        'audience', COALESCE(v_row.metadata -> 'audience', '[]'::jsonb),
        'metadata', v_row.metadata,
        'created_at', v_row.created_at
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admin_announcements_delete(
    p_id UUID,
    p_institute_id UUID DEFAULT NULL,
    p_is_cross_inst BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_existing RECORD;
BEGIN
    SELECT id, institute_id INTO v_existing
    FROM public.notifications
    WHERE id = p_id AND category = 'announcement'
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE, 'forbidden', FALSE);
    END IF;

    IF NOT p_is_cross_inst AND v_existing.institute_id IS DISTINCT FROM p_institute_id THEN
        RETURN jsonb_build_object('found', TRUE, 'forbidden', TRUE);
    END IF;

    DELETE FROM public.notifications WHERE id = p_id;
    RETURN jsonb_build_object('found', TRUE, 'forbidden', FALSE, 'deleted', TRUE);
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. PUBLIC STORED PROCEDURES (Announcements, Achievements, Birthdays)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_public_list_announcements(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_academic_session TEXT DEFAULT NULL,
    p_month INTEGER DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_sort TEXT DEFAULT 'latest',
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 5
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_settings JSONB;
    v_page INTEGER := GREATEST(COALESCE(p_page, 1), 1);
    v_size INTEGER;
    v_offset INTEGER;
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_sess TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_academic_session, ''))), '');
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
    v_hide_expired BOOLEAN := FALSE;
    v_new_days INTEGER := 7;
    v_total INTEGER := 0;
    v_categories JSONB := '[]'::jsonb;
    v_items JSONB := '[]'::jsonb;
    v_important JSONB := '[]'::jsonb;
    v_sessions JSONB := '[]'::jsonb;
BEGIN
    PERFORM public.fn_cms_ensure_news_events_ready(p_institute_id);

    SELECT COALESCE(announcement_settings, '{}'::jsonb) INTO v_settings
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND campus_id IS NULL
    LIMIT 1;
    v_settings := COALESCE(v_settings, '{}'::jsonb);

    v_size := LEAST(GREATEST(COALESCE(p_page_size, (v_settings ->> 'items_per_page')::int, 5), 1), 50);
    v_offset := (v_page - 1) * v_size;
    v_hide_expired := COALESCE((v_settings ->> 'hide_expired')::boolean, FALSE);
    v_new_days := GREATEST(COALESCE((v_settings ->> 'new_badge_days')::int, 7), 1);

    -- Dynamic category counts
    WITH active_ann AS (
        SELECT w.*, LOWER(COALESCE(NULLIF(BTRIM(w.category), ''), 'notices')) AS cat_norm
        FROM public.website_content_items w
        WHERE w.institute_id = p_institute_id
          AND w.content_type = 'announcement'
          AND w.workflow_status = 'published'
          AND w.deleted_at IS NULL
          AND (p_campus_id IS NULL OR w.campus_id = p_campus_id OR w.campus_id IS NULL)
          AND (w.publish_from IS NULL OR w.publish_from <= NOW())
          AND (NOT v_hide_expired OR ((w.publish_until IS NULL OR w.publish_until >= NOW()) AND (w.expiry_date IS NULL OR w.expiry_date >= CURRENT_DATE)))
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'name', c.name,
        'slug', c.slug,
        'icon', c.icon,
        'badge_color', c.badge_color,
        'count', COALESCE(cnt.c, 0)
    ) ORDER BY c.display_order ASC, c.name ASC), '[]'::jsonb)
    INTO v_categories
    FROM public.cms_announcement_categories c
    LEFT JOIN (
        SELECT
            CASE
                WHEN cat_norm LIKE '%circular%' THEN 'circulars'
                WHEN cat_norm LIKE '%notice%' THEN 'notices'
                WHEN cat_norm LIKE '%academic%' THEN 'academic-updates'
                WHEN cat_norm LIKE '%exam%' THEN 'examinations'
                WHEN cat_norm LIKE '%holiday%' THEN 'holidays'
                ELSE public.fn_cms_slugify(cat_norm)
            END AS cat_slug,
            COUNT(*)::int AS c
        FROM active_ann
        GROUP BY 1
    ) cnt ON cnt.cat_slug = c.slug
    WHERE c.institute_id = p_institute_id AND c.is_active = TRUE AND c.is_public_visible = TRUE;

    SELECT COUNT(*) INTO v_total
    FROM public.website_content_items w
    WHERE w.institute_id = p_institute_id
      AND w.content_type = 'announcement'
      AND w.workflow_status = 'published'
      AND w.deleted_at IS NULL
      AND (p_campus_id IS NULL OR w.campus_id = p_campus_id OR w.campus_id IS NULL)
      AND (w.publish_from IS NULL OR w.publish_from <= NOW())
      AND (NOT v_hide_expired OR ((w.publish_until IS NULL OR w.publish_until >= NOW()) AND (w.expiry_date IS NULL OR w.expiry_date >= CURRENT_DATE)))
      AND (v_cat IS NULL OR v_cat = 'all' OR public.fn_cms_slugify(COALESCE(w.category, 'notices')) = public.fn_cms_slugify(v_cat) OR LOWER(COALESCE(w.category, '')) = v_cat)
      AND (v_sess IS NULL OR v_sess = 'all' OR LOWER(COALESCE(w.academic_session, '')) = v_sess)
      AND (p_month IS NULL OR EXTRACT(MONTH FROM COALESCE(w.effective_date, (COALESCE(w.published_at, w.created_at) AT TIME ZONE 'Asia/Kolkata')::date))::int = p_month)
      AND (v_q IS NULL OR LOWER(w.title) LIKE '%' || v_q || '%' OR LOWER(COALESCE(w.short_description, w.summary, '')) LIKE '%' || v_q || '%' OR LOWER(COALESCE(w.body_md, '')) LIKE '%' || v_q || '%');

    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb) INTO v_items
    FROM (
        SELECT jsonb_build_object(
            'id', w.id,
            'slug', COALESCE(NULLIF(BTRIM(w.slug), ''), w.id::text),
            'title', w.title,
            'category', COALESCE(NULLIF(BTRIM(w.category), ''), 'Notices'),
            'category_slug', public.fn_cms_slugify(COALESCE(NULLIF(BTRIM(w.category), ''), 'Notices')),
            'short_description', COALESCE(NULLIF(BTRIM(w.short_description), ''), w.summary, ''),
            'priority', COALESCE(w.priority, 'normal'),
            'is_featured', w.is_featured,
            'is_new', (w.show_as_new OR COALESCE(w.published_at, w.created_at) >= NOW() - (v_new_days || ' days')::interval),
            'academic_session', COALESCE(w.academic_session, '2026-27'),
            'published_date', TO_CHAR(COALESCE(w.effective_date, (COALESCE(w.published_at, w.created_at) AT TIME ZONE 'Asia/Kolkata')::date), 'FMDD Mon YYYY'),
            'effective_date', w.effective_date,
            'featured_image_url', COALESCE(w.thumbnail_url, w.featured_image_url, w.image_url, ''),
            'views_count', w.views_count,
            'posted_by_department', COALESCE(w.posted_by_department, w.author_name, 'Administration')
        ) AS item
        FROM public.website_content_items w
        WHERE w.institute_id = p_institute_id
          AND w.content_type = 'announcement'
          AND w.workflow_status = 'published'
          AND w.deleted_at IS NULL
          AND (p_campus_id IS NULL OR w.campus_id = p_campus_id OR w.campus_id IS NULL)
          AND (w.publish_from IS NULL OR w.publish_from <= NOW())
          AND (NOT v_hide_expired OR ((w.publish_until IS NULL OR w.publish_until >= NOW()) AND (w.expiry_date IS NULL OR w.expiry_date >= CURRENT_DATE)))
          AND (v_cat IS NULL OR v_cat = 'all' OR public.fn_cms_slugify(COALESCE(w.category, 'notices')) = public.fn_cms_slugify(v_cat) OR LOWER(COALESCE(w.category, '')) = v_cat)
          AND (v_sess IS NULL OR v_sess = 'all' OR LOWER(COALESCE(w.academic_session, '')) = v_sess)
          AND (p_month IS NULL OR EXTRACT(MONTH FROM COALESCE(w.effective_date, (COALESCE(w.published_at, w.created_at) AT TIME ZONE 'Asia/Kolkata')::date))::int = p_month)
          AND (v_q IS NULL OR LOWER(w.title) LIKE '%' || v_q || '%' OR LOWER(COALESCE(w.short_description, w.summary, '')) LIKE '%' || v_q || '%' OR LOWER(COALESCE(w.body_md, '')) LIKE '%' || v_q || '%')
        ORDER BY
            CASE WHEN LOWER(COALESCE(p_sort, 'latest')) = 'oldest' THEN COALESCE(w.published_at, w.created_at) END ASC,
            CASE WHEN LOWER(COALESCE(p_sort, 'latest')) = 'priority' THEN CASE LOWER(w.priority) WHEN 'urgent' THEN 1 WHEN 'important' THEN 2 ELSE 3 END END ASC,
            COALESCE(w.published_at, w.created_at) DESC, w.sort_order ASC
        LIMIT v_size OFFSET v_offset
    ) sub;

    -- Important / Urgent Notices sidebar
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', w.id,
        'slug', COALESCE(NULLIF(BTRIM(w.slug), ''), w.id::text),
        'title', w.title,
        'category', COALESCE(w.category, 'Notices'),
        'priority', w.priority,
        'published_date', TO_CHAR(COALESCE(w.effective_date, (COALESCE(w.published_at, w.created_at) AT TIME ZONE 'Asia/Kolkata')::date), 'FMDD Mon YYYY')
    ) ORDER BY CASE LOWER(w.priority) WHEN 'urgent' THEN 1 WHEN 'important' THEN 2 ELSE 3 END ASC, COALESCE(w.published_at, w.created_at) DESC), '[]'::jsonb)
    INTO v_important
    FROM (
        SELECT w.*
        FROM public.website_content_items w
        WHERE w.institute_id = p_institute_id
          AND w.content_type = 'announcement'
          AND w.workflow_status = 'published'
          AND w.deleted_at IS NULL
          AND (w.is_featured = TRUE OR LOWER(COALESCE(w.priority, 'normal')) IN ('important', 'urgent'))
        ORDER BY COALESCE(w.published_at, w.created_at) DESC
        LIMIT 5
    ) w;

    SELECT COALESCE(jsonb_agg(DISTINCT COALESCE(NULLIF(BTRIM(academic_session), ''), '2026-27')), '["2026-27"]'::jsonb)
    INTO v_sessions
    FROM public.website_content_items
    WHERE institute_id = p_institute_id AND content_type = 'announcement' AND deleted_at IS NULL;

    RETURN jsonb_build_object(
        'categories', v_categories,
        'items', v_items,
        'important_notices', v_important,
        'academic_sessions', v_sessions,
        'settings', v_settings,
        'pagination', jsonb_build_object(
            'page', v_page,
            'page_size', v_size,
            'total', v_total,
            'total_pages', GREATEST(CEIL(v_total::numeric / v_size)::int, 1)
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_announcement_by_slug(
    p_institute_id UUID,
    p_slug TEXT,
    p_increment_view BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_item public.website_content_items%ROWTYPE;
    v_clean TEXT := NULLIF(BTRIM(COALESCE(p_slug, '')), '');
    v_key_info JSONB := '[]'::jsonb;
    v_attachments JSONB := '[]'::jsonb;
    v_related JSONB := '[]'::jsonb;
    v_dates JSONB := '[]'::jsonb;
    v_settings JSONB := '{}'::jsonb;
BEGIN
    IF v_clean IS NULL THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    SELECT * INTO v_item
    FROM public.website_content_items
    WHERE institute_id = p_institute_id
      AND content_type = 'announcement'
      AND workflow_status = 'published'
      AND deleted_at IS NULL
      AND (LOWER(slug) = LOWER(v_clean) OR id::text = v_clean)
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    IF p_increment_view THEN
        UPDATE public.website_content_items
        SET views_count = COALESCE(views_count, 0) + 1
        WHERE id = v_item.id
        RETURNING views_count INTO v_item.views_count;
    END IF;

    SELECT COALESCE(announcement_settings, '{}'::jsonb) INTO v_settings
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND campus_id IS NULL
    LIMIT 1;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id, 'label', info_label, 'value', info_value, 'icon', icon
    ) ORDER BY sort_order ASC), '[]'::jsonb)
    INTO v_key_info
    FROM public.cms_announcement_key_info
    WHERE announcement_id = v_item.id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', id, 'file_name', file_name, 'file_type', file_type, 'file_size_bytes', file_size_bytes,
        'file_url', file_url, 'is_downloadable', is_downloadable
    ) ORDER BY sort_order ASC), '[]'::jsonb)
    INTO v_attachments
    FROM public.cms_announcement_attachments
    WHERE announcement_id = v_item.id AND is_downloadable = TRUE;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', w.id, 'slug', COALESCE(w.slug, w.id::text), 'title', w.title, 'category', w.category,
        'published_date', TO_CHAR(COALESCE(w.effective_date, (COALESCE(w.published_at, w.created_at) AT TIME ZONE 'Asia/Kolkata')::date), 'FMDD Mon YYYY')
    )), '[]'::jsonb)
    INTO v_related
    FROM (
        SELECT w.*
        FROM public.cms_announcement_related r
        JOIN public.website_content_items w ON w.id = r.related_announcement_id
        WHERE r.announcement_id = v_item.id AND w.workflow_status = 'published' AND w.deleted_at IS NULL
        ORDER BY r.sort_order ASC
        LIMIT 4
    ) w;

    IF jsonb_array_length(v_related) = 0 THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', w.id, 'slug', COALESCE(w.slug, w.id::text), 'title', w.title, 'category', w.category,
            'published_date', TO_CHAR(COALESCE(w.effective_date, (COALESCE(w.published_at, w.created_at) AT TIME ZONE 'Asia/Kolkata')::date), 'FMDD Mon YYYY')
        )), '[]'::jsonb)
        INTO v_related
        FROM (
            SELECT w.*
            FROM public.website_content_items w
            WHERE w.institute_id = p_institute_id AND w.content_type = 'announcement'
              AND w.workflow_status = 'published' AND w.deleted_at IS NULL AND w.id <> v_item.id
            ORDER BY COALESCE(w.published_at, w.created_at) DESC
            LIMIT 4
        ) w;
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', w.id, 'title', w.title, 'date_label', TO_CHAR(COALESCE(w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date), 'FMDD Mon YYYY'),
        'summary', w.summary
    ) ORDER BY w.effective_date ASC NULLS LAST), '[]'::jsonb)
    INTO v_dates
    FROM (
        SELECT id, title, summary, effective_date, created_at
        FROM public.website_content_items
        WHERE institute_id = p_institute_id AND content_type = 'important_date' AND workflow_status = 'published' AND deleted_at IS NULL
        ORDER BY sort_order ASC, effective_date ASC NULLS LAST
        LIMIT 5
    ) w;

    RETURN jsonb_build_object(
        'found', TRUE,
        'item', jsonb_build_object(
            'id', v_item.id,
            'slug', COALESCE(v_item.slug, v_item.id::text),
            'title', v_item.title,
            'subtitle', v_item.subtitle,
            'category', COALESCE(v_item.category, 'Notices'),
            'short_description', COALESCE(v_item.short_description, v_item.summary, ''),
            'body_md', COALESCE(v_item.body_md, ''),
            'instructions_html', COALESCE(v_item.instructions_html, ''),
            'featured_image_url', COALESCE(v_item.featured_image_url, v_item.image_url, ''),
            'priority', COALESCE(v_item.priority, 'normal'),
            'is_featured', v_item.is_featured,
            'is_new', v_item.show_as_new,
            'academic_session', COALESCE(v_item.academic_session, '2026-27'),
            'posted_by_department', COALESCE(v_item.posted_by_department, v_item.author_name, 'Administration'),
            'published_date', TO_CHAR(COALESCE(v_item.effective_date, (COALESCE(v_item.published_at, v_item.created_at) AT TIME ZONE 'Asia/Kolkata')::date), 'FMDD Mon YYYY'),
            'updated_date', TO_CHAR((v_item.updated_at AT TIME ZONE 'Asia/Kolkata')::date, 'FMDD Mon YYYY'),
            'views_count', v_item.views_count,
            'seo_title', v_item.seo_title,
            'seo_description', v_item.seo_description
        ),
        'key_information', v_key_info,
        'attachments', v_attachments,
        'related_announcements', v_related,
        'important_dates', v_dates,
        'settings', COALESCE(v_settings, '{}'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_list_achievements(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_level TEXT DEFAULT NULL,
    p_class_grade TEXT DEFAULT NULL,
    p_academic_session TEXT DEFAULT NULL,
    p_month INTEGER DEFAULT NULL,
    p_year INTEGER DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_sort TEXT DEFAULT 'latest',
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 9
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_settings JSONB;
    v_page INTEGER := GREATEST(COALESCE(p_page, 1), 1);
    v_size INTEGER;
    v_offset INTEGER;
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_lvl TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_level, ''))), '');
    v_cls TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_class_grade, ''))), '');
    v_sess TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_academic_session, ''))), '');
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
    v_total INTEGER := 0;
    v_categories JSONB := '[]'::jsonb;
    v_levels JSONB := '[]'::jsonb;
    v_featured JSONB := NULL;
    v_items JSONB := '[]'::jsonb;
    v_stats JSONB := '{}'::jsonb;
    v_acad_stats JSONB := '{}'::jsonb;
    v_sessions JSONB := '[]'::jsonb;
    v_classes JSONB := '[]'::jsonb;
    v_years JSONB := '[]'::jsonb;
BEGIN
    PERFORM public.fn_cms_ensure_news_events_ready(p_institute_id);

    SELECT COALESCE(achievement_settings, '{}'::jsonb) INTO v_settings
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND campus_id IS NULL
    LIMIT 1;
    v_settings := COALESCE(v_settings, '{}'::jsonb);

    v_size := LEAST(GREATEST(COALESCE(p_page_size, (v_settings ->> 'items_per_page')::int, 9), 1), 60);
    v_offset := (v_page - 1) * v_size;

    -- Category counts
    WITH active_ach AS (
        SELECT w.*, public.fn_cms_slugify(COALESCE(NULLIF(BTRIM(w.category), ''), 'academic')) AS cat_slug
        FROM public.website_content_items w
        WHERE w.institute_id = p_institute_id
          AND w.content_type = 'achievement'
          AND w.workflow_status = 'published'
          AND w.deleted_at IS NULL
          AND (p_campus_id IS NULL OR w.campus_id = p_campus_id OR w.campus_id IS NULL)
          AND (w.publish_from IS NULL OR w.publish_from <= NOW())
          AND (w.publish_until IS NULL OR w.publish_until >= NOW())
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'name', c.name, 'slug', c.slug, 'icon', c.icon, 'badge_color', c.badge_color, 'count', COALESCE(cnt.c, 0)
    ) ORDER BY c.display_order ASC, c.name ASC), '[]'::jsonb)
    INTO v_categories
    FROM public.cms_achievement_categories c
    LEFT JOIN (
        SELECT cat_slug, COUNT(*)::int AS c FROM active_ach GROUP BY cat_slug
    ) cnt ON cnt.cat_slug = c.slug
    WHERE c.institute_id = p_institute_id AND c.is_active = TRUE AND c.is_public_visible = TRUE;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'name', l.name, 'slug', l.slug, 'badge_color', l.badge_color, 'text_color', l.text_color
    ) ORDER BY l.display_order ASC), '[]'::jsonb)
    INTO v_levels
    FROM public.cms_achievement_levels l
    WHERE l.institute_id = p_institute_id AND l.is_active = TRUE AND l.is_public_visible = TRUE;

    -- Featured achievement card
    SELECT jsonb_build_object(
        'id', w.id,
        'slug', COALESCE(NULLIF(BTRIM(w.slug), ''), w.id::text),
        'title', w.title,
        'category', COALESCE(w.category, 'Academic'),
        'category_slug', public.fn_cms_slugify(COALESCE(w.category, 'Academic')),
        'achievement_level', COALESCE(w.achievement_level, 'National Level'),
        'class_grade', COALESCE(w.class_grade, ''),
        'academic_session', COALESCE(w.academic_session, '2026-27'),
        'short_description', COALESCE(NULLIF(BTRIM(w.short_description), ''), w.summary, ''),
        'image_url', COALESCE(w.featured_image_url, w.image_url, w.thumbnail_url, '/api/v1/public/media-asset/subpage_hero_campus.png'),
        'achievement_date', TO_CHAR(COALESCE(w.competition_date, w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date), 'FMDD Mon YYYY')
    )
    INTO v_featured
    FROM public.website_content_items w
    WHERE w.institute_id = p_institute_id
      AND w.content_type = 'achievement'
      AND w.workflow_status = 'published'
      AND w.deleted_at IS NULL
      AND (v_cat IS NULL OR v_cat = 'all' OR public.fn_cms_slugify(COALESCE(w.category, 'academic')) = public.fn_cms_slugify(v_cat))
    ORDER BY w.is_featured DESC, COALESCE(w.competition_date, w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date) DESC
    LIMIT 1;

    -- Filtered count + items
    SELECT COUNT(*) INTO v_total
    FROM public.website_content_items w
    WHERE w.institute_id = p_institute_id
      AND w.content_type = 'achievement'
      AND w.workflow_status = 'published'
      AND w.deleted_at IS NULL
      AND (p_campus_id IS NULL OR w.campus_id = p_campus_id OR w.campus_id IS NULL)
      AND (w.publish_from IS NULL OR w.publish_from <= NOW())
      AND (w.publish_until IS NULL OR w.publish_until >= NOW())
      AND (v_cat IS NULL OR v_cat = 'all' OR public.fn_cms_slugify(COALESCE(w.category, 'academic')) = public.fn_cms_slugify(v_cat))
      AND (v_lvl IS NULL OR v_lvl = 'all' OR public.fn_cms_slugify(COALESCE(w.achievement_level, '')) = public.fn_cms_slugify(v_lvl))
      AND (v_cls IS NULL OR v_cls = 'all' OR LOWER(COALESCE(w.class_grade, '')) LIKE '%' || v_cls || '%')
      AND (v_sess IS NULL OR v_sess = 'all' OR LOWER(COALESCE(w.academic_session, '')) = v_sess)
      AND (p_month IS NULL OR EXTRACT(MONTH FROM COALESCE(w.competition_date, w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date))::int = p_month)
      AND (p_year IS NULL OR EXTRACT(YEAR FROM COALESCE(w.competition_date, w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date))::int = p_year)
      AND (v_q IS NULL OR LOWER(w.title) LIKE '%' || v_q || '%' OR LOWER(COALESCE(w.short_description, w.summary, '')) LIKE '%' || v_q || '%');

    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb) INTO v_items
    FROM (
        SELECT jsonb_build_object(
            'id', w.id,
            'slug', COALESCE(NULLIF(BTRIM(w.slug), ''), w.id::text),
            'title', w.title,
            'category', COALESCE(w.category, 'Academic'),
            'category_slug', public.fn_cms_slugify(COALESCE(w.category, 'Academic')),
            'achievement_level', COALESCE(w.achievement_level, 'School Level'),
            'level_badge_color', COALESCE(lv.badge_color, '#DBEAFE'),
            'level_text_color', COALESCE(lv.text_color, '#1D4ED8'),
            'class_grade', COALESCE(w.class_grade, ''),
            'academic_session', COALESCE(w.academic_session, '2026-27'),
            'short_description', COALESCE(NULLIF(BTRIM(w.short_description), ''), w.summary, ''),
            'image_url', COALESCE(w.thumbnail_url, w.featured_image_url, w.image_url, '/api/v1/public/media-asset/subpage_hero_campus.png'),
            'is_featured', w.is_featured,
            'views_count', w.views_count,
            'achievement_date', TO_CHAR(COALESCE(w.competition_date, w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date), 'FMDD Mon YYYY')
        ) AS item
        FROM public.website_content_items w
        LEFT JOIN public.cms_achievement_levels lv
               ON lv.institute_id = w.institute_id
              AND public.fn_cms_slugify(lv.name) = public.fn_cms_slugify(COALESCE(w.achievement_level, ''))
        WHERE w.institute_id = p_institute_id
          AND w.content_type = 'achievement'
          AND w.workflow_status = 'published'
          AND w.deleted_at IS NULL
          AND (p_campus_id IS NULL OR w.campus_id = p_campus_id OR w.campus_id IS NULL)
          AND (w.publish_from IS NULL OR w.publish_from <= NOW())
          AND (w.publish_until IS NULL OR w.publish_until >= NOW())
          AND (v_cat IS NULL OR v_cat = 'all' OR public.fn_cms_slugify(COALESCE(w.category, 'academic')) = public.fn_cms_slugify(v_cat))
          AND (v_lvl IS NULL OR v_lvl = 'all' OR public.fn_cms_slugify(COALESCE(w.achievement_level, '')) = public.fn_cms_slugify(v_lvl))
          AND (v_cls IS NULL OR v_cls = 'all' OR LOWER(COALESCE(w.class_grade, '')) LIKE '%' || v_cls || '%')
          AND (v_sess IS NULL OR v_sess = 'all' OR LOWER(COALESCE(w.academic_session, '')) = v_sess)
          AND (p_month IS NULL OR EXTRACT(MONTH FROM COALESCE(w.competition_date, w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date))::int = p_month)
          AND (p_year IS NULL OR EXTRACT(YEAR FROM COALESCE(w.competition_date, w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date))::int = p_year)
          AND (v_q IS NULL OR LOWER(w.title) LIKE '%' || v_q || '%' OR LOWER(COALESCE(w.short_description, w.summary, '')) LIKE '%' || v_q || '%')
        ORDER BY
            CASE WHEN LOWER(COALESCE(p_sort, 'latest')) = 'oldest' THEN COALESCE(w.competition_date, w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date) END ASC,
            COALESCE(w.competition_date, w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date) DESC, w.sort_order ASC
        LIMIT v_size OFFSET v_offset
    ) sub;

    SELECT jsonb_build_object(
        'total', COUNT(*),
        'academic', COUNT(*) FILTER (WHERE public.fn_cms_slugify(COALESCE(category, '')) = 'academic'),
        'sports', COUNT(*) FILTER (WHERE public.fn_cms_slugify(COALESCE(category, '')) = 'sports'),
        'arts_culture', COUNT(*) FILTER (WHERE public.fn_cms_slugify(COALESCE(category, '')) = 'arts-culture')
    ),
    jsonb_build_object(
        'total', COUNT(*) FILTER (WHERE public.fn_cms_slugify(COALESCE(category, '')) = 'academic'),
        'national', COUNT(*) FILTER (WHERE public.fn_cms_slugify(COALESCE(category, '')) = 'academic' AND LOWER(COALESCE(achievement_level, '')) LIKE '%national%' AND LOWER(COALESCE(achievement_level, '')) NOT LIKE '%inter%'),
        'international', COUNT(*) FILTER (WHERE public.fn_cms_slugify(COALESCE(category, '')) = 'academic' AND LOWER(COALESCE(achievement_level, '')) LIKE '%international%'),
        'state', COUNT(*) FILTER (WHERE public.fn_cms_slugify(COALESCE(category, '')) = 'academic' AND LOWER(COALESCE(achievement_level, '')) LIKE '%state%')
    )
    INTO v_stats, v_acad_stats
    FROM public.website_content_items
    WHERE institute_id = p_institute_id AND content_type = 'achievement' AND workflow_status = 'published' AND deleted_at IS NULL;

    SELECT
        COALESCE(jsonb_agg(DISTINCT COALESCE(NULLIF(BTRIM(academic_session), ''), '2026-27')), '["2026-27"]'::jsonb),
        COALESCE(jsonb_agg(DISTINCT class_grade) FILTER (WHERE NULLIF(BTRIM(class_grade), '') IS NOT NULL), '[]'::jsonb),
        COALESCE(jsonb_agg(DISTINCT EXTRACT(YEAR FROM COALESCE(competition_date, effective_date, created_at::date))::int), '[]'::jsonb)
    INTO v_sessions, v_classes, v_years
    FROM public.website_content_items
    WHERE institute_id = p_institute_id AND content_type = 'achievement' AND deleted_at IS NULL;

    RETURN jsonb_build_object(
        'categories', v_categories,
        'levels', v_levels,
        'featured', v_featured,
        'items', v_items,
        'statistics', v_stats,
        'academic_statistics', v_acad_stats,
        'filters_meta', jsonb_build_object(
            'sessions', v_sessions,
            'classes', v_classes,
            'years', v_years
        ),
        'settings', v_settings,
        'pagination', jsonb_build_object(
            'page', v_page,
            'page_size', v_size,
            'total', v_total,
            'total_pages', GREATEST(CEIL(v_total::numeric / v_size)::int, 1)
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_get_achievement_by_slug(
    p_institute_id UUID,
    p_slug TEXT,
    p_increment_view BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_item public.website_content_items%ROWTYPE;
    v_clean TEXT := NULLIF(BTRIM(COALESCE(p_slug, '')), '');
    v_settings JSONB := '{}'::jsonb;
    v_students JSONB := '[]'::jsonb;
    v_gallery JSONB := '[]'::jsonb;
    v_docs JSONB := '[]'::jsonb;
    v_related JSONB := '[]'::jsonb;
    v_show_names BOOLEAN := TRUE;
    v_show_photos BOOLEAN := TRUE;
    v_req_consent BOOLEAN := TRUE;
    v_show_class BOOLEAN := TRUE;
    v_show_principal BOOLEAN := TRUE;
    v_lvl RECORD;
BEGIN
    IF v_clean IS NULL THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    SELECT * INTO v_item
    FROM public.website_content_items
    WHERE institute_id = p_institute_id
      AND content_type = 'achievement'
      AND workflow_status = 'published'
      AND deleted_at IS NULL
      AND (LOWER(slug) = LOWER(v_clean) OR id::text = v_clean)
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    IF p_increment_view THEN
        UPDATE public.website_content_items
        SET views_count = COALESCE(views_count, 0) + 1
        WHERE id = v_item.id
        RETURNING views_count INTO v_item.views_count;
    END IF;

    SELECT COALESCE(achievement_settings, '{}'::jsonb) INTO v_settings
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND campus_id IS NULL
    LIMIT 1;
    v_settings := COALESCE(v_settings, '{}'::jsonb);

    v_show_names := COALESCE((v_settings ->> 'show_student_names')::boolean, TRUE);
    v_show_photos := COALESCE((v_settings ->> 'show_student_photos')::boolean, TRUE);
    v_req_consent := COALESCE((v_settings ->> 'require_consent_for_photos')::boolean, TRUE);
    v_show_class := COALESCE((v_settings ->> 'show_class_section')::boolean, TRUE);
    v_show_principal := COALESCE((v_settings ->> 'show_principal_message')::boolean, TRUE);

    IF v_show_names THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', s.id,
            'student_profile_id', s.student_profile_id,
            'student_name', s.student_name,
            'class_name', CASE WHEN v_show_class THEN COALESCE(s.class_name, pr.class, '') ELSE '' END,
            'section_name', CASE WHEN v_show_class THEN COALESCE(s.section_name, '') ELSE '' END,
            'award_received', COALESCE(NULLIF(BTRIM(s.award_received), ''), s.position_rank, 'Winner'),
            'position_rank', COALESCE(s.position_rank, ''),
            'photo_url', CASE
                WHEN v_show_photos AND (NOT v_req_consent OR s.consent_verified) THEN COALESCE(NULLIF(BTRIM(s.photo_url), ''), pr.avatar_url, '')
                ELSE ''
            END
        ) ORDER BY s.sort_order ASC, s.created_at ASC), '[]'::jsonb)
        INTO v_students
        FROM public.cms_achievement_students s
        LEFT JOIN public.profiles pr ON pr.id = s.student_profile_id
        WHERE s.achievement_id = v_item.id
          AND (NOT v_req_consent OR s.consent_verified = TRUE);
    END IF;

    IF COALESCE((v_settings ->> 'show_gallery')::boolean, TRUE) THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', g.id,
            'media_kind', g.media_kind,
            'media_url', g.media_url,
            'thumbnail_url', COALESCE(g.thumbnail_url, g.media_url),
            'caption', COALESCE(g.caption, ''),
            'alt_text', COALESCE(g.alt_text, g.caption, v_item.title),
            'is_cover', g.is_cover
        ) ORDER BY g.is_cover DESC, g.sort_order ASC), '[]'::jsonb)
        INTO v_gallery
        FROM public.cms_achievement_gallery g
        WHERE g.achievement_id = v_item.id
          AND (NOT v_req_consent OR g.consent_verified = TRUE);
    END IF;

    IF COALESCE((v_settings ->> 'show_documents')::boolean, TRUE) THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', d.id,
            'doc_type', d.doc_type,
            'file_name', d.file_name,
            'file_type', d.file_type,
            'file_size_bytes', d.file_size_bytes,
            'file_url', d.file_url
        ) ORDER BY d.sort_order ASC), '[]'::jsonb)
        INTO v_docs
        FROM public.cms_achievement_documents d
        WHERE d.achievement_id = v_item.id AND d.is_downloadable = TRUE;
    END IF;

    IF COALESCE((v_settings ->> 'show_related_achievements')::boolean, TRUE) THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', w.id,
            'slug', COALESCE(w.slug, w.id::text),
            'title', w.title,
            'category', w.category,
            'achievement_level', COALESCE(w.achievement_level, 'School Level'),
            'image_url', COALESCE(w.thumbnail_url, w.featured_image_url, w.image_url, '/api/v1/public/media-asset/subpage_hero_campus.png'),
            'achievement_date', TO_CHAR(COALESCE(w.competition_date, w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date), 'FMDD Mon YYYY')
        )), '[]'::jsonb)
        INTO v_related
        FROM (
            SELECT w.*
            FROM public.cms_achievement_related r
            JOIN public.website_content_items w ON w.id = r.related_achievement_id
            WHERE r.achievement_id = v_item.id AND w.workflow_status = 'published' AND w.deleted_at IS NULL
            ORDER BY r.sort_order ASC LIMIT 4
        ) w;

        IF jsonb_array_length(v_related) = 0 THEN
            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'id', w.id,
                'slug', COALESCE(w.slug, w.id::text),
                'title', w.title,
                'category', w.category,
                'achievement_level', COALESCE(w.achievement_level, 'School Level'),
                'image_url', COALESCE(w.thumbnail_url, w.featured_image_url, w.image_url, '/api/v1/public/media-asset/subpage_hero_campus.png'),
                'achievement_date', TO_CHAR(COALESCE(w.competition_date, w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date), 'FMDD Mon YYYY')
            )), '[]'::jsonb)
            INTO v_related
            FROM (
                SELECT w.*
                FROM public.website_content_items w
                WHERE w.institute_id = p_institute_id AND w.content_type = 'achievement'
                  AND w.workflow_status = 'published' AND w.deleted_at IS NULL AND w.id <> v_item.id
                ORDER BY (public.fn_cms_slugify(w.category) = public.fn_cms_slugify(v_item.category)) DESC,
                         COALESCE(w.competition_date, w.effective_date, (w.created_at AT TIME ZONE 'Asia/Kolkata')::date) DESC
                LIMIT 4
            ) w;
        END IF;
    END IF;

    SELECT badge_color, text_color INTO v_lvl
    FROM public.cms_achievement_levels
    WHERE institute_id = p_institute_id
      AND public.fn_cms_slugify(name) = public.fn_cms_slugify(COALESCE(v_item.achievement_level, ''))
    LIMIT 1;

    RETURN jsonb_build_object(
        'found', TRUE,
        'item', jsonb_build_object(
            'id', v_item.id,
            'slug', COALESCE(v_item.slug, v_item.id::text),
            'title', v_item.title,
            'category', COALESCE(v_item.category, 'Academic'),
            'category_slug', public.fn_cms_slugify(COALESCE(v_item.category, 'Academic')),
            'achievement_level', COALESCE(v_item.achievement_level, 'School Level'),
            'level_badge_color', COALESCE(v_lvl.badge_color, '#FEF3C7'),
            'level_text_color', COALESCE(v_lvl.text_color, '#B45309'),
            'class_grade', COALESCE(v_item.class_grade, ''),
            'academic_session', COALESCE(v_item.academic_session, '2026-27'),
            'short_description', COALESCE(v_item.short_description, v_item.summary, ''),
            'body_md', COALESCE(v_item.body_md, ''),
            'featured_image_url', COALESCE(v_item.featured_image_url, v_item.image_url, ''),
            'image_alt', COALESCE(v_item.image_alt, v_item.title),
            'image_caption', COALESCE(v_item.image_caption, ''),
            'competition_name', COALESCE(v_item.competition_name, v_item.title),
            'organizer', COALESCE(v_item.organizer, ''),
            'competition_date', COALESCE(v_item.competition_date, v_item.effective_date),
            'achievement_date', TO_CHAR(COALESCE(v_item.competition_date, v_item.effective_date, (v_item.created_at AT TIME ZONE 'Asia/Kolkata')::date), 'FMDD Mon YYYY'),
            'venue', COALESCE(v_item.venue, ''),
            'participation_details', COALESCE(v_item.participation_details, ''),
            'position_rank', COALESCE(v_item.position_rank, ''),
            'participants_count', v_item.participants_count,
            'highlights', COALESCE(v_item.achievement_highlights, '[]'::jsonb),
            'views_count', v_item.views_count,
            'principal_message_enabled', (v_show_principal AND v_item.principal_message_enabled),
            'principal_name', COALESCE(v_item.principal_name, 'Principal'),
            'principal_designation', COALESCE(v_item.principal_designation, 'Principal'),
            'principal_photo_url', COALESCE(v_item.principal_photo_url, ''),
            'principal_message', COALESCE(v_item.principal_message, '')
        ),
        'winning_students', v_students,
        'gallery', v_gallery,
        'documents', v_docs,
        'related_achievements', v_related,
        'settings', v_settings
    );
END;
$$;

-- CRITICAL RULE: Strictly NO FUTURE BIRTHDAYS exposed on public page!
CREATE OR REPLACE FUNCTION public.fn_public_get_birthdays(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL,
    p_month INTEGER DEFAULT NULL,
    p_year INTEGER DEFAULT NULL,
    p_client_date DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_settings JSONB := '{}'::jsonb;
    v_tz TEXT := 'Asia/Kolkata';
    v_server_today DATE;
    v_today DATE;
    v_req_month INTEGER;
    v_req_year INTEGER;
    v_today_month INTEGER;
    v_today_day INTEGER;
    v_today_year INTEGER;
    v_show_photos BOOLEAN := TRUE;
    v_show_class BOOLEAN := TRUE;
    v_req_consent BOOLEAN := TRUE;
    v_today_list JSONB := '[]'::jsonb;
    v_month_past_list JSONB := '[]'::jsonb;
    v_calendar_days JSONB := '[]'::jsonb;
    v_wishes JSONB := '[]'::jsonb;
    v_gallery JSONB := '[]'::jsonb;
    v_first_of_month DATE;
    v_last_of_month DATE;
BEGIN
    SELECT COALESCE(birthday_settings, '{}'::jsonb), COALESCE(general_settings ->> 'timezone', 'Asia/Kolkata')
    INTO v_settings, v_tz
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND campus_id IS NULL
    LIMIT 1;
    v_settings := COALESCE(v_settings, '{}'::jsonb);

    v_server_today := (NOW() AT TIME ZONE v_tz)::date;
    -- Never allow querying future dates beyond server today
    v_today := LEAST(COALESCE(p_client_date, v_server_today), v_server_today);
    v_today_month := EXTRACT(MONTH FROM v_today)::int;
    v_today_day := EXTRACT(DAY FROM v_today)::int;
    v_today_year := EXTRACT(YEAR FROM v_today)::int;

    v_req_year := LEAST(COALESCE(p_year, v_today_year), v_today_year);
    v_req_month := COALESCE(p_month, v_today_month);
    IF v_req_month < 1 OR v_req_month > 12 THEN
        v_req_month := v_today_month;
    END IF;
    -- Clamp requested month in current year so future months return empty and never expose future birthdays
    IF v_req_year = v_today_year AND v_req_month > v_today_month THEN
        v_req_month := v_today_month;
    END IF;

    v_show_photos := COALESCE((v_settings ->> 'show_student_photos')::boolean, TRUE);
    v_show_class := COALESCE((v_settings ->> 'show_class_section')::boolean, TRUE);
    v_req_consent := COALESCE((v_settings ->> 'require_consent_for_photos')::boolean, TRUE);

    -- Today's Birthdays (strictly date_of_birth <= v_today AND matching month + day)
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', p.id,
        'full_name', p.full_name,
        'class_section', CASE WHEN v_show_class THEN COALESCE(
            NULLIF(BTRIM(COALESCE(ac.name, p.class, '') || CASE WHEN NULLIF(BTRIM(asec.name), '') IS NOT NULL THEN ' - ' || asec.name ELSE '' END), ''),
            'Student'
        ) ELSE '' END,
        'photo_url', CASE
            WHEN v_show_photos AND (NOT v_req_consent OR COALESCE((
                SELECT bool_or(NOT ma.consent_required OR ma.consent_verified OR COALESCE(mcr.consent_granted, FALSE))
                FROM public.media_assets ma
                LEFT JOIN public.media_consent_records mcr ON mcr.media_asset_id = ma.id
                WHERE ma.institute_id = p.institute_id AND ma.public_url = p.avatar_url AND ma.deleted_at IS NULL
            ), TRUE)) THEN COALESCE(p.avatar_url, '')
            ELSE ''
        END,
        'birthday_label', TO_CHAR(v_today, 'FMDD Mon'),
        'wishes_count', (SELECT COUNT(*)::int FROM public.cms_birthday_wishes bw WHERE bw.student_profile_id = p.id AND bw.wish_date = v_today AND bw.is_approved = TRUE AND bw.is_public = TRUE)
    ) ORDER BY p.full_name ASC), '[]'::jsonb)
    INTO v_today_list
    FROM public.profiles p
    LEFT JOIN LATERAL (
        SELECT sca.class_id, sca.section_id
        FROM public.student_class_assignments sca
        WHERE sca.student_id = p.id
        ORDER BY sca.assigned_at DESC NULLS LAST
        LIMIT 1
    ) st ON TRUE
    LEFT JOIN public.academic_classes ac ON ac.id = st.class_id
    LEFT JOIN public.academic_sections asec ON asec.id = st.section_id
    WHERE p.institute_id = p_institute_id
      AND LOWER(COALESCE(p.role, '')) = 'student'
      AND LOWER(COALESCE(p.status, 'active')) IN ('active', 'enrolled')
      AND p.date_of_birth IS NOT NULL
      AND p.date_of_birth <= v_today
      AND EXTRACT(MONTH FROM p.date_of_birth)::int = v_today_month
      AND EXTRACT(DAY FROM p.date_of_birth)::int = v_today_day;

    -- Earlier This Month / Selected Past Month (STRICTLY <= v_today_day when viewing current month/year; ZERO future birthdays)
    IF COALESCE((v_settings ->> 'allow_month_past_tab')::boolean, TRUE) THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'id', p.id,
            'full_name', p.full_name,
            'class_section', CASE WHEN v_show_class THEN COALESCE(
                NULLIF(BTRIM(COALESCE(ac.name, p.class, '') || CASE WHEN NULLIF(BTRIM(asec.name), '') IS NOT NULL THEN ' - ' || asec.name ELSE '' END), ''),
                'Student'
            ) ELSE '' END,
            'photo_url', CASE WHEN v_show_photos THEN COALESCE(p.avatar_url, '') ELSE '' END,
            'day_of_month', EXTRACT(DAY FROM p.date_of_birth)::int,
            'birthday_label', EXTRACT(DAY FROM p.date_of_birth)::int::text || ' ' || TO_CHAR(MAKE_DATE(v_req_year, v_req_month, 1), 'Mon'),
            'is_today', (v_req_year = v_today_year AND v_req_month = v_today_month AND EXTRACT(DAY FROM p.date_of_birth)::int = v_today_day)
        ) ORDER BY EXTRACT(DAY FROM p.date_of_birth)::int DESC, p.full_name ASC), '[]'::jsonb)
        INTO v_month_past_list
        FROM public.profiles p
        LEFT JOIN LATERAL (
            SELECT sca.class_id, sca.section_id FROM public.student_class_assignments sca WHERE sca.student_id = p.id ORDER BY sca.assigned_at DESC NULLS LAST LIMIT 1
        ) st ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = st.class_id
        LEFT JOIN public.academic_sections asec ON asec.id = st.section_id
        WHERE p.institute_id = p_institute_id
          AND LOWER(COALESCE(p.role, '')) = 'student'
          AND LOWER(COALESCE(p.status, 'active')) IN ('active', 'enrolled')
          AND p.date_of_birth IS NOT NULL
          AND p.date_of_birth <= v_today
          AND EXTRACT(MONTH FROM p.date_of_birth)::int = v_req_month
          AND (
              v_req_year < v_today_year
              OR EXTRACT(DAY FROM p.date_of_birth)::int <= v_today_day
          );
    END IF;

    -- Calendar grid days for selected month/year (strictly hiding future birthdays > v_today)
    v_first_of_month := MAKE_DATE(v_req_year, v_req_month, 1);
    v_last_of_month := (v_first_of_month + INTERVAL '1 month - 1 day')::date;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'day', d::int,
        'date', MAKE_DATE(v_req_year, v_req_month, d::int)::text,
        'is_today', (MAKE_DATE(v_req_year, v_req_month, d::int) = v_today),
        'is_future', (MAKE_DATE(v_req_year, v_req_month, d::int) > v_today),
        'birthday_count', CASE
            WHEN MAKE_DATE(v_req_year, v_req_month, d::int) > v_today THEN 0
            ELSE (
                SELECT COUNT(*)::int FROM public.profiles p
                WHERE p.institute_id = p_institute_id
                  AND LOWER(COALESCE(p.role, '')) = 'student'
                  AND LOWER(COALESCE(p.status, 'active')) IN ('active', 'enrolled')
                  AND p.date_of_birth IS NOT NULL
                  AND p.date_of_birth <= v_today
                  AND EXTRACT(MONTH FROM p.date_of_birth)::int = v_req_month
                  AND EXTRACT(DAY FROM p.date_of_birth)::int = d::int
            )
        END
    ) ORDER BY d ASC), '[]'::jsonb)
    INTO v_calendar_days
    FROM generate_series(1, EXTRACT(DAY FROM v_last_of_month)::int) AS d;

    -- Recent Approved Public Wishes
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', bw.id,
        'student_profile_id', bw.student_profile_id,
        'student_name', COALESCE(pr.full_name, 'Student'),
        'sender_name', bw.sender_name,
        'sender_role', bw.sender_role,
        'message', bw.message,
        'wish_date', TO_CHAR(bw.wish_date, 'FMDD Mon YYYY')
    ) ORDER BY bw.created_at DESC), '[]'::jsonb)
    INTO v_wishes
    FROM (
        SELECT * FROM public.cms_birthday_wishes
        WHERE institute_id = p_institute_id AND is_approved = TRUE AND is_public = TRUE AND wish_date <= v_today
        ORDER BY created_at DESC LIMIT 20
    ) bw
    LEFT JOIN public.profiles pr ON pr.id = bw.student_profile_id;

    -- Birthday Gallery
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', bg.id,
        'title', bg.title,
        'caption', COALESCE(bg.caption, ''),
        'image_url', bg.image_url,
        'event_date', TO_CHAR(bg.event_date, 'FMDD Mon YYYY')
    ) ORDER BY bg.sort_order ASC, bg.created_at DESC), '[]'::jsonb)
    INTO v_gallery
    FROM public.cms_birthday_gallery bg
    WHERE bg.institute_id = p_institute_id AND bg.is_published = TRUE AND bg.consent_verified = TRUE
      AND (bg.event_date IS NULL OR bg.event_date <= v_today);

    RETURN jsonb_build_object(
        'today_date', v_today::text,
        'today_label', TO_CHAR(v_today, 'FMDD Mon YYYY'),
        'current_month', v_req_month,
        'current_year', v_req_year,
        'month_label', TO_CHAR(v_first_of_month, 'FMMonth YYYY'),
        'today_birthdays', v_today_list,
        'month_past_birthdays', v_month_past_list,
        'future_birthdays_hidden', TRUE,
        'calendar_days', v_calendar_days,
        'wishes', v_wishes,
        'gallery', v_gallery,
        'settings', v_settings
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_public_send_birthday_wish(
    p_institute_id UUID,
    p_campus_id UUID DEFAULT NULL,
    p_student_profile_id UUID DEFAULT NULL,
    p_sender_name TEXT DEFAULT NULL,
    p_sender_role TEXT DEFAULT 'Well-wisher',
    p_message TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_settings JSONB := '{}'::jsonb;
    v_req_approval BOOLEAN := FALSE;
    v_name TEXT := NULLIF(BTRIM(COALESCE(p_sender_name, '')), '');
    v_msg TEXT := NULLIF(BTRIM(COALESCE(p_message, '')), '');
    v_row RECORD;
BEGIN
    IF v_name IS NULL OR v_msg IS NULL THEN
        RAISE EXCEPTION 'Sender name and birthday message are required';
    END IF;

    SELECT COALESCE(birthday_settings, '{}'::jsonb) INTO v_settings
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND campus_id IS NULL
    LIMIT 1;
    v_settings := COALESCE(v_settings, '{}'::jsonb);

    IF NOT COALESCE((v_settings ->> 'enable_wishes')::boolean, TRUE) THEN
        RAISE EXCEPTION 'Birthday wishes are currently disabled for this institute';
    END IF;

    IF p_student_profile_id IS NOT NULL THEN
        IF NOT EXISTS (
            SELECT 1 FROM public.profiles
            WHERE id = p_student_profile_id AND institute_id = p_institute_id
              AND date_of_birth IS NOT NULL AND date_of_birth <= CURRENT_DATE
        ) THEN
            RAISE EXCEPTION 'Selected student record not found for birthday wish';
        END IF;
    END IF;

    v_req_approval := COALESCE((v_settings ->> 'require_wish_approval')::boolean, FALSE);

    INSERT INTO public.cms_birthday_wishes (
        institute_id, campus_id, student_profile_id, sender_name, sender_role, message, wish_date, is_approved, is_public
    ) VALUES (
        p_institute_id, p_campus_id, p_student_profile_id, LEFT(v_name, 100), LEFT(COALESCE(p_sender_role, 'Well-wisher'), 60),
        LEFT(v_msg, 500), CURRENT_DATE, (NOT v_req_approval), TRUE
    ) RETURNING * INTO v_row;

    RETURN jsonb_build_object(
        'success', TRUE,
        'id', v_row.id,
        'is_approved', v_row.is_approved,
        'message', CASE WHEN v_row.is_approved THEN 'Birthday wish posted!' ELSE 'Birthday wish submitted for moderation approval.' END
    );
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. WEBSITE CMS ADMIN STORED PROCEDURES (Announcements, Achievements, Categories, Levels, Gallery, Settings, Students)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_cms_list_announcements(
    p_institute_id UUID,
    p_category TEXT DEFAULT NULL,
    p_session TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_sess TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_session, ''))), '');
    v_st TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_status, ''))), '');
    v_pr TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_priority, ''))), '');
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
BEGIN
    PERFORM public.fn_cms_ensure_news_events_ready(p_institute_id);

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', w.id,
            'source_notification_id', w.source_notification_id,
            'title', w.title,
            'slug', COALESCE(w.slug, ''),
            'category', COALESCE(w.category, 'Notices'),
            'short_description', COALESCE(w.short_description, w.summary, ''),
            'priority', COALESCE(w.priority, 'normal'),
            'is_featured', w.is_featured,
            'show_as_new', w.show_as_new,
            'workflow_status', w.workflow_status,
            'academic_session', COALESCE(w.academic_session, '2026-27'),
            'effective_date', w.effective_date,
            'publish_from', w.publish_from,
            'publish_until', w.publish_until,
            'campus_id', w.campus_id,
            'campus_name', COALESCE(c.name, 'All Campuses'),
            'created_by_name', COALESCE(pr.full_name, w.author_name, 'Admin'),
            'views_count', w.views_count,
            'featured_image_url', COALESCE(w.featured_image_url, w.image_url, ''),
            'updated_at', w.updated_at,
            'created_at', w.created_at
        ) ORDER BY w.is_featured DESC, COALESCE(w.effective_date, w.created_at::date) DESC, w.created_at DESC)
        FROM public.website_content_items w
        LEFT JOIN public.campuses c ON c.id = w.campus_id
        LEFT JOIN public.profiles pr ON pr.id = COALESCE(w.updated_by, w.created_by)
        WHERE w.institute_id = p_institute_id
          AND w.content_type = 'announcement'
          AND w.deleted_at IS NULL
          AND (v_cat IS NULL OR v_cat = 'all' OR public.fn_cms_slugify(COALESCE(w.category, '')) = public.fn_cms_slugify(v_cat))
          AND (v_sess IS NULL OR v_sess = 'all' OR LOWER(COALESCE(w.academic_session, '')) = v_sess)
          AND (v_st IS NULL OR v_st = 'all' OR LOWER(w.workflow_status) = v_st)
          AND (v_pr IS NULL OR v_pr = 'all' OR LOWER(COALESCE(w.priority, 'normal')) = v_pr)
          AND (v_q IS NULL OR LOWER(w.title) LIKE '%' || v_q || '%' OR LOWER(COALESCE(w.short_description, w.summary, '')) LIKE '%' || v_q || '%')
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_announcement_detail(p_institute_id UUID, p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_w public.website_content_items%ROWTYPE;
BEGIN
    SELECT * INTO v_w
    FROM public.website_content_items
    WHERE id = p_id AND institute_id = p_institute_id AND content_type = 'announcement' AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    RETURN jsonb_build_object(
        'found', TRUE,
        'item', to_jsonb(v_w),
        'key_information', COALESCE((
            SELECT jsonb_agg(to_jsonb(k) ORDER BY k.sort_order ASC)
            FROM public.cms_announcement_key_info k WHERE k.announcement_id = v_w.id
        ), '[]'::jsonb),
        'attachments', COALESCE((
            SELECT jsonb_agg(to_jsonb(a) ORDER BY a.sort_order ASC)
            FROM public.cms_announcement_attachments a WHERE a.announcement_id = v_w.id
        ), '[]'::jsonb),
        'related_ids', COALESCE((
            SELECT jsonb_agg(r.related_announcement_id ORDER BY r.sort_order ASC)
            FROM public.cms_announcement_related r WHERE r.announcement_id = v_w.id
        ), '[]'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_announcement_full(
    p_institute_id UUID,
    p_actor_id UUID DEFAULT NULL,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id UUID := CASE WHEN COALESCE(p_payload ->> 'id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_campus_id UUID := CASE WHEN COALESCE(p_payload ->> 'campus_id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'campus_id')::uuid ELSE NULL END;
    v_title TEXT := NULLIF(BTRIM(p_payload ->> 'title'), '');
    v_slug TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), public.fn_cms_slugify(v_title) || '-' || LEFT(gen_random_uuid()::text, 5));
    v_wf TEXT := COALESCE(NULLIF(LOWER(BTRIM(p_payload ->> 'workflow_status')), ''), 'draft');
    v_row RECORD;
    v_k JSONB;
    v_idx INTEGER := 0;
BEGIN
    IF v_title IS NULL THEN
        RAISE EXCEPTION 'Announcement title is required';
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.website_content_items (
            institute_id, campus_id, content_type, category, slug, title, short_description, summary, body_md,
            instructions_html, featured_image_url, image_url, thumbnail_url, priority, is_featured, show_as_new,
            workflow_status, academic_session, effective_date, publish_from, publish_until, posted_by_department,
            seo_title, seo_description, seo_url, og_image_url, seo_keywords,
            published_at, created_by, updated_by
        ) VALUES (
            p_institute_id, v_campus_id, 'announcement',
            COALESCE(NULLIF(BTRIM(p_payload ->> 'category'), ''), 'Notices'),
            v_slug, v_title,
            p_payload ->> 'short_description',
            COALESCE(p_payload ->> 'short_description', p_payload ->> 'summary'),
            p_payload ->> 'body_md',
            p_payload ->> 'instructions_html',
            p_payload ->> 'featured_image_url',
            COALESCE(p_payload ->> 'featured_image_url', p_payload ->> 'thumbnail_url'),
            p_payload ->> 'thumbnail_url',
            COALESCE(NULLIF(LOWER(p_payload ->> 'priority'), ''), 'normal'),
            COALESCE((p_payload ->> 'is_featured')::boolean, FALSE),
            COALESCE((p_payload ->> 'show_as_new')::boolean, TRUE),
            v_wf,
            COALESCE(NULLIF(BTRIM(p_payload ->> 'academic_session'), ''), '2026-27'),
            COALESCE(NULLIF(p_payload ->> 'effective_date', '')::date, CURRENT_DATE),
            NULLIF(p_payload ->> 'publish_from', '')::timestamptz,
            NULLIF(p_payload ->> 'publish_until', '')::timestamptz,
            COALESCE(NULLIF(BTRIM(p_payload ->> 'posted_by_department'), ''), 'Administration'),
            p_payload ->> 'seo_title', p_payload ->> 'seo_description', p_payload ->> 'seo_url', p_payload ->> 'og_image_url',
            COALESCE(ARRAY(SELECT jsonb_array_elements_text(p_payload -> 'seo_keywords')), '{}'::text[]),
            CASE WHEN v_wf = 'published' THEN NOW() ELSE NULL END, p_actor_id, p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.website_content_items
        SET
            campus_id = v_campus_id,
            category = COALESCE(NULLIF(BTRIM(p_payload ->> 'category'), ''), category),
            slug = COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), slug),
            title = v_title,
            short_description = p_payload ->> 'short_description',
            summary = COALESCE(p_payload ->> 'short_description', p_payload ->> 'summary'),
            body_md = p_payload ->> 'body_md',
            instructions_html = p_payload ->> 'instructions_html',
            featured_image_url = p_payload ->> 'featured_image_url',
            image_url = COALESCE(p_payload ->> 'featured_image_url', p_payload ->> 'thumbnail_url', image_url),
            thumbnail_url = p_payload ->> 'thumbnail_url',
            priority = COALESCE(NULLIF(LOWER(p_payload ->> 'priority'), ''), priority),
            is_featured = COALESCE((p_payload ->> 'is_featured')::boolean, is_featured),
            show_as_new = COALESCE((p_payload ->> 'show_as_new')::boolean, show_as_new),
            workflow_status = v_wf,
            academic_session = COALESCE(NULLIF(BTRIM(p_payload ->> 'academic_session'), ''), academic_session),
            effective_date = COALESCE(NULLIF(p_payload ->> 'effective_date', '')::date, effective_date),
            publish_from = NULLIF(p_payload ->> 'publish_from', '')::timestamptz,
            publish_until = NULLIF(p_payload ->> 'publish_until', '')::timestamptz,
            posted_by_department = COALESCE(NULLIF(BTRIM(p_payload ->> 'posted_by_department'), ''), posted_by_department),
            seo_title = p_payload ->> 'seo_title',
            seo_description = p_payload ->> 'seo_description',
            seo_url = p_payload ->> 'seo_url',
            og_image_url = p_payload ->> 'og_image_url',
            seo_keywords = CASE WHEN jsonb_typeof(p_payload -> 'seo_keywords') = 'array'
                THEN ARRAY(SELECT jsonb_array_elements_text(p_payload -> 'seo_keywords')) ELSE seo_keywords END,
            published_at = CASE WHEN v_wf = 'published' AND published_at IS NULL THEN NOW() ELSE published_at END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id AND institute_id = p_institute_id AND content_type = 'announcement'
        RETURNING * INTO v_row;
    END IF;

    -- Replace key information rows when supplied
    IF p_payload ? 'key_information' AND jsonb_typeof(p_payload -> 'key_information') = 'array' THEN
        DELETE FROM public.cms_announcement_key_info WHERE announcement_id = v_row.id;
        v_idx := 0;
        FOR v_k IN SELECT * FROM jsonb_array_elements(p_payload -> 'key_information') LOOP
            v_idx := v_idx + 1;
            IF NULLIF(BTRIM(COALESCE(v_k ->> 'info_label', v_k ->> 'label', '')), '') IS NOT NULL THEN
                INSERT INTO public.cms_announcement_key_info (institute_id, announcement_id, info_label, info_value, icon, sort_order)
                VALUES (
                    p_institute_id, v_row.id,
                    COALESCE(v_k ->> 'info_label', v_k ->> 'label'),
                    COALESCE(v_k ->> 'info_value', v_k ->> 'value', ''),
                    COALESCE(v_k ->> 'icon', 'check_circle'), v_idx
                );
            END IF;
        END LOOP;
    END IF;

    -- Replace attachments when supplied
    IF p_payload ? 'attachments' AND jsonb_typeof(p_payload -> 'attachments') = 'array' THEN
        DELETE FROM public.cms_announcement_attachments WHERE announcement_id = v_row.id;
        v_idx := 0;
        FOR v_k IN SELECT * FROM jsonb_array_elements(p_payload -> 'attachments') LOOP
            v_idx := v_idx + 1;
            IF NULLIF(BTRIM(COALESCE(v_k ->> 'file_url', '')), '') IS NOT NULL THEN
                INSERT INTO public.cms_announcement_attachments (
                    institute_id, announcement_id, media_asset_id, file_name, file_type, file_size_bytes, file_url, is_downloadable, sort_order
                ) VALUES (
                    p_institute_id, v_row.id,
                    CASE WHEN COALESCE(v_k ->> 'media_asset_id', '') ~* '^[0-9a-f-]{36}$' THEN (v_k ->> 'media_asset_id')::uuid ELSE NULL END,
                    COALESCE(NULLIF(BTRIM(v_k ->> 'file_name'), ''), 'Document_' || v_idx),
                    COALESCE(NULLIF(BTRIM(v_k ->> 'file_type'), ''), 'PDF'),
                    COALESCE((v_k ->> 'file_size_bytes')::bigint, 0),
                    v_k ->> 'file_url',
                    COALESCE((v_k ->> 'is_downloadable')::boolean, TRUE),
                    v_idx
                );
            END IF;
        END LOOP;
    END IF;

    -- Replace related announcements when supplied
    IF p_payload ? 'related_ids' AND jsonb_typeof(p_payload -> 'related_ids') = 'array' THEN
        DELETE FROM public.cms_announcement_related WHERE announcement_id = v_row.id;
        v_idx := 0;
        FOR v_k IN SELECT * FROM jsonb_array_elements_text(p_payload -> 'related_ids') LOOP
            v_idx := v_idx + 1;
            IF v_k::text ~* '^"[0-9a-f-]{36}"$' THEN
                NULL;
            END IF;
        END LOOP;
        INSERT INTO public.cms_announcement_related (institute_id, announcement_id, related_achievement_id)
        SELECT p_institute_id, v_row.id, rid::uuid
        FROM jsonb_array_elements_text(p_payload -> 'related_ids') AS rid
        WHERE rid ~* '^[0-9a-f-]{36}$' AND rid::uuid <> v_row.id
        ON CONFLICT DO NOTHING;
    END IF;

    RETURN public.fn_cms_get_announcement_detail(p_institute_id, v_row.id);
END;
$$;

-- Fix typo in above block cleanly via CREATE OR REPLACE on fn_cms_upsert_announcement_full (related_announcement_id not related_achievement_id!)
CREATE OR REPLACE FUNCTION public.fn_cms_upsert_announcement_full(
    p_institute_id UUID,
    p_actor_id UUID DEFAULT NULL,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id UUID := CASE WHEN COALESCE(p_payload ->> 'id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_campus_id UUID := CASE WHEN COALESCE(p_payload ->> 'campus_id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'campus_id')::uuid ELSE NULL END;
    v_title TEXT := NULLIF(BTRIM(p_payload ->> 'title'), '');
    v_slug TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), public.fn_cms_slugify(v_title) || '-' || LEFT(gen_random_uuid()::text, 5));
    v_wf TEXT := COALESCE(NULLIF(LOWER(BTRIM(p_payload ->> 'workflow_status')), ''), 'draft');
    v_row RECORD;
    v_k JSONB;
    v_idx INTEGER := 0;
BEGIN
    IF v_title IS NULL THEN
        RAISE EXCEPTION 'Announcement title is required';
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.website_content_items (
            institute_id, campus_id, content_type, category, slug, title, short_description, summary, body_md,
            instructions_html, featured_image_url, image_url, thumbnail_url, priority, is_featured, show_as_new,
            workflow_status, academic_session, effective_date, publish_from, publish_until, posted_by_department,
            seo_title, seo_description, seo_url, og_image_url, seo_keywords,
            published_at, created_by, updated_by
        ) VALUES (
            p_institute_id, v_campus_id, 'announcement',
            COALESCE(NULLIF(BTRIM(p_payload ->> 'category'), ''), 'Notices'),
            v_slug, v_title,
            p_payload ->> 'short_description',
            COALESCE(p_payload ->> 'short_description', p_payload ->> 'summary'),
            p_payload ->> 'body_md',
            p_payload ->> 'instructions_html',
            p_payload ->> 'featured_image_url',
            COALESCE(p_payload ->> 'featured_image_url', p_payload ->> 'thumbnail_url'),
            p_payload ->> 'thumbnail_url',
            COALESCE(NULLIF(LOWER(p_payload ->> 'priority'), ''), 'normal'),
            COALESCE((p_payload ->> 'is_featured')::boolean, FALSE),
            COALESCE((p_payload ->> 'show_as_new')::boolean, TRUE),
            v_wf,
            COALESCE(NULLIF(BTRIM(p_payload ->> 'academic_session'), ''), '2026-27'),
            COALESCE(NULLIF(p_payload ->> 'effective_date', '')::date, CURRENT_DATE),
            NULLIF(p_payload ->> 'publish_from', '')::timestamptz,
            NULLIF(p_payload ->> 'publish_until', '')::timestamptz,
            COALESCE(NULLIF(BTRIM(p_payload ->> 'posted_by_department'), ''), 'Administration'),
            p_payload ->> 'seo_title', p_payload ->> 'seo_description', p_payload ->> 'seo_url', p_payload ->> 'og_image_url',
            COALESCE(ARRAY(SELECT jsonb_array_elements_text(p_payload -> 'seo_keywords')), '{}'::text[]),
            CASE WHEN v_wf = 'published' THEN NOW() ELSE NULL END, p_actor_id, p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.website_content_items
        SET
            campus_id = v_campus_id,
            category = COALESCE(NULLIF(BTRIM(p_payload ->> 'category'), ''), category),
            slug = COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), slug),
            title = v_title,
            short_description = p_payload ->> 'short_description',
            summary = COALESCE(p_payload ->> 'short_description', p_payload ->> 'summary'),
            body_md = p_payload ->> 'body_md',
            instructions_html = p_payload ->> 'instructions_html',
            featured_image_url = p_payload ->> 'featured_image_url',
            image_url = COALESCE(p_payload ->> 'featured_image_url', p_payload ->> 'thumbnail_url', image_url),
            thumbnail_url = p_payload ->> 'thumbnail_url',
            priority = COALESCE(NULLIF(LOWER(p_payload ->> 'priority'), ''), priority),
            is_featured = COALESCE((p_payload ->> 'is_featured')::boolean, is_featured),
            show_as_new = COALESCE((p_payload ->> 'show_as_new')::boolean, show_as_new),
            workflow_status = v_wf,
            academic_session = COALESCE(NULLIF(BTRIM(p_payload ->> 'academic_session'), ''), academic_session),
            effective_date = COALESCE(NULLIF(p_payload ->> 'effective_date', '')::date, effective_date),
            publish_from = NULLIF(p_payload ->> 'publish_from', '')::timestamptz,
            publish_until = NULLIF(p_payload ->> 'publish_until', '')::timestamptz,
            posted_by_department = COALESCE(NULLIF(BTRIM(p_payload ->> 'posted_by_department'), ''), posted_by_department),
            seo_title = p_payload ->> 'seo_title',
            seo_description = p_payload ->> 'seo_description',
            seo_url = p_payload ->> 'seo_url',
            og_image_url = p_payload ->> 'og_image_url',
            seo_keywords = CASE WHEN jsonb_typeof(p_payload -> 'seo_keywords') = 'array'
                THEN ARRAY(SELECT jsonb_array_elements_text(p_payload -> 'seo_keywords')) ELSE seo_keywords END,
            published_at = CASE WHEN v_wf = 'published' AND published_at IS NULL THEN NOW() ELSE published_at END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id AND institute_id = p_institute_id AND content_type = 'announcement'
        RETURNING * INTO v_row;
    END IF;

    IF p_payload ? 'key_information' AND jsonb_typeof(p_payload -> 'key_information') = 'array' THEN
        DELETE FROM public.cms_announcement_key_info WHERE announcement_id = v_row.id;
        v_idx := 0;
        FOR v_k IN SELECT * FROM jsonb_array_elements(p_payload -> 'key_information') LOOP
            v_idx := v_idx + 1;
            IF NULLIF(BTRIM(COALESCE(v_k ->> 'info_label', v_k ->> 'label', '')), '') IS NOT NULL THEN
                INSERT INTO public.cms_announcement_key_info (institute_id, announcement_id, info_label, info_value, icon, sort_order)
                VALUES (
                    p_institute_id, v_row.id,
                    COALESCE(v_k ->> 'info_label', v_k ->> 'label'),
                    COALESCE(v_k ->> 'info_value', v_k ->> 'value', ''),
                    COALESCE(v_k ->> 'icon', 'check_circle'), v_idx
                );
            END IF;
        END LOOP;
    END IF;

    IF p_payload ? 'attachments' AND jsonb_typeof(p_payload -> 'attachments') = 'array' THEN
        DELETE FROM public.cms_announcement_attachments WHERE announcement_id = v_row.id;
        v_idx := 0;
        FOR v_k IN SELECT * FROM jsonb_array_elements(p_payload -> 'attachments') LOOP
            v_idx := v_idx + 1;
            IF NULLIF(BTRIM(COALESCE(v_k ->> 'file_url', '')), '') IS NOT NULL THEN
                INSERT INTO public.cms_announcement_attachments (
                    institute_id, announcement_id, media_asset_id, file_name, file_type, file_size_bytes, file_url, is_downloadable, sort_order
                ) VALUES (
                    p_institute_id, v_row.id,
                    CASE WHEN COALESCE(v_k ->> 'media_asset_id', '') ~* '^[0-9a-f-]{36}$' THEN (v_k ->> 'media_asset_id')::uuid ELSE NULL END,
                    COALESCE(NULLIF(BTRIM(v_k ->> 'file_name'), ''), 'Document_' || v_idx),
                    COALESCE(NULLIF(BTRIM(v_k ->> 'file_type'), ''), 'PDF'),
                    COALESCE((v_k ->> 'file_size_bytes')::bigint, 0),
                    v_k ->> 'file_url',
                    COALESCE((v_k ->> 'is_downloadable')::boolean, TRUE),
                    v_idx
                );
            END IF;
        END LOOP;
    END IF;

    IF p_payload ? 'related_ids' AND jsonb_typeof(p_payload -> 'related_ids') = 'array' THEN
        DELETE FROM public.cms_announcement_related WHERE announcement_id = v_row.id;
        INSERT INTO public.cms_announcement_related (institute_id, announcement_id, related_announcement_id)
        SELECT p_institute_id, v_row.id, rid::uuid
        FROM jsonb_array_elements_text(p_payload -> 'related_ids') AS rid
        WHERE rid ~* '^[0-9a-f-]{36}$' AND rid::uuid <> v_row.id
        ON CONFLICT DO NOTHING;
    END IF;

    RETURN public.fn_cms_get_announcement_detail(p_institute_id, v_row.id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_duplicate_announcement(p_institute_id UUID, p_id UUID, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_src public.website_content_items%ROWTYPE;
    v_new_id UUID;
BEGIN
    SELECT * INTO v_src FROM public.website_content_items WHERE id = p_id AND institute_id = p_institute_id AND content_type = 'announcement' AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    INSERT INTO public.website_content_items (
        institute_id, campus_id, content_type, category, slug, title, short_description, summary, body_md,
        instructions_html, featured_image_url, image_url, thumbnail_url, priority, is_featured, show_as_new,
        workflow_status, academic_session, effective_date, posted_by_department, created_by, updated_by
    ) VALUES (
        v_src.institute_id, v_src.campus_id, 'announcement', v_src.category,
        COALESCE(v_src.slug, public.fn_cms_slugify(v_src.title)) || '-copy-' || LEFT(gen_random_uuid()::text, 4),
        v_src.title || ' (Copy)', v_src.short_description, v_src.summary, v_src.body_md,
        v_src.instructions_html, v_src.featured_image_url, v_src.image_url, v_src.thumbnail_url,
        v_src.priority, FALSE, FALSE, 'draft', v_src.academic_session, v_src.effective_date,
        v_src.posted_by_department, p_actor_id, p_actor_id
    ) RETURNING id INTO v_new_id;

    INSERT INTO public.cms_announcement_key_info (institute_id, announcement_id, info_label, info_value, icon, sort_order)
    SELECT institute_id, v_new_id, info_label, info_value, icon, sort_order
    FROM public.cms_announcement_key_info WHERE announcement_id = v_src.id;

    INSERT INTO public.cms_announcement_attachments (institute_id, announcement_id, media_asset_id, file_name, file_type, file_size_bytes, file_url, is_downloadable, sort_order)
    SELECT institute_id, v_new_id, media_asset_id, file_name, file_type, file_size_bytes, file_url, is_downloadable, sort_order
    FROM public.cms_announcement_attachments WHERE announcement_id = v_src.id;

    RETURN public.fn_cms_get_announcement_detail(p_institute_id, v_new_id);
END;
$$;

-- Announcement Categories Admin SPs
CREATE OR REPLACE FUNCTION public.fn_cms_list_announcement_categories(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.fn_cms_ensure_news_events_ready(p_institute_id);
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', c.id,
            'name', c.name,
            'slug', c.slug,
            'description', COALESCE(c.description, ''),
            'icon', c.icon,
            'badge_color', c.badge_color,
            'display_order', c.display_order,
            'is_active', c.is_active,
            'is_public_visible', c.is_public_visible,
            'is_system', c.is_system,
            'usage_count', (
                SELECT COUNT(*)::int FROM public.website_content_items w
                WHERE w.institute_id = p_institute_id AND w.content_type = 'announcement'
                  AND w.deleted_at IS NULL AND public.fn_cms_slugify(COALESCE(w.category, '')) = c.slug
            )
        ) ORDER BY c.display_order ASC, c.name ASC)
        FROM public.cms_announcement_categories c
        WHERE c.institute_id = p_institute_id
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_announcement_category(p_institute_id UUID, p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id UUID := CASE WHEN COALESCE(p_payload ->> 'id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_name TEXT := NULLIF(BTRIM(p_payload ->> 'name'), '');
    v_slug TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), public.fn_cms_slugify(v_name));
    v_row RECORD;
BEGIN
    IF v_name IS NULL THEN RAISE EXCEPTION 'Category name is required'; END IF;
    IF v_id IS NULL THEN
        INSERT INTO public.cms_announcement_categories (
            institute_id, name, slug, description, icon, badge_color, display_order, is_active, is_public_visible
        ) VALUES (
            p_institute_id, v_name, v_slug, p_payload ->> 'description',
            COALESCE(NULLIF(p_payload ->> 'icon', ''), 'campaign'),
            COALESCE(NULLIF(p_payload ->> 'badge_color', ''), '#1D63DC'),
            COALESCE((p_payload ->> 'display_order')::int, 10),
            COALESCE((p_payload ->> 'is_active')::boolean, TRUE),
            COALESCE((p_payload ->> 'is_public_visible')::boolean, TRUE)
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.cms_announcement_categories
        SET name = v_name, description = p_payload ->> 'description',
            icon = COALESCE(NULLIF(p_payload ->> 'icon', ''), icon),
            badge_color = COALESCE(NULLIF(p_payload ->> 'badge_color', ''), badge_color),
            display_order = COALESCE((p_payload ->> 'display_order')::int, display_order),
            is_active = COALESCE((p_payload ->> 'is_active')::boolean, is_active),
            is_public_visible = COALESCE((p_payload ->> 'is_public_visible')::boolean, is_public_visible),
            updated_at = NOW()
        WHERE id = v_id AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    END IF;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_delete_announcement_category(
    p_institute_id UUID,
    p_id UUID,
    p_reassign_to TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cat RECORD;
    v_used INTEGER := 0;
BEGIN
    SELECT * INTO v_cat FROM public.cms_announcement_categories WHERE id = p_id AND institute_id = p_institute_id LIMIT 1;
    IF NOT FOUND THEN RETURN jsonb_build_object('deleted', FALSE, 'error', 'Category not found'); END IF;

    SELECT COUNT(*) INTO v_used
    FROM public.website_content_items
    WHERE institute_id = p_institute_id AND content_type = 'announcement' AND deleted_at IS NULL
      AND public.fn_cms_slugify(COALESCE(category, '')) = v_cat.slug;

    IF v_used > 0 AND NULLIF(BTRIM(COALESCE(p_reassign_to, '')), '') IS NULL THEN
        RETURN jsonb_build_object('deleted', FALSE, 'in_use', TRUE, 'usage_count', v_used,
            'error', 'Category is used by ' || v_used || ' announcements. Reassign announcements before deleting.');
    END IF;

    IF v_used > 0 THEN
        UPDATE public.website_content_items
        SET category = p_reassign_to, updated_at = NOW()
        WHERE institute_id = p_institute_id AND content_type = 'announcement' AND deleted_at IS NULL
          AND public.fn_cms_slugify(COALESCE(category, '')) = v_cat.slug;
    END IF;

    DELETE FROM public.cms_announcement_categories WHERE id = p_id AND institute_id = p_institute_id;
    RETURN jsonb_build_object('deleted', TRUE);
END;
$$;

-- Achievements Admin SPs
CREATE OR REPLACE FUNCTION public.fn_cms_list_achievements(
    p_institute_id UUID,
    p_category TEXT DEFAULT NULL,
    p_level TEXT DEFAULT NULL,
    p_session TEXT DEFAULT NULL,
    p_class_grade TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_lvl TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_level, ''))), '');
    v_sess TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_session, ''))), '');
    v_cls TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_class_grade, ''))), '');
    v_st TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_status, ''))), '');
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
BEGIN
    PERFORM public.fn_cms_ensure_news_events_ready(p_institute_id);

    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', w.id,
            'title', w.title,
            'slug', COALESCE(w.slug, ''),
            'category', COALESCE(w.category, 'Academic'),
            'achievement_level', COALESCE(w.achievement_level, 'School Level'),
            'class_grade', COALESCE(w.class_grade, ''),
            'academic_session', COALESCE(w.academic_session, '2026-27'),
            'achievement_date', COALESCE(w.competition_date, w.effective_date, w.created_at::date),
            'is_featured', w.is_featured,
            'student_count', GREATEST(COALESCE(w.participants_count, 0), (SELECT COUNT(*)::int FROM public.cms_achievement_students cs WHERE cs.achievement_id = w.id)),
            'workflow_status', w.workflow_status,
            'featured_image_url', COALESCE(w.featured_image_url, w.image_url, ''),
            'views_count', w.views_count,
            'updated_at', w.updated_at
        ) ORDER BY w.is_featured DESC, COALESCE(w.competition_date, w.effective_date, w.created_at::date) DESC, w.created_at DESC)
        FROM public.website_content_items w
        WHERE w.institute_id = p_institute_id
          AND w.content_type = 'achievement'
          AND w.deleted_at IS NULL
          AND (v_cat IS NULL OR v_cat = 'all' OR public.fn_cms_slugify(COALESCE(w.category, '')) = public.fn_cms_slugify(v_cat))
          AND (v_lvl IS NULL OR v_lvl = 'all' OR public.fn_cms_slugify(COALESCE(w.achievement_level, '')) = public.fn_cms_slugify(v_lvl))
          AND (v_sess IS NULL OR v_sess = 'all' OR LOWER(COALESCE(w.academic_session, '')) = v_sess)
          AND (v_cls IS NULL OR v_cls = 'all' OR LOWER(COALESCE(w.class_grade, '')) LIKE '%' || v_cls || '%')
          AND (v_st IS NULL OR v_st = 'all' OR LOWER(w.workflow_status) = v_st)
          AND (v_q IS NULL OR LOWER(w.title) LIKE '%' || v_q || '%' OR LOWER(COALESCE(w.short_description, w.summary, '')) LIKE '%' || v_q || '%')
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_get_achievement_detail(p_institute_id UUID, p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_w public.website_content_items%ROWTYPE;
BEGIN
    SELECT * INTO v_w
    FROM public.website_content_items
    WHERE id = p_id AND institute_id = p_institute_id AND content_type = 'achievement' AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('found', FALSE);
    END IF;

    RETURN jsonb_build_object(
        'found', TRUE,
        'item', to_jsonb(v_w),
        'students', COALESCE((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.sort_order ASC) FROM public.cms_achievement_students s WHERE s.achievement_id = v_w.id), '[]'::jsonb),
        'gallery', COALESCE((SELECT jsonb_agg(to_jsonb(g) ORDER BY g.is_cover DESC, g.sort_order ASC) FROM public.cms_achievement_gallery g WHERE g.achievement_id = v_w.id), '[]'::jsonb),
        'documents', COALESCE((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.sort_order ASC) FROM public.cms_achievement_documents d WHERE d.achievement_id = v_w.id), '[]'::jsonb),
        'related_ids', COALESCE((SELECT jsonb_agg(r.related_achievement_id ORDER BY r.sort_order ASC) FROM public.cms_achievement_related r WHERE r.achievement_id = v_w.id), '[]'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_achievement_full(
    p_institute_id UUID,
    p_actor_id UUID DEFAULT NULL,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id UUID := CASE WHEN COALESCE(p_payload ->> 'id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_campus_id UUID := CASE WHEN COALESCE(p_payload ->> 'campus_id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'campus_id')::uuid ELSE NULL END;
    v_title TEXT := NULLIF(BTRIM(p_payload ->> 'title'), '');
    v_slug TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), public.fn_cms_slugify(v_title) || '-' || LEFT(gen_random_uuid()::text, 5));
    v_wf TEXT := COALESCE(NULLIF(LOWER(BTRIM(p_payload ->> 'workflow_status')), ''), 'draft');
    v_row RECORD;
    v_k JSONB;
    v_idx INTEGER := 0;
BEGIN
    IF v_title IS NULL THEN
        RAISE EXCEPTION 'Achievement title is required';
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.website_content_items (
            institute_id, campus_id, content_type, category, achievement_level, class_grade, slug, title,
            short_description, summary, body_md, featured_image_url, image_url, thumbnail_url, image_alt, image_caption,
            competition_name, organizer, competition_date, effective_date, venue, participation_details, position_rank,
            participants_count, achievement_highlights,
            principal_message_enabled, principal_name, principal_designation, principal_photo_url, principal_message,
            is_featured, academic_session, publish_from, publish_until, workflow_status,
            seo_title, seo_description, seo_url, og_image_url, seo_keywords,
            published_at, created_by, updated_by
        ) VALUES (
            p_institute_id, v_campus_id, 'achievement',
            COALESCE(NULLIF(BTRIM(p_payload ->> 'category'), ''), 'Academic'),
            COALESCE(NULLIF(BTRIM(p_payload ->> 'achievement_level'), ''), 'School Level'),
            p_payload ->> 'class_grade', v_slug, v_title,
            p_payload ->> 'short_description',
            COALESCE(p_payload ->> 'short_description', p_payload ->> 'summary'),
            p_payload ->> 'body_md',
            p_payload ->> 'featured_image_url',
            COALESCE(p_payload ->> 'featured_image_url', p_payload ->> 'thumbnail_url'),
            p_payload ->> 'thumbnail_url',
            p_payload ->> 'image_alt', p_payload ->> 'image_caption',
            p_payload ->> 'competition_name', p_payload ->> 'organizer',
            NULLIF(p_payload ->> 'competition_date', '')::date,
            COALESCE(NULLIF(p_payload ->> 'effective_date', '')::date, NULLIF(p_payload ->> 'competition_date', '')::date, CURRENT_DATE),
            p_payload ->> 'venue', p_payload ->> 'participation_details', p_payload ->> 'position_rank',
            NULLIF(p_payload ->> 'participants_count', '')::int,
            COALESCE(p_payload -> 'achievement_highlights', '[]'::jsonb),
            COALESCE((p_payload ->> 'principal_message_enabled')::boolean, FALSE),
            p_payload ->> 'principal_name', p_payload ->> 'principal_designation',
            p_payload ->> 'principal_photo_url', p_payload ->> 'principal_message',
            COALESCE((p_payload ->> 'is_featured')::boolean, FALSE),
            COALESCE(NULLIF(BTRIM(p_payload ->> 'academic_session'), ''), '2026-27'),
            NULLIF(p_payload ->> 'publish_from', '')::timestamptz,
            NULLIF(p_payload ->> 'publish_until', '')::timestamptz,
            v_wf,
            p_payload ->> 'seo_title', p_payload ->> 'seo_description', p_payload ->> 'seo_url', p_payload ->> 'og_image_url',
            COALESCE(ARRAY(SELECT jsonb_array_elements_text(p_payload -> 'seo_keywords')), '{}'::text[]),
            CASE WHEN v_wf = 'published' THEN NOW() ELSE NULL END, p_actor_id, p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.website_content_items
        SET
            campus_id = v_campus_id,
            category = COALESCE(NULLIF(BTRIM(p_payload ->> 'category'), ''), category),
            achievement_level = COALESCE(NULLIF(BTRIM(p_payload ->> 'achievement_level'), ''), achievement_level),
            class_grade = p_payload ->> 'class_grade',
            slug = COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), slug),
            title = v_title,
            short_description = p_payload ->> 'short_description',
            summary = COALESCE(p_payload ->> 'short_description', p_payload ->> 'summary'),
            body_md = p_payload ->> 'body_md',
            featured_image_url = p_payload ->> 'featured_image_url',
            image_url = COALESCE(p_payload ->> 'featured_image_url', p_payload ->> 'thumbnail_url', image_url),
            thumbnail_url = p_payload ->> 'thumbnail_url',
            image_alt = p_payload ->> 'image_alt',
            image_caption = p_payload ->> 'image_caption',
            competition_name = p_payload ->> 'competition_name',
            organizer = p_payload ->> 'organizer',
            competition_date = NULLIF(p_payload ->> 'competition_date', '')::date,
            effective_date = COALESCE(NULLIF(p_payload ->> 'effective_date', '')::date, NULLIF(p_payload ->> 'competition_date', '')::date, effective_date),
            venue = p_payload ->> 'venue',
            participation_details = p_payload ->> 'participation_details',
            position_rank = p_payload ->> 'position_rank',
            participants_count = NULLIF(p_payload ->> 'participants_count', '')::int,
            achievement_highlights = COALESCE(p_payload -> 'achievement_highlights', achievement_highlights),
            principal_message_enabled = COALESCE((p_payload ->> 'principal_message_enabled')::boolean, principal_message_enabled),
            principal_name = p_payload ->> 'principal_name',
            principal_designation = p_payload ->> 'principal_designation',
            principal_photo_url = p_payload ->> 'principal_photo_url',
            principal_message = p_payload ->> 'principal_message',
            is_featured = COALESCE((p_payload ->> 'is_featured')::boolean, is_featured),
            academic_session = COALESCE(NULLIF(BTRIM(p_payload ->> 'academic_session'), ''), academic_session),
            publish_from = NULLIF(p_payload ->> 'publish_from', '')::timestamptz,
            publish_until = NULLIF(p_payload ->> 'publish_until', '')::timestamptz,
            workflow_status = v_wf,
            seo_title = p_payload ->> 'seo_title',
            seo_description = p_payload ->> 'seo_description',
            seo_url = p_payload ->> 'seo_url',
            og_image_url = p_payload ->> 'og_image_url',
            seo_keywords = CASE WHEN jsonb_typeof(p_payload -> 'seo_keywords') = 'array'
                THEN ARRAY(SELECT jsonb_array_elements_text(p_payload -> 'seo_keywords')) ELSE seo_keywords END,
            published_at = CASE WHEN v_wf = 'published' AND published_at IS NULL THEN NOW() ELSE published_at END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id AND institute_id = p_institute_id AND content_type = 'achievement'
        RETURNING * INTO v_row;
    END IF;

    IF p_payload ? 'students' AND jsonb_typeof(p_payload -> 'students') = 'array' THEN
        DELETE FROM public.cms_achievement_students WHERE achievement_id = v_row.id;
        v_idx := 0;
        FOR v_k IN SELECT * FROM jsonb_array_elements(p_payload -> 'students') LOOP
            v_idx := v_idx + 1;
            IF NULLIF(BTRIM(COALESCE(v_k ->> 'student_name', '')), '') IS NOT NULL THEN
                INSERT INTO public.cms_achievement_students (
                    institute_id, achievement_id, student_profile_id, student_name, admission_number,
                    class_name, section_name, award_received, position_rank, photo_url, consent_verified, is_external, sort_order
                ) VALUES (
                    p_institute_id, v_row.id,
                    CASE WHEN COALESCE(v_k ->> 'student_profile_id', '') ~* '^[0-9a-f-]{36}$' THEN (v_k ->> 'student_profile_id')::uuid ELSE NULL END,
                    v_k ->> 'student_name', v_k ->> 'admission_number',
                    v_k ->> 'class_name', v_k ->> 'section_name',
                    v_k ->> 'award_received', v_k ->> 'position_rank', v_k ->> 'photo_url',
                    COALESCE((v_k ->> 'consent_verified')::boolean, TRUE),
                    COALESCE((v_k ->> 'is_external')::boolean, FALSE),
                    v_idx
                );
            END IF;
        END LOOP;
    END IF;

    IF p_payload ? 'gallery' AND jsonb_typeof(p_payload -> 'gallery') = 'array' THEN
        DELETE FROM public.cms_achievement_gallery WHERE achievement_id = v_row.id;
        v_idx := 0;
        FOR v_k IN SELECT * FROM jsonb_array_elements(p_payload -> 'gallery') LOOP
            v_idx := v_idx + 1;
            IF NULLIF(BTRIM(COALESCE(v_k ->> 'media_url', '')), '') IS NOT NULL THEN
                INSERT INTO public.cms_achievement_gallery (
                    institute_id, achievement_id, media_asset_id, media_kind, media_url, thumbnail_url,
                    caption, alt_text, is_cover, consent_verified, sort_order
                ) VALUES (
                    p_institute_id, v_row.id,
                    CASE WHEN COALESCE(v_k ->> 'media_asset_id', '') ~* '^[0-9a-f-]{36}$' THEN (v_k ->> 'media_asset_id')::uuid ELSE NULL END,
                    COALESCE(NULLIF(v_k ->> 'media_kind', ''), 'image'),
                    v_k ->> 'media_url', COALESCE(v_k ->> 'thumbnail_url', v_k ->> 'media_url'),
                    v_k ->> 'caption', v_k ->> 'alt_text',
                    COALESCE((v_k ->> 'is_cover')::boolean, FALSE),
                    COALESCE((v_k ->> 'consent_verified')::boolean, TRUE),
                    v_idx
                );
            END IF;
        END LOOP;
    END IF;

    IF p_payload ? 'documents' AND jsonb_typeof(p_payload -> 'documents') = 'array' THEN
        DELETE FROM public.cms_achievement_documents WHERE achievement_id = v_row.id;
        v_idx := 0;
        FOR v_k IN SELECT * FROM jsonb_array_elements(p_payload -> 'documents') LOOP
            v_idx := v_idx + 1;
            IF NULLIF(BTRIM(COALESCE(v_k ->> 'file_url', '')), '') IS NOT NULL THEN
                INSERT INTO public.cms_achievement_documents (
                    institute_id, achievement_id, media_asset_id, doc_type, file_name, file_type,
                    file_size_bytes, file_url, is_downloadable, sort_order
                ) VALUES (
                    p_institute_id, v_row.id,
                    CASE WHEN COALESCE(v_k ->> 'media_asset_id', '') ~* '^[0-9a-f-]{36}$' THEN (v_k ->> 'media_asset_id')::uuid ELSE NULL END,
                    COALESCE(NULLIF(v_k ->> 'doc_type', ''), 'Certificate'),
                    COALESCE(NULLIF(v_k ->> 'file_name', ''), 'Document_' || v_idx),
                    COALESCE(NULLIF(v_k ->> 'file_type', ''), 'PDF'),
                    COALESCE((v_k ->> 'file_size_bytes')::bigint, 0),
                    v_k ->> 'file_url',
                    COALESCE((v_k ->> 'is_downloadable')::boolean, TRUE),
                    v_idx
                );
            END IF;
        END LOOP;
    END IF;

    IF p_payload ? 'related_ids' AND jsonb_typeof(p_payload -> 'related_ids') = 'array' THEN
        DELETE FROM public.cms_achievement_related WHERE achievement_id = v_row.id;
        INSERT INTO public.cms_achievement_related (institute_id, achievement_id, related_achievement_id)
        SELECT p_institute_id, v_row.id, rid::uuid
        FROM jsonb_array_elements_text(p_payload -> 'related_ids') AS rid
        WHERE rid ~* '^[0-9a-f-]{36}$' AND rid::uuid <> v_row.id
        ON CONFLICT DO NOTHING;
    END IF;

    RETURN public.fn_cms_get_achievement_detail(p_institute_id, v_row.id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_duplicate_achievement(p_institute_id UUID, p_id UUID, p_actor_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_src public.website_content_items%ROWTYPE;
    v_new_id UUID;
BEGIN
    SELECT * INTO v_src FROM public.website_content_items WHERE id = p_id AND institute_id = p_institute_id AND content_type = 'achievement' AND deleted_at IS NULL;
    IF NOT FOUND THEN RETURN jsonb_build_object('found', FALSE); END IF;

    INSERT INTO public.website_content_items (
        institute_id, campus_id, content_type, category, achievement_level, class_grade, slug, title,
        short_description, summary, body_md, featured_image_url, image_url, thumbnail_url,
        competition_name, organizer, competition_date, effective_date, venue, position_rank, achievement_highlights,
        is_featured, academic_session, workflow_status, created_by, updated_by
    ) VALUES (
        v_src.institute_id, v_src.campus_id, 'achievement', v_src.category, v_src.achievement_level, v_src.class_grade,
        COALESCE(v_src.slug, public.fn_cms_slugify(v_src.title)) || '-copy-' || LEFT(gen_random_uuid()::text, 4),
        v_src.title || ' (Copy)', v_src.short_description, v_src.summary, v_src.body_md,
        v_src.featured_image_url, v_src.image_url, v_src.thumbnail_url,
        v_src.competition_name, v_src.organizer, v_src.competition_date, v_src.effective_date,
        v_src.venue, v_src.position_rank, v_src.achievement_highlights,
        FALSE, v_src.academic_session, 'draft', p_actor_id, p_actor_id
    ) RETURNING id INTO v_new_id;

    INSERT INTO public.cms_achievement_students (institute_id, achievement_id, student_profile_id, student_name, admission_number, class_name, section_name, award_received, position_rank, photo_url, consent_verified, is_external, sort_order)
    SELECT institute_id, v_new_id, student_profile_id, student_name, admission_number, class_name, section_name, award_received, position_rank, photo_url, consent_verified, is_external, sort_order
    FROM public.cms_achievement_students WHERE achievement_id = v_src.id;

    RETURN public.fn_cms_get_achievement_detail(p_institute_id, v_new_id);
END;
$$;

-- Achievement Categories & Levels Admin SPs
CREATE OR REPLACE FUNCTION public.fn_cms_list_achievement_categories(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.fn_cms_ensure_news_events_ready(p_institute_id);
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', c.id, 'name', c.name, 'slug', c.slug, 'description', COALESCE(c.description, ''),
            'icon', c.icon, 'badge_color', c.badge_color, 'display_order', c.display_order,
            'is_active', c.is_active, 'is_public_visible', c.is_public_visible,
            'public_display_settings', c.public_display_settings, 'is_system', c.is_system,
            'usage_count', (
                SELECT COUNT(*)::int FROM public.website_content_items w
                WHERE w.institute_id = p_institute_id AND w.content_type = 'achievement'
                  AND w.deleted_at IS NULL AND public.fn_cms_slugify(COALESCE(w.category, '')) = c.slug
            )
        ) ORDER BY c.display_order ASC, c.name ASC)
        FROM public.cms_achievement_categories c WHERE c.institute_id = p_institute_id
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_achievement_category(p_institute_id UUID, p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id UUID := CASE WHEN COALESCE(p_payload ->> 'id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_name TEXT := NULLIF(BTRIM(p_payload ->> 'name'), '');
    v_slug TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), public.fn_cms_slugify(v_name));
    v_row RECORD;
BEGIN
    IF v_name IS NULL THEN RAISE EXCEPTION 'Category name is required'; END IF;
    IF v_id IS NULL THEN
        INSERT INTO public.cms_achievement_categories (
            institute_id, name, slug, description, icon, badge_color, display_order, is_active, is_public_visible, public_display_settings
        ) VALUES (
            p_institute_id, v_name, v_slug, p_payload ->> 'description',
            COALESCE(NULLIF(p_payload ->> 'icon', ''), 'emoji_events'),
            COALESCE(NULLIF(p_payload ->> 'badge_color', ''), '#1D63DC'),
            COALESCE((p_payload ->> 'display_order')::int, 10),
            COALESCE((p_payload ->> 'is_active')::boolean, TRUE),
            COALESCE((p_payload ->> 'is_public_visible')::boolean, TRUE),
            COALESCE(p_payload -> 'public_display_settings', '{"show_in_tabs":true,"show_stats":true}'::jsonb)
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.cms_achievement_categories
        SET name = v_name, description = p_payload ->> 'description',
            icon = COALESCE(NULLIF(p_payload ->> 'icon', ''), icon),
            badge_color = COALESCE(NULLIF(p_payload ->> 'badge_color', ''), badge_color),
            display_order = COALESCE((p_payload ->> 'display_order')::int, display_order),
            is_active = COALESCE((p_payload ->> 'is_active')::boolean, is_active),
            is_public_visible = COALESCE((p_payload ->> 'is_public_visible')::boolean, is_public_visible),
            public_display_settings = COALESCE(p_payload -> 'public_display_settings', public_display_settings),
            updated_at = NOW()
        WHERE id = v_id AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    END IF;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_delete_achievement_category(p_institute_id UUID, p_id UUID, p_reassign_to TEXT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE v_cat RECORD; v_used INTEGER := 0;
BEGIN
    SELECT * INTO v_cat FROM public.cms_achievement_categories WHERE id = p_id AND institute_id = p_institute_id LIMIT 1;
    IF NOT FOUND THEN RETURN jsonb_build_object('deleted', FALSE, 'error', 'Category not found'); END IF;
    SELECT COUNT(*) INTO v_used FROM public.website_content_items
    WHERE institute_id = p_institute_id AND content_type = 'achievement' AND deleted_at IS NULL AND public.fn_cms_slugify(COALESCE(category, '')) = v_cat.slug;
    IF v_used > 0 AND NULLIF(BTRIM(COALESCE(p_reassign_to, '')), '') IS NULL THEN
        RETURN jsonb_build_object('deleted', FALSE, 'in_use', TRUE, 'usage_count', v_used, 'error', 'Category is in use by ' || v_used || ' achievements.');
    END IF;
    IF v_used > 0 THEN
        UPDATE public.website_content_items SET category = p_reassign_to, updated_at = NOW()
        WHERE institute_id = p_institute_id AND content_type = 'achievement' AND deleted_at IS NULL AND public.fn_cms_slugify(COALESCE(category, '')) = v_cat.slug;
    END IF;
    DELETE FROM public.cms_achievement_categories WHERE id = p_id AND institute_id = p_institute_id;
    RETURN jsonb_build_object('deleted', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_list_achievement_levels(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    PERFORM public.fn_cms_ensure_news_events_ready(p_institute_id);
    RETURN COALESCE((
        SELECT jsonb_agg(to_jsonb(l) ORDER BY l.display_order ASC, l.name ASC)
        FROM public.cms_achievement_levels l WHERE l.institute_id = p_institute_id
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_achievement_level(p_institute_id UUID, p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id UUID := CASE WHEN COALESCE(p_payload ->> 'id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_name TEXT := NULLIF(BTRIM(p_payload ->> 'name'), '');
    v_slug TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'slug'), ''), public.fn_cms_slugify(v_name));
    v_row RECORD;
BEGIN
    IF v_name IS NULL THEN RAISE EXCEPTION 'Level name is required'; END IF;
    IF v_id IS NULL THEN
        INSERT INTO public.cms_achievement_levels (
            institute_id, name, slug, badge_color, text_color, display_order, is_active, is_public_visible
        ) VALUES (
            p_institute_id, v_name, v_slug,
            COALESCE(NULLIF(p_payload ->> 'badge_color', ''), '#DBEAFE'),
            COALESCE(NULLIF(p_payload ->> 'text_color', ''), '#1D4ED8'),
            COALESCE((p_payload ->> 'display_order')::int, 10),
            COALESCE((p_payload ->> 'is_active')::boolean, TRUE),
            COALESCE((p_payload ->> 'is_public_visible')::boolean, TRUE)
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.cms_achievement_levels
        SET name = v_name,
            badge_color = COALESCE(NULLIF(p_payload ->> 'badge_color', ''), badge_color),
            text_color = COALESCE(NULLIF(p_payload ->> 'text_color', ''), text_color),
            display_order = COALESCE((p_payload ->> 'display_order')::int, display_order),
            is_active = COALESCE((p_payload ->> 'is_active')::boolean, is_active),
            is_public_visible = COALESCE((p_payload ->> 'is_public_visible')::boolean, is_public_visible),
            updated_at = NOW()
        WHERE id = v_id AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    END IF;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_delete_achievement_level(p_institute_id UUID, p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    DELETE FROM public.cms_achievement_levels WHERE id = p_id AND institute_id = p_institute_id;
    RETURN jsonb_build_object('deleted', FOUND);
END;
$$;

-- Central Achievement Gallery Admin SPs
CREATE OR REPLACE FUNCTION public.fn_cms_list_achievement_gallery(
    p_institute_id UUID,
    p_achievement_id UUID DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_session TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cat TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_category, ''))), '');
    v_sess TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_session, ''))), '');
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', g.id,
            'achievement_id', g.achievement_id,
            'achievement_title', w.title,
            'category', w.category,
            'academic_session', w.academic_session,
            'media_asset_id', g.media_asset_id,
            'media_kind', g.media_kind,
            'media_url', g.media_url,
            'thumbnail_url', g.thumbnail_url,
            'caption', g.caption,
            'alt_text', g.alt_text,
            'is_cover', g.is_cover,
            'consent_verified', g.consent_verified,
            'sort_order', g.sort_order,
            'created_at', g.created_at
        ) ORDER BY g.is_cover DESC, g.sort_order ASC, g.created_at DESC)
        FROM public.cms_achievement_gallery g
        JOIN public.website_content_items w ON w.id = g.achievement_id
        WHERE g.institute_id = p_institute_id AND w.deleted_at IS NULL
          AND (p_achievement_id IS NULL OR g.achievement_id = p_achievement_id)
          AND (v_cat IS NULL OR v_cat = 'all' OR public.fn_cms_slugify(COALESCE(w.category, '')) = public.fn_cms_slugify(v_cat))
          AND (v_sess IS NULL OR v_sess = 'all' OR LOWER(COALESCE(w.academic_session, '')) = v_sess)
    ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_upsert_achievement_gallery_item(p_institute_id UUID, p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id UUID := CASE WHEN COALESCE(p_payload ->> 'id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
    v_ach_id UUID := (p_payload ->> 'achievement_id')::uuid;
    v_cover BOOLEAN := COALESCE((p_payload ->> 'is_cover')::boolean, FALSE);
    v_row RECORD;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.website_content_items WHERE id = v_ach_id AND institute_id = p_institute_id AND deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Target achievement not found';
    END IF;
    IF v_cover THEN
        UPDATE public.cms_achievement_gallery SET is_cover = FALSE WHERE achievement_id = v_ach_id AND institute_id = p_institute_id;
    END IF;
    IF v_id IS NULL THEN
        INSERT INTO public.cms_achievement_gallery (
            institute_id, achievement_id, media_asset_id, media_kind, media_url, thumbnail_url, caption, alt_text, is_cover, consent_verified, sort_order
        ) VALUES (
            p_institute_id, v_ach_id,
            CASE WHEN COALESCE(p_payload ->> 'media_asset_id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'media_asset_id')::uuid ELSE NULL END,
            COALESCE(NULLIF(p_payload ->> 'media_kind', ''), 'image'),
            p_payload ->> 'media_url',
            COALESCE(NULLIF(p_payload ->> 'thumbnail_url', ''), p_payload ->> 'media_url'),
            p_payload ->> 'caption', p_payload ->> 'alt_text', v_cover,
            COALESCE((p_payload ->> 'consent_verified')::boolean, TRUE),
            COALESCE((p_payload ->> 'sort_order')::int, 0)
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.cms_achievement_gallery
        SET media_kind = COALESCE(NULLIF(p_payload ->> 'media_kind', ''), media_kind),
            caption = p_payload ->> 'caption',
            alt_text = p_payload ->> 'alt_text',
            is_cover = COALESCE((p_payload ->> 'is_cover')::boolean, is_cover),
            consent_verified = COALESCE((p_payload ->> 'consent_verified')::boolean, consent_verified),
            sort_order = COALESCE((p_payload ->> 'sort_order')::int, sort_order)
        WHERE id = v_id AND institute_id = p_institute_id
        RETURNING * INTO v_row;
    END IF;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_delete_achievement_gallery_item(p_institute_id UUID, p_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    DELETE FROM public.cms_achievement_gallery WHERE id = p_id AND institute_id = p_institute_id;
    RETURN jsonb_build_object('deleted', FOUND);
END;
$$;

-- Student Management Lookup for Achievement Winners Picker (reuses profiles + academic_classes + academic_sections)
CREATE OR REPLACE FUNCTION public.fn_cms_search_students(
    p_institute_id UUID,
    p_search TEXT DEFAULT NULL,
    p_class_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
    v_cls TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_class_name, ''))), '');
BEGIN
    RETURN COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
            'id', p.id,
            'full_name', p.full_name,
            'admission_number', COALESCE(p.admission_number, ''),
            'class_name', COALESCE(NULLIF(BTRIM(ac.name), ''), p.class, ''),
            'section_name', COALESCE(asec.name, ''),
            'photo_url', COALESCE(p.avatar_url, ''),
            'date_of_birth', p.date_of_birth
        ) ORDER BY p.full_name ASC)
        FROM public.profiles p
        LEFT JOIN LATERAL (
            SELECT sca.class_id, sca.section_id FROM public.student_class_assignments sca WHERE sca.student_id = p.id ORDER BY sca.assigned_at DESC NULLS LAST LIMIT 1
        ) st ON TRUE
        LEFT JOIN public.academic_classes ac ON ac.id = st.class_id
        LEFT JOIN public.academic_sections asec ON asec.id = st.section_id
        WHERE p.institute_id = p_institute_id
          AND LOWER(COALESCE(p.role, '')) = 'student'
          AND LOWER(COALESCE(p.status, 'active')) IN ('active', 'enrolled')
          AND (v_cls IS NULL OR LOWER(COALESCE(ac.name, p.class, '')) = v_cls)
          AND (v_q IS NULL OR LOWER(p.full_name) LIKE '%' || v_q || '%' OR LOWER(COALESCE(p.admission_number, '')) LIKE '%' || v_q || '%')
        LIMIT 100
    ), '[]'::jsonb);
END;
$$;

-- Settings & Birthday Moderation Admin SPs
CREATE OR REPLACE FUNCTION public.fn_cms_get_news_events_settings(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_row RECORD;
BEGIN
    SELECT announcement_settings, achievement_settings, birthday_settings
    INTO v_row
    FROM public.website_cms_settings
    WHERE institute_id = p_institute_id AND campus_id IS NULL
    LIMIT 1;

    RETURN jsonb_build_object(
        'announcement_settings', COALESCE(v_row.announcement_settings, '{}'::jsonb),
        'achievement_settings', COALESCE(v_row.achievement_settings, '{}'::jsonb),
        'birthday_settings', COALESCE(v_row.birthday_settings, '{}'::jsonb)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_save_news_events_settings(
    p_institute_id UUID,
    p_actor_id UUID DEFAULT NULL,
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    INSERT INTO public.website_cms_settings (institute_id, updated_by)
    VALUES (p_institute_id, p_actor_id)
    ON CONFLICT DO NOTHING;

    UPDATE public.website_cms_settings
    SET
        announcement_settings = CASE WHEN p_payload ? 'announcement_settings' THEN COALESCE(p_payload -> 'announcement_settings', announcement_settings) ELSE announcement_settings END,
        achievement_settings = CASE WHEN p_payload ? 'achievement_settings' THEN COALESCE(p_payload -> 'achievement_settings', achievement_settings) ELSE achievement_settings END,
        birthday_settings = CASE WHEN p_payload ? 'birthday_settings' THEN COALESCE(p_payload -> 'birthday_settings', birthday_settings) || jsonb_build_object('hide_future_birthdays', TRUE) ELSE birthday_settings END,
        updated_by = p_actor_id,
        updated_at = NOW()
    WHERE institute_id = p_institute_id AND campus_id IS NULL;

    RETURN public.fn_cms_get_news_events_settings(p_institute_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_cms_manage_birthday_items(
    p_institute_id UUID,
    p_action TEXT DEFAULT 'list',
    p_payload JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_id UUID := CASE WHEN COALESCE(p_payload ->> 'id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'id')::uuid ELSE NULL END;
BEGIN
    IF p_action = 'approve_wish' AND v_id IS NOT NULL THEN
        UPDATE public.cms_birthday_wishes
        SET is_approved = COALESCE((p_payload ->> 'is_approved')::boolean, TRUE),
            is_public = COALESCE((p_payload ->> 'is_public')::boolean, TRUE)
        WHERE id = v_id AND institute_id = p_institute_id;
    ELSIF p_action = 'delete_wish' AND v_id IS NOT NULL THEN
        DELETE FROM public.cms_birthday_wishes WHERE id = v_id AND institute_id = p_institute_id;
    ELSIF p_action = 'add_gallery' THEN
        INSERT INTO public.cms_birthday_gallery (institute_id, media_asset_id, title, caption, image_url, event_date, consent_verified, is_published)
        VALUES (
            p_institute_id,
            CASE WHEN COALESCE(p_payload ->> 'media_asset_id', '') ~* '^[0-9a-f-]{36}$' THEN (p_payload ->> 'media_asset_id')::uuid ELSE NULL END,
            COALESCE(NULLIF(BTRIM(p_payload ->> 'title'), ''), 'Birthday Celebration'),
            p_payload ->> 'caption',
            p_payload ->> 'image_url',
            NULLIF(p_payload ->> 'event_date', '')::date,
            COALESCE((p_payload ->> 'consent_verified')::boolean, TRUE),
            COALESCE((p_payload ->> 'is_published')::boolean, TRUE)
        );
    ELSIF p_action = 'delete_gallery' AND v_id IS NOT NULL THEN
        DELETE FROM public.cms_birthday_gallery WHERE id = v_id AND institute_id = p_institute_id;
    END IF;

    RETURN jsonb_build_object(
        'wishes', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', bw.id, 'student_profile_id', bw.student_profile_id, 'student_name', COALESCE(pr.full_name, 'Student'),
                'sender_name', bw.sender_name, 'sender_role', bw.sender_role, 'message', bw.message,
                'wish_date', bw.wish_date, 'is_approved', bw.is_approved, 'is_public', bw.is_public, 'created_at', bw.created_at
            ) ORDER BY bw.created_at DESC)
            FROM public.cms_birthday_wishes bw
            LEFT JOIN public.profiles pr ON pr.id = bw.student_profile_id
            WHERE bw.institute_id = p_institute_id
        ), '[]'::jsonb),
        'gallery', COALESCE((
            SELECT jsonb_agg(to_jsonb(bg) ORDER BY bg.sort_order ASC, bg.created_at DESC)
            FROM public.cms_birthday_gallery bg
            WHERE bg.institute_id = p_institute_id
        ), '[]'::jsonb)
    );
END;
$$;

-- -----------------------------------------------------------------------------
-- 9. Update SEO Sitemap & SSR Functions for Announcement & Achievement Detail URLs
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_public_get_sitemap_slugs(p_institute_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_slugs JSONB := '[]'::jsonb;
BEGIN
    PERFORM public.fn_public_ensure_seeded(p_institute_id);
    PERFORM public.fn_cms_ensure_news_events_ready(p_institute_id);

    SELECT COALESCE(jsonb_agg(item ORDER BY priority DESC, slug ASC), '[]'::jsonb)
    INTO v_slugs
    FROM (
        SELECT
            CASE WHEN p.is_homepage THEN '/' ELSE '/' || REGEXP_REPLACE(p.slug, '^/+|/+$', '', 'g') END AS slug,
            p.is_homepage, p.page_group, p.title, p.updated_at,
            CASE WHEN p.is_homepage THEN '1.0' ELSE '0.85' END AS priority
        FROM public.website_pages p
        WHERE p.institute_id = p_institute_id AND p.deleted_at IS NULL
          AND p.workflow_status = 'published' AND p.is_visible = TRUE
          AND COALESCE(p.indexing_enabled, TRUE) = TRUE
          AND COALESCE(p.robots_directive, 'index, follow') NOT ILIKE '%noindex%'
          AND COALESCE(p.metadata ->> 'exclude_sitemap', 'false') <> 'true'
          AND NOT EXISTS (
              SELECT 1 FROM public.website_redirects r
              WHERE r.institute_id = p_institute_id
                AND LOWER(TRIM(BOTH '/' FROM r.from_path)) = LOWER(TRIM(BOTH '/' FROM p.slug))
          )
        UNION ALL
        SELECT
            CASE c.content_type
                WHEN 'news' THEN '/news-events/' || c.slug
                WHEN 'announcement' THEN '/news-events/announcements/' || c.slug
                WHEN 'achievement' THEN '/news-events/achievements/' || c.slug
            END AS slug,
            FALSE AS is_homepage,
            c.content_type AS page_group,
            c.title, c.updated_at, '0.75' AS priority
        FROM public.website_content_items c
        WHERE c.institute_id = p_institute_id
          AND c.content_type IN ('news', 'announcement', 'achievement')
          AND c.workflow_status = 'published'
          AND c.deleted_at IS NULL
          AND COALESCE(NULLIF(BTRIM(c.slug), ''), '') <> ''
    ) item;

    RETURN v_slugs;
END;
$$;

-- Fix any previously Mojibake-encoded page or content titles & apply clean UTF-8
UPDATE public.website_pages
SET title = 'Achievements – Academic', updated_at = NOW()
WHERE slug = 'news-events/achievements/academic' AND title LIKE 'Achievements%';

UPDATE public.website_content_items
SET title = 'National Science Olympiad Triumph — Gold Medallists', updated_at = NOW()
WHERE slug = 'national-science-olympiad-gold-medallists' AND title LIKE 'National Science Olympiad Triumph%';

-- Replace missing campus_front_banner.png fallback in website_cms_settings with existing subpage_hero_campus.png
UPDATE public.website_cms_settings
SET content_display_settings = jsonb_set(
        content_display_settings,
        '{default_fallback_image}',
        to_jsonb(REPLACE(content_display_settings ->> 'default_fallback_image', 'campus_front_banner.png', 'subpage_hero_campus.png'))
    ),
    updated_at = NOW()
WHERE content_display_settings ->> 'default_fallback_image' LIKE '%campus_front_banner.png%';

COMMIT;
