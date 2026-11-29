-- ============================================================================
-- Migration 615: Enterprise Reports & Templates Studio
-- Integrates natively with EduSHAMIIT Lookup Keys/Values, ra_report_templates,
-- ra_report_template_versions, ra_module_settings, ra_student_results,
-- ra_role_scopes, notifications, and enterprise_audit_logs.
-- Zero duplicate master tables. Multi-tenant strict school_id isolation.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. SEED LOOKUP KEYS & VALUES (REUSING EXISTING lookup_keys / lookup_values)
-- ----------------------------------------------------------------------------
DO $$
DECLARE
    v_school RECORD;
    v_doc_key_id UUID;
    v_paper_key_id UUID;
    v_status_key_id UUID;
BEGIN
    FOR v_school IN SELECT id FROM public.schools LOOP
        -- RA_DOCUMENT_CATEGORY (25 Academic, Examination & Special Document Categories)
        SELECT id INTO v_doc_key_id FROM public.lookup_keys
        WHERE school_id = v_school.id AND key_code = 'RA_DOCUMENT_CATEGORY' AND deleted_at IS NULL LIMIT 1;
        IF v_doc_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_code, key_name, description, key_type, icon, status)
            VALUES (v_school.id, 'RA_DOCUMENT_CATEGORY', 'Report & Template Document Category', 'Categories for Examination, Academic & Special Certificates/Templates', 'SYSTEM', 'description', 'ACTIVE')
            RETURNING id INTO v_doc_key_id;
        END IF;

        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order, status)
        VALUES
            -- A. Examination documents
            (v_doc_key_id, v_school.id, 'Annual Examination Report Card', 'ANNUAL_REPORT_CARD', 'Examination Documents', 1, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Half-Yearly Examination Report Card', 'HALF_YEARLY_REPORT_CARD', 'Examination Documents', 2, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Quarterly Examination Report Card', 'QUARTERLY_REPORT_CARD', 'Examination Documents', 3, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Monthly Assessment Report', 'MONTHLY_ASSESSMENT_REPORT', 'Examination Documents', 4, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Unit Test Result', 'UNIT_TEST_RESULT', 'Examination Documents', 5, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Practical Examination Result', 'PRACTICAL_EXAM_RESULT', 'Examination Documents', 6, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Internal Assessment Report', 'INTERNAL_ASSESSMENT_REPORT', 'Examination Documents', 7, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Final Examination Result', 'FINAL_EXAM_RESULT', 'Examination Documents', 8, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Semester Result', 'SEMESTER_RESULT', 'Examination Documents', 9, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'University Examination Result', 'UNIVERSITY_EXAM_RESULT', 'Examination Documents', 10, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Consolidated Academic Result', 'CONSOLIDATED_RESULT', 'Examination Documents', 11, 'ACTIVE'),
            -- B. Academic documents
            (v_doc_key_id, v_school.id, 'Student Progress Report', 'STUDENT_PROGRESS_REPORT', 'Academic Documents', 12, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Student Performance Report', 'STUDENT_PERFORMANCE_REPORT', 'Academic Documents', 13, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Subject-Wise Performance Report', 'SUBJECT_WISE_REPORT', 'Academic Documents', 14, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Attendance & Academic Performance Report', 'ATTENDANCE_ACADEMIC_REPORT', 'Academic Documents', 15, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Remedial Performance Report', 'REMEDIAL_PERFORMANCE_REPORT', 'Academic Documents', 16, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Improvement Report', 'IMPROVEMENT_REPORT', 'Academic Documents', 17, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Cumulative Academic Transcript', 'CUMULATIVE_TRANSCRIPT', 'Academic Documents', 18, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Transfer Performance Summary', 'TRANSFER_SUMMARY', 'Academic Documents', 19, 'ACTIVE'),
            -- C. Special documents
            (v_doc_key_id, v_school.id, 'Merit Certificate', 'MERIT_CERTIFICATE', 'Special Documents', 20, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Achievement Certificate', 'ACHIEVEMENT_CERTIFICATE', 'Special Documents', 21, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Rank Certificate', 'RANK_CERTIFICATE', 'Special Documents', 22, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Participation Certificate', 'PARTICIPATION_CERTIFICATE', 'Special Documents', 23, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Distinction Certificate', 'DISTINCTION_CERTIFICATE', 'Special Documents', 24, 'ACTIVE'),
            (v_doc_key_id, v_school.id, 'Custom Academic Document', 'CUSTOM_DOCUMENT', 'Special Documents', 25, 'ACTIVE')
        ON CONFLICT DO NOTHING;

        -- RA_PAPER_SIZE
        SELECT id INTO v_paper_key_id FROM public.lookup_keys
        WHERE school_id = v_school.id AND key_code = 'RA_PAPER_SIZE' AND deleted_at IS NULL LIMIT 1;
        IF v_paper_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_code, key_name, description, key_type, icon, status)
            VALUES (v_school.id, 'RA_PAPER_SIZE', 'Report Paper Sizes', 'Standard & custom page dimensions for academic templates', 'SYSTEM', 'aspect_ratio', 'ACTIVE')
            RETURNING id INTO v_paper_key_id;
        END IF;

        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order, status)
        VALUES
            (v_paper_key_id, v_school.id, 'A4 (210 x 297 mm)', 'A4', '210x297', 1, 'ACTIVE'),
            (v_paper_key_id, v_school.id, 'A3 (297 x 420 mm)', 'A3', '297x420', 2, 'ACTIVE'),
            (v_paper_key_id, v_school.id, 'Letter (216 x 279 mm)', 'LETTER', '216x279', 3, 'ACTIVE'),
            (v_paper_key_id, v_school.id, 'Legal (216 x 356 mm)', 'LEGAL', '216x356', 4, 'ACTIVE'),
            (v_paper_key_id, v_school.id, 'Custom Dimensions', 'CUSTOM', 'Custom', 5, 'ACTIVE')
        ON CONFLICT DO NOTHING;

        -- RA_TEMPLATE_WORKFLOW_STATUS
        SELECT id INTO v_status_key_id FROM public.lookup_keys
        WHERE school_id = v_school.id AND key_code = 'RA_TEMPLATE_WORKFLOW_STATUS' AND deleted_at IS NULL LIMIT 1;
        IF v_status_key_id IS NULL THEN
            INSERT INTO public.lookup_keys (school_id, key_code, key_name, description, key_type, icon, status)
            VALUES (v_school.id, 'RA_TEMPLATE_WORKFLOW_STATUS', 'Template Approval Status', 'Lifecycle workflow states for academic report templates', 'SYSTEM', 'verified', 'ACTIVE')
            RETURNING id INTO v_status_key_id;
        END IF;

        INSERT INTO public.lookup_values (lookup_key_id, school_id, value_name, value_code, description, sort_order, status)
        VALUES
            (v_status_key_id, v_school.id, 'Draft', 'DRAFT', 'Editable template draft', 1, 'ACTIVE'),
            (v_status_key_id, v_school.id, 'Submitted for Review', 'SUBMITTED', 'Submitted to Academic Head / Reviewer', 2, 'ACTIVE'),
            (v_status_key_id, v_school.id, 'Under Review', 'UNDER_REVIEW', 'Currently under institutional verification', 3, 'ACTIVE'),
            (v_status_key_id, v_school.id, 'Changes Requested', 'CHANGES_REQUESTED', 'Returned to designer for revision', 4, 'ACTIVE'),
            (v_status_key_id, v_school.id, 'Approved', 'APPROVED', 'Approved and ready for publishing', 5, 'ACTIVE'),
            (v_status_key_id, v_school.id, 'Published', 'PUBLISHED', 'Live & active for student report card generation', 6, 'ACTIVE'),
            (v_status_key_id, v_school.id, 'Archived', 'ARCHIVED', 'Retired from active selection while preserving history', 7, 'ACTIVE')
        ON CONFLICT DO NOTHING;
    END LOOP;
END $$;

-- ----------------------------------------------------------------------------
-- 2. EXTEND ra_module_settings FOR TEMPLATE & PRINT/PDF DEFAULTS
-- ----------------------------------------------------------------------------
ALTER TABLE public.ra_module_settings
    ADD COLUMN IF NOT EXISTS template_settings JSONB NOT NULL DEFAULT '{
        "default_template_id": null,
        "default_theme_id": null,
        "default_paper_size": "A4",
        "default_orientation": "Portrait",
        "default_font_family": "Helvetica",
        "document_naming_convention": "{admission_no}_{student_name}_{academic_year}_ReportCard",
        "result_card_numbering_prefix": "RC-{FY}-",
        "qr_verification_enabled": true,
        "watermark_enabled": false,
        "watermark_text": "OFFICIAL ACADEMIC RECORD",
        "allow_student_print": true,
        "allow_student_download": true,
        "student_portal_visible": true,
        "parent_portal_visible": true,
        "require_template_approval": true,
        "version_retention_count": 25,
        "archive_policy": "PRESERVE_PUBLISHED_SNAPSHOTS"
    }'::jsonb,
    ADD COLUMN IF NOT EXISTS print_pdf_settings JSONB NOT NULL DEFAULT '{
        "paper_size": "A4",
        "orientation": "Portrait",
        "font_family": "Helvetica",
        "margin_top_pt": 24,
        "margin_right_pt": 24,
        "margin_bottom_pt": 24,
        "margin_left_pt": 24,
        "show_page_numbers": true,
        "page_number_format": "Page {current} of {total}",
        "default_header_enabled": true,
        "default_footer_enabled": true,
        "dpi": 300,
        "embed_fonts": true,
        "bulk_batch_size": 50,
        "include_verification_qr": true
    }'::jsonb;

-- ----------------------------------------------------------------------------
-- 3. THEME STUDIO TABLES
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.ra_template_themes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    theme_code VARCHAR(64),
    theme_name VARCHAR(120) NOT NULL,
    description TEXT DEFAULT '',
    is_system BOOLEAN NOT NULL DEFAULT FALSE,
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    is_archived BOOLEAN NOT NULL DEFAULT FALSE,
    version_no INTEGER NOT NULL DEFAULT 1,
    theme_config JSONB NOT NULL DEFAULT '{
        "primary_color": "#1E40AF",
        "secondary_color": "#0EA5E9",
        "accent_color": "#7C3AED",
        "background_color": "#FFFFFF",
        "surface_color": "#F8FAFC",
        "text_color": "#0F172A",
        "heading_color": "#1E3A8A",
        "table_header_color": "#1D4ED8",
        "table_row_color": "#FFFFFF",
        "table_alt_row_color": "#F1F5F9",
        "border_color": "#CBD5E1",
        "highlight_color": "#DBEAFE",
        "heading_font": "Poppins",
        "body_font": "Inter",
        "font_size_base": 11,
        "margin_top": 24,
        "margin_right": 24,
        "margin_bottom": 24,
        "margin_left": 24,
        "header_design": "Wave Curve",
        "footer_design": "Classic Border",
        "logo_placement": "left",
        "watermark_enabled": false,
        "signature_style": "Standard Line + Seal",
        "border_pattern": "classic_grid",
        "chart_colors": ["#2563EB", "#10B981", "#F59E0B", "#7C3AED", "#EC4899"]
    }'::jsonb,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_ra_template_themes_code ON public.ra_template_themes(school_id, theme_code) WHERE theme_code IS NOT NULL AND is_archived = FALSE;

CREATE TABLE IF NOT EXISTS public.ra_template_theme_versions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    theme_id UUID NOT NULL REFERENCES public.ra_template_themes(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    version_no INTEGER NOT NULL,
    snapshot_json JSONB NOT NULL,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (theme_id, version_no)
);

-- ----------------------------------------------------------------------------
-- 4. UPGRADE EXISTING ra_report_templates & ra_report_template_versions
-- ----------------------------------------------------------------------------
ALTER TABLE public.ra_report_templates DROP CONSTRAINT IF EXISTS ra_report_templates_status_check;
ALTER TABLE public.ra_report_templates
    ADD CONSTRAINT ra_report_templates_status_check
    CHECK (status IN ('Active','Draft','Inactive','Published','Archived'));

