-- ============================================================================
-- Migration 616: Innovative Showcase Default Templates & Studio Polish
-- Upgrades fn_ra_build_default_document_schema with rich, multi-variant
-- Wave/Heritage/Higher-Ed/Diagnostic/Certificate layouts + smart conditional rules,
-- and seeds 6 high-craft default showcase templates per school.
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.fn_ra_build_innovative_schema(
    p_variant text DEFAULT 'CBSE_OCEAN_WAVE_PRO',
    p_primary_color text DEFAULT '#1D4ED8',
    p_accent_color text DEFAULT '#F59E0B',
    p_layout text DEFAULT 'Portrait',
    p_paper_size text DEFAULT 'A4'
)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_var TEXT := upper(COALESCE(p_variant, 'CBSE_OCEAN_WAVE_PRO'));
    v_is_land BOOLEAN := (upper(COALESCE(p_layout, 'Portrait')) = 'LANDSCAPE' OR v_var IN ('COACHING_RANK_DIAGNOSTIC', 'CERTIFICATE_ACADEMIC_MERIT'));
    v_is_univ BOOLEAN := (v_var IN ('UNIVERSITY_CBCS_SEMESTER', 'UNIVERSITY_CBCS_TRANSCRIPT'));
    v_is_cert BOOLEAN := (v_var = 'CERTIFICATE_ACADEMIC_MERIT');
    v_w NUMERIC := CASE WHEN v_is_land THEN 1123 ELSE 794 END;
    v_h NUMERIC := CASE WHEN v_is_land THEN 794 ELSE 1123 END;
    v_cw NUMERIC := v_w - 48;
    v_pages JSONB;
    v_p1 JSONB;
