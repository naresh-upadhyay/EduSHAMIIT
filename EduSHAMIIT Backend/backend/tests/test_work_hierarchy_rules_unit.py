import os
import uuid
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient


def _build_platform_test_client():
    from app.platform import compat, compat_extensions

    app = FastAPI()
    app.include_router(compat.router, prefix="/api/platform")
    app.include_router(compat_extensions.router, prefix="/api/platform")

    fake_actor = {
        "id": "00000000-0000-0000-0000-000000000001",
        "email": "owner@shamiit.com",
        "is_platform_owner": True,
        "role": "platform_owner",
    }
    for route in app.routes:
        if hasattr(route, "dependant"):
            for dep in route.dependant.dependencies:
                app.dependency_overrides[dep.call] = lambda: fake_actor

    return TestClient(app), compat, compat_extensions


def _build_work_test_client():
    from app.api import work_management

    app = FastAPI()
    app.include_router(work_management.router, prefix="/v1/work")
    fake_user = {
        "id": "00000000-0000-0000-0000-000000000001",
        "institute_id": "10000000-0000-0000-0000-000000000001",
        "role": "admin",
        "is_company_owner": True,
    }
    for route in app.routes:
        if hasattr(route, "dependant"):
            for dep in route.dependant.dependencies:
                app.dependency_overrides[dep.call] = lambda: fake_user

    return TestClient(app), work_management


def test_partner_compat_work_add_link_rejects_hierarchy_violation_with_400(monkeypatch):
    client, _, compat_ext = _build_platform_test_client()
    src = str(uuid.uuid4())
    tgt = str(uuid.uuid4())

    async def fake_resolve(raw, actor, label="target_item_id"):
        return tgt

    async def fake_owner(actor, iid):
        return None

    async def fake_exec_one(query, params=()):
        assert "fn_platform_compat_work_link_manage" in query
        assert params[0] == "add"
        return {
            "res": {
                "success": False,
                "error": "Invalid hierarchy: EPIC cannot be a child of TASK.",
            }
        }

    monkeypatch.setattr(compat_ext, "_resolve_work_item_ref_id", fake_resolve)
    monkeypatch.setattr(compat_ext, "_ensure_work_item_owner", fake_owner)
    monkeypatch.setattr(compat_ext, "actor_partner_scope", lambda actor: (None, True))
    monkeypatch.setattr(compat_ext, "exec_one", fake_exec_one)

    res = client.post(
        f"/api/platform/compat/v1-work/items/{src}/links",
        json={"target_id": tgt, "link_type": "CHILD"},
    )
    assert res.status_code == 400
    assert "Invalid hierarchy" in res.json()["detail"]


def test_partner_compat_work_add_link_allows_related_any_type(monkeypatch):
    client, _, compat_ext = _build_platform_test_client()
    src = str(uuid.uuid4())
    tgt = str(uuid.uuid4())

    async def fake_resolve(raw, actor, label="target_item_id"):
        return tgt

    async def fake_owner(actor, iid):
        return None

    async def fake_exec_one(query, params=()):
        assert params[0] == "add"
        assert params[3] == "related"
        return {
            "res": {
                "success": True,
                "data": {"source_item_id": src, "target_item_id": tgt, "link_type": "related"},
            }
        }

    monkeypatch.setattr(compat_ext, "_resolve_work_item_ref_id", fake_resolve)
    monkeypatch.setattr(compat_ext, "_ensure_work_item_owner", fake_owner)
    monkeypatch.setattr(compat_ext, "actor_partner_scope", lambda actor: (None, True))
    monkeypatch.setattr(compat_ext, "exec_one", fake_exec_one)

    res = client.post(
        f"/api/platform/compat/v1-work/items/{src}/links",
        json={"target_id": tgt, "link_type": "RELATED"},
    )
    assert res.status_code == 200
    assert res.json()["success"] is True


