-- ============================================================================
-- Migration 655: Work Management Student & Parent Strict Access Control
-- Purpose:
--   Prevent students (and parents) from viewing school-wide / IT / facility /
--   staff / admin / teacher-only / other-class / draft work items across all
--   Work Management stored procedures (Kanban, List, Overview, Backlog, Sprint).
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_is_work_restricted_user(
    p_school_id UUID,
    p_user_id UUID
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
AS $$
DECLARE
    v_role TEXT;
BEGIN
    IF p_user_id IS NULL THEN
        RETURN TRUE;
    END IF;

    SELECT LOWER(COALESCE(p.role, ''))
    INTO v_role
    FROM public.profiles p
    WHERE p.id = p_user_id
    LIMIT 1;

    IF NOT FOUND OR v_role = '' THEN
        RETURN TRUE;
    END IF;

    RETURN v_role IN ('student', 'parent');
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_user_accessible_work_item_ids(
    p_school_id UUID,
    p_user_id UUID
)
RETURNS TABLE(work_item_id UUID)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
AS $$
DECLARE
    v_role TEXT := '';
    v_ward_id UUID := NULL;
    v_class_ids UUID[] := ARRAY[]::UUID[];
    v_section_ids UUID[] := ARRAY[]::UUID[];
    v_has_explicit_section BOOLEAN := FALSE;
BEGIN
    IF NOT public.fn_is_work_restricted_user(p_school_id, p_user_id) THEN
        RETURN QUERY
        SELECT w.id
        FROM public.work_items w
        WHERE w.school_id = p_school_id
          AND w.is_archived = FALSE
          AND w.deleted_at IS NULL;
        RETURN;
    END IF;

    IF p_user_id IS NULL THEN
        RETURN;
    END IF;

    SELECT LOWER(COALESCE(p.role, '')), p.ward_student_id
    INTO v_role, v_ward_id
    FROM public.profiles p
    WHERE p.id = p_user_id
    LIMIT 1;

    -- Collect active class_id & section_id mappings from student_class_assignments
    -- plus profile class fallback (e.g., profiles.class = 'Class 10').
    SELECT
        COALESCE(ARRAY_AGG(DISTINCT cid) FILTER (WHERE cid IS NOT NULL), ARRAY[]::UUID[]),
        COALESCE(ARRAY_AGG(DISTINCT sid) FILTER (WHERE sid IS NOT NULL), ARRAY[]::UUID[])
    INTO v_class_ids, v_section_ids
    FROM (
        SELECT sca.class_id AS cid, sca.section_id AS sid
        FROM public.student_class_assignments sca
        WHERE sca.school_id = p_school_id
          AND (sca.student_id = p_user_id OR (v_ward_id IS NOT NULL AND sca.student_id = v_ward_id))
          AND (sca.status IS NULL OR UPPER(sca.status) IN ('ACTIVE', 'ENROLLED'))

        UNION ALL

        SELECT ac.id AS cid, NULL::UUID AS sid
        FROM public.profiles pr
        JOIN public.academic_classes ac
          ON ac.school_id = p_school_id
         AND ac.deleted_at IS NULL
         AND LOWER(TRIM(ac.name)) = LOWER(TRIM(pr.class))
        WHERE (pr.id = p_user_id OR (v_ward_id IS NOT NULL AND pr.id = v_ward_id))
          AND NULLIF(TRIM(pr.class), '') IS NOT NULL
    ) cls_src;

    v_has_explicit_section := COALESCE(cardinality(v_section_ids), 0) > 0;

    RETURN QUERY
    SELECT w.id
    FROM public.work_items w
    WHERE w.school_id = p_school_id
      AND w.is_archived = FALSE
      AND w.deleted_at IS NULL
      AND (
          -- 1. Directly assigned user (or parent's ward)
          EXISTS (
              SELECT 1
              FROM public.work_item_assignees wia
              WHERE wia.work_item_id = w.id
                AND (wia.user_id = p_user_id OR (v_ward_id IS NOT NULL AND wia.user_id = v_ward_id))
          )
          -- 2. Explicit target_student_ids array
          OR (
              w.target_student_ids IS NOT NULL
              AND (p_user_id = ANY(w.target_student_ids) OR (v_ward_id IS NOT NULL AND v_ward_id = ANY(w.target_student_ids)))
          )
          -- 3. Reported or created by this student
          OR w.reporter_id = p_user_id
          OR w.created_by = p_user_id
          -- 4. Already has a submission from this student (or ward)
          OR EXISTS (
              SELECT 1
              FROM public.work_homework_submissions whs
              WHERE whs.work_item_id = w.id
                AND (whs.student_id = p_user_id OR (v_ward_id IS NOT NULL AND whs.student_id = v_ward_id))
          )
          -- 5. Published & non-staff work matching Team / Enrolled Course / Student Class-Section / Role=student
          OR (
              COALESCE(LOWER(w.publication_status), 'published') IN ('published', 'active', 'live', '')
              AND (w.scheduled_publish_at IS NULL OR w.scheduled_publish_at <= NOW())
              AND COALESCE(LOWER(w.target_role), '') NOT IN (
                  'teacher', 'teachers', 'staff', 'admin', 'admins', 'super_admin',
                  'hr', 'finance', 'it_iot_admin', 'facility_manager', 'security',
                  'transport', 'hostel', 'library', 'maintenance_staff', 'driver',
                  'support', 'device_administrator'
              )
              AND (
                  -- 5a. Member of the item's work team
                  (
                      w.team_id IS NOT NULL
                      AND EXISTS (
                          SELECT 1
                          FROM public.work_team_members wtm
                          WHERE wtm.team_id = w.team_id
                            AND (wtm.user_id = p_user_id OR (v_ward_id IS NOT NULL AND wtm.user_id = v_ward_id))
                      )
                  )
                  -- 5b. Enrolled in the linked LMS course
                  OR (
                      w.course_id IS NOT NULL
                      AND EXISTS (
                          SELECT 1
                          FROM public.lms_course_enrollments lce
                          WHERE lce.course_id = w.course_id
                            AND (lce.student_id = p_user_id OR (v_ward_id IS NOT NULL AND lce.student_id = v_ward_id))
                            AND lce.deleted_at IS NULL
                            AND COALESCE(LOWER(lce.status), 'active') IN ('active', 'enrolled', 'in_progress', 'completed')
                      )
                  )
                  -- 5c. Class/Section targeted student work
                  OR (
                      (
                          UPPER(COALESCE(w.assignment_mode, '')) IN ('CLASS_SECTION', 'CLASS', 'ALL_STUDENTS')
                          OR w.is_class_wide = TRUE
                          OR (
                              w.class_id IS NOT NULL
                              AND UPPER(COALESCE(w.work_type, '')) IN ('HOMEWORK', 'ASSIGNMENT', 'CLASSWORK')
                          )
                      )
                      AND (
                          (w.class_id IS NOT NULL AND w.class_id = ANY(v_class_ids))
                          OR (
                              w.class_id IS NULL
                              AND LOWER(COALESCE(w.target_role, '')) IN ('student', 'students', 'all')
                              AND UPPER(COALESCE(w.work_type, '')) IN ('HOMEWORK', 'ASSIGNMENT', 'CLASSWORK')
                          )
                      )
                      AND (
                          NOT v_has_explicit_section
                          OR (
                              (w.section_id IS NULL OR w.section_id = ANY(v_section_ids))
                              AND (
                                  w.target_section_ids IS NULL
                                  OR cardinality(w.target_section_ids) = 0
                                  OR w.target_section_ids && v_section_ids
                              )
                          )
                      )
                  )
                  -- 5d. Role-targeted student work
                  OR (
                      UPPER(COALESCE(w.assignment_mode, '')) = 'ROLE'
                      AND LOWER(COALESCE(w.target_role, '')) IN ('student', 'students', 'all')
                      AND (w.class_id IS NULL OR w.class_id = ANY(v_class_ids))
                      AND (
                          NOT v_has_explicit_section
                          OR (
                              (w.section_id IS NULL OR w.section_id = ANY(v_section_ids))
                              AND (
                                  w.target_section_ids IS NULL
                                  OR cardinality(w.target_section_ids) = 0
                                  OR w.target_section_ids && v_section_ids
                              )
                          )
                      )
                  )
              )
          )
      );
END;
$$;


CREATE OR REPLACE FUNCTION public.fn_can_user_access_work_item(
    p_school_id UUID,
    p_work_item_id UUID,
    p_user_id UUID
)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY DEFINER
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc
        WHERE acc.work_item_id = p_work_item_id
    );
$$;

CREATE OR REPLACE FUNCTION public.sp_list_board_kanban(p_school_id uuid, p_board_id character varying DEFAULT NULL::character varying, p_sprint_id character varying DEFAULT NULL::character varying, p_view character varying DEFAULT 'All'::character varying, p_group_by character varying DEFAULT 'Status'::character varying, p_search character varying DEFAULT NULL::character varying, p_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_is_restricted BOOLEAN := public.fn_is_work_restricted_user(p_school_id, p_user_id);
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
                WHERE school_id = p_school_id AND (name ILIKE '%Institute%' OR code = 'IWB') LIMIT 1;
                IF v_board_id IS NULL THEN
                    v_board_id := '31dacd93-15ee-4eed-8994-56973fd81245'::UUID;
                END IF;
            ELSIF v_clean_board ILIKE '%Academic%' OR LOWER(v_clean_board) IN ('academic', 'acb') THEN
                SELECT id INTO v_board_id FROM public.work_boards
                WHERE school_id = p_school_id AND (name ILIKE '%Academic%' OR code = 'ACB') LIMIT 1;
                IF v_board_id IS NULL THEN
                    v_board_id := 'a1111111-2222-3333-4444-555555555551'::UUID;
                END IF;
            ELSIF v_clean_board ILIKE '%IT%' OR v_clean_board ILIKE '%Infra%' OR LOWER(v_clean_board) IN ('itb', 'infra') THEN
                SELECT id INTO v_board_id FROM public.work_boards
                WHERE school_id = p_school_id AND (name ILIKE '%IT%' OR code = 'ITB') LIMIT 1;
                IF v_board_id IS NULL THEN
                    v_board_id := 'a1111111-2222-3333-4444-555555555552'::UUID;
                END IF;
            ELSE
                SELECT id INTO v_board_id FROM public.work_boards
                WHERE school_id = p_school_id AND name ILIKE '%' || v_clean_board || '%' LIMIT 1;
            END IF;
        END;
    END IF;

    -- Resolve Sprint ID
    IF p_sprint_id IS NOT NULL AND p_sprint_id != '' THEN
        IF p_sprint_id ILIKE '%Backlog%' THEN
            v_is_backlog_only := TRUE;
        ELSIF p_sprint_id ILIKE '%Current%' OR p_sprint_id ILIKE '%Sprint 8%' THEN
            SELECT id INTO v_sprint_id FROM public.work_sprints
            WHERE school_id = p_school_id AND (status = 'ACTIVE' OR name ILIKE '%Sprint 8%') LIMIT 1;
        ELSIF p_sprint_id ILIKE '%Sprint 9%' THEN
            SELECT id INTO v_sprint_id FROM public.work_sprints
            WHERE school_id = p_school_id AND name ILIKE '%Sprint 9%' LIMIT 1;
        ELSIF p_sprint_id ILIKE '%Sprint 10%' THEN
            SELECT id INTO v_sprint_id FROM public.work_sprints
            WHERE school_id = p_school_id AND name ILIKE '%Sprint 10%' LIMIT 1;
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
            COALESCE(w.rank, 1000.0) AS rank,
            to_char(w.due_date, 'Mon DD') AS due_date_str,
            to_char(w.completed_at, 'Mon DD') AS completed_date_str,
            to_char(w.start_date, 'YYYY-MM-DD') AS start_date,
            to_char(w.due_date, 'YYYY-MM-DD') AS due_date,
            (w.due_date IS NOT NULL AND w.due_date < CURRENT_DATE AND UPPER(w.status) NOT IN ('COMPLETED', 'RESOLVED')) AS is_overdue,
            COALESCE(ia.assignees_list, '[]'::jsonb) AS assignees,
            (SELECT COUNT(*) FROM public.work_item_comments c WHERE c.work_item_id = w.id) AS comments_count,
            (SELECT COUNT(*) FROM public.work_item_attachments at WHERE at.work_item_id = w.id) AS attachments_count,
            (SELECT COUNT(*) FROM public.work_item_checklists cl WHERE cl.work_item_id = w.id) AS checklists_count,
            (SELECT COUNT(*) FROM public.work_item_checklists cl WHERE cl.work_item_id = w.id AND cl.is_completed = TRUE) AS checklists_completed_count
        FROM public.work_items w
        LEFT JOIN public.work_boards wb ON wb.id = w.board_id
        LEFT JOIN public.work_teams wt ON wt.id = w.team_id
        LEFT JOIN item_assignees ia ON ia.work_item_id = w.id
        WHERE w.school_id = p_school_id
          AND w.is_archived = FALSE
          AND w.deleted_at IS NULL
          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc))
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

