-- ============================================================================
-- Migration 112: Fix platform_users.is_platform_owner column in fn_platform_list_institutes
-- ============================================================================

CREATE OR REPLACE FUNCTION public.fn_platform_list_institutes(
    p_search text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_subscription_status text DEFAULT NULL::text,
    p_plan_code text DEFAULT NULL::text,
    p_reg_from timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_reg_to timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'desc'::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 20,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_include_archived boolean DEFAULT FALSE
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
DECLARE
    v_is_root BOOLEAN := FALSE;
    v_all_institutes BOOLEAN := FALSE;
    v_actor_partner_id UUID := NULL;
    v_offset INT := GREATEST(COALESCE(p_page, 1) - 1, 0) * GREATEST(COALESCE(p_page_size, 20), 1);
    v_limit INT := LEAST(GREATEST(COALESCE(p_page_size, 20), 1), 200);
    v_req_status TEXT := LOWER(TRIM(COALESCE(NULLIF(p_status, ''), p_subscription_status, '')));
    v_only_archived BOOLEAN := (v_req_status = 'archived');
    v_incl_archived BOOLEAN := (COALESCE(p_include_archived, FALSE) OR v_req_status IN ('all_incl_archived', 'all_with_archived', 'with_archived'));
    v_total BIGINT := 0;
    v_items JSONB := '[]'::jsonb;
    v_summary JSONB := '{}'::jsonb;
BEGIN
    IF p_actor_id IS NOT NULL THEN
        SELECT COALESCE(is_platform_owner, FALSE), COALESCE(all_institutes_scope, FALSE), partner_id
        INTO v_is_root, v_all_institutes, v_actor_partner_id
        FROM public.platform_users WHERE id = p_actor_id LIMIT 1;
    ELSE
        v_is_root := TRUE;
    END IF;

    WITH visible_scope AS (
        SELECT
            s.id,
            s.name,
            s.institute_code,
            s.institute_email,
            s.phone,
            s.address,
            s.board,
            s.logo_url,
            s.custom_domain,
            s.archived_custom_domain AS archived_domain,
            (s.deleted_at IS NOT NULL OR LOWER(COALESCE(s.subscription_status, '')) = 'archived') AS is_archived,
            s.deleted_at,
            s.owner_name,
            s.owner_email,
            s.partner_id,
            CASE
                WHEN s.deleted_at IS NOT NULL OR LOWER(COALESCE(s.subscription_status, '')) = 'archived' THEN 'archived'
                ELSE LOWER(COALESCE(ss.status, s.subscription_status, 'active'))
            END AS status,
            COALESCE(ss.plan_code, s.subscription_tier, 'premium') AS plan_code,
            COALESCE(sp.name, INITCAP(COALESCE(ss.plan_code, s.subscription_tier, 'Premium'))) AS plan_name,
            ss.billing_cycle,
            ss.current_period_start,
            ss.current_period_end,
            ss.grace_period_ends_at,
            s.max_students,
            s.suspended_reason,
            s.suspended_at,
            s.created_at,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND LOWER(p.role) = 'student' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS students_count,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND LOWER(p.role) = 'teacher' AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS teachers_count,
            (SELECT COUNT(*) FROM public.profiles p WHERE p.institute_id = s.id AND NOT EXISTS (SELECT 1 FROM public.platform_users pu WHERE pu.id = p.id)) AS total_users_count,
            COALESCE(su.file_storage_mb + su.db_size_mb, 0) AS storage_used_mb
        FROM public.institutes s
        LEFT JOIN public.institute_subscriptions ss ON ss.institute_id = s.id
        LEFT JOIN public.subscription_plans sp ON sp.id = ss.plan_id
        LEFT JOIN public.institute_storage_usage su ON su.institute_id = s.id
        WHERE (
              (v_is_root = TRUE AND v_actor_partner_id IS NULL)
              OR (v_actor_partner_id IS NOT NULL AND s.partner_id = v_actor_partner_id)
          )
          AND (
              v_is_root = TRUE
              OR v_actor_partner_id IS NOT NULL
              OR v_all_institutes = TRUE
              OR EXISTS (
                  SELECT 1 FROM public.platform_user_institute_scopes uss
                  WHERE uss.platform_user_id = p_actor_id AND uss.institute_id = s.id
              )
          )
    ),
    scoped AS (
        SELECT *
        FROM visible_scope s
        WHERE (
              v_incl_archived = TRUE
              OR (v_only_archived = TRUE AND s.is_archived = TRUE)
              OR (v_only_archived = FALSE AND s.is_archived = FALSE)
          )
          AND (
              NULLIF(TRIM(p_search), '') IS NULL
              OR s.name ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.institute_code, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.owner_email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.institute_email, '') ILIKE '%' || TRIM(p_search) || '%'
              OR COALESCE(s.custom_domain, s.archived_domain, '') ILIKE '%' || TRIM(p_search) || '%'
          )
          AND (v_only_archived = TRUE OR v_incl_archived = TRUE OR NULLIF(TRIM(p_status), '') IS NULL OR LOWER(p_status) = 'all' OR LOWER(s.status) = LOWER(p_status))
          AND (v_only_archived = TRUE OR v_incl_archived = TRUE OR NULLIF(TRIM(p_subscription_status), '') IS NULL OR LOWER(p_subscription_status) = 'all' OR LOWER(s.status) = LOWER(p_subscription_status))
          AND (NULLIF(TRIM(p_plan_code), '') IS NULL OR LOWER(p_plan_code) = 'all' OR LOWER(s.plan_code) = LOWER(p_plan_code))
          AND (p_reg_from IS NULL OR s.created_at >= p_reg_from)
          AND (p_reg_to IS NULL OR s.created_at <= p_reg_to)
    )
    SELECT
        jsonb_build_object(
            'active_total', (SELECT COUNT(*) FROM visible_scope WHERE is_archived = FALSE),
            'archived_count', (SELECT COUNT(*) FROM visible_scope WHERE is_archived = TRUE),
            'total_all', (SELECT COUNT(*) FROM visible_scope)
        ),
        (SELECT COUNT(*) FROM scoped),
        COALESCE((
            SELECT jsonb_agg(row_to_json(paged))
            FROM (
                SELECT *
                FROM scoped
                ORDER BY
                    CASE WHEN LOWER(p_sort_by) = 'name' AND LOWER(p_sort_dir) = 'asc' THEN name END ASC,
                    CASE WHEN LOWER(p_sort_by) = 'name' AND LOWER(p_sort_dir) <> 'asc' THEN name END DESC,
                    CASE WHEN LOWER(p_sort_by) = 'students_count' AND LOWER(p_sort_dir) = 'asc' THEN students_count END ASC,
                    CASE WHEN LOWER(p_sort_by) = 'students_count' AND LOWER(p_sort_dir) <> 'asc' THEN students_count END DESC,
                    CASE WHEN LOWER(p_sort_by) = 'status' AND LOWER(p_sort_dir) = 'asc' THEN status END ASC,
                    CASE WHEN LOWER(p_sort_by) = 'status' AND LOWER(p_sort_dir) <> 'asc' THEN status END DESC,
                    CASE WHEN LOWER(p_sort_dir) = 'asc' THEN created_at END ASC,
                    created_at DESC
                LIMIT v_limit OFFSET v_offset
            ) paged
        ), '[]'::jsonb)
    INTO v_summary, v_total, v_items;

    RETURN jsonb_build_object(
        'items', v_items,
        'total', v_total,
        'page', GREATEST(COALESCE(p_page, 1), 1),
        'page_size', v_limit,
        'summary', v_summary
    );
END;
$function$;
