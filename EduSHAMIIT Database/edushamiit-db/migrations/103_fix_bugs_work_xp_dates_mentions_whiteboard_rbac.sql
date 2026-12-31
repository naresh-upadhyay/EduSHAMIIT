-- Migration 103: Fix work XP create-only & dates, comments @mentions support, whiteboard privacy & RBAC

BEGIN;


-- ============================================================================
-- 1. WORK MANAGEMENT: XP COLUMNS + NOON-UTC DATE PARSING
-- ============================================================================
ALTER TABLE public.platform_work_items
    ADD COLUMN IF NOT EXISTS xp_reward INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS xp_disbursed BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS xp_disbursed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS xp_disbursed_total INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS xp_disbursed_per_member INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS xp_disbursed_count INTEGER NOT NULL DEFAULT 0;

CREATE OR REPLACE FUNCTION public.fn_parse_work_timestamptz(p_raw TEXT)
RETURNS TIMESTAMPTZ
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_clean TEXT := NULLIF(TRIM(COALESCE(p_raw, '')), '');
BEGIN
    IF v_clean IS NULL OR LOWER(v_clean) IN ('null', 'none', 'undefined') THEN
        RETURN NULL;
    END IF;
    IF v_clean ~ '^\d{4}-\d{2}-\d{2}$' THEN
        RETURN (v_clean || 'T12:00:00Z')::TIMESTAMPTZ;
    END IF;
    RETURN v_clean::TIMESTAMPTZ;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_add_comment(
    p_item_id UUID,
    p_author_id UUID,
    p_body TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID;
    v_author UUID;
    v_author_name TEXT;
    v_author_avatar TEXT;
    v_created TIMESTAMPTZ;
    v_clean_body TEXT := TRIM(COALESCE(p_body, ''));
BEGIN
    IF v_clean_body = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Comment text cannot be empty');
    END IF;

    v_author := COALESCE(public.fn_resolve_platform_user_id(p_author_id), p_author_id);

    INSERT INTO public.platform_work_comments (work_item_id, author_id, comment)
    VALUES (p_item_id, v_author, v_clean_body)
    RETURNING id, created_at INTO v_id, v_created;

    SELECT full_name, avatar_url INTO v_author_name, v_author_avatar
    FROM public.platform_users
    WHERE id = v_author
    LIMIT 1;

    RETURN jsonb_build_object(
        'success', TRUE,
        'id', v_id,
        'work_item_id', p_item_id,
        'author_id', v_author,
        'author_name', COALESCE(v_author_name, 'Team Member'),
        'author_avatar', v_author_avatar,
        'comment', v_clean_body,
        'comment_text', v_clean_body,
        'content', v_clean_body,
        'created_at', v_created
    );
END;
$$;



CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_upsert_item(
    p_item_id UUID DEFAULT NULL::UUID,
    p_payload JSONB DEFAULT '{}'::JSONB,
    p_actor_id UUID DEFAULT NULL::UUID,
    p_partner_id UUID DEFAULT NULL::UUID,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := p_item_id;
    v_code TEXT;
    v_default_board UUID;
    v_default_sprint UUID;
    v_actor_plat UUID := public.fn_resolve_platform_user_id(p_actor_id);
    v_board_id UUID;
    v_sprint_id UUID;
    v_team_id UUID;
    v_parent_id UUID;
    v_assignee_id UUID;
    v_assignee_ids UUID[] := ARRAY[]::UUID[];
    v_resolved UUID;
    v_elem TEXT;
    v_raw_status TEXT := UPPER(REPLACE(TRIM(COALESCE(p_payload->>'status', '')), ' ', '_'));
    v_raw_type TEXT := UPPER(TRIM(COALESCE(NULLIF(p_payload->>'work_type',''), p_payload->>'item_type', '')));
    v_raw_prio TEXT := UPPER(TRIM(COALESCE(p_payload->>'priority', '')));
    v_status TEXT;
    v_type TEXT;
    v_prio TEXT;
    v_team_name TEXT := NULLIF(TRIM(COALESCE(p_payload->>'team_name', '')), '');
    v_xp_reward INT := GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'xp_reward'),''))::NUMERIC::INT, 0));
    v_start_ts TIMESTAMPTZ := public.fn_parse_work_timestamptz(p_payload->>'start_date');
    v_due_ts TIMESTAMPTZ := public.fn_parse_work_timestamptz(p_payload->>'due_date');
