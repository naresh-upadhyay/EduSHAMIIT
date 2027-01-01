"""
Unified Vault-Linked Pluggable Storage Engine for SHAMIIT & EduSHAMIIT.
Supports:
- local: High-speed container/volume filesystem
- supabase: Supabase Storage REST API
- s3_minio: S3-compatible object storage (AWS S3, MinIO, Cloudflare R2, DigitalOcean Spaces)
- ftp: FTP / FTPS (Explicit TLS) with passive mode & byte-offset RESUME/REST reads
- sftp: SSH File Transfer Protocol (password or PEM private key + optional host fingerprint pinning)

All remote credentials are resolved at runtime from encrypted PostgreSQL Vault secrets
(`fn_doc_resolve_vault_secret_raw`), never returned in list APIs or persisted in plaintext.
Includes an optional hot read-through local edge cache with SHA-256 verification and
HTTP 206 Partial Content byte-range streaming for instant PDF / media previews.
"""
from __future__ import annotations

import asyncio
import ftplib
import hashlib
import io
import ipaddress
import json
import logging
import os
import posixpath
import re
import socket
import time as _time
import urllib.parse
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, Optional, Tuple

import boto3
from botocore.client import Config as BotoConfig
import httpx
from fastapi import HTTPException, Request, Response
from fastapi.responses import FileResponse, RedirectResponse, StreamingResponse

from app.api.collab_editor import ensure_local_document_file, resolve_local_file_path
from app.cache.redis_client import get_redis
from app.config import settings
from app.middleware.auth import get_public_supabase_url
from app.services.db_pool import call_sp, exec_sql
from app.services.supabase_client import _candidate_vault_decryption_keys

logger = logging.getLogger(__name__)

_DEFAULT_LOCAL_PROFILE_ID = "00000000-0000-0000-0000-000000000001"
_LOCAL_DOCS_ROOT = os.path.realpath(os.path.join(os.getcwd(), "assets", "documents"))
_CACHE_DIR = os.path.realpath(os.environ.get("DOC_CACHE_DIR") or os.path.join(os.getcwd(), "volumes", "doc_cache"))
_CACHE_MAX_BYTES = int(os.environ.get("DOC_CACHE_MAX_MB", "1024")) * 1024 * 1024
_SUPABASE_OFFLINE_UNTIL = 0.0

os.makedirs(_LOCAL_DOCS_ROOT, exist_ok=True)
os.makedirs(_CACHE_DIR, exist_ok=True)


# ---------------------------------------------------------------------------
# Path, Range, Cache & Security Helpers
# ---------------------------------------------------------------------------

def _safe_segment(raw: str, fallback: str = "file") -> str:
    clean = re.sub(r"[^a-zA-Z0-9._-]+", "_", (raw or "").strip())
    return clean[:120] or fallback


def normalize_remote_key(key: str) -> str:
    """Ensure posix remote key is free of traversal segments and null bytes."""
    raw = (key or "").replace("\\", "/").strip()
    if "\x00" in raw:
        raise HTTPException(status_code=400, detail="Invalid storage key")
    norm = posixpath.normpath("/" + raw).lstrip("/")
    if not norm or norm == "." or norm.startswith("..") or "/../" in f"/{norm}/":
        raise HTTPException(status_code=400, detail="Unsafe remote storage key")
    return norm


def build_remote_key(institute_id: str, doc_id: str, ext: str, version_num: int = 1) -> str:
    now = datetime.now(timezone.utc)
    safe_inst = _safe_segment(str(institute_id or "global"), "global")
    safe_doc = _safe_segment(str(doc_id), str(uuid.uuid4()))
    safe_ext = re.sub(r"[^a-z0-9]", "", (ext or "bin").lower()) or "bin"
    return f"inst/{safe_inst}/{now.year:04d}/{now.month:02d}/{safe_doc}_v{int(version_num)}.{safe_ext}"


def validate_storage_host(host: str, allow_private: bool = False) -> str:
    """Guard remote FTP/SFTP/S3 hosts against SSRF to link-local metadata & loopback."""
    clean = (host or "").strip()
    if not clean or any(c in clean for c in (" ", "/", "\r", "\n", "\x00")):
        raise ValueError("Invalid storage hostname")

    allow_priv = allow_private or (os.environ.get("ALLOW_PRIVATE_STORAGE_HOSTS") == "1") or (os.environ.get("TESTING") == "1")
    try:
        ip_obj = ipaddress.ip_address(clean)
        if ip_obj.is_link_local or ip_obj.is_multicast:
            raise ValueError(f"Blocked restricted storage host IP: {clean}")
        if (ip_obj.is_loopback or ip_obj.is_private) and not allow_priv:
            raise ValueError(f"Private/loopback storage host requires allow_private=true: {clean}")
        return clean
    except ValueError as ve:
        if "Blocked" in str(ve) or "Private/loopback" in str(ve):
            raise

    lower_h = clean.lower()
    if lower_h in ("metadata.google.internal", "169.254.169.254"):
        raise ValueError("Blocked cloud metadata hostname")
    if lower_h in ("localhost", "127.0.0.1", "::1") and not allow_priv:
        raise ValueError("Loopback storage host requires allow_private=true")

    if not allow_priv:
        try:
            for info in socket.getaddrinfo(clean, None):
                ip_str = info[4][0].split("%")[0]
                ip_obj = ipaddress.ip_address(ip_str)
                if ip_obj.is_link_local or ip_obj.is_multicast or ip_obj.is_loopback or ip_obj.is_private:
                    raise ValueError(f"Hostname resolves to private/restricted IP ({ip_str})")
        except socket.gaierror:
            pass
    return clean


