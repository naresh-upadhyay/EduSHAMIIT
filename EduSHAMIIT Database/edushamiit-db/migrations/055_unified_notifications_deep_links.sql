-- Migration 055: Unified Notifications, Deep-Link Routing, Read Receipts & Comprehensive Workflow Triggers
-- Applies to EduSHAMIIT DB (idempotent & strictly additive).
BEGIN;

-- 1. Relax strict profiles-only FK on notifications so both institute users (profiles) AND partner/platform users (platform_users) receive real-time inbox notifications cleanly.
ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_user_id_fkey;
ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_created_by_fkey;
ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_updated_by_fkey;

ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS action_url TEXT;
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS metadata JSONB NOT NULL DEFAULT '{}'::jsonb;
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS actor_id UUID;
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS actor_name TEXT;
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS read_at TIMESTAMPTZ;
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS partner_id UUID;
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS portal_scope TEXT NOT NULL DEFAULT 'all';
ALTER TABLE public.notifications ADD COLUMN IF NOT EXISTS dedupe_key TEXT;

ALTER TABLE public.platform_notifications ADD COLUMN IF NOT EXISTS action_url TEXT;
ALTER TABLE public.platform_notifications ADD COLUMN IF NOT EXISTS metadata JSONB NOT NULL DEFAULT '{}'::jsonb;

-- Per-user read/dismissal tracking for institute/platform broadcast notifications (user_id IS NULL)
CREATE TABLE IF NOT EXISTS public.notification_read_receipts (
    notification_id UUID NOT NULL REFERENCES public.notifications(id) ON DELETE CASCADE,
    user_id UUID NOT NULL,
    is_read BOOLEAN NOT NULL DEFAULT TRUE,
    is_dismissed BOOLEAN NOT NULL DEFAULT FALSE,
    status VARCHAR(50) NOT NULL DEFAULT 'Resolved',
    read_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (notification_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_notif_receipts_user
    ON public.notification_read_receipts (user_id, is_read, is_dismissed);

CREATE INDEX IF NOT EXISTS idx_notifications_user_unread_v2
    ON public.notifications (user_id, created_at DESC)
    WHERE COALESCE(is_read, FALSE) = FALSE;

CREATE INDEX IF NOT EXISTS idx_notifications_portal_created
    ON public.notifications (portal_scope, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_notifications_partner_created
    ON public.notifications (partner_id, created_at DESC)
    WHERE partner_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_notifications_dedupe_lookup
    ON public.notifications (user_id, dedupe_key, created_at DESC)
    WHERE dedupe_key IS NOT NULL;

-- 2. Canonical Action URL Resolver
CREATE OR REPLACE FUNCTION public.fn_resolve_notification_action_url(
    p_reference_type TEXT,
    p_reference_id UUID DEFAULT NULL,
    p_type TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_portal_scope TEXT DEFAULT 'all',
    p_metadata JSONB DEFAULT '{}'::jsonb
) RETURNS TEXT
LANGUAGE plpgsql STABLE
AS $$
DECLARE
    v_ref_type TEXT := LOWER(TRIM(COALESCE(p_reference_type, '')));
    v_type TEXT := LOWER(TRIM(COALESCE(p_type, '')));
    v_cat TEXT := LOWER(TRIM(COALESCE(p_category, '')));
    v_scope TEXT := LOWER(TRIM(COALESCE(p_portal_scope, 'all')));
    v_ref TEXT := COALESCE(p_reference_id::text, NULLIF(TRIM(COALESCE(p_metadata->>'entity_id', '')), ''));
    v_tab TEXT := NULLIF(TRIM(COALESCE(p_metadata->>'tab', '')), '');
BEGIN
    IF NULLIF(TRIM(COALESCE(p_metadata->>'action_url', '')), '') IS NOT NULL THEN
        RETURN p_metadata->>'action_url';
    END IF;

    IF v_scope = 'platform' THEN
        IF v_ref_type IN ('platform_work_item', 'platform_work_comment', 'work_item') OR v_type IN ('work_assigned', 'work_updated', 'work_comment', 'work_approval') THEN
            RETURN '/platform/work/board' || CASE WHEN v_ref IS NOT NULL THEN '?item_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_calendar_event', 'platform_calendar_rsvp', 'schedule', 'calendar_event') OR v_type IN ('calendar_schedule', 'calendar_invite', 'calendar_rsvp') THEN
            RETURN '/platform/calendar' || CASE WHEN v_ref IS NOT NULL THEN '?event_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_message_thread', 'platform_message', 'message') OR v_type IN ('platform_message', 'message', 'direct_message') THEN
            RETURN '/platform/messages' || CASE WHEN v_ref IS NOT NULL THEN '?chat_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('it_support_ticket', 'ticket', 'support_ticket') OR v_type IN ('ticket', 'support_ticket') THEN
            RETURN '/platform/tickets' || CASE WHEN v_ref IS NOT NULL THEN '?ticket_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('support_session', 'support_access_approval') THEN
            RETURN '/platform/support-sessions' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('institute', 'partner') THEN
            RETURN '/platform/institutes' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_announcement', 'announcement') OR v_cat = 'announcement' THEN
            RETURN '/platform/announcements';
        END IF;
        RETURN '/platform/notifications';
    END IF;

    IF v_scope IN ('student', 'parent') THEN
        IF v_ref_type IN ('transport', 'route', 'trip', 'stop', 'vehicle_live_alert') OR v_cat IN ('transport', 'trip_updates', 'delays', 'route_changes', 'emergency') OR v_type IN ('transport', 'trip_updates', 'bus_stoppage') THEN
            RETURN '/student/transport' || CASE WHEN v_ref IS NOT NULL THEN '?trip_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('student_fee_invoice', 'payment_intent', 'fee') OR v_cat IN ('payments', 'fee') OR v_type IN ('fee_pending', 'fee_overdue', 'payment_received') THEN
            RETURN '/student/fees' || CASE WHEN v_ref IS NOT NULL THEN '?invoice_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('group_message', 'direct_message', 'message') OR v_type IN ('message', 'direct_message', 'group_message') THEN
            RETURN '/student/messaging' || CASE WHEN v_ref IS NOT NULL THEN '?chat_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('work_item', 'homework', 'assignment') OR v_type IN ('work_assigned', 'homework') THEN
            RETURN '/student/work' || CASE WHEN v_ref IS NOT NULL THEN '?item_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('exam', 'exam_result') OR v_type IN ('exam', 'exam_result', 'result_published') THEN
            RETURN CASE WHEN v_ref IS NOT NULL THEN '/student/exams/result/' || v_ref ELSE '/student/results' END;
        ELSIF v_ref_type IN ('leave_application', 'hostel_leave_outing_request') OR v_type IN ('leave_decision', 'hostel_outing') THEN
            RETURN '/student/leave-application' || CASE WHEN v_ref IS NOT NULL THEN '?id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('notice', 'announcement') OR v_cat IN ('announcement', 'notice') THEN
            RETURN '/student/notices' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('schedule', 'calendar_event') OR v_type IN ('calendar_schedule', 'calendar_invite') THEN
            RETURN '/student/calendar' || CASE WHEN v_ref IS NOT NULL THEN '?event_id=' || v_ref ELSE '' END;
        END IF;
        RETURN '/student/alerts-notifications';
    END IF;

    -- Institute Admin / Staff routes
    IF v_ref_type IN ('group_message', 'direct_message', 'message') OR v_type IN ('message', 'direct_message', 'group_message') THEN
        RETURN '/admin/messaging' || CASE WHEN v_ref IS NOT NULL THEN '?chat_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('live_chat', 'live_chat_conversation') OR v_type = 'live_chat' THEN
        RETURN '/admin/live-chat' || CASE WHEN v_ref IS NOT NULL THEN '?conv_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('work_item', 'work_item_comment', 'work_approval', 'homework') OR v_type IN ('work_assigned', 'work_updated', 'work_comment', 'work_approval', 'homework') THEN
        RETURN '/admin/work' || CASE WHEN v_ref IS NOT NULL THEN '?item_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('schedule', 'calendar_event', 'schedule_participant') OR v_type IN ('calendar_schedule', 'calendar_invite', 'calendar_rsvp') THEN
        RETURN '/admin/calendar' || CASE WHEN v_ref IS NOT NULL THEN '?event_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('leave_application', 'leave') OR v_type IN ('leave_request', 'leave_decision') THEN
        RETURN '/admin/attendance?tab=1' || CASE WHEN v_ref IS NOT NULL THEN '&leave_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('document_approval', 'user_document') THEN
        RETURN '/admin/documents' || CASE WHEN v_ref IS NOT NULL THEN '?doc_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('hr_document', 'hr_policy', 'hr_acknowledgement') OR v_cat = 'hr' THEN
        RETURN '/admin/hr/policies' || CASE WHEN v_ref IS NOT NULL THEN '?policy_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('recruitment', 'candidate', 'interview', 'onboarding') THEN
        RETURN '/admin/hr/recruitment' || CASE WHEN v_ref IS NOT NULL THEN '?id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('space_booking', 'booking') THEN
        RETURN '/admin/space-booking' || CASE WHEN v_ref IS NOT NULL THEN '?booking_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('maintenance_request') THEN
        RETURN '/admin/maintenance' || CASE WHEN v_ref IS NOT NULL THEN '?request_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('hostel_leave_outing_request', 'hostel_complaint', 'hostel_refund') THEN
        RETURN '/admin/hostel' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab ELSE '' END;
    ELSIF v_ref_type IN ('library_request', 'book_loan') THEN
        RETURN '/admin/library';
    ELSIF v_ref_type IN ('transport', 'route', 'trip', 'vehicle_live_alert') OR v_cat IN ('transport', 'trip_updates', 'delays', 'route_changes') THEN
        RETURN '/admin/vehicle-dashboard' || CASE WHEN v_ref IS NOT NULL THEN '?trip_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('notice', 'announcement') OR v_cat IN ('announcement', 'notice') OR v_type IN ('announcement', 'notice', 'notice_approval') THEN
        RETURN '/admin/notices' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('student_fee_invoice', 'payment_intent', 'fee', 'voucher', 'budget') OR v_cat IN ('payments', 'finance') OR v_type IN ('fee_pending', 'fee_overdue', 'payment_received', 'payment_verification', 'voucher_approval') THEN
        RETURN '/admin/payments' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab ELSE '' END || CASE WHEN v_ref IS NOT NULL THEN (CASE WHEN v_tab IS NOT NULL THEN '&id=' ELSE '?id=' END) || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('exam', 'exam_result') THEN
        RETURN '/admin/results-assessment' || CASE WHEN v_ref IS NOT NULL THEN '?examId=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('it_support_ticket', 'ticket') OR v_type IN ('ticket', 'support_ticket') THEN
        RETURN '/admin/tickets' || CASE WHEN v_ref IS NOT NULL THEN '?ticket_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('contact_query', 'website_enquiry') OR v_type IN ('contact_query', 'inquiry') THEN
        RETURN '/admin/parent-requests' || CASE WHEN v_ref IS NOT NULL THEN '?query_id=' || v_ref ELSE '' END;
    END IF;

    RETURN '/admin/alerts-notifications';
END;
$$;

-- 3. Auto-Enrichment Trigger on public.notifications (also derives partner_id strictly from institute/platform_user)
CREATE OR REPLACE FUNCTION public.fn_trg_enrich_notification()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
    NEW.body := COALESCE(NULLIF(BTRIM(NEW.body), ''), NULLIF(BTRIM(NEW.message), ''), NEW.title, 'Notification');
    NEW.message := COALESCE(NULLIF(BTRIM(NEW.message), ''), NULLIF(BTRIM(NEW.body), ''), NEW.title, 'Notification');
    IF NEW.metadata IS NULL THEN
        NEW.metadata := '{}'::jsonb;
    END IF;
    IF COALESCE(BTRIM(NEW.portal_scope), '') = '' THEN
        NEW.portal_scope := 'all';
    END IF;

    IF NEW.partner_id IS NULL AND NEW.institute_id IS NOT NULL THEN
        SELECT partner_id INTO NEW.partner_id FROM public.institutes WHERE id = NEW.institute_id LIMIT 1;
    END IF;

    IF NEW.user_id IS NOT NULL AND (NEW.portal_scope = 'all' OR NEW.partner_id IS NULL) THEN
        IF EXISTS (SELECT 1 FROM public.platform_users WHERE id = NEW.user_id)
           AND NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = NEW.user_id) THEN
            IF NEW.portal_scope = 'all' THEN
                NEW.portal_scope := 'platform';
            END IF;
            IF NEW.partner_id IS NULL THEN
                SELECT partner_id INTO NEW.partner_id FROM public.platform_users WHERE id = NEW.user_id LIMIT 1;
            END IF;
        END IF;
    END IF;

    IF NULLIF(BTRIM(COALESCE(NEW.action_url, '')), '') IS NULL THEN
        NEW.action_url := public.fn_resolve_notification_action_url(
            NEW.reference_type,
            NEW.reference_id,
            NEW.type,
            NEW.category,
            NEW.portal_scope,
            NEW.metadata
        );
    END IF;

    IF COALESCE(NEW.is_read, FALSE) = TRUE THEN
        NEW.read_at := COALESCE(NEW.read_at, NOW());
        IF COALESCE(NEW.status, 'New') IN ('New', 'Unread', '') THEN
            NEW.status := 'Resolved';
        END IF;
    ELSE
        IF COALESCE(NEW.status, '') = '' THEN
            NEW.status := 'New';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enrich_notification ON public.notifications;
