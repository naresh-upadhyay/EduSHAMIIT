"""
Controlled Institute Support Access Endpoints (Zero Password Impersonation)
"""

from __future__ import annotations

import logging
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel

logger = logging.getLogger(__name__)

from app.core.platform_security import (
    actor_partner_scope,
    enforce_partner_owns_institute,
    enforce_platform_institute_scope,
    get_authorized_support_session,
    is_root_platform_owner,
    require_platform_permission,
)
from app.services.db_pool import call_sp

router = APIRouter(prefix="/support-sessions", tags=["Platform Support Sessions"])


class SupportSessionCreateRequest(BaseModel):
    institute_id: str
    reason: str
    permission_keys: List[str]
    duration_minutes: int = 30
    target_context_role: str = "institute_support_viewer"
    ticket_id: Optional[str] = None


class SupportSessionDecisionRequest(BaseModel):
    decision: str  # approve | reject
    note: Optional[str] = None


class SupportSessionEndRequest(BaseModel):
    reason: Optional[str] = None


@router.get("")
async def list_support_sessions(
    institute_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    mine_only: bool = Query(False),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.support.read")),
):
    if institute_id:
        await enforce_partner_owns_institute(actor, institute_id)
    sd = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    pid, is_root = actor_partner_scope(actor)
    # Non-root partners only see their own requested support sessions
    eff_actor_filter = actor["id"] if (mine_only or not is_root_platform_owner(actor)) else None
    data = await call_sp(
        "fn_platform_list_support_sessions",
        "%s::UUID, %s, %s::UUID, %s, %s, %s::UUID, %s::BOOLEAN",
        (institute_id, status, eff_actor_filter, sort_by or "created_at", sd, pid, is_root),
    )
    return {"success": True, "data": data or {"sessions": [], "permission_definitions": []}}


