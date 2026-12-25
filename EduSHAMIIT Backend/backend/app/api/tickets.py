from fastapi import APIRouter, Depends, HTTPException, Query, UploadFile, File
from typing import Optional, List, Dict, Any, Literal
from datetime import datetime, timedelta, timezone
import random
import uuid
import httpx
from pydantic import BaseModel

from app.config import settings
from app.middleware.auth import get_current_user, require_permission, is_cross_institution_caller
from app.services.rbac_service import has_permission
from app.services.supabase_client import get_supabase
from app.services.notification_hub import emit_notification, emit_role_notifications

router = APIRouter()

require_super_admin_or_director = require_permission("it_support.screen.main.view", "it_support.screen.main.read")

_VALID_STATUSES = ("Open", "In Progress", "Pending User", "Escalated", "Resolved", "Closed")
_VALID_PRIORITIES = ("Low", "Medium", "High", "Critical")
_SLA_HOURS = {"Critical": 4, "High": 8, "Medium": 24, "Low": 72}
_ALLOWED_TICKET_EXTS = {"png", "jpg", "jpeg", "webp", "gif", "pdf", "csv", "txt", "doc", "docx", "xls", "xlsx", "zip"}
_ALLOWED_TICKET_MIMES = {
    "image/png", "image/jpeg", "image/webp", "image/gif", "application/pdf",
    "text/csv", "text/plain", "application/msword",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    "application/vnd.ms-excel",
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    "application/zip", "application/octet-stream",
}


def _validate_uuid(raw_id: str, label: str = "ticket_id") -> str:
    try:
        return str(uuid.UUID(str(raw_id).strip()))
    except Exception:
        raise HTTPException(status_code=400, detail=f"Invalid {label} format")

# ===========================================================
# Schemas
# ===========================================================
class TicketCreate(BaseModel):
    subject: str
    description: Optional[str] = None
    category: str
    priority: str
    institute_id: Optional[str] = None
    requested_by_id: str
    assigned_to_id: Optional[str] = None

class TicketUpdate(BaseModel):
    status: Optional[str] = None
    priority: Optional[str] = None
    category: Optional[str] = None
    assigned_to_id: Optional[str] = None
    resolution_summary: Optional[str] = None

class MessageCreate(BaseModel):
    sender_id: Optional[str] = None
    message: str
    message_type: Literal["conversation", "note"] = "conversation" # 'conversation' or 'note'

# ===========================================================
# Endpoints
# ===========================================================

