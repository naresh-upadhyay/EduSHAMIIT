"""
Cloudflare for SaaS (Custom Hostnames) Integration Service
==========================================================
Automatically registers, monitors, and removes custom hostnames on Cloudflare
whenever any partner or institute domain is added, renamed, verified, or deleted.

All configuration is read dynamically from Vault Secrets (with env fallback):
  - CLOUDFLARE_SAAS_API_TOKEN (fallback: CLOUDFLARE_API_TOKEN)
  - CLOUDFLARE_ZONE_ID
  - CLOUDFLARE_SAAS_ENABLED (optional: "false"/"0" to disable)
  - CLOUDFLARE_SAAS_MIN_TLS (optional: default "1.2")
  - CLOUDFLARE_SAAS_SSL_METHOD (optional: default "http")
  - CLOUDFLARE_SAAS_FALLBACK_ORIGIN (optional, informational)

Never hardcodes any domain name, zone ID, or token.
"""

from __future__ import annotations

import asyncio
import logging
import os
from typing import Any, Dict, Optional

import httpx

logger = logging.getLogger(__name__)

_CF_API_BASE = "https://api.cloudflare.com/client/v4"


def _read_secret(name: str, default: str = "") -> str:
    """Read secret from Vault (via get_smart_secret), then environment, then default."""
    try:
        from app.agents.router import get_smart_secret

        val = get_smart_secret(name)
        if val and str(val).strip():
            return str(val).strip().strip("'\"")
    except Exception:
        pass
    env_val = (os.getenv(name) or "").strip().strip("'\"")
    return env_val if env_val else default


def _normalize_host(raw: Optional[str]) -> str:
    if not raw:
        return ""
    val = str(raw).strip().lower()
    if "://" in val:
        val = val.split("://", 1)[1]
    val = val.split("/", 1)[0].split("?", 1)[0].split(":", 1)[0].strip().rstrip(".")
    return val


def _is_eligible_public_hostname(host: str) -> bool:
    if not host or "." not in host:
        return False
    if host in ("localhost", "testserver", "api", "nginx", "caddy", "edushamiit-api", "shamiit-master-api"):
        return False
    try:
        import ipaddress

        ipaddress.ip_address(host)
        return False
    except ValueError:
        pass
    if host.endswith((".invalid", ".local", ".internal", ".localhost")):
        return False
    try:
        from app.services.domain_service import is_reserved_platform_host

        if is_reserved_platform_host(host):
            return False
    except Exception:
        pass
    return True


def get_cloudflare_saas_config() -> Dict[str, Any]:
    """Resolve live Cloudflare for SaaS settings dynamically from Vault / env."""
    enabled_raw = _read_secret("CLOUDFLARE_SAAS_ENABLED", "").lower()
    explicit_disabled = enabled_raw in ("0", "false", "no", "off")
    token = _read_secret("CLOUDFLARE_SAAS_API_TOKEN") or _read_secret("CLOUDFLARE_API_TOKEN")
    zone_id = _read_secret("CLOUDFLARE_ZONE_ID")
    fallback_origin = _normalize_host(_read_secret("CLOUDFLARE_SAAS_FALLBACK_ORIGIN"))
    min_tls = _read_secret("CLOUDFLARE_SAAS_MIN_TLS", "1.2")
    if min_tls not in ("1.0", "1.1", "1.2", "1.3"):
        min_tls = "1.2"
    ssl_method = _read_secret("CLOUDFLARE_SAAS_SSL_METHOD", "http").lower()
    if ssl_method not in ("http", "txt", "email"):
        ssl_method = "http"

    configured = bool(token and zone_id and not explicit_disabled)
    return {
        "configured": configured,
        "explicit_disabled": explicit_disabled,
        "token": token,
        "zone_id": zone_id,
        "fallback_origin": fallback_origin,
        "min_tls": min_tls,
        "ssl_method": ssl_method,
    }


def _headers(token: str) -> Dict[str, str]:
    return {
        "Authorization": f"Bearer {token}",
        "Content-Type": "application/json",
    }


def _summarize_cf_record(record: Dict[str, Any]) -> Dict[str, Any]:
    ssl_obj = record.get("ssl") if isinstance(record.get("ssl"), dict) else {}
    hostname_status = str(record.get("status") or "pending").lower()
    ssl_status = str(ssl_obj.get("status") or "pending").lower()
    verif_errors = [
        str(e.get("message") if isinstance(e, dict) else e)
        for e in (record.get("verification_errors") or [])
        if e
    ]
    ssl_errors = [
        str(e.get("message") if isinstance(e, dict) else e)
        for e in (ssl_obj.get("validation_errors") or [])
        if e
    ]
    return {
        "configured": True,
        "success": True,
        "hostname_id": str(record.get("id") or ""),
        "hostname": str(record.get("hostname") or ""),
        "status": hostname_status,
        "ssl_status": ssl_status,
        "active": hostname_status == "active" and ssl_status == "active",
        "ownership_verification": record.get("ownership_verification") or {},
        "ssl_validation_records": ssl_obj.get("validation_records") or [],
        "verification_errors": verif_errors,
        "ssl_validation_errors": ssl_errors,
    }


