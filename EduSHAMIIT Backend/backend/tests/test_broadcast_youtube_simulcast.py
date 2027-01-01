"""End-to-end tests for YouTube OAuth, Multi-Account Channels, and Simulcast Egress."""

from contextlib import contextmanager
import sys
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from fastapi.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api import broadcasts  # noqa: E402
from app.main import app  # noqa: E402
from app.middleware.auth import get_current_user, require_institute_id  # noqa: E402
from app.services import supabase_client, youtube_broadcast_service  # noqa: E402

INST_ID = "11111111-1111-4111-8111-111111111111"
USER_ID = "22222222-2222-4222-8222-222222222222"


@contextmanager
def _authed_client():
    app.dependency_overrides[get_current_user] = lambda: {
        "id": USER_ID,
        "email": "teacher@edushamiit.com",
        "full_name": "Host Teacher",
        "role": "super_admin",
    }
    app.dependency_overrides[require_institute_id] = lambda: INST_ID
    for dep in broadcasts.router.dependencies:
        app.dependency_overrides[dep.dependency] = lambda: None
    try:
        with TestClient(app) as client:
            yield client
    finally:
        app.dependency_overrides.clear()


def test_token_encryption_roundtrip():
    cipher = youtube_broadcast_service.encrypt_oauth_token("ya29.test-access-token")
    assert cipher
    assert cipher != "ya29.test-access-token"
    assert youtube_broadcast_service.decrypt_oauth_token(cipher) == "ya29.test-access-token"