@router.get("/tickets")
async def list_tickets(
    status: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    institute_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    user=Depends(require_super_admin_or_director)
):
    sb = get_supabase()
    is_cross_inst = is_cross_institution_caller(user)
    if not is_cross_inst:
        caller_institute_id = user.get("effective_institute_id") or user.get("institute_id")
        if not caller_institute_id:
            raise HTTPException(status_code=403, detail="Institute context required")
        institute_id = str(caller_institute_id)

    # 1. Fetch counts/stats dynamically
    try:
        counts_q = sb.table("it_support_tickets").select("status")
        if institute_id and institute_id != "All Institutions":
            counts_q = counts_q.eq("institute_id", institute_id)
        counts_res = await counts_q.aexecute()
        all_status = [x.get("status") for x in counts_res.data or []]
    except Exception as ce:
        print(f"Error fetching ticket status counts: {ce}", flush=True)
        all_status = []

    total_t = len(all_status)
    open_t = sum(1 for s in all_status if s == "Open")
    in_prog_t = sum(1 for s in all_status if s == "In Progress")
    pending_t = sum(1 for s in all_status if s == "Pending User")
    escalated_t = sum(1 for s in all_status if s == "Escalated")
    resolved_t = sum(1 for s in all_status if s == "Resolved")
    closed_t = sum(1 for s in all_status if s == "Closed")

    stats = {
        "total": {"value": total_t, "trend": "0%", "is_up": True},
        "open": {"value": open_t, "trend": "0%", "is_up": True},
        "in_progress": {"value": in_prog_t, "trend": "0%", "is_up": True},
        "pending": {"value": pending_t, "trend": "0%", "is_up": True},
        "escalated": {"value": escalated_t, "trend": "0%", "is_up": False},
        "resolved": {"value": resolved_t, "trend": "0%", "is_up": True},
        "closed": {"value": closed_t, "trend": "0%", "is_up": True}
    }

    # 2. Build Query
    q = sb.table("it_support_tickets").select(
        "*, institute:institutes(name)"
    ).count("exact")

    if status and status != "All Status":
        q = q.eq("status", status)
    if priority and priority != "All Priorities":
        q = q.eq("priority", priority)
    if category and category != "All Categories":
        q = q.eq("category", category)
    if institute_id and institute_id != "All Institutions":
        q = q.eq("institute_id", institute_id)

    if search:
        search_escaped = f"%{search}%"
        q = q.or_(f"ticket_code.ilike.{search_escaped},subject.ilike.{search_escaped},description.ilike.{search_escaped},category.ilike.{search_escaped}")

    sort_col_map = {
        "ticket_code": "ticket_code",
        "ticket_number": "ticket_code",
        "subject": "subject",
        "priority": "priority",
        "status": "status",
        "category": "category",
        "sla_due_at": "sla_due_at",
        "updated_at": "updated_at",
        "created_at": "created_at",
    }
    sort_col = sort_col_map.get((sort_by or "created_at").lower(), "created_at")
    eff_asc = (sort_dir or sort_order or "DESC").upper() == "ASC"
    offset = (page - 1) * page_size
    q = q.order(sort_col, ascending=eff_asc).limit(page_size).offset(offset)

    res = await q.aexecute()
    tickets = await _attach_user_summaries(
        sb,
        res.data or [],
        [("requested_by_id", "requested_by"), ("assigned_to_id", "assigned_to")],
    )
    now_utc = datetime.now(timezone.utc)
    if tickets:
        t_ids = [t["id"] for t in tickets if t.get("id")]
        msg_counts: Dict[str, int] = {}
        note_counts: Dict[str, int] = {}
        att_counts: Dict[str, int] = {}
        try:
            m_res = await sb.table("it_support_ticket_messages").select("ticket_id, message_type").in_("ticket_id", t_ids).aexecute()
            for m in (m_res.data or []):
                tid = str(m.get("ticket_id"))
                if m.get("message_type") == "note":
                    note_counts[tid] = note_counts.get(tid, 0) + 1
                else:
                    msg_counts[tid] = msg_counts.get(tid, 0) + 1
        except Exception:
            pass
        try:
            a_res = await sb.table("it_support_ticket_attachments").select("ticket_id").in_("ticket_id", t_ids).aexecute()
            for a in (a_res.data or []):
                tid = str(a.get("ticket_id"))
                att_counts[tid] = att_counts.get(tid, 0) + 1
        except Exception:
            pass
        for t in tickets:
            tid = str(t.get("id"))
            t["messages_count"] = msg_counts.get(tid, 0)
            t["notes_count"] = note_counts.get(tid, 0)
            t["attachments_count"] = att_counts.get(tid, 0)
            breached = False
            sla_raw = t.get("sla_due_at")
            if sla_raw and t.get("status") not in ("Resolved", "Closed"):
                try:
                    dt = datetime.fromisoformat(str(sla_raw).replace("Z", "+00:00"))
                    breached = dt < now_utc
                except Exception:
                    pass
            t["is_sla_breached"] = breached
    total_records = res.count or len(tickets)

    return {
        "success": True,
        "data": {
            "tickets": tickets,
            "total_records": total_records,
            "stats": stats
        }
    }

