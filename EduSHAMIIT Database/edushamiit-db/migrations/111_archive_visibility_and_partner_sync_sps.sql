-- ============================================================================
-- Migration 111: Archive Visibility, Summary Counts & Restore SPs (EduSHAMIIT)
-- ============================================================================

DROP FUNCTION IF EXISTS public.fn_platform_list_institutes(text, text, text, text, timestamp with time zone, timestamp with time zone, text, text, integer, integer, uuid);

CREATE OR REPLACE FUNCTION public.fn_platform_list_institutes(
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_subscription_status text DEFAULT NULL::text,
    p_plan_code text DEFAULT NULL::text,
    p_reg_from timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_reg_to timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'desc'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 20,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_include_archived boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
DECLARE
    v_is_root BOOLEAN := FALSE;
    v_all_institutes BOOLEAN := FALSE;
    v_actor_partner_id UUID := NULL;
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 20), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 20), 1), 200);
    v_req_status TEXT := LOWER(TRIM(COALESCE(NULLIF(p_status, ''), p_subscription_status, '')));
    v_only_archived BOOLEAN := (v_req_status = 'archived');
    v_incl_archived BOOLEAN := (COALESCE(p_include_archived, FALSE) OR v_req_status IN ('all_incl_archived', 'all_with_archived', 'with_archived'));
    v_total BIGINT := 0;
    v_items JSONB := '[]'::jsonb;
    v_summary JSONB := '{}'::jsonb;
