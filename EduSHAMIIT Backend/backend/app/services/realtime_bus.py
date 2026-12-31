"""
Unified Multi-Worker Real-Time Event Bus (Redis Pub/Sub + Multiplexed WebSocket).
Replaces per-screen HTTP polling (notifications inbox, messaging, recruitment,
infra stats, and cache invalidations) with push deltas across all API workers.
"""
from __future__ import annotations

import asyncio
import json
import logging
import os
import time
import uuid
from typing import Any, Dict, Iterable, List, Optional, Set

import redis.asyncio as aioredis
from fastapi import HTTPException, WebSocket, WebSocketDisconnect

logger = logging.getLogger(__name__)

_WORKER_ID = uuid.uuid4().hex[:12]
_CHANNEL_NAME = os.getenv("REALTIME_BUS_CHANNEL", "edushamiit:realtime_events_v1")


def _build_pubsub_redis() -> aioredis.Redis:
    redis_url = os.getenv("REDIS_URL", "redis://127.0.0.1:6379")
    if "localhost" in redis_url:
        redis_url = redis_url.replace("localhost", "127.0.0.1")
    ssl_params = {"ssl_cert_reqs": None} if redis_url.startswith("rediss://") else {}
    redis_pass = os.getenv("REDIS_PASSWORD", "")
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


class _RtClient:
    __slots__ = ("id", "ws", "actor", "topics", "send_lock")

    def __init__(self, ws: WebSocket, actor: Dict[str, Any], topics: Set[str]):
        self.id = uuid.uuid4().hex
        self.ws = ws
        self.actor = actor
        self.topics: Set[str] = set(topics)
        self.send_lock = asyncio.Lock()