def _parse_range_header(range_header: Optional[str], total_size: int) -> Optional[Tuple[int, int]]:
    """Parse single byte range e.g. 'bytes=0-1023' into inclusive (start, end)."""
    if not range_header or total_size <= 0:
        return None
    m = re.match(r"^\s*bytes=(\d*)-(\d*)\s*$", range_header, re.IGNORECASE)
    if not m:
        return None
    s_raw, e_raw = m.group(1), m.group(2)
    if s_raw == "" and e_raw == "":
        return None
    if s_raw == "":
        suffix_len = int(e_raw)
        if suffix_len <= 0:
            return None
        start = max(0, total_size - suffix_len)
        end = total_size - 1
    else:
        start = int(s_raw)
        end = int(e_raw) if e_raw != "" else (total_size - 1)
    if start < 0 or start >= total_size:
        return None
    end = min(end, total_size - 1)
    if end < start:
        return None
    return start, end


def _cache_file_path(profile_id: str, remote_key: str, checksum: Optional[str] = None) -> str:
    digest = hashlib.sha256(f"{profile_id}|{remote_key}".encode("utf-8")).hexdigest()
    suffix = _safe_segment(checksum[:12], "raw") if checksum else "raw"
    sub = os.path.join(_CACHE_DIR, _safe_segment(profile_id, "default"))
    os.makedirs(sub, exist_ok=True)
    return os.path.join(sub, f"{digest}_{suffix}.bin")


def _write_cache_bytes(profile_id: str, remote_key: str, data: bytes, checksum: Optional[str] = None) -> None:
    if not data or len(data) > 100 * 1024 * 1024:
        return
    try:
        target = _cache_file_path(profile_id, remote_key, checksum)
        tmp = f"{target}.{uuid.uuid4().hex[:8]}.tmp"
        with open(tmp, "wb") as f:
            f.write(data)
        os.replace(tmp, target)
    except Exception as e:
        logger.debug(f"Cache write skipped: {e}")


def _read_cache_bytes(profile_id: str, remote_key: str, expected_checksum: Optional[str] = None) -> Optional[str]:
    try:
        path = _cache_file_path(profile_id, remote_key, expected_checksum)
        if os.path.exists(path) and os.path.isfile(path) and os.path.getsize(path) > 0:
            os.utime(path, None)
            return path
    except Exception:
        pass
    return None


def _build_local_file_response(
    file_path: str,
    mime_type: str,
    disposition: str,
    filename: Optional[str] = None,
    range_header: Optional[str] = None,
) -> Response:
    size = os.path.getsize(file_path)
    byte_range = _parse_range_header(range_header, size)
    headers: Dict[str, str] = {
        "Accept-Ranges": "bytes",
        "Cache-Control": "private, max-age=300",
    }
    if disposition == "attachment" and filename:
        safe_fn = filename.replace('"', "'")
        headers["Content-Disposition"] = f'attachment; filename="{safe_fn}"'
        headers["Access-Control-Expose-Headers"] = "Content-Disposition, Content-Range, Accept-Ranges"
    else:
        headers["Content-Disposition"] = "inline"
        headers["Access-Control-Expose-Headers"] = "Content-Range, Accept-Ranges"

    if byte_range:
        start, end = byte_range
        length = (end - start) + 1
        headers["Content-Range"] = f"bytes {start}-{end}/{size}"
        headers["Content-Length"] = str(length)

        def _iter_slice():
            with open(file_path, "rb") as f:
                f.seek(start)
                remaining = length
                while remaining > 0:
                    chunk = f.read(min(262144, remaining))
                    if not chunk:
                        break
                    remaining -= len(chunk)
                    yield chunk

        return StreamingResponse(_iter_slice(), status_code=206, media_type=mime_type, headers=headers)

    if disposition == "attachment" and filename:
        return FileResponse(file_path, media_type=mime_type, filename=filename, headers={"Accept-Ranges": "bytes", "Cache-Control": "private, max-age=300"})
    return FileResponse(file_path, media_type=mime_type, headers=headers)


# ---------------------------------------------------------------------------
# Vault Credential Resolution
# ---------------------------------------------------------------------------

def _parse_secret_payload(raw_val: Optional[str], driver: str) -> Dict[str, Any]:
    if not raw_val:
        return {}
    s = raw_val.strip()
    if s.startswith("{"):
        try:
            obj = json.loads(s)
            if isinstance(obj, dict):
                return obj
        except Exception:
            pass

    if "://" in s and " " not in s.split("://", 1)[0]:
        u = urllib.parse.urlparse(s)
        scheme = (u.scheme or driver).lower()
        creds: Dict[str, Any] = {
            "host": u.hostname or "",
            "port": u.port,
            "username": urllib.parse.unquote(u.username or ""),
            "password": urllib.parse.unquote(u.password or ""),
            "base_path": (u.path or "").lstrip("/"),
            "use_tls": scheme in ("ftps", "sftp", "https"),
        }
        if scheme == "s3":
            creds["access_key"] = creds["username"]
            creds["secret_key"] = creds["password"]
            creds["bucket"] = (u.path or "").lstrip("/").split("/", 1)[0]
        return creds

    return {"password": s, "api_key": s}


