"""End-to-End DB + API regression suite for all 10 reported bugs (Partner & Institute APIs)."""

from __future__ import annotations

import os
import secrets
import sys
import uuid
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

from fastapi.testclient import TestClient

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

os.environ.setdefault("TESTING", "1")

from app.core.platform_security import get_platform_user  # noqa: E402
from app.main import app  # noqa: E402
from app.services.db_pool import exec_one_sync, exec_sql_sync  # noqa: E402


def _active_partner_actor():
    row = exec_one_sync(
        """
        SELECT pu.id::text AS id, pu.email, pu.full_name,
               COALESCE(pu.partner_id, fpu.partner_id)::text AS pid,
               COALESCE(pu.is_platform_owner, FALSE) AS is_owner
        FROM public.platform_users pu
        LEFT JOIN public.federated_partner_users fpu ON fpu.platform_user_id = pu.id
        WHERE pu.deleted_at IS NULL AND lower(pu.status) = 'active'
          AND COALESCE(pu.partner_id, fpu.partner_id) IS NOT NULL
        ORDER BY pu.created_at ASC
        LIMIT 1;
        """
    )
    assert row, "Need an active partner user in local DB"
    return {
        "id": row["id"],
        "email": row["email"],
        "full_name": row.get("full_name") or "Partner Admin",
        "partner_id": row["pid"],
        "is_platform_user": True,
        "is_platform_owner": False,
        "is_system_root": False,
        "all_institutes_scope": False,
        "permissions": ["*"],
        "roles": [{"name": "platform_super_admin"}],
    }


def _active_institute() -> str:
    row = exec_one_sync(
        "SELECT id::text AS id FROM public.institutes ORDER BY created_at ASC LIMIT 1;"
    )
    assert row, "Need at least one institute row"
    return str(row["id"])


def _other_platform_user_id(exclude_id: str) -> tuple[str, bool]:
    row = exec_one_sync(
        "SELECT id::text AS id FROM public.platform_users WHERE deleted_at IS NULL AND id <> %s::uuid LIMIT 1;",
        (exclude_id,),
    )
    if row:
        return str(row["id"]), False
    temp_uid = str(uuid.uuid4())
    tag = secrets.token_hex(4)
    exec_sql_sync(
        """
        INSERT INTO public.platform_users (id, email, full_name, status)
        VALUES (%s::uuid, %s, %s, 'active')
        ON CONFLICT DO NOTHING;
        """,
        (temp_uid, f"e2e_other_{tag}@edushamiit.invalid", "E2E Other User"),
        fetch=False,
    )
    return temp_uid, True


