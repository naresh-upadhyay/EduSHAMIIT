-- ============================================================================
-- Migration 600: Leaderboard & XP Platform — Module Stored Procedures (Full CRUD)
-- Covers:
--   - Competitions CRUD, Lifecycle Transitions, Join/Leave, Submissions, Review, Finalize
--   - Goals & OKRs CRUD, Key Results CRUD, Assign, Progress, ERP Sync, Milestones CRUD, Complete
--   - Achievements CRUD, Award, Nominate, Revoke (with XP reversal)
--   - Rewards CRUD, Wallets, Atomic Redeem (FOR UPDATE), Actions (Approve/Reject/Deliver/Cancel), Rate
--   - Analytics Summary, Export Queries, Settings, Approvals Queue, Appeals CRUD, Evidence Documents
-- ============================================================================

-- ============================================================================
-- 1. COMPETITIONS STORED PROCEDURES
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_xp_list_competitions(
    p_school_id UUID,
    p_user_id UUID,
    p_recipient_type TEXT DEFAULT 'ALL',
    p_status TEXT DEFAULT 'ALL',
    p_category_code TEXT DEFAULT NULL,
    p_competition_type TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_my_only BOOLEAN DEFAULT FALSE,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20
)
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_rtype TEXT := UPPER(COALESCE(p_recipient_type, 'ALL'));
    v_st TEXT := UPPER(COALESCE(p_status, 'ALL'));
    v_search TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_offset INT := GREATEST(0, (COALESCE(p_page, 1) - 1) * COALESCE(p_page_size, 20));
    v_items JSONB := '[]'::JSONB;
    v_stats JSONB;
    v_total INT := 0;
BEGIN
    SELECT COUNT(*)::INT INTO v_total FROM public.xp_competitions c
    WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND c.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR c.recipient_type_code = v_rtype)
      AND (v_st = 'ALL' OR (v_st = 'ACTIVE' AND c.status IN ('ACTIVE', 'REGISTRATION_OPEN')) OR c.status = v_st)
      AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR c.category_code = UPPER(p_category_code))
      AND (p_competition_type IS NULL OR UPPER(p_competition_type) = 'ALL' OR c.competition_type_code = UPPER(p_competition_type))
      AND (v_search IS NULL OR (c.title ILIKE '%' || v_search || '%' OR c.description ILIKE '%' || v_search || '%'))
      AND (NOT p_my_only OR EXISTS (SELECT 1 FROM public.xp_competition_participants myp WHERE myp.competition_id = c.id AND myp.participant_id = p_user_id AND myp.status <> 'LEFT'));

    SELECT COALESCE(jsonb_agg(row_data ORDER BY is_featured DESC, created_at DESC), '[]'::JSONB) INTO v_items FROM (
        SELECT jsonb_build_object(
            'id', c.id::TEXT, 'school_id', c.school_id::TEXT, 'campus_id', c.campus_id::TEXT,
            'title', c.title, 'description', c.description, 'icon', c.icon,
            'category_code', c.category_code, 'competition_type_code', c.competition_type_code,
            'recipient_type_code', c.recipient_type_code, 'visibility', c.visibility,
            'rules_text', c.rules_text, 'start_at', c.start_at, 'end_at', c.end_at,
            'scoring_config', c.scoring_config, 'max_xp', c.max_xp, 'participation_mode', c.participation_mode,
            'evidence_config', c.evidence_config, 'reward_config', c.reward_config,
            'status', c.status, 'is_featured', c.is_featured, 'created_at', c.created_at,
            'participants_count', (SELECT COUNT(*)::INT FROM public.xp_competition_participants cp WHERE cp.competition_id = c.id AND cp.status <> 'LEFT'),
            'avg_progress', COALESCE((SELECT ROUND(AVG(cp.progress_pct), 0)::INT FROM public.xp_competition_participants cp WHERE cp.competition_id = c.id AND cp.status <> 'LEFT'), 0),
            'is_joined', EXISTS (SELECT 1 FROM public.xp_competition_participants cp2 WHERE cp2.competition_id = c.id AND cp2.participant_id = p_user_id AND cp2.status <> 'LEFT')
        ) AS row_data, c.is_featured, c.created_at
        FROM public.xp_competitions c
        WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
          AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND c.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR c.recipient_type_code = v_rtype)
          AND (v_st = 'ALL' OR (v_st = 'ACTIVE' AND c.status IN ('ACTIVE', 'REGISTRATION_OPEN')) OR c.status = v_st)
          AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR c.category_code = UPPER(p_category_code))
          AND (p_competition_type IS NULL OR UPPER(p_competition_type) = 'ALL' OR c.competition_type_code = UPPER(p_competition_type))
          AND (v_search IS NULL OR (c.title ILIKE '%' || v_search || '%' OR c.description ILIKE '%' || v_search || '%'))
          AND (NOT p_my_only OR EXISTS (SELECT 1 FROM public.xp_competition_participants myp WHERE myp.competition_id = c.id AND myp.participant_id = p_user_id AND myp.status <> 'LEFT'))
        ORDER BY c.is_featured DESC, c.created_at DESC
        LIMIT COALESCE(p_page_size, 20) OFFSET v_offset
    ) sub;

    SELECT jsonb_build_object(
        'active_count', COUNT(*) FILTER (WHERE c.status IN ('ACTIVE', 'REGISTRATION_OPEN'))::INT,
        'upcoming_count', COUNT(*) FILTER (WHERE c.status = 'UPCOMING')::INT,
        'completed_count', COUNT(*) FILTER (WHERE c.status = 'COMPLETED')::INT,
        'draft_count', COUNT(*) FILTER (WHERE c.status = 'DRAFT')::INT,
        'total_xp_pool', COALESCE(SUM(c.max_xp), 0)::BIGINT,
        'total_participants', (SELECT COUNT(*)::INT FROM public.xp_competition_participants cp JOIN public.xp_competitions c2 ON c2.id = cp.competition_id WHERE c2.school_id = p_school_id AND c2.deleted_at IS NULL AND cp.status <> 'LEFT')
    ) INTO v_stats
    FROM public.xp_competitions c WHERE c.school_id = p_school_id AND c.deleted_at IS NULL
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND c.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR c.recipient_type_code = v_rtype);

    RETURN jsonb_build_object('items', v_items, 'stats', v_stats, 'total_records', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_upsert_competition(
    p_school_id UUID, p_user_id UUID, p_id UUID DEFAULT NULL, p_payload JSONB DEFAULT '{}'::JSONB
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_row RECORD;
BEGIN
    IF p_id IS NOT NULL THEN
        UPDATE public.xp_competitions SET
            title = COALESCE(NULLIF(p_payload ->> 'title', ''), title),
            description = COALESCE(p_payload ->> 'description', description),
            icon = COALESCE(NULLIF(p_payload ->> 'icon', ''), icon),
            category_code = COALESCE(NULLIF(p_payload ->> 'category_code', ''), category_code),
            competition_type_code = COALESCE(NULLIF(p_payload ->> 'competition_type_code', ''), competition_type_code),
            recipient_type_code = COALESCE(NULLIF(p_payload ->> 'recipient_type_code', ''), recipient_type_code),
            visibility = COALESCE(NULLIF(p_payload ->> 'visibility', ''), visibility),
            rules_text = COALESCE(p_payload ->> 'rules_text', rules_text),
            audience_config = COALESCE(p_payload -> 'audience_config', audience_config),
            scoring_config = COALESCE(p_payload -> 'scoring_config', scoring_config),
            max_xp = COALESCE((p_payload ->> 'max_xp')::INT, max_xp),
            participation_mode = COALESCE(NULLIF(p_payload ->> 'participation_mode', ''), participation_mode),
            evidence_config = COALESCE(p_payload -> 'evidence_config', evidence_config),
            reward_config = COALESCE(p_payload -> 'reward_config', reward_config),
            is_featured = COALESCE((p_payload ->> 'is_featured')::BOOLEAN, is_featured),
            start_at = COALESCE(NULLIF(p_payload ->> 'start_at', '')::TIMESTAMPTZ, start_at),
            end_at = COALESCE(NULLIF(p_payload ->> 'end_at', '')::TIMESTAMPTZ, end_at),
            updated_by = p_user_id, updated_at = NOW()
        WHERE id = p_id AND school_id = p_school_id AND deleted_at IS NULL RETURNING * INTO v_row;
        IF v_row.id IS NULL THEN RETURN NULL; END IF;
        RETURN to_jsonb(v_row);
    END IF;

    INSERT INTO public.xp_competitions (
        school_id, campus_id, title, description, image_url, icon,
        category_code, competition_type_code, recipient_type_code, visibility,
        rules_text, eligibility_json, audience_config, start_at, end_at,
        scoring_config, max_xp, participation_mode, evidence_config, reward_config,
        status, is_featured, created_by
    ) VALUES (
        p_school_id, NULLIF(p_payload ->> 'campus_id', '')::UUID, p_payload ->> 'title',
        COALESCE(p_payload ->> 'description', ''), NULLIF(p_payload ->> 'image_url', ''),
        COALESCE(NULLIF(p_payload ->> 'icon', ''), '🚀'),
        COALESCE(NULLIF(p_payload ->> 'category_code', ''), 'ACADEMIC'),
        COALESCE(NULLIF(p_payload ->> 'competition_type_code', ''), 'INDIVIDUAL'),
        COALESCE(NULLIF(p_payload ->> 'recipient_type_code', ''), 'STUDENT'),
        COALESCE(NULLIF(p_payload ->> 'visibility', ''), 'PUBLIC'),
        COALESCE(p_payload ->> 'rules_text', ''), COALESCE(p_payload -> 'eligibility_json', '{}'::JSONB),
        COALESCE(p_payload -> 'audience_config', '{}'::JSONB),
        COALESCE(NULLIF(p_payload ->> 'start_at', '')::TIMESTAMPTZ, NOW()),
        COALESCE(NULLIF(p_payload ->> 'end_at', '')::TIMESTAMPTZ, NOW() + INTERVAL '30 days'),
        COALESCE(p_payload -> 'scoring_config', jsonb_build_object('participation_xp', 50, 'completion_xp', 200, 'first_place_xp', COALESCE((p_payload ->> 'max_xp')::INT, 1000))),
        COALESCE((p_payload ->> 'max_xp')::INT, 1000),
        COALESCE(NULLIF(p_payload ->> 'participation_mode', ''), 'INDIVIDUAL'),
        COALESCE(p_payload -> 'evidence_config', '{"type":"NONE"}'::JSONB),
        COALESCE(p_payload -> 'reward_config', '{"xp":true}'::JSONB),
        UPPER(COALESCE(NULLIF(p_payload ->> 'status', ''), 'DRAFT')),
        COALESCE((p_payload ->> 'is_featured')::BOOLEAN, FALSE), p_user_id
    ) RETURNING * INTO v_row;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_delete_competition(p_school_id UUID, p_user_id UUID, p_id UUID)
RETURNS BOOLEAN LANGUAGE plpgsql AS $$
DECLARE v_cnt INT;
BEGIN
    UPDATE public.xp_competitions SET deleted_at = NOW(), updated_by = p_user_id WHERE id = p_id AND school_id = p_school_id AND deleted_at IS NULL;
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    RETURN v_cnt > 0;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_get_competition_detail(p_school_id UUID, p_comp_id UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_comp JSONB;
    v_parts JSONB;
    v_subs JSONB;
    v_appr JSONB;
BEGIN
    SELECT to_jsonb(c.*) INTO v_comp FROM public.xp_competitions c WHERE c.id = p_comp_id AND c.school_id = p_school_id AND c.deleted_at IS NULL;
    IF v_comp IS NULL THEN RETURN NULL; END IF;

    SELECT COALESCE(jsonb_agg(row_data ORDER BY score DESC, progress_pct DESC, joined_at ASC), '[]'::JSONB) INTO v_parts FROM (
        SELECT jsonb_build_object(
            'id', cp.id::TEXT, 'participant_id', cp.participant_id::TEXT, 'institution_id', cp.institution_id::TEXT,
            'status', cp.status, 'progress_pct', cp.progress_pct, 'score', cp.score, 'baseline_score', cp.baseline_score,
            'rank', cp.rank, 'xp_awarded', cp.xp_awarded, 'results_finalized', cp.results_finalized, 'joined_at', cp.joined_at,
            'participant_name', COALESCE(p.full_name, s.name, 'Participant'), 'role', p.role, 'class', p.class, 'department', p.department, 'team_name', t.name
        ) AS row_data, cp.score, cp.progress_pct, cp.joined_at
        FROM public.xp_competition_participants cp
        LEFT JOIN public.profiles p ON p.id = cp.participant_id LEFT JOIN public.schools s ON s.id = cp.institution_id LEFT JOIN public.xp_competition_teams t ON t.id = cp.team_id
        WHERE cp.competition_id = p_comp_id AND cp.status <> 'LEFT'
    ) p_q;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', sb.id::TEXT, 'title', sb.title, 'notes', sb.notes, 'status', sb.status, 'score_awarded', sb.score_awarded,
        'evidence_url', sb.evidence_url, 'submitter_name', p.full_name, 'created_at', sb.created_at
    ) ORDER BY sb.created_at DESC), '[]'::JSONB) INTO v_subs
    FROM public.xp_competition_submissions sb LEFT JOIN public.profiles p ON p.id = sb.submitted_by WHERE sb.competition_id = p_comp_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', ar.id::TEXT, 'decision', ar.decision, 'comments', ar.comments, 'reviewer_name', p.full_name, 'created_at', ar.created_at
    ) ORDER BY ar.created_at DESC), '[]'::JSONB) INTO v_appr
    FROM public.xp_approval_records ar LEFT JOIN public.profiles p ON p.id = ar.reviewer_id
    WHERE ar.school_id = p_school_id AND (ar.entity_id = p_comp_id OR ar.entity_type = 'COMPETITION_SUBMISSION');

    RETURN jsonb_build_object('competition', v_comp, 'participants', v_parts, 'submissions', v_subs, 'approvals', v_appr);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_transition_competition(p_school_id UUID, p_user_id UUID, p_comp_id UUID, p_target_status TEXT)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_curr TEXT;
    v_target TEXT := UPPER(TRIM(COALESCE(p_target_status, '')));
    v_allowed TEXT[];
    v_row RECORD;