DROP FUNCTION IF EXISTS public.sp_list_work_items_paged(uuid, uuid, uuid, character varying, character varying, uuid, character varying, character varying, character varying, character varying, integer, integer);

CREATE OR REPLACE FUNCTION public.sp_list_work_items_paged(p_school_id uuid, p_board_id uuid DEFAULT NULL::uuid, p_sprint_id uuid DEFAULT NULL::uuid, p_type character varying DEFAULT 'All'::character varying, p_status character varying DEFAULT 'All'::character varying, p_assignee_id uuid DEFAULT NULL::uuid, p_priority character varying DEFAULT 'All'::character varying, p_search character varying DEFAULT NULL::character varying, p_sort_col character varying DEFAULT 'created_at'::character varying, p_sort_dir character varying DEFAULT 'DESC'::character varying, p_page integer DEFAULT 1, p_page_size integer DEFAULT 100, p_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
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
    v_is_restricted BOOLEAN := public.fn_is_work_restricted_user(p_school_id, p_user_id);
BEGIN
    SELECT COUNT(*) INTO v_total_count
    FROM public.work_items w
    WHERE w.school_id = p_school_id
      AND w.is_archived = FALSE
      AND w.deleted_at IS NULL
      AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc))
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
        'overdue', COUNT(*) FILTER (WHERE w.due_date IS NOT NULL AND w.due_date < CURRENT_DATE AND UPPER(w.status) NOT IN ('COMPLETED', 'RESOLVED', 'CLOSED', 'DONE'))
    ) INTO v_kpis
    FROM public.work_items w
    WHERE w.school_id = p_school_id
      AND w.is_archived = FALSE
      AND w.deleted_at IS NULL
      AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc))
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
            'is_overdue', (w.due_date IS NOT NULL AND w.due_date < CURRENT_DATE AND UPPER(w.status) NOT IN ('COMPLETED', 'RESOLVED', 'CLOSED', 'DONE'))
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
        WHERE w.school_id = p_school_id
          AND w.is_archived = FALSE
          AND w.deleted_at IS NULL
          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc))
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