def _assert_ticket_tenant_access(user: dict, ticket_institute_id: Optional[str]) -> str:
    if is_cross_institution_caller(user):
        return str(ticket_institute_id or "")
    caller_institute_id = user.get("effective_institute_id") or user.get("institute_id")
    if not caller_institute_id:
        raise HTTPException(status_code=403, detail="Institute context required")
    if ticket_institute_id and str(ticket_institute_id).lower() != str(caller_institute_id).lower():
        raise HTTPException(status_code=403, detail="Access denied: Ticket belongs to another institute")
    return str(caller_institute_id)


@router.get("/tickets/{ticket_id}")
async def get_ticket(ticket_id: str, user=Depends(require_super_admin_or_director)):
    ticket_id = _validate_uuid(ticket_id, "ticket_id")
    sb = get_supabase()
    res = await sb.table("it_support_tickets").select(
        "*, institute:institutes(*)"
    ).eq("id", ticket_id).maybe_single().aexecute()

    if not res.data:
        raise HTTPException(status_code=404, detail="Ticket not found")
    _assert_ticket_tenant_access(user, res.data.get("institute_id"))
    enriched = await _attach_user_summaries(
        sb,
        [res.data],
        [("requested_by_id", "requested_by"), ("assigned_to_id", "assigned_to")],
    )
    return {"success": True, "data": enriched[0]}

@router.post("/tickets")
async def create_ticket(ticket: TicketCreate, user=Depends(require_super_admin_or_director)):
    if not (ticket.subject or "").strip():
        raise HTTPException(status_code=400, detail="Ticket subject is required")
    sb = get_supabase()
    req_by = _validate_uuid(ticket.requested_by_id, "requested_by_id")
    asg_id = _validate_uuid(ticket.assigned_to_id, "assigned_to_id") if ticket.assigned_to_id else None
    scoped_institute_id = _assert_ticket_tenant_access(user, ticket.institute_id) or ticket.institute_id
    if scoped_institute_id:
        scoped_institute_id = _validate_uuid(scoped_institute_id, "institute_id")

    # Generate collision-resistant readable ticket code
    year = datetime.now(timezone.utc).year
    ticket_code = f"TKT-{year}-{random.randint(1000, 9999)}"
    for _ in range(5):
        exists = await sb.table("it_support_tickets").select("id").eq("ticket_code", ticket_code).limit(1).aexecute()
        if not exists.data:
            break
        ticket_code = f"TKT-{year}-{uuid.uuid4().hex[:6].upper()}"

    allowed_categories = {
        "login / access": "Login / Access",
        "academics": "Academics",
        "fees": "Fees",
        "documents": "Documents",
        "notifications": "Notifications",
        "library": "Library",
        "transport": "Transport",
        "performance": "Performance",
        "user management": "User Management",
        "system": "System",
        "technical": "System",
        "others": "Others",
        "other": "Others",
        "partner onboarding": "Partner Onboarding",
        "custom domain & ssl": "Custom Domain & SSL",
        "quota & licensing": "Quota & Licensing",
        "billing & revshare": "Billing & RevShare",
        "api & webhooks": "API & Webhooks",
        "livekit & media": "LiveKit & Media",
        "security & rbac": "Security & RBAC",
        "data & backups": "Data & Backups",
    }
    raw_cat = (ticket.category or "System").strip().lower()
    norm_category = allowed_categories.get(raw_cat)
    if not norm_category:
        raise HTTPException(status_code=422, detail=f"Invalid ticket category: {ticket.category}")

    allowed_priorities = {"low": "Low", "medium": "Medium", "high": "High", "critical": "Critical"}
    raw_pri = (ticket.priority or "Medium").strip().lower()
    norm_priority = allowed_priorities.get(raw_pri)
    if not norm_priority:
        raise HTTPException(status_code=422, detail=f"Invalid ticket priority: {ticket.priority}")

    sla_due = (datetime.now(timezone.utc) + timedelta(hours=_SLA_HOURS.get(norm_priority, 24))).isoformat()
    payload = {
        "ticket_code": ticket_code,
        "institute_id": scoped_institute_id,
        "subject": ticket.subject.strip(),
        "description": (ticket.description or "").strip() or None,
        "category": norm_category,
        "priority": norm_priority,
        "requested_by_id": req_by,
        "assigned_to_id": asg_id,
        "sla_due_at": sla_due,
        "status": "Open"
    }

    res = await sb.table("it_support_tickets").insert(payload).aexecute()
    if not res.data:
        raise HTTPException(status_code=400, detail="Failed to create ticket")

    # Seed initial message with description if provided
    created_ticket = res.data[0]
    if (ticket.description or "").strip():
        await sb.table("it_support_ticket_messages").insert({
            "ticket_id": created_ticket["id"],
            "sender_id": req_by,
            "message": ticket.description.strip(),
            "message_type": "conversation"
        }).aexecute()

    tid = str(created_ticket["id"])
    caller_id = str(user.get("id") or "")
    if asg_id and str(asg_id) != caller_id:
        await emit_notification(
            title=f"Support Ticket Assigned: {ticket_code}",
            message=f"{ticket.subject.strip()} ({norm_priority}) was assigned to you.",
            notif_type="ticket",
            category="Support",
            priority="high" if norm_priority in ("High", "Critical") else "normal",
            institute_id=scoped_institute_id,
            user_id=str(asg_id),
            reference_id=tid,
            reference_type="it_support_ticket",
            portal_scope="admin",
            actor_id=caller_id or None,
            actor_name=user.get("full_name"),
        )
    elif scoped_institute_id:
        await emit_role_notifications(
            institute_id=scoped_institute_id,
            roles=("super_admin", "admin", "institute_admin", "it_support"),
            permission_keys=("it_support.screen.main.view", "it_support.screen.main.manage"),
            title=f"New Support Ticket: {ticket_code}",
            message=f"{ticket.subject.strip()} ({norm_priority})",
            notif_type="ticket",
            category="Support",
            priority="high" if norm_priority in ("High", "Critical") else "normal",
            reference_id=tid,
            reference_type="it_support_ticket",
            portal_scope="admin",
            exclude_user_id=caller_id or None,
        )

    return {"success": True, "data": created_ticket}


