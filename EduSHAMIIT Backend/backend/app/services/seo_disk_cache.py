"""
Static Disk Snapshot Cache for SEO Bot SSR HTML, XML Feeds & Public JSON
========================================================================
Allows Nginx to serve crawler SSR HTML (`/__seo_ssr__`), `/robots.txt`,
`/sitemap.xml`, and `/rss.xml` directly via `try_files` + `sendfile` in <1ms
with zero FastAPI/Redis/PostgreSQL load.

Snapshots live up to 24 hours (`PUBLIC_CACHE_TTL_SECONDS = 86400`) and are
atomically unlinked/refreshed immediately on any CMS publish or manual purge.
"""

from __future__ import annotations

import logging
import os
import re
import shutil
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional

logger = logging.getLogger(__name__)

PUBLIC_CACHE_TTL_SECONDS = 86400  # 24 hours
PUBLIC_CACHE_CONTROL = "public, max-age=3600, s-maxage=86400, stale-while-revalidate=86400"

_SAFE_HOST_RE = re.compile(r"^[a-z0-9.-]{1,253}$")
_SAFE_SEG_RE = re.compile(r"[^a-zA-Z0-9._%-]+")

_STATE: Dict[str, Any] = {
    "last_purged_at": None,
    "last_warmed_at": None,
    "last_purge_cleared": 0,
}


def get_disk_cache_root() -> Path:
    raw = (os.getenv("SEO_DISK_CACHE_DIR") or "/var/cache/seo_html").strip()
    p = Path(raw)
    try:
        p.mkdir(parents=True, exist_ok=True)
        probe = p / ".write_probe"
        probe.touch(exist_ok=True)
        probe.unlink(missing_ok=True)
        return p
    except Exception:
        fallback = Path(tempfile.gettempdir()) / "edushamiit_seo_cache"
        fallback.mkdir(parents=True, exist_ok=True)
        return fallback


def sanitize_host(raw: Optional[str]) -> str:
    h = (raw or "").strip().lower()
    if "://" in h:
        h = h.split("://", 1)[1]
    h = h.split("/", 1)[0].split("?", 1)[0].split(":", 1)[0].strip().rstrip(".")
    if not h or ".." in h or not _SAFE_HOST_RE.match(h):
        return "default"
    return h


def snapshot_path_for(host: Optional[str], kind: str, route_path: str = "/") -> Path:
    root = get_disk_cache_root()
    safe_h = sanitize_host(host)
    base = root / safe_h
    if kind == "robots":
        return base / "robots.txt"
    if kind == "sitemap":
        return base / "sitemap.xml"
    if kind == "rss":
        return base / "rss.xml"
    if kind == "indexnow":
        return base / "indexnow-key.txt"
    if kind == "api":
        name = _SAFE_SEG_RE.sub("_", (route_path or "bootstrap").strip("/")) or "bootstrap"
        if not name.endswith(".json"):
            name = f"{name}.json"
        return base / "__api__" / name

    # kind == "ssr"
    clean = (route_path or "/").split("?", 1)[0].strip("/")
    if not clean:
        return base / "__ssr__" / "index.html"
    segs = [_SAFE_SEG_RE.sub("-", s) for s in clean.split("/") if s and s not in (".", "..")]
    if not segs:
        return base / "__ssr__" / "index.html"
    return base.joinpath("__ssr__", *segs, "index.html")


def _disk_cache_enabled() -> bool:
    if os.environ.get("TESTING") == "1" and os.environ.get("ALLOW_SEO_DISK_CACHE_IN_TEST") != "1":
        return False
    return True


