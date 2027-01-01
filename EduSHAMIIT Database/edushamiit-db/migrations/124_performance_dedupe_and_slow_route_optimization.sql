-- Migration 124: Event-Driven Notification Push Trigger, Dedupe Tracking, Slow Route & Gateway SP Optimization, and FK 500 Fixes

-- 1. Partial & covering indexes for high-frequency endpoints
CREATE INDEX IF NOT EXISTS idx_notifications_dedupe_lookup
    ON public.notifications (user_id, dedupe_key, created_at DESC)
    WHERE dedupe_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_user_documents_active_id
    ON public.user_documents (id, institute_id)
    WHERE COALESCE(is_deleted, FALSE) = FALSE;

CREATE INDEX IF NOT EXISTS idx_document_shares_doc_token
    ON public.document_shares (document_id, access_token);

DO $$
BEGIN
    IF to_regclass('public.platform_work_items') IS NOT NULL THEN
        EXECUTE 'CREATE INDEX IF NOT EXISTS idx_platform_work_items_active_board_sprint ON public.platform_work_items (board_id, sprint_id, updated_at DESC) WHERE deleted_at IS NULL';
    END IF;
END $$;

-- 2. Tracked notification emitter: distinguishes newly inserted notifications (was_created=TRUE)
-- from dedupe-updated existing rows (was_created=FALSE) so ReminderWorker never spams WS pulls.
CREATE OR REPLACE FUNCTION public.fn_emit_notification_tracked(
    p_institute_id uuid,
    p_user_id uuid,
    p_title text,
    p_message text,
    p_type text,
    p_category text DEFAULT 'General'::text,
    p_priority text DEFAULT 'normal'::text,
    p_reference_id uuid DEFAULT NULL::uuid,
    p_reference_type text DEFAULT NULL::text,
    p_action_url text DEFAULT NULL::text,
    p_portal_scope text DEFAULT 'all'::text,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_actor_name text DEFAULT NULL::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_metadata jsonb DEFAULT '{}'::jsonb,
    p_dedupe_key text DEFAULT NULL::text
)
RETURNS TABLE(notification_id uuid, was_created boolean)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_existing_id UUID;
    v_new_id UUID;
    v_body TEXT := COALESCE(NULLIF(BTRIM(p_message), ''), NULLIF(BTRIM(p_title), ''), 'Notification');
    v_meta JSONB := COALESCE(p_metadata, '{}'::jsonb);
    v_is_sre BOOLEAN := COALESCE(p_dedupe_key, '') LIKE 'rem:sre:%';
BEGIN
    IF NULLIF(BTRIM(COALESCE(p_title, '')), '') IS NULL THEN
        RETURN;
    END IF;

    IF COALESCE(current_setting('app.is_testing', true), '0') = '1' THEN
        v_meta := v_meta || '{"_e2e_test": true}'::jsonb;
    END IF;

    IF p_dedupe_key IS NOT NULL AND p_user_id IS NOT NULL THEN
        IF v_is_sre THEN
            SELECT id INTO v_existing_id
            FROM public.notifications
            WHERE user_id = p_user_id
              AND dedupe_key = p_dedupe_key
              AND created_at > NOW() - INTERVAL '60 minutes'
            ORDER BY created_at DESC
            LIMIT 1;
        ELSE
            SELECT id INTO v_existing_id
            FROM public.notifications
            WHERE user_id = p_user_id
              AND dedupe_key = p_dedupe_key
              AND COALESCE(is_read, FALSE) = FALSE
              AND created_at > NOW() - INTERVAL '12 hours'
            ORDER BY created_at DESC
            LIMIT 1;
        END IF;

        IF v_existing_id IS NOT NULL THEN
            UPDATE public.notifications
            SET title = BTRIM(p_title),
                body = v_body,
                message = v_body,
                priority = COALESCE(NULLIF(BTRIM(p_priority), ''), priority),
                action_url = COALESCE(NULLIF(BTRIM(p_action_url), ''), action_url),
                metadata = COALESCE(metadata, '{}'::jsonb) || v_meta,
                updated_at = NOW()
            WHERE id = v_existing_id;
            RETURN QUERY SELECT v_existing_id, FALSE;
            RETURN;
        END IF;
    END IF;

    v_new_id := gen_random_uuid();
    INSERT INTO public.notifications (
        id, institute_id, user_id, title, body, message, type, category,
        priority, reference_id, reference_type, action_url, portal_scope,
        actor_id, actor_name, partner_id, metadata, dedupe_key, is_read, status, created_at
    ) VALUES (
        v_new_id,
        p_institute_id,
        p_user_id,
        BTRIM(p_title),
        v_body,
        v_body,
        COALESCE(NULLIF(BTRIM(p_type), ''), 'general'),
        COALESCE(NULLIF(BTRIM(p_category), ''), 'General'),
        COALESCE(NULLIF(BTRIM(p_priority), ''), 'normal'),
        p_reference_id,
        p_reference_type,
        p_action_url,
        COALESCE(NULLIF(BTRIM(p_portal_scope), ''), 'all'),
        p_actor_id,
        p_actor_name,
        p_partner_id,
        v_meta,
        p_dedupe_key,
        FALSE,
        'Unread',
        NOW()
    );

    RETURN QUERY SELECT v_new_id, TRUE;
