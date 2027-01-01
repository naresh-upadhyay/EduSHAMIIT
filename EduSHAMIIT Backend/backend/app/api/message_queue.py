"""
Enterprise Message Queue & Communication Delivery Management API
================================================================
All queries, mutations, rate-limit checks, scheduling, and analytics execute via
PostgreSQL Stored Procedures / Functions. Mounted at:
  - /api/announcements/message-queue
  - /api/v1/announcements/message-queue
"""

import asyncio
import csv
import io
import json
import logging
import smtplib
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

import psycopg2
from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, WebSocket, WebSocketDisconnect
from psycopg2.extras import RealDictCursor
from pydantic import BaseModel, Field

from app.config import settings
from app.middleware.auth import get_current_user, get_current_user_optional, require_institute_id, require_module_rbac
from app.services.message_queue_worker import notify_worker_wakeup, process_queue_batch_once

logger = logging.getLogger(__name__)
router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("notices.screen.main.tab.message_queue.view", "notices.screen.main.view"),
        create_keys=("notices.screen.main.create", "notices.feature.send_mq"),
        update_keys=("notices.screen.main.update", "notices.feature.manage_mq_config"),
        delete_keys=("notices.screen.main.delete", "notices.feature.send_mq"),
        block_non_staff_writes=True,
    ))])
# ============================================================================
# INSTITUTION-SCOPED WEBSOCKET MANAGER
# ============================================================================
class MessageQueueWsManager:
    def __init__(self):
        self.active_connections: Dict[str, List[WebSocket]] = {}

    async def connect(self, websocket: WebSocket, institute_id: str):
        await websocket.accept()
        self.active_connections.setdefault(institute_id, []).append(websocket)

    def disconnect(self, websocket: WebSocket, institute_id: str):
        conns = self.active_connections.get(institute_id)
        if not conns:
            return
        if websocket in conns:
            conns.remove(websocket)
        if not conns:
            self.active_connections.pop(institute_id, None)

    async def broadcast(self, institute_id: str, message: dict):
        conns = list(self.active_connections.get(str(institute_id), []))
        for conn in conns:
            try:
                await conn.send_json(message)
            except Exception:
                self.disconnect(conn, str(institute_id))


mq_ws_manager = MessageQueueWsManager()


# ============================================================================
# HELPERS & RBAC
# ============================================================================
async def exec_sql(sql: str, params: tuple = (), fetch: bool = True):
    """Execute SQL asynchronously using the shared db_pool."""
    from app.services.db_pool import exec_sql as _pooled_exec_sql
    return await _pooled_exec_sql(sql, params, fetch=fetch)


def _check_mq_permission(user: dict, permission: str):
    from app.services.rbac_service import has_permission

    if user.get("is_system_root") or has_permission(user, permission):
        return
    raise HTTPException(status_code=403, detail=f"Missing required permission: {permission}")


async def _record_mq_audit(
    institute_id: str,
    user: dict,
    action: str,
    target_name: str,
    details: str,
    prev_state: Optional[dict] = None,
    new_state: Optional[dict] = None,
):
    try:
        await exec_sql(
            """
            INSERT INTO public.audit_logs (
                institute_id, user_id, user_email, user_name, user_role,
                event_type, module, action, resource, resource_type, status, changes, created_at
            ) VALUES (
                %s::UUID, %s::UUID, %s, %s, %s,
                'MESSAGE_QUEUE', 'Announcements.MessageQueue', %s, %s, 'message_queue', 'success', %s::JSONB, NOW()
            )
            """,
            (
                institute_id,
                user.get("id"),
                user.get("email"),
                user.get("full_name"),
                user.get("role"),
                action,
                target_name,
                json.dumps({"details": details, "previous": prev_state, "new": new_state}),
            ),
            fetch=False,
        )
    except Exception:
        pass


# ============================================================================
# PYDANTIC SCHEMAS
# ============================================================================
class EnqueueMessageRequest(BaseModel):
    channel: str = "EMAIL"
    message_type: str = "GENERAL_BROADCAST"
    message_title: str = Field(..., min_length=1, max_length=300)
    email_subject: Optional[str] = None
    message_body: str = Field(..., min_length=1)
    html_body: Optional[str] = None
    template_id: Optional[str] = None
    campus_id: Optional[str] = None
    audience_type: Optional[str] = None
    audience_summary: Optional[str] = None
    target_user_ids: Optional[List[str]] = None
    target_class: Optional[str] = None
    target_section: Optional[str] = None
    target_department: Optional[str] = None
    recipients: Optional[List[Dict[str, Any]]] = None
    dynamic_variables: Optional[Dict[str, Any]] = None
    attachments: Optional[List[Dict[str, Any]]] = None
    deep_link: Optional[str] = None
    metadata: Optional[Dict[str, Any]] = None
    schedule_mode: str = "INSTANT"  # INSTANT, SCHEDULED, RECURRING
    scheduled_at: Optional[str] = None
    frequency: str = "ONE_TIME"
    priority: str = "NORMAL"
    status: Optional[str] = None  # DRAFT, AWAITING_APPROVAL
    idempotency_prefix: Optional[str] = None
    sender_identity: Optional[str] = None
    source_module: str = "ANNOUNCEMENTS"
    source_entity_id: Optional[str] = None


