-- =============================================================================
-- Migration 077: Enterprise CMS Security Hardening (RLS on 31+ Tables),
--                Private Admission Documents Bucket, Schema Extensions & QA Cleanup
-- =============================================================================

BEGIN;

-- 1. Create private storage bucket for sensitive admission applicant documents
DO $$
BEGIN
    IF to_regclass('storage.buckets') IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='storage' AND table_name='buckets' AND column_name='allowed_mime_types') THEN
            INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
            VALUES (
                'admission-documents',
                'admission-documents',
                FALSE,
                10485760,
                ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp']
            )
            ON CONFLICT (id) DO UPDATE
            SET public = FALSE,
                file_size_limit = EXCLUDED.file_size_limit,
                allowed_mime_types = EXCLUDED.allowed_mime_types;

            -- Also allow videos and Office/CSV documents in the website-media bucket
            UPDATE storage.buckets
            SET public = TRUE,
                file_size_limit = 52428800
            WHERE id = 'website-media';
        ELSIF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='storage' AND table_name='buckets' AND column_name='public') THEN
            INSERT INTO storage.buckets (id, name, public)
            VALUES ('admission-documents', 'admission-documents', FALSE)
            ON CONFLICT (id) DO UPDATE SET public = FALSE;
            UPDATE storage.buckets SET public = TRUE WHERE id = 'website-media';
        ELSE
            INSERT INTO storage.buckets (id, name)
            VALUES ('admission-documents', 'admission-documents')
            ON CONFLICT (id) DO NOTHING;
        END IF;
    END IF;
END $$;

-- 2. Enable PostgreSQL Row-Level Security (RLS) across ALL website, media &
--    admission tables (defense-in-depth alongside SECURITY DEFINER SPs)
DO $$
DECLARE
    v_tbl TEXT;
    v_tenant_tables TEXT[] := ARRAY[
        'admission_applications',
        'admission_application_documents',
        'admission_document_requirements',
        'admission_application_timeline',
        'admission_interactions',
        'admission_offers',
        'admission_payments',
        'media_assets',
        'media_consent_records',
        'media_folders',
        'media_usage',
        'website_analytics_events',
        'website_campus_life_items',
        'website_cms_config_versions',
        'website_cms_keywords',
        'website_cms_role_permissions',
        'website_cms_settings',
        'website_content_items',
        'website_facilities',
        'website_form_definitions',
        'website_form_submissions',
        'website_gallery_albums',
        'website_gallery_media',
        'website_grades',
        'website_navigation_items',
        'website_navigation_menus',
        'website_newsletter_subscriptions',
        'website_page_sections',
        'website_page_versions',
        'website_pages',
        'website_programmes',
        'website_redirects',
        'website_seo_audits',
        'website_theme_versions',
        'website_themes'
    ];
    v_has_inst BOOLEAN;
    v_has_app BOOLEAN;
BEGIN
    FOREACH v_tbl IN ARRAY v_tenant_tables LOOP
        IF to_regclass('public.' || v_tbl) IS NULL THEN
            CONTINUE;
        END IF;

        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', v_tbl);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', 'sr_full_' || v_tbl, v_tbl);
        EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO service_role USING (TRUE) WITH CHECK (TRUE);', 'sr_full_' || v_tbl, v_tbl);

        SELECT EXISTS (
            SELECT 1 FROM information_schema.columns
            WHERE table_schema = 'public' AND table_name = v_tbl AND column_name = 'institute_id'
        ) INTO v_has_inst;

        IF v_has_inst THEN
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', 'tenant_isolation_' || v_tbl, v_tbl);
            EXECUTE format(
                'CREATE POLICY %I ON public.%I FOR ALL TO authenticated USING (institute_id = public.get_user_institute_id()) WITH CHECK (institute_id = public.get_user_institute_id());',
                'tenant_isolation_' || v_tbl, v_tbl
            );
        ELSE
            SELECT EXISTS (
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = v_tbl AND column_name = 'application_id'
            ) INTO v_has_app;
            IF v_has_app THEN
                EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I;', 'tenant_isolation_' || v_tbl, v_tbl);
                EXECUTE format(
                    'CREATE POLICY %I ON public.%I FOR ALL TO authenticated USING (EXISTS (SELECT 1 FROM public.admission_applications aa WHERE aa.id = application_id AND aa.institute_id = public.get_user_institute_id())) WITH CHECK (EXISTS (SELECT 1 FROM public.admission_applications aa WHERE aa.id = application_id AND aa.institute_id = public.get_user_institute_id()));',
                    'tenant_isolation_' || v_tbl, v_tbl
                );
            END IF;
        END IF;
    END LOOP;