BEGIN
    SELECT status INTO v_curr FROM public.xp_competitions WHERE id = p_comp_id AND school_id = p_school_id AND deleted_at IS NULL;
    IF v_curr IS NULL THEN RETURN jsonb_build_object('error', 'Competition not found', 'code', 404); END IF;
    v_curr := UPPER(v_curr);
    IF v_curr = v_target THEN RETURN jsonb_build_object('success', TRUE, 'status', v_target); END IF;

    v_allowed := CASE v_curr
        WHEN 'DRAFT' THEN ARRAY['UPCOMING', 'REGISTRATION_OPEN', 'ACTIVE', 'CANCELLED']
        WHEN 'UPCOMING' THEN ARRAY['REGISTRATION_OPEN', 'ACTIVE', 'CANCELLED']
        WHEN 'REGISTRATION_OPEN' THEN ARRAY['ACTIVE', 'CANCELLED', 'UNDER_REVIEW']
        WHEN 'ACTIVE' THEN ARRAY['UNDER_REVIEW', 'COMPLETED', 'ARCHIVED', 'CANCELLED']
        WHEN 'UNDER_REVIEW' THEN ARRAY['COMPLETED', 'ARCHIVED']
        WHEN 'COMPLETED' THEN ARRAY['ARCHIVED']
        ELSE ARRAY[]::TEXT[]
    END;
    IF NOT (v_target = ANY(v_allowed)) THEN
        RETURN jsonb_build_object('error', 'Invalid transition: ' || v_curr || ' -> ' || v_target, 'code', 400);
    END IF;
    UPDATE public.xp_competitions SET status = v_target, updated_by = p_user_id, updated_at = NOW() WHERE id = p_comp_id RETURNING * INTO v_row;
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_join_competition(
    p_school_id UUID, p_user_id UUID, p_comp_id UUID, p_team_name TEXT DEFAULT NULL, p_team_id UUID DEFAULT NULL, p_institution_id UUID DEFAULT NULL
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_comp RECORD;
    v_team_id UUID := p_team_id;
    v_part_id UUID;
    v_inst_id UUID;
    v_part RECORD;
    v_join_xp INT;
BEGIN
    SELECT * INTO v_comp FROM public.xp_competitions WHERE id = p_comp_id AND school_id = p_school_id AND deleted_at IS NULL;
    IF v_comp.id IS NULL THEN RETURN jsonb_build_object('error', 'Competition not found', 'code', 404); END IF;
    IF v_comp.status NOT IN ('ACTIVE', 'REGISTRATION_OPEN') THEN
        RETURN jsonb_build_object('error', 'Cannot join competition in status ' || v_comp.status, 'code', 400);
    END IF;
    IF p_team_name IS NOT NULL AND TRIM(p_team_name) <> '' AND v_team_id IS NULL THEN
        INSERT INTO public.xp_competition_teams (competition_id, school_id, name, owner_id) VALUES (p_comp_id, p_school_id, TRIM(p_team_name), p_user_id) RETURNING id INTO v_team_id;
    END IF;
    IF v_team_id IS NOT NULL THEN
        INSERT INTO public.xp_competition_team_members (team_id, participant_id, role_in_team) VALUES (v_team_id, p_user_id, 'MEMBER') ON CONFLICT DO NOTHING;
    END IF;
    v_inst_id := CASE WHEN v_comp.recipient_type_code = 'INSTITUTION' THEN p_institution_id ELSE NULL END;
    v_part_id := CASE WHEN v_inst_id IS NULL THEN p_user_id ELSE NULL END;

    INSERT INTO public.xp_competition_participants (competition_id, school_id, participant_id, institution_id, participant_type_code, team_id, status)
    VALUES (p_comp_id, p_school_id, v_part_id, v_inst_id, v_comp.recipient_type_code, v_team_id, 'JOINED')
    ON CONFLICT (competition_id, participant_id) WHERE participant_id IS NOT NULL DO UPDATE SET status = 'JOINED', team_id = COALESCE(EXCLUDED.team_id, xp_competition_participants.team_id)
    RETURNING * INTO v_part;

    v_join_xp := COALESCE((v_comp.scoring_config ->> 'participation_xp')::INT, 0);
    IF v_part_id IS NOT NULL AND v_join_xp > 0 THEN
        PERFORM public.fn_xp_award_event(p_school_id, v_part_id, v_join_xp, 'competition_join', p_comp_id, 'Joined competition: ' || v_comp.title, NULL, 'COMPETITIONS', p_user_id, 'comp_join:' || p_comp_id::TEXT || ':' || v_part_id::TEXT);
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_part));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_leave_competition(p_school_id UUID, p_user_id UUID, p_comp_id UUID)
RETURNS BOOLEAN LANGUAGE plpgsql AS $$
DECLARE v_cnt INT;
BEGIN
    UPDATE public.xp_competition_participants SET status = 'LEFT' WHERE competition_id = p_comp_id AND participant_id = p_user_id AND school_id = p_school_id;
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    RETURN v_cnt > 0;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_submit_competition(
    p_school_id UUID, p_user_id UUID, p_comp_id UUID, p_payload JSONB
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_part_id UUID;
    v_row RECORD;
BEGIN
    SELECT id INTO v_part_id FROM public.xp_competition_participants WHERE competition_id = p_comp_id AND participant_id = p_user_id AND status <> 'LEFT' LIMIT 1;
    IF v_part_id IS NULL THEN
        INSERT INTO public.xp_competition_participants (competition_id, school_id, participant_id, status)
        VALUES (p_comp_id, p_school_id, p_user_id, 'SUBMITTED') RETURNING id INTO v_part_id;
    ELSE
        UPDATE public.xp_competition_participants SET status = 'SUBMITTED', progress_pct = GREATEST(progress_pct, 80.0) WHERE id = v_part_id;
    END IF;

    INSERT INTO public.xp_competition_submissions (competition_id, participant_record_id, school_id, submitted_by, title, notes, evidence_url, evidence_document_id, status)
    VALUES (p_comp_id, v_part_id, p_school_id, p_user_id, p_payload ->> 'title', COALESCE(p_payload ->> 'notes', ''), NULLIF(p_payload ->> 'evidence_url', ''), NULLIF(p_payload ->> 'evidence_document_id', '')::UUID, 'SUBMITTED')
    RETURNING * INTO v_row;
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_review_submission(
    p_school_id UUID, p_reviewer_id UUID, p_comp_id UUID, p_sub_id UUID, p_decision TEXT, p_score_awarded NUMERIC DEFAULT NULL, p_comments TEXT DEFAULT ''
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_sub RECORD;
    v_dec TEXT := UPPER(TRIM(COALESCE(p_decision, 'APPROVED')));
BEGIN
    IF v_dec NOT IN ('APPROVED', 'REJECTED') THEN RETURN jsonb_build_object('error', 'Decision must be APPROVED or REJECTED', 'code', 400); END IF;
    UPDATE public.xp_competition_submissions SET status = v_dec, reviewer_id = p_reviewer_id, reviewer_comments = p_comments, score_awarded = p_score_awarded, reviewed_at = NOW()
    WHERE id = p_sub_id AND competition_id = p_comp_id AND school_id = p_school_id RETURNING * INTO v_sub;
    IF v_sub.id IS NULL THEN RETURN jsonb_build_object('error', 'Submission not found', 'code', 404); END IF;

    INSERT INTO public.xp_approval_records (school_id, entity_type, entity_id, reviewer_id, decision, comments, previous_status, new_status)
    VALUES (p_school_id, 'COMPETITION_SUBMISSION', p_sub_id, p_reviewer_id, v_dec, p_comments, 'SUBMITTED', v_dec);

    IF v_dec = 'APPROVED' THEN
        UPDATE public.xp_competition_participants SET status = 'APPROVED', progress_pct = 100.0, score = COALESCE(p_score_awarded, score + 100) WHERE id = v_sub.participant_record_id;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'status', v_dec);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_finalize_competition(p_school_id UUID, p_user_id UUID, p_comp_id UUID)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_comp RECORD;
    v_part RECORD;
    v_rank INT := 0;
    v_p1 INT; v_p2 INT; v_p3 INT; v_comp_xp INT; v_prize INT;
    v_res JSONB := '[]'::JSONB;
    v_cnt INT := 0;
BEGIN
    SELECT * INTO v_comp FROM public.xp_competitions WHERE id = p_comp_id AND school_id = p_school_id AND deleted_at IS NULL FOR UPDATE;
    IF v_comp.id IS NULL THEN RETURN jsonb_build_object('error', 'Competition not found', 'code', 404); END IF;
    v_comp_xp := COALESCE((v_comp.scoring_config ->> 'completion_xp')::INT, 100);
    v_p1 := COALESCE((v_comp.scoring_config ->> 'first_place_xp')::INT, v_comp.max_xp, 500);
    v_p2 := COALESCE((v_comp.scoring_config ->> 'second_place_xp')::INT, ROUND(v_p1 * 0.6)::INT);
    v_p3 := COALESCE((v_comp.scoring_config ->> 'third_place_xp')::INT, ROUND(v_p1 * 0.3)::INT);

    FOR v_part IN SELECT * FROM public.xp_competition_participants WHERE competition_id = p_comp_id AND status NOT IN ('LEFT', 'REJECTED') ORDER BY (score - baseline_score) DESC, progress_pct DESC, joined_at ASC LOOP
        v_rank := v_rank + 1;
        IF COALESCE(v_part.results_finalized, FALSE) THEN CONTINUE; END IF;
        v_prize := LEAST(COALESCE(v_comp.max_xp, 100000), CASE WHEN v_rank = 1 THEN v_p1 WHEN v_rank = 2 THEN v_p2 WHEN v_rank = 3 THEN v_p3 ELSE v_comp_xp END);
        IF v_part.participant_id IS NOT NULL AND v_prize > 0 THEN
            PERFORM public.fn_xp_award_event(p_school_id, v_part.participant_id, v_prize, 'competition_result', p_comp_id, 'Rank #' || v_rank || ' in ' || v_comp.title, NULL, 'COMPETITIONS', p_user_id, 'comp_finalize:' || p_comp_id::TEXT || ':' || v_part.id::TEXT);
        END IF;
        UPDATE public.xp_competition_participants SET rank = v_rank, xp_awarded = xp_awarded + v_prize, status = 'COMPLETED', results_finalized = TRUE, completed_at = NOW() WHERE id = v_part.id;
        v_cnt := v_cnt + 1;
        v_res := v_res || jsonb_build_object('participant_record_id', v_part.id::TEXT, 'rank', v_rank, 'xp_awarded', v_prize);
    END LOOP;

    UPDATE public.xp_competitions SET status = 'COMPLETED', updated_by = p_user_id, updated_at = NOW() WHERE id = p_comp_id;
    RETURN jsonb_build_object('finalized_count', v_cnt, 'results', v_res);
END;
$$;

-- ============================================================================
-- 2. GOALS & OKRs STORED PROCEDURES (FULL CRUD + KRs + MILESTONES + ERP SYNC)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_xp_list_goals(
    p_school_id UUID, p_recipient_type TEXT DEFAULT 'ALL', p_status_code TEXT DEFAULT 'ALL',
    p_category_code TEXT DEFAULT NULL, p_search TEXT DEFAULT NULL, p_page INT DEFAULT 1, p_page_size INT DEFAULT 20
)
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_rtype TEXT := UPPER(COALESCE(p_recipient_type, 'ALL'));
    v_st TEXT := UPPER(COALESCE(p_status_code, 'ALL'));
    v_search TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_offset INT := GREATEST(0, (COALESCE(p_page, 1) - 1) * COALESCE(p_page_size, 20));
    v_items JSONB := '[]'::JSONB;
    v_stats JSONB;
    v_total INT := 0;
BEGIN
    SELECT COUNT(*)::INT INTO v_total FROM public.xp_goals g WHERE g.school_id = p_school_id AND g.deleted_at IS NULL
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND g.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR g.recipient_type_code = v_rtype)
      AND (v_st = 'ALL' OR g.status_code = v_st)
      AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR g.category_code = UPPER(p_category_code))
      AND (v_search IS NULL OR (g.title ILIKE '%' || v_search || '%' OR g.description ILIKE '%' || v_search || '%'));

    SELECT COALESCE(jsonb_agg(row_data ORDER BY is_featured DESC, created_at DESC), '[]'::JSONB) INTO v_items FROM (
        SELECT jsonb_build_object(
            'id', g.id::TEXT, 'title', g.title, 'description', g.description, 'icon', g.icon,
            'category_code', g.category_code, 'recipient_type_code', g.recipient_type_code, 'term_code', g.term_code,
            'start_date', g.start_date, 'end_date', g.end_date, 'baseline_value', g.baseline_value, 'target_value', g.target_value,
            'current_value', g.current_value, 'measurement_unit', g.measurement_unit, 'progress_pct', g.progress_pct,
            'xp_reward', g.xp_reward, 'evidence_required', g.evidence_required, 'approval_required', g.approval_required,
            'status_code', g.status_code, 'is_featured', g.is_featured, 'owner_id', g.owner_id::TEXT,
            'owner_name', COALESCE(ow.full_name, 'Admin'), 'reviewer_name', COALESCE(rv.full_name, 'Reviewer'),
            'assignees_count', (SELECT COUNT(*)::INT FROM public.xp_goal_assignments ga WHERE ga.goal_id = g.id),
            'key_results', COALESCE((SELECT jsonb_agg(to_jsonb(kr.*) ORDER BY kr.sort_order ASC) FROM public.xp_goal_key_results kr WHERE kr.goal_id = g.id), '[]'::JSONB)
        ) AS row_data, g.is_featured, g.created_at
        FROM public.xp_goals g LEFT JOIN public.profiles ow ON ow.id = g.owner_id LEFT JOIN public.profiles rv ON rv.id = g.reviewer_id
        WHERE g.school_id = p_school_id AND g.deleted_at IS NULL
          AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND g.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR g.recipient_type_code = v_rtype)
          AND (v_st = 'ALL' OR g.status_code = v_st)
          AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR g.category_code = UPPER(p_category_code))
          AND (v_search IS NULL OR (g.title ILIKE '%' || v_search || '%' OR g.description ILIKE '%' || v_search || '%'))
        ORDER BY g.is_featured DESC, g.created_at DESC LIMIT COALESCE(p_page_size, 20) OFFSET v_offset
    ) sub;

    SELECT jsonb_build_object(
        'total_goals', COUNT(*)::INT,
        'active_okrs', COUNT(*) FILTER (WHERE status_code NOT IN ('COMPLETED', 'CANCELLED'))::INT,
        'achieved_goals', COUNT(*) FILTER (WHERE status_code = 'COMPLETED')::INT,
        'at_risk_goals', COUNT(*) FILTER (WHERE status_code = 'AT_RISK')::INT,
        'overdue_goals', COUNT(*) FILTER (WHERE status_code = 'OVERDUE' OR (end_date < CURRENT_DATE AND status_code NOT IN ('COMPLETED', 'CANCELLED')))::INT,
        'avg_progress', COALESCE(ROUND(AVG(progress_pct), 0), 0)::INT,
        'total_xp_pool', COALESCE(SUM(xp_reward), 0)::BIGINT
    ) INTO v_stats FROM public.xp_goals WHERE school_id = p_school_id AND deleted_at IS NULL
      AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR recipient_type_code = v_rtype);

    RETURN jsonb_build_object('items', v_items, 'stats', v_stats, 'total_records', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_upsert_goal(
    p_school_id UUID, p_user_id UUID, p_id UUID DEFAULT NULL, p_payload JSONB DEFAULT '{}'::JSONB
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_goal RECORD;
    v_kr JSONB;
    v_idx INT := 0;
    v_aid TEXT;
    v_base NUMERIC; v_tgt NUMERIC; v_curr NUMERIC; v_pct NUMERIC;
BEGIN
    IF p_id IS NOT NULL THEN
        UPDATE public.xp_goals SET
            title = COALESCE(NULLIF(p_payload ->> 'title', ''), title),
            description = COALESCE(p_payload ->> 'description', description),
            icon = COALESCE(NULLIF(p_payload ->> 'icon', ''), icon),
            category_code = COALESCE(NULLIF(p_payload ->> 'category_code', ''), category_code),
            recipient_type_code = COALESCE(NULLIF(p_payload ->> 'recipient_type_code', ''), recipient_type_code),
            term_code = COALESCE(NULLIF(p_payload ->> 'term_code', ''), term_code),
            start_date = COALESCE(NULLIF(p_payload ->> 'start_date', '')::DATE, start_date),
            end_date = COALESCE(NULLIF(p_payload ->> 'end_date', '')::DATE, end_date),
            target_value = COALESCE((p_payload ->> 'target_value')::NUMERIC, target_value),
            measurement_unit = COALESCE(NULLIF(p_payload ->> 'measurement_unit', ''), measurement_unit),
            xp_reward = COALESCE((p_payload ->> 'xp_reward')::INT, xp_reward),
            evidence_required = COALESCE((p_payload ->> 'evidence_required')::BOOLEAN, evidence_required),
            approval_required = COALESCE((p_payload ->> 'approval_required')::BOOLEAN, approval_required),
            status_code = COALESCE(NULLIF(p_payload ->> 'status_code', ''), status_code),
            is_featured = COALESCE((p_payload ->> 'is_featured')::BOOLEAN, is_featured),
            updated_by = p_user_id, updated_at = NOW()
        WHERE id = p_id AND school_id = p_school_id AND deleted_at IS NULL RETURNING * INTO v_goal;
        IF v_goal.id IS NULL THEN RETURN NULL; END IF;
        RETURN to_jsonb(v_goal);
    END IF;

    INSERT INTO public.xp_goals (
        school_id, campus_id, title, description, icon, category_code, recipient_type_code,
        academic_year, term_code, owner_id, reviewer_id, start_date, end_date, priority_code,
        baseline_value, target_value, measurement_unit, update_frequency, xp_reward,
        bonus_conditions, evidence_required, approval_required, visibility, status_code, is_featured, target_scope_config, created_by
    ) VALUES (
        p_school_id, NULLIF(p_payload ->> 'campus_id', '')::UUID, p_payload ->> 'title', COALESCE(p_payload ->> 'description', ''),
        COALESCE(NULLIF(p_payload ->> 'icon', ''), '🎯'), COALESCE(NULLIF(p_payload ->> 'category_code', ''), 'ACADEMIC_EXCELLENCE'),
        COALESCE(NULLIF(p_payload ->> 'recipient_type_code', ''), 'STUDENT'), COALESCE(NULLIF(p_payload ->> 'academic_year', ''), '2026-27'),
        COALESCE(NULLIF(p_payload ->> 'term_code', ''), 'CURRENT_TERM'), NULLIF(p_payload ->> 'owner_id', '')::UUID, NULLIF(p_payload ->> 'reviewer_id', '')::UUID,
        COALESCE(NULLIF(p_payload ->> 'start_date', '')::DATE, CURRENT_DATE), COALESCE(NULLIF(p_payload ->> 'end_date', '')::DATE, CURRENT_DATE + INTERVAL '90 days'),
        COALESCE(NULLIF(p_payload ->> 'priority_code', ''), 'MEDIUM'),
        COALESCE((p_payload ->> 'baseline_value')::NUMERIC, 0), COALESCE((p_payload ->> 'target_value')::NUMERIC, 100),
        COALESCE(NULLIF(p_payload ->> 'measurement_unit', ''), '%'), COALESCE(NULLIF(p_payload ->> 'update_frequency', ''), 'WEEKLY'),
        COALESCE((p_payload ->> 'xp_reward')::INT, 300), COALESCE(p_payload -> 'bonus_conditions', '{}'::JSONB),
        COALESCE((p_payload ->> 'evidence_required')::BOOLEAN, FALSE), COALESCE((p_payload ->> 'approval_required')::BOOLEAN, FALSE),
        COALESCE(NULLIF(p_payload ->> 'visibility', ''), 'PUBLIC'), COALESCE(NULLIF(p_payload ->> 'status_code', ''), 'ON_TRACK'),
        COALESCE((p_payload ->> 'is_featured')::BOOLEAN, FALSE), COALESCE(p_payload -> 'target_scope_config', '{}'::JSONB), p_user_id
    ) RETURNING * INTO v_goal;

    IF p_payload ? 'key_results' AND jsonb_typeof(p_payload -> 'key_results') = 'array' THEN
        FOR v_kr IN SELECT * FROM jsonb_array_elements(p_payload -> 'key_results') LOOP
            v_idx := v_idx + 1;
            v_base := COALESCE((v_kr ->> 'baseline_value')::NUMERIC, 0);
            v_tgt := COALESCE((v_kr ->> 'target_value')::NUMERIC, 100);
            v_curr := COALESCE((v_kr ->> 'current_value')::NUMERIC, 0);
            v_pct := GREATEST(0, LEAST(100, ROUND(((v_curr - v_base) / NULLIF(v_tgt - v_base, 0)) * 100.0, 1)));
            INSERT INTO public.xp_goal_key_results (goal_id, school_id, title, metric_source, erp_filter, baseline_value, target_value, current_value, unit, weight, progress_pct, sort_order)
            VALUES (v_goal.id, p_school_id, v_kr ->> 'title', COALESCE(NULLIF(v_kr ->> 'metric_source', ''), 'MANUAL'), COALESCE(v_kr -> 'erp_filter', '{}'::JSONB), v_base, v_tgt, v_curr, COALESCE(NULLIF(v_kr ->> 'unit', ''), NULLIF(v_kr ->> 'measurement_unit', ''), '%'), COALESCE((v_kr ->> 'weight')::NUMERIC, 1), COALESCE(v_pct, 0), v_idx);
        END LOOP;
    END IF;

    IF p_payload ? 'assignee_ids' AND jsonb_typeof(p_payload -> 'assignee_ids') = 'array' THEN
        FOR v_aid IN SELECT jsonb_array_elements_text(p_payload -> 'assignee_ids') LOOP
            INSERT INTO public.xp_goal_assignments (goal_id, school_id, assignee_id, assignee_type_code) VALUES (v_goal.id, p_school_id, v_aid::UUID, v_goal.recipient_type_code) ON CONFLICT DO NOTHING;
        END LOOP;
    END IF;
    RETURN to_jsonb(v_goal);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_delete_goal(p_school_id UUID, p_user_id UUID, p_id UUID)
RETURNS BOOLEAN LANGUAGE plpgsql AS $$
DECLARE v_cnt INT;
BEGIN
    UPDATE public.xp_goals SET deleted_at = NOW(), updated_by = p_user_id WHERE id = p_id AND school_id = p_school_id AND deleted_at IS NULL;
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    RETURN v_cnt > 0;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_get_goal_detail(p_school_id UUID, p_goal_id UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_goal JSONB; v_krs JSONB; v_milestones JSONB; v_assignees JSONB; v_updates JSONB; v_comments JSONB;
BEGIN
    SELECT to_jsonb(g.*) || jsonb_build_object('owner_name', ow.full_name, 'reviewer_name', rv.full_name) INTO v_goal
    FROM public.xp_goals g LEFT JOIN public.profiles ow ON ow.id = g.owner_id LEFT JOIN public.profiles rv ON rv.id = g.reviewer_id
    WHERE g.id = p_goal_id AND g.school_id = p_school_id AND g.deleted_at IS NULL;
    IF v_goal IS NULL THEN RETURN NULL; END IF;

    SELECT COALESCE(jsonb_agg(to_jsonb(kr.*) ORDER BY kr.sort_order ASC), '[]'::JSONB) INTO v_krs FROM public.xp_goal_key_results kr WHERE kr.goal_id = p_goal_id;
    SELECT COALESCE(jsonb_agg(to_jsonb(ms.*) ORDER BY ms.target_pct ASC), '[]'::JSONB) INTO v_milestones FROM public.xp_goal_milestones ms WHERE ms.goal_id = p_goal_id;
    SELECT COALESCE(jsonb_agg(to_jsonb(ga.*) || jsonb_build_object('assignee_name', COALESCE(p.full_name, s.name), 'class', p.class, 'department', p.department)), '[]'::JSONB) INTO v_assignees
    FROM public.xp_goal_assignments ga LEFT JOIN public.profiles p ON p.id = ga.assignee_id LEFT JOIN public.schools s ON s.id = ga.institution_id WHERE ga.goal_id = p_goal_id;
    SELECT COALESCE(jsonb_agg(to_jsonb(pu.*) || jsonb_build_object('updated_by_name', p.full_name, 'reviewer_name', rv.full_name) ORDER BY pu.created_at DESC), '[]'::JSONB) INTO v_updates
    FROM public.xp_goal_progress_updates pu LEFT JOIN public.profiles p ON p.id = pu.updated_by LEFT JOIN public.profiles rv ON rv.id = pu.reviewed_by WHERE pu.goal_id = p_goal_id;
    SELECT COALESCE(jsonb_agg(to_jsonb(gc.*) || jsonb_build_object('author_name', p.full_name, 'author_role', p.role) ORDER BY gc.created_at ASC), '[]'::JSONB) INTO v_comments
    FROM public.xp_goal_comments gc LEFT JOIN public.profiles p ON p.id = gc.author_id WHERE gc.goal_id = p_goal_id;

    RETURN jsonb_build_object('goal', v_goal, 'key_results', v_krs, 'milestones', v_milestones, 'assignees', v_assignees, 'progress_updates', v_updates, 'comments', v_comments);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_upsert_key_result(p_school_id UUID, p_goal_id UUID, p_kr_id UUID DEFAULT NULL, p_payload JSONB DEFAULT '{}'::JSONB)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_row RECORD; v_base NUMERIC; v_tgt NUMERIC; v_curr NUMERIC; v_pct NUMERIC; v_avg NUMERIC;
BEGIN
    v_base := COALESCE((p_payload ->> 'baseline_value')::NUMERIC, 0);
    v_tgt := COALESCE((p_payload ->> 'target_value')::NUMERIC, 100);
    v_curr := COALESCE((p_payload ->> 'current_value')::NUMERIC, 0);
    v_pct := COALESCE(GREATEST(0, LEAST(100, ROUND(((v_curr - v_base) / NULLIF(v_tgt - v_base, 0)) * 100.0, 1))), 0);

    IF p_kr_id IS NOT NULL THEN
        UPDATE public.xp_goal_key_results SET
            title = COALESCE(NULLIF(p_payload ->> 'title', ''), title),
            metric_source = COALESCE(NULLIF(p_payload ->> 'metric_source', ''), metric_source),
            target_value = COALESCE((p_payload ->> 'target_value')::NUMERIC, target_value),
            current_value = COALESCE((p_payload ->> 'current_value')::NUMERIC, current_value),
            unit = COALESCE(NULLIF(p_payload ->> 'unit', ''), unit),
            weight = COALESCE((p_payload ->> 'weight')::NUMERIC, weight),
            progress_pct = v_pct, updated_at = NOW()
        WHERE id = p_kr_id AND goal_id = p_goal_id AND school_id = p_school_id RETURNING * INTO v_row;
    ELSE
        INSERT INTO public.xp_goal_key_results (goal_id, school_id, title, metric_source, baseline_value, target_value, current_value, unit, weight, progress_pct)
        VALUES (p_goal_id, p_school_id, p_payload ->> 'title', COALESCE(NULLIF(p_payload ->> 'metric_source', ''), 'MANUAL'), v_base, v_tgt, v_curr, COALESCE(NULLIF(p_payload ->> 'unit', ''), '%'), COALESCE((p_payload ->> 'weight')::NUMERIC, 1), v_pct)
        RETURNING * INTO v_row;
    END IF;

    SELECT COALESCE(SUM(progress_pct * weight) / NULLIF(SUM(weight), 0), 0) INTO v_avg FROM public.xp_goal_key_results WHERE goal_id = p_goal_id;
    UPDATE public.xp_goals SET progress_pct = ROUND(v_avg, 1), updated_at = NOW() WHERE id = p_goal_id;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_delete_key_result(p_school_id UUID, p_goal_id UUID, p_kr_id UUID)
RETURNS BOOLEAN LANGUAGE plpgsql AS $$
DECLARE v_cnt INT; v_avg NUMERIC;
BEGIN
    DELETE FROM public.xp_goal_key_results WHERE id = p_kr_id AND goal_id = p_goal_id AND school_id = p_school_id;
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    SELECT COALESCE(SUM(progress_pct * weight) / NULLIF(SUM(weight), 0), 0) INTO v_avg FROM public.xp_goal_key_results WHERE goal_id = p_goal_id;
    UPDATE public.xp_goals SET progress_pct = ROUND(v_avg, 1), updated_at = NOW() WHERE id = p_goal_id;
    RETURN v_cnt > 0;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_record_goal_progress(
    p_school_id UUID, p_user_id UUID, p_goal_id UUID, p_is_approver BOOLEAN, p_payload JSONB
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_goal RECORD; v_kr RECORD; v_upd RECORD;
    v_kr_id UUID := NULLIF(p_payload ->> 'key_result_id', '')::UUID;
    v_new_val NUMERIC := (p_payload ->> 'new_value')::NUMERIC;
    v_ev_url TEXT := NULLIF(p_payload ->> 'evidence_url', '');
    v_ev_doc UUID := NULLIF(p_payload ->> 'evidence_document_id', '')::UUID;
    v_app_st TEXT; v_new_pct NUMERIC; v_kr_pct NUMERIC; v_new_st TEXT;
BEGIN
    SELECT * INTO v_goal FROM public.xp_goals WHERE id = p_goal_id AND school_id = p_school_id AND deleted_at IS NULL;
    IF v_goal.id IS NULL THEN RETURN jsonb_build_object('error', 'Goal not found', 'code', 404); END IF;
    IF v_goal.evidence_required AND v_ev_url IS NULL AND v_ev_doc IS NULL THEN
        RETURN jsonb_build_object('error', 'Evidence upload is required for this goal.', 'code', 400);
    END IF;
    v_app_st := CASE WHEN v_goal.approval_required AND NOT p_is_approver THEN 'PENDING' ELSE 'APPROVED' END;

    INSERT INTO public.xp_goal_progress_updates (goal_id, key_result_id, school_id, updated_by, previous_value, new_value, notes, evidence_url, evidence_document_id, approval_status)
    VALUES (p_goal_id, v_kr_id, p_school_id, p_user_id, COALESCE(v_goal.current_value, 0), v_new_val, COALESCE(p_payload ->> 'notes', ''), v_ev_url, v_ev_doc, v_app_st)
    RETURNING * INTO v_upd;

    IF v_app_st = 'APPROVED' THEN
        IF v_kr_id IS NOT NULL THEN
            SELECT * INTO v_kr FROM public.xp_goal_key_results WHERE id = v_kr_id AND goal_id = p_goal_id;
            IF v_kr.id IS NOT NULL THEN
                v_kr_pct := GREATEST(0, LEAST(100, ROUND(((v_new_val - v_kr.baseline_value) / NULLIF(v_kr.target_value - v_kr.baseline_value, 0)) * 100.0, 1)));
                UPDATE public.xp_goal_key_results SET current_value = v_new_val, progress_pct = COALESCE(v_kr_pct, 0), updated_at = NOW() WHERE id = v_kr_id;
            END IF;
            SELECT COALESCE(SUM(progress_pct * weight) / NULLIF(SUM(weight), 0), 0) INTO v_new_pct FROM public.xp_goal_key_results WHERE goal_id = p_goal_id;
        ELSE
            v_new_pct := GREATEST(0, LEAST(100, ROUND(((v_new_val - v_goal.baseline_value) / NULLIF(v_goal.target_value - v_goal.baseline_value, 0)) * 100.0, 1)));
        END IF;
        v_new_pct := COALESCE(ROUND(v_new_pct, 1), 0);
        v_new_st := CASE WHEN v_new_pct >= 100.0 THEN 'COMPLETED' WHEN v_new_pct >= 50.0 THEN 'ON_TRACK' ELSE 'IN_PROGRESS' END;
        UPDATE public.xp_goals SET current_value = v_new_val, progress_pct = v_new_pct, status_code = v_new_st, updated_at = NOW() WHERE id = p_goal_id;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_upd));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_sync_goal_from_erp(p_school_id UUID, p_goal_id UUID)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_kr RECORD; v_val NUMERIC; v_pct NUMERIC; v_avg NUMERIC; v_synced INT := 0;
BEGIN
    FOR v_kr IN SELECT * FROM public.xp_goal_key_results WHERE goal_id = p_goal_id AND school_id = p_school_id LOOP
        v_val := NULL;
        IF UPPER(COALESCE(v_kr.metric_source, 'MANUAL')) = 'ERP_ATTENDANCE' THEN
            SELECT CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE UPPER(status) = 'PRESENT')::NUMERIC / COUNT(*)::NUMERIC) * 100.0, 1) END
            INTO v_val FROM public.attendance WHERE school_id = p_school_id AND date >= CURRENT_DATE - INTERVAL '30 days';
        ELSIF UPPER(COALESCE(v_kr.metric_source, 'MANUAL')) = 'ERP_EXAMS' THEN
            SELECT ROUND(AVG(COALESCE(percentage, 0)), 1) INTO v_val FROM public.exam_results WHERE school_id = p_school_id;
        ELSIF UPPER(COALESCE(v_kr.metric_source, 'MANUAL')) = 'ERP_HOMEWORK' THEN
            SELECT CASE WHEN COUNT(*) > 0 THEN ROUND((COUNT(*) FILTER (WHERE UPPER(status) IN ('SUBMITTED', 'GRADED'))::NUMERIC / COUNT(*)::NUMERIC) * 100.0, 1) END
            INTO v_val FROM public.homework_submissions WHERE school_id = p_school_id;
        ELSIF UPPER(COALESCE(v_kr.metric_source, 'MANUAL')) = 'ERP_TRAINING' THEN
            SELECT ROUND(AVG(COALESCE(progress_pct, 0)), 1) INTO v_val FROM public.hr_training_enrollments WHERE school_id = p_school_id;
        END IF;
        IF v_val IS NOT NULL THEN
            v_pct := GREATEST(0, LEAST(100, ROUND(((v_val - v_kr.baseline_value) / NULLIF(v_kr.target_value - v_kr.baseline_value, 0)) * 100.0, 1)));
            UPDATE public.xp_goal_key_results SET current_value = v_val, progress_pct = COALESCE(v_pct, 0), updated_at = NOW() WHERE id = v_kr.id;
            v_synced := v_synced + 1;
        END IF;
    END LOOP;

    SELECT COALESCE(SUM(progress_pct * weight) / NULLIF(SUM(weight), 0), 0) INTO v_avg FROM public.xp_goal_key_results WHERE goal_id = p_goal_id;
    IF v_synced > 0 THEN
        UPDATE public.xp_goals SET progress_pct = ROUND(v_avg, 1), status_code = CASE WHEN v_avg >= 100 THEN 'COMPLETED' WHEN v_avg >= 50 THEN 'ON_TRACK' ELSE 'IN_PROGRESS' END, updated_at = NOW() WHERE id = p_goal_id;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'synced_key_results', v_synced);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_upsert_milestone(
    p_school_id UUID, p_goal_id UUID, p_milestone_id UUID DEFAULT NULL, p_payload JSONB DEFAULT '{}'::JSONB
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_row RECORD;
BEGIN
    IF p_milestone_id IS NOT NULL THEN
        UPDATE public.xp_goal_milestones SET
            title = COALESCE(NULLIF(p_payload ->> 'title', ''), title),
            target_pct = COALESCE((p_payload ->> 'target_pct')::NUMERIC, target_pct),
            xp_reward = COALESCE((p_payload ->> 'xp_reward')::INT, (p_payload ->> 'xp_bonus')::INT, xp_reward),
            due_date = COALESCE(NULLIF(p_payload ->> 'due_date', '')::DATE, due_date)
        WHERE id = p_milestone_id AND goal_id = p_goal_id AND school_id = p_school_id RETURNING * INTO v_row;
        RETURN to_jsonb(v_row);
    END IF;
    INSERT INTO public.xp_goal_milestones (goal_id, school_id, title, target_pct, xp_reward, due_date, status)
    VALUES (p_goal_id, p_school_id, p_payload ->> 'title', COALESCE((p_payload ->> 'target_pct')::NUMERIC, 50), COALESCE((p_payload ->> 'xp_reward')::INT, (p_payload ->> 'xp_bonus')::INT, 50), NULLIF(p_payload ->> 'due_date', '')::DATE, 'PENDING')
    RETURNING * INTO v_row;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_approve_milestone(p_school_id UUID, p_user_id UUID, p_goal_id UUID, p_milestone_id UUID)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_ms RECORD; v_goal RECORD;
BEGIN
    UPDATE public.xp_goal_milestones SET status = 'APPROVED', approved_by = p_user_id, approved_at = NOW(), xp_awarded = TRUE
    WHERE id = p_milestone_id AND goal_id = p_goal_id AND school_id = p_school_id RETURNING * INTO v_ms;
    IF v_ms.id IS NULL THEN RETURN NULL; END IF;
    SELECT * INTO v_goal FROM public.xp_goals WHERE id = p_goal_id;
    IF COALESCE(v_ms.xp_reward, 0) > 0 AND v_goal.owner_id IS NOT NULL THEN
        PERFORM public.fn_xp_award_event(p_school_id, v_goal.owner_id, v_ms.xp_reward, 'goal_milestone', p_milestone_id, 'Milestone reached: ' || v_ms.title, NULL, 'GOALS_OKRS', p_user_id, 'goal_ms:' || p_milestone_id::TEXT);
    END IF;
    RETURN to_jsonb(v_ms);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_delete_milestone(p_school_id UUID, p_goal_id UUID, p_milestone_id UUID)
RETURNS BOOLEAN LANGUAGE plpgsql AS $$
DECLARE v_cnt INT;
BEGIN
    DELETE FROM public.xp_goal_milestones WHERE id = p_milestone_id AND goal_id = p_goal_id AND school_id = p_school_id;
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    RETURN v_cnt > 0;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_add_goal_comment(p_school_id UUID, p_user_id UUID, p_goal_id UUID, p_comment TEXT)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_row RECORD;
BEGIN
    INSERT INTO public.xp_goal_comments (goal_id, school_id, author_id, comment_text) VALUES (p_goal_id, p_school_id, p_user_id, p_comment) RETURNING * INTO v_row;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_complete_goal(p_school_id UUID, p_user_id UUID, p_goal_id UUID)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_goal RECORD; v_tid UUID;
BEGIN
    SELECT * INTO v_goal FROM public.xp_goals WHERE id = p_goal_id AND school_id = p_school_id AND deleted_at IS NULL;
    IF v_goal.id IS NULL THEN RETURN jsonb_build_object('error', 'Goal not found', 'code', 404); END IF;
    UPDATE public.xp_goals SET status_code = 'COMPLETED', progress_pct = 100.0, updated_by = p_user_id, updated_at = NOW() WHERE id = p_goal_id;

    IF COALESCE(v_goal.xp_reward, 0) > 0 THEN
        FOR v_tid IN
            SELECT assignee_id FROM public.xp_goal_assignments WHERE goal_id = p_goal_id AND assignee_id IS NOT NULL
            UNION
            SELECT v_goal.owner_id WHERE v_goal.owner_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.xp_goal_assignments WHERE goal_id = p_goal_id AND assignee_id IS NOT NULL)
        LOOP
            PERFORM public.fn_xp_award_event(p_school_id, v_tid, v_goal.xp_reward, 'goal_completed', p_goal_id, 'Completed OKR: ' || v_goal.title, NULL, 'GOALS_OKRS', p_user_id, 'goal_complete:' || p_goal_id::TEXT || ':' || v_tid::TEXT);
            UPDATE public.xp_goal_assignments SET status_code = 'COMPLETED', current_progress_pct = 100.0, xp_awarded = xp_awarded + v_goal.xp_reward, completed_at = NOW() WHERE goal_id = p_goal_id AND assignee_id = v_tid;
        END LOOP;
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- ============================================================================
-- 3. ACHIEVEMENTS STORED PROCEDURES (FULL CRUD + AWARD + REVOKE)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_xp_list_achievements(
    p_school_id UUID, p_recipient_type TEXT DEFAULT 'ALL', p_category_code TEXT DEFAULT NULL, p_search TEXT DEFAULT NULL
)
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_rtype TEXT := UPPER(COALESCE(p_recipient_type, 'ALL'));
    v_search TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_catalog JSONB; v_unlocks JSONB; v_cats JSONB; v_stats JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(row_data ORDER BY is_featured DESC, xp_reward DESC, created_at DESC), '[]'::JSONB) INTO v_catalog FROM (
        SELECT to_jsonb(a.*) || jsonb_build_object('recipients_count', COUNT(sa.id) FILTER (WHERE sa.status = 'UNLOCKED' AND sa.progress >= 100)::INT) AS row_data,
               a.is_featured, a.xp_reward, a.created_at
        FROM public.achievements a LEFT JOIN public.student_achievements sa ON sa.achievement_id = a.id
        WHERE a.school_id = p_school_id
          AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND a.recipient_type IN ('TEACHER', 'NON_TEACHING_STAFF')) OR a.recipient_type = v_rtype)
          AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR a.category_code = UPPER(p_category_code))
          AND (v_search IS NULL OR (a.name ILIKE '%' || v_search || '%' OR a.description ILIKE '%' || v_search || '%'))
        GROUP BY a.id
    ) sub;

    SELECT COALESCE(jsonb_agg(u), '[]'::JSONB) INTO v_unlocks FROM (
        SELECT sa.id::TEXT, sa.achievement_id::TEXT, sa.student_id::TEXT AS recipient_id, sa.earned_at, sa.status,
               a.name AS achievement_name, a.icon, a.xp_reward, a.category_code, p.full_name AS recipient_name, p.class, p.department, p.role
        FROM public.student_achievements sa JOIN public.achievements a ON a.id = sa.achievement_id JOIN public.profiles p ON p.id = sa.student_id
        WHERE sa.school_id = p_school_id AND sa.status = 'UNLOCKED' AND sa.progress >= 100 ORDER BY sa.earned_at DESC LIMIT 15
    ) u;

    SELECT COALESCE(jsonb_agg(c), '[]'::JSONB) INTO v_cats FROM (
        SELECT COALESCE(a.category_code, 'SPECIAL_RECOGNITION') AS category_code,
               COUNT(sa.id) FILTER (WHERE sa.status = 'UNLOCKED' AND sa.progress >= 100)::INT AS unlocked_count,
               COUNT(DISTINCT a.id)::INT AS badge_types
        FROM public.achievements a LEFT JOIN public.student_achievements sa ON sa.achievement_id = a.id
        WHERE a.school_id = p_school_id GROUP BY 1 ORDER BY unlocked_count DESC
    ) c;

    SELECT jsonb_build_object(
        'total_unlocked', (SELECT COUNT(*)::INT FROM public.student_achievements WHERE school_id = p_school_id AND status = 'UNLOCKED'),
        'student_unlocked', (SELECT COUNT(*)::INT FROM public.student_achievements sa JOIN public.profiles p ON p.id = sa.student_id WHERE sa.school_id = p_school_id AND sa.status = 'UNLOCKED' AND p.role = 'student'),
        'staff_unlocked', (SELECT COUNT(*)::INT FROM public.student_achievements sa JOIN public.profiles p ON p.id = sa.student_id WHERE sa.school_id = p_school_id AND sa.status = 'UNLOCKED' AND p.role <> 'student'),
        'active_types', (SELECT COUNT(*)::INT FROM public.achievements WHERE school_id = p_school_id AND COALESCE(is_active, TRUE) = TRUE),
        'xp_from_achievements', COALESCE((SELECT SUM(a.xp_reward) FROM public.student_achievements sa JOIN public.achievements a ON a.id = sa.achievement_id WHERE sa.school_id = p_school_id AND sa.status = 'UNLOCKED'), 0)::BIGINT
    ) INTO v_stats;

    RETURN jsonb_build_object('catalog', v_catalog, 'recent_unlocks', v_unlocks, 'categories', v_cats, 'stats', v_stats);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_upsert_achievement(p_school_id UUID, p_user_id UUID, p_id UUID DEFAULT NULL, p_payload JSONB DEFAULT '{}'::JSONB)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_row RECORD;
