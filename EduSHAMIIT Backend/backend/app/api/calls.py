"""
EduSHAMIIT – Unified WebRTC Call Sessions & WebSocket Signaling Hub API
=======================================================================
Supports ALL portals on EduSHAMIIT with strict tenant isolation:
  1. Institute ERP Users (Admin, Staff, Teacher, Student, Parent) -> `call_sessions`
  2. Partner / Platform Users -> `platform_call_sessions` (partner_id isolated)

Provides:
  - WS   /api/ws/calls                (Real-time multi-worker WebRTC signaling via Redis Pub/Sub)
  - POST /api/calls/signal            (HTTP fallback signaling relay)
  - POST /api/calls/initiate          (Create DB session & issue STUN/TURN ICE credentials)
  - PUT  /api/calls/{session_id}/status
  - GET  /api/calls/history
  - GET  /api/calls/ice-config
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import hmac
import inspect
import json
import logging
import math
import os
import time
import uuid
from typing import Any, Dict, Iterable, List, Optional, Set, Tuple

from fastapi import APIRouter, HTTPException, Request, WebSocket, WebSocketDisconnect
from starlette.requests import HTTPConnection

from app.core.platform_security import actor_partner_scope, get_platform_user
from app.middleware.auth import get_current_user, resolve_institute_id
from app.services.db_pool import call_sp, exec_one, exec_sql
from app.services.supabase_client import get_supabase

logger = logging.getLogger(__name__)
router = APIRouter()

_LOCAL_WORKER_ID = uuid.uuid4().hex[:10]
_CALL_SIGNAL_REDIS_CHANNEL = "edushamiit:call_signal_events"


def _is_uuid(val: Optional[str]) -> bool:
    if not val:
        return False
    try:
        uuid.UUID(str(val).strip())
        return True
    except Exception:
        return False


def _generate_turn_credentials(user_id: str, request_host: str = "") -> dict:
    ice_servers: List[Dict[str, Any]] = [
        {"urls": "stun:stun.l.google.com:19302"},
        {"urls": "stun:stun1.l.google.com:19302"},
        {"urls": "stun:stun.cloudflare.com:3478"},
    ]
    coturn_secret = (os.environ.get("COTURN_SECRET") or "").strip()
    coturn_host = (os.environ.get("COTURN_HOST") or "").strip()
    coturn_port = (os.environ.get("COTURN_PORT") or "3478").strip() or "3478"
    coturn_alt_port = (os.environ.get("COTURN_ALT_PORT") or "3479").strip() or "3479"
    clean_req_host = (request_host or "").split(":")[0].strip().lower()
    if (not coturn_host or coturn_host in ("127.0.0.1", "localhost")) and clean_req_host and clean_req_host not in ("127.0.0.1", "localhost", "testserver"):
        coturn_host = clean_req_host
    if not coturn_host:
        coturn_host = "127.0.0.1"

    if coturn_secret:
        expiry = math.floor(time.time()) + 86400
        username = f"{expiry}:{user_id}"
        password = hmac.new(
            coturn_secret.encode("utf-8"),
            username.encode("utf-8"),
            hashlib.sha1,
        ).digest()
        credential = base64.b64encode(password).decode("utf-8")
        ice_servers.extend([
            {"urls": f"stun:{coturn_host}:{coturn_port}"},
            {
                "urls": [
                    f"turn:{coturn_host}:{coturn_port}?transport=udp",
                    f"turn:{coturn_host}:{coturn_port}?transport=tcp",
                    f"turn:{coturn_host}:{coturn_alt_port}?transport=tcp",
                ],
                "username": username,
                "credential": credential,
            },
        ])

    return {
        "iceServers": ice_servers,
        "iceCandidatePoolSize": 2,
    }


async def _expand_user_aliases(
    uid: str, mode: str, seed_ids: Optional[Iterable[str]] = None
) -> List[str]:
    """Resolve all linked UUID aliases (platform_users/profiles/central_identities/auth_user_id)."""
    out: List[str] = []
    seen: Set[str] = set()

    def _add(val: Any):
        s = str(val or "").strip()
        if s and _is_uuid(s) and s not in seen:
            seen.add(s)
            out.append(s)

    _add(uid)
    for sid in (seed_ids or ()):
        _add(sid)

    if _is_uuid(uid):
        try:
            row = await exec_one(
                "SELECT public.fn_resolve_call_user_aliases(%s::uuid, %s) AS aliases;",
                (uid, mode),
            )
            if row and isinstance(row.get("aliases"), (list, tuple)):
                for a in row["aliases"]:
                    _add(a)
        except Exception:
            pass
    return out


async def _resolve_call_actor(conn: HTTPConnection) -> Dict[str, Any]:
    """
    Authenticate caller from Platform/Partner JWT OR Institute ERP JWT,
    strictly respecting explicit portal mode / X-Institute-Id / token scope so
    an Institute admin/staff member whose UUID also appears in platform_users
    is never misrouted into platform mode on institute calls.
    """
    auth_header = conn.headers.get("Authorization") or ""
    bearer_token = auth_header[7:].strip() if auth_header.startswith("Bearer ") else ""
    query_token = (conn.query_params.get("token") or "").strip()
    token = bearer_token or query_token
    mode_hint = (
        conn.query_params.get("mode")
        or conn.headers.get("x-portal-mode")
        or conn.headers.get("X-Portal-Mode")
        or ""
    ).strip().lower()
    explicit_inst_hdr = (
        conn.headers.get("x-institute-id")
        or conn.headers.get("X-Institute-Id")
        or conn.headers.get("x-org-id")
        or conn.headers.get("X-Org-ID")
        or conn.query_params.get("institute_id")
        or ""
    ).strip() or None

    overrides = getattr(conn.app, "dependency_overrides", {}) or {}

    if not token:
        if mode_hint == "institute" and get_current_user in overrides:
            iuser = overrides[get_current_user]()
            if inspect.isawaitable(iuser):
                iuser = await iuser
            uid = str(iuser.get("id") or iuser.get("sub") or "")
            inst_id = iuser.get("institute_id") or explicit_inst_hdr
            if not inst_id:
                raise HTTPException(status_code=403, detail="Institute context required")
            return {
                "mode": "institute",
                "id": uid,
                "alt_ids": await _expand_user_aliases(uid, "institute"),
                "institute_id": str(inst_id),
                "name": str(iuser.get("full_name") or "EduSHAMIIT User"),
                "email": str(iuser.get("email") or ""),
            }
        if get_platform_user in overrides:
            puser = overrides[get_platform_user]()
            if inspect.isawaitable(puser):
                puser = await puser
            pid, is_root = actor_partner_scope(puser)
            uid = str(puser.get("id") or "")
            return {
                "mode": "platform",
                "id": uid,
                "alt_ids": await _expand_user_aliases(uid, "platform"),
                "partner_id": pid,
                "is_root": bool(is_root),
                "name": str(puser.get("full_name") or "Partner Staff"),
                "email": str(puser.get("email") or ""),
            }
        if get_current_user in overrides:
            iuser = overrides[get_current_user]()
            if inspect.isawaitable(iuser):
                iuser = await iuser
            uid = str(iuser.get("id") or iuser.get("sub") or "")
            inst_id = iuser.get("institute_id") or explicit_inst_hdr
            if not inst_id:
                raise HTTPException(status_code=403, detail="Institute context required")
            return {
                "mode": "institute",
                "id": uid,
                "alt_ids": await _expand_user_aliases(uid, "institute"),
                "institute_id": str(inst_id),
                "name": str(iuser.get("full_name") or "EduSHAMIIT User"),
                "email": str(iuser.get("email") or ""),
            }
        raise HTTPException(status_code=401, detail="Not authenticated")

    token_seeds: List[str] = []
    prefer_institute = mode_hint == "institute"
    if not mode_hint and explicit_inst_hdr and not prefer_institute:
        prefer_institute = True

    from app.services.master_hub_client import decode_master_or_local_jwt
    try:
        raw_payload = decode_master_or_local_jwt(token)
        for k in ("sub", "auth_user_id", "identity_id"):
            val = str(raw_payload.get(k) or "").strip()
            if val and _is_uuid(val):
                token_seeds.append(val)
        if not mode_hint and not prefer_institute:
            scope = str(raw_payload.get("portal_scope") or "").strip().lower()
            has_inst = bool(raw_payload.get("institute_id"))
            has_partner = bool(raw_payload.get("partner_id"))
            is_plat_owner = bool(raw_payload.get("is_platform_owner") or raw_payload.get("is_partner_owner"))
            if scope == "institute" or (has_inst and not has_partner and not is_plat_owner and scope != "platform"):
                prefer_institute = True
    except Exception:
        pass

    async def _try_platform() -> Optional[Dict[str, Any]]:
        try:
            puser = await get_platform_user(conn)
            pid, is_root = actor_partner_scope(puser)
            uid = str(puser.get("id") or "")
            alt_ids = await _expand_user_aliases(uid, "platform", token_seeds)
            return {
                "mode": "platform",
                "id": uid,
                "alt_ids": alt_ids or [uid],
                "partner_id": pid,
                "is_root": bool(is_root),
                "name": str(puser.get("full_name") or "Partner Staff"),
                "email": str(puser.get("email") or ""),
            }
        except HTTPException as plat_exc:
            if plat_exc.status_code not in (401, 403):
                raise
            return None

    async def _try_institute() -> Dict[str, Any]:
        iuser = await get_current_user(conn)
        uid = str(iuser.get("id") or iuser.get("sub") or "")
        inst_id = resolve_institute_id(iuser, explicit_institute_id=explicit_inst_hdr)
        alt_ids = await _expand_user_aliases(uid, "institute", token_seeds)
        return {
            "mode": "institute",
            "id": uid,
            "alt_ids": alt_ids or [uid],
            "institute_id": str(inst_id),
            "name": str(iuser.get("full_name") or "EduSHAMIIT User"),
            "email": str(iuser.get("email") or ""),
        }

    if prefer_institute:
        return await _try_institute()

    plat_actor = await _try_platform()
    if plat_actor is not None:
        return plat_actor
    return await _try_institute()


# ---------------------------------------------------------------------------
# Multi-Worker Call Signaling Hub (WebSocket + Redis Pub/Sub + HTTP Fallback)
# ---------------------------------------------------------------------------
class _CallConn:
    def __init__(self, ws: WebSocket, actor: Dict[str, Any]):
        self.ws = ws
        self.actor = actor
        self.keys: Set[str] = {str(x) for x in (actor.get("alt_ids") or [actor.get("id")]) if x}


_ALLOWED_SIGNAL_TYPES = frozenset({
    "call_offer",
    "call_answer",
    "call_ringing",
    "ice_candidate",
    "call_hangup",
    "call_rejected",
    "call_renegotiate",
    "call_renegotiate_answer",
    "call_media_state",
    "call_busy",
})

_PENDING_OFFERS_MEM: Dict[str, Tuple[Dict[str, Any], float]] = {}
_PENDING_OFFER_TTL = 55.0


_PENDING_ICE_MEM: Dict[str, Tuple[List[Dict[str, Any]], float]] = {}
_PENDING_ICE_TTL = 90.0


async def _store_pending_ice(targets: Iterable[str], ice_event: Dict[str, Any]):
    sid = str(ice_event.get("session_id") or "").strip()
    if not sid or not isinstance(ice_event.get("candidate"), dict):
        return
    exp = time.monotonic() + _PENDING_ICE_TTL
    payload_str = json.dumps(ice_event)
    target_list = [str(t) for t in targets if t]
    for tid in target_list:
        k = f"{tid}:{sid}"
        bucket, _ = _PENDING_ICE_MEM.get(k, ([], 0.0))
        if len(bucket) < 60:
            bucket.append(ice_event)
        _PENDING_ICE_MEM[k] = (bucket, exp)
    try:
        rc = _call_hub._build_redis()
        try:
            for tid in target_list:
                rkey = f"edu:call:ice:{tid}:{sid}"
                await rc.rpush(rkey, payload_str)
                await rc.ltrim(rkey, -60, -1)
                await rc.expire(rkey, int(_PENDING_ICE_TTL))
        finally:
            await rc.aclose()
    except Exception:
        pass


async def _clear_pending_ice(session_id: str):
    sid = str(session_id or "").strip()
    if not sid:
        return
    for k in list(_PENDING_ICE_MEM.keys()):
        if k.endswith(f":{sid}"):
            _PENDING_ICE_MEM.pop(k, None)
    try:
        rc = _call_hub._build_redis()
        try:
            async for key in rc.scan_iter(match=f"edu:call:ice:*:{sid}", count=50):
                await rc.delete(key)
        finally:
            await rc.aclose()
    except Exception:
        pass


async def _fetch_pending_ice(actor: Dict[str, Any], session_id: str) -> List[Dict[str, Any]]:
    sid = str(session_id or "").strip()
    if not sid:
        return []
    keys_to_check = [str(x) for x in (actor.get("alt_ids") or [actor["id"]]) if x]
    self_ids = set(keys_to_check)
    now = time.monotonic()
    out: List[Dict[str, Any]] = []
    seen_cand: Set[str] = set()

    def _push(ev: Any):
        if not isinstance(ev, dict):
            return
        if str(ev.get("sender_id") or "") in self_ids:
            return
        cand = ev.get("candidate")
        cstr = json.dumps(cand, sort_keys=True) if isinstance(cand, dict) else ""
        if cstr and cstr not in seen_cand:
            seen_cand.add(cstr)
            out.append(ev)

    for tid in keys_to_check:
        k = f"{tid}:{sid}"
        entry = _PENDING_ICE_MEM.get(k)
        if entry:
            items, exp = entry
            if exp <= now:
                _PENDING_ICE_MEM.pop(k, None)
            else:
                for ev in items:
                    _push(ev)
    try:
        from app.cache.redis_client import get_redis
        rc = get_redis()
        if rc is not None:
            for tid in keys_to_check:
                rkey = f"edu:call:ice:{tid}:{sid}"
                raw_items = await rc.lrange(rkey, 0, -1) or []
                for raw in raw_items:
                    try:
                        _push(json.loads(raw))
                    except Exception:
                        pass
    except Exception:
        pass
    return out


async def _store_pending_offer(targets: Iterable[str], offer_event: Dict[str, Any]):
    sid = str(offer_event.get("session_id") or "")
    if not sid:
        return
    exp = time.monotonic() + _PENDING_OFFER_TTL
    payload_str = json.dumps(offer_event)
    target_list = [str(t) for t in targets if t]
    for tid in target_list:
        _PENDING_OFFERS_MEM[f"{tid}:{sid}"] = (offer_event, exp)
    try:
        from app.cache.redis_client import get_redis
        rc = get_redis()
        if rc is not None:
            for tid in target_list:
                await rc.setex(f"edu:call:pending:{tid}:{sid}", int(_PENDING_OFFER_TTL), payload_str)
    except Exception:
        pass


async def _clear_pending_offer(session_id: str, targets: Optional[Iterable[str]] = None):
    sid = str(session_id or "").strip()
    if not sid:
        return
    for k in list(_PENDING_OFFERS_MEM.keys()):
        if k.endswith(f":{sid}"):
            _PENDING_OFFERS_MEM.pop(k, None)
    try:
        from app.cache.redis_client import get_redis
        rc = get_redis()
        if rc is not None:
            if targets:
                keys = [f"edu:call:pending:{t}:{sid}" for t in targets if t]
                if keys:
                    await rc.delete(*keys)
            async for key in rc.scan_iter(match=f"edu:call:pending:*:{sid}", count=50):
                await rc.delete(key)
    except Exception:
        pass


async def _fetch_pending_offers(actor: Dict[str, Any]) -> List[Dict[str, Any]]:
    keys_to_check = [str(x) for x in (actor.get("alt_ids") or [actor["id"]]) if x]
    now = time.monotonic()
    by_sid: Dict[str, Dict[str, Any]] = {}
    for k, (ev, exp) in list(_PENDING_OFFERS_MEM.items()):
        if exp <= now:
            _PENDING_OFFERS_MEM.pop(k, None)
            continue
        tid = k.split(":", 1)[0]
        if tid in keys_to_check:
            sid = str(ev.get("session_id") or "")
            if sid and sid not in by_sid:
                by_sid[sid] = ev
    try:
        from app.cache.redis_client import get_redis
        rc = get_redis()
        if rc is not None:
            for tid in keys_to_check:
                async for rkey in rc.scan_iter(match=f"edu:call:pending:{tid}:*", count=20):
                    raw = await rc.get(rkey)
                    if not raw:
                        continue
                    try:
                        ev = json.loads(raw)
                        sid = str(ev.get("session_id") or "")
                        if sid and sid not in by_sid:
                            by_sid[sid] = ev
                    except Exception:
                        pass
    except Exception:
        pass
    out = list(by_sid.values())
    valid_out: List[Dict[str, Any]] = []
    for ev in out:
        sid = str(ev.get("session_id") or "").strip()
        if _is_uuid(sid):
            try:
                if actor["mode"] == "platform":
                    srow = await exec_one(
                        "SELECT status FROM public.platform_call_sessions WHERE id = %s::uuid LIMIT 1;",
                        (sid,),
                    )
                else:
                    srow = await exec_one(
                        "SELECT status FROM public.call_sessions WHERE id = %s::uuid LIMIT 1;",
                        (sid,),
                    )
                if srow and str(srow.get("status") or "").lower() != "ringing":
                    await _clear_pending_offer(sid)
                    continue
            except Exception:
                pass
        valid_out.append(ev)
    return valid_out


class _CallSignalingHub:
    def __init__(self):
        self._by_user: Dict[str, List[_CallConn]] = {}
        self._auth_cache: Dict[Tuple[str, str, str], Tuple[bool, Optional[str], float]] = {}
        self._sub_task: Optional[asyncio.Task] = None

    def _build_redis(self):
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

    def ensure_redis_listener(self):
        try:
            loop = asyncio.get_running_loop()
            if not self._sub_task or self._sub_task.done():
                self._sub_task = loop.create_task(self._redis_loop())
        except RuntimeError:
            pass

    async def _redis_loop(self):
        while True:
            rc = None
            pubsub = None
            try:
                rc = self._build_redis()
                pubsub = rc.pubsub(ignore_subscribe_messages=True)
                await pubsub.subscribe(_CALL_SIGNAL_REDIS_CHANNEL)
                async for item in pubsub.listen():
                    if item.get("type") != "message":
                        continue
                    raw = item.get("data")
                    if not raw:
                        continue
                    try:
                        msg = json.loads(raw)
                        if msg.get("_worker_id") == _LOCAL_WORKER_ID:
                            continue
                        targets = msg.get("targets") or []
                        event = msg.get("event") or {}
                        await self._deliver_local(targets, event)
                    except Exception as exc:
                        logger.debug("[CallWS] Redis dispatch skipped: %s", exc)
            except asyncio.CancelledError:
                break
            except Exception as exc:
                logger.debug("[CallWS] Redis listener reconnecting: %s", exc)
                await asyncio.sleep(2)
            finally:
                try:
                    if pubsub is not None:
                        await pubsub.close()
                    if rc is not None:
                        await rc.aclose()
                except Exception:
                    pass

    def register(self, ws: WebSocket, actor: Dict[str, Any]) -> _CallConn:
        conn = _CallConn(ws, actor)
        for k in conn.keys:
            self._by_user.setdefault(k, []).append(conn)
        self.ensure_redis_listener()
        return conn

    def unregister(self, conn: _CallConn):
        for k in conn.keys:
            lst = self._by_user.get(k)
            if lst and conn in lst:
                lst.remove(conn)
                if not lst:
                    self._by_user.pop(k, None)

    async def _deliver_local(self, targets: Iterable[str], event: Dict[str, Any]):
        sent_ws: Set[int] = set()
        dead: List[_CallConn] = []
        for tid in targets:
            for conn in list(self._by_user.get(str(tid), [])):
                wid = id(conn.ws)
                if wid in sent_ws:
                    continue
                sent_ws.add(wid)
                try:
                    await conn.ws.send_json(event)
                except Exception:
                    dead.append(conn)
        for d in dead:
            self.unregister(d)

    async def _authorize_target(
        self, actor: Dict[str, Any], raw_target: str, force_fresh: bool = False
    ) -> Optional[str]:
        if not _is_uuid(raw_target):
            return None
        scope_key = (
            f"plat:{actor.get('partner_id') or ('root' if actor.get('is_root') else 'none')}"
            if actor["mode"] == "platform"
            else f"inst:{actor.get('institute_id')}"
        )
        cache_k = (scope_key, str(actor["id"]), str(raw_target))
        now = time.monotonic()
        if not force_fresh and cache_k in self._auth_cache:
            allowed, canonical_uid, exp = self._auth_cache[cache_k]
            if exp > now:
                return canonical_uid if allowed else None

        allowed = False
        canonical_uid: Optional[str] = None
        if actor["mode"] == "platform":
            pid = actor.get("partner_id")
            is_root = bool(actor.get("is_root"))
            row = await exec_one(
                """
                WITH resolved AS (
                    SELECT COALESCE(public.fn_resolve_platform_user_id(%s::uuid), %s::uuid) AS uid
                )
                SELECT
                    r.uid::text AS uid,
                    public.fn_platform_user_in_partner_scope(r.uid, %s::uuid, %s::boolean) AS in_scope,
                    EXISTS (
                        SELECT 1 FROM public.platform_blocked_users b
                        WHERE (b.blocker_id = %s::uuid AND b.blocked_id = r.uid)
                           OR (b.blocker_id = r.uid AND b.blocked_id = %s::uuid)
                    ) AS is_blocked
                FROM resolved r;
                """,
                (raw_target, raw_target, pid, is_root, actor["id"], actor["id"]),
            )
            if row and row.get("uid") and row.get("in_scope") and not row.get("is_blocked"):
                allowed = True
                canonical_uid = str(row["uid"])
        else:
            inst_id = actor.get("institute_id")
            row = await exec_one(
                """
                SELECT
                    p.id::text AS uid,
                    EXISTS (
                        SELECT 1 FROM public.blocked_users b
                        WHERE b.institute_id = %s::uuid
                          AND ((b.blocker_id = %s::uuid AND b.blocked_id = p.id)
                            OR (b.blocker_id = p.id AND b.blocked_id = %s::uuid))
                    ) AS is_blocked
                FROM public.profiles p
                WHERE p.id = %s::uuid AND p.institute_id = %s::uuid
                LIMIT 1;
                """,
                (inst_id, actor["id"], actor["id"], raw_target, inst_id),
            )
            if row and row.get("uid") and not row.get("is_blocked"):
                allowed = True
                canonical_uid = str(row["uid"])

        if len(self._auth_cache) > 5000:
            self._auth_cache.clear()
        self._auth_cache[cache_k] = (allowed, canonical_uid, now + 45.0)
        return canonical_uid if allowed else None

    async def resolve_targets(
        self, actor: Dict[str, Any], raw_targets: List[str], event_type: str
    ) -> List[str]:
        force_fresh = event_type in ("call_offer", "call_answer")
        out: List[str] = []
        seen: Set[str] = set()
        self_ids = {str(x) for x in (actor.get("alt_ids") or [actor["id"]]) if x}
        for t in raw_targets:
            ts = str(t or "").strip()
            if not ts or ts in self_ids:
                continue
            canonical = await self._authorize_target(actor, ts, force_fresh=force_fresh)
            if canonical:
                for aid in await _expand_user_aliases(canonical, actor["mode"], [ts]):
                    if aid not in self_ids and aid not in seen:
                        seen.add(aid)
                        out.append(aid)
        return out

    async def _deliver_local_counted(self, targets: Iterable[str], event: Dict[str, Any]) -> int:
        sent_ws: Set[int] = set()
        dead: List[_CallConn] = []
        for tid in targets:
            for conn in list(self._by_user.get(str(tid), [])):
                wid = id(conn.ws)
                if wid in sent_ws:
                    continue
                sent_ws.add(wid)
                try:
                    await conn.ws.send_json(event)
                except Exception:
                    dead.append(conn)
        for d in dead:
            self.unregister(d)
        return len(sent_ws)

    async def publish_signal(self, actor: Dict[str, Any], payload: Dict[str, Any]) -> Dict[str, Any]:
        ev_type = str(payload.get("type") or "").strip()
        if not ev_type or ev_type not in _ALLOWED_SIGNAL_TYPES:
            return {"delivered": 0, "online_delivered": 0, "targets": []}

        raw_targets: List[str] = []
        if isinstance(payload.get("to"), list):
            raw_targets.extend(str(x) for x in payload["to"])
        elif payload.get("to"):
            raw_targets.append(str(payload["to"]))
        for k in ("callee_id", "caller_id", "target_id"):
            val = str(payload.get(k) or "").strip()
            if val and val != actor["id"] and val not in (actor.get("alt_ids") or []):
                raw_targets.append(val)
        if isinstance(payload.get("group_member_ids"), list):
            raw_targets.extend(str(x) for x in payload["group_member_ids"])

        session_id = str(payload.get("session_id") or "").strip()
        if _is_uuid(session_id):
            if actor["mode"] == "platform":
                srow = await exec_one(
                    "SELECT caller_id::text AS caller_id, callee_id::text AS callee_id, group_id::text AS group_id, is_group FROM public.platform_call_sessions WHERE id = %s::uuid LIMIT 1;",
                    (session_id,),
                )
                if not srow:
                    return {"delivered": 0, "online_delivered": 0, "targets": []}
                session_members: Set[str] = {str(srow[fld]) for fld in ("caller_id", "callee_id") if srow.get(fld)}
                if srow.get("group_id"):
                    grows = await exec_sql(
                        "SELECT platform_user_id::text AS uid FROM public.platform_message_participants WHERE thread_id = %s::uuid;",
                        (srow["group_id"],),
                    ) or []
                    for r in grows:
                        if r.get("uid"):
                            session_members.add(str(r["uid"]))
                actor_ids = {str(actor["id"]), *(str(x) for x in (actor.get("alt_ids") or []) if x)}
                if not (actor_ids & session_members):
                    return {"delivered": 0, "online_delivered": 0, "targets": []}
                if not raw_targets:
                    raw_targets.extend(uid for uid in session_members if uid not in actor_ids)
                elif not srow.get("is_group"):
                    raw_targets = [t for t in raw_targets if t in session_members]
            else:
                srow = await exec_one(
                    "SELECT caller_id::text AS caller_id, callee_id::text AS callee_id, group_id::text AS group_id FROM public.call_sessions WHERE id = %s::uuid AND institute_id = %s::uuid LIMIT 1;",
                    (session_id, actor["institute_id"]),
                )
                if not srow:
                    return {"delivered": 0, "online_delivered": 0, "targets": []}
                session_members = {str(srow[fld]) for fld in ("caller_id", "callee_id") if srow.get(fld)}
                if srow.get("group_id"):
                    grows = await exec_sql(
                        "SELECT COALESCE(user_id, member_id)::text AS uid FROM public.group_members WHERE group_id = %s::uuid;",
                        (srow["group_id"],),
                    ) or []
                    for r in grows:
                        if r.get("uid"):
                            session_members.add(str(r["uid"]))
                actor_ids = {str(actor["id"]), *(str(x) for x in (actor.get("alt_ids") or []) if x)}
                if not (actor_ids & session_members):
                    return {"delivered": 0, "online_delivered": 0, "targets": []}
                if not raw_targets:
                    raw_targets.extend(uid for uid in session_members if uid not in actor_ids)
                elif not srow.get("group_id"):
                    raw_targets = [t for t in raw_targets if t in session_members]

        targets = await self.resolve_targets(actor, raw_targets, ev_type)
        if not targets:
            return {"delivered": 0, "online_delivered": 0, "targets": []}

        # Server stamps verified identity (never trust client-spoofed sender_id / caller_id on offer)
        out_event = dict(payload)
        out_event["type"] = ev_type
        out_event["sender_id"] = actor["id"]
        if ev_type == "call_offer":
            out_event["caller_id"] = actor["id"]
            if not out_event.get("caller_name"):
                out_event["caller_name"] = actor.get("name") or "User"
            await _store_pending_offer(targets, out_event)
        elif ev_type == "ice_candidate" and session_id:
            await _store_pending_ice(targets, out_event)
        elif ev_type in ("call_hangup", "call_rejected", "call_busy") and session_id:
            await _clear_pending_offer(session_id)
            await _clear_pending_ice(session_id)
        elif ev_type == "call_answer" and session_id:
            await _clear_pending_offer(session_id)

        local_count = await self._deliver_local_counted(targets, out_event)
        try:
            from app.cache.redis_client import get_redis
            rc = get_redis()
            if rc is not None:
                await rc.publish(
                    _CALL_SIGNAL_REDIS_CHANNEL,
                    json.dumps(
                        {
                            "_worker_id": _LOCAL_WORKER_ID,
                            "targets": targets,
                            "event": out_event,
                        }
                    ),
                )
        except Exception as exc:
            logger.debug("[CallWS] Redis publish skipped (local delivery ran): %s", exc)

        return {"delivered": len(targets), "online_delivered": local_count, "targets": targets}


_call_hub = _CallSignalingHub()


# ---------------------------------------------------------------------------
# WS /api/ws/calls — Real-Time WebRTC Call Signaling WebSocket
# ---------------------------------------------------------------------------
@router.websocket("/ws/calls")
async def calls_signaling_websocket(websocket: WebSocket):
    try:
        actor = await _resolve_call_actor(websocket)
    except HTTPException as exc:
        await websocket.close(code=4401 if exc.status_code == 401 else 4403)
        return
    except Exception:
        await websocket.close(code=4401)
        return

    await websocket.accept()
    conn = _call_hub.register(websocket, actor)
    try:
        await websocket.send_json(
            {
                "type": "connected",
                "user_id": actor["id"],
                "alt_ids": actor.get("alt_ids") or [actor["id"]],
                "mode": actor["mode"],
            }
        )
        # Immediately replay any active ringing offers queued for this user
        try:
            for pending_ev in await _fetch_pending_offers(actor):
                await websocket.send_json(pending_ev)
        except Exception:
            pass
        while True:
            raw = await websocket.receive_text()
            if not raw:
                continue
            if raw.strip().lower() == "ping":
                await websocket.send_json({"type": "pong", "ts": time.time()})
                continue
            try:
                msg = json.loads(raw)
            except Exception:
                continue
            if not isinstance(msg, dict):
                continue
            mtype = str(msg.get("type") or "").strip()
            if mtype == "ping":
                await websocket.send_json({"type": "pong", "ts": time.time()})
                continue
            if mtype in _ALLOWED_SIGNAL_TYPES:
                res = await _call_hub.publish_signal(actor, msg)
                if mtype == "call_offer":
                    await websocket.send_json(
                        {
                            "type": "signal_ack",
                            "event": mtype,
                            "session_id": msg.get("session_id"),
                            "delivered": res.get("delivered", 0),
                            "online_delivered": res.get("online_delivered", 0),
                        }
                    )
    except WebSocketDisconnect:
        pass
    except Exception as exc:
        logger.debug("[CallWS] Connection error for %s: %s", actor.get("id"), exc)
    finally:
        _call_hub.unregister(conn)


@router.get("/calls/incoming")
async def get_pending_incoming_calls(request: Request):
    actor = await _resolve_call_actor(request)
    offers = await _fetch_pending_offers(actor)
    return {"success": True, "calls": offers}


@router.get("/calls/{session_id}/candidates")
async def get_pending_ice_candidates(session_id: str, request: Request):
    actor = await _resolve_call_actor(request)
    candidates = await _fetch_pending_ice(actor, session_id)
    return {"success": True, "candidates": candidates}


# ---------------------------------------------------------------------------
# POST /calls/signal — HTTP Fallback Relay when WS is reconnecting
# ---------------------------------------------------------------------------
@router.post("/calls/signal")
async def relay_call_signal(payload: dict, request: Request):
    actor = await _resolve_call_actor(request)
    res = await _call_hub.publish_signal(actor, payload or {})
    return {"success": True, **res}


# ---------------------------------------------------------------------------
# POST /calls/initiate — Start a new call session (Admin ERP OR Partner/Platform)
# ---------------------------------------------------------------------------
@router.post("/calls/initiate")
async def initiate_call(payload: dict, request: Request):
    actor = await _resolve_call_actor(request)
    callee_id = payload.get("callee_id")
    group_id = payload.get("group_id")
    is_group = bool(payload.get("is_group", False)) or bool(str(group_id or "").strip())
    call_type = str(payload.get("call_type") or "audio").strip().lower()
    if call_type not in ("audio", "video"):
        raise HTTPException(status_code=400, detail="call_type must be 'audio' or 'video'")

    ice_config = _generate_turn_credentials(actor["id"], request.headers.get("host") or "")

    if actor["mode"] == "platform":
        cid = str(callee_id).strip() if _is_uuid(callee_id) else None
        gid = str(group_id).strip() if _is_uuid(group_id) else None
        res = await call_sp(
            "fn_platform_call_initiate",
            "%s::UUID, %s::UUID, %s, %s::BOOLEAN, %s::UUID, %s::UUID, %s::BOOLEAN",
            (actor["id"], cid, call_type, is_group, gid, actor.get("partner_id"), bool(actor.get("is_root"))),
        ) or {}
        if not res.get("success"):
            code = str(res.get("code") or "")
            status_code = 403 if code in ("FORBIDDEN", "BLOCKED") else (401 if code == "UNAUTHORIZED" else 400)
            raise HTTPException(status_code=status_code, detail=res.get("error") or "Failed to initiate call")
        return {
            "success": True,
            "session_id": res["session_id"],
            "caller_id": res.get("caller_id") or actor["id"],
            "callee_id": res.get("callee_id"),
            "is_group": bool(res.get("is_group", False)),
            "group_id": res.get("group_id"),
            "target_user_ids": res.get("target_user_ids") or [],
            "ice_config": ice_config,
        }

    # Institute ERP path (preserves existing behavior + supports group calls cleanly)
    institute_id = actor["institute_id"]
    resolved_callee = str(callee_id or "").strip()
    raw_members = [str(x).strip() for x in (payload.get("group_member_ids") or []) if str(x).strip() and str(x).strip() != actor["id"]]
    if is_group and not raw_members and _is_uuid(str(group_id or "")):
        grows = await exec_sql(
            "SELECT COALESCE(user_id, member_id)::text AS uid FROM public.group_members WHERE group_id = %s::uuid;",
            (str(group_id).strip(),),
        ) or []
        raw_members = [
            str(r["uid"]).strip()
            for r in grows
            if r.get("uid") and str(r["uid"]).strip() not in (actor["id"], *(actor.get("alt_ids") or []))
        ]
    if is_group and (not resolved_callee or resolved_callee == str(group_id or "").strip()) and raw_members:
        resolved_callee = raw_members[0]
    if not resolved_callee:
        raise HTTPException(status_code=400, detail="callee_id is required")

    sb = get_supabase()
    try:
        blocks = await sb.table("blocked_users").select("blocker_id, blocked_id").eq(
            "institute_id", institute_id
        ).or_(
            f"blocker_id.eq.{actor['id']},blocked_id.eq.{actor['id']}"
        ).aexecute()
        if blocks.data:
            blocked_ids = {r["blocker_id"] for r in blocks.data} | {r["blocked_id"] for r in blocks.data}
            if resolved_callee in blocked_ids:
                raise HTTPException(status_code=403, detail="Cannot call this user")
    except HTTPException:
        raise
    except Exception:
        pass

    insert_row: Dict[str, Any] = {
        "institute_id": institute_id,
        "caller_id": actor["id"],
        "callee_id": resolved_callee,
        "call_type": call_type,
        "status": "ringing",
    }
    if is_group:
        insert_row["is_group"] = True
        if _is_uuid(str(group_id or "")):
            insert_row["group_id"] = str(group_id).strip()

    session_res = await sb.table("call_sessions").insert(insert_row).aexecute()

    if not session_res.data:
        raise HTTPException(status_code=500, detail="Failed to create call session")

    return {
        "success": True,
        "session_id": session_res.data[0]["id"],
        "caller_id": actor["id"],
        "callee_id": resolved_callee,
        "is_group": is_group,
        "group_id": str(group_id).strip() if (is_group and group_id) else None,
        "target_user_ids": raw_members if is_group and raw_members else [resolved_callee],
        "ice_config": ice_config,
    }


# ---------------------------------------------------------------------------
# PUT /calls/{session_id}/status — Update call status
# ---------------------------------------------------------------------------
def _format_call_duration(seconds: Optional[int]) -> str:
    if seconds is None or seconds < 0:
        return "0s"
    s = int(seconds)
    if s < 60:
        return f"{s}s"
    m, rem = divmod(s, 60)
    if m < 60:
        return f"{m}m {rem:02d}s"
    h, m = divmod(m, 60)
    return f"{h}h {m:02d}m {rem:02d}s"


async def _record_call_log_and_missed_notification(
    *,
    mode: str,
    session_id: str,
    caller_id: str,
    callee_id: Optional[str],
    group_id: Optional[str],
    is_group: bool,
    call_type: str,
    final_status: str,
    duration_seconds: Optional[int],
    institute_id: Optional[str] = None,
    caller_name: str = "EduSHAMIIT User",
) -> None:
    """Idempotently record a WhatsApp-style call log message in chat and notify callee(s) on missed call."""
    if not _is_uuid(session_id) or not _is_uuid(caller_id):
        return
    is_video = (call_type or "audio").lower() == "video"
    call_label = "Video call" if is_video else "Voice call"
    dur_text = _format_call_duration(duration_seconds) if (duration_seconds and duration_seconds > 0) else ""
    if final_status == "missed":
        summary = f"Missed {call_label.lower()}"
    elif final_status == "rejected":
        summary = f"{call_label} • Declined"
    elif dur_text:
        summary = f"{call_label} • {dur_text}"
    else:
        summary = f"{call_label} • Ended"

    meta = {
        "session_id": session_id,
        "call_type": "video" if is_video else "audio",
        "status": final_status,
        "duration_seconds": int(duration_seconds) if duration_seconds is not None else 0,
        "duration_label": dur_text,
        "caller_id": caller_id,
        "callee_id": callee_id,
        "is_group": bool(is_group),
    }

    if mode == "platform":
        try:
            thread_id = group_id if (is_group and _is_uuid(group_id)) else None
            if not thread_id and _is_uuid(callee_id):
                existing_t = await exec_one(
                    """
                    SELECT t.id::text AS id
                    FROM public.platform_message_threads t
                    JOIN public.platform_message_participants p1 ON p1.thread_id = t.id AND p1.platform_user_id = %s::uuid
                    JOIN public.platform_message_participants p2 ON p2.thread_id = t.id AND p2.platform_user_id = %s::uuid
                    WHERE t.is_group = FALSE AND t.deleted_at IS NULL
                    LIMIT 1;
                    """,
                    (caller_id, callee_id),
                )
                if existing_t and existing_t.get("id"):
                    thread_id = str(existing_t["id"])
                else:
                    created_t = await exec_one(
                        """
                        INSERT INTO public.platform_message_threads (is_group, created_by, last_message_at)
                        VALUES (FALSE, %s::uuid, NOW())
                        RETURNING id::text AS id;
                        """,
                        (caller_id,),
                    )
                    if created_t and created_t.get("id"):
                        thread_id = str(created_t["id"])
                        await exec_sql(
                            """
                            INSERT INTO public.platform_message_participants (thread_id, platform_user_id)
                            VALUES (%s::uuid, %s::uuid), (%s::uuid, %s::uuid)
                            ON CONFLICT DO NOTHING;
                            """,
                            (thread_id, caller_id, thread_id, callee_id),
                            fetch=False,
                        )
            if thread_id:
                dup = await exec_one(
                    """
                    SELECT id::text AS id
                    FROM public.platform_messages
                    WHERE thread_id = %s::uuid
                      AND message_type = 'call_log'
                      AND attachments::text LIKE %s
                    LIMIT 1;
                    """,
                    (thread_id, f"%{session_id}%"),
                )
                if not dup:
                    await exec_sql(
                        """
                        INSERT INTO public.platform_messages (thread_id, sender_id, content, message_type, attachments)
                        VALUES (%s::uuid, %s::uuid, %s, 'call_log', %s::jsonb);
                        """,
                        (thread_id, caller_id, summary, json.dumps([meta])),
                        fetch=False,
                    )
                    await exec_sql(
                        "UPDATE public.platform_message_threads SET last_message_at = NOW() WHERE id = %s::uuid;",
                        (thread_id,),
                        fetch=False,
                    )
        except Exception as e:
            logger.warning("[Calls] Failed to insert platform call_log message: %s", e)

        if final_status == "missed":
            target_uids: List[str] = []
            if is_group and _is_uuid(group_id):
                try:
                    mrows = await exec_sql(
                        "SELECT platform_user_id::text AS uid FROM public.platform_message_participants WHERE thread_id = %s::uuid AND platform_user_id <> %s::uuid;",
                        (group_id, caller_id),
                    ) or []
                    target_uids = [str(r["uid"]) for r in mrows if r.get("uid")]
                except Exception:
                    pass
            elif _is_uuid(callee_id):
                target_uids = [str(callee_id)]

            for tuid in target_uids:
                try:
                    notif_uid = str(tuid)
                    title = f"Missed {call_label} from {caller_name}"
                    body = f"You missed a {call_label.lower()} from {caller_name}. Tap to return the call."
                    await exec_sql(
                        """
                        INSERT INTO public.notifications (
                            user_id, title, body, message, type, category, priority,
                            reference_id, reference_type, action_url, actor_id, actor_name,
                            portal_scope, dedupe_key, metadata
                        )
                        SELECT %s::uuid, %s, %s, %s, 'missed_call', 'call', 'high',
                               %s::uuid, 'call_session', '/platform/messages', %s::uuid, %s,
                               'platform', %s, %s::jsonb
                        WHERE NOT EXISTS (
                            SELECT 1 FROM public.notifications
                            WHERE user_id = %s::uuid AND dedupe_key = %s
                        );
                        """,
                        (
                            notif_uid, title, body, body,
                            session_id, caller_id, caller_name,
                            f"missed_call:{session_id}:{notif_uid}", json.dumps(meta),
                            notif_uid, f"missed_call:{session_id}:{notif_uid}",
                        ),
                        fetch=False,
                    )
                    await _call_hub._deliver_local(
                        await _expand_user_aliases(tuid, mode="platform"),
                        {
                            "type": "missed_call",
                            "session_id": session_id,
                            "caller_id": caller_id,
                            "caller_name": caller_name,
                            "call_type": meta["call_type"],
                            "title": title,
                            "body": body,
                        },
                    )
                except Exception as ne:
                    logger.warning("[Calls] Missed call notification error for %s: %s", tuid, ne)
    else:
        if not institute_id:
            return
        try:
            dup = await exec_one(
                """
                SELECT id::text AS id FROM public.messages
                WHERE institute_id = %s::uuid AND message_type = 'call_log' AND file_name = %s
                LIMIT 1;
                """,
                (institute_id, f"call:{session_id}"),
            )
            if not dup:
                await exec_sql(
                    """
                    INSERT INTO public.messages (institute_id, sender_id, receiver_id, group_id, content, message_type, file_name)
                    VALUES (%s::uuid, %s::uuid, %s::uuid, %s::uuid, %s, 'call_log', %s);
                    """,
                    (
                        institute_id,
                        caller_id,
                        callee_id if (not is_group and _is_uuid(callee_id)) else None,
                        group_id if (is_group and _is_uuid(group_id)) else None,
                        summary,
                        f"call:{session_id}",
                    ),
                    fetch=False,
                )
        except Exception as e:
            logger.warning("[Calls] Failed to insert institute call_log message: %s", e)

        if final_status == "missed" and _is_uuid(callee_id):
            try:
                title = f"Missed {call_label} from {caller_name}"
                body = f"You missed a {call_label.lower()} from {caller_name}. Tap to return the call."
                await exec_sql(
                    """
                    INSERT INTO public.notifications (
                        institute_id, user_id, title, body, message, type, category, priority,
                        reference_id, reference_type, action_url, actor_id, actor_name,
                        portal_scope, dedupe_key, metadata
                    )
                    SELECT %s::uuid, %s::uuid, %s, %s, %s, 'missed_call', 'call', 'high',
                           %s::uuid, 'call_session', '/messages', %s::uuid, %s,
                           'institute', %s, %s::jsonb
                    WHERE NOT EXISTS (
                        SELECT 1 FROM public.notifications
                        WHERE user_id = %s::uuid AND dedupe_key = %s
                    );
                    """,
                    (
                        institute_id, callee_id, title, body, body,
                        session_id, caller_id, caller_name,
                        f"missed_call:{session_id}:{callee_id}", json.dumps(meta),
                        callee_id, f"missed_call:{session_id}:{callee_id}",
                    ),
                    fetch=False,
                )
            except Exception as ne:
                logger.warning("[Calls] Institute missed call notification error: %s", ne)


@router.put("/calls/{session_id}/status")
async def update_call_status(session_id: str, payload: dict, request: Request):
    actor = await _resolve_call_actor(request)
    new_status = str(payload.get("status") or "").strip().lower()
    valid = ("answered", "ended", "rejected", "missed")
    if new_status not in valid:
        raise HTTPException(status_code=400, detail=f"status must be one of {valid}")

    if actor["mode"] == "platform":
        if not _is_uuid(session_id):
            return {"success": True, "session_id": session_id, "status": new_status}
        res = await call_sp(
            "fn_platform_call_update_status",
            "%s::UUID, %s::UUID, %s, %s::UUID, %s::BOOLEAN",
            (session_id, actor["id"], new_status, actor.get("partner_id"), bool(actor.get("is_root"))),
        ) or {}
        if not res.get("success"):
            code = str(res.get("code") or "")
            raise HTTPException(
                status_code=404 if code == "NOT_FOUND" else (403 if code == "FORBIDDEN" else 400),
                detail=res.get("error") or "Call session not found",
            )
        await _clear_pending_offer(session_id)
        if new_status in ("ended", "rejected", "missed"):
            await _clear_pending_ice(session_id)
        final_status = str(res.get("status") or new_status).lower()
        if final_status in ("ended", "rejected", "missed"):
            try:
                cs = await exec_one(
                    """
                    SELECT cs.caller_id::text, cs.callee_id::text, cs.group_id::text,
                           cs.is_group, cs.call_type, cs.answered_at, cs.ended_at,
                           cs.duration_seconds, COALESCE(cu.full_name, 'EduSHAMIIT User') AS caller_name
                    FROM public.platform_call_sessions cs
                    LEFT JOIN public.platform_users cu ON cu.id = cs.caller_id
                    WHERE cs.id = %s::uuid LIMIT 1;
                    """,
                    (session_id,),
                )
                if cs:
                    if final_status == "ended" and cs.get("answered_at") is None:
                        final_status = "missed"
                        await exec_sql(
                            "UPDATE public.platform_call_sessions SET status = 'missed', updated_at = NOW() WHERE id = %s::uuid;",
                            (session_id,),
                            fetch=False,
                        )
                    dur = cs.get("duration_seconds")
                    if dur is None and payload.get("duration_seconds") is not None:
                        dur = int(payload["duration_seconds"])
                    await _record_call_log_and_missed_notification(
                        mode="platform",
                        session_id=session_id,
                        caller_id=str(cs.get("caller_id") or ""),
                        callee_id=str(cs.get("callee_id") or "") or None,
                        group_id=str(cs.get("group_id") or "") or None,
                        is_group=bool(cs.get("is_group")),
                        call_type=str(cs.get("call_type") or "audio"),
                        final_status=final_status,
                        duration_seconds=dur,
                        caller_name=str(cs.get("caller_name") or actor.get("name") or "EduSHAMIIT User"),
                    )
                    res["status"] = final_status
                    res["duration_seconds"] = dur
            except Exception as e:
                logger.warning("[Calls] post-status call log error: %s", e)
        return res

    institute_id = actor["institute_id"]
    sb = get_supabase()
    sess_res = await sb.table("call_sessions").select("*").eq("id", session_id).eq("institute_id", institute_id).maybe_single().aexecute()
    if not sess_res.data:
        raise HTTPException(status_code=404, detail="Call session not found")

    session = sess_res.data
    if actor["id"] not in (session["caller_id"], session["callee_id"]):
        raise HTTPException(status_code=403, detail="Not authorized to update this call session")

    from datetime import datetime, timezone
    patch: dict = {"status": new_status}
    now_dt = datetime.now(timezone.utc)
    now_iso = now_dt.isoformat()
    duration_seconds = session.get("duration_seconds")
    if new_status == "answered":
        patch["answered_at"] = now_iso
    elif new_status in ("ended", "rejected", "missed"):
        patch["ended_at"] = now_iso
        if new_status == "ended" and session.get("answered_at") is None:
            patch["status"] = "missed"
        elif session.get("answered_at"):
            try:
                ans_dt = datetime.fromisoformat(str(session["answered_at"]).replace("Z", "+00:00"))
                duration_seconds = max(0, int((now_dt - ans_dt).total_seconds()))
            except Exception:
                pass
        if duration_seconds is None and payload.get("duration_seconds") is not None:
            try:
                duration_seconds = int(payload["duration_seconds"])
            except Exception:
                duration_seconds = None
        if duration_seconds is not None:
            duration_seconds = max(0, min(int(duration_seconds), 86400))
            patch["duration_seconds"] = duration_seconds

    await _clear_pending_offer(session_id)
    if new_status in ("ended", "rejected", "missed"):
        await _clear_pending_ice(session_id)
    await sb.table("call_sessions").update(patch).eq("id", session_id).aexecute()
    final_status = str(patch["status"])
    if final_status in ("ended", "rejected", "missed"):
        await _record_call_log_and_missed_notification(
            mode="institute",
            session_id=session_id,
            caller_id=str(session.get("caller_id") or ""),
            callee_id=str(session.get("callee_id") or "") or None,
            group_id=None,
            is_group=False,
            call_type=str(session.get("call_type") or "audio"),
            final_status=final_status,
            duration_seconds=duration_seconds,
            institute_id=institute_id,
            caller_name=str(actor.get("name") or "EduSHAMIIT User"),
        )
    return {"success": True, "session_id": session_id, "status": final_status, "duration_seconds": duration_seconds}


# ---------------------------------------------------------------------------
# GET /calls/history — Paginated call history for current user
# ---------------------------------------------------------------------------
@router.get("/calls/history")
async def get_call_history(request: Request, limit: int = 50, offset: int = 0):
    actor = await _resolve_call_actor(request)
    if actor["mode"] == "platform":
        sessions = await call_sp(
            "fn_platform_call_history",
            "%s::UUID, %s::INT, %s::INT, %s::UUID, %s::BOOLEAN",
            (actor["id"], limit, offset, actor.get("partner_id"), bool(actor.get("is_root"))),
        ) or []
        return {"success": True, "data": {"calls": sessions, "total": len(sessions)}}

    institute_id = actor["institute_id"]
    sb = get_supabase()
    res = await sb.table("call_sessions").select(
        "*, "
        "caller:profiles!caller_id(id, full_name, avatar_url), "
        "callee:profiles!callee_id(id, full_name, avatar_url)"
    ).eq("institute_id", institute_id).or_(
        f"caller_id.eq.{actor['id']},callee_id.eq.{actor['id']}"
    ).order("started_at", ascending=False).limit(limit).offset(offset).aexecute()

    sessions = []
    for s in (res.data or []):
        caller = s.get("caller") or {}
        callee = s.get("callee") or {}
        is_outgoing = s["caller_id"] == actor["id"]
        peer = callee if is_outgoing else caller
        sessions.append({
            "id": s["id"],
            "call_type": s["call_type"],
            "status": s["status"],
            "direction": "outgoing" if is_outgoing else "incoming",
            "peer_id": peer.get("id"),
            "peer_name": peer.get("full_name", "Unknown"),
            "peer_avatar": peer.get("avatar_url"),
            "started_at": s["started_at"],
            "answered_at": s.get("answered_at"),
            "ended_at": s.get("ended_at"),
            "duration_seconds": s.get("duration_seconds"),
        })

    return {
        "success": True,
        "institute_id": institute_id,
        "data": {"calls": sessions, "total": len(sessions)},
    }


# ---------------------------------------------------------------------------
# GET /calls/ice-config — Fresh ICE credentials (both Institute & Platform)
# ---------------------------------------------------------------------------
@router.get("/calls/ice-config")
async def get_ice_config(request: Request):
    actor = await _resolve_call_actor(request)
    return {
        "success": True,
        "ice_config": _generate_turn_credentials(actor["id"], request.headers.get("host") or ""),
    }
