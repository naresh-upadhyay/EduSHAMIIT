-- ============================================================================
-- Migration 109: Work Management Backlog Hierarchy, Type KPIs, Summary & Filters
-- ============================================================================

BEGIN;

-- 1. Upgrade fn_platform_compat_work_items to expose reporter_id, parent_id,
--    parent_code, parent_title, and consistent CLOSED check in is_overdue.
CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_items(
    p_board_id uuid DEFAULT NULL::uuid,
    p_sprint_id uuid DEFAULT NULL::uuid,
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_work_type text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_limit integer DEFAULT 100,
    p_offset integer DEFAULT 0,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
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
      AND (NULLIF(TRIM(p_search), '') IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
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
            'severity', COALESCE(w.severity, 'Medium'),
            'board_id', w.board_id,
            'board_name', COALESCE(b.name, 'Partner Operations & Delivery'),
            'sprint_id', w.sprint_id,
            'team_id', w.team_id,
            'team_name', t.name,
            'parent_id', w.parent_id,
            'parent_code', pw.item_code,
            'parent_title', pw.title,
            'reporter_id', w.reporter_id,
            'start_date', w.start_date,
            'due_date', w.due_date,
            'is_overdue', (w.due_date IS NOT NULL AND w.due_date < NOW() AND UPPER(w.status) NOT IN ('DONE', 'COMPLETED', 'CLOSED')),
            'reporter_name', COALESCE(ur.full_name, 'Platform Owner'),
            'assignees', COALESCE(
                CASE
                    WHEN COALESCE(array_length(w.assignee_ids, 1), 0) > 0 THEN (
                        SELECT jsonb_agg(jsonb_build_object('user_id', u2.id, 'id', u2.id, 'full_name', u2.full_name, 'email', u2.email, 'avatar_url', u2.avatar_url))
                        FROM public.platform_users u2
                        WHERE u2.id = ANY(w.assignee_ids)
                          AND u2.deleted_at IS NULL
                          AND (p_is_root = TRUE OR u2.partner_id = p_partner_id)
                    )
                    WHEN w.assignee_id IS NOT NULL AND ua.id IS NOT NULL AND (p_is_root = TRUE OR ua.partner_id = p_partner_id) THEN
                        jsonb_build_array(jsonb_build_object('user_id', ua.id, 'id', ua.id, 'full_name', ua.full_name, 'email', ua.email, 'avatar_url', ua.avatar_url))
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
        LEFT JOIN public.platform_work_items pw ON pw.id = w.parent_id AND pw.deleted_at IS NULL
        LEFT JOIN public.platform_users ua ON ua.id = w.assignee_id
        LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
        WHERE w.deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
          AND (NULLIF(TRIM(p_search), '') IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
          AND (NULLIF(TRIM(p_work_type), '') IS NULL OR LOWER(p_work_type) = 'all' OR LOWER(w.item_type) = LOWER(p_work_type))
          AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
        ORDER BY w.rank ASC, w.updated_at DESC
        LIMIT GREATEST(COALESCE(p_limit, 100), 1) OFFSET GREATEST(COALESCE(p_offset, 0), 0)
    ) sub;

    RETURN jsonb_build_object('success', TRUE, 'items', v_items, 'total', v_total);
END;
$function$;


-- 2. Fix fn_platform_compat_work_overview so due_this_week computes real 7-day due count
--    and assigned_to_me checks assignee_ids array as well.
CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_overview(
    p_user_id uuid,
    p_board_id uuid DEFAULT NULL::uuid,
    p_sprint_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_tot INT := 0; v_new INT := 0; v_act INT := 0; v_rev INT := 0; v_done INT := 0; v_ovd INT := 0;
    v_mine INT := 0; v_created INT := 0; v_week INT := 0;
    v_by_type JSONB; v_by_cat JSONB;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE UPPER(status) IN ('NEW', 'BACKLOG', 'TODO')),
        COUNT(*) FILTER (WHERE UPPER(status) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING')),
        COUNT(*) FILTER (WHERE UPPER(status) IN ('REVIEW', 'RESOLVED')),
        COUNT(*) FILTER (WHERE UPPER(status) IN ('DONE', 'COMPLETED', 'CLOSED')),
        COUNT(*) FILTER (WHERE due_date IS NOT NULL AND due_date < NOW() AND UPPER(status) NOT IN ('DONE', 'COMPLETED', 'CLOSED')),
        COUNT(*) FILTER (WHERE assignee_id = p_user_id OR p_user_id = ANY(assignee_ids)),
        COUNT(*) FILTER (WHERE reporter_id = p_user_id),
        COUNT(*) FILTER (WHERE due_date IS NOT NULL AND due_date >= NOW() AND due_date <= NOW() + INTERVAL '7 days' AND UPPER(status) NOT IN ('DONE', 'COMPLETED', 'CLOSED'))
    INTO v_tot, v_new, v_act, v_rev, v_done, v_ovd, v_mine, v_created, v_week
    FROM public.platform_work_items
    WHERE deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
      AND (p_board_id IS NULL OR board_id = p_board_id)
      AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id);

    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', UPPER(item_type), 'count', cnt)), '[]'::jsonb)
    INTO v_by_type
    FROM (
        SELECT COALESCE(item_type, 'TASK') AS item_type, COUNT(*) AS cnt
        FROM public.platform_work_items
        WHERE deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
          AND (p_board_id IS NULL OR board_id = p_board_id)
          AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id)
        GROUP BY COALESCE(item_type, 'TASK')
    ) s;

    SELECT COALESCE(jsonb_agg(jsonb_build_object('name', COALESCE(category, 'General'), 'count', cnt)), '[]'::jsonb)
    INTO v_by_cat
    FROM (
        SELECT COALESCE(category, 'General') AS category, COUNT(*) AS cnt
        FROM public.platform_work_items
        WHERE deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
          AND (p_board_id IS NULL OR board_id = p_board_id)
          AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id)
        GROUP BY COALESCE(category, 'General')
    ) c;

    RETURN jsonb_build_object(
        'kpis', jsonb_build_object('total', v_tot, 'new_count', v_new, 'active_count', v_act, 'resolved_count', v_rev, 'completed_count', v_done, 'overdue_count', v_ovd),
        'overall_progress', jsonb_build_object('total', v_tot, 'completed', v_done, 'percentage', CASE WHEN v_tot > 0 THEN ROUND((v_done::numeric / v_tot::numeric) * 100) ELSE 0 END),
        'my_work_summary', jsonb_build_object('assigned_to_me', v_mine, 'created_by_me', v_created, 'overdue', v_ovd, 'due_this_week', v_week),
        'work_by_type', v_by_type,
        'work_by_category', v_by_cat,
        'recent_activity', '[]'::jsonb
    );
END;
$function$;


-- 3. Dedicated tenant-scoped Platform Backlog Tree SP with real type KPIs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_backlog(
    p_board_id uuid DEFAULT NULL::uuid,
    p_epic_id uuid DEFAULT NULL::uuid,
    p_search text DEFAULT NULL::text,
    p_type text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 500,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_epics JSONB := '[]'::jsonb;
    v_stories JSONB := '[]'::jsonb;
    v_kpis JSONB;
    v_selected_epic JSONB := NULL;
    v_clean_type TEXT := UPPER(TRIM(COALESCE(p_type, '')));
    v_eff_type TEXT := CASE WHEN v_clean_type IN ('', 'ALL') THEN NULL ELSE LOWER(v_clean_type) END;
BEGIN
    SELECT jsonb_build_object(
        'total_backlog', COUNT(*),
        'total_items', COUNT(*),
        'epics', COUNT(*) FILTER (WHERE LOWER(item_type) = 'epic'),
        'total_epics', COUNT(*) FILTER (WHERE LOWER(item_type) = 'epic'),
        'stories', COUNT(*) FILTER (WHERE LOWER(item_type) = 'story'),
        'tasks', COUNT(*) FILTER (WHERE LOWER(item_type) = 'task'),
        'bugs', COUNT(*) FILTER (WHERE LOWER(item_type) = 'bug')
    )
    INTO v_kpis
    FROM public.platform_work_items w
    WHERE w.deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
      AND (p_board_id IS NULL OR w.board_id = p_board_id);

    SELECT COALESCE(jsonb_agg(epic_obj ORDER BY epic_rank ASC, epic_code ASC), '[]'::jsonb)
    INTO v_epics
    FROM (
        SELECT
            e.rank AS epic_rank,
            e.item_code AS epic_code,
            jsonb_build_object(
                'id', e.id,
                'item_number', e.item_code,
                'title', e.title,
                'description', COALESCE(e.description, ''),
                'category', COALESCE(NULLIF(TRIM(e.category), ''), 'Infrastructure'),
                'priority', UPPER(COALESCE(e.priority, 'MEDIUM')),
                'status', CASE UPPER(COALESCE(e.status, 'TODO'))
                    WHEN 'TODO' THEN 'NEW'
                    WHEN 'BACKLOG' THEN 'NEW'
                    WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                    WHEN 'IN_REVIEW' THEN 'RESOLVED'
                    WHEN 'REVIEW' THEN 'RESOLVED'
                    WHEN 'DONE' THEN 'COMPLETED'
                    ELSE UPPER(COALESCE(e.status, 'NEW'))
                END,
                'rank', COALESCE(e.rank, 100.0),
                'estimated_hours', COALESCE(e.estimated_hours, 0),
                'story_points', COALESCE(e.story_points, 0),
                'start_date', e.start_date,
                'due_date', e.due_date,
                'items_count', (
                    SELECT COUNT(*) FROM public.platform_work_items d
                    WHERE d.deleted_at IS NULL
                      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND d.partner_id = p_partner_id))
                      AND LOWER(d.item_type) <> 'epic'
                      AND (
                          d.parent_id = e.id
                          OR d.parent_id IN (
                              SELECT s2.id FROM public.platform_work_items s2
                              WHERE s2.parent_id = e.id AND s2.deleted_at IS NULL
                          )
                      )
                      AND (p_board_id IS NULL OR d.board_id = p_board_id)
                )
            ) AS epic_obj
        FROM public.platform_work_items e
        WHERE e.deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND e.partner_id = p_partner_id))
          AND LOWER(e.item_type) = 'epic'
          AND (p_board_id IS NULL OR e.board_id = p_board_id)
    ) sub;

    IF p_epic_id IS NOT NULL THEN
        SELECT elem INTO v_selected_epic
        FROM jsonb_array_elements(v_epics) elem
        WHERE elem->>'id' = p_epic_id::text
        LIMIT 1;
    END IF;

    SELECT COALESCE(jsonb_agg(item_obj), '[]'::jsonb)
    INTO v_stories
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
            'board_id', w.board_id,
            'board_name', COALESCE(b.name, 'Partner Operations & Delivery'),
            'sprint_id', w.sprint_id,
            'team_id', w.team_id,
            'team_name', t.name,
            'parent_id', w.parent_id,
            'parent_code', pw.item_code,
            'parent_title', pw.title,
            'reporter_id', w.reporter_id,
            'reporter_name', COALESCE(ur.full_name, 'Platform Owner'),
            'start_date', w.start_date,
            'due_date', w.due_date,
            'is_overdue', (w.due_date IS NOT NULL AND w.due_date < NOW() AND UPPER(w.status) NOT IN ('DONE', 'COMPLETED', 'CLOSED')),
            'labels', COALESCE(to_jsonb(w.tags), '[]'::jsonb),
            'assignees', COALESCE(
                CASE
                    WHEN COALESCE(array_length(w.assignee_ids, 1), 0) > 0 THEN (
                        SELECT jsonb_agg(jsonb_build_object('user_id', u2.id, 'id', u2.id, 'full_name', u2.full_name, 'email', u2.email, 'avatar_url', u2.avatar_url))
                        FROM public.platform_users u2
                        WHERE u2.id = ANY(w.assignee_ids) AND u2.deleted_at IS NULL AND (p_is_root = TRUE OR u2.partner_id = p_partner_id)
                    )
                    WHEN w.assignee_id IS NOT NULL AND ua.id IS NOT NULL AND (p_is_root = TRUE OR ua.partner_id = p_partner_id) THEN
                        jsonb_build_array(jsonb_build_object('user_id', ua.id, 'id', ua.id, 'full_name', ua.full_name, 'email', ua.email, 'avatar_url', ua.avatar_url))
                    ELSE '[]'::jsonb
                END, '[]'::jsonb),
            'children', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', c.id,
                    'item_number', c.item_code,
                    'title', c.title,
                    'description', COALESCE(c.description, ''),
                    'work_type', UPPER(COALESCE(c.item_type, 'TASK')),
                    'priority', UPPER(COALESCE(c.priority, 'MEDIUM')),
                    'status', CASE UPPER(COALESCE(c.status, 'TODO'))
                        WHEN 'TODO' THEN 'NEW'
                        WHEN 'BACKLOG' THEN 'NEW'
                        WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                        WHEN 'IN_REVIEW' THEN 'RESOLVED'
                        WHEN 'REVIEW' THEN 'RESOLVED'
                        WHEN 'DONE' THEN 'COMPLETED'
                        ELSE UPPER(COALESCE(c.status, 'NEW'))
                    END,
                    'category', COALESCE(c.category, 'Infrastructure'),
                    'progress_percentage', COALESCE(c.progress_percentage, 0),
                    'rank', COALESCE(c.rank, 1000.0),
                    'estimated_hours', COALESCE(c.estimated_hours, 0),
                    'story_points', COALESCE(c.story_points, 2),
                    'board_id', c.board_id,
                    'sprint_id', c.sprint_id,
                    'team_id', c.team_id,
                    'parent_id', c.parent_id,
                    'reporter_id', c.reporter_id,
                    'due_date', c.due_date,
                    'is_overdue', (c.due_date IS NOT NULL AND c.due_date < NOW() AND UPPER(c.status) NOT IN ('DONE', 'COMPLETED', 'CLOSED')),
                    'labels', COALESCE(to_jsonb(c.tags), '[]'::jsonb)
                ) ORDER BY c.rank ASC, c.item_code ASC)
                FROM public.platform_work_items c
                WHERE c.parent_id = w.id AND c.deleted_at IS NULL
            ), '[]'::jsonb),
            'created_at', w.created_at,
            'updated_at', w.updated_at
        ) AS item_obj
        FROM public.platform_work_items w
        LEFT JOIN public.platform_work_boards b ON b.id = w.board_id
        LEFT JOIN public.platform_work_teams t ON t.id = w.team_id
        LEFT JOIN public.platform_work_items pw ON pw.id = w.parent_id AND pw.deleted_at IS NULL
        LEFT JOIN public.platform_users ua ON ua.id = w.assignee_id
        LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
        WHERE w.deleted_at IS NULL
          AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
          AND LOWER(w.item_type) <> 'epic'
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (
              p_epic_id IS NULL
              OR w.parent_id = p_epic_id
              OR pw.parent_id = p_epic_id
          )
          AND (
              w.parent_id IS NULL
              OR pw.id IS NULL
              OR LOWER(pw.item_type) = 'epic'
          )
          AND (v_eff_type IS NULL OR LOWER(w.item_type) = v_eff_type OR EXISTS (
              SELECT 1 FROM public.platform_work_items c2
              WHERE c2.parent_id = w.id AND c2.deleted_at IS NULL AND LOWER(c2.item_type) = v_eff_type
          ))
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR w.title ILIKE '%' || p_search || '%'
              OR w.item_code ILIKE '%' || p_search || '%'
          )
        ORDER BY w.rank ASC, w.updated_at DESC
        LIMIT GREATEST(COALESCE(p_page_size, 500), 1)
        OFFSET (GREATEST(COALESCE(p_page, 1), 1) - 1) * GREATEST(COALESCE(p_page_size, 500), 1)
    ) sub;

    RETURN jsonb_build_object(
        'success', TRUE,
        'kpis', v_kpis,
        'epics', v_epics,
        'selected_epic', v_selected_epic,
        'stories', v_stories,
        'items', v_stories,
        'total_items', COALESCE((v_kpis->>'total_backlog')::INT, jsonb_array_length(v_stories))
    );
END;
$function$;

GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_items(UUID, UUID, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER, UUID, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_overview(UUID, UUID, UUID, UUID, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_backlog(UUID, UUID, TEXT, TEXT, INTEGER, INTEGER, UUID, BOOLEAN) TO service_role;

-- 4. Deactivate removed work item types (IMPROVEMENT, ISSUE) in lookups
UPDATE public.lookup_values lv
SET status = 'INACTIVE', updated_at = NOW()
FROM public.lookup_keys lk
WHERE lv.lookup_key_id = lk.id
  AND lk.key_code IN ('WORK_ITEM_TYPE', 'WORK_TYPE')
  AND UPPER(lv.value_code) IN ('IMPROVEMENT', 'ISSUE');

UPDATE public.platform_lookup_values plv
SET status = 'INACTIVE', updated_at = NOW()
FROM public.platform_lookup_keys plk
WHERE plv.lookup_key_id = plk.id
  AND plk.key_code IN ('WORK_ITEM_TYPE', 'WORK_TYPE')
  AND UPPER(plv.value_code) IN ('IMPROVEMENT', 'ISSUE');

COMMIT;