BEGIN
    IF p_id IS NOT NULL THEN
        UPDATE public.achievements SET
            name = COALESCE(NULLIF(p_payload ->> 'name', ''), name),
            description = COALESCE(p_payload ->> 'description', description),
            icon = COALESCE(NULLIF(p_payload ->> 'icon', ''), icon),
            category_code = COALESCE(NULLIF(p_payload ->> 'category_code', ''), category_code),
            recipient_type = COALESCE(NULLIF(p_payload ->> 'recipient_type', ''), recipient_type),
            criteria = COALESCE(p_payload ->> 'criteria', criteria),
            xp_reward = COALESCE((p_payload ->> 'xp_reward')::INT, xp_reward),
            rarity = COALESCE(NULLIF(p_payload ->> 'rarity', ''), rarity),
            is_automatic = COALESCE((p_payload ->> 'is_automatic')::BOOLEAN, is_automatic),
            requires_evidence = COALESCE((p_payload ->> 'requires_evidence')::BOOLEAN, requires_evidence),
            requires_approval = COALESCE((p_payload ->> 'requires_approval')::BOOLEAN, requires_approval),
            is_featured = COALESCE((p_payload ->> 'is_featured')::BOOLEAN, is_featured),
            is_active = COALESCE((p_payload ->> 'is_active')::BOOLEAN, is_active),
            updated_by = p_user_id, updated_at = NOW()
        WHERE id = p_id AND school_id = p_school_id RETURNING * INTO v_row;
        RETURN to_jsonb(v_row);
    END IF;

    INSERT INTO public.achievements (
        school_id, name, description, icon, category_code, recipient_type, criteria, xp_reward, rarity,
        is_automatic, requires_evidence, requires_approval, visibility, is_featured, is_active, created_by
    ) VALUES (
        p_school_id, p_payload ->> 'name', COALESCE(p_payload ->> 'description', ''), COALESCE(NULLIF(p_payload ->> 'icon', ''), '🏅'),
        COALESCE(NULLIF(p_payload ->> 'category_code', ''), 'ACADEMIC_HONORS'), COALESCE(NULLIF(p_payload ->> 'recipient_type', ''), 'STUDENT'),
        COALESCE(p_payload ->> 'criteria', ''), COALESCE((p_payload ->> 'xp_reward')::INT, 200), COALESCE(NULLIF(p_payload ->> 'rarity', ''), 'common'),
        COALESCE((p_payload ->> 'is_automatic')::BOOLEAN, FALSE), COALESCE((p_payload ->> 'requires_evidence')::BOOLEAN, FALSE),
        COALESCE((p_payload ->> 'requires_approval')::BOOLEAN, FALSE), COALESCE(NULLIF(p_payload ->> 'visibility', ''), 'PUBLIC'),
        COALESCE((p_payload ->> 'is_featured')::BOOLEAN, FALSE), COALESCE((p_payload ->> 'is_active')::BOOLEAN, TRUE), p_user_id
    ) RETURNING * INTO v_row;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_delete_achievement(p_school_id UUID, p_id UUID)
