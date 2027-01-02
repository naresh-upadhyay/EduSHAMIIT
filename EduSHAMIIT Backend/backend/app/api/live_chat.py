"""
Enterprise Public Live Chat + AI Assistant (PUBLIC_SUPPORT_ASSISTANT) + Human Support API
==========================================================================================
Mounted at /api/live-chat and /api/ws/live-chat (main.py).
Reuses:
- Internal AI engine via process_public_support_message / generate_public_support_summary / generate_agent_reply_suggestion
- Shared knowledge_base (strictly filtered is_public=TRUE AND status='PUBLISHED')
- Shared communication_templates (message_type='LIVE_CHAT_CANNED')
- Shared lookup_keys/lookup_values, profiles, campuses, contact_queries, notifications, audit_logs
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
import uuid
import zipfile
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional
from zoneinfo import ZoneInfo

import psycopg2
from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, Request, UploadFile, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse, StreamingResponse
from psycopg2.extras import RealDictCursor
from pydantic import BaseModel, Field

from app.api.contact import _check_rate_limit, _detect_verified_mime, _enqueue_contact_email, _sanitize_html, _strip_html
from app.config import settings
from app.middleware.auth import get_current_user, get_current_user_optional, require_module_rbac
from app.services.live_chat_ws import live_chat_ws_manager

# Lazy proxies for LangChain AI engine so workers do not load heavy ML stacks until invoked;
# tests can still monkeypatch `live_chat.process_public_support_message` directly.
process_public_support_message = None
generate_public_support_summary = None
generate_agent_reply_suggestion = None


async def _run_public_support_message(*args, **kwargs):
    fn = process_public_support_message
    if fn is None:
        from app.services.langchain_agent import process_public_support_message as _impl
        fn = _impl
    async for ev in fn(*args, **kwargs):
        yield ev


async def _run_public_support_summary(*args, **kwargs):
    fn = generate_public_support_summary
    if fn is None:
        from app.services.langchain_agent import generate_public_support_summary as _impl
        fn = _impl
    return await fn(*args, **kwargs)


async def _run_agent_reply_suggestion(*args, **kwargs):
    fn = generate_agent_reply_suggestion
    if fn is None:
        from app.services.langchain_agent import generate_agent_reply_suggestion as _impl
        fn = _impl
    return await fn(*args, **kwargs)

logger = logging.getLogger(__name__)
router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("live_chat.screen.main.view", "live_chat.screen.main.read", "platform.live_chat.crud.read", "platform.tickets.screen.main.view"),
        create_keys=("live_chat.screen.main.create", "live_chat.feature.reply", "platform.live_chat.crud.create", "platform.tickets.screen.main.create"),
        update_keys=("live_chat.screen.main.update", "live_chat.feature.reply", "live_chat.feature.assign_agent", "platform.live_chat.crud.update", "platform.tickets.screen.main.update"),
        delete_keys=("live_chat.screen.main.delete", "platform.live_chat.crud.delete"),
        public_path_prefixes=("/api/live-chat/public/",),
        public_path_suffixes=("/download",),
    ))])
ws_router = APIRouter()

LC_ATTACHMENT_ROOT = Path(os.environ.get("LIVE_CHAT_UPLOAD_DIR", "/app/storage/live_chat_attachments"))
LC_ATTACHMENT_ROOT.mkdir(parents=True, exist_ok=True)


# ============================================================================
# SQL Helper & Permissions
# ============================================================================
async def exec_sql(sql: str, params: tuple = (), fetch: bool = True) -> List[Dict[str, Any]]:
    from app.services.db_pool import exec_sql as pooled_exec_sql
    return await pooled_exec_sql(sql, params, fetch=fetch)


async def call_sp(fn_name: str, arg_casts: str = "", params: tuple = ()) -> Any:
    """Invoke a PostgreSQL stored function `public.<fn_name>` and return its `res` value."""
    from app.services.db_pool import call_sp as pooled_call_sp
    return await pooled_call_sp(fn_name, arg_casts, params)


def _check_lc_permission(user: dict, permission: str):
    from app.services.rbac_service import has_permission

    if user.get("is_system_root") or user.get("is_platform_user") or has_permission(user, permission):
        return
    alt = permission.replace("live_chat.", "platform.live_chat.")
    if has_permission(user, alt, "platform.tickets.screen.main.view", "platform.tickets.manage"):
        return
    raise HTTPException(status_code=403, detail=f"Missing required permission: {permission}")


def _resolve_institute_id(user: Optional[dict], requested: Optional[str] = None) -> Optional[str]:
    if requested:
        return requested
    if user:
        if user.get("effective_institute_id"):
            return str(user["effective_institute_id"])
        if user.get("institute_id"):
            return str(user["institute_id"])
    return None


def _resolve_partner_scope_id(user: Optional[dict]) -> Optional[str]:
    if not isinstance(user, dict):
        return None
    pid = str(user.get("partner_id") or "").strip()
    return pid or None


async def _resolve_effective_institute_or_default(user: Optional[dict], requested: Optional[str] = None) -> Optional[str]:
    sid = _resolve_institute_id(user, requested)
    if sid:
        return sid
    if _resolve_partner_scope_id(user) or (isinstance(user, dict) and user.get("is_platform_user")):
        return None
    uid = str(user["id"]) if user and user.get("id") else None
    info = await call_sp("fn_lc_resolve_institute_and_profile", "%s::UUID", (uid,)) or {}
    eff = info.get("institute_id")
    return str(eff) if eff else None


async def _resolve_conv_broadcast_scope(conversation_id: str, res: Optional[Dict[str, Any]] = None) -> str:
    if isinstance(res, dict) and res.get("institute_id"):
        return str(res["institute_id"])
    if isinstance(res, dict) and res.get("partner_id"):
        return str(res["partner_id"])
    try:
        rows = await exec_sql(
            "SELECT institute_id::text, partner_id::text FROM public.live_chat_conversations WHERE id = %s::uuid LIMIT 1;",
            (conversation_id,),
        )
        if rows:
            return str(rows[0].get("institute_id") or rows[0].get("partner_id") or "global")
    except Exception:
        pass
    return "global"


async def _resolve_agent_name(user: dict) -> str:
    """Resolve human agent display name from profiles via SP; never expose raw email."""
    uid = str(user.get("id") or "").strip()
    if uid:
        try:
            info = await call_sp("fn_lc_resolve_institute_and_profile", "%s::UUID", (uid,)) or {}
            db_name = (info.get("full_name") or "").strip()
            if db_name and "@" not in db_name:
                return db_name
        except Exception:
            pass
    claim_name = (user.get("full_name") or user.get("name") or "").strip()
    if claim_name and "@" not in claim_name:
        return claim_name
    return "Support Agent"


async def _write_lc_audit_log(
    institute_id: Optional[str],
    user: Optional[dict],
    event_type: str,
    action: str,
    resource_type: str,
    resource: str,
    changes: Optional[Dict[str, Any]] = None,
    status: str = "Success",
):
    try:
        uid = str(user.get("id")) if user and user.get("id") else None
        actor_name = await _resolve_agent_name(user) if user else "System"
        role = str((user or {}).get("role") or "system")
        await call_sp(
            "fn_lc_write_audit_log",
            "%s::UUID, %s::UUID, %s, %s, %s, %s, %s, %s, %s, %s::JSONB",
            (
                institute_id,
                uid,
                actor_name,
                role,
                event_type,
                action,
                resource_type,
                resource,
                status if status in ("Success", "Failed") else "Success",
                json.dumps(changes or {}, default=str),
            ),
        )
    except Exception as exc:
        logger.warning("Failed writing live chat audit log: %s", exc)


def _decode_ws_jwt(token: str) -> Optional[Dict[str, Any]]:
    try:
        from app.services.central_identity_service import decode_central_token
        payload = decode_central_token(token)
        if payload and not payload.get("mfa_pending"):
            return payload
    except Exception:
        pass
    return None


async def _verify_visitor_conversation(conversation_id: str, session_token: str) -> Dict[str, Any]:
    conv = await call_sp("fn_lc_verify_visitor_conversation", "%s::UUID", (conversation_id,))
    if not conv:
        raise HTTPException(status_code=404, detail="Conversation not found")
    if not session_token or conv.get("session_token") != session_token.strip():
        raise HTTPException(status_code=403, detail="Unauthorized visitor session")
    if conv.get("is_blocked"):
        raise HTTPException(status_code=403, detail="Chat access is restricted for this visitor.")
    return conv


async def _run_automation_for_message(
    institute_id: Optional[str],
    conv_id: str,
    message_text: str,
    partner_id: Optional[str] = None,
) -> List[Dict[str, Any]]:
    try:
        actions = await call_sp(
            "fn_lc_run_automation_for_message",
            "%s::UUID, %s::UUID, %s, %s::UUID",
            (institute_id, conv_id, message_text or "", partner_id),
        )
        return list(actions or [])
    except Exception as e:
        logger.warning("[LiveChat Automation] Skipped: %s", e)
        return []


async def _notify_agents_in_app(institute_id: str, title: str, body: str, conv_id: str, target_agent_id: Optional[str] = None):
    try:
        await call_sp(
            "fn_lc_notify_agents_in_app",
            "%s::UUID, %s, %s, %s::UUID, %s::UUID",
            (institute_id, title, body, conv_id, target_agent_id),
        )
    except Exception as e:
        logger.warning("[LiveChat Notify] In-app notification failed: %s", e)


# ============================================================================
# Schemas
# ============================================================================
class StartConversationPayload(BaseModel):
    institute_id: Optional[str] = None
    partner_id: Optional[str] = None
    host: Optional[str] = None
    session_token: Optional[str] = None
    conversation_id: Optional[str] = None
    mode: str = "HYBRID"
    category_code: str = "GENERAL"
    source_page: str = "/"
    full_name: Optional[str] = None
    email: Optional[str] = None
    mobile_number: Optional[str] = None
    country: Optional[str] = None
    force_new: bool = False


class PublicMessagePayload(BaseModel):
    session_token: str
    message_text: str
    language: str = "English"
    client_msg_id: Optional[str] = None
    attachment_ids: List[str] = Field(default_factory=list)


class PublicHandoverPayload(BaseModel):
    session_token: str
    full_name: Optional[str] = None
    email: Optional[str] = None
    mobile_number: Optional[str] = None
    category_code: Optional[str] = None
    department_code: Optional[str] = None


class PublicFeedbackPayload(BaseModel):
    session_token: str
    message_id: Optional[str] = None
    feedback: Optional[str] = None  # HELPFUL / NOT_HELPFUL
    csat_rating: Optional[int] = None
    csat_comment: Optional[str] = None


class AgentReplyPayload(BaseModel):
    body_text: str
    body_html: Optional[str] = None
    is_internal: bool = False
    mark_resolved: bool = False
    attachment_ids: List[str] = Field(default_factory=list)


class ConversationAssignPayload(BaseModel):
    assigned_agent_id: Optional[str] = None
    assigned_team_id: Optional[str] = None
    reason: Optional[str] = None


class ConversationStatusPayload(BaseModel):
    status: Optional[str] = None
    priority: Optional[str] = None
    category_code: Optional[str] = None
    department_code: Optional[str] = None


class SummaryUpdatePayload(BaseModel):
    ai_summary: Dict[str, Any]
    verified: bool = True


class ConvertEnquiryPayload(BaseModel):
    session_token: Optional[str] = None
    full_name: Optional[str] = None
    email: Optional[str] = None
    mobile_number: Optional[str] = None
    subject: Optional[str] = None
    category_code: Optional[str] = None
    department_code: Optional[str] = None


class AgentProfilePayload(BaseModel):
    availability: str = "Available"
    is_enabled: bool = True
    max_concurrent_chats: int = 5
    departments: List[str] = Field(default_factory=lambda: ["GENERAL", "STUDENT_AFFAIRS", "ACCOUNTS_FINANCE", "IT_INFRA"])


class AgentBulkPayload(BaseModel):
    profile_ids: List[str] = Field(default_factory=list)
    action: str = "ASSIGN"  # ASSIGN | UNASSIGN | ENABLE_BELL | DISABLE_BELL
    availability: str = "Available"
    is_enabled: bool = True
    max_concurrent_chats: int = 5
    departments: List[str] = Field(default_factory=lambda: ["GENERAL"])
    remove_from_teams: bool = True


class TeamPayload(BaseModel):
    id: Optional[str] = None
    team_name: str
    department_code: str = "GENERAL"
    description: Optional[str] = None
    max_capacity: int = 25
    sla_response_minutes: int = 15
    is_available: bool = True
    is_active: bool = True
    member_ids: List[str] = Field(default_factory=list)


class CannedTemplatePayload(BaseModel):
    id: Optional[str] = None
    template_code: str
    template_name: str
    subject: str = "/reply"
    body: str
    language: str = "English"
    is_active: bool = True


class KnowledgeArticlePayload(BaseModel):
    id: Optional[str] = None
    title: str
    subject: Optional[str] = None
    category: str = "GENERAL"
    content_type: str = "FAQ"
    status: str = "PUBLISHED"
    is_public: bool = True
    portal_scope: Optional[str] = None
    summary: Optional[str] = None
    content: str
    tags: List[str] = Field(default_factory=list)
    metadata: Dict[str, Any] = Field(default_factory=dict)


class KnowledgeBulkActionPayload(BaseModel):
    ids: List[str] = Field(default_factory=list)
    action: str  # publish | draft | make_public | make_private | delete


class AutomationRulePayload(BaseModel):
    id: Optional[str] = None
    rule_name: str
    description: Optional[str] = None
    trigger_event: str = "ON_VISITOR_MESSAGE"
    condition_json: Dict[str, Any] = Field(default_factory=dict)
    action_json: Dict[str, Any] = Field(default_factory=dict)
    execution_order: int = 10
    is_active: bool = True


class AiPlaygroundPayload(BaseModel):
    question: str
    language: str = "English"
    model_name: Optional[str] = None


# ============================================================================
# PUBLIC LIVE CHAT & AI ENDPOINTS (No login required)
# ============================================================================
async def _evaluate_partner_support_availability(partner_id: str) -> Dict[str, Any]:
    """Evaluate working hours and available Partner staff responders cleanly from platform_users."""
    now_local = datetime.now(ZoneInfo("Asia/Kolkata"))
    within_hours = 9 <= now_local.hour < 21
    agent_ids: List[str] = []
    try:
        rows = await exec_sql(
            """
            SELECT id::text AS id
            FROM public.platform_users
            WHERE partner_id = %s::uuid
              AND LOWER(COALESCE(status, 'active')) IN ('active', 'approved')
            ORDER BY created_at ASC
            LIMIT 25;
            """,
            (partner_id,),
        )
        agent_ids = [str(r["id"]) for r in (rows or []) if r.get("id")]
    except Exception:
        agent_ids = []

    if not within_hours:
        return {
            "support_available": False,
            "availability_status": "OUTSIDE_HOURS",
            "availability_reason": "Our live partner advisors are available 09:00 AM - 09:00 PM (IST). Our AI Assistant is active 24/7 to help you right now!",
            "is_holiday": False,
            "holiday_name": None,
            "within_working_hours": False,
            "timezone": "Asia/Kolkata",
            "today_hours_text": "09:00 - 21:00 (Asia/Kolkata)",
            "ring_timeout_seconds": 300,
            "ring_all_selected_agents": True,
            "available_agents_count": len(agent_ids),
            "selected_agent_ids": agent_ids,
            "schedule": {},
        }
    if not agent_ids:
        return {
            "support_available": False,
            "availability_status": "NO_AGENTS",
            "availability_reason": "No partner advisor is online at the moment. Ask me anything right now or leave a contact enquiry!",
            "is_holiday": False,
            "holiday_name": None,
            "within_working_hours": True,
            "timezone": "Asia/Kolkata",
            "today_hours_text": "09:00 - 21:00 (Asia/Kolkata)",
            "ring_timeout_seconds": 300,
            "ring_all_selected_agents": True,
            "available_agents_count": 0,
            "selected_agent_ids": [],
            "schedule": {},
        }
    return {
        "support_available": True,
        "availability_status": "ONLINE",
        "availability_reason": "Partner advisors are online (09:00 - 21:00 Asia/Kolkata).",
        "is_holiday": False,
        "holiday_name": None,
        "within_working_hours": True,
        "timezone": "Asia/Kolkata",
        "today_hours_text": "09:00 - 21:00 (Asia/Kolkata)",
        "ring_timeout_seconds": 300,
        "ring_all_selected_agents": True,
        "available_agents_count": len(agent_ids),
        "selected_agent_ids": agent_ids,
        "schedule": {},
    }


async def _build_edu_public_portal_facts(institute_id: Optional[str], partner_id: Optional[str]) -> tuple[str, str, Optional[str]]:
    """Build strictly public portal facts (portal_scope, facts_text, resolved_partner_id) with zero private data."""
    if not institute_id and partner_id:
        facts = [
            "Portal Type: SaaS Education Partner Platform (EduSHAMIIT).",
            "Key Capabilities: End-to-end Institute Automation covering Student Fee Collection & Automated Links, Staff Payroll & Salary Management, Inventory & Asset Tracking, Hostel & Library Automation, Live Classes, Online Exams & Quizzes, GPS/Transport Tracking, Public Website CMS, Staff Work Management (Tasks/Sprints), and Performance Leaderboards.",
            "Value: Gives school/college/coaching owners complete mental peace, eliminates manual chaos, cuts admin costs, measures staff & student performance, and scales smoothly across multi-campus institutions.",
        ]
        try:
            row = (await exec_sql(
                "SELECT company_name, website_url FROM public.federated_partners WHERE id = %s::uuid LIMIT 1;",
                (partner_id,),
            ) or [{}])[0]
            if row.get("company_name"):
                facts.insert(0, f"Partner Brand: {row['company_name']}")
        except Exception:
            pass
        return "partner", "\n".join(facts), partner_id

    resolved_pid = partner_id
    facts = [
        "Portal Type: Official Institute Website & Admissions Concierge.",
        "Student & Parent Highlights: Dedicated campus facilities, LMS for self-paced student improvement, Live Exams & Quizzes, Performance Leaderboards for continuous growth, Real-Time Student Progress & Parent Portal visibility, and streamlined online admissions (/admissions/apply).",
    ]
    if institute_id:
        try:
            inst_rows = await exec_sql(
                "SELECT name, address, phone, owner_email, partner_id::text AS pid FROM public.institutes WHERE id = %s::uuid LIMIT 1;",
                (institute_id,),
            )
            if inst_rows:
                ir = inst_rows[0]
                if ir.get("pid"):
                    resolved_pid = str(ir["pid"])
                if ir.get("name"):
                    facts.insert(0, f"Institute Name: {ir['name']}")
                if ir.get("address"):
                    facts.append(f"Primary Address: {ir['address']}")
            campuses = await exec_sql(
                "SELECT name, city FROM public.campuses WHERE institute_id = %s::uuid AND COALESCE(is_active, TRUE) = TRUE LIMIT 8;",
                (institute_id,),
            )
            if campuses:
                facts.append("Campuses: " + ", ".join(f"{c.get('name')} ({c.get('city') or ''})".strip() for c in campuses if c.get("name")))
            pw = await exec_sql(
                "SELECT brand_name, tagline, hero_title, hero_subtitle FROM public.public_website_configs WHERE scope_type = 'institute' AND scope_id = %s::uuid LIMIT 1;",
                (institute_id,),
            )
            if pw and pw[0].get("tagline"):
                facts.append(f"Institute Motto/Tagline: {pw[0]['tagline']}")
        except Exception:
            pass
    return "institute", "\n".join(facts), resolved_pid


async def _evaluate_support_availability(institute_id: str, cfg: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    """Evaluate real-time human support schedule, holidays, working hours, and eligible responders."""
    ctx = await call_sp("fn_lc_get_availability_context", "%s::UUID", (institute_id,)) or {}
    if cfg is None:
        cfg = ctx.get("cfg") or {}

    ops = cfg.get("operations") or {}
    live_online = ops.get("live_chat_online", True)
    ring_timeout_sec = max(30, min(900, int(ops.get("ring_timeout_seconds") or 300)))
    ring_all_selected = ops.get("ring_all_selected_agents", True)
    schedule = ops.get("schedule") or {}
    tz_name = str(schedule.get("timezone") or "Asia/Kolkata")
    try:
        tz = ZoneInfo(tz_name)
    except Exception:
        tz_name = "Asia/Kolkata"
        try:
            tz = ZoneInfo(tz_name)
        except Exception:
            tz = timezone.utc

    now_local = datetime.now(tz)
    today_ymd = now_local.strftime("%Y-%m-%d")
    today_md = now_local.strftime("%m-%d")
    day_keys = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    day_key = day_keys[now_local.weekday()]
    working_days = schedule.get("working_days") or {}
    day_cfg = working_days.get(day_key) or {"enabled": True, "start": "09:00", "end": "18:00"}

    # 1. Check Holidays
    is_holiday = False
    holiday_name = None
    for h in (schedule.get("holidays") or []):
        if not isinstance(h, dict):
            continue
        h_date = str(h.get("date") or "").strip()
        if h_date == today_ymd or (h.get("recurring") and len(h_date) >= 5 and h_date[-5:] == today_md):
            is_holiday = True
            holiday_name = str(h.get("name") or "Holiday").strip() or "Holiday"
            break

    # 2. Check Working Hours
    day_enabled = bool(day_cfg.get("enabled", True))
    start_str = str(day_cfg.get("start") or "09:00")
    end_str = str(day_cfg.get("end") or "18:00")
    now_hhmm = now_local.strftime("%H:%M")
    within_hours = day_enabled and (start_str <= now_hhmm <= end_str)

    # 3. Query enabled public query responders from SP context
    agent_rows = ctx.get("agents") or []
    available_ids = [str(r["profile_id"]) for r in agent_rows if str(r.get("availability") or "") == "Available"]
    enabled_ids = [str(r["profile_id"]) for r in agent_rows]
    target_ids = available_ids if available_ids else enabled_ids

    today_hours_text = f"{start_str} - {end_str} ({tz_name})" if day_enabled else f"Closed today ({tz_name})"
    custom_holiday_msg = str(schedule.get("holiday_message") or "").strip()
    custom_off_msg = str(schedule.get("off_hours_message") or "").strip()

    if not live_online:
        status = "OFFLINE"
        reason = "Live human support is currently set to Offline. EduAI Assistant is active 24/7 to help you!"
    elif is_holiday:
        status = "HOLIDAY"
        reason = custom_holiday_msg or f"Today is a holiday ({holiday_name}). Human agents are unavailable — EduAI Assistant is here 24/7 to help you!"
        if holiday_name and holiday_name.lower() not in reason.lower():
            reason = f"Holiday Notice ({holiday_name}): {reason}"
    elif not within_hours:
        status = "OUTSIDE_HOURS"
        reason = custom_off_msg or f"Our live agents are available during working hours ({today_hours_text}). EduAI Assistant is active to help you right now!"
    elif len(available_ids) == 0:
        status = "NO_AGENTS"
        reason = "No support agents are currently available. EduAI Assistant is here to help you right away or you can leave an enquiry."
    else:
        status = "ONLINE"
        reason = f"Live agents are online ({today_hours_text})."

    return {
        "support_available": status == "ONLINE",
        "availability_status": status,
        "availability_reason": reason,
        "is_holiday": is_holiday,
        "holiday_name": holiday_name,
        "within_working_hours": within_hours,
        "timezone": tz_name,
        "today_hours_text": today_hours_text,
        "ring_timeout_seconds": ring_timeout_sec,
        "ring_all_selected_agents": ring_all_selected,
        "available_agents_count": len(available_ids),
        "selected_agent_ids": target_ids,
        "schedule": schedule,
    }


async def _stop_conversation_ring(
    conversation_id: str,
    institute_id: str,
    reason: str = "accepted",
    accepted_by_id: Optional[str] = None,
    accepted_by_name: Optional[str] = None,
    new_ring_status: str = "ACCEPTED",
):
    await call_sp("fn_lc_stop_conversation_ring", "%s::UUID, %s", (conversation_id, new_ring_status))
    await live_chat_ws_manager.broadcast_inbox(
        institute_id,
        {
            "type": "handover_ring_stop",
            "conversation_id": str(conversation_id),
            "reason": reason,
            "accepted_by_id": accepted_by_id,
            "accepted_by_name": accepted_by_name,
        },
    )


async def _schedule_ring_timeout(conversation_id: str, institute_id: str, timeout_seconds: int):
    await asyncio.sleep(timeout_seconds)
    try:
        res = await call_sp("fn_lc_timeout_conversation_ring", "%s::UUID, %s::UUID", (conversation_id, institute_id)) or {}
        if res.get("timed_out") and res.get("message"):
            sys_msg = res["message"]
            await live_chat_ws_manager.broadcast_inbox(
                institute_id,
                {"type": "handover_ring_stop", "conversation_id": str(conversation_id), "reason": "timeout"},
            )
            await live_chat_ws_manager.broadcast_inbox(
                institute_id,
                {"type": "inbox_refresh", "conversation_id": str(conversation_id)},
            )
            await live_chat_ws_manager.broadcast_conversation(
                conversation_id,
                {"type": "new_message", "message": sys_msg},
            )
    except Exception as exc:
        logger.warning("Ring timeout check failed for %s: %s", conversation_id, exc)


@router.get("/public/bootstrap")
async def get_public_live_chat_bootstrap(
    request: Request,
    institute_id: Optional[str] = Query(None),
    partner_id: Optional[str] = Query(None),
    host: Optional[str] = Query(None),
    session_token: Optional[str] = Query(None),
    source_page: str = Query("/"),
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

    res = await call_sp(
        "fn_lc_get_public_bootstrap",
        "%s::UUID, %s, %s, %s::UUID",
        (eff_inst, session_token, source_page, eff_part),
    ) or {"success": False}
    if isinstance(res, dict) and res.get("success") and res.get("institute_id"):
        avail = await _evaluate_support_availability(str(res["institute_id"]))
        cfg = res.setdefault("config", {})
        ops = cfg.setdefault("operations", {})
        ops["live_chat_online"] = avail["support_available"]
        ops["availability_status"] = avail["availability_status"]
        ops["availability_reason"] = avail["availability_reason"]
        ops["is_holiday"] = avail["is_holiday"]
        ops["holiday_name"] = avail["holiday_name"]
        ops["within_working_hours"] = avail["within_working_hours"]
        ops["today_hours_text"] = avail["today_hours_text"]
        ops["ring_timeout_seconds"] = avail["ring_timeout_seconds"]
        ops["available_agents_count"] = avail["available_agents_count"]
        ops["schedule"] = avail["schedule"]
        res["availability"] = avail
    elif isinstance(res, dict) and res.get("success") and res.get("partner_id"):
        avail = await _evaluate_partner_support_availability(str(res["partner_id"]))
        cfg = res.setdefault("config", {})
        ops = cfg.setdefault("operations", {})
        ops["live_chat_online"] = avail["support_available"]
        ops["availability_status"] = avail["availability_status"]
        ops["availability_reason"] = avail["availability_reason"]
        ops["within_working_hours"] = avail["within_working_hours"]
        ops["today_hours_text"] = avail["today_hours_text"]
        ops["ring_timeout_seconds"] = avail["ring_timeout_seconds"]
        ops["available_agents_count"] = avail["available_agents_count"]
        res["availability"] = avail
    return res


@router.post("/public/conversations")
async def start_or_resume_public_conversation(payload: StartConversationPayload, request: Request):
    ip = request.client.host if request.client else "unknown"
    await _check_rate_limit(f"lc_start:{ip}", limit=30, window_seconds=300)

    eff_inst = payload.institute_id if (payload.institute_id and payload.institute_id not in ("All Institutions", "all", "null")) else None
    eff_part = payload.partner_id if (payload.partner_id and payload.partner_id not in ("All Institutions", "all", "null")) else None
    if not eff_inst and not eff_part:
        try:
            from app.services.domain_service import (
                extract_request_hostname,
                is_local_or_ip_host,
                is_reserved_platform_host,
                resolve_tenant_by_host,
            )
            req_host, _ = extract_request_hostname(request, explicit_host=payload.host)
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
        "session_token": payload.session_token,
        "conversation_id": payload.conversation_id,
        "mode": payload.mode,
        "category_code": payload.category_code,
        "source_page": payload.source_page,
        "full_name": payload.full_name,
        "email": payload.email,
        "mobile_number": payload.mobile_number,
        "country": payload.country,
        "user_agent": (request.headers.get("user-agent") or "")[:300],
        "force_new": payload.force_new,
    }
    res = await call_sp("fn_lc_start_or_resume_conversation", "%s::JSONB", (json.dumps(sp_payload),)) or {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=403, detail=res.get("error") or "Unable to start chat")

    conv = res["conversation"]
    visitor_info = res.get("visitor") or {}
    v_full_name = str(visitor_info.get("full_name") or payload.full_name or "").strip()
    if v_full_name and v_full_name.lower() not in ("visitor", "anonymous", "guest"):
        msgs = res.get("messages") or []
        if msgs and isinstance(msgs[0], dict) and str(msgs[0].get("sender_type") or "").upper() == "AI":
            orig_body = str(msgs[0].get("body_text") or "")
            new_body = re.sub(r"\b(Hi|Hello|Hey)\s+there\b", f"Hi {v_full_name}", orig_body, flags=re.IGNORECASE)
            if new_body != orig_body:
                msgs[0]["body_text"] = new_body
                if msgs[0].get("id"):
                    await call_sp("fn_lc_update_message_body", "%s::UUID, %s", (str(msgs[0]["id"]), new_body))
    conv_scope_id = str(conv.get("institute_id") or conv.get("partner_id") or "")
    if conv_scope_id:
        await live_chat_ws_manager.broadcast_inbox(
            conv_scope_id,
            {"type": "inbox_refresh", "conversation_id": str(conv["id"])},
        )
    return res


@router.get("/public/conversations/{conversation_id}/messages")
async def get_public_conversation_messages(conversation_id: str, session_token: str = Query(...)):
    conv = await _verify_visitor_conversation(conversation_id, session_token)
    msgs = await call_sp("fn_lc_get_public_messages", "%s::UUID", (conversation_id,)) or []
    avail_scope = str(conv["institute_id"]) if conv.get("institute_id") else None
    partner_scope = str(conv["partner_id"]) if conv.get("partner_id") else None
    avail = (
        await _evaluate_support_availability(avail_scope)
        if avail_scope
        else (
            await _evaluate_partner_support_availability(partner_scope)
            if partner_scope
            else {
                "support_available": False,
                "availability_status": "ONLINE",
                "availability_reason": "AI Assistant is active 24/7. Leave an enquiry anytime to reach our partner support desk.",
                "is_holiday": False,
                "holiday_name": None,
                "within_working_hours": True,
                "timezone": "Asia/Kolkata",
                "today_hours_text": "09:00 - 21:00 (Asia/Kolkata)",
                "ring_timeout_seconds": 300,
                "ring_all_selected_agents": False,
                "available_agents_count": 0,
                "selected_agent_ids": [],
                "schedule": {},
            }
        )
    )
    return {
        "success": True,
        "conversation": {
            "id": str(conv["id"]),
            "reference_number": conv["reference_number"],
            "mode": conv["mode"],
            "status": conv["status"],
            "handover_status": conv["handover_status"],
            "assigned_agent_id": str(conv["assigned_agent_id"]) if conv.get("assigned_agent_id") else None,
            "ring_status": conv.get("ring_status") or "NONE",
            "ring_expires_at": conv["ring_expires_at"].isoformat() if hasattr(conv.get("ring_expires_at"), "isoformat") else conv.get("ring_expires_at"),
        },
        "availability": avail,
        "messages": msgs,
    }


@router.post("/public/send-otp")
async def send_lc_public_otp(payload: Dict[str, Any], request: Request):
    import hashlib
    import secrets as _secrets
    channel = str(payload.get("channel") or "email").strip().lower()
    target = str(payload.get("target_value") or "").strip()
    conv_id = str(payload.get("conversation_id") or "").strip() or None
    inst_id = str(payload.get("institute_id") or "").strip() or None
    if channel not in ("email", "mobile", "phone"):
        raise HTTPException(status_code=400, detail="Invalid OTP channel")
    if channel == "email" and ("@" not in target or "." not in target):
        raise HTTPException(status_code=400, detail="Enter a valid email address")
    if channel in ("mobile", "phone") and len(re.sub(r"\D+", "", target)) < 7:
        raise HTTPException(status_code=400, detail="Enter a valid phone number")

    otp_code = f"{_secrets.randbelow(900000) + 100000}"
    otp_hash = hashlib.sha256(f"{settings.SUPABASE_JWT_SECRET}:{otp_code}".encode()).hexdigest()
    sp = await call_sp(
        "fn_lc_visitor_create_otp",
        "%s::UUID, %s::UUID, %s, %s, %s, 600",
        (inst_id, conv_id, channel, target, otp_hash),
    ) or {}
    if not sp.get("success"):
        raise HTTPException(status_code=int(sp.get("status_code") or 429), detail=sp.get("error") or "Please wait before requesting another code")

    delivered = False
    if channel == "email":
        try:
            from app.services.email_service import get_email_service
            delivered = bool(get_email_service().send_email(
                to_email=target.lower(),
                subject="Your EduSHAMIIT Support Verification OTP",
                html_content=f"<p>Hello,</p><p>Your verification code is <b>{otp_code}</b>. It expires in 10 minutes.</p>",
            ))
        except Exception:
            delivered = False
    return {"success": True, "message": "Verification OTP dispatched.", "data": {"channel": channel, "delivered": delivered, "expires_in_seconds": 600}}


@router.post("/public/verify-otp")
async def verify_lc_public_otp(payload: Dict[str, Any]):
    import hashlib
    channel = str(payload.get("channel") or "email").strip().lower()
    target = str(payload.get("target_value") or "").strip()
    otp_code = str(payload.get("otp_code") or "").strip()
    conv_id = str(payload.get("conversation_id") or "").strip() or None
    if len(otp_code) < 4:
        raise HTTPException(status_code=400, detail="Enter valid OTP code")
    otp_hash = hashlib.sha256(f"{settings.SUPABASE_JWT_SECRET}:{otp_code}".encode()).hexdigest()
    sp = await call_sp("fn_lc_visitor_verify_otp", "%s, %s, %s, %s::UUID", (channel, target, otp_hash, conv_id)) or {}
    if not sp.get("success"):
        raise HTTPException(status_code=int(sp.get("status_code") or 400), detail=sp.get("error") or "Invalid OTP code")
    return {"success": True, "data": sp}


@router.post("/public/attachments")
async def upload_public_chat_attachment(
    request: Request,
    file: UploadFile = File(...),
    session_token: str = Form(...),
    conversation_id: Optional[str] = Form(None),
):
    ip = request.client.host if request.client else "unknown"
    await _check_rate_limit(f"lc_upload:{ip}", limit=25, window_seconds=300)

    vis = await call_sp("fn_lc_verify_visitor_session", "%s", (session_token.strip(),))
    if not vis:
        raise HTTPException(status_code=403, detail="Active chat session required to upload files.")
    if vis.get("is_blocked"):
        raise HTTPException(status_code=403, detail="Chat uploads disabled for this visitor.")

    if not file.filename:
        raise HTTPException(status_code=400, detail="Filename required")
    ext = Path(file.filename).suffix.lower().lstrip(".")
    content = await file.read()
    verified_mime = _detect_verified_mime(ext, content)
    if not verified_mime:
        raise HTTPException(status_code=400, detail=f"Unsupported or invalid file signature for .{ext}")
    if len(content) > 5 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="File exceeds 5 MB limit")

    institute_id = str(vis.get("institute_id") or "default")
    sha256 = hashlib.sha256(content).hexdigest()
    safe_dir = LC_ATTACHMENT_ROOT / institute_id
    safe_dir.mkdir(parents=True, exist_ok=True)
    stored_name = f"{uuid.uuid4().hex}.{ext}"
    target_path = safe_dir / stored_name
    await asyncio.to_thread(target_path.write_bytes, content)

    att = await call_sp(
        "fn_lc_create_attachment",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::BIGINT, %s, %s::UUID",
        (
            conversation_id,
            vis.get("institute_id"),
            Path(file.filename).name[:255],
            stored_name,
            str(target_path),
            verified_mime,
            len(content),
            sha256,
            str(vis["id"]),
        ),
    )
    return {"success": True, "attachment": att}


async def _handle_visitor_message_core(conversation_id: str, payload: PublicMessagePayload):
    conv = await _verify_visitor_conversation(conversation_id, payload.session_token)
    institute_id = str(conv["institute_id"]) if conv.get("institute_id") else None
    partner_id = str(conv["partner_id"]) if conv.get("partner_id") else None
    broadcast_scope = institute_id or partner_id or "global"
    clean_text = _strip_html(_sanitize_html(payload.message_text.strip())) or payload.message_text.strip()
    if not clean_text:
        raise HTTPException(status_code=422, detail="Message text cannot be empty")

    sender_label = conv.get("visitor_full_name") or conv.get("anonymous_code") or "Visitor"
    rec = await call_sp(
        "fn_lc_record_visitor_message",
        "%s::UUID, %s::UUID, %s, %s, %s::UUID[], %s",
        (conversation_id, institute_id, sender_label, clean_text, payload.attachment_ids or [], payload.client_msg_id),
    ) or {}
    visitor_msg = rec.get("message")
    if rec.get("duplicate"):
        return conv, visitor_msg, None

    await live_chat_ws_manager.broadcast_conversation(
        conversation_id,
        {"type": "new_message", "message": visitor_msg},
    )
    await live_chat_ws_manager.broadcast_inbox(broadcast_scope, {"type": "inbox_refresh", "conversation_id": conversation_id})

    # Only pause AI once a real human agent has actually accepted/joined the chat.
    # While ringing / waiting for an agent (or on holiday/offline), AI stays engaged!
    handover_st = str(conv.get("handover_status") or "AI_ACTIVE")
    if handover_st == "AGENT_JOINED" and institute_id:
        await _notify_agents_in_app(
            institute_id,
            f"New chat message [{conv['reference_number']}]",
            f"{sender_label}: {clean_text[:100]}",
            conversation_id,
            target_agent_id=str(conv["assigned_agent_id"]) if conv.get("assigned_agent_id") else None,
        )
        return conv, visitor_msg, "NO_AI_AGENT_ACTIVE"

    if handover_st in ("WAITING_FOR_AGENT", "AGENT_ASSIGNED", "CONNECTING") and institute_id:
        await _notify_agents_in_app(
            institute_id,
            f"Visitor Waiting [{conv['reference_number']}]",
            f"{sender_label}: {clean_text[:100]}",
            conversation_id,
            target_agent_id=str(conv["assigned_agent_id"]) if conv.get("assigned_agent_id") else None,
        )

    cfg = rec.get("published_config") or {}
    ai_cfg = cfg.get("ai") or {}
    if not ai_cfg.get("enabled", True) or ai_cfg.get("maintenance_mode", False):
        fallback_msg = ai_cfg.get("fallback_message") or "AI Assistant is temporarily paused. Click Talk to a Real Agent for help."
        ai_msg = await call_sp(
            "fn_lc_save_ai_message",
            "%s::UUID, %s::UUID, %s, %s, %s::JSONB, %s::JSONB, %s, %s::INT, %s::INT, %s::INT, %s::BOOLEAN",
            (conversation_id, institute_id, ai_cfg.get("assistant_name") or "EduAI", fallback_msg, "[]", "[]", "maintenance-notice", 0, 0, 0, False),
        )
        await live_chat_ws_manager.broadcast_conversation(conversation_id, {"type": "new_message", "message": ai_msg})
        return conv, visitor_msg, ai_msg

    # Retrieve strictly PUBLIC approved KB chunks scoped to institute OR partner
    kb_scope = "partner" if (not institute_id and partner_id) else "institute"
    kb_chunks = await call_sp(
        "fn_lc_public_search_knowledge",
        "%s::UUID, %s, 4, %s::UUID, %s",
        (institute_id, clean_text, partner_id, kb_scope),
    ) or []
    quick_actions = await _run_automation_for_message(institute_id, conversation_id, clean_text, partner_id) if (institute_id or partner_id) else []
    for kb in kb_chunks:
        meta = kb.get("metadata") or {}
        if meta.get("quick_action_label") and meta.get("quick_action_route"):
            qa = {"label": meta["quick_action_label"], "route": meta["quick_action_route"]}
            if qa not in quick_actions:
                quick_actions.append(qa)

    return conv, visitor_msg, {
        "run_ai": True,
        "clean_text": clean_text,
        "cfg": cfg,
        "kb_chunks": kb_chunks,
        "quick_actions": quick_actions,
    }


def _enrich_ai_quick_actions(
    quick_actions: List[Dict[str, Any]],
    *,
    question: str,
    ai_text: str,
    kb_chunks: List[Dict[str, Any]],
    waiting_for_agent: bool,
) -> List[Dict[str, Any]]:
    actions = list(quick_actions or [])
    if waiting_for_agent:
        return actions

    has_handover = any(
        str(a.get("route") or "").strip() == "__handover__"
        or "real agent" in str(a.get("label") or "").lower()
        or "request agent" in str(a.get("label") or "").lower()
        for a in actions
        if isinstance(a, dict)
    )
    if has_handover:
        return actions

    q_low = (question or "").lower()
    a_low = (ai_text or "").lower()
    complex_keywords = (
        "agent", "human", "representative", "advisor", "counselor", "counsellor",
        "refund", "waiver", "concession", "discount", "dispute", "complaint",
        "grievance", "escalation", "urgent", "emergency", "error", "failed",
        "not working", "issue", "problem", "broken", "unable", "exception",
        "approval", "custom quote", "callback", "call me", "talk to", "speak to",
        "transfer certificate", "correction", "change name", "billing issue",
    )
    ai_escalation_signals = (
        "could not find", "couldn't find", "cannot", "can't", "unable to",
        "not available", "don't have", "do not have", "contact us", "reach out",
        "support team", "talk to a real agent", "human support agent",
        "human agent", "accounts team", "admissions team", "visit the office",
        "specific policy", "assist you further", "help you directly",
    )
    is_complex_or_needs_agent = (
        len(kb_chunks) == 0
        or len(question.strip()) >= 90
        or any(kw in q_low for kw in complex_keywords)
        or any(sig in a_low for sig in ai_escalation_signals)
    )
    if is_complex_or_needs_agent:
        actions.append({
            "label": "Request Real Agent",
            "route": "__handover__",
            "kind": "handover",
        })
    return actions


@router.post("/public/conversations/{conversation_id}/messages")
async def send_public_chat_message(conversation_id: str, payload: PublicMessagePayload, request: Request):
    ip = request.client.host if request.client else "unknown"
    await _check_rate_limit(f"lc_msg:{ip}:{conversation_id}", limit=40, window_seconds=300)

    conv, visitor_msg, ai_ctx = await _handle_visitor_message_core(conversation_id, payload)
    if ai_ctx is None or ai_ctx == "NO_AI_AGENT_ACTIVE":
        return {"success": True, "visitor_message": visitor_msg, "ai_message": None}
    if not isinstance(ai_ctx, dict) or not ai_ctx.get("run_ai"):
        return {"success": True, "visitor_message": visitor_msg, "ai_message": ai_ctx}

    institute_id = str(conv["institute_id"]) if conv.get("institute_id") else None
    cfg = ai_ctx["cfg"]
    ai_cfg = cfg.get("ai") or {}
    kb_chunks = ai_ctx["kb_chunks"]
    quick_actions = ai_ctx["quick_actions"]

    chat_ctx = await call_sp("fn_lc_get_ai_chat_context", "%s::UUID, %s::UUID, 24", (conversation_id, institute_id)) or {}
    hist = chat_ctx.get("history") or []
    inst_info = chat_ctx.get("institution") or {"name": "Platform Portal"}

    waiting_for_agent = str(conv.get("handover_status") or "") in ("WAITING_FOR_AGENT", "AGENT_ASSIGNED", "CONNECTING")
    partner_id = str(conv["partner_id"]) if conv.get("partner_id") else None
    avail = (
        await _evaluate_support_availability(institute_id, cfg)
        if institute_id
        else (
            await _evaluate_partner_support_availability(partner_id)
            if partner_id
            else {"support_available": False, "availability_reason": "AI Assistant is active 24/7 to help you!"}
        )
    )
    avail_note = (
        f"{int(avail.get('available_agents_count') or 1)} live support agents are ONLINE right now. NEVER claim agents are offline or unavailable; invite visitor to click Request Real Agent."
        if avail.get("support_available")
        else avail.get("availability_reason", "")
    )
    visitor_name = (conv.get("visitor_full_name") or "").strip()
    portal_scope, public_facts, resolved_pid = await _build_edu_public_portal_facts(institute_id, partner_id)

    chunks: List[str] = []
    meta_done: Dict[str, Any] = {}
    async for ev in _run_public_support_message(
        question=ai_ctx["clean_text"],
        institute_id=institute_id or str(resolved_pid or ""),
        history=hist[:-1],
        knowledge_chunks=kb_chunks,
        ai_config=ai_cfg,
        institution_info=inst_info,
        language=payload.language,
        stream=False,
        waiting_for_agent=waiting_for_agent,
        availability_note=avail_note,
        visitor_name=visitor_name,
        portal_scope=portal_scope,
        public_facts=public_facts,
        partner_id=resolved_pid,
    ):
        if ev.get("type") == "text":
            chunks.append(ev.get("content") or "")
        elif ev.get("type") == "done":
            meta_done = ev

    ai_text = "".join(chunks).strip()
    quick_actions = _enrich_ai_quick_actions(
        quick_actions,
        question=ai_ctx["clean_text"],
        ai_text=ai_text,
        kb_chunks=kb_chunks,
        waiting_for_agent=waiting_for_agent,
    )
    kb_sources = [{"id": str(k["id"]), "title": k.get("title"), "content_type": k.get("content_type")} for k in kb_chunks]
    ai_msg = await call_sp(
        "fn_lc_save_ai_message",
        "%s::UUID, %s::UUID, %s, %s, %s::JSONB, %s::JSONB, %s, %s::INT, %s::INT, %s::INT, %s::BOOLEAN",
        (
            conversation_id,
            institute_id,
            ai_cfg.get("assistant_name") or "EduAI",
            ai_text,
            json.dumps(quick_actions),
            json.dumps(kb_sources),
            meta_done.get("model_used"),
            int(meta_done.get("prompt_tokens", 0) or 0),
            int(meta_done.get("completion_tokens", 0) or 0),
            int(meta_done.get("latency_ms", 0) or 0),
            True,
        ),
    )

    await live_chat_ws_manager.broadcast_conversation(conversation_id, {"type": "new_message", "message": ai_msg})
    return {"success": True, "visitor_message": visitor_msg, "ai_message": ai_msg, "safety_blocked": meta_done.get("safety_blocked", False)}


@router.post("/public/conversations/{conversation_id}/messages/stream")
async def stream_public_chat_message(conversation_id: str, payload: PublicMessagePayload, request: Request):
    ip = request.client.host if request.client else "unknown"
    await _check_rate_limit(f"lc_msg:{ip}:{conversation_id}", limit=40, window_seconds=300)

    conv, visitor_msg, ai_ctx = await _handle_visitor_message_core(conversation_id, payload)

    async def _sse():
        yield f"data: {json.dumps({'type': 'visitor_message', 'message': visitor_msg})}\n\n"
        if ai_ctx is None or ai_ctx == "NO_AI_AGENT_ACTIVE":
            yield f"data: {json.dumps({'type': 'done', 'ai_skipped': True})}\n\n"
            return
        if not isinstance(ai_ctx, dict) or not ai_ctx.get("run_ai"):
            yield f"data: {json.dumps({'type': 'ai_message', 'message': ai_ctx})}\n\n"
            yield f"data: {json.dumps({'type': 'done'})}\n\n"
            return

        institute_id = str(conv["institute_id"]) if conv.get("institute_id") else None
        cfg = ai_ctx["cfg"]
        ai_cfg = cfg.get("ai") or {}
        kb_chunks = ai_ctx["kb_chunks"]
        quick_actions = ai_ctx["quick_actions"]

        chat_ctx = await call_sp("fn_lc_get_ai_chat_context", "%s::UUID, %s::UUID, 24", (conversation_id, institute_id)) or {}
        hist = chat_ctx.get("history") or []
        inst_info = chat_ctx.get("institution") or {"name": "Platform Portal"}

        waiting_for_agent = str(conv.get("handover_status") or "") in ("WAITING_FOR_AGENT", "AGENT_ASSIGNED", "CONNECTING")
        partner_id = str(conv["partner_id"]) if conv.get("partner_id") else None
        avail = (
            await _evaluate_support_availability(institute_id, cfg)
            if institute_id
            else (
                await _evaluate_partner_support_availability(partner_id)
                if partner_id
                else {"support_available": False, "availability_reason": "AI Assistant is active 24/7 to help you!"}
            )
        )
        avail_note = (
        f"{int(avail.get('available_agents_count') or 1)} live support agents are ONLINE right now. NEVER claim agents are offline or unavailable; invite visitor to click Request Real Agent."
        if avail.get("support_available")
        else avail.get("availability_reason", "")
    )
        visitor_name = (conv.get("visitor_full_name") or "").strip()
        portal_scope, public_facts, resolved_pid = await _build_edu_public_portal_facts(institute_id, partner_id)

        chunks: List[str] = []
        meta_done: Dict[str, Any] = {}
        async for ev in _run_public_support_message(
            question=ai_ctx["clean_text"],
            institute_id=institute_id or str(resolved_pid or ""),
            history=hist[:-1],
            knowledge_chunks=kb_chunks,
            ai_config=ai_cfg,
            institution_info=inst_info,
            language=payload.language,
            stream=True,
            waiting_for_agent=waiting_for_agent,
            availability_note=avail_note,
            visitor_name=visitor_name,
            portal_scope=portal_scope,
            public_facts=public_facts,
            partner_id=resolved_pid,
        ):
            if ev.get("type") == "text":
                chunks.append(ev.get("content") or "")
                yield f"data: {json.dumps(ev)}\n\n"
            elif ev.get("type") == "done":
                meta_done = ev

        ai_text = "".join(chunks).strip()
        quick_actions = _enrich_ai_quick_actions(
            quick_actions,
            question=ai_ctx["clean_text"],
            ai_text=ai_text,
            kb_chunks=kb_chunks,
            waiting_for_agent=waiting_for_agent,
        )
        kb_sources = [{"id": str(k["id"]), "title": k.get("title"), "content_type": k.get("content_type")} for k in kb_chunks]
        ai_msg = await call_sp(
            "fn_lc_save_ai_message",
            "%s::UUID, %s::UUID, %s, %s, %s::JSONB, %s::JSONB, %s, %s::INT, %s::INT, %s::INT, %s::BOOLEAN",
            (
                conversation_id,
                institute_id,
                ai_cfg.get("assistant_name") or "EduAI",
                ai_text,
                json.dumps(quick_actions),
                json.dumps(kb_sources),
                meta_done.get("model_used"),
                int(meta_done.get("prompt_tokens", 0) or 0),
                int(meta_done.get("completion_tokens", 0) or 0),
                int(meta_done.get("latency_ms", 0) or 0),
                False,
            ),
        )
        await live_chat_ws_manager.broadcast_conversation(conversation_id, {"type": "new_message", "message": ai_msg})
        yield f"data: {json.dumps({'type': 'ai_message', 'message': ai_msg, **meta_done})}\n\n"

    return StreamingResponse(_sse(), media_type="text/event-stream")


@router.post("/public/conversations/{conversation_id}/handover")
async def request_public_human_handover(conversation_id: str, payload: PublicHandoverPayload):
    conv = await _verify_visitor_conversation(conversation_id, payload.session_token)
    institute_id = str(conv["institute_id"]) if conv.get("institute_id") else None
    partner_id = str(conv["partner_id"]) if conv.get("partner_id") else None
    scope_id = institute_id or partner_id
    chat_ctx = await call_sp("fn_lc_get_ai_chat_context", "%s::UUID, %s::UUID, 24", (conversation_id, institute_id)) or {}
    hist = chat_ctx.get("history") or []
    ai_summary = await _run_public_support_summary(hist)

    if not scope_id:
        notice_msg = "Our partner desk handles specialized requests via formal enquiry tickets so the right specialist responds promptly. Please submit an enquiry on our Contact page!"
        offline_res = {
            "success": True,
            "support_available": False,
            "availability": {"support_available": False, "availability_status": "ONLINE", "availability_reason": notice_msg},
            "handover_status": "SUPPORT_UNAVAILABLE",
            "reference_number": conv["reference_number"],
            "system_message": notice_msg,
            "ai_summary": ai_summary,
        }
        await live_chat_ws_manager.broadcast_conversation(conversation_id, {"type": "handover_status", "data": offline_res})
        return offline_res

    avail = await (_evaluate_support_availability(institute_id) if institute_id else _evaluate_partner_support_availability(partner_id))
    if not avail["support_available"]:
        notice_msg = avail["availability_reason"]
        sys_msg = await call_sp(
            "fn_lc_set_handover_unavailable",
            "%s::UUID, %s::UUID, %s, %s, %s::JSONB, %s",
            (conversation_id, institute_id, payload.category_code, payload.department_code, json.dumps(ai_summary), notice_msg),
        )
        offline_res = {
            "success": True,
            "support_available": False,
            "availability": avail,
            "handover_status": "SUPPORT_UNAVAILABLE",
            "reference_number": conv["reference_number"],
            "system_message": notice_msg,
            "ai_summary": ai_summary,
        }
        await live_chat_ws_manager.broadcast_conversation(
            conversation_id,
            {"type": "handover_status", "data": offline_res},
        )
        await live_chat_ws_manager.broadcast_conversation(
            conversation_id,
            {"type": "new_message", "message": sys_msg},
        )
        await live_chat_ws_manager.broadcast_inbox(scope_id, {"type": "inbox_refresh", "conversation_id": conversation_id})
        return offline_res

    sp_payload = {
        "full_name": payload.full_name,
        "email": payload.email,
        "mobile_number": payload.mobile_number,
        "category_code": payload.category_code,
        "department_code": payload.department_code,
        "ai_summary": ai_summary,
    }
    res = await call_sp(
        "fn_lc_request_human_handover",
        "%s::UUID, %s, %s::JSONB",
        (conversation_id, payload.session_token, json.dumps(sp_payload)),
    ) or {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Handover failed")

    friendly_wait_msg = "Agents will be available soon. In the meantime, if you have any questions, you can ask me!"
    res["system_message"] = friendly_wait_msg

    ring_timeout_sec = int(avail.get("ring_timeout_seconds") or 300)
    target_ids: List[str] = list(avail.get("selected_agent_ids") or [])
    assigned_id = str(res["assigned_agent_id"]) if res.get("assigned_agent_id") else None
    if not avail.get("ring_all_selected_agents", True) and assigned_id:
        target_ids = [assigned_id]
    elif assigned_id and assigned_id not in target_ids:
        target_ids.append(assigned_id)

    ring_info = await call_sp(
        "fn_lc_start_conversation_ring",
        "%s::UUID, %s::INT, %s::UUID[], %s",
        (conversation_id, ring_timeout_sec, target_ids, friendly_wait_msg),
    ) or {}
    ring_started_iso = ring_info.get("ring_started_at")
    ring_expires_iso = ring_info.get("ring_expires_at")

    visitor_name = (
        (payload.full_name or "").strip()
        or (conv.get("visitor_full_name") or "").strip()
        or conv.get("anonymous_code")
        or "Website Visitor"
    )
    visitor_contact = (
        (payload.mobile_number or "").strip()
        or (payload.email or "").strip()
        or (conv.get("visitor_mobile") or "").strip()
        or (conv.get("visitor_email") or "").strip()
    )

    if institute_id:
        notify_targets = target_ids if target_ids else ([assigned_id] if assigned_id else [None])
        for tid in notify_targets:
            await _notify_agents_in_app(
                institute_id,
                f"Incoming Live Chat Ring [{res['reference_number']}]",
                f"{visitor_name} requested a live support agent. EduAI is keeping them engaged while ringing.",
                conversation_id,
                target_agent_id=tid,
            )
    elif partner_id:
        notify_targets = target_ids if target_ids else ([assigned_id] if assigned_id else [])
        for tid in notify_targets[:5]:
            try:
                await exec_sql(
                    """
                    INSERT INTO public.notifications (
                        partner_id, user_id, title, body, message, type, category,
                        reference_id, reference_type, action_url, portal_scope, priority, status
                    )
                    VALUES (%s::UUID, %s::UUID, %s, %s, %s, 'live_chat_handover', 'LIVE_CHAT', %s::UUID, 'live_chat_conversation', %s, 'partner', 'high', 'New');
                    """,
                    (
                        partner_id,
                        tid,
                        f"Incoming Live Chat Ring [{res['reference_number']}]",
                        f"{visitor_name} requested a live partner advisor.",
                        f"{visitor_name} requested a live partner advisor.",
                        conversation_id,
                        f"/platform/live-chat?conversation_id={conversation_id}",
                    ),
                    fetch=False,
                )
            except Exception:
                pass

    enriched_res = {
        **res,
        "support_available": True,
        "availability": avail,
        "ring_status": "RINGING",
        "ring_started_at": ring_started_iso,
        "ring_expires_at": ring_expires_iso,
        "ring_timeout_seconds": ring_timeout_sec,
        "target_agent_ids": target_ids,
        "ai_summary": ai_summary,
    }
    await live_chat_ws_manager.broadcast_inbox(
        scope_id,
        {
            "type": "handover_ring_start",
            "conversation_id": str(conversation_id),
            "reference_number": res.get("reference_number") or conv["reference_number"],
            "visitor_name": visitor_name,
            "visitor_contact": visitor_contact,
            "source_page": conv.get("source_page") or "/",
            "ai_summary": ai_summary,
            "ring_status": "RINGING",
            "ring_started_at": ring_started_iso,
            "ring_expires_at": ring_expires_iso,
            "ring_timeout_seconds": ring_timeout_sec,
            "target_agent_ids": target_ids,
        },
    )
    await live_chat_ws_manager.broadcast_conversation(
        conversation_id,
        {"type": "handover_status", "data": enriched_res},
    )
    await live_chat_ws_manager.broadcast_inbox(scope_id, {"type": "inbox_refresh", "conversation_id": conversation_id})
    asyncio.create_task(_schedule_ring_timeout(conversation_id, scope_id, ring_timeout_sec))

    return enriched_res


@router.post("/public/conversations/{conversation_id}/feedback")
async def submit_public_chat_feedback(conversation_id: str, payload: PublicFeedbackPayload):
    conv = await _verify_visitor_conversation(conversation_id, payload.session_token)
    fb = None
    if payload.message_id and payload.feedback:
        fb = payload.feedback.upper()
        if fb not in ("HELPFUL", "NOT_HELPFUL"):
            raise HTTPException(status_code=400, detail="feedback must be HELPFUL or NOT_HELPFUL")
    if payload.csat_rating is not None and (payload.csat_rating < 1 or payload.csat_rating > 5):
        raise HTTPException(status_code=400, detail="csat_rating must be 1..5")
    if fb or payload.csat_rating is not None:
        await call_sp(
            "fn_lc_submit_feedback",
            "%s::UUID, %s::UUID, %s, %s::INT, %s",
            (conversation_id, payload.message_id, fb, payload.csat_rating, payload.csat_comment),
        )
    return {"success": True, "conversation_id": str(conv["id"])}


@router.post("/public/conversations/{conversation_id}/convert-enquiry")
async def public_convert_chat_to_enquiry(conversation_id: str, payload: ConvertEnquiryPayload):
    if not payload.session_token:
        raise HTTPException(status_code=403, detail="session_token required")
    conv = await _verify_visitor_conversation(conversation_id, payload.session_token)
    res = await call_sp(
        "fn_lc_convert_to_contact_enquiry",
        "%s::UUID, %s::UUID, NULL, %s::JSONB",
        (conversation_id, str(conv["institute_id"]), json.dumps(payload.model_dump(exclude={"session_token"}))),
    ) or {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Conversion failed")

    if not res.get("already_linked") and payload.email:
        await _enqueue_contact_email(
            institute_id=str(conv["institute_id"]),
            actor_id=None,
            recipient_name=payload.full_name or conv.get("visitor_full_name") or "Visitor",
            recipient_email=payload.email,
            subject=f"We received your enquiry [{res.get('reference_number')}]",
            body_text=f"Thank you for contacting support. Your Live Chat session {conv['reference_number']} has been logged as formal Contact Enquiry {res.get('reference_number')}.",
            message_type="CONTACT_AUTO_ACK",
            reference_id=str(res.get("query_id")),
        )
    return res


@router.get("/attachments/{attachment_id}/download")
async def download_live_chat_attachment(
    attachment_id: str,
    session_token: Optional[str] = Query(None),
    user=Depends(get_current_user_optional),
):
    att = await call_sp("fn_lc_get_attachment_for_download", "%s::UUID", (attachment_id,))
    if not att:
        raise HTTPException(status_code=404, detail="Attachment not found")
    if user:
        _check_lc_permission(user, "live_chat.view")
    elif not session_token or att.get("session_token") != session_token.strip():
        raise HTTPException(status_code=403, detail="Unauthorized attachment access")

    p = Path(att["storage_path"])
    if not p.exists():
        raise HTTPException(status_code=404, detail="File not found on disk")
    return FileResponse(path=str(p), filename=att["original_filename"], media_type=att["mime_type"])


# ============================================================================
# ADMIN LIVE CHAT & AI SUPPORT DASHBOARD ENDPOINTS
# ============================================================================
@router.get("/admin/lookups")
async def get_admin_lc_lookups(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_institute = await _resolve_effective_institute_or_default(user)
    res = await call_sp("fn_lc_admin_get_lookups", "%s::UUID", (eff_institute,)) or {"success": True}
    try:
        from app.agents.router import list_available_ai_models
        dyn_models = list_available_ai_models(partner_id=_resolve_partner_scope_id(user))
        db_models = list(res.get("ai_models") or [])
        seen = {str(m.get("model_name") or "") for m in db_models if isinstance(m, dict)}
        merged = list(db_models)
        for dm in dyn_models:
            if dm["model_name"] not in seen:
                merged.append(dm)
                seen.add(dm["model_name"])
        res["ai_models"] = merged
    except Exception:
        pass
    return res


@router.get("/admin/active-rings")
async def get_admin_active_rings(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    agent_id = str(user.get("profile_id") or user["id"])
    res = await call_sp("fn_lc_admin_get_active_rings", "%s::UUID, %s::UUID, %s::UUID", (eff_institute, agent_id, eff_partner)) or {}
    scope_id = eff_institute or eff_partner
    if scope_id:
        for ex_id in res.get("expired_ids") or []:
            await live_chat_ws_manager.broadcast_inbox(
                scope_id,
                {"type": "handover_ring_stop", "conversation_id": str(ex_id), "reason": "timeout"},
            )
    return {"success": True, "rings": res.get("rings") or []}


@router.get("/admin/conversations")
async def list_admin_conversations(
    tab: str = Query("ALL"),
    status: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(15, ge=1, le=100),
    sort_by: Optional[str] = Query("last_activity_at"),
    sort_dir: str = Query("DESC"),
    sort_order: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    _check_lc_permission(user, "live_chat.view")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    eff_dir = "ASC" if (sort_order or sort_dir or "DESC").strip().upper() == "ASC" else "DESC"
    res = await call_sp(
        "fn_lc_admin_get_inbox",
        "%s::UUID, %s::UUID, %s, %s::JSONB",
        (eff_institute, str(user["id"]), user.get("role") or "", json.dumps({
            "tab": tab, "status": status, "priority": priority, "search": search,
            "page": page, "page_size": page_size, "sort_by": sort_by or "last_activity_at",
            "sort_dir": eff_dir,
            **({"partner_id": eff_partner} if eff_partner else {}),
        })),
    )
    return res or {"success": True, "kpis": {}, "data": [], "total": 0}


@router.get("/admin/conversations/{conversation_id}")
async def get_admin_conversation_detail(conversation_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    res = await call_sp("fn_lc_admin_get_detail", "%s::UUID, %s::UUID, %s::UUID", (conversation_id, eff_institute, eff_partner)) or {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Conversation not found")

    await call_sp("fn_lc_admin_mark_conversation_read", "%s::UUID", (conversation_id,))
    return res


@router.post("/admin/conversations/{conversation_id}/accept")
async def accept_agent_handover(conversation_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    agent_id = str(user.get("profile_id") or user["id"])
    agent_name = await _resolve_agent_name(user)
    res = await call_sp("fn_lc_admin_accept_handover", "%s::UUID, %s::UUID, %s", (conversation_id, agent_id, agent_name)) or {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Conversation not found")
    broadcast_scope = await _resolve_conv_broadcast_scope(conversation_id, res)
    sys_msg = res["message"]

    await live_chat_ws_manager.broadcast_inbox(
        broadcast_scope,
        {
            "type": "handover_ring_stop",
            "conversation_id": str(conversation_id),
            "reason": "accepted",
            "accepted_by_id": agent_id,
            "accepted_by_name": agent_name,
        },
    )
    await live_chat_ws_manager.broadcast_conversation(
        conversation_id,
        {"type": "agent_joined", "agent_name": agent_name, "message": sys_msg},
    )
    await live_chat_ws_manager.broadcast_inbox(broadcast_scope, {"type": "inbox_refresh", "conversation_id": conversation_id})
    if res.get("institute_id"):
        await _write_lc_audit_log(
            str(res["institute_id"]), user, "AGENT_ACCEPT_CHAT", f"{agent_name} accepted live chat",
            "live_chat_conversations", str(res.get("reference_number") or conversation_id),
            {"conversation_id": conversation_id},
        )
    return {"success": True, "handover_status": "AGENT_JOINED", "agent_name": agent_name, "message": sys_msg}


@router.post("/admin/conversations/{conversation_id}/handover-ai")
async def handover_conversation_to_ai(
    conversation_id: str,
    payload: Optional[Dict[str, Any]] = None,
    user=Depends(get_current_user),
):
    perms = user.get("permissions") or []
    if "*" not in perms and "live_chat.handover_ai" not in perms:
        _check_lc_permission(user, "live_chat.reply")

    actor_id = str(user["id"])
    agent_name = await _resolve_agent_name(user)
    reason = str((payload or {}).get("reason") or "").strip() or "Handed back to AI Assistant by support agent"
    res = await call_sp("fn_lc_admin_handover_to_ai", "%s::UUID, %s::UUID, %s, %s", (conversation_id, actor_id, agent_name, reason)) or {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Conversation not found")

    institute_id = str(res["institute_id"]) if res.get("institute_id") else None
    partner_id = str(res["partner_id"]) if res.get("partner_id") else None
    broadcast_scope = await _resolve_conv_broadcast_scope(conversation_id, res)
    assistant_name = res.get("assistant_name") or "EduAI"
    sys_msg = res["message"]

    await live_chat_ws_manager.broadcast_inbox(
        broadcast_scope,
        {
            "type": "handover_ring_stop",
            "conversation_id": str(conversation_id),
            "reason": "handover_to_ai",
            "accepted_by_id": actor_id,
            "accepted_by_name": agent_name,
        },
    )
    await live_chat_ws_manager.broadcast_conversation(
        conversation_id,
        {
            "type": "handover_status",
            "data": {
                "handover_status": "AI_ACTIVE",
                "mode": "HYBRID",
                "assistant_name": assistant_name,
            },
        },
    )
    await live_chat_ws_manager.broadcast_conversation(
        conversation_id,
        {"type": "new_message", "message": sys_msg},
    )

    try:
        from app.services.langchain_agent import generate_handover_to_ai_greeting
        chat_ctx = await call_sp("fn_lc_get_ai_chat_context", "%s::UUID, %s::UUID, 24", (conversation_id, institute_id)) or {}
        conv_row = await exec_sql(
            "SELECT v.full_name AS visitor_name FROM public.live_chat_conversations c JOIN public.live_chat_visitors v ON v.id = c.visitor_id WHERE c.id = %s::uuid LIMIT 1;",
            (conversation_id,),
        )
        v_name = str((conv_row[0] if conv_row else {}).get("visitor_name") or "")
        hist = chat_ctx.get("history") or []
        inst_info = chat_ctx.get("institution") or {"name": "EduSHAMIIT", "support_email": "", "support_phone": ""}
        ai_cfg: Dict[str, Any] = {}
        if institute_id:
            cfg_ctx = await call_sp("fn_lc_get_availability_context", "%s::UUID", (institute_id,)) or {}
            ai_cfg = (cfg_ctx.get("cfg") or {}).get("ai") or {}
        portal_scope, public_facts, resolved_pid = await _build_edu_public_portal_facts(institute_id, partner_id)
        ai_text, ai_model = await generate_handover_to_ai_greeting(
            history=hist,
            ai_config=ai_cfg,
            institution_info=inst_info,
            visitor_name=v_name,
            agent_name=agent_name,
            portal_scope=portal_scope,
            public_facts=public_facts,
            partner_id=resolved_pid,
        )
        if ai_text:
            ai_msg = await call_sp(
                "fn_lc_save_ai_message",
                "%s::UUID, %s::UUID, %s, %s, %s::JSONB, %s::JSONB, %s, %s::INT, %s::INT, %s::INT, %s::BOOLEAN",
                (conversation_id, institute_id, assistant_name, ai_text, "[]", "[]", ai_model, 0, 0, 0, False),
            )
            await live_chat_ws_manager.broadcast_conversation(conversation_id, {"type": "new_message", "message": ai_msg})
    except Exception as _ai_hb_err:
        logger.warning("Handover-to-AI contextual greeting failed: %s", _ai_hb_err)

    await live_chat_ws_manager.broadcast_inbox(broadcast_scope, {"type": "inbox_refresh", "conversation_id": conversation_id})
    return {
        "success": True,
        "handover_status": "AI_ACTIVE",
        "mode": "HYBRID",
        "assistant_name": assistant_name,
        "message": sys_msg,
    }


@router.post("/admin/conversations/{conversation_id}/reply")
async def post_admin_chat_reply_or_note(conversation_id: str, payload: AgentReplyPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    clean_html = _sanitize_html(payload.body_html) if payload.body_html else None
    plain_text = (payload.body_text or "").strip() or _strip_html(clean_html)
    if not plain_text:
        raise HTTPException(status_code=422, detail="Message text cannot be empty")

    agent_id = str(user.get("profile_id") or user["id"])
    agent_name = await _resolve_agent_name(user)
    res = await call_sp(
        "fn_lc_admin_add_reply_or_note",
        "%s::UUID, %s::UUID, %s, %s, %s, %s::BOOLEAN, %s::BOOLEAN",
        (conversation_id, agent_id, agent_name, plain_text, clean_html, payload.is_internal, payload.mark_resolved),
    ) or {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Conversation not found")

    broadcast_scope = await _resolve_conv_broadcast_scope(conversation_id, res)
    msg = res["message"]
    if res.get("stopped_ring"):
        await live_chat_ws_manager.broadcast_inbox(
            broadcast_scope,
            {
                "type": "handover_ring_stop",
                "conversation_id": str(conversation_id),
                "reason": "accepted",
                "accepted_by_id": agent_id,
                "accepted_by_name": agent_name,
            },
        )

    await live_chat_ws_manager.broadcast_conversation(
        conversation_id,
        {"type": "new_message", "message": msg},
        include_visitor=not payload.is_internal,
    )
    await live_chat_ws_manager.broadcast_inbox(broadcast_scope, {"type": "inbox_refresh", "conversation_id": conversation_id})
    return {"success": True, "message": msg}


@router.post("/admin/conversations/{conversation_id}/ai-suggest")
async def get_admin_ai_suggested_reply(conversation_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    eff_institute = _resolve_institute_id(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    ctx = await call_sp("fn_lc_admin_get_ai_suggest_context", "%s::UUID", (conversation_id,)) or {"success": False}
    if not ctx.get("success"):
        raise HTTPException(status_code=404, detail=ctx.get("error") or "Conversation not found")
    msgs = ctx.get("messages") or []
    last_vis = next((m.get("body_text") or "" for m in reversed(msgs) if m.get("sender_type") == "VISITOR"), "")
    kb_chunks = await call_sp(
        "fn_lc_public_search_knowledge",
        "%s::UUID, %s, 3, %s::UUID, %s",
        (eff_institute, last_vis, eff_partner, "partner" if (not eff_institute and eff_partner) else "institute"),
    ) or []

    suggestion = await _run_agent_reply_suggestion(
        messages=msgs,
        knowledge_chunks=kb_chunks,
        visitor_name=ctx.get("visitor_name") or "Visitor",
    )
    return {"success": True, "suggested_reply": suggestion, "ai_generated": True}


@router.patch("/admin/conversations/{conversation_id}/assign")
async def assign_or_transfer_conversation(conversation_id: str, payload: ConversationAssignPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.assign")
    res = await call_sp(
        "fn_lc_admin_assign_conversation",
        "%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s",
        (conversation_id, payload.assigned_agent_id, payload.assigned_team_id, str(user["id"]), payload.reason),
    ) or {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Conversation not found")
    await live_chat_ws_manager.broadcast_inbox(str(res["institute_id"]), {"type": "inbox_refresh", "conversation_id": conversation_id})
    return {"success": True, "assigned_agent_name": res.get("assigned_agent_name")}


@router.patch("/admin/conversations/{conversation_id}/status")
async def update_conversation_status(conversation_id: str, payload: ConversationStatusPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    res = await call_sp(
        "fn_lc_admin_update_conversation_status",
        "%s::UUID, %s, %s, %s, %s",
        (conversation_id, payload.status, payload.priority, payload.category_code, payload.department_code),
    ) or {}
    if res.get("stopped_ring") and res.get("institute_id"):
        await live_chat_ws_manager.broadcast_inbox(
            str(res["institute_id"]),
            {"type": "handover_ring_stop", "conversation_id": str(conversation_id), "reason": (payload.status or "closed").lower()},
        )
    return {"success": True}


@router.patch("/admin/conversations/{conversation_id}/summary")
async def verify_edit_ai_summary(conversation_id: str, payload: SummaryUpdatePayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    await call_sp(
        "fn_lc_admin_update_summary",
        "%s::UUID, %s::JSONB, %s::BOOLEAN",
        (conversation_id, json.dumps(payload.ai_summary), payload.verified),
    )
    return {"success": True}


@router.post("/admin/conversations/{conversation_id}/convert-enquiry")
async def admin_convert_chat_to_enquiry(conversation_id: str, payload: ConvertEnquiryPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    eff_institute = _resolve_institute_id(user)
    res = await call_sp(
        "fn_lc_convert_to_contact_enquiry",
        "%s::UUID, %s::UUID, %s::UUID, %s::JSONB",
        (conversation_id, eff_institute, str(user["id"]), json.dumps(payload.model_dump(exclude={"session_token"}))),
    ) or {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Conversion failed")
    return res


@router.post("/admin/visitors/{visitor_id}/block")
async def block_unblock_visitor(visitor_id: str, payload: Dict[str, Any], user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.block_visitor")
    blocked = bool(payload.get("is_blocked", True))
    res = await call_sp("fn_lc_admin_toggle_visitor_block", "%s::UUID, %s::BOOLEAN", (visitor_id, blocked)) or {}
    if res.get("found"):
        await _write_lc_audit_log(
            str(res["institute_id"]) if res.get("institute_id") else None,
            user,
            "VISITOR_BLOCK" if blocked else "VISITOR_UNBLOCK",
            "Blocked visitor session" if blocked else "Unblocked visitor session",
            "live_chat_visitors",
            str(res.get("visitor_label") or visitor_id),
            {"visitor_id": visitor_id, "is_blocked": blocked},
        )
    return {"success": True, "is_blocked": blocked}


# ============================================================================
# VISITORS, AGENTS & TEAMS, CANNED RESPONSES, KNOWLEDGE BASE, AUTOMATION, CONFIG
# ============================================================================
@router.get("/admin/visitors")
async def list_admin_visitors(
    sort_by: Optional[str] = Query("last_seen_at"),
    sort_dir: str = Query("DESC"),
    sort_order: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    _check_lc_permission(user, "live_chat.view")
    eff_institute = _resolve_institute_id(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    eff_dir = "ASC" if (sort_order or sort_dir or "DESC").strip().upper() == "ASC" else "DESC"
    data = await call_sp(
        "fn_lc_admin_list_visitors",
        "%s::UUID, %s, %s, %s::UUID",
        (eff_institute, sort_by or "last_seen_at", eff_dir, eff_partner),
    ) or []
    return {"success": True, "data": data}


@router.get("/admin/agents")
async def list_admin_agents_and_teams(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_institute = await _resolve_effective_institute_or_default(user)
    return await call_sp("fn_lc_admin_get_agents_and_teams", "%s::UUID", (eff_institute,)) or {"success": True}


@router.post("/admin/agents/bulk")
async def bulk_manage_agents(payload: AgentBulkPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_agents")
    eff_institute = await _resolve_effective_institute_or_default(user)
    res = await call_sp(
        "fn_lc_admin_bulk_manage_agents",
        "%s::UUID, %s::UUID[], %s, %s::BOOLEAN, %s, %s::INT, %s::JSONB, %s::BOOLEAN",
        (
            eff_institute,
            payload.profile_ids,
            payload.action,
            payload.is_enabled,
            payload.availability,
            payload.max_concurrent_chats,
            json.dumps(payload.departments),
            payload.remove_from_teams,
        ),
    ) or {"success": True, "updated": 0}
    act = str(res.get("action") or payload.action or "ASSIGN").upper()
    if payload.profile_ids:
        await _write_lc_audit_log(
            eff_institute,
            user,
            f"AGENTS_BULK_{act}",
            f"Bulk {act.lower()} for {len(payload.profile_ids)} staff member(s)",
            "live_chat_agent_profiles",
            None,
            {"action": act, "count": len(payload.profile_ids)},
        )
    return {"success": True, "updated": int(res.get("updated") or 0)}


@router.post("/admin/agents/{profile_id}")
async def update_agent_profile(profile_id: str, payload: AgentProfilePayload, user=Depends(get_current_user)):
    eff_institute = await _resolve_effective_institute_or_default(user)
    if str(user["id"]) != profile_id:
        _check_lc_permission(user, "live_chat.manage_agents")
    data = await call_sp(
        "fn_lc_admin_upsert_agent_profile",
        "%s::UUID, %s::UUID, %s, %s::BOOLEAN, %s::INT, %s::JSONB",
        (eff_institute, profile_id, payload.availability, payload.is_enabled, payload.max_concurrent_chats, json.dumps(payload.departments)),
    )
    await _write_lc_audit_log(
        eff_institute,
        user,
        "AGENT_PROFILE_UPDATE",
        f"Updated responder profile ({payload.availability}, bell={'ON' if payload.is_enabled else 'OFF'})",
        "live_chat_agent_profiles",
        profile_id,
        payload.model_dump(),
    )
    return {"success": True, "data": data}


@router.delete("/admin/agents/{profile_id}")
async def remove_agent_from_roster(
    profile_id: str,
    remove_from_teams: bool = Query(True),
    user=Depends(get_current_user),
):
    _check_lc_permission(user, "live_chat.manage_agents")
    eff_institute = await _resolve_effective_institute_or_default(user)
    await call_sp(
        "fn_lc_admin_remove_agent_from_roster",
        "%s::UUID, %s::UUID, %s::BOOLEAN",
        (eff_institute, profile_id, remove_from_teams),
    )
    await _write_lc_audit_log(
        eff_institute,
        user,
        "AGENT_UNASSIGNED",
        "Removed staff member from Live Chat responder roster",
        "live_chat_agent_profiles",
        profile_id,
        {"remove_from_teams": remove_from_teams},
    )
    return {"success": True}


@router.post("/admin/teams")
async def save_live_chat_team(payload: TeamPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_agents")
    eff_institute = await _resolve_effective_institute_or_default(user)
    if not eff_institute:
        raise HTTPException(status_code=400, detail="Institute context required")
    data = await call_sp(
        "fn_lc_admin_save_team",
        "%s::UUID, %s::UUID, %s::JSONB",
        (eff_institute, str(user["id"]), json.dumps(payload.model_dump())),
    )
    await _write_lc_audit_log(
        eff_institute,
        user,
        "TEAM_SAVE",
        f"Saved support team '{payload.team_name.strip()}' ({len(payload.member_ids)} members)",
        "live_chat_teams",
        str((data or {}).get("id") or ""),
        {"department_code": payload.department_code, "member_count": len(payload.member_ids)},
    )
    return {"success": True, "data": data}


@router.delete("/admin/teams/{team_id}")
async def delete_live_chat_team(team_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_agents")
    eff_institute = await _resolve_effective_institute_or_default(user)
    await call_sp("fn_lc_admin_delete_team", "%s::UUID, %s::UUID", (eff_institute, team_id))
    await _write_lc_audit_log(eff_institute, user, "TEAM_DELETED", "Deleted support team", "live_chat_teams", team_id)
    return {"success": True}


@router.delete("/admin/teams/{team_id}/members/{profile_id}")
async def remove_team_member(team_id: str, profile_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_agents")
    eff_institute = await _resolve_effective_institute_or_default(user)
    await call_sp(
        "fn_lc_admin_remove_team_member",
        "%s::UUID, %s::UUID, %s::UUID",
        (eff_institute, team_id, profile_id),
    )
    await _write_lc_audit_log(
        eff_institute,
        user,
        "TEAM_MEMBER_REMOVED",
        "Removed member from support team",
        "live_chat_team_members",
        f"{team_id}:{profile_id}",
    )
    return {"success": True}


@router.get("/admin/canned-responses")
async def list_canned_responses(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_institute = _resolve_institute_id(user)
    data = await call_sp("fn_lc_admin_list_canned_responses", "%s::UUID", (eff_institute,)) or []
    return {"success": True, "data": data}


@router.post("/admin/canned-responses")
@router.put("/admin/canned-responses/{template_id}")
async def save_canned_response(payload: CannedTemplatePayload, template_id: Optional[str] = None, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    eff_institute = await _resolve_effective_institute_or_default(user)
    body = payload.model_dump()
    if template_id:
        body["id"] = template_id
    data = await call_sp(
        "fn_lc_admin_save_canned_response",
        "%s::UUID, %s::UUID, %s::JSONB",
        (eff_institute, str(user["id"]), json.dumps(body)),
    )
    await _write_lc_audit_log(
        eff_institute, user, "CANNED_RESPONSE_SAVE",
        f"Saved canned response {payload.template_name.strip()}",
        "live_chat_canned_responses", payload.template_code.strip().upper(),
        {"subject": payload.subject, "is_active": payload.is_active},
    )
    return {"success": True, "data": data}


@router.delete("/admin/canned-responses/{template_id}")
async def delete_canned_response(template_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_settings")
    eff_institute = await _resolve_effective_institute_or_default(user)
    await call_sp("fn_lc_admin_delete_canned_response", "%s::UUID", (template_id,))
    await _write_lc_audit_log(eff_institute, user, "CANNED_RESPONSE_DELETE", "Deleted canned response", "live_chat_canned_responses", template_id)
    return {"success": True}


@router.get("/admin/knowledge-base")
async def list_knowledge_base_articles(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_institute = _resolve_institute_id(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    portal_scope = "institute" if eff_institute else "partner"
    data = await call_sp(
        "fn_lc_admin_list_knowledge_base",
        "%s::UUID, %s::UUID",
        (eff_institute, eff_partner),
    ) or []
    return {"success": True, "data": data, "portal_scope": portal_scope}


@router.post("/admin/knowledge-base")
@router.put("/admin/knowledge-base/{kb_id}")
async def save_knowledge_base_article(payload: KnowledgeArticlePayload, kb_id: Optional[str] = None, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_kb")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    portal_scope = "institute" if eff_institute else "partner"
    body = payload.model_dump()
    if kb_id:
        body["id"] = kb_id
    body["portal_scope"] = body.get("portal_scope") or portal_scope
    data = await call_sp(
        "fn_lc_admin_save_knowledge_article",
        "%s::UUID, %s::UUID, %s::JSONB, %s::UUID, %s",
        (eff_institute, str(user["id"]), json.dumps(body), eff_partner, portal_scope),
    )
    await _write_lc_audit_log(
        eff_institute, user, "KNOWLEDGE_BASE_SAVE",
        f"Saved KB article '{payload.title.strip()}'",
        "knowledge_base", str((data or {}).get("id") or ""),
        {"content_type": payload.content_type, "status": payload.status, "is_public": payload.is_public, "portal_scope": portal_scope},
    )
    return {"success": True, "data": data}


@router.post("/admin/knowledge-base/seed-recommended")
async def seed_recommended_knowledge_base(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_kb")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    portal_scope = "institute" if eff_institute else "partner"
    res = await call_sp(
        "fn_lc_admin_seed_recommended_kb",
        "%s::UUID, %s::UUID, %s, %s::UUID",
        (eff_institute, eff_partner, portal_scope, str(user["id"])),
    ) or {"success": True, "portal_scope": portal_scope, "added_count": 0}
    await _write_lc_audit_log(
        eff_institute, user, "KNOWLEDGE_BASE_SEED_PACK",
        f"Loaded {portal_scope} recommended KB starter pack (+{res.get('added_count', 0)} articles)",
        "knowledge_base", f"{portal_scope}_pack",
    )
    return res


@router.post("/admin/knowledge-base/bulk-action")
async def bulk_action_knowledge_base(payload: KnowledgeBulkActionPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_kb")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    ids = [str(x).strip() for x in (payload.ids or []) if str(x).strip()]
    action = (payload.action or "").strip().lower()
    if not ids:
        return {"success": True, "updated": 0}
    scope_clause = (
        "(institute_id = %s::uuid)" if eff_institute
        else "(institute_id IS NULL AND partner_id = %s::uuid)" if eff_partner
        else "(institute_id IS NULL AND partner_id IS NULL)"
    )
    scope_params = (eff_institute,) if eff_institute else ((eff_partner,) if eff_partner else ())
    if action == "delete":
        await exec_sql(
            f"DELETE FROM public.knowledge_base WHERE id = ANY(%s::uuid[]) AND {scope_clause};",
            (ids, *scope_params),
            fetch=False,
        )
    elif action == "publish":
        await exec_sql(
            f"UPDATE public.knowledge_base SET status = 'PUBLISHED', updated_by = %s::uuid, updated_at = NOW() WHERE id = ANY(%s::uuid[]) AND {scope_clause};",
            (str(user["id"]), ids, *scope_params),
            fetch=False,
        )
    elif action == "draft":
        await exec_sql(
            f"UPDATE public.knowledge_base SET status = 'DRAFT', updated_by = %s::uuid, updated_at = NOW() WHERE id = ANY(%s::uuid[]) AND {scope_clause};",
            (str(user["id"]), ids, *scope_params),
            fetch=False,
        )
    elif action == "make_public":
        await exec_sql(
            f"UPDATE public.knowledge_base SET is_public = TRUE, updated_by = %s::uuid, updated_at = NOW() WHERE id = ANY(%s::uuid[]) AND {scope_clause};",
            (str(user["id"]), ids, *scope_params),
            fetch=False,
        )
    elif action == "make_private":
        await exec_sql(
            f"UPDATE public.knowledge_base SET is_public = FALSE, updated_by = %s::uuid, updated_at = NOW() WHERE id = ANY(%s::uuid[]) AND {scope_clause};",
            (str(user["id"]), ids, *scope_params),
            fetch=False,
        )
    else:
        raise HTTPException(status_code=400, detail="Unsupported bulk action")
    await _write_lc_audit_log(eff_institute, user, f"KNOWLEDGE_BASE_BULK_{action.upper()}", f"Bulk KB {action} on {len(ids)} article(s)", "knowledge_base", str(len(ids)))
    return {"success": True, "updated": len(ids)}


@router.delete("/admin/knowledge-base/{kb_id}")
async def delete_knowledge_base_article(kb_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_kb")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    await call_sp(
        "fn_lc_admin_delete_knowledge_article",
        "%s::UUID, %s::UUID, %s::UUID",
        (kb_id, eff_institute, eff_partner),
    )
    await _write_lc_audit_log(eff_institute, user, "KNOWLEDGE_BASE_DELETE", "Deleted KB article", "knowledge_base", kb_id)
    return {"success": True}


@router.post("/admin/knowledge-base/test-retrieval")
async def test_public_kb_retrieval(payload: Dict[str, Any], user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_kb")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    portal_scope = "institute" if eff_institute else "partner"
    q = str(payload.get("query") or "")
    matches = await call_sp(
        "fn_lc_public_search_knowledge",
        "%s::UUID, %s, 5, %s::UUID, %s",
        (eff_institute, q, eff_partner, portal_scope),
    ) or []
    ai_preview = None
    used_model = None
    if payload.get("simulate_ai") and q.strip():
        try:
            eff_scope, public_facts, resolved_pid = await _build_edu_public_portal_facts(eff_institute, eff_partner)
            cfg_res = await call_sp("fn_lc_admin_get_config", "%s::UUID, %s::UUID", (eff_institute, eff_partner)) or {}
            ai_cfg = dict((cfg_res.get("draft_config") or {}).get("ai") or {})
            chunks: List[str] = []
            meta_done: Dict[str, Any] = {}
            async for ev in _run_public_support_message(
                question=q,
                institute_id=eff_institute or "",
                history=[],
                knowledge_chunks=matches,
                ai_config=ai_cfg,
                institution_info={"name": "EduSHAMIIT Partner Portal" if eff_scope == "partner" else "Institute Portal"},
                portal_scope=eff_scope,
                public_facts=public_facts,
                partner_id=resolved_pid,
                stream=False,
            ):
                if ev.get("type") == "text":
                    chunks.append(ev.get("content") or "")
                elif ev.get("type") == "done":
                    meta_done = ev
            ai_preview = "".join(chunks).strip()
            used_model = meta_done.get("model_used")
        except Exception:
            ai_preview = None
    return {"success": True, "matches": matches, "portal_scope": portal_scope, "ai_preview": ai_preview, "model_used": used_model}


@router.get("/admin/automation-rules")
async def list_lc_automation_rules(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    data = await call_sp("fn_lc_admin_list_automation_rules", "%s::UUID, %s::UUID", (eff_institute, eff_partner)) or []
    return {"success": True, "data": data}


@router.get("/admin/automation-logs")
async def list_lc_automation_logs(limit: int = Query(50, ge=1, le=200), user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    data = await call_sp("fn_lc_admin_list_automation_logs", "%s::UUID, %s::INT, %s::UUID", (eff_institute, limit, eff_partner)) or []
    return {"success": True, "data": data}


@router.post("/admin/automation-rules/seed-recommended")
async def seed_lc_automation_rules(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_settings")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    res = await call_sp(
        "fn_lc_seed_recommended_automation_rules",
        "%s::UUID, %s::UUID, %s::UUID",
        (eff_institute, str(user["id"]), eff_partner),
    ) or {"success": True, "inserted": 0, "data": []}
    return res


@router.post("/admin/automation-rules")
@router.put("/admin/automation-rules/{rule_id}")
async def save_lc_automation_rule(payload: AutomationRulePayload, rule_id: Optional[str] = None, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_settings")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    body = payload.model_dump()
    if rule_id:
        body["id"] = rule_id
    data = await call_sp(
        "fn_lc_admin_save_automation_rule",
        "%s::UUID, %s::UUID, %s::JSONB, %s::UUID",
        (eff_institute, str(user["id"]), json.dumps(body), eff_partner),
    )
    return {"success": True, "data": data}


@router.delete("/admin/automation-rules/{rule_id}")
async def delete_lc_automation_rule(rule_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_settings")
    await call_sp("fn_lc_admin_delete_automation_rule", "%s::UUID", (rule_id,))
    return {"success": True}


@router.get("/admin/config")
async def get_lc_admin_config(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    return await call_sp("fn_lc_admin_get_config", "%s::UUID, %s::UUID", (eff_institute, eff_partner)) or {
        "success": True, "draft_config": {}, "published_config": {}, "prompt_history": []
    }


@router.put("/admin/config/draft")
async def save_lc_config_draft(payload: Dict[str, Any], user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_widget")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    return await call_sp(
        "fn_lc_admin_save_config_draft",
        "%s::UUID, %s::UUID, %s::JSONB, %s::UUID",
        (eff_institute, str(user["id"]), json.dumps(payload), eff_partner),
    ) or {"success": True}


@router.post("/admin/config/publish")
async def publish_lc_config(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_widget")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    actor_name = await _resolve_agent_name(user)
    res = await call_sp(
        "fn_lc_admin_publish_config",
        "%s::UUID, %s::UUID, %s, %s::UUID",
        (eff_institute, str(user["id"]), actor_name, eff_partner),
    ) or {"success": True, "published_config": {}}
    await _write_lc_audit_log(
        eff_institute,
        user,
        "CONFIG_PUBLISH",
        "Published Live Chat, Routing & Schedule settings",
        "live_chat_configs",
        str(eff_institute or eff_partner or "global"),
    )
    return res


@router.post("/admin/config/revert")
async def revert_lc_config_draft(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_widget")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    return await call_sp(
        "fn_lc_admin_revert_config_draft",
        "%s::UUID, %s::UUID, %s::UUID",
        (eff_institute, str(user["id"]), eff_partner),
    ) or {"success": True, "draft_config": {}}


@router.post("/admin/ai/playground")
async def test_public_ai_playground(payload: AiPlaygroundPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_ai")
    eff_institute = await _resolve_effective_institute_or_default(user)
    eff_partner = _resolve_partner_scope_id(user) if not eff_institute else None
    if not eff_institute and not eff_partner and not (user.get("is_root_platform_owner") or user.get("is_platform_owner")):
        raise HTTPException(status_code=403, detail="Institute or Partner context required")
    cfg_res = await call_sp("fn_lc_admin_get_config", "%s::UUID, %s::UUID", (eff_institute, eff_partner)) or {}
    cfg = cfg_res.get("draft_config") or {}
    ai_cfg = dict(cfg.get("ai") or {})
    if payload.model_name:
        ai_cfg["model_name"] = payload.model_name

    eff_scope, public_facts, resolved_pid = await _build_edu_public_portal_facts(eff_institute, eff_partner)
    kb_chunks = await call_sp(
        "fn_lc_public_search_knowledge",
        "%s::UUID, %s, 4, %s::UUID, %s",
        (eff_institute, payload.question, eff_partner, eff_scope),
    ) or []

    chunks: List[str] = []
    meta_done: Dict[str, Any] = {}
    async for ev in _run_public_support_message(
        question=payload.question,
        institute_id=eff_institute or "",
        history=[],
        knowledge_chunks=kb_chunks,
        ai_config=ai_cfg,
        institution_info={"name": "EduSHAMIIT Partner Portal" if eff_scope == "partner" else "Institute Portal"},
        language=payload.language,
        portal_scope=eff_scope,
        public_facts=public_facts,
        partner_id=resolved_pid,
        stream=False,
    ):
        if ev.get("type") == "text":
            chunks.append(ev.get("content") or "")
        elif ev.get("type") == "done":
            meta_done = ev

    return {
        "success": True,
        "question": payload.question,
        "answer": "".join(chunks).strip(),
        "sources": [{"id": str(k["id"]), "title": k.get("title"), "content_type": k.get("content_type")} for k in kb_chunks],
        **meta_done,
    }


@router.get("/admin/reports")
async def get_lc_reports(
    date_from: Optional[str] = Query(None),
    date_to: Optional[str] = Query(None),
    days: int = Query(14, ge=0, le=365),
    user=Depends(get_current_user),
):
    _check_lc_permission(user, "live_chat.view_reports")
    eff_institute = _resolve_institute_id(user)

    now_local = datetime.now(ZoneInfo("Asia/Kolkata"))
    eff_from = date_from
    eff_to = date_to
    if not eff_from and days > 0:
        start_local = (now_local - timedelta(days=days - 1)).replace(hour=0, minute=0, second=0, microsecond=0)
        eff_from = start_local.astimezone(timezone.utc).isoformat()

    report = await call_sp(
        "fn_lc_admin_get_reports_enriched",
        "%s::UUID, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s::INT",
        (eff_institute, eff_from, eff_to, days),
    )
    return report or {"success": True}


@router.get("/admin/audit-logs")
async def get_lc_audit_logs(
    limit: int = Query(100, ge=1, le=500),
    category: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    _check_lc_permission(user, "live_chat.view_audit")
    eff_institute = _resolve_institute_id(user)
    data = await call_sp(
        "fn_lc_admin_get_audit_logs",
        "%s::UUID, %s::INT, %s",
        (eff_institute, limit, category),
    ) or []
    return {"success": True, "data": data}


@router.get("/admin/export")
async def export_lc_conversations(format: str = Query("csv"), tab: str = Query("ALL"), user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.export")
    eff_institute = _resolve_institute_id(user)
    res = await call_sp(
        "fn_lc_admin_get_inbox",
        "%s::UUID, %s::UUID, %s, %s::JSONB",
        (eff_institute, str(user["id"]), user.get("role") or "", json.dumps({"tab": tab, "page": 1, "page_size": 100})),
    ) or {}
    items = res.get("data", [])
    cols = [
        ("reference_number", "Reference"),
        ("visitor_name", "Visitor"),
        ("visitor_email", "Email"),
        ("mode", "Mode"),
        ("status", "Status"),
        ("handover_status", "Handover"),
        ("priority", "Priority"),
        ("assigned_agent_name", "Agent"),
        ("last_message_preview", "Last Message"),
        ("created_at", "Started At"),
    ]
    if format.lower() == "xlsx":
        import openpyxl
        wb = openpyxl.Workbook()
        ws = wb.active
        ws.title = "Live Chat"
        ws.append([h for _, h in cols])
        for it in items:
            ws.append([str(it.get(k) or "") for k, _ in cols])
        out = io.BytesIO()
        wb.save(out)
        out.seek(0)
        return StreamingResponse(out, media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", headers={"Content-Disposition": "attachment; filename=live_chat_conversations.xlsx"})

    sio = io.StringIO()
    writer = csv.writer(sio)
    writer.writerow([h for _, h in cols])
    for it in items:
        writer.writerow([str(it.get(k) or "") for k, _ in cols])
    return StreamingResponse(io.BytesIO(sio.getvalue().encode("utf-8-sig")), media_type="text/csv", headers={"Content-Disposition": "attachment; filename=live_chat_conversations.csv"})


# ============================================================================
# WEBSOCKET ENDPOINTS (Visitor room + Admin/Agent live inbox)
# ============================================================================
async def _resolve_ws_live_chat_actor(payload: dict) -> Optional[dict]:
    """Hydrate WS caller identically to HTTP get_current_user (supports platform staff & partner/tenant roles)."""
    uid = str(payload.get("sub") or payload.get("user_id") or "").strip()
    if not uid:
        return None
    app_meta = payload.get("app_metadata") if isinstance(payload.get("app_metadata"), dict) else {}
    user_meta = payload.get("user_metadata") if isinstance(payload.get("user_metadata"), dict) else {}
    role = str(payload.get("role") or app_meta.get("role") or user_meta.get("role") or "").lower()
    institute_id = str(payload.get("institute_id") or user_meta.get("institute_id") or app_meta.get("institute_id") or "")
    partner_id = str(payload.get("partner_id") or app_meta.get("partner_id") or user_meta.get("partner_id") or "")
    actor: dict = {
        "id": uid,
        "email": payload.get("email") or user_meta.get("email") or "",
        "role": role,
        "institute_id": institute_id or None,
        "partner_id": partner_id or None,
    }
    try:
        from app.middleware.auth import _enrich_user_profile_context
        await _enrich_user_profile_context(actor, raise_on_inactive=True)
    except HTTPException:
        return None
    except Exception:
        pass

    eff_uid = str(actor.get("id") or uid)
    eff_inst = str(actor.get("institute_id") or "")
    eff_partner = str(actor.get("partner_id") or partner_id or "")
    eff_role = str(actor.get("role") or role).lower()
    if not eff_partner and not eff_inst:
        try:
            info = await call_sp("fn_lc_resolve_institute_and_profile", "%s::UUID", (eff_uid,))
            if info and not info.get("is_platform_user"):
                eff_role = str(info.get("role") or eff_role).lower()
                eff_inst = str(info.get("profile_institute_id") or info.get("institute_id") or eff_inst)
        except Exception:
            pass

    from app.services.rbac_service import get_effective_permissions
    eff = await get_effective_permissions(eff_uid, eff_inst or None, role_name=eff_role or None)
    actor.update({
        **eff,
        "id": eff_uid,
        "role": eff_role,
        "institute_id": eff_inst,
        "home_institute_id": eff_inst,
        "partner_id": eff_partner,
        "is_system_root": bool(eff.get("is_system_root")) or bool(actor.get("is_company_owner")),
        "permissions": list(eff.get("allowed_keys") or []),
        "denied_permissions": list(eff.get("denied_keys") or []),
    })
    return actor


@ws_router.websocket("/api/ws/live-chat/admin/inbox")
async def ws_live_chat_admin_inbox(websocket: WebSocket):
    token = websocket.query_params.get("token")
    if not token:
        await websocket.close(code=4401)
        return
    payload = _decode_ws_jwt(token)
    if not payload:
        await websocket.close(code=4401)
        return
    actor = await _resolve_ws_live_chat_actor(payload)
    if not actor:
        await websocket.close(code=4401)
        return

    from app.services.rbac_service import has_permission
    from app.middleware.auth import is_cross_institution_caller
    role = str(actor.get("role") or "").lower()
    institute_id = str(actor.get("institute_id") or "")
    partner_id = str(actor.get("partner_id") or "")
    if role in ("student", "parent") or not (
        actor.get("is_system_root")
        or actor.get("is_platform_user")
        or partner_id
        or has_permission(actor, "live_chat.view", "live_chat.screen.main.view", "live_chat.manage", "platform.live_chat.crud.read", "platform.tickets.screen.main.view")
    ):
        await websocket.close(code=4403)
        return
    is_cross_inst = is_cross_institution_caller(actor)
    if not is_cross_inst and not institute_id and not partner_id:
        await websocket.close(code=4403)
        return
    inbox_key = "*" if (is_cross_inst and not partner_id) else (institute_id or partner_id)
    await live_chat_ws_manager.connect_inbox(websocket, inbox_key, str(actor["id"]))
    try:
        while True:
            raw = await websocket.receive_text()
            try:
                msg = json.loads(raw)
                if msg.get("type") == "ping":
                    await websocket.send_json({"type": "pong"})
            except Exception:
                pass
    except WebSocketDisconnect:
        live_chat_ws_manager.disconnect_inbox(websocket, inbox_key)


@ws_router.websocket("/api/ws/live-chat/{conversation_id}")
async def ws_live_chat_conversation(conversation_id: str, websocket: WebSocket):
    session_token = websocket.query_params.get("session_token")
    token = websocket.query_params.get("token")

    participant_type = None
    institute_id = ""
    uid = None

    if token:
        payload = _decode_ws_jwt(token)
        if not payload:
            await websocket.close(code=4401)
            return
        actor = await _resolve_ws_live_chat_actor(payload)
        if not actor:
            await websocket.close(code=4401)
            return
        uid = str(actor["id"])
        institute_id = str(actor.get("institute_id") or "")
        partner_id = str(actor.get("partner_id") or "")
        if not uid or (not institute_id and not partner_id):
            await websocket.close(code=4401)
            return
        try:
            from app.services.rbac_service import has_permission
            conv_check = await exec_sql(
                "SELECT institute_id::text, partner_id::text FROM public.live_chat_conversations WHERE id = %s::uuid LIMIT 1;",
                (conversation_id,),
            )
            if not conv_check:
                await websocket.close(code=4403)
                return
            c_inst = str(conv_check[0].get("institute_id") or "")
            c_part = str(conv_check[0].get("partner_id") or "")
            if institute_id and c_inst != institute_id:
                await websocket.close(code=4403)
                return
            if not institute_id and partner_id and c_part != partner_id:
                await websocket.close(code=4403)
                return
            if str(actor.get("role") or "").lower() in ("student", "parent") or not (
                actor.get("is_system_root")
                or actor.get("is_platform_user")
                or partner_id
                or has_permission(actor, "live_chat.view", "live_chat.screen.main.view", "live_chat.manage", "platform.live_chat.crud.read", "platform.tickets.screen.main.view")
            ):
                await websocket.close(code=4403)
                return
        except Exception:
            await websocket.close(code=4403)
            return
        participant_type = "AGENT"
        institute_id = c_inst or c_part or institute_id or partner_id
    elif session_token:
        try:
            conv = await _verify_visitor_conversation(conversation_id, session_token)
            institute_id = str(conv["institute_id"])
            participant_type = "VISITOR"
        except Exception:
            await websocket.close(code=4403)
            return
    else:
        await websocket.close(code=4401)
        return

    await live_chat_ws_manager.connect_conversation(
        websocket, conversation_id, participant_type, institute_id, session_token=session_token, user_id=uid
    )
    try:
        while True:
            raw = await websocket.receive_text()
            try:
                msg = json.loads(raw)
                if msg.get("type") == "ping":
                    await websocket.send_json({"type": "pong"})
                elif msg.get("type") == "typing":
                    await live_chat_ws_manager.broadcast_conversation(
                        conversation_id,
                        {"type": "typing", "sender_type": participant_type, "is_typing": bool(msg.get("is_typing"))},
                    )
            except Exception:
                pass
    except WebSocketDisconnect:
        live_chat_ws_manager.disconnect_conversation(websocket, conversation_id)
