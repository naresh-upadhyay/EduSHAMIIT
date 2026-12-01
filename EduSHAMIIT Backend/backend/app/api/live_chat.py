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

import openpyxl
import psycopg2
from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, Request, UploadFile, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse, StreamingResponse
from psycopg2.extras import RealDictCursor
from pydantic import BaseModel, Field

from app.api.contact import _check_rate_limit, _detect_verified_mime, _enqueue_contact_email, _sanitize_html, _strip_html
from app.config import settings
from app.middleware.auth import get_current_user, get_current_user_optional
from app.services.langchain_agent import (
    generate_agent_reply_suggestion,
    generate_public_support_summary,
    process_public_support_message,
)
from app.services.live_chat_ws import live_chat_ws_manager

logger = logging.getLogger(__name__)
router = APIRouter()
ws_router = APIRouter()

LC_ATTACHMENT_ROOT = Path(os.environ.get("LIVE_CHAT_UPLOAD_DIR", "/app/storage/live_chat_attachments"))
LC_ATTACHMENT_ROOT.mkdir(parents=True, exist_ok=True)


# ============================================================================
# SQL Helper & Permissions
# ============================================================================
async def exec_sql(sql: str, params: tuple = (), fetch: bool = True) -> List[Dict[str, Any]]:
    def _run():
        conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=8)
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(sql, params)
                if fetch and cur.description:
                    rows = cur.fetchall()
                    conn.commit()
                    return [dict(r) for r in rows]
                conn.commit()
                return []
        except Exception as e:
            conn.rollback()
            raise e
        finally:
            conn.close()

    return await asyncio.to_thread(_run)


def _check_lc_permission(user: dict, permission: str):
    role = (user.get("role") or "").lower()
    if role in ("super_admin", "admin", "director", "principal"):
        return
    perms = user.get("permissions") or []
    if "*" in perms or permission in perms:
        return
    if role in ("staff", "hr", "accountant", "support", "support_agent") and permission in (
        "live_chat.view",
        "live_chat.reply",
        "live_chat.handover_ai",
        "live_chat.manage_kb",
    ):
        return
    raise HTTPException(status_code=403, detail=f"Missing required permission: {permission}")


def _resolve_school_id(user: Optional[dict], requested: Optional[str] = None) -> Optional[str]:
    if requested:
        return requested
    if user:
        if user.get("effective_school_id"):
            return str(user["effective_school_id"])
        if user.get("school_id"):
            return str(user["school_id"])
    return None


async def _resolve_effective_school_or_default(user: Optional[dict], requested: Optional[str] = None) -> Optional[str]:
    sid = _resolve_school_id(user, requested)
    if sid:
        return sid
    if user and user.get("id"):
        prows = await exec_sql("SELECT school_id FROM public.profiles WHERE id = %s::UUID LIMIT 1;", (str(user["id"]),))
        if prows and prows[0].get("school_id"):
            return str(prows[0]["school_id"])
    srows = await exec_sql("SELECT id FROM public.schools ORDER BY created_at ASC LIMIT 1;")
    return str(srows[0]["id"]) if srows else None


async def _resolve_agent_name(user: dict) -> str:
    """Resolve human agent display name from profiles; never expose raw email."""
    uid = str(user.get("id") or "").strip()
    if uid:
        try:
            prows = await exec_sql(
                "SELECT full_name FROM public.profiles WHERE id = %s::UUID LIMIT 1;",
                (uid,),
            )
            if prows:
                db_name = (prows[0].get("full_name") or "").strip()
                if db_name and "@" not in db_name:
                    return db_name
        except Exception:
            pass
    claim_name = (user.get("full_name") or user.get("name") or "").strip()
    if claim_name and "@" not in claim_name:
        return claim_name
    return "Support Agent"


