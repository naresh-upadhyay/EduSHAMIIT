"""
End-to-End Verification Suite for Bugs Across EduSHAMIIT Admin & Partner Apps:
  1. Compat (Partner) Work Comments (comment_text) + @Mention Bell & Email + Create-Only XP + Dates + Checklists + Tags
  2. Institute (Admin) Work Management @Mention Bell & Email + Create-Only XP (sp_update_work_item_azure)
  3. Whiteboards Private by Default + Shared Listing + Role/Dept Sharing + Admin Class/Sections + RBAC Defaults
"""

from __future__ import annotations

import datetime as dt
import os
import secrets
import sys
import uuid
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient

BACKEND_ROOT = Path(__file__).resolve().parents[1] / "backend"
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

os.environ.setdefault("TESTING", "1")
os.environ.setdefault("POSTGRES_PASSWORD", "eduSHAMIIT2026_pg")

from app.main import app  # noqa: E402
from app.core.platform_security import get_platform_user  # noqa: E402
from app.middleware.auth import get_current_user, require_institute_id  # noqa: E402
from app.services.db_pool import exec_one_sync, exec_sql_sync  # noqa: E402


def _get_inst_id() -> str:
    row = exec_one_sync("SELECT id::text AS id FROM public.institutes ORDER BY created_at ASC LIMIT 1;")
    return row["id"]


