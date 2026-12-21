"""
Real-Time DDoS Shield, WAF Probe Blocker, Concurrency Bulkhead & Auto-Ban Engine.

Protects healthy users from:
- L7 HTTP floods (per-IP + per-endpoint-class sliding/fixed window rate limits -> 429)
- Auth brute-force / credential stuffing / OTP flooding (auto-ban after repeated failures)
- Exploit scanners & injection probes (/.env, /.git, SQLi, XSS, path traversal, JNDI -> 403 + strikes)
- Heavy-endpoint starvation (asyncio.Semaphore bulkhead on AI/RAG/exports/backups -> 503 Retry-After)
- IP spoofing (uses X-Real-IP / CF-Connecting-IP when trusted, never leftmost X-Forwarded-For)

Uses Redis for distributed state across Gunicorn workers with a strictly bounded in-memory fallback.
"""

from __future__ import annotations

import asyncio
import ipaddress
import json
import logging
import os
import re
import threading
import time
from collections import deque
from typing import Any, Deque, Dict, List, Optional, Tuple
from urllib.parse import unquote

from fastapi import Request
from fastapi.responses import JSONResponse

logger = logging.getLogger(__name__)

# ---- Configuration (env-overridable) ----
_BAN_STRIKE_THRESHOLD = int(os.getenv("DDOS_BAN_STRIKE_THRESHOLD", "10"))
_STRIKE_WINDOW_SEC = int(os.getenv("DDOS_STRIKE_WINDOW_SEC", "900"))       # 15 min
_BAN_TIERS_SEC = (900, 7200, 86400)                                        # 15m -> 2h -> 24h
_EXPENSIVE_CONCURRENCY = int(os.getenv("DDOS_EXPENSIVE_CONCURRENCY", "12"))
_MAX_URI_LEN = 2048
_MAX_QUERY_LEN = 1024
_MAX_EVENTS = 200
_TRUST_CLOUDFLARE = os.getenv("TRUST_CLOUDFLARE", "0").strip().lower() in ("1", "true", "yes")

# Endpoint-class rate limits (requests per 60 seconds per IP)
_CLASS_LIMITS: Dict[str, Tuple[int, int]] = {
    "auth": (int(os.getenv("DDOS_LIMIT_AUTH_PER_MIN", "25")), 60),
    "public_form": (int(os.getenv("DDOS_LIMIT_FORM_PER_MIN", "15")), 60),
    "expensive": (int(os.getenv("DDOS_LIMIT_EXPENSIVE_PER_MIN", "30")), 60),
    "api": (int(os.getenv("DDOS_LIMIT_API_PER_MIN", "300")), 60),
}

_AUTH_PREFIXES = (
    "/api/auth/",
    "/api/platform/auth/",
    "/api/v1/platform/auth/",
)
_FORM_PREFIXES = (
    "/api/contact",
    "/api/public/contact",
    "/api/enquiry",
)
_EXPENSIVE_MARKERS = (
    "/chat/message",
    "/chat/voice",
    "/chat/image",
    "/rag/ingest",
    "/export",
    "/backups",
    "/backup",
    "/pdf",
)
_EXEMPT_PREFIXES = (
    "/health",
    "/api/health",
    "/api/platform/security/ddos-",
    "/api/v1/platform/security/ddos-",
    "/api/v1/payment-bridge/ws",
    "/api/v1/sms-gateway/ws",
    "/api/ws/",
    "/ws/",
    "/api/platform/billing/webhooks/",
    "/api/livekit/webhook",
    "/api/internal/hub/webhooks",
    "/.well-known/",
)

