-- Migration 028: Partner Control Plane Parity & Work Item Fixes (Vault, Work Management, Calendar/LiveKit, Documents URLs, Grants)
-- Idempotent migration safe for repeated execution.

-- 1. Helper: safe UUID cast that never throws 22P02 on sentinel strings like 's8', 'b1', 'all', 'default'
CREATE OR REPLACE FUNCTION public.fn_safe_uuid(p_val TEXT) RETURNS UUID
LANGUAGE plpgsql IMMUTABLE
AS $$
DECLARE
    v_clean TEXT := NULLIF(TRIM(COALESCE(p_val, '')), '');
BEGIN
    IF v_clean IS NULL THEN
        RETURN NULL;
    END IF;
    IF v_clean ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        RETURN v_clean::UUID;
    END IF;
    RETURN NULL;
END;
$$;

-- 2. Helper: resolve any user UUID (profiles.id / auth user_id / platform_users.id) to a valid platform_users.id
CREATE OR REPLACE FUNCTION public.fn_resolve_platform_user_id(p_user_id UUID) RETURNS UUID
LANGUAGE plpgsql STABLE
AS $$
DECLARE
    v_uid UUID;
    v_email TEXT;
BEGIN
    IF p_user_id IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT id INTO v_uid FROM public.platform_users WHERE id = p_user_id AND deleted_at IS NULL LIMIT 1;
    IF v_uid IS NOT NULL THEN
        RETURN v_uid;
    END IF;

    SELECT email INTO v_email FROM public.profiles WHERE id = p_user_id OR user_id = p_user_id::TEXT LIMIT 1;
    IF v_email IS NOT NULL THEN
        SELECT id INTO v_uid FROM public.platform_users WHERE LOWER(email) = LOWER(v_email) AND deleted_at IS NULL LIMIT 1;
        IF v_uid IS NOT NULL THEN
            RETURN v_uid;
        END IF;
    END IF;

    RETURN NULL;
END;
$$;

-- 3. Clean stale/corrupted Vault ciphertexts (key_id IS NULL or undecryptable) and harden get_all_decrypted_secrets()
DO $$
DECLARE
    v_rec RECORD;
    v_tmp TEXT;
BEGIN
    IF to_regclass('vault.secrets') IS NOT NULL THEN
        FOR v_rec IN SELECT id, key_id FROM vault.secrets LOOP
            IF v_rec.key_id IS NULL THEN
                DELETE FROM public.vault_secret_metadata WHERE secret_id = v_rec.id;
                DELETE FROM vault.secrets WHERE id = v_rec.id;
            ELSE
                BEGIN
                    SELECT decrypted_secret INTO v_tmp FROM vault.decrypted_secrets WHERE id = v_rec.id;
                EXCEPTION WHEN OTHERS THEN
                    DELETE FROM public.vault_secret_metadata WHERE secret_id = v_rec.id;
                    DELETE FROM vault.secrets WHERE id = v_rec.id;
                END;
            END IF;
        END LOOP;
    END IF;
END $$;

CREATE OR REPLACE FUNCTION public.get_all_decrypted_secrets()
RETURNS TABLE(secret_id uuid, name text, secret_key_name text, decrypted_value text, scope text, user_id uuid)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_rec RECORD;
    v_val TEXT;
BEGIN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
       AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RAISE EXCEPTION 'Forbidden: vault access is restricted to service_role' USING ERRCODE = '42501';
    END IF;

    IF to_regclass('vault.secrets') IS NOT NULL THEN
        FOR v_rec IN
            SELECT s.id, s.name, COALESCE(m.secret_key_name, s.name) AS key_name,
                   COALESCE(m.scope, 'global') AS scope, m.user_id
            FROM vault.secrets s
            LEFT JOIN public.vault_secret_metadata m ON s.id = m.secret_id
            WHERE s.key_id IS NOT NULL
        LOOP
            BEGIN
                SELECT ds.decrypted_secret INTO v_val FROM vault.decrypted_secrets ds WHERE ds.id = v_rec.id;
                IF v_val IS NOT NULL THEN
                    secret_id := v_rec.id;
                    name := v_rec.name;
                    secret_key_name := v_rec.key_name;
                    decrypted_value := v_val;
                    scope := v_rec.scope;
                    user_id := v_rec.user_id;
                    RETURN NEXT;
                END IF;
            EXCEPTION WHEN OTHERS THEN
                -- Skip corrupted ciphertext rows rather than breaking all Vault reads
                NULL;
            END;
        END LOOP;
    END IF;
