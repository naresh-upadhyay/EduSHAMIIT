-- ============================================================================
-- Migration 624: Enterprise LMS Seed — Logical Multi-Subject Curriculum Courses
-- Creates rich, cohesive courses, chapters, multi-format lessons (Video, Text,
-- PDF, Audio, Presentation, Image Gallery, Interactive, Quiz), linked Exams &
-- Questions, Downloadable Resources, Class-Section Teacher Assignments, and Q&A.
-- ============================================================================

DO $$
DECLARE
    v_school_id UUID := '11111111-1111-1111-1111-111111111111';
    -- Existing Academic Subjects & Subjects
    v_sub_science UUID := 'f864db5f-1ed7-440a-9aa7-5b2edcba495a';
    v_sub_math UUID := '99516768-82ef-4b80-941b-4856c37dc16e';
    v_sub_english UUID := '1ae0a382-a073-44aa-b6b4-76af2852dfbb';
    v_sub_social UUID := 'ee97318c-31af-4943-a94c-9582e76141db';
    v_sub_cs UUID := '434ba7da-dc85-4572-a1c1-4a1e7f4366c3';
    v_sub_physics UUID := '11c305b2-5cf6-4341-8050-1333acf8f815';
    v_sub_chemistry UUID := 'de23de6c-0574-4501-80cb-5bd150d8eac9';
    v_sub_biology UUID := 'ec2474be-1d91-4f7b-8488-6a0ec1418db3';
    -- Existing Classes & Sections (fallback looked up dynamically too)
    v_cls_8 UUID;
    v_sec_8a UUID;
    v_cls_9 UUID;
    v_cls_10 UUID;
    v_sec_10a UUID;
    -- Existing Faculty
    v_teacher_bio UUID;
    v_teacher_math UUID;
    v_teacher_eng UUID;
    -- Resolved Academic Subjects (satisfies courses_academic_subject_id_fkey across fresh/existing DBs)
    v_acad_science UUID;
    v_acad_math UUID;
    v_acad_english UUID;
    v_acad_social UUID;
    v_acad_cs UUID;
    -- Deterministic Course IDs
    c_bio_mastery UUID := 'c0000001-0000-0000-0000-000000000001';
    c_resp_sys    UUID := 'c0000002-0000-0000-0000-000000000002';
    c_chem_react  UUID := 'c0000003-0000-0000-0000-000000000003';
    c_earth_mov   UUID := 'c0000004-0000-0000-0000-000000000004';
    c_algebra     UUID := 'c0000005-0000-0000-0000-000000000005';
    c_essay       UUID := 'c0000006-0000-0000-0000-000000000006';
    c_force       UUID := 'c0000007-0000-0000-0000-000000000007';
    c_python      UUID := 'c0000008-0000-0000-0000-000000000008';
    c_photo       UUID := 'c0000009-0000-0000-0000-000000000009';
    -- Deterministic Chapters
    ch_resp_1 UUID := 'd1000001-0000-0000-0000-000000000001';
    ch_bio_1  UUID := 'd1000002-0000-0000-0000-000000000001';
    ch_chem_1 UUID := 'd1000003-0000-0000-0000-000000000001';
    ch_earth_1 UUID := 'd1000004-0000-0000-0000-000000000001';
    ch_alg_1  UUID := 'd1000005-0000-0000-0000-000000000001';
    ch_eng_1  UUID := 'd1000006-0000-0000-0000-000000000001';
    ch_phy_1  UUID := 'd1000007-0000-0000-0000-000000000001';
    ch_cs_1   UUID := 'd1000008-0000-0000-0000-000000000001';
    ch_pho_1  UUID := 'd1000009-0000-0000-0000-000000000001';
    -- Deterministic Exams for Course Quizzes
    ex_resp_quiz UUID := 'e9000001-0000-0000-0000-000000000001';
    ex_alg_quiz  UUID := 'e9000002-0000-0000-0000-000000000002';
    ex_phy_quiz  UUID := 'e9000003-0000-0000-0000-000000000003';
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.schools WHERE id = v_school_id) THEN
        RETURN;
    END IF;

    SELECT id INTO v_cls_8 FROM public.academic_classes WHERE school_id = v_school_id AND name = 'Class 8' LIMIT 1;
    SELECT id INTO v_sec_8a FROM public.academic_sections WHERE class_id = v_cls_8 AND name ILIKE '%A%' LIMIT 1;
    SELECT id INTO v_cls_9 FROM public.academic_classes WHERE school_id = v_school_id AND name = 'Class 9' LIMIT 1;
    SELECT id INTO v_cls_10 FROM public.academic_classes WHERE school_id = v_school_id AND name = 'Class 10' LIMIT 1;
    SELECT id INTO v_sec_10a FROM public.academic_sections WHERE class_id = v_cls_10 AND name ILIKE '%A%' LIMIT 1;

    SELECT id INTO v_teacher_bio FROM public.profiles WHERE school_id = v_school_id AND LOWER(role) = 'teacher' ORDER BY created_at LIMIT 1;
    SELECT id INTO v_teacher_math FROM public.profiles WHERE school_id = v_school_id AND LOWER(role) = 'teacher' ORDER BY created_at OFFSET 1 LIMIT 1;
    v_teacher_math := COALESCE(v_teacher_math, v_teacher_bio);
    v_teacher_eng := v_teacher_bio;

    -- Ensure canonical subject rows exist in public.subjects (without failing if name already exists)
    INSERT INTO public.subjects (id, school_id, name) VALUES
        (v_sub_science, v_school_id, 'Science'),
        (v_sub_math, v_school_id, 'Mathematics'),
        (v_sub_english, v_school_id, 'English'),
        (v_sub_social, v_school_id, 'Social Science'),
        (v_sub_cs, v_school_id, 'Computer Science'),
        (v_sub_physics, v_school_id, 'Physics'),
        (v_sub_chemistry, v_school_id, 'Chemistry'),
        (v_sub_biology, v_school_id, 'Biology')
    ON CONFLICT DO NOTHING;

    SELECT COALESCE((SELECT id FROM public.subjects WHERE school_id = v_school_id AND LOWER(name) = 'science' LIMIT 1), v_sub_science) INTO v_sub_science;
    SELECT COALESCE((SELECT id FROM public.subjects WHERE school_id = v_school_id AND LOWER(name) = 'mathematics' LIMIT 1), v_sub_math) INTO v_sub_math;
    SELECT COALESCE((SELECT id FROM public.subjects WHERE school_id = v_school_id AND LOWER(name) = 'english' LIMIT 1), v_sub_english) INTO v_sub_english;
    SELECT COALESCE((SELECT id FROM public.subjects WHERE school_id = v_school_id AND LOWER(name) = 'social science' LIMIT 1), v_sub_social) INTO v_sub_social;
    SELECT COALESCE((SELECT id FROM public.subjects WHERE school_id = v_school_id AND LOWER(name) = 'computer science' LIMIT 1), v_sub_cs) INTO v_sub_cs;
    SELECT COALESCE((SELECT id FROM public.subjects WHERE school_id = v_school_id AND LOWER(name) = 'physics' LIMIT 1), v_sub_physics) INTO v_sub_physics;
    SELECT COALESCE((SELECT id FROM public.subjects WHERE school_id = v_school_id AND LOWER(name) = 'chemistry' LIMIT 1), v_sub_chemistry) INTO v_sub_chemistry;

    -- Resolve or seed public.academic_subjects so courses_academic_subject_id_fkey never fails on fresh/VPS schemas
    INSERT INTO public.academic_subjects (id, school_id, name, code) VALUES
        (v_sub_science, v_school_id, 'Science', 'SCI'),
        (v_sub_math, v_school_id, 'Mathematics', 'MATH'),
        (v_sub_english, v_school_id, 'English', 'ENG'),
        (v_sub_social, v_school_id, 'Social Science', 'SST'),
        (v_sub_cs, v_school_id, 'Computer Science', 'CS')
    ON CONFLICT DO NOTHING;

    SELECT COALESCE(
        (SELECT id FROM public.academic_subjects WHERE school_id = v_school_id AND deleted_at IS NULL AND (id = v_sub_science OR LOWER(name) = 'science' OR UPPER(code) IN ('SCI', 'SCIENCE')) LIMIT 1),
        (SELECT id FROM public.academic_subjects WHERE school_id = v_school_id AND deleted_at IS NULL LIMIT 1)
    ) INTO v_acad_science;
    SELECT COALESCE(
        (SELECT id FROM public.academic_subjects WHERE school_id = v_school_id AND deleted_at IS NULL AND (id = v_sub_math OR LOWER(name) IN ('mathematics', 'maths', 'math') OR UPPER(code) IN ('MATH', 'MAT', 'MTH')) LIMIT 1),
        v_acad_science
    ) INTO v_acad_math;
    SELECT COALESCE(
        (SELECT id FROM public.academic_subjects WHERE school_id = v_school_id AND deleted_at IS NULL AND (id = v_sub_english OR LOWER(name) = 'english' OR UPPER(code) IN ('ENG', 'ENGLISH')) LIMIT 1),
        v_acad_science
    ) INTO v_acad_english;
    SELECT COALESCE(
        (SELECT id FROM public.academic_subjects WHERE school_id = v_school_id AND deleted_at IS NULL AND (id = v_sub_social OR LOWER(name) LIKE '%social%' OR UPPER(code) IN ('SST', 'SOC')) LIMIT 1),
        v_acad_science
    ) INTO v_acad_social;
    SELECT COALESCE(
        (SELECT id FROM public.academic_subjects WHERE school_id = v_school_id AND deleted_at IS NULL AND (id = v_sub_cs OR LOWER(name) LIKE '%computer%' OR UPPER(code) IN ('CS', 'CSC')) LIMIT 1),
        v_acad_science
    ) INTO v_acad_cs;

    -- 1. Seed 9 Cohesive Courses across Science, Math, English, Social Science, CS, Physics, Chemistry
    INSERT INTO public.courses (
        id, school_id, subject_id, academic_subject_id, class_id, section_id,
        teacher_id, course_code, title, description, thumbnail_url,
        learning_mode, category_code, difficulty_level, language_code,
        publication_status, is_featured, estimated_duration_minutes, xp_reward,
        rating_avg, rating_count, enrollment_count, learning_objectives, status
    ) VALUES
    (
        c_bio_mastery, v_school_id, v_sub_science, v_acad_science, v_cls_8, v_sec_8a,
        v_teacher_bio, 'BIO-101', 'Human Biology Mastery',
        'A complete, step-by-step learning path from cellular foundations and vital organ systems to physiological homeostasis and clinical applications.',
        '/api/lms/assets/image/biology_dna.png',
        'general', 'BIOLOGY', 'advance', 'EN', 'published', TRUE, 260, 600, 4.90, 340, 812,
        '["Understand organization from cells to organ systems", "Compare circulatory, respiratory and neural coordination", "Apply homeostasis principles to real-world health scenarios"]'::jsonb,
        'active'
    ),
    (
        c_resp_sys, v_school_id, v_sub_science, v_acad_science, v_cls_8, v_sec_8a,
        v_teacher_bio, 'SCI-201', 'Human Respiratory System',
        'Explore every stage of human respiration—from nasal filtration and alveoli gas exchange to diaphragm mechanics, hemoglobin transport, and respiratory wellness.',
        '/api/lms/assets/image/lungs_respiratory.png',
        'subject', 'SCIENCE', 'basic', 'EN', 'published', TRUE, 80, 600, 4.80, 1240, 1520,
        '["Explain the process of inhalation and exhalation", "Describe the role of the diaphragm and intercostal muscles", "Trace alveolar gas exchange between air and blood"]'::jsonb,
        'active'
    ),
    (
        c_chem_react, v_school_id, v_sub_chemistry, v_acad_science, v_cls_10, v_sec_10a,
        v_teacher_bio, 'CHM-301', 'Chemical Reactions & Equations',
        'Master balancing chemical equations, reaction stoichiometry, exothermic vs endothermic energetics, redox processes, and real-world corrosion chemistry.',
        '/api/lms/assets/image/chemical_reactions.png',
        'subject', 'CHEMISTRY', 'medium', 'EN', 'published', FALSE, 130, 150, 4.75, 420, 680,
        '["Write and balance skeletal chemical equations cleanly", "Classify combination, decomposition, displacement & redox reactions"]'::jsonb,
        'active'
    ),
    (
        c_earth_mov, v_school_id, v_sub_social, v_acad_social, v_cls_8, v_sec_8a,
        v_teacher_eng, 'GEO-102', 'Earth and Its Movements',
        'Visual journey through Earth rotation, axial tilt, orbital revolution, equinoxes, solstices, time zones, and seasonal climate cycles.',
        '/api/lms/assets/image/earth_movements.png',
        'general', 'SOCIAL_SCIENCE', 'basic', 'EN', 'published', FALSE, 65, 120, 4.85, 290, 540,
        '["Distinguish between Earth rotation and orbital revolution", "Explain how 23.5° axial tilt produces global seasons"]'::jsonb,
        'active'
    ),
    (
        c_algebra, v_school_id, v_sub_math, v_acad_math, v_cls_10, v_sec_10a,
        v_teacher_math, 'MAT-204', 'Algebra Fundamentals',
        'Build crystal-clear fluency in linear expressions, polynomial factorization, quadratic equations (x² + 2x - 3 = 0), and graphical roots.',
        '/api/lms/assets/image/algebra_quadratic.png',
        'subject', 'MATHEMATICS', 'medium', 'EN', 'published', TRUE, 150, 200, 4.90, 610, 990,
        '["Factorize quadratic polynomials and apply the quadratic formula", "Model word problems using linear and quadratic equations"]'::jsonb,
        'active'
    ),
    (
        c_essay, v_school_id, v_sub_english, v_acad_english, v_cls_10, v_sec_10a,
        v_teacher_eng, 'ENG-401', 'Essay Writing & Comprehension',
        'Advance analytical reading strategies, persuasive thesis architecture, evidence synthesis, and rhetorical clarity for academic essays.',
        '/api/lms/assets/image/essay_books.png',
        'general', 'LANGUAGES', 'advance', 'EN', 'published', FALSE, 110, 180, 4.70, 215, 470,
        '["Construct strong analytical thesis statements and structured paragraphs", "Evaluate tone, inference, and argument strength in unseen passages"]'::jsonb,
        'active'
    ),
    (
        c_force, v_school_id, v_sub_physics, v_acad_science, v_cls_9, NULL,
        v_teacher_math, 'PHY-305', 'Force and Motion',
        'Rigorous problem-solving on balanced forces, Newton''s Three Laws of Motion, inertia, momentum conservation, and free-body diagrams.',
        '/api/lms/assets/image/force_motion.png',
        'subject', 'PHYSICS', 'hard', 'EN', 'published', FALSE, 160, 220, 4.88, 530, 740,
        '["Draw accurate free-body diagrams for multi-force systems", "Apply F = ma and momentum conservation to numerical problems"]'::jsonb,
        'active'
    ),
    (
        c_python, v_school_id, v_sub_cs, v_acad_cs, v_cls_8, v_sec_8a,
        v_teacher_math, 'CS-101', 'Introduction to Programming',
        'Hands-on foundation in algorithmic thinking, variables, conditionals, loops, functions, and clean problem decomposition using Python.',
        '/api/lms/assets/image/python_code.png',
        'class_section', 'COMPUTER_SCIENCE', 'basic', 'EN', 'published', FALSE, 120, 200, 4.92, 390, 620,
        '["Trace control flow with conditionals and loops", "Write modular functions with clean input/output validation"]'::jsonb,
        'active'
    ),
    (
        c_photo, v_school_id, v_sub_science, v_acad_science, v_cls_8, v_sec_8a,
        v_teacher_bio, 'SCI-108', 'Photosynthesis in Plants',
        'Understand chlorophyll light absorption, stomatal gas exchange, light-dependent vs Calvin cycle stages, and food synthesis in autotrophs.',
        '/api/lms/assets/image/photosynthesis_leaf.png',
        'subject', 'SCIENCE', 'basic', 'EN', 'published', FALSE, 70, 150, 4.82, 260, 480,
        '["Write the balanced photosynthesis equation and role of chlorophyll", "Test leaves for starch synthesis and light necessity"]'::jsonb,
        'active'
    )
    ON CONFLICT (id) DO NOTHING;

    -- 2. Chapters across Courses
    INSERT INTO public.course_chapters (id, school_id, course_id, title, description, chapter_order, xp_reward) VALUES
        (ch_resp_1, v_school_id, c_resp_sys, 'Human Respiratory System — Core Path', 'Complete progressive lessons from anatomy to gas exchange & practice quiz.', 1, 100),
        (ch_bio_1,  v_school_id, c_bio_mastery, 'Module 1: Cellular Organization & Organ Systems', 'Foundational human biology and physiological coordination.', 1, 120),
        (ch_chem_1, v_school_id, c_chem_react, 'Module 1: Equations, Stoichiometry & Reaction Types', 'Balancing and predicting reaction outcomes.', 1, 100),
        (ch_earth_1, v_school_id, c_earth_mov, 'Module 1: Planetary Motion & Seasons', 'Rotation, revolution, solstices and time zones.', 1, 80),
        (ch_alg_1,  v_school_id, c_algebra, 'Module 1: Quadratic Expressions & Solving Methods', 'Factoring, completing the square, and formula derivations.', 1, 100),
        (ch_eng_1,  v_school_id, c_essay, 'Module 1: Critical Reading & Persuasive Craft', 'Argumentation structure and evidence integration.', 1, 90),
        (ch_phy_1,  v_school_id, c_force, 'Module 1: Newton''s Laws & Momentum', 'Kinematics dynamics and free-body analysis.', 1, 110),
        (ch_cs_1,   v_school_id, c_python, 'Module 1: Python Foundations & Control Flow', 'Variables, loops, lists, and debugging.', 1, 100),
        (ch_pho_1,  v_school_id, c_photo, 'Module 1: Autotrophic Nutrition & Leaf Anatomy', 'Chloroplasts, stomata, and starch synthesis.', 1, 90)
    ON CONFLICT (id) DO NOTHING;

    -- 3. Create Real Exam Records + Question Bank Items for Embedded Course Quizzes (reuses existing Examination Engine)
    INSERT INTO public.exams (
        id, school_id, subject_id, title, description, duration_minutes, total_marks, passing_marks,
        status, exam_type, exam_category, instructions, negative_marking, shuffle_questions,
        camera_required, mic_required, auto_submit_on_timer, is_published, xp_reward, review_policy
    ) VALUES (
        ex_resp_quiz, v_school_id, v_sub_science,
        'Quick Revision & Practice: Human Respiratory System',
        'Embedded LMS mastery quiz testing organs, breathing mechanics, alveoli gas exchange, and respiratory wellness.',
        10, 50, 25, 'ongoing', 'quiz', 'lms_course_quiz',
        'Select the best answer for each question. You earn +150 XP upon submitting.', FALSE, FALSE,
        FALSE, FALSE, TRUE, TRUE, 150, 'immediate'
    ), (
        ex_alg_quiz, v_school_id, v_sub_math,
        'Algebra Fundamentals Checkpoint Quiz',
        'Assess your mastery of linear and quadratic equations.',
        12, 40, 20, 'ongoing', 'quiz', 'lms_course_quiz',
        'Solve carefully and verify your roots before submitting.', FALSE, FALSE,
        FALSE, FALSE, TRUE, TRUE, 120, 'immediate'
    ), (
        ex_phy_quiz, v_school_id, v_sub_physics,
        'Newton''s Laws & Momentum Problem Quiz',
        'Challenge yourself on force vectors, inertia, and impulse.',
        15, 40, 20, 'ongoing', 'quiz', 'lms_course_quiz',
        'Use g = 9.8 m/s^2 unless stated otherwise.', FALSE, FALSE,
        FALSE, FALSE, TRUE, TRUE, 150, 'immediate'
    )
    ON CONFLICT (id) DO NOTHING;

    -- Questions for Human Respiratory System Quiz (idempotent check)
    IF NOT EXISTS (SELECT 1 FROM public.exam_questions WHERE exam_id = ex_resp_quiz) THEN
        INSERT INTO public.exam_questions (school_id, exam_id, question_text, question_type, options, correct_answer, marks, order_number, difficulty, topic, explanation, image_url) VALUES
        (v_school_id, ex_resp_quiz, 'Which part of the human respiratory system is primarily responsible for the exchange of gases between air and blood?', 'single_select', '["Trachea", "Bronchi", "Alveoli", "Larynx"]'::jsonb, 'Alveoli', 10, 1, 'Medium', 'Gas Exchange', 'The alveoli are tiny, thin-walled air sacs surrounded by capillaries where oxygen diffuses into blood and carbon dioxide diffuses out.', '/api/lms/assets/image/alveoli_exchange.png'),
        (v_school_id, ex_resp_quiz, 'During normal inhalation, how do the diaphragm and rib cage move?', 'single_select', '["Diaphragm flattens downward and rib cage moves upward & outward", "Diaphragm arches upward and rib cage moves inward", "Both remain stationary", "Diaphragm relaxes while ribs collapse"]'::jsonb, 'Diaphragm flattens downward and rib cage moves upward & outward', 10, 2, 'Easy', 'Mechanism of Breathing', 'Diaphragm contraction flattens the dome downward and external intercostal muscles lift the ribs, increasing thoracic volume and lowering pressure.', '/api/lms/assets/image/breathing_mechanism.png'),
        (v_school_id, ex_resp_quiz, 'Which cartilage-ringed structure connects the larynx to the bronchi and prevents airway collapse?', 'single_select', '["Esophagus", "Trachea", "Pharynx", "Epiglottis"]'::jsonb, 'Trachea', 10, 3, 'Easy', 'Organs & Functions', 'C-shaped hyaline cartilage rings keep the trachea (windpipe) open at all times during pressure changes.', NULL),
        (v_school_id, ex_resp_quiz, 'Which protein in red blood cells binds and transports most of the oxygen from lungs to body tissues?', 'single_select', '["Keratin", "Hemoglobin", "Insulin", "Fibrinogen"]'::jsonb, 'Hemoglobin', 10, 4, 'Medium', 'Transport of Gases', 'Hemoglobin binds up to four O2 molecules reversibly as oxyhemoglobin in red blood cells.', NULL),
        (v_school_id, ex_resp_quiz, 'Cilia and mucus lining the nasal cavity primarily help in trapping dust particles and pathogens before air reaches the lungs.', 'true_false', '["True", "False"]'::jsonb, 'True', 10, 5, 'Easy', 'Respiratory Wellness', 'Mucus moistens incoming air and traps particulates, while cilia sweep them out toward the pharynx.', NULL);
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.exam_questions WHERE exam_id = ex_alg_quiz) THEN
        INSERT INTO public.exam_questions (school_id, exam_id, question_text, question_type, options, correct_answer, marks, order_number, difficulty, topic, explanation) VALUES
        (v_school_id, ex_alg_quiz, 'What are the roots of the quadratic equation x^2 + 2x - 3 = 0?', 'single_select', '["x = 1 and x = -3", "x = -1 and x = 3", "x = 2 and x = -3", "x = 3 and x = -3"]'::jsonb, 'x = 1 and x = -3', 10, 1, 'Medium', 'Quadratic Equations', 'Factorizing gives (x + 3)(x - 1) = 0, so x = -3 or x = 1.'),
        (v_school_id, ex_alg_quiz, 'If 3(x - 4) = 15, what is the value of x?', 'single_select', '["5", "7", "9", "11"]'::jsonb, '9', 10, 2, 'Easy', 'Linear Equations', 'Divide both sides by 3 to get x - 4 = 5, hence x = 9.');
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.exam_questions WHERE exam_id = ex_phy_quiz) THEN
        INSERT INTO public.exam_questions (school_id, exam_id, question_text, question_type, options, correct_answer, marks, order_number, difficulty, topic, explanation) VALUES
        (v_school_id, ex_phy_quiz, 'A net horizontal force of 20 N acts on a 4 kg block initially at rest on a frictionless surface. What is its acceleration?', 'single_select', '["2 m/s^2", "4 m/s^2", "5 m/s^2", "80 m/s^2"]'::jsonb, '5 m/s^2', 20, 1, 'Medium', 'Newton''s Second Law', 'By F = ma, a = F / m = 20 / 4 = 5 m/s^2.'),
        (v_school_id, ex_phy_quiz, 'Which law explains why passengers lurch forward when a moving bus brakes suddenly?', 'single_select', '["Newton''s First Law (Inertia)", "Newton''s Third Law", "Law of Gravitation", "Pascal''s Law"]'::jsonb, 'Newton''s First Law (Inertia)', 20, 2, 'Easy', 'Inertia', 'Objects in motion tend to stay in uniform straight-line motion unless acted upon by an external force.');
    END IF;

    -- 4. Seed All 6 Logical Lessons for `Human Respiratory System` + Multi-Format Lessons in Other Courses
    INSERT INTO public.course_topics (
        id, school_id, course_id, chapter_id, title, topic_order, lesson_type, summary,
        content, media_url, media_duration_seconds, thumbnail_url, diagram_url, diagram_caption,
        xp_reward, learning_outcomes, key_takeaways, captions_json, slides_json, images_json,
        interactive_config, exam_id, completion_criteria, is_published
    ) VALUES
    -- Lesson 1: Video
    (
        'f1000001-0000-0000-0000-000000000001', v_school_id, c_resp_sys, ch_resp_1,
        '1. Introduction to Respiratory System', 1, 'video',
        'Overview of cellular vs external respiration and why living cells need continuous oxygen supply.',
        'Explore how the respiratory system partners with the circulatory system to deliver O2 to mitochondria and expel CO2.',
        '/api/lms/assets/interactive-video/intro-respiration', 720, '/api/lms/assets/image/lungs_respiratory.png',
        '/api/lms/assets/image/lungs_respiratory.png', 'Overview of upper and lower respiratory tracts',
        100,
        '["Define cellular respiration vs breathing (ventilation)", "Identify major components of the upper and lower respiratory tract"]'::jsonb,
        '["Every human cell requires oxygen to release ATP energy from glucose.", "Breathing brings air in and out; respiration uses O2 chemically inside cells."]'::jsonb,
        '[{"start":0,"end":4,"text":"Welcome! Every breath fuels trillions of living cells with oxygen."},{"start":4,"end":9,"text":"The upper tract filters, warms, and humidifies air before it reaches the lungs."},{"start":9,"end":15,"text":"Next, the trachea carries air into bronchial trees and millions of alveoli."}]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '{"mode":"animated_video","frames":[{"title":"Why We Breathe","subtitle":"O2 + Glucose -> ATP + CO2 + H2O","color":"#0EA5E9"},{"title":"Upper Respiratory Tract","subtitle":"Nasal Cavity -> Pharynx -> Larynx","color":"#6366F1"},{"title":"Lower Respiratory Tract","subtitle":"Trachea -> Bronchi -> Alveoli","color":"#10B981"}]}'::jsonb,
        NULL, '{"min_watch_pct": 10}'::jsonb, TRUE
    ),
    -- Lesson 2: Text Textbook Style (exact match to design screenshot 4!)
    (
        'f1000001-0000-0000-0000-000000000002', v_school_id, c_resp_sys, ch_resp_1,
        '2. Organs and Their Functions', 2, 'text',
        'Detailed anatomical walkthrough of all 8 major organs from Nose to Diaphragm.',
        E'The human respiratory system is made up of a group of organs that work together to help us breathe, take in oxygen and remove carbon dioxide from our body.\n\n### Main Organs of the Respiratory System\n\n1. **Nose**: The entry point for air. It filters, warms and moistens the inhaled air using tiny hairs (cilia) and mucus.\n2. **Pharynx**: A common muscular passage for both air and food, guiding air from the nasal cavity to the larynx.\n3. **Larynx**: The voice box containing vocal cords that vibrate to produce sound and guard the airway.\n4. **Trachea**: A windpipe reinforced by C-shaped cartilage rings so it never collapses while carrying air to the lungs.\n5. **Bronchi**: Two primary airway branches entering the left and right lungs, subdividing into fine bronchioles.\n6. **Lungs**: A pair of elastic, spongy organs protected by the rib cage where gas exchange takes place.\n7. **Alveoli**: Millions of microscopic thin-walled air sacs surrounded by capillary networks where oxygen enters the blood and CO2 leaves.\n8. **Diaphragm**: A dome-shaped sheet of skeletal muscle below the lungs that drives inhalation and exhalation.',
        NULL, 480, '/api/lms/assets/image/lungs_respiratory.png',
        '/api/lms/assets/image/lungs_respiratory.png', 'Labeled anatomy: Nose, Pharynx, Larynx, Trachea, Bronchi, Lungs, Alveoli & Diaphragm',
        100,
        '["Name all 8 primary structures in airflow order", "Explain why C-shaped cartilage protects the trachea"]'::jsonb,
        '["The respiratory system has several specialized organs working in sequence.", "The main function is to supply oxygen and remove carbon dioxide.", "Alveoli are the primary site of gas exchange (~300 million per lung).", "The diaphragm powers thoracic pressure changes during breathing."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, '{}'::jsonb,
        NULL, '{"min_scroll_pct": 10}'::jsonb, TRUE
    ),
    -- Lesson 3: Mechanism of Breathing (Video matching screenshot 2!)
    (
        'f1000001-0000-0000-0000-000000000003', v_school_id, c_resp_sys, ch_resp_1,
        '3. Mechanism of Breathing', 3, 'video',
        'Understand the mechanism of breathing, including inhalation and exhalation, and the role of the diaphragm and intercostal muscles.',
        'When you inhale, your diaphragm contracts and flattens downward while external intercostal muscles lift the rib cage outward—increasing chest volume and drawing air into the lungs.',
        '/api/lms/assets/interactive-video/mechanism-of-breathing', 840, '/api/lms/assets/image/breathing_mechanism.png',
        '/api/lms/assets/image/breathing_mechanism.png', 'Inhalation vs Exhalation mechanics and diaphragm pressure shift',
        100,
        '["Explain the process of inhalation and exhalation.", "Describe the role of the diaphragm.", "Understand the role of intercostal muscles."]'::jsonb,
        '["Boyle''s Law governs breathing: larger chest volume means lower lung pressure.", "Inhalation is active muscular contraction; quiet exhalation is elastic recoil."]'::jsonb,
        '[{"start":0,"end":4,"text":"During Inhalation, the diaphragm contracts and flattens downward."},{"start":4,"end":8,"text":"Intercostal muscles elevate the ribs upward and outward, expanding the thorax."},{"start":8,"end":14,"text":"During Exhalation, muscles relax, dome rises, and CO2-rich air flows out."}]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '{"mode":"animated_video","frames":[{"title":"1. Inhalation (Inspiration)","subtitle":"Diaphragm contracts & moves DOWN • Ribs move UP & OUT • Pressure drops -> Air rushes IN","color":"#2563EB"},{"title":"2. Exhalation (Expiration)","subtitle":"Diaphragm relaxes & domes UP • Ribs move DOWN & IN • Pressure rises -> Air pushes OUT","color":"#059669"},{"title":"3. Muscle Teamwork","subtitle":"External Intercostal Muscles + Dome Diaphragm collaborate 15–20 times/min","color":"#7C3AED"}]}'::jsonb,
        NULL, '{"min_watch_pct": 10}'::jsonb, TRUE
    ),
    -- Lesson 4: Audio + Visual Transport of Gases
    (
        'f1000001-0000-0000-0000-000000000004', v_school_id, c_resp_sys, ch_resp_1,
        '4. Transport of Gases', 4, 'audio',
        'Listen to an engaging audio walkthrough on how hemoglobin binds O2 and how CO2 travels back as bicarbonate.',
        'Oxygen dissolves slightly in plasma (3%) while 97% rides bound to hemoglobin inside red blood cells. Carbon dioxide travels back to the lungs mainly as dissolved bicarbonate ions.',
        '/api/lms/assets/audio/transport-of-gases.wav', 600, '/api/lms/assets/image/alveoli_exchange.png',
        '/api/lms/assets/image/alveoli_exchange.png', 'Alveoli-capillary diffusion gradients for O2 and CO2',
        100,
        '["Compare oxygen transport (oxyhemoglobin) vs CO2 transport (bicarbonate)", "Trace diffusion across the one-cell-thick alveolar membrane"]'::jsonb,
        '["Red blood cells carry oxygen via hemoglobin iron-heme groups.", "High alveolar surface area accelerates rapid O2/CO2 diffusion."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, '{}'::jsonb,
        NULL, '{"min_watch_pct": 5}'::jsonb, TRUE
    ),
    -- Lesson 5: Presentation / PDF Respiratory Health
    (
        'f1000001-0000-0000-0000-000000000005', v_school_id, c_resp_sys, ch_resp_1,
        '5. Respiratory Health & Diseases', 5, 'presentation',
        'Slide deck covering asthma, bronchitis, spirometry lung volumes, and aerobic fitness habits.',
        'Explore key respiratory conditions, clean-air prevention, and tidal volume measurement.',
        '/api/lms/assets/pdf/respiratory-notes.pdf', 780, '/api/lms/assets/image/lungs_respiratory.png',
        NULL, NULL,
        100,
        '["Distinguish asthma, bronchitis, and pneumonia triggers", "Interpret tidal volume and vital capacity"]'::jsonb,
        '["Avoid tobacco smoke and indoor pollutants to protect alveolar cilia.", "Regular aerobic exercise increases vital lung capacity."]'::jsonb,
        '[]'::jsonb,
        '[{"title":"Slide 1: Protecting Your Lungs","bullets":["Nasal hairs + mucus form the first defense","Avoid PM2.5 particulates & smoke","Aerobic exercise improves capillary density"]},{"title":"Slide 2: Common Conditions","bullets":["Asthma: Reversible bronchial constriction","Bronchitis: Airway mucosal inflammation","Emphysema: Damaged alveolar walls reducing area"]},{"title":"Slide 3: Lung Volumes (Spirometry)","bullets":["Tidal Volume (~500 mL normal breath)","Vital Capacity (~4500 mL max exhale)","Residual Volume keeps alveoli inflated"]}]'::jsonb,
        '[]'::jsonb, '{}'::jsonb,
        NULL, '{"min_scroll_pct": 10}'::jsonb, TRUE
    ),
    -- Lesson 6: Embedded Course Quiz linked to real Exam `ex_resp_quiz`!
    (
        'f1000001-0000-0000-0000-000000000006', v_school_id, c_resp_sys, ch_resp_1,
        '6. Quick Revision & Practice', 6, 'quiz',
        'Test your understanding with timed questions covering organs, diaphragm action, and gas exchange.',
        'Attempt this course quiz powered by the EduSHAMIIT Examination Engine.',
        NULL, 720, '/api/lms/assets/image/alveoli_exchange.png',
        '/api/lms/assets/image/alveoli_exchange.png', 'Quiz Assessment Diagram',
        150,
        '["Demonstrate mastery across respiratory anatomy and breathing mechanics"]'::jsonb,
        '["Passing score awards +150 XP and unlocks full course completion."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, '{}'::jsonb,
        ex_resp_quiz, '{"require_quiz_pass": true}'::jsonb, TRUE
    ),

    -- Featured Course `Human Biology Mastery` lessons
    (
        'f2000001-0000-0000-0000-000000000001', v_school_id, c_bio_mastery, ch_bio_1,
        '1. DNA, Cells & Tissue Hierarchy', 1, 'video',
        'How genetic blueprints organize into specialized tissues and organ systems.',
        'Discover how DNA guides protein synthesis and cellular specialization.',
        '/api/lms/assets/interactive-video/dna-cells', 900, '/api/lms/assets/image/biology_dna.png',
        '/api/lms/assets/image/biology_dna.png', 'Double helix structure and cellular specialization',
        120, '["Relate DNA coding to cellular specialization"]'::jsonb,
        '["Cells -> Tissues -> Organs -> Organ Systems -> Organism."]'::jsonb,
        '[{"start":0,"end":5,"text":"DNA inside every nucleus carries instructions for every protein."}]'::jsonb, '[]'::jsonb, '[]'::jsonb,
        '{"mode":"animated_video","frames":[{"title":"Cellular Organization","subtitle":"DNA -> Organelles -> Tissues -> Organs","color":"#4F46E5"}]}'::jsonb,
        NULL, '{"min_watch_pct": 10}'::jsonb, TRUE
    ),
    (
        'f2000001-0000-0000-0000-000000000002', v_school_id, c_bio_mastery, ch_bio_1,
        '2. Homeostasis & Feedback Loops (PDF Textbook)', 2, 'pdf',
        'Comprehensive illustrated PDF reading on negative and positive feedback regulation.',
        'Open the downloadable PDF textbook module.',
        '/api/lms/assets/pdf/biology-homeostasis.pdf', 720, '/api/lms/assets/image/biology_dna.png',
        NULL, NULL,
        100, '["Contrast negative and positive homeostatic loops"]'::jsonb,
        '["Receptor -> Control Center -> Effector maintains internal stability."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, '{}'::jsonb,
        NULL, '{"min_scroll_pct": 10}'::jsonb, TRUE
    ),

    -- Other Subject Courses Lessons (so every card in the catalog is 100% playable & complete!)
    (
        'f3000001-0000-0000-0000-000000000001', v_school_id, c_chem_react, ch_chem_1,
        '1. Writing & Balancing Chemical Equations', 1, 'text',
        'Step-by-step Law of Conservation of Mass stoichiometry method.',
        E'In every balanced chemical equation, total atoms of each element on the reactant side equal total atoms on the product side.\n\n### Example: Combustion of Hydrogen\n`2H₂(g) + O₂(g) → 2H₂O(l) + Energy`\n\n1. Count atoms on left vs right.\n2. Adjust stoichiometric coefficients (never change subscripts).\n3. Include state symbols `(s), (l), (g), (aq)`.',
        NULL, 600, '/api/lms/assets/image/chemical_reactions.png',
        '/api/lms/assets/image/chemical_reactions.png', 'Balanced stoichiometry illustration',
        100, '["Apply conservation of mass to balance equations"]'::jsonb,
        '["Always change coefficients in front of formulas, never chemical subscripts."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, '{}'::jsonb,
        NULL, '{"min_scroll_pct": 10}'::jsonb, TRUE
    ),
    (
        'f4000001-0000-0000-0000-000000000001', v_school_id, c_earth_mov, ch_earth_1,
        '1. Rotation, Axial Tilt & Seasons Visual Gallery', 1, 'image',
        'High-resolution planetary diagrams illustrating solstices, equinoxes, and day/night cycles.',
        'Explore each annotated planetary diagram carefully.',
        '/api/lms/assets/image/earth_movements.png', 480, '/api/lms/assets/image/earth_movements.png',
        '/api/lms/assets/image/earth_movements.png', 'Earth 23.5° axial tilt',
        80, '["Explain June 21 and December 21 solstices"]'::jsonb,
        '["Seasons happen because of axial tilt, NOT distance from the Sun."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb,
        '[{"url":"/api/lms/assets/image/earth_movements.png","caption":"Earth 23.5° Axial Tilt & Orbital Revolution"},{"url":"/api/lms/assets/image/photosynthesis_leaf.png","caption":"Solar Radiation Distribution across Latitudes"}]'::jsonb,
        '{}'::jsonb, NULL, '{"min_scroll_pct": 10}'::jsonb, TRUE
    ),
    (
        'f5000001-0000-0000-0000-000000000001', v_school_id, c_algebra, ch_alg_1,
        '1. Solving Quadratic Equations (x^2 + 2x - 3 = 0)', 1, 'text',
        'Visualizing parabolic roots, factorization, and the discriminant b² - 4ac.',
        E'Every quadratic equation takes standard form `ax² + bx + c = 0` (`a ≠ 0`).\n\n### Factorizing Example\nGiven `x² + 2x - 3 = 0`:\n- Find two numbers multiplying to `-3` and adding to `+2`: `+3` and `-1`.\n- Rewrite: `(x + 3)(x - 1) = 0`.\n- Roots: `x = -3` and `x = 1`.',
        NULL, 600, '/api/lms/assets/image/algebra_quadratic.png',
        '/api/lms/assets/image/algebra_quadratic.png', 'Quadratic equation chalk visualization',
        100, '["Factorize monic quadratics cleanly", "Check discriminant sign to count real roots"]'::jsonb,
        '["If D = b² - 4ac > 0 there are 2 distinct real roots."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, '{}'::jsonb,
        NULL, '{"min_scroll_pct": 10}'::jsonb, TRUE
    ),
    (
        'f5000001-0000-0000-0000-000000000002', v_school_id, c_algebra, ch_alg_1,
        '2. Algebra Checkpoint Quiz', 2, 'quiz',
        'Verify your skills on linear and quadratic equations.',
        'Attempt the linked Algebra exam quiz.',
        NULL, 720, '/api/lms/assets/image/algebra_quadratic.png', NULL, NULL,
        100, '["Solve quadratic equations quickly and accurately"]'::jsonb, '["Passing awards +100 XP."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, '{}'::jsonb, ex_alg_quiz, '{"require_quiz_pass": true}'::jsonb, TRUE
    ),
    (
        'f6000001-0000-0000-0000-000000000001', v_school_id, c_essay, ch_eng_1,
        '1. Architecting Persuasive Essays (PDF & Audio Guide)', 1, 'text',
        'Thesis design, PEEL paragraphs, and transition rhetoric.',
        E'Strong academic essays follow clear logical progression:\n\n1. **Hook & Context** leading into a debatable **Thesis Statement**.\n2. **Body Paragraphs (PEEL)**: Point, Evidence, Explanation, Link.\n3. **Counterargument & Rebuttal** strengthening credibility.\n4. **Synthesis Conclusion** answering "So what?".',
        NULL, 540, '/api/lms/assets/image/essay_books.png',
        '/api/lms/assets/image/essay_books.png', 'PEEL essay structure framework',
        100, '["Draft clear thesis-driven paragraphs"]'::jsonb,
        '["Never drop quotes without explaining how they prove your thesis."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, '{}'::jsonb, NULL, '{"min_scroll_pct": 10}'::jsonb, TRUE
    ),
    (
        'f7000001-0000-0000-0000-000000000001', v_school_id, c_force, ch_phy_1,
        '1. Newton''s Laws Interactive Concept Lab & Quiz', 1, 'interactive',
        'Interactive force-mass-acceleration simulator + challenge checkpoint.',
        'Experiment with force vectors and verify F = ma numerically.',
        NULL, 720, '/api/lms/assets/image/force_motion.png',
        '/api/lms/assets/image/force_motion.png', 'Force vectors and inertia diagram',
        120, '["Compute acceleration a = F/m for net forces"]'::jsonb,
        '["Zero net force implies zero acceleration (constant velocity)."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '[]'::jsonb,
        '{"kind":"physics_fma_simulator","prompt":"Calculate acceleration (a = F / m) when Force = 24 N and Mass = 6 kg","expected_answer":"4","unit":"m/s^2","hint":"Divide net force in Newtons by mass in kilograms."}'::jsonb,
        NULL, '{"min_scroll_pct": 10}'::jsonb, TRUE
    ),
    (
        'f7000001-0000-0000-0000-000000000002', v_school_id, c_force, ch_phy_1,
        '2. Force & Motion Problem Quiz', 2, 'quiz',
        'Timed Physics problem-solving quiz.',
        'Solve F = ma and inertia questions.', NULL, 900, '/api/lms/assets/image/force_motion.png', NULL, NULL,
        100, '["Solve Newton''s law problems cleanly"]'::jsonb, '["Earns +100 XP."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, '{}'::jsonb, ex_phy_quiz, '{"require_quiz_pass": true}'::jsonb, TRUE
    ),
    (
        'f8000001-0000-0000-0000-000000000001', v_school_id, c_python, ch_cs_1,
        '1. Python Variables, Loops & Clean Functions', 1, 'text',
        'Write readable Python programs with loops and functions.',
        E'Python makes algorithmic problem-solving clean and expressive.\n\n```python\ndef factorial(n: int) -> int:\n    result = 1\n    for i in range(2, n + 1):\n        result *= i\n    return result\n\nprint(factorial(5))  # Output: 120\n```\n\n- Use meaningful variable names.\n- Validate edge cases (`n <= 1`).',
        NULL, 600, '/api/lms/assets/image/python_code.png',
        '/api/lms/assets/image/python_code.png', 'Control flow visualization',
        100, '["Write iterative Python functions with clean type hints"]'::jsonb,
        '["Functions encapsulate reusable logic and make debugging far easier."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, '{}'::jsonb, NULL, '{"min_scroll_pct": 10}'::jsonb, TRUE
    ),
    (
        'f9000001-0000-0000-0000-000000000001', v_school_id, c_photo, ch_pho_1,
        '1. Light Reactions & Chlorophyll Absorption', 1, 'text',
        'How chloroplasts convert sunlight, water, and CO2 into glucose and oxygen.',
        E'Plants act as solar biochemical factories:\n\n`6CO₂ + 6H₂O + Sunlight --(Chlorophyll)--> C₆H₁₂O₆ + 6O₂`\n\n- **Chlorophyll a & b** absorb red and blue wavelengths strongly.\n- **Stomata** regulate CO2 intake and water vapor transpiration.',
        NULL, 540, '/api/lms/assets/image/photosynthesis_leaf.png',
        '/api/lms/assets/image/photosynthesis_leaf.png', 'Chloroplast and stomatal gas exchange',
        100, '["Write and explain the balanced photosynthesis equation"]'::jsonb,
        '["Oxygen released during photosynthesis comes from splitting water (photolysis)."]'::jsonb,
        '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, '{}'::jsonb, NULL, '{"min_scroll_pct": 10}'::jsonb, TRUE
    )
    ON CONFLICT (id) DO NOTHING;

    -- 5. Course Downloadable Resources (shown in Course Resources sidebar & Class Resources / Study Material tabs)
    INSERT INTO public.lms_course_resources (id, school_id, course_id, chapter_id, topic_id, title, description, resource_type, file_url, file_name, file_size_bytes, is_downloadable, sort_order) VALUES
    ('a1111111-0000-0000-0000-000000000001', v_school_id, c_resp_sys, ch_resp_1, NULL, 'Complete Notes (PDF)', 'Concise illustrated revision notes covering all respiratory organs, gas laws, and formulas.', 'pdf', '/api/lms/assets/pdf/respiratory-notes.pdf', 'Human_Respiratory_Notes.pdf', 1843200, TRUE, 1),
    ('a1111111-0000-0000-0000-000000000002', v_school_id, c_resp_sys, ch_resp_1, NULL, 'Important Diagrams', 'High-resolution labeled diagrams of Lungs, Trachea, Alveoli & Diaphragm.', 'image', '/api/lms/assets/image/lungs_respiratory.png', 'Respiratory_Diagrams.png', 842000, TRUE, 2),
    ('a1111111-0000-0000-0000-000000000003', v_school_id, c_resp_sys, ch_resp_1, NULL, 'Worksheet (Practice)', '15-question printable worksheet with answer key on breathing mechanics.', 'worksheet', '/api/lms/assets/pdf/respiratory-worksheet.pdf', 'Respiratory_Worksheet.pdf', 954000, TRUE, 3),
    ('a1111111-0000-0000-0000-000000000004', v_school_id, c_algebra, ch_alg_1, NULL, 'Quadratic Formulas Cheat Sheet', 'Discriminant cases, vertex form, and sum/product of roots reference PDF.', 'pdf', '/api/lms/assets/pdf/algebra-cheat-sheet.pdf', 'Algebra_Formulas.pdf', 720000, TRUE, 1),
    ('a1111111-0000-0000-0000-000000000005', v_school_id, c_bio_mastery, ch_bio_1, NULL, 'Homeostasis Study Guide (PDF)', 'Visual feedback loops & organ coordination summary.', 'pdf', '/api/lms/assets/pdf/biology-homeostasis.pdf', 'Biology_Homeostasis.pdf', 1240000, TRUE, 1)
    ON CONFLICT (id) DO NOTHING;

    -- 6. Seed Teacher Assignments for Class-Section Screen (`Assigned by Teacher` tab!)
    IF v_teacher_bio IS NOT NULL THEN
        INSERT INTO public.lms_teacher_assignments (
            id, school_id, academic_session, class_id, section_id, course_id, teacher_id,
            title, instructions, priority, requirement_type, due_date, xp_reward, publication_status
        ) VALUES
        (
            'b1111111-0000-0000-0000-000000000001', v_school_id, '2026-27', v_cls_8, v_sec_8a, c_resp_sys, v_teacher_bio,
            'Complete Human Respiratory System & Practice Quiz',
            'Watch Lesson 1 & 3, read Lesson 2 carefully, and score at least 50% on the Quick Revision & Practice Quiz.',
            'HIGH', 'mandatory', NOW() + INTERVAL '5 days', 150, 'published'
        ),
        (
            'b1111111-0000-0000-0000-000000000002', v_school_id, '2026-27', v_cls_8, v_sec_8a, c_python, v_teacher_math,
            'Python Control Flow Starter Assignment',
            'Read the Python functions lesson and practice writing factorial and prime check loops.',
            'NORMAL', 'recommended', NOW() + INTERVAL '7 days', 100, 'published'
        ),
        (
            'b1111111-0000-0000-0000-000000000003', v_school_id, '2026-27', v_cls_10, v_sec_10a, c_algebra, v_teacher_math,
            'Quadratic Factorization Weekly Practice',
            'Complete Algebra Fundamentals Module 1 and submit the Checkpoint Quiz.',
            'HIGH', 'mandatory', NOW() + INTERVAL '4 days', 120, 'published'
        )
        ON CONFLICT (id) DO NOTHING;
    END IF;

    -- 7. Seed Realistic Discussion & Q&A Starter Threads
    IF v_teacher_bio IS NOT NULL THEN
        DECLARE
            v_student_author UUID;
        BEGIN
            SELECT id INTO v_student_author
            FROM public.profiles
            WHERE school_id = v_school_id
            ORDER BY CASE WHEN id = '10000000-0000-0000-0000-000000000001'::UUID THEN 0 WHEN LOWER(role) = 'student' THEN 1 ELSE 2 END, created_at ASC
            LIMIT 1;

            INSERT INTO public.lms_discussions (id, school_id, course_id, topic_id, author_id, post_kind, title, body, likes_count, is_pinned, is_answered)
            VALUES
            (
                'c9111111-0000-0000-0000-000000000001', v_school_id, c_resp_sys, 'f1000001-0000-0000-0000-000000000003',
                v_teacher_bio, 'discussion',
                'Welcome to Human Respiratory System! Tips for mastering diaphragm mechanics',
                'Tip: Place your hand on your abdomen while taking a slow deep breath—you can actually feel the diaphragm moving downward as your lungs expand!',
                18, TRUE, TRUE
            ),
            (
                'c9111111-0000-0000-0000-000000000002', v_school_id, c_resp_sys, 'f1000001-0000-0000-0000-000000000002',
                COALESCE(v_student_author, v_teacher_bio), 'qa',
                'Why does the trachea have C-shaped cartilage rings instead of complete O-rings?',
                'In Lesson 2 it mentions C-shaped rings on the trachea. Why aren''t they closed all the way around?',
                12, FALSE, TRUE
            )
            ON CONFLICT (id) DO NOTHING;

            INSERT INTO public.lms_discussions (id, school_id, course_id, topic_id, parent_id, author_id, post_kind, body, likes_count, is_useful)
            VALUES (
                'c9111111-0000-0000-0000-000000000003', v_school_id, c_resp_sys, 'f1000001-0000-0000-0000-000000000002',
                'c9111111-0000-0000-0000-000000000002', v_teacher_bio, 'qa',
                'Great question! The open back of each C-ring faces the esophagus right behind the trachea, allowing the esophagus to expand smoothly when you swallow food while keeping the airway propped open.',
                14, TRUE
            ) ON CONFLICT (id) DO NOTHING;
        END;
    END IF;
END $$;