# High-confidence WAF exploit/scanner signatures (checked on unquoted path + query)
_WAF_PATTERNS: List[Tuple[str, re.Pattern[str]]] = [
    ("path_traversal", re.compile(r"(\.\./|\.\.\\|%2e%2e|%252e%252e|/etc/passwd|/proc/self)", re.I)),
    ("null_byte", re.compile(r"(\x00|%00)")),
    ("sensitive_file_scan", re.compile(r"(^|/)(\.env|\.git|\.svn|\.htaccess|\.htpasswd|\.aws|wp-admin|wp-login\.php|xmlrpc\.php|phpmyadmin|vendor/phpunit|actuator)", re.I)),
    ("sqli_probe", re.compile(r"(\bunion\s+(all\s+)?select\b|\binformation_schema\b|\bwaitfor\s+delay\b|\bbenchmark\s*\(|\bsleep\s*\(\s*\d|\bdrop\s+table\b|;\s*--\s*$)", re.I)),
    ("jndi_log4shell", re.compile(r"\$\{\s*(jndi|ldap|rmi|dns)\s*:", re.I)),
    ("xss_probe", re.compile(r"(<\s*script\b|javascript\s*:|onerror\s*=|onload\s*=)", re.I)),
    ("cmd_injection", re.compile(r"(;\s*(cat|ls|id|whoami|uname|wget|curl|nc|bash|sh|rm\s+-rf)\b|\|\s*(sh|bash)\b|cmd\.exe)", re.I)),
]

# Private/internal networks (never auto-banned so Nginx/Docker/healthchecks stay safe)
_SAFE_NETWORKS = (
    ipaddress.ip_network("127.0.0.0/8"),
    ipaddress.ip_network("10.0.0.0/8"),
    ipaddress.ip_network("172.16.0.0/12"),
    ipaddress.ip_network("192.168.0.0/16"),
    ipaddress.ip_network("::1/128"),
    ipaddress.ip_network("fc00::/7"),
)

# ---- Process-local bulkhead & bounded fallback state ----
_expensive_semaphore = asyncio.Semaphore(_EXPENSIVE_CONCURRENCY)
_mem_lock = threading.Lock()
_mem_bans: Dict[str, Tuple[float, str]] = {}
_mem_strikes: Dict[str, Deque[Tuple[float, int]]] = {}
_mem_rates: Dict[str, Deque[float]] = {}
_mem_tier: Dict[str, Tuple[int, float]] = {}
_mem_events: Deque[Dict[str, Any]] = deque(maxlen=_MAX_EVENTS)
_mem_stats: Dict[str, int] = {
    "banned_blocked": 0,
    "waf_blocked": 0,
    "rate_limited": 0,
    "bulkhead_rejected": 0,
    "auto_bans_issued": 0,
}
_MEM_MAX_KEYS = 8000


def _get_redis():
    try:
        from app.cache.redis_client import get_redis
        return get_redis()
    except Exception:
        return None


def _is_safe_internal_ip(ip_str: str) -> bool:
    try:
        addr = ipaddress.ip_address(ip_str)
        return any(addr in net for net in _SAFE_NETWORKS)
    except ValueError:
        return True


def get_true_client_ip(request: Request) -> str:
    """Resolve client IP without trusting attacker-controlled leftmost X-Forwarded-For."""
    if _TRUST_CLOUDFLARE:
        cf_ip = (request.headers.get("cf-connecting-ip") or "").strip()
        if cf_ip:
            try:
                ipaddress.ip_address(cf_ip)
                return cf_ip
            except ValueError:
                pass
    real_ip = (request.headers.get("x-real-ip") or "").strip()
    if real_ip:
        try:
            ipaddress.ip_address(real_ip)
            return real_ip
        except ValueError:
            pass
    peer = request.client.host if request.client else "127.0.0.1"
    xff = (request.headers.get("x-forwarded-for") or "").strip()
    if xff and _is_safe_internal_ip(peer):
        parts = [p.strip() for p in xff.split(",") if p.strip()]
        if parts:
            cand = parts[-1]
            try:
                ipaddress.ip_address(cand)
                return cand
            except ValueError:
                pass
    return peer


def _classify_path(path: str) -> Optional[str]:
    low = path.lower()
    if any(low.startswith(p) for p in _EXEMPT_PREFIXES):
        return None
    if any(low.startswith(p) for p in _AUTH_PREFIXES):
        return "auth"
    if any(low.startswith(p) for p in _FORM_PREFIXES):
        return "public_form"
    if any(m in low for m in _EXPENSIVE_MARKERS):
        return "expensive"
    if low.startswith("/api/"):
        return "api"
    return None