RETURNS BOOLEAN LANGUAGE plpgsql AS $$
DECLARE v_cnt INT;
BEGIN
    DELETE FROM public.achievements WHERE id = p_id AND school_id = p_school_id;
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    RETURN v_cnt > 0;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_award_achievement(
    p_school_id UUID, p_actor_id UUID, p_ach_id UUID, p_recipient_id UUID, p_evidence_url TEXT DEFAULT NULL, p_is_approver BOOLEAN DEFAULT TRUE
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_ach RECORD; v_st TEXT := 'UNLOCKED';
BEGIN
    SELECT * INTO v_ach FROM public.achievements WHERE id = p_ach_id AND school_id = p_school_id;
    IF v_ach.id IS NULL THEN RETURN jsonb_build_object('error', 'Achievement not found', 'code', 404); END IF;
    IF v_ach.requires_approval AND NOT p_is_approver THEN v_st := 'PENDING_APPROVAL'; END IF;

    INSERT INTO public.student_achievements (school_id, student_id, achievement_id, recipient_type, progress, awarded_by, nominated_by, status, evidence_url, earned_at)
    VALUES (p_school_id, p_recipient_id, p_ach_id, COALESCE(v_ach.recipient_type, 'STUDENT'), CASE WHEN v_st = 'UNLOCKED' THEN 100.0 ELSE 0.0 END, p_actor_id, p_actor_id, v_st, p_evidence_url, NOW())
    ON CONFLICT (school_id, student_id, achievement_id) DO UPDATE SET status = v_st, progress = CASE WHEN v_st = 'UNLOCKED' THEN 100.0 ELSE 0.0 END, awarded_by = EXCLUDED.awarded_by, updated_at = NOW();

    IF v_st = 'UNLOCKED' AND COALESCE(v_ach.xp_reward, 0) > 0 THEN
        PERFORM public.fn_xp_award_event(p_school_id, p_recipient_id, v_ach.xp_reward, 'achievement', p_ach_id, 'Achievement unlocked: ' || v_ach.name, NULL, COALESCE(v_ach.category_code, 'SPECIAL_RECOGNITION'), p_actor_id, 'ach_award:' || p_ach_id::TEXT || ':' || p_recipient_id::TEXT);
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'status', v_st);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_revoke_achievement(
    p_school_id UUID, p_actor_id UUID, p_ach_id UUID, p_recipient_id UUID, p_reason TEXT
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_id UUID; v_tx_id UUID;
BEGIN
    UPDATE public.student_achievements SET status = 'REVOKED', progress = 0.0, revoked_at = NOW(), revoked_by = p_actor_id, revoke_reason = p_reason
    WHERE school_id = p_school_id AND student_id = p_recipient_id AND achievement_id = p_ach_id AND status = 'UNLOCKED' RETURNING id INTO v_id;
    IF v_id IS NULL THEN RETURN jsonb_build_object('error', 'Unlocked achievement not found', 'code', 404); END IF;

    SELECT id INTO v_tx_id FROM public.xp_transactions WHERE school_id = p_school_id AND student_id = p_recipient_id AND source_type = 'achievement' AND source_id = p_ach_id AND is_reversed = FALSE LIMIT 1;
    IF v_tx_id IS NOT NULL THEN
        PERFORM public.fn_xp_reverse_tx(p_school_id, v_tx_id, p_actor_id, 'Achievement revoked: ' || p_reason);
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- ============================================================================
-- 4. REWARDS, WALLETS & ATOMIC REDEMPTION STORED PROCEDURES (FULL CRUD)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_xp_list_rewards(
    p_school_id UUID, p_recipient_type TEXT DEFAULT 'ALL', p_category_code TEXT DEFAULT NULL, p_availability TEXT DEFAULT 'ACTIVE', p_search TEXT DEFAULT NULL
)
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_rtype TEXT := UPPER(COALESCE(p_recipient_type, 'ALL'));
    v_search TEXT := NULLIF(TRIM(COALESCE(p_search, '')), '');
    v_cat JSONB; v_stats JSONB; v_red JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(row_data ORDER BY is_featured DESC, xp_cost ASC), '[]'::JSONB) INTO v_cat FROM (
        SELECT to_jsonb(r.*) || jsonb_build_object(
            'available_stock', CASE WHEN r.stock_quantity IS NULL THEN NULL ELSE GREATEST(0, r.stock_quantity - r.reserved_stock) END,
            'redeemed_count', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions rr WHERE rr.reward_id = r.id AND rr.status_code IN ('APPROVED', 'DELIVERED'))
        ) AS row_data, r.is_featured, r.xp_cost
        FROM public.xp_rewards r
        WHERE r.school_id = p_school_id AND r.deleted_at IS NULL
          AND (v_rtype = 'ALL' OR (v_rtype = 'STAFF_ALL' AND r.recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF')) OR r.recipient_type_code = v_rtype)
          AND (p_category_code IS NULL OR UPPER(p_category_code) = 'ALL' OR r.category_code = UPPER(p_category_code))
          AND (UPPER(COALESCE(p_availability, 'ACTIVE')) = 'ALL' OR r.availability_status = UPPER(p_availability))
          AND (v_search IS NULL OR (r.title ILIKE '%' || v_search || '%' OR r.description ILIKE '%' || v_search || '%'))
    ) sub;

    SELECT jsonb_build_object(
        'total_issued', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND status_code IN ('APPROVED', 'DELIVERED')),
        'student_rewards', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND recipient_type_code = 'STUDENT' AND status_code IN ('APPROVED', 'DELIVERED')),
        'staff_rewards', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND recipient_type_code IN ('TEACHER', 'NON_TEACHING_STAFF') AND status_code IN ('APPROVED', 'DELIVERED')),
        'institution_rewards', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND recipient_type_code = 'INSTITUTION' AND status_code IN ('APPROVED', 'DELIVERED')),
        'xp_converted', COALESCE((SELECT SUM(xp_cost_total) FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND status_code IN ('APPROVED', 'DELIVERED')), 0)::BIGINT,
        'pending_approvals', (SELECT COUNT(*)::INT FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND status_code = 'PENDING_APPROVAL'),
        'active_rewards', (SELECT COUNT(*)::INT FROM public.xp_rewards WHERE school_id = p_school_id AND deleted_at IS NULL AND availability_status = 'ACTIVE')
    ) INTO v_stats;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', rr.id::TEXT, 'reward_id', rr.reward_id::TEXT, 'reward_title', rw.title, 'icon', rw.icon,
        'recipient_name', COALESCE(p.full_name, s.name, 'Recipient'), 'xp_cost_total', rr.xp_cost_total,
        'quantity', rr.quantity, 'status_code', rr.status_code, 'rating', rr.rating, 'created_at', rr.created_at
    ) ORDER BY rr.created_at DESC), '[]'::JSONB) INTO v_red FROM (
        SELECT * FROM public.xp_reward_redemptions WHERE school_id = p_school_id ORDER BY created_at DESC LIMIT 20
    ) rr JOIN public.xp_rewards rw ON rw.id = rr.reward_id LEFT JOIN public.profiles p ON p.id = rr.recipient_id LEFT JOIN public.schools s ON s.id = rr.institution_id;

    RETURN jsonb_build_object('catalogue', v_cat, 'stats', v_stats, 'recent_redemptions', v_red);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_upsert_reward(p_school_id UUID, p_user_id UUID, p_id UUID DEFAULT NULL, p_payload JSONB DEFAULT '{}'::JSONB)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_row RECORD;