CREATE TRIGGER trg_enrich_notification
    BEFORE INSERT OR UPDATE ON public.notifications
    FOR EACH ROW EXECUTE FUNCTION public.fn_trg_enrich_notification();

-- 4. Universal Single-Recipient Dedupe-Safe Notification Emitter
CREATE OR REPLACE FUNCTION public.fn_emit_notification(
    p_institute_id UUID,
    p_user_id UUID,
    p_title TEXT,
    p_message TEXT,
    p_type TEXT,
    p_category TEXT DEFAULT 'General',
    p_priority TEXT DEFAULT 'normal',
    p_reference_id UUID DEFAULT NULL,
    p_reference_type TEXT DEFAULT NULL,
    p_action_url TEXT DEFAULT NULL,
    p_portal_scope TEXT DEFAULT 'all',
    p_actor_id UUID DEFAULT NULL,
    p_actor_name TEXT DEFAULT NULL,
    p_partner_id UUID DEFAULT NULL,
    p_metadata JSONB DEFAULT '{}'::jsonb,
    p_dedupe_key TEXT DEFAULT NULL
) RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_existing_id UUID;
    v_new_id UUID;
    v_body TEXT := COALESCE(NULLIF(BTRIM(p_message), ''), NULLIF(BTRIM(p_title), ''), 'Notification');
BEGIN
    IF NULLIF(BTRIM(COALESCE(p_title, '')), '') IS NULL THEN
        RETURN NULL;
    END IF;

    IF p_dedupe_key IS NOT NULL AND p_user_id IS NOT NULL THEN
        SELECT id INTO v_existing_id
        FROM public.notifications
        WHERE user_id = p_user_id
          AND dedupe_key = p_dedupe_key
          AND COALESCE(is_read, FALSE) = FALSE
          AND created_at > NOW() - INTERVAL '12 hours'
        ORDER BY created_at DESC
        LIMIT 1;

        IF v_existing_id IS NOT NULL THEN
            UPDATE public.notifications
            SET title = BTRIM(p_title),
                body = v_body,
                message = v_body,
                priority = COALESCE(NULLIF(BTRIM(p_priority), ''), priority),
                action_url = COALESCE(NULLIF(BTRIM(p_action_url), ''), action_url),
                metadata = COALESCE(metadata, '{}'::jsonb) || COALESCE(p_metadata, '{}'::jsonb),
                updated_at = NOW()
            WHERE id = v_existing_id;
            RETURN v_existing_id;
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
        COALESCE(p_metadata, '{}'::jsonb),
        p_dedupe_key,
        FALSE,
        'New',
        NOW()
    );
    RETURN v_new_id;
END;
$$;

-- 5. Role & Permission Targeted Notification Fanout SP (strict partner + institute isolation)
CREATE OR REPLACE FUNCTION public.fn_emit_role_notifications(
    p_institute_id UUID,
    p_roles TEXT[],
    p_permission_keys TEXT[],
    p_title TEXT,
    p_message TEXT,
    p_type TEXT,
    p_category TEXT DEFAULT 'System',
    p_priority TEXT DEFAULT 'normal',
    p_reference_id UUID DEFAULT NULL,
    p_reference_type TEXT DEFAULT NULL,
    p_action_url TEXT DEFAULT NULL,
    p_portal_scope TEXT DEFAULT 'admin',
    p_exclude_user_id UUID DEFAULT NULL,
    p_metadata JSONB DEFAULT '{}'::jsonb,
    p_partner_id UUID DEFAULT NULL
) RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_cnt INT := 0;
    v_uid UUID;
    v_norm_roles TEXT[];
    v_partner UUID := p_partner_id;
BEGIN
    SELECT ARRAY(SELECT LOWER(TRIM(x)) FROM unnest(COALESCE(p_roles, ARRAY[]::text[])) x) INTO v_norm_roles;

    IF v_partner IS NULL AND p_institute_id IS NOT NULL THEN
        SELECT partner_id INTO v_partner FROM public.institutes WHERE id = p_institute_id LIMIT 1;
    END IF;

    IF LOWER(COALESCE(p_portal_scope, 'admin')) = 'platform' THEN
        FOR v_uid IN
            SELECT DISTINCT pu.id
            FROM public.platform_users pu
            LEFT JOIN public.platform_user_roles pur ON pur.platform_user_id = pu.id
            LEFT JOIN public.platform_role_permissions prp ON prp.role_id = pur.role_id
            WHERE pu.deleted_at IS NULL
              AND LOWER(COALESCE(pu.status, 'active')) = 'active'
              AND (p_exclude_user_id IS NULL OR pu.id <> p_exclude_user_id)
              AND (
                  (v_partner IS NOT NULL AND pu.partner_id = v_partner)
                  OR (v_partner IS NULL AND pu.partner_id IS NULL AND pu.is_platform_owner = TRUE)
              )
              AND (
                  pu.is_platform_owner = TRUE
                  OR (array_length(p_permission_keys, 1) > 0 AND prp.permission_key = ANY(p_permission_keys))
              )
        LOOP
            PERFORM public.fn_emit_notification(
                p_institute_id, v_uid, p_title, p_message, p_type, p_category, p_priority,
                p_reference_id, p_reference_type, p_action_url, 'platform', p_exclude_user_id, NULL, v_partner, p_metadata, NULL
            );
            v_cnt := v_cnt + 1;
        END LOOP;
        RETURN v_cnt;
    END IF;

    IF p_institute_id IS NULL THEN
        RETURN 0;
    END IF;

    FOR v_uid IN
        SELECT DISTINCT p.id
        FROM public.profiles p
        LEFT JOIN public.app_roles ar ON ar.id = p.role_id
        LEFT JOIN public.rbac_role_permissions rrp ON rrp.role_id = p.role_id
        WHERE p.institute_id = p_institute_id
          AND LOWER(COALESCE(p.status, 'active')) = 'active'
          AND (p_exclude_user_id IS NULL OR p.id <> p_exclude_user_id)
          AND (
              (array_length(v_norm_roles, 1) > 0 AND (
                  LOWER(COALESCE(p.role, '')) = ANY(v_norm_roles)
                  OR LOWER(COALESCE(ar.name, '')) = ANY(v_norm_roles)
                  OR LOWER(COALESCE(ar.slug, '')) = ANY(v_norm_roles)
              ))
              OR (array_length(p_permission_keys, 1) > 0 AND rrp.permission_key = ANY(p_permission_keys))
          )
    LOOP
        PERFORM public.fn_emit_notification(
            p_institute_id, v_uid, p_title, p_message, p_type, p_category, p_priority,
            p_reference_id, p_reference_type, p_action_url, COALESCE(p_portal_scope, 'admin'),
            p_exclude_user_id, NULL, v_partner, p_metadata, NULL
        );
        v_cnt := v_cnt + 1;
    END LOOP;
    RETURN v_cnt;
END;
$$;

-- 6. Mark single notification read/unread for direct or broadcast notifications
CREATE OR REPLACE FUNCTION public.fn_mark_notification_read_for_user(
    p_notification_id UUID,
    p_user_id UUID,
    p_is_read BOOLEAN DEFAULT TRUE,
    p_status TEXT DEFAULT NULL
) RETURNS BOOLEAN
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_notif RECORD;
BEGIN
    SELECT id, user_id INTO v_notif FROM public.notifications WHERE id = p_notification_id LIMIT 1;
    IF v_notif.id IS NULL THEN
        RETURN FALSE;
    END IF;

    IF v_notif.user_id = p_user_id THEN
        UPDATE public.notifications
        SET is_read = p_is_read,
            read_at = CASE WHEN p_is_read THEN COALESCE(read_at, NOW()) ELSE NULL END,
            status = COALESCE(NULLIF(BTRIM(p_status), ''), CASE WHEN p_is_read THEN 'Resolved' ELSE 'New' END),
            updated_at = NOW()
        WHERE id = p_notification_id;
        RETURN TRUE;
    ELSIF v_notif.user_id IS NULL THEN
        INSERT INTO public.notification_read_receipts (notification_id, user_id, is_read, status, read_at, updated_at)
        VALUES (
            p_notification_id,
            p_user_id,
            p_is_read,
            COALESCE(NULLIF(BTRIM(p_status), ''), CASE WHEN p_is_read THEN 'Resolved' ELSE 'New' END),
            NOW(),
            NOW()
        )
        ON CONFLICT (notification_id, user_id) DO UPDATE
        SET is_read = EXCLUDED.is_read,
            status = EXCLUDED.status,
            read_at = CASE WHEN EXCLUDED.is_read THEN NOW() ELSE notification_read_receipts.read_at END,
            updated_at = NOW();
        RETURN TRUE;
    END IF;
    RETURN FALSE;
END;
$$;

