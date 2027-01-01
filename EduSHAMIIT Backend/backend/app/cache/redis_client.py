"""
Async Redis caching layer with institute-scoped cache keys.
Provides singleton Redis client, TTL caching, embedding cache,
and event-driven cache invalidation.
"""
import redis.asyncio as redis
import json
import os
import hashlib

import time as _time

_redis_client = None
_redis_retry_after = 0.0


def get_redis():
    """Get the singleton async Redis client (retries with 30s backoff on transient errors)."""
    global _redis_client, _redis_retry_after
    if _redis_client is not None:
        return _redis_client
    if _time.monotonic() < _redis_retry_after:
        return None

    try:
        redis_url = os.getenv("REDIS_URL", "redis://127.0.0.1:6379")
        if "localhost" in redis_url:
            redis_url = redis_url.replace("localhost", "127.0.0.1")

        ssl_params = {}
        if redis_url.startswith("rediss://"):
            ssl_params["ssl_cert_reqs"] = None

        redis_pass = os.getenv("REDIS_PASSWORD", "")
        if redis_pass and "@" not in redis_url:
            if redis_url.startswith("redis://"):
                redis_url = redis_url.replace("redis://", f"redis://:{redis_pass}@")
            elif redis_url.startswith("rediss://"):
                redis_url = redis_url.replace("rediss://", f"rediss://:{redis_pass}@")

        _redis_client = redis.from_url(
            redis_url,
            decode_responses=True,
            socket_timeout=2.0,
            socket_connect_timeout=2.0,
            **ssl_params
        )
    except Exception:
        _redis_retry_after = _time.monotonic() + 30.0
        return None
    return _redis_client


def get_pubsub_redis():
    """Return a dedicated async Redis client for long-lived Pub/Sub subscriptions (no socket_timeout)."""
    try:
        redis_url = os.getenv("REDIS_URL", "redis://127.0.0.1:6379")
        if "localhost" in redis_url:
            redis_url = redis_url.replace("localhost", "127.0.0.1")
        ssl_params = {}
        if redis_url.startswith("rediss://"):
            ssl_params["ssl_cert_reqs"] = None
        redis_pass = os.getenv("REDIS_PASSWORD", "")
        if redis_pass and "@" not in redis_url:
            if redis_url.startswith("redis://"):
                redis_url = redis_url.replace("redis://", f"redis://:{redis_pass}@")
            elif redis_url.startswith("rediss://"):
                redis_url = redis_url.replace("rediss://", f"rediss://:{redis_pass}@")
        return redis.from_url(
            redis_url,
            decode_responses=True,
            socket_timeout=None,
            socket_connect_timeout=3.0,
            health_check_interval=30,
            **ssl_params,
        )
    except Exception:
        return None


def cache_key(institute_id: str, resource: str, resource_id: str = "") -> str:
    """Generate institute-scoped cache key."""
    return f"{institute_id}:{resource}:{resource_id}"


async def get_cached(institute_id: str, resource: str, resource_id: str = ""):
    """Get cached data."""
    try:
        rc = get_redis()
        if not rc:
            return None
        key = cache_key(institute_id, resource, resource_id)
        data = await rc.get(key)
        return json.loads(data) if data else None
    except Exception:
        return None


async def set_cached(institute_id: str, resource: str, data: dict, resource_id: str = "", ttl: int = 300):
    """Set cached data with TTL. Default 300s (5 min)."""
    try:
        rc = get_redis()
        if not rc:
            return
        key = cache_key(institute_id, resource, resource_id)
        await rc.setex(key, ttl, json.dumps(data, default=str))
    except Exception:
        pass


async def invalidate_cache(institute_id: str, resource: str = "*"):
    """Invalidate cache for a institute/resource pattern."""
    try:
        rc = get_redis()
        if not rc:
            return
        pattern = f"{institute_id}:{resource}:*"
        async for key in rc.scan_iter(match=pattern):
            await rc.delete(key)
    except Exception:
        pass


async def get_json_key(key: str):
    """Fetch and decode JSON from an explicit Redis key cleanly."""
    if os.environ.get("TESTING") == "1":
        return None
    try:
        rc = get_redis()
        if not rc:
            return None
        raw = await rc.get(key)
        return json.loads(raw) if raw else None
    except Exception:
        return None


async def set_json_key(key: str, data, ttl: int = 60) -> None:
    """Serialize JSON to an explicit Redis key with TTL."""
    if os.environ.get("TESTING") == "1" or ttl <= 0:
        return
    try:
        rc = get_redis()
        if not rc:
            return
        await rc.setex(key, ttl, json.dumps(data, default=str))
    except Exception:
        pass


async def invalidate_prefix(prefix: str) -> None:
    """Delete all Redis keys matching `prefix*` safely."""
    if os.environ.get("TESTING") == "1":
        return
    try:
        rc = get_redis()
        if not rc:
            return
        keys = [k async for k in rc.scan_iter(match=f"{prefix}*", count=200)]
        if keys:
            await rc.delete(*keys)
    except Exception:
        pass


