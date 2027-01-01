-- ============================================================================
-- Migration 117: Fix Kanban Group-By Consistency & Overdue / Due-This-Week Math
-- (EduSHAMIIT Partner-Scoped + Tenant Work Management)
-- ============================================================================

BEGIN;

-- 1. Single-source-of-truth helpers for closed/resolved statuses & due calculations
CREATE OR REPLACE FUNCTION public.fn_is_work_status_closed(p_status TEXT)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT UPPER(REPLACE(TRIM(COALESCE(p_status, '')), ' ', '_'))
        IN ('DONE', 'COMPLETED', 'CLOSED', 'RESOLVED', 'REVIEW', 'IN_REVIEW', 'CANCELLED', 'TESTING', 'QA', 'CODE_REVIEW');
$$;

CREATE OR REPLACE FUNCTION public.fn_is_work_item_overdue(
    p_due_date TIMESTAMPTZ,
    p_status TEXT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    SELECT p_due_date IS NOT NULL
       AND (p_due_date AT TIME ZONE 'Asia/Kolkata')::DATE < (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE
       AND NOT public.fn_is_work_status_closed(p_status);
$$;

CREATE OR REPLACE FUNCTION public.fn_is_work_item_overdue(
    p_due_date DATE,
    p_status TEXT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    SELECT p_due_date IS NOT NULL
       AND p_due_date < (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE
       AND NOT public.fn_is_work_status_closed(p_status);
$$;

CREATE OR REPLACE FUNCTION public.fn_is_work_item_due_this_week(
    p_due_date TIMESTAMPTZ,
    p_status TEXT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    SELECT p_due_date IS NOT NULL
       AND (p_due_date AT TIME ZONE 'Asia/Kolkata')::DATE
           BETWEEN (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE
               AND ((NOW() AT TIME ZONE 'Asia/Kolkata')::DATE + 7)
       AND NOT public.fn_is_work_status_closed(p_status);
$$;

CREATE OR REPLACE FUNCTION public.fn_is_work_item_due_this_week(
    p_due_date DATE,
    p_status TEXT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    SELECT p_due_date IS NOT NULL
       AND p_due_date
           BETWEEN (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE
               AND ((NOW() AT TIME ZONE 'Asia/Kolkata')::DATE + 7)
       AND NOT public.fn_is_work_status_closed(p_status);
$$;

-- 2. Update fn_platform_compat_work_items (10-arg partner-scoped) with consistent overdue & KPIs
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
    v_new INT := 0;
    v_act INT := 0;
    v_rev INT := 0;
    v_done INT := 0;
    v_ovd INT := 0;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'BACKLOG', 'TODO', 'OPEN', 'PLANNED')),
        COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING', 'DOING')),
        COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('REVIEW', 'IN_REVIEW', 'RESOLVED', 'TESTING', 'QA', 'CODE_REVIEW')),
        COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('DONE', 'COMPLETED', 'CLOSED')),
        COUNT(*) FILTER (WHERE public.fn_is_work_item_overdue(w.due_date, w.status))
    INTO v_total, v_new, v_act, v_rev, v_done, v_ovd
    FROM public.platform_work_items w
    WHERE w.deleted_at IS NULL
      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
      AND (p_board_id IS NULL OR w.board_id = p_board_id)
      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
      AND (NULLIF(TRIM(p_search), '') IS NULL
           OR w.title ILIKE '%' || p_search || '%'
           OR w.item_code ILIKE '%' || p_search || '%'
           OR EXISTS (SELECT 1 FROM unnest(w.tags) tg WHERE tg ILIKE '%' || p_search || '%'))
      AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status)
           OR (UPPER(p_status) = 'NEW' AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'BACKLOG', 'TODO', 'OPEN', 'PLANNED'))
           OR (UPPER(p_status) IN ('ACTIVE', 'IN_PROGRESS') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING', 'DOING'))
           OR (UPPER(p_status) IN ('RESOLVED', 'IN_REVIEW', 'REVIEW') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('REVIEW', 'IN_REVIEW', 'RESOLVED', 'TESTING', 'QA', 'CODE_REVIEW'))
           OR (UPPER(p_status) IN ('COMPLETED', 'DONE', 'CLOSED') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('DONE', 'COMPLETED', 'CLOSED')))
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
            'status', CASE UPPER(REPLACE(TRIM(COALESCE(w.status, 'TODO')), ' ', '_'))
                WHEN 'TODO' THEN 'NEW'
                WHEN 'BACKLOG' THEN 'NEW'
                WHEN 'OPEN' THEN 'NEW'
                WHEN 'PLANNED' THEN 'NEW'
                WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                WHEN 'WORKING' THEN 'ACTIVE'
                WHEN 'DOING' THEN 'ACTIVE'
                WHEN 'IN_REVIEW' THEN 'RESOLVED'
                WHEN 'REVIEW' THEN 'RESOLVED'
                WHEN 'DONE' THEN 'COMPLETED'
                WHEN 'CLOSED' THEN 'COMPLETED'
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
            'is_overdue', public.fn_is_work_item_overdue(w.due_date, w.status),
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
            'comments_count', (SELECT COUNT(*) FROM public.platform_work_comments cm WHERE cm.work_item_id = w.id),
            'checklist_total', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id),
            'checklist_completed', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id AND ch.is_completed),
            'labels', COALESCE(to_jsonb(w.tags), '[]'::jsonb),
            'xp_reward', COALESCE(w.xp_reward, 0),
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
          AND (NULLIF(TRIM(p_search), '') IS NULL
               OR w.title ILIKE '%' || p_search || '%'
               OR w.item_code ILIKE '%' || p_search || '%'
               OR EXISTS (SELECT 1 FROM unnest(w.tags) tg WHERE tg ILIKE '%' || p_search || '%'))
          AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status)
               OR (UPPER(p_status) = 'NEW' AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'BACKLOG', 'TODO', 'OPEN', 'PLANNED'))
               OR (UPPER(p_status) IN ('ACTIVE', 'IN_PROGRESS') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING', 'DOING'))
               OR (UPPER(p_status) IN ('RESOLVED', 'IN_REVIEW', 'REVIEW') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('REVIEW', 'IN_REVIEW', 'RESOLVED', 'TESTING', 'QA', 'CODE_REVIEW'))
               OR (UPPER(p_status) IN ('COMPLETED', 'DONE', 'CLOSED') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('DONE', 'COMPLETED', 'CLOSED')))
          AND (NULLIF(TRIM(p_work_type), '') IS NULL OR LOWER(p_work_type) = 'all' OR LOWER(w.item_type) = LOWER(p_work_type))
          AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
        ORDER BY w.rank ASC, w.updated_at DESC
        LIMIT GREATEST(COALESCE(p_limit, 100), 1) OFFSET GREATEST(COALESCE(p_offset, 0), 0)
    ) sub;

    RETURN jsonb_build_object(
        'success', TRUE,
        'items', v_items,
        'total', v_total,
        'kpis', jsonb_build_object(
            'total', v_total,
            'new', v_new,
            'new_count', v_new,
            'active', v_act,
            'active_count', v_act,
            'resolved', v_rev,
            'resolved_count', v_rev,
            'completed', v_done,
            'completed_count', v_done,
            'overdue', v_ovd,
            'overdue_count', v_ovd,
            'open', v_new + v_act + v_rev
        )
    );