async def _attach_user_summaries(sb, rows: List[dict], field_pairs: List[tuple]) -> List[dict]:
    """Hydrate nested user dicts from profiles/platform_users without PostgREST FK hints."""
    if not rows:
        return rows
    user_ids = set()
    for r in rows:
        for id_key, _ in field_pairs:
            val = r.get(id_key)
            if val:
                user_ids.add(str(val))
    users_by_id: dict = {}
    if user_ids:
        id_list = list(user_ids)
        try:
            prof_res = await sb.table("profiles").select("id, full_name, role, email, avatar_url").in_("id", id_list).aexecute()
            for u in (prof_res.data or []):
                users_by_id[str(u["id"])] = {
                    "full_name": u.get("full_name"),
                    "role": u.get("role"),
                    "email": u.get("email"),
                    "avatar_url": u.get("avatar_url"),
                }
        except Exception:
            pass
        missing = [uid for uid in id_list if uid not in users_by_id]
        if missing:
            try:
                plat_res = await sb.table("platform_users").select("id, full_name, email, avatar_url").in_("id", missing).aexecute()
                for u in (plat_res.data or []):
                    users_by_id[str(u["id"])] = {
                        "full_name": u.get("full_name"),
                        "role": "platform",
                        "email": u.get("email"),
                        "avatar_url": u.get("avatar_url"),
                    }
            except Exception:
                pass
    for r in rows:
        for id_key, out_key in field_pairs:
            uid = r.get(id_key)
            summary = users_by_id.get(str(uid)) if uid else None
            r[out_key] = {**summary, "id": str(uid)} if summary else None
    return rows

