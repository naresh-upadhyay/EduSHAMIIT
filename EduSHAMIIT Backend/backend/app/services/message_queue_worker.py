"""
Enterprise Message Queue Background Scheduler, Worker & Channel Adapters
======================================================================
- Runs non-blocking async scheduler (recurring schedules + scheduled activation)
- Runs concurrent worker claiming via PostgreSQL FOR UPDATE SKIP LOCKED
- Enforces per-message-type & per-channel rate limits, quotas, quiet hours, and budgets
- Never holds DB connections open during external provider I/O
- Integrates Email (SMTP), SMS (shamiit_sms_gateway), WhatsApp (Gupshup), In-App, and Push adapters
"""

import asyncio
import base64
import json
import logging
import mimetypes
import os
import smtplib
import socket
import uuid
from datetime import datetime, timezone
from email import encoders
from email.header import Header
from email.mime.application import MIMEApplication
from email.mime.base import MIMEBase
from email.mime.multipart import MIMEMultipart
from email.mime.text import MIMEText
from email.utils import formataddr, formatdate
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import httpx
import psycopg2
from psycopg2.extras import RealDictCursor

from app.config import settings

logger = logging.getLogger(__name__)

# Event used to wake up the worker immediately when new instant messages are queued
_worker_wakeup_event: Optional[asyncio.Event] = None
_workers_started = False


def get_wakeup_event() -> asyncio.Event:
    global _worker_wakeup_event
    if _worker_wakeup_event is None:
        _worker_wakeup_event = asyncio.Event()
    return _worker_wakeup_event


def notify_worker_wakeup():
    try:
        ev = get_wakeup_event()
        ev.set()
    except Exception:
        pass


async def exec_mq_sql(sql: str, params: tuple = (), fetch: bool = True) -> List[Dict[str, Any]]:
    """Execute SQL / Stored Procedure asynchronously via shared connection pool."""
    from app.services.db_pool import exec_sql
    return await exec_sql(sql, params, fetch=fetch)


async def _broadcast_queue_event(institute_id: str, payload: Dict[str, Any]):
    try:
        from app.api.message_queue import mq_ws_manager
        await mq_ws_manager.broadcast(str(institute_id), payload)
    except Exception:
        pass


# ============================================================================
# CHANNEL ADAPTERS (Never mark DELIVERED without real evidence)
# ============================================================================

def _fetch_smtp_secret(institute_id: str) -> Optional[str]:
    from app.services.db_pool import exec_one_sync
    row = exec_one_sync(
        """
        SELECT smtp_password_enc
        FROM public.communication_channel_configs
        WHERE channel = 'EMAIL' AND (institute_id = %s::UUID OR institute_id IS NULL)
        ORDER BY (institute_id IS NOT NULL) DESC
        LIMIT 1
        """,
        (institute_id,),
    )
    return row.get("smtp_password_enc") if row and row.get("smtp_password_enc") else None