def _extract_cf_error(resp: httpx.Response) -> str:
    try:
        data = resp.json()
        errs = data.get("errors") or []
        if errs:
            return "; ".join(
                str(e.get("message") if isinstance(e, dict) else e)
                for e in errs
            )
    except Exception:
        pass
    return f"Cloudflare API HTTP {resp.status_code}"


def _lookup_custom_hostname_sync(
    client: httpx.Client,
    zone_id: str,
    hostname: str,
    headers: Dict[str, str],
) -> Optional[Dict[str, Any]]:
    resp = client.get(
        f"{_CF_API_BASE}/zones/{zone_id}/custom_hostnames",
        params={"hostname": hostname},
        headers=headers,
    )
    if resp.status_code >= 400:
        raise RuntimeError(_extract_cf_error(resp))
    data = resp.json() or {}
    items = data.get("result") or []
    for item in items:
        if _normalize_host(item.get("hostname")) == hostname:
            return item
    return None


def ensure_custom_hostname_sync(hostname: str, *, timeout_sec: float = 10.0) -> Dict[str, Any]:
    """Idempotently register a custom hostname on Cloudflare for SaaS."""
    if os.environ.get("TESTING") == "1" and os.environ.get("ALLOW_CF_SAAS_IN_TEST") != "1":
        return {"configured": False, "success": False, "skipped": True, "reason": "testing_mode"}

    host = _normalize_host(hostname)
    if not _is_eligible_public_hostname(host):
        return {"configured": False, "success": False, "skipped": True, "reason": "ineligible_host"}

    cfg = get_cloudflare_saas_config()
    if not cfg["configured"]:
        return {
            "configured": False,
            "success": False,
            "skipped": True,
            "reason": "disabled" if cfg["explicit_disabled"] else "missing_vault_credentials",
        }

    headers = _headers(cfg["token"])
    zone_id = cfg["zone_id"]
    try:
        with httpx.Client(timeout=timeout_sec) as client:
            existing = _lookup_custom_hostname_sync(client, zone_id, host, headers)
            if existing:
                out = _summarize_cf_record(existing)
                out["action"] = "existing"
                return out

            payload: Dict[str, Any] = {
                "hostname": host,
                "ssl": {
                    "method": cfg["ssl_method"],
                    "type": "dv",
                    "settings": {
                        "min_tls_version": cfg["min_tls"],
                        "http2": "on",
                        "tls_1_3": "on",
                    },
                },
            }
            resp = client.post(
                f"{_CF_API_BASE}/zones/{zone_id}/custom_hostnames",
                json=payload,
                headers=headers,
            )
            if resp.status_code >= 400:
                err_msg = _extract_cf_error(resp)
                logger.warning("[cf_saas] Failed to register %s: %s", host, err_msg)
                return {
                    "configured": True,
                    "success": False,
                    "hostname": host,
                    "error": err_msg,
                }
            result = (resp.json() or {}).get("result") or {}
            out = _summarize_cf_record(result)
            out["action"] = "created"
            logger.info("[cf_saas] Registered custom hostname %s (status=%s, ssl=%s)", host, out["status"], out["ssl_status"])
            return out
    except Exception as exc:
        logger.warning("[cf_saas] Error registering %s: %s", host, exc)
        return {
            "configured": True,
            "success": False,
            "hostname": host,
            "error": str(exc),
        }


def get_custom_hostname_status_sync(hostname: str, *, timeout_sec: float = 8.0) -> Dict[str, Any]:
    """Fetch live Cloudflare Custom Hostname + SSL status without mutating."""
    if os.environ.get("TESTING") == "1" and os.environ.get("ALLOW_CF_SAAS_IN_TEST") != "1":
        return {"configured": False, "success": False, "skipped": True}

    host = _normalize_host(hostname)
    if not _is_eligible_public_hostname(host):
        return {"configured": False, "success": False, "skipped": True}

    cfg = get_cloudflare_saas_config()
    if not cfg["configured"]:
        return {"configured": False, "success": False, "skipped": True}

    headers = _headers(cfg["token"])
    try:
        with httpx.Client(timeout=timeout_sec) as client:
            existing = _lookup_custom_hostname_sync(client, cfg["zone_id"], host, headers)
            if not existing:
                return {"configured": True, "success": True, "found": False, "hostname": host}
            out = _summarize_cf_record(existing)
            out["found"] = True
            return out
    except Exception as exc:
        logger.warning("[cf_saas] Error checking status for %s: %s", host, exc)
        return {"configured": True, "success": False, "hostname": host, "error": str(exc)}


