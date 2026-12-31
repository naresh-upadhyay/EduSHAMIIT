import asyncio
import base64
import hashlib
import json
import os
import uuid

from jose import jwt
import pytest
from fastapi.testclient import TestClient

os.environ["TESTING"] = "1"
from app.middleware.auth import get_current_user  # noqa: E402
from app.core.platform_security import get_platform_user  # noqa: E402
from app.main import app  # noqa: E402
from app.services.db_pool import exec_sql  # noqa: E402
from app.services.realtime_bus import publish_topic_event, publish_user_event  # noqa: E402


async def _load_seed_actors():
    inst = await exec_sql(
        """
        SELECT id::text AS uid, institute_id::text AS inst_id, email, full_name, role
        FROM public.profiles
        WHERE institute_id IS NOT NULL
        ORDER BY created_at ASC
        LIMIT 1;
        """
    )
    plat = await exec_sql(
        """
        SELECT id::text AS uid, partner_id::text AS pid, email, full_name
        FROM public.platform_users
        WHERE deleted_at IS NULL AND lower(status) = 'active'
        ORDER BY created_at ASC
        LIMIT 1;
        """
    )
    return inst, plat


def test_edu_ws_events_auth_and_push_e2e():
    inst_rows, plat_rows = asyncio.run(_load_seed_actors())
    assert len(plat_rows) >= 1, "Need an active platform user"
    p_user = plat_rows[0]

    with TestClient(app) as client:
        with pytest.raises(Exception):
            with client.websocket_connect("/api/ws/events") as ws:
                ws.receive_json()

        from app.api import calls as calls_mod

        orig_resolver = calls_mod._resolve_call_actor

        async def _mock_actor(_ws):
            return {
                "id": p_user["uid"],
                "alt_ids": [p_user["uid"]],
                "mode": "platform",
                "is_root": True,
                "email": p_user["email"],
                "full_name": p_user["full_name"],
                "role": "super_admin",
                "partner_id": p_user["pid"],
                "institute_id": None,
            }

        calls_mod._resolve_call_actor = _mock_actor
        try:
            with client.websocket_connect("/api/ws/events?token=test-mock") as ws:
                conn = ws.receive_json()
                assert conn["type"] == "connected"
                assert f"user:{p_user['uid']}" in conn["topics"]

                ws.send_json({"type": "ping"})
                assert ws.receive_json()["type"] == "pong"

                ws.send_json({"type": "subscribe", "topics": ["infra:stats"]})
                sub = ws.receive_json()
                assert sub["type"] == "subscribed"
                assert "infra:stats" in sub["topics"]

                client.portal.call(publish_user_event, [p_user["uid"]], "notification.created", {"title": "Edu Alert"})
                ev = ws.receive_json()
                assert ev["type"] == "notification.created"
                assert ev["payload"]["title"] == "Edu Alert"

                client.portal.call(publish_topic_event, "infra:stats", "infra.updated", {"data": {"ok": True}})
                ev2 = ws.receive_json()
                assert ev2["type"] == "infra.updated"
        finally:
            calls_mod._resolve_call_actor = orig_resolver


def test_edu_heartbeat_missing_room_never_500s_and_livekit_webhook(monkeypatch):
    inst_rows, _ = asyncio.run(_load_seed_actors())
    assert len(inst_rows) >= 1, "Need an institute profile"
    u = inst_rows[0]

    app.dependency_overrides[get_current_user] = lambda: {
        "id": u["uid"],
        "user_id": u["uid"],
        "institute_id": u["inst_id"],
        "role": "super_admin",
        "email": u["email"],
        "full_name": u["full_name"],
        "is_super_admin": True,
        "permissions": [
            "hr_suite.screen.recruitment.view",
            "hr_suite.screen.recruitment.read",
            "hr_suite.screen.overview.view",
        ],
    }
    try:
        with TestClient(app) as client:
            for bad_id in (str(uuid.uuid4()), "not-a-uuid"):
                r = client.post(f"/api/live-classes/{bad_id}/heartbeat", json={})
                assert r.status_code == 200, f"Unexpected {r.status_code}: {r.text}"
                assert r.json().get("session_ended") is True

            boot = client.get("/api/recruitment/bootstrap")
            assert boot.status_code == 200, boot.text
            for k in ("stats", "pipeline", "analytics", "jobs", "candidates", "interviews"):
                assert k in boot.json()["data"]

            secret = "edu-livekit-test-secret-0123456789abcdef"
            payload = {"event": "participant_left", "room": {"name": str(uuid.uuid4())}, "participant": {"identity": str(uuid.uuid4())}}
            raw = json.dumps(payload).encode("utf-8")
            digest = base64.b64encode(hashlib.sha256(raw).digest()).decode("ascii")
            signed_tok = jwt.encode({"iss": "e2e", "sha256": digest}, secret, algorithm="HS256")

            monkeypatch.delenv("TESTING", raising=False)
            monkeypatch.setenv("LIVEKIT_API_SECRET", secret)

            assert client.post("/api/webhooks/livekit", content=raw, headers={"Content-Type": "application/json"}).status_code == 401
            ok = client.post(
                "/api/webhooks/livekit",
                content=raw,
                headers={"Content-Type": "application/json", "Authorization": f"Bearer {signed_tok}"},
            )
            assert ok.status_code == 200, ok.text
            assert ok.json().get("success") is True
    finally:
        app.dependency_overrides.clear()


def test_edu_infra_stats_cached_e2e():
    _, plat_rows = asyncio.run(_load_seed_actors())
    assert len(plat_rows) >= 1
    p_user = plat_rows[0]

    app.dependency_overrides[get_platform_user] = lambda: {
        "id": p_user["uid"],
        "user_id": p_user["uid"],
        "role": "super_admin",
        "is_platform_owner": True,
        "mode": "platform",
        "email": p_user["email"],
    }
    try:
        with TestClient(app) as client:
            r = client.get("/api/platform/compat/admin-institutes/infra/stats")
            assert r.status_code == 200, r.text
            assert r.json().get("success") is True
    finally:
        app.dependency_overrides.clear()