ALTER TABLE public.ra_report_templates
    ADD COLUMN IF NOT EXISTS document_category VARCHAR(80) DEFAULT 'ANNUAL_REPORT_CARD',
    ADD COLUMN IF NOT EXISTS academic_year VARCHAR(50) DEFAULT '2026-27',
    ADD COLUMN IF NOT EXISTS campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS department_name VARCHAR(120) DEFAULT 'All Departments',
    ADD COLUMN IF NOT EXISTS programme_name VARCHAR(120) DEFAULT 'All Programmes',
    ADD COLUMN IF NOT EXISTS applicable_classes JSONB NOT NULL DEFAULT '["All Classes"]'::jsonb,
    ADD COLUMN IF NOT EXISTS page_width_mm NUMERIC(7,2) DEFAULT 210.0,
    ADD COLUMN IF NOT EXISTS page_height_mm NUMERIC(7,2) DEFAULT 297.0,
    ADD COLUMN IF NOT EXISTS pages_count INTEGER NOT NULL DEFAULT 1,
    ADD COLUMN IF NOT EXISTS theme_id UUID REFERENCES public.ra_template_themes(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS document_schema JSONB NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS approval_status VARCHAR(40) NOT NULL DEFAULT 'PUBLISHED',
    ADD COLUMN IF NOT EXISTS is_favorite BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS is_archived BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS lock_version INTEGER NOT NULL DEFAULT 1,
    ADD COLUMN IF NOT EXISTS published_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS published_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS preflight_warnings JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS custom_settings JSONB NOT NULL DEFAULT '{}'::jsonb;

ALTER TABLE public.ra_report_template_versions
    ADD COLUMN IF NOT EXISTS change_summary TEXT DEFAULT 'Template updated',
    ADD COLUMN IF NOT EXISTS approval_status VARCHAR(40) DEFAULT 'DRAFT',
    ADD COLUMN IF NOT EXISTS diff_summary JSONB NOT NULL DEFAULT '{}'::jsonb;

-- ----------------------------------------------------------------------------
-- 5. NEW STUDIO TABLES (REUSABLE BLOCKS, ASSIGNMENTS, APPROVALS, DOCUMENTS, JOBS)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.ra_template_reusable_blocks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    block_name VARCHAR(160) NOT NULL,
    category VARCHAR(60) NOT NULL DEFAULT 'Custom Components',
    description TEXT DEFAULT '',
    block_schema JSONB NOT NULL DEFAULT '[]'::jsonb,
    component_count INTEGER NOT NULL DEFAULT 1,
    version_no INTEGER NOT NULL DEFAULT 1,
    is_system BOOLEAN NOT NULL DEFAULT FALSE,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ra_blocks_school ON public.ra_template_reusable_blocks(school_id, category);

CREATE TABLE IF NOT EXISTS public.ra_template_assignments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    template_id UUID NOT NULL REFERENCES public.ra_report_templates(id) ON DELETE CASCADE,
    campus_id UUID REFERENCES public.campuses(id) ON DELETE SET NULL,
    academic_year VARCHAR(50) NOT NULL DEFAULT '2026-27',
    institution_tier VARCHAR(60) DEFAULT 'ALL',
    department_name VARCHAR(120) DEFAULT 'All',
    programme_name VARCHAR(120) DEFAULT 'All',
    class_name VARCHAR(120) NOT NULL DEFAULT 'All Classes',
    section_name VARCHAR(60) NOT NULL DEFAULT 'All',
    course_name VARCHAR(120) DEFAULT 'All',
    semester_label VARCHAR(60) DEFAULT 'All',
    exam_id UUID REFERENCES public.exams(id) ON DELETE CASCADE,
    assessment_type_code VARCHAR(60) DEFAULT 'ALL',
    student_category VARCHAR(60) DEFAULT 'ALL',
    priority_score INTEGER NOT NULL DEFAULT 10,
    effective_from DATE,
    effective_to DATE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    notes TEXT DEFAULT '',
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ra_tpl_assign_resolve ON public.ra_template_assignments(school_id, academic_year, is_active, priority_score DESC);

CREATE TABLE IF NOT EXISTS public.ra_template_approvals (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    template_id UUID NOT NULL REFERENCES public.ra_report_templates(id) ON DELETE CASCADE,
    version_no INTEGER NOT NULL DEFAULT 1,
    action VARCHAR(40) NOT NULL CHECK (action IN ('SUBMIT','START_REVIEW','REQUEST_CHANGES','APPROVE','REJECT','PUBLISH','UNPUBLISH','ARCHIVE','RESTORE','COMMENT')),
    from_status VARCHAR(40),
    to_status VARCHAR(40),
    comments TEXT DEFAULT '',
    validation_report JSONB NOT NULL DEFAULT '{}'::jsonb,
    actor_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    actor_name VARCHAR(200) DEFAULT 'Staff',
    actor_role VARCHAR(60) DEFAULT 'admin',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ra_tpl_approvals_tpl ON public.ra_template_approvals(template_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.ra_generated_documents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    result_id UUID REFERENCES public.ra_student_results(id) ON DELETE SET NULL,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    template_id UUID REFERENCES public.ra_report_templates(id) ON DELETE SET NULL,
    template_version_no INTEGER NOT NULL DEFAULT 1,
    result_version_no INTEGER NOT NULL DEFAULT 1,
    document_number VARCHAR(80) NOT NULL,
    verification_token VARCHAR(120) NOT NULL,
    academic_year VARCHAR(50) NOT NULL DEFAULT '2026-27',
    class_name VARCHAR(120) NOT NULL DEFAULT '',
    section_name VARCHAR(60) NOT NULL DEFAULT '',
    document_title VARCHAR(255) NOT NULL DEFAULT 'Report Card',
    file_url TEXT,
    storage_key TEXT,
    rendered_snapshot JSONB NOT NULL DEFAULT '{}'::jsonb,
    generation_ms INTEGER NOT NULL DEFAULT 0,
    status VARCHAR(30) NOT NULL DEFAULT 'GENERATED' CHECK (status IN ('GENERATED','FAILED','SUPERSEDED')),
    error_message TEXT DEFAULT '',
    is_published BOOLEAN NOT NULL DEFAULT FALSE,
    generated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    generated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ra_gen_docs_lookup ON public.ra_generated_documents(school_id, student_id, result_id, generated_at DESC);

CREATE TABLE IF NOT EXISTS public.ra_document_jobs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    template_id UUID REFERENCES public.ra_report_templates(id) ON DELETE SET NULL,
    academic_year VARCHAR(50) NOT NULL DEFAULT '2026-27',
    class_name VARCHAR(120),
    section_name VARCHAR(60),
    exam_id UUID REFERENCES public.exams(id) ON DELETE SET NULL,
    job_scope VARCHAR(40) NOT NULL DEFAULT 'CLASS',
    total_items INTEGER NOT NULL DEFAULT 0,
    completed_items INTEGER NOT NULL DEFAULT 0,
    failed_items INTEGER NOT NULL DEFAULT 0,
    status VARCHAR(30) NOT NULL DEFAULT 'QUEUED' CHECK (status IN ('QUEUED','PROCESSING','COMPLETED','PARTIAL_FAILED','FAILED','CANCELLED')),
    output_url TEXT,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.ra_document_job_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    job_id UUID NOT NULL REFERENCES public.ra_document_jobs(id) ON DELETE CASCADE,
    school_id UUID NOT NULL REFERENCES public.schools(id) ON DELETE CASCADE,
    result_id UUID REFERENCES public.ra_student_results(id) ON DELETE SET NULL,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    document_id UUID REFERENCES public.ra_generated_documents(id) ON DELETE SET NULL,
    status VARCHAR(30) NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','SUCCESS','FAILED')),
    error_message TEXT DEFAULT '',
    attempt_count INTEGER NOT NULL DEFAULT 0,
    duration_ms INTEGER NOT NULL DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ----------------------------------------------------------------------------
-- 6. UPGRADE PERMISSION CHECKER FOR 'templates' MODULE
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_ra_has_permission(p_school_id uuid, p_role text, p_module text, p_action text)
RETURNS boolean
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_role TEXT := lower(btrim(COALESCE(p_role,'')));
    v_mod TEXT := lower(btrim(COALESCE(p_module,'evaluation')));
    v_act TEXT := lower(btrim(COALESCE(p_action,'view')));
    v_matrix JSONB;
    v_allowed BOOLEAN;
BEGIN
    IF v_role IN ('super_admin','superadmin','director','admin','principal','school_admin') THEN
        RETURN TRUE;
    END IF;

    SELECT permissions_matrix INTO v_matrix
    FROM public.ra_role_scopes
    WHERE school_id = p_school_id AND lower(role_name) = v_role AND status = 'Active'
    LIMIT 1;

    IF v_mod = 'templates' THEN
        IF v_matrix IS NOT NULL AND v_matrix ? 'templates' THEN
            RETURN COALESCE((v_matrix -> 'templates' ->> v_act)::BOOLEAN, FALSE);
        END IF;
        IF v_role IN ('template_designer','exam_coordinator','academic_head','hod','coordinator') THEN
            RETURN CASE WHEN v_act = 'publish' AND v_role = 'template_designer' THEN FALSE ELSE TRUE END;
        ELSIF v_role IN ('teacher','teacher_admin') AND v_act IN ('view','export') THEN
            RETURN TRUE;
        ELSE
            RETURN FALSE;
        END IF;
    END IF;

    IF v_matrix IS NULL THEN
        IF v_role IN ('teacher','teacher_admin') AND v_mod IN ('evaluation','results','revaluation','remedial') AND v_act IN ('view','create','edit','export') THEN
            RETURN TRUE;
        ELSIF v_role IN ('student','parent') AND v_mod IN ('results','revaluation') AND v_act IN ('view','create') THEN
            RETURN TRUE;
        END IF;
        RETURN FALSE;
    END IF;

    v_allowed := COALESCE((v_matrix -> v_mod ->> v_act)::BOOLEAN, FALSE);
    RETURN v_allowed;
END;
$$;

-- ----------------------------------------------------------------------------
-- 7. SEED 8 SYSTEM THEMES + BUILD CANONICAL VISUAL DOCUMENT SCHEMAS
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_ra_studio_seed_themes(p_school_id uuid)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO public.ra_template_themes (school_id, theme_code, theme_name, description, is_system, is_default, theme_config)
    VALUES
    (p_school_id, 'OCEAN_BLUE', 'Ocean Blue', 'Crisp CBSE & Institutional navy wave banner with high-legibility blue headers', TRUE, TRUE,
     '{"primary_color":"#1D4ED8","secondary_color":"#0EA5E9","accent_color":"#2563EB","background_color":"#FFFFFF","surface_color":"#F0F7FF","text_color":"#0F172A","heading_color":"#1E3A8A","table_header_color":"#0D47A1","table_row_color":"#FFFFFF","table_alt_row_color":"#F8FAFC","border_color":"#BFDBFE","highlight_color":"#DBEAFE","heading_font":"Poppins","body_font":"Inter","font_size_base":11,"margin_top":24,"margin_right":24,"margin_bottom":24,"margin_left":24,"header_design":"Wave Curve","footer_design":"Dual Crest Wave","logo_placement":"left","watermark_enabled":false,"signature_style":"Line + Circular Seal","border_pattern":"wave_banner","chart_colors":["#2563EB","#10B981","#F59E0B","#0EA5E9"]}'::jsonb),
    (p_school_id, 'EMERALD_GREEN', 'Emerald Green', 'Holistic primary & Montessori green rubric palette', TRUE, FALSE,
     '{"primary_color":"#065F46","secondary_color":"#10B981","accent_color":"#059669","background_color":"#FFFFFF","surface_color":"#ECFDF5","text_color":"#0F172A","heading_color":"#064E3B","table_header_color":"#047857","table_row_color":"#FFFFFF","table_alt_row_color":"#F0FDF4","border_color":"#A7F3D0","highlight_color":"#D1FAE5","heading_font":"Poppins","body_font":"Inter","font_size_base":11,"margin_top":24,"margin_right":24,"margin_bottom":24,"margin_left":24,"header_design":"Solid Banner","footer_design":"Clean Line","logo_placement":"left","watermark_enabled":false,"signature_style":"Standard Line + Seal","border_pattern":"solid_accent","chart_colors":["#059669","#10B981","#F59E0B","#0EA5E9"]}'::jsonb),
    (p_school_id, 'ROYAL_PURPLE', 'Royal Purple', 'Analytical secondary & high-school academic comparison palette', TRUE, FALSE,
     '{"primary_color":"#5B21B6","secondary_color":"#8B5CF6","accent_color":"#7C3AED","background_color":"#FFFFFF","surface_color":"#F5F3FF","text_color":"#0F172A","heading_color":"#4C1D95","table_header_color":"#6D28D9","table_row_color":"#FFFFFF","table_alt_row_color":"#FAF5FF","border_color":"#DDD6FE","highlight_color":"#EDE9FE","heading_font":"Poppins","body_font":"Inter","font_size_base":11,"margin_top":24,"margin_right":24,"margin_bottom":24,"margin_left":24,"header_design":"Wave Curve","footer_design":"Accent Strip","logo_placement":"left","watermark_enabled":false,"signature_style":"Standard Line + Seal","border_pattern":"compact_grid","chart_colors":["#7C3AED","#2563EB","#10B981","#F59E0B"]}'::jsonb),
    (p_school_id, 'SUNSET', 'Sunset', 'Warm amber-crimson heritage palette for awards and merit reports', TRUE, FALSE,
     '{"primary_color":"#B45309","secondary_color":"#F59E0B","accent_color":"#DC2626","background_color":"#FFFBEB","surface_color":"#FEF3C7","text_color":"#1E293B","heading_color":"#991B1B","table_header_color":"#B91C1C","table_row_color":"#FFFFFF","table_alt_row_color":"#FFF7ED","border_color":"#FCD34D","highlight_color":"#FEF3C7","heading_font":"Poppins","body_font":"Inter","font_size_base":11,"margin_top":28,"margin_right":28,"margin_bottom":28,"margin_left":28,"header_design":"Double Frame Crest","footer_design":"Double Border","logo_placement":"center","watermark_enabled":true,"signature_style":"Gold Seal + Dual Sign","border_pattern":"double_frame","chart_colors":["#DC2626","#F59E0B","#D97706","#2563EB"]}'::jsonb),
    (p_school_id, 'MINIMAL_WHITE', 'Minimal White', 'High-contrast ink-saving monochrome institutional print theme', TRUE, FALSE,
     '{"primary_color":"#1E293B","secondary_color":"#475569","accent_color":"#0F172A","background_color":"#FFFFFF","surface_color":"#F8FAFC","text_color":"#0F172A","heading_color":"#0F172A","table_header_color":"#1E293B","table_row_color":"#FFFFFF","table_alt_row_color":"#F8FAFC","border_color":"#CBD5E1","highlight_color":"#E2E8F0","heading_font":"Inter","body_font":"Inter","font_size_base":11,"margin_top":24,"margin_right":24,"margin_bottom":24,"margin_left":24,"header_design":"Minimal Header","footer_design":"Minimal Footer","logo_placement":"left","watermark_enabled":false,"signature_style":"Minimal Line","border_pattern":"classic_grid","chart_colors":["#334155","#64748B","#94A3B8"]}'::jsonb),
    (p_school_id, 'PROFESSIONAL_GREY', 'Professional Grey', 'Slate corporate ledger aesthetic for consolidated registers', TRUE, FALSE,
     '{"primary_color":"#334155","secondary_color":"#64748B","accent_color":"#475569","background_color":"#FFFFFF","surface_color":"#F1F5F9","text_color":"#0F172A","heading_color":"#1E293B","table_header_color":"#334155","table_row_color":"#FFFFFF","table_alt_row_color":"#F8FAFC","border_color":"#CBD5E1","highlight_color":"#E2E8F0","heading_font":"Inter","body_font":"Inter","font_size_base":10.5,"margin_top":22,"margin_right":22,"margin_bottom":22,"margin_left":22,"header_design":"Slate Bar","footer_design":"Page Number Bar","logo_placement":"left","watermark_enabled":false,"signature_style":"Controller Line","border_pattern":"classic_grid","chart_colors":["#334155","#2563EB","#10B981"]}'::jsonb),
    (p_school_id, 'CLASSIC_ACADEMIC', 'Classic Academic', 'Timeless crimson-navy university & heritage school crest aesthetic', TRUE, FALSE,
     '{"primary_color":"#991B1B","secondary_color":"#B45309","accent_color":"#1E3A8A","background_color":"#FFFFFF","surface_color":"#FEF2F2","text_color":"#0F172A","heading_color":"#7F1D1D","table_header_color":"#991B1B","table_row_color":"#FFFFFF","table_alt_row_color":"#FFF1F2","border_color":"#FECACA","highlight_color":"#FEE2E2","heading_font":"Poppins","body_font":"Inter","font_size_base":11,"margin_top":26,"margin_right":26,"margin_bottom":26,"margin_left":26,"header_design":"Double Frame Crest","footer_design":"Framed Footer","logo_placement":"center","watermark_enabled":true,"signature_style":"Registrar Seal + Dual Sign","border_pattern":"double_frame","chart_colors":["#991B1B","#B45309","#1E3A8A"]}'::jsonb),
    (p_school_id, 'MODERN_CORPORATE', 'Modern Corporate', 'Indigo-midnight college & CBCS university semester transcript theme', TRUE, FALSE,
     '{"primary_color":"#0F172A","secondary_color":"#2563EB","accent_color":"#10B981","background_color":"#FFFFFF","surface_color":"#F8FAFC","text_color":"#0F172A","heading_color":"#0F172A","table_header_color":"#0F172A","table_row_color":"#FFFFFF","table_alt_row_color":"#F1F5F9","border_color":"#94A3B8","highlight_color":"#E0F2FE","heading_font":"Poppins","body_font":"Inter","font_size_base":10.5,"margin_top":24,"margin_right":24,"margin_bottom":24,"margin_left":24,"header_design":"University Seal Bar","footer_design":"Verification Bar","logo_placement":"left","watermark_enabled":false,"signature_style":"Exam Controller & Registrar","border_pattern":"transcript_ledger","chart_colors":["#0F172A","#2563EB","#10B981"]}'::jsonb)
    ON CONFLICT (school_id, theme_code) WHERE theme_code IS NOT NULL AND is_archived = FALSE DO NOTHING;
END;
$$;

-- Canonical Document Schema generator for templates lacking custom JSON layout
CREATE OR REPLACE FUNCTION public.fn_ra_build_default_document_schema(
    p_style_key text DEFAULT 'CBSE_CLASSIC_GRAPH',
    p_primary_color text DEFAULT '#1D4ED8',
    p_accent_color text DEFAULT '#0EA5E9',
    p_layout text DEFAULT 'Portrait',
    p_paper_size text DEFAULT 'A4',
    p_content_options jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_is_land BOOLEAN := (upper(COALESCE(p_layout,'Portrait')) = 'LANDSCAPE');
    v_is_univ BOOLEAN := (upper(COALESCE(p_style_key,'')) = 'UNIVERSITY_CBCS_TRANSCRIPT');
    v_w NUMERIC := CASE WHEN upper(COALESCE(p_paper_size,'A4')) = 'A3' THEN (CASE WHEN v_is_land THEN 1587 ELSE 1123 END)
                        ELSE (CASE WHEN v_is_land THEN 1123 ELSE 794 END) END;
    v_h NUMERIC := CASE WHEN upper(COALESCE(p_paper_size,'A4')) = 'A3' THEN (CASE WHEN v_is_land THEN 1123 ELSE 1587 END)
                        ELSE (CASE WHEN v_is_land THEN 794 ELSE 1123 END) END;
    v_cw NUMERIC := v_w - 48;
    v_banner_h NUMERIC := 124;
    v_photo_y NUMERIC := 156;
    v_stu_x NUMERIC := CASE WHEN COALESCE((p_content_options ->> 'include_photo')::BOOLEAN, NOT v_is_univ) THEN 156 ELSE 24 END;
    v_stu_w NUMERIC := CASE WHEN COALESCE((p_content_options ->> 'include_photo')::BOOLEAN, NOT v_is_univ) THEN v_cw - 132 ELSE v_cw END;
    v_tbl_y NUMERIC := 284;
    v_tbl_h NUMERIC := CASE WHEN v_is_land THEN 240 ELSE 310 END;
    v_kpi_y NUMERIC := v_tbl_y + v_tbl_h + 16;
    v_kpi_w NUMERIC := (v_cw - 36) / 4.0;
    v_rem_y NUMERIC := v_kpi_y + 92;
    v_sig_y NUMERIC := v_h - 140;
    v_p1_components JSONB;
    v_pages JSONB;
BEGIN
    v_p1_components := jsonb_build_array(
        jsonb_build_object(
            'id', 'cmp_header_banner', 'type', 'institution_banner', 'category', 'Institution & Branding',
            'title', 'Institution Header Banner', 'x', 24, 'y', 20, 'w', v_cw, 'h', v_banner_h, 'z_index', 1,
            'locked', FALSE, 'visible', TRUE,
            'style', jsonb_build_object('background_color', p_primary_color, 'accent_color', p_accent_color, 'text_color', '#FFFFFF', 'font_family', 'Poppins', 'font_size', 18, 'font_weight', 'bold', 'border_radius', 8, 'wave_banner', TRUE, 'align', 'center', 'padding', 10),
            'props', jsonb_build_object('report_heading', CASE WHEN v_is_univ THEN 'SEMESTER GRADE TRANSCRIPT (CBCS)' ELSE 'REPORT CARD' END, 'show_logo', TRUE, 'show_affiliation', TRUE, 'show_qr', COALESCE((p_content_options ->> 'include_qr')::BOOLEAN, TRUE)),
            'data_binding', jsonb_build_object('field', 'institution.name', 'fallback', 'EduSHAMIIT Institution', 'formatter', 'uppercase'),
            'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
            'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
        ),
        jsonb_build_object(
            'id', 'cmp_student_photo', 'type', 'student_photo', 'category', 'Student Information',
            'title', 'Student Photograph', 'x', 24, 'y', v_photo_y, 'w', 114, 'h', 116, 'z_index', 2,
            'locked', FALSE, 'visible', COALESCE((p_content_options ->> 'include_photo')::BOOLEAN, NOT v_is_univ),
            'style', jsonb_build_object('background_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_width', 1.5, 'border_radius', 8, 'image_fit', 'cover'),
            'props', jsonb_build_object('shape', 'rounded'),
            'data_binding', jsonb_build_object('field', 'student.photo', 'fallback', ''),
            'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
            'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
        ),
        jsonb_build_object(
            'id', 'cmp_student_info', 'type', 'student_info', 'category', 'Student Information',
            'title', 'Student Profile Card', 'x', v_stu_x, 'y', v_photo_y, 'w', v_stu_w, 'h', 116, 'z_index', 3,
            'locked', FALSE, 'visible', TRUE,
            'style', jsonb_build_object('background_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8, 'text_color', '#0F172A', 'font_family', 'Inter', 'font_size', 11, 'padding', 10),
            'props', jsonb_build_object('columns', 2, 'fields', jsonb_build_array('student.name','student.roll_number','student.admission_number','student.gender','student.class_section','examination.programme','student.dob','attendance.summary')),
            'data_binding', jsonb_build_object('field', 'student.name', 'fallback', 'Student Name'),
            'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
            'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
        ),
        jsonb_build_object(
            'id', 'cmp_subject_table', 'type', 'subject_table', 'category', 'Marks & Academic Results',
            'title', 'Subject Table', 'x', 24, 'y', v_tbl_y, 'w', v_cw, 'h', v_tbl_h, 'z_index', 4,
            'locked', FALSE, 'visible', TRUE,
            'style', jsonb_build_object('header_color', p_primary_color, 'row_color', '#FFFFFF', 'alt_row_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_style', 'all', 'row_height', 'medium', 'font_family', 'Inter', 'font_size', 11, 'cell_padding', 6),
            'props', jsonb_build_object(
                'section_title', CASE WHEN v_is_univ THEN 'Course Credits & Component Statement' ELSE 'Subject-wise Marks' END,
                'table_style', 'Modern (Striped)',
                'show_total_row', TRUE,
                'auto_calculate_total', TRUE,
                'show_percentage', TRUE,
                'show_grade', COALESCE((p_content_options ->> 'include_grades')::BOOLEAN, TRUE),
                'show_grade_point', TRUE,
                'show_grace_if_given', TRUE,
                'show_credits', v_is_univ OR COALESCE((p_content_options ->> 'show_credits_sgpa')::BOOLEAN, FALSE),
                'repeat_header', TRUE,
                'columns', jsonb_build_array(
                    jsonb_build_object('key', 'sno', 'label', 'S.No.', 'visible', TRUE, 'width', 44),
                    jsonb_build_object('key', 'subject', 'label', CASE WHEN v_is_univ THEN 'Course / Subject' ELSE 'Subject' END, 'visible', TRUE, 'width', 180),
                    jsonb_build_object('key', 'credits', 'label', 'Credits', 'visible', v_is_univ, 'width', 64),
                    jsonb_build_object('key', 'max_marks', 'label', 'Max Marks', 'visible', TRUE, 'width', 84),
                    jsonb_build_object('key', 'obtained_marks', 'label', 'Obtained Marks', 'visible', TRUE, 'width', 96),
                    jsonb_build_object('key', 'grace', 'label', 'Grace', 'visible', TRUE, 'width', 64),
                    jsonb_build_object('key', 'grade', 'label', 'Grade', 'visible', TRUE, 'width', 64),
                    jsonb_build_object('key', 'grade_point', 'label', 'Grade Point', 'visible', TRUE, 'width', 80),
                    jsonb_build_object('key', 'remarks', 'label', 'Remarks', 'visible', FALSE, 'width', 110)
                )
            ),
            'data_binding', jsonb_build_object('field', 'results.subjects', 'sort_by', 'subject_name', 'sort_order', 'asc'),
            'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
            'advanced', jsonb_build_object('keep_together', FALSE, 'repeat_header_on_page', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
        ),
        jsonb_build_object(
            'id', 'cmp_kpi_pct', 'type', 'summary_percentage', 'category', 'Summary Components',
            'title', 'Percentage Card', 'x', 24, 'y', v_kpi_y, 'w', v_kpi_w, 'h', 74, 'z_index', 5,
            'locked', FALSE, 'visible', TRUE,
            'style', jsonb_build_object('background_color', '#F5F3FF', 'border_color', '#DDD6FE', 'border_width', 1, 'border_radius', 8, 'accent_color', '#7C3AED', 'text_color', '#0F172A', 'font_size', 16),
            'props', jsonb_build_object('label', 'Percentage', 'icon', 'percent'),
            'data_binding', jsonb_build_object('field', 'results.percentage', 'decimals', 2, 'unit', '%', 'fallback', '0.00%'),
            'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
            'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
        ),
        jsonb_build_object(
            'id', 'cmp_kpi_gpa', 'type', 'summary_gpa', 'category', 'Summary Components',
            'title', 'GPA / CGPA Card', 'x', 24 + v_kpi_w + 12, 'y', v_kpi_y, 'w', v_kpi_w, 'h', 74, 'z_index', 6,
            'locked', FALSE, 'visible', TRUE,
            'style', jsonb_build_object('background_color', '#FEFCE8', 'border_color', '#FDE68A', 'border_width', 1, 'border_radius', 8, 'accent_color', '#D97706', 'text_color', '#0F172A', 'font_size', 16),
            'props', jsonb_build_object('label', CASE WHEN v_is_univ THEN 'SGPA / CGPA' ELSE 'GPA' END, 'icon', 'gpa'),
            'data_binding', jsonb_build_object('field', 'results.cgpa', 'decimals', 2, 'fallback', '0.00'),
            'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
            'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
        ),
        jsonb_build_object(
            'id', 'cmp_kpi_status', 'type', 'summary_result_status', 'category', 'Summary Components',
            'title', 'Result Status Card', 'x', 24 + (v_kpi_w + 12) * 2, 'y', v_kpi_y, 'w', v_kpi_w, 'h', 74, 'z_index', 7,
            'locked', FALSE, 'visible', TRUE,
            'style', jsonb_build_object('background_color', '#ECFDF5', 'border_color', '#A7F3D0', 'border_width', 1, 'border_radius', 8, 'accent_color', '#059669', 'text_color', '#065F46', 'font_size', 16),
            'props', jsonb_build_object('label', 'Result', 'icon', 'result'),
            'data_binding', jsonb_build_object('field', 'results.status', 'fallback', 'PASS'),
            'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
            'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
        ),
        jsonb_build_object(
            'id', 'cmp_kpi_rank', 'type', 'summary_rank', 'category', 'Summary Components',
            'title', 'Class Rank Card', 'x', 24 + (v_kpi_w + 12) * 3, 'y', v_kpi_y, 'w', v_kpi_w, 'h', 74, 'z_index', 8,
            'locked', FALSE, 'visible', COALESCE((p_content_options ->> 'class_rank')::BOOLEAN, NOT v_is_univ),
            'style', jsonb_build_object('background_color', '#FFF7ED', 'border_color', '#FED7AA', 'border_width', 1, 'border_radius', 8, 'accent_color', '#EA580C', 'text_color', '#0F172A', 'font_size', 16),
            'props', jsonb_build_object('label', 'Rank', 'icon', 'rank'),
            'data_binding', jsonb_build_object('field', 'results.rank_display', 'fallback', '-'),
            'conditions', jsonb_build_object('logic', 'AND', 'rules', jsonb_build_array(jsonb_build_object('field', 'results.rank', 'operator', 'is_not_empty', 'value', ''))),
            'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
        ),
        jsonb_build_object(
            'id', 'cmp_teacher_remarks', 'type', 'teacher_remarks', 'category', 'Remarks & Recommendations',
            'title', 'Class Teacher Remarks', 'x', 24, 'y', v_rem_y, 'w', (v_cw - 14) / 2.0, 'h', 78, 'z_index', 9,
            'locked', FALSE, 'visible', COALESCE((p_content_options ->> 'include_remarks')::BOOLEAN, TRUE),
            'style', jsonb_build_object('background_color', '#EFF6FF', 'border_color', '#BFDBFE', 'border_width', 1, 'border_radius', 8, 'text_color', '#1E293B', 'font_size', 10.5, 'padding', 10),
            'props', jsonb_build_object('heading', 'Teacher''s Remarks'),
            'data_binding', jsonb_build_object('field', 'results.teacher_remarks', 'fallback', 'Shows consistent academic dedication and positive participation.'),
            'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
            'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
        ),
        jsonb_build_object(
            'id', 'cmp_principal_remarks', 'type', 'principal_remarks', 'category', 'Remarks & Recommendations',
            'title', 'Principal Remarks', 'x', 24 + ((v_cw - 14) / 2.0) + 14, 'y', v_rem_y, 'w', (v_cw - 14) / 2.0, 'h', 78, 'z_index', 10,
            'locked', FALSE, 'visible', COALESCE((p_content_options ->> 'include_remarks')::BOOLEAN, TRUE),
            'style', jsonb_build_object('background_color', '#F5F3FF', 'border_color', '#DDD6FE', 'border_width', 1, 'border_radius', 8, 'text_color', '#1E293B', 'font_size', 10.5, 'padding', 10),
            'props', jsonb_build_object('heading', CASE WHEN v_is_univ THEN 'Dean / Controller Remarks' ELSE 'Principal''s Remarks' END),
            'data_binding', jsonb_build_object('field', 'results.principal_remarks', 'fallback', 'Commendable performance. Keep up the excellence!'),
            'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
            'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
        ),
        jsonb_build_object(
            'id', 'cmp_signatures', 'type', 'signature_block', 'category', 'Signature & Authentication',
            'title', 'Signatures & Official Seal', 'x', 24, 'y', v_sig_y, 'w', v_cw, 'h', 108, 'z_index', 11,
            'locked', FALSE, 'visible', COALESCE((p_content_options ->> 'include_signature')::BOOLEAN, TRUE),
            'style', jsonb_build_object('text_color', '#0F172A', 'border_color', '#64748B', 'accent_color', p_primary_color, 'font_size', 10.5),
            'props', jsonb_build_object('left_label', CASE WHEN v_is_univ THEN 'HOD / Advisor' ELSE 'Class Teacher' END, 'center_seal', TRUE, 'right_label', CASE WHEN v_is_univ THEN 'Controller of Examinations' ELSE 'Principal' END),
            'data_binding', jsonb_build_object('field', 'institution.name', 'fallback', 'Institution Seal'),
            'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
            'advanced', jsonb_build_object('keep_together', TRUE, 'prevent_split', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
        )
    );

    v_pages := jsonb_build_array(
        jsonb_build_object(
            'id', 'page_1',
            'name', 'Page 1 - Main Report Card',
            'background', '#FFFFFF',
            'watermark_text', '',
            'watermark_opacity', 0.08,
            'show_header', TRUE,
            'show_footer', TRUE,
            'components', v_p1_components
        )
    );

    -- If performance graph or co-scholastic enabled on Portrait, add intelligent Page 2
    IF COALESCE((p_content_options ->> 'performance_graph')::BOOLEAN, FALSE) AND NOT v_is_land THEN
        v_pages := v_pages || jsonb_build_array(
            jsonb_build_object(
                'id', 'page_2',
                'name', 'Page 2 - Analytics & Co-Scholastic',
                'background', '#FFFFFF',
                'watermark_text', '',
                'watermark_opacity', 0.08,
                'show_header', TRUE,
                'show_footer', TRUE,
                'components', jsonb_build_array(
                    jsonb_build_object(
                        'id', 'cmp_p2_chart', 'type', 'chart_subject_bar', 'category', 'Charts & Visualizations',
                        'title', 'Subject Performance Chart', 'x', 24, 'y', 36, 'w', v_cw, 'h', 280, 'z_index', 1,
                        'locked', FALSE, 'visible', TRUE,
                        'style', jsonb_build_object('primary_color', p_primary_color, 'accent_color', p_accent_color, 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8, 'background_color', '#FFFFFF'),
                        'props', jsonb_build_object('chart_title', 'Class Highest vs Average vs Student Obtained (%)'),
                        'data_binding', jsonb_build_object('field', 'results.subjects'),
                        'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
                        'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
                    ),
                    jsonb_build_object(
                        'id', 'cmp_p2_coscholastic', 'type', 'co_scholastic_table', 'category', 'Marks & Academic Results',
                        'title', 'Co-Scholastic & Discipline Matrix', 'x', 24, 'y', 340, 'w', v_cw, 'h', 210, 'z_index', 2,
                        'locked', FALSE, 'visible', COALESCE((p_content_options ->> 'co_scholastic')::BOOLEAN, TRUE),
                        'style', jsonb_build_object('header_color', p_primary_color, 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8, 'background_color', '#FFFFFF'),
                        'props', jsonb_build_object('heading', 'Co-Scholastic & Behavioural Traits'),
                        'data_binding', jsonb_build_object('field', 'results.co_scholastic'),
                        'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
                        'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
                    )
                )
            )
        );
    END IF;

    RETURN jsonb_build_object(
        'schema_version', 1,
        'paper_size', COALESCE(NULLIF(upper(p_paper_size),''), 'A4'),
        'orientation', COALESCE(NULLIF(p_layout,''), 'Portrait'),
        'width_px', v_w,
        'height_px', v_h,
        'margins', jsonb_build_object('top', 24, 'right', 24, 'bottom', 24, 'left', 24),
        'header', jsonb_build_object('enabled', TRUE, 'height', 42, 'text', '', 'show_on_first', FALSE, 'show_on_subsequent', TRUE),
        'footer', jsonb_build_object('enabled', TRUE, 'height', 30, 'text', 'Verified Academic Document', 'show_page_numbers', TRUE),
        'theme_key', 'OCEAN_BLUE',
        'pages', v_pages
    );
END;
$$;

-- Seed themes, default schemas on existing templates, and starter reusable blocks
DO $$
DECLARE
    v_sch RECORD;
    v_tpl RECORD;
    v_def_theme_id UUID;
BEGIN
    FOR v_sch IN SELECT id FROM public.schools LOOP
        PERFORM public.fn_ra_studio_seed_themes(v_sch.id);
        SELECT id INTO v_def_theme_id FROM public.ra_template_themes WHERE school_id = v_sch.id AND is_default = TRUE LIMIT 1;

        FOR v_tpl IN SELECT * FROM public.ra_report_templates WHERE school_id = v_sch.id LOOP
            IF v_tpl.document_schema IS NULL OR v_tpl.document_schema = '{}'::jsonb OR NOT (v_tpl.document_schema ? 'pages') THEN
                UPDATE public.ra_report_templates
                SET theme_id = COALESCE(theme_id, v_def_theme_id),
                    document_category = CASE WHEN upper(COALESCE(v_tpl.template_code,'')) = 'UNIVERSITY_CBCS_TRANSCRIPT' THEN 'SEMESTER_RESULT'
                                             WHEN upper(COALESCE(v_tpl.report_type,'')) = 'TRANSCRIPT' THEN 'CUMULATIVE_TRANSCRIPT'
                                             ELSE 'ANNUAL_REPORT_CARD' END,
                    approval_status = CASE WHEN v_tpl.status = 'Active' THEN 'PUBLISHED' ELSE 'DRAFT' END,
                    published_at = CASE WHEN v_tpl.status = 'Active' THEN COALESCE(published_at, now()) ELSE published_at END,
                    document_schema = public.fn_ra_build_default_document_schema(
                        COALESCE(v_tpl.branding_config ->> 'style_key', v_tpl.template_code, 'CBSE_CLASSIC_GRAPH'),
                        COALESCE(v_tpl.branding_config ->> 'primary_color', '#1D4ED8'),
                        COALESCE(v_tpl.branding_config ->> 'accent_color', '#0EA5E9'),
                        v_tpl.layout, v_tpl.paper_size, v_tpl.content_options
                    ),
                    pages_count = jsonb_array_length(COALESCE((public.fn_ra_build_default_document_schema(
                        COALESCE(v_tpl.branding_config ->> 'style_key', v_tpl.template_code, 'CBSE_CLASSIC_GRAPH'),
                        COALESCE(v_tpl.branding_config ->> 'primary_color', '#1D4ED8'),
                        COALESCE(v_tpl.branding_config ->> 'accent_color', '#0EA5E9'),
                        v_tpl.layout, v_tpl.paper_size, v_tpl.content_options
                    )) -> 'pages', '[{}]'::jsonb))
                WHERE id = v_tpl.id;
            END IF;
        END LOOP;

        -- Seed starter Reusable Blocks if none exist
        IF NOT EXISTS (SELECT 1 FROM public.ra_template_reusable_blocks WHERE school_id = v_sch.id) THEN
            INSERT INTO public.ra_template_reusable_blocks (school_id, block_name, category, description, component_count, is_system, block_schema)
            VALUES
            (v_sch.id, 'Standard Signature + Seal Block', 'Signature & Authentication', 'Class Teacher, School Emblem Seal, and Principal signature strip', 1, TRUE,
             jsonb_build_array(jsonb_build_object('id','blk_sig','type','signature_block','category','Signature & Authentication','title','Signatures & Seal','x',24,'y',24,'w',746,'h',108,'visible',TRUE,'props',jsonb_build_object('left_label','Class Teacher','center_seal',TRUE,'right_label','Principal'),'style',jsonb_build_object('border_color','#64748B','accent_color','#1D4ED8')))),
            (v_sch.id, 'Student Details + Photo Header', 'Student Information', 'Left portrait student photo alongside 2-column student academic profile', 2, TRUE,
             jsonb_build_array(
                jsonb_build_object('id','blk_photo','type','student_photo','category','Student Information','title','Student Photo','x',24,'y',24,'w',114,'h',116,'visible',TRUE,'data_binding',jsonb_build_object('field','student.photo')),
                jsonb_build_object('id','blk_stu','type','student_info','category','Student Information','title','Student Info','x',156,'y',24,'w',614,'h',116,'visible',TRUE,'data_binding',jsonb_build_object('field','student.name'))
             )),
            (v_sch.id, 'KPI Result Highlights Strip', 'Summary Components', 'Percentage, GPA, Pass/Fail Result, and Class Rank cards row', 4, TRUE,
             jsonb_build_array(
                jsonb_build_object('id','blk_pct','type','summary_percentage','category','Summary Components','title','Percentage','x',24,'y',24,'w',178,'h',74,'visible',TRUE,'data_binding',jsonb_build_object('field','results.percentage')),
                jsonb_build_object('id','blk_gpa','type','summary_gpa','category','Summary Components','title','GPA','x',214,'y',24,'w',178,'h',74,'visible',TRUE,'data_binding',jsonb_build_object('field','results.cgpa')),
                jsonb_build_object('id','blk_res','type','summary_result_status','category','Summary Components','title','Result','x',404,'y',24,'w',178,'h',74,'visible',TRUE,'data_binding',jsonb_build_object('field','results.status')),
                jsonb_build_object('id','blk_rnk','type','summary_rank','category','Summary Components','title','Rank','x',594,'y',24,'w',178,'h',74,'visible',TRUE,'data_binding',jsonb_build_object('field','results.rank_display'))
             ));
        END IF;
    END LOOP;
END $$;

-- ----------------------------------------------------------------------------
-- 8. STUDIO TEMPLATE MANAGEMENT STORED PROCEDURES
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_ra_studio_list_templates(
    p_school_id uuid,
    p_search text DEFAULT NULL,
    p_category text DEFAULT NULL,
    p_status text DEFAULT NULL,
    p_tier text DEFAULT NULL,
    p_favorites_only boolean DEFAULT FALSE,
    p_include_archived boolean DEFAULT FALSE,
    p_sort_by text DEFAULT 'updated_at',
    p_sort_order text DEFAULT 'desc',
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 12
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_offset INTEGER := GREATEST(0, (COALESCE(p_page, 1) - 1) * GREATEST(1, COALESCE(p_page_size, 12)));
    v_limit INTEGER := GREATEST(1, LEAST(100, COALESCE(p_page_size, 12)));
    v_total INTEGER := 0;
    v_items JSONB := '[]'::jsonb;
    v_kpis JSONB;
BEGIN
    WITH base AS (
        SELECT t.*,
               COALESCE(p.full_name, 'System Admin') AS created_by_name,
               th.theme_name AS theme_name,
               (SELECT COUNT(*) FROM public.ra_template_assignments ta WHERE ta.template_id = t.id AND ta.is_active = TRUE)::INTEGER AS assignment_count,
               (SELECT COUNT(*) FROM public.ra_generated_documents gd WHERE gd.template_id = t.id)::INTEGER AS generated_docs_count
        FROM public.ra_report_templates t
        LEFT JOIN public.profiles p ON p.id = t.created_by
        LEFT JOIN public.ra_template_themes th ON th.id = t.theme_id
        WHERE t.school_id = p_school_id
          AND t.deleted_at IS NULL
          AND (p_include_archived = TRUE OR COALESCE(t.is_archived, FALSE) = FALSE)
          AND (p_favorites_only = FALSE OR COALESCE(t.is_favorite, FALSE) = TRUE)
          AND (p_category IS NULL OR BTRIM(p_category) IN ('','ALL') OR UPPER(COALESCE(t.document_category,'')) = UPPER(BTRIM(p_category)) OR LOWER(COALESCE(t.report_type,'')) = LOWER(BTRIM(p_category)))
          AND (p_status IS NULL OR BTRIM(p_status) IN ('','ALL')
               OR (UPPER(p_status) = 'ARCHIVED' AND t.is_archived = TRUE)
               OR UPPER(COALESCE(t.approval_status,'')) = UPPER(BTRIM(p_status))
               OR UPPER(COALESCE(t.status,'')) = UPPER(BTRIM(p_status)))
          AND (p_tier IS NULL OR BTRIM(p_tier) IN ('','ALL') OR UPPER(COALESCE(t.institution_tier,'')) = UPPER(BTRIM(p_tier)))
          AND (p_search IS NULL OR BTRIM(p_search) = ''
               OR t.template_name ILIKE '%' || BTRIM(p_search) || '%'
               OR COALESCE(t.report_type,'') ILIKE '%' || BTRIM(p_search) || '%'
               OR COALESCE(t.recommended_for,'') ILIKE '%' || BTRIM(p_search) || '%')
    )
    SELECT COUNT(*) INTO v_total FROM base;

    WITH base AS (
        SELECT t.*,
               COALESCE(p.full_name, 'System Admin') AS created_by_name,
               COALESCE(th.theme_name, 'Ocean Blue') AS theme_name,
               (SELECT COUNT(*) FROM public.ra_template_assignments ta WHERE ta.template_id = t.id AND ta.is_active = TRUE)::INTEGER AS assignment_count,
               (SELECT COUNT(*) FROM public.ra_generated_documents gd WHERE gd.template_id = t.id)::INTEGER AS generated_docs_count
        FROM public.ra_report_templates t
        LEFT JOIN public.profiles p ON p.id = t.created_by
        LEFT JOIN public.ra_template_themes th ON th.id = t.theme_id
        WHERE t.school_id = p_school_id
          AND t.deleted_at IS NULL
          AND (p_include_archived = TRUE OR COALESCE(t.is_archived, FALSE) = FALSE)
          AND (p_favorites_only = FALSE OR COALESCE(t.is_favorite, FALSE) = TRUE)
          AND (p_category IS NULL OR BTRIM(p_category) IN ('','ALL') OR UPPER(COALESCE(t.document_category,'')) = UPPER(BTRIM(p_category)) OR LOWER(COALESCE(t.report_type,'')) = LOWER(BTRIM(p_category)))
          AND (p_status IS NULL OR BTRIM(p_status) IN ('','ALL')
               OR (UPPER(p_status) = 'ARCHIVED' AND t.is_archived = TRUE)
               OR UPPER(COALESCE(t.approval_status,'')) = UPPER(BTRIM(p_status))
               OR UPPER(COALESCE(t.status,'')) = UPPER(BTRIM(p_status)))
          AND (p_tier IS NULL OR BTRIM(p_tier) IN ('','ALL') OR UPPER(COALESCE(t.institution_tier,'')) = UPPER(BTRIM(p_tier)))
          AND (p_search IS NULL OR BTRIM(p_search) = ''
               OR t.template_name ILIKE '%' || BTRIM(p_search) || '%'
               OR COALESCE(t.report_type,'') ILIKE '%' || BTRIM(p_search) || '%'
               OR COALESCE(t.recommended_for,'') ILIKE '%' || BTRIM(p_search) || '%')
    )
    SELECT COALESCE(jsonb_agg(row_to_json(q)::jsonb), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT * FROM base
        ORDER BY
            CASE WHEN p_sort_by = 'template_name' AND p_sort_order = 'asc' THEN template_name END ASC,
            CASE WHEN p_sort_by = 'template_name' AND p_sort_order = 'desc' THEN template_name END DESC,
            CASE WHEN p_sort_by = 'is_default' THEN (CASE WHEN is_default THEN 0 ELSE 1 END) END ASC,
            CASE WHEN p_sort_order = 'asc' AND p_sort_by = 'updated_at' THEN updated_at END ASC,
            is_default DESC, updated_at DESC
        LIMIT v_limit OFFSET v_offset
    ) q;

    SELECT jsonb_build_object(
        'total_templates', COUNT(*) FILTER (WHERE deleted_at IS NULL AND COALESCE(is_archived, FALSE) = FALSE),
        'published_templates', COUNT(*) FILTER (WHERE deleted_at IS NULL AND COALESCE(is_archived, FALSE) = FALSE AND approval_status = 'PUBLISHED'),
        'draft_templates', COUNT(*) FILTER (WHERE deleted_at IS NULL AND COALESCE(is_archived, FALSE) = FALSE AND approval_status IN ('DRAFT','CHANGES_REQUESTED')),
        'awaiting_approval', COUNT(*) FILTER (WHERE deleted_at IS NULL AND COALESCE(is_archived, FALSE) = FALSE AND approval_status IN ('SUBMITTED','UNDER_REVIEW')),
        'archived_templates', COUNT(*) FILTER (WHERE deleted_at IS NULL AND is_archived = TRUE),
        'favorites_count', COUNT(*) FILTER (WHERE deleted_at IS NULL AND is_favorite = TRUE)
    ) INTO v_kpis
    FROM public.ra_report_templates WHERE school_id = p_school_id;

    RETURN jsonb_build_object(
        'items', v_items,
        'total_count', v_total,
        'page', p_page,
        'page_size', v_limit,
        'total_pages', GREATEST(1, CEIL(v_total::NUMERIC / v_limit)::INTEGER),
        'kpis', v_kpis
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_studio_get_template(
    p_school_id uuid,
    p_template_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_tpl RECORD;
    v_versions JSONB;
    v_approvals JSONB;
    v_assignments JSONB;
    v_theme JSONB;
BEGIN
    SELECT t.*, COALESCE(p.full_name, 'System Admin') AS created_by_name
    INTO v_tpl
    FROM public.ra_report_templates t
    LEFT JOIN public.profiles p ON p.id = t.created_by
    WHERE t.id = p_template_id AND t.school_id = p_school_id AND t.deleted_at IS NULL;

    IF v_tpl.id IS NULL THEN
        RAISE EXCEPTION 'Report template not found.';
    END IF;

    SELECT row_to_json(th)::jsonb INTO v_theme
    FROM public.ra_template_themes th WHERE th.id = v_tpl.theme_id LIMIT 1;

    SELECT COALESCE(jsonb_agg(row_to_json(v)::jsonb ORDER BY v.version_no DESC), '[]'::jsonb)
    INTO v_versions
    FROM public.ra_report_template_versions v WHERE v.template_id = v_tpl.id;

    SELECT COALESCE(jsonb_agg(row_to_json(a)::jsonb ORDER BY a.created_at DESC), '[]'::jsonb)
    INTO v_approvals
    FROM public.ra_template_approvals a WHERE a.template_id = v_tpl.id;

    SELECT COALESCE(jsonb_agg(row_to_json(asg)::jsonb ORDER BY asg.priority_score DESC, asg.created_at DESC), '[]'::jsonb)
    INTO v_assignments
    FROM public.ra_template_assignments asg WHERE asg.template_id = v_tpl.id AND asg.is_active = TRUE;

    RETURN jsonb_build_object(
        'template', row_to_json(v_tpl)::jsonb,
        'theme', COALESCE(v_theme, '{}'::jsonb),
        'versions', v_versions,
        'approvals', v_approvals,
        'assignments', v_assignments
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_studio_save_template(
    p_school_id uuid,
    p_payload jsonb,
    p_actor_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := NULLIF(BTRIM(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_expected_lock INTEGER := NULLIF(BTRIM(COALESCE(p_payload ->> 'lock_version','')), '')::INTEGER;
    v_create_version BOOLEAN := COALESCE((p_payload ->> 'create_version')::BOOLEAN, TRUE);
    v_change_summary TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'change_summary'),''), 'Template saved from Studio');
    v_is_default BOOLEAN := (p_payload ->> 'is_default')::BOOLEAN;
    v_existing public.ra_report_templates%ROWTYPE;
    v_row public.ra_report_templates%ROWTYPE;
    v_schema JSONB := p_payload -> 'document_schema';
    v_pages_cnt INTEGER := 1;
    v_actor_name TEXT := 'Administrator';
    v_diff JSONB := '{}'::jsonb;
BEGIN
    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(full_name,'Administrator') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;
    END IF;

    IF v_is_default IS TRUE THEN
        UPDATE public.ra_report_templates
        SET is_default = FALSE, updated_at = now()
        WHERE school_id = p_school_id AND is_default = TRUE;
    END IF;

    IF v_schema IS NULL OR v_schema = '{}'::jsonb OR NOT (v_schema ? 'pages') THEN
        IF v_id IS NULL THEN
            v_schema := public.fn_ra_build_default_document_schema(
                COALESCE(p_payload -> 'branding_config' ->> 'style_key', p_payload ->> 'template_code', 'CBSE_CLASSIC_GRAPH'),
                COALESCE(p_payload -> 'branding_config' ->> 'primary_color', '#1D4ED8'),
                COALESCE(p_payload -> 'branding_config' ->> 'accent_color', '#0EA5E9'),
                COALESCE(NULLIF(p_payload ->> 'layout',''), 'Portrait'),
                COALESCE(NULLIF(p_payload ->> 'paper_size',''), 'A4'),
                COALESCE(p_payload -> 'content_options', '{}'::jsonb)
            );
        END IF;
    END IF;

    IF v_schema IS NOT NULL AND v_schema ? 'pages' THEN
        v_pages_cnt := GREATEST(1, jsonb_array_length(v_schema -> 'pages'));
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.ra_report_templates (
            school_id, template_code, template_name, report_type, document_category, academic_year,
            campus_id, department_name, programme_name, applicable_classes,
            format, layout, paper_size, page_width_mm, page_height_mm, pages_count,
            header_style, footer_style, recommended_for, institution_tier, description,
            theme_id, branding_config, content_options, rules_config, document_schema,
            custom_settings, status, approval_status, is_default, is_favorite, lock_version, created_by, updated_by
        ) VALUES (
            p_school_id,
            NULLIF(BTRIM(COALESCE(p_payload ->> 'template_code','')), ''),
            COALESCE(NULLIF(BTRIM(p_payload ->> 'template_name'),''), 'Untitled Report Template'),
            COALESCE(NULLIF(p_payload ->> 'report_type',''), 'Report Card'),
            COALESCE(NULLIF(p_payload ->> 'document_category',''), 'ANNUAL_REPORT_CARD'),
            COALESCE(NULLIF(p_payload ->> 'academic_year',''), '2026-27'),
            NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id','')), '')::UUID,
            COALESCE(NULLIF(p_payload ->> 'department_name',''), 'All Departments'),
            COALESCE(NULLIF(p_payload ->> 'programme_name',''), 'All Programmes'),
            COALESCE(p_payload -> 'applicable_classes', '["All Classes"]'::jsonb),
            COALESCE(NULLIF(p_payload ->> 'format',''), 'PDF'),
            COALESCE(NULLIF(p_payload ->> 'layout',''), 'Portrait'),
            COALESCE(NULLIF(p_payload ->> 'paper_size',''), 'A4'),
            COALESCE((p_payload ->> 'page_width_mm')::NUMERIC, 210.0),
            COALESCE((p_payload ->> 'page_height_mm')::NUMERIC, 297.0),
            v_pages_cnt,
            COALESCE(NULLIF(p_payload ->> 'header_style',''), 'Wave Curve Banner'),
            COALESCE(NULLIF(p_payload ->> 'footer_style',''), 'Signatures & Seal'),
            COALESCE(NULLIF(p_payload ->> 'recommended_for',''), 'All Classes • Custom Studio Design'),
            COALESCE(NULLIF(p_payload ->> 'institution_tier',''), 'SCHOOL_SECONDARY'),
            COALESCE(p_payload ->> 'description', ''),
            NULLIF(BTRIM(COALESCE(p_payload ->> 'theme_id','')), '')::UUID,
            COALESCE(p_payload -> 'branding_config', '{"primary_color":"#1D4ED8","accent_color":"#0EA5E9","border_style":"wave_banner"}'::jsonb),
            COALESCE(p_payload -> 'content_options', '{}'::jsonb),
            COALESCE(p_payload -> 'rules_config', '{}'::jsonb),
            v_schema,
            COALESCE(p_payload -> 'custom_settings', '{}'::jsonb),
            COALESCE(NULLIF(p_payload ->> 'status',''), 'Draft'),
            COALESCE(NULLIF(p_payload ->> 'approval_status',''), 'DRAFT'),
            COALESCE(v_is_default, FALSE),
            COALESCE((p_payload ->> 'is_favorite')::BOOLEAN, FALSE),
            1, p_actor_id, p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        SELECT * INTO v_existing FROM public.ra_report_templates
        WHERE id = v_id AND school_id = p_school_id AND deleted_at IS NULL FOR UPDATE;
        IF v_existing.id IS NULL THEN
            RAISE EXCEPTION 'Template not found for update.';
        END IF;

        IF v_expected_lock IS NOT NULL AND v_existing.lock_version <> v_expected_lock THEN
            RAISE EXCEPTION 'CONFLICT_LOCK_VERSION: Template was modified concurrently (server v%, client v%). Reload or resolve conflict.', v_existing.lock_version, v_expected_lock;
        END IF;

        IF v_schema IS NOT NULL AND v_schema ? 'pages' THEN
            v_diff := jsonb_build_object(
                'old_pages', v_existing.pages_count,
                'new_pages', v_pages_cnt,
                'theme_changed', COALESCE(p_payload ->> 'theme_id', '') <> COALESCE(v_existing.theme_id::TEXT, ''),
                'schema_updated', (v_schema::TEXT <> COALESCE(v_existing.document_schema::TEXT, ''))
            );
        END IF;

        UPDATE public.ra_report_templates
        SET template_name = COALESCE(NULLIF(BTRIM(p_payload ->> 'template_name'),''), template_name),
            report_type = COALESCE(NULLIF(p_payload ->> 'report_type',''), report_type),
            document_category = COALESCE(NULLIF(p_payload ->> 'document_category',''), document_category),
            academic_year = COALESCE(NULLIF(p_payload ->> 'academic_year',''), academic_year),
            campus_id = COALESCE(NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id','')), '')::UUID, campus_id),
            department_name = COALESCE(NULLIF(p_payload ->> 'department_name',''), department_name),
            programme_name = COALESCE(NULLIF(p_payload ->> 'programme_name',''), programme_name),
            applicable_classes = COALESCE(p_payload -> 'applicable_classes', applicable_classes),
            format = COALESCE(NULLIF(p_payload ->> 'format',''), format),
            layout = COALESCE(NULLIF(p_payload ->> 'layout',''), layout),
            paper_size = COALESCE(NULLIF(p_payload ->> 'paper_size',''), paper_size),
            page_width_mm = COALESCE((p_payload ->> 'page_width_mm')::NUMERIC, page_width_mm),
            page_height_mm = COALESCE((p_payload ->> 'page_height_mm')::NUMERIC, page_height_mm),
            pages_count = CASE WHEN v_schema IS NOT NULL AND v_schema ? 'pages' THEN v_pages_cnt ELSE pages_count END,
            header_style = COALESCE(NULLIF(p_payload ->> 'header_style',''), header_style),
            footer_style = COALESCE(NULLIF(p_payload ->> 'footer_style',''), footer_style),
            recommended_for = COALESCE(NULLIF(p_payload ->> 'recommended_for',''), recommended_for),
            institution_tier = COALESCE(NULLIF(p_payload ->> 'institution_tier',''), institution_tier),
            description = COALESCE(p_payload ->> 'description', description),
            theme_id = CASE WHEN p_payload ? 'theme_id' THEN NULLIF(BTRIM(COALESCE(p_payload ->> 'theme_id','')), '')::UUID ELSE theme_id END,
            branding_config = COALESCE(p_payload -> 'branding_config', branding_config),
            content_options = COALESCE(p_payload -> 'content_options', content_options),
            rules_config = COALESCE(p_payload -> 'rules_config', rules_config),
            document_schema = CASE WHEN v_schema IS NOT NULL AND v_schema ? 'pages' THEN v_schema ELSE document_schema END,
            custom_settings = COALESCE(p_payload -> 'custom_settings', custom_settings),
            status = COALESCE(NULLIF(p_payload ->> 'status',''), status),
            approval_status = COALESCE(NULLIF(p_payload ->> 'approval_status',''), approval_status),
            is_default = COALESCE(v_is_default, is_default),
            is_favorite = COALESCE((p_payload ->> 'is_favorite')::BOOLEAN, is_favorite),
            preflight_warnings = COALESCE(p_payload -> 'preflight_warnings', preflight_warnings),
            version_no = CASE WHEN v_create_version THEN version_no + 1 ELSE version_no END,
            version_label = CASE WHEN v_create_version THEN 'v' || (version_no + 1)::TEXT || '.0 (' || COALESCE(NULLIF(p_payload ->> 'approval_status',''), approval_status) || ')' ELSE version_label END,
            lock_version = lock_version + 1,
            updated_by = p_actor_id,
            updated_at = now()
        WHERE id = v_id AND school_id = p_school_id RETURNING * INTO v_row;
    END IF;

    IF v_id IS NULL OR v_create_version THEN
        INSERT INTO public.ra_report_template_versions (
            template_id, school_id, version_no, version_label, snapshot_json, change_summary, approval_status, diff_summary, created_by
        ) VALUES (
            v_row.id, p_school_id, v_row.version_no, v_row.version_label, row_to_json(v_row)::jsonb, v_change_summary, v_row.approval_status, v_diff, p_actor_id
        ) ON CONFLICT (template_id, version_no) DO UPDATE
        SET snapshot_json = EXCLUDED.snapshot_json,
            change_summary = EXCLUDED.change_summary,
            diff_summary = EXCLUDED.diff_summary;

        PERFORM public.fn_record_enterprise_audit_log(
            p_school_id, v_actor_name, 'Admin', 'CONFIG', 'Reports & Templates',
            CASE WHEN v_id IS NULL THEN 'Create Template' ELSE 'Save Template Version' END,
            'Template', v_row.template_name, v_row.report_type,
            v_change_summary, 'Success', 'Web', '127.0.0.1',
            jsonb_build_object('template_id', v_row.id, 'version_no', v_row.version_no)
        );
    END IF;

    RETURN row_to_json(v_row)::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_studio_duplicate_template(
    p_school_id uuid,
    p_source_template_id uuid,
    p_new_name text DEFAULT NULL,
    p_copy_theme boolean DEFAULT TRUE,
    p_copy_bindings boolean DEFAULT TRUE,
    p_copy_rules boolean DEFAULT TRUE,
    p_actor_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_src public.ra_report_templates%ROWTYPE;
    v_new_schema JSONB;
    v_new_row public.ra_report_templates%ROWTYPE;
BEGIN
    SELECT * INTO v_src FROM public.ra_report_templates
    WHERE id = p_source_template_id AND school_id = p_school_id AND deleted_at IS NULL;
    IF v_src.id IS NULL THEN
        RAISE EXCEPTION 'Source template not found.';
    END IF;

    v_new_schema := COALESCE(v_src.document_schema, '{}'::jsonb);
    IF NOT p_copy_bindings AND v_new_schema ? 'pages' THEN
        -- Strip data_binding from cloned components when user unchecks "Copy Data Bindings"
        SELECT jsonb_set(v_new_schema, '{pages}', (
            SELECT jsonb_agg(
                jsonb_set(pg, '{components}', COALESCE((
                    SELECT jsonb_agg(cmp - 'data_binding')
                    FROM jsonb_array_elements(pg -> 'components') cmp
                ), '[]'::jsonb))
            )
            FROM jsonb_array_elements(v_new_schema -> 'pages') pg
        )) INTO v_new_schema;
    END IF;

    INSERT INTO public.ra_report_templates (
        school_id, template_name, report_type, document_category, academic_year,
        campus_id, department_name, programme_name, applicable_classes,
        format, layout, paper_size, page_width_mm, page_height_mm, pages_count,
        header_style, footer_style, recommended_for, institution_tier, description,
        theme_id, branding_config, content_options, rules_config, document_schema,
        custom_settings, status, approval_status, is_default, lock_version, created_by, updated_by
    ) VALUES (
        p_school_id,
        COALESCE(NULLIF(BTRIM(p_new_name),''), v_src.template_name || ' (Copy)'),
        v_src.report_type, v_src.document_category, v_src.academic_year,
        v_src.campus_id, v_src.department_name, v_src.programme_name, v_src.applicable_classes,
        v_src.format, v_src.layout, v_src.paper_size, v_src.page_width_mm, v_src.page_height_mm, v_src.pages_count,
        v_src.header_style, v_src.footer_style, v_src.recommended_for, v_src.institution_tier, v_src.description,
        CASE WHEN p_copy_theme THEN v_src.theme_id ELSE NULL END,
        CASE WHEN p_copy_theme THEN v_src.branding_config ELSE '{"primary_color":"#1D4ED8","accent_color":"#0EA5E9"}'::jsonb END,
        v_src.content_options,
        CASE WHEN p_copy_rules THEN v_src.rules_config ELSE '{}'::jsonb END,
        v_new_schema,
        v_src.custom_settings, 'Draft', 'DRAFT', FALSE, 1, p_actor_id, p_actor_id
    ) RETURNING * INTO v_new_row;

    INSERT INTO public.ra_report_template_versions (
        template_id, school_id, version_no, version_label, snapshot_json, change_summary, approval_status, created_by
    ) VALUES (
        v_new_row.id, p_school_id, 1, 'v1.0 (Draft)', row_to_json(v_new_row)::jsonb,
        'Cloned from ' || v_src.template_name, 'DRAFT', p_actor_id
    );

    RETURN row_to_json(v_new_row)::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_studio_archive_or_delete_template(
    p_school_id uuid,
    p_template_id uuid,
    p_mode text DEFAULT 'ARCHIVE',
    p_actor_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_mode TEXT := UPPER(COALESCE(p_mode, 'ARCHIVE'));
    v_tpl public.ra_report_templates%ROWTYPE;
    v_used_docs INTEGER := 0;
BEGIN
    SELECT * INTO v_tpl FROM public.ra_report_templates
    WHERE id = p_template_id AND school_id = p_school_id AND deleted_at IS NULL;
    IF v_tpl.id IS NULL THEN
        RAISE EXCEPTION 'Template not found.';
    END IF;

    SELECT COUNT(*) INTO v_used_docs FROM public.ra_generated_documents
    WHERE template_id = p_template_id AND school_id = p_school_id AND is_published = TRUE;

    IF v_mode = 'DELETE' THEN
        IF v_tpl.is_default THEN
            RAISE EXCEPTION 'Cannot delete the active default institution template. Assign another default first.';
        END IF;
        IF v_used_docs > 0 THEN
            RAISE EXCEPTION 'DEPENDENCY_BLOCKED: Template is referenced by % published student document(s). Archive it instead to preserve historical results.', v_used_docs;
        END IF;
        UPDATE public.ra_template_assignments SET is_active = FALSE, updated_at = now() WHERE template_id = p_template_id;
        UPDATE public.ra_report_templates
        SET deleted_at = now(), is_archived = TRUE, status = 'Archived', approval_status = 'ARCHIVED', updated_by = p_actor_id, updated_at = now()
        WHERE id = p_template_id;
    ELSIF v_mode = 'RESTORE' THEN
        UPDATE public.ra_report_templates
        SET is_archived = FALSE, status = 'Draft', approval_status = 'DRAFT', updated_by = p_actor_id, updated_at = now()
        WHERE id = p_template_id;
    ELSE
        -- ARCHIVE
        UPDATE public.ra_report_templates
        SET is_archived = TRUE, is_default = FALSE, status = 'Archived', approval_status = 'ARCHIVED', updated_by = p_actor_id, updated_at = now()
        WHERE id = p_template_id;
        UPDATE public.ra_template_assignments SET is_active = FALSE, updated_at = now() WHERE template_id = p_template_id;
    END IF;

    RETURN jsonb_build_object('template_id', p_template_id, 'mode', v_mode, 'used_docs', v_used_docs);
END;
$$;

-- ----------------------------------------------------------------------------
-- 9. VERSIONING, APPROVAL WORKFLOW, THEMES, BLOCKS & ASSIGNMENTS PROCS
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_ra_studio_restore_version(
    p_school_id uuid,
    p_template_id uuid,
    p_version_no integer,
    p_actor_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_ver RECORD;
    v_snap JSONB;
    v_row public.ra_report_templates%ROWTYPE;
BEGIN
    SELECT * INTO v_ver FROM public.ra_report_template_versions
    WHERE template_id = p_template_id AND school_id = p_school_id AND version_no = p_version_no;
    IF v_ver.id IS NULL THEN
        RAISE EXCEPTION 'Requested version v% not found.', p_version_no;
    END IF;

    v_snap := v_ver.snapshot_json;
    UPDATE public.ra_report_templates
    SET document_schema = COALESCE(v_snap -> 'document_schema', document_schema),
        branding_config = COALESCE(v_snap -> 'branding_config', branding_config),
        content_options = COALESCE(v_snap -> 'content_options', content_options),
        rules_config = COALESCE(v_snap -> 'rules_config', rules_config),
        layout = COALESCE(NULLIF(v_snap ->> 'layout',''), layout),
        paper_size = COALESCE(NULLIF(v_snap ->> 'paper_size',''), paper_size),
        version_no = version_no + 1,
        version_label = 'v' || (version_no + 1)::TEXT || '.0 (Restored)',
        lock_version = lock_version + 1,
        updated_by = p_actor_id,
        updated_at = now()
    WHERE id = p_template_id AND school_id = p_school_id
    RETURNING * INTO v_row;

    INSERT INTO public.ra_report_template_versions (
        template_id, school_id, version_no, version_label, snapshot_json, change_summary, approval_status, created_by
    ) VALUES (
        v_row.id, p_school_id, v_row.version_no, v_row.version_label, row_to_json(v_row)::jsonb,
        'Restored from v' || p_version_no, v_row.approval_status, p_actor_id
    );

    RETURN row_to_json(v_row)::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_studio_approval_action(
    p_school_id uuid,
    p_template_id uuid,
    p_action text,
    p_comments text DEFAULT '',
    p_validation_report jsonb DEFAULT '{}'::jsonb,
    p_actor_id uuid DEFAULT NULL,
    p_actor_role text DEFAULT 'admin'
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_act TEXT := UPPER(BTRIM(COALESCE(p_action,'')));
    v_tpl public.ra_report_templates%ROWTYPE;
    v_to_status TEXT;
    v_sys_status TEXT;
    v_actor_name TEXT := 'Staff';
BEGIN
    SELECT * INTO v_tpl FROM public.ra_report_templates
    WHERE id = p_template_id AND school_id = p_school_id AND deleted_at IS NULL FOR UPDATE;
    IF v_tpl.id IS NULL THEN
        RAISE EXCEPTION 'Template not found.';
    END IF;

    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(full_name,'Staff') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;
    END IF;

    IF v_act IN ('REJECT', 'REQUEST_CHANGES') AND BTRIM(COALESCE(p_comments,'')) = '' THEN
        RAISE EXCEPTION 'Comments are mandatory when rejecting or requesting changes on a template.';
    END IF;

    v_to_status := CASE v_act
        WHEN 'SUBMIT' THEN 'SUBMITTED'
        WHEN 'START_REVIEW' THEN 'UNDER_REVIEW'
        WHEN 'REQUEST_CHANGES' THEN 'CHANGES_REQUESTED'
        WHEN 'APPROVE' THEN 'APPROVED'
        WHEN 'REJECT' THEN 'CHANGES_REQUESTED'
        WHEN 'PUBLISH' THEN 'PUBLISHED'
        WHEN 'UNPUBLISH' THEN 'APPROVED'
        WHEN 'ARCHIVE' THEN 'ARCHIVED'
        WHEN 'RESTORE' THEN 'DRAFT'
        ELSE v_tpl.approval_status
    END;

    v_sys_status := CASE v_to_status
        WHEN 'PUBLISHED' THEN 'Active'
        WHEN 'APPROVED' THEN 'Active'
        WHEN 'ARCHIVED' THEN 'Archived'
        ELSE 'Draft'
    END;

    IF v_act <> 'COMMENT' THEN
        UPDATE public.ra_report_templates
        SET approval_status = v_to_status,
            status = v_sys_status,
            is_archived = (v_to_status = 'ARCHIVED'),
            published_at = CASE WHEN v_to_status = 'PUBLISHED' THEN now() ELSE published_at END,
            published_by = CASE WHEN v_to_status = 'PUBLISHED' THEN p_actor_id ELSE published_by END,
            lock_version = lock_version + 1,
            updated_by = p_actor_id,
            updated_at = now()
        WHERE id = p_template_id RETURNING * INTO v_tpl;
    END IF;

    INSERT INTO public.ra_template_approvals (
        school_id, template_id, version_no, action, from_status, to_status, comments, validation_report, actor_id, actor_name, actor_role
    ) VALUES (
        p_school_id, p_template_id, v_tpl.version_no, v_act, v_tpl.approval_status, v_to_status,
        COALESCE(p_comments, ''), COALESCE(p_validation_report, '{}'::jsonb), p_actor_id, v_actor_name, COALESCE(p_actor_role,'admin')
    );

    PERFORM public.fn_record_enterprise_audit_log(
        p_school_id, v_actor_name, COALESCE(p_actor_role,'admin'), 'MODERATION', 'Reports & Templates Approval',
        v_act, 'Template', v_tpl.template_name, v_tpl.report_type,
        COALESCE(NULLIF(p_comments,''), format('Workflow transitioned to %s', v_to_status)),
        CASE WHEN v_act IN ('REJECT','REQUEST_CHANGES') THEN 'Warning' ELSE 'Success' END,
        'Web', '127.0.0.1', jsonb_build_object('template_id', p_template_id, 'to_status', v_to_status)
    );

    RETURN row_to_json(v_tpl)::jsonb;
END;
$$;

-- Theme Studio Procedures
CREATE OR REPLACE FUNCTION public.fn_ra_studio_list_themes(p_school_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', th.id,
        'theme_code', th.theme_code,
        'theme_name', th.theme_name,
        'description', th.description,
        'is_system', th.is_system,
        'is_default', th.is_default,
        'version_no', th.version_no,
        'theme_config', th.theme_config,
        'updated_at', th.updated_at,
        'usage_count', (SELECT COUNT(*) FROM public.ra_report_templates rt WHERE rt.theme_id = th.id AND rt.deleted_at IS NULL AND rt.is_archived = FALSE)
    ) ORDER BY th.is_default DESC, th.is_system DESC, th.theme_name), '[]'::jsonb)
    INTO v_items
    FROM public.ra_template_themes th
    WHERE th.school_id = p_school_id AND th.is_archived = FALSE;

    RETURN jsonb_build_object('items', v_items);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_studio_upsert_theme(
    p_school_id uuid,
    p_payload jsonb,
    p_actor_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := NULLIF(BTRIM(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_is_default BOOLEAN := (p_payload ->> 'is_default')::BOOLEAN;
    v_row public.ra_template_themes%ROWTYPE;
BEGIN
    IF v_is_default IS TRUE THEN
        UPDATE public.ra_template_themes SET is_default = FALSE WHERE school_id = p_school_id;
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.ra_template_themes (
            school_id, theme_code, theme_name, description, is_system, is_default, theme_config, created_by, updated_by
        ) VALUES (
            p_school_id,
            NULLIF(BTRIM(COALESCE(p_payload ->> 'theme_code','')), ''),
            COALESCE(NULLIF(BTRIM(p_payload ->> 'theme_name'),''), 'Custom Institution Theme'),
            COALESCE(p_payload ->> 'description', ''),
            FALSE,
            COALESCE(v_is_default, FALSE),
            COALESCE(p_payload -> 'theme_config', '{}'::jsonb),
            p_actor_id, p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_template_themes
        SET theme_name = COALESCE(NULLIF(BTRIM(p_payload ->> 'theme_name'),''), theme_name),
            description = COALESCE(p_payload ->> 'description', description),
            is_default = COALESCE(v_is_default, is_default),
            theme_config = COALESCE(p_payload -> 'theme_config', theme_config),
            version_no = version_no + 1,
            updated_by = p_actor_id,
            updated_at = now()
        WHERE id = v_id AND school_id = p_school_id RETURNING * INTO v_row;
    END IF;

    INSERT INTO public.ra_template_theme_versions (theme_id, school_id, version_no, snapshot_json, created_by)
    VALUES (v_row.id, p_school_id, v_row.version_no, row_to_json(v_row)::jsonb, p_actor_id)
    ON CONFLICT DO NOTHING;

    RETURN row_to_json(v_row)::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_studio_delete_theme(p_school_id uuid, p_theme_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_th public.ra_template_themes%ROWTYPE;
    v_usage INTEGER := 0;
BEGIN
    SELECT * INTO v_th FROM public.ra_template_themes WHERE id = p_theme_id AND school_id = p_school_id;
    IF v_th.id IS NULL THEN RAISE EXCEPTION 'Theme not found.'; END IF;
    IF v_th.is_system THEN RAISE EXCEPTION 'Built-in system themes cannot be deleted.'; END IF;
    SELECT COUNT(*) INTO v_usage FROM public.ra_report_templates WHERE theme_id = p_theme_id AND deleted_at IS NULL AND is_archived = FALSE;
    IF v_usage > 0 THEN
        RAISE EXCEPTION 'Theme is used by % active template(s). Reassign them before deleting.', v_usage;
    END IF;
    UPDATE public.ra_template_themes SET is_archived = TRUE, updated_at = now() WHERE id = p_theme_id;
    RETURN jsonb_build_object('deleted', TRUE, 'theme_id', p_theme_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_studio_apply_theme(
    p_school_id uuid,
    p_theme_id uuid,
    p_template_ids uuid[],
    p_scope text DEFAULT 'GLOBAL',
    p_actor_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_th public.ra_template_themes%ROWTYPE;
    v_tid UUID;
    v_cnt INTEGER := 0;
BEGIN
    SELECT * INTO v_th FROM public.ra_template_themes WHERE id = p_theme_id AND school_id = p_school_id;
    IF v_th.id IS NULL THEN RAISE EXCEPTION 'Theme not found.'; END IF;

    FOREACH v_tid IN ARRAY COALESCE(p_template_ids, ARRAY[]::UUID[]) LOOP
        UPDATE public.ra_report_templates
        SET theme_id = v_th.id,
            branding_config = COALESCE(branding_config, '{}'::jsonb) || jsonb_build_object(
                'primary_color', COALESCE(v_th.theme_config ->> 'primary_color', '#1D4ED8'),
                'accent_color', COALESCE(v_th.theme_config ->> 'accent_color', '#0EA5E9'),
                'font_family', COALESCE(v_th.theme_config ->> 'body_font', 'Inter'),
                'border_style', COALESCE(v_th.theme_config ->> 'border_pattern', 'classic_grid'),
                'watermark', COALESCE((v_th.theme_config ->> 'watermark_enabled')::BOOLEAN, FALSE)
            ),
            document_schema = CASE WHEN document_schema ? 'pages' THEN jsonb_set(document_schema, '{theme_key}', to_jsonb(COALESCE(v_th.theme_code, v_th.theme_name))) ELSE document_schema END,
            updated_by = p_actor_id,
            updated_at = now()
        WHERE id = v_tid AND school_id = p_school_id;
        v_cnt := v_cnt + 1;
    END LOOP;

    RETURN jsonb_build_object('applied_count', v_cnt, 'scope', p_scope, 'theme_name', v_th.theme_name);
END;
$$;

-- Reusable Blocks ("My Blocks") CRUD
CREATE OR REPLACE FUNCTION public.fn_ra_studio_list_blocks(p_school_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(b)::jsonb ORDER BY b.is_system DESC, b.updated_at DESC), '[]'::jsonb)
    INTO v_items FROM public.ra_template_reusable_blocks b WHERE b.school_id = p_school_id;
    RETURN jsonb_build_object('items', v_items);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_studio_upsert_block(p_school_id uuid, p_payload jsonb, p_actor_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := NULLIF(BTRIM(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_schema JSONB := COALESCE(p_payload -> 'block_schema', '[]'::jsonb);
    v_cnt INTEGER := CASE WHEN jsonb_typeof(v_schema) = 'array' THEN jsonb_array_length(v_schema) ELSE 1 END;
    v_row public.ra_template_reusable_blocks%ROWTYPE;
BEGIN
    IF v_id IS NULL THEN
        INSERT INTO public.ra_template_reusable_blocks (school_id, block_name, category, description, block_schema, component_count, created_by)
        VALUES (
            p_school_id,
            COALESCE(NULLIF(BTRIM(p_payload ->> 'block_name'),''), 'Custom Block'),
            COALESCE(NULLIF(p_payload ->> 'category',''), 'Custom Components'),
            COALESCE(p_payload ->> 'description', ''),
            v_schema, GREATEST(1, v_cnt), p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_template_reusable_blocks
        SET block_name = COALESCE(NULLIF(BTRIM(p_payload ->> 'block_name'),''), block_name),
            category = COALESCE(NULLIF(p_payload ->> 'category',''), category),
            description = COALESCE(p_payload ->> 'description', description),
            block_schema = COALESCE(p_payload -> 'block_schema', block_schema),
            component_count = GREATEST(1, v_cnt),
            version_no = version_no + 1,
            updated_at = now()
        WHERE id = v_id AND school_id = p_school_id RETURNING * INTO v_row;
    END IF;
    RETURN row_to_json(v_row)::jsonb;
END;
$$;

-- Template Assignment Engine + Conflict Detection + Student Template Resolution
CREATE OR REPLACE FUNCTION public.fn_ra_studio_list_assignments(p_school_id uuid, p_template_id uuid DEFAULT NULL, p_academic_year text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', a.id,
        'template_id', a.template_id,
        'template_name', t.template_name,
        'template_status', t.approval_status,
        'campus_id', a.campus_id,
        'campus_name', COALESCE(c.name, 'All Campuses'),
        'academic_year', a.academic_year,
        'institution_tier', a.institution_tier,
        'department_name', a.department_name,
        'programme_name', a.programme_name,
        'class_name', a.class_name,
        'section_name', a.section_name,
        'course_name', a.course_name,
        'semester_label', a.semester_label,
        'exam_id', a.exam_id,
        'exam_title', COALESCE(ex.title, 'All Exams'),
        'assessment_type_code', a.assessment_type_code,
        'student_category', a.student_category,
        'priority_score', a.priority_score,
        'effective_from', a.effective_from,
        'effective_to', a.effective_to,
        'is_active', a.is_active,
        'notes', a.notes,
        'updated_at', a.updated_at
    ) ORDER BY a.priority_score DESC, a.updated_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.ra_template_assignments a
    JOIN public.ra_report_templates t ON t.id = a.template_id
    LEFT JOIN public.campuses c ON c.id = a.campus_id
    LEFT JOIN public.exams ex ON ex.id = a.exam_id
    WHERE a.school_id = p_school_id
      AND (p_template_id IS NULL OR a.template_id = p_template_id)
      AND (p_academic_year IS NULL OR BTRIM(p_academic_year) IN ('','ALL') OR a.academic_year = public.fn_ra_normalize_fy(p_academic_year));

    RETURN jsonb_build_object('items', v_items);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_studio_preview_assignment_conflicts(p_school_id uuid, p_payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_payload ->> 'academic_year'), '2026-27');
    v_cls TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'class_name'),''), 'All Classes');
    v_sec TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'section_name'),''), 'All');
    v_exam UUID := NULLIF(BTRIM(COALESCE(p_payload ->> 'exam_id','')), '')::UUID;
    v_type TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'assessment_type_code'),''), 'ALL');
    v_students INTEGER := 0;
    v_classes INTEGER := 0;
    v_conflicts JSONB;
BEGIN
    SELECT COUNT(DISTINCT sca.student_id), COUNT(DISTINCT sca.class_id)
    INTO v_students, v_classes
    FROM public.student_class_assignments sca
    JOIN public.academic_classes ac ON ac.id = sca.class_id
    LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
    WHERE sca.school_id = p_school_id AND COALESCE(sca.status,'ACTIVE') = 'ACTIVE'
      AND (v_cls IN ('All Classes','ALL') OR LOWER(ac.name) = LOWER(v_cls))
      AND (v_sec IN ('All','ALL') OR LOWER(COALESCE(sec.name,'')) = LOWER(v_sec) OR LOWER(COALESCE(sec.name,'')) LIKE '%' || LOWER(v_sec));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'assignment_id', a.id,
        'template_id', a.template_id,
        'template_name', t.template_name,
        'class_name', a.class_name,
        'section_name', a.section_name,
        'priority_score', a.priority_score
    )), '[]'::jsonb)
    INTO v_conflicts
    FROM public.ra_template_assignments a
    JOIN public.ra_report_templates t ON t.id = a.template_id
    WHERE a.school_id = p_school_id AND a.is_active = TRUE
      AND a.academic_year = v_fy
      AND (a.class_name = v_cls OR a.class_name = 'All Classes' OR v_cls = 'All Classes')
      AND (a.section_name = v_sec OR a.section_name = 'All' OR v_sec = 'All')
      AND (v_exam IS NULL OR a.exam_id = v_exam)
      AND (a.assessment_type_code = v_type OR a.assessment_type_code = 'ALL');

    RETURN jsonb_build_object(
        'affected_students', v_students,
        'affected_classes', v_classes,
        'conflicts', v_conflicts,
        'historical_note', 'Already published student report cards retain their original immutable snapshot.'
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_studio_upsert_assignment(p_school_id uuid, p_payload jsonb, p_actor_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := NULLIF(BTRIM(COALESCE(p_payload ->> 'id','')), '')::UUID;
    v_tpl_id UUID := (p_payload ->> 'template_id')::UUID;
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_payload ->> 'academic_year'), '2026-27');
    v_cls TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'class_name'),''), 'All Classes');
    v_sec TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'section_name'),''), 'All');
    v_exam UUID := NULLIF(BTRIM(COALESCE(p_payload ->> 'exam_id','')), '')::UUID;
    v_type TEXT := COALESCE(NULLIF(BTRIM(p_payload ->> 'assessment_type_code'),''), 'ALL');
    v_prio INTEGER := COALESCE((p_payload ->> 'priority_score')::INTEGER,
        (CASE WHEN v_exam IS NOT NULL THEN 100 ELSE 0 END)
      + (CASE WHEN v_cls NOT IN ('All Classes','ALL') THEN 30 ELSE 0 END)
      + (CASE WHEN v_sec NOT IN ('All','ALL') THEN 20 ELSE 0 END)
      + (CASE WHEN v_type <> 'ALL' THEN 10 ELSE 5 END)
    );
    v_replace BOOLEAN := COALESCE((p_payload ->> 'replace_conflicts')::BOOLEAN, FALSE);
    v_row public.ra_template_assignments%ROWTYPE;
BEGIN
    IF v_replace THEN
        UPDATE public.ra_template_assignments
        SET is_active = FALSE, updated_by = p_actor_id, updated_at = now()
        WHERE school_id = p_school_id AND is_active = TRUE AND academic_year = v_fy
          AND class_name = v_cls AND section_name = v_sec
          AND (v_exam IS NULL OR exam_id = v_exam)
          AND assessment_type_code = v_type;
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.ra_template_assignments (
            school_id, template_id, campus_id, academic_year, institution_tier, department_name, programme_name,
            class_name, section_name, course_name, semester_label, exam_id, assessment_type_code, student_category,
            priority_score, effective_from, effective_to, is_active, notes, created_by, updated_by
        ) VALUES (
            p_school_id, v_tpl_id,
            NULLIF(BTRIM(COALESCE(p_payload ->> 'campus_id','')), '')::UUID,
            v_fy,
            COALESCE(NULLIF(p_payload ->> 'institution_tier',''), 'ALL'),
            COALESCE(NULLIF(p_payload ->> 'department_name',''), 'All'),
            COALESCE(NULLIF(p_payload ->> 'programme_name',''), 'All'),
            v_cls, v_sec,
            COALESCE(NULLIF(p_payload ->> 'course_name',''), 'All'),
            COALESCE(NULLIF(p_payload ->> 'semester_label',''), 'All'),
            v_exam, v_type,
            COALESCE(NULLIF(p_payload ->> 'student_category',''), 'ALL'),
            v_prio,
            NULLIF(BTRIM(COALESCE(p_payload ->> 'effective_from','')), '')::DATE,
            NULLIF(BTRIM(COALESCE(p_payload ->> 'effective_to','')), '')::DATE,
            COALESCE((p_payload ->> 'is_active')::BOOLEAN, TRUE),
            COALESCE(p_payload ->> 'notes', ''),
            p_actor_id, p_actor_id
        ) RETURNING * INTO v_row;
    ELSE
        UPDATE public.ra_template_assignments
        SET template_id = v_tpl_id, class_name = v_cls, section_name = v_sec,
            department_name = COALESCE(NULLIF(p_payload ->> 'department_name',''), department_name),
            programme_name = COALESCE(NULLIF(p_payload ->> 'programme_name',''), programme_name),
            exam_id = v_exam, assessment_type_code = v_type, priority_score = v_prio,
            effective_from = NULLIF(BTRIM(COALESCE(p_payload ->> 'effective_from','')), '')::DATE,
            effective_to = NULLIF(BTRIM(COALESCE(p_payload ->> 'effective_to','')), '')::DATE,
            is_active = COALESCE((p_payload ->> 'is_active')::BOOLEAN, is_active),
            notes = COALESCE(p_payload ->> 'notes', notes),
            updated_by = p_actor_id, updated_at = now()
        WHERE id = v_id AND school_id = p_school_id RETURNING * INTO v_row;
    END IF;

    RETURN row_to_json(v_row)::jsonb;
END;
$$;

-- Highest-priority template resolver for a student result context
CREATE OR REPLACE FUNCTION public.fn_ra_resolve_template_for_student(
    p_school_id uuid,
    p_academic_year text DEFAULT '2026-27',
    p_class_name text DEFAULT NULL,
    p_section_name text DEFAULT NULL,
    p_exam_id uuid DEFAULT NULL,
    p_assessment_type_code text DEFAULT 'ALL'
)
RETURNS uuid
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_academic_year), '2026-27');
    v_tpl_id UUID;
BEGIN
    SELECT a.template_id INTO v_tpl_id
    FROM public.ra_template_assignments a
    JOIN public.ra_report_templates t ON t.id = a.template_id
    WHERE a.school_id = p_school_id
      AND a.is_active = TRUE
      AND t.deleted_at IS NULL
      AND COALESCE(t.is_archived, FALSE) = FALSE
      AND t.status IN ('Active', 'Published')
      AND (a.academic_year IN ('ALL', v_fy))
      AND (a.class_name IN ('All Classes', 'ALL') OR LOWER(a.class_name) = LOWER(COALESCE(p_class_name,'')))
      AND (a.section_name IN ('All', 'ALL') OR LOWER(a.section_name) = LOWER(COALESCE(p_section_name,'')) OR LOWER(COALESCE(p_section_name,'')) LIKE '%' || LOWER(a.section_name))
      AND (a.exam_id IS NULL OR a.exam_id = p_exam_id)
      AND (a.assessment_type_code = 'ALL' OR a.assessment_type_code = COALESCE(p_assessment_type_code,'ALL'))
      AND (a.effective_from IS NULL OR CURRENT_DATE >= a.effective_from)
      AND (a.effective_to IS NULL OR CURRENT_DATE <= a.effective_to)
    ORDER BY
        a.priority_score DESC,
        CASE WHEN a.exam_id IS NOT NULL THEN 0 ELSE 1 END,
        CASE WHEN a.section_name NOT IN ('All','ALL') THEN 0 ELSE 1 END,
        CASE WHEN a.class_name NOT IN ('All Classes','ALL') THEN 0 ELSE 1 END,
        a.updated_at DESC
    LIMIT 1;

    IF v_tpl_id IS NULL THEN
        SELECT id INTO v_tpl_id FROM public.ra_report_templates
        WHERE school_id = p_school_id AND deleted_at IS NULL AND COALESCE(is_archived, FALSE) = FALSE
          AND status IN ('Active','Published')
        ORDER BY is_default DESC, updated_at DESC LIMIT 1;
    END IF;

    RETURN v_tpl_id;
END;
$$;

-- Upgrade fn_ra_get_result_detail so when no explicit template_id is pinned, it resolves via Assignment Engine!
CREATE OR REPLACE FUNCTION public.fn_ra_get_result_detail(
    p_school_id uuid,
    p_result_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_res RECORD;
    v_versions JSONB;
    v_revals JSONB;
    v_remedial JSONB;
    v_school JSONB;
    v_template JSONB;
    v_attendance JSONB;
    v_class_id UUID;
    v_section_id UUID;
    v_fy TEXT;
    v_scheme_id UUID;
    v_min_pass NUMERIC := 40.0;
    v_included_ids UUID[] := NULL;
    v_date_from DATE := NULL;
    v_date_to DATE := NULL;
    v_tpl_id UUID := NULL;
    v_att_total INTEGER := 0;
    v_att_present INTEGER := 0;
    v_columns JSONB;
    v_rows JSONB;
    v_has_grace BOOLEAN := FALSE;
    v_total_grace NUMERIC := 0;
    v_immutable_doc JSONB;
BEGIN
    SELECT r.*, p.full_name AS student_name, p.admission_number, p.email, p.roll_number,
           p.father_name, p.mother_name, p.date_of_birth, p.gender, COALESCE(p.avatar_url, '') AS avatar_url
    INTO v_res
    FROM public.ra_student_results r
    JOIN public.profiles p ON p.id = r.student_id
    WHERE r.id = p_result_id AND r.school_id = p_school_id;

    IF v_res.id IS NULL THEN
        RAISE EXCEPTION 'Student result record not found.';
    END IF;

    v_fy := COALESCE(public.fn_ra_normalize_fy(v_res.academic_year), '2026-27');
    v_scheme_id := v_res.grading_scheme_id;

    SELECT COALESCE((general_settings ->> 'min_pass_percentage')::NUMERIC, 40.0)
    INTO v_min_pass FROM public.ra_module_settings WHERE school_id = p_school_id LIMIT 1;

    IF v_res.calculation_config_snapshot ? 'included_assessment_ids'
       AND jsonb_typeof(v_res.calculation_config_snapshot -> 'included_assessment_ids') = 'array' THEN
        SELECT ARRAY(SELECT (elem #>> '{}')::UUID FROM jsonb_array_elements(v_res.calculation_config_snapshot -> 'included_assessment_ids') elem) INTO v_included_ids;
    END IF;
    v_date_from := NULLIF(BTRIM(COALESCE(v_res.calculation_config_snapshot ->> 'date_from', '')), '')::DATE;
    v_date_to := NULLIF(BTRIM(COALESCE(v_res.calculation_config_snapshot ->> 'date_to', '')), '')::DATE;
    IF NULLIF(BTRIM(COALESCE(v_res.calculation_config_snapshot ->> 'template_id', '')), '') IS NOT NULL THEN
        BEGIN
            v_tpl_id := (v_res.calculation_config_snapshot ->> 'template_id')::UUID;
        EXCEPTION WHEN OTHERS THEN
            v_tpl_id := NULL;
        END;
    END IF;

    -- Check immutable generated snapshot if result is published and no explicit override
    SELECT row_to_json(gd)::jsonb INTO v_immutable_doc
    FROM public.ra_generated_documents gd
    WHERE gd.result_id = v_res.id AND gd.school_id = p_school_id AND gd.result_version_no = v_res.current_version_no AND gd.status = 'GENERATED'
    ORDER BY gd.generated_at DESC LIMIT 1;

    IF v_tpl_id IS NULL THEN
        v_tpl_id := public.fn_ra_resolve_template_for_student(p_school_id, v_fy, v_res.class_name, v_res.section_name, NULL, COALESCE(v_res.assessment_type_code, 'ALL'));
    END IF;

    SELECT sca.class_id, sca.section_id
    INTO v_class_id, v_section_id
    FROM public.student_class_assignments sca
    WHERE sca.student_id = v_res.student_id AND sca.school_id = p_school_id AND COALESCE(sca.status, 'ACTIVE') = 'ACTIVE'
    ORDER BY sca.assigned_at DESC NULLS LAST LIMIT 1;

    IF v_class_id IS NULL THEN
        SELECT id INTO v_class_id FROM public.academic_classes
        WHERE school_id = p_school_id AND LOWER(name) = LOWER(v_res.class_name) AND deleted_at IS NULL LIMIT 1;
    END IF;
    IF v_section_id IS NULL THEN
        SELECT id INTO v_section_id FROM public.academic_sections
        WHERE school_id = p_school_id AND (v_class_id IS NULL OR class_id = v_class_id)
          AND (LOWER(name) = LOWER(v_res.section_name) OR LOWER(v_res.section_name) LIKE '%' || LOWER(name))
          AND deleted_at IS NULL LIMIT 1;
    END IF;

    SELECT jsonb_build_object('id', id, 'name', name, 'address', COALESCE(address, ''), 'phone', COALESCE(phone, ''), 'board', COALESCE(board, 'CBSE'), 'logo_url', COALESCE(logo_url, ''))
    INTO v_school FROM public.schools WHERE id = p_school_id;

    IF v_tpl_id IS NOT NULL THEN
        SELECT row_to_json(t)::jsonb INTO v_template
        FROM public.ra_report_templates t WHERE t.id = v_tpl_id AND t.school_id = p_school_id LIMIT 1;
    END IF;
    IF v_template IS NULL THEN
        SELECT row_to_json(t)::jsonb INTO v_template
        FROM public.ra_report_templates t
        WHERE t.school_id = p_school_id AND t.deleted_at IS NULL AND t.status IN ('Active','Published')
        ORDER BY t.is_default DESC, t.updated_at DESC LIMIT 1;
    END IF;

    SELECT COUNT(*), COUNT(*) FILTER (WHERE UPPER(status) IN ('PRESENT', 'LATE', 'HALF_DAY', 'EXCUSED'))
    INTO v_att_total, v_att_present FROM public.attendance_daily_records WHERE school_id = p_school_id AND student_id = v_res.student_id;

    IF v_att_total = 0 THEN
        SELECT COUNT(*), COUNT(*) FILTER (WHERE UPPER(status) IN ('PRESENT', 'LATE', 'HALF_DAY', 'EXCUSED'))
        INTO v_att_total, v_att_present FROM public.attendance WHERE school_id = p_school_id AND student_id = v_res.student_id;
    END IF;

    v_attendance := jsonb_build_object(
        'present_days', v_att_present, 'total_days', v_att_total,
        'absent_days', GREATEST(0, v_att_total - v_att_present),
        'percentage', CASE WHEN v_att_total > 0 THEN ROUND((v_att_present::NUMERIC / v_att_total) * 100.0, 1) ELSE v_res.attendance_pct END
    );

    SELECT COALESCE(jsonb_agg(row_to_json(v)::jsonb ORDER BY v.version_no DESC), '[]'::jsonb)
    INTO v_versions FROM public.ra_student_result_versions v WHERE v.result_id = v_res.id;

    SELECT COALESCE(jsonb_agg(row_to_json(rv)::jsonb ORDER BY rv.submitted_at DESC), '[]'::jsonb)
    INTO v_revals FROM public.ra_revaluation_requests rv WHERE rv.student_id = v_res.student_id AND rv.school_id = p_school_id;

    SELECT COALESCE(jsonb_agg(row_to_json(ra)::jsonb ORDER BY ra.created_at DESC), '[]'::jsonb)
    INTO v_remedial FROM public.ra_remedial_assignments ra WHERE ra.student_id = v_res.student_id AND ra.school_id = p_school_id;

    WITH assigned_subs AS (
        SELECT DISTINCT ON (LOWER(BTRIM(s.name)))
               s.id AS subject_id, BTRIM(s.name) AS subject_name, COALESCE(s.code, '') AS subject_code,
               COALESCE(s.periods_per_week, 4) AS credits, TRUE AS is_assigned
        FROM public.class_subject_assignments csa
        JOIN public.academic_subjects s ON s.id = csa.subject_id AND s.deleted_at IS NULL
        WHERE csa.school_id = p_school_id AND v_class_id IS NOT NULL AND csa.class_id = v_class_id
          AND (csa.section_id IS NULL OR v_section_id IS NULL OR csa.section_id = v_section_id)
          AND UPPER(COALESCE(csa.status, 'ACTIVE')) = 'ACTIVE' AND UPPER(COALESCE(s.status, 'ACTIVE')) = 'ACTIVE'
          AND (csa.academic_year IS NULL OR public.fn_ra_normalize_fy(csa.academic_year) = v_fy)
        ORDER BY LOWER(BTRIM(s.name))
    ),
    evaluated_marks AS (
        SELECT a.id AS assessment_id, BTRIM(a.subject_name) AS subject_name, a.assessment_type_code AS type_code,
               COALESCE(sm.obtained_marks, 0) AS obtained_marks, COALESCE(sm.grace_marks, 0) AS grace_marks,
               LEAST(a.max_marks, COALESCE(sm.obtained_marks, 0) + COALESCE(sm.grace_marks, 0)) AS final_marks,
               a.max_marks, COALESCE(sm.attendance_status, 'PRESENT') AS attendance_status
        FROM public.ra_assessments a
        JOIN public.ra_student_marks sm ON sm.assessment_id = a.id AND sm.student_id = v_res.student_id
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND a.academic_year = v_fy
          AND (v_included_ids IS NULL OR a.id = ANY(v_included_ids))
          AND (v_date_from IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) >= v_date_from)
          AND (v_date_to IS NULL OR DATE(COALESCE(a.assessment_date, a.created_at)) <= v_date_to)
    ),
    class_benchmarks AS (
        SELECT LOWER(BTRIM(a.subject_name)) AS sub_key, ROUND(AVG(sm.percentage), 1) AS class_avg_pct, ROUND(MAX(sm.percentage), 1) AS class_highest_pct
        FROM public.ra_assessments a JOIN public.ra_student_marks sm ON sm.assessment_id = a.id
        WHERE a.school_id = p_school_id AND a.is_archived = FALSE AND COALESCE(a.counts_toward_result, TRUE) = TRUE
          AND a.academic_year = v_fy AND LOWER(a.class_name) = LOWER(v_res.class_name)
          AND COALESCE(sm.attendance_status, 'PRESENT') = 'PRESENT' AND sm.percentage IS NOT NULL
        GROUP BY LOWER(BTRIM(a.subject_name))
    ),
    all_subs AS (
        SELECT DISTINCT ON (LOWER(subject_name)) subject_id, subject_name, subject_code, credits, is_assigned
        FROM (
            SELECT subject_id, subject_name, subject_code, credits, is_assigned, 0 AS prio FROM assigned_subs
            UNION ALL
            SELECT NULL::UUID, subject_name, '', 4, FALSE, 1 AS prio FROM evaluated_marks
        ) u WHERE BTRIM(COALESCE(subject_name, '')) <> '' ORDER BY LOWER(subject_name), prio ASC
    ),
    col_types AS (
        SELECT tc.type_code, tc.label, tc.weightage_pct, tc.sort_order
        FROM (
            SELECT DISTINCT ON (t.type_code) t.type_code, t.type_name AS label,
                   COALESCE(wr.weightage_pct, t.default_weightage, 0) AS weightage_pct,
                   COALESCE(wr.is_included, t.include_in_final, TRUE) AS type_included,
                   COALESCE(t.sort_order, 99) AS sort_order
            FROM public.ra_assessment_type_configs t
            LEFT JOIN LATERAL (
                SELECT w.weightage_pct, w.is_included FROM public.ra_weightage_rules w
                WHERE w.school_id = p_school_id AND w.assessment_type_code = t.type_code
                  AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
                  AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_res.class_name))
                  AND (w.section_name IS NULL OR UPPER(w.section_name) IN ('ALL', 'ALL SECTIONS', '')
                       OR LOWER(w.section_name) = LOWER(v_res.section_name) OR LOWER(v_res.section_name) LIKE '%' || LOWER(w.section_name))
                  AND UPPER(COALESCE(w.subject_name, 'All Subjects')) IN ('ALL', 'ALL SUBJECTS')
                ORDER BY CASE WHEN LOWER(COALESCE(w.section_name, '')) NOT IN ('all', 'all sections', '') THEN 0 ELSE 1 END,
                         CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_res.class_name) THEN 0 ELSE 1 END, w.sort_order ASC NULLS LAST
                LIMIT 1
            ) wr ON TRUE
            WHERE t.school_id = p_school_id AND (UPPER(t.status) = 'ACTIVE' OR EXISTS (SELECT 1 FROM evaluated_marks em WHERE em.type_code = t.type_code))
        ) tc WHERE tc.weightage_pct > 0 AND tc.type_included = TRUE
    ),
    cell_agg AS (
        SELECT BTRIM(em.subject_name) AS sub_name, LOWER(em.subject_name) AS sub_key, em.type_code,
               ROUND(SUM(em.obtained_marks) FILTER (WHERE em.attendance_status = 'PRESENT'), 2) AS raw_obt_no_grace,
               ROUND(SUM(em.grace_marks) FILTER (WHERE em.attendance_status = 'PRESENT'), 2) AS grace_sum,
               ROUND(SUM(em.final_marks) FILTER (WHERE em.attendance_status = 'PRESENT'), 2) AS eff_obt,
               ROUND(SUM(em.max_marks) FILTER (WHERE em.attendance_status <> 'EXEMPTED'), 2) AS raw_max,
               COUNT(*) AS cnt, BOOL_OR(em.attendance_status = 'ABSENT') AS any_absent
        FROM evaluated_marks em GROUP BY BTRIM(em.subject_name), LOWER(em.subject_name), em.type_code
    ),
    cell_weighted AS (
        SELECT c.sub_key, c.type_code, COALESCE(c.raw_obt_no_grace, 0) AS raw_obt_no_grace, COALESCE(c.grace_sum, 0) AS grace_sum,
               COALESCE(c.eff_obt, 0) AS eff_obt, COALESCE(c.raw_max, 0) AS raw_max, c.cnt, c.any_absent,
               COALESCE(sub_wr.weightage_pct, ct.weightage_pct, 0) AS wt_pct, COALESCE(sub_wr.is_included, TRUE) AS cell_included,
               CASE WHEN COALESCE(c.raw_max, 0) > 0 THEN ROUND((COALESCE(c.raw_obt_no_grace, 0) / c.raw_max) * 100.0, 2) ELSE 0 END AS raw_pct,
               CASE WHEN COALESCE(c.raw_max, 0) > 0 THEN ROUND((COALESCE(c.eff_obt, 0) / c.raw_max) * 100.0, 2) ELSE 0 END AS eff_pct,
               CASE WHEN COALESCE(c.raw_max, 0) > 0 AND COALESCE(sub_wr.weightage_pct, ct.weightage_pct, 0) > 0
                    THEN ROUND(((COALESCE(c.eff_obt, 0) / c.raw_max) * COALESCE(sub_wr.weightage_pct, ct.weightage_pct, 0)), 2) ELSE 0 END AS weighted_marks
        FROM cell_agg c
        JOIN col_types ct ON ct.type_code = c.type_code
        LEFT JOIN LATERAL (
            SELECT w.weightage_pct, w.is_included FROM public.ra_weightage_rules w
            WHERE w.school_id = p_school_id AND w.assessment_type_code = c.type_code
              AND (w.academic_year IS NULL OR public.fn_ra_normalize_fy(w.academic_year) = v_fy)
              AND (w.class_name IS NULL OR UPPER(w.class_name) IN ('ALL', 'ALL CLASSES') OR LOWER(w.class_name) = LOWER(v_res.class_name))
              AND (w.section_name IS NULL OR UPPER(w.section_name) IN ('ALL', 'ALL SECTIONS', '')
                   OR LOWER(w.section_name) = LOWER(v_res.section_name) OR LOWER(v_res.section_name) LIKE '%' || LOWER(w.section_name))
              AND (w.subject_name IS NULL OR UPPER(w.subject_name) IN ('ALL', 'ALL SUBJECTS') OR LOWER(w.subject_name) = c.sub_key)
            ORDER BY CASE WHEN LOWER(COALESCE(w.subject_name, '')) = c.sub_key THEN 0 ELSE 1 END,
                     CASE WHEN LOWER(COALESCE(w.section_name, '')) NOT IN ('all', 'all sections', '') THEN 0 ELSE 1 END,
                     CASE WHEN LOWER(COALESCE(w.class_name, '')) = LOWER(v_res.class_name) THEN 0 ELSE 1 END, w.sort_order ASC NULLS LAST
            LIMIT 1
        ) sub_wr ON TRUE
    ),
    row_totals AS (
        SELECT s.subject_id, s.subject_name, s.subject_code, s.credits, s.is_assigned,
               COALESCE((
                   SELECT jsonb_object_agg(cw.type_code, jsonb_build_object(
                       'raw_obtained', cw.raw_obt_no_grace, 'grace_marks', cw.grace_sum, 'effective_obtained', cw.eff_obt,
                       'raw_max', cw.raw_max, 'raw_percentage', cw.raw_pct, 'percentage', cw.eff_pct,
                       'weightage_pct', cw.wt_pct, 'weighted_score', cw.weighted_marks, 'assessments_count', cw.cnt, 'any_absent', cw.any_absent
                   ))
                   FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE
               ), '{}'::jsonb) AS cells,
               COALESCE((SELECT SUM(cw.raw_obt_no_grace) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 0) AS total_raw_obt,
               COALESCE((SELECT ROUND(SUM(cw.grace_sum), 2) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 0) AS total_grace,
               COALESCE((SELECT SUM(cw.raw_max) FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name) AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 0) AS total_raw_max,
               (
                   SELECT CASE
                       WHEN SUM(cw.wt_pct) FILTER (WHERE cw.raw_max > 0 AND cw.wt_pct > 0 AND cw.cell_included = TRUE) > 0 THEN
                           ROUND(SUM(cw.eff_pct * cw.wt_pct) FILTER (WHERE cw.raw_max > 0 AND cw.wt_pct > 0 AND cw.cell_included = TRUE)
                                 / SUM(cw.wt_pct) FILTER (WHERE cw.raw_max > 0 AND cw.wt_pct > 0 AND cw.cell_included = TRUE), 2)
                       ELSE NULL
                   END
                   FROM cell_weighted cw WHERE cw.sub_key = LOWER(s.subject_name)
               ) AS final_pct,
               cb.class_avg_pct, cb.class_highest_pct
        FROM all_subs s LEFT JOIN class_benchmarks cb ON cb.sub_key = LOWER(s.subject_name)
    )
    SELECT
        (SELECT COALESCE(jsonb_agg(jsonb_build_object('type_code', ct.type_code, 'label', ct.label, 'weightage_pct', ct.weightage_pct) ORDER BY ct.sort_order, ct.label), '[]'::jsonb) FROM col_types ct),
        (SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'subject_id', rt.subject_id, 'subject_name', rt.subject_name, 'subject_code', rt.subject_code,
            'credits', rt.credits, 'is_assigned', rt.is_assigned, 'cells', rt.cells,
            'raw_obtained', rt.total_raw_obt, 'grace_marks', rt.total_grace, 'raw_max', rt.total_raw_max,
            'percentage', rt.final_pct, 'class_avg_pct', rt.class_avg_pct, 'class_highest_pct', rt.class_highest_pct,
            'grade', CASE WHEN rt.final_pct IS NULL THEN '-' ELSE (public.fn_ra_resolve_grade(p_school_id, rt.final_pct, v_scheme_id) ->> 'grade') END,
            'grade_point', CASE WHEN rt.final_pct IS NULL THEN 0 ELSE COALESCE((public.fn_ra_resolve_grade(p_school_id, rt.final_pct, v_scheme_id) ->> 'grade_point')::NUMERIC, 0) END,
            'is_pass', CASE WHEN rt.final_pct IS NULL THEN NULL ELSE rt.final_pct >= v_min_pass END,
            'status', CASE WHEN rt.final_pct IS NULL THEN 'PENDING' WHEN rt.final_pct >= 75 THEN 'DISTINCTION' WHEN rt.final_pct >= v_min_pass THEN 'PASS' ELSE 'FAIL' END
        ) ORDER BY rt.subject_name), '[]'::jsonb) FROM row_totals rt),
        COALESCE((SELECT ROUND(SUM(rt.total_grace), 2) FROM row_totals rt), 0),
        COALESCE((SELECT BOOL_OR(rt.total_grace > 0) FROM row_totals rt), FALSE)
    INTO v_columns, v_rows, v_total_grace, v_has_grace;

    RETURN jsonb_build_object(
        'result', row_to_json(v_res)::jsonb,
        'school', COALESCE(v_school, '{}'::jsonb),
        'active_template', COALESCE(v_template, '{}'::jsonb),
        'immutable_document', COALESCE(v_immutable_doc, '{}'::jsonb),
        'attendance', v_attendance,
        'marksheet_matrix', jsonb_build_object(
            'academic_year', v_fy, 'class_name', v_res.class_name, 'section_name', v_res.section_name,
            'has_grace', v_has_grace, 'total_grace_marks', v_total_grace,
            'result_title', NULLIF(v_res.calculation_config_snapshot ->> 'result_title', ''),
            'date_from', NULLIF(v_res.calculation_config_snapshot ->> 'date_from', ''),
            'date_to', NULLIF(v_res.calculation_config_snapshot ->> 'date_to', ''),
            'columns', v_columns, 'rows', v_rows
        ),
        'versions', v_versions,
        'revaluations', v_revals,
        'remedial_history', v_remedial
    );
END;
$$;

-- Record immutable generated document snapshot & Analytics procedure
CREATE OR REPLACE FUNCTION public.fn_ra_studio_record_generated_document(
    p_school_id uuid,
    p_result_id uuid,
    p_template_id uuid DEFAULT NULL,
    p_file_url text DEFAULT NULL,
    p_storage_key text DEFAULT NULL,
    p_generation_ms integer DEFAULT 120,
    p_status text DEFAULT 'GENERATED',
    p_error text DEFAULT '',
    p_actor_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_res public.ra_student_results%ROWTYPE;
    v_tpl public.ra_report_templates%ROWTYPE;
    v_eff_tpl_id UUID := p_template_id;
    v_doc_num TEXT;
    v_token TEXT;
    v_detail JSONB;
    v_doc public.ra_generated_documents%ROWTYPE;
BEGIN
    SELECT * INTO v_res FROM public.ra_student_results WHERE id = p_result_id AND school_id = p_school_id;
    IF v_res.id IS NULL THEN RAISE EXCEPTION 'Student result not found.'; END IF;

    IF v_eff_tpl_id IS NULL THEN
        v_eff_tpl_id := public.fn_ra_resolve_template_for_student(p_school_id, v_res.academic_year, v_res.class_name, v_res.section_name, NULL, 'ALL');
    END IF;
    SELECT * INTO v_tpl FROM public.ra_report_templates WHERE id = v_eff_tpl_id;

    UPDATE public.ra_generated_documents
    SET status = 'SUPERSEDED'
    WHERE result_id = v_res.id AND school_id = p_school_id AND result_version_no = v_res.current_version_no AND status = 'GENERATED';

    v_doc_num := 'RC-' || REPLACE(COALESCE(v_res.academic_year,'2026-27'), '-', '') || '-' || UPPER(SUBSTR(gen_random_uuid()::TEXT, 1, 6));
    v_token := encode(gen_random_bytes(12), 'hex');
    v_detail := public.fn_ra_get_result_detail(p_school_id, v_res.id);

    INSERT INTO public.ra_generated_documents (
        school_id, result_id, student_id, template_id, template_version_no, result_version_no,
        document_number, verification_token, academic_year, class_name, section_name, document_title,
        file_url, storage_key, rendered_snapshot, generation_ms, status, error_message, is_published, generated_by
    ) VALUES (
        p_school_id, v_res.id, v_res.student_id, v_tpl.id, COALESCE(v_tpl.version_no, 1), v_res.current_version_no,
        v_doc_num, v_token, v_res.academic_year, v_res.class_name, v_res.section_name,
        COALESCE(v_tpl.template_name, 'Academic Report Card'),
        p_file_url, p_storage_key, jsonb_build_object('template', row_to_json(v_tpl), 'detail', v_detail),
        GREATEST(1, COALESCE(p_generation_ms, 80)),
        COALESCE(NULLIF(p_status,''), 'GENERATED'), COALESCE(p_error,''), COALESCE(v_res.is_published, FALSE), p_actor_id
    ) RETURNING * INTO v_doc;

    RETURN row_to_json(v_doc)::jsonb;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_ra_studio_get_analytics(
    p_school_id uuid,
    p_academic_year text DEFAULT '2026-27',
    p_date_from date DEFAULT NULL,
    p_date_to date DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_fy TEXT := COALESCE(public.fn_ra_normalize_fy(p_academic_year), '2026-27');
    v_kpis JSONB;
    v_most_used JSONB;
    v_recent JSONB;
    v_by_class JSONB;
    v_failures JSONB;
BEGIN
    SELECT jsonb_build_object(
        'total_templates', (SELECT COUNT(*) FROM public.ra_report_templates WHERE school_id = p_school_id AND deleted_at IS NULL AND COALESCE(is_archived, FALSE) = FALSE),
        'active_templates', (SELECT COUNT(*) FROM public.ra_report_templates WHERE school_id = p_school_id AND deleted_at IS NULL AND COALESCE(is_archived, FALSE) = FALSE AND status IN ('Active','Published')),
        'draft_templates', (SELECT COUNT(*) FROM public.ra_report_templates WHERE school_id = p_school_id AND deleted_at IS NULL AND COALESCE(is_archived, FALSE) = FALSE AND approval_status IN ('DRAFT','CHANGES_REQUESTED')),
        'published_templates', (SELECT COUNT(*) FROM public.ra_report_templates WHERE school_id = p_school_id AND deleted_at IS NULL AND COALESCE(is_archived, FALSE) = FALSE AND approval_status = 'PUBLISHED'),
        'awaiting_approval', (SELECT COUNT(*) FROM public.ra_report_templates WHERE school_id = p_school_id AND deleted_at IS NULL AND COALESCE(is_archived, FALSE) = FALSE AND approval_status IN ('SUBMITTED','UNDER_REVIEW')),
        'total_generated_docs', COUNT(*),
        'success_rate', CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE status <> 'FAILED')::NUMERIC / COUNT(*)) * 100.0, 1) ELSE 100.0 END,
        'failed_docs', COUNT(*) FILTER (WHERE status = 'FAILED'),
        'avg_generation_ms', COALESCE(ROUND(AVG(generation_ms), 0), 0)
    )
    INTO v_kpis
    FROM public.ra_generated_documents
    WHERE school_id = p_school_id
      AND (v_fy = 'ALL' OR academic_year = v_fy)
      AND (p_date_from IS NULL OR DATE(generated_at) >= p_date_from)
      AND (p_date_to IS NULL OR DATE(generated_at) <= p_date_to);

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'template_id', t.id, 'template_name', t.template_name, 'report_type', t.report_type,
        'usage_count', (SELECT COUNT(*) FROM public.ra_generated_documents gd WHERE gd.template_id = t.id),
        'assignment_count', (SELECT COUNT(*) FROM public.ra_template_assignments ta WHERE ta.template_id = t.id AND ta.is_active = TRUE)
    ) ORDER BY (SELECT COUNT(*) FROM public.ra_generated_documents gd WHERE gd.template_id = t.id) DESC, t.is_default DESC), '[]'::jsonb)
    INTO v_most_used
    FROM public.ra_report_templates t
    WHERE t.school_id = p_school_id AND t.deleted_at IS NULL AND COALESCE(t.is_archived, FALSE) = FALSE;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', t.id, 'template_name', t.template_name, 'version_label', t.version_label,
        'approval_status', t.approval_status, 'updated_at', t.updated_at
    ) ORDER BY t.updated_at DESC), '[]'::jsonb)
    INTO v_recent
    FROM (SELECT * FROM public.ra_report_templates WHERE school_id = p_school_id AND deleted_at IS NULL ORDER BY updated_at DESC LIMIT 8) t;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('class_name', class_name, 'generated_count', cnt) ORDER BY cnt DESC), '[]'::jsonb)
    INTO v_by_class
    FROM (
        SELECT COALESCE(NULLIF(class_name,''),'Unassigned') AS class_name, COUNT(*) AS cnt
        FROM public.ra_generated_documents WHERE school_id = p_school_id AND (v_fy = 'ALL' OR academic_year = v_fy)
        GROUP BY COALESCE(NULLIF(class_name,''),'Unassigned')
    ) bc;

    SELECT COALESCE(jsonb_agg(row_to_json(f)::jsonb), '[]'::jsonb)
    INTO v_failures
    FROM (
        SELECT id, document_number, class_name, error_message, generated_at
        FROM public.ra_generated_documents WHERE school_id = p_school_id AND status = 'FAILED'
        ORDER BY generated_at DESC LIMIT 10
    ) f;

    RETURN jsonb_build_object(
        'kpis', v_kpis,
        'most_used', v_most_used,
        'recently_modified', v_recent,
        'usage_by_class', v_by_class,
        'failures', v_failures
    );