def test_partner_compat_work_upsert_and_reorder_reject_invalid_hierarchy(monkeypatch):
    client, compat, _ = _build_platform_test_client()
    item_id = str(uuid.uuid4())

    async def fake_call_sp(fn_name, arg_casts="", params=()):
        if fn_name == "fn_platform_compat_work_upsert_item":
            return {
                "success": False,
                "code": "INVALID_HIERARCHY",
                "error": "Circular hierarchy detected: closed loop blocked.",
            }
        return {"success": True}

    monkeypatch.setattr(compat, "call_sp", fake_call_sp)
    monkeypatch.setattr(compat, "actor_partner_scope", lambda actor: (None, True))

    res_upsert = client.patch(
        f"/api/platform/compat/v1-work/items/{item_id}",
        json={"parent_id": str(uuid.uuid4())},
    )
    assert res_upsert.status_code == 400
    assert "Circular hierarchy" in res_upsert.json()["detail"]

    res_reorder = client.post(
        "/api/platform/compat/v1-work/backlog/reorder",
        json={"item_id": item_id, "new_rank": 100.0, "new_parent_id": str(uuid.uuid4())},
    )
    assert res_reorder.status_code == 400

    res_batch = client.post(
        "/api/platform/compat/v1-work/backlog/reorder-batch",
        json={"items": [{"item_id": item_id, "new_rank": 50.0, "new_parent_id": str(uuid.uuid4())}]},
    )
    assert res_batch.status_code == 400


def test_institute_work_management_endpoints_surface_hierarchy_400(monkeypatch):
    client, wm = _build_work_test_client()
    item_id = str(uuid.uuid4())
    parent_id = str(uuid.uuid4())

    async def fake_exec_sql(query, params=(), fetch=True):
        if "fn_validate_work_item_parent" in query:
            return [{"res": {"valid": False, "error": "Invalid hierarchy: STORY cannot contain EPIC"}}]
        if "sp_update_work_item_link" in query:
            return [{"result": {"success": False, "error": "Already tagged to parent PR-1"}}]
        if "sp_link_work_item_by_ref" in query:
            return [{"result": {"success": False, "error": "Already tagged to parent PR-1"}}]
        if "sp_update_work_item_azure" in query:
            return [{"result": {"success": False, "error": "Circular hierarchy detected"}}]
        return [{"result": {"success": False, "error": "Invalid hierarchy rule"}}]

    monkeypatch.setattr(wm, "exec_sql", fake_exec_sql)

    r_reorder = client.post(
        "/v1/work/backlog/reorder",
        json={"item_id": item_id, "new_rank": 100.0, "new_parent_id": parent_id},
    )
    assert r_reorder.status_code == 400

    r_link = client.post(
        f"/v1/work/items/{item_id}/links",
        json={"target_id": parent_id, "link_type": "CHILD"},
    )
    assert r_link.status_code == 400

    r_upd_link = client.put(
        f"/v1/work/items/{item_id}/links/{parent_id}",
        json={"link_type": "CHILD"},
    )
    assert r_upd_link.status_code == 400

    r_upd = client.patch(
        f"/v1/work/items/{item_id}",
        json={"parent_id": parent_id},
    )
    assert r_upd.status_code == 400


