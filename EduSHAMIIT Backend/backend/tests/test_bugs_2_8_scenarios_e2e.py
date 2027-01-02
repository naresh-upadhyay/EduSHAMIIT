"""End-to-End DB + FastAPI regression tests for Bugs (2).docx on EduSHAMIIT (Partner & Institute)."""

from __future__ import annotations

import asyncio
import os
import secrets
import sys
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

from fastapi.testclient import TestClient

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

os.environ.setdefault("TESTING", "1")

from app.core.platform_security import get_platform_user  # noqa: E402
from app.main import app  # noqa: E402
from app.middleware.auth import get_current_user  # noqa: E402
from app.services.db_pool import exec_one_sync  # noqa: E402


def _active_platform_owner():
    row = exec_one_sync(
        """
        SELECT id::text AS id, email, full_name, partner_id::text AS partner_id,
               COALESCE(is_platform_owner, TRUE) AS is_platform_owner
        FROM public.platform_users
        WHERE deleted_at IS NULL AND LOWER(status) = 'active'
        ORDER BY is_platform_owner DESC, created_at ASC
        LIMIT 1;
        """
    )
    assert row, "Need an active platform user in EduSHAMIIT DB"
    return {
        "id": row["id"],
        "email": row["email"],
        "full_name": row.get("full_name") or "Partner Owner",
        "partner_id": row.get("partner_id"),
        "is_platform_owner": True,
        "is_root_platform_owner": True,
        "is_company_owner": True,
        "permissions": ["*"],
        "roles": [{"name": "platform_super_admin"}],
    }


def _active_institute_admin():
    row = exec_one_sync(
        """
        SELECT p.id::text AS id, p.email, p.full_name, p.institute_id::text AS institute_id, p.role
        FROM public.profiles p
        WHERE p.institute_id IS NOT NULL
          AND LOWER(COALESCE(p.status, 'active')) = 'active'
          AND p.email IS NOT NULL AND TRIM(p.email) <> ''
        ORDER BY p.created_at ASC
        LIMIT 1;
        """
    )
    assert row, "Need an active institute profile in EduSHAMIIT DB"
    return {
        "id": row["id"],
        "email": row["email"],
        "full_name": row.get("full_name") or "Institute Admin",
        "institute_id": row["institute_id"],
        "role": "super_admin",
        "is_company_owner": False,
        "permissions": ["*"],
    }


def test_partner_backlog_epic_counts_links_and_clear_filter():
    actor = _active_platform_owner()
    app.dependency_overrides[get_platform_user] = lambda: actor
    client = TestClient(app)
    tag = secrets.token_hex(4)
    created_ids = []
    try:
        r_epic = client.post(
            "/api/platform/compat/v1-work/items",
            json={"title": f"Edu Epic {tag}", "work_type": "EPIC", "priority": "HIGH"},
        )
        assert r_epic.status_code == 200, r_epic.text
        epic_id = str(r_epic.json()["id"])
        created_ids.append(epic_id)

        r_task = client.post(
            "/api/platform/compat/v1-work/items",
            json={"title": f"Edu Task {tag}", "work_type": "TASK", "parent_id": epic_id, "priority": "MEDIUM"},
        )
        assert r_task.status_code == 200, r_task.text
        task_id = str(r_task.json()["id"])
        created_ids.append(task_id)

        r_story = client.post(
            "/api/platform/compat/v1-work/items",
            json={"title": f"Edu Linked Story {tag}", "work_type": "STORY", "priority": "LOW"},
        )
        assert r_story.status_code == 200, r_story.text
        story_id = str(r_story.json()["id"])
        created_ids.append(story_id)

        r_link = client.post(
            f"/api/platform/compat/v1-work/items/{epic_id}/links",
            json={"target_item_id": story_id, "link_type": "child"},
        )
        assert r_link.status_code == 200, r_link.text

        r_bl = client.get(f"/api/platform/compat/v1-work/backlog?epic_id={epic_id}")
        assert r_bl.status_code == 200, r_bl.text
        bl_data = r_bl.json()
        epic_row = next((e for e in (bl_data.get("epics") or []) if str(e.get("id")) == epic_id), None)
        assert epic_row is not None
        assert int(epic_row.get("items_count") or 0) == 2
        ids = {str(x.get("id")) for x in (bl_data.get("items") or bl_data.get("stories") or [])}
        assert task_id in ids and story_id in ids
    finally:
        for wid in reversed(created_ids):
            client.delete(f"/api/platform/compat/v1-work/items/{wid}")
        app.dependency_overrides.clear()