def _inspect_waf(request: Request) -> Optional[str]:
    raw_path = request.url.path or ""
    raw_query = request.url.query or ""
    if len(raw_path) > _MAX_URI_LEN:
        return "oversized_uri"
    if len(raw_query) > _MAX_QUERY_LEN:
        return "oversized_query"
    target = unquote(unquote(f"{raw_path}?{raw_query}"))
    for rule_name, rx in _WAF_PATTERNS:
        if rx.search(target):
            return rule_name
    return None


async def _record_event(event: Dict[str, Any]) -> None:
    event["ts"] = int(time.time())
    with _mem_lock:
        _mem_events.appendleft(event)
    rc = _get_redis()
    if rc:
        try:
            await rc.lpush("ddos:events", json.dumps(event))
            await rc.ltrim("ddos:events", 0, _MAX_EVENTS - 1)
        except Exception:
            pass


async def _inc_stat(name: str) -> None:
    with _mem_lock:
        _mem_stats[name] = _mem_stats.get(name, 0) + 1
    rc = _get_redis()
    if rc:
        try:
            await rc.incr(f"ddos:stat:{name}")
        except Exception:
            pass


async def is_ip_banned(ip: str) -> Optional[str]:
    if not ip or ip in ("127.0.0.1", "::1"):
        return None
    rc = _get_redis()
    if rc:
        try:
            val = await rc.get(f"ddos:ban:{ip}")
            if val:
                return val.decode("utf-8") if isinstance(val, (bytes, bytearray)) else str(val)
            return None
        except Exception:
            pass
    now = time.time()
    with _mem_lock:
        rec = _mem_bans.get(ip)
        if rec:
            if now < rec[0]:
                return rec[1]
            _mem_bans.pop(ip, None)
    return None


async def ban_ip(ip: str, duration_sec: int, reason: str, manual: bool = False) -> Dict[str, Any]:
    if not manual and _is_safe_internal_ip(ip):
        return {"banned": False, "reason": "protected_internal_ip"}
    if ip in ("127.0.0.1", "::1"):
        return {"banned": False, "reason": "loopback_protected"}
    expires_at = int(time.time()) + int(duration_sec)
    meta = f"{reason}|{expires_at}"
    rc = _get_redis()
    if rc:
        try:
            await rc.setex(f"ddos:ban:{ip}", int(duration_sec), meta)
        except Exception:
            pass
    with _mem_lock:
        if len(_mem_bans) >= _MEM_MAX_KEYS:
            now = time.time()
            for k in [k for k, v in _mem_bans.items() if now >= v[0]][:256]:
                _mem_bans.pop(k, None)
        _mem_bans[ip] = (float(expires_at), meta)
    await _inc_stat("auto_bans_issued")
    await _record_event({"type": "MANUAL_BAN" if manual else "AUTO_BAN", "ip": ip, "duration_sec": duration_sec, "reason": reason})
    logger.warning("[DDoS Shield] BANNED ip=%s duration=%ss reason=%s", ip, duration_sec, reason)
    return {"banned": True, "ip": ip, "duration_sec": duration_sec, "expires_at": expires_at, "reason": reason}


async def unban_ip(ip: str) -> bool:
    removed = False
    rc = _get_redis()
    if rc:
        try:
            res = await rc.delete(f"ddos:ban:{ip}", f"ddos:strikes:{ip}")
            removed = bool(res)
        except Exception:
            pass
    with _mem_lock:
        if _mem_bans.pop(ip, None) is not None:
            removed = True
        _mem_strikes.pop(ip, None)
    await _record_event({"type": "MANUAL_UNBAN", "ip": ip})
    return removed


