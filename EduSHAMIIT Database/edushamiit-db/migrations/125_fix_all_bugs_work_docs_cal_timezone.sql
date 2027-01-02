-- Migration 125: Fix Work Management (XP detail, Backlog reorder & parent preservation, Links/Children detail, My Work Summary user scoping),
-- Documents (JPG/PNG filter & nightly expiry auto-trash), and Calendar (duplicate name guard & delete partner scoping).

BEGIN;

-- ============================================================================
-- 1. WORK MANAGEMENT: DEFENSIVE COLUMNS & TIMESTAMPTZ HELPER
-- ============================================================================
DO $$
BEGIN
    IF to_regclass('public.platform_work_items') IS NOT NULL THEN
        ALTER TABLE public.platform_work_items
            ADD COLUMN IF NOT EXISTS xp_reward INTEGER NOT NULL DEFAULT 0,
            ADD COLUMN IF NOT EXISTS xp_disbursed BOOLEAN NOT NULL DEFAULT FALSE,
            ADD COLUMN IF NOT EXISTS xp_disbursed_at TIMESTAMPTZ,
            ADD COLUMN IF NOT EXISTS xp_disbursed_total INTEGER NOT NULL DEFAULT 0,
            ADD COLUMN IF NOT EXISTS xp_disbursed_per_member INTEGER NOT NULL DEFAULT 0,
            ADD COLUMN IF NOT EXISTS xp_disbursed_count INTEGER NOT NULL DEFAULT 0;
    END IF;
END $$;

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

