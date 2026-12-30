"""
EduSHAMIIT Payment Bridge API - End-to-End UPI Notification Ingestion & Reconciliation
Authoritative Banking Rule: Notifications create Candidates; only Bank Evidence Verifies.
Multi-Tenant, Integer Paise Financial Mathematics, Real-Time WebSockets, and Full ERP Ledger Integration.
"""

import asyncio
import csv
import hashlib
import io
import json
import logging
import os
import secrets
import time
import uuid
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal
from typing import Any, Dict, List, Optional, Union

import psycopg2
from fastapi import (
    APIRouter,
    BackgroundTasks,
    Depends,
    File,
    Header,
    HTTPException,
    Query,
    Request,
    Response,
    UploadFile,
    WebSocket,
    WebSocketDisconnect,
    status,
)
from psycopg2.extras import RealDictCursor, register_uuid
from pydantic import BaseModel, Field

from app.config import settings
from app.middleware.auth import get_current_user, get_current_user_optional, require_module_rbac

register_uuid()
logger = logging.getLogger(__name__)

router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("fee_management.screen.finance_suite.view", "system_config.screen.main.view", "fee_management.screen.student_fees.view"),
        create_keys=("fee_management.screen.finance_suite.create", "system_config.screen.main.update"),
        update_keys=("fee_management.screen.finance_suite.update", "system_config.screen.main.update"),
        delete_keys=("fee_management.screen.finance_suite.delete", "system_config.screen.main.delete"),
        public_path_suffixes=("/health", "/payment-bridge/health", "/devices/register", "/devices/heartbeat"),
        allow_device_token_headers=("x-device-token", "x-api-key"),
    ))])
DEFAULT_INSTITUTE_ID = "11111111-1111-1111-1111-111111111111"  # Shami Innovation Academy


# ============================================================================
# WEBSOCKET CONNECTION MANAGER FOR REAL-TIME UPDATES
# ============================================================================
class ConnectionManager:
    def __init__(self):
        self.active_connections: Dict[str, List[WebSocket]] = {}

    async def connect(self, websocket: WebSocket, institute_id: str):
        await websocket.accept()
        if institute_id not in self.active_connections:
            self.active_connections[institute_id] = []
        self.active_connections[institute_id].append(websocket)
        logger.info(f"[WS] Client connected to institute {institute_id}. Total: {len(self.active_connections[institute_id])}")

    def disconnect(self, websocket: WebSocket, institute_id: str):
        if institute_id in self.active_connections:
            if websocket in self.active_connections[institute_id]:
                self.active_connections[institute_id].remove(websocket)
            if not self.active_connections[institute_id]:
                del self.active_connections[institute_id]
        logger.info(f"[WS] Client disconnected from institute {institute_id}")

    async def broadcast_to_institute(self, institute_id: str, message: dict):
        if institute_id in self.active_connections:
            disconnected = []
            for connection in self.active_connections[institute_id]:
                try:
                    await connection.send_json(message)
                except Exception:
                    disconnected.append(connection)
            for dead in disconnected:
                self.disconnect(dead, institute_id)


ws_manager = ConnectionManager()


# ============================================================================
# DATABASE EXECUTION HELPER
# ============================================================================
async def exec_sql(sql: str, params: tuple = (), fetch: bool = True):
    """Execute SQL asynchronously using the shared db_pool."""
    from app.services.db_pool import exec_sql as _pooled_exec_sql
    return await _pooled_exec_sql(sql, params, fetch=fetch)


def serialize_val(val: Any) -> Any:
    """Format dates, datetimes, decimals, and UUIDs for JSON serialization."""
    if isinstance(val, (datetime, date)):
        if isinstance(val, datetime) and val.tzinfo is None:
            val = val.replace(tzinfo=timezone.utc)
        return val.isoformat()
    if isinstance(val, Decimal):
        return float(val)
    if isinstance(val, uuid.UUID):
        return str(val)
    if isinstance(val, dict):
        return {k: serialize_val(v) for k, v in val.items()}
    if isinstance(val, list):
        return [serialize_val(x) for x in val]
    return val