BEGIN
    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(is_root_owner, FALSE), COALESCE(all_institutes_scope, FALSE), partner_id
        INTO v_is_root, v_all_institutes, v_actor_partner_id
        FROM public.platform_users WHERE id = p_actor_id LIMIT 1;
    ELSE
        v_is_root := TRUE;
    END IF;

    WITH visible_scope AS (
        SELECT
            s.id,
            s.name,
            s.institute_code,
            s.institute_email,
            s.phone,
            s.address,
            s.board,
            s.logo_url,
            s.custom_domain,
            s.archived_custom_domain AS archived_domain,
            (s.deleted_at IS NOT NULL OR LOWER(COALESCE(s.subscription_status, '')) = 'archived') AS is_archived,
            s.deleted_at,
            s.owner_name,
            s.owner_email,
            s.partner_id,
            CASE
                WHEN s.deleted_at IS NOT NULL OR LOWER(COALESCE(s.subscription_status, '')) = 'archived' THEN 'archived'
                ELSE LOWER(COALESCE(ss.status, s.subscription_status, 'active'))
            END AS status,
            COALESCE(ss.plan_code, s.subscription_tier, 'premium') AS plan_code,
            COALESCE(sp.name, INITCAP(COALESCE(ss.plan_code, s.subscription_tier, 'Premium'))) AS plan_name,
            ss.billing_cycle,
            ss.current_period_start,
            ss.current_period_end,
            ss.grace_period_ends_at,
            s.max_students,
            s.suspended_reason,
            s.suspended_at,
            s.created_at,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND LOWER(p.role) = 'student' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS students_count,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND LOWER(p.role) = 'teacher' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS teachers_count,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS total_users_count,
            COALESCE(su.file_storage_mb + su.db_size_mb, 0) AS storage_used_mb
        FROM public.institutes s
        LEFT JOIN public.institute_subscriptions ss ON ss.institute_id = s.id
        LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
        LEFT JOIN public.institute_storage_usage su ON su.institute_id = s.id
        WHERE (
              (v_is_root = TRUE AND v_actor_partner_id IS NULL)
              OR (v_actor_partner_id IS NOT NULL AND s.partner_id = v_actor_partner_id)
          )
          AND (
              v_is_root = TRUE
              OR v_actor_partner_id IS NOT NULL
              OR v_all_institutes = TRUE
              OR EXISTS (
                  SELECT 1 FROM public.platform_user_institute_scopes uss
                  WHERE uss.platform_user_id = p_actor_id AND uss.institute_id = s.id
              )
          )
    ),
    scoped AS (
        SELECT *
        FROM visible_scope s
        WHERE (
              v_incl_archived = TRUE
              OR (v_only_archived = TRUE AND s.is_archived = TRUE)
              OR (v_only_archived = FALSE AND s.is_archived = FALSE)
          )
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR s.name ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.institute_code, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.owner_email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.institute_email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.custom_domain, s.archived_domain, '') ILIKE '%' || TRIM(p_search) || '%'
          )
          AND (v_only_archived = TRUE OR v_incl_archived = TRUE OR NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(s.status) = LOWER(p_status))
          AND (v_only_archived = TRUE OR v_incl_archived = TRUE OR NULLIF(TRIM(p_subscription_status), '') IS NULL OR LOWER(p_subscription_status) = 'all' OR LOWER(s.status) = LOWER(p_subscription_status))
          AND (NULLIF(TRIM(p_plan_code), '') IS NULL OR LOWER(p_plan_code) = 'all' OR LOWER(s.plan_code) = LOWER(p_plan_code))
          AND (p_reg_from IS NULL OR s.created_at >= p_reg_from)
          AND (p_reg_to IS NULL OR s.created_at <= p_reg_to)
    )
    SELECT
        jsonb_build_object(
            'active_total', (SELECT COUNT(*) FROM visible_scope WHERE is_archived = FALSE),
            'archived_count', (SELECT COUNT(*) FROM visible_scope WHERE is_archived = TRUE),
            'total_all', (SELECT COUNT(*) FROM visible_scope)
        ),
        (SELECT COUNT(*) FROM scoped),
        COALESCE((
            SELECT jsonb_agg(row_to_json(paged))
            FROM (
                SELECT *
                FROM scoped
                ORDER BY
                    CASE WHEN LOWER(p_sort_by) = 'name' AND LOWER(p_sort_dir) = 'asc' THEN name END ASC,
                    CASE WHEN LOWER(p_sort_by) = 'name' AND LOWER(p_sort_dir) <> 'asc' THEN name END DESC,
                    CASE WHEN LOWER(p_sort_by) = 'students_count' AND LOWER(p_sort_dir) = 'asc' THEN students_count END ASC,
                    CASE WHEN LOWER(p_sort_by) = 'students_count' AND LOWER(p_sort_dir) <> 'asc' THEN students_count END DESC,
                    CASE WHEN LOWER(p_sort_by) = 'status' AND LOWER(p_sort_dir) = 'asc' THEN status END ASC,
                    CASE WHEN LOWER(p_sort_by) = 'status' AND LOWER(p_sort_dir) <> 'asc' THEN status END DESC,
                    CASE WHEN LOWER(p_sort_dir) = 'asc' THEN created_at END ASC,
                    created_at DESC
                LIMIT v_limit OFFSET v_offset
            ) paged
        ), '[]'::jsonb)
    INTO v_summary, v_total, v_items;

    RETURN jsonb_build_object(
        'items', v_items,
        'total', v_total,
        'page', GREATEST(COALESCE(p_page, 1), 1),
        'page_size', v_limit,
        'summary', v_summary
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_contact_admin_get_inbox(p_institute_id uuid, p_actor_id uuid, p_actor_role text, p_filters jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
    v_role TEXT := LOWER(COALESCE(p_actor_role, ''));
    v_view_all BOOLEAN := v_role IN ('super_admin', 'admin', 'director', 'principal', 'platform_owner', 'platform_super_admin');
    v_tab TEXT := UPPER(COALESCE(NULLIF(p_filters->>'tab', ''), 'ALL'));
    v_status TEXT := NULLIF(TRIM(COALESCE(p_filters->>'status', '')), '');
    v_priority TEXT := NULLIF(TRIM(COALESCE(p_filters->>'priority', '')), '');
    v_category TEXT := NULLIF(UPPER(TRIM(COALESCE(p_filters->>'category_code', ''))), '');
    v_dept TEXT := NULLIF(UPPER(TRIM(COALESCE(p_filters->>'department_code', ''))), '');
    v_campus_id UUID := NULLIF(p_filters->>'campus_id', '')::UUID;
    v_channel TEXT := NULLIF(TRIM(COALESCE(p_filters->>'source_channel', '')), '');
    v_sla_status TEXT := NULLIF(TRIM(COALESCE(p_filters->>'sla_status', '')), '');
    v_assigned_to TEXT := NULLIF(TRIM(COALESCE(p_filters->>'assigned_to', '')), '');
    v_search TEXT := NULLIF(TRIM(COALESCE(p_filters->>'search', '')), '');
    v_date_from TIMESTAMPTZ := NULLIF(p_filters->>'date_from', '')::TIMESTAMPTZ;
    v_date_to TIMESTAMPTZ := NULLIF(p_filters->>'date_to', '')::TIMESTAMPTZ;
    v_include_archived BOOLEAN := COALESCE((p_filters->>'include_archived')::BOOLEAN, FALSE) OR v_tab = 'ARCHIVED';
    v_sort_by TEXT := LOWER(COALESCE(NULLIF(p_filters->>'sort_by', ''), 'created_at'));
    v_sort_order TEXT := LOWER(COALESCE(NULLIF(p_filters->>'sort_order', ''), 'desc'));
    v_page INTEGER := GREATEST(COALESCE((p_filters->>'page')::INTEGER, 1), 1);
    v_page_size INTEGER := LEAST(GREATEST(COALESCE((p_filters->>'page_size')::INTEGER, 10), 1), 100);
    v_offset INTEGER := (v_page - 1) * v_page_size;
    v_kpis JSONB;
    v_rows JSONB := '[]'::jsonb;
    v_total BIGINT := 0;
BEGIN
    SELECT jsonb_build_object(
        'total', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam),
        'new_count', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam AND cq.status IN ('New', 'Pending')),
        'assigned_to_me', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam AND cq.assigned_to = p_actor_id),
        'in_progress', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam AND cq.status IN ('Assigned', 'In Progress', 'Reopened')),
        'waiting_for_response', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam AND cq.status = 'Waiting for Response'),
        'resolved', COUNT(*) FILTER (WHERE NOT cq.is_archived AND cq.status IN ('Resolved', 'Closed')),
        'spam', COUNT(*) FILTER (WHERE NOT cq.is_archived AND (cq.is_spam OR cq.status = 'Spam')),
        'archived', COUNT(*) FILTER (WHERE cq.is_archived),
        'unassigned', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam AND cq.assigned_to IS NULL AND cq.status NOT IN ('Resolved', 'Closed')),
        'overdue', COUNT(*) FILTER (WHERE NOT cq.is_archived AND NOT cq.is_spam AND cq.status NOT IN ('Resolved', 'Closed') AND cq.resolution_due_at < NOW())
    )
    INTO v_kpis
    FROM public.contact_queries cq
    WHERE (p_institute_id IS NULL OR cq.institute_id = p_institute_id)
      AND (v_view_all OR cq.assigned_to = p_actor_id);

    WITH filtered AS (
        SELECT
            cq.*,
            COALESCE(ap.full_name, NULLIF(cq.assigned_team, '')) AS assignee_display,
            ap.avatar_url AS assignee_avatar,
            c.name AS campus_name,
            COALESCE(cat_lv.value_name, cq.category_code) AS category_label,
            COALESCE(dept_lv.value_name, cq.department_code) AS department_label,
            (SELECT COUNT(*) FROM public.contact_enquiry_attachments a WHERE a.query_id = cq.id) AS attachment_count,
            CASE
                WHEN cq.status IN ('Resolved', 'Closed') THEN 'Met'
                WHEN cq.resolution_due_at IS NOT NULL AND cq.resolution_due_at < NOW() THEN 'Overdue'
                WHEN cq.resolution_due_at IS NOT NULL AND cq.resolution_due_at <= (NOW() + INTERVAL '4 hours') THEN 'Due Soon'
                ELSE COALESCE(cq.sla_status, 'On Track')
            END AS computed_sla_status
        FROM public.contact_queries cq
        LEFT JOIN public.profiles ap ON ap.id = cq.assigned_to
        LEFT JOIN public.campuses c ON c.id = cq.campus_id
        LEFT JOIN public.lookup_keys cat_lk ON cat_lk.institute_id = cq.institute_id AND cat_lk.key_code = 'CONTACT_ENQUIRY_CATEGORY' AND cat_lk.deleted_at IS NULL
        LEFT JOIN public.lookup_values cat_lv ON cat_lv.lookup_key_id = cat_lk.id AND UPPER(cat_lv.value_code) = UPPER(COALESCE(cq.category_code, '')) AND cat_lv.deleted_at IS NULL
        LEFT JOIN public.lookup_keys dept_lk ON dept_lk.institute_id = cq.institute_id AND dept_lk.key_code = 'DEPARTMENT' AND dept_lk.deleted_at IS NULL
        LEFT JOIN public.lookup_values dept_lv ON dept_lv.lookup_key_id = dept_lk.id AND UPPER(dept_lv.value_code) = UPPER(COALESCE(cq.department_code, '')) AND dept_lv.deleted_at IS NULL
        WHERE (p_institute_id IS NULL OR cq.institute_id = p_institute_id)
          AND (v_view_all OR cq.assigned_to = p_actor_id)
          AND (
              (v_tab = 'ARCHIVED' AND cq.is_archived = TRUE)
              OR (v_tab <> 'ARCHIVED' AND (v_include_archived OR cq.is_archived = FALSE))
          )
          AND (
              v_tab = 'ARCHIVED'
              OR v_tab = 'ALL' AND NOT cq.is_spam AND cq.status <> 'Spam'
              OR v_tab = 'NEW' AND NOT cq.is_spam AND cq.status IN ('New', 'Pending')
              OR v_tab = 'ASSIGNED_TO_ME' AND NOT cq.is_spam AND cq.assigned_to = p_actor_id
              OR v_tab = 'IN_PROGRESS' AND NOT cq.is_spam AND cq.status IN ('Assigned', 'In Progress', 'Reopened')
              OR v_tab = 'WAITING' AND NOT cq.is_spam AND cq.status = 'Waiting for Response'
              OR v_tab = 'RESOLVED' AND cq.status IN ('Resolved', 'Closed')
              OR v_tab = 'SPAM' AND (cq.is_spam OR cq.status = 'Spam')
              OR v_tab = 'OVERDUE' AND NOT cq.is_spam AND cq.status NOT IN ('Resolved', 'Closed') AND cq.resolution_due_at < NOW()
              OR v_tab = 'UNASSIGNED' AND NOT cq.is_spam AND cq.assigned_to IS NULL AND cq.status NOT IN ('Resolved', 'Closed')
          )
          AND (v_status IS NULL OR LOWER(cq.status) = LOWER(v_status))
          AND (v_priority IS NULL OR LOWER(cq.priority) = LOWER(v_priority))
          AND (v_category IS NULL OR UPPER(COALESCE(cq.category_code, '')) = v_category)
          AND (v_dept IS NULL OR UPPER(COALESCE(cq.department_code, '')) = v_dept)
          AND (v_campus_id IS NULL OR cq.campus_id = v_campus_id)
          AND (v_channel IS NULL OR LOWER(COALESCE(cq.source_channel, '')) = LOWER(v_channel))
          AND (v_assigned_to IS NULL OR (
                (v_assigned_to = 'UNASSIGNED' AND cq.assigned_to IS NULL)
                OR (v_assigned_to = 'ME' AND cq.assigned_to = p_actor_id)
                OR (cq.assigned_to::TEXT = v_assigned_to)
          ))
          AND (v_date_from IS NULL OR cq.created_at >= v_date_from)
          AND (v_date_to IS NULL OR cq.created_at <= v_date_to)
          AND (v_search IS NULL OR (
                cq.full_name ILIKE ('%' || v_search || '%')
                OR cq.email ILIKE ('%' || v_search || '%')
                OR COALESCE(cq.mobile_number, '') ILIKE ('%' || v_search || '%')
                OR COALESCE(cq.reference_number, '') ILIKE ('%' || v_search || '%')
                OR cq.subject ILIKE ('%' || v_search || '%')
                OR cq.message ILIKE ('%' || v_search || '%')
          ))
    ),
    sla_filtered AS (
        SELECT * FROM filtered
        WHERE (v_sla_status IS NULL OR LOWER(computed_sla_status) = LOWER(v_sla_status))
    ),
    numbered AS (
        SELECT *, COUNT(*) OVER() AS total_cnt
        FROM sla_filtered
        ORDER BY
            CASE WHEN v_sort_by = 'full_name' AND v_sort_order = 'asc' THEN LOWER(COALESCE(full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by = 'full_name' AND v_sort_order = 'desc' THEN LOWER(COALESCE(full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by = 'subject' AND v_sort_order = 'asc' THEN LOWER(COALESCE(subject, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by = 'subject' AND v_sort_order = 'desc' THEN LOWER(COALESCE(subject, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by IN ('department', 'department_code', 'department_label') AND v_sort_order = 'asc' THEN LOWER(COALESCE(department_label, department_code, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by IN ('department', 'department_code', 'department_label') AND v_sort_order = 'desc' THEN LOWER(COALESCE(department_label, department_code, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by IN ('assigned_to', 'assignee', 'assignee_display') AND v_sort_order = 'asc' THEN LOWER(COALESCE(assignee_display, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by IN ('assigned_to', 'assignee', 'assignee_display') AND v_sort_order = 'desc' THEN LOWER(COALESCE(assignee_display, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by = 'priority' AND v_sort_order = 'asc' THEN (CASE priority WHEN 'Urgent' THEN 4 WHEN 'High' THEN 3 WHEN 'Medium' THEN 2 ELSE 1 END) END ASC NULLS LAST,
            CASE WHEN v_sort_by = 'priority' AND v_sort_order = 'desc' THEN (CASE priority WHEN 'Urgent' THEN 4 WHEN 'High' THEN 3 WHEN 'Medium' THEN 2 ELSE 1 END) END DESC NULLS LAST,
            CASE WHEN v_sort_by = 'status' AND v_sort_order = 'asc' THEN LOWER(COALESCE(status, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by = 'status' AND v_sort_order = 'desc' THEN LOWER(COALESCE(status, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by IN ('sla', 'sla_status') AND v_sort_order = 'asc' THEN LOWER(COALESCE(computed_sla_status, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by IN ('sla', 'sla_status') AND v_sort_order = 'desc' THEN LOWER(COALESCE(computed_sla_status, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by IN ('channel', 'source_channel') AND v_sort_order = 'asc' THEN LOWER(COALESCE(source_channel, '')) END ASC NULLS LAST,
            CASE WHEN v_sort_by IN ('channel', 'source_channel') AND v_sort_order = 'desc' THEN LOWER(COALESCE(source_channel, '')) END DESC NULLS LAST,
            CASE WHEN v_sort_by IN ('updated_at', 'last_updated') AND v_sort_order = 'asc' THEN COALESCE(updated_at, created_at) END ASC NULLS LAST,
            CASE WHEN v_sort_by IN ('updated_at', 'last_updated') AND v_sort_order = 'desc' THEN COALESCE(updated_at, created_at) END DESC NULLS LAST,
            CASE WHEN v_sort_by = 'created_at' AND v_sort_order = 'asc' THEN created_at END ASC,
            created_at DESC
        LIMIT v_page_size OFFSET v_offset
    )
    SELECT
        COALESCE(MAX(total_cnt), 0),
        COALESCE(jsonb_agg(row_to_json(numbered)), '[]'::jsonb)
    INTO v_total, v_rows
    FROM numbered;

    RETURN jsonb_build_object(
        'success', TRUE,
        'kpis', v_kpis,
        'data', v_rows,
        'total', v_total,
        'page', v_page,
        'page_size', v_page_size
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_get_teams_directory(p_institute_id uuid, p_sprint_id uuid DEFAULT NULL::uuid, p_status character varying DEFAULT 'ALL'::character varying, p_department character varying DEFAULT 'ALL'::character varying, p_search character varying DEFAULT NULL::character varying, p_sort_by character varying DEFAULT 'NAME_ASC'::character varying, p_limit integer DEFAULT 10, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_sprint UUID := p_sprint_id;
    v_sprint_row RECORD;
    v_sprint_days INT := 14;
    v_working_days INT := 10;
    v_total_teams INT := 0;
    v_total_members INT := 0;
    v_total_capacity NUMERIC(10,2) := 0.0;
    v_total_allocated NUMERIC(10,2) := 0.0;
    v_avg_utilization NUMERIC(5,2) := 0.0;
    v_active_teams INT := 0;
    v_inactive_teams INT := 0;
    v_archived_teams INT := 0;
    v_teams_json JSONB := '[]'::jsonb;
    v_kpis_json JSONB;
    v_total_filtered INT := 0;
    v_status_up TEXT := UPPER(COALESCE(NULLIF(TRIM(p_status), ''), 'ALL'));
BEGIN
    IF v_sprint IS NULL THEN
        SELECT id INTO v_sprint FROM public.work_sprints
        WHERE institute_id = p_institute_id AND status = 'ACTIVE' AND COALESCE(is_archived, FALSE) = FALSE
        ORDER BY start_date DESC LIMIT 1;

        IF v_sprint IS NULL THEN
            SELECT id INTO v_sprint FROM public.work_sprints
            WHERE institute_id = p_institute_id AND COALESCE(is_archived, FALSE) = FALSE
            ORDER BY start_date DESC LIMIT 1;
        END IF;
    END IF;

    SELECT s.*,
           COALESCE(GREATEST(1, (s.end_date - s.start_date + 1)), 14) AS calc_duration_days
    INTO v_sprint_row
    FROM public.work_sprints s
    WHERE s.id = v_sprint;

    IF v_sprint_row.calc_duration_days IS NOT NULL THEN
        v_sprint_days := v_sprint_row.calc_duration_days;
        v_working_days := GREATEST(1, ROUND(v_sprint_days * 5.0 / 7.0)::INT);
    END IF;

    SELECT
        COUNT(t.id) FILTER (WHERE COALESCE(t.status, 'ACTIVE') <> 'ARCHIVED'),
        COALESCE(COUNT(t.id) FILTER (WHERE t.is_active = TRUE AND t.status = 'ACTIVE'), 0),
        COALESCE(COUNT(t.id) FILTER (WHERE (t.is_active = FALSE OR t.status <> 'ACTIVE') AND COALESCE(t.status, 'ACTIVE') <> 'ARCHIVED'), 0),
        COALESCE(COUNT(t.id) FILTER (WHERE t.status = 'ARCHIVED'), 0)
    INTO v_total_teams, v_active_teams, v_inactive_teams, v_archived_teams
    FROM public.work_teams t
    WHERE t.institute_id = p_institute_id;

    SELECT COUNT(wtm.id) INTO v_total_members
    FROM public.work_team_members wtm
    JOIN public.work_teams t ON t.id = wtm.team_id
    WHERE t.institute_id = p_institute_id AND t.status <> 'ARCHIVED';

    WITH team_calc AS (
        SELECT
            t.id AS team_id,
            COALESCE(SUM(
                COALESCE(
                    smc.override_value,
                    smc.available_hours,
                    GREATEST(0.0, (COALESCE(smc.working_days, v_working_days) - COALESCE(smc.days_off, 0.0)) * COALESCE(smc.daily_working_hours, wtm.daily_hours, 8.0)),
                    wtm.capacity_hours,
                    80.0
                )
            ), t.default_capacity_hours, 0.0) AS team_cap,
            COALESCE((
                SELECT SUM(COALESCE(wi.estimated_hours, 0.0))
                FROM public.work_items wi
                JOIN public.work_item_assignees wia ON wia.work_item_id = wi.id
                JOIN public.work_team_members wtm2 ON wtm2.user_id = wia.user_id AND wtm2.team_id = t.id
                WHERE wi.sprint_id = v_sprint
                  AND COALESCE(wi.is_archived, FALSE) = FALSE
            ), 0.0) AS team_plan
        FROM public.work_teams t
        LEFT JOIN public.work_team_members wtm ON wtm.team_id = t.id
        LEFT JOIN public.sprint_member_capacities smc
               ON smc.sprint_id = v_sprint
              AND (smc.team_id = t.id OR smc.team_id IS NULL)
              AND smc.user_id = wtm.user_id
        WHERE t.institute_id = p_institute_id AND t.is_active = TRUE AND t.status = 'ACTIVE'
        GROUP BY t.id, t.default_capacity_hours
    )
    SELECT COALESCE(SUM(team_cap), 0.0), COALESCE(SUM(team_plan), 0.0)
    INTO v_total_capacity, v_total_allocated
    FROM team_calc;

    IF v_total_capacity > 0 THEN
        v_avg_utilization := ROUND((v_total_allocated / v_total_capacity) * 100.0, 1);
    ELSE
        v_avg_utilization := 0.0;
    END IF;

    v_kpis_json := jsonb_build_object(
        'total_teams', v_total_teams,
        'total_members', v_total_members,
        'total_capacity_hours', v_total_capacity,
        'allocated_work_hours', v_total_allocated,
        'capacity_utilization_pct', v_avg_utilization,
        'active_teams', v_active_teams,
        'inactive_teams', v_inactive_teams,
        'archived_teams', v_archived_teams
    );

    SELECT COUNT(*) INTO v_total_filtered
    FROM public.work_teams t
    LEFT JOIN public.profiles p ON p.id = t.lead_id
    WHERE t.institute_id = p_institute_id
      AND (
          (v_status_up = 'ARCHIVED' AND t.status = 'ARCHIVED')
          OR (v_status_up = 'ALL_INCL_ARCHIVED')
          OR (v_status_up NOT IN ('ARCHIVED', 'ALL_INCL_ARCHIVED') AND COALESCE(t.status, 'ACTIVE') <> 'ARCHIVED'
              AND (v_status_up = 'ALL' OR (v_status_up = 'ACTIVE' AND t.is_active = TRUE AND t.status = 'ACTIVE') OR (v_status_up = 'INACTIVE' AND (t.is_active = FALSE OR t.status = 'INACTIVE'))))
      )
      AND (p_department IS NULL OR p_department = 'ALL' OR t.department ILIKE '%' || p_department || '%')
      AND (p_search IS NULL OR p_search = '' OR (
          t.name ILIKE '%' || p_search || '%' OR
          t.team_key ILIKE '%' || p_search || '%' OR
          t.department ILIKE '%' || p_search || '%' OR
          p.full_name ILIKE '%' || p_search || '%' OR
          p.email ILIKE '%' || p_search || '%'
      ));

    WITH filtered_teams AS (
        SELECT
            t.id,
            t.name,
            t.team_key,
            t.department,
            t.description,
            t.icon,
            t.color,
            t.is_active,
            t.status,
            t.tags,
            t.goal,
            t.created_at,
            t.updated_at,
            p.id AS lead_id,
            p.full_name AS lead_name,
            p.email AS lead_email,
            p.avatar_url AS lead_avatar,
            COALESCE(SUM(
                COALESCE(
                    smc.override_value,
                    smc.available_hours,
                    GREATEST(0.0, (COALESCE(smc.working_days, v_working_days) - COALESCE(smc.days_off, 0.0)) * COALESCE(smc.daily_working_hours, wtm.daily_hours, 8.0)),
                    wtm.capacity_hours,
                    80.0
                )
            ), t.default_capacity_hours, 0.0) AS capacity_hours,
            COALESCE((
                SELECT SUM(COALESCE(wi.estimated_hours, 0.0))
                FROM public.work_items wi
                JOIN public.work_item_assignees wia ON wia.work_item_id = wi.id
                JOIN public.work_team_members wtm2 ON wtm2.user_id = wia.user_id AND wtm2.team_id = t.id
                WHERE wi.sprint_id = v_sprint
                  AND COALESCE(wi.is_archived, FALSE) = FALSE
            ), 0.0) AS planned_hours,
            COUNT(wtm.id) AS member_count,
            (
                SELECT jsonb_agg(
                    jsonb_build_object(
                        'id', mem_p.id,
                        'name', mem_p.full_name,
                        'email', mem_p.email,
                        'avatar_url', mem_p.avatar_url,
                        'role', COALESCE(mem_m.role, mem_p.role, 'Member'),
                        'is_lead', COALESCE(mem_m.is_lead, FALSE)
                    ) ORDER BY mem_m.is_lead DESC, mem_p.full_name ASC
                )
                FROM public.work_team_members mem_m
                JOIN public.profiles mem_p ON mem_p.id = mem_m.user_id
                WHERE mem_m.team_id = t.id
            ) AS members_json
        FROM public.work_teams t
        LEFT JOIN public.profiles p ON p.id = t.lead_id
        LEFT JOIN public.work_team_members wtm ON wtm.team_id = t.id
        LEFT JOIN public.sprint_member_capacities smc
               ON smc.sprint_id = v_sprint
              AND (smc.team_id = t.id OR smc.team_id IS NULL)
              AND smc.user_id = wtm.user_id
        WHERE t.institute_id = p_institute_id
          AND (
              (v_status_up = 'ARCHIVED' AND t.status = 'ARCHIVED')
              OR (v_status_up = 'ALL_INCL_ARCHIVED')
              OR (v_status_up NOT IN ('ARCHIVED', 'ALL_INCL_ARCHIVED') AND COALESCE(t.status, 'ACTIVE') <> 'ARCHIVED'
                  AND (v_status_up = 'ALL' OR (v_status_up = 'ACTIVE' AND t.is_active = TRUE AND t.status = 'ACTIVE') OR (v_status_up = 'INACTIVE' AND (t.is_active = FALSE OR t.status = 'INACTIVE'))))
          )
          AND (p_department IS NULL OR p_department = 'ALL' OR t.department ILIKE '%' || p_department || '%')
          AND (p_search IS NULL OR p_search = '' OR (
              t.name ILIKE '%' || p_search || '%' OR
              t.team_key ILIKE '%' || p_search || '%' OR
              t.department ILIKE '%' || p_search || '%' OR
              p.full_name ILIKE '%' || p_search || '%' OR
              p.email ILIKE '%' || p_search || '%'
          ))
        GROUP BY t.id, p.id, p.full_name, p.email, p.avatar_url
        ORDER BY
            CASE WHEN p_sort_by = 'NAME_ASC' THEN LOWER(t.name) END ASC,
            CASE WHEN p_sort_by = 'NAME_DESC' THEN LOWER(t.name) END DESC,
            CASE WHEN p_sort_by = 'CODE_ASC' THEN LOWER(COALESCE(t.team_key, '')) END ASC,
            CASE WHEN p_sort_by = 'CODE_DESC' THEN LOWER(COALESCE(t.team_key, '')) END DESC,
            CASE WHEN p_sort_by = 'DEPT_ASC' THEN LOWER(COALESCE(t.department, '')) END ASC,
            CASE WHEN p_sort_by = 'DEPT_DESC' THEN LOWER(COALESCE(t.department, '')) END DESC,
            CASE WHEN p_sort_by = 'MEMBERS_ASC' THEN COUNT(wtm.id) END ASC,
            CASE WHEN p_sort_by = 'MEMBERS_DESC' THEN COUNT(wtm.id) END DESC,
            CASE WHEN p_sort_by = 'STATUS_ASC' THEN LOWER(COALESCE(t.status, 'ACTIVE')) END ASC,
            CASE WHEN p_sort_by = 'STATUS_DESC' THEN LOWER(COALESCE(t.status, 'ACTIVE')) END DESC,
            CASE WHEN p_sort_by = 'CREATED_DESC' THEN t.created_at END DESC,
            t.created_at DESC, t.id ASC
        LIMIT p_limit OFFSET p_offset
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', ft.id,
            'name', ft.name,
            'team_key', ft.team_key,
            'department', ft.department,
            'description', ft.description,
            'icon', ft.icon,
            'color', ft.color,
            'is_active', ft.is_active,
            'status', ft.status,
            'tags', COALESCE(ft.tags, ARRAY[]::TEXT[]),
            'goal', COALESCE(ft.goal, ''),
            'created_at', ft.created_at,
            'updated_at', ft.updated_at,
            'lead', jsonb_build_object(
                'id', ft.lead_id,
                'name', COALESCE(ft.lead_name, 'Unassigned'),
                'email', ft.lead_email,
                'avatar_url', ft.lead_avatar
            ),
            'member_count', ft.member_count,
            'members', COALESCE(ft.members_json, '[]'::jsonb),
            'capacity_hours', ft.capacity_hours,
            'planned_hours', ft.planned_hours,
            'remaining_hours', GREATEST(0.0, ft.capacity_hours - ft.planned_hours),
            'utilization_pct', CASE WHEN ft.capacity_hours > 0 THEN ROUND((ft.planned_hours / ft.capacity_hours) * 100.0, 1) ELSE 0.0 END
        )
    ), '[]'::jsonb) INTO v_teams_json
    FROM filtered_teams ft;

    RETURN jsonb_build_object(
        'success', TRUE,
        'sprint_id', v_sprint,
        'sprint_name', v_sprint_row.name,
        'kpis', v_kpis_json,
        'total_count', v_total_filtered,
        'teams', v_teams_json
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_work_restore_team(p_institute_id uuid, p_team_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_name TEXT;
BEGIN
    UPDATE public.work_teams
    SET is_active = TRUE,
        status = 'ACTIVE',
        updated_at = NOW()
    WHERE id = p_team_id AND institute_id = p_institute_id
    RETURNING name INTO v_name;

    IF v_name IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Archived team not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', p_team_id, 'name', v_name, 'status', 'ACTIVE');
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_work_restore_sprint(p_institute_id uuid, p_sprint_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_name TEXT;
    v_status TEXT;
BEGIN
    UPDATE public.work_sprints
    SET is_archived = FALSE,
        deleted_at = NULL,
        status = CASE WHEN UPPER(COALESCE(status, '')) = 'ARCHIVED' THEN 'PLANNING' ELSE COALESCE(status, 'PLANNING') END,
        updated_at = NOW()
    WHERE id = p_sprint_id AND institute_id = p_institute_id
    RETURNING name, status INTO v_name, v_status;

    IF v_name IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Archived sprint not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', p_sprint_id, 'name', v_name, 'status', v_status);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_hr_restore_policy(p_institute_id uuid, p_policy_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_title TEXT;
BEGIN
    UPDATE public.hr_policies
    SET is_deleted = FALSE,
        deleted_at = NULL,
        status = 'DRAFT',
        updated_at = NOW()
    WHERE id = p_policy_id AND institute_id = p_institute_id
    RETURNING title INTO v_title;

    IF v_title IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Policy not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', p_policy_id, 'title', v_title, 'status', 'DRAFT');
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_hr_restore_document(p_institute_id uuid, p_document_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_name TEXT;
BEGIN
    UPDATE public.hr_documents
    SET is_deleted = FALSE,
        is_archived = FALSE,
        deleted_at = NULL,
        status = 'ACTIVE',
        updated_at = NOW()
    WHERE id = p_document_id AND institute_id = p_institute_id
    RETURNING document_name INTO v_name;

    IF v_name IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Document not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', p_document_id, 'document_name', v_name, 'status', 'ACTIVE');
END;
$function$;
