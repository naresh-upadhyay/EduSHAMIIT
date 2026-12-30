-- Migration 098: Add Role / Department / User targeting columns to document_requests
BEGIN;

ALTER TABLE public.document_requests
    ADD COLUMN IF NOT EXISTS target_type TEXT NOT NULL DEFAULT 'general',
    ADD COLUMN IF NOT EXISTS target_roles TEXT[] NOT NULL DEFAULT '{}'::TEXT[],
    ADD COLUMN IF NOT EXISTS target_departments TEXT[] NOT NULL DEFAULT '{}'::TEXT[],
    ADD COLUMN IF NOT EXISTS target_user_ids UUID[] NOT NULL DEFAULT '{}'::UUID[];

CREATE INDEX IF NOT EXISTS idx_document_requests_target_user_ids
    ON public.document_requests USING GIN (target_user_ids);

COMMIT;