@router.post("/tickets/bulk-action")
async def bulk_action_tickets(payload: Dict[str, Any], user=Depends(require_super_admin_or_director)):
    sb = get_supabase()
    raw_ids = [str(i) for i in (payload.get("ticket_ids") or payload.get("ids") or []) if i]
    action = str(payload.get("action") or "").strip().lower()
    if not raw_ids:
        raise HTTPException(status_code=400, detail="Select at least one ticket")
    if action not in ("delete", "status", "priority", "assign"):
        raise HTTPException(status_code=400, detail="Unsupported ticket bulk action")
    ids = [_validate_uuid(tid, "ticket_id") for tid in raw_ids]
    target_status = None
    target_priority = None
    target_assignee = None
    if action == "status":
        target_status = str(payload.get("status") or "Closed").strip()
        if target_status not in _VALID_STATUSES:
            raise HTTPException(status_code=400, detail=f"Invalid ticket status: {target_status}")
    elif action == "priority":
        target_priority = str(payload.get("priority") or "High").strip()
        if target_priority not in _VALID_PRIORITIES:
            raise HTTPException(status_code=400, detail=f"Invalid ticket priority: {target_priority}")
    elif action == "assign":
        raw_asg = payload.get("assigned_to_id")
        target_assignee = _validate_uuid(str(raw_asg), "assigned_to_id") if raw_asg else None

    from app.services.db_pool import call_sp
    is_cross_inst = is_cross_institution_caller(user)
    caller_inst = None if is_cross_inst else (user.get("effective_institute_id") or user.get("institute_id"))
    partner_id = str(user.get("partner_id") or "").strip() or None
    if partner_id and user.get("is_root_platform_owner"):
        partner_id = None
    try:
        bulk_res = await call_sp(
            "fn_tickets_bulk_action",
            "%s::UUID[], %s, %s, %s, %s::UUID, %s::UUID, %s::BOOLEAN, %s::UUID",
            (ids, action, target_status, target_priority, target_assignee, caller_inst, is_cross_inst, partner_id),
        ) or {"results": [], "processed": len(ids)}
    except Exception as e:
        msg = str(e)
        if "NOT_FOUND:" in msg:
            raise HTTPException(status_code=404, detail="Ticket not found")
        if "FORBIDDEN:" in msg:
            raise HTTPException(status_code=403, detail="Access denied: ticket belongs to another tenant")
        raise
    return {"success": True, "data": bulk_res}