def test_bugs_1_2_3_4_8_work_xp_reorder_links_epic_and_my_summary():
    tag = secrets.token_hex(4)
    actor = _active_partner_actor()
    other_uid, created_other_user = _other_platform_user_id(actor["id"])
    created_ids: list[str] = []

    app.dependency_overrides[get_platform_user] = lambda: actor
    client = TestClient(app)

    try:
        boards = client.get("/api/platform/compat/v1-work/boards")
        assert boards.status_code == 200, boards.text
        board_list = boards.json().get("data") or boards.json().get("boards") or []
        board_id = board_list[0]["id"] if board_list else None

        # 1. Create Epic + Child Story + Task with explicit XP
        ep_res = client.post(
            "/api/platform/compat/v1-work/items",
            json={
                "title": f"__e2e_epic_{tag}",
                "work_type": "EPIC",
                "priority": "HIGH",
                "xp_reward": 110,
                **({"board_id": board_id} if board_id else {}),
            },
        )
        assert ep_res.status_code in (200, 201), ep_res.text
        epic_id = (ep_res.json().get("data") or ep_res.json()).get("id")
        assert epic_id
        created_ids.append(epic_id)

        st1_res = client.post(
            "/api/platform/compat/v1-work/items",
            json={
                "title": f"__e2e_story_1_{tag}",
                "work_type": "STORY",
                "priority": "MEDIUM",
                "parent_id": epic_id,
                "xp_reward": 55,
                **({"board_id": board_id} if board_id else {}),
            },
        )
        st2_res = client.post(
            "/api/platform/compat/v1-work/items",
            json={
                "title": f"__e2e_story_2_{tag}",
                "work_type": "TASK",
                "priority": "LOW",
                "parent_id": epic_id,
                "xp_reward": 25,
                **({"board_id": board_id} if board_id else {}),
            },
        )
        assert st1_res.status_code in (200, 201), st1_res.text
        assert st2_res.status_code in (200, 201), st2_res.text
        st1 = st1_res.json().get("data") or st1_res.json()
        st2 = st2_res.json().get("data") or st2_res.json()
        st1_id, st2_id = st1["id"], st2["id"]
        created_ids.extend([st1_id, st2_id])

        # Bug 1: Detail endpoint returns saved xp_reward (never 0)
        detail1 = client.get(f"/api/platform/compat/v1-work/items/{st1_id}")
        assert detail1.status_code == 200, detail1.text
        d1_data = detail1.json().get("data") or detail1.json()
        assert int(d1_data.get("xp_reward") or 0) == 55

        # Bug 4: Single-item reorder preserves parent_id
        reord_single = client.post(
            "/api/platform/compat/v1-work/backlog/reorder",
            json={"item_id": st1_id, "new_rank": 10.0},
        )
        assert reord_single.status_code == 200, reord_single.text
        row_after_single = exec_one_sync(
            "SELECT parent_id::text AS parent_id FROM public.platform_work_items WHERE id = %s::uuid;",
            (st1_id,),
        )
        assert row_after_single["parent_id"] == epic_id

        # Bug 2: Batch reorder keeps exact priority order
        batch = client.post(
            "/api/platform/compat/v1-work/backlog/reorder-batch",
            json={
                "items": [
                    {"item_id": st2_id, "new_rank": 10.0},
                    {"item_id": st1_id, "new_rank": 20.0},
                ]
            },
        )
        assert batch.status_code == 200, batch.text
        ranks = exec_sql_sync(
            "SELECT id::text AS id, rank FROM public.platform_work_items WHERE id IN (%s::uuid, %s::uuid) ORDER BY rank ASC;",
            (st1_id, st2_id),
        )
        assert [r["id"] for r in ranks] == [st2_id, st1_id]

        # Bug 3: Link child by item_number & inspect children in detail
        d2 = client.get(f"/api/platform/compat/v1-work/items/{st2_id}").json().get("data") or {}
        st2_num = d2.get("item_number")
        assert st2_num
        lnk = client.post(
            f"/api/platform/compat/v1-work/items/{epic_id}/links",
            json={"target_item_id": st2_num, "link_type": "CHILD"},
        )
        assert lnk.status_code == 200, lnk.text
        ep_det = client.get(f"/api/platform/compat/v1-work/items/{epic_id}").json().get("data") or {}
        child_ids = [c.get("id") for c in (ep_det.get("children") or [])]
        assert st2_id in child_ids

        # Bug 8: Overdue & Due This Week strictly user-scoped
        ov_resp_1 = client.get("/api/platform/compat/v1-work/overview").json()
        ov_before = ov_resp_1.get("my_work_summary") or ov_resp_1.get("my_work") or (ov_resp_1.get("data") or {}).get("my_work_summary") or {}
        other_ov = str(uuid.uuid4())
        other_dw = str(uuid.uuid4())
        created_ids.extend([other_ov, other_dw])
        exec_sql_sync(
            """
            INSERT INTO public.platform_work_items (id, partner_id, item_code, title, item_type, priority, status, due_date, reporter_id, assignee_id)
            VALUES (%s::uuid, %s::uuid, %s, %s, 'task', 'medium', 'todo', %s::timestamptz, %s::uuid, %s::uuid),
                   (%s::uuid, %s::uuid, %s, %s, 'task', 'medium', 'todo', %s::timestamptz, %s::uuid, %s::uuid);
            """,
            (
                other_ov, actor.get("partner_id"), f"EDU-OV{tag[:4].upper()}", f"__e2e_ov_{tag}",
                (datetime.now(timezone.utc) - timedelta(days=2)).isoformat(), other_uid, other_uid,
                other_dw, actor.get("partner_id"), f"EDU-DW{tag[:4].upper()}", f"__e2e_dw_{tag}",
                (datetime.now(timezone.utc) + timedelta(days=2)).isoformat(), other_uid, other_uid,
            ),
            fetch=False,
        )
        ov_resp_2 = client.get("/api/platform/compat/v1-work/overview").json()
        ov_after = ov_resp_2.get("my_work_summary") or ov_resp_2.get("my_work") or (ov_resp_2.get("data") or {}).get("my_work_summary") or {}
        assert int(ov_after["overdue"]) == int(ov_before["overdue"])
        assert int(ov_after["due_this_week"]) == int(ov_before["due_this_week"])
    finally:
        if created_ids:
            exec_sql_sync(
                "DELETE FROM public.platform_work_item_links WHERE source_item_id = ANY(%s::uuid[]) OR target_item_id = ANY(%s::uuid[]);",
                (created_ids, created_ids),
                fetch=False,
            )
            exec_sql_sync(
                "DELETE FROM public.platform_work_items WHERE id = ANY(%s::uuid[]);",
                (created_ids,),
                fetch=False,
            )
        if created_other_user:
            exec_sql_sync(
                "DELETE FROM public.platform_users WHERE id = %s::uuid;",
                (other_uid,),
                fetch=False,
            )


