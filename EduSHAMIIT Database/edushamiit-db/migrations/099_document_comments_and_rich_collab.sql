-- ============================================================================
-- Migration 099: Document Comments & Google/MS365-Grade Collaborative Suite SPs
-- ============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.document_comments (
    id uuid DEFAULT gen_random_uuid() NOT NULL PRIMARY KEY,
    document_id uuid NOT NULL,
    institute_id text NOT NULL,
    user_id uuid,
    author_name text NOT NULL,
    author_role text DEFAULT 'User'::text,
    content text NOT NULL,
    anchor_quote text DEFAULT ''::text,
    is_resolved boolean DEFAULT false NOT NULL,
    resolved_by uuid,
    resolved_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_doc_comments_doc_created
    ON public.document_comments (document_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_doc_comments_inst
    ON public.document_comments (institute_id);

CREATE OR REPLACE FUNCTION public.fn_doc_list_comments(
    p_document_id uuid,
    p_institute_id text
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'id', c.id::text,
                'document_id', c.document_id::text,
                'institute_id', c.institute_id,
                'user_id', c.user_id::text,
                'author_name', c.author_name,
                'author_role', c.author_role,
                'content', c.content,
                'anchor_quote', COALESCE(c.anchor_quote, ''),
                'is_resolved', COALESCE(c.is_resolved, FALSE),
                'resolved_by', c.resolved_by::text,
                'resolved_at', c.resolved_at,
                'created_at', c.created_at,
                'updated_at', c.updated_at
            )
            ORDER BY c.is_resolved ASC, c.created_at DESC
        ),
        '[]'::jsonb
    )
    FROM public.document_comments c
    WHERE c.document_id = p_document_id
      AND c.institute_id = p_institute_id;
$$;

CREATE OR REPLACE FUNCTION public.fn_doc_add_comment(
    p_document_id uuid,
    p_institute_id text,
    p_user_id uuid,
    p_author_name text,
    p_author_role text,
    p_content text,
    p_anchor_quote text DEFAULT ''::text
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_id uuid := gen_random_uuid();
    v_clean_content text := TRIM(COALESCE(p_content, ''));
    v_row jsonb;
BEGIN
    IF v_clean_content = '' THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Comment text is required');
    END IF;

    INSERT INTO public.document_comments (
        id, document_id, institute_id, user_id, author_name, author_role, content, anchor_quote
    ) VALUES (
        v_id,
        p_document_id,
        p_institute_id,
        p_user_id,
        COALESCE(NULLIF(TRIM(p_author_name), ''), 'Collaborator'),
        COALESCE(NULLIF(TRIM(p_author_role), ''), 'User'),
        v_clean_content,
        COALESCE(TRIM(p_anchor_quote), '')
    )
    RETURNING jsonb_build_object(
        'id', id::text,
        'document_id', document_id::text,
        'institute_id', institute_id,
        'user_id', user_id::text,
        'author_name', author_name,
        'author_role', author_role,
        'content', content,
        'anchor_quote', COALESCE(anchor_quote, ''),
        'is_resolved', is_resolved,
        'resolved_by', resolved_by::text,
        'resolved_at', resolved_at,
        'created_at', created_at,
        'updated_at', updated_at
    ) INTO v_row;

    RETURN jsonb_build_object('success', TRUE, 'comment', v_row);
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_doc_resolve_comment(
    p_comment_id uuid,
    p_document_id uuid,
    p_institute_id text,
    p_actor_id uuid,
    p_resolved boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    v_row jsonb;
BEGIN
    UPDATE public.document_comments
    SET is_resolved = COALESCE(p_resolved, TRUE),
        resolved_by = CASE WHEN COALESCE(p_resolved, TRUE) THEN p_actor_id ELSE NULL END,
        resolved_at = CASE WHEN COALESCE(p_resolved, TRUE) THEN NOW() ELSE NULL END,
        updated_at = NOW()
    WHERE id = p_comment_id
      AND document_id = p_document_id
      AND institute_id = p_institute_id
    RETURNING jsonb_build_object(
        'id', id::text,
        'document_id', document_id::text,
        'is_resolved', is_resolved,
        'resolved_by', resolved_by::text,
        'resolved_at', resolved_at,
        'updated_at', updated_at
    ) INTO v_row;

    IF v_row IS NULL THEN
        RETURN jsonb_build_object('success', FALSE, 'error', 'Comment not found');
    END IF;
    RETURN jsonb_build_object('success', TRUE, 'comment', v_row);
END;
$$;

GRANT EXECUTE ON FUNCTION public.fn_doc_list_comments(uuid, text) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.fn_doc_add_comment(uuid, text, uuid, text, text, text, text) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.fn_doc_resolve_comment(uuid, uuid, text, uuid, boolean) TO PUBLIC;

COMMIT;