END;
$$;

-- Re-bootstrap helper hook so newly created schools also receive studio themes
CREATE OR REPLACE FUNCTION public.fn_ra_seed_curated_templates(p_school_id uuid)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM public.fn_ra_studio_seed_themes(p_school_id);
    INSERT INTO public.ra_report_templates (
        school_id, template_code, template_name, report_type, document_category, format, layout, paper_size,
        header_style, footer_style, recommended_for, institution_tier, description,
        branding_config, content_options, rules_config, document_schema, status, approval_status, is_default
    )
    VALUES
    (
        p_school_id, 'CBSE_CLASSIC_GRAPH',
        'CBSE / ICSE Comprehensive Progress Card (with Graph)',
        'Report Card', 'ANNUAL_REPORT_CARD', 'PDF', 'Landscape', 'A4',
        'Dual Crest Institutional Banner', 'Parent / Teacher / Principal Signatures',
        'Class 6 - 12 • CBSE, ICSE & State Board Schools', 'SCHOOL_SECONDARY',
        'Formal school marksheet with student profile, weighted scholastic matrix, Co-Scholastic & Discipline scales, conditional Grace column, and Highest vs Class Avg vs Obtained bar graph.',
        '{"style_key":"CBSE_CLASSIC_GRAPH","primary_color":"#1E3A8A","accent_color":"#0EA5E9","border_style":"classic_grid","show_seal":true,"footer_text":"Official Academic Performance Statement - Verify QR at portal"}'::jsonb,
        '{"include_logo":true,"include_photo":true,"include_qr":true,"include_grades":true,"include_attendance":true,"include_remarks":true,"include_signature":true,"co_scholastic":true,"discipline_grid":true,"performance_graph":true,"class_rank":true,"show_grace_if_given":true}'::jsonb,
        '{"show_highest_avg":true,"show_grading_key":true}'::jsonb,
        public.fn_ra_build_default_document_schema('CBSE_CLASSIC_GRAPH','#1E3A8A','#0EA5E9','Landscape','A4','{"performance_graph":true,"co_scholastic":true,"include_photo":true,"class_rank":true}'::jsonb),
        'Active', 'PUBLISHED', TRUE
    ),
    (
        p_school_id, 'UNIVERSITY_CBCS_TRANSCRIPT',
        'College & University CBCS Semester Transcript (Credits / SGPA)',
        'Transcript', 'SEMESTER_RESULT', 'PDF', 'Portrait', 'A4',
        'University Seal + Enrollment & Program Header', 'Controller of Examinations & Registrar Sign',
        'UG / PG / Diploma • Colleges, Institutes & Universities', 'HIGHER_ED',
        'Official Higher Education Semester Grade Card featuring Course Code, Credits, Internal + End-Sem breakdown, conditional Grace column, Grade Point, Credit Points, SGPA & CGPA.',
        '{"style_key":"UNIVERSITY_CBCS_TRANSCRIPT","primary_color":"#0F172A","accent_color":"#2563EB","border_style":"transcript_ledger","show_seal":true,"footer_text":"Certified Official Semester Grade Transcript - Choice Based Credit System (CBCS)"}'::jsonb,
        '{"include_logo":true,"include_photo":false,"include_qr":true,"include_grades":true,"include_attendance":false,"include_remarks":false,"include_signature":true,"show_credits_sgpa":true,"co_scholastic":false,"performance_graph":false,"class_rank":false,"show_grace_if_given":true}'::jsonb,
        '{"show_credits":true,"show_highest_avg":false,"show_grading_key":true}'::jsonb,
        public.fn_ra_build_default_document_schema('UNIVERSITY_CBCS_TRANSCRIPT','#0F172A','#2563EB','Portrait','A4','{"show_credits_sgpa":true,"include_photo":false,"class_rank":false}'::jsonb),
        'Active', 'PUBLISHED', FALSE
    )
    ON CONFLICT (school_id, template_code) WHERE template_code IS NOT NULL DO NOTHING;
END;
$$;

COMMIT;