@router.put("/tickets/{ticket_id}")
async def update_ticket(ticket_id: str, ticket: TicketUpdate, user=Depends(require_super_admin_or_director)):
    ticket_id = _validate_uuid(ticket_id, "ticket_id")
    sb = get_supabase()

    # Verify ticket exists & tenant ownership
    check_res = await sb.table("it_support_tickets").select("id, institute_id, ticket_code, subject, requested_by_id, assigned_to_id, status, priority, created_at, resolved_at").eq("id", ticket_id).maybe_single().aexecute()
    if not check_res.data:
        raise HTTPException(status_code=404, detail="Ticket not found")
    _assert_ticket_tenant_access(user, check_res.data.get("institute_id"))

    update_payload: Dict[str, Any] = {}
    if ticket.status is not None:
        if ticket.status not in _VALID_STATUSES:
            raise HTTPException(status_code=400, detail=f"Invalid ticket status: {ticket.status}")
        update_payload["status"] = ticket.status
        if ticket.status in ("Resolved", "Closed"):
            update_payload["resolved_at"] = check_res.data.get("resolved_at") or datetime.now(timezone.utc).isoformat()
        else:
            update_payload["resolved_at"] = None
    if ticket.priority is not None:
        if ticket.priority not in _VALID_PRIORITIES:
            raise HTTPException(status_code=400, detail=f"Invalid ticket priority: {ticket.priority}")
        update_payload["priority"] = ticket.priority
        eff_status = ticket.status or check_res.data.get("status")
        if eff_status not in ("Resolved", "Closed") and check_res.data.get("created_at"):
            try:
                c_dt = datetime.fromisoformat(str(check_res.data["created_at"]).replace("Z", "+00:00"))
                update_payload["sla_due_at"] = (c_dt + timedelta(hours=_SLA_HOURS[ticket.priority])).isoformat()
            except Exception:
                pass
    if ticket.category is not None:
        update_payload["category"] = ticket.category
    if ticket.resolution_summary is not None:
        update_payload["resolution_summary"] = ticket.resolution_summary
    if ticket.assigned_to_id is not None:
        update_payload["assigned_to_id"] = _validate_uuid(ticket.assigned_to_id, "assigned_to_id") if ticket.assigned_to_id != "" else None
    
    update_payload["updated_at"] = datetime.now(timezone.utc).isoformat()

    res = await sb.table("it_support_tickets").update(update_payload).eq("id", ticket_id).aexecute()
    if not res.data:
        raise HTTPException(status_code=400, detail="Failed to update ticket")

    prev = check_res.data
    caller_id = str(user.get("id") or "")
    tcode = str(prev.get("ticket_code") or "Ticket")
    t_inst = str(prev.get("institute_id") or "") or None
    new_asg = update_payload.get("assigned_to_id")
    if new_asg and new_asg != str(prev.get("assigned_to_id") or "") and new_asg != caller_id:
        await emit_notification(
            title=f"Ticket Assigned: {tcode}",
            message=f"{prev.get('subject') or 'Support ticket'} has been assigned to you.",
            notif_type="ticket",
            category="Support",
            priority="high",
            institute_id=t_inst,
            user_id=new_asg,
            reference_id=ticket_id,
            reference_type="it_support_ticket",
            portal_scope="admin",
            actor_id=caller_id or None,
            actor_name=user.get("full_name"),
        )
    if ticket.status and ticket.status != prev.get("status"):
        req_by = str(prev.get("requested_by_id") or "")
        if req_by and req_by != caller_id:
            await emit_notification(
                title=f"Ticket {tcode} {ticket.status}",
                message=f"Status updated to '{ticket.status}' on {prev.get('subject') or tcode}.",
                notif_type="ticket",
                category="Support",
                priority="normal",
                institute_id=t_inst,
                user_id=req_by,
                reference_id=ticket_id,
                reference_type="it_support_ticket",
                portal_scope="admin",
                actor_id=caller_id or None,
                actor_name=user.get("full_name"),
            )

    return {"success": True, "data": res.data[0]}

@router.delete("/tickets/{ticket_id}")
async def delete_ticket(ticket_id: str, user=Depends(require_super_admin_or_director)):
    ticket_id = _validate_uuid(ticket_id, "ticket_id")
    sb = get_supabase()
    check_res = await sb.table("it_support_tickets").select("id, institute_id").eq("id", ticket_id).maybe_single().aexecute()
    if not check_res.data:
        raise HTTPException(status_code=404, detail="Ticket not found")
    _assert_ticket_tenant_access(user, check_res.data.get("institute_id"))
    res = await sb.table("it_support_tickets").delete().eq("id", ticket_id).aexecute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Ticket not found or delete failed")
    return {"success": True, "detail": "Ticket deleted successfully"}

# ===========================================================
# Conversation Endpoints
# ===========================================================

@router.get("/tickets/{ticket_id}/messages")
async def list_ticket_messages(ticket_id: str, user=Depends(require_super_admin_or_director)):
    ticket_id = _validate_uuid(ticket_id, "ticket_id")
    sb = get_supabase()
    check_res = await sb.table("it_support_tickets").select("id, institute_id").eq("id", ticket_id).maybe_single().aexecute()
    if not check_res.data:
        raise HTTPException(status_code=404, detail="Ticket not found")
    _assert_ticket_tenant_access(user, check_res.data.get("institute_id"))
    res = await sb.table("it_support_ticket_messages").select("*").eq(
        "ticket_id", ticket_id
    ).order("created_at", ascending=True).aexecute()

    msgs = await _attach_user_summaries(sb, res.data or [], [("sender_id", "sender")])
    return {"success": True, "data": msgs}