def _dispatch_email_sync(job: Dict[str, Any]) -> Dict[str, Any]:
    cfg = job.get("channel_config") or {}
    institute_id = str(job["institute_id"])
    to_email = (job.get("recipient_contact") or "").strip()
    if not to_email or "@" not in to_email:
        return {
            "status": "FAILED",
            "provider_name": "SMTP",
            "failure_category": "INVALID_RECIPIENT",
            "failure_code": "INVALID_EMAIL",
            "failure_message": f"Invalid recipient email: '{to_email}'",
        }

    from app.services.supabase_client import load_active_vault_secrets_sync
    v_secrets = load_active_vault_secrets_sync() or {}

    smtp_host = v_secrets.get("SMTP_HOST") or cfg.get("smtp_host") or os.getenv("SMTP_HOST") or getattr(settings, "SMTP_HOST", "mail.shamiit.com")
    smtp_port = int(v_secrets.get("SMTP_PORT") or cfg.get("smtp_port") or os.getenv("SMTP_PORT") or getattr(settings, "SMTP_PORT", 465) or 465)
    smtp_enc = (
        v_secrets.get("SMTP_ENCRYPTION")
        or cfg.get("smtp_encryption")
        or os.getenv("SMTP_ENCRYPTION")
        or ("SSL_TLS" if smtp_port == 465 else "STARTTLS")
    ).upper().replace("-", "_").replace("/", "_")
    if smtp_port == 465 and smtp_enc not in ("STARTTLS",):
        smtp_enc = "SSL_TLS"
    elif smtp_port == 587 and smtp_enc not in ("SSL_TLS",):
        smtp_enc = "STARTTLS"
    smtp_user = v_secrets.get("SMTP_USER") or cfg.get("smtp_user") or os.getenv("SMTP_USER") or getattr(settings, "SMTP_USER", "")
    smtp_pass = (
        v_secrets.get("SMTP_PASSWORD")
        or v_secrets.get("SMTP_PASS")
        or _fetch_smtp_secret(institute_id)
        or os.getenv("SMTP_PASSWORD")
        or os.getenv("SMTP_PASS")
        or getattr(settings, "SMTP_PASSWORD", "")
    )
    sender_email = (
        v_secrets.get("EMAIL_FROM")
        or job.get("sender_identity")
        or cfg.get("sender_identity")
        or os.getenv("EMAIL_FROM")
        or getattr(settings, "EMAIL_FROM", "")
        or smtp_user
        or "support@shamiit.com"
    )
    sender_name = v_secrets.get("SMTP_SENDER_NAME") or cfg.get("sender_name") or os.getenv("SMTP_SENDER_NAME") or "EduSHAMIIT"
    reply_to = cfg.get("reply_to_email")

    if not smtp_host or not smtp_user or not smtp_pass:
        return {
            "status": "FAILED",
            "provider_name": f"SMTP ({smtp_host or 'unconfigured'})",
            "failure_category": "AUTHENTICATION_FAILURE",
            "failure_code": "SMTP_NOT_CONFIGURED",
            "failure_message": "SMTP host, username, or password is not configured in System Config / Channel Settings.",
        }

    subject = job.get("email_subject") or job.get("message_title") or "EduSHAMIIT Notification"
    plain_body = job.get("message_body") or ""
    html_body = job.get("html_body") or f"<div style='font-family:sans-serif;line-height:1.6'><p>{plain_body.replace(chr(10), '<br>')}</p></div>"

    msg_domain = sender_email.split("@")[-1].strip() if "@" in sender_email else "shamiit.com"
    msg = MIMEMultipart("mixed")
    msg["From"] = formataddr((sender_name, sender_email)) if sender_name else sender_email
    msg["To"] = to_email
    msg["Date"] = formatdate(localtime=True)
    msg["Subject"] = Header(subject, "utf-8")
    if reply_to:
        msg["Reply-To"] = reply_to

    alt = MIMEMultipart("alternative")
    alt.attach(MIMEText(plain_body, "plain", "utf-8"))
    alt.attach(MIMEText(html_body, "html", "utf-8"))
    msg.attach(alt)

    def _load_attachment_bytes(att: Dict[str, Any]) -> Tuple[Optional[bytes], str, str]:
        filename = str(att.get("filename") or att.get("original_filename") or "attachment.bin").strip() or "attachment.bin"
        mime_type = str(att.get("mime_type") or "").strip().lower()
        if not mime_type or "/" not in mime_type:
            guessed, _ = mimetypes.guess_type(filename)
            mime_type = (guessed or "application/octet-stream").lower()
        subtype = str(att.get("subtype") or "").strip().lower()
        if subtype and "/" not in mime_type:
            mime_type = f"application/{subtype}"

        raw_bytes = att.get("content_bytes") or att.get("content")
        if isinstance(raw_bytes, (bytes, bytearray)):
            return bytes(raw_bytes), filename, mime_type

        b64 = att.get("content_base64")
        if isinstance(b64, str) and b64.strip():
            try:
                return base64.b64decode(b64.strip()), filename, mime_type
            except Exception as e:
                logger.warning("[MQ Email] Failed to decode base64 attachment %s: %s", filename, e)

        allowed_roots = [
            Path(os.environ.get("CONTACT_UPLOAD_DIR", "/app/volumes/uploads/contact_attachments")).resolve(),
            Path("/app/storage/contact_attachments").resolve(),
            Path("/app/volumes/uploads").resolve(),
        ]

        storage_path = str(att.get("storage_path") or "").strip()
        att_id = str(att.get("id") or "").strip()
        if not storage_path and att_id:
            try:
                with psycopg2.connect(settings.DATABASE_URL, cursor_factory=RealDictCursor) as conn:
                    with conn.cursor() as cur:
                        cur.execute(
                            "SELECT original_filename, mime_type, storage_path FROM public.contact_enquiry_attachments WHERE id = %s::UUID LIMIT 1;",
                            (att_id,),
                        )
                        row = cur.fetchone()
                if row:
                    storage_path = str(row.get("storage_path") or "").strip()
                    filename = str(row.get("original_filename") or filename).strip() or filename
                    if row.get("mime_type"):
                        mime_type = str(row["mime_type"]).strip().lower()
            except Exception as e:
                logger.warning("[MQ Email] DB lookup failed for attachment %s: %s", att_id, e)

        if storage_path:
            try:
                candidate = Path(storage_path).resolve()
                if any(root == candidate or root in candidate.parents for root in allowed_roots) and candidate.is_file():
                    data = candidate.read_bytes()
                    return data, filename, mime_type
                logger.warning("[MQ Email] Attachment path rejected or missing: %s", storage_path)
            except Exception as e:
                logger.warning("[MQ Email] Failed reading attachment %s: %s", storage_path, e)
        return None, filename, mime_type

    for att in (job.get("attachments") or []):
        if not isinstance(att, dict):
            continue
        data, filename, mime_type = _load_attachment_bytes(att)
        if not data:
            continue
        maintype, _, subtype = mime_type.partition("/")
        maintype = maintype or "application"
        subtype = subtype or "octet-stream"
        part = MIMEBase(maintype, subtype)
        part.set_payload(data)
        encoders.encode_base64(part)
        part.add_header("Content-Disposition", "attachment", filename=("utf-8", "", filename))
        msg.attach(part)

    msg_id = f"<mq-{job['queue_code']}-{uuid.uuid4().hex[:10]}@{msg_domain}>"
    msg["Message-ID"] = msg_id

    try:
        if smtp_enc == "SSL_TLS":
            server = smtplib.SMTP_SSL(smtp_host, smtp_port, timeout=15)
        else:
            server = smtplib.SMTP(smtp_host, smtp_port, timeout=15)
        with server:
            server.ehlo()
            if smtp_enc == "STARTTLS":
                server.starttls()
                server.ehlo()
            server.login(smtp_user, smtp_pass)
            refused = server.send_message(msg)
            if refused:
                return {
                    "status": "FAILED",
                    "provider_name": f"SMTP ({smtp_host})",
                    "failure_category": "INVALID_RECIPIENT",
                    "failure_code": "RECIPIENT_REFUSED",
                    "failure_message": f"SMTP refused recipient(s): {list(refused.keys())}",
                    "provider_response": {"refused": str(refused)},
                }
        return {
            "status": "DELIVERED",
            "provider_name": f"SMTP ({smtp_host})",
            "provider_message_id": msg_id,
            "http_status": 250,
            "provider_response": {
                "smtp_host": smtp_host,
                "smtp_port": smtp_port,
                "sender": sender_email,
                "accepted": True,
            },
        }
    except smtplib.SMTPAuthenticationError as e:
        return {
            "status": "FAILED",
            "provider_name": f"SMTP ({smtp_host})",
            "http_status": 535,
            "failure_category": "AUTHENTICATION_FAILURE",
            "failure_code": "SMTP_AUTH_ERROR",
            "failure_message": f"SMTP authentication failed: {e}",
        }
    except smtplib.SMTPRecipientsRefused as e:
        return {
            "status": "FAILED",
            "provider_name": f"SMTP ({smtp_host})",
            "http_status": 550,
            "failure_category": "INVALID_RECIPIENT",
            "failure_code": "SMTP_RECIPIENT_REFUSED",
            "failure_message": f"SMTP rejected recipient: {e}",
        }
    except (socket.timeout, TimeoutError) as e:
        return {
            "status": "FAILED",
            "provider_name": f"SMTP ({smtp_host})",
            "failure_category": "NETWORK_TIMEOUT",
            "failure_code": "SMTP_TIMEOUT",
            "failure_message": f"SMTP network timeout: {e}",
        }
    except Exception as e:
        return {
            "status": "FAILED",
            "provider_name": f"SMTP ({smtp_host})",
            "failure_category": "TEMPORARY_PROVIDER_ERROR",
            "failure_code": "SMTP_ERROR",
            "failure_message": str(e),
        }