class UpdateMessageRequest(BaseModel):
    message_title: Optional[str] = None
    email_subject: Optional[str] = None
    message_body: Optional[str] = None
    html_body: Optional[str] = None
    priority: Optional[str] = None
    scheduled_at: Optional[str] = None


class ScheduleMessageRequest(BaseModel):
    scheduled_at: str
    priority: Optional[str] = None


class BulkActionRequest(BaseModel):
    queue_ids: List[str] = Field(..., min_length=1)
    action: str
    params: Optional[Dict[str, Any]] = None


class DeliveryRuleSaveRequest(BaseModel):
    message_type: str = "DEFAULT"
    channel: str = "ALL"
    delivery_mode: str = "INSTANT"
    scheduled_time: Optional[str] = None
    frequency: str = "ONE_TIME"
    send_rate: int = Field(100, ge=1)
    rate_interval: str = "MINUTE"
    max_concurrent_workers: int = Field(2, ge=1, le=20)
    daily_quota: int = Field(5000, ge=1)
    monthly_quota: int = Field(100000, ge=1)
    daily_budget: float = Field(1000.0, ge=0)
    monthly_budget: float = Field(25000.0, ge=0)
    budget_policy: str = "PAUSE"
    institution_timezone: str = "Asia/Kolkata"
    enable_queue_processing: bool = True
    enable_priority_queue: bool = True
    enable_quiet_hours: bool = False
    quiet_hours_start: str = "21:00"
    quiet_hours_end: str = "07:00"
    enable_auto_retry: bool = True
    max_retries: int = Field(3, ge=0, le=20)
    retry_delay_seconds: int = Field(60, ge=5)
    default_priority: str = "NORMAL"
    sender_override: Optional[str] = None
    is_active: bool = True


class ChannelConfigSaveRequest(BaseModel):
    channel: str
    provider_code: Optional[str] = None
    provider_name: Optional[str] = None
    is_enabled: Optional[bool] = None
    sender_email: Optional[str] = None
    sender_name: Optional[str] = None
    reply_to_email: Optional[str] = None
    smtp_host: Optional[str] = None
    smtp_port: Optional[int] = None
    smtp_encryption: Optional[str] = None
    smtp_user: Optional[str] = None
    smtp_password: Optional[str] = None
    sms_sender_number: Optional[str] = None
    sms_gateway_device_id: Optional[str] = None
    sms_gateway_subscription_id: Optional[int] = None
    whatsapp_sender_number: Optional[str] = None
    rate_limit_count: Optional[int] = None
    rate_limit_interval: Optional[str] = None
    daily_quota: Optional[int] = None
    monthly_quota: Optional[int] = None
    daily_budget: Optional[float] = None
    monthly_budget: Optional[float] = None
    cost_per_unit: Optional[float] = None


class ConfigurationPutRequest(BaseModel):
    rule: Optional[DeliveryRuleSaveRequest] = None
    channel_config: Optional[ChannelConfigSaveRequest] = None


class RecurringScheduleRequest(BaseModel):
    id: Optional[str] = None
    campus_id: Optional[str] = None
    message_type: str = "GENERAL_BROADCAST"
    channel: str = "EMAIL"
    title: str
    email_subject: Optional[str] = None
    message_body: str
    html_body: Optional[str] = None
    audience_filter: Dict[str, Any] = Field(default_factory=dict)
    dynamic_variables: Dict[str, Any] = Field(default_factory=dict)
    frequency: str = "WEEKLY"
    interval_value: int = Field(1, ge=1)
    weekdays: Optional[List[int]] = None
    day_of_month: Optional[int] = None
    timezone: str = "Asia/Kolkata"
    start_at: Optional[str] = None
    end_at: Optional[str] = None
    max_occurrences: Optional[int] = None
    send_rate: int = Field(100, ge=1)
    rate_interval: str = "MINUTE"
    priority: str = "NORMAL"


class ChannelTestRequest(BaseModel):
    recipient: Optional[str] = None
    subject: Optional[str] = "EduSHAMIIT Message Queue Test"
    message_body: Optional[str] = "Test message from EduSHAMIIT Message Queue."
    send_real_message: bool = False