END;
$function$;

-- 3. Update fn_platform_compat_work_overview so Resolved / In-Review / Completed / Done
--    items are NEVER counted in Overdue or Due This Week.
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
    v_by_type JSONB; v_by_cat JSONB; v_recent JSONB;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('NEW', 'BACKLOG', 'TODO', 'OPEN', 'PLANNED')),
        COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING', 'DOING')),
        COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('REVIEW', 'IN_REVIEW', 'RESOLVED', 'TESTING', 'QA', 'CODE_REVIEW')),
        COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(status, '')), ' ', '_')) IN ('DONE', 'COMPLETED', 'CLOSED')),
        COUNT(*) FILTER (WHERE public.fn_is_work_item_overdue(due_date, status)),
        COUNT(*) FILTER (WHERE assignee_id = p_user_id OR p_user_id = ANY(assignee_ids)),
        COUNT(*) FILTER (WHERE reporter_id = p_user_id),
        COUNT(*) FILTER (WHERE public.fn_is_work_item_due_this_week(due_date, status))
    INTO v_tot, v_new, v_act, v_rev, v_done, v_ovd, v_mine, v_created, v_week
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
            WHEN 'task' THEN '#3B82F6'
            WHEN 'story' THEN '#38BDF8'
            WHEN 'bug' THEN '#EF4444'
            WHEN 'epic' THEN '#8B5CF6'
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
        'category', c.category_name,
        'name', c.category_name,
        'count', c.cnt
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
            'total', v_tot,
            'new', v_new,
            'new_count', v_new,
            'active', v_act,
            'active_count', v_act,
            'resolved', v_rev,
            'resolved_count', v_rev,
            'completed', v_done,
            'completed_count', v_done,
            'overdue', v_ovd,
            'overdue_count', v_ovd
        ),
        'overall_progress', jsonb_build_object(
            'total', v_tot,
            'completed', v_done,
            'percentage', CASE WHEN v_tot > 0 THEN ROUND((v_done::numeric / v_tot::numeric) * 100) ELSE 0 END
        ),
        'my_work_summary', jsonb_build_object(
            'assigned_to_me', v_mine,
            'created_by_me', v_created,
            'overdue', v_ovd,
            'due_this_week', v_week
        ),
        'work_by_type', v_by_type,
        'work_by_category', v_by_cat,
        'recent_activity', v_recent
    );
