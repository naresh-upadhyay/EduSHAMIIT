-- ============================================================================
-- Migration 128: Fix Announcements Lifecycle (Scheduled Auto-Publish & Expiry),
--                Priority Medium Consistency, and Work Backlog Epic Child Counting
--                Across Partner Portal & Institute Admin Applications
-- ============================================================================

-- 1. Relax CHECK constraints on platform_announcements so 'medium' and 'expired' are valid
ALTER TABLE public.platform_announcements
    DROP CONSTRAINT IF EXISTS platform_announcements_priority_check;

ALTER TABLE public.platform_announcements
    ADD CONSTRAINT platform_announcements_priority_check
    CHECK (LOWER(priority) = ANY (ARRAY['low', 'normal', 'medium', 'high', 'urgent']));

ALTER TABLE public.platform_announcements
    DROP CONSTRAINT IF EXISTS platform_announcements_status_check;

ALTER TABLE public.platform_announcements
    ADD CONSTRAINT platform_announcements_status_check
    CHECK (LOWER(status) = ANY (ARRAY['draft', 'scheduled', 'published', 'expired', 'archived']));

UPDATE public.platform_announcements
SET priority = 'medium', updated_at = NOW()
WHERE LOWER(priority) = 'normal';

UPDATE public.notifications
SET priority = 'medium', updated_at = NOW()
WHERE category = 'announcement' AND LOWER(COALESCE(priority, '')) = 'normal';

DO $$
DECLARE
    v_prio_key_id UUID;
BEGIN
    SELECT id INTO v_prio_key_id
    FROM public.platform_lookup_keys
    WHERE UPPER(key_code) = 'ANNOUNCEMENT_PRIORITY'
      AND deleted_at IS NULL
    LIMIT 1;

    IF v_prio_key_id IS NOT NULL THEN
        IF EXISTS (
            SELECT 1 FROM public.platform_lookup_values
            WHERE lookup_key_id = v_prio_key_id AND LOWER(value_code) = 'medium' AND deleted_at IS NULL
        ) THEN
            UPDATE public.platform_lookup_values
            SET deleted_at = NOW(), status = 'INACTIVE', updated_at = NOW()
            WHERE lookup_key_id = v_prio_key_id AND LOWER(value_code) = 'normal' AND deleted_at IS NULL;
        ELSE
            UPDATE public.platform_lookup_values
            SET value_code = 'medium',
                value_name = 'Medium',
                description = COALESCE(NULLIF(description, ''), 'Medium priority announcement'),
                updated_at = NOW()
            WHERE lookup_key_id = v_prio_key_id
              AND LOWER(value_code) = 'normal'
              AND deleted_at IS NULL;
        END IF;
    END IF;
END $$;

-- 2. Lifecycle Sync SP for BOTH Partner (platform_announcements) & Institute Admin (notifications)
CREATE OR REPLACE FUNCTION public.fn_platform_sync_announcement_lifecycle()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_p_pub INT := 0;
    v_p_exp INT := 0;
    v_n_pub INT := 0;
    v_n_exp INT := 0;
    v_n_public_ids TEXT[] := ARRAY[]::TEXT[];
BEGIN
    UPDATE public.platform_announcements
    SET status = 'published',
        published_at = COALESCE(published_at, scheduled_at, NOW()),
        updated_at = NOW()
    WHERE LOWER(status) = 'scheduled'
      AND scheduled_at IS NOT NULL
      AND scheduled_at <= NOW()
      AND (expires_at IS NULL OR expires_at > NOW());
    GET DIAGNOSTICS v_p_pub = ROW_COUNT;

    UPDATE public.platform_announcements
    SET status = 'expired',
        updated_at = NOW()
    WHERE LOWER(status) IN ('scheduled', 'published')
      AND expires_at IS NOT NULL
      AND expires_at <= NOW();
    GET DIAGNOSTICS v_p_exp = ROW_COUNT;

    IF to_regclass('public.notifications') IS NOT NULL THEN
        WITH npub AS (
            UPDATE public.notifications
            SET status = 'Published',
                metadata = COALESCE(metadata, '{}'::jsonb) || jsonb_build_object(
                    'published_at', COALESCE(NULLIF(metadata ->> 'published_at', ''), NULLIF(metadata ->> 'scheduled_at', ''), NOW()::text)
                ),
                updated_at = NOW()
            WHERE category = 'announcement'
              AND LOWER(COALESCE(status, '')) = 'scheduled'
              AND NULLIF(metadata ->> 'scheduled_at', '') IS NOT NULL
              AND (metadata ->> 'scheduled_at')::timestamptz <= NOW()
              AND (NULLIF(metadata ->> 'expires_at', '') IS NULL OR (metadata ->> 'expires_at')::timestamptz > NOW())
            RETURNING id::text AS id, COALESCE(is_public, FALSE) AS is_public
        )
        SELECT COUNT(*)::int, COALESCE(array_agg(id) FILTER (WHERE is_public), ARRAY[]::TEXT[])
        INTO v_n_pub, v_n_public_ids
        FROM npub;

        UPDATE public.notifications
        SET status = 'Expired',
            updated_at = NOW()
        WHERE category = 'announcement'
          AND LOWER(COALESCE(status, '')) IN ('scheduled', 'published')
          AND NULLIF(metadata ->> 'expires_at', '') IS NOT NULL
          AND (metadata ->> 'expires_at')::timestamptz <= NOW();
        GET DIAGNOSTICS v_n_exp = ROW_COUNT;
    END IF;

    RETURN jsonb_build_object(
        'platform_published', v_p_pub,
        'platform_expired', v_p_exp,
        'institute_published', v_n_pub,
        'institute_expired', v_n_exp,
        'published_count', v_p_pub + v_n_pub,
        'expired_count', v_p_exp + v_n_exp,
        'changed_public', COALESCE(array_length(v_n_public_ids, 1), 0) > 0
    );