BEGIN
    IF p_id IS NOT NULL THEN
        UPDATE public.xp_rewards SET
            title = COALESCE(NULLIF(p_payload ->> 'title', ''), title),
            description = COALESCE(p_payload ->> 'description', description),
            icon = COALESCE(NULLIF(p_payload ->> 'icon', ''), icon),
            category_code = COALESCE(NULLIF(p_payload ->> 'category_code', ''), category_code),
            reward_type_code = COALESCE(NULLIF(p_payload ->> 'reward_type_code', ''), reward_type_code),
            recipient_type_code = COALESCE(NULLIF(p_payload ->> 'recipient_type_code', ''), recipient_type_code),
            xp_cost = COALESCE((p_payload ->> 'xp_cost')::INT, xp_cost),
            stock_quantity = CASE WHEN p_payload ? 'stock_quantity' THEN NULLIF(p_payload ->> 'stock_quantity', '')::INT ELSE stock_quantity END,
            is_physical = COALESCE((p_payload ->> 'is_physical')::BOOLEAN, is_physical),
            requires_approval = COALESCE((p_payload ->> 'requires_approval')::BOOLEAN, requires_approval),
            availability_status = COALESCE(NULLIF(p_payload ->> 'availability_status', ''), availability_status),
            is_featured = COALESCE((p_payload ->> 'is_featured')::BOOLEAN, is_featured),
            updated_by = p_user_id, updated_at = NOW()
        WHERE id = p_id AND school_id = p_school_id AND deleted_at IS NULL RETURNING * INTO v_row;
        RETURN to_jsonb(v_row);
    END IF;

    INSERT INTO public.xp_rewards (
        school_id, title, description, category_code, reward_type_code, recipient_type_code,
        icon, xp_cost, stock_quantity, is_physical, requires_approval, availability_status, is_featured, created_by
    ) VALUES (
        p_school_id, p_payload ->> 'title', COALESCE(p_payload ->> 'description', ''),
        COALESCE(NULLIF(p_payload ->> 'category_code', ''), 'CERTIFICATES'), COALESCE(NULLIF(p_payload ->> 'reward_type_code', ''), 'DIGITAL_BADGE'),
        COALESCE(NULLIF(p_payload ->> 'recipient_type_code', ''), 'STUDENT'), COALESCE(NULLIF(p_payload ->> 'icon', ''), '🎁'),
        COALESCE((p_payload ->> 'xp_cost')::INT, 500), NULLIF(p_payload ->> 'stock_quantity', '')::INT,
        COALESCE((p_payload ->> 'is_physical')::BOOLEAN, FALSE), COALESCE((p_payload ->> 'requires_approval')::BOOLEAN, TRUE),
        COALESCE(NULLIF(p_payload ->> 'availability_status', ''), 'ACTIVE'), COALESCE((p_payload ->> 'is_featured')::BOOLEAN, FALSE), p_user_id
    ) RETURNING * INTO v_row;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_delete_reward(p_school_id UUID, p_user_id UUID, p_id UUID)