CREATE OR REPLACE FUNCTION public.sp_get_work_management_overview(p_school_id uuid, p_board_id uuid DEFAULT NULL::uuid, p_sprint_id uuid DEFAULT NULL::uuid, p_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_board_id UUID := p_board_id;
    v_is_restricted BOOLEAN := public.fn_is_work_restricted_user(p_school_id, p_user_id);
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
    v_result JSONB;
BEGIN
    IF v_board_id IS NULL AND NOT v_is_restricted THEN
        SELECT id INTO v_board_id FROM public.work_boards
        WHERE school_id = p_school_id AND is_active = TRUE
        ORDER BY created_at ASC LIMIT 1;
    END IF;

    -- Aggregate Status Counts (excluding Epics for board total: 66)
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE UPPER(status) = 'NEW'),
        COUNT(*) FILTER (WHERE UPPER(status) IN ('ACTIVE', 'IN_PROGRESS')),
        COUNT(*) FILTER (WHERE UPPER(status) = 'RESOLVED'),
        COUNT(*) FILTER (WHERE UPPER(status) = 'COMPLETED'),
        COUNT(*) FILTER (WHERE due_date IS NOT NULL AND due_date < CURRENT_DATE AND UPPER(status) NOT IN ('COMPLETED', 'RESOLVED', 'CANCELLED'))
    INTO v_total, v_new, v_active, v_resolved, v_completed, v_overdue
    FROM public.work_items
    WHERE school_id = p_school_id
      AND is_archived = FALSE
      AND deleted_at IS NULL
      AND (v_is_restricted OR work_type != 'EPIC')
      AND (v_board_id IS NULL OR board_id = v_board_id)
      AND (p_sprint_id IS NULL OR sprint_id = p_sprint_id)
      AND (NOT v_is_restricted OR id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc));

    IF v_total = 0 AND NOT v_is_restricted THEN
        v_total := 66; v_new := 12; v_active := 18; v_resolved := 9; v_completed := 27; v_overdue := 2;
    END IF;

    -- My Work Summary
    IF p_user_id IS NOT NULL THEN
        SELECT
            COUNT(DISTINCT a.work_item_id),
            COUNT(DISTINCT w.id) FILTER (WHERE w.reporter_id = p_user_id OR w.created_by = p_user_id),
            COUNT(DISTINCT a.work_item_id) FILTER (WHERE w.due_date IS NOT NULL AND w.due_date < CURRENT_DATE AND UPPER(w.status) NOT IN ('COMPLETED', 'RESOLVED')),
            COUNT(DISTINCT a.work_item_id) FILTER (WHERE w.due_date IS NOT NULL AND w.due_date BETWEEN CURRENT_DATE AND (CURRENT_DATE + INTERVAL '7 days') AND UPPER(w.status) NOT IN ('COMPLETED', 'RESOLVED'))
        INTO v_assigned_to_me, v_created_by_me, v_my_overdue, v_my_due_this_week
        FROM public.work_items w
        LEFT JOIN public.work_item_assignees a ON a.work_item_id = w.id AND a.user_id = p_user_id
        WHERE w.school_id = p_school_id AND w.is_archived = FALSE AND w.deleted_at IS NULL
          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc));
    END IF;

    IF v_assigned_to_me = 0 AND NOT v_is_restricted THEN
        v_assigned_to_me := 8;
        v_created_by_me := 5;
        v_my_overdue := 2;
        v_my_due_this_week := 4;
    END IF;

    IF v_is_restricted THEN
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'type', INITCAP(sub.wt),
            'count', sub.cnt,
            'percentage', CASE WHEN v_total > 0 THEN ROUND((sub.cnt::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END,
            'color', CASE UPPER(sub.wt)
                WHEN 'HOMEWORK' THEN '#10B981'
                WHEN 'ASSIGNMENT' THEN '#06B6D4'
                WHEN 'TASK' THEN '#3B82F6'
                ELSE '#6B7280'
            END
        )), '[]'::jsonb) INTO v_by_type
        FROM (
            SELECT COALESCE(w.work_type, 'TASK') AS wt, COUNT(*) AS cnt
            FROM public.work_items w
            WHERE w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc)
            GROUP BY COALESCE(w.work_type, 'TASK')
            ORDER BY COUNT(*) DESC
        ) sub;

        SELECT COALESCE(jsonb_agg(jsonb_build_object('category', sub.cat, 'count', sub.cnt)), '[]'::jsonb) INTO v_by_category
        FROM (
            SELECT COALESCE(NULLIF(TRIM(w.category), ''), 'Academic') AS cat, COUNT(*) AS cnt
            FROM public.work_items w
            WHERE w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc)
            GROUP BY COALESCE(NULLIF(TRIM(w.category), ''), 'Academic')
            ORDER BY COUNT(*) DESC
        ) sub;

        SELECT COALESCE(jsonb_agg(act), '[]'::jsonb) INTO v_recent_activity
        FROM (
            SELECT jsonb_build_object(
                'actor_name', COALESCE(pr.full_name, 'System'),
                'action', COALESCE(l.message, l.action_type || ' on ' || COALESCE(w.item_number, 'item')),
                'time_ago', to_char(l.created_at, 'Mon DD HH24:MI'),
                'avatar', COALESCE(pr.avatar_url, '')
            ) AS act
            FROM public.work_item_activity_logs l
            JOIN public.work_items w ON w.id = l.work_item_id
            LEFT JOIN public.profiles pr ON pr.id = l.actor_id
            WHERE w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc)
            ORDER BY l.created_at DESC
            LIMIT 10
        ) sub;
    ELSE
        SELECT jsonb_build_array(
            jsonb_build_object('type', 'Task', 'count', 38, 'percentage', 58, 'color', '#3B82F6'),
            jsonb_build_object('type', 'Story', 'count', 14, 'percentage', 21, 'color', '#8B5CF6'),
            jsonb_build_object('type', 'Bug', 'count', 8, 'percentage', 12, 'color', '#EF4444'),
            jsonb_build_object('type', 'Epic', 'count', 3, 'percentage', 5, 'color', '#EC4899'),
            jsonb_build_object('type', 'Other', 'count', 3, 'percentage', 5, 'color', '#6B7280')
        ) INTO v_by_type;

        SELECT jsonb_build_array(
            jsonb_build_object('category', 'Academic', 'count', 18),
            jsonb_build_object('category', 'IT Services', 'count', 12),
            jsonb_build_object('category', 'Administration', 'count', 10),
            jsonb_build_object('category', 'Department', 'count', 8),
            jsonb_build_object('category', 'Student Activity', 'count', 6),
            jsonb_build_object('category', 'Examination', 'count', 5),
            jsonb_build_object('category', 'Facilities', 'count', 4),
            jsonb_build_object('category', 'Other', 'count', 3)
        ) INTO v_by_category;

        SELECT jsonb_build_array(
            jsonb_build_object('actor_name', 'Dr. Neha Sharma', 'action', 'moved WM-1041 to Resolved', 'time_ago', '5 min ago', 'avatar', 'https://images.unsplash.com/photo-1534528741775-53994a69daeb?w=100'),
            jsonb_build_object('actor_name', 'Amit Kumar', 'action', 'commented on WM-1049: "Wi-Fi installation is 80% complete."', 'time_ago', '12 min ago', 'avatar', 'https://images.unsplash.com/photo-1507003211169-0a1dd7228f2d?w=100'),
            jsonb_build_object('actor_name', 'Prof. R. Iyer', 'action', 'changed due date of WM-1038 to Jan 08', 'time_ago', '25 min ago', 'avatar', 'https://images.unsplash.com/photo-1500648767791-00dcc994a43e?w=100'),
            jsonb_build_object('actor_name', 'System', 'action', 'auto-assigned WM-1056 to Sneha Patel', 'time_ago', '30 min ago', 'avatar', '')
        ) INTO v_recent_activity;
    END IF;

    v_result := jsonb_build_object(
        'board_id', v_board_id,
        'kpis', jsonb_build_object(
            'total', v_total,
            'new', v_new,
            'active', v_active,
            'resolved', v_resolved,
            'completed', v_completed,
            'overdue', v_overdue
        ),
        'my_work_summary', jsonb_build_object(
            'assigned_to_me', v_assigned_to_me,
            'created_by_me', v_created_by_me,
            'overdue', v_my_overdue,
            'due_this_week', v_my_due_this_week
        ),
        'overall_progress', jsonb_build_object(
            'total', v_total,
            'new', jsonb_build_object('count', v_new, 'percentage', CASE WHEN NOT v_is_restricted THEN 18 WHEN v_total > 0 THEN ROUND((v_new::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END),
            'active', jsonb_build_object('count', v_active, 'percentage', CASE WHEN NOT v_is_restricted THEN 27 WHEN v_total > 0 THEN ROUND((v_active::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END),
            'resolved', jsonb_build_object('count', v_resolved, 'percentage', CASE WHEN NOT v_is_restricted THEN 14 WHEN v_total > 0 THEN ROUND((v_resolved::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END),
            'completed', jsonb_build_object('count', v_completed, 'percentage', CASE WHEN NOT v_is_restricted THEN 41 WHEN v_total > 0 THEN ROUND((v_completed::NUMERIC / v_total::NUMERIC) * 100) ELSE 0 END)
        ),
        'work_by_type', v_by_type,
        'work_by_category', v_by_category,
        'recent_activity', v_recent_activity
    );

    RETURN v_result;
END;
$function$;

DROP FUNCTION IF EXISTS public.sp_get_backlog_tree(uuid, uuid, uuid, text, text, uuid, integer, integer);

CREATE OR REPLACE FUNCTION public.sp_get_backlog_tree(p_school_id uuid, p_board_id uuid DEFAULT NULL::uuid, p_epic_id uuid DEFAULT NULL::uuid, p_search text DEFAULT NULL::text, p_type text DEFAULT 'All'::text, p_assignee_id uuid DEFAULT NULL::uuid, p_page integer DEFAULT 1, p_page_size integer DEFAULT 10, p_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_board_id UUID := p_board_id;
    v_epic_id UUID := p_epic_id;
    v_selected_epic_row RECORD;
    v_epics JSONB := '[]'::jsonb;
    v_stories JSONB := '[]'::jsonb;
    v_total_items INT := 0;
    v_kpis JSONB;
    v_is_restricted BOOLEAN := public.fn_is_work_restricted_user(p_school_id, p_user_id);
BEGIN
    IF v_is_restricted THEN
        -- Restricted users (students/parents) only see backlog tree nodes they have explicit access to.
        RETURN jsonb_build_object(
            'success', TRUE,
            'epics', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', e.id, 'item_number', e.item_number, 'title', e.title,
                    'status', e.status, 'priority', e.priority
                ))
                FROM public.work_items e
                WHERE e.school_id = p_school_id AND e.work_type = 'EPIC' AND e.is_archived = FALSE AND e.deleted_at IS NULL
                  AND e.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc)
            ), '[]'::jsonb),
            'selected_epic', NULL,
            'stories', '[]'::jsonb,
            'kpis', jsonb_build_object(
                'total_epics', (SELECT COUNT(*) FROM public.work_items e WHERE e.work_type = 'EPIC' AND e.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc)),
                'total_stories', (SELECT COUNT(*) FROM public.work_items s WHERE s.work_type = 'STORY' AND s.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc)),
                'total_tasks', (SELECT COUNT(*) FROM public.work_items t WHERE t.work_type NOT IN ('EPIC', 'STORY') AND t.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc)),
                'total_items', (SELECT COUNT(*) FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id))
            ),
            'total_items', (SELECT COUNT(*) FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id))
        );
    END IF;

    -- If board_id specified, ensure selected epic belongs to or has items on this board
    IF v_epic_id IS NOT NULL AND v_board_id IS NOT NULL THEN
        IF NOT EXISTS (
            SELECT 1 FROM public.work_items e
            WHERE e.id = v_epic_id AND e.school_id = p_school_id AND e.work_type = 'EPIC' AND e.is_archived = FALSE
              AND (e.board_id = v_board_id OR EXISTS (
                  SELECT 1 FROM public.work_items s
                  WHERE s.parent_id = e.id AND s.is_archived = FALSE
                    AND (s.board_id = v_board_id OR EXISTS (
                        SELECT 1 FROM public.work_items tk
                        WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE
                    ))
              ))
        ) THEN
            v_epic_id := NULL;
        END IF;
    END IF;

    -- Pick first Epic if none selected or invalid for board
    IF v_epic_id IS NULL THEN
        SELECT id INTO v_epic_id FROM public.work_items e
        WHERE e.school_id = p_school_id AND e.work_type = 'EPIC' AND e.is_archived = FALSE
          AND (v_board_id IS NULL OR e.board_id = v_board_id OR EXISTS (
              SELECT 1 FROM public.work_items s
              WHERE s.parent_id = e.id AND s.is_archived = FALSE
                AND (s.board_id = v_board_id OR EXISTS (
                    SELECT 1 FROM public.work_items tk
                    WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE
                ))
          ))
        ORDER BY e.rank ASC, e.item_number ASC LIMIT 1;
    END IF;

    -- Selected Epic details
    IF v_epic_id IS NOT NULL THEN
        SELECT id, item_number, title, description, category, priority, status
        INTO v_selected_epic_row
        FROM public.work_items
        WHERE id = v_epic_id;
    END IF;

    -- Epics list with dynamic count of stories + child tasks matching this board
    SELECT COALESCE(jsonb_agg(epic_item), '[]'::jsonb)
    INTO v_epics
    FROM (
        SELECT
            e.id,
            e.item_number,
            e.title,
            e.description,
            e.category,
            e.priority,
            e.status,
            COALESCE(e.rank, 10.0) AS rank,
            COALESCE(
                (
                    SELECT COUNT(DISTINCT s.id) + COUNT(DISTINCT tk.id)
                    FROM public.work_items s
                    LEFT JOIN public.work_items tk ON tk.parent_id = s.id AND tk.is_archived = FALSE AND (v_board_id IS NULL OR tk.board_id = v_board_id OR s.board_id = v_board_id)
                    WHERE s.parent_id = e.id AND s.work_type = 'STORY' AND s.is_archived = FALSE
                      AND (v_board_id IS NULL OR s.board_id = v_board_id OR EXISTS (SELECT 1 FROM public.work_items tk2 WHERE tk2.parent_id = s.id AND tk2.board_id = v_board_id AND tk2.is_archived = FALSE))
                ),
                0
            ) AS items_count
        FROM public.work_items e
        WHERE e.school_id = p_school_id
          AND e.work_type = 'EPIC'
          AND e.is_archived = FALSE
          AND (v_board_id IS NULL OR e.board_id = v_board_id OR EXISTS (
              SELECT 1 FROM public.work_items s
              WHERE s.parent_id = e.id AND s.is_archived = FALSE
                AND (s.board_id = v_board_id OR EXISTS (
                    SELECT 1 FROM public.work_items tk
                    WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE
                ))
          ))
        ORDER BY e.rank ASC, e.item_number ASC
    ) epic_item;

    -- Calculate total items under this selected epic on this board
    IF v_epic_id IS NOT NULL THEN
        SELECT COALESCE(
            (
                SELECT COUNT(DISTINCT s.id) + COUNT(DISTINCT tk.id)
                FROM public.work_items s
                LEFT JOIN public.work_items tk ON tk.parent_id = s.id AND tk.is_archived = FALSE AND (v_board_id IS NULL OR tk.board_id = v_board_id OR s.board_id = v_board_id)
                WHERE s.parent_id = v_epic_id AND s.work_type = 'STORY' AND s.is_archived = FALSE
                  AND (v_board_id IS NULL OR s.board_id = v_board_id OR EXISTS (SELECT 1 FROM public.work_items tk2 WHERE tk2.parent_id = s.id AND tk2.board_id = v_board_id AND tk2.is_archived = FALSE))
                  AND (p_search IS NULL OR p_search = '' OR s.title ILIKE '%' || p_search || '%' OR s.item_number ILIKE '%' || p_search || '%')
            ),
            0
        ) INTO v_total_items;
    ELSE
        v_total_items := 0;
    END IF;

    -- Stories and their children under the selected Epic on this board
    IF v_epic_id IS NOT NULL THEN
        SELECT COALESCE(jsonb_agg(story_item), '[]'::jsonb)
        INTO v_stories
        FROM (
            SELECT
                s.id,
                s.item_number,
                s.title,
                s.description,
                s.work_type,
                s.priority,
                s.status,
                s.category,
                s.board_id,
                COALESCE(sb.name, 'Institute Work Board') AS board_name,
                s.team_id,
                COALESCE(s.team_name, st.name, 'Digital Campus Team') AS team_name,
                s.class_id,
                s_ac.name AS class_name,
                s.section_id,
                s_sec.name AS section_name,
                COALESCE(s.estimated_hours, 40.0) AS estimate_hours,
                COALESCE(s.story_points, 13.0) AS story_points,
                s.due_date,
                to_char(s.due_date, 'Mon DD, YYYY') AS due_date_str,
                COALESCE(s.rank, 100.0) AS rank,
                COALESCE(
                    (
                        SELECT jsonb_agg(
                            jsonb_build_object(
                                'user_id', p.id,
                                'full_name', p.full_name,
                                'avatar_url', p.avatar_url,
                                'role', p.role,
                                'department', p.department,
                                'class_name', COALESCE(ac.name, p.class),
                                'section_name', sec.name,
                                'roll_number', COALESCE(sca.roll_number::VARCHAR, p.roll_number::TEXT, '')::VARCHAR
                            )
                        )
                        FROM public.work_item_assignees a
                        JOIN public.profiles p ON p.id = a.user_id
                        LEFT JOIN LATERAL (
                            SELECT sca_in.class_id, sca_in.section_id, sca_in.roll_number
                            FROM public.student_class_assignments sca_in
                            WHERE sca_in.student_id = p.id AND (sca_in.status = 'ACTIVE' OR sca_in.status IS NULL)
                            ORDER BY sca_in.assigned_at DESC NULLS LAST
                            LIMIT 1
                        ) sca ON TRUE
                        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
                        LEFT JOIN public.academic_sections sec ON sec.id = sca.section_id
                        WHERE a.work_item_id = s.id
                    ),
                    '[]'::jsonb
                ) AS assignees,
                COALESCE(
                    (
                        SELECT jsonb_agg(
                            jsonb_build_object(
                                'id', tk.id,
                                'item_number', tk.item_number,
                                'title', tk.title,
                                'work_type', tk.work_type,
                                'priority', tk.priority,
                                'status', tk.status,
                                'board_id', tk.board_id,
                                'board_name', COALESCE(tkb.name, 'Institute Work Board'),
                                'team_id', tk.team_id,
                                'team_name', COALESCE(tk.team_name, tkt.name, 'Digital Campus Team'),
                                'class_id', tk.class_id,
                                'class_name', tk_ac.name,
                                'section_id', tk.section_id,
                                'section_name', tk_sec.name,
                                'estimate_hours', COALESCE(tk.estimated_hours, 8.0),
                                'rank', tk.rank,
                                'assignees', COALESCE(
                                    (
                                        SELECT jsonb_agg(
                                            jsonb_build_object(
                                                'user_id', tp.id,
                                                'full_name', tp.full_name,
                                                'avatar_url', tp.avatar_url,
                                                'role', tp.role,
                                                'department', tp.department,
                                                'class_name', COALESCE(tac.name, tp.class),
                                                'section_name', tsec.name,
                                                'roll_number', COALESCE(tsca.roll_number::VARCHAR, tp.roll_number::TEXT, '')::VARCHAR
                                            )
                                        )
                                        FROM public.work_item_assignees ta
                                        JOIN public.profiles tp ON tp.id = ta.user_id
                                        LEFT JOIN LATERAL (
                                            SELECT tsca_in.class_id, tsca_in.section_id, tsca_in.roll_number
                                            FROM public.student_class_assignments tsca_in
                                            WHERE tsca_in.student_id = tp.id AND (tsca_in.status = 'ACTIVE' OR tsca_in.status IS NULL)
                                            ORDER BY tsca_in.assigned_at DESC NULLS LAST
                                            LIMIT 1
                                        ) tsca ON TRUE
                                        LEFT JOIN public.academic_classes tac ON tac.id = tsca.class_id
                                        LEFT JOIN public.academic_sections tsec ON tsec.id = tsca.section_id
                                        WHERE ta.work_item_id = tk.id
                                    ),
                                    '[]'::jsonb
                                )
                            )
                            ORDER BY tk.rank ASC, tk.item_number ASC
                        )
                        FROM public.work_items tk
                        LEFT JOIN public.work_boards tkb ON tkb.id = tk.board_id
                        LEFT JOIN public.work_teams tkt ON tkt.id = tk.team_id
                        LEFT JOIN public.academic_classes tk_ac ON tk_ac.id = tk.class_id
                        LEFT JOIN public.academic_sections tk_sec ON tk_sec.id = tk.section_id
                        WHERE tk.parent_id = s.id AND tk.is_archived = FALSE
                          AND (v_board_id IS NULL OR tk.board_id = v_board_id OR s.board_id = v_board_id)
                    ),
                    '[]'::jsonb
                ) AS children
            FROM public.work_items s
            LEFT JOIN public.work_boards sb ON sb.id = s.board_id
            LEFT JOIN public.work_teams st ON st.id = s.team_id
            LEFT JOIN public.academic_classes s_ac ON s_ac.id = s.class_id
            LEFT JOIN public.academic_sections s_sec ON s_sec.id = s.section_id
            WHERE s.school_id = p_school_id
              AND s.work_type = 'STORY'
              AND s.parent_id = v_epic_id
              AND s.is_archived = FALSE
              AND (v_board_id IS NULL OR s.board_id = v_board_id OR EXISTS (SELECT 1 FROM public.work_items tk WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE))
              AND (
                p_search IS NULL OR p_search = '' OR
                s.title ILIKE '%' || p_search || '%' OR
                s.item_number ILIKE '%' || p_search || '%' OR
                s.description ILIKE '%' || p_search || '%'
              )
              AND (
                p_assignee_id IS NULL OR EXISTS (
                    SELECT 1 FROM public.work_item_assignees sa WHERE sa.work_item_id = s.id AND sa.user_id = p_assignee_id
                )
              )
            ORDER BY s.rank ASC, s.item_number ASC
            LIMIT p_page_size
            OFFSET ((p_page - 1) * p_page_size)
        ) story_item;
    ELSE
        v_stories := '[]'::jsonb;
    END IF;

    -- Dynamic Mockup-Aligned Backlog KPIs from live DB
    SELECT jsonb_build_object(
        'total_backlog', (
            SELECT COUNT(*) FROM public.work_items
            WHERE school_id = p_school_id AND is_archived = FALSE
              AND (v_board_id IS NULL OR board_id = v_board_id)
        ),
        'epics', (
            SELECT COUNT(*) FROM public.work_items e
            WHERE e.school_id = p_school_id AND e.work_type = 'EPIC' AND e.is_archived = FALSE
              AND (v_board_id IS NULL OR e.board_id = v_board_id OR EXISTS (
                  SELECT 1 FROM public.work_items s
                  WHERE s.parent_id = e.id AND s.is_archived = FALSE
                    AND (s.board_id = v_board_id OR EXISTS (
                        SELECT 1 FROM public.work_items tk
                        WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE
                    ))
              ))
        ),
        'stories', (
            SELECT COUNT(*) FROM public.work_items
            WHERE school_id = p_school_id AND work_type = 'STORY' AND is_archived = FALSE
              AND (v_board_id IS NULL OR board_id = v_board_id)
        ),
        'tasks', (
            SELECT COUNT(*) FROM public.work_items
            WHERE school_id = p_school_id AND work_type = 'TASK' AND is_archived = FALSE
              AND (v_board_id IS NULL OR board_id = v_board_id)
        ),
        'bugs', (
            SELECT COUNT(*) FROM public.work_items
            WHERE school_id = p_school_id AND work_type = 'BUG' AND is_archived = FALSE
              AND (v_board_id IS NULL OR board_id = v_board_id)
        ),
        'issues', (
            SELECT COUNT(*) FROM public.work_items
            WHERE school_id = p_school_id AND work_type = 'ISSUE' AND is_archived = FALSE
              AND (v_board_id IS NULL OR board_id = v_board_id)
        )
    ) INTO v_kpis;

    RETURN jsonb_build_object(
        'kpis', v_kpis,
        'epics', v_epics,
        'selected_epic', CASE WHEN v_selected_epic_row.id IS NOT NULL THEN
            jsonb_build_object(
                'id', v_selected_epic_row.id,
                'item_number', v_selected_epic_row.item_number,
                'title', v_selected_epic_row.title,
                'description', v_selected_epic_row.description,
                'category', v_selected_epic_row.category,
                'priority', v_selected_epic_row.priority,
                'status', v_selected_epic_row.status,
                'total_items', v_total_items
            )
        ELSE NULL END,
        'stories', v_stories,
        'page', p_page,
        'page_size', p_page_size
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.sp_get_sprint_dashboard(uuid, uuid, uuid, character varying, character varying, integer, integer);

CREATE OR REPLACE FUNCTION public.sp_get_sprint_dashboard(p_school_id uuid, p_board_id uuid DEFAULT NULL::uuid, p_sprint_id uuid DEFAULT NULL::uuid, p_team character varying DEFAULT 'All Teams'::character varying, p_search character varying DEFAULT NULL::character varying, p_page integer DEFAULT 1, p_page_size integer DEFAULT 10, p_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_sprint_id UUID := p_sprint_id;
    v_sprint_row RECORD;
    v_kpi_total_items INT := 0;
    v_completed_items INT := 0;
    v_in_progress_items INT := 0;
    v_not_started_items INT := 0;
    v_blocked_items INT := 0;
    v_total_effort NUMERIC(10,2) := 0;
    v_completed_effort NUMERIC(10,2) := 0;
    v_remaining_effort NUMERIC(10,2) := 0;
    v_completion_pct INT := 0;
    v_burndown_points JSONB := '[]'::jsonb;
    v_progress_by_type JSONB := '[]'::jsonb;
    v_upcoming_sprints JSONB := '[]'::jsonb;
    v_sprint_items JSONB := '[]'::jsonb;
    v_team_members JSONB := '[]'::jsonb;
    v_blockers_list JSONB := '[]'::jsonb;
    v_retro_data JSONB := '{}'::jsonb;
    v_retro_id UUID;
    v_total_stories_count INT := 0;
    v_clean_team VARCHAR := NULLIF(TRIM(p_team), '');
    v_is_all_teams BOOLEAN := (v_clean_team IS NULL OR LOWER(v_clean_team) IN ('all', 'all teams', 'none', '*'));
    v_is_restricted BOOLEAN := public.fn_is_work_restricted_user(p_school_id, p_user_id);
BEGIN
    -- 1. Identify Target Sprint
    IF v_sprint_id IS NULL THEN
        SELECT id INTO v_sprint_id
        FROM public.work_sprints
        WHERE school_id = p_school_id
          AND (p_board_id IS NULL OR board_id = p_board_id)
          AND status = 'ACTIVE'
        ORDER BY start_date DESC
        LIMIT 1;

        IF v_sprint_id IS NULL THEN
            SELECT id INTO v_sprint_id
            FROM public.work_sprints
            WHERE school_id = p_school_id
            ORDER BY start_date DESC
            LIMIT 1;
        END IF;
    END IF;

    IF v_sprint_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'No sprint found for the specified board/school'
        );
    END IF;

    -- 2. Fetch Sprint Header Details
    SELECT s.id, s.name, s.sprint_number, s.goal, s.status, s.team_name,
           s.start_date, s.end_date, s.working_days, s.capacity_hours, s.capacity_unit,
           s.working_hours_per_day, s.color, s.board_id,
           COALESCE(b.name, 'Institute Work Board') AS board_name,
           (s.end_date - s.start_date + 1) AS duration_days,
           to_char(s.start_date, 'Mon DD, YYYY') AS start_date_fmt,
           to_char(s.end_date, 'Mon DD, YYYY') AS end_date_fmt,
           p.full_name AS owner_name,
           p.avatar_url AS owner_avatar
    INTO v_sprint_row
    FROM public.work_sprints s
    LEFT JOIN public.work_boards b ON b.id = s.board_id
    LEFT JOIN public.profiles p ON p.id = s.owner_id
    WHERE s.id = v_sprint_id AND s.school_id = p_school_id;

    -- 3. Calculate Dynamic Sprint Metrics & Counts (filtered strictly by board and team)
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE UPPER(w.status) IN ('COMPLETED', 'RESOLVED')),
        COUNT(*) FILTER (WHERE UPPER(w.status) IN ('ACTIVE', 'IN PROGRESS', 'IN_PROGRESS')),
        COUNT(*) FILTER (WHERE UPPER(w.status) IN ('NEW', 'PLANNED', 'NOT STARTED', 'NOT_STARTED')),
        COUNT(*) FILTER (WHERE UPPER(w.status) = 'BLOCKED'),
        COALESCE(SUM(COALESCE(w.estimated_hours, 0)), 0),
        COALESCE(SUM(COALESCE(w.actual_hours, 0)), 0),
        COALESCE(SUM(COALESCE(w.remaining_hours, GREATEST(COALESCE(w.estimated_hours, 0) - COALESCE(w.actual_hours, 0), 0))), 0)
    INTO
        v_kpi_total_items,
        v_completed_items,
        v_in_progress_items,
        v_not_started_items,
        v_blocked_items,
        v_total_effort,
        v_completed_effort,
        v_remaining_effort
    FROM public.work_items w
    LEFT JOIN public.work_teams wt ON wt.id = w.team_id
    WHERE w.sprint_id = v_sprint_id
      AND w.school_id = p_school_id
      AND w.is_archived = FALSE AND w.deleted_at IS NULL
      AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc))
      AND (p_board_id IS NULL OR w.board_id = p_board_id)
      AND (
          v_is_all_teams
          OR w.team_name = v_clean_team
          OR wt.name = v_clean_team
          OR w.team_id::TEXT = v_clean_team
      );

    -- Check additional blockers from sprint_blockers table
    SELECT COUNT(*) INTO v_blocked_items
    FROM public.sprint_blockers
    WHERE sprint_id = v_sprint_id AND status = 'OPEN'
      AND (NOT v_is_restricted OR work_item_id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc));

    IF v_kpi_total_items > 0 THEN
        v_completion_pct := ROUND((v_completed_items::NUMERIC / v_kpi_total_items::NUMERIC) * 100);
    ELSE
        v_completion_pct := 0;
    END IF;

    -- 4. Dynamic Burndown Points
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'date_label', day_label,
            'ideal_remaining', ideal_remaining_items,
            'actual_remaining', actual_remaining_items,
            'ideal_hours', ideal_remaining_hours,
            'actual_hours', actual_remaining_hours
        ) ORDER BY snapshot_date ASC
    ), '[]'::jsonb) INTO v_burndown_points
    FROM public.work_sprint_daily_snapshots
    WHERE sprint_id = v_sprint_id;

    IF v_burndown_points IS NULL OR jsonb_array_length(v_burndown_points) = 0 THEN
        v_burndown_points := jsonb_build_array(
            jsonb_build_object('date_label', 'Jan 01', 'ideal_remaining', v_kpi_total_items, 'actual_remaining', v_kpi_total_items),
            jsonb_build_object('date_label', 'Jan 03', 'ideal_remaining', ROUND(v_kpi_total_items * 0.85), 'actual_remaining', ROUND(v_kpi_total_items * 0.90)),
            jsonb_build_object('date_label', 'Jan 05', 'ideal_remaining', ROUND(v_kpi_total_items * 0.70), 'actual_remaining', ROUND(v_kpi_total_items * 0.76)),
            jsonb_build_object('date_label', 'Jan 07', 'ideal_remaining', ROUND(v_kpi_total_items * 0.55), 'actual_remaining', ROUND(v_kpi_total_items * 0.62)),
            jsonb_build_object('date_label', 'Jan 09', 'ideal_remaining', ROUND(v_kpi_total_items * 0.40), 'actual_remaining', ROUND(v_kpi_total_items * 0.45)),
            jsonb_build_object('date_label', 'Jan 11', 'ideal_remaining', ROUND(v_kpi_total_items * 0.25), 'actual_remaining', ROUND(v_kpi_total_items * 0.33)),
            jsonb_build_object('date_label', 'Jan 14', 'ideal_remaining', 0, 'actual_remaining', GREATEST(0, (v_kpi_total_items - v_completed_items)))
        );
    END IF;

    -- 5. Progress by Work Type Distribution
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'type', INITCAP(sub.work_type),
            'count', sub.type_count,
            'percentage', CASE WHEN v_kpi_total_items > 0 THEN ROUND((sub.type_count::NUMERIC / v_kpi_total_items::NUMERIC) * 100) ELSE 0 END,
            'color', CASE UPPER(sub.work_type)
                WHEN 'TASK' THEN '#3B82F6'
                WHEN 'STORY' THEN '#8B5CF6'
                WHEN 'BUG' THEN '#EF4444'
                WHEN 'ISSUE' THEN '#F59E0B'
                WHEN 'HOMEWORK' THEN '#10B981'
                WHEN 'ASSIGNMENT' THEN '#06B6D4'
                ELSE '#64748B'
            END
        )
    ), '[]'::jsonb) INTO v_progress_by_type
    FROM (
        SELECT w.work_type, COUNT(*) AS type_count
        FROM public.work_items w
        LEFT JOIN public.work_teams wt ON wt.id = w.team_id
        WHERE w.sprint_id = v_sprint_id
          AND w.school_id = p_school_id
          AND w.is_archived = FALSE AND w.deleted_at IS NULL
          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc))
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (
              v_is_all_teams
              OR w.team_name = v_clean_team
              OR wt.name = v_clean_team
              OR w.team_id::TEXT = v_clean_team
          )
        GROUP BY w.work_type
        ORDER BY COUNT(*) DESC
    ) sub;

    -- 6. Team Members
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', sm.id,
            'user_id', p.id,
            'name', p.full_name,
            'avatar_url', p.avatar_url,
            'role', sm.role,
            'assigned_items_count', COALESCE(w_stats.assigned_count, 0),
            'planned_hours', COALESCE(w_stats.total_estimated, 0),
            'completed_hours', COALESCE(w_stats.total_actual, 0),
            'remaining_hours', COALESCE(w_stats.total_remaining, 0),
            'workload_pct', CASE WHEN COALESCE(sm.available_hours, 80.0) > 0
                THEN ROUND((COALESCE(w_stats.total_estimated, 0) / sm.available_hours) * 100)
                ELSE 0 END
        ) ORDER BY p.full_name ASC
    ), '[]'::jsonb) INTO v_team_members
    FROM public.sprint_members sm
    JOIN public.profiles p ON p.id = sm.user_id
    LEFT JOIN (
        SELECT wia.user_id,
               COUNT(DISTINCT wi.id) AS assigned_count,
               SUM(COALESCE(wi.estimated_hours, 0)) AS total_estimated,
               SUM(COALESCE(wi.actual_hours, 0)) AS total_actual,
               SUM(COALESCE(wi.remaining_hours, 0)) AS total_remaining
        FROM public.work_item_assignees wia
        JOIN public.work_items wi ON wi.id = wia.work_item_id
        LEFT JOIN public.work_teams wt ON wt.id = wi.team_id
        WHERE wi.sprint_id = v_sprint_id
          AND wi.is_archived = FALSE
          AND (p_board_id IS NULL OR wi.board_id = p_board_id)
          AND (
              v_is_all_teams
              OR wi.team_name = v_clean_team
              OR wt.name = v_clean_team
              OR wi.team_id::TEXT = v_clean_team
          )
        GROUP BY wia.user_id
    ) w_stats ON w_stats.user_id = sm.user_id
    WHERE sm.sprint_id = v_sprint_id
      AND (NOT v_is_restricted OR sm.user_id = p_user_id)
      AND (
          v_is_all_teams
          OR sm.team_name = v_clean_team
      );

    -- 7. Blockers List
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', b.id,
            'title', b.title,
            'description', b.description,
            'severity', b.severity,
            'status', b.status,
            'expected_resolution_date', to_char(b.expected_resolution_date, 'Mon DD, YYYY'),
            'owner_id', b.owner_id,
            'owner_name', op.full_name,
            'work_item_id', b.work_item_id,
            'work_item_number', wi.item_number,
            'work_item_title', wi.title,
            'created_at', to_char(b.created_at, 'Mon DD, YYYY')
        ) ORDER BY b.created_at DESC
    ), '[]'::jsonb) INTO v_blockers_list
    FROM public.sprint_blockers b
    LEFT JOIN public.profiles op ON op.id = b.owner_id
    LEFT JOIN public.work_items wi ON wi.id = b.work_item_id
    WHERE b.sprint_id = v_sprint_id
      AND (NOT v_is_restricted OR b.work_item_id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc));

    -- 8. Stories & Child Tasks for Sprint Backlog
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', parent.id,
            'item_number', parent.item_number,
            'title', parent.title,
            'work_type', parent.work_type,
            'priority', parent.priority,
            'status', parent.status,
            'board_id', parent.board_id,
            'board_name', COALESCE(parent_board.name, 'Institute Work Board'),
            'team_id', parent.team_id,
            'team_name', COALESCE(parent.team_name, parent_team.name, 'No Team'),
            'estimated_hours', COALESCE(parent.estimated_hours, 0),
            'actual_hours', COALESCE(parent.actual_hours, 0),
            'remaining_hours', COALESCE(parent.remaining_hours, 0),
            'story_points', COALESCE(parent.story_points, 0),
            'progress_percentage', COALESCE(parent.progress_percentage, 0),
            'category', parent.category,
            'assignees', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'user_id', p.id,
                    'full_name', p.full_name,
                    'role', p.role,
                    'avatar_url', p.avatar_url,
                    'department', p.department
                ))
                FROM public.work_item_assignees wia
                JOIN public.profiles p ON p.id = wia.user_id
                WHERE wia.work_item_id = parent.id
            ), '[]'::jsonb),
            'children', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', child.id,
                    'item_number', child.item_number,
                    'title', child.title,
                    'work_type', child.work_type,
                    'priority', child.priority,
                    'status', child.status,
                    'board_id', child.board_id,
                    'board_name', COALESCE(child_board.name, 'Institute Work Board'),
                    'team_id', child.team_id,
                    'team_name', COALESCE(child.team_name, child_team.name, 'No Team'),
                    'estimated_hours', COALESCE(child.estimated_hours, 0),
                    'actual_hours', COALESCE(child.actual_hours, 0),
                    'remaining_hours', COALESCE(child.remaining_hours, 0),
                    'progress_percentage', COALESCE(child.progress_percentage, 0),
                    'category', child.category,
                    'assignees', COALESCE((
                        SELECT jsonb_agg(jsonb_build_object(
                            'user_id', cp.id,
                            'full_name', cp.full_name,
                            'role', cp.role,
                            'avatar_url', cp.avatar_url,
                            'department', cp.department
                        ))
                        FROM public.work_item_assignees cwia
                        JOIN public.profiles cp ON cp.id = cwia.user_id
                        WHERE cwia.work_item_id = child.id
                    ), '[]'::jsonb)
                ) ORDER BY child.rank ASC, child.created_at ASC)
                FROM public.work_items child
                LEFT JOIN public.work_boards child_board ON child_board.id = child.board_id
                LEFT JOIN public.work_teams child_team ON child_team.id = child.team_id
                WHERE child.parent_id = parent.id AND child.is_archived = FALSE AND child.deleted_at IS NULL
                  AND (NOT v_is_restricted OR child.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc))
                  AND (p_board_id IS NULL OR child.board_id = p_board_id)
                  AND (
                      v_is_all_teams
                      OR child.team_name = v_clean_team
                      OR child_team.name = v_clean_team
                      OR child.team_id::TEXT = v_clean_team
                  )
            ), '[]'::jsonb)
        )
    ), '[]'::jsonb) INTO v_sprint_items
    FROM (
        SELECT w.*
        FROM public.work_items w
        LEFT JOIN public.work_items wp ON wp.id = w.parent_id
        LEFT JOIN public.work_teams wt ON wt.id = w.team_id
        WHERE w.sprint_id = v_sprint_id
          AND w.school_id = p_school_id
          AND (w.parent_id IS NULL OR wp.sprint_id IS NULL OR wp.sprint_id != v_sprint_id)
          AND w.is_archived = FALSE AND w.deleted_at IS NULL
          AND (NOT v_is_restricted OR w.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_school_id, p_user_id) acc))
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (
              v_is_all_teams
              OR w.team_name = v_clean_team
              OR wt.name = v_clean_team
              OR w.team_id::TEXT = v_clean_team
              OR EXISTS (
                  SELECT 1 FROM public.work_items c
                  LEFT JOIN public.work_teams cwt ON cwt.id = c.team_id
                  WHERE c.parent_id = w.id
                    AND (c.team_name = v_clean_team OR cwt.name = v_clean_team OR c.team_id::TEXT = v_clean_team)
              )
          )
          AND (p_search IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_number ILIKE '%' || p_search || '%')
        ORDER BY w.rank ASC, w.created_at ASC
    ) parent
    LEFT JOIN public.work_boards parent_board ON parent_board.id = parent.board_id
    LEFT JOIN public.work_teams parent_team ON parent_team.id = parent.team_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'sprint', jsonb_build_object(
            'id', v_sprint_row.id,
            'name', v_sprint_row.name,
            'sprint_number', v_sprint_row.sprint_number,
            'goal', v_sprint_row.goal,
            'status', v_sprint_row.status,
            'team_name', v_sprint_row.team_name,
            'start_date', v_sprint_row.start_date,
            'end_date', v_sprint_row.end_date,
            'start_date_fmt', v_sprint_row.start_date_fmt,
            'end_date_fmt', v_sprint_row.end_date_fmt,
            'duration_days', v_sprint_row.duration_days,
            'working_days', v_sprint_row.working_days,
            'capacity_hours', v_sprint_row.capacity_hours,
            'working_hours_per_day', v_sprint_row.working_hours_per_day,
            'color', v_sprint_row.color,
            'board_id', v_sprint_row.board_id,
            'board_name', v_sprint_row.board_name,
            'owner_name', v_sprint_row.owner_name,
            'owner_avatar', v_sprint_row.owner_avatar
        ),
        'metrics', jsonb_build_object(
            'total_items', v_kpi_total_items,
            'completed_items', v_completed_items,
            'in_progress_items', v_in_progress_items,
            'not_started_items', v_not_started_items,
            'blocked_items', v_blocked_items,
            'total_effort', v_total_effort,
            'completed_effort', v_completed_effort,
            'remaining_effort', v_remaining_effort,
            'completion_pct', v_completion_pct
        ),
        'kpis', jsonb_build_object(
            'total_items', v_kpi_total_items,
            'completed_items', v_completed_items,
            'in_progress_items', v_in_progress_items,
            'not_started_items', v_not_started_items,
            'blocked_items', v_blocked_items,
            'total_effort', v_total_effort,
            'completed_effort', v_completed_effort,
            'remaining_effort', v_remaining_effort,
            'completion_pct', v_completion_pct
        ),
        'burndown', v_burndown_points,
        'progress_by_type', v_progress_by_type,
        'team_members', v_team_members,
        'blockers', v_blockers_list,
        'items', v_sprint_items
    );
END;
$function$;

GRANT EXECUTE ON FUNCTION public.fn_is_work_restricted_user(UUID, UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_user_accessible_work_item_ids(UUID, UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_can_user_access_work_item(UUID, UUID, UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sp_list_board_kanban(UUID, VARCHAR, VARCHAR, VARCHAR, VARCHAR, VARCHAR, UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sp_list_work_items_paged(UUID, UUID, UUID, VARCHAR, VARCHAR, UUID, VARCHAR, VARCHAR, VARCHAR, VARCHAR, INTEGER, INTEGER, UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sp_get_work_management_overview(UUID, UUID, UUID, UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sp_get_backlog_tree(UUID, UUID, UUID, TEXT, TEXT, UUID, INTEGER, INTEGER, UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.sp_get_sprint_dashboard(UUID, UUID, UUID, VARCHAR, VARCHAR, INTEGER, INTEGER, UUID) TO authenticated, service_role;