BEGIN
    IF v_is_cert THEN
        v_p1 := jsonb_build_array(
            jsonb_build_object(
                'id', 'cmp_cert_banner', 'type', 'institution_banner', 'category', 'Institution & Branding',
                'title', 'Ceremonial Certificate Header', 'x', 24, 'y', 22, 'w', v_cw, 'h', 142, 'z_index', 1,
                'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', p_primary_color, 'accent_color', p_accent_color, 'text_color', '#0F172A', 'wave_banner', TRUE, 'wave_style', 'modern_ribbon', 'border_radius', 10),
                'props', jsonb_build_object('report_heading', 'CERTIFICATE OF ACADEMIC MERIT', 'show_logo', TRUE, 'show_affiliation', TRUE, 'show_qr', TRUE),
                'data_binding', jsonb_build_object('field', 'institution.name', 'formatter', 'uppercase', 'fallback', 'Institution Name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
                'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
            ),
            jsonb_build_object(
                'id', 'cmp_cert_citation', 'type', 'heading', 'category', 'Layout Components',
                'title', 'Honor Citation Headline', 'x', 110, 'y', 200, 'w', v_cw - 172, 'h', 52, 'z_index', 2,
                'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FFFFFF', 'text_color', '#1E3A8A', 'font_size', 22, 'font_weight', 'bold', 'align', 'center', 'border_width', 0),
                'props', jsonb_build_object('text', 'Awarded With Distinction To:'),
                'data_binding', jsonb_build_object('field', 'student.name', 'formatter', 'uppercase', 'fallback', 'Student Name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
                'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
            ),
            jsonb_build_object(
                'id', 'cmp_cert_desc', 'type', 'rich_text', 'category', 'Layout Components',
                'title', 'Merit Citation Body', 'x', 110, 'y', 274, 'w', v_cw - 172, 'h', 84, 'z_index', 3,
                'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FFFBEB', 'border_color', '#FDE68A', 'border_width', 1.2, 'border_radius', 10, 'text_color', '#1E293B', 'font_size', 13, 'align', 'center', 'padding', 14),
                'props', jsonb_build_object('text', 'In recognition of exemplary scholastic excellence and top academic standing in Class / Programme:'),
                'data_binding', jsonb_build_object('field', 'student.class_section', 'fallback', 'Class'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
                'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
            ),
            jsonb_build_object(
                'id', 'cmp_cert_pct', 'type', 'summary_percentage', 'category', 'Summary Components',
                'title', 'Score Achieved', 'x', 170, 'y', 390, 'w', 240, 'h', 86, 'z_index', 4,
                'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#EFF6FF', 'border_color', '#BFDBFE', 'accent_color', p_primary_color, 'text_color', '#0F172A', 'border_radius', 10),
                'props', jsonb_build_object('label', 'Aggregate Percentage', 'icon', 'percent'),
                'data_binding', jsonb_build_object('field', 'results.percentage', 'decimals', 2, 'unit', '%', 'fallback', '0.00%'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
                'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
            ),
            jsonb_build_object(
                'id', 'cmp_cert_rank', 'type', 'summary_rank', 'category', 'Summary Components',
                'title', 'Institution Rank', 'x', 440, 'y', 390, 'w', 240, 'h', 86, 'z_index', 5,
                'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FEF3C7', 'border_color', '#FCD34D', 'accent_color', '#D97706', 'text_color', '#0F172A', 'border_radius', 10),
                'props', jsonb_build_object('label', 'Merit Standing', 'icon', 'rank'),
                'data_binding', jsonb_build_object('field', 'results.rank_display', 'fallback', '#1'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
                'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
            ),
            jsonb_build_object(
                'id', 'cmp_cert_grade', 'type', 'summary_result_status', 'category', 'Summary Components',
                'title', 'Honor Outcome', 'x', 710, 'y', 390, 'w', 240, 'h', 86, 'z_index', 6,
                'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#ECFDF5', 'border_color', '#A7F3D0', 'accent_color', '#059669', 'text_color', '#065F46', 'border_radius', 10),
                'props', jsonb_build_object('label', 'Award Classification', 'icon', 'result'),
                'data_binding', jsonb_build_object('field', 'results.status', 'fallback', 'DISTINCTION'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
                'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
            ),
            jsonb_build_object(
                'id', 'cmp_cert_sig', 'type', 'signature_block', 'category', 'Signature & Authentication',
                'title', 'Official Signatories & Seal', 'x', 60, 'y', v_h - 142, 'w', v_cw - 72, 'h', 106, 'z_index', 7,
                'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('accent_color', p_primary_color, 'border_color', '#64748B', 'text_color', '#0F172A'),
                'props', jsonb_build_object('left_label', 'Controller of Examinations', 'center_seal', TRUE, 'right_label', 'Principal / Director'),
                'data_binding', jsonb_build_object('field', 'institution.name', 'fallback', 'Seal'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
                'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
            )
        );
        v_pages := jsonb_build_array(jsonb_build_object('id', 'page_1', 'name', 'Page 1 - Merit Certificate', 'background', '#FFFFFF', 'watermark_text', '', 'components', v_p1));
    ELSIF v_var = 'COACHING_RANK_DIAGNOSTIC' THEN
        -- Landscape side-by-side Diagnostic Table + Live Comparison Chart
        v_p1 := jsonb_build_array(
            jsonb_build_object(
                'id', 'cmp_hdr', 'type', 'institution_banner', 'category', 'Institution & Branding',
                'title', 'Diagnostic Banner', 'x', 24, 'y', 18, 'w', v_cw, 'h', 112, 'z_index', 1, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', p_primary_color, 'accent_color', p_accent_color, 'wave_banner', TRUE, 'wave_style', 'modern_ribbon', 'border_radius', 8),
                'props', jsonb_build_object('report_heading', 'DIAGNOSTIC SCORE CARD', 'show_logo', TRUE, 'show_qr', TRUE),
                'data_binding', jsonb_build_object('field', 'institution.name', 'formatter', 'uppercase', 'fallback', 'Academy'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_stu', 'type', 'student_info', 'category', 'Student Information',
                'title', 'Candidate Profile', 'x', 24, 'y', 142, 'w', v_cw, 'h', 96, 'z_index', 2, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8),
                'props', jsonb_build_object('columns', 2),
                'data_binding', jsonb_build_object('field', 'student.name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_tbl', 'type', 'subject_table', 'category', 'Marks & Academic Results',
                'title', 'Subject Breakdown Table', 'x', 24, 'y', 250, 'w', 590, 'h', 260, 'z_index', 3, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('header_color', p_primary_color, 'row_color', '#FFFFFF', 'alt_row_color', '#F8FAFC', 'border_color', '#CBD5E1'),
                'props', jsonb_build_object('show_total_row', TRUE, 'show_grade', TRUE, 'show_grade_point', TRUE, 'show_grace_if_given', TRUE, 'show_credits', FALSE),
                'data_binding', jsonb_build_object('field', 'results.subjects'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_chart', 'type', 'chart_subject_bar', 'category', 'Charts & Visualizations',
                'title', 'Benchmark Chart (Highest vs Avg vs Student)', 'x', 628, 'y', 250, 'w', v_cw - 604, 'h', 260, 'z_index', 4, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('primary_color', p_primary_color, 'accent_color', p_accent_color, 'background_color', '#FFFFFF', 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8),
                'props', jsonb_build_object('chart_title', 'Batch Benchmark Analysis'),
                'data_binding', jsonb_build_object('field', 'results.subjects'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_k1', 'type', 'summary_percentage', 'category', 'Summary Components', 'title', 'Percentage',
                'x', 24, 'y', 524, 'w', 256, 'h', 70, 'z_index', 5, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#F5F3FF', 'border_color', '#DDD6FE', 'accent_color', '#7C3AED'),
                'props', jsonb_build_object('label', 'Score %'),
                'data_binding', jsonb_build_object('field', 'results.percentage', 'decimals', 2, 'unit', '%'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_k2', 'type', 'summary_rank', 'category', 'Summary Components', 'title', 'Batch Rank',
                'x', 294, 'y', 524, 'w', 256, 'h', 70, 'z_index', 6, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FFF7ED', 'border_color', '#FED7AA', 'accent_color', '#EA580C'),
                'props', jsonb_build_object('label', 'Rank'),
                'data_binding', jsonb_build_object('field', 'results.rank_display'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_k3', 'type', 'summary_result_status', 'category', 'Summary Components', 'title', 'Outcome',
                'x', 564, 'y', 524, 'w', 256, 'h', 70, 'z_index', 7, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#ECFDF5', 'border_color', '#A7F3D0', 'accent_color', '#059669'),
                'props', jsonb_build_object('label', 'Qualification'),
                'data_binding', jsonb_build_object('field', 'results.status'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_k4', 'type', 'summary_card', 'category', 'Summary Components', 'title', 'Attendance',
                'x', 834, 'y', 524, 'w', v_cw - 810, 'h', 70, 'z_index', 8, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#EFF6FF', 'border_color', '#BFDBFE', 'accent_color', '#2563EB'),
                'props', jsonb_build_object('label', 'Attendance'),
                'data_binding', jsonb_build_object('field', 'attendance.summary'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_sig', 'type', 'signature_block', 'category', 'Signature & Authentication', 'title', 'Signatures',
                'x', 24, 'y', v_h - 120, 'w', v_cw, 'h', 90, 'z_index', 9, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('accent_color', p_primary_color),
                'props', jsonb_build_object('left_label', 'Academic Mentor', 'center_seal', TRUE, 'right_label', 'Centre Director'),
                'data_binding', jsonb_build_object('field', 'institution.name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            )
        );
        v_pages := jsonb_build_array(jsonb_build_object('id', 'page_1', 'name', 'Page 1 - Diagnostic Scorecard', 'background', '#FFFFFF', 'watermark_text', '', 'components', v_p1));
    ELSE
        -- Standard Portrait Academic Report Card / CBCS Transcript / Heritage Sheet (matching screenshot aesthetic!)
        v_p1 := jsonb_build_array(
            jsonb_build_object(
                'id', 'cmp_header_banner', 'type', 'institution_banner', 'category', 'Institution & Branding',
                'title', 'Institution Header Banner', 'x', 20, 'y', 16, 'w', v_w - 40, 'h', 142, 'z_index', 1, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', p_primary_color, 'accent_color', p_accent_color, 'text_color', '#0F172A', 'wave_banner', TRUE, 'wave_style', 'modern_ribbon', 'border_radius', 8),
                'props', jsonb_build_object(
                    'report_heading', CASE WHEN v_is_univ THEN 'OFFICIAL SEMESTER TRANSCRIPT' ELSE 'REPORT CARD' END,
                    'show_logo', TRUE, 'show_affiliation', TRUE, 'show_qr', TRUE
                ),
                'data_binding', jsonb_build_object('field', 'institution.name', 'formatter', 'uppercase', 'fallback', 'Institution'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb),
                'advanced', jsonb_build_object('keep_together', TRUE, 'print_visible', TRUE, 'screen_visible', TRUE)
            ),
            jsonb_build_object(
                'id', 'cmp_student_photo', 'type', 'student_photo', 'category', 'Student Information',
                'title', 'Student Photograph', 'x', 24, 'y', 170, 'w', 110, 'h', 116, 'z_index', 2, 'locked', FALSE, 'visible', NOT v_is_univ,
                'style', jsonb_build_object('background_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_width', 1.4, 'border_radius', 10),
                'props', jsonb_build_object('shape', 'rounded'),
                'data_binding', jsonb_build_object('field', 'student.photo', 'fallback', ''),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_student_info', 'type', 'student_info', 'category', 'Student Information',
                'title', 'Student Profile Card', 'x', CASE WHEN v_is_univ THEN 24 ELSE 148 END, 'y', 170,
                'w', CASE WHEN v_is_univ THEN v_cw ELSE v_cw - 124 END, 'h', 116, 'z_index', 3, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 10, 'text_color', '#0F172A'),
                'props', jsonb_build_object('columns', 2),
                'data_binding', jsonb_build_object('field', 'student.name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_subject_table', 'type', 'subject_table', 'category', 'Marks & Academic Results',
                'title', 'Subject Table', 'x', 24, 'y', 300, 'w', v_cw, 'h', 306, 'z_index', 4, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('header_color', p_primary_color, 'row_color', '#FFFFFF', 'alt_row_color', '#F8FAFC', 'border_color', '#CBD5E1', 'border_radius', 8),
                'props', jsonb_build_object(
                    'section_title', CASE WHEN v_is_univ THEN 'Course Credits & Grade Statement' ELSE 'Subject-wise Marks' END,
                    'table_style', 'Modern (Striped)',
                    'show_total_row', TRUE,
                    'auto_calculate_total', TRUE,
                    'show_percentage', TRUE,
                    'show_grade', TRUE,
                    'show_grade_point', TRUE,
                    'show_grace_if_given', TRUE,
                    'show_credits', v_is_univ
                ),
                'data_binding', jsonb_build_object('field', 'results.subjects'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_kpi_pct', 'type', 'summary_percentage', 'category', 'Summary Components',
                'title', 'Percentage Card', 'x', 24, 'y', 622, 'w', (v_cw - 36) / 4.0, 'h', 74, 'z_index', 5, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#F5F3FF', 'border_color', '#DDD6FE', 'border_width', 1, 'border_radius', 10, 'accent_color', '#7C3AED'),
                'props', jsonb_build_object('label', 'Percentage', 'icon', 'percent'),
                'data_binding', jsonb_build_object('field', 'results.percentage', 'decimals', 2, 'unit', '%'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_kpi_gpa', 'type', 'summary_gpa', 'category', 'Summary Components',
                'title', 'GPA Card', 'x', 24 + ((v_cw - 36) / 4.0) + 12, 'y', 622, 'w', (v_cw - 36) / 4.0, 'h', 74, 'z_index', 6, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FEFCE8', 'border_color', '#FDE68A', 'border_width', 1, 'border_radius', 10, 'accent_color', '#D97706'),
                'props', jsonb_build_object('label', CASE WHEN v_is_univ THEN 'SGPA / CGPA' ELSE 'GPA' END, 'icon', 'gpa'),
                'data_binding', jsonb_build_object('field', 'results.cgpa', 'decimals', 2),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_kpi_res', 'type', 'summary_result_status', 'category', 'Summary Components',
                'title', 'Result Card', 'x', 24 + (((v_cw - 36) / 4.0) + 12) * 2, 'y', 622, 'w', (v_cw - 36) / 4.0, 'h', 74, 'z_index', 7, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#ECFDF5', 'border_color', '#A7F3D0', 'border_width', 1, 'border_radius', 10, 'accent_color', '#059669', 'text_color', '#065F46'),
                'props', jsonb_build_object('label', 'Result', 'icon', 'result'),
                'data_binding', jsonb_build_object('field', 'results.status'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_kpi_rnk', 'type', 'summary_rank', 'category', 'Summary Components',
                'title', 'Rank Card', 'x', 24 + (((v_cw - 36) / 4.0) + 12) * 3, 'y', 622, 'w', (v_cw - 36) / 4.0, 'h', 74, 'z_index', 8, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FFF7ED', 'border_color', '#FED7AA', 'border_width', 1, 'border_radius', 10, 'accent_color', '#EA580C'),
                'props', jsonb_build_object('label', CASE WHEN v_is_univ THEN 'Standing' ELSE 'Rank' END, 'icon', 'rank'),
                'data_binding', jsonb_build_object('field', CASE WHEN v_is_univ THEN 'results.promotion_status' ELSE 'results.rank_display' END),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_rem_t', 'type', 'teacher_remarks', 'category', 'Remarks & Recommendations',
                'title', 'Teacher Remarks', 'x', 24, 'y', 712, 'w', (v_cw - 14) / 2.0, 'h', 86, 'z_index', 9, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#EFF6FF', 'border_color', '#BFDBFE', 'border_width', 1, 'border_radius', 10),
                'props', jsonb_build_object('heading', 'Teacher''s Remarks'),
                'data_binding', jsonb_build_object('field', 'results.teacher_remarks', 'fallback', 'Shows consistent academic excellence and positive participation.'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_rem_p', 'type', 'principal_remarks', 'category', 'Remarks & Recommendations',
                'title', 'Principal Remarks', 'x', 24 + ((v_cw - 14) / 2.0) + 14, 'y', 712, 'w', (v_cw - 14) / 2.0, 'h', 86, 'z_index', 10, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#F5F3FF', 'border_color', '#DDD6FE', 'border_width', 1, 'border_radius', 10),
                'props', jsonb_build_object('heading', CASE WHEN v_is_univ THEN 'Dean / Controller Remarks' ELSE 'Principal''s Remarks' END),
                'data_binding', jsonb_build_object('field', 'results.principal_remarks', 'fallback', 'Commendable performance. Keep up the great momentum!'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            ),
            jsonb_build_object(
                'id', 'cmp_cond_honor', 'type', 'heading', 'category', 'Summary Components',
                'title', 'Conditional Distinction Callout', 'x', 24, 'y', 810, 'w', v_cw, 'h', 34, 'z_index', 11, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('background_color', '#FEF3C7', 'border_color', '#F59E0B', 'border_width', 1, 'border_radius', 8, 'text_color', '#92400E', 'font_size', 11.5, 'font_weight', 'bold', 'align', 'center'),
                'props', jsonb_build_object('text', 'HONOR ROLL DISTINCTION ACHIEVER (Score >= 80%)'),
                'data_binding', jsonb_build_object('field', 'results.grade', 'fallback', 'A1'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', jsonb_build_array(jsonb_build_object('field', 'results.percentage', 'operator', 'gte', 'value', '80')))
            ),
            jsonb_build_object(
                'id', 'cmp_signatures', 'type', 'signature_block', 'category', 'Signature & Authentication',
                'title', 'Signatures & Institutional Seal', 'x', 24, 'y', v_h - 146, 'w', v_cw, 'h', 110, 'z_index', 12, 'locked', FALSE, 'visible', TRUE,
                'style', jsonb_build_object('accent_color', p_primary_color, 'border_color', '#64748B', 'text_color', '#0F172A'),
                'props', jsonb_build_object(
                    'left_label', CASE WHEN v_is_univ THEN 'HOD / Faculty Advisor' ELSE 'Class Teacher' END,
                    'center_seal', TRUE,
                    'right_label', CASE WHEN v_is_univ THEN 'Controller of Examinations' ELSE 'Principal' END
                ),
                'data_binding', jsonb_build_object('field', 'institution.name'),
                'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
            )
        );

        v_pages := jsonb_build_array(
            jsonb_build_object('id', 'page_1', 'name', 'Page 1 - Main Report Card', 'background', '#FFFFFF', 'watermark_text', '', 'components', v_p1),
            jsonb_build_object(
                'id', 'page_2', 'name', 'Page 2 - Analytics & Co-Scholastic', 'background', '#FFFFFF', 'watermark_text', '',
                'components', jsonb_build_array(
                    jsonb_build_object(
                        'id', 'cmp_p2_chart', 'type', 'chart_subject_bar', 'category', 'Charts & Visualizations',
                        'title', 'Subject Performance Analysis', 'x', 24, 'y', 36, 'w', v_cw, 'h', 280, 'z_index', 1, 'locked', FALSE, 'visible', TRUE,
                        'style', jsonb_build_object('primary_color', p_primary_color, 'accent_color', p_accent_color, 'background_color', '#FFFFFF', 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8),
                        'props', jsonb_build_object('chart_title', 'Class Highest vs Class Average vs Obtained (%)'),
                        'data_binding', jsonb_build_object('field', 'results.subjects'),
                        'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
                    ),
                    jsonb_build_object(
                        'id', 'cmp_p2_coscholastic', 'type', 'co_scholastic_table', 'category', 'Marks & Academic Results',
                        'title', 'Co-Scholastic & Discipline Scales', 'x', 24, 'y', 340, 'w', v_cw, 'h', 200, 'z_index', 2, 'locked', FALSE, 'visible', NOT v_is_univ,
                        'style', jsonb_build_object('header_color', p_primary_color, 'border_color', '#CBD5E1', 'border_width', 1, 'border_radius', 8),
                        'props', jsonb_build_object('heading', 'Co-Scholastic Areas & Behavioural Traits'),
                        'data_binding', jsonb_build_object('field', 'results.subjects'),
                        'conditions', jsonb_build_object('logic', 'AND', 'rules', '[]'::jsonb)
                    )
                )
            )
        );
    END IF;

    RETURN jsonb_build_object(
        'schema_version', 2,
        'paper_size', COALESCE(NULLIF(upper(p_paper_size),''), 'A4'),
        'orientation', CASE WHEN v_is_land THEN 'Landscape' ELSE 'Portrait' END,
        'width_px', v_w,
        'height_px', v_h,
        'margins', jsonb_build_object('top', 24, 'right', 24, 'bottom', 24, 'left', 24),
        'header', jsonb_build_object('enabled', TRUE, 'height', 42, 'text', '', 'show_on_first', FALSE, 'show_on_subsequent', TRUE),
        'footer', jsonb_build_object('enabled', TRUE, 'height', 30, 'text', 'Verified Institutional Academic Document', 'show_page_numbers', TRUE),
        'theme_key', v_var,
        'pages', v_pages
    );
END;
$$;

-- Upgrade existing default templates & insert rich innovative showcase templates per school
DO $$
DECLARE
    v_sch RECORD;
    v_ocean_th UUID;
    v_em_th UUID;
    v_sun_th UUID;
    v_corp_th UUID;
    v_purp_th UUID;
BEGIN
    FOR v_sch IN SELECT id FROM public.schools LOOP
        PERFORM public.fn_ra_studio_seed_themes(v_sch.id);

        SELECT id INTO v_ocean_th FROM public.ra_template_themes WHERE school_id = v_sch.id AND theme_code = 'OCEAN_BLUE' LIMIT 1;
        SELECT id INTO v_em_th FROM public.ra_template_themes WHERE school_id = v_sch.id AND theme_code = 'EMERALD_GREEN' LIMIT 1;
        SELECT id INTO v_sun_th FROM public.ra_template_themes WHERE school_id = v_sch.id AND theme_code = 'CLASSIC_ACADEMIC' LIMIT 1;
        SELECT id INTO v_corp_th FROM public.ra_template_themes WHERE school_id = v_sch.id AND theme_code = 'MODERN_CORPORATE' LIMIT 1;
        SELECT id INTO v_purp_th FROM public.ra_template_themes WHERE school_id = v_sch.id AND theme_code = 'ROYAL_PURPLE' LIMIT 1;

        -- Make sure Standard / older legacy templates get upgraded visual wave schema & CBSE Ocean Wave Pro shines as default
        UPDATE public.ra_report_templates
        SET is_default = FALSE
        WHERE school_id = v_sch.id AND template_code IS NULL AND is_default = TRUE;

        INSERT INTO public.ra_report_templates (
            school_id, template_code, template_name, report_type, document_category, format, layout, paper_size,
            header_style, footer_style, recommended_for, institution_tier, description,
            theme_id, branding_config, content_options, rules_config, document_schema, pages_count,
            status, approval_status, is_default, is_favorite, custom_settings
        )
        VALUES
        (
            v_sch.id, 'CBSE_OCEAN_WAVE_PRO', 'CBSE Term Report Card — Ocean Wave Pro', 'Report Card', 'ANNUAL_REPORT_CARD', 'PDF', 'Portrait', 'A4',
            'Ocean Wave Ribbon + QR Seal', 'Signatures + Wave Ribbon', 'Class 1 - 12 • CBSE, ICSE & State Board Schools', 'SCHOOL_SECONDARY',
            'Flagship 2-page modern blue & gold wave report card with student photo, 7-col weighted marks table, 4 KPI cards, conditional Honors badge, teacher/principal remarks & page-2 analytics.',
            v_ocean_th,
            '{"style_key":"CBSE_OCEAN_WAVE_PRO","primary_color":"#1D4ED8","accent_color":"#F59E0B","border_style":"wave_banner","show_seal":true}'::jsonb,
            '{"include_logo":true,"include_photo":true,"include_qr":true,"include_grades":true,"include_attendance":true,"include_remarks":true,"include_signature":true,"co_scholastic":true,"performance_graph":true,"class_rank":true,"show_grace_if_given":true}'::jsonb,
            '{"show_highest_avg":true,"show_grading_key":true}'::jsonb,
            public.fn_ra_build_innovative_schema('CBSE_OCEAN_WAVE_PRO', '#1D4ED8', '#F59E0B', 'Portrait', 'A4'),
            2, 'Active', 'PUBLISHED', TRUE, TRUE, '{"studio_designed":true}'::jsonb
        ),
        (
            v_sch.id, 'UNIVERSITY_CBCS_SEMESTER', 'University CBCS Semester Grade Transcript', 'Transcript', 'SEMESTER_RESULT', 'PDF', 'Portrait', 'A4',
            'Midnight Corporate Seal + QR', 'Controller & Registrar', 'UG / PG / Engineering / Management Colleges & Universities', 'HIGHER_ED',
            'Higher-Ed Choice Based Credit System (CBCS) grade card featuring Course Credits, SGPA/CGPA cards, Dean remarks, and Controller verification.',
            v_corp_th,
            '{"style_key":"UNIVERSITY_CBCS_TRANSCRIPT","primary_color":"#0F172A","accent_color":"#2563EB","border_style":"transcript_ledger","show_seal":true}'::jsonb,
            '{"include_logo":true,"include_photo":false,"include_qr":true,"include_grades":true,"show_credits_sgpa":true,"show_grace_if_given":true}'::jsonb,
            '{"show_credits":true}'::jsonb,
            public.fn_ra_build_innovative_schema('UNIVERSITY_CBCS_SEMESTER', '#0F172A', '#2563EB', 'Portrait', 'A4'),
            2, 'Active', 'PUBLISHED', FALSE, FALSE, '{"studio_designed":true}'::jsonb
        ),
        (
            v_sch.id, 'COACHING_RANK_DIAGNOSTIC', 'Competitive & Coaching Diagnostic Scorecard', 'Mark Sheet', 'MONTHLY_ASSESSMENT_REPORT', 'BOTH', 'Landscape', 'A4',
            'Indigo Diagnostic Banner', 'Mentor & Centre Director', 'Class 11 - 12, JEE / NEET / Test Series Institutes', 'INSTITUTE',
            'Landscape side-by-side scorecard pairing weighted subject breakdown with real Highest/Class Avg/Student bar graph & batch rank strip.',
            v_purp_th,
            '{"style_key":"COACHING_DIAGNOSTIC","primary_color":"#5B21B6","accent_color":"#10B981","border_style":"wave_banner","show_seal":true}'::jsonb,
            '{"include_logo":true,"include_qr":true,"performance_graph":true,"class_rank":true,"show_grace_if_given":true}'::jsonb,
            '{"show_highest_avg":true}'::jsonb,
            public.fn_ra_build_innovative_schema('COACHING_RANK_DIAGNOSTIC', '#5B21B6', '#10B981', 'Landscape', 'A4'),
            1, 'Active', 'PUBLISHED', FALSE, TRUE, '{"studio_designed":true}'::jsonb
        ),
        (
            v_sch.id, 'CERTIFICATE_ACADEMIC_MERIT', 'Certificate of Academic Merit & Excellence', 'Certificate', 'MERIT_CERTIFICATE', 'PDF', 'Landscape', 'A4',
            'Gold & Royal Blue Ribbon', 'Institutional Crest Seal', 'Rank Holders, Toppers & Honor Roll Awards', 'SCHOOL_PRIMARY',
            'Formal landscape merit certificate dynamically citing student name, class, aggregate percentage, merit rank and institutional signatures.',
            v_sun_th,
            '{"style_key":"ORNAMENTAL_HERITAGE","primary_color":"#991B1B","accent_color":"#F59E0B","border_style":"double_frame","show_seal":true}'::jsonb,
            '{"include_logo":true,"include_qr":true,"include_signature":true,"class_rank":true}'::jsonb,
            '{}'::jsonb,
            public.fn_ra_build_innovative_schema('CERTIFICATE_ACADEMIC_MERIT', '#991B1B', '#F59E0B', 'Landscape', 'A4'),
            1, 'Active', 'PUBLISHED', FALSE, FALSE, '{"studio_designed":true}'::jsonb
        )
        ON CONFLICT (school_id, template_code) WHERE template_code IS NOT NULL DO UPDATE
        SET document_schema = EXCLUDED.document_schema,
            theme_id = COALESCE(ra_report_templates.theme_id, EXCLUDED.theme_id),
            branding_config = EXCLUDED.branding_config,
            content_options = EXCLUDED.content_options,
            pages_count = EXCLUDED.pages_count,
            custom_settings = EXCLUDED.custom_settings,
            is_default = CASE WHEN ra_report_templates.template_code = 'CBSE_OCEAN_WAVE_PRO' THEN TRUE ELSE ra_report_templates.is_default END;

        -- Upgrade legacy Standard/CBSE templates so none look cramped in Builder
        UPDATE public.ra_report_templates
        SET document_schema = public.fn_ra_build_innovative_schema('CBSE_OCEAN_WAVE_PRO', '#1D4ED8', '#0EA5E9', 'Portrait', 'A4'),
            pages_count = 2
        WHERE school_id = v_sch.id
          AND template_code IN ('CBSE_CLASSIC_GRAPH', 'EMERALD_TRAIT_RUBRIC', 'VIOLET_ANALYTICAL');
    END LOOP;
END $$;

COMMIT;
