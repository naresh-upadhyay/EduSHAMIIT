-- Migration 121: High-Speed PostgreSQL Documents CRUD, Trigram Indexes, Denormalized Counters
-- and Vault-Linked Pluggable Multi-Server Storage Architecture (Local / S3 / Supabase / FTP / SFTP)

BEGIN;

CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS btree_gin;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 1. Extend Vault secret_type check to allow storage server credential types & config
ALTER TABLE public.platform_vault_secrets
    DROP CONSTRAINT IF EXISTS platform_vault_secrets_secret_type_check;
ALTER TABLE public.platform_vault_secrets
    ADD CONSTRAINT platform_vault_secrets_secret_type_check
    CHECK (secret_type = ANY (ARRAY[
        'api_key'::text,
        'database'::text,
        'webhook'::text,
        'oauth'::text,
        'smtp'::text,
        'encryption'::text,
        'certificate'::text,
        'config'::text,
        'storage_ftp'::text,
        'storage_sftp'::text,
        'storage_s3'::text,
        'storage_supabase'::text,
        'other'::text
    ]));

-- 2. Storage Profile Registry & Background Migration Jobs
CREATE TABLE IF NOT EXISTS public.storage_profiles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id TEXT NULL,
    profile_name TEXT NOT NULL,
    driver TEXT NOT NULL CHECK (driver IN ('local', 'supabase', 's3_minio', 'ftp', 'sftp')),
    vault_secret_name TEXT NULL,
    vault_secret_id UUID NULL,
    base_path TEXT NOT NULL DEFAULT '',
    bucket_name TEXT NULL,
    public_base_url TEXT NULL,
    options JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_active BOOLEAN NOT NULL DEFAULT FALSE,
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    is_read_only BOOLEAN NOT NULL DEFAULT FALSE,
    health_status TEXT NOT NULL DEFAULT 'untested',
    last_tested_at TIMESTAMPTZ NULL,
    last_latency_ms INT NULL,
    last_error TEXT NULL,
    created_by UUID NULL,
    updated_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_storage_profiles_active_scope
    ON public.storage_profiles (COALESCE(institute_id, '__GLOBAL__'))
    WHERE is_active = TRUE;

CREATE INDEX IF NOT EXISTS idx_storage_profiles_scope_driver
    ON public.storage_profiles (COALESCE(institute_id, '__GLOBAL__'), driver, updated_at DESC);

ALTER TABLE public.storage_profiles ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS sr_full_storage_profiles ON public.storage_profiles;
CREATE POLICY sr_full_storage_profiles ON public.storage_profiles
    USING (auth.role() = 'service_role')
    WITH CHECK (auth.role() = 'service_role');

INSERT INTO public.storage_profiles (
    id, institute_id, profile_name, driver, base_path, options,
    is_active, is_default, health_status
)
VALUES (
    '00000000-0000-0000-0000-000000000001'::uuid,
    NULL,
    'Primary Local Volume',
    'local',
    'assets/documents',
    '{"read_through_cache": true}'::jsonb,
    NOT EXISTS (SELECT 1 FROM public.storage_profiles WHERE institute_id IS NULL AND is_active = TRUE),
    TRUE,
    'healthy'
)
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.storage_migration_jobs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institute_id TEXT NULL,
    source_profile_id UUID NULL REFERENCES public.storage_profiles(id) ON DELETE SET NULL,
    source_driver TEXT NULL,
    target_profile_id UUID NOT NULL REFERENCES public.storage_profiles(id) ON DELETE CASCADE,
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'running', 'completed', 'failed', 'cancelled')),
    total_files INT NOT NULL DEFAULT 0,
    migrated_files INT NOT NULL DEFAULT 0,
    skipped_files INT NOT NULL DEFAULT 0,
    failed_files INT NOT NULL DEFAULT 0,
    bytes_copied BIGINT NOT NULL DEFAULT 0,
    last_error TEXT NULL,
    started_at TIMESTAMPTZ NULL,
    completed_at TIMESTAMPTZ NULL,
    created_by UUID NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_storage_migration_jobs_scope
    ON public.storage_migration_jobs (COALESCE(institute_id, '__GLOBAL__'), created_at DESC);

ALTER TABLE public.storage_migration_jobs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS sr_full_storage_migration_jobs ON public.storage_migration_jobs;
CREATE POLICY sr_full_storage_migration_jobs ON public.storage_migration_jobs
    USING (auth.role() = 'service_role')
    WITH CHECK (auth.role() = 'service_role');

-- 3. Additive Per-File Storage Provenance + Denormalized Rollup Counters
ALTER TABLE public.user_documents
    ADD COLUMN IF NOT EXISTS versions_count INT NOT NULL DEFAULT 1,
    ADD COLUMN IF NOT EXISTS shares_count INT NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS storage_driver TEXT NOT NULL DEFAULT 'local',
    ADD COLUMN IF NOT EXISTS storage_profile_id UUID NULL REFERENCES public.storage_profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS storage_bucket TEXT NULL,
    ADD COLUMN IF NOT EXISTS remote_key TEXT NULL,
    ADD COLUMN IF NOT EXISTS checksum_sha256 TEXT NULL,
    ADD COLUMN IF NOT EXISTS storage_sync_status TEXT NOT NULL DEFAULT 'synced';