def delete_custom_hostname_sync(hostname: str, *, timeout_sec: float = 10.0) -> Dict[str, Any]:
    """Delete a custom hostname from Cloudflare for SaaS to immediately revoke routing & free quota."""
    if os.environ.get("TESTING") == "1" and os.environ.get("ALLOW_CF_SAAS_IN_TEST") != "1":
        return {"configured": False, "success": False, "skipped": True}

    host = _normalize_host(hostname)
    if not _is_eligible_public_hostname(host):
        return {"configured": False, "success": False, "skipped": True}

    cfg = get_cloudflare_saas_config()
    if not cfg["configured"]:
        return {"configured": False, "success": False, "skipped": True}

    headers = _headers(cfg["token"])
    zone_id = cfg["zone_id"]
    try:
        with httpx.Client(timeout=timeout_sec) as client:
            existing = _lookup_custom_hostname_sync(client, zone_id, host, headers)
            if not existing:
                return {"configured": True, "success": True, "action": "not_found", "hostname": host}
            cid = str(existing.get("id") or "")
            if not cid:
                return {"configured": True, "success": False, "hostname": host, "error": "Missing hostname id"}
            resp = client.delete(
                f"{_CF_API_BASE}/zones/{zone_id}/custom_hostnames/{cid}",
                headers=headers,
            )
            if resp.status_code >= 400 and resp.status_code != 404:
                err_msg = _extract_cf_error(resp)
                logger.warning("[cf_saas] Failed to delete %s (%s): %s", host, cid, err_msg)
                return {"configured": True, "success": False, "hostname": host, "error": err_msg}
            logger.info("[cf_saas] Deleted custom hostname %s (%s)", host, cid)
            return {"configured": True, "success": True, "action": "deleted", "hostname": host, "hostname_id": cid}
    except Exception as exc:
        logger.warning("[cf_saas] Error deleting %s: %s", host, exc)
        return {"configured": True, "success": False, "hostname": host, "error": str(exc)}


async def ensure_custom_hostname(hostname: str) -> Dict[str, Any]:
    return await asyncio.to_thread(ensure_custom_hostname_sync, hostname)


async def get_custom_hostname_status(hostname: str) -> Dict[str, Any]:
    return await asyncio.to_thread(get_custom_hostname_status_sync, hostname)


async def delete_custom_hostname(hostname: str) -> Dict[str, Any]:
    return await asyncio.to_thread(delete_custom_hostname_sync, hostname)


def purge_cloudflare_cache_sync(
    urls: Optional[list[str]] = None,
    *,
    purge_everything: bool = False,
    timeout_sec: float = 8.0,
) -> Dict[str, Any]:
    """
    Purge Cloudflare CDN edge cache via Zone Purge API when configured in Vault/env.
    Gracefully skips without failing local/dev/CI flows when Cloudflare credentials
    are absent. Never logs API tokens.
    """
    if os.environ.get("TESTING") == "1":
        return {"configured": False, "success": True, "skipped": True}

    token = _read_secret("CLOUDFLARE_SAAS_API_TOKEN") or _read_secret("CLOUDFLARE_API_TOKEN")
    zone_id = _read_secret("CLOUDFLARE_ZONE_ID")
    if not token or not zone_id:
        return {"configured": False, "success": False, "skipped": True}

    clean_urls = [str(u).strip() for u in (urls or []) if str(u).strip().startswith(("http://", "https://"))]
    body: Dict[str, Any] = {}
    if purge_everything or not clean_urls:
        body["purge_everything"] = True
    else:
        body["files"] = clean_urls[:30]

    try:
        with httpx.Client(timeout=timeout_sec) as client:
            resp = client.post(
                f"{_CF_API_BASE}/zones/{zone_id}/purge_cache",
                headers=_headers(token),
                json=body,
            )
            if resp.status_code >= 400:
                err_msg = _extract_cf_error(resp)
                logger.warning("[cf_cache] Edge purge returned %s: %s", resp.status_code, err_msg)
                return {"configured": True, "success": False, "error": err_msg}
            return {
                "configured": True,
                "success": True,
                "purge_everything": bool(body.get("purge_everything")),
                "files_count": len(body.get("files") or []),
            }
    except Exception as exc:
        logger.warning("[cf_cache] Edge purge error: %s", exc)
        return {"configured": True, "success": False, "error": str(exc)}


async def purge_cloudflare_cache(
    urls: Optional[list[str]] = None,
    *,
    purge_everything: bool = False,
) -> Dict[str, Any]:
    return await asyncio.to_thread(
        purge_cloudflare_cache_sync,
        urls,
        purge_everything=purge_everything,
    )
