from fastapi import APIRouter, Depends, HTTPException, Query
from typing import Optional, List
from datetime import datetime, timezone
from pydantic import BaseModel

from app.middleware.auth import get_current_user, require_permission, is_cross_institution_caller, resolve_institute_id
from app.services.supabase_client import get_supabase

router = APIRouter()

require_super_admin_or_director = require_permission("notices.screen.main.view", "notices.screen.main.read")
require_announcement_writer = require_permission("notices.feature.create_edit", "notices.feature.publish_approve")

# ===========================================================
# Schemas
# ===========================================================
class AnnouncementCreate(BaseModel):
    title: str
    description: Optional[str] = None
    audience: List[str]
    institute_id: Optional[str] = None # NULL means 'All Institutions'
    priority: Optional[str] = "Medium"
    status: Optional[str] = "Draft"
    scheduled_at: Optional[datetime] = None
    published_at: Optional[datetime] = None
    expires_at: Optional[datetime] = None

class AnnouncementUpdate(BaseModel):
    title: Optional[str] = None
    description: Optional[str] = None
    audience: Optional[List[str]] = None
    institute_id: Optional[str] = None
    priority: Optional[str] = None
    status: Optional[str] = None
    scheduled_at: Optional[datetime] = None
    published_at: Optional[datetime] = None
    expires_at: Optional[datetime] = None

# ===========================================================
# Endpoints (Using Unified notifications table)
# ===========================================================

@router.get("/stats")
async def get_announcement_stats(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_super_admin_or_director),
):
    sb = get_supabase()
    is_cross_inst = is_cross_institution_caller(user)
    try:
        q = sb.table("notifications").select("id, status, priority, scheduled_at, expires_at, metadata, institute_id").eq("category", "announcement")
        if not is_cross_inst:
            q = q.eq("institute_id", resolve_institute_id(user))
        elif institute_id and institute_id not in ("All Institutions", "Global"):
            q = q.eq("institute_id", institute_id)
        res = await q.aexecute()
        rows = res.data or []
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Database query failed: {e}")

    now_dt = datetime.now(timezone.utc)
    total = len(rows)
    published = sum(1 for r in rows if str(r.get("status") or "").lower() == "published")
    draft = sum(1 for r in rows if str(r.get("status") or "").lower() == "draft")
    scheduled = 0
    expired = 0
    aud_map: dict = {}
    for r in rows:
        st_l = str(r.get("status") or "").lower()
        sched_s = r.get("scheduled_at")
        exp_s = r.get("expires_at")
        if st_l == "scheduled" or (sched_s and st_l == "draft"):
            scheduled += 1
        if exp_s:
            try:
                if datetime.fromisoformat(str(exp_s).replace("Z", "+00:00")) < now_dt:
                    expired += 1
            except Exception:
                pass
        meta = r.get("metadata") if isinstance(r.get("metadata"), dict) else {}
        auds = meta.get("audience") if isinstance(meta.get("audience"), list) else []
        for a in (auds or ["All"]):
            k = str(a).strip() or "All"
            aud_map[k] = aud_map.get(k, 0) + 1

    return {
        "success": True,
        "data": {
            "total": total,
            "published": published,
            "scheduled": scheduled,
            "draft": draft,
            "expired": expired,
            "audience_breakdown": aud_map or {"All": total}
        }
    }

from app.utils.sanitizer import sanitize_search_input

@router.get("")
async def list_announcements(
    status: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    audience: Optional[str] = Query(None),
    institute_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    sort_by: Optional[str] = Query("created_at"),
    sort_order: Optional[str] = Query("desc"),
    user=Depends(require_super_admin_or_director)
):
    sb = get_supabase()
    q = sb.table("notifications").select("*").eq("category", "announcement").count("exact")

    is_cross_inst = is_cross_institution_caller(user)
    if not is_cross_inst:
        eff_institute = resolve_institute_id(user, None if institute_id in (None, "", "All Institutions", "Global") else institute_id)
        q = q.eq("institute_id", eff_institute)
    elif institute_id and institute_id not in ("All Institutions", "Global"):
        q = q.eq("institute_id", institute_id)

    if status and status.lower() not in ("all", "all status"):
        q = q.eq("status", status)
    if priority and priority.lower() not in ("all", "all priorities"):
        q = q.eq("priority", priority.lower())
    if audience and audience.lower() not in ("all", "all audiences"):
        q = q.contains("metadata", {"audience": [audience]})
    if search:
        clean_search = sanitize_search_input(search)
        if clean_search:
            search_escaped = f"%{clean_search}%"
            q = q.or_(f"title.ilike.{search_escaped},message.ilike.{search_escaped}")

    offset = (page - 1) * page_size

    sort_col_map = {
        "title": "title",
        "priority": "priority",
        "status": "status",
        "institute_id": "institute_id",
        "created_at": "created_at",
    }
    sort_col = sort_col_map.get(sort_by or "created_at", "created_at")
    sort_asc = (sort_order or "desc").lower() == "asc"

    q = q.order(sort_col, ascending=sort_asc).limit(page_size).offset(offset)

    try:
        res = await q.aexecute()
        announcements = res.data or []
        total_records = res.count or len(announcements)
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Database query failed: {e}")

    return {
        "success": True,
        "data": {
            "announcements": announcements,
            "total_records": total_records
        }
    }