ALTER TABLE public.document_versions
    ADD COLUMN IF NOT EXISTS storage_driver TEXT NOT NULL DEFAULT 'local',
    ADD COLUMN IF NOT EXISTS storage_profile_id UUID NULL REFERENCES public.storage_profiles(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS storage_bucket TEXT NULL,
    ADD COLUMN IF NOT EXISTS remote_key TEXT NULL;

ALTER TABLE public.document_folders
    ADD COLUMN IF NOT EXISTS active_docs_count INT NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS shares_count INT NOT NULL DEFAULT 0;

-- Backfill denormalized counters once cleanly
UPDATE public.user_documents d
SET
    versions_count = GREATEST(1, COALESCE((SELECT COUNT(*)::int FROM public.document_versions v WHERE v.document_id = d.id), 1)),
    shares_count = COALESCE((SELECT COUNT(*)::int FROM public.document_shares s WHERE s.document_id = d.id), 0);

UPDATE public.document_folders f
SET
    active_docs_count = COALESCE((SELECT COUNT(*)::int FROM public.user_documents d WHERE d.folder_id = f.id AND COALESCE(d.is_deleted, FALSE) = FALSE), 0),
    shares_count = COALESCE((SELECT COUNT(*)::int FROM public.document_shares s WHERE s.folder_id = f.id), 0);

-- 4. High-Speed Trigram, Tag GIN, and Covering Partial Indexes
CREATE INDEX IF NOT EXISTS idx_user_docs_search_title_trgm
    ON public.user_documents USING GIN (LOWER(COALESCE(title, '')) gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_user_docs_search_fname_trgm
    ON public.user_documents USING GIN (LOWER(COALESCE(file_name, '')) gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_user_docs_search_desc_trgm
    ON public.user_documents USING GIN (LOWER(COALESCE(description, '')) gin_trgm_ops);
CREATE INDEX IF NOT EXISTS idx_user_docs_tags_gin
    ON public.user_documents USING GIN (tags);
CREATE INDEX IF NOT EXISTS idx_user_docs_storage_prov
    ON public.user_documents (storage_profile_id, storage_driver, updated_at DESC)
    WHERE COALESCE(is_deleted, FALSE) = FALSE;
CREATE INDEX IF NOT EXISTS idx_user_docs_inst_created_active
    ON public.user_documents (institute_id, created_at DESC, id DESC)
    WHERE COALESCE(is_deleted, FALSE) = FALSE;
CREATE INDEX IF NOT EXISTS idx_doc_recent_act_lookup
    ON public.document_recent_activity (institute_id, user_id, document_id, accessed_at DESC);
CREATE INDEX IF NOT EXISTS idx_doc_favorites_lookup
    ON public.document_favorites (institute_id, user_id, document_id);

-- 5. Triggers for Instant Rollup Counters
CREATE OR REPLACE FUNCTION public.fn_trg_doc_versions_counter()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' AND NEW.document_id IS NOT NULL THEN
        UPDATE public.user_documents
        SET versions_count = (SELECT COUNT(*)::int FROM public.document_versions WHERE document_id = NEW.document_id)
        WHERE id = NEW.document_id;
    ELSIF TG_OP = 'DELETE' AND OLD.document_id IS NOT NULL THEN
        UPDATE public.user_documents
        SET versions_count = GREATEST(1, (SELECT COUNT(*)::int FROM public.document_versions WHERE document_id = OLD.document_id))
        WHERE id = OLD.document_id;
    END IF;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_doc_versions_counter ON public.document_versions;
CREATE TRIGGER trg_doc_versions_counter
AFTER INSERT OR DELETE ON public.document_versions
FOR EACH ROW EXECUTE FUNCTION public.fn_trg_doc_versions_counter();

CREATE OR REPLACE FUNCTION public.fn_trg_doc_shares_counter()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_doc UUID := CASE WHEN TG_OP = 'DELETE' THEN OLD.document_id ELSE NEW.document_id END;
    v_fld UUID := CASE WHEN TG_OP = 'DELETE' THEN OLD.folder_id ELSE NEW.folder_id END;
BEGIN
    IF v_doc IS NOT NULL THEN
        UPDATE public.user_documents
        SET shares_count = (SELECT COUNT(*)::int FROM public.document_shares WHERE document_id = v_doc)
        WHERE id = v_doc;
    END IF;
    IF v_fld IS NOT NULL THEN
        UPDATE public.document_folders
        SET shares_count = (SELECT COUNT(*)::int FROM public.document_shares WHERE folder_id = v_fld)
        WHERE id = v_fld;
    END IF;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_doc_shares_counter ON public.document_shares;
CREATE TRIGGER trg_doc_shares_counter
AFTER INSERT OR UPDATE OR DELETE ON public.document_shares
FOR EACH ROW EXECUTE FUNCTION public.fn_trg_doc_shares_counter();

CREATE OR REPLACE FUNCTION public.fn_trg_folder_docs_counter()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_old_fid UUID := CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN OLD.folder_id ELSE NULL END;
    v_new_fid UUID := CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN NEW.folder_id ELSE NULL END;
BEGIN
    IF v_old_fid IS NOT NULL AND (TG_OP = 'DELETE' OR v_old_fid IS DISTINCT FROM v_new_fid OR OLD.is_deleted IS DISTINCT FROM NEW.is_deleted) THEN
        UPDATE public.document_folders
        SET active_docs_count = (
            SELECT COUNT(*)::int FROM public.user_documents
            WHERE folder_id = v_old_fid AND COALESCE(is_deleted, FALSE) = FALSE
        )
        WHERE id = v_old_fid;
    END IF;
    IF v_new_fid IS NOT NULL AND (TG_OP = 'INSERT' OR v_old_fid IS DISTINCT FROM v_new_fid OR OLD.is_deleted IS DISTINCT FROM NEW.is_deleted) THEN
        UPDATE public.document_folders
        SET active_docs_count = (
            SELECT COUNT(*)::int FROM public.user_documents
            WHERE folder_id = v_new_fid AND COALESCE(is_deleted, FALSE) = FALSE
        )
        WHERE id = v_new_fid;
    END IF;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_folder_docs_counter ON public.user_documents;
CREATE TRIGGER trg_folder_docs_counter
AFTER INSERT OR UPDATE OF folder_id, is_deleted OR DELETE ON public.user_documents
FOR EACH ROW EXECUTE FUNCTION public.fn_trg_folder_docs_counter();

-- 6. Single-Pass High-Speed Document Stats, Folders, List & Workspace Bootstrap SPs

CREATE OR REPLACE FUNCTION public.fn_documents_stats_fast(
    p_institute_id TEXT,
    p_user_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_total BIGINT := 0;
    v_bytes BIGINT := 0;
    v_shared BIGINT := 0;
    v_recent_7d BIGINT := 0;
    v_recent_today BIGINT := 0;
    v_pending BIGINT := 0;
    v_expiring BIGINT := 0;
    v_quota BIGINT := 5368709120; -- 5 GB default display quota
    v_pct INT := 0;
    v_label TEXT := '0 KB';
BEGIN
    SELECT
        COUNT(*),
        COALESCE(SUM(COALESCE(d.file_size, 0)), 0),
        COUNT(*) FILTER (WHERE acc.is_shared_with_me = TRUE),
        COUNT(*) FILTER (WHERE d.created_at >= NOW() - INTERVAL '7 days'),
        COUNT(*) FILTER (WHERE d.created_at >= CURRENT_DATE),
        COUNT(*) FILTER (WHERE d.approval_status = 'Pending'),
        COUNT(*) FILTER (WHERE d.expiry_date IS NOT NULL AND d.expiry_date BETWEEN CURRENT_DATE AND (CURRENT_DATE + INTERVAL '30 days'))
    INTO v_total, v_bytes, v_shared, v_recent_7d, v_recent_today, v_pending, v_expiring
    FROM public.fn_user_accessible_documents(p_institute_id, p_user_id, FALSE) acc
    JOIN public.user_documents d ON d.id = acc.document_id
    WHERE d.institute_id = p_institute_id AND COALESCE(d.is_deleted, FALSE) = FALSE;

    IF v_bytes > 0 THEN
        v_pct := LEAST(100, GREATEST(1, ROUND((v_bytes::numeric / v_quota::numeric) * 100)::int));
        IF v_bytes < 1048576 THEN
            v_label := ROUND(v_bytes::numeric / 1024.0, 1)::text || ' KB';
        ELSIF v_bytes < 1073741824 THEN
            v_label := ROUND(v_bytes::numeric / 1048576.0, 1)::text || ' MB';
        ELSE
            v_label := ROUND(v_bytes::numeric / 1073741824.0, 2)::text || ' GB';
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'total_documents', COALESCE(v_total, 0),
        'shared_documents', COALESCE(v_shared, 0),
        'storage_used_bytes', COALESCE(v_bytes, 0),
        'storage_used_label', v_label,
        'storage_quota_bytes', v_quota,
        'storage_quota_label', '5 GB',
        'storage_percentage', v_pct,
        'recent_uploads', COALESCE(v_recent_7d, 0),
        'recent_today', COALESCE(v_recent_today, 0),
        'pending_approvals', COALESCE(v_pending, 0),
        'expiring_soon', COALESCE(v_expiring, 0)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_documents_list_page(
    p_institute_id TEXT,
    p_user_id UUID,
    p_tab TEXT DEFAULT 'all',
    p_folder_id UUID DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_file_type TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_owner_id UUID DEFAULT NULL,
    p_approval_status TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 12
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_tab TEXT := COALESCE(NULLIF(LOWER(TRIM(p_tab)), ''), 'all');
    v_inc_del BOOLEAN := (v_tab = 'trash');
    v_sb TEXT := COALESCE(NULLIF(LOWER(TRIM(p_sort_by)), ''), 'created_at');
    v_sd TEXT := CASE WHEN LOWER(COALESCE(p_sort_order, 'desc')) = 'asc' THEN 'ASC' ELSE 'DESC' END;
    v_page INT := GREATEST(COALESCE(p_page, 1), 1);
    v_ps INT := LEAST(GREATEST(COALESCE(p_page_size, 12), 1), 100);
    v_off INT := (v_page - 1) * v_ps;
    v_search TEXT := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
    v_cat TEXT := NULLIF(LOWER(TRIM(COALESCE(p_category, ''))), '');
    v_ft TEXT := NULLIF(UPPER(TRIM(COALESCE(p_file_type, ''))), '');
    v_dept TEXT := NULLIF(LOWER(TRIM(COALESCE(p_department, ''))), '');
    v_appr TEXT := NULLIF(LOWER(TRIM(COALESCE(p_approval_status, ''))), '');
    v_owner_ids UUID[];
    v_total INT := 0;
    v_items JSONB := '[]'::jsonb;
    v_cat_counts JSONB := '{}'::jsonb;
BEGIN
    IF v_cat = 'all' THEN v_cat := NULL; END IF;
    IF v_ft = 'ALL' THEN v_ft := NULL; END IF;
    IF v_dept = 'all' THEN v_dept := NULL; END IF;
    IF v_appr = 'all' THEN v_appr := NULL; END IF;

    IF p_owner_id IS NOT NULL THEN
        v_owner_ids := ARRAY[p_owner_id];
    END IF;

    WITH acc AS MATERIALIZED (
        SELECT
            a.document_id,
            a.permission_level,
            a.allow_download,
            a.allow_print,
            a.is_owner,
            a.is_shared_with_me
        FROM public.fn_user_accessible_documents(p_institute_id, p_user_id, v_inc_del) a
    ),
    cat_agg AS (
        SELECT LOWER(COALESCE(d.category, 'others')) AS cat, COUNT(*)::int AS cnt
        FROM acc
        JOIN public.user_documents d ON d.id = acc.document_id
        WHERE d.institute_id = p_institute_id
          AND (v_inc_del = TRUE OR COALESCE(d.is_deleted, FALSE) = FALSE)
        GROUP BY 1
    ),
    filtered AS (
        SELECT
            d.id, d.institute_id, d.owner_id, d.folder_id, d.title, d.description, d.category,
            d.file_url, d.file_name, d.file_size, d.mime_type, d.storage_path,
            (d.content IS NOT NULL AND length(d.content) > 0) AS has_content,
            d.department, d.tags, d.file_type, d.access_type, d.approval_status, d.approval_notes,
            d.version_number, d.is_starred, d.is_archived, d.is_deleted, d.deleted_at,
            d.expiry_date, d.download_count, d.preview_count, d.created_at, d.updated_at,
            d.versions_count, d.shares_count,
            d.storage_driver, d.storage_profile_id, d.storage_bucket, d.remote_key, d.checksum_sha256, d.storage_sync_status,
            f.name AS folder_name,
            COALESCE(p.full_name, pu.full_name, 'User') AS owner_name,
            COALESCE(p.role, CASE WHEN pu.is_platform_owner THEN 'platform_owner' ELSE 'member' END) AS owner_role,
            p.avatar_url AS owner_avatar,
            (fav.id IS NOT NULL) AS user_has_starred,
            acc.permission_level AS current_user_permission,
            acc.allow_download,
            acc.allow_print,
            acc.is_owner,
            acc.is_shared_with_me,
            rec.last_accessed_at,
            COUNT(*) OVER()::int AS _total_count
        FROM acc
        JOIN public.user_documents d ON d.id = acc.document_id
        LEFT JOIN public.document_folders f ON f.id = d.folder_id
        LEFT JOIN public.profiles p ON p.id = d.owner_id
        LEFT JOIN public.platform_users pu ON pu.id = d.owner_id
        LEFT JOIN public.document_favorites fav ON fav.document_id = d.id AND fav.user_id = p_user_id AND fav.institute_id = p_institute_id
        LEFT JOIN LATERAL (
            SELECT MAX(r.accessed_at) AS last_accessed_at
            FROM public.document_recent_activity r
            WHERE r.document_id = d.id AND r.user_id = p_user_id AND r.institute_id = p_institute_id
        ) rec ON TRUE
        WHERE d.institute_id = p_institute_id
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
          AND (p_folder_id IS NULL OR d.folder_id = p_folder_id)
          AND (v_owner_ids IS NULL OR d.owner_id = ANY(v_owner_ids))
          AND (v_cat IS NULL OR LOWER(COALESCE(d.category, '')) = v_cat)
          AND (v_ft IS NULL OR UPPER(COALESCE(d.file_type, '')) = v_ft)
          AND (v_dept IS NULL OR LOWER(COALESCE(d.department, '')) = v_dept)
          AND (v_appr IS NULL OR LOWER(COALESCE(d.approval_status, '')) = v_appr)
          AND (
              v_search IS NULL
              OR LOWER(COALESCE(d.title, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(d.file_name, '')) LIKE '%' || v_search || '%'
              OR LOWER(COALESCE(d.description, '')) LIKE '%' || v_search || '%'
              OR v_search = ANY(COALESCE(d.tags, ARRAY[]::text[]))
          )
        ORDER BY
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('name', 'title') THEN LOWER(COALESCE(d.title, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('name', 'title') THEN LOWER(COALESCE(d.title, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'file_size' THEN COALESCE(d.file_size, 0) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'file_size' THEN COALESCE(d.file_size, 0) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'updated_at' THEN d.updated_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'updated_at' THEN d.updated_at END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'file_type' THEN LOWER(COALESCE(d.file_type, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'file_type' THEN LOWER(COALESCE(d.file_type, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb = 'category' THEN LOWER(COALESCE(d.category, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb = 'category' THEN LOWER(COALESCE(d.category, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('status', 'approval_status') THEN LOWER(COALESCE(d.approval_status, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('status', 'approval_status') THEN LOWER(COALESCE(d.approval_status, '')) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' AND v_sb IN ('owner', 'owner_name') THEN LOWER(COALESCE(p.full_name, pu.full_name, '')) END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' AND v_sb IN ('owner', 'owner_name') THEN LOWER(COALESCE(p.full_name, pu.full_name, '')) END DESC NULLS LAST,
            CASE WHEN v_tab = 'recent' AND v_sb = 'created_at' THEN COALESCE(rec.last_accessed_at, d.updated_at, d.created_at) END DESC NULLS LAST,
            CASE WHEN v_sd = 'ASC' THEN d.created_at END ASC NULLS LAST,
            CASE WHEN v_sd = 'DESC' THEN d.created_at END DESC NULLS LAST,
            d.id DESC
        LIMIT v_ps OFFSET v_off
    ),
    cjson AS (
        SELECT COALESCE(jsonb_object_agg(cat, cnt), '{}'::jsonb) AS obj FROM cat_agg
    )
    SELECT
        COALESCE((SELECT MAX(fl._total_count) FROM filtered fl), 0),
        COALESCE((
            SELECT jsonb_agg(
                (to_jsonb(fl) - '_total_count')
                || jsonb_build_object(
                    'is_starred', CASE WHEN fl.user_has_starred THEN TRUE WHEN fl.is_owner THEN COALESCE(fl.is_starred, FALSE) ELSE FALSE END,
                    'owner', jsonb_build_object('full_name', COALESCE(fl.owner_name, 'User'))
                )
            )
            FROM filtered fl
        ), '[]'::jsonb),
        (SELECT obj FROM cjson)
    INTO v_total, v_items, v_cat_counts;

    RETURN jsonb_build_object(
        'items', COALESCE(v_items, '[]'::jsonb),
        'documents', COALESCE(v_items, '[]'::jsonb),
        'total', COALESCE(v_total, 0),
        'page', v_page,
        'page_size', v_ps,
        'total_pages', CASE WHEN COALESCE(v_total, 0) > 0 THEN CEIL(v_total::numeric / v_ps::numeric)::int ELSE 1 END,
        'category_counts', COALESCE(v_cat_counts, '{}'::jsonb)
    );
END;
$$;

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
    v_rows JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_rows
    FROM (
        SELECT
            af.id, af.parent_id, af.name, af.description, af.category, af.color, af.icon,
            af.owner_id, af.owner_name, af.is_system, af.created_at, af.updated_at,
            af.current_user_permission, af.is_owner, af.is_shared_with_me, af.is_shared,
            af.allow_download, af.allow_print,
            COALESCE(af.shares_count, 0)::int AS shares_count,
            COALESCE(af.document_count, 0)::int AS document_count
        FROM public.fn_user_accessible_folders(p_institute_id, p_user_id) af
        WHERE (v_tab <> 'my_documents' OR af.is_owner = TRUE)
          AND (v_tab <> 'shared_with_me' OR af.is_shared_with_me = TRUE)
        ORDER BY af.is_system DESC, af.name ASC
    ) t;

    RETURN v_rows;
END;
$$;

-- 7. Vault Secret Resolution SP (reads across vault.secrets, platform_vault_secrets, encrypted_vault_secrets)
CREATE OR REPLACE FUNCTION public.fn_doc_resolve_vault_secret_raw(
    p_secret_name TEXT DEFAULT NULL,
    p_secret_id UUID DEFAULT NULL,
    p_enc_keys TEXT[] DEFAULT ARRAY['edushamiit_platform_vault_key']::text[]
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'vault', 'extensions', 'pg_catalog'
AS $$
DECLARE
    v_name TEXT := NULLIF(TRIM(COALESCE(p_secret_name, '')), '');
    v_val TEXT := NULL;
    v_found_name TEXT := NULL;
    v_found_id UUID := NULL;
    v_found_type TEXT := NULL;
    v_k TEXT;
BEGIN
    -- 1. Try platform_vault_secrets
    IF v_name IS NOT NULL OR p_secret_id IS NOT NULL THEN
        FOR v_k IN SELECT unnest(COALESCE(p_enc_keys, ARRAY['edushamiit_platform_vault_key']::text[]))
        LOOP
            BEGIN
                SELECT s.id, s.secret_name, s.secret_type, pgp_sym_decrypt(s.encrypted_value, v_k)::text
                INTO v_found_id, v_found_name, v_found_type, v_val
                FROM public.platform_vault_secrets s
                WHERE LOWER(COALESCE(s.status, 'active')) = 'active'
                  AND s.encrypted_value IS NOT NULL
                  AND (
                      (p_secret_id IS NOT NULL AND s.id = p_secret_id)
                      OR (v_name IS NOT NULL AND LOWER(s.secret_name) = LOWER(v_name))
                  )
                ORDER BY s.updated_at DESC
                LIMIT 1;
                IF v_val IS NOT NULL THEN EXIT; END IF;
            EXCEPTION WHEN OTHERS THEN
                v_val := NULL;
            END;
        END LOOP;
    END IF;

    -- 2. Try Supabase Vault (vault.decrypted_secrets + vault_secret_metadata)
    IF v_val IS NULL AND (v_name IS NOT NULL OR p_secret_id IS NOT NULL) THEN
        BEGIN
            SELECT s.id, s.name, COALESCE(m.secret_type, 'other'), s.decrypted_secret
            INTO v_found_id, v_found_name, v_found_type, v_val
            FROM vault.decrypted_secrets s
            LEFT JOIN public.vault_secret_metadata m ON m.secret_id = s.id
            WHERE (
                (p_secret_id IS NOT NULL AND s.id = p_secret_id)
                OR (v_name IS NOT NULL AND (LOWER(s.name) = LOWER(v_name) OR LOWER(COALESCE(m.secret_key_name, '')) = LOWER(v_name)))
            )
            ORDER BY s.updated_at DESC
            LIMIT 1;
        EXCEPTION WHEN OTHERS THEN
            v_val := NULL;
        END;
    END IF;

    -- 3. Try encrypted_vault_secrets if present (Master schema)
    IF v_val IS NULL AND to_regclass('public.encrypted_vault_secrets') IS NOT NULL AND (v_name IS NOT NULL OR p_secret_id IS NOT NULL) THEN
        FOR v_k IN SELECT unnest(COALESCE(p_enc_keys, ARRAY['edushamiit_platform_vault_key']::text[]))
        LOOP
            BEGIN
                EXECUTE '
                    SELECT id, secret_name, secret_type, pgp_sym_decrypt(encrypted_value, $1)::text
                    FROM public.encrypted_vault_secrets
                    WHERE COALESCE(is_active, TRUE) = TRUE
                      AND encrypted_value IS NOT NULL
                      AND (($2 IS NOT NULL AND id = $2) OR ($3 IS NOT NULL AND LOWER(secret_name) = LOWER($3)))
                    ORDER BY updated_at DESC
                    LIMIT 1'
                INTO v_found_id, v_found_name, v_found_type, v_val
                USING v_k, p_secret_id, v_name;
                IF v_val IS NOT NULL THEN EXIT; END IF;
            EXCEPTION WHEN OTHERS THEN
                v_val := NULL;
            END;
        END LOOP;
    END IF;

    RETURN jsonb_build_object(
        'found', (v_val IS NOT NULL),
        'secret_id', v_found_id,
        'secret_name', v_found_name,
        'secret_type', v_found_type,
        'secret_value', v_val
    );
END;
$$;

-- 8. Storage Profile CRUD & Migration Job SPs
CREATE OR REPLACE FUNCTION public.fn_storage_profile_list(
    p_institute_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_items JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT
            sp.*,
            (SELECT COUNT(*)::int FROM public.user_documents d WHERE d.storage_profile_id = sp.id AND COALESCE(d.is_deleted, FALSE) = FALSE) AS documents_count,
            COALESCE((SELECT SUM(COALESCE(d.file_size, 0))::bigint FROM public.user_documents d WHERE d.storage_profile_id = sp.id AND COALESCE(d.is_deleted, FALSE) = FALSE), 0) AS total_bytes
        FROM public.storage_profiles sp
        WHERE (p_institute_id IS NULL AND sp.institute_id IS NULL)
           OR (p_institute_id IS NOT NULL AND (sp.institute_id = p_institute_id OR sp.institute_id IS NULL))
        ORDER BY (sp.institute_id = p_institute_id) DESC NULLS LAST, sp.is_active DESC, sp.is_default DESC, sp.created_at ASC
    ) t;

    RETURN jsonb_build_object('items', v_items);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_storage_profile_get_active(
    p_institute_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_row JSONB;
BEGIN
    SELECT to_jsonb(sp)
    INTO v_row
    FROM public.storage_profiles sp
    WHERE sp.is_active = TRUE
      AND (
          (p_institute_id IS NOT NULL AND sp.institute_id = p_institute_id)
          OR sp.institute_id IS NULL
      )
    ORDER BY (sp.institute_id IS NOT NULL) DESC, sp.updated_at DESC
    LIMIT 1;

    IF v_row IS NULL THEN
        SELECT to_jsonb(sp) INTO v_row
        FROM public.storage_profiles sp
        WHERE sp.id = '00000000-0000-0000-0000-000000000001'::uuid
        LIMIT 1;
    END IF;

    RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_storage_profile_get_by_id(
    p_profile_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_row JSONB;
BEGIN
    SELECT to_jsonb(sp) INTO v_row
    FROM public.storage_profiles sp
    WHERE sp.id = p_profile_id
    LIMIT 1;
    RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_storage_profile_upsert(
    p_profile_id UUID DEFAULT NULL,
    p_institute_id TEXT DEFAULT NULL,
    p_profile_name TEXT DEFAULT NULL,
    p_driver TEXT DEFAULT 'local',
    p_vault_secret_name TEXT DEFAULT NULL,
    p_vault_secret_id UUID DEFAULT NULL,
    p_base_path TEXT DEFAULT '',
    p_bucket_name TEXT DEFAULT NULL,
    p_public_base_url TEXT DEFAULT NULL,
    p_options JSONB DEFAULT '{}'::jsonb,
    p_is_active BOOLEAN DEFAULT FALSE,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_id UUID := COALESCE(p_profile_id, gen_random_uuid());
    v_driver TEXT := LOWER(TRIM(COALESCE(p_driver, 'local')));
    v_name TEXT := NULLIF(TRIM(COALESCE(p_profile_name, '')), '');
    v_scope_inst TEXT := NULLIF(TRIM(COALESCE(p_institute_id, '')), '');
    v_row JSONB;
BEGIN
    IF v_driver NOT IN ('local', 'supabase', 's3_minio', 'ftp', 'sftp') THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Unsupported storage driver: ' || v_driver);
    END IF;
    IF v_name IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'profile_name is required');
    END IF;

    IF p_is_active THEN
        UPDATE public.storage_profiles
        SET is_active = FALSE, updated_at = NOW()
        WHERE COALESCE(institute_id, '__GLOBAL__') = COALESCE(v_scope_inst, '__GLOBAL__')
          AND id <> v_id
          AND is_active = TRUE;
    END IF;

    IF p_profile_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.storage_profiles WHERE id = p_profile_id) THEN
        UPDATE public.storage_profiles
        SET
            profile_name = v_name,
            driver = v_driver,
            vault_secret_name = COALESCE(NULLIF(TRIM(p_vault_secret_name), ''), vault_secret_name),
            vault_secret_id = COALESCE(p_vault_secret_id, vault_secret_id),
            base_path = COALESCE(p_base_path, base_path),
            bucket_name = COALESCE(NULLIF(TRIM(p_bucket_name), ''), bucket_name),
            public_base_url = COALESCE(NULLIF(TRIM(p_public_base_url), ''), public_base_url),
            options = COALESCE(p_options, options),
            is_active = CASE WHEN p_is_active THEN TRUE ELSE is_active END,
            updated_by = p_actor_id,
            updated_at = NOW()
        WHERE id = v_id;
    ELSE
        INSERT INTO public.storage_profiles (
            id, institute_id, profile_name, driver, vault_secret_name, vault_secret_id,
            base_path, bucket_name, public_base_url, options, is_active, is_default,
            created_by, updated_by
        ) VALUES (
            v_id, v_scope_inst, v_name, v_driver, NULLIF(TRIM(p_vault_secret_name), ''), p_vault_secret_id,
            COALESCE(p_base_path, ''), NULLIF(TRIM(p_bucket_name), ''), NULLIF(TRIM(p_public_base_url), ''),
            COALESCE(p_options, '{}'::jsonb), COALESCE(p_is_active, FALSE), FALSE,
            p_actor_id, p_actor_id
        );
    END IF;

    SELECT to_jsonb(sp) INTO v_row FROM public.storage_profiles sp WHERE sp.id = v_id;
    RETURN jsonb_build_object('success', TRUE, 'profile', v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_storage_profile_set_active(
    p_profile_id UUID,
    p_institute_id TEXT DEFAULT NULL,
    p_actor_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_prof public.storage_profiles%ROWTYPE;
    v_scope_inst TEXT := NULLIF(TRIM(COALESCE(p_institute_id, '')), '');
BEGIN
    SELECT * INTO v_prof FROM public.storage_profiles WHERE id = p_profile_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Storage profile not found', 'status_code', 404);
    END IF;
    IF v_scope_inst IS NOT NULL AND v_prof.institute_id IS NOT NULL AND v_prof.institute_id <> v_scope_inst THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Forbidden storage profile scope', 'status_code', 403);
    END IF;

    UPDATE public.storage_profiles
    SET is_active = FALSE, updated_at = NOW(), updated_by = p_actor_id
    WHERE COALESCE(institute_id, '__GLOBAL__') = COALESCE(v_prof.institute_id, '__GLOBAL__')
      AND is_active = TRUE;

    UPDATE public.storage_profiles
    SET is_active = TRUE, updated_at = NOW(), updated_by = p_actor_id
    WHERE id = p_profile_id;

    SELECT * INTO v_prof FROM public.storage_profiles WHERE id = p_profile_id;
    RETURN jsonb_build_object('success', TRUE, 'profile', to_jsonb(v_prof));
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_storage_profile_record_health(
    p_profile_id UUID,
    p_health_status TEXT,
    p_latency_ms INT DEFAULT NULL,
    p_error TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE public.storage_profiles
    SET health_status = COALESCE(p_health_status, 'healthy'),
        last_tested_at = NOW(),
        last_latency_ms = p_latency_ms,
        last_error = p_error,
        updated_at = NOW()
    WHERE id = p_profile_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_storage_profile_delete(
    p_profile_id UUID,
    p_institute_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_prof public.storage_profiles%ROWTYPE;
    v_refs INT := 0;
BEGIN
    SELECT * INTO v_prof FROM public.storage_profiles WHERE id = p_profile_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Storage profile not found', 'status_code', 404);
    END IF;
    IF v_prof.is_default OR v_prof.is_active THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Cannot delete an active or default storage profile', 'status_code', 400);
    END IF;
    SELECT COUNT(*)::int INTO v_refs FROM public.user_documents WHERE storage_profile_id = p_profile_id AND COALESCE(is_deleted, FALSE) = FALSE;
    IF v_refs > 0 THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Migrate existing ' || v_refs || ' document(s) before deleting this profile', 'status_code', 409);
    END IF;
    DELETE FROM public.storage_profiles WHERE id = p_profile_id;
    RETURN jsonb_build_object('success', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_storage_migration_create(
    p_institute_id TEXT,
    p_source_profile_id UUID,
    p_target_profile_id UUID,
    p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_job_id UUID := gen_random_uuid();
    v_total INT := 0;
    v_row JSONB;
BEGIN
    SELECT COUNT(*)::int INTO v_total
    FROM public.user_documents d
    WHERE COALESCE(d.is_deleted, FALSE) = FALSE
      AND (p_institute_id IS NULL OR d.institute_id = p_institute_id)
      AND (
          (p_source_profile_id IS NULL AND (d.storage_profile_id IS NULL OR d.storage_profile_id <> p_target_profile_id))
          OR (p_source_profile_id IS NOT NULL AND d.storage_profile_id = p_source_profile_id)
      )
      AND COALESCE(d.storage_profile_id, '00000000-0000-0000-0000-000000000000'::uuid) <> p_target_profile_id;

    INSERT INTO public.storage_migration_jobs (
        id, institute_id, source_profile_id, target_profile_id,
        status, total_files, created_by
    ) VALUES (
        v_job_id, NULLIF(TRIM(COALESCE(p_institute_id, '')), ''), p_source_profile_id, p_target_profile_id,
        CASE WHEN v_total = 0 THEN 'completed' ELSE 'pending' END,
        v_total, p_actor_id
    );

    SELECT to_jsonb(j) INTO v_row FROM public.storage_migration_jobs j WHERE j.id = v_job_id;
    RETURN jsonb_build_object('success', TRUE, 'job', v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_storage_migration_list(
    p_institute_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_items JSONB := '[]'::jsonb;
BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_items
    FROM (
        SELECT
            j.*,
            sp_src.profile_name AS source_profile_name,
            sp_tgt.profile_name AS target_profile_name,
            sp_tgt.driver AS target_driver
        FROM public.storage_migration_jobs j
        LEFT JOIN public.storage_profiles sp_src ON sp_src.id = j.source_profile_id
        LEFT JOIN public.storage_profiles sp_tgt ON sp_tgt.id = j.target_profile_id
        WHERE p_institute_id IS NULL OR j.institute_id = p_institute_id OR j.institute_id IS NULL
        ORDER BY j.created_at DESC
        LIMIT 30
    ) t;
    RETURN jsonb_build_object('items', v_items);
END;
$$;

GRANT EXECUTE ON FUNCTION public.fn_documents_stats_fast(TEXT, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_documents_list_page(TEXT, UUID, TEXT, UUID, TEXT, TEXT, TEXT, UUID, TEXT, TEXT, TEXT, TEXT, INT, INT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_documents_folders_fast(TEXT, UUID, TEXT) TO service_role;

CREATE OR REPLACE FUNCTION public.fn_documents_workspace_bootstrap(
    p_institute_id TEXT,
    p_user_id UUID,
    p_tab TEXT DEFAULT 'all',
    p_folder_id UUID DEFAULT NULL,
    p_category TEXT DEFAULT NULL,
    p_file_type TEXT DEFAULT NULL,
    p_department TEXT DEFAULT NULL,
    p_owner_id UUID DEFAULT NULL,
    p_approval_status TEXT DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_sort_by TEXT DEFAULT 'created_at',
    p_sort_order TEXT DEFAULT 'desc',
    p_page INT DEFAULT 1,
    p_page_size INT DEFAULT 12
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_stats JSONB;
    v_flat_folders JSONB;
    v_list JSONB;
BEGIN
    v_stats := public.fn_documents_stats_fast(p_institute_id, p_user_id);
    v_flat_folders := public.fn_documents_folders_fast(p_institute_id, p_user_id, p_tab);
    v_list := public.fn_documents_list_page(
        p_institute_id, p_user_id, p_tab, p_folder_id, p_category, p_file_type,
        p_department, p_owner_id, p_approval_status, p_search, p_sort_by, p_sort_order,
        p_page, p_page_size
    );
    RETURN jsonb_build_object(
        'stats', v_stats,
        'flat_folders', v_flat_folders,
        'list', v_list
    );
END;
$$;

GRANT EXECUTE ON FUNCTION public.fn_documents_workspace_bootstrap(TEXT, UUID, TEXT, UUID, TEXT, TEXT, TEXT, UUID, TEXT, TEXT, TEXT, TEXT, INT, INT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_doc_resolve_vault_secret_raw(TEXT, UUID, TEXT[]) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_storage_profile_list(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_storage_profile_get_active(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_storage_profile_get_by_id(UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_storage_profile_upsert(UUID, TEXT, TEXT, TEXT, TEXT, UUID, TEXT, TEXT, TEXT, JSONB, BOOLEAN, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_storage_profile_set_active(UUID, TEXT, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_storage_profile_record_health(UUID, TEXT, INT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_storage_profile_delete(UUID, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_storage_migration_create(TEXT, UUID, UUID, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_storage_migration_list(TEXT) TO service_role;

COMMIT;
