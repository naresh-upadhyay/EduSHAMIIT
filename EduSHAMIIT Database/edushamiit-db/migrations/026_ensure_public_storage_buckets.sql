-- ============================================================================
-- Migration 026: Ensure Supabase Storage media/document buckets are public
-- so browser previews and new-tab document opens work cleanly everywhere.
-- ============================================================================
DO $$
BEGIN
    IF to_regclass('storage.buckets') IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='storage' AND table_name='buckets' AND column_name='public') THEN
            INSERT INTO storage.buckets (id, name, public)
            VALUES
              ('documents', 'documents', TRUE),
              ('avatars', 'avatars', TRUE),
              ('live-classes', 'live-classes', TRUE),
              ('ai-chat-attachments', 'ai-chat-attachments', TRUE),
              ('campus-attachments', 'campus-attachments', TRUE),
              ('live-class-recordings', 'live-class-recordings', TRUE)
            ON CONFLICT (id) DO UPDATE SET public = TRUE;
        ELSE
            INSERT INTO storage.buckets (id, name)
            VALUES
              ('documents', 'documents'),
              ('avatars', 'avatars'),
              ('live-classes', 'live-classes'),
              ('ai-chat-attachments', 'ai-chat-attachments'),
              ('campus-attachments', 'campus-attachments'),
              ('live-class-recordings', 'live-class-recordings')
            ON CONFLICT (id) DO NOTHING;
        END IF;
    END IF;
END $$;