async def _dispatch_sms_via_gateway(job: Dict[str, Any]) -> Dict[str, Any]:
    """
    Dispatch SMS through SHAMIIT SMS Gateway (sms_gateway_messages).
    Does NOT mark DELIVERED prematurely; leaves status as SUBMITTED_TO_PROVIDER
    until the gateway device sends SMS_SENT / SMS_DELIVERED via POST /api/v1/device/events.
    """
    cfg = job.get("channel_config") or {}
    institute_id = str(job["institute_id"])
    recipient = (job.get("recipient_contact") or "").strip()
    sender_number = (job.get("sender_identity") or cfg.get("sender_identity") or "").strip()
    body = job.get("message_body") or ""

    if not recipient:
        return {
            "status": "FAILED",
            "provider_name": "SHAMIIT SMS Gateway",
            "failure_category": "INVALID_RECIPIENT",
            "failure_code": "EMPTY_PHONE",
            "failure_message": "Recipient mobile number is empty.",
        }

    if not sender_number:
        return {
            "status": "FAILED",
            "provider_name": "SHAMIIT SMS Gateway",
            "failure_category": "AUTHENTICATION_FAILURE",
            "failure_code": "NO_SENDER_NUMBER",
            "failure_message": "SMS sender mobile number is not configured in System Configuration.",
        }

    # Try federated SHAMIIT Master SMS Gateway Hub (supports institute & parent shared relays)
    try:
        from app.services.master_hub_client import verify_master_sms_sim, dispatch_sms_to_master
        hub_verify = await verify_master_sms_sim(institute_id, sender_number)
        if isinstance(hub_verify, dict) and hub_verify.get("matched"):
            hub_res = await dispatch_sms_to_master(
                org_id=institute_id,
                recipient_number=recipient,
                message_body=body,
                sender_number=sender_number,
                reference_id=str(job.get("queue_code") or job["id"]),
                external_queue_id=str(job["id"]),
                priority="URGENT" if job.get("priority") == "CRITICAL" else (job.get("priority") or "NORMAL"),
            )
            if isinstance(hub_res, dict) and hub_res.get("success"):
                sim = hub_verify.get("sim") or {}
                return {
                    "status": "SUBMITTED_TO_PROVIDER",
                    "provider_name": f"SHAMIIT SMS Hub ({sim.get('device_name') or hub_res.get('routed_device_id') or 'Relay'})",
                    "provider_message_id": hub_res.get("message_uuid"),
                    "http_status": 202,
                    "provider_response": hub_res,
                }
    except Exception as hub_exc:
        logger.debug(f"[MessageQueue] Master SMS Hub dispatch fallback to local: {hub_exc}")

    # Verify registered SIM locally for configured sender number
    verify_rows = await exec_mq_sql(
        "SELECT public.fn_mq_verify_sms_gateway_sender(%s::UUID, %s) AS res;",
        (institute_id, sender_number),
    )
    verify = verify_rows[0]["res"] if verify_rows and verify_rows[0].get("res") else {}
    if not verify.get("matched"):
        return {
            "status": "FAILED",
            "provider_name": "SHAMIIT SMS Gateway",
            "failure_category": "AUTHENTICATION_FAILURE",
            "failure_code": "SIM_NOT_REGISTERED",
            "failure_message": verify.get("message") or f"No SIM registered with {sender_number} in shamiit_sms_gateway.",
            "provider_response": verify,
        }
    if not verify.get("can_send"):
        return {
            "status": "FAILED",
            "provider_name": "SHAMIIT SMS Gateway",
            "failure_category": "PERMANENT_PROVIDER_REJECTION",
            "failure_code": "SIM_CANNOT_SEND",
            "failure_message": verify.get("message") or "Matched SIM is inactive or RECEIVE_ONLY.",
            "provider_response": verify,
        }

    from app.api.sms_gateway import analyze_sms_encoding, normalize_phone_number, record_gateway_event
    try:
        norm_recipient = normalize_phone_number(recipient)
        norm_sender = verify.get("normalized_number") or normalize_phone_number(sender_number)
    except Exception as e:
        return {
            "status": "FAILED",
            "provider_name": "SHAMIIT SMS Gateway",
            "failure_category": "INVALID_RECIPIENT",
            "failure_code": "INVALID_PHONE_FORMAT",
            "failure_message": str(e),
        }

    enc = analyze_sms_encoding(body)
    msg_uuid = f"mqsms-{uuid.uuid4().hex}"
    device_id = verify.get("device_id") or cfg.get("sms_gateway_device_id")
    sub_id = verify.get("subscription_id") or cfg.get("sms_gateway_subscription_id")
    sim_slot = verify.get("sim_slot_index")
    carrier_name = verify.get("carrier_name")
    prio = "URGENT" if job.get("priority") == "CRITICAL" else (job.get("priority") or "NORMAL")

    await exec_mq_sql(
        """
        INSERT INTO public.sms_gateway_messages (
            institute_id, message_uuid, device_id, direction,
            sender_number, recipient_number, message_body,
            encoding, segment_count, sending_sim_slot, sending_subscription_id,
            carrier_name, application_source, reference_id, priority,
            status, delivery_report_requested, queued_at, metadata
        ) VALUES (
            %s::UUID, %s, %s, 'OUTBOUND',
            %s, %s, %s,
            %s, %s, %s, %s,
            %s, %s, %s, %s,
            'QUEUED', TRUE, NOW(), %s::JSONB
        )
        """,
        (
            institute_id,
            msg_uuid,
            device_id,
            norm_sender,
            norm_recipient,
            body,
            enc["encoding"],
            enc["segment_count"],
            sim_slot,
            sub_id,
            carrier_name,
            f"MessageQueue:{job.get('message_type', 'DEFAULT')}",
            str(job["id"]),
            prio,
            json.dumps({"queue_id": str(job["id"]), "queue_code": job.get("queue_code")}),
        ),
        fetch=False,
    )

    await record_gateway_event(
        institute_id=institute_id,
        event_type="SMS_SUBMITTED",
        title=f"Queued from Message Queue ({job.get('queue_code')})",
        description=f"Sender {norm_sender} -> {norm_recipient}",
        device_id=device_id,
        message_uuid=msg_uuid,
        sim_slot=sim_slot,
        subscription_id=sub_id,
        application_source="Message Queue",
    )

    return {
        "status": "SUBMITTED_TO_PROVIDER",
        "provider_name": f"SHAMIIT SMS Gateway ({verify.get('device_name') or device_id})",
        "provider_message_id": msg_uuid,
        "http_status": 202,
        "provider_response": {
            "gateway_message_uuid": msg_uuid,
            "device_id": device_id,
            "device_name": verify.get("device_name"),
            "sender_number": norm_sender,
            "sim_slot": sim_slot,
            "subscription_id": sub_id,
            "carrier_name": carrier_name,
            "segments": enc["segment_count"],
            "awaiting_device_confirmation": True,
        },
    }


