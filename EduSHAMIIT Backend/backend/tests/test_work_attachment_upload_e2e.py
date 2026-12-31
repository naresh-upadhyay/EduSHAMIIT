import io
import sys
import uuid

from fastapi import FastAPI
from fastapi.testclient import TestClient


def test_edushamiit_compat_work_upload_download_delete_and_isolation(tmp_path, monkeypatch):
    api_root = r"E:\SHAMIIT\EduSHAMIIT\EduSHAMIIT Backend\backend"
    if api_root not in sys.path:
        sys.path.insert(0, api_root)
    monkeypatch.setenv("WORK_UPLOAD_DIR", str(tmp_path))

    partner_a = str(uuid.uuid4())
    partner_b = str(uuid.uuid4())
    item_id = str(uuid.uuid4())

    fake_actor_a = {
        "id": "91000000-0000-0000-0000-000000000001",
        "email": "partner.a@edushamiit.local",
        "is_platform_owner": False,
        "partner_id": partner_a,
        "permissions": ["platform.work.screen.main.view", "platform.work.screen.main.create", "platform.work.screen.main.update", "platform.work.screen.main.delete"],
    }
    fake_actor_b = {
        **fake_actor_a,
        "id": "91000000-0000-0000-0000-000000000002",
        "email": "partner.b@edushamiit.local",
        "partner_id": partner_b,
    }
    current_actor = {"actor": fake_actor_a}
    stored_rows = {}

    async def fake_call_sp(fn_name, arg_casts="", params=()):
        if fn_name == "fn_platform_compat_work_add_attachment":
            att_id, wid, fname, furl, fsize, mtype, up, pid, is_root = params
            if not (is_root or str(pid) == partner_a) or str(wid) != item_id:
                return {"success": False, "error": "Work item not found"}
            aid = str(att_id or uuid.uuid4())
            row = {
                "id": aid,
                "work_item_id": str(wid),
                "file_name": fname,
                "file_url": furl,
                "file_size": fsize,
                "file_size_bytes": fsize,
                "mime_type": mtype,
                "file_type": mtype,
                "created_at": "2026-12-31T00:00:00Z",
            }
            stored_rows[aid] = row
            return {"success": True, "data": row}
        if fn_name == "fn_platform_compat_work_get_attachment":
            aid, pid, is_root = params
            if not (is_root or str(pid) == partner_a):
                return {"success": False, "error": "Attachment not found"}
            row = stored_rows.get(str(aid))
            return {"success": True, "data": row} if row else {"success": False, "error": "Attachment not found"}
        if fn_name == "fn_platform_compat_work_delete_attachment":
            aid, pid, is_root = params
            if not (is_root or str(pid) == partner_a):
                return {"success": False, "error": "Attachment not found"}
            row = stored_rows.pop(str(aid), None)
            if not row:
                return {"success": False, "error": "Attachment not found"}
            return {"success": True, "work_item_id": row["work_item_id"], "file_name": row["file_name"]}
        return None

    from app.platform import compat_extensions as ce

    monkeypatch.setattr(ce, "call_sp", fake_call_sp)
    monkeypatch.setattr(
        ce,
        "actor_partner_scope",
        lambda actor: (actor.get("partner_id"), bool(actor.get("is_platform_owner"))),
    )

    app = FastAPI()
    app.include_router(ce.router, prefix="/api/platform/compat")
    for route in app.routes:
        if hasattr(route, "dependant"):
            for dep in route.dependant.dependencies:
                app.dependency_overrides[dep.call] = lambda: current_actor["actor"]

    client = TestClient(app)

    payload = b"PK\x03\x04EDUSHAMIIT_PARTNER_DOCX_" * 8
    up = client.post(
        f"/api/platform/compat/v1-work/items/{item_id}/attachments/upload",
        files={"file": ("Partner Report.docx", io.BytesIO(payload), "application/vnd.openxmlformats-officedocument.wordprocessingml.document")},
    )
    assert up.status_code == 200, up.text
    att_id = up.json()["attachment_id"]

    # Partner A downloads exact bytes
    dl_a = client.get(f"/api/platform/compat/v1-work/attachments/{att_id}/download")
    assert dl_a.status_code == 200
    assert dl_a.content == payload

    # Cross-partner access denied (404)
    current_actor["actor"] = fake_actor_b
    dl_b = client.get(f"/api/platform/compat/v1-work/attachments/{att_id}/download")
    assert dl_b.status_code == 404

    # Partner A deletes cleanly
    current_actor["actor"] = fake_actor_a
    d_ok = client.delete(f"/api/platform/compat/v1-work/attachments/{att_id}")
    assert d_ok.status_code == 200
    assert client.get(f"/api/platform/compat/v1-work/attachments/{att_id}/download").status_code == 404


def test_edushamiit_work_actor_uid_prefers_auth_user_id():
    api_root = r"E:\SHAMIIT\EduSHAMIIT\EduSHAMIIT Backend\backend"
    if api_root not in sys.path:
        sys.path.insert(0, api_root)
    from app.api.work_management import _work_actor_uid

    assert _work_actor_uid({"id": "90000000-0000-0000-0000-000000000001", "auth_user_id": "91000000-0000-0000-0000-000000000001"}) == "91000000-0000-0000-0000-000000000001"