-- 7. Partner/Platform Tenant-Isolated Inbox SP
CREATE OR REPLACE FUNCTION public.fn_platform_inbox_notifications(
    p_user_id UUID,
    p_partner_id UUID DEFAULT NULL,
    p_is_root BOOLEAN DEFAULT FALSE,
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 20,
    p_search TEXT DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_status TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_dir TEXT DEFAULT 'DESC'
) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_offset INT := GREATEST(0, (COALESCE(p_page, 1) - 1) * LEAST(GREATEST(COALESCE(p_page_size, 20), 1), 100));
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 20), 1), 100);
    v_search TEXT := LOWER(NULLIF(BTRIM(COALESCE(p_search, '')), ''));
    v_cat TEXT := LOWER(NULLIF(BTRIM(COALESCE(p_category, '')), ''));
    v_prio TEXT := LOWER(NULLIF(BTRIM(COALESCE(p_priority, '')), ''));
    v_stat TEXT := LOWER(NULLIF(BTRIM(COALESCE(p_status, '')), ''));
    v_total INT := 0;
    v_items JSONB := '[]'::jsonb;
    v_stats JSONB;
BEGIN
    WITH scoped AS (
        SELECT
            n.id,
            n.institute_id,
            n.user_id,
            n.partner_id,
            n.title,
            COALESCE(NULLIF(BTRIM(n.message), ''), n.body, n.title) AS message,
            COALESCE(NULLIF(BTRIM(n.body), ''), n.message, n.title) AS description,
            n.type,
            COALESCE(NULLIF(BTRIM(n.category), ''), 'Platform') AS category,
            COALESCE(NULLIF(BTRIM(n.priority), ''), 'normal') AS priority,
            CASE
                WHEN n.user_id IS NULL THEN COALESCE(nrr.status, COALESCE(n.status, 'New'))
                ELSE COALESCE(n.status, CASE WHEN COALESCE(n.is_read, FALSE) THEN 'Resolved' ELSE 'New' END)
            END AS status,
            CASE
                WHEN n.user_id IS NULL THEN COALESCE(nrr.is_read, FALSE)
                ELSE COALESCE(n.is_read, FALSE)
            END AS is_read,
            n.reference_id,
            n.reference_type,
            COALESCE(NULLIF(BTRIM(n.action_url), ''), public.fn_resolve_notification_action_url(n.reference_type, n.reference_id, n.type, n.category, n.portal_scope, n.metadata)) AS action_url,
            COALESCE(n.metadata, '{}'::jsonb) AS metadata,
            n.actor_name,
            n.portal_scope,
            n.created_at,
            n.updated_at
        FROM public.notifications n
        LEFT JOIN public.notification_read_receipts nrr
            ON nrr.notification_id = n.id AND nrr.user_id = p_user_id
        WHERE COALESCE(nrr.is_dismissed, FALSE) = FALSE
          AND (
              (n.user_id = p_user_id AND (p_is_root OR p_partner_id IS NULL OR n.partner_id = p_partner_id OR n.partner_id IS NULL))
              OR (
                  n.user_id IS NULL
                  AND LOWER(COALESCE(n.portal_scope, '')) = 'platform'
                  AND (
                      (p_is_root AND n.partner_id IS NULL)
                      OR (p_partner_id IS NOT NULL AND n.partner_id = p_partner_id)
                  )
              )
          )
    ),
    filtered AS (
        SELECT * FROM scoped s
        WHERE (v_search IS NULL OR LOWER(s.title) LIKE '%' || v_search || '%' OR LOWER(s.message) LIKE '%' || v_search || '%')
          AND (v_cat IS NULL OR v_cat = 'all categories' OR LOWER(s.category) LIKE '%' || v_cat || '%')
          AND (
              v_prio IS NULL OR v_prio IN ('all priorities', 'all alerts')
              OR (v_prio = 'unread' AND NOT s.is_read)
              OR (v_prio = 'resolved' AND LOWER(s.status) LIKE '%resolved%')
              OR (v_prio = 'info' AND LOWER(s.priority) IN ('info', 'normal', 'low'))
              OR (v_prio NOT IN ('unread', 'resolved', 'info') AND LOWER(s.priority) LIKE '%' || v_prio || '%')
          )
          AND (v_stat IS NULL OR v_stat = 'all status' OR LOWER(s.status) LIKE '%' || v_stat || '%')
    )
    SELECT COUNT(*) INTO v_total FROM filtered;

    WITH scoped AS (
        SELECT
            n.id,
            n.institute_id,
            n.user_id,
            n.partner_id,
            n.title,
            COALESCE(NULLIF(BTRIM(n.message), ''), n.body, n.title) AS message,
            COALESCE(NULLIF(BTRIM(n.body), ''), n.message, n.title) AS description,
            n.type,
            COALESCE(NULLIF(BTRIM(n.category), ''), 'Platform') AS category,
            COALESCE(NULLIF(BTRIM(n.priority), ''), 'normal') AS priority,
            CASE
                WHEN n.user_id IS NULL THEN COALESCE(nrr.status, COALESCE(n.status, 'New'))
                ELSE COALESCE(n.status, CASE WHEN COALESCE(n.is_read, FALSE) THEN 'Resolved' ELSE 'New' END)
            END AS status,
            CASE
                WHEN n.user_id IS NULL THEN COALESCE(nrr.is_read, FALSE)
                ELSE COALESCE(n.is_read, FALSE)
            END AS is_read,
            n.reference_id,
            n.reference_type,
            COALESCE(NULLIF(BTRIM(n.action_url), ''), public.fn_resolve_notification_action_url(n.reference_type, n.reference_id, n.type, n.category, n.portal_scope, n.metadata)) AS action_url,
            COALESCE(n.metadata, '{}'::jsonb) AS metadata,
            n.actor_name,
            n.portal_scope,
            n.created_at,
            n.updated_at
        FROM public.notifications n
        LEFT JOIN public.notification_read_receipts nrr
            ON nrr.notification_id = n.id AND nrr.user_id = p_user_id
        WHERE COALESCE(nrr.is_dismissed, FALSE) = FALSE
          AND (
              (n.user_id = p_user_id AND (p_is_root OR p_partner_id IS NULL OR n.partner_id = p_partner_id OR n.partner_id IS NULL))
              OR (
                  n.user_id IS NULL
                  AND LOWER(COALESCE(n.portal_scope, '')) = 'platform'
                  AND (
                      (p_is_root AND n.partner_id IS NULL)
                      OR (p_partner_id IS NOT NULL AND n.partner_id = p_partner_id)
                  )
              )
          )
    ),
    stats_cte AS (
        SELECT
            COUNT(*)::int AS total_alerts,
            COUNT(*) FILTER (WHERE NOT is_read)::int AS unread_alerts,
            COUNT(*) FILTER (WHERE LOWER(priority) = 'critical')::int AS critical_alerts,
            COUNT(*) FILTER (WHERE LOWER(priority) = 'high')::int AS high_alerts,
            COUNT(*) FILTER (WHERE LOWER(priority) = 'warning')::int AS warning_alerts,
            COUNT(*) FILTER (WHERE LOWER(priority) IN ('info', 'normal', 'low'))::int AS info_alerts,
            COUNT(*) FILTER (WHERE LOWER(status) = 'resolved')::int AS resolved_alerts,
            COUNT(*) FILTER (WHERE LOWER(status) IN ('in progress', 'in_progress'))::int AS in_progress_alerts,
            COUNT(*) FILTER (WHERE LOWER(status) = 'resolved' AND COALESCE(updated_at, created_at)::date = CURRENT_DATE)::int AS resolved_today_alerts
        FROM scoped
    ),
    filtered AS (
        SELECT * FROM scoped s
        WHERE (v_search IS NULL OR LOWER(s.title) LIKE '%' || v_search || '%' OR LOWER(s.message) LIKE '%' || v_search || '%')
          AND (v_cat IS NULL OR v_cat = 'all categories' OR LOWER(s.category) LIKE '%' || v_cat || '%')
          AND (
              v_prio IS NULL OR v_prio IN ('all priorities', 'all alerts')
              OR (v_prio = 'unread' AND NOT s.is_read)
              OR (v_prio = 'resolved' AND LOWER(s.status) LIKE '%resolved%')
              OR (v_prio = 'info' AND LOWER(s.priority) IN ('info', 'normal', 'low'))
              OR (v_prio NOT IN ('unread', 'resolved', 'info') AND LOWER(s.priority) LIKE '%' || v_prio || '%')
          )
          AND (v_stat IS NULL OR v_stat = 'all status' OR LOWER(s.status) LIKE '%' || v_stat || '%')
        ORDER BY
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'title' AND UPPER(COALESCE(p_sort_dir, 'DESC')) = 'ASC' THEN s.title END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'title' AND UPPER(COALESCE(p_sort_dir, 'DESC')) <> 'ASC' THEN s.title END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'category' AND UPPER(COALESCE(p_sort_dir, 'DESC')) = 'ASC' THEN s.category END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'category' AND UPPER(COALESCE(p_sort_dir, 'DESC')) <> 'ASC' THEN s.category END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'priority' AND UPPER(COALESCE(p_sort_dir, 'DESC')) = 'ASC' THEN s.priority END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'priority' AND UPPER(COALESCE(p_sort_dir, 'DESC')) <> 'ASC' THEN s.priority END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'status' AND UPPER(COALESCE(p_sort_dir, 'DESC')) = 'ASC' THEN s.status END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'status' AND UPPER(COALESCE(p_sort_dir, 'DESC')) <> 'ASC' THEN s.status END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) NOT IN ('title', 'category', 'priority', 'status') AND UPPER(COALESCE(p_sort_dir, 'DESC')) = 'ASC' THEN s.created_at END ASC,
            s.created_at DESC
        LIMIT v_limit OFFSET v_offset
    )
    SELECT
        COALESCE((SELECT jsonb_agg(row_to_json(f)) FROM filtered f), '[]'::jsonb),
        (SELECT row_to_json(st)::jsonb FROM stats_cte st)
    INTO v_items, v_stats;

    RETURN jsonb_build_object(
        'alerts', COALESCE(v_items, '[]'::jsonb),
        'total', COALESCE(v_total, 0),
        'stats', COALESCE(v_stats, jsonb_build_object('total_alerts', 0, 'unread_alerts', 0, 'critical_alerts', 0, 'high_alerts', 0, 'warning_alerts', 0, 'info_alerts', 0, 'resolved_alerts', 0, 'in_progress_alerts', 0, 'resolved_today_alerts', 0)),
        'breakdown', jsonb_build_object(
            'critical', COALESCE((v_stats->>'critical_alerts')::int, 0),
            'high', COALESCE((v_stats->>'high_alerts')::int, 0),
            'warning', COALESCE((v_stats->>'warning_alerts')::int, 0),
            'info', COALESCE((v_stats->>'info_alerts')::int, 0)
        )
    );
END;
$$;

-- 8. Upgrade Transport Route Fanout SP to attach direct /student/transport deep links
CREATE OR REPLACE FUNCTION public.fn_fanout_transport_route_notifications(
    p_institute_id uuid,
    p_route_id uuid,
    p_title text,
    p_body text,
    p_category text DEFAULT 'trip_updates'::text,
    p_severity text DEFAULT 'normal'::text,
    p_reference_id uuid DEFAULT NULL::uuid,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_target_student_ids uuid[] DEFAULT NULL::uuid[]
) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_cat TEXT := LOWER(COALESCE(NULLIF(p_category, ''), 'trip_updates'));
    v_is_critical BOOLEAN := (LOWER(COALESCE(p_severity, 'normal')) = 'critical' OR v_cat = 'emergency');
    v_ref_id UUID := COALESCE(p_reference_id, p_route_id);
    v_priority TEXT := CASE WHEN v_is_critical THEN 'high' ELSE 'normal' END;
    v_url TEXT := '/student/transport?route_id=' || p_route_id::text ||
        CASE WHEN p_reference_id IS NOT NULL THEN '&trip_id=' || p_reference_id::text ELSE '' END;
    v_inserted INT := 0;
