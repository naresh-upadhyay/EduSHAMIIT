from fastapi import APIRouter, Depends, HTTPException, Query
from typing import Optional, List, Dict, Any
from datetime import datetime
import json
import os
import uuid
from pydantic import BaseModel

from app.middleware.auth import get_current_user, require_permission, is_cross_institution_caller, resolve_institute_id
from app.services.db_pool import call_sp
from app.services.rbac_service import has_permission

router = APIRouter()

require_alerts_view = require_permission("alerts_notifications.screen.main.view")
require_alerts_create = require_permission("alerts_notifications.screen.main.create")
require_alerts_update = require_permission("alerts_notifications.screen.main.update", "alerts_notifications.feature.resolve_alert")
require_alerts_delete = require_permission("alerts_notifications.screen.main.delete")


def _is_alerts_admin(user: dict) -> bool:
    role = str(user.get("role") or "").lower()
    if role in ("student", "parent"):
        return False
    return (
        bool(user.get("is_system_root"))
        or has_permission(user, "alerts_notifications.screen.main.view")
        or role in ("admin", "super_admin", "superadmin", "principal")
    )


def _is_academic_viewer(user: dict) -> bool:
    role = str(user.get("role") or "").lower()
    return (
        _is_alerts_admin(user)
        or has_permission(
            user,
            "academic_student_portal.screen.notifications.view",
            "academic_teacher_portal.screen.notifications.view",
        )
        or role in ("student", "parent", "teacher", "staff")
    )


def _serialize_row(row: Dict[str, Any]) -> Dict[str, Any]:
    from app.services.notification_hub import resolve_action_url
    out = {}
    for k, v in row.items():
        if isinstance(v, datetime):
            out[k] = v.isoformat()
        elif isinstance(v, uuid.UUID):
            out[k] = str(v)
        else:
            out[k] = v
    if not out.get("status"):
        out["status"] = "Resolved" if out.get("is_read") else "New"
    if not out.get("description"):
        out["description"] = out.get("message") or out.get("body") or out.get("title") or ""
    if not out.get("category"):
        out["category"] = "Academic"
    meta = out.get("metadata") if isinstance(out.get("metadata"), dict) else {}
    if not out.get("action_url"):
        out["action_url"] = resolve_action_url(
            reference_type=out.get("reference_type"),
            reference_id=out.get("reference_id"),
            notif_type=out.get("type"),
            category=out.get("category"),
            portal_scope=out.get("portal_scope") or "admin",
            metadata=meta,
        )
    return out


# ===========================================================
# Schemas
# ===========================================================
class AlertCreate(BaseModel):
    title: str
    description: Optional[str] = None
    category: str
    priority: str
    status: Optional[str] = "New"
    institute_id: Optional[str] = None
    action_url: Optional[str] = None


class AlertUpdate(BaseModel):
    title: Optional[str] = None
    description: Optional[str] = None
    category: Optional[str] = None
    priority: Optional[str] = None
    status: Optional[str] = None
    is_read: Optional[bool] = None
    action_url: Optional[str] = None


class BulkUpdateAlerts(BaseModel):
    ids: List[str]
    action: str  # 'read', 'unread', 'resolve', 'delete'


class NotificationSettingsUpdate(BaseModel):
    email_notifications: bool
    sms_alerts: bool
    push_notifications: bool
    system_alert_sounds: bool


# ===========================================================
# Endpoints (Unified Role-Aware Alerts & Notifications)
# ===========================================================

@router.get("")
async def get_system_alerts(
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    search: Optional[str] = None,
    category: Optional[str] = None,
    priority: Optional[str] = None,
    status: Optional[str] = None,
    sort_by: Optional[str] = Query("created_at"),
    sort_order: Optional[str] = Query("desc"),
    scope: Optional[str] = Query(None, description="Optional 'personal' or 'admin'"),
    user=Depends(get_current_user),
):
    if not _is_academic_viewer(user):
        raise HTTPException(status_code=403, detail="Not authorized to view alerts & notifications")

    user_id = str(user.get("id") or "")
    is_admin_view = _is_alerts_admin(user) and (scope or "").lower() != "personal"
    is_cross_inst = is_cross_institution_caller(user)
    eff_institute = (
        (user.get("effective_institute_id") or user.get("institute_id"))
        if is_cross_inst
        else resolve_institute_id(user)
    )

    try:
        res = await call_sp(
            "fn_alerts_list_and_stats",
            "%s::UUID, %s::BOOLEAN, %s::BOOLEAN, %s::UUID, %s, %s, %s, %s, %s, %s, %s::INT, %s::INT, %s::BOOLEAN",
            (
                user_id,
                bool(is_admin_view),
                bool(is_cross_inst),
                str(eff_institute) if eff_institute else None,
                search,
                category,
                priority,
                status,
                sort_by or "created_at",
                sort_order or "desc",
                page,
                page_size,
                os.environ.get("TESTING") == "1",
            ),
        )
        data = dict(res or {})
        raw_alerts = data.get("alerts") or []
        data["alerts"] = [_serialize_row(r) for r in raw_alerts if isinstance(r, dict)]
        return {"success": True, "data": data}
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(status_code=500, detail="Failed to retrieve alerts")


