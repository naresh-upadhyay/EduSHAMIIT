-- ============================================================================
-- Migration 058: Fix fn_trg_notif_notice_lifecycle() referencing non-existent NEW.summary
-- ============================================================================
BEGIN;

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
            LEFT(COALESCE(NULLIF(BTRIM(NEW.content), ''), NEW.title), 180),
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

COMMIT;
