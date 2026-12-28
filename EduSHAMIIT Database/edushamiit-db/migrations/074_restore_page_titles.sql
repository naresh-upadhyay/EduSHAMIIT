-- =============================================================================
-- Migration 074: Restore Exact Page Titles After Migration 073 Regex Sync
-- =============================================================================

BEGIN;

UPDATE public.website_pages
SET title = CASE slug
    WHEN 'about' THEN 'About Us'
    WHEN 'about/leadership' THEN 'Leadership & Management'
    WHEN 'about/policies' THEN 'Our Policies'
    WHEN 'admissions' THEN 'Admissions'
    WHEN 'admissions/eligibility' THEN 'Eligibility Criteria'
    WHEN 'admissions/faqs' THEN 'Admissions FAQs'
    WHEN 'campus-life/gallery' THEN 'Campus Gallery'
    WHEN 'news-events' THEN 'News & Events'
    ELSE title
END
WHERE slug IN (
    'about', 'about/leadership', 'about/policies',
    'admissions', 'admissions/eligibility', 'admissions/faqs',
    'campus-life/gallery', 'news-events'
);

COMMIT;
