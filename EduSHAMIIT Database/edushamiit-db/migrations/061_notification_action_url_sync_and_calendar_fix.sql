BEGIN;

-- ============================================================================
-- Migration 061: Notification Action URL Column Support, Live Entity Sync &
-- Deep-Link Fixes Across Partner Portal & Tenant Institutes
-- ============================================================================

-- 1. Ensure platform_notifications also carries an explicit action_url slug/route
ALTER TABLE public.platform_notifications
    ADD COLUMN IF NOT EXISTS action_url TEXT;

-- 2. Upgrade fn_resolve_notification_action_url to fix Leave & Permissions tab (tab=2)
--    for both platform/partner and admin portals plus announcement notice_id deep links.
CREATE OR REPLACE FUNCTION public.fn_resolve_notification_action_url(
    p_reference_type TEXT,
    p_reference_id UUID DEFAULT NULL::uuid,
    p_type TEXT DEFAULT NULL::text,
    p_category TEXT DEFAULT NULL::text,
    p_portal_scope TEXT DEFAULT 'all'::text,
    p_metadata JSONB DEFAULT '{}'::jsonb
) RETURNS TEXT
LANGUAGE plpgsql
STABLE
AS $function$
DECLARE
    v_ref_type TEXT := LOWER(TRIM(COALESCE(p_reference_type, '')));
    v_type TEXT := LOWER(TRIM(COALESCE(p_type, '')));
    v_cat TEXT := LOWER(TRIM(COALESCE(p_category, '')));
    v_scope TEXT := LOWER(TRIM(COALESCE(p_portal_scope, 'all')));
    v_ref TEXT := COALESCE(p_reference_id::text, NULLIF(TRIM(COALESCE(p_metadata->>'entity_id', '')), ''));
    v_tab TEXT := NULLIF(TRIM(COALESCE(p_metadata->>'tab', '')), '');
BEGIN
    IF NULLIF(TRIM(COALESCE(p_metadata->>'action_url', '')), '') IS NOT NULL THEN
        RETURN TRIM(p_metadata->>'action_url');
    END IF;

    IF v_scope = 'platform' THEN
        IF v_ref_type IN ('platform_work_item', 'platform_work_comment', 'work_item') OR v_type IN ('work_assigned', 'work_updated', 'work_comment', 'work_approval') THEN
            RETURN '/platform/work/board' || CASE WHEN v_ref IS NOT NULL THEN '?item_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_calendar_event', 'platform_calendar_rsvp', 'schedule', 'calendar_event') OR v_type IN ('calendar_schedule', 'calendar_invite', 'calendar_rsvp') THEN
            RETURN '/platform/calendar' || CASE WHEN v_ref IS NOT NULL THEN '?event_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_message_thread', 'platform_message', 'message') OR v_type IN ('platform_message', 'message', 'direct_message') THEN
            RETURN '/platform/messages' || CASE WHEN v_ref IS NOT NULL THEN '?chat_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('module_request') OR v_type = 'module_request' THEN
            RETURN '/platform/modules';
        ELSIF v_ref_type IN ('data_deletion_request', 'backup_record') OR v_type IN ('data_deletion', 'backup_failed') THEN
            RETURN '/platform/data-backups';
        ELSIF v_ref_type IN ('it_support_ticket', 'ticket', 'support_ticket') OR v_type IN ('ticket', 'support_ticket') THEN
            RETURN '/platform/tickets' || CASE WHEN v_ref IS NOT NULL THEN '?ticket_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('support_session', 'support_access_approval') THEN
            RETURN '/platform/support-sessions' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('institute', 'partner', 'partner_onboarded', 'partner_status_updated') THEN
            RETURN '/platform/institutes' || CASE WHEN v_ref IS NOT NULL THEN '/' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('leave_application', 'leave') OR v_type IN ('leave_request', 'leave_decision') THEN
            RETURN '/admin/attendance?tab=2' || CASE WHEN v_ref IS NOT NULL THEN '&leave_id=' || v_ref ELSE '' END;
        ELSIF v_ref_type IN ('platform_announcement', 'announcement', 'notice') OR v_cat = 'announcement' THEN
            RETURN '/platform/announcements' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
        ELSIF v_cat IN ('infrastructure', 'infra') OR v_ref_type IN ('infra_alert', 'container_metric') THEN
            RETURN '/platform/infra';
        ELSIF v_cat IN ('compliance', 'dpdp') OR v_ref_type IN ('dpdp_incident', 'compliance_document') THEN
            RETURN '/platform/compliance/documents';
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
        RETURN '/admin/attendance?tab=2' || CASE WHEN v_ref IS NOT NULL THEN '&leave_id=' || v_ref ELSE '' END;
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
    ELSIF v_ref_type IN ('hostel_leave_outing_request', 'hostel_outing', 'hostel_complaint', 'hostel_refund') THEN
        RETURN '/admin/hostel' || CASE WHEN v_tab IS NOT NULL THEN '?tab=' || v_tab ELSE CASE WHEN v_ref_type IN ('hostel_leave_outing_request', 'hostel_outing') THEN '?tab=outing' ELSE '' END END;
    ELSIF v_ref_type IN ('library_request', 'book_loan') THEN
        RETURN '/admin/library';
    ELSIF v_ref_type IN ('transport', 'route', 'trip', 'vehicle_live_alert') OR v_cat IN ('transport', 'trip_updates', 'delays', 'route_changes') THEN
        RETURN '/admin/vehicle-dashboard' || CASE WHEN v_ref IS NOT NULL THEN '?trip_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('notice', 'announcement') OR v_cat IN ('announcement', 'notice') OR v_type IN ('announcement', 'notice', 'notice_approval') THEN
        RETURN '/admin/notices' || CASE WHEN v_ref IS NOT NULL THEN '?notice_id=' || v_ref ELSE '' END;
    ELSIF v_ref_type IN ('student_fee_invoice', 'payment_intent', 'fee', 'voucher', 'budget', 'salary_advance') OR v_cat IN ('payments', 'finance') OR v_type IN ('fee_pending', 'fee_overdue', 'payment_received', 'payment_verification', 'voucher_approval') THEN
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
$function$;