END;
$$;

SELECT public.fn_platform_sync_announcement_lifecycle();

-- 3. Upgrade Partner Announcement SPs (dynamic effective status + medium priority consistency)
CREATE OR REPLACE FUNCTION public.fn_platform_list_announcements(
    p_search text DEFAULT NULL::text,
    p_category text DEFAULT NULL::text,
    p_priority text DEFAULT NULL::text,
    p_status text DEFAULT NULL::text,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 20,
    p_sort_by text DEFAULT 'created_at'::text,
    p_sort_dir text DEFAULT 'DESC'::text,
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(COALESCE(p_sort_by, ''))), ''), 'created_at');
    v_sd TEXT := CASE WHEN UPPER(TRIM(COALESCE(p_sort_dir, 'DESC'))) = 'ASC' THEN 'ASC' ELSE 'DESC' END;
    v_prio TEXT := LOWER(NULLIF(TRIM(COALESCE(p_priority, '')), ''));
    v_st TEXT := LOWER(NULLIF(TRIM(COALESCE(p_status, '')), ''));
    v_total INT := 0;
    v_items JSONB;
BEGIN
    IF v_prio IN ('all', 'all priority', 'all priorities', '') THEN v_prio := NULL; END IF;
    IF v_st IN ('all', 'all status', 'all statuses', '') THEN v_st := NULL; END IF;

    WITH base AS (
        SELECT
            a.*,
            CASE
                WHEN a.expires_at IS NOT NULL AND a.expires_at <= NOW() AND LOWER(a.status) NOT IN ('draft', 'archived') THEN 'expired'
                WHEN LOWER(a.status) = 'scheduled' AND a.scheduled_at IS NOT NULL AND a.scheduled_at <= NOW() THEN 'published'
                ELSE LOWER(a.status)
            END AS eff_status,
            CASE WHEN LOWER(a.priority) = 'normal' THEN 'medium' ELSE LOWER(a.priority) END AS eff_priority,
            CASE
                WHEN LOWER(a.status) = 'scheduled' AND a.scheduled_at IS NOT NULL AND a.scheduled_at <= NOW()
                THEN COALESCE(a.published_at, a.scheduled_at)
                ELSE a.published_at
            END AS eff_published_at
        FROM public.platform_announcements a
        WHERE p_is_root = TRUE OR (p_partner_id IS NOT NULL AND a.partner_id = p_partner_id)
    )
    SELECT COUNT(*) INTO v_total
    FROM base a
    WHERE (p_search IS NULL OR p_search = '' OR a.title ILIKE '%' || p_search || '%' OR a.body ILIKE '%' || p_search || '%')
      AND (p_category IS NULL OR LOWER(p_category) IN ('all', '') OR LOWER(a.category) = LOWER(p_category))
      AND (v_prio IS NULL OR (
          CASE WHEN v_prio IN ('medium', 'normal') THEN a.eff_priority IN ('medium', 'normal')
               ELSE a.eff_priority = v_prio
          END
      ))
      AND (v_st IS NULL OR a.eff_status = v_st);

    WITH base AS (
        SELECT
            a.*,
            CASE
                WHEN a.expires_at IS NOT NULL AND a.expires_at <= NOW() AND LOWER(a.status) NOT IN ('draft', 'archived') THEN 'expired'
                WHEN LOWER(a.status) = 'scheduled' AND a.scheduled_at IS NOT NULL AND a.scheduled_at <= NOW() THEN 'published'
                ELSE LOWER(a.status)
            END AS eff_status,
            CASE WHEN LOWER(a.priority) = 'normal' THEN 'medium' ELSE LOWER(a.priority) END AS eff_priority,
            CASE
                WHEN LOWER(a.status) = 'scheduled' AND a.scheduled_at IS NOT NULL AND a.scheduled_at <= NOW()
                THEN COALESCE(a.published_at, a.scheduled_at)
                ELSE a.published_at
            END AS eff_published_at
        FROM public.platform_announcements a
        WHERE p_is_root = TRUE OR (p_partner_id IS NOT NULL AND a.partner_id = p_partner_id)
    )
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT
            a.id, a.title, a.body, a.category,
            a.eff_priority AS priority,
            a.eff_status AS status,
            a.target_scope, a.target_institute_ids, a.scheduled_at,
            a.eff_published_at AS published_at,
            a.expires_at, a.created_by, a.partner_id, a.created_at, a.updated_at,
            pu.full_name AS author_name
        FROM base a
        LEFT JOIN public.platform_users pu ON pu.id = a.created_by
        WHERE (p_search IS NULL OR p_search = '' OR a.title ILIKE '%' || p_search || '%' OR a.body ILIKE '%' || p_search || '%')
          AND (p_category IS NULL OR LOWER(p_category) IN ('all', '') OR LOWER(a.category) = LOWER(p_category))
          AND (v_prio IS NULL OR (
              CASE WHEN v_prio IN ('medium', 'normal') THEN a.eff_priority IN ('medium', 'normal')
                   ELSE a.eff_priority = v_prio
              END
          ))
          AND (v_st IS NULL OR a.eff_status = v_st)
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb = 'title' THEN LOWER(COALESCE(a.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'title' THEN LOWER(COALESCE(a.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'category' THEN LOWER(COALESCE(a.category, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'category' THEN LOWER(COALESCE(a.category, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'priority' THEN a.eff_priority END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'priority' THEN a.eff_priority END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'status' THEN a.eff_status END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'status' THEN a.eff_status END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'target_scope' THEN LOWER(COALESCE(a.target_scope, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'target_scope' THEN LOWER(COALESCE(a.target_scope, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'created_at' THEN a.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'created_at' THEN a.created_at END DESC NULLS LAST,
            a.created_at DESC
        LIMIT p_page_size OFFSET GREATEST(p_page - 1, 0) * p_page_size
    ) t;

    RETURN jsonb_build_object('items', v_items, 'total', v_total, 'page', p_page, 'page_size', p_page_size);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_compat_announcements_stats(
    p_partner_id uuid DEFAULT NULL::uuid,
    p_is_root boolean DEFAULT FALSE
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_tot INT := 0; v_pub INT := 0; v_dft INT := 0; v_sch INT := 0; v_exp INT := 0;
BEGIN
    WITH eff AS (
        SELECT
            CASE
                WHEN a.expires_at IS NOT NULL AND a.expires_at <= NOW() AND LOWER(a.status) NOT IN ('draft', 'archived') THEN 'expired'
                WHEN LOWER(a.status) = 'scheduled' AND a.scheduled_at IS NOT NULL AND a.scheduled_at <= NOW() THEN 'published'
                ELSE LOWER(a.status)
            END AS eff_status
        FROM public.platform_announcements a
        WHERE p_is_root = TRUE OR (p_partner_id IS NOT NULL AND a.partner_id = p_partner_id)
    )
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE eff_status = 'published'),
        COUNT(*) FILTER (WHERE eff_status = 'draft'),
        COUNT(*) FILTER (WHERE eff_status = 'scheduled'),
        COUNT(*) FILTER (WHERE eff_status IN ('expired', 'archived'))
    INTO v_tot, v_pub, v_dft, v_sch, v_exp
    FROM eff;
    RETURN jsonb_build_object(
        'total', v_tot, 'published', v_pub, 'scheduled', v_sch, 'draft', v_dft, 'expired', v_exp,
        'audience_breakdown', jsonb_build_object('All', v_tot)
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_platform_upsert_announcement(
    p_id uuid DEFAULT NULL::uuid,
    p_title text DEFAULT NULL::text,
    p_body text DEFAULT NULL::text,
    p_category text DEFAULT 'platform_update'::text,
    p_priority text DEFAULT 'medium'::text,
    p_status text DEFAULT 'published'::text,
    p_target_scope text DEFAULT 'all_institutes'::text,
    p_target_institute_ids uuid[] DEFAULT ARRAY[]::uuid[],
    p_scheduled_at timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_expires_at timestamp with time zone DEFAULT NULL::timestamp with time zone,
    p_actor_id uuid DEFAULT NULL::uuid,
    p_partner_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_id UUID := COALESCE(p_id, gen_random_uuid());
    v_prio TEXT := CASE
        WHEN LOWER(TRIM(COALESCE(p_priority, ''))) = 'normal' THEN 'medium'
        WHEN LOWER(TRIM(COALESCE(p_priority, ''))) IN ('low', 'medium', 'high', 'urgent') THEN LOWER(TRIM(p_priority))
        ELSE NULL
    END;
    v_status TEXT := LOWER(NULLIF(TRIM(COALESCE(p_status, '')), ''));
BEGIN
    IF p_expires_at IS NOT NULL AND p_expires_at <= NOW() AND COALESCE(v_status, 'published') NOT IN ('draft', 'archived') THEN
        v_status := 'expired';
    ELSIF v_status = 'scheduled' AND p_scheduled_at IS NOT NULL AND p_scheduled_at <= NOW() - INTERVAL '5 seconds' THEN
        v_status := 'published';
    END IF;

    IF p_id IS NOT NULL THEN
        UPDATE public.platform_announcements
        SET title = COALESCE(NULLIF(TRIM(p_title), ''), title),
            body = COALESCE(NULLIF(TRIM(p_body), ''), body),
            category = COALESCE(p_category, category),
            priority = COALESCE(v_prio, CASE WHEN LOWER(priority) = 'normal' THEN 'medium' ELSE priority END),
            status = COALESCE(v_status, status),
            target_scope = COALESCE(p_target_scope, target_scope),
            target_institute_ids = COALESCE(p_target_institute_ids, target_institute_ids),
            scheduled_at = p_scheduled_at,
            expires_at = p_expires_at,
            published_at = CASE WHEN COALESCE(v_status, LOWER(status)) = 'published' AND published_at IS NULL THEN COALESCE(p_scheduled_at, NOW()) ELSE published_at END,
            updated_at = NOW()
        WHERE id = p_id
          AND (p_partner_id IS NULL OR partner_id = p_partner_id);
        IF NOT FOUND THEN RETURN jsonb_build_object('success', FALSE, 'error', 'Announcement not found or access denied'); END IF;
    ELSE
        IF NULLIF(TRIM(p_title), '') IS NULL OR NULLIF(TRIM(p_body), '') IS NULL THEN
            RETURN jsonb_build_object('success', FALSE, 'error', 'Title and body are required');
        END IF;
        INSERT INTO public.platform_announcements (
            id, title, body, category, priority, status, target_scope, target_institute_ids,
            scheduled_at, published_at, expires_at, created_by, partner_id
        )
        VALUES (
            v_id, TRIM(p_title), TRIM(p_body), COALESCE(p_category, 'platform_update'),
            COALESCE(v_prio, 'medium'), COALESCE(v_status, 'published'),
            COALESCE(p_target_scope, 'all_institutes'), COALESCE(p_target_institute_ids, ARRAY[]::uuid[]),
            p_scheduled_at, CASE WHEN COALESCE(v_status, 'published') = 'published' THEN COALESCE(p_scheduled_at, NOW()) ELSE NULL END,
            p_expires_at, p_actor_id, p_partner_id
        );
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'id', v_id);
END;
$function$;

-- 4. Upgrade Institute Admin Announcements SPs (dynamic effective status + medium priority parity)
CREATE OR REPLACE FUNCTION public.fn_admin_announcements_stats(
    p_institute_id UUID DEFAULT NULL,
    p_is_cross_inst BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_total INTEGER := 0;
    v_published INTEGER := 0;
    v_draft INTEGER := 0;
    v_scheduled INTEGER := 0;
    v_expired INTEGER := 0;
    v_public_cnt INTEGER := 0;
    v_aud JSONB := '{}'::jsonb;
BEGIN
    WITH eff AS (
        SELECT
            n.is_public,
            CASE
                WHEN NULLIF(n.metadata ->> 'expires_at', '') IS NOT NULL
                     AND (n.metadata ->> 'expires_at')::timestamptz <= NOW()
                     AND LOWER(COALESCE(n.status, '')) NOT IN ('draft', 'archived')
                THEN 'expired'
                WHEN LOWER(COALESCE(n.status, '')) = 'scheduled'
                     AND NULLIF(n.metadata ->> 'scheduled_at', '') IS NOT NULL
                     AND (n.metadata ->> 'scheduled_at')::timestamptz <= NOW()
                THEN 'published'
                ELSE LOWER(COALESCE(n.status, 'published'))
            END AS eff_status
        FROM public.notifications n
        WHERE n.category = 'announcement'
          AND ((p_is_cross_inst AND p_institute_id IS NULL) OR n.institute_id = p_institute_id)
    )
    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE eff_status = 'published'),
        COUNT(*) FILTER (WHERE eff_status = 'draft'),
        COUNT(*) FILTER (WHERE eff_status = 'scheduled'),
        COUNT(*) FILTER (WHERE eff_status IN ('expired', 'archived')),
        COUNT(*) FILTER (WHERE is_public = TRUE AND eff_status = 'published')
    INTO v_total, v_published, v_draft, v_scheduled, v_expired, v_public_cnt
    FROM eff;

    SELECT COALESCE(jsonb_object_agg(aud, cnt), jsonb_build_object('All', v_total))
    INTO v_aud
    FROM (
        SELECT COALESCE(NULLIF(BTRIM(elem), ''), 'All') AS aud, COUNT(*)::int AS cnt
        FROM public.notifications n,
        LATERAL (
            SELECT elem FROM jsonb_array_elements_text(
                CASE WHEN jsonb_typeof(n.metadata -> 'audience') = 'array' AND jsonb_array_length(n.metadata -> 'audience') > 0
                     THEN n.metadata -> 'audience' ELSE '["All"]'::jsonb END
            ) AS elem
        ) a
        WHERE n.category = 'announcement'
          AND ((p_is_cross_inst AND p_institute_id IS NULL) OR n.institute_id = p_institute_id)
        GROUP BY aud
    ) s;

    RETURN jsonb_build_object(
        'total', v_total,
        'published', v_published,
        'scheduled', v_scheduled,
        'draft', v_draft,
        'expired', v_expired,
        'public_count', v_public_cnt,
        'audience_breakdown', COALESCE(v_aud, jsonb_build_object('All', v_total))
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_admin_announcements_list(
    p_institute_id UUID DEFAULT NULL,
    p_is_cross_inst BOOLEAN DEFAULT FALSE,
    p_status TEXT DEFAULT NULL,
    p_priority TEXT DEFAULT NULL,
    p_audience TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_public_only BOOLEAN DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INTEGER DEFAULT 1,
    p_page_size INTEGER DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
    v_page INTEGER := GREATEST(COALESCE(p_page, 1), 1);
    v_size INTEGER := LEAST(GREATEST(COALESCE(p_page_size, 10), 1), 100);
    v_offset INTEGER := (v_page - 1) * v_size;
    v_st TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_status, ''))), '');
    v_pr TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_priority, ''))), '');
    v_aud TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_audience, ''))), '');
    v_q TEXT := NULLIF(LOWER(BTRIM(COALESCE(p_search, ''))), '');
    v_total INTEGER := 0;
    v_rows JSONB := '[]'::jsonb;
BEGIN
    WITH base AS (
        SELECT
            n.*,
            CASE
                WHEN NULLIF(n.metadata ->> 'expires_at', '') IS NOT NULL
                     AND (n.metadata ->> 'expires_at')::timestamptz <= NOW()
                     AND LOWER(COALESCE(n.status, '')) NOT IN ('draft', 'archived')
                THEN 'Expired'
                WHEN LOWER(COALESCE(n.status, '')) = 'scheduled'
                     AND NULLIF(n.metadata ->> 'scheduled_at', '') IS NOT NULL
                     AND (n.metadata ->> 'scheduled_at')::timestamptz <= NOW()
                THEN 'Published'
                ELSE INITCAP(LOWER(COALESCE(n.status, 'Published')))
            END AS eff_status,
            CASE WHEN LOWER(COALESCE(n.priority, 'medium')) = 'normal' THEN 'medium' ELSE LOWER(COALESCE(n.priority, 'medium')) END AS eff_priority,
            CASE
                WHEN LOWER(COALESCE(n.status, '')) = 'scheduled'
                     AND NULLIF(n.metadata ->> 'scheduled_at', '') IS NOT NULL
                     AND (n.metadata ->> 'scheduled_at')::timestamptz <= NOW()
                THEN COALESCE(NULLIF(n.metadata ->> 'published_at', ''), n.metadata ->> 'scheduled_at')
                ELSE n.metadata ->> 'published_at'
            END AS eff_published_at
        FROM public.notifications n
        WHERE n.category = 'announcement'
          AND ((p_is_cross_inst AND p_institute_id IS NULL) OR n.institute_id = p_institute_id)
    )
    SELECT COUNT(*) INTO v_total
    FROM base n
    WHERE (v_st IS NULL OR v_st IN ('all', 'all status') OR LOWER(n.eff_status) = v_st)
      AND (v_pr IS NULL OR v_pr IN ('all', 'all priority', 'all priorities') OR (
          CASE WHEN v_pr IN ('medium', 'normal') THEN n.eff_priority IN ('medium', 'normal')
               ELSE n.eff_priority = v_pr
          END
      ))
      AND (v_aud IS NULL OR v_aud IN ('all', 'all audience', 'all audiences') OR EXISTS (
          SELECT 1 FROM jsonb_array_elements_text(COALESCE(n.metadata -> 'audience', '[]'::jsonb)) x WHERE LOWER(x) = v_aud
      ))
      AND (p_public_only IS NULL OR n.is_public = p_public_only)
      AND (v_q IS NULL OR LOWER(n.title) LIKE '%' || v_q || '%' OR LOWER(COALESCE(n.message, '')) LIKE '%' || v_q || '%');

    WITH base AS (
        SELECT
            n.*,
            CASE
                WHEN NULLIF(n.metadata ->> 'expires_at', '') IS NOT NULL
                     AND (n.metadata ->> 'expires_at')::timestamptz <= NOW()
                     AND LOWER(COALESCE(n.status, '')) NOT IN ('draft', 'archived')
                THEN 'Expired'
                WHEN LOWER(COALESCE(n.status, '')) = 'scheduled'
                     AND NULLIF(n.metadata ->> 'scheduled_at', '') IS NOT NULL
                     AND (n.metadata ->> 'scheduled_at')::timestamptz <= NOW()
                THEN 'Published'
                ELSE INITCAP(LOWER(COALESCE(n.status, 'Published')))
            END AS eff_status,
            CASE WHEN LOWER(COALESCE(n.priority, 'medium')) = 'normal' THEN 'medium' ELSE LOWER(COALESCE(n.priority, 'medium')) END AS eff_priority,
            CASE
                WHEN LOWER(COALESCE(n.status, '')) = 'scheduled'
                     AND NULLIF(n.metadata ->> 'scheduled_at', '') IS NOT NULL
                     AND (n.metadata ->> 'scheduled_at')::timestamptz <= NOW()
                THEN COALESCE(NULLIF(n.metadata ->> 'published_at', ''), n.metadata ->> 'scheduled_at')
                ELSE n.metadata ->> 'published_at'
            END AS eff_published_at
        FROM public.notifications n
        WHERE n.category = 'announcement'
          AND ((p_is_cross_inst AND p_institute_id IS NULL) OR n.institute_id = p_institute_id)
    )
    SELECT COALESCE(jsonb_agg(item), '[]'::jsonb) INTO v_rows
    FROM (
        SELECT jsonb_build_object(
            'id', n.id,
            'institute_id', n.institute_id,
            'campus_id', n.campus_id,
            'title', n.title,
            'message', n.message,
            'body', n.body,
            'description', n.message,
            'priority', n.eff_priority,
            'status', n.eff_status,
            'audience', COALESCE(n.metadata -> 'audience', '[]'::jsonb),
            'metadata', n.metadata,
            'is_public', COALESCE(n.is_public, FALSE),
            'public_category', COALESCE(n.public_category, 'Notices'),
            'public_slug', n.public_slug,
            'public_short_description', n.public_short_description,
            'academic_session', COALESCE(n.academic_session, '2026-27'),
            'scheduled_at', n.metadata ->> 'scheduled_at',
            'published_at', n.eff_published_at,
            'expires_at', n.metadata ->> 'expires_at',
            'actor_name', n.actor_name,
            'created_at', n.created_at,
            'updated_at', n.updated_at
        ) AS item
        FROM base n
        WHERE (v_st IS NULL OR v_st IN ('all', 'all status') OR LOWER(n.eff_status) = v_st)
          AND (v_pr IS NULL OR v_pr IN ('all', 'all priority', 'all priorities') OR (
              CASE WHEN v_pr IN ('medium', 'normal') THEN n.eff_priority IN ('medium', 'normal')
                   ELSE n.eff_priority = v_pr
              END
          ))
          AND (v_aud IS NULL OR v_aud IN ('all', 'all audience', 'all audiences') OR EXISTS (
              SELECT 1 FROM jsonb_array_elements_text(COALESCE(n.metadata -> 'audience', '[]'::jsonb)) x WHERE LOWER(x) = v_aud
          ))
          AND (p_public_only IS NULL OR n.is_public = p_public_only)
          AND (v_q IS NULL OR LOWER(n.title) LIKE '%' || v_q || '%' OR LOWER(COALESCE(n.message, '')) LIKE '%' || v_q || '%')
        ORDER BY
            CASE WHEN p_sort_by = 'title' AND LOWER(p_sort_order) = 'asc' THEN n.title END ASC,
            CASE WHEN p_sort_by = 'title' AND LOWER(p_sort_order) <> 'asc' THEN n.title END DESC,
            CASE WHEN p_sort_by = 'priority' AND LOWER(p_sort_order) = 'asc' THEN n.eff_priority END ASC,
            CASE WHEN p_sort_by = 'priority' AND LOWER(p_sort_order) <> 'asc' THEN n.eff_priority END DESC,
            CASE WHEN p_sort_by = 'status' AND LOWER(p_sort_order) = 'asc' THEN n.eff_status END ASC,
            CASE WHEN p_sort_by = 'status' AND LOWER(p_sort_order) <> 'asc' THEN n.eff_status END DESC,
            CASE WHEN LOWER(p_sort_order) = 'asc' THEN n.created_at END ASC,
            n.created_at DESC
        LIMIT v_size OFFSET v_offset
    ) q;

    RETURN jsonb_build_object('announcements', v_rows, 'total_records', v_total);
END;
$$;

-- 5. Upgrade fn_platform_compat_work_backlog: count platform_work_item_links under Epics cleanly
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
AS $function$
DECLARE
    v_epics JSONB := '[]'::jsonb;
    v_stories JSONB := '[]'::jsonb;
    v_kpis JSONB;
    v_selected_epic JSONB := NULL;
    v_clean_type TEXT := UPPER(TRIM(COALESCE(p_type, '')));
    v_eff_type TEXT := CASE WHEN v_clean_type IN ('', 'ALL') THEN NULL ELSE LOWER(v_clean_type) END;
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
                    WHEN 'TODO' THEN 'NEW'
                    WHEN 'BACKLOG' THEN 'NEW'
                    WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                    WHEN 'IN_REVIEW' THEN 'RESOLVED'
                    WHEN 'REVIEW' THEN 'RESOLVED'
                    WHEN 'DONE' THEN 'COMPLETED'
                    WHEN 'CLOSED' THEN 'COMPLETED'
                    ELSE UPPER(COALESCE(e.status, 'NEW'))
                END,
                'rank', COALESCE(e.rank, 100.0),
                'estimated_hours', COALESCE(e.estimated_hours, 0),
                'story_points', COALESCE(e.story_points, 0),
                'start_date', e.start_date,
                'due_date', e.due_date,
                'items_count', (
                    SELECT COUNT(DISTINCT d.id) FROM public.platform_work_items d
                    WHERE d.deleted_at IS NULL
                      AND (p_is_root = TRUE OR (p_partner_id IS NOT NULL AND d.partner_id = p_partner_id))
                      AND LOWER(d.item_type) <> 'epic'
                      AND (p_board_id IS NULL OR d.board_id = p_board_id)
                      AND (
                          d.parent_id = e.id
                          OR d.parent_id IN (
                              SELECT s2.id FROM public.platform_work_items s2
                              WHERE s2.parent_id = e.id AND s2.deleted_at IS NULL
                          )
                          OR EXISTS (
                              SELECT 1 FROM public.platform_work_item_links lnk
                              WHERE (
                                  (lnk.source_item_id = e.id AND lnk.target_item_id = d.id AND LOWER(COALESCE(lnk.link_type, '')) IN ('child', 'subtask', 'contains', 'parent_of'))
                                  OR (lnk.target_item_id = e.id AND lnk.source_item_id = d.id AND LOWER(COALESCE(lnk.link_type, '')) IN ('parent', 'child_of', 'belongs_to'))
                              )
                          )
                      )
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
                WHEN 'TODO' THEN 'NEW'
                WHEN 'BACKLOG' THEN 'NEW'
                WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                WHEN 'IN_REVIEW' THEN 'RESOLVED'
                WHEN 'REVIEW' THEN 'RESOLVED'
                WHEN 'DONE' THEN 'COMPLETED'
                WHEN 'CLOSED' THEN 'COMPLETED'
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
            'children', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', c.id,
                    'item_number', c.item_code,
                    'title', c.title,
                    'description', COALESCE(c.description, ''),
                    'work_type', UPPER(COALESCE(c.item_type, 'TASK')),
                    'priority', UPPER(COALESCE(c.priority, 'MEDIUM')),
                    'status', CASE UPPER(REPLACE(TRIM(COALESCE(c.status, 'TODO')), ' ', '_'))
                        WHEN 'TODO' THEN 'NEW'
                        WHEN 'BACKLOG' THEN 'NEW'
                        WHEN 'IN_PROGRESS' THEN 'ACTIVE'
                        WHEN 'IN_REVIEW' THEN 'RESOLVED'
                        WHEN 'REVIEW' THEN 'RESOLVED'
                        WHEN 'DONE' THEN 'COMPLETED'
                        WHEN 'CLOSED' THEN 'COMPLETED'
                        ELSE UPPER(COALESCE(c.status, 'NEW'))
                    END,
                    'category', COALESCE(c.category, 'Infrastructure'),
                    'progress_percentage', COALESCE(c.progress_percentage, 0),
                    'rank', COALESCE(c.rank, 1000.0),
                    'estimated_hours', COALESCE(c.estimated_hours, 0),
                    'story_points', COALESCE(c.story_points, 2),
                    'board_id', c.board_id,
                    'sprint_id', c.sprint_id,
                    'team_id', c.team_id,
                    'parent_id', c.parent_id,
                    'reporter_id', c.reporter_id,
                    'due_date', c.due_date,
                    'is_overdue', public.fn_is_work_item_overdue(c.due_date, c.status),
                    'labels', COALESCE(to_jsonb(c.tags), '[]'::jsonb)
                ) ORDER BY c.rank ASC, c.item_code ASC)
                FROM public.platform_work_items c
                WHERE c.deleted_at IS NULL
                  AND (
                      c.parent_id = w.id
                      OR EXISTS (
                          SELECT 1 FROM public.platform_work_item_links lnk
                          WHERE (
                              (lnk.source_item_id = w.id AND lnk.target_item_id = c.id AND LOWER(COALESCE(lnk.link_type, '')) IN ('child', 'subtask', 'contains', 'parent_of'))
                              OR (lnk.target_item_id = w.id AND lnk.source_item_id = c.id AND LOWER(COALESCE(lnk.link_type, '')) IN ('parent', 'child_of', 'belongs_to'))
                          )
                      )
                  )
            ), '[]'::jsonb),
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
          AND LOWER(w.item_type) <> 'epic'
          AND (p_board_id IS NULL OR w.board_id = p_board_id)
          AND (
              p_epic_id IS NULL
              OR w.parent_id = p_epic_id
              OR pw.parent_id = p_epic_id
              OR EXISTS (
                  SELECT 1 FROM public.platform_work_item_links lnk
                  WHERE (
                      (lnk.source_item_id = p_epic_id AND lnk.target_item_id = w.id AND LOWER(COALESCE(lnk.link_type, '')) IN ('child', 'subtask', 'contains', 'parent_of'))
                      OR (lnk.target_item_id = p_epic_id AND lnk.source_item_id = w.id AND LOWER(COALESCE(lnk.link_type, '')) IN ('parent', 'child_of', 'belongs_to'))
                  )
              )
          )
          AND (
              w.parent_id IS NULL
              OR pw.id IS NULL
              OR LOWER(pw.item_type) = 'epic'
          )
          AND (v_eff_type IS NULL OR LOWER(w.item_type) = v_eff_type OR EXISTS (
              SELECT 1 FROM public.platform_work_items c2
              WHERE c2.parent_id = w.id AND c2.deleted_at IS NULL AND LOWER(c2.item_type) = v_eff_type
          ))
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
        'total_items', COALESCE((v_kpis->>'total_backlog')::INT, jsonb_array_length(v_stories))
    );
END;
$function$;

GRANT EXECUTE ON FUNCTION public.fn_platform_sync_announcement_lifecycle() TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_list_announcements(TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER, TEXT, TEXT, UUID, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_announcements_stats(UUID, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_upsert_announcement(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, UUID[], TIMESTAMPTZ, TIMESTAMPTZ, UUID, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_admin_announcements_stats(UUID, BOOLEAN) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_admin_announcements_list(UUID, BOOLEAN, TEXT, TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT, INTEGER, INTEGER) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_backlog(UUID, UUID, TEXT, TEXT, INTEGER, INTEGER, UUID, BOOLEAN) TO service_role;