def write_snapshot(
    host: Optional[str],
    kind: str,
    content: str | bytes,
    route_path: str = "/",
) -> bool:
    """Atomically write an HTML/XML/JSON snapshot so Nginx never sees a partial file."""
    if not _disk_cache_enabled():
        return False
    try:
        target = snapshot_path_for(host, kind, route_path=route_path)
        target.parent.mkdir(parents=True, exist_ok=True)
        raw_bytes = content.encode("utf-8") if isinstance(content, str) else content
        fd, tmp_name = tempfile.mkstemp(prefix=".snap_", dir=str(target.parent))
        try:
            with os.fdopen(fd, "wb") as f:
                f.write(raw_bytes)
            os.chmod(tmp_name, 0o644)
            os.replace(tmp_name, target)
        finally:
            if os.path.exists(tmp_name):
                try:
                    os.unlink(tmp_name)
                except OSError:
                    pass
        return True
    except Exception as exc:
        logger.debug("[seo_disk_cache] write_snapshot skipped: %s", exc)
        return False


def purge_snapshots(host: Optional[str] = None) -> int:
    """Delete cached static snapshots for a specific host or all hosts cleanly."""
    if not _disk_cache_enabled():
        return 0
    root = get_disk_cache_root()
    removed = 0
    try:
        if host:
            targets = [root / sanitize_host(host)]
        else:
            targets = [p for p in root.iterdir() if p.is_dir()]
        for d in targets:
            if not d.exists():
                continue
            for _, _, files in os.walk(d):
                removed += len(files)
            shutil.rmtree(d, ignore_errors=True)
    except Exception as exc:
        logger.warning("[seo_disk_cache] purge_snapshots warning: %s", exc)
    _STATE["last_purged_at"] = datetime.now(timezone.utc).isoformat()
    _STATE["last_purge_cleared"] = removed
    return removed


def cleanup_expired_snapshots(max_age_seconds: int = PUBLIC_CACHE_TTL_SECONDS) -> int:
    """Sweep snapshot files older than 24h so expired static HTML never lingers."""
    if not _disk_cache_enabled():
        return 0
    root = get_disk_cache_root()
    cutoff = time.time() - max_age_seconds
    removed = 0
    try:
        for dirpath, _, filenames in os.walk(root):
            for fname in filenames:
                if fname.startswith("."):
                    continue
                fp = Path(dirpath) / fname
                try:
                    if fp.stat().st_mtime < cutoff:
                        fp.unlink(missing_ok=True)
                        removed += 1
                except OSError:
                    pass
    except Exception as exc:
        logger.debug("[seo_disk_cache] cleanup_expired_snapshots notice: %s", exc)
    return removed


def mark_warmed_now() -> None:
    _STATE["last_warmed_at"] = datetime.now(timezone.utc).isoformat()


def get_snapshot_stats(host: Optional[str] = None) -> Dict[str, Any]:
    root = get_disk_cache_root()
    total_files = 0
    total_bytes = 0
    hosts: List[str] = []
    oldest_age_sec = 0
    now = time.time()
    try:
        dirs = [root / sanitize_host(host)] if host else [p for p in root.iterdir() if p.is_dir()]
        for d in dirs:
            if not d.exists():
                continue
            hosts.append(d.name)
            for dirpath, _, filenames in os.walk(d):
                for fname in filenames:
                    if fname.startswith("."):
                        continue
                    fp = Path(dirpath) / fname
                    try:
                        st = fp.stat()
                        total_files += 1
                        total_bytes += st.st_size
                        age = int(max(0, now - st.st_mtime))
                        if age > oldest_age_sec:
                            oldest_age_sec = age
                    except OSError:
                        pass
    except Exception:
        pass
    return {
        "ttl_seconds": PUBLIC_CACHE_TTL_SECONDS,
        "disk_snapshots_count": total_files,
        "disk_bytes": total_bytes,
        "cached_hosts": sorted(hosts),
        "oldest_snapshot_age_seconds": oldest_age_sec,
        "last_purged_at": _STATE.get("last_purged_at"),
        "last_warmed_at": _STATE.get("last_warmed_at"),
        "last_purge_cleared": _STATE.get("last_purge_cleared", 0),
    }