BEGIN
    IF p_institute_id IS NULL OR p_route_id IS NULL OR NULLIF(TRIM(COALESCE(p_title, '')), '') IS NULL THEN
        RETURN 0;
    END IF;

    WITH target_students AS (
        SELECT st.student_id
        FROM public.student_transport st
        WHERE st.institute_id = p_institute_id
          AND (st.transport_route_id = p_route_id OR st.route_id = p_route_id)
          AND COALESCE(st.status, 'active') = 'active'
          AND (p_target_student_ids IS NULL OR st.student_id = ANY(p_target_student_ids))
    ),
    recipients AS (
        SELECT student_id AS user_id FROM target_students
        UNION
        SELECT p.id AS user_id
        FROM public.profiles p
        JOIN target_students ts ON ts.student_id = p.ward_student_id
        WHERE p.institute_id = p_institute_id
    ),
    allowed_recipients AS (
        SELECT r.user_id
        FROM recipients r
        LEFT JOIN public.student_transport_alert_preferences pref
            ON pref.institute_id = p_institute_id
           AND pref.user_id = r.user_id
        WHERE v_is_critical
           OR pref.id IS NULL
           OR (
               NOT COALESCE(pref.mute_non_critical, FALSE)
               AND (
                   (v_cat = 'trip_updates' AND COALESCE(pref.trip_updates, TRUE))
                   OR (v_cat = 'delays' AND COALESCE(pref.delays, TRUE))
                   OR (v_cat = 'route_changes' AND COALESCE(pref.route_changes, TRUE))
                   OR (v_cat NOT IN ('trip_updates', 'delays', 'route_changes'))
               )
           )
    )
    INSERT INTO public.notifications (
        id, institute_id, user_id, title, body, message, type, category,
        reference_id, reference_type, action_url, portal_scope, is_read, priority, status, created_by, metadata
    )
    SELECT
        gen_random_uuid(), p_institute_id, ar.user_id, TRIM(p_title), TRIM(COALESCE(p_body, p_title)), TRIM(COALESCE(p_body, p_title)),
        v_cat, 'Transport', v_ref_id, 'transport', v_url, 'student', FALSE, v_priority, 'New', p_actor_id,
        jsonb_build_object('route_id', p_route_id, 'trip_id', p_reference_id, 'category', v_cat)
    FROM allowed_recipients ar;

    GET DIAGNOSTICS v_inserted = ROW_COUNT;
    RETURN v_inserted;
END;
$$;

-- 9. Upgrade Message Notification Trigger
CREATE OR REPLACE FUNCTION public.trigger_message_notification_func() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'vault', 'storage', 'extensions', 'pg_catalog'
AS $$
DECLARE
    sender_name TEXT;
    grp_name TEXT;
    member_rec RECORD;
    existing_id UUID;
    v_preview TEXT := LEFT(COALESCE(NULLIF(BTRIM(NEW.content), ''), 'Sent an attachment'), 120);
BEGIN
    SELECT full_name INTO sender_name FROM public.profiles WHERE id = NEW.sender_id;
    IF sender_name IS NULL THEN sender_name := 'Someone'; END IF;

    IF NEW.group_id IS NOT NULL THEN
        SELECT name INTO grp_name FROM public.groups WHERE id = NEW.group_id;
        IF grp_name IS NULL THEN grp_name := 'Group'; END IF;

        FOR member_rec IN
            SELECT member_id FROM public.group_members
            WHERE group_id = NEW.group_id AND member_id != NEW.sender_id
        LOOP
            SELECT id INTO existing_id
            FROM public.notifications
            WHERE user_id = member_rec.member_id
              AND type = 'message'
              AND reference_id = NEW.group_id
              AND is_read = FALSE
            ORDER BY created_at DESC
            LIMIT 1;

            IF existing_id IS NOT NULL THEN
                UPDATE public.notifications
                SET title = grp_name,
                    body = sender_name || ': ' || v_preview,
                    message = sender_name || ': ' || v_preview,
                    action_url = '/admin/messaging?chat_id=' || NEW.group_id::text,
                    reference_type = 'group_message',
                    updated_at = NOW()
                WHERE id = existing_id;
            ELSE
                PERFORM public.fn_emit_notification(
                    NEW.institute_id,
                    member_rec.member_id,
                    grp_name,
                    sender_name || ': ' || v_preview,
                    'message',
                    'Messaging',
                    'normal',
                    NEW.group_id,
                    'group_message',
                    '/admin/messaging?chat_id=' || NEW.group_id::text,
                    'all',
                    NEW.sender_id,
                    sender_name,
                    NULL,
                    jsonb_build_object('group_id', NEW.group_id, 'message_id', NEW.id),
                    NULL
                );
            END IF;
        END LOOP;
    ELSIF NEW.receiver_id IS NOT NULL AND NEW.receiver_id <> NEW.sender_id THEN
        SELECT id INTO existing_id
        FROM public.notifications
        WHERE user_id = NEW.receiver_id
          AND type = 'message'
          AND reference_id = NEW.sender_id
          AND is_read = FALSE
        ORDER BY created_at DESC
        LIMIT 1;

        IF existing_id IS NOT NULL THEN
            UPDATE public.notifications
            SET title = 'Message from ' || sender_name,
                body = v_preview,
                message = v_preview,
                action_url = '/admin/messaging?chat_id=' || NEW.sender_id::text,
                reference_type = 'direct_message',
                updated_at = NOW()
            WHERE id = existing_id;
        ELSE
            PERFORM public.fn_emit_notification(
                NEW.institute_id,
                NEW.receiver_id,
                'Message from ' || sender_name,
                v_preview,
                'message',
                'Messaging',
                'normal',
                NEW.sender_id,
                'direct_message',
                '/admin/messaging?chat_id=' || NEW.sender_id::text,
                'all',
                NEW.sender_id,
                sender_name,
                NULL,
                jsonb_build_object('sender_id', NEW.sender_id, 'message_id', NEW.id),
                NULL
            );
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

-- 10. Workflow Trigger Functions (Work, Calendar, Platform Work/Calendar/Messages, Leave, Docs, Bookings, Notices, Tickets, Support Access, Fees, Payments, Hostel)
CREATE OR REPLACE FUNCTION public.fn_trg_notif_work_item_assignee()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_item RECORD;
    v_actor_name TEXT;
    v_user_role TEXT;
    v_url TEXT;
    v_scope TEXT := 'all';
BEGIN
    SELECT id, institute_id, item_number, title, work_type, priority, due_date, created_by
    INTO v_item FROM public.work_items WHERE id = NEW.work_item_id;
    IF v_item.id IS NULL OR NEW.user_id IS NULL THEN RETURN NEW; END IF;

    SELECT full_name INTO v_actor_name FROM public.profiles WHERE id = v_item.created_by LIMIT 1;
    SELECT LOWER(COALESCE(role, 'staff')) INTO v_user_role FROM public.profiles WHERE id = NEW.user_id LIMIT 1;
    IF v_user_role IN ('student', 'parent') OR UPPER(COALESCE(v_item.work_type, '')) IN ('HOMEWORK', 'ASSIGNMENT') THEN
        v_url := CASE WHEN v_user_role IN ('student', 'parent') THEN '/student/work?item_id=' || v_item.id::text ELSE '/admin/work?item_id=' || v_item.id::text END;
        v_scope := CASE WHEN v_user_role IN ('student', 'parent') THEN 'student' ELSE 'all' END;
    ELSE
        v_url := '/admin/work?item_id=' || v_item.id::text;
    END IF;

    PERFORM public.fn_emit_notification(
        v_item.institute_id,
        NEW.user_id,
        CASE WHEN UPPER(COALESCE(v_item.work_type, '')) IN ('HOMEWORK', 'ASSIGNMENT') THEN 'Homework / Assignment: ' ELSE 'Work Assigned: ' END
            || COALESCE(v_item.item_number || ' ', '') || LEFT(v_item.title, 75),
        'You have been assigned to "' || v_item.title || '"' ||
            CASE WHEN v_item.due_date IS NOT NULL THEN ' (Due ' || v_item.due_date::text || ')' ELSE '' END || '.',
        CASE WHEN UPPER(COALESCE(v_item.work_type, '')) IN ('HOMEWORK', 'ASSIGNMENT') THEN 'homework' ELSE 'work_assigned' END,
        CASE WHEN UPPER(COALESCE(v_item.work_type, '')) IN ('HOMEWORK', 'ASSIGNMENT') THEN 'Academic' ELSE 'Work Management' END,
        LOWER(COALESCE(v_item.priority, 'normal')),
        v_item.id,
        'work_item',
        v_url,
        v_scope,
        v_item.created_by,
        v_actor_name,
        NULL,
        jsonb_build_object('work_type', v_item.work_type, 'item_number', v_item.item_number, 'item_id', v_item.id),
        'work_assign:' || v_item.id::text
    );
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_work_item_lifecycle()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_url TEXT := '/admin/work?item_id=' || NEW.id::text;
    v_target_uid UUID;
BEGIN
    IF NEW.approver_id IS NOT NULL
       AND (TG_OP = 'INSERT' OR NEW.approver_id IS DISTINCT FROM OLD.approver_id)
       AND (NEW.updated_by IS NULL OR NEW.approver_id <> NEW.updated_by) THEN
        PERFORM public.fn_emit_notification(
            NEW.institute_id,
            NEW.approver_id,
            'Approval Requested: ' || COALESCE(NEW.item_number || ' ', '') || LEFT(NEW.title, 75),
            'You are assigned as approver for "' || NEW.title || '". Click to review & approve.',
            'work_approval',
            'Approvals',
            CASE WHEN UPPER(COALESCE(NEW.priority, '')) IN ('CRITICAL', 'URGENT') THEN 'high' ELSE 'normal' END,
            NEW.id,
            'work_item',
            v_url,
            'all',
            COALESCE(NEW.updated_by, NEW.created_by),
            NULL,
            NULL,
            jsonb_build_object('item_id', NEW.id, 'item_number', NEW.item_number, 'approval_status', NEW.approval_status),
            'work_approver:' || NEW.id::text
        );
    END IF;

    IF TG_OP = 'UPDATE' THEN
        IF NEW.approval_status IS DISTINCT FROM OLD.approval_status
           AND UPPER(COALESCE(NEW.approval_status, '')) IN ('APPROVED', 'REJECTED', 'CHANGES_REQUESTED') THEN
            FOR v_target_uid IN
                SELECT DISTINCT u_id FROM (
                    SELECT NEW.reporter_id AS u_id
                    UNION SELECT NEW.created_by AS u_id
                    UNION SELECT user_id AS u_id FROM public.work_item_assignees WHERE work_item_id = NEW.id
                ) t WHERE u_id IS NOT NULL AND (NEW.updated_by IS NULL OR u_id <> NEW.updated_by)
            LOOP
                PERFORM public.fn_emit_notification(
                    NEW.institute_id,
                    v_target_uid,
                    'Work ' || INITCAP(REPLACE(NEW.approval_status, '_', ' ')) || ': ' || COALESCE(NEW.item_number || ' ', '') || LEFT(NEW.title, 70),
                    'Work item "' || NEW.title || '" approval decision: ' || NEW.approval_status || '.',
                    'work_approval',
                    'Approvals',
                    CASE WHEN UPPER(NEW.approval_status) = 'REJECTED' THEN 'high' ELSE 'normal' END,
                    NEW.id,
                    'work_item',
                    v_url,
                    'all',
                    NEW.updated_by,
                    NULL,
                    NULL,
                    jsonb_build_object('item_id', NEW.id, 'approval_status', NEW.approval_status),
                    NULL
                );
            END LOOP;
        END IF;

        IF NEW.status IS DISTINCT FROM OLD.status
           AND UPPER(COALESCE(NEW.status, '')) IN ('IN_REVIEW', 'IN REVIEW', 'DONE', 'COMPLETED', 'RESOLVED') THEN
            FOR v_target_uid IN
                SELECT DISTINCT u_id FROM (
                    SELECT NEW.reporter_id AS u_id
                    UNION SELECT NEW.approver_id AS u_id
                ) t WHERE u_id IS NOT NULL AND (NEW.updated_by IS NULL OR u_id <> NEW.updated_by)
            LOOP
                PERFORM public.fn_emit_notification(
                    NEW.institute_id,
                    v_target_uid,
                    'Task ' || INITCAP(REPLACE(NEW.status, '_', ' ')) || ': ' || COALESCE(NEW.item_number || ' ', '') || LEFT(NEW.title, 70),
                    'Work item "' || NEW.title || '" moved to ' || NEW.status || '.',
                    'work_updated',
                    'Work Management',
                    'normal',
                    NEW.id,
                    'work_item',
                    v_url,
                    'all',
                    NEW.updated_by,
                    NULL,
                    NULL,
                    jsonb_build_object('item_id', NEW.id, 'status', NEW.status),
                    NULL
                );
            END LOOP;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_work_item_comment()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_item RECORD;
    v_actor_name TEXT;
    v_uid UUID;
