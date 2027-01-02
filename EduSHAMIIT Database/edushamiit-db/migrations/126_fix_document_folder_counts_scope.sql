-- ============================================================================
-- Migration 126: Scope Document Folder Counts Strictly to Accessible & Tab Docs
-- Ensures folder.document_count matches fn_documents_list_page exactly across
-- all tabs (all, my_documents, shared_with_me, starred, recent, trash) and user
-- access permissions, never counting inaccessible/other-tab documents.
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.fn_documents_folders_fast(
    p_institute_id TEXT,
    p_user_id UUID,
    p_tab TEXT DEFAULT 'all'
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_tab TEXT := COALESCE(NULLIF(LOWER(TRIM(p_tab)), ''), 'all');
    v_inc_del BOOLEAN := (v_tab = 'trash');
    v_rows JSONB := '[]'::jsonb;
BEGIN
    WITH folders_base AS MATERIALIZED (
        SELECT *
        FROM public.fn_user_accessible_folders(p_institute_id, p_user_id) af
        WHERE (v_tab <> 'my_documents' OR af.is_owner = TRUE)
          AND (v_tab <> 'shared_with_me' OR af.is_shared_with_me = TRUE)
    ),
    tab_doc_counts AS (
        SELECT
            d.folder_id,
            COUNT(*)::int AS cnt
        FROM public.fn_user_accessible_documents(p_institute_id, p_user_id, v_inc_del) acc
        JOIN public.user_documents d ON d.id = acc.document_id
        LEFT JOIN public.document_favorites fav
               ON fav.document_id = d.id
              AND fav.user_id = p_user_id
              AND fav.institute_id = p_institute_id
        LEFT JOIN LATERAL (
            SELECT MAX(r.accessed_at) AS last_accessed_at
            FROM public.document_recent_activity r
            WHERE r.document_id = d.id
              AND r.user_id = p_user_id
              AND r.institute_id = p_institute_id
        ) rec ON TRUE
        WHERE d.institute_id = p_institute_id
          AND d.folder_id IS NOT NULL
          AND (
              (v_tab = 'trash' AND d.is_deleted = TRUE AND (d.owner_id = p_user_id OR d.created_by = p_user_id OR d.deleted_by_id = p_user_id))
              OR
              (v_tab <> 'trash' AND COALESCE(d.is_deleted, FALSE) = FALSE AND (
                  v_tab = 'all'
                  OR (v_tab = 'my_documents' AND (acc.is_owner = TRUE OR d.owner_id = p_user_id OR d.created_by = p_user_id))
                  OR (v_tab = 'shared_with_me' AND acc.is_shared_with_me = TRUE)
                  OR (v_tab = 'starred' AND ((d.is_starred = TRUE AND (d.owner_id = p_user_id OR d.created_by = p_user_id)) OR fav.id IS NOT NULL))
                  OR (v_tab = 'recent' AND rec.last_accessed_at IS NOT NULL)
              ))
          )
        GROUP BY d.folder_id
    )
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT
            fb.id, fb.parent_id, fb.name, fb.description, fb.category, fb.color, fb.icon,
            fb.owner_id, fb.owner_name, fb.is_system, fb.created_at, fb.updated_at,
            fb.current_user_permission, fb.is_owner, fb.is_shared_with_me, fb.is_shared,
            fb.allow_download, fb.allow_print,
            COALESCE(fb.shares_count, 0)::int AS shares_count,
            COALESCE(tdc.cnt, 0)::int AS document_count
        FROM folders_base fb
        LEFT JOIN tab_doc_counts tdc ON tdc.folder_id = fb.id
        ORDER BY fb.is_system DESC, fb.name ASC
    ) t;

    RETURN v_rows;
END;
$$;

GRANT EXECUTE ON FUNCTION public.fn_documents_folders_fast(TEXT, UUID, TEXT) TO service_role;

COMMIT;