@router.post("")
async def create_announcement(announcement: AnnouncementCreate, user=Depends(require_announcement_writer)):
    sb = get_supabase()
    is_cross_inst = is_cross_institution_caller(user)
    target_institute = (
        announcement.institute_id
        if is_cross_inst
        else resolve_institute_id(user, announcement.institute_id)
    )

    payload = {
        "title": announcement.title,
        "message": announcement.description or announcement.title,
        "body": announcement.description or announcement.title,
        "type": "announcement",
        "category": "announcement",
        "priority": (announcement.priority or "Medium").lower(),
        "status": announcement.status or "Published",
        "institute_id": target_institute,
        "reference_type": "announcement",
        "action_url": "/admin/notices",
        "portal_scope": "all",
        "actor_id": str(user.get("id")) if user.get("id") else None,
        "actor_name": user.get("full_name"),
        "metadata": {"audience": announcement.audience or []},
        "is_read": False,
        "created_at": datetime.now(timezone.utc).isoformat()
    }

    try:
        res = await sb.table("notifications").insert(payload).aexecute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to create announcement")
        created_ann = res.data[0]
        if target_institute and announcement.audience and str(announcement.status or "Published").lower() in ("published", "active"):
            try:
                from app.services.notification_hub import emit_role_notifications
                await emit_role_notifications(
                    institute_id=target_institute,
                    roles=[str(a).strip().lower() for a in announcement.audience if a],
                    title=announcement.title,
                    message=announcement.description or announcement.title,
                    notif_type="announcement",
                    category="announcement",
                    priority=(announcement.priority or "normal").lower(),
                    reference_id=str(created_ann.get("id") or "") or None,
                    reference_type="announcement",
                    action_url="/admin/notices",
                    portal_scope="all",
                    exclude_user_id=str(user.get("id") or "") or None,
                )
            except Exception:
                pass
        return {"success": True, "data": created_ann}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Database write failed: {e}")

@router.put("/{id}")
async def update_announcement(id: str, announcement: AnnouncementUpdate, user=Depends(require_announcement_writer)):
    sb = get_supabase()
    is_cross_inst = is_cross_institution_caller(user)
    if not is_cross_inst:
        caller_institute = resolve_institute_id(user)
        existing = await sb.table("notifications").select("id, institute_id, metadata").eq("id", id).maybe_single().aexecute()
        if not existing.data:
            raise HTTPException(status_code=404, detail="Announcement not found")
        if str(existing.data.get("institute_id") or "") != caller_institute:
            raise HTTPException(status_code=403, detail="Access denied: Announcement belongs to another institute")

    payload = {}
    if announcement.title is not None:
        payload["title"] = announcement.title
    if announcement.description is not None:
        payload["message"] = announcement.description
        payload["body"] = announcement.description
    if announcement.status is not None:
        payload["status"] = announcement.status
    if announcement.priority is not None:
        payload["priority"] = announcement.priority.lower()
    if announcement.audience is not None:
        payload["metadata"] = {"audience": announcement.audience}
    if announcement.scheduled_at is not None:
        payload["scheduled_at"] = announcement.scheduled_at.isoformat()
    if announcement.published_at is not None:
        payload["published_at"] = announcement.published_at.isoformat()
    if announcement.expires_at is not None:
        payload["expires_at"] = announcement.expires_at.isoformat()
    if announcement.institute_id is not None and is_cross_inst:
        payload["institute_id"] = announcement.institute_id

    payload["updated_at"] = datetime.now(timezone.utc).isoformat()

    try:
        res = await sb.table("notifications").update(payload).eq("id", id).aexecute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to update announcement")
        return {"success": True, "data": res.data[0]}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Database write failed: {e}")

@router.delete("/{id}")
async def delete_announcement(id: str, user=Depends(require_announcement_writer)):
    sb = get_supabase()
    is_cross_inst = is_cross_institution_caller(user)
    if not is_cross_inst:
        caller_institute = resolve_institute_id(user)
        existing = await sb.table("notifications").select("id, institute_id").eq("id", id).maybe_single().aexecute()
        if not existing.data:
            raise HTTPException(status_code=404, detail="Announcement not found")
        if str(existing.data.get("institute_id") or "") != caller_institute:
            raise HTTPException(status_code=403, detail="Access denied: Announcement belongs to another institute")
    try:
        await sb.table("notifications").delete().eq("id", id).aexecute()
        return {"success": True, "message": "Announcement deleted successfully"}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Database delete failed: {e}")
