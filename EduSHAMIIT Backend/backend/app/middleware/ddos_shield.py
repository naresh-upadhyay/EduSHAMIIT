"""
Real-Time DDoS Shield, WAF Probe Blocker, Concurrency Bulkhead & Auto-Ban Engine (v4 Hardened).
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

_BAN_STRIKE_THRESHOLD = int(os.getenv("DDOS_BAN_STRIKE_THRESHOLD", "12"))
_STRIKE_WINDOW_SEC = int(os.getenv("DDOS_STRIKE_WINDOW_SEC", "900"))
_BAN_TIERS_SEC = (900, 7200, 86400)
_EXPENSIVE_CONCURRENCY = int(os.getenv("DDOS_EXPENSIVE_CONCURRENCY", "20"))
_MAX_URI_LEN = 2048
_MAX_QUERY_LEN = 1024
_MAX_EVENTS = 200
_TRUST_CLOUDFLARE = os.getenv("TRUST_CLOUDFLARE", "0").strip().lower() in ("1", "true", "yes")

_LUA_FIXED_WINDOW = """
local c = redis.call('INCR', KEYS[1])
if c == 1 then redis.call('EXPIRE', KEYS[1], tonumber(ARGV[1])) end
local t = redis.call('TTL', KEYS[1])
if t < 0 then redis.call('EXPIRE', KEYS[1], tonumber(ARGV[1])); t = tonumber(ARGV[1]) end
return {c, t}
"""
_LUA_INCRBY_EXPIRE = """
local c = redis.call('INCRBY', KEYS[1], tonumber(ARGV[2]))
local t = redis.call('TTL', KEYS[1])
if t < 0 then redis.call('EXPIRE', KEYS[1], tonumber(ARGV[1])) end
return c
"""

_CLASS_LIMITS: Dict[str, Tuple[int, int]] = {
    "auth": (int(os.getenv("DDOS_LIMIT_AUTH_PER_MIN", "40")), 60),
    "public_form": (int(os.getenv("DDOS_LIMIT_FORM_PER_MIN", "30")), 60),
    "expensive": (int(os.getenv("DDOS_LIMIT_EXPENSIVE_PER_MIN", "60")), 60),
    "api": (int(os.getenv("DDOS_LIMIT_API_PER_MIN", "600")), 60),
}

# Strictly unauthenticated credential/OTP/MFA/reset/invite endpoints only —
# NEVER put authenticated admin/profile routes (/api/auth/users, /api/auth/me, /my-institute) here!
_AUTH_PREFIXES = (
    "/api/auth/login",
    "/api/auth/verify-mfa",
    "/api/auth/mfa-verify",
    "/api/auth/mfa/verify",
    "/api/auth/send-login-otp",
    "/api/auth/verify-login-otp",
    "/api/auth/forgot-password",
    "/api/auth/reset-password",
    "/api/auth/send-otp",
    "/api/auth/verify-otp",
    "/api/auth/register",
    "/api/auth/activate-invite",
    "/api/auth/accept-invite",
    "/api/v1/auth/login",
    "/api/v1/auth/verify-mfa",
    "/api/v1/auth/mfa-verify",
    "/api/v1/auth/mfa/verify",
    "/api/v1/auth/send-login-otp",
    "/api/v1/auth/verify-login-otp",
    "/api/v1/auth/forgot-password",
    "/api/v1/auth/reset-password",
    "/api/v1/auth/send-otp",
    "/api/v1/auth/verify-otp",
    "/api/v1/auth/register",
    "/api/v1/auth/activate-invite",
    "/api/v1/auth/accept-invite",
    "/api/platform/auth/login",
    "/api/platform/auth/verify-mfa",
    "/api/platform/auth/send-login-otp",
    "/api/platform/auth/verify-login-otp",
    "/api/platform/auth/forgot-password",
    "/api/platform/auth/reset-password",
    "/api/platform/auth/register",
    "/api/platform/auth/accept-invite",
    "/api/platform/auth/activate-invite",
    "/api/v1/platform/auth/login",
    "/api/v1/platform/auth/verify-mfa",
    "/api/v1/platform/auth/send-login-otp",
    "/api/v1/platform/auth/verify-login-otp",
    "/api/v1/platform/auth/forgot-password",
    "/api/v1/platform/auth/reset-password",
    "/api/v1/platform/auth/register",
    "/api/v1/platform/auth/accept-invite",
    "/api/v1/platform/auth/activate-invite",
    "/api/platform/compat/auth/login",
    "/api/platform/compat/auth/verify-mfa",
    "/api/platform/compat/auth/send-login-otp",
    "/api/platform/compat/auth/verify-login-otp",
    "/api/platform/compat/auth/forgot-password",
    "/api/platform/compat/auth/reset-password",
)
_OTP_OR_MFA_MARKERS = ("/otp/", "/mfa/", "/two-factor/", "/reset-password", "/verify-otp", "/verify-login-otp")
_FORM_PREFIXES = (
    "/api/contact",
    "/api/public/contact",
    "/api/enquiry",
    "/api/public/forms/",
    "/api/v1/public/forms/",
    "/api/public/newsletter/",
    "/api/v1/public/newsletter/",
    "/api/public/admission-applications",
    "/api/v1/public/admission-applications",
    "/api/public/application-tracking",
    "/api/v1/public/application-tracking",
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
    "/api/internal/hub/webhooks",
    "/.well-known/",
)

_WAF_PATTERNS: List[Tuple[str, re.Pattern[str]]] = [
    ("path_traversal", re.compile(r"(\.\./|\.\.\\|%2e%2e|%252e%252e|/etc/passwd|/proc/self)", re.I)),
    ("null_byte", re.compile(r"(\x00|%00)")),
    ("sensitive_file_scan", re.compile(r"(^|/)(\.env|\.git|\.svn|\.vscode|\.idea|\.htaccess|\.htpasswd|\.aws|wp-admin|wp-login\.php|wp-content|wp-includes|xmlrpc\.php|phpmyadmin|vendor/phpunit|actuator|debug/default)(/|$|\?)", re.I)),
    ("sqli_probe", re.compile(r"(\bunion\s+(all\s+)?select\b|\binformation_schema\b|\bwaitfor\s+delay\b|\bbenchmark\s*\(|\bsleep\s*\(\s*\d|\bdrop\s+table\b|;\s*--\s*$)", re.I)),
    ("jndi_log4shell", re.compile(r"\$\{\s*(jndi|ldap|rmi|dns)\s*:", re.I)),
    ("xss_probe", re.compile(r"(<\s*script\b|javascript\s*:|onerror\s*=|onload\s*=)", re.I)),
    ("cmd_injection", re.compile(r"(;\s*(cat|ls|id|whoami|uname|wget|curl|nc|bash|sh|rm\s+-rf)\b|\|\s*(sh|bash)\b|cmd\.exe)", re.I)),
]

_SAFE_NETWORKS = (
    ipaddress.ip_network("127.0.0.0/8"),
    ipaddress.ip_network("10.0.0.0/8"),
    ipaddress.ip_network("172.16.0.0/12"),
    ipaddress.ip_network("192.168.0.0/16"),
    ipaddress.ip_network("::1/128"),
    ipaddress.ip_network("fc00::/7"),
)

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
_last_redis_err_log = 0.0


def _log_redis_err(op: str, exc: Exception) -> None:
    global _last_redis_err_log
    now = time.monotonic()
    if now - _last_redis_err_log > 60.0:
        _last_redis_err_log = now
        logger.warning("[DDoS Shield] Redis %s unavailable (using bounded memory fallback): %s", op, exc)


def _get_redis():
    try:
        from app.cache.redis_client import get_redis
        return get_redis()
    except Exception as exc:
        _log_redis_err("connect", exc)
        return None


def _is_safe_internal_ip(ip_str: str) -> bool:
    try:
        addr = ipaddress.ip_address(ip_str)
        return any(addr in net for net in _SAFE_NETWORKS)
    except ValueError:
        return True


def _normalize_ip_key(ip_str: str) -> str:
    try:
        addr = ipaddress.ip_address(ip_str)
        if isinstance(addr, ipaddress.IPv6Address):
            return str(ipaddress.ip_network(f"{addr}/64", strict=False))
        return str(addr)
    except ValueError:
        return ip_str


def _evict_dict_if_full(d: Dict[str, Any], is_stale_fn) -> None:
    if len(d) < _MEM_MAX_KEYS:
        return
    for k in [k for k, v in d.items() if is_stale_fn(v)][:512]:
        d.pop(k, None)
    if len(d) >= _MEM_MAX_KEYS:
        for k in list(d.keys())[:256]:
            d.pop(k, None)


def get_true_client_ip(request: Request) -> str:
    peer = request.client.host if request.client else "127.0.0.1"
    if not _is_safe_internal_ip(peer):
        return peer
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
    xff = (request.headers.get("x-forwarded-for") or "").strip()
    if xff:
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
    target = f"{raw_path}?{raw_query}"
    for _ in range(3):
        decoded = unquote(target)
        if decoded == target:
            break
        target = decoded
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
        except Exception as exc:
            _log_redis_err("lpush", exc)


async def _inc_stat(name: str) -> None:
    with _mem_lock:
        _mem_stats[name] = _mem_stats.get(name, 0) + 1
    rc = _get_redis()
    if rc:
        try:
            await rc.incr(f"ddos:stat:{name}")
        except Exception as exc:
            _log_redis_err("incr", exc)


async def is_ip_banned(ip: str) -> Optional[Tuple[str, int]]:
    if not ip or _is_safe_internal_ip(ip):
        return None
    key_ip = _normalize_ip_key(ip)
    rc = _get_redis()
    if rc:
        try:
            pipe = rc.pipeline()
            pipe.get(f"ddos:ban:{key_ip}")
            pipe.ttl(f"ddos:ban:{key_ip}")
            val, ttl = await pipe.execute()
            if val:
                reason = val.decode("utf-8") if isinstance(val, (bytes, bytearray)) else str(val)
                return (reason.split("|")[0], max(1, int(ttl or 900)))
            return None
        except Exception as exc:
            _log_redis_err("ban_check", exc)
    now = time.time()
    with _mem_lock:
        rec = _mem_bans.get(key_ip)
        if rec:
            if now < rec[0]:
                return (rec[1].split("|")[0], max(1, int(rec[0] - now)))
            _mem_bans.pop(key_ip, None)
    return None


async def ban_ip(ip: str, duration_sec: int, reason: str, manual: bool = False) -> Dict[str, Any]:
    try:
        ipaddress.ip_address(ip)
    except ValueError:
        return {"banned": False, "reason": "invalid_ip"}
    if _is_safe_internal_ip(ip):
        return {"banned": False, "reason": "protected_internal_ip"}
    key_ip = _normalize_ip_key(ip)
    dur = max(60, min(int(duration_sec), 86400 * 30))
    expires_at = int(time.time()) + dur
    meta = f"{reason[:180]}|{expires_at}"
    rc = _get_redis()
    if rc:
        try:
            await rc.setex(f"ddos:ban:{key_ip}", dur, meta)
        except Exception as exc:
            _log_redis_err("ban_set", exc)
    now = time.time()
    with _mem_lock:
        _evict_dict_if_full(_mem_bans, lambda v: now >= v[0])
        _mem_bans[key_ip] = (float(expires_at), meta)
    await _inc_stat("auto_bans_issued")
    await _record_event({"type": "MANUAL_BAN" if manual else "AUTO_BAN", "ip": key_ip, "duration_sec": dur, "reason": reason[:180]})
    logger.warning("[DDoS Shield] BANNED ip=%s duration=%ss reason=%s", key_ip, dur, reason[:180])
    return {"banned": True, "ip": key_ip, "duration_sec": dur, "expires_at": expires_at, "reason": reason[:180]}


async def unban_ip(ip: str) -> bool:
    key_ip = ip if "/" in ip else _normalize_ip_key(ip)
    removed = False
    rc = _get_redis()
    if rc:
        try:
            res = await rc.delete(f"ddos:ban:{key_ip}", f"ddos:strikes:{key_ip}", f"ddos:bantier:{key_ip}")
            removed = bool(res)
        except Exception as exc:
            _log_redis_err("unban", exc)
    with _mem_lock:
        if _mem_bans.pop(key_ip, None) is not None:
            removed = True
        _mem_strikes.pop(key_ip, None)
        _mem_tier.pop(key_ip, None)
    await _record_event({"type": "MANUAL_UNBAN", "ip": key_ip})
    return removed


async def record_strike(ip: str, weight: int, reason: str, path: str = "") -> None:
    if _is_safe_internal_ip(ip):
        return
    if os.environ.get("TESTING") == "1" and os.environ.get("DDOS_TEST_ENFORCE") != "1":
        return
    key_ip = _normalize_ip_key(ip)
    strikes = 0
    rc = _get_redis()
    if rc:
        try:
            strikes = int(await rc.eval(_LUA_INCRBY_EXPIRE, 1, f"ddos:strikes:{key_ip}", _STRIKE_WINDOW_SEC, int(weight)))
        except Exception as exc:
            _log_redis_err("strike", exc)
            strikes = 0
    if strikes == 0:
        now = time.monotonic()
        cutoff = now - _STRIKE_WINDOW_SEC
        with _mem_lock:
            _evict_dict_if_full(_mem_strikes, lambda dq: not dq or dq[-1][0] < cutoff)
            dq = _mem_strikes.setdefault(key_ip, deque())
            while dq and dq[0][0] < cutoff:
                dq.popleft()
            dq.append((now, int(weight)))
            strikes = sum(w for _, w in dq)
    if strikes >= _BAN_STRIKE_THRESHOLD:
        lock_ok = True
        if rc:
            try:
                lock_ok = bool(await rc.set(f"ddos:banlock:{key_ip}", "1", nx=True, ex=10))
            except Exception as exc:
                _log_redis_err("banlock", exc)
        if not lock_ok:
            return
        tier_idx = 0
        if rc:
            try:
                cnt = int(await rc.eval(_LUA_INCRBY_EXPIRE, 1, f"ddos:bantier:{key_ip}", 86400, 1))
                tier_idx = min(cnt - 1, len(_BAN_TIERS_SEC) - 1)
                await rc.delete(f"ddos:strikes:{key_ip}")
            except Exception as exc:
                _log_redis_err("bantier", exc)
        else:
            now_e = time.time()
            with _mem_lock:
                _evict_dict_if_full(_mem_tier, lambda v: now_e >= v[1])
                prev = _mem_tier.get(key_ip)
                cnt = (prev[0] + 1) if (prev and now_e < prev[1]) else 1
                _mem_tier[key_ip] = (cnt, now_e + 86400)
                tier_idx = min(cnt - 1, len(_BAN_TIERS_SEC) - 1)
        with _mem_lock:
            _mem_strikes.pop(key_ip, None)
        await ban_ip(ip, _BAN_TIERS_SEC[tier_idx], f"{reason} (strikes={strikes}, path={path[:64]})")


async def _check_rate_limit(bucket: str, ip: str, limit: int, window: int) -> Tuple[bool, int]:
    key = f"ddos:rl:{bucket}:{_normalize_ip_key(ip)}"
    rc = _get_redis()
    if rc:
        try:
            count, ttl = await rc.eval(_LUA_FIXED_WINDOW, 1, key, window)
            return (int(count) <= limit, max(1, int(ttl)))
        except Exception as exc:
            _log_redis_err("ratelimit", exc)
    now = time.monotonic()
    cutoff = now - window
    with _mem_lock:
        _evict_dict_if_full(_mem_rates, lambda dq: not dq or dq[-1] < cutoff)
        dq = _mem_rates.setdefault(key, deque())
        while dq and dq[0] <= cutoff:
            dq.popleft()
        if len(dq) >= limit:
            retry = max(1, int(window - (now - dq[0])))
            return (False, retry)
        dq.append(now)
    return (True, 0)


async def ddos_shield_dispatch(request: Request, call_next):
    path = request.url.path or "/"
    if path in ("/health", "/api/health"):
        return await call_next(request)

    testing_enforce = os.environ.get("DDOS_TEST_ENFORCE") == "1"
    is_testing = os.environ.get("TESTING") == "1" and not testing_enforce
    ip = get_true_client_ip(request)

    if not is_testing:
        ban_info = await is_ip_banned(ip)
        if ban_info:
            _, rem_ttl = ban_info
            await _inc_stat("banned_blocked")
            return JSONResponse(
                status_code=403,
                content={"success": False, "detail": "Access temporarily blocked due to suspicious activity."},
                headers={"Retry-After": str(rem_ttl), "X-DDoS-Shield": "banned"},
            )

        waf_hit = _inspect_waf(request)
        if waf_hit:
            await _inc_stat("waf_blocked")
            await _record_event({"type": "WAF_BLOCK", "ip": _normalize_ip_key(ip), "rule": waf_hit, "path": path[:120]})
            await record_strike(ip, 6, f"waf:{waf_hit}", path)
            return JSONResponse(
                status_code=403,
                content={"success": False, "detail": "Request blocked by security firewall."},
                headers={"X-DDoS-Shield": "blocked"},
            )

    bucket = _classify_path(path)
    if is_testing or bucket is None:
        return await call_next(request)

    limit, window = _CLASS_LIMITS[bucket]
    allowed, retry_after = await _check_rate_limit(bucket, ip, limit, window)
    if not allowed:
        await _inc_stat("rate_limited")
        await _record_event({"type": "RATE_LIMIT", "ip": _normalize_ip_key(ip), "bucket": bucket, "path": path[:120]})
        # Only accumulate auto-ban strikes on auth brute-force bursts — never lock out real users
        # or shared school/office NAT IPs for brief normal API/export traffic spikes.
        if bucket == "auth":
            await record_strike(ip, 2, f"rate_limit:{bucket}", path)
        return JSONResponse(
            status_code=429,
            content={"success": False, "detail": "Too many requests. Please slow down and try again shortly."},
            headers={"Retry-After": str(retry_after), "X-DDoS-Shield": "rate_limit"},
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

    if bucket == "auth":
        low = path.lower()
        if response.status_code == 401 or (response.status_code == 400 and any(m in low for m in _OTP_OR_MFA_MARKERS)):
            await record_strike(ip, 2, f"auth_fail_{response.status_code}", path)

    return response


async def get_ddos_status() -> Dict[str, Any]:
    active_bans: List[Dict[str, Any]] = []
    events: List[Dict[str, Any]] = []
    stats = dict(_mem_stats)
    redis_ok = False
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
            keys = keys[:200]
            if keys:
                pipe = rc.pipeline()
                for k in keys:
                    pipe.get(k)
                    pipe.ttl(k)
                results = await pipe.execute()
                for idx, k in enumerate(keys):
                    ks = k.decode("utf-8") if isinstance(k, (bytes, bytearray)) else str(k)
                    raw = results[idx * 2]
                    ttl = results[idx * 2 + 1]
                    val = raw.decode("utf-8") if isinstance(raw, (bytes, bytearray)) else str(raw or "")
                    reason = val.split("|")[0] if "|" in val else val
                    active_bans.append({"ip": ks.replace("ddos:ban:", "", 1), "reason": reason, "ttl_sec": max(0, int(ttl or 0))})
            stat_keys = list(stats.keys())
            pipe2 = rc.pipeline()
            pipe2.lrange("ddos:events", 0, 49)
            for sk in stat_keys:
                pipe2.get(f"ddos:stat:{sk}")
            res2 = await pipe2.execute()
            for ev in res2[0] or []:
                s = ev.decode("utf-8") if isinstance(ev, (bytes, bytearray)) else str(ev)
                try:
                    events.append(json.loads(s))
                except Exception:
                    pass
            for i, sk in enumerate(stat_keys):
                sv = res2[i + 1]
                if sv is not None:
                    stats[sk] = max(stats[sk], int(sv))
            redis_ok = True
        except Exception as exc:
            _log_redis_err("status", exc)
    if not redis_ok:
        now = time.time()
        with _mem_lock:
            for ip, (exp, meta) in list(_mem_bans.items()):
                if now < exp:
                    active_bans.append({"ip": ip, "reason": meta.split("|")[0], "ttl_sec": int(exp - now)})
            events = list(_mem_events)[:50]
    return {
        "redis_connected": redis_ok,
        "active_bans": active_bans,
        "active_ban_count": len(active_bans),
        "stats": stats,
        "recent_events": events,
        "limits_per_min": {k: v[0] for k, v in _CLASS_LIMITS.items()},
        "expensive_concurrency_cap": _EXPENSIVE_CONCURRENCY,
        "strike_threshold": _BAN_STRIKE_THRESHOLD,
        "ban_tiers_sec": list(_BAN_TIERS_SEC),
    }