@router.post("")
async def create_support_session(
    body: SupportSessionCreateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.support.create")),
):
    await enforce_partner_owns_institute(actor, body.institute_id)
    ip = request.headers.get("x-forwarded-for") or (request.client.host if request.client else None)
    ua = request.headers.get("user-agent")
    res = await call_sp(
        "fn_platform_create_support_session",
        "%s::UUID, %s::UUID, %s, %s::TEXT[], %s::INT, %s, %s::UUID, %s, %s",
        (
            actor["id"],
            body.institute_id,
            body.reason,
            body.permission_keys,
            body.duration_minutes,
            body.target_context_role,
            body.ticket_id,
            ip,
            ua,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to create support session"))
    try:
        from app.services.notification_hub import emit_batch_notifications
        from app.services.db_pool import exec_sql
        sess = res.get("session") or {}
        sid = str(sess.get("id") or "")
        approvers = await call_sp("fn_platform_get_support_approvers") or []
        await emit_batch_notifications(
            user_ids=[str(a) for a in approvers if a],
            title="Support Session Approval Requested",
            message=f"{actor.get('full_name') or 'Support Engineer'} requested access: {body.reason}",
            notif_type="support_access_approval",
            category="Support",
            priority="high",
            institute_id=body.institute_id,
            reference_id=sid or None,
            reference_type="support_session",
            portal_scope="platform",
            actor_id=str(actor["id"]),
            actor_name=actor.get("full_name"),
            exclude_user_id=str(actor["id"]),
        )
        if body.institute_id and bool(sess.get("requires_approval")):
            from app.services.notification_hub import emit_role_notifications
            await emit_role_notifications(
                institute_id=str(body.institute_id),
                roles=("owner", "super_admin", "admin", "institute_admin"),
                title="External Support Access Request",
                message=f"{actor.get('full_name') or 'Support Staff'} requested support access: {body.reason}",
                notif_type="support_access_approval",
                category="Support",
                priority="high",
                reference_id=sid or None,
                reference_type="support_session",
                action_url="/admin/approvals",
                portal_scope="admin",
                actor_id=str(actor["id"]),
                actor_name=actor.get("full_name"),
            )
    except Exception as exc:
        logger.warning("[SupportSession] create notification failed: %s", exc)
    return {"success": True, "data": res["session"]}


@router.get("/{session_id}")
async def get_support_session_detail(
    session_id: str,
    actor: dict = Depends(require_platform_permission("platform.support.read")),
):
    data = await call_sp("fn_platform_get_support_session_detail", "%s::UUID", (session_id,))
    if not isinstance(data, dict) or not data.get("found"):
        raise HTTPException(status_code=404, detail="Support session not found")
    sess_inst = (data.get("session") or {}).get("institute_id")
    if sess_inst and not is_root_platform_owner(actor):
        await enforce_partner_owns_institute(actor, str(sess_inst))
    return {"success": True, "data": data}


@router.post("/{session_id}/decide")
async def decide_support_session(
    session_id: str,
    body: SupportSessionDecisionRequest,
    actor: dict = Depends(require_platform_permission("platform.support.approve")),
):
    detail = await call_sp("fn_platform_get_support_session_detail", "%s::UUID", (session_id,))
    sess_inst = ((detail or {}).get("session") or {}).get("institute_id")
    if sess_inst and not is_root_platform_owner(actor):
        await enforce_partner_owns_institute(actor, str(sess_inst))
    if str(body.decision or "").strip().lower() == "reject" and not (body.note or "").strip():
        raise HTTPException(status_code=400, detail="Rejection reason/note is required when rejecting a support session")
    res = await call_sp(
        "fn_platform_decide_support_session",
        "%s::UUID, %s::UUID, %s, %s",
        (session_id, actor["id"], body.decision, body.note),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Decision failed"))
    try:
        from app.services.notification_hub import emit_notification
        meta = await call_sp("fn_platform_get_support_session_meta", "%s::UUID", (session_id,)) or {}
        req_uid = str(meta.get("requested_by") or "")
        if req_uid and req_uid != str(actor["id"]):
            await emit_notification(
                title=f"Support Session {str(body.decision).title()}",
                message=body.note or f"Your support session request was {body.decision}.",
                notif_type="support_access_approval",
                category="Support",
                priority="high" if str(body.decision).lower() in ("approve", "approved") else "normal",
                institute_id=meta.get("institute_id"),
                user_id=req_uid,
                reference_id=session_id,
                reference_type="support_session",
                portal_scope="platform",
                actor_id=str(actor["id"]),
                actor_name=actor.get("full_name"),
            )
    except Exception as exc:
        logger.warning("[SupportSession] decide notification failed: %s", exc)
    return {"success": True, "data": res}


@router.post("/{session_id}/end")
async def end_support_session(
    session_id: str,
    body: Optional[SupportSessionEndRequest] = None,
    actor: dict = Depends(require_platform_permission("platform.support.create")),
):
    detail = await call_sp("fn_platform_get_support_session_detail", "%s::UUID", (session_id,))
    sess_inst = ((detail or {}).get("session") or {}).get("institute_id")
    if sess_inst and not is_root_platform_owner(actor):
        await enforce_partner_owns_institute(actor, str(sess_inst))
    res = await call_sp(
        "fn_platform_end_support_session",
        "%s::UUID, %s::UUID, %s, %s",
        (session_id, actor["id"], "end", body.reason if body else "Ended by platform actor"),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to end session"))
    return {"success": True, "data": res}


@router.post("/{session_id}/revoke")
async def revoke_support_session(
    session_id: str,
    body: Optional[SupportSessionEndRequest] = None,
    actor: dict = Depends(require_platform_permission("platform.support.approve")),
):
    detail = await call_sp("fn_platform_get_support_session_detail", "%s::UUID", (session_id,))
    sess_inst = ((detail or {}).get("session") or {}).get("institute_id")
    if sess_inst and not is_root_platform_owner(actor):
        await enforce_partner_owns_institute(actor, str(sess_inst))
    res = await call_sp(
        "fn_platform_end_support_session",
        "%s::UUID, %s::UUID, %s, %s",
        (session_id, actor["id"], "revoke", body.reason if body else "Revoked by platform approver"),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to revoke session"))
    return {"success": True, "data": res}


@router.get("/{session_id}/validate")
async def validate_active_support_session(
    session_id: str,
    actor: dict = Depends(require_platform_permission("platform.support.read")),
):
    res = await call_sp(
        "fn_platform_validate_support_session",
        "%s::UUID, %s::UUID",
        (session_id, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("valid"):
        raise HTTPException(status_code=403, detail=(res or {}).get("error", "Session is not active"))
    return {"success": True, "data": res}


class SupportSessionBulkRequest(BaseModel):
    session_ids: List[str]
    action: str  # approve | reject | end | revoke
    note: Optional[str] = None


@router.post("/bulk-action")
async def bulk_action_support_sessions(
    body: SupportSessionBulkRequest,
    actor: dict = Depends(require_platform_permission("platform.support.approve")),
):
    if not body.session_ids:
        raise HTTPException(status_code=400, detail="Select at least one support session")
    act = (body.action or "").strip().lower()
    if act not in ("approve", "reject", "end", "revoke"):
        raise HTTPException(status_code=400, detail="Unsupported support session action")
    if act == "reject" and not (body.note or "").strip():
        raise HTTPException(status_code=400, detail="Rejection note is required when rejecting support sessions")
    pid, is_root = actor_partner_scope(actor)
    try:
        bulk_res = await call_sp(
            "fn_platform_bulk_action_support_sessions",
            "%s::UUID[], %s, %s::UUID, %s::UUID, %s::BOOLEAN, %s",
            (body.session_ids, act, actor["id"], pid, is_root, body.note),
        ) or {"results": [], "processed": len(body.session_ids)}
        try:
            from app.services.notification_hub import emit_notification
            for sid in body.session_ids:
                meta = await call_sp("fn_platform_get_support_session_meta", "%s::UUID", (sid,)) or {}
                req_uid = str(meta.get("requested_by") or "")
                if req_uid and req_uid != str(actor["id"]):
                    await emit_notification(
                        title=f"Support Session {act.title()}",
                        message=body.note or f"Your support session was {act}ed.",
                        notif_type="support_access_approval",
                        category="Support",
                        priority="high" if act in ("approve", "reject") else "normal",
                        institute_id=meta.get("institute_id"),
                        user_id=req_uid,
                        reference_id=sid,
                        reference_type="support_session",
                        portal_scope="platform",
                        actor_id=str(actor["id"]),
                        actor_name=actor.get("full_name"),
                        dedupe_key=f"sup_bulk:{sid}:{act}",
                    )
        except Exception as exc:
            logger.warning("[SupportSession] bulk notification failed: %s", exc)
    except Exception as e:
        if "FORBIDDEN:" in str(e):
            raise HTTPException(status_code=403, detail="Access denied: Institute belongs to another partner organization")
        raise
    return {"success": True, "data": bulk_res}