-- 3. Backfill stale leave tab and missing action_url values
UPDATE public.notifications
SET action_url = REPLACE(action_url, '?tab=1&leave_id=', '?tab=2&leave_id='),
    updated_at = NOW()
WHERE action_url LIKE '%/attendance?tab=1&leave_id=%';

UPDATE public.notifications
SET action_url = public.fn_resolve_notification_action_url(
        reference_type, reference_id, type, category, portal_scope, metadata
    )
WHERE NULLIF(BTRIM(COALESCE(action_url, '')), '') IS NULL;

-- 4. Preserve exact 11-arg signature of fn_platform_inbox_notifications for EduSHAMIIT
--    while adding action_url search & sorting.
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
        WHERE (v_search IS NULL
               OR LOWER(s.title) LIKE '%' || v_search || '%'
               OR LOWER(s.message) LIKE '%' || v_search || '%'
               OR LOWER(COALESCE(s.action_url, '')) LIKE '%' || v_search || '%')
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
        WHERE (v_search IS NULL
               OR LOWER(s.title) LIKE '%' || v_search || '%'
               OR LOWER(s.message) LIKE '%' || v_search || '%'
               OR LOWER(COALESCE(s.action_url, '')) LIKE '%' || v_search || '%')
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
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'action_url' AND UPPER(COALESCE(p_sort_dir, 'DESC')) = 'ASC' THEN s.action_url END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'action_url' AND UPPER(COALESCE(p_sort_dir, 'DESC')) <> 'ASC' THEN s.action_url END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'priority' AND UPPER(COALESCE(p_sort_dir, 'DESC')) = 'ASC' THEN s.priority END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'priority' AND UPPER(COALESCE(p_sort_dir, 'DESC')) <> 'ASC' THEN s.priority END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'status' AND UPPER(COALESCE(p_sort_dir, 'DESC')) = 'ASC' THEN s.status END ASC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) = 'status' AND UPPER(COALESCE(p_sort_dir, 'DESC')) <> 'ASC' THEN s.status END DESC,
            CASE WHEN LOWER(COALESCE(p_sort_by, 'created_at')) NOT IN ('title', 'category', 'action_url', 'priority', 'status') AND UPPER(COALESCE(p_sort_dir, 'DESC')) = 'ASC' THEN s.created_at END ASC,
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