END;
$$;

-- 4. Backfill broken internal Docker/local Kong URLs in document tables -> relative /storage/v1/... paths
UPDATE public.user_documents
SET file_url = regexp_replace(
    file_url,
    '^https?://(master-kong:8000|kong:8000|supabase-kong:8000|127\.0\.0\.1:8000|localhost:8000|master-kong:8443|kong:8443)',
    '',
    'i'
),
updated_at = NOW()
WHERE file_url ~* '^https?://(master-kong:8000|kong:8000|supabase-kong:8000|127\.0\.0\.1:8000|localhost:8000|master-kong:8443|kong:8443)';

DO $$
BEGIN
    IF to_regclass('public.document_versions') IS NOT NULL THEN
        UPDATE public.document_versions
        SET file_url = regexp_replace(
            file_url,
            '^https?://(master-kong:8000|kong:8000|supabase-kong:8000|127\.0\.0\.1:8000|localhost:8000|master-kong:8443|kong:8443)',
            '',
            'i'
        )
        WHERE file_url ~* '^https?://(master-kong:8000|kong:8000|supabase-kong:8000|127\.0\.0\.1:8000|localhost:8000|master-kong:8443|kong:8443)';
    END IF;
END $$;

-- 5. Work Management: Seed default boards, active sprint & teams if empty, add assignee_ids support, harden upsert & query
ALTER TABLE public.platform_work_items
    ADD COLUMN IF NOT EXISTS assignee_ids UUID[] NOT NULL DEFAULT '{}'::UUID[];

DO $$
DECLARE
    v_owner_id UUID;
    v_board_id UUID;
BEGIN
    SELECT id INTO v_owner_id
    FROM public.platform_users
    WHERE deleted_at IS NULL
    ORDER BY CASE WHEN LOWER(email) IN ('owner@shamiit.com', 'admin@shamiit.com', 'shamiitltd@gmail.com') THEN 0 ELSE 1 END, created_at ASC
    LIMIT 1;

    IF NOT EXISTS (SELECT 1 FROM public.platform_work_boards WHERE is_active = TRUE) THEN
        INSERT INTO public.platform_work_boards (id, name, code, description, board_type, is_active)
        VALUES
            ('31dacd93-15ee-4eed-8994-56973fd81245', 'Partner Operations & Delivery', 'PARTNER-OPS', 'Institute onboarding, custom domains, SLA & support workflows', 'SCRUM', TRUE),
            ('42eac901-26ff-4112-9a11-67084fe92356', 'Platform Engineering & Core', 'ENG-CORE', 'Core EduSHAMIIT integration, DNS & release rollouts', 'KANBAN', TRUE),
            ('53fbd012-3700-4223-ab22-78195af03467', 'Compliance & Account Success', 'SUCCESS-OPS', 'DPDP audits, billing follow-ups & institute enablement', 'KANBAN', TRUE)
        ON CONFLICT (code) DO UPDATE SET is_active = TRUE;
    END IF;

    SELECT id INTO v_board_id FROM public.platform_work_boards WHERE is_active = TRUE ORDER BY created_at ASC LIMIT 1;

    IF NOT EXISTS (SELECT 1 FROM public.platform_work_sprints) THEN
        INSERT INTO public.platform_work_sprints (id, board_id, name, goal, status, start_date, end_date, created_by)
        VALUES
            ('a1000000-0000-0000-0000-000000000001', v_board_id, 'Active Sprint — Partner Core', 'Deliver multi-tenant institute rollouts and onboarding stability', 'active', CURRENT_DATE - 3, CURRENT_DATE + 11, v_owner_id),
            ('a1000000-0000-0000-0000-000000000002', v_board_id, 'Next Sprint — Growth & Billing', 'Expand automated domain verification and billing workflows', 'planning', CURRENT_DATE + 12, CURRENT_DATE + 26, v_owner_id)
        ON CONFLICT (id) DO NOTHING;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.platform_work_teams WHERE is_active = TRUE) THEN
        INSERT INTO public.platform_work_teams (id, name, description, team_type, lead_id, is_active)
        VALUES
            ('b2000000-0000-0000-0000-000000000001', 'Partner Engineering', 'Domain routing, API integrations & release rollouts', 'ENGINEERING', v_owner_id, TRUE),
            ('b2000000-0000-0000-0000-000000000002', 'Institute Onboarding & Support', 'Tenant provisioning, SSL & L2/L3 escalation', 'OPERATIONS', v_owner_id, TRUE),
            ('b2000000-0000-0000-0000-000000000003', 'Success & Compliance Team', 'Institute enablement, billing & DPDP governance', 'CORPORATE', v_owner_id, TRUE)
        ON CONFLICT (name) DO UPDATE SET is_active = TRUE;
    END IF;