async def record_strike(ip: str, weight: int, reason: str, path: str = "") -> None:
    if _is_safe_internal_ip(ip):
        return
    if os.environ.get("TESTING") == "1" and os.environ.get("DDOS_TEST_ENFORCE") != "1":
        return
    strikes = 0
    rc = _get_redis()
    if rc:
        try:
            skey = f"ddos:strikes:{ip}"
            strikes = int(await rc.incrby(skey, int(weight)))
            if strikes == int(weight):
                await rc.expire(skey, _STRIKE_WINDOW_SEC)
        except Exception:
            strikes = 0
    if strikes == 0:
        now = time.monotonic()
        cutoff = now - _STRIKE_WINDOW_SEC
        with _mem_lock:
            dq = _mem_strikes.setdefault(ip, deque())
            while dq and dq[0][0] < cutoff:
                dq.popleft()
            dq.append((now, weight))
            strikes = sum(w for _, w in dq)
    if strikes >= _BAN_STRIKE_THRESHOLD:
        tier_idx = 0
        if rc:
            try:
                tkey = f"ddos:bantier:{ip}"
                cnt = int(await rc.incr(tkey))
                await rc.expire(tkey, 86400)
                tier_idx = min(cnt - 1, len(_BAN_TIERS_SEC) - 1)
            except Exception:
                tier_idx = 0
        else:
            now_e = time.time()
            with _mem_lock:
                prev = _mem_tier.get(ip)
                cnt = (prev[0] + 1) if (prev and now_e < prev[1]) else 1
                _mem_tier[ip] = (cnt, now_e + 86400)
                tier_idx = min(cnt - 1, len(_BAN_TIERS_SEC) - 1)
        await ban_ip(ip, _BAN_TIERS_SEC[tier_idx], f"{reason} (strikes={strikes}, path={path[:64]})")
        if rc:
            try:
                await rc.delete(f"ddos:strikes:{ip}")
            except Exception:
                pass
        with _mem_lock:
            _mem_strikes.pop(ip, None)


async def _check_rate_limit(bucket: str, ip: str, limit: int, window: int) -> Tuple[bool, int]:
    """Return (allowed, retry_after_sec)."""
    key = f"ddos:rl:{bucket}:{ip}"
    rc = _get_redis()
    if rc:
        try:
            pipe = rc.pipeline()
            pipe.incr(key)
            pipe.ttl(key)
            res = await pipe.execute()
            count = int(res[0] or 1)
            ttl = int(res[1] if res[1] is not None else -1)
            if count == 1 or ttl < 0:
                await rc.expire(key, window)
                ttl = window
            return (count <= limit, max(1, ttl))
        except Exception:
            pass
    now = time.monotonic()
    cutoff = now - window
    with _mem_lock:
        if len(_mem_rates) >= _MEM_MAX_KEYS and key not in _mem_rates:
            stale = [k for k, dq in _mem_rates.items() if not dq or dq[-1] < cutoff]
            for k in stale[:512]:
                _mem_rates.pop(k, None)
        dq = _mem_rates.setdefault(key, deque())
        while dq and dq[0] <= cutoff:
            dq.popleft()
        if len(dq) >= limit:
            retry = max(1, int(window - (now - dq[0])))
            return (False, retry)
        dq.append(now)
    return (True, 0)


