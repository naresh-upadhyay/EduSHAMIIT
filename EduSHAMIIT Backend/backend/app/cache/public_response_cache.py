"""
Public Response Cache Helper (24h L1 In-Process + L2 Redis + ETag / 304)
========================================================================
Eliminates repeated DB/SP hits from bots, crawlers, and public visitors on
read-only public endpoints across multi-tenant EduSHAMIIT domains while
providing instant prefix invalidation when admins/partners publish updates.
"""

from __future__ import annotations

import hashlib
import json
import os
import time
from typing import Any, Awaitable, Callable, Dict, Optional, Tuple

from fastapi import Request, Response
from fastapi.responses import JSONResponse

from app.cache.redis_client import get_redis

_MEM_CACHE: Dict[str, Tuple[bytes, str, float]] = {}
_CACHE_CONTROL_HEADER = "public, max-age=3600, s-maxage=86400, stale-while-revalidate=86400"
PUBLIC_CACHE_TTL_SECONDS = 86400


def _cache_enabled() -> bool:
    if os.environ.get("TESTING") == "1" and os.environ.get("ALLOW_PUBLIC_CACHE_IN_TEST") != "1":
        return False
    return True


def _compute_etag(raw_bytes: bytes) -> str:
    digest = hashlib.sha1(raw_bytes).hexdigest()[:20]
    return f'W/"{digest}"'


def _etag_matches(request: Optional[Request], etag: str) -> bool:
    if request is None:
        return False
    inm = (request.headers.get("if-none-match") or "").strip()
    if not inm:
        return False
    return inm == "*" or etag in inm or etag.replace("W/", "") in inm


def _cache_headers(etag: str, status_tag: str, max_age: int = PUBLIC_CACHE_TTL_SECONDS) -> Dict[str, str]:
    cc = (
        _CACHE_CONTROL_HEADER
        if max_age == PUBLIC_CACHE_TTL_SECONDS
        else f"public, max-age={min(max_age, 3600)}, s-maxage={max_age}, stale-while-revalidate={max_age}"
    )
    return {
        "Cache-Control": cc,
        "ETag": etag,
        "X-Edu-Public-Cache": status_tag,
    }


async def get_or_build_public_json(
    cache_key: str,
    builder: Callable[[], Awaitable[Dict[str, Any]]],
    *,
    request: Optional[Request] = None,
    mem_ttl: int = 300,
    redis_ttl: int = PUBLIC_CACHE_TTL_SECONDS,
) -> Response:
    """Return a cached JSON response (L1 mem -> L2 Redis -> builder) with ETag/304."""
    now = time.monotonic()

    if _cache_enabled():
        mem_entry = _MEM_CACHE.get(cache_key)
        if mem_entry and mem_entry[2] > now:
            raw_bytes, etag, _ = mem_entry
            if _etag_matches(request, etag):
                return Response(status_code=304, headers=_cache_headers(etag, "HIT-MEM", redis_ttl))
            return Response(content=raw_bytes, media_type="application/json", headers=_cache_headers(etag, "HIT-MEM", redis_ttl))

        try:
            rc = get_redis()
            if rc is not None:
                cached = await rc.get(cache_key)
                if cached:
                    raw_bytes = cached.encode("utf-8") if isinstance(cached, str) else bytes(cached)
                    etag = _compute_etag(raw_bytes)
                    _MEM_CACHE[cache_key] = (raw_bytes, etag, now + min(mem_ttl, redis_ttl))
                    if _etag_matches(request, etag):
                        return Response(status_code=304, headers=_cache_headers(etag, "HIT-REDIS", redis_ttl))
                    return Response(
                        content=raw_bytes,
                        media_type="application/json",
                        headers=_cache_headers(etag, "HIT-REDIS", redis_ttl),
                    )
        except Exception:
            pass

    payload = await builder()
    raw_bytes = json.dumps(payload, default=str, separators=(",", ":")).encode("utf-8")
    etag = _compute_etag(raw_bytes)

    if _cache_enabled():
        _MEM_CACHE[cache_key] = (raw_bytes, etag, now + min(mem_ttl, redis_ttl))
        if len(_MEM_CACHE) > 2500:
            oldest = sorted(_MEM_CACHE.items(), key=lambda kv: kv[1][2])[:500]
            for k, _ in oldest:
                _MEM_CACHE.pop(k, None)
        try:
            rc = get_redis()
            if rc is not None:
                await rc.setex(cache_key, redis_ttl, raw_bytes.decode("utf-8"))
        except Exception:
            pass

    if _etag_matches(request, etag):
        return Response(status_code=304, headers=_cache_headers(etag, "MISS", redis_ttl))
    return JSONResponse(content=payload, headers=_cache_headers(etag, "MISS", redis_ttl))


async def invalidate_public_prefix(prefix: str = "pub_edu:") -> int:
    """Clear L1 memory cache and matching L2 Redis keys cleanly on CMS updates."""
    removed = 0
    for k in list(_MEM_CACHE.keys()):
        if not prefix or k.startswith(prefix):
            _MEM_CACHE.pop(k, None)
            removed += 1
    try:
        rc = get_redis()
        if rc is not None:
            pattern = f"{prefix}*" if prefix else "pub_edu:*"
            async for key in rc.scan_iter(match=pattern):
                await rc.delete(key)
                removed += 1
    except Exception:
        pass
    return removed