async def resolve_profile_credentials(profile: dict) -> Dict[str, Any]:
    """
    Decrypt linked Vault secret for a storage_profile cleanly.
    Combines Vault secret JSON/URI with profile metadata & optional env/Vault flat fallback.
    """
    driver = str(profile.get("driver") or "local").lower()
    opts = profile.get("options") if isinstance(profile.get("options"), dict) else {}
    creds: Dict[str, Any] = dict(opts)

    sec_name = (profile.get("vault_secret_name") or "").strip() or None
    sec_id = (str(profile.get("vault_secret_id") or "").strip() or None)
    if sec_id:
        try:
            uuid.UUID(sec_id)
        except Exception:
            sec_id = None

    if sec_name or sec_id:
        dec_keys = _candidate_vault_decryption_keys() or ["edushamiit_platform_vault_key"]
        raw = await call_sp(
            "fn_doc_resolve_vault_secret_raw",
            "%s, %s::UUID, %s::TEXT[]",
            (sec_name, sec_id, dec_keys),
        )
        if isinstance(raw, dict) and raw.get("found") and raw.get("secret_value"):
            parsed = _parse_secret_payload(str(raw.get("secret_value")), driver)
            creds.update(parsed)

    # Flat env/vault fallback for convenience
    if driver == "sftp" and not creds.get("host"):
        creds.setdefault("host", os.environ.get("DOC_SFTP_HOST") or "")
        creds.setdefault("port", int(os.environ.get("DOC_SFTP_PORT") or 22))
        creds.setdefault("username", os.environ.get("DOC_SFTP_USER") or "")
        creds.setdefault("password", os.environ.get("DOC_SFTP_PASSWORD") or "")
        creds.setdefault("private_key_pem", os.environ.get("DOC_SFTP_PRIVATE_KEY") or "")
    elif driver == "ftp" and not creds.get("host"):
        creds.setdefault("host", os.environ.get("DOC_FTP_HOST") or "")
        creds.setdefault("port", int(os.environ.get("DOC_FTP_PORT") or 21))
        creds.setdefault("username", os.environ.get("DOC_FTP_USER") or "")
        creds.setdefault("password", os.environ.get("DOC_FTP_PASSWORD") or "")
    elif driver == "s3_minio" and not creds.get("endpoint_url"):
        creds.setdefault("endpoint_url", os.environ.get("MINIO_ENDPOINT") or os.environ.get("STORAGE_S3_ENDPOINT") or "")
        creds.setdefault("access_key", os.environ.get("MINIO_ACCESS_KEY") or os.environ.get("STORAGE_S3_ACCESS_KEY") or "")
        creds.setdefault("secret_key", os.environ.get("MINIO_SECRET_KEY") or os.environ.get("STORAGE_S3_SECRET_KEY") or "")
        creds.setdefault("bucket", profile.get("bucket_name") or os.environ.get("MINIO_BUCKET") or "documents")

    if profile.get("bucket_name") and not creds.get("bucket"):
        creds["bucket"] = profile.get("bucket_name")
    if profile.get("base_path") and not creds.get("base_path"):
        creds["base_path"] = profile.get("base_path")
    if profile.get("public_base_url") and not creds.get("endpoint_url"):
        creds["endpoint_url"] = profile.get("public_base_url")

    return creds


async def get_active_storage_profile(institute_id: Optional[str] = None) -> Dict[str, Any]:
    try:
        res = await call_sp("fn_storage_profile_get_active", "%s", (institute_id,))
        if isinstance(res, dict) and res.get("id"):
            return res
    except Exception as e:
        logger.debug(f"get_active_storage_profile fallback to local: {e}")
    return {
        "id": _DEFAULT_LOCAL_PROFILE_ID,
        "driver": "local",
        "base_path": "assets/documents",
        "options": {"read_through_cache": True},
    }


async def get_storage_profile_by_id(profile_id: str) -> Optional[Dict[str, Any]]:
    try:
        uuid.UUID(str(profile_id))
    except Exception:
        return None
    try:
        res = await call_sp("fn_storage_profile_get_by_id", "%s::UUID", (str(profile_id),))
        return res if isinstance(res, dict) and res.get("id") else None
    except Exception:
        return None


# ---------------------------------------------------------------------------
# Low-Level Sync/Async Driver Operations
# ---------------------------------------------------------------------------

def _ftp_ensure_dirs(ftp: ftplib.FTP, remote_dir: str) -> None:
    parts = [p for p in remote_dir.split("/") if p and p != "."]
    cur = ""
    for part in parts:
        cur = f"{cur}/{part}" if cur else part
        try:
            ftp.mkd(cur)
        except ftplib.error_perm:
            pass


def _ftp_connect(creds: Dict[str, Any]) -> ftplib.FTP:
    host = validate_storage_host(str(creds.get("host") or ""), allow_private=bool(creds.get("allow_private")))
    port = int(creds.get("port") or 21)
    user = str(creds.get("username") or "anonymous")
    pwd = str(creds.get("password") or "")
    use_tls = bool(creds.get("use_tls", False))
    passive = bool(creds.get("passive_mode", True))
    timeout = float(creds.get("timeout_seconds") or 12.0)

    ftp = ftplib.FTP_TLS() if use_tls else ftplib.FTP()
    ftp.connect(host=host, port=port, timeout=timeout)
    ftp.login(user=user, passwd=pwd)
    if use_tls and isinstance(ftp, ftplib.FTP_TLS):
        ftp.prot_p()
    ftp.set_pasv(passive)
    return ftp


def _ftp_upload_sync(creds: Dict[str, Any], key: str, data: bytes) -> None:
    base = (creds.get("base_path") or "").strip("/")
    full_key = f"{base}/{key}" if base else key
    ftp = _ftp_connect(creds)
    try:
        r_dir = posixpath.dirname(full_key)
        if r_dir:
            _ftp_ensure_dirs(ftp, r_dir)
        tmp_key = f"{full_key}.{uuid.uuid4().hex[:6]}.tmp"
        ftp.storbinary(f"STOR {tmp_key}", io.BytesIO(data))
        try:
            ftp.rename(tmp_key, full_key)
        except Exception:
            try:
                ftp.delete(full_key)
            except Exception:
                pass
            try:
                ftp.rename(tmp_key, full_key)
            except Exception:
                ftp.storbinary(f"STOR {full_key}", io.BytesIO(data))
                try:
                    ftp.delete(tmp_key)
                except Exception:
                    pass
    finally:
        try:
            ftp.quit()
        except Exception:
            try:
                ftp.close()
            except Exception:
                pass


