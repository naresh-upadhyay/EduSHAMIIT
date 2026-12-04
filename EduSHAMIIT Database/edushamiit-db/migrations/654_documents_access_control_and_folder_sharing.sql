-- Migration 654: Strict Document Access Control & Collaborative Folder Sharing
-- Enforces per-user document isolation (owned, AI-generated/saved, explicitly shared,
-- or inside an owned/shared folder hierarchy) and enables folder-level sharing
-- with recursive subfolder and multi-user upload inheritance.

-- 1. Performance Indexes for access control & folder sharing
CREATE INDEX IF NOT EXISTS idx_document_shares_folder_target
    ON public.document_shares (folder_id, school_id, share_type, target_id)
    WHERE folder_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_document_folders_owner
    ON public.document_folders (school_id, owner_id)
    WHERE COALESCE(is_deleted, FALSE) = FALSE;

CREATE INDEX IF NOT EXISTS idx_user_documents_owner_created
    ON public.user_documents (school_id, owner_id, created_by)
    WHERE COALESCE(is_deleted, FALSE) = FALSE;

CREATE INDEX IF NOT EXISTS idx_user_documents_folder
    ON public.user_documents (school_id, folder_id)
    WHERE COALESCE(is_deleted, FALSE) = FALSE;


-- 2. Permission ranking helper
CREATE OR REPLACE FUNCTION public.fn_doc_perm_rank(p_perm TEXT)
RETURNS INTEGER
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE LOWER(COALESCE(p_perm, ''))
        WHEN 'manager' THEN 4
        WHEN 'editor' THEN 3
        WHEN 'edit' THEN 3
        WHEN 'write' THEN 3
        WHEN 'commenter' THEN 2
        WHEN 'viewer' THEN 1
        WHEN 'view' THEN 1
        WHEN 'read' THEN 1
        ELSE 0
    END;
$$;


