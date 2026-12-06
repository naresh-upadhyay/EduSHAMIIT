-- ============================================================================
-- Migration 676: Platform Compat Mutation & Auxiliary Stored Procedures
-- ============================================================================
-- Ensures 100% stored-procedure-only execution across every /api/platform/compat/*
-- endpoint (Lookups, Work, Calendar, Messages, AI Chat, Vault, Announcements).
-- ============================================================================

BEGIN;

-- 1. Lookup mutations (compatible with LookupManagementScreen)
CREATE OR REPLACE FUNCTION public.fn_platform_compat_lookup_upsert_key(
    p_key_id UUID DEFAULT NULL,
    p_key_name TEXT DEFAULT NULL,
    p_key_code TEXT DEFAULT NULL,
    p_description TEXT DEFAULT NULL,
    p_key_type TEXT DEFAULT 'CUSTOM',
    p_icon TEXT DEFAULT 'folder_outlined',
    p_status TEXT DEFAULT 'ACTIVE',
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := p_key_id;
    v_code TEXT := UPPER(TRIM(COALESCE(p_key_code, REGEXP_REPLACE(COALESCE(p_key_name, 'KEY'), '[^A-Za-z0-9]+', '_', 'g'))));
BEGIN
    IF v_id IS NULL THEN
        v_id := gen_random_uuid();
        INSERT INTO public.platform_lookup_keys (id, key_code, key_name, description, is_system, key_type, icon, status, created_by, version, created_at, updated_at)
        VALUES (v_id, v_code, p_key_name, p_description, (UPPER(COALESCE(p_key_type,'CUSTOM')) = 'SYSTEM'), UPPER(COALESCE(p_key_type,'CUSTOM')), COALESCE(NULLIF(p_icon,''), 'folder_outlined'), UPPER(COALESCE(p_status,'ACTIVE')), p_actor_id, 1, NOW(), NOW())
        ON CONFLICT (key_code) DO UPDATE SET
            key_name = EXCLUDED.key_name,
            description = COALESCE(EXCLUDED.description, platform_lookup_keys.description),
            status = EXCLUDED.status,
            deleted_at = NULL,
            version = platform_lookup_keys.version + 1,
            updated_at = NOW()
        RETURNING id INTO v_id;
    ELSE
        UPDATE public.platform_lookup_keys SET
            key_name = COALESCE(NULLIF(p_key_name,''), key_name),
            description = COALESCE(p_description, description),
            icon = COALESCE(NULLIF(p_icon,''), icon),
            status = COALESCE(NULLIF(UPPER(p_status),''), status),
            version = version + 1,
            updated_at = NOW()
        WHERE id = v_id AND deleted_at IS NULL;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'data', public.fn_platform_compat_get_lookup_detail(v_id, p_actor_id)->'data');
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_lookup_upsert_value(
    p_lookup_id UUID,
    p_value_id UUID DEFAULT NULL,
    p_value_name TEXT DEFAULT NULL,
    p_value_code TEXT DEFAULT NULL,
    p_description TEXT DEFAULT NULL,
    p_status TEXT DEFAULT 'ACTIVE',
    p_sort_order INT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := p_value_id;
    v_code TEXT := COALESCE(NULLIF(TRIM(p_value_code),''), LOWER(REGEXP_REPLACE(COALESCE(p_value_name,'val'), '[^A-Za-z0-9]+', '_', 'g')));
    v_ord INT;
BEGIN
    SELECT COALESCE(p_sort_order, COALESCE(MAX(sort_order), 0) + 10) INTO v_ord
    FROM public.platform_lookup_values WHERE lookup_key_id = p_lookup_id AND deleted_at IS NULL;

    IF v_id IS NULL THEN
        v_id := gen_random_uuid();
        INSERT INTO public.platform_lookup_values (id, lookup_key_id, value_code, value_name, description, sort_order, status, created_by, created_at, updated_at)
        VALUES (v_id, p_lookup_id, v_code, p_value_name, p_description, v_ord, UPPER(COALESCE(p_status,'ACTIVE')), p_actor_id, NOW(), NOW())
        ON CONFLICT (lookup_key_id, value_code) DO UPDATE SET
            value_name = EXCLUDED.value_name,
            description = COALESCE(EXCLUDED.description, platform_lookup_values.description),
            sort_order = EXCLUDED.sort_order,
            status = EXCLUDED.status,
            deleted_at = NULL,
            updated_at = NOW()
        RETURNING id INTO v_id;
    ELSE
        UPDATE public.platform_lookup_values SET
            value_name = COALESCE(NULLIF(p_value_name,''), value_name),
            value_code = COALESCE(NULLIF(p_value_code,''), value_code),
            description = COALESCE(p_description, description),
            sort_order = COALESCE(p_sort_order, sort_order),
            status = COALESCE(NULLIF(UPPER(p_status),''), status),
            updated_at = NOW()
        WHERE id = v_id AND lookup_key_id = p_lookup_id;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_lookup_reorder(p_lookup_id UUID, p_ordered_ids UUID[])
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE i INT := 1; v_uid UUID;
BEGIN
    IF p_ordered_ids IS NOT NULL THEN
        FOREACH v_uid IN ARRAY p_ordered_ids LOOP
            UPDATE public.platform_lookup_values SET sort_order = i * 10, updated_at = NOW() WHERE id = v_uid AND lookup_key_id = p_lookup_id;
            i := i + 1;
        END LOOP;
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_lookup_delete(p_lookup_id UUID, p_value_id UUID DEFAULT NULL, p_force_deactivate BOOLEAN DEFAULT FALSE)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_value_id IS NOT NULL THEN
        IF p_force_deactivate THEN
            UPDATE public.platform_lookup_values SET status = 'INACTIVE', updated_at = NOW() WHERE id = p_value_id AND lookup_key_id = p_lookup_id;
        ELSE
            DELETE FROM public.platform_lookup_values WHERE id = p_value_id AND lookup_key_id = p_lookup_id;
        END IF;
    ELSE
        IF p_force_deactivate THEN
            UPDATE public.platform_lookup_keys SET status = 'INACTIVE', updated_at = NOW() WHERE id = p_lookup_id;
        ELSE
            DELETE FROM public.platform_lookup_keys WHERE id = p_lookup_id AND COALESCE(is_system, FALSE) = FALSE;
        END IF;
    END IF;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- 2. Work Boards, Sprints, Teams, Item Detail & Mutations
CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_boards()
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', b.id, 'board_id', b.id, 'name', b.name, 'code', b.code,
        'description', b.description, 'board_type', b.board_type, 'is_active', b.is_active
    ) ORDER BY b.created_at ASC), '[]'::jsonb)
    INTO v_items FROM public.platform_work_boards b WHERE b.is_active = TRUE;
    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_sprints(p_board_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', s.id, 'board_id', s.board_id, 'name', s.name, 'goal', s.goal,
        'status', s.status, 'start_date', s.start_date, 'end_date', s.end_date,
        'capacity_points', s.capacity_points,
        'total_items', (SELECT COUNT(*) FROM public.platform_work_items w WHERE w.sprint_id = s.id AND w.deleted_at IS NULL),
        'completed_items', (SELECT COUNT(*) FROM public.platform_work_items w WHERE w.sprint_id = s.id AND w.deleted_at IS NULL AND UPPER(w.status) IN ('DONE','COMPLETED'))
    ) ORDER BY s.created_at DESC), '[]'::jsonb)
    INTO v_items FROM public.platform_work_sprints s
    WHERE p_board_id IS NULL OR s.board_id IS NULL OR s.board_id = p_board_id;
    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_upsert_sprint(
    p_sprint_id UUID DEFAULT NULL,
    p_name TEXT DEFAULT 'New Platform Sprint',
    p_goal TEXT DEFAULT '',
    p_status TEXT DEFAULT 'PLANNING',
    p_start_date DATE DEFAULT NULL,
    p_end_date DATE DEFAULT NULL,
    p_board_id UUID DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_id UUID := p_sprint_id;
BEGIN
    IF v_id IS NULL THEN
        v_id := gen_random_uuid();
        INSERT INTO public.platform_work_sprints (id, board_id, name, goal, status, start_date, end_date, created_by)
        VALUES (v_id, p_board_id, p_name, COALESCE(p_goal,''), UPPER(COALESCE(p_status,'PLANNING')), COALESCE(p_start_date, CURRENT_DATE), COALESCE(p_end_date, CURRENT_DATE + 14), p_actor_id);
    ELSE
        UPDATE public.platform_work_sprints SET
            name = COALESCE(NULLIF(p_name,''), name),
            goal = COALESCE(p_goal, goal),
            status = COALESCE(NULLIF(UPPER(p_status),''), status),
            start_date = COALESCE(p_start_date, start_date),
            end_date = COALESCE(p_end_date, end_date),
            updated_at = NOW()
        WHERE id = v_id;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_teams()
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', t.id, 'name', t.name, 'description', t.description, 'team_type', t.team_type, 'is_active', t.is_active,
        'member_count', (SELECT COUNT(*) FROM public.platform_users pu WHERE pu.status = 'active')
    ) ORDER BY t.name), '[]'::jsonb)
    INTO v_items FROM public.platform_work_teams t WHERE t.is_active = TRUE;
    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_upsert_item(
    p_item_id UUID DEFAULT NULL,
    p_payload JSONB DEFAULT '{}'::jsonb,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := p_item_id;
    v_code TEXT;
    v_board UUID;
    v_sprint UUID;
    v_raw_status TEXT := UPPER(TRIM(COALESCE(p_payload->>'status', '')));
    v_raw_type TEXT := UPPER(TRIM(COALESCE(NULLIF(p_payload->>'work_type',''), p_payload->>'item_type', '')));
    v_raw_prio TEXT := UPPER(TRIM(COALESCE(p_payload->>'priority', '')));
    v_status TEXT;
    v_type TEXT;
    v_prio TEXT;
BEGIN
    SELECT id INTO v_board FROM public.platform_work_boards LIMIT 1;
    SELECT id INTO v_sprint FROM public.platform_work_sprints WHERE status = 'ACTIVE' LIMIT 1;

    v_status := CASE v_raw_status
        WHEN 'BACKLOG' THEN 'backlog'
        WHEN 'NEW' THEN 'todo'
        WHEN 'TODO' THEN 'todo'
        WHEN 'OPEN' THEN 'todo'
        WHEN 'ACTIVE' THEN 'in_progress'
        WHEN 'IN_PROGRESS' THEN 'in_progress'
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
        v_code := 'PLAT-' || LPAD((EXTRACT(EPOCH FROM NOW())::BIGINT % 100000)::TEXT, 5, '0');
        INSERT INTO public.platform_work_items (
            id, item_code, title, description, item_type, status, priority, category, severity,
            board_id, sprint_id, assignee_id, reporter_id, story_points, estimated_hours, remaining_hours,
            progress_percentage, start_date, due_date, tags
        ) VALUES (
            v_id, v_code,
            COALESCE(NULLIF(p_payload->>'title',''), 'Untitled Task'),
            COALESCE(p_payload->>'description',''),
            v_type,
            v_status,
            v_prio,
            COALESCE(p_payload->>'category', 'Infrastructure'),
            COALESCE(p_payload->>'severity', 'Medium'),
            COALESCE(NULLIF(p_payload->>'board_id','')::UUID, v_board),
            COALESCE(NULLIF(p_payload->>'sprint_id','')::UUID, v_sprint),
            COALESCE(NULLIF(p_payload->>'assignee_id','')::UUID, p_actor_id),
            p_actor_id,
            COALESCE((p_payload->>'story_points')::NUMERIC, 2)::INT,
            COALESCE((p_payload->>'estimated_hours')::DOUBLE PRECISION, 0),
            COALESCE((p_payload->>'remaining_hours')::DOUBLE PRECISION, 0),
            COALESCE((p_payload->>'progress_percentage')::INT, 0),
            NULLIF(p_payload->>'start_date','')::TIMESTAMPTZ,
            NULLIF(p_payload->>'due_date','')::TIMESTAMPTZ,
            CASE WHEN jsonb_typeof(p_payload->'labels') = 'array'
                THEN ARRAY(SELECT jsonb_array_elements_text(p_payload->'labels'))
                ELSE '{}'::text[]
            END
        );
    ELSE
        UPDATE public.platform_work_items SET
            title = COALESCE(NULLIF(p_payload->>'title',''), title),
            description = COALESCE(p_payload->>'description', description),
            item_type = CASE WHEN v_raw_type <> '' THEN v_type ELSE item_type END,
            status = CASE WHEN v_raw_status <> '' THEN v_status ELSE status END,
            priority = CASE WHEN v_raw_prio <> '' THEN v_prio ELSE priority END,
            category = COALESCE(p_payload->>'category', category),
            severity = COALESCE(p_payload->>'severity', severity),
            board_id = COALESCE(NULLIF(p_payload->>'board_id','')::UUID, board_id),
            sprint_id = COALESCE(NULLIF(p_payload->>'sprint_id','')::UUID, sprint_id),
            progress_percentage = COALESCE((p_payload->>'progress_percentage')::INT, progress_percentage),
            story_points = COALESCE((p_payload->>'story_points')::NUMERIC::INT, story_points),
            estimated_hours = COALESCE((p_payload->>'estimated_hours')::DOUBLE PRECISION, estimated_hours),
            remaining_hours = COALESCE((p_payload->>'remaining_hours')::DOUBLE PRECISION, remaining_hours),
            actual_hours = COALESCE((p_payload->>'actual_hours')::DOUBLE PRECISION, actual_hours),
            due_date = COALESCE(NULLIF(p_payload->>'due_date','')::TIMESTAMPTZ, due_date),
            updated_at = NOW()
        WHERE id = v_id AND deleted_at IS NULL;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

-- 3. Calendar write & summary SPs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_create_calendar(p_payload JSONB, p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_id UUID := gen_random_uuid();
BEGIN
    INSERT INTO public.platform_calendars (id, name, description, color, type, visibility, owner_id)
    VALUES (
        v_id,
        COALESCE(NULLIF(p_payload->>'name',''), 'Custom Calendar'),
        p_payload->>'description',
        COALESCE(NULLIF(p_payload->>'color',''), '#10B981'),
        COALESCE(NULLIF(p_payload->>'type',''), 'custom'),
        COALESCE(NULLIF(p_payload->>'visibility',''), 'shared'),
        p_user_id
    );
    RETURN jsonb_build_object('success', TRUE, 'id', v_id, 'data', jsonb_build_object('id', v_id, 'name', COALESCE(p_payload->>'name','Custom Calendar'), 'color', COALESCE(p_payload->>'color','#10B981')));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_upsert_schedule(p_schedule_id UUID DEFAULT NULL, p_payload JSONB DEFAULT '{}'::jsonb, p_user_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := p_schedule_id;
    v_def_cal UUID;
    v_raw_type TEXT := LOWER(TRIM(COALESCE(p_payload->>'schedule_type', '')));
    v_raw_status TEXT := LOWER(TRIM(COALESCE(p_payload->>'status', '')));
    v_type TEXT;
    v_status TEXT;
BEGIN
    SELECT id INTO v_def_cal FROM public.platform_calendars WHERE is_default = TRUE LIMIT 1;
    v_type := CASE v_raw_type
        WHEN 'meeting' THEN 'meeting'
        WHEN 'maintenance' THEN 'maintenance'
        WHEN 'onboarding' THEN 'onboarding'
        WHEN 'compliance' THEN 'compliance'
        WHEN 'release' THEN 'release'
        ELSE 'operations'
    END;
    v_status := CASE v_raw_status
        WHEN 'in_progress' THEN 'in_progress'
        WHEN 'active' THEN 'in_progress'
        WHEN 'completed' THEN 'completed'
        WHEN 'done' THEN 'completed'
        WHEN 'cancelled' THEN 'cancelled'
        ELSE 'scheduled'
    END;
    IF v_id IS NULL THEN
        v_id := gen_random_uuid();
        INSERT INTO public.platform_calendar_events (
            id, calendar_id, title, description, event_type, category, priority, visibility, status,
            start_at, end_at, all_day, location, meeting_url, color_hex, organizer_id
        ) VALUES (
            v_id,
            COALESCE(NULLIF(p_payload->>'calendar_id','')::UUID, v_def_cal),
            COALESCE(NULLIF(p_payload->>'title',''), 'Platform Schedule'),
            p_payload->>'description',
            v_type,
            COALESCE(NULLIF(p_payload->>'category',''), 'Operations'),
            COALESCE(NULLIF(p_payload->>'priority',''), 'normal'),
            COALESCE(NULLIF(p_payload->>'visibility',''), 'shared'),
            v_status,
            COALESCE(NULLIF(p_payload->>'start_time','')::TIMESTAMPTZ, NOW()),
            COALESCE(NULLIF(p_payload->>'end_time','')::TIMESTAMPTZ, NOW() + INTERVAL '1 hour'),
            COALESCE((p_payload->>'is_all_day')::BOOLEAN, FALSE),
            p_payload->>'location_name',
            p_payload->>'virtual_meeting_url',
            COALESCE(NULLIF(p_payload->>'color',''), '#10B981'),
            p_user_id
        );
    ELSE
        UPDATE public.platform_calendar_events SET
            calendar_id = COALESCE(NULLIF(p_payload->>'calendar_id','')::UUID, calendar_id),
            title = COALESCE(NULLIF(p_payload->>'title',''), title),
            description = COALESCE(p_payload->>'description', description),
            event_type = CASE WHEN v_raw_type <> '' THEN v_type ELSE event_type END,
            category = COALESCE(NULLIF(p_payload->>'category',''), category),
            priority = COALESCE(NULLIF(p_payload->>'priority',''), priority),
            status = CASE WHEN v_raw_status <> '' THEN v_status ELSE status END,
            start_at = COALESCE(NULLIF(p_payload->>'start_time','')::TIMESTAMPTZ, start_at),
            end_at = COALESCE(NULLIF(p_payload->>'end_time','')::TIMESTAMPTZ, end_at),
            all_day = COALESCE((p_payload->>'is_all_day')::BOOLEAN, all_day),
            location = COALESCE(p_payload->>'location_name', location),
            meeting_url = COALESCE(p_payload->>'virtual_meeting_url', meeting_url),
            color_hex = COALESCE(NULLIF(p_payload->>'color',''), color_hex),
            updated_at = NOW()
        WHERE id = v_id AND deleted_at IS NULL;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_summary()
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_tot INT := 0; v_today INT := 0; v_up INT := 0;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE start_at::date = CURRENT_DATE),
        COUNT(*) FILTER (WHERE start_at > NOW() AND status <> 'cancelled')
    INTO v_tot, v_today, v_up
    FROM public.platform_calendar_events WHERE deleted_at IS NULL;
    RETURN jsonb_build_object('total', v_tot, 'today', v_today, 'upcoming', v_up, 'conflicts', 0);
END;
$$;

-- 4. Messaging helper SPs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_users_search(p_query TEXT DEFAULT '', p_exclude_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', u.id, 'full_name', u.full_name, 'email', u.email, 'phone', u.phone,
        'avatar_url', u.avatar_url, 'role', 'platform_owner'
    ) ORDER BY u.full_name), '[]'::jsonb)
    INTO v_items
    FROM public.platform_users u
    WHERE u.status = 'active'
      AND (p_exclude_id IS NULL OR u.id <> p_exclude_id)
      AND (NULLIF(TRIM(p_query),'') IS NULL OR u.full_name ILIKE '%' || p_query || '%' OR u.email ILIKE '%' || p_query || '%');
    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_react(p_msg_id UUID, p_user_id UUID, p_emoji TEXT)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_r JSONB; v_arr JSONB;
BEGIN
    SELECT COALESCE(reactions, '{}'::jsonb) INTO v_r FROM public.platform_messages WHERE id = p_msg_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE); END IF;
    v_arr := COALESCE(v_r->p_emoji, '[]'::jsonb);
    IF NOT (v_arr @> to_jsonb(p_user_id::text)) THEN
        v_arr := v_arr || jsonb_build_array(p_user_id::text);
    END IF;
    v_r := jsonb_set(v_r, ARRAY[p_emoji], v_arr, TRUE);
    UPDATE public.platform_messages SET reactions = v_r WHERE id = p_msg_id;
    RETURN jsonb_build_object('success', TRUE, 'reactions', v_r);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_pin(p_msg_id UUID, p_pinned BOOLEAN DEFAULT TRUE)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.platform_messages SET is_pinned = COALESCE(p_pinned, NOT is_pinned) WHERE id = p_msg_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_msg_delete(p_msg_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.platform_messages SET deleted_at = NOW() WHERE id = p_msg_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- 5. AI Chat helper SPs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_ai_patch(p_conv_id UUID, p_user_id UUID, p_payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.platform_ai_conversations SET
        title = COALESCE(NULLIF(p_payload->>'title',''), title),
        is_pinned = COALESCE((p_payload->>'is_pinned')::BOOLEAN, is_pinned),
        is_archived = COALESCE((p_payload->>'is_archived')::BOOLEAN, is_archived),
        updated_at = NOW()
    WHERE id = p_conv_id AND platform_user_id = p_user_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_ai_feedback(p_msg_id UUID, p_rating INT)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.platform_ai_messages SET feedback_rating = p_rating WHERE id = p_msg_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

-- 6. Announcements stats & Vault versions SPs
CREATE OR REPLACE FUNCTION public.fn_platform_compat_announcements_stats()
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_tot INT := 0; v_pub INT := 0; v_dft INT := 0; v_sch INT := 0;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE LOWER(status) = 'published'),
        COUNT(*) FILTER (WHERE LOWER(status) = 'draft'),
        COUNT(*) FILTER (WHERE LOWER(status) = 'scheduled')
    INTO v_tot, v_pub, v_dft, v_sch
    FROM public.platform_announcements;
    RETURN jsonb_build_object(
        'total', v_tot, 'published', v_pub, 'scheduled', v_sch, 'draft', v_dft, 'expired', 0,
        'audience_breakdown', jsonb_build_object('All', v_tot)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_vault_versions(p_secret_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE v_items JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', vv.id, 'secret_id', vv.secret_id, 'version', vv.version,
        'masked_preview', vv.masked_preview, 'created_at', vv.created_at
    ) ORDER BY vv.version DESC), '[]'::jsonb)
    INTO v_items FROM public.platform_vault_versions vv WHERE vv.secret_id = p_secret_id;
    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_save_ai_turn(
    p_conversation_id UUID,
    p_user_id UUID,
    p_title TEXT,
    p_user_msg TEXT,
    p_assistant_msg TEXT,
    p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_cid UUID := COALESCE(p_conversation_id, gen_random_uuid());
BEGIN
    IF EXISTS (SELECT 1 FROM public.platform_ai_conversations WHERE id = v_cid AND platform_user_id <> p_user_id) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Conversation not found');
    END IF;

    INSERT INTO public.platform_ai_conversations (id, platform_user_id, title, last_message)
    VALUES (
        v_cid,
        p_user_id,
        COALESCE(NULLIF(TRIM(p_title), ''), LEFT(TRIM(p_user_msg), 60)),
        LEFT(TRIM(COALESCE(p_assistant_msg, '')), 240)
    )
    ON CONFLICT (id) DO UPDATE SET
        last_message = EXCLUDED.last_message,
        updated_at = NOW();

    INSERT INTO public.platform_ai_messages (conversation_id, role, content)
    VALUES (v_cid, 'user', TRIM(p_user_msg));

    INSERT INTO public.platform_ai_messages (conversation_id, role, content, metadata)
    VALUES (v_cid, 'assistant', p_assistant_msg, COALESCE(p_metadata, '{}'::jsonb));

    RETURN jsonb_build_object('success', TRUE, 'conversation_id', v_cid);
END;
$$;

COMMIT;