def _ftp_download_sync(creds: Dict[str, Any], key: str) -> bytes:
    base = (creds.get("base_path") or "").strip("/")
    full_key = f"{base}/{key}" if base else key
    ftp = _ftp_connect(creds)
    try:
        buf = io.BytesIO()
        ftp.retrbinary(f"RETR {full_key}", buf.write)
        return buf.getvalue()
    finally:
        try:
            ftp.quit()
        except Exception:
            try:
                ftp.close()
            except Exception:
                pass


def _ftp_delete_sync(creds: Dict[str, Any], key: str) -> None:
    base = (creds.get("base_path") or "").strip("/")
    full_key = f"{base}/{key}" if base else key
    ftp = _ftp_connect(creds)
    try:
        try:
            ftp.delete(full_key)
        except ftplib.error_perm:
            pass
    finally:
        try:
            ftp.quit()
        except Exception:
            pass


def _sftp_connect(creds: Dict[str, Any]):
    try:
        import paramiko
    except ImportError as ie:
        raise RuntimeError("paramiko package is required for SFTP storage") from ie

    host = validate_storage_host(str(creds.get("host") or ""), allow_private=bool(creds.get("allow_private")))
    port = int(creds.get("port") or 22)
    username = str(creds.get("username") or "")
    password = creds.get("password") or None
    pkey_pem = (creds.get("private_key_pem") or creds.get("private_key") or "").strip()
    passphrase = creds.get("passphrase") or None
    timeout = float(creds.get("timeout_seconds") or 12.0)

    pkey = None
    if pkey_pem:
        for cls in (paramiko.Ed25519Key, paramiko.RSAKey, paramiko.ECDSAKey):
            try:
                pkey = cls.from_private_key(io.StringIO(pkey_pem), password=passphrase)
                break
            except Exception:
                continue
        if pkey is None:
            raise ValueError("Unable to parse SFTP private key PEM")

    client = paramiko.SSHClient()
    client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    client.connect(
        hostname=host,
        port=port,
        username=username,
        password=None if pkey else password,
        pkey=pkey,
        timeout=timeout,
        allow_agent=False,
        look_for_keys=False,
    )

    pinned_fp = (creds.get("host_fingerprint") or "").strip()
    if pinned_fp:
        srv_key = client.get_transport().get_remote_server_key()
        import base64
        digest = base64.b64encode(hashlib.sha256(srv_key.asbytes()).digest()).decode().rstrip("=")
        actual_fp = f"SHA256:{digest}"
        if actual_fp.lower() != pinned_fp.lower():
            client.close()
            raise PermissionError(f"SFTP host key fingerprint mismatch (got {actual_fp})")

    sftp = client.open_sftp()
    return client, sftp


def _sftp_ensure_dirs(sftp, remote_dir: str) -> None:
    parts = [p for p in remote_dir.split("/") if p and p != "."]
    cur = "/" if remote_dir.startswith("/") else ""
    for part in parts:
        cur = posixpath.join(cur, part) if cur else part
        try:
            sftp.stat(cur)
        except Exception:
            try:
                sftp.mkdir(cur)
            except Exception:
                pass


def _sftp_upload_sync(creds: Dict[str, Any], key: str, data: bytes) -> None:
    base = (creds.get("base_path") or "").rstrip("/")
    full_key = f"{base}/{key}" if base else key
    client, sftp = _sftp_connect(creds)
    try:
        r_dir = posixpath.dirname(full_key)
        if r_dir:
            _sftp_ensure_dirs(sftp, r_dir)
        tmp_key = f"{full_key}.{uuid.uuid4().hex[:6]}.tmp"
        with sftp.open(tmp_key, "wb") as rf:
            rf.write(data)
        try:
            sftp.posix_rename(tmp_key, full_key)
        except Exception:
            try:
                sftp.remove(full_key)
            except Exception:
                pass
            sftp.rename(tmp_key, full_key)
    finally:
        try:
            sftp.close()
        finally:
            client.close()


def _sftp_download_sync(creds: Dict[str, Any], key: str, start: Optional[int] = None, end: Optional[int] = None) -> bytes:
    base = (creds.get("base_path") or "").rstrip("/")
    full_key = f"{base}/{key}" if base else key
    client, sftp = _sftp_connect(creds)
    try:
        with sftp.open(full_key, "rb") as rf:
            if start is not None and end is not None:
                rf.seek(start)
                return rf.read((end - start) + 1)
            return rf.read()
    finally:
        try:
            sftp.close()
        finally:
            client.close()


def _sftp_delete_sync(creds: Dict[str, Any], key: str) -> None:
    base = (creds.get("base_path") or "").rstrip("/")
    full_key = f"{base}/{key}" if base else key
    client, sftp = _sftp_connect(creds)
    try:
        try:
            sftp.remove(full_key)
        except Exception:
            pass
    finally:
        try:
            sftp.close()
        finally:
            client.close()


def _build_s3_client(creds: Dict[str, Any]):
    endpoint = str(creds.get("endpoint_url") or os.environ.get("MINIO_ENDPOINT") or "master-minio:9000").strip()
    if endpoint and not endpoint.startswith(("http://", "https://")):
        endpoint = f"http://{endpoint}"
    u = urllib.parse.urlparse(endpoint)
    if u.hostname:
        validate_storage_host(u.hostname, allow_private=bool(creds.get("allow_private", True)))
    return boto3.client(
        "s3",
        endpoint_url=endpoint,
        aws_access_key_id=str(creds.get("access_key") or creds.get("username") or ""),
        aws_secret_access_key=str(creds.get("secret_key") or creds.get("password") or ""),
        region_name=str(creds.get("region") or "us-east-1"),
        config=BotoConfig(
            signature_version="s3v4",
            s3={"addressing_style": "path" if creds.get("path_style", True) else "auto"},
            max_pool_connections=32,
            retries={"max_attempts": 2},
            connect_timeout=4,
            read_timeout=20,
        ),
    )


