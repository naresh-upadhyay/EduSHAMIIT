-- Migration 067: Complete Public Website Parity (Zero 404s on sub-routes, Careers sections, Clean Cafeteria gallery)
-- Idempotent migration executed safely against existing seeded institute(s).

BEGIN;

DO $$
DECLARE
  v_inst_id uuid := '11111111-1111-1111-1111-111111111111'::uuid;
  v_careers_id uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.institutes WHERE id = v_inst_id) THEN
    SELECT id INTO v_inst_id FROM public.institutes LIMIT 1;
  END IF;

  IF v_inst_id IS NULL THEN
    RETURN;
  END IF;

  -- 1. Seed Admission Portal & Journey subpage records so /api/v1/public/pages/* never returns 404
  INSERT INTO public.website_pages (institute_id, slug, title, subtitle, page_group, layout_template, workflow_status, is_system_page, published_at, right_rail_config)
  VALUES
    (v_inst_id, 'admissions/apply', 'Online Admission Application', 'Apply for admission for Session 2026–27 in 7 guided steps.', 'admissions', 'standard_subpage', 'published', true, now(), '{}'::jsonb),
    (v_inst_id, 'admissions/apply/success', 'Application Submitted Successfully', 'Thank you for applying. Save your Application Number to track review progress.', 'admissions', 'standard_subpage', 'published', true, now(), '{}'::jsonb),
    (v_inst_id, 'admissions/track', 'Track Application Status', 'Check the real-time status of your admission application.', 'admissions', 'standard_subpage', 'published', true, now(), '{}'::jsonb),
    (v_inst_id, 'admissions/pay', 'Pay Admission Fee', 'Complete the payment to confirm your admission and proceed with enrollment.', 'admissions', 'standard_subpage', 'published', true, now(), '{}'::jsonb),
    (v_inst_id, 'admissions/payment-success', 'Payment Successful', 'Your admission fee payment has been recorded and is under gateway verification.', 'admissions', 'standard_subpage', 'published', true, now(), '{}'::jsonb),
    (v_inst_id, 'careers', 'Careers at Our School', 'Join our team of passionate educators, mentors, and academic leaders.', 'general', 'standard_subpage', 'published', true, now(), jsonb_build_object(
      'cards', jsonb_build_array(
        jsonb_build_object('type', 'checklist', 'title', 'Why Work With Us', 'items', jsonb_build_array(
          'Collaborative faculty culture & mentoring',
          'Continuous professional development workshops',
          'Modern smart classrooms & innovation labs',
          'Competitive compensation & welfare benefits'
        )),
        jsonb_build_object('type', 'help_box', 'title', 'HR & Recruitment Desk', 'subtitle', 'Send your CV and cover letter to our Academic HR Office.', 'cta_label', 'Contact School Office', 'cta_route', '/contact')
      )
    ))
  ON CONFLICT (institute_id, COALESCE(campus_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(slug))
  WHERE deleted_at IS NULL
  DO NOTHING;

  -- 2. Seed all 10 Facilities individual subpage records into website_pages (using facility titles/summaries)
  INSERT INTO public.website_pages (institute_id, slug, title, subtitle, page_group, layout_template, workflow_status, is_system_page, published_at)
  SELECT
    f.institute_id,
    'facilities/' || f.slug,
    COALESCE(NULLIF(f.subtitle, ''), f.title),
    COALESCE(f.summary, ''),
    'facilities',
    'standard_subpage',
    'published',
    true,
    now()
  FROM public.website_facilities f
  WHERE f.institute_id = v_inst_id
    AND f.deleted_at IS NULL
  ON CONFLICT (institute_id, COALESCE(campus_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(slug))
  WHERE deleted_at IS NULL
  DO NOTHING;

  -- 3. Populate Careers dynamic CMS sections if absent
  SELECT id INTO v_careers_id
  FROM public.website_pages
  WHERE institute_id = v_inst_id AND lower(slug) = 'careers' AND deleted_at IS NULL
  LIMIT 1;

  IF v_careers_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.website_page_sections WHERE page_id = v_careers_id
  ) THEN
    INSERT INTO public.website_page_sections (page_id, institute_id, section_type, title, sort_order, config)
    VALUES (
      v_careers_id,
      v_inst_id,
      'generic_grid',
      'Current Openings',
      1,
      jsonb_build_object(
        'subtitle', 'Explore rewarding teaching and academic support opportunities across departments.',
        'cards', jsonb_build_array(
          jsonb_build_object('title', 'PGT Mathematics & Physics', 'body', 'Senior Secondary Wing • M.Sc. with B.Ed. and 3+ years CBSE teaching experience.'),
          jsonb_build_object('title', 'TGT Computer Science & Robotics', 'body', 'Middle & Secondary Wing • B.Tech/MCA with STEM lab mentoring background.'),
          jsonb_build_object('title', 'PRT Primary Educator', 'body', 'Foundational & Preparatory Stages • Enthusiastic child-centered facilitator.'),
          jsonb_build_object('title', 'Student Counsellor & Wellness Lead', 'body', 'Student Support Hub • M.A./M.Sc. in Counselling Psychology.')
        )
      )
    );
  END IF;

  -- 4. Fix Cafeteria gallery URLs so only authentic dining & menu imagery displays
  UPDATE public.website_facilities
  SET gallery_urls = jsonb_build_array(
    '/api/v1/public/media-asset/fac_cafe_hero.png',
    '/api/v1/public/media-asset/fac_cafe_serving.png',
    '/api/v1/public/media-asset/fac_cafe_mon.png',
    '/api/v1/public/media-asset/fac_cafe_tue.png',
    '/api/v1/public/media-asset/fac_cafe_wed.png'
  )
  WHERE slug = 'cafeteria' AND institute_id = v_inst_id;

END $$;

COMMIT;