class ExportRequest(BaseModel):
    channel: Optional[str] = None
    status: str = "ALL"
    search: Optional[str] = None
    from_date: Optional[str] = None
    to_date: Optional[str] = None
    format: str = "csv"


class RecipientPreviewRequest(BaseModel):
    audience_type: str = "STUDENT"
    channel: str = "EMAIL"
    target_user_ids: Optional[List[str]] = None
    target_class: Optional[str] = None
    target_section: Optional[str] = None
    target_department: Optional[str] = None
    campus_id: Optional[str] = None
    search: Optional[str] = None
    limit: int = 200


# ============================================================================
# METADATA & LOOKUPS (100% DB-DRIVEN, ZERO HARDCODING)
# ============================================================================
@router.get("/metadata")
async def get_message_queue_metadata(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.view")
    lookup_codes = [
        "COMM_CHANNEL",
        "COMM_MESSAGE_STATUS",
        "COMM_PRIORITY",
        "COMM_DELIVERY_MODE",
        "COMM_FREQUENCY",
        "COMM_RATE_INTERVAL",
        "COMM_AUDIENCE_TYPE",
        "COMM_MESSAGE_TYPE",
        "COMM_EMAIL_PROVIDER",
        "COMM_SMS_PROVIDER",
        "COMM_SMTP_ENCRYPTION",
        "COMM_FAILURE_CATEGORY",
        "DEPARTMENT",
    ]
    lookups: Dict[str, Any] = {}
    for code in lookup_codes:
        rows = await exec_sql("SELECT public.fn_get_lookup_by_code(%s::UUID, %s, FALSE) AS res;", (institute_id, code))
        res = rows[0]["res"] if rows and rows[0].get("res") else {}
        lookups[code] = res.get("values") or []

    campuses = await exec_sql(
        "SELECT id::TEXT, name, code FROM public.campuses WHERE institute_id = %s::UUID AND deleted_at IS NULL ORDER BY name ASC;",
        (institute_id,),
    )
    classes = await exec_sql(
        "SELECT id::TEXT, name, code FROM public.academic_classes WHERE institute_id = %s::UUID AND deleted_at IS NULL AND UPPER(status)='ACTIVE' ORDER BY display_order ASC, name ASC;",
        (institute_id,),
    )
    sections = await exec_sql(
        "SELECT s.id::TEXT, s.name, s.class_id::TEXT, c.name AS class_name FROM public.academic_sections s LEFT JOIN public.academic_classes c ON c.id = s.class_id WHERE s.institute_id = %s::UUID AND s.deleted_at IS NULL ORDER BY s.name ASC;",
        (institute_id,),
    )
    templates = await exec_sql(
        "SELECT id::TEXT, template_code, template_name, message_type, channel, language, subject, body, html_body, available_variables FROM public.communication_templates WHERE institute_id = %s::UUID AND is_active = TRUE ORDER BY template_name ASC;",
        (institute_id,),
    )
    sims = await exec_sql(
        """
        SELECT s.device_id, d.device_name, d.is_online, d.last_heartbeat_at,
               s.subscription_id, s.sim_slot_index, s.carrier_name, s.phone_number,
               s.sim_state, s.is_active, s.usage_mode, s.signal_label
        FROM public.sms_gateway_sims s
        JOIN public.sms_gateway_devices d ON d.device_id = s.device_id
        WHERE s.institute_id = %s::UUID
        ORDER BY d.is_online DESC, s.sim_slot_index ASC;
        """,
        (institute_id,),
    )
    try:
        from app.services.master_hub_client import fetch_master_sms_sims
        hub_sims = await fetch_master_sms_sims(institute_id)
        if hub_sims:
            seen_keys = {(str(s.get("device_id") or ""), str(s.get("subscription_id") or "")) for s in sims}
            merged = list(hub_sims)
            for s in sims:
                k = (str(s.get("device_id") or ""), str(s.get("subscription_id") or ""))
                if not any((str(h.get("device_id") or ""), str(h.get("subscription_id") or "")) == k for h in hub_sims):
                    merged.append(s)
            sims = merged
    except Exception:
        pass

    return {
        "success": True,
        "lookups": lookups,
        "campuses": campuses,
        "classes": classes,
        "sections": sections,
        "templates": templates,
        "sms_gateway_sims": sims,
        "dynamic_variables": [
            "{{student_name}}", "{{admission_number}}", "{{parent_name}}",
            "{{class_name}}", "{{section_name}}", "{{institution_name}}",
            "{{campus_name}}", "{{teacher_name}}", "{{academic_year}}",
            "{{exam_name}}", "{{result_link}}", "{{fee_amount}}", "{{due_date}}",
        ],
    }


@router.post("/recipients/preview")
async def preview_recipients(
    req: RecipientPreviewRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.view")
    rows = await exec_sql(
        """
        SELECT public.fn_mq_resolve_recipients(
            %s::UUID, %s, %s, %s::UUID[], %s, %s, %s, %s::UUID, %s, %s::INT
        ) AS res;
        """,
        (
            institute_id,
            req.audience_type,
            req.channel,
            req.target_user_ids or None,
            req.target_class,
            req.target_section,
            req.target_department,
            req.campus_id,
            req.search,
            req.limit,
        ),
    )
    return rows[0]["res"] if rows and rows[0].get("res") else {"success": True, "total_count": 0, "recipients": []}


# ============================================================================
# DASHBOARD, CHANNEL STATS, LISTING & DETAILS
# ============================================================================
@router.get("/dashboard")
async def get_message_queue_dashboard(
    channel: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.view")
    rows = await exec_sql("SELECT public.fn_mq_get_dashboard(%s::UUID, %s) AS res;", (institute_id, channel))
    return rows[0]["res"] if rows else {"success": True, "kpis": {}, "channels": []}


@router.get("/channel-stats")
async def get_channel_stats(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.view")
    rows = await exec_sql("SELECT public.fn_mq_get_dashboard(%s::UUID, NULL) AS res;", (institute_id,))
    res = rows[0]["res"] if rows else {}
    return {"success": True, "channels": res.get("channels", [])}


@router.get("")
@router.get("/")
async def list_message_queue(
    channel: Optional[str] = Query(None),
    status: str = Query("PENDING_QUEUE"),
    recipient_type: Optional[str] = Query(None),
    message_type: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    schedule_mode: Optional[str] = Query(None),
    frequency: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    class_name: Optional[str] = Query(None),
    section_name: Optional[str] = Query(None),
    department: Optional[str] = Query(None),
    created_by: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    from_date: Optional[str] = Query(None),
    to_date: Optional[str] = Query(None),
    sort_by: str = Query("created_at"),
    sort_order: str = Query("DESC"),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=200),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.view")
    rows = await exec_sql(
        """
        SELECT public.fn_mq_list_messages(
            %s::UUID, %s, %s, %s, %s, %s, %s, %s,
            %s::UUID, %s, %s, %s, %s::UUID, %s,
            %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s, %s, %s::INT, %s::INT
        ) AS res;
        """,
        (
            institute_id, channel, status, recipient_type, message_type, priority, schedule_mode, frequency,
            campus_id or None, class_name, section_name, department, created_by or None, search,
            from_date or None, to_date or None, sort_by, sort_order, page, page_size,
        ),
    )
    return rows[0]["res"] if rows else {"success": True, "items": [], "total_items": 0}


# ============================================================================
# CONFIGURATION, CHANNEL TESTING, SCHEDULES & ANALYTICS (before /{queue_id})
# ============================================================================
@router.get("/configuration")
async def get_queue_configuration(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.view")
    rows = await exec_sql("SELECT public.fn_mq_get_configuration(%s::UUID) AS res;", (institute_id,))
    return rows[0]["res"] if rows else {"success": True, "rules": [], "channels": []}


@router.put("/configuration")
async def update_queue_configuration(
    req: ConfigurationPutRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.manage_config")
    out: Dict[str, Any] = {"success": True}
    if req.rule is not None:
        _check_mq_permission(user, "message_queue.manage_rate_limits")
        rows = await exec_sql(
            "SELECT public.fn_mq_save_delivery_rule(%s::UUID, %s::UUID, %s::JSONB) AS res;",
            (institute_id, user.get("id"), json.dumps(req.rule.model_dump())),
        )
        out["rule"] = rows[0]["res"].get("rule") if rows else None
    if req.channel_config is not None:
        rows = await exec_sql(
            "SELECT public.fn_mq_save_channel_config(%s::UUID, %s::UUID, %s::JSONB) AS res;",
            (institute_id, user.get("id"), json.dumps(req.channel_config.model_dump(exclude_none=True))),
        )
        out["channel"] = rows[0]["res"] if rows else None

    await _record_mq_audit(
        institute_id, user, "UPDATE_CONFIGURATION",
        req.rule.message_type if req.rule else (req.channel_config.channel if req.channel_config else "CONFIG"),
        "Updated Message Queue configuration",
    )
    notify_worker_wakeup()
    return out


@router.post("/channels/{channel}/test")
async def test_channel_connection(
    channel: str,
    req: ChannelTestRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.manage_config")
    ch = channel.upper().strip()
    cfg_rows = await exec_sql("SELECT public.fn_mq_resolve_channel_config(%s::UUID, %s) AS res;", (institute_id, ch))
    cfg = cfg_rows[0]["res"] if cfg_rows else {}

    ok = False
    msg = ""
    if ch == "EMAIL":
        host = cfg.get("smtp_host") or settings.SMTP_HOST
        port = int(cfg.get("smtp_port") or settings.SMTP_PORT or 587)
        user_s = cfg.get("smtp_user") or settings.SMTP_USER
        pass_rows = await exec_sql(
            "SELECT smtp_password_enc FROM public.communication_channel_configs WHERE channel='EMAIL' AND (institute_id=%s::UUID OR institute_id IS NULL) ORDER BY (institute_id IS NOT NULL) DESC LIMIT 1;",
            (institute_id,),
        )
        pwd = (pass_rows[0]["smtp_password_enc"] if pass_rows and pass_rows[0].get("smtp_password_enc") else None) or settings.SMTP_PASSWORD
        if not host or not user_s or not pwd:
            ok = False
            msg = "SMTP host, username, or password is missing."
        else:
            def _test_smtp():
                with smtplib.SMTP(host, port, timeout=10) as s:
                    s.ehlo()
                    if (cfg.get("smtp_encryption") or "STARTTLS") == "STARTTLS":
                        s.starttls()
                        s.ehlo()
                    s.login(user_s, pwd)
            try:
                await asyncio.to_thread(_test_smtp)
                ok = True
                msg = f"SMTP connection verified ({host}:{port} as {user_s})."
            except Exception as e:
                ok = False
                msg = f"SMTP test failed: {e}"
    elif ch == "SMS":
        sender = cfg.get("sender_identity")
        if not sender:
            ok = False
            msg = "No SMS sender mobile number configured in System Configuration."
        else:
            v_rows = await exec_sql("SELECT public.fn_mq_verify_sms_gateway_sender(%s::UUID, %s) AS res;", (institute_id, sender))
            vres = v_rows[0]["res"] if v_rows else {}
            ok = bool(vres.get("connected"))
            msg = vres.get("message") or "SIM check completed."
    elif ch == "IN_APP":
        ok = True
        msg = "EduSHAMIIT In-App Notification Engine is online."
    else:
        ok = bool(cfg.get("is_configured"))
        msg = "Provider configured and ready." if ok else f"{ch} provider credentials are not configured."

    await exec_sql(
        """
        UPDATE public.communication_channel_configs
        SET last_tested_at = NOW(),
            last_test_status = %s,
            last_test_message = %s,
            connection_status = %s,
            is_configured = CASE WHEN %s THEN TRUE ELSE is_configured END,
            updated_at = NOW()
        WHERE institute_id = %s::UUID AND channel = %s
        """,
        ("PASSED" if ok else "FAILED", msg, "CONNECTED" if ok else "DISCONNECTED", ok, institute_id, ch),
        fetch=False,
    )

    queued_test = None
    if ok and req.send_real_message and req.recipient:
        enq_rows = await exec_sql(
            "SELECT public.fn_mq_enqueue_messages(%s::UUID, %s::UUID, %s::JSONB) AS res;",
            (
                institute_id,
                user.get("id"),
                json.dumps({
                    "channel": ch,
                    "message_type": "DEFAULT",
                    "message_title": req.subject or f"Test {ch} Message",
                    "email_subject": req.subject or f"Test {ch} Message",
                    "message_body": req.message_body or f"Test {ch} delivery from EduSHAMIIT Message Queue.",
                    "priority": "HIGH",
                    "schedule_mode": "INSTANT",
                    "source_module": "CHANNEL_TEST",
                    "recipients": [{
                        "full_name": "Test Recipient",
                        "recipient_type": "USER",
                        "recipient_contact": req.recipient,
                    }],
                }),
            ),
        )
        queued_test = enq_rows[0]["res"] if enq_rows else None
        notify_worker_wakeup()

    return {"success": ok, "channel": ch, "message": msg, "queued_test": queued_test}


@router.get("/schedules")
async def list_recurring_schedules(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.view")
    rows = await exec_sql(
        "SELECT * FROM public.communication_schedules WHERE institute_id = %s::UUID ORDER BY created_at DESC;",
        (institute_id,),
    )
    return {"success": True, "schedules": rows}


@router.post("/schedules")
async def create_recurring_schedule(
    req: RecurringScheduleRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.manage_schedules")
    rows = await exec_sql(
        "SELECT public.fn_mq_upsert_schedule(%s::UUID, %s::UUID, %s::JSONB) AS res;",
        (institute_id, user.get("id"), json.dumps(req.model_dump())),
    )
    return rows[0]["res"] if rows else {"success": True}


@router.patch("/schedules/{schedule_id}")
async def update_recurring_schedule(
    schedule_id: str,
    req: RecurringScheduleRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.manage_schedules")
    payload = req.model_dump()
    payload["id"] = schedule_id
    rows = await exec_sql(
        "SELECT public.fn_mq_upsert_schedule(%s::UUID, %s::UUID, %s::JSONB) AS res;",
        (institute_id, user.get("id"), json.dumps(payload)),
    )
    return rows[0]["res"] if rows else {"success": True}


@router.post("/schedules/{schedule_id}/pause")
async def pause_recurring_schedule(
    schedule_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.manage_schedules")
    rows = await exec_sql(
        "UPDATE public.communication_schedules SET status = 'PAUSED', updated_at = NOW() WHERE id = %s::UUID AND institute_id = %s::UUID RETURNING *;",
        (schedule_id, institute_id),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Schedule not found")
    return {"success": True, "schedule": rows[0]}


@router.post("/schedules/{schedule_id}/resume")
async def resume_recurring_schedule(
    schedule_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.manage_schedules")
    rows = await exec_sql(
        "UPDATE public.communication_schedules SET status = 'ACTIVE', next_run_at = GREATEST(COALESCE(next_run_at, NOW()), NOW()), updated_at = NOW() WHERE id = %s::UUID AND institute_id = %s::UUID RETURNING *;",
        (schedule_id, institute_id),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Schedule not found")
    return {"success": True, "schedule": rows[0]}


@router.get("/analytics")
async def get_message_queue_analytics(
    days: int = Query(30, ge=1, le=365),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.view_reports")
    rows = await exec_sql("SELECT public.fn_mq_get_analytics(%s::UUID, %s::INT) AS res;", (institute_id, days))
    return rows[0]["res"] if rows else {"success": True}


@router.post("/export")
async def export_message_queue(
    req: ExportRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.export")
    rows = await exec_sql(
        """
        SELECT public.fn_mq_list_messages(
            %s::UUID, %s, %s, NULL, NULL, NULL, NULL, NULL,
            NULL, NULL, NULL, NULL, NULL, %s,
            %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, 'created_at', 'DESC', 1, 200
        ) AS res;
        """,
        (institute_id, req.channel, req.status, req.search, req.from_date or None, req.to_date or None),
    )
    items = (rows[0]["res"].get("items") if rows and rows[0].get("res") else []) or []

    await _record_mq_audit(institute_id, user, "EXPORT_MESSAGES", f"Exported {len(items)} rows", f"Format={req.format}")

    if req.format.lower() == "json":
        return {"success": True, "count": len(items), "items": items}

    buf = io.StringIO()
    writer = csv.writer(buf)
    writer.writerow([
        "Queue ID", "Channel", "Message Type", "Title", "Body", "Recipient", "Type",
        "Contact", "Scheduled At", "Frequency", "Priority", "Status", "Attempts", "Failure Reason"
    ])
    for it in items:
        writer.writerow([
            it.get("queue_code"), it.get("channel"), it.get("message_type"), it.get("message_title"),
            it.get("message_body"), it.get("recipient_name"), it.get("recipient_type"),
            it.get("recipient_contact"), it.get("scheduled_at"), it.get("frequency"),
            it.get("priority"), it.get("status"), it.get("attempt_count"), it.get("failure_reason") or "",
        ])
    return Response(
        content=buf.getvalue(),
        media_type="text/csv",
        headers={"Content-Disposition": f"attachment; filename=message_queue_{datetime.now().strftime('%Y%m%d_%H%M%S')}.csv"},
    )


@router.post("/process-now")
async def trigger_worker_cycle(
    batch_size: int = Query(25, ge=1, le=100),
    user=Depends(get_current_user),
):
    _check_mq_permission(user, "message_queue.send")
    res = await process_queue_batch_once(worker_id=f"manual-{user.get('id', 'admin')[:8]}", batch_size=batch_size)
    return {"success": True, **res}


# ============================================================================
# MESSAGE CREATION, BULK OPERATIONS, DETAILS & LIFECYCLE ACTIONS
# ============================================================================
@router.post("")
@router.post("/")
async def enqueue_messages(
    req: EnqueueMessageRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.create")
    rows = await exec_sql(
        "SELECT public.fn_mq_enqueue_messages(%s::UUID, %s::UUID, %s::JSONB) AS res;",
        (institute_id, user.get("id"), json.dumps(req.model_dump(exclude_none=True))),
    )
    res = rows[0]["res"] if rows else {"success": False, "error": "Enqueue failed"}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Failed to enqueue message")

    await _record_mq_audit(
        institute_id, user, "ENQUEUE_MESSAGES", req.message_title,
        f"Channel={req.channel}, Queued={res.get('queued_count')}, Suppressed={res.get('suppressed_count')}",
    )
    notify_worker_wakeup()
    await mq_ws_manager.broadcast(institute_id, {"type": "QUEUE_UPDATED", "batch_code": res.get("batch_code")})
    return res


@router.post("/bulk-actions")
async def bulk_queue_actions(
    req: BulkActionRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    act = req.action.lower().strip()
    if act in ("send_now", "retry"):
        _check_mq_permission(user, "message_queue.send")
    elif act == "schedule":
        _check_mq_permission(user, "message_queue.schedule")
    elif act == "cancel":
        _check_mq_permission(user, "message_queue.cancel")
    else:
        _check_mq_permission(user, "message_queue.edit")

    rows = await exec_sql(
        "SELECT public.fn_mq_bulk_action(%s::UUID, %s::UUID, %s::UUID[], %s, %s::JSONB) AS res;",
        (institute_id, user.get("id"), req.queue_ids, act, json.dumps(req.params or {})),
    )
    res = rows[0]["res"] if rows else {"success": False}
    await _record_mq_audit(
        institute_id, user, f"BULK_{act.upper()}", f"{len(req.queue_ids)} messages",
        f"Eligible={res.get('eligible_count')}, Ineligible={res.get('ineligible_count')}",
    )
    if act in ("send_now", "retry", "approve"):
        notify_worker_wakeup()
    await mq_ws_manager.broadcast(institute_id, {"type": "QUEUE_UPDATED", "action": act})
    return res


@router.get("/{queue_id}")
async def get_message_detail(
    queue_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.view")
    try:
        import uuid as _u
        _u.UUID(queue_id)
    except Exception:
        raise HTTPException(status_code=404, detail="Message not found")
    rows = await exec_sql(
        "SELECT public.fn_mq_get_message_detail(%s::UUID, %s::UUID) AS res;",
        (institute_id, queue_id),
    )
    res = rows[0]["res"] if rows else {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Message not found")
    return res


@router.patch("/{queue_id}")
async def update_queued_message(
    queue_id: str,
    req: UpdateMessageRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.edit")
    rows = await exec_sql(
        """
        UPDATE public.communication_message_queue
        SET message_title = COALESCE(%s, message_title),
            email_subject = COALESCE(%s, email_subject),
            message_body = COALESCE(%s, message_body),
            html_body = COALESCE(%s, html_body),
            priority = COALESCE(UPPER(%s), priority),
            scheduled_at = COALESCE(%s::TIMESTAMPTZ, scheduled_at),
            updated_at = NOW()
        WHERE id = %s::UUID AND institute_id = %s::UUID
          AND status IN ('DRAFT', 'AWAITING_APPROVAL', 'SCHEDULED', 'QUEUED', 'FAILED', 'RETRY_PENDING')
        RETURNING id, queue_code, status
        """,
        (req.message_title, req.email_subject, req.message_body, req.html_body, req.priority, req.scheduled_at, queue_id, institute_id),
    )
    if not rows:
        raise HTTPException(status_code=400, detail="Message not found or cannot be edited in its current status")
    return {"success": True, "message": rows[0]}


@router.get("/{queue_id}/attempts")
async def get_message_attempts(
    queue_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.view")
    rows = await exec_sql(
        "SELECT * FROM public.communication_message_attempts WHERE queue_id = %s::UUID AND institute_id = %s::UUID ORDER BY attempt_number DESC;",
        (queue_id, institute_id),
    )
    return {"success": True, "attempts": rows}


@router.post("/{queue_id}/send")
async def send_message_now(
    queue_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.send")
    rows = await exec_sql(
        "SELECT public.fn_mq_bulk_action(%s::UUID, %s::UUID, ARRAY[%s::UUID], 'send_now', '{}'::JSONB) AS res;",
        (institute_id, user.get("id"), queue_id),
    )
    res = rows[0]["res"] if rows else {}
    notify_worker_wakeup()
    await mq_ws_manager.broadcast(institute_id, {"type": "QUEUE_UPDATED", "queue_id": queue_id})
    return res


@router.post("/{queue_id}/schedule")
async def schedule_single_message(
    queue_id: str,
    req: ScheduleMessageRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.schedule")
    rows = await exec_sql(
        "SELECT public.fn_mq_bulk_action(%s::UUID, %s::UUID, ARRAY[%s::UUID], 'schedule', %s::JSONB) AS res;",
        (institute_id, user.get("id"), queue_id, json.dumps(req.model_dump(exclude_none=True))),
    )
    return rows[0]["res"] if rows else {}


@router.post("/{queue_id}/cancel")
async def cancel_single_message(
    queue_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.cancel")
    rows = await exec_sql(
        "SELECT public.fn_mq_bulk_action(%s::UUID, %s::UUID, ARRAY[%s::UUID], 'cancel', '{}'::JSONB) AS res;",
        (institute_id, user.get("id"), queue_id),
    )
    await mq_ws_manager.broadcast(institute_id, {"type": "QUEUE_UPDATED", "queue_id": queue_id})
    return rows[0]["res"] if rows else {}


@router.post("/{queue_id}/retry")
async def retry_single_message(
    queue_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.retry")
    rows = await exec_sql(
        "SELECT public.fn_mq_bulk_action(%s::UUID, %s::UUID, ARRAY[%s::UUID], 'retry', '{}'::JSONB) AS res;",
        (institute_id, user.get("id"), queue_id),
    )
    notify_worker_wakeup()
    await mq_ws_manager.broadcast(institute_id, {"type": "QUEUE_UPDATED", "queue_id": queue_id})
    return rows[0]["res"] if rows else {}


class DecideQueueMessageRequest(BaseModel):
    action: Optional[str] = "approve"
    reason: Optional[str] = None
    comments: Optional[str] = None


@router.post("/{queue_id}/approve")
async def approve_queued_message(
    queue_id: str,
    req: Optional[DecideQueueMessageRequest] = None,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.send")
    allow_self = bool(user.get("is_system_root") or user.get("is_platform_owner") or str(user.get("role") or "").lower() in ("owner", "super_admin"))
    note = ((req.reason or req.comments) if req else None)
    rows = await exec_sql(
        "SELECT public.fn_mq_decide_message(%s::UUID, %s::UUID, %s::UUID, 'approve', %s, %s::BOOLEAN) AS res;",
        (institute_id, queue_id, user.get("id"), note, allow_self),
    )
    res = rows[0]["res"] if rows else {}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("status_code") or 400), detail=res.get("error") or "Failed to approve queued message")
    await _record_mq_audit(institute_id, user, "APPROVE_MESSAGE", queue_id, f"Status={res.get('status')}")
    notify_worker_wakeup()
    await mq_ws_manager.broadcast(institute_id, {"type": "QUEUE_UPDATED", "queue_id": queue_id})
    return res


@router.post("/{queue_id}/reject")
async def reject_queued_message(
    queue_id: str,
    req: DecideQueueMessageRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    _check_mq_permission(user, "message_queue.cancel")
    reason_text = (req.reason or req.comments or "").strip()
    if not reason_text:
        raise HTTPException(status_code=400, detail="Rejection reason is mandatory")
    rows = await exec_sql(
        "SELECT public.fn_mq_decide_message(%s::UUID, %s::UUID, %s::UUID, 'reject', %s, FALSE) AS res;",
        (institute_id, queue_id, user.get("id"), reason_text),
    )
    res = rows[0]["res"] if rows else {}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("status_code") or 400), detail=res.get("error") or "Failed to reject queued message")
    await _record_mq_audit(institute_id, user, "REJECT_MESSAGE", queue_id, req.reason.strip())
    await mq_ws_manager.broadcast(institute_id, {"type": "QUEUE_UPDATED", "queue_id": queue_id})
    return res


@router.websocket("/ws")
async def message_queue_websocket(websocket: WebSocket, institute_id: Optional[str] = None, token: Optional[str] = None):
    """Institution-scoped real-time WebSocket stream for Message Queue updates."""
    tok = (token or websocket.query_params.get("token") or "").strip()
    if not tok:
        await websocket.close(code=1008)
        return
    try:
        from app.services.central_identity_service import decode_central_token
        from app.services.rbac_service import get_effective_permissions, has_permission
        from app.middleware.auth import is_cross_institution_caller
        payload = decode_central_token(tok)
        if payload.get("mfa_pending") or not payload.get("sub"):
            await websocket.close(code=1008)
            return
        tok_institute = str(payload.get("institute_id") or "")
        tok_role = str(payload.get("role") or "").lower()
        eff = await get_effective_permissions(str(payload["sub"]), tok_institute or None, role_name=tok_role or None)
        if not (is_cross_institution_caller(eff) or has_permission(eff, "notices.screen.main.tab.message_queue.view", "notices.screen.main.view", "message_queue.view")):
            await websocket.close(code=1008)
            return
        if is_cross_institution_caller(eff) and institute_id:
            resolved_institute_id = institute_id
        elif tok_institute:
            if institute_id and str(institute_id) != tok_institute:
                await websocket.close(code=1008)
                return
            resolved_institute_id = tok_institute
        else:
            await websocket.close(code=1008)
            return
    except Exception:
        await websocket.close(code=1008)
        return

    await mq_ws_manager.connect(websocket, resolved_institute_id)
    try:
        while True:
            raw = await websocket.receive_text()
            if raw and "PING" in raw.upper():
                await websocket.send_json({"type": "PONG", "timestamp": datetime.now(timezone.utc).isoformat()})
    except WebSocketDisconnect:
        mq_ws_manager.disconnect(websocket, resolved_institute_id)
    except Exception:
        mq_ws_manager.disconnect(websocket, resolved_institute_id)