-- 3. Share-target matching helper (never grants blanket 'public' org-wide feed leakage)
CREATE OR REPLACE FUNCTION public.fn_doc_share_matches_user(
    p_share_type TEXT,
    p_target_id TEXT,
    p_target_name TEXT,
    p_user_id UUID,
    p_email TEXT,
    p_role TEXT,
    p_department TEXT,
    p_class TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_type TEXT := LOWER(COALESCE(p_share_type, ''));
    v_tid TEXT := BTRIM(COALESCE(p_target_id, ''));
    v_tname TEXT := BTRIM(COALESCE(p_target_name, ''));
    v_email TEXT := BTRIM(COALESCE(p_email, ''));
    v_role TEXT := BTRIM(COALESCE(p_role, ''));
    v_dept TEXT := BTRIM(COALESCE(p_department, ''));
    v_class TEXT := BTRIM(COALESCE(p_class, ''));
BEGIN
    IF v_type = 'user' THEN
        RETURN (
            v_tid = p_user_id::text
            OR (v_email != '' AND (LOWER(v_tid) = LOWER(v_email) OR LOWER(v_tname) = LOWER(v_email)))
        );
    ELSIF v_type = 'role' THEN
        RETURN v_role != '' AND v_tid != '' AND (
            LOWER(v_tid) = LOWER(v_role)
            OR REPLACE(LOWER(v_tid), ' ', '_') = REPLACE(LOWER(v_role), ' ', '_')
        );
    ELSIF v_type = 'department' THEN
        RETURN v_dept != '' AND v_tid != '' AND (
            LOWER(v_tid) = LOWER(v_dept)
            OR LOWER(v_tid) IN ('all', 'all departments')
        );
    ELSIF v_type = 'class' THEN
        RETURN v_class != '' AND v_tid != '' AND (
            LOWER(v_tid) = LOWER(v_class)
            OR LOWER(v_tid) = 'all classes'
            OR REPLACE(LOWER(v_tid), 'class ', '') = REPLACE(LOWER(v_class), 'class ', '')
        );
    END IF;
    RETURN FALSE;
END;
$$;


-- 4. Folder permission & access resolution (inherits down from owned or shared ancestor folders)
CREATE OR REPLACE FUNCTION public.fn_folder_user_access(
    p_school_id TEXT,
    p_folder_id UUID,
    p_user_id UUID
)
RETURNS TABLE (
    can_access BOOLEAN,
    permission_level TEXT,
    allow_download BOOLEAN,
    allow_print BOOLEAN,
    is_owner BOOLEAN,
    is_shared_with_me BOOLEAN
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_email TEXT;
    v_role TEXT;
    v_dept TEXT;
    v_class TEXT;
    v_direct_owner BOOLEAN := FALSE;
    v_anc_owner BOOLEAN := FALSE;
    v_best_perm TEXT := NULL;
    v_allow_dl BOOLEAN := TRUE;
    v_allow_pr BOOLEAN := TRUE;
BEGIN
    IF p_folder_id IS NULL OR p_user_id IS NULL THEN
        RETURN QUERY SELECT FALSE, NULL::TEXT, FALSE, FALSE, FALSE, FALSE;
        RETURN;
    END IF;

    SELECT p.email, p.role, p.department, p.class
    INTO v_email, v_role, v_dept, v_class
    FROM public.profiles p
    WHERE p.id = p_user_id;

    WITH RECURSIVE anc AS (
        SELECT f.id, f.parent_id, f.owner_id, 0 AS depth
        FROM public.document_folders f
        WHERE f.id = p_folder_id
          AND f.school_id = p_school_id
          AND COALESCE(f.is_deleted, FALSE) = FALSE
        UNION ALL
        SELECT pf.id, pf.parent_id, pf.owner_id, anc.depth + 1
        FROM public.document_folders pf
        JOIN anc ON pf.id = anc.parent_id
        WHERE pf.school_id = p_school_id
          AND COALESCE(pf.is_deleted, FALSE) = FALSE
          AND anc.depth < 25
    )
    SELECT
        COALESCE(BOOL_OR(anc.depth = 0 AND anc.owner_id = p_user_id), FALSE),
        COALESCE(BOOL_OR(anc.owner_id = p_user_id), FALSE)
    INTO v_direct_owner, v_anc_owner
    FROM anc;

    -- Also evaluate active folder shares across the ancestor chain
    WITH RECURSIVE anc AS (
        SELECT f.id, f.parent_id, 0 AS depth
        FROM public.document_folders f
        WHERE f.id = p_folder_id
          AND f.school_id = p_school_id
          AND COALESCE(f.is_deleted, FALSE) = FALSE
        UNION ALL
        SELECT pf.id, pf.parent_id, anc.depth + 1
        FROM public.document_folders pf
        JOIN anc ON pf.id = anc.parent_id
        WHERE pf.school_id = p_school_id
          AND COALESCE(pf.is_deleted, FALSE) = FALSE
          AND anc.depth < 25
    ),
    matched_shares AS (
        SELECT
            s.permission_level,
            COALESCE(s.allow_download, TRUE) AS allow_download,
            COALESCE(s.allow_print, TRUE) AS allow_print,
            public.fn_doc_perm_rank(s.permission_level) AS rnk
        FROM public.document_shares s
        JOIN anc ON s.folder_id = anc.id
        WHERE s.school_id = p_school_id
          AND (s.expiry_date IS NULL OR s.expiry_date > NOW())
          AND public.fn_doc_share_matches_user(
              s.share_type, s.target_id, s.target_name,
              p_user_id, v_email, v_role, v_dept, v_class
          )
    )
    SELECT
        (SELECT ms.permission_level FROM matched_shares ms ORDER BY ms.rnk DESC LIMIT 1),
        COALESCE((SELECT BOOL_OR(ms.allow_download) FROM matched_shares ms), FALSE),
        COALESCE((SELECT BOOL_OR(ms.allow_print) FROM matched_shares ms), FALSE)
    INTO v_best_perm, v_allow_dl, v_allow_pr;

    IF v_anc_owner THEN
        RETURN QUERY SELECT TRUE, 'Manager'::TEXT, TRUE, TRUE, v_direct_owner, FALSE;
        RETURN;
    END IF;

    IF v_best_perm IS NOT NULL THEN
        RETURN QUERY SELECT TRUE, v_best_perm, v_allow_dl, v_allow_pr, FALSE, TRUE;
        RETURN;
    END IF;

    RETURN QUERY SELECT FALSE, NULL::TEXT, FALSE, FALSE, FALSE, FALSE;
END;
$$;


-- 5. Document permission & access resolution (owner, creator, direct share, legacy shared_with_id, OR shared/owned folder inheritance)
CREATE OR REPLACE FUNCTION public.fn_document_user_access(
    p_school_id TEXT,
    p_doc_id UUID,
    p_user_id UUID
)
RETURNS TABLE (
    can_access BOOLEAN,
    permission_level TEXT,
    allow_download BOOLEAN,
    allow_print BOOLEAN,
    is_owner BOOLEAN,
    access_source TEXT
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_doc RECORD;
    v_email TEXT;
    v_role TEXT;
    v_dept TEXT;
    v_class TEXT;
    v_doc_perm TEXT := NULL;
    v_doc_dl BOOLEAN := FALSE;
    v_doc_pr BOOLEAN := FALSE;
    v_folder_access RECORD;
    v_best_perm TEXT := NULL;
    v_best_dl BOOLEAN := FALSE;
    v_best_pr BOOLEAN := FALSE;
    v_source TEXT := 'none';
BEGIN
    IF p_doc_id IS NULL OR p_user_id IS NULL THEN
        RETURN QUERY SELECT FALSE, NULL::TEXT, FALSE, FALSE, FALSE, 'none'::TEXT;
        RETURN;
    END IF;

    SELECT d.*
    INTO v_doc
    FROM public.user_documents d
    WHERE d.id = p_doc_id
      AND d.school_id = p_school_id;

    IF NOT FOUND THEN
        RETURN QUERY SELECT FALSE, NULL::TEXT, FALSE, FALSE, FALSE, 'not_found'::TEXT;
        RETURN;
    END IF;

    -- Owner / creator always has full Manager access (including Trash)
    IF v_doc.owner_id = p_user_id OR v_doc.created_by = p_user_id THEN
        RETURN QUERY SELECT TRUE, 'Manager'::TEXT, TRUE, TRUE, TRUE, 'owner'::TEXT;
        RETURN;
    END IF;

    -- Deleted documents in Trash are only visible to the owner/creator (or deleter)
    IF COALESCE(v_doc.is_deleted, FALSE) = TRUE THEN
        IF v_doc.deleted_by_id = p_user_id THEN
            RETURN QUERY SELECT TRUE, 'Manager'::TEXT, TRUE, TRUE, FALSE, 'deleter'::TEXT;
        ELSE
            RETURN QUERY SELECT FALSE, NULL::TEXT, FALSE, FALSE, FALSE, 'trashed'::TEXT;
        END IF;
        RETURN;
    END IF;

    SELECT p.email, p.role, p.department, p.class
    INTO v_email, v_role, v_dept, v_class
    FROM public.profiles p
    WHERE p.id = p_user_id;

    -- Direct document shares
    WITH matched AS (
        SELECT
            s.permission_level,
            COALESCE(s.allow_download, TRUE) AS allow_download,
            COALESCE(s.allow_print, TRUE) AS allow_print,
            public.fn_doc_perm_rank(s.permission_level) AS rnk
        FROM public.document_shares s
        WHERE s.document_id = p_doc_id
          AND s.school_id = p_school_id
          AND (s.expiry_date IS NULL OR s.expiry_date > NOW())
          AND public.fn_doc_share_matches_user(
              s.share_type, s.target_id, s.target_name,
              p_user_id, v_email, v_role, v_dept, v_class
          )
    )
    SELECT
        (SELECT m.permission_level FROM matched m ORDER BY m.rnk DESC LIMIT 1),
        COALESCE((SELECT BOOL_OR(m.allow_download) FROM matched m), FALSE),
        COALESCE((SELECT BOOL_OR(m.allow_print) FROM matched m), FALSE)
    INTO v_doc_perm, v_doc_dl, v_doc_pr;

    IF v_doc_perm IS NOT NULL THEN
        v_best_perm := v_doc_perm;
        v_best_dl := v_doc_dl;
        v_best_pr := v_doc_pr;
        v_source := 'direct_share';
    END IF;

    -- Legacy direct user_documents.shared_with_id
    IF v_doc.shared_with_id = p_user_id THEN
        DECLARE
            v_leg_perm TEXT := CASE
                WHEN LOWER(COALESCE(v_doc.access_type, '')) IN ('edit', 'editor', 'write') THEN 'Editor'
                ELSE 'Viewer'
            END;
        BEGIN
            IF v_best_perm IS NULL OR public.fn_doc_perm_rank(v_leg_perm) > public.fn_doc_perm_rank(v_best_perm) THEN
                v_best_perm := v_leg_perm;
                v_best_dl := TRUE;
                v_best_pr := TRUE;
                v_source := 'shared_with_id';
            END IF;
        END;
    END IF;

    -- Inherited folder access (if folder is owned by user OR shared with user or any ancestor folder)
    IF v_doc.folder_id IS NOT NULL THEN
        SELECT * INTO v_folder_access
        FROM public.fn_folder_user_access(p_school_id, v_doc.folder_id, p_user_id);

        IF COALESCE(v_folder_access.can_access, FALSE) THEN
            IF v_best_perm IS NULL OR public.fn_doc_perm_rank(v_folder_access.permission_level) > public.fn_doc_perm_rank(v_best_perm) THEN
                v_best_perm := v_folder_access.permission_level;
                v_best_dl := v_folder_access.allow_download;
                v_best_pr := v_folder_access.allow_print;
                v_source := CASE WHEN v_folder_access.is_owner THEN 'owned_folder' ELSE 'folder_share' END;
            ELSE
                v_best_dl := v_best_dl OR v_folder_access.allow_download;
                v_best_pr := v_best_pr OR v_folder_access.allow_print;
            END IF;
        END IF;
    END IF;

    IF v_best_perm IS NOT NULL THEN
        RETURN QUERY SELECT TRUE, v_best_perm, v_best_dl, v_best_pr, FALSE, v_source;
        RETURN;
    END IF;

    RETURN QUERY SELECT FALSE, NULL::TEXT, FALSE, FALSE, FALSE, 'forbidden'::TEXT;
END;
$$;


-- 6. Set-returning list of folders accessible to a user (with permission metadata & scoped doc count)
CREATE OR REPLACE FUNCTION public.fn_user_accessible_folders(
    p_school_id TEXT,
    p_user_id UUID
)
RETURNS TABLE (
    id UUID,
    school_id TEXT,
    parent_id UUID,
    name TEXT,
    description TEXT,
    category TEXT,
    color TEXT,
    icon TEXT,
    owner_id UUID,
    owner_name TEXT,
    is_system BOOLEAN,
    is_deleted BOOLEAN,
    created_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ,
    current_user_permission TEXT,
    is_owner BOOLEAN,
    is_shared_with_me BOOLEAN,
    is_shared BOOLEAN,
    allow_download BOOLEAN,
    allow_print BOOLEAN,
    shares_count BIGINT,
    document_count BIGINT
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_email TEXT;
    v_role TEXT;
    v_dept TEXT;
    v_class TEXT;
BEGIN
    SELECT p.email, p.role, p.department, p.class
    INTO v_email, v_role, v_dept, v_class
    FROM public.profiles p
    WHERE p.id = p_user_id;

    RETURN QUERY
    WITH RECURSIVE
    direct_folder_grants AS (
        -- Folders owned by user
        SELECT
            f.id AS folder_id,
            4 AS rnk,
            'Manager'::TEXT AS perm,
            TRUE AS owned_here,
            FALSE AS shared_here,
            TRUE AS dl,
            TRUE AS pr
        FROM public.document_folders f
        WHERE f.school_id = p_school_id
          AND COALESCE(f.is_deleted, FALSE) = FALSE
          AND f.owner_id = p_user_id

        UNION ALL

        -- Folders actively shared with user/role/dept/class
        SELECT
            s.folder_id,
            public.fn_doc_perm_rank(s.permission_level) AS rnk,
            s.permission_level AS perm,
            FALSE AS owned_here,
            TRUE AS shared_here,
            COALESCE(s.allow_download, TRUE) AS dl,
            COALESCE(s.allow_print, TRUE) AS pr
        FROM public.document_shares s
        JOIN public.document_folders f ON f.id = s.folder_id
        WHERE s.folder_id IS NOT NULL
          AND s.school_id = p_school_id
          AND f.school_id = p_school_id
          AND COALESCE(f.is_deleted, FALSE) = FALSE
          AND (s.expiry_date IS NULL OR s.expiry_date > NOW())
          AND public.fn_doc_share_matches_user(
              s.share_type, s.target_id, s.target_name,
              p_user_id, v_email, v_role, v_dept, v_class
          )
    ),
    -- Propagate grants recursively downward to all child subfolders
    tree_grants AS (
        SELECT folder_id, rnk, perm, owned_here, shared_here, dl, pr, 0 AS depth
        FROM direct_folder_grants
        UNION ALL
        SELECT ch.id AS folder_id, tg.rnk, tg.perm, tg.owned_here, tg.shared_here, tg.dl, tg.pr, tg.depth + 1
        FROM public.document_folders ch
        JOIN tree_grants tg ON ch.parent_id = tg.folder_id
        WHERE ch.school_id = p_school_id
          AND COALESCE(ch.is_deleted, FALSE) = FALSE
          AND tg.depth < 25
    ),
    agg_folders AS (
        SELECT
            tg.folder_id,
            MAX(tg.rnk) AS max_rnk,
            BOOL_OR(tg.owned_here) AS any_owned,
            BOOL_OR(tg.shared_here) AS any_shared_to_me,
            BOOL_OR(tg.dl) AS any_dl,
            BOOL_OR(tg.pr) AS any_pr
        FROM tree_grants tg
        GROUP BY tg.folder_id
    ),
    folder_share_counts AS (
        SELECT s.folder_id, COUNT(*) AS cnt
        FROM public.document_shares s
        WHERE s.folder_id IS NOT NULL
          AND s.school_id = p_school_id
          AND (s.expiry_date IS NULL OR s.expiry_date > NOW())
        GROUP BY s.folder_id
    ),
    -- Scoped document counts inside each accessible folder
    folder_doc_counts AS (
        SELECT d.folder_id, COUNT(*) AS cnt
        FROM public.user_documents d
        JOIN agg_folders af ON af.folder_id = d.folder_id
        WHERE d.school_id = p_school_id
          AND COALESCE(d.is_deleted, FALSE) = FALSE
        GROUP BY d.folder_id
    )
    SELECT
        f.id,
        f.school_id,
        f.parent_id,
        f.name,
        f.description,
        f.category,
        f.color,
        f.icon,
        f.owner_id,
        COALESCE(op.full_name, 'User') AS owner_name,
        COALESCE(f.is_system, FALSE) AS is_system,
        COALESCE(f.is_deleted, FALSE) AS is_deleted,
        f.created_at,
        f.updated_at,
        CASE af.max_rnk
            WHEN 4 THEN 'Manager'::TEXT
            WHEN 3 THEN 'Editor'::TEXT
            WHEN 2 THEN 'Commenter'::TEXT
            ELSE 'Viewer'::TEXT
        END AS current_user_permission,
        (f.owner_id = p_user_id OR af.any_owned) AS is_owner,
        (NOT (f.owner_id = p_user_id OR af.any_owned) AND af.any_shared_to_me) AS is_shared_with_me,
        (COALESCE(fsc.cnt, 0) > 0) AS is_shared,
        (f.owner_id = p_user_id OR af.any_owned OR af.any_dl) AS allow_download,
        (f.owner_id = p_user_id OR af.any_owned OR af.any_pr) AS allow_print,
        COALESCE(fsc.cnt, 0) AS shares_count,
        COALESCE(fdc.cnt, 0) AS document_count
    FROM agg_folders af
    JOIN public.document_folders f ON f.id = af.folder_id
    LEFT JOIN public.profiles op ON op.id = f.owner_id
    LEFT JOIN folder_share_counts fsc ON fsc.folder_id = f.id
    LEFT JOIN folder_doc_counts fdc ON fdc.folder_id = f.id
    ORDER BY COALESCE(f.is_system, FALSE) DESC, f.name ASC;
END;
$$;


-- 7. Set-returning list of documents accessible to a user with exact effective permissions
--    Covers: (a) uploaded/AI-generated/saved/owned by user, (b) directly shared via document_shares
--    or legacy shared_with_id, (c) inside any owned or shared folder (including nested subfolders).
CREATE OR REPLACE FUNCTION public.fn_user_accessible_documents(
    p_school_id TEXT,
    p_user_id UUID,
    p_include_deleted BOOLEAN DEFAULT FALSE
)
RETURNS TABLE (
    document_id UUID,
    permission_level TEXT,
    allow_download BOOLEAN,
    allow_print BOOLEAN,
    is_owner BOOLEAN,
    is_shared_with_me BOOLEAN
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_email TEXT;
    v_role TEXT;
    v_dept TEXT;
    v_class TEXT;
BEGIN
    IF p_user_id IS NULL THEN
        RETURN;
    END IF;

    SELECT p.email, p.role, p.department, p.class
    INTO v_email, v_role, v_dept, v_class
    FROM public.profiles p
    WHERE p.id = p_user_id;

    RETURN QUERY
    WITH
    accessible_folders AS (
        SELECT
            af.id AS folder_id,
            public.fn_doc_perm_rank(af.current_user_permission) AS rnk,
            af.is_owner AS f_is_owner,
            af.is_shared_with_me AS f_is_shared_with_me,
            af.allow_download AS f_dl,
            af.allow_print AS f_pr
        FROM public.fn_user_accessible_folders(p_school_id, p_user_id) af
    ),
    grants AS (
        -- (a) Owned or created by user (uploaded by me, AI-generated by me, saved by me)
        SELECT
            d.id AS doc_id,
            4 AS rnk,
            TRUE AS dl,
            TRUE AS pr,
            TRUE AS own,
            FALSE AS swm
        FROM public.user_documents d
        WHERE d.school_id = p_school_id
          AND (p_include_deleted OR COALESCE(d.is_deleted, FALSE) = FALSE)
          AND (d.owner_id = p_user_id OR d.created_by = p_user_id)

        UNION ALL

        -- (a2) Soft-deleted by me
        SELECT
            d.id AS doc_id,
            4 AS rnk,
            TRUE AS dl,
            TRUE AS pr,
            FALSE AS own,
            FALSE AS swm
        FROM public.user_documents d
        WHERE p_include_deleted = TRUE
          AND d.school_id = p_school_id
          AND COALESCE(d.is_deleted, FALSE) = TRUE
          AND d.deleted_by_id = p_user_id

        UNION ALL

        -- (b) Directly shared via document_shares (user, role, department, class)
        SELECT
            s.document_id AS doc_id,
            public.fn_doc_perm_rank(s.permission_level) AS rnk,
            COALESCE(s.allow_download, TRUE) AS dl,
            COALESCE(s.allow_print, TRUE) AS pr,
            FALSE AS own,
            TRUE AS swm
        FROM public.document_shares s
        JOIN public.user_documents d ON d.id = s.document_id
        WHERE s.document_id IS NOT NULL
          AND s.school_id = p_school_id
          AND d.school_id = p_school_id
          AND COALESCE(d.is_deleted, FALSE) = FALSE
          AND (s.expiry_date IS NULL OR s.expiry_date > NOW())
          AND public.fn_doc_share_matches_user(
              s.share_type, s.target_id, s.target_name,
              p_user_id, v_email, v_role, v_dept, v_class
          )

        UNION ALL

        -- (b2) Legacy shared_with_id column on user_documents
        SELECT
            d.id AS doc_id,
            CASE WHEN LOWER(COALESCE(d.access_type, '')) IN ('edit', 'editor', 'write') THEN 3 ELSE 1 END AS rnk,
            TRUE AS dl,
            TRUE AS pr,
            FALSE AS own,
            TRUE AS swm
        FROM public.user_documents d
        WHERE d.school_id = p_school_id
          AND COALESCE(d.is_deleted, FALSE) = FALSE
          AND d.shared_with_id = p_user_id

        UNION ALL

        -- (c) Inherited from owned or shared folder (including nested subfolders & multi-user uploads)
        SELECT
            d.id AS doc_id,
            af.rnk AS rnk,
            af.f_dl AS dl,
            af.f_pr AS pr,
            af.f_is_owner AS own,
            af.f_is_shared_with_me AS swm
        FROM public.user_documents d
        JOIN accessible_folders af ON af.folder_id = d.folder_id
        WHERE d.school_id = p_school_id
          AND COALESCE(d.is_deleted, FALSE) = FALSE
    )
    SELECT
        g.doc_id AS document_id,
        CASE MAX(g.rnk)
            WHEN 4 THEN 'Manager'::TEXT
            WHEN 3 THEN 'Editor'::TEXT
            WHEN 2 THEN 'Commenter'::TEXT
            ELSE 'Viewer'::TEXT
        END AS permission_level,
        BOOL_OR(g.dl) AS allow_download,
        BOOL_OR(g.pr) AS allow_print,
        BOOL_OR(g.own) AS is_owner,
        (NOT BOOL_OR(g.own) AND BOOL_OR(g.swm)) AS is_shared_with_me
    FROM grants g
    GROUP BY g.doc_id;
END;
$$;