BEGIN
    IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
    END IF;

    IF v_id IS NOT NULL AND NOT COALESCE(p_is_root, FALSE) THEN
        IF NOT EXISTS (SELECT 1 FROM public.platform_work_items WHERE id = v_id AND deleted_at IS NULL AND partner_id = p_partner_id) THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found in your organization');
        END IF;
    END IF;

    IF NOT COALESCE(p_is_root, FALSE) THEN
        SELECT id INTO v_default_board FROM public.platform_work_boards WHERE is_active = TRUE AND partner_id = p_partner_id ORDER BY created_at ASC LIMIT 1;
        IF v_default_board IS NULL THEN
            INSERT INTO public.platform_work_boards (id, name, code, description, board_type, is_active, partner_id, created_at)
            VALUES (gen_random_uuid(), 'Partner Operations Board', 'OPS-' || UPPER(SUBSTRING(REPLACE(p_partner_id::text, '-', ''), 1, 6)), 'Tenant delivery & operations board', 'kanban', TRUE, p_partner_id, NOW())
            RETURNING id INTO v_default_board;
        END IF;
        SELECT id INTO v_default_sprint FROM public.platform_work_sprints WHERE LOWER(status) = 'active' AND partner_id = p_partner_id ORDER BY start_date DESC NULLS LAST LIMIT 1;
    ELSE
        SELECT id INTO v_default_board FROM public.platform_work_boards WHERE is_active = TRUE AND partner_id IS NULL ORDER BY created_at ASC LIMIT 1;
        IF v_default_board IS NULL THEN
            SELECT id INTO v_default_board FROM public.platform_work_boards WHERE is_active = TRUE ORDER BY created_at ASC LIMIT 1;
        END IF;
        SELECT id INTO v_default_sprint FROM public.platform_work_sprints WHERE LOWER(status) = 'active' AND (p_partner_id IS NULL OR partner_id = p_partner_id) ORDER BY start_date DESC NULLS LAST LIMIT 1;
    END IF;

    v_board_id := public.fn_safe_uuid(p_payload->>'board_id');
    IF v_board_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.platform_work_boards WHERE id = v_board_id AND (p_is_root = TRUE OR partner_id = p_partner_id)
    ) THEN
        v_board_id := NULL;
    END IF;
    IF p_item_id IS NULL THEN
        v_board_id := COALESCE(v_board_id, v_default_board);
    END IF;

    v_sprint_id := public.fn_safe_uuid(p_payload->>'sprint_id');
    IF v_sprint_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.platform_work_sprints WHERE id = v_sprint_id AND (p_is_root = TRUE OR partner_id = p_partner_id)
    ) THEN
        v_sprint_id := NULL;
    END IF;
    IF p_item_id IS NULL AND v_sprint_id IS NULL THEN
        v_sprint_id := v_default_sprint;
    END IF;

    v_team_id := public.fn_safe_uuid(p_payload->>'team_id');
    IF v_team_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.platform_work_teams WHERE id = v_team_id AND (p_is_root = TRUE OR partner_id = p_partner_id)
    ) THEN
        v_team_id := NULL;
    END IF;
    IF v_team_id IS NULL AND v_team_name IS NOT NULL THEN
        SELECT id INTO v_team_id FROM public.platform_work_teams
        WHERE LOWER(name) = LOWER(v_team_name)
          AND (COALESCE(partner_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(p_partner_id, '00000000-0000-0000-0000-000000000000'::uuid))
        LIMIT 1;
        IF v_team_id IS NULL THEN
            INSERT INTO public.platform_work_teams (id, name, description, team_type, is_active, partner_id)
            VALUES (gen_random_uuid(), v_team_name, 'Auto-created team', 'OPERATIONS', TRUE, p_partner_id)
            RETURNING id INTO v_team_id;
        END IF;
    END IF;

    v_parent_id := public.fn_safe_uuid(p_payload->>'parent_id');
    IF v_parent_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.platform_work_items WHERE id = v_parent_id AND (p_is_root = TRUE OR partner_id = p_partner_id)
    ) THEN
        v_parent_id := NULL;
    END IF;

    IF jsonb_typeof(p_payload->'assignee_ids') = 'array' THEN
        FOR v_elem IN SELECT jsonb_array_elements_text(p_payload->'assignee_ids') LOOP
            v_resolved := public.fn_resolve_platform_user_id(public.fn_safe_uuid(v_elem));
            IF v_resolved IS NOT NULL AND (p_is_root = TRUE OR EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = v_resolved AND pu.partner_id = p_partner_id)) THEN
                IF NOT (v_resolved = ANY(v_assignee_ids)) THEN
                    v_assignee_ids := array_append(v_assignee_ids, v_resolved);
                END IF;
            END IF;
        END LOOP;
    END IF;
    v_resolved := public.fn_resolve_platform_user_id(public.fn_safe_uuid(p_payload->>'assignee_id'));
    IF v_resolved IS NOT NULL AND (p_is_root = TRUE OR EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = v_resolved AND pu.partner_id = p_partner_id)) THEN
        IF NOT (v_resolved = ANY(v_assignee_ids)) THEN
            v_assignee_ids := array_prepend(v_resolved, v_assignee_ids);
        END IF;
    END IF;
    IF COALESCE(array_length(v_assignee_ids, 1), 0) > 0 THEN
        v_assignee_id := v_assignee_ids[1];
    END IF;

    v_status := CASE v_raw_status
        WHEN 'BACKLOG' THEN 'backlog'
        WHEN 'NEW' THEN 'todo'
        WHEN 'TODO' THEN 'todo'
        WHEN 'TO_DO' THEN 'todo'
        WHEN 'OPEN' THEN 'todo'
        WHEN 'ACTIVE' THEN 'in_progress'
        WHEN 'IN_PROGRESS' THEN 'in_progress'
        WHEN 'WORKING' THEN 'in_progress'
        WHEN 'RESOLVED' THEN 'in_review'
        WHEN 'REVIEW' THEN 'in_review'
        WHEN 'IN_REVIEW' THEN 'in_review'
        WHEN 'COMPLETED' THEN 'done'
        WHEN 'DONE' THEN 'done'
        WHEN 'CLOSED' THEN 'done'
        WHEN 'BLOCKED' THEN 'blocked'
        ELSE 'todo'
    END;
    v_type := CASE v_raw_type
        WHEN 'EPIC' THEN 'epic'
        WHEN 'STORY' THEN 'story'
        WHEN 'FEATURE' THEN 'story'
        WHEN 'BUG' THEN 'bug'
        WHEN 'ISSUE' THEN 'incident'
        WHEN 'INCIDENT' THEN 'incident'
        ELSE 'task'
    END;
    v_prio := CASE v_raw_prio
        WHEN 'LOW' THEN 'low'
        WHEN 'HIGH' THEN 'high'
        WHEN 'URGENT' THEN 'critical'
        WHEN 'CRITICAL' THEN 'critical'
        ELSE 'medium'
    END;

    IF v_id IS NULL THEN
        v_id := gen_random_uuid();
        v_code := 'PLAT-' || UPPER(SUBSTRING(REPLACE(v_id::TEXT, '-', '') FROM 1 FOR 6));
        INSERT INTO public.platform_work_items (
            id, item_code, title, description, item_type, status, priority, category, severity,
            board_id, sprint_id, team_id, parent_id, assignee_id, assignee_ids, reporter_id,
            partner_id, story_points, xp_reward, estimated_hours, remaining_hours, progress_percentage, start_date, due_date, tags
        ) VALUES (
            v_id, v_code,
            COALESCE(NULLIF(TRIM(p_payload->>'title'),''), 'Untitled Task'),
            COALESCE(p_payload->>'description',''),
            v_type, v_status, v_prio,
            COALESCE(NULLIF(TRIM(p_payload->>'category'),''), 'Infrastructure'),
            COALESCE(NULLIF(TRIM(p_payload->>'severity'),''), 'Medium'),
            v_board_id, v_sprint_id, v_team_id, v_parent_id,
            v_assignee_id, v_assignee_ids, v_actor_plat, p_partner_id,
            GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'story_points'),''))::NUMERIC, 2)::INT),
            v_xp_reward,
            GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'estimated_hours'),''))::DOUBLE PRECISION, 0)),
            GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'remaining_hours'),''))::DOUBLE PRECISION, 0)),
            LEAST(100, GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'progress_percentage'),''))::INT, 0))),
            v_start_ts,
            v_due_ts,
            CASE WHEN jsonb_typeof(p_payload->'labels') = 'array'
                THEN ARRAY(SELECT jsonb_array_elements_text(p_payload->'labels'))
                ELSE '{}'::text[]
            END
        );
    ELSE
        -- XP is create-only and must NEVER be modified on UPDATE
        UPDATE public.platform_work_items SET
            title = COALESCE(NULLIF(TRIM(p_payload->>'title'),''), title),
            description = COALESCE(p_payload->>'description', description),
            item_type = CASE WHEN v_raw_type <> '' THEN v_type ELSE item_type END,
            status = CASE WHEN v_raw_status <> '' THEN v_status ELSE status END,
            priority = CASE WHEN v_raw_prio <> '' THEN v_prio ELSE priority END,
            category = COALESCE(NULLIF(TRIM(p_payload->>'category'),''), category),
            severity = COALESCE(NULLIF(TRIM(p_payload->>'severity'),''), severity),
            board_id = CASE WHEN p_payload ? 'board_id' THEN COALESCE(v_board_id, board_id) ELSE board_id END,
            sprint_id = CASE WHEN p_payload ? 'sprint_id' THEN v_sprint_id ELSE sprint_id END,
            team_id = CASE WHEN (p_payload ? 'team_id' OR p_payload ? 'team_name') THEN COALESCE(v_team_id, team_id) ELSE team_id END,
            parent_id = CASE WHEN p_payload ? 'parent_id' THEN v_parent_id ELSE parent_id END,
            assignee_id = CASE WHEN (p_payload ? 'assignee_id' OR p_payload ? 'assignee_ids') THEN v_assignee_id ELSE assignee_id END,
            assignee_ids = CASE WHEN (p_payload ? 'assignee_id' OR p_payload ? 'assignee_ids') THEN v_assignee_ids ELSE assignee_ids END,
            progress_percentage = COALESCE((NULLIF(TRIM(p_payload->>'progress_percentage'),''))::INT, progress_percentage),
            story_points = COALESCE((NULLIF(TRIM(p_payload->>'story_points'),''))::NUMERIC::INT, story_points),
            estimated_hours = COALESCE((NULLIF(TRIM(p_payload->>'estimated_hours'),''))::DOUBLE PRECISION, estimated_hours),
            remaining_hours = COALESCE((NULLIF(TRIM(p_payload->>'remaining_hours'),''))::DOUBLE PRECISION, remaining_hours),
            actual_hours = COALESCE((NULLIF(TRIM(p_payload->>'actual_hours'),''))::DOUBLE PRECISION, actual_hours),
            start_date = CASE WHEN p_payload ? 'start_date' THEN v_start_ts ELSE start_date END,
            due_date = CASE WHEN p_payload ? 'due_date' THEN v_due_ts ELSE due_date END,
            tags = CASE WHEN jsonb_typeof(p_payload->'labels') = 'array'
                THEN ARRAY(SELECT jsonb_array_elements_text(p_payload->'labels'))
                ELSE tags
            END,
            updated_at = NOW()
        WHERE id = v_id AND deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id);
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_items(
    p_board_id UUID DEFAULT NULL::UUID,
    p_sprint_id UUID DEFAULT NULL::UUID,
    p_search TEXT DEFAULT NULL::TEXT,
    p_status TEXT DEFAULT NULL::TEXT,
    p_work_type TEXT DEFAULT NULL::TEXT,
    p_priority TEXT DEFAULT NULL::TEXT,
    p_limit INTEGER DEFAULT 100,
    p_offset INTEGER DEFAULT 0,
    p_partner_id UUID DEFAULT NULL::UUID,
    p_is_root BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_items JSONB;
    v_total INT := 0;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_work_items w
    WHERE w.deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
      AND (p_board_id IS NULL OR w.board_id = p_board_id)
      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
      AND (NULLIF(TRIM(p_search), '') IS NULL
           OR w.title ILIKE '%' || p_search || '%'
           OR w.item_code ILIKE '%' || p_search || '%'
           OR EXISTS (SELECT 1 FROM unnest(w.tags) tg WHERE tg ILIKE '%' || p_search || '%'))
      AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
      AND (NULLIF(TRIM(p_work_type), '') IS NULL OR LOWER(p_work_type) = 'all' OR LOWER(w.item_type) = LOWER(p_work_type))
      AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority));

    SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT jsonb_build_object(
            'id', w.id,
            'item_number', w.item_code,
            'item_code', w.item_code,
            'title', w.title,
            'description', COALESCE(w.description, ''),
            'work_type', UPPER(COALESCE(w.item_type, 'TASK')),
            'priority', UPPER(COALESCE(w.priority, 'MEDIUM')),
            'status', CASE UPPER(COALESCE(w.status, 'TODO'))
                WHEN 'TODO' THEN 'NEW'
                WHEN 'BACKLOG' THEN 'NEW'
                WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                WHEN 'IN_REVIEW' THEN 'RESOLVED'
                WHEN 'REVIEW' THEN 'RESOLVED'
                WHEN 'DONE' THEN 'COMPLETED'
                ELSE UPPER(COALESCE(w.status, 'NEW'))
            END,
            'category', COALESCE(w.category, 'Infrastructure'),
            'progress_percentage', COALESCE(w.progress_percentage, 0),
            'rank', COALESCE(w.rank, 1000.0),
            'estimated_hours', COALESCE(w.estimated_hours, 0),
            'remaining_hours', COALESCE(w.remaining_hours, 0),
            'actual_hours', COALESCE(w.actual_hours, 0),
            'story_points', COALESCE(w.story_points, 2),
            'xp_reward', COALESCE(w.xp_reward, 0),
            'xp_disbursed', COALESCE(w.xp_disbursed, FALSE),
            'xp_disbursed_at', CASE WHEN w.xp_disbursed_at IS NOT NULL THEN to_char(w.xp_disbursed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') ELSE NULL END,
            'xp_disbursed_total', COALESCE(w.xp_disbursed_total, 0),
            'xp_disbursed_per_member', COALESCE(w.xp_disbursed_per_member, 0),
            'xp_disbursed_count', COALESCE(w.xp_disbursed_count, 0),
            'severity', COALESCE(w.severity, 'Medium'),
            'board_id', w.board_id,
            'board_name', COALESCE(b.name, 'Partner Operations & Delivery'),
            'sprint_id', w.sprint_id,
            'team_id', w.team_id,
            'team_name', t.name,
            'start_date', CASE WHEN w.start_date IS NOT NULL THEN to_char(w.start_date AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM-DD') ELSE NULL END,
            'due_date', CASE WHEN w.due_date IS NOT NULL THEN to_char(w.due_date AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM-DD') ELSE NULL END,
            'due_date_fmt', CASE WHEN w.due_date IS NOT NULL THEN to_char(w.due_date AT TIME ZONE 'Asia/Kolkata', 'Mon DD') ELSE NULL END,
            'due_date_str', CASE WHEN w.due_date IS NOT NULL THEN to_char(w.due_date AT TIME ZONE 'Asia/Kolkata', 'Mon DD') ELSE NULL END,
            'is_overdue', (w.due_date IS NOT NULL
                           AND (w.due_date AT TIME ZONE 'Asia/Kolkata')::DATE < (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE
                           AND UPPER(w.status) NOT IN ('DONE', 'COMPLETED', 'CLOSED', 'RESOLVED')),
            'reporter_name', COALESCE(ur.full_name, 'Platform Owner'),
            'assignees', COALESCE(
                CASE
                    WHEN COALESCE(array_length(w.assignee_ids, 1), 0) > 0 THEN (
                        SELECT jsonb_agg(jsonb_build_object('user_id', u2.id, 'full_name', u2.full_name, 'email', u2.email, 'avatar_url', u2.avatar_url))
                        FROM public.platform_users u2
                        WHERE u2.id = ANY(w.assignee_ids)
                          AND u2.deleted_at IS NULL
                          AND (p_is_root = TRUE OR u2.partner_id = p_partner_id)
                    )
                    WHEN w.assignee_id IS NOT NULL AND ua.id IS NOT NULL AND (p_is_root = TRUE OR ua.partner_id = p_partner_id) THEN
                        jsonb_build_array(jsonb_build_object('user_id', ua.id, 'full_name', ua.full_name, 'email', ua.email, 'avatar_url', ua.avatar_url))
                    ELSE '[]'::jsonb
                END, '[]'::jsonb),
            'comment_count', (SELECT COUNT(*) FROM public.platform_work_comments cm WHERE cm.work_item_id = w.id),
            'checklist_total', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id),
            'checklist_completed', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id AND ch.is_completed),
            'labels', COALESCE(to_jsonb(w.tags), '[]'::jsonb),
            'created_at', w.created_at,
            'updated_at', w.updated_at
        ) AS row_obj
        FROM public.platform_work_items w
        LEFT JOIN public.platform_work_boards b ON b.id = w.board_id
        LEFT JOIN public.platform_work_teams t ON t.id = w.team_id
        LEFT JOIN public.platform_users ua ON ua.id = w.assignee_id
        LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
        WHERE w.deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
          AND (NULLIF(TRIM(p_search), '') IS NULL
               OR w.title ILIKE '%' || p_search || '%'
               OR w.item_code ILIKE '%' || p_search || '%'
               OR EXISTS (SELECT 1 FROM unnest(w.tags) tg WHERE tg ILIKE '%' || p_search || '%'))
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
          AND (NULLIF(TRIM(p_work_type), '') IS NULL OR LOWER(p_work_type) = 'all' OR LOWER(w.item_type) = LOWER(p_work_type))
          AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
        ORDER BY w.rank ASC, w.updated_at DESC
        LIMIT GREATEST(COALESCE(p_limit, 100), 1) OFFSET GREATEST(COALESCE(p_offset, 0), 0)
    ) sub;

    RETURN jsonb_build_object('success', TRUE, 'items', v_items, 'total', v_total);
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_update_work_item_azure(p_institute_id uuid, p_item_id uuid, p_actor_id uuid DEFAULT NULL::uuid, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_old RECORD;
    v_actor_name VARCHAR := 'System';
    v_title VARCHAR;
    v_desc TEXT;
    v_status VARCHAR;
    v_priority VARCHAR;
    v_category VARCHAR;
    v_work_type VARCHAR;
    v_board_id UUID;
    v_sprint_id UUID;
    v_parent_id UUID;
    v_class_id UUID;
    v_section_id UUID;
    v_subject_id UUID;
    v_assignment_mode VARCHAR;
    v_target_role VARCHAR;
    v_is_class_wide BOOLEAN;
    v_max_marks NUMERIC;
    v_academic_session TEXT;
    v_counts_toward_result BOOLEAN;
    v_xp_reward INT;
    v_story_points NUMERIC;
    v_estimated_hours NUMERIC;
    v_remaining_hours NUMERIC;
    v_actual_hours NUMERIC;
    v_progress INT;
    v_due_date DATE;
    v_start_date DATE;
    v_assignee_id TEXT;
    v_label_str TEXT;
    v_assignee_names TEXT;
    v_team_id UUID;
    v_team_name VARCHAR;
    v_team_updated BOOLEAN := FALSE;
BEGIN
    SELECT * INTO v_old FROM public.work_items WHERE id = p_item_id AND institute_id = p_institute_id;
    IF v_old.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found');
    END IF;

    IF p_actor_id IS NOT NULL THEN
        SELECT full_name INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;
        v_actor_name := COALESCE(v_actor_name, 'System');
    END IF;

    v_title := COALESCE(NULLIF(BTRIM(p_payload->>'title'), ''), v_old.title);
    v_desc := CASE WHEN p_payload ? 'description' THEN COALESCE(p_payload->>'description', '') ELSE v_old.description END;
    v_status := UPPER(COALESCE(NULLIF(p_payload->>'status', ''), v_old.status));
    v_priority := UPPER(COALESCE(NULLIF(p_payload->>'priority', ''), v_old.priority));
    v_category := COALESCE(NULLIF(p_payload->>'category', ''), v_old.category);
    v_work_type := UPPER(COALESCE(NULLIF(p_payload->>'work_type', ''), v_old.work_type));

    v_board_id := CASE WHEN p_payload ? 'board_id' THEN COALESCE(NULLIF(p_payload->>'board_id', '')::UUID, v_old.board_id) ELSE v_old.board_id END;
    v_sprint_id := CASE WHEN p_payload ? 'sprint_id' THEN NULLIF(p_payload->>'sprint_id', '')::UUID ELSE v_old.sprint_id END;
    v_parent_id := CASE WHEN p_payload ? 'parent_id' THEN NULLIF(p_payload->>'parent_id', '')::UUID ELSE v_old.parent_id END;

    v_assignment_mode := COALESCE(NULLIF(BTRIM(p_payload->>'assignment_mode'), ''), v_old.assignment_mode, 'INDIVIDUAL');
    v_target_role := CASE WHEN p_payload ? 'target_role' THEN NULLIF(BTRIM(p_payload->>'target_role'), '') ELSE v_old.target_role END;

    IF p_payload ? 'class_id' THEN
        v_class_id := NULLIF(BTRIM(p_payload->>'class_id'), '')::UUID;
    ELSIF p_payload ? 'class_name' AND NULLIF(BTRIM(p_payload->>'class_name'), '') IS NOT NULL THEN
        SELECT id INTO v_class_id FROM public.academic_classes
        WHERE institute_id = p_institute_id AND LOWER(name) = LOWER(BTRIM(p_payload->>'class_name')) AND deleted_at IS NULL LIMIT 1;
    ELSE
        v_class_id := v_old.class_id;
    END IF;

    IF p_payload ? 'section_id' THEN
        v_section_id := NULLIF(BTRIM(p_payload->>'section_id'), '')::UUID;
    ELSIF p_payload ? 'section_name' AND NULLIF(BTRIM(p_payload->>'section_name'), '') IS NOT NULL THEN
        SELECT id INTO v_section_id FROM public.academic_sections
        WHERE institute_id = p_institute_id AND (v_class_id IS NULL OR class_id = v_class_id)
          AND LOWER(name) = LOWER(BTRIM(p_payload->>'section_name')) AND deleted_at IS NULL LIMIT 1;
    ELSE
        v_section_id := v_old.section_id;
    END IF;

    IF p_payload ? 'subject_id' THEN
        v_subject_id := NULLIF(BTRIM(p_payload->>'subject_id'), '')::UUID;
    ELSIF p_payload ? 'subject_name' AND NULLIF(BTRIM(p_payload->>'subject_name'), '') IS NOT NULL THEN
        SELECT id INTO v_subject_id FROM public.academic_subjects
        WHERE institute_id = p_institute_id AND LOWER(name) = LOWER(BTRIM(p_payload->>'subject_name')) AND deleted_at IS NULL LIMIT 1;
    ELSE
        v_subject_id := v_old.subject_id;
    END IF;

    v_due_date := CASE WHEN p_payload ? 'due_date' THEN NULLIF(p_payload->>'due_date', '')::DATE ELSE v_old.due_date END;
    v_start_date := CASE WHEN p_payload ? 'start_date' THEN NULLIF(p_payload->>'start_date', '')::DATE ELSE v_old.start_date END;
    v_is_class_wide := COALESCE((p_payload->>'is_class_wide')::BOOLEAN, v_assignment_mode = 'CLASS_SECTION', v_old.is_class_wide, FALSE);
    v_max_marks := COALESCE((p_payload->>'max_marks')::NUMERIC, v_old.max_marks, 0);
    v_academic_session := public.fn_ra_resolve_fy_from_dates(v_start_date, v_due_date, COALESCE(NULLIF(BTRIM(p_payload->>'academic_session'), ''), v_old.academic_session));
    v_counts_toward_result := COALESCE((p_payload->>'counts_toward_result')::BOOLEAN, v_old.counts_toward_result, TRUE);
    v_xp_reward := GREATEST(0, COALESCE(v_old.xp_reward, 0)); -- Create-only: XP cannot be changed after creation

    IF p_payload ? 'team_name' OR p_payload ? 'team_id' THEN
        IF p_payload ? 'team_id' AND NULLIF(p_payload->>'team_id', '') IS NOT NULL THEN
            v_team_id := (p_payload->>'team_id')::UUID;
            SELECT name INTO v_team_name FROM public.work_teams WHERE id = v_team_id LIMIT 1;
        ELSIF p_payload ? 'team_name' THEN
            IF UPPER(BTRIM(p_payload->>'team_name')) IN ('NONE', 'NULL', 'UNASSIGN', 'UNASSIGNED', 'ALL', 'NO TEAM', '') THEN
                v_team_id := NULL;
                v_team_name := NULL;
            ELSE
                SELECT id, name INTO v_team_id, v_team_name
                FROM public.work_teams
                WHERE institute_id = p_institute_id AND LOWER(name) = LOWER(BTRIM(p_payload->>'team_name'))
                LIMIT 1;
                IF v_team_name IS NULL THEN v_team_name := BTRIM(p_payload->>'team_name'); END IF;
            END IF;
        END IF;
        v_team_updated := TRUE;
    END IF;

    v_story_points := COALESCE((p_payload->>'story_points')::NUMERIC, v_old.story_points, 0);
    v_estimated_hours := COALESCE((p_payload->>'estimated_hours')::NUMERIC, v_old.estimated_hours, 0);
    v_remaining_hours := COALESCE((p_payload->>'remaining_hours')::NUMERIC, v_old.remaining_hours, 0);
    v_actual_hours := COALESCE((p_payload->>'actual_hours')::NUMERIC, (p_payload->>'completed_hours')::NUMERIC, v_old.actual_hours, 0);

    IF v_status IN ('COMPLETED', 'RESOLVED') THEN
        v_progress := 100;
        v_remaining_hours := 0;
    ELSIF (v_actual_hours + v_remaining_hours) > 0 THEN
        v_progress := ROUND((v_actual_hours / (v_actual_hours + v_remaining_hours)) * 100);
    ELSIF v_estimated_hours > 0 AND v_remaining_hours > 0 THEN
        v_progress := ROUND(((v_estimated_hours - v_remaining_hours) / v_estimated_hours) * 100);
    ELSE
        v_progress := COALESCE((p_payload->>'progress_percentage')::INT, v_old.progress_percentage, 0);
    END IF;
    v_progress := LEAST(GREATEST(v_progress, 0), 100);

    UPDATE public.work_items
    SET title = v_title,
        description = v_desc,
        status = v_status,
        priority = v_priority,
        category = v_category,
        work_type = v_work_type,
        board_id = v_board_id,
        sprint_id = v_sprint_id,
        parent_id = v_parent_id,
        assignment_mode = v_assignment_mode,
        target_role = v_target_role,
        class_id = v_class_id,
        section_id = v_section_id,
        subject_id = v_subject_id,
        is_class_wide = v_is_class_wide,
        max_marks = v_max_marks,
        academic_session = v_academic_session,
        term_code = NULL,
        counts_toward_result = v_counts_toward_result,
        xp_reward = v_xp_reward,
        team_id = CASE WHEN v_team_updated THEN v_team_id ELSE v_old.team_id END,
        team_name = CASE WHEN v_team_updated THEN v_team_name ELSE v_old.team_name END,
        story_points = v_story_points,
        estimated_hours = v_estimated_hours,
        remaining_hours = v_remaining_hours,
        actual_hours = v_actual_hours,
        progress_percentage = v_progress,
        due_date = v_due_date,
        start_date = v_start_date,
        updated_at = NOW(),
        updated_by = p_actor_id
    WHERE id = p_item_id;

    IF UPPER(v_old.status) != v_status THEN
        INSERT INTO public.work_item_activity_logs (work_item_id, institute_id, actor_id, action_type, field_name, old_value, new_value, message)
        VALUES (p_item_id, p_institute_id, p_actor_id, 'STATUS_CHANGE', 'status', v_old.status, v_status, v_actor_name || ' changed status from ' || v_old.status || ' to ' || v_status);
    END IF;

    IF p_payload ? 'assignee_ids' AND jsonb_typeof(p_payload->'assignee_ids') = 'array' THEN
        DELETE FROM public.work_item_assignees WHERE work_item_id = p_item_id;
        FOR v_assignee_id IN SELECT jsonb_array_elements_text(p_payload->'assignee_ids') LOOP
            IF v_assignee_id IS NOT NULL AND BTRIM(v_assignee_id) != '' THEN
                INSERT INTO public.work_item_assignees (id, work_item_id, user_id, role_type)
                VALUES (uuid_generate_v4(), p_item_id, v_assignee_id::UUID, 'PRIMARY') ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
        SELECT STRING_AGG(p.full_name, ', ' ORDER BY a.assigned_at ASC)
        INTO v_assignee_names
        FROM public.work_item_assignees a JOIN public.profiles p ON p.id = a.user_id
        WHERE a.work_item_id = p_item_id;
        INSERT INTO public.work_item_activity_logs (work_item_id, institute_id, actor_id, action_type, field_name, new_value, message)
        VALUES (p_item_id, p_institute_id, p_actor_id, 'ASSIGNEE_CHANGE', 'assignee_ids', COALESCE(v_assignee_names, 'Unassigned'), v_actor_name || ' updated assignees to ' || COALESCE(v_assignee_names, 'Unassigned'));
    END IF;

    IF p_payload ? 'labels' AND jsonb_typeof(p_payload->'labels') = 'array' THEN
        DELETE FROM public.work_item_labels WHERE work_item_id = p_item_id;
        FOR v_label_str IN SELECT jsonb_array_elements_text(p_payload->'labels') LOOP
            IF v_label_str IS NOT NULL AND BTRIM(v_label_str) != '' THEN
                INSERT INTO public.work_item_labels (id, work_item_id, label)
                VALUES (uuid_generate_v4(), p_item_id, BTRIM(v_label_str)) ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
    END IF;

    RETURN public.sp_get_work_item_detail(p_item_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_list_board_kanban(p_institute_id uuid, p_board_id character varying DEFAULT NULL::character varying, p_sprint_id character varying DEFAULT NULL::character varying, p_view character varying DEFAULT 'All'::character varying, p_group_by character varying DEFAULT 'Status'::character varying, p_search character varying DEFAULT NULL::character varying, p_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$

DECLARE

    v_is_restricted BOOLEAN := public.fn_is_work_restricted_user(p_institute_id, p_user_id);

    v_board_id UUID := NULL;

    v_sprint_id UUID := NULL;

    v_is_backlog_only BOOLEAN := FALSE;

    v_columns JSONB;

    v_group VARCHAR := COALESCE(p_group_by, 'Status');

    v_clean_board VARCHAR := TRIM(COALESCE(p_board_id, ''));

BEGIN

    -- Resolve Board ID (by UUID, code, or name)

    IF v_clean_board != '' AND LOWER(v_clean_board) NOT IN ('all', 'none', '*', 'all boards') THEN

        BEGIN

            v_board_id := v_clean_board::UUID;

        EXCEPTION WHEN OTHERS THEN

            IF v_clean_board ILIKE '%Institute%' OR LOWER(v_clean_board) IN ('default', 'iwb') THEN

                SELECT id INTO v_board_id FROM public.work_boards

                WHERE institute_id = p_institute_id AND (name ILIKE '%Institute%' OR code = 'IWB') LIMIT 1;

                IF v_board_id IS NULL THEN

                    v_board_id := '31dacd93-15ee-4eed-8994-56973fd81245'::UUID;

                END IF;

            ELSIF v_clean_board ILIKE '%Academic%' OR LOWER(v_clean_board) IN ('academic', 'acb') THEN

                SELECT id INTO v_board_id FROM public.work_boards

                WHERE institute_id = p_institute_id AND (name ILIKE '%Academic%' OR code = 'ACB') LIMIT 1;

                IF v_board_id IS NULL THEN

                    v_board_id := 'a1111111-2222-3333-4444-555555555551'::UUID;

                END IF;

            ELSIF v_clean_board ILIKE '%IT%' OR v_clean_board ILIKE '%Infra%' OR LOWER(v_clean_board) IN ('itb', 'infra') THEN

                SELECT id INTO v_board_id FROM public.work_boards

                WHERE institute_id = p_institute_id AND (name ILIKE '%IT%' OR code = 'ITB') LIMIT 1;

                IF v_board_id IS NULL THEN

                    v_board_id := 'a1111111-2222-3333-4444-555555555552'::UUID;

                END IF;

            ELSE

                SELECT id INTO v_board_id FROM public.work_boards

                WHERE institute_id = p_institute_id AND name ILIKE '%' || v_clean_board || '%' LIMIT 1;

            END IF;

        END;

    END IF;



    -- Resolve Sprint ID

    IF p_sprint_id IS NOT NULL AND p_sprint_id != '' THEN

        IF p_sprint_id ILIKE '%Backlog%' THEN

            v_is_backlog_only := TRUE;

        ELSIF p_sprint_id ILIKE '%Current%' OR p_sprint_id ILIKE '%Sprint 8%' THEN

            SELECT id INTO v_sprint_id FROM public.work_sprints

            WHERE institute_id = p_institute_id AND (status = 'ACTIVE' OR name ILIKE '%Sprint 8%') LIMIT 1;

        ELSIF p_sprint_id ILIKE '%Sprint 9%' THEN

            SELECT id INTO v_sprint_id FROM public.work_sprints

            WHERE institute_id = p_institute_id AND name ILIKE '%Sprint 9%' LIMIT 1;

        ELSIF p_sprint_id ILIKE '%Sprint 10%' THEN

            SELECT id INTO v_sprint_id FROM public.work_sprints

            WHERE institute_id = p_institute_id AND name ILIKE '%Sprint 10%' LIMIT 1;

        ELSIF LOWER(p_sprint_id) NOT IN ('all', 'all sprints') THEN

            BEGIN

                v_sprint_id := p_sprint_id::UUID;

            EXCEPTION WHEN OTHERS THEN

                v_sprint_id := NULL;

            END;

        END IF;

    END IF;



    -- Fetch Raw Items with pre-aggregated assignees & rich attributes

    WITH item_assignees AS (

        SELECT

            wia.work_item_id,

            jsonb_agg(

                jsonb_build_object(

                    'user_id', p.id,

                    'full_name', p.full_name,

                    'role', p.role,

                    'avatar_url', p.avatar_url,

                    'department', p.department

                ) ORDER BY wia.assigned_at ASC

            ) AS assignees_list

        FROM public.work_item_assignees wia

        JOIN public.profiles p ON p.id = wia.user_id

        GROUP BY wia.work_item_id

    ),

    raw_items AS (

        SELECT

            w.id,

            w.item_number,

            w.title,

            w.description,

            w.work_type,

            w.priority,

            w.status,

            w.category,

            w.board_id,

            wb.name AS board_name,

            w.team_id,

            COALESCE(w.team_name, wt.name, 'Digital Campus Team') AS team_name,

            w.class_id,

            w.section_id,

            w.target_role,

            w.assignment_mode,

            COALESCE(w.progress_percentage, 0) AS progress_percentage,
            COALESCE(w.xp_reward, 0) AS xp_reward,
            COALESCE(w.xp_disbursed, FALSE) AS xp_disbursed,
            COALESCE(w.xp_disbursed_total, 0) AS xp_disbursed_total,
            COALESCE(w.xp_disbursed_per_member, 0) AS xp_disbursed_per_member,
            COALESCE(w.xp_disbursed_count, 0) AS xp_disbursed_count,

            COALESCE(w.rank, 1000.0) AS rank,

            to_char(w.due_date, 'Mon DD') AS due_date_str,

            to_char(w.completed_at, 'Mon DD') AS completed_date_str,

            to_char(w.start_date, 'YYYY-MM-DD') AS start_date,

            to_char(w.due_date, 'YYYY-MM-DD') AS due_date,

            (w.due_date IS NOT NULL AND (w.due_date::DATE < (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE) AND UPPER(w.status) NOT IN ('COMPLETED', 'RESOLVED', 'CLOSED', 'DONE')) AS is_overdue,

            COALESCE(ia.assignees_list, '[]'::jsonb) AS assignees,

            (SELECT COUNT(*) FROM public.work_item_comments c WHERE c.work_item_id = w.id) AS comments_count,

            (SELECT COUNT(*) FROM public.work_item_attachments at WHERE at.work_item_id = w.id) AS attachments_count,

            (SELECT COUNT(*) FROM public.work_item_checklists cl WHERE cl.work_item_id = w.id) AS checklists_count,

            (SELECT COUNT(*) FROM public.work_item_checklists cl WHERE cl.work_item_id = w.id AND cl.is_completed = TRUE) AS checklists_completed_count

        FROM public.work_items w

        LEFT JOIN public.work_boards wb ON wb.id = w.board_id

        LEFT JOIN public.work_teams wt ON wt.id = w.team_id

        LEFT JOIN item_assignees ia ON ia.work_item_id = w.id

        WHERE w.institute_id = p_institute_id

          AND w.is_archived = FALSE

          AND w.deleted_at IS NULL

          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))

          AND (v_board_id IS NULL OR w.board_id = v_board_id)

          AND (

            (v_is_backlog_only = TRUE AND w.sprint_id IS NULL)

            OR (v_is_backlog_only = FALSE AND (v_sprint_id IS NULL OR w.sprint_id = v_sprint_id))

          )

          AND (

            p_search IS NULL OR p_search = '' OR

            w.title ILIKE '%' || p_search || '%' OR

            w.item_number ILIKE '%' || p_search || '%' OR

            w.category ILIKE '%' || p_search || '%' OR

            w.description ILIKE '%' || p_search || '%'

          )

          AND (

            p_view IS NULL OR p_view = 'All' OR p_view = 'All Work Items' OR

            (p_view = 'Task & Story' AND UPPER(w.work_type) IN ('TASK', 'STORY', 'BUG', 'ISSUE')) OR

            ((p_view ILIKE '%Bug%' OR p_view ILIKE '%Issue%') AND UPPER(w.work_type) IN ('BUG', 'ISSUE')) OR

            (p_view = 'My Tasks Only' AND (

                p_user_id IS NULL OR w.reporter_id = p_user_id OR

                EXISTS (SELECT 1 FROM public.work_item_assignees wia WHERE wia.work_item_id = w.id AND wia.user_id = p_user_id)

            ))

          )

        ORDER BY w.rank ASC, w.created_at DESC

    ),

    columns_data AS (

        SELECT

            col.status_key,

            col.display_name,

            col.color_hex,

            col.sort_order,

            COALESCE(

                jsonb_agg(

                    jsonb_build_object(

                        'id', i.id,

                        'item_number', i.item_number,

                        'title', i.title,

                        'description', i.description,

                        'work_type', i.work_type,

                        'priority', i.priority,

                        'status', i.status,

                        'category', i.category,

                        'board_id', i.board_id,

                        'board_name', i.board_name,

                        'team_id', i.team_id,

                        'team_name', i.team_name,

                        'class_id', i.class_id,

                        'section_id', i.section_id,

                        'target_role', i.target_role,

                        'assignment_mode', i.assignment_mode,

                        'progress_percentage', i.progress_percentage,
                        'xp_reward', i.xp_reward,
                        'xp_disbursed', i.xp_disbursed,
                        'xp_disbursed_total', i.xp_disbursed_total,
                        'xp_disbursed_per_member', i.xp_disbursed_per_member,
                        'xp_disbursed_count', i.xp_disbursed_count,

                        'rank', i.rank,

                        'due_date_str', i.due_date_str,

                        'completed_date_str', i.completed_date_str,

                        'start_date', i.start_date,

                        'due_date', i.due_date,

                        'is_overdue', i.is_overdue,

                        'assignees', i.assignees,

                        'comments_count', i.comments_count,

                        'attachments_count', i.attachments_count,

                        'checklists_count', i.checklists_count,

                        'checklists_completed_count', i.checklists_completed_count

                    )

                ) FILTER (WHERE i.id IS NOT NULL),

                '[]'::jsonb

            ) AS items

        FROM (

            SELECT status_key, display_name, color_hex, sort_order

            FROM (

                -- 1. Status Grouping (Default)

                SELECT 'NEW' AS status_key, 'New' AS display_name, '#64748B' AS color_hex, 1 AS sort_order WHERE v_group ILIKE '%Status%'

                UNION ALL SELECT 'ACTIVE', 'Active', '#3B82F6', 2 WHERE v_group ILIKE '%Status%'

                UNION ALL SELECT 'RESOLVED', 'Resolved', '#10B981', 3 WHERE v_group ILIKE '%Status%'

                UNION ALL SELECT 'COMPLETED', 'Completed', '#8B5CF6', 4 WHERE v_group ILIKE '%Status%'



                -- 2. Work Type Grouping

                UNION ALL SELECT 'STORY', 'Story', '#8B5CF6', 1 WHERE v_group ILIKE '%Type%'

                UNION ALL SELECT 'TASK', 'Task', '#3B82F6', 2 WHERE v_group ILIKE '%Type%'

                UNION ALL SELECT 'BUG', 'Bug', '#EF4444', 3 WHERE v_group ILIKE '%Type%'

                UNION ALL SELECT 'EPIC', 'Epic', '#EC4899', 4 WHERE v_group ILIKE '%Type%'



                -- 3. Priority Grouping

                UNION ALL SELECT 'CRITICAL', 'Critical / Urgent', '#EF4444', 1 WHERE v_group ILIKE '%Priority%'

                UNION ALL SELECT 'HIGH', 'High', '#F59E0B', 2 WHERE v_group ILIKE '%Priority%'

                UNION ALL SELECT 'MEDIUM', 'Medium', '#3B82F6', 3 WHERE v_group ILIKE '%Priority%'

                UNION ALL SELECT 'LOW', 'Low', '#10B981', 4 WHERE v_group ILIKE '%Priority%'

            ) sub_cols

        ) AS col(status_key, display_name, color_hex, sort_order)

        LEFT JOIN raw_items i ON (

            CASE 

                WHEN v_group ILIKE '%Type%' THEN

                    UPPER(i.work_type) = col.status_key

                WHEN v_group ILIKE '%Priority%' THEN

                    (col.status_key = 'CRITICAL' AND UPPER(i.priority) IN ('CRITICAL', 'URGENT')) OR

                    (col.status_key = 'HIGH' AND UPPER(i.priority) = 'HIGH') OR

                    (col.status_key = 'MEDIUM' AND UPPER(i.priority) = 'MEDIUM') OR

                    (col.status_key = 'LOW' AND UPPER(i.priority) = 'LOW')

                ELSE

                    (col.status_key = 'NEW' AND UPPER(i.status) = 'NEW') OR

                    (col.status_key = 'ACTIVE' AND UPPER(i.status) IN ('ACTIVE', 'IN_PROGRESS', 'IN PROGRESS')) OR

                    (col.status_key = 'RESOLVED' AND UPPER(i.status) = 'RESOLVED') OR

                    (col.status_key = 'COMPLETED' AND UPPER(i.status) = 'COMPLETED')

            END

        )

        GROUP BY col.status_key, col.display_name, col.color_hex, col.sort_order

        ORDER BY col.sort_order ASC

    )

    SELECT jsonb_agg(

        jsonb_build_object(

            'status_key', status_key,

            'name', display_name,

            'color', color_hex,

            'count', jsonb_array_length(items),

            'items', items

        )

    ) INTO v_columns FROM columns_data;



    RETURN jsonb_build_object(

        'board_id', COALESCE(v_board_id::TEXT, 'default'),

        'group_by', v_group,

        'columns', COALESCE(v_columns, '[]'::jsonb)

    );

END;

$function$;

CREATE OR REPLACE FUNCTION public.sp_list_board_kanban(p_institute_id uuid, p_board_id uuid DEFAULT NULL::uuid, p_sprint_id uuid DEFAULT NULL::uuid, p_view character varying DEFAULT 'All'::character varying, p_group_by character varying DEFAULT 'Status'::character varying, p_search character varying DEFAULT NULL::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_board_id UUID := p_board_id;
    v_columns JSONB;
BEGIN
    IF v_board_id IS NULL THEN
        SELECT id INTO v_board_id FROM public.work_boards
        WHERE institute_id = p_institute_id AND is_active = TRUE
        ORDER BY created_at ASC LIMIT 1;
    END IF;

    WITH item_assignees AS (
        SELECT
            wia.work_item_id,
            jsonb_agg(
                jsonb_build_object(
                    'user_id', p.id,
                    'full_name', p.full_name,
                    'role', p.role,
                    'avatar_url', p.avatar_url
                ) ORDER BY wia.assigned_at ASC
            ) AS assignees_list
        FROM public.work_item_assignees wia
        JOIN public.profiles p ON p.id = wia.user_id
        GROUP BY wia.work_item_id
    ),
    raw_items AS (
        SELECT
            w.id,
            w.item_number,
            w.title,
            w.description,
            w.work_type,
            w.priority,
            w.status,
            w.category,
            COALESCE(w.progress_percentage, 0) AS progress_percentage,
            COALESCE(w.rank, 1000.0) AS rank,
            to_char(w.due_date, 'Mon DD') AS due_date_str,
            to_char(w.completed_at, 'Mon DD') AS completed_date_str,
            to_char(w.start_date, 'YYYY-MM-DD') AS start_date,
            to_char(w.due_date, 'YYYY-MM-DD') AS due_date,
            (w.due_date IS NOT NULL AND (w.due_date::DATE < (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE) AND UPPER(w.status) NOT IN ('COMPLETED', 'RESOLVED', 'CLOSED', 'DONE')) AS is_overdue,
            COALESCE(ia.assignees_list, '[]'::jsonb) AS assignees,
            (SELECT COUNT(*) FROM public.work_item_comments c WHERE c.work_item_id = w.id) AS comments_count,
            (SELECT COUNT(*) FROM public.work_item_attachments at WHERE at.work_item_id = w.id) AS attachments_count,
            (SELECT COUNT(*) FROM public.work_item_checklists cl WHERE cl.work_item_id = w.id) AS checklists_count,
            (SELECT COUNT(*) FROM public.work_item_checklists cl WHERE cl.work_item_id = w.id AND cl.is_completed = TRUE) AS checklists_completed_count
        FROM public.work_items w
        LEFT JOIN item_assignees ia ON ia.work_item_id = w.id
        WHERE w.institute_id = p_institute_id
          AND w.is_archived = FALSE
          AND w.work_type != 'EPIC'
          AND (v_board_id IS NULL OR w.board_id = v_board_id)
          AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
          AND (
            p_search IS NULL OR p_search = '' OR
            w.title ILIKE '%' || p_search || '%' OR
            w.item_number ILIKE '%' || p_search || '%' OR
            w.category ILIKE '%' || p_search || '%'
          )
          AND (
            p_view IS NULL OR p_view = 'All' OR p_view = 'All Work Items' OR
            (p_view = 'Task & Story' AND UPPER(w.work_type) IN ('TASK', 'STORY', 'BUG', 'ISSUE')) OR
            (p_view = 'Bugs Only' AND UPPER(w.work_type) = 'BUG')
          )
        ORDER BY w.rank ASC, w.created_at DESC
    ),
    columns_data AS (
        SELECT
            col.status_key,
            col.display_name,
            col.color_hex,
            col.sort_order,
            COALESCE(
                jsonb_agg(
                    jsonb_build_object(
                        'id', i.id,
                        'item_number', i.item_number,
                        'title', i.title,
                        'description', i.description,
                        'work_type', i.work_type,
                        'priority', i.priority,
                        'status', i.status,
                        'category', i.category,
                        'progress_percentage', i.progress_percentage,
                        'rank', i.rank,
                        'due_date_str', i.due_date_str,
                        'completed_date_str', i.completed_date_str,
                        'start_date', i.start_date,
                        'due_date', i.due_date,
                        'is_overdue', i.is_overdue,
                        'assignees', i.assignees,
                        'comments_count', i.comments_count,
                        'attachments_count', i.attachments_count,
                        'checklists_count', i.checklists_count,
                        'checklists_completed_count', i.checklists_completed_count
                    )
                ) FILTER (WHERE i.id IS NOT NULL),
                '[]'::jsonb
            ) AS items
        FROM (
            VALUES
                ('NEW', 'New', '#64748B', 1),
                ('ACTIVE', 'Active', '#3B82F6', 2),
                ('RESOLVED', 'Resolved', '#10B981', 3),
                ('COMPLETED', 'Completed', '#8B5CF6', 4)
        ) AS col(status_key, display_name, color_hex, sort_order)
        LEFT JOIN raw_items i ON (
            (col.status_key = 'NEW' AND UPPER(i.status) = 'NEW') OR
            (col.status_key = 'ACTIVE' AND UPPER(i.status) IN ('ACTIVE', 'IN_PROGRESS')) OR
            (col.status_key = 'RESOLVED' AND UPPER(i.status) = 'RESOLVED') OR
            (col.status_key = 'COMPLETED' AND UPPER(i.status) = 'COMPLETED')
        )
        GROUP BY col.status_key, col.display_name, col.color_hex, col.sort_order
        ORDER BY col.sort_order ASC
    )
    SELECT jsonb_agg(
        jsonb_build_object(
            'status_key', status_key,
            'name', display_name,
            'color', color_hex,
            'count', jsonb_array_length(items),
            'items', items
        )
    ) INTO v_columns FROM columns_data;

    RETURN jsonb_build_object(
        'board_id', v_board_id,
        'columns', v_columns
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_list_work_items_paged(p_institute_id uuid, p_board_id uuid DEFAULT NULL::uuid, p_sprint_id uuid DEFAULT NULL::uuid, p_type character varying DEFAULT 'All'::character varying, p_status character varying DEFAULT 'All'::character varying, p_assignee_id uuid DEFAULT NULL::uuid, p_priority character varying DEFAULT 'All'::character varying, p_search character varying DEFAULT NULL::character varying, p_sort_col character varying DEFAULT 'created_at'::character varying, p_sort_dir character varying DEFAULT 'DESC'::character varying, p_page integer DEFAULT 1, p_page_size integer DEFAULT 100, p_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$

DECLARE

    v_total_count INT;

    v_kpis JSONB;

    v_items JSONB;

    v_offset INT := GREATEST(0, (COALESCE(p_page, 1) - 1) * COALESCE(p_page_size, 100));

    v_clean_type VARCHAR := NULLIF(TRIM(COALESCE(p_type, '')), '');

    v_clean_status VARCHAR := NULLIF(TRIM(COALESCE(p_status, '')), '');

    v_clean_priority VARCHAR := NULLIF(TRIM(COALESCE(p_priority, '')), '');

    v_clean_search VARCHAR := NULLIF(TRIM(COALESCE(p_search, '')), '');

    v_is_restricted BOOLEAN := public.fn_is_work_restricted_user(p_institute_id, p_user_id);

BEGIN

    SELECT COUNT(*) INTO v_total_count

    FROM public.work_items w

    WHERE w.institute_id = p_institute_id

      AND w.is_archived = FALSE

      AND w.deleted_at IS NULL

      AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))

      AND (p_board_id IS NULL OR w.board_id = p_board_id)

      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)

      AND (v_clean_type IS NULL OR LOWER(v_clean_type) = 'all' OR UPPER(w.work_type) = UPPER(v_clean_type))

      AND (

          v_clean_status IS NULL OR LOWER(v_clean_status) = 'all'

          OR (UPPER(v_clean_status) = 'NEW' AND UPPER(w.status) IN ('NEW', 'OPEN', 'PLANNED', 'NOT STARTED', 'NOT_STARTED', 'TODO'))

          OR (UPPER(v_clean_status) IN ('ACTIVE', 'IN_PROGRESS', 'IN PROGRESS') AND UPPER(w.status) IN ('ACTIVE', 'IN_PROGRESS', 'IN PROGRESS', 'DOING', 'CRITICAL'))

          OR (UPPER(v_clean_status) = 'RESOLVED' AND UPPER(w.status) IN ('RESOLVED', 'TESTING', 'QA', 'CODE REVIEW'))

          OR (UPPER(v_clean_status) = 'COMPLETED' AND UPPER(w.status) IN ('COMPLETED', 'CLOSED', 'DONE'))

          OR UPPER(w.status) = UPPER(v_clean_status)

      )

      AND (v_clean_priority IS NULL OR LOWER(v_clean_priority) = 'all' OR UPPER(w.priority) = UPPER(v_clean_priority))

      AND (p_assignee_id IS NULL OR EXISTS (

          SELECT 1 FROM public.work_item_assignees a WHERE a.work_item_id = w.id AND a.user_id = p_assignee_id

      ))

      AND (v_clean_search IS NULL OR (w.title ILIKE '%' || v_clean_search || '%' OR w.item_number ILIKE '%' || v_clean_search || '%'));



    SELECT jsonb_build_object(

        'total', COUNT(*),

        'new_count', COUNT(*) FILTER (WHERE UPPER(w.status) IN ('NEW', 'OPEN', 'PLANNED', 'NOT STARTED', 'NOT_STARTED', 'TODO')),

        'in_progress', COUNT(*) FILTER (WHERE UPPER(w.status) IN ('ACTIVE', 'IN_PROGRESS', 'IN PROGRESS', 'DOING', 'CRITICAL', 'RESOLVED', 'TESTING', 'QA', 'CODE REVIEW')),

        'completed', COUNT(*) FILTER (WHERE UPPER(w.status) IN ('COMPLETED', 'CLOSED', 'DONE')),

        'overdue', COUNT(*) FILTER (WHERE w.due_date IS NOT NULL AND (w.due_date::DATE < (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE) AND UPPER(w.status) NOT IN ('COMPLETED', 'RESOLVED', 'CLOSED', 'DONE'))

    ) INTO v_kpis

    FROM public.work_items w

    WHERE w.institute_id = p_institute_id

      AND w.is_archived = FALSE

      AND w.deleted_at IS NULL

      AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))

      AND (p_board_id IS NULL OR w.board_id = p_board_id)

      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id);



    SELECT COALESCE(jsonb_agg(sub.item_obj), '[]'::jsonb) INTO v_items

    FROM (

        SELECT (jsonb_build_object(

            'id', w.id,

            'item_number', w.item_number,

            'title', w.title,

            'description', w.description,

            'work_type', w.work_type,

            'priority', w.priority,

            'status', w.status,

            'category', w.category,

            'board_id', w.board_id,

            'board_name', b.name,

            'team_id', w.team_id,

            'team_name', COALESCE(w.team_name, wt.name, 'Digital Campus Team'),

            'sprint_id', w.sprint_id,

            'sprint_name', s.name,

            'parent_id', w.parent_id,

            'parent_number', p.item_number,

            'parent_title', p.title,

            'parent_type', p.work_type,

            'story_points', w.story_points,

            'estimated_hours', w.estimated_hours,

            'actual_hours', w.actual_hours,

            'remaining_hours', w.remaining_hours,

            'progress_percentage', w.progress_percentage,

            'start_date', w.start_date,

            'due_date', w.due_date,

            'is_overdue', (w.due_date IS NOT NULL AND (w.due_date::DATE < (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE) AND UPPER(w.status) NOT IN ('COMPLETED', 'RESOLVED', 'CLOSED', 'DONE'))

        ) || jsonb_build_object(

            'class_id', w.class_id,

            'section_id', w.section_id,

            'subject_id', w.subject_id,

            'subject_name', COALESCE(asub.name, sub2.name),

            'max_marks', COALESCE(w.max_marks, 0),

            'academic_session', COALESCE(w.academic_session, '2026-27'),

            'term_code', w.term_code,

            'counts_toward_result', COALESCE(w.counts_toward_result, TRUE),

            'xp_reward', COALESCE(w.xp_reward, 0),
            'xp_disbursed', COALESCE(w.xp_disbursed, FALSE),
            'xp_disbursed_total', COALESCE(w.xp_disbursed_total, 0),
            'xp_disbursed_per_member', COALESCE(w.xp_disbursed_per_member, 0),
            'xp_disbursed_count', COALESCE(w.xp_disbursed_count, 0),

            'assignment_mode', COALESCE(w.assignment_mode, 'INDIVIDUAL'),

            'target_role', w.target_role,

            'created_at', w.created_at,

            'updated_at', w.updated_at,

            'assignees', COALESCE((

                SELECT jsonb_agg(jsonb_build_object(

                    'user_id', pr.id,

                    'full_name', pr.full_name,

                    'role', pr.role,

                    'avatar_url', pr.avatar_url,

                    'department', pr.department,

                    'role_type', wia.role_type,

                    'class_name', cl.name,

                    'section_name', sec.name,

                    'roll_number', sca.roll_number

                ))

                FROM public.work_item_assignees wia

                JOIN public.profiles pr ON pr.id = wia.user_id

                LEFT JOIN LATERAL (

                    SELECT sca_in.class_id, sca_in.section_id, sca_in.roll_number

                    FROM public.student_class_assignments sca_in

                    WHERE sca_in.student_id = pr.id AND (sca_in.status = 'ACTIVE' OR sca_in.status IS NULL)

                    ORDER BY sca_in.assigned_at DESC NULLS LAST

                    LIMIT 1

                ) sca ON TRUE

                LEFT JOIN public.academic_classes cl ON cl.id = sca.class_id

                LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id

                WHERE wia.work_item_id = w.id

            ), '[]'::jsonb),

            'comments_count', (SELECT COUNT(*) FROM public.work_item_comments c WHERE c.work_item_id = w.id)

        )) AS item_obj

        FROM public.work_items w

        LEFT JOIN public.work_boards b ON b.id = w.board_id

        LEFT JOIN public.work_teams wt ON wt.id = w.team_id

        LEFT JOIN public.work_sprints s ON s.id = w.sprint_id

        LEFT JOIN public.work_items p ON p.id = w.parent_id

        LEFT JOIN public.academic_subjects asub ON asub.id = w.subject_id

        LEFT JOIN public.subjects sub2 ON sub2.id = w.subject_id

        WHERE w.institute_id = p_institute_id

          AND w.is_archived = FALSE

          AND w.deleted_at IS NULL

          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))

          AND (p_board_id IS NULL OR w.board_id = p_board_id)

          AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)

          AND (v_clean_type IS NULL OR LOWER(v_clean_type) = 'all' OR UPPER(w.work_type) = UPPER(v_clean_type))

          AND (

              v_clean_status IS NULL OR LOWER(v_clean_status) = 'all'

              OR (UPPER(v_clean_status) = 'NEW' AND UPPER(w.status) IN ('NEW', 'OPEN', 'PLANNED', 'NOT STARTED', 'NOT_STARTED', 'TODO'))

              OR (UPPER(v_clean_status) IN ('ACTIVE', 'IN_PROGRESS', 'IN PROGRESS') AND UPPER(w.status) IN ('ACTIVE', 'IN_PROGRESS', 'IN PROGRESS', 'DOING', 'CRITICAL'))

              OR (UPPER(v_clean_status) = 'RESOLVED' AND UPPER(w.status) IN ('RESOLVED', 'TESTING', 'QA', 'CODE REVIEW'))

              OR (UPPER(v_clean_status) = 'COMPLETED' AND UPPER(w.status) IN ('COMPLETED', 'CLOSED', 'DONE'))

              OR UPPER(w.status) = UPPER(v_clean_status)

          )

          AND (v_clean_priority IS NULL OR LOWER(v_clean_priority) = 'all' OR UPPER(w.priority) = UPPER(v_clean_priority))

          AND (p_assignee_id IS NULL OR EXISTS (

              SELECT 1 FROM public.work_item_assignees a WHERE a.work_item_id = w.id AND a.user_id = p_assignee_id

          ))

          AND (v_clean_search IS NULL OR (w.title ILIKE '%' || v_clean_search || '%' OR w.item_number ILIKE '%' || v_clean_search || '%'))

        ORDER BY

            CASE WHEN LOWER(p_sort_col) = 'title' AND UPPER(p_sort_dir) = 'ASC' THEN w.title END ASC,

            CASE WHEN LOWER(p_sort_col) = 'title' AND UPPER(p_sort_dir) != 'ASC' THEN w.title END DESC,

            CASE WHEN LOWER(p_sort_col) = 'item_number' AND UPPER(p_sort_dir) = 'ASC' THEN w.item_number END ASC,

            CASE WHEN LOWER(p_sort_col) = 'item_number' AND UPPER(p_sort_dir) != 'ASC' THEN w.item_number END DESC,

            CASE WHEN LOWER(p_sort_col) = 'priority' AND UPPER(p_sort_dir) = 'ASC' THEN w.priority END ASC,

            CASE WHEN LOWER(p_sort_col) = 'priority' AND UPPER(p_sort_dir) != 'ASC' THEN w.priority END DESC,

            CASE WHEN LOWER(p_sort_col) IN ('work_type', 'type') AND UPPER(p_sort_dir) = 'ASC' THEN LOWER(COALESCE(w.work_type, '')) END ASC,

            CASE WHEN LOWER(p_sort_col) IN ('work_type', 'type') AND UPPER(p_sort_dir) != 'ASC' THEN LOWER(COALESCE(w.work_type, '')) END DESC,

            CASE WHEN LOWER(p_sort_col) = 'due_date' AND UPPER(p_sort_dir) = 'ASC' THEN w.due_date END ASC NULLS LAST,

            CASE WHEN LOWER(p_sort_col) = 'due_date' AND UPPER(p_sort_dir) != 'ASC' THEN w.due_date END DESC NULLS LAST,

            CASE WHEN LOWER(p_sort_col) = 'progress' AND UPPER(p_sort_dir) = 'ASC' THEN COALESCE(w.progress_percentage, 0) END ASC,

            CASE WHEN LOWER(p_sort_col) = 'progress' AND UPPER(p_sort_dir) != 'ASC' THEN COALESCE(w.progress_percentage, 0) END DESC,

            CASE WHEN LOWER(p_sort_col) = 'status' AND UPPER(p_sort_dir) = 'ASC' THEN w.status END ASC,

            CASE WHEN LOWER(p_sort_col) = 'status' AND UPPER(p_sort_dir) != 'ASC' THEN w.status END DESC,

            CASE WHEN LOWER(p_sort_col) = 'created_at' AND UPPER(p_sort_dir) = 'ASC' THEN w.created_at END ASC,

            w.created_at DESC, w.id ASC

        LIMIT COALESCE(p_page_size, 100)

        OFFSET v_offset

    ) sub;



    RETURN jsonb_build_object(

        'success', TRUE,

        'total', v_total_count,

        'page', COALESCE(p_page, 1),

        'page_size', COALESCE(p_page_size, 100),

        'kpis', v_kpis,

        'items', v_items

    );

