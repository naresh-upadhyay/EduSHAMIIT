"""
EduSHAMIIT – Enterprise Live Streaming & Broadcast REST API
Provides full multi-platform live streaming orchestration, destinations sync
(YouTube, Facebook, Teams, Zoom, Custom RTMP), stream lifecycle control (Go Live,
Pause, Resume, Stop, End & Save), scheduling, stream health telemetry, past streams,
viewer analytics, and encoder settings — strictly multi-tenant isolated via
PostgreSQL stored procedures (zero direct SQL in endpoints).
"""
import asyncio
import json
import logging
import os
import time
from urllib.parse import quote, urlparse
import uuid
from typing import Any, Dict, List, Optional

import httpx
from jose import jwt
import psycopg2
from psycopg2.extras import RealDictCursor
from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Query, Request
from fastapi.responses import HTMLResponse, RedirectResponse
from pydantic import BaseModel, Field

from app.config import settings
from app.middleware.auth import get_current_user, require_institute_id, require_module_rbac
from app.api.live_classes import resolve_browser_livekit_url
from app.services.youtube_broadcast_service import (
    PLATFORM_RTMP_DEFAULTS,
    build_youtube_authorize_url,
    complete_youtube_oauth_callback,
    create_youtube_oauth_state,
    get_valid_google_access_token,
    poll_youtube_metrics_for_broadcast,
    provision_youtube_live_for_broadcast,
    resolve_youtube_oauth_config,
    sync_youtube_broadcast_transition,
    verify_youtube_oauth_state,
)

logger = logging.getLogger("broadcasts_api")
public_router = APIRouter()
router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("live_classes.screen.main.view", "notices.screen.main.view", "academic_teacher_portal.screen.live_classes.view", "academic_student_portal.screen.live_classes.view"),
        create_keys=("live_classes.screen.main.create", "notices.screen.main.create", "academic_teacher_portal.screen.live_classes.create"),
        update_keys=("live_classes.screen.main.update", "notices.screen.main.update", "academic_teacher_portal.screen.live_classes.update"),
        delete_keys=("live_classes.screen.main.delete", "notices.screen.main.delete", "academic_teacher_portal.screen.live_classes.delete"),
        block_non_staff_writes=True,
    ))])
def _parse_optional_uuid(val: Optional[str], field_name: str = "id") -> Optional[str]:
    if val is None:
        return None
    s = str(val).strip()
    if not s:
        return None
    try:
        return str(uuid.UUID(s))
    except ValueError:
        raise HTTPException(status_code=400, detail=f"Invalid {field_name} UUID format")


async def exec_sql(sql: str, params: tuple = (), fetch: bool = True):
    """Execute SQL asynchronously using the shared db_pool."""
    from app.services.db_pool import exec_sql as _pooled_exec_sql
    return await _pooled_exec_sql(sql, params, fetch=fetch)


async def _verify_broadcast_ownership(broadcast_id: int, institute_id: str) -> None:
    """Strictly verify broadcast ownership against caller's institute_id via SP."""
    rows = await exec_sql(
        "SELECT public.sp_verify_broadcast_ownership(%s, %s::UUID) AS res;",
        (broadcast_id, institute_id),
    )
    res = rows[0]["res"] if rows else {"found": False, "allowed": False, "message": "Broadcast not found"}
    if not res.get("found"):
        raise HTTPException(status_code=404, detail=res.get("message") or "Broadcast not found")
    if not res.get("allowed"):
        raise HTTPException(
            status_code=403,
            detail=res.get("message") or "Access denied",
        )


async def _verify_destination_ownership(destination_id: int, institute_id: str) -> None:
    """Strictly verify destination ownership against caller's institute_id via SP."""
    rows = await exec_sql(
        "SELECT public.sp_verify_destination_ownership(%s, %s::UUID) AS res;",
        (destination_id, institute_id),
    )
    res = rows[0]["res"] if rows else {"found": False, "allowed": False, "message": "Destination not found"}
    if not res.get("found"):
        raise HTTPException(status_code=404, detail=res.get("message") or "Destination not found")
    if not res.get("allowed"):
        raise HTTPException(
            status_code=403,
            detail=res.get("message") or "Access denied",
        )


# =============================================================================
# Pydantic Request Schemas
# =============================================================================

