-- ============================================================================
-- Migration 101: Work Management Compat Attachment SPs & Immutable Document
--                Version Save / Restore Stored Procedures (Partner Isolated)
-- ============================================================================

BEGIN;

ALTER TABLE public.document_versions
    ADD COLUMN IF NOT EXISTS content_snapshot text;

-- ----------------------------------------------------------------------------
-- 1. List platform work item attachments (for compat_work_item_detail)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_attachments_list(
    p_item_id uuid
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', a.id::text,
                'work_item_id', a.work_item_id::text,
                'file_name', a.file_name,
                'file_url', a.file_url,
                'file_size', COALESCE(a.file_size, 0),
                'file_size_bytes', COALESCE(a.file_size, 0),
                'mime_type', COALESCE(NULLIF(TRIM(a.mime_type), ''), 'application/octet-stream'),
                'file_type', COALESCE(NULLIF(TRIM(a.mime_type), ''), 'document'),
                'uploaded_by', a.uploaded_by::text,
                'created_at', a.created_at
            )
            ORDER BY a.created_at DESC
        ),
        '[]'::jsonb
    )
    FROM public.platform_work_attachments a
    WHERE a.work_item_id = p_item_id;
$$;

-- ----------------------------------------------------------------------------
-- 2. Add / upload attachment to a platform work item (enforces partner scope)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_add_attachment(
    p_attachment_id uuid,
    p_item_id uuid,
    p_file_name text,
    p_file_url text,
    p_file_size bigint DEFAULT 0,
    p_mime_type text DEFAULT 'application/octet-stream',
    p_uploaded_by uuid DEFAULT NULL,
    p_partner_id uuid DEFAULT NULL,
    p_is_root boolean DEFAULT TRUE
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_item_exists boolean := FALSE;
    v_att_id uuid := COALESCE(p_attachment_id, gen_random_uuid());
    v_eff_url text;
    v_row jsonb;
BEGIN
    SELECT TRUE INTO v_item_exists
    FROM public.platform_work_items
    WHERE id = p_item_id
      AND deleted_at IS NULL
      AND (COALESCE(p_is_root, FALSE) = TRUE OR (p_partner_id IS NOT NULL AND partner_id = p_partner_id))
    LIMIT 1;

    IF NOT COALESCE(v_item_exists, FALSE) THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Work item not found');
    END IF;

    v_eff_url := COALESCE(
        NULLIF(TRIM(p_file_url), ''),
        '/api/platform/compat/v1-work/attachments/' || v_att_id::text || '/download'
    );

    INSERT INTO public.platform_work_attachments (
        id, work_item_id, file_name, file_url, file_size, mime_type, uploaded_by
    ) VALUES (
        v_att_id,
        p_item_id,
        COALESCE(NULLIF(TRIM(p_file_name), ''), 'attachment.bin'),
        v_eff_url,
        GREATEST(COALESCE(p_file_size, 0), 0),
        COALESCE(NULLIF(TRIM(p_mime_type), ''), 'application/octet-stream'),
        p_uploaded_by
    )
    RETURNING jsonb_build_object(
        'id', id::text,
        'work_item_id', work_item_id::text,
        'file_name', file_name,
        'file_url', file_url,
        'file_size', COALESCE(file_size, 0),
        'file_size_bytes', COALESCE(file_size, 0),
        'mime_type', mime_type,
        'file_type', mime_type,
        'uploaded_by', uploaded_by::text,
        'created_at', created_at
    ) INTO v_row;

    RETURN jsonb_build_object(
        'success', TRUE,
        'attachment_id', v_att_id::text,
        'data', v_row
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. Fetch attachment metadata for authorized download (partner scoped)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_get_attachment(
    p_attachment_id uuid,
    p_partner_id uuid DEFAULT NULL,
    p_is_root boolean DEFAULT TRUE
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(
        (
            SELECT jsonb_build_object(
                'success', TRUE,
                'data', jsonb_build_object(
                    'id', a.id::text,
                    'work_item_id', a.work_item_id::text,
                    'file_name', a.file_name,
                    'file_url', a.file_url,
                    'file_size', COALESCE(a.file_size, 0),
                    'mime_type', a.mime_type
                )
            )
            FROM public.platform_work_attachments a
            JOIN public.platform_work_items w ON w.id = a.work_item_id
            WHERE a.id = p_attachment_id
              AND w.deleted_at IS NULL
              AND (COALESCE(p_is_root, FALSE) = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
            LIMIT 1
        ),
        jsonb_build_object('success', FALSE, 'error', 'Attachment not found')
    );
$$;

-- ----------------------------------------------------------------------------
-- 4. Delete a platform work attachment (partner scoped) & return cleanup info
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_platform_compat_work_delete_attachment(
    p_attachment_id uuid,
    p_partner_id uuid DEFAULT NULL,
    p_is_root boolean DEFAULT TRUE
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_wid uuid;
    v_fname text;
BEGIN
    DELETE FROM public.platform_work_attachments a
    USING public.platform_work_items w
    WHERE a.id = p_attachment_id
      AND w.id = a.work_item_id
      AND (COALESCE(p_is_root, FALSE) = TRUE OR (p_partner_id IS NOT NULL AND w.partner_id = p_partner_id))
    RETURNING a.work_item_id, a.file_name INTO v_wid, v_fname;

    IF v_wid IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Attachment not found');
    END IF;

    RETURN jsonb_build_object(
        'success', TRUE,
        'work_item_id', v_wid::text,
        'file_name', COALESCE(v_fname, '')
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 5. Compute monotonic next document version number
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_next_document_version_number(
    p_doc_id uuid,
    p_current_ver integer DEFAULT 1
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT jsonb_build_object(
        'next_version',
        GREATEST(
            COALESCE(p_current_ver, 1),
            COALESCE((SELECT version_number FROM public.user_documents WHERE id = p_doc_id LIMIT 1), 1),
            COALESCE((SELECT MAX(version_number) FROM public.document_versions WHERE document_id = p_doc_id), 0)
        ) + 1
    );
$$;

-- ----------------------------------------------------------------------------
-- 6. Save an immutable collaborative document version + pointer update
-- ----------------------------------------------------------------------------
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
    p_content text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_ver_id uuid := COALESCE(p_version_id, gen_random_uuid());
BEGIN
    INSERT INTO public.document_versions (
        id, document_id, version_number, file_url, file_name, file_size,
        mime_type, storage_path, checksum, change_summary, uploaded_by_id, content_snapshot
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
        p_content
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
        'storage_path', p_storage_path
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 7. Restore historical document version atomically
-- ----------------------------------------------------------------------------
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
    SELECT * INTO v_ver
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
        'storage_path', v_ver.storage_path
    );
END;
$$;

GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_attachments_list(uuid) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_add_attachment(uuid, uuid, text, text, bigint, text, uuid, uuid, boolean) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_get_attachment(uuid, uuid, boolean) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.fn_platform_compat_work_delete_attachment(uuid, uuid, boolean) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.fn_next_document_version_number(uuid, integer) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.sp_save_collaborative_document_version(uuid, uuid, integer, text, text, bigint, text, text, text, text, uuid, text) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.sp_restore_document_version(uuid, uuid, uuid, text) TO PUBLIC;

COMMIT;
