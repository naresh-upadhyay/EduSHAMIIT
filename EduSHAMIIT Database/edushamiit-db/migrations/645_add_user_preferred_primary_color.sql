-- Migration: 645_add_user_preferred_primary_color.sql
-- Description: Store per-user primary color theme preference on profiles so each user
--              can customize their own appearance (visual mode + primary color) in My Profile.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS preferred_primary_color TEXT;