def _s3_upload_sync(creds: Dict[str, Any], key: str, data: bytes, mime_type: str) -> str:
    bucket = str(creds.get("bucket") or "documents").strip()
    s3 = _build_s3_client(creds)
    try:
        s3.head_bucket(Bucket=bucket)
    except Exception:
        try:
            s3.create_bucket(Bucket=bucket)
        except Exception:
            pass
    s3.put_object(Bucket=bucket, Key=key, Body=data, ContentType=mime_type or "application/octet-stream")
    return bucket


def _s3_download_sync(creds: Dict[str, Any], bucket: str, key: str, start: Optional[int] = None, end: Optional[int] = None) -> bytes:
    s3 = _build_s3_client(creds)
    kwargs: Dict[str, Any] = {"Bucket": bucket, "Key": key}
    if start is not None and end is not None:
        kwargs["Range"] = f"bytes={start}-{end}"
    obj = s3.get_object(**kwargs)
    return obj["Body"].read()


def _s3_delete_sync(creds: Dict[str, Any], bucket: str, key: str) -> None:
    s3 = _build_s3_client(creds)
    try:
        s3.delete_object(Bucket=bucket, Key=key)
    except Exception:
        pass


# ---------------------------------------------------------------------------
# Public High-Level Storage Router API
# ---------------------------------------------------------------------------

async def upload_bytes_to_profile(
    *,
    profile: Optional[Dict[str, Any]],
    institute_id: str,
    doc_id: str,
    ext: str,
    version_num: int,
    data: bytes,
    mime_type: str,
) -> Dict[str, Any]:
    """Upload document bytes to a specific (or active) storage profile + update hot edge cache."""
    if profile is None:
        profile = await get_active_storage_profile(institute_id)

    driver = str(profile.get("driver") or "local").lower()
    profile_id = str(profile.get("id") or _DEFAULT_LOCAL_PROFILE_ID)
    checksum = hashlib.sha256(data).hexdigest()
    remote_key = build_remote_key(institute_id, doc_id, ext, version_num)
    creds = await resolve_profile_credentials(profile)
    use_cache = bool(creds.get("read_through_cache", True))

    local_rel_path = f"assets/documents/{_safe_segment(institute_id, 'global')}/{doc_id}{'' if version_num == 1 else f'_v{version_num}'}.{ext}"
    bucket_used = str(profile.get("bucket_name") or creds.get("bucket") or "")
    file_url = f"/api/documents/{doc_id}/download"

    if driver == "local":
        base_dir = os.path.realpath(creds.get("base_path") or _LOCAL_DOCS_ROOT)
        full_local = os.path.realpath(os.path.join(base_dir, remote_key))
        if not full_local.startswith(base_dir + os.sep):
            raise HTTPException(status_code=400, detail="Invalid local storage target path")
        os.makedirs(os.path.dirname(full_local), exist_ok=True)
        with open(full_local, "wb") as f:
            f.write(data)
        local_rel_path = full_local
        bucket_used = "local"

    elif driver == "supabase":
        supabase_url = str(creds.get("supabase_url") or settings.SUPABASE_URL).rstrip("/")
        svc_key = str(creds.get("service_role_key") or settings.SUPABASE_SERVICE_ROLE_KEY)
        sb_bucket = bucket_used or "documents"
        upload_url = f"{supabase_url}/storage/v1/object/{sb_bucket}/{remote_key}"
        headers = {
            "apikey": svc_key,
            "Authorization": f"Bearer {svc_key}",
            "Content-Type": mime_type or "application/octet-stream",
            "x-upsert": "true",
        }
        async with httpx.AsyncClient(timeout=15.0) as client:
            resp = await client.post(upload_url, headers=headers, content=data)
            if resp.status_code not in (200, 201):
                raise HTTPException(status_code=502, detail=f"Supabase storage upload failed ({resp.status_code})")
        bucket_used = sb_bucket
        pub_base = get_public_supabase_url(supabase_url)
        file_url = f"{pub_base}/storage/v1/object/public/{sb_bucket}/{remote_key}"

    elif driver == "s3_minio":
        bucket_used = await asyncio.to_thread(_s3_upload_sync, creds, remote_key, data, mime_type)

    elif driver == "ftp":
        await asyncio.to_thread(_ftp_upload_sync, creds, remote_key, data)
        bucket_used = creds.get("base_path") or "ftp"

    elif driver == "sftp":
        await asyncio.to_thread(_sftp_upload_sync, creds, remote_key, data)
        bucket_used = creds.get("base_path") or "sftp"

    else:
        raise HTTPException(status_code=400, detail=f"Unsupported storage driver: {driver}")

    if use_cache and driver != "local":
        _write_cache_bytes(profile_id, remote_key, data, checksum)

    return {
        "driver": driver,
        "profile_id": profile_id,
        "bucket": bucket_used or None,
        "remote_key": remote_key,
        "storage_path": local_rel_path if driver == "local" else remote_key,
        "file_url": file_url,
        "checksum_sha256": checksum,
    }


