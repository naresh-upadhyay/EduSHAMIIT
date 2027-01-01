from fastapi import APIRouter, Depends, HTTPException, Query, Request, UploadFile, File, Form
from fastapi.responses import FileResponse, Response
from pydantic import BaseModel
from typing import Any, Dict, List, Optional
from datetime import datetime, timedelta, timezone
from urllib.parse import urlparse
import asyncio
import base64
import hashlib
import hmac
import json
import os
import secrets
import shutil
import socket
import time
import uuid

import httpx
import psycopg2
from psycopg2.extras import RealDictCursor

from app.config import settings
from app.middleware.auth import require_permission, is_cross_institution_caller, resolve_institute_id
from app.services.minio_client import minio_client
from app.services.backup_restore_service import (
    BACKUP_ROOT_DIR,
    CRYPTO_OK,
    _derive_fernet_key,
    _default_vault_passphrase,
    _json_safe_value,
    compute_next_run_at,
    create_institute_backup_sync,
    inspect_backup_bytes_sync,
    load_backup_bytes_for_record,
    restore_institute_backup_sync,
    verify_backup_record_sync,
)

try:
    from cryptography.fernet import Fernet
except Exception:
    Fernet = None

router = APIRouter()
require_cfg_admin = require_permission("system_config.screen.main.view", "system_config.screen.main.read")

# Fixed deterministic salt only for DB secret-at-rest wrapper derived from VAULT_ENCRYPTION_KEY
_SECRET_WRAPPER_SALT = b"EduSHAMIIT_SysCfg_Sec_v1"

CONNECTOR_CATALOG: List[Dict[str, Any]] = [
    {
        "connector_code": "zoom_video",
        "category": "Video & Live",
        "display_name": "Zoom Classroom & Webinar",
        "description": "Auto-provision virtual classroom links, host tokens, and recording sync.",
        "probe_url": "https://zoom.us",
        "config_fields": [
            {"key": "account_id", "label": "Zoom Account ID", "hint": "e.g. wK2x..."},
            {"key": "client_id", "label": "OAuth Client ID", "hint": "App Client ID"},
            {"key": "default_waiting_room", "label": "Enable Waiting Room", "type": "bool"},
        ],
        "secret_fields": [
            {"key": "client_secret", "label": "OAuth Client Secret"},
            {"key": "webhook_secret_token", "label": "Webhook Verification Token"},
        ],
    },
    {
        "connector_code": "google_meet",
        "category": "Video & Live",
        "display_name": "Google Workspace & Meet",
        "description": "Sync timetables to Google Calendar and auto-attach Google Meet URLs.",
        "probe_url": "https://oauth2.googleapis.com",
        "config_fields": [
            {"key": "workspace_domain", "label": "Workspace Domain", "hint": "institute.edu.in"},
            {"key": "service_account_email", "label": "Service Account Email", "hint": "erp@project.iam.gserviceaccount.com"},
            {"key": "calendar_id", "label": "Primary Calendar ID", "hint": "primary"},
        ],
        "secret_fields": [
            {"key": "service_account_key", "label": "Private Key / API Token"},
        ],
    },
    {
        "connector_code": "whatsapp_cloud",
        "category": "Messaging & Alerts",
        "display_name": "WhatsApp Business Cloud API",
        "description": "Dispatch attendance alerts, fee receipts, and exam notices via Meta Graph API.",
        "probe_url": "https://graph.facebook.com",
        "config_fields": [
            {"key": "phone_number_id", "label": "Phone Number ID", "hint": "Meta Phone ID"},
            {"key": "waba_id", "label": "WhatsApp Business Account ID", "hint": "WABA ID"},
            {"key": "api_version", "label": "Graph API Version", "hint": "v20.0"},
        ],
        "secret_fields": [
            {"key": "access_token", "label": "Permanent System User Token"},
        ],
    },
    {
        "connector_code": "google_oauth",
        "category": "Identity & SSO",
        "display_name": "Google OIDC / SSO",
        "description": "Allow staff, teachers, and students to sign in using institutional Google accounts.",
        "probe_url": "https://accounts.google.com/.well-known/openid-configuration",
        "config_fields": [
            {"key": "client_id", "label": "OAuth2 Client ID", "hint": "xxxx.apps.googleusercontent.com"},
            {"key": "hosted_domain", "label": "Restrict Hosted Domain (hd)", "hint": "Optional domain filter"},
        ],
        "secret_fields": [
            {"key": "client_secret", "label": "OAuth2 Client Secret"},
        ],
    },
    {
        "connector_code": "saml_sso",
        "category": "Identity & SSO",
        "display_name": "SAML 2.0 Enterprise IdP",
        "description": "Federated login with Microsoft Entra ID, Okta, or OneLogin using SAML assertions.",
        "probe_url": None,
        "config_fields": [
            {"key": "entity_id", "label": "IdP Entity ID / Issuer", "hint": "https://sts.windows.net/..."},
            {"key": "sso_url", "label": "Single Sign-On URL", "hint": "https://login.microsoftonline.com/.../saml2"},
            {"key": "metadata_url", "label": "Metadata XML URL", "hint": "Optional auto-sync metadata URL"},
        ],
        "secret_fields": [
            {"key": "x509_cert_pem", "label": "IdP X.509 Certificate PEM"},
        ],
    },
    {
        "connector_code": "biometric_broker",
        "category": "Hardware & IoT",
        "display_name": "Biometric & RFID Sync Broker",
        "description": "Real-time punch ingestion from campus ZKTeco / eSSL turnstile & classroom readers.",
        "probe_url": None,
        "config_fields": [
            {"key": "broker_host", "label": "Broker Host / IP", "hint": "192.168.1.50 or broker.campus.local"},
            {"key": "broker_port", "label": "TCP Port", "hint": "4370"},
            {"key": "sync_window", "label": "Daily Sync Window", "hint": "08:00 - 10:30 AM"},
        ],
        "secret_fields": [
            {"key": "device_api_key", "label": "Device Push Secret Key"},
        ],
    },
    {
        "connector_code": "tally_erp",
        "category": "Finance & Storage",
        "display_name": "TallyPrime / Accounting Bridge",
        "description": "Export fee ledgers, GST vouchers, and payroll journals to Tally or Zoho Books.",
        "probe_url": None,
        "config_fields": [
            {"key": "endpoint_url", "label": "Connector Bridge URL", "hint": "http://accounts.campus.local:9000"},
            {"key": "company_name", "label": "Ledger Company Name", "hint": "Institute Trust FY26-27"},
        ],
        "secret_fields": [
            {"key": "sync_token", "label": "Bridge Auth Token"},
        ],
    },
    {
        "connector_code": "s3_cloud_storage",
        "category": "Finance & Storage",
        "display_name": "S3 / MinIO Archive Mirror",
        "description": "Off-site encrypted backup vault and media asset replication using S3 protocol.",
        "probe_url": None,
        "config_fields": [
            {"key": "endpoint_url", "label": "S3 Endpoint URL", "hint": "https://s3.ap-south-1.amazonaws.com"},
            {"key": "bucket_name", "label": "Target Bucket Name", "hint": "edushamiit-dr-vault"},
            {"key": "region", "label": "Region", "hint": "ap-south-1"},
        ],
        "secret_fields": [
            {"key": "access_key", "label": "Access Key ID"},
            {"key": "secret_key", "label": "Secret Access Key"},
        ],
    },
    {
        "connector_code": "openai_shami",
        "category": "AI & Analytics",
        "display_name": "Shami AI Gateway Override",
        "description": "Custom institutional LLM endpoint or API key budget override for AI Smart Insights.",
        "probe_url": "https://generativelanguage.googleapis.com",
        "config_fields": [
            {"key": "provider", "label": "Model Provider", "hint": "gemini / openai / anthropic"},
            {"key": "model_name", "label": "Model Name", "hint": "gemini-2.5-flash"},
            {"key": "base_url", "label": "Custom Gateway Base URL", "hint": "Optional OpenAI-compatible URL"},
        ],
        "secret_fields": [
            {"key": "api_key", "label": "Provider API Key"},
        ],
    },
]
CONNECTOR_BY_CODE = {c["connector_code"]: c for c in CONNECTOR_CATALOG}