def test_youtube_oauth_start_callback_and_multi_account_simulcast(monkeypatch):
    monkeypatch.setattr(
        supabase_client,
        "load_active_vault_secrets_sync",
        lambda: {
            "GOOGLE_CLIENT_ID": "yt-cid.apps.googleusercontent.com",
            "GOOGLE_CLIENT_SECRET": "GOCSPX-yt-secret",
        },
    )

    state_store = {
        "accounts": [
            {
                "id": 201,
                "platformKey": "facebook",
                "platformName": "Facebook Live",
                "accountEmail": "media@edushamiit.com",
                "channelName": "EduSHAMIIT Official Page",
                "channelUrl": "https://facebook.com/edushamiit",
                "serverUrl": "rtmps://live-api-s.facebook.com:443/rtmp/",
                "streamKey": "fb-key-9999",
                "hasStreamKey": True,
                "isConnected": True,
                "isEnabled": True,
                "hasOAuthToken": False,
            }
        ],
        "destinations": [],
        "egress_calls": [],
    }

    async def fake_exec_sql(sql: str, params: tuple = (), fetch: bool = True):
        s = sql.lower()
        if "sp_list_broadcast_platform_accounts" in s:
            return [{"list": list(state_store["accounts"])}]
        if "sp_upsert_broadcast_platform_account" in s:
            acc = {
                "id": 202 + len(state_store["accounts"]),
                "platformKey": params[1],
                "platformName": params[2],
                "accountEmail": params[3],
                "channelName": params[4],
                "externalAccountId": params[5],
                "channelUrl": params[6],
                "serverUrl": params[8],
                "streamKey": params[9] or "",
                "hasStreamKey": bool(params[9]),
                "isConnected": True,
                "isEnabled": True,
                "hasOAuthToken": bool(params[10] or params[11]),
                "accessTokenEnc": params[10] or "",
                "refreshTokenEnc": params[11] or "",
            }
            state_store["accounts"].append(acc)
            return [{"res": {"success": True, "accountId": acc["id"], "channelName": acc["channelName"]}}]
        if "sp_get_broadcast_platform_account_secret" in s:
            aid = int(params[1])
            for a in state_store["accounts"]:
                if a["id"] == aid:
                    return [{"res": {**a, "found": True}}]
            return [{"res": {"found": False}}]
        if "sp_verify_broadcast_ownership" in s:
            return [{"res": {"found": True, "allowed": True}}]
        if "sp_get_broadcast_settings_v2" in s:
            return [{"settings": {"lowLatencyMode": True, "dvrEnabled": True}}]
        if "sp_get_broadcast_join_context" in s:
            active_urls = [
                {
                    **d,
                    "fullRtmpUrl": f"{d['rtmpUrl'].rstrip('/')}/{d['streamKey'].lstrip('/')}",
                }
                for d in state_store["destinations"]
                if d.get("isActive") and d.get("streamKey")
            ]
            return [{
                "ctx": {
                    "found": True,
                    "broadcastId": 10,
                    "title": "All-Classes Broadcast",
                    "description": "Multi-platform live",
                    "privacy": "Public",
                    "status": "live",
                    "streamQuality": "1080p (Full HD)",
                    "livekitRoomName": "studio-bc-10",
                    "rtmpEgressId": "EG_10",
                    "activeRtmpDestinations": active_urls,
                }
            }]
        if "sp_add_broadcast_destination_v3" in s:
            dest = {
                "id": 300 + len(state_store["destinations"]),
                "platformKey": params[2],
                "destinationName": params[3],
                "rtmpUrl": params[4],
                "streamKey": params[5],
                "accountId": params[6] if len(params) > 6 else None,
                "externalBroadcastId": params[7] if len(params) > 7 else None,
                "externalStreamId": params[8] if len(params) > 8 else None,
                "watchUrl": params[9] if len(params) > 9 else None,
                "externalLifecycleStatus": params[10] if len(params) > 10 else "ready",
                "isActive": True,
            }
            state_store["destinations"].append(dest)
            return [{"res": {"success": True, "destinationId": dest["id"]}}]
        if "sp_get_broadcast_external_destinations" in s:
            return [{"list": list(state_store["destinations"])}]
        if "sp_start_broadcast_v2" in s:
            return [{"res": {"success": True, "broadcastId": 10, "status": "live"}}]
        if "sp_update_broadcast_egress_state" in s or "sp_update_destination_external_state" in s:
            return [{"res": {"success": True}}]
        if "sp_stop_broadcast_v2" in s:
            return [{"res": {"success": True, "broadcastId": 10, "status": "ended"}}]
        return [{"res": {"success": True}}]

    monkeypatch.setattr(broadcasts, "exec_sql", fake_exec_sql)
    monkeypatch.setattr(youtube_broadcast_service, "exec_sql", fake_exec_sql)

    async def fake_complete_cb(**kwargs):
        return {
            "success": True,
            "email": "creator@gmail.com",
            "channelsConnected": 1,
            "accounts": [
                await youtube_broadcast_service.exec_sql(
                    "SELECT public.sp_upsert_broadcast_platform_account(...)",
                    (
                        INST_ID,
                        "youtube",
                        "YouTube Live",
                        "creator@gmail.com",
                        "EduSHAMIIT YouTube",
                        "UC_TEST_123",
                        "https://www.youtube.com/channel/UC_TEST_123",
                        "",
                        "rtmp://a.rtmp.youtube.com/live2",
                        None,
                        youtube_broadcast_service.encrypt_oauth_token("ya29.yt"),
                        youtube_broadcast_service.encrypt_oauth_token("1//refresh"),
                    ),
                )
            ],
        }

    monkeypatch.setattr(broadcasts, "complete_youtube_oauth_callback", fake_complete_cb)

    async def fake_provision_yt(**kwargs):
        return {
            "platformKey": "youtube",
            "destinationName": "YouTube · EduSHAMIIT YouTube",
            "rtmpUrl": "rtmp://a.rtmp.youtube.com/live2",
            "streamKey": "yt-auto-key-abc1",
            "externalBroadcastId": "YT_BC_999",
            "externalStreamId": "YT_ST_888",
            "watchUrl": "https://www.youtube.com/watch?v=YT_BC_999",
            "lifecycleStatus": "ready",
        }

    monkeypatch.setattr(broadcasts, "provision_youtube_live_for_broadcast", fake_provision_yt)

    async def fake_egress(institute_id, broadcast_id, room_name, quality, rtmp_destinations):
        state_store["egress_calls"].append(
            [d["fullRtmpUrl"] for d in rtmp_destinations]
        )

    monkeypatch.setattr(broadcasts, "_start_broadcast_egress_task", fake_egress)

    async def fake_update_egress(*args, **kwargs):
        return None

    monkeypatch.setattr(broadcasts, "_update_or_restart_live_egress", fake_update_egress)

    with _authed_client() as client:
        start = client.post(
            "/api/broadcasts/oauth/youtube/start",
            json={"redirectTo": "https://edushamiit.com/admin/live-classes", "popup": True},
            headers={"X-Forwarded-Proto": "https", "Host": "edushamiit.com"},
        )
        assert start.status_code == 200
        auth_url = start.json()["authorizeUrl"]
        parsed = urlparse(auth_url)
        qs = parse_qs(parsed.query)
        assert parsed.netloc == "accounts.google.com"
        assert "https://www.googleapis.com/auth/youtube" in qs["scope"][0]
        assert qs["access_type"] == ["offline"]
        state_token = qs["state"][0]

        cb = client.get(
            f"/api/broadcasts/oauth/youtube/callback?code=auth-code-1&state={state_token}",
            headers={"X-Forwarded-Proto": "https", "Host": "edushamiit.com"},
        )
        assert cb.status_code == 200
        assert "shamiit_yt_oauth" in cb.text

        attach = client.post("/api/broadcasts/10/destinations/attach-all")
        assert attach.status_code == 200
        assert attach.json()["attached"] == 2
        assert len(state_store["destinations"]) == 2
        yt_dest = [d for d in state_store["destinations"] if d["platformKey"] == "youtube"][0]
        assert yt_dest["watchUrl"] == "https://www.youtube.com/watch?v=YT_BC_999"

        go = client.post("/api/broadcasts/10/start")
        assert go.status_code == 200
        assert go.json()["activeDestinationsCount"] == 2
        assert len(state_store["egress_calls"]) == 1
        assert state_store["egress_calls"][0] == [
            "rtmps://live-api-s.facebook.com:443/rtmp/fb-key-9999",
            "rtmp://a.rtmp.youtube.com/live2/yt-auto-key-abc1",
        ]