END $$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_upsert_item(
    p_item_id uuid DEFAULT NULL::uuid,
    p_payload jsonb DEFAULT '{}'::jsonb,
    p_actor_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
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
BEGIN
    SELECT id INTO v_default_board FROM public.platform_work_boards WHERE is_active = TRUE ORDER BY created_at ASC LIMIT 1;
    SELECT id INTO v_default_sprint FROM public.platform_work_sprints WHERE LOWER(status) = 'active' ORDER BY start_date DESC NULLS LAST LIMIT 1;

    -- Safely resolve board_id (ignore sentinel/non-UUID strings like 'b1')
    v_board_id := public.fn_safe_uuid(p_payload->>'board_id');
    IF v_board_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.platform_work_boards WHERE id = v_board_id) THEN
        v_board_id := NULL;
    END IF;
    IF p_item_id IS NULL THEN
        v_board_id := COALESCE(v_board_id, v_default_board);
    END IF;

    -- Safely resolve sprint_id (ignore sentinel/non-UUID strings like 's8', 'all')
    v_sprint_id := public.fn_safe_uuid(p_payload->>'sprint_id');
    IF v_sprint_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.platform_work_sprints WHERE id = v_sprint_id) THEN
        v_sprint_id := NULL;
    END IF;
    IF p_item_id IS NULL AND v_sprint_id IS NULL THEN
        v_sprint_id := v_default_sprint;
    END IF;

    -- Safely resolve team_id by UUID or team_name
    v_team_id := public.fn_safe_uuid(p_payload->>'team_id');
    IF v_team_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.platform_work_teams WHERE id = v_team_id) THEN
        v_team_id := NULL;
    END IF;
    IF v_team_id IS NULL AND v_team_name IS NOT NULL THEN
        SELECT id INTO v_team_id FROM public.platform_work_teams WHERE LOWER(name) = LOWER(v_team_name) LIMIT 1;
        IF v_team_id IS NULL THEN
            INSERT INTO public.platform_work_teams (id, name, description, team_type, is_active)
            VALUES (gen_random_uuid(), v_team_name, 'Auto-created team', 'OPERATIONS', TRUE)
            ON CONFLICT (name) DO UPDATE SET is_active = TRUE
            RETURNING id INTO v_team_id;
        END IF;
    END IF;

    -- Safely resolve parent_id
    v_parent_id := public.fn_safe_uuid(p_payload->>'parent_id');
    IF v_parent_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.platform_work_items WHERE id = v_parent_id) THEN
        v_parent_id := NULL;
    END IF;

    -- Resolve assignee_ids / assignee_id cleanly against platform_users
    IF jsonb_typeof(p_payload->'assignee_ids') = 'array' THEN
        FOR v_elem IN SELECT jsonb_array_elements_text(p_payload->'assignee_ids') LOOP
            v_resolved := public.fn_resolve_platform_user_id(public.fn_safe_uuid(v_elem));
            IF v_resolved IS NOT NULL AND NOT (v_resolved = ANY(v_assignee_ids)) THEN
                v_assignee_ids := array_append(v_assignee_ids, v_resolved);
            END IF;
        END LOOP;
    END IF;
    v_resolved := public.fn_resolve_platform_user_id(public.fn_safe_uuid(p_payload->>'assignee_id'));
    IF v_resolved IS NOT NULL AND NOT (v_resolved = ANY(v_assignee_ids)) THEN
        v_assignee_ids := array_prepend(v_resolved, v_assignee_ids);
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
            story_points, estimated_hours, remaining_hours, progress_percentage, start_date, due_date, tags
        ) VALUES (
            v_id, v_code,
            COALESCE(NULLIF(TRIM(p_payload->>'title'),''), 'Untitled Task'),
            COALESCE(p_payload->>'description',''),
            v_type,
            v_status,
            v_prio,
            COALESCE(NULLIF(TRIM(p_payload->>'category'),''), 'Infrastructure'),
            COALESCE(NULLIF(TRIM(p_payload->>'severity'),''), 'Medium'),
            v_board_id,
            v_sprint_id,
            v_team_id,
            v_parent_id,
            v_assignee_id,
            v_assignee_ids,
            v_actor_plat,
            GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'story_points'),''))::NUMERIC, 2)::INT),
            GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'estimated_hours'),''))::DOUBLE PRECISION, 0)),
            GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'remaining_hours'),''))::DOUBLE PRECISION, 0)),
            LEAST(100, GREATEST(0, COALESCE((NULLIF(TRIM(p_payload->>'progress_percentage'),''))::INT, 0))),
            NULLIF(TRIM(COALESCE(p_payload->>'start_date','')), '')::TIMESTAMPTZ,
            NULLIF(TRIM(COALESCE(p_payload->>'due_date','')), '')::TIMESTAMPTZ,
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
            parent_id = CASE WHEN p_payload ? 'parent_id' THEN v_parent_id ELSE parent_id END,
            assignee_id = CASE WHEN (p_payload ? 'assignee_id' OR p_payload ? 'assignee_ids') THEN v_assignee_id ELSE assignee_id END,
            assignee_ids = CASE WHEN (p_payload ? 'assignee_id' OR p_payload ? 'assignee_ids') THEN v_assignee_ids ELSE assignee_ids END,
            progress_percentage = COALESCE((NULLIF(TRIM(p_payload->>'progress_percentage'),''))::INT, progress_percentage),
            story_points = COALESCE((NULLIF(TRIM(p_payload->>'story_points'),''))::NUMERIC::INT, story_points),
            estimated_hours = COALESCE((NULLIF(TRIM(p_payload->>'estimated_hours'),''))::DOUBLE PRECISION, estimated_hours),
            remaining_hours = COALESCE((NULLIF(TRIM(p_payload->>'remaining_hours'),''))::DOUBLE PRECISION, remaining_hours),
            actual_hours = COALESCE((NULLIF(TRIM(p_payload->>'actual_hours'),''))::DOUBLE PRECISION, actual_hours),
            due_date = COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'due_date','')),'')::TIMESTAMPTZ, due_date),
            tags = CASE WHEN jsonb_typeof(p_payload->'labels') = 'array'
                THEN ARRAY(SELECT jsonb_array_elements_text(p_payload->'labels'))
                ELSE tags
            END,
            updated_at = NOW()
        WHERE id = v_id AND deleted_at IS NULL;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_items(
    p_board_id uuid DEFAULT NULL::uuid,
    p_sprint_id uuid DEFAULT NULL::uuid,
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_work_type text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_limit integer DEFAULT 100,
    p_offset integer DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_items JSONB;
    v_total INT := 0;
BEGIN
    SELECT COUNT(*) INTO v_total
    FROM public.platform_work_items w
    WHERE w.deleted_at IS NULL
      AND (p_board_id IS NULL OR w.board_id = p_board_id)
      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
      AND (NULLIF(TRIM(p_search), '') IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
      AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
      AND (NULLIF(TRIM(p_work_type), '') IS NULL OR LOWER(p_work_type) = 'all' OR LOWER(w.item_type) = LOWER(p_work_type))
      AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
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
        'start_date', w.start_date,
        'due_date', w.due_date,
        'is_overdue', (w.due_date IS NOT NULL AND w.due_date < NOW() AND UPPER(w.status) NOT IN ('DONE', 'COMPLETED')),
        'reporter_name', COALESCE(ur.full_name, 'Platform Owner'),
        'assignees', COALESCE(
            CASE
                WHEN COALESCE(array_length(w.assignee_ids, 1), 0) > 0 THEN (
                    SELECT jsonb_agg(jsonb_build_object('user_id', u2.id, 'full_name', COALESCE(u2.full_name, 'Staff'), 'email', u2.email, 'role', 'Platform Staff'))
                    FROM public.platform_users u2
                    WHERE u2.id = ANY(w.assignee_ids)
                )
                WHEN w.assignee_id IS NOT NULL THEN jsonb_build_array(jsonb_build_object('user_id', w.assignee_id, 'full_name', COALESCE(ua.full_name, 'Staff'), 'email', ua.email, 'role', 'Platform Staff'))
                ELSE '[]'::jsonb
            END,
            '[]'::jsonb
        ),
        'comments_count', (SELECT COUNT(*) FROM public.platform_work_comments c WHERE c.work_item_id = w.id),
        'checklist_total', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id),
        'checklist_completed', (SELECT COUNT(*) FROM public.platform_work_checklists ch WHERE ch.work_item_id = w.id AND ch.is_completed),
        'labels', COALESCE(to_jsonb(w.tags), '[]'::jsonb),
        'created_at', w.created_at,
        'updated_at', w.updated_at
    ) ORDER BY w.rank ASC, w.updated_at DESC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_work_items w
    LEFT JOIN public.platform_work_boards b ON b.id = w.board_id
    LEFT JOIN public.platform_work_teams t ON t.id = w.team_id
    LEFT JOIN public.platform_users ua ON ua.id = w.assignee_id
    LEFT JOIN public.platform_users ur ON ur.id = w.reporter_id
    WHERE w.deleted_at IS NULL
      AND (p_board_id IS NULL OR w.board_id = p_board_id)
      AND (p_sprint_id IS NULL OR w.sprint_id = p_sprint_id)
      AND (NULLIF(TRIM(p_search), '') IS NULL OR w.title ILIKE '%' || p_search || '%' OR w.item_code ILIKE '%' || p_search || '%')
      AND (NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(w.status) = LOWER(p_status))
      AND (NULLIF(TRIM(p_work_type), '') IS NULL OR LOWER(p_work_type) = 'all' OR LOWER(w.item_type) = LOWER(p_work_type))
      AND (NULLIF(TRIM(p_priority), '') IS NULL OR LOWER(p_priority) = 'all' OR LOWER(w.priority) = LOWER(p_priority))
    LIMIT p_limit OFFSET p_offset;

    RETURN jsonb_build_object('success', TRUE, 'items', v_items, 'total', v_total);