async def _dispatch_whatsapp(job: Dict[str, Any]) -> Dict[str, Any]:
    cfg = job.get("channel_config") or {}
    api_key = (
        cfg.get("whatsapp_api_key")
        or os.getenv("WHATSAPP_API_KEY")
        or getattr(settings, "WHATSAPP_API_KEY", "")
        or ""
    ).strip()
    source_num = (
        cfg.get("whatsapp_sender_number")
        or os.getenv("WHATSAPP_NUMBER")
        or getattr(settings, "WHATSAPP_NUMBER", "")
        or ""
    ).strip()
    recipient = (job.get("recipient_contact") or "").strip().lstrip("+")
    body = job.get("message_body") or ""

    if not api_key or not source_num or api_key in ("your_whatsapp_api_key", "placeholder_whatsapp_key"):
        return {
            "status": "FAILED",
            "provider_name": "WhatsApp Business (Gupshup)",
            "failure_category": "AUTHENTICATION_FAILURE",
            "failure_code": "WHATSAPP_NOT_CONFIGURED",
            "failure_message": "WhatsApp Business API credentials are not configured.",
        }

    if not recipient or len(recipient) < 8:
        return {
            "status": "FAILED",
            "provider_name": "WhatsApp Business (Gupshup)",
            "failure_category": "INVALID_RECIPIENT",
            "failure_code": "INVALID_WHATSAPP_NUMBER",
            "failure_message": f"Invalid WhatsApp recipient number: '{recipient}'",
        }

    try:
        async with httpx.AsyncClient(timeout=12.0) as client:
            resp = await client.post(
                "https://api.gupshup.io/wa/api/v1/msg",
                headers={"apikey": api_key, "Content-Type": "application/x-www-form-urlencoded"},
                data={
                    "channel": "whatsapp",
                    "source": source_num.lstrip("+"),
                    "destination": recipient,
                    "message": json.dumps({"type": "text", "text": body}),
                    "src.name": "EduSHAMIIT",
                },
            )
        if resp.status_code in (200, 202):
            res_json = resp.json() if resp.headers.get("content-type", "").startswith("application/json") else {"raw": resp.text}
            return {
                "status": "SUBMITTED_TO_PROVIDER",
                "provider_name": "WhatsApp Business (Gupshup)",
                "provider_message_id": res_json.get("messageId") or f"wa-{uuid.uuid4().hex[:12]}",
                "http_status": resp.status_code,
                "provider_response": res_json,
            }
        fc = "AUTHENTICATION_FAILURE" if resp.status_code in (401, 403) else ("RATE_LIMIT_EXCEEDED" if resp.status_code == 429 else "TEMPORARY_PROVIDER_ERROR")
        return {
            "status": "FAILED",
            "provider_name": "WhatsApp Business (Gupshup)",
            "http_status": resp.status_code,
            "failure_category": fc,
            "failure_code": f"WA_HTTP_{resp.status_code}",
            "failure_message": resp.text[:300],
        }
    except httpx.TimeoutException as e:
        return {
            "status": "FAILED",
            "provider_name": "WhatsApp Business (Gupshup)",
            "failure_category": "NETWORK_TIMEOUT",
            "failure_code": "WA_TIMEOUT",
            "failure_message": str(e),
        }
    except Exception as e:
        return {
            "status": "FAILED",
            "provider_name": "WhatsApp Business (Gupshup)",
            "failure_category": "TEMPORARY_PROVIDER_ERROR",
            "failure_code": "WA_ERROR",
            "failure_message": str(e),
        }