def test_partner_and_institute_announcements_medium_priority_and_lifecycle():
    actor = _active_platform_owner()
    inst_admin = _active_institute_admin()
    app.dependency_overrides[get_platform_user] = lambda: actor
    app.dependency_overrides[get_current_user] = lambda: inst_admin
    client = TestClient(app)
    tag = secrets.token_hex(4)
    p_ann_id = None
    i_exp_id = None
    try:
        # 1. Partner compat announcement keeps priority 'medium' and auto-publishes past scheduled_at
        past_sched = (datetime.now(timezone.utc) - timedelta(seconds=15)).isoformat()
        r_p = client.post(
            "/api/platform/compat/admin-announcements",
            json={
                "title": f"Partner Medium {tag}",
                "description": f"Partner update {tag}",
                "priority": "Medium",
                "status": "Scheduled",
                "scheduled_at": past_sched,
            },
        )
        assert r_p.status_code == 200, r_p.text
        p_ann_id = str((r_p.json().get("data") or {}).get("id") or "")
        assert p_ann_id

        r_p_list = client.get(f"/api/platform/compat/admin-announcements?priority=Medium&search={tag}")
        assert r_p_list.status_code == 200
        p_match = next(
            (x for x in ((r_p_list.json().get("data") or {}).get("announcements") or []) if str(x.get("id")) == p_ann_id),
            None,
        )
        assert p_match is not None
        assert str(p_match.get("priority")).lower() == "medium"
        assert str(p_match.get("status")).lower() == "published"

        # 2. Institute Admin announcement with expires_at in past reports 'Expired' in list AND stats
        past_exp = (datetime.now(timezone.utc) - timedelta(minutes=5)).isoformat()
        r_i = client.post(
            "/api/admin/announcements",
            json={
                "title": f"Inst Expired {tag}",
                "description": f"Expired body {tag}",
                "priority": "Medium",
                "status": "Scheduled",
                "expires_at": past_exp,
                "audience": ["All"],
            },
        )
        assert r_i.status_code == 200, r_i.text
        i_exp_id = str((r_i.json().get("data") or {}).get("id") or "")
        assert i_exp_id

        r_i_list = client.get(f"/api/admin/announcements?status=Expired&search={tag}")
        assert r_i_list.status_code == 200, r_i_list.text
        i_match = next(
            (x for x in ((r_i_list.json().get("data") or {}).get("announcements") or []) if str(x.get("id")) == i_exp_id),
            None,
        )
        assert i_match is not None
        assert str(i_match.get("status")).lower() == "expired"
        assert str(i_match.get("priority")).lower() == "medium"
    finally:
        if p_ann_id:
            client.delete(f"/api/platform/compat/admin-announcements/{p_ann_id}")
        if i_exp_id:
            client.delete(f"/api/admin/announcements/{i_exp_id}")
        app.dependency_overrides.clear()


def test_edushamiit_calendar_recipient_email_resolution():
    from app.services.calendar_email_service import (
        dispatch_schedule_invitation_emails,
        resolve_schedule_recipient_emails,
    )

    inst_admin = _active_institute_admin()
    recipients = asyncio.run(
        resolve_schedule_recipient_emails(
            {"id": str(uuid.uuid4()), "title": "E2E Academic Review"},
            {
                "participants": [{"user_id": inst_admin["id"], "email": inst_admin["email"]}],
                "target_user_ids": [inst_admin["id"]],
            },
            institute_id=inst_admin["institute_id"],
        )
    )
    assert any(r["email"] == inst_admin["email"].strip().lower() for r in recipients)
    dispatch_res = asyncio.run(
        dispatch_schedule_invitation_emails(
            {"id": str(uuid.uuid4()), "title": "E2E Academic Review", "start_time": datetime.now(timezone.utc).isoformat()},
            {"participants": [{"user_id": inst_admin["id"], "email": inst_admin["email"]}]},
            institute_id=inst_admin["institute_id"],
        )
    )
    assert dispatch_res.get("sent", 0) >= 1
