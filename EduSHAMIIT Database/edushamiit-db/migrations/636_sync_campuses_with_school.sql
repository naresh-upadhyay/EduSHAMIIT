-- ============================================================================
-- Migration: 636_sync_campuses_with_school.sql
-- Description: Replace legacy hardcoded 'Greenwood Main Campus' seed row with
--              the owning institution's real name and address from public.schools.
-- ============================================================================

UPDATE public.campuses c
SET
    name = s.name || ' - Main Campus',
    address = COALESCE(NULLIF(TRIM(s.address), ''), c.address),
    city = CASE
        WHEN COALESCE(s.address, '') ILIKE '%Noida%' THEN 'Noida'
        ELSE c.city
    END,
    state = CASE
        WHEN COALESCE(s.address, '') ILIKE '%Uttar Pradesh%' THEN 'Uttar Pradesh'
        ELSE c.state
    END,
    country = COALESCE(NULLIF(TRIM(c.country), ''), 'India'),
    updated_at = NOW()
FROM public.schools s
WHERE c.school_id = s.id
  AND c.deleted_at IS NULL
  AND c.name = 'Greenwood Main Campus'
  AND s.name IS NOT NULL
  AND TRIM(s.name) <> ''
  AND s.name NOT ILIKE '%Greenwood%';

UPDATE public.buildings b
SET address = REPLACE(b.address, 'Greenwood Main Campus', COALESCE(c.name, 'Main Campus'))
FROM public.campuses c
WHERE b.campus_id = c.id
  AND b.address ILIKE '%Greenwood Main Campus%';
