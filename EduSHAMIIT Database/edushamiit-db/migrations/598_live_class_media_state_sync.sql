-- ============================================================================
-- Migration 598: Live Class Participant Media State & Remote Control Sync
--   1. Deduplicates active rows in live_class_participants per (live_class_id, user_id).
--   2. Adds sp_update_participant_media_state so local toggles and host
--      remote controls (Mute / Unmute / Camera Off / Camera On / Mute All)
--      persist accurately in PostgreSQL and sync to all participants.
-- ============================================================================

-- Close any duplicate active participant rows, keeping the newest per (live_class_id, user_id)
UPDATE public.live_class_participants p
SET leave_time = COALESCE(p.leave_time, NOW()),
    updated_at = NOW()
FROM (
    SELECT id,
           ROW_NUMBER() OVER (
               PARTITION BY live_class_id, user_id
               ORDER BY join_time DESC NULLS LAST, created_at DESC NULLS LAST, id ASC
           ) AS rn
    FROM public.live_class_participants
    WHERE leave_time IS NULL
) dup
WHERE p.id = dup.id
  AND dup.rn > 1;


CREATE OR REPLACE FUNCTION public.sp_update_participant_media_state(
    p_live_class_id UUID,
    p_user_id UUID DEFAULT NULL,
    p_is_mic_muted BOOLEAN DEFAULT NULL,
    p_is_cam_off BOOLEAN DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_teacher_id UUID;
BEGIN
    SELECT teacher_id INTO v_teacher_id
    FROM public.live_classes
    WHERE id = p_live_class_id
    LIMIT 1;

    UPDATE public.live_class_participants
    SET is_mic_muted = COALESCE(p_is_mic_muted, is_mic_muted),
        is_cam_off = COALESCE(p_is_cam_off, is_cam_off),
        updated_at = NOW()
    WHERE live_class_id = p_live_class_id
      AND leave_time IS NULL
      AND (
          (p_user_id IS NOT NULL AND user_id = p_user_id)
          OR (p_user_id IS NULL AND (v_teacher_id IS NULL OR user_id != v_teacher_id))
      );
END;
$$;
