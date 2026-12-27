-- =============================================================================
-- Migration 066: Idempotent Complete Public Website Seed for Default Institute
-- Populates all 65-screen structures, images, navigation, pages, sections,
-- right-rail configs, leadership, timeline, accreditations, policies, academics,
-- facilities, campus life, galleries, events, news, fees, FAQs, downloads &
-- sample admission tracking application dynamically in PostgreSQL.
-- =============================================================================

BEGIN;

DO $$
DECLARE
    v_inst UUID := '11111111-1111-1111-1111-111111111111'::uuid;
    v_exists BOOLEAN;
    v_header_id UUID;
    v_about_id UUID;
    v_acad_id UUID;
    v_adm_id UUID;
    v_life_id UUID;
    v_fac_id UUID;
    v_home_id UUID;
    v_app_id UUID;
    v_offer_id UUID;
    v_alb1 UUID; v_alb2 UUID; v_alb3 UUID; v_alb4 UUID; v_alb5 UUID; v_alb6 UUID;
BEGIN
    SELECT EXISTS(SELECT 1 FROM public.institutes WHERE id = v_inst AND deleted_at IS NULL) INTO v_exists;
    IF NOT v_exists THEN
        RAISE NOTICE 'Default institute % not found; skipping 066 seed.', v_inst;
        RETURN;
    END IF;

    -- -------------------------------------------------------------------------
    -- 1. Theme, Branding, Contact, Hours, Social & Map Config
    -- -------------------------------------------------------------------------
    INSERT INTO public.website_themes (
        institute_id, campus_id, theme_name, primary_color, primary_dark_color,
        secondary_color, accent_color, surface_color, muted_bg_color,
        font_heading, font_body, border_radius_px, utility_bar_enabled,
        portal_login_links, header_cta_label, header_cta_route,
        brand_name, tagline, logo_url, favicon_url, subpage_banner_image_url,
        contact_address, contact_phone, contact_email, admissions_phone, admissions_email,
        working_hours, social_links, map_config, footer_layout, is_published
    ) VALUES (
        v_inst, NULL, 'Institutional Blue', '#1D63DC', '#0B3A82',
        '#2563EB', '#F59E0B', '#FFFFFF', '#F4F7FC',
        'Plus Jakarta Sans', 'Inter', 14, TRUE,
        '[
            {"label": "Parent Login", "route": "/login?role=parent", "icon": "family_restroom"},
            {"label": "Student Login", "route": "/login?role=student", "icon": "school"},
            {"label": "Staff Login", "route": "/login?role=teacher", "icon": "badge"}
        ]'::jsonb,
        'Apply Now', '/admissions/apply',
        'Greenwood Public School', 'Learn • Grow • Lead',
        '/api/v1/public/media-asset/brand_crest_logo.png',
        '/api/v1/public/media-asset/brand_crest_logo.png',
        '/api/v1/public/media-asset/subpage_hero_campus.png',
        'Sector 12, Noida, UP - 201301', '+91 120 456 7890', 'info@greenwoodschool.edu.in',
        '+91 120 456 7890', 'admissions@greenwoodschool.edu.in',
        '[
            {"day": "Monday – Friday", "hours": "08:00 AM – 04:30 PM", "is_closed": false},
            {"day": "Saturday", "hours": "09:00 AM – 01:00 PM", "is_closed": false},
            {"day": "Sunday & Holidays", "hours": "Closed", "is_closed": true}
        ]'::jsonb,
        '[
            {"platform": "youtube", "label": "YouTube", "url": "https://youtube.com"},
            {"platform": "facebook", "label": "Facebook", "url": "https://facebook.com"},
            {"platform": "instagram", "label": "Instagram", "url": "https://instagram.com"},
            {"platform": "linkedin", "label": "LinkedIn", "url": "https://linkedin.com"},
            {"platform": "x", "label": "X", "url": "https://x.com"}
        ]'::jsonb,
        '{
            "lat": 28.5961,
            "lng": 77.3389,
            "title": "Greenwood Public School",
            "subtitle": "Sector 12, Noida – 201301",
            "full_address": "Greenwood Public School, Sector 12, Noida, Uttar Pradesh – 201301, India",
            "landmark": "Near Sector 12 Metro Station (Approx. 1 km)",
            "preview_image": "/api/v1/public/media-asset/campus_map_preview.png",
            "directions_url": "https://maps.google.com/?q=Sector+12+Noida+201301"
        }'::jsonb,
        '{"copyright": "© 2026 Greenwood Public School. All rights reserved.", "affiliation": "CBSE Affiliated • Affiliation No. 2134567"}'::jsonb,
        TRUE
    )
    ON CONFLICT (institute_id) WHERE campus_id IS NULL DO UPDATE SET
        primary_color = EXCLUDED.primary_color,
        primary_dark_color = EXCLUDED.primary_dark_color,
        brand_name = EXCLUDED.brand_name,
        tagline = EXCLUDED.tagline,
        logo_url = EXCLUDED.logo_url,
        favicon_url = EXCLUDED.favicon_url,
        subpage_banner_image_url = EXCLUDED.subpage_banner_image_url,
        contact_address = EXCLUDED.contact_address,
        contact_phone = EXCLUDED.contact_phone,
        contact_email = EXCLUDED.contact_email,
        admissions_phone = EXCLUDED.admissions_phone,
        admissions_email = EXCLUDED.admissions_email,
        working_hours = EXCLUDED.working_hours,
        social_links = EXCLUDED.social_links,
        map_config = EXCLUDED.map_config,
        footer_layout = EXCLUDED.footer_layout,
        updated_at = NOW();

    -- -------------------------------------------------------------------------
    -- 2. Navigation Menus & Hierarchical Items (Exact Design Match)
    -- -------------------------------------------------------------------------
    SELECT id INTO v_header_id
    FROM public.website_navigation_menus
    WHERE institute_id = v_inst AND campus_id IS NULL AND menu_key = 'header'
    LIMIT 1;

    IF v_header_id IS NULL THEN
        INSERT INTO public.website_navigation_menus (institute_id, menu_key, title)
        VALUES (v_inst, 'header', 'Main Navigation')
        RETURNING id INTO v_header_id;
    END IF;

    DELETE FROM public.website_navigation_items WHERE menu_id = v_header_id;

    INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
    VALUES (v_inst, v_header_id, 'Home', '/', 1);

    INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
    VALUES (v_inst, v_header_id, 'About Us', '/about', 2) RETURNING id INTO v_about_id;
    INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, target_url, sort_order) VALUES
        (v_inst, v_header_id, v_about_id, 'About the School', 'info_outline', '/about', 1),
        (v_inst, v_header_id, v_about_id, 'Principal''s Message', 'record_voice_over', '/about/principal-message', 2),
        (v_inst, v_header_id, v_about_id, 'Leadership & Management', 'groups', '/about/leadership', 3),
        (v_inst, v_header_id, v_about_id, 'Our Journey', 'timeline', '/about/journey', 4),
        (v_inst, v_header_id, v_about_id, 'Accreditations & Affiliations', 'verified', '/about/accreditations', 5),
        (v_inst, v_header_id, v_about_id, 'Policies', 'policy', '/about/policies', 6);

    INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
    VALUES (v_inst, v_header_id, 'Academics', '/academics', 3) RETURNING id INTO v_acad_id;
    INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, target_url, sort_order) VALUES
        (v_inst, v_header_id, v_acad_id, 'Academic Overview', 'menu_book', '/academics', 1),
        (v_inst, v_header_id, v_acad_id, 'Curriculum & Programmes', 'auto_stories', '/academics/programmes', 2),
        (v_inst, v_header_id, v_acad_id, 'Grade-wise Learning', 'stairs', '/academics/grades', 3),
        (v_inst, v_header_id, v_acad_id, 'Assessment & Evaluation', 'assessment', '/academics/assessment', 4),
        (v_inst, v_header_id, v_acad_id, 'Academic Calendar', 'calendar_month', '/academics/calendar', 5),
        (v_inst, v_header_id, v_acad_id, 'Teaching & Learning', 'co_present', '/academics/teaching-learning', 6),
        (v_inst, v_header_id, v_acad_id, 'Student Support', 'support_agent', '/academics/student-support', 7);

    INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
    VALUES (v_inst, v_header_id, 'Admissions', '/admissions', 4) RETURNING id INTO v_adm_id;
    INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, target_url, sort_order) VALUES
        (v_inst, v_header_id, v_adm_id, 'Admission Overview', 'how_to_reg', '/admissions', 1),
        (v_inst, v_header_id, v_adm_id, 'Admission Process', 'route', '/admissions/process', 2),
        (v_inst, v_header_id, v_adm_id, 'Eligibility Criteria', 'checklist', '/admissions/eligibility', 3),
        (v_inst, v_header_id, v_adm_id, 'Fee Structure', 'account_balance_wallet', '/admissions/fees', 4),
        (v_inst, v_header_id, v_adm_id, 'Important Dates', 'event_available', '/admissions/important-dates', 5),
        (v_inst, v_header_id, v_adm_id, 'Download Forms', 'download', '/admissions/downloads', 6),
        (v_inst, v_header_id, v_adm_id, 'FAQs', 'help_outline', '/admissions/faqs', 7),
        (v_inst, v_header_id, v_adm_id, 'Apply Online', 'edit_document', '/admissions/apply', 8),
        (v_inst, v_header_id, v_adm_id, 'Track Application', 'track_changes', '/admissions/track', 9),
        (v_inst, v_header_id, v_adm_id, 'Contact Admissions', 'call', '/admissions/contact', 10);

    INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
    VALUES (v_inst, v_header_id, 'Campus Life', '/campus-life', 5) RETURNING id INTO v_life_id;
    INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, target_url, sort_order) VALUES
        (v_inst, v_header_id, v_life_id, 'Campus Life Overview', 'celebration', '/campus-life', 1),
        (v_inst, v_header_id, v_life_id, 'Co-curricular Activities', 'palette', '/campus-life/co-curricular', 2),
        (v_inst, v_header_id, v_life_id, 'Sports & Fitness', 'sports_soccer', '/campus-life/sports', 3),
        (v_inst, v_header_id, v_life_id, 'Clubs & Societies', 'diversity_3', '/campus-life/clubs', 4),
        (v_inst, v_header_id, v_life_id, 'Arts & Culture', 'theater_comedy', '/campus-life/arts-culture', 5),
        (v_inst, v_header_id, v_life_id, 'Community Service', 'volunteer_activism', '/campus-life/community-service', 6),
        (v_inst, v_header_id, v_life_id, 'Educational Trips', 'directions_walk', '/campus-life/trips', 7),
        (v_inst, v_header_id, v_life_id, 'Events & Celebrations', 'event', '/campus-life/events', 8),
        (v_inst, v_header_id, v_life_id, 'Campus Gallery', 'photo_library', '/campus-life/gallery', 9),
        (v_inst, v_header_id, v_life_id, 'Student Life', 'sentiment_satisfied', '/campus-life/student-life', 10);

    INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order)
    VALUES (v_inst, v_header_id, 'Facilities', '/facilities', 6) RETURNING id INTO v_fac_id;
    INSERT INTO public.website_navigation_items (institute_id, menu_id, parent_id, label, icon_name, target_url, sort_order) VALUES
        (v_inst, v_header_id, v_fac_id, 'Facilities Overview', 'domain', '/facilities', 1),
        (v_inst, v_header_id, v_fac_id, 'Classrooms', 'cast_for_education', '/facilities/classrooms', 2),
        (v_inst, v_header_id, v_fac_id, 'Laboratories', 'science', '/facilities/laboratories', 3),
        (v_inst, v_header_id, v_fac_id, 'Library', 'local_library', '/facilities/library', 4),
        (v_inst, v_header_id, v_fac_id, 'Sports Facilities', 'fitness_center', '/facilities/sports', 5),
        (v_inst, v_header_id, v_fac_id, 'Arts & Culture Spaces', 'music_note', '/facilities/arts-spaces', 6),
        (v_inst, v_header_id, v_fac_id, 'Technology & ICT', 'computer', '/facilities/technology', 7),
        (v_inst, v_header_id, v_fac_id, 'Health & Safety', 'health_and_safety', '/facilities/health-safety', 8),
        (v_inst, v_header_id, v_fac_id, 'Transport', 'directions_bus', '/facilities/transport', 9),
        (v_inst, v_header_id, v_fac_id, 'Cafeteria', 'restaurant', '/facilities/cafeteria', 10),
        (v_inst, v_header_id, v_fac_id, 'Campus & Security', 'shield', '/facilities/campus-security', 11);

    INSERT INTO public.website_navigation_items (institute_id, menu_id, label, target_url, sort_order) VALUES
        (v_inst, v_header_id, 'News & Events', '/news-events', 7),
        (v_inst, v_header_id, 'Contact', '/contact', 8);

    -- -------------------------------------------------------------------------
    -- 3. Homepage & Exact Sections (Greenwood Public School Homepage.png)
    -- -------------------------------------------------------------------------
    DELETE FROM public.website_page_sections WHERE institute_id = v_inst;
    DELETE FROM public.website_pages WHERE institute_id = v_inst;

    INSERT INTO public.website_pages (
        institute_id, slug, title, subtitle, page_group, layout_template,
        hero_image_url, is_homepage, is_system_page, workflow_status, published_at
    ) VALUES (
        v_inst, 'home', 'Greenwood Public School — Home',
        'A Premier School for Holistic Education', 'home', 'homepage',
        '/api/v1/public/media-asset/home_hero_students.png',
        TRUE, TRUE, 'published', NOW()
    ) RETURNING id INTO v_home_id;

    INSERT INTO public.website_page_sections (institute_id, page_id, section_type, title, sort_order, config) VALUES
        (v_inst, v_home_id, 'split_hero', 'Hero Banner', 1, '{
            "slides": [
                {
                    "eyebrow": "A Premier School for Holistic Education",
                    "headline": "Nurturing Young Minds\nfor a Brighter Tomorrow",
                    "subtitle": "A leading academic institution committed to excellence in education, character building and overall development of every learner.",
                    "primary_cta_label": "Apply for Admission",
                    "primary_cta_route": "/admissions/apply",
                    "secondary_cta_label": "Explore Our School",
                    "secondary_cta_route": "/about",
                    "image_url": "/api/v1/public/media-asset/home_hero_students.png"
                },
                {
                    "eyebrow": "CBSE Affiliated • Classes Pre-Nursery to XII",
                    "headline": "Future-Ready Classrooms\n& Experiential STEM",
                    "subtitle": "Smart classrooms, Atal Tinkering Lab, sports complexes and caring educators empowering every student to thrive.",
                    "primary_cta_label": "Explore Academics",
                    "primary_cta_route": "/academics",
                    "secondary_cta_label": "Campus Facilities",
                    "secondary_cta_route": "/facilities",
                    "image_url": "/api/v1/public/media-asset/home_about_campus.png"
                },
                {
                    "eyebrow": "25+ Years of Educational Excellence",
                    "headline": "Vibrant Campus Life,\nSports & Performing Arts",
                    "subtitle": "Over 10 student-led clubs, competitive athletics, cultural festivals and community outreach initiatives.",
                    "primary_cta_label": "Explore Campus Life",
                    "primary_cta_route": "/campus-life",
                    "secondary_cta_label": "View Gallery",
                    "secondary_cta_route": "/campus-life/gallery",
                    "image_url": "/api/v1/public/media-asset/life_hero_students.png"
                },
                {
                    "eyebrow": "Admissions Open for Session 2026–27",
                    "headline": "Seamless 7-Step\nOnline Admission Portal",
                    "subtitle": "Complete your application digitally, upload documents securely and track review milestones in real time.",
                    "primary_cta_label": "Start Application",
                    "primary_cta_route": "/admissions/apply",
                    "secondary_cta_label": "Track Application",
                    "secondary_cta_route": "/admissions/track",
                    "image_url": "/api/v1/public/media-asset/acad_overview_students.png"
                }
            ],
            "highlights": [
                {"icon": "menu_book", "title": "Quality\nEducation"},
                {"icon": "groups", "title": "Experienced\nFaculty"},
                {"icon": "domain", "title": "Modern\nInfrastructure"},
                {"icon": "star", "title": "Holistic\nDevelopment"}
            ]
        }'::jsonb),
        (v_inst, v_home_id, 'quick_strip', 'Quick Access Strip', 2, '{
            "items": [
                {"title": "Admissions Open", "subtitle": "Session 2026–27", "cta": "Apply Now", "icon": "event_available", "route": "/admissions/apply", "tint": "#DCEAFE", "icon_bg": "#1D63DC", "icon_fg": "#FFFFFF"},
                {"title": "Academic Excellence", "subtitle": "CBSE Curriculum", "cta": "Learn More", "icon": "school", "route": "/academics", "tint": "#FFFFFF", "icon_bg": "#EFF6FF", "icon_fg": "#1D63DC"},
                {"title": "Awards & Recognition", "subtitle": "National & State Level", "cta": "View Awards", "icon": "emoji_events", "route": "/about/accreditations", "tint": "#FFFFFF", "icon_bg": "#FEF3C7", "icon_fg": "#D97706"},
                {"title": "Our Community", "subtitle": "Students • Parents • Alumni", "cta": "Join Our Community", "icon": "groups", "route": "/campus-life", "tint": "#FFFFFF", "icon_bg": "#EFF6FF", "icon_fg": "#1D63DC"}
            ]
        }'::jsonb),
        (v_inst, v_home_id, 'image_text', 'About Our School', 3, '{
            "eyebrow": "About Our School",
            "title": "A Legacy of Excellence\nin Education",
            "body": "Greenwood Public School is a reputed co-educational institution dedicated to academic excellence, values and all-round development of students in a safe, inclusive and future-ready environment.",
            "bullets": [
                "CBSE Affiliated & Recognized",
                "Holistic & Value-Based Education",
                "Safe and Secure Campus",
                "Focus on Innovation & Life Skills"
            ],
            "cta_label": "Know More About Us",
            "cta_route": "/about",
            "image_url": "/api/v1/public/media-asset/home_about_campus.png",
            "stats": [
                {"value": "25+", "label": "Years of Excellence", "icon": "domain"},
                {"value": "3,500+", "label": "Students", "icon": "groups"},
                {"value": "200+", "label": "Qualified Faculty", "icon": "school"},
                {"value": "10+", "label": "Acres Green Campus", "icon": "park"}
            ]
        }'::jsonb),
        (v_inst, v_home_id, 'programme_cards', 'Comprehensive Learning for Every Stage', 4, '{
            "eyebrow": "Academics",
            "title": "Comprehensive Learning for Every Stage",
            "subtitle": "A structured and future-ready curriculum that inspires curiosity, creativity and critical thinking."
        }'::jsonb),
        (v_inst, v_home_id, 'event_cards', 'Upcoming Events', 5, '{"title": "Upcoming Events", "subtitle": "Highlights from our academic, cultural and sports calendar."}'::jsonb),
        (v_inst, v_home_id, 'news_cards', 'Latest News & Notices', 6, '{"title": "Latest News & Highlights", "subtitle": "Recent achievements, campus initiatives and announcements."}'::jsonb),
        (v_inst, v_home_id, 'gallery_grid', 'Campus Gallery', 7, '{"title": "Campus Gallery Highlights", "subtitle": "Explore learning, arts, sports and student moments at Greenwood."}'::jsonb),
        (v_inst, v_home_id, 'testimonial_slider', 'Student & Parent Voices', 8, '{"title": "Voices of Greenwood", "subtitle": "Reflections from our students, parents and educators."}'::jsonb),
        (v_inst, v_home_id, 'cta_banner', 'Admissions CTA', 9, '{
            "title": "Admissions Open for Academic Session 2026–27",
            "subtitle": "Apply online in 7 guided steps, upload documents securely and track your admission status anytime.",
            "primary_label": "Apply Online Now",
            "primary_route": "/admissions/apply"
        }'::jsonb);

    -- -------------------------------------------------------------------------
    -- 4. All Subpage Metadata + Contextual Right Rail Configs (Exact Screenshots)
    -- -------------------------------------------------------------------------
    INSERT INTO public.website_pages (
        institute_id, slug, title, subtitle, page_group, layout_template,
        hero_image_url, hero_icon, eyebrow, is_system_page, workflow_status, published_at, right_rail_config, metadata
    ) VALUES
    -- ABOUT PAGES
    (v_inst, 'about', 'About Us', 'Know more about Greenwood Public School, our vision, mission, values and journey.', 'about', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'info_outline', 'About Our School', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "principal_preview", "title": "Principal''s Message", "name": "Ms. Ritu Sharma", "role": "Principal", "image_url": "/api/v1/public/media-asset/principal_ritu_sharma.png", "quote": "At Greenwood, we believe education is not just about academic achievement, but about nurturing kind, curious and resilient individuals who can make a positive difference in the world.", "cta_label": "Read Full Message", "cta_route": "/about/principal-message"},
                {"type": "campus_media", "title": "Our Campus", "cta_label": "View Campus Gallery", "cta_route": "/campus-life/gallery", "main_image": "/api/v1/public/media-asset/home_about_campus.png", "thumbs": ["/api/v1/public/media-asset/fac_card_library.png", "/api/v1/public/media-asset/fac_card_sports.png", "/api/v1/public/media-asset/fac_classroom_kindergarten.png"]}
            ]
        }'::jsonb,
        '{
            "intro_title": "About Greenwood Public School",
            "intro_body": "Greenwood Public School is a premier co-educational institution in Noida, committed to providing a holistic, value-based and future-ready education. We nurture curiosity, creativity and character, empowering every learner to grow into a confident, compassionate and responsible global citizen.",
            "intro_image": "/api/v1/public/media-asset/about_students_globe.png",
            "secondary_image": "/api/v1/public/media-asset/about_classroom_girl.png",
            "kpis": [
                {"value": "25+", "label": "Years of Excellence", "icon": "school", "color": "#1D63DC"},
                {"value": "2,500+", "label": "Students", "icon": "groups", "color": "#10B981"},
                {"value": "150+", "label": "Qualified Faculty", "icon": "co_present", "color": "#2563EB"},
                {"value": "1", "label": "Vibrant Campus", "icon": "domain", "color": "#4F46E5"}
            ],
            "vision": "To be a center of excellence in education that inspires lifelong learning, responsible citizenship and a commitment to a better society.",
            "mission": [
                "Provide a safe, inclusive and stimulating learning environment.",
                "Foster academic excellence, critical thinking and creativity.",
                "Instill strong values, empathy and social responsibility.",
                "Enable holistic development through diverse opportunities."
            ],
            "values": ["Excellence", "Integrity", "Respect", "Inclusion", "Responsibility"],
            "why_choose": [
                {"title": "Academic Excellence", "desc": "A rigorous and future-ready curriculum for all-round growth.", "icon": "menu_book"},
                {"title": "Holistic Development", "desc": "Balanced focus on academics, sports, arts and life skills.", "icon": "groups"},
                {"title": "Modern Infrastructure", "desc": "Well-equipped classrooms, labs, library and sports facilities.", "icon": "computer"},
                {"title": "Values-Based Education", "desc": "Nurturing empathy, discipline and social responsibility.", "icon": "volunteer_activism"}
            ]
        }'::jsonb
    ),
    (v_inst, 'about/principal-message', 'Message from Principal', 'A personal message from our Principal to students, parents and the school community.', 'about', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'record_voice_over', 'Leadership', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "quote_box", "quote": "At Greenwood, we believe in nurturing kind, curious and resilient individuals who can make a positive difference in the world."},
                {"type": "checklist", "title": "Focus Areas at Greenwood", "icon": "track_changes", "items": ["Academic Excellence", "Character and Value Education", "Holistic Development", "Innovation and 21st Century Skills", "A Safe and Inclusive Campus"]}
            ]
        }'::jsonb, '{}'::jsonb
    ),
    (v_inst, 'about/leadership', 'Leadership & Management', 'A dedicated team of visionary leaders guiding Greenwood towards academic excellence and holistic development.', 'about', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'groups', 'Governance', TRUE, 'published', NOW(),
        '{"cards": []}'::jsonb,
        '{
            "governance_philosophy": "We follow a transparent, accountable and collaborative governance model that upholds the school''s vision, ensures the highest standards of education and works in the best interest of our students.",
            "leadership_philosophy": [
                {"title": "Student-Centric Approach", "icon": "track_changes"},
                {"title": "Integrity and Transparency", "icon": "eco"},
                {"title": "Collaborative Decision-Making", "icon": "groups"},
                {"title": "Continuous Improvement", "icon": "trending_up"}
            ]
        }'::jsonb
    ),
    (v_inst, 'about/journey', 'Our Journey', 'A timeline of our growth, milestones and enduring commitment to quality education.', 'about', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'timeline', 'Milestones', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "stats_list", "title": "Our Growth in Numbers", "icon": "bar_chart", "items": [
                    {"value": "25+", "label": "Years of Excellence", "icon": "groups", "color": "#1D63DC"},
                    {"value": "1,248+", "label": "Students", "icon": "school", "color": "#2563EB"},
                    {"value": "80+", "label": "Qualified Teachers", "icon": "co_present", "color": "#0EA5E9"},
                    {"value": "1", "label": "Vibrant Campus", "icon": "domain", "color": "#4F46E5"},
                    {"value": "96.2%", "label": "Pass Percentage (Last Session)", "icon": "emoji_events", "color": "#D97706"}
                ]}
            ]
        }'::jsonb,
        '{
            "intro_title": "The Greenwood Journey",
            "intro_body": "From a modest beginning to a leading educational institution in Noida, Greenwood Public School has grown through a steadfast commitment to academic excellence, innovation and holistic development. Here are the key milestones in our journey.",
            "then_image": "/api/v1/public/media-asset/journey_2000_sepia.png",
            "then_label": "2000 – Our First Campus",
            "now_image": "/api/v1/public/media-asset/journey_2025_modern.png",
            "now_label": "2025 – Our Campus Today"
        }'::jsonb
    ),
    (v_inst, 'about/accreditations', 'Accreditations & Affiliations', 'Recognitions and affiliations that uphold our commitment to quality, standards and continuous improvement in education.', 'about', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'verified', 'Recognitions', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Our Commitment", "icon": "verified_user", "items": ["Adherence to national education standards", "Continuous quality improvement", "Safe and inclusive learning environment", "Transparent and accountable practices"]},
                {"type": "downloads_box", "title": "Documents", "icon": "description", "items": [
                    {"label": "CBSE Affiliation Certificate (PDF)", "url": "/api/v1/public/documents/cbse-affiliation.pdf"},
                    {"label": "Other Recognitions (PDF)", "url": "/api/v1/public/documents/recognitions.pdf"}
                ]}
            ]
        }'::jsonb,
        '{"intro": "Greenwood Public School is recognized and affiliated with reputed national and regional bodies, ensuring that we follow the highest standards of education, safety and institutional governance."}'::jsonb
    ),
    (v_inst, 'about/policies', 'Our Policies', 'Key policies and guidelines that govern the functioning of Greenwood Public School.', 'about', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'policy', 'Governance', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Policy Highlights", "icon": "description", "items": ["Clear and transparent guidelines", "Aligned with education standards and regulations", "Regularly reviewed and updated", "Available for students, parents and staff"]},
                {"type": "downloads_box", "title": "Quick Downloads", "icon": "download", "items": [
                    {"label": "All Policies (Compendium) – PDF", "url": "/api/v1/public/documents/all-policies.pdf"},
                    {"label": "Student Handbook – PDF", "url": "/api/v1/public/documents/student-handbook.pdf"},
                    {"label": "Parent Handbook – PDF", "url": "/api/v1/public/documents/parent-handbook.pdf"},
                    {"label": "Code of Conduct – PDF", "url": "/api/v1/public/documents/code-of-conduct.pdf"}
                ]},
                {"type": "note_box", "title": "Important Note", "tone": "amber", "items": ["All policies are periodically reviewed and updated as per applicable regulations and best practices.", "For the latest and detailed versions, please download the respective policy documents."]},
                {"type": "help_box", "title": "Need Help?", "subtitle": "For any questions regarding our policies, please contact the Admissions / School Office."}
            ]
        }'::jsonb, '{}'::jsonb
    ),
    -- ACADEMICS PAGES
    (v_inst, 'academics', 'Academics', 'A comprehensive and future-ready academic programme for holistic development and lifelong learning.', 'academics', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'menu_book', 'Academics', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Key Features", "icon": "track_changes", "items": ["CBSE-aligned curriculum", "Concept-based and competency-driven learning", "Integration of technology in classrooms", "Focus on life skills and value education", "Co-curricular and enrichment programmes", "Personalized academic support"]},
                {"type": "links_box", "title": "Quick Links", "icon": "link", "items": [
                    {"label": "Academic Calendar", "route": "/academics/calendar", "icon": "calendar_month"},
                    {"label": "Syllabus (Class-wise)", "route": "/academics/grades", "icon": "description"},
                    {"label": "Academic Resources", "route": "/academics/teaching-learning", "icon": "menu_book"}
                ]},
                {"type": "help_box", "title": "Need More Information?", "subtitle": "For curriculum details, subject offerings or academic support, please contact the school office.", "email": "academics@greenwoodschool.edu.in"}
            ]
        }'::jsonb,
        '{
            "intro_title": "Academic Overview",
            "intro_body": "At Greenwood Public School, we offer a well-structured, learner-centered and future-ready academic programme that builds strong foundations, critical thinking, creativity and life skills. Our curriculum blends academic excellence with value education, sports, arts and real-world learning to nurture confident, responsible and global citizens.",
            "intro_image": "/api/v1/public/media-asset/acad_overview_students.png",
            "highlights": [
                {"title": "Consistent\nAcademic Excellence", "icon": "emoji_events", "color": "#D97706"},
                {"title": "Modern &\nInnovative Teaching", "icon": "computer", "color": "#2563EB"},
                {"title": "Experienced &\nQualified Faculty", "icon": "groups", "color": "#1D63DC"},
                {"title": "Holistic\nDevelopment", "icon": "eco", "color": "#10B981"},
                {"title": "Career & Higher\nEducation Guidance", "icon": "track_changes", "color": "#4F46E5"}
            ]
        }'::jsonb
    ),
    (v_inst, 'academics/programmes', 'Curriculum & Programmes', 'A well-structured, CBSE-aligned curriculum with diverse learning programmes to ensure academic excellence and holistic development.', 'academics', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'auto_stories', 'Academics', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "links_box", "title": "Our Programmes", "icon": "track_changes", "items": [
                    {"label": "STEM Programme", "route": "/facilities/laboratories", "icon": "science"},
                    {"label": "Arts & Performing Arts", "route": "/campus-life/arts-culture", "icon": "music_note"},
                    {"label": "Sports & Physical Education", "route": "/campus-life/sports", "icon": "sports_soccer"},
                    {"label": "Life Skills & Value Education", "route": "/academics/student-support", "icon": "eco"},
                    {"label": "Career Readiness Programme", "route": "/academics/student-support", "icon": "school"},
                    {"label": "Leadership & Citizenship", "route": "/campus-life/clubs", "icon": "groups"}
                ]},
                {"type": "streams_box", "title": "Subject Offerings (Senior Secondary)", "subtitle": "A wide choice of subjects to help students pursue their interests and career goals.", "streams": [
                    {"name": "Science Stream", "subjects": "Physics, Chemistry, Mathematics, Biology, Computer Science", "icon": "science", "tint": "#EFF6FF", "color": "#2563EB"},
                    {"name": "Commerce Stream", "subjects": "Accountancy, Business Studies, Economics, Mathematics, Applied Mathematics", "icon": "bar_chart", "tint": "#FFFBEB", "color": "#D97706"},
                    {"name": "Humanities Stream", "subjects": "History, Political Science, Geography, Psychology, Sociology, Economics", "icon": "groups", "tint": "#F5F3FF", "color": "#7C3AED"}
                ]}
            ]
        }'::jsonb,
        '{
            "curriculum_intro": "Greenwood Public School follows the curriculum prescribed by the Central Board of Secondary Education (CBSE), New Delhi. The curriculum provides a strong academic foundation while encouraging critical thinking, creativity, problem-solving and life skills.",
            "cbse_logo": "/api/v1/public/media-asset/logo_cbse.png",
            "curriculum_areas": [
                {"key": "scholastic", "label": "Scholastic", "icon": "menu_book", "title": "Scholastic Programme", "desc": "A strong academic programme focusing on core subjects, conceptual clarity and higher-order thinking skills.", "image": "/api/v1/public/media-asset/acad_curriculum_scholastic.png", "bullets": ["CBSE-prescribed curriculum and syllabi", "Subject enrichment and application-based learning", "Project work, research and real-world connections", "Preparation for board examinations and higher studies"]},
                {"key": "co_scholastic", "label": "Co-scholastic", "icon": "palette", "title": "Co-scholastic Programme", "desc": "Structured enrichment across visual arts, performing arts, robotics, debate and physical education.", "image": "/api/v1/public/media-asset/acad_action_dance.png", "bullets": ["Visual & Performing Arts integration", "Clubs, societies & inter-house competitions", "Sports, athletics & yoga fitness", "Community outreach & eco-initiatives"]},
                {"key": "life_skills", "label": "Life Skills", "icon": "eco", "title": "Life Skills Programme", "desc": "Building emotional intelligence, communication, collaboration and financial/digital literacy.", "image": "/api/v1/public/media-asset/acad_support_wellbeing.png", "bullets": ["Effective communication & empathy", "Critical thinking & decision making", "Teamwork & leadership workshops", "Digital citizenship & cyber safety"]},
                {"key": "value_ed", "label": "Value Education", "icon": "favorite", "title": "Value Education", "desc": "Cultivating integrity, respect, inclusivity and civic responsibility in everyday school life.", "image": "/api/v1/public/media-asset/service_teaching_kids.png", "bullets": ["Morning assemblies & character reflections", "Respect for cultural diversity & heritage", "Service learning & environmental stewardship", "Ethical conduct & peer mentoring"]},
                {"key": "experiential", "label": "Experiential Learning", "icon": "science", "title": "Experiential Learning", "desc": "Hands-on STEM labs, field visits, project-based inquiry and interdisciplinary explorations.", "image": "/api/v1/public/media-asset/acad_action_robotics.png", "bullets": ["Atal Tinkering & Robotics workshops", "Educational field trips & heritage walks", "Model UN, science exhibitions & fairs", "Cross-curricular research projects"]}
            ]
        }'::jsonb
    ),
    (v_inst, 'academics/grades', 'Grade-wise Learning', 'A stage-wise learning journey designed for the intellectual, social, emotional and physical growth of every learner.', 'academics', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'stairs', 'Academics', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "subject_matrix", "title": "Grade-wise Subjects", "rows": [
                    {"subject": "English", "primary": true, "middle": true, "secondary": true, "senior": true},
                    {"subject": "Hindi", "primary": true, "middle": true, "secondary": true, "senior": true},
                    {"subject": "Mathematics", "primary": true, "middle": true, "secondary": true, "senior": true},
                    {"subject": "Science", "primary": true, "middle": true, "secondary": true, "senior": true},
                    {"subject": "Social Science", "primary": true, "middle": true, "secondary": true, "senior": true},
                    {"subject": "Computer Science", "primary": true, "middle": true, "secondary": true, "senior": true},
                    {"subject": "Sanskrit", "primary": true, "middle": true, "secondary": true, "senior": "Optional"},
                    {"subject": "Additional/Opt. Subjects", "primary": false, "middle": true, "secondary": true, "senior": true}
                ]},
                {"type": "downloads_box", "title": "Downloads & Resources", "icon": "download", "items": [
                    {"label": "Primary Curriculum Outline (PDF)", "url": "/api/v1/public/documents/primary-curriculum.pdf"},
                    {"label": "Subject-wise Learning Objectives (PDF)", "url": "/api/v1/public/documents/learning-objectives.pdf"},
                    {"label": "Sample Learning Activities (PDF)", "url": "/api/v1/public/documents/sample-activities.pdf"}
                ]}
            ]
        }'::jsonb, '{}'::jsonb
    ),
    (v_inst, 'academics/assessment', 'Assessment & Evaluation', 'A comprehensive and continuous assessment system that measures learning, tracks progress and supports overall student development.', 'academics', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'assessment', 'Academics', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Key Highlights", "icon": "verified", "items": ["Aligned with CBSE guidelines", "Blend of formative and summative assessments", "Subject enrichment and project-based learning", "Regular progress tracking and reporting", "Focus on application, critical thinking and real-world skills"]},
                {"type": "donut_chart", "title": "Assessment Components (Typical Weightage)", "center_label": "Overall\nEvaluation", "items": [
                    {"label": "Term-end Assessment – 60%", "pct": 60, "color": "#2563EB"},
                    {"label": "Periodic Tests – 20%", "pct": 20, "color": "#8B5CF6"},
                    {"label": "Projects / Practical – 10%", "pct": 10, "color": "#10B981"},
                    {"label": "Subject Enrichment – 10%", "pct": 10, "color": "#F59E0B"}
                ]},
                {"type": "downloads_box", "title": "Downloads & Resources", "icon": "download", "items": [
                    {"label": "Assessment & Evaluation Policy (PDF)", "url": "/api/v1/public/documents/assessment-policy.pdf"},
                    {"label": "Grade-wise Assessment Plan (PDF)", "url": "/api/v1/public/documents/assessment-plan.pdf"},
                    {"label": "Report Card Sample (PDF)", "url": "/api/v1/public/documents/report-card-sample.pdf"},
                    {"label": "CBSE Assessment Guidelines (PDF)", "url": "/api/v1/public/documents/cbse-assessment.pdf"}
                ]}
            ]
        }'::jsonb,
        '{
            "intro_body": "Our assessment and evaluation framework is student-centric, fair and comprehensive, designed to monitor learning, provide meaningful feedback and promote continuous improvement.",
            "intro_image": "/api/v1/public/media-asset/acad_assessment_girl.png",
            "approach": [
                {"title": "Continuous Assessment", "desc": "Ongoing and regular assessment of learning throughout the year.", "icon": "sync", "tint": "#EFF6FF", "color": "#2563EB"},
                {"title": "Comprehensive Evaluation", "desc": "Covers academic, co-scholastic and life skills development.", "icon": "bar_chart", "tint": "#ECFDF5", "color": "#10B981"},
                {"title": "Constructive Feedback", "desc": "Timely and meaningful feedback to help students improve.", "icon": "groups", "tint": "#F5F3FF", "color": "#7C3AED"},
                {"title": "Holistic Growth", "desc": "Focus on knowledge, skills, attitude, values and application.", "icon": "eco", "tint": "#FFFBEB", "color": "#D97706"}
            ],
            "structure": [
                {"grade_group": "Classes I – V\n(Primary)", "pattern": "Continuous and comprehensive evaluation (CCE)", "components": ["Formative Assessment", "Summative Assessment", "Portfolio"], "tint": "#EFF6FF"},
                {"grade_group": "Classes VI – VIII\n(Middle)", "pattern": "Periodic and term-based assessment", "components": ["Periodic Tests", "Half Yearly", "Annual Exam", "Projects"], "tint": "#ECFDF5"},
                {"grade_group": "Classes IX – X\n(Secondary)", "pattern": "CBSE board pattern with internal assessment", "components": ["Periodic Tests", "Subject Enrichment", "Internal Assessment", "Board Exam"], "tint": "#F5F3FF"},
                {"grade_group": "Classes XI – XII\n(Senior Secondary)", "pattern": "CBSE board pattern with continuous evaluation", "components": ["Unit Tests", "Practical / Project", "Internal Assessment", "Board Exam"], "tint": "#FFFBEB"}
            ]
        }'::jsonb
    ),
    (v_inst, 'academics/calendar', 'Academic Calendar', 'A year at a glance — key academic dates, examinations, holidays and important school events.', 'academics', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'calendar_month', 'Academics', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "downloads_box", "title": "Quick Downloads", "icon": "download", "items": [
                    {"label": "Academic Calendar 2025 – 2026 (PDF)", "url": "/api/v1/public/documents/academic-calendar.pdf"},
                    {"label": "Examination Schedule (PDF)", "url": "/api/v1/public/documents/exam-schedule.pdf"},
                    {"label": "Holiday List (PDF)", "url": "/api/v1/public/documents/holiday-list.pdf"},
                    {"label": "Activity Calendar (PDF)", "url": "/api/v1/public/documents/activity-calendar.pdf"}
                ]},
                {"type": "legend_box", "title": "Calendar Legend", "items": [
                    {"label": "Examination", "color": "#1D63DC"},
                    {"label": "School Event / Activity", "color": "#8B5CF6"},
                    {"label": "Holiday", "color": "#10B981"},
                    {"label": "Term Start / End", "color": "#F59E0B"},
                    {"label": "Important Date / Deadline", "color": "#EF4444"}
                ]},
                {"type": "note_box", "title": "Please Note", "tone": "amber", "items": [
                    "Dates are tentative and may be subject to change as per CBSE guidelines or other administrative requirements.",
                    "Any updates will be communicated through the school website and parent portal.",
                    "For the detailed month-wise plan, please download the academic calendar."
                ]}
            ]
        }'::jsonb,
        '{
            "year_at_glance": [
                {"date": "Apr 01, 2025", "title": "Academic Session Begins", "icon": "flag", "color": "#10B981"},
                {"date": "Jul 21 – Jul 28, 2025", "title": "Periodic Test – I", "icon": "layers", "color": "#2563EB"},
                {"date": "Oct 13 – Oct 20, 2025", "title": "Half Yearly Examination", "icon": "emoji_events", "color": "#D97706"},
                {"date": "Jan 12 – Jan 19, 2026", "title": "Periodic Test – II", "icon": "layers", "color": "#2563EB"},
                {"date": "Mar 15 – Mar 31, 2026", "title": "Annual Examination", "icon": "flag", "color": "#EF4444"}
            ]
        }'::jsonb
    ),
    (v_inst, 'academics/teaching-learning', 'Teaching & Learning', 'Innovative, inclusive and learner-centered practices that make learning meaningful, engaging and future-ready.', 'academics', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'co_present', 'Academics', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Key Focus Areas", "icon": "track_changes", "items": ["Conceptual understanding over rote learning", "Skill development and application", "Integration of academics with real-life contexts", "Use of technology for enhanced learning", "Inclusive and supportive classrooms", "Continuous professional development of teachers"]},
                {"type": "links_box", "title": "Resources & Initiatives", "icon": "layers", "items": [
                    {"label": "Digital Learning Resources", "route": "/facilities/technology", "icon": "computer"},
                    {"label": "Innovation & Atal Tinkering Lab", "route": "/facilities/laboratories", "icon": "science"},
                    {"label": "Reading & Library Programmes", "route": "/facilities/library", "icon": "local_library"},
                    {"label": "Experiential Learning Projects", "route": "/campus-life/trips", "icon": "menu_book"},
                    {"label": "Teacher Development Programmes", "route": "/about/leadership", "icon": "co_present"}
                ]},
                {"type": "video_card", "title": "In the Classroom", "thumb": "/api/v1/public/media-asset/acad_classroom_video_thumb.png", "caption": "A glimpse of our engaging and interactive classroom practices."}
            ]
        }'::jsonb,
        '{
            "intro_title": "Our Teaching & Learning Approach",
            "intro_body": "We adopt a learner-centered, competency-based and experiential approach that nurtures curiosity, critical thinking, creativity and real-world application of knowledge.",
            "intro_image": "/api/v1/public/media-asset/acad_teaching_teacher.png"
        }'::jsonb
    ),
    (v_inst, 'academics/student-support', 'Student Support', 'A caring, inclusive and empowering support system that nurtures the academic, emotional, social and overall well-being of every student.', 'academics', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'support_agent', 'Academics', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Our Commitment", "icon": "verified", "items": ["Every child''s safety and well-being", "A supportive and inclusive learning environment", "Early identification and timely intervention", "Collaboration with parents and specialists", "Developing confidence, resilience and life skills"]},
                {"type": "downloads_box", "title": "Useful Resources", "icon": "description", "items": [
                    {"label": "Student Well-being Policy (PDF)", "url": "/api/v1/public/documents/wellbeing-policy.pdf"},
                    {"label": "Inclusion & SEN Policy (PDF)", "url": "/api/v1/public/documents/sen-policy.pdf"},
                    {"label": "Child Protection Policy (PDF)", "url": "/api/v1/public/documents/child-protection.pdf"},
                    {"label": "Counselling & Mental Health Resources (PDF)", "url": "/api/v1/public/documents/counselling-resources.pdf"}
                ]},
                {"type": "help_box", "title": "Need Support?", "subtitle": "For academic, counselling or other student support, please reach out to us.", "email": "student.support@greenwoodschool.edu.in"}
            ]
        }'::jsonb,
        '{
            "intro_title": "Our Student Support System",
            "intro_body": "We provide a comprehensive support system to ensure that every student feels safe, valued, included and equipped to learn, grow and excel in all areas of life.",
            "intro_image": "/api/v1/public/media-asset/acad_support_counselor.png"
        }'::jsonb
    ),
    -- ADMISSIONS PAGES
    (v_inst, 'admissions', 'Admissions', 'Join Greenwood Public School — a nurturing environment that fosters academic excellence, character and holistic development.', 'admissions', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'how_to_reg', 'Admissions', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "apply_cta", "title": "Apply for Admission", "subtitle": "Start your child''s learning journey with us. Submit the online application in a few simple steps."},
                {"type": "important_dates"},
                {"type": "downloads_box", "title": "Quick Downloads", "icon": "download", "items": [
                    {"label": "Admission Prospectus (PDF)", "url": "/api/v1/public/documents/admission-prospectus.pdf"},
                    {"label": "Application Form (PDF)", "url": "/api/v1/public/documents/application-form.pdf"},
                    {"label": "Required Documents Checklist (PDF)", "url": "/api/v1/public/documents/documents-checklist.pdf"}
                ]}
            ]
        }'::jsonb, '{}'::jsonb
    ),
    (v_inst, 'admissions/process', 'Admission Process', 'A simple, transparent and structured admission process to ensure a smooth and hassle-free experience for parents.', 'admissions', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'route', 'Admissions', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Who Can Apply?", "icon": "groups", "items": ["Students seeking admission to Classes I – XII", "Age and eligibility as per CBSE guidelines", "New admissions and transfers (subject to seat availability)"]},
                {"type": "checklist", "title": "Documents Required", "icon": "description", "items": ["Birth Certificate (for age verification)", "Previous School Report Card (last 2 years)", "Transfer Certificate (for Class II and above)", "Aadhaar Card (student and parent)", "Two recent passport-size photographs", "Any other document as per school requirements"]},
                {"type": "note_box", "title": "Important Note", "tone": "amber", "items": ["Admission is subject to seat availability.", "Submission of the application does not guarantee admission.", "Incomplete applications may not be considered.", "The school reserves the right to modify the admission process, dates or criteria as per applicable guidelines."]}
            ]
        }'::jsonb, '{}'::jsonb
    ),
    (v_inst, 'admissions/eligibility', 'Eligibility Criteria', 'Class-wise age criteria and other eligibility requirements for admission to Greenwood Public School.', 'admissions', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'checklist', 'Admissions', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Key Eligibility Points", "icon": "track_changes", "items": ["Age is calculated as on 31 March of the academic year.", "Eligibility is as per CBSE guidelines and may be updated from time to time.", "Admission to Class XI is subject to stream choice and minimum subject requirements.", "For transfer admissions, a Transfer Certificate (TC) from the previous school is mandatory."]},
                {"type": "age_ref_box", "title": "Age Reference (as on 31 Mar 2026)", "items": [{"class": "Class I", "age": "≥ 6 years"}, {"class": "Class VI", "age": "≥ 11 years"}, {"class": "Class IX", "age": "≥ 14 years"}]},
                {"type": "note_box", "title": "Please Note", "tone": "amber", "items": ["The above age criteria are indicative and in line with CBSE norms.", "The school reserves the right to verify documents and determine final eligibility.", "Meeting the eligibility criteria does not guarantee admission, which is subject to seat availability and successful completion of the admission process."]},
                {"type": "dual_cta_buttons"}
            ]
        }'::jsonb, '{}'::jsonb
    ),
    (v_inst, 'admissions/fees', 'Fee Structure', 'A transparent and comprehensive fee structure for the academic session 2025 – 2026.', 'admissions', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'account_balance_wallet', 'Admissions', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Fee Components", "icon": "layers", "items": ["Admission Fee – One-time, payable at the time of admission.", "Annual Charges – Includes academic resources, activities, examinations and school services.", "Tuition Fee – Payable quarterly (4 quarters in an academic year)."]},
                {"type": "payment_schedule_box", "title": "Payment Schedule", "rows": [
                    {"quarter": "Q1", "period": "Apr – Jun", "due": "By 10 Apr 2025"},
                    {"quarter": "Q2", "period": "Jul – Sep", "due": "By 10 Jul 2025"},
                    {"quarter": "Q3", "period": "Oct – Dec", "due": "By 10 Oct 2025"},
                    {"quarter": "Q4", "period": "Jan – Mar", "due": "By 10 Jan 2026"}
                ]},
                {"type": "note_box", "title": "Important Notes", "tone": "amber", "items": ["The above fees are indicative and applicable for the academic session 2025 – 2026.", "Fees once paid are non-refundable, except as per the school''s refund policy.", "The school reserves the right to revise the fee structure, with prior notice.", "Additional charges may apply for optional programmes (e.g., transport, meals, uniforms, special activities), if opted."]}
            ]
        }'::jsonb, '{}'::jsonb
    ),
    (v_inst, 'admissions/important-dates', 'Important Dates', 'Stay updated with key admission dates, application timelines, interactions and result announcements.', 'admissions', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'event_available', 'Admissions', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "mini_calendar", "title": "Calendar View", "month": "March 2025"},
                {"type": "downloads_box", "title": "Quick Downloads", "icon": "download", "items": [
                    {"label": "Admission Calendar 2025 – 2026 (PDF)", "url": "/api/v1/public/documents/admission-calendar.pdf"},
                    {"label": "Important Dates (PDF)", "url": "/api/v1/public/documents/important-dates.pdf"}
                ]},
                {"type": "note_box", "title": "Please Note", "tone": "amber", "items": ["The above dates are for the academic session 2025 – 2026 and are subject to change.", "Any changes will be updated on this page.", "Parents are advised to check the website regularly for the latest updates.", "Completion of the admission process within the given timelines is recommended to secure a seat."]}
            ]
        }'::jsonb, '{}'::jsonb
    ),
    (v_inst, 'admissions/downloads', 'Download Forms', 'Access and download all admission-related forms and documents for the academic session 2025 – 2026.', 'admissions', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'download', 'Admissions', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "numbered_steps", "title": "How to Use These Forms", "items": ["Download the required form (PDF/DOC).", "Print and fill in the details accurately.", "Attach the necessary documents as per the checklist.", "Submit the form online (if available) or at the school admission office."]},
                {"type": "note_box", "title": "Important Information", "tone": "amber", "items": ["Use only the latest forms for the academic session 2025 – 2026.", "Ensure all details are filled correctly and legibly.", "Incomplete forms may not be processed.", "For any assistance, please contact the Admissions Office."]},
                {"type": "help_box", "title": "Need Help?", "subtitle": "Contact the Admissions Office for any queries related to forms and documents.", "email": "admissions@greenwoodschool.edu.in"}
            ]
        }'::jsonb, '{}'::jsonb
    ),
    (v_inst, 'admissions/faqs', 'Admissions FAQs', 'Find answers to commonly asked questions about admissions at Greenwood Public School.', 'admissions', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'help_outline', 'Admissions', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "popular_questions", "title": "Popular Questions", "items": [
                    "What is the last date to apply?",
                    "Is there any entrance test?",
                    "Are there any concessions or scholarships?",
                    "Can I apply for more than one child?",
                    "Is the fee refundable?"
                ]},
                {"type": "help_box", "title": "Still Have a Question?", "subtitle": "Our Admissions Team is here to help you.", "email": "admissions@greenwoodschool.edu.in", "show_buttons": true},
                {"type": "links_box", "title": "Useful Links", "icon": "bookmark", "items": [
                    {"label": "Admission Process", "route": "/admissions/process", "icon": "route"},
                    {"label": "Fee Structure", "route": "/admissions/fees", "icon": "account_balance_wallet"},
                    {"label": "Important Dates", "route": "/admissions/important-dates", "icon": "event_available"},
                    {"label": "Download Forms", "route": "/admissions/downloads", "icon": "download"}
                ]}
            ]
        }'::jsonb, '{}'::jsonb
    ),
    (v_inst, 'admissions/contact', 'Contact Admissions', 'Get in touch with our Admissions Team for inquiries, guidance and support throughout the admission process.', 'admissions', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'call', 'Admissions', TRUE, 'published', NOW(),
        '{"cards": []}'::jsonb, '{}'::jsonb
    ),
    -- CAMPUS LIFE PAGES
    (v_inst, 'campus-life', 'Campus Life', 'A vibrant, inclusive and engaging campus experience that goes beyond academics to nurture well-rounded individuals.', 'campus_life', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'celebration', 'Campus Life', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "The Greenwood Experience", "icon": "star", "items": ["Holistic development beyond academics", "Wide range of co-curricular and sports opportunities", "Safe, inclusive and student-friendly campus", "Focus on leadership, teamwork and life skills", "A culture of creativity, respect and belonging"]},
                {"type": "mini_grid", "title": "Facilities at a Glance", "icon": "domain", "items": [
                    {"label": "Library", "icon": "local_library", "route": "/facilities/library"},
                    {"label": "Sports Complex", "icon": "sports_soccer", "route": "/facilities/sports"},
                    {"label": "Art & Music Studios", "icon": "music_note", "route": "/facilities/arts-spaces"},
                    {"label": "Activity Halls", "icon": "groups", "route": "/campus-life/co-curricular"},
                    {"label": "Open Green Spaces", "icon": "park", "route": "/facilities/campus-security"},
                    {"label": "Cafeteria", "icon": "restaurant", "route": "/facilities/cafeteria"}
                ]},
                {"type": "upcoming_events", "title": "Upcoming Events"}
            ]
        }'::jsonb,
        '{"intro_title": "Life at Greenwood", "intro_body": "At Greenwood Public School, campus life is a perfect blend of learning, exploration, creativity and personal growth. We provide diverse opportunities for students to discover their interests, develop new skills and build lasting friendships.", "intro_image": "/api/v1/public/media-asset/life_hero_students.png"}'::jsonb
    ),
    (v_inst, 'campus-life/co-curricular', 'Co-curricular Activities', 'Diverse opportunities for students to explore their talents, build new skills and develop confidence beyond the classroom.', 'campus_life', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'palette', 'Campus Life', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Key Benefits", "icon": "track_changes", "items": ["Discover and develop individual talents", "Build confidence and communication skills", "Encourage creativity and innovation", "Foster teamwork and collaboration", "Provide platforms to showcase achievements"]},
                {"type": "upcoming_events", "title": "Upcoming Co-curricular Events"},
                {"type": "achievements_box", "title": "Achievements & Recognition"}
            ]
        }'::jsonb,
        '{"intro_title": "Co-curricular Activities at Greenwood", "intro_body": "Our co-curricular programmes complement academic learning by fostering creativity, critical thinking, collaboration and confidence in every learner."}'::jsonb
    ),
    (v_inst, 'campus-life/sports', 'Sports & Fitness', 'A dynamic sports culture that promotes physical fitness, discipline, teamwork and a healthy, active lifestyle.', 'campus_life', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'sports_soccer', 'Campus Life', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Our Focus", "icon": "groups", "items": ["Physical fitness and overall well-being", "Discipline, perseverance and resilience", "Teamwork and sportsmanship", "Talent identification and skill development", "Participation in inter-house and inter-school events"]},
                {"type": "image_grid_box", "title": "Sports Facilities", "items": [
                    {"label": "Football Ground", "image": "/api/v1/public/media-asset/sports_fac_football.png"},
                    {"label": "Cricket Ground", "image": "/api/v1/public/media-asset/sports_fac_cricket.png"},
                    {"label": "Basketball Court", "image": "/api/v1/public/media-asset/sports_fac_basketball.png"},
                    {"label": "Badminton Courts", "image": "/api/v1/public/media-asset/sports_fac_badminton.png"},
                    {"label": "Swimming Pool", "image": "/api/v1/public/media-asset/sports_fac_pool.png"},
                    {"label": "Indoor Sports Hall", "image": "/api/v1/public/media-asset/sports_fac_indoor.png"}
                ]},
                {"type": "upcoming_events", "title": "Upcoming Sports Events"},
                {"type": "achievements_box", "title": "Recent Achievements"}
            ]
        }'::jsonb,
        '{"intro_title": "Sports & Fitness at Greenwood", "intro_body": "We believe in the all-round development of our students, and sports and fitness play a vital role in building healthy, confident and resilient individuals. Our comprehensive sports programme offers a wide range of indoor and outdoor sports, with opportunities for training, competition and personal growth.", "intro_image": "/api/v1/public/media-asset/sports_hero_basketball.png"}'::jsonb
    ),
    (v_inst, 'campus-life/clubs', 'Clubs & Societies', 'Student-led clubs and societies that nurture interests, leadership, innovation and a spirit of collaboration.', 'campus_life', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'diversity_3', 'Campus Life', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Key Outcomes", "icon": "star", "items": ["Discover and nurture individual interests", "Build leadership and organisational skills", "Encourage creativity and innovation", "Promote teamwork and peer learning", "Create real-world learning experiences"]},
                {"type": "upcoming_events", "title": "Upcoming Club Activities"},
                {"type": "achievements_box", "title": "Club Achievements"}
            ]
        }'::jsonb,
        '{"intro_title": "Clubs & Societies at Greenwood", "intro_body": "Our clubs and societies give students a platform to pursue their passions, explore new areas of interest, develop leadership skills and work together on meaningful projects."}'::jsonb
    ),
    (v_inst, 'campus-life/arts-culture', 'Arts & Culture', 'A vibrant platform for students to explore, create and celebrate diverse art forms, culture and heritage.', 'campus_life', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'theater_comedy', 'Campus Life', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Key Benefits", "icon": "star", "items": ["Nurture creativity and self-expression", "Build confidence and stage presence", "Develop aesthetic and cultural appreciation", "Encourage collaboration and teamwork", "Celebrate diversity and India''s cultural heritage"]},
                {"type": "upcoming_events", "title": "Upcoming Arts & Cultural Events"},
                {"type": "achievements_box", "title": "Achievements & Recognitions"}
            ]
        }'::jsonb,
        '{"intro_title": "Arts & Culture at Greenwood", "intro_body": "We provide a rich and inclusive environment for students to discover and develop their creative talents, appreciate different art forms, and celebrate India''s diverse cultural heritage.", "intro_image": "/api/v1/public/media-asset/arts_hero_dancer.png", "featured_event": {"title": "Annual Cultural Fest 2026", "date": "Apr 11, 2026", "time": "10:00 AM – 04:00 PM", "venue": "Auditorium"}}'::jsonb
    ),
    (v_inst, 'campus-life/community-service', 'Community Service', 'Inspiring students to be responsible, compassionate and active contributors to a better and more inclusive society.', 'campus_life', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'volunteer_activism', 'Campus Life', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Impact & Outcomes", "icon": "track_changes", "items": ["Build empathy, responsibility and leadership", "Create positive social and environmental impact", "Foster a spirit of service and volunteerism", "Develop problem-solving and teamwork skills", "Encourage active and informed citizenship"]},
                {"type": "upcoming_events", "title": "Upcoming Community Service Activities"},
                {"type": "achievements_box", "title": "Recognition & Highlights"}
            ]
        }'::jsonb,
        '{"intro_title": "Community Service at Greenwood", "intro_body": "Our community service programmes encourage students to understand social responsibilities, show empathy, and take meaningful action to create a positive impact in the community.", "intro_image": "/api/v1/public/media-asset/service_hero_donation.png"}'::jsonb
    ),
    (v_inst, 'campus-life/trips', 'Educational Trips', 'Experiential learning beyond the classroom through carefully planned educational visits and field trips.', 'campus_life', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'directions_walk', 'Campus Life', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Key Learning Outcomes", "icon": "track_changes", "items": ["Apply classroom learning in real-world settings", "Develop curiosity, critical thinking and observation skills", "Build independence, adaptability and teamwork", "Gain exposure to diverse cultures, places and people", "Foster respect for heritage, environment and society"]},
                {"type": "upcoming_events", "title": "Upcoming Educational Trips"},
                {"type": "past_reports_box", "title": "Past Trip Highlights", "items": [
                    {"title": "Space & Astronomy Experience", "desc": "An exciting learning visit to the Planetarium, where students explored the wonders of space.", "image": "/api/v1/public/media-asset/trips_night_planetarium.png"},
                    {"title": "Heritage & History Tour", "desc": "A guided visit to a historic monument that brought India''s rich heritage to life.", "image": "/api/v1/public/media-asset/trips_hero_redfort.png"}
                ]}
            ]
        }'::jsonb,
        '{"intro_title": "Educational Trips at Greenwood", "intro_body": "Our educational trips provide hands-on learning experiences that connect classroom knowledge with real-world exposure, broaden perspectives and foster curiosity, independence and teamwork.", "intro_image": "/api/v1/public/media-asset/trips_hero_redfort.png"}'::jsonb
    ),
    (v_inst, 'campus-life/events', 'Events & Celebrations', 'A year-round calendar of academic, cultural, sports and national events that bring our school community together.', 'campus_life', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'event', 'Campus Life', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Highlights", "icon": "star", "items": ["Showcase of student talent and creativity", "Encourage participation and leadership", "Promote cultural diversity and inclusivity", "Build school spirit and a sense of belonging", "Celebrate important national and social occasions"]},
                {"type": "upcoming_events", "title": "Upcoming Events"},
                {"type": "past_reports_box", "title": "Recent Event Reports", "items": [
                    {"title": "Annual Day 2025", "desc": "A grand celebration of talent, creativity and achievement.", "image": "/api/v1/public/media-asset/arts_troupe_dance.png"},
                    {"title": "Republic Day Celebration", "desc": "A proud tribute to our nation with inspiring performances by students.", "image": "/api/v1/public/media-asset/events_republic_day.png"}
                ]}
            ]
        }'::jsonb,
        '{"intro_title": "Events & Celebrations at Greenwood", "intro_body": "Our events and celebrations create a vibrant and inclusive school environment, offering opportunities for learning, talent showcase, teamwork and a sense of community.", "intro_image": "/api/v1/public/media-asset/events_hero_speech.png"}'::jsonb
    ),
    (v_inst, 'campus-life/gallery', 'Campus Gallery', 'A glimpse into the vibrant life at Greenwood — our students, activities, events and everyday moments on campus.', 'campus_life', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'photo_library', 'Campus Life', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "video_card", "title": "Video Highlights", "thumb": "/api/v1/public/media-asset/life_hero_students.png", "duration": "03:24", "heading": "Life at Greenwood – Campus Highlights", "caption": "A short film showcasing learning, activities, events and the everyday spirit of our school.", "cta_label": "Watch More Videos"},
                {"type": "glance_grid", "title": "Gallery at a Glance", "items": [
                    {"value": "1,080+", "label": "Photos", "icon": "photo_library", "tint": "#F5F3FF", "color": "#7C3AED"},
                    {"value": "75+", "label": "Videos", "icon": "play_circle", "tint": "#ECFDF5", "color": "#10B981"},
                    {"value": "25+", "label": "Event Galleries", "icon": "event", "tint": "#EFF6FF", "color": "#2563EB"},
                    {"value": "18", "label": "Activity Categories", "icon": "groups", "tint": "#FFFBEB", "color": "#D97706"}
                ]}
            ]
        }'::jsonb,
        '{"intro_title": "Campus Gallery", "intro_body": "Explore photo and video galleries capturing the activities, events, achievements and memorable experiences at Greenwood."}'::jsonb
    ),
    (v_inst, 'campus-life/student-life', 'Student Life', 'A balanced and enriching school experience that nurtures learning, well-being, friendships and personal growth.', 'campus_life', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'sentiment_satisfied', 'Campus Life', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "What Students Gain", "icon": "bar_chart", "items": ["Confidence and self-discipline", "Teamwork and collaboration", "Communication and leadership skills", "A sense of responsibility and empathy", "A healthy, active and happy lifestyle", "Life skills for future success"]},
                {"type": "student_voices"},
                {"type": "quote_box", "tone": "amber", "quote": "At Greenwood, student life is about learning beyond books, living with purpose and becoming the best version of ourselves."}
            ]
        }'::jsonb,
        '{"intro_title": "Student Life at Greenwood", "intro_body": "Life at Greenwood is much more than academics. It''s a supportive, inclusive and inspiring community where students learn, explore their interests, build lasting friendships and grow into confident, responsible and compassionate individuals.", "intro_image": "/api/v1/public/media-asset/life_hero_students.png"}'::jsonb
    ),
    -- FACILITIES PAGES
    (v_inst, 'facilities', 'Facilities', 'A safe, modern and well-equipped campus that provides the best environment for learning, exploration and overall development.', 'facilities', 'subpage_3col',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'domain', 'Facilities', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "checklist", "title": "Our Infrastructure Highlights", "icon": "track_changes", "items": ["Modern and spacious campus", "Safe and secure environment (CCTV & access control)", "Inclusive and student-friendly design", "Technology-enabled learning spaces", "Facilities for academics, sports, arts and well-being", "Regular maintenance and high hygiene standards"]},
                {"type": "video_card", "title": "Virtual Campus Tour", "thumb": "/api/v1/public/media-asset/home_about_campus.png", "caption": "Explore our campus and facilities through a virtual tour.", "cta_label": "Take a Virtual Tour"},
                {"type": "glance_grid", "title": "Campus at a Glance", "items": [
                    {"value": "10+", "label": "Acre Campus", "icon": "domain", "tint": "#F5F3FF", "color": "#7C3AED"},
                    {"value": "60+", "label": "Classrooms", "icon": "cast_for_education", "tint": "#ECFDF5", "color": "#10B981"},
                    {"value": "15+", "label": "Labs & Learning Spaces", "icon": "science", "tint": "#EFF6FF", "color": "#2563EB"},
                    {"value": "10+", "label": "Sports Facilities", "icon": "emoji_events", "tint": "#FFFBEB", "color": "#D97706"}
                ]}
            ]
        }'::jsonb,
        '{"intro_title": "World-Class Facilities at Greenwood", "intro_body": "Our thoughtfully designed facilities create a safe, inclusive and stimulating environment that supports academic excellence, creativity, physical fitness and holistic growth."}'::jsonb
    ),
    -- NEWS & EVENTS + CONTACT PAGES
    (v_inst, 'news-events', 'News & Events', 'Stay updated with the latest happenings, achievements, announcements and upcoming events at Greenwood Public School.', 'news', 'subpage_2col_right',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'newspaper', 'Updates', TRUE, 'published', NOW(),
        '{
            "cards": [
                {"type": "mini_calendar", "title": "Events Calendar", "month": "March 2026"},
                {"type": "links_box", "title": "Quick Links", "icon": "link", "items": [
                    {"label": "Event Calendar", "route": "/academics/calendar", "icon": "calendar_month"},
                    {"label": "Photo Gallery", "route": "/campus-life/gallery", "icon": "photo_library"},
                    {"label": "Video Gallery", "route": "/campus-life/gallery", "icon": "play_circle_outline"},
                    {"label": "Circulars & Notices", "route": "/about/policies", "icon": "description"},
                    {"label": "Achievements", "route": "/campus-life/co-curricular", "icon": "emoji_events"}
                ]}
            ]
        }'::jsonb, '{}'::jsonb
    ),
    (v_inst, 'contact', 'Contact Us', 'We are here to help. Reach out to us for admissions, academic information, campus visits or any other queries.', 'contact', 'contact_custom',
        '/api/v1/public/media-asset/subpage_hero_campus.png', 'call', 'Contact', TRUE, 'published', NOW(),
        '{}'::jsonb, '{}'::jsonb
    )
    ON CONFLICT DO NOTHING;

    -- -------------------------------------------------------------------------
    -- 5. Content Items (Principal, Leadership, SMC, Timeline, Accreditations,
    --    Policies, Important Dates, Downloads, FAQs, News, Announcements,
    --    Achievements, Testimonials, Teaching, Student Support)
    -- -------------------------------------------------------------------------
    DELETE FROM public.website_content_items WHERE institute_id = v_inst;

    -- Principal Message
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, subtitle, author_name, summary, body_md, image_url, is_featured, sort_order, metadata
    ) VALUES (
        v_inst, 'principal_message', 'Leadership', 'Message from the Principal', 'Principal', 'Ms. Ritu Sharma',
        'At Greenwood, we believe in nurturing kind, curious and resilient individuals who can make a positive difference in the world.',
        E'**Dear Students, Parents and Members of the Greenwood Family,**\n\nIt gives me immense pleasure to welcome you to Greenwood Public School, a vibrant learning community where every child is encouraged to dream, explore and excel. At Greenwood, we believe that education is not merely the acquisition of knowledge, but the holistic development of a child''s mind, character and spirit.\n\nOur focus is on creating a safe, inclusive and stimulating environment that nurtures curiosity, creativity, critical thinking and a lifelong love for learning. We strive to empower our students with the skills, values and confidence they need to navigate the opportunities and challenges of a rapidly changing world.\n\nI deeply value the trust that parents place in us and look forward to working together to provide our children with meaningful learning experiences, strong moral foundations and the motivation to become responsible, compassionate and successful individuals.\n\nLet us continue this enriching journey together as we shape bright futures and contribute to a better society.\n\n**Warm regards,**',
        '/api/v1/public/media-asset/principal_ritu_sharma.png', TRUE, 1,
        '{"signature_url": "/api/v1/public/media-asset/principal_signature.png", "quote": "At Greenwood, we believe in nurturing kind, curious and resilient individuals who can make a positive difference in the world."}'::jsonb
    );

    -- Leadership (Top Trio + Senior Leadership + School Management Committee)
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, subtitle, summary, image_url, is_featured, sort_order, metadata
    ) VALUES
        (v_inst, 'leadership', 'leadership', 'Mr. Rajiv Mehta', 'Chairman', 'A visionary leader committed to quality education, innovation and the overall development of young learners.', '/api/v1/public/media-asset/leader_rajiv_mehta.png', TRUE, 1, '{"group": "our_leadership"}'::jsonb),
        (v_inst, 'leadership', 'leadership', 'Ms. Ritu Sharma', 'Principal', 'Leading the school with a focus on academic excellence, values and holistic growth of every student.', '/api/v1/public/media-asset/leader_ritu_sharma.png', TRUE, 2, '{"group": "our_leadership"}'::jsonb),
        (v_inst, 'leadership', 'leadership', 'Mr. Amit Khanna', 'Director (Administration)', 'Overseeing operations, resources and campus development to ensure a safe, efficient and enriching environment.', '/api/v1/public/media-asset/leader_amit_khanna.png', TRUE, 3, '{"group": "our_leadership"}'::jsonb),
        (v_inst, 'leadership', 'leadership', 'Mrs. Kavita Mehta', 'Vice Chairperson', 'A passionate advocate for holistic and value-based learning.', '/api/v1/public/media-asset/leader_kavita_mehta.png', FALSE, 4, '{"group": "executive"}'::jsonb),
        (v_inst, 'leadership', 'leadership', 'Mr. Arvind Kumar', 'Vice Principal (Academics)', 'Oversees curriculum implementation, teaching quality and academic outcomes.', '/api/v1/public/media-asset/leader_arvind_kumar.png', FALSE, 5, '{"group": "executive"}'::jsonb),
        (v_inst, 'leadership', 'leadership', 'Ms. Neha Bhatia', 'Vice Principal (Student Development)', 'Leads co-curricular, well-being and character development initiatives.', '/api/v1/public/media-asset/leader_neha_bhatia.png', FALSE, 6, '{"group": "executive"}'::jsonb),
        (v_inst, 'leadership', 'leadership', 'Mr. Sandeep Joshi', 'Head (Administration)', 'Manages campus operations, facilities, safety and support services.', '/api/v1/public/media-asset/leader_sandeep_joshi.png', FALSE, 7, '{"group": "executive"}'::jsonb),
        -- School Management Committee (8 cards)
        (v_inst, 'leadership', 'smc', 'Mrs. Neelam Gupta', 'Vice Chairperson', 'Committee Vice Chairperson guiding institutional growth and academic standards.', '/api/v1/public/media-asset/smc_neelam_gupta.png', FALSE, 11, '{"group": "smc", "icon": "groups"}'::jsonb),
        (v_inst, 'leadership', 'smc', 'Mr. Sanjay Verma', 'Member (Education Expert)', 'Curriculum advisor and pedagogy mentor.', '/api/v1/public/media-asset/smc_sanjay_verma.png', FALSE, 12, '{"group": "smc", "icon": "menu_book"}'::jsonb),
        (v_inst, 'leadership', 'smc', 'Dr. Pooja Arora', 'Member (Child Development)', 'Specialist in child development and inclusive education.', '/api/v1/public/media-asset/smc_pooja_arora.png', FALSE, 13, '{"group": "smc", "icon": "eco"}'::jsonb),
        (v_inst, 'leadership', 'smc', 'Mr. Vivek Jain', 'Member (Finance)', 'Financial governance and resource planning advisor.', '/api/v1/public/media-asset/smc_vivek_jain.png', FALSE, 14, '{"group": "smc", "icon": "account_balance_wallet"}'::jsonb),
        (v_inst, 'leadership', 'smc', 'Ms. Kavita Singh', 'Member (Parent Representative)', 'Parent community representative on the SMC.', '/api/v1/public/media-asset/smc_kavita_singh.png', FALSE, 15, '{"group": "smc", "icon": "groups"}'::jsonb),
        (v_inst, 'leadership', 'smc', 'Mr. Arvind Tiwari', 'Member (Community Representative)', 'Community outreach and civic partnership representative.', '/api/v1/public/media-asset/smc_arvind_tiwari.png', FALSE, 16, '{"group": "smc", "icon": "groups"}'::jsonb),
        (v_inst, 'leadership', 'smc', 'Mr. Deepak Bose', 'Member (Legal Advisor)', 'Statutory compliance and governance advisor.', '/api/v1/public/media-asset/smc_deepak_bose.png', FALSE, 17, '{"group": "smc", "icon": "policy"}'::jsonb),
        (v_inst, 'leadership', 'smc', 'Ms. Meera Sethi', 'Member Secretary (Principal Nominee)', 'Coordinates committee resolutions and documentation.', '/api/v1/public/media-asset/smc_meera_sethi.png', FALSE, 18, '{"group": "smc", "icon": "edit_document"}'::jsonb);

    -- Timeline (Our Growth Journey)
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, summary, image_url, sort_order, metadata
    ) VALUES
        (v_inst, 'timeline', '2000', 'The Beginning', 'Founded with a vision to provide quality, value-based education.', '/api/v1/public/media-asset/journey_2000_sepia.png', 1, '{"icon": "eco"}'::jsonb),
        (v_inst, 'timeline', '2005', 'Academic Expansion', 'Expanded to Middle School (Classes VI – VIII) to meet growing demand.', '/api/v1/public/media-asset/journey_2005_campus.png', 2, '{"icon": "school"}'::jsonb),
        (v_inst, 'timeline', '2010', 'Senior School', 'Introduced Senior School (Classes IX – XII) with a wider range of academic options.', '/api/v1/public/media-asset/journey_2010_lab.png', 3, '{"icon": "computer"}'::jsonb),
        (v_inst, 'timeline', '2015', 'Infrastructure Growth', 'Added modern infrastructure including science labs, library, sports facilities and a multipurpose hall.', '/api/v1/public/media-asset/journey_2015_court.png', 4, '{"icon": "domain"}'::jsonb),
        (v_inst, 'timeline', '2020', 'Innovation & Digital Learning', 'Embraced digital learning, STEM initiatives and experiential education.', '/api/v1/public/media-asset/journey_2020_stem.png', 5, '{"icon": "settings"}'::jsonb),
        (v_inst, 'timeline', '2025', 'A Growing Legacy', '25 years of excellence in holistic education, nurturing well-rounded and responsible global citizens.', '/api/v1/public/media-asset/journey_2025_modern.png', 6, '{"icon": "emoji_events"}'::jsonb);

    -- Accreditations & Affiliations
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, subtitle, summary, image_url, document_url, is_featured, sort_order, metadata
    ) VALUES
        (v_inst, 'accreditation', 'affiliation', 'Central Board of Secondary Education (CBSE)', 'Affiliation No.: 2134567 • Affiliated up to: Class XII', 'Affiliated to the CBSE, New Delhi, for Secondary and Senior Secondary education (Classes I – XII).', '/api/v1/public/media-asset/logo_cbse.png', '/api/v1/public/documents/cbse-affiliation.pdf', TRUE, 1, '{"badge": "CBSE Affiliated School"}'::jsonb),
        (v_inst, 'accreditation', 'recognition', 'ISO 9001:2015 Certified', 'Quality Management System', 'For a robust and quality-driven school management system.', '/api/v1/public/media-asset/logo_iso_9001.png', '/api/v1/public/documents/iso-certificate.pdf', FALSE, 2, '{}'::jsonb),
        (v_inst, 'accreditation', 'recognition', 'Fit India School Recognition', 'Ministry of Youth Affairs & Sports', 'For promoting a healthy, active and fit lifestyle among students.', '/api/v1/public/media-asset/logo_fit_india.png', NULL, FALSE, 3, '{}'::jsonb),
        (v_inst, 'accreditation', 'recognition', 'Swachh Bharat School Recognition', 'Clean & Green Campus Initiative', 'For maintaining a clean, green and hygienic campus environment.', '/api/v1/public/media-asset/logo_swachh_bharat.png', NULL, FALSE, 4, '{}'::jsonb);

    -- Policies (Downloadable List + Categorized Policy Directory)
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, summary, document_url, version_label, effective_date, sort_order, metadata
    ) VALUES
        (v_inst, 'policy', 'Academic Policies', 'Admission Policy', 'Guidelines for the admission process, eligibility and seat allocation.', '/api/v1/public/documents/admission-policy.pdf', '2026.1', '2025-04-01', 1, '{"file_size": "PDF • 0.84 MB", "icon": "school", "color": "#2563EB", "group": "Administration & Operations", "sub_items": ["Admission Policy", "Fee & Refund Policy", "Transport Policy", "Visitor & Campus Security Policy"]}'::jsonb),
        (v_inst, 'policy', 'Academic Policies', 'Academic Policy', 'Curriculum, assessment, promotion and academic standards.', '/api/v1/public/documents/academic-policy.pdf', '2026.1', '2025-04-01', 2, '{"file_size": "PDF • 1.12 MB", "icon": "menu_book", "color": "#4F46E5", "group": "Academic Policies", "sub_items": ["Academic Policy", "Assessment & Examination Policy", "Promotion & Progression Policy", "Homework Policy"]}'::jsonb),
        (v_inst, 'policy', 'Student Welfare & Safety', 'Code of Conduct', 'Expected behaviour, discipline and responsibilities of students.', '/api/v1/public/documents/code-of-conduct.pdf', '2026.1', '2025-04-01', 3, '{"file_size": "PDF • 0.76 MB", "icon": "verified_user", "color": "#10B981", "group": "Student Welfare & Safety", "sub_items": ["Child Safety & Protection Policy", "Anti-Bullying & Harassment Policy", "Student Discipline & Code of Conduct", "Health, Hygiene & Emergency Policy"]}'::jsonb),
        (v_inst, 'policy', 'Inclusion & Well-being', 'Attendance Policy', 'Attendance requirements, leave rules and related guidelines.', '/api/v1/public/documents/attendance-policy.pdf', '2026.1', '2025-04-01', 4, '{"file_size": "PDF • 0.69 MB", "icon": "groups", "color": "#F59E0B", "group": "Inclusion & Well-being", "sub_items": ["Inclusivity & Equal Opportunity Policy", "Counselling & Student Well-being Policy", "Special Educational Needs (SEN) Policy", "Mental Health Support Policy"]}'::jsonb),
        (v_inst, 'policy', 'Administration & Operations', 'Fee & Payment Policy', 'Fee structure, payment modes, due dates and refund rules.', '/api/v1/public/documents/fee-policy.pdf', '2026.1', '2025-04-01', 5, '{"file_size": "PDF • 1.05 MB", "icon": "account_balance_wallet", "color": "#EC4899"}'::jsonb),
        (v_inst, 'policy', 'Student Welfare & Safety', 'Health & Safety Policy', 'Measures for student health, safety and well-being on campus.', '/api/v1/public/documents/health-safety-policy.pdf', '2026.1', '2025-04-01', 6, '{"file_size": "PDF • 0.93 MB", "icon": "health_and_safety", "color": "#0EA5E9", "group": "People & Governance", "sub_items": ["Code of Conduct (Staff)", "Recruitment & Selection Policy", "Professional Development Policy", "Grievance Redressal Policy"]}'::jsonb),
        (v_inst, 'policy', 'Sustainability & Community', 'ICT & Digital Use Policy', 'Responsible and safe use of technology and digital resources.', '/api/v1/public/documents/ict-policy.pdf', '2026.1', '2025-04-01', 7, '{"file_size": "PDF • 0.82 MB", "icon": "computer", "color": "#7C3AED", "group": "Sustainability & Community", "sub_items": ["Environmental Sustainability Policy", "Community Engagement Policy", "Digital Safety & Responsible Use Policy", "Data Privacy & Protection Policy"]}'::jsonb),
        (v_inst, 'policy', 'Sustainability & Community', 'Environmental Policy', 'Our commitment to a clean, green and sustainable campus.', '/api/v1/public/documents/environmental-policy.pdf', '2026.1', '2025-04-01', 8, '{"file_size": "PDF • 0.71 MB", "icon": "eco", "color": "#16A34A"}'::jsonb);

    -- Teaching & Learning Items (6 Pedagogical Practices + 4 Learning in Action)
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, summary, image_url, sort_order, metadata
    ) VALUES
        (v_inst, 'teaching_item', 'practice', 'Learner-Centered Learning', 'Focus on individual potential and active participation.', NULL, 1, '{"icon": "groups", "tint": "#F5F3FF", "color": "#7C3AED"}'::jsonb),
        (v_inst, 'teaching_item', 'practice', 'Inquiry & Concept-based Learning', 'Builds curiosity and deeper understanding.', NULL, 2, '{"icon": "lightbulb_outline", "tint": "#FFFBEB", "color": "#D97706"}'::jsonb),
        (v_inst, 'teaching_item', 'practice', 'Experiential Learning', 'Hands-on, real-life and project-based experiences.', NULL, 3, '{"icon": "science", "tint": "#EFF6FF", "color": "#2563EB"}'::jsonb),
        (v_inst, 'teaching_item', 'practice', 'Collaborative Learning', 'Teamwork, communication and problem-solving.', NULL, 4, '{"icon": "hub", "tint": "#FFF7ED", "color": "#EA580C"}'::jsonb),
        (v_inst, 'teaching_item', 'practice', 'Technology-Enabled Learning', 'Blended and digital tools for richer learning.', NULL, 5, '{"icon": "computer", "tint": "#FDF2F8", "color": "#DB2777"}'::jsonb),
        (v_inst, 'teaching_item', 'practice', 'Inclusive Learning', 'Support for diverse learning needs and styles.', NULL, 6, '{"icon": "eco", "tint": "#ECFDF5", "color": "#10B981"}'::jsonb),
        (v_inst, 'teaching_item', 'action', 'Hands-on Learning', '(Science Lab)', '/api/v1/public/media-asset/acad_action_science_lab.png', 11, '{}'::jsonb),
        (v_inst, 'teaching_item', 'action', 'Innovation & STEM', '(Robotics Club)', '/api/v1/public/media-asset/acad_action_robotics.png', 12, '{}'::jsonb),
        (v_inst, 'teaching_item', 'action', 'Creative Expression', '(Performing Arts)', '/api/v1/public/media-asset/acad_action_dance.png', 13, '{}'::jsonb),
        (v_inst, 'teaching_item', 'action', 'Holistic Development', '(Sports & Wellness)', '/api/v1/public/media-asset/acad_action_football.png', 14, '{}'::jsonb);

    -- Student Support Items (8 Areas + 4 Support in Action)
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, summary, image_url, sort_order, metadata
    ) VALUES
        (v_inst, 'support_service', 'area', 'Academic Support', 'Remedial support, enrichment programmes and personalised learning guidance.', NULL, 1, '{"icon": "school", "tint": "#EFF6FF", "color": "#2563EB"}'::jsonb),
        (v_inst, 'support_service', 'area', 'Well-being & Counselling', 'Professional counselling, emotional support and mental health awareness.', NULL, 2, '{"icon": "favorite_border", "tint": "#ECFDF5", "color": "#10B981"}'::jsonb),
        (v_inst, 'support_service', 'area', 'Inclusion & Special Needs', 'Support for diverse learning needs and an inclusive classroom environment.', NULL, 3, '{"icon": "diversity_3", "tint": "#F5F3FF", "color": "#7C3AED"}'::jsonb),
        (v_inst, 'support_service', 'area', 'Safety & Child Protection', 'A safe, secure and respectful campus with child protection policies.', NULL, 4, '{"icon": "verified_user", "tint": "#FFFBEB", "color": "#D97706"}'::jsonb),
        (v_inst, 'support_service', 'area', 'Career Guidance', 'Aptitude awareness, stream selection and higher education counselling.', NULL, 5, '{"icon": "groups", "tint": "#FDF2F8", "color": "#DB2777"}'::jsonb),
        (v_inst, 'support_service', 'area', 'Health & Wellness', 'Health check-ups, fitness programmes and healthy lifestyle initiatives.', NULL, 6, '{"icon": "directions_run", "tint": "#EFF6FF", "color": "#1D63DC"}'::jsonb),
        (v_inst, 'support_service', 'area', 'Mentoring & Guidance', 'Teacher and peer mentoring to support personal and academic growth.', NULL, 7, '{"icon": "handshake", "tint": "#ECFDF5", "color": "#059669"}'::jsonb),
        (v_inst, 'support_service', 'area', 'Co-curricular Support', 'Opportunities and guidance in arts, sports, clubs and leadership programmes.', NULL, 8, '{"icon": "emoji_events", "tint": "#F5F3FF", "color": "#6D28D9"}'::jsonb),
        (v_inst, 'support_service', 'action', 'Counselling & Well-being Sessions', NULL, '/api/v1/public/media-asset/acad_support_wellbeing.png', 11, '{}'::jsonb),
        (v_inst, 'support_service', 'action', 'Academic Enrichment Programmes', NULL, '/api/v1/public/media-asset/acad_support_enrichment.png', 12, '{}'::jsonb),
        (v_inst, 'support_service', 'action', 'Inclusive Learning Support (SEN)', NULL, '/api/v1/public/media-asset/acad_support_sen.png', 13, '{}'::jsonb),
        (v_inst, 'support_service', 'action', 'Career Guidance & Higher Education Support', NULL, '/api/v1/public/media-asset/acad_support_career.png', 14, '{}'::jsonb);

    -- Important Dates (Admissions)
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, subtitle, summary, effective_date, sort_order, metadata
    ) VALUES
        (v_inst, 'important_date', 'Admission', 'Admissions Open', 'Jan 15, 2025', 'Online and offline applications start.', '2025-01-15', 1, '{"icon": "campaign", "tint": "#ECFDF5", "color": "#10B981", "date_label": "Jan 15, 2025"}'::jsonb),
        (v_inst, 'important_date', 'Deadline', 'Last Date to Apply', 'Mar 10, 2025', 'Final date for submission of the admission application.', '2025-03-10', 2, '{"icon": "edit_calendar", "tint": "#F5F3FF", "color": "#7C3AED", "date_label": "Mar 10, 2025"}'::jsonb),
        (v_inst, 'important_date', 'Interaction', 'Interaction / Assessment', 'Mar 15 – Mar 25, 2025', 'Age-appropriate interaction / assessment (as applicable).', '2025-03-15', 3, '{"icon": "groups", "tint": "#EFF6FF", "color": "#2563EB", "date_label": "Mar 15 – Mar 25, 2025"}'::jsonb),
        (v_inst, 'important_date', 'Result', 'Result & Confirmation', 'Mar 28, 2025', 'Admission status will be communicated to parents.', '2025-03-28', 4, '{"icon": "check_circle", "tint": "#ECFDF5", "color": "#16A34A", "date_label": "Mar 28, 2025"}'::jsonb),
        (v_inst, 'important_date', 'Fee', 'Fee Payment & Enrolment', 'Apr 01 – Apr 10, 2025', 'Completion of fee payment and enrolment formalities.', '2025-04-01', 5, '{"icon": "credit_card", "tint": "#FFFBEB", "color": "#D97706", "date_label": "Apr 01 – Apr 10, 2025"}'::jsonb),
        (v_inst, 'important_date', 'Academic', 'Academic Session Begins', 'Apr 01, 2025', 'Commencement of the new academic session (2025 – 2026).', '2025-04-01', 6, '{"icon": "menu_book", "tint": "#EFF6FF", "color": "#1D63DC", "date_label": "Apr 01, 2025"}'::jsonb);

    -- Download Forms (8 items matching Greenwood School Download Forms Page.png)
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, summary, document_url, version_label, sort_order, metadata
    ) VALUES
        (v_inst, 'download', 'Admission', 'Admission Prospectus', 'Complete information about the school, programmes, facilities and admission process.', '/api/v1/public/documents/admission-prospectus.pdf', '2025 – 2026', 1, '{"format": "PDF", "session": "2025 – 2026", "badge_tint": "#EFF6FF", "badge_fg": "#1D63DC"}'::jsonb),
        (v_inst, 'download', 'Admission', 'Admission Application Form', 'Form to apply for admission to Classes I – XII.', '/api/v1/public/documents/application-form.pdf', '2025 – 2026', 2, '{"format": "PDF", "session": "2025 – 2026", "badge_tint": "#EFF6FF", "badge_fg": "#1D63DC"}'::jsonb),
        (v_inst, 'download', 'Admission', 'Required Documents Checklist', 'List of mandatory documents to be submitted with the application.', '/api/v1/public/documents/documents-checklist.pdf', '2025 – 2026', 3, '{"format": "PDF", "session": "2025 – 2026", "badge_tint": "#EFF6FF", "badge_fg": "#1D63DC"}'::jsonb),
        (v_inst, 'download', 'Fees', 'Fee Structure', 'Class-wise fee details and payment plan for 2025 – 2026.', '/api/v1/public/documents/fee-structure.pdf', '2025 – 2026', 4, '{"format": "PDF", "session": "2025 – 2026", "badge_tint": "#FFFBEB", "badge_fg": "#B45309"}'::jsonb),
        (v_inst, 'download', 'Transport', 'Transport Registration Form', 'Form for availing school transport facility (subject to availability).', '/api/v1/public/documents/transport-form.pdf', '2025 – 2026', 5, '{"format": "PDF", "session": "2025 – 2026", "badge_tint": "#ECFDF5", "badge_fg": "#047857"}'::jsonb),
        (v_inst, 'download', 'Hostel', 'Hostel Applications Form', 'Form for hostel admission (if applicable).', '/api/v1/public/documents/hostel-form.pdf', '2025 – 2026', 6, '{"format": "PDF", "session": "2025 – 2026", "badge_tint": "#F5F3FF", "badge_fg": "#6D28D9"}'::jsonb),
        (v_inst, 'download', 'General', 'Medical Information Form', 'Student health and medical information (to be submitted at the time of enrolment).', '/api/v1/public/documents/medical-form.doc', '2025 – 2026', 7, '{"format": "DOC", "session": "2025 – 2026", "badge_tint": "#F1F5F9", "badge_fg": "#334155"}'::jsonb),
        (v_inst, 'download', 'General', 'Withdrawal / Transfer Request Form', 'Form for withdrawal or transfer (when applicable).', '/api/v1/public/documents/withdrawal-form.pdf', '2025 – 2026', 8, '{"format": "PDF", "session": "2025 – 2026", "badge_tint": "#F1F5F9", "badge_fg": "#334155"}'::jsonb);

    -- Admissions FAQs (All 18 across 5 categories matching Greenwood Admissions FAQs Page.png)
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, body_md, is_featured, sort_order
    ) VALUES
        (v_inst, 'faq', 'Admission Process', '1. How can I apply for admission to Greenwood Public School?', 'You can apply online by clicking the "Apply Now" button on our website and completing the admission application form. You may also visit the school admission office for offline registration and assistance.', TRUE, 1),
        (v_inst, 'faq', 'Eligibility', '2. What are the age criteria for different classes?', 'Age is calculated as on 31 March of the academic year in line with CBSE guidelines (e.g., 6 years and above for Class I, 11 years and above for Class VI, and 14 years and above for Class IX).', TRUE, 2),
        (v_inst, 'faq', 'Admission Process', '3. What is the admission process?', 'Our 5-stage process includes: (1) Enquiry & Registration, (2) Submit Online Application & Documents, (3) Age-Appropriate Interaction / Assessment, (4) Admission Decision & Offer Letter, and (5) Fee Payment & Enrolment Confirmation.', TRUE, 3),
        (v_inst, 'faq', 'Documents', '4. Which documents are required at the time of application?', 'Mandatory documents include Student Photograph, Birth Certificate, Previous Class Report Card, Address Proof, and Student Aadhaar Card. Transfer Certificate (Class II+) and Medical/Caste certificates are submitted as applicable.', FALSE, 4),
        (v_inst, 'faq', 'Fees & Payment', '5. What is the fee structure for the current academic session?', 'Fees consist of a one-time Admission Fee, Annual Charges, and Quarterly Tuition Fee. Complete class-wise details for Classes I–X and XI–XII are available on the Fee Structure page.', FALSE, 5),
        (v_inst, 'faq', 'General', '6. Are transport and hostel facilities available?', 'Yes, Greenwood offers GPS-enabled school bus transport across major sectors of Noida and NCR. Please contact the Transport Desk for route availability.', FALSE, 6),
        (v_inst, 'faq', 'Admission Process', '7. When will the interaction or assessment be conducted?', 'Interactions and assessments are typically scheduled within 3–5 working days after document verification. Dates and venue details are shared via email, SMS and the Track Application portal.', FALSE, 7),
        (v_inst, 'faq', 'Admission Process', '8. How and when will the admission result be communicated?', 'Results are communicated on the registered parent email, SMS and the online Track Application Status dashboard within 3 working days after the interaction.', FALSE, 8),
        (v_inst, 'faq', 'Admission Process', '9. Can I track my child''s application status online?', 'Yes. Use the Track Application page with your Application Number (e.g. GWS2026-000348) and either your tracking token or registered email and date of birth.', FALSE, 9),
        (v_inst, 'faq', 'Eligibility', '10. Is there any entrance test for Pre-Primary or Class I?', 'For early grades (Pre-Primary to Class V), there is no formal written entrance test; only an informal, child-friendly interaction with parents and the student.', FALSE, 10),
        (v_inst, 'faq', 'Eligibility', '11. What are the stream eligibility requirements for Class XI?', 'Class XI admissions into Science, Commerce or Humanities depend on Class X board/pre-board results, subject aptitude and seat availability.', FALSE, 11),
        (v_inst, 'faq', 'Fees & Payment', '12. Are there any concessions or scholarships?', 'Merit-based scholarships and sibling concessions are available as per school policy. Contact the Admissions Office for details.', FALSE, 12),
        (v_inst, 'faq', 'Fees & Payment', '13. Is the admission fee refundable?', 'Registration and admission fees are non-refundable except under specific provisions outlined in the school''s Fee & Refund Policy.', FALSE, 13),
        (v_inst, 'faq', 'Documents', '14. Can I upload documents later or replace an uploaded file?', 'Yes, while the application is in draft or documents_required status, you can save and exit anytime and upload or replace documents before final submission.', FALSE, 14),
        (v_inst, 'faq', 'Documents', '15. When is the Transfer Certificate (TC) required?', 'For admissions into Class II and above, an attested Transfer Certificate from the previous recognised school must be submitted prior to final enrolment.', FALSE, 15),
        (v_inst, 'faq', 'General', '16. Can I apply for more than one child?', 'Yes, each child requires a separate online application linked to your parent email and mobile number so each gets a unique Application Number.', FALSE, 16),
        (v_inst, 'faq', 'General', '17. What are the school timings and working days?', 'School offices operate Monday–Friday (08:00 AM – 04:30 PM) and Saturday (09:00 AM – 01:00 PM).', FALSE, 17),
        (v_inst, 'faq', 'General', '18. How can I schedule a campus tour before applying?', 'You can book a campus visit via the Contact Admissions page or call +91 120 456 7890.', FALSE, 18);

    -- News & Stories (matching Greenwood School News & Events.png)
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, slug, title, summary, body_md, image_url, effective_date, is_featured, sort_order, metadata
    ) VALUES
        (v_inst, 'news', 'Achievements', 'debate-competition-win', 'Greenwood Students Win at Inter-School Debate Competition',
         'Our students secured the First Position at the Inter-School Debate Competition showcasing excellent communication and critical thinking skills.',
         'Our senior debate team won First Position at the Regional Inter-School Debate Competition held in Noida, competing against 24 leading schools.',
         '/api/v1/public/media-asset/news_debate_trophy.png', '2026-03-01', TRUE, 1, '{"is_new": true, "date_label": "01 Mar 2026"}'::jsonb),
        (v_inst, 'news', 'Campus', 'green-campus-tree-plantation', 'Green Campus Initiative: Tree Plantation Drive',
         'Students and staff came together for a campus-wide tree plantation drive, reinforcing our commitment to a greener, healthier environment.',
         'Over 250 saplings were planted across Sector 12 campus perimeter by Eco Club members and middle school volunteers.',
         '/api/v1/public/media-asset/service_tree_planting.png', '2026-02-27', TRUE, 2, '{"is_new": true, "date_label": "27 Feb 2026"}'::jsonb),
        (v_inst, 'news', 'Workshops', 'digital-wellbeing-workshop', 'Workshop on Digital Well-being for Students',
         'An interactive workshop was conducted to help students build healthy and responsible digital habits in today''s connected world.',
         'Cyber safety experts and school counsellors led sessions on mindful screen time, digital citizenship and online privacy for Classes VI–XII.',
         '/api/v1/public/media-asset/news_digital_wellbeing.png', '2026-02-20', FALSE, 3, '{"is_new": false, "date_label": "20 Feb 2026"}'::jsonb);

    -- Announcements
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, summary, effective_date, is_featured, sort_order
    ) VALUES
        (v_inst, 'announcement', 'Admissions', 'Admissions Open for Academic Session 2026–27 (Classes I to XII)', 'Online applications are now open. Apply digitally and track every milestone online.', '2026-02-15', TRUE, 1),
        (v_inst, 'announcement', 'Academics', 'Annual Science & Robotics Exhibition Registration Open', 'Students from Classes V–XI can register project exhibits with the Science Department.', '2026-03-01', FALSE, 2);

    -- Achievements (for Co-curricular, Sports, Clubs, Arts, Community Service right rails)
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, subtitle, summary, is_featured, sort_order, metadata
    ) VALUES
        (v_inst, 'achievement', 'co_curricular', 'Winners – Inter-School Drama Fest', '(Senior Category)', 'First place for classical stage performance.', TRUE, 1, '{"medal": "gold"}'::jsonb),
        (v_inst, 'achievement', 'co_curricular', 'First Position – Regional Art Competition', '(Junior Category)', 'Recognised for creative painting and illustration.', FALSE, 2, '{"medal": "gold"}'::jsonb),
        (v_inst, 'achievement', 'sports', 'Winners – Inter-School Football Tournament', 'Under-16 Boys Team', 'Undefeated championship run at district finals.', TRUE, 3, '{"medal": "gold"}'::jsonb),
        (v_inst, 'achievement', 'sports', 'Runners-Up – District Athletics Championship', 'Track & Field Squad', '14 medals across 100m, 400m and relay events.', FALSE, 4, '{"medal": "silver"}'::jsonb),
        (v_inst, 'achievement', 'sports', 'Third Position – Inter-School Basketball Tournament', 'Girls Varsity Team', 'Podium finish among 18 participating schools.', FALSE, 5, '{"medal": "bronze"}'::jsonb),
        (v_inst, 'achievement', 'club', 'First Position – City Level Science Model Contest', '(Science Club)', 'Renewable energy micro-grid prototype.', FALSE, 6, '{"medal": "gold"}'::jsonb),
        (v_inst, 'achievement', 'club', 'Best Short Film – Inter-School Media Fest', '(Media Club)', 'Documentary on urban water conservation.', FALSE, 7, '{"medal": "silver"}'::jsonb),
        (v_inst, 'achievement', 'club', 'Winner – Green Campus Award', '(Eco Club)', 'Zero-waste composting & solar campus initiative.', FALSE, 8, '{"medal": "bronze"}'::jsonb),
        (v_inst, 'achievement', 'arts_culture', 'First Position – Inter-School Dance Fest', '(Senior Category)', 'Classical & folk fusion ensemble.', FALSE, 9, '{"medal": "gold"}'::jsonb),
        (v_inst, 'achievement', 'arts_culture', 'Best Theatre Production – District Drama Competition', '(School Team)', 'Awarded for direction, costumes and ensemble acting.', FALSE, 10, '{"medal": "silver"}'::jsonb),
        (v_inst, 'achievement', 'arts_culture', 'Excellence Award – Young Artist Showcase', '(Art Club)', 'Oil and watercolour exhibition honours.', FALSE, 11, '{"medal": "bronze"}'::jsonb),
        (v_inst, 'achievement', 'community_service', 'Best Community Initiative – City School Forum', '(Environment Action Programme)', 'District recognition for campus & neighbourhood green drives.', FALSE, 12, '{"medal": "gold"}'::jsonb),
        (v_inst, 'achievement', 'community_service', 'Appreciation Award – Local NGO Partner', '(Education Support Initiative)', 'Book donation & weekend literacy drive.', FALSE, 13, '{"medal": "silver"}'::jsonb),
        (v_inst, 'achievement', 'community_service', 'Student Volunteer Excellence', '(Annual Service Leadership Award)', '1,200+ cumulative student volunteer hours.', FALSE, 14, '{"medal": "bronze"}'::jsonb);

    -- Testimonials / Student Voices
    INSERT INTO public.website_content_items (
        institute_id, content_type, category, title, subtitle, author_name, summary, image_url, is_featured, consent_verified, sort_order
    ) VALUES
        (v_inst, 'testimonial', 'student', 'Ananya Sharma', 'Class 10 – Student Council Member', 'Ananya Sharma', 'Greenwood gives me the freedom to explore my interests, take up new challenges and grow every day.', '/api/v1/public/media-asset/student_ananya_avatar.png', TRUE, TRUE, 1),
        (v_inst, 'testimonial', 'parent', 'Rohan Sharma', 'Parent of Class 5 Student', 'Rohan Sharma', 'The teachers are attentive and caring, and the blend of academics with sports and arts keeps my child enthusiastic every morning.', '/api/v1/public/media-asset/leader_amit_khanna.png', TRUE, TRUE, 2),
        (v_inst, 'testimonial', 'alumni', 'Meera Sethi', 'Alumna & Mentor', 'Meera Sethi', 'My years at Greenwood shaped my confidence, curiosity and values for higher studies and life beyond school.', '/api/v1/public/media-asset/smc_meera_sethi.png', FALSE, TRUE, 3);

    -- -------------------------------------------------------------------------
    -- 6. Programmes & Grade-wise Learning
    -- -------------------------------------------------------------------------
    DELETE FROM public.website_grades WHERE institute_id = v_inst;
    DELETE FROM public.website_programmes WHERE institute_id = v_inst;

    INSERT INTO public.website_programmes (
        institute_id, slug, name, board_curriculum, academic_level, duration, summary, eligibility, min_age_years, max_age_years, is_featured, sort_order
    ) VALUES
        (v_inst, 'pre-primary', 'Pre-Primary', 'CBSE / NEP Foundational', 'Class Pre-Nursery – UKG', '3 Years', 'A nurturing start with play-based learning.', 'Age 3+ years as on 31 March of the academic year.', 3.0, 5.5, TRUE, 1),
        (v_inst, 'primary', 'Primary', 'CBSE', 'Class I – V', '5 Years', 'Building strong foundations for lifelong learning.', 'Age 6+ years; completion of Kindergarten from a recognised school.', 6.0, 10.5, TRUE, 2),
        (v_inst, 'middle', 'Middle', 'CBSE', 'Class VI – VIII', '3 Years', 'Developing knowledge, skills and confidence.', 'Pass in Class V from a recognised school.', 11.0, 13.5, TRUE, 3),
        (v_inst, 'secondary', 'Secondary', 'CBSE', 'Class IX – X', '2 Years', 'Academic depth with career guidance and skill development.', 'Pass in Class VIII from a recognised school (as per CBSE norms).', 14.0, 15.5, TRUE, 4),
        (v_inst, 'senior-secondary', 'Senior Secondary', 'CBSE', 'Class XI – XII', '2 Years', 'Specialized streams for higher education and future careers.', 'Pass in Class X from a recognised board; subject to stream availability.', 16.0, 18.0, TRUE, 5);

    INSERT INTO public.website_grades (
        institute_id, slug, name, age_group, accent_color, icon_name, summary,
        teaching_methodology, subjects, learning_objectives, activities, image_url, sort_order
    ) VALUES
        (v_inst, 'primary', 'Primary', '(Class I – V)', '#EFF6FF', 'eco',
         'Building strong foundations with curiosity and creativity.',
         'NEP-aligned, activity-based and experiential learning.',
         '["English", "Hindi", "Mathematics", "Science / EVS", "Social Science", "Computer Science", "Sanskrit"]'::jsonb,
         '[
            "Conceptual and activity-based learning",
            "Strong focus on reading, writing and numeracy",
            "Experiential and play-based activities",
            "Co-curricular exposure (arts, music, sports, clubs)",
            "Development of social and emotional skills"
         ]'::jsonb,
         '[
            {"title": "Language\nDevelopment", "icon": "translate", "tint": "#EFF6FF", "color": "#2563EB"},
            {"title": "Numeracy\nSkills", "icon": "calculate", "tint": "#ECFDF5", "color": "#10B981"},
            {"title": "Creativity\n& Expression", "icon": "palette", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"title": "Social &\nEmotional Growth", "icon": "groups", "tint": "#FFFBEB", "color": "#D97706"},
            {"title": "Physical\nDevelopment", "icon": "directions_run", "tint": "#EFF6FF", "color": "#1D63DC"},
            {"title": "Values\n& Life Skills", "icon": "eco", "tint": "#ECFDF5", "color": "#16A34A"}
         ]'::jsonb,
         '/api/v1/public/media-asset/acad_primary_girl.png', 1),
        (v_inst, 'middle', 'Middle', '(Class VI – VIII)', '#ECFDF5', 'menu_book',
         'Expanding knowledge, analytical skills and independent learning.',
         'Conceptual learning with interdisciplinary connections.',
         '["English", "Hindi", "Mathematics", "Science", "Social Science", "Computer Science", "Sanskrit", "Skill Modules"]'::jsonb,
         '[
            "Deepening subject fundamentals across sciences & humanities",
            "Hands-on laboratory exploration & Atal Tinkering Lab",
            "Analytical reasoning, coding & project-based inquiry",
            "Inter-house debates, sports & student leadership"
         ]'::jsonb,
         '[
            {"title": "Scientific\nInquiry", "icon": "science", "tint": "#ECFDF5", "color": "#10B981"},
            {"title": "Analytical\nThinking", "icon": "psychology", "tint": "#EFF6FF", "color": "#2563EB"},
            {"title": "Coding &\nRobotics", "icon": "computer", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"title": "Communication\nSkills", "icon": "record_voice_over", "tint": "#FFFBEB", "color": "#D97706"}
         ]'::jsonb,
         '/api/v1/public/media-asset/acad_overview_students.png', 2),
        (v_inst, 'secondary', 'Secondary', '(Class IX – X)', '#F5F3FF', 'science',
         'Deepening subject understanding with real-world application.',
         'In-depth subject learning with application and analysis.',
         '["English", "Hindi / Sanskrit", "Mathematics", "Science", "Social Science", "Information Technology"]'::jsonb,
         '[
            "Rigorous CBSE Board examination readiness",
            "Practical science & mathematics lab mastery",
            "Career aptitude workshops & stream counselling",
            "Critical analysis, research & community service"
         ]'::jsonb,
         '[
            {"title": "Board Exam\nMastery", "icon": "assignment", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"title": "STEM Labs &\nPracticals", "icon": "science", "tint": "#EFF6FF", "color": "#2563EB"},
            {"title": "Career\nCounselling", "icon": "track_changes", "tint": "#FFFBEB", "color": "#D97706"},
            {"title": "Leadership\n& Service", "icon": "groups", "tint": "#ECFDF5", "color": "#10B981"}
         ]'::jsonb,
         '/api/v1/public/media-asset/acad_assessment_girl.png', 3),
        (v_inst, 'senior-secondary', 'Senior Secondary', '(Class XI – XII)', '#FFFBEB', 'school',
         'Specialized learning with academic rigor and career readiness.',
         'Specialized curriculum with Science, Commerce and Humanities streams.',
         '["Physics", "Chemistry", "Mathematics", "Biology", "Accountancy", "Business Studies", "Economics", "Political Science", "Psychology", "Computer Science"]'::jsonb,
         '[
            "Dedicated Science, Commerce and Humanities streams",
            "University entrance & competitive exam mentoring",
            "Independent research projects & laboratory investigations",
            "Leadership roles in Student Council & societies"
         ]'::jsonb,
         '[
            {"title": "Science\nStream", "icon": "science", "tint": "#EFF6FF", "color": "#2563EB"},
            {"title": "Commerce\nStream", "icon": "bar_chart", "tint": "#FFFBEB", "color": "#D97706"},
            {"title": "Humanities\nStream", "icon": "groups", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"title": "University\nReadiness", "icon": "school", "tint": "#ECFDF5", "color": "#10B981"}
         ]'::jsonb,
         '/api/v1/public/media-asset/acad_support_career.png', 4);

    -- -------------------------------------------------------------------------
    -- 7. Events (2025-2026 Academic Calendar + Upcoming Events)
    -- -------------------------------------------------------------------------
    DELETE FROM public.events WHERE institute_id = v_inst;
    INSERT INTO public.events (
        institute_id, title, description, event_date, event_time, time_label, venue, banner_url, category, is_registration_open
    ) VALUES
        (v_inst, 'Annual Examination (Class X & XII) Begins', 'Board pattern examinations across core and elective subjects.', '2026-03-15', '09:00:00', '09:00 AM – 12:30 PM', 'Examination Hall', '/api/v1/public/media-asset/acad_assessment_girl.png', 'Examination', FALSE),
        (v_inst, 'Annual Sports Day', 'Track & field events, inter-house relays and march past.', '2026-03-20', '09:00:00', '09:00 AM – 04:00 PM', 'School Ground', '/api/v1/public/media-asset/events_runners.png', 'Sports', TRUE),
        (v_inst, 'Inter-House Debate Competition', 'Senior & junior house finalists compete in parliamentary debate.', '2026-03-22', '10:00:00', '10:00 AM – 01:00 PM', 'Activity Hall', '/api/v1/public/media-asset/cocurr_debate.png', 'Co-curricular', FALSE),
        (v_inst, 'Science Exhibition', 'Student projects, working STEM prototypes and Atal Tinkering Lab innovations.', '2026-03-24', '10:00:00', '10:00 AM – 03:00 PM', 'Science Block', '/api/v1/public/media-asset/news_science_windmill.png', 'Event', TRUE),
        (v_inst, 'Science Club – Innovation Workshop', 'Hands-on sensor prototyping and robotics session.', '2026-03-25', '10:00:00', '10:00 AM – 12:30 PM', 'Science Lab', '/api/v1/public/media-asset/fac_lab_atal.png', 'Club', TRUE),
        (v_inst, 'Holi (Holiday)', 'School closed for Holi festival.', '2026-03-27', NULL, 'All Day', 'School Closed', NULL, 'Holiday', FALSE),
        (v_inst, 'Cultural Fest', 'Classical, folk and contemporary music, dance and theatre showcase.', '2026-03-28', '10:00:00', '10:00 AM – 03:00 PM', 'Activity Hall', '/api/v1/public/media-asset/arts_troupe_dance.png', 'Arts', TRUE),
        (v_inst, 'Campus Cleanliness Drive', 'Student volunteer green & clean campus initiative.', '2026-03-29', '09:00:00', '09:00 AM – 12:00 PM', 'School Campus', '/api/v1/public/media-asset/service_cleanup.png', 'Community Service', TRUE),
        (v_inst, 'Art & Craft Exhibition', 'Annual student showcase of paintings, ceramics and mixed-media art.', '2026-04-02', '09:30:00', '09:30 AM – 04:00 PM', 'Exhibition Hall', '/api/v1/public/media-asset/cocurr_painting.png', 'Co-curricular', FALSE),
        (v_inst, 'Environmental Awareness Drive', 'Tree plantation and sustainability pledge across campus.', '2026-04-05', '09:30:00', '09:30 AM – 12:30 PM', 'School Campus', '/api/v1/public/media-asset/service_tree_planting.png', 'Community Service', TRUE),
        (v_inst, 'Inter-House Football Tournament', 'Knockout house championship on the main turf.', '2026-04-08', '09:00:00', '09:00 AM – 04:00 PM', 'School Ground', '/api/v1/public/media-asset/sports_action_football.png', 'Sports', TRUE),
        (v_inst, 'Annual Cultural Fest 2026', 'Grand stage performances in classical dance, drama and choir.', '2026-04-12', '10:00:00', '10:00 AM – 04:00 PM', 'School Auditorium', '/api/v1/public/media-asset/arts_troupe_dance.png', 'Arts', TRUE),
        (v_inst, 'Visit to National Science Centre', 'Middle school experiential STEM field trip.', '2026-04-15', '08:00:00', '08:00 AM – 05:00 PM', 'New Delhi', '/api/v1/public/media-asset/trips_planetarium.png', 'Trip', TRUE),
        (v_inst, 'Inter-House Sports Meet', 'Sprints, hurdles, long jump and team championships.', '2026-04-19', '08:00:00', '08:00 AM – 05:00 PM', 'School Ground', '/api/v1/public/media-asset/events_runners.png', 'Sports', TRUE),
        (v_inst, 'Earth Day Celebration', 'Eco awareness skits, poster design and sapling pledge.', '2026-04-22', '09:30:00', '09:30 AM – 12:30 PM', 'Activity Hall', '/api/v1/public/media-asset/life_highlight_planting.png', 'Event', FALSE);

    -- -------------------------------------------------------------------------
    -- 8. Campus Life Items (All 7 Section Types)
    -- -------------------------------------------------------------------------
    DELETE FROM public.website_campus_life_items WHERE institute_id = v_inst;

    INSERT INTO public.website_campus_life_items (
        institute_id, section_type, category, title, summary, image_url, gallery_urls, is_featured, sort_order, metadata
    ) VALUES
        -- Co-curricular (8 cards + gallery)
        (v_inst, 'co_curricular', 'Arts', 'Visual Arts', 'Painting, drawing, craft and design to spark creativity.', '/api/v1/public/media-asset/cocurr_painting.png', '["/api/v1/public/media-asset/cocurr_painting.png", "/api/v1/public/media-asset/life_highlight_guitar.png", "/api/v1/public/media-asset/cocurr_drama.png", "/api/v1/public/media-asset/cocurr_debate.png", "/api/v1/public/media-asset/cocurr_chess.png"]'::jsonb, TRUE, 1, '{"icon": "palette", "tint": "#FFFBEB", "color": "#D97706"}'::jsonb),
        (v_inst, 'co_curricular', 'Music', 'Music', 'Vocal and instrumental training across multiple genres.', NULL, '[]'::jsonb, FALSE, 2, '{"icon": "music_note", "tint": "#EFF6FF", "color": "#2563EB"}'::jsonb),
        (v_inst, 'co_curricular', 'Drama', 'Performing Arts', 'Drama, theatre and stage performances to build expression.', NULL, '[]'::jsonb, FALSE, 3, '{"icon": "theater_comedy", "tint": "#F5F3FF", "color": "#7C3AED"}'::jsonb),
        (v_inst, 'co_curricular', 'Literary', 'Literary Activities', 'Debates, recitations, creative writing and language enrichments.', NULL, '[]'::jsonb, FALSE, 4, '{"icon": "edit_document", "tint": "#ECFDF5", "color": "#10B981"}'::jsonb),
        (v_inst, 'co_curricular', 'Strategy', 'Brain & Strategy', 'Chess, quizzes and problem-solving competitions.', NULL, '[]'::jsonb, FALSE, 5, '{"icon": "psychology", "tint": "#EFF6FF", "color": "#1D63DC"}'::jsonb),
        (v_inst, 'co_curricular', 'Media', 'Media & Communication', 'School newspaper, photography, videography and digital media projects.', NULL, '[]'::jsonb, FALSE, 6, '{"icon": "photo_camera", "tint": "#FDF2F8", "color": "#DB2777"}'::jsonb),
        (v_inst, 'co_curricular', 'Leadership', 'Leadership Programmes', 'Student councils, leadership camps and initiative-based activities.', NULL, '[]'::jsonb, FALSE, 7, '{"icon": "groups", "tint": "#ECFDF5", "color": "#059669"}'::jsonb),
        (v_inst, 'co_curricular', 'Competitions', 'Competitions', 'Inter-house, inter-school and national-level events.', NULL, '[]'::jsonb, FALSE, 8, '{"icon": "emoji_events", "tint": "#FFFBEB", "color": "#D97706"}'::jsonb),

        -- Sports & Fitness (12 sports across Outdoor / Indoor / Individual / Team)
        (v_inst, 'sports', 'Team Sports', 'Football', 'Structured coaching on our lush green turf ground.', '/api/v1/public/media-asset/sports_action_football.png', '["/api/v1/public/media-asset/sports_action_football.png", "/api/v1/public/media-asset/sports_action_cricket.png", "/api/v1/public/media-asset/sports_action_volleyball.png", "/api/v1/public/media-asset/sports_action_swimming.png"]'::jsonb, TRUE, 1, '{"icon": "sports_soccer", "tint": "#EFF6FF", "color": "#1D63DC", "tags": ["Outdoor Sports", "Team Sports"]}'::jsonb),
        (v_inst, 'sports', 'Team Sports', 'Cricket', 'Turf pitches, bowling nets and inter-school tournaments.', NULL, '[]'::jsonb, FALSE, 2, '{"icon": "sports_cricket", "tint": "#FFFBEB", "color": "#D97706", "tags": ["Outdoor Sports", "Team Sports"]}'::jsonb),
        (v_inst, 'sports', 'Team Sports', 'Basketball', 'Synthetic floodlit courts for morning & evening drills.', NULL, '[]'::jsonb, FALSE, 3, '{"icon": "sports_basketball", "tint": "#FFF1F2", "color": "#EA580C", "tags": ["Outdoor Sports", "Team Sports"]}'::jsonb),
        (v_inst, 'sports', 'Team Sports', 'Volleyball', 'Dedicated outdoor sand & synthetic courts.', NULL, '[]'::jsonb, FALSE, 4, '{"icon": "sports_volleyball", "tint": "#EFF6FF", "color": "#2563EB", "tags": ["Outdoor Sports", "Team Sports"]}'::jsonb),
        (v_inst, 'sports', 'Team Sports', 'Hockey', 'Field hockey fundamentals and inter-house leagues.', NULL, '[]'::jsonb, FALSE, 5, '{"icon": "sports_hockey", "tint": "#F5F3FF", "color": "#7C3AED", "tags": ["Outdoor Sports", "Team Sports"]}'::jsonb),
        (v_inst, 'sports', 'Indoor Sports', 'Badminton', 'Cushioned indoor wooden badminton courts.', NULL, '[]'::jsonb, FALSE, 6, '{"icon": "sports_tennis", "tint": "#ECFDF5", "color": "#10B981", "tags": ["Indoor Sports", "Individual Sports"]}'::jsonb),
        (v_inst, 'sports', 'Indoor Sports', 'Table Tennis', 'Championship-grade indoor tables with coaching.', NULL, '[]'::jsonb, FALSE, 7, '{"icon": "sports_tennis", "tint": "#FFF7ED", "color": "#EA580C", "tags": ["Indoor Sports", "Individual Sports"]}'::jsonb),
        (v_inst, 'sports', 'Indoor Sports', 'Chess', 'Strategic thinking and rated inter-school chess.', NULL, '[]'::jsonb, FALSE, 8, '{"icon": "psychology", "tint": "#EFF6FF", "color": "#1D63DC", "tags": ["Indoor Sports", "Individual Sports"]}'::jsonb),
        (v_inst, 'sports', 'Individual Sports', 'Athletics', '200m track, sprints, relays and field events.', NULL, '[]'::jsonb, FALSE, 9, '{"icon": "directions_run", "tint": "#ECFDF5", "color": "#16A34A", "tags": ["Outdoor Sports", "Individual Sports"]}'::jsonb),
        (v_inst, 'sports', 'Individual Sports', 'Swimming', 'Temperature-controlled half-Olympic pool with lifeguards.', NULL, '[]'::jsonb, FALSE, 10, '{"icon": "pool", "tint": "#EFF6FF", "color": "#0284C7", "tags": ["Outdoor Sports", "Individual Sports"]}'::jsonb),
        (v_inst, 'sports', 'Individual Sports', 'Yoga', 'Mindfulness, flexibility and breathing practices.', NULL, '[]'::jsonb, FALSE, 11, '{"icon": "self_improvement", "tint": "#FDF2F8", "color": "#DB2777", "tags": ["Indoor Sports", "Individual Sports"]}'::jsonb),
        (v_inst, 'sports', 'Individual Sports', 'Martial Arts', 'Self-defence, discipline and Taekwondo training.', NULL, '[]'::jsonb, FALSE, 12, '{"icon": "sports_martial_arts", "tint": "#F5F3FF", "color": "#6D28D9", "tags": ["Indoor Sports", "Individual Sports"]}'::jsonb),

        -- Clubs & Societies (10 cards)
        (v_inst, 'club', 'STEM', 'Science Club', 'Explore, experiment and innovate.', '/api/v1/public/media-asset/life_highlight_lab.png', '["/api/v1/public/media-asset/life_highlight_lab.png", "/api/v1/public/media-asset/clubs_camera.png", "/api/v1/public/media-asset/cocurr_drama.png", "/api/v1/public/media-asset/service_tree_planting.png", "/api/v1/public/media-asset/life_highlight_guitar.png"]'::jsonb, TRUE, 1, '{"icon": "science", "tint": "#EFF6FF", "color": "#2563EB"}'::jsonb),
        (v_inst, 'club', 'STEM', 'Technology Club', 'Build, code and solve real-world problems.', NULL, '[]'::jsonb, FALSE, 2, '{"icon": "code", "tint": "#ECFDF5", "color": "#059669"}'::jsonb),
        (v_inst, 'club', 'Literary', 'Literary Club', 'Read, write, debate and express ideas.', NULL, '[]'::jsonb, FALSE, 3, '{"icon": "menu_book", "tint": "#F5F3FF", "color": "#7C3AED"}'::jsonb),
        (v_inst, 'club', 'Arts', 'Art Club', 'Create, design and showcase artistic talent.', NULL, '[]'::jsonb, FALSE, 4, '{"icon": "palette", "tint": "#FFFBEB", "color": "#D97706"}'::jsonb),
        (v_inst, 'club', 'Arts', 'Music Club', 'Learn, perform and appreciate different genres.', NULL, '[]'::jsonb, FALSE, 5, '{"icon": "music_note", "tint": "#FDF2F8", "color": "#DB2777"}'::jsonb),
        (v_inst, 'club', 'Arts', 'Drama Club', 'Act, direct and bring stories to life.', NULL, '[]'::jsonb, FALSE, 6, '{"icon": "theater_comedy", "tint": "#ECFDF5", "color": "#10B981"}'::jsonb),
        (v_inst, 'club', 'Environment', 'Eco Club', 'Lead sustainability and environmental initiatives.', NULL, '[]'::jsonb, FALSE, 7, '{"icon": "eco", "tint": "#F0FDF4", "color": "#16A34A"}'::jsonb),
        (v_inst, 'club', 'Service', 'Social Service Club', 'Drive community outreach and service projects.', NULL, '[]'::jsonb, FALSE, 8, '{"icon": "volunteer_activism", "tint": "#EFF6FF", "color": "#1D63DC"}'::jsonb),
        (v_inst, 'club', 'Media', 'Media Club', 'Explore photography, videography and digital media.', NULL, '[]'::jsonb, FALSE, 9, '{"icon": "photo_camera", "tint": "#FDF2F8", "color": "#DB2777"}'::jsonb),
        (v_inst, 'club', 'Leadership', 'Entrepreneurship Club', 'Ideate, plan and build innovative solutions.', NULL, '[]'::jsonb, FALSE, 10, '{"icon": "lightbulb_outline", "tint": "#FFFBEB", "color": "#D97706"}'::jsonb),

        -- Arts & Culture (10 cards)
        (v_inst, 'arts_culture', 'Music', 'Music', 'Vocal and instrumental training.', '/api/v1/public/media-asset/life_highlight_guitar.png', '["/api/v1/public/media-asset/life_highlight_guitar.png", "/api/v1/public/media-asset/arts_troupe_dance.png", "/api/v1/public/media-asset/cocurr_painting.png", "/api/v1/public/media-asset/cocurr_drama.png", "/api/v1/public/media-asset/clubs_camera.png"]'::jsonb, TRUE, 1, '{"icon": "music_note", "tint": "#EFF6FF", "color": "#2563EB"}'::jsonb),
        (v_inst, 'arts_culture', 'Dance', 'Dance', 'Classical, folk and contemporary dance forms.', NULL, '[]'::jsonb, FALSE, 2, '{"icon": "accessibility_new", "tint": "#FFFBEB", "color": "#D97706"}'::jsonb),
        (v_inst, 'arts_culture', 'Drama', 'Theatre & Drama', 'Acting, stagecraft and script performances.', NULL, '[]'::jsonb, FALSE, 3, '{"icon": "theater_comedy", "tint": "#F5F3FF", "color": "#7C3AED"}'::jsonb),
        (v_inst, 'arts_culture', 'Visual', 'Visual Arts', 'Painting, sketching, craft and creative design.', NULL, '[]'::jsonb, FALSE, 4, '{"icon": "palette", "tint": "#ECFDF5", "color": "#10B981"}'::jsonb),
        (v_inst, 'arts_culture', 'Media', 'Photography', 'Explore the art of visual storytelling and digital media.', NULL, '[]'::jsonb, FALSE, 5, '{"icon": "photo_camera", "tint": "#FDF2F8", "color": "#DB2777"}'::jsonb),
        (v_inst, 'arts_culture', 'Media', 'Film & Media Arts', 'Short films, video production and editing.', NULL, '[]'::jsonb, FALSE, 6, '{"icon": "movie", "tint": "#ECFDF5", "color": "#059669"}'::jsonb),
        (v_inst, 'arts_culture', 'Heritage', 'Cultural Heritage', 'Explore and celebrate India''s rich art, music and traditions.', NULL, '[]'::jsonb, FALSE, 7, '{"icon": "account_balance", "tint": "#FFF1F2", "color": "#E11D48"}'::jsonb),
        (v_inst, 'arts_culture', 'Literary', 'Creative Writing', 'Poetry, stories, script writing and expression.', NULL, '[]'::jsonb, FALSE, 8, '{"icon": "edit_document", "tint": "#EFF6FF", "color": "#1D63DC"}'::jsonb),
        (v_inst, 'arts_culture', 'Visual', 'Art Exhibitions', 'Showcase of student artwork and creative projects.', NULL, '[]'::jsonb, FALSE, 9, '{"icon": "collections", "tint": "#FFFBEB", "color": "#D97706"}'::jsonb),
        (v_inst, 'arts_culture', 'Events', 'Cultural Events', 'School and inter-school cultural programmes and festivals.', NULL, '[]'::jsonb, FALSE, 10, '{"icon": "event", "tint": "#F5F3FF", "color": "#7C3AED"}'::jsonb),

        -- Community Service (8 initiatives)
        (v_inst, 'community_service', 'Environment', 'Environment Action', 'Tree plantation, clean-up drives and sustainable practices.', '/api/v1/public/media-asset/service_tree_planting.png', '["/api/v1/public/media-asset/service_tree_planting.png", "/api/v1/public/media-asset/service_teaching_kids.png", "/api/v1/public/media-asset/service_cleanup.png", "/api/v1/public/media-asset/service_hero_donation.png"]'::jsonb, TRUE, 1, '{"icon": "eco", "tint": "#ECFDF5", "color": "#16A34A"}'::jsonb),
        (v_inst, 'community_service', 'Health', 'Health & Wellness', 'Awareness campaigns, health check-up drives and well-being initiatives.', NULL, '[]'::jsonb, FALSE, 2, '{"icon": "favorite", "tint": "#FDF2F8", "color": "#E11D48"}'::jsonb),
        (v_inst, 'community_service', 'Education', 'Education Support', 'Mentoring, reading programmes and learning support for the community.', NULL, '[]'::jsonb, FALSE, 3, '{"icon": "menu_book", "tint": "#EFF6FF", "color": "#2563EB"}'::jsonb),
        (v_inst, 'community_service', 'Inclusion', 'Social Inclusion', 'Activities for an inclusive and equitable society.', NULL, '[]'::jsonb, FALSE, 4, '{"icon": "groups", "tint": "#FFFBEB", "color": "#D97706"}'::jsonb),
        (v_inst, 'community_service', 'Care', 'Care & Support', 'Visits to old-age homes, care centres and support for the needy.', NULL, '[]'::jsonb, FALSE, 5, '{"icon": "volunteer_activism", "tint": "#F5F3FF", "color": "#7C3AED"}'::jsonb),
        (v_inst, 'community_service', 'Water', 'Water & Cleanliness', 'Clean water, hygiene and sanitation awareness drives.', NULL, '[]'::jsonb, FALSE, 6, '{"icon": "water_drop", "tint": "#EFF6FF", "color": "#0284C7"}'::jsonb),
        (v_inst, 'community_service', 'Recycling', 'Waste Management', 'Reduce, reuse and recycle initiatives on and off campus.', NULL, '[]'::jsonb, FALSE, 7, '{"icon": "recycling", "tint": "#ECFDF5", "color": "#10B981"}'::jsonb),
        (v_inst, 'community_service', 'Animals', 'Animal Welfare', 'Awareness and support activities for animal care and protection.', NULL, '[]'::jsonb, FALSE, 8, '{"icon": "pets", "tint": "#FFF1F2", "color": "#DB2777"}'::jsonb),

        -- Educational Trips (8 types)
        (v_inst, 'trip', 'Heritage', 'Heritage & Culture', 'Visits to historical sites, monuments and cultural centres.', '/api/v1/public/media-asset/trips_planetarium.png', '["/api/v1/public/media-asset/trips_planetarium.png", "/api/v1/public/media-asset/trips_birdwatching.png", "/api/v1/public/media-asset/trips_industry.png", "/api/v1/public/media-asset/trips_monument.png"]'::jsonb, TRUE, 1, '{"icon": "account_balance", "tint": "#EFF6FF", "color": "#1D63DC"}'::jsonb),
        (v_inst, 'trip', 'STEM', 'Science & Technology', 'Exposure to science museums, research centres and innovation hubs.', NULL, '[]'::jsonb, FALSE, 2, '{"icon": "science", "tint": "#ECFDF5", "color": "#10B981"}'::jsonb),
        (v_inst, 'trip', 'Nature', 'Environment & Nature', 'Nature trails, national parks and eco-learning experiences.', NULL, '[]'::jsonb, FALSE, 3, '{"icon": "eco", "tint": "#F0FDF4", "color": "#16A34A"}'::jsonb),
        (v_inst, 'trip', 'Industry', 'Industry & Career', 'Visits to industries, workplaces and professional institutions.', NULL, '[]'::jsonb, FALSE, 4, '{"icon": "factory", "tint": "#FFFBEB", "color": "#D97706"}'::jsonb),
        (v_inst, 'trip', 'Outdoor', 'Adventure & Outdoor', 'Trekking, camping and outdoor learning programmes.', NULL, '[]'::jsonb, FALSE, 5, '{"icon": "terrain", "tint": "#FDF2F8", "color": "#E11D48"}'::jsonb),
        (v_inst, 'trip', 'Arts', 'Art & Creativity', 'Art galleries, craft centres and creative workshops.', NULL, '[]'::jsonb, FALSE, 6, '{"icon": "palette", "tint": "#EFF6FF", "color": "#2563EB"}'::jsonb),
        (v_inst, 'trip', 'Enrichment', 'Academic Enrichment', 'Subject-focused trips, exhibitions and live demonstrations.', NULL, '[]'::jsonb, FALSE, 7, '{"icon": "menu_book", "tint": "#ECFDF5", "color": "#059669"}'::jsonb),
        (v_inst, 'trip', 'Civic', 'Social & Civic Learning', 'Visits to civic institutions, NGOs and community projects.', NULL, '[]'::jsonb, FALSE, 8, '{"icon": "groups", "tint": "#F5F3FF", "color": "#7C3AED"}'::jsonb),

        -- Student Life (8 cards)
        (v_inst, 'student_life', 'Community', 'A Supportive Community', 'A friendly, inclusive and respectful environment for every learner.', '/api/v1/public/media-asset/acad_curriculum_scholastic.png', '["/api/v1/public/media-asset/acad_curriculum_scholastic.png", "/api/v1/public/media-asset/sports_action_football.png", "/api/v1/public/media-asset/life_highlight_guitar.png", "/api/v1/public/media-asset/fac_cafe_hero.png", "/api/v1/public/media-asset/gallery_library_girl.png"]'::jsonb, TRUE, 1, '{"icon": "groups", "tint": "#EFF6FF", "color": "#2563EB"}'::jsonb),
        (v_inst, 'student_life', 'Belonging', 'Friendships & Belonging', 'Build meaningful friendships and a sense of belonging.', NULL, '[]'::jsonb, FALSE, 2, '{"icon": "handshake", "tint": "#ECFDF5", "color": "#10B981"}'::jsonb),
        (v_inst, 'student_life', 'Care', 'Well-being & Care', 'Focus on physical, mental and emotional well-being with a caring support system.', NULL, '[]'::jsonb, FALSE, 3, '{"icon": "eco", "tint": "#F0FDF4", "color": "#16A34A"}'::jsonb),
        (v_inst, 'student_life', 'Balance', 'A Balanced Routine', 'A healthy balance of academics, activities, fitness and relaxation.', NULL, '[]'::jsonb, FALSE, 4, '{"icon": "schedule", "tint": "#FFFBEB", "color": "#D97706"}'::jsonb),
        (v_inst, 'student_life', 'Leadership', 'Leadership Opportunities', 'Take initiative, lead projects and make a positive impact on the school community.', NULL, '[]'::jsonb, FALSE, 5, '{"icon": "track_changes", "tint": "#FDF2F8", "color": "#E11D48"}'::jsonb),
        (v_inst, 'student_life', 'Growth', 'Personal Growth', 'Build confidence, discipline, independence and life skills.', NULL, '[]'::jsonb, FALSE, 6, '{"icon": "menu_book", "tint": "#EFF6FF", "color": "#1D63DC"}'::jsonb),
        (v_inst, 'student_life', 'Inclusion', 'Diversity & Inclusion', 'Celebrate different cultures, ideas and perspectives with respect.', NULL, '[]'::jsonb, FALSE, 7, '{"icon": "public", "tint": "#ECFDF5", "color": "#059669"}'::jsonb),
        (v_inst, 'student_life', 'Memories', 'Memorable Experiences', 'Events, trips, celebrations and everyday moments that create lasting memories.', NULL, '[]'::jsonb, FALSE, 8, '{"icon": "star", "tint": "#F5F3FF", "color": "#7C3AED"}'::jsonb);

    -- -------------------------------------------------------------------------
    -- 9. Gallery Albums & Media (Greenwood Campus Gallery Highlights.png)
    -- -------------------------------------------------------------------------
    DELETE FROM public.website_gallery_media WHERE institute_id = v_inst;
    DELETE FROM public.website_gallery_albums WHERE institute_id = v_inst;

    INSERT INTO public.website_gallery_albums (institute_id, slug, title, category, academic_session, description, cover_image_url, is_featured, sort_order)
    VALUES (v_inst, 'events-celebrations', 'Events & Celebrations', 'Events & Celebrations', '2025 – 2026', 'Annual Day, Cultural Fest, Republic Day and celebrations (320 Photos).', '/api/v1/public/media-asset/arts_troupe_dance.png', TRUE, 1) RETURNING id INTO v_alb1;
    INSERT INTO public.website_gallery_albums (institute_id, slug, title, category, academic_session, description, cover_image_url, is_featured, sort_order)
    VALUES (v_inst, 'sports-fitness', 'Sports & Fitness', 'Sports & Fitness', '2025 – 2026', 'Inter-house tournaments, swimming and athletics (246 Photos).', '/api/v1/public/media-asset/sports_action_football.png', TRUE, 2) RETURNING id INTO v_alb2;
    INSERT INTO public.website_gallery_albums (institute_id, slug, title, category, academic_session, description, cover_image_url, is_featured, sort_order)
    VALUES (v_inst, 'academic-activities', 'Academic Activities', 'Academic Activities', '2025 – 2026', 'Science labs, STEM fairs and library learning (198 Photos).', '/api/v1/public/media-asset/life_highlight_lab.png', TRUE, 3) RETURNING id INTO v_alb3;
    INSERT INTO public.website_gallery_albums (institute_id, slug, title, category, academic_session, description, cover_image_url, is_featured, sort_order)
    VALUES (v_inst, 'arts-culture', 'Arts & Culture', 'Arts & Culture', '2025 – 2026', 'Visual arts, drama and musical performances (176 Photos).', '/api/v1/public/media-asset/cocurr_painting.png', TRUE, 4) RETURNING id INTO v_alb4;
    INSERT INTO public.website_gallery_albums (institute_id, slug, title, category, academic_session, description, cover_image_url, is_featured, sort_order)
    VALUES (v_inst, 'community-service', 'Community Service', 'Community Service', '2025 – 2026', 'Green campus drives and outreach initiatives (98 Photos).', '/api/v1/public/media-asset/service_tree_planting.png', TRUE, 5) RETURNING id INTO v_alb5;
    INSERT INTO public.website_gallery_albums (institute_id, slug, title, category, academic_session, description, cover_image_url, is_featured, sort_order)
    VALUES (v_inst, 'educational-trips', 'Educational Trips', 'Educational Trips', '2025 – 2026', 'Heritage tours, planetarium and outdoor camps (142 Photos).', '/api/v1/public/media-asset/trips_monument.png', TRUE, 6) RETURNING id INTO v_alb6;

    INSERT INTO public.website_gallery_media (institute_id, album_id, media_url, caption, consent_verified, sort_order) VALUES
        (v_inst, v_alb3, '/api/v1/public/media-asset/life_highlight_lab.png', 'Chemistry & Science Lab Experimentation', TRUE, 1),
        (v_inst, v_alb1, '/api/v1/public/media-asset/arts_troupe_dance.png', 'Annual Cultural Fest Dance Performance', TRUE, 2),
        (v_inst, v_alb2, '/api/v1/public/media-asset/sports_hero_basketball.png', 'Inter-House Basketball Championship', TRUE, 3),
        (v_inst, v_alb1, '/api/v1/public/media-asset/events_republic_day.png', 'Republic Day Flag Celebration', TRUE, 4),
        (v_inst, v_alb5, '/api/v1/public/media-asset/service_tree_planting.png', 'Eco Club Tree Plantation Drive', TRUE, 5),
        (v_inst, v_alb4, '/api/v1/public/media-asset/cocurr_drama.png', 'Annual Theatre Production', TRUE, 6),
        (v_inst, v_alb3, '/api/v1/public/media-asset/gallery_library_girl.png', 'Quiet Research in the School Library', TRUE, 7),
        (v_inst, v_alb6, '/api/v1/public/media-asset/gallery_hill_trek.png', 'Outdoor Adventure & Nature Trail', TRUE, 8);

    -- -------------------------------------------------------------------------
    -- 10. Facilities (All 11 Categories with Rich Exact Sub-Features & Metadata)
    -- -------------------------------------------------------------------------
    DELETE FROM public.website_facilities WHERE institute_id = v_inst;

    INSERT INTO public.website_facilities (
        institute_id, slug, category, title, subtitle, summary, highlights, safety_notes, image_url, gallery_urls, is_featured, sort_order, metadata
    ) VALUES
    (v_inst, 'classrooms', 'classrooms', 'Smart & Student-Centric Classrooms', 'Classrooms',
     'Our classrooms are designed to create a focused, inclusive and inspiring learning environment, blending modern infrastructure with technology to support interactive and effective learning.',
     '["Enhances student engagement and participation", "Supports digital and experiential learning", "Provides a comfortable and distraction-free environment", "Encourages collaboration and critical thinking", "Caters to diverse learning needs and styles"]'::jsonb,
     'Ergonomic age-appropriate seating, air-conditioned rooms and high natural ventilation.',
     '/api/v1/public/media-asset/fac_smart_classroom_teacher.png',
     '["/api/v1/public/media-asset/fac_card_classrooms.png", "/api/v1/public/media-asset/fac_classroom_digital.png", "/api/v1/public/media-asset/acad_curriculum_scholastic.png", "/api/v1/public/media-asset/fac_smart_classroom_teacher.png", "/api/v1/public/media-asset/fac_classroom_kindergarten.png"]'::jsonb,
     TRUE, 1,
     '{
        "card_image": "/api/v1/public/media-asset/fac_card_classrooms.png",
        "card_summary": "Spacious, well-ventilated smart classrooms for engaging learning.",
        "features": [
            {"title": "Smart Learning", "desc": "Interactive smart boards for engaging lessons.", "icon": "cast_for_education", "tint": "#EFF6FF", "color": "#2563EB"},
            {"title": "Comfortable Seating", "desc": "Ergonomic, age-appropriate and spacious seating.", "icon": "chair", "tint": "#ECFDF5", "color": "#10B981"},
            {"title": "Well-lit & Ventilated", "desc": "Bright, airy classrooms with natural light and proper ventilation.", "icon": "wb_sunny", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"title": "Climate Controlled", "desc": "Air-conditioned classrooms for a comfortable learning environment.", "icon": "ac_unit", "tint": "#FFFBEB", "color": "#D97706"},
            {"title": "Digital Connectivity", "desc": "High-speed, secure internet for seamless learning.", "icon": "wifi", "tint": "#FDF2F8", "color": "#DB2777"},
            {"title": "Collaborative Spaces", "desc": "Flexible layouts for group work, discussions and projects.", "icon": "groups", "tint": "#F5F3FF", "color": "#6D28D9"},
            {"title": "Safe & Inclusive", "desc": "Child-friendly, accessible and inclusive for every learner.", "icon": "eco", "tint": "#ECFDF5", "color": "#16A34A"},
            {"title": "Learning Resources", "desc": "Audio-visual tools and digital content to enrich the learning experience.", "icon": "menu_book", "tint": "#EFF6FF", "color": "#1D63DC"}
        ],
        "glance": [
            {"value": "60+", "label": "Classrooms", "icon": "cast_for_education", "tint": "#EFF6FF", "color": "#2563EB"},
            {"value": "Up to 40", "label": "Students per Class", "icon": "groups", "tint": "#ECFDF5", "color": "#10B981"},
            {"value": "100%", "label": "Smart Classrooms", "icon": "tv", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"value": "AC", "label": "Enabled", "icon": "ac_unit", "tint": "#EFF6FF", "color": "#0284C7"}
        ],
        "tour_thumb": "/api/v1/public/media-asset/fac_card_classrooms.png",
        "tour_caption": "Take a virtual tour of our smart classrooms."
     }'::jsonb),
    (v_inst, 'laboratories', 'laboratories', 'Advanced Laboratories at Greenwood', 'Laboratories',
     'Our laboratories provide students with the right tools, resources and a safe environment to explore concepts, conduct experiments and develop scientific temper, analytical thinking and problem-solving skills.',
     '["Well-equipped and subject-specific labs", "Modern instruments and digital tools", "Safe, supervised and student-friendly environment", "Hands-on and activity-based learning", "Support for research, projects and competitions"]'::jsonb,
     'Safety protocols and trained lab staff • Proper ventilation and ergonomic workspaces • First-aid and emergency preparedness • Regular maintenance and equipment calibration',
     '/api/v1/public/media-asset/fac_lab_science.png',
     '["/api/v1/public/media-asset/fac_card_labs.png", "/api/v1/public/media-asset/fac_card_computer_lab.png", "/api/v1/public/media-asset/fac_lab_science.png", "/api/v1/public/media-asset/fac_lab_3dprinter.png", "/api/v1/public/media-asset/fac_lab_anatomy.png"]'::jsonb,
     TRUE, 2,
     '{
        "card_image": "/api/v1/public/media-asset/fac_card_labs.png",
        "card_summary": "Well-equipped labs for hands-on learning in Science, Computer and more.",
        "labs_grid": [
            {"title": "Science Laboratory", "desc": "Explore concepts in Physics, Chemistry and Biology.", "icon": "science", "image": "/api/v1/public/media-asset/fac_lab_science.png"},
            {"title": "Computer Laboratory", "desc": "Modern, high-speed computer labs for coding, digital skills and innovation.", "icon": "computer", "image": "/api/v1/public/media-asset/fac_lab_computer.png"},
            {"title": "Atal Tinkering Lab", "desc": "A creative space for innovation, prototyping and hands-on STEM learning.", "icon": "build", "image": "/api/v1/public/media-asset/fac_lab_atal.png"},
            {"title": "Innovation Lab", "desc": "Explore emerging technologies like AI, robotics, 3D design and VR/AR.", "icon": "lightbulb_outline", "image": "/api/v1/public/media-asset/fac_lab_vr.png"}
        ],
        "outcomes": ["Conceptual Understanding", "Analytical & Critical Thinking", "Problem Solving", "Creativity & Innovation", "Real-world Application"],
        "glance": [
            {"value": "4+", "label": "Specialized Labs", "icon": "science", "tint": "#EFF6FF", "color": "#2563EB"},
            {"value": "100%", "label": "Safety Compliant", "icon": "verified_user", "tint": "#ECFDF5", "color": "#10B981"},
            {"value": "High-Speed", "label": "Internet", "icon": "computer", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"value": "Project &", "label": "Innovation Support", "icon": "settings", "tint": "#EFF6FF", "color": "#1D63DC"}
        ]
     }'::jsonb),
    (v_inst, 'library', 'library', 'The Greenwood Library', 'Library',
     'Our library is a vibrant hub for reading, learning and discovery, offering a diverse collection of books and digital resources to support academic growth, curiosity and independent learning.',
     '["Builds a strong reading habit", "Enhances knowledge and vocabulary", "Supports research and project work", "Encourages creativity and critical thinking", "Fosters independent learning"]'::jsonb,
     'Calm supervised study hall with dedicated digital research stations.',
     '/api/v1/public/media-asset/fac_lib_hero_girl.png',
     '["/api/v1/public/media-asset/fac_card_library.png", "/api/v1/public/media-asset/gallery_library_girl.png", "/api/v1/public/media-asset/fac_lib_hero_girl.png", "/api/v1/public/media-asset/fac_lib_computers.png", "/api/v1/public/media-asset/fac_lib_kids_corner.png"]'::jsonb,
     TRUE, 3,
     '{
        "card_image": "/api/v1/public/media-asset/fac_card_library.png",
        "card_summary": "A rich collection of books, digital resources and a quiet study space.",
        "resources": [
            {"title": "Books & Print Resources", "desc": "A wide range of fiction, non-fiction, reference and subject books.", "icon": "menu_book", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"title": "Digital Library", "desc": "E-books, online journals and trusted learning platforms.", "icon": "computer", "tint": "#ECFDF5", "color": "#10B981"},
            {"title": "Magazines & Periodicals", "desc": "Current affairs, science, education and general interest.", "icon": "newspaper", "tint": "#FFFBEB", "color": "#D97706"},
            {"title": "Audio-Visual Resources", "desc": "Educational videos, documentaries and learning media.", "icon": "play_circle", "tint": "#FDF2F8", "color": "#DB2777"}
        ],
        "services": ["Book Issue & Return", "Book Reservation", "Reading Areas", "Digital Access", "Reading Programmes", "Author Talks & Events"],
        "glance": [
            {"value": "25,000+", "label": "Books", "icon": "menu_book", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"value": "5,000+", "label": "E-Resources", "icon": "computer", "tint": "#ECFDF5", "color": "#10B981"},
            {"value": "100+", "label": "Magazines & Periodicals", "icon": "newspaper", "tint": "#FDF2F8", "color": "#DB2777"},
            {"value": "60", "label": "Reading Seats", "icon": "groups", "tint": "#EFF6FF", "color": "#2563EB"}
        ],
        "timings": [
            {"day": "Monday – Friday", "hours": "08:00 AM – 04:30 PM"},
            {"day": "Saturday", "hours": "09:00 AM – 01:00 PM"},
            {"day": "Sunday & Holidays", "hours": "Closed"}
        ],
        "collections": [
            {"title": "Science Explorer", "image": "/api/v1/public/media-asset/book_science_explorer.png"},
            {"title": "Great Indian Leaders", "image": "/api/v1/public/media-asset/book_indian_leaders.png"},
            {"title": "World Classics", "image": "/api/v1/public/media-asset/book_world_classics.png"},
            {"title": "Young Readers", "image": "/api/v1/public/media-asset/book_young_readers.png"}
        ]
     }'::jsonb),
    (v_inst, 'sports', 'sports', 'Sports at Greenwood', 'Sports Facilities',
     'Our comprehensive sports facilities provide students with opportunities to stay fit, develop sports skills, learn teamwork and build a spirit of sportsmanship through regular training and competitions.',
     '["Indoor and outdoor sports infrastructure", "Professional coaching and regular training", "Intra-house, inter-school and district competitions", "Focus on fitness, discipline and teamwork", "Opportunities for talent identification and growth"]'::jsonb,
     'Trained coaches, first-aid kits and supervised swimming pool with certified lifeguards.',
     '/api/v1/public/media-asset/sports_action_football.png',
     '["/api/v1/public/media-asset/sports_action_football.png", "/api/v1/public/media-asset/sports_fac_basketball.png", "/api/v1/public/media-asset/sports_action_cricket.png", "/api/v1/public/media-asset/sports_action_swimming.png", "/api/v1/public/media-asset/fac_sports_track.png"]'::jsonb,
     TRUE, 4,
     '{
        "card_image": "/api/v1/public/media-asset/fac_card_sports.png",
        "card_summary": "Extensive indoor and outdoor sports infrastructure for fitness and teamwork.",
        "disciplines": ["Football", "Basketball", "Cricket", "Badminton", "Tennis", "Volleyball", "Athletics", "Swimming", "Table Tennis", "Chess", "Yoga & Fitness", "Other Sports (Kabaddi, Kho-Kho, etc.)"],
        "benefits": ["Builds physical fitness", "Develops teamwork", "Improves focus & discipline", "Boosts confidence", "Encourages a healthy lifestyle"],
        "infrastructure": [
            {"title": "Multipurpose Playground", "desc": "For football, cricket, athletics and outdoor games.", "image": "/api/v1/public/media-asset/sports_fac_football.png"},
            {"title": "Indoor Sports Complex", "desc": "For basketball, badminton, table tennis and other indoor activities.", "image": "/api/v1/public/media-asset/sports_fac_indoor.png"},
            {"title": "Swimming Pool", "desc": "A well-maintained pool with safety and trained supervision.", "image": "/api/v1/public/media-asset/sports_fac_pool.png"},
            {"title": "Fitness & Training Zone", "desc": "Modern gym and fitness equipment for overall well-being.", "image": "/api/v1/public/media-asset/fac_sports_gym.png"}
        ]
     }'::jsonb),
    (v_inst, 'arts-spaces', 'arts_spaces', 'Creativity & Culture at Greenwood', 'Arts & Culture Spaces',
     'Our arts and culture spaces provide a vibrant platform for students to explore their talents, express themselves, celebrate diversity and develop confidence, creativity and cultural awareness.',
     '["Well-equipped, purpose-built creative spaces", "Professional guidance from experienced instructors", "Opportunities for stage performances and exhibitions", "Celebration of India''s rich and diverse cultural heritage", "Regular inter-house and inter-school competitions"]'::jsonb,
     'Acoustic-treated rehearsal spaces and auditorium safety exits.',
     '/api/v1/public/media-asset/arts_troupe_dance.png',
     '["/api/v1/public/media-asset/life_highlight_guitar.png", "/api/v1/public/media-asset/cocurr_drama.png", "/api/v1/public/media-asset/cocurr_painting.png", "/api/v1/public/media-asset/arts_troupe_dance.png", "/api/v1/public/media-asset/events_republic_day.png"]'::jsonb,
     TRUE, 5,
     '{
        "card_image": "/api/v1/public/media-asset/fac_card_auditorium.png",
        "card_summary": "Auditorium, music, dance and art rooms to nurture creativity and talent.",
        "spaces": [
            {"title": "Auditorium", "desc": "A fully equipped venue for performances, events and cultural programmes.", "icon": "theater_comedy", "image": "/api/v1/public/media-asset/fac_arts_auditorium.png"},
            {"title": "Music Room", "desc": "A dedicated space for vocal and instrumental music training.", "icon": "music_note", "image": "/api/v1/public/media-asset/fac_arts_music_room.png"},
            {"title": "Dance Studio", "desc": "A spacious studio for classical, contemporary and folk dance forms.", "icon": "accessibility_new", "image": "/api/v1/public/media-asset/fac_arts_dance_studio.png"},
            {"title": "Art & Craft Room", "desc": "A creative space for painting, sculpture, craft and design activities.", "icon": "palette", "image": "/api/v1/public/media-asset/fac_arts_craft_room.png"}
        ],
        "programmes": ["Music", "Dance", "Visual Arts", "Theatre & Drama", "Film & Media", "Cultural Celebrations"],
        "glance": [
            {"value": "1", "label": "Auditorium", "icon": "theater_comedy", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"value": "1", "label": "Music Room", "icon": "music_note", "tint": "#ECFDF5", "color": "#10B981"},
            {"value": "1", "label": "Dance Studio", "icon": "accessibility_new", "tint": "#FDF2F8", "color": "#DB2777"},
            {"value": "1", "label": "Art & Craft Room", "icon": "palette", "tint": "#FFFBEB", "color": "#D97706"}
        ]
     }'::jsonb),
    (v_inst, 'technology', 'technology', 'Digital Learning at Greenwood', 'Technology & ICT',
     'Our Technology & ICT facilities integrate modern hardware, software and digital learning tools to enhance teaching, learning and collaboration, and to prepare students with essential skills for a digital world.',
     '["Modern and well-equipped computer infrastructure", "Smart, interactive and technology-enabled classrooms", "Access to digital learning platforms and e-resources", "Focus on coding, robotics and innovative technologies", "A secure, safe and responsible digital environment"]'::jsonb,
     'Enterprise firewall, content filtering and supervised digital citizenship.',
     '/api/v1/public/media-asset/fac_tech_hero.png',
     '["/api/v1/public/media-asset/fac_card_computer_lab.png", "/api/v1/public/media-asset/fac_lab_atal.png", "/api/v1/public/media-asset/fac_lab_vr.png", "/api/v1/public/media-asset/fac_tech_coding.png", "/api/v1/public/media-asset/acad_support_enrichment.png"]'::jsonb,
     TRUE, 6,
     '{
        "card_image": "/api/v1/public/media-asset/fac_card_computer_lab.png",
        "card_summary": "Modern computer labs, high-speed internet and smart learning tools.",
        "features": [
            {"title": "Computer Labs", "desc": "Well-equipped labs with updated systems for hands-on learning.", "icon": "computer", "tint": "#EFF6FF", "color": "#2563EB"},
            {"title": "High-Speed Connectivity", "desc": "Secure, high-speed internet across the campus.", "icon": "wifi", "tint": "#ECFDF5", "color": "#10B981"},
            {"title": "Smart Classrooms", "desc": "Interactive displays and digital tools for engaging lessons.", "icon": "cast_for_education", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"title": "Learning Platforms", "desc": "School ERP, LMS and digital resources for anytime, anywhere learning.", "icon": "menu_book", "tint": "#FFFBEB", "color": "#D97706"},
            {"title": "Cloud & Collaboration", "desc": "Safe and structured tools for assignments, projects and teamwork.", "icon": "cloud", "tint": "#FDF2F8", "color": "#DB2777"},
            {"title": "Cyber Safety", "desc": "Robust security, safe usage practices and regular digital awareness.", "icon": "verified_user", "tint": "#EFF6FF", "color": "#1D63DC"},
            {"title": "Emerging Technologies", "desc": "Exposure to coding, robotics, AI and other future-ready technologies.", "icon": "memory", "tint": "#ECFDF5", "color": "#16A34A"},
            {"title": "Technical Support", "desc": "Dedicated IT support for smooth and reliable learning operations.", "icon": "settings", "tint": "#F5F3FF", "color": "#6D28D9"}
        ],
        "impact": ["Builds digital literacy", "Enhances problem-solving", "Encourages innovation", "Supports collaborative learning", "Prepares for future careers"],
        "glance": [
            {"value": "3", "label": "Computer Labs", "icon": "computer", "tint": "#EFF6FF", "color": "#2563EB"},
            {"value": "150+", "label": "Computers", "icon": "groups", "tint": "#ECFDF5", "color": "#10B981"},
            {"value": "Wi-Fi", "label": "Enabled Campus", "icon": "wifi", "tint": "#FDF2F8", "color": "#DB2777"},
            {"value": "20+", "label": "Smart Classrooms", "icon": "cast_for_education", "tint": "#F5F3FF", "color": "#7C3AED"}
        ],
        "initiatives": ["Coding & Computational Thinking", "Robotics & STEM Projects", "AI & Emerging Technologies", "Digital Literacy Programmes", "Cyber Safety & Digital Well-being", "Teacher Digital Empowerment"]
     }'::jsonb),
    (v_inst, 'health-safety', 'health_safety', 'Student Well-being & Safety at Greenwood', 'Health & Safety',
     'We are committed to providing a healthy, secure and supportive campus environment with comprehensive health care, safety measures and well-being programmes for all students.',
     '["Comprehensive health care and first-aid support", "Focus on physical and mental well-being", "Robust safety, security and emergency preparedness", "A safe, inclusive and student-friendly campus", "Regular health checks, safety drills and awareness programmes"]'::jsonb,
     'On-campus infirmary with full-time qualified nurse, doctor on call, fire hydrants and scheduled evacuation drills.',
     '/api/v1/public/media-asset/fac_health_hero.png',
     '["/api/v1/public/media-asset/fac_card_infirmary.png", "/api/v1/public/media-asset/fac_health_checkup.png", "/api/v1/public/media-asset/fac_health_yoga.png", "/api/v1/public/media-asset/fac_health_fire_drill.png", "/api/v1/public/media-asset/fac_health_assembly.png"]'::jsonb,
     TRUE, 7,
     '{
        "card_image": "/api/v1/public/media-asset/fac_card_infirmary.png",
        "card_summary": "On-campus medical care, first aid and a safe, child-friendly environment.",
        "services": [
            {"title": "Medical Care", "desc": "On-campus infirmary with a qualified nurse and doctor on call.", "icon": "local_hospital", "tint": "#FDF2F8", "color": "#E11D48"},
            {"title": "Health & Wellness", "desc": "Regular health check-ups, health awareness and wellness programmes.", "icon": "favorite", "tint": "#ECFDF5", "color": "#10B981"},
            {"title": "Counselling Support", "desc": "Trained counsellors for emotional, social and academic well-being.", "icon": "groups", "tint": "#EFF6FF", "color": "#2563EB"},
            {"title": "Nutrition & Hygiene", "desc": "Safe, hygienic and nutritious food with regular quality checks.", "icon": "restaurant", "tint": "#FFFBEB", "color": "#D97706"}
        ],
        "wellbeing_programs": ["Mental Well-being", "Physical Fitness", "Life Skills & Resilience", "Healthy Habits", "Bullying Prevention", "Safety Awareness"],
        "safety_measures": ["CCTV Surveillance", "Controlled Campus Access", "Visitor Management", "Fire Safety Systems", "Regular Safety Drills", "Child Protection Policy"],
        "glance": [
            {"value": "1", "label": "Infirmary", "icon": "local_hospital", "tint": "#FDF2F8", "color": "#E11D48"},
            {"value": "Doctor", "label": "on Call", "icon": "medical_services", "tint": "#ECFDF5", "color": "#10B981"},
            {"value": "Trained", "label": "Counsellors", "icon": "groups", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"value": "CCTV", "label": "Enabled Campus", "icon": "videocam", "tint": "#EFF6FF", "color": "#2563EB"}
        ],
        "emergency_readiness": [
            {"title": "Fire Safety", "desc": "Fire alarms, extinguishers and regular drills"},
            {"title": "Evacuation Plan", "desc": "Clearly marked exits and assembly points"},
            {"title": "First Aid", "desc": "Trained staff and well-stocked first-aid kits"},
            {"title": "Emergency Contact", "desc": "Immediate response and parent intimation through the school ERP"}
        ]
     }'::jsonb),
    (v_inst, 'transport', 'transport', 'Safe & Reliable Transport at Greenwood', 'Transport',
     'Our school transport service provides a comfortable, punctual and secure commute, managed by trained staff with a strong focus on student safety, care and convenience.',
     '["Student safety as the top priority", "GPS-enabled and monitored vehicles", "Trained drivers and dedicated attendants", "Regular maintenance and fitness checks", "Structured routes with defined pick-up and drop points"]'::jsonb,
     'Speed-governed buses, CCTV, verified drivers & female attendants on board.',
     '/api/v1/public/media-asset/fac_card_buses.png',
     '["/api/v1/public/media-asset/fac_card_buses.png", "/api/v1/public/media-asset/fac_transport_inside.png", "/api/v1/public/media-asset/fac_transport_gps.png", "/api/v1/public/media-asset/fac_transport_driver.png", "/api/v1/public/media-asset/fac_transport_escort.png"]'::jsonb,
     TRUE, 8,
     '{
        "card_image": "/api/v1/public/media-asset/fac_card_buses.png",
        "card_summary": "A safe, reliable and well-managed school transport service.",
        "services": [
            {"title": "Wide Route Network", "desc": "Well-planned routes covering key areas around the school.", "icon": "location_on", "tint": "#EFF6FF", "color": "#2563EB"},
            {"title": "Punctual & Reliable", "desc": "On-time pick-up and drop, aligned with the school timetable.", "icon": "event_available", "tint": "#ECFDF5", "color": "#10B981"},
            {"title": "Trained & Caring Staff", "desc": "Experienced drivers and attendants dedicated to student safety.", "icon": "groups", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"title": "Well-Maintained Fleet", "desc": "Modern, comfortable and regularly inspected buses.", "icon": "directions_bus", "tint": "#FFFBEB", "color": "#D97706"}
        ],
        "safety_measures": ["GPS Tracking & Live Updates", "Verified Drivers & Attendants", "First-Aid on Board", "Speed Monitoring", "Regular Fitness & Maintenance", "Conformity with Safety Norms"],
        "info_cards": [
            {"title": "Route & Stop Information", "desc": "View area-wise routes, stops and approximate timings.", "cta": "View Routes", "route": "/contact"},
            {"title": "Transport Guidelines", "desc": "Important rules and safety guidelines for students and parents.", "cta": "View Guidelines", "route": "/about/policies"},
            {"title": "Transport Helpdesk", "desc": "For route queries, changes or any transport-related assistance.", "cta": "Contact Transport Desk", "route": "/contact"}
        ],
        "glance": [
            {"value": "25+", "label": "School Buses", "icon": "directions_bus", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"value": "20+", "label": "Routes", "icon": "route", "tint": "#ECFDF5", "color": "#10B981"},
            {"value": "Trained", "label": "Drivers & Attendants", "icon": "groups", "tint": "#EFF6FF", "color": "#2563EB"},
            {"value": "GPS", "label": "Enabled Fleet", "icon": "verified", "tint": "#EFF6FF", "color": "#1D63DC"}
        ],
        "important_notes": [
            "Transport is available on selected routes, subject to seat availability.",
            "Route details, stops and timings are managed by the school.",
            "Students must follow the transport rules and the instructions of the driver and attendant at all times.",
            "Any change in transport requirement (e.g., route, stop, pickup/drop) should be requested through the school ERP/transport desk."
        ]
     }'::jsonb),
    (v_inst, 'cafeteria', 'cafeteria', 'Healthy & Nutritious Dining at Greenwood', 'Cafeteria',
     'Our cafeteria provides fresh, wholesome and hygienic meals in a comfortable and friendly environment, promoting healthy eating habits and overall well-being among students.',
     '["Hygienic, safe and well-maintained kitchen and dining area", "Nutritious, balanced and age-appropriate meals", "Regular menu planning by nutrition experts", "Adherence to strict food safety standards", "Comfortable and inclusive dining environment"]'::jsonb,
     'FSSAI-compliant kitchen and food handling • Regular hygiene and safety inspections • Trained and certified kitchen staff • Use of safe, quality and approved food ingredients • Periodic review of menu and nutrition value',
     '/api/v1/public/media-asset/fac_cafe_hero.png',
     '["/api/v1/public/media-asset/fac_card_classrooms.png", "/api/v1/public/media-asset/fac_cafe_hero.png", "/api/v1/public/media-asset/fac_cafe_serving.png", "/api/v1/public/media-asset/fac_cafe_hero.png"]'::jsonb,
     TRUE, 9,
     '{
        "card_image": "/api/v1/public/media-asset/fac_cafe_hero.png",
        "card_summary": "A clean, healthy and welcoming dining space with nutritious balanced meals.",
        "features": [
            {"title": "Spacious Dining Area", "desc": "Clean, well-ventilated and comfortable seating for students.", "icon": "groups", "tint": "#EFF6FF", "color": "#2563EB"},
            {"title": "Nutritious & Balanced Meals", "desc": "Wholesome and age-appropriate meal options.", "icon": "restaurant", "tint": "#ECFDF5", "color": "#10B981"},
            {"title": "Hygienic & Safe", "desc": "Strict food safety and hygiene practices at every step.", "icon": "eco", "tint": "#F0FDF4", "color": "#16A34A"},
            {"title": "Quality & Variety", "desc": "Tasty, diverse and seasonal menu options.", "icon": "fastfood", "tint": "#FFFBEB", "color": "#D97706"}
        ],
        "food_philosophy": ["Nutritious & balanced meals", "Fresh and quality ingredients", "Limited oil, sugar and processed food", "Seasonal and locally sourced produce", "Supports healthy habits"],
        "weekly_menu": [
            {"day": "Mon", "dish": "Mixed Veg, Roti,\nRice, Salad & Fruit", "image": "/api/v1/public/media-asset/fac_cafe_mon.png"},
            {"day": "Tue", "dish": "Veg Pulao,\nRaita, Salad & Fruit", "image": "/api/v1/public/media-asset/fac_cafe_tue.png"},
            {"day": "Wed", "dish": "Chole, Poori,\nSalad & Fruit", "image": "/api/v1/public/media-asset/fac_cafe_wed.png"},
            {"day": "Thu", "dish": "Idli, Sambar,\nChutney & Fruit", "image": "/api/v1/public/media-asset/fac_cafe_thu.png"},
            {"day": "Fri", "dish": "Veg Pasta,\nGarlic Bread & Fruit", "image": "/api/v1/public/media-asset/fac_cafe_fri.png"}
        ],
        "glance": [
            {"value": "350+", "label": "Seating Capacity", "icon": "groups", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"value": "5 Days", "label": "a Week Service", "icon": "restaurant_menu", "tint": "#ECFDF5", "color": "#10B981"},
            {"value": "Nutritious", "label": "& Balanced Menu", "icon": "eco", "tint": "#FDF2F8", "color": "#DB2777"},
            {"value": "Hygiene &", "label": "Food Safety Compliant", "icon": "restaurant", "tint": "#EFF6FF", "color": "#2563EB"}
        ],
        "allergy_note": "Special dietary considerations (e.g., allergies or medical requirements) can be requested by parents through the school ERP/administration."
     }'::jsonb),
    (v_inst, 'campus-security', 'campus_security', 'A Safe, Inclusive & Well-Planned Campus', 'Campus & Security',
     'Our campus offers a spacious, green and student-friendly environment with robust security systems, ensuring the safety, comfort and well-being of every learner.',
     '["Safe and secure campus with multiple layers of security", "Spacious, green and pollution-free environment", "Modern, inclusive and student-friendly facilities", "24×7 monitoring and quick emergency response", "Regular safety drills and compliance with regulations"]'::jsonb,
     '24×7 CCTV monitoring across key zones, controlled gate entry, visitor badges and trained security staff.',
     '/api/v1/public/media-asset/home_about_campus.png',
     '["/api/v1/public/media-asset/home_about_campus.png", "/api/v1/public/media-asset/fac_campus_walkway.png", "/api/v1/public/media-asset/fac_campus_lawn.png", "/api/v1/public/media-asset/fac_campus_courtyard.png", "/api/v1/public/media-asset/journey_2025_modern.png"]'::jsonb,
     TRUE, 10,
     '{
        "card_image": "/api/v1/public/media-asset/home_about_campus.png",
        "card_summary": "Spacious 10+ acre green campus with 24×7 security and barrier-free access.",
        "infrastructure": [
            {"title": "Green & Spacious Campus", "desc": "Clean, green and well-maintained surroundings.", "icon": "park", "tint": "#ECFDF5", "color": "#16A34A"},
            {"title": "Modern Infrastructure", "desc": "Well-equipped buildings and student facilities.", "icon": "domain", "tint": "#EFF6FF", "color": "#2563EB"},
            {"title": "Inclusive & Accessible", "desc": "Ramps, lifts and accessible facilities for all learners.", "icon": "accessible", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"title": "Sustainable Campus", "desc": "Eco-friendly practices for a cleaner and greener environment.", "icon": "eco", "tint": "#F0FDF4", "color": "#10B981"},
            {"title": "Well-Maintained Facilities", "desc": "Regular upkeep for a safe and comfortable campus.", "icon": "settings", "tint": "#EFF6FF", "color": "#1D63DC"}
        ],
        "security_measures": ["CCTV Surveillance", "Controlled Campus Access", "Trained Security Staff", "Visitor Management", "Emergency Response System", "Regular Safety Audits & Drills"],
        "campus_stats": [
            {"value": "10+ Acres", "label": "Campus Area", "icon": "domain"},
            {"value": "Multiple", "label": "Academic Blocks", "icon": "apartment"},
            {"value": "Green & Open", "label": "Spaces", "icon": "park"},
            {"value": "Dedicated", "label": "Parking", "icon": "local_parking"},
            {"value": "Barrier-Free", "label": "Access", "icon": "accessible"},
            {"value": "24×7", "label": "Campus Security", "icon": "verified_user"}
        ],
        "security_glance": [
            {"value": "CCTV", "label": "Coverage (Key Areas)", "icon": "videocam", "tint": "#F5F3FF", "color": "#7C3AED"},
            {"value": "Trained", "label": "Security Personnel", "icon": "shield", "tint": "#ECFDF5", "color": "#10B981"},
            {"value": "Visitor", "label": "Management in Place", "icon": "badge", "tint": "#FDF2F8", "color": "#DB2777"},
            {"value": "Emergency", "label": "Preparedness & Drills", "icon": "verified_user", "tint": "#EFF6FF", "color": "#2563EB"}
        ],
        "policies": [
            "Campus Safety & Security Policy",
            "Visitor & Access Control Policy",
            "Emergency & Evacuation Plan",
            "Child Protection & Safe Campus Policy",
            "Sustainability & Green Campus Initiatives"
        ]
     }'::jsonb);

    -- -------------------------------------------------------------------------
    -- 11. Admission Document Requirements (Step 5: All 8 Exact Rows)
    -- -------------------------------------------------------------------------
    DELETE FROM public.admission_document_requirements WHERE institute_id = v_inst;
    INSERT INTO public.admission_document_requirements (
        institute_id, doc_code, doc_label, description, is_mandatory, sort_order
    ) VALUES
        (v_inst, 'student_photo', 'Student Photograph', 'Recent passport size colour photo (white or light background)', TRUE, 1),
        (v_inst, 'birth_certificate', 'Birth Certificate', 'Proof of date of birth (Municipal / Government issued)', TRUE, 2),
        (v_inst, 'previous_report_card', 'Previous Class Report Card', 'Last academic year''s report card / marksheet', TRUE, 3),
        (v_inst, 'address_proof', 'Address Proof', 'Aadhaar Card / Utility Bill / Rent Agreement (Parent/Guardian)', TRUE, 4),
        (v_inst, 'aadhaar_student', 'Aadhaar Card (Student)', 'Aadhaar card of the applicant (if available)', TRUE, 5),
        (v_inst, 'aadhaar_parent', 'Aadhaar Card (Parent/Guardian)', 'Aadhaar card of father / mother / guardian', FALSE, 6),
        (v_inst, 'caste_certificate', 'Caste Certificate', '(If applicable)', FALSE, 7),
        (v_inst, 'medical_certificate', 'Medical / Fitness Certificate', '(If required by the school)', FALSE, 8);

    -- -------------------------------------------------------------------------
    -- 12. Fee Structure (Classes I to XII matching Greenwood Public School Fee Structure.png)
    -- -------------------------------------------------------------------------
    DELETE FROM public.student_fee_structures WHERE institute_id = v_inst;
    INSERT INTO public.student_fee_structures (
        institute_id, fee_name, fee_type, class_grade, billing_cycle, amount, description, is_mandatory, frequency_type, status
    ) VALUES
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class I', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class I', 'yearly', 12000, 'Includes academic resources, activities & exams', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class I', 'quarterly', 18000, 'Payable quarterly (4 quarters per year)', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class II', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class II', 'yearly', 12000, 'Includes academic resources & activities', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class II', 'quarterly', 18000, 'Payable quarterly', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class III', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class III', 'yearly', 12000, 'Includes academic resources & activities', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class III', 'quarterly', 19500, 'Payable quarterly', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class IV', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class IV', 'yearly', 12000, 'Includes academic resources & activities', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class IV', 'quarterly', 19500, 'Payable quarterly', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class V', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class V', 'yearly', 12000, 'Includes academic resources & activities', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class V', 'quarterly', 21000, 'Payable quarterly', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class VI', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class VI', 'yearly', 14000, 'Includes lab & library resources', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class VI', 'quarterly', 21000, 'Payable quarterly', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class VII', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class VII', 'yearly', 14000, 'Includes lab & library resources', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class VII', 'quarterly', 22500, 'Payable quarterly', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class VIII', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class VIII', 'yearly', 14000, 'Includes lab & library resources', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class VIII', 'quarterly', 22500, 'Payable quarterly', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class IX', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class IX', 'yearly', 16000, 'Includes STEM labs & board exam prep', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class IX', 'quarterly', 24000, 'Payable quarterly', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class X', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class X', 'yearly', 16000, 'Includes STEM labs & board exam prep', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class X', 'quarterly', 24000, 'Payable quarterly', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class XI (Science)', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class XI (Science)', 'yearly', 18000, 'Includes Physics/Chemistry/Bio/CS labs', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class XI (Science)', 'quarterly', 28500, 'Payable quarterly', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class XI (Commerce/Humanities)', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class XI (Commerce/Humanities)', 'yearly', 16500, 'Includes academic resources & career guidance', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class XI (Commerce/Humanities)', 'quarterly', 26500, 'Payable quarterly', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class XII (Science)', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class XII (Science)', 'yearly', 18000, 'Includes Physics/Chemistry/Bio/CS labs', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class XII (Science)', 'quarterly', 28500, 'Payable quarterly', TRUE, 'quarterly', 'active'),
        (v_inst, 'Admission Fee (One-time)', 'admission', 'Class XII (Commerce/Humanities)', 'one_time', 25000, 'Payable at the time of admission', TRUE, 'one_time', 'active'),
        (v_inst, 'Annual Charges (Per Year)', 'annual', 'Class XII (Commerce/Humanities)', 'yearly', 16500, 'Includes academic resources & career guidance', TRUE, 'yearly', 'active'),
        (v_inst, 'Tuition Fee (Per Quarter)', 'tuition', 'Class XII (Commerce/Humanities)', 'quarterly', 26500, 'Payable quarterly', TRUE, 'quarterly', 'active');

    -- -------------------------------------------------------------------------
    -- 13. Demo Application GWS2026-000348 (Aarav Sharma) for Live Tracking Showcase
    --     Token: gws-demo-2026  (SHA-256 hashed)
    -- -------------------------------------------------------------------------
    IF NOT EXISTS (SELECT 1 FROM public.admission_applications WHERE application_number = 'GWS2026-000348') THEN
        INSERT INTO public.admission_applications (
            institute_id, application_number, tracking_token_hash, academic_session,
            applying_grade, admission_type, current_step, status, declaration_accepted,
            applicant_full_name, applicant_email, applicant_phone, applicant_dob, student_photo_url,
            submitted_at, last_reviewed_at,
            applicant_info, parent_info, address_info, academic_background, additional_info
        ) VALUES (
            v_inst,
            'GWS2026-000348',
            encode(digest('gws-demo-2026', 'sha256'), 'hex'),
            '2026 – 27',
            'Class 5',
            'New Admission',
            7,
            'accepted',
            TRUE,
            'Aarav Sharma',
            'rohan.sharma@example.com',
            '+91 98765 43210',
            '2016-03-15'::date,
            '/api/v1/public/media-asset/student_aarav_sharma.png',
            '2026-04-15T14:48:00+05:30'::timestamptz,
            '2026-04-18T15:55:00+05:30'::timestamptz,
            '{"full_name":"Aarav Sharma","gender":"Male","dob":"2016-03-15","blood_group":"B+","nationality":"Indian","category":"General","religion":"Hindu","aadhaar_masked":"1234 5678 9012"}'::jsonb,
            '{"father_name":"Rohan Sharma","father_qualification":"Post Graduate","father_occupation":"Private Employee","father_org":"ABC Technologies Pvt. Ltd.","father_designation":"Senior Manager","father_income":"₹ 12,00,000 – ₹ 18,00,000","phone":"+91 98765 43210","email":"rohan.sharma@example.com","mother_name":"Priya Sharma","mother_qualification":"Graduate","mother_occupation":"Homemaker","mother_phone":"+91 98765 67890","mother_email":"priya.sharma@example.com"}'::jsonb,
            '{"line1":"A-102, River View Apartments","line2":"Sector 12","landmark":"Near City Park","city":"Noida","state":"Uttar Pradesh","postal_code":"201301","residence_type":"Owned","years_at_address":"More than 5 Years","distance":"Within 5 km"}'::jsonb,
            '{"previous_school":"St. Mary''s Convent School","board":"CBSE","school_type":"Private","class_last":"Class 4","session_last":"2025 – 26","result":"A (80% – 89%)","percentage":"86.40%","overall_percentage":"86.40%","subjects":{"English":92,"Hindi":93,"Mathematics":95,"EVS / Science":90,"Social Studies":88}}'::jsonb,
            '{"interests":["Music","Art & Craft","Sports"],"sports_preference":"Cricket","transport_required":true,"pickup_area":"Sector 12","sibling_details":"Riya Sharma – Class 8","communication_modes":["Email","SMS","WhatsApp"]}'::jsonb
        ) RETURNING id INTO v_app_id;

        INSERT INTO public.admission_application_documents (
            institute_id, application_id, doc_code, doc_label, file_name, storage_path, public_url, mime_type, file_size_bytes, verification_status
        ) VALUES
            (v_inst, v_app_id, 'student_photo', 'Student Photograph', 'Student_Photo.jpg', 'demo/Student_Photo.jpg', '/api/v1/public/media-asset/student_aarav_sharma.png', 'image/jpeg', 327680, 'verified'),
            (v_inst, v_app_id, 'birth_certificate', 'Birth Certificate', 'Birth_Certificate.pdf', 'demo/Birth_Certificate.pdf', '/api/v1/public/documents/birth-certificate-sample.pdf', 'application/pdf', 1887436, 'verified'),
            (v_inst, v_app_id, 'previous_report_card', 'Previous Class Report Card', 'Report_Card_Class4.pdf', 'demo/Report_Card_Class4.pdf', '/api/v1/public/documents/report-card-sample.pdf', 'application/pdf', 2516582, 'verified'),
            (v_inst, v_app_id, 'address_proof', 'Address Proof', 'Address_Proof.pdf', 'demo/Address_Proof.pdf', '/api/v1/public/documents/address-proof-sample.pdf', 'application/pdf', 1153433, 'verified'),
            (v_inst, v_app_id, 'aadhaar_student', 'Aadhaar Card (Student)', 'Aadhaar_Student.jpg', 'demo/Aadhaar_Student.jpg', '/api/v1/public/media-asset/student_aarav_sharma.png', 'image/jpeg', 487424, 'verified'),
            (v_inst, v_app_id, 'aadhaar_parent', 'Aadhaar Card (Parent/Guardian)', 'Aadhaar_Parent.jpg', 'demo/Aadhaar_Parent.jpg', '/api/v1/public/media-asset/leader_amit_khanna.png', 'image/jpeg', 509952, 'verified'),
            (v_inst, v_app_id, 'medical_certificate', 'Medical / Fitness Certificate', 'Medical_Fitness.pdf', 'demo/Medical_Fitness.pdf', '/api/v1/public/documents/medical-form.pdf', 'application/pdf', 412000, 'verified');

        INSERT INTO public.admission_application_timeline (
            institute_id, application_id, status, title, description, is_public, created_at
        ) VALUES
            (v_inst, v_app_id, 'submitted', 'Application Submitted', 'Your admission application has been successfully submitted.', TRUE, '2026-04-15T14:48:00+05:30'::timestamptz),
            (v_inst, v_app_id, 'documents_verified', 'Documents Verified', 'All uploaded documents have been verified.', TRUE, '2026-04-16T10:15:00+05:30'::timestamptz),
            (v_inst, v_app_id, 'under_review', 'Application Review Completed', 'Your application has been reviewed successfully.', TRUE, '2026-04-18T15:55:00+05:30'::timestamptz),
            (v_inst, v_app_id, 'interaction_scheduled', 'Interaction / Assessment Completed', 'Student Interaction & Basic Assessment completed on 20 Apr 2026 at 10:30 AM.', TRUE, '2026-04-20T10:30:00+05:30'::timestamptz),
            (v_inst, v_app_id, 'accepted', 'Admission Offered', 'Congratulations! Aarav Sharma has been offered admission to Class 5 for 2026–27.', TRUE, '2026-04-22T11:30:00+05:30'::timestamptz);

        INSERT INTO public.admission_interactions (
            institute_id, application_id, interaction_type, scheduled_at, venue, instructions, attendance_status, applicant_confirmed
        ) VALUES (
            v_inst, v_app_id, 'Student Interaction & Basic Assessment',
            '2026-04-20T10:30:00+05:30'::timestamptz,
            'Greenwood Public School, Admission Block – Room A-102',
            'Please report 15 minutes before the scheduled time and carry original documents for verification.',
            'completed', TRUE
        );

        INSERT INTO public.admission_offers (
            institute_id, application_id, decision_status, offer_number, offer_valid_until,
            offered_programme, offered_grade, academic_session,
            fee_breakdown, total_payable, currency, payment_deadline, accepted_by_applicant
        ) VALUES (
            v_inst, v_app_id, 'accepted', 'OFF/2026-27/0145', '2026-04-28'::date,
            'Primary School (CBSE)', 'Class 5', '2026 – 27',
            '[
                {"label": "Admission Fee (One Time)", "info": "Non-refundable one-time admission charge", "amount": 50000},
                {"label": "Caution Money (Refundable)", "info": "Refundable upon withdrawal as per school policy", "amount": 10000},
                {"label": "Annual Charges (2026 – 27)", "info": "Academic resources, labs, activities & exams", "amount": 15000}
            ]'::jsonb,
            75000, 'INR', '2026-04-28'::date, TRUE
        ) RETURNING id INTO v_offer_id;
    END IF;
END $$;

COMMIT;