WEBHOOK_EVENT_CATALOG = [
    {"event": "student.enrolled", "label": "Student Enrolled", "module": "Students"},
    {"event": "fee.invoice_paid", "label": "Fee Invoice Paid", "module": "Finance"},
    {"event": "attendance.marked", "label": "Attendance Batch Marked", "module": "Attendance"},
    {"event": "exam.results_published", "label": "Exam Results Published", "module": "Exams"},
    {"event": "live_class.started", "label": "Live Class Started", "module": "Live Classes"},
    {"event": "work_item.completed", "label": "Work Item Completed & XP Awarded", "module": "Work"},
    {"event": "backup.completed", "label": "Disaster Recovery Backup Completed", "module": "System"},
    {"event": "user.role_updated", "label": "User Role / Permission Changed", "module": "Security"},
]


async def _exec_sql(sql_str: str, params: tuple = (), fetch: bool = True):
    """Execute SQL asynchronously using the shared db_pool."""
    from app.services.db_pool import exec_sql as _pooled_exec_sql
    return await _pooled_exec_sql(sql_str, params, fetch=fetch)


def _encrypt_secrets_dict(secrets_map: Dict[str, str]) -> Optional[str]:
    clean = {k: str(v) for k, v in (secrets_map or {}).items() if v is not None and str(v).strip() != ""}
    if not clean:
        return None
    raw = json.dumps(clean, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    if CRYPTO_OK and Fernet is not None:
        key = _derive_fernet_key(_default_vault_passphrase(), _SECRET_WRAPPER_SALT)
        token = "FERNET:" + Fernet(key).encrypt(raw).decode("ascii")
    else:
        raise RuntimeError("Cryptography (Fernet) library is required to encrypt integration secrets safely")
    return json.dumps({"enc": token})


def _decrypt_secrets_dict(blob: Any) -> Dict[str, str]:
    if not blob:
        return {}
    token = blob
    if isinstance(blob, dict):
        token = blob.get("enc") or ""
    elif isinstance(blob, str) and blob.lstrip().startswith("{"):
        try:
            parsed = json.loads(blob)
            if isinstance(parsed, dict):
                token = parsed.get("enc") or ""
        except Exception:
            pass
    if not token or not isinstance(token, str):
        return {}
    try:
        if token.startswith("FERNET:") and CRYPTO_OK and Fernet is not None:
            key = _derive_fernet_key(_default_vault_passphrase(), _SECRET_WRAPPER_SALT)
            raw = Fernet(key).decrypt(token[7:].encode("ascii"))
            return json.loads(raw.decode("utf-8"))
        if token.startswith("B64:"):
            raw = base64.b64decode(token[4:])
            return json.loads(raw.decode("utf-8"))
    except Exception:
        return {}
    return {}


def _mask_secret(val: Optional[str]) -> str:
    if not val:
        return ""
    s = str(val)
    if len(s) <= 8:
        return "••••" + s[-2:]
    return f"{s[:6]}••••{s[-4:]}"


def _resolve_target_institute(user: dict, institute_id: Optional[str], require_concrete: bool = False) -> Optional[str]:
    cleaned = None if (not institute_id or institute_id == "All Institutions") else str(institute_id).strip()
    if not is_cross_institution_caller(user):
        return str(resolve_institute_id(user, cleaned))
    if cleaned:
        return cleaned
    if not require_concrete:
        return None
    # Cross-institution caller without concrete selection: fallback to caller's home institute if set
    home_sid = user.get("institute_id")
    if home_sid:
        return str(home_sid)
    return None


async def _ensure_concrete_institute(user: dict, institute_id: Optional[str]) -> str:
    sid = _resolve_target_institute(user, institute_id, require_concrete=True)
    if sid:
        rows = await _exec_sql("SELECT id::text AS id FROM public.institutes WHERE id = %s::uuid LIMIT 1;", (sid,))
        if rows:
            return rows[0]["id"]
        raise HTTPException(status_code=404, detail="Selected institution not found")
    # Fallback to first active institute only for cross-institution platform callers
    if is_cross_institution_caller(user):
        rows = await _exec_sql("SELECT id::text AS id FROM public.institutes ORDER BY created_at ASC LIMIT 1;")
        if rows:
            return rows[0]["id"]
    raise HTTPException(status_code=400, detail="Concrete institution institute_id is required for this operation")


def _validate_webhook_url(raw_url: str) -> str:
    from app.core.ssrf import validate_external_url
    return validate_external_url(raw_url, allow_local_echo=True)


def _write_cfg_audit(user: dict, event_type: str, resource_id: Optional[str], institute_id: Optional[str], details: Dict[str, Any]):
    try:
        from app.services.db_pool import call_sp_tx_sync
        call_sp_tx_sync(
            "fn_system_config_write_audit",
            "%s::uuid, %s::uuid, %s, %s, %s, %s::jsonb",
            (
                institute_id,
                user.get("id"),
                user.get("email"),
                event_type,
                resource_id,
                json.dumps(_json_safe_value(details)),
            ),
        )
    except Exception:
        pass


# ==============================================================================
# 1. INTEGRATIONS HUB + WEBHOOKS STUDIO
# ==============================================================================

class ConnectorSaveRequest(BaseModel):
    institute_id: Optional[str] = None
    is_enabled: bool = True
    config_json: Dict[str, Any] = {}
    secrets: Dict[str, str] = {}


class WebhookCreateRequest(BaseModel):
    institute_id: Optional[str] = None
    name: str
    endpoint_url: str
    subscribed_events: List[str] = ["student.enrolled", "fee.invoice_paid"]
    is_active: bool = True


class WebhookUpdateRequest(BaseModel):
    name: Optional[str] = None
    endpoint_url: Optional[str] = None
    subscribed_events: Optional[List[str]] = None
    is_active: Optional[bool] = None
    reset_circuit: Optional[bool] = None


class WebhookTestRequest(BaseModel):
    event_type: str = "webhook.test"
    payload_override: Optional[Dict[str, Any]] = None


@router.get("/integrations/overview")
async def get_integrations_overview(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, institute_id)

    conn_rows = await _exec_sql(
        """
        SELECT id, institute_id, connector_code, category, display_name, is_enabled,
               config_json, secrets_enc, health_status, last_tested_at, last_error, updated_at
        FROM public.institute_integration_connectors
        WHERE institute_id = %s::uuid
        ORDER BY connector_code;
        """,
        (target_sid,),
    )
    saved_map = {r["connector_code"]: r for r in conn_rows}

    connectors_out = []
    for meta in CONNECTOR_CATALOG:
        code = meta["connector_code"]
        saved = saved_map.get(code)
        decrypted_sec = _decrypt_secrets_dict(saved.get("secrets_enc")) if saved else {}
        masked_secrets = {
            sf["key"]: _mask_secret(decrypted_sec.get(sf["key"]))
            for sf in meta["secret_fields"]
        }
        has_secrets = {
            sf["key"]: bool(decrypted_sec.get(sf["key"]))
            for sf in meta["secret_fields"]
        }
        connectors_out.append({
            "connector_code": code,
            "category": meta["category"],
            "display_name": meta["display_name"],
            "description": meta["description"],
            "config_fields": meta["config_fields"],
            "secret_fields": meta["secret_fields"],
            "is_enabled": bool(saved["is_enabled"]) if saved else False,
            "is_configured": bool(saved and (saved.get("config_json") or decrypted_sec)),
            "config_json": (saved.get("config_json") or {}) if saved else {},
            "has_secrets": has_secrets,
            "masked_secrets": masked_secrets,
            "health_status": saved.get("health_status") if saved else "unconfigured",
            "last_tested_at": saved.get("last_tested_at") if saved else None,
            "last_error": saved.get("last_error") if saved else None,
            "updated_at": saved.get("updated_at") if saved else None,
        })

    wh_rows = await _exec_sql(
        """
        SELECT id, institute_id, name, endpoint_url, subscribed_events, signing_secret,
               secondary_secret, rotation_expires_at, is_active, consecutive_failures,
               circuit_open, last_delivery_at, last_status_code, last_latency_ms, created_at, updated_at
        FROM public.institute_webhook_endpoints
        WHERE institute_id = %s::uuid
        ORDER BY created_at DESC;
        """,
        (target_sid,),
    )
    webhooks_out = []
    for w in wh_rows:
        webhooks_out.append({
            "id": w["id"],
            "institute_id": w["institute_id"],
            "name": w["name"],
            "endpoint_url": w["endpoint_url"],
            "subscribed_events": w.get("subscribed_events") or [],
            "signing_secret_preview": _mask_secret(w.get("signing_secret")),
            "has_secondary_secret": bool(w.get("secondary_secret")),
            "rotation_expires_at": w.get("rotation_expires_at"),
            "is_active": w["is_active"],
            "consecutive_failures": w["consecutive_failures"],
            "circuit_open": w["circuit_open"],
            "last_delivery_at": w["last_delivery_at"],
            "last_status_code": w["last_status_code"],
            "last_latency_ms": w["last_latency_ms"],
            "created_at": w["created_at"],
        })

    deliveries = await _exec_sql(
        """
        SELECT d.id, d.webhook_id, w.name AS webhook_name, w.endpoint_url,
               d.event_id, d.event_type, d.status_code, d.latency_ms,
               d.response_body, d.attempt_count, d.status, d.error_message, d.created_at
        FROM public.institute_webhook_deliveries d
        JOIN public.institute_webhook_endpoints w ON w.id = d.webhook_id
        WHERE d.institute_id = %s::uuid
        ORDER BY d.created_at DESC
        LIMIT 30;
        """,
        (target_sid,),
    )

    return {
        "success": True,
        "data": {
            "institute_id": target_sid,
            "connectors": connectors_out,
            "webhooks": webhooks_out,
            "deliveries": deliveries,
            "event_catalog": WEBHOOK_EVENT_CATALOG,
            "summary": {
                "total_connectors": len(connectors_out),
                "enabled_connectors": sum(1 for c in connectors_out if c["is_enabled"]),
                "healthy_connectors": sum(1 for c in connectors_out if c["health_status"] == "healthy"),
                "active_webhooks": sum(1 for w in webhooks_out if w["is_active"] and not w["circuit_open"]),
                "open_circuits": sum(1 for w in webhooks_out if w["circuit_open"]),
            },
        },
    }


@router.put("/integrations/connectors/{connector_code}")
async def save_connector_config(
    connector_code: str,
    body: ConnectorSaveRequest,
    user=Depends(require_cfg_admin),
):
    meta = CONNECTOR_BY_CODE.get(connector_code)
    if not meta:
        raise HTTPException(status_code=404, detail=f"Unknown connector '{connector_code}'")
    target_sid = await _ensure_concrete_institute(user, body.institute_id)

    existing = await _exec_sql(
        "SELECT id, secrets_enc FROM public.institute_integration_connectors WHERE institute_id = %s::uuid AND connector_code = %s;",
        (target_sid, connector_code),
    )
    merged_secrets = _decrypt_secrets_dict(existing[0]["secrets_enc"]) if existing else {}
    for k, v in (body.secrets or {}).items():
        if v is not None and str(v).strip() != "":
            merged_secrets[k] = str(v).strip()

    enc_blob = _encrypt_secrets_dict(merged_secrets)
    rows = await _exec_sql(
        """
        INSERT INTO public.institute_integration_connectors (
            institute_id, connector_code, category, display_name, is_enabled,
            config_json, secrets_enc, updated_by, updated_at
        )
        VALUES (%s::uuid, %s, %s, %s, %s, %s::jsonb, %s::jsonb, %s::uuid, NOW())
        ON CONFLICT (institute_id, connector_code) DO UPDATE SET
            is_enabled = EXCLUDED.is_enabled,
            config_json = EXCLUDED.config_json,
            secrets_enc = COALESCE(EXCLUDED.secrets_enc, public.institute_integration_connectors.secrets_enc),
            updated_by = EXCLUDED.updated_by,
            updated_at = NOW()
        RETURNING id, connector_code, is_enabled, health_status, updated_at;
        """,
        (
            target_sid,
            connector_code,
            meta["category"],
            meta["display_name"],
            body.is_enabled,
            json.dumps(body.config_json or {}),
            enc_blob,
            user.get("id"),
        ),
    )
    await asyncio.to_thread(_write_cfg_audit, user, "INTEGRATION_CONNECTOR_SAVED", connector_code, target_sid, {"enabled": body.is_enabled})
    return {"success": True, "data": rows[0] if rows else {}}


@router.post("/integrations/connectors/{connector_code}/test")
async def test_connector_health(
    connector_code: str,
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    meta = CONNECTOR_BY_CODE.get(connector_code)
    if not meta:
        raise HTTPException(status_code=404, detail=f"Unknown connector '{connector_code}'")
    target_sid = await _ensure_concrete_institute(user, institute_id)

    rows = await _exec_sql(
        "SELECT * FROM public.institute_integration_connectors WHERE institute_id = %s::uuid AND connector_code = %s;",
        (target_sid, connector_code),
    )
    saved = rows[0] if rows else None
    cfg = (saved.get("config_json") or {}) if saved else {}
    sec = _decrypt_secrets_dict(saved.get("secrets_enc")) if saved else {}

    t0 = time.perf_counter()
    status = "healthy"
    detail = ""
    err_msg: Optional[str] = None

    try:
        if connector_code == "s3_cloud_storage":
            bucket = cfg.get("bucket_name") or minio_client.bucket_name
            ep = cfg.get("endpoint_url")
            ak = sec.get("access_key")
            sk = sec.get("secret_key")
            if ep and ak and sk:
                import boto3
                from botocore.client import Config as BotoConfig
                c = boto3.client(
                    "s3",
                    endpoint_url=ep,
                    aws_access_key_id=ak,
                    aws_secret_access_key=sk,
                    region_name=cfg.get("region") or "us-east-1",
                    config=BotoConfig(signature_version="s3v4", connect_timeout=4, retries={"max_attempts": 1}),
                )
                await asyncio.to_thread(c.head_bucket, Bucket=bucket)
                detail = f"Verified S3 bucket '{bucket}' via {ep}"
            elif minio_client.s3:
                await asyncio.to_thread(minio_client.s3.head_bucket, Bucket=minio_client.bucket_name)
                detail = f"Verified internal Storage bucket '{minio_client.bucket_name}'"
            else:
                # Test Supabase Storage REST reachability
                sb_url = os.environ.get("SUPABASE_URL", "http://kong:8000").rstrip("/")
                async with httpx.AsyncClient(timeout=4.0) as client:
                    r = await client.get(f"{sb_url}/storage/v1/bucket")
                    detail = f"Storage gateway reachable (HTTP {r.status_code})"
        elif connector_code == "biometric_broker":
            host = (cfg.get("broker_host") or "").strip()
            port = int(cfg.get("broker_port") or 4370)
            if not host:
                raise ValueError("Broker Host / IP is not configured")
            from app.core.ssrf import validate_external_tcp_host
            validate_external_tcp_host(host, port)
            def _tcp_check():
                with socket.create_connection((host, port), timeout=3.0):
                    return True
            await asyncio.to_thread(_tcp_check)
            detail = f"TCP handshake succeeded to {host}:{port}"
        else:
            # Validate required config keys & optional URL reachability probe
            probe = cfg.get("metadata_url") or cfg.get("endpoint_url") or cfg.get("base_url") or meta.get("probe_url")
            has_any_cfg = any(bool(v) for v in cfg.values()) or bool(sec)
            if not has_any_cfg:
                status = "unconfigured"
                detail = "No credentials or endpoint parameters configured yet"
                err_msg = detail
            elif probe:
                from app.core.ssrf import validate_external_url
                safe_probe = validate_external_url(str(probe))
                parsed = urlparse(safe_probe)
                async with httpx.AsyncClient(timeout=5.0, follow_redirects=False) as client:
                    resp = await client.get(safe_probe)
                    detail = f"HTTP {resp.status_code} reachable at {parsed.netloc}"
                    if resp.status_code >= 500:
                        status = "degraded"
                        err_msg = detail
            else:
                detail = "Configuration schema and encrypted secret store validated"
    except Exception as e:
        status = "degraded"
        err_msg = str(e)
        detail = err_msg

    latency_ms = round((time.perf_counter() - t0) * 1000, 1)

    await _exec_sql(
        """
        INSERT INTO public.institute_integration_connectors (
            institute_id, connector_code, category, display_name, is_enabled,
            config_json, health_status, last_tested_at, last_error, updated_by, updated_at
        )
        VALUES (%s::uuid, %s, %s, %s, %s, %s::jsonb, %s, NOW(), %s, %s::uuid, NOW())
        ON CONFLICT (institute_id, connector_code) DO UPDATE SET
            health_status = EXCLUDED.health_status,
            last_tested_at = NOW(),
            last_error = EXCLUDED.last_error,
            updated_at = NOW();
        """,
        (
            target_sid,
            connector_code,
            meta["category"],
            meta["display_name"],
            bool(saved["is_enabled"]) if saved else False,
            json.dumps(cfg),
            status,
            err_msg,
            user.get("id"),
        ),
    )
    return {
        "success": status == "healthy",
        "data": {
            "connector_code": connector_code,
            "health_status": status,
            "latency_ms": latency_ms,
            "message": detail,
        },
    }


@router.post("/webhooks")
async def create_webhook_endpoint(
    body: WebhookCreateRequest,
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, body.institute_id)
    clean_url = _validate_webhook_url(body.endpoint_url)
    secret_val = "whsec_" + secrets.token_hex(24)

    rows = await _exec_sql(
        """
        INSERT INTO public.institute_webhook_endpoints (
            institute_id, name, endpoint_url, subscribed_events, signing_secret, is_active, created_by
        )
        VALUES (%s::uuid, %s, %s, %s::text[], %s, %s, %s::uuid)
        RETURNING *;
        """,
        (
            target_sid,
            body.name.strip(),
            clean_url,
            list(body.subscribed_events or ["webhook.test"]),
            secret_val,
            body.is_active,
            user.get("id"),
        ),
    )
    row = rows[0]
    row["signing_secret_once"] = secret_val
    row["signing_secret_preview"] = _mask_secret(secret_val)
    row.pop("signing_secret", None)
    await asyncio.to_thread(_write_cfg_audit, user, "WEBHOOK_CREATED", str(row["id"]), target_sid, {"url": clean_url})
    return {"success": True, "data": row}


@router.put("/webhooks/{webhook_id}")
async def update_webhook_endpoint(
    webhook_id: str,
    body: WebhookUpdateRequest,
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, institute_id)
    existing = await _exec_sql(
        "SELECT * FROM public.institute_webhook_endpoints WHERE id = %s::uuid AND institute_id = %s::uuid;",
        (webhook_id, target_sid),
    )
    if not existing:
        raise HTTPException(status_code=404, detail="Webhook endpoint not found for this institution")
    cur_row = existing[0]
    new_url = _validate_webhook_url(body.endpoint_url) if body.endpoint_url else cur_row["endpoint_url"]
    new_name = body.name.strip() if body.name else cur_row["name"]
    new_events = body.subscribed_events if body.subscribed_events is not None else (cur_row.get("subscribed_events") or [])
    new_active = body.is_active if body.is_active is not None else cur_row["is_active"]
    reset_cb = bool(body.reset_circuit)

    rows = await _exec_sql(
        """
        UPDATE public.institute_webhook_endpoints
        SET name = %s,
            endpoint_url = %s,
            subscribed_events = %s::text[],
            is_active = %s,
            consecutive_failures = CASE WHEN %s THEN 0 ELSE consecutive_failures END,
            circuit_open = CASE WHEN %s THEN FALSE ELSE circuit_open END,
            updated_at = NOW()
        WHERE id = %s::uuid AND institute_id = %s::uuid
        RETURNING id, name, endpoint_url, subscribed_events, is_active, consecutive_failures, circuit_open, updated_at;
        """,
        (new_name, new_url, list(new_events), new_active, reset_cb, reset_cb, webhook_id, target_sid),
    )
    return {"success": True, "data": rows[0]}


@router.delete("/webhooks/{webhook_id}")
async def delete_webhook_endpoint(
    webhook_id: str,
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, institute_id)
    deleted = await _exec_sql(
        "DELETE FROM public.institute_webhook_endpoints WHERE id = %s::uuid AND institute_id = %s::uuid RETURNING id;",
        (webhook_id, target_sid),
    )
    if not deleted:
        raise HTTPException(status_code=404, detail="Webhook endpoint not found")
    return {"success": True, "message": "Webhook endpoint removed"}


@router.post("/webhooks/{webhook_id}/rotate-secret")
async def rotate_webhook_secret(
    webhook_id: str,
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, institute_id)
    new_secret = "whsec_" + secrets.token_hex(24)
    rows = await _exec_sql(
        """
        UPDATE public.institute_webhook_endpoints
        SET secondary_secret = signing_secret,
            signing_secret = %s,
            rotation_expires_at = NOW() + INTERVAL '24 hours',
            updated_at = NOW()
        WHERE id = %s::uuid AND institute_id = %s::uuid
        RETURNING id, name, rotation_expires_at;
        """,
        (new_secret, webhook_id, target_sid),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Webhook endpoint not found")
    await asyncio.to_thread(_write_cfg_audit, user, "WEBHOOK_SECRET_ROTATED", webhook_id, target_sid, {})
    return {
        "success": True,
        "data": {
            "id": rows[0]["id"],
            "new_secret": new_secret,
            "signing_secret_preview": _mask_secret(new_secret),
            "rotation_expires_at": rows[0]["rotation_expires_at"],
            "message": "Dual-secret rotation started. Previous secret remains valid (v0) for 24 hours.",
        },
    }


@router.post("/webhooks/{webhook_id}/reveal-secret")
async def reveal_webhook_secret(
    webhook_id: str,
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, institute_id)
    rows = await _exec_sql(
        "SELECT id, signing_secret FROM public.institute_webhook_endpoints WHERE id = %s::uuid AND institute_id = %s::uuid;",
        (webhook_id, target_sid),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Webhook endpoint not found")
    await asyncio.to_thread(_write_cfg_audit, user, "WEBHOOK_SECRET_REVEALED", webhook_id, target_sid, {})
    return {"success": True, "data": {"id": webhook_id, "signing_secret": rows[0]["signing_secret"]}}


def _webhook_dispatch_candidates(raw_url: str) -> List[tuple]:
    """
    Resolves outbound webhook URLs cleanly across Docker and host boundaries.
    If an institution configures a loopback URL (such as the Built-in HMAC Echo Verifier
    on http://localhost:8082/api/admin/system-config/webhooks/echo-receiver), calls inside
    a Docker container route to the in-container FastAPI listener (127.0.0.1:8000) or host
    gateway (host.docker.internal) rather than failing ECONNREFUSED on container loopback.
    """
    u = (raw_url or "").strip()
    parsed = urlparse(u)
    host = (parsed.hostname or "").lower()
    if host not in ("localhost", "127.0.0.1", "::1") or not os.path.exists("/.dockerenv"):
        return [(u, None)]

    path_q = (parsed.path or "/") + (f"?{parsed.query}" if parsed.query else "")
    port = parsed.port
    netloc = parsed.netloc
    candidates: List[tuple] = []

    norm_path = parsed.path or ""
    if (
        norm_path.rstrip("/").endswith("/webhooks/echo-receiver")
        or (port == 8082 and norm_path.startswith("/api/"))
        or port == 8000
    ):
        candidates.append((f"http://127.0.0.1:8000{path_q}", None))

    port_suffix = f":{port}" if port else ""
    candidates.append((f"{parsed.scheme}://host.docker.internal{port_suffix}{path_q}", netloc))
    candidates.append((u, None))
    return candidates


async def _dispatch_signed_webhook(endpoint_row: Dict[str, Any], event_type: str, payload_dict: Dict[str, Any], attempt_count: int = 1) -> Dict[str, Any]:
    event_id = str(uuid.uuid4())
    ts = str(int(time.time()))
    envelope = {
        "id": event_id,
        "event": event_type,
        "created_at": datetime.now(timezone.utc).isoformat(),
        "institute_id": str(endpoint_row["institute_id"]),
        "data": payload_dict,
    }
    body_bytes = json.dumps(envelope, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    signed_input = f"{ts}.".encode("utf-8") + body_bytes

    primary_sig = hmac.new(
        str(endpoint_row["signing_secret"]).encode("utf-8"),
        signed_input,
        hashlib.sha256,
    ).hexdigest()
    sig_parts = [f"t={ts}", f"v1={primary_sig}"]

    sec2 = endpoint_row.get("secondary_secret")
    rot_exp = endpoint_row.get("rotation_expires_at")
    if sec2:
        still_valid = True
        if isinstance(rot_exp, str):
            try:
                still_valid = datetime.fromisoformat(rot_exp.replace("Z", "+00:00")) > datetime.now(timezone.utc)
            except Exception:
                still_valid = True
        if still_valid:
            v0_sig = hmac.new(str(sec2).encode("utf-8"), signed_input, hashlib.sha256).hexdigest()
            sig_parts.append(f"v0={v0_sig}")

    req_headers = {
        "Content-Type": "application/json",
        "User-Agent": "EduSHAMIIT-Webhook/2.0",
        "X-EduSHAMIIT-Event": event_type,
        "X-EduSHAMIIT-Delivery": event_id,
        "X-EduSHAMIIT-Timestamp": ts,
        "X-EduSHAMIIT-Signature-256": ",".join(sig_parts),
    }

    t0 = time.perf_counter()
    status_code: Optional[int] = None
    resp_body = ""
    err_msg: Optional[str] = None
    delivery_status = "delivered"

    try:
        safe_endpoint_url = _validate_webhook_url(str(endpoint_row["endpoint_url"]))
    except Exception as ssrf_exc:
        delivery_status = "failed"
        err_msg = f"SSRF URL blocked: {ssrf_exc}"
        safe_endpoint_url = ""

    candidates = _webhook_dispatch_candidates(safe_endpoint_url) if safe_endpoint_url else []
    try:
        if not safe_endpoint_url:
            raise ValueError(err_msg or "Invalid webhook URL")
        async with httpx.AsyncClient(timeout=8.0, follow_redirects=False) as client:
            last_conn_err: Optional[Exception] = None
            for target_url, host_hdr in candidates:
                call_headers = dict(req_headers)
                if host_hdr:
                    call_headers["Host"] = host_hdr
                try:
                    resp = await client.post(target_url, content=body_bytes, headers=call_headers)
                    status_code = resp.status_code
                    resp_body = (resp.text or "")[:1500]
                    if status_code < 200 or status_code >= 300:
                        delivery_status = "failed"
                        err_msg = f"HTTP {status_code}"
                    last_conn_err = None
                    break
                except (httpx.ConnectError, httpx.ConnectTimeout) as conn_exc:
                    last_conn_err = conn_exc
                    continue
            if last_conn_err is not None:
                raise last_conn_err
    except Exception as e:
        delivery_status = "failed"
        err_msg = str(e)[:500]

    latency_ms = int((time.perf_counter() - t0) * 1000)

    await _exec_sql(
        """
        INSERT INTO public.institute_webhook_deliveries (
            institute_id, webhook_id, event_id, event_type, request_headers, payload_json,
            status_code, latency_ms, response_body, attempt_count, status, error_message
        )
        VALUES (%s::uuid, %s::uuid, %s, %s, %s::jsonb, %s::jsonb, %s, %s, %s, %s, %s, %s);
        """,
        (
            str(endpoint_row["institute_id"]),
            str(endpoint_row["id"]),
            event_id,
            event_type,
            json.dumps(req_headers),
            json.dumps(envelope),
            status_code,
            latency_ms,
            resp_body,
            attempt_count,
            delivery_status,
            err_msg,
        ),
    )

    if delivery_status == "delivered":
        await _exec_sql(
            """
            UPDATE public.institute_webhook_endpoints
            SET consecutive_failures = 0,
                circuit_open = FALSE,
                last_delivery_at = NOW(),
                last_status_code = %s,
                last_latency_ms = %s,
                updated_at = NOW()
            WHERE id = %s::uuid;
            """,
            (status_code, latency_ms, str(endpoint_row["id"])),
        )
    else:
        await _exec_sql(
            """
            UPDATE public.institute_webhook_endpoints
            SET consecutive_failures = consecutive_failures + 1,
                circuit_open = CASE WHEN consecutive_failures + 1 >= 5 THEN TRUE ELSE circuit_open END,
                last_delivery_at = NOW(),
                last_status_code = %s,
                last_latency_ms = %s,
                updated_at = NOW()
            WHERE id = %s::uuid;
            """,
            (status_code, latency_ms, str(endpoint_row["id"])),
        )

    return {
        "event_id": event_id,
        "event_type": event_type,
        "status": delivery_status,
        "status_code": status_code,
        "latency_ms": latency_ms,
        "response_body": resp_body,
        "error_message": err_msg,
        "signature_header": req_headers["X-EduSHAMIIT-Signature-256"],
    }


async def emit_domain_webhook_event(institute_id: Optional[str], event_type: str, payload_dict: Dict[str, Any]) -> int:
    """Best-effort dispatch to active institute webhook endpoints subscribed to event_type."""
    if not institute_id:
        return 0
    try:
        endpoints = await _exec_sql(
            """
            SELECT * FROM public.institute_webhook_endpoints
            WHERE institute_id = %s::uuid
              AND is_active = TRUE
              AND COALESCE(circuit_open, FALSE) = FALSE
              AND (subscribed_events IS NULL OR cardinality(subscribed_events) = 0 OR %s = ANY(subscribed_events) OR '*' = ANY(subscribed_events));
            """,
            (str(institute_id), event_type),
        ) or []
        dispatched = 0
        for ep in endpoints:
            try:
                await _dispatch_signed_webhook(ep, event_type, payload_dict, attempt_count=1)
                dispatched += 1
            except Exception:
                pass
        return dispatched
    except Exception:
        return 0


@router.post("/webhooks/{webhook_id}/test")
async def test_webhook_delivery(
    webhook_id: str,
    body: WebhookTestRequest,
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, institute_id)
    rows = await _exec_sql(
        "SELECT * FROM public.institute_webhook_endpoints WHERE id = %s::uuid AND institute_id = %s::uuid;",
        (webhook_id, target_sid),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Webhook endpoint not found")
    payload = body.payload_override or {
        "test": True,
        "triggered_by": user.get("email"),
        "institution_id": target_sid,
        "message": "Signed test delivery from EduSHAMIIT Integrations Hub",
    }
    res = await _dispatch_signed_webhook(rows[0], body.event_type or "webhook.test", payload, attempt_count=1)
    return {"success": res["status"] == "delivered", "data": res}


@router.post("/webhooks/deliveries/{delivery_id}/replay")
async def replay_webhook_delivery(
    delivery_id: str,
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, institute_id)
    rows = await _exec_sql(
        """
        SELECT d.*, w.id AS ep_id, w.endpoint_url, w.signing_secret, w.secondary_secret, w.rotation_expires_at
        FROM public.institute_webhook_deliveries d
        JOIN public.institute_webhook_endpoints w ON w.id = d.webhook_id
        WHERE d.id = %s::uuid AND d.institute_id = %s::uuid;
        """,
        (delivery_id, target_sid),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Delivery log entry not found")
    d = rows[0]
    ep_row = {
        "id": d["ep_id"],
        "institute_id": d["institute_id"],
        "endpoint_url": d["endpoint_url"],
        "signing_secret": d["signing_secret"],
        "secondary_secret": d.get("secondary_secret"),
        "rotation_expires_at": d.get("rotation_expires_at"),
    }
    orig_data = (d.get("payload_json") or {}).get("data") or d.get("payload_json") or {}
    res = await _dispatch_signed_webhook(ep_row, d["event_type"], orig_data, attempt_count=int(d.get("attempt_count") or 1) + 1)
    return {"success": res["status"] == "delivered", "data": res}


@router.post("/webhooks/echo-receiver")
async def webhook_echo_receiver(request: Request):
    """Built-in safe webhook verification receiver for testing HMAC signatures."""
    raw_body = await request.body()
    sig_hdr = request.headers.get("X-EduSHAMIIT-Signature-256", "")
    evt = request.headers.get("X-EduSHAMIIT-Event", "unknown")
    delivery_id = request.headers.get("X-EduSHAMIIT-Delivery", "")
    return {
        "received": True,
        "event": evt,
        "delivery_id": delivery_id,
        "bytes_received": len(raw_body),
        "signature_header_present": bool(sig_hdr and "v1=" in sig_hdr),
    }


# ==============================================================================
# 2. INSTITUTE-ISOLATED BACKUP & DISASTER RECOVERY
# ==============================================================================

class BackupCreateRequest(BaseModel):
    institute_id: Optional[str] = None
    scope: str = "full"  # full | config | selective
    include_sections: Optional[List[str]] = None
    content_mode: str = "full_bundle"  # full_bundle | database_only | documents_only
    include_all_storage: bool = False
    destination_mode: str = "both"  # both | server | cloud | local_download
    encrypt: bool = False
    passphrase: Optional[str] = None
    notes: Optional[str] = None


class BackupScheduleUpdate(BaseModel):
    institute_id: Optional[str] = None
    is_enabled: bool = True
    frequency: str = "daily"  # hourly | daily | weekly | monthly
    run_hour_utc: int = 2
    run_minute_utc: int = 0
    retention_count: int = 10
    retention_days: int = 30
    destination_mode: str = "both"
    encrypt_backups: bool = False
    backup_scope: str = "full"
    include_sections: List[str] = ["all"]
    auto_verify_checksum: bool = True
    notify_emails: List[str] = []


class BackupVerifyRequest(BaseModel):
    institute_id: Optional[str] = None
    passphrase: Optional[str] = None


class BackupRestoreByIdRequest(BaseModel):
    institute_id: Optional[str] = None
    backup_id: str
    restore_mode: str = "replace_institute"  # replace_institute | merge_upsert
    restore_content_scope: str = "auto"  # auto | both | database_only | documents_only
    passphrase: Optional[str] = None
    create_safety_snapshot: bool = True


@router.get("/backups/overview")
async def get_backups_overview(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, institute_id)

    institute_rows = await _exec_sql("SELECT id::text AS id, name, institute_code AS code FROM public.institutes WHERE id = %s::uuid;", (target_sid,))
    institute_info = institute_rows[0] if institute_rows else {"id": target_sid, "name": "Institute", "code": ""}

    archives = await _exec_sql(
        """
        SELECT id, institute_id, backup_code, backup_type, scope, destination_mode,
               file_name, file_path, minio_object_key, size_bytes,
               total_tables, total_rows, checksum_sha256, is_encrypted,
               format_version, manifest_json, status, notes, created_by, verified_at, restored_at, created_at
        FROM public.institute_backup_archives
        WHERE institute_id = %s::uuid AND status <> 'deleted'
        ORDER BY created_at DESC
        LIMIT 50;
        """,
        (target_sid,),
    )
    for a in archives:
        fp = a.get("file_path")
        a["file_available_on_disk"] = bool(fp and os.path.isfile(fp))

    sched_rows = await _exec_sql(
        "SELECT * FROM public.institute_backup_schedules WHERE institute_id = %s::uuid;",
        (target_sid,),
    )
    sched = sched_rows[0] if sched_rows else {
        "institute_id": target_sid,
        "is_enabled": False,
        "frequency": "daily",
        "run_hour_utc": 2,
        "run_minute_utc": 0,
        "retention_count": 10,
        "retention_days": 30,
        "destination_mode": "both",
        "encrypt_backups": False,
        "backup_scope": "full",
        "include_sections": ["all"],
        "auto_verify_checksum": True,
        "notify_emails": [],
        "last_run_at": None,
        "next_run_at": None,
        "last_status": "never_run",
    }

    all_institutes = []
    if is_cross_institution_caller(user):
        all_institutes = await _exec_sql("SELECT id::text AS id, name, institute_code AS code FROM public.institutes ORDER BY name;")

    verified_count = sum(1 for a in archives if a.get("verified_at") or a.get("status") == "verified")
    total_bytes = sum(int(a.get("size_bytes") or 0) for a in archives)

    # Live storage buckets & objects telemetry so user sees exact Storage/Documents footprint
    live_storage_stats = {"buckets": 0, "objects": 0, "bytes": 0}
    try:
        st_rows = await _exec_sql(
            """
            SELECT (SELECT count(*) FROM storage.buckets) AS bcnt,
                   count(*) AS ocnt,
                   COALESCE(sum((metadata->>'size')::bigint), 0) AS obytes
            FROM storage.objects
            WHERE name NOT LIKE 'backups/%';
            """
        )
        if st_rows:
            live_storage_stats = {
                "buckets": int(st_rows[0]["bcnt"] or 0),
                "objects": int(st_rows[0]["ocnt"] or 0),
                "bytes": int(st_rows[0]["obytes"] or 0),
            }
    except Exception:
        pass

    return {
        "success": True,
        "data": {
            "institute": institute_info,
            "available_institutes": all_institutes,
            "crypto_available": CRYPTO_OK,
            "storage_dir": os.path.join(BACKUP_ROOT_DIR, target_sid),
            "live_storage_stats": live_storage_stats,
            "schedule": sched,
            "archives": archives,
            "summary": {
                "total_archives": len(archives),
                "verified_archives": verified_count,
                "total_size_bytes": total_bytes,
                "last_backup_at": archives[0]["created_at"] if archives else None,
                "next_scheduled_at": sched.get("next_run_at") if sched.get("is_enabled") else None,
            },
        },
    }


@router.post("/backups/create")
async def create_institute_backup(
    body: BackupCreateRequest,
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, body.institute_id)
    dest = body.destination_mode or "both"
    if dest == "local_download":
        dest = "server"  # Save copy on disk cleanly too for immediate streaming + download verification
    try:
        rec = await asyncio.to_thread(
            create_institute_backup_sync,
            institute_id=target_sid,
            created_by=user.get("id"),
            backup_type="manual",
            destination_mode=dest,
            scope=body.scope or "full",
            include_sections=body.include_sections,
            content_mode=body.content_mode or "full_bundle",
            include_all_storage=bool(body.include_all_storage),
            encrypt=bool(body.encrypt),
            passphrase=body.passphrase,
            notes=body.notes,
        )
        rec.pop("archive_bytes", None)
        rec_clean = _json_safe_value(rec)
        rec_clean["download_endpoint"] = f"/admin/system-config/backups/{rec_clean['id']}/download?institute_id={target_sid}"
        await asyncio.to_thread(
            _write_cfg_audit,
            user,
            "BACKUP_CREATED",
            str(rec_clean["id"]),
            target_sid,
            {"backup_code": rec_clean.get("backup_code"), "rows": rec_clean.get("total_rows"), "encrypted": rec_clean.get("is_encrypted")},
        )
        return {"success": True, "data": rec_clean}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Backup creation failed: {e}")


@router.get("/backups/{backup_id}/download")
async def download_institute_backup(
    backup_id: str,
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, institute_id)
    rows = await _exec_sql(
        "SELECT * FROM public.institute_backup_archives WHERE id = %s::uuid AND institute_id = %s::uuid AND status <> 'deleted';",
        (backup_id, target_sid),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Backup archive not found for this institution")
    rec = rows[0]
    fname = rec.get("file_name") or f"backup_{backup_id}.edubkp.json.gz"
    media_type = "application/octet-stream" if fname.endswith(".enc") else "application/gzip"
    dl_headers = {
        "Content-Disposition": f'attachment; filename="{fname}"',
        "X-Backup-SHA256": str(rec.get("checksum_sha256") or ""),
    }
    file_path = rec.get("file_path")
    if file_path and os.path.isfile(file_path):
        await asyncio.to_thread(_write_cfg_audit, user, "BACKUP_DOWNLOADED", backup_id, target_sid, {"file_name": fname})
        return FileResponse(path=file_path, media_type=media_type, filename=fname, headers=dl_headers)
    try:
        raw_bytes = await asyncio.to_thread(load_backup_bytes_for_record, rec)
    except FileNotFoundError as e:
        raise HTTPException(status_code=404, detail=str(e))

    await asyncio.to_thread(_write_cfg_audit, user, "BACKUP_DOWNLOADED", backup_id, target_sid, {"file_name": fname})
    return Response(
        content=raw_bytes,
        media_type=media_type,
        headers=dl_headers,
    )


@router.post("/backups/{backup_id}/verify")
async def verify_institute_backup(
    backup_id: str,
    body: Optional[BackupVerifyRequest] = None,
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, (body.institute_id if body and body.institute_id else institute_id))
    rows = await _exec_sql(
        "SELECT id FROM public.institute_backup_archives WHERE id = %s::uuid AND institute_id = %s::uuid AND status <> 'deleted';",
        (backup_id, target_sid),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Backup archive not found")
    try:
        res = await asyncio.to_thread(
            verify_backup_record_sync,
            backup_id=backup_id,
            verifier_user_id=user.get("id"),
            passphrase=body.passphrase if body else None,
        )
        return {"success": res["verified"], "data": res}
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Verification failed: {e}")


@router.delete("/backups/{backup_id}")
async def delete_institute_backup(
    backup_id: str,
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, institute_id)
    rows = await _exec_sql(
        "SELECT id, file_path FROM public.institute_backup_archives WHERE id = %s::uuid AND institute_id = %s::uuid;",
        (backup_id, target_sid),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Backup archive not found")
    fp = rows[0].get("file_path")
    if fp and os.path.isfile(fp):
        try:
            os.remove(fp)
        except Exception:
            pass
    await _exec_sql("UPDATE public.institute_backup_archives SET status = 'deleted' WHERE id = %s::uuid;", (backup_id,))
    return {"success": True, "message": "Backup archive deleted"}


@router.put("/backups/schedule")
async def save_backup_schedule(
    body: BackupScheduleUpdate,
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, body.institute_id)
    nxt = compute_next_run_at(body.frequency, body.run_hour_utc, body.run_minute_utc) if body.is_enabled else None
    rows = await _exec_sql(
        """
        INSERT INTO public.institute_backup_schedules (
            institute_id, is_enabled, frequency, run_hour_utc, run_minute_utc,
            retention_count, retention_days, destination_mode, encrypt_backups,
            backup_scope, include_sections, auto_verify_checksum, notify_emails,
            next_run_at, updated_by, updated_at
        )
        VALUES (
            %s::uuid, %s, %s, %s, %s,
            %s, %s, %s, %s,
            %s, %s::text[], %s, %s::text[],
            %s, %s::uuid, NOW()
        )
        ON CONFLICT (institute_id) DO UPDATE SET
            is_enabled = EXCLUDED.is_enabled,
            frequency = EXCLUDED.frequency,
            run_hour_utc = EXCLUDED.run_hour_utc,
            run_minute_utc = EXCLUDED.run_minute_utc,
            retention_count = EXCLUDED.retention_count,
            retention_days = EXCLUDED.retention_days,
            destination_mode = EXCLUDED.destination_mode,
            encrypt_backups = EXCLUDED.encrypt_backups,
            backup_scope = EXCLUDED.backup_scope,
            include_sections = EXCLUDED.include_sections,
            auto_verify_checksum = EXCLUDED.auto_verify_checksum,
            notify_emails = EXCLUDED.notify_emails,
            next_run_at = EXCLUDED.next_run_at,
            updated_by = EXCLUDED.updated_by,
            updated_at = NOW()
        RETURNING *;
        """,
        (
            target_sid,
            body.is_enabled,
            body.frequency,
            body.run_hour_utc,
            body.run_minute_utc,
            max(1, body.retention_count),
            max(1, body.retention_days),
            body.destination_mode,
            body.encrypt_backups,
            body.backup_scope,
            list(body.include_sections or ["all"]),
            body.auto_verify_checksum,
            list(body.notify_emails or []),
            nxt,
            user.get("id"),
        ),
    )
    await asyncio.to_thread(_write_cfg_audit, user, "BACKUP_SCHEDULE_UPDATED", str(rows[0]["id"]), target_sid, {"enabled": body.is_enabled, "frequency": body.frequency})
    return {"success": True, "data": rows[0]}


@router.post("/backups/inspect")
async def inspect_uploaded_backup_archive(
    file: UploadFile = File(...),
    institute_id: Optional[str] = Form(None),
    passphrase: Optional[str] = Form(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, institute_id)
    raw_bytes = await file.read()
    if not raw_bytes:
        raise HTTPException(status_code=400, detail="Uploaded backup file is empty")
    try:
        info = await asyncio.to_thread(
            inspect_backup_bytes_sync,
            raw_bytes=raw_bytes,
            target_institute_id=target_sid,
            passphrase=passphrase,
        )
        manifest_sid = (info.get("manifest") or {}).get("institute_id")
        if manifest_sid and str(manifest_sid) != str(target_sid) and not is_cross_institution_caller(user):
            raise HTTPException(status_code=403, detail="Cross-institution isolation violation: archive belongs to another institution")
        info["institute_mismatch"] = bool(manifest_sid and str(manifest_sid) != str(target_sid))
        info["target_institute_id"] = target_sid
        return {"success": True, "data": info}
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Archive inspection failed: {e}")


@router.post("/backups/restore")
async def restore_from_server_archive(
    body: BackupRestoreByIdRequest,
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, body.institute_id)
    rows = await _exec_sql(
        "SELECT * FROM public.institute_backup_archives WHERE id = %s::uuid AND institute_id = %s::uuid AND status <> 'deleted';",
        (body.backup_id, target_sid),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Backup archive not found for this institution")
    rec = rows[0]
    try:
        raw_bytes = await asyncio.to_thread(load_backup_bytes_for_record, rec)
        res = await asyncio.to_thread(
            restore_institute_backup_sync,
            raw_bytes=raw_bytes,
            caller_user_id=user.get("id"),
            target_institute_id=target_sid,
            restore_mode=body.restore_mode,
            restore_content_scope=body.restore_content_scope or "auto",
            passphrase=body.passphrase,
            create_safety_snapshot=body.create_safety_snapshot,
            source_backup_id=body.backup_id,
        )
        try:
            from app.cache.redis_client import get_redis
            rc = get_redis()
            if rc:
                await rc.flushdb()
        except Exception:
            pass
        await asyncio.to_thread(_write_cfg_audit, user, "BACKUP_RESTORED", body.backup_id, target_sid, {"mode": body.restore_mode, "rows": res.get("total_rows_restored")})
        return {"success": True, "data": res}
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Restore failed: {e}")


@router.post("/backups/restore-upload")
async def restore_from_uploaded_archive(
    file: UploadFile = File(...),
    institute_id: Optional[str] = Form(None),
    restore_mode: str = Form("replace_institute"),
    restore_content_scope: str = Form("auto"),
    passphrase: Optional[str] = Form(None),
    create_safety_snapshot: bool = Form(True),
    user=Depends(require_cfg_admin),
):
    """Cross-server / Disaster Recovery restore from an uploaded .edubkp.json.gz or .edubkp.enc file."""
    target_sid = None
    if institute_id and institute_id != "All Institutions":
        target_sid = await _ensure_concrete_institute(user, institute_id)
    raw_bytes = await file.read()
    if not raw_bytes:
        raise HTTPException(status_code=400, detail="Uploaded archive file is empty")
    try:
        # Preflight check tenant ownership BEFORE mutating anything
        info = await asyncio.to_thread(inspect_backup_bytes_sync, raw_bytes=raw_bytes, target_institute_id=target_sid, passphrase=passphrase)
        if info.get("requires_passphrase"):
            raise HTTPException(status_code=400, detail="Archive is encrypted and requires a valid passphrase")
        manifest_sid = str((info.get("manifest") or {}).get("institute_id") or "")
        if not is_cross_institution_caller(user):
            caller_sid = str(resolve_institute_id(user, target_sid))
            if manifest_sid and manifest_sid != caller_sid:
                raise HTTPException(status_code=403, detail="Cannot restore an archive belonging to a different institution")
            target_sid = caller_sid
        else:
            target_sid = manifest_sid or target_sid

        res = await asyncio.to_thread(
            restore_institute_backup_sync,
            raw_bytes=raw_bytes,
            caller_user_id=user.get("id"),
            target_institute_id=target_sid,
            restore_mode=restore_mode,
            restore_content_scope=restore_content_scope or "auto",
            passphrase=passphrase,
            create_safety_snapshot=create_safety_snapshot,
            source_backup_id=None,
        )
        try:
            from app.cache.redis_client import get_redis
            rc = get_redis()
            if rc:
                await rc.flushdb()
        except Exception:
            pass
        await asyncio.to_thread(_write_cfg_audit, user, "BACKUP_RESTORED_FROM_UPLOAD", manifest_sid, target_sid, {"file_name": file.filename, "rows": res.get("total_rows_restored")})
        return {"success": True, "data": res}
    except HTTPException:
        raise
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Disaster recovery upload restore failed: {e}")


# ==============================================================================
# 3. ADVANCED TELEMETRY, INTEGRITY SCAN & LIVE CONFIG EXPORT
# ==============================================================================

def _dir_size_bytes(path: str) -> int:
    total = 0
    if not os.path.isdir(path):
        return 0
    for root, _, files in os.walk(path):
        for fn in files:
            try:
                total += os.path.getsize(os.path.join(root, fn))
            except Exception:
                pass
    return total


@router.get("/advanced/telemetry")
async def get_advanced_telemetry(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = _resolve_target_institute(user, institute_id, require_concrete=False)

    # DB latency & activity
    db_t0 = time.perf_counter()
    db_info = {
        "online": False,
        "latency_ms": None,
        "database_size_bytes": 0,
        "active_connections": 0,
        "public_tables": 0,
        "pg_version": "",
    }
    try:
        rows = await _exec_sql(
            """
            SELECT
                pg_database_size(current_database()) AS db_bytes,
                (SELECT count(*) FROM pg_stat_activity WHERE datname = current_database()) AS conns,
                (SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public' AND table_type = 'BASE TABLE') AS tbls,
                version() AS pg_ver;
            """
        )
        db_info["latency_ms"] = round((time.perf_counter() - db_t0) * 1000, 1)
        if rows:
            db_info["online"] = True
            db_info["database_size_bytes"] = int(rows[0]["db_bytes"] or 0)
            db_info["active_connections"] = int(rows[0]["conns"] or 0)
            db_info["public_tables"] = int(rows[0]["tbls"] or 0)
            db_info["pg_version"] = str(rows[0]["pg_ver"] or "").split(",")[0]
    except Exception:
        pass

    # Redis metrics
    redis_info = {"online": False, "latency_ms": None, "keys_count": 0, "used_memory_human": "0B"}
    try:
        from app.cache.redis_client import get_redis
        rc = get_redis()
        if rc:
            rt0 = time.perf_counter()
            await rc.ping()
            redis_info["latency_ms"] = round((time.perf_counter() - rt0) * 1000, 1)
            redis_info["online"] = True
            redis_info["keys_count"] = int(await rc.dbsize())
            mem = await rc.info("memory")
            redis_info["used_memory_human"] = mem.get("used_memory_human") or "0B"
    except Exception:
        pass

    # Disk & Backup vault metrics
    disk_total, disk_used, disk_free = shutil.disk_usage("/")
    vault_dir = os.path.join(BACKUP_ROOT_DIR, target_sid) if target_sid else BACKUP_ROOT_DIR
    vault_bytes = await asyncio.to_thread(_dir_size_bytes, vault_dir)

    uptime_str = "N/A"
    try:
        with open("/proc/uptime", "r") as f:
            secs = float(f.readline().split()[0])
            uptime_str = f"{int(secs // 86400)}d {int((secs % 86400) // 3600)}h {int((secs % 3600) // 60)}m"
    except Exception:
        pass

    return {
        "success": True,
        "data": {
            "institute_id": target_sid,
            "environment": settings.ENVIRONMENT,
            "uptime": uptime_str,
            "database": db_info,
            "redis": redis_info,
            "storage": {
                "disk_total_gb": round(disk_total / (1024**3), 2),
                "disk_used_gb": round(disk_used / (1024**3), 2),
                "disk_free_gb": round(disk_free / (1024**3), 2),
                "backup_vault_bytes": vault_bytes,
                "s3_gateway_configured": bool(minio_client.s3),
            },
            "encryption": {"fernet_available": CRYPTO_OK},
        },
    }


@router.post("/advanced/integrity-scan")
async def run_advanced_integrity_scan(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = await _ensure_concrete_institute(user, institute_id)
    checks: List[Dict[str, Any]] = []

    # 1. RLS & Institute isolation invariant check on new + core config tables
    rls_rows = await _exec_sql(
        """
        SELECT c.relname AS tbl, c.relrowsecurity AS rls_enabled,
               (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) AS pol_count
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname IN (
            'system_configurations', 'institute_integration_connectors',
            'institute_webhook_endpoints', 'institute_webhook_deliveries',
            'institute_backup_schedules', 'institute_backup_archives'
          );
        """
    )
    bad_rls = [r["tbl"] for r in rls_rows if not r["rls_enabled"] or int(r["pol_count"] or 0) == 0]
    checks.append({
        "check": "Row-Level Security & Tenant Policy Enforcement",
        "status": "pass" if not bad_rls else "fail",
        "detail": f"Verified RLS + tenant policies across {len(rls_rows)} core config & DR tables" if not bad_rls else f"Missing RLS/policy on: {', '.join(bad_rls)}",
    })

    # 2. Backup Vault & Checksum Freshness
    bkp_rows = await _exec_sql(
        """
        SELECT id, backup_code, file_path, verified_at, created_at
        FROM public.institute_backup_archives
        WHERE institute_id = %s::uuid AND status <> 'deleted'
        ORDER BY created_at DESC LIMIT 5;
        """,
        (target_sid,),
    )
    missing_files = [b["backup_code"] for b in bkp_rows if b.get("file_path") and not os.path.isfile(b["file_path"])]
    checks.append({
        "check": "Backup Vault Storage Presence",
        "status": "pass" if (bkp_rows and not missing_files) else ("warn" if not bkp_rows else "fail"),
        "detail": (
            f"{len(bkp_rows)} recent archive(s) verified on persistent storage"
            if (bkp_rows and not missing_files)
            else ("No institute backup archives created yet" if not bkp_rows else f"Missing files on disk: {', '.join(missing_files)}")
        ),
    })

    # 3. Webhook Circuit Breakers
    cb_rows = await _exec_sql(
        "SELECT name FROM public.institute_webhook_endpoints WHERE institute_id = %s::uuid AND circuit_open = TRUE;",
        (target_sid,),
    )
    checks.append({
        "check": "Webhook Endpoint Circuit Breakers",
        "status": "pass" if not cb_rows else "warn",
        "detail": "All registered webhook endpoints operational" if not cb_rows else f"Open circuit breaker on: {', '.join(r['name'] for r in cb_rows)}",
    })

    # 4. Platform tenant integrity SP if present
    try:
        ti = await _exec_sql("SELECT public.fn_validate_tenant_integrity() AS res;")
        if ti and isinstance(ti[0].get("res"), dict):
            res_obj = ti[0]["res"]
            issues = int(res_obj.get("issues_count") or 0)
            issue_items = res_obj.get("issues") or []
            issue_details = []
            for it in issue_items:
                parts = []
                if int(it.get("null_institute_id_count") or 0) > 0:
                    parts.append(f"{it['null_institute_id_count']} null institute_id")
                if int(it.get("orphaned_institute_id_count") or 0) > 0:
                    parts.append(f"{it['orphaned_institute_id_count']} orphaned")
                issue_details.append(f"{it.get('table_name')}: {', '.join(parts)}")
            detail_msg = f"Checked {res_obj.get('tables_checked', 0)} tenant tables — 0 anomalies found ({res_obj.get('rls_coverage_pct', 100.0)}% RLS covered)"
            if issues > 0:
                detail_msg = f"Checked {res_obj.get('tables_checked', 0)} tenant tables — {issues} anomalie(s): {'; '.join(issue_details)}"
            checks.append({
                "check": "Cross-Tenant Orphan & Referential Scan",
                "status": "pass" if issues == 0 else "warn",
                "detail": detail_msg,
                "issues": issue_items,
            })
    except Exception:
        pass

    return {
        "success": True,
        "data": {
            "institute_id": target_sid,
            "scanned_at": datetime.now(timezone.utc).isoformat(),
            "overall_status": "healthy" if all(c["status"] == "pass" for c in checks) else "attention_required",
            "checks": checks,
        },
    }


@router.get("/advanced/export-config")
async def export_sanitized_system_config(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_cfg_admin),
):
    target_sid = _resolve_target_institute(user, institute_id, require_concrete=False)
    if target_sid:
        rows = await _exec_sql("SELECT * FROM public.system_configurations WHERE institute_id = %s::uuid;", (target_sid,))
    else:
        rows = await _exec_sql("SELECT * FROM public.system_configurations WHERE institute_id IS NULL;")
    cfg = dict(rows[0]) if rows else {}
    if isinstance(cfg.get("email_sms_settings"), dict):
        cfg["email_sms_settings"].pop("smtp_password", None)
    return {"success": True, "data": _json_safe_value(cfg)}
