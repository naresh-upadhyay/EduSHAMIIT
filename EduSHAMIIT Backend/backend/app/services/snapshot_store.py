"""Compressed external snapshot store (MinIO S3 + local edge fallback).

Keeps multi-megabyte collaborative document HTML/JSON snapshots out of
PostgreSQL TOAST storage while preserving instant restore fidelity.
"""
from __future__ import annotations

import gzip
import hashlib
import json
import logging
import os
import posixpath
from typing import Any, Optional, Tuple

from app.services.minio_client import minio_client

logger = logging.getLogger(__name__)

_SNAPSHOT_LOCAL_ROOT = os.path.realpath(os.path.join(os.getcwd(), "volumes", "snapshots"))
_BUCKET_READY = False


def compute_payload_sha256(data: Any) -> str:
    """Compute a deterministic SHA-256 digest of a collaborative document state."""
    if isinstance(data, str):
        raw = data.encode("utf-8", errors="replace")
    else:
        raw = json.dumps(data, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode(
            "utf-8", errors="replace"
        )
    return hashlib.sha256(raw).hexdigest()


def _normalize_snapshot_key(key: Optional[str]) -> Optional[str]:
    clean = (key or "").replace("\\", "/").strip().lstrip("/")
    if not clean or "\x00" in clean:
        return None
    norm = posixpath.normpath("/" + clean).lstrip("/")
    if not norm.startswith("snapshots/") or norm.startswith("..") or "/../" in f"/{norm}/":
        return None
    return norm


def _ensure_minio_bucket() -> bool:
    global _BUCKET_READY
    if _BUCKET_READY:
        return bool(minio_client.s3)
    if not minio_client.s3:
        return False
    try:
        minio_client.ensure_bucket_and_public_policy()
        _BUCKET_READY = True
        return True
    except Exception:
        return False


def offload_text_snapshot(
    namespace: str,
    doc_id: str,
    version_id: str,
    text_payload: Optional[str],
) -> Tuple[Optional[str], Optional[str], Optional[int]]:
    """Gzip-compress a text snapshot and store it in MinIO (with local fallback).

    Returns (storage_key, raw_sha256, compressed_bytes).
    If text_payload is None or empty, returns (None, empty_sha256, 0).
    """
    if text_payload is None or text_payload == "":
        return None, hashlib.sha256(b"").hexdigest(), 0

    raw_bytes = text_payload.encode("utf-8", errors="replace")
    sha256_hex = hashlib.sha256(raw_bytes).hexdigest()
    gz_bytes = gzip.compress(raw_bytes, compresslevel=6)
    safe_ns = "".join(c for c in (namespace or "docs") if c.isalnum() or c in ("-", "_")) or "docs"
    safe_doc = "".join(c for c in str(doc_id) if c.isalnum() or c in ("-", "_")) or "doc"
    safe_ver = "".join(c for c in str(version_id) if c.isalnum() or c in ("-", "_")) or "ver"
    key = f"snapshots/{safe_ns}/{safe_doc}/{safe_ver}.txt.gz"

    if _ensure_minio_bucket() and minio_client.s3:
        try:
            minio_client.s3.put_object(
                Bucket=minio_client.bucket_name,
                Key=key,
                Body=gz_bytes,
                ContentType="application/gzip",
                ContentEncoding="gzip",
            )
            return key, sha256_hex, len(gz_bytes)
        except Exception as exc:
            logger.debug("[SnapshotStore] MinIO upload fallback to local disk: %s", exc)

    try:
        local_rel = key[len("snapshots/"):]
        local_path = os.path.realpath(os.path.join(_SNAPSHOT_LOCAL_ROOT, local_rel))
        if not local_path.startswith(_SNAPSHOT_LOCAL_ROOT + os.sep):
            return None, sha256_hex, None
        os.makedirs(os.path.dirname(local_path), exist_ok=True)
        with open(local_path, "wb") as f:
            f.write(gz_bytes)
        return key, sha256_hex, len(gz_bytes)
    except Exception as exc:
        logger.warning("[SnapshotStore] Local snapshot offload failed: %s", exc)
        return None, sha256_hex, None


def load_text_snapshot(storage_key: Optional[str]) -> Optional[str]:
    """Fetch and decompress an offloaded snapshot from MinIO or local fallback."""
    norm = _normalize_snapshot_key(storage_key)
    if not norm:
        return None

    gz_bytes: Optional[bytes] = None
    if minio_client.s3:
        try:
            obj = minio_client.s3.get_object(Bucket=minio_client.bucket_name, Key=norm)
            gz_bytes = obj["Body"].read()
        except Exception:
            gz_bytes = None

    if gz_bytes is None:
        local_rel = norm[len("snapshots/"):]
        local_path = os.path.realpath(os.path.join(_SNAPSHOT_LOCAL_ROOT, local_rel))
        if local_path.startswith(_SNAPSHOT_LOCAL_ROOT + os.sep) and os.path.isfile(local_path):
            try:
                with open(local_path, "rb") as f:
                    gz_bytes = f.read()
            except Exception:
                gz_bytes = None

    if not gz_bytes:
        return None

    try:
        return gzip.decompress(gz_bytes).decode("utf-8", errors="replace")
    except Exception:
        try:
            return gz_bytes.decode("utf-8", errors="replace")
        except Exception:
            return None