async def invalidate_specific(institute_id: str, resource: str, resource_id: str):
    """Invalidate a specific cache key."""
    try:
        rc = get_redis()
        if not rc:
            return
        key = cache_key(institute_id, resource, resource_id)
        await rc.delete(key)
    except Exception:
        pass


# ---------------------------------------------------------------------------
# Embedding Cache (RAG) — cached separately to avoid interfering with
# tool calling / internet research results
# ---------------------------------------------------------------------------

def _embedding_hash(text: str) -> str:
    """Generate a hash for embedding cache key."""
    return hashlib.md5(text.encode("utf-8")).hexdigest()


async def get_embedding_cache(institute_id: str, text: str):
    """
    Get cached embedding for a text chunk.
    Returns None if not found (caller should generate embedding).
    """
    try:
        rc = get_redis()
        if not rc:
            return None
        h = _embedding_hash(text)
        key = f"{institute_id}:embeddings:{h}"
        data = await rc.get(key)
        return json.loads(data) if data else None
    except Exception:
        return None


async def set_embedding_cache(institute_id: str, text: str, embedding_data: dict, ttl: int = 86400):
    """
    Cache embedding data for a text chunk.
    Default TTL is 24h. Does NOT cache results from tool calls
    or internet research — those produce unique responses per call.
    Pass ttl=0 to skip caching (used for dynamic queries).
    """
    if ttl <= 0:
        return
    try:
        rc = get_redis()
        if not rc:
            return
        h = _embedding_hash(text)
        key = f"{institute_id}:embeddings:{h}"
        await rc.setex(key, ttl, json.dumps(embedding_data, default=str))
    except Exception:
        pass


async def invalidate_embedding_cache(institute_id: str):
    """Invalidate all embedding caches for an institute."""
    await invalidate_cache(institute_id, "embeddings")


# ---------------------------------------------------------------------------
# Event-driven cache invalidation helpers
# When a resource is updated (e.g. profile, homework), call these
# to clear related caches without waiting for TTL expiry.
# ---------------------------------------------------------------------------

async def on_profile_updated(institute_id: str, user_id: str):
    """Called when a profile is updated — invalidate related caches."""
    await invalidate_specific(institute_id, "profiles", user_id)
    await invalidate_cache(institute_id, "teacher_*")
    await invalidate_cache(institute_id, "student_*")


async def on_homework_changed(institute_id: str):
    """Called when homework is created/updated/deleted."""
    await invalidate_cache(institute_id, "homework:*")


async def on_attendance_marked(institute_id: str):
    """Called when attendance is marked."""
    await invalidate_cache(institute_id, "attendance:*")


async def on_results_changed(institute_id: str, class_id: str = None):
    """Called when results are added/updated/deleted."""
    await invalidate_cache(institute_id, "teacher_gradebook*")
    if class_id:
        await invalidate_cache(institute_id, f"results:{class_id}")


async def on_fees_updated(institute_id: str):
    """Called when fees/payments are updated."""
    await invalidate_cache(institute_id, "fees:*")


async def on_course_progress_changed(institute_id: str, student_id: str = None):
    """Called when course progress is updated."""
    await invalidate_cache(institute_id, "course_progress:*")
    if student_id:
        await invalidate_specific(institute_id, "course_progress", student_id)


async def on_notice_changed(institute_id: str):
    """Called when notices are created/updated/deleted."""
    await invalidate_cache(institute_id, "notices:*")


async def on_live_class_changed(institute_id: str, teacher_id: str = None):
    """Called when live class status changes."""
    await invalidate_cache(institute_id, "teacher_live_classes:*")
    if teacher_id:
        await invalidate_specific(institute_id, "live_class_status", teacher_id)


async def invalidate_student_achievements(institute_id: str, student_id: str):
    """Invalidate achievements cache for a student."""
    try:
        rc = get_redis()
        if not rc:
            return
        pattern = f"{institute_id}:student_achievements:{student_id}:*"
        async for key in rc.scan_iter(match=pattern):
            await rc.delete(key)
    except Exception:
        pass


async def get_json_key(key: str):
    """Fetch and decode JSON from an explicit Redis key cleanly."""
    if os.environ.get("TESTING") == "1":
        return None
    try:
        rc = get_redis()
        if not rc:
            return None
        raw = await rc.get(key)
        return json.loads(raw) if raw else None
    except Exception:
        return None


async def set_json_key(key: str, data, ttl: int = 60) -> None:
    """Serialize JSON to an explicit Redis key with TTL."""
    if os.environ.get("TESTING") == "1" or ttl <= 0:
        return
    try:
        rc = get_redis()
        if not rc:
            return
        await rc.setex(key, ttl, json.dumps(data, default=str))
    except Exception:
        pass


async def invalidate_prefix(prefix: str) -> None:
    """Delete all Redis keys matching `prefix*` safely."""
    if os.environ.get("TESTING") == "1":
        return
    try:
        rc = get_redis()
        if not rc:
            return
        keys = [k async for k in rc.scan_iter(match=f"{prefix}*", count=200)]
        if keys:
            await rc.delete(*keys)
    except Exception:
        pass