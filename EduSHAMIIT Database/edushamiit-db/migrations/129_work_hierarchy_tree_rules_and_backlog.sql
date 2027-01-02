-- Migration 129: Canonical Work Item Hierarchy Rules, Cycle-Free Tree Enforcement & Recursive Backlog Tree
-- Applies to Partner Platform Work (platform_work_items / platform_work_item_links) and Institute Admin Work (work_items / work_item_dependencies)

BEGIN;

-- ============================================================================
-- 1. CANONICAL WORK ITEM TIER FUNCTION
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_work_type_tier(p_type TEXT)
RETURNS INT
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE UPPER(TRIM(COALESCE(p_type, 'TASK')))
        WHEN 'EPIC' THEN 1
        WHEN 'STORY' THEN 2
        WHEN 'FEATURE' THEN 2
        ELSE 3
    END;
$$;

-- ============================================================================
-- 2. PLATFORM WORK PARENT-CHILD & TREE VALIDATION HELPER (Partner Tenant-Aware)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_validate_platform_work_parent(
    p_child_id UUID,
    p_parent_id UUID,
    p_child_type TEXT DEFAULT NULL,
    p_require_unassigned BOOLEAN DEFAULT FALSE,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_child_id UUID;
    v_child_code TEXT;
    v_child_type TEXT;
    v_child_parent_id UUID;
    v_parent_id UUID;
    v_parent_code TEXT;
    v_parent_type TEXT;
    v_cur_parent_code TEXT;
    v_eff_child_type TEXT;
    v_child_tier INT;
    v_parent_tier INT;
    v_bad_child_code TEXT;
    v_bad_child_type TEXT;
    v_has_cycle BOOLEAN := FALSE;
BEGIN
    IF p_child_id IS NOT NULL THEN
        SELECT id, item_code, item_type, parent_id
        INTO v_child_id, v_child_code, v_child_type, v_child_parent_id
        FROM public.platform_work_items
        WHERE id = p_child_id
          AND deleted_at IS NULL
          AND (COALESCE(p_is_root, TRUE) = TRUE OR partner_id = p_partner_id)
        LIMIT 1;
    END IF;

    v_eff_child_type := COALESCE(NULLIF(TRIM(p_child_type), ''), v_child_type, 'TASK');
    v_child_tier := public.fn_work_type_tier(v_eff_child_type);

    IF p_child_id IS NOT NULL AND v_child_id IS NOT NULL AND NULLIF(TRIM(p_child_type), '') IS NOT NULL THEN
        SELECT c.item_code, c.item_type
        INTO v_bad_child_code, v_bad_child_type
        FROM public.platform_work_items c
        WHERE c.parent_id = p_child_id
          AND c.deleted_at IS NULL
          AND (COALESCE(p_is_root, TRUE) = TRUE OR c.partner_id = p_partner_id)
          AND public.fn_work_type_tier(c.item_type) < v_child_tier
        LIMIT 1;
        IF v_bad_child_code IS NOT NULL THEN
            RETURN jsonb_build_object(
                'valid', FALSE,
                'error', FORMAT(
                    'Cannot change type to %s because child %s (%s) is a higher-level work item.',
                    UPPER(v_eff_child_type), v_bad_child_code, UPPER(v_bad_child_type)
                )
            );
        END IF;
    END IF;

    IF p_parent_id IS NULL THEN
        RETURN jsonb_build_object('valid', TRUE);
    END IF;

    IF p_child_id IS NOT NULL AND p_child_id = p_parent_id THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Cannot assign a work item as its own parent.');
    END IF;

    SELECT id, item_code, item_type
    INTO v_parent_id, v_parent_code, v_parent_type
    FROM public.platform_work_items
    WHERE id = p_parent_id
      AND deleted_at IS NULL
      AND (COALESCE(p_is_root, TRUE) = TRUE OR partner_id = p_partner_id)
    LIMIT 1;

    IF v_parent_id IS NULL THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Parent work item not found in your organization.');
    END IF;

    IF p_require_unassigned AND v_child_id IS NOT NULL AND v_child_parent_id IS NOT NULL AND v_child_parent_id <> p_parent_id THEN
        SELECT item_code INTO v_cur_parent_code
        FROM public.platform_work_items
        WHERE id = v_child_parent_id AND deleted_at IS NULL
        LIMIT 1;
        RETURN jsonb_build_object(
            'valid', FALSE,
            'error', FORMAT(
                '%s (%s) is already tagged to parent %s. Unlink it first before assigning a new parent.',
                v_child_code, UPPER(v_child_type), COALESCE(v_cur_parent_code, v_child_parent_id::text)
            )
        );
    END IF;

    v_parent_tier := public.fn_work_type_tier(v_parent_type);
    IF v_parent_tier > v_child_tier THEN
        RETURN jsonb_build_object(
            'valid', FALSE,
            'error', FORMAT(
                'Invalid hierarchy: %s (%s) cannot be a child of %s (%s). Only same-level or lower-level items can be attached under a %s.',
                UPPER(v_eff_child_type), COALESCE(v_child_code, 'new item'),
                UPPER(v_parent_type), v_parent_code,
                UPPER(v_parent_type)
            )
        );
    END IF;

    IF p_child_id IS NOT NULL THEN
        WITH RECURSIVE anc AS (
            SELECT w.id, w.parent_id, ARRAY[w.id] AS path, 1 AS depth
            FROM public.platform_work_items w
            WHERE w.id = p_parent_id AND w.deleted_at IS NULL
              AND (COALESCE(p_is_root, TRUE) = TRUE OR w.partner_id = p_partner_id)
            UNION ALL
            SELECT p.id, p.parent_id, anc.path || p.id, anc.depth + 1
            FROM public.platform_work_items p
            JOIN anc ON p.id = anc.parent_id
            WHERE p.deleted_at IS NULL
              AND (COALESCE(p_is_root, TRUE) = TRUE OR p.partner_id = p_partner_id)
              AND anc.depth < 50
              AND NOT (p.id = ANY(anc.path))
        )
        SELECT EXISTS (SELECT 1 FROM anc WHERE anc.id = p_child_id) INTO v_has_cycle;

        IF v_has_cycle THEN
            RETURN jsonb_build_object(
                'valid', FALSE,
                'error', 'Circular hierarchy detected: attaching this item would create a closed loop in the work tree.'
            );
        END IF;
    END IF;

    RETURN jsonb_build_object('valid', TRUE);
END;
$$;

-- ============================================================================
-- 3. INSTITUTE WORK PARENT-CHILD & TREE VALIDATION HELPER
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_validate_work_item_parent(
    p_institute_id UUID,
    p_child_id UUID,
    p_parent_id UUID,
    p_child_type TEXT DEFAULT NULL,
    p_require_unassigned BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_child_id UUID;
    v_child_num TEXT;
    v_child_type TEXT;
    v_child_parent_id UUID;
    v_parent_id UUID;
    v_parent_num TEXT;
    v_parent_type TEXT;
    v_cur_parent_num TEXT;
    v_eff_child_type TEXT;
    v_child_tier INT;
    v_parent_tier INT;
    v_bad_child_num TEXT;
    v_bad_child_type TEXT;
    v_has_cycle BOOLEAN := FALSE;
BEGIN
    IF p_child_id IS NOT NULL THEN
        SELECT id, item_number, work_type, parent_id
        INTO v_child_id, v_child_num, v_child_type, v_child_parent_id
        FROM public.work_items
        WHERE id = p_child_id
          AND institute_id = p_institute_id
          AND COALESCE(is_archived, FALSE) = FALSE
          AND deleted_at IS NULL
        LIMIT 1;
    END IF;

    v_eff_child_type := COALESCE(NULLIF(TRIM(p_child_type), ''), v_child_type, 'TASK');
    v_child_tier := public.fn_work_type_tier(v_eff_child_type);

    IF p_child_id IS NOT NULL AND v_child_id IS NOT NULL AND NULLIF(TRIM(p_child_type), '') IS NOT NULL THEN
        SELECT c.item_number, c.work_type
        INTO v_bad_child_num, v_bad_child_type
        FROM public.work_items c
        WHERE c.parent_id = p_child_id
          AND c.institute_id = p_institute_id
          AND COALESCE(c.is_archived, FALSE) = FALSE
          AND c.deleted_at IS NULL
          AND public.fn_work_type_tier(c.work_type) < v_child_tier
        LIMIT 1;
        IF v_bad_child_num IS NOT NULL THEN
            RETURN jsonb_build_object(
                'valid', FALSE,
                'error', FORMAT(
                    'Cannot change type to %s because child %s (%s) is a higher-level work item.',
                    UPPER(v_eff_child_type), v_bad_child_num, UPPER(v_bad_child_type)
                )
            );
        END IF;
    END IF;

    IF p_parent_id IS NULL THEN
        RETURN jsonb_build_object('valid', TRUE);
    END IF;

    IF p_child_id IS NOT NULL AND p_child_id = p_parent_id THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Cannot assign a work item as its own parent.');
    END IF;

    SELECT id, item_number, work_type
    INTO v_parent_id, v_parent_num, v_parent_type
    FROM public.work_items
    WHERE id = p_parent_id
      AND institute_id = p_institute_id
      AND COALESCE(is_archived, FALSE) = FALSE
      AND deleted_at IS NULL
    LIMIT 1;

    IF v_parent_id IS NULL THEN
        RETURN jsonb_build_object('valid', FALSE, 'error', 'Parent work item not found.');
    END IF;

    IF p_require_unassigned AND v_child_id IS NOT NULL AND v_child_parent_id IS NOT NULL AND v_child_parent_id <> p_parent_id THEN
        SELECT item_number INTO v_cur_parent_num
        FROM public.work_items
        WHERE id = v_child_parent_id AND institute_id = p_institute_id AND deleted_at IS NULL
        LIMIT 1;
        RETURN jsonb_build_object(
            'valid', FALSE,
            'error', FORMAT(
                '%s (%s) is already tagged to parent %s. Unlink it first before assigning a new parent.',
                v_child_num, UPPER(v_child_type), COALESCE(v_cur_parent_num, v_child_parent_id::text)
            )
        );
    END IF;

    v_parent_tier := public.fn_work_type_tier(v_parent_type);
    IF v_parent_tier > v_child_tier THEN
        RETURN jsonb_build_object(
            'valid', FALSE,
            'error', FORMAT(
                'Invalid hierarchy: %s (%s) cannot be a child of %s (%s). Only same-level or lower-level items can be attached under a %s.',
                UPPER(v_eff_child_type), COALESCE(v_child_num, 'new item'),
                UPPER(v_parent_type), v_parent_num,
                UPPER(v_parent_type)
            )
        );
    END IF;

    IF p_child_id IS NOT NULL THEN
        WITH RECURSIVE anc AS (
            SELECT w.id, w.parent_id, ARRAY[w.id] AS path, 1 AS depth
            FROM public.work_items w
            WHERE w.id = p_parent_id
              AND w.institute_id = p_institute_id
              AND COALESCE(w.is_archived, FALSE) = FALSE
              AND w.deleted_at IS NULL
            UNION ALL
            SELECT p.id, p.parent_id, anc.path || p.id, anc.depth + 1
            FROM public.work_items p
            JOIN anc ON p.id = anc.parent_id
            WHERE p.institute_id = p_institute_id
              AND COALESCE(p.is_archived, FALSE) = FALSE
              AND p.deleted_at IS NULL
              AND anc.depth < 50
              AND NOT (p.id = ANY(anc.path))
        )
        SELECT EXISTS (SELECT 1 FROM anc WHERE anc.id = p_child_id) INTO v_has_cycle;

        IF v_has_cycle THEN
            RETURN jsonb_build_object(
                'valid', FALSE,
                'error', 'Circular hierarchy detected: attaching this item would create a closed loop in the work tree.'
            );
        END IF;
    END IF;

    RETURN jsonb_build_object('valid', TRUE);
END;
$$;

-- ============================================================================
-- 4. ONE-TIME HYGIENE: CLEAN UP LEGACY INVALID HIERARCHY / CYCLES / STALE LINKS
-- ============================================================================
DO $$
DECLARE
    v_rec RECORD;
    v_cur UUID;
    v_seen UUID[];
    v_steps INT;
BEGIN
    IF to_regclass('public.platform_work_items') IS NOT NULL THEN
        UPDATE public.platform_work_items c
        SET parent_id = NULL, updated_at = NOW()
        WHERE c.parent_id IS NOT NULL
          AND (
              c.parent_id = c.id
              OR NOT EXISTS (
                  SELECT 1 FROM public.platform_work_items p
                  WHERE p.id = c.parent_id
                    AND p.deleted_at IS NULL
                    AND public.fn_work_type_tier(p.item_type) <= public.fn_work_type_tier(c.item_type)
              )
          );

        FOR v_rec IN SELECT id, parent_id FROM public.platform_work_items WHERE parent_id IS NOT NULL AND deleted_at IS NULL LOOP
            v_cur := v_rec.parent_id;
            v_seen := ARRAY[v_rec.id];
            v_steps := 0;
            WHILE v_cur IS NOT NULL AND v_steps < 50 LOOP
                IF v_cur = ANY(v_seen) THEN
                    UPDATE public.platform_work_items SET parent_id = NULL, updated_at = NOW() WHERE id = v_rec.id;
                    EXIT;
                END IF;
                v_seen := array_append(v_seen, v_cur);
                SELECT parent_id INTO v_cur FROM public.platform_work_items WHERE id = v_cur AND deleted_at IS NULL;
                v_steps := v_steps + 1;
            END LOOP;
        END LOOP;

        IF to_regclass('public.platform_work_item_links') IS NOT NULL THEN
            DELETE FROM public.platform_work_item_links lnk
            WHERE LOWER(COALESCE(lnk.link_type, '')) IN ('child', 'subtask', 'sub_task', 'parent', 'child_of', 'parent_of', 'contains', 'belongs_to')
              AND NOT EXISTS (
                  SELECT 1
                  FROM public.platform_work_items c
                  WHERE c.deleted_at IS NULL
                    AND (
                        (LOWER(COALESCE(lnk.link_type, '')) IN ('child', 'subtask', 'sub_task', 'contains', 'parent_of')
                         AND c.id = lnk.target_item_id AND c.parent_id = lnk.source_item_id)
                        OR
                        (LOWER(COALESCE(lnk.link_type, '')) IN ('parent', 'child_of', 'belongs_to')
                         AND c.id = lnk.source_item_id AND c.parent_id = lnk.target_item_id)
                    )
              );
        END IF;
    END IF;

    IF to_regclass('public.work_items') IS NOT NULL THEN
        UPDATE public.work_items c
        SET parent_id = NULL, updated_at = NOW()
        WHERE c.parent_id IS NOT NULL
          AND (
              c.parent_id = c.id
              OR NOT EXISTS (
                  SELECT 1 FROM public.work_items p
                  WHERE p.id = c.parent_id
                    AND COALESCE(p.is_archived, FALSE) = FALSE
                    AND p.deleted_at IS NULL
                    AND public.fn_work_type_tier(p.work_type) <= public.fn_work_type_tier(c.work_type)
              )
          );

        FOR v_rec IN SELECT id, parent_id FROM public.work_items WHERE parent_id IS NOT NULL AND COALESCE(is_archived, FALSE) = FALSE AND deleted_at IS NULL LOOP
            v_cur := v_rec.parent_id;
            v_seen := ARRAY[v_rec.id];
            v_steps := 0;
            WHILE v_cur IS NOT NULL AND v_steps < 50 LOOP
                IF v_cur = ANY(v_seen) THEN
                    UPDATE public.work_items SET parent_id = NULL, updated_at = NOW() WHERE id = v_rec.id;
                    EXIT;
                END IF;
                v_seen := array_append(v_seen, v_cur);
                SELECT parent_id INTO v_cur FROM public.work_items WHERE id = v_cur AND COALESCE(is_archived, FALSE) = FALSE AND deleted_at IS NULL;
                v_steps := v_steps + 1;
            END LOOP;
        END LOOP;
    END IF;
END $$;

-- ============================================================================
-- 5. PLATFORM WORK: RECURSIVE CHILDREN BUILDER, UPSERT, LINK, DETAIL & BACKLOG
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
            v_existing_parent_id UUID;
            v_existing_type TEXT;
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
                OR (p_payload ? 'parent_id' AND (p_payload->'parent_id' IS NULL OR jsonb_typeof(p_payload->'parent_id') = 'null' OR NULLIF(TRIM(COALESCE(p_payload->>'parent_id', '')), '') IS NULL))
            );
            v_val JSONB;
            v_eff_parent_check UUID;
            v_eff_type_check TEXT;
        BEGIN
            IF NOT COALESCE(p_is_root, FALSE) AND p_partner_id IS NULL THEN
                RETURN jsonb_build_object('success', FALSE, 'error', 'Partner tenant scope required');
            END IF;

            IF v_id IS NOT NULL THEN
                SELECT parent_id, item_type INTO v_existing_parent_id, v_existing_type
                FROM public.platform_work_items
                WHERE id = v_id AND deleted_at IS NULL AND (COALESCE(p_is_root, FALSE) = TRUE OR partner_id = p_partner_id)
                LIMIT 1;
                IF NOT FOUND THEN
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
                RETURN jsonb_build_object('success', FALSE, 'code', 'INVALID_HIERARCHY', 'error', 'Selected parent work item does not exist in your organization.');
            END IF;
            IF LOWER(COALESCE(p_payload->>'clear_parent', 'false')) = 'true' THEN
                v_parent_id := NULL;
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

            v_eff_parent_check := CASE WHEN p_item_id IS NULL THEN v_parent_id WHEN v_should_update_parent THEN v_parent_id ELSE v_existing_parent_id END;
            v_eff_type_check := CASE WHEN v_raw_type <> '' THEN v_type ELSE COALESCE(v_existing_type, 'task') END;
            v_val := public.fn_validate_platform_work_parent(p_item_id, v_eff_parent_check, v_eff_type_check, FALSE, p_partner_id, p_is_root);
            IF COALESCE((v_val->>'valid')::BOOLEAN, FALSE) = FALSE THEN
                RETURN jsonb_build_object('success', FALSE, 'code', 'INVALID_HIERARCHY', 'error', COALESCE(v_val->>'error', 'Invalid work item hierarchy'));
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

                IF v_should_update_parent AND to_regclass('public.platform_work_item_links') IS NOT NULL THEN
                    DELETE FROM public.platform_work_item_links
                    WHERE (target_item_id = v_id AND LOWER(COALESCE(link_type, '')) IN ('child', 'subtask', 'sub_task', 'contains', 'parent_of') AND (v_parent_id IS NULL OR source_item_id <> v_parent_id))
                       OR (source_item_id = v_id AND LOWER(COALESCE(link_type, '')) IN ('parent', 'child_of', 'belongs_to') AND (v_parent_id IS NULL OR target_item_id <> v_parent_id));
                END IF;
            END IF;
            RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'xp_reward', COALESCE(v_xp_reward, 0));
        END;
        $body$;
        $fn$;

        EXECUTE $fn$
        CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_link_manage(
            p_action TEXT,
            p_source_id UUID,
            p_target_id UUID,
            p_link_type TEXT DEFAULT 'related',
            p_notes TEXT DEFAULT NULL,
            p_actor_id UUID DEFAULT NULL,
            p_partner_id UUID DEFAULT NULL,
            p_is_root BOOLEAN DEFAULT TRUE
        )
        RETURNS JSONB
        LANGUAGE plpgsql
        AS $body$
        DECLARE
            v_action TEXT := LOWER(TRIM(COALESCE(p_action, 'add')));
            v_norm TEXT := LOWER(TRIM(COALESCE(p_link_type, 'related')));
            v_val JSONB;
            v_row RECORD;
            v_rec_type TEXT;
        BEGIN
            IF p_source_id IS NULL OR p_target_id IS NULL THEN
                RETURN jsonb_build_object('success', FALSE, 'error', 'Source and target work item IDs are required.');
            END IF;
            IF p_source_id = p_target_id THEN
                RETURN jsonb_build_object('success', FALSE, 'error', 'Cannot link a work item to itself.');
            END IF;

            IF v_action = 'delete' THEN
                DELETE FROM public.platform_work_item_links
                WHERE (source_item_id = p_source_id AND target_item_id = p_target_id)
                   OR (source_item_id = p_target_id AND target_item_id = p_source_id);

                UPDATE public.platform_work_items
                SET parent_id = NULL, updated_at = NOW()
                WHERE ((id = p_target_id AND parent_id = p_source_id)
                   OR (id = p_source_id AND parent_id = p_target_id))
                  AND (COALESCE(p_is_root, TRUE) = TRUE OR partner_id = p_partner_id);

                RETURN jsonb_build_object('success', TRUE);
            END IF;

            IF NOT EXISTS (SELECT 1 FROM public.platform_work_items WHERE id = p_source_id AND deleted_at IS NULL AND (COALESCE(p_is_root, TRUE) = TRUE OR partner_id = p_partner_id))
               OR NOT EXISTS (SELECT 1 FROM public.platform_work_items WHERE id = p_target_id AND deleted_at IS NULL AND (COALESCE(p_is_root, TRUE) = TRUE OR partner_id = p_partner_id)) THEN
                RETURN jsonb_build_object('success', FALSE, 'error', 'Source or target work item not found.');
            END IF;

            IF v_action = 'update' THEN
                UPDATE public.platform_work_items
                SET parent_id = NULL, updated_at = NOW()
                WHERE ((id = p_target_id AND parent_id = p_source_id)
                   OR (id = p_source_id AND parent_id = p_target_id))
                  AND (COALESCE(p_is_root, TRUE) = TRUE OR partner_id = p_partner_id);

                DELETE FROM public.platform_work_item_links
                WHERE (source_item_id = p_source_id AND target_item_id = p_target_id)
                   OR (source_item_id = p_target_id AND target_item_id = p_source_id);
            END IF;

            IF v_norm IN ('child', 'subtask', 'sub_task', 'contains', 'parent_of') THEN
                v_val := public.fn_validate_platform_work_parent(p_target_id, p_source_id, NULL, TRUE, p_partner_id, p_is_root);
                IF COALESCE((v_val->>'valid')::BOOLEAN, FALSE) = FALSE THEN
                    RETURN jsonb_build_object('success', FALSE, 'code', 'INVALID_HIERARCHY', 'error', v_val->>'error');
                END IF;

                DELETE FROM public.platform_work_item_links
                WHERE (target_item_id = p_target_id AND LOWER(COALESCE(link_type, '')) IN ('child', 'subtask', 'sub_task', 'contains', 'parent_of'))
                   OR (source_item_id = p_target_id AND LOWER(COALESCE(link_type, '')) IN ('parent', 'child_of', 'belongs_to'));

                UPDATE public.platform_work_items
                SET parent_id = p_source_id, updated_at = NOW()
                WHERE id = p_target_id AND deleted_at IS NULL;

                INSERT INTO public.platform_work_item_links (source_item_id, target_item_id, link_type, notes, created_by)
                VALUES (p_source_id, p_target_id, 'child', p_notes, p_actor_id)
                ON CONFLICT (source_item_id, target_item_id, link_type) DO UPDATE SET notes = EXCLUDED.notes, updated_at = NOW()
                RETURNING id::text AS id, source_item_id::text, target_item_id::text, link_type, notes INTO v_row;

                RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));

            ELSIF v_norm IN ('parent', 'child_of', 'belongs_to') THEN
                v_val := public.fn_validate_platform_work_parent(p_source_id, p_target_id, NULL, TRUE, p_partner_id, p_is_root);
                IF COALESCE((v_val->>'valid')::BOOLEAN, FALSE) = FALSE THEN
                    RETURN jsonb_build_object('success', FALSE, 'code', 'INVALID_HIERARCHY', 'error', v_val->>'error');
                END IF;

                DELETE FROM public.platform_work_item_links
                WHERE (target_item_id = p_source_id AND LOWER(COALESCE(link_type, '')) IN ('child', 'subtask', 'sub_task', 'contains', 'parent_of'))
                   OR (source_item_id = p_source_id AND LOWER(COALESCE(link_type, '')) IN ('parent', 'child_of', 'belongs_to'));

                UPDATE public.platform_work_items
                SET parent_id = p_target_id, updated_at = NOW()
                WHERE id = p_source_id AND deleted_at IS NULL;

                INSERT INTO public.platform_work_item_links (source_item_id, target_item_id, link_type, notes, created_by)
                VALUES (p_target_id, p_source_id, 'child', p_notes, p_actor_id)
                ON CONFLICT (source_item_id, target_item_id, link_type) DO UPDATE SET notes = EXCLUDED.notes, updated_at = NOW()
                RETURNING id::text AS id, source_item_id::text, target_item_id::text, link_type, notes INTO v_row;

                RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));

            ELSE
                IF v_norm = 'blocks' THEN v_rec_type := 'blocked_by';
                ELSIF v_norm = 'blocked_by' THEN v_rec_type := 'blocks';
                ELSIF v_norm = 'duplicates' THEN v_rec_type := 'duplicates';
                ELSE v_norm := 'related'; v_rec_type := 'related';
                END IF;

                INSERT INTO public.platform_work_item_links (source_item_id, target_item_id, link_type, notes, created_by)
                VALUES (p_source_id, p_target_id, v_norm, p_notes, p_actor_id)
                ON CONFLICT (source_item_id, target_item_id, link_type) DO UPDATE SET notes = EXCLUDED.notes, updated_at = NOW()
                RETURNING id::text AS id, source_item_id::text, target_item_id::text, link_type, notes INTO v_row;

                INSERT INTO public.platform_work_item_links (source_item_id, target_item_id, link_type, notes, created_by)
                VALUES (p_target_id, p_source_id, v_rec_type, p_notes, p_actor_id)
                ON CONFLICT (source_item_id, target_item_id, link_type) DO UPDATE SET notes = EXCLUDED.notes, updated_at = NOW();

                RETURN jsonb_build_object('success', TRUE, 'data', to_jsonb(v_row));
            END IF;
        END;
        $body$;
        $fn$;

        EXECUTE $fn$
        CREATE OR REPLACE FUNCTION public.fn_platform_build_work_children(
            p_parent_id UUID,
            p_board_id UUID DEFAULT NULL,
            p_partner_id UUID DEFAULT NULL,
            p_is_root BOOLEAN DEFAULT FALSE,
            p_depth INT DEFAULT 0,
            p_visited UUID[] DEFAULT '{}'::UUID[]
        )
        RETURNS JSONB
        LANGUAGE plpgsql
        STABLE
        AS $body$
        DECLARE
            v_children JSONB := '[]'::jsonb;
        BEGIN
            IF p_parent_id IS NULL OR p_depth >= 12 OR p_parent_id = ANY(p_visited) THEN
                RETURN '[]'::jsonb;
            END IF;

            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'id', c.id,
                'item_number', c.item_code,
                'item_code', c.item_code,
                'title', c.title,
                'description', COALESCE(c.description, ''),
                'work_type', UPPER(COALESCE(c.item_type, 'TASK')),
                'priority', UPPER(COALESCE(c.priority, 'MEDIUM')),
                'status', CASE UPPER(REPLACE(TRIM(COALESCE(c.status, 'TODO')), ' ', '_'))
                    WHEN 'TODO' THEN 'NEW' WHEN 'BACKLOG' THEN 'NEW' WHEN 'OPEN' THEN 'NEW' WHEN 'PLANNED' THEN 'NEW'
                    WHEN 'IN_PROGRESS' THEN 'ACTIVE' WHEN 'WORKING' THEN 'ACTIVE' WHEN 'DOING' THEN 'ACTIVE'
                    WHEN 'IN_REVIEW' THEN 'RESOLVED' WHEN 'REVIEW' THEN 'RESOLVED'
                    WHEN 'DONE' THEN 'COMPLETED' WHEN 'CLOSED' THEN 'COMPLETED'
                    ELSE UPPER(COALESCE(c.status, 'NEW'))
                END,
                'category', COALESCE(c.category, 'Infrastructure'),
                'progress_percentage', COALESCE(c.progress_percentage, 0),
                'rank', COALESCE(c.rank, 1000.0),
                'estimated_hours', COALESCE(c.estimated_hours, 0),
                'remaining_hours', COALESCE(c.remaining_hours, 0),
                'actual_hours', COALESCE(c.actual_hours, 0),
                'story_points', COALESCE(c.story_points, 2),
                'board_id', c.board_id,
                'sprint_id', c.sprint_id,
                'team_id', c.team_id,
                'team_name', t.name,
                'parent_id', c.parent_id,
                'parent_code', pw.item_code,
                'parent_title', pw.title,
                'reporter_id', c.reporter_id,
                'start_date', c.start_date,
                'due_date', c.due_date,
                'is_overdue', public.fn_is_work_item_overdue(c.due_date, c.status),
                'labels', COALESCE(to_jsonb(c.tags), '[]'::jsonb),
                'assignees', COALESCE(
                    CASE
                        WHEN COALESCE(array_length(c.assignee_ids, 1), 0) > 0 THEN (
                            SELECT jsonb_agg(jsonb_build_object('user_id', u2.id, 'id', u2.id, 'full_name', u2.full_name, 'email', u2.email, 'avatar_url', u2.avatar_url))
                            FROM public.platform_users u2
                            WHERE u2.id = ANY(c.assignee_ids) AND u2.deleted_at IS NULL AND (p_is_root = TRUE OR u2.partner_id = p_partner_id)
                        )
                        WHEN c.assignee_id IS NOT NULL AND ua.id IS NOT NULL AND (p_is_root = TRUE OR ua.partner_id = p_partner_id) THEN
                            jsonb_build_array(jsonb_build_object('user_id', ua.id, 'id', ua.id, 'full_name', ua.full_name, 'email', ua.email, 'avatar_url', ua.avatar_url))
                        ELSE '[]'::jsonb
                    END, '[]'::jsonb),
                'children', public.fn_platform_build_work_children(c.id, p_board_id, p_partner_id, p_is_root, p_depth + 1, p_visited || p_parent_id)
            ) ORDER BY c.rank ASC, c.item_code ASC), '[]'::jsonb)
            INTO v_children
            FROM public.platform_work_items c
            LEFT JOIN public.platform_work_teams t ON t.id = c.team_id
            LEFT JOIN public.platform_work_items pw ON pw.id = c.parent_id AND pw.deleted_at IS NULL
            LEFT JOIN public.platform_users ua ON ua.id = c.assignee_id
            WHERE c.deleted_at IS NULL
              AND c.parent_id = p_parent_id
              AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND c.partner_id = p_partner_id))
              AND NOT (c.id = ANY(p_visited || p_parent_id))
              AND (p_board_id IS NULL OR c.board_id = p_board_id);

            RETURN v_children;
        END;
        $body$;
        $fn$;

        EXECUTE $fn$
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
        AS $body$
        DECLARE
            v_epics JSONB := '[]'::jsonb;
            v_stories JSONB := '[]'::jsonb;
            v_kpis JSONB;
            v_selected_epic JSONB := NULL;
            v_clean_type TEXT := UPPER(TRIM(COALESCE(p_type, '')));
            v_eff_type TEXT := CASE WHEN v_clean_type IN ('', 'ALL') THEN NULL ELSE LOWER(v_clean_type) END;
            v_epic_total INT := 0;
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
                            WHEN 'TODO' THEN 'NEW' WHEN 'BACKLOG' THEN 'NEW'
                            WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                            WHEN 'IN_REVIEW' THEN 'RESOLVED' WHEN 'REVIEW' THEN 'RESOLVED'
                            WHEN 'DONE' THEN 'COMPLETED' WHEN 'CLOSED' THEN 'COMPLETED'
                            ELSE UPPER(COALESCE(e.status, 'NEW'))
                        END,
                        'rank', COALESCE(e.rank, 100.0),
                        'estimated_hours', COALESCE(e.estimated_hours, 0),
                        'story_points', COALESCE(e.story_points, 0),
                        'start_date', e.start_date,
                        'due_date', e.due_date,
                        'parent_id', e.parent_id,
                        'items_count', (
                            WITH RECURSIVE tree AS (
                                SELECT d.id, ARRAY[e.id, d.id] AS path, 1 AS depth
                                FROM public.platform_work_items d
                                WHERE d.parent_id = e.id AND d.deleted_at IS NULL
                                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND d.partner_id = p_partner_id))
                                  AND (p_board_id IS NULL OR d.board_id = p_board_id)
                                UNION ALL
                                SELECT c.id, t.path || c.id, t.depth + 1
                                FROM public.platform_work_items c
                                JOIN tree t ON c.parent_id = t.id
                                WHERE c.deleted_at IS NULL
                                  AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND c.partner_id = p_partner_id))
                                  AND t.depth < 12
                                  AND NOT (c.id = ANY(t.path))
                                  AND (p_board_id IS NULL OR c.board_id = p_board_id)
                            )
                            SELECT COUNT(DISTINCT id)::INT FROM tree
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
                v_epic_total := COALESCE((v_selected_epic->>'items_count')::INT, 0);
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
                        WHEN 'TODO' THEN 'NEW' WHEN 'BACKLOG' THEN 'NEW'
                        WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                        WHEN 'IN_REVIEW' THEN 'RESOLVED' WHEN 'REVIEW' THEN 'RESOLVED'
                        WHEN 'DONE' THEN 'COMPLETED' WHEN 'CLOSED' THEN 'COMPLETED'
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
                    'children', public.fn_platform_build_work_children(w.id, p_board_id, p_partner_id, p_is_root, 0, '{}'::UUID[]),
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
                  AND (p_board_id IS NULL OR w.board_id = p_board_id)
                  AND (
                      (p_epic_id IS NOT NULL AND w.parent_id = p_epic_id AND (
                          v_eff_type IS NULL OR LOWER(w.item_type) = v_eff_type OR EXISTS (
                              WITH RECURSIVE sub_t AS (
                                  SELECT c2.id, c2.item_type, ARRAY[w.id, c2.id] AS path, 1 AS depth
                                  FROM public.platform_work_items c2
                                  WHERE c2.parent_id = w.id AND c2.deleted_at IS NULL
                                  UNION ALL
                                  SELECT c3.id, c3.item_type, sub_t.path || c3.id, sub_t.depth + 1
                                  FROM public.platform_work_items c3
                                  JOIN sub_t ON c3.parent_id = sub_t.id
                                  WHERE c3.deleted_at IS NULL AND sub_t.depth < 12 AND NOT (c3.id = ANY(sub_t.path))
                              )
                              SELECT 1 FROM sub_t WHERE LOWER(sub_t.item_type) = v_eff_type
                          )
                      ))
                      OR
                      (p_epic_id IS NULL AND v_eff_type IS NOT NULL AND LOWER(w.item_type) = v_eff_type)
                      OR
                      (p_epic_id IS NULL AND v_eff_type IS NULL AND LOWER(w.item_type) <> 'epic' AND (w.parent_id IS NULL OR pw.id IS NULL OR LOWER(pw.item_type) = 'epic'))
                  )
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
                'total_items', CASE WHEN p_epic_id IS NOT NULL THEN v_epic_total ELSE COALESCE((v_kpis->>'total_backlog')::INT, jsonb_array_length(v_stories)) END
            );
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
              AND ch.parent_id = p_item_id;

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
                  AND UPPER(COALESCE(lnk.link_type, '')) NOT IN ('CHILD', 'SUBTASK', 'SUB_TASK', 'PARENT', 'CHILD_OF', 'PARENT_OF', 'CONTAINS', 'BELONGS_TO');
            END IF;

            RETURN v_item || jsonb_build_object(
                'comments', COALESCE(v_comments, '[]'::jsonb), 'checklists', COALESCE(v_checklists, '[]'::jsonb), 'attachments', v_attachments,
                'attachments_count', CASE WHEN jsonb_typeof(v_attachments) = 'array' THEN jsonb_array_length(v_attachments) ELSE 0 END,
                'activity', '[]'::jsonb, 'activity_logs', '[]'::jsonb,
                'children', COALESCE(v_children, '[]'::jsonb), 'dependencies', COALESCE(v_dependencies, '[]'::jsonb)
            );
        END;
        $body$;
        $fn$;
    END IF;
