"""
Enterprise Public Contact Us & Admin Contact Management API
===========================================================
Preserves legacy /api/contact/submit, /api/contact/admin/queries, and
/api/contact/admin/queries/{query_id} while adding full enterprise capabilities:
- DB-driven public metadata, form fields configuration, categories, departments, campuses
- Magic-byte verified attachment uploads & secure downloads
- Duplicate guard, honeypot anti-spam, rate limiting, auto-routing, SLA calculation
- Auto-acknowledgement & rich-text replies via Message Queue (Email/SMTP)
- Public Reference + OTP tracking (strictly excluding internal notes & staff info)
- Departments/subjects, contact channels, office locations, templates, config draft/publish,
  SLA policies, automation rules, saved views, audit logs, reports, and CSV/XLSX/JSON exports
"""

import asyncio
import csv
import hashlib
import html
import io
import json
import logging
import os
import re
import secrets
import uuid
import zipfile
from datetime import datetime, timezone
from html.parser import HTMLParser
from pathlib import Path
from typing import Any, Dict, List, Optional

import psycopg2
from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, Request, UploadFile
from fastapi.responses import FileResponse, StreamingResponse
from psycopg2.extras import RealDictCursor
from pydantic import BaseModel, Field

from app.config import settings
from app.middleware.auth import get_current_user, get_current_user_optional, require_institute_id, require_module_rbac
from app.services.contact_sla_worker import evaluate_contact_sla_once
from app.services.message_queue_worker import notify_worker_wakeup

logger = logging.getLogger(__name__)
router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("contact_management.screen.main.view", "contact_management.screen.main.read"),
        create_keys=("contact_management.screen.main.create", "contact_management.feature.reply"),
        update_keys=("contact_management.screen.main.update", "contact_management.feature.assign", "contact_management.feature.reply"),
        delete_keys=("contact_management.screen.main.delete",),
        public_path_prefixes=("/api/contact/public/", "/api/contact/track/"),
        public_path_suffixes=("/submit", "/download"),
    ))])
ATTACHMENT_ROOT = Path(os.environ.get("CONTACT_UPLOAD_DIR", "/app/volumes/uploads/contact_attachments"))
ATTACHMENT_ROOT.mkdir(parents=True, exist_ok=True)


# ============================================================================
# SQL Helper & Sanitizer
# ============================================================================
async def exec_sql(sql: str, params: tuple = (), fetch: bool = True):
    """Execute SQL asynchronously using the shared db_pool."""
    from app.services.db_pool import exec_sql as _pooled_exec_sql
    return await _pooled_exec_sql(sql, params, fetch=fetch)


class _SafeHTMLSanitizer(HTMLParser):
    ALLOWED_TAGS = {"p", "br", "b", "strong", "i", "em", "u", "s", "strike", "ul", "ol", "li", "a", "div", "span", "blockquote", "code"}
    BLOCKED_TAGS = {"script", "style", "iframe", "object", "embed", "svg", "form", "input", "button", "link", "meta"}

    def __init__(self):
        super().__init__()
        self.out: List[str] = []
        self._skip_depth = 0

    def handle_starttag(self, tag, attrs):
        t = tag.lower()
        if t in self.BLOCKED_TAGS:
            self._skip_depth += 1
            return
        if self._skip_depth > 0 or t not in self.ALLOWED_TAGS:
            return
        if t == "a":
            href = ""
            for k, v in attrs:
                if k.lower() == "href" and v:
                    vv = v.strip()
                    if vv.lower().startswith(("http://", "https://", "mailto:", "/")):
                        href = html.escape(vv, quote=True)
            if href:
                self.out.append(f'<a href="{href}" target="_blank" rel="noopener noreferrer">')
            else:
                self.out.append("<a>")
        elif t == "br":
            self.out.append("<br/>")
        else:
            self.out.append(f"<{t}>")

    def handle_endtag(self, tag):
        t = tag.lower()
        if t in self.BLOCKED_TAGS:
            self._skip_depth = max(0, self._skip_depth - 1)
            return
        if self._skip_depth > 0 or t not in self.ALLOWED_TAGS or t == "br":
            return
        self.out.append(f"</{t}>")

    def handle_data(self, data):
        if self._skip_depth == 0:
            self.out.append(html.escape(data))


def _sanitize_html(raw: Optional[str]) -> str:
    if not raw:
        return ""
    parser = _SafeHTMLSanitizer()
    parser.feed(raw)
    parser.close()
    return "".join(parser.out)


def _strip_html(raw: Optional[str]) -> str:
    if not raw:
        return ""
    text = re.sub(r"<br\s*/?>", "\n", raw, flags=re.IGNORECASE)
    text = re.sub(r"</p>", "\n\n", text, flags=re.IGNORECASE)
    text = re.sub(r"<[^>]+>", "", text)
    return html.unescape(text).strip()


def _render_placeholders(template_str: str, values: Dict[str, Any]) -> tuple[str, List[str]]:
    missing: List[str] = []

    def _repl(match):
        key = match.group(1).strip()
        if key not in values or values[key] is None:
            missing.append(key)
            return match.group(0)
        return str(values[key])

    rendered = re.sub(r"\{\{\s*([a-zA-Z0-9_]+)\s*\}\}", _repl, template_str or "")
    return rendered, sorted(set(missing))


def _check_contact_permission(user: dict, permission: str):
    from app.services.rbac_service import has_permission

    if user.get("is_system_root") or has_permission(user, permission):
        return
    raise HTTPException(status_code=403, detail=f"Missing required permission: {permission}")


def _resolve_institute_id(user: Optional[dict], requested: Optional[str] = None) -> Optional[str]:
    if requested:
        return requested
    if user and user.get("institute_id"):
        return str(user["institute_id"])
    return None