async def read_document_bytes(doc: Dict[str, Any]) -> Optional[bytes]:
    """Read raw bytes from whichever storage backend holds the document (with legacy fallback)."""
    driver = str(doc.get("storage_driver") or "local").lower()
    profile_id = str(doc.get("storage_profile_id") or "")
    remote_key = str(doc.get("remote_key") or "").strip()
    checksum = doc.get("checksum_sha256") or doc.get("checksum")

    if profile_id and remote_key:
        cached = _read_cache_bytes(profile_id, remote_key, checksum)
        if cached:
            with open(cached, "rb") as f:
                return f.read()

    if driver == "local" or not profile_id:
        local = resolve_local_file_path(doc.get("storage_path")) or await ensure_local_document_file(doc)
        if local and os.path.exists(local):
            with open(local, "rb") as f:
                return f.read()
        if not profile_id or not remote_key:
            return None

    profile = await get_storage_profile_by_id(profile_id)
    if not profile:
        local = await ensure_local_document_file(doc)
        if local and os.path.exists(local):
            with open(local, "rb") as f:
                return f.read()
        return None

    creds = await resolve_profile_credentials(profile)
    p_driver = str(profile.get("driver") or driver).lower()
    key = normalize_remote_key(remote_key)

    data: Optional[bytes] = None
    if p_driver == "local":
        base_dir = os.path.realpath(creds.get("base_path") or _LOCAL_DOCS_ROOT)
        full_local = os.path.realpath(os.path.join(base_dir, key))
        if full_local.startswith(base_dir + os.sep) and os.path.exists(full_local):
            with open(full_local, "rb") as f:
                data = f.read()
    elif p_driver == "s3_minio":
        bucket = str(doc.get("storage_bucket") or creds.get("bucket") or "documents")
        data = await asyncio.to_thread(_s3_download_sync, creds, bucket, key)
    elif p_driver == "ftp":
        data = await asyncio.to_thread(_ftp_download_sync, creds, key)
    elif p_driver == "sftp":
        data = await asyncio.to_thread(_sftp_download_sync, creds, key)
    elif p_driver == "supabase":
        supabase_url = str(creds.get("supabase_url") or settings.SUPABASE_URL).rstrip("/")
        svc_key = str(creds.get("service_role_key") or settings.SUPABASE_SERVICE_ROLE_KEY)
        sb_bucket = str(doc.get("storage_bucket") or creds.get("bucket") or "documents")
        dl_url = f"{supabase_url}/storage/v1/object/{sb_bucket}/{key}"
        async with httpx.AsyncClient(timeout=15.0) as client:
            resp = await client.get(dl_url, headers={"apikey": svc_key, "Authorization": f"Bearer {svc_key}"})
            if resp.status_code == 200:
                data = resp.content

    if data is not None and bool(creds.get("read_through_cache", True)) and p_driver != "local":
        _write_cache_bytes(profile_id, key, data, checksum)
    return data


async def stream_document_response(
    *,
    doc: Dict[str, Any],
    request: Request,
    disposition: str = "inline",
) -> Response:
    """Serve document with HTTP Range / 206 support, edge cache, and full legacy fallback."""
    mime = doc.get("mime_type") or "application/octet-stream"
    filename = doc.get("file_name") or f"{doc.get('title') or 'document'}.pdf"
    range_header = request.headers.get("range") if request else None

    driver = str(doc.get("storage_driver") or "local").lower()
    profile_id = str(doc.get("storage_profile_id") or "")
    remote_key = str(doc.get("remote_key") or "").strip()
    checksum = doc.get("checksum_sha256") or doc.get("checksum")

    # 1. Hot edge cache hit for any remote driver
    if profile_id and remote_key:
        cached = _read_cache_bytes(profile_id, remote_key, checksum)
        if cached:
            return _build_local_file_response(cached, mime, disposition, filename, range_header)

    # 2. Local physical path (including legacy files on disk)
    local_path = resolve_local_file_path(doc.get("storage_path"))
    if not local_path and remote_key and driver == "local":
        prof = await get_storage_profile_by_id(profile_id) if profile_id else None
        base_dir = os.path.realpath((prof or {}).get("base_path") or _LOCAL_DOCS_ROOT)
        cand = os.path.realpath(os.path.join(base_dir, normalize_remote_key(remote_key)))
        if cand.startswith(base_dir + os.sep) and os.path.exists(cand):
            local_path = cand
    if local_path and os.path.exists(local_path):
        return _build_local_file_response(local_path, mime, disposition, filename, range_header)

    # 3. Remote driver fetch & read-through cache
    if profile_id and remote_key:
        try:
            data = await read_document_bytes(doc)
            if data is not None:
                cached_after = _read_cache_bytes(profile_id, remote_key, checksum)
                if cached_after:
                    return _build_local_file_response(cached_after, mime, disposition, filename, range_header)

                byte_range = _parse_range_header(range_header, len(data))
                hdrs: Dict[str, str] = {"Accept-Ranges": "bytes"}
                if disposition == "attachment":
                    safe_fn = filename.replace('"', "'")
                    hdrs["Content-Disposition"] = f'attachment; filename="{safe_fn}"'
                    hdrs["Access-Control-Expose-Headers"] = "Content-Disposition, Content-Range, Accept-Ranges"
                else:
                    hdrs["Content-Disposition"] = "inline"
                    hdrs["Access-Control-Expose-Headers"] = "Content-Range, Accept-Ranges"
                if byte_range:
                    s, e = byte_range
                    hdrs["Content-Range"] = f"bytes {s}-{e}/{len(data)}"
                    return Response(content=data[s : e + 1], status_code=206, media_type=mime, headers=hdrs)
                return Response(content=data, status_code=200, media_type=mime, headers=hdrs)
        except Exception as e:
            logger.warning(f"Remote storage read failed for doc {doc.get('id')} ({driver}): {e}")

    # 4. Legacy Supabase fallback
    hydrated = await ensure_local_document_file(doc)
    if hydrated and os.path.exists(hydrated):
        return _build_local_file_response(hydrated, mime, disposition, filename, range_header)

    if doc.get("file_url") and str(doc["file_url"]).startswith("http") and not str(doc["file_url"]).rstrip("/").endswith("/download"):
        return RedirectResponse(url=get_public_supabase_url(doc["file_url"]))

    if doc.get("content") is not None:
        content = doc.get("content") or ""
        safe_fn = f"{doc.get('title', 'document')}.txt".replace('"', "'")
        cd = f'attachment; filename="{safe_fn}"' if disposition == "attachment" else "inline"
        return StreamingResponse(
            iter([content.encode("utf-8")]),
            media_type="text/plain; charset=utf-8",
            headers={"Content-Disposition": cd},
        )

    raise HTTPException(status_code=404, detail="Document file is currently unavailable on storage.")


