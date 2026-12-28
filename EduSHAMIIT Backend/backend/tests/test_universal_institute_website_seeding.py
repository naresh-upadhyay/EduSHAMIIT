"""Tests verifying universal default website seeding on partner/admin institute onboarding."""

from __future__ import annotations

import hashlib
import os
import sys
import uuid
from pathlib import Path

import pytest

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

def _resolve_db_url() -> str:
    env_url = os.environ.get("DATABASE_URL")
    if env_url:
        return env_url
    env_file = BACKEND_ROOT.parents[1] / ".env"
    pg_pass = "eduSHAMIIT2026_pg"
    if env_file.is_file():
        for line in env_file.read_text(encoding="utf-8", errors="ignore").splitlines():
            if line.startswith("POSTGRES_PASSWORD="):
                pg_pass = line.split("=", 1)[1].strip().strip("'\"")
                break
    return f"postgresql://supabase_admin:{pg_pass}@127.0.0.1:54322/postgres"


def test_public_ui_asset_search_dirs_include_unshadowed_static_dir():
    pub_src = (BACKEND_ROOT / "app" / "api" / "institute_public_website.py").read_text(encoding="utf-8")
    assert 'Path("/app/static_public_ui")' in pub_src
    assert "await _ensure_seeded(inst_id)" in pub_src
    dockerfile = (BACKEND_ROOT / "Dockerfile").read_text(encoding="utf-8")
    assert "/app/static_public_ui" in dockerfile
    # Also confirm local assets directory has key default public images
    local_dir = BACKEND_ROOT / "assets" / "public_ui"
    assert (local_dir / "brand_crest_logo.png").is_file()
    assert (local_dir / "home_hero_students.png").is_file()
    assert (local_dir / "home_about_campus.png").is_file()
    assert (local_dir / "subpage_hero_campus.png").is_file()