@router.post("")
async def create_system_alert(request: AlertCreate, user=Depends(require_alerts_create)):
    try:
        eff_institute = resolve_institute_id(user, request.institute_id) if (request.institute_id and not is_cross_institution_caller(user)) else (request.institute_id or user.get("effective_institute_id") or user.get("institute_id"))
        clean_action_url = (request.action_url or "").strip() or None
        payload = {
            "title": request.title,
            "description": request.description or request.title,
            "type": (request.category or "system_alert").strip() or "system_alert",
            "institute_id": str(eff_institute) if eff_institute else None,
            "priority": request.priority or "normal",
            "status": request.status or "New",
            "action_url": clean_action_url,
            "created_by": str(user.get("id") or "") or None,
        }
        row = await call_sp("fn_alerts_create", "%s::JSONB", (json.dumps(payload),))
        if isinstance(row, dict) and row.get("id"):
            return {"success": True, "data": _serialize_row(row)}
        raise HTTPException(status_code=400, detail="Failed to create alert")
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(status_code=500, detail="Failed to create alert")


@router.put("/{alert_id}")
async def update_system_alert(alert_id: str, request: AlertUpdate, user=Depends(get_current_user)):
    user_id = str(user.get("id") or "")
    is_admin = _is_alerts_admin(user) and has_permission(
        user, "alerts_notifications.screen.main.update", "alerts_notifications.feature.resolve_alert"
    )
    eff_institute = user.get("effective_institute_id") or user.get("institute_id")
    is_cross_inst = is_cross_institution_caller(user)

    payload = {
        k: v
        for k, v in {
            "title": request.title,
            "description": request.description,
            "category": request.category,
            "priority": request.priority,
            "status": request.status,
            "is_read": request.is_read,
            "action_url": request.action_url,
        }.items()
        if v is not None
    }
    res = await call_sp(
        "fn_alerts_update",
        "%s::UUID, %s::UUID, %s::BOOLEAN, %s::BOOLEAN, %s::UUID, %s::JSONB",
        (
            alert_id,
            user_id,
            bool(is_admin),
            bool(is_cross_inst),
            str(eff_institute) if eff_institute else None,
            json.dumps(payload),
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(
            status_code=int((res or {}).get("status_code") or 400),
            detail=(res or {}).get("error", "Alert update failed"),
        )
    return {"success": True, "data": _serialize_row(res.get("row") or {})}


@router.delete("/{alert_id}")
async def delete_system_alert(alert_id: str, user=Depends(get_current_user)):
    user_id = str(user.get("id") or "")
    is_admin_del = _is_alerts_admin(user) and has_permission(user, "alerts_notifications.screen.main.delete")
    res = await call_sp(
        "fn_alerts_delete",
        "%s::UUID, %s::UUID, %s::BOOLEAN",
        (alert_id, user_id, bool(is_admin_del)),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(
            status_code=int((res or {}).get("status_code") or 400),
            detail=(res or {}).get("error", "Alert delete failed"),
        )
    return {"success": True}


@router.post("/bulk-update")
async def bulk_update_alerts(request: BulkUpdateAlerts, user=Depends(get_current_user)):
    if not request.ids:
        return {"success": True}
    user_id = str(user.get("id") or "")
    is_admin = _is_alerts_admin(user) and has_permission(
        user, "alerts_notifications.screen.main.update", "alerts_notifications.feature.resolve_alert"
    )
    is_admin_del = _is_alerts_admin(user) and has_permission(user, "alerts_notifications.screen.main.delete")
    eff_institute = user.get("effective_institute_id") or user.get("institute_id")
    res = await call_sp(
        "fn_alerts_bulk_update",
        "%s::UUID[], %s, %s::UUID, %s::BOOLEAN, %s::BOOLEAN, %s::BOOLEAN, %s::UUID",
        (
            request.ids,
            request.action,
            user_id,
            bool(is_admin),
            bool(is_admin_del),
            bool(is_cross_institution_caller(user)),
            str(eff_institute) if eff_institute else None,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(
            status_code=int((res or {}).get("status_code") or 400),
            detail=(res or {}).get("error", "Unsupported bulk action"),
        )
    return {"success": True}


@router.post("/read-all")
async def mark_all_system_alerts_read(user=Depends(get_current_user)):
    user_id = str(user.get("id") or "")
    if not user_id:
        raise HTTPException(status_code=401, detail="Not authenticated")
    eff_institute = user.get("effective_institute_id") or user.get("institute_id")
    await call_sp(
        "fn_alerts_read_all",
        "%s::UUID, %s::UUID",
        (user_id, str(eff_institute) if eff_institute else None),
    )
    return {"success": True}


@router.put("/settings/update")
async def update_notification_settings(request: NotificationSettingsUpdate, user=Depends(get_current_user)):
    user_id = str(user.get("id") or "")
    if not user_id:
        raise HTTPException(status_code=401, detail="Not authenticated")
    await call_sp(
        "fn_alerts_update_settings",
        "%s::UUID, %s::BOOLEAN, %s::BOOLEAN, %s::BOOLEAN, %s::BOOLEAN",
        (
            user_id,
            bool(request.email_notifications),
            bool(request.sms_alerts),
            bool(request.push_notifications),
            bool(request.system_alert_sounds),
        ),
    )
    return {"success": True}
