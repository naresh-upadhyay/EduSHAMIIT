from fastapi import APIRouter, Depends, HTTPException, Query
from typing import Optional, List, Dict, Any
from datetime import datetime, timezone
import asyncio
import uuid
import psycopg2
from psycopg2.extras import RealDictCursor
from pydantic import BaseModel

from app.config import settings
from app.middleware.auth import get_current_user, require_permission, is_cross_institution_caller, resolve_institute_id
from app.services.rbac_service import has_permission
from app.services.supabase_client import get_supabase

router = APIRouter()

require_alerts_view = require_permission("alerts_notifications.screen.main.view")
require_alerts_create = require_permission("alerts_notifications.screen.main.create")
require_alerts_update = require_permission("alerts_notifications.screen.main.update", "alerts_notifications.feature.resolve_alert")
require_alerts_delete = require_permission("alerts_notifications.screen.main.delete")


async def _exec_sql(sql: str, params: tuple = (), fetch: bool = True) -> List[Dict[str, Any]]:
    """Run parameterized psycopg2 SQL asynchronously."""
    def _run():
        conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=5)
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(sql, params)
                if fetch:
                    rows = cur.fetchall()
                    conn.commit()
                    return [dict(r) for r in rows]
                conn.commit()
                return []
        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()

    return await asyncio.to_thread(_run)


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