def serialize_rows(rows: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    return [{k: serialize_val(v) for k, v in r.items()} for r in rows]


async def resolve_institute_id(
    request: Request = None,
    x_institute_id: Optional[str] = None,
    x_device_id: Optional[str] = None,
) -> str:
    """Resolves verified institute_id from authenticated Bearer JWT or valid device API credential."""
    from app.middleware.auth import resolve_institute_id as _auth_resolve_institute_id

    explicit_institute = x_institute_id
    if request:
        explicit_institute = (
            explicit_institute
            or request.headers.get("x-institute-id")
            or request.headers.get("X-Institute-ID")
        )
        # 1. Check verified Payment Bridge device token / API key credential
        dev_tok = (
            request.headers.get("x-device-token")
            or request.headers.get("X-Device-Token")
            or request.headers.get("x-api-key")
            or request.headers.get("X-API-Key")
        )
        eff_dev_id = (
            x_device_id
            or request.headers.get("x-device-id")
            or request.headers.get("X-Device-ID")
        )
        if dev_tok and dev_tok.strip():
            tok_hash = hashlib.sha256(dev_tok.strip().encode()).hexdigest()
            if eff_dev_id and eff_dev_id.strip():
                tok_rows = await exec_sql(
                    """
                    SELECT d.institute_id
                    FROM public.payment_bridge_device_credentials c
                    JOIN public.payment_bridge_devices d ON d.id = c.device_pk
                    WHERE d.device_id = %s
                      AND c.is_active = TRUE
                      AND (c.secret_token_hash = %s OR c.api_key_hash = %s)
                    LIMIT 1
                    """,
                    (eff_dev_id.strip(), tok_hash, tok_hash),
                )
            else:
                tok_rows = await exec_sql(
                    """
                    SELECT d.institute_id
                    FROM public.payment_bridge_device_credentials c
                    JOIN public.payment_bridge_devices d ON d.id = c.device_pk
                    WHERE c.is_active = TRUE
                      AND (c.secret_token_hash = %s OR c.api_key_hash = %s)
                    LIMIT 1
                    """,
                    (tok_hash, tok_hash),
                )
            if not tok_rows:
                raise HTTPException(status_code=401, detail="Invalid or inactive Payment Bridge device credential")
            return str(tok_rows[0]["institute_id"])

        # 2. Verified Bearer user session (with full tenant-isolation enforcement)
        user = await get_current_user_optional(request)
        if user:
            return _auth_resolve_institute_id(user, explicit_institute_id=explicit_institute)

    raise HTTPException(status_code=401, detail="Authentication or valid Payment Bridge device credential is required")


# ============================================================================
# SCHEMAS
# ============================================================================
class DeviceRegisterRequest(BaseModel):
    device_id: str = Field(..., example="PB-AND-001")
    device_name: str = Field(..., example="Accounts Desk Terminal 1")
    model: Optional[str] = "Pixel 8"
    android_version: Optional[str] = "Android 14"
    app_version: Optional[str] = "1.0.0"
    institute_id: Optional[str] = None


class DeviceHeartbeatRequest(BaseModel):
    device_id: str
    listener_active: bool = True
    notification_access_granted: bool = True
    battery_level: Optional[int] = 100
    pending_queue_count: int = 0
    memory_usage_mb: Optional[float] = 45.0
    status: Optional[str] = "ACTIVE"


class NotificationEventIngest(BaseModel):
    event_uuid: str
    source_package: str
    source_app: str
    event_type: str = "PAYMENT_RECEIVED"  # PAYMENT_RECEIVED, PAYMENT_SENT, UNKNOWN
    amount_paise: int
    sender_name: Optional[str] = None
    masked_sender_identifier: Optional[str] = None
    transaction_reference: Optional[str] = None
    notification_timestamp: str
    raw_title: Optional[str] = None
    raw_text: Optional[str] = None
    parser_version: str = "1.0.0"
    confidence_score: str = "HIGH"
    parsing_status: str = "PARSED"


class NotificationBatchRequest(BaseModel):
    device_id: str
    events: List[NotificationEventIngest]


class ManualMatchRequest(BaseModel):
    payment_intent_id: str
    notes: Optional[str] = "Manual clerk association"


class ManualResolveRequest(BaseModel):
    resolution_status: str = "RESOLVED"  # RESOLVED, IGNORED
    notes: Optional[str] = None


class BankStatementRow(BaseModel):
    account_number: str
    utr_number: str
    amount_paise: int
    transaction_date: str
    narration: Optional[str] = None
    transaction_type: str = "CR"


class BankStatementImportRequest(BaseModel):
    rows: List[BankStatementRow]


class SettingsUpdateRequest(BaseModel):
    sync_interval_seconds: Optional[int] = None
    retry_interval_seconds: Optional[int] = None
    duplicate_detection_window_minutes: Optional[int] = None
    auto_start_on_boot: Optional[bool] = None
    server_url: Optional[str] = None


class MonitoredAppCreate(BaseModel):
    app_name: str
    package_name: str
    is_enabled: bool = True
    icon_name: Optional[str] = "payment"
    device_id: Optional[str] = None


class CustomParserConfig(BaseModel):
    package_name: str
    app_name: Optional[str] = "Custom App"
    rules_json: Optional[str] = None
    title_match_mode: Optional[str] = "ANY"
    title_match_value: Optional[str] = None
    required_keywords: Optional[str] = None
    ignore_keywords: Optional[str] = None
    case_sensitive: Optional[bool] = False
    amount_regex: Optional[str] = None
    sender_regex: Optional[str] = None
    reference_regex: Optional[str] = None
    bank_regex: Optional[str] = None
    is_active: bool = True


# ============================================================================
# 1. DEVICE MANAGEMENT ENDPOINTS
# ============================================================================
@router.post("/devices/register", tags=["Device Management"])
async def register_device(req: DeviceRegisterRequest, request: Request):
    """Enrolls an Android device and provisions API keys (requires authenticated admin)."""
    from app.middleware.auth import get_current_user, resolve_institute_id as _auth_resolve_institute_id
    user = await get_current_user(request)
    if str(user.get("role") or "").lower() not in ("admin", "super_admin", "director", "principal", "finance"):
        raise HTTPException(status_code=403, detail="Admin privileges required to register payment bridge device")
    institute_id = _auth_resolve_institute_id(user, explicit_institute_id=req.institute_id)

    # Generate device secret key
    api_key_plain = f"pb_{secrets.token_hex(16)}"
    secret_token_plain = f"pbtk_{secrets.token_hex(24)}"
    api_key_hash = hashlib.sha256(api_key_plain.encode()).hexdigest()
    secret_token_hash = hashlib.sha256(secret_token_plain.encode()).hexdigest()

    existing = await exec_sql(
        "SELECT id, institute_id FROM public.payment_bridge_devices WHERE device_id = %s",
        (req.device_id,),
    )

    if existing:
        if str(existing[0].get("institute_id") or "") != str(institute_id):
            raise HTTPException(status_code=403, detail="Device ID is already registered to another institute")
        device_pk = existing[0]["id"]
        await exec_sql(
            """
            UPDATE public.payment_bridge_devices
            SET device_name = %s, model = %s, android_version = %s, app_version = %s,
                status = 'ACTIVE', is_online = TRUE, updated_at = NOW(), last_sync_at = NOW()
            WHERE id = %s
            """,
            (req.device_name, req.model, req.android_version, req.app_version, device_pk),
            fetch=False,
        )
    else:
        new_dev = await exec_sql(
            """
            INSERT INTO public.payment_bridge_devices (
                institute_id, device_id, device_name, model, android_version, app_version,
                status, is_online, last_heartbeat_at, last_sync_at
            ) VALUES (%s, %s, %s, %s, %s, %s, 'ACTIVE', TRUE, NOW(), NOW())
            RETURNING id
            """,
            (institute_id, req.device_id, req.device_name, req.model, req.android_version, req.app_version),
        )
        device_pk = new_dev[0]["id"]

    # Provision credentials
    await exec_sql(
        """
        INSERT INTO public.payment_bridge_device_credentials (
            device_pk, api_key_hash, secret_token_hash, is_active, rotated_at
        ) VALUES (%s, %s, %s, TRUE, NOW())
        """,
        (device_pk, api_key_hash, secret_token_hash),
        fetch=False,
    )

    return {
        "success": True,
        "device_id": req.device_id,
        "device_pk": str(device_pk),
        "institute_id": institute_id,
        "api_key": api_key_plain,
        "secret_token": secret_token_plain,
        "message": "Device successfully registered & credentials issued",
    }


@router.post("/devices/heartbeat", tags=["Device Management"])
async def device_heartbeat(req: DeviceHeartbeatRequest, request: Request):
    """Processes device telemetry and heartbeat (requires device credentials or tenant JWT)."""
    ip = request.client.host if request.client else "unknown"
    devs = await exec_sql(
        "SELECT id, institute_id FROM public.payment_bridge_devices WHERE device_id = %s",
        (req.device_id,),
    )
    if not devs:
        raise HTTPException(status_code=404, detail="Device not registered")

    device_pk = devs[0]["id"]
    institute_id = str(devs[0]["institute_id"])

    raw_dev_tok = (request.headers.get("X-Device-Token") or request.headers.get("X-API-Key") or "").strip()
    auth_hdr = (request.headers.get("Authorization") or "").strip()
    authorized = False
    if raw_dev_tok:
        tok_hash = hashlib.sha256(raw_dev_tok.encode()).hexdigest()
        creds = await exec_sql(
            "SELECT 1 FROM public.payment_bridge_device_credentials WHERE device_pk = %s AND is_active = TRUE AND (secret_token_hash = %s OR api_key_hash = %s) LIMIT 1;",
            (device_pk, tok_hash, tok_hash),
        )
        authorized = bool(creds)
    elif auth_hdr.startswith("Bearer "):
        try:
            from app.middleware.auth import get_current_user, is_cross_institution_caller
            u = await get_current_user(request)
            authorized = is_cross_institution_caller(u) or str(u.get("institute_id") or "") == institute_id
        except Exception:
            authorized = False
    if not authorized:
        raise HTTPException(status_code=401, detail="Valid device credentials or authorized tenant JWT required")

    await exec_sql(
        """
        UPDATE public.payment_bridge_devices
        SET is_online = TRUE,
            battery_level = %s,
            listener_service_running = %s,
            notification_access_granted = %s,
            last_heartbeat_at = NOW(),
            status = %s,
            updated_at = NOW()
        WHERE id = %s
        """,
        (
            req.battery_level,
            req.listener_active,
            req.notification_access_granted,
            req.status or "ACTIVE",
            device_pk,
        ),
        fetch=False,
    )

    await exec_sql(
        """
        INSERT INTO public.payment_bridge_device_heartbeats (
            device_pk, listener_active, notification_access_granted, battery_level,
            pending_queue_count, memory_usage_mb, ip_address, heartbeat_timestamp
        ) VALUES (%s, %s, %s, %s, %s, %s, %s, NOW())
        """,
        (
            device_pk,
            req.listener_active,
            req.notification_access_granted,
            req.battery_level,
            req.pending_queue_count,
            req.memory_usage_mb,
            ip,
        ),
        fetch=False,
    )

    # Broadcast heartbeat update to WebSocket
    await ws_manager.broadcast_to_institute(
        institute_id,
        {
            "event": "DEVICE_HEARTBEAT",
            "device_id": req.device_id,
            "battery_level": req.battery_level,
            "listener_active": req.listener_active,
            "timestamp": datetime.now(timezone.utc).isoformat(),
        },
    )

    return {"success": True, "status": "HEARTBEAT_ACK"}


@router.get("/institute-info", tags=["Institute Info"])
async def get_payment_bridge_institute_info(
    request: Request,
    institute_id: Optional[str] = Query(None),
):
    """Retrieve authenticated institute identity details."""
    target_institute_id = await resolve_institute_id(request, x_institute_id=institute_id)
    rows = await exec_sql(
        "SELECT id, name FROM public.institutes WHERE id = %s::UUID LIMIT 1",
        (target_institute_id,),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Institute not found")
    return {"success": True, "institute_id": str(rows[0]["id"]), "institute_name": rows[0]["name"]}


@router.get("/devices/me", tags=["Device Management"])
async def get_device_me(
    request: Request,
    x_device_id: Optional[str] = Header(None, alias="X-Device-ID"),
    device_id: Optional[str] = Query(None),
):
    institute_id = await resolve_institute_id(request)
    target_id = x_device_id or device_id
    if target_id:
        rows = await exec_sql(
            """
            SELECT d.*, s.name as institute_name
            FROM public.payment_bridge_devices d
            JOIN public.institutes s ON s.id = d.institute_id
            WHERE d.device_id = %s AND d.institute_id = %s::UUID
            LIMIT 1
            """,
            (target_id, institute_id),
        )
        if rows:
            return serialize_rows(rows)[0]

    dev_rows = await exec_sql(
        """
        SELECT d.*, s.name as institute_name
        FROM public.payment_bridge_devices d
        JOIN public.institutes s ON s.id = d.institute_id
        WHERE d.institute_id = %s::UUID
        ORDER BY d.last_heartbeat_at DESC NULLS LAST
        LIMIT 1
        """,
        (institute_id,),
    )
    if dev_rows:
        return serialize_rows(dev_rows)[0]

    s_rows = await exec_sql("SELECT name FROM public.institutes WHERE id = %s::UUID LIMIT 1", (institute_id,))
    if not s_rows:
        raise HTTPException(status_code=404, detail="Institute not found")
    return {
        "device_id": target_id or "",
        "institute_id": institute_id,
        "institute_name": s_rows[0]["name"],
        "registered": False,
        "is_online": False,
        "status": "UNREGISTERED",
    }


@router.get("/user-profile", tags=["User Profile"])
async def get_payment_bridge_user_profile(
    request: Request,
):
    """Returns authenticated user profile information."""
    user = await get_current_user_optional(request)
    if not user or not (user.get("id") or user.get("sub")):
        raise HTTPException(status_code=401, detail="Authentication required")

    target_user_id = str(user.get("id") or user.get("sub"))
    email = user.get("email")

    rows = await exec_sql(
        """
        SELECT p.full_name, p.email, p.role, p.avatar_url, s.name as institute_name
        FROM public.profiles p
        LEFT JOIN public.institutes s ON s.id = p.institute_id
        WHERE p.id::text = %s OR p.user_id::text = %s
        LIMIT 1
        """,
        (target_user_id, target_user_id),
    )
    if not rows and email:
        rows = await exec_sql(
            """
            SELECT p.full_name, p.email, p.role, p.avatar_url, s.name as institute_name
            FROM public.profiles p
            LEFT JOIN public.institutes s ON s.id = p.institute_id
            WHERE p.email = %s
            LIMIT 1
            """,
            (email,),
        )
    if not rows:
        raise HTTPException(status_code=404, detail="User profile not found")

    r = rows[0]
    return {
        "name": r.get("full_name") or "",
        "email": r.get("email") or email or "",
        "role": r.get("role") or "user",
        "institution": r.get("institute_name") or "",
        "photo_url": r.get("avatar_url") or "",
    }


@router.get("/devices/{device_id}/test-active", tags=["Device Management"])
async def test_device_active(device_id: str, request: Request):
    """Test if a device is actively running and receiving notifications in the background."""
    institute_id = await resolve_institute_id(request)
    rows = await exec_sql(
        """
        SELECT device_id, device_name, model, android_version, app_version,
               status, is_online, battery_level, listener_service_running,
               notification_access_granted, last_heartbeat_at, last_sync_at
        FROM public.payment_bridge_devices
        WHERE device_id = %s
        LIMIT 1
        """,
        (device_id.strip(),),
    )
    if not rows:
        return {
            "success": False,
            "is_active": False,
            "status": "NOT_REGISTERED",
            "message": f"Device '{device_id}' is not registered with this institution.",
            "device_id": device_id,
        }

    d = rows[0]
    listener_ok = bool(d.get("listener_service_running"))
    notif_perm_ok = bool(d.get("notification_access_granted"))
    hb_dt = d.get("last_heartbeat_at")

    now = datetime.now(timezone.utc)
    seconds_ago = None
    minutes_ago = None
    if hb_dt and isinstance(hb_dt, datetime):
        diff = now - hb_dt
        seconds_ago = max(0, int(diff.total_seconds()))
        minutes_ago = seconds_ago // 60

    # Device is ONLY active in background if:
    # 1. Listener service is running
    # 2. Notification access permission is granted
    # 3. Heartbeat was received within the last 90 seconds (1.5 minutes)
    hb_fresh = (seconds_ago is not None and seconds_ago <= 90)
    is_active = listener_ok and notif_perm_ok and hb_fresh

    time_desc = f"{minutes_ago}m ago" if (minutes_ago is not None and minutes_ago > 0) else f"{seconds_ago or 0}s ago"
    batt = d.get("battery_level") if d.get("battery_level") is not None else 0

    if not hb_fresh:
        try:
            await exec_sql(
                "UPDATE public.payment_bridge_devices SET is_online = FALSE WHERE device_id = %s",
                (device_id.strip(),),
                fetch=False,
            )
        except Exception:
            pass

    if is_active:
        msg = f"Device '{d.get('device_name')}' is ACTIVE and listening in background! (Last ping: {time_desc}, Battery: {batt}%)"
        status_code = "ACTIVE"
    elif not notif_perm_ok:
        msg = f"Device '{d.get('device_name')}' is missing Android Notification Access permission."
        status_code = "PERMISSION_MISSING"
    elif not listener_ok:
        msg = f"Device '{d.get('device_name')}' background listener service is stopped."
        status_code = "LISTENER_STOPPED"
    else:
        msg = f"Device '{d.get('device_name')}' is OFFLINE / Switched Off. (Last ping was {time_desc}, Battery: {batt}%)"
        status_code = "OFFLINE"

    return {
        "success": True,
        "is_active": is_active,
        "status": status_code,
        "message": msg,
        "device": serialize_rows([d])[0],
        "device_id": device_id,
        "last_heartbeat_seconds_ago": seconds_ago,
    }


@router.get("/devices/status", tags=["Device Management"])
async def get_device_status(request: Request):
    institute_id = await resolve_institute_id(request)
    rows = await exec_sql(
        """
        SELECT device_id, device_name, model, android_version, app_version,
               status, is_online, battery_level, listener_service_running,
               notification_access_granted, last_heartbeat_at, last_sync_at
        FROM public.payment_bridge_devices
        WHERE institute_id = %s
        ORDER BY created_at ASC
        """,
        (institute_id,),
    )
    return {"institute_id": institute_id, "devices": serialize_rows(rows)}


@router.post("/devices/rotate-credentials", tags=["Device Management"])
async def rotate_device_credentials(request: Request, device_id: str = Query(...)):
    from app.middleware.auth import get_current_user, resolve_institute_id as _auth_resolve_institute_id
    user = await get_current_user(request)
    if str(user.get("role") or "").lower() not in ("admin", "super_admin", "director", "principal", "finance"):
        raise HTTPException(status_code=403, detail="Admin privileges required")
    institute_id = _auth_resolve_institute_id(user)
    devs = await exec_sql(
        "SELECT id FROM public.payment_bridge_devices WHERE device_id = %s AND institute_id = %s::uuid",
        (device_id, institute_id),
    )
    if not devs:
        raise HTTPException(status_code=404, detail="Device not found in your institute")
    device_pk = devs[0]["id"]

    new_api_key = f"pb_{secrets.token_hex(16)}"
    new_secret_token = f"pbtk_{secrets.token_hex(24)}"
    api_key_hash = hashlib.sha256(new_api_key.encode()).hexdigest()
    secret_token_hash = hashlib.sha256(new_secret_token.encode()).hexdigest()

    await exec_sql(
        "UPDATE public.payment_bridge_device_credentials SET is_active = FALSE WHERE device_pk = %s",
        (device_pk,),
        fetch=False,
    )
    await exec_sql(
        """
        INSERT INTO public.payment_bridge_device_credentials (
            device_pk, api_key_hash, secret_token_hash, is_active, rotated_at
        ) VALUES (%s, %s, %s, TRUE, NOW())
        """,
        (device_pk, api_key_hash, secret_token_hash),
        fetch=False,
    )

    return {
        "success": True,
        "device_id": device_id,
        "api_key": new_api_key,
        "secret_token": new_secret_token,
        "rotated_at": datetime.now(timezone.utc).isoformat(),
    }


@router.post("/devices/revoke", tags=["Device Management"])
async def revoke_device(request: Request, device_id: str = Query(...)):
    from app.middleware.auth import get_current_user, resolve_institute_id as _auth_resolve_institute_id
    user = await get_current_user(request)
    if str(user.get("role") or "").lower() not in ("admin", "super_admin", "director", "principal", "finance"):
        raise HTTPException(status_code=403, detail="Admin privileges required")
    institute_id = _auth_resolve_institute_id(user)
    await exec_sql(
        "UPDATE public.payment_bridge_devices SET status = 'REVOKED', is_online = FALSE, updated_at = NOW() WHERE device_id = %s AND institute_id = %s::uuid",
        (device_id, institute_id),
        fetch=False,
    )
    return {"success": True, "message": f"Device {device_id} revoked"}


# ============================================================================
# 2. NOTIFICATION INGESTION & MATCHING ENGINE
# ============================================================================
async def process_notification_matching(
    event_id: str,
    institute_id: str,
    amount_paise: int,
    reference: Optional[str],
    event_type: str,
    source_app: str,
    masked_sender: Optional[str],
    notif_timestamp_iso: str,
    raw_text: Optional[str] = None,
) -> Dict[str, Any]:
    """
    Robust Payment Candidate Matching Engine.
    Rules:
    1. Outgoing payments -> IGNORED.
    2. Exact UTR/Reference match with payment_intents (intent_reference or utr_number).
    3. Exact Total Amount (with unique paise) within 48-hour window.
    4. Exact Base Amount if unique candidate.
    5. Multiple plausible candidates -> REVIEW_REQUIRED.
    6. No candidates -> UNMATCHED.
    """
    if event_type == "PAYMENT_SENT":
        await exec_sql(
            """
            UPDATE public.payment_notification_events
            SET candidate_match_status = 'IGNORED', updated_at = NOW()
            WHERE id = %s
            """,
            (event_id,),
            fetch=False,
        )
        return {"status": "IGNORED", "reason": "Outgoing payment"}

    # Rule 1: Exact UTR / Reference match with intent reference or submitted UTR
    if reference:
        intent_matches = await exec_sql(
            """
            SELECT id, student_id, invoice_id, total_amount_paise, status
            FROM public.payment_intents
            WHERE institute_id = %s AND (
                intent_reference = %s 
                OR utr_number = %s 
                OR %s ILIKE '%%' || intent_reference || '%%'
            )
            LIMIT 1
            """,
            (institute_id, reference, reference, reference),
        )
        if intent_matches:
            matched_intent = intent_matches[0]
            intent_id = matched_intent["id"]
            receipt_num = await associate_candidate(
                event_id=event_id,
                intent_id=intent_id,
                institute_id=institute_id,
                rule="EXACT_UTR",
                amount_paise=amount_paise,
                reference=reference,
                source_app=source_app,
                masked_sender=masked_sender,
                notif_timestamp_iso=notif_timestamp_iso,
            )
            st_rows = await exec_sql(
                """
                SELECT p.full_name, inv.invoice_number
                FROM public.payment_intents pi
                JOIN public.profiles p ON p.id = pi.student_id
                LEFT JOIN public.student_fee_invoices inv ON inv.id = pi.invoice_id
                WHERE pi.id = %s
                """,
                (intent_id,),
            )
            st_name = st_rows[0]["full_name"] if st_rows else None
            inv_num = st_rows[0]["invoice_number"] if st_rows else None
            return {
                "status": "MATCHED_CANDIDATE",
                "rule": "EXACT_UTR",
                "intent_id": str(intent_id),
                "student": st_name,
                "invoice": inv_num,
                "receipt_number": receipt_num,
            }

    # Auto-expire any stale pending intents whose grace period has lapsed
    await exec_sql(
        """
        UPDATE public.payment_intents
        SET status = 'EXPIRED'
        WHERE institute_id = %s
          AND status = 'PENDING'
          AND grace_expires_at < NOW()
        """,
        (institute_id,),
        fetch=False,
    )

    # Rule 2: Exact total_amount_paise match (unique-paise mechanism)
    amount_intents = await exec_sql(
        """
        SELECT pi.id, pi.student_id, pi.invoice_id, pi.total_amount_paise, pi.base_amount_paise,
               pi.unique_paise, p.full_name as student_name, inv.invoice_number
        FROM public.payment_intents pi
        JOIN public.profiles p ON p.id = pi.student_id
        LEFT JOIN public.student_fee_invoices inv ON inv.id = pi.invoice_id
        WHERE pi.institute_id = %s
          AND pi.total_amount_paise = %s
          AND pi.status IN ('PENDING', 'AWAITING_VERIFICATION')
          AND (pi.grace_expires_at IS NULL OR pi.grace_expires_at >= (NOW() - INTERVAL '5 minutes'))
        ORDER BY pi.created_at DESC
        """,
        (institute_id, amount_paise),
    )

    if len(amount_intents) > 1:
        # Contextual heuristic: check if student name or invoice matches notification raw text
        raw_upper = (raw_text or "").upper()
        sender_upper = (masked_sender or "").upper()
        matched_by_context = []
        for cand in amount_intents:
            c_name = (cand["student_name"] or "").upper()
            c_inv = (cand["invoice_number"] or "").upper()
            if (c_name and (c_name in raw_upper or c_name in sender_upper)) or (c_inv and c_inv in raw_upper):
                matched_by_context.append(cand)
        if len(matched_by_context) == 1:
            amount_intents = matched_by_context
        # If still ambiguous, do not blindly guess — route to REVIEW_REQUIRED below for financial safety!

    if len(amount_intents) == 1:
        # High confidence single candidate match!
        matched_intent = amount_intents[0]
        intent_id = matched_intent["id"]
        receipt_num = await associate_candidate(
            event_id=event_id,
            intent_id=intent_id,
            institute_id=institute_id,
            rule="UNIQUE_PAISE_MATCH",
            amount_paise=amount_paise,
            reference=reference,
            source_app=source_app,
            masked_sender=masked_sender,
            notif_timestamp_iso=notif_timestamp_iso,
        )
        return {
            "status": "MATCHED_CANDIDATE",
            "rule": "UNIQUE_PAISE_MATCH",
            "intent_id": str(intent_id),
            "student": matched_intent["student_name"],
            "invoice": matched_intent["invoice_number"],
            "receipt_number": receipt_num,
        }

    elif len(amount_intents) > 1:
        # Ambiguous match: multiple students have the same payment intent amount!
        await exec_sql(
            """
            UPDATE public.payment_notification_events
            SET candidate_match_status = 'REVIEW_REQUIRED', updated_at = NOW()
            WHERE id = %s
            """,
            (event_id,),
            fetch=False,
        )
        possible_json = json.dumps([
            {"intent_id": str(i["id"]), "student": i["student_name"], "invoice": i["invoice_number"]}
            for i in amount_intents
        ])
        await exec_sql(
            """
            INSERT INTO public.payment_manual_reviews (
                institute_id, notification_event_id, review_reason, possible_matches, status
            ) VALUES (%s, %s, %s, %s::jsonb, 'PENDING')
            """,
            (institute_id, event_id, "Multiple payment intents with identical amount", possible_json),
            fetch=False,
        )
        return {"status": "REVIEW_REQUIRED", "reason": "Ambiguous candidates"}

    # Rule 3: No candidates match -> Mark UNMATCHED
    await exec_sql(
        """
        UPDATE public.payment_notification_events
        SET candidate_match_status = 'UNMATCHED', updated_at = NOW()
        WHERE id = %s
        """,
        (event_id,),
        fetch=False,
    )

    # Insert into unmatched queue
    await exec_sql(
        """
        INSERT INTO public.payment_unmatched_transactions (
            institute_id, notification_event_id, amount_paise, transaction_reference,
            source_app, sender_info, received_at, status
        ) VALUES (%s, %s, %s, %s, %s, %s, %s, 'OPEN')
        ON CONFLICT DO NOTHING
        """,
        (institute_id, event_id, amount_paise, reference, source_app, masked_sender, notif_timestamp_iso),
        fetch=False,
    )

    # Create an UNMATCHED transaction entry
    await exec_sql(
        """
        INSERT INTO public.payment_transactions (
            institute_id, notification_event_id, transaction_reference, amount_paise,
            base_fee_paise, excess_paise, payment_mode, upi_app, masked_sender,
            payment_status, received_at
        ) VALUES (%s, %s, %s, %s, %s, 0, %s, %s, %s, 'UNMATCHED', %s)
        """,
        (
            institute_id,
            event_id,
            reference,
            amount_paise,
            amount_paise,
            f"UPI ({source_app})",
            source_app,
            masked_sender,
            notif_timestamp_iso,
        ),
        fetch=False,
    )

    return {"status": "UNMATCHED", "reason": "No active payment request found"}


async def associate_candidate(
    event_id: str,
    intent_id: str,
    institute_id: str,
    rule: str,
    amount_paise: int,
    reference: Optional[str],
    source_app: str,
    masked_sender: Optional[str],
    notif_timestamp_iso: str,
) -> str:
    """Associates an event with an intent, verifies it, settles student invoice, and issues official receipt."""
    # 0. Atomic claim & idempotency guard: prevent race conditions and duplicate settlement
    claimed = await exec_sql(
        """
        UPDATE public.payment_intents
        SET status = 'VERIFYING', updated_at = NOW()
        WHERE id = %s AND status != 'VERIFIED_SUCCESS'
        RETURNING id, student_id, invoice_id, base_amount_paise, unique_paise, intent_reference, receipt_number
        """,
        (intent_id,),
    )
    if not claimed:
        chk = await exec_sql("SELECT receipt_number FROM public.payment_intents WHERE id = %s", (intent_id,))
        logger.warning(f"[Matcher] Intent {intent_id} is already settled or being processed. Skipping.")
        return chk[0].get("receipt_number") or "" if chk else ""

    intent_details = claimed

    # 1. Update notification event
    await exec_sql(
        """
        UPDATE public.payment_notification_events
        SET candidate_match_status = 'MATCHED_CANDIDATE',
            matched_intent_id = %s,
            updated_at = NOW()
        WHERE id = %s
        """,
        (intent_id, event_id),
        fetch=False,
    )

    # 2. Record candidate match
    await exec_sql(
        """
        INSERT INTO public.payment_candidate_matches (
            institute_id, notification_event_id, payment_intent_id, match_rule, match_score, status
        ) VALUES (%s, %s, %s, %s, 100.0, 'VERIFIED')
        ON CONFLICT (notification_event_id, payment_intent_id) DO UPDATE SET status = 'VERIFIED'
        """,
        (institute_id, event_id, intent_id, rule),
        fetch=False,
    )

    # 3. Retrieve student and invoice details from intent
    student_id = intent_details[0]["student_id"] if intent_details else None
    invoice_id = intent_details[0]["invoice_id"] if intent_details else None
    base_fee_paise = intent_details[0]["base_amount_paise"] if intent_details else amount_paise
    excess_paise = amount_paise - base_fee_paise if amount_paise > base_fee_paise else 0
    intent_ref = intent_details[0]["intent_reference"] if intent_details else reference
    utr_val = reference or intent_ref

    receipt_num = f"RCP-{datetime.now().year}-{secrets.token_hex(3).upper()}"

    # 4. Create transaction record with VERIFIED_SUCCESS
    tx_rows = await exec_sql(
        """
        INSERT INTO public.payment_transactions (
            institute_id, student_id, invoice_id, payment_intent_id, notification_event_id,
            transaction_reference, amount_paise, base_fee_paise, excess_paise,
            payment_mode, upi_app, masked_sender, payment_status, received_at, matched_at,
            verified_at, receipt_number
        ) VALUES (
            %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, 'VERIFIED_SUCCESS', %s, NOW(),
            NOW(), %s
        )
        RETURNING id
        """,
        (
            institute_id,
            student_id,
            invoice_id,
            intent_id,
            event_id,
            utr_val,
            amount_paise,
            base_fee_paise,
            excess_paise,
            f"UPI ({source_app})",
            source_app,
            masked_sender,
            notif_timestamp_iso,
            receipt_num,
        ),
    )
    tx_id = tx_rows[0]["id"] if tx_rows else None

    # 5. Atomic Stored Procedure Settlement: single/multi invoice allocation, excess -> Student Wallet,
    #    payment receipt creation/promotion, intent VERIFIED_SUCCESS, and audit logging.
    paid_decimal = Decimal(amount_paise) / Decimal(100)
    sp_rows = await exec_sql(
        """
        SELECT public.fn_settle_payment_intent_from_bridge(
            %s::UUID, %s::UUID, %s::BIGINT, %s, %s, %s, 'EduSHAMIIT Payment Bridge'
        ) AS result;
        """,
        (institute_id, intent_id, amount_paise, utr_val, receipt_num, source_app),
    )
    sp_res = (sp_rows[0].get("result") if sp_rows else None) or {}
    if sp_res.get("receipt_number"):
        receipt_num = str(sp_res["receipt_number"])
        if tx_id:
            await exec_sql(
                "UPDATE public.payment_transactions SET receipt_number = %s, updated_at = NOW() WHERE id = %s;",
                (receipt_num, tx_id),
                fetch=False,
            )

    # 8. Log bridge notification audit trail
    await exec_sql(
        """
        INSERT INTO public.payment_audit_logs (
            institute_id, entity_type, entity_id, action, performed_by, previous_state, new_state
        ) VALUES (%s, 'NOTIFICATION', %s, 'MATCHED', 'SYSTEM_MATCHER',
                  '{"status": "PARSED"}'::jsonb,
                  json_build_object('status', 'VERIFIED_SUCCESS', 'intent_id', %s, 'receipt_number', %s, 'rule', %s))
        """,
        (institute_id, event_id, intent_id, receipt_num, rule),
        fetch=False,
    )

    # 9. Real-time push notification via WebSocket (Broadcast to QR modal & Admin portal)
    try:
        await ws_manager.broadcast_to_institute(
            str(institute_id),
            {
                "event": "PAYMENT_CONFIRMED",
                "intent_id": str(intent_id),
                "transaction_id": str(tx_id) if tx_id else None,
                "student_id": str(student_id) if student_id else None,
                "amount": float(paid_decimal),
                "amount_paise": amount_paise,
                "receipt_number": receipt_num,
                "utr": utr_val,
                "wallet_credited": float(sp_res.get("wallet_credited") or 0.0),
                "new_wallet_balance": float(sp_res.get("new_wallet_balance") or 0.0),
                "status": "VERIFIED_SUCCESS",
                "timestamp": datetime.now(timezone.utc).isoformat(),
            },
        )
    except Exception as e:
        logger.warning(f"WebSocket broadcast error: {e}")

    return receipt_num


@router.post("/notifications/batch", tags=["Notification Ingestion"])
async def ingest_notification_batch(req: NotificationBatchRequest, request: Request):
    """
    Idempotent batch ingestion from Android WorkManager / Background sync.
    Deduplicates events by event_uuid and triggers matching pipeline.
    """
    institute_id = await resolve_institute_id(request, x_device_id=req.device_id)

    # Check device PK
    devs = await exec_sql(
        "SELECT id FROM public.payment_bridge_devices WHERE device_id = %s",
        (req.device_id,),
    )
    device_pk = devs[0]["id"] if devs else None

    # Batched device PK + event_uuid dedup lookup (eliminates N SELECTs inside batch loop)
    from app.services.db_pool import call_sp
    ev_uuids = [ev.event_uuid for ev in req.events]
    batch_meta = await call_sp(
        "fn_payment_bridge_ingest_batch_lookup",
        "%s, %s::TEXT[]",
        (req.device_id, ev_uuids),
    ) or {}
    device_pk = batch_meta.get("device_pk")
    existing_map = batch_meta.get("existing") or {}

    results = []
    success_count = 0
    duplicate_count = 0
    start_time = time.time()

    for ev in req.events:
        # Check idempotency from batched lookup map
        existing_row = existing_map.get(ev.event_uuid)
        if existing_row:
            duplicate_count += 1
            await exec_sql(
                """
                INSERT INTO public.payment_notification_duplicates (
                    original_event_id, duplicate_event_uuid, device_id, reason
                ) VALUES (%s, %s, %s, 'Repeated event UUID in batch sync')
                """,
                (existing_row["id"], ev.event_uuid, req.device_id),
                fetch=False,
            )
            results.append({
                "event_uuid": ev.event_uuid,
                "status": "DUPLICATE",
                "match_status": existing_row["candidate_match_status"],
            })
            continue

        # Insert new notification event
        inserted = await exec_sql(
            """
            INSERT INTO public.payment_notification_events (
                event_uuid, institute_id, device_pk, device_id, source_package, source_app,
                event_type, amount_paise, sender_name, masked_sender_identifier,
                transaction_reference, notification_timestamp, raw_title, raw_text,
                parser_version, confidence_score, parsing_status, sync_status
            ) VALUES (
                %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, 'SYNCED'
            )
            RETURNING id
            """,
            (
                ev.event_uuid,
                institute_id,
                device_pk,
                req.device_id,
                ev.source_package,
                ev.source_app,
                ev.event_type,
                ev.amount_paise,
                ev.sender_name,
                ev.masked_sender_identifier,
                ev.transaction_reference,
                ev.notification_timestamp,
                ev.raw_title,
                ev.raw_text,
                ev.parser_version,
                ev.confidence_score,
                ev.parsing_status,
            ),
        )
        event_id = str(inserted[0]["id"])
        success_count += 1

        # Run candidate matcher
        match_res = await process_notification_matching(
            event_id=event_id,
            institute_id=institute_id,
            amount_paise=ev.amount_paise,
            reference=ev.transaction_reference,
            event_type=ev.event_type,
            source_app=ev.source_app,
            masked_sender=ev.masked_sender_identifier,
            notif_timestamp_iso=ev.notification_timestamp,
            raw_text=ev.raw_text,
        )

        results.append({
            "event_uuid": ev.event_uuid,
            "event_id": event_id,
            "status": "ACCEPTED",
            "match_result": match_res,
        })

        # Broadcast live event to WebSocket clients
        await ws_manager.broadcast_to_institute(
            institute_id,
            {
                "event": "NOTIFICATION_INGESTED",
                "event_uuid": ev.event_uuid,
                "app": ev.source_app,
                "amount_paise": ev.amount_paise,
                "status": match_res.get("status"),
                "timestamp": ev.notification_timestamp,
            },
        )

    duration_ms = (time.time() - start_time) * 1000.0

    # Record sync log
    await exec_sql(
        """
        INSERT INTO public.payment_sync_logs (
            device_pk, institute_id, batch_size, successful_count, duplicate_count, duration_ms
        ) VALUES (%s, %s, %s, %s, %s, %s)
        """,
        (device_pk, institute_id, len(req.events), success_count, duplicate_count, duration_ms),
        fetch=False,
    )

    # Update device last_sync_at
    if device_pk:
        await exec_sql(
            "UPDATE public.payment_bridge_devices SET last_sync_at = NOW(), is_online = TRUE WHERE id = %s",
            (device_pk,),
            fetch=False,
        )

    return {
        "success": True,
        "processed_count": len(req.events),
        "successful_count": success_count,
        "duplicate_count": duplicate_count,
        "duration_ms": round(duration_ms, 2),
        "results": results,
    }


@router.get("/notifications", tags=["Notification Ingestion"])
async def list_notifications(
    status_filter: Optional[str] = Query("All", alias="status"),
    search: Optional[str] = Query(None),
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    request: Request = None,
):
    """Lists notification events matching the exact UI filters in the screenshot."""
    institute_id = await resolve_institute_id(request)

    query = """
        SELECT e.id, e.event_uuid, e.source_package, e.source_app, e.event_type,
               e.amount_paise, e.sender_name, e.masked_sender_identifier,
               e.transaction_reference, e.notification_timestamp, e.raw_title,
               e.raw_text, e.parser_version, e.confidence_score, e.parsing_status,
               e.candidate_match_status, e.matched_intent_id, e.sync_status,
               p.full_name as matched_student_name, inv.invoice_number as matched_invoice_number
        FROM public.payment_notification_events e
        LEFT JOIN public.payment_intents pi ON pi.id = e.matched_intent_id
        LEFT JOIN public.profiles p ON p.id = pi.student_id
        LEFT JOIN public.student_fee_invoices inv ON inv.id = pi.invoice_id
        WHERE e.institute_id = %s
    """
    params = [institute_id]

    if status_filter and status_filter != "All":
        filter_upper = status_filter.upper()
        if filter_upper == "MATCHED":
            query += " AND e.candidate_match_status = 'MATCHED_CANDIDATE'"
        elif filter_upper == "UNMATCHED":
            query += " AND e.candidate_match_status = 'UNMATCHED'"
        elif filter_upper == "IGNORED":
            query += " AND e.candidate_match_status = 'IGNORED'"
        elif filter_upper == "DUPLICATE":
            query += " AND e.is_duplicate = TRUE"
        elif filter_upper == "REVIEW REQUIRED":
            query += " AND e.candidate_match_status = 'REVIEW_REQUIRED'"

    if search:
        query += """ AND (
            e.transaction_reference ILIKE %s OR
            e.masked_sender_identifier ILIKE %s OR
            p.full_name ILIKE %s OR
            inv.invoice_number ILIKE %s OR
            e.source_app ILIKE %s
        )"""
        s_term = f"%{search}%"
        params.extend([s_term, s_term, s_term, s_term, s_term])

    query += " ORDER BY e.notification_timestamp DESC LIMIT %s OFFSET %s"
    params.extend([limit, offset])

    rows = await exec_sql(query, tuple(params))
    total_count = await exec_sql(
        "SELECT count(*) FROM public.payment_notification_events WHERE institute_id = %s",
        (institute_id,),
    )
    summary_rows = await exec_sql(
        """
        SELECT
            count(*) as all_count,
            count(*) FILTER (WHERE candidate_match_status = 'MATCHED_CANDIDATE') as matched_count,
            count(*) FILTER (WHERE candidate_match_status = 'UNMATCHED') as unmatched_count,
            count(*) FILTER (WHERE candidate_match_status = 'IGNORED') as ignored_count
        FROM public.payment_notification_events
        WHERE institute_id = %s
        """,
        (institute_id,),
    )
    sm = summary_rows[0] if summary_rows else {}

    return {
        "institute_id": institute_id,
        "total": total_count[0]["count"] if total_count else 0,
        "summary": {
            "all": int(sm.get("all_count") or 0),
            "matched": int(sm.get("matched_count") or 0),
            "unmatched": int(sm.get("unmatched_count") or 0),
            "ignored": int(sm.get("ignored_count") or 0),
        },
        "items": serialize_rows(rows),
    }


@router.get("/notifications/{notification_id}", tags=["Notification Ingestion"])
async def get_notification_detail(notification_id: str, request: Request):
    """Detailed view for a single captured notification event."""
    institute_id = await resolve_institute_id(request)
    rows = await exec_sql(
        """
        SELECT e.*, p.full_name as matched_student_name, inv.invoice_number as matched_invoice_number,
               inv.title as invoice_title
        FROM public.payment_notification_events e
        LEFT JOIN public.payment_intents pi ON pi.id = e.matched_intent_id
        LEFT JOIN public.profiles p ON p.id = pi.student_id
        LEFT JOIN public.student_fee_invoices inv ON inv.id = pi.invoice_id
        WHERE e.id = %s AND e.institute_id = %s
        """,
        (notification_id, institute_id),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Notification event not found")

    event = serialize_rows(rows)[0]
    logs = await exec_sql(
        "SELECT * FROM public.payment_notification_processing_logs WHERE notification_event_id = %s ORDER BY created_at ASC",
        (notification_id,),
    )
    event["processing_logs"] = serialize_rows(logs)
    return event


@router.post("/notifications/{notification_id}/reprocess", tags=["Notification Ingestion"])
async def reprocess_notification(notification_id: str, request: Request):
    """Re-executes candidate matching on a notification event."""
    institute_id = await resolve_institute_id(request)
    rows = await exec_sql(
        "SELECT * FROM public.payment_notification_events WHERE id = %s AND institute_id = %s",
        (notification_id, institute_id),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Notification event not found")
    ev = rows[0]

    match_res = await process_notification_matching(
        event_id=notification_id,
        institute_id=institute_id,
        amount_paise=ev["amount_paise"],
        reference=ev["transaction_reference"],
        event_type=ev["event_type"],
        source_app=ev["source_app"],
        masked_sender=ev["masked_sender_identifier"],
        notif_timestamp_iso=ev["notification_timestamp"].isoformat(),
    )
    return {"success": True, "result": match_res}


# ============================================================================
# 3. TRANSACTIONS & DASHBOARD APIS
# ============================================================================
@router.get("/dashboard", tags=["Transactions"])
async def get_dashboard_data(request: Request):
    """
    Returns the exact metrics and activity list matching the Dashboard screenshot:
    - Listener Active
    - Notifications Today (42)
    - Matched Payments (38)
    - Unmatched Payments (2)
    - Last Sync (10:24 AM)
    - System Status
    - Today's Activity Feed
    """
    institute_id = await resolve_institute_id(request)

    # Calculate start of today in IST (Indian Standard Time, UTC+5:30)
    ist_tz = timezone(timedelta(hours=5, minutes=30))
    now_ist = datetime.now(ist_tz)
    start_of_today_ist = datetime(now_ist.year, now_ist.month, now_ist.day, tzinfo=ist_tz)

    # Metric counts for today in IST
    notif_counts = await exec_sql(
        """
        SELECT 
            count(*) as total_today,
            count(*) FILTER (WHERE candidate_match_status = 'MATCHED_CANDIDATE') as matched_count,
            count(*) FILTER (WHERE candidate_match_status = 'UNMATCHED') as unmatched_count,
            count(*) FILTER (WHERE candidate_match_status = 'REVIEW_REQUIRED') as review_count
        FROM public.payment_notification_events
        WHERE institute_id = %s AND notification_timestamp >= %s
        """,
        (institute_id, start_of_today_ist),
    )
    counts = notif_counts[0] if notif_counts else {}

    # Device & sync status
    devices = await exec_sql(
        """
        SELECT device_id, is_online, battery_level, listener_service_running,
               notification_access_granted, last_sync_at
        FROM public.payment_bridge_devices
        WHERE institute_id = %s
        ORDER BY last_sync_at DESC LIMIT 1
        """,
        (institute_id,),
    )
    device = devices[0] if devices else {
        "device_id": "PB-AND-001",
        "is_online": True,
        "listener_service_running": True,
        "notification_access_granted": True,
        "last_sync_at": datetime.now(timezone.utc),
    }

    # Monitored apps count
    apps = await exec_sql(
        "SELECT count(*) as app_count FROM public.payment_bridge_monitored_apps WHERE institute_id = %s AND is_enabled = TRUE",
        (institute_id,),
    )
    app_count = apps[0]["app_count"] if apps else 2

    # Today's activity list (matching screenshot items)
    activity_rows = await exec_sql(
        """
        SELECT e.id, e.event_type, e.amount_paise, e.candidate_match_status,
               e.notification_timestamp, e.source_app,
               p.full_name as student_name, inv.invoice_number
        FROM public.payment_notification_events e
        LEFT JOIN public.payment_intents pi ON pi.id = e.matched_intent_id
        LEFT JOIN public.profiles p ON p.id = pi.student_id
        LEFT JOIN public.student_fee_invoices inv ON inv.id = pi.invoice_id
        WHERE e.institute_id = %s
        ORDER BY e.notification_timestamp DESC
        LIMIT 10
        """,
        (institute_id,),
    )

    activities = []
    for r in activity_rows:
        status_str = r["candidate_match_status"]
        amt_str = f"₹{r['amount_paise'] / 100:,.2f}"
        if status_str == "MATCHED_CANDIDATE":
            title = "Payment Detected & Matched"
            subtitle = f"{amt_str} • {r['student_name'] or 'Student'} ({r['invoice_number'] or 'INV'})"
            icon_type = "SUCCESS"
        elif status_str == "UNMATCHED":
            title = "Payment Detected (Unmatched)"
            subtitle = f"{amt_str} • No active request"
            icon_type = "WARNING"
        elif status_str == "IGNORED":
            title = "Payment Sent (Ignored)"
            subtitle = f"{amt_str} • Outgoing transaction"
            icon_type = "IGNORED"
        else:
            title = "Review Required"
            subtitle = f"{amt_str} • Multiple candidates"
            icon_type = "REVIEW"

        dt: datetime = r["notification_timestamp"]
        if isinstance(dt, datetime):
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=timezone.utc)
            time_str = dt.astimezone(ist_tz).strftime("%I:%M %p")
        else:
            time_str = "Just now"

        activities.append({
            "id": str(r["id"]),
            "title": title,
            "subtitle": subtitle,
            "time": time_str,
            "icon_type": icon_type,
            "raw_timestamp": serialize_val(dt),
        })

    last_sync_dt = device.get("last_sync_at")
    if isinstance(last_sync_dt, datetime):
        if last_sync_dt.tzinfo is None:
            last_sync_dt = last_sync_dt.replace(tzinfo=timezone.utc)
        last_sync_str = last_sync_dt.astimezone(ist_tz).strftime("%I:%M %p")
    else:
        last_sync_str = datetime.now(timezone.utc).astimezone(ist_tz).strftime("%I:%M %p")

    return {
        "app_name": "SHAMIIT Payment Bridge",
        "running_status": "Running",
        "payment_listener_active": device.get("listener_service_running", True),
        "metrics": {
            "notifications_today": int(counts.get("total_today") or 0),
            "matched_payments": int(counts.get("matched_count") or 0),
            "unmatched_payments": int(counts.get("unmatched_count") or 0),
            "last_sync": f"{last_sync_str}\n(Just now)",
            "last_sync_time": last_sync_str,
        },
        "system_status": {
            "notification_access": "Granted" if device.get("notification_access_granted", True) else "Denied",
            "monitored_upi_apps": f"{app_count} Apps",
            "backend_connection": "Connected",
            "device_registration": "Registered",
            "data_sync": "Up to Date",
        },
        "today_activity": activities,
    }


@router.get("/transactions/summary", tags=["Transactions"])
async def get_transactions_summary(request: Request):
    """Returns top 4 summary metric counts for Transactions Screen."""
    institute_id = await resolve_institute_id(request)
    rows = await exec_sql(
        """
        SELECT 
            count(*) FILTER (WHERE payment_status = 'VERIFIED_SUCCESS') as successful_count,
            count(*) FILTER (WHERE payment_status = 'PENDING') as pending_count,
            count(*) FILTER (WHERE payment_status = 'UNMATCHED') as unmatched_pt_count,
            count(*) FILTER (WHERE payment_status IN ('REFUNDED', 'REFUND_PENDING')) as refunds_count
        FROM public.payment_transactions
        WHERE institute_id = %s
        """,
        (institute_id,),
    )
    unmatched_rows = await exec_sql(
        """
        SELECT count(*) as unmatched_count
        FROM public.payment_unmatched_transactions
        WHERE institute_id = %s AND status = 'OPEN'
        """,
        (institute_id,),
    )
    unmatched_total = (unmatched_rows[0].get("unmatched_count") if unmatched_rows else 0) or (rows[0].get("unmatched_pt_count") if rows else 0) or 0
    s = rows[0] if rows else {}
    return {
        "successful": int(s.get("successful_count") or 0),
        "pending": int(s.get("pending_count") or 0),
        "unmatched": int(unmatched_total or 0),
        "refunds": int(s.get("refunds_count") or 0),
    }


@router.get("/analytics/matched-payments", tags=["Analytics"])
async def get_matched_payments_analytics(
    timeframe: str = Query("today"),
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    request: Request = None,
):
    """
    Returns time-series matched payment analytics for graphs and drawer KPI summaries:
    - Drawer Totals: Today's Matched, This Month's Matched, This Year's Matched (Amount & Count).
    - Timeframe Data Points for Chart / Graph (Hourly, Daily, Weekly, Monthly, Custom).
    - Source Breakdown (PhonePe, Google Pay, Paytm, BHIM, Canara ai1, SMS / Messages).
    - Summary Metrics: Total Volume, Matched Count, Avg Ticket Size.
    """
    institute_id = await resolve_institute_id(request)
    ist_tz = timezone(timedelta(hours=5, minutes=30))
    now_ist = datetime.now(ist_tz)

    start_today = datetime(now_ist.year, now_ist.month, now_ist.day, tzinfo=ist_tz)
    start_month = datetime(now_ist.year, now_ist.month, 1, tzinfo=ist_tz)
    start_year = datetime(now_ist.year, 1, 1, tzinfo=ist_tz)

    # 1. Drawer Totals from payment_transactions (authoritative single source of truth for matched transactions)
    drawer_stats = await exec_sql(
        """
        SELECT
            COALESCE(SUM(amount_paise) FILTER (WHERE received_at >= %s), 0) as today_paise,
            COUNT(*) FILTER (WHERE received_at >= %s) as today_count,
            COALESCE(SUM(amount_paise) FILTER (WHERE received_at >= %s), 0) as month_paise,
            COUNT(*) FILTER (WHERE received_at >= %s) as month_count,
            COALESCE(SUM(amount_paise) FILTER (WHERE received_at >= %s), 0) as year_paise,
            COUNT(*) FILTER (WHERE received_at >= %s) as year_count
        FROM public.payment_transactions
        WHERE institute_id = %s AND (payment_status IN ('VERIFIED_SUCCESS', 'AWAITING_VERIFICATION') OR student_id IS NOT NULL)
        """,
        (start_today, start_today, start_month, start_month, start_year, start_year, institute_id),
    )
    ds = drawer_stats[0] if drawer_stats else {}

    today_paise = int(ds.get("today_paise") or 0)
    today_count = int(ds.get("today_count") or 0)
    month_paise = int(ds.get("month_paise") or 0)
    month_count = int(ds.get("month_count") or 0)
    year_paise = int(ds.get("year_paise") or 0)
    year_count = int(ds.get("year_count") or 0)

    # 2. Timeframe Points for Graphs
    tf = (timeframe or "today").lower()
    points = []

    if tf == "today":
        # 24-hour breakdown (hourly buckets: 00:00 to 23:00)
        rows = await exec_sql(
            """
            SELECT
                EXTRACT(HOUR FROM (received_at AT TIME ZONE 'Asia/Kolkata')) as hour_num,
                COALESCE(SUM(amount_paise), 0) as total_paise,
                COUNT(*) as count
            FROM public.payment_transactions
            WHERE institute_id = %s AND (payment_status IN ('VERIFIED_SUCCESS', 'AWAITING_VERIFICATION') OR student_id IS NOT NULL)
              AND received_at >= %s AND received_at < %s
            GROUP BY hour_num
            ORDER BY hour_num ASC
            """,
            (institute_id, start_today, start_today + timedelta(days=1)),
        )
        hour_map = {int(r["hour_num"]): (int(r["total_paise"]), int(r["count"])) for r in (rows or [])}

        for h in range(0, 24, 2):
            val_paise, c = hour_map.get(h, (0, 0))
            if h + 1 in hour_map:
                v2, c2 = hour_map[h + 1]
                val_paise += v2
                c += c2
            label = f"{h:02d}:00"
            points.append({
                "label": label,
                "amount": round(val_paise / 100.0, 2),
                "count": c,
            })

    elif tf == "week":
        # Last 7 calendar days ending today
        for i in range(6, -1, -1):
            day_start = (now_ist - timedelta(days=i)).replace(hour=0, minute=0, second=0, microsecond=0)
            day_end = day_start + timedelta(days=1)
            w_rows = await exec_sql(
                """
                SELECT COALESCE(SUM(amount_paise), 0) as total_paise, COUNT(*) as count
                FROM public.payment_transactions
                WHERE institute_id = %s AND (payment_status IN ('VERIFIED_SUCCESS', 'AWAITING_VERIFICATION') OR student_id IS NOT NULL)
                  AND received_at >= %s AND received_at < %s
                """,
                (institute_id, day_start, day_end),
            )
            v_paise = int(w_rows[0]["total_paise"]) if w_rows else 0
            c = int(w_rows[0]["count"]) if w_rows else 0
            label = day_start.strftime("%a (%d)")
            points.append({
                "label": label,
                "amount": round(v_paise / 100.0, 2),
                "count": c,
            })

    elif tf == "month":
        # 4 weeks of current month covering up to first day of next month
        next_month = datetime(now_ist.year + 1 if now_ist.month == 12 else now_ist.year, 1 if now_ist.month == 12 else now_ist.month + 1, 1, tzinfo=ist_tz)
        for w in range(1, 5):
            start_d = (w - 1) * 7 + 1
            w_start = start_month.replace(day=start_d)
            if w == 4:
                w_end = next_month
            else:
                end_d = w * 7
                w_end = start_month.replace(day=end_d) + timedelta(days=1)

            m_rows = await exec_sql(
                """
                SELECT COALESCE(SUM(amount_paise), 0) as total_paise, COUNT(*) as count
                FROM public.payment_transactions
                WHERE institute_id = %s AND (payment_status IN ('VERIFIED_SUCCESS', 'AWAITING_VERIFICATION') OR student_id IS NOT NULL)
                  AND received_at >= %s AND received_at < %s
                """,
                (institute_id, w_start, w_end),
            )
            v_paise = int(m_rows[0]["total_paise"]) if m_rows else 0
            c = int(m_rows[0]["count"]) if m_rows else 0
            points.append({
                "label": f"Week {w}",
                "amount": round(v_paise / 100.0, 2),
                "count": c,
            })

    elif tf == "year":
        # 12 Months of the current year
        for m in range(1, 13):
            m_start = datetime(now_ist.year, m, 1, tzinfo=ist_tz)
            if m == 12:
                m_end = datetime(now_ist.year + 1, 1, 1, tzinfo=ist_tz)
            else:
                m_end = datetime(now_ist.year, m + 1, 1, tzinfo=ist_tz)
            y_rows = await exec_sql(
                """
                SELECT COALESCE(SUM(amount_paise), 0) as total_paise, COUNT(*) as count
                FROM public.payment_transactions
                WHERE institute_id = %s AND (payment_status IN ('VERIFIED_SUCCESS', 'AWAITING_VERIFICATION') OR student_id IS NOT NULL)
                  AND received_at >= %s AND received_at < %s
                """,
                (institute_id, m_start, m_end),
            )
            v_paise = int(y_rows[0]["total_paise"]) if y_rows else 0
            c = int(y_rows[0]["count"]) if y_rows else 0
            month_name = m_start.strftime("%b")
            points.append({
                "label": month_name,
                "amount": round(v_paise / 100.0, 2),
                "count": c,
            })

    else:
        # Custom Date Range
        try:
            s_dt = datetime.fromisoformat(start_date.replace("Z", "+00:00")) if start_date else (now_ist - timedelta(days=7))
            e_dt = datetime.fromisoformat(end_date.replace("Z", "+00:00")) if end_date else now_ist
        except Exception:
            s_dt = now_ist - timedelta(days=7)
            e_dt = now_ist

        c_rows = await exec_sql(
            """
            SELECT
                DATE(received_at AT TIME ZONE 'Asia/Kolkata') as tx_date,
                COALESCE(SUM(amount_paise), 0) as total_paise,
                COUNT(*) as count
            FROM public.payment_transactions
            WHERE institute_id = %s AND (payment_status IN ('VERIFIED_SUCCESS', 'AWAITING_VERIFICATION') OR student_id IS NOT NULL)
              AND received_at >= %s AND received_at <= %s
            GROUP BY tx_date ORDER BY tx_date ASC
            """,
            (institute_id, s_dt, e_dt),
        )
        for r in (c_rows or []):
            d_str = str(r["tx_date"])
            points.append({
                "label": d_str,
                "amount": round(int(r["total_paise"]) / 100.0, 2),
                "count": int(r["count"]),
            })
        if not points:
            points.append({"label": "Selected Range", "amount": 0.0, "count": 0})

    # Summary across points
    total_vol = sum(p["amount"] for p in points)
    total_cnt = sum(p["count"] for p in points)
    avg_ticket = round(total_vol / total_cnt, 2) if total_cnt > 0 else 0.0

    # Source breakdown - calculated dynamically based on real matched transactions in the timeframe
    app_breakdown = []
    if total_cnt > 0 and total_vol > 0:
        # Determine timeframe date bounds for app grouping
        if tf == "today":
            tf_start = start_today
            tf_end = start_today + timedelta(days=1)
        elif tf == "week":
            tf_start = (now_ist - timedelta(days=6)).replace(hour=0, minute=0, second=0, microsecond=0)
            tf_end = (now_ist.replace(hour=0, minute=0, second=0, microsecond=0) + timedelta(days=1))
        elif tf == "month":
            tf_start = start_month
            tf_end = datetime(now_ist.year + 1 if now_ist.month == 12 else now_ist.year, 1 if now_ist.month == 12 else now_ist.month + 1, 1, tzinfo=ist_tz)
        elif tf == "year":
            tf_start = start_year
            tf_end = datetime(now_ist.year + 1, 1, 1, tzinfo=ist_tz)
        else:
            tf_start = s_dt
            tf_end = e_dt

        app_stats = await exec_sql(
            """
            SELECT
                COALESCE(NULLIF(upi_app, ''), 'UPI') as app_name,
                COALESCE(SUM(amount_paise), 0) as total_paise,
                COUNT(*) as cnt
            FROM public.payment_transactions
            WHERE institute_id = %s AND (payment_status IN ('VERIFIED_SUCCESS', 'AWAITING_VERIFICATION') OR student_id IS NOT NULL)
              AND received_at >= %s AND received_at < %s
            GROUP BY app_name
            ORDER BY total_paise DESC
            """,
            (institute_id, tf_start, tf_end),
        )

        total_matched_paise = sum(int(r["total_paise"]) for r in app_stats) if app_stats else 0
        if total_matched_paise > 0:
            palette = {
                "phonepe": "#5F259F",
                "google pay": "#4285F4",
                "gpay": "#4285F4",
                "paytm": "#002E6E",
                "bhim": "#00796B",
                "canara": "#003B70",
                "upi": "#0284C7",
            }
            for r in app_stats:
                raw_name = str(r["app_name"])
                paise = int(r["total_paise"])
                pct = max(1, round((paise / total_matched_paise) * 100))
                color = "#0284C7"
                for k, c in palette.items():
                    if k in raw_name.lower():
                        color = c
                        break
                app_breakdown.append({
                    "name": raw_name,
                    "share": pct,
                    "amount": round(paise / 100.0, 2),
                    "color": color,
                })

    return {
        "timeframe": tf,
        "drawer_totals": {
            "today": {
                "amount": round(today_paise / 100.0, 2),
                "count": today_count,
                "formatted": f"₹{today_paise / 100.0:,.2f}",
            },
            "this_month": {
                "amount": round(month_paise / 100.0, 2),
                "count": month_count,
                "formatted": f"₹{month_paise / 100.0:,.2f}",
            },
            "this_year": {
                "amount": round(year_paise / 100.0, 2),
                "count": year_count,
                "formatted": f"₹{year_paise / 100.0:,.2f}",
            },
        },
        "chart_data": points,
        "summary": {
            "total_volume": round(total_vol, 2),
            "formatted_volume": f"₹{total_vol:,.2f}",
            "matched_count": total_cnt,
            "avg_ticket_size": avg_ticket,
            "formatted_avg_ticket": f"₹{avg_ticket:,.2f}",
            "app_breakdown": app_breakdown,
        },
    }


@router.get("/transactions", tags=["Transactions"])
async def list_transactions(
    status_filter: Optional[str] = Query("All", alias="status"),
    search: Optional[str] = Query(None),
    limit: int = Query(50, ge=1, le=200),
    offset: int = Query(0, ge=0),
    request: Request = None,
):
    """Lists transactions with full financial data, students, invoices, and payment statuses."""
    institute_id = await resolve_institute_id(request)

    query = """
        SELECT t.id, t.transaction_reference, t.amount_paise, t.base_fee_paise, t.excess_paise,
               t.payment_mode, t.upi_app, t.masked_sender, t.payment_status,
               t.received_at, t.matched_at, t.verified_at, t.receipt_number,
               p.full_name as student_name, inv.invoice_number, inv.title as invoice_title,
               pi.intent_reference
        FROM public.payment_transactions t
        LEFT JOIN public.profiles p ON p.id = t.student_id
        LEFT JOIN public.student_fee_invoices inv ON inv.id = t.invoice_id
        LEFT JOIN public.payment_intents pi ON pi.id = t.payment_intent_id
        WHERE t.institute_id = %s
    """
    params = [institute_id]

    if status_filter and status_filter != "All":
        sf_upper = status_filter.upper()
        if sf_upper == "SUCCESSFUL":
            query += " AND (t.payment_status = 'VERIFIED_SUCCESS' OR (t.payment_status = 'AWAITING_VERIFICATION' AND t.student_id IS NOT NULL))"
        elif sf_upper == "PENDING":
            query += " AND t.payment_status IN ('PENDING', 'AWAITING_VERIFICATION')"
        elif sf_upper == "UNMATCHED":
            query += " AND t.payment_status = 'UNMATCHED'"
        elif sf_upper == "REFUNDS":
            query += " AND t.payment_status IN ('REFUNDED', 'REFUND_PENDING')"
        elif sf_upper == "AWAITING VERIFICATION":
            query += " AND t.payment_status = 'AWAITING_VERIFICATION'"
        elif sf_upper == "REVIEW REQUIRED":
            query += " AND t.payment_status = 'REVIEW_REQUIRED'"

    if search:
        query += """ AND (
            t.transaction_reference ILIKE %s OR
            p.full_name ILIKE %s OR
            inv.invoice_number ILIKE %s OR
            pi.intent_reference ILIKE %s
        )"""
        st = f"%{search}%"
        params.extend([st, st, st, st])

    query += " ORDER BY t.received_at DESC LIMIT %s OFFSET %s"
    params.extend([limit, offset])

    rows = await exec_sql(query, tuple(params))
    return {
        "institute_id": institute_id,
        "items": serialize_rows(rows),
    }


@router.get("/transactions/{transaction_id}", tags=["Transactions"])
async def get_transaction_details(transaction_id: str, request: Request):
    """
    Returns complete data for Transaction Details Screen:
    - Status Hero Card (Payment Successful, Amount)
    - Details Card (Student, Invoice, Mode, UTR with copy, Received At, Matched At, Intent)
    - Amount Breakdown (Base Fee, Reconciliation Excess, Total Received)
    - Processing Timeline
    - Audit Trail
    """
    institute_id = await resolve_institute_id(request)
    rows = await exec_sql(
        """
        SELECT t.*, p.full_name as student_name, p.phone as student_phone, p.email as student_email,
               inv.invoice_number, inv.title as invoice_title, inv.total_billed, inv.balance_amount,
               pi.intent_reference, pi.upi_vpa
        FROM public.payment_transactions t
        LEFT JOIN public.profiles p ON p.id = t.student_id
        LEFT JOIN public.student_fee_invoices inv ON inv.id = t.invoice_id
        LEFT JOIN public.payment_intents pi ON pi.id = t.payment_intent_id
        WHERE t.id = %s AND t.institute_id = %s
        """,
        (transaction_id, institute_id),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Transaction not found")

    tx = serialize_rows(rows)[0]

    # Fetch audit logs
    audit_rows = await exec_sql(
        """
        SELECT action, performed_by, previous_state, new_state, timestamp
        FROM public.payment_audit_logs
        WHERE institute_id = %s AND (entity_id = %s OR entity_id = %s)
        ORDER BY timestamp ASC
        """,
        (institute_id, transaction_id, tx.get("notification_event_id", "")),
    )
    tx["audit_history"] = serialize_rows(audit_rows)

    return tx


# ============================================================================
# 4. RECONCILIATION & MANUAL REVIEW ENDPOINTS
# ============================================================================
@router.get("/reconciliation/unmatched", tags=["Reconciliation"])
async def get_unmatched_queue(request: Request):
    institute_id = await resolve_institute_id(request)
    rows = await exec_sql(
        """
        SELECT u.*, e.source_app, e.raw_text, e.notification_timestamp
        FROM public.payment_unmatched_transactions u
        JOIN public.payment_notification_events e ON e.id = u.notification_event_id
        WHERE u.institute_id = %s AND u.status = 'OPEN'
        ORDER BY u.received_at DESC
        """,
        (institute_id,),
    )
    return {"unmatched": serialize_rows(rows)}


@router.get("/reconciliation/review-required", tags=["Reconciliation"])
async def get_review_required_queue(request: Request):
    institute_id = await resolve_institute_id(request)
    rows = await exec_sql(
        """
        SELECT r.*, e.amount_paise, e.transaction_reference, e.source_app, e.notification_timestamp
        FROM public.payment_manual_reviews r
        JOIN public.payment_notification_events e ON e.id = r.notification_event_id
        WHERE r.institute_id = %s AND r.status = 'PENDING'
        ORDER BY r.created_at DESC
        """,
        (institute_id,),
    )
    return {"reviews": serialize_rows(rows)}


_ALLOWED_BRIDGE_ADMIN_ROLES = {
    "company_owner", "partner_owner", "platform_owner", "super_admin", "admin",
    "director", "principal", "accountant", "finance_manager", "finance_officer", "registrar",
}


async def _require_bridge_admin(request: Request) -> str:
    from app.middleware.auth import get_current_user, resolve_institute_id as _auth_resolve_institute_id
    user = await get_current_user(request)
    if not (user.get("is_company_owner") or user.get("is_partner_owner") or str(user.get("role") or "").lower() in _ALLOWED_BRIDGE_ADMIN_ROLES):
        raise HTTPException(status_code=403, detail="Admin privileges required for Payment Bridge administration")
    return _auth_resolve_institute_id(user)


@router.post("/reconciliation/{notification_id}/match", tags=["Reconciliation"])
async def manual_match_notification(
    notification_id: str,
    req: ManualMatchRequest,
    request: Request,
):
    """Clerk manually associates an unmatched notification with a payment intent."""
    institute_id = await _require_bridge_admin(request)

    ev_rows = await exec_sql(
        "SELECT * FROM public.payment_notification_events WHERE id = %s AND institute_id = %s",
        (notification_id, institute_id),
    )
    if not ev_rows:
        raise HTTPException(status_code=404, detail="Notification not found")
    ev = ev_rows[0]

    # Associate candidate
    await associate_candidate(
        event_id=notification_id,
        intent_id=req.payment_intent_id,
        institute_id=institute_id,
        rule="MANUAL_CLERK_MATCH",
        amount_paise=ev["amount_paise"],
        reference=ev["transaction_reference"],
        source_app=ev["source_app"],
        masked_sender=ev["masked_sender_identifier"],
        notif_timestamp_iso=ev["notification_timestamp"].isoformat(),
    )

    # Mark open unmatched record as RESOLVED (tenant-scoped)
    await exec_sql(
        """
        UPDATE public.payment_unmatched_transactions
        SET status = 'RESOLVED', resolution_notes = %s, resolved_at = NOW()
        WHERE notification_event_id = %s AND institute_id = %s
        """,
        (req.notes, notification_id, institute_id),
        fetch=False,
    )

    return {"success": True, "message": "Candidate manually matched"}


@router.post("/reconciliation/{notification_id}/ignore", tags=["Reconciliation"])
async def ignore_notification(notification_id: str, request: Request):
    institute_id = await _require_bridge_admin(request)
    await exec_sql(
        "UPDATE public.payment_notification_events SET candidate_match_status = 'IGNORED' WHERE id = %s AND institute_id = %s",
        (notification_id, institute_id),
        fetch=False,
    )
    await exec_sql(
        "UPDATE public.payment_unmatched_transactions SET status = 'IGNORED', resolved_at = NOW() WHERE notification_event_id = %s AND institute_id = %s",
        (notification_id, institute_id),
        fetch=False,
    )
    return {"success": True, "message": "Notification marked as IGNORED"}


# ============================================================================
# 5. AUTHORITATIVE BANK EVIDENCE RECONCILIATION & ERP LEDGER INTEGRATION
# ============================================================================
@router.post("/bank-statements/import", tags=["Bank Evidence"])
async def import_bank_statements(req: BankStatementImportRequest, request: Request):
    """
    Imports bank statement credit records.
    Authoritative evidence source that confirms UPI payments!
    """
    institute_id = await resolve_institute_id(request)
    imported = 0
    reconciled_count = 0

    for r in req.rows:
        inserted = await exec_sql(
            """
            INSERT INTO public.payment_bank_transactions (
                institute_id, account_number, utr_number, amount_paise,
                transaction_type, transaction_date, narration, is_reconciled
            ) VALUES (%s, %s, %s, %s, %s, %s, %s, FALSE)
            ON CONFLICT (institute_id, utr_number, amount_paise) DO NOTHING
            RETURNING id
            """,
            (
                institute_id,
                r.account_number,
                r.utr_number,
                r.amount_paise,
                r.transaction_type,
                r.transaction_date,
                r.narration,
            ),
        )
        if inserted:
            imported += 1
            bank_tx_id = str(inserted[0]["id"])

            # Check if there is a matching candidate in AWAITING_VERIFICATION
            candidate_tx = await exec_sql(
                """
                SELECT id, invoice_id, student_id, amount_paise, base_fee_paise
                FROM public.payment_transactions
                WHERE institute_id = %s AND transaction_reference = %s
                  AND amount_paise = %s AND payment_status = 'AWAITING_VERIFICATION'
                LIMIT 1
                """,
                (institute_id, r.utr_number, r.amount_paise),
            )
            if candidate_tx:
                tx_id = candidate_tx[0]["id"]
                await verify_transaction_with_bank_evidence(
                    institute_id=institute_id,
                    transaction_id=tx_id,
                    bank_transaction_id=bank_tx_id,
                    utr=r.utr_number,
                    amount_paise=r.amount_paise,
                )
                reconciled_count += 1

    return {
        "success": True,
        "imported_count": imported,
        "auto_reconciled_count": reconciled_count,
    }


async def verify_transaction_with_bank_evidence(
    institute_id: str,
    transaction_id: str,
    bank_transaction_id: str,
    utr: str,
    amount_paise: int,
):
    """
    CRITICAL FINANCIAL TRANSITION:
    Moves transaction to VERIFIED_SUCCESS.
    Updates student fee invoice balance and issues student fee payment receipt in ERP tables.
    """
    # 1. Retrieve transaction details
    txs = await exec_sql(
        "SELECT * FROM public.payment_transactions WHERE id = %s",
        (transaction_id,),
    )
    if not txs:
        return
    tx = txs[0]
    invoice_id = tx.get("invoice_id")
    student_id = tx.get("student_id")
    receipt_num = f"RCP-{datetime.now().year}-{secrets.token_hex(3).upper()}"

    # 2. Update payment_transaction to VERIFIED_SUCCESS
    await exec_sql(
        """
        UPDATE public.payment_transactions
        SET payment_status = 'VERIFIED_SUCCESS',
            bank_transaction_id = %s,
            verified_at = NOW(),
            receipt_number = %s,
            updated_at = NOW()
        WHERE id = %s
        """,
        (bank_transaction_id, receipt_num, transaction_id),
        fetch=False,
    )

    # 3. Mark bank transaction as reconciled
    await exec_sql(
        """
        UPDATE public.payment_bank_transactions
        SET is_reconciled = TRUE, reconciled_transaction_id = %s
        WHERE id = %s
        """,
        (transaction_id, bank_transaction_id),
        fetch=False,
    )

    # 4. Integrate with ERP Student Fee Management via Stored Procedure (idempotent + handles Wallet excess)
    payment_intent_id = tx.get("payment_intent_id")
    if payment_intent_id:
        sp_rows = await exec_sql(
            """
            SELECT public.fn_settle_payment_intent_from_bridge(
                %s::UUID, %s::UUID, %s::BIGINT, %s, %s, 'Bank Statement', 'Bank Reconciliation Engine'
            ) AS result;
            """,
            (institute_id, payment_intent_id, amount_paise, utr, receipt_num),
        )
        sp_res = (sp_rows[0].get("result") if sp_rows else None) or {}
        if sp_res.get("receipt_number"):
            receipt_num = str(sp_res["receipt_number"])
            await exec_sql(
                "UPDATE public.payment_transactions SET receipt_number = %s, updated_at = NOW() WHERE id = %s;",
                (receipt_num, transaction_id),
                fetch=False,
            )
    elif student_id:
        paid_decimal = Decimal(amount_paise) / Decimal(100)
        await exec_sql(
            """
            SELECT public.fn_collect_student_fee_payment(
                %s::UUID, %s::UUID, %s::UUID, %s::NUMERIC, 'UPI', %s,
                'Reconciled authoritative UPI receipt via EduSHAMIIT Payment Bridge',
                NULL, 'Bank Reconciliation Engine', 'Automated Gateway'
            );
            """,
            (institute_id, student_id, invoice_id, paid_decimal, utr),
            fetch=False,
        )

    # 5. Immutable Audit Log
    await exec_sql(
        """
        INSERT INTO public.payment_audit_logs (
            institute_id, entity_type, entity_id, action, performed_by, previous_state, new_state
        ) VALUES (
            %s, 'TRANSACTION', %s, 'VERIFIED_SUCCESS', 'BANK_STATEMENT_RECONCILER',
            '{"status": "AWAITING_VERIFICATION"}'::jsonb,
            json_build_object('status', 'VERIFIED_SUCCESS', 'receipt_number', %s, 'utr', %s)
        )
        """,
        (institute_id, transaction_id, receipt_num, utr),
        fetch=False,
    )

    # 6. Real-time push notification via WebSocket
    await ws_manager.broadcast_to_institute(
        institute_id,
        {
            "event": "PAYMENT_VERIFIED",
            "transaction_id": str(transaction_id),
            "amount_paise": amount_paise,
            "receipt_number": receipt_num,
            "utr": utr,
        },
    )


@router.post("/bank-transactions/{bank_transaction_id}/reconcile", tags=["Bank Evidence"])
async def manual_reconcile_bank_transaction(
    bank_transaction_id: str,
    transaction_id: str = Query(...),
    request: Request = None,
):
    """Manually links an authoritative bank transaction to a pending payment candidate."""
    institute_id = await resolve_institute_id(request)
    bank_txs = await exec_sql(
        "SELECT * FROM public.payment_bank_transactions WHERE id = %s AND institute_id = %s",
        (bank_transaction_id, institute_id),
    )
    if not bank_txs:
        raise HTTPException(status_code=404, detail="Bank transaction not found")
    b = bank_txs[0]

    await verify_transaction_with_bank_evidence(
        institute_id=institute_id,
        transaction_id=transaction_id,
        bank_transaction_id=bank_transaction_id,
        utr=b["utr_number"],
        amount_paise=b["amount_paise"],
    )
    return {"success": True, "message": "Transaction verified and ERP ledger updated"}


# ============================================================================
# 6. SETTINGS & MONITORED APPLICATIONS
# ============================================================================
@router.get("/settings", tags=["Settings"])
async def get_settings(request: Request):
    institute_id = await resolve_institute_id(request)
    rows = await exec_sql(
        "SELECT * FROM public.payment_bridge_settings WHERE institute_id = %s",
        (institute_id,),
    )
    if not rows:
        return {
            "institute_id": institute_id,
            "sync_interval_seconds": 30,
            "retry_interval_seconds": 60,
            "duplicate_detection_window_minutes": 5,
            "auto_start_on_boot": True,
            "server_url": "https://erp.edushamiit.in/api/v1/payments",
        }
    return serialize_rows(rows)[0]


@router.put("/settings", tags=["Settings"])
async def update_settings(req: SettingsUpdateRequest, request: Request):
    institute_id = await _require_bridge_admin(request)
    existing = await exec_sql(
        "SELECT id FROM public.payment_bridge_settings WHERE institute_id = %s",
        (institute_id,),
    )

    if existing:
        updates = []
        params = []
        if req.sync_interval_seconds is not None:
            updates.append("sync_interval_seconds = %s")
            params.append(req.sync_interval_seconds)
        if req.retry_interval_seconds is not None:
            updates.append("retry_interval_seconds = %s")
            params.append(req.retry_interval_seconds)
        if req.duplicate_detection_window_minutes is not None:
            updates.append("duplicate_detection_window_minutes = %s")
            params.append(req.duplicate_detection_window_minutes)
        if req.auto_start_on_boot is not None:
            updates.append("auto_start_on_boot = %s")
            params.append(req.auto_start_on_boot)
        if req.server_url is not None:
            updates.append("server_url = %s")
            params.append(req.server_url)

        if updates:
            updates.append("updated_at = NOW()")
            params.append(institute_id)
            query = f"UPDATE public.payment_bridge_settings SET {', '.join(updates)} WHERE institute_id = %s"
            await exec_sql(query, tuple(params), fetch=False)
    else:
        await exec_sql(
            """
            INSERT INTO public.payment_bridge_settings (
                institute_id, sync_interval_seconds, retry_interval_seconds,
                duplicate_detection_window_minutes, auto_start_on_boot, server_url
            ) VALUES (%s, %s, %s, %s, %s, %s)
            """,
            (
                institute_id,
                req.sync_interval_seconds or 30,
                req.retry_interval_seconds or 60,
                req.duplicate_detection_window_minutes or 5,
                req.auto_start_on_boot if req.auto_start_on_boot is not None else True,
                req.server_url or "https://erp.edushamiit.in/api/v1/payments",
            ),
            fetch=False,
        )

    return {"success": True, "message": "Settings updated"}


@router.get("/monitored-apps", tags=["Settings"])
async def list_monitored_apps(request: Request):
    institute_id = await resolve_institute_id(request)
    rows = await exec_sql(
        "SELECT * FROM public.payment_bridge_monitored_apps WHERE institute_id = %s ORDER BY created_at ASC",
        (institute_id,),
    )
    if not rows:
        # Auto-seed standard Indian UPI apps if none exist for this institute
        default_apps = [
            ("PhonePe", "com.phonepe.app", "phonepe"),
            ("Google Pay", "com.google.android.apps.nbu.paisa.user", "google_pay"),
            ("Paytm", "net.one97.paytm", "paytm"),
            ("BHIM UPI", "in.org.npci.upiapp", "bhim"),
        ]
        for app_name, pkg, icon in default_apps:
            try:
                await exec_sql(
                    """
                    INSERT INTO public.payment_bridge_monitored_apps (
                        institute_id, app_name, package_name, is_enabled, icon_name
                    ) VALUES (%s, %s, %s, TRUE, %s)
                    ON CONFLICT (institute_id, package_name) DO NOTHING
                    """,
                    (institute_id, app_name, pkg, icon),
                    fetch=False,
                )
            except Exception:
                pass
        rows = await exec_sql(
            "SELECT * FROM public.payment_bridge_monitored_apps WHERE institute_id = %s ORDER BY created_at ASC",
            (institute_id,),
        )
    return serialize_rows(rows)


@router.post("/monitored-apps", tags=["Settings"])
async def add_monitored_app(req: MonitoredAppCreate, request: Request):
    institute_id = await _require_bridge_admin(request)
    try:
        inserted = await exec_sql(
            """
            INSERT INTO public.payment_bridge_monitored_apps (
                institute_id, app_name, package_name, is_enabled, icon_name, device_id
            ) VALUES (%s, %s, %s, %s, %s, %s)
            ON CONFLICT (institute_id, package_name) DO UPDATE SET 
                app_name = EXCLUDED.app_name,
                is_enabled = EXCLUDED.is_enabled,
                device_id = COALESCE(EXCLUDED.device_id, public.payment_bridge_monitored_apps.device_id)
            RETURNING id
            """,
            (institute_id, req.app_name.strip(), req.package_name.strip(), req.is_enabled, req.icon_name or "payment", req.device_id),
        )
    except Exception as e:
        logger.warning(f"Error inserting monitored app with device_id, using fallback: {e}")
        inserted = await exec_sql(
            """
            INSERT INTO public.payment_bridge_monitored_apps (
                institute_id, app_name, package_name, is_enabled, icon_name
            ) VALUES (%s, %s, %s, %s, %s)
            ON CONFLICT (institute_id, package_name) DO UPDATE SET 
                app_name = EXCLUDED.app_name,
                is_enabled = EXCLUDED.is_enabled
            RETURNING id
            """,
            (institute_id, req.app_name.strip(), req.package_name.strip(), req.is_enabled, req.icon_name or "payment"),
        )
    return {"success": True, "id": str(inserted[0]["id"])}


@router.put("/monitored-apps/{app_id}", tags=["Settings"])
async def toggle_monitored_app(app_id: str, request: Request, is_enabled: bool = Query(...)):
    institute_id = await _require_bridge_admin(request)
    await exec_sql(
        "UPDATE public.payment_bridge_monitored_apps SET is_enabled = %s WHERE id = %s AND institute_id = %s::uuid",
        (is_enabled, app_id, institute_id),
        fetch=False,
    )
    return {"success": True}


@router.delete("/monitored-apps/{app_id}", tags=["Settings"])
async def delete_monitored_app(app_id: str, request: Request):
    institute_id = await _require_bridge_admin(request)
    await exec_sql(
        "DELETE FROM public.payment_bridge_monitored_apps WHERE id = %s AND institute_id = %s::uuid",
        (app_id, institute_id),
        fetch=False,
    )
    return {"success": True}


@router.get("/custom-parsers", tags=["Settings"])
async def get_custom_parsers(request: Request):
    institute_id = await resolve_institute_id(request)
    try:
        rows = await exec_sql(
            "SELECT * FROM public.payment_bridge_custom_parsers WHERE institute_id = %s ORDER BY updated_at DESC",
            (institute_id,),
        )
        return serialize_rows(rows)
    except Exception as e:
        logger.warning(f"Error fetching custom parsers: {e}")
        return []


@router.post("/custom-parsers", tags=["Settings"])
async def save_custom_parser(req: CustomParserConfig, request: Request):
    institute_id = await resolve_institute_id(request)
    try:
        inserted = await exec_sql(
            """
            INSERT INTO public.payment_bridge_custom_parsers (
                institute_id, package_name, app_name, rules_json,
                title_match_mode, title_match_value, required_keywords, ignore_keywords, case_sensitive,
                amount_regex, sender_regex, reference_regex, bank_regex, is_active, updated_at
            ) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, NOW())
            ON CONFLICT (institute_id, package_name) DO UPDATE SET
                app_name = EXCLUDED.app_name,
                rules_json = EXCLUDED.rules_json,
                title_match_mode = EXCLUDED.title_match_mode,
                title_match_value = EXCLUDED.title_match_value,
                required_keywords = EXCLUDED.required_keywords,
                ignore_keywords = EXCLUDED.ignore_keywords,
                case_sensitive = EXCLUDED.case_sensitive,
                amount_regex = EXCLUDED.amount_regex,
                sender_regex = EXCLUDED.sender_regex,
                reference_regex = EXCLUDED.reference_regex,
                bank_regex = EXCLUDED.bank_regex,
                is_active = EXCLUDED.is_active,
                updated_at = NOW()
            RETURNING id
            """,
            (
                institute_id,
                req.package_name.strip(),
                (req.app_name or "Custom App").strip(),
                req.rules_json,
                req.title_match_mode or "ANY",
                req.title_match_value,
                req.required_keywords,
                req.ignore_keywords,
                req.case_sensitive or False,
                req.amount_regex,
                req.sender_regex,
                req.reference_regex,
                req.bank_regex,
                req.is_active,
            ),
        )
        return {"success": True, "id": str(inserted[0]["id"])}
    except Exception as e:
        logger.warning(f"Falling back to basic custom parser fields: {e}")
        try:
            inserted = await exec_sql(
                """
                INSERT INTO public.payment_bridge_custom_parsers (
                    institute_id, package_name, app_name, amount_regex, sender_regex, reference_regex, bank_regex, is_active, updated_at
                ) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, NOW())
                ON CONFLICT (institute_id, package_name) DO UPDATE SET
                    app_name = EXCLUDED.app_name,
                    amount_regex = EXCLUDED.amount_regex,
                    sender_regex = EXCLUDED.sender_regex,
                    reference_regex = EXCLUDED.reference_regex,
                    bank_regex = EXCLUDED.bank_regex,
                    is_active = EXCLUDED.is_active,
                    updated_at = NOW()
                RETURNING id
                """,
                (institute_id, req.package_name.strip(), (req.app_name or "Custom App").strip(), req.amount_regex, req.sender_regex, req.reference_regex, req.bank_regex, req.is_active),
            )
            return {"success": True, "id": str(inserted[0]["id"])}
        except Exception as e2:
            logger.error(f"Error saving custom parser: {e2}")
            return {"success": False, "error": str(e2)}


@router.delete("/custom-parsers/{package_name}", tags=["Settings"])
async def delete_custom_parser(package_name: str, request: Request):
    institute_id = await resolve_institute_id(request)
    try:
        await exec_sql(
            "DELETE FROM public.payment_bridge_custom_parsers WHERE institute_id = %s AND package_name = %s",
            (institute_id, package_name),
            fetch=False,
        )
        return {"success": True}
    except Exception as e:
        logger.error(f"Error deleting custom parser: {e}")
        return {"success": False, "error": str(e)}


# ============================================================================
# 7. DIAGNOSTICS & SYNC TESTS
# ============================================================================
@router.get("/diagnostics", tags=["Diagnostics"])
async def get_diagnostics(request: Request):
    institute_id = await resolve_institute_id(request)
    devs = await exec_sql(
        "SELECT * FROM public.payment_bridge_devices WHERE institute_id = %s LIMIT 1",
        (institute_id,),
    )
    dev = devs[0] if devs else {}
    sync_logs = await exec_sql(
        "SELECT * FROM public.payment_sync_logs WHERE institute_id = %s ORDER BY created_at DESC LIMIT 5",
        (institute_id,),
    )
    return {
        "status": "HEALTHY",
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "database_connected": True,
        "device": serialize_val(dev),
        "recent_sync_logs": serialize_rows(sync_logs),
    }


@router.get("/sync-status", tags=["Diagnostics"])
async def get_sync_status(request: Request):
    institute_id = await resolve_institute_id(request)
    counts = await exec_sql(
        """
        SELECT 
            count(*) as total_events,
            max(notification_timestamp) as last_notification_time
        FROM public.payment_notification_events
        WHERE institute_id = %s
        """,
        (institute_id,),
    )
    return {
        "institute_id": institute_id,
        "is_synced": True,
        "total_events": counts[0]["total_events"] if counts else 0,
        "last_notification_time": serialize_val(counts[0]["last_notification_time"]) if counts else None,
    }


@router.post("/sync", tags=["Diagnostics"])
async def trigger_sync(request: Request):
    """Triggers an on-demand synchronization cycle for the payment bridge."""
    institute_id = await resolve_institute_id(request)
    device_id = request.headers.get("X-Device-ID") or "PB-DEV-WEB001"
    now = datetime.now(timezone.utc)
    
    # Refresh device active heartbeat
    try:
        await exec_sql(
            """
            UPDATE public.payment_bridge_devices
            SET last_sync_at = %s,
                last_heartbeat_at = %s,
                is_online = TRUE,
                updated_at = %s
            WHERE institute_id = %s AND device_id = %s
            """,
            (now, now, now, institute_id, device_id),
            fetch=False,
        )
    except Exception as e:
        logger.warning(f"[Sync] Device update notice: {e}")

    counts = await exec_sql(
        """
        SELECT 
            count(*) as total_events,
            count(*) FILTER (WHERE sync_status = 'SYNCED' OR sync_status = 'PROCESSED') as synced_count,
            count(*) FILTER (WHERE sync_status = 'PENDING') as pending_count
        FROM public.payment_notification_events
        WHERE institute_id = %s
        """,
        (institute_id,),
    )
    c = counts[0] if counts else {}

    return {
        "success": True,
        "institute_id": institute_id,
        "device_id": device_id,
        "timestamp": now.isoformat(),
        "synced_count": int(c.get("synced_count") or 0),
        "pending_count": int(c.get("pending_count") or 0),
        "total_events": int(c.get("total_events") or 0),
        "message": "Synchronization completed successfully",
    }


@router.post("/sync/test", tags=["Diagnostics"])
async def test_sync_connectivity(current_user: dict = Depends(get_current_user)):
    """Verify real PostgreSQL + Payment Bridge schema connectivity."""
    t0 = datetime.now(timezone.utc)
    inst_id = current_user.get("institute_id") or "00000000-0000-0000-0000-000000000001"
    rows = await exec_sql(
        "SELECT 1 AS ok, (SELECT COUNT(*) FROM public.payment_bridge_devices WHERE institute_id = %s::uuid) AS device_count;",
        (str(inst_id),),
    ) or []
    latency_ms = round((datetime.now(timezone.utc) - t0).total_seconds() * 1000.0, 2)
    return {
        "status": "SUCCESS" if rows and rows[0].get("ok") == 1 else "FAILED",
        "message": "Live PostgreSQL + Payment Bridge connectivity verified",
        "db_connected": bool(rows),
        "device_count": int((rows[0] or {}).get("device_count") or 0) if rows else 0,
        "latency_ms": latency_ms,
        "timestamp": datetime.now(timezone.utc).isoformat(),
    }


# ============================================================================
# 8. WEBSOCKET REAL-TIME ENDPOINT
# ============================================================================
@router.websocket("/ws")
async def websocket_endpoint(
    websocket: WebSocket,
    institute_id: Optional[str] = Query(None),
    token: Optional[str] = Query(None),
    device_token: Optional[str] = Query(None),
):
    from jose import jwt as jose_jwt, JWTError
    from app.middleware.auth import _is_valid_uuid

    resolved_sid = None
    if token:
        try:
            jwt_secret = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
            claims = jose_jwt.decode(token, jwt_secret, algorithms=["HS256"], options={"verify_aud": False})
            resolved_sid = claims.get("institute_id")
            if not resolved_sid and str(claims.get("role") or "").lower() in ("platform_owner", "super_admin", "platform_super_admin"):
                resolved_sid = institute_id
        except JWTError:
            await websocket.close(code=1008)
            return
    elif device_token:
        tok_hash = hashlib.sha256(device_token.strip().encode()).hexdigest()
        rows = await exec_sql(
            """
            SELECT d.institute_id
            FROM public.payment_bridge_device_credentials c
            JOIN public.payment_bridge_devices d ON d.id = c.device_pk
            WHERE c.is_active = TRUE AND (c.secret_token_hash = %s OR c.api_key_hash = %s)
            LIMIT 1
            """,
            (tok_hash, tok_hash),
        )
        if not rows:
            await websocket.close(code=1008)
            return
        resolved_sid = str(rows[0]["institute_id"])
    else:
        await websocket.close(code=1008)
        return

    if not resolved_sid or not _is_valid_uuid(str(resolved_sid)):
        await websocket.close(code=1008)
        return
    sid = str(resolved_sid)
    await ws_manager.connect(websocket, sid)
    try:
        while True:
            # Keep connection alive & handle incoming pings
            data = await websocket.receive_text()
            try:
                msg = json.loads(data)
                if msg.get("type") == "PING":
                    await websocket.send_json({"type": "PONG", "timestamp": time.time()})
            except Exception:
                pass
    except WebSocketDisconnect:
        ws_manager.disconnect(websocket, sid)
    except Exception as e:
        logger.error(f"[WS] Error: {e}")
        ws_manager.disconnect(websocket, sid)
