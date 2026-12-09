from fastapi import APIRouter, Depends, HTTPException, Query
from typing import Optional, List
from datetime import datetime, timezone
from pydantic import BaseModel

from app.middleware.auth import get_current_user, require_permission, is_cross_institution_caller, resolve_school_id
from app.services.supabase_client import get_supabase

router = APIRouter()

require_super_admin_or_director = require_permission("notices.screen.main.view", "notices.screen.main.read")

# ===========================================================
# Schemas
# ===========================================================
class AnnouncementCreate(BaseModel):
    title: str
    description: Optional[str] = None
    audience: List[str]
    school_id: Optional[str] = None # NULL means 'All Institutions'
    priority: Optional[str] = "Medium"
    status: Optional[str] = "Draft"
    scheduled_at: Optional[datetime] = None
    published_at: Optional[datetime] = None
    expires_at: Optional[datetime] = None

class AnnouncementUpdate(BaseModel):
    title: Optional[str] = None
    description: Optional[str] = None
    audience: Optional[List[str]] = None
    school_id: Optional[str] = None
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
    school_id: Optional[str] = Query(None),
    user=Depends(require_super_admin_or_director),
):
    sb = get_supabase()
    is_cross_inst = is_cross_institution_caller(user)
    try:
        q = sb.table("notifications").select("id, status, school_id").eq("category", "announcement")
        if not is_cross_inst:
            q = q.eq("school_id", resolve_school_id(user))
        elif school_id and school_id not in ("All Institutions", "Global"):
            q = q.eq("school_id", school_id)
        res = await q.aexecute()
        rows = res.data or []
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Database query failed: {e}")

    total = len(rows)
    published = sum(1 for r in rows if r.get("status") == "Published")
    draft = sum(1 for r in rows if r.get("status") == "Draft")

    return {
        "success": True,
        "data": {
            "total": total,
            "published": published,
            "scheduled": 0,
            "draft": draft,
            "expired": 0,
            "audience_breakdown": {"All": total}
        }
    }

from app.utils.sanitizer import sanitize_search_input

@router.get("")
async def list_announcements(
    status: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    audience: Optional[str] = Query(None),
    school_id: Optional[str] = Query(None),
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
        eff_school = resolve_school_id(user, None if school_id in (None, "", "All Institutions", "Global") else school_id)
        q = q.eq("school_id", eff_school)
    elif school_id and school_id not in ("All Institutions", "Global"):
        q = q.eq("school_id", school_id)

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
        "school_id": "school_id",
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
async def create_announcement(announcement: AnnouncementCreate, user=Depends(require_super_admin_or_director)):
    sb = get_supabase()
    is_cross_inst = is_cross_institution_caller(user)
    target_school = (
        announcement.school_id
        if is_cross_inst
        else resolve_school_id(user, announcement.school_id)
    )

    payload = {
        "title": announcement.title,
        "message": announcement.description or announcement.title,
        "body": announcement.description or announcement.title,
        "type": "announcement",
        "category": "announcement",
        "school_id": target_school,
        "is_read": False,
        "created_at": datetime.now(timezone.utc).isoformat()
    }

    try:
        res = await sb.table("notifications").insert(payload).aexecute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to create announcement")
        return {"success": True, "data": res.data[0]}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Database write failed: {e}")

@router.put("/{id}")
async def update_announcement(id: str, announcement: AnnouncementUpdate, user=Depends(require_super_admin_or_director)):
    sb = get_supabase()
    is_cross_inst = is_cross_institution_caller(user)
    if not is_cross_inst:
        caller_school = resolve_school_id(user)
        existing = await sb.table("notifications").select("id, school_id").eq("id", id).maybe_single().aexecute()
        if not existing.data:
            raise HTTPException(status_code=404, detail="Announcement not found")
        if str(existing.data.get("school_id") or "") != caller_school:
            raise HTTPException(status_code=403, detail="Access denied: Announcement belongs to another institute")

    payload = {}
    if announcement.title is not None:
        payload["title"] = announcement.title
    if announcement.description is not None:
        payload["message"] = announcement.description
    if announcement.school_id is not None and is_cross_inst:
        payload["school_id"] = announcement.school_id

    payload["updated_at"] = datetime.now(timezone.utc).isoformat()

    try:
        res = await sb.table("notifications").update(payload).eq("id", id).aexecute()
        if not res.data:
            raise HTTPException(status_code=500, detail="Failed to update announcement")
        return {"success": True, "data": res.data[0]}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Database write failed: {e}")

@router.delete("/{id}")
async def delete_announcement(id: str, user=Depends(require_super_admin_or_director)):
    sb = get_supabase()
    is_cross_inst = is_cross_institution_caller(user)
    if not is_cross_inst:
        caller_school = resolve_school_id(user)
        existing = await sb.table("notifications").select("id, school_id").eq("id", id).maybe_single().aexecute()
        if not existing.data:
            raise HTTPException(status_code=404, detail="Announcement not found")
        if str(existing.data.get("school_id") or "") != caller_school:
            raise HTTPException(status_code=403, detail="Access denied: Announcement belongs to another institute")
    try:
        await sb.table("notifications").delete().eq("id", id).aexecute()
        return {"success": True, "message": "Announcement deleted successfully"}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Database delete failed: {e}")
