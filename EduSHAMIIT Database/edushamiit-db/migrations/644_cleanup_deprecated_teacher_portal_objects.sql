-- Migration: 644_cleanup_deprecated_teacher_portal_objects.sql
-- Description: Remove deprecated teacher-portal-only RPCs, views, and materialized views
--              following the consolidation of teachers into edu_shamiit_admin and
--              removal of the teacher portal from edu_shamiit_academic.

-- 1. Drop deprecated teacher-portal-only RPC functions
DROP FUNCTION IF EXISTS public.get_teacher_dashboard_summary(UUID, UUID, INT);
DROP FUNCTION IF EXISTS public.get_homework_submission_stats(UUID, UUID);
DROP FUNCTION IF EXISTS public.rpc_get_teacher_classes_detail(UUID);
DROP FUNCTION IF EXISTS public.rpc_get_teacher_gradebook(UUID, TEXT, UUID);

-- 2. Drop deprecated teacher-portal-only view & materialized view
DROP VIEW IF EXISTS public.teacher_summary;
DROP MATERIALIZED VIEW IF EXISTS public.mv_teacher_dashboard_summary;

-- 3. Update refresh_all_materialized_views() so it no longer references mv_teacher_dashboard_summary
CREATE OR REPLACE FUNCTION public.refresh_all_materialized_views()
RETURNS JSONB
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
AS $$
BEGIN
  REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_student_performance_summary;

  RETURN jsonb_build_object(
    'success', true,
    'refreshed_views', jsonb_build_array('mv_student_performance_summary'),
    'refreshed_at', NOW()
  );
EXCEPTION WHEN OTHERS THEN
  REFRESH MATERIALIZED VIEW public.mv_student_performance_summary;

  RETURN jsonb_build_object(
    'success', true,
    'mode', 'standard_fallback',
    'refreshed_at', NOW()
  );
END;
$$;
