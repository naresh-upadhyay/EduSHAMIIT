-- ============================================================================
-- Migration 026: Ensure Supabase Storage media/document buckets are public
-- so browser previews and new-tab document opens work cleanly everywhere.
-- ============================================================================
INSERT INTO storage.buckets (id, name, public)
VALUES
  ('documents', 'documents', TRUE),
  ('avatars', 'avatars', TRUE),
  ('live-classes', 'live-classes', TRUE),
  ('ai-chat-attachments', 'ai-chat-attachments', TRUE),
  ('campus-attachments', 'campus-attachments', TRUE),
  ('live-class-recordings', 'live-class-recordings', TRUE)
ON CONFLICT (id) DO UPDATE SET public = TRUE;