def _detect_verified_mime(ext: str, content: bytes) -> Optional[str]:
    ext = ext.lower().lstrip(".")
    if len(content) < 4:
        return None
    if ext == "pdf" and content.startswith(b"%PDF-"):
        return "application/pdf"
    if ext in ("jpg", "jpeg") and content.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if ext == "png" and content.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if ext == "doc" and content.startswith(b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1"):
        return "application/msword"
    if ext == "docx" and content.startswith(b"PK\x03\x04"):
        try:
            with zipfile.ZipFile(io.BytesIO(content)) as zf:
                names = set(zf.namelist())
                if "word/document.xml" in names or "[Content_Types].xml" in names:
                    return "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        except Exception:
            return None
    return None


async def _enqueue_contact_email(
    *,
    institute_id: str,
    actor_id: Optional[str],
    recipient_name: str,
    recipient_email: str,
    subject: str,
    body_text: str,
    body_html: Optional[str] = None,
    source_module: str = "CONTACT_MANAGEMENT",
    message_type: str = "CONTACT_REPLY",
    reference_id: Optional[str] = None,
    scheduled_at: Optional[str] = None,
    attachments: Optional[List[Dict[str, Any]]] = None,
) -> Optional[str]:
    try:
        mq_payload = {
            "channel": "EMAIL",
            "message_type": message_type,
            "source_module": source_module,
            "source_entity_id": reference_id,
            "message_title": subject,
            "email_subject": subject,
            "message_body": body_text or _strip_html(body_html) or subject,
            "html_body": body_html,
            "schedule_mode": "SCHEDULED" if scheduled_at else "INSTANT",
            "scheduled_at": scheduled_at,
            "attachments": attachments or [],
            "metadata": {"contact_query_id": reference_id},
            "recipients": [
                {
                    "recipient_type": "VISITOR",
                    "recipient_name": recipient_name,
                    "recipient_contact": recipient_email,
                    "email": recipient_email,
                }
            ],
        }
        rows = await exec_sql(
            "SELECT public.fn_mq_enqueue_messages(%s::UUID, %s::UUID, %s::JSONB) AS res;",
            (institute_id, actor_id, json.dumps(mq_payload)),
        )
        res = rows[0]["res"] if rows else {}
        if not res.get("success"):
            logger.warning("[Contact MQ Enqueue] Stored procedure returned error: %s", res)
        mq_ids = res.get("queue_ids") or []
        if not scheduled_at and mq_ids:
            try:
                await notify_worker_wakeup()
            except Exception:
                pass
        if mq_ids:
            return str(mq_ids[0])
    except Exception as e:
        logger.warning("[Contact MQ Enqueue] Failed: %s", e)
    # Fallback direct SMTP dispatch if queue enqueue returned no IDs or failed
    if not scheduled_at and recipient_email and "@" in recipient_email:
        try:
            from app.services.email_service import EmailService
            svc = EmailService()
            html_out = body_html or f"<div style='font-family:sans-serif;line-height:1.6'><p>{(body_text or subject).replace(chr(10), '<br>')}</p></div>"
            smtp_attachments: List[Dict[str, Any]] = []
            for a in (attachments or []):
                if not isinstance(a, dict):
                    continue
                sp = str(a.get("storage_path") or "").strip()
                if not sp and a.get("id"):
                    try:
                        arows = await exec_sql(
                            "SELECT original_filename, mime_type, storage_path FROM public.contact_enquiry_attachments WHERE id = %s::UUID LIMIT 1;",
                            (str(a["id"]),),
                        )
                        if arows:
                            sp = str(arows[0].get("storage_path") or "").strip()
                    except Exception:
                        pass
                if sp:
                    p = Path(sp)
                    if p.is_file():
                        smtp_attachments.append({
                            "filename": a.get("filename") or p.name,
                            "mime_type": a.get("mime_type"),
                            "content": await asyncio.to_thread(p.read_bytes),
                        })
            ok = await asyncio.to_thread(
                svc.send_email,
                recipient_email,
                subject,
                html_out,
                None,
                "interview_invite.ics",
                smtp_attachments or None,
            )
            if ok:
                return f"direct-smtp-{uuid.uuid4()}"
        except Exception as fallback_err:
            logger.warning("[Contact Direct SMTP Fallback] Failed: %s", fallback_err)
    return None


async def _check_rate_limit(identifier: str, limit: int = 12, window_seconds: int = 300):
    try:
        rows = await exec_sql(
            """
            INSERT INTO public.contact_rate_limits (identifier_key, request_count, window_start)
            VALUES (%s, 1, NOW())
            ON CONFLICT (identifier_key) DO UPDATE SET
                request_count = CASE
                    WHEN contact_rate_limits.window_start < NOW() - make_interval(secs => %s) THEN 1
                    ELSE contact_rate_limits.request_count + 1
                END,
                window_start = CASE
                    WHEN contact_rate_limits.window_start < NOW() - make_interval(secs => %s) THEN NOW()
                    ELSE contact_rate_limits.window_start
                END
            RETURNING request_count;
            """,
            (identifier, window_seconds, window_seconds),
        )
        cnt = rows[0]["request_count"] if rows else 1
        if cnt > limit:
            raise HTTPException(
                status_code=429,
                detail="Too many contact requests in a short period. Please try again after a few minutes.",
            )
    except HTTPException:
        raise
    except Exception as e:
        logger.warning("[Contact Rate Limit] Skipped: %s", e)


# ============================================================================
# Request Schemas
# ============================================================================
class ContactQueryCreate(BaseModel):
    full_name: str
    email: str
    subject: str
    message: str
    institute_id: Optional[str] = None
    campus_id: Optional[str] = None
    country_code: Optional[str] = "+91"
    mobile_number: Optional[str] = None
    category_code: Optional[str] = "GENERAL"
    department_code: Optional[str] = None
    form_type: Optional[str] = None
    source_channel: Optional[str] = "Public Contact Form"
    language_code: Optional[str] = "en"
    consent_accepted: Optional[bool] = True
    attachment_ids: Optional[List[str]] = Field(default_factory=list)
    honeypot: Optional[str] = None
    allow_duplicate: Optional[bool] = False


class ContactQueryUpdate(BaseModel):
    status: str
    response: Optional[str] = None
    priority: Optional[str] = None
    category_code: Optional[str] = None
    department_code: Optional[str] = None
    campus_id: Optional[str] = None
    is_spam: Optional[bool] = None
    is_archived: Optional[bool] = None


class ContactAssignPayload(BaseModel):
    assigned_to: Optional[str] = None
    assigned_team: Optional[str] = None
    department_code: Optional[str] = None
    reason: Optional[str] = None


class ContactReplyPayload(BaseModel):
    entry_type: str = "REPLY"  # REPLY, FORWARD, INTERNAL_NOTE, DRAFT, SCHEDULED_REPLY
    subject: Optional[str] = None
    body_html: Optional[str] = None
    body_text: Optional[str] = None
    recipient_email: Optional[str] = None
    target_status: Optional[str] = None  # Resolved, In Progress, Waiting for Response, Closed
    scheduled_at: Optional[str] = None
    template_id: Optional[str] = None
    attachment_ids: Optional[List[str]] = Field(default_factory=list)


class ContactBulkPayload(BaseModel):
    query_ids: List[str]
    action: str  # SET_STATUS, ASSIGN, SET_PRIORITY, MARK_SPAM, ARCHIVE
    status: Optional[str] = None
    priority: Optional[str] = None
    assigned_to: Optional[str] = None
    assigned_team: Optional[str] = None


class TrackOtpRequestPayload(BaseModel):
    reference_number: str
    contact_identifier: str


class TrackOtpVerifyPayload(BaseModel):
    reference_number: str
    contact_identifier: str
    otp_code: Optional[str] = None


class DepartmentMappingPayload(BaseModel):
    id: Optional[str] = None
    department_code: str
    category_code: str
    subject_label: str
    description: Optional[str] = None
    head_profile_id: Optional[str] = None
    team_name: Optional[str] = None
    default_priority: str = "Medium"
    auto_assign_mode: str = "DEPARTMENT_HEAD"
    notification_emails: List[str] = Field(default_factory=list)
    is_active: bool = True
    sort_order: int = 0


class OfficeLocationPayload(BaseModel):
    id: Optional[str] = None
    name: str
    code: str
    address: Optional[str] = None
    city: Optional[str] = None
    state: Optional[str] = None
    country: Optional[str] = "India"
    postal_code: Optional[str] = None
    status: str = "ACTIVE"
    is_primary: bool = False
    phone: Optional[str] = None
    email: Optional[str] = None
    support_hours: Optional[str] = "Mon - Sat: 9:00 AM - 6:00 PM"
    latitude: Optional[float] = None
    longitude: Optional[float] = None


class TemplatePayload(BaseModel):
    id: Optional[str] = None
    template_code: str
    template_name: str
    channel: str = "EMAIL"
    language: str = "English"
    subject: Optional[str] = None
    body: str
    html_body: Optional[str] = None
    available_variables: List[str] = Field(default_factory=lambda: [
        "visitor_name", "enquiry_reference", "enquiry_subject", "institution_name",
        "campus_name", "assigned_staff", "support_email", "support_phone",
    ])
    is_active: bool = True


class SlaPolicyPayload(BaseModel):
    id: Optional[str] = None
    campus_id: Optional[str] = None
    policy_name: str
    category_code: Optional[str] = None
    department_code: Optional[str] = None
    priority: Optional[str] = None
    first_response_minutes: int = 1440
    resolution_minutes: int = 2880
    reminder_before_minutes: int = 60
    escalate_after_breach_minutes: int = 120
    escalation_target_profile_id: Optional[str] = None
    working_hours_only: bool = True
    working_days: List[int] = Field(default_factory=lambda: [1, 2, 3, 4, 5, 6])
    work_start_time: str = "09:00:00"
    work_end_time: str = "18:00:00"
    timezone: str = "Asia/Kolkata"
    holidays: List[str] = Field(default_factory=list)
    is_active: bool = True
    is_default: bool = False


class AutomationRulePayload(BaseModel):
    id: Optional[str] = None
    rule_name: str
    description: Optional[str] = None
    trigger_event: str = "ON_ENQUIRY_SUBMITTED"
    condition_json: Dict[str, Any] = Field(default_factory=dict)
    action_json: Dict[str, Any] = Field(default_factory=dict)
    execution_order: int = 10
    is_active: bool = True


class SavedViewPayload(BaseModel):
    view_name: str
    is_shared: bool = False
    filters_json: Dict[str, Any] = Field(default_factory=dict)
    columns_json: List[str] = Field(default_factory=list)


# ============================================================================
# PUBLIC ENDPOINTS
# ============================================================================
@router.get("/public/metadata")
async def get_public_contact_metadata(
    request: Request,
    institute_id: Optional[str] = Query(None),
    partner_id: Optional[str] = Query(None),
    host: Optional[str] = Query(None),
):
    eff_inst = institute_id if (institute_id and institute_id not in ("All Institutions", "all", "null")) else None
    eff_part = partner_id if (partner_id and partner_id not in ("All Institutions", "all", "null")) else None

    if not eff_inst and not eff_part:
        try:
            from app.services.domain_service import (
                extract_request_hostname,
                is_local_or_ip_host,
                is_reserved_platform_host,
                resolve_tenant_by_host,
            )
            req_host, _ = extract_request_hostname(request, explicit_host=host)
            if req_host and not is_local_or_ip_host(req_host) and not is_reserved_platform_host(req_host):
                tenant = await resolve_tenant_by_host(req_host)
                if tenant:
                    is_p = bool(tenant.get("is_partner_domain") or tenant.get("portal_type") in ("partner", "partners_console"))
                    if is_p and tenant.get("partner_id"):
                        eff_part = str(tenant["partner_id"])
                    elif tenant.get("institute_id"):
                        eff_inst = str(tenant["institute_id"])
        except Exception:
            pass

    rows = await exec_sql(
        "SELECT public.fn_contact_get_public_metadata(%s::UUID, %s::UUID) AS res;",
        (eff_inst, eff_part),
    )
    res = rows[0]["res"] if rows else {"success": False}
    return res


@router.post("/public/attachments")
async def upload_public_contact_attachment(
    request: Request,
    file: UploadFile = File(...),
    institute_id: Optional[str] = Form(None),
    partner_id: Optional[str] = Form(None),
    host: Optional[str] = Form(None),
):
    client_ip = request.client.host if request.client else "unknown"
    await _check_rate_limit(f"upload:{client_ip}", limit=25, window_seconds=300)

    if not file.filename:
        raise HTTPException(status_code=400, detail="Filename is required")

    ext = Path(file.filename).suffix.lower().lstrip(".")
    blocked_exts = {"exe", "bat", "cmd", "sh", "ps1", "js", "mjs", "html", "htm", "svg", "php", "py", "dll"}
    if ext in blocked_exts:
        raise HTTPException(status_code=400, detail=f"File type .{ext} is not permitted for security reasons.")

    eff_inst = institute_id if (institute_id and institute_id not in ("All Institutions", "all", "null")) else None
    eff_part = partner_id if (partner_id and partner_id not in ("All Institutions", "all", "null")) else None
    if not eff_inst and not eff_part:
        try:
            from app.services.domain_service import (
                extract_request_hostname,
                is_local_or_ip_host,
                is_reserved_platform_host,
                resolve_tenant_by_host,
            )
            req_host, _ = extract_request_hostname(request, explicit_host=host)
            if req_host and not is_local_or_ip_host(req_host) and not is_reserved_platform_host(req_host):
                tenant = await resolve_tenant_by_host(req_host)
                if tenant:
                    is_p = bool(tenant.get("is_partner_domain") or tenant.get("portal_type") in ("partner", "partners_console"))
                    if is_p and tenant.get("partner_id"):
                        eff_part = str(tenant["partner_id"])
                    elif tenant.get("institute_id"):
                        eff_inst = str(tenant["institute_id"])
        except Exception:
            pass

    cfg = {}
    if eff_inst:
        cfg_rows = await exec_sql(
            "SELECT institute_id, published_config FROM public.contact_page_configs WHERE institute_id = %s::UUID LIMIT 1;",
            (eff_inst,),
        )
        cfg = (cfg_rows[0]["published_config"] if cfg_rows else {}) or {}
    elif not eff_part:
        cfg_rows = await exec_sql(
            "SELECT institute_id, published_config FROM public.contact_page_configs ORDER BY created_at ASC LIMIT 1;",
        )
        eff_inst = str(cfg_rows[0]["institute_id"]) if cfg_rows else None
        cfg = (cfg_rows[0]["published_config"] if cfg_rows else {}) or {}

    allowed_exts = [str(e).lower().lstrip(".") for e in (cfg.get("allowed_extensions") or ["pdf", "jpg", "jpeg", "png", "doc", "docx"])]
    max_mb = int(cfg.get("max_attachment_mb") or 5)

    if ext not in allowed_exts:
        raise HTTPException(status_code=400, detail=f"Unsupported file extension .{ext}. Allowed: {', '.join(allowed_exts)}")

    content = await file.read()
    max_bytes = max_mb * 1024 * 1024
    if len(content) == 0:
        raise HTTPException(status_code=400, detail="Uploaded file is empty")
    if len(content) > max_bytes:
        raise HTTPException(status_code=400, detail=f"File size exceeds maximum limit of {max_mb} MB")

    verified_mime = _detect_verified_mime(ext, content)
    if not verified_mime:
        raise HTTPException(
            status_code=400,
            detail=f"File content signature failed verification for .{ext}. Corrupted or spoofed file rejected.",
        )

    sha256 = hashlib.sha256(content).hexdigest()
    safe_dir = ATTACHMENT_ROOT / (eff_inst or eff_part or "default")
    safe_dir.mkdir(parents=True, exist_ok=True)
    stored_name = f"{uuid.uuid4().hex}.{ext}"
    target_path = safe_dir / stored_name
    await asyncio.to_thread(target_path.write_bytes, content)

    rows = await exec_sql(
        """
        INSERT INTO public.contact_enquiry_attachments (
            institute_id, partner_id, original_filename, stored_filename, storage_path, mime_type, file_size, sha256_hash, is_public
        ) VALUES (%s::UUID, %s::UUID, %s, %s, %s, %s, %s, %s, TRUE)
        RETURNING id, original_filename, mime_type, file_size, sha256_hash, created_at;
        """,
        (eff_inst, eff_part, Path(file.filename).name[:255], stored_name, str(target_path), verified_mime, len(content), sha256),
    )
    att = dict(rows[0])
    att["id"] = str(att["id"])
    return {"success": True, "attachment": att}


@router.post("/submit")
@router.post("/public/submit")
async def submit_contact_query(payload: ContactQueryCreate, request: Request):
    # Anti-spam honeypot check
    if payload.honeypot and payload.honeypot.strip():
        raise HTTPException(status_code=400, detail="Spam submission rejected.")

    if not re.match(r"^[^@\s]+@[^@\s]+\.[^@\s]+$", payload.email.strip()):
        raise HTTPException(status_code=422, detail="Please enter a valid email address.")

    if payload.mobile_number:
        digits = re.sub(r"[^0-9]", "", payload.mobile_number)
        if len(digits) < 7 or len(digits) > 15:
            raise HTTPException(status_code=422, detail="Mobile number must contain between 7 and 15 digits.")

    client_ip = request.client.host if request.client else "unknown"
    await _check_rate_limit(f"submit:{client_ip}:{payload.email.strip().lower()}", limit=12, window_seconds=300)

    clean_subject = html.unescape(payload.subject.strip())
    clean_message = _strip_html(_sanitize_html(payload.message.strip())) or payload.message.strip()

    eff_inst = payload.institute_id if (payload.institute_id and payload.institute_id not in ("All Institutions", "all", "null")) else None
    eff_part = None
    if not eff_inst:
        try:
            from app.services.domain_service import (
                extract_request_hostname,
                is_local_or_ip_host,
                is_reserved_platform_host,
                resolve_tenant_by_host,
            )
            req_host, _ = extract_request_hostname(request)
            if req_host and not is_local_or_ip_host(req_host) and not is_reserved_platform_host(req_host):
                tenant = await resolve_tenant_by_host(req_host)
                if tenant:
                    is_p = bool(tenant.get("is_partner_domain") or tenant.get("portal_type") in ("partner", "partners_console"))
                    if is_p and tenant.get("partner_id"):
                        eff_part = str(tenant["partner_id"])
                    elif tenant.get("institute_id"):
                        eff_inst = str(tenant["institute_id"])
        except Exception:
            pass

    sp_payload = {
        "institute_id": eff_inst,
        "partner_id": eff_part,
        "campus_id": payload.campus_id,
        "full_name": payload.full_name.strip(),
        "email": payload.email.strip(),
        "country_code": payload.country_code or "+91",
        "mobile_number": payload.mobile_number,
        "category_code": payload.category_code or "GENERAL",
        "department_code": payload.department_code,
        "form_type": payload.form_type,
        "subject": clean_subject,
        "message": clean_message,
        "source_channel": payload.source_channel or "Public Contact Form",
        "language_code": payload.language_code or "en",
        "visitor_ip": client_ip,
        "user_agent": (request.headers.get("user-agent") or "")[:300],
        "consent_accepted": payload.consent_accepted if payload.consent_accepted is not None else True,
        "allow_duplicate": bool(payload.allow_duplicate),
    }

    rows = await exec_sql(
        "SELECT public.fn_contact_submit_enquiry(%s::JSONB) AS res;",
        (json.dumps(sp_payload),),
    )
    res = rows[0]["res"] if rows else {"success": False, "error": "Failed to submit enquiry"}

    if not res.get("success"):
        status_code = 409 if res.get("is_duplicate") else 400
        raise HTTPException(status_code=status_code, detail=res.get("error") or "Submission failed")

    query_id = str(res["query_id"])
    msg_id = str(res["message_id"])
    institute_id = str(res["institute_id"]) if res.get("institute_id") else None
    partner_id = str(res["partner_id"]) if res.get("partner_id") else eff_part

    # Link pre-uploaded attachments to this enquiry and initial submission message
    if payload.attachment_ids:
        await exec_sql(
            """
            UPDATE public.contact_enquiry_attachments
            SET query_id = %s::UUID,
                message_id = %s::UUID,
                institute_id = COALESCE(institute_id, %s::UUID),
                partner_id = COALESCE(partner_id, %s::UUID)
            WHERE id = ANY(%s::UUID[]) AND query_id IS NULL;
            """,
            (query_id, msg_id, institute_id, partner_id, payload.attachment_ids),
        )
        att_rows = await exec_sql(
            "SELECT id, original_filename, mime_type, file_size FROM public.contact_enquiry_attachments WHERE query_id = %s::UUID;",
            (query_id,),
        )
        await exec_sql(
            "UPDATE public.contact_enquiry_messages SET attachments = %s::JSONB WHERE id = %s::UUID;",
            (json.dumps([{k: (str(v) if k == "id" else v) for k, v in a.items()} for a in att_rows]), msg_id),
        )

    # Notify admins & assigned staff in-app (institute OR partner portal)
    if institute_id or partner_id:
        try:
            notify_targets: List[str] = []
            if res.get("assigned_to"):
                notify_targets.append(str(res["assigned_to"]))
            if institute_id:
                adm_rows = await exec_sql(
                    "SELECT id FROM public.profiles WHERE institute_id = %s::UUID AND LOWER(role) IN ('super_admin','admin','director') ORDER BY created_at ASC LIMIT 3;",
                    (institute_id,),
                )
            else:
                adm_rows = await exec_sql(
                    """
                    SELECT DISTINCT pu.id
                    FROM public.platform_users pu
                    LEFT JOIN public.federated_partner_users fpu ON fpu.platform_user_id = pu.id
                    WHERE (pu.partner_id = %s::UUID OR fpu.partner_id = %s::UUID)
                      AND pu.deleted_at IS NULL
                      AND LOWER(COALESCE(pu.status, 'active')) IN ('active', 'approved')
                    ORDER BY pu.id ASC LIMIT 5;
                    """,
                    (partner_id, partner_id),
                )
            for ar in adm_rows or []:
                sid = str(ar["id"])
                if sid not in notify_targets:
                    notify_targets.append(sid)

            for uid in notify_targets:
                await exec_sql(
                    """
                    INSERT INTO public.notifications (
                        institute_id, partner_id, user_id, title, body, message, type, category,
                        reference_id, reference_type, action_url, portal_scope, priority, status
                    )
                    VALUES (%s::UUID, %s::UUID, %s::UUID, %s, %s, %s, 'contact_enquiry', 'CONTACT_MANAGEMENT', %s::UUID, 'contact_query', %s, %s, %s, 'New');
                    """,
                    (
                        institute_id,
                        partner_id,
                        uid,
                        f"New Contact Enquiry [{res['reference_number']}]",
                        f"{payload.full_name.strip()} submitted '{clean_subject}'",
                        f"{payload.full_name.strip()} submitted '{clean_subject}'",
                        query_id,
                        f"/admin/parent-requests?query_id={query_id}" if institute_id else f"/platform/contact-queries?query_id={query_id}",
                        "admin" if institute_id else "partner",
                        str(res.get("priority") or "medium").lower(),
                    ),
                )
        except Exception as e:
            logger.warning("[Contact Notification] In-app notify failed: %s", e)

    # Send Auto-Acknowledgement Email via Message Queue
    auto_ack_sent = False
    if institute_id and res.get("auto_ack_enabled", True):
        try:
            institute_rows = await exec_sql("SELECT name FROM public.institutes WHERE id = %s::UUID LIMIT 1;", (institute_id,))
            inst_name = institute_rows[0]["name"] if institute_rows else "Institute ERP"
            tpl_rows = await exec_sql(
                """
                SELECT id, subject, body, html_body FROM public.communication_templates
                WHERE institute_id = %s::UUID AND template_code = %s AND is_active = TRUE
                LIMIT 1;
                """,
                (institute_id, res.get("auto_ack_template_code") or "CONTACT_AUTO_ACK"),
            )
            resolved_campus_name = inst_name
            if payload.campus_id:
                c_rows = await exec_sql(
                    "SELECT name FROM public.campuses WHERE id = %s::UUID AND deleted_at IS NULL LIMIT 1;",
                    (payload.campus_id,),
                )
                if c_rows and c_rows[0].get("name"):
                    resolved_campus_name = c_rows[0]["name"]
            else:
                c_rows = await exec_sql(
                    "SELECT name FROM public.campuses WHERE institute_id = %s::UUID AND deleted_at IS NULL ORDER BY created_at ASC LIMIT 1;",
                    (institute_id,),
                )
                if c_rows and c_rows[0].get("name"):
                    resolved_campus_name = c_rows[0]["name"]

            ctx_vars = {
                "visitor_name": payload.full_name.strip(),
                "enquiry_reference": res["reference_number"],
                "enquiry_subject": clean_subject,
                "institution_name": inst_name,
                "campus_name": resolved_campus_name,
                "assigned_staff": res.get("assigned_team") or "Support Desk",
                "support_email": res.get("support_email") or "support@instituteerp.com",
                "support_phone": res.get("support_phone") or "+91 98765 43210",
            }
            if tpl_rows:
                ack_subj, _ = _render_placeholders(tpl_rows[0]["subject"] or f"Acknowledgement [{res['reference_number']}]", ctx_vars)
                ack_body, _ = _render_placeholders(tpl_rows[0]["body"] or "", ctx_vars)
                ack_html, _ = _render_placeholders(tpl_rows[0]["html_body"] or "", ctx_vars)
            else:
                ack_subj = f"We received your enquiry [{res['reference_number']}]"
                ack_body = f"Dear {payload.full_name.strip()},\nYour enquiry ({res['reference_number']}) regarding '{clean_subject}' has been logged."
                ack_html = None

            mq_id = await _enqueue_contact_email(
                institute_id=institute_id,
                actor_id=None,
                recipient_name=payload.full_name.strip(),
                recipient_email=payload.email.strip(),
                subject=ack_subj,
                body_text=ack_body,
                body_html=ack_html,
                message_type="CONTACT_AUTO_ACK",
                reference_id=query_id,
            )
            await exec_sql(
                """
                INSERT INTO public.contact_enquiry_messages (
                    query_id, institute_id, entry_type, is_internal, sender_type, sender_name,
                    recipient_email, subject, body_text, body_html, mq_message_id, delivery_status
                ) VALUES (%s::UUID, %s::UUID, 'AUTO_ACK', FALSE, 'SYSTEM', 'Auto-Acknowledgement Engine', %s, %s, %s, %s, %s::UUID, 'QUEUED');
                """,
                (query_id, institute_id, payload.email.strip(), ack_subj, ack_body, ack_html, mq_id),
            )
            auto_ack_sent = True
        except Exception as e:
            logger.warning("[Contact Auto-Ack] Failed: %s", e)

    return {
        "success": True,
        "message": "Query submitted successfully",
        "data": {
            **res,
            "id": query_id,
            "full_name": payload.full_name.strip(),
            "email": payload.email.strip(),
            "subject": clean_subject,
            "auto_ack_sent": auto_ack_sent,
        },
    }


@router.post("/track/request-otp")
async def request_public_track_otp(payload: TrackOtpRequestPayload, request: Request):
    client_ip = request.client.host if request.client else "unknown"
    await _check_rate_limit(f"track:{client_ip}:{payload.reference_number.strip().upper()}", limit=10, window_seconds=300)

    rows = await exec_sql(
        "SELECT public.fn_contact_public_track_enquiry(%s, %s, FALSE) AS res;",
        (payload.reference_number.strip(), payload.contact_identifier.strip()),
    )
    res = rows[0]["res"] if rows else {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Enquiry not found")

    enq = res["enquiry"]
    institute_id = str(enq["institute_id"])

    # Check if OTP required in published config
    cfg_rows = await exec_sql("SELECT published_config FROM public.contact_page_configs WHERE institute_id = %s::UUID LIMIT 1;", (institute_id,))
    cfg = (cfg_rows[0]["published_config"] if cfg_rows else {}) or {}
    otp_required = cfg.get("tracking_otp_required", True)
    if not otp_required:
        full_rows = await exec_sql(
            "SELECT public.fn_contact_public_track_enquiry(%s, %s, TRUE) AS res;",
            (payload.reference_number.strip(), payload.contact_identifier.strip()),
        )
        return {"success": True, "otp_required": False, **full_rows[0]["res"]}

    otp_code = f"{secrets.randbelow(900000) + 100000}"
    otp_hash = hashlib.sha256(otp_code.encode("utf-8")).hexdigest()
    await exec_sql(
        """
        INSERT INTO public.contact_tracking_otps (query_id, reference_number, contact_identifier, otp_hash, expires_at)
        VALUES (%s::UUID, %s, %s, %s, NOW() + INTERVAL '10 minutes');
        """,
        (str(enq["id"]), enq["reference_number"], payload.contact_identifier.strip().lower(), otp_hash),
    )

    await _enqueue_contact_email(
        institute_id=institute_id,
        actor_id=None,
        recipient_name=enq.get("full_name") or "Visitor",
        recipient_email=enq.get("email"),
        subject=f"Verification Code for Enquiry {enq['reference_number']}",
        body_text=f"Your verification code to track enquiry {enq['reference_number']} is: {otp_code}. Valid for 10 minutes.",
        message_type="CONTACT_TRACKING_OTP",
        reference_id=str(enq["id"]),
    )

    email_str = enq.get("email") or ""
    masked = (email_str[:2] + "***@" + email_str.split("@")[-1]) if "@" in email_str else "***"
    return {
        "success": True,
        "otp_required": True,
        "masked_destination": masked,
        "message": f"A 6-digit verification code has been sent to {masked}.",
    }


@router.post("/track/verify")
async def verify_public_track_otp(payload: TrackOtpVerifyPayload):
    rows = await exec_sql(
        "SELECT public.fn_contact_public_track_enquiry(%s, %s, FALSE) AS res;",
        (payload.reference_number.strip(), payload.contact_identifier.strip()),
    )
    res = rows[0]["res"] if rows else {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Enquiry not found")

    enq = res["enquiry"]
    institute_id = str(enq["institute_id"])
    cfg_rows = await exec_sql("SELECT published_config FROM public.contact_page_configs WHERE institute_id = %s::UUID LIMIT 1;", (institute_id,))
    cfg = (cfg_rows[0]["published_config"] if cfg_rows else {}) or {}
    otp_required = cfg.get("tracking_otp_required", True)

    if otp_required:
        if not payload.otp_code or not payload.otp_code.strip():
            raise HTTPException(status_code=400, detail="Verification OTP code is required.")

        otp_rows = await exec_sql(
            """
            SELECT id, otp_hash, expires_at, attempt_count
            FROM public.contact_tracking_otps
            WHERE UPPER(reference_number) = UPPER(%s) AND verified_at IS NULL
            ORDER BY created_at DESC
            LIMIT 1;
            """,
            (payload.reference_number.strip(),),
        )
        if not otp_rows:
            raise HTTPException(status_code=400, detail="No active verification OTP found. Please request a new OTP.")

        otp_rec = otp_rows[0]
        if otp_rec["attempt_count"] >= 5:
            raise HTTPException(status_code=429, detail="Maximum OTP attempts exceeded. Please request a new OTP.")

        exp = otp_rec["expires_at"]
        if exp and exp < datetime.now(timezone.utc):
            raise HTTPException(status_code=400, detail="Verification OTP has expired. Please request a new one.")

        given_hash = hashlib.sha256(payload.otp_code.strip().encode("utf-8")).hexdigest()
        if not secrets.compare_digest(given_hash, otp_rec["otp_hash"]):
            await exec_sql(
                "UPDATE public.contact_tracking_otps SET attempt_count = attempt_count + 1 WHERE id = %s::UUID;",
                (str(otp_rec["id"]),),
            )
            raise HTTPException(status_code=403, detail="Invalid verification OTP code.")

        await exec_sql(
            "UPDATE public.contact_tracking_otps SET verified_at = NOW() WHERE id = %s::UUID;",
            (str(otp_rec["id"]),),
        )

    full_rows = await exec_sql(
        "SELECT public.fn_contact_public_track_enquiry(%s, %s, TRUE) AS res;",
        (payload.reference_number.strip(), payload.contact_identifier.strip()),
    )
    return full_rows[0]["res"]


@router.get("/attachments/{attachment_id}/download")
async def download_contact_attachment(
    attachment_id: str,
    reference_number: Optional[str] = Query(None),
    user=Depends(get_current_user_optional),
):
    rows = await exec_sql(
        """
        SELECT a.*, cq.reference_number AS query_ref
        FROM public.contact_enquiry_attachments a
        LEFT JOIN public.contact_queries cq ON cq.id = a.query_id
        WHERE a.id = %s::UUID
        LIMIT 1;
        """,
        (attachment_id,),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Attachment not found")
    att = rows[0]

    if user:
        _check_contact_permission(user, "contact_queries.view")
    else:
        if not att.get("is_public") or not reference_number or (att.get("query_ref") or "").upper() != reference_number.strip().upper():
            raise HTTPException(status_code=403, detail="Authentication or matching enquiry reference required.")

    path = Path(att["storage_path"])
    if not path.exists():
        raise HTTPException(status_code=404, detail="Stored file not found on disk")

    return FileResponse(
        path=str(path),
        filename=att["original_filename"],
        media_type=att["mime_type"] or "application/octet-stream",
    )


# ============================================================================
# ADMIN INBOX, DETAIL, ASSIGNMENT, REPLY, INTERNAL NOTES, BULK ACTIONS
# ============================================================================
@router.get("/admin/lookups")
async def get_admin_contact_lookups(
    institute_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.view")
    eff_institute = _resolve_institute_id(user, institute_id)

    from app.services.db_pool import call_sp
    data = await call_sp("fn_contact_get_admin_lookups", "%s::UUID", (eff_institute,)) or {}
    return {
        "success": True,
        "statuses": data.get("statuses", []),
        "priorities": data.get("priorities", []),
        "categories": data.get("categories", []),
        "channels": data.get("channels", []),
        "assign_modes": data.get("assign_modes", []),
        "departments": data.get("departments", []),
        "campuses": data.get("campuses", []),
        "staff": data.get("staff", []),
    }


@router.get("/admin/queries")
async def list_contact_queries(
    tab: Optional[str] = Query("ALL"),
    status: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    category_code: Optional[str] = Query(None),
    department_code: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    source_channel: Optional[str] = Query(None),
    sla_status: Optional[str] = Query(None),
    assigned_to: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    date_from: Optional[str] = Query(None),
    date_to: Optional[str] = Query(None),
    include_archived: bool = Query(False),
    sort_by: Optional[str] = Query("created_at"),
    sort_order: Optional[str] = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    institute_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.view")
    eff_institute = _resolve_institute_id(user, institute_id)
    filters = {
        "tab": tab,
        "status": status,
        "priority": priority,
        "category_code": category_code,
        "department_code": department_code,
        "campus_id": campus_id,
        "source_channel": source_channel,
        "sla_status": sla_status,
        "assigned_to": assigned_to,
        "search": search,
        "date_from": date_from,
        "date_to": date_to,
        "include_archived": include_archived,
        "sort_by": sort_by,
        "sort_order": sort_order,
        "page": page,
        "page_size": page_size,
    }
    rows = await exec_sql(
        "SELECT public.fn_contact_admin_get_inbox(%s::UUID, %s::UUID, %s, %s::JSONB) AS res;",
        (eff_institute, str(user["id"]), user.get("role") or "", json.dumps(filters)),
    )
    return rows[0]["res"] if rows else {"success": True, "kpis": {}, "data": [], "total": 0, "page": page, "page_size": page_size}


@router.get("/admin/queries/{query_id}")
async def get_contact_query_detail(
    query_id: str,
    institute_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.view")
    eff_institute = _resolve_institute_id(user, institute_id)
    rows = await exec_sql(
        "SELECT public.fn_contact_admin_get_detail(%s::UUID, %s::UUID) AS res;",
        (query_id, eff_institute),
    )
    res = rows[0]["res"] if rows else {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Enquiry not found")

    from app.services.rbac_service import has_permission
    if not (user.get("is_system_root") or has_permission(user, "contact_queries.view_all", "contact_management.feature.assign")):
        enq = res["enquiry"]
        if str(enq.get("assigned_to") or "") != str(user["id"]):
            raise HTTPException(status_code=403, detail="You can only inspect enquiries assigned to you.")

    return res


@router.delete("/admin/queries/{query_id}")
async def delete_contact_query(
    query_id: str,
    institute_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.manage_status")
    eff_institute = _resolve_institute_id(user, institute_id)
    deleted = await exec_sql(
        "DELETE FROM public.contact_queries WHERE id = %s::UUID AND (%s::UUID IS NULL OR institute_id = %s::UUID) RETURNING id::text;",
        (query_id, eff_institute, eff_institute),
    )
    if not deleted:
        raise HTTPException(status_code=404, detail="Query not found")
    return {"success": True, "message": "Contact query deleted", "data": {"id": deleted[0]["id"]}}


@router.put("/admin/queries/{query_id}")
@router.patch("/admin/queries/{query_id}/status")
async def update_contact_query(
    query_id: str,
    payload: ContactQueryUpdate,
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.manage_status")
    eff_institute = _resolve_institute_id(user)

    prev_rows = await exec_sql(
        "SELECT id, institute_id, status, priority, reference_number, full_name, email, subject FROM public.contact_queries WHERE id = %s::UUID AND (%s::UUID IS NULL OR institute_id = %s::UUID) LIMIT 1;",
        (query_id, eff_institute, eff_institute),
    )
    if not prev_rows:
        raise HTTPException(status_code=404, detail="Query not found")
    prev = prev_rows[0]

    reopened_inc = 1 if (prev["status"] in ("Resolved", "Closed") and payload.status not in ("Resolved", "Closed", "Spam")) else 0
    is_spam = payload.is_spam if payload.is_spam is not None else (payload.status.lower() == "spam")

    updated = await exec_sql(
        """
        UPDATE public.contact_queries
        SET
            status = %s,
            response = COALESCE(%s, response),
            priority = COALESCE(%s, priority),
            category_code = COALESCE(%s, category_code),
            department_code = COALESCE(%s, department_code),
            campus_id = COALESCE(%s::UUID, campus_id),
            is_spam = %s,
            is_archived = COALESCE(%s, is_archived),
            reopened_count = reopened_count + %s,
            resolved_at = CASE WHEN %s = 'Resolved' THEN COALESCE(resolved_at, NOW()) ELSE resolved_at END,
            closed_at = CASE WHEN %s = 'Closed' THEN COALESCE(closed_at, NOW()) ELSE closed_at END,
            sla_status = CASE WHEN %s IN ('Resolved', 'Closed') THEN 'Met' ELSE sla_status END,
            last_activity_at = NOW(),
            updated_by = %s::UUID,
            updated_at = NOW()
        WHERE id = %s::UUID
        RETURNING *;
        """,
        (
            payload.status,
            payload.response,
            payload.priority,
            payload.category_code,
            payload.department_code,
            payload.campus_id,
            is_spam,
            payload.is_archived,
            reopened_inc,
            payload.status,
            payload.status,
            payload.status,
            str(user["id"]),
            query_id,
        ),
    )

    if prev["status"] != payload.status:
        await exec_sql(
            """
            INSERT INTO public.contact_enquiry_messages (
                query_id, institute_id, entry_type, is_internal, sender_type, sender_profile_id,
                sender_name, subject, body_text, delivery_status, created_by
            ) VALUES (%s::UUID, %s::UUID, 'SYSTEM_EVENT', TRUE, 'SYSTEM', %s::UUID, %s, 'Status Changed', %s, 'LOGGED', %s::UUID);
            """,
            (
                query_id,
                str(prev["institute_id"]),
                str(user["id"]),
                user.get("full_name") or user.get("email") or "Admin",
                f"Status updated from '{prev['status']}' to '{payload.status}'.",
                str(user["id"]),
            ),
        )

    return {"success": True, "message": "Query updated successfully", "data": json.loads(json.dumps(updated[0], default=str))}


@router.patch("/admin/queries/{query_id}/assign")
async def assign_contact_query(
    query_id: str,
    payload: ContactAssignPayload,
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.assign")
    eff_institute = _resolve_institute_id(user)
    rows = await exec_sql(
        "SELECT public.fn_contact_admin_assign_enquiry(%s::UUID, %s::UUID, %s::UUID, %s, %s, %s::UUID, %s) AS res;",
        (
            query_id,
            eff_institute,
            payload.assigned_to or None,
            payload.assigned_team,
            payload.department_code,
            str(user["id"]),
            payload.reason,
        ),
    )
    res = rows[0]["res"] if rows else {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Assignment failed")

    if payload.assigned_to and eff_institute:
        await exec_sql(
            """
            INSERT INTO public.notifications (institute_id, user_id, title, body, message, type, category, reference_id, reference_type, priority, status)
            VALUES (%s::UUID, %s::UUID, 'Contact Enquiry Assigned to You', 'A public contact enquiry was assigned to you for follow-up.', 'A public contact enquiry was assigned to you for follow-up.', 'contact_assignment', 'CONTACT_MANAGEMENT', %s::UUID, 'contact_query', 'high', 'New');
            """,
            (eff_institute, payload.assigned_to, query_id),
        )
    return res


@router.post("/admin/queries/{query_id}/attachments")
async def upload_admin_contact_attachment(
    query_id: str,
    file: UploadFile = File(...),
    is_public: bool = Form(True),
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.reply")
    if not file.filename:
        raise HTTPException(status_code=400, detail="Filename is required")

    ext = Path(file.filename).suffix.lower().lstrip(".")
    content = await file.read()
    verified_mime = _detect_verified_mime(ext, content)
    if not verified_mime:
        raise HTTPException(status_code=400, detail=f"Unsupported or invalid file signature for .{ext}")
    if len(content) > 10 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="File size exceeds 10 MB limit")

    eff_institute = _resolve_institute_id(user)
    sha256 = hashlib.sha256(content).hexdigest()
    safe_dir = ATTACHMENT_ROOT / (eff_institute or "default")
    safe_dir.mkdir(parents=True, exist_ok=True)
    stored_name = f"{uuid.uuid4().hex}.{ext}"
    target_path = safe_dir / stored_name
    await asyncio.to_thread(target_path.write_bytes, content)

    rows = await exec_sql(
        """
        INSERT INTO public.contact_enquiry_attachments (
            query_id, institute_id, original_filename, stored_filename, storage_path, mime_type, file_size, sha256_hash, is_public, uploaded_by
        ) VALUES (%s::UUID, %s::UUID, %s, %s, %s, %s, %s, %s, %s, %s::UUID)
        RETURNING id, original_filename, mime_type, file_size, is_public, created_at;
        """,
        (query_id, eff_institute, Path(file.filename).name[:255], stored_name, str(target_path), verified_mime, len(content), sha256, is_public, str(user["id"])),
    )
    att = dict(rows[0])
    att["id"] = str(att["id"])
    return {"success": True, "attachment": att}


@router.post("/admin/queries/{query_id}/reply")
async def post_contact_reply_or_note(
    query_id: str,
    payload: ContactReplyPayload,
    user=Depends(get_current_user),
):
    entry_type = payload.entry_type.upper()
    if entry_type == "INTERNAL_NOTE":
        _check_contact_permission(user, "contact_queries.internal_notes")
    else:
        _check_contact_permission(user, "contact_queries.reply")

    eff_institute = _resolve_institute_id(user)
    q_rows = await exec_sql(
        "SELECT id, institute_id, full_name, email, subject, reference_number FROM public.contact_queries WHERE id = %s::UUID AND (%s::UUID IS NULL OR institute_id = %s::UUID) LIMIT 1;",
        (query_id, eff_institute, eff_institute),
    )
    if not q_rows:
        raise HTTPException(status_code=404, detail="Enquiry not found")
    q = q_rows[0]
    institute_id = str(q["institute_id"] or eff_institute)

    clean_html = _sanitize_html(payload.body_html) if payload.body_html else None
    plain_text = (payload.body_text or "").strip() or _strip_html(clean_html)
    if not plain_text:
        raise HTTPException(status_code=422, detail="Reply or note content cannot be empty.")

    att_list: List[Dict[str, Any]] = []
    if payload.attachment_ids:
        att_rows = await exec_sql(
            "SELECT id, original_filename, mime_type, file_size, storage_path FROM public.contact_enquiry_attachments WHERE id = ANY(%s::UUID[]);",
            (payload.attachment_ids,),
        )
        for a in att_rows:
            att_list.append({
                "id": str(a["id"]),
                "filename": a["original_filename"],
                "mime_type": a["mime_type"],
                "file_size": a["file_size"],
            })

    mq_message_id: Optional[str] = None
    is_internal = entry_type == "INTERNAL_NOTE"
    is_draft = entry_type == "DRAFT"

    if not is_internal and not is_draft:
        target_email = (payload.recipient_email or q["email"] or "").strip()
        subj = (payload.subject or f"Re: [{q.get('reference_number') or 'ENQ'}] {q['subject']}").strip()
        mq_message_id = await _enqueue_contact_email(
            institute_id=institute_id,
            actor_id=str(user["id"]),
            recipient_name=q["full_name"],
            recipient_email=target_email,
            subject=subj,
            body_text=plain_text,
            body_html=clean_html,
            message_type="CONTACT_ADMIN_REPLY" if entry_type != "FORWARD" else "CONTACT_FORWARD",
            reference_id=query_id,
            scheduled_at=payload.scheduled_at,
            attachments=att_list,
        )

    sp_payload = {
        "entry_type": entry_type,
        "is_internal": is_internal,
        "is_draft": is_draft,
        "subject": payload.subject,
        "body_html": clean_html,
        "body_text": plain_text,
        "recipient_email": payload.recipient_email or q["email"],
        "target_status": payload.target_status,
        "scheduled_at": payload.scheduled_at,
        "template_id": payload.template_id,
        "mq_message_id": mq_message_id,
        "attachments": att_list,
    }
    rows = await exec_sql(
        "SELECT public.fn_contact_admin_add_message_or_note(%s::UUID, %s::UUID, %s::UUID, %s::JSONB) AS res;",
        (query_id, institute_id, str(user["id"]), json.dumps(sp_payload)),
    )
    res = rows[0]["res"] if rows else {"success": False}
    if res.get("success") and payload.attachment_ids and res.get("message_id"):
        await exec_sql(
            "UPDATE public.contact_enquiry_attachments SET query_id = %s::UUID, message_id = %s::UUID WHERE id = ANY(%s::UUID[]);",
            (query_id, str(res["message_id"]), payload.attachment_ids),
        )
    return {**res, "mq_message_id": mq_message_id}


@router.post("/admin/queries/bulk")
async def bulk_update_contact_queries(
    payload: ContactBulkPayload,
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.bulk_actions")
    eff_institute = _resolve_institute_id(user)
    rows = await exec_sql(
        "SELECT public.fn_contact_admin_bulk_action(%s::UUID, %s::UUID, %s::UUID[], %s, %s::JSONB) AS res;",
        (
            eff_institute,
            str(user["id"]),
            payload.query_ids,
            payload.action,
            json.dumps({
                "status": payload.status,
                "priority": payload.priority,
                "assigned_to": payload.assigned_to,
                "assigned_team": payload.assigned_team,
            }),
        ),
    )
    res = rows[0]["res"] if rows else {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Bulk operation failed")
    return res


# ============================================================================
# DEPARTMENTS & SUBJECTS, CHANNELS, OFFICE LOCATIONS (CAMPUSES), TEMPLATES
# ============================================================================
@router.get("/admin/departments")
async def list_contact_department_mappings(user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.view")
    eff_institute = _resolve_institute_id(user)
    rows = await exec_sql(
        """
        SELECT dm.*, p.full_name AS head_name, p.email AS head_email
        FROM public.contact_department_mappings dm
        LEFT JOIN public.profiles p ON p.id = dm.head_profile_id
        WHERE (%s::UUID IS NULL OR dm.institute_id = %s::UUID)
        ORDER BY dm.sort_order ASC, dm.created_at ASC;
        """,
        (eff_institute, eff_institute),
    )
    return {"success": True, "data": json.loads(json.dumps(rows, default=str))}


@router.post("/admin/departments")
async def upsert_contact_department_mapping(payload: DepartmentMappingPayload, user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.manage_config")
    eff_institute = _resolve_institute_id(user)
    if not eff_institute:
        raise HTTPException(status_code=400, detail="Institute context required")

    rows = await exec_sql(
        """
        INSERT INTO public.contact_department_mappings (
            institute_id, department_code, category_code, subject_label, description,
            head_profile_id, team_name, default_priority, auto_assign_mode, notification_emails,
            is_active, sort_order, created_by, updated_by
        ) VALUES (%s::UUID, %s, %s, %s, %s, %s::UUID, %s, %s, %s, %s::JSONB, %s, %s, %s::UUID, %s::UUID)
        ON CONFLICT (institute_id, category_code, department_code) DO UPDATE SET
            subject_label = EXCLUDED.subject_label,
            description = EXCLUDED.description,
            head_profile_id = EXCLUDED.head_profile_id,
            team_name = EXCLUDED.team_name,
            default_priority = EXCLUDED.default_priority,
            auto_assign_mode = EXCLUDED.auto_assign_mode,
            notification_emails = EXCLUDED.notification_emails,
            is_active = EXCLUDED.is_active,
            sort_order = EXCLUDED.sort_order,
            updated_by = EXCLUDED.updated_by,
            updated_at = NOW()
        RETURNING *;
        """,
        (
            eff_institute, payload.department_code.upper(), payload.category_code.upper(),
            payload.subject_label.strip(), payload.description, payload.head_profile_id or None,
            payload.team_name, payload.default_priority, payload.auto_assign_mode,
            json.dumps(payload.notification_emails), payload.is_active, payload.sort_order,
            str(user["id"]), str(user["id"]),
        ),
    )
    return {"success": True, "data": json.loads(json.dumps(rows[0], default=str))}


@router.delete("/admin/departments/{mapping_id}")
async def delete_contact_department_mapping(mapping_id: str, user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.manage_config")
    eff_institute = _resolve_institute_id(user)
    await exec_sql(
        "DELETE FROM public.contact_department_mappings WHERE id = %s::UUID AND (%s::UUID IS NULL OR institute_id = %s::UUID);",
        (mapping_id, eff_institute, eff_institute),
    )
    return {"success": True}


@router.get("/admin/channels")
async def list_contact_channels(user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.view")
    eff_institute = _resolve_institute_id(user)
    cfg_rows = await exec_sql(
        "SELECT draft_config, published_config FROM public.contact_page_configs WHERE (%s::UUID IS NULL OR institute_id = %s::UUID) LIMIT 1;",
        (eff_institute, eff_institute),
    )
    cfg = (cfg_rows[0]["published_config"] if cfg_rows else {}) or {}
    channels_cfg = cfg.get("channels") or {}
    counts = await exec_sql(
        """
        SELECT COALESCE(source_channel, 'Public Contact Form') AS channel, COUNT(*) AS total
        FROM public.contact_queries
        WHERE (%s::UUID IS NULL OR institute_id = %s::UUID)
        GROUP BY 1;
        """,
        (eff_institute, eff_institute),
    )
    cnt_map = {r["channel"]: int(r["total"]) for r in counts}
    mq_rows = await exec_sql(
        """
        SELECT channel,
               is_enabled,
               COALESCE(
                   NULLIF(sender_email, ''),
                   NULLIF(sender_name, ''),
                   NULLIF(sms_sender_number, ''),
                   NULLIF(whatsapp_sender_number, '')
               ) AS sender_identity,
               provider_name AS provider_type
        FROM public.communication_channel_configs
        WHERE (%s::UUID IS NULL OR institute_id = %s::UUID);
        """,
        (eff_institute, eff_institute),
    )
    mq_map = {str(r["channel"]).upper(): r for r in mq_rows}

    channel_list = [
        {"key": "public_form", "name": "Public Contact Form", "total_enquiries": cnt_map.get("Public Contact Form", 0), **(channels_cfg.get("public_form") or {"enabled": True, "response_sla": "Within 24 Hours"})},
        {"key": "email", "name": "Email", "total_enquiries": cnt_map.get("Email", 0), "mq_connected": bool(mq_map.get("EMAIL", {}).get("is_enabled")), "sender": mq_map.get("EMAIL", {}).get("sender_identity"), **(channels_cfg.get("email") or {"enabled": True})},
        {"key": "phone", "name": "Phone", "total_enquiries": cnt_map.get("Phone", 0), **(channels_cfg.get("phone") or {"enabled": True})},
        {"key": "whatsapp", "name": "WhatsApp", "total_enquiries": cnt_map.get("WhatsApp", 0), "mq_connected": bool(mq_map.get("WHATSAPP", {}).get("is_enabled")), **(channels_cfg.get("whatsapp") or {"enabled": True})},
        {"key": "live_chat", "name": "Live Chat", "total_enquiries": cnt_map.get("Live Chat", 0), **(channels_cfg.get("live_chat") or {"enabled": True})},
        {"key": "website", "name": "Website", "total_enquiries": cnt_map.get("Website", 0), **(channels_cfg.get("website") or {"enabled": True})},
    ]
    return {"success": True, "channels": channel_list}


@router.get("/admin/offices")
async def list_contact_offices(user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.view")
    eff_institute = _resolve_institute_id(user)
    rows = await exec_sql(
        "SELECT * FROM public.campuses WHERE (%s::UUID IS NULL OR institute_id = %s::UUID) AND deleted_at IS NULL ORDER BY created_at ASC;",
        (eff_institute, eff_institute),
    )
    return {"success": True, "data": json.loads(json.dumps(rows, default=str))}


@router.post("/admin/offices")
@router.put("/admin/offices/{campus_id}")
async def save_contact_office(
    payload: OfficeLocationPayload,
    campus_id: Optional[str] = None,
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.manage_config")
    eff_institute = _resolve_institute_id(user)
    if not eff_institute:
        raise HTTPException(status_code=400, detail="Institute context required")

    target_id = campus_id or payload.id
    meta = {
        "is_primary": payload.is_primary,
        "phone": payload.phone,
        "email": payload.email,
        "support_hours": payload.support_hours,
        "latitude": payload.latitude,
        "longitude": payload.longitude,
    }
    if target_id:
        rows = await exec_sql(
            """
            UPDATE public.campuses
            SET name = %s, code = %s, address = %s, city = %s, state = %s, country = %s,
                postal_code = %s, status = %s, metadata = COALESCE(metadata, '{}'::jsonb) || %s::jsonb,
                updated_by = %s::UUID, updated_at = NOW()
            WHERE id = %s::UUID AND institute_id = %s::UUID
            RETURNING *;
            """,
            (
                payload.name.strip(), payload.code.strip().upper(), payload.address, payload.city,
                payload.state, payload.country, payload.postal_code, payload.status.upper(),
                json.dumps(meta), str(user["id"]), target_id, eff_institute,
            ),
        )
    else:
        rows = await exec_sql(
            """
            INSERT INTO public.campuses (institute_id, name, code, address, city, state, country, postal_code, status, metadata, created_by, updated_by)
            VALUES (%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s, %s::JSONB, %s::UUID, %s::UUID)
            RETURNING *;
            """,
            (
                eff_institute, payload.name.strip(), payload.code.strip().upper(), payload.address,
                payload.city, payload.state, payload.country, payload.postal_code,
                payload.status.upper(), json.dumps(meta), str(user["id"]), str(user["id"]),
            ),
        )
    if not rows:
        raise HTTPException(status_code=404, detail="Office not found")
    return {"success": True, "data": json.loads(json.dumps(rows[0], default=str))}


@router.delete("/admin/offices/{campus_id}")
async def delete_contact_office(campus_id: str, user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.manage_config")
    eff_institute = _resolve_institute_id(user)
    if not eff_institute:
        raise HTTPException(status_code=400, detail="Institute context required")
    await exec_sql(
        """
        UPDATE public.campuses
        SET deleted_at = NOW(), updated_by = %s::UUID, updated_at = NOW()
        WHERE id = %s::UUID AND institute_id = %s::UUID AND deleted_at IS NULL;
        """,
        (str(user["id"]), campus_id, eff_institute),
    )
    return {"success": True}


@router.get("/admin/templates")
async def list_contact_templates(user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.view")
    eff_institute = _resolve_institute_id(user)
    rows = await exec_sql(
        """
        SELECT * FROM public.communication_templates
        WHERE (%s::UUID IS NULL OR institute_id = %s::UUID)
          AND message_type = 'CONTACT_ENQUIRY'
        ORDER BY created_at ASC;
        """,
        (eff_institute, eff_institute),
    )
    return {"success": True, "data": json.loads(json.dumps(rows, default=str))}


@router.post("/admin/templates")
@router.put("/admin/templates/{template_id}")
async def save_contact_template(
    payload: TemplatePayload,
    template_id: Optional[str] = None,
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.manage_templates")
    eff_institute = _resolve_institute_id(user)
    if not eff_institute:
        raise HTTPException(status_code=400, detail="Institute context required")

    target_id = template_id or payload.id
    if target_id:
        rows = await exec_sql(
            """
            UPDATE public.communication_templates
            SET template_code = %s, template_name = %s, channel = %s, language = %s,
                subject = %s, body = %s, html_body = %s, available_variables = %s::JSONB,
                is_active = %s, updated_at = NOW()
            WHERE id = %s::UUID AND institute_id = %s::UUID
            RETURNING *;
            """,
            (
                payload.template_code.strip().upper(), payload.template_name.strip(), payload.channel.upper(),
                payload.language, payload.subject, payload.body, _sanitize_html(payload.html_body),
                json.dumps(payload.available_variables), payload.is_active, target_id, eff_institute,
            ),
        )
    else:
        rows = await exec_sql(
            """
            INSERT INTO public.communication_templates (
                institute_id, template_code, template_name, message_type, channel, language,
                subject, body, html_body, available_variables, is_active, created_by
            ) VALUES (%s::UUID, %s, %s, 'CONTACT_ENQUIRY', %s, %s, %s, %s, %s, %s::JSONB, %s, %s::UUID)
            ON CONFLICT (institute_id, template_code, channel) DO UPDATE SET
                template_name = EXCLUDED.template_name,
                language = EXCLUDED.language,
                subject = EXCLUDED.subject,
                body = EXCLUDED.body,
                html_body = EXCLUDED.html_body,
                available_variables = EXCLUDED.available_variables,
                is_active = EXCLUDED.is_active,
                updated_at = NOW()
            RETURNING *;
            """,
            (
                eff_institute, payload.template_code.strip().upper(), payload.template_name.strip(),
                payload.channel.upper(), payload.language, payload.subject, payload.body,
                _sanitize_html(payload.html_body), json.dumps(payload.available_variables),
                payload.is_active, str(user["id"]),
            ),
        )
    if not rows:
        raise HTTPException(status_code=404, detail="Template not found")
    return {"success": True, "data": json.loads(json.dumps(rows[0], default=str))}


@router.delete("/admin/templates/{template_id}")
async def delete_contact_template(template_id: str, user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.manage_templates")
    eff_institute = _resolve_institute_id(user)
    await exec_sql(
        "DELETE FROM public.communication_templates WHERE id = %s::UUID AND (%s::UUID IS NULL OR institute_id = %s::UUID) AND message_type = 'CONTACT_ENQUIRY';",
        (template_id, eff_institute, eff_institute),
    )
    return {"success": True}


@router.post("/admin/templates/preview")
async def preview_contact_template(payload: Dict[str, Any], user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.view")
    subj_in = str(payload.get("subject") or "")
    body_in = str(payload.get("body") or "")
    vars_dict = dict(payload.get("variables") or {})
    subj_out, miss_s = _render_placeholders(subj_in, vars_dict)
    body_out, miss_b = _render_placeholders(body_in, vars_dict)
    return {
        "success": True,
        "rendered_subject": subj_out,
        "rendered_body": body_out,
        "missing_placeholders": sorted(set(miss_s + miss_b)),
    }


# ============================================================================
# CONFIGURATION (DRAFT / PUBLISH / REVERT) + SLA + AUTOMATION + SAVED VIEWS
# ============================================================================
@router.get("/admin/config")
async def get_contact_page_config(user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.view")
    eff_institute = _resolve_institute_id(user)
    rows = await exec_sql(
        "SELECT * FROM public.contact_page_configs WHERE (%s::UUID IS NULL OR institute_id = %s::UUID) ORDER BY created_at ASC LIMIT 1;",
        (eff_institute, eff_institute),
    )
    if not rows:
        return {"success": True, "draft_config": {}, "published_config": {}}
    r = rows[0]
    return {
        "success": True,
        "id": str(r["id"]),
        "institute_id": str(r["institute_id"]),
        "draft_config": r["draft_config"] or {},
        "published_config": r["published_config"] or {},
        "published_at": str(r["published_at"]) if r.get("published_at") else None,
        "has_unpublished_changes": (r["draft_config"] != r["published_config"]),
    }


@router.put("/admin/config/draft")
async def save_contact_page_draft(payload: Dict[str, Any], user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.manage_config")
    eff_institute = _resolve_institute_id(user)
    if not eff_institute:
        raise HTTPException(status_code=400, detail="Institute context required")

    rows = await exec_sql(
        """
        INSERT INTO public.contact_page_configs (institute_id, draft_config, updated_by)
        VALUES (%s::UUID, %s::JSONB, %s::UUID)
        ON CONFLICT (institute_id) DO UPDATE SET
            draft_config = EXCLUDED.draft_config,
            updated_by = EXCLUDED.updated_by,
            updated_at = NOW()
        RETURNING draft_config, published_config;
        """,
        (eff_institute, json.dumps(payload), str(user["id"])),
    )
    r = rows[0]
    return {"success": True, "draft_config": r["draft_config"], "has_unpublished_changes": r["draft_config"] != r["published_config"]}


@router.post("/admin/config/publish")
async def publish_contact_page_config(user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.manage_config")
    eff_institute = _resolve_institute_id(user)
    if not eff_institute:
        raise HTTPException(status_code=400, detail="Institute context required")

    rows = await exec_sql(
        """
        UPDATE public.contact_page_configs
        SET published_config = draft_config, published_at = NOW(), published_by = %s::UUID, updated_by = %s::UUID, updated_at = NOW()
        WHERE institute_id = %s::UUID
        RETURNING published_config, published_at;
        """,
        (str(user["id"]), str(user["id"]), eff_institute),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Contact configuration record not found")

    pub = rows[0]["published_config"] or {}
    # Sync core contact info back to existing system_configurations
    await exec_sql(
        """
        UPDATE public.system_configurations
        SET
            contact_email = COALESCE(NULLIF(%s, ''), contact_email),
            contact_phone = COALESCE(NULLIF(%s, ''), contact_phone),
            contact_address = COALESCE(NULLIF(%s, ''), contact_address),
            live_chat_info = COALESCE(NULLIF(%s, ''), live_chat_info),
            updated_at = NOW()
        WHERE institute_id = %s::UUID;
        """,
        (
            pub.get("contact_email"),
            pub.get("contact_phone"),
            pub.get("contact_address"),
            pub.get("live_chat_info"),
            eff_institute,
        ),
    )
    return {"success": True, "published_config": pub, "published_at": str(rows[0]["published_at"])}


@router.post("/admin/config/revert")
async def revert_contact_page_draft(user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.manage_config")
    eff_institute = _resolve_institute_id(user)
    rows = await exec_sql(
        """
        UPDATE public.contact_page_configs
        SET draft_config = published_config, updated_by = %s::UUID, updated_at = NOW()
        WHERE institute_id = %s::UUID
        RETURNING draft_config, published_config;
        """,
        (str(user["id"]), eff_institute),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Config not found")
    return {"success": True, "draft_config": rows[0]["draft_config"]}


@router.get("/admin/sla-policies")
async def list_contact_sla_policies(user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.view")
    eff_institute = _resolve_institute_id(user)
    rows = await exec_sql(
        """
        SELECT sp.*, p.full_name AS escalation_target_name, c.name AS campus_name
        FROM public.contact_sla_policies sp
        LEFT JOIN public.profiles p ON p.id = sp.escalation_target_profile_id
        LEFT JOIN public.campuses c ON c.id = sp.campus_id
        WHERE (%s::UUID IS NULL OR sp.institute_id = %s::UUID)
        ORDER BY sp.is_default DESC, sp.created_at ASC;
        """,
        (eff_institute, eff_institute),
    )
    return {"success": True, "data": json.loads(json.dumps(rows, default=str))}


@router.post("/admin/sla-policies")
@router.put("/admin/sla-policies/{policy_id}")
async def save_contact_sla_policy(
    payload: SlaPolicyPayload,
    policy_id: Optional[str] = None,
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.manage_sla")
    eff_institute = _resolve_institute_id(user)
    if not eff_institute:
        raise HTTPException(status_code=400, detail="Institute context required")
    target_id = policy_id or payload.id

    if target_id:
        rows = await exec_sql(
            """
            UPDATE public.contact_sla_policies
            SET campus_id = %s::UUID, policy_name = %s, category_code = %s, department_code = %s,
                priority = %s, first_response_minutes = %s, resolution_minutes = %s,
                reminder_before_minutes = %s, escalate_after_breach_minutes = %s,
                escalation_target_profile_id = %s::UUID, working_hours_only = %s,
                working_days = %s::JSONB, work_start_time = %s::TIME, work_end_time = %s::TIME,
                timezone = %s, holidays = %s::JSONB, is_active = %s, is_default = %s,
                updated_by = %s::UUID, updated_at = NOW()
            WHERE id = %s::UUID AND institute_id = %s::UUID
            RETURNING *;
            """,
            (
                payload.campus_id or None, payload.policy_name.strip(),
                payload.category_code or None, payload.department_code or None, payload.priority or None,
                payload.first_response_minutes, payload.resolution_minutes, payload.reminder_before_minutes,
                payload.escalate_after_breach_minutes, payload.escalation_target_profile_id or None,
                payload.working_hours_only, json.dumps(payload.working_days),
                payload.work_start_time, payload.work_end_time, payload.timezone,
                json.dumps(payload.holidays), payload.is_active, payload.is_default,
                str(user["id"]), target_id, eff_institute,
            ),
        )
    else:
        rows = await exec_sql(
            """
            INSERT INTO public.contact_sla_policies (
                institute_id, campus_id, policy_name, category_code, department_code, priority,
                first_response_minutes, resolution_minutes, reminder_before_minutes,
                escalate_after_breach_minutes, escalation_target_profile_id,
                working_hours_only, working_days, work_start_time, work_end_time, timezone, holidays,
                is_active, is_default, created_by, updated_by
            ) VALUES (%s::UUID, %s::UUID, %s, %s, %s, %s, %s, %s, %s, %s, %s::UUID, %s, %s::JSONB, %s::TIME, %s::TIME, %s, %s::JSONB, %s, %s, %s::UUID, %s::UUID)
            RETURNING *;
            """,
            (
                eff_institute, payload.campus_id or None, payload.policy_name.strip(),
                payload.category_code or None, payload.department_code or None, payload.priority or None,
                payload.first_response_minutes, payload.resolution_minutes, payload.reminder_before_minutes,
                payload.escalate_after_breach_minutes, payload.escalation_target_profile_id or None,
                payload.working_hours_only, json.dumps(payload.working_days),
                payload.work_start_time, payload.work_end_time, payload.timezone,
                json.dumps(payload.holidays), payload.is_active, payload.is_default,
                str(user["id"]), str(user["id"]),
            ),
        )
    if not rows:
        raise HTTPException(status_code=404, detail="SLA policy not found")
    return {"success": True, "data": json.loads(json.dumps(rows[0], default=str))}


@router.delete("/admin/sla-policies/{policy_id}")
async def delete_contact_sla_policy(policy_id: str, user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.manage_sla")
    eff_institute = _resolve_institute_id(user)
    await exec_sql(
        "DELETE FROM public.contact_sla_policies WHERE id = %s::UUID AND (%s::UUID IS NULL OR institute_id = %s::UUID);",
        (policy_id, eff_institute, eff_institute),
    )
    return {"success": True}


@router.post("/admin/sla/evaluate")
async def trigger_sla_evaluation(user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.manage_sla")
    res = await evaluate_contact_sla_once()
    return {"success": True, "evaluation": res}


@router.get("/admin/automation-rules")
async def list_contact_automation_rules(user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.view")
    eff_institute = _resolve_institute_id(user)
    rows = await exec_sql(
        "SELECT * FROM public.contact_automation_rules WHERE (%s::UUID IS NULL OR institute_id = %s::UUID) ORDER BY execution_order ASC, created_at ASC;",
        (eff_institute, eff_institute),
    )
    return {"success": True, "data": json.loads(json.dumps(rows, default=str))}


@router.post("/admin/automation-rules")
@router.put("/admin/automation-rules/{rule_id}")
async def save_contact_automation_rule(
    payload: AutomationRulePayload,
    rule_id: Optional[str] = None,
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.manage_config")
    eff_institute = _resolve_institute_id(user)
    if not eff_institute:
        raise HTTPException(status_code=400, detail="Institute context required")
    target_id = rule_id or payload.id
    if target_id:
        rows = await exec_sql(
            """
            UPDATE public.contact_automation_rules
            SET rule_name = %s, description = %s, trigger_event = %s, condition_json = %s::JSONB,
                action_json = %s::JSONB, execution_order = %s, is_active = %s, updated_by = %s::UUID, updated_at = NOW()
            WHERE id = %s::UUID AND institute_id = %s::UUID
            RETURNING *;
            """,
            (
                payload.rule_name.strip(), payload.description, payload.trigger_event,
                json.dumps(payload.condition_json), json.dumps(payload.action_json),
                payload.execution_order, payload.is_active, str(user["id"]), target_id, eff_institute,
            ),
        )
    else:
        rows = await exec_sql(
            """
            INSERT INTO public.contact_automation_rules (
                institute_id, rule_name, description, trigger_event, condition_json, action_json, execution_order, is_active, created_by, updated_by
            ) VALUES (%s::UUID, %s, %s, %s, %s::JSONB, %s::JSONB, %s, %s, %s::UUID, %s::UUID)
            RETURNING *;
            """,
            (
                eff_institute, payload.rule_name.strip(), payload.description, payload.trigger_event,
                json.dumps(payload.condition_json), json.dumps(payload.action_json),
                payload.execution_order, payload.is_active, str(user["id"]), str(user["id"]),
            ),
        )
    if not rows:
        raise HTTPException(status_code=404, detail="Automation rule not found")
    return {"success": True, "data": json.loads(json.dumps(rows[0], default=str))}


@router.delete("/admin/automation-rules/{rule_id}")
async def delete_contact_automation_rule(rule_id: str, user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.manage_config")
    eff_institute = _resolve_institute_id(user)
    await exec_sql(
        "DELETE FROM public.contact_automation_rules WHERE id = %s::UUID AND (%s::UUID IS NULL OR institute_id = %s::UUID);",
        (rule_id, eff_institute, eff_institute),
    )
    return {"success": True}


@router.get("/admin/saved-views")
async def list_contact_saved_views(user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.view")
    eff_institute = _resolve_institute_id(user)
    rows = await exec_sql(
        """
        SELECT * FROM public.contact_saved_views
        WHERE (%s::UUID IS NULL OR institute_id = %s::UUID)
          AND (is_shared = TRUE OR owner_profile_id = %s::UUID)
        ORDER BY created_at DESC;
        """,
        (eff_institute, eff_institute, str(user["id"])),
    )
    return {"success": True, "data": json.loads(json.dumps(rows, default=str))}


@router.post("/admin/saved-views")
async def create_contact_saved_view(payload: SavedViewPayload, user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.view")
    eff_institute = _resolve_institute_id(user)
    if not eff_institute:
        raise HTTPException(status_code=400, detail="Institute context required")
    rows = await exec_sql(
        """
        INSERT INTO public.contact_saved_views (institute_id, owner_profile_id, view_name, is_shared, filters_json, columns_json)
        VALUES (%s::UUID, %s::UUID, %s, %s, %s::JSONB, %s::JSONB)
        RETURNING *;
        """,
        (eff_institute, str(user["id"]), payload.view_name.strip(), payload.is_shared, json.dumps(payload.filters_json), json.dumps(payload.columns_json)),
    )
    return {"success": True, "data": json.loads(json.dumps(rows[0], default=str))}


@router.delete("/admin/saved-views/{view_id}")
async def delete_contact_saved_view(view_id: str, user=Depends(get_current_user)):
    _check_contact_permission(user, "contact_queries.view")
    await exec_sql(
        "DELETE FROM public.contact_saved_views WHERE id = %s::UUID AND owner_profile_id = %s::UUID;",
        (view_id, str(user["id"])),
    )
    return {"success": True}


# ============================================================================
# REPORTS, AUDIT LOGS & EXPORT (CSV / XLSX / JSON)
# ============================================================================
@router.get("/admin/reports")
async def get_contact_reports(
    date_from: Optional[str] = Query(None),
    date_to: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.view_reports")
    eff_institute = _resolve_institute_id(user)
    rows = await exec_sql(
        "SELECT public.fn_contact_admin_get_reports(%s::UUID, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ) AS res;",
        (eff_institute, date_from, date_to),
    )
    return rows[0]["res"] if rows else {"success": True}


@router.get("/admin/audit-logs")
async def get_contact_audit_logs(
    limit: int = Query(50, ge=1, le=200),
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.view_audit")
    eff_institute = _resolve_institute_id(user)
    rows = await exec_sql(
        """
        SELECT a.id, a.event_type, a.resource_type AS table_name, a.resource AS endpoint, a.action AS method, a.status,
               a.ip_address, a.created_at, p.full_name AS actor_name, p.email AS actor_email
        FROM public.audit_logs a
        LEFT JOIN public.profiles p ON p.id = a.user_id
        WHERE (%s::UUID IS NULL OR a.institute_id = %s::UUID)
          AND (a.resource ILIKE '%%/contact%%' OR a.resource_type ILIKE 'contact_%%' OR LOWER(COALESCE(a.module, '')) LIKE '%%contact%%')
        ORDER BY a.created_at DESC
        LIMIT %s;
        """,
        (eff_institute, eff_institute, limit),
    )
    return {"success": True, "data": json.loads(json.dumps(rows, default=str))}


@router.get("/admin/export")
async def export_contact_queries(
    format: str = Query("csv"),
    tab: Optional[str] = Query("ALL"),
    status: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    category_code: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    _check_contact_permission(user, "contact_queries.export")
    eff_institute = _resolve_institute_id(user)
    filters = {
        "tab": tab,
        "status": status,
        "priority": priority,
        "category_code": category_code,
        "search": search,
        "page": 1,
        "page_size": 100,
    }
    rows = await exec_sql(
        "SELECT public.fn_contact_admin_get_inbox(%s::UUID, %s::UUID, %s, %s::JSONB) AS res;",
        (eff_institute, str(user["id"]), user.get("role") or "", json.dumps(filters)),
    )
    items = (rows[0]["res"] or {}).get("data", []) if rows else []

    fmt = format.lower().strip()
    cols = [
        ("reference_number", "Reference"),
        ("full_name", "Sender Name"),
        ("email", "Email"),
        ("mobile_number", "Mobile"),
        ("category_label", "Category"),
        ("department_label", "Department"),
        ("subject", "Subject"),
        ("priority", "Priority"),
        ("status", "Status"),
        ("assignee_display", "Assigned To"),
        ("sla_status", "SLA Status"),
        ("source_channel", "Channel"),
        ("created_at", "Received At"),
    ]

    if fmt == "json":
        buf = io.BytesIO(json.dumps(items, indent=2, default=str).encode("utf-8"))
        return StreamingResponse(
            buf,
            media_type="application/json",
            headers={"Content-Disposition": "attachment; filename=contact_enquiries.json"},
        )

    if fmt in ("xlsx", "excel"):
        import openpyxl
        wb = openpyxl.Workbook()
        ws = wb.active
        ws.title = "Contact Enquiries"
        ws.append([h for _, h in cols])
        for it in items:
            ws.append([str(it.get(k) or "") for k, _ in cols])
        out = io.BytesIO()
        wb.save(out)
        out.seek(0)
        return StreamingResponse(
            out,
            media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            headers={"Content-Disposition": "attachment; filename=contact_enquiries.xlsx"},
        )

    sio = io.StringIO()
    writer = csv.writer(sio)
    writer.writerow([h for _, h in cols])
    for it in items:
        writer.writerow([str(it.get(k) or "") for k, _ in cols])
    out = io.BytesIO(sio.getvalue().encode("utf-8-sig"))
    return StreamingResponse(
        out,
        media_type="text/csv",
        headers={"Content-Disposition": "attachment; filename=contact_enquiries.csv"},
    )

