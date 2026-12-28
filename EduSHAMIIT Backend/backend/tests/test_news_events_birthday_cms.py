"""
E2E Stored Procedure, Multi-Tenant Isolation, Consent, Sync Trigger & FastAPI Route Tests
for Public Announcements, Achievements, Academic Achievements & Campus Life Birthday.
"""

from __future__ import annotations

import os
import subprocess
import uuid
from datetime import date, timedelta

import json


def _psql_exec(sql: str) -> str:
    cmd = [
        "docker",
        "exec",
        "-e",
        "PGPASSWORD=eduSHAMIIT2026_pg",
        "-e",
        "PGCLIENTENCODING=UTF8",
        "supabase-db",
        "psql",
        "-U",
        "supabase_admin",
        "-d",
        "postgres",
        "-h",
        "127.0.0.1",
        "-t",
        "-A",
        "-v",
        "ON_ERROR_STOP=1",
        "-c",
        sql,
    ]
    res = subprocess.run(cmd, capture_output=True, text=True, check=True)
    return res.stdout.strip()


def _psql_json(sql: str) -> dict:
    out = _psql_exec(sql)
    return json.loads(out) if out else {}


def test_routes_exist_in_source():
    from pathlib import Path
    root = Path(__file__).resolve().parents[1] / "app" / "api"
    pub_src = (root / "institute_public_website.py").read_text(encoding="utf-8")
    cms_src = (root / "institute_website_cms.py").read_text(encoding="utf-8")
    ann_src = (root / "announcements.py").read_text(encoding="utf-8")
    for route in ('"/announcements"', '"/announcements/{slug}"', '"/achievements"', '"/achievements/categories"', '"/achievements/statistics"', '"/achievements/{slug}"', '"/birthdays"', '"/birthdays/wishes"'):
        assert route in pub_src, f"Missing public route {route}"
    for route in ('"/announcements"', '"/announcement-categories"', '"/achievements"', '"/achievement-categories"', '"/achievement-levels"', '"/achievement-gallery"', '"/students/search"', '"/news-events/settings"', '"/birthdays/manage"'):
        assert route in cms_src, f"Missing CMS route {route}"
    assert "fn_admin_announcements_upsert" in ann_src


def test_db_announcement_public_sync_draft_isolation_and_category_counts():
    inst_a = "11111111-1111-1111-1111-111111111111"
    inst_b = "5f575f81-d57d-411a-b012-8c320e7be62c"
    uid = str(uuid.uuid4())
    slug_pub = f"pytest-pub-{uid[:8]}"
    slug_draft = f"pytest-draft-{uid[:8]}"
    created = {}

    try:
        # 1. Standalone Announcements screen creates a Public + Published announcement -> auto-synced!
        created = _psql_json(
            f"""
            SELECT public.fn_admin_announcements_upsert(
                NULL,
                '{inst_a}'::uuid,
                NULL,
                'Pytest Admin',
                '{{"title":"Pytest Public Circular","description":"Visible publicly","audience":["student","public"],"priority":"High","status":"Published","is_public":true,"public_category":"Circulars","public_slug":"{slug_pub}","academic_session":"2026-27"}}'::jsonb
            )::text;
            """
        )
        assert created.get("is_public") is True

        # Verify public listing for Inst A finds it, and Inst B does NOT see it (tenant isolation)
        pub_a = _psql_json(
            f"SELECT public.fn_public_list_announcements('{inst_a}'::uuid, NULL, NULL, NULL, NULL, 'Pytest Public Circular', 'latest', 1, 10)::text;"
        )
        assert any(i.get("slug") == slug_pub for i in pub_a.get("items", []))

        pub_b = _psql_json(
            f"SELECT public.fn_public_list_announcements('{inst_b}'::uuid, NULL, NULL, NULL, NULL, 'Pytest Public Circular', 'latest', 1, 10)::text;"
        )
        assert not any(i.get("slug") == slug_pub for i in pub_b.get("items", []))

        # 2. Draft CMS announcement must NOT appear publicly
        _psql_json(
            f"""
            SELECT public.fn_cms_upsert_announcement_full(
                '{inst_a}'::uuid,
                NULL,
                '{{"title":"Pytest Draft Secret","slug":"{slug_draft}","category":"Notices","short_description":"Secret","workflow_status":"draft"}}'::jsonb
            )::text;
            """
        )
        draft_check = _psql_json(
            f"SELECT public.fn_public_get_announcement_by_slug('{inst_a}'::uuid, '{slug_draft}', false)::text;"
        )
        assert draft_check.get("found") is False

        # 3. Announcement detail increments view count & includes key_information
        detail = _psql_json(
            f"SELECT public.fn_public_get_announcement_by_slug('{inst_a}'::uuid, 'annual-examination-date-sheet-released', true)::text;"
        )
        assert detail.get("found") is True
        assert detail["item"]["views_count"] >= 1
        assert len(detail.get("key_information", [])) >= 1
    finally:
        if created.get("id"):
            _psql_exec(f"SELECT public.fn_admin_announcements_delete('{created['id']}'::uuid, '{inst_a}'::uuid, false);")
        _psql_exec(
            f"DELETE FROM public.website_content_items WHERE institute_id='{inst_a}'::uuid AND slug IN ('{slug_pub}','{slug_draft}');"
        )