-- ============================================================================
-- 2. FIX sp_get_work_management_overview (Admin / Institute ERP My Work Summary)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.sp_get_work_management_overview(
    p_institute_id uuid,
    p_board_id uuid DEFAULT NULL::uuid,
    p_sprint_id uuid DEFAULT NULL::uuid,
    p_user_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_is_restricted BOOLEAN := public.fn_is_work_restricted_user(p_institute_id, p_user_id);
    v_total INT := 0;
    v_new INT := 0;
    v_active INT := 0;
    v_resolved INT := 0;
    v_completed INT := 0;
    v_overdue INT := 0;
    v_assigned_to_me INT := 0;
    v_created_by_me INT := 0;
    v_my_overdue INT := 0;
    v_my_due_this_week INT := 0;
    v_by_type JSONB;
    v_by_category JSONB;
    v_recent_activity JSONB;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('NEW', 'OPEN', 'PLANNED', 'NOT_STARTED', 'TODO', 'BACKLOG')),
        COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'DOING', 'WORKING')),
        COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('RESOLVED', 'REVIEW', 'IN_REVIEW', 'TESTING', 'QA', 'CODE_REVIEW')),
        COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('COMPLETED', 'DONE', 'CLOSED')),
        COUNT(*) FILTER (WHERE public.fn_is_work_item_overdue(due_date, status))
    INTO v_total, v_new, v_active, v_resolved, v_completed, v_overdue
    FROM public.work_items
    WHERE institute_id = p_institute_id
      AND is_archived = FALSE
      AND deleted_at IS NULL
      AND (v_is_restricted OR UPPER(COALESCE(work_type, 'TASK')) <> 'EPIC')
      AND (p_board_id IS NULL OR board_id = p_board_id)
      AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id)
      AND (NOT v_is_restricted OR id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc));

    IF p_user_id IS NOT NULL THEN
        SELECT
            COUNT(DISTINCT w.id) FILTER (WHERE a.user_id IS NOT NULL),
            COUNT(DISTINCT w.id) FILTER (WHERE w.reporter_id = p_user_id OR w.created_by = p_user_id),
            COUNT(DISTINCT w.id) FILTER (WHERE (a.user_id IS NOT NULL OR w.reporter_id = p_user_id OR w.created_by = p_user_id) AND public.fn_is_work_item_overdue(w.due_date, w.status)),
            COUNT(DISTINCT w.id) FILTER (WHERE (a.user_id IS NOT NULL OR w.reporter_id = p_user_id OR w.created_by = p_user_id) AND public.fn_is_work_item_due_this_week(w.due_date, w.status))
        INTO v_assigned_to_me, v_created_by_me, v_my_overdue, v_my_due_this_week
        FROM public.work_items w
        LEFT JOIN public.work_item_assignees a ON a.work_item_id = w.id AND a.user_id = p_user_id
        WHERE w.institute_id = p_institute_id
          AND w.is_archived = FALSE
          AND w.deleted_at IS NULL
          AND (v_is_restricted OR UPPER(COALESCE(w.work_type, 'TASK')) <> 'EPIC')
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc));
    END IF;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'type', INITCAP(sub.wt),
        'name', UPPER(sub.wt),
        'count', sub.cnt,
        'percentage', CASE WHEN v_total > 0 THEN ROUND((sub.cnt::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END,
        'color', CASE UPPER(sub.wt)
            WHEN 'HOMEWORK' THEN '#10B981'
            WHEN 'ASSIGNMENT' THEN '#06B6D4'
            WHEN 'STORY' THEN '#8B5CF6'
            WHEN 'BUG' THEN '#EF4444'
            WHEN 'EPIC' THEN '#EC4899'
            WHEN 'TASK' THEN '#3B82F6'
            ELSE '#6B7280'
        END
    ) ORDER BY sub.cnt DESC), '[]'::jsonb)
    INTO v_by_type
    FROM (
        SELECT COALESCE(NULLIF(TRIM(w.work_type), ''), 'TASK') AS wt, COUNT(*) AS cnt
        FROM public.work_items w
        WHERE w.institute_id = p_institute_id
          AND w.is_archived = FALSE
          AND w.deleted_at IS NULL
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))
        GROUP BY COALESCE(NULLIF(TRIM(w.work_type), ''), 'TASK')
    ) sub;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'category', sub.cat,
        'name', sub.cat,
        'count', sub.cnt
    ) ORDER BY sub.cnt DESC), '[]'::jsonb)
    INTO v_by_category
    FROM (
        SELECT COALESCE(NULLIF(TRIM(w.category), ''), 'General') AS cat, COUNT(*) AS cnt
        FROM public.work_items w
        WHERE w.institute_id = p_institute_id
          AND w.is_archived = FALSE
          AND w.deleted_at IS NULL
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))
        GROUP BY COALESCE(NULLIF(TRIM(w.category), ''), 'General')
    ) sub;

    SELECT COALESCE(jsonb_agg(sub.act), '[]'::jsonb)
    INTO v_recent_activity
    FROM (
        SELECT jsonb_build_object(
            'actor_name', COALESCE(pr.full_name, 'System'),
            'action', COALESCE(l.message, COALESCE(l.action_type, 'updated') || ' on ' || COALESCE(w.item_number, 'item')),
            'time_ago', CASE
                WHEN EXTRACT(EPOCH FROM (NOW() - l.created_at)) < 60 THEN 'just now'
                WHEN EXTRACT(EPOCH FROM (NOW() - l.created_at)) < 3600 THEN FLOOR(EXTRACT(EPOCH FROM (NOW() - l.created_at)) / 60)::INT || ' min ago'
                WHEN EXTRACT(EPOCH FROM (NOW() - l.created_at)) < 86400 THEN FLOOR(EXTRACT(EPOCH FROM (NOW() - l.created_at)) / 3600)::INT || ' hr ago'
                ELSE FLOOR(EXTRACT(EPOCH FROM (NOW() - l.created_at)) / 86400)::INT || 'd ago'
            END,
            'avatar', COALESCE(pr.avatar_url, '')
        ) AS act
        FROM public.work_item_activity_logs l
        JOIN public.work_items w ON w.id = l.work_item_id AND w.deleted_at IS NULL
        LEFT JOIN public.profiles pr ON pr.id = l.actor_id
        WHERE w.institute_id = p_institute_id
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc))
        ORDER BY l.created_at DESC
        LIMIT 10
    ) sub;

    RETURN jsonb_build_object(
        'board_id', p_board_id,
        'kpis', jsonb_build_object(
            'total', v_total,
            'new', v_new, 'new_count', v_new,
            'active', v_active, 'active_count', v_active,
            'resolved', v_resolved, 'resolved_count', v_resolved,
            'completed', v_completed, 'completed_count', v_completed,
            'overdue', v_overdue, 'overdue_count', v_overdue
        ),
        'my_work_summary', jsonb_build_object(
            'assigned_to_me', v_assigned_to_me,
            'created_by_me', v_created_by_me,
            'overdue', v_my_overdue,
            'due_this_week', v_my_due_this_week
        ),
        'overall_progress', jsonb_build_object(
            'total', v_total,
            'completed', v_completed,
            'percentage', CASE WHEN v_total > 0 THEN ROUND((v_completed::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END,
            'new', jsonb_build_object('count', v_new, 'percentage', CASE WHEN v_total > 0 THEN ROUND((v_new::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END),
            'active', jsonb_build_object('count', v_active, 'percentage', CASE WHEN v_total > 0 THEN ROUND((v_active::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END),
            'resolved', jsonb_build_object('count', v_resolved, 'percentage', CASE WHEN v_total > 0 THEN ROUND((v_resolved::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END),
            'completed_breakdown', jsonb_build_object('count', v_completed, 'percentage', CASE WHEN v_total > 0 THEN ROUND((v_completed::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END)
        ),
        'work_by_type', v_by_type,
        'work_by_category', v_by_category,
        'recent_activity', v_recent_activity
    );
END;
$$;

-- ============================================================================
-- 3. PARTNER / PLATFORM COMPAT WORK & CALENDAR SPs (Guarded if platform tables exist)
-- ============================================================================
DO $$
BEGIN
    IF to_regclass('public.platform_work_items') IS NOT NULL THEN
        EXECUTE $fn$
        CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_upsert_item(
            p_item_id UUID DEFAULT NULL::UUID,
            p_payload JSONB DEFAULT '{}'::JSONB,
            p_actor_id UUID DEFAULT NULL::UUID,
            p_partner_id UUID DEFAULT NULL::UUID,
            p_is_root BOOLEAN DEFAULT FALSE
        )
        RETURNS JSONB
        LANGUAGE plpgsql
        AS $body$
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
            v_rank DOUBLE PRECISION := (NULLIF(TRIM(COALESCE(p_payload->>'rank', p_payload->>'new_rank', '')), ''))::DOUBLE PRECISION;
            v_should_update_parent BOOLEAN := (
                (p_payload ? 'parent_id' AND NULLIF(TRIM(COALESCE(p_payload->>'parent_id', '')), '') IS NOT NULL)
                OR LOWER(COALESCE(p_payload->>'clear_parent', 'false')) = 'true'
                OR (p_payload ? 'title' AND p_payload ? 'parent_id')
            );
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
                SELECT 1 FROM public.platform_work_items WHERE id = v_parent_id AND deleted_at IS NULL AND (p_is_root = TRUE OR partner_id = p_partner_id)
            ) THEN
                v_parent_id := NULL;
            END IF;
            IF LOWER(COALESCE(p_payload->>'clear_parent', 'false')) = 'true' THEN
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
                WHEN 'BACKLOG' THEN 'backlog' WHEN 'NEW' THEN 'todo' WHEN 'TODO' THEN 'todo'
                WHEN 'TO_DO' THEN 'todo' WHEN 'OPEN' THEN 'todo'
                WHEN 'ACTIVE' THEN 'in_progress' WHEN 'IN_PROGRESS' THEN 'in_progress' WHEN 'WORKING' THEN 'in_progress'
                WHEN 'RESOLVED' THEN 'in_review' WHEN 'REVIEW' THEN 'in_review' WHEN 'IN_REVIEW' THEN 'in_review'
                WHEN 'COMPLETED' THEN 'done' WHEN 'DONE' THEN 'done' WHEN 'CLOSED' THEN 'done'
                WHEN 'BLOCKED' THEN 'blocked'
                ELSE 'todo'
            END;
            v_type := CASE v_raw_type
                WHEN 'EPIC' THEN 'epic' WHEN 'STORY' THEN 'story' WHEN 'FEATURE' THEN 'story'
                WHEN 'BUG' THEN 'bug' WHEN 'ISSUE' THEN 'incident' WHEN 'INCIDENT' THEN 'incident'
                ELSE 'task'
            END;
            v_prio := CASE v_raw_prio
                WHEN 'LOW' THEN 'low' WHEN 'HIGH' THEN 'high'
                WHEN 'URGENT' THEN 'critical' WHEN 'CRITICAL' THEN 'critical'
                ELSE 'medium'
            END;

            IF v_id IS NULL THEN
                v_id := gen_random_uuid();
                v_code := 'PLAT-' || UPPER(SUBSTRING(REPLACE(v_id::TEXT, '-', '') FROM 1 FOR 6));
                INSERT INTO public.platform_work_items (
                    id, item_code, title, description, item_type, status, priority, category, severity,
                    board_id, sprint_id, team_id, parent_id, assignee_id, assignee_ids, reporter_id,
                    partner_id, story_points, xp_reward, rank, estimated_hours, remaining_hours, progress_percentage, start_date, due_date, tags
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
                    COALESCE(v_rank, 1000.0),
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
                    parent_id = CASE WHEN v_should_update_parent THEN v_parent_id ELSE parent_id END,
                    assignee_id = CASE WHEN (p_payload ? 'assignee_id' OR p_payload ? 'assignee_ids') THEN v_assignee_id ELSE assignee_id END,
                    assignee_ids = CASE WHEN (p_payload ? 'assignee_id' OR p_payload ? 'assignee_ids') THEN v_assignee_ids ELSE assignee_ids END,
                    rank = COALESCE(v_rank, rank),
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
            RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'xp_reward', COALESCE(v_xp_reward, 0));
        END;
        $body$;
        $fn$;

        EXECUTE $fn$
        CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_item_detail(p_item_id uuid)
        RETURNS jsonb
        LANGUAGE plpgsql
        AS $body$
        DECLARE
            v_item JSONB;
            v_comments JSONB;
            v_checklists JSONB;
            v_attachments JSONB;
            v_children JSONB := '[]'::jsonb;
            v_dependencies JSONB := '[]'::jsonb;
        BEGIN
            SELECT jsonb_build_object(
                'id', w.id,
                'item_number', w.item_code,
                'title', w.title,
                'description', COALESCE(w.description, ''),
                'work_type', UPPER(COALESCE(w.item_type, 'TASK')),
                'priority', UPPER(COALESCE(w.priority, 'MEDIUM')),
                'status', CASE UPPER(REPLACE(TRIM(COALESCE(w.status, 'TODO')), ' ', '_'))
                    WHEN 'TODO' THEN 'NEW' WHEN 'BACKLOG' THEN 'NEW' WHEN 'OPEN' THEN 'NEW' WHEN 'PLANNED' THEN 'NEW'
                    WHEN 'IN_PROGRESS' THEN 'ACTIVE' WHEN 'WORKING' THEN 'ACTIVE' WHEN 'DOING' THEN 'ACTIVE'
                    WHEN 'IN_REVIEW' THEN 'RESOLVED' WHEN 'REVIEW' THEN 'RESOLVED'
                    WHEN 'DONE' THEN 'COMPLETED' WHEN 'CLOSED' THEN 'COMPLETED'
                    ELSE UPPER(COALESCE(w.status, 'NEW'))
                END,
                'category', COALESCE(NULLIF(TRIM(w.category), ''), 'General'),
                'progress_percentage', COALESCE(w.progress_percentage, 0),
                'rank', COALESCE(w.rank, 1000.0),
                'estimated_hours', COALESCE(w.estimated_hours, 0),
                'remaining_hours', COALESCE(w.remaining_hours, 0),
                'actual_hours', COALESCE(w.actual_hours, 0),
                'story_points', COALESCE(w.story_points, 2),
                'severity', COALESCE(w.severity, 'Medium'),
                'xp_reward', COALESCE(w.xp_reward, 0),
                'xp_disbursed', COALESCE(w.xp_disbursed, FALSE),
                'xp_disbursed_at', w.xp_disbursed_at,
                'xp_disbursed_total', COALESCE(w.xp_disbursed_total, 0),
                'xp_disbursed_per_member', COALESCE(w.xp_disbursed_per_member, 0),
                'xp_disbursed_count', COALESCE(w.xp_disbursed_count, 0),
                'board_id', w.board_id,
                'board_name', COALESCE(b.name, 'Institute Work Board'),
                'sprint_id', w.sprint_id,
                'team_id', w.team_id,
                'team_name', t.name,
                'parent_id', w.parent_id,
                'parent_code', pw.item_code,
                'parent_title', pw.title,
                'reporter_id', w.reporter_id,
                'start_date', w.start_date,
                'due_date', w.due_date,
                'is_overdue', public.fn_is_work_item_overdue(w.due_date, w.status),
                'reporter_name', COALESCE(ur.full_name, 'Platform Owner'),
                'assignees', COALESCE(
                    CASE
                        WHEN COALESCE(array_length(w.assignee_ids, 1), 0) > 0 THEN (
                            SELECT jsonb_agg(jsonb_build_object(
                                'user_id', u2.id, 'id', u2.id,
                                'full_name', COALESCE(u2.full_name, 'Staff'),
                                'email', u2.email, 'avatar_url', u2.avatar_url
                            ))
                            FROM public.platform_users u2
                            WHERE u2.id = ANY(w.assignee_ids) AND u2.deleted_at IS NULL
                        )
                        WHEN w.assignee_id IS NOT NULL AND ua.id IS NOT NULL AND ua.deleted_at IS NULL THEN jsonb_build_array(jsonb_build_object(
                            'user_id', ua.id, 'id', ua.id,
                            'full_name', COALESCE(ua.full_name, 'Staff'),
                            'email', ua.email, 'avatar_url', ua.avatar_url
                        ))
                        ELSE '[]'::jsonb
                    END,
                    '[]'::jsonb
                ),
                'comments_count', (SELECT COUNT(*) FROM public.platform_work_comments cm WHERE cm.work_item_id = w.id),
                'checklist_total', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id),
                'checklist_completed', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id AND ch.is_completed),
                'labels', COALESCE(to_jsonb(w.tags), '[]'::jsonb),
                'created_at', w.created_at,
                'updated_at', w.updated_at
            ) INTO v_item
            FROM public.platform_work_items w
            LEFT JOIN public.platform_work_boards b ON b.id = w.board_id
            LEFT JOIN public.platform_work_teams t ON t.id = w.team_id
            LEFT JOIN public.platform_work_items pw ON pw.id = w.parent_id AND pw.deleted_at IS NULL
            LEFT JOIN public.platform_users ua ON ua.id = w.assignee_id
            LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
            WHERE w.id = p_item_id AND w.deleted_at IS NULL
            LIMIT 1;
            IF v_item IS NULL THEN RETURN NULL; END IF;

            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'id', c.id, 'work_item_id', c.work_item_id, 'author_id', c.author_id,
                'comment_text', c.comment, 'content', c.comment, 'comment', c.comment, 'created_at', c.created_at,
                'author_name', COALESCE(NULLIF(TRIM(u.full_name), ''), NULLIF(TRIM(u.email), ''), 'Team Member'),
                'author_avatar', u.avatar_url
            ) ORDER BY c.created_at ASC), '[]'::jsonb)
            INTO v_comments
            FROM public.platform_work_comments c
            LEFT JOIN public.platform_users u ON u.id = c.author_id
            WHERE c.work_item_id = p_item_id;

            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'id', ch.id, 'work_item_id', ch.work_item_id, 'title', ch.title,
                'is_completed', ch.is_completed, 'sort_order', ch.sort_order, 'created_at', ch.created_at
            ) ORDER BY ch.sort_order ASC, ch.created_at ASC), '[]'::jsonb)
            INTO v_checklists
            FROM public.platform_work_checklists ch WHERE ch.work_item_id = p_item_id;

            v_attachments := COALESCE(public.fn_platform_compat_work_attachments_list(p_item_id), '[]'::jsonb);

            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'id', ch.id,
                'item_number', ch.item_code,
                'title', ch.title,
                'work_type', UPPER(COALESCE(ch.item_type, 'TASK')),
                'priority', UPPER(COALESCE(ch.priority, 'MEDIUM')),
                'status', CASE UPPER(REPLACE(TRIM(COALESCE(ch.status, 'TODO')), ' ', '_'))
                    WHEN 'TODO' THEN 'NEW' WHEN 'BACKLOG' THEN 'NEW' WHEN 'OPEN' THEN 'NEW' WHEN 'PLANNED' THEN 'NEW'
                    WHEN 'IN_PROGRESS' THEN 'ACTIVE' WHEN 'WORKING' THEN 'ACTIVE' WHEN 'DOING' THEN 'ACTIVE'
                    WHEN 'IN_REVIEW' THEN 'RESOLVED' WHEN 'REVIEW' THEN 'RESOLVED'
                    WHEN 'DONE' THEN 'COMPLETED' WHEN 'CLOSED' THEN 'COMPLETED'
                    ELSE UPPER(COALESCE(ch.status, 'NEW'))
                END,
                'progress_percentage', COALESCE(ch.progress_percentage, 0),
                'parent_id', ch.parent_id,
                'xp_reward', COALESCE(ch.xp_reward, 0)
            ) ORDER BY ch.rank ASC, ch.item_code ASC), '[]'::jsonb)
            INTO v_children
            FROM public.platform_work_items ch
            WHERE ch.deleted_at IS NULL
              AND (
                  ch.parent_id = p_item_id
                  OR EXISTS (
                      SELECT 1 FROM public.platform_work_item_links lnk
                      WHERE lnk.source_item_id = p_item_id
                        AND lnk.target_item_id = ch.id
                        AND UPPER(COALESCE(lnk.link_type, '')) IN ('CHILD', 'SUBTASK')
                  )
              );

            IF to_regclass('public.platform_work_item_links') IS NOT NULL THEN
                SELECT COALESCE(jsonb_agg(jsonb_build_object(
                    'id', lnk.id,
                    'linked_item_id', tw.id,
                    'item_number', tw.item_code,
                    'title', tw.title,
                    'work_type', UPPER(COALESCE(tw.item_type, 'TASK')),
                    'status', CASE UPPER(REPLACE(TRIM(COALESCE(tw.status, 'TODO')), ' ', '_'))
                        WHEN 'TODO' THEN 'NEW' WHEN 'BACKLOG' THEN 'NEW' WHEN 'OPEN' THEN 'NEW' WHEN 'PLANNED' THEN 'NEW'
                        WHEN 'IN_PROGRESS' THEN 'ACTIVE' WHEN 'WORKING' THEN 'ACTIVE' WHEN 'DOING' THEN 'ACTIVE'
                        WHEN 'IN_REVIEW' THEN 'RESOLVED' WHEN 'REVIEW' THEN 'RESOLVED'
                        WHEN 'DONE' THEN 'COMPLETED' WHEN 'CLOSED' THEN 'COMPLETED'
                        ELSE UPPER(COALESCE(tw.status, 'NEW'))
                    END,
                    'dependency_type', UPPER(COALESCE(lnk.link_type, 'RELATED')),
                    'notes', lnk.notes
                ) ORDER BY lnk.created_at DESC), '[]'::jsonb)
                INTO v_dependencies
                FROM public.platform_work_item_links lnk
                JOIN public.platform_work_items tw ON tw.id = lnk.target_item_id AND tw.deleted_at IS NULL
                WHERE lnk.source_item_id = p_item_id
                  AND UPPER(COALESCE(lnk.link_type, '')) NOT IN ('CHILD', 'SUBTASK');
            END IF;

            RETURN v_item || jsonb_build_object(
                'comments', v_comments, 'checklists', v_checklists, 'attachments', v_attachments,
                'attachments_count', CASE WHEN jsonb_typeof(v_attachments) = 'array' THEN jsonb_array_length(v_attachments) ELSE 0 END,
                'activity', '[]'::jsonb, 'activity_logs', '[]'::jsonb,
                'children', v_children, 'dependencies', v_dependencies
            );
        END;
        $body$;
        $fn$;

        EXECUTE $fn$
        CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_overview(
            p_user_id uuid,
            p_board_id uuid DEFAULT NULL::uuid,
            p_sprint_id uuid DEFAULT NULL::uuid,
            p_partner_id uuid DEFAULT NULL::uuid,
            p_is_root boolean DEFAULT false
        )
        RETURNS jsonb
        LANGUAGE plpgsql
        AS $body$
        DECLARE
            v_uid UUID := COALESCE(public.fn_resolve_platform_user_id(p_user_id), p_user_id);
            v_tot INT := 0; v_new INT := 0; v_act INT := 0; v_rev INT := 0; v_done INT := 0; v_ovd INT := 0;
            v_mine INT := 0; v_created INT := 0; v_my_ovd INT := 0; v_my_week INT := 0;
            v_by_type JSONB; v_by_cat JSONB; v_recent JSONB;
        BEGIN
            SELECT
                COUNT(*),
                COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('NEW', 'BACKLOG', 'TODO', 'OPEN', 'PLANNED')),
                COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING', 'DOING')),
                COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('REVIEW', 'IN_REVIEW', 'RESOLVED', 'TESTING', 'QA', 'CODE_REVIEW')),
                COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('DONE', 'COMPLETED', 'CLOSED')),
                COUNT(*) FILTER (WHERE public.fn_is_work_item_overdue(due_date, status)),
                COUNT(*) FILTER (WHERE assignee_id = v_uid OR v_uid = ANY(assignee_ids) OR assignee_id = p_user_id OR p_user_id = ANY(assignee_ids)),
                COUNT(*) FILTER (WHERE reporter_id = v_uid OR reporter_id = p_user_id),
                COUNT(*) FILTER (WHERE (assignee_id = v_uid OR v_uid = ANY(assignee_ids) OR assignee_id = p_user_id OR p_user_id = ANY(assignee_ids) OR reporter_id = v_uid OR reporter_id = p_user_id)
                                   AND public.fn_is_work_item_overdue(due_date, status)),
                COUNT(*) FILTER (WHERE (assignee_id = v_uid OR v_uid = ANY(assignee_ids) OR assignee_id = p_user_id OR p_user_id = ANY(assignee_ids) OR reporter_id = v_uid OR reporter_id = p_user_id)
                                   AND public.fn_is_work_item_due_this_week(due_date, status))
            INTO v_tot, v_new, v_act, v_rev, v_done, v_ovd, v_mine, v_created, v_my_ovd, v_my_week
            FROM public.platform_work_items
            WHERE deleted_at IS NULL
              AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
              AND (p_board_id IS NULL OR board_id = p_board_id)
              AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id);

            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'type', INITCAP(s.item_type),
                'name', UPPER(s.item_type),
                'count', s.cnt,
                'percentage', CASE WHEN v_tot > 0 THEN ROUND((s.cnt::numeric / v_tot::numeric) * 100) ELSE 0 END,
                'color', CASE LOWER(s.item_type)
                    WHEN 'task' THEN '#3B82F6' WHEN 'story' THEN '#38BDF8'
                    WHEN 'bug' THEN '#EF4444' WHEN 'epic' THEN '#8B5CF6'
                    ELSE '#94A3B8'
                END
            ) ORDER BY s.cnt DESC), '[]'::jsonb)
            INTO v_by_type
            FROM (
                SELECT LOWER(COALESCE(NULLIF(TRIM(item_type), ''), 'task')) AS item_type, COUNT(*) AS cnt
                FROM public.platform_work_items
                WHERE deleted_at IS NULL
                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
                  AND (p_board_id IS NULL OR board_id = p_board_id)
                  AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id)
                GROUP BY LOWER(COALESCE(NULLIF(TRIM(item_type), ''), 'task'))
            ) s;

            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'category', c.category_name, 'name', c.category_name, 'count', c.cnt
            ) ORDER BY c.cnt DESC), '[]'::jsonb)
            INTO v_by_cat
            FROM (
                SELECT COALESCE(NULLIF(TRIM(category), ''), 'Infrastructure') AS category_name, COUNT(*) AS cnt
                FROM public.platform_work_items
                WHERE deleted_at IS NULL
                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
                  AND (p_board_id IS NULL OR board_id = p_board_id)
                  AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id)
                GROUP BY COALESCE(NULLIF(TRIM(category), ''), 'Infrastructure')
            ) c;

            SELECT COALESCE(jsonb_agg(act_obj), '[]'::jsonb)
            INTO v_recent
            FROM (
                SELECT jsonb_build_object(
                    'actor_name', sub.actor_name,
                    'action', sub.action_text,
                    'time_ago', CASE
                        WHEN EXTRACT(EPOCH FROM (NOW() - sub.ts)) < 60 THEN 'just now'
                        WHEN EXTRACT(EPOCH FROM (NOW() - sub.ts)) < 3600 THEN FLOOR(EXTRACT(EPOCH FROM (NOW() - sub.ts)) / 60)::INT || ' min ago'
                        WHEN EXTRACT(EPOCH FROM (NOW() - sub.ts)) < 86400 THEN FLOOR(EXTRACT(EPOCH FROM (NOW() - sub.ts)) / 3600)::INT || ' hr ago'
                        ELSE FLOOR(EXTRACT(EPOCH FROM (NOW() - sub.ts)) / 86400)::INT || 'd ago'
                    END,
                    'avatar', COALESCE(sub.avatar_url, ''),
                    'created_at', sub.ts
                ) AS act_obj
                FROM (
                    SELECT
                        COALESCE(pu.full_name, 'Platform Staff') AS actor_name,
                        'commented on ' || w.item_code || ': "' || LEFT(c.comment, 70) || '"' AS action_text,
                        c.created_at AS ts,
                        COALESCE(pu.avatar_url, '') AS avatar_url
                    FROM public.platform_work_comments c
                    JOIN public.platform_work_items w ON w.id = c.work_item_id AND w.deleted_at IS NULL
                    LEFT JOIN public.platform_users pu ON pu.id = c.author_id
                    WHERE (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
                      AND (p_board_id IS NULL OR w.board_id = p_board_id)
                      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
                    UNION ALL
                    SELECT
                        COALESCE(pu.full_name, 'System') AS actor_name,
                        CASE
                            WHEN w.updated_at > w.created_at + INTERVAL '5 seconds'
                                THEN 'updated ' || w.item_code || ' (' || UPPER(REPLACE(w.status, '_', ' ')) || ')'
                            ELSE 'created ' || w.item_code || ' - ' || LEFT(w.title, 65)
                        END AS action_text,
                        w.updated_at AS ts,
                        COALESCE(pu.avatar_url, '') AS avatar_url
                    FROM public.platform_work_items w
                    LEFT JOIN public.platform_users pu ON pu.id = COALESCE(w.assignee_id, w.reporter_id)
                    WHERE w.deleted_at IS NULL
                      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
                      AND (p_board_id IS NULL OR w.board_id = p_board_id)
                      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
                ) sub
                ORDER BY sub.ts DESC
                LIMIT 8
            ) ordered_acts;

            RETURN jsonb_build_object(
                'kpis', jsonb_build_object(
                    'total', v_tot, 'new', v_new, 'new_count', v_new,
                    'active', v_act, 'active_count', v_act, 'resolved', v_rev, 'resolved_count', v_rev,
                    'completed', v_done, 'completed_count', v_done, 'overdue', v_ovd, 'overdue_count', v_ovd
                ),
                'overall_progress', jsonb_build_object(
                    'total', v_tot, 'completed', v_done,
                    'percentage', CASE WHEN v_tot > 0 THEN ROUND((v_done::numeric / v_tot::numeric) * 100) ELSE 0 END
                ),
                'my_work_summary', jsonb_build_object(
                    'assigned_to_me', v_mine,
                    'created_by_me', v_created,
                    'overdue', v_my_ovd,
                    'due_this_week', v_my_week
                ),
                'work_by_type', v_by_type,
                'work_by_category', v_by_cat,
                'recent_activity', v_recent
            );
        END;
        $body$;
        $fn$;
    END IF;
END $$;

-- ============================================================================
-- 4. DOCUMENTS: JPG/PNG FILTER GROUPING & NIGHTLY EXPIRY AUTO-TRASH SP
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_documents_list_page(
    p_institute_id TEXT,
    p_user_id UUID,
    p_tab TEXT DEFAULT 'all',
    p_folder_id UUID DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_file_type TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_owner_id UUID DEFAULT NULL,
    p_approval_status TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 12
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_tab TEXT := COALESCE(NULLIF(LOWER(TRIM(p_tab)), ''), 'all');
    v_inc_del BOOLEAN := (v_tab = 'trash');
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(p_sort_by)), ''), 'created_at');
    v_sd TEXT := CASE WHEN LOWER(COALESCE(p_sort_order, 'desc')) = 'asc' THEN 'ASC' ELSE 'DESC' END;
    v_page INT := GREATEST(COALESCE(p_page, 1), 1);
    v_ps INT := LEAST(GREATEST(COALESCE(p_page_size, 12), 1), 100);
    v_off INT := (v_page - 1) * v_ps;
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_cat TEXT := NULLIF(LOWER(TRIM(COALESCE(p_category, ''))), '');
    v_ft TEXT := NULLIF(UPPER(TRIM(COALESCE(p_file_type, ''))), '');
    v_dept TEXT := NULLIF(LOWER(TRIM(COALESCE(p_department, ''))), '');
    v_appr TEXT := NULLIF(LOWER(TRIM(COALESCE(p_approval_status, ''))), '');
    v_owner_ids UUID[];
    v_total INT := 0;
    v_items JSONB := '[]'::jsonb;
    v_cat_counts JSONB := '{}'::jsonb;
