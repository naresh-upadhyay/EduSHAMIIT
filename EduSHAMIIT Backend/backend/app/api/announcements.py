"""
Unified Announcements Admin API
===============================
100% PostgreSQL Stored-Procedure driven (`fn_admin_announcements_*`).
Includes Public Website sync (`is_public`) via DB trigger into `website_content_items`
so announcements marked Public on the standalone Announcements screen immediately
appear on the public website (`/news-events/announcements`).
"""

from __future__ import annotations

import json
import uuid
from datetime import datetime
from typing import List, Optional

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Query
from pydantic import BaseModel

from app.middleware.auth import (
    is_cross_institution_caller,
    require_permission,
    resolve_institute_id,
)
from app.services.db_pool import call_sp
from app.services.domain_service import invalidate_domain_cache
from app.services.seo_ssr_service import invalidate_seo_ssr_cache, ping_indexnow_for_institute
from app.utils.sanitizer import sanitize_search_input

router = APIRouter()

require_super_admin_or_director = require_permission("notices.screen.main.view", "notices.screen.main.read")
require_announcement_writer = require_permission("notices.feature.create_edit", "notices.feature.publish_approve")


def _safe_uuid(val: Optional[str]) -> Optional[str]:
    if not val:
        return None
    try:
        return str(uuid.UUID(str(val).strip()))
    except Exception:
        return None


# ===========================================================
# Schemas
# ===========================================================
class AnnouncementCreate(BaseModel):
    title: str
    description: Optional[str] = None
    audience: List[str] = []
    institute_id: Optional[str] = None
    campus_id: Optional[str] = None
    priority: Optional[str] = "Medium"
    status: Optional[str] = "Draft"
    scheduled_at: Optional[datetime] = None
    published_at: Optional[datetime] = None
    expires_at: Optional[datetime] = None
    is_public: bool = False
    public_category: Optional[str] = "Notices"
    public_slug: Optional[str] = None
    public_short_description: Optional[str] = None
    public_featured_image_url: Optional[str] = None
    academic_session: Optional[str] = "2026-27"


class AnnouncementUpdate(BaseModel):
    title: Optional[str] = None
    description: Optional[str] = None
    audience: Optional[List[str]] = None
    institute_id: Optional[str] = None
    campus_id: Optional[str] = None
    priority: Optional[str] = None
    status: Optional[str] = None
    scheduled_at: Optional[datetime] = None
    published_at: Optional[datetime] = None
    expires_at: Optional[datetime] = None
    is_public: Optional[bool] = None
    public_category: Optional[str] = None
    public_slug: Optional[str] = None
    public_short_description: Optional[str] = None
    public_featured_image_url: Optional[str] = None
    academic_session: Optional[str] = None


# ===========================================================
# Endpoints (Stored-Procedure Backed)
# ===========================================================
@router.get("/stats")
async def get_announcement_stats(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_super_admin_or_director),
):
    await call_sp("fn_platform_sync_announcement_lifecycle", "", ())
    is_cross_inst = is_cross_institution_caller(user)
    target_inst: Optional[str] = None
    if not is_cross_inst:
        target_inst = resolve_institute_id(user)
    elif institute_id and institute_id not in ("All Institutions", "Global"):
        target_inst = _safe_uuid(institute_id)

    data = await call_sp(
        "fn_admin_announcements_stats",
        "%s::UUID, %s::BOOLEAN",
        (target_inst, bool(is_cross_inst)),
    )
    return {"success": True, "data": data or {}}


@router.get("")
async def list_announcements(
    status: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    audience: Optional[str] = Query(None),
    institute_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    public_only: Optional[bool] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    sort_by: Optional[str] = Query("created_at"),
    sort_order: Optional[str] = Query("desc"),
    user=Depends(require_super_admin_or_director),
):
    await call_sp("fn_platform_sync_announcement_lifecycle", "", ())
    is_cross_inst = is_cross_institution_caller(user)
    eff_institute: Optional[str] = None
    if not is_cross_inst:
        eff_institute = resolve_institute_id(
            user, None if institute_id in (None, "", "All Institutions", "Global") else institute_id
        )
    elif institute_id and institute_id not in ("All Institutions", "Global"):
        eff_institute = _safe_uuid(institute_id)

    clean_search = sanitize_search_input(search) if search else None
    data = await call_sp(
        "fn_admin_announcements_list",
        "%s::UUID, %s::BOOLEAN, %s, %s, %s, %s, %s::BOOLEAN, %s, %s, %s::INTEGER, %s::INTEGER",
        (
            eff_institute,
            bool(is_cross_inst),
            status,
            priority,
            audience,
            clean_search,
            public_only,
            sort_by or "created_at",
            sort_order or "desc",
            page,
            page_size,
        ),
    )
    return {
        "success": True,
        "data": data or {"announcements": [], "total_records": 0},
    }


