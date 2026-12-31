"""
EduSHAMIIT – Enterprise Live Streaming & Broadcast REST API
Provides full multi-platform live streaming orchestration, destinations sync
(YouTube, Facebook, Teams, Zoom, Custom RTMP), stream lifecycle control (Go Live,
Pause, Resume, Stop, End & Save), scheduling, stream health telemetry, past streams,
viewer analytics, and encoder settings — strictly multi-tenant isolated via
PostgreSQL stored procedures (zero direct SQL in endpoints).
"""
import asyncio
import logging
import os
import time
import uuid
from typing import Any, Dict, List, Optional

import httpx
from jose import jwt
import psycopg2
from psycopg2.extras import RealDictCursor
from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Query, Request
from pydantic import BaseModel, Field

from app.config import settings
from app.middleware.auth import get_current_user, require_institute_id, require_module_rbac
from app.api.live_classes import resolve_browser_livekit_url

logger = logging.getLogger("broadcasts_api")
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
    is_hd = "720" in (quality or "")
    width, height, v_bitrate = (1280, 720, 2500) if is_hd else (1920, 1080, 4500)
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
                timeout=12.0,
            )
            if resp.status_code == 200:
                eg_id = resp.json().get("egress_id") or ""
                await exec_sql(
                    "SELECT public.sp_update_broadcast_egress_state(%s::UUID, %s, %s, %s, %s, %s, NULL);",
                    (institute_id, broadcast_id, eg_id, "rtmp_streaming", "Excellent", "streaming"),
                )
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
        await exec_sql(
            "SELECT public.sp_update_broadcast_egress_state(%s::UUID, %s, NULL, %s, %s, %s, NULL);",
            (institute_id, broadcast_id, "idle", "Offline", "ready"),
        )
    except Exception:
        pass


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


@router.post("/{broadcast_id}/start")
async def start_broadcast(
    broadcast_id: int,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Start broadcast (Go Live) and initialize LiveKit WebRTC + RTMP Egress."""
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
            ctx = ctx_rows[0]["ctx"] if ctx_rows else {}
            room_name = str(ctx.get("livekitRoomName") or f"studio-bc-{broadcast_id}")
            quality = str(ctx.get("streamQuality") or "1080p (Full HD)")
            rtmp_dests = list(ctx.get("activeRtmpDestinations") or [])
            res["livekitRoomName"] = room_name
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


@router.post("/{broadcast_id}/stop")
async def stop_broadcast(
    broadcast_id: int,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Stop live broadcast, terminate active Egress relays, and finalize metrics."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        ctx_rows = await exec_sql(
            "SELECT public.sp_get_broadcast_join_context(%s::UUID, %s) AS ctx;",
            (institute_id, broadcast_id),
        )
        room_name = (ctx_rows[0]["ctx"] or {}).get("livekitRoomName") if ctx_rows else None
        await _stop_broadcast_egress(institute_id, broadcast_id, room_name)
        rows = await exec_sql(
            "SELECT public.sp_stop_broadcast_v2(%s::UUID, %s) AS res;",
            (institute_id, broadcast_id),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error stopping broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id}/end-and-save")
async def end_and_save_broadcast(
    broadcast_id: int,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """End broadcast, stop LiveKit Egress, and persist archive entry into live_class_recordings."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        ctx_rows = await exec_sql(
            "SELECT public.sp_get_broadcast_join_context(%s::UUID, %s) AS ctx;",
            (institute_id, broadcast_id),
        )
        room_name = (ctx_rows[0]["ctx"] or {}).get("livekitRoomName") if ctx_rows else None
        await _stop_broadcast_egress(institute_id, broadcast_id, room_name)
        user_uuid = _parse_optional_uuid(user.get("id"), "user_id")
        rows = await exec_sql(
            "SELECT public.sp_end_and_save_broadcast(%s::UUID, %s, %s::UUID) AS res;",
            (institute_id, broadcast_id, user_uuid),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error ending and saving broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id}/heartbeat")
async def record_broadcast_heartbeat(
    broadcast_id: int,
    payload: HeartbeatRequest = HeartbeatRequest(),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Persist real elapsed duration, viewer engagement sample, or reaction like."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_record_broadcast_heartbeat(%s::UUID, %s, %s) AS res;",
            (institute_id, broadcast_id, payload.likeDelta),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error recording heartbeat for broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


# =============================================================================
# Destinations (Multi-Platform RTMP) Endpoints
# =============================================================================

@router.post("/destinations/{destination_id}/toggle")
async def toggle_destination(
    destination_id: int,
    payload: ToggleDestinationRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Enable or disable streaming to a destination."""
    try:
        await _verify_destination_ownership(destination_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_toggle_destination_v2(%s::UUID, %s, %s) AS res;",
            (institute_id, destination_id, payload.isActive),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error toggling destination {destination_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id}/destinations")
async def add_destination(
    broadcast_id: int,
    payload: AddDestinationRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Add a new external platform destination for broadcast."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_add_broadcast_destination_v2(%s::UUID, %s, %s, %s, %s, %s) AS res;",
            (
                institute_id,
                broadcast_id,
                payload.platformKey.strip(),
                payload.name.strip(),
                payload.rtmpUrl.strip(),
                payload.streamKey.strip(),
            ),
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error adding destination to broadcast {broadcast_id}: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.put("/destinations/{destination_id}")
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


@router.post("/destinations/{destination_id}/test")
async def test_destination(
    destination_id: int,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Validate destination RTMP URL and stream key readiness."""
    try:
        await _verify_destination_ownership(destination_id, institute_id)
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


@router.delete("/destinations/{destination_id}")
async def delete_destination(
    destination_id: int,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Delete a configured broadcast destination."""
    try:
        await _verify_destination_ownership(destination_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_delete_broadcast_destination(%s::UUID, %s) AS res;",
            (institute_id, destination_id),
        )
        return rows[0]["res"] if rows else {"success": False}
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


@router.post("/scheduled/{broadcast_id}/go-live")
async def go_live_scheduled_broadcast(
    broadcast_id: int,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Promote a scheduled broadcast directly into active Live streaming."""
    try:
        await _verify_broadcast_ownership(broadcast_id, institute_id)
        rows = await exec_sql(
            "SELECT public.sp_go_live_scheduled_broadcast(%s::UUID, %s) AS res;",
            (institute_id, broadcast_id),
        )
        return rows[0]["res"] if rows else {"success": False}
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
