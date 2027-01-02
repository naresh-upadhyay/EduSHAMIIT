import asyncio
from datetime import datetime, timedelta, timezone
import os
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient


def test_compat_actor_identity_kwargs_and_work_assignee_matching():
    from app.platform.compat import _compat_actor_identity_kwargs, _matches_compat_work_assignee

    auth_uuid = "4fb04008-db17-4a1b-b0e2-a68040cccfc8"
    master_uuid = "20000000-0000-0000-0000-000000000001"
    platform_uuid = "30000000-0000-0000-0000-000000000009"
    actor = {
        "id": auth_uuid,
        "master_user_id": master_uuid,
        "auth_user_id": auth_uuid,
        "email": "Owner@Shamiit.com",
    }
    ik = _compat_actor_identity_kwargs(actor)
    assert ik["actor_id"] == auth_uuid
    assert set(ik["actor_ids"]) == {auth_uuid, master_uuid}
    assert ik["actor_email"] == "owner@shamiit.com"

    id_set = {x.lower() for x in ik["actor_ids"]}
    email_l = ik["actor_email"] or ""

    item_alias = {
        "id": "w-1",
        "assignees": [{"id": platform_uuid, "user_id": platform_uuid, "master_user_id": master_uuid}],
        "children": [],
    }
    assert _matches_compat_work_assignee(item_alias, id_set, email_l, include_children=False) is True

    item_nested_child = {
        "id": "w-2",
        "assignees": [{"id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", "email": "other@shamiit.com"}],
        "children": [
            {
                "id": "w-2-sub",
                "assignees": [{"id": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb", "email": "owner@shamiit.com"}],
            }
        ],
    }
    assert _matches_compat_work_assignee(item_nested_child, id_set, email_l, include_children=False) is False
    assert _matches_compat_work_assignee(item_nested_child, id_set, email_l, include_children=True) is True


def test_build_compat_kanban_columns_filters_assigned_to_me_view():
    from app.platform.compat import _build_compat_kanban_columns

    auth_uuid = "4fb04008-db17-4a1b-b0e2-a68040cccfc8"
    master_uuid = "20000000-0000-0000-0000-000000000001"
    actor = {"id": auth_uuid, "master_user_id": master_uuid, "email": "owner@shamiit.com"}

    items = [
        {
            "id": "i-mine",
            "status": "ACTIVE",
            "work_type": "TASK",
            "assignees": [{"user_id": master_uuid, "email": "owner@shamiit.com"}],
            "children": [],
        },
        {
            "id": "i-child-mine",
            "status": "NEW",
            "work_type": "STORY",
            "assignees": [{"user_id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"}],
            "children": [
                {"id": "i-sub", "assignees": [{"auth_user_id": auth_uuid}]},
            ],
        },
        {
            "id": "i-other",
            "status": "NEW",
            "work_type": "TASK",
            "assignees": [{"user_id": "cccccccc-cccc-cccc-cccc-cccccccccccc"}],
            "children": [],
        },
    ]

    cols, filtered = _build_compat_kanban_columns(items, group_by="Status", view="My Tasks Only", actor=actor)
    filtered_ids = {it["id"] for it in filtered}
    assert filtered_ids == {"i-mine", "i-child-mine"}
    col_item_ids = {it["id"] for col in cols for it in col.get("items", [])}
    assert col_item_ids == {"i-mine", "i-child-mine"}


def test_expand_platform_schedules_and_summary_assigned_to_me_aliases():
    from app.services.platform_calendar_recurrence import (
        compute_expanded_summary,
        expand_platform_schedules,
    )

    auth_uuid = "4fb04008-db17-4a1b-b0e2-a68040cccfc8"
    master_uuid = "20000000-0000-0000-0000-000000000001"
    now_utc = datetime.now(timezone.utc)
    recent_start = (now_utc - timedelta(days=2)).isoformat()
    recent_end = (now_utc - timedelta(days=2) + timedelta(hours=1)).isoformat()
    upcoming_start = (now_utc + timedelta(hours=3)).isoformat()
    upcoming_end = (now_utc + timedelta(hours=4)).isoformat()

    rows = [
        {
            "id": "sched-saksham",
            "title": "Today meeting with saksham",
            "schedule_type": "Executive Meeting",
            "category": "Executive Meeting",
            "status": "scheduled",
            "start_time": recent_start,
            "end_time": recent_end,
            "is_recurring": False,
            "participants": [
                {
                    "user_id": master_uuid,
                    "email": "owner@shamiit.com",
                    "rsvp_status": "pending",
                }
            ],
            "target_user_ids": [],
        },
        {
            "id": "sched-target",
            "title": "Infra Release",
            "schedule_type": "Platform Operations",
            "category": "Platform Operations",
            "status": "scheduled",
            "start_time": upcoming_start,
            "end_time": upcoming_end,
            "is_recurring": False,
            "participants": [],
            "target_user_ids": [master_uuid],
        },
        {
            "id": "sched-unrelated",
            "title": "Other Team Sync",
            "schedule_type": "Operations",
            "status": "scheduled",
            "start_time": upcoming_start,
            "end_time": upcoming_end,
            "is_recurring": False,
            "participants": [{"user_id": "99999999-9999-9999-9999-999999999999"}],
            "target_user_ids": [],
        },
    ]

    expanded = expand_platform_schedules(
        rows,
        start_date=(now_utc - timedelta(days=5)).isoformat(),
        end_date=(now_utc + timedelta(days=5)).isoformat(),
        assigned_to_me=True,
        actor_id=auth_uuid,
        actor_ids=[auth_uuid, master_uuid],
        actor_email="owner@shamiit.com",
    )
    assert [r["id"] for r in expanded] == ["sched-saksham", "sched-target"]

    summary = compute_expanded_summary(
        {"assigned_to_me": [], "pending_invitations": []},
        expanded,
        actor_id=auth_uuid,
        actor_ids=[auth_uuid, master_uuid],
        actor_email="owner@shamiit.com",
    )
    assert summary["assigned_to_me_count"] == 2
    assigned_ids = {s["id"] for s in summary["assigned_to_me"]}
    assert assigned_ids == {"sched-saksham", "sched-target"}


def test_compat_calendar_bootstrap_endpoint_returns_bundle(monkeypatch):
    from app.platform import compat

    async def fake_cals(*args, **kwargs):
        return {"success": True, "data": [{"id": "cal-1", "name": "Ops"}]}

    async def fake_cats(*args, **kwargs):
        return {"success": True, "data": [{"id": "cat-1", "name": "Executive Meeting"}]}

    async def fake_scheds(*args, **kwargs):
        return {"success": True, "data": [{"id": "sched-1", "title": "Standup"}]}

    async def fake_summary(*args, **kwargs):
        return {"success": True, "data": {"today_count": 1, "assigned_to_me": [{"id": "sched-1"}]}}

    async def fake_resources(*args, **kwargs):
        return {"success": True, "data": []}

    monkeypatch.setattr(compat, "compat_cal_list", fake_cals)
    monkeypatch.setattr(compat, "compat_cal_categories", fake_cats)
    monkeypatch.setattr(compat, "compat_cal_schedules", fake_scheds)
    monkeypatch.setattr(compat, "compat_cal_summary", fake_summary)
    monkeypatch.setattr(compat, "compat_cal_resources", fake_resources)

    test_app = FastAPI()
    test_app.include_router(compat.router, prefix="/api/platform")
    for route in test_app.routes:
        if hasattr(route, "dependant"):
            for dep in route.dependant.dependencies:
                test_app.dependency_overrides[dep.call] = lambda: {
                    "id": "4fb04008-db17-4a1b-b0e2-a68040cccfc8",
                    "email": "owner@shamiit.com",
                    "is_platform_owner": True,
                }

    client = TestClient(test_app)
    res = client.get("/api/platform/compat/calendar/bootstrap")
    assert res.status_code == 200
    body = res.json()
    assert body["success"] is True
    assert body["data"]["calendars"][0]["id"] == "cal-1"
    assert body["data"]["schedules"][0]["id"] == "sched-1"
    assert body["data"]["summary"]["today_count"] == 1


def test_live_db_assigned_to_me_sps_and_aliases():
    try:
        from app.services.db_pool import call_sp, exec_sql, exec_sql_sync

        exec_sql_sync("SELECT 1", ())
    except Exception as exc:
        if os.environ.get("RUN_LIVE_DB_TESTS") == "1":
            raise
        pytest.skip(f"Live PostgreSQL not reachable: {exc}")

    from app.services.db_pool import call_sp, exec_sql, exec_sql_sync

    fn_rows = exec_sql_sync(
        """
        SELECT proname FROM pg_proc
        WHERE proname IN (
            'fn_resolve_work_user_aliases',
            'fn_resolve_platform_work_assignees_json',
            'fn_platform_compat_cal_summary',
            'fn_platform_compat_work_items',
            'fn_platform_compat_work_overview',
            'sp_list_board_kanban',
            'fn_get_calendar_summary'
        )
        """,
        (),
    )
    found = {r["proname"] for r in fn_rows}
    assert {
        "fn_resolve_work_user_aliases",
        "fn_resolve_platform_work_assignees_json",
        "fn_platform_compat_cal_summary",
        "fn_platform_compat_work_items",
        "fn_platform_compat_work_overview",
        "sp_list_board_kanban",
        "fn_get_calendar_summary",
    } <= found

    async def _exercise():
        users = await exec_sql(
            "SELECT id, email FROM public.platform_users WHERE deleted_at IS NULL ORDER BY created_at ASC LIMIT 1;"
        )
        if not users:
            return
        uid = users[0]["id"]
        aliases = await exec_sql(
            "SELECT public.fn_resolve_work_user_aliases(%s::UUID) AS ids;",
            (uid,),
        )
        assert isinstance(aliases[0]["ids"], list)
        cal_sum = await call_sp("fn_platform_compat_cal_summary", "%s::UUID", (uid,))
        assert isinstance(cal_sum, dict)
        assert "assigned_to_me" in cal_sum
        work_ov = await call_sp(
            "fn_platform_compat_work_overview",
            "%s::UUID, %s::UUID, %s::UUID",
            (uid, None, None),
        )
        assert isinstance(work_ov, dict)
        assert "my_work_summary" in work_ov
        work_items = await call_sp(
            "fn_platform_compat_work_items",
            "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT, %s::INTEGER, %s::INTEGER",
            (None, None, None, None, None, None, 20, 0),
        )
        assert isinstance(work_items, dict)
        assert "items" in work_items

    asyncio.run(_exercise())