def test_live_db_migration_129_hierarchy_and_cycle_invariants():
    import psycopg2
    from psycopg2.extras import RealDictCursor

    try:
        from app.services.db_pool import get_direct_dsn
        dsn = get_direct_dsn()
        conn = psycopg2.connect(dsn, cursor_factory=RealDictCursor)
    except Exception as exc:
        if os.environ.get("RUN_LIVE_DB_TESTS") == "1":
            raise
        pytest.skip(f"Live PostgreSQL not reachable: {exc}")

    try:
        conn.autocommit = False
        with conn.cursor() as cur:
            cur.execute(
                "SELECT proname FROM pg_proc WHERE proname = 'fn_platform_compat_work_link_manage'"
            )
            if not cur.fetchone():
                pytest.skip("Migration 129 not applied yet on live DB")

            cur.execute(
                "SELECT id FROM public.institutes WHERE deleted_at IS NULL ORDER BY created_at ASC LIMIT 1"
            )
            inst_row = cur.fetchone()
            if not inst_row:
                pytest.skip("No institute found for work_items test")
            inst_id = str(inst_row["id"])

            cur.execute(
                "SELECT id FROM public.work_boards WHERE institute_id = %s::uuid LIMIT 1",
                (inst_id,),
            )
            b_row = cur.fetchone()
            if not b_row:
                pytest.skip("No work board found")
            board_id = str(b_row["id"])

            cur.execute(
                "SELECT public.sp_create_work_item(%s::uuid, %s::uuid, '_T Epic', NULL, 'EPIC', 'HIGH', 'NEW', 'General', NULL, NULL, NULL, NULL, 8, 5, NULL, NULL, NULL, 'INDIVIDUAL', NULL, NULL, NULL, NULL, FALSE, 0) AS res",
                (inst_id, board_id),
            )
            ep_res = cur.fetchone()["res"]
            assert ep_res.get("success", True) is True, f"sp_create_work_item failed: {ep_res}"
            ep_id = ep_res.get("id") or ep_res.get("item_id")

            cur.execute(
                "SELECT public.sp_create_work_item(%s::uuid, %s::uuid, '_T Story', NULL, 'STORY', 'MEDIUM', 'NEW', 'General', %s::uuid, NULL, NULL, NULL, 8, 3, NULL, NULL, NULL, 'INDIVIDUAL', NULL, NULL, NULL, NULL, FALSE, 0) AS res",
                (inst_id, board_id, ep_id),
            )
            st_res = cur.fetchone()["res"]
            st_id = st_res.get("id") or st_res.get("item_id")

            cur.execute(
                "SELECT public.sp_create_work_item(%s::uuid, %s::uuid, '_T Task Direct', NULL, 'TASK', 'MEDIUM', 'NEW', 'General', %s::uuid, NULL, NULL, NULL, 4, 1, NULL, NULL, NULL, 'INDIVIDUAL', NULL, NULL, NULL, NULL, FALSE, 0) AS res",
                (inst_id, board_id, ep_id),
            )
            tk_res = cur.fetchone()["res"]
            tk_id = tk_res.get("id") or tk_res.get("item_id")

            # Reject Task adopting Story
            cur.execute(
                "SELECT public.fn_validate_work_item_parent(%s::uuid, %s::uuid, %s::uuid, NULL, FALSE) AS res",
                (inst_id, st_id, tk_id),
            )
            assert cur.fetchone()["res"]["valid"] is False

            # Reject already-parented tk_id being linked under st_id before unlinking from ep_id
            cur.execute(
                "SELECT public.sp_link_work_item_by_ref(%s::uuid, %s::uuid, %s, 'CHILD', NULL) AS res",
                (inst_id, st_id, tk_id),
            )
            assert cur.fetchone()["res"]["success"] is False

            # Allow RELATED link between tk_id and st_id even when parented
            cur.execute(
                "SELECT public.sp_link_work_item_by_ref(%s::uuid, %s::uuid, %s, 'RELATED', NULL) AS res",
                (inst_id, st_id, tk_id),
            )
            assert cur.fetchone()["res"]["success"] is True

            # Verify backlog tree includes both Story and direct Task under Epic
            cur.execute(
                "SELECT public.sp_get_backlog_tree(%s::uuid, %s::uuid, %s::uuid, NULL, 'All', NULL, 1, 100, NULL) AS res",
                (inst_id, board_id, ep_id),
            )
            tree_ids = {x["id"] for x in (cur.fetchone()["res"].get("stories") or [])}
            assert st_id in tree_ids
            assert tk_id in tree_ids

            # Also verify Partner-level platform_work_items hierarchy (migration 129)
            cur.execute(
                "SELECT public.fn_platform_compat_work_upsert_item(NULL, '{\"title\":\"_P Epic\",\"work_type\":\"EPIC\"}'::jsonb, NULL, NULL, TRUE) AS res"
            )
            p_ep = cur.fetchone()["res"]["id"]
            cur.execute(
                "SELECT public.fn_platform_compat_work_upsert_item(NULL, jsonb_build_object('title','_P Task','work_type','TASK','parent_id',%s), NULL, NULL, TRUE) AS res",
                (p_ep,),
            )
            p_tk = cur.fetchone()["res"]["id"]
            cur.execute(
                "SELECT public.fn_platform_compat_work_link_manage('add', %s::uuid, %s::uuid, 'child', NULL, NULL, NULL, TRUE) AS res",
                (p_tk, p_ep),
            )
            assert cur.fetchone()["res"]["success"] is False
    finally:
        conn.rollback()
        conn.close()