def _active_profile(inst_id: str) -> str:
    row = exec_one_sync(
        "SELECT id::text AS id FROM public.profiles WHERE institute_id = %s LIMIT 1;",
        (inst_id,),
    )
    if row:
        return str(row["id"])
    row = exec_one_sync("SELECT id::text AS id FROM public.profiles LIMIT 1;")
    assert row, "Need at least one profile row"
    return str(row["id"])


def test_bugs_5_6_documents_expiry_auto_trash_and_filters():
    tag = secrets.token_hex(4)
    inst_id = _active_institute()
    uid1 = _active_profile(inst_id)
    doc_exp_id = str(uuid.uuid4())
    doc_png_id = str(uuid.uuid4())

    try:
        exec_sql_sync(
            """
            INSERT INTO public.user_documents (
                id, institute_id, owner_id, created_by, title, category,
                file_url, file_name, file_size, mime_type, storage_path,
                file_type, approval_status, expiry_date, is_deleted
            ) VALUES
                (%s::uuid, %s, %s::uuid, %s::uuid, %s, 'General',
                 'https://example.invalid/exp.pdf', 'exp.pdf', 100, 'application/pdf', '/exp.pdf',
                 'PDF', 'Approved', %s::date, FALSE),
                (%s::uuid, %s, %s::uuid, %s::uuid, %s, 'General',
                 'https://example.invalid/img.png', 'img.png', 200, 'image/png', '/img.png',
                 'PNG', 'Approved', %s::date, FALSE);
            """,
            (
                doc_exp_id, inst_id, uid1, uid1, f"__e2e_exp_{tag}", (date.today() - timedelta(days=1)).isoformat(),
                doc_png_id, inst_id, uid1, uid1, f"__e2e_png_{tag}", (date.today() + timedelta(days=5)).isoformat(),
            ),
            fetch=False,
        )

        sweep = exec_one_sync("SELECT public.fn_documents_trash_expired(%s) AS res;", (inst_id,))["res"]
        assert int(sweep["trashed_count"]) >= 1
        rows = exec_sql_sync(
            "SELECT id::text AS id, is_deleted FROM public.user_documents WHERE id IN (%s::uuid, %s::uuid);",
            (doc_exp_id, doc_png_id),
        )
        by_id = {r["id"]: bool(r["is_deleted"]) for r in rows}
        assert by_id[doc_exp_id] is True
        assert by_id[doc_png_id] is False

        lst_jpg = exec_one_sync(
            "SELECT public.fn_documents_list_page(%s, %s::uuid, 'all', NULL, 'All', 'JPG', 'All', NULL, 'All', %s, 'created_at', 'desc', 1, 20) AS res;",
            (inst_id, uid1, f"__e2e_png_{tag}"),
        )["res"]
        assert any(d["id"] == doc_png_id for d in (lst_jpg.get("documents") or []))
    finally:
        exec_sql_sync(
            "DELETE FROM public.user_documents WHERE id IN (%s::uuid, %s::uuid);",
            (doc_exp_id, doc_png_id),
            fetch=False,
        )