async def _write_lc_audit_log(
    school_id: Optional[str],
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
        await exec_sql(
            """
            INSERT INTO public.audit_logs (
                school_id, user_id, user_name, user_role, event_type, module,
                action, resource, resource_type, status, changes
            ) VALUES (
                %s::UUID, %s::UUID, %s, %s, %s, 'LIVE_CHAT',
                %s, %s, %s, %s, %s::JSONB
            );
            """,
            (
                school_id,
                uid,
                actor_name,
                role,
                event_type,
                action,
                resource,
                resource_type,
                status if status in ("Success", "Failed") else "Success",
                json.dumps(changes or {}, default=str),
            ),
        )
    except Exception as exc:
        logger.warning("Failed writing live chat audit log: %s", exc)


def _decode_ws_jwt(token: str) -> Optional[Dict[str, Any]]:
    from jose import jwt
    secrets = []
    for s in (getattr(settings, "SUPABASE_JWT_SECRET", None), getattr(settings, "JWT_SECRET", None)):
        if s and s not in secrets:
            secrets.append(s)
    for secret in secrets:
        try:
            return jwt.decode(token, secret, algorithms=["HS256"], options={"verify_aud": False})
        except Exception:
            continue
    return None


async def _verify_visitor_conversation(conversation_id: str, session_token: str) -> Dict[str, Any]:
    rows = await exec_sql(
        """
        SELECT c.*, v.session_token, v.full_name AS visitor_full_name, v.email AS visitor_email,
               v.mobile_number AS visitor_mobile, v.anonymous_code, v.is_blocked
        FROM public.live_chat_conversations c
        JOIN public.live_chat_visitors v ON v.id = c.visitor_id
        WHERE c.id = %s::UUID
        LIMIT 1;
        """,
        (conversation_id,),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Conversation not found")
    conv = rows[0]
    if not session_token or conv["session_token"] != session_token.strip():
        raise HTTPException(status_code=403, detail="Unauthorized visitor session")
    if conv.get("is_blocked"):
        raise HTTPException(status_code=403, detail="Chat access is restricted for this visitor.")
    return conv


async def _run_automation_for_message(school_id: str, conv_id: str, message_text: str) -> List[Dict[str, Any]]:
    suggested_actions: List[Dict[str, Any]] = []
    lower_txt = (message_text or "").lower()
    try:
        rules = await exec_sql(
            """
            SELECT * FROM public.live_chat_automation_rules
            WHERE school_id = %s::UUID AND trigger_event = 'ON_VISITOR_MESSAGE' AND is_active = TRUE
            ORDER BY execution_order ASC;
            """,
            (school_id,),
        )
        for rule in rules:
            cond = rule.get("condition_json") or {}
            kws = [str(k).lower() for k in (cond.get("keywords") or [])]
            if kws and any(k in lower_txt for k in kws):
                exec_key = f"RULE_{rule['id']}"
                inserted = await exec_sql(
                    """
                    INSERT INTO public.live_chat_automation_logs (rule_id, conversation_id, school_id, trigger_event, execution_key, action_result)
                    VALUES (%s::UUID, %s::UUID, %s::UUID, 'ON_VISITOR_MESSAGE', %s, %s::JSONB)
                    ON CONFLICT (conversation_id, execution_key) DO NOTHING
                    RETURNING id;
                    """,
                    (str(rule["id"]), conv_id, school_id, exec_key, json.dumps(rule.get("action_json") or {})),
                )
                if inserted:
                    act = rule.get("action_json") or {}
                    for sa in act.get("suggest_actions") or []:
                        if isinstance(sa, dict):
                            suggested_actions.append(sa)
    except Exception as e:
        logger.warning("[LiveChat Automation] Skipped: %s", e)
    return suggested_actions


async def _notify_agents_in_app(school_id: str, title: str, body: str, conv_id: str, target_agent_id: Optional[str] = None):
    try:
        targets: List[str] = []
        if target_agent_id:
            targets.append(target_agent_id)
        adms = await exec_sql(
            "SELECT id FROM public.profiles WHERE school_id = %s::UUID AND LOWER(role) IN ('super_admin','admin','director') ORDER BY created_at ASC LIMIT 3;",
            (school_id,),
        )
        for a in adms:
            aid = str(a["id"])
            if aid not in targets:
                targets.append(aid)
        for uid in targets:
            await exec_sql(
                """
                INSERT INTO public.notifications (school_id, user_id, title, body, message, type, category, reference_id, reference_type, priority, status)
                VALUES (%s::UUID, %s::UUID, %s, %s, %s, 'live_chat', 'LIVE_CHAT_SUPPORT', %s::UUID, 'live_chat_conversation', 'high', 'New');
                """,
                (school_id, uid, title, body, body, conv_id),
            )
    except Exception as e:
        logger.warning("[LiveChat Notify] In-app notification failed: %s", e)


# ============================================================================
# Schemas
# ============================================================================
class StartConversationPayload(BaseModel):
    school_id: Optional[str] = None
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
    summary: Optional[str] = None
    content: str
    tags: List[str] = Field(default_factory=list)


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
async def _evaluate_support_availability(school_id: str, cfg: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    """Evaluate real-time human support schedule, holidays, working hours, and eligible responders."""
    if cfg is None:
        cfg_rows = await exec_sql(
            "SELECT COALESCE(published_config, draft_config, '{}'::jsonb) AS cfg FROM public.live_chat_configs WHERE school_id = %s::UUID LIMIT 1;",
            (school_id,),
        )
        cfg = (cfg_rows[0]["cfg"] if cfg_rows else {}) or {}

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

    # 3. Query enabled public query responders
    agent_rows = await exec_sql(
        """
        SELECT ap.profile_id, ap.availability
        FROM public.live_chat_agent_profiles ap
        WHERE ap.school_id = %s::UUID AND ap.is_enabled = TRUE
        ORDER BY ap.profile_id ASC;
        """,
        (school_id,),
    )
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
    school_id: str,
    reason: str = "accepted",
    accepted_by_id: Optional[str] = None,
    accepted_by_name: Optional[str] = None,
    new_ring_status: str = "ACCEPTED",
):
    await exec_sql(
        """
        UPDATE public.live_chat_conversations
        SET ring_status = CASE WHEN ring_status = 'RINGING' THEN %s ELSE ring_status END,
            ring_expires_at = CASE WHEN ring_status = 'RINGING' THEN NOW() ELSE ring_expires_at END
        WHERE id = %s::UUID;
        """,
        (new_ring_status, conversation_id),
    )
    await live_chat_ws_manager.broadcast_inbox(
        school_id,
        {
            "type": "handover_ring_stop",
            "conversation_id": str(conversation_id),
            "reason": reason,
            "accepted_by_id": accepted_by_id,
            "accepted_by_name": accepted_by_name,
        },
    )


async def _schedule_ring_timeout(conversation_id: str, school_id: str, timeout_seconds: int):
    await asyncio.sleep(timeout_seconds)
    try:
        rows = await exec_sql(
            """
            UPDATE public.live_chat_conversations
            SET ring_status = 'TIMED_OUT'
            WHERE id = %s::UUID
              AND ring_status = 'RINGING'
              AND handover_status IN ('WAITING_FOR_AGENT', 'AGENT_ASSIGNED', 'CONNECTING')
            RETURNING id;
            """,
            (conversation_id,),
        )
        if rows:
            sys_rows = await exec_sql(
                """
                INSERT INTO public.live_chat_messages (conversation_id, school_id, sender_type, is_internal, sender_name, body_text)
                VALUES (%s::UUID, %s::UUID, 'SYSTEM', FALSE, 'System', 'No human agent was able to pick up within the wait window. EduAI Assistant will continue helping you, or you can leave a formal enquiry.')
                RETURNING id, sender_type, sender_name, body_text, created_at;
                """,
                (conversation_id, school_id),
            )
            sys_msg = json.loads(json.dumps(sys_rows[0], default=str))
            await live_chat_ws_manager.broadcast_inbox(
                school_id,
                {"type": "handover_ring_stop", "conversation_id": str(conversation_id), "reason": "timeout"},
            )
            await live_chat_ws_manager.broadcast_inbox(
                school_id,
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
    school_id: Optional[str] = Query(None),
    session_token: Optional[str] = Query(None),
    source_page: str = Query("/"),
):
    rows = await exec_sql(
        "SELECT public.fn_lc_get_public_bootstrap(%s::UUID, %s, %s) AS res;",
        (school_id, session_token, source_page),
    )
    res = rows[0]["res"] if rows else {"success": False}
    if isinstance(res, dict) and res.get("success") and res.get("school_id"):
        avail = await _evaluate_support_availability(str(res["school_id"]))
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
    return res


@router.post("/public/conversations")
async def start_or_resume_public_conversation(payload: StartConversationPayload, request: Request):
    ip = request.client.host if request.client else "unknown"
    await _check_rate_limit(f"lc_start:{ip}", limit=30, window_seconds=300)

    sp_payload = {
        "school_id": payload.school_id,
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
    rows = await exec_sql(
        "SELECT public.fn_lc_start_or_resume_conversation(%s::JSONB) AS res;",
        (json.dumps(sp_payload),),
    )
    res = rows[0]["res"] if rows else {"success": False}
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
                    await exec_sql(
                        "UPDATE public.live_chat_messages SET body_text = %s WHERE id = %s::UUID;",
                        (new_body, str(msgs[0]["id"])),
                    )
    await live_chat_ws_manager.broadcast_inbox(
        str(conv["school_id"]),
        {"type": "inbox_refresh", "conversation_id": str(conv["id"])},
    )
    return res


@router.get("/public/conversations/{conversation_id}/messages")
async def get_public_conversation_messages(conversation_id: str, session_token: str = Query(...)):
    conv = await _verify_visitor_conversation(conversation_id, session_token)
    msgs = await exec_sql(
        """
        SELECT m.id, m.sender_type,
               CASE
                 WHEN m.sender_type IN ('AGENT', 'STAFF') THEN
                   COALESCE(
                     NULLIF(TRIM(p.full_name), ''),
                     CASE WHEN m.sender_name LIKE '%%@%%' THEN 'Support Agent' ELSE NULLIF(TRIM(m.sender_name), '') END,
                     'Support Agent'
                   )
                 ELSE m.sender_name
               END AS sender_name,
               m.body_text, m.body_html, m.attachments, m.quick_actions,
               m.knowledge_sources, m.ai_model, m.feedback, m.created_at
        FROM public.live_chat_messages m
        LEFT JOIN public.profiles p ON p.id = m.sender_agent_id
        WHERE m.conversation_id = %s::UUID AND m.is_internal = FALSE
        ORDER BY m.created_at ASC;
        """,
        (conversation_id,),
    )
    avail = await _evaluate_support_availability(str(conv["school_id"]))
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
            "ring_expires_at": conv["ring_expires_at"].isoformat() if conv.get("ring_expires_at") else None,
        },
        "availability": avail,
        "messages": json.loads(json.dumps(msgs, default=str)),
    }


@router.post("/public/attachments")
async def upload_public_chat_attachment(
    request: Request,
    file: UploadFile = File(...),
    session_token: str = Form(...),
    conversation_id: Optional[str] = Form(None),
):
    ip = request.client.host if request.client else "unknown"
    await _check_rate_limit(f"lc_upload:{ip}", limit=25, window_seconds=300)

    vis_rows = await exec_sql(
        "SELECT id, school_id, is_blocked FROM public.live_chat_visitors WHERE session_token = %s LIMIT 1;",
        (session_token.strip(),),
    )
    if not vis_rows:
        raise HTTPException(status_code=403, detail="Active chat session required to upload files.")
    if vis_rows[0]["is_blocked"]:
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

    school_id = str(vis_rows[0]["school_id"] or "default")
    sha256 = hashlib.sha256(content).hexdigest()
    safe_dir = LC_ATTACHMENT_ROOT / school_id
    safe_dir.mkdir(parents=True, exist_ok=True)
    stored_name = f"{uuid.uuid4().hex}.{ext}"
    target_path = safe_dir / stored_name
    await asyncio.to_thread(target_path.write_bytes, content)

    rows = await exec_sql(
        """
        INSERT INTO public.live_chat_attachments (
            conversation_id, school_id, original_filename, stored_filename, storage_path,
            mime_type, file_size, sha256_hash, uploaded_by_visitor_id
        ) VALUES (%s::UUID, %s::UUID, %s, %s, %s, %s, %s, %s, %s::UUID)
        RETURNING id, original_filename, mime_type, file_size, created_at;
        """,
        (conversation_id, vis_rows[0]["school_id"], Path(file.filename).name[:255], stored_name, str(target_path), verified_mime, len(content), sha256, str(vis_rows[0]["id"])),
    )
    att = dict(rows[0])
    att["id"] = str(att["id"])
    return {"success": True, "attachment": json.loads(json.dumps(att, default=str))}


async def _handle_visitor_message_core(conversation_id: str, payload: PublicMessagePayload):
    conv = await _verify_visitor_conversation(conversation_id, payload.session_token)
    school_id = str(conv["school_id"])
    clean_text = _strip_html(_sanitize_html(payload.message_text.strip())) or payload.message_text.strip()
    if not clean_text:
        raise HTTPException(status_code=422, detail="Message text cannot be empty")

    # Idempotency check if reconnected with same client_msg_id
    if payload.client_msg_id:
        dup = await exec_sql(
            "SELECT * FROM public.live_chat_messages WHERE conversation_id = %s::UUID AND client_msg_id = %s LIMIT 1;",
            (conversation_id, payload.client_msg_id),
        )
        if dup:
            return conv, json.loads(json.dumps(dup[0], default=str)), None

    att_list: List[Dict[str, Any]] = []
    if payload.attachment_ids:
        arows = await exec_sql(
            "SELECT id, original_filename, mime_type, file_size FROM public.live_chat_attachments WHERE id = ANY(%s::UUID[]);",
            (payload.attachment_ids,),
        )
        att_list = [{**a, "id": str(a["id"])} for a in arows]

    sender_label = conv.get("visitor_full_name") or conv.get("anonymous_code") or "Visitor"
    v_rows = await exec_sql(
        """
        INSERT INTO public.live_chat_messages (
            conversation_id, school_id, sender_type, is_internal, sender_name, body_text, attachments, client_msg_id
        ) VALUES (%s::UUID, %s::UUID, 'VISITOR', FALSE, %s, %s, %s::JSONB, %s)
        RETURNING id, sender_type, sender_name, body_text, attachments, created_at;
        """,
        (conversation_id, school_id, sender_label, clean_text, json.dumps(att_list), payload.client_msg_id),
    )
    visitor_msg = json.loads(json.dumps(v_rows[0], default=str))

    await exec_sql(
        """
        UPDATE public.live_chat_conversations
        SET unread_agent_count = unread_agent_count + 1,
            last_message_preview = LEFT(%s, 140),
            last_activity_at = NOW(),
            updated_at = NOW()
        WHERE id = %s::UUID;
        """,
        (clean_text, conversation_id),
    )

    await live_chat_ws_manager.broadcast_conversation(
        conversation_id,
        {"type": "new_message", "message": visitor_msg},
    )
    await live_chat_ws_manager.broadcast_inbox(school_id, {"type": "inbox_refresh", "conversation_id": conversation_id})

    # Only pause AI once a real human agent has actually accepted/joined the chat.
    # While ringing / waiting for an agent (or on holiday/offline), AI stays engaged!
    handover_st = str(conv.get("handover_status") or "AI_ACTIVE")
    if handover_st == "AGENT_JOINED":
        await _notify_agents_in_app(
            school_id,
            f"New chat message [{conv['reference_number']}]",
            f"{sender_label}: {clean_text[:100]}",
            conversation_id,
            target_agent_id=str(conv["assigned_agent_id"]) if conv.get("assigned_agent_id") else None,
        )
        return conv, visitor_msg, "NO_AI_AGENT_ACTIVE"

    if handover_st in ("WAITING_FOR_AGENT", "AGENT_ASSIGNED", "CONNECTING"):
        await _notify_agents_in_app(
            school_id,
            f"Visitor Waiting [{conv['reference_number']}]",
            f"{sender_label}: {clean_text[:100]}",
            conversation_id,
            target_agent_id=str(conv["assigned_agent_id"]) if conv.get("assigned_agent_id") else None,
        )

    # Check if Public AI enabled
    cfg_rows = await exec_sql("SELECT published_config FROM public.live_chat_configs WHERE school_id = %s::UUID LIMIT 1;", (school_id,))
    cfg = (cfg_rows[0]["published_config"] if cfg_rows else {}) or {}
    ai_cfg = cfg.get("ai") or {}
    if not ai_cfg.get("enabled", True) or ai_cfg.get("maintenance_mode", False):
        fallback_msg = ai_cfg.get("fallback_message") or "AI Assistant is temporarily paused. Click Talk to a Real Agent for help."
        ai_rows = await exec_sql(
            """
            INSERT INTO public.live_chat_messages (conversation_id, school_id, sender_type, is_internal, sender_name, body_text, ai_model)
            VALUES (%s::UUID, %s::UUID, 'AI', FALSE, %s, %s, 'maintenance-notice')
            RETURNING id, sender_type, sender_name, body_text, quick_actions, knowledge_sources, ai_model, created_at;
            """,
            (conversation_id, school_id, ai_cfg.get("assistant_name") or "EduAI", fallback_msg),
        )
        ai_msg = json.loads(json.dumps(ai_rows[0], default=str))
        await live_chat_ws_manager.broadcast_conversation(conversation_id, {"type": "new_message", "message": ai_msg})
        return conv, visitor_msg, ai_msg

    # Retrieve strictly PUBLIC approved KB chunks
    kb_rows = await exec_sql(
        "SELECT public.fn_lc_public_search_knowledge(%s::UUID, %s, 4) AS res;",
        (school_id, clean_text),
    )
    kb_chunks = (kb_rows[0]["res"] if kb_rows else []) or []
    quick_actions = await _run_automation_for_message(school_id, conversation_id, clean_text)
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

    school_id = str(conv["school_id"])
    cfg = ai_ctx["cfg"]
    ai_cfg = cfg.get("ai") or {}
    kb_chunks = ai_ctx["kb_chunks"]
    quick_actions = ai_ctx["quick_actions"]

    hist = await exec_sql(
        "SELECT sender_type, body_text FROM public.live_chat_messages WHERE conversation_id = %s::UUID AND is_internal = FALSE ORDER BY created_at ASC LIMIT 24;",
        (conversation_id,),
    )
    sch_rows = await exec_sql("SELECT name, phone, owner_email FROM public.schools WHERE id = %s::UUID LIMIT 1;", (school_id,))
    inst_info = sch_rows[0] if sch_rows else {"name": "School ERP"}

    waiting_for_agent = str(conv.get("handover_status") or "") in ("WAITING_FOR_AGENT", "AGENT_ASSIGNED", "CONNECTING")
    avail = await _evaluate_support_availability(school_id, cfg)
    avail_note = "" if avail["support_available"] else avail["availability_reason"]
    visitor_name = (conv.get("visitor_full_name") or "").strip()

    chunks: List[str] = []
    meta_done: Dict[str, Any] = {}
    async for ev in process_public_support_message(
        question=ai_ctx["clean_text"],
        school_id=school_id,
        history=hist[:-1],
        knowledge_chunks=kb_chunks,
        ai_config=ai_cfg,
        institution_info=inst_info,
        language=payload.language,
        stream=False,
        waiting_for_agent=waiting_for_agent,
        availability_note=avail_note,
        visitor_name=visitor_name,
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
    ai_rows = await exec_sql(
        """
        INSERT INTO public.live_chat_messages (
            conversation_id, school_id, sender_type, is_internal, sender_name, body_text,
            quick_actions, knowledge_sources, ai_model, prompt_tokens, completion_tokens, latency_ms
        ) VALUES (%s::UUID, %s::UUID, 'AI', FALSE, %s, %s, %s::JSONB, %s::JSONB, %s, %s, %s, %s)
        RETURNING id, sender_type, sender_name, body_text, quick_actions, knowledge_sources, ai_model, created_at;
        """,
        (
            conversation_id, school_id, ai_cfg.get("assistant_name") or "EduAI", ai_text,
            json.dumps(quick_actions), json.dumps(kb_sources), meta_done.get("model_used"),
            meta_done.get("prompt_tokens", 0), meta_done.get("completion_tokens", 0), meta_done.get("latency_ms", 0),
        ),
    )
    ai_msg = json.loads(json.dumps(ai_rows[0], default=str))

    await exec_sql(
        """
        UPDATE public.live_chat_conversations
        SET first_response_at = COALESCE(first_response_at, NOW()),
            first_response_by = COALESCE(first_response_by, 'AI'),
            ai_handled = TRUE,
            last_message_preview = LEFT(%s, 140),
            last_activity_at = NOW()
        WHERE id = %s::UUID;
        """,
        (ai_text, conversation_id),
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

        school_id = str(conv["school_id"])
        cfg = ai_ctx["cfg"]
        ai_cfg = cfg.get("ai") or {}
        kb_chunks = ai_ctx["kb_chunks"]
        quick_actions = ai_ctx["quick_actions"]

        hist = await exec_sql(
            "SELECT sender_type, body_text FROM public.live_chat_messages WHERE conversation_id = %s::UUID AND is_internal = FALSE ORDER BY created_at ASC LIMIT 24;",
            (conversation_id,),
        )
        sch_rows = await exec_sql("SELECT name, phone, owner_email FROM public.schools WHERE id = %s::UUID LIMIT 1;", (school_id,))
        inst_info = sch_rows[0] if sch_rows else {"name": "School ERP"}

        waiting_for_agent = str(conv.get("handover_status") or "") in ("WAITING_FOR_AGENT", "AGENT_ASSIGNED", "CONNECTING")
        avail = await _evaluate_support_availability(school_id, cfg)
        avail_note = "" if avail["support_available"] else avail["availability_reason"]
        visitor_name = (conv.get("visitor_full_name") or "").strip()

        chunks: List[str] = []
        meta_done: Dict[str, Any] = {}
        async for ev in process_public_support_message(
            question=ai_ctx["clean_text"],
            school_id=school_id,
            history=hist[:-1],
            knowledge_chunks=kb_chunks,
            ai_config=ai_cfg,
            institution_info=inst_info,
            language=payload.language,
            stream=True,
            waiting_for_agent=waiting_for_agent,
            availability_note=avail_note,
            visitor_name=visitor_name,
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
        ai_rows = await exec_sql(
            """
            INSERT INTO public.live_chat_messages (
                conversation_id, school_id, sender_type, is_internal, sender_name, body_text,
                quick_actions, knowledge_sources, ai_model, prompt_tokens, completion_tokens, latency_ms
            ) VALUES (%s::UUID, %s::UUID, 'AI', FALSE, %s, %s, %s::JSONB, %s::JSONB, %s, %s, %s, %s)
            RETURNING id, sender_type, sender_name, body_text, quick_actions, knowledge_sources, ai_model, created_at;
            """,
            (
                conversation_id, school_id, ai_cfg.get("assistant_name") or "EduAI", ai_text,
                json.dumps(quick_actions), json.dumps(kb_sources), meta_done.get("model_used"),
                meta_done.get("prompt_tokens", 0), meta_done.get("completion_tokens", 0), meta_done.get("latency_ms", 0),
            ),
        )
        ai_msg = json.loads(json.dumps(ai_rows[0], default=str))
        await exec_sql(
            "UPDATE public.live_chat_conversations SET first_response_at = COALESCE(first_response_at, NOW()), first_response_by = COALESCE(first_response_by, 'AI'), last_message_preview = LEFT(%s, 140), last_activity_at = NOW() WHERE id = %s::UUID;",
            (ai_text, conversation_id),
        )
        await live_chat_ws_manager.broadcast_conversation(conversation_id, {"type": "new_message", "message": ai_msg})
        yield f"data: {json.dumps({'type': 'ai_message', 'message': ai_msg, **meta_done})}\n\n"

    return StreamingResponse(_sse(), media_type="text/event-stream")


@router.post("/public/conversations/{conversation_id}/handover")
async def request_public_human_handover(conversation_id: str, payload: PublicHandoverPayload):
    conv = await _verify_visitor_conversation(conversation_id, payload.session_token)
    school_id = str(conv["school_id"])
    hist = await exec_sql(
        "SELECT sender_type, body_text, is_internal FROM public.live_chat_messages WHERE conversation_id = %s::UUID AND is_internal = FALSE ORDER BY created_at ASC LIMIT 24;",
        (conversation_id,),
    )
    ai_summary = await generate_public_support_summary(hist)

    avail = await _evaluate_support_availability(school_id)
    if not avail["support_available"]:
        await exec_sql(
            """
            UPDATE public.live_chat_conversations
            SET handover_status = 'SUPPORT_UNAVAILABLE',
                mode = 'HYBRID',
                ai_handled = TRUE,
                ring_status = CASE WHEN ring_status = 'RINGING' THEN 'CANCELLED' ELSE ring_status END,
                category_code = COALESCE(NULLIF(TRIM(%s), ''), category_code),
                department_code = COALESCE(NULLIF(TRIM(%s), ''), department_code),
                ai_summary = COALESCE(%s::JSONB, ai_summary),
                last_activity_at = NOW(),
                updated_at = NOW()
            WHERE id = %s::UUID;
            """,
            (
                payload.category_code,
                payload.department_code,
                json.dumps(ai_summary),
                conversation_id,
            ),
        )
        notice_msg = avail["availability_reason"]
        sys_rows = await exec_sql(
            """
            INSERT INTO public.live_chat_messages (conversation_id, school_id, sender_type, is_internal, sender_name, body_text)
            VALUES (%s::UUID, %s::UUID, 'SYSTEM', FALSE, 'System', %s)
            RETURNING id, sender_type, sender_name, body_text, created_at;
            """,
            (conversation_id, school_id, notice_msg),
        )
        sys_msg = json.loads(json.dumps(sys_rows[0], default=str))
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
        await live_chat_ws_manager.broadcast_inbox(school_id, {"type": "inbox_refresh", "conversation_id": conversation_id})
        return offline_res

    sp_payload = {
        "full_name": payload.full_name,
        "email": payload.email,
        "mobile_number": payload.mobile_number,
        "category_code": payload.category_code,
        "department_code": payload.department_code,
        "ai_summary": ai_summary,
    }
    rows = await exec_sql(
        "SELECT public.fn_lc_request_human_handover(%s::UUID, %s, %s::JSONB) AS res;",
        (conversation_id, payload.session_token, json.dumps(sp_payload)),
    )
    res = rows[0]["res"] if rows else {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Handover failed")

    friendly_wait_msg = "Agents will be available soon. In the meantime, if you have any questions, you can ask me!"
    res["system_message"] = friendly_wait_msg
    await exec_sql(
        """
        UPDATE public.live_chat_messages
        SET body_text = %s
        WHERE id = (
            SELECT id FROM public.live_chat_messages
            WHERE conversation_id = %s::UUID AND sender_type = 'SYSTEM'
            ORDER BY created_at DESC LIMIT 1
        );
        """,
        (friendly_wait_msg, conversation_id),
    )

    ring_timeout_sec = int(avail.get("ring_timeout_seconds") or 300)
    target_ids: List[str] = list(avail.get("selected_agent_ids") or [])
    assigned_id = str(res["assigned_agent_id"]) if res.get("assigned_agent_id") else None
    if not avail.get("ring_all_selected_agents", True) and assigned_id:
        target_ids = [assigned_id]
    elif assigned_id and assigned_id not in target_ids:
        target_ids.append(assigned_id)

    ring_rows = await exec_sql(
        """
        UPDATE public.live_chat_conversations
        SET ring_status = 'RINGING',
            ring_started_at = NOW(),
            ring_expires_at = NOW() + (%s * INTERVAL '1 second'),
            ring_target_agent_ids = ARRAY(SELECT x::UUID FROM unnest(%s::TEXT[]) AS x),
            updated_at = NOW()
        WHERE id = %s::UUID
        RETURNING ring_started_at, ring_expires_at;
        """,
        (ring_timeout_sec, target_ids, conversation_id),
    )
    ring_started_iso = ring_rows[0]["ring_started_at"].isoformat() if ring_rows and ring_rows[0].get("ring_started_at") else None
    ring_expires_iso = ring_rows[0]["ring_expires_at"].isoformat() if ring_rows and ring_rows[0].get("ring_expires_at") else None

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

    notify_targets = target_ids if target_ids else ([assigned_id] if assigned_id else [None])
    for tid in notify_targets:
        await _notify_agents_in_app(
            school_id,
            f"Incoming Live Chat Ring [{res['reference_number']}]",
            f"{visitor_name} requested a live support agent. EduAI is keeping them engaged while ringing.",
            conversation_id,
            target_agent_id=tid,
        )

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
        school_id,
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
    await live_chat_ws_manager.broadcast_inbox(school_id, {"type": "inbox_refresh", "conversation_id": conversation_id})
    asyncio.create_task(_schedule_ring_timeout(conversation_id, school_id, ring_timeout_sec))

    return enriched_res


@router.post("/public/conversations/{conversation_id}/feedback")
async def submit_public_chat_feedback(conversation_id: str, payload: PublicFeedbackPayload):
    conv = await _verify_visitor_conversation(conversation_id, payload.session_token)
    if payload.message_id and payload.feedback:
        fb = payload.feedback.upper()
        if fb not in ("HELPFUL", "NOT_HELPFUL"):
            raise HTTPException(status_code=400, detail="feedback must be HELPFUL or NOT_HELPFUL")
        await exec_sql(
            "UPDATE public.live_chat_messages SET feedback = %s, feedback_comment = %s WHERE id = %s::UUID AND conversation_id = %s::UUID;",
            (fb, payload.csat_comment, payload.message_id, conversation_id),
        )
    if payload.csat_rating is not None:
        if payload.csat_rating < 1 or payload.csat_rating > 5:
            raise HTTPException(status_code=400, detail="csat_rating must be 1..5")
        await exec_sql(
            "UPDATE public.live_chat_conversations SET csat_rating = %s, csat_comment = COALESCE(%s, csat_comment) WHERE id = %s::UUID;",
            (payload.csat_rating, payload.csat_comment, conversation_id),
        )
    return {"success": True, "conversation_id": str(conv["id"])}


@router.post("/public/conversations/{conversation_id}/convert-enquiry")
async def public_convert_chat_to_enquiry(conversation_id: str, payload: ConvertEnquiryPayload):
    if not payload.session_token:
        raise HTTPException(status_code=403, detail="session_token required")
    conv = await _verify_visitor_conversation(conversation_id, payload.session_token)
    rows = await exec_sql(
        "SELECT public.fn_lc_convert_to_contact_enquiry(%s::UUID, %s::UUID, NULL, %s::JSONB) AS res;",
        (conversation_id, str(conv["school_id"]), json.dumps(payload.model_dump(exclude={"session_token"}))),
    )
    res = rows[0]["res"] if rows else {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Conversion failed")

    if not res.get("already_linked") and payload.email:
        await _enqueue_contact_email(
            school_id=str(conv["school_id"]),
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
    rows = await exec_sql(
        """
        SELECT a.*, v.session_token
        FROM public.live_chat_attachments a
        LEFT JOIN public.live_chat_conversations c ON c.id = a.conversation_id
        LEFT JOIN public.live_chat_visitors v ON v.id = COALESCE(a.uploaded_by_visitor_id, c.visitor_id)
        WHERE a.id = %s::UUID
        LIMIT 1;
        """,
        (attachment_id,),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Attachment not found")
    att = rows[0]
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
    eff_school = await _resolve_effective_school_or_default(user)

    statuses = await exec_sql("SELECT public.fn_get_lookup_by_code(%s::UUID, 'CHAT_CONVERSATION_STATUS', FALSE) AS res;", (eff_school,))
    avail = await exec_sql("SELECT public.fn_get_lookup_by_code(%s::UUID, 'CHAT_AGENT_AVAILABILITY', FALSE) AS res;", (eff_school,))
    strategies = await exec_sql("SELECT public.fn_get_lookup_by_code(%s::UUID, 'CHAT_ASSIGN_STRATEGY', FALSE) AS res;", (eff_school,))
    kb_types = await exec_sql("SELECT public.fn_get_lookup_by_code(%s::UUID, 'KB_CONTENT_TYPE', FALSE) AS res;", (eff_school,))
    priorities = await exec_sql("SELECT public.fn_get_lookup_by_code(%s::UUID, 'CONTACT_PRIORITY', FALSE) AS res;", (eff_school,))
    categories = await exec_sql("SELECT public.fn_get_lookup_by_code(%s::UUID, 'CONTACT_ENQUIRY_CATEGORY', FALSE) AS res;", (eff_school,))
    languages = await exec_sql("SELECT public.fn_get_lookup_by_code(%s::UUID, 'CONTACT_LANGUAGE', FALSE) AS res;", (eff_school,))
    departments = await exec_sql("SELECT public.fn_get_standard_departments(%s::UUID) AS res;", (eff_school,))
    roles = await exec_sql(
        """
        SELECT code, name,
               COALESCE(NULLIF(TRIM(display_name), ''), INITCAP(REPLACE(name, '_', ' '))) AS label
        FROM public.app_roles
        WHERE LOWER(COALESCE(status, 'active')) = 'active'
          AND LOWER(name) NOT IN ('student', 'parent')
        ORDER BY label ASC;
        """
    )
    models = await exec_sql("SELECT id, provider_name, model_name, display_name, is_default FROM public.ai_provider_configs WHERE is_enabled = TRUE ORDER BY is_default DESC, display_name ASC;")
    staff = await exec_sql(
        """
        SELECT p.id, p.full_name, p.role,
               COALESCE(NULLIF(TRIM(ar.display_name), ''), INITCAP(REPLACE(COALESCE(p.role, 'staff'), '_', ' '))) AS role_label
        FROM public.profiles p
        LEFT JOIN public.app_roles ar ON LOWER(ar.name) = LOWER(p.role) OR UPPER(ar.code) = UPPER(p.role)
        WHERE (%s::UUID IS NULL OR p.school_id = %s::UUID)
          AND LOWER(COALESCE(p.role, '')) NOT IN ('student', 'parent', 'student_parent')
          AND COALESCE(p.status, 'Active') IN ('Active', 'ACTIVE', 'active')
        ORDER BY p.full_name ASC;
        """,
        (eff_school, eff_school),
    )

    lang_vals = (languages[0]["res"] or {}).get("values", []) if languages else []
    if not lang_vals:
        lang_vals = [
            {"code": "English", "label": "English"},
            {"code": "Hindi", "label": "Hindi"},
            {"code": "Spanish", "label": "Spanish"},
            {"code": "French", "label": "French"},
        ]

    return {
        "success": True,
        "statuses": (statuses[0]["res"] or {}).get("values", []) if statuses else [],
        "availabilities": (avail[0]["res"] or {}).get("values", []) if avail else [],
        "strategies": (strategies[0]["res"] or {}).get("values", []) if strategies else [],
        "kb_types": (kb_types[0]["res"] or {}).get("values", []) if kb_types else [],
        "priorities": (priorities[0]["res"] or {}).get("values", []) if priorities else [],
        "categories": (categories[0]["res"] or {}).get("values", []) if categories else [],
        "departments": (departments[0]["res"] or {}).get("data", []) if departments else [],
        "roles": roles,
        "languages": lang_vals,
        "kb_statuses": [
            {"code": "PUBLISHED", "label": "Published"},
            {"code": "DRAFT", "label": "Draft"},
        ],
        "identity_collection_modes": [
            {"code": "BEFORE_HANDOVER", "label": "Collect Identity Before Handover"},
            {"code": "BEFORE_CHAT", "label": "Collect Identity Before Chat"},
            {"code": "OPTIONAL", "label": "Optional Identity"},
        ],
        "ai_models": [{**m, "id": str(m["id"])} for m in models],
        "staff": [{**s, "id": str(s["id"])} for s in staff],
    }


@router.get("/admin/active-rings")
async def get_admin_active_rings(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_school = await _resolve_effective_school_or_default(user)
    agent_id = str(user["id"])

    if eff_school:
        expired = await exec_sql(
            """
            UPDATE public.live_chat_conversations
            SET ring_status = 'TIMED_OUT'
            WHERE school_id = %s::UUID
              AND ring_status = 'RINGING'
              AND ring_expires_at IS NOT NULL
              AND ring_expires_at <= NOW()
            RETURNING id;
            """,
            (eff_school,),
        )
        for ex in expired:
            await live_chat_ws_manager.broadcast_inbox(
                eff_school,
                {"type": "handover_ring_stop", "conversation_id": str(ex["id"]), "reason": "timeout"},
            )

    rows = await exec_sql(
        """
        SELECT c.id AS conversation_id, c.reference_number, c.source_page, c.ai_summary,
               c.ring_status, c.ring_started_at, c.ring_expires_at, c.ring_target_agent_ids,
               COALESCE(NULLIF(TRIM(v.full_name), ''), v.anonymous_code, 'Website Visitor') AS visitor_name,
               COALESCE(NULLIF(TRIM(v.mobile_number), ''), NULLIF(TRIM(v.email), ''), '') AS visitor_contact
        FROM public.live_chat_conversations c
        JOIN public.live_chat_visitors v ON v.id = c.visitor_id
        WHERE (%s::UUID IS NULL OR c.school_id = %s::UUID)
          AND c.ring_status = 'RINGING'
          AND (c.ring_expires_at IS NULL OR c.ring_expires_at > NOW())
          AND c.handover_status IN ('WAITING_FOR_AGENT', 'AGENT_ASSIGNED', 'CONNECTING')
          AND (
              c.ring_target_agent_ids IS NULL
              OR cardinality(c.ring_target_agent_ids) = 0
              OR %s::UUID = ANY(c.ring_target_agent_ids)
          )
        ORDER BY c.ring_started_at DESC NULLS LAST;
        """,
        (eff_school, eff_school, agent_id),
    )
    rings = []
    for r in rows:
        item = dict(r)
        item["conversation_id"] = str(item["conversation_id"])
        item["ring_target_agent_ids"] = [str(x) for x in (item.get("ring_target_agent_ids") or [])]
        rings.append(item)
    return {"success": True, "rings": json.loads(json.dumps(rings, default=str))}


@router.get("/admin/conversations")
async def list_admin_conversations(
    tab: str = Query("ALL"),
    status: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(15, ge=1, le=100),
    user=Depends(get_current_user),
):
    _check_lc_permission(user, "live_chat.view")
    eff_school = _resolve_school_id(user)
    rows = await exec_sql(
        "SELECT public.fn_lc_admin_get_inbox(%s::UUID, %s::UUID, %s, %s::JSONB) AS res;",
        (eff_school, str(user["id"]), user.get("role") or "", json.dumps({"tab": tab, "status": status, "priority": priority, "search": search, "page": page, "page_size": page_size})),
    )
    return rows[0]["res"] if rows else {"success": True, "kpis": {}, "data": [], "total": 0}


@router.get("/admin/conversations/{conversation_id}")
async def get_admin_conversation_detail(conversation_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_school = _resolve_school_id(user)
    rows = await exec_sql(
        "SELECT public.fn_lc_admin_get_detail(%s::UUID, %s::UUID) AS res;",
        (conversation_id, eff_school),
    )
    res = rows[0]["res"] if rows else {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Conversation not found")

    await exec_sql("UPDATE public.live_chat_conversations SET unread_agent_count = 0 WHERE id = %s::UUID;", (conversation_id,))
    return res


@router.post("/admin/conversations/{conversation_id}/accept")
async def accept_agent_handover(conversation_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    agent_id = str(user["id"])
    agent_name = await _resolve_agent_name(user)
    rows = await exec_sql(
        """
        UPDATE public.live_chat_conversations
        SET assigned_agent_id = COALESCE(assigned_agent_id, %s::UUID),
            assigned_at = COALESCE(assigned_at, NOW()),
            agent_joined_at = COALESCE(agent_joined_at, NOW()),
            handover_status = 'AGENT_JOINED',
            status = 'Open',
            agent_handled = TRUE,
            mode = 'HYBRID',
            last_activity_at = NOW()
        WHERE id = %s::UUID
        RETURNING school_id, reference_number;
        """,
        (agent_id, conversation_id),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Conversation not found")
    school_id = str(rows[0]["school_id"])

    sys_rows = await exec_sql(
        """
        INSERT INTO public.live_chat_messages (conversation_id, school_id, sender_type, is_internal, sender_agent_id, sender_name, body_text)
        VALUES (%s::UUID, %s::UUID, 'SYSTEM', FALSE, %s::UUID, 'System', %s)
        RETURNING id, sender_type, sender_name, body_text, created_at;
        """,
        (conversation_id, school_id, agent_id, f"Support agent {agent_name} joined the conversation."),
    )
    sys_msg = json.loads(json.dumps(sys_rows[0], default=str))
    await _stop_conversation_ring(
        conversation_id,
        school_id,
        reason="accepted",
        accepted_by_id=agent_id,
        accepted_by_name=agent_name,
        new_ring_status="ACCEPTED",
    )
    await live_chat_ws_manager.broadcast_conversation(
        conversation_id,
        {"type": "agent_joined", "agent_name": agent_name, "message": sys_msg},
    )
    await live_chat_ws_manager.broadcast_inbox(school_id, {"type": "inbox_refresh", "conversation_id": conversation_id})
    await _write_lc_audit_log(
        school_id, user, "AGENT_ACCEPT_CHAT", f"{agent_name} accepted live chat",
        "live_chat_conversations", str(rows[0].get("reference_number") or conversation_id),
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

    crows = await exec_sql(
        "SELECT id, school_id, assigned_agent_id, assigned_team_id, status FROM public.live_chat_conversations WHERE id = %s::UUID LIMIT 1;",
        (conversation_id,),
    )
    if not crows:
        raise HTTPException(status_code=404, detail="Conversation not found")
    conv = crows[0]
    school_id = str(conv["school_id"])
    actor_id = str(user["id"])
    agent_name = await _resolve_agent_name(user)
    reason = str((payload or {}).get("reason") or "").strip() or "Handed back to AI Assistant by support agent"

    cfg_rows = await exec_sql(
        "SELECT COALESCE(published_config, draft_config, '{}'::jsonb) AS cfg FROM public.live_chat_configs WHERE school_id = %s::UUID LIMIT 1;",
        (school_id,),
    )
    ai_name = ((cfg_rows[0].get("cfg") or {}).get("ai") or {}).get("assistant_name") if cfg_rows else None
    assistant_name = (ai_name or "EduAI").strip() or "EduAI"

    await exec_sql(
        """
        UPDATE public.live_chat_conversations
        SET handover_status = 'AI_ACTIVE',
            mode = 'HYBRID',
            ai_handled = TRUE,
            assigned_agent_id = NULL,
            status = CASE WHEN status IN ('Resolved', 'Closed') THEN status ELSE 'Open' END,
            last_activity_at = NOW(),
            updated_at = NOW()
        WHERE id = %s::UUID;
        """,
        (conversation_id,),
    )
    await exec_sql(
        """
        INSERT INTO public.live_chat_assignment_history (
            conversation_id, school_id, previous_agent_id, new_agent_id,
            previous_team_id, new_team_id, strategy, assigned_by, reason
        ) VALUES (%s::UUID, %s::UUID, %s::UUID, NULL, %s::UUID, %s::UUID, 'HANDOVER_TO_AI', %s::UUID, %s);
        """,
        (conversation_id, school_id, conv.get("assigned_agent_id"), conv.get("assigned_team_id"), conv.get("assigned_team_id"), actor_id, reason),
    )

    sys_text = f"{agent_name} transferred the conversation back to {assistant_name} (AI Assistant)."
    sys_rows = await exec_sql(
        """
        INSERT INTO public.live_chat_messages (conversation_id, school_id, sender_type, is_internal, sender_agent_id, sender_name, body_text)
        VALUES (%s::UUID, %s::UUID, 'SYSTEM', FALSE, %s::UUID, 'System', %s)
        RETURNING id, sender_type, sender_name, body_text, created_at;
        """,
        (conversation_id, school_id, actor_id, sys_text),
    )
    sys_msg = json.loads(json.dumps(sys_rows[0], default=str))
    await _stop_conversation_ring(
        conversation_id,
        school_id,
        reason="handover_to_ai",
        accepted_by_id=actor_id,
        accepted_by_name=agent_name,
        new_ring_status="CANCELLED",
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
    await live_chat_ws_manager.broadcast_inbox(school_id, {"type": "inbox_refresh", "conversation_id": conversation_id})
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

    crows = await exec_sql("SELECT * FROM public.live_chat_conversations WHERE id = %s::UUID LIMIT 1;", (conversation_id,))
    if not crows:
        raise HTTPException(status_code=404, detail="Conversation not found")
    conv = crows[0]
    school_id = str(conv["school_id"])
    agent_id = str(user["id"])
    agent_name = await _resolve_agent_name(user)

    mrows = await exec_sql(
        """
        INSERT INTO public.live_chat_messages (
            conversation_id, school_id, sender_type, is_internal, sender_agent_id, sender_name,
            body_text, body_html
        ) VALUES (%s::UUID, %s::UUID, %s, %s, %s::UUID, %s, %s, %s)
        RETURNING id, sender_type, is_internal, sender_name, body_text, body_html, created_at;
        """,
        (
            conversation_id, school_id,
            "SYSTEM" if payload.is_internal else "AGENT",
            payload.is_internal,
            agent_id,
            agent_name,
            plain_text,
            clean_html,
        ),
    )
    msg = json.loads(json.dumps(mrows[0], default=str))

    if not payload.is_internal:
        new_status = "Resolved" if payload.mark_resolved else ("Open" if conv["status"] in ("New", "Waiting") else conv["status"])
        new_handover = "RESOLVED" if payload.mark_resolved else "AGENT_JOINED"
        await exec_sql(
            """
            UPDATE public.live_chat_conversations
            SET assigned_agent_id = COALESCE(assigned_agent_id, %s::UUID),
                agent_joined_at = COALESCE(agent_joined_at, NOW()),
                agent_handled = TRUE,
                handover_status = %s,
                status = %s,
                resolved_at = CASE WHEN %s = 'Resolved' THEN COALESCE(resolved_at, NOW()) ELSE resolved_at END,
                first_response_at = COALESCE(first_response_at, NOW()),
                first_response_by = COALESCE(first_response_by, 'AGENT'),
                unread_visitor_count = unread_visitor_count + 1,
                last_message_preview = LEFT(%s, 140),
                last_activity_at = NOW(),
                updated_at = NOW()
            WHERE id = %s::UUID;
            """,
            (agent_id, new_handover, new_status, new_status, plain_text, conversation_id),
        )
        if conv.get("ring_status") == "RINGING":
            await _stop_conversation_ring(
                conversation_id,
                school_id,
                reason="accepted",
                accepted_by_id=agent_id,
                accepted_by_name=agent_name,
                new_ring_status="ACCEPTED",
            )

    await live_chat_ws_manager.broadcast_conversation(
        conversation_id,
        {"type": "new_message", "message": msg},
        include_visitor=not payload.is_internal,
    )
    await live_chat_ws_manager.broadcast_inbox(school_id, {"type": "inbox_refresh", "conversation_id": conversation_id})
    return {"success": True, "message": msg}


@router.post("/admin/conversations/{conversation_id}/ai-suggest")
async def get_admin_ai_suggested_reply(conversation_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    eff_school = _resolve_school_id(user)
    crows = await exec_sql(
        "SELECT c.id, v.full_name, v.anonymous_code FROM public.live_chat_conversations c JOIN public.live_chat_visitors v ON v.id = c.visitor_id WHERE c.id = %s::UUID LIMIT 1;",
        (conversation_id,),
    )
    if not crows:
        raise HTTPException(status_code=404, detail="Conversation not found")
    msgs = await exec_sql(
        "SELECT sender_type, body_text FROM public.live_chat_messages WHERE conversation_id = %s::UUID AND is_internal = FALSE ORDER BY created_at ASC LIMIT 20;",
        (conversation_id,),
    )
    last_vis = next((m["body_text"] for m in reversed(msgs) if m["sender_type"] == "VISITOR"), "")
    kb_rows = await exec_sql("SELECT public.fn_lc_public_search_knowledge(%s::UUID, %s, 3) AS res;", (eff_school, last_vis))
    kb_chunks = (kb_rows[0]["res"] if kb_rows else []) or []

    suggestion = await generate_agent_reply_suggestion(
        messages=msgs,
        knowledge_chunks=kb_chunks,
        visitor_name=crows[0].get("full_name") or crows[0].get("anonymous_code") or "Visitor",
    )
    return {"success": True, "suggested_reply": suggestion, "ai_generated": True}


@router.patch("/admin/conversations/{conversation_id}/assign")
async def assign_or_transfer_conversation(conversation_id: str, payload: ConversationAssignPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.assign")
    crows = await exec_sql("SELECT * FROM public.live_chat_conversations WHERE id = %s::UUID LIMIT 1;", (conversation_id,))
    if not crows:
        raise HTTPException(status_code=404, detail="Conversation not found")
    conv = crows[0]
    school_id = str(conv["school_id"])

    agent_name = None
    if payload.assigned_agent_id:
        pr = await exec_sql("SELECT full_name FROM public.profiles WHERE id = %s::UUID LIMIT 1;", (payload.assigned_agent_id,))
        agent_name = pr[0]["full_name"] if pr else "Support Agent"

    await exec_sql(
        """
        UPDATE public.live_chat_conversations
        SET assigned_agent_id = %s::UUID,
            assigned_team_id = COALESCE(%s::UUID, assigned_team_id),
            assigned_at = NOW(),
            handover_status = CASE WHEN %s::UUID IS NOT NULL THEN 'AGENT_ASSIGNED' ELSE handover_status END,
            last_activity_at = NOW()
        WHERE id = %s::UUID;
        """,
        (payload.assigned_agent_id, payload.assigned_team_id, payload.assigned_agent_id, conversation_id),
    )
    await exec_sql(
        """
        INSERT INTO public.live_chat_assignment_history (conversation_id, school_id, previous_agent_id, new_agent_id, previous_team_id, new_team_id, strategy, assigned_by, reason)
        VALUES (%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::UUID, 'MANUAL', %s::UUID, %s);
        """,
        (conversation_id, school_id, conv["assigned_agent_id"], payload.assigned_agent_id, conv["assigned_team_id"], payload.assigned_team_id, str(user["id"]), payload.reason or "Manual agent assignment"),
    )
    await exec_sql(
        """
        INSERT INTO public.live_chat_messages (conversation_id, school_id, sender_type, is_internal, sender_agent_id, sender_name, body_text)
        VALUES (%s::UUID, %s::UUID, 'SYSTEM', FALSE, %s::UUID, 'System', %s);
        """,
        (conversation_id, school_id, str(user["id"]), f"Conversation assigned to {agent_name or 'Support Team'}."),
    )
    if payload.assigned_agent_id:
        await _notify_agents_in_app(school_id, f"Chat Assigned [{conv['reference_number']}]", f"Assigned to {agent_name}", conversation_id, target_agent_id=payload.assigned_agent_id)
    await live_chat_ws_manager.broadcast_inbox(school_id, {"type": "inbox_refresh", "conversation_id": conversation_id})
    return {"success": True, "assigned_agent_name": agent_name}


@router.patch("/admin/conversations/{conversation_id}/status")
async def update_conversation_status(conversation_id: str, payload: ConversationStatusPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    rows = await exec_sql(
        """
        UPDATE public.live_chat_conversations
        SET status = COALESCE(%s, status),
            priority = COALESCE(%s, priority),
            category_code = COALESCE(%s, category_code),
            department_code = COALESCE(%s, department_code),
            resolved_at = CASE WHEN %s = 'Resolved' THEN COALESCE(resolved_at, NOW()) ELSE resolved_at END,
            closed_at = CASE WHEN %s = 'Closed' THEN COALESCE(closed_at, NOW()) ELSE closed_at END,
            last_activity_at = NOW(),
            updated_at = NOW()
        WHERE id = %s::UUID
        RETURNING school_id, ring_status;
        """,
        (payload.status, payload.priority, payload.category_code, payload.department_code, payload.status, payload.status, conversation_id),
    )
    if rows and payload.status in ("Resolved", "Closed") and rows[0].get("ring_status") == "RINGING":
        await _stop_conversation_ring(
            conversation_id,
            str(rows[0]["school_id"]),
            reason=payload.status.lower(),
            new_ring_status="CANCELLED",
        )
    return {"success": True}


@router.patch("/admin/conversations/{conversation_id}/summary")
async def verify_edit_ai_summary(conversation_id: str, payload: SummaryUpdatePayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    await exec_sql(
        "UPDATE public.live_chat_conversations SET ai_summary = %s::JSONB, ai_summary_verified = %s, updated_at = NOW() WHERE id = %s::UUID;",
        (json.dumps(payload.ai_summary), payload.verified, conversation_id),
    )
    return {"success": True}


@router.post("/admin/conversations/{conversation_id}/convert-enquiry")
async def admin_convert_chat_to_enquiry(conversation_id: str, payload: ConvertEnquiryPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    eff_school = _resolve_school_id(user)
    rows = await exec_sql(
        "SELECT public.fn_lc_convert_to_contact_enquiry(%s::UUID, %s::UUID, %s::UUID, %s::JSONB) AS res;",
        (conversation_id, eff_school, str(user["id"]), json.dumps(payload.model_dump(exclude={"session_token"}))),
    )
    res = rows[0]["res"] if rows else {"success": False}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Conversion failed")
    return res


@router.post("/admin/visitors/{visitor_id}/block")
async def block_unblock_visitor(visitor_id: str, payload: Dict[str, Any], user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.block_visitor")
    blocked = bool(payload.get("is_blocked", True))
    rows = await exec_sql(
        "UPDATE public.live_chat_visitors SET is_blocked = %s, updated_at = NOW() WHERE id = %s::UUID RETURNING school_id, full_name, anonymous_code;",
        (blocked, visitor_id),
    )
    if rows:
        await _write_lc_audit_log(
            str(rows[0]["school_id"]) if rows[0].get("school_id") else None,
            user,
            "VISITOR_BLOCK" if blocked else "VISITOR_UNBLOCK",
            "Blocked visitor session" if blocked else "Unblocked visitor session",
            "live_chat_visitors",
            str(rows[0].get("full_name") or rows[0].get("anonymous_code") or visitor_id),
            {"visitor_id": visitor_id, "is_blocked": blocked},
        )
    return {"success": True, "is_blocked": blocked}


# ============================================================================
# VISITORS, AGENTS & TEAMS, CANNED RESPONSES, KNOWLEDGE BASE, AUTOMATION, CONFIG
# ============================================================================
@router.get("/admin/visitors")
async def list_admin_visitors(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_school = _resolve_school_id(user)
    rows = await exec_sql(
        """
        SELECT v.*,
               COUNT(c.id) AS conversation_count,
               MAX(c.id::TEXT) FILTER (WHERE c.status NOT IN ('Resolved','Closed')) AS active_conversation_id,
               MAX(c.handover_status) FILTER (WHERE c.status NOT IN ('Resolved','Closed')) AS active_handover_status,
               ROUND(EXTRACT(EPOCH FROM (v.last_seen_at - v.first_visit_at)) / 60.0, 1) AS duration_minutes
        FROM public.live_chat_visitors v
        LEFT JOIN public.live_chat_conversations c ON c.visitor_id = v.id
        WHERE (%s::UUID IS NULL OR v.school_id = %s::UUID)
        GROUP BY v.id
        ORDER BY v.last_seen_at DESC
        LIMIT 100;
        """,
        (eff_school, eff_school),
    )
    return {"success": True, "data": json.loads(json.dumps(rows, default=str))}


@router.get("/admin/agents")
async def list_admin_agents_and_teams(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_school = await _resolve_effective_school_or_default(user)
    agents = await exec_sql(
        """
        SELECT p.id AS profile_id, p.full_name, p.role,
               COALESCE(NULLIF(TRIM(ar.display_name), ''), INITCAP(REPLACE(COALESCE(p.role, 'staff'), '_', ' '))) AS role_label,
               COALESCE(ap.availability, 'Offline') AS availability,
               COALESCE(ap.is_enabled, FALSE) AS is_enabled,
               COALESCE(ap.max_concurrent_chats, 5) AS max_concurrent_chats,
               COALESCE(ap.departments, '["GENERAL"]'::jsonb) AS departments,
               COUNT(c.id) FILTER (WHERE c.status NOT IN ('Resolved','Closed')) AS active_chats,
               COUNT(c.id) FILTER (WHERE c.status IN ('Resolved','Closed')) AS resolved_chats,
               ROUND(COALESCE(AVG(EXTRACT(EPOCH FROM (c.first_response_at - c.created_at))) FILTER (WHERE c.first_response_at IS NOT NULL), 0)::NUMERIC, 1) AS avg_response_seconds,
               ROUND(COALESCE(AVG(c.csat_rating) FILTER (WHERE c.csat_rating IS NOT NULL), 0)::NUMERIC, 2) AS avg_rating
        FROM public.live_chat_agent_profiles ap
        JOIN public.profiles p ON p.id = ap.profile_id
        LEFT JOIN public.app_roles ar ON LOWER(ar.name) = LOWER(p.role) OR UPPER(ar.code) = UPPER(p.role)
        LEFT JOIN public.live_chat_conversations c ON c.assigned_agent_id = p.id AND (%s::UUID IS NULL OR c.school_id = %s::UUID)
        WHERE (%s::UUID IS NULL OR COALESCE(ap.school_id, p.school_id) = %s::UUID)
        GROUP BY p.id, p.full_name, p.role, ar.display_name, ap.availability, ap.is_enabled, ap.max_concurrent_chats, ap.departments
        ORDER BY ap.is_enabled DESC, p.full_name ASC;
        """,
        (eff_school, eff_school, eff_school, eff_school),
    )
    institute_staff = await exec_sql(
        """
        SELECT p.id AS profile_id, p.full_name, p.role,
               COALESCE(NULLIF(TRIM(ar.display_name), ''), INITCAP(REPLACE(COALESCE(p.role, 'staff'), '_', ' '))) AS role_label,
               (ap.profile_id IS NOT NULL) AS is_assigned,
               COALESCE(ap.is_enabled, FALSE) AS is_enabled,
               COALESCE(ap.availability, 'Offline') AS availability,
               COALESCE(ap.max_concurrent_chats, 5) AS max_concurrent_chats,
               COALESCE(ap.departments, '["GENERAL"]'::jsonb) AS departments
        FROM public.profiles p
        LEFT JOIN public.app_roles ar ON LOWER(ar.name) = LOWER(p.role) OR UPPER(ar.code) = UPPER(p.role)
        LEFT JOIN public.live_chat_agent_profiles ap ON ap.profile_id = p.id
        WHERE (%s::UUID IS NULL OR p.school_id = %s::UUID)
          AND LOWER(COALESCE(p.role, '')) NOT IN ('student', 'parent', 'student_parent')
          AND COALESCE(p.status, 'Active') IN ('Active', 'ACTIVE', 'active')
        ORDER BY (ap.profile_id IS NOT NULL) DESC, p.full_name ASC;
        """,
        (eff_school, eff_school),
    )
    teams = await exec_sql(
        """
        SELECT t.*,
               COALESCE(
                 jsonb_agg(
                   jsonb_build_object(
                     'profile_id', p.id,
                     'full_name', p.full_name,
                     'role', p.role,
                     'role_label', COALESCE(NULLIF(TRIM(ar.display_name), ''), INITCAP(REPLACE(COALESCE(p.role, 'staff'), '_', ' '))),
                     'availability', COALESCE(ap.availability, 'Offline'),
                     'is_enabled', COALESCE(ap.is_enabled, FALSE)
                   )
                   ORDER BY p.full_name ASC
                 ) FILTER (WHERE p.id IS NOT NULL),
                 '[]'::jsonb
               ) AS members
        FROM public.live_chat_teams t
        LEFT JOIN public.live_chat_team_members tm ON tm.team_id = t.id
        LEFT JOIN public.profiles p ON p.id = tm.profile_id
        LEFT JOIN public.app_roles ar ON LOWER(ar.name) = LOWER(p.role) OR UPPER(ar.code) = UPPER(p.role)
        LEFT JOIN public.live_chat_agent_profiles ap ON ap.profile_id = p.id
        WHERE (%s::UUID IS NULL OR t.school_id = %s::UUID)
        GROUP BY t.id
        ORDER BY t.created_at ASC;
        """,
        (eff_school, eff_school),
    )
    roles = await exec_sql(
        """
        SELECT code, name,
               COALESCE(NULLIF(TRIM(display_name), ''), INITCAP(REPLACE(name, '_', ' '))) AS label
        FROM public.app_roles
        WHERE LOWER(COALESCE(status, 'active')) = 'active'
          AND LOWER(name) NOT IN ('student', 'parent')
        ORDER BY label ASC;
        """
    )
    depts = await exec_sql("SELECT public.fn_get_standard_departments(%s::UUID) AS res;", (eff_school,))
    avail = await exec_sql("SELECT public.fn_get_lookup_by_code(%s::UUID, 'CHAT_AGENT_AVAILABILITY', FALSE) AS res;", (eff_school,))
    return {
        "success": True,
        "agents": json.loads(json.dumps(agents, default=str)),
        "institute_staff": json.loads(json.dumps(institute_staff, default=str)),
        "teams": json.loads(json.dumps(teams, default=str)),
        "roles": roles,
        "departments": (depts[0]["res"] or {}).get("data", []) if depts else [],
        "availabilities": (avail[0]["res"] or {}).get("values", []) if avail else [],
    }


@router.post("/admin/agents/bulk")
async def bulk_manage_agents(payload: AgentBulkPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_agents")
    eff_school = await _resolve_effective_school_or_default(user)
    if not payload.profile_ids:
        return {"success": True, "updated": 0}
    act = (payload.action or "ASSIGN").upper()
    if act == "UNASSIGN":
        await exec_sql(
            "DELETE FROM public.live_chat_agent_profiles WHERE profile_id = ANY(%s::UUID[]) AND (%s::UUID IS NULL OR school_id = %s::UUID);",
            (payload.profile_ids, eff_school, eff_school),
        )
        if payload.remove_from_teams:
            await exec_sql(
                """
                DELETE FROM public.live_chat_team_members tm
                USING public.live_chat_teams t
                WHERE tm.team_id = t.id
                  AND tm.profile_id = ANY(%s::UUID[])
                  AND (%s::UUID IS NULL OR t.school_id = %s::UUID);
                """,
                (payload.profile_ids, eff_school, eff_school),
            )
    else:
        eff_enabled = True if act == "ENABLE_BELL" else (False if act == "DISABLE_BELL" else payload.is_enabled)
        eff_avail = "Offline" if act == "DISABLE_BELL" else ("Available" if act == "ENABLE_BELL" else payload.availability)
        for pid in payload.profile_ids:
            await exec_sql(
                """
                INSERT INTO public.live_chat_agent_profiles (profile_id, school_id, availability, is_enabled, max_concurrent_chats, departments, last_seen_at, updated_at)
                VALUES (%s::UUID, %s::UUID, %s, %s, %s, %s::JSONB, NOW(), NOW())
                ON CONFLICT (profile_id) DO UPDATE SET
                    availability = EXCLUDED.availability,
                    is_enabled = EXCLUDED.is_enabled,
                    max_concurrent_chats = EXCLUDED.max_concurrent_chats,
                    departments = EXCLUDED.departments,
                    last_seen_at = NOW(),
                    updated_at = NOW();
                """,
                (pid, eff_school, eff_avail, eff_enabled, payload.max_concurrent_chats, json.dumps(payload.departments)),
            )
    await _write_lc_audit_log(
        eff_school,
        user,
        f"AGENTS_BULK_{act}",
        f"Bulk {act.lower()} for {len(payload.profile_ids)} staff member(s)",
        "live_chat_agent_profiles",
        None,
        {"action": act, "count": len(payload.profile_ids)},
    )
    return {"success": True, "updated": len(payload.profile_ids)}


@router.post("/admin/agents/{profile_id}")
async def update_agent_profile(profile_id: str, payload: AgentProfilePayload, user=Depends(get_current_user)):
    eff_school = await _resolve_effective_school_or_default(user)
    if str(user["id"]) != profile_id:
        _check_lc_permission(user, "live_chat.manage_agents")
    rows = await exec_sql(
        """
        INSERT INTO public.live_chat_agent_profiles (profile_id, school_id, availability, is_enabled, max_concurrent_chats, departments, last_seen_at, updated_at)
        VALUES (%s::UUID, %s::UUID, %s, %s, %s, %s::JSONB, NOW(), NOW())
        ON CONFLICT (profile_id) DO UPDATE SET
            availability = EXCLUDED.availability,
            is_enabled = EXCLUDED.is_enabled,
            max_concurrent_chats = EXCLUDED.max_concurrent_chats,
            departments = EXCLUDED.departments,
            last_seen_at = NOW(),
            updated_at = NOW()
        RETURNING *;
        """,
        (profile_id, eff_school, payload.availability, payload.is_enabled, payload.max_concurrent_chats, json.dumps(payload.departments)),
    )
    await _write_lc_audit_log(
        eff_school,
        user,
        "AGENT_PROFILE_UPDATE",
        f"Updated responder profile ({payload.availability}, bell={'ON' if payload.is_enabled else 'OFF'})",
        "live_chat_agent_profiles",
        profile_id,
        payload.model_dump(),
    )
    return {"success": True, "data": json.loads(json.dumps(rows[0], default=str))}


@router.delete("/admin/agents/{profile_id}")
async def remove_agent_from_roster(
    profile_id: str,
    remove_from_teams: bool = Query(True),
    user=Depends(get_current_user),
):
    _check_lc_permission(user, "live_chat.manage_agents")
    eff_school = await _resolve_effective_school_or_default(user)
    await exec_sql(
        "DELETE FROM public.live_chat_agent_profiles WHERE profile_id = %s::UUID AND (%s::UUID IS NULL OR school_id = %s::UUID);",
        (profile_id, eff_school, eff_school),
    )
    if remove_from_teams:
        await exec_sql(
            """
            DELETE FROM public.live_chat_team_members tm
            USING public.live_chat_teams t
            WHERE tm.team_id = t.id
              AND tm.profile_id = %s::UUID
              AND (%s::UUID IS NULL OR t.school_id = %s::UUID);
            """,
            (profile_id, eff_school, eff_school),
        )
    await _write_lc_audit_log(
        eff_school,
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
    eff_school = await _resolve_effective_school_or_default(user)
    if not eff_school:
        raise HTTPException(status_code=400, detail="School context required")
    if payload.id:
        rows = await exec_sql(
            """
            UPDATE public.live_chat_teams
            SET team_name = %s, department_code = %s, description = %s, max_capacity = %s,
                sla_response_minutes = %s, is_available = %s, is_active = %s, updated_by = %s::UUID, updated_at = NOW()
            WHERE id = %s::UUID AND school_id = %s::UUID
            RETURNING *;
            """,
            (payload.team_name.strip(), payload.department_code, payload.description, payload.max_capacity, payload.sla_response_minutes, payload.is_available, payload.is_active, str(user["id"]), payload.id, eff_school),
        )
    else:
        rows = await exec_sql(
            """
            INSERT INTO public.live_chat_teams (school_id, team_name, department_code, description, max_capacity, sla_response_minutes, is_available, is_active, created_by, updated_by)
            VALUES (%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s::UUID, %s::UUID)
            ON CONFLICT (school_id, team_name) DO UPDATE SET
                department_code = EXCLUDED.department_code, description = EXCLUDED.description, max_capacity = EXCLUDED.max_capacity,
                sla_response_minutes = EXCLUDED.sla_response_minutes, is_available = EXCLUDED.is_available, is_active = EXCLUDED.is_active
            RETURNING *;
            """,
            (eff_school, payload.team_name.strip(), payload.department_code, payload.description, payload.max_capacity, payload.sla_response_minutes, payload.is_available, payload.is_active, str(user["id"]), str(user["id"])),
        )
    team_id = str(rows[0]["id"])
    await exec_sql("DELETE FROM public.live_chat_team_members WHERE team_id = %s::UUID;", (team_id,))
    for mid in payload.member_ids:
        await exec_sql(
            """
            INSERT INTO public.live_chat_agent_profiles (profile_id, school_id, availability, is_enabled, max_concurrent_chats, departments)
            VALUES (%s::UUID, %s::UUID, 'Offline', FALSE, 5, %s::JSONB)
            ON CONFLICT (profile_id) DO NOTHING;
            """,
            (mid, eff_school, json.dumps([payload.department_code or "GENERAL"])),
        )
        await exec_sql(
            "INSERT INTO public.live_chat_team_members (team_id, profile_id) VALUES (%s::UUID, %s::UUID) ON CONFLICT DO NOTHING;",
            (team_id, mid),
        )
    await _write_lc_audit_log(
        eff_school,
        user,
        "TEAM_SAVE",
        f"Saved support team '{payload.team_name.strip()}' ({len(payload.member_ids)} members)",
        "live_chat_teams",
        team_id,
        {"department_code": payload.department_code, "member_count": len(payload.member_ids)},
    )
    return {"success": True, "data": json.loads(json.dumps(rows[0], default=str))}


@router.delete("/admin/teams/{team_id}")
async def delete_live_chat_team(team_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_agents")
    eff_school = await _resolve_effective_school_or_default(user)
    await exec_sql(
        "DELETE FROM public.live_chat_teams WHERE id = %s::UUID AND (%s::UUID IS NULL OR school_id = %s::UUID);",
        (team_id, eff_school, eff_school),
    )
    await _write_lc_audit_log(eff_school, user, "TEAM_DELETED", "Deleted support team", "live_chat_teams", team_id)
    return {"success": True}


@router.delete("/admin/teams/{team_id}/members/{profile_id}")
async def remove_team_member(team_id: str, profile_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_agents")
    eff_school = await _resolve_effective_school_or_default(user)
    await exec_sql(
        """
        DELETE FROM public.live_chat_team_members tm
        USING public.live_chat_teams t
        WHERE tm.team_id = t.id
          AND tm.team_id = %s::UUID
          AND tm.profile_id = %s::UUID
          AND (%s::UUID IS NULL OR t.school_id = %s::UUID);
        """,
        (team_id, profile_id, eff_school, eff_school),
    )
    await _write_lc_audit_log(
        eff_school,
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
    eff_school = _resolve_school_id(user)
    rows = await exec_sql(
        "SELECT * FROM public.communication_templates WHERE (%s::UUID IS NULL OR school_id = %s::UUID) AND message_type = 'LIVE_CHAT_CANNED' ORDER BY created_at ASC;",
        (eff_school, eff_school),
    )
    return {"success": True, "data": json.loads(json.dumps(rows, default=str))}


@router.post("/admin/canned-responses")
@router.put("/admin/canned-responses/{template_id}")
async def save_canned_response(payload: CannedTemplatePayload, template_id: Optional[str] = None, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.reply")
    eff_school = await _resolve_effective_school_or_default(user)
    tid = template_id or payload.id
    if tid:
        rows = await exec_sql(
            "UPDATE public.communication_templates SET template_code = %s, template_name = %s, subject = %s, body = %s, language = %s, is_active = %s, updated_at = NOW() WHERE id = %s::UUID AND school_id = %s::UUID RETURNING *;",
            (payload.template_code.strip().upper(), payload.template_name.strip(), payload.subject.strip(), payload.body, payload.language, payload.is_active, tid, eff_school),
        )
    else:
        rows = await exec_sql(
            """
            INSERT INTO public.communication_templates (school_id, template_code, template_name, message_type, channel, language, subject, body, available_variables, is_active, created_by)
            VALUES (%s::UUID, %s, %s, 'LIVE_CHAT_CANNED', 'IN_APP', %s, %s, %s, '["visitor_name","agent_name","institution_name","conversation_reference","support_email","support_phone"]'::jsonb, %s, %s::UUID)
            ON CONFLICT (school_id, template_code, channel) DO UPDATE SET template_name = EXCLUDED.template_name, subject = EXCLUDED.subject, body = EXCLUDED.body, language = EXCLUDED.language, is_active = EXCLUDED.is_active, updated_at = NOW()
            RETURNING *;
            """,
            (eff_school, payload.template_code.strip().upper(), payload.template_name.strip(), payload.language, payload.subject.strip(), payload.body, payload.is_active, str(user["id"])),
        )
    await _write_lc_audit_log(
        eff_school, user, "CANNED_RESPONSE_SAVE",
        f"Saved canned response {payload.template_name.strip()}",
        "live_chat_canned_responses", payload.template_code.strip().upper(),
        {"subject": payload.subject, "is_active": payload.is_active},
    )
    return {"success": True, "data": json.loads(json.dumps(rows[0], default=str))}


@router.delete("/admin/canned-responses/{template_id}")
async def delete_canned_response(template_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_settings")
    eff_school = await _resolve_effective_school_or_default(user)
    await exec_sql("DELETE FROM public.communication_templates WHERE id = %s::UUID AND message_type = 'LIVE_CHAT_CANNED';", (template_id,))
    await _write_lc_audit_log(eff_school, user, "CANNED_RESPONSE_DELETE", "Deleted canned response", "live_chat_canned_responses", template_id)
    return {"success": True}


@router.get("/admin/knowledge-base")
async def list_knowledge_base_articles(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_school = _resolve_school_id(user)
    rows = await exec_sql(
        "SELECT id, school_id, title, subject, category, content_type, status, is_public, summary, content, tags, version, indexing_status, updated_at FROM public.knowledge_base WHERE (%s::UUID IS NULL OR school_id = %s::UUID) ORDER BY updated_at DESC;",
        (eff_school, eff_school),
    )
    return {"success": True, "data": json.loads(json.dumps(rows, default=str))}


@router.post("/admin/knowledge-base")
@router.put("/admin/knowledge-base/{kb_id}")
async def save_knowledge_base_article(payload: KnowledgeArticlePayload, kb_id: Optional[str] = None, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_kb")
    eff_school = await _resolve_effective_school_or_default(user)
    kid = kb_id or payload.id
    if kid:
        rows = await exec_sql(
            """
            UPDATE public.knowledge_base
            SET title = %s, subject = COALESCE(%s, %s), category = %s, content_type = %s,
                status = %s, is_public = %s, summary = %s, content = %s, tags = %s::JSONB,
                version = version + 1, updated_by = %s::UUID, updated_at = NOW()
            WHERE id = %s::UUID
            RETURNING *;
            """,
            (payload.title.strip(), payload.subject, payload.title.strip(), payload.category, payload.content_type, payload.status, payload.is_public, payload.summary, payload.content, json.dumps(payload.tags), str(user["id"]), kid),
        )
    else:
        rows = await exec_sql(
            """
            INSERT INTO public.knowledge_base (school_id, title, subject, category, content_type, status, is_public, source, summary, content, tags, created_by, updated_by)
            VALUES (%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s::JSONB, %s::UUID, %s::UUID)
            RETURNING *;
            """,
            (eff_school, payload.title.strip(), payload.subject or payload.title.strip(), payload.category, payload.content_type, payload.status, payload.is_public, f"kb-{uuid.uuid4().hex[:8]}", payload.summary, payload.content, json.dumps(payload.tags), str(user["id"]), str(user["id"])),
        )
    await _write_lc_audit_log(
        eff_school, user, "KNOWLEDGE_BASE_SAVE",
        f"Saved KB article '{payload.title.strip()}'",
        "knowledge_base", str(rows[0]["id"]),
        {"content_type": payload.content_type, "status": payload.status, "is_public": payload.is_public},
    )
    return {"success": True, "data": json.loads(json.dumps(rows[0], default=str))}


@router.delete("/admin/knowledge-base/{kb_id}")
async def delete_knowledge_base_article(kb_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_kb")
    eff_school = await _resolve_effective_school_or_default(user)
    await exec_sql("DELETE FROM public.knowledge_base WHERE id = %s::UUID;", (kb_id,))
    await _write_lc_audit_log(eff_school, user, "KNOWLEDGE_BASE_DELETE", "Deleted KB article", "knowledge_base", kb_id)
    return {"success": True}


@router.post("/admin/knowledge-base/test-retrieval")
async def test_public_kb_retrieval(payload: Dict[str, Any], user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_kb")
    eff_school = _resolve_school_id(user)
    q = str(payload.get("query") or "")
    rows = await exec_sql("SELECT public.fn_lc_public_search_knowledge(%s::UUID, %s, 5) AS res;", (eff_school, q))
    return {"success": True, "matches": rows[0]["res"] if rows else []}


@router.get("/admin/automation-rules")
async def list_lc_automation_rules(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_school = _resolve_school_id(user)
    rows = await exec_sql("SELECT * FROM public.live_chat_automation_rules WHERE (%s::UUID IS NULL OR school_id = %s::UUID) ORDER BY execution_order ASC;", (eff_school, eff_school))
    return {"success": True, "data": json.loads(json.dumps(rows, default=str))}


@router.post("/admin/automation-rules")
@router.put("/admin/automation-rules/{rule_id}")
async def save_lc_automation_rule(payload: AutomationRulePayload, rule_id: Optional[str] = None, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_settings")
    eff_school = _resolve_school_id(user)
    rid = rule_id or payload.id
    if rid:
        rows = await exec_sql(
            "UPDATE public.live_chat_automation_rules SET rule_name = %s, description = %s, trigger_event = %s, condition_json = %s::JSONB, action_json = %s::JSONB, execution_order = %s, is_active = %s, updated_by = %s::UUID, updated_at = NOW() WHERE id = %s::UUID RETURNING *;",
            (payload.rule_name.strip(), payload.description, payload.trigger_event, json.dumps(payload.condition_json), json.dumps(payload.action_json), payload.execution_order, payload.is_active, str(user["id"]), rid),
        )
    else:
        rows = await exec_sql(
            "INSERT INTO public.live_chat_automation_rules (school_id, rule_name, description, trigger_event, condition_json, action_json, execution_order, is_active, created_by, updated_by) VALUES (%s::UUID, %s, %s, %s, %s::JSONB, %s::JSONB, %s, %s, %s::UUID, %s::UUID) RETURNING *;",
            (eff_school, payload.rule_name.strip(), payload.description, payload.trigger_event, json.dumps(payload.condition_json), json.dumps(payload.action_json), payload.execution_order, payload.is_active, str(user["id"]), str(user["id"])),
        )
    return {"success": True, "data": json.loads(json.dumps(rows[0], default=str))}


@router.delete("/admin/automation-rules/{rule_id}")
async def delete_lc_automation_rule(rule_id: str, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_settings")
    await exec_sql("DELETE FROM public.live_chat_automation_rules WHERE id = %s::UUID;", (rule_id,))
    return {"success": True}


@router.get("/admin/config")
async def get_lc_admin_config(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.view")
    eff_school = _resolve_school_id(user)
    rows = await exec_sql("SELECT * FROM public.live_chat_configs WHERE (%s::UUID IS NULL OR school_id = %s::UUID) LIMIT 1;", (eff_school, eff_school))
    if not rows:
        return {"success": True, "draft_config": {}, "published_config": {}, "prompt_history": []}
    r = rows[0]
    return {
        "success": True,
        "draft_config": r["draft_config"] or {},
        "published_config": r["published_config"] or {},
        "prompt_history": r.get("prompt_history") or [],
        "has_unpublished_changes": r["draft_config"] != r["published_config"],
    }


@router.put("/admin/config/draft")
async def save_lc_config_draft(payload: Dict[str, Any], user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_widget")
    eff_school = _resolve_school_id(user)
    rows = await exec_sql(
        """
        INSERT INTO public.live_chat_configs (school_id, draft_config, updated_by)
        VALUES (%s::UUID, %s::JSONB, %s::UUID)
        ON CONFLICT (school_id) DO UPDATE SET draft_config = EXCLUDED.draft_config, updated_by = EXCLUDED.updated_by, updated_at = NOW()
        RETURNING draft_config, published_config;
        """,
        (eff_school, json.dumps(payload), str(user["id"])),
    )
    r = rows[0]
    return {"success": True, "draft_config": r["draft_config"], "has_unpublished_changes": r["draft_config"] != r["published_config"]}


@router.post("/admin/config/publish")
async def publish_lc_config(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_widget")
    eff_school = _resolve_school_id(user)
    rows = await exec_sql(
        """
        UPDATE public.live_chat_configs
        SET published_config = draft_config,
            prompt_history = COALESCE(prompt_history, '[]'::jsonb) || jsonb_build_array(
                jsonb_build_object(
                    'published_at', NOW(),
                    'published_by', %s,
                    'system_prompt', draft_config->'ai'->>'system_prompt'
                )
            ),
            published_at = NOW(),
            published_by = %s::UUID,
            updated_at = NOW()
        WHERE school_id = %s::UUID
        RETURNING published_config;
        """,
        (user.get("full_name") or user.get("email") or "Admin", str(user["id"]), eff_school),
    )
    await _write_lc_audit_log(
        eff_school,
        user,
        "CONFIG_PUBLISH",
        "Published Live Chat, Routing & Schedule settings",
        "live_chat_configs",
        str(eff_school),
    )
    return {"success": True, "published_config": rows[0]["published_config"] if rows else {}}


@router.post("/admin/config/revert")
async def revert_lc_config_draft(user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_widget")
    eff_school = _resolve_school_id(user)
    rows = await exec_sql(
        "UPDATE public.live_chat_configs SET draft_config = published_config, updated_by = %s::UUID, updated_at = NOW() WHERE school_id = %s::UUID RETURNING draft_config;",
        (str(user["id"]), eff_school),
    )
    return {"success": True, "draft_config": rows[0]["draft_config"] if rows else {}}


@router.post("/admin/ai/playground")
async def test_public_ai_playground(payload: AiPlaygroundPayload, user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.manage_ai")
    eff_school = _resolve_school_id(user) or "11111111-1111-1111-1111-111111111111"
    cfg_rows = await exec_sql("SELECT draft_config, published_config FROM public.live_chat_configs WHERE school_id = %s::UUID LIMIT 1;", (eff_school,))
    cfg = (cfg_rows[0]["draft_config"] if cfg_rows else {}) or {}
    ai_cfg = dict(cfg.get("ai") or {})
    if payload.model_name:
        ai_cfg["model_name"] = payload.model_name

    kb_rows = await exec_sql("SELECT public.fn_lc_public_search_knowledge(%s::UUID, %s, 4) AS res;", (eff_school, payload.question))
    kb_chunks = (kb_rows[0]["res"] if kb_rows else []) or []

    chunks: List[str] = []
    meta_done: Dict[str, Any] = {}
    async for ev in process_public_support_message(
        question=payload.question,
        school_id=eff_school,
        history=[],
        knowledge_chunks=kb_chunks,
        ai_config=ai_cfg,
        institution_info={"name": "School ERP"},
        language=payload.language,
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
    eff_school = _resolve_school_id(user)

    now_local = datetime.now(ZoneInfo("Asia/Kolkata"))
    eff_from = date_from
    eff_to = date_to
    window_days = days if days > 0 else 30
    if not eff_from and days > 0:
        start_local = (now_local - timedelta(days=days - 1)).replace(hour=0, minute=0, second=0, microsecond=0)
        eff_from = start_local.astimezone(timezone.utc).isoformat()

    rows = await exec_sql(
        "SELECT public.fn_lc_admin_get_reports(%s::UUID, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ) AS res;",
        (eff_school, eff_from, eff_to),
    )
    report = dict((rows[0]["res"] if rows else None) or {"success": True})

    # 1. Daily volume trend (continuous series over window)
    trend_rows = await exec_sql(
        """
        WITH bounds AS (
            SELECT
                COALESCE((%s::TIMESTAMPTZ AT TIME ZONE 'Asia/Kolkata')::DATE, (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE - (%s::INT - 1)) AS d_start,
                COALESCE((%s::TIMESTAMPTZ AT TIME ZONE 'Asia/Kolkata')::DATE, (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE) AS d_end
        ),
        series AS (
            SELECT generate_series((SELECT d_start FROM bounds), (SELECT d_end FROM bounds), INTERVAL '1 day')::DATE AS day_date
        )
        SELECT
            s.day_date::TEXT AS date,
            TO_CHAR(s.day_date, 'Mon DD') AS label,
            COUNT(c.id) AS total,
            COUNT(c.id) FILTER (WHERE c.ai_handled = TRUE) AS ai_handled,
            COUNT(c.id) FILTER (WHERE c.agent_handled = TRUE) AS agent_handled,
            COUNT(c.id) FILTER (WHERE c.status IN ('Resolved', 'Closed')) AS resolved
        FROM series s
        LEFT JOIN public.live_chat_conversations c
          ON (c.created_at AT TIME ZONE 'Asia/Kolkata')::DATE = s.day_date
         AND (%s::UUID IS NULL OR c.school_id = %s::UUID)
        GROUP BY s.day_date
        ORDER BY s.day_date ASC;
        """,
        (eff_from, window_days, eff_to, eff_school, eff_school),
    )

    # 2. Category breakdown with human-readable lookup labels
    cat_rows = await exec_sql(
        """
        SELECT
            COALESCE(c.category_code, 'GENERAL') AS category_code,
            COALESCE(
                MAX(lv.value_name),
                INITCAP(REPLACE(COALESCE(c.category_code, 'GENERAL'), '_', ' '))
            ) AS category_label,
            COUNT(*) AS count,
            COUNT(*) FILTER (WHERE c.agent_handled = TRUE) AS agent_count,
            COUNT(*) FILTER (WHERE c.status IN ('Resolved', 'Closed')) AS resolved_count
        FROM public.live_chat_conversations c
        LEFT JOIN public.lookup_keys lk
          ON lk.key_code = 'CONTACT_ENQUIRY_CATEGORY'
         AND (lk.school_id = c.school_id OR lk.school_id IS NULL)
        LEFT JOIN public.lookup_values lv
          ON lv.lookup_key_id = lk.id
         AND UPPER(lv.value_code) = UPPER(COALESCE(c.category_code, 'GENERAL'))
         AND UPPER(COALESCE(lv.status, 'ACTIVE')) = 'ACTIVE'
         AND lv.deleted_at IS NULL
        WHERE (%s::UUID IS NULL OR c.school_id = %s::UUID)
          AND (%s::TIMESTAMPTZ IS NULL OR c.created_at >= %s::TIMESTAMPTZ)
          AND (%s::TIMESTAMPTZ IS NULL OR c.created_at <= %s::TIMESTAMPTZ)
        GROUP BY 1
        ORDER BY count DESC;
        """,
        (eff_school, eff_school, eff_from, eff_from, eff_to, eff_to),
    )

    # 3. Conversation status distribution
    status_rows = await exec_sql(
        """
        SELECT COALESCE(status, 'Open') AS status, COUNT(*) AS count
        FROM public.live_chat_conversations
        WHERE (%s::UUID IS NULL OR school_id = %s::UUID)
          AND (%s::TIMESTAMPTZ IS NULL OR created_at >= %s::TIMESTAMPTZ)
          AND (%s::TIMESTAMPTZ IS NULL OR created_at <= %s::TIMESTAMPTZ)
        GROUP BY 1
        ORDER BY count DESC;
        """,
        (eff_school, eff_school, eff_from, eff_from, eff_to, eff_to),
    )

    # 4. Agent performance leaderboard (privacy-safe: never expose raw emails)
    agent_rows = await exec_sql(
        """
        SELECT
            CASE
                WHEN p.full_name IS NOT NULL AND TRIM(p.full_name) <> '' AND p.full_name NOT LIKE '%%@%%'
                    THEN p.full_name
                WHEN c.assigned_agent_id IS NOT NULL
                    THEN 'Support Agent'
                ELSE 'Unassigned / AI Only'
            END AS agent_name,
            COUNT(*) AS handled,
            COUNT(*) FILTER (WHERE c.status IN ('Resolved', 'Closed')) AS resolved,
            ROUND(COALESCE(AVG(EXTRACT(EPOCH FROM (c.first_response_at - c.created_at))) FILTER (WHERE c.first_response_at IS NOT NULL), 0)::NUMERIC, 1) AS avg_first_response_seconds,
            ROUND(COALESCE(AVG(c.csat_rating) FILTER (WHERE c.csat_rating IS NOT NULL), 0)::NUMERIC, 2) AS avg_csat
        FROM public.live_chat_conversations c
        LEFT JOIN public.profiles p ON p.id = c.assigned_agent_id
        WHERE (%s::UUID IS NULL OR c.school_id = %s::UUID)
          AND (%s::TIMESTAMPTZ IS NULL OR c.created_at >= %s::TIMESTAMPTZ)
          AND (%s::TIMESTAMPTZ IS NULL OR c.created_at <= %s::TIMESTAMPTZ)
        GROUP BY 1
        ORDER BY handled DESC;
        """,
        (eff_school, eff_school, eff_from, eff_from, eff_to, eff_to),
    )

    # 5. Peak traffic hours (0..23 IST)
    hourly_rows = await exec_sql(
        """
        WITH hrs AS (SELECT generate_series(0, 23) AS hr)
        SELECT
            h.hr AS hour,
            LPAD(h.hr::TEXT, 2, '0') || ':00' AS label,
            COUNT(c.id) AS count
        FROM hrs h
        LEFT JOIN public.live_chat_conversations c
          ON EXTRACT(HOUR FROM (c.created_at AT TIME ZONE 'Asia/Kolkata'))::INT = h.hr
         AND (%s::UUID IS NULL OR c.school_id = %s::UUID)
         AND (%s::TIMESTAMPTZ IS NULL OR c.created_at >= %s::TIMESTAMPTZ)
         AND (%s::TIMESTAMPTZ IS NULL OR c.created_at <= %s::TIMESTAMPTZ)
        GROUP BY h.hr
        ORDER BY h.hr ASC;
        """,
        (eff_school, eff_school, eff_from, eff_from, eff_to, eff_to),
    )

    # 6. AI quality & deflection metrics
    ai_perf_rows = await exec_sql(
        """
        SELECT
            COUNT(*) AS total_ai_messages,
            COUNT(*) FILTER (WHERE feedback = 'HELPFUL') AS helpful_count,
            COUNT(*) FILTER (WHERE feedback = 'NOT_HELPFUL') AS not_helpful_count,
            ROUND(COALESCE(AVG(latency_ms) FILTER (WHERE COALESCE(latency_ms, 0) > 0), 0)::NUMERIC, 0) AS avg_latency_ms,
            COUNT(*) FILTER (WHERE jsonb_array_length(COALESCE(knowledge_sources, '[]'::jsonb)) > 0) AS kb_grounded_count
        FROM public.live_chat_messages
        WHERE (%s::UUID IS NULL OR school_id = %s::UUID)
          AND sender_type = 'AI'
          AND (%s::TIMESTAMPTZ IS NULL OR created_at >= %s::TIMESTAMPTZ)
          AND (%s::TIMESTAMPTZ IS NULL OR created_at <= %s::TIMESTAMPTZ);
        """,
        (eff_school, eff_school, eff_from, eff_from, eff_to, eff_to),
    )

    summary = dict(report.get("summary") or {})
    total_convs = int(summary.get("total_conversations") or 0)
    agent_convs = int(summary.get("agent_handled_count") or 0)
    ai_only_convs = max(0, total_convs - agent_convs)
    deflection_pct = round((100.0 * ai_only_convs / total_convs), 1) if total_convs > 0 else 0.0

    ai_perf = dict(ai_perf_rows[0]) if ai_perf_rows else {}
    ai_perf["ai_only_count"] = ai_only_convs
    ai_perf["human_handover_count"] = agent_convs
    ai_perf["deflection_rate_pct"] = deflection_pct

    report["days"] = days
    report["daily_trend"] = json.loads(json.dumps(trend_rows, default=str))
    report["by_category"] = json.loads(json.dumps(cat_rows, default=str))
    report["by_status"] = json.loads(json.dumps(status_rows, default=str))
    report["by_agent"] = json.loads(json.dumps(agent_rows, default=str))
    report["hourly_distribution"] = json.loads(json.dumps(hourly_rows, default=str))
    report["ai_performance"] = json.loads(json.dumps(ai_perf, default=str))
    return report


@router.get("/admin/audit-logs")
async def get_lc_audit_logs(
    limit: int = Query(100, ge=1, le=500),
    category: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    _check_lc_permission(user, "live_chat.view_audit")
    eff_school = _resolve_school_id(user)
    rows = await exec_sql(
        """
        SELECT * FROM (
            SELECT a.id::TEXT AS id,
                   a.created_at,
                   COALESCE(
                     NULLIF(TRIM(p.full_name), ''),
                     CASE WHEN a.user_name LIKE '%%@%%' THEN 'Support Admin' ELSE NULLIF(TRIM(a.user_name), '') END,
                     'System'
                   ) AS actor_name,
                   COALESCE(a.user_role, p.role, 'system') AS actor_role,
                   a.event_type,
                   CASE
                     WHEN a.event_type ILIKE '%%CONFIG%%' OR a.event_type ILIKE '%%VISITOR%%' THEN 'Settings & Security'
                     WHEN a.event_type ILIKE '%%KNOWLEDGE%%' OR a.event_type ILIKE '%%AI%%' THEN 'AI & KB'
                     WHEN a.event_type ILIKE '%%AGENT%%' OR a.event_type ILIKE '%%ASSIGN%%' OR a.event_type ILIKE '%%HANDOVER%%' THEN 'Routing & Handover'
                     ELSE 'Live Chat Operations'
                   END AS category,
                   a.action,
                   COALESCE(a.resource, a.resource_type, '-') AS resource,
                   COALESCE(a.resource_type, 'live_chat') AS resource_type,
                   COALESCE(a.status, 'Success') AS status,
                   COALESCE(a.changes, '{}'::jsonb) AS details
            FROM public.audit_logs a
            LEFT JOIN public.profiles p ON p.id = a.user_id
            WHERE (%s::UUID IS NULL OR a.school_id = %s::UUID)
              AND (
                a.module = 'LIVE_CHAT'
                OR a.event_type ILIKE '%%LIVE_CHAT%%'
                OR COALESCE(a.resource_type, '') ILIKE 'live_chat%%'
              )

            UNION ALL

            SELECT h.id::TEXT AS id,
                   h.created_at,
                   COALESCE(
                     NULLIF(TRIM(ap.full_name), ''),
                     NULLIF(TRIM(np.full_name), ''),
                     'Auto Router'
                   ) AS actor_name,
                   COALESCE(ap.role, 'router') AS actor_role,
                   COALESCE(h.strategy, 'ASSIGNMENT') AS event_type,
                   'Routing & Handover' AS category,
                   COALESCE(h.reason, 'Conversation routing event') ||
                     CASE WHEN np.full_name IS NOT NULL THEN ' -> ' || np.full_name ELSE '' END AS action,
                   COALESCE(c.reference_number, h.conversation_id::TEXT) AS resource,
                   'live_chat_assignment_history' AS resource_type,
                   'Success' AS status,
                   jsonb_build_object(
                     'strategy', h.strategy,
                     'previous_agent_id', h.previous_agent_id,
                     'new_agent_id', h.new_agent_id,
                     'new_team_id', h.new_team_id,
                     'reason', h.reason
                   ) AS details
            FROM public.live_chat_assignment_history h
            LEFT JOIN public.live_chat_conversations c ON c.id = h.conversation_id
            LEFT JOIN public.profiles ap ON ap.id = h.assigned_by
            LEFT JOIN public.profiles np ON np.id = h.new_agent_id
            WHERE (%s::UUID IS NULL OR h.school_id = %s::UUID)

            UNION ALL

            SELECT al.id::TEXT AS id,
                   al.created_at,
                   'Automation Engine' AS actor_name,
                   'automation' AS actor_role,
                   al.trigger_event AS event_type,
                   'Automation' AS category,
                   COALESCE(r.rule_name, al.execution_key) AS action,
                   COALESCE(c.reference_number, al.conversation_id::TEXT, '-') AS resource,
                   'live_chat_automation_logs' AS resource_type,
                   'Success' AS status,
                   al.action_result AS details
            FROM public.live_chat_automation_logs al
            LEFT JOIN public.live_chat_automation_rules r ON r.id = al.rule_id
            LEFT JOIN public.live_chat_conversations c ON c.id = al.conversation_id
            WHERE (%s::UUID IS NULL OR al.school_id = %s::UUID)
        ) combined
        WHERE (%s::TEXT IS NULL OR %s::TEXT = '' OR %s::TEXT = 'ALL' OR combined.category = %s::TEXT)
        ORDER BY combined.created_at DESC
        LIMIT %s;
        """,
        (eff_school, eff_school, eff_school, eff_school, eff_school, eff_school, category, category, category, category, limit),
    )
    return {"success": True, "data": json.loads(json.dumps(rows, default=str))}


@router.get("/admin/export")
async def export_lc_conversations(format: str = Query("csv"), tab: str = Query("ALL"), user=Depends(get_current_user)):
    _check_lc_permission(user, "live_chat.export")
    eff_school = _resolve_school_id(user)
    rows = await exec_sql(
        "SELECT public.fn_lc_admin_get_inbox(%s::UUID, %s::UUID, %s, %s::JSONB) AS res;",
        (eff_school, str(user["id"]), user.get("role") or "", json.dumps({"tab": tab, "page": 1, "page_size": 100})),
    )
    items = (rows[0]["res"] or {}).get("data", []) if rows else []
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
    uid = str(payload.get("sub") or payload.get("user_id") or "")
    if not uid:
        await websocket.close(code=4401)
        return

    role = str(payload.get("role") or "").lower()
    school_id = str(payload.get("school_id") or "")
    try:
        prows = await exec_sql("SELECT role, school_id FROM public.profiles WHERE id = %s::UUID LIMIT 1;", (uid,))
        if prows:
            role = str(prows[0].get("role") or role).lower()
            school_id = str(prows[0].get("school_id") or school_id)
    except Exception:
        pass

    inbox_key = "*" if role == "super_admin" else (school_id or "11111111-1111-1111-1111-111111111111")
    await live_chat_ws_manager.connect_inbox(websocket, inbox_key, uid)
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
    school_id = ""
    uid = None

    if token:
        payload = _decode_ws_jwt(token)
        if not payload:
            await websocket.close(code=4401)
            return
        uid = str(payload.get("sub") or payload.get("user_id") or "")
        school_id = str(payload.get("school_id") or "")
        if not uid:
            await websocket.close(code=4401)
            return
        participant_type = "AGENT"
    elif session_token:
        try:
            conv = await _verify_visitor_conversation(conversation_id, session_token)
            school_id = str(conv["school_id"])
            participant_type = "VISITOR"
        except Exception:
            await websocket.close(code=4403)
            return
    else:
        await websocket.close(code=4401)
        return

    await live_chat_ws_manager.connect_conversation(
        websocket, conversation_id, participant_type, school_id, session_token=session_token, user_id=uid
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