class AlertUpdate(BaseModel):
    title: Optional[str] = None
    description: Optional[str] = None
    category: Optional[str] = None
    priority: Optional[str] = None
    status: Optional[str] = None
    is_read: Optional[bool] = None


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
        base_clauses: List[str] = []
        base_params: List[Any] = []

        if is_admin_view:
            # Admin Alerts view: system alerts (and institute-scoped alerts)
            base_clauses.append("LOWER(COALESCE(n.category, '')) = 'system_alert'")
            if not is_cross_inst and eff_institute:
                base_clauses.append("n.institute_id = %s::uuid")
                base_params.append(str(eff_institute))
        else:
            # Academic/Personal Alerts & Notifications view:
            # Strict privacy: ONLY rows addressed to this user OR institute broadcasts (announcement / system_alert with user_id IS NULL)
            if eff_institute:
                base_clauses.append(
                    "("
                    "n.user_id = %s::uuid "
                    "OR (n.user_id IS NULL AND (n.institute_id IS NULL OR n.institute_id = %s::uuid) "
                    "AND LOWER(COALESCE(n.category, '')) IN ('system_alert', 'announcement'))"
                    ")"
                )
                base_params.extend([user_id, str(eff_institute)])
            else:
                base_clauses.append(
                    "(n.user_id = %s::uuid OR (n.user_id IS NULL AND LOWER(COALESCE(n.category, '')) IN ('system_alert', 'announcement')))"
                )
                base_params.append(user_id)

        base_where = " AND ".join(base_clauses) if base_clauses else "TRUE"

        # Dynamic filters on top of base scope
        filter_clauses = list(base_clauses)
        filter_params = list(base_params)

        if category and category != "All Categories":
            cat_l = category.strip().lower()
            if cat_l == "system":
                filter_clauses.append("LOWER(COALESCE(n.category, '')) IN ('system', 'system_alert')")
            elif cat_l == "academic":
                filter_clauses.append("(COALESCE(BTRIM(n.category), '') = '' OR LOWER(n.category) = 'academic')")
            else:
                filter_clauses.append("LOWER(COALESCE(n.category, '')) LIKE %s")
                filter_params.append(f"%{cat_l}%")

        if priority and priority not in ("All Priorities", "All Alerts"):
            p_l = priority.strip().lower()
            if p_l == "unread":
                filter_clauses.append("COALESCE(n.is_read, FALSE) = FALSE")
            elif p_l == "resolved":
                filter_clauses.append("LOWER(COALESCE(n.status, '')) LIKE '%resolved%'")
            elif p_l in ("critical", "high", "warning", "info"):
                if p_l == "info":
                    filter_clauses.append("LOWER(COALESCE(n.priority, 'normal')) IN ('info', 'normal', 'low', '')")
                else:
                    filter_clauses.append("LOWER(COALESCE(n.priority, '')) LIKE %s")
                    filter_params.append(f"%{p_l}%")

        if status and status != "All Status":
            filter_clauses.append("LOWER(COALESCE(n.status, 'new')) LIKE %s")
            filter_params.append(f"%{status.strip().lower()}%")

        if search and search.strip():
            kw = f"%{search.strip().lower()}%"
            filter_clauses.append(
                "(LOWER(COALESCE(n.title, '')) LIKE %s OR LOWER(COALESCE(n.message, '')) LIKE %s OR LOWER(COALESCE(n.body, '')) LIKE %s)"
            )
            filter_params.extend([kw, kw, kw])

        filter_where = " AND ".join(filter_clauses) if filter_clauses else "TRUE"

        sort_col_map = {
            "title": "n.title",
            "category": "COALESCE(n.category, 'Academic')",
            "priority": "COALESCE(n.priority, 'normal')",
            "status": "COALESCE(n.status, 'New')",
            "created_at": "n.created_at",
        }
        sort_col = sort_col_map.get((sort_by or "created_at").lower(), "n.created_at")
        sort_dir = "ASC" if (sort_order or "desc").lower() == "asc" else "DESC"
        offset = (page - 1) * page_size

        # Total matching query
        cnt_rows = await _exec_sql(
            f"SELECT COUNT(*) AS total FROM public.notifications n WHERE {filter_where};",
            tuple(filter_params),
        )
        total = int(cnt_rows[0]["total"]) if cnt_rows else 0

        # Paginated items query
        rows = await _exec_sql(
            f"""
            SELECT n.*
            FROM public.notifications n
            WHERE {filter_where}
            ORDER BY {sort_col} {sort_dir}, n.id {sort_dir}
            LIMIT %s OFFSET %s;
            """,
            tuple(filter_params + [page_size, offset]),
        )
        alerts = [_serialize_row(r) for r in rows]

        # Summary stats scoped strictly to this user's / admin's base scope
        stats_rows = await _exec_sql(
            f"""
            SELECT
                COUNT(*) AS total_alerts,
                COUNT(*) FILTER (WHERE COALESCE(n.is_read, FALSE) = FALSE) AS unread_alerts,
                COUNT(*) FILTER (WHERE LOWER(COALESCE(n.priority, '')) = 'critical') AS critical_alerts,
                COUNT(*) FILTER (WHERE LOWER(COALESCE(n.priority, '')) = 'high') AS high_alerts,
                COUNT(*) FILTER (WHERE LOWER(COALESCE(n.priority, '')) = 'warning') AS warning_alerts,
                COUNT(*) FILTER (WHERE LOWER(COALESCE(n.priority, 'normal')) IN ('info', 'normal', 'low', '')) AS info_alerts,
                COUNT(*) FILTER (WHERE LOWER(COALESCE(n.status, '')) = 'resolved') AS resolved_alerts,
                COUNT(*) FILTER (WHERE LOWER(COALESCE(n.status, '')) IN ('in progress', 'in_progress')) AS in_progress_alerts,
                COUNT(*) FILTER (
                    WHERE LOWER(COALESCE(n.status, '')) = 'resolved'
                      AND COALESCE(n.updated_at, n.created_at)::date = CURRENT_DATE
                ) AS resolved_today_alerts
            FROM public.notifications n
            WHERE {base_where};
            """,
            tuple(base_params),
        )
        st_row = stats_rows[0] if stats_rows else {}

        # User's notification preferences from profiles
        prof_rows = await _exec_sql(
            """
            SELECT email_notifications, sms_alerts, push_notifications, system_alert_sounds
            FROM public.profiles
            WHERE id = %s::uuid
            LIMIT 1;
            """,
            (user_id,),
        )
        user_settings = prof_rows[0] if prof_rows else {
            "email_notifications": True,
            "sms_alerts": False,
            "push_notifications": True,
            "system_alert_sounds": False,
        }

        crit_c = int(st_row.get("critical_alerts") or 0)
        high_c = int(st_row.get("high_alerts") or 0)
        warn_c = int(st_row.get("warning_alerts") or 0)
        info_c = int(st_row.get("info_alerts") or 0)

        return {
            "success": True,
            "data": {
                "alerts": alerts,
                "total": total,
                "stats": {
                    "total_alerts": int(st_row.get("total_alerts") or 0),
                    "unread_alerts": int(st_row.get("unread_alerts") or 0),
                    "critical_alerts": crit_c,
                    "high_alerts": high_c,
                    "warning_alerts": warn_c,
                    "info_alerts": info_c,
                    "resolved_alerts": int(st_row.get("resolved_alerts") or 0),
                    "in_progress_alerts": int(st_row.get("in_progress_alerts") or 0),
                    "resolved_today_alerts": int(st_row.get("resolved_today_alerts") or 0),
                },
                "breakdown": {
                    "critical": crit_c,
                    "high": high_c,
                    "warning": warn_c,
                    "info": info_c,
                },
                "settings": user_settings,
            },
        }
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(status_code=500, detail="Failed to retrieve alerts")