END;
$$;

-- 6. Operations Calendar: Persist meeting_provider & normalize organizer_id + meeting links
ALTER TABLE public.platform_calendar_events
    ADD COLUMN IF NOT EXISTS meeting_provider TEXT;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_list_schedules(
    p_start timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_end timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_calendar_ids uuid[] DEFAULT NULL::uuid[],
    p_search text DEFAULT NULL::text
) RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_default_cal UUID;
    v_items JSONB;
BEGIN
    SELECT id INTO v_default_cal FROM public.platform_calendars WHERE is_default = TRUE LIMIT 1;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', e.id,
        'institute_id', '',
        'calendar_id', COALESCE(e.calendar_id, v_default_cal),
        'title', e.title,
        'description', e.description,
        'schedule_type', COALESCE(e.event_type, 'Event'),
        'category', COALESCE(e.category, 'Operations'),
        'color', COALESCE(e.color_hex, '#10B981'),
        'priority', COALESCE(e.priority, 'normal'),
        'status', COALESCE(e.status, 'scheduled'),
        'start_time', e.start_at,
        'end_time', e.end_at,
        'start_time_utc', e.start_at,
        'end_time_utc', e.end_at,
        'is_all_day', COALESCE(e.all_day, FALSE),
        'timezone', 'Asia/Kolkata',
        'location_name', COALESCE(e.location, 'Virtual / HQ'),
        'virtual_meeting_url', e.meeting_url,
        'virtual_meeting_provider', COALESCE(
            e.meeting_provider,
            CASE
                WHEN COALESCE(e.meeting_url, '') ILIKE '%/meet/%' OR COALESCE(e.meeting_url, '') ILIKE '%edushamiit%' OR COALESCE(e.meeting_url, '') ILIKE '%shamiit.com/meet%' THEN 'edushamiit'
                WHEN COALESCE(e.meeting_url, '') ILIKE '%meet.google.com%' THEN 'google_meet'
                WHEN COALESCE(e.meeting_url, '') ILIKE '%zoom.us%' THEN 'zoom'
                WHEN COALESCE(e.meeting_url, '') ILIKE '%teams.microsoft.com%' THEN 'teams'
                WHEN COALESCE(e.meeting_url, '') <> '' THEN 'custom'
                ELSE NULL
            END
        ),
        'organizer_id', e.organizer_id,
        'organizer_name', COALESCE(pu.full_name, 'Platform Owner'),
        'created_by', e.organizer_id,
        'visibility', COALESCE(e.visibility, 'shared')
    ) ORDER BY e.start_at ASC), '[]'::jsonb)
    INTO v_items
    FROM public.platform_calendar_events e
    LEFT JOIN public.platform_users pu ON pu.id = e.organizer_id
    WHERE e.deleted_at IS NULL
      AND (p_start IS NULL OR e.end_at >= p_start)
      AND (p_end IS NULL OR e.start_at <= p_end)
      AND (p_calendar_ids IS NULL OR COALESCE(e.calendar_id, v_default_cal) = ANY(p_calendar_ids))
      AND (NULLIF(TRIM(p_search), '') IS NULL OR e.title ILIKE '%' || p_search || '%' OR COALESCE(e.description,'') ILIKE '%' || p_search || '%');

    RETURN v_items;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_cal_upsert_schedule(
    p_schedule_id uuid DEFAULT NULL::uuid,
    p_payload jsonb DEFAULT '{}'::jsonb,
    p_user_id uuid DEFAULT NULL::uuid
) RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := p_schedule_id;
    v_def_cal UUID;
    v_tz TEXT := COALESCE(NULLIF(TRIM(p_payload->>'timezone'), ''), 'Asia/Kolkata');
    v_raw_type TEXT := LOWER(TRIM(COALESCE(p_payload->>'schedule_type', '')));
    v_raw_status TEXT := LOWER(TRIM(COALESCE(p_payload->>'status', '')));
    v_type TEXT;
    v_status TEXT;
    v_start TIMESTAMPTZ;
    v_end TIMESTAMPTZ;
    v_cal_id UUID := public.fn_safe_uuid(p_payload->>'calendar_id');
    v_org_id UUID := public.fn_resolve_platform_user_id(p_user_id);
    v_provider TEXT := NULLIF(TRIM(COALESCE(p_payload->>'virtual_meeting_provider', '')), '');