async def _dispatch_in_app(job: Dict[str, Any]) -> Dict[str, Any]:
    uid = job.get("recipient_user_id")
    if not uid:
        return {
            "status": "FAILED",
            "provider_name": "EduSHAMIIT In-App Engine",
            "failure_category": "INVALID_RECIPIENT",
            "failure_code": "NO_USER_ID",
            "failure_message": "In-App notification requires a valid recipient_user_id.",
        }
    rows = await exec_mq_sql(
        """
        INSERT INTO public.notifications (
            institute_id, user_id, title, body, message, type, category,
            reference_id, reference_type, is_read, priority, status, created_at
        ) VALUES (
            %s::UUID, %s::UUID, %s, %s, %s, %s, %s,
            %s::UUID, %s, FALSE, %s, 'Unread', NOW()
        )
        RETURNING id
        """,
        (
            str(job["institute_id"]),
            str(uid),
            job.get("message_title") or "Notification",
            job.get("message_body") or "",
            job.get("message_body") or "",
            (job.get("message_type") or "general").lower(),
            (job.get("source_module") or "message_queue").lower(),
            str(job["source_entity_id"]) if job.get("source_entity_id") else None,
            job.get("source_module") or "MESSAGE_QUEUE",
            (job.get("priority") or "NORMAL").lower(),
        ),
    )
    notif_id = str(rows[0]["id"]) if rows else str(uuid.uuid4())
    return {
        "status": "DELIVERED",
        "provider_name": "EduSHAMIIT In-App Engine",
        "provider_message_id": notif_id,
        "http_status": 201,
        "provider_response": {"notification_id": notif_id, "delivered_to_user_id": str(uid)},
    }