END;
$function$;

-- 4. Update fn_platform_compat_work_backlog overdue checks on parent and nested children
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
                'item_code', e.item_code,
                'title', e.title,
                'description', COALESCE(e.description, ''),
                'category', COALESCE(e.category, 'Infrastructure'),
                'priority', UPPER(COALESCE(e.priority, 'MEDIUM')),
                'status', CASE UPPER(REPLACE(TRIM(COALESCE(e.status, 'TODO')), ' ', '_'))
                    WHEN 'TODO' THEN 'NEW'
                    WHEN 'BACKLOG' THEN 'NEW'
                    WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                    WHEN 'IN_REVIEW' THEN 'RESOLVED'
                    WHEN 'REVIEW' THEN 'RESOLVED'
                    WHEN 'DONE' THEN 'COMPLETED'
                    WHEN 'CLOSED' THEN 'COMPLETED'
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
            'status', CASE UPPER(REPLACE(TRIM(COALESCE(w.status, 'TODO')), ' ', '_'))
                WHEN 'TODO' THEN 'NEW'
                WHEN 'BACKLOG' THEN 'NEW'
                WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                WHEN 'IN_REVIEW' THEN 'RESOLVED'
                WHEN 'REVIEW' THEN 'RESOLVED'
                WHEN 'DONE' THEN 'COMPLETED'
                WHEN 'CLOSED' THEN 'COMPLETED'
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
            'is_overdue', public.fn_is_work_item_overdue(w.due_date, w.status),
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
                    'status', CASE UPPER(REPLACE(TRIM(COALESCE(c.status, 'TODO')), ' ', '_'))
                        WHEN 'TODO' THEN 'NEW'
                        WHEN 'BACKLOG' THEN 'NEW'
                        WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                        WHEN 'IN_REVIEW' THEN 'RESOLVED'
                        WHEN 'REVIEW' THEN 'RESOLVED'
                        WHEN 'DONE' THEN 'COMPLETED'
                        WHEN 'CLOSED' THEN 'COMPLETED'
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
                    'is_overdue', public.fn_is_work_item_overdue(c.due_date, c.status),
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

