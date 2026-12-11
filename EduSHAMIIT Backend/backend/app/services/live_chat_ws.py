"""
Real-Time WebSocket Hub for Live Chat & AI Support (Redis Pub/Sub Multi-Worker)
================================================================================
Supports:
- Multi-worker broadcast across all Gunicorn/Uvicorn workers via Redis Pub/Sub
- Per-conversation rooms (authorized by visitor session_token OR authenticated agent JWT)
- Institute-scoped (and super-admin wildcard '*') Admin/Agent Inbox live feed
- Typing indicators, new message broadcasts (strictly suppressing internal notes from visitors),
  handover events, and agent-joined state updates.
"""

import asyncio
import json
import logging
import os
import uuid
from typing import Dict, List, Optional
import redis.asyncio as aioredis
from fastapi import WebSocket

logger = logging.getLogger(__name__)

LOCAL_WORKER_ID = uuid.uuid4().hex[:10]
LIVE_CHAT_WS_CHANNEL = "live_chat:ws_events"


class _RoomClient:
    def __init__(
        self,
        ws: WebSocket,
        participant_type: str,
        institute_id: str,
        session_token: Optional[str] = None,
        user_id: Optional[str] = None,
    ):
        self.ws = ws
        self.participant_type = participant_type  # "VISITOR" or "AGENT"
        self.institute_id = institute_id
        self.session_token = session_token
        self.user_id = user_id


