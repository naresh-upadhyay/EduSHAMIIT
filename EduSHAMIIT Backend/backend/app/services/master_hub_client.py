"""
SHAMIIT Master Hub Client (Zero-Breakage Strangler Federation)
==============================================================
Connects EduSHAMIIT Backend with the centralized SHAMIIT Control Plane
(`https://shamiit.com` in prod or `http://host.docker.internal:9080` locally):
  - RS256 JWKS verification + HS256 compatibility decoding
  - Async org / domain / identity sync push (`POST /api/internal/identity/sync`)
  - Payment Intent mirroring & terminal status proxy
  - Shared/Dedicated SMS Gateway SIM discovery & dispatch proxy
  - HMAC-SHA256 webhook signature verification
"""
from __future__ import annotations

import asyncio
import hashlib
import hmac
import logging
import os
import threading
import time
from typing import Any, Dict, List, Optional

import httpx
from fastapi import HTTPException, Request
from jose import JWTError, jwt

from app.config import settings

logger = logging.getLogger(__name__)

_JWKS_CACHE: Dict[str, Any] = {"keys": {}, "ts": 0.0}
_JWKS_LOCK = threading.Lock()
_JWKS_TTL_SEC = 600
_OAUTH_PROVIDERS_CACHE: Dict[str, Any] = {"data": None, "ts": 0.0}
_OAUTH_PROVIDERS_TTL_SEC = 60.0


def master_hub_base_url() -> str:
    return (
        os.environ.get("MASTER_CONTROL_PLANE_URL")
        or os.environ.get("SHAMIIT_MASTER_URL")
        or "https://shamiit.com"
    ).strip().rstrip("/")


def public_central_auth_base_url(request: Optional[Request] = None) -> str:
    """
    Browser-reachable centralized auth origin (defaults to https://shamiit.com in production
    or when serving public hosts, and http://localhost:9080 for local dev requests).
    """
    explicit = (os.environ.get("PUBLIC_CENTRAL_AUTH_URL") or "").strip().rstrip("/")
    if explicit.startswith(("http://", "https://")):
        return explicit

    hub = master_hub_base_url()
    req_host = ""
    if request is not None:
        xf_host = (request.headers.get("x-forwarded-host") or "").split(",")[0].strip().lower()
        req_host = (xf_host or (request.headers.get("host") or "").strip().lower()).split(":", 1)[0]

    is_req_local = req_host in ("localhost", "127.0.0.1", "::1", "testserver")
    is_hub_local = any(x in hub.lower() for x in ("host.docker.internal", "localhost", "127.0.0.1"))

    if request is not None and req_host and not is_req_local:
        if is_hub_local or not hub:
            return "https://shamiit.com"
        return hub

    if is_hub_local:
        port = (os.environ.get("MASTER_LOCAL_WEB_PORT") or "9080").strip()
        local_name = req_host if req_host in ("localhost", "127.0.0.1") else "localhost"
        return f"http://{local_name}:{port}"
    return hub or "https://shamiit.com"


def master_sync_secret() -> str:
    return (
        (os.environ.get("MASTER_SYNC_SECRET") or "").strip()
        or (getattr(settings, "MASTER_SYNC_SECRET", "") or "").strip()
        or (getattr(settings, "WEBHOOK_SECRET", "") or "").strip()
        or (getattr(settings, "SUPABASE_JWT_SECRET", "") or "").strip()
        or (getattr(settings, "JWT_SECRET", "") or "").strip()
    )


def edushamiit_webhook_base_url() -> str:
    explicit = (
        os.environ.get("EDUSHAMIIT_WEBHOOK_BASE_URL")
        or os.environ.get("EDUSHAMIIT_BACKEND_URL")
        or ""
    ).strip().rstrip("/")
    if explicit:
        return explicit
    hub = master_hub_base_url().lower()
    if "host.docker.internal" in hub or "127.0.0.1" in hub or "localhost" in hub:
        return "http://host.docker.internal:8082"
    pub = (os.environ.get("PUBLIC_URL") or os.environ.get("API_EXTERNAL_URL") or "").strip().rstrip("/")
    if pub and "localhost" not in pub and "127.0.0.1" not in pub:
        return pub
    return "https://eduapi.shamiit.com"


