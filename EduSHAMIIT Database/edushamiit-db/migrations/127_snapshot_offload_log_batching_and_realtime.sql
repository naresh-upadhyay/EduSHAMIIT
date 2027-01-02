-- =============================================================================
-- 125_snapshot_offload_log_batching_and_realtime.sql
-- Pillar 2 & 3 Scale Upgrade (1,000+ Concurrent Users):
--   1. Externalize large document_versions / hr_document_versions snapshots
--      to compressed MinIO object keys (snapshot_storage_key / snapshot_sha256)
--   2. Update sp_save_collaborative_document_version + add autosave coalescing
--      SP sp_upsert_recent_collab_autosave_version + hydrate/restore support
--   3. Single-call Redis-buffered log ingestion SP sp_batch_insert_api_request_logs
--      (preserving partner_id & institute_id FK guards)
--   4. Zero-poll PG trigger on public.messages -> pg_notify('notification_created')
-- =============================================================================

BEGIN;

-- 1. External snapshot columns on document_versions & hr_document_versions
ALTER TABLE IF EXISTS public.document_versions
    ADD COLUMN IF NOT EXISTS snapshot_storage_key TEXT,
    ADD COLUMN IF NOT EXISTS snapshot_sha256 TEXT,
    ADD COLUMN IF NOT EXISTS snapshot_compressed_bytes INTEGER;

CREATE INDEX IF NOT EXISTS idx_document_versions_doc_ver_desc
    ON public.document_versions (document_id, version_number DESC);

ALTER TABLE IF EXISTS public.hr_document_versions
    ADD COLUMN IF NOT EXISTS snapshot_storage_key TEXT,
    ADD COLUMN IF NOT EXISTS snapshot_sha256 TEXT,
    ADD COLUMN IF NOT EXISTS snapshot_compressed_bytes INTEGER;

-- 2. Lightweight latest-version metadata helper (never fetches content_snapshot)
CREATE OR REPLACE FUNCTION public.fn_get_latest_document_version_meta(
    p_doc_id uuid
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'id', v.id::text,
        'version_number', v.version_number,
        'storage_path', v.storage_path,
        'file_size', v.file_size,
        'checksum', v.checksum,
        'snapshot_sha256', v.snapshot_sha256,
        'snapshot_storage_key', v.snapshot_storage_key,
        'created_at', v.created_at
    )
    FROM public.document_versions v
    WHERE v.document_id = p_doc_id
    ORDER BY v.version_number DESC, v.created_at DESC
    LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION public.fn_get_latest_document_version_meta(uuid) TO PUBLIC;

-- 3. Drop old 12-arg overload so 12-arg and 15-arg callers resolve unambiguously
DROP FUNCTION IF EXISTS public.sp_save_collaborative_document_version(
    uuid, uuid, integer, text, text, bigint, text, text, text, text, uuid, text
);

CREATE OR REPLACE FUNCTION public.sp_save_collaborative_document_version(
    p_doc_id uuid,
    p_version_id uuid,
    p_version_number integer,
    p_file_url text,
    p_file_name text,
    p_file_size bigint,
    p_mime_type text,
    p_storage_path text,
    p_checksum text,
    p_change_summary text,
    p_user_id uuid,
    p_content text DEFAULT NULL,
    p_snapshot_storage_key text DEFAULT NULL,
    p_snapshot_sha256 text DEFAULT NULL,
    p_snapshot_compressed_bytes integer DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_ver_id uuid := COALESCE(p_version_id, gen_random_uuid());
    v_inline_snapshot text := CASE
        WHEN p_snapshot_storage_key IS NOT NULL AND TRIM(p_snapshot_storage_key) <> '' THEN NULL
        ELSE p_content
    END;
BEGIN
    INSERT INTO public.document_versions (
        id, document_id, version_number, file_url, file_name, file_size,
        mime_type, storage_path, checksum, change_summary, uploaded_by_id,
        content_snapshot, snapshot_storage_key, snapshot_sha256, snapshot_compressed_bytes
    ) VALUES (
        v_ver_id,
        p_doc_id,
        p_version_number,
        COALESCE(NULLIF(TRIM(p_file_url), ''), '/api/documents/' || p_doc_id::text || '/download'),
        COALESCE(NULLIF(TRIM(p_file_name), ''), 'document.docx'),
        GREATEST(COALESCE(p_file_size, 0), 0),
        COALESCE(NULLIF(TRIM(p_mime_type), ''), 'application/octet-stream'),
        p_storage_path,
        p_checksum,
        COALESCE(NULLIF(TRIM(p_change_summary), ''), 'Collaborative edit saved'),
        p_user_id,
        v_inline_snapshot,
        NULLIF(TRIM(COALESCE(p_snapshot_storage_key, '')), ''),
        NULLIF(TRIM(COALESCE(p_snapshot_sha256, '')), ''),
        p_snapshot_compressed_bytes
    );

    UPDATE public.user_documents
    SET version_number = p_version_number,
        current_version_id = v_ver_id,
        file_size = GREATEST(COALESCE(p_file_size, 0), 0),
        storage_path = p_storage_path,
        file_url = COALESCE(NULLIF(TRIM(p_file_url), ''), file_url),
        content = COALESCE(p_content, content),
        updated_at = NOW(),
        updated_by = p_user_id
    WHERE id = p_doc_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'version_id', v_ver_id::text,
        'version_number', p_version_number,
        'storage_path', p_storage_path,
        'snapshot_storage_key', p_snapshot_storage_key
    );