class LiveChatWsManager:
    def __init__(self):
        self.conv_rooms: Dict[str, List[_RoomClient]] = {}
        self.inbox_rooms: Dict[str, List[_RoomClient]] = {}
        self._sub_task: Optional[asyncio.Task] = None

    def ensure_redis_listener(self):
        try:
            loop = asyncio.get_running_loop()
            if not self._sub_task or self._sub_task.done():
                self._sub_task = loop.create_task(self._redis_subscribe_loop())
        except RuntimeError:
            pass

    def _build_pubsub_redis(self) -> aioredis.Redis:
        redis_url = os.getenv("REDIS_URL", "redis://127.0.0.1:6379")
        if "localhost" in redis_url:
            redis_url = redis_url.replace("localhost", "127.0.0.1")
        ssl_params = {}
        if redis_url.startswith("rediss://"):
            ssl_params["ssl_cert_reqs"] = None
        redis_pass = os.getenv("REDIS_PASSWORD", "redis_password_2026")
        if redis_pass and "@" not in redis_url:
            if redis_url.startswith("redis://"):
                redis_url = redis_url.replace("redis://", f"redis://:{redis_pass}@")
            elif redis_url.startswith("rediss://"):
                redis_url = redis_url.replace("rediss://", f"rediss://:{redis_pass}@")
        return aioredis.from_url(
            redis_url,
            decode_responses=True,
            socket_timeout=None,
            socket_connect_timeout=3.0,
            health_check_interval=30,
            **ssl_params,
        )

    async def _redis_subscribe_loop(self):
        while True:
            rc = None
            pubsub = None
            try:
                rc = self._build_pubsub_redis()
                pubsub = rc.pubsub(ignore_subscribe_messages=True)
                await pubsub.subscribe(LIVE_CHAT_WS_CHANNEL)
                async for item in pubsub.listen():
                    if item.get("type") != "message":
                        continue
                    raw = item.get("data")
                    if not raw:
                        continue
                    try:
                        msg = json.loads(raw)
                        if msg.get("_worker_id") == LOCAL_WORKER_ID:
                            continue
                        target = msg.get("target")
                        key = str(msg.get("id") or "")
                        event = msg.get("event") or {}
                        if target == "conv" and key:
                            await self._dispatch_local_conversation(
                                key, event, include_visitor=bool(msg.get("include_visitor", True))
                            )
                        elif target == "inbox" and key:
                            await self._dispatch_local_inbox(key, event)
                    except Exception as err:
                        logger.warning("Failed dispatching Redis live_chat WS event: %s", err)
            except asyncio.CancelledError:
                break
            except Exception as exc:
                logger.warning("Redis live_chat WS listener reconnecting after error: %s", exc)
                await asyncio.sleep(1)
            finally:
                try:
                    if pubsub is not None:
                        await pubsub.close()
                    if rc is not None:
                        await rc.aclose()
                except Exception:
                    pass

    async def _publish_redis(self, payload: dict):
        try:
            from app.cache.redis_client import get_redis

            rc = get_redis()
            if rc:
                await rc.publish(LIVE_CHAT_WS_CHANNEL, json.dumps(payload, default=str))
        except Exception as exc:
            logger.warning("Redis live_chat WS publish failed: %s", exc)

    async def connect_conversation(
        self,
        ws: WebSocket,
        conversation_id: str,
        participant_type: str,
        institute_id: str,
        session_token: Optional[str] = None,
        user_id: Optional[str] = None,
    ):
        await ws.accept()
        self.ensure_redis_listener()
        client = _RoomClient(ws, participant_type, institute_id, session_token=session_token, user_id=user_id)
        self.conv_rooms.setdefault(str(conversation_id), []).append(client)

    def disconnect_conversation(self, ws: WebSocket, conversation_id: str):
        key = str(conversation_id)
        conns = self.conv_rooms.get(key)
        if not conns:
            return
        self.conv_rooms[key] = [c for c in conns if c.ws is not ws]
        if not self.conv_rooms[key]:
            self.conv_rooms.pop(key, None)

    async def connect_inbox(self, ws: WebSocket, institute_id: str, user_id: str):
        await ws.accept()
        self.ensure_redis_listener()
        client = _RoomClient(ws, "AGENT", str(institute_id), user_id=user_id)
        self.inbox_rooms.setdefault(str(institute_id), []).append(client)

    def disconnect_inbox(self, ws: WebSocket, institute_id: str):
        key = str(institute_id)
        conns = self.inbox_rooms.get(key)
        if not conns:
            return
        self.inbox_rooms[key] = [c for c in conns if c.ws is not ws]
        if not self.inbox_rooms[key]:
            self.inbox_rooms.pop(key, None)

    async def _dispatch_local_conversation(self, conversation_id: str, event: dict, include_visitor: bool = True):
        conns = list(self.conv_rooms.get(str(conversation_id), []))
        for c in conns:
            if not include_visitor and c.participant_type == "VISITOR":
                continue
            try:
                await c.ws.send_json(event)
            except Exception:
                self.disconnect_conversation(c.ws, str(conversation_id))

    async def _dispatch_local_inbox(self, institute_id: str, event: dict):
        targets = list(self.inbox_rooms.get(str(institute_id), []))
        if str(institute_id) != "*":
            targets.extend(self.inbox_rooms.get("*", []))
        seen = set()
        for c in targets:
            if id(c.ws) in seen:
                continue
            seen.add(id(c.ws))
            try:
                await c.ws.send_json(event)
            except Exception:
                self.disconnect_inbox(c.ws, c.institute_id)

    async def broadcast_conversation(self, conversation_id: str, event: dict, include_visitor: bool = True):
        self.ensure_redis_listener()
        cid = str(conversation_id)
        await self._dispatch_local_conversation(cid, event, include_visitor=include_visitor)
        await self._publish_redis(
            {
                "target": "conv",
                "id": cid,
                "include_visitor": include_visitor,
                "event": event,
                "_worker_id": LOCAL_WORKER_ID,
            }
        )

    async def broadcast_inbox(self, institute_id: str, event: dict):
        self.ensure_redis_listener()
        sid = str(institute_id)
        await self._dispatch_local_inbox(sid, event)
        await self._publish_redis(
            {
                "target": "inbox",
                "id": sid,
                "event": event,
                "_worker_id": LOCAL_WORKER_ID,
            }
        )


live_chat_ws_manager = LiveChatWsManager()