@router.post("")
async def create_announcement(
    announcement: AnnouncementCreate,
    background_tasks: BackgroundTasks,
    user=Depends(require_announcement_writer),
):
    is_cross_inst = is_cross_institution_caller(user)
    target_institute = (
        announcement.institute_id
        if is_cross_inst
        else resolve_institute_id(user, announcement.institute_id)
    )
    payload = {
        "title": announcement.title,
        "description": announcement.description or announcement.title,
        "audience": announcement.audience or [],
        "campus_id": _safe_uuid(announcement.campus_id),
        "priority": announcement.priority or "Medium",
        "status": announcement.status or "Published",
        "scheduled_at": announcement.scheduled_at.isoformat() if announcement.scheduled_at else None,
        "published_at": announcement.published_at.isoformat() if announcement.published_at else None,
        "expires_at": announcement.expires_at.isoformat() if announcement.expires_at else None,
        "is_public": announcement.is_public or any(str(a).strip().lower() == "public" for a in (announcement.audience or [])),
        "public_category": announcement.public_category or "Notices",
        "public_slug": announcement.public_slug,
        "public_short_description": announcement.public_short_description,
        "public_featured_image_url": announcement.public_featured_image_url,
        "academic_session": announcement.academic_session or "2026-27",
    }

    created_ann = await call_sp(
        "fn_admin_announcements_upsert",
        "%s::UUID, %s::UUID, %s::UUID, %s, %s::JSONB",
        (
            None,
            _safe_uuid(target_institute),
            _safe_uuid(user.get("id")),
            user.get("full_name"),
            json.dumps(payload),
        ),
    )
    if not created_ann:
        raise HTTPException(status_code=500, detail="Failed to create announcement")

    if target_institute and announcement.audience and str(announcement.status or "Published").lower() in ("published", "active"):
        try:
            from app.services.notification_hub import emit_role_notifications
            roles = [str(a).strip().lower() for a in announcement.audience if a and str(a).strip().lower() != "public"]
            if roles:
                await emit_role_notifications(
                    institute_id=target_institute,
                    roles=roles,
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

    if payload["is_public"] and target_institute:
        invalidate_domain_cache()
        await invalidate_seo_ssr_cache(institute_id=str(target_institute))
        background_tasks.add_task(ping_indexnow_for_institute, str(target_institute), None, "news-events/announcements")

    return {"success": True, "data": created_ann}


@router.put("/{id}")
async def update_announcement(
    id: str,
    announcement: AnnouncementUpdate,
    background_tasks: BackgroundTasks,
    user=Depends(require_announcement_writer),
):
    is_cross_inst = is_cross_institution_caller(user)
    caller_institute = None if is_cross_inst else resolve_institute_id(user)

    payload: dict = {}
    if announcement.title is not None:
        payload["title"] = announcement.title
    if announcement.description is not None:
        payload["description"] = announcement.description
    if announcement.status is not None:
        payload["status"] = announcement.status
    if announcement.priority is not None:
        payload["priority"] = announcement.priority
    if announcement.audience is not None:
        payload["audience"] = announcement.audience
    if announcement.scheduled_at is not None:
        payload["scheduled_at"] = announcement.scheduled_at.isoformat()
    if announcement.published_at is not None:
        payload["published_at"] = announcement.published_at.isoformat()
    if announcement.expires_at is not None:
        payload["expires_at"] = announcement.expires_at.isoformat()
    if announcement.campus_id is not None:
        payload["campus_id"] = _safe_uuid(announcement.campus_id)
    if announcement.is_public is not None:
        payload["is_public"] = announcement.is_public
    if announcement.public_category is not None:
        payload["public_category"] = announcement.public_category
    if announcement.public_slug is not None:
        payload["public_slug"] = announcement.public_slug
    if announcement.public_short_description is not None:
        payload["public_short_description"] = announcement.public_short_description
    if announcement.public_featured_image_url is not None:
        payload["public_featured_image_url"] = announcement.public_featured_image_url
    if announcement.academic_session is not None:
        payload["academic_session"] = announcement.academic_session

    target_inst = _safe_uuid(announcement.institute_id) if is_cross_inst else _safe_uuid(caller_institute)
    res = await call_sp(
        "fn_admin_announcements_upsert",
        "%s::UUID, %s::UUID, %s::UUID, %s, %s::JSONB",
        (
            _safe_uuid(id),
            target_inst,
            _safe_uuid(user.get("id")),
            user.get("full_name"),
            json.dumps(payload),
        ),
    )
    if not res or not res.get("found"):
        raise HTTPException(status_code=404, detail="Announcement not found or access denied")

    if res.get("is_public") or payload.get("is_public") is not None:
        invalidate_domain_cache()
        eff_inst = str(res.get("institute_id") or target_inst or "") or None
        await invalidate_seo_ssr_cache(institute_id=eff_inst)
        if res.get("institute_id"):
            background_tasks.add_task(ping_indexnow_for_institute, str(res["institute_id"]), None, "news-events/announcements")

    return {"success": True, "data": res}


@router.delete("/{id}")
async def delete_announcement(id: str, user=Depends(require_announcement_writer)):
    is_cross_inst = is_cross_institution_caller(user)
    caller_institute = None if is_cross_inst else _safe_uuid(resolve_institute_id(user))

    res = await call_sp(
        "fn_admin_announcements_delete",
        "%s::UUID, %s::UUID, %s::BOOLEAN",
        (_safe_uuid(id), caller_institute, bool(is_cross_inst)),
    )
    if not res or not res.get("found"):
        raise HTTPException(status_code=404, detail="Announcement not found")
    if res.get("forbidden"):
        raise HTTPException(status_code=403, detail="Access denied: Announcement belongs to another institute")

    invalidate_domain_cache()
    eff_inst = str(res.get("institute_id") or caller_institute or "") or None
    await invalidate_seo_ssr_cache(institute_id=eff_inst)
    return {"success": True, "message": "Announcement deleted successfully"}
