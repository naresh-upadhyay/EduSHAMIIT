from fastapi import APIRouter, Depends, HTTPException, Query, UploadFile, File
from typing import Optional, List
from datetime import datetime, timedelta, timezone
import random
import uuid
import httpx
from pydantic import BaseModel

from app.config import settings
from app.middleware.auth import get_current_user, require_permission, is_cross_institution_caller
from app.services.rbac_service import has_permission
from app.services.supabase_client import get_supabase

router = APIRouter()

require_super_admin_or_director = require_permission("it_support.screen.main.view", "it_support.screen.main.read")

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

class MessageCreate(BaseModel):
    sender_id: str
    message: str
    message_type: Optional[str] = "conversation" # 'conversation' or 'note'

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
    resolved_t = sum(1 for s in all_status if s == "Resolved")
    closed_t = sum(1 for s in all_status if s == "Closed")

    stats = {
        "total": {"value": total_t, "trend": "0%", "is_up": True},
        "open": {"value": open_t, "trend": "0%", "is_up": True},
        "in_progress": {"value": in_prog_t, "trend": "0%", "is_up": True},
        "pending": {"value": pending_t, "trend": "0%", "is_up": True},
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
        "subject": "subject",
        "priority": "priority",
        "status": "status",
        "category": "category",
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
    sb = get_supabase()
    scoped_institute_id = _assert_ticket_tenant_access(user, ticket.institute_id) or ticket.institute_id

    # Generate readable ticket code
    year = datetime.utcnow().year
    random_seq = random.randint(1000, 9999)
    ticket_code = f"TKT-{year}-{random_seq}"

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

    payload = {
        "ticket_code": ticket_code,
        "institute_id": scoped_institute_id,
        "subject": ticket.subject,
        "description": ticket.description,
        "category": norm_category,
        "priority": norm_priority,
        "requested_by_id": ticket.requested_by_id,
        "assigned_to_id": ticket.assigned_to_id,
        "status": "Open"
    }

    res = await sb.table("it_support_tickets").insert(payload).aexecute()
    if not res.data:
        raise HTTPException(status_code=400, detail="Failed to create ticket")

    # Seed initial message with description if provided
    created_ticket = res.data[0]
    if ticket.description:
        await sb.table("it_support_ticket_messages").insert({
            "ticket_id": created_ticket["id"],
            "sender_id": ticket.requested_by_id,
            "message": ticket.description,
            "message_type": "conversation"
        }).aexecute()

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
            r[out_key] = users_by_id.get(str(uid)) if uid else None
    return rows

@router.put("/tickets/{ticket_id}")
async def update_ticket(ticket_id: str, ticket: TicketUpdate, user=Depends(require_super_admin_or_director)):
    sb = get_supabase()

    # Verify ticket exists & tenant ownership
    check_res = await sb.table("it_support_tickets").select("id, institute_id").eq("id", ticket_id).maybe_single().aexecute()
    if not check_res.data:
        raise HTTPException(status_code=404, detail="Ticket not found")
    _assert_ticket_tenant_access(user, check_res.data.get("institute_id"))

    update_payload = {}
    if ticket.status is not None:
        update_payload["status"] = ticket.status
    if ticket.priority is not None:
        update_payload["priority"] = ticket.priority
    if ticket.category is not None:
        update_payload["category"] = ticket.category
    if ticket.assigned_to_id is not None:
        update_payload["assigned_to_id"] = ticket.assigned_to_id if ticket.assigned_to_id != "" else None
    
    update_payload["updated_at"] = datetime.now(timezone.utc).isoformat()

    res = await sb.table("it_support_tickets").update(update_payload).eq("id", ticket_id).aexecute()
    if not res.data:
        raise HTTPException(status_code=400, detail="Failed to update ticket")
    
    return {"success": True, "data": res.data[0]}

@router.delete("/tickets/{ticket_id}")
async def delete_ticket(ticket_id: str, user=Depends(require_super_admin_or_director)):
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
    sb = get_supabase()
    check_res = await sb.table("it_support_tickets").select("id, institute_id").eq("id", ticket_id).maybe_single().aexecute()
    if not check_res.data:
        raise HTTPException(status_code=404, detail="Ticket not found")
    _assert_ticket_tenant_access(user, check_res.data.get("institute_id"))

    payload = {
        "ticket_id": ticket_id,
        "sender_id": msg.sender_id,
        "message": msg.message,
        "message_type": msg.message_type
    }

    res = await sb.table("it_support_ticket_messages").insert(payload).aexecute()
    if not res.data:
        raise HTTPException(status_code=400, detail="Failed to post message")

    # Update ticket's updated_at timestamp
    await sb.table("it_support_tickets").update({
        "updated_at": datetime.now(timezone.utc).isoformat()
    }).eq("id", ticket_id).aexecute()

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
    extension = safe_name.rsplit(".", 1)[-1].lower() if "." in safe_name else "bin"
    attachment_id = str(uuid.uuid4())
    
    # Upload to Supabase Storage
    storage_path = f"documents/support/{ticket_id}/{attachment_id}.{extension}"
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    storage_url = f"{supabase_url}/storage/v1/object/{storage_path}"
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": file.content_type or "application/octet-stream",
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