def test_partner_institute_onboarding_clones_all_public_website_defaults_and_isolates_tenants():
    import psycopg2
    import psycopg2.extras

    conn = psycopg2.connect(_resolve_db_url())
    conn.autocommit = True
    cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

    unique = uuid.uuid4().hex[:8]
    inst_name = f"Sarvodya Test Academy {unique}"
    admin_email = f"owner_{unique}@sarvodyatest.edu"
    custom_domain = f"test-{unique}.shamiit.example"
    token_hash = hashlib.sha256(f"tok-{unique}".encode("utf-8")).hexdigest()
    new_inst_id = None

    try:
        cur.execute(
            """
            SELECT public.fn_platform_register_institute_and_invite(
                %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s,
                '{"primary_color": "#1D63DC"}'::jsonb,
                '{"academic_year": "2026-27"}'::jsonb,
                '[]'::jsonb,
                %s,
                NULL,
                NULL
            ) AS res;
            """,
            (
                inst_name,
                f"TST{unique[:4].upper()}",
                "Knowledge Park III, Greater Noida",
                "+91 99999 88888",
                admin_email,
                "CBSE",
                "Principal Test",
                admin_email,
                "+91 99999 88888",
                "premium",
                "yearly",
                custom_domain,
                token_hash,
            ),
        )
        reg = cur.fetchone()["res"]
        assert reg["success"] is True, reg
        new_inst_id = reg["institute_id"]

        # Verify complete clone counts immediately upon partner onboarding
        cur.execute(
            """
            SELECT
                (SELECT COUNT(*) FROM public.website_pages WHERE institute_id = %s::uuid AND deleted_at IS NULL) AS pages,
                (SELECT COUNT(*) FROM public.website_page_sections WHERE institute_id = %s::uuid AND COALESCE(config, '{}'::jsonb) <> '{}'::jsonb) AS configured_sections,
                (SELECT COUNT(*) FROM public.website_content_items WHERE institute_id = %s::uuid AND deleted_at IS NULL) AS content_items,
                (SELECT COUNT(*) FROM public.website_facilities WHERE institute_id = %s::uuid AND deleted_at IS NULL) AS facilities,
                (SELECT COUNT(*) FROM public.website_programmes WHERE institute_id = %s::uuid AND deleted_at IS NULL) AS programmes,
                (SELECT COUNT(*) FROM public.website_grades WHERE institute_id = %s::uuid AND deleted_at IS NULL) AS grades,
                (SELECT COUNT(*) FROM public.website_campus_life_items WHERE institute_id = %s::uuid AND deleted_at IS NULL) AS campus_life,
                (SELECT COUNT(*) FROM public.website_gallery_albums WHERE institute_id = %s::uuid AND deleted_at IS NULL) AS galleries,
                (SELECT COUNT(*) FROM public.website_form_definitions WHERE institute_id = %s::uuid) AS forms,
                (SELECT COUNT(*) FROM public.events WHERE institute_id = %s::uuid) AS events,
                (SELECT COUNT(*) FROM public.student_fee_structures WHERE institute_id = %s::uuid) AS fees,
                (SELECT COUNT(*) FROM public.admission_document_requirements WHERE institute_id = %s::uuid) AS doc_reqs,
                (SELECT COUNT(*) FROM public.website_cms_settings WHERE institute_id = %s::uuid) AS cms_settings
            """,
            (new_inst_id,) * 13,
        )
        counts = dict(cur.fetchone())
        assert counts["pages"] >= 50, counts
        assert counts["configured_sections"] >= 45, counts
        assert counts["content_items"] >= 100, counts
        assert counts["facilities"] >= 8, counts
        assert counts["programmes"] >= 4, counts
        assert counts["grades"] >= 4, counts
        assert counts["campus_life"] >= 40, counts
        assert counts["galleries"] >= 5, counts
        assert counts["forms"] >= 2, counts
        assert counts["events"] >= 10, counts
        assert counts["fees"] >= 20, counts
        assert counts["doc_reqs"] >= 6, counts
        assert counts["cms_settings"] >= 1, counts

        # Verify every core public route renders via fn_public_render_institute_page
        for slug in [
            "home",
            "about",
            "about/principal-message",
            "about/leadership",
            "academics",
            "academics/programmes",
            "admissions",
            "admissions/fees",
            "campus-life",
            "campus-life/birthday",
            "facilities",
            "news-events/announcements",
            "news-events/achievements",
            "news-events/achievements/academic",
            "careers",
            "contact",
        ]:
            cur.execute(
                "SELECT public.fn_public_render_institute_page(%s::uuid, %s, NULL, FALSE) AS res;",
                (new_inst_id, slug),
            )
            page_res = cur.fetchone()["res"]
            assert page_res.get("success") is True, f"Failed rendering slug={slug}: {page_res}"

        # Verify institute bundle localization uses new institute's name & contact info (not template's)
        cur.execute("SELECT public.fn_public_render_institute_website(%s::uuid, NULL) AS res;", (new_inst_id,))
        bundle = cur.fetchone()["res"]
        assert bundle.get("success") is True
        assert bundle["institute"]["name"] == inst_name
        assert bundle["institute"]["email"] == admin_email
        assert "Greenwood Public School" not in str(bundle["homepage"])

        # Verify CMS customization isolation: editing a page in the new institute does NOT mutate template
        cur.execute(
            """
            UPDATE public.website_pages
            SET title = %s
            WHERE institute_id = %s::uuid AND slug = 'about';
            """,
            (f"Custom About {unique}", new_inst_id),
        )
        cur.execute(
            "SELECT title FROM public.website_pages WHERE institute_id = '11111111-1111-1111-1111-111111111111'::uuid AND slug = 'about';"
        )
        tpl_title = cur.fetchone()["title"]
        assert tpl_title != f"Custom About {unique}"
    finally:
        if new_inst_id:
            cur.execute("SELECT public.fn_onboard_rollback_institute(%s::uuid);", (new_inst_id,))
        cur.close()
        conn.close()