def test_bugs_9_10_calendar_duplicate_delete_and_profile_timezone():
    tag = secrets.token_hex(4)
    actor = _active_partner_actor()
    app.dependency_overrides[get_platform_user] = lambda: actor
    client = TestClient(app)

    cal_name = f"__e2e_cal_{tag}"
    cal_id = None
    null_inst_cal_id = str(uuid.uuid4())
    orig_profile = client.get("/api/platform/compat/admin-institutes/my-profile").json().get("profile") or {}
    orig_tz = orig_profile.get("timezone") or "(GMT +05:30) Asia/Kolkata"

    try:
        c1 = client.post(
            "/api/platform/compat/calendars",
            json={"name": cal_name, "color": "#1D63DC", "type": "operations"},
        )
        assert c1.status_code == 200 and c1.json().get("success"), c1.text
        cal_id = c1.json().get("id") or (c1.json().get("data") or {}).get("id")
        assert cal_id

        c_dup = client.post(
            "/api/platform/compat/calendars",
            json={"name": f"  {cal_name.upper()}  ", "color": "#10B981", "type": "operations"},
        )
        assert c_dup.status_code == 409, c_dup.text

        del_c1 = client.delete(f"/api/platform/compat/calendars/{cal_id}")
        assert del_c1.status_code == 200, del_c1.text

        # Bug 9b: Deleting a legacy partner platform_calendar (with partner_id IS NULL, owner_id = actor) must succeed cleanly
        exec_sql_sync(
            """
            INSERT INTO public.platform_calendars (id, partner_id, name, color, type, is_system, is_default, owner_id, visibility)
            VALUES (%s::uuid, NULL, %s, '#3B82F6', 'custom', FALSE, FALSE, %s::uuid, 'shared');
            """,
            (null_inst_cal_id, f"__e2e_partner_null_{tag}", actor["id"]),
            fetch=False,
        )
        del_null = client.delete(f"/api/platform/compat/calendars/{null_inst_cal_id}")
        assert del_null.status_code == 200, del_null.text

        up_tz = client.post(
            "/api/platform/compat/admin-institutes/my-profile/preferences",
            json={"timezone": "(GMT -05:00) America/New_York"},
        )
        assert up_tz.status_code == 200, up_tz.text
        prof_now = client.get("/api/platform/compat/admin-institutes/my-profile").json().get("profile") or {}
        assert prof_now.get("timezone") == "(GMT -05:00) America/New_York"
    finally:
        client.post(
            "/api/platform/compat/admin-institutes/my-profile/preferences",
            json={"timezone": orig_tz},
        )
        exec_sql_sync(
            "DELETE FROM public.platform_calendars WHERE id::text IN (%s, %s);",
            (cal_id or str(uuid.uuid4()), null_inst_cal_id),
            fetch=False,
        )