BEGIN
    SELECT id, institute_id, item_number, title, reporter_id INTO v_item
    FROM public.work_items WHERE id = NEW.work_item_id;
    IF v_item.id IS NULL THEN RETURN NEW; END IF;

    SELECT full_name INTO v_actor_name FROM public.profiles WHERE id = NEW.user_id LIMIT 1;
    FOR v_uid IN
        SELECT DISTINCT u_id FROM (
            SELECT v_item.reporter_id AS u_id
            UNION SELECT user_id AS u_id FROM public.work_item_assignees WHERE work_item_id = NEW.work_item_id
        ) t WHERE u_id IS NOT NULL AND u_id <> NEW.user_id
    LOOP
        PERFORM public.fn_emit_notification(
            v_item.institute_id,
            v_uid,
            'New Comment on ' || COALESCE(v_item.item_number, v_item.title),
            COALESCE(v_actor_name, 'Teammate') || ': ' || LEFT(NEW.comment_text, 120),
            'work_comment',
            'Work Management',
            'normal',
            v_item.id,
            'work_item',
            '/admin/work?item_id=' || v_item.id::text,
            'all',
            NEW.user_id,
            v_actor_name,
            NULL,
            jsonb_build_object('item_id', v_item.id, 'comment_id', NEW.id),
            NULL
        );
    END LOOP;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_platform_work_item()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_url TEXT := '/platform/work/board?item_id=' || NEW.id::text;
    v_partner UUID;
BEGIN
    SELECT partner_id INTO v_partner FROM public.platform_users WHERE id = COALESCE(NEW.assignee_id, NEW.reporter_id) LIMIT 1;
    IF NEW.assignee_id IS NOT NULL
       AND (TG_OP = 'INSERT' OR NEW.assignee_id IS DISTINCT FROM OLD.assignee_id) THEN
        PERFORM public.fn_emit_notification(
            NEW.target_institute_id,
            NEW.assignee_id,
            'Platform Work Assigned: ' || COALESCE(NEW.item_code || ' ', '') || LEFT(NEW.title, 75),
            'You have been assigned task "' || NEW.title || '".',
            'work_assigned',
            'Work Management',
            LOWER(COALESCE(NEW.priority, 'normal')),
            NEW.id,
            'platform_work_item',
            v_url,
            'platform',
            NEW.reporter_id,
            NULL,
            v_partner,
            jsonb_build_object('item_id', NEW.id, 'item_code', NEW.item_code),
            'pwork_assign:' || NEW.id::text
        );
    END IF;

    IF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status
       AND LOWER(COALESCE(NEW.status, '')) IN ('in_review', 'done', 'completed')
       AND NEW.reporter_id IS NOT NULL
       AND (NEW.assignee_id IS NULL OR NEW.reporter_id <> NEW.assignee_id) THEN
        PERFORM public.fn_emit_notification(
            NEW.target_institute_id,
            NEW.reporter_id,
            'Platform Work ' || INITCAP(REPLACE(NEW.status, '_', ' ')) || ': ' || COALESCE(NEW.item_code || ' ', '') || LEFT(NEW.title, 70),
            'Task "' || NEW.title || '" moved to ' || NEW.status || '.',
            'work_updated',
            'Work Management',
            'normal',
            NEW.id,
            'platform_work_item',
            v_url,
            'platform',
            NEW.assignee_id,
            NULL,
            v_partner,
            jsonb_build_object('item_id', NEW.id, 'status', NEW.status),
            NULL
        );
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_platform_work_comment()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_item RECORD;
    v_actor_name TEXT;
    v_partner UUID;
    v_uid UUID;
BEGIN
    SELECT id, item_code, title, assignee_id, reporter_id, target_institute_id
    INTO v_item FROM public.platform_work_items WHERE id = NEW.work_item_id;
    IF v_item.id IS NULL THEN RETURN NEW; END IF;

    SELECT full_name, partner_id INTO v_actor_name, v_partner FROM public.platform_users WHERE id = NEW.author_id LIMIT 1;
    FOR v_uid IN
        SELECT DISTINCT u_id FROM (
            SELECT v_item.assignee_id AS u_id
            UNION SELECT v_item.reporter_id AS u_id
        ) t WHERE u_id IS NOT NULL AND (NEW.author_id IS NULL OR u_id <> NEW.author_id)
    LOOP
        PERFORM public.fn_emit_notification(
            v_item.target_institute_id,
            v_uid,
            'Comment on ' || COALESCE(v_item.item_code, v_item.title),
            COALESCE(v_actor_name, 'Team Member') || ': ' || LEFT(NEW.comment, 120),
            'work_comment',
            'Work Management',
            'normal',
            v_item.id,
            'platform_work_item',
            '/platform/work/board?item_id=' || v_item.id::text,
            'platform',
            NEW.author_id,
            v_actor_name,
            v_partner,
            jsonb_build_object('item_id', v_item.id, 'comment_id', NEW.id),
            NULL
        );
    END LOOP;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_schedule_participant()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_sched RECORD;
    v_role TEXT;
BEGIN
    IF NEW.user_id IS NULL THEN RETURN NEW; END IF;
    SELECT id, institute_id, title, schedule_type, start_time, organizer_id, created_by
    INTO v_sched FROM public.schedules WHERE id = NEW.schedule_id;
    IF v_sched.id IS NULL OR NEW.user_id = COALESCE(v_sched.organizer_id, v_sched.created_by) THEN
        RETURN NEW;
    END IF;
    SELECT LOWER(COALESCE(role, 'staff')) INTO v_role FROM public.profiles WHERE id = NEW.user_id LIMIT 1;

    PERFORM public.fn_emit_notification(
        v_sched.institute_id,
        NEW.user_id,
        'Calendar Event Assigned: ' || LEFT(v_sched.title, 80),
        'Scheduled for ' || TO_CHAR(v_sched.start_time AT TIME ZONE 'Asia/Kolkata', 'DD Mon YYYY, HH12:MI AM') || '.',
        'calendar_invite',
        'Calendar',
        'normal',
        v_sched.id,
        'schedule',
        CASE WHEN v_role IN ('student', 'parent') THEN '/student/calendar?event_id=' || v_sched.id::text ELSE '/admin/calendar?event_id=' || v_sched.id::text END,
        CASE WHEN v_role IN ('student', 'parent') THEN 'student' ELSE 'all' END,
        COALESCE(v_sched.organizer_id, v_sched.created_by),
        NULL,
        NULL,
        jsonb_build_object('event_id', v_sched.id, 'schedule_type', v_sched.schedule_type),
        'sched_invite:' || v_sched.id::text
    );
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_platform_calendar_event()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_uid UUID;
    v_partner UUID;
    v_msg TEXT := TRIM(NEW.title) || ' (' || TO_CHAR(NEW.start_at AT TIME ZONE 'Asia/Kolkata', 'DD Mon, HH12:MI AM') || ')';