END;
$function$;

-- 3. True DB Event-Queue Publisher: emit pg_notify ONLY on actual INSERT into public.notifications
CREATE OR REPLACE FUNCTION public.fn_notify_notification_insert_trigger()
RETURNS trigger
LANGUAGE plpgsql
AS $function$
DECLARE
    v_payload JSONB;
BEGIN
    v_payload := jsonb_build_object(
        'id', NEW.id::text,
        'institute_id', NEW.institute_id::text,
        'user_id', NEW.user_id::text,
        'partner_id', NEW.partner_id::text,
        'title', LEFT(COALESCE(NEW.title, ''), 240),
        'message', LEFT(COALESCE(NEW.message, NEW.body, ''), 500),
        'notif_type', COALESCE(NEW.type, 'general'),
        'category', COALESCE(NEW.category, 'General'),
        'priority', COALESCE(NEW.priority, 'normal'),
        'reference_id', NEW.reference_id::text,
        'reference_type', NEW.reference_type,
        'action_url', NEW.action_url,
        'portal_scope', COALESCE(NEW.portal_scope, 'all'),
        'is_read', COALESCE(NEW.is_read, FALSE),
        'status', COALESCE(NEW.status, 'Unread'),
        'created_at', NEW.created_at
    );
    PERFORM pg_notify('notification_created', v_payload::text);
    RETURN NEW;
EXCEPTION WHEN OTHERS THEN
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_notifications_pg_notify ON public.notifications;
CREATE TRIGGER trg_notifications_pg_notify
    AFTER INSERT ON public.notifications
    FOR EACH ROW
    EXECUTE FUNCTION public.fn_notify_notification_insert_trigger();

-- 4. Prevent FK 500 crashes when Platform / Master staff invoke Live Chat config SPs
DROP FUNCTION IF EXISTS public.fn_lc_admin_save_config_draft(uuid, uuid, jsonb);
DROP FUNCTION IF EXISTS public.fn_lc_admin_publish_config(uuid, uuid, text);