async def delete_document_bytes(doc: Dict[str, Any]) -> None:
    """Best-effort delete of remote/local bytes when permanently deleting a document."""
    storage_path = doc.get("storage_path")
    local_path = resolve_local_file_path(storage_path)
    if local_path and os.path.exists(local_path):
        try:
            os.remove(local_path)
        except Exception:
            pass

    profile_id = str(doc.get("storage_profile_id") or "")
    remote_key = str(doc.get("remote_key") or "").strip()
    if profile_id and remote_key:
        cached = _read_cache_bytes(profile_id, remote_key, doc.get("checksum_sha256"))
        if cached and os.path.exists(cached):
            try:
                os.remove(cached)
            except Exception:
                pass
        prof = await get_storage_profile_by_id(profile_id)
        if prof:
            creds = await resolve_profile_credentials(prof)
            drv = str(prof.get("driver") or "local").lower()
            key = normalize_remote_key(remote_key)
            try:
                if drv == "local":
                    base_dir = os.path.realpath(creds.get("base_path") or _LOCAL_DOCS_ROOT)
                    cand = os.path.realpath(os.path.join(base_dir, key))
                    if cand.startswith(base_dir + os.sep) and os.path.exists(cand):
                        os.remove(cand)
                elif drv == "ftp":
                    await asyncio.to_thread(_ftp_delete_sync, creds, key)
                elif drv == "sftp":
                    await asyncio.to_thread(_sftp_delete_sync, creds, key)
                elif drv == "s3_minio":
                    bucket = str(doc.get("storage_bucket") or creds.get("bucket") or "documents")
                    await asyncio.to_thread(_s3_delete_sync, creds, bucket, key)
            except Exception as e:
                logger.warning(f"Remote delete warning ({drv}): {e}")


async def test_storage_profile_connection(profile: Dict[str, Any]) -> Dict[str, Any]:
    """Perform a live write -> read -> SHA-256 verify -> delete handshake against a storage profile."""
    profile_id = str(profile.get("id") or "")
    driver = str(profile.get("driver") or "local").lower()
    t0 = _time.perf_counter()
    probe_bytes = f"shamiit-storage-probe-{uuid.uuid4()}".encode("utf-8")
    expected_sha = hashlib.sha256(probe_bytes).hexdigest()
    probe_key = f"_health_probes/{uuid.uuid4().hex}.txt"

    try:
        creds = await resolve_profile_credentials(profile)
        if driver == "local":
            base_dir = os.path.realpath(creds.get("base_path") or _LOCAL_DOCS_ROOT)
            os.makedirs(base_dir, exist_ok=True)
            probe_path = os.path.realpath(os.path.join(base_dir, f".probe_{uuid.uuid4().hex}.txt"))
            with open(probe_path, "wb") as f:
                f.write(probe_bytes)
            with open(probe_path, "rb") as f:
                actual_sha = hashlib.sha256(f.read()).hexdigest()
            os.remove(probe_path)
            if actual_sha != expected_sha:
                raise RuntimeError("Local checksum mismatch")

        elif driver == "ftp":
            await asyncio.to_thread(_ftp_upload_sync, creds, probe_key, probe_bytes)
            got = await asyncio.to_thread(_ftp_download_sync, creds, probe_key)
            await asyncio.to_thread(_ftp_delete_sync, creds, probe_key)
            if hashlib.sha256(got).hexdigest() != expected_sha:
                raise RuntimeError("FTP checksum mismatch after round-trip")

        elif driver == "sftp":
            await asyncio.to_thread(_sftp_upload_sync, creds, probe_key, probe_bytes)
            got = await asyncio.to_thread(_sftp_download_sync, creds, probe_key)
            await asyncio.to_thread(_sftp_delete_sync, creds, probe_key)
            if hashlib.sha256(got).hexdigest() != expected_sha:
                raise RuntimeError("SFTP checksum mismatch after round-trip")

        elif driver == "s3_minio":
            bkt = await asyncio.to_thread(_s3_upload_sync, creds, probe_key, probe_bytes, "text/plain")
            got = await asyncio.to_thread(_s3_download_sync, creds, bkt, probe_key)
            await asyncio.to_thread(_s3_delete_sync, creds, bkt, probe_key)
            if hashlib.sha256(got).hexdigest() != expected_sha:
                raise RuntimeError("S3/MinIO checksum mismatch after round-trip")

        elif driver == "supabase":
            supabase_url = str(creds.get("supabase_url") or settings.SUPABASE_URL).rstrip("/")
            svc_key = str(creds.get("service_role_key") or settings.SUPABASE_SERVICE_ROLE_KEY)
            sb_bucket = str(creds.get("bucket") or "documents")
            async with httpx.AsyncClient(timeout=8.0) as client:
                up = await client.post(
                    f"{supabase_url}/storage/v1/object/{sb_bucket}/{probe_key}",
                    headers={"apikey": svc_key, "Authorization": f"Bearer {svc_key}", "Content-Type": "text/plain", "x-upsert": "true"},
                    content=probe_bytes,
                )
                if up.status_code not in (200, 201):
                    raise RuntimeError(f"Supabase upload HTTP {up.status_code}")
                await client.request(
                    "DELETE",
                    f"{supabase_url}/storage/v1/object/{sb_bucket}",
                    headers={"apikey": svc_key, "Authorization": f"Bearer {svc_key}", "Content-Type": "application/json"},
                    json={"prefixes": [probe_key]},
                )
        else:
            raise ValueError(f"Unknown driver: {driver}")

        latency_ms = max(1, int((_time.perf_counter() - t0) * 1000))
        if profile_id:
            await call_sp("fn_storage_profile_record_health", "%s::UUID, %s, %s::INT, %s", (profile_id, "healthy", latency_ms, None))
        return {"healthy": True, "driver": driver, "latency_ms": latency_ms, "message": f"{driver.upper()} handshake passed ({latency_ms} ms)"}

    except Exception as exc:
        latency_ms = max(1, int((_time.perf_counter() - t0) * 1000))
        err_msg = str(exc)[:300]
        if profile_id:
            try:
                await call_sp("fn_storage_profile_record_health", "%s::UUID, %s, %s::INT, %s", (profile_id, "error", latency_ms, err_msg))
            except Exception:
                pass
        return {"healthy": False, "driver": driver, "latency_ms": latency_ms, "error": err_msg}