@router.post("/tickets/{ticket_id}/messages")
async def post_ticket_message(ticket_id: str, msg: MessageCreate, user=Depends(require_super_admin_or_director)):
    ticket_id = _validate_uuid(ticket_id, "ticket_id")
    if not (msg.message or "").strip():
        raise HTTPException(status_code=400, detail="Message cannot be empty")
    sender_id = str(user.get("id") or "").strip()
    if not sender_id:
        raise HTTPException(status_code=401, detail="Authenticated sender identity required")
    msg_type = msg.message_type
    sb = get_supabase()
    check_res = await sb.table("it_support_tickets").select("id, institute_id, ticket_code, requested_by_id, assigned_to_id, first_response_at").eq("id", ticket_id).maybe_single().aexecute()
    if not check_res.data:
        raise HTTPException(status_code=404, detail="Ticket not found")
    _assert_ticket_tenant_access(user, check_res.data.get("institute_id"))

    payload = {
        "ticket_id": ticket_id,
        "sender_id": sender_id,
        "message": msg.message.strip(),
        "message_type": msg_type
    }

    res = await sb.table("it_support_ticket_messages").insert(payload).aexecute()
    if not res.data:
        raise HTTPException(status_code=400, detail="Failed to post message")

    now_iso = datetime.now(timezone.utc).isoformat()
    t_upd = {"updated_at": now_iso}
    if msg_type == "conversation" and not check_res.data.get("first_response_at"):
        t_upd["first_response_at"] = now_iso
    await sb.table("it_support_tickets").update(t_upd).eq("id", ticket_id).aexecute()

    tinfo = check_res.data
    tcode = str(tinfo.get("ticket_code") or "Ticket")
    for target_uid in {str(tinfo.get("requested_by_id") or ""), str(tinfo.get("assigned_to_id") or "")}:
        if target_uid and target_uid != sender_id:
            await emit_notification(
                title=f"New Reply on {tcode}",
                message=msg.message.strip()[:160],
                notif_type="ticket",
                category="Support",
                priority="normal",
                institute_id=str(tinfo.get("institute_id") or "") or None,
                user_id=target_uid,
                reference_id=ticket_id,
                reference_type="it_support_ticket",
                portal_scope="admin",
                actor_id=sender_id,
                actor_name=user.get("full_name"),
            )

    # Query message with sender details to return
    created_msg = res.data[0]
    msg_res = await sb.table("it_support_ticket_messages").select("*").eq(
        "id", created_msg["id"]
    ).maybe_single().aexecute()
    rows = await _attach_user_summaries(sb, [msg_res.data] if msg_res.data else [], [("sender_id", "sender")])

    return {"success": True, "data": rows[0] if rows else created_msg}


# ===========================================================
# Attachment Endpoints
# ===========================================================

@router.get("/tickets/{ticket_id}/attachments")
async def list_ticket_attachments(ticket_id: str, user=Depends(require_super_admin_or_director)):
    ticket_id = _validate_uuid(ticket_id, "ticket_id")
    sb = get_supabase()
    check_res = await sb.table("it_support_tickets").select("id, institute_id").eq("id", ticket_id).maybe_single().aexecute()
    if not check_res.data:
        raise HTTPException(status_code=404, detail="Ticket not found")
    _assert_ticket_tenant_access(user, check_res.data.get("institute_id"))
    res = await sb.table("it_support_ticket_attachments").select("*").eq("ticket_id", ticket_id).order("created_at", ascending=False).aexecute()
    return {"success": True, "data": res.data or []}