def test_db_achievements_academic_filter_and_student_consent():
    inst_a = "11111111-1111-1111-1111-111111111111"
    slug_ach = f"pytest-ach-{str(uuid.uuid4())[:8]}"
    try:
        saved = _psql_json(
            f"""
            SELECT public.fn_cms_upsert_achievement_full(
                '{inst_a}'::uuid,
                NULL,
                '{{"title":"Pytest Math Olympiad","slug":"{slug_ach}","category":"Academic","achievement_level":"National Level","class_grade":"Class X","short_description":"Gold Award","workflow_status":"published","students":[{{"student_name":"Consented Scholar","class_name":"Class X","section_name":"A","award_received":"Gold","consent_verified":true}},{{"student_name":"Hidden Unconsented","class_name":"Class X","section_name":"B","award_received":"Silver","consent_verified":false}}]}}'::jsonb
            )::text;
            """
        )
        assert saved.get("found") is True

        # Academic listing contains it
        acad = _psql_json(
            f"SELECT public.fn_public_list_achievements('{inst_a}'::uuid, NULL, 'academic', 'national-level', 'Class X', NULL, NULL, NULL, NULL, 'latest', 1, 10)::text;"
        )
        assert any(i.get("slug") == slug_ach for i in acad.get("items", []))

        # Detail endpoint enforces consent_verified=true and excludes unconsented student
        detail = _psql_json(
            f"SELECT public.fn_public_get_achievement_by_slug('{inst_a}'::uuid, '{slug_ach}', true)::text;"
        )
        assert detail.get("found") is True
        names = [s.get("student_name") for s in detail.get("winning_students", [])]
        assert "Consented Scholar" in names
        assert "Hidden Unconsented" not in names
    finally:
        _psql_exec(
            f"DELETE FROM public.website_content_items WHERE institute_id='{inst_a}'::uuid AND slug='{slug_ach}';"
        )


def test_db_birthday_strictly_hides_future_birthdays():
    inst_a = "11111111-1111-1111-1111-111111111111"
    today = date.today()
    past_today = date(today.year - 10, today.month, today.day)
    tomorrow = today + timedelta(days=1)
    future_same_month_past_year = date(today.year - 10, tomorrow.month, tomorrow.day)
    future_dob_student = date(today.year + 1, today.month, today.day)

    sid_today = str(uuid.uuid4())
    sid_tomorrow_day = str(uuid.uuid4())
    sid_future_dob = str(uuid.uuid4())

    try:
        _psql_exec(
            f"""
            INSERT INTO public.profiles (id, institute_id, user_id, full_name, role, class, status, date_of_birth) VALUES
                ('{sid_today}'::uuid, '{inst_a}'::uuid, 'pytest-bday-today-{sid_today[:6]}', 'Pytest Today Birthday Kid', 'student', 'Class VI', 'Active', '{past_today.isoformat()}'::date),
                ('{sid_tomorrow_day}'::uuid, '{inst_a}'::uuid, 'pytest-bday-tom-{sid_tomorrow_day[:6]}', 'Pytest Tomorrow Birthday Kid', 'student', 'Class VI', 'Active', '{future_same_month_past_year.isoformat()}'::date),
                ('{sid_future_dob}'::uuid, '{inst_a}'::uuid, 'pytest-bday-fut-{sid_future_dob[:6]}', 'Pytest Future DOB Kid', 'student', 'Class VI', 'Active', '{future_dob_student.isoformat()}'::date);
            """
        )

        # Even if client passes a future date, server clamps to server CURRENT_DATE and hides future birthdays
        future_client = (today + timedelta(days=20)).isoformat()
        res = _psql_json(
            f"SELECT public.fn_public_get_birthdays('{inst_a}'::uuid, NULL, {tomorrow.month}, {today.year}, '{future_client}'::date)::text;"
        )
        assert res.get("future_birthdays_hidden") is True
        today_names = [x.get("full_name") for x in res.get("today_birthdays", [])]
        month_names = [x.get("full_name") for x in res.get("month_past_birthdays", [])]

        assert "Pytest Today Birthday Kid" in today_names
        assert "Pytest Tomorrow Birthday Kid" not in today_names
        assert "Pytest Tomorrow Birthday Kid" not in month_names
        assert "Pytest Future DOB Kid" not in today_names
        assert "Pytest Future DOB Kid" not in month_names

        # Calendar days marked is_future=True must strictly report birthday_count == 0
        for d in res.get("calendar_days", []):
            if d.get("is_future") is True:
                assert d.get("birthday_count") == 0
    finally:
        _psql_exec(
            f"DELETE FROM public.profiles WHERE id IN ('{sid_today}'::uuid, '{sid_tomorrow_day}'::uuid, '{sid_future_dob}'::uuid);"
        )


def test_db_sitemap_includes_new_pages():
    inst_a = "11111111-1111-1111-1111-111111111111"
    slugs = _psql_json(f"SELECT public.fn_public_get_sitemap_slugs('{inst_a}'::uuid)::text;")
    urls = {s.get("slug") for s in slugs}
    for required in (
        "/campus-life/birthday",
        "/news-events/announcements",
        "/news-events/achievements",
        "/news-events/achievements/academic",
    ):
        assert required in urls, f"Missing sitemap URL: {required}"