class CreateBroadcastRequest(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    description: Optional[str] = Field(default="")
    category: str = Field(default="Education")
    privacy: str = Field(default="Public")
    streamQuality: str = Field(default="1080p (Full HD)")
    bitrateMode: str = Field(default="Auto (Recommended)")
    sessionId: Optional[str] = Field(default=None)
    hostName: Optional[str] = Field(default=None)
    meetingMode: Optional[str] = Field(default=None)
    sourceMode: str = Field(default="camera")


class UpdateBroadcastRequest(BaseModel):
    title: Optional[str] = Field(default=None, max_length=255)
    description: Optional[str] = Field(default=None)
    category: Optional[str] = Field(default=None)
    privacy: Optional[str] = Field(default=None)
    streamQuality: Optional[str] = Field(default=None)
    bitrateMode: Optional[str] = Field(default=None)
    sessionId: Optional[str] = Field(default=None)
    classSubject: Optional[str] = Field(default=None)
    meetingMode: Optional[str] = Field(default=None)
    sourceMode: Optional[str] = Field(default=None)
    clearSession: bool = Field(default=False)


class BroadcastMediaStateRequest(BaseModel):
    meetingMode: Optional[str] = Field(default=None)
    sourceMode: Optional[str] = Field(default=None)
    isMicActive: Optional[bool] = Field(default=None)
    isCamActive: Optional[bool] = Field(default=None)
    isScreenActive: Optional[bool] = Field(default=None)
    isWhiteboardActive: Optional[bool] = Field(default=None)


class HeartbeatRequest(BaseModel):
    likeDelta: int = Field(default=0, ge=0, le=50)


class ScheduleBroadcastRequest(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    description: Optional[str] = Field(default="")
    classSubject: str = Field(default="Class 10 - Mathematics")
    scheduledTime: str = Field(...)
    platform: str = Field(default="youtube")
    privacy: str = Field(default="Public")
    quality: str = Field(default="1080p (Full HD)")
    sessionId: Optional[str] = Field(default=None)


class UpdateScheduledBroadcastRequest(BaseModel):
    title: Optional[str] = Field(default=None, max_length=255)
    description: Optional[str] = Field(default=None)
    classSubject: Optional[str] = Field(default=None)
    scheduledTime: Optional[str] = Field(default=None)
    platform: Optional[str] = Field(default=None)
    privacy: Optional[str] = Field(default=None)
    quality: Optional[str] = Field(default=None)


class AddDestinationRequest(BaseModel):
    platformKey: str = Field(..., min_length=1, max_length=64)
    name: str = Field(..., min_length=1, max_length=128)
    rtmpUrl: str = Field(..., min_length=1, max_length=512)
    streamKey: str = Field(default="", max_length=512)


class UpdateDestinationRequest(BaseModel):
    name: str = Field(..., min_length=1, max_length=128)
    rtmpUrl: str = Field(..., min_length=1, max_length=512)
    streamKey: str = Field(default="", max_length=512)


class ToggleDestinationRequest(BaseModel):
    isActive: bool = Field(...)


class UpdateSettingsRequest(BaseModel):
    defaultQuality: str = Field(default="1080p (Full HD)")
    defaultBitrateMode: str = Field(default="Auto (Recommended)")
    defaultPrivacy: str = Field(default="Public")
    defaultCategory: str = Field(default="Education")
    autoRecord: bool = Field(default=True)
    lowLatency: bool = Field(default=True)
    dvrEnabled: bool = Field(default=True)
    chatRelay: bool = Field(default=True)
    customRtmpUrl: str = Field(default="rtmp://live.edushamiit.internal/stream")


class ConnectPlatformAccountRequest(BaseModel):
    platformKey: str = Field(..., min_length=1, max_length=64)
    platformName: Optional[str] = Field(default=None, max_length=128)
    accountEmail: Optional[str] = Field(default=None, max_length=255)
    channelName: str = Field(..., min_length=1, max_length=255)
    channelUrl: Optional[str] = Field(default=None, max_length=500)
    serverUrl: Optional[str] = Field(default=None, max_length=500)
    streamKey: Optional[str] = Field(default="", max_length=512)
    isEnabled: bool = Field(default=True)


class AttachAccountDestinationRequest(BaseModel):
    accountId: int = Field(...)
    title: Optional[str] = Field(default=None, max_length=255)
    description: Optional[str] = Field(default=None)
    privacy: Optional[str] = Field(default=None)
    streamQuality: Optional[str] = Field(default=None)


class YouTubeOAuthStartRequest(BaseModel):
    redirectTo: Optional[str] = Field(default=None)
    popup: bool = Field(default=True)
    loginHint: Optional[str] = Field(default=None)


# =============================================================================
# LiveKit SFU & Egress Helpers
# =============================================================================

def _livekit_creds():
    url = os.environ.get("LIVEKIT_URL", "http://livekit:7880").rstrip("/")
    api_key = os.environ.get("LIVEKIT_API_KEY", "devkey")
    api_secret = (os.environ.get("LIVEKIT_API_SECRET") or "").strip()
    if not api_secret:
        raise HTTPException(status_code=503, detail="LiveKit server secret is not configured")
    return url, api_key, api_secret


def _mint_livekit_admin_jwt(api_key: str, api_secret: str) -> str:
    now = int(time.time())
    return jwt.encode(
        {
            "iss": api_key,
            "sub": "broadcast_backend",
            "video": {"roomCreate": True, "roomAdmin": True, "roomRecord": True},
            "nbf": now - 5,
            "exp": now + 600,
        },
        api_secret,
        algorithm="HS256",
    )


async def _ensure_livekit_room(room_name: str) -> bool:
    url, api_key, api_secret = _livekit_creds()
    admin_jwt = _mint_livekit_admin_jwt(api_key, api_secret)
    headers = {"Authorization": f"Bearer {admin_jwt}", "Content-Type": "application/json"}
    try:
        async with httpx.AsyncClient() as client:
            resp = await client.post(
                f"{url}/twirp/livekit.RoomService/CreateRoom",
                headers=headers,
                json={"name": room_name, "empty_timeout": 900, "max_participants": 300},
                timeout=4.0,
            )
            return resp.status_code == 200
    except Exception as e:
        logger.warning(f"[LiveKit] Ensure studio room failed for {room_name}: {e}")
        return False


async def _wait_for_livekit_publisher(url: str, headers: Dict[str, str], room_name: str, attempts: int = 5) -> None:
    """Wait briefly for the studio WebRTC publisher to join & publish tracks before attaching Egress."""
    for idx in range(max(1, attempts)):
        try:
            async with httpx.AsyncClient() as client:
                resp = await client.post(
                    f"{url}/twirp/livekit.RoomService/ListParticipants",
                    headers=headers,
                    json={"room": room_name},
                    timeout=3.0,
                )
            if resp.status_code == 200:
                parts = resp.json().get("participants") or []
                if any((p.get("tracks") or []) for p in parts):
                    return
        except Exception:
            pass
        if idx < attempts - 1:
            await asyncio.sleep(0.8)


async def _ensure_youtube_destinations_provisioned(
    institute_id: str,
    broadcast_id: int,
    ctx: Dict[str, Any],
) -> List[Dict[str, Any]]:
    """Auto-provision YouTube Live Streams/Broadcasts for active account-linked YouTube destinations if needed."""
    dest_rows = await exec_sql(
        "SELECT public.sp_get_broadcast_external_destinations(%s::UUID, %s) AS list;",
        (institute_id, broadcast_id),
    )
    all_dests = list((dest_rows[0]["list"] if dest_rows else []) or [])
    for d in all_dests:
        if not d.get("isActive"):
            continue
        if (d.get("platformKey") or "").lower() != "youtube":
            continue
        if not d.get("accountId"):
            continue
        has_yt_event = bool(str(d.get("externalBroadcastId") or "").strip()) and bool(str(d.get("streamKey") or "").strip())
        if has_yt_event:
            continue
        try:
            yt_meta = await provision_youtube_live_for_broadcast(
                institute_id=institute_id,
                account_id=int(d["accountId"]),
                title=str(ctx.get("title") or "EduSHAMIIT Live Broadcast"),
                description=str(ctx.get("description") or ""),
                privacy=str(ctx.get("privacy") or "Public"),
                quality=str(ctx.get("streamQuality") or "1080p (Full HD)"),
            )
            await exec_sql(
                "SELECT public.sp_update_destination_external_state(%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s, TRUE, NULL, NULL, NULL);",
                (
                    institute_id,
                    int(d["id"]),
                    yt_meta["rtmpUrl"],
                    yt_meta["streamKey"],
                    yt_meta["externalBroadcastId"],
                    yt_meta["externalStreamId"],
                    yt_meta["watchUrl"],
                    yt_meta["lifecycleStatus"],
                    "ready",
                ),
            )
        except Exception as exc:
            err_msg = getattr(exc, "detail", None) or str(exc)
            logger.warning("[YouTube] Auto-provision skipped for dest %s: %s", d.get("id"), err_msg)
            await exec_sql(
                "SELECT public.sp_update_destination_external_state(%s::UUID, %s, NULL, NULL, NULL, NULL, NULL, %s, %s, FALSE, NULL, NULL, %s);",
                (institute_id, int(d["id"]), "error", "error", str(err_msg)[:240]),
            )

    refreshed = await exec_sql(
        "SELECT public.sp_get_broadcast_join_context(%s::UUID, %s) AS ctx;",
        (institute_id, broadcast_id),
    )
    r_ctx = (refreshed[0]["ctx"] if refreshed else {}) or {}
    return list(r_ctx.get("activeRtmpDestinations") or [])


async def _sync_youtube_transitions_until_live(
    institute_id: str,
    broadcast_id: int,
    rtmp_destinations: List[Dict[str, Any]],
) -> None:
    """Poll bound YouTube ingestion streams briefly until liveBroadcast transitions to live."""
    yt_targets = [
        d for d in rtmp_destinations
        if d.get("accountId") and str(d.get("externalBroadcastId") or "").strip()
    ]
    if not yt_targets:
        return
    pending = {int(d["id"]): d for d in yt_targets}
    for attempt in range(7):
        if not pending:
            return
        await asyncio.sleep(3.0 if attempt > 0 else 2.0)
        done_ids: List[int] = []
        for did, dest in pending.items():
            try:
                life = await sync_youtube_broadcast_transition(
                    institute_id=institute_id,
                    destination=dest,
                    target_status="live",
                )
                if life == "live":
                    done_ids.append(did)
            except Exception:
                pass
        for did in done_ids:
            pending.pop(did, None)


async def _start_broadcast_egress_task(
    institute_id: str,
    broadcast_id: int,
    room_name: str,
    quality: str,
    rtmp_destinations: List[Dict[str, Any]],
) -> None:
    await _ensure_livekit_room(room_name)
    full_urls = [
        str(d.get("fullRtmpUrl") or "").strip()
        for d in rtmp_destinations
        if str(d.get("fullRtmpUrl") or "").strip()
    ]
    if not full_urls:
        try:
            await exec_sql(
                "SELECT public.sp_update_broadcast_egress_state(%s::UUID, %s, NULL, %s, %s, %s, NULL);",
                (institute_id, broadcast_id, "webrtc_live", "Connected", "ready"),
            )
        except Exception:
            pass
        return

    url, api_key, api_secret = _livekit_creds()
    admin_jwt = _mint_livekit_admin_jwt(api_key, api_secret)
    headers = {"Authorization": f"Bearer {admin_jwt}", "Content-Type": "application/json"}
    await _wait_for_livekit_publisher(url, headers, room_name, attempts=5)

    q_low = (quality or "").lower()
    if "4k" in q_low or "2160" in q_low:
        width, height, v_bitrate = (2560, 1440, 6000)
    elif "720" in q_low:
        width, height, v_bitrate = (1280, 720, 2800)
    elif "480" in q_low:
        width, height, v_bitrate = (854, 480, 1500)
    else:
        width, height, v_bitrate = (1920, 1080, 4500)

    egress_payload = {
        "room_name": room_name,
        "layout": "speaker",
        "stream_outputs": [{"protocol": "RTMP", "urls": full_urls}],
        "advanced": {
            "width": width,
            "height": height,
            "framerate": 30,
            "audio_bitrate": 128,
            "video_bitrate": v_bitrate,
            "video_codec": "H264",
        },
    }
    try:
        async with httpx.AsyncClient() as client:
            resp = await client.post(
                f"{url}/twirp/livekit.Egress/StartRoomCompositeEgress",
                headers=headers,
                json=egress_payload,
                timeout=15.0,
            )
            if resp.status_code == 200:
                eg_id = resp.json().get("egress_id") or ""
                await exec_sql(
                    "SELECT public.sp_update_broadcast_egress_state(%s::UUID, %s, %s, %s, %s, %s, NULL);",
                    (institute_id, broadcast_id, eg_id, "rtmp_streaming", "Excellent", "streaming"),
                )
                await _sync_youtube_transitions_until_live(institute_id, broadcast_id, rtmp_destinations)
            else:
                err_txt = resp.text[:180]
                await exec_sql(
                    "SELECT public.sp_update_broadcast_egress_state(%s::UUID, %s, NULL, %s, %s, %s, %s);",
                    (institute_id, broadcast_id, "webrtc_live", "Good", "standby", f"RTMP relay skipped: {err_txt}"),
                )
    except Exception as e:
        try:
            await exec_sql(
                "SELECT public.sp_update_broadcast_egress_state(%s::UUID, %s, NULL, %s, %s, %s, %s);",
                (institute_id, broadcast_id, "webrtc_live", "Good", "standby", f"RTMP relay error: {str(e)[:120]}"),
            )
        except Exception:
            pass


async def _update_or_restart_live_egress(
    institute_id: str,
    broadcast_id: int,
    room_name: str,
    quality: str,
    egress_id: Optional[str],
    add_urls: Optional[List[str]] = None,
    remove_urls: Optional[List[str]] = None,
) -> None:
    """Dynamically add/remove RTMP simulcast targets on an active LiveKit Egress stream."""
    url, api_key, api_secret = _livekit_creds()
    admin_jwt = _mint_livekit_admin_jwt(api_key, api_secret)
    headers = {"Authorization": f"Bearer {admin_jwt}", "Content-Type": "application/json"}

    clean_add = [u.strip() for u in (add_urls or []) if u and u.strip()]
    clean_rem = [u.strip() for u in (remove_urls or []) if u and u.strip()]

    if egress_id and (clean_add or clean_rem):
        try:
            async with httpx.AsyncClient() as client:
                up_resp = await client.post(
                    f"{url}/twirp/livekit.Egress/UpdateStream",
                    headers=headers,
                    json={
                        "egress_id": egress_id,
                        "add_output_urls": clean_add,
                        "remove_output_urls": clean_rem,
                    },
                    timeout=10.0,
                )
                if up_resp.status_code == 200:
                    return
        except Exception as exc:
            logger.debug("[LiveKit] UpdateStream fallback trigger: %s", exc)

    ctx_rows = await exec_sql(
        "SELECT public.sp_get_broadcast_join_context(%s::UUID, %s) AS ctx;",
        (institute_id, broadcast_id),
    )
    ctx = (ctx_rows[0]["ctx"] if ctx_rows else {}) or {}
    rtmp_dests = list(ctx.get("activeRtmpDestinations") or [])
    try:
        async with httpx.AsyncClient() as client:
            list_resp = await client.post(
                f"{url}/twirp/livekit.Egress/ListEgress",
                headers=headers,
                json={"room_name": room_name},
                timeout=5.0,
            )
            if list_resp.status_code == 200:
                for eg in list_resp.json().get("items", []):
                    eg_id = eg.get("egress_id")
                    if eg_id:
                        await client.post(
                            f"{url}/twirp/livekit.Egress/StopEgress",
                            headers=headers,
                            json={"egress_id": eg_id},
                            timeout=5.0,
                        )
    except Exception:
        pass
    await _start_broadcast_egress_task(institute_id, broadcast_id, room_name, quality, rtmp_dests)


async def _stop_broadcast_egress(institute_id: str, broadcast_id: int, room_name: Optional[str]) -> None:
    if room_name:
        url, api_key, api_secret = _livekit_creds()
        admin_jwt = _mint_livekit_admin_jwt(api_key, api_secret)
        headers = {"Authorization": f"Bearer {admin_jwt}", "Content-Type": "application/json"}
        try:
            async with httpx.AsyncClient() as client:
                list_resp = await client.post(
                    f"{url}/twirp/livekit.Egress/ListEgress",
                    headers=headers,
                    json={"room_name": room_name},
                    timeout=5.0,
                )
                if list_resp.status_code == 200:
                    for eg in list_resp.json().get("items", []):
                        eg_id = eg.get("egress_id")
                        if eg_id:
                            await client.post(
                                f"{url}/twirp/livekit.Egress/StopEgress",
                                headers=headers,
                                json={"egress_id": eg_id},
                                timeout=5.0,
                            )
        except Exception as e:
            logger.warning(f"[LiveKit] Stop broadcast egress notice: {e}")
    try:
        dest_rows = await exec_sql(
            "SELECT public.sp_get_broadcast_external_destinations(%s::UUID, %s) AS list;",
            (institute_id, broadcast_id),
        )
        for d in ((dest_rows[0]["list"] if dest_rows else []) or []):
            if (d.get("platformKey") or "").lower() == "youtube" and d.get("accountId") and d.get("externalBroadcastId"):
                try:
                    await sync_youtube_broadcast_transition(
                        institute_id=institute_id,
                        destination=d,
                        target_status="complete",
                    )
                except Exception:
                    pass
    except Exception:
        pass
    try:
        await exec_sql(
            "SELECT public.sp_update_broadcast_egress_state(%s::UUID, %s, NULL, %s, %s, %s, NULL);",
            (institute_id, broadcast_id, "idle", "Offline", "ready"),
        )
    except Exception:
        pass


def _resolve_request_origin(request: Request) -> str:
    xf_proto = (request.headers.get("x-forwarded-proto") or "").split(",")[0].strip().lower()
    xf_host = (request.headers.get("x-forwarded-host") or "").split(",")[0].strip()
    if xf_proto and xf_host:
        return f"{xf_proto}://{xf_host}".rstrip("/")
    origin = (request.headers.get("origin") or "").strip().rstrip("/")
    if origin.startswith("http://") or origin.startswith("https://"):
        return origin
    return str(request.base_url).rstrip("/")


# =============================================================================
# Connected Platform Accounts & Google / YouTube OAuth Endpoints
# =============================================================================

@router.get("/accounts")
async def list_connected_accounts(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """List all connected multi-platform streaming accounts and YouTube OAuth readiness."""
    try:
        rows = await exec_sql(
            "SELECT public.sp_list_broadcast_platform_accounts(%s::UUID) AS list;",
            (institute_id,),
        )
        accounts = (rows[0]["list"] if rows else []) or []
        cfg = resolve_youtube_oauth_config()
        return {
            "success": True,
            "oauthConfigured": bool(cfg["enabled"]),
            "accounts": accounts,
        }
    except Exception as e:
        logger.error(f"Error listing connected accounts: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/accounts")
async def connect_manual_platform_account(
    payload: ConnectPlatformAccountRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Save or connect an additional multi-platform account (YouTube/Facebook/Twitch/LinkedIn/Zoom/Teams/RTMP)."""
    try:
        plat = payload.platformKey.strip().lower()
        default_url = PLATFORM_RTMP_DEFAULTS.get(plat, PLATFORM_RTMP_DEFAULTS["custom_rtmp"])
        server_url = (payload.serverUrl or "").strip() or default_url
        user_uuid = _parse_optional_uuid(user.get("id"), "user_id")
        ext_id = f"manual:{plat}:{(payload.accountEmail or payload.channelName).strip().lower()}"
        rows = await exec_sql(
            "SELECT public.sp_upsert_broadcast_platform_account("
            "%s::UUID, %s, %s, %s, %s, %s, %s, NULL, %s, %s, NULL, NULL, NULL, NULL, %s::UUID, %s, %s, NULL, %s::jsonb"
            ") AS res;",
            (
                institute_id,
                plat,
                (payload.platformName or plat.replace("_", " ").title()).strip(),
                (payload.accountEmail or "").strip() or None,
                payload.channelName.strip(),
                ext_id,
                (payload.channelUrl or "").strip() or None,
                server_url,
                (payload.streamKey or "").strip() or None,
                user_uuid,
                True,
                payload.isEnabled,
                json.dumps({"manual": True}),
            ),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error connecting manual platform account: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.delete("/accounts/{account_id:int}")
async def disconnect_platform_account(
    account_id: int,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Disconnect a saved multi-platform streaming account."""
    try:
        rows = await exec_sql(
            "SELECT public.sp_delete_broadcast_platform_account(%s::UUID, %s) AS res;",
            (institute_id, account_id),
        )
        res = rows[0]["res"] if rows else {"success": False}
        if not res.get("success"):
            raise HTTPException(status_code=404, detail=res.get("message") or "Account not found")
        return res
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error deleting account {account_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/oauth/youtube/start")
async def start_youtube_oauth(
    payload: YouTubeOAuthStartRequest,
    request: Request,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Generate a Google OAuth 2.0 authorization URL with YouTube Live scopes."""
    cfg = resolve_youtube_oauth_config()
    if not cfg["enabled"]:
        raise HTTPException(
            status_code=503,
            detail=(
                "Google / YouTube OAuth client credentials are not configured yet. "
                "Add GOOGLE_CLIENT_ID and GOOGLE_CLIENT_SECRET (or YOUTUBE_CLIENT_ID / YOUTUBE_CLIENT_SECRET) in System Config -> Vault Secrets."
            ),
        )

    origin = _resolve_request_origin(request)
    callback_url = cfg.get("redirect_uri") or f"{origin}/api/broadcasts/oauth/youtube/callback"
    redirect_to = (payload.redirectTo or "").strip() or f"{origin}/admin/live-classes"
    parsed_redir = urlparse(redirect_to)
    if parsed_redir.scheme not in ("http", "https"):
        redirect_to = f"{origin}/admin/live-classes"

    state_token = create_youtube_oauth_state(
        institute_id=institute_id,
        user_id=str(user.get("id") or ""),
        redirect_to=redirect_to,
        callback_url=callback_url,
        popup=payload.popup,
    )
    authorize_url = build_youtube_authorize_url(
        client_id=cfg["client_id"],
        callback_url=callback_url,
        state_token=state_token,
        login_hint=payload.loginHint or str(user.get("email") or ""),
    )
    return {
        "success": True,
        "authorizeUrl": authorize_url,
        "callbackUrl": callback_url,
    }


@public_router.get("/oauth/youtube/callback")
async def youtube_oauth_callback(
    request: Request,
    code: str = "",
    state: str = "",
    error: str = "",
):
    """Public Google OAuth callback endpoint validated via HMAC-signed state JWT."""
    origin = _resolve_request_origin(request)
    fallback_redirect = f"{origin}/admin/live-classes"

    def _popup_or_redirect(target_url: str, status_ok: bool, msg: str, email: str = "", count: int = 0, popup_mode: bool = True):
        if popup_mode:
            payload_json = json.dumps({
                "type": "shamiit_yt_oauth",
                "success": status_ok,
                "message": msg,
                "email": email,
                "channelsConnected": count,
            })
            safe_target = json.dumps(target_url)
            safe_msg = (msg or "").replace("<", "&lt;").replace(">", "&gt;")
            html = f"""<!doctype html>
<html><head><meta charset="utf-8"><title>YouTube Connection</title></head>
<body style="font-family:system-ui,sans-serif;background:#0f172a;color:#f8fafc;display:flex;align-items:center;justify-content:center;height:100vh;margin:0">
  <div style="text-align:center;max-width:420px;padding:28px;border-radius:16px;background:#1e293b;border:1px solid #334155">
    <h2 style="margin:0 0 10px 0">{'YouTube Connected' if status_ok else 'Connection Notice'}</h2>
    <p style="color:#cbd5e1;font-size:14px;line-height:1.5">{safe_msg}</p>
    <p style="color:#94a3b8;font-size:12px">Returning to Studio...</p>
  </div>
  <script>
    try {{
      var data = {payload_json};
      if (window.opener && !window.opener.closed) {{
        window.opener.postMessage(data, "*");
        setTimeout(function() {{ window.close(); }}, 350);
      }} else {{
        window.location.replace({safe_target});
      }}
    }} catch (e) {{
      window.location.replace({safe_target});
    }}
  </script>
</body></html>"""
            return HTMLResponse(content=html, status_code=200)
        return RedirectResponse(url=target_url, status_code=302)

    if not state:
        return _popup_or_redirect(fallback_redirect, False, "Missing OAuth state parameter.", popup_mode=False)

    try:
        st = verify_youtube_oauth_state(state)
    except HTTPException as exc:
        return _popup_or_redirect(fallback_redirect, False, str(exc.detail), popup_mode=False)

    redirect_to = st.get("redirect_to") or fallback_redirect
    callback_url = st.get("callback_url") or f"{origin}/api/broadcasts/oauth/youtube/callback"
    popup_mode = bool(st.get("popup", True))
    sep = "&" if "?" in redirect_to else "?"

    if error:
        target = f"{redirect_to}{sep}yt_oauth=error&yt_msg={quote(error, safe='')}"
        return _popup_or_redirect(target, False, f"Google authorization cancelled: {error}", popup_mode=popup_mode)
    if not code:
        target = f"{redirect_to}{sep}yt_oauth=error&yt_msg=missing_code"
        return _popup_or_redirect(target, False, "Google did not return an authorization code.", popup_mode=popup_mode)

    try:
        res = await complete_youtube_oauth_callback(
            code=code,
            callback_url=callback_url,
            institute_id=st["institute_id"],
            user_id=st.get("user_id") or None,
        )
        msg = res.get("warning") or f"Connected {res.get('channelsConnected', 0)} YouTube channel(s) for {res.get('email', 'Google account')}."
        target = f"{redirect_to}{sep}yt_oauth=connected&yt_email={quote(str(res.get('email') or ''), safe='')}"
        return _popup_or_redirect(
            target,
            True,
            msg,
            email=str(res.get("email") or ""),
            count=int(res.get("channelsConnected") or 0),
            popup_mode=popup_mode,
        )
    except HTTPException as exc:
        target = f"{redirect_to}{sep}yt_oauth=error&yt_msg={quote(str(exc.detail), safe='')}"
        return _popup_or_redirect(target, False, str(exc.detail), popup_mode=popup_mode)
    except Exception as exc:
        logger.exception("YouTube OAuth callback failure: %s", exc)
        target = f"{redirect_to}{sep}yt_oauth=error&yt_msg=callback_failed"
        return _popup_or_redirect(target, False, "Failed to finalize YouTube connection.", popup_mode=popup_mode)


# =============================================================================
# Overview & Active Broadcast Endpoints
# =============================================================================

@router.get("/overview")
async def get_streaming_overview(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch complete institute-isolated live streaming overview."""
    try:
        rows = await exec_sql(
            "SELECT public.sp_get_streaming_overview(%s::UUID) AS data;",
            (institute_id,),
        )
        if not rows or not rows[0].get("data"):
            return {
                "activeBroadcast": None,
                "destinations": [],
                "analyticsPoints": [],
                "scheduledBroadcasts": [],
                "liveSessions": [],
            }
        return rows[0]["data"]
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error fetching streaming overview: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/create")
async def create_broadcast(
    payload: CreateBroadcastRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Create a new broadcast session scoped to the caller's institute."""
    try:
        sess_uuid = _parse_optional_uuid(payload.sessionId, "sessionId")
        host_name = payload.hostName or user.get("full_name") or user.get("name") or "Class Host"
        rows = await exec_sql(
            "SELECT public.sp_create_broadcast(%s::UUID, %s, %s, %s, %s, %s, %s, %s::UUID, %s, %s, %s) AS res;",
            (
                institute_id,
                payload.title.strip(),
                payload.description or "",
                payload.category,
                payload.privacy,
                payload.streamQuality,
                payload.bitrateMode,
                sess_uuid,
                host_name,
                payload.meetingMode,
                payload.sourceMode,
            ),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error creating broadcast: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.put("/{broadcast_id:int}")
async def update_broadcast(
    broadcast_id: int,
    payload: UpdateBroadcastRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Update broadcast setup metadata or linked live class session."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        sess_uuid = _parse_optional_uuid(payload.sessionId, "sessionId")
        rows = await exec_sql(
            "SELECT public.sp_update_broadcast(%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s::UUID, %s, %s, %s, %s) AS res;",
            (
                institute_id,
                broadcast_id,
                payload.title.strip() if payload.title is not None else None,
                payload.description,
                payload.category,
                payload.privacy,
                payload.streamQuality,
                payload.bitrateMode,
                sess_uuid,
                payload.classSubject,
                payload.meetingMode,
                payload.sourceMode,
                payload.clearSession,
            ),
        )
        res = rows[0]["res"] if rows else {"success": False}
        if not res.get("success"):
            raise HTTPException(status_code=400, detail=res.get("message") or "Update failed")
        return res
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error updating broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/{broadcast_id}/livekit-token")
@router.post("/{broadcast_id}/livekit-token")
async def get_broadcast_livekit_token(
    broadcast_id: int,
    request: Request,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Issue a tenant-isolated LiveKit WebRTC token for hosting or watching a studio broadcast (online or offline classroom)."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        ctx_rows = await exec_sql(
            "SELECT public.sp_get_broadcast_join_context(%s::UUID, %s) AS ctx;",
            (institute_id, broadcast_id),
        )
        ctx = ctx_rows[0]["ctx"] if ctx_rows else {}
        if not ctx.get("found"):
            raise HTTPException(status_code=404, detail="Broadcast not found")

        room_name = str(ctx.get("livekitRoomName") or f"studio-bc-{broadcast_id}")
        await _ensure_livekit_room(room_name)

        _, api_key, api_secret = _livekit_creds()
        role = str(user.get("role") or "teacher").strip().lower()
        can_publish = role in ("super_admin", "admin", "teacher", "staff", "host", "manager")
        identity = str(user.get("id") or f"user-{broadcast_id}")
        name = str(user.get("full_name") or user.get("name") or "Class Host")

        now = int(time.time())
        claims = {
            "iss": api_key,
            "sub": identity,
            "name": name,
            "video": {
                "roomJoin": True,
                "room": room_name,
                "canPublish": can_publish,
                "canSubscribe": True,
                "canPublishData": True,
                "canPublishSources": ["camera", "microphone", "screen_share"],
                "canUpdateOwnMetadata": True,
                "roomAdmin": can_publish,
                "roomCreate": can_publish,
            },
            "metadata": role,
            "nbf": now - 10,
            "exp": now + 6 * 3600,
        }
        lk_token = jwt.encode(claims, api_secret, algorithm="HS256")
        return {
            "success": True,
            "token": lk_token,
            "livekit_url": resolve_browser_livekit_url(request),
            "room_name": room_name,
            "broadcastId": broadcast_id,
            "meetingMode": ctx.get("meetingMode", "online"),
            "sourceMode": ctx.get("sourceMode", "camera"),
            "identity": identity,
            "name": name,
            "role": role,
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error generating broadcast LiveKit token {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.put("/{broadcast_id}/media-state")
async def update_broadcast_media_state(
    broadcast_id: int,
    payload: BroadcastMediaStateRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Persist real active studio source mode (camera/screen/whiteboard) and mic/cam state."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_update_broadcast_media_state(%s::UUID, %s, %s, %s, %s, %s, %s, %s) AS res;",
            (
                institute_id,
                broadcast_id,
                payload.meetingMode,
                payload.sourceMode,
                payload.isMicActive,
                payload.isCamActive,
                payload.isScreenActive,
                payload.isWhiteboardActive,
            ),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error updating media state {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id:int}/start")
async def start_broadcast(
    broadcast_id: int,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Start broadcast (Go Live), auto-provision any connected YouTube targets, and start LiveKit RTMP Egress."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_start_broadcast_v2(%s::UUID, %s) AS res;",
            (institute_id, broadcast_id),
        )
        res = rows[0]["res"] if rows else {"success": False}
        if res.get("success"):
            ctx_rows = await exec_sql(
                "SELECT public.sp_get_broadcast_join_context(%s::UUID, %s) AS ctx;",
                (institute_id, broadcast_id),
            )
            ctx = (ctx_rows[0]["ctx"] if ctx_rows else {}) or {}
            room_name = str(ctx.get("livekitRoomName") or f"studio-bc-{broadcast_id}")
            quality = str(ctx.get("streamQuality") or "1080p (Full HD)")
            rtmp_dests = await _ensure_youtube_destinations_provisioned(institute_id, broadcast_id, ctx)
            res["livekitRoomName"] = room_name
            res["activeDestinationsCount"] = len(rtmp_dests)
            background_tasks.add_task(
                _start_broadcast_egress_task,
                institute_id,
                broadcast_id,
                room_name,
                quality,
                rtmp_dests,
            )
        return res
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error starting broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id}/pause")
async def pause_broadcast(
    broadcast_id: int,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Pause live broadcast."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_pause_broadcast_v2(%s::UUID, %s) AS res;",
            (institute_id, broadcast_id),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error pausing broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id}/resume")
async def resume_broadcast(
    broadcast_id: int,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Resume paused broadcast."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_resume_broadcast_v2(%s::UUID, %s) AS res;",
            (institute_id, broadcast_id),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error resuming broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id:int}/stop")
async def stop_broadcast(
    broadcast_id: int,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Stop live broadcast immediately, then terminate active Egress relays and YouTube events in background."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        ctx_rows = await exec_sql(
            "SELECT public.sp_get_broadcast_join_context(%s::UUID, %s) AS ctx;",
            (institute_id, broadcast_id),
        )
        room_name = (ctx_rows[0]["ctx"] or {}).get("livekitRoomName") if ctx_rows else None
        rows = await exec_sql(
            "SELECT public.sp_stop_broadcast_v2(%s::UUID, %s) AS res;",
            (institute_id, broadcast_id),
        )
        res = rows[0]["res"] if rows else {"success": False}
        if res.get("success"):
            await exec_sql(
                "SELECT public.sp_update_broadcast_egress_state(%s::UUID, %s, NULL, %s, %s, %s, NULL);",
                (institute_id, broadcast_id, "idle", "Offline", "ready"),
            )
            background_tasks.add_task(_stop_broadcast_egress, institute_id, broadcast_id, room_name)
        return res
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error stopping broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id:int}/end-and-save")
async def end_and_save_broadcast(
    broadcast_id: int,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """End broadcast immediately, persist archive entry, and stop LiveKit Egress + YouTube in background."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        ctx_rows = await exec_sql(
            "SELECT public.sp_get_broadcast_join_context(%s::UUID, %s) AS ctx;",
            (institute_id, broadcast_id),
        )
        room_name = (ctx_rows[0]["ctx"] or {}).get("livekitRoomName") if ctx_rows else None
        user_uuid = _parse_optional_uuid(user.get("id"), "user_id")
        rows = await exec_sql(
            "SELECT public.sp_end_and_save_broadcast(%s::UUID, %s, %s::UUID) AS res;",
            (institute_id, broadcast_id, user_uuid),
        )
        res = rows[0]["res"] if rows else {"success": False}
        if res.get("success"):
            await exec_sql(
                "SELECT public.sp_update_broadcast_egress_state(%s::UUID, %s, NULL, %s, %s, %s, NULL);",
                (institute_id, broadcast_id, "idle", "Offline", "ready"),
            )
            background_tasks.add_task(_stop_broadcast_egress, institute_id, broadcast_id, room_name)
        return res
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error ending and saving broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id:int}/heartbeat")
async def record_broadcast_heartbeat(
    broadcast_id: int,
    background_tasks: BackgroundTasks,
    payload: HeartbeatRequest = HeartbeatRequest(),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Persist real elapsed duration, viewer engagement sample, or reaction like, plus sync YouTube metrics."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        background_tasks.add_task(poll_youtube_metrics_for_broadcast, institute_id, broadcast_id)
        rows = await exec_sql(
            "SELECT public.sp_record_broadcast_heartbeat(%s::UUID, %s, %s) AS res;",
            (institute_id, broadcast_id, payload.likeDelta),
        )
        res = (rows[0]["res"] if rows else None) or {"success": False}
        if res.get("success"):
            ext_rows = await exec_sql(
                "SELECT public.sp_get_broadcast_external_destinations(%s::UUID, %s) AS list;",
                (institute_id, broadcast_id),
            )
            res["destinations"] = (ext_rows[0]["list"] if ext_rows else []) or []
        return res
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error recording heartbeat for broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


# =============================================================================
# Destinations (Multi-Platform RTMP & One-Click Account Binding) Endpoints
# =============================================================================

@router.post("/{broadcast_id:int}/destinations/from-account")
async def attach_account_destination(
    broadcast_id: int,
    payload: AttachAccountDestinationRequest,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Attach a connected account to this broadcast (auto-creating YouTube Live Stream+Broadcast if YouTube OAuth)."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        acc_rows = await exec_sql(
            "SELECT public.sp_get_broadcast_platform_account_secret(%s::UUID, %s) AS res;",
            (institute_id, payload.accountId),
        )
        acc = (acc_rows[0]["res"] if acc_rows else None) or {"found": False}
        if not acc.get("found"):
            raise HTTPException(status_code=404, detail="Connected streaming account not found.")

        ctx_rows = await exec_sql(
            "SELECT public.sp_get_broadcast_join_context(%s::UUID, %s) AS ctx;",
            (institute_id, broadcast_id),
        )
        ctx = (ctx_rows[0]["ctx"] if ctx_rows else {}) or {}

        plat = str(acc.get("platformKey") or "custom_rtmp").lower()
        has_oauth = bool(str(acc.get("refreshTokenEnc") or acc.get("accessTokenEnc") or "").strip())

        ext_bid = None
        ext_sid = None
        watch_url = acc.get("channelUrl") or None
        lifecycle = "ready"
        dest_name = str(acc.get("channelName") or acc.get("platformName") or plat.title())
        rtmp_url = str(acc.get("serverUrl") or PLATFORM_RTMP_DEFAULTS.get(plat, PLATFORM_RTMP_DEFAULTS["custom_rtmp"]))
        stream_key = str(acc.get("streamKey") or "")

        if plat == "youtube" and has_oauth:
            s_rows = await exec_sql(
                "SELECT public.sp_get_broadcast_settings_v2(%s::UUID) AS settings;",
                (institute_id,),
            )
            b_set = (s_rows[0]["settings"] if s_rows else {}) or {}
            yt_meta = await provision_youtube_live_for_broadcast(
                institute_id=institute_id,
                account_id=payload.accountId,
                title=payload.title or str(ctx.get("title") or "EduSHAMIIT Live Broadcast"),
                description=payload.description or str(ctx.get("description") or ""),
                privacy=payload.privacy or str(ctx.get("privacy") or "Public"),
                quality=payload.streamQuality or str(ctx.get("streamQuality") or "1080p (Full HD)"),
                low_latency=bool(b_set.get("lowLatencyMode", True)),
                dvr_enabled=bool(b_set.get("dvrEnabled", True)),
            )
            dest_name = yt_meta["destinationName"]
            rtmp_url = yt_meta["rtmpUrl"]
            stream_key = yt_meta["streamKey"]
            ext_bid = yt_meta["externalBroadcastId"]
            ext_sid = yt_meta["externalStreamId"]
            watch_url = yt_meta["watchUrl"]
            lifecycle = yt_meta["lifecycleStatus"]

        add_rows = await exec_sql(
            "SELECT public.sp_add_broadcast_destination_v3(%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s) AS res;",
            (
                institute_id,
                broadcast_id,
                plat,
                dest_name,
                rtmp_url,
                stream_key,
                payload.accountId,
                ext_bid,
                ext_sid,
                watch_url,
                lifecycle,
            ),
        )
        res = (add_rows[0]["res"] if add_rows else None) or {"success": False}
        if res.get("success") and str(ctx.get("status") or "").lower() == "live" and stream_key:
            full_url = f"{rtmp_url.rstrip('/')}/{stream_key.lstrip('/')}"
            background_tasks.add_task(
                _update_or_restart_live_egress,
                institute_id,
                broadcast_id,
                str(ctx.get("livekitRoomName") or f"studio-bc-{broadcast_id}"),
                str(ctx.get("streamQuality") or "1080p (Full HD)"),
                ctx.get("rtmpEgressId"),
                add_urls=[full_url],
            )
        if watch_url:
            res["watchUrl"] = watch_url
        return res
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error attaching account destination {payload.accountId} to broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id:int}/destinations/attach-all")
async def attach_all_connected_accounts(
    broadcast_id: int,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Attach all enabled connected accounts across platforms for simultaneous simulcasting."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        acc_rows = await exec_sql(
            "SELECT public.sp_list_broadcast_platform_accounts(%s::UUID) AS list;",
            (institute_id,),
        )
        accounts = [a for a in ((acc_rows[0]["list"] if acc_rows else []) or []) if a.get("isEnabled", True)]
        if not accounts:
            return {"success": True, "attached": 0, "errors": [], "message": "No connected accounts found."}

        attached = 0
        errors: List[str] = []
        for acc in accounts:
            try:
                await attach_account_destination(
                    broadcast_id=broadcast_id,
                    payload=AttachAccountDestinationRequest(accountId=int(acc["id"])),
                    background_tasks=background_tasks,
                    user=user,
                    institute_id=institute_id,
                )
                attached += 1
            except HTTPException as exc:
                errors.append(f"{acc.get('channelName')}: {exc.detail}")
            except Exception as exc:
                errors.append(f"{acc.get('channelName')}: {exc}")

        return {
            "success": attached > 0 or not errors,
            "attached": attached,
            "errors": errors,
            "message": f"Prepared {attached} simulcast destination(s)" + (f" ({len(errors)} notice)" if errors else ""),
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error attaching all accounts for broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/destinations/{destination_id:int}/toggle")
async def toggle_destination(
    destination_id: int,
    payload: ToggleDestinationRequest,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Enable or disable streaming to a destination, updating LiveKit RTMP Egress live if active."""
    try:
        await _verify_destination_ownership(destination_id, institute_id)
        det_rows = await exec_sql(
            "SELECT public.sp_get_destination_detail(%s::UUID, %s) AS det;",
            (institute_id, destination_id),
        )
        det = (det_rows[0]["det"] if det_rows else {}) or {}

        rows = await exec_sql(
            "SELECT public.sp_toggle_destination_v2(%s::UUID, %s, %s) AS res;",
            (institute_id, destination_id, payload.isActive),
        )
        res = rows[0]["res"] if rows else {"success": False}
        if res.get("success") and str(det.get("broadcastStatus") or "").lower() == "live":
            full_url = str(det.get("fullRtmpUrl") or "").strip()
            has_key = bool(str(det.get("streamKey") or "").strip())
            if full_url and has_key:
                background_tasks.add_task(
                    _update_or_restart_live_egress,
                    institute_id,
                    int(det["broadcastId"]),
                    str(det["livekitRoomName"]),
                    str(det.get("streamQuality") or "1080p (Full HD)"),
                    det.get("rtmpEgressId"),
                    add_urls=[full_url] if payload.isActive else None,
                    remove_urls=[full_url] if not payload.isActive else None,
                )
        return res
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error toggling destination {destination_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id:int}/destinations")
async def add_destination(
    broadcast_id: int,
    payload: AddDestinationRequest,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Add a new external platform destination for broadcast."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_add_broadcast_destination_v3(%s::UUID, %s, %s, %s, %s, %s) AS res;",
            (
                institute_id,
                broadcast_id,
                payload.platformKey.strip(),
                payload.name.strip(),
                payload.rtmpUrl.strip(),
                payload.streamKey.strip(),
            ),
        )
        res = rows[0]["res"] if rows else {"success": False}
        if res.get("success") and payload.streamKey.strip():
            ctx_rows = await exec_sql(
                "SELECT public.sp_get_broadcast_join_context(%s::UUID, %s) AS ctx;",
                (institute_id, broadcast_id),
            )
            ctx = (ctx_rows[0]["ctx"] if ctx_rows else {}) or {}
            if str(ctx.get("status") or "").lower() == "live":
                full_url = f"{payload.rtmpUrl.strip().rstrip('/')}/{payload.streamKey.strip().lstrip('/')}"
                background_tasks.add_task(
                    _update_or_restart_live_egress,
                    institute_id,
                    broadcast_id,
                    str(ctx.get("livekitRoomName") or f"studio-bc-{broadcast_id}"),
                    str(ctx.get("streamQuality") or "1080p (Full HD)"),
                    ctx.get("rtmpEgressId"),
                    add_urls=[full_url],
                )
        return res
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error adding destination to broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.put("/destinations/{destination_id:int}")
async def update_destination(
    destination_id: int,
    payload: UpdateDestinationRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Update RTMP endpoint URL, name, and stream key for an existing destination."""
    try:
        await _verify_destination_ownership(destination_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_update_broadcast_destination(%s::UUID, %s, %s, %s, %s) AS res;",
            (
                institute_id,
                destination_id,
                payload.name.strip(),
                payload.rtmpUrl.strip(),
                payload.streamKey.strip(),
            ),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error updating destination {destination_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/destinations/{destination_id:int}/test")
async def test_destination(
    destination_id: int,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Validate destination RTMP URL, stream key, and live OAuth token health."""
    try:
        await _verify_destination_ownership(destination_id, institute_id)
        det_rows = await exec_sql(
            "SELECT public.sp_get_destination_detail(%s::UUID, %s) AS det;",
            (institute_id, destination_id),
        )
        det = (det_rows[0]["det"] if det_rows else {}) or {}
        if det.get("accountId") and (det.get("platformKey") or "").lower() == "youtube":
            await get_valid_google_access_token(institute_id, int(det["accountId"]))
            if not det.get("externalBroadcastId"):
                return {
                    "success": True,
                    "connected": True,
                    "message": "Google OAuth token verified! YouTube Live stream will be auto-created when going live.",
                }

        rows = await exec_sql(
            "SELECT public.sp_test_broadcast_destination(%s::UUID, %s) AS res;",
            (institute_id, destination_id),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error testing destination {destination_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.delete("/destinations/{destination_id:int}")
async def delete_destination(
    destination_id: int,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Delete a configured broadcast destination and detach it from live RTMP Egress if active."""
    try:
        await _verify_destination_ownership(destination_id, institute_id)
        det_rows = await exec_sql(
            "SELECT public.sp_get_destination_detail(%s::UUID, %s) AS det;",
            (institute_id, destination_id),
        )
        det = (det_rows[0]["det"] if det_rows else {}) or {}
        rows = await exec_sql(
            "SELECT public.sp_delete_broadcast_destination(%s::UUID, %s) AS res;",
            (institute_id, destination_id),
        )
        res = rows[0]["res"] if rows else {"success": False}
        if res.get("success") and str(det.get("broadcastStatus") or "").lower() == "live" and det.get("isActive"):
            full_url = str(det.get("fullRtmpUrl") or "").strip()
            if full_url and det.get("streamKey"):
                background_tasks.add_task(
                    _update_or_restart_live_egress,
                    institute_id,
                    int(det["broadcastId"]),
                    str(det["livekitRoomName"]),
                    str(det.get("streamQuality") or "1080p (Full HD)"),
                    det.get("rtmpEgressId"),
                    remove_urls=[full_url],
                )
        return res
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error deleting destination {destination_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


# =============================================================================
# Scheduled Broadcasts Endpoints
# =============================================================================

@router.get("/scheduled")
async def get_scheduled_broadcasts(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch all upcoming scheduled broadcasts for caller's institute."""
    try:
        rows = await exec_sql(
            "SELECT public.sp_get_scheduled_broadcasts_v2(%s::UUID) AS list;",
            (institute_id,),
        )
        return rows[0]["list"] if rows else []
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error fetching scheduled broadcasts: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/schedule")
async def schedule_broadcast(
    payload: ScheduleBroadcastRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Schedule a future live stream broadcast."""
    try:
        sess_uuid = _parse_optional_uuid(payload.sessionId, "sessionId")
        rows = await exec_sql(
            "SELECT public.sp_schedule_broadcast_v2(%s::UUID, %s, %s, %s, %s::timestamptz, %s, %s, %s, %s::UUID) AS res;",
            (
                institute_id,
                payload.title.strip(),
                payload.description or "",
                payload.classSubject.strip(),
                payload.scheduledTime,
                payload.platform,
                payload.privacy,
                payload.quality,
                sess_uuid,
            ),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error scheduling broadcast: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.put("/scheduled/{broadcast_id}")
async def update_scheduled_broadcast(
    broadcast_id: int,
    payload: UpdateScheduledBroadcastRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Edit an existing scheduled broadcast."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_update_scheduled_broadcast(%s::UUID, %s, %s, %s, %s, %s::timestamptz, %s, %s, %s) AS res;",
            (
                institute_id,
                broadcast_id,
                payload.title.strip() if payload.title is not None else None,
                payload.description,
                payload.classSubject,
                payload.scheduledTime,
                payload.platform,
                payload.privacy,
                payload.quality,
            ),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error updating scheduled broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/scheduled/{broadcast_id:int}/go-live")
async def go_live_scheduled_broadcast(
    broadcast_id: int,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Promote a scheduled broadcast directly into active Live streaming and start RTMP Egress."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_go_live_scheduled_broadcast(%s::UUID, %s) AS res;",
            (institute_id, broadcast_id),
        )
        res = rows[0]["res"] if rows else {"success": False}
        if res.get("success"):
            ctx_rows = await exec_sql(
                "SELECT public.sp_get_broadcast_join_context(%s::UUID, %s) AS ctx;",
                (institute_id, broadcast_id),
            )
            ctx = (ctx_rows[0]["ctx"] if ctx_rows else {}) or {}
            room_name = str(ctx.get("livekitRoomName") or f"studio-bc-{broadcast_id}")
            quality = str(ctx.get("streamQuality") or "1080p (Full HD)")
            rtmp_dests = await _ensure_youtube_destinations_provisioned(institute_id, broadcast_id, ctx)
            background_tasks.add_task(
                _start_broadcast_egress_task,
                institute_id,
                broadcast_id,
                room_name,
                quality,
                rtmp_dests,
            )
        return res
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error starting scheduled broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.delete("/scheduled/{broadcast_id}")
async def delete_scheduled_broadcast(
    broadcast_id: int,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Cancel and delete a scheduled broadcast."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_delete_scheduled_broadcast(%s::UUID, %s) AS res;",
            (institute_id, broadcast_id),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error deleting scheduled broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


# =============================================================================
# Past Streams, Analytics & Settings Endpoints
# =============================================================================

@router.get("/past")
async def get_past_streams(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch history of completed past live streams."""
    try:
        rows = await exec_sql(
            "SELECT public.sp_get_past_streams_v2(%s::UUID) AS list;",
            (institute_id,),
        )
        return rows[0]["list"] if rows else []
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error fetching past streams: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.delete("/past/{broadcast_id}")
async def delete_past_stream(
    broadcast_id: int,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Remove an ended broadcast from archive history."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_delete_past_stream(%s::UUID, %s) AS res;",
            (institute_id, broadcast_id),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error deleting past stream {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/analytics")
async def get_stream_analytics(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch real aggregated stream analytics and platform distribution."""
    try:
        rows = await exec_sql(
            "SELECT public.sp_get_stream_analytics_v2(%s::UUID) AS data;",
            (institute_id,),
        )
        return rows[0]["data"] if rows else {}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error fetching stream analytics: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/settings")
async def get_broadcast_settings(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch institute broadcast configuration."""
    try:
        rows = await exec_sql(
            "SELECT public.sp_get_broadcast_settings_v2(%s::UUID) AS settings;",
            (institute_id,),
        )
        return rows[0]["settings"] if rows else {}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error fetching broadcast settings: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.put("/settings")
async def update_broadcast_settings(
    payload: UpdateSettingsRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Update institute broadcast configuration."""
    try:
        rows = await exec_sql(
            "SELECT public.sp_update_broadcast_settings_v2(%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s, %s) AS res;",
            (
                institute_id,
                payload.defaultQuality,
                payload.defaultBitrateMode,
                payload.defaultPrivacy,
                payload.defaultCategory,
                payload.autoRecord,
                payload.lowLatency,
                payload.dvrEnabled,
                payload.chatRelay,
                payload.customRtmpUrl.strip(),
            ),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error updating broadcast settings: {e}")
        raise HTTPException(status_code=500, detail=str(e))