class RealtimeBusManager:
    def __init__(self) -> None:
        self._clients: Dict[str, _RtClient] = {}
        self._topic_index: Dict[str, Set[str]] = {}
        self._sub_task: Optional[asyncio.Task] = None
        self._local_cache_invalidators: List[Any] = []

    def register_cache_invalidator(self, fn) -> None:
        if fn not in self._local_cache_invalidators:
            self._local_cache_invalidators.append(fn)

    def ensure_listener(self) -> None:
        if os.environ.get("TESTING") == "1":
            return
        try:
            loop = asyncio.get_running_loop()
            if not self._sub_task or self._sub_task.done():
                self._sub_task = loop.create_task(self._redis_loop())
        except RuntimeError:
            pass

    async def stop_listener(self) -> None:
        if self._sub_task and not self._sub_task.done():
            self._sub_task.cancel()
            try:
                await self._sub_task
            except asyncio.CancelledError:
                pass
        self._sub_task = None

    def has_subscribers(self, topic: str) -> bool:
        return bool(self._topic_index.get(topic))

    def _add_topic(self, client: _RtClient, topic: str) -> None:
        t = topic.strip()
        if not t:
            return
        client.topics.add(t)
        self._topic_index.setdefault(t, set()).add(client.id)

    def _remove_topic(self, client: _RtClient, topic: str) -> None:
        t = topic.strip()
        client.topics.discard(t)
        s = self._topic_index.get(t)
        if s is not None:
            s.discard(client.id)
            if not s:
                self._topic_index.pop(t, None)

    def _unregister(self, client: _RtClient) -> None:
        for t in list(client.topics):
            self._remove_topic(client, t)
        self._clients.pop(client.id, None)

    async def _deliver_local(self, topics: List[str], message: Dict[str, Any]) -> None:
        if message.get("type") == "cache.invalidate":
            scope = message.get("payload") or {}
            for fn in list(self._local_cache_invalidators):
                try:
                    fn(scope)
                except Exception:
                    pass

        target_cids: Set[str] = set()
        for t in topics:
            target_cids.update(self._topic_index.get(t, ()))
        if not target_cids:
            return

        payload_text = json.dumps(message, default=str)
        dead: List[_RtClient] = []
        for cid in target_cids:
            client = self._clients.get(cid)
            if client is None:
                continue
            try:
                async with client.send_lock:
                    await client.ws.send_text(payload_text)
            except Exception:
                dead.append(client)
        for d in dead:
            self._unregister(d)

    async def _redis_loop(self) -> None:
        while True:
            rc = None
            pubsub = None
            try:
                rc = _build_pubsub_redis()
                pubsub = rc.pubsub(ignore_subscribe_messages=True)
                await pubsub.subscribe(_CHANNEL_NAME)
                async for item in pubsub.listen():
                    if item.get("type") != "message":
                        continue
                    raw = item.get("data")
                    if not raw:
                        continue
                    try:
                        env = json.loads(raw)
                        if env.get("_worker_id") == _WORKER_ID:
                            continue
                        topics = env.get("topics") or []
                        msg = env.get("message")
                        if isinstance(topics, list) and isinstance(msg, dict):
                            await self._deliver_local([str(t) for t in topics], msg)
                    except Exception:
                        pass
            except asyncio.CancelledError:
                break
            except Exception as exc:
                logger.debug("[RealtimeBus] Redis listener reconnecting: %s", exc)
                await asyncio.sleep(2.0)
            finally:
                try:
                    if pubsub is not None:
                        await pubsub.close()
                    if rc is not None:
                        await rc.aclose()
                except Exception:
                    pass

    async def publish_topics(
        self,
        topics: Iterable[str],
        event_type: str,
        payload: Optional[Dict[str, Any]] = None,
    ) -> None:
        clean_topics = list({str(t).strip() for t in topics if t and str(t).strip()})
        if not clean_topics:
            return
        self.ensure_listener()
        message = {
            "type": event_type,
            "topics": clean_topics,
            "payload": payload or {},
            "ts": round(time.time(), 3),
        }
        await self._deliver_local(clean_topics, message)
        if os.environ.get("TESTING") == "1":
            return
        try:
            from app.cache.redis_client import get_redis
            rc = get_redis()
            if rc is not None:
                envelope = json.dumps(
                    {
                        "_worker_id": _WORKER_ID,
                        "topics": clean_topics,
                        "message": message,
                    },
                    default=str,
                )
                await rc.publish(_CHANNEL_NAME, envelope)
        except Exception as exc:
            logger.debug("[RealtimeBus] Redis publish skipped: %s", exc)

    def _is_topic_authorized(self, actor: Dict[str, Any], topic: str) -> bool:
        t = topic.strip()
        if not t:
            return False
        mode = str(actor.get("mode") or "").lower()
        alt_ids = {str(x) for x in (actor.get("alt_ids") or [actor.get("id")]) if x}
        inst_id = str(actor.get("institute_id") or "").strip()

        if t.startswith("user:"):
            return t[5:] in alt_ids
        if t.startswith("org:"):
            suffix = t[4:]
            base = suffix.split(":", 1)[0]
            if base == "platform":
                return mode == "platform"
            return (mode == "platform" and bool(actor.get("is_root", True))) or (bool(inst_id) and base == inst_id)
        if t == "infra:stats":
            return mode == "platform"
        if t.startswith("room:") or t.startswith("chat:"):
            return True
        return False

    async def handle_ws(self, websocket: WebSocket) -> None:
        from app.api.calls import _resolve_call_actor
        try:
            actor = await _resolve_call_actor(websocket)
        except HTTPException:
            await websocket.close(code=4401, reason="Unauthorized")
            return
        except Exception:
            await websocket.close(code=4401, reason="Unauthorized")
            return

        await websocket.accept()
        self.ensure_listener()

        default_topics: Set[str] = set()
        for uid in (actor.get("alt_ids") or [actor.get("id")]):
            if uid:
                default_topics.add(f"user:{uid}")
        if actor.get("mode") == "platform":
            default_topics.add("org:platform")
            if actor.get("partner_id"):
                default_topics.add(f"partner:{actor['partner_id']}")
        elif actor.get("institute_id"):
            default_topics.add(f"org:{actor['institute_id']}")

        client = _RtClient(websocket, actor, set())
        self._clients[client.id] = client
        for t in default_topics:
            self._add_topic(client, t)

        try:
            async with client.send_lock:
                await websocket.send_json({
                    "type": "connected",
                    "topics": sorted(client.topics),
                    "ts": round(time.time(), 3),
                })

            while True:
                raw = await websocket.receive_text()
                try:
                    msg = json.loads(raw)
                except Exception:
                    continue
                if not isinstance(msg, dict):
                    continue
                mtype = str(msg.get("type") or msg.get("action") or "").strip().lower()
                if mtype == "ping":
                    async with client.send_lock:
                        await websocket.send_json({"type": "pong", "ts": round(time.time(), 3)})
                elif mtype == "subscribe":
                    req_topics = msg.get("topics") or []
                    if isinstance(req_topics, list):
                        for rt in req_topics:
                            ts = str(rt or "").strip()
                            if self._is_topic_authorized(actor, ts):
                                self._add_topic(client, ts)
                        async with client.send_lock:
                            await websocket.send_json({
                                "type": "subscribed",
                                "topics": sorted(client.topics),
                            })
                elif mtype == "unsubscribe":
                    req_topics = msg.get("topics") or []
                    if isinstance(req_topics, list):
                        for rt in req_topics:
                            self._remove_topic(client, str(rt or "").strip())
        except WebSocketDisconnect:
            pass
        except Exception:
            pass
        finally:
            self._unregister(client)


realtime_bus = RealtimeBusManager()


async def publish_user_event(
    user_ids: Iterable[str],
    event_type: str,
    payload: Optional[Dict[str, Any]] = None,
) -> None:
    topics = [f"user:{str(uid).strip()}" for uid in user_ids if uid and str(uid).strip()]
    if topics:
        await realtime_bus.publish_topics(topics, event_type, payload)


async def publish_org_event(
    org_id: Optional[str],
    event_type: str,
    payload: Optional[Dict[str, Any]] = None,
) -> None:
    target = str(org_id).strip() if org_id else "platform"
    await realtime_bus.publish_topics([f"org:{target}"], event_type, payload)


async def publish_topic_event(
    topic: str,
    event_type: str,
    payload: Optional[Dict[str, Any]] = None,
) -> None:
    if topic:
        await realtime_bus.publish_topics([topic], event_type, payload)