RETURNS BOOLEAN LANGUAGE plpgsql AS $$
DECLARE v_cnt INT;
BEGIN
    UPDATE public.xp_rewards SET deleted_at = NOW(), availability_status = 'INACTIVE', updated_by = p_user_id WHERE id = p_id AND school_id = p_school_id AND deleted_at IS NULL;
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    RETURN v_cnt > 0;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_get_wallet(p_school_id UUID, p_recipient_id UUID)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_prof RECORD; v_wallet JSONB; v_red JSONB;
BEGIN
    SELECT id, role, xp_points INTO v_prof FROM public.profiles WHERE id = p_recipient_id AND school_id = p_school_id;
    IF v_prof.id IS NOT NULL THEN
        INSERT INTO public.recipient_xp_wallets (school_id, recipient_id, recipient_type_code, available_xp, lifetime_xp)
        VALUES (p_school_id, p_recipient_id, public.fn_xp_resolve_recipient_type(v_prof.role), GREATEST(0, COALESCE(v_prof.xp_points, 0)), GREATEST(0, COALESCE(v_prof.xp_points, 0)))
        ON CONFLICT (school_id, recipient_id) DO NOTHING;
    END IF;
    SELECT to_jsonb(w.*) INTO v_wallet FROM public.recipient_xp_wallets w WHERE w.recipient_id = p_recipient_id AND w.school_id = p_school_id;
    IF v_wallet IS NULL THEN
        v_wallet := jsonb_build_object('available_xp', 0, 'lifetime_xp', 0, 'spent_xp', 0, 'reserved_xp', 0, 'pending_xp', 0, 'current_level_number', 1, 'current_level_name', 'Bronze');
    END IF;
    SELECT COALESCE(jsonb_agg(to_jsonb(rr.*) || jsonb_build_object('reward_title', rw.title, 'icon', rw.icon, 'reward_type_code', rw.reward_type_code) ORDER BY rr.created_at DESC), '[]'::JSONB)
    INTO v_red FROM public.xp_reward_redemptions rr JOIN public.xp_rewards rw ON rw.id = rr.reward_id WHERE rr.recipient_id = p_recipient_id AND rr.school_id = p_school_id;
    RETURN jsonb_build_object('wallet', v_wallet, 'redemptions', v_red);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_redeem_reward_atomic(
    p_school_id UUID, p_user_id UUID, p_target_id UUID, p_reward_id UUID, p_quantity INT DEFAULT 1, p_idempotency_key TEXT DEFAULT NULL
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_dup RECORD; v_rw RECORD; v_prof RECORD; v_wallet RECORD; v_cost INT; v_st TEXT; v_red RECORD;
BEGIN
    IF p_idempotency_key IS NOT NULL AND p_idempotency_key <> '' THEN
        SELECT * INTO v_dup FROM public.xp_reward_redemptions WHERE school_id = p_school_id AND idempotency_key = p_idempotency_key;
        IF v_dup.id IS NOT NULL THEN RETURN jsonb_build_object('success', TRUE, 'duplicate_prevented', TRUE, 'redemption', to_jsonb(v_dup)); END IF;
    END IF;

    SELECT * INTO v_rw FROM public.xp_rewards WHERE id = p_reward_id AND school_id = p_school_id AND deleted_at IS NULL FOR UPDATE;
    IF v_rw.id IS NULL THEN RETURN jsonb_build_object('error', 'Reward not found', 'code', 404); END IF;
    IF v_rw.availability_status <> 'ACTIVE' THEN RETURN jsonb_build_object('error', 'Reward is not currently active', 'code', 400); END IF;
    IF v_rw.stock_quantity IS NOT NULL AND (v_rw.stock_quantity - v_rw.reserved_stock) < p_quantity THEN
        RETURN jsonb_build_object('error', 'Insufficient stock', 'code', 400);
    END IF;

    SELECT id, role, xp_points INTO v_prof FROM public.profiles WHERE id = p_target_id AND school_id = p_school_id;
    IF v_prof.id IS NULL THEN RETURN jsonb_build_object('error', 'Recipient not found', 'code', 404); END IF;
    IF COALESCE(array_length(v_rw.eligible_roles, 1), 0) > 0 AND NOT (v_prof.role = ANY(v_rw.eligible_roles)) THEN
        RETURN jsonb_build_object('error', 'Role not eligible for this reward', 'code', 403);
    END IF;

    INSERT INTO public.recipient_xp_wallets (school_id, recipient_id, recipient_type_code, available_xp, lifetime_xp)
    VALUES (p_school_id, p_target_id, public.fn_xp_resolve_recipient_type(v_prof.role), GREATEST(0, COALESCE(v_prof.xp_points, 0)), GREATEST(0, COALESCE(v_prof.xp_points, 0)))
    ON CONFLICT (school_id, recipient_id) DO NOTHING;

    SELECT * INTO v_wallet FROM public.recipient_xp_wallets WHERE school_id = p_school_id AND recipient_id = p_target_id FOR UPDATE;
    v_cost := COALESCE(v_rw.xp_cost, 0) * COALESCE(p_quantity, 1);
    IF v_wallet.available_xp < v_cost THEN
        RETURN jsonb_build_object('error', 'Insufficient XP balance. Required: ' || v_cost || ', Available: ' || v_wallet.available_xp, 'code', 400);
    END IF;

    v_st := CASE WHEN COALESCE(v_rw.requires_approval, TRUE) THEN 'PENDING_APPROVAL' ELSE 'APPROVED' END;
    INSERT INTO public.xp_reward_redemptions (school_id, reward_id, recipient_id, recipient_type_code, quantity, xp_cost_total, status_code, idempotency_key)
    VALUES (p_school_id, p_reward_id, p_target_id, v_wallet.recipient_type_code, p_quantity, v_cost, v_st, p_idempotency_key) RETURNING * INTO v_red;

    IF v_st = 'PENDING_APPROVAL' THEN
        UPDATE public.recipient_xp_wallets SET available_xp = available_xp - v_cost, reserved_xp = reserved_xp + v_cost, updated_at = NOW() WHERE id = v_wallet.id;
        IF v_rw.stock_quantity IS NOT NULL THEN
            UPDATE public.xp_rewards SET reserved_stock = reserved_stock + p_quantity WHERE id = v_rw.id;
        END IF;
    ELSE
        UPDATE public.recipient_xp_wallets SET available_xp = available_xp - v_cost, spent_xp = spent_xp + v_cost, updated_at = NOW() WHERE id = v_wallet.id;
        IF v_rw.stock_quantity IS NOT NULL THEN
            UPDATE public.xp_rewards SET stock_quantity = GREATEST(0, stock_quantity - p_quantity) WHERE id = v_rw.id;
        END IF;
    END IF;

    INSERT INTO public.notifications (school_id, user_id, title, message, type, reference_id, reference_type)
    VALUES (p_school_id, p_target_id, '🎁 Reward ' || CASE WHEN v_st = 'PENDING_APPROVAL' THEN 'Requested' ELSE 'Redeemed' END || ': ' || v_rw.title, v_cost || ' XP used for ' || v_rw.title, 'reward_redemption', v_red.id, 'reward_redemption');
    RETURN jsonb_build_object('success', TRUE, 'redemption', to_jsonb(v_red));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_list_redemptions(p_school_id UUID, p_status_code TEXT DEFAULT 'ALL', p_recipient_id UUID DEFAULT NULL)
RETURNS JSONB LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(to_jsonb(rr.*) || jsonb_build_object('reward_title', rw.title, 'icon', rw.icon, 'is_physical', rw.is_physical, 'recipient_name', COALESCE(p.full_name, s.name, 'Recipient'), 'recipient_role', p.role) ORDER BY rr.created_at DESC), '[]'::JSONB)
    FROM public.xp_reward_redemptions rr JOIN public.xp_rewards rw ON rw.id = rr.reward_id LEFT JOIN public.profiles p ON p.id = rr.recipient_id LEFT JOIN public.schools s ON s.id = rr.institution_id
    WHERE rr.school_id = p_school_id AND (UPPER(COALESCE(p_status_code, 'ALL')) = 'ALL' OR rr.status_code = UPPER(p_status_code)) AND (p_recipient_id IS NULL OR rr.recipient_id = p_recipient_id);
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_redemption_action(
    p_school_id UUID, p_actor_id UUID, p_red_id UUID, p_action TEXT, p_comments TEXT DEFAULT '', p_delivery_ref TEXT DEFAULT NULL
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_rr RECORD; v_rw RECORD; v_w RECORD; v_act TEXT := LOWER(TRIM(p_action)); v_new_st TEXT;
BEGIN
    SELECT * INTO v_rr FROM public.xp_reward_redemptions WHERE id = p_red_id AND school_id = p_school_id FOR UPDATE;
    IF v_rr.id IS NULL THEN RETURN jsonb_build_object('error', 'Redemption not found', 'code', 404); END IF;
    SELECT * INTO v_rw FROM public.xp_rewards WHERE id = v_rr.reward_id FOR UPDATE;
    SELECT * INTO v_w FROM public.recipient_xp_wallets WHERE recipient_id = v_rr.recipient_id AND school_id = p_school_id FOR UPDATE;

    IF v_act = 'approve' THEN
        IF v_rr.status_code <> 'PENDING_APPROVAL' THEN RETURN jsonb_build_object('error', 'Cannot approve in status ' || v_rr.status_code, 'code', 400); END IF;
        v_new_st := 'APPROVED';
        IF v_w.id IS NOT NULL THEN UPDATE public.recipient_xp_wallets SET reserved_xp = GREATEST(0, reserved_xp - v_rr.xp_cost_total), spent_xp = spent_xp + v_rr.xp_cost_total, updated_at = NOW() WHERE id = v_w.id; END IF;
        IF v_rw.stock_quantity IS NOT NULL THEN UPDATE public.xp_rewards SET stock_quantity = GREATEST(0, stock_quantity - v_rr.quantity), reserved_stock = GREATEST(0, reserved_stock - v_rr.quantity) WHERE id = v_rw.id; END IF;
        UPDATE public.xp_reward_redemptions SET status_code = v_new_st, approved_by = p_actor_id, approved_at = NOW(), approval_notes = p_comments, updated_at = NOW() WHERE id = p_red_id;
    ELSIF v_act IN ('reject', 'cancel') THEN
        IF v_rr.status_code IN ('DELIVERED', 'REJECTED', 'CANCELLED') THEN RETURN jsonb_build_object('error', 'Cannot ' || v_act || ' in status ' || v_rr.status_code, 'code', 400); END IF;
        v_new_st := CASE WHEN v_act = 'reject' THEN 'REJECTED' ELSE 'CANCELLED' END;
        IF v_w.id IS NOT NULL THEN
            IF v_rr.status_code = 'PENDING_APPROVAL' THEN
                UPDATE public.recipient_xp_wallets SET available_xp = available_xp + v_rr.xp_cost_total, reserved_xp = GREATEST(0, reserved_xp - v_rr.xp_cost_total), updated_at = NOW() WHERE id = v_w.id;
            ELSIF v_rr.status_code = 'APPROVED' THEN
                UPDATE public.recipient_xp_wallets SET available_xp = available_xp + v_rr.xp_cost_total, spent_xp = GREATEST(0, spent_xp - v_rr.xp_cost_total), updated_at = NOW() WHERE id = v_w.id;
            END IF;
        END IF;
        IF v_rw.stock_quantity IS NOT NULL THEN
            IF v_rr.status_code = 'PENDING_APPROVAL' THEN UPDATE public.xp_rewards SET reserved_stock = GREATEST(0, reserved_stock - v_rr.quantity) WHERE id = v_rw.id;
            ELSIF v_rr.status_code = 'APPROVED' THEN UPDATE public.xp_rewards SET stock_quantity = stock_quantity + v_rr.quantity WHERE id = v_rw.id; END IF;
        END IF;
        UPDATE public.xp_reward_redemptions SET status_code = v_new_st, approved_by = p_actor_id, approval_notes = p_comments, updated_at = NOW() WHERE id = p_red_id;
    ELSIF v_act = 'deliver' THEN
        IF v_rr.status_code <> 'APPROVED' THEN RETURN jsonb_build_object('error', 'Only approved redemptions can be delivered', 'code', 400); END IF;
        v_new_st := 'DELIVERED';
        UPDATE public.xp_reward_redemptions SET status_code = v_new_st, delivered_by = p_actor_id, delivered_at = NOW(), delivery_reference = COALESCE(p_delivery_ref, ''), updated_at = NOW() WHERE id = p_red_id;
    ELSE
        RETURN jsonb_build_object('error', 'Unsupported action: ' || v_act, 'code', 400);
    END IF;

    INSERT INTO public.xp_approval_records (school_id, entity_type, entity_id, reviewer_id, decision, comments, previous_status, new_status)
    VALUES (p_school_id, 'REWARD_REDEMPTION', p_red_id, p_actor_id, v_new_st, p_comments, v_rr.status_code, v_new_st);
    RETURN jsonb_build_object('success', TRUE, 'status', v_new_st);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_rate_redemption(p_school_id UUID, p_user_id UUID, p_red_id UUID, p_rating INT, p_feedback TEXT DEFAULT '')
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_rr RECORD;
BEGIN
    UPDATE public.xp_reward_redemptions SET rating = p_rating, feedback = COALESCE(p_feedback, ''), updated_at = NOW()
    WHERE id = p_red_id AND school_id = p_school_id AND recipient_id = p_user_id RETURNING * INTO v_rr;
    IF v_rr.id IS NULL THEN RETURN NULL; END IF;
    UPDATE public.xp_rewards SET rating_avg = COALESCE((SELECT ROUND(AVG(rating), 2) FROM public.xp_reward_redemptions WHERE reward_id = v_rr.reward_id AND rating IS NOT NULL), rating_avg) WHERE id = v_rr.reward_id;
    RETURN to_jsonb(v_rr);
END;
$$;

-- ============================================================================
-- 5. ANALYTICS, EXPORTS, SETTINGS, APPROVALS, APPEALS & EVIDENCE PROCEDURES
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_xp_get_analytics_summary(p_school_id UUID, p_recipient_type TEXT DEFAULT 'ALL')
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE v_trends JSONB; v_lvl JSONB; v_goals JSONB; v_comps JSONB; v_rew JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(t ORDER BY dt ASC), '[]'::JSONB) INTO v_trends FROM (
        SELECT TO_CHAR(DATE_TRUNC('month', created_at), 'Mon YY') AS label, DATE_TRUNC('month', created_at) AS dt,
               COALESCE(SUM(CASE WHEN amount > 0 THEN amount ELSE 0 END), 0)::BIGINT AS xp_issued,
               COALESCE(SUM(CASE WHEN amount < 0 THEN ABS(amount) ELSE 0 END), 0)::BIGINT AS xp_reversed
        FROM public.xp_transactions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND approval_status = 'APPROVED' GROUP BY 1, 2 ORDER BY 2 ASC LIMIT 12
    ) t;
    SELECT COALESCE(jsonb_agg(l), '[]'::JSONB) INTO v_lvl FROM (
        SELECT COALESCE(current_level_name, 'Bronze') AS level_name, COUNT(*)::INT AS cnt FROM public.recipient_xp_wallets WHERE (p_school_id IS NULL OR school_id = p_school_id) GROUP BY 1 ORDER BY cnt DESC
    ) l;
    SELECT COALESCE(jsonb_agg(g), '[]'::JSONB) INTO v_goals FROM (
        SELECT status_code, COUNT(*)::INT AS cnt, COALESCE(ROUND(AVG(progress_pct), 1), 0) AS avg_pct FROM public.xp_goals WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL GROUP BY status_code
    ) g;
    SELECT COALESCE(jsonb_agg(c), '[]'::JSONB) INTO v_comps FROM (
        SELECT category_code, COUNT(*)::INT AS cnt, COALESCE(SUM(max_xp), 0)::BIGINT AS total_xp FROM public.xp_competitions WHERE (p_school_id IS NULL OR school_id = p_school_id) AND deleted_at IS NULL GROUP BY category_code
    ) c;
    SELECT COALESCE(jsonb_agg(r), '[]'::JSONB) INTO v_rew FROM (
        SELECT rw.category_code, COUNT(rr.id)::INT AS count, COALESCE(SUM(rr.xp_cost_total), 0)::BIGINT AS xp_spent
        FROM public.xp_reward_redemptions rr JOIN public.xp_rewards rw ON rw.id = rr.reward_id WHERE (p_school_id IS NULL OR rr.school_id = p_school_id) AND rr.status_code IN ('APPROVED', 'DELIVERED') GROUP BY rw.category_code
    ) r;
    RETURN jsonb_build_object('trends', v_trends, 'level_distribution', v_lvl, 'goal_summary', v_goals, 'competition_summary', v_comps, 'reward_summary', v_rew);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_get_export_rows(p_school_id UUID, p_recipient_type TEXT DEFAULT 'STUDENT')
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE v_rtype TEXT := UPPER(COALESCE(p_recipient_type, 'STUDENT')); v_rows JSONB;
BEGIN
    IF v_rtype = 'INSTITUTION' THEN
        SELECT COALESCE(jsonb_agg(r), '[]'::JSONB) INTO v_rows FROM (
            SELECT s.name, COALESCE(s.board, 'School') AS category, COUNT(p.id)::INT AS participants, COALESCE(SUM(p.xp_points), 0)::INT AS total_xp
            FROM public.schools s LEFT JOIN public.profiles p ON p.school_id = s.id AND p.role NOT IN ('parent') GROUP BY s.id, s.name, s.board ORDER BY total_xp DESC
        ) r;
    ELSE
        SELECT COALESCE(jsonb_agg(r), '[]'::JSONB) INTO v_rows FROM (
            SELECT p.full_name AS name, COALESCE(p.class, p.department, p.role) AS group_name, COALESCE(w.lifetime_xp, p.xp_points, 0)::INT AS total_xp,
                   COALESCE(w.available_xp, p.xp_points, 0)::INT AS available_xp, COALESCE(w.current_level_name, 'Bronze') AS level
            FROM public.profiles p LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.school_id = p.school_id
            WHERE p.school_id = p_school_id AND (
                (v_rtype = 'STUDENT' AND p.role = 'student')
                OR (v_rtype = 'TEACHER' AND p.role IN ('teacher', 'department_head', 'principal'))
                OR (v_rtype NOT IN ('STUDENT', 'TEACHER') AND p.role NOT IN ('student', 'parent'))
            ) ORDER BY total_xp DESC
        ) r;
    END IF;
    RETURN v_rows;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_get_settings(p_school_id UUID)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_cfg JSONB; v_lvls JSONB; v_rules JSONB;
