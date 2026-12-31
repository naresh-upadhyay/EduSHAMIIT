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

    async def fake_exec_one(sql, params=()):
        s = sql.lower()
        if "from public.platform_work_items" in s:
            if "partner_id" in s and len(params) >= 2:
                return {"id": item_id} if (str(params[0]) == item_id and str(params[1]) == partner_a) else None
            return {"id": item_id} if str(params[0]) == item_id else None
        if "insert into public.platform_work_attachments" in s:
            if len(params) == 7:
                aid, wid, fname, furl, fsize, mtype, up = params
            else:
                wid, fname, furl, fsize, mtype, up = params
                aid = str(uuid.uuid4())
            row = {
                "id": str(aid),
                "work_item_id": str(wid),
                "file_name": fname,
                "file_url": furl,
                "file_size": fsize,
                "file_size_bytes": fsize,
                "mime_type": mtype,
                "file_type": mtype,
                "created_at": "2026-12-31T00:00:00Z",
            }
            stored_rows[str(aid)] = row
            return row
        if "from public.platform_work_attachments" in s:
            return stored_rows.get(str(params[0]))
        return None

    async def fake_exec_sql(sql, params=(), fetch=True):
        if "delete from public.platform_work_attachments" in sql.lower():
            stored_rows.pop(str(params[0]), None)
        return []

    from app.platform import compat_extensions as ce

    monkeypatch.setattr(ce, "exec_one", fake_exec_one)
    monkeypatch.setattr(ce, "exec_sql", fake_exec_sql)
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