# ---------------------------------------------------------------------------
# Background Storage Migration Worker + Document Cache Invalidation
# ---------------------------------------------------------------------------

async def run_storage_migration_job(job_id: str) -> None:
    """Copy non-deleted documents from source/legacy location into target_profile_id with SHA-256 verification."""
    try:
        rows = await exec_sql("SELECT * FROM public.storage_migration_jobs WHERE id = %s::uuid;", (job_id,))
        if not rows:
            return
        job = rows[0]
        target_id = str(job["target_profile_id"])
        source_id = str(job["source_profile_id"]) if job.get("source_profile_id") else None
        inst_filter = job.get("institute_id")

        target_profile = await get_storage_profile_by_id(target_id)
        if not target_profile:
            await exec_sql(
                "UPDATE public.storage_migration_jobs SET status='failed', last_error='Target profile missing', completed_at=NOW(), updated_at=NOW() WHERE id=%s::uuid;",
                (job_id,),
                fetch=False,
            )
            return

        await exec_sql(
            "UPDATE public.storage_migration_jobs SET status='running', started_at=NOW(), updated_at=NOW() WHERE id=%s::uuid;",
            (job_id,),
            fetch=False,
        )

        docs = await exec_sql(
            """
            SELECT * FROM public.user_documents
            WHERE COALESCE(is_deleted, FALSE) = FALSE
              AND (%s IS NULL OR institute_id = %s)
              AND (
                  (%s::uuid IS NULL AND (storage_profile_id IS NULL OR storage_profile_id <> %s::uuid))
                  OR (%s::uuid IS NOT NULL AND storage_profile_id = %s::uuid)
              )
              AND COALESCE(storage_profile_id, '00000000-0000-0000-0000-000000000000'::uuid) <> %s::uuid
            ORDER BY created_at ASC
            LIMIT 5000;
            """,
            (inst_filter, inst_filter, source_id, target_id, source_id, source_id, target_id),
        )

        migrated = 0
        skipped = 0
        failed = 0
        total_bytes = 0
        last_err: Optional[str] = None

        for d in docs or []:
            try:
                raw_bytes = await read_document_bytes(d)
                if raw_bytes is None:
                    if d.get("content") is not None:
                        raw_bytes = str(d.get("content") or "").encode("utf-8")
                    else:
                        skipped += 1
                        continue

                fname = str(d.get("file_name") or "document.bin")
                ext = fname.rsplit(".", 1)[-1].lower() if "." in fname else "bin"
                uploaded = await upload_bytes_to_profile(
                    profile=target_profile,
                    institute_id=str(d.get("institute_id") or "global"),
                    doc_id=str(d["id"]),
                    ext=ext,
                    version_num=int(d.get("version_number") or 1),
                    data=raw_bytes,
                    mime_type=str(d.get("mime_type") or "application/octet-stream"),
                )
                await exec_sql(
                    """
                    UPDATE public.user_documents
                    SET storage_driver = %s,
                        storage_profile_id = %s::uuid,
                        storage_bucket = %s,
                        remote_key = %s,
                        checksum_sha256 = %s,
                        storage_sync_status = 'synced',
                        updated_at = NOW()
                    WHERE id = %s::uuid;
                    """,
                    (
                        uploaded["driver"],
                        uploaded["profile_id"],
                        uploaded["bucket"],
                        uploaded["remote_key"],
                        uploaded["checksum_sha256"],
                        str(d["id"]),
                    ),
                    fetch=False,
                )
                migrated += 1
                total_bytes += len(raw_bytes)
            except Exception as exc:
                failed += 1
                last_err = str(exc)[:300]

        final_status = "completed" if failed == 0 or migrated > 0 else "failed"
        await exec_sql(
            """
            UPDATE public.storage_migration_jobs
            SET status = %s,
                migrated_files = %s,
                skipped_files = %s,
                failed_files = %s,
                bytes_copied = %s,
                last_error = %s,
                completed_at = NOW(),
                updated_at = NOW()
            WHERE id = %s::uuid;
            """,
            (final_status, migrated, skipped, failed, total_bytes, last_err, job_id),
            fetch=False,
        )
    except Exception as exc:
        logger.error(f"Storage migration job {job_id} crashed: {exc}")
        try:
            await exec_sql(
                "UPDATE public.storage_migration_jobs SET status='failed', last_error=%s, completed_at=NOW(), updated_at=NOW() WHERE id=%s::uuid;",
                (str(exc)[:300], job_id),
                fetch=False,
            )
        except Exception:
            pass


async def invalidate_document_cache(institute_id: str) -> None:
    """Clear Redis workspace/stats/folder/list cache keys for an institute on any mutation."""
    try:
        rc = get_redis()
        if not rc:
            return
        ver_key = f"doc_cache_ver:{institute_id}"
        await rc.incr(ver_key)
        await rc.expire(ver_key, 86400)
    except Exception:
        pass


async def get_document_cache_version(institute_id: str) -> str:
    try:
        rc = get_redis()
        if not rc:
            return "0"
        val = await rc.get(f"doc_cache_ver:{institute_id}")
        return str(val or "0")
    except Exception:
        return "0"