END;
$$;

GRANT EXECUTE ON FUNCTION public.sp_save_collaborative_document_version(
    uuid, uuid, integer, text, text, bigint, text, text, text, text, uuid, text, text, text, integer
) TO PUBLIC;

-- 4. Coalesce rapid autosaves (<60s) onto the active version row
CREATE OR REPLACE FUNCTION public.sp_upsert_recent_collab_autosave_version(
    p_doc_id uuid,
    p_version_id uuid,
    p_file_size bigint,
    p_storage_path text,
    p_checksum text,
    p_change_summary text,
    p_user_id uuid,
    p_content text DEFAULT NULL,
    p_snapshot_storage_key text DEFAULT NULL,
    p_snapshot_sha256 text DEFAULT NULL,
    p_snapshot_compressed_bytes integer DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_ver_num integer;
    v_inline_snapshot text := CASE
        WHEN p_snapshot_storage_key IS NOT NULL AND TRIM(p_snapshot_storage_key) <> '' THEN NULL
        ELSE p_content
    END;
BEGIN
    UPDATE public.document_versions
    SET file_size = GREATEST(COALESCE(p_file_size, file_size), 0),
        storage_path = COALESCE(NULLIF(TRIM(p_storage_path), ''), storage_path),
        checksum = COALESCE(NULLIF(TRIM(p_checksum), ''), checksum),
        change_summary = COALESCE(NULLIF(TRIM(p_change_summary), ''), change_summary),
        uploaded_by_id = COALESCE(p_user_id, uploaded_by_id),
        content_snapshot = v_inline_snapshot,
        snapshot_storage_key = COALESCE(NULLIF(TRIM(COALESCE(p_snapshot_storage_key, '')), ''), snapshot_storage_key),
        snapshot_sha256 = COALESCE(NULLIF(TRIM(COALESCE(p_snapshot_sha256, '')), ''), snapshot_sha256),
        snapshot_compressed_bytes = COALESCE(p_snapshot_compressed_bytes, snapshot_compressed_bytes),
        created_at = NOW()
    WHERE id = p_version_id
      AND document_id = p_doc_id
    RETURNING version_number INTO v_ver_num;

    IF v_ver_num IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Version not found');
    END IF;

    UPDATE public.user_documents
    SET current_version_id = p_version_id,
        version_number = v_ver_num,
        file_size = GREATEST(COALESCE(p_file_size, file_size), 0),
        storage_path = COALESCE(NULLIF(TRIM(p_storage_path), ''), storage_path),
        content = COALESCE(p_content, content),
        updated_at = NOW(),
        updated_by = p_user_id
    WHERE id = p_doc_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'coalesced', TRUE,
        'version_id', p_version_id::text,
        'version_number', v_ver_num,
        'storage_path', p_storage_path
    );
END;
$$;

GRANT EXECUTE ON FUNCTION public.sp_upsert_recent_collab_autosave_version(
    uuid, uuid, bigint, text, text, text, uuid, text, text, text, integer
) TO PUBLIC;

-- 5. Update sp_restore_document_version to expose snapshot_storage_key for external hydration
CREATE OR REPLACE FUNCTION public.sp_restore_document_version(
    p_doc_id uuid,
    p_version_id uuid,
    p_user_id uuid,
    p_institute_id text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_ver RECORD;
BEGIN
    SELECT id, version_number, file_url, file_name, file_size, mime_type,
           storage_path, content_snapshot, snapshot_storage_key, snapshot_sha256
    INTO v_ver
    FROM public.document_versions
    WHERE id = p_version_id AND document_id = p_doc_id
    LIMIT 1;

    IF v_ver.id IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Version not found');
    END IF;

    UPDATE public.user_documents
    SET current_version_id = p_version_id,
        version_number = v_ver.version_number,
        file_url = COALESCE(v_ver.file_url, file_url),
        file_name = COALESCE(v_ver.file_name, file_name),
        file_size = COALESCE(v_ver.file_size, file_size),
        mime_type = COALESCE(v_ver.mime_type, mime_type),
        storage_path = COALESCE(v_ver.storage_path, storage_path),
        content = COALESCE(v_ver.content_snapshot, content),
        updated_by = p_user_id,
        updated_at = NOW()
    WHERE id = p_doc_id
      AND (p_institute_id IS NULL OR institute_id = p_institute_id);

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Document not found');
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'version_number', v_ver.version_number,
        'storage_path', v_ver.storage_path,
        'snapshot_storage_key', v_ver.snapshot_storage_key,
        'snapshot_sha256', v_ver.snapshot_sha256,
        'has_inline_snapshot', (v_ver.content_snapshot IS NOT NULL)
    );