async def ddos_shield_dispatch(request: Request, call_next):
    """Top-level ASGI/HTTP middleware protecting all endpoints & isolating attackers."""
    path = request.url.path or "/"
    testing_enforce = os.environ.get("DDOS_TEST_ENFORCE") == "1"
    is_testing = os.environ.get("TESTING") == "1" and not testing_enforce
    ip = get_true_client_ip(request)

    if not is_testing:
        ban_info = await is_ip_banned(ip)
        if ban_info:
            await _inc_stat("banned_blocked")
            return JSONResponse(
                status_code=403,
                content={"success": False, "detail": "Access temporarily blocked due to suspicious activity."},
                headers={"Retry-After": "900", "X-DDoS-Shield": "banned"},
            )

    if not is_testing and not path.startswith("/health") and not path.startswith("/api/health"):
        waf_hit = _inspect_waf(request)
        if waf_hit:
            await _inc_stat("waf_blocked")
            await _record_event({"type": "WAF_BLOCK", "ip": ip, "rule": waf_hit, "path": path[:120]})
            await record_strike(ip, 5, f"waf:{waf_hit}", path)
            return JSONResponse(
                status_code=403,
                content={"success": False, "detail": "Request blocked by security firewall."},
                headers={"X-DDoS-Shield": f"waf:{waf_hit}"},
            )

    bucket = _classify_path(path)
    if is_testing or bucket is None:
        return await call_next(request)

    limit, window = _CLASS_LIMITS[bucket]
    allowed, retry_after = await _check_rate_limit(bucket, ip, limit, window)
    if not allowed:
        await _inc_stat("rate_limited")
        await _record_event({"type": "RATE_LIMIT", "ip": ip, "bucket": bucket, "path": path[:120]})
        await record_strike(ip, 1, f"rate_limit:{bucket}", path)
        return JSONResponse(
            status_code=429,
            content={"success": False, "detail": "Too many requests. Please slow down and try again shortly."},
            headers={"Retry-After": str(retry_after), "X-DDoS-Shield": f"rl:{bucket}"},
        )

    if bucket == "expensive":
        try:
            await asyncio.wait_for(_expensive_semaphore.acquire(), timeout=0.5)
        except asyncio.TimeoutError:
            await _inc_stat("bulkhead_rejected")
            return JSONResponse(
                status_code=503,
                content={"success": False, "detail": "Server busy processing heavy requests. Please retry in a few seconds."},
                headers={"Retry-After": "3", "X-DDoS-Shield": "bulkhead"},
            )
        try:
            response = await call_next(request)
        finally:
            _expensive_semaphore.release()
    else:
        response = await call_next(request)

    if bucket == "auth" and response.status_code in (401, 403):
        await record_strike(ip, 2, f"auth_fail_{response.status_code}", path)

    return response


async def get_ddos_status() -> Dict[str, Any]:
    """Return live threat telemetry, active bans, and recent security events."""
    active_bans: List[Dict[str, Any]] = []
    events: List[Dict[str, Any]] = []
    stats = dict(_mem_stats)
    rc = _get_redis()
    if rc:
        try:
            cursor = 0
            keys: List[Any] = []
            while True:
                cursor, batch = await rc.scan(cursor=cursor, match="ddos:ban:*", count=100)
                keys.extend(batch)
                if cursor == 0 or len(keys) >= 200:
                    break
            for k in keys[:200]:
                ks = k.decode("utf-8") if isinstance(k, (bytes, bytearray)) else str(k)
                raw = await rc.get(k)
                ttl = await rc.ttl(k)
                val = raw.decode("utf-8") if isinstance(raw, (bytes, bytearray)) else str(raw or "")
                reason = val.split("|")[0] if "|" in val else val
                active_bans.append({"ip": ks.replace("ddos:ban:", "", 1), "reason": reason, "ttl_sec": max(0, int(ttl or 0))})
            raw_events = await rc.lrange("ddos:events", 0, 49)
            for ev in raw_events or []:
                s = ev.decode("utf-8") if isinstance(ev, (bytes, bytearray)) else str(ev)
                try:
                    events.append(json.loads(s))
                except Exception:
                    pass
            for sk in list(stats.keys()):
                sv = await rc.get(f"ddos:stat:{sk}")
                if sv is not None:
                    stats[sk] = max(stats[sk], int(sv))
        except Exception:
            pass
    if not active_bans:
        now = time.time()
        with _mem_lock:
            for ip, (exp, meta) in list(_mem_bans.items()):
                if now < exp:
                    active_bans.append({"ip": ip, "reason": meta.split("|")[0], "ttl_sec": int(exp - now)})
    if not events:
        with _mem_lock:
            events = list(_mem_events)[:50]
    return {
        "active_bans": active_bans,
        "active_ban_count": len(active_bans),
        "stats": stats,
        "recent_events": events,
        "limits_per_min": {k: v[0] for k, v in _CLASS_LIMITS.items()},
        "expensive_concurrency_cap": _EXPENSIVE_CONCURRENCY,
        "strike_threshold": _BAN_STRIKE_THRESHOLD,
        "ban_tiers_sec": list(_BAN_TIERS_SEC),
    }
