"""
Authenticated Real-Time Transport Route WebSocket Manager.
Delivers live bus GPS, trip status, stop completions, alerts, and
two-way student availability/location sharing between Driver/Admin & Student/Parent apps.
Uses JWT verification + institution/route authorization + Redis Pub/Sub multi-worker fanout.
"""
import asyncio
import json
import logging
import os
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional
from fastapi import WebSocket, WebSocketDisconnect
from jose import jwt, JWTError

from app.config import settings
from app.cache.redis_client import get_redis
from app.services.db_pool import call_sp

logger = logging.getLogger(__name__)


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def authenticate_transport_ws_jwt(websocket: WebSocket) -> Optional[Dict[str, Any]]:
    """Validate Bearer token or ?token= query parameter for Transport WS."""
    token = None
    auth_header = websocket.headers.get("authorization") or websocket.headers.get("Authorization")
    if auth_header and auth_header.startswith("Bearer "):
        token = auth_header.split(" ", 1)[1].strip()
    if not token:
        token = websocket.query_params.get("token")
    if not token:
        return None

    secrets_to_try = [s for s in [settings.SUPABASE_JWT_SECRET, settings.JWT_SECRET] if s]
    for secret in secrets_to_try:
        try:
            payload = jwt.decode(
                token,
                secret,
                algorithms=["HS256"],
                options={"verify_aud": False},
            )
            user_id = payload.get("sub") or payload.get("user_id")
            if not user_id:
                continue
            role_str = str(payload.get("role") or payload.get("user_role") or "student")
            institute_id = payload.get("institute_id")
            if role_str.lower() == "super_admin":
                institute_id = institute_id or websocket.headers.get("x-institute-id") or websocket.query_params.get("institute_id")
            if not institute_id:
                return None
            return {
                "id": str(user_id),
                "institute_id": str(institute_id),
                "role": role_str,
                "full_name": payload.get("full_name") or payload.get("name") or payload.get("email") or "User",
            }
        except JWTError:
            continue
        except Exception:
            continue
    return None


async def authorize_transport_route(route_id: str, user: Dict[str, Any]) -> bool:
    """Ensure the authenticated user has access to the requested transport route via SP."""
    try:
        valid_route = str(uuid.UUID(route_id))
        valid_institute = str(uuid.UUID(str(user.get("institute_id") or "")))
        valid_user = str(uuid.UUID(str(user.get("id") or "")))
    except Exception:
        return False

    res = await call_sp(
        "fn_authorize_transport_ws",
        "%s::UUID, %s::UUID, %s::UUID, %s::TEXT",
        (valid_route, valid_institute, valid_user, str(user.get("role") or "")),
    )
    return bool(res)


class TransportWSManager:
    """Manages real-time bidirectional route WebSocket rooms with Redis fanout."""

    def __init__(self) -> None:
        self._rooms: Dict[str, Dict[str, Dict[str, Any]]] = {}
        self._sub_tasks: Dict[str, asyncio.Task] = {}
        self._lock = asyncio.Lock()
        self._worker_id: str = str(uuid.uuid4())

    async def _ensure_redis_subscriber(self, route_id: str) -> None:
        if os.environ.get("TESTING") == "1":
            return
        async with self._lock:
            existing = self._sub_tasks.get(route_id)
            if existing and not existing.done():
                return
            rc = get_redis()
            if not rc:
                return

            async def _listen():
                channel = f"transport_route:{route_id}"
                try:
                    pubsub = rc.pubsub()
                    await pubsub.subscribe(channel)
                    while route_id in self._rooms and self._rooms[route_id]:
                        msg = await pubsub.get_message(ignore_subscribe_messages=True, timeout=0.05)
                        if msg and msg.get("type") == "message":
                            raw = msg.get("data")
                            if isinstance(raw, bytes):
                                raw = raw.decode("utf-8")
                            try:
                                event = json.loads(raw)
                                if event.pop("_origin_worker", None) == self._worker_id:
                                    continue
                                await self._local_broadcast(route_id, event)
                            except Exception:
                                pass
                        await asyncio.sleep(0.02)
                    await pubsub.close()
                except Exception as e:
                    logger.debug(f"[TransportWS] Redis listener ended for {route_id}: {e}")

            self._sub_tasks[route_id] = asyncio.create_task(_listen())

    async def _local_broadcast(self, route_id: str, event: Dict[str, Any]) -> None:
        peers = self._rooms.get(route_id)
        if not peers:
            return
        dead: List[str] = []
        for cid, entry in list(peers.items()):
            try:
                await entry["ws"].send_json(event)
            except Exception:
                dead.append(cid)
        for cid in dead:
            peers.pop(cid, None)

    async def broadcast_event(
        self,
        route_id: Optional[str],
        event_type: str,
        payload: Optional[Dict[str, Any]] = None,
    ) -> None:
        if not route_id:
            return
        rid = str(route_id)
        event = {
            "type": event_type,
            "route_id": rid,
            "timestamp": _now_iso(),
            "data": payload or {},
        }
        await self._local_broadcast(rid, event)
        if os.environ.get("TESTING") != "1":
            try:
                rc = get_redis()
                if rc:
                    pub_event = dict(event)
                    pub_event["_origin_worker"] = self._worker_id
                    await rc.publish(f"transport_route:{rid}", json.dumps(pub_event, default=str))
            except Exception as e:
                logger.debug(f"[TransportWS] Redis publish notice: {e}")

    async def handle_connection(self, websocket: WebSocket, route_id: str) -> None:
        user = authenticate_transport_ws_jwt(websocket)
        if not user:
            await websocket.close(code=4001, reason="Unauthorized")
            return

        allowed = await authorize_transport_route(route_id, user)
        if not allowed:
            await websocket.close(code=4003, reason="Forbidden")
            return

        await websocket.accept()
        conn_id = str(uuid.uuid4())
        self._rooms.setdefault(route_id, {})[conn_id] = {
            "ws": websocket,
            "user": user,
            "connected_at": _now_iso(),
        }
        await self._ensure_redis_subscriber(route_id)

        try:
            await websocket.send_json({
                "type": "connected",
                "route_id": route_id,
                "role": user.get("role"),
                "timestamp": _now_iso(),
            })
            while True:
                raw = await websocket.receive_text()
                try:
                    msg = json.loads(raw) if raw else {}
                except Exception:
                    msg = {}
                msg_type = str(msg.get("type") or "").lower()
                if msg_type == "ping":
                    await websocket.send_json({"type": "pong", "timestamp": _now_iso()})
        except WebSocketDisconnect:
            pass
        except Exception as e:
            logger.debug(f"[TransportWS] Connection closed ({route_id}): {e}")
        finally:
            room = self._rooms.get(route_id)
            if room and conn_id in room:
                room.pop(conn_id, None)
            if room is not None and len(room) == 0:
                self._rooms.pop(route_id, None)


transport_ws_manager = TransportWSManager()