CREATE OR REPLACE FUNCTION public.fn_lc_admin_save_config_draft(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_draft_config jsonb DEFAULT '{}'::jsonb,
    p_partner_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_draft JSONB;
    v_pub JSONB;
    v_actor_profile UUID;
BEGIN
    SELECT id INTO v_actor_profile FROM public.profiles WHERE id = p_actor_id LIMIT 1;

    IF p_institute_id IS NOT NULL THEN
        INSERT INTO public.live_chat_configs (institute_id, partner_id, draft_config, updated_by)
        VALUES (p_institute_id, p_partner_id, p_draft_config, v_actor_profile)
        ON CONFLICT (institute_id) DO UPDATE SET
            draft_config = EXCLUDED.draft_config,
            updated_by = COALESCE(v_actor_profile, public.live_chat_configs.updated_by),
            updated_at = NOW()
        RETURNING draft_config, published_config INTO v_draft, v_pub;
    ELSIF p_partner_id IS NOT NULL THEN
        INSERT INTO public.live_chat_configs (institute_id, partner_id, draft_config, updated_by)
        VALUES (NULL, p_partner_id, p_draft_config, v_actor_profile)
        ON CONFLICT (partner_id) WHERE (partner_id IS NOT NULL AND institute_id IS NULL) DO UPDATE SET
            draft_config = EXCLUDED.draft_config,
            updated_by = COALESCE(v_actor_profile, public.live_chat_configs.updated_by),
            updated_at = NOW()
        RETURNING draft_config, published_config INTO v_draft, v_pub;
    ELSE
        RETURN jsonb_build_object('success', FALSE, 'error', 'Tenant scope required');
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'draft_config', COALESCE(v_draft, '{}'::jsonb),
        'has_unpublished_changes', (COALESCE(v_draft, '{}'::jsonb) IS DISTINCT FROM COALESCE(v_pub, '{}'::jsonb))
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_lc_admin_publish_config(
    p_institute_id uuid DEFAULT NULL::uuid,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_actor_name text DEFAULT 'Admin'::text,
    p_partner_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
AS $function$
DECLARE
    v_pub JSONB := '{}'::jsonb;
    v_actor_profile UUID;
BEGIN
    SELECT id INTO v_actor_profile FROM public.profiles WHERE id = p_actor_id LIMIT 1;

    UPDATE public.live_chat_configs
    SET published_config = draft_config,
        prompt_history = COALESCE(prompt_history, '[]'::jsonb) || jsonb_build_array(
            jsonb_build_object(
                'published_at', NOW(),
                'published_by', COALESCE(NULLIF(TRIM(p_actor_name), ''), 'Admin'),
                'system_prompt', draft_config->'ai'->>'system_prompt'
            )
        ),
        published_at = NOW(),
        published_by = COALESCE(v_actor_profile, public.live_chat_configs.published_by),
        updated_at = NOW()
    WHERE (
        (p_institute_id IS NOT NULL AND institute_id = p_institute_id)
        OR (p_institute_id IS NULL AND p_partner_id IS NOT NULL AND partner_id = p_partner_id AND institute_id IS NULL)
    )
    RETURNING published_config INTO v_pub;

    RETURN jsonb_build_object(
        'success', TRUE,
        'published_config', COALESCE(v_pub, '{}'::jsonb)
    );
END;
$function$;

-- 5. Single-pass Work Item Detail & Bootstrap SPs (if platform work tables exist)
DO $$
BEGIN
    IF to_regclass('public.platform_work_items') IS NOT NULL AND to_regproc('public.fn_platform_compat_work_boards()') IS NOT NULL THEN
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
                'labels', COALESCE(to_jsonb(w.tags), '[]'::jsonb),
                'created_at', w.created_at,
                'updated_at', w.updated_at
            ) INTO v_item
            FROM public.platform_work_items w
            LEFT JOIN public.platform_work_boards b ON b.id = w.board_id
            LEFT JOIN public.platform_work_teams t ON t.id = w.team_id
            LEFT JOIN public.platform_work_items pw ON pw.id = w.parent_id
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
            RETURN v_item || jsonb_build_object(
                'comments', v_comments, 'checklists', v_checklists, 'attachments', v_attachments,
                'attachments_count', CASE WHEN jsonb_typeof(v_attachments) = 'array' THEN jsonb_array_length(v_attachments) ELSE 0 END,
                'activity', '[]'::jsonb, 'activity_logs', '[]'::jsonb, 'children', '[]'::jsonb, 'dependencies', '[]'::jsonb
            );
        END;
        $body$;
        $fn$;
    END IF;
END $$;

NOTIFY pgrst, 'reload schema';