END;
$$;

GRANT EXECUTE ON FUNCTION public.sp_restore_document_version(uuid, uuid, uuid, text) TO PUBLIC;

CREATE OR REPLACE FUNCTION public.sp_hydrate_restored_document_content(
    p_doc_id uuid,
    p_content text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_doc_id IS NULL OR p_content IS NULL THEN
        RETURN jsonb_build_object('success', FALSE);
    END IF;

    UPDATE public.user_documents
    SET content = p_content,
        updated_at = NOW()
    WHERE id = p_doc_id;

    RETURN jsonb_build_object('success', FOUND);
END;
$$;

GRANT EXECUTE ON FUNCTION public.sp_hydrate_restored_document_content(uuid, text) TO PUBLIC;

-- 6. Single-call batch API request log ingestion SP (from Redis buffer, FK-safe)
CREATE OR REPLACE FUNCTION public.sp_batch_insert_api_request_logs(
    p_logs jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_inserted integer := 0;
BEGIN
    IF p_logs IS NULL OR jsonb_typeof(p_logs) <> 'array' OR jsonb_array_length(p_logs) = 0 THEN
        RETURN jsonb_build_object('inserted', 0);
    END IF;

    WITH raw_rows AS (
        SELECT
            LEFT(COALESCE(elem->>'path', '/'), 500) AS path,
            LEFT(COALESCE(elem->>'method', 'GET'), 16) AS method,
            COALESCE(NULLIF(elem->>'status_code', '')::integer, 200) AS status_code,
            ROUND(COALESCE(NULLIF(elem->>'response_time_ms', '')::double precision, 0.0)::numeric, 2)::double precision AS response_time_ms,
            LEFT(COALESCE(elem->>'ip_address', 'unknown'), 128) AS ip_address,
            CASE WHEN COALESCE(elem->>'user_id', '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                 THEN (elem->>'user_id')::uuid ELSE NULL END AS uid,
            CASE WHEN COALESCE(elem->>'partner_id', '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                 THEN (elem->>'partner_id')::uuid ELSE NULL END AS pid,
            CASE WHEN COALESCE(elem->>'institute_id', '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                 THEN (elem->>'institute_id')::uuid ELSE NULL END AS iid,
            NULLIF(LEFT(COALESCE(elem->>'request_host', ''), 255), '') AS request_host
        FROM jsonb_array_elements(p_logs) AS elem
    )
    INSERT INTO public.api_request_logs (
        path, method, status_code, response_time_ms, ip_address,
        user_id, partner_id, institute_id, request_host
    )
    SELECT
        r.path,
        r.method,
        r.status_code,
        r.response_time_ms,
        r.ip_address,
        r.uid,
        (
            SELECT fp.id
            FROM public.federated_partners fp
            WHERE fp.id = COALESCE(
                r.pid,
                (SELECT i.partner_id FROM public.institutes i WHERE i.id = r.iid LIMIT 1),
                (SELECT pu.partner_id FROM public.platform_users pu WHERE pu.id = r.uid LIMIT 1)
            )
            LIMIT 1
        ),
        (SELECT i.id FROM public.institutes i WHERE i.id = r.iid LIMIT 1),
        r.request_host
    FROM raw_rows r;

    GET DIAGNOSTICS v_inserted = ROW_COUNT;
    RETURN jsonb_build_object('inserted', v_inserted);
END;
$$;

GRANT EXECUTE ON FUNCTION public.sp_batch_insert_api_request_logs(jsonb) TO PUBLIC;

-- 7. Zero-poll PG trigger on public.messages -> pg_notify('notification_created')
CREATE OR REPLACE FUNCTION public.fn_messages_pg_notify_trigger()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_payload jsonb;
BEGIN
    v_payload := jsonb_build_object(
        '_event', 'message.created',
        'id', NEW.id::text,
        'institute_id', NEW.institute_id::text,
        'sender_id', NEW.sender_id::text,
        'receiver_id', NEW.receiver_id::text,
        'group_id', NEW.group_id::text,
        'chat_id', COALESCE(NEW.group_id::text, NEW.receiver_id::text, NEW.sender_id::text, ''),
        'created_at', NEW.created_at
    );
    PERFORM pg_notify('notification_created', v_payload::text);
    RETURN NEW;
EXCEPTION WHEN OTHERS THEN
    RETURN NEW;
END;
$$;

DO $$
BEGIN
    IF to_regclass('public.messages') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS trg_messages_pg_notify ON public.messages;
        CREATE TRIGGER trg_messages_pg_notify
            AFTER INSERT ON public.messages
            FOR EACH ROW
            EXECUTE FUNCTION public.fn_messages_pg_notify_trigger();
    END IF;
END $$;

COMMIT;