def test_document_folder_direct_counts_match_list_across_tabs():
    import json
    from app.api.documents import _build_folder_tree

    tag = secrets.token_hex(4)
    inst_id = _active_institute()
    uid = _active_profile(inst_id)
    f_parent = str(uuid.uuid4())
    f_child = str(uuid.uuid4())
    f_grand = str(uuid.uuid4())
    d_ids = [str(uuid.uuid4()) for _ in range(6)]

    try:
        exec_sql_sync(
            """
            INSERT INTO public.document_folders (id, institute_id, parent_id, name, owner_id)
            VALUES (%s::uuid, %s, NULL, %s, %s::uuid),
                   (%s::uuid, %s, %s::uuid, %s, %s::uuid),
                   (%s::uuid, %s, %s::uuid, %s, %s::uuid);
            """,
            (
                f_parent, inst_id, f"__e2e_Saksham_{tag}", uid,
                f_child, inst_id, f_parent, f"__e2e_2.0_{tag}", uid,
                f_grand, inst_id, f_child, f"__e2e_3.0_{tag}", uid,
            ),
            fetch=False,
        )
        doc_rows = [
            (d_ids[0], f_parent, False),
            (d_ids[1], f_parent, False),
            (d_ids[2], f_parent, False),
            (d_ids[3], f_parent, True),
            (d_ids[4], f_child, False),
            (d_ids[5], f_grand, False),
        ]
        for idx, (did, fid, is_del) in enumerate(doc_rows):
            exec_sql_sync(
                """
                INSERT INTO public.user_documents (
                    id, institute_id, folder_id, owner_id, created_by, deleted_by_id,
                    title, category, file_url, file_name, file_size, mime_type,
                    storage_path, file_type, approval_status, is_deleted
                )
                VALUES (
                    %s::uuid, %s, %s::uuid, %s::uuid, %s::uuid, %s::uuid,
                    %s, 'general', %s, %s, 1024, 'application/pdf', %s, 'PDF', 'Approved', %s
                );
                """,
                (
                    did, inst_id, fid, uid, uid, uid if is_del else None,
                    f"__e2e_fdoc_{idx}_{tag}", f"/local/{did}.pdf", f"doc_{idx}.pdf", f"/local/{did}.pdf", is_del,
                ),
                fetch=False,
            )

        rows_all = exec_one_sync(
            "SELECT public.fn_documents_folders_fast(%s, %s::uuid, 'all') AS rows;",
            (inst_id, uid),
        )["rows"]
        if isinstance(rows_all, str):
            rows_all = json.loads(rows_all)
        _, flat_all = _build_folder_tree(rows_all)
        by_id_all = {str(r["id"]): r for r in flat_all}

        assert by_id_all[f_parent]["document_count"] == 3
        assert by_id_all[f_parent]["total_tree_count"] == 5
        assert by_id_all[f_child]["document_count"] == 1
        assert by_id_all[f_child]["total_tree_count"] == 2
        assert by_id_all[f_grand]["document_count"] == 1

        list_parent = exec_one_sync(
            "SELECT public.fn_documents_list_page(%s, %s::uuid, 'all', %s::uuid, 'All', 'All', 'All', NULL, 'All', NULL, 'created_at', 'desc', 1, 20) AS res;",
            (inst_id, uid, f_parent),
        )["res"]
        assert int(list_parent["total"]) == by_id_all[f_parent]["document_count"] == 3

        rows_trash = exec_one_sync(
            "SELECT public.fn_documents_folders_fast(%s, %s::uuid, 'trash') AS rows;",
            (inst_id, uid),
        )["rows"]
        if isinstance(rows_trash, str):
            rows_trash = json.loads(rows_trash)
        by_id_trash = {str(r["id"]): r for r in rows_trash}
        assert by_id_trash[f_parent]["document_count"] == 1
        assert by_id_trash[f_child]["document_count"] == 0
    finally:
        exec_sql_sync(
            "DELETE FROM public.user_documents WHERE id = ANY(%s::uuid[]);",
            (d_ids,),
            fetch=False,
        )
        exec_sql_sync(
            "DELETE FROM public.document_folders WHERE id = ANY(%s::uuid[]);",
            ([f_grand, f_child, f_parent],),
            fetch=False,
        )