async def _dispatch_push(job: Dict[str, Any]) -> Dict[str, Any]:
    cfg = job.get("channel_config") or {}
    fcm_key = (cfg.get("fcm_server_key") or os.getenv("FCM_SERVER_KEY") or "").strip()
    uid = job.get("recipient_user_id")
    token = (job.get("recipient_contact") or "").strip()
    if not token and uid:
        try:
            urows = await exec_mq_sql(
                "SELECT fcm_token FROM public.profiles WHERE id = %s::UUID LIMIT 1;",
                (str(uid),),
            )
            if urows and urows[0].get("fcm_token"):
                token = str(urows[0]["fcm_token"]).strip()
        except Exception:
            pass
    if not fcm_key or not token:
        return {
            "status": "FAILED",
            "provider_name": "Push Notification Provider (FCM)",
            "failure_category": "AUTHENTICATION_FAILURE" if not fcm_key else "INVALID_RECIPIENT",
            "failure_code": "PUSH_PROVIDER_NOT_CONFIGURED" if not fcm_key else "MISSING_DEVICE_TOKEN",
            "failure_message": "Configure FCM_SERVER_KEY and register a device FCM token to deliver push notifications.",
        }
    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            resp = await client.post(
                "https://fcm.googleapis.com/fcm/send",
                headers={"Authorization": f"key={fcm_key}", "Content-Type": "application/json"},
                json={
                    "to": token,
                    "notification": {
                        "title": job.get("message_title") or "Notification",
                        "body": (job.get("message_body") or "")[:240],
                    },
                    "data": {"source_module": job.get("source_module") or "message_queue"},
                },
            )
        if resp.status_code == 200:
            return {
                "status": "DELIVERED",
                "provider_name": "Firebase Cloud Messaging",
                "provider_message_id": f"fcm-{uuid.uuid4().hex[:12]}",
                "http_status": resp.status_code,
            }
        return {
            "status": "FAILED",
            "provider_name": "Firebase Cloud Messaging",
            "http_status": resp.status_code,
            "failure_category": "TEMPORARY_PROVIDER_ERROR",
            "failure_code": f"FCM_HTTP_{resp.status_code}",
            "failure_message": resp.text[:300],
        }
    except Exception as exc:
        return {
            "status": "FAILED",
            "provider_name": "Firebase Cloud Messaging",
            "failure_category": "NETWORK_TIMEOUT",
            "failure_code": "FCM_ERROR",
            "failure_message": str(exc)[:300],
        }