-- 5. Keep fn_platform_list_notifications returning action_url while preserving partner isolation args
CREATE OR REPLACE FUNCTION public.fn_platform_list_notifications(
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
AS $function$
    SELECT jsonb_build_object(
        'notifications', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', pn.id,
                'title', pn.title,
                'message', pn.message,
                'category', pn.category,
                'severity', pn.severity,
                'target_scope', pn.target_scope,
                'target_institute_ids', to_jsonb(pn.target_institute_ids),
                'channels', to_jsonb(pn.channels),
                'status', pn.status,
                'action_url', COALESCE(NULLIF(BTRIM(pn.action_url), ''), '/platform/notifications'),
                'partner_id', pn.partner_id,
                'sent_at', pn.sent_at,
                'created_at', pn.created_at,
                'delivered_count', (SELECT COUNT(*) FROM public.platform_notification_deliveries d WHERE d.notification_id = pn.id AND d.delivery_status IN ('sent', 'delivered', 'read')),
                'failed_count', (SELECT COUNT(*) FROM public.platform_notification_deliveries d WHERE d.notification_id = pn.id AND d.delivery_status = 'failed')
            ) ORDER BY pn.created_at DESC)
            FROM public.platform_notifications pn
            WHERE p_is_root = TRUE
               OR (p_partner_id IS NOT NULL AND pn.partner_id = p_partner_id)
               OR (
                   p_partner_id IS NOT NULL
                   AND COALESCE(ARRAY_LENGTH(pn.target_institute_ids, 1), 0) > 0
                   AND EXISTS (
                       SELECT 1 FROM public.institutes si
                       WHERE si.id = ANY(pn.target_institute_ids) AND si.partner_id = p_partner_id
                   )
               )
            LIMIT 100
        ), '[]'::jsonb),
        'templates', COALESCE((SELECT jsonb_agg(row_to_json(t) ORDER BY t.code) FROM public.platform_notification_templates t), '[]'::jsonb)
    );
$function$;

-- 6. Keep existing notifications synchronized when source entities are updated, cancelled, completed, or deleted
CREATE OR REPLACE FUNCTION public.fn_trg_notif_platform_calendar_event()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_uid UUID;
    v_partner UUID;
    v_msg TEXT;
    v_is_closed BOOLEAN;
BEGIN
    IF TG_OP = 'DELETE' THEN
        UPDATE public.notifications
        SET status = 'Resolved',
            is_read = TRUE,
            read_at = COALESCE(read_at, NOW()),
            metadata = COALESCE(metadata, '{}'::jsonb) || jsonb_build_object('entity_deleted', TRUE, 'entity_status', 'deleted'),
            updated_at = NOW()
        WHERE reference_id = OLD.id
          AND reference_type IN ('platform_calendar_event', 'schedule', 'calendar_event');
        RETURN OLD;
    END IF;

    v_partner := COALESCE(
        NULLIF(TRIM(COALESCE(to_jsonb(NEW)->>'partner_id', '')), '')::uuid,
        (SELECT partner_id FROM public.platform_users WHERE id = NEW.organizer_id LIMIT 1)
    );
    v_msg := TRIM(NEW.title) || ' (' || TO_CHAR(NEW.start_at AT TIME ZONE 'Asia/Kolkata', 'DD Mon, HH12:MI AM') || ')';
    v_is_closed := ((to_jsonb(NEW)->>'deleted_at') IS NOT NULL) OR LOWER(COALESCE(NEW.status, '')) IN ('cancelled', 'completed');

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
                jsonb_build_object('event_id', NEW.id, 'event_type', NEW.event_type, 'entity_status', COALESCE(NEW.status, 'scheduled')),
                'plat_cal:' || NEW.id::text
            );
        END LOOP;
    ELSIF TG_OP = 'UPDATE' THEN
        UPDATE public.notifications
        SET title = 'Platform Calendar Event: ' || LEFT(NEW.title, 75),
            message = v_msg,
            body = v_msg,
            status = CASE WHEN v_is_closed THEN 'Resolved' ELSE status END,
            is_read = CASE WHEN v_is_closed THEN TRUE ELSE is_read END,
            read_at = CASE WHEN v_is_closed THEN COALESCE(read_at, NOW()) ELSE read_at END,
            metadata = COALESCE(metadata, '{}'::jsonb) || jsonb_build_object(
                'entity_status', COALESCE(NEW.status, 'scheduled'),
                'entity_deleted', ((to_jsonb(NEW)->>'deleted_at') IS NOT NULL)
            ),
            updated_at = NOW()
        WHERE reference_id = NEW.id
          AND reference_type IN ('platform_calendar_event', 'schedule', 'calendar_event');
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_trg_notif_entity_lifecycle_sync()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_entity_id UUID;
    v_deleted BOOLEAN := FALSE;
    v_status TEXT := '';
    v_is_closed BOOLEAN := FALSE;
    v_new_j JSONB;