END $$;

-- 2b. Child & Global Website Catalog RLS
ALTER TABLE public.website_form_fields ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS sr_full_website_form_fields ON public.website_form_fields;
CREATE POLICY sr_full_website_form_fields ON public.website_form_fields
    FOR ALL TO service_role USING (TRUE) WITH CHECK (TRUE);
DROP POLICY IF EXISTS tenant_isolation_website_form_fields ON public.website_form_fields;
CREATE POLICY tenant_isolation_website_form_fields ON public.website_form_fields
    FOR ALL TO authenticated
    USING (EXISTS (
        SELECT 1 FROM public.website_form_definitions f
        WHERE f.id = form_id AND f.institute_id = public.get_user_institute_id()
    ))
    WITH CHECK (EXISTS (
        SELECT 1 FROM public.website_form_definitions f
        WHERE f.id = form_id AND f.institute_id = public.get_user_institute_id()
    ));

ALTER TABLE public.website_section_templates ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS sr_full_website_section_templates ON public.website_section_templates;
CREATE POLICY sr_full_website_section_templates ON public.website_section_templates
    FOR ALL TO service_role USING (TRUE) WITH CHECK (TRUE);
DROP POLICY IF EXISTS public_read_website_section_templates ON public.website_section_templates;
CREATE POLICY public_read_website_section_templates ON public.website_section_templates
    FOR SELECT TO anon, authenticated USING (TRUE);

-- 3. Schema Extensions: Media SHA-256 deduplication, thumbnails, WebP variants & Analytics duration/bounce
ALTER TABLE public.media_assets
    ADD COLUMN IF NOT EXISTS sha256_hash TEXT,
    ADD COLUMN IF NOT EXISTS thumbnail_url TEXT,
    ADD COLUMN IF NOT EXISTS webp_url TEXT,
    ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

CREATE INDEX IF NOT EXISTS idx_media_assets_inst_hash
    ON public.media_assets (institute_id, sha256_hash)
    WHERE deleted_at IS NULL AND sha256_hash IS NOT NULL;

ALTER TABLE public.website_analytics_events
    ADD COLUMN IF NOT EXISTS duration_ms INTEGER,
    ADD COLUMN IF NOT EXISTS is_bounce BOOLEAN;

CREATE INDEX IF NOT EXISTS idx_wae_inst_path
    ON public.website_analytics_events (institute_id, page_path, created_at DESC);

-- 4. Purge / Soft-delete leftover QA & sweep synthetic pollution from live tables
UPDATE public.campuses
SET deleted_at = NOW(),
    status = 'INACTIVE',
    updated_at = NOW()
WHERE deleted_at IS NULL
  AND (LOWER(name) LIKE 'scan\_%' ESCAPE '\' OR UPPER(code) LIKE 'SCN\_%' ESCAPE '\');

UPDATE public.institutes
SET deleted_at = NOW(),
    updated_at = NOW()
WHERE deleted_at IS NULL
  AND (name ILIKE 'Sweep Alpha %' OR name ILIKE 'Sweep Beta %' OR name ILIKE 'E2E Aurora Academy %');

COMMIT;
