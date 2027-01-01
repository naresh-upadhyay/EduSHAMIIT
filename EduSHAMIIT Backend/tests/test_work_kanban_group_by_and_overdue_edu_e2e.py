"""E2E & unit tests for EduSHAMIIT Kanban Group By and Overdue math fixes."""

from __future__ import annotations

import os
import secrets
import sys
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

BACKEND_DIR = Path(__file__).resolve().parent.parent / "backend"
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

os.environ.setdefault("ENV", "development")

from app.platform import compat


def _sample_items():
    return [
        {
            "id": "20000000-0000-0000-0000-000000000001",
            "item_number": "PLAT-01561",
            "title": "Naresh Testing",
            "work_type": "TASK",
            "priority": "MEDIUM",
            "status": "NEW",
            "due_date": "2026-12-31T00:00:00+05:30",
            "is_overdue": True,
            "sprint_id": "s1",
        },
        {
            "id": "20000000-0000-0000-0000-000000000002",
            "item_number": "PLAT-72324",
            "title": "Maths T2",
            "work_type": "STORY",
            "priority": "URGENT",
            "status": "RESOLVED",
            "due_date": "2026-12-31T00:00:00+05:30",
            "is_overdue": False,
            "sprint_id": "s1",
        },
        {
            "id": "20000000-0000-0000-0000-000000000003",
            "item_number": "PLAT-44014",
            "title": "New S0ftware Project",
            "work_type": "BUG",
            "priority": "HIGH",
            "status": "COMPLETED",
            "due_date": "2026-12-19T00:00:00+05:30",
            "is_overdue": False,
            "sprint_id": None,
        },
        {
            "id": "20000000-0000-0000-0000-000000000004",
            "item_number": "PLAT-99001",
            "title": "Core Epic",
            "work_type": "EPIC",
            "priority": "LOW",
            "status": "ACTIVE",
            "due_date": None,
            "is_overdue": False,
            "sprint_id": "s1",
        },
    ]


def test_edu_compat_kanban_group_by_all_modes(monkeypatch):
    async def fake_call_sp(fn_name, arg_casts="", params=()):
        assert fn_name == "fn_platform_compat_work_items"
        return {"success": True, "items": _sample_items(), "total": 4}

    monkeypatch.setattr(compat, "call_sp", fake_call_sp)
    test_app = FastAPI()
    test_app.include_router(compat.router, prefix="/api/platform")
    for route in test_app.routes:
        if hasattr(route, "dependant"):
            for dep in route.dependant.dependencies:
                test_app.dependency_overrides[dep.call] = lambda: {
                    "id": "00000000-0000-0000-0000-000000000001",
                    "email": "owner@shamiit.com",
                    "is_platform_owner": True,
                    "is_root_platform_owner": True,
                }

    client = TestClient(test_app)

    wt_res = client.get("/api/platform/compat/v1-work/boards/all/kanban?group_by=Work+Type")
    assert wt_res.status_code == 200
    wt_cols = {c["status_key"]: c for c in wt_res.json()["columns"]}
    assert list(wt_cols.keys()) == ["STORY", "TASK", "BUG", "EPIC"]
    assert wt_cols["STORY"]["count"] == 1
    assert wt_cols["TASK"]["count"] == 1
    assert wt_cols["BUG"]["count"] == 1
    assert wt_cols["EPIC"]["count"] == 1

    pr_res = client.get("/api/platform/compat/v1-work/boards/all/kanban?group_by=Priority")
    assert pr_res.status_code == 200
    pr_cols = {c["status_key"]: c for c in pr_res.json()["columns"]}
    assert list(pr_cols.keys()) == ["CRITICAL", "HIGH", "MEDIUM", "LOW"]
    assert [i["item_number"] for i in pr_cols["CRITICAL"]["items"]] == ["PLAT-72324"]
    assert [i["item_number"] for i in pr_cols["HIGH"]["items"]] == ["PLAT-44014"]
    assert [i["item_number"] for i in pr_cols["MEDIUM"]["items"]] == ["PLAT-01561"]
    assert [i["item_number"] for i in pr_cols["LOW"]["items"]] == ["PLAT-99001"]