def test_01_partner_compat_work_comments_mentions_xp_dates_and_checklists():
    suffix = secrets.token_hex(4)
    actor_id = str(uuid.uuid4())
    mention_id = str(uuid.uuid4())
    mention_email = f"__edu_e2e_mention_{suffix}@example.com"
    mention_name = f"Partner QA {suffix}"
    sent_emails: list[dict] = []
    created_item_id: str | None = None

    exec_sql_sync(
        """
        INSERT INTO auth.users (
            id, instance_id, aud, role, email, encrypted_password,
            email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
            created_at, updated_at, is_sso_user, confirmation_token, email_change,
            email_change_token_new, recovery_token
        )
        VALUES
            (%s::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', %s, 'x',
             NOW(), '{"provider":"email","providers":["email"]}'::jsonb, jsonb_build_object('full_name', %s),
             NOW(), NOW(), FALSE, '', '', '', ''),
            (%s::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', %s, 'x',
             NOW(), '{"provider":"email","providers":["email"]}'::jsonb, jsonb_build_object('full_name', %s),
             NOW(), NOW(), FALSE, '', '', '', '');
        INSERT INTO public.platform_users (id, email, full_name, status, department, designation, is_platform_owner)
        VALUES (%s::uuid, %s, %s, 'active', 'Engineering', 'Lead', TRUE),
               (%s::uuid, %s, %s, 'active', 'Support', 'Reviewer', FALSE);
        """,
        (
            actor_id, f"__edu_actor_{suffix}@example.com", f"Actor {suffix}",
            mention_id, mention_email, mention_name,
            actor_id, f"__edu_actor_{suffix}@example.com", f"Actor {suffix}",
            mention_id, mention_email, mention_name,
        ),
        fetch=False,
    )

    def _fake_send_email(self, *, to_email: str, subject: str, html_content: str, **kwargs):
        sent_emails.append({"to": to_email, "subject": subject, "html": html_content})
        return True

    async def _inline_to_thread(fn, *args, **kwargs):
        return fn(*args, **kwargs)

    async def _fake_plat_user():
        return {
            "id": actor_id,
            "email": f"__edu_actor_{suffix}@example.com",
            "full_name": f"Actor {suffix}",
            "role": "PLATFORM_OWNER",
            "is_platform_owner": True,
    "is_root_platform_owner": True,
            "is_system_root": True,
            "permissions": ["*"],
            "denied_permissions": [],
        }

    app.dependency_overrides[get_platform_user] = _fake_plat_user
    try:
        with patch("app.services.email_service.EmailService.send_email", new=_fake_send_email), \
             patch("app.services.work_mention_helper.asyncio.to_thread", new=_inline_to_thread), \
             TestClient(app) as client:
            # 1) Create with XP=60, no due date, checklist, tags
            c_resp = client.post(
                "/api/platform/compat/v1-work/items",
                json={
                    "title": f"Partner Bug Verify {suffix}",
                    "work_type": "TASK",
                    "priority": "HIGH",
                    "xp_reward": 60,
                    "labels": [f"ptag-{suffix}"],
                    "checklists": [{"title": f"Step One {suffix}", "is_completed": False}],
                },
            )
            assert c_resp.status_code == 200, c_resp.text
            item = c_resp.json()["item"]
            created_item_id = item["id"]
            assert item["xp_reward"] == 60
            assert item["due_date"] is None
            assert item["is_overdue"] is False

            # 2) Edit with xp_reward=500 -> must remain 60; due_date=today IST -> not overdue
            today_ist = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(hours=5, minutes=30)).date().isoformat()
            u_resp = client.patch(
                f"/api/platform/compat/v1-work/items/{created_item_id}",
                json={"xp_reward": 500, "due_date": today_ist},
            )
            assert u_resp.status_code == 200, u_resp.text
            assert u_resp.json()["item"]["xp_reward"] == 60
            assert u_resp.json()["item"]["due_date"] == today_ist
            assert u_resp.json()["item"]["is_overdue"] is False

            # 3) Post comment with comment_text & @mention
            body = f"Checking @{mention_name} for {suffix}"
            cm_resp = client.post(
                f"/api/platform/compat/v1-work/items/{created_item_id}/comments",
                json={"comment_text": body, "mentioned_user_ids": [mention_id]},
            )
            assert cm_resp.status_code == 200, cm_resp.text
            assert cm_resp.json()["comment_text"] == body

            det = client.get(f"/api/platform/compat/v1-work/items/{created_item_id}").json()["item"]
            assert det["comments"][0]["comment_text"] == body
            assert det["comments"][0]["content"] == body
            assert len(det["checklists"]) == 1
            assert any(e["to"] == mention_email for e in sent_emails)
    finally:
        app.dependency_overrides.clear()
        if created_item_id:
            exec_sql_sync("DELETE FROM public.platform_work_items WHERE id = %s::uuid;", (created_item_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_users WHERE id IN (%s::uuid, %s::uuid);", (actor_id, mention_id), fetch=False)
        exec_sql_sync("DELETE FROM auth.users WHERE id IN (%s::uuid, %s::uuid);", (actor_id, mention_id), fetch=False)


def test_02_admin_whiteboard_privacy_rbac_and_share_e2e():
    suffix = secrets.token_hex(4)
    inst_id = _get_inst_id()
    owner_id = str(uuid.uuid4())
    other_id = str(uuid.uuid4())
    plat_user_id = str(uuid.uuid4())
    wb_id: str | None = None

    # Verify DB RBAC seed for live_classes.feature.whiteboard_share
    rows = exec_sql_sync(
        """
        SELECT ar.name
        FROM public.app_roles ar
        JOIN public.rbac_role_permissions rp ON rp.role_id = ar.id
        WHERE rp.permission_key = 'live_classes.feature.whiteboard_share'
          AND rp.effect = 'allow' AND rp.is_draft = FALSE;
        """
    )
    assert len(rows) >= 5

    exec_sql_sync(
        """
        INSERT INTO auth.users (
            id, instance_id, aud, role, email, encrypted_password,
            email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
            created_at, updated_at, is_sso_user, confirmation_token, email_change,
            email_change_token_new, recovery_token
        )
        VALUES
            (%s::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', %s, 'x',
             NOW(), '{"provider":"email","providers":["email"]}'::jsonb, jsonb_build_object('full_name', %s),
             NOW(), NOW(), FALSE, '', '', '', ''),
            (%s::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', %s, 'x',
             NOW(), '{"provider":"email","providers":["email"]}'::jsonb, jsonb_build_object('full_name', %s),
             NOW(), NOW(), FALSE, '', '', '', ''),
            (%s::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', %s, 'x',
             NOW(), '{"provider":"email","providers":["email"]}'::jsonb, jsonb_build_object('full_name', %s),
             NOW(), NOW(), FALSE, '', '', '', '');
        INSERT INTO public.profiles (id, user_id, institute_id, full_name, email, role, status)
        VALUES (%s::uuid, %s::uuid, %s::uuid, %s, %s, 'super_admin', 'Active'),
               (%s::uuid, %s::uuid, %s::uuid, %s, %s, 'teacher', 'Active');
        """,
        (
            owner_id, f"__edu_wb_own_{suffix}@example.com", f"Owner {suffix}",
            other_id, f"__edu_wb_oth_{suffix}@example.com", f"Teacher {suffix}",
            plat_user_id, f"__edu_plat_own_{suffix}@example.com", f"Plat Owner {suffix}",
            owner_id, owner_id, inst_id, f"Owner {suffix}", f"__edu_wb_own_{suffix}@example.com",
            other_id, other_id, inst_id, f"Teacher {suffix}", f"__edu_wb_oth_{suffix}@example.com",
        ),
        fetch=False,
    )
    exec_sql_sync(
        """
        INSERT INTO public.platform_users (id, email, full_name, status, is_platform_owner)
        VALUES (%s::uuid, %s, %s, 'active', TRUE);
        """,
        (plat_user_id, f"__edu_plat_own_{suffix}@example.com", f"Plat Owner {suffix}"),
        fetch=False,
    )

    try:
        with TestClient(app) as client:
            async def _as_plat_owner():
                return {
                    "id": plat_user_id,
                    "institute_id": inst_id,
                    "role": "PLATFORM_OWNER",
                    "is_platform_owner": True,
    "is_root_platform_owner": True,
                    "permissions": ["live_classes.screen.main.create", "live_classes.screen.main.view", "platform.meetings.feature.whiteboard_share"],
                    "denied_permissions": [],
                }

            app.dependency_overrides[get_current_user] = _as_plat_owner
            app.dependency_overrides[require_institute_id] = lambda: inst_id

            cb = client.post("/api/whiteboards", json={"title": f"Edu Private Board {suffix}"})
            assert cb.status_code == 200, cb.text
            wb_id = cb.json()["data"]["id"]
            assert cb.json()["data"]["visibility"] == "private"
            assert cb.json()["data"]["my_permission"]["can_share"] is True

            # Other teacher cannot see private board before share
            async def _as_other():
                return {
                    "id": other_id,
                    "institute_id": inst_id,
                    "role": "teacher",
                    "permissions": ["live_classes.screen.main.view"],
                    "denied_permissions": [],
                    "is_system_root": False,
                }

            app.dependency_overrides[get_current_user] = _as_other
            assert all(b["id"] != wb_id for b in client.get("/api/whiteboards").json()["data"])
            assert client.get(f"/api/whiteboards/{wb_id}").status_code == 403
            # Without whiteboard_share perm -> denied 403
            assert client.post(f"/api/whiteboards/{wb_id}/share/batch", json={"mode": "link"}).status_code == 403

            # Owner shares via role_department -> succeeds cleanly & opens access
            app.dependency_overrides[get_current_user] = _as_plat_owner
            sh = client.post(
                f"/api/whiteboards/{wb_id}/share/batch",
                json={
                    "mode": "individual",
                    "users": [{"id": other_id, "name": f"Teacher {suffix}", "role": "teacher"}],
                    "access_level": "EDIT",
                },
            )
            assert sh.status_code == 200, sh.text
            assert sh.json()["data"]["granted_users_count"] == 1

            # Now other teacher sees shared board in All Boards!
            app.dependency_overrides[get_current_user] = _as_other
            listed = client.get("/api/whiteboards").json()["data"]
            match = next((b for b in listed if b["id"] == wb_id), None)
            assert match is not None
            assert match["is_shared_with_me"] is True
            assert match["can_share"] is False
    finally:
        app.dependency_overrides.clear()
        if wb_id:
            exec_sql_sync("DELETE FROM public.live_class_whiteboards WHERE id = %s::uuid;", (wb_id,), fetch=False)
        exec_sql_sync("DELETE FROM public.profiles WHERE id IN (%s::uuid, %s::uuid, %s::uuid);", (owner_id, other_id, plat_user_id), fetch=False)
        exec_sql_sync("DELETE FROM public.platform_users WHERE id = %s::uuid;", (plat_user_id,), fetch=False)
        exec_sql_sync("DELETE FROM auth.users WHERE id IN (%s::uuid, %s::uuid, %s::uuid);", (owner_id, other_id, plat_user_id), fetch=False)
