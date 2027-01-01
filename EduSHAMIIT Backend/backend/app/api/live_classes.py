"""
EduSHAMIIT – Enterprise Live Class & LiveKit Integration API
Orchestrates Join & Conduct, Recordings, Attendance Tracking, LiveKit tokens,
Egress recordings, stored procedure execution, and real-time WebSockets.
"""
import os
import io
import logging
import re
import csv
import hashlib
import hmac
import json
import secrets
import time
import uuid
import mimetypes
import httpx
from datetime import datetime, timezone
from typing import Optional, List, Dict, Any
import asyncio
from fastapi import APIRouter, Depends, HTTPException, Query, BackgroundTasks, Request, WebSocket, WebSocketDisconnect, status, Body, File, Form, UploadFile
from fastapi.responses import StreamingResponse, Response, RedirectResponse, FileResponse
from jose import jwt
import psycopg2
from psycopg2.extras import RealDictCursor, register_uuid

register_uuid()

from app.middleware.auth import get_current_user, require_institute_id, require_teacher, require_student, require_permission, require_module_rbac
from app.services.supabase_client import get_supabase
from app.services.minio_client import minio_client
from app.config import settings

# Live class host permissions driven dynamically by RBAC
require_live_class_host = require_permission(
    "live_classes.feature.host_control",
    "live_classes.feature.host_controls",
    "live_classes.screen.main.create",
    "academic_teacher_portal.feature.host_live_class",
)

logger = logging.getLogger(__name__)
_EPHEMERAL_MEET_SECRET = secrets.token_urlsafe(32)


def _get_livekit_config() -> tuple[str, str, str]:
    url = os.environ.get("LIVEKIT_URL", "http://livekit:7880").rstrip("/")
    api_key = os.environ.get("LIVEKIT_API_KEY", "devkey")
    api_secret = (os.environ.get("LIVEKIT_API_SECRET") or "").strip()
    if not api_secret:
        if getattr(settings, "ENVIRONMENT", "development").lower() == "production":
            raise HTTPException(status_code=503, detail="LiveKit secret is not configured")
        api_secret = _EPHEMERAL_MEET_SECRET
    return url, api_key, api_secret


async def _require_session_in_caller_institute(session_id: str, user: Dict[str, Any]) -> Dict[str, Any]:
    """Verify session exists and belongs to caller's institution (prevents cross-tenant IDOR)."""
    from app.middleware.auth import is_cross_institution_caller, resolve_institute_id
    sid = _parse_uuid_str(session_id)
    if not sid:
        raise HTTPException(status_code=400, detail="Invalid session_id")
    rows = await exec_sql(
        "SELECT id::text AS id, institute_id::text AS institute_id, host_id::text AS host_id, room_code, status, is_live FROM public.live_classes WHERE id = %s::UUID LIMIT 1;",
        (sid,),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Live class session not found")
    sess = rows[0]
    if not is_cross_institution_caller(user):
        caller_inst = resolve_institute_id(user)
        if str(sess.get("institute_id") or "") != str(caller_inst):
            raise HTTPException(status_code=403, detail="Access denied: session belongs to another institution")
    return sess


_ACTIVE_EGRESS_KEYS: Dict[str, str] = {}


def _livekit_admin_headers(api_key: str, api_secret: str) -> Dict[str, str]:
    now = int(time.time())
    claims = {
        "iss": api_key,
        "sub": "admin_backend",
        "video": {"roomCreate": True, "roomAdmin": True, "roomList": True, "roomRecord": True},
        "exp": now + 300,
    }
    tok = jwt.encode(claims, api_secret, algorithm="HS256")
    return {"Authorization": f"Bearer {tok}", "Content-Type": "application/json"}


async def _sync_livekit_participant_media(
    room_name: str,
    participant_identity: Optional[str] = None,
    *,
    is_muted: Optional[bool] = None,
    is_cam_off: Optional[bool] = None,
    allow_mic: Optional[bool] = None,
    allow_cam: Optional[bool] = None,
    allow_share: Optional[bool] = None,
) -> None:
    """Enforce participant mute/camera/publish permissions on the LiveKit SFU."""
    livekit_url, api_key, api_secret = _get_livekit_config()
    headers = _livekit_admin_headers(api_key, api_secret)
    try:
        async with httpx.AsyncClient(timeout=4.0) as client:
            resp = await client.post(
                f"{livekit_url}/twirp/livekit.RoomService/ListParticipants",
                headers=headers,
                json={"room": room_name},
            )
            if resp.status_code != 200:
                return
            participants = resp.json().get("participants", []) or []
            for p in participants:
                ident = str(p.get("identity") or "")
                if not ident or ident.startswith("EG_"):
                    continue
                if participant_identity and participant_identity != "all" and ident != str(participant_identity):
                    continue
                if (participant_identity == "all" or any(v is not None for v in (allow_mic, allow_cam, allow_share))) and (
                    str(p.get("metadata") or "").lower() in _ORG_HOST_ROLES
                    or bool((p.get("permission") or {}).get("roomAdmin"))
                ):
                    continue
                for tr in (p.get("tracks") or []):
                    tr_sid = tr.get("sid")
                    tr_type = str(tr.get("type") or "").upper()
                    tr_src = str(tr.get("source") or "").upper()
                    if not tr_sid:
                        continue
                    if is_muted is True and (tr_type in ("0", "AUDIO") or "MICROPHONE" in tr_src):
                        await client.post(
                            f"{livekit_url}/twirp/livekit.RoomService/MutePublishedTrack",
                            headers=headers,
                            json={"room": room_name, "identity": ident, "track_sid": tr_sid, "muted": True},
                        )
                    if is_cam_off is True and (tr_type in ("1", "VIDEO") or "CAMERA" in tr_src):
                        await client.post(
                            f"{livekit_url}/twirp/livekit.RoomService/MutePublishedTrack",
                            headers=headers,
                            json={"room": room_name, "identity": ident, "track_sid": tr_sid, "muted": True},
                        )
                if any(v is not None for v in (allow_mic, allow_cam, allow_share)):
                    sources: List[str] = []
                    if allow_mic is not False:
                        sources.append("microphone")
                    if allow_cam is not False:
                        sources.append("camera")
                    if allow_share is not False:
                        sources.append("screen_share")
                    await client.post(
                        f"{livekit_url}/twirp/livekit.RoomService/UpdateParticipant",
                        headers=headers,
                        json={
                            "room": room_name,
                            "identity": ident,
                            "permission": {
                                "canSubscribe": True,
                                "canPublish": len(sources) > 0,
                                "canPublishData": True,
                                "canPublishSources": sources,
                                "canUpdateOwnMetadata": True,
                            },
                        },
                    )
    except Exception as exc:
        logger.debug("[LiveKit SFU] Non-fatal media sync notice: %s", exc)


async def _kick_livekit_participant(room_name: str, participant_identity: str) -> None:
    """Disconnect a removed participant immediately from the LiveKit SFU."""
    livekit_url, api_key, api_secret = _get_livekit_config()
    headers = _livekit_admin_headers(api_key, api_secret)
    try:
        async with httpx.AsyncClient(timeout=4.0) as client:
            await client.post(
                f"{livekit_url}/twirp/livekit.RoomService/RemoveParticipant",
                headers=headers,
                json={"room": room_name, "identity": str(participant_identity)},
            )
    except Exception as exc:
        logger.debug("[LiveKit SFU] Non-fatal kick notice: %s", exc)
router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("live_classes.screen.main.view", "live_classes.screen.main.read", "live_classes.screen.live_room.view", "academic_teacher_portal.screen.live_classes.view", "academic_student_portal.screen.live_classes.view"),
        create_keys=("live_classes.screen.main.create", "academic_teacher_portal.screen.live_classes.create"),
        update_keys=("live_classes.screen.main.update", "academic_teacher_portal.screen.live_classes.update"),
        delete_keys=("live_classes.screen.main.delete", "academic_teacher_portal.screen.live_classes.delete"),
        public_path_prefixes=("/api/live-classes/guest/", "/api/live-classes/join-code/", "/api/livekit/guest-token", "/api/webhooks/livekit"),
        public_path_suffixes=(
            "/authorize-join",
            "/livekit/token",
            "/conduct",
            "/chat",
            "/questions",
            "/answer",
            "/upvote",
            "/respond",
            "/polls",
            "/whiteboard",
            "/media-state",
            "/heartbeat",
            "/leave",
            "/attendance/mark",
            "/event",
            "/recording/start",
            "/recording/stop",
            "/recordings/toggle",
        ),
    ))])
_SSOT_PROCS_READY = False
_SSOT_PROCS_LOCK = asyncio.Lock()


# ============================================================================
# DATABASE EXECUTION HELPER FOR STORED PROCEDURES
# ============================================================================

async def exec_sql(sql: str, params: tuple = (), fetch: bool = True):
    """Execute SQL asynchronously using the shared db_pool."""
    from app.services.db_pool import exec_sql as _pooled_exec_sql
    return await _pooled_exec_sql(sql, params, fetch=fetch)


async def _ensure_ssot_procs() -> None:
    """Idempotently install Calendar <-> Live Class SSOT stored procedures once per process."""
    global _SSOT_PROCS_READY
    if _SSOT_PROCS_READY:
        return
    async with _SSOT_PROCS_LOCK:
        if _SSOT_PROCS_READY:
            return
        try:
            from app.api.live_class_ssot_sql import SSOT_PROCS_SQL
            if SSOT_PROCS_SQL.strip():
                await exec_sql(SSOT_PROCS_SQL, fetch=False)
                await exec_sql(
                    """
                    DO $$
                    DECLARE fn RECORD;
                    BEGIN
                        FOR fn IN
                            SELECT p.oid::regprocedure AS regproc
                            FROM pg_proc p
                            JOIN pg_namespace n ON n.oid = p.pronamespace
                            WHERE n.nspname = 'public'
                              AND p.prosecdef = TRUE
                              AND p.prokind = 'f'
                              AND (p.proconfig IS NULL OR array_to_string(p.proconfig, ',') !~ 'search_path=')
                        LOOP
                            EXECUTE format('ALTER FUNCTION %s SET search_path = public, auth, vault, storage, extensions, pg_catalog;', fn.regproc);
                        END LOOP;
                    END $$;
                    """,
                    fetch=False,
                )
            _SSOT_PROCS_READY = True
        except Exception as e:
            logger.warning(f"[_ensure_ssot_procs] Skipped auto-upgrade of SSOT procs: {e}")


def _parse_uuid_str(val: Any) -> Optional[str]:
    if not val:
        return None
    try:
        return str(uuid.UUID(str(val).strip()))
    except Exception:
        return None


_MEET_ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789"


def _generate_edu_meet_code() -> str:
    """Generate a Google-Meet-style unique room code such as `edu-k8m2-p4q9`."""
    p1 = "".join(secrets.choice(_MEET_ALPHABET) for _ in range(4))
    p2 = "".join(secrets.choice(_MEET_ALPHABET) for _ in range(4))
    return f"edu-{p1}-{p2}"


def _extract_meeting_ref(raw_ref: Optional[str]) -> Optional[str]:
    if not raw_ref:
        return None
    cleaned = str(raw_ref).strip().split("?")[0].rstrip("/")
    if not cleaned:
        return None
    if "/" in cleaned:
        cleaned = cleaned.split("/")[-1].strip()
    return cleaned or None


def _get_meeting_token_secret() -> str:
    return (
        os.environ.get("MEETING_JOIN_SECRET")
        or os.environ.get("LIVEKIT_API_SECRET")
        or getattr(settings, "JWT_SECRET", None)
        or _EPHEMERAL_MEET_SECRET
    )


def _issue_meeting_join_token(
    institute_id: str,
    user_id: str,
    live_class_id: str,
    room_code: str,
    role: str,
) -> str:
    now = int(time.time())
    claims = {
        "aud": "edushamiit_meet_join",
        "institute_id": str(institute_id),
        "sub": str(user_id),
        "live_class_id": str(live_class_id),
        "room_code": str(room_code),
        "role": str(role),
        "iat": now,
        "nbf": now - 10,
        "exp": now + 6 * 3600,
    }
    return jwt.encode(claims, _get_meeting_token_secret(), algorithm="HS256")


def _verify_meeting_join_token(
    token: str,
    institute_id: str,
    live_class_id: str,
) -> Dict[str, Any]:
    try:
        claims = jwt.decode(
            token,
            _get_meeting_token_secret(),
            algorithms=["HS256"],
            audience="edushamiit_meet_join",
        )
    except Exception:
        raise HTTPException(
            status_code=403,
            detail="Invalid or expired meeting launch token credentials.",
        )

    if str(claims.get("institute_id") or "") != str(institute_id):
        raise HTTPException(
            status_code=403,
            detail="Access denied: Meeting token credentials belong to a different organization.",
        )
    if str(claims.get("live_class_id") or "") != str(live_class_id):
        raise HTTPException(
            status_code=403,
            detail="Access denied: Meeting token credentials do not match this meeting room.",
        )
    return claims


_ORG_HOST_ROLES = {
    "teacher",
    "admin",
    "super_admin",
    "superadmin",
    "owner",
    "director",
    "principal",
    "academic_admin",
    "teacher_admin",
}

_ORG_ADMIN_ROLES = {
    "admin",
    "super_admin",
    "superadmin",
    "owner",
    "director",
    "principal",
    "academic_admin",
    "teacher_admin",
}


async def sync_schedule_to_live_class(
    schedule_id: Optional[str],
    institute_id: Optional[str] = None,
    user_id: Optional[str] = None,
) -> Optional[str]:
    """
    Single Source of Truth: Synchronize a Calendar schedule (schedule_type == 'Class')
    into public.live_classes via stored procedure sp_sync_schedule_to_live_class.
    """
    clean_sched_id = _parse_uuid_str(schedule_id)
    if not clean_sched_id:
        return None
    try:
        await _ensure_ssot_procs()
        rows = await exec_sql(
            "SELECT public.sp_sync_schedule_to_live_class(%s::UUID, %s::UUID, %s::UUID) AS data;",
            (clean_sched_id, _parse_uuid_str(institute_id), _parse_uuid_str(user_id)),
        )
        res = rows[0].get("data") if rows else None
        if isinstance(res, dict):
            return res.get("live_class_id")
    except Exception as e:
        logger.warning(f"[sync_schedule_to_live_class] Failed for schedule {clean_sched_id}: {e}")
    return None


async def sync_institute_calendar_classes(institute_id: Optional[str], user_id: Optional[str] = None) -> None:
    """
    Backfill and synchronize Calendar 'Class' schedules with public.live_classes
    via stored procedure sp_sync_institute_calendar_classes.
    """
    clean_institute_id = _parse_uuid_str(institute_id)
    if not clean_institute_id:
        return
    try:
        await _ensure_ssot_procs()
        await exec_sql(
            "SELECT public.sp_sync_institute_calendar_classes(%s::UUID, %s::UUID) AS data;",
            (clean_institute_id, _parse_uuid_str(user_id)),
        )
    except Exception as e:
        logger.warning(f"[sync_institute_calendar_classes] Error syncing institute {clean_institute_id}: {e}")


def resolve_browser_livekit_url(request: Optional[Request] = None) -> str:
    """
    Resolve the browser-accessible LiveKit WebSocket URL dynamically from the request host/proto.
    """
    if request is not None:
        host_hdr = (
            request.headers.get("x-forwarded-host")
            or request.headers.get("host")
            or ""
        ).strip()
        proto = (
            request.headers.get("x-forwarded-proto")
            or request.url.scheme
            or "http"
        ).split(",")[0].strip().lower()
        host_only = host_hdr.split(":")[0].lower()

        if host_hdr:
            ws_scheme = "wss" if proto == "https" else "ws"
            if ":" not in host_hdr and host_only in ("localhost", "127.0.0.1", "0.0.0.0"):
                default_port = os.environ.get("WEB_PORT", "8082")
                return f"{ws_scheme}://localhost:{default_port}"
            return f"{ws_scheme}://{host_hdr}"

    pub = os.environ.get("LIVEKIT_PUBLIC_URL")
    if pub:
        return pub
    return (
        os.environ.get("LIVEKIT_URL", "ws://localhost:8082")
        .replace("http://livekit:", "ws://localhost:")
        .replace("https://livekit:", "wss://localhost:")
        .replace("http://", "ws://")
        .replace("https://", "wss://")
    )


# ============================================================================
# 1. LIVEKIT TOKEN GENERATION
# ============================================================================