END $$;

-- ============================================================================
-- 6. INSTITUTE ADMIN WORK STORED PROCEDURES (work_items)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.sp_link_work_item_by_ref(
    p_institute_id uuid,
    p_source_id uuid,
    p_target_ref text,
    p_link_type character varying DEFAULT 'RELATED'::character varying,
    p_actor_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_source RECORD;
    v_target RECORD;
    v_clean_ref text;
    v_link_type varchar;
    v_actor_name varchar := 'System';
    v_val jsonb;
BEGIN
    v_clean_ref := BTRIM(COALESCE(p_target_ref, ''));
    v_link_type := UPPER(BTRIM(COALESCE(p_link_type, 'RELATED')));

    IF v_clean_ref = '' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Target work item ID or number is required');
    END IF;

    SELECT id, item_number, title, work_type, parent_id
    INTO v_source
    FROM public.work_items
    WHERE id = p_source_id AND institute_id = p_institute_id AND COALESCE(is_archived, FALSE) = FALSE AND deleted_at IS NULL;

    IF v_source.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Source work item not found');
    END IF;

    SELECT id, item_number, title, work_type, parent_id
    INTO v_target
    FROM public.work_items
    WHERE institute_id = p_institute_id
      AND COALESCE(is_archived, FALSE) = FALSE
      AND deleted_at IS NULL
      AND (id::text = v_clean_ref OR UPPER(item_number) = UPPER(v_clean_ref))
    LIMIT 1;

    IF v_target.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Work item "' || v_clean_ref || '" not found');
    END IF;

    IF v_source.id = v_target.id THEN
        RETURN jsonb_build_object('success', false, 'error', 'Cannot link a work item to itself');
    END IF;

    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(full_name, 'System') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;
    END IF;

    IF v_link_type = 'CHILD' THEN
        v_val := public.fn_validate_work_item_parent(p_institute_id, v_target.id, v_source.id, NULL, TRUE);
        IF COALESCE((v_val->>'valid')::BOOLEAN, FALSE) = FALSE THEN
            RETURN jsonb_build_object('success', false, 'error', v_val->>'error');
        END IF;
        UPDATE public.work_items
        SET parent_id = v_source.id, updated_at = NOW(), updated_by = p_actor_id
        WHERE id = v_target.id;

    ELSIF v_link_type = 'PARENT' THEN
        v_val := public.fn_validate_work_item_parent(p_institute_id, v_source.id, v_target.id, NULL, TRUE);
        IF COALESCE((v_val->>'valid')::BOOLEAN, FALSE) = FALSE THEN
            RETURN jsonb_build_object('success', false, 'error', v_val->>'error');
        END IF;
        UPDATE public.work_items
        SET parent_id = v_target.id, updated_at = NOW(), updated_by = p_actor_id
        WHERE id = v_source.id;

    ELSIF v_link_type = 'BLOCKS' THEN
        INSERT INTO public.work_item_dependencies (id, work_item_id, depends_on_item_id, dependency_type)
        VALUES (uuid_generate_v4(), v_source.id, v_target.id, 'BLOCKS')
        ON CONFLICT (work_item_id, depends_on_item_id, dependency_type) DO NOTHING;

        INSERT INTO public.work_item_dependencies (id, work_item_id, depends_on_item_id, dependency_type)
        VALUES (uuid_generate_v4(), v_target.id, v_source.id, 'BLOCKED_BY')
        ON CONFLICT (work_item_id, depends_on_item_id, dependency_type) DO NOTHING;

    ELSIF v_link_type = 'BLOCKED_BY' THEN
        INSERT INTO public.work_item_dependencies (id, work_item_id, depends_on_item_id, dependency_type)
        VALUES (uuid_generate_v4(), v_source.id, v_target.id, 'BLOCKED_BY')
        ON CONFLICT (work_item_id, depends_on_item_id, dependency_type) DO NOTHING;

        INSERT INTO public.work_item_dependencies (id, work_item_id, depends_on_item_id, dependency_type)
        VALUES (uuid_generate_v4(), v_target.id, v_source.id, 'BLOCKS')
        ON CONFLICT (work_item_id, depends_on_item_id, dependency_type) DO NOTHING;

    ELSE
        v_link_type := 'RELATED';
        INSERT INTO public.work_item_dependencies (id, work_item_id, depends_on_item_id, dependency_type)
        VALUES (uuid_generate_v4(), v_source.id, v_target.id, 'RELATED')
        ON CONFLICT (work_item_id, depends_on_item_id, dependency_type) DO NOTHING;

        INSERT INTO public.work_item_dependencies (id, work_item_id, depends_on_item_id, dependency_type)
        VALUES (uuid_generate_v4(), v_target.id, v_source.id, 'RELATED')
        ON CONFLICT (work_item_id, depends_on_item_id, dependency_type) DO NOTHING;
    END IF;

    INSERT INTO public.work_item_activity_logs (
        work_item_id, institute_id, actor_id, action_type, field_name, new_value, message
    ) VALUES (
        v_source.id, p_institute_id, p_actor_id, 'LINK_ADDED', 'links', v_target.item_number,
        v_actor_name || ' linked ' || v_target.item_number || ' (' || v_link_type || ')'
    );

    INSERT INTO public.work_item_activity_logs (
        work_item_id, institute_id, actor_id, action_type, field_name, new_value, message
    ) VALUES (
        v_target.id, p_institute_id, p_actor_id, 'LINK_ADDED', 'links', v_source.item_number,
        v_actor_name || ' linked with ' || v_source.item_number || ' (' || v_link_type || ')'
    );

    RETURN jsonb_build_object(
        'success', true,
        'source_id', v_source.id,
        'source_number', v_source.item_number,
        'target_id', v_target.id,
        'target_number', v_target.item_number,
        'target_title', v_target.title,
        'link_type', v_link_type
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_update_work_item_link(
    p_institute_id uuid,
    p_source_id uuid,
    p_target_id uuid,
    p_new_link_type character varying,
    p_actor_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_source RECORD;
    v_target RECORD;
    v_new_link_type varchar;
    v_actor_name varchar := 'System';
    v_val jsonb;
BEGIN
    v_new_link_type := UPPER(BTRIM(COALESCE(p_new_link_type, 'RELATED')));

    SELECT id, item_number, title, work_type, parent_id
    INTO v_source
    FROM public.work_items
    WHERE id = p_source_id AND institute_id = p_institute_id AND COALESCE(is_archived, FALSE) = FALSE AND deleted_at IS NULL;

    IF v_source.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Source work item not found');
    END IF;

    SELECT id, item_number, title, work_type, parent_id
    INTO v_target
    FROM public.work_items
    WHERE id = p_target_id AND institute_id = p_institute_id AND COALESCE(is_archived, FALSE) = FALSE AND deleted_at IS NULL;

    IF v_target.id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Target work item not found');
    END IF;

    IF v_source.id = v_target.id THEN
        RETURN jsonb_build_object('success', false, 'error', 'Cannot link a work item to itself');
    END IF;

    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(full_name, 'System') INTO v_actor_name FROM public.profiles WHERE id = p_actor_id;
    END IF;

    IF v_new_link_type = 'CHILD' THEN
        v_val := public.fn_validate_work_item_parent(p_institute_id, v_target.id, v_source.id, NULL, TRUE);
        IF COALESCE((v_val->>'valid')::BOOLEAN, FALSE) = FALSE THEN
            RETURN jsonb_build_object('success', false, 'error', v_val->>'error');
        END IF;
    ELSIF v_new_link_type = 'PARENT' THEN
        v_val := public.fn_validate_work_item_parent(p_institute_id, v_source.id, v_target.id, NULL, TRUE);
        IF COALESCE((v_val->>'valid')::BOOLEAN, FALSE) = FALSE THEN
            RETURN jsonb_build_object('success', false, 'error', v_val->>'error');
        END IF;
    END IF;

    IF v_source.parent_id = v_target.id THEN
        UPDATE public.work_items SET parent_id = NULL, updated_at = NOW(), updated_by = p_actor_id WHERE id = v_source.id;
    END IF;
    IF v_target.parent_id = v_source.id THEN
        UPDATE public.work_items SET parent_id = NULL, updated_at = NOW(), updated_by = p_actor_id WHERE id = v_target.id;
    END IF;

    DELETE FROM public.work_item_dependencies
    WHERE (work_item_id = v_source.id AND depends_on_item_id = v_target.id)
       OR (work_item_id = v_target.id AND depends_on_item_id = v_source.id);

    IF v_new_link_type = 'CHILD' THEN
        UPDATE public.work_items
        SET parent_id = v_source.id, updated_at = NOW(), updated_by = p_actor_id
        WHERE id = v_target.id;

    ELSIF v_new_link_type = 'PARENT' THEN
        UPDATE public.work_items
        SET parent_id = v_target.id, updated_at = NOW(), updated_by = p_actor_id
        WHERE id = v_source.id;

    ELSIF v_new_link_type = 'BLOCKS' THEN
        INSERT INTO public.work_item_dependencies (id, work_item_id, depends_on_item_id, dependency_type)
        VALUES (uuid_generate_v4(), v_source.id, v_target.id, 'BLOCKS')
        ON CONFLICT (work_item_id, depends_on_item_id, dependency_type) DO NOTHING;

        INSERT INTO public.work_item_dependencies (id, work_item_id, depends_on_item_id, dependency_type)
        VALUES (uuid_generate_v4(), v_target.id, v_source.id, 'BLOCKED_BY')
        ON CONFLICT (work_item_id, depends_on_item_id, dependency_type) DO NOTHING;

    ELSIF v_new_link_type = 'BLOCKED_BY' THEN
        INSERT INTO public.work_item_dependencies (id, work_item_id, depends_on_item_id, dependency_type)
        VALUES (uuid_generate_v4(), v_source.id, v_target.id, 'BLOCKED_BY')
        ON CONFLICT (work_item_id, depends_on_item_id, dependency_type) DO NOTHING;

        INSERT INTO public.work_item_dependencies (id, work_item_id, depends_on_item_id, dependency_type)
        VALUES (uuid_generate_v4(), v_target.id, v_source.id, 'BLOCKS')
        ON CONFLICT (work_item_id, depends_on_item_id, dependency_type) DO NOTHING;

    ELSE
        v_new_link_type := 'RELATED';
        INSERT INTO public.work_item_dependencies (id, work_item_id, depends_on_item_id, dependency_type)
        VALUES (uuid_generate_v4(), v_source.id, v_target.id, 'RELATED')
        ON CONFLICT (work_item_id, depends_on_item_id, dependency_type) DO NOTHING;

        INSERT INTO public.work_item_dependencies (id, work_item_id, depends_on_item_id, dependency_type)
        VALUES (uuid_generate_v4(), v_target.id, v_source.id, 'RELATED')
        ON CONFLICT (work_item_id, depends_on_item_id, dependency_type) DO NOTHING;
    END IF;

    INSERT INTO public.work_item_activity_logs (
        work_item_id, institute_id, actor_id, action_type, field_name, new_value, message
    ) VALUES (
        v_source.id, p_institute_id, p_actor_id, 'LINK_UPDATED', 'links', v_target.item_number,
        v_actor_name || ' updated relationship with ' || v_target.item_number || ' to ' || v_new_link_type
    );

    INSERT INTO public.work_item_activity_logs (
        work_item_id, institute_id, actor_id, action_type, field_name, new_value, message
    ) VALUES (
        v_target.id, p_institute_id, p_actor_id, 'LINK_UPDATED', 'links', v_source.item_number,
        v_actor_name || ' updated relationship with ' || v_source.item_number || ' to ' || v_new_link_type
    );

    RETURN jsonb_build_object(
        'success', true,
        'source_id', v_source.id,
        'source_number', v_source.item_number,
        'target_id', v_target.id,
        'target_number', v_target.item_number,
        'new_link_type', v_new_link_type
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_create_work_item(
    p_institute_id uuid, p_board_id uuid, p_title character varying, p_description text,
    p_work_type character varying, p_priority character varying, p_status character varying,
    p_category character varying, p_parent_id uuid DEFAULT NULL::uuid, p_sprint_id uuid DEFAULT NULL::uuid,
    p_due_date date DEFAULT NULL::date, p_start_date date DEFAULT NULL::date,
    p_estimated_hours numeric DEFAULT 0, p_story_points numeric DEFAULT 0,
    p_assignee_ids uuid[] DEFAULT NULL::uuid[], p_labels text[] DEFAULT NULL::text[],
    p_reporter_id uuid DEFAULT NULL::uuid, p_assignment_mode character varying DEFAULT 'INDIVIDUAL'::character varying,
    p_target_role character varying DEFAULT NULL::character varying, p_class_id uuid DEFAULT NULL::uuid,
    p_section_id uuid DEFAULT NULL::uuid, p_subject_id uuid DEFAULT NULL::uuid,
    p_is_class_wide boolean DEFAULT false, p_max_marks numeric DEFAULT NULL::numeric
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_item_id UUID := uuid_generate_v4();
    v_seq INT;
    v_prefix VARCHAR(10);
    v_item_number VARCHAR(30);
    v_uid UUID;
    v_lbl TEXT;
    v_actual_reporter UUID;
    v_resolved_assignees UUID[] := COALESCE(p_assignee_ids, '{}'::UUID[]);
    v_auto_count INT := 0;
    v_val JSONB;
BEGIN
    v_val := public.fn_validate_work_item_parent(p_institute_id, NULL, p_parent_id, p_work_type, FALSE);
    IF COALESCE((v_val->>'valid')::BOOLEAN, FALSE) = FALSE THEN
        RETURN jsonb_build_object('success', FALSE, 'error', v_val->>'error');
    END IF;

    IF p_reporter_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.profiles WHERE id = p_reporter_id) THEN
        v_actual_reporter := p_reporter_id;
    ELSE
        v_actual_reporter := NULL;
    END IF;

    IF UPPER(p_work_type) = 'EPIC' THEN v_prefix := 'EP';
    ELSIF UPPER(p_work_type) = 'STORY' THEN v_prefix := 'ST';
    ELSIF UPPER(p_work_type) = 'TASK' THEN v_prefix := 'TK';
    ELSIF UPPER(p_work_type) = 'BUG' THEN v_prefix := 'BUG';
    ELSE v_prefix := 'WM';
    END IF;

    SELECT COALESCE(MAX(SUBSTRING(item_number FROM '[0-9]+')::int), 1000) + 1 INTO v_seq
    FROM public.work_items
    WHERE institute_id = p_institute_id AND item_number LIKE v_prefix || '-%';

    v_item_number := v_prefix || '-' || v_seq::text;

    IF array_length(v_resolved_assignees, 1) IS NULL OR array_length(v_resolved_assignees, 1) = 0 THEN
        IF UPPER(p_assignment_mode) = 'ROLE' AND p_target_role IS NOT NULL THEN
            SELECT array_agg(id) INTO v_resolved_assignees
            FROM public.profiles
            WHERE institute_id = p_institute_id AND LOWER(role) = LOWER(p_target_role);
        ELSIF UPPER(p_assignment_mode) = 'CLASS_SECTION' AND p_class_id IS NOT NULL THEN
            SELECT array_agg(id) INTO v_resolved_assignees
            FROM public.sp_resolve_target_assignees(
                p_institute_id, 'CLASS_SECTION', COALESCE(p_target_role, 'student'),
                p_class_id, NULL, p_section_id, NULL, NULL, NULL
            );
        END IF;
    END IF;

    v_resolved_assignees := COALESCE(v_resolved_assignees, '{}'::UUID[]);
    v_auto_count := COALESCE(array_length(v_resolved_assignees, 1), 0);

    INSERT INTO public.work_items (
        id, institute_id, board_id, sprint_id, item_number, title, description,
        work_type, priority, status, category, parent_id,
        estimated_hours, story_points, start_date, due_date,
        reporter_id, created_by, rank, created_at, updated_at,
        assignment_mode, target_role, class_id, section_id, subject_id,
        is_class_wide, max_marks
    ) VALUES (
        v_item_id, p_institute_id, p_board_id, p_sprint_id, v_item_number, p_title, p_description,
        UPPER(p_work_type), UPPER(p_priority), UPPER(p_status), COALESCE(p_category, 'General'), p_parent_id,
        p_estimated_hours, p_story_points, p_start_date, p_due_date,
        v_actual_reporter, v_actual_reporter, (v_seq * 10)::numeric, NOW(), NOW(),
        UPPER(p_assignment_mode), p_target_role, p_class_id, p_section_id, p_subject_id,
        (p_is_class_wide OR UPPER(p_assignment_mode) = 'CLASS_SECTION'), p_max_marks
    );

    IF v_auto_count > 0 THEN
        FOREACH v_uid IN ARRAY v_resolved_assignees LOOP
            IF v_uid IS NOT NULL THEN
                INSERT INTO public.work_item_assignees (work_item_id, user_id, role_type)
                VALUES (v_item_id, v_uid, 'PRIMARY')
                ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
    END IF;

    IF p_labels IS NOT NULL THEN
        FOREACH v_lbl IN ARRAY p_labels LOOP
            IF TRIM(v_lbl) <> '' THEN
                INSERT INTO public.work_item_labels (work_item_id, label)
                VALUES (v_item_id, TRIM(v_lbl))
                ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
    END IF;

    INSERT INTO public.work_item_activity_logs (
        work_item_id, institute_id, actor_id, action_type, message
    ) VALUES (
        v_item_id, p_institute_id, p_reporter_id, 'CREATED',
        'Created work item ' || v_item_number ||
        CASE WHEN v_auto_count > 0 THEN ' and assigned to ' || v_auto_count || ' member(s)' ELSE ' without assignees' END
    );

    RETURN jsonb_build_object(
        'success', true,
        'item_id', v_item_id,
        'item_number', v_item_number,
        'title', p_title,
        'assignee_count', v_auto_count
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_update_work_item_azure(
    p_institute_id uuid,
    p_item_id uuid,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_payload jsonb DEFAULT '{}'::jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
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
    v_val JSONB;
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
    IF LOWER(COALESCE(p_payload->>'clear_parent', 'false')) = 'true' THEN
        v_parent_id := NULL;
    END IF;

    v_val := public.fn_validate_work_item_parent(p_institute_id, p_item_id, v_parent_id, v_work_type, FALSE);
    IF COALESCE((v_val->>'valid')::BOOLEAN, FALSE) = FALSE THEN
        RETURN jsonb_build_object('success', FALSE, 'error', v_val->>'error');
    END IF;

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
    v_xp_reward := GREATEST(0, COALESCE(v_old.xp_reward, 0));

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
$$;

CREATE OR REPLACE FUNCTION public.fn_work_build_children(
    p_institute_id UUID,
    p_parent_id UUID,
    p_board_id UUID DEFAULT NULL,
    p_depth INT DEFAULT 0,
    p_visited UUID[] DEFAULT '{}'::UUID[]
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_children JSONB := '[]'::jsonb;
BEGIN
    IF p_parent_id IS NULL OR p_depth >= 12 OR p_parent_id = ANY(p_visited) THEN
        RETURN '[]'::jsonb;
    END IF;

    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', tk.id,
            'item_number', tk.item_number,
            'title', tk.title,
            'description', COALESCE(tk.description, ''),
            'work_type', UPPER(COALESCE(tk.work_type, 'TASK')),
            'priority', UPPER(COALESCE(tk.priority, 'MEDIUM')),
            'status', UPPER(COALESCE(tk.status, 'NEW')),
            'category', COALESCE(tk.category, 'General'),
            'board_id', tk.board_id,
            'board_name', COALESCE(tkb.name, 'Institute Work Board'),
            'sprint_id', tk.sprint_id,
            'parent_id', tk.parent_id,
            'parent_code', pw.item_number,
            'parent_title', pw.title,
            'team_id', tk.team_id,
            'team_name', COALESCE(tk.team_name, tkt.name, 'Digital Campus Team'),
            'class_id', tk.class_id,
            'class_name', tk_ac.name,
            'section_id', tk.section_id,
            'section_name', tk_sec.name,
            'estimate_hours', COALESCE(tk.estimated_hours, 8.0),
            'estimated_hours', COALESCE(tk.estimated_hours, 8.0),
            'rank', COALESCE(tk.rank, 1000.0),
            'assignees', COALESCE((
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
            ), '[]'::jsonb),
            'children', public.fn_work_build_children(p_institute_id, tk.id, p_board_id, p_depth + 1, p_visited || p_parent_id)
        )
        ORDER BY tk.rank ASC, tk.item_number ASC
    ), '[]'::jsonb)
    INTO v_children
    FROM public.work_items tk
    LEFT JOIN public.work_boards tkb ON tkb.id = tk.board_id
    LEFT JOIN public.work_teams tkt ON tkt.id = tk.team_id
    LEFT JOIN public.work_items pw ON pw.id = tk.parent_id AND pw.deleted_at IS NULL
    LEFT JOIN public.academic_classes tk_ac ON tk_ac.id = tk.class_id
    LEFT JOIN public.academic_sections tk_sec ON tk_sec.id = tk.section_id
    WHERE tk.institute_id = p_institute_id
      AND tk.parent_id = p_parent_id
      AND COALESCE(tk.is_archived, FALSE) = FALSE
      AND tk.deleted_at IS NULL
      AND NOT (tk.id = ANY(p_visited || p_parent_id))
      AND (p_board_id IS NULL OR tk.board_id = p_board_id);

    RETURN v_children;
END;
$$;

CREATE OR REPLACE FUNCTION public.sp_get_backlog_tree(
    p_institute_id uuid,
    p_board_id uuid DEFAULT NULL::uuid,
    p_epic_id uuid DEFAULT NULL::uuid,
    p_search text DEFAULT NULL::text,
    p_type text DEFAULT 'All'::text,
    p_assignee_id uuid DEFAULT NULL::uuid,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 10,
    p_user_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $function$
DECLARE
    v_board_id UUID := p_board_id;
    v_epic_id UUID := p_epic_id;
    v_selected_epic_row public.work_items%ROWTYPE;
    v_epics JSONB := '[]'::jsonb;
    v_stories JSONB := '[]'::jsonb;
    v_total_items INT := 0;
    v_kpis JSONB;
    v_is_restricted BOOLEAN := (p_user_id IS NOT NULL AND public.fn_is_work_restricted_user(p_institute_id, p_user_id));
BEGIN
    IF v_is_restricted THEN
        RETURN jsonb_build_object(
            'success', TRUE,
            'epics', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', e.id, 'item_number', e.item_number, 'title', e.title,
                    'status', e.status, 'priority', e.priority
                ))
                FROM public.work_items e
                WHERE e.institute_id = p_institute_id AND e.work_type = 'EPIC' AND e.is_archived = FALSE AND e.deleted_at IS NULL
                  AND e.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc)
            ), '[]'::jsonb),
            'selected_epic', NULL,
            'stories', '[]'::jsonb,
            'kpis', jsonb_build_object(
                'total_epics', (SELECT COUNT(*) FROM public.work_items e WHERE e.work_type = 'EPIC' AND e.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc)),
                'total_stories', (SELECT COUNT(*) FROM public.work_items s WHERE s.work_type = 'STORY' AND s.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc)),
                'total_tasks', (SELECT COUNT(*) FROM public.work_items t WHERE t.work_type NOT IN ('EPIC', 'STORY') AND t.id IN (SELECT acc.work_item_id FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id) acc)),
                'total_items', (SELECT COUNT(*) FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id))
            ),
            'total_items', (SELECT COUNT(*) FROM public.fn_user_accessible_work_item_ids(p_institute_id, p_user_id))
        );
    END IF;

    IF v_epic_id IS NOT NULL AND v_board_id IS NOT NULL THEN
        IF NOT EXISTS (
            SELECT 1 FROM public.work_items e
            WHERE e.id = v_epic_id AND e.institute_id = p_institute_id AND e.work_type = 'EPIC' AND e.is_archived = FALSE AND e.deleted_at IS NULL
              AND (e.board_id = v_board_id OR EXISTS (
                  SELECT 1 FROM public.work_items s
                  WHERE s.parent_id = e.id AND s.is_archived = FALSE AND s.deleted_at IS NULL
                    AND (s.board_id = v_board_id OR EXISTS (
                        SELECT 1 FROM public.work_items tk
                        WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE AND tk.deleted_at IS NULL
                    ))
              ))
        ) THEN
            v_epic_id := NULL;
        END IF;
    END IF;

    IF v_epic_id IS NOT NULL THEN
        SELECT * INTO v_selected_epic_row FROM public.work_items WHERE id = v_epic_id AND deleted_at IS NULL;
    END IF;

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
            e.parent_id,
            (
                WITH RECURSIVE tree AS (
                    SELECT d.id, ARRAY[e.id, d.id] AS path, 1 AS depth
                    FROM public.work_items d
                    WHERE d.institute_id = p_institute_id
                      AND d.parent_id = e.id
                      AND COALESCE(d.is_archived, FALSE) = FALSE
                      AND d.deleted_at IS NULL
                      AND (v_board_id IS NULL OR d.board_id = v_board_id)
                    UNION ALL
                    SELECT c.id, t.path || c.id, t.depth + 1
                    FROM public.work_items c
                    JOIN tree t ON c.parent_id = t.id
                    WHERE c.institute_id = p_institute_id
                      AND COALESCE(c.is_archived, FALSE) = FALSE
                      AND c.deleted_at IS NULL
                      AND t.depth < 12
                      AND NOT (c.id = ANY(t.path))
                      AND (v_board_id IS NULL OR c.board_id = v_board_id)
                )
                SELECT COUNT(DISTINCT id)::INT FROM tree
            ) AS items_count
        FROM public.work_items e
        WHERE e.institute_id = p_institute_id
          AND e.work_type = 'EPIC'
          AND e.is_archived = FALSE
          AND e.deleted_at IS NULL
          AND (v_board_id IS NULL OR e.board_id = v_board_id OR EXISTS (
              SELECT 1 FROM public.work_items s
              WHERE s.parent_id = e.id AND s.is_archived = FALSE AND s.deleted_at IS NULL
                AND (s.board_id = v_board_id OR EXISTS (
                    SELECT 1 FROM public.work_items tk
                    WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE AND tk.deleted_at IS NULL
                ))
          ))
        ORDER BY e.rank ASC, e.item_number ASC
    ) epic_item;

    IF v_epic_id IS NOT NULL THEN
        WITH RECURSIVE tree AS (
            SELECT d.id, d.title, d.item_number, ARRAY[v_epic_id, d.id] AS path, 1 AS depth
            FROM public.work_items d
            WHERE d.institute_id = p_institute_id
              AND d.parent_id = v_epic_id
              AND COALESCE(d.is_archived, FALSE) = FALSE
              AND d.deleted_at IS NULL
              AND (v_board_id IS NULL OR d.board_id = v_board_id)
            UNION ALL
            SELECT c.id, c.title, c.item_number, t.path || c.id, t.depth + 1
            FROM public.work_items c
            JOIN tree t ON c.parent_id = t.id
            WHERE c.institute_id = p_institute_id
              AND COALESCE(c.is_archived, FALSE) = FALSE
              AND c.deleted_at IS NULL
              AND t.depth < 12
              AND NOT (c.id = ANY(t.path))
              AND (v_board_id IS NULL OR c.board_id = v_board_id)
        )
        SELECT COUNT(DISTINCT id)::INT
        INTO v_total_items
        FROM tree
        WHERE (p_search IS NULL OR p_search = '' OR title ILIKE '%' || p_search || '%' OR item_number ILIKE '%' || p_search || '%');
    ELSE
        SELECT COUNT(*)::INT
        INTO v_total_items
        FROM public.work_items s
        WHERE s.institute_id = p_institute_id
          AND UPPER(s.work_type) <> 'EPIC'
          AND COALESCE(s.is_archived, FALSE) = FALSE
          AND s.deleted_at IS NULL
          AND (v_board_id IS NULL OR s.board_id = v_board_id)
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
          );
    END IF;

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
            s.sprint_id,
            s.parent_id,
            sp_parent.item_number AS parent_code,
            sp_parent.title AS parent_title,
            s.team_id,
            COALESCE(s.team_name, st.name, 'Digital Campus Team') AS team_name,
            s.class_id,
            s_ac.name AS class_name,
            s.section_id,
            s_sec.name AS section_name,
            COALESCE(s.estimated_hours, CASE WHEN UPPER(s.work_type) = 'STORY' THEN 40.0 ELSE 8.0 END) AS estimate_hours,
            COALESCE(s.estimated_hours, CASE WHEN UPPER(s.work_type) = 'STORY' THEN 40.0 ELSE 8.0 END) AS estimated_hours,
            COALESCE(s.story_points, 13.0) AS story_points,
            s.due_date,
            to_char(s.due_date, 'Mon DD, YYYY') AS due_date_str,
            COALESCE(s.rank, 100.0) AS rank,
            COALESCE((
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
            ), '[]'::jsonb) AS assignees,
            public.fn_work_build_children(p_institute_id, s.id, v_board_id, 0, '{}'::UUID[]) AS children
        FROM public.work_items s
        LEFT JOIN public.work_items sp_parent ON sp_parent.id = s.parent_id AND sp_parent.deleted_at IS NULL
        LEFT JOIN public.work_boards sb ON sb.id = s.board_id
        LEFT JOIN public.work_teams st ON st.id = s.team_id
        LEFT JOIN public.academic_classes s_ac ON s_ac.id = s.class_id
        LEFT JOIN public.academic_sections s_sec ON s_sec.id = s.section_id
        WHERE s.institute_id = p_institute_id
          AND (
              (v_epic_id IS NOT NULL AND s.parent_id = v_epic_id)
              OR
              (v_epic_id IS NULL AND UPPER(s.work_type) <> 'EPIC' AND (s.parent_id IS NULL OR sp_parent.id IS NULL OR UPPER(sp_parent.work_type) = 'EPIC'))
          )
          AND COALESCE(s.is_archived, FALSE) = FALSE
          AND s.deleted_at IS NULL
          AND (v_board_id IS NULL OR s.board_id = v_board_id OR EXISTS (SELECT 1 FROM public.work_items tk WHERE tk.parent_id = s.id AND tk.board_id = v_board_id AND tk.is_archived = FALSE AND tk.deleted_at IS NULL))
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

    SELECT jsonb_build_object(
        'total_backlog', (SELECT COUNT(*) FROM public.work_items WHERE institute_id = p_institute_id AND is_archived = FALSE AND deleted_at IS NULL AND (v_board_id IS NULL OR board_id = v_board_id)),
        'epics', (SELECT COUNT(*) FROM public.work_items e WHERE e.institute_id = p_institute_id AND e.work_type = 'EPIC' AND e.is_archived = FALSE AND e.deleted_at IS NULL AND (v_board_id IS NULL OR e.board_id = v_board_id)),
        'stories', (SELECT COUNT(*) FROM public.work_items WHERE institute_id = p_institute_id AND work_type = 'STORY' AND is_archived = FALSE AND deleted_at IS NULL AND (v_board_id IS NULL OR board_id = v_board_id)),
        'tasks', (SELECT COUNT(*) FROM public.work_items WHERE institute_id = p_institute_id AND work_type = 'TASK' AND is_archived = FALSE AND deleted_at IS NULL AND (v_board_id IS NULL OR board_id = v_board_id)),
        'bugs', (SELECT COUNT(*) FROM public.work_items WHERE institute_id = p_institute_id AND work_type = 'BUG' AND is_archived = FALSE AND deleted_at IS NULL AND (v_board_id IS NULL OR board_id = v_board_id)),
        'issues', (SELECT COUNT(*) FROM public.work_items WHERE institute_id = p_institute_id AND work_type = 'ISSUE' AND is_archived = FALSE AND deleted_at IS NULL AND (v_board_id IS NULL OR board_id = v_board_id))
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
        'total_items', v_total_items,
        'page', p_page,
        'page_size', p_page_size
    );
END;
$function$;

GRANT EXECUTE ON FUNCTION public.fn_work_type_tier(TEXT) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.fn_validate_platform_work_parent(UUID, UUID, TEXT, BOOLEAN, UUID, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_validate_work_item_parent(UUID, UUID, UUID, TEXT, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_link_manage(TEXT, UUID, UUID, TEXT, TEXT, UUID, UUID, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_build_work_children(UUID, UUID, UUID, BOOLEAN, INT, UUID[]) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_work_build_children(UUID, UUID, UUID, INT, UUID[]) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_backlog(UUID, UUID, TEXT, TEXT, INTEGER, INTEGER, UUID, BOOLEAN) TO service_role;

COMMIT;

NOTIFY pgrst, 'reload schema';