BEGIN
    IF TG_OP = 'DELETE' THEN
        v_entity_id := OLD.id;
        v_deleted := TRUE;
        v_status := 'deleted';
        v_is_closed := TRUE;
    ELSE
        v_entity_id := NEW.id;
        v_new_j := to_jsonb(NEW);
        v_deleted := (v_new_j->>'deleted_at') IS NOT NULL;
        v_status := LOWER(COALESCE(v_new_j->>'status', ''));
        v_is_closed := v_deleted OR v_status IN ('cancelled', 'completed', 'done', 'closed', 'resolved');
    END IF;

    IF v_entity_id IS NOT NULL AND v_is_closed THEN
        UPDATE public.notifications
        SET status = 'Resolved',
            is_read = TRUE,
            read_at = COALESCE(read_at, NOW()),
            metadata = COALESCE(metadata, '{}'::jsonb) || jsonb_build_object('entity_deleted', v_deleted, 'entity_status', v_status),
            updated_at = NOW()
        WHERE reference_id = v_entity_id
          AND reference_type = ANY(TG_ARGV);
    END IF;

    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;

DO $$
BEGIN
    IF to_regclass('public.platform_calendar_events') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_platform_calendar_event ON public.platform_calendar_events;
        CREATE TRIGGER trg_notif_platform_calendar_event
            AFTER INSERT OR UPDATE OR DELETE ON public.platform_calendar_events
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_platform_calendar_event();
    END IF;

    IF to_regclass('public.schedules') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_schedule_lifecycle_sync ON public.schedules;
        CREATE TRIGGER trg_notif_schedule_lifecycle_sync
            AFTER UPDATE OR DELETE ON public.schedules
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_entity_lifecycle_sync('schedule', 'calendar_event', 'schedule_participant');
    END IF;

    IF to_regclass('public.platform_work_items') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_platform_work_item_sync ON public.platform_work_items;
        CREATE TRIGGER trg_notif_platform_work_item_sync
            AFTER UPDATE OR DELETE ON public.platform_work_items
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_entity_lifecycle_sync('platform_work_item', 'platform_work_comment', 'work_item');
    END IF;

    IF to_regclass('public.work_items') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_work_item_entity_sync ON public.work_items;
        CREATE TRIGGER trg_notif_work_item_entity_sync
            AFTER UPDATE OR DELETE ON public.work_items
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_entity_lifecycle_sync('work_item', 'work_item_comment', 'work_approval', 'homework');
    END IF;

    IF to_regclass('public.it_support_tickets') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_notif_ticket_entity_sync ON public.it_support_tickets;
        CREATE TRIGGER trg_notif_ticket_entity_sync
            AFTER UPDATE OR DELETE ON public.it_support_tickets
            FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notif_entity_lifecycle_sync('it_support_ticket', 'ticket', 'support_ticket');
    END IF;
END $$;

COMMIT;