@router.get("/livekit/token")
@router.post("/livekit/token")
async def generate_livekit_token(
    request: Request,
    room: str = Query(..., description="The name of the LiveKit room"),
    identity: Optional[str] = Query(None, description="Participant identity"),
    name: Optional[str] = Query(None, description="Participant display name"),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    await _ensure_ssot_procs()
    _, api_key, api_secret = _get_livekit_config()

    role = str(user.get("role") or "student").strip().lower()
    is_teacher = role in _ORG_HOST_ROLES

    # Enforce strict organization & lock/waiting-room isolation (fail closed)
    auth_rows = await exec_sql(
        "SELECT public.sp_authorize_meeting_join(%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, FALSE) AS data;",
        (institute_id, user["id"], role, room),
    )
    auth_res = auth_rows[0].get("data") if auth_rows else None
    if not isinstance(auth_res, dict) or auth_res.get("authorized") is not True:
        http_status = int((auth_res or {}).get("http_status") or 403)
        if http_status < 400:
            http_status = 403
        raise HTTPException(
            status_code=http_status,
            detail=(auth_res or {}).get("error") or "Access denied: You are not authorized to join this meeting.",
        )
    is_teacher = bool(auth_res.get("is_host", is_teacher))

    # Never allow clients to spoof another participant's identity or display name
    identity = str(user["id"])
    name = str(user.get("full_name") or user.get("email") or "User")

    now = int(time.time())
    claims = {
        "iss": api_key,
        "sub": identity,
        "name": name,
        "video": {
            "roomJoin": True,
            "room": room,
            "canPublish": True,
            "canSubscribe": True,
            "canPublishData": True,
            "canPublishSources": ["camera", "microphone", "screen_share"],
            "canUpdateOwnMetadata": True,
            "roomAdmin": is_teacher,
            "roomCreate": is_teacher
        },
        "metadata": role,
        "nbf": now - 10,
        "exp": now + 2 * 3600  # 2 hours expiration
    }

    token = jwt.encode(claims, api_secret, algorithm="HS256")

    is_recording = False
    try:
        livekit_url = os.environ.get("LIVEKIT_URL", "http://livekit:7880")
        admin_claims = {
            "iss": api_key,
            "sub": "admin_backend",
            "video": {"roomAdmin": True, "roomRecord": True},
            "exp": now + 60
        }
        admin_token = jwt.encode(admin_claims, api_secret, algorithm="HS256")
        headers = {"Authorization": f"Bearer {admin_token}", "Content-Type": "application/json"}
        async with httpx.AsyncClient() as client:
            list_resp = await client.post(
                f"{livekit_url}/twirp/livekit.Egress/ListEgress",
                headers=headers,
                json={"room_name": room},
                timeout=3.0
            )
            if list_resp.status_code == 200:
                egress_list = list_resp.json().get("items", [])
                for eg in egress_list:
                    status_val = eg.get("status")
                    if isinstance(status_val, int) and status_val in (0, 1):
                        is_recording = True
                        break
                    elif isinstance(status_val, str) and status_val in ("EGRESS_STARTING", "EGRESS_ACTIVE", "0", "1"):
                        is_recording = True
                        break
    except Exception as e:
        print(f"[LiveKit] Non-fatal check active recording error: {e}")

    ice_cfg = {}
    try:
        from app.api.calls import _generate_turn_credentials
        req_host = (request.headers.get("x-forwarded-host") or request.headers.get("host") or "").strip() if request else ""
        ice_cfg = _generate_turn_credentials(str(identity), req_host)
    except Exception:
        ice_cfg = {}

    is_co_host = bool(auth_res.get("is_co_host", False))
    can_record = bool(auth_res.get("can_record", is_teacher or is_co_host))

    return {
        "success": True,
        "token": token,
        "is_recording": is_recording,
        "is_host": is_teacher,
        "is_co_host": is_co_host,
        "can_record": can_record,
        "ice_servers": ice_cfg.get("iceServers") or [],
        "livekit_url": resolve_browser_livekit_url(request),
        "room": room,
        "identity": identity,
        "name": name,
        "role": role,
    }


@router.get("/live-classes/meetings/{meeting_ref}/authorize-join")
@router.post("/live-classes/meetings/{meeting_ref}/authorize-join")
async def authorize_meeting_join(
    meeting_ref: str,
    request: Request,
    token: Optional[str] = Query(None),
    start_if_host: bool = Query(False),
    payload: Optional[Dict[str, Any]] = Body(default=None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """
    Authorize an authenticated organization member to join a unique `/meet/<ref>` URL
    via stored procedure `sp_authorize_meeting_join`.
    """
    await _ensure_ssot_procs()

    body_dict = payload if isinstance(payload, dict) else {}
    launch_token = (token or body_dict.get("token") or "").strip() or None
    should_start = bool(start_if_host or body_dict.get("start_if_host"))

    role = str(user.get("role") or "student").strip().lower()
    user_id = str(user.get("id") or "")
    full_name = str(user.get("full_name") or user.get("name") or "User")

    rows = await exec_sql(
        "SELECT public.sp_authorize_meeting_join(%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::BOOLEAN) AS data;",
        (institute_id, user_id, role, meeting_ref, should_start),
    )
    res = rows[0].get("data") if rows else None
    if not isinstance(res, dict):
        raise HTTPException(status_code=500, detail="Failed to authorize meeting join")

    if not res.get("authorized"):
        code = int(res.get("http_status") or 403)
        raise HTTPException(status_code=code, detail=res.get("error") or "Access denied")

    lc_id = str(res.get("live_class_id") or "")
    room_code = str(res.get("room_code") or "")
    is_host = bool(res.get("is_host"))

    if launch_token:
        _verify_meeting_join_token(launch_token, institute_id, lc_id)

    join_token = _issue_meeting_join_token(
        institute_id=institute_id,
        user_id=user_id,
        live_class_id=lc_id,
        room_code=room_code,
        role=role,
    )

    _, api_key, api_secret = _get_livekit_config()
    now = int(time.time())
    lk_claims = {
        "iss": api_key,
        "sub": user_id,
        "name": full_name,
        "video": {
            "roomJoin": True,
            "room": lc_id,
            "canPublish": True,
            "canSubscribe": True,
            "canPublishData": True,
            "canPublishSources": ["camera", "microphone", "screen_share"],
            "canUpdateOwnMetadata": True,
            "roomAdmin": is_host,
            "roomCreate": is_host,
        },
        "metadata": role,
        "nbf": now - 10,
        "exp": now + 6 * 3600,
    }
    lk_token = jwt.encode(lk_claims, api_secret, algorithm="HS256")

    await _live_class_ws_publish(lc_id, {"type": "participant_joined", "user_id": user_id, "name": full_name})

    ice_cfg = {}
    try:
        from app.api.calls import _generate_turn_credentials
        req_host = (request.headers.get("x-forwarded-host") or request.headers.get("host") or "").strip()
        ice_cfg = _generate_turn_credentials(str(user_id), req_host)
    except Exception:
        ice_cfg = {}

    is_co_host = bool(res.get("is_co_host"))
    can_record = bool(res.get("can_record", is_host or is_co_host))

    return {
        "success": True,
        "data": {
            "authorized": True,
            "is_host": is_host,
            "is_co_host": is_co_host,
            "can_record": can_record,
            "institute_id": str(institute_id),
            "join_token": join_token,
            "livekit_token": lk_token,
            "livekit_url": resolve_browser_livekit_url(request),
            "ice_servers": ice_cfg.get("iceServers") or [],
            "meeting_ref": room_code,
            "session": res.get("session") or {},
        },
    }


# ============================================================================
# 2. WORKSPACE & DASHBOARD ENDPOINTS (POWERED BY STORED PROCEDURES)
# ============================================================================

@router.get("/live-classes/workspace")
async def get_live_classes_workspace(
    date_filter: str = Query("today"),
    session_name: Optional[str] = Query(None),
    rec_page_size: int = Query(8, ge=1, le=50),
    my_page_size: int = Query(5, ge=1, le=100),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Single-call bootstrap returning all Live Classes initial workspace data concurrently."""
    await _ensure_ssot_procs()
    await sync_institute_calendar_classes(institute_id, user.get("id"))
    _admin_roles = {"super_admin", "admin", "principal", "director", "owner", "academic_admin"}
    user_id_param = None if user.get("role", "").lower() in _admin_roles else user["id"]

    async def _safe_scalar(sql: str, params: tuple, default: Any):
        try:
            r = await exec_sql(sql, params)
            return r[0].get("data") if r and r[0].get("data") is not None else default
        except Exception as ex:
            logger.warning(f"[LiveWorkspace] Subquery error: {ex}")
            return default

    (
        dropdowns,
        acad_lookup_raw,
        join_conduct,
        recordings_dash,
        recordings_list,
        my_classes_dash,
        my_classes_list,
        recent_codes_raw,
        upcoming_guest_raw,
    ) = await asyncio.gather(
        _safe_scalar("SELECT public.sp_get_live_class_meta_dropdowns(%s::UUID) AS data;", (institute_id,), {"classes": [], "sections": [], "subjects": [], "teachers": [], "sessions": []}),
        _safe_scalar("SELECT public.fn_lookups_batch(%s::UUID, %s::TEXT[], FALSE) AS data;", (institute_id, ["ACADEMIC_YEAR"]), {}),
        _safe_scalar("SELECT public.sp_get_live_classes_join_conduct_kpis(%s::UUID, %s::UUID, %s::TEXT) AS data;", (institute_id, user_id_param, date_filter), {}),
        _safe_scalar("SELECT public.sp_get_live_class_recordings_dashboard(%s::UUID) AS data;", (institute_id,), {}),
        _safe_scalar("SELECT public.sp_get_live_class_recordings_list(%s::UUID, NULL, NULL, NULL, NULL, NULL, 1, %s::INT, 'created_at', 'DESC') AS data;", (institute_id, rec_page_size), {"items": [], "total_count": 0, "page": 1, "total_pages": 1}),
        _safe_scalar("SELECT public.sp_get_live_class_my_classes_dashboard(%s::UUID, %s::UUID, %s::TEXT) AS data;", (institute_id, user_id_param, date_filter), {}),
        _safe_scalar("SELECT public.sp_get_live_class_my_classes_list(%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, NULL, NULL, NULL, NULL, 1, %s::INT, NULL, 'scheduled_at', 'ASC') AS data;", (institute_id, user_id_param, date_filter, session_name, my_page_size), {"items": [], "classes": [], "total_count": 0, "page": 1, "total_pages": 1}),
        _safe_scalar("SELECT public.sp_get_recent_saved_meeting_codes(%s::UUID) AS data;", (user["id"],), {"items": []}),
        _safe_scalar("SELECT public.sp_get_upcoming_guest_sessions(%s::UUID) AS data;", (institute_id,), {"sessions": []}),
    )

    if isinstance(join_conduct, dict):
        active_sess = join_conduct.get("active_session")
        if isinstance(active_sess, dict):
            is_really_live = bool(active_sess.get("is_live")) or str(active_sess.get("status", "")).lower() == "live"
            if not is_really_live:
                join_conduct["active_session"] = None

    academic_sessions: List[str] = []
    if isinstance(acad_lookup_raw, str):
        try:
            acad_lookup_raw = json.loads(acad_lookup_raw)
        except Exception:
            acad_lookup_raw = {}
    ay_entry = (acad_lookup_raw or {}).get("ACADEMIC_YEAR")
    ay_vals = (ay_entry.get("values") if isinstance(ay_entry, dict) else ay_entry) or []
    for v in ay_vals:
        if isinstance(v, dict):
            lbl = str(v.get("label") or v.get("value_name") or v.get("code") or "").strip()
        else:
            lbl = str(v or "").strip()
        if lbl and lbl not in academic_sessions:
            academic_sessions.append(lbl)
    if not academic_sessions:
        academic_sessions = ["2024-25", "2025-26", "2026-27", "2027-28"]

    my_items = (my_classes_list or {}).get("items") or (my_classes_list or {}).get("classes") or []
    first_class = my_items[0] if my_items and isinstance(my_items[0], dict) else None
    first_class_id = str(first_class.get("id") or "") if first_class else ""
    first_status = str(first_class.get("status") or "").lower().strip() if first_class else ""
    conduct_sid = first_class_id if (first_class_id and first_status in ("live", "ongoing")) else None

    async def _noop():
        return None

    initial_details, conduct_data = await asyncio.gather(
        _safe_scalar("SELECT public.sp_get_live_class_session_details(%s::UUID, %s::UUID) AS data;", (institute_id, first_class_id), None) if first_class_id else _noop(),
        _safe_scalar("SELECT public.sp_get_live_class_conduct_session(%s::UUID, %s::UUID, %s::UUID) AS data;", (institute_id, user["id"], conduct_sid), None),
    )

    if isinstance(conduct_data, dict) and not conduct_sid:
        active_sess = conduct_data.get("active_session")
        if isinstance(active_sess, dict):
            st = str(active_sess.get("status", "")).lower().strip()
            is_really_live = bool(active_sess.get("is_live")) or st in ("live", "ongoing")
            if not is_really_live:
                conduct_data["active_session"] = None
                conduct_data["participants"] = []
                conduct_data["questions"] = []
                conduct_data["active_poll"] = None
                conduct_data["poll_history"] = []
                conduct_data["whiteboard"] = None
                conduct_data["breakout_rooms"] = []
                conduct_data["waiting_room"] = []
                stats = conduct_data.get("stats") or {}
                stats["live_now"] = 0
                stats["total_live_participants"] = 0
                stats["recording_in_progress"] = 0
                stats["class_quality_label"] = "Standby"
                conduct_data["stats"] = stats

    return {
        "success": True,
        "data": {
            "dropdowns": dropdowns,
            "academic_sessions": academic_sessions,
            "join_conduct": join_conduct,
            "recordings_dashboard": recordings_dash,
            "recordings_list": recordings_list,
            "my_classes_dashboard": my_classes_dash,
            "my_classes_list": my_classes_list,
            "recent_codes": (recent_codes_raw or {}).get("items") or [],
            "upcoming_guest_sessions": (upcoming_guest_raw or {}).get("sessions") or [],
            "initial_details": initial_details,
            "conduct_data": conduct_data,
        },
    }


@router.get("/live-classes/dashboard/join-conduct")
async def get_join_conduct_dashboard(
    date_filter: str = Query("today"),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch Join & Conduct Tab KPIs, active session, participants, and upcoming classes via SP."""
    await _ensure_ssot_procs()
    await sync_institute_calendar_classes(institute_id, user.get("id"))
    _admin_roles = {"super_admin", "admin", "principal", "director", "owner", "academic_admin"}
    user_id_param = None if user.get("role", "").lower() in _admin_roles else user["id"]
    rows = await exec_sql(
        "SELECT public.sp_get_live_classes_join_conduct_kpis(%s::UUID, %s::UUID, %s::TEXT) AS data;",
        (institute_id, user_id_param, date_filter)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=500, detail="Failed to load Join & Conduct dashboard")
    data = rows[0]["data"]
    if isinstance(data, dict):
        active_sess = data.get("active_session")
        if isinstance(active_sess, dict):
            is_really_live = bool(active_sess.get("is_live")) or str(active_sess.get("status", "")).lower() == "live"
            if not is_really_live:
                data["active_session"] = None
    return {"success": True, "data": data}


@router.get("/live-classes/dashboard/recordings")
async def get_recordings_dashboard(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch Recordings Tab KPIs, 30-day analytics, and storage breakdown via SP."""
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_recordings_dashboard(%s::UUID) AS data;",
        (institute_id,)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=500, detail="Failed to load Recordings dashboard")
    return {"success": True, "data": rows[0]["data"]}


@router.get("/live-classes/dashboard/attendance")
async def get_attendance_dashboard(
    session_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch Attendance Tab KPIs, selected session summary, and trend history via SP."""
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_attendance_dashboard(%s::UUID, %s::UUID) AS data;",
        (institute_id, session_id)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=500, detail="Failed to load Attendance dashboard")
    return {"success": True, "data": rows[0]["data"]}


@router.get("/live-classes/meta/dropdowns")
async def get_live_class_meta_dropdowns(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch dynamic dropdown lists for Classes, Sections, Subjects, Teachers, and System Lookups."""
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_meta_dropdowns(%s::UUID) AS data;",
        (institute_id,)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=500, detail="Failed to load metadata dropdowns")
    return {"success": True, "data": rows[0]["data"]}


# ============================================================================
# 3. LIVE CLASS SESSION MANAGEMENT & INSTANT CLASS CREATION
# ============================================================================

@router.post("/live-classes/sessions")
@router.post("/live-classes/sessions/instant")
async def create_instant_live_class(
    payload: Dict[str, Any],
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Create or upsert a live class session backed by stored procedure sp_upsert_live_class_for_schedule."""
    await _ensure_ssot_procs()
    rows = await exec_sql(
        "SELECT public.sp_upsert_live_class_for_schedule(%s::UUID, %s::UUID, %s::JSONB) AS data;",
        (institute_id, user["id"], json.dumps(payload))
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=500, detail="Failed to create live class session")
    session_data = rows[0]["data"]
    try:
        from app.services.notification_hub import emit_role_notifications
        sess_id = str((session_data or {}).get("id") or "")
        title = str(payload.get("title") or (session_data or {}).get("title") or "Live Class Session")
        await emit_role_notifications(
            institute_id=institute_id,
            roles=("student", "parent", "teacher"),
            title=f"Live Class Scheduled: {title}",
            message=f"A live class session '{title}' is ready to join.",
            notif_type="live_class",
            category="Academics",
            priority="high",
            reference_id=sess_id or None,
            reference_type="live_class",
            action_url=f"/student/live-classes?id={sess_id}" if sess_id else "/student/live-classes",
            portal_scope="all",
            exclude_user_id=str(user.get("id") or "") or None,
        )
    except Exception:
        pass
    return {"success": True, "message": "Class created successfully", "data": session_data}


@router.get("/live-classes/my-classes/dashboard")
async def get_my_classes_dashboard(
    date_filter: str = Query("today"),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch My Classes 6 KPIs, Today's Class Progress Donut, Teaching Summary, and Weekly Class Trend."""
    await _ensure_ssot_procs()
    await sync_institute_calendar_classes(institute_id, user.get("id"))
    _admin_roles = {"super_admin", "admin", "principal", "director", "owner", "academic_admin"}
    user_id_param = None if user.get("role", "").lower() in _admin_roles else user["id"]
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_my_classes_dashboard(%s::UUID, %s::UUID, %s::TEXT) AS data;",
        (institute_id, user_id_param, date_filter)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=500, detail="Failed to load My Classes dashboard")
    return {"success": True, "data": rows[0]["data"]}


@router.get("/live-classes/cascading-subjects")
async def get_cascading_academic_subjects(
    class_id: uuid.UUID = Query(...),
    section_id: Optional[uuid.UUID] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch subjects cascaded by class and optional section using stored procedure."""
    section_id_str = str(section_id) if section_id else None
    rows = await exec_sql(
        "SELECT public.sp_get_cascading_academic_subjects(%s::UUID, %s::UUID, %s::UUID) AS data;",
        (institute_id, str(class_id), section_id_str)
    )
    if not rows or not rows[0].get("data"):
        return {"success": True, "data": {"subjects": []}}
    return {"success": True, "data": rows[0]["data"]}


@router.get("/live-classes/my-classes")
@router.get("/live-classes/sessions")
async def get_live_classes_sessions(
    date_filter: str = Query("today"),
    session_name: Optional[str] = Query(None),
    class_id: Optional[str] = Query(None),
    section_id: Optional[str] = Query(None),
    subject_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    status_filter: Optional[str] = Query(None, alias="status"),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(5, ge=1, le=100),
    sort_by: Optional[str] = Query("scheduled_at"),
    sort_order: Optional[str] = Query("ASC"),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """List live class sessions with filtering, database sorting, and pagination via stored procedure."""
    await _ensure_ssot_procs()
    await sync_institute_calendar_classes(institute_id, user.get("id"))
    effective_status = status or status_filter
    _admin_roles = {"super_admin", "admin", "principal", "director", "owner", "academic_admin"}
    user_id_param = None if user.get("role", "").lower() in _admin_roles else user["id"]
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_my_classes_list(%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::INT, %s::INT, %s::UUID, %s::TEXT, %s::TEXT) AS data;",
        (institute_id, user_id_param, date_filter, session_name, class_id, subject_id, effective_status, search, page, page_size, section_id, sort_by, sort_order)
    )
    if not rows or not rows[0].get("data"):
        return {"success": True, "data": {"items": [], "classes": [], "total_count": 0, "page": page, "page_size": page_size, "total_pages": 1}}
    return {"success": True, "data": rows[0]["data"]}


@router.get("/live-classes/sessions/{session_id}/details")
async def get_live_class_session_details(
    session_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch complete class details and quick action statuses for Right Panel."""
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_session_details(%s::UUID, %s::UUID) AS data;",
        (institute_id, session_id)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=404, detail="Session details not found")
    return {"success": True, "data": rows[0]["data"]}


@router.put("/live-classes/sessions/{session_id}")
async def update_live_class_session(
    session_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Update/Reschedule an existing live class session via stored procedures."""
    await _ensure_ssot_procs()
    rows = await exec_sql(
        "SELECT public.sp_manage_live_class_crud(%s::UUID, %s::UUID, 'UPDATE', %s::UUID, %s::JSONB) AS data;",
        (institute_id, user["id"], session_id, json.dumps(payload))
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to update live class")
    try:
        await exec_sql(
            "SELECT public.sp_update_live_class_schedule_and_capacity(%s::UUID, %s::UUID, %s::JSONB) AS data;",
            (institute_id, session_id, json.dumps(payload)),
        )
    except Exception as e:
        logger.warning(f"[update_live_class_session] Optional schedule/capacity sync skipped: {e}")
    return {"success": True, "data": rows[0]["data"]}


@router.delete("/live-classes/sessions/{session_id}")
async def delete_live_class_session(
    session_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Delete a live class session and sync deletion to Calendar via stored procedures."""
    await _ensure_ssot_procs()
    clean_sid = _parse_uuid_str(session_id)
    if clean_sid:
        try:
            await exec_sql(
                "SELECT public.sp_sync_live_class_to_schedule(%s::UUID, ARRAY[%s::UUID], 'DELETE', NULL) AS data;",
                (institute_id, clean_sid),
            )
        except Exception as e:
            logger.warning(f"[delete_live_class_session] Schedule sync failed: {e}")

    rows = await exec_sql(
        "SELECT public.sp_manage_live_class_crud(%s::UUID, %s::UUID, 'DELETE', %s::UUID, '{}'::JSONB) AS data;",
        (institute_id, user["id"], session_id)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to delete live class")
    return {"success": True, "data": rows[0]["data"]}


@router.post("/live-classes/sessions/bulk-cancel")
async def bulk_cancel_live_classes(
    payload: Dict[str, Any] = Body(...),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Bulk cancel multiple live classes and linked Calendar schedules via stored procedures."""
    await _ensure_ssot_procs()
    rows = await exec_sql(
        "SELECT public.sp_manage_live_class_crud(%s::UUID, %s::UUID, 'BULK_CANCEL', NULL, %s::JSONB) AS data;",
        (institute_id, user["id"], json.dumps(payload))
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to bulk cancel live classes")
    raw_ids = payload.get("session_ids") or []
    valid_ids = [i for i in (_parse_uuid_str(x) for x in raw_ids) if i]
    if valid_ids:
        try:
            await exec_sql(
                "SELECT public.sp_sync_live_class_to_schedule(%s::UUID, %s::UUID[], 'CANCEL', %s::TEXT) AS data;",
                (institute_id, valid_ids, payload.get("reason", "Bulk cancellation")),
            )
        except Exception as e:
            logger.warning(f"[bulk_cancel_live_classes] Schedule sync failed: {e}")
    return {"success": True, "data": rows[0]["data"]}


@router.post("/live-classes/sessions/bulk-delete")
async def bulk_delete_live_classes(
    payload: Dict[str, Any] = Body(...),
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Bulk delete multiple live classes and linked Calendar schedules via stored procedures."""
    await _ensure_ssot_procs()
    raw_ids = payload.get("session_ids") or []
    valid_ids = [i for i in (_parse_uuid_str(x) for x in raw_ids) if i]
    if valid_ids:
        try:
            await exec_sql(
                "SELECT public.sp_sync_live_class_to_schedule(%s::UUID, %s::UUID[], 'DELETE', NULL) AS data;",
                (institute_id, valid_ids),
            )
        except Exception as e:
            logger.warning(f"[bulk_delete_live_classes] Schedule sync failed: {e}")

    rows = await exec_sql(
        "SELECT public.sp_manage_live_class_crud(%s::UUID, %s::UUID, 'BULK_DELETE', NULL, %s::JSONB) AS data;",
        (institute_id, user["id"], json.dumps(payload))
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to bulk delete live classes")
    return {"success": True, "data": rows[0]["data"]}


@router.post("/live-classes/sessions/{session_id}/duplicate")
async def duplicate_live_class_session(
    session_id: str,
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Duplicate a session for next week schedule."""
    rows = await exec_sql(
        "SELECT public.sp_duplicate_live_class_session(%s::UUID, %s::UUID, %s::UUID) AS data;",
        (institute_id, session_id, user["id"])
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=500, detail="Failed to duplicate session")
    return {"success": True, "data": rows[0]["data"]}


@router.post("/live-classes/sessions/{session_id}/cancel")
async def cancel_live_class_session(
    session_id: str,
    payload: Dict[str, Any] = Body(default={}),
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Cancel a live class session and linked Calendar schedule via stored procedures."""
    await _ensure_ssot_procs()
    reason = payload.get("reason", "Cancelled by instructor")
    rows = await exec_sql(
        "SELECT public.sp_cancel_live_class_session(%s::UUID, %s::UUID, %s::UUID, %s::TEXT) AS data;",
        (institute_id, session_id, user["id"], reason)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=500, detail="Failed to cancel session")
    clean_sid = _parse_uuid_str(session_id)
    if clean_sid:
        try:
            await exec_sql(
                "SELECT public.sp_sync_live_class_to_schedule(%s::UUID, ARRAY[%s::UUID], 'CANCEL', %s::TEXT) AS data;",
                (institute_id, clean_sid, reason),
            )
        except Exception as e:
            logger.warning(f"[cancel_live_class_session] Schedule sync failed: {e}")
    return {"success": True, "data": rows[0]["data"]}


# ============================================================================
# 4. SESSION LIFECYCLE: START, END, EVENT (ATTENDANCE HEARTBEAT)
# ============================================================================

@router.post("/live-classes/{live_class_id}/start")
async def start_live_class(
    live_class_id: str,
    background_tasks: BackgroundTasks,
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Start an authorized live class session."""
    owner_chk = await exec_sql(
        "SELECT id FROM public.live_classes WHERE id = %s::UUID AND institute_id = %s::UUID LIMIT 1;",
        (live_class_id, institute_id),
    )
    if not owner_chk:
        raise HTTPException(status_code=404, detail="Live class session not found")

    # 1. Clean up any stale unclosed participant rows from prior runs and start fresh
    await exec_sql(
        """
        UPDATE public.live_class_participants
        SET leave_time = NOW(), last_leave_at = NOW(), updated_at = NOW()
        WHERE live_class_id = %s AND leave_time IS NULL;
        """,
        (live_class_id,),
        fetch=False
    )

    # 2. Update session status via database
    await exec_sql(
        """
        UPDATE public.live_classes
        SET status = 'live', is_live = TRUE, actual_start_at = NOW(),
            meeting_link = COALESCE(meeting_link, %s),
            recording_status = 'IDLE',
            recording_enabled = FALSE,
            viewer_count = 0,
            updated_at = NOW()
        WHERE id = %s AND institute_id = %s;
        """,
        (live_class_id, live_class_id, institute_id),
        fetch=False
    )

    # 2. Pre-create LiveKit room
    livekit_url, api_key, api_secret = _get_livekit_config()
    now = int(time.time())
    admin_claims = {
        "iss": api_key,
        "sub": "admin_backend",
        "video": {"roomCreate": True, "roomAdmin": True},
        "exp": now + 600
    }
    admin_token = jwt.encode(admin_claims, api_secret, algorithm="HS256")
    try:
        async with httpx.AsyncClient() as client:
            await client.post(
                f"{livekit_url}/twirp/livekit.RoomService/CreateRoom",
                headers={"Authorization": f"Bearer {admin_token}", "Content-Type": "application/json"},
                json={"name": live_class_id, "empty_timeout": 600, "max_participants": 200},
                timeout=5.0
            )
    except Exception as e:
        print(f"[LiveKit] CreateRoom notice: {e}")

    # 3. Recording starts strictly upon manual user trigger via /live-classes/sessions/{id}/recordings/toggle
    return {"success": True, "message": "Class started successfully", "session_id": live_class_id}


async def _count_livekit_other_participants(room_name: str, exclude_user_id: Optional[str] = None) -> int:
    """Count non-egress active WebRTC participants currently connected in the LiveKit room."""
    livekit_url, api_key, api_secret = _get_livekit_config()
    now = int(time.time())
    admin_claims = {
        "iss": api_key,
        "sub": "admin_backend",
        "video": {"roomCreate": True, "roomAdmin": True, "roomList": True, "room": room_name},
        "exp": now + 120,
    }
    admin_token = jwt.encode(admin_claims, api_secret, algorithm="HS256")
    headers = {"Authorization": f"Bearer {admin_token}", "Content-Type": "application/json"}
    try:
        async with httpx.AsyncClient() as client:
            resp = await client.post(
                f"{livekit_url}/twirp/livekit.RoomService/ListParticipants",
                headers=headers,
                json={"room": room_name},
                timeout=2.5,
            )
            if resp.status_code != 200:
                return 0
            items = resp.json().get("participants", []) or []
            count = 0
            for p in items:
                ident = str(p.get("identity") or "")
                if not ident or ident.startswith("EG_"):
                    continue
                if exclude_user_id and ident == str(exclude_user_id):
                    continue
                count += 1
            return count
    except Exception:
        return 0


async def _count_remaining_active_participants(
    live_class_id: str,
    exclude_user_id: Optional[str] = None,
) -> int:
    """Count remaining active participants across DB and LiveKit SFU."""
    if exclude_user_id:
        db_rows = await exec_sql(
            """
            SELECT COUNT(*)::INT AS cnt
            FROM public.live_class_participants
            WHERE live_class_id = %s AND leave_time IS NULL AND user_id::TEXT != %s;
            """,
            (live_class_id, str(exclude_user_id)),
        )
    else:
        db_rows = await exec_sql(
            """
            SELECT COUNT(*)::INT AS cnt
            FROM public.live_class_participants
            WHERE live_class_id = %s AND leave_time IS NULL;
            """,
            (live_class_id,),
        )
    db_cnt = int((db_rows[0].get("cnt") if db_rows else 0) or 0)

    guest_rows = await exec_sql(
        """
        SELECT COUNT(*)::INT AS cnt
        FROM public.live_class_guest_participants
        WHERE session_id = %s AND approval_status = 'APPROVED'
          AND first_join_at IS NOT NULL AND last_leave_at IS NULL;
        """,
        (live_class_id,),
    )
    guest_cnt = int((guest_rows[0].get("cnt") if guest_rows else 0) or 0)
    lk_cnt = await _count_livekit_other_participants(live_class_id, exclude_user_id=exclude_user_id)
    return max(db_cnt + guest_cnt, lk_cnt)


async def _finalize_end_live_class(
    live_class_id: str,
    institute_id: Optional[str],
    background_tasks: Optional[BackgroundTasks] = None,
    reason: str = "ended_by_host",
) -> None:
    """End a live class session cleanly, close open attendees, compute attendance, and destroy room."""
    session_meta = await exec_sql(
        """
        SELECT institute_id, actual_start_at, scheduled_at, COALESCE(recording_enabled, FALSE) AS recording_enabled,
               COALESCE(recording_status, 'IDLE') AS recording_status
        FROM public.live_classes
        WHERE id = %s;
        """,
        (live_class_id,),
    )
    meta_row = session_meta[0] if session_meta else {}
    resolved_institute_id = institute_id or (str(meta_row.get("institute_id")) if meta_row.get("institute_id") else None)
    was_recording = bool(meta_row.get("recording_enabled")) or str(meta_row.get("recording_status", "")).upper() in ("RECORDING", "ACTIVE", "COMPLETED")
    start_ts = meta_row.get("actual_start_at") or meta_row.get("scheduled_at")
    elapsed_sec = 0
    if start_ts:
        try:
            now_utc = datetime.now(timezone.utc)
            if start_ts.tzinfo is None:
                start_ts = start_ts.replace(tzinfo=timezone.utc)
            elapsed_sec = max(60, int((now_utc - start_ts).total_seconds()))
        except Exception:
            elapsed_sec = 60

    await exec_sql(
        """
        UPDATE public.live_classes
        SET status = 'recorded', is_live = FALSE, actual_end_at = COALESCE(actual_end_at, NOW()),
            recording_status = CASE WHEN COALESCE(recording_enabled, FALSE) OR UPPER(COALESCE(recording_status, '')) IN ('RECORDING','ACTIVE') THEN 'COMPLETED' ELSE COALESCE(recording_status, 'IDLE') END,
            viewer_count = 0, updated_at = NOW()
        WHERE id = %s;
        """,
        (live_class_id,),
        fetch=False,
    )

    await exec_sql(
        """
        UPDATE public.live_class_participants
        SET leave_time = COALESCE(leave_time, NOW()), last_leave_at = NOW(), updated_at = NOW()
        WHERE live_class_id = %s AND leave_time IS NULL;
        """,
        (live_class_id,),
        fetch=False,
    )

    await exec_sql(
        """
        UPDATE public.live_class_guest_participants
        SET last_leave_at = COALESCE(last_leave_at, NOW()), updated_at = NOW()
        WHERE session_id = %s AND last_leave_at IS NULL AND first_join_at IS NOT NULL;
        """,
        (live_class_id,),
        fetch=False,
    )

    await exec_sql(
        """
        UPDATE public.live_class_connection_segments
        SET left_at = NOW(),
            duration_seconds = GREATEST(0, EXTRACT(EPOCH FROM (NOW() - joined_at))::INT)
        WHERE session_id = %s AND left_at IS NULL;
        """,
        (live_class_id,),
        fetch=False,
    )

    if resolved_institute_id:
        await exec_sql(
            "SELECT public.sp_auto_calculate_live_class_attendance(%s::UUID, %s::UUID);",
            (live_class_id, resolved_institute_id),
            fetch=False,
        )

    # Notify all connected WebSocket participants immediately across all workers
    await _live_class_ws_publish(live_class_id, {"type": "session_ended", "session_id": live_class_id, "reason": reason})
    await _live_class_ws_publish(live_class_id, {"type": "meeting.ended", "session_id": live_class_id, "reason": reason})

    if was_recording:
        await cleanup_room_egress_and_delete(live_class_id, elapsed_sec or 60)
    elif background_tasks is not None:
        background_tasks.add_task(cleanup_room_egress_and_delete, live_class_id, elapsed_sec or 60, False)
    else:
        await cleanup_room_egress_and_delete(live_class_id, elapsed_sec or 60, False)


@router.post("/live-classes/{live_class_id}/end")
async def end_live_class(
    live_class_id: str,
    background_tasks: BackgroundTasks,
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """End a live class session for all participants, calculate attendance, and finalize egress."""
    await _finalize_end_live_class(live_class_id, institute_id, background_tasks, reason="ended_by_host")
    return {"success": True, "auto_ended": False, "ended": True, "message": "Class ended for all participants and attendance calculated successfully"}


@router.post("/live-classes/{live_class_id}/heartbeat")
async def heartbeat_live_class_participant(
    live_class_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    clean_lc = _parse_uuid_str(live_class_id)
    if not clean_lc:
        return {"success": True, "session_ended": True, "status": "not_found"}

    await _ensure_ssot_procs()
    role = str(user.get("role") or "student").strip().lower()
    actor_uid = _parse_uuid_str(user.get("id"))
    inst_uid = _parse_uuid_str(institute_id)
    if not actor_uid:
        return {"success": True, "session_ended": True, "status": "invalid_actor"}

    try:
        hb_rows = await exec_sql(
            "SELECT public.sp_live_class_heartbeat(%s::UUID, %s::UUID, %s::UUID, %s::TEXT) AS res;",
            (clean_lc, actor_uid, inst_uid, role),
        )
        if hb_rows and isinstance(hb_rows[0].get("res"), dict):
            return hb_rows[0]["res"]
    except Exception:
        pass

    rows = await exec_sql(
        """
        SELECT status, COALESCE(is_live, FALSE) AS is_live, actual_end_at
        FROM public.live_classes
        WHERE id = %s::uuid
        LIMIT 1;
        """,
        (clean_lc,),
    )
    if not rows:
        return {"success": True, "session_ended": True, "status": "not_found"}

    st = str(rows[0].get("status") or "").strip().lower()
    is_live_flag = bool(rows[0].get("is_live"))
    if st in ("recorded", "completed", "cancelled", "ended") or (not is_live_flag and rows[0].get("actual_end_at") is not None):
        return {"success": True, "session_ended": True, "status": st or "ended"}

    try:
        await exec_sql(
            "SELECT public.sp_register_live_class_participant(%s::UUID, %s::UUID, %s::UUID, %s::TEXT);",
            (clean_lc, actor_uid, inst_uid, role),
            fetch=False,
        )
    except Exception as hb_err:
        logger.warning("[LiveClassHeartbeat] Non-fatal participant registration error for %s: %s", clean_lc, hb_err)
    return {"success": True, "session_ended": False}


@router.post("/live-classes/{live_class_id}/leave")
async def student_leave_live_class(
    live_class_id: str,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Disconnect a host or student cleanly; auto-end the class if nobody remains in the meeting."""
    rows = await exec_sql(
        "SELECT public.sp_student_leave_live_class(%s::UUID, %s::UUID, %s::UUID) AS data;",
        (live_class_id, user["id"], institute_id),
    )
    # Also ensure leave_time is closed if SP or race missed it
    await exec_sql(
        """
        UPDATE public.live_class_participants
        SET leave_time = COALESCE(leave_time, NOW()), last_leave_at = NOW(), updated_at = NOW()
        WHERE live_class_id = %s AND user_id = %s AND leave_time IS NULL;
        """,
        (live_class_id, user["id"]),
        fetch=False,
    )

    remaining = await _count_remaining_active_participants(live_class_id, exclude_user_id=str(user["id"]))
    await _live_class_ws_publish(live_class_id, {"type": "participant_left", "user_id": str(user["id"])})

    if remaining <= 0:
        # Nobody left in the meeting -> auto-end cleanly
        await _finalize_end_live_class(live_class_id, institute_id, background_tasks, reason="empty_room")
        return {
            "success": True,
            "auto_ended": True,
            "remaining_participants": 0,
            "message": "No other participants remained. Meeting ended automatically.",
        }

    # Keep session alive cleanly for remaining participants
    await exec_sql(
        "UPDATE public.live_classes SET viewer_count = %s, updated_at = NOW() WHERE id = %s;",
        (remaining, live_class_id),
        fetch=False,
    )
    base_data = rows[0]["data"] if rows and isinstance(rows[0].get("data"), dict) else {}
    return {
        **base_data,
        "success": True,
        "auto_ended": False,
        "remaining_participants": remaining,
        "message": f"Left meeting. Class continues live with {remaining} participant(s).",
    }


@router.post("/live-classes/watchdog/clean-stale")
async def trigger_stale_classes_watchdog(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Scan and cleanly conclude abandoned live sessions, automatically aggregating institutional attendance."""
    rows = await exec_sql(
        "SELECT public.sp_auto_close_stale_live_classes(%s::UUID) AS data;",
        (institute_id,)
    )
    data = rows[0]["data"] if rows and rows[0].get("data") else {"closed_count": 0}
    return data


@router.post("/live-classes/{live_class_id}/event")
@router.post("/live-classes/{live_class_id}/attendance/mark")
async def record_participant_event(
    live_class_id: str,
    payload: Dict[str, Any],
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """
    Accurately capture join time, leave time, disconnection segments, and heartbeats.
    """
    import json
    action = payload.get("action", "join").upper()
    event_type = "JOIN" if action == "JOIN" else "LEAVE"
    if payload.get("is_rejoin"):
        event_type = "REJOIN"

    rows = await exec_sql(
        "SELECT public.sp_record_participant_connection_event(%s::UUID, %s::UUID, %s::TEXT, NOW(), %s::JSONB) AS data;",
        (live_class_id, user["id"], event_type, json.dumps(payload))
    )
    return {"success": True, "data": rows[0]["data"] if rows else {}}


# ============================================================================
# 5. RECORDINGS MANAGEMENT APIS (UPLOAD, STREAM, DOWNLOAD, CRUD, SHARE, SETTINGS)
# ============================================================================

RECORDINGS_LOCAL_DIR = os.path.join(os.getcwd(), "assets", "recordings")
os.makedirs(RECORDINGS_LOCAL_DIR, exist_ok=True)
ALLOWED_RECORDING_EXTENSIONS = {"mp4", "webm", "mkv", "mov", "avi", "m4v", "ogv", "flv", "wmv", "mp3", "m4a"}
MAX_RECORDING_UPLOAD_BYTES = 500 * 1024 * 1024  # 500 MB


def _safe_uuid(val: Optional[str]) -> Optional[str]:
    if not val:
        return None
    try:
        return str(uuid.UUID(str(val).strip()))
    except Exception:
        return None


def _resolve_local_recording_path(rec: Dict[str, Any]) -> Optional[str]:
    """Find locally stored recording binary if present."""
    storage_key = (rec.get("storage_key") or "").strip().lstrip("/")
    if storage_key:
        candidate = os.path.join(RECORDINGS_LOCAL_DIR, storage_key.replace("/", os.sep))
        if os.path.isfile(candidate):
            return candidate
        # Also support basename in institute folder
        institute_id = str(rec.get("institute_id") or "")
        if institute_id:
            candidate2 = os.path.join(RECORDINGS_LOCAL_DIR, institute_id, os.path.basename(storage_key))
            if os.path.isfile(candidate2):
                return candidate2
    rec_id = str(rec.get("id") or "")
    institute_id = str(rec.get("institute_id") or "")
    for ext in ALLOWED_RECORDING_EXTENSIONS:
        p1 = os.path.join(RECORDINGS_LOCAL_DIR, institute_id, f"{rec_id}.{ext}")
        if os.path.isfile(p1):
            return p1
        p2 = os.path.join(RECORDINGS_LOCAL_DIR, f"{rec_id}.{ext}")
        if os.path.isfile(p2):
            return p2
    return None


def _resolve_storage_candidate_urls(rec: Dict[str, Any]) -> List[str]:
    """Build internal/public URLs to attempt when streaming/downloading from Supabase Storage."""
    urls: List[str] = []
    storage_key = (rec.get("storage_key") or "").strip().lstrip("/")
    raw_url = (rec.get("recording_url") or "").strip()
    supabase_internal = os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/")
    storage_internal = "http://storage:5000"

    if raw_url and "/storage/v1/object/" in raw_url:
        suffix = raw_url.split("/storage/v1/object/", 1)[1].lstrip("/")
        if suffix.startswith("public/"):
            suffix_obj = suffix[len("public/"):]
            urls.append(f"{storage_internal}/object/public/{suffix_obj}")
            urls.append(f"{supabase_internal}/storage/v1/object/public/{suffix_obj}")
        else:
            urls.append(f"{storage_internal}/object/{suffix}")
            urls.append(f"{supabase_internal}/storage/v1/object/{suffix}")

    if storage_key:
        bucket = minio_client.bucket_name or "live-classes"
        urls.append(f"{storage_internal}/object/public/{bucket}/{storage_key}")
        urls.append(f"{supabase_internal}/storage/v1/object/public/{bucket}/{storage_key}")

    if raw_url.startswith("http://") or raw_url.startswith("https://"):
        if "/api/live-classes/recordings/" not in raw_url:
            urls.append(raw_url)
    return urls


async def _fetch_recording_for_institute(recording_id: str, institute_id: str) -> Dict[str, Any]:
    rows = await exec_sql(
        """
        SELECT r.*, c.institute_id AS live_class_institute_id, c.title AS live_class_title
        FROM public.live_class_recordings r
        LEFT JOIN public.live_classes c ON c.id = r.live_class_id
        WHERE r.id = %s::UUID AND r.deleted_at IS NULL
          AND COALESCE(r.institute_id, c.institute_id) = %s::UUID;
        """,
        (recording_id, institute_id),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Recording not found")
    return rows[0]


@router.get("/live-classes/recordings")
async def list_recordings(
    class_id: Optional[str] = Query(None),
    subject_id: Optional[str] = Query(None),
    teacher_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    status_filter: Optional[str] = Query(None, alias="status"),
    page: int = Query(1, ge=1),
    page_size: int = Query(8, ge=1, le=50),
    sort_by: str = Query("created_at"),
    sort_order: str = Query("DESC"),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Paginated recordings table."""
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_recordings_list(%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::INT, %s::INT, %s::TEXT, %s::TEXT) AS data;",
        (institute_id, _safe_uuid(class_id), _safe_uuid(subject_id), _safe_uuid(teacher_id), search, status_filter, page, page_size, sort_by, sort_order)
    )
    if not rows or not rows[0].get("data"):
        return {"success": True, "data": {"items": [], "total_count": 0, "page": page}}
    return {"success": True, "data": rows[0]["data"]}


@router.get("/live-classes/recordings/settings")
async def get_recording_settings(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch persisted recording & auto-rules settings for the institute."""
    rows = await exec_sql(
        """
        SELECT auto_recording, cloud_storage, default_retention_days, recording_quality,
               allow_student_download, COALESCE(auto_rules, '{}'::jsonb) AS auto_rules, updated_at
        FROM public.live_class_recording_settings
        WHERE institute_id = %s::UUID;
        """,
        (institute_id,),
    )
    if rows:
        return {"success": True, "data": rows[0]}
    return {
        "success": True,
        "data": {
            "auto_recording": True,
            "cloud_storage": True,
            "default_retention_days": 180,
            "recording_quality": "HD (720p)",
            "allow_student_download": True,
            "auto_rules": {},
        },
    }


@router.post("/live-classes/recordings/settings")
@router.put("/live-classes/recordings/settings")
async def save_recording_settings(
    payload: Dict[str, Any] = Body(...),
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Persist recording configuration and auto-recording rules for the institute."""
    auto_recording = bool(payload.get("auto_recording", True))
    cloud_storage = bool(payload.get("cloud_storage", True))
    default_retention_days = int(payload.get("default_retention_days", 180) or 180)
    recording_quality = str(payload.get("recording_quality", "HD (720p)") or "HD (720p)")
    allow_student_download = bool(payload.get("allow_student_download", True))
    auto_rules = payload.get("auto_rules") if isinstance(payload.get("auto_rules"), dict) else {}

    rows = await exec_sql(
        """
        INSERT INTO public.live_class_recording_settings (
            institute_id, auto_recording, cloud_storage, default_retention_days,
            recording_quality, allow_student_download, auto_rules, updated_by, updated_at
        ) VALUES (
            %s::UUID, %s, %s, %s, %s, %s, %s::JSONB, %s::UUID, NOW()
        )
        ON CONFLICT (institute_id) DO UPDATE SET
            auto_recording = EXCLUDED.auto_recording,
            cloud_storage = EXCLUDED.cloud_storage,
            default_retention_days = EXCLUDED.default_retention_days,
            recording_quality = EXCLUDED.recording_quality,
            allow_student_download = EXCLUDED.allow_student_download,
            auto_rules = CASE
                WHEN EXCLUDED.auto_rules = '{}'::jsonb AND public.live_class_recording_settings.auto_rules IS NOT NULL
                THEN public.live_class_recording_settings.auto_rules
                ELSE EXCLUDED.auto_rules
            END,
            updated_by = EXCLUDED.updated_by,
            updated_at = NOW()
        RETURNING auto_recording, cloud_storage, default_retention_days, recording_quality,
                  allow_student_download, auto_rules, updated_at;
        """,
        (
            institute_id,
            auto_recording,
            cloud_storage,
            default_retention_days,
            recording_quality,
            allow_student_download,
            json.dumps(auto_rules),
            user["id"],
        ),
    )
    return {
        "success": True,
        "message": "Recording settings saved",
        "data": rows[0] if rows else payload,
    }


@router.post("/live-classes/recordings/upload")
async def upload_recording_file(
    file: Optional[UploadFile] = File(None),
    title: str = Form(...),
    description: Optional[str] = Form(None),
    class_id: Optional[str] = Form(None),
    section_id: Optional[str] = Form(None),
    subject_id: Optional[str] = Form(None),
    teacher_id: Optional[str] = Form(None),
    teacher_name: Optional[str] = Form(None),
    live_class_id: Optional[str] = Form(None),
    duration_seconds: int = Form(0),
    duration_minutes: int = Form(0),
    visibility: str = Form("CLASS"),
    recording_type: str = Form("Uploaded Recording"),
    external_url: Optional[str] = Form(None),
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Upload a real local video/media recording and persist metadata + storage."""
    clean_title = (title or "").strip()
    if not clean_title:
        raise HTTPException(status_code=400, detail="Recording title is required")

    rec_id = str(uuid.uuid4())
    file_size = 0
    mime_type = "video/mp4"
    storage_key = None
    storage_provider = "local"
    saved_url = f"/api/live-classes/recordings/{rec_id}/stream"

    if file is not None and file.filename:
        safe_name = os.path.basename(file.filename)
        ext = safe_name.rsplit(".", 1)[-1].lower() if "." in safe_name else "mp4"
        if ext not in ALLOWED_RECORDING_EXTENSIONS:
            raise HTTPException(status_code=400, detail=f"Unsupported media format '.{ext}'")

        mime_type = file.content_type or mimetypes.guess_type(safe_name)[0] or "video/mp4"
        rel_key = f"{institute_id}/{rec_id}.{ext}"
        institute_dir = os.path.join(RECORDINGS_LOCAL_DIR, str(institute_id))
        os.makedirs(institute_dir, exist_ok=True)
        local_path = os.path.join(institute_dir, f"{rec_id}.{ext}")

        total_read = 0
        try:
            with open(local_path, "wb") as out_f:
                while True:
                    chunk = await file.read(1024 * 1024)
                    if not chunk:
                        break
                    total_read += len(chunk)
                    if total_read > MAX_RECORDING_UPLOAD_BYTES:
                        out_f.close()
                        os.remove(local_path)
                        raise HTTPException(status_code=413, detail="Recording exceeds maximum size of 500 MB")
                    out_f.write(chunk)
        except HTTPException:
            raise
        except Exception as e:
            raise HTTPException(status_code=500, detail=f"Failed to store video file: {e}")

        if total_read == 0:
            if os.path.exists(local_path):
                os.remove(local_path)
            raise HTTPException(status_code=400, detail="Uploaded video file is empty")

        file_size = total_read
        storage_key = rel_key

        # Mirror to S3 / Supabase Storage best-effort when <= 100 MB
        if total_read <= 100 * 1024 * 1024 and minio_client.s3:
            try:
                minio_client.ensure_bucket_and_public_policy()
                with open(local_path, "rb") as f_in:
                    minio_client.s3.put_object(
                        Bucket=minio_client.bucket_name,
                        Key=rel_key,
                        Body=f_in,
                        ContentType=mime_type,
                    )
                storage_provider = "hybrid"
            except Exception as e:
                print(f"[Recordings] S3 mirror skipped (local stream active): {e}")
    elif external_url and external_url.strip():
        saved_url = external_url.strip()
        storage_provider = "external"
    else:
        raise HTTPException(status_code=400, detail="Please attach a video file or provide a valid video URL")

    final_duration_sec = duration_seconds if duration_seconds > 0 else max(60, (duration_minutes or 1) * 60)
    vis_upper = (visibility or "CLASS").strip().upper()
    if vis_upper not in ("CLASS", "INSTITUTE", "SHARED", "PRIVATE"):
        vis_upper = "CLASS"

    tags_list = ["upload"]
    if vis_upper in ("INSTITUTE", "SHARED"):
        tags_list.append("shared")
    elif vis_upper == "PRIVATE":
        tags_list.append("private")
    else:
        tags_list.append("class_only")

    resolved_teacher_id = _safe_uuid(teacher_id) or str(user["id"])
    resolved_teacher_name = (teacher_name or user.get("full_name") or "Teacher").strip()

    await exec_sql(
        """
        INSERT INTO public.live_class_recordings (
            id, live_class_id, institute_id, class_id, section_id, subject_id,
            teacher_id, teacher_name, title, description, recording_url,
            storage_provider, storage_key, mime_type, duration, file_size,
            processing_status, visibility, recording_type, tags,
            created_by, updated_by, uploaded_by
        ) VALUES (
            %s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::UUID,
            %s::UUID, %s, %s, %s, %s,
            %s, %s, %s, %s, %s,
            'Processed', %s, %s, %s::JSONB,
            %s::UUID, %s::UUID, %s::UUID
        );
        """,
        (
            rec_id,
            _safe_uuid(live_class_id),
            institute_id,
            _safe_uuid(class_id),
            _safe_uuid(section_id),
            _safe_uuid(subject_id),
            resolved_teacher_id,
            resolved_teacher_name,
            clean_title,
            (description or "").strip() or None,
            saved_url,
            storage_provider,
            storage_key,
            mime_type,
            final_duration_sec,
            file_size,
            vis_upper,
            recording_type or "Uploaded Recording",
            json.dumps(tags_list),
            user["id"],
            user["id"],
            user["id"],
        ),
        fetch=False,
    )

    # Fetch rich formatted record back from SP
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_recordings_list(%s::UUID, NULL, NULL, NULL, %s::TEXT, NULL, 1, 10) AS data;",
        (institute_id, clean_title),
    )
    items = (rows[0].get("data") or {}).get("items", []) if rows else []
    created_item = next((i for i in items if str(i.get("id")) == rec_id), None)
    return {
        "success": True,
        "message": "Recording uploaded and published successfully",
        "data": created_item or {"id": rec_id, "title": clean_title, "recording_url": saved_url},
    }


@router.post("/live-classes/recordings/bulk-delete")
async def bulk_delete_recordings(
    payload: Dict[str, Any] = Body(...),
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Bulk soft-delete recordings for this institute."""
    raw_ids = payload.get("recording_ids") or payload.get("ids") or []
    valid_ids = [uid for uid in (_safe_uuid(x) for x in raw_ids) if uid]
    if not valid_ids:
        raise HTTPException(status_code=400, detail="No valid recording IDs supplied")

    rows = await exec_sql(
        """
        SELECT r.id::TEXT AS id, r.storage_key, COALESCE(r.institute_id, c.institute_id)::TEXT AS institute_id
        FROM public.live_class_recordings r
        LEFT JOIN public.live_classes c ON c.id = r.live_class_id
        WHERE r.id = ANY(%s::UUID[]) AND COALESCE(r.institute_id, c.institute_id) = %s::UUID AND r.deleted_at IS NULL;
        """,
        (valid_ids, institute_id),
    )
    await exec_sql(
        """
        UPDATE public.live_class_recordings r
        SET deleted_at = NOW(), updated_by = %s::UUID, updated_at = NOW()
        FROM (SELECT %s::UUID[] AS ids) q
        WHERE r.id = ANY(q.ids)
          AND r.id = ANY(%s::UUID[])
          AND COALESCE(r.institute_id, (SELECT c.institute_id FROM public.live_classes c WHERE c.id = r.live_class_id)) = %s::UUID;
        """,
        (user["id"], [r["id"] for r in rows], valid_ids, institute_id),
        fetch=False,
    )
    for row in rows:
        local_path = _resolve_local_recording_path(row)
        if local_path and os.path.isfile(local_path):
            try:
                os.remove(local_path)
            except Exception:
                pass
    return {"success": True, "deleted_count": len(rows), "message": f"Deleted {len(rows)} recording(s)"}


@router.get("/live-classes/recordings/{recording_id}")
async def get_recording(
    recording_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Get single recording details."""
    rec = await _fetch_recording_for_institute(recording_id, institute_id)
    return {"success": True, "data": rec}


@router.patch("/live-classes/recordings/{recording_id}")
@router.put("/live-classes/recordings/{recording_id}")
async def update_recording(
    recording_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Update recording title, description, class/section/subject mapping, and audience visibility."""
    rec = await _fetch_recording_for_institute(recording_id, institute_id)

    new_title = (payload.get("title") if "title" in payload else rec.get("title") or "").strip()
    if not new_title:
        raise HTTPException(status_code=400, detail="Recording title cannot be empty")

    new_desc = payload.get("description") if "description" in payload else rec.get("description")
    new_class_id = _safe_uuid(payload.get("class_id")) if "class_id" in payload else (str(rec["class_id"]) if rec.get("class_id") else None)
    new_section_id = _safe_uuid(payload.get("section_id")) if "section_id" in payload else (str(rec["section_id"]) if rec.get("section_id") else None)
    new_subject_id = _safe_uuid(payload.get("subject_id")) if "subject_id" in payload else (str(rec["subject_id"]) if rec.get("subject_id") else None)
    new_teacher_name = (payload.get("teacher_name") if "teacher_name" in payload else rec.get("teacher_name"))
    new_vis = str(payload.get("visibility") if "visibility" in payload else rec.get("visibility") or "CLASS").upper()
    if new_vis not in ("CLASS", "INSTITUTE", "SHARED", "PRIVATE"):
        new_vis = "CLASS"

    new_duration = rec.get("duration") or 0
    if "duration_minutes" in payload and payload["duration_minutes"] is not None:
        new_duration = max(60, int(payload["duration_minutes"]) * 60)
    elif "duration_seconds" in payload and payload["duration_seconds"] is not None:
        new_duration = max(1, int(payload["duration_seconds"]))

    existing_tags = rec.get("tags") if isinstance(rec.get("tags"), list) else []
    cleaned_tags = [t for t in existing_tags if t not in ("shared", "class_only", "private")]
    if new_vis in ("INSTITUTE", "SHARED"):
        cleaned_tags.append("shared")
    elif new_vis == "PRIVATE":
        cleaned_tags.append("private")
    else:
        cleaned_tags.append("class_only")

    await exec_sql(
        """
        UPDATE public.live_class_recordings
        SET title = %s,
            description = %s,
            class_id = %s::UUID,
            section_id = %s::UUID,
            subject_id = %s::UUID,
            teacher_name = %s,
            visibility = %s,
            duration = %s,
            tags = %s::JSONB,
            updated_by = %s::UUID,
            updated_at = NOW()
        WHERE id = %s::UUID;
        """,
        (
            new_title,
            new_desc,
            new_class_id,
            new_section_id,
            new_subject_id,
            new_teacher_name,
            new_vis,
            new_duration,
            json.dumps(cleaned_tags),
            user["id"],
            recording_id,
        ),
        fetch=False,
    )

    updated = await _fetch_recording_for_institute(recording_id, institute_id)
    return {"success": True, "message": "Recording updated successfully", "data": updated}


@router.get("/live-classes/recordings/{recording_id}/stream")
async def stream_recording(
    recording_id: str,
    request: Request,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Stream recording with HTTP 206 Partial Content Range support for HTML5 playback & seeking."""
    rec = await _fetch_recording_for_institute(recording_id, institute_id)
    mime = rec.get("mime_type") or "video/mp4"
    local_path = _resolve_local_recording_path(rec)

    if local_path and os.path.isfile(local_path):
        file_size = os.path.getsize(local_path)
        range_header = request.headers.get("range")
        if range_header:
            match = re.match(r"bytes=(\d+)-(\d*)", range_header.strip())
            if match:
                start = int(match.group(1))
                end = int(match.group(2)) if match.group(2) else min(start + (2 * 1024 * 1024) - 1, file_size - 1)
                end = min(end, file_size - 1)
                if start >= file_size or start > end:
                    return Response(status_code=416, headers={"Content-Range": f"bytes */{file_size}"})
                chunk_len = end - start + 1

                def _iter_range():
                    with open(local_path, "rb") as f:
                        f.seek(start)
                        remaining = chunk_len
                        while remaining > 0:
                            data = f.read(min(262144, remaining))
                            if not data:
                                break
                            remaining -= len(data)
                            yield data

                return StreamingResponse(
                    _iter_range(),
                    status_code=206,
                    media_type=mime,
                    headers={
                        "Content-Range": f"bytes {start}-{end}/{file_size}",
                        "Accept-Ranges": "bytes",
                        "Content-Length": str(chunk_len),
                        "Access-Control-Expose-Headers": "Content-Range, Accept-Ranges, Content-Length",
                        "Cache-Control": "no-cache",
                    },
                )

        def _iter_full():
            with open(local_path, "rb") as f:
                while True:
                    data = f.read(524288)
                    if not data:
                        break
                    yield data

        return StreamingResponse(
            _iter_full(),
            status_code=200,
            media_type=mime,
            headers={
                "Accept-Ranges": "bytes",
                "Content-Length": str(file_size),
                "Access-Control-Expose-Headers": "Content-Range, Accept-Ranges, Content-Length",
            },
        )

    # Fast direct MinIO S3 Byte-Range streaming before Supabase/external fallback
    if minio_client.s3:
        s3_keys = []
        raw_sk = (rec.get("storage_key") or "").strip().lstrip("/")
        if raw_sk:
            s3_keys.append(raw_sk)
        if rec.get("id"):
            s3_keys.append(f"{rec['id']}.mp4")
        if rec.get("live_class_id"):
            s3_keys.append(f"{rec['live_class_id']}.mp4")
        for sk in s3_keys:
            try:
                head = minio_client.s3.head_object(Bucket=minio_client.bucket_name, Key=sk)
                total_len = int(head.get("ContentLength") or 0)
                if total_len > 0:
                    range_hdr = request.headers.get("range")
                    if range_hdr:
                        m_rng = re.match(r"bytes=(\d+)-(\d*)", range_hdr.strip())
                        if m_rng:
                            r_start = int(m_rng.group(1))
                            r_end = int(m_rng.group(2)) if m_rng.group(2) else min(r_start + (2 * 1024 * 1024) - 1, total_len - 1)
                            r_end = min(r_end, total_len - 1)
                            if r_start >= total_len or r_start > r_end:
                                return Response(status_code=416, headers={"Content-Range": f"bytes */{total_len}"})
                            obj = minio_client.s3.get_object(Bucket=minio_client.bucket_name, Key=sk, Range=f"bytes={r_start}-{r_end}")
                            c_len = r_end - r_start + 1
                            return StreamingResponse(
                                obj["Body"].iter_chunks(chunk_size=262144),
                                status_code=206,
                                media_type=mime,
                                headers={
                                    "Content-Range": f"bytes {r_start}-{r_end}/{total_len}",
                                    "Accept-Ranges": "bytes",
                                    "Content-Length": str(c_len),
                                    "Access-Control-Expose-Headers": "Content-Range, Accept-Ranges, Content-Length",
                                    "Cache-Control": "no-cache",
                                },
                            )
                    obj = minio_client.s3.get_object(Bucket=minio_client.bucket_name, Key=sk)
                    return StreamingResponse(
                        obj["Body"].iter_chunks(chunk_size=524288),
                        status_code=200,
                        media_type=mime,
                        headers={
                            "Accept-Ranges": "bytes",
                            "Content-Length": str(total_len),
                            "Access-Control-Expose-Headers": "Content-Range, Accept-Ranges, Content-Length",
                        },
                    )
            except Exception:
                continue

    # Proxy from trusted internal storage or SSRF-validated external URL (never blindly redirect)
    from app.core.ssrf import validate_external_url
    internal_prefixes = (
        "http://storage:5000",
        "http://kong:8000",
        "http://supabase-kong:8000",
        os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/"),
        os.environ.get("SUPABASE_STORAGE_INTERNAL_URL", "http://storage:5000").rstrip("/"),
    )
    for target_url in _resolve_storage_candidate_urls(rec):
        if not (target_url.startswith("http://") or target_url.startswith("https://")):
            continue
        is_internal = any(target_url.startswith(p) for p in internal_prefixes if p)
        if not is_internal:
            try:
                validate_external_url(target_url)
            except Exception:
                continue
        fwd_headers = {}
        if request.headers.get("range"):
            fwd_headers["Range"] = request.headers["range"]
        try:
            client = httpx.AsyncClient(timeout=30.0, follow_redirects=False)
            req = client.build_request("GET", target_url, headers=fwd_headers)
            upstream = await client.send(req, stream=True)
            if upstream.status_code in (200, 206):
                resp_headers = {"Accept-Ranges": "bytes"}
                for h in ("Content-Range", "Content-Length", "Content-Type"):
                    if h in upstream.headers:
                        resp_headers[h] = upstream.headers[h]
                resp_headers["Access-Control-Expose-Headers"] = "Content-Range, Accept-Ranges, Content-Length"

                async def _stream_iter(c=client, u=upstream):
                    try:
                        async for chunk in u.aiter_bytes(chunk_size=262144):
                            yield chunk
                    finally:
                        await u.aclose()
                        await c.aclose()

                return StreamingResponse(
                    _stream_iter(),
                    status_code=upstream.status_code,
                    media_type=upstream.headers.get("content-type", mime),
                    headers=resp_headers,
                )
            await upstream.aclose()
            await client.aclose()
        except Exception:
            continue

    raise HTTPException(status_code=404, detail="Video binary is not available for this recording")


@router.get("/live-classes/recordings/{recording_id}/download")
async def download_recording(
    recording_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Download recording file, enforce student policy, increment downloads_count, and log event."""
    rec = await _fetch_recording_for_institute(recording_id, institute_id)

    if str(user.get("role", "")).lower() == "student":
        cfg_rows = await exec_sql(
            "SELECT allow_student_download FROM public.live_class_recording_settings WHERE institute_id = %s::UUID;",
            (institute_id,),
        )
        if cfg_rows and cfg_rows[0].get("allow_student_download") is False:
            raise HTTPException(status_code=403, detail="Downloads are currently disabled for students by administrator policy")

    raw_title = (rec.get("title") or "recording").strip()
    safe_base = re.sub(r'[^a-zA-Z0-9_\-\s\.]+', '', raw_title).strip().replace(" ", "_") or "recording"
    mime = rec.get("mime_type") or "video/mp4"
    storage_key = rec.get("storage_key") or ""
    ext = storage_key.rsplit(".", 1)[-1].lower() if "." in storage_key else "mp4"
    filename = f"{safe_base}.{ext}" if not safe_base.lower().endswith(f".{ext}") else safe_base

    async def _record_download_event():
        await exec_sql(
            "UPDATE public.live_class_recordings SET downloads_count = COALESCE(downloads_count, 0) + 1, updated_at = NOW() WHERE id = %s::UUID;",
            (recording_id,),
            fetch=False,
        )
        await exec_sql(
            "INSERT INTO public.live_class_recording_events (recording_id, institute_id, user_id, event_type) VALUES (%s::UUID, %s::UUID, %s::UUID, 'download');",
            (recording_id, institute_id, user["id"]),
            fetch=False,
        )

    local_path = _resolve_local_recording_path(rec)
    if local_path and os.path.isfile(local_path):
        await _record_download_event()
        return FileResponse(
            path=local_path,
            media_type=mime,
            filename=filename,
            headers={"Access-Control-Expose-Headers": "Content-Disposition"},
        )

    if minio_client.s3:
        s3_keys = [k for k in ((rec.get("storage_key") or "").strip().lstrip("/"), f"{rec['id']}.mp4" if rec.get("id") else "", f"{rec['live_class_id']}.mp4" if rec.get("live_class_id") else "") if k]
        for sk in s3_keys:
            try:
                head = minio_client.s3.head_object(Bucket=minio_client.bucket_name, Key=sk)
                total_len = int(head.get("ContentLength") or 0)
                if total_len > 0:
                    obj = minio_client.s3.get_object(Bucket=minio_client.bucket_name, Key=sk)
                    await _record_download_event()
                    return StreamingResponse(
                        obj["Body"].iter_chunks(chunk_size=524288),
                        media_type=mime,
                        headers={
                            "Content-Disposition": f'attachment; filename="{filename}"',
                            "Content-Length": str(total_len),
                            "Access-Control-Expose-Headers": "Content-Disposition",
                        },
                    )
            except Exception:
                continue

    from app.core.ssrf import validate_external_url
    internal_prefixes = (
        "http://edushamiit-storage:5000",
        "http://edushamiit-kong:8000",
        os.environ.get("SUPABASE_URL", "http://edushamiit-kong:8000").rstrip("/"),
        os.environ.get("SUPABASE_STORAGE_INTERNAL_URL", "http://edushamiit-storage:5000").rstrip("/"),
    )
    for target_url in _resolve_storage_candidate_urls(rec):
        if not (target_url.startswith("http://") or target_url.startswith("https://")):
            continue
        is_internal = any(target_url.startswith(p) for p in internal_prefixes if p)
        if not is_internal:
            try:
                validate_external_url(target_url)
            except Exception:
                continue
        try:
            client = httpx.AsyncClient(timeout=30.0, follow_redirects=False)
            req = client.build_request("GET", target_url)
            upstream = await client.send(req, stream=True)
            if upstream.status_code == 200:
                await _record_download_event()
                async def _dl_iter(c=client, u=upstream):
                    try:
                        async for chunk in u.aiter_bytes(chunk_size=524288):
                            yield chunk
                    finally:
                        await u.aclose()
                        await c.aclose()
                return StreamingResponse(
                    _dl_iter(),
                    media_type=mime,
                    headers={
                        "Content-Disposition": f'attachment; filename="{filename}"',
                        "Access-Control-Expose-Headers": "Content-Disposition",
                    },
                )
            await upstream.aclose()
            await client.aclose()
        except Exception:
            continue

    raise HTTPException(status_code=404, detail="No downloadable video file found for this recording")


@router.post("/live-classes/recordings/{recording_id}/view")
async def record_recording_view(
    recording_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Increment views_count and log analytics event when a recording is played."""
    await _fetch_recording_for_institute(recording_id, institute_id)
    rows = await exec_sql(
        """
        UPDATE public.live_class_recordings
        SET views_count = COALESCE(views_count, 0) + 1, updated_at = NOW()
        WHERE id = %s::UUID
        RETURNING views_count;
        """,
        (recording_id,),
    )
    await exec_sql(
        "INSERT INTO public.live_class_recording_events (recording_id, institute_id, user_id, event_type) VALUES (%s::UUID, %s::UUID, %s::UUID, 'view');",
        (recording_id, institute_id, user["id"]),
        fetch=False,
    )
    return {"success": True, "views": rows[0]["views_count"] if rows else 1}


@router.delete("/live-classes/recordings/{recording_id}")
async def delete_recording(
    recording_id: str,
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Soft delete recording record and remove local binary if present."""
    rec = await _fetch_recording_for_institute(recording_id, institute_id)
    await exec_sql(
        "UPDATE public.live_class_recordings SET deleted_at = NOW(), updated_by = %s::UUID, updated_at = NOW() WHERE id = %s::UUID;",
        (user["id"], recording_id),
        fetch=False,
    )
    local_path = _resolve_local_recording_path(rec)
    if local_path and os.path.isfile(local_path):
        try:
            os.remove(local_path)
        except Exception:
            pass
    if rec.get("storage_key") and minio_client.s3:
        try:
            minio_client.delete_file(rec["storage_key"])
        except Exception:
            pass
    return {"success": True, "message": "Recording deleted successfully"}


@router.get("/live-classes/recordings/{recording_id}/shares")
async def list_recording_shares(
    recording_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """List all active Class/Section/Individual shares for a recording."""
    await _fetch_recording_for_institute(recording_id, institute_id)
    rows = await exec_sql(
        """
        SELECT id::TEXT AS id, recording_id::TEXT AS recording_id, target_type,
               target_id::TEXT AS target_id, target_label, access_level,
               capabilities, created_at, expires_at
        FROM public.live_class_recording_shares
        WHERE recording_id = %s::UUID AND institute_id = %s::UUID
        ORDER BY created_at DESC;
        """,
        (recording_id, institute_id),
    )
    return {"success": True, "data": rows}


@router.delete("/live-classes/recordings/{recording_id}/shares/{share_id}")
async def revoke_recording_share(
    recording_id: str,
    share_id: str,
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Revoke a specific recording share entry and refresh shared_count."""
    await _fetch_recording_for_institute(recording_id, institute_id)
    await exec_sql(
        "DELETE FROM public.live_class_recording_shares WHERE id = %s::UUID AND recording_id = %s::UUID AND institute_id = %s::UUID;",
        (share_id, recording_id, institute_id),
        fetch=False,
    )
    cnt_rows = await exec_sql(
        "SELECT COUNT(*)::INT AS cnt FROM public.live_class_recording_shares WHERE recording_id = %s::UUID;",
        (recording_id,),
    )
    cnt = cnt_rows[0]["cnt"] if cnt_rows else 0
    await exec_sql(
        "UPDATE public.live_class_recordings SET shared_count = %s, updated_at = NOW() WHERE id = %s::UUID;",
        (cnt, recording_id),
        fetch=False,
    )
    return {"success": True, "shared_count": cnt, "message": "Share revoked"}


@router.post("/live-classes/recordings/{recording_id}/share/batch")
async def share_recording_batch(
    recording_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Share recording with Class/Multiple Sections (Students/Teachers) OR Multiple Searched Individuals."""
    rec = await _fetch_recording_for_institute(recording_id, institute_id)

    mode = str(payload.get("mode", "individual")).lower()
    access_level = str(payload.get("access_level", "VIEW")).upper()
    if access_level not in ("VIEW", "DOWNLOAD", "MANAGE"):
        access_level = "VIEW"
    capabilities = payload.get("capabilities") if isinstance(payload.get("capabilities"), dict) else {}
    expires_at = payload.get("expires_at")

    created_shares: List[Dict[str, Any]] = []
    granted_user_ids: set = set()

    async def _upsert_share(target_type: str, target_id: Optional[str], target_label: str):
        rows = await exec_sql(
            """
            INSERT INTO public.live_class_recording_shares (
                recording_id, institute_id, shared_by, target_type, target_id,
                target_label, access_level, capabilities, expires_at
            ) VALUES (
                %s::UUID, %s::UUID, %s::UUID, %s, %s::UUID, %s, %s, %s::JSONB, %s::TIMESTAMPTZ
            )
            ON CONFLICT (recording_id, target_type, COALESCE(target_id, '00000000-0000-0000-0000-000000000000'::uuid), target_label)
            DO UPDATE SET
                access_level = EXCLUDED.access_level,
                capabilities = EXCLUDED.capabilities,
                expires_at = EXCLUDED.expires_at,
                shared_by = EXCLUDED.shared_by,
                updated_at = NOW()
            RETURNING id::TEXT AS id, recording_id::TEXT AS recording_id, target_type,
                      target_id::TEXT AS target_id, target_label, access_level, capabilities, created_at;
            """,
            (
                recording_id,
                institute_id,
                user["id"],
                target_type,
                _safe_uuid(target_id),
                target_label,
                access_level,
                json.dumps(capabilities),
                expires_at,
            ),
        )
        if rows:
            created_shares.append(rows[0])

    if mode == "class_sections":
        class_id = _safe_uuid(payload.get("class_id"))
        class_name = (payload.get("class_name") or "Class").strip()
        sections = payload.get("sections") or []
        include_students = bool(payload.get("include_students", True))
        include_teachers = bool(payload.get("include_teachers", True))
        explicit_users = payload.get("users") or []

        audience_parts = []
        if include_students:
            audience_parts.append("Students")
        if include_teachers:
            audience_parts.append("Teachers")
        audience_suffix = f" ({' & '.join(audience_parts)})" if audience_parts else ""

        if sections:
            for sec in sections:
                sec_id = _safe_uuid(sec.get("id"))
                sec_name = (sec.get("name") or "Section").strip()
                label = f"{class_name} - {sec_name}{audience_suffix}"
                await _upsert_share("section", sec_id, label)
        elif class_id:
            await _upsert_share("class", class_id, f"{class_name} (All Sections){audience_suffix}")
        else:
            raise HTTPException(status_code=400, detail="Select at least one Class or Section")

        for u in explicit_users:
            uid = _safe_uuid(u.get("id"))
            if uid:
                granted_user_ids.add(uid)
                if payload.get("persist_individual_rows"):
                    u_label = (u.get("full_name") or "User").strip()
                    await _upsert_share("user", uid, u_label)

        if not granted_user_ids and class_id:
            sec_ids = [s for s in (_safe_uuid(sec.get("id")) for sec in sections) if s]
            if include_students:
                stu_sql = """
                    SELECT DISTINCT student_id::TEXT AS uid
                    FROM public.student_class_assignments
                    WHERE institute_id = %s::UUID AND class_id = %s::UUID AND UPPER(COALESCE(status, 'ACTIVE')) = 'ACTIVE'
                """
                stu_params: List[Any] = [institute_id, class_id]
                if sec_ids:
                    stu_sql += " AND section_id = ANY(%s::UUID[])"
                    stu_params.append(sec_ids)
                for r in await exec_sql(stu_sql + ";", tuple(stu_params)):
                    if r.get("uid"):
                        granted_user_ids.add(r["uid"])
            if include_teachers:
                no_sec = len(sec_ids) == 0
                for r in await exec_sql(
                    """
                    SELECT DISTINCT tid::TEXT AS uid FROM (
                        SELECT teacher_id AS tid FROM public.class_teacher_assignments
                        WHERE institute_id = %s::UUID AND class_id = %s::UUID AND (%s::BOOLEAN OR section_id IS NULL OR section_id = ANY(%s::UUID[]))
                        UNION
                        SELECT teacher_id AS tid FROM public.section_subject_teachers
                        WHERE institute_id = %s::UUID AND class_id = %s::UUID AND UPPER(COALESCE(status, 'ACTIVE')) = 'ACTIVE'
                          AND (%s::BOOLEAN OR section_id IS NULL OR section_id = ANY(%s::UUID[]))
                    ) q;
                    """,
                    (institute_id, class_id, no_sec, sec_ids, institute_id, class_id, no_sec, sec_ids),
                ):
                    if r.get("uid"):
                        granted_user_ids.add(r["uid"])
    elif mode == "individual":
        users_list = payload.get("users") or []
        if not users_list:
            raise HTTPException(status_code=400, detail="Select at least one student or teacher")
        for u in users_list:
            uid = _safe_uuid(u.get("id"))
            u_name = (u.get("full_name") or "Member").strip()
            u_role = (u.get("role") or "").strip()
            label = f"{u_name} ({u_role})" if u_role else u_name
            if uid:
                granted_user_ids.add(uid)
            await _upsert_share("user", uid, label)
    else:
        target_label = (payload.get("target_label") or "Shared Audience").strip()
        await _upsert_share(mode, _safe_uuid(payload.get("target_id")), target_label)

    # Mark recording shared & update count so 'Shared' scope immediately reflects it
    cnt_rows = await exec_sql(
        "SELECT COUNT(*)::INT AS cnt FROM public.live_class_recording_shares WHERE recording_id = %s::UUID;",
        (recording_id,),
    )
    cnt = cnt_rows[0]["cnt"] if cnt_rows else len(created_shares)
    existing_tags = rec.get("tags") if isinstance(rec.get("tags"), list) else []
    if "shared" not in existing_tags:
        existing_tags = [*existing_tags, "shared"]
    new_vis = "INSTITUTE" if (rec.get("visibility") == "PRIVATE") else (rec.get("visibility") or "SHARED")

    await exec_sql(
        """
        UPDATE public.live_class_recordings
        SET shared_count = %s,
            tags = %s::JSONB,
            visibility = %s,
            updated_at = NOW()
        WHERE id = %s::UUID;
        """,
        (cnt, json.dumps(existing_tags), new_vis, recording_id),
        fetch=False,
    )

    return {
        "success": True,
        "message": f"Shared with {len(created_shares)} target(s) ({len(granted_user_ids)} member(s))",
        "data": {
            "shares": created_shares,
            "shared_count": cnt,
            "granted_member_count": len(granted_user_ids),
        },
    }


@router.post("/live-classes/{live_class_id}/share")
@router.post("/live-classes/recordings/{recording_id}/share")
async def share_recording(
    live_class_id: Optional[str] = None,
    recording_id: Optional[str] = None,
    payload: Optional[Dict[str, Any]] = None,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Legacy compatible share endpoint routed cleanly into live_class_recording_shares."""
    target_rec_id = _safe_uuid(recording_id)
    if not target_rec_id and _safe_uuid(live_class_id):
        r = await exec_sql(
            "SELECT id::TEXT AS id FROM public.live_class_recordings WHERE live_class_id = %s::UUID AND deleted_at IS NULL LIMIT 1;",
            (_safe_uuid(live_class_id),),
        )
        if r:
            target_rec_id = r[0]["id"]
    if target_rec_id:
        shared_to = (payload or {}).get("shared_to_id") or "All Students"
        access_level = str((payload or {}).get("access_level") or "VIEW").upper()
        await share_recording_batch(
            recording_id=target_rec_id,
            payload={
                "mode": "individual" if _safe_uuid(shared_to) else "role",
                "target_label": shared_to,
                "access_level": access_level,
                "users": [{"id": shared_to, "full_name": shared_to}] if _safe_uuid(shared_to) else [],
            },
            user=user,
            institute_id=institute_id,
        )
    return {"success": True, "message": "Recording shared successfully"}


# ============================================================================
# 6. ATTENDANCE MANAGEMENT & MANUAL OVERRIDE
# ============================================================================

@router.get("/live-classes/attendance")
@router.get("/live-classes/{live_class_id}/attendance")
async def list_live_class_attendance(
    live_class_id: Optional[str] = None,
    session_id: Optional[str] = Query(None),
    status_filter: Optional[str] = Query(None, alias="status"),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Paginated attendance table with status chips and search matching Image 3."""
    target_id = live_class_id or session_id
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_attendance_list(%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::INT, %s::INT) AS data;",
        (institute_id, target_id, status_filter, search, page, page_size)
    )
    if not rows or not rows[0].get("data"):
        return {"success": True, "data": {"items": [], "total_count": 0, "counts": {}}}
    return {"success": True, "data": rows[0]["data"]}


@router.post("/live-classes/attendance/{attendance_id}/override")
async def override_attendance_status(
    attendance_id: str,
    payload: Dict[str, Any],
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Teacher/Admin manual attendance correction with reason and audit trail."""
    new_status = payload.get("new_status")
    reason = payload.get("reason", "Teacher manual verification")
    if not new_status:
        raise HTTPException(status_code=400, detail="new_status is required")

    rows = await exec_sql(
        "SELECT public.sp_manual_override_live_attendance(%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::UUID) AS data;",
        (institute_id, attendance_id, new_status, reason, user["id"])
    )
    return {"success": True, "data": rows[0]["data"] if rows else {}}


@router.post("/live-classes/{live_class_id}/attendance/calculate")
async def recalculate_attendance(
    live_class_id: str,
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Recalculate attendance from connection segments."""
    rows = await exec_sql(
        "SELECT public.sp_auto_calculate_live_class_attendance(%s::UUID, %s::UUID) AS data;",
        (live_class_id, institute_id)
    )
    return {"success": True, "data": rows[0]["data"] if rows else {}}


@router.get("/live-classes/attendance/export")
async def export_attendance_csv(
    session_id: Optional[str] = Query(None),
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Export attendance data to CSV."""
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_attendance_list(%s::UUID, %s::UUID, NULL, NULL, 1, 1000) AS data;",
        (institute_id, session_id)
    )
    items = rows[0]["data"].get("items", []) if rows and rows[0].get("data") else []

    output = io.StringIO()
    writer = csv.writer(output)
    writer.writerow(["Roll No", "Student Name", "Status", "Join Time", "Leave Time", "Duration", "Participation %", "Remarks"])
    for it in items:
        writer.writerow([
            it.get("roll_no"), it.get("student_name"), it.get("status"),
            it.get("join_time"), it.get("leave_time"), it.get("duration"),
            f"{it.get('participation_pct')}%", it.get("remarks")
        ])

    output.seek(0)
    return StreamingResponse(
        iter([output.getvalue()]),
        media_type="text/csv",
        headers={"Content-Disposition": f"attachment; filename=live_class_attendance_{session_id or 'export'}.csv"}
    )


# ============================================================================
# 7. CHAT & Q&A
# ============================================================================

@router.post("/live-classes/{live_class_id}/chat")
async def send_chat_message(
    live_class_id: str,
    payload: Dict[str, Any],
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    await _ensure_ssot_procs()
    message = (payload.get("message") or "").strip()
    if not message:
        raise HTTPException(status_code=400, detail="message is required")

    rows = await exec_sql(
        "SELECT public.sp_save_live_class_chat_message(%s::UUID, %s::UUID, %s::TEXT) AS msg;",
        (live_class_id, user["id"], message),
        fetch=True,
    )
    saved_msg = (rows[0].get("msg") if rows else None) or {
        "id": str(uuid.uuid4()),
        "live_class_id": live_class_id,
        "sender_id": user["id"],
        "sender_name": user.get("full_name") or user.get("email") or "User",
        "sender_role": user.get("role") or "student",
        "text": message,
        "message": message,
        "time": datetime.now(timezone.utc).isoformat(),
    }

    # Broadcast real-time chat message to all connected WebSocket peers across all workers
    await _live_class_ws_publish(live_class_id, {"type": "chat", "message": saved_msg})

    return {"success": True, "message": "Chat sent", "data": saved_msg}


@router.get("/live-classes/{live_class_id}/chat")
async def get_chat_history(
    live_class_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    await _ensure_ssot_procs()
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_chat_history(%s::UUID) AS chats;",
        (live_class_id,),
        fetch=True,
    )
    chats = (rows[0].get("chats") if rows else None) or []
    return {"success": True, "data": {"chats": chats}}


@router.post("/live-classes/{live_class_id}/media-state")
async def update_participant_media_state(
    live_class_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Persist and broadcast local or host-enforced mic/camera state."""
    await _ensure_ssot_procs()
    target_user_id = payload.get("target_user_id")
    is_mic_muted = payload.get("is_mic_muted")
    is_cam_off = payload.get("is_cam_off")
    action = payload.get("action")

    if target_user_id and str(target_user_id) != str(user["id"]):
        from app.services.rbac_service import has_permission
        chk_rows = await exec_sql(
            "SELECT public.sp_check_live_class_host_or_cohost(%s::UUID, %s::UUID, %s::UUID) AS chk;",
            (live_class_id, str(user["id"]), str(institute_id)),
        )
        can_ctrl = bool((chk_rows[0].get("chk") or {}).get("can_record")) if chk_rows else False
        if not (can_ctrl or user.get("is_system_root") or has_permission(user, "live_classes.feature.host_control", "live_classes.feature.host_controls", "academic_teacher_portal.feature.host_live_class")):
            raise HTTPException(status_code=403, detail="Only host/co-host can control remote participants")

    db_target = None if (target_user_id == "all") else (target_user_id or user["id"])
    await exec_sql(
        "SELECT public.sp_update_participant_media_state(%s::UUID, %s::UUID, %s::BOOLEAN, %s::BOOLEAN);",
        (live_class_id, db_target, is_mic_muted, is_cam_off),
        fetch=False,
    )

    await _live_class_ws_publish(live_class_id, {
        "type": "media_state_changed",
        "user_id": target_user_id or user["id"],
        "is_mic_muted": is_mic_muted,
        "is_cam_off": is_cam_off,
    })
    if action:
        await _live_class_ws_publish(live_class_id, {
            "type": "participant_control",
            "action": action,
            "targetUserId": target_user_id or user["id"],
        })
        if action in ("mute", "camera_off"):
            await _sync_livekit_participant_media(
                live_class_id,
                str(target_user_id or user["id"]),
                is_muted=True if action == "mute" else None,
                is_cam_off=True if action == "camera_off" else None,
            )

    return {"success": True}


# ============================================================================
# 8. EGRESS RECORDING BACKGROUND HELPERS
# ============================================================================

async def initiate_room_egress(room_name: str):
    livekit_url, api_key, api_secret = _get_livekit_config()

    unique_key = f"recordings/{room_name}/{int(time.time())}_{secrets.token_hex(4)}.mp4"
    _ACTIVE_EGRESS_KEYS[str(room_name)] = unique_key
    print(f"[Egress] Starting room composite egress for room={room_name} filepath={unique_key}")
    headers = _livekit_admin_headers(api_key, api_secret)

    payload = {
        "room_name": room_name,
        "layout": "speaker",
        "audio_only": False,
        "video_only": False,
        "file": {
            "filepath": unique_key,
            "output": {"s3": {}},
            "disable_manifest": True
        },
        "advanced": {
            "width": 1280,
            "height": 720,
            "framerate": 30,
            "audio_bitrate": 128,
            "video_bitrate": 3000,
            "video_codec": "H264"
        }
    }
    try:
        async with httpx.AsyncClient() as client:
            # Ensure room exists in LiveKit before starting egress
            await client.post(
                f"{livekit_url}/twirp/livekit.RoomService/CreateRoom",
                headers=headers,
                json={"name": room_name, "empty_timeout": 600, "max_participants": 200},
                timeout=5.0,
            )
            resp = await client.post(
                f"{livekit_url}/twirp/livekit.Egress/StartRoomCompositeEgress",
                headers=headers,
                json=payload,
                timeout=15.0
            )
            print(f"[Egress] Start egress status: {resp.status_code} {resp.text[:200]}")
    except Exception as e:
        print(f"[Egress] Exception starting egress: {e}")


async def cleanup_room_egress_and_delete(
    live_class_id: str,
    actual_duration_seconds: int,
    create_recording: bool = True,
    delete_room: bool = True,
):
    livekit_url, api_key, api_secret = _get_livekit_config()
    headers = _livekit_admin_headers(api_key, api_secret)
    
    active_egress_stopped = False
    egress_filepath: Optional[str] = _ACTIVE_EGRESS_KEYS.pop(str(live_class_id), None)
    try:
        async with httpx.AsyncClient() as client:
            # Stop egress
            list_resp = await client.post(
                f"{livekit_url}/twirp/livekit.Egress/ListEgress",
                headers=headers,
                json={"room_name": live_class_id},
                timeout=5.0
            )
            if list_resp.status_code == 200:
                for eg in list_resp.json().get("items", []):
                    eg_id = eg.get("egress_id")
                    eg_status = str(eg.get("status") or "")
                    f_res = eg.get("file_results") or ([] if not eg.get("file") else [eg.get("file")])
                    if isinstance(f_res, list) and f_res and isinstance(f_res[0], dict):
                        fn = str(f_res[0].get("filename") or "").strip().lstrip("/")
                        if fn:
                            egress_filepath = fn
                    if eg_id and eg_status not in ("EGRESS_COMPLETE", "EGRESS_ABORTED", "EGRESS_FAILED", "EGRESS_LIMIT_REACHED", "3", "4", "5", "6"):
                        stop_resp = await client.post(
                            f"{livekit_url}/twirp/livekit.Egress/StopEgress",
                            headers=headers,
                            json={"egress_id": eg_id},
                            timeout=5.0
                        )
                        if stop_resp.status_code == 200:
                            stop_body = stop_resp.json()
                            stop_status = str(stop_body.get("status") or "")
                            sf = stop_body.get("file_results") or ([] if not stop_body.get("file") else [stop_body.get("file")])
                            if isinstance(sf, list) and sf and isinstance(sf[0], dict) and sf[0].get("filename"):
                                egress_filepath = str(sf[0]["filename"]).strip().lstrip("/")
                            if stop_status not in ("EGRESS_ABORTED", "EGRESS_FAILED", "4", "5"):
                                active_egress_stopped = True
            # Broadcast reliable DataChannel end signal + delete room when ending the live session
            if delete_room:
                try:
                    import base64
                    encoded_end = base64.b64encode(
                        json.dumps({"type": "session_ended", "session_id": live_class_id, "reason": "ended_by_host"}).encode("utf-8")
                    ).decode("ascii")
                    await client.post(
                        f"{livekit_url}/twirp/livekit.RoomService/SendData",
                        headers=headers,
                        json={"room": live_class_id, "data": encoded_end, "kind": 0},
                        timeout=3.0,
                    )
                except Exception:
                    pass
                await client.post(
                    f"{livekit_url}/twirp/livekit.RoomService/DeleteRoom",
                    headers=headers,
                    json={"room": live_class_id},
                    timeout=5.0
                )
    except Exception as e:
        print(f"[LiveKit] Cleanup error: {e}")

    if not create_recording:
        return

    # Resolve rich live class metadata so the recording reflects the REAL Class / Subject / Session Title
    class_rows = await exec_sql(
        """
        SELECT c.id::TEXT AS id,
               c.institute_id::TEXT AS institute_id,
               c.class_id::TEXT AS class_id,
               c.section_id::TEXT AS section_id,
               c.subject_id::TEXT AS subject_id,
               c.teacher_id::TEXT AS teacher_id,
               c.created_by::TEXT AS created_by,
               c.title AS session_title,
               c.description,
               c.target_class,
               c.actual_start_at,
               c.actual_end_at,
               c.scheduled_at,
               ac.name AS class_name,
               sec.name AS section_name,
               s.name AS subject_name,
               p.full_name AS teacher_name
        FROM public.live_classes c
        LEFT JOIN public.academic_classes ac ON ac.id = c.class_id
        LEFT JOIN public.academic_sections sec ON sec.id = c.section_id
        LEFT JOIN public.subjects s ON s.id = c.subject_id
        LEFT JOIN public.profiles p ON p.id = c.teacher_id
        WHERE c.id = %s::UUID;
        """,
        (live_class_id,),
    )
    meta = class_rows[0] if class_rows else {}
    class_section = " - ".join([x for x in [meta.get("class_name"), meta.get("section_name")] if x]) or meta.get("target_class") or ""
    subject_name = (meta.get("subject_name") or "").strip()
    raw_session_title = (meta.get("session_title") or "").strip()

    if raw_session_title and raw_session_title.lower() not in ("live class", "live class recording"):
        if class_section and class_section.lower() not in raw_session_title.lower():
            resolved_title = f"{raw_session_title} ({class_section})"
        else:
            resolved_title = raw_session_title
    elif class_section and subject_name:
        resolved_title = f"{class_section} • {subject_name} Lecture"
    elif class_section:
        resolved_title = f"{class_section} Lecture"
    else:
        resolved_title = "Recorded Class Session"

    # Compute actual duration if start timestamp available
    computed_dur = actual_duration_seconds
    start_ts = meta.get("actual_start_at") or meta.get("scheduled_at")
    end_ts = meta.get("actual_end_at") or datetime.now(timezone.utc)
    if start_ts:
        try:
            if start_ts.tzinfo is None:
                start_ts = start_ts.replace(tzinfo=timezone.utc)
            if end_ts.tzinfo is None:
                end_ts = end_ts.replace(tzinfo=timezone.utc)
            diff_sec = int((end_ts - start_ts).total_seconds())
            if diff_sec > 0:
                computed_dur = max(60, diff_sec)
        except Exception:
            pass
    if computed_dur <= 0:
        computed_dur = 60

    exists, real_size = False, 0
    resolved_key: Optional[str] = None
    candidates = [k for k in (egress_filepath, f"{live_class_id}.mp4", f"recordings/{live_class_id}.mp4") if k]
    if active_egress_stopped and minio_client.s3:
        for _attempt in range(12):
            for key_candidate in candidates:
                try:
                    head = minio_client.s3.head_object(Bucket=minio_client.bucket_name, Key=key_candidate)
                    sz = int(head.get("ContentLength") or 0)
                    if sz > 0:
                        exists, real_size, resolved_key = True, sz, key_candidate
                        break
                except Exception:
                    pass
            if exists:
                break
            await asyncio.sleep(0.5)
    if not exists:
        exists, real_size = minio_client.check_file_exists_and_get_size(live_class_id)
        if exists:
            resolved_key = f"{live_class_id}.mp4"
    storage_key = resolved_key if exists else None
    file_size = real_size if (exists and real_size > 0) else 0

    existing_rec = await exec_sql(
        """
        SELECT id::TEXT AS id, COALESCE(file_size, 0) AS file_size, storage_key, recording_url
        FROM public.live_class_recordings
        WHERE live_class_id = %s::UUID AND deleted_at IS NULL
        ORDER BY created_at DESC LIMIT 1;
        """,
        (live_class_id,),
    )
    if existing_rec:
        rec_id = existing_rec[0]["id"]
        existing_size = int(existing_rec[0].get("file_size") or 0)
        # Preserve browser-captured recording bytes & stream URL if already uploaded
        if existing_size > 0:
            await exec_sql(
                """
                UPDATE public.live_class_recordings
                SET title = %s,
                    processing_status = 'Processed',
                    updated_at = NOW()
                WHERE id = %s::UUID;
                """,
                (resolved_title, rec_id),
                fetch=False,
            )
            return
        if exists and file_size > 0:
            recording_url = f"/api/live-classes/recordings/{rec_id}/stream"
            await exec_sql(
                """
                UPDATE public.live_class_recordings
                SET title = %s,
                    duration = %s,
                    file_size = %s,
                    storage_key = %s,
                    recording_url = %s,
                    processing_status = 'Processed',
                    updated_at = NOW()
                WHERE id = %s::UUID;
                """,
                (resolved_title, computed_dur, file_size, storage_key, recording_url, rec_id),
                fetch=False,
            )
        return

    # Only persist Egress recording row if actual media bytes were produced
    if exists and file_size > 0:
        rec_id = str(uuid.uuid4())
        recording_url = f"/api/live-classes/recordings/{rec_id}/stream"
        await exec_sql(
            """
            INSERT INTO public.live_class_recordings (
                id, live_class_id, institute_id, class_id, section_id, subject_id,
                teacher_id, teacher_name, recording_url, storage_key, duration, file_size,
                title, description, processing_status, recording_type, visibility,
                tags, created_by, updated_by, uploaded_by
            ) VALUES (
                %s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::UUID,
                %s::UUID, %s, %s, %s, %s, %s,
                %s, %s, 'Processed', 'Live Class', 'CLASS',
                '["class_only"]'::jsonb, %s::UUID, %s::UUID, %s::UUID
            );
            """,
            (
                rec_id,
                live_class_id,
                meta.get("institute_id"),
                meta.get("class_id"),
                meta.get("section_id"),
                meta.get("subject_id"),
                meta.get("teacher_id"),
                meta.get("teacher_name"),
                recording_url,
                storage_key,
                computed_dur,
                file_size,
                resolved_title,
                meta.get("description") or f"Recorded live class session for {class_section}".strip(),
                meta.get("created_by") or meta.get("teacher_id"),
                meta.get("created_by") or meta.get("teacher_id"),
                meta.get("teacher_id"),
            ),
            fetch=False,
        )


# ============================================================================
# 9. REAL-TIME WEBSOCKET FOR CLASSROOM CHAT, HAND RAISE, AND REACTIONS
# ============================================================================

_LIVE_CLASS_REDIS_CHANNEL = "edu:live_class_events"
_LIVE_WORKER_ID = str(uuid.uuid4())
_active_connections: Dict[str, List[WebSocket]] = {}
_live_ws_redis_task: Optional[asyncio.Task] = None


def _build_live_redis():
    import redis.asyncio as aioredis
    redis_url = os.getenv("REDIS_URL", "redis://127.0.0.1:6379")
    if "localhost" in redis_url:
        redis_url = redis_url.replace("localhost", "127.0.0.1")
    ssl_params = {"ssl_cert_reqs": None} if redis_url.startswith("rediss://") else {}
    redis_pass = (os.getenv("REDIS_PASSWORD") or "").strip()
    if redis_pass and "@" not in redis_url:
        if redis_url.startswith("redis://"):
            redis_url = redis_url.replace("redis://", f"redis://:{redis_pass}@")
        elif redis_url.startswith("rediss://"):
            redis_url = redis_url.replace("rediss://", f"rediss://:{redis_pass}@")
    return aioredis.from_url(
        redis_url,
        decode_responses=True,
        socket_timeout=None,
        socket_connect_timeout=2.0,
        health_check_interval=30,
        **ssl_params,
    )


async def _deliver_local_ws_event(session_id: str, event: Dict[str, Any], exclude_ws: Optional[WebSocket] = None) -> None:
    peers = list(_active_connections.get(str(session_id), []))
    if not peers:
        return
    dead: List[WebSocket] = []
    for peer in peers:
        if exclude_ws is not None and peer == exclude_ws:
            continue
        try:
            await peer.send_json(event)
        except Exception:
            dead.append(peer)
    if dead and str(session_id) in _active_connections:
        for d in dead:
            if d in _active_connections[str(session_id)]:
                _active_connections[str(session_id)].remove(d)


async def _live_class_redis_loop():
    while True:
        rc = None
        pubsub = None
        try:
            rc = _build_live_redis()
            pubsub = rc.pubsub(ignore_subscribe_messages=True)
            await pubsub.subscribe(_LIVE_CLASS_REDIS_CHANNEL)
            async for item in pubsub.listen():
                if item.get("type") != "message":
                    continue
                raw = item.get("data")
                if not raw:
                    continue
                try:
                    envelope = json.loads(raw)
                    if envelope.get("_worker_id") == _LIVE_WORKER_ID:
                        continue
                    sid = envelope.get("session_id")
                    evt = envelope.get("event")
                    if sid and isinstance(evt, dict):
                        await _deliver_local_ws_event(sid, evt)
                except Exception:
                    pass
        except asyncio.CancelledError:
            break
        except Exception as exc:
            logger.debug("[LiveClassWS] Redis listener reconnecting: %s", exc)
            await asyncio.sleep(2)
        finally:
            try:
                if pubsub is not None:
                    await pubsub.close()
                if rc is not None:
                    await rc.aclose()
            except Exception:
                pass


def _ensure_live_class_redis_listener():
    global _live_ws_redis_task
    try:
        loop = asyncio.get_running_loop()
        if not _live_ws_redis_task or _live_ws_redis_task.done():
            _live_ws_redis_task = loop.create_task(_live_class_redis_loop())
    except RuntimeError:
        pass


async def _live_class_ws_publish(
    session_id: Optional[str],
    event: Dict[str, Any],
    exclude_ws: Optional[WebSocket] = None,
) -> None:
    if not session_id:
        return
    sid = str(session_id)
    _ensure_live_class_redis_listener()
    await _deliver_local_ws_event(sid, event, exclude_ws=exclude_ws)
    try:
        from app.cache.redis_client import get_redis
        rc = get_redis()
        if rc is not None:
            payload_str = json.dumps(
                {
                    "_worker_id": _LIVE_WORKER_ID,
                    "session_id": sid,
                    "event": event,
                },
                default=str,
            )
            await rc.publish(_LIVE_CLASS_REDIS_CHANNEL, payload_str)
        else:
            payload_str = json.dumps(
                {
                    "_worker_id": _LIVE_WORKER_ID,
                    "session_id": sid,
                    "event": event,
                },
                default=str,
            )
            rc = _build_live_redis()
            try:
                await rc.publish(_LIVE_CLASS_REDIS_CHANNEL, payload_str)
            finally:
                await rc.aclose()
    except Exception as exc:
        logger.debug("[LiveClassWS] Redis publish notice: %s", exc)


_ALLOWED_WS_CLIENT_EVENT_TYPES = frozenset({
    "chat",
    "chat.message",
    "hand_raise",
    "hand.raised",
    "reaction",
    "whiteboard.stroke",
    "whiteboard.clear",
    "cursor",
    "media_state",
    "poll_vote",
    "ping",
})


@router.websocket("/live-classes/{session_id}/ws")
async def live_class_websocket(websocket: WebSocket, session_id: str):
    token = (websocket.query_params.get("token") or "").strip()
    guest_req_id = _parse_uuid_str(websocket.query_params.get("request_id"))
    guest_secret = (websocket.query_params.get("guest_secret") or "").strip()

    ws_actor_id: Optional[str] = None
    ws_actor_name: str = "Participant"
    ws_actor_role: str = "student"

    if token:
        try:
            from app.services.central_identity_service import decode_central_token
            from app.services.db_pool import exec_one
            claims = decode_central_token(token)
            if claims.get("mfa_pending"):
                await websocket.close(code=1008, reason="MFA verification required")
                return
            uid = _parse_uuid_str(claims.get("sub"))
            if not uid:
                await websocket.close(code=1008, reason="Invalid token subject")
                return
            if claims.get("sid") or claims.get("jti"):
                sess_id = str(claims.get("sid") or claims.get("jti"))
                csess = await exec_one(
                    "SELECT is_revoked, expires_at FROM public.central_sessions WHERE id = %s::uuid LIMIT 1;",
                    (sess_id,),
                )
                if csess and (csess["is_revoked"] or csess["expires_at"] < datetime.now(timezone.utc)):
                    await websocket.close(code=1008, reason="Session expired or revoked")
                    return
            inst_id = _parse_uuid_str(claims.get("institute_id") or claims.get("org_id"))
            role_val = str(claims.get("role") or "student").strip().lower()
            auth_rows = await exec_sql(
                "SELECT public.sp_authorize_meeting_join(%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, FALSE) AS data;",
                (inst_id, uid, role_val, session_id),
            ) if inst_id else None
            auth_res = auth_rows[0].get("data") if auth_rows else None
            if not isinstance(auth_res, dict) or auth_res.get("authorized") is not True:
                await websocket.close(code=1008, reason="Not authorized for this live session")
                return
            ws_actor_id = uid
            ws_actor_name = str(claims.get("full_name") or claims.get("name") or claims.get("email") or "User")
            ws_actor_role = role_val
        except Exception:
            await websocket.close(code=1008, reason="Authentication failed")
            return
    elif guest_req_id and guest_secret:
        g_rows = await exec_sql(
            """
            SELECT gr.session_id::text AS session_id, gr.guest_id::text AS guest_id,
                   gr.request_status, gr.guest_secret_hash, gp.approval_status, gp.display_name
            FROM public.live_class_guest_requests gr
            JOIN public.live_class_guest_participants gp ON gp.id = gr.guest_id
            WHERE gr.id = %s::UUID AND gr.session_id::text = %s
            LIMIT 1;
            """,
            (guest_req_id, session_id),
        )
        if not g_rows:
            await websocket.close(code=1008, reason="Invalid guest session")
            return
        grow = g_rows[0]
        stored_hash = str(grow.get("guest_secret_hash") or "")
        given_hash = hashlib.sha256(guest_secret.encode("utf-8")).hexdigest()
        if not stored_hash or not hmac.compare_digest(stored_hash, given_hash):
            await websocket.close(code=1008, reason="Invalid guest secret")
            return
        if str(grow.get("request_status") or "").upper() in ("REJECTED", "REMOVED") or str(grow.get("approval_status") or "").upper() in ("REJECTED", "REMOVED"):
            await websocket.close(code=1008, reason="Guest access revoked")
            return
        ws_actor_id = str(grow["guest_id"])
        ws_actor_name = str(grow.get("display_name") or "Guest")
        ws_actor_role = "guest"
    else:
        await websocket.close(code=1008, reason="Authentication required")
        return

    await websocket.accept()
    _ensure_live_class_redis_listener()
    if session_id not in _active_connections:
        _active_connections[session_id] = []
    _active_connections[session_id].append(websocket)
    try:
        while True:
            data = await websocket.receive_json()
            if isinstance(data, dict):
                if data.get("type") == "ping":
                    await websocket.send_json({"type": "pong"})
                    continue
                ev_type = str(data.get("type") or "").strip()
                if ev_type not in _ALLOWED_WS_CLIENT_EVENT_TYPES:
                    continue
                sanitized = dict(data)
                sanitized["sender_id"] = ws_actor_id
                sanitized["sender_name"] = ws_actor_name
                sanitized["sender_role"] = ws_actor_role
                await _live_class_ws_publish(session_id, sanitized, exclude_ws=websocket)
    except WebSocketDisconnect:
        if session_id in _active_connections and websocket in _active_connections[session_id]:
            _active_connections[session_id].remove(websocket)
        if not _active_connections.get(session_id):
            async def _auto_end_empty_after_grace(sid: str):
                await asyncio.sleep(6.0)
                if _active_connections.get(sid):
                    return
                try:
                    live_rows = await exec_sql(
                        "SELECT id, status, is_live FROM public.live_classes WHERE id = %s;",
                        (sid,),
                    )
                    if not live_rows:
                        return
                    row = live_rows[0]
                    if not (row.get("is_live") or str(row.get("status", "")).lower() == "live"):
                        return
                    rem = await _count_remaining_active_participants(sid)
                    if rem <= 0:
                        await _finalize_end_live_class(sid, None, reason="empty_room")
                except Exception as exc:
                    print(f"[LiveClassWS] Auto-end empty room notice: {exc}")

            asyncio.create_task(_auto_end_empty_after_grace(session_id))


# ============================================================================
# 10. JOIN VIA CODE, RECENT CODES, AND GUEST JOIN ENDPOINTS
# ============================================================================

@router.post("/live-classes/join-code/validate")
async def validate_join_code(
    payload: Dict[str, Any] = Body(...),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Validate a meeting room code for authenticated ERP users and save to recents."""
    code = payload.get("code", "")
    if not code:
        raise HTTPException(status_code=400, detail="Meeting code is required")
    rows = await exec_sql(
        "SELECT public.sp_validate_live_class_code(%s::UUID, %s::UUID, %s::VARCHAR) AS data;",
        (institute_id, user["id"], code)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to validate meeting code")
    res = rows[0]["data"]
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("message", "Invalid meeting code"))
    return {"success": True, "data": res}


# ============================================================================
# 11. CONDUCT CLASS DYNAMIC INTERACTION APIS (Q&A, POLLS, WHITEBOARD, BREAKOUT)
# ============================================================================

@router.get("/live-classes/conduct")
@router.get("/live-classes/sessions/{session_id}/conduct")
async def get_conduct_session_data(
    session_id: Optional[str] = None,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """
    Fetch comprehensive dynamic Conduct Class session state:
    active session, real-time participants, upcoming today's classes,
    Q&A questions, active poll, whiteboard canvas, and engagement metrics.
    """
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_conduct_session(%s::UUID, %s::UUID, %s::UUID) AS data;",
        (institute_id, user["id"], session_id)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=404, detail="Session data could not be retrieved")

    data = rows[0]["data"]
    if isinstance(data, dict) and not session_id:
        active_sess = data.get("active_session")
        if isinstance(active_sess, dict):
            st = str(active_sess.get("status", "")).lower().strip()
            is_really_live = bool(active_sess.get("is_live")) or st in ("live", "ongoing")
            if not is_really_live:
                data["active_session"] = None
                data["participants"] = []
                data["questions"] = []
                data["active_poll"] = None
                data["poll_history"] = []
                data["whiteboard"] = None
                data["breakout_rooms"] = []
                data["waiting_room"] = []
                stats = data.get("stats") or {}
                stats["live_now"] = 0
                stats["total_live_participants"] = 0
                stats["recording_in_progress"] = 0
                stats["class_quality_label"] = "Standby"
                data["stats"] = stats
                data["engagement"] = {
                    "overall_score": 0,
                    "active_participants_pct": 0,
                    "interaction_pct": 0,
                    "poll_response_pct": 0,
                    "content_focus_pct": 0,
                    "attendance_rate": 0,
                    "attention_score": 0,
                    "poll_participation": 0,
                    "questions_count": 0,
                }

    return {"success": True, "data": data}


@router.post("/live-classes/sessions/{session_id}/questions")
async def submit_question(
    session_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Students or participants submit a question in the Q&A panel."""
    question_text = payload.get("question", "").strip()
    if not question_text:
        raise HTTPException(status_code=400, detail="Question text cannot be empty")
    
    author_name = user.get("full_name") or payload.get("author_name", "Student")
    author_role = user.get("role", "student")
    is_anon = payload.get("is_anonymous", False)

    rows = await exec_sql(
        "SELECT public.sp_submit_live_class_question(%s::UUID, %s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::BOOLEAN) AS data;",
        (session_id, institute_id, user["id"], author_name, author_role, question_text, is_anon)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to submit question")
    
    data = rows[0]["data"]
    # Broadcast to room WebSocket peers across all workers
    await _live_class_ws_publish(session_id, {"type": "question.created", "session_id": session_id, "question": data})

    return {"success": True, "data": data}


@router.post("/live-classes/questions/{question_id}/answer")
async def answer_question(
    question_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(get_current_user),
):
    """Teacher, host, or students answer / reply to a submitted question."""
    answer_text = payload.get("answer", "").strip()
    if not answer_text:
        raise HTTPException(status_code=400, detail="Answer text cannot be empty")

    author_name = user.get("full_name") or payload.get("author_name")
    author_role = user.get("role", "student")

    rows = await exec_sql(
        "SELECT public.sp_answer_live_class_question(%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT) AS data;",
        (question_id, user["id"], answer_text, author_name, author_role)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to answer question")

    data = rows[0]["data"]
    session_id = payload.get("session_id") or data.get("session_id")
    if session_id:
        await _live_class_ws_publish(session_id, {"type": "question.answered", "session_id": session_id, "question_id": question_id, "reply": data.get("reply")})

    return {"success": True, "data": data}


@router.post("/live-classes/questions/{question_id}/upvote")
async def upvote_question(
    question_id: str,
    user=Depends(get_current_user),
):
    """Participants upvote a question."""
    rows = await exec_sql(
        "SELECT public.sp_upvote_live_class_question(%s::UUID, %s::UUID) AS data;",
        (question_id, user["id"])
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to upvote question")

    data = rows[0]["data"]
    session_id = data.get("session_id")
    if session_id:
        await _live_class_ws_publish(session_id, {"type": "question.upvoted", "session_id": session_id, "question_id": question_id, "data": data})

    return {"success": True, "data": data}


@router.post("/live-classes/sessions/{session_id}/polls")
async def create_and_launch_poll(
    session_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Teacher, host, or authorized meeting participant creates and launches a live poll/quiz."""
    title = payload.get("title", "Live Class Poll")
    question = payload.get("question", "")
    options = payload.get("options", [])
    correct_opt = payload.get("correct_option_id")

    rows = await exec_sql(
        "SELECT public.sp_create_and_launch_poll(%s::UUID, %s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::JSONB, %s::TEXT) AS data;",
        (session_id, institute_id, user["id"], title, question, json.dumps(options), correct_opt)
    )
    res = rows[0]["data"] if rows else {"poll_id": str(uuid.uuid4())}

    # Broadcast complete saved poll payload across all workers
    if not res.get("is_duplicate_suppressed"):
        await _live_class_ws_publish(session_id, {
            "type": "poll.launched",
            "session_id": session_id,
            "poll": res,
        })

    return {"success": True, "data": res}


@router.post("/live-classes/polls/{poll_id}/respond")
async def respond_to_poll(
    poll_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(get_current_user),
):
    """Participants vote/respond on an active poll."""
    session_id = payload.get("session_id")
    option_id = payload.get("option_id")
    if not session_id or not option_id:
        raise HTTPException(status_code=400, detail="session_id and option_id are required")

    rows = await exec_sql(
        "SELECT public.sp_respond_to_poll(%s::UUID, %s::UUID, %s::UUID, %s::TEXT) AS data;",
        (poll_id, session_id, user["id"], option_id)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to record poll response")

    data = rows[0]["data"]
    await _live_class_ws_publish(session_id, {"type": "poll.updated", "session_id": session_id, "poll_id": poll_id, "data": data})

    return {"success": True, "data": data}


@router.post("/live-classes/sessions/{session_id}/whiteboard")
async def save_whiteboard(
    session_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Saves collaborative whiteboard elements and syncs state."""
    canvas_data = payload.get("canvas_data", {})
    teacher_only = payload.get("teacher_only_mode", True)
    rows = await exec_sql(
        "SELECT public.sp_save_whiteboard_canvas(%s::UUID, %s::UUID, %s::UUID, %s::JSONB, %s::BOOLEAN) AS data;",
        (session_id, institute_id, user["id"], json.dumps(canvas_data), teacher_only)
    )
    wb_data = rows[0]["data"] if rows and rows[0].get("data") else {"session_id": session_id, "teacher_only_mode": teacher_only}

    await _live_class_ws_publish(session_id, {"type": "whiteboard.updated", "session_id": session_id, "canvas_data": canvas_data})

    return {"success": True, "data": wb_data}


@router.post("/live-classes/sessions/{session_id}/participants/{participant_id}/mute")
async def mute_participant(
    session_id: str,
    participant_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(require_live_class_host),
):
    """Host mutes a participant remotely."""
    await _require_session_in_caller_institute(session_id, user)
    is_muted = bool(payload.get("is_muted", True))
    await exec_sql(
        "UPDATE public.live_class_participants SET is_mic_muted = %s, updated_at = NOW() WHERE live_class_id = %s::UUID AND (user_id::TEXT = %s OR id::TEXT = %s);",
        (is_muted, session_id, participant_id, participant_id)
    )
    # Also update guest participants if participant_id is a guest
    await exec_sql(
        "UPDATE public.live_class_guest_participants SET is_mic_muted = %s, updated_at = NOW() WHERE session_id = %s::UUID AND (id::TEXT = %s OR guest_reference = %s);",
        (is_muted, session_id, participant_id, participant_id)
    )
    await _live_class_ws_publish(session_id, {
        "type": "participant.muted",
        "participant_id": participant_id,
        "target_user_id": participant_id,
        "is_muted": is_muted,
    })
    await _live_class_ws_publish(session_id, {
        "type": "participant_control",
        "action": "mute" if is_muted else "unmute",
        "targetUserId": participant_id,
    })
    await _sync_livekit_participant_media(session_id, participant_id, is_muted=is_muted)
    return {"success": True, "message": f"Participant {'muted' if is_muted else 'unmuted'}"}


@router.post("/live-classes/sessions/{session_id}/participants/{participant_id}/remove")
async def remove_participant(
    session_id: str,
    participant_id: str,
    user=Depends(require_live_class_host),
):
    """Host removes an unruly participant from the live session and kicks from LiveKit SFU."""
    await _require_session_in_caller_institute(session_id, user)
    await exec_sql(
        "UPDATE public.live_class_participants SET leave_time = NOW(), updated_at = NOW() WHERE live_class_id = %s::UUID AND (user_id::TEXT = %s OR id::TEXT = %s);",
        (session_id, participant_id, participant_id)
    )
    # Also update guest participant & guest requests if guest
    await exec_sql(
        "UPDATE public.live_class_guest_participants SET last_leave_at = NOW(), approval_status = 'REMOVED', updated_at = NOW() WHERE session_id = %s::UUID AND (id::TEXT = %s OR guest_reference = %s);",
        (session_id, participant_id, participant_id)
    )
    await exec_sql(
        """
        UPDATE public.live_class_guest_requests gr
        SET request_status = 'REMOVED', updated_at = NOW()
        FROM public.live_class_guest_participants gp
        WHERE gr.guest_id = gp.id
          AND gr.session_id = %s::UUID
          AND (gp.id::TEXT = %s OR gp.guest_reference = %s OR gr.id::TEXT = %s);
        """,
        (session_id, participant_id, participant_id, participant_id),
        fetch=False,
    )
    await _live_class_ws_publish(session_id, {
        "type": "participant.removed",
        "participant_id": participant_id,
        "target_user_id": participant_id,
    })
    await _live_class_ws_publish(session_id, {
        "type": "participant_control",
        "action": "remove_participant",
        "targetUserId": participant_id,
    })
    await _kick_livekit_participant(session_id, participant_id)
    return {"success": True, "message": "Participant removed from live class"}


@router.post("/live-classes/{session_id}/recording/start")
async def start_recording_alias(
    session_id: str,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    return await toggle_recording(
        session_id=session_id,
        background_tasks=background_tasks,
        action="start",
        payload={"action": "start"},
        user=user,
        institute_id=institute_id,
    )


@router.post("/live-classes/{session_id}/recording/stop")
async def stop_recording_alias(
    session_id: str,
    background_tasks: BackgroundTasks,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    return await toggle_recording(
        session_id=session_id,
        background_tasks=background_tasks,
        action="stop",
        payload={"action": "stop"},
        user=user,
        institute_id=institute_id,
    )


@router.post("/live-classes/sessions/{session_id}/recordings/toggle")
async def toggle_recording(
    session_id: str,
    background_tasks: BackgroundTasks,
    action: Optional[str] = Query(default=None),
    payload: Optional[Dict[str, Any]] = Body(default=None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Start, stop, or toggle recording strictly for Host or Co-Host and broadcast notification to all peers."""
    requested_action = (
        (action or "")
        or (str(payload.get("action") or "") if isinstance(payload, dict) else "")
    ).strip().lower()

    rows = await exec_sql(
        "SELECT public.sp_toggle_live_class_recording(%s::UUID, %s::UUID, %s::UUID, %s::TEXT) AS data;",
        (session_id, str(institute_id), str(user["id"]), requested_action or None),
    )
    res = rows[0].get("data") if rows else None
    if not isinstance(res, dict):
        raise HTTPException(status_code=500, detail="Failed to toggle recording")

    if not res.get("success"):
        http_status = int(res.get("http_status") or 403)
        raise HTTPException(status_code=http_status, detail=res.get("error") or "Only host or co-host can record this session.")

    new_status = str(res.get("recording_status") or "IDLE")
    prev_status = str(res.get("previous_status") or "IDLE")
    elapsed_sec = int(res.get("elapsed_seconds") or 60)

    if new_status == "COMPLETED":
        await cleanup_room_egress_and_delete(session_id, elapsed_sec, create_recording=True, delete_room=False)
    elif new_status == "RECORDING" and prev_status not in ("RECORDING", "ACTIVE"):
        background_tasks.add_task(initiate_room_egress, session_id)

    started_by = str(res.get("started_by") or user.get("full_name") or user.get("name") or "Host")
    await _live_class_ws_publish(session_id, {
        "type": "recording.status_changed",
        "session_id": session_id,
        "recording_status": new_status,
        "is_recording": new_status == "RECORDING",
        "started_by": started_by,
        "started_by_id": str(user["id"]),
    })

    return {
        "success": True,
        "recording_status": new_status,
        "data": {
            "recording_status": new_status,
            "is_recording": new_status == "RECORDING",
            "started_by": started_by,
            "started_by_id": str(user["id"]),
        }
    }



@router.get("/live-classes/join-code/{code}/preview")
async def preview_join_code(
    code: str,
    request: Request,
    institute_id: Optional[str] = None,
):
    """Public or student preview of meeting information prior to joining."""
    institute_id = (
        (institute_id or "").strip()
        or (request.headers.get("x-institute-id") or request.headers.get("X-Institute-Id") or "").strip()
    )
    if not institute_id:
        raise HTTPException(status_code=400, detail="institute_id is required to preview meeting code")
    rows = await exec_sql(
        "SELECT public.sp_validate_live_class_code(%s::UUID, NULL, %s::VARCHAR) AS data;",
        (institute_id, code)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=404, detail="Meeting code not found")
    res = rows[0]["data"]
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("message", "Invalid meeting code"))
    return {"success": True, "data": res}



@router.get("/live-classes/recent-codes")
async def get_recent_meeting_codes(
    user=Depends(get_current_user),
):
    """Fetch recent and starred meeting codes for authenticated user."""
    rows = await exec_sql(
        "SELECT public.sp_get_recent_saved_meeting_codes(%s::UUID) AS data;",
        (user["id"],)
    )
    if not rows or not rows[0].get("data"):
        return {"success": True, "data": {"items": []}}
    return {"success": True, "data": rows[0]["data"]}


@router.post("/live-classes/recent-codes/toggle-star")
async def toggle_starred_code(
    payload: Dict[str, Any] = Body(...),
    user=Depends(get_current_user),
):
    """Toggle star bookmark status for a recent meeting code."""
    code = payload.get("code", "")
    is_starred = payload.get("is_starred", True)
    rows = await exec_sql(
        "SELECT public.sp_toggle_saved_meeting_code(%s::UUID, %s::VARCHAR, %s::BOOLEAN) AS data;",
        (user["id"], code, is_starred)
    )
    return {"success": True, "data": rows[0]["data"] if rows else {}}


@router.delete("/live-classes/recent-codes/clear")
async def clear_recent_codes(
    user=Depends(get_current_user),
):
    """Clear all unstarred recent meeting codes."""
    rows = await exec_sql(
        "SELECT public.sp_clear_recent_meeting_codes(%s::UUID) AS data;",
        (user["id"],)
    )
    return {"success": True, "data": rows[0]["data"] if rows else {}}


@router.post("/live-classes/guest/request")
async def request_guest_join(
    request: Request,
    payload: Dict[str, Any] = Body(...),
):
    """Submit external guest join request with temporary identity."""
    code = payload.get("code", "")
    display_name = payload.get("display_name", "")
    email = payload.get("email")
    purpose = payload.get("purpose", "Guest Speaker")
    organization = payload.get("organization")
    options = payload.get("options", {})
    institute_id = (
        (str(payload.get("institute_id") or "")).strip()
        or (request.headers.get("x-institute-id") or request.headers.get("X-Institute-Id") or "").strip()
    )
    if not institute_id:
        raise HTTPException(status_code=400, detail="institute_id is required for guest join request")

    if not code or not display_name:
        raise HTTPException(status_code=400, detail="Meeting code and guest name are required")

    rows = await exec_sql(
        """
        SELECT public.sp_request_guest_join(
            %s::UUID, %s::VARCHAR, %s::VARCHAR, %s::VARCHAR, %s::VARCHAR, %s::VARCHAR, %s::JSONB
        ) AS data;
        """,
        (institute_id, code, display_name, email, purpose, organization, json.dumps(options))
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to process guest join request")
    res = rows[0]["data"]
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("message", "Guest join denied"))

    guest_secret = secrets.token_urlsafe(32)
    secret_hash = hashlib.sha256(guest_secret.encode("utf-8")).hexdigest()
    await exec_sql(
        "SELECT public.sp_set_guest_request_secret_hash(%s::UUID, %s::TEXT);",
        (res.get("request_id"), secret_hash),
    )
    res["guest_secret"] = guest_secret

    # Real-time WebSocket notification to host in session
    session_id = res.get("session_id")
    if session_id:
        await _live_class_ws_publish(session_id, {
            "type": "guest.approval.pending",
            "request_id": res.get("request_id"),
            "display_name": display_name,
            "purpose": purpose,
            "organization": organization,
            "guest_reference": res.get("guest_reference"),
        })

    return {"success": True, "data": res}



@router.get("/live-classes/guest/upcoming-sessions")
async def get_upcoming_guest_sessions(
    request: Request,
    institute_id: Optional[str] = None,
):
    """Fetch scheduled guest-accessible upcoming lectures and expert talks."""
    institute_id = (
        (institute_id or "").strip()
        or (request.headers.get("x-institute-id") or request.headers.get("X-Institute-Id") or "").strip()
    )
    if not institute_id:
        raise HTTPException(status_code=400, detail="institute_id is required")
    rows = await exec_sql(
        "SELECT public.sp_get_upcoming_guest_sessions(%s::UUID) AS data;",
        (institute_id,)
    )
    if not rows or not rows[0].get("data"):
        return {"success": True, "data": {"sessions": []}}
    return {"success": True, "data": rows[0]["data"]}


@router.get("/live-classes/sessions/{session_id}/waiting-room")
async def get_waiting_room_guests(
    session_id: str,
    user=Depends(require_live_class_host),
):
    """Fetch pending guest join requests for host waiting room management."""
    await _require_session_in_caller_institute(session_id, user)
    rows = await exec_sql(
        "SELECT public.sp_get_waiting_room_guests(%s::UUID) AS data;",
        (session_id,)
    )
    if not rows or not rows[0].get("data"):
        return {"success": True, "data": {"waiting_count": 0, "guests": []}}
    return {"success": True, "data": rows[0]["data"]}


@router.post("/live-classes/sessions/{session_id}/guests/{request_id}/review")
async def review_guest_request(
    session_id: str,
    request_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(require_live_class_host),
):
    """Host action to admit or reject an external guest in the waiting room."""
    await _require_session_in_caller_institute(session_id, user)
    decision = payload.get("decision", "ADMIT").upper()
    reason = payload.get("reason")
    rows = await exec_sql(
        "SELECT public.sp_review_guest_request(%s::UUID, %s::UUID, %s::UUID, %s::VARCHAR, %s::TEXT) AS data;",
        (session_id, request_id, user["id"], decision, reason)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to review guest request")
    res = rows[0]["data"]

    # Real-time WebSocket notification to all room peers (including waiting guests)
    event_type = "guest.approved" if decision == "ADMIT" else "guest.rejected"
    await _live_class_ws_publish(session_id, {
        "type": event_type,
        "request_id": request_id,
        "guest_id": res.get("guest_id"),
        "decision": res.get("decision"),
    })

    return {"success": True, "data": res}


def _verify_guest_secret(request: Request, row: Dict[str, Any], guest_secret: Optional[str]) -> None:
    stored_hash = str(row.get("guest_secret_hash") or "").strip()
    if not stored_hash:
        return
    supplied = (guest_secret or request.headers.get("X-Guest-Secret") or request.query_params.get("guest_secret") or "").strip()
    if not supplied:
        raise HTTPException(status_code=403, detail="Guest session secret is required")
    supplied_hash = hashlib.sha256(supplied.encode("utf-8")).hexdigest()
    if not hmac.compare_digest(stored_hash, supplied_hash):
        raise HTTPException(status_code=403, detail="Invalid guest session secret")


@router.get("/live-classes/guest/status/{request_id}")
async def check_guest_admission_status(
    request_id: str,
    request: Request,
    guest_secret: Optional[str] = Query(None),
):
    """Check approval status of a guest waiting room request."""
    rows = await exec_sql(
        """
        SELECT gr.id AS request_id, gr.session_id, gr.guest_id, gr.request_status, gr.guest_secret_hash,
               gp.approval_status, gp.display_name, gp.guest_reference,
               lc.title AS session_title, lc.room_code
        FROM public.live_class_guest_requests gr
        JOIN public.live_class_guest_participants gp ON gp.id = gr.guest_id
        JOIN public.live_classes lc ON lc.id = gr.session_id
        WHERE gr.id = %s::UUID;
        """,
        (request_id,)
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Guest request not found")
    row = rows[0]
    _verify_guest_secret(request, row, guest_secret)
    is_removed = (row["approval_status"] == "REMOVED" or row["request_status"] == "REMOVED")
    return {
        "success": True,
        "data": {
            "request_id": str(row["request_id"]),
            "session_id": str(row["session_id"]),
            "guest_id": str(row["guest_id"]),
            "request_status": row["request_status"],
            "approval_status": row["approval_status"],
            "display_name": row["display_name"],
            "guest_reference": row.get("guest_reference", ""),
            "is_approved": (not is_removed and (row["approval_status"] == "APPROVED" or row["request_status"] == "APPROVED")),
            "is_rejected": (row["approval_status"] == "REJECTED" or row["request_status"] == "REJECTED" or is_removed),
            "is_removed": is_removed,
            "session_title": row["session_title"],
            "room_code": row["room_code"]
        }
    }


@router.get("/livekit/guest-token")
@router.post("/livekit/guest-token")
async def generate_guest_livekit_token(
    request: Request,
    request_id: str = Query(..., description="Approved guest request ID"),
    guest_secret: Optional[str] = Query(None, description="Guest capability secret issued at join request"),
):
    """Issue LiveKit WebRTC access token for an approved external guest."""
    rows = await exec_sql(
        """
        SELECT gr.id AS request_id, gr.session_id, gr.guest_id, gr.request_status, gr.guest_secret_hash,
               gp.approval_status, gp.display_name, gp.guest_reference,
               lc.title AS session_title, lc.room_code, lc.is_locked
        FROM public.live_class_guest_requests gr
        JOIN public.live_class_guest_participants gp ON gp.id = gr.guest_id
        JOIN public.live_classes lc ON lc.id = gr.session_id
        WHERE gr.id = %s::UUID;
        """,
        (request_id,)
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Guest request not found")
    row = rows[0]
    _verify_guest_secret(request, row, guest_secret)
    if str(row.get("request_status") or "").upper() == "REMOVED" or str(row.get("approval_status") or "").upper() == "REMOVED":
        raise HTTPException(status_code=403, detail="You have been removed from this meeting by the host")
    if row["request_status"] != "APPROVED" and row["approval_status"] != "APPROVED":
        raise HTTPException(status_code=403, detail="Guest has not been admitted yet by host")
    if row.get("is_locked"):
        raise HTTPException(status_code=423, detail="This meeting has been locked by the host")

    _, api_key, api_secret = _get_livekit_config()
    
    identity = str(row["guest_id"])
    name = row["display_name"]
    room = str(row["session_id"])
    now = int(time.time())
    claims = {
        "iss": api_key,
        "sub": identity,
        "name": f"{name} (Guest)",
        "video": {
            "roomJoin": True,
            "room": room,
            "canPublish": True,
            "canSubscribe": True,
            "canPublishData": True,
            "canPublishSources": ["camera", "microphone"],
            "canUpdateOwnMetadata": True,
            "roomAdmin": False,
            "roomCreate": False
        },
        "metadata": "guest",
        "nbf": now - 10,
        "exp": now + 4 * 3600
    }
    token = jwt.encode(claims, api_secret, algorithm="HS256")
    livekit_ws_url = resolve_browser_livekit_url(request)
    return {
        "success": True,
        "token": token,
        "livekit_url": livekit_ws_url,
        "room": room,
        "identity": identity,
        "name": name,
    }


# ============================================================================
# 12. ENROLLED STUDENTS, BREAKOUT ROOMS, HOST REASSIGNMENT AND SESSION SETTINGS
# ============================================================================

@router.get("/live-classes/students")
async def get_enrolled_students(
    class_id: Optional[str] = None,
    section_id: Optional[str] = None,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch enrolled students for dynamic session participant lists and attendance."""
    rows = await exec_sql(
        "SELECT public.sp_get_enrolled_students_for_class_section(%s::UUID, %s::UUID, %s::UUID) AS data;",
        (institute_id, class_id if class_id else None, section_id if section_id else None)
    )
    if not rows or not rows[0].get("data"):
        return {"success": True, "data": {"students": [], "count": 0}}
    return {"success": True, "data": rows[0]["data"]}


@router.get("/live-classes/sessions/{session_id}/breakout")
async def get_breakout_rooms(
    session_id: str,
    user=Depends(get_current_user),
):
    """Fetch active breakout rooms for the live session."""
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_breakout_rooms(%s::UUID) AS data;",
        (session_id,)
    )
    if not rows or not rows[0].get("data"):
        return {"success": True, "data": {"rooms": []}}
    return {"success": True, "data": rows[0]["data"]}


@router.post("/live-classes/sessions/{session_id}/breakout")
async def create_breakout_room(
    session_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Create a breakout room within an active session and pre-create its LiveKit sub-room."""
    await _require_session_in_caller_institute(session_id, user)
    name = payload.get("name", "Breakout Room")
    capacity = payload.get("capacity", 8)
    rows = await exec_sql(
        "SELECT public.sp_create_live_class_breakout_room(%s::UUID, %s::UUID, %s::UUID, %s::VARCHAR, %s::INTEGER) AS data;",
        (institute_id, user["id"], session_id, name, capacity)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to create breakout room")
    res = rows[0]["data"]
    room_obj = res.get("room") or {}
    br_id = str(room_obj.get("id") or "")
    if br_id:
        lk_subroom = f"{session_id}__br_{br_id}"
        try:
            lk_url, api_key, api_secret = _get_livekit_config()
            async with httpx.AsyncClient(timeout=4.0) as client:
                await client.post(
                    f"{lk_url}/twirp/livekit.RoomService/CreateRoom",
                    headers=_livekit_admin_headers(api_key, api_secret),
                    json={"name": lk_subroom, "empty_timeout": 300, "max_participants": int(capacity or 8)},
                )
        except Exception as e:
            logger.debug("[Breakout] CreateRoom notice: %s", e)

    await _live_class_ws_publish(session_id, {"type": "breakout.created", "room": room_obj})

    return {"success": True, "data": res}


@router.post("/live-classes/sessions/{session_id}/breakout/{room_id}/token")
async def generate_breakout_livekit_token(
    session_id: str,
    room_id: str,
    request: Request,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Issue LiveKit token for switching into an active breakout sub-room."""
    role = str(user.get("role") or "student").strip().lower()
    auth_rows = await exec_sql(
        "SELECT public.sp_authorize_meeting_join(%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, FALSE) AS data;",
        (institute_id, user["id"], role, session_id),
    )
    auth_res = auth_rows[0].get("data") if auth_rows else None
    if not isinstance(auth_res, dict) or auth_res.get("authorized") is not True:
        raise HTTPException(status_code=403, detail="Not authorized for this live session")
    is_host = bool(auth_res.get("is_host", False))
    lk_subroom = f"{session_id}__br_{room_id}"
    _, api_key, api_secret = _get_livekit_config()
    now = int(time.time())
    claims = {
        "iss": api_key,
        "sub": str(user["id"]),
        "name": str(user.get("full_name") or user.get("email") or "User"),
        "video": {
            "roomJoin": True,
            "room": lk_subroom,
            "canPublish": True,
            "canSubscribe": True,
            "canPublishData": True,
            "canPublishSources": ["camera", "microphone", "screen_share"],
            "canUpdateOwnMetadata": True,
            "roomAdmin": is_host,
            "roomCreate": is_host,
        },
        "metadata": role,
        "nbf": now - 10,
        "exp": now + 2 * 3600,
    }
    token = jwt.encode(claims, api_secret, algorithm="HS256")
    return {
        "success": True,
        "token": token,
        "livekit_url": resolve_browser_livekit_url(request),
        "room": lk_subroom,
        "main_session_id": session_id,
        "breakout_room_id": room_id,
    }


@router.post("/live-classes/sessions/{session_id}/breakout/{room_id}/close")
async def close_breakout_room(
    session_id: str,
    room_id: str,
    user=Depends(require_live_class_host),
):
    """Close an active breakout room, tear down its LiveKit sub-room, and return peers to main session."""
    await _require_session_in_caller_institute(session_id, user)
    rows = await exec_sql(
        "SELECT public.sp_close_live_class_breakout_room(%s::UUID) AS data;",
        (room_id,)
    )
    lk_subroom = f"{session_id}__br_{room_id}"
    try:
        lk_url, api_key, api_secret = _get_livekit_config()
        async with httpx.AsyncClient(timeout=4.0) as client:
            await client.post(
                f"{lk_url}/twirp/livekit.RoomService/DeleteRoom",
                headers=_livekit_admin_headers(api_key, api_secret),
                json={"room": lk_subroom},
            )
    except Exception:
        pass
    await _live_class_ws_publish(session_id, {"type": "breakout.closed", "room_id": room_id, "return_to_main": True})

    return {"success": True, "message": "Breakout room closed successfully"}


@router.get("/live-classes/sessions/{session_id}/settings")
async def get_session_settings(
    session_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fetch active or scheduled session settings and permissions."""
    try:
        uuid.UUID(session_id)
    except ValueError:
        raise HTTPException(status_code=400, detail="Invalid session_id UUID")
    rows = await exec_sql(
        "SELECT public.sp_get_live_class_session_settings(%s::UUID, %s::UUID) AS data;",
        (institute_id, session_id)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=404, detail="Session settings not found")
    return {"success": True, "data": rows[0]["data"]}


@router.post("/live-classes/sessions/{session_id}/settings")
async def update_session_settings(
    session_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Update session live controls and permissions."""
    try:
        uuid.UUID(session_id)
    except ValueError:
        raise HTTPException(status_code=400, detail="Invalid session_id UUID")
    rows = await exec_sql(
        "SELECT public.sp_update_live_class_session_settings(%s::UUID, %s::UUID, %s::UUID, %s::JSONB) AS data;",
        (institute_id, user["id"], session_id, json.dumps(payload))
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to update session settings")
    res = rows[0]["data"]
    updated_settings = res.get("settings", payload)

    # Real-time WebRTC and signaling broadcast across all workers
    await _live_class_ws_publish(session_id, {"type": "session.settings_updated", "settings": updated_settings})

    if updated_settings.get("allow_student_mic") is False:
        await _live_class_ws_publish(session_id, {"type": "participant_control", "action": "mute", "targetUserId": "all"})
        await _sync_livekit_participant_media(session_id, "all", is_muted=True)

    if updated_settings.get("allow_student_cam") is False:
        await _live_class_ws_publish(session_id, {"type": "participant_control", "action": "camera_off", "targetUserId": "all"})
        await _sync_livekit_participant_media(session_id, "all", is_cam_off=True)

    await _sync_livekit_participant_media(
        session_id,
        "all",
        allow_mic=updated_settings.get("allow_student_mic"),
        allow_cam=updated_settings.get("allow_student_cam"),
        allow_share=updated_settings.get("allow_student_share"),
    )

    return {"success": True, "data": updated_settings, "message": "Session settings updated successfully"}


@router.post("/live-classes/sessions/{session_id}/host")
async def reassign_session_host(
    session_id: str,
    payload: Dict[str, Any] = Body(...),
    user=Depends(require_live_class_host),
    institute_id=Depends(require_institute_id),
):
    """Reassign Host or Co-Host permissions to another meeting participant."""
    target_user_id = payload.get("target_user_id")
    role = payload.get("role", "host").lower()
    if not target_user_id:
        raise HTTPException(status_code=400, detail="target_user_id is required")

    rows = await exec_sql(
        "SELECT public.sp_reassign_live_class_host(%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::VARCHAR) AS data;",
        (institute_id, user["id"], session_id, target_user_id, role)
    )
    if not rows or not rows[0].get("data"):
        raise HTTPException(status_code=400, detail="Failed to reassign host role")
    res = rows[0]["data"]

    display_role = (
        "Co-Host"
        if role in ("co_host", "co-host", "cohost")
        else ("Host" if role == "host" else "Student")
    )
    await _live_class_ws_publish(session_id, {
        "type": "session.host_reassigned",
        "target_user_id": target_user_id,
        "role": role,
    })
    await _live_class_ws_publish(session_id, {
        "type": "role_assigned",
        "userId": str(target_user_id),
        "newRole": display_role,
    })

    return {"success": True, "data": res}


@router.post("/webhooks/livekit")
async def handle_livekit_webhook(
    request: Request,
    background_tasks: BackgroundTasks,
):
    """Signed LiveKit webhook receiver for event-driven participant presence & room lifecycle."""
    import base64
    raw_body = await request.body()
    auth_hdr = (request.headers.get("Authorization") or "").strip()
    token = auth_hdr[7:].strip() if auth_hdr.startswith("Bearer ") else auth_hdr
    api_secret = os.environ.get("LIVEKIT_API_SECRET", "")

    if os.environ.get("TESTING") != "1":
        if not token or not api_secret:
            raise HTTPException(status_code=401, detail="Missing LiveKit webhook authorization")
        try:
            claims = jwt.decode(token, api_secret, algorithms=["HS256"], options={"verify_aud": False})
            claim_sha = str(claims.get("sha256") or "").strip()
            if claim_sha:
                digest_b64 = base64.b64encode(hashlib.sha256(raw_body).digest()).decode("ascii")
                digest_hex = hashlib.sha256(raw_body).hexdigest()
                if claim_sha not in (digest_b64, digest_hex):
                    raise HTTPException(status_code=401, detail="LiveKit webhook checksum mismatch")
        except HTTPException:
            raise
        except Exception:
            raise HTTPException(status_code=401, detail="Invalid LiveKit webhook signature")

    try:
        ev = json.loads(raw_body.decode("utf-8") or "{}")
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid webhook JSON payload")

    ev_name = str(ev.get("event") or "").strip().lower()
    room_obj = ev.get("room") if isinstance(ev.get("room"), dict) else {}
    room_id = _parse_uuid_str(room_obj.get("name") or ev.get("room_name"))
    part_obj = ev.get("participant") if isinstance(ev.get("participant"), dict) else {}
    ident = str(part_obj.get("identity") or "").strip()

    if room_id and not ident.startswith("EG_"):
        part_uid = _parse_uuid_str(ident)
        if ev_name == "participant_joined" and part_uid:
            await exec_sql(
                "SELECT public.sp_live_class_heartbeat(%s::UUID, %s::UUID, NULL::UUID, 'student');",
                (room_id, part_uid),
                fetch=False,
            )
            await _live_class_ws_publish(room_id, {"type": "participant_joined", "user_id": part_uid})
        elif ev_name == "participant_left" and part_uid:
            await exec_sql(
                """
                UPDATE public.live_class_participants
                SET leave_time = COALESCE(leave_time, NOW()), last_leave_at = NOW(), updated_at = NOW()
                WHERE live_class_id = %s::uuid AND user_id = %s::uuid AND leave_time IS NULL;
                """,
                (room_id, part_uid),
                fetch=False,
            )
            await _live_class_ws_publish(room_id, {"type": "participant_left", "user_id": part_uid})
        elif ev_name == "room_finished":
            await _finalize_end_live_class(room_id, None, background_tasks, reason="livekit_room_finished")

    return {"success": True, "event": ev_name, "room_id": room_id}