async def dispatch_single_job(job: Dict[str, Any], worker_id: str) -> Dict[str, Any]:
    ch = (job.get("channel") or "EMAIL").upper()
    if ch == "EMAIL":
        res = await asyncio.to_thread(_dispatch_email_sync, job)
    elif ch == "SMS":
        res = await _dispatch_sms_via_gateway(job)
    elif ch == "WHATSAPP":
        res = await _dispatch_whatsapp(job)
    elif ch == "IN_APP":
        res = await _dispatch_in_app(job)
    else:
        res = await _dispatch_push(job)

    rec_rows = await exec_mq_sql(
        """
        SELECT public.fn_mq_record_attempt_result(
            %s::UUID, %s, %s::INT, %s, %s, %s, %s::JSONB, %s::INT, %s, %s, %s, %s::NUMERIC
        ) AS result;
        """,
        (
            str(job["id"]),
            worker_id,
            int(job.get("attempt_number") or 1),
            res["status"],
            res.get("provider_name"),
            res.get("provider_message_id"),
            json.dumps(res.get("provider_response") or {}),
            res.get("http_status"),
            res.get("failure_category"),
            res.get("failure_code"),
            res.get("failure_message"),
            res.get("actual_cost"),
        ),
    )
    out = rec_rows[0]["result"] if rec_rows and rec_rows[0].get("result") else res
    await _broadcast_queue_event(
        str(job["institute_id"]),
        {
            "type": "QUEUE_STATUS_CHANGED",
            "queue_id": str(job["id"]),
            "queue_code": job.get("queue_code"),
            "channel": ch,
            "status": out.get("status"),
        },
    )
    return out


