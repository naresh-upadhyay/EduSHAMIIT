-- ============================================================================
-- Migration 070: Seed Structured Editable CMS Sections for All 50+ Subpages
-- Ensures EVERY public page (About, Academics, Admissions, Campus Life,
-- Facilities, News & Events, Contact, Career) has editable website_page_sections
-- rows in PostgreSQL so any CMS Page Builder edit reflects 1:1 on public pages.
-- ============================================================================
BEGIN;

-- 1. Register specialized interactive section templates in website_section_templates
INSERT INTO public.website_section_templates
  (section_type, category, display_name, description, default_config, sort_order)
SELECT v.section_type, v.category, v.display_name, v.description, v.default_config, v.sort_order
FROM (VALUES
  ('academic_calendar', 'Institute', 'Academic Calendar & Events', 'Interactive monthly calendar with session year selector, PDF download, and upcoming events list.',
   '{"years": ["2025 – 2026", "2026 – 2027"], "default_year": "2026 – 2027", "download_label": "Download Calendar (PDF)", "download_url": "/api/v1/public/documents/academic-calendar-2025-26.pdf", "key_events_heading": "Key Events in", "description": "Plan your academic year with ease. View important dates for term schedules, examinations and holidays."}'::jsonb, 140),
  ('year_at_glance', 'Institute', 'Year at a Glance Cards', 'Highlight major academic milestones, tests, and term openings.',
   '{"items": []}'::jsonb, 141),
  ('curriculum_framework', 'Institute', 'Curriculum & Affiliation Framework', 'Curriculum overview with affiliation badge and key subject areas.',
   '{"badge_title": "CBSE Affiliated School", "affiliation_no": "Affiliation No.: 2134567", "classes_range": "Classes: I – XII", "areas_heading": "Key Curriculum Areas", "areas_subtitle": "A balanced and comprehensive approach to academic and co-scholastic learning."}'::jsonb, 142),
  ('grade_explorer', 'Institute', 'Grade-wise Learning Explorer', 'Interactive stage selector displaying subjects, objectives, and activities.',
   '{"description": "Our grade-wise learning approach ensures age-appropriate, progressive and holistic development with a balanced focus on academics, co-scholastics and life skills."}'::jsonb, 143),
  ('assessment_overview', 'Institute', 'Assessment & Evaluation Matrix', 'Assessment philosophy cards and structured grade evaluation table.',
   '{"matrix_heading": "Assessment Structure"}'::jsonb, 144),
  ('teaching_methodology', 'Institute', 'Teaching & Pedagogy Showcase', 'Highlight teaching principles, smart tools, and pedagogy initiatives.',
   '{"principles_heading": "Core Teaching Methodology"}'::jsonb, 145),
  ('student_support_grid', 'Institute', 'Student Support & Wellness', 'Counselling, mentorship, remedial coaching, and wellbeing programs.',
   '{"pillar_heading": "Holistic Learner Support"}'::jsonb, 146),
  ('about_overview', 'Institute', 'About Institute & KPIs', 'Split introduction with image, institutional KPIs, and vision/mission.',
   '{"eyebrow": "About Our School", "cta_label": "Explore Our Campus", "cta_route": "/facilities"}'::jsonb, 147),
  ('principal_message_view', 'Institute', 'Principal Message Card', 'Full Principal photograph, qualifications, message body, and vision quote.',
   '{"role_label": "Principal"}'::jsonb, 148),
  ('leadership_team', 'Institute', 'Leadership & Management Grid', 'Showcase governing body, directorate, and department heads.',
   '{"board_heading": "Leadership Team"}'::jsonb, 149),
  ('journey_timeline', 'Institute', 'Institutional Journey & Heritage', 'Milestones timeline, growth indicators, and heritage vision.',
   '{"timeline_heading": "Milestones Over the Years"}'::jsonb, 150),
  ('accreditations_showcase', 'Institute', 'Accreditations & Affiliations', 'Official recognitions, affiliation certificates, and quality badges.',
   '{"badges_heading": "Recognitions & Certifications"}'::jsonb, 151),
  ('policies_directory', 'Institute', 'Policies & Governance Directory', 'Searchable and downloadable institutional policies by category.',
   '{"directory_heading": "School Policies"}'::jsonb, 152),
  ('admission_overview', 'Admissions', 'Admissions Overview & Stages', 'Admission pillars, 5-step process strip, and open classes matrix.',
   '{"session_label": "2026 – 2027", "mode_label": "Online & Offline", "age_label": "As per CBSE guidelines", "docs_label": "Birth Certificate, Report Card, Photos"}'::jsonb, 153),
  ('admission_process', 'Admissions', 'Step-by-Step Admission Process', 'Numbered admission workflow steps and required checklist.',
   '{"cta_label": "Start Online Application", "cta_route": "/admissions/apply"}'::jsonb, 154),
  ('eligibility_criteria', 'Admissions', 'Age & Class Eligibility Table', 'Grade-wise age requirements and academic eligibility rules.',
   '{"session_note": "Age reckoned as on 31st March of the academic year."}'::jsonb, 155),
  ('fee_structure_matrix', 'Admissions', 'Interactive Fee Structure & Schedule', 'Campus/class selectable fee breakdown synced with ERP fee heads.',
   '{"pay_cta_label": "Pay Tuition / Admission Fee Online", "pay_cta_route": "/admissions/pay"}'::jsonb, 156),
  ('important_dates_list', 'Admissions', 'Admission Dates & Deadlines', 'Chronological admission schedule with status indicators.',
   '{"cta_label": "Apply Online Now", "cta_route": "/admissions/apply"}'::jsonb, 157),
  ('downloads_repository', 'Admissions', 'Downloadable Forms & Prospectuses', 'Searchable prospectus, form, and circular PDF repository.',
   '{"filter_enabled": true}'::jsonb, 158),
  ('faq_directory', 'Admissions', 'Searchable FAQs Directory', 'Categorized frequently asked questions with interactive accordion.',
   '{"search_placeholder": "Search admissions, fees, transport questions..."}'::jsonb, 159),
  ('admissions_contact_card', 'Admissions', 'Admissions Helpdesk & Enquiry Form', 'Admissions counsellors contact details and live enquiry submission.',
   '{"form_slug": "admission-enquiry"}'::jsonb, 160),
  ('campus_life_explorer', 'Campus Life', 'Campus Life Highlights & Gallery', 'Activities, sports, clubs, arts, community service, trips, and student life.',
   '{"show_gallery": true}'::jsonb, 161),
  ('facilities_explorer', 'Facilities', 'Facilities Showcase & Specifications', 'Detailed campus infrastructure cards, safety standards, and photo strip.',
   '{"show_gallery": true}'::jsonb, 162),
  ('news_events_explorer', 'Dynamic Content', 'News, Events & Achievements Hub', 'Live filterable feed for school news, upcoming events, and achievements.',
   '{"show_filters": true}'::jsonb, 163),
  ('contact_map_section', 'Conversion', 'Contact Details, Street Map & Form', 'Interactive campus map, contact details, working hours, and enquiry form.',
   '{"form_slug": "contact-enquiry"}'::jsonb, 164)
) AS v(section_type, category, display_name, description, default_config, sort_order)
WHERE NOT EXISTS (
  SELECT 1 FROM public.website_section_templates t WHERE t.section_type = v.section_type
);

