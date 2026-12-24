"""
Controlled Institute Support Access Endpoints (Zero Password Impersonation)
"""

from __future__ import annotations

from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel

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
    res = await call_sp(
        "fn_platform_decide_support_session",
        "%s::UUID, %s::UUID, %s, %s",
        (session_id, actor["id"], body.decision, body.note),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Decision failed"))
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
    results = []
    for sid in body.session_ids:
        detail = await call_sp("fn_platform_get_support_session_detail", "%s::UUID", (sid,))
        sess_inst = ((detail or {}).get("session") or {}).get("institute_id")
        if sess_inst and not is_root_platform_owner(actor):
            await enforce_partner_owns_institute(actor, str(sess_inst))
        if act in ("approve", "reject"):
            res = await call_sp("fn_platform_decide_support_session", "%s::UUID, %s::UUID, %s, %s", (sid, actor["id"], act, body.note)) or {}
        else:
            res = await call_sp("fn_platform_end_support_session", "%s::UUID, %s::UUID, %s, %s", (sid, actor["id"], act, body.note or f"Bulk {act}")) or {}
        results.append({"session_id": sid, **res})
    return {"success": True, "data": {"results": results, "processed": len(results)}}