@router.post("/tickets/{ticket_id}/attachments")
async def upload_ticket_attachment(
    ticket_id: str,
    file: UploadFile = File(...),
    user=Depends(require_super_admin_or_director)
):
    ticket_id = _validate_uuid(ticket_id, "ticket_id")
    sb = get_supabase()
    check_res = await sb.table("it_support_tickets").select("id, institute_id").eq("id", ticket_id).maybe_single().aexecute()
    if not check_res.data:
        raise HTTPException(status_code=404, detail="Ticket not found")
    _assert_ticket_tenant_access(user, check_res.data.get("institute_id"))
    file_bytes = await file.read()
    file_size = len(file_bytes)
    
    if file_size > 20 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="File too large (max 20 MB)")
        
    safe_name = file.filename or "attachment"
    extension = safe_name.rsplit(".", 1)[-1].lower() if "." in safe_name else ""
    if extension not in _ALLOWED_TICKET_EXTS:
        raise HTTPException(status_code=400, detail=f"Attachment extension '.{extension}' is not allowed")
    ctype = (file.content_type or "application/octet-stream").split(";", 1)[0].strip().lower()
    if ctype not in _ALLOWED_TICKET_MIMES:
        raise HTTPException(status_code=400, detail=f"Attachment MIME type '{ctype}' is not allowed")
    attachment_id = str(uuid.uuid4())
    
    # Upload to Supabase Storage
    storage_path = f"documents/support/{ticket_id}/{attachment_id}.{extension}"
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    storage_url = f"{supabase_url}/storage/v1/object/{storage_path}"
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": ctype,
        "x-upsert": "true",
    }
    
    try:
        async with httpx.AsyncClient(timeout=30.0) as client:
            upload_response = await client.post(storage_url, headers=headers, content=file_bytes)
        
        if upload_response.status_code not in (200, 201):
            raise HTTPException(
                status_code=500,
                detail=f"Storage upload failed: {upload_response.text}"
            )
    except Exception as e:
        if isinstance(e, HTTPException):
            raise e
        raise HTTPException(status_code=500, detail=f"Storage upload request failed: {str(e)}")
        
    from app.middleware.auth import get_public_supabase_url
    public_url_base = get_public_supabase_url(supabase_url)
    file_url = f"{public_url_base}/storage/v1/object/public/{storage_path}"
    
    payload = {
        "id": attachment_id,
        "ticket_id": ticket_id,
        "file_name": safe_name,
        "file_url": file_url,
        "file_type": file.content_type or "application/octet-stream",
        "file_size": file_size,
        "uploaded_by": user["id"]
    }
    
    res = await sb.table("it_support_ticket_attachments").insert(payload).aexecute()
    if not res.data:
        raise HTTPException(status_code=400, detail="Failed to register attachment in DB")
        
    return {"success": True, "data": res.data[0]}


@router.delete("/tickets/{ticket_id}/attachments/{attachment_id}")
async def delete_ticket_attachment(
    ticket_id: str,
    attachment_id: str,
    user=Depends(require_super_admin_or_director),
):
    ticket_id = _validate_uuid(ticket_id, "ticket_id")
    attachment_id = _validate_uuid(attachment_id, "attachment_id")
    sb = get_supabase()
    check_res = await sb.table("it_support_tickets").select("id, institute_id").eq("id", ticket_id).maybe_single().aexecute()
    if not check_res.data:
        raise HTTPException(status_code=404, detail="Ticket not found")
    _assert_ticket_tenant_access(user, check_res.data.get("institute_id"))
    del_res = await sb.table("it_support_ticket_attachments").delete().eq("id", attachment_id).eq("ticket_id", ticket_id).aexecute()
    if not del_res.data:
        raise HTTPException(status_code=404, detail="Attachment not found")
    return {"success": True, "detail": "Attachment deleted"}