-- 2. Stored Procedure to seed editable subpage sections for any institute
CREATE OR REPLACE FUNCTION public.fn_cms_seed_all_page_sections(p_institute_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  v_inst RECORD;
  v_pg RECORD;
  v_cnt INTEGER := 0;
  v_inserted INTEGER := 0;
  v_primary_type TEXT;
  v_primary_cfg JSONB;
  v_sec_exists BOOLEAN;
BEGIN
  FOR v_inst IN
    SELECT id, name FROM public.institutes WHERE deleted_at IS NULL AND (p_institute_id IS NULL OR id = p_institute_id)
  LOOP
    FOR v_pg IN
      SELECT * FROM public.website_pages
      WHERE institute_id = v_inst.id AND deleted_at IS NULL AND slug <> 'home'
    LOOP
      SELECT EXISTS(SELECT 1 FROM public.website_page_sections s WHERE s.page_id = v_pg.id) INTO v_sec_exists;
      IF NOT v_sec_exists THEN
        v_primary_cfg := '{}'::jsonb;
        CASE v_pg.slug
          WHEN 'about' THEN
            v_primary_type := 'about_overview';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object(
              'title', COALESCE(NULLIF(v_pg.metadata->>'intro_title', ''), 'About ' || v_inst.name),
              'body', COALESCE(v_pg.metadata->>'intro_body', v_pg.subtitle),
              'image_url', COALESCE(v_pg.metadata->>'intro_image', '/api/v1/public/media-asset/about_students_globe.png'),
              'timeline_heading', 'Our Journey',
              'timeline_subtitle', 'A legacy of learning, growth and continuous evolution.'
            );
          WHEN 'about/principal-message' THEN
            v_primary_type := 'principal_message_view';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);
          WHEN 'about/leadership' THEN
            v_primary_type := 'leadership_team';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);
          WHEN 'about/journey' THEN
            v_primary_type := 'journey_timeline';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);
          WHEN 'about/accreditations' THEN
            v_primary_type := 'accreditations_showcase';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);
          WHEN 'about/policies' THEN
            v_primary_type := 'policies_directory';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', 'School Policies', 'subtitle', 'Our policies ensure a safe, inclusive, and high-quality learning environment.');

          WHEN 'academics' THEN
            v_primary_type := 'curriculum_framework';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle, 'mode', 'overview');
          WHEN 'academics/programmes' THEN
            v_primary_type := 'curriculum_framework';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object(
              'title', 'Our Curriculum',
              'body', COALESCE(v_pg.metadata->>'curriculum_intro', v_pg.subtitle),
              'badge_title', 'CBSE Affiliated School',
              'affiliation_no', 'Affiliation No.: 2134567',
              'classes_range', 'Classes: I – XII',
              'areas_heading', 'Key Curriculum Areas',
              'areas_subtitle', 'A balanced and comprehensive approach to academic and co-scholastic learning.',
              'mode', 'programmes'
            );
          WHEN 'academics/grades' THEN
            v_primary_type := 'grade_explorer';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object(
              'title', 'Grade-wise Learning',
              'description', 'Our grade-wise learning approach ensures age-appropriate, progressive and holistic development with a balanced focus on academics, co-scholastics and life skills.'
            );
          WHEN 'academics/assessment' THEN
            v_primary_type := 'assessment_overview';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);
          WHEN 'academics/calendar' THEN
            v_primary_type := 'academic_calendar';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object(
              'title', 'Academic Calendar',
              'description', 'Plan your academic year with ease. View important dates for term schedules, examinations and holidays.',
              'years', jsonb_build_array('2025 – 2026', '2026 – 2027'),
              'default_year', '2025 – 2026',
              'download_label', 'Download Calendar (PDF)',
              'download_url', '/api/v1/public/documents/academic-calendar-2025-26.pdf',
              'key_events_heading', 'Key Events in'
            );
          WHEN 'academics/teaching-learning' THEN
            v_primary_type := 'teaching_methodology';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);
          WHEN 'academics/student-support' THEN
            v_primary_type := 'student_support_grid';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);

          WHEN 'admissions' THEN
            v_primary_type := 'admission_overview';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object(
              'title', 'Admission Overview',
              'description', 'We offer admissions from Classes I to XII, welcoming learners who are curious, motivated and ready to grow in a safe, inclusive and future-ready environment.',
              'session_label', '2026 – 2027',
              'mode_label', 'Online & Offline',
              'age_label', 'As per CBSE guidelines',
              'docs_label', 'Birth Certificate, Report Card, Photos'
            );
          WHEN 'admissions/process' THEN
            v_primary_type := 'admission_process';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);
          WHEN 'admissions/eligibility' THEN
            v_primary_type := 'eligibility_criteria';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);
          WHEN 'admissions/fees' THEN
            v_primary_type := 'fee_structure_matrix';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', 'Fee Structure', 'subtitle', v_pg.subtitle, 'pay_cta_label', 'Pay Fee Online', 'pay_cta_route', '/admissions/pay');
          WHEN 'admissions/important-dates' THEN
            v_primary_type := 'important_dates_list';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);
          WHEN 'admissions/downloads' THEN
            v_primary_type := 'downloads_repository';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);
          WHEN 'admissions/faqs' THEN
            v_primary_type := 'faq_directory';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);
          WHEN 'admissions/contact' THEN
            v_primary_type := 'admissions_contact_card';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);

          WHEN 'news-events' THEN
            v_primary_type := 'news_events_explorer';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle);
          WHEN 'contact' THEN
            v_primary_type := 'contact_map_section';
            v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', 'Get in Touch', 'subtitle', v_pg.subtitle, 'form_title', 'Send Us a Message');
          ELSE
            IF v_pg.slug LIKE 'campus-life%' THEN
              v_primary_type := 'campus_life_explorer';
              v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle, 'slug', v_pg.slug);
            ELSIF v_pg.slug LIKE 'facilities%' THEN
              v_primary_type := 'facilities_explorer';
              v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'subtitle', v_pg.subtitle, 'slug', v_pg.slug);
            ELSIF v_pg.slug LIKE 'admissions/%' THEN
              v_primary_type := 'rich_text';
              v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'body', v_pg.subtitle);
            ELSE
              v_primary_type := 'rich_text';
              v_primary_cfg := COALESCE(v_pg.metadata, '{}'::jsonb) || jsonb_build_object('title', v_pg.title, 'body', v_pg.subtitle);
            END IF;
        END CASE;

        INSERT INTO public.website_page_sections
          (institute_id, page_id, section_type, title, config, style_config, sort_order, is_visible)
        VALUES
          (v_inst.id, v_pg.id, v_primary_type, v_pg.title,
           jsonb_build_object('subtitle', COALESCE(v_pg.subtitle, ''), 'section_key', replace(v_pg.slug, '/', '_') || '_primary') || v_primary_cfg,
           '{"width_mode": "full", "padding_y": 0}'::jsonb, 0, TRUE);
        v_inserted := v_inserted + 1;

        -- Add a second dedicated editable section for Academic Calendar Year-at-a-Glance
        IF v_pg.slug = 'academics/calendar' THEN
          INSERT INTO public.website_page_sections
            (institute_id, page_id, section_type, title, config, style_config, sort_order, is_visible)
          VALUES
            (v_inst.id, v_pg.id, 'year_at_glance',
             'Year at a Glance – Major Academic Dates',
             jsonb_build_object(
               'subtitle', 'Key session milestones, periodic tests, and major celebrations.',
               'section_key', 'academics_calendar_yag',
               'items', COALESCE(v_pg.metadata->'year_at_glance', '[]'::jsonb)
             ),
             '{"width_mode": "full", "padding_y": 8}'::jsonb, 1, TRUE);
          v_inserted := v_inserted + 1;
        END IF;
      END IF;
      v_cnt := v_cnt + 1;
    END LOOP;
  END LOOP;

  RETURN jsonb_build_object('success', TRUE, 'pages_checked', v_cnt, 'sections_inserted', v_inserted);