@router.post("")
async def create_system_alert(request: AlertCreate, user=Depends(require_alerts_create)):
    sb = get_supabase()
    try:
        priority_val = (request.priority or "normal").lower()
        if priority_val not in ("critical", "high", "warning"):
            priority_val = "normal"

        is_read_val = (request.status or "").lower() == "resolved"
        from app.middleware.auth import resolve_institute_id
        eff_institute = resolve_institute_id(user, request.institute_id) if (request.institute_id and not is_cross_institution_caller(user)) else (request.institute_id or user.get("effective_institute_id") or user.get("institute_id"))

        insert_data = {
            "title": request.title,
            "message": request.description or request.title,
            "body": request.description or request.title,
            "type": (request.category or "system_alert").strip() or "system_alert",
            "category": "system_alert",
            "institute_id": eff_institute,
            "priority": priority_val,
            "status": request.status or "New",
            "is_read": is_read_val,
            "created_by": user.get("id"),
            "created_at": datetime.now(timezone.utc).isoformat(),
        }
        res = await sb.table("notifications").insert(insert_data).aexecute()

        if res.data:
            return {"success": True, "data": res.data[0]}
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

    rows = await _exec_sql("SELECT * FROM public.notifications WHERE id = %s::uuid LIMIT 1;", (alert_id,))
    if not rows:
        raise HTTPException(status_code=404, detail="Alert not found")
    target = rows[0]

    is_own = str(target.get("user_id") or "") == user_id
    is_institute_broadcast = target.get("user_id") is None and (
        (target.get("institute_id") is None and is_cross_institution_caller(user))
        or (eff_institute and str(target.get("institute_id")) == str(eff_institute))
    )

    if not is_admin:
        if not is_own:
            raise HTTPException(status_code=403, detail="You can only update your own alerts and notifications")
        # Non-admins may only update read state / personal resolution status on their own notifications
        if request.title is not None or request.description is not None or request.priority is not None:
            raise HTTPException(status_code=403, detail="Only administrators can edit alert content or priority")
    else:
        if not is_own and not is_institute_broadcast and not is_cross_institution_caller(user):
            if eff_institute and str(target.get("institute_id") or "") != str(eff_institute):
                raise HTTPException(status_code=403, detail="Cross-institute alert modification is forbidden")

    sets = ["updated_at = NOW()", "updated_by = %s::uuid"]
    params: List[Any] = [user_id]

    if is_admin and request.title is not None:
        sets.append("title = %s")
        params.append(request.title)
    if is_admin and request.description is not None:
        sets.append("message = %s")
        params.append(request.description)
    if is_admin and request.priority is not None:
        p_val = request.priority.lower()
        sets.append("priority = %s")
        params.append(p_val if p_val in ("critical", "high", "warning") else "normal")
    if request.status is not None:
        sets.append("status = %s")
        params.append(request.status)
        if request.status.lower() == "resolved":
            sets.append("is_read = TRUE")
        elif request.status.lower() == "new":
            sets.append("is_read = FALSE")
    if request.is_read is not None:
        sets.append("is_read = %s")
        params.append(request.is_read)

    params.append(alert_id)
    updated = await _exec_sql(
        f"UPDATE public.notifications SET {', '.join(sets)} WHERE id = %s::uuid RETURNING *;",
        tuple(params),
    )
    if not updated:
        raise HTTPException(status_code=404, detail="Alert not found")
    return {"success": True, "data": _serialize_row(updated[0])}