END;

$function$;


CREATE OR REPLACE FUNCTION public.fn_resolve_meeting_actor_profile_id(
    p_user_id UUID,
    p_institute_id UUID DEFAULT NULL::UUID
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_prof_id UUID;
    v_pu RECORD;
    v_inst UUID := p_institute_id;
BEGIN
    IF p_user_id IS NULL THEN
        RETURN NULL;
    END IF;

    IF v_inst IS NOT NULL THEN
        SELECT id INTO v_prof_id
        FROM public.profiles
        WHERE (id = p_user_id OR user_id = p_user_id::TEXT)
          AND institute_id = v_inst
        LIMIT 1;
        IF v_prof_id IS NOT NULL THEN
            RETURN v_prof_id;
        END IF;
    END IF;

    SELECT id INTO v_prof_id
    FROM public.profiles
    WHERE id = p_user_id OR user_id = p_user_id::TEXT
    LIMIT 1;
    IF v_prof_id IS NOT NULL THEN
        RETURN v_prof_id;
    END IF;

    SELECT id, email, full_name, phone, department, designation, is_platform_owner
    INTO v_pu
    FROM public.platform_users
    WHERE id = p_user_id
    LIMIT 1;

    IF v_pu.id IS NOT NULL THEN
        IF COALESCE(TRIM(v_pu.email), '') <> '' THEN
            SELECT id INTO v_prof_id
            FROM public.profiles
            WHERE LOWER(email) = LOWER(TRIM(v_pu.email))
              AND (v_inst IS NULL OR institute_id = v_inst)
            ORDER BY created_at ASC
            LIMIT 1;
            IF v_prof_id IS NOT NULL THEN
                RETURN v_prof_id;
            END IF;
        END IF;

        IF v_inst IS NULL THEN
            SELECT id INTO v_inst FROM public.institutes WHERE deleted_at IS NULL ORDER BY created_at ASC LIMIT 1;
        END IF;

        IF v_inst IS NOT NULL THEN
            INSERT INTO public.profiles (
                id, user_id, institute_id, full_name, email, phone,
                department, designation, role, status
            ) VALUES (
                v_pu.id,
                v_pu.id,
                v_inst,
                COALESCE(NULLIF(TRIM(v_pu.full_name), ''), NULLIF(TRIM(v_pu.email), ''), 'Platform User'),
                NULLIF(TRIM(v_pu.email), ''),
                NULLIF(TRIM(v_pu.phone), ''),
                COALESCE(NULLIF(TRIM(v_pu.department), ''), 'Operations & Strategy'),
                COALESCE(NULLIF(TRIM(v_pu.designation), ''), CASE WHEN v_pu.is_platform_owner THEN 'Platform Owner' ELSE 'Team Member' END),
                CASE WHEN v_pu.is_platform_owner THEN 'super_admin' ELSE 'admin' END,
                'Active'
            )
            ON CONFLICT (id) DO NOTHING
            RETURNING id INTO v_prof_id;
            IF v_prof_id IS NOT NULL THEN
                RETURN v_prof_id;
            END IF;
        END IF;
    END IF;

    RETURN p_user_id;
END;
$$;


CREATE OR REPLACE FUNCTION public.sp_create_whiteboard(p_institute_id uuid, p_session_id uuid, p_user_id uuid, p_title text, p_template_type text DEFAULT 'blank'::text, p_collaboration_enabled boolean DEFAULT true, p_description text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_wb_id UUID := gen_random_uuid();
    v_page_id UUID := gen_random_uuid();
    v_snap_id UUID := gen_random_uuid();
    v_bg_type TEXT := 'plain';
    v_page_title TEXT := 'Page 1';
    v_user_name TEXT;
    v_norm_template TEXT := LOWER(TRIM(COALESCE(p_template_type, 'blank')));
    v_page_objects JSONB := '[]'::jsonb;
    v_actor_id UUID;
BEGIN
    v_actor_id := COALESCE(public.fn_resolve_meeting_actor_profile_id(p_user_id, p_institute_id), v_actor_id);
    SELECT full_name INTO v_user_name FROM public.profiles WHERE id = v_actor_id LIMIT 1;

    -- Determine Background Type and Page Title based on template
    IF v_norm_template IN ('mind_map', 'mindmap', 'concept_map') THEN
        v_bg_type := 'dotted';
        v_page_title := '1. Concept Mind Map';
    ELSIF v_norm_template IN ('flowchart', 'flow_chart', 'process') THEN
        v_bg_type := 'light_grid';
        v_page_title := '1. Process Flowchart';
    ELSIF v_norm_template IN ('math', 'mathematics') THEN
        v_bg_type := 'light_grid';
        v_page_title := '1. Concept & Equations';
    ELSIF v_norm_template IN ('physics', 'mechanics') THEN
        v_bg_type := 'engineering';
        v_page_title := '1. Free Body Diagram & Kinematics';
    ELSIF v_norm_template IN ('chemistry', 'chemical') THEN
        v_bg_type := 'dotted';
        v_page_title := '1. Reactions & Molecular Lab';
    ELSIF v_norm_template IN ('biology', 'cell') THEN
        v_bg_type := 'plain';
        v_page_title := '1. Cell Structure & Life Sciences';
    ELSIF v_norm_template IN ('geography', 'maps') THEN
        v_bg_type := 'light_grid';
        v_page_title := '1. Cartography & Map Grid';
    ELSIF v_norm_template = 'engineering' THEN
        v_bg_type := 'engineering';
        v_page_title := '1. Engineering Blueprint';
    ELSIF v_norm_template IN ('graph', 'graph_paper') THEN
        v_bg_type := 'graph';
        v_page_title := '1. Cartesian Plot';
    ELSIF v_norm_template IN ('general_teaching', 'ruled', 'lecture', 'notebook') THEN
        v_bg_type := 'ruled';
        v_page_title := '1. Lecture Notes';
    ELSIF v_norm_template = 'music' THEN
        v_bg_type := 'music';
        v_page_title := '1. Music Staff';
    ELSE
        v_bg_type := 'plain';
        v_page_title := '1. Drawing Canvas';
    END IF;

    -- Create Whiteboard Record
    INSERT INTO public.live_class_whiteboards (
        id, session_id, institute_id, title, description,
        created_by, owner_user_id, visibility, current_revision, teacher_only_mode,
        collaboration_enabled, presentation_mode, template_type,
        default_permissions
    ) VALUES (
        v_wb_id, p_session_id, p_institute_id, p_title, p_description,
        v_actor_id, v_actor_id, 'private', 1, FALSE,
        p_collaboration_enabled, FALSE, v_norm_template,
        jsonb_build_object('can_edit', p_collaboration_enabled, 'role_defaults', jsonb_build_object('teacher', 'EDITOR', 'student', CASE WHEN p_collaboration_enabled THEN 'EDITOR' ELSE 'VIEWER' END))
    );

    -- Create Initial Page
    INSERT INTO public.whiteboard_pages (
        id, whiteboard_id, institute_id, title, page_order, background_type, created_by
    ) VALUES (
        v_page_id, v_wb_id, p_institute_id, v_page_title, 1, v_bg_type, v_actor_id
    );

    -- Assign Owner Permissions
    INSERT INTO public.whiteboard_permissions (
        whiteboard_id, institute_id, user_id, permission_type, granted_by
    ) VALUES (
        v_wb_id, p_institute_id, v_actor_id, 'OWNER', v_actor_id
    ) ON CONFLICT DO NOTHING;

    -- =========================================================================
    -- POPULATE RICH TEMPLATE OBJECTS
    -- =========================================================================

    IF v_norm_template IN ('mind_map', 'mindmap', 'concept_map') THEN
        -- 1. Central Topic Hub
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'hub_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object(
                'x', 420, 'y', 270, 'width', 260, 'height', 95,
                'color', '#1E3A8A', 'bgColor', '#3B82F6', 'textColor', '#FFFFFF',
                'text', '🧠 Core Concept' || E'\n' || '[Central Theme]',
                'fontSize', 16, 'bold', true, 'rounded', true, 'strokeWidth', 3
            ), 1, v_actor_id);

        -- 2. Branch 1 (North-West)
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'br1_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object(
                'x', 120, 'y', 120, 'width', 220, 'height', 75,
                'color', '#0369A1', 'bgColor', '#0EA5E9', 'textColor', '#FFFFFF',
                'text', '1. Core Foundations' || E'\n' || '& Principles',
                'fontSize', 13, 'bold', true, 'rounded', true, 'strokeWidth', 2
            ), 2, v_actor_id);

        -- Connector 1
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'con1_' || substr(gen_random_uuid()::text, 1, 8), 'connector',
            jsonb_build_object('x1', 420, 'y1', 300, 'x2', 340, 'y2', 170, 'color', '#0EA5E9', 'strokeWidth', 3, 'label', 'leads to'), 3, v_actor_id);

        -- 3. Branch 2 (North-East)
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'br2_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object(
                'x', 760, 'y', 120, 'width', 220, 'height', 75,
                'color', '#047857', 'bgColor', '#10B981', 'textColor', '#FFFFFF',
                'text', '2. Real-World' || E'\n' || 'Applications',
                'fontSize', 13, 'bold', true, 'rounded', true, 'strokeWidth', 2
            ), 4, v_actor_id);

        -- Connector 2
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'con2_' || substr(gen_random_uuid()::text, 1, 8), 'connector',
            jsonb_build_object('x1', 680, 'y1', 300, 'x2', 760, 'y2', 170, 'color', '#10B981', 'strokeWidth', 3, 'label', 'applies to'), 5, v_actor_id);

        -- 4. Branch 3 (South-West)
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'br3_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object(
                'x', 120, 'y', 440, 'width', 220, 'height', 75,
                'color', '#B45309', 'bgColor', '#F59E0B', 'textColor', '#FFFFFF',
                'text', '3. Methodology &' || E'\n' || 'Experimental Data',
                'fontSize', 13, 'bold', true, 'rounded', true, 'strokeWidth', 2
            ), 6, v_actor_id);

        -- Connector 3
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'con3_' || substr(gen_random_uuid()::text, 1, 8), 'connector',
            jsonb_build_object('x1', 420, 'y1', 340, 'x2', 340, 'y2', 460, 'color', '#F59E0B', 'strokeWidth', 3, 'label', 'tested by'), 7, v_actor_id);

        -- 5. Branch 4 (South-East)
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'br4_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object(
                'x', 760, 'y', 440, 'width', 220, 'height', 75,
                'color', '#6D28D9', 'bgColor', '#8B5CF6', 'textColor', '#FFFFFF',
                'text', '4. Quantitative' || E'\n' || 'Outcomes & Results',
                'fontSize', 13, 'bold', true, 'rounded', true, 'strokeWidth', 2
            ), 8, v_actor_id);

        -- Connector 4
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'con4_' || substr(gen_random_uuid()::text, 1, 8), 'connector',
            jsonb_build_object('x1', 680, 'y1', 340, 'x2', 760, 'y2', 460, 'color', '#8B5CF6', 'strokeWidth', 3, 'label', 'yields'), 9, v_actor_id);

        -- Sticky Note 1
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'nt1_' || substr(gen_random_uuid()::text, 1, 8), 'sticky_note',
            jsonb_build_object(
                'x', 120, 'y', 230, 'width', 200, 'height', 110,
                'text', '💡 Brainstorming Note:' || E'\n' || '• Key variables identified' || E'\n' || '• Working hypotheses',
                'bgColor', '#FEF3C7', 'color', '#0F172A', 'fontSize', 13
            ), 10, v_actor_id);

        -- Sticky Note 2
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'nt2_' || substr(gen_random_uuid()::text, 1, 8), 'sticky_note',
            jsonb_build_object(
                'x', 760, 'y', 230, 'width', 200, 'height', 110,
                'text', '🎯 Action Items:' || E'\n' || '• Assign subgroup topics' || E'\n' || '• Review live feedback',
                'bgColor', '#DCFCE7', 'color', '#0F172A', 'fontSize', 13
            ), 11, v_actor_id);

    ELSIF v_norm_template IN ('flowchart', 'flow_chart', 'process') THEN
        -- 1. Start Terminator
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'fc_start_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 440, 'y', 60, 'width', 200, 'height', 55, 'color', '#047857', 'bgColor', '#10B981', 'textColor', '#FFFFFF', 'text', 'START PROCESS', 'bold', true, 'rounded', true, 'strokeWidth', 2.5), 1, v_actor_id);

        -- Arrow 1
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'fc_a1_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 540, 'y1', 115, 'x2', 540, 'y2', 165, 'color', '#0F172A', 'strokeWidth', 2.5), 2, v_actor_id);

        -- Step 1 Process Block
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'fc_p1_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 410, 'y', 165, 'width', 260, 'height', 65, 'color', '#1D4ED8', 'bgColor', '#3B82F6', 'textColor', '#FFFFFF', 'text', '1. Capture Input & Validate', 'bold', true, 'rounded', false, 'strokeWidth', 2), 3, v_actor_id);

        -- Arrow 2
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'fc_a2_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 540, 'y1', 230, 'x2', 540, 'y2', 285, 'color', '#0F172A', 'strokeWidth', 2.5), 4, v_actor_id);

        -- Decision Block (Diamond)
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'fc_dec_' || substr(gen_random_uuid()::text, 1, 8), 'diamond',
            jsonb_build_object('x', 430, 'y', 285, 'width', 220, 'height', 95, 'color', '#B45309', 'bgColor', '#F59E0B', 'textColor', '#FFFFFF', 'text', 'Parameters Valid?', 'bold', true, 'strokeWidth', 2.5), 5, v_actor_id);

        -- Yes Arrow
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'fc_ayes_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 540, 'y1', 380, 'x2', 540, 'y2', 440, 'color', '#059669', 'strokeWidth', 2.5, 'label', 'YES'), 6, v_actor_id);

        -- Step 2 Process Block
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'fc_p2_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 410, 'y', 440, 'width', 260, 'height', 65, 'color', '#6D28D9', 'bgColor', '#8B5CF6', 'textColor', '#FFFFFF', 'text', '2. Execute Workflow / Compute', 'bold', true, 'rounded', false, 'strokeWidth', 2), 7, v_actor_id);

        -- No Arrow
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'fc_ano_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 650, 'y1', 332, 'x2', 780, 'y2', 332, 'color', '#DC2626', 'strokeWidth', 2.5, 'label', 'NO'), 8, v_actor_id);

        -- Error Handling Block
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'fc_err_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 780, 'y', 300, 'width', 200, 'height', 65, 'color', '#B91C1C', 'bgColor', '#EF4444', 'textColor', '#FFFFFF', 'text', 'Log Error & Notify', 'bold', true, 'rounded', true, 'strokeWidth', 2), 9, v_actor_id);

        -- Loopback Arrow
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'fc_loop_' || substr(gen_random_uuid()::text, 1, 8), 'curved_line',
            jsonb_build_object('x1', 880, 'y1', 300, 'x2', 670, 'y2', 195, 'color', '#DC2626', 'strokeWidth', 2, 'label', 'retry'), 10, v_actor_id);

        -- Arrow 3
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'fc_a3_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 540, 'y1', 505, 'x2', 540, 'y2', 565, 'color', '#0F172A', 'strokeWidth', 2.5), 11, v_actor_id);

        -- End Terminator
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'fc_end_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 440, 'y', 565, 'width', 200, 'height', 55, 'color', '#334155', 'bgColor', '#64748B', 'textColor', '#FFFFFF', 'text', 'END PROCESS', 'bold', true, 'rounded', true, 'strokeWidth', 2.5), 12, v_actor_id);

    ELSIF v_norm_template IN ('math', 'mathematics') THEN
        -- Coordinate X Axis
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'math_x_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 100, 'y1', 420, 'x2', 640, 'y2', 420, 'color', '#0F172A', 'strokeWidth', 3, 'label', 'X-Axis'), 1, v_actor_id);

        -- Coordinate Y Axis
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'math_y_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 370, 'y1', 680, 'x2', 370, 'y2', 120, 'color', '#0F172A', 'strokeWidth', 3, 'label', 'Y-Axis'), 2, v_actor_id);

        -- Origin Circle
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'math_orig_' || substr(gen_random_uuid()::text, 1, 8), 'circle',
            jsonb_build_object('x', 366, 'y', 416, 'width', 8, 'height', 8, 'color', '#DC2626', 'bgColor', '#DC2626', 'strokeWidth', 1), 3, v_actor_id);

        -- Parabola Curve
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'math_curve_' || substr(gen_random_uuid()::text, 1, 8), 'curved_line',
            jsonb_build_object('x1', 170, 'y1', 200, 'x2', 570, 'y2', 200, 'color', '#2563EB', 'strokeWidth', 3.5, 'label', 'y = x² - 4'), 4, v_actor_id);

        -- Vertex Text
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'math_vtxt_' || substr(gen_random_uuid()::text, 1, 8), 'text',
            jsonb_build_object('x', 380, 'y', 430, 'width', 120, 'height', 40, 'text', 'Vertex (0, -4)', 'fontSize', 13, 'bold', true, 'color', '#2563EB'), 5, v_actor_id);

        -- Quadratic Standard Form Equation
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'math_eq1_' || substr(gen_random_uuid()::text, 1, 8), 'equation',
            jsonb_build_object('x', 720, 'y', 120, 'width', 340, 'height', 75, 'latex', 'f(x) = ax^2 + bx + c = 0', 'display', 'f(x) = ax² + bx + c = 0', 'color', '#1E3A8A', 'bgColor', '#EFF6FF', 'borderColor', '#3B82F6'), 6, v_actor_id);

        -- Quadratic Roots Formula
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'math_eq2_' || substr(gen_random_uuid()::text, 1, 8), 'equation',
            jsonb_build_object('x', 720, 'y', 220, 'width', 340, 'height', 85, 'latex', 'x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}', 'display', 'x = (-b ± √(b² - 4ac)) / 2a', 'color', '#065F46', 'bgColor', '#F0FDF4', 'borderColor', '#10B981'), 7, v_actor_id);

        -- Discriminant Sticky Note
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'math_disc_' || substr(gen_random_uuid()::text, 1, 8), 'sticky_note',
            jsonb_build_object(
                'x', 720, 'y', 330, 'width', 340, 'height', 160,
                'text', 'Discriminant Rules (Δ = b² - 4ac):' || E'\n' || '• Δ > 0  ⟶  Two real, distinct roots' || E'\n' || '• Δ = 0  ⟶  One real root (repeated)' || E'\n' || '• Δ < 0  ⟶  Two complex conjugate roots' || E'\n\n' || 'Vertex: (-b/2a, -Δ/4a)',
                'bgColor', '#FEF3C7', 'color', '#0F172A', 'fontSize', 13
            ), 8, v_actor_id);

        -- Student Practice Zone
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'math_sz_' || substr(gen_random_uuid()::text, 1, 8), 'student_zone',
            jsonb_build_object('x', 720, 'y', 520, 'width', 340, 'height', 150, 'label', 'Student Practice Zone: Solve 2x² - 5x + 2 = 0', 'color', '#2563EB', 'bgColor', '#EFF6FF'), 9, v_actor_id);

    ELSIF v_norm_template IN ('physics', 'mechanics') THEN
        -- Surface line
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'phy_line_' || substr(gen_random_uuid()::text, 1, 8), 'line',
            jsonb_build_object('x1', 140, 'y1', 440, 'x2', 600, 'y2', 440, 'color', '#334155', 'strokeWidth', 4), 1, v_actor_id);

        -- Mass Block
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'phy_blk_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 310, 'y', 340, 'width', 120, 'height', 100, 'color', '#1D4ED8', 'bgColor', '#DBEAFE', 'textColor', '#1E3A8A', 'text', 'Mass M' || E'\n' || '[5.0 kg]', 'bold', true, 'rounded', false, 'strokeWidth', 2.5), 2, v_actor_id);

        -- Normal Force
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'phy_fn_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 370, 'y1', 340, 'x2', 370, 'y2', 190, 'color', '#059669', 'strokeWidth', 3.5, 'label', 'F_N = mg = 49 N'), 3, v_actor_id);

        -- Gravity Force
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'phy_fg_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 370, 'y1', 440, 'x2', 370, 'y2', 590, 'color', '#DC2626', 'strokeWidth', 3.5, 'label', 'F_g = mg = 49 N'), 4, v_actor_id);

        -- Applied Force
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'phy_fa_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 430, 'y1', 390, 'x2', 580, 'y2', 390, 'color', '#2563EB', 'strokeWidth', 3.5, 'label', 'F_applied = 25 N'), 5, v_actor_id);

        -- Friction Force
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'phy_fk_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 310, 'y1', 390, 'x2', 180, 'y2', 390, 'color', '#D97706', 'strokeWidth', 3.5, 'label', 'f_k = μ_k · F_N'), 6, v_actor_id);

        -- Newton's Second Law
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'phy_newt_' || substr(gen_random_uuid()::text, 1, 8), 'equation',
            jsonb_build_object('x', 680, 'y', 130, 'width', 340, 'height', 75, 'latex', '\Sigma \vec{F} = m \cdot \vec{a}', 'display', 'ΣF = m · a', 'color', '#1E3A8A', 'bgColor', '#EFF6FF', 'borderColor', '#3B82F6'), 7, v_actor_id);

        -- Kinematics Equation
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'phy_kin_' || substr(gen_random_uuid()::text, 1, 8), 'equation',
            jsonb_build_object('x', 680, 'y', 230, 'width', 340, 'height', 75, 'latex', 'v_f^2 = v_i^2 + 2 a \Delta x', 'display', 'vf² = vi² + 2a·Δx', 'color', '#065F46', 'bgColor', '#F0FDF4', 'borderColor', '#10B981'), 8, v_actor_id);

        -- Physics Sticky Note
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'phy_sum_' || substr(gen_random_uuid()::text, 1, 8), 'sticky_note',
            jsonb_build_object(
                'x', 680, 'y', 330, 'width', 340, 'height', 160,
                'text', 'Mechanics Key Principles:' || E'\n' || '• Equilibrium holds when ΣF = 0' || E'\n' || '• Work-Energy: W = ∫ F·dx = ΔKE' || E'\n' || '• Maximum static friction: f_s(max) ≥ f_k' || E'\n' || '• Net Acceleration: a = (F_app - f_k) / m',
                'bgColor', '#FEF3C7', 'color', '#0F172A', 'fontSize', 13
            ), 9, v_actor_id);

    ELSIF v_norm_template IN ('chemistry', 'chemical') THEN
        -- Benzene Hexagon
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'chem_hex_' || substr(gen_random_uuid()::text, 1, 8), 'polygon',
            jsonb_build_object('x', 180, 'y', 240, 'width', 140, 'height', 140, 'color', '#0F172A', 'bgColor', '#F8FAFC', 'strokeWidth', 3.5), 1, v_actor_id);

        -- Inner Ring
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'chem_ring_' || substr(gen_random_uuid()::text, 1, 8), 'circle',
            jsonb_build_object('x', 215, 'y', 275, 'width', 70, 'height', 70, 'color', '#0F172A', 'strokeWidth', 2), 2, v_actor_id);

        -- Substituent Bond
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'chem_bond_' || substr(gen_random_uuid()::text, 1, 8), 'line',
            jsonb_build_object('x1', 250, 'y1', 240, 'x2', 250, 'y2', 180, 'color', '#0F172A', 'strokeWidth', 3), 3, v_actor_id);

        -- OH Functional Group Text
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'chem_oh_' || substr(gen_random_uuid()::text, 1, 8), 'text',
            jsonb_build_object('x', 230, 'y', 140, 'width', 80, 'height', 40, 'text', 'OH', 'fontSize', 20, 'bold', true, 'color', '#DC2626'), 4, v_actor_id);

        -- Molecule Name Tag
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'chem_tag_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 175, 'y', 400, 'width', 150, 'height', 40, 'color', '#3B82F6', 'bgColor', '#EFF6FF', 'textColor', '#1D4ED8', 'text', 'Phenol (C₆H₅OH)', 'bold', true, 'rounded', true, 'strokeWidth', 1.5), 5, v_actor_id);

        -- Reaction Arrow
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'chem_arr_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 380, 'y1', 300, 'x2', 520, 'y2', 300, 'color', '#0F172A', 'strokeWidth', 3, 'label', '+ 3 Br₂ (aq)'), 6, v_actor_id);

        -- Reaction Product Card
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'chem_prod_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 550, 'y', 240, 'width', 200, 'height', 120, 'color', '#059669', 'bgColor', '#ECFDF5', 'textColor', '#065F46', 'text', '2,4,6-Tribromophenol' || E'\n' || '(White Precipitate ↓)' || E'\n' || '+ 3 HBr', 'bold', true, 'rounded', true, 'strokeWidth', 2), 7, v_actor_id);

        -- Arrhenius Equation
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'chem_arrh_' || substr(gen_random_uuid()::text, 1, 8), 'equation',
            jsonb_build_object('x', 680, 'y', 90, 'width', 340, 'height', 75, 'latex', 'k = A \cdot e^{-\frac{E_a}{R T}}', 'display', 'k = A · e^(-Ea / RT)', 'color', '#1E3A8A', 'bgColor', '#EFF6FF', 'borderColor', '#3B82F6'), 8, v_actor_id);

        -- Lab Sticky Note
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'chem_lab_' || substr(gen_random_uuid()::text, 1, 8), 'sticky_note',
            jsonb_build_object(
                'x', 780, 'y', 200, 'width', 300, 'height', 180,
                'text', '🧪 Laboratory Protocol:' || E'\n' || '• Bromine water decolourizes instantly' || E'\n' || '• White solid separates from solution' || E'\n' || '• Diagnostic test for active phenolic -OH' || E'\n' || '• Always wear safety goggles & nitrile gloves!',
                'bgColor', '#FEF3C7', 'color', '#0F172A', 'fontSize', 13
            ), 9, v_actor_id);

    ELSIF v_norm_template IN ('biology', 'cell') THEN
        -- Cell Membrane Boundary
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'bio_cell_' || substr(gen_random_uuid()::text, 1, 8), 'ellipse',
            jsonb_build_object('x', 120, 'y', 150, 'width', 480, 'height', 380, 'color', '#059669', 'bgColor', '#ECFDF5', 'strokeWidth', 3.5), 1, v_actor_id);

        -- Nucleus
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'bio_nuc_' || substr(gen_random_uuid()::text, 1, 8), 'circle',
            jsonb_build_object('x', 260, 'y', 270, 'width', 140, 'height', 140, 'color', '#D97706', 'bgColor', '#FEF3C7', 'strokeWidth', 3), 2, v_actor_id);

        -- Nucleolus
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'bio_nucl_' || substr(gen_random_uuid()::text, 1, 8), 'circle',
            jsonb_build_object('x', 310, 'y', 320, 'width', 45, 'height', 45, 'color', '#B45309', 'bgColor', '#F59E0B', 'strokeWidth', 2), 3, v_actor_id);

        -- Mitochondria 1 & 2
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'bio_mito1_' || substr(gen_random_uuid()::text, 1, 8), 'ellipse',
            jsonb_build_object('x', 180, 'y', 230, 'width', 70, 'height', 38, 'color', '#DC2626', 'bgColor', '#FEE2E2', 'strokeWidth', 2), 4, v_actor_id);

        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'bio_mito2_' || substr(gen_random_uuid()::text, 1, 8), 'ellipse',
            jsonb_build_object('x', 440, 'y', 390, 'width', 70, 'height', 38, 'color', '#DC2626', 'bgColor', '#FEE2E2', 'strokeWidth', 2), 5, v_actor_id);

        -- Pointer Arrows
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'bio_pnuc_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 680, 'y1', 290, 'x2', 400, 'y2', 320, 'color', '#D97706', 'strokeWidth', 2.5, 'label', 'Nucleus (DNA)'), 6, v_actor_id);

        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'bio_pmit_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 680, 'y1', 390, 'x2', 510, 'y2', 405, 'color', '#DC2626', 'strokeWidth', 2.5, 'label', 'Mitochondria (ATP)'), 7, v_actor_id);

        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'bio_pmem_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 680, 'y1', 190, 'x2', 560, 'y2', 210, 'color', '#059669', 'strokeWidth', 2.5, 'label', 'Plasma Membrane'), 8, v_actor_id);

        -- Biology Sticky Note
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'bio_nt_' || substr(gen_random_uuid()::text, 1, 8), 'sticky_note',
            jsonb_build_object(
                'x', 680, 'y', 440, 'width', 340, 'height', 170,
                'text', '🧬 Cell Structure Key Points:' || E'\n' || '• Nucleus: Double membrane, chromatin' || E'\n' || '• Mitochondria: Cristae, oxidative phosphorylation' || E'\n' || '• Phospholipid Bilayer: Selective transport' || E'\n' || '• Ribosomes: Translation & peptide synthesis',
                'bgColor', '#FEF3C7', 'color', '#0F172A', 'fontSize', 13
            ), 9, v_actor_id);

    ELSIF v_norm_template IN ('geography', 'maps') THEN
        -- Map Outer Border
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'geo_bd_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 120, 'y', 100, 'width', 800, 'height', 500, 'color', '#334155', 'strokeWidth', 3.5, 'rounded', false), 1, v_actor_id);

        -- Equator Line
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'geo_eq_' || substr(gen_random_uuid()::text, 1, 8), 'line',
            jsonb_build_object('x1', 120, 'y1', 350, 'x2', 920, 'y2', 350, 'color', '#DC2626', 'strokeWidth', 2, 'label', 'Equator (0° Latitude)'), 2, v_actor_id);

        -- Prime Meridian Line
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'geo_pm_' || substr(gen_random_uuid()::text, 1, 8), 'line',
            jsonb_build_object('x1', 520, 'y1', 100, 'x2', 520, 'y2', 600, 'color', '#2563EB', 'strokeWidth', 2, 'label', 'Prime Meridian (0° Longitude)'), 3, v_actor_id);

        -- Compass Star & North Arrow
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'geo_star_' || substr(gen_random_uuid()::text, 1, 8), 'star',
            jsonb_build_object('x', 840, 'y', 130, 'width', 50, 'height', 50, 'color', '#0F172A', 'bgColor', '#0F172A'), 4, v_actor_id);

        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'geo_narr_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 865, 'y1', 200, 'x2', 865, 'y2', 120, 'color', '#DC2626', 'strokeWidth', 3, 'label', 'NORTH'), 5, v_actor_id);

        -- Map Legend Box
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'geo_leg_' || substr(gen_random_uuid()::text, 1, 8), 'sticky_note',
            jsonb_build_object(
                'x', 140, 'y', 440, 'width', 220, 'height', 140,
                'text', '🗺️ Map Legend:' || E'\n' || '• Scale: 1 cm = 250 km' || E'\n' || '★ Capital City' || E'\n' || '▲ Mountain Peak' || E'\n' || '── River & Coastal Contour',
                'bgColor', '#FEF3C7', 'fontSize', 12
            ), 6, v_actor_id);

    ELSIF v_norm_template = 'engineering' THEN
        -- Outer Drawing Border
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'eng_out_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 80, 'y', 60, 'width', 960, 'height', 600, 'color', '#1E3A8A', 'strokeWidth', 3, 'rounded', false), 1, v_actor_id);

        -- Inner Drawing Border
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'eng_in_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 92, 'y', 72, 'width', 936, 'height', 576, 'color', '#3B82F6', 'strokeWidth', 1.5, 'rounded', false), 2, v_actor_id);

        -- Title Block (Bottom-Right)
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'eng_tblk_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 650, 'y', 510, 'width', 375, 'height', 135, 'color', '#1E3A8A', 'bgColor', '#EFF6FF', 'textColor', '#1E3A8A', 'text', 'PROJECT: CAD-ENG TECHNICAL DRAWING' || E'\n' || 'SCALE: 1:25 | REV: A.02 | SHEET: 1 OF 1' || E'\n' || 'APPROVED: SENIOR DESIGN ENGINEER' || E'\n' || 'DATE: 20-NOV-2026 | EDUSHAMIIT CAD', 'bold', true, 'rounded', false, 'strokeWidth', 2), 3, v_actor_id);

        -- Front Elevation Component
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'eng_fe_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 160, 'y', 160, 'width', 200, 'height', 130, 'color', '#2563EB', 'bgColor', '#DBEAFE', 'textColor', '#1E3A8A', 'text', 'FRONT ELEVATION' || E'\n' || '[View A-A]', 'bold', true, 'rounded', false, 'strokeWidth', 2), 4, v_actor_id);

        -- Plan View Component
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'eng_pv_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 160, 'y', 340, 'width', 200, 'height', 130, 'color', '#2563EB', 'bgColor', '#DBEAFE', 'textColor', '#1E3A8A', 'text', 'PLAN VIEW' || E'\n' || '[Top Projection]', 'bold', true, 'rounded', false, 'strokeWidth', 2), 5, v_actor_id);

        -- Dimension Measurement X
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'eng_dimx_' || substr(gen_random_uuid()::text, 1, 8), 'measurement',
            jsonb_build_object('x1', 160, 'y1', 135, 'x2', 360, 'y2', 135, 'color', '#1E3A8A', 'strokeWidth', 1.5), 6, v_actor_id);

        -- Dimension Measurement Y
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'eng_dimy_' || substr(gen_random_uuid()::text, 1, 8), 'measurement',
            jsonb_build_object('x1', 135, 'y1', 160, 'x2', 135, 'y2', 290, 'color', '#1E3A8A', 'strokeWidth', 1.5), 7, v_actor_id);

    ELSIF v_norm_template IN ('graph', 'graph_paper') THEN
        -- Primary X Axis
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'grp_x_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 100, 'y1', 380, 'x2', 880, 'y2', 380, 'color', '#0F172A', 'strokeWidth', 3, 'label', 'X (Independent Variable)'), 1, v_actor_id);

        -- Primary Y Axis
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'grp_y_' || substr(gen_random_uuid()::text, 1, 8), 'arrow',
            jsonb_build_object('x1', 490, 'y1', 650, 'x2', 490, 'y2', 90, 'color', '#0F172A', 'strokeWidth', 3, 'label', 'Y (Dependent Variable)'), 2, v_actor_id);

        -- Linear Regression Line
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'grp_reg_' || substr(gen_random_uuid()::text, 1, 8), 'line',
            jsonb_build_object('x1', 180, 'y1', 540, 'x2', 800, 'y2', 180, 'color', '#2563EB', 'strokeWidth', 3.5, 'label', 'y = 0.58x + 12'), 3, v_actor_id);

        -- Points
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'grp_p1_' || substr(gen_random_uuid()::text, 1, 8), 'circle',
            jsonb_build_object('x', 280, 'y', 480, 'width', 10, 'height', 10, 'color', '#DC2626', 'bgColor', '#DC2626', 'strokeWidth', 1), 4, v_actor_id);

        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'grp_p2_' || substr(gen_random_uuid()::text, 1, 8), 'circle',
            jsonb_build_object('x', 490, 'y', 360, 'width', 10, 'height', 10, 'color', '#DC2626', 'bgColor', '#DC2626', 'strokeWidth', 1), 5, v_actor_id);

        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'grp_p3_' || substr(gen_random_uuid()::text, 1, 8), 'circle',
            jsonb_build_object('x', 700, 'y', 240, 'width', 10, 'height', 10, 'color', '#DC2626', 'bgColor', '#DC2626', 'strokeWidth', 1), 6, v_actor_id);

        -- Equation Card
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'grp_eq_' || substr(gen_random_uuid()::text, 1, 8), 'equation',
            jsonb_build_object('x', 620, 'y', 110, 'width', 320, 'height', 75, 'latex', 'y = m \cdot x + c', 'display', 'y = m·x + c', 'color', '#1E3A8A', 'bgColor', '#EFF6FF', 'borderColor', '#3B82F6'), 7, v_actor_id);

        -- Plot Info Sticky Note
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'grp_nt_' || substr(gen_random_uuid()::text, 1, 8), 'sticky_note',
            jsonb_build_object(
                'x', 140, 'y', 120, 'width', 260, 'height', 130,
                'text', '📈 Plot Details:' || E'\n' || '• Slope (m) = Δy / Δx = 0.58' || E'\n' || '• Y-Intercept (c) = (0, 12)' || E'\n' || '• Correlation: R² = 0.98',
                'bgColor', '#FEF3C7', 'fontSize', 13
            ), 8, v_actor_id);

    ELSIF v_norm_template IN ('general_teaching', 'ruled', 'lecture', 'notebook') THEN
        -- Lecture Header
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'lec_hdr_' || substr(gen_random_uuid()::text, 1, 8), 'text',
            jsonb_build_object('x', 100, 'y', 55, 'width', 620, 'height', 45, 'text', 'Class 12 - Chemistry | Chapter 5: Chemical Kinetics', 'fontSize', 18, 'bold', true, 'color', '#0F172A'), 1, v_actor_id);

        -- Date & Period Pill
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'lec_pill_' || substr(gen_random_uuid()::text, 1, 8), 'rectangle',
            jsonb_build_object('x', 740, 'y', 50, 'width', 260, 'height', 35, 'color', '#2563EB', 'bgColor', '#EFF6FF', 'textColor', '#1D4ED8', 'text', 'DATE: 20-NOV-2026 | PERIOD: 2', 'bold', true, 'rounded', true, 'strokeWidth', 1.5), 2, v_actor_id);

        -- Lecture Objectives Sticky Note
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'lec_obj_' || substr(gen_random_uuid()::text, 1, 8), 'sticky_note',
            jsonb_build_object(
                'x', 100, 'y', 120, 'width', 440, 'height', 200,
                'text', '📝 Today''s Key Learning Objectives:' || E'\n' || '1. Rate law expressions & order of reaction' || E'\n' || '2. Differential vs integrated rate equations' || E'\n' || '3. Half-life calculations for 1st order reactions' || E'\n' || '4. Temperature dependence: Arrhenius Equation',
                'bgColor', '#FEF3C7', 'color', '#0F172A', 'fontSize', 14
            ), 3, v_actor_id);

        -- Rate Law Equation
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'lec_eq1_' || substr(gen_random_uuid()::text, 1, 8), 'equation',
            jsonb_build_object('x', 570, 'y', 120, 'width', 380, 'height', 80, 'latex', '-\frac{d[R]}{dt} = k \cdot [A]^x [B]^y', 'display', '-d[R]/dt = k·[A]^x [B]^y', 'color', '#1E3A8A', 'bgColor', '#EFF6FF', 'borderColor', '#3B82F6'), 4, v_actor_id);

        -- Half Life Equation
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'lec_eq2_' || substr(gen_random_uuid()::text, 1, 8), 'equation',
            jsonb_build_object('x', 570, 'y', 220, 'width', 380, 'height', 80, 'latex', 't_{1/2} = \frac{\ln(2)}{k} = \frac{0.693}{k}', 'display', 't½ = ln(2)/k = 0.693 / k', 'color', '#065F46', 'bgColor', '#F0FDF4', 'borderColor', '#10B981'), 5, v_actor_id);

        -- Student Interactive Workspace
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'lec_sz_' || substr(gen_random_uuid()::text, 1, 8), 'student_zone',
            jsonb_build_object('x', 100, 'y', 350, 'width', 850, 'height', 260, 'label', 'Student Working Space: Solve Example 5.1 (Integrated Rate Law)', 'color', '#2563EB', 'bgColor', '#F8FAFC'), 6, v_actor_id);

    ELSE
        -- Blank Canvas: Welcome Instructional Sticky Note
        INSERT INTO public.whiteboard_objects (whiteboard_id, page_id, institute_id, object_id, object_type, object_data, z_index, created_by)
        VALUES (v_wb_id, v_page_id, p_institute_id, 'blank_tip_' || substr(gen_random_uuid()::text, 1, 8), 'sticky_note',
            jsonb_build_object(
                'x', 100, 'y', 100, 'width', 300, 'height', 140,
                'text', '✏️ Interactive Whiteboard Canvas' || E'\n\n' || '• Use pen, shapes, sticky notes & formulas' || E'\n' || '• Click ''+ New Board'' anytime for templates!' || E'\n' || '• Student collaboration is live and synchronized.',
                'bgColor', '#FEF3C7', 'color', '#0F172A', 'fontSize', 13
            ), 1, v_actor_id);
    END IF;

    -- Collect all created objects for page 1 snapshot
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', wo.object_id,
            'db_id', wo.id,
            'page_id', wo.page_id,
            'type', wo.object_type,
            'data', wo.object_data,
            'z_index', wo.z_index,
            'is_locked', wo.is_locked,
            'created_by', wo.created_by,
            'updated_at', wo.updated_at
        ) ORDER BY wo.z_index ASC, wo.created_at ASC
    ), '[]'::jsonb) INTO v_page_objects
    FROM public.whiteboard_objects wo
    WHERE wo.page_id = v_page_id AND wo.deleted_at IS NULL;

    -- Save Initial Snapshot with Real Objects
    INSERT INTO public.whiteboard_snapshots (
        id, whiteboard_id, institute_id, revision, snapshot_data, created_by
    ) VALUES (
        v_snap_id, v_wb_id, p_institute_id, 1,
        jsonb_build_object(
            'pages', jsonb_build_array(
                jsonb_build_object(
                    'id', v_page_id,
                    'title', v_page_title,
                    'page_order', 1,
                    'background_type', v_bg_type,
                    'objects', v_page_objects
                )
            )
        ),
        p_user_id
    );

    -- Create Version Checkpoint
    INSERT INTO public.whiteboard_versions (
        whiteboard_id, institute_id, revision, version_name, is_checkpoint, snapshot_id, created_by, created_by_name
    ) VALUES (
        v_wb_id, p_institute_id, 1, 'Initial ' || v_page_title, TRUE, v_snap_id, p_user_id, COALESCE(v_user_name, 'Teacher')
    );

    -- Log Whiteboard Created Audit
    PERFORM public.sp_log_whiteboard_audit(v_wb_id, p_institute_id, p_user_id, 'whiteboard.created', jsonb_build_object('title', p_title, 'template', p_template_type, 'objects_count', jsonb_array_length(v_page_objects)));

    -- Return Full Whiteboard Document (with all pages & objects populated)
    RETURN public.sp_get_whiteboard_full(v_wb_id, p_institute_id, v_actor_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_get_whiteboard_full(p_whiteboard_id uuid, p_institute_id uuid, p_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_wb RECORD;
    v_pages JSONB;
    v_versions JSONB;
    v_permissions JSONB;
    v_user_role TEXT := 'teacher';
    v_my_perm JSONB;
    v_actor_id UUID;
BEGIN
    v_actor_id := COALESCE(public.fn_resolve_meeting_actor_profile_id(p_user_id, p_institute_id), p_user_id);
    SELECT * INTO v_wb
    FROM public.live_class_whiteboards
    WHERE id = p_whiteboard_id AND institute_id = p_institute_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    IF p_user_id IS NOT NULL THEN
        SELECT COALESCE(role, 'student') INTO v_user_role FROM public.profiles WHERE id = v_actor_id LIMIT 1;
    END IF;
    v_my_perm := public.sp_get_whiteboard_user_permission(p_whiteboard_id, p_institute_id, COALESCE(v_actor_id, p_user_id), v_user_role);

    -- Ensure at least 1 page exists for legacy whiteboards
    IF NOT EXISTS (SELECT 1 FROM public.whiteboard_pages WHERE whiteboard_id = p_whiteboard_id AND deleted_at IS NULL) THEN
        INSERT INTO public.whiteboard_pages (whiteboard_id, institute_id, title, page_order, background_type, created_by)
        VALUES (p_whiteboard_id, p_institute_id, '1. Main Board', 1, 'plain', p_user_id);
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', wp.id,
            'whiteboard_id', wp.whiteboard_id,
            'title', wp.title,
            'page_order', wp.page_order,
            'background_type', wp.background_type,
            'background_config', wp.background_config,
            'canvas_config', wp.canvas_config,
            'is_locked', wp.is_locked,
            'created_at', wp.created_at,
            'updated_at', wp.updated_at,
            'objects', COALESCE((
                SELECT jsonb_agg(
                    jsonb_build_object(
                        'id', wo.object_id,
                        'db_id', wo.id,
                        'page_id', wo.page_id,
                        'type', wo.object_type,
                        'data', wo.object_data,
                        'z_index', wo.z_index,
                        'is_locked', wo.is_locked,
                        'created_by', wo.created_by,
                        'updated_at', wo.updated_at
                    ) ORDER BY wo.z_index ASC, wo.created_at ASC
                )
                FROM public.whiteboard_objects wo
                WHERE wo.page_id = wp.id AND wo.deleted_at IS NULL
            ), '[]'::jsonb)
        ) ORDER BY wp.page_order ASC, wp.created_at ASC
    ), '[]'::jsonb) INTO v_pages
    FROM public.whiteboard_pages wp
    WHERE wp.whiteboard_id = p_whiteboard_id AND wp.deleted_at IS NULL;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', wv.id,
            'revision', wv.revision,
            'version_name', wv.version_name,
            'is_checkpoint', wv.is_checkpoint,
            'snapshot_id', wv.snapshot_id,
            'created_by', wv.created_by,
            'created_by_name', COALESCE(wv.created_by_name, 'Teacher'),
            'created_at', wv.created_at
        ) ORDER BY wv.created_at DESC
    ), '[]'::jsonb) INTO v_versions
    FROM (
        SELECT * FROM public.whiteboard_versions
        WHERE whiteboard_id = p_whiteboard_id
        ORDER BY created_at DESC LIMIT 30
    ) wv;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', wpm.id,
            'user_id', wpm.user_id,
            'user_name', pr.full_name,
            'role_ref', wpm.role_ref,
            'permission_type', wpm.permission_type,
            'assigned_area', wpm.assigned_area,
            'updated_at', wpm.updated_at
        )
    ), '[]'::jsonb) INTO v_permissions
    FROM public.whiteboard_permissions wpm
    LEFT JOIN public.profiles pr ON pr.id = wpm.user_id
    WHERE wpm.whiteboard_id = p_whiteboard_id;

    RETURN jsonb_build_object(
        'id', v_wb.id,
        'session_id', v_wb.session_id,
        'institute_id', v_wb.institute_id,
        'title', COALESCE(v_wb.title, 'Class Whiteboard'),
        'description', COALESCE(v_wb.description, ''),
        'status', COALESCE(v_wb.status, 'ACTIVE'),
        'visibility', COALESCE(v_wb.visibility, 'private'),
        'owner_user_id', v_wb.owner_user_id,
        'created_by', v_wb.created_by,
        'is_owner', (v_actor_id IS NOT NULL AND (v_wb.owner_user_id = v_actor_id OR v_wb.created_by = v_actor_id OR v_wb.owner_user_id = p_user_id OR v_wb.created_by = p_user_id)),
        'is_shared', (COALESCE(v_wb.visibility, 'private') = 'shared' OR EXISTS (SELECT 1 FROM public.whiteboard_shares ws WHERE ws.whiteboard_id = v_wb.id AND ws.revoked_at IS NULL AND (ws.expires_at IS NULL OR ws.expires_at > NOW()))),
        'current_revision', COALESCE(v_wb.current_revision, 1),
        'teacher_only_mode', COALESCE(v_wb.teacher_only_mode, TRUE),
        'collaboration_enabled', COALESCE(v_wb.collaboration_enabled, TRUE),
        'presentation_mode', COALESCE(v_wb.presentation_mode, FALSE),
        'default_permissions', COALESCE(v_wb.default_permissions, '{}'::jsonb),
        'template_type', COALESCE(v_wb.template_type, 'blank'),
        'my_permission', v_my_perm,
        'pages', v_pages,
        'versions', v_versions,
        'permissions', v_permissions,
        'created_at', v_wb.created_at,
        'updated_at', v_wb.updated_at
    );