def test_migration_117_overdue_excludes_resolved_and_completed_in_live_db():
    try:
        from app.services.db_pool import exec_sql_sync

        exec_sql_sync("SELECT 1", ())
    except Exception as exc:
        if os.environ.get("RUN_LIVE_DB_TESTS") == "1":
            raise
        pytest.skip(f"Live PostgreSQL not reachable from host: {exc}")

    from app.services.db_pool import exec_sql_sync

    fn_rows = exec_sql_sync(
        """
        SELECT proname FROM pg_proc
        WHERE proname IN (
            'fn_is_work_status_closed',
            'fn_is_work_item_overdue',
            'fn_is_work_item_due_this_week'
        )
        """,
        (),
    )
    assert {"fn_is_work_status_closed", "fn_is_work_item_overdue", "fn_is_work_item_due_this_week"} <= {
        r["proname"] for r in fn_rows
    }

    suffix = secrets.token_hex(4)
    actor_id = "00000000-0000-0000-0000-000000000001"
    board = exec_sql_sync(
        "SELECT id, partner_id FROM public.platform_work_boards WHERE is_active = TRUE ORDER BY created_at ASC LIMIT 1",
        (),
    )
    assert board, "No active platform_work_boards row found"
    board_id = board[0]["id"]
    partner_id = board[0]["partner_id"]

    ist_now = datetime.now(timezone(timedelta(hours=5, minutes=30)))
    yesterday_ist = (ist_now - timedelta(days=1)).replace(hour=0, minute=0, second=0, microsecond=0)
    today_ist = ist_now.replace(hour=0, minute=0, second=0, microsecond=0)

    id_open_overdue = str(uuid.uuid4())
    id_resolved_past = str(uuid.uuid4())
    id_completed_past = str(uuid.uuid4())
    id_due_today = str(uuid.uuid4())
    test_ids = [id_open_overdue, id_resolved_past, id_completed_past, id_due_today]

    try:
        base_ov = exec_sql_sync(
            "SELECT public.fn_platform_compat_work_overview(%s::UUID, %s::UUID, NULL::UUID, %s::UUID, TRUE) AS res",
            (actor_id, board_id, partner_id),
        )[0]["res"]
        base_ovd = int(base_ov["my_work_summary"]["overdue"])
        base_week = int(base_ov["my_work_summary"]["due_this_week"])

        for wid, code, st, due_dt in [
            (id_open_overdue, f"QA-OVD-{suffix}", "todo", yesterday_ist),
            (id_resolved_past, f"QA-RES-{suffix}", "in_review", yesterday_ist),
            (id_completed_past, f"QA-DON-{suffix}", "done", yesterday_ist),
            (id_due_today, f"QA-TOD-{suffix}", "todo", today_ist),
        ]:
            exec_sql_sync(
                """
                INSERT INTO public.platform_work_items
                    (id, item_code, title, item_type, status, priority, board_id, partner_id, due_date)
                VALUES (%s::UUID, %s, %s, 'task', %s, 'medium', %s::UUID, %s::UUID, %s)
                """,
                (wid, code, f"QA {code}", st, board_id, partner_id, due_dt),
                fetch=False,
            )

        after_ov = exec_sql_sync(
            "SELECT public.fn_platform_compat_work_overview(%s::UUID, %s::UUID, NULL::UUID, %s::UUID, TRUE) AS res",
            (actor_id, board_id, partner_id),
        )[0]["res"]
        assert after_ov["my_work_summary"]["overdue"] == base_ovd + 1
        assert after_ov["kpis"]["overdue"] == base_ovd + 1
        assert after_ov["my_work_summary"]["due_this_week"] == base_week + 1

        items_res = exec_sql_sync(
            "SELECT public.fn_platform_compat_work_items(%s::UUID, NULL::UUID, %s, NULL, NULL, NULL, 50, 0, %s::UUID, TRUE) AS res",
            (board_id, suffix, partner_id),
        )[0]["res"]
        by_id = {it["id"]: it for it in items_res["items"]}
        assert by_id[id_open_overdue]["is_overdue"] is True
        assert by_id[id_resolved_past]["is_overdue"] is False
        assert by_id[id_completed_past]["is_overdue"] is False
        assert by_id[id_due_today]["is_overdue"] is False
        assert items_res["kpis"]["overdue"] == 1
    finally:
        exec_sql_sync(
            "DELETE FROM public.platform_work_items WHERE id = ANY(%s::UUID[])",
            (test_ids,),
            fetch=False,
        )