BEGIN
    INSERT INTO public.xp_module_settings (school_id) VALUES (p_school_id) ON CONFLICT DO NOTHING;
    SELECT to_jsonb(s.*) INTO v_cfg FROM public.xp_module_settings s WHERE s.school_id = p_school_id;
    SELECT COALESCE(jsonb_agg(to_jsonb(l.*) ORDER BY l.recipient_type_code, l.level_number ASC), '[]'::JSONB) INTO v_lvls FROM public.xp_levels l WHERE l.school_id = p_school_id;
    SELECT COALESCE(jsonb_agg(to_jsonb(r.*) ORDER BY r.sort_order ASC, r.activity_name ASC), '[]'::JSONB) INTO v_rules FROM public.xp_rules r WHERE r.school_id = p_school_id;
    RETURN jsonb_build_object('settings', v_cfg, 'levels', v_lvls, 'rules', v_rules);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_update_settings(p_school_id UUID, p_user_id UUID, p_payload JSONB)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_row RECORD;
BEGIN
    INSERT INTO public.xp_module_settings (school_id) VALUES (p_school_id) ON CONFLICT DO NOTHING;
    UPDATE public.xp_module_settings SET
        xp_enabled = COALESCE((p_payload ->> 'xp_enabled')::BOOLEAN, xp_enabled),
        leaderboard_enabled = COALESCE((p_payload ->> 'leaderboard_enabled')::BOOLEAN, leaderboard_enabled),
        competitions_enabled = COALESCE((p_payload ->> 'competitions_enabled')::BOOLEAN, competitions_enabled),
        okrs_enabled = COALESCE((p_payload ->> 'okrs_enabled')::BOOLEAN, okrs_enabled),
        achievements_enabled = COALESCE((p_payload ->> 'achievements_enabled')::BOOLEAN, achievements_enabled),
        rewards_enabled = COALESCE((p_payload ->> 'rewards_enabled')::BOOLEAN, rewards_enabled),
        public_student_ranking = COALESCE((p_payload ->> 'public_student_ranking')::BOOLEAN, public_student_ranking),
        show_full_names_public = COALESCE((p_payload ->> 'show_full_names_public')::BOOLEAN, show_full_names_public),
        allow_appeals = COALESCE((p_payload ->> 'allow_appeals')::BOOLEAN, allow_appeals),
        normalize_institution_scores = COALESCE((p_payload ->> 'normalize_institution_scores')::BOOLEAN, normalize_institution_scores),
        default_ranking_period = COALESCE(NULLIF(p_payload ->> 'default_ranking_period', ''), default_ranking_period),
        tie_handling = COALESCE(NULLIF(p_payload ->> 'tie_handling', ''), tie_handling),
        updated_by = p_user_id, updated_at = NOW()
    WHERE school_id = p_school_id RETURNING * INTO v_row;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_get_approvals(p_school_id UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE AS $$
DECLARE v_xp JSONB; v_rew JSONB; v_sub JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', t.id::TEXT, 'entity_type', 'XP_TRANSACTION', 'recipient_name', p.full_name, 'summary', t.amount::TEXT || ' XP — ' || COALESCE(t.description, t.source_type), 'created_at', t.created_at) ORDER BY t.created_at DESC), '[]'::JSONB)
    INTO v_xp FROM public.xp_transactions t JOIN public.profiles p ON p.id = t.student_id WHERE t.school_id = p_school_id AND t.approval_status = 'PENDING';

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', rr.id::TEXT, 'entity_type', 'REWARD_REDEMPTION', 'recipient_name', COALESCE(p.full_name, 'User'), 'summary', rw.title || ' (-' || rr.xp_cost_total || ' XP)', 'created_at', rr.created_at) ORDER BY rr.created_at DESC), '[]'::JSONB)
    INTO v_rew FROM public.xp_reward_redemptions rr JOIN public.xp_rewards rw ON rw.id = rr.reward_id LEFT JOIN public.profiles p ON p.id = rr.recipient_id WHERE rr.school_id = p_school_id AND rr.status_code = 'PENDING_APPROVAL';

    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', sb.id::TEXT, 'entity_type', 'COMPETITION_SUBMISSION', 'recipient_name', p.full_name, 'summary', sb.title || ' (' || c.title || ')', 'competition_id', sb.competition_id::TEXT, 'created_at', sb.created_at) ORDER BY sb.created_at DESC), '[]'::JSONB)
    INTO v_sub FROM public.xp_competition_submissions sb JOIN public.xp_competitions c ON c.id = sb.competition_id LEFT JOIN public.profiles p ON p.id = sb.submitted_by WHERE sb.school_id = p_school_id AND sb.status = 'SUBMITTED';

    RETURN jsonb_build_object('pending_xp', v_xp, 'pending_redemptions', v_rew, 'pending_submissions', v_sub);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_list_appeals(p_school_id UUID)
RETURNS JSONB LANGUAGE sql STABLE AS $$
    SELECT COALESCE(jsonb_agg(to_jsonb(ap.*) || jsonb_build_object('status_code', ap.status, 'appellant_name', p.full_name, 'resolver_name', rs.full_name) ORDER BY ap.created_at DESC), '[]'::JSONB)
    FROM public.xp_appeals ap LEFT JOIN public.profiles p ON p.id = ap.appellant_id LEFT JOIN public.profiles rs ON rs.id = ap.resolved_by WHERE ap.school_id = p_school_id;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_create_appeal(p_school_id UUID, p_user_id UUID, p_entity_type TEXT, p_entity_id UUID, p_reason TEXT, p_evidence_url TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_row RECORD;
BEGIN
    INSERT INTO public.xp_appeals (school_id, appellant_id, entity_type, entity_id, reason, evidence_url, status)
    VALUES (p_school_id, p_user_id, p_entity_type, p_entity_id, p_reason, p_evidence_url, 'OPEN') RETURNING * INTO v_row;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_resolve_appeal(p_school_id UUID, p_user_id UUID, p_appeal_id UUID, p_decision TEXT, p_notes TEXT DEFAULT '')
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE v_row RECORD;
BEGIN
    UPDATE public.xp_appeals SET status = UPPER(p_decision), resolution_notes = COALESCE(p_notes, ''), resolved_by = p_user_id, resolved_at = NOW()
    WHERE id = p_appeal_id AND school_id = p_school_id RETURNING * INTO v_row;
    RETURN to_jsonb(v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_delete_appeal(p_school_id UUID, p_user_id UUID, p_appeal_id UUID, p_is_admin BOOLEAN DEFAULT FALSE)
RETURNS BOOLEAN LANGUAGE plpgsql AS $$
DECLARE v_cnt INT;
BEGIN
    DELETE FROM public.xp_appeals WHERE id = p_appeal_id AND school_id = p_school_id AND (p_is_admin OR appellant_id = p_user_id);
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    RETURN v_cnt > 0;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_record_evidence_doc(
    p_school_id UUID, p_user_id UUID, p_file_name TEXT, p_file_url TEXT, p_mime_type TEXT, p_size_bytes BIGINT
)
RETURNS UUID LANGUAGE plpgsql AS $$
DECLARE v_id UUID;
BEGIN
    INSERT INTO public.documents (school_id, title, file_url, file_type, category, file_size_bytes, uploaded_by)
    VALUES (p_school_id, p_file_name, p_file_url, p_mime_type, 'XP_EVIDENCE', p_size_bytes, p_user_id)
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_xp_assign_goal(
    p_school_id UUID, p_goal_id UUID, p_assignee_ids UUID[]
)
RETURNS JSONB LANGUAGE plpgsql AS $$
DECLARE
    v_goal RECORD; v_aid UUID; v_cnt INT := 0;
BEGIN
    SELECT recipient_type_code INTO v_goal FROM public.xp_goals WHERE id = p_goal_id AND school_id = p_school_id AND deleted_at IS NULL;
    IF v_goal IS NULL THEN RETURN jsonb_build_object('error', 'Goal not found', 'code', 404); END IF;
    FOREACH v_aid IN ARRAY COALESCE(p_assignee_ids, ARRAY[]::UUID[]) LOOP
        INSERT INTO public.xp_goal_assignments (goal_id, school_id, assignee_id, assignee_type_code)
        VALUES (p_goal_id, p_school_id, v_aid, v_goal.recipient_type_code) ON CONFLICT DO NOTHING;
        v_cnt := v_cnt + 1;
    END LOOP;
    RETURN jsonb_build_object('success', TRUE, 'assigned_count', v_cnt);
END;
$$;