@router.delete("/{alert_id}")
async def delete_system_alert(alert_id: str, user=Depends(get_current_user)):
    user_id = str(user.get("id") or "")
    is_admin_del = _is_alerts_admin(user) and has_permission(user, "alerts_notifications.screen.main.delete")

    rows = await _exec_sql("SELECT id, user_id, institute_id FROM public.notifications WHERE id = %s::uuid LIMIT 1;", (alert_id,))
    if not rows:
        raise HTTPException(status_code=404, detail="Alert not found")
    target = rows[0]

    is_own = str(target.get("user_id") or "") == user_id
    caller_inst = str(user.get("effective_institute_id") or user.get("institute_id") or "").strip().lower()
    target_inst = str(target.get("institute_id") or "").strip().lower()
    same_inst_admin = is_admin_del and caller_inst and target_inst == caller_inst
    if not is_own and not same_inst_admin:
        raise HTTPException(status_code=403, detail="You can only dismiss/delete notifications within your own scope")

    await _exec_sql("DELETE FROM public.notifications WHERE id = %s::uuid;", (alert_id,), fetch=False)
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

    scope_sql = (
        "id = ANY(%s::uuid[])"
        if is_admin
        else "id = ANY(%s::uuid[]) AND user_id = %s::uuid"
    )
    params_base = (request.ids,) if is_admin else (request.ids, user_id)

    if is_admin and eff_institute and not is_cross_institution_caller(user):
        scope_sql += " AND institute_id = %s::uuid"
        params_base = params_base + (str(eff_institute),)

    if request.action == "delete":
        if is_admin and not is_admin_del:
            raise HTTPException(status_code=403, detail="Missing delete permission")
        await _exec_sql(f"DELETE FROM public.notifications WHERE {scope_sql};", params_base, fetch=False)
    elif request.action == "read":
        await _exec_sql(f"UPDATE public.notifications SET is_read = TRUE, updated_at = NOW() WHERE {scope_sql};", params_base, fetch=False)
    elif request.action == "unread":
        await _exec_sql(f"UPDATE public.notifications SET is_read = FALSE, updated_at = NOW() WHERE {scope_sql};", params_base, fetch=False)
    elif request.action == "resolve":
        await _exec_sql(
            f"UPDATE public.notifications SET is_read = TRUE, status = 'Resolved', updated_at = NOW() WHERE {scope_sql};",
            params_base,
            fetch=False,
        )
    else:
        raise HTTPException(status_code=400, detail="Unsupported bulk action")

    return {"success": True}


@router.put("/settings/update")
async def update_notification_settings(request: NotificationSettingsUpdate, user=Depends(get_current_user)):
    user_id = str(user.get("id") or "")
    if not user_id:
        raise HTTPException(status_code=401, detail="Not authenticated")
    await _exec_sql(
        """
        UPDATE public.profiles
        SET email_notifications = %s,
            sms_alerts = %s,
            push_notifications = %s,
            system_alert_sounds = %s,
            updated_at = NOW()
        WHERE id = %s::uuid;
        """,
        (
            request.email_notifications,
            request.sms_alerts,
            request.push_notifications,
            request.system_alert_sounds,
            user_id,
        ),
        fetch=False,
    )
    return {"success": True}