BEGIN
    IF v_cat = 'all' THEN v_cat := NULL; END IF;
    IF v_ft = 'ALL' THEN v_ft := NULL; END IF;
    IF v_dept = 'all' THEN v_dept := NULL; END IF;
    IF v_appr = 'all' THEN v_appr := NULL; END IF;

    IF p_owner_id IS NOT NULL THEN
        SELECT COALESCE(ctx.actor_ids, ARRAY[p_owner_id])
        INTO v_owner_ids
        FROM public.fn_doc_user_effective_context(p_institute_id, p_owner_id) ctx;
    END IF;

    WITH acc AS MATERIALIZED (
        SELECT
            a.document_id, a.permission_level, a.allow_download, a.allow_print, a.is_owner, a.is_shared_with_me
        FROM public.fn_user_accessible_documents(p_institute_id, p_user_id, v_inc_del) a
    ),
    cat_agg AS (
        SELECT LOWER(COALESCE(d.category, 'others')) AS cat, COUNT(*)::int AS cnt
        FROM acc
        JOIN public.user_documents d ON d.id = acc.document_id
        WHERE d.institute_id = p_institute_id
          AND (v_inc_del = TRUE OR COALESCE(d.is_deleted, FALSE) = FALSE)
        GROUP BY 1
    ),
    filtered AS (
        SELECT
            d.id, d.institute_id, d.owner_id, d.folder_id, d.title, d.description, d.category,
            d.file_url, d.file_name, d.file_size, d.mime_type, d.storage_path,
            (d.content IS NOT NULL AND length(d.content) > 0) AS has_content,
            d.department, d.tags, d.file_type, d.access_type, d.approval_status, d.approval_notes,
            d.version_number, d.is_starred, d.is_archived, d.is_deleted, d.deleted_at,
            d.expiry_date, d.download_count, d.preview_count, d.created_at, d.updated_at,
            d.versions_count, d.shares_count,
            d.storage_driver, d.storage_profile_id, d.storage_bucket, d.remote_key, d.checksum_sha256, d.storage_sync_status,
            f.name AS folder_name,
            COALESCE(p.full_name, pu.full_name, 'User') AS owner_name,
            COALESCE(p.role, CASE WHEN pu.is_platform_owner THEN 'platform_owner' ELSE 'member' END) AS owner_role,
            p.avatar_url AS owner_avatar,
            (fav.id IS NOT NULL) AS user_has_starred,
            acc.permission_level AS current_user_permission,
            acc.allow_download,
            acc.allow_print,
            acc.is_owner,
            acc.is_shared_with_me,
            rec.last_accessed_at,
            COUNT(*) OVER()::int AS _total_count
        FROM acc
        JOIN public.user_documents d ON d.id = acc.document_id
        LEFT JOIN public.document_folders f ON f.id = d.folder_id
        LEFT JOIN public.profiles p ON p.id = d.owner_id
        LEFT JOIN public.platform_users pu ON pu.id = d.owner_id
        LEFT JOIN public.document_favorites fav ON fav.document_id = d.id AND fav.user_id = p_user_id AND fav.institute_id = p_institute_id
        LEFT JOIN LATERAL (
            SELECT MAX(r.accessed_at) AS last_accessed_at
            FROM public.document_recent_activity r
            WHERE r.document_id = d.id AND r.user_id = p_user_id AND r.institute_id = p_institute_id
        ) rec ON TRUE
        WHERE d.institute_id = p_institute_id
          AND (
              (v_tab = 'trash' AND d.is_deleted = TRUE AND (d.owner_id = p_user_id OR d.created_by = p_user_id OR d.deleted_by_id = p_user_id))
              OR
              (v_tab <> 'trash' AND COALESCE(d.is_deleted, FALSE) = FALSE AND (
                  v_tab = 'all'
                  OR (v_tab = 'my_documents' AND (acc.is_owner = TRUE OR d.owner_id = p_user_id OR d.created_by = p_user_id))
                  OR (v_tab = 'shared_with_me' AND acc.is_shared_with_me = TRUE)
                  OR (v_tab = 'starred' AND ((d.is_starred = TRUE AND (d.owner_id = p_user_id OR d.created_by = p_user_id)) OR fav.id IS NOT NULL))
                  OR (v_tab = 'recent' AND rec.last_accessed_at IS NOT NULL)
              ))
          )
          AND (p_folder_id IS NULL OR d.folder_id = p_folder_id)
          AND (v_owner_ids IS NULL OR d.owner_id = ANY(v_owner_ids))
          AND (v_cat IS NULL OR LOWER(COALESCE(d.category, '')) = v_cat)
          AND (
              v_ft IS NULL
              OR UPPER(COALESCE(d.file_type, '')) = v_ft
              OR (v_ft IN ('JPG', 'JPEG', 'PNG', 'IMAGE') AND UPPER(COALESCE(d.file_type, '')) IN ('JPG', 'JPEG', 'PNG', 'WEBP', 'GIF'))
          )
          AND (v_dept IS NULL OR LOWER(COALESCE(d.department, '')) = v_dept)
          AND (v_appr IS NULL OR LOWER(COALESCE(d.approval_status, '')) = v_appr)
          AND (
              v_search IS NULL
              OR LOWER(COALESCE(d.title, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(d.file_name, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(d.description, '')) LIKE '%' || v_search || '%'
              OR v_search = ANY(COALESCE(d.tags, ARRAY[]::text[]))
          )
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('name', 'title') THEN LOWER(COALESCE(d.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('name', 'title') THEN LOWER(COALESCE(d.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'file_size' THEN COALESCE(d.file_size, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'file_size' THEN COALESCE(d.file_size, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'updated_at' THEN d.updated_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'updated_at' THEN d.updated_at END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'file_type' THEN LOWER(COALESCE(d.file_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'file_type' THEN LOWER(COALESCE(d.file_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'category' THEN LOWER(COALESCE(d.category, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'category' THEN LOWER(COALESCE(d.category, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('status', 'approval_status') THEN LOWER(COALESCE(d.approval_status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('status', 'approval_status') THEN LOWER(COALESCE(d.approval_status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('owner', 'owner_name') THEN LOWER(COALESCE(p.full_name, pu.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('owner', 'owner_name') THEN LOWER(COALESCE(p.full_name, pu.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_tab = 'recent' AND v_sb = 'created_at' THEN COALESCE(rec.last_accessed_at, d.updated_at, d.created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' THEN d.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' THEN d.created_at END DESC NULLS LAST,
            d.id DESC
        LIMIT v_ps OFFSET v_off
    ),
    cjson AS (
        SELECT COALESCE(jsonb_object_agg(cat, cnt), '{}'::jsonb) AS obj FROM cat_agg
    )
    SELECT
        COALESCE((SELECT MAX(fl._total_count) FROM filtered fl), 0),
        COALESCE((
            SELECT jsonb_agg(
                (to_jsonb(fl) - '_total_count')
                || jsonb_build_object(
                    'is_starred', CASE WHEN fl.user_has_starred THEN TRUE WHEN fl.is_owner THEN COALESCE(fl.is_starred, FALSE) ELSE FALSE END,
                    'owner', jsonb_build_object('full_name', COALESCE(fl.owner_name, 'User'))
                )
            )
            FROM filtered fl
        ), '[]'::jsonb),
        (SELECT obj FROM cjson)
    INTO v_total, v_items, v_cat_counts;

    RETURN jsonb_build_object(
        'items', COALESCE(v_items, '[]'::jsonb),
        'documents', COALESCE(v_items, '[]'::jsonb),
        'total', COALESCE(v_total, 0),
        'page', v_page,
        'page_size', v_ps,
        'total_pages', CASE WHEN COALESCE(v_total, 0) > 0 THEN CEIL(v_total::numeric / v_ps::numeric)::int ELSE 1 END,
        'category_counts', COALESCE(v_cat_counts, '{}'::jsonb)
    );
END;
$$;

DROP FUNCTION IF EXISTS public.fn_documents_trash_expired(DATE, TEXT);
CREATE OR REPLACE FUNCTION public.fn_documents_trash_expired(
    p_institute_id TEXT DEFAULT NULL,
    p_cutoff_date DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cutoff DATE := COALESCE(p_cutoff_date, (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE);
    v_trashed_count INT := 0;
    v_inst_ids JSONB := '[]'::jsonb;
    v_rec RECORD;
BEGIN
    CREATE TEMP TABLE IF NOT EXISTS _tmp_trashed_docs (
        id UUID,
        institute_id TEXT,
        owner_id UUID,
        title TEXT,
        expiry_date DATE
    ) ON COMMIT DROP;
    TRUNCATE TABLE _tmp_trashed_docs;

    WITH moved AS (
        UPDATE public.user_documents d
        SET is_deleted = TRUE,
            deleted_at = NOW(),
            deleted_by_id = COALESCE(d.deleted_by_id, d.owner_id, d.created_by),
            updated_at = NOW()
        WHERE COALESCE(d.is_deleted, FALSE) = FALSE
          AND d.expiry_date IS NOT NULL
          AND d.expiry_date::DATE < v_cutoff
          AND (p_institute_id IS NULL OR d.institute_id = p_institute_id)
        RETURNING d.id, d.institute_id, COALESCE(d.owner_id, d.created_by) AS owner_id, d.title, d.expiry_date::DATE AS exp_date
    )
    INSERT INTO _tmp_trashed_docs (id, institute_id, owner_id, title, expiry_date)
    SELECT id, institute_id, owner_id, title, exp_date FROM moved;

    SELECT COUNT(*)::INT INTO v_trashed_count FROM _tmp_trashed_docs;
    SELECT COALESCE(jsonb_agg(DISTINCT institute_id), '[]'::jsonb) INTO v_inst_ids FROM _tmp_trashed_docs;

    IF v_trashed_count > 0 AND to_regclass('public.document_activities') IS NOT NULL THEN
        FOR v_rec IN SELECT * FROM _tmp_trashed_docs LOOP
            BEGIN
                INSERT INTO public.document_activities (
                    institute_id, document_id, user_id, action, action_details, created_at
                ) VALUES (
                    v_rec.institute_id,
                    v_rec.id,
                    v_rec.owner_id,
                    'auto_trashed_expired',
                    jsonb_build_object(
                        'title', v_rec.title,
                        'expiry_date', v_rec.expiry_date::TEXT,
                        'cutoff_date', v_cutoff::TEXT
                    ),
                    NOW()
                );
            EXCEPTION WHEN OTHERS THEN
                NULL;
            END;
        END LOOP;
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'cutoff_date', v_cutoff::TEXT,
        'trashed_count', v_trashed_count,
        'institute_ids', v_inst_ids
    );
END;
$$;

-- ============================================================================
-- 5. PARTNER CALENDAR: DUPLICATE NAME GUARD & CONSISTENT DELETE SCOPING
-- ============================================================================
DO $$
BEGIN
    IF to_regclass('public.platform_calendars') IS NOT NULL THEN
        EXECUTE $fn$
        CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_create_calendar(
            p_payload jsonb,
            p_user_id uuid,
            p_partner_id uuid DEFAULT NULL::uuid,
            p_is_root boolean DEFAULT false
        )
        RETURNS jsonb
        LANGUAGE plpgsql
        AS $body$
        DECLARE
            v_id UUID := gen_random_uuid();
            v_name TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'name', '')), ''), 'Custom Calendar');
            v_dup UUID;
        BEGIN
            IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
                RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
            END IF;

            SELECT id INTO v_dup
            FROM public.platform_calendars
            WHERE deleted_at IS NULL
              AND (
                  (COALESCE(p_is_root, FALSE) = TRUE AND partner_id IS NULL)
                  OR (COALESCE(p_is_root, FALSE) = FALSE AND partner_id = p_partner_id)
              )
              AND LOWER(TRIM(name)) = LOWER(TRIM(v_name))
            LIMIT 1;

            IF v_dup IS NOT NULL THEN
                RETURN jsonb_build_object(
                    'success', FALSE,
                    'code', 'DUPLICATE_CALENDAR_NAME',
                    'error', FORMAT('A calendar named "%s" already exists. Please choose a different name.', v_name)
                );
            END IF;

            INSERT INTO public.platform_calendars (id, name, description, color, type, visibility, owner_id, partner_id)
            VALUES (
                v_id, v_name, p_payload->>'description',
                COALESCE(NULLIF(p_payload->>'color',''), '#10B981'),
                COALESCE(NULLIF(p_payload->>'type',''), 'custom'),
                COALESCE(NULLIF(p_payload->>'visibility',''), 'shared'),
                p_user_id,
                CASE WHEN COALESCE(p_is_root, FALSE) THEN NULL ELSE p_partner_id END
            );
            RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'data', jsonb_build_object('id', v_id, 'name', v_name, 'color', COALESCE(NULLIF(p_payload->>'color',''), '#10B981')));
        END;
        $body$;
        $fn$;

        EXECUTE $fn$
        CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_update_calendar(
            p_calendar_id uuid,
            p_payload jsonb,
            p_user_id uuid,
            p_partner_id uuid DEFAULT NULL::uuid,
            p_is_root boolean DEFAULT false
        )
        RETURNS jsonb
        LANGUAGE plpgsql
        AS $body$
        DECLARE
            v_row RECORD;
            v_new_name TEXT := NULLIF(TRIM(COALESCE(p_payload->>'name', '')), '');
        BEGIN
            IF v_new_name IS NOT NULL AND EXISTS (
                SELECT 1 FROM public.platform_calendars
                WHERE id <> p_calendar_id
                  AND deleted_at IS NULL
                  AND (
                      (COALESCE(p_is_root, FALSE) = TRUE AND partner_id IS NULL)
                      OR (COALESCE(p_is_root, FALSE) = FALSE AND partner_id = p_partner_id)
                  )
                  AND LOWER(TRIM(name)) = LOWER(TRIM(v_new_name))
            ) THEN
                RETURN jsonb_build_object(
                    'success', FALSE,
                    'code', 'DUPLICATE_CALENDAR_NAME',
                    'error', FORMAT('A calendar named "%s" already exists. Please choose a different name.', v_new_name)
                );
            END IF;

            UPDATE public.platform_calendars
            SET name = COALESCE(v_new_name, name),
                description = COALESCE(p_payload->>'description', description),
                color = COALESCE(NULLIF(TRIM(p_payload->>'color'), ''), color),
                type = COALESCE(NULLIF(TRIM(p_payload->>'type'), ''), type),
                visibility = COALESCE(NULLIF(TRIM(p_payload->>'visibility'), ''), visibility),
                is_archived = COALESCE((p_payload->>'is_archived')::BOOLEAN, is_archived)
            WHERE id = p_calendar_id
              AND deleted_at IS NULL
              AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id) OR (partner_id IS NULL AND owner_id = p_user_id))
            RETURNING * INTO v_row;

            IF NOT FOUND THEN
                RETURN jsonb_build_object('success', FALSE, 'code', 'CALENDAR_NOT_FOUND', 'error', 'Calendar not found in your organization');
            END IF;

            RETURN jsonb_build_object(
                'success', TRUE,
                'data', jsonb_build_object(
                    'id', v_row.id, 'name', v_row.name, 'description', v_row.description,
                    'color', v_row.color, 'type', v_row.type, 'visibility', v_row.visibility,
                    'is_archived', v_row.is_archived, 'is_system', v_row.is_system, 'is_default', v_row.is_default
                )
            );
        END;
        $body$;
        $fn$;

        EXECUTE $fn$
        CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_delete_calendar(
            p_calendar_id uuid,
            p_user_id uuid DEFAULT NULL::uuid,
            p_partner_id uuid DEFAULT NULL::uuid,
            p_is_root boolean DEFAULT false
        )
        RETURNS jsonb
        LANGUAGE plpgsql
        AS $body$
        DECLARE
            v_cal RECORD;
            v_deleted_events INT := 0;
        BEGIN
            SELECT id, name, is_system, is_default, partner_id
            INTO v_cal
            FROM public.platform_calendars
            WHERE id = p_calendar_id
              AND deleted_at IS NULL
              AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id) OR (partner_id IS NULL AND owner_id = p_user_id))
            LIMIT 1;

            IF NOT FOUND THEN
                RETURN jsonb_build_object('success', FALSE, 'code', 'CALENDAR_NOT_FOUND', 'error', 'Calendar not found in your organization');
            END IF;

            IF COALESCE(v_cal.is_system, FALSE) OR COALESCE(v_cal.is_default, FALSE) THEN
                RETURN jsonb_build_object('success', FALSE, 'code', 'FORBIDDEN', 'error', 'System or default calendars cannot be deleted.');
            END IF;

            IF to_regclass('public.live_classes') IS NOT NULL THEN
                DELETE FROM public.live_classes
                WHERE schedule_id IN (
                    SELECT id FROM public.platform_calendar_events
                    WHERE calendar_id = p_calendar_id AND deleted_at IS NULL
                      AND (p_is_root = TRUE OR partner_id = p_partner_id OR (partner_id IS NULL AND v_cal.partner_id IS NULL))
                )
                AND COALESCE(is_live, FALSE) = FALSE;
            END IF;

            WITH del_ev AS (
                UPDATE public.platform_calendar_events
                SET deleted_at = NOW(), updated_at = NOW()
                WHERE calendar_id = p_calendar_id AND deleted_at IS NULL
                  AND (p_is_root = TRUE OR partner_id = p_partner_id OR (partner_id IS NULL AND v_cal.partner_id IS NULL))
                RETURNING 1
            )
            SELECT COUNT(*)::INT INTO v_deleted_events FROM del_ev;

            UPDATE public.platform_calendars
            SET deleted_at = NOW()
            WHERE id = p_calendar_id
              AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id) OR (partner_id IS NULL AND owner_id = p_user_id));

            RETURN jsonb_build_object(
                'success', TRUE,
                'id', p_calendar_id,
                'name', v_cal.name,
                'deleted_events', v_deleted_events,
                'message', FORMAT('Calendar "%s" and %s schedule(s) moved to Trash.', v_cal.name, v_deleted_events)
            );
        END;
        $body$;
        $fn$;
    END IF;
END $$;

GRANT EXECUTE ON FUNCTION public.sp_get_work_management_overview(UUID, UUID, UUID, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_documents_list_page(TEXT, UUID, TEXT, UUID, TEXT, TEXT, TEXT, UUID, TEXT, TEXT, TEXT, TEXT, INT, INT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_documents_trash_expired(TEXT, DATE) TO service_role;

COMMIT;

NOTIFY pgrst, 'reload schema';