END;
$function$;


-- ============================================================================
-- 2. WHITEBOARD: PRIVATE BY DEFAULT, SHARED LISTING, ACTOR RESOLUTION & RBAC
-- ============================================================================
ALTER TABLE public.live_class_whiteboards
    ADD COLUMN IF NOT EXISTS visibility TEXT NOT NULL DEFAULT 'private';

-- Preserve access for pre-existing session-bound or explicitly shared boards
UPDATE public.live_class_whiteboards wb
SET visibility = 'shared'
WHERE wb.deleted_at IS NULL
  AND (
      wb.session_id IS NOT NULL
      OR EXISTS (
          SELECT 1 FROM public.whiteboard_shares ws
          WHERE ws.whiteboard_id = wb.id
            AND ws.revoked_at IS NULL
            AND (ws.expires_at IS NULL OR ws.expires_at > NOW())
      )
      OR EXISTS (
          SELECT 1 FROM public.whiteboard_permissions wp
          WHERE wp.whiteboard_id = wb.id
            AND COALESCE(wp.permission_type, 'VIEW') != 'OWNER'
      )
  );

UPDATE public.live_class_whiteboards wb
SET owner_user_id = wb.created_by
WHERE wb.owner_user_id IS NULL
  AND wb.created_by IS NOT NULL
  AND EXISTS (SELECT 1 FROM public.profiles pr WHERE pr.id = wb.created_by);