BEGIN
    SELECT id INTO v_def_cal FROM public.platform_calendars WHERE is_default = TRUE LIMIT 1;
    IF v_cal_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.platform_calendars WHERE id = v_cal_id) THEN
        v_cal_id := v_def_cal;
    END IF;

    v_type := CASE v_raw_type
        WHEN 'meeting' THEN 'meeting'
        WHEN 'live_meeting' THEN 'meeting'
        WHEN 'live_class' THEN 'meeting'
        WHEN 'class' THEN 'meeting'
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

    IF NULLIF(TRIM(p_payload->>'start_time'), '') IS NOT NULL THEN
        v_start := public.parse_tz_timestamp(p_payload->>'start_time', v_tz);
    END IF;
    IF NULLIF(TRIM(p_payload->>'end_time'), '') IS NOT NULL THEN
        v_end := public.parse_tz_timestamp(p_payload->>'end_time', v_tz);
    END IF;

    IF v_id IS NULL THEN
        v_id := gen_random_uuid();
        v_start := COALESCE(v_start, NOW());
        v_end := COALESCE(v_end, v_start + INTERVAL '1 hour');
        INSERT INTO public.platform_calendar_events (
            id, calendar_id, title, description, event_type, category, priority, visibility, status,
            start_at, end_at, all_day, location, meeting_url, meeting_provider, color_hex, organizer_id
        ) VALUES (
            v_id,
            COALESCE(v_cal_id, v_def_cal),
            COALESCE(NULLIF(TRIM(p_payload->>'title'),''), 'Platform Schedule'),
            p_payload->>'description',
            v_type,
            COALESCE(NULLIF(TRIM(p_payload->>'category'),''), 'Operations'),
            COALESCE(NULLIF(TRIM(p_payload->>'priority'),''), 'normal'),
            COALESCE(NULLIF(TRIM(p_payload->>'visibility'),''), 'shared'),
            v_status,
            v_start,
            v_end,
            COALESCE((p_payload->>'is_all_day')::BOOLEAN, FALSE),
            p_payload->>'location_name',
            NULLIF(TRIM(COALESCE(p_payload->>'virtual_meeting_url','')), ''),
            COALESCE(v_provider, CASE WHEN COALESCE(p_payload->>'virtual_meeting_url','') ILIKE '%/meet/%' THEN 'edushamiit' ELSE NULL END),
            COALESCE(NULLIF(TRIM(p_payload->>'color'),''), '#10B981'),
            v_org_id
        );
    ELSE
        UPDATE public.platform_calendar_events SET
            calendar_id = COALESCE(v_cal_id, calendar_id),
            title = COALESCE(NULLIF(TRIM(p_payload->>'title'),''), title),
            description = COALESCE(p_payload->>'description', description),
            event_type = CASE WHEN v_raw_type <> '' THEN v_type ELSE event_type END,
            category = COALESCE(NULLIF(TRIM(p_payload->>'category'),''), category),
            priority = COALESCE(NULLIF(TRIM(p_payload->>'priority'),''), priority),
            status = CASE WHEN v_raw_status <> '' THEN v_status ELSE status END,
            start_at = COALESCE(v_start, start_at),
            end_at = COALESCE(v_end, end_at),
            all_day = COALESCE((p_payload->>'is_all_day')::BOOLEAN, all_day),
            location = COALESCE(p_payload->>'location_name', location),
            meeting_url = COALESCE(NULLIF(TRIM(COALESCE(p_payload->>'virtual_meeting_url','')), ''), meeting_url),
            meeting_provider = COALESCE(v_provider, meeting_provider),
            color_hex = COALESCE(NULLIF(TRIM(p_payload->>'color'),''), color_hex),
            organizer_id = COALESCE(organizer_id, v_org_id),
            updated_at = NOW()
        WHERE id = v_id AND deleted_at IS NULL;
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$$;

-- 7. Ensure clean runtime privileges for service_role / postgres / authenticated across public objects
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO service_role;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public TO service_role;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_safe_uuid(TEXT) TO postgres, service_role, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_resolve_platform_user_id(UUID) TO postgres, service_role, authenticated;