def verify_master_webhook_signature(raw_body: bytes, signature_header: Optional[str]) -> bool:
    secret = master_sync_secret()
    if not secret or not signature_header:
        return False
    provided = signature_header.strip()
    if provided.startswith("sha256="):
        provided = provided[7:]
    expected = hmac.new(secret.encode("utf-8"), raw_body, hashlib.sha256).hexdigest()
    return hmac.compare_digest(provided.lower(), expected.lower())


def _load_jwks_sync(force: bool = False) -> Dict[str, Dict[str, Any]]:
    now = time.time()
    with _JWKS_LOCK:
        if not force and _JWKS_CACHE["keys"] and (now - float(_JWKS_CACHE["ts"])) < _JWKS_TTL_SEC:
            return dict(_JWKS_CACHE["keys"])
    base = master_hub_base_url()
    if not base:
        return dict(_JWKS_CACHE["keys"])
    try:
        with httpx.Client(timeout=3.0) as client:
            r = client.get(f"{base}/api/identity/.well-known/jwks.json")
        if r.status_code == 200:
            data = r.json()
            keys_map: Dict[str, Dict[str, Any]] = {}
            for k in (data.get("keys") or []):
                if isinstance(k, dict) and k.get("kid"):
                    keys_map[str(k["kid"])] = k
            if keys_map:
                with _JWKS_LOCK:
                    _JWKS_CACHE["keys"] = keys_map
                    _JWKS_CACHE["ts"] = now
                return dict(keys_map)
    except Exception as exc:
        logger.debug(f"[MasterHub] JWKS fetch skipped: {exc}")
    return dict(_JWKS_CACHE["keys"])


def decode_master_or_local_jwt(token: str) -> Dict[str, Any]:
    """Decode RS256 Central Identity tokens via Master JWKS OR local HS256 JWTs."""
    try:
        header = jwt.get_unverified_header(token)
    except JWTError as exc:
        raise HTTPException(status_code=401, detail=f"Invalid token header: {exc}")

    alg = str(header.get("alg") or "HS256").upper()
    kid = str(header.get("kid") or "")

    if alg == "RS256":
        keys = _load_jwks_sync(force=False)
        jwk_key = keys.get(kid) if kid else (next(iter(keys.values())) if keys else None)
        if not jwk_key:
            keys = _load_jwks_sync(force=True)
            jwk_key = keys.get(kid) if kid else (next(iter(keys.values())) if keys else None)
        if jwk_key:
            try:
                payload = jwt.decode(
                    token,
                    jwk_key,
                    algorithms=["RS256"],
                    options={"verify_aud": False},
                )
                if payload.get("sub"):
                    return payload
            except JWTError as exc:
                raise HTTPException(status_code=401, detail=f"Invalid RS256 identity token: {exc}")
        raise HTTPException(status_code=401, detail="Unable to verify central RS256 signing key")

    jwt_secret = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
    try:
        payload = jwt.decode(
            token,
            jwt_secret,
            algorithms=["HS256"],
            options={"verify_aud": False},
        )
        if not payload.get("sub"):
            raise HTTPException(status_code=401, detail="Invalid token: missing subject")
        return payload
    except JWTError as exc:
        raise HTTPException(status_code=401, detail=f"Invalid or expired token: {exc}")


async def sync_to_master_hub(
    *,
    organizations: Optional[List[Dict[str, Any]]] = None,
    domains: Optional[List[Dict[str, Any]]] = None,
    identities: Optional[List[Dict[str, Any]]] = None,
    deleted_domains: Optional[List[str]] = None,
    deleted_org_ids: Optional[List[str]] = None,
) -> bool:
    if os.environ.get("TESTING") == "1":
        return False
    secret = master_sync_secret()
    if not secret:
        return False
    url = f"{master_hub_base_url()}/api/internal/identity/sync"
    payload = {
        "organizations": organizations or [],
        "domains": domains or [],
        "identities": identities or [],
        "deleted_domains": deleted_domains or [],
        "deleted_org_ids": deleted_org_ids or [],
    }
    try:
        async with httpx.AsyncClient(timeout=4.0) as client:
            r = await client.post(url, json=payload, headers={"X-Master-Sync-Secret": secret})
        return r.status_code == 200
    except Exception as exc:
        logger.debug(f"[MasterHub] identity sync warning: {exc}")
        return False


def schedule_master_sync(**kwargs) -> None:
    try:
        loop = asyncio.get_running_loop()
        loop.create_task(sync_to_master_hub(**kwargs))
    except RuntimeError:
        pass