BEGIN
    SELECT partner_id INTO v_partner FROM public.platform_users WHERE id = NEW.organizer_id LIMIT 1;
    IF TG_OP = 'INSERT' THEN
        FOR v_uid IN
            SELECT id FROM public.platform_users
            WHERE deleted_at IS NULL
              AND LOWER(COALESCE(status, 'active')) = 'active'
              AND is_platform_owner = TRUE
              AND COALESCE(partner_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(v_partner, '00000000-0000-0000-0000-000000000000'::uuid)
              AND (NEW.organizer_id IS NULL OR id <> NEW.organizer_id)
        LOOP
            PERFORM public.fn_emit_notification(
                NEW.target_institute_id,
                v_uid,
                'Platform Calendar Event: ' || LEFT(NEW.title, 75),
                v_msg,
                'calendar_invite',
                'Calendar',
                LOWER(COALESCE(NEW.priority, 'normal')),
                NEW.id,
                'platform_calendar_event',
                '/platform/calendar?event_id=' || NEW.id::text,
                'platform',
                NEW.organizer_id,
                NULL,
                v_partner,
                jsonb_build_object('event_id', NEW.id, 'event_type', NEW.event_type),
                'plat_cal:' || NEW.id::text
            );
        END LOOP;
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_platform_calendar_rsvp()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_ev RECORD;
    v_partner UUID;
BEGIN
    SELECT id, title, organizer_id, start_at, target_institute_id
    INTO v_ev FROM public.platform_calendar_events WHERE id = NEW.schedule_id;
    IF v_ev.id IS NULL THEN RETURN NEW; END IF;
    SELECT partner_id INTO v_partner FROM public.platform_users WHERE id = COALESCE(NEW.user_id, v_ev.organizer_id) LIMIT 1;

    IF TG_OP = 'INSERT' AND NEW.user_id IS NOT NULL AND (v_ev.organizer_id IS NULL OR NEW.user_id <> v_ev.organizer_id) THEN
        PERFORM public.fn_emit_notification(
            v_ev.target_institute_id,
            NEW.user_id,
            'Calendar Invite: ' || LEFT(v_ev.title, 75),
            'Starts at ' || TO_CHAR(v_ev.start_at AT TIME ZONE 'Asia/Kolkata', 'DD Mon YYYY, HH12:MI AM'),
            'calendar_invite',
            'Calendar',
            'normal',
            v_ev.id,
            'platform_calendar_event',
            '/platform/calendar?event_id=' || v_ev.id::text,
            'platform',
            v_ev.organizer_id,
            NULL,
            v_partner,
            jsonb_build_object('event_id', v_ev.id),
            'plat_rsvp_inv:' || v_ev.id::text
        );
    ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status AND v_ev.organizer_id IS NOT NULL AND NEW.user_id <> v_ev.organizer_id THEN
        PERFORM public.fn_emit_notification(
            v_ev.target_institute_id,
            v_ev.organizer_id,
            'Calendar RSVP (' || INITCAP(NEW.status) || '): ' || LEFT(v_ev.title, 65),
            COALESCE(NEW.user_name, 'Participant') || ' responded ' || NEW.status || '.',
            'calendar_rsvp',
            'Calendar',
            'normal',
            v_ev.id,
            'platform_calendar_event',
            '/platform/calendar?event_id=' || v_ev.id::text,
            'platform',
            NEW.user_id,
            NEW.user_name,
            v_partner,
            jsonb_build_object('event_id', v_ev.id, 'rsvp_status', NEW.status),
            NULL
        );
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_platform_message()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_sender_name TEXT;
    v_partner UUID;
    v_thread_title TEXT;
    v_rec RECORD;
    v_preview TEXT := LEFT(COALESCE(NULLIF(BTRIM(NEW.content), ''), 'Sent an attachment'), 120);
BEGIN
    SELECT full_name, partner_id INTO v_sender_name, v_partner FROM public.platform_users WHERE id = NEW.sender_id LIMIT 1;
    SELECT title INTO v_thread_title FROM public.platform_message_threads WHERE id = NEW.thread_id LIMIT 1;
    v_sender_name := COALESCE(v_sender_name, 'Team Member');

    FOR v_rec IN
        SELECT platform_user_id FROM public.platform_message_participants
        WHERE thread_id = NEW.thread_id
          AND (NEW.sender_id IS NULL OR platform_user_id <> NEW.sender_id)
    LOOP
        PERFORM public.fn_emit_notification(
            NULL,
            v_rec.platform_user_id,
            COALESCE(NULLIF(BTRIM(v_thread_title), ''), 'Message from ' || v_sender_name),
            v_sender_name || ': ' || v_preview,
            'platform_message',
            'Messaging',
            'normal',
            NEW.thread_id,
            'platform_message_thread',
            '/platform/messages?chat_id=' || NEW.thread_id::text,
            'platform',
            NEW.sender_id,
            v_sender_name,
            v_partner,
            jsonb_build_object('thread_id', NEW.thread_id, 'message_id', NEW.id),
            'plat_msg:' || NEW.thread_id::text
        );
    END LOOP;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_leave_application()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_app_name TEXT;
    v_app_role TEXT;
    v_parent_id UUID;
    v_url TEXT := '/admin/attendance?tab=1&leave_id=' || NEW.id::text;
BEGIN
    SELECT full_name, LOWER(COALESCE(role, 'staff')) INTO v_app_name, v_app_role
    FROM public.profiles WHERE id = NEW.applicant_id LIMIT 1;
    v_app_name := COALESCE(v_app_name, 'User');

    IF TG_OP = 'INSERT' AND LOWER(COALESCE(NEW.status, 'pending')) = 'pending' THEN
        IF NEW.manager_id IS NOT NULL AND NEW.manager_id <> NEW.applicant_id THEN
            PERFORM public.fn_emit_notification(
                NEW.institute_id,
                NEW.manager_id,
                'Leave Approval Requested: ' || v_app_name,
                v_app_name || ' requested leave (' || NEW.start_date::text || ' to ' || NEW.end_date::text || ').',
                'leave_request',
                'Approvals',
                'high',
                NEW.id,
                'leave_application',
                v_url,
                'admin',
                NEW.applicant_id,
                v_app_name,
                NULL,
                jsonb_build_object('leave_id', NEW.id, 'applicant_id', NEW.applicant_id),
                'leave_req:' || NEW.id::text
            );
        END IF;

        PERFORM public.fn_emit_role_notifications(
            NEW.institute_id,
            ARRAY['admin', 'super_admin', 'principal', 'director', 'hr'],
            ARRAY['attendance.leave.approve'],
            'Leave Approval Pending: ' || v_app_name,
            v_app_name || ' applied for leave (' || NEW.start_date::text || ' to ' || NEW.end_date::text || ').',
            'leave_request',
            'Approvals',
            'normal',
            NEW.id,
            'leave_application',
            v_url,
            'admin',
            NEW.applicant_id,
            jsonb_build_object('leave_id', NEW.id, 'applicant_id', NEW.applicant_id)
        );
    ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status
          AND LOWER(COALESCE(NEW.status, '')) IN ('approved', 'rejected', 'cancelled') THEN
        PERFORM public.fn_emit_notification(
            NEW.institute_id,
            NEW.applicant_id,
            'Leave Request ' || INITCAP(NEW.status),
            'Your leave request (' || NEW.start_date::text || ' to ' || NEW.end_date::text || ') was ' || LOWER(NEW.status) ||
                CASE WHEN NULLIF(BTRIM(COALESCE(NEW.remarks, NEW.rejection_reason, '')), '') IS NOT NULL
                    THEN ': ' || LEFT(COALESCE(NEW.remarks, NEW.rejection_reason), 100)
                    ELSE '.' END,
            'leave_decision',
            'Approvals',
            CASE WHEN LOWER(NEW.status) = 'rejected' THEN 'high' ELSE 'normal' END,
            NEW.id,
            'leave_application',
            CASE WHEN v_app_role = 'student' THEN '/student/leave-application?id=' || NEW.id::text ELSE v_url END,
            CASE WHEN v_app_role = 'student' THEN 'student' ELSE 'all' END,
            COALESCE(NEW.approved_by, NEW.reviewed_by, NEW.updated_by),
            NULL,
            NULL,
            jsonb_build_object('leave_id', NEW.id, 'status', NEW.status),
            NULL
        );

        IF v_app_role = 'student' THEN
            FOR v_parent_id IN
                SELECT id FROM public.profiles WHERE institute_id = NEW.institute_id AND ward_student_id = NEW.applicant_id
            LOOP
                PERFORM public.fn_emit_notification(
                    NEW.institute_id,
                    v_parent_id,
                    'Ward Leave ' || INITCAP(NEW.status) || ': ' || v_app_name,
                    v_app_name || '''s leave request (' || NEW.start_date::text || ' to ' || NEW.end_date::text || ') was ' || LOWER(NEW.status) || '.',
                    'leave_decision',
                    'Approvals',
                    'normal',
                    NEW.id,
                    'leave_application',
                    '/student/leave-application?id=' || NEW.id::text,
                    'parent',
                    COALESCE(NEW.approved_by, NEW.reviewed_by),
                    NULL,
                    NULL,
                    jsonb_build_object('leave_id', NEW.id, 'student_id', NEW.applicant_id),
                    NULL
                );
            END LOOP;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_document_approval()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_inst UUID;
    v_url TEXT := '/admin/documents?doc_id=' || NEW.document_id::text;
BEGIN
    BEGIN
        v_inst := NULLIF(NEW.institute_id, '')::uuid;
    EXCEPTION WHEN OTHERS THEN
        v_inst := NULL;
    END;

    IF NEW.approver_id IS NOT NULL
       AND (TG_OP = 'INSERT' OR NEW.approver_id IS DISTINCT FROM OLD.approver_id)
       AND NEW.status IN ('Pending', 'In Review') THEN
        PERFORM public.fn_emit_notification(
            v_inst,
            NEW.approver_id,
            'Document Approval Requested',
            'A document requires your review and approval.',
            'document_approval',
            'Approvals',
            'high',
            NEW.document_id,
            'document_approval',
            v_url,
            'admin',
            NEW.requester_id,
            NULL,
            NULL,
            jsonb_build_object('approval_id', NEW.id, 'document_id', NEW.document_id),
            'doc_appr:' || NEW.id::text
        );
    ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status
          AND NEW.status IN ('Approved', 'Rejected', 'Changes Requested') THEN
        PERFORM public.fn_emit_notification(
            v_inst,
            NEW.requester_id,
            'Document ' || NEW.status,
            'Your submitted document review status is now: ' || NEW.status || '.',
            'document_approval',
            'Approvals',
            CASE WHEN NEW.status = 'Rejected' THEN 'high' ELSE 'normal' END,
            NEW.document_id,
            'document_approval',
            v_url,
            'all',
            NEW.approver_id,
            NULL,
            NULL,
            jsonb_build_object('approval_id', NEW.id, 'document_id', NEW.document_id, 'status', NEW.status),
            NULL
        );
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_space_booking()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_url TEXT := '/admin/space-booking?booking_id=' || NEW.id::text;
    v_req UUID := COALESCE(NEW.requested_by, NEW.created_by);
BEGIN
    IF TG_OP = 'INSERT' AND LOWER(COALESCE(NEW.status, 'pending')) = 'pending' THEN
        PERFORM public.fn_emit_role_notifications(
            NEW.institute_id,
            ARRAY['admin', 'super_admin', 'principal', 'director'],
            ARRAY['campus.space_booking.approve', 'space_booking.approve'],
            'Space Booking Approval Pending: ' || LEFT(NEW.title, 70),
            COALESCE(NEW.organizer_name, 'Staff') || ' requested "' || NEW.title || '" on ' || NEW.booking_date::text || '.',
            'space_booking_request',
            'Approvals',
            'normal',
            NEW.id,
            'space_booking',
            v_url,
            'admin',
            v_req,
            jsonb_build_object('booking_id', NEW.id, 'booking_ref', NEW.booking_ref)
        );
    ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status
          AND LOWER(COALESCE(NEW.status, '')) IN ('approved', 'rejected', 'conflict', 'cancelled')
          AND v_req IS NOT NULL THEN
        PERFORM public.fn_emit_notification(
            NEW.institute_id,
            v_req,
            'Space Booking ' || NEW.status || ': ' || LEFT(NEW.title, 70),
            'Your booking "' || NEW.title || '" (' || NEW.booking_date::text || ') is now ' || NEW.status || '.',
            'space_booking_decision',
            'Approvals',
            CASE WHEN LOWER(NEW.status) IN ('rejected', 'conflict') THEN 'high' ELSE 'normal' END,
            NEW.id,
            'space_booking',
            v_url,
            'all',
            COALESCE(NEW.approved_by, NEW.updated_by),
            NULL,
            NULL,
            jsonb_build_object('booking_id', NEW.id, 'status', NEW.status),
            NULL
        );
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_notice_lifecycle()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_url TEXT := '/admin/notices?notice_id=' || NEW.id::text;
    v_creator UUID := COALESCE(NEW.created_by, NEW.author_id);
BEGIN
    IF (TG_OP = 'INSERT' OR NEW.status IS DISTINCT FROM OLD.status OR NEW.approval_status IS DISTINCT FROM OLD.approval_status)
       AND (LOWER(COALESCE(NEW.status, '')) = 'pending_approval' OR LOWER(COALESCE(NEW.approval_status, '')) = 'pending_approval') THEN
        PERFORM public.fn_emit_role_notifications(
            NEW.institute_id,
            ARRAY['admin', 'super_admin', 'principal', 'director'],
            ARRAY['notices.feature.publish_approve'],
            'Notice Approval Requested: ' || LEFT(NEW.title, 70),
            'Notice "' || NEW.title || '" requires approval before publishing.',
            'notice_approval',
            'Approvals',
            'high',
            NEW.id,
            'notice',
            v_url,
            'admin',
            v_creator,
            jsonb_build_object('notice_id', NEW.id)
        );
    ELSIF TG_OP = 'UPDATE' AND NEW.approval_status IS DISTINCT FROM OLD.approval_status
          AND LOWER(COALESCE(NEW.approval_status, '')) IN ('approved', 'rejected', 'changes_requested')
          AND v_creator IS NOT NULL THEN
        PERFORM public.fn_emit_notification(
            NEW.institute_id,
            v_creator,
            'Notice ' || INITCAP(REPLACE(NEW.approval_status, '_', ' ')) || ': ' || LEFT(NEW.title, 70),
            'Notice "' || NEW.title || '" approval decision: ' || NEW.approval_status || '.',
            'notice_approval',
            'Announcement',
            CASE WHEN LOWER(NEW.approval_status) = 'rejected' THEN 'high' ELSE 'normal' END,
            NEW.id,
            'notice',
            v_url,
            'all',
            COALESCE(NEW.approved_by, NEW.updated_by),
            NULL,
            NULL,
            jsonb_build_object('notice_id', NEW.id, 'approval_status', NEW.approval_status),
            NULL
        );
    END IF;

    IF (TG_OP = 'INSERT' AND LOWER(COALESCE(NEW.status, '')) = 'published')
       OR (TG_OP = 'UPDATE' AND LOWER(COALESCE(NEW.status, '')) = 'published' AND LOWER(COALESCE(OLD.status, '')) <> 'published') THEN
        PERFORM public.fn_emit_notification(
            NEW.institute_id,
            NULL,
            'Notice: ' || LEFT(NEW.title, 85),
            LEFT(COALESCE(NULLIF(BTRIM(NEW.summary), ''), NULLIF(BTRIM(NEW.content), ''), NEW.title), 180),
            'announcement',
            'Announcement',
            LOWER(COALESCE(NEW.priority, 'normal')),
            NEW.id,
            'notice',
            v_url,
            'all',
            v_creator,
            NULL,
            NULL,
            jsonb_build_object('notice_id', NEW.id, 'target_scope', NEW.target_scope),
            NULL
        );
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_support_ticket()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_is_plat BOOLEAN := (LOWER(COALESCE(NEW.source_portal, '')) = 'platform' OR NEW.institute_id IS NULL);
    v_url TEXT := CASE WHEN v_is_plat THEN '/platform/tickets?ticket_id=' ELSE '/admin/tickets?ticket_id=' END || NEW.id::text;
    v_scope TEXT := CASE WHEN v_is_plat THEN 'platform' ELSE 'admin' END;
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.assigned_to_id IS NOT NULL THEN
            PERFORM public.fn_emit_notification(
                NEW.institute_id,
                NEW.assigned_to_id,
                'Ticket Assigned [' || NEW.ticket_code || ']: ' || LEFT(NEW.subject, 70),
                COALESCE(NULLIF(BTRIM(NEW.description), ''), NEW.subject),
                'ticket',
                'Support',
                LOWER(COALESCE(NEW.priority, 'normal')),
                NEW.id,
                'it_support_ticket',
                v_url,
                v_scope,
                NEW.requested_by_id,
                NULL,
                NULL,
                jsonb_build_object('ticket_id', NEW.id, 'ticket_code', NEW.ticket_code),
                NULL
            );
        ELSE
            PERFORM public.fn_emit_role_notifications(
                NEW.institute_id,
                ARRAY['admin', 'super_admin', 'it_support'],
                ARRAY['support.tickets.manage', 'tickets.screen.main.view', 'platform.tickets.manage'],
                'New Support Ticket [' || NEW.ticket_code || ']',
                NEW.subject,
                'ticket',
                'Support',
                LOWER(COALESCE(NEW.priority, 'normal')),
                NEW.id,
                'it_support_ticket',
                v_url,
                v_scope,
                NEW.requested_by_id,
                jsonb_build_object('ticket_id', NEW.id, 'ticket_code', NEW.ticket_code)
            );
        END IF;
    ELSIF TG_OP = 'UPDATE' THEN
        IF NEW.assigned_to_id IS NOT NULL AND NEW.assigned_to_id IS DISTINCT FROM OLD.assigned_to_id THEN
            PERFORM public.fn_emit_notification(
                NEW.institute_id,
                NEW.assigned_to_id,
                'Ticket Assigned [' || NEW.ticket_code || ']: ' || LEFT(NEW.subject, 70),
                COALESCE(NULLIF(BTRIM(NEW.description), ''), NEW.subject),
                'ticket',
                'Support',
                LOWER(COALESCE(NEW.priority, 'normal')),
                NEW.id,
                'it_support_ticket',
                v_url,
                v_scope,
                NEW.updated_by,
                NULL,
                NULL,
                jsonb_build_object('ticket_id', NEW.id, 'ticket_code', NEW.ticket_code),
                NULL
            );
        END IF;

        IF NEW.escalated_to_platform_user_id IS NOT NULL AND NEW.escalated_to_platform_user_id IS DISTINCT FROM OLD.escalated_to_platform_user_id THEN
            PERFORM public.fn_emit_notification(
                NEW.institute_id,
                NEW.escalated_to_platform_user_id,
                'Escalated Ticket [' || NEW.ticket_code || ']: ' || LEFT(NEW.subject, 65),
                COALESCE(NULLIF(BTRIM(NEW.description), ''), NEW.subject),
                'ticket',
                'Support',
                'high',
                NEW.id,
                'it_support_ticket',
                '/platform/tickets?ticket_id=' || NEW.id::text,
                'platform',
                NEW.updated_by,
                NULL,
                NULL,
                jsonb_build_object('ticket_id', NEW.id, 'ticket_code', NEW.ticket_code),
                NULL
            );
        END IF;

        IF NEW.status IS DISTINCT FROM OLD.status AND NEW.requested_by_id IS NOT NULL
           AND (NEW.updated_by IS NULL OR NEW.requested_by_id <> NEW.updated_by) THEN
            PERFORM public.fn_emit_notification(
                NEW.institute_id,
                NEW.requested_by_id,
                'Ticket ' || NEW.status || ' [' || NEW.ticket_code || ']',
                NEW.subject || CASE WHEN NULLIF(BTRIM(COALESCE(NEW.resolution_summary, '')), '') IS NOT NULL
                    THEN ' — ' || LEFT(NEW.resolution_summary, 110) ELSE '' END,
                'ticket',
                'Support',
                'normal',
                NEW.id,
                'it_support_ticket',
                v_url,
                'all',
                NEW.updated_by,
                NULL,
                NULL,
                jsonb_build_object('ticket_id', NEW.id, 'status', NEW.status),
                NULL
            );
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_support_access_approval()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_inst_id UUID;
BEGIN
    SELECT institute_id INTO v_inst_id FROM public.support_sessions WHERE id = NEW.session_id LIMIT 1;
    IF TG_OP = 'INSERT' AND NEW.status = 'pending' AND v_inst_id IS NOT NULL THEN
        PERFORM public.fn_emit_role_notifications(
            v_inst_id,
            ARRAY['admin', 'super_admin', 'principal'],
            ARRAY['alerts_notifications.screen.main.view'],
            'Support Access Approval Requested',
            'Platform support requested temporary remote access approval.',
            'support_access_approval',
            'Approvals',
            'high',
            NEW.session_id,
            'support_access_approval',
            '/admin/alerts-notifications',
            'admin',
            NEW.requested_by,
            jsonb_build_object('session_id', NEW.session_id, 'approval_id', NEW.id)
        );
    ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status AND NEW.status IN ('approved', 'rejected') THEN
        PERFORM public.fn_emit_notification(
            v_inst_id,
            NEW.requested_by,
            'Support Access ' || INITCAP(NEW.status),
            COALESCE(NULLIF(BTRIM(NEW.decision_note), ''), 'Your support session request has been ' || NEW.status || '.'),
            'support_access_approval',
            'Approvals',
            CASE WHEN NEW.status = 'rejected' THEN 'high' ELSE 'normal' END,
            NEW.session_id,
            'support_session',
            '/platform/support-sessions/' || NEW.session_id::text,
            'platform',
            NEW.approved_by,
            NULL,
            NULL,
            jsonb_build_object('session_id', NEW.session_id, 'status', NEW.status),
            NULL
        );
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_student_fee_invoice()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_parent_id UUID;
    v_student_name TEXT;
    v_url TEXT := '/student/fees?invoice_id=' || NEW.id::text;
    v_should_notify BOOLEAN := FALSE;
    v_title TEXT;
    v_msg TEXT;
    v_prio TEXT := 'normal';
BEGIN
    IF COALESCE(NEW.balance_amount, 0) <= 0 THEN RETURN NEW; END IF;

    IF TG_OP = 'INSERT' AND LOWER(COALESCE(NEW.status, 'pending')) IN ('pending', 'overdue', 'partially paid') THEN
        v_should_notify := TRUE;
        v_title := 'Fee Pending: ' || COALESCE(NULLIF(NEW.title, ''), NEW.invoice_number);
        v_msg := 'Invoice ' || NEW.invoice_number || ' has pending balance INR ' || ROUND(NEW.balance_amount, 2)::text || ' (Due ' || NEW.due_date::text || ').';
        IF LOWER(COALESCE(NEW.status, '')) = 'overdue' THEN v_prio := 'high'; END IF;
    ELSIF TG_OP = 'UPDATE' AND LOWER(COALESCE(NEW.status, '')) = 'overdue' AND LOWER(COALESCE(OLD.status, '')) <> 'overdue' THEN
        v_should_notify := TRUE;
        v_title := 'Fee Overdue: ' || COALESCE(NULLIF(NEW.title, ''), NEW.invoice_number);
        v_msg := 'Invoice ' || NEW.invoice_number || ' is overdue with balance INR ' || ROUND(NEW.balance_amount, 2)::text || '.';
        v_prio := 'high';
    END IF;

    IF NOT v_should_notify THEN RETURN NEW; END IF;

    SELECT full_name INTO v_student_name FROM public.profiles WHERE id = NEW.student_id LIMIT 1;
    PERFORM public.fn_emit_notification(
        NEW.institute_id,
        NEW.student_id,
        v_title,
        v_msg,
        CASE WHEN v_prio = 'high' THEN 'fee_overdue' ELSE 'fee_pending' END,
        'Payments',
        v_prio,
        NEW.id,
        'student_fee_invoice',
        v_url,
        'student',
        NULL,
        NULL,
        NULL,
        jsonb_build_object('invoice_id', NEW.id, 'invoice_number', NEW.invoice_number, 'balance_amount', NEW.balance_amount),
        'fee_due:' || NEW.id::text || ':' || LOWER(COALESCE(NEW.status, 'pending'))
    );

    FOR v_parent_id IN
        SELECT id FROM public.profiles WHERE institute_id = NEW.institute_id AND ward_student_id = NEW.student_id
    LOOP
        PERFORM public.fn_emit_notification(
            NEW.institute_id,
            v_parent_id,
            v_title || COALESCE(' (' || v_student_name || ')', ''),
            v_msg,
            CASE WHEN v_prio = 'high' THEN 'fee_overdue' ELSE 'fee_pending' END,
            'Payments',
            v_prio,
            NEW.id,
            'student_fee_invoice',
            v_url,
            'parent',
            NULL,
            NULL,
            NULL,
            jsonb_build_object('invoice_id', NEW.id, 'student_id', NEW.student_id, 'balance_amount', NEW.balance_amount),
            'fee_due_parent:' || NEW.id::text || ':' || v_parent_id::text
        );
    END LOOP;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_payment_intent()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_parent_id UUID;
    v_amount NUMERIC := COALESCE(NEW.total_amount_paise, 0) / 100.0;
    v_url TEXT := '/student/fees' || CASE WHEN NEW.invoice_id IS NOT NULL THEN '?invoice_id=' || NEW.invoice_id::text ELSE '' END;
BEGIN
    IF TG_OP = 'UPDATE' AND NEW.status IS NOT DISTINCT FROM OLD.status THEN
        RETURN NEW;
    END IF;

    IF UPPER(COALESCE(NEW.status, '')) IN ('AWAITING_VERIFICATION', 'PENDING_VERIFICATION') THEN
        PERFORM public.fn_emit_role_notifications(
            NEW.institute_id,
            ARRAY['admin', 'super_admin', 'accountant', 'finance'],
            ARRAY['payments.approve', 'fees.manage'],
            'Payment Approval Pending: ' || NEW.intent_reference,
            'Payment of INR ' || ROUND(v_amount, 2)::text || COALESCE(' (UTR ' || NEW.utr_number || ')', '') || ' is awaiting verification.',
            'payment_verification',
            'Payments',
            'high',
            NEW.id,
            'payment_intent',
            '/admin/payments?tab=approvals&intent_id=' || NEW.id::text,
            'admin',
            NEW.student_id,
            jsonb_build_object('intent_id', NEW.id, 'invoice_id', NEW.invoice_id, 'tab', 'approvals')
        );
    ELSIF UPPER(COALESCE(NEW.status, '')) IN ('VERIFIED_SUCCESS', 'COMPLETED', 'REJECTED', 'FAILED') THEN
        PERFORM public.fn_emit_notification(
            NEW.institute_id,
            NEW.student_id,
            CASE WHEN UPPER(NEW.status) IN ('VERIFIED_SUCCESS', 'COMPLETED') THEN 'Payment Approved & Confirmed' ELSE 'Payment Verification Failed' END,
            'Payment ' || NEW.intent_reference || ' (INR ' || ROUND(v_amount, 2)::text || ') is ' || NEW.status || '.',
            'payment_received',
            'Payments',
            CASE WHEN UPPER(NEW.status) IN ('REJECTED', 'FAILED') THEN 'high' ELSE 'normal' END,
            COALESCE(NEW.invoice_id, NEW.id),
            'payment_intent',
            v_url,
            'student',
            NULL,
            NULL,
            NULL,
            jsonb_build_object('intent_id', NEW.id, 'invoice_id', NEW.invoice_id, 'status', NEW.status),
            NULL
        );

        FOR v_parent_id IN
            SELECT id FROM public.profiles WHERE institute_id = NEW.institute_id AND ward_student_id = NEW.student_id
        LOOP
            PERFORM public.fn_emit_notification(
                NEW.institute_id,
                v_parent_id,
                CASE WHEN UPPER(NEW.status) IN ('VERIFIED_SUCCESS', 'COMPLETED') THEN 'Ward Fee Payment Confirmed' ELSE 'Ward Payment Failed' END,
                'Payment ' || NEW.intent_reference || ' (INR ' || ROUND(v_amount, 2)::text || ') is ' || NEW.status || '.',
                'payment_received',
                'Payments',
                CASE WHEN UPPER(NEW.status) IN ('REJECTED', 'FAILED') THEN 'high' ELSE 'normal' END,
                COALESCE(NEW.invoice_id, NEW.id),
                'payment_intent',
                v_url,
                'parent',
                NULL,
                NULL,
                NULL,
                jsonb_build_object('intent_id', NEW.id, 'invoice_id', NEW.invoice_id, 'status', NEW.status),
                NULL
            );
        END LOOP;
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_hostel_leave_outing()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_student_name TEXT;
    v_parent_id UUID;
BEGIN
    SELECT full_name INTO v_student_name FROM public.profiles WHERE id = NEW.student_id LIMIT 1;
    v_student_name := COALESCE(v_student_name, 'Student');

    IF TG_OP = 'INSERT' AND LOWER(COALESCE(NEW.status, 'pending')) = 'pending' THEN
        PERFORM public.fn_emit_role_notifications(
            NEW.institute_id,
            ARRAY['admin', 'super_admin', 'warden', 'hostel_admin'],
            ARRAY['hostel.approve', 'hostel.manage'],
            'Hostel Leave/Outing Approval: ' || v_student_name,
            v_student_name || ' requested ' || COALESCE(NEW.request_type, 'OUTING') || ' (' || NEW.request_number || ').',
            'hostel_outing',
            'Approvals',
            'normal',
            NEW.id,
            'hostel_leave_outing_request',
            '/admin/hostel?tab=outing&id=' || NEW.id::text,
            'admin',
            NEW.student_id,
            jsonb_build_object('request_id', NEW.id, 'request_number', NEW.request_number)
        );
    ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status
          AND LOWER(COALESCE(NEW.status, '')) IN ('approved', 'rejected', 'cancelled') THEN
        PERFORM public.fn_emit_notification(
            NEW.institute_id,
            NEW.student_id,
            'Hostel ' || INITCAP(COALESCE(NEW.request_type, 'Outing')) || ' ' || INITCAP(NEW.status),
            'Request ' || NEW.request_number || ' was ' || LOWER(NEW.status) || '.',
            'hostel_outing',
            'Approvals',
            CASE WHEN LOWER(NEW.status) = 'rejected' THEN 'high' ELSE 'normal' END,
            NEW.id,
            'hostel_leave_outing_request',
            '/student/leave-application?id=' || NEW.id::text,
            'student',
            NEW.approved_by,
            NULL,
            NULL,
            jsonb_build_object('request_id', NEW.id, 'status', NEW.status),
            NULL
        );

        FOR v_parent_id IN
            SELECT id FROM public.profiles WHERE institute_id = NEW.institute_id AND ward_student_id = NEW.student_id
        LOOP
            PERFORM public.fn_emit_notification(
                NEW.institute_id,
                v_parent_id,
                'Ward Hostel Request ' || INITCAP(NEW.status) || ': ' || v_student_name,
                v_student_name || '''s hostel request ' || NEW.request_number || ' was ' || LOWER(NEW.status) || '.',
                'hostel_outing',
                'Approvals',
                'normal',
                NEW.id,
                'hostel_leave_outing_request',
                '/student/leave-application?id=' || NEW.id::text,
                'parent',
                NEW.approved_by,
                NULL,
                NULL,
                jsonb_build_object('request_id', NEW.id, 'student_id', NEW.student_id),
                NULL
            );
        END LOOP;
    END IF;
    RETURN NEW;
END;
$$;

-- 11. Attach triggers cleanly
DO $$
BEGIN
    IF to_regclass('public.work_item_assignees') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_work_item_assignee ON public.work_item_assignees;
        CREATE TRIGGER trg_notif_work_item_assignee AFTER INSERT ON public.work_item_assignees
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_work_item_assignee();
    END IF;

    IF to_regclass('public.work_items') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_work_item_lifecycle ON public.work_items;
        CREATE TRIGGER trg_notif_work_item_lifecycle AFTER INSERT OR UPDATE ON public.work_items
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_work_item_lifecycle();
    END IF;

    IF to_regclass('public.work_item_comments') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_work_item_comment ON public.work_item_comments;
        CREATE TRIGGER trg_notif_work_item_comment AFTER INSERT ON public.work_item_comments
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_work_item_comment();
    END IF;

    IF to_regclass('public.platform_work_items') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_platform_work_item ON public.platform_work_items;
        CREATE TRIGGER trg_notif_platform_work_item AFTER INSERT OR UPDATE ON public.platform_work_items
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_platform_work_item();
    END IF;

    IF to_regclass('public.platform_work_comments') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_platform_work_comment ON public.platform_work_comments;
        CREATE TRIGGER trg_notif_platform_work_comment AFTER INSERT ON public.platform_work_comments
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_platform_work_comment();
    END IF;

    IF to_regclass('public.schedule_participants') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_schedule_participant ON public.schedule_participants;
        CREATE TRIGGER trg_notif_schedule_participant AFTER INSERT ON public.schedule_participants
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_schedule_participant();
    END IF;

    IF to_regclass('public.platform_calendar_events') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_platform_calendar_event ON public.platform_calendar_events;
        CREATE TRIGGER trg_notif_platform_calendar_event AFTER INSERT ON public.platform_calendar_events
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_platform_calendar_event();
    END IF;

    IF to_regclass('public.platform_calendar_rsvps') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_platform_calendar_rsvp ON public.platform_calendar_rsvps;
        CREATE TRIGGER trg_notif_platform_calendar_rsvp AFTER INSERT OR UPDATE ON public.platform_calendar_rsvps
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_platform_calendar_rsvp();
    END IF;

    IF to_regclass('public.platform_messages') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_platform_message ON public.platform_messages;
        CREATE TRIGGER trg_notif_platform_message AFTER INSERT ON public.platform_messages
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_platform_message();
    END IF;

    IF to_regclass('public.leave_applications') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_leave_application ON public.leave_applications;
        CREATE TRIGGER trg_notif_leave_application AFTER INSERT OR UPDATE ON public.leave_applications
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_leave_application();
    END IF;

    IF to_regclass('public.document_approvals') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_document_approval ON public.document_approvals;
        CREATE TRIGGER trg_notif_document_approval AFTER INSERT OR UPDATE ON public.document_approvals
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_document_approval();
    END IF;

    IF to_regclass('public.space_bookings') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_space_booking ON public.space_bookings;
        CREATE TRIGGER trg_notif_space_booking AFTER INSERT OR UPDATE ON public.space_bookings
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_space_booking();
    END IF;

    IF to_regclass('public.notices') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_notice_lifecycle ON public.notices;
        CREATE TRIGGER trg_notif_notice_lifecycle AFTER INSERT OR UPDATE ON public.notices
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_notice_lifecycle();
    END IF;

    IF to_regclass('public.it_support_tickets') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_support_ticket ON public.it_support_tickets;
        CREATE TRIGGER trg_notif_support_ticket AFTER INSERT OR UPDATE ON public.it_support_tickets
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_support_ticket();
    END IF;

    IF to_regclass('public.support_access_approvals') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_support_access_approval ON public.support_access_approvals;
        CREATE TRIGGER trg_notif_support_access_approval AFTER INSERT OR UPDATE ON public.support_access_approvals
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_support_access_approval();
    END IF;

    IF to_regclass('public.student_fee_invoices') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_student_fee_invoice ON public.student_fee_invoices;
        CREATE TRIGGER trg_notif_student_fee_invoice AFTER INSERT OR UPDATE ON public.student_fee_invoices
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_student_fee_invoice();
    END IF;

    IF to_regclass('public.payment_intents') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_payment_intent ON public.payment_intents;
        CREATE TRIGGER trg_notif_payment_intent AFTER INSERT OR UPDATE ON public.payment_intents
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_payment_intent();
    END IF;

    IF to_regclass('public.hostel_leave_outing_requests') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_hostel_leave_outing ON public.hostel_leave_outing_requests;
        CREATE TRIGGER trg_notif_hostel_leave_outing AFTER INSERT OR UPDATE ON public.hostel_leave_outing_requests
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_hostel_leave_outing();
    END IF;
END $$;

COMMIT;