-- 5. Update tenant sp_get_work_management_overview: remove hardcoded dummy counts,
--    honor All Boards when p_board_id IS NULL, and align Overdue / Due This Week math 1:1.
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
    v_due_this_week INT := 0;
    v_assigned_to_me INT := 0;
    v_created_by_me INT := 0;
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
        COUNT(*) FILTER (WHERE public.fn_is_work_item_overdue(due_date, status)),
        COUNT(*) FILTER (WHERE public.fn_is_work_item_due_this_week(due_date, status))
    INTO v_total, v_new, v_active, v_resolved, v_completed, v_overdue, v_due_this_week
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
            COUNT(DISTINCT w.id) FILTER (WHERE w.reporter_id = p_user_id OR w.created_by = p_user_id)
        INTO v_assigned_to_me, v_created_by_me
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

    SELECT COALESCE(jsonb_agg(act), '[]'::jsonb)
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
            'new', v_new,
            'new_count', v_new,
            'active', v_active,
            'active_count', v_active,
            'resolved', v_resolved,
            'resolved_count', v_resolved,
            'completed', v_completed,
            'completed_count', v_completed,
            'overdue', v_overdue,
            'overdue_count', v_overdue
        ),
        'my_work_summary', jsonb_build_object(
            'assigned_to_me', v_assigned_to_me,
            'created_by_me', v_created_by_me,
            'overdue', v_overdue,
            'due_this_week', v_due_this_week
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

-- 6. Update sp_list_board_kanban (7-arg & 6-arg): support normalized Status aliases,
--    Work Type, Priority grouping, and consistent fn_is_work_item_overdue math.
CREATE OR REPLACE FUNCTION public.sp_list_board_kanban(
    p_institute_id uuid,
    p_board_id character varying DEFAULT NULL::character varying,
    p_sprint_id character varying DEFAULT NULL::character varying,
    p_view character varying DEFAULT 'All'::character varying,
    p_group_by character varying DEFAULT 'Status'::character varying,
    p_search character varying DEFAULT NULL::character varying,
    p_user_id uuid DEFAULT NULL::uuid
)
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
    v_group VARCHAR := COALESCE(NULLIF(TRIM(p_group_by), ''), 'Status');
    v_clean_board VARCHAR := TRIM(COALESCE(p_board_id, ''));
BEGIN
    IF v_clean_board != '' AND LOWER(v_clean_board) NOT IN ('all', 'none', '*', 'all boards') THEN
        BEGIN
            v_board_id := v_clean_board::UUID;
        EXCEPTION WHEN OTHERS THEN
            IF v_clean_board ILIKE '%Institute%' OR LOWER(v_clean_board) IN ('default', 'iwb') THEN
                SELECT id INTO v_board_id FROM public.work_boards
                WHERE institute_id = p_institute_id AND (name ILIKE '%Institute%' OR code = 'IWB') LIMIT 1;
            ELSIF v_clean_board ILIKE '%Academic%' OR LOWER(v_clean_board) IN ('academic', 'acb') THEN
                SELECT id INTO v_board_id FROM public.work_boards
                WHERE institute_id = p_institute_id AND (name ILIKE '%Academic%' OR code = 'ACB') LIMIT 1;
            ELSIF v_clean_board ILIKE '%IT%' OR v_clean_board ILIKE '%Infra%' OR LOWER(v_clean_board) IN ('itb', 'infra') THEN
                SELECT id INTO v_board_id FROM public.work_boards
                WHERE institute_id = p_institute_id AND (name ILIKE '%IT%' OR code = 'ITB') LIMIT 1;
            ELSE
                SELECT id INTO v_board_id FROM public.work_boards
                WHERE institute_id = p_institute_id AND name ILIKE '%' || v_clean_board || '%' LIMIT 1;
            END IF;
        END;
    END IF;

    IF p_sprint_id IS NOT NULL AND TRIM(p_sprint_id) != '' THEN
        IF p_sprint_id ILIKE '%Backlog%' THEN
            v_is_backlog_only := TRUE;
        ELSIF p_sprint_id ILIKE '%Current%' THEN
            SELECT id INTO v_sprint_id FROM public.work_sprints
            WHERE institute_id = p_institute_id AND UPPER(COALESCE(status, '')) = 'ACTIVE'
            ORDER BY start_date DESC NULLS LAST LIMIT 1;
        ELSIF LOWER(TRIM(p_sprint_id)) NOT IN ('all', 'all sprints', 'null') THEN
            BEGIN
                v_sprint_id := p_sprint_id::UUID;
            EXCEPTION WHEN OTHERS THEN
                v_sprint_id := NULL;
            END;
        END IF;
    END IF;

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
            public.fn_is_work_item_overdue(w.due_date, w.status) AS is_overdue,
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
    col_defs AS (
        SELECT status_key, display_name, color_hex, sort_order
        FROM (
            SELECT 'NEW' AS status_key, 'New' AS display_name, '#64748B' AS color_hex, 1 AS sort_order
            WHERE v_group NOT ILIKE '%Type%' AND v_group NOT ILIKE '%Priority%'
            UNION ALL SELECT 'ACTIVE', 'Active', '#3B82F6', 2
            WHERE v_group NOT ILIKE '%Type%' AND v_group NOT ILIKE '%Priority%'
            UNION ALL SELECT 'RESOLVED', 'Resolved', '#10B981', 3
            WHERE v_group NOT ILIKE '%Type%' AND v_group NOT ILIKE '%Priority%'
            UNION ALL SELECT 'COMPLETED', 'Completed', '#8B5CF6', 4
            WHERE v_group NOT ILIKE '%Type%' AND v_group NOT ILIKE '%Priority%'

            UNION ALL SELECT 'STORY', 'Story', '#8B5CF6', 1 WHERE v_group ILIKE '%Type%'
            UNION ALL SELECT 'TASK', 'Task', '#3B82F6', 2 WHERE v_group ILIKE '%Type%'
            UNION ALL SELECT 'BUG', 'Bug', '#EF4444', 3 WHERE v_group ILIKE '%Type%'
            UNION ALL SELECT 'EPIC', 'Epic', '#EC4899', 4 WHERE v_group ILIKE '%Type%'
            UNION ALL SELECT 'HOMEWORK', 'Homework', '#10B981', 5
            WHERE v_group ILIKE '%Type%' AND EXISTS (SELECT 1 FROM raw_items ri WHERE UPPER(ri.work_type) = 'HOMEWORK')
            UNION ALL SELECT 'ASSIGNMENT', 'Assignment', '#06B6D4', 6
            WHERE v_group ILIKE '%Type%' AND EXISTS (SELECT 1 FROM raw_items ri WHERE UPPER(ri.work_type) = 'ASSIGNMENT')

            UNION ALL SELECT 'CRITICAL', 'Critical / Urgent', '#EF4444', 1 WHERE v_group ILIKE '%Priority%'
            UNION ALL SELECT 'HIGH', 'High', '#F59E0B', 2 WHERE v_group ILIKE '%Priority%'
            UNION ALL SELECT 'MEDIUM', 'Medium', '#3B82F6', 3 WHERE v_group ILIKE '%Priority%'
            UNION ALL SELECT 'LOW', 'Low', '#10B981', 4 WHERE v_group ILIKE '%Priority%'
        ) sub_cols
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
        FROM col_defs col
        LEFT JOIN raw_items i ON (
            CASE
                WHEN v_group ILIKE '%Type%' THEN
                    (col.status_key = 'STORY' AND UPPER(i.work_type) IN ('STORY', 'FEATURE')) OR
                    (col.status_key = 'TASK' AND UPPER(i.work_type) IN ('TASK', 'IMPROVEMENT', 'SUBTASK')) OR
                    (col.status_key = 'BUG' AND UPPER(i.work_type) IN ('BUG', 'ISSUE', 'INCIDENT')) OR
                    (col.status_key IN ('EPIC', 'HOMEWORK', 'ASSIGNMENT') AND UPPER(i.work_type) = col.status_key)
                WHEN v_group ILIKE '%Priority%' THEN
                    (col.status_key = 'CRITICAL' AND UPPER(i.priority) IN ('CRITICAL', 'URGENT', 'P0')) OR
                    (col.status_key = 'HIGH' AND UPPER(i.priority) IN ('HIGH', 'P1')) OR
                    (col.status_key = 'MEDIUM' AND UPPER(COALESCE(NULLIF(TRIM(i.priority), ''), 'MEDIUM')) IN ('MEDIUM', 'NORMAL', 'P2')) OR
                    (col.status_key = 'LOW' AND UPPER(i.priority) IN ('LOW', 'P3'))
                ELSE
                    (col.status_key = 'NEW' AND UPPER(REPLACE(TRIM(COALESCE(i.status, 'NEW')), ' ', '_')) IN ('NEW', 'BACKLOG', 'TODO', 'OPEN', 'PLANNED')) OR
                    (col.status_key = 'ACTIVE' AND UPPER(REPLACE(TRIM(COALESCE(i.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'WORKING', 'DOING')) OR
                    (col.status_key = 'RESOLVED' AND UPPER(REPLACE(TRIM(COALESCE(i.status, '')), ' ', '_')) IN ('RESOLVED', 'REVIEW', 'IN_REVIEW', 'TESTING', 'QA', 'CODE_REVIEW')) OR
                    (col.status_key = 'COMPLETED' AND UPPER(REPLACE(TRIM(COALESCE(i.status, '')), ' ', '_')) IN ('COMPLETED', 'DONE', 'CLOSED'))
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

CREATE OR REPLACE FUNCTION public.sp_list_board_kanban(
    p_institute_id uuid,
    p_board_id uuid DEFAULT NULL::uuid,
    p_sprint_id uuid DEFAULT NULL::uuid,
    p_view character varying DEFAULT 'All'::character varying,
    p_group_by character varying DEFAULT 'Status'::character varying,
    p_search character varying DEFAULT NULL::character varying
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
BEGIN
    RETURN public.sp_list_board_kanban(
        p_institute_id,
        p_board_id::VARCHAR,
        p_sprint_id::VARCHAR,
        p_view,
        p_group_by,
        p_search,
        NULL::UUID
    );
END;
$function$;

-- 7. Update sp_list_work_items_paged so its overdue KPI & row flag use fn_is_work_item_overdue
CREATE OR REPLACE FUNCTION public.sp_list_work_items_paged(
    p_institute_id uuid,
    p_board_id uuid DEFAULT NULL::uuid,
    p_sprint_id uuid DEFAULT NULL::uuid,
    p_type character varying DEFAULT 'All'::character varying,
    p_status character varying DEFAULT 'All'::character varying,
    p_assignee_id uuid DEFAULT NULL::uuid,
    p_priority character varying DEFAULT 'All'::character varying,
    p_search character varying DEFAULT NULL::character varying,
    p_sort_col character varying DEFAULT 'created_at'::character varying,
    p_sort_dir character varying DEFAULT 'DESC'::character varying,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 100,
    p_user_id uuid DEFAULT NULL::uuid
)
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
          OR (UPPER(v_clean_status) = 'NEW' AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'OPEN', 'PLANNED', 'NOT_STARTED', 'TODO', 'BACKLOG'))
          OR (UPPER(v_clean_status) IN ('ACTIVE', 'IN_PROGRESS') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'DOING', 'WORKING', 'CRITICAL'))
          OR (UPPER(v_clean_status) IN ('RESOLVED', 'IN_REVIEW', 'REVIEW') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('RESOLVED', 'REVIEW', 'IN_REVIEW', 'TESTING', 'QA', 'CODE_REVIEW'))
          OR (UPPER(v_clean_status) IN ('COMPLETED', 'DONE', 'CLOSED') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('COMPLETED', 'CLOSED', 'DONE'))
          OR UPPER(w.status) = UPPER(v_clean_status)
      )
      AND (v_clean_priority IS NULL OR LOWER(v_clean_priority) = 'all' OR UPPER(w.priority) = UPPER(v_clean_priority))
      AND (p_assignee_id IS NULL OR EXISTS (
          SELECT 1 FROM public.work_item_assignees a WHERE a.work_item_id = w.id AND a.user_id = p_assignee_id
      ))
      AND (v_clean_search IS NULL OR (w.title ILIKE '%' || v_clean_search || '%' OR w.item_number ILIKE '%' || v_clean_search || '%'));

    SELECT jsonb_build_object(
        'total', COUNT(*),
        'new_count', COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'OPEN', 'PLANNED', 'NOT_STARTED', 'TODO', 'BACKLOG')),
        'in_progress', COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'DOING', 'WORKING', 'CRITICAL', 'RESOLVED', 'REVIEW', 'IN_REVIEW', 'TESTING', 'QA', 'CODE_REVIEW')),
        'new', COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'OPEN', 'PLANNED', 'NOT_STARTED', 'TODO', 'BACKLOG')),
        'active', COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'DOING', 'WORKING')),
        'resolved', COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('RESOLVED', 'REVIEW', 'IN_REVIEW', 'TESTING', 'QA', 'CODE_REVIEW')),
        'completed', COUNT(*) FILTER (WHERE UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('COMPLETED', 'CLOSED', 'DONE')),
        'overdue', COUNT(*) FILTER (WHERE public.fn_is_work_item_overdue(w.due_date, w.status))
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
            'is_overdue', public.fn_is_work_item_overdue(w.due_date, w.status)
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
              OR (UPPER(v_clean_status) = 'NEW' AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('NEW', 'OPEN', 'PLANNED', 'NOT_STARTED', 'TODO', 'BACKLOG'))
              OR (UPPER(v_clean_status) IN ('ACTIVE', 'IN_PROGRESS') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('ACTIVE', 'IN_PROGRESS', 'DOING', 'WORKING', 'CRITICAL'))
              OR (UPPER(v_clean_status) IN ('RESOLVED', 'IN_REVIEW', 'REVIEW') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('RESOLVED', 'REVIEW', 'IN_REVIEW', 'TESTING', 'QA', 'CODE_REVIEW'))
              OR (UPPER(v_clean_status) IN ('COMPLETED', 'DONE', 'CLOSED') AND UPPER(REPLACE(TRIM(COALESCE(w.status, '')), ' ', '_')) IN ('COMPLETED', 'CLOSED', 'DONE'))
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

GRANT EXECUTE ON FUNCTION public.fn_is_work_status_closed(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_is_work_item_overdue(TIMESTAMPTZ, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_is_work_item_overdue(DATE, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_is_work_item_due_this_week(TIMESTAMPTZ, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_is_work_item_due_this_week(DATE, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_items(UUID, UUID, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER, UUID, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_overview(UUID, UUID, UUID, UUID, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_backlog(UUID, UUID, TEXT, TEXT, INTEGER, INTEGER, UUID, BOOLEAN) TO service_role;

COMMIT;