async def mirror_payment_intent_to_master(
    *,
    intent_id: str,
    org_id: str,
    intent_reference: str,
    base_amount_paise: int,
    total_amount_paise: int,
    unique_paise: int,
    upi_vpa: str,
    student_id: Optional[str] = None,
    invoice_id: Optional[str] = None,
    org_name: Optional[str] = None,
    payer_name: Optional[str] = None,
    expires_at: Optional[str] = None,
    grace_expires_at: Optional[str] = None,
    metadata: Optional[Dict[str, Any]] = None,
) -> bool:
    if os.environ.get("TESTING") == "1":
        return False
    secret = master_sync_secret()
    if not secret:
        return False
    callback_url = f"{edushamiit_webhook_base_url()}/api/internal/payment-bridge/webhook"
    url = f"{master_hub_base_url()}/api/internal/payment-bridge/intents"
    body = {
        "intent_id": intent_id,
        "org_id": org_id,
        "org_name": org_name,
        "source_app": "edushamiit_admin",
        "entity_type": "student_fee_invoice",
        "entity_id": invoice_id or intent_reference,
        "payer_name": payer_name,
        "student_id": student_id,
        "invoice_id": invoice_id,
        "intent_reference": intent_reference,
        "base_amount_paise": int(base_amount_paise),
        "total_amount_paise": int(total_amount_paise),
        "unique_paise": int(unique_paise),
        "currency": "INR",
        "upi_vpa": upi_vpa,
        "status": "PENDING",
        "expires_at": expires_at,
        "grace_expires_at": grace_expires_at,
        "callback_url": callback_url,
        "metadata": metadata or {},
    }
    try:
        async with httpx.AsyncClient(timeout=4.0) as client:
            r = await client.post(url, json=body, headers={"X-Master-Sync-Secret": secret})
        return r.status_code == 200
    except Exception as exc:
        logger.debug(f"[MasterHub] payment intent mirror skipped: {exc}")
        return False


async def fetch_master_payment_bridge_status(org_id: str) -> Optional[Dict[str, Any]]:
    if os.environ.get("TESTING") == "1":
        return None
    secret = master_sync_secret()
    if not secret:
        return None
    url = f"{master_hub_base_url()}/api/internal/payment-bridge/org/{org_id}/status"
    try:
        async with httpx.AsyncClient(timeout=3.0) as client:
            r = await client.get(url, headers={"X-Master-Sync-Secret": secret})
        if r.status_code == 200:
            data = r.json().get("data")
            if isinstance(data, dict):
                return data
    except Exception as exc:
        logger.debug(f"[MasterHub] bridge status lookup skipped: {exc}")
    return None


async def fetch_master_sms_sims(org_id: str) -> Optional[List[Dict[str, Any]]]:
    if os.environ.get("TESTING") == "1":
        return None
    secret = master_sync_secret()
    if not secret:
        return None
    url = f"{master_hub_base_url()}/api/internal/sms-gateway/sims"
    try:
        async with httpx.AsyncClient(timeout=3.0) as client:
            r = await client.get(
                url,
                params={"org_id": org_id, "include_shared_relay": "true"},
                headers={"X-Master-Sync-Secret": secret},
            )
        if r.status_code == 200:
            rows = r.json().get("data")
            if isinstance(rows, list):
                return rows
    except Exception as exc:
        logger.debug(f"[MasterHub] sms sims lookup skipped: {exc}")
    return None


async def verify_master_sms_sim(org_id: str, phone_number: str) -> Optional[Dict[str, Any]]:
    if os.environ.get("TESTING") == "1":
        return None
    secret = master_sync_secret()
    if not secret:
        return None
    url = f"{master_hub_base_url()}/api/internal/sms-gateway/verify-sim"
    try:
        async with httpx.AsyncClient(timeout=3.0) as client:
            r = await client.post(
                url,
                json={"org_id": org_id, "phone_number": phone_number, "allow_shared_relay_fallback": True},
                headers={"X-Master-Sync-Secret": secret},
            )
        if r.status_code == 200:
            return r.json()
    except Exception as exc:
        logger.debug(f"[MasterHub] sms sim verify skipped: {exc}")
    return None