END;
$$;

SELECT public.fn_cms_seed_all_page_sections(NULL);

-- 3. Update fn_cms_save_page_full so right_rail_config, metadata, eyebrow, hero_image_url, subtitle update cleanly
CREATE OR REPLACE FUNCTION public.fn_cms_save_page_full(
    p_institute_id UUID,
    p_page_id UUID,
    p_payload JSONB,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_old RECORD;
    v_ver_num INTEGER;
    v_slug TEXT;
BEGIN
    SELECT * INTO v_old FROM public.website_pages
    WHERE id = p_page_id AND institute_id = p_institute_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Page not found', 'status_code', 404);
    END IF;

    v_slug := COALESCE(NULLIF(LOWER(BTRIM(p_payload->>'slug')), ''), v_old.slug);
    v_slug := REGEXP_REPLACE(v_slug, '^/+|/+$', '', 'g');
    IF v_slug = '' THEN v_slug := v_old.slug; END IF;

    UPDATE public.website_pages
    SET title = COALESCE(NULLIF(BTRIM(p_payload->>'title'), ''), title),
        slug = v_slug,
        subtitle = COALESCE(p_payload->>'subtitle', subtitle),
        eyebrow = COALESCE(p_payload->>'eyebrow', eyebrow),
        hero_image_url = COALESCE(NULLIF(BTRIM(p_payload->>'hero_image_url'), ''), hero_image_url),
        page_group = COALESCE(NULLIF(BTRIM(p_payload->>'page_group'), ''), page_group),
        page_type = COALESCE(NULLIF(BTRIM(p_payload->>'page_type'), ''), page_type),
        campus_id = CASE WHEN p_payload ? 'campus_id' THEN NULLIF(BTRIM(p_payload->>'campus_id'), '')::UUID ELSE campus_id END,
        academic_session = COALESCE(p_payload->>'academic_session', academic_session),
        seo_title = COALESCE(p_payload->>'seo_title', seo_title),
        seo_description = COALESCE(p_payload->>'seo_description', seo_description),
        canonical_url = COALESCE(p_payload->>'canonical_url', canonical_url),
        og_image_url = COALESCE(p_payload->>'og_image_url', og_image_url),
        indexing_enabled = COALESCE((p_payload->>'indexing_enabled')::BOOLEAN, indexing_enabled),
        robots_directive = COALESCE(p_payload->>'robots_directive', robots_directive),
        is_visible = COALESCE((p_payload->>'is_visible')::BOOLEAN, is_visible),
        schedule_publish_at = CASE WHEN p_payload ? 'schedule_publish_at' THEN NULLIF(p_payload->>'schedule_publish_at', '')::TIMESTAMPTZ ELSE schedule_publish_at END,
        workflow_status = COALESCE(NULLIF(BTRIM(p_payload->>'workflow_status'), ''), workflow_status),
        metadata = CASE WHEN jsonb_typeof(p_payload->'metadata') = 'object' THEN p_payload->'metadata' ELSE metadata END,
        right_rail_config = CASE WHEN jsonb_typeof(p_payload->'right_rail_config') = 'object' THEN p_payload->'right_rail_config' ELSE right_rail_config END,
        updated_by = COALESCE(p_actor_id, updated_by),
        updated_at = NOW()
    WHERE id = p_page_id AND institute_id = p_institute_id;

    SELECT COALESCE(MAX(version_number), 0) + 1 INTO v_ver_num FROM public.website_page_versions WHERE page_id = p_page_id;
    INSERT INTO public.website_page_versions (page_id, institute_id, version_number, snapshot, change_note, created_by)
    VALUES (
        p_page_id, p_institute_id, v_ver_num,
        (SELECT jsonb_build_object('page', to_jsonb(p), 'sections', COALESCE((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.sort_order) FROM public.website_page_sections s WHERE s.page_id = p.id), '[]'::jsonb))
         FROM public.website_pages p WHERE p.id = p_page_id),
        COALESCE(NULLIF(p_payload->>'change_note', ''), 'Updated page & SEO settings'),
        p_actor_id
    );

    RETURN jsonb_build_object('success', TRUE, 'data', (SELECT to_jsonb(p) FROM public.website_pages p WHERE p.id = p_page_id));
END;
$$;

COMMIT;