async def process_queue_batch_once(worker_id: str = "mq-worker-1", batch_size: int = 20) -> Dict[str, Any]:
    """Claim due jobs atomically via SP and dispatch them concurrently outside DB transaction."""
    claim_rows = await exec_mq_sql(
        "SELECT public.fn_mq_claim_due_jobs(%s, %s::INT, %s::INT) AS result;",
        (worker_id, batch_size, 120),
    )
    claim_res = claim_rows[0]["result"] if claim_rows and claim_rows[0].get("result") else {"count": 0, "jobs": []}
    jobs = claim_res.get("jobs") or []
    if not jobs:
        return {"claimed": 0, "results": []}

    sem = asyncio.Semaphore(10)

    async def _run_job(j):
        async with sem:
            try:
                return await dispatch_single_job(j, worker_id)
            except Exception as e:
                logger.error(f"[MQ Worker] Job {j.get('queue_code')} failed unexpectedly: {e}", exc_info=True)
                return {"queue_id": str(j.get("id")), "status": "FAILED", "error": str(e)}

    results = await asyncio.gather(*[_run_job(j) for j in jobs])
    return {"claimed": len(jobs), "results": results}


async def start_message_queue_workers():
    """Start persistent background scheduler & worker loops (idempotent, leader-only across workers)."""
    global _workers_started
    if _workers_started:
        return
    from app.services.db_pool import try_acquire_worker_leader
    if not try_acquire_worker_leader("edushamiit_mq_worker"):
        logger.info("[Message Queue] Another worker holds leader lock; skipping duplicate worker loops.")
        return
    _workers_started = True

    async def scheduler_loop():
        await asyncio.sleep(5)
        while True:
            try:
                rows = await exec_mq_sql("SELECT public.fn_mq_process_due_schedules() AS result;")
                res = rows[0]["result"] if rows and rows[0].get("result") else {}
                if res.get("schedules_processed", 0) > 0:
                    logger.info(f"[MQ Scheduler] Materialized {res['schedules_processed']} recurring schedule(s)")
                    notify_worker_wakeup()
            except Exception as e:
                logger.warning(f"[MQ Scheduler] Loop error: {e}")
            await asyncio.sleep(20)

    async def worker_loop(worker_id: str, idle_timeout: float = 15.0):
        ev = get_wakeup_event()
        await asyncio.sleep(3)
        while True:
            try:
                res = await process_queue_batch_once(worker_id=worker_id, batch_size=25)
                if res.get("claimed", 0) > 0:
                    # Keep draining immediately if jobs were claimed
                    continue
            except Exception as e:
                logger.warning(f"[MQ Worker {worker_id}] Loop error: {e}")

            try:
                await asyncio.wait_for(ev.wait(), timeout=idle_timeout)
                ev.clear()
            except asyncio.TimeoutError:
                pass

    asyncio.create_task(scheduler_loop())
    asyncio.create_task(worker_loop("mq-worker-primary", 15.0))
    asyncio.create_task(worker_loop("mq-worker-secondary", 25.0))
    logger.info("[Message Queue] Background scheduler and workers started.")