async def dispatch_sms_to_master(
    *,
    org_id: str,
    recipient_number: str,
    message_body: str,
    sender_number: Optional[str] = None,
    reference_id: Optional[str] = None,
    external_queue_id: Optional[str] = None,
    priority: str = "NORMAL",
    org_name: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    if os.environ.get("TESTING") == "1":
        return None
    secret = master_sync_secret()
    if not secret:
        return None
    callback_url = f"{edushamiit_webhook_base_url()}/api/internal/sms-gateway/delivery-event"
    url = f"{master_hub_base_url()}/api/internal/sms-gateway/dispatch"
    body = {
        "org_id": org_id,
        "org_name": org_name,
        "source_app": "edushamiit_admin",
        "recipient_number": recipient_number,
        "message_body": message_body,
        "sender_number": sender_number,
        "reference_id": reference_id,
        "external_queue_id": external_queue_id,
        "priority": priority,
        "callback_url": callback_url,
        "allow_shared_relay_fallback": True,
    }
    try:
        async with httpx.AsyncClient(timeout=4.0) as client:
            r = await client.post(url, json=body, headers={"X-Master-Sync-Secret": secret})
        if r.status_code == 200:
            return r.json()
    except Exception as exc:
        logger.debug(f"[MasterHub] sms dispatch skipped: {exc}")
    return None


async def proxy_central_identity_post(endpoint_path: str, payload: Dict[str, Any]) -> Optional[Dict[str, Any]]:
    if os.environ.get("TESTING") == "1":
        return None
    base = master_hub_base_url()
    clean = endpoint_path if endpoint_path.startswith("/") else f"/{endpoint_path}"
    try:
        async with httpx.AsyncClient(timeout=6.0) as client:
            r = await client.post(f"{base}/api/identity{clean}", json=payload)
        return {"status_code": r.status_code, "body": r.json()}
    except Exception as exc:
        logger.debug(f"[MasterHub] identity proxy {clean} failed: {exc}")
        return None


async def fetch_master_oauth_providers(force: bool = False) -> Optional[Dict[str, Any]]:
    """Query central shamiit.com OAuth provider status (cached 60s) so dynamic domains need zero local secrets."""
    if os.environ.get("TESTING") == "1":
        return None
    now = time.time()
    if not force and _OAUTH_PROVIDERS_CACHE.get("data") and (now - float(_OAUTH_PROVIDERS_CACHE.get("ts") or 0.0)) < _OAUTH_PROVIDERS_TTL_SEC:
        return dict(_OAUTH_PROVIDERS_CACHE["data"])
    base = master_hub_base_url()
    if not base:
        return None
    for path in ("/api/identity/oauth/providers", "/api/auth/oauth/providers"):
        try:
            async with httpx.AsyncClient(timeout=4.0) as client:
                r = await client.get(f"{base}{path}")
            if r.status_code == 200:
                payload = r.json() or {}
                data = payload.get("data") if isinstance(payload.get("data"), dict) else payload
                if isinstance(data, dict) and "google" in data:
                    _OAUTH_PROVIDERS_CACHE["data"] = data
                    _OAUTH_PROVIDERS_CACHE["ts"] = now
                    return dict(data)
        except Exception as exc:
            logger.debug(f"[MasterHub] oauth providers fetch {path} skipped: {exc}")
    return _OAUTH_PROVIDERS_CACHE.get("data")


async def verify_master_google_oauth_ticket(
    oauth_ticket: str,
    code_verifier: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    """Verify and consume a central Google OAuth handoff ticket directly on shamiit.com."""
    if os.environ.get("TESTING") == "1":
        return None
    base = master_hub_base_url()
    if not base:
        return None
    try:
        async with httpx.AsyncClient(timeout=6.0) as client:
            r = await client.post(
                f"{base}/api/identity/oauth/google/verify-ticket",
                json={
                    "oauth_ticket": oauth_ticket.strip(),
                    **({"code_verifier": code_verifier} if code_verifier else {}),
                },
            )
        if r.status_code == 200:
            body = r.json() or {}
            data = body.get("data") if isinstance(body.get("data"), dict) else body
            if isinstance(data, dict) and data.get("email"):
                return data
        if r.status_code in (400, 401, 403):
            detail = "Invalid or expired Google sign-in ticket. Please try again."
            try:
                detail = str((r.json() or {}).get("detail") or detail)
            except Exception:
                pass
            raise HTTPException(status_code=r.status_code, detail=detail)
    except HTTPException:
        raise
    except Exception as exc:
        logger.debug(f"[MasterHub] oauth ticket verification call skipped: {exc}")
    return None