CREATE OR REPLACE FUNCTION public.sp_share_whiteboard(
    p_whiteboard_id UUID,
    p_institute_id UUID,
    p_user_id UUID,
    p_share_type TEXT,
    p_target_id UUID DEFAULT NULL::UUID,
    p_target_label TEXT DEFAULT ''::TEXT,
    p_access_level TEXT DEFAULT 'VIEW'::TEXT,
    p_expires_at TIMESTAMPTZ DEFAULT NULL::TIMESTAMPTZ
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_id UUID := gen_random_uuid();
    v_token TEXT := 'wb_' || replace(gen_random_uuid()::TEXT, '-', '');
    v_actor_id UUID := COALESCE(public.fn_resolve_meeting_actor_profile_id(p_user_id, p_institute_id), p_user_id);
    v_shared_by UUID;
BEGIN
    SELECT id INTO v_shared_by FROM public.profiles WHERE id = v_actor_id LIMIT 1;

    INSERT INTO public.whiteboard_shares (
        id, whiteboard_id, institute_id, share_type, target_id, target_label,
        access_level, share_token, expires_at, shared_by
    ) VALUES (
        v_id, p_whiteboard_id, p_institute_id, p_share_type, p_target_id, p_target_label,
        COALESCE(p_access_level, 'VIEW'), v_token, p_expires_at, v_shared_by
    );

    UPDATE public.live_class_whiteboards
    SET visibility = 'shared',
        updated_at = NOW()
    WHERE id = p_whiteboard_id
      AND institute_id = p_institute_id
      AND deleted_at IS NULL;

    PERFORM public.sp_log_whiteboard_audit(
        p_whiteboard_id,
        p_institute_id,
        COALESCE(v_shared_by, v_actor_id),
        'whiteboard.shared',
        jsonb_build_object(
            'share_type', p_share_type,
            'target_label', p_target_label,
            'access_level', p_access_level
        )
    );

    RETURN jsonb_build_object(
        'id', v_id,
        'share_type', p_share_type,
        'target_id', p_target_id,
        'target_label', p_target_label,
        'access_level', p_access_level,
        'share_token', v_token,
        'expires_at', p_expires_at,
        'created_at', NOW()
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_get_whiteboard_user_permission(
    p_whiteboard_id UUID,
    p_institute_id UUID,
    p_user_id UUID,
    p_user_role TEXT DEFAULT 'student'::TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_wb RECORD;
    v_perm RECORD;
    v_share RECORD;
    v_role_lower TEXT := LOWER(TRIM(COALESCE(p_user_role, 'student')));
    v_effective TEXT := 'NONE';
    v_assigned_area JSONB := NULL;
    v_actor_id UUID := COALESCE(public.fn_resolve_meeting_actor_profile_id(p_user_id, p_institute_id), p_user_id);
    v_is_owner BOOLEAN := FALSE;
    v_is_privileged_admin BOOLEAN := FALSE;
    v_is_teacher BOOLEAN := FALSE;
BEGIN
    SELECT id, institute_id, session_id, owner_user_id, created_by, visibility,
           teacher_only_mode, collaboration_enabled, presentation_mode, default_permissions
    INTO v_wb
    FROM public.live_class_whiteboards
    WHERE id = p_whiteboard_id AND institute_id = p_institute_id AND deleted_at IS NULL
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('allowed', FALSE, 'permission', 'NONE', 'reason', 'Whiteboard not found');
    END IF;

    v_is_owner := (
        (v_wb.owner_user_id IS NOT NULL AND v_wb.owner_user_id IN (p_user_id, v_actor_id))
        OR (v_wb.created_by IS NOT NULL AND v_wb.created_by IN (p_user_id, v_actor_id))
    );

    v_is_privileged_admin := v_role_lower IN (
        'platform_owner', 'company_owner', 'platform_super_admin', 'technical_admin', 'billing_manager',
        'super_admin', 'superadmin', 'admin', 'partner_owner', 'partner_admin',
        'academic_admin', 'principal', 'director', 'campus_administrator', 'headmaster', 'host', 'co_host'
    );
    v_is_teacher := v_role_lower IN ('teacher', 'teacher_admin', 'co_teacher', 'faculty');

    -- Creator / owner always has OWNER permission
    IF v_is_owner THEN
        RETURN jsonb_build_object(
            'allowed', TRUE,
            'permission', 'OWNER',
            'can_edit', TRUE,
            'can_manage_pages', TRUE,
            'can_manage_permissions', TRUE,
            'can_share', TRUE,
            'can_export', TRUE,
            'assigned_area', NULL
        );
    END IF;

    -- Check user-specific explicit override in whiteboard_permissions table
    SELECT permission_type, assigned_area INTO v_perm
    FROM public.whiteboard_permissions
    WHERE whiteboard_id = p_whiteboard_id
      AND user_id IN (v_actor_id, p_user_id)
    ORDER BY CASE permission_type WHEN 'OWNER' THEN 1 WHEN 'EDIT' THEN 2 WHEN 'ANNOTATE' THEN 3 WHEN 'VIEW' THEN 4 ELSE 5 END
    LIMIT 1;

    IF FOUND THEN
        v_effective := v_perm.permission_type;
        v_assigned_area := v_perm.assigned_area;
    ELSE
        -- Check role override in whiteboard_permissions table
        SELECT permission_type, assigned_area INTO v_perm
        FROM public.whiteboard_permissions
        WHERE whiteboard_id = p_whiteboard_id
          AND role_ref IS NOT NULL
          AND LOWER(TRIM(role_ref)) = v_role_lower
        LIMIT 1;

        IF FOUND THEN
            v_effective := v_perm.permission_type;
            v_assigned_area := v_perm.assigned_area;
        ELSE
            -- Check active share records directly targeting this user or active institutional link
            SELECT access_level INTO v_share
            FROM public.whiteboard_shares ws
            WHERE ws.whiteboard_id = p_whiteboard_id
              AND ws.institute_id = p_institute_id
              AND ws.revoked_at IS NULL
              AND (ws.expires_at IS NULL OR ws.expires_at > NOW())
              AND (
                  ws.target_id IN (v_actor_id, p_user_id)
                  OR ws.share_type = 'link'
              )
            ORDER BY CASE ws.access_level WHEN 'OWNER' THEN 1 WHEN 'EDIT' THEN 2 WHEN 'ANNOTATE' THEN 3 WHEN 'VIEW' THEN 4 ELSE 5 END
            LIMIT 1;

            IF FOUND THEN
                v_effective := v_share.access_level;
            ELSIF COALESCE(v_wb.visibility, 'private') = 'private' AND v_wb.session_id IS NULL THEN
                -- Strictly private unshared board is inaccessible to anyone except its owner
                RETURN jsonb_build_object(
                    'allowed', FALSE,
                    'permission', 'NONE',
                    'reason', 'This whiteboard is private to its creator'
                );
            ELSIF v_is_privileged_admin OR (v_wb.session_id IS NOT NULL AND v_is_teacher) THEN
                -- Platform/institute admins & session teachers can manage shared/session whiteboards
                RETURN jsonb_build_object(
                    'allowed', TRUE,
                    'permission', 'OWNER',
                    'can_edit', TRUE,
                    'can_manage_pages', TRUE,
                    'can_manage_permissions', TRUE,
                    'can_share', TRUE,
                    'can_export', TRUE,
                    'assigned_area', NULL
                );
            ELSIF COALESCE(v_wb.collaboration_enabled, FALSE) = TRUE
                  AND COALESCE(v_wb.presentation_mode, FALSE) = FALSE THEN
                IF COALESCE(v_wb.teacher_only_mode, FALSE) = FALSE
                   OR COALESCE((v_wb.default_permissions->>'students_can_draw')::BOOLEAN, TRUE) = TRUE THEN
                    v_effective := 'EDIT';
                ELSIF COALESCE((v_wb.default_permissions->>'students_can_annotate')::BOOLEAN, FALSE) = TRUE THEN
                    v_effective := 'ANNOTATE';
                ELSE
                    v_effective := 'VIEW';
                END IF;
            ELSE
                v_effective := 'VIEW';
            END IF;
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'allowed', v_effective != 'NONE',
        'permission', v_effective,
        'can_edit', v_effective IN ('OWNER', 'EDIT', 'ANNOTATE'),
        'can_manage_pages', v_effective = 'OWNER' OR v_is_privileged_admin,
        'can_manage_permissions', v_effective = 'OWNER' OR v_is_privileged_admin,
        'can_share', v_effective = 'OWNER' OR v_is_privileged_admin,
        'can_export', v_effective IN ('OWNER', 'EDIT', 'ANNOTATE', 'VIEW'),
        'assigned_area', v_assigned_area
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_list_whiteboards(
    p_institute_id UUID,
    p_session_id UUID DEFAULT NULL::UUID,
    p_user_id UUID DEFAULT NULL::UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_items JSONB;
    v_actor_id UUID := COALESCE(public.fn_resolve_meeting_actor_profile_id(p_user_id, p_institute_id), p_user_id);
    v_user_email TEXT;
    v_user_role TEXT := '';
    v_user_dept TEXT := '';
    v_plat_role TEXT := '';
    v_plat_dept TEXT := '';
BEGIN
    IF v_actor_id IS NOT NULL THEN
        SELECT email, LOWER(COALESCE(role, '')), LOWER(COALESCE(department, ''))
        INTO v_user_email, v_user_role, v_user_dept
        FROM public.profiles
        WHERE id = v_actor_id
        LIMIT 1;
    END IF;

    IF v_user_email IS NOT NULL OR p_user_id IS NOT NULL THEN
        SELECT LOWER(COALESCE(r.code, '')), LOWER(COALESCE(pu.department, ''))
        INTO v_plat_role, v_plat_dept
        FROM public.platform_users pu
        LEFT JOIN LATERAL (
            SELECT r2.code
            FROM public.platform_user_roles pur
            JOIN public.platform_roles r2 ON r2.id = pur.role_id
            WHERE pur.platform_user_id = pu.id AND COALESCE(pur.is_active, TRUE)
            ORDER BY r2.hierarchy_level ASC NULLS LAST
            LIMIT 1
        ) r ON TRUE
        WHERE (pu.id = p_user_id OR pu.id = v_actor_id OR (v_user_email IS NOT NULL AND LOWER(pu.email) = LOWER(v_user_email)))
          AND pu.deleted_at IS NULL
        LIMIT 1;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', wb.id,
            'session_id', wb.session_id,
            'institute_id', wb.institute_id,
            'title', COALESCE(wb.title, 'Class Whiteboard'),
            'description', COALESCE(wb.description, ''),
            'status', COALESCE(wb.status, 'ACTIVE'),
            'visibility', COALESCE(wb.visibility, 'private'),
            'owner_user_id', wb.owner_user_id,
            'created_by', wb.created_by,
            'owner_name', COALESCE(pr_own.full_name, pr_crt.full_name, 'Creator'),
            'is_owner', (
                v_actor_id IS NOT NULL AND (
                    wb.owner_user_id IN (v_actor_id, p_user_id)
                    OR wb.created_by IN (v_actor_id, p_user_id)
                )
            ),
            'is_shared', (
                COALESCE(wb.visibility, 'private') = 'shared'
                OR EXISTS (
                    SELECT 1 FROM public.whiteboard_shares ws
                    WHERE ws.whiteboard_id = wb.id
                      AND ws.revoked_at IS NULL
                      AND (ws.expires_at IS NULL OR ws.expires_at > NOW())
                )
                OR EXISTS (
                    SELECT 1 FROM public.whiteboard_permissions wp
                    WHERE wp.whiteboard_id = wb.id
                      AND wp.user_id IS DISTINCT FROM COALESCE(wb.owner_user_id, wb.created_by)
                )
            ),
            'is_shared_with_me', (
                NOT (
                    v_actor_id IS NOT NULL AND (
                        wb.owner_user_id IN (v_actor_id, p_user_id)
                        OR wb.created_by IN (v_actor_id, p_user_id)
                    )
                )
                AND (
                    COALESCE(wb.visibility, 'private') = 'shared'
                    OR EXISTS (
                        SELECT 1 FROM public.whiteboard_shares ws
                        WHERE ws.whiteboard_id = wb.id
                          AND ws.revoked_at IS NULL
                          AND (ws.expires_at IS NULL OR ws.expires_at > NOW())
                    )
                )
            ),
            'current_revision', COALESCE(wb.current_revision, 1),
            'teacher_only_mode', COALESCE(wb.teacher_only_mode, TRUE),
            'collaboration_enabled', COALESCE(wb.collaboration_enabled, TRUE),
            'presentation_mode', COALESCE(wb.presentation_mode, FALSE),
            'template_type', COALESCE(wb.template_type, 'blank'),
            'page_count', (SELECT COUNT(*) FROM public.whiteboard_pages wp WHERE wp.whiteboard_id = wb.id AND wp.deleted_at IS NULL),
            'object_count', (SELECT COUNT(*) FROM public.whiteboard_objects wo WHERE wo.whiteboard_id = wb.id AND wo.deleted_at IS NULL),
            'updated_at', wb.updated_at,
            'created_at', wb.created_at
        ) ORDER BY wb.updated_at DESC
    ), '[]'::jsonb) INTO v_items
    FROM public.live_class_whiteboards wb
    LEFT JOIN public.profiles pr_own ON pr_own.id = wb.owner_user_id
    LEFT JOIN public.profiles pr_crt ON pr_crt.id = wb.created_by
    WHERE wb.institute_id = p_institute_id
      AND wb.deleted_at IS NULL
      AND (p_session_id IS NULL OR wb.session_id = p_session_id)
      AND (
          p_user_id IS NULL
          -- 1. Creator / Owner always sees their own private and shared boards
          OR wb.owner_user_id IN (v_actor_id, p_user_id)
          OR wb.created_by IN (v_actor_id, p_user_id)
          -- 2. Live session context: active session participants see the session whiteboard
          OR (p_session_id IS NOT NULL AND wb.session_id = p_session_id)
          -- 3. Shared boards visible when explicitly shared or permitted
          OR (
              (
                  COALESCE(wb.visibility, 'private') = 'shared'
                  OR EXISTS (
                      SELECT 1 FROM public.whiteboard_shares ws0
                      WHERE ws0.whiteboard_id = wb.id
                        AND ws0.revoked_at IS NULL
                        AND (ws0.expires_at IS NULL OR ws0.expires_at > NOW())
                  )
              )
              AND (
                  -- Direct user permission / role permission
                  EXISTS (
                      SELECT 1 FROM public.whiteboard_permissions wpm
                      WHERE wpm.whiteboard_id = wb.id
                        AND (
                            wpm.user_id IN (v_actor_id, p_user_id)
                            OR (wpm.role_ref IS NOT NULL AND LOWER(wpm.role_ref) IN (v_user_role, v_plat_role))
                        )
                  )
                  -- Or active share record targeting this user, role, department, or link
                  OR EXISTS (
                      SELECT 1 FROM public.whiteboard_shares ws
                      WHERE ws.whiteboard_id = wb.id
                        AND ws.revoked_at IS NULL
                        AND (ws.expires_at IS NULL OR ws.expires_at > NOW())
                        AND (
                            ws.target_id IN (v_actor_id, p_user_id)
                            OR ws.share_type = 'link'
                            OR (ws.share_type IN ('role', 'department', 'role_department')
                                AND (
                                    LOWER(COALESCE(ws.target_label, '')) IN (v_user_role, v_user_dept, v_plat_role, v_plat_dept)
                                    OR (v_user_dept <> '' AND LOWER(COALESCE(ws.target_label, '')) LIKE '%' || v_user_dept || '%')
                                    OR (v_plat_dept <> '' AND LOWER(COALESCE(ws.target_label, '')) LIKE '%' || v_plat_dept || '%')
                                ))
                        )
                  )
                  -- Legacy session seed boards without user-specific shares remain visible to admins/teachers
                  OR (wb.session_id IS NOT NULL AND (
                      v_user_role IN ('super_admin', 'superadmin', 'admin', 'principal', 'director', 'teacher', 'partner_owner', 'partner_admin')
                      OR v_plat_role IN ('platform_owner', 'platform_super_admin', 'technical_admin', 'billing_manager')
                  ))
              )
          )
      );

    RETURN v_items;
END;
$$;

-- ============================================================================
-- 3. RBAC CATALOG & DEFAULT GRANTS FOR WHITEBOARD SHARE
--    Granted by default to Level 1 & Level 2 platform roles + institute admins/teachers
-- ============================================================================
INSERT INTO public.platform_permissions (
    id, permission_key, module_key, module_name, action, label, description,
    is_sensitive, display_order, portal, pillar, screen_key, tab_key, feature_key,
    resource_type, route_pattern, parent_key, available_scopes
) VALUES (
    '8f6a3b20-1c4e-4d58-9e1a-9b24e1f70a01'::UUID,
    'platform.meetings.feature.whiteboard_share',
    'meetings',
    'Meetings & Townhalls',
    'share',
    'Share Whiteboards',
    'Allows sharing whiteboards with team members, roles, departments, or generating share links.',
    FALSE,
    76,
    'ADMIN',
    'Command & Intelligence',
    'meetings.main',
    NULL,
    'whiteboard_share',
    'FEATURE',
    '/platform/meetings',
    'platform.meetings.read',
    ARRAY['PLATFORM', 'OWN']::TEXT[]
)
ON CONFLICT (permission_key) DO UPDATE SET
    label = EXCLUDED.label,
    description = EXCLUDED.description,
    feature_key = EXCLUDED.feature_key,
    resource_type = EXCLUDED.resource_type,
    parent_key = EXCLUDED.parent_key;

INSERT INTO public.platform_role_permissions (
    role_id, permission_id, permission_key, effect, scope_level
)
SELECT
    pr.id,
    pp.id,
    pp.permission_key,
    'allow',
    'PLATFORM'
FROM public.platform_roles pr
JOIN public.platform_permissions pp ON pp.permission_key = 'platform.meetings.feature.whiteboard_share'
WHERE pr.is_system_owner = TRUE
   OR COALESCE(pr.hierarchy_level, 99) <= 2
   OR UPPER(COALESCE(pr.code, '')) IN ('PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'TECHNICAL_ADMIN', 'BILLING_MANAGER', 'PARTNER_OWNER', 'PARTNER_ADMIN')
ON CONFLICT (role_id, permission_key) DO NOTHING;

INSERT INTO public.rbac_permission_catalog (
    id, permission_key, module_id, module_name, portal, pillar, screen_key,
    tab_key, feature_key, resource_type, action, label, description,
    route_pattern, parent_key, display_order, is_sensitive, available_scopes, endpoint_patterns
) VALUES (
    '8f6a3b20-1c4e-4d58-9e1a-9b24e1f70a02'::UUID,
    'live_classes.feature.whiteboard_share',
    'live_classes',
    'Live Class Management',
    'ADMIN',
    'Academic & Campus',
    'main',
    NULL,
    'whiteboard_share',
    'FEATURE',
    'whiteboard_share',
    'Share Whiteboards',
    'Share whiteboards with classes, sections, or individuals.',
    '/admin/live-classes',
    'live_classes.screen.main.view',
    534,
    FALSE,
    ARRAY['ALL_INSTITUTES', 'INSTITUTE', 'CAMPUS', 'DEPARTMENT', 'CLASS_SECTION', 'SELF']::TEXT[],
    '["/api/whiteboards/*/share", "/api/whiteboards/*/share/batch"]'::JSONB
)
ON CONFLICT (permission_key) DO UPDATE SET
    label = EXCLUDED.label,
    description = EXCLUDED.description,
    feature_key = EXCLUDED.feature_key,
    endpoint_patterns = EXCLUDED.endpoint_patterns;

INSERT INTO public.rbac_role_permissions (
    role_id, permission_key, effect, scope_level, is_draft
)
SELECT
    ar.id,
    'live_classes.feature.whiteboard_share',
    'allow',
    'INSTITUTE',
    draft_flag.is_draft
FROM public.app_roles ar
CROSS JOIN (VALUES (FALSE), (TRUE)) AS draft_flag(is_draft)
WHERE (
        (COALESCE(ar.level, 99) <= 2 AND UPPER(COALESCE(ar.code, '')) <> 'STAFF')
        OR LOWER(COALESCE(ar.name, '')) IN (
            'super_admin', 'admin', 'principal', 'partner_owner', 'partner_admin',
            'director', 'campus_administrator', 'department_head', 'teacher'
        )
    )
ON CONFLICT (role_id, permission_key, is_draft) DO NOTHING;


COMMIT;