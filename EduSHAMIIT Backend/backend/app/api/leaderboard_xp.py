"""
Leaderboard & XP Platform API — Core Overview, Leaderboards, XP Ledger & Rules.
All database operations execute via PostgreSQL Stored Procedures (Migrations 599/600).
"""
from __future__ import annotations

import json
import logging
from typing import Any, Dict, Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field

from app.middleware.auth import get_current_user, require_institute_id
from app.services.xp_engine import (
    approve_pending_xp,
    award_xp_event,
    call_proc,
    reverse_xp_transaction,
    serialize_val,
)

logger = logging.getLogger(__name__)
router = APIRouter()

ADMIN_ROLES = {"super_admin", "superadmin", "admin", "institute_admin", "director", "principal", "campus_administrator", "hr"}


async def _has_permission(user: dict, perm: str) -> bool:
    from app.services.rbac_service import has_permission

    if user.get("is_system_root") or has_permission(user, perm):
        return True
    role = (user.get("role") or "").strip().lower()
    allowed = await call_proc("fn_xp_has_permission", ["%s::TEXT", "%s::TEXT"], (role, perm))
    return bool(allowed)


async def _require_permission(user: dict, perm: str):
    if not await _has_permission(user, perm):
        raise HTTPException(
            status_code=403,
            detail=f"Permission denied: missing '{perm}' for role '{user.get('role')}'.",
        )


def _resolve_target_institute(user: dict, header_institute_id: str, requested_institute_id: Optional[str]) -> str:
    """Strictly isolate every request to the caller's logged-in institute."""
    if requested_institute_id and requested_institute_id.lower() not in ("all", "all institutions", "") and requested_institute_id != header_institute_id:
        raise HTTPException(status_code=403, detail="Cross-institution access denied.")
    return header_institute_id


def _sanitize_recipient_type(raw: Optional[str], default: str = "STUDENT") -> str:
    val = (raw or "").strip().upper()
    if not val or val == "INSTITUTION":
        return default
    return val


class XPAwardRequest(BaseModel):
    recipient_id: str
    amount: Optional[int] = None
    rule_code: Optional[str] = None
    category_code: Optional[str] = None
    source_type: str = "manual_award"
    source_id: Optional[str] = None
    description: str = Field(..., min_length=3, max_length=500)
    requires_approval: bool = False
    idempotency_key: Optional[str] = None
    academic_year: Optional[str] = None
    term_code: Optional[str] = None


class XPReverseRequest(BaseModel):
    transaction_id: str
    reason: str = Field(..., min_length=3, max_length=500)


class ApprovalDecisionRequest(BaseModel):
    comments: Optional[str] = ""


class XPRulePayload(BaseModel):
    rule_code: Optional[str] = None
    activity_name: str = Field(..., min_length=2, max_length=200)
    description: Optional[str] = ""
    activity_category_code: str = "ACADEMIC"
    recipient_type_code: str = "STUDENT"
    xp_amount: int = Field(..., ge=-5000, le=50000)
    calculation_mode: str = "FIXED"
    conditions: Optional[Dict[str, Any]] = None
    max_per_day: Optional[int] = None
    max_per_week: Optional[int] = None
    max_per_month: Optional[int] = None
    frequency_code: str = "PER_EVENT"
    requires_approval: bool = False
    effective_from: Optional[str] = None
    effective_until: Optional[str] = None
    is_active: bool = True


@router.get("/filters/options")
async def get_xp_filter_options(
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    data = await call_proc("fn_xp_get_filter_options", ["%s::UUID", "%s::TEXT"], (institute_id, user.get("role") or ""))
    return {"success": True, "data": serialize_val(data or {})}


@router.get("/overview")
async def get_xp_overview(
    institution_id: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    academic_year: Optional[str] = Query(None),
    term: Optional[str] = Query(None),
    recipient_type: Optional[str] = Query("ALL"),
    department: Optional[str] = Query(None),
    class_name: Optional[str] = Query(None),
    section_name: Optional[str] = Query(None),
    category_code: Optional[str] = Query(None),
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    eff_institute = _resolve_target_institute(user, institute_id, institution_id)
    eff_rtype = _sanitize_recipient_type(recipient_type, "ALL")
    data = await call_proc(
        "fn_xp_get_overview",
        ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT"],
        (eff_institute, None, academic_year, term, eff_rtype, department, class_name, category_code, start_date, end_date),
    )
    return {"success": True, "data": serialize_val(data or {})}


@router.get("/leaderboard")
async def get_unified_leaderboard(
    recipient_type: str = Query("STUDENT"),
    institution_id: Optional[str] = Query(None),
    campus_id: Optional[str] = Query(None),
    class_name: Optional[str] = Query(None),
    section_name: Optional[str] = Query(None),
    department: Optional[str] = Query(None),
    designation: Optional[str] = Query(None),
    category_code: Optional[str] = Query(None),
    level_name: Optional[str] = Query(None),
    period: str = Query("CURRENT_TERM"),
    sort_mode: str = Query("total_xp"),
    sort_by: str = Query("rank"),
    sort_order: str = Query("ASC"),
    financial_year: Optional[str] = Query(None),
    academic_year: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=200),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    eff_institute = _resolve_target_institute(user, institute_id, institution_id)
    eff_rtype = _sanitize_recipient_type(recipient_type, "STUDENT")
    eff_fy = financial_year or academic_year
    try:
        data = await call_proc(
            "fn_xp_get_leaderboard",
            [
                "%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::UUID",
                "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT",
                "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INT", "%s::INT",
                "%s::TEXT", "%s::TEXT", "%s::TEXT",
            ],
            (
                eff_institute, user.get("id"), user.get("role") or "", eff_rtype,
                None, class_name, section_name, department, designation,
                category_code, level_name, period, sort_mode, search, page, page_size,
                sort_by, sort_order, eff_fy,
            ),
        )
    except Exception as e:
        if "disabled" in str(e).lower():
            raise HTTPException(status_code=403, detail="Leaderboards are currently disabled by administrator.")
        raise
    return {"success": True, "data": serialize_val(data or {})}


@router.get("/leaderboard/{recipient_id}")
async def get_recipient_detail_drawer(
    recipient_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    data = await call_proc("fn_xp_get_recipient_detail", ["%s::UUID", "%s::UUID"], (institute_id, recipient_id))
    if not data:
        raise HTTPException(status_code=404, detail="Recipient not found")
    return {"success": True, "data": serialize_val(data)}


@router.post("/leaderboard/snapshots/capture")
async def capture_leaderboard_snapshot(
    period_code: str = Query("CURRENT_TERM"),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.settings.manage")
    res = await call_proc("fn_xp_capture_leaderboard_snapshot", ["%s::UUID", "%s::TEXT"], (institute_id, period_code))
    return {"success": True, "message": "Rank snapshots captured successfully.", "data": res}


@router.get("/transactions")
async def list_xp_transactions(
    recipient_id: Optional[str] = Query(None),
    recipient_type: Optional[str] = Query(None),
    approval_status: Optional[str] = Query(None),
    category_code: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    eff_rec = str(user.get("id")) if (user.get("role") or "").lower() == "student" else recipient_id
    data = await call_proc(
        "fn_xp_list_transactions",
        ["%s::UUID", "%s::UUID", "%s::TEXT", "%s::TEXT", "%s::TEXT", "%s::INT", "%s::INT"],
        (institute_id, eff_rec or None, recipient_type, approval_status, category_code, page, page_size),
    )
    return {"success": True, "data": serialize_val(data or {})}


@router.post("/award")
async def api_award_xp(
    req: XPAwardRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.award")
    if req.amount is not None and abs(req.amount) > 10000 and (user.get("role") or "").lower() not in ADMIN_ROLES:
        raise HTTPException(status_code=403, detail="Awards above 10,000 XP require Administrator role.")
    res = await award_xp_event(
        institute_id=institute_id,
        recipient_id=req.recipient_id,
        amount=req.amount,
        source_type=req.source_type,
        source_id=req.source_id,
        description=req.description,
        rule_code=req.rule_code,
        category_code=req.category_code,
        awarded_by=user.get("id"),
        idempotency_key=req.idempotency_key,
        requires_approval=req.requires_approval,
        academic_year=req.academic_year,
        term_code=req.term_code,
    )
    if not res.get("success") and not res.get("skipped"):
        raise HTTPException(status_code=400, detail=res.get("error", "XP award failed"))
    try:
        from app.services.notification_hub import emit_notification, emit_role_notifications
        tx_id = str(res.get("transaction_id") or res.get("id") or "")
        status_str = str(res.get("approval_status") or res.get("status") or "APPROVED").upper()
        if status_str == "PENDING":
            await emit_role_notifications(
                institute_id=institute_id,
                roles=("super_admin", "admin", "director", "principal"),
                permission_keys=("xp.approve",),
                title="XP Award Pending Approval",
                message=f"{req.amount or ''} XP requested for approval ({req.description or req.rule_code or 'Recognition'}).",
                notif_type="work_approval",
                category="Recognition",
                priority="normal",
                reference_id=tx_id or None,
                reference_type="xp_transaction",
                action_url="/admin/leaderboard?tab=approvals",
                portal_scope="admin",
                exclude_user_id=user.get("id"),
            )
        elif req.recipient_id and str(req.recipient_id) != str(user.get("id") or "") and not res.get("skipped"):
            await emit_notification(
                title=f"You Earned +{res.get('amount') or req.amount or ''} XP!",
                message=req.description or f"Awarded via {req.source_type or 'recognition'}",
                notif_type="xp_awarded",
                category="Recognition",
                priority="normal",
                institute_id=institute_id,
                user_id=req.recipient_id,
                reference_id=tx_id or None,
                reference_type="xp_transaction",
                action_url="/admin/leaderboard",
                portal_scope="all",
                actor_id=user.get("id"),
                actor_name=user.get("full_name"),
            )
    except Exception:
        pass
    return {"success": True, "data": res}


@router.post("/reverse")
async def api_reverse_xp(
    req: XPReverseRequest,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.reverse")
    res = await reverse_xp_transaction(institute_id=institute_id, transaction_id=req.transaction_id, reversed_by=user.get("id"), reason=req.reason)
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error", "Reversal failed"))
    return {"success": True, "data": res}


@router.post("/transactions/{transaction_id}/approve")
async def api_approve_xp(
    transaction_id: str,
    req: ApprovalDecisionRequest = ApprovalDecisionRequest(),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.approve")
    res = await approve_pending_xp(institute_id, transaction_id, str(user.get("id")), "APPROVED", req.comments or "")
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error", "Approval failed"))
    try:
        from app.services.notification_hub import emit_notification
        from app.services.db_pool import exec_sql
        rows = await exec_sql("SELECT student_id::TEXT AS uid, amount FROM public.xp_transactions WHERE id = %s::UUID LIMIT 1;", (transaction_id,)) or []
        if rows and rows[0].get("uid") and str(rows[0]["uid"]) != str(user.get("id") or ""):
            await emit_notification(
                title=f"XP Award Approved (+{rows[0].get('amount') or ''} XP)",
                message=req.comments or "Your pending XP award has been approved!",
                notif_type="xp_awarded",
                category="Recognition",
                priority="normal",
                institute_id=institute_id,
                user_id=str(rows[0]["uid"]),
                reference_id=transaction_id,
                reference_type="xp_transaction",
                action_url="/admin/leaderboard",
                portal_scope="all",
                actor_id=str(user.get("id")),
                actor_name=user.get("full_name"),
            )
    except Exception:
        pass
    return {"success": True, "data": res}


@router.post("/transactions/{transaction_id}/reject")
async def api_reject_xp(
    transaction_id: str,
    req: ApprovalDecisionRequest = ApprovalDecisionRequest(),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.approve")
    res = await approve_pending_xp(institute_id, transaction_id, str(user.get("id")), "REJECTED", req.comments or "")
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error", "Rejection failed"))
    try:
        from app.services.notification_hub import emit_notification
        from app.services.db_pool import exec_sql
        rows = await exec_sql("SELECT awarded_by::TEXT AS uid, amount FROM public.xp_transactions WHERE id = %s::UUID LIMIT 1;", (transaction_id,)) or []
        if rows and rows[0].get("uid") and str(rows[0]["uid"]) != str(user.get("id") or ""):
            await emit_notification(
                title="XP Award Request Rejected",
                message=req.comments or f"Pending +{rows[0].get('amount') or ''} XP request was declined.",
                notif_type="work_approval",
                category="Recognition",
                priority="normal",
                institute_id=institute_id,
                user_id=str(rows[0]["uid"]),
                reference_id=transaction_id,
                reference_type="xp_transaction",
                action_url="/admin/leaderboard?tab=approvals",
                portal_scope="admin",
                actor_id=str(user.get("id")),
                actor_name=user.get("full_name"),
            )
    except Exception:
        pass
    return {"success": True, "data": res}


@router.get("/rules")
async def list_xp_rules(
    recipient_type: Optional[str] = Query(None),
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.view")
    rows = await call_proc("fn_xp_list_rules", ["%s::UUID", "%s::TEXT"], (institute_id, recipient_type))
    return {"success": True, "data": serialize_val(rows or [])}


@router.post("/rules")
async def create_xp_rule(
    req: XPRulePayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.settings.manage")
    if (req.recipient_type_code or "").strip().upper() == "INSTITUTION":
        raise HTTPException(status_code=400, detail="Institution-level XP rules are disabled; use Student or Staff.")
    row = await call_proc("fn_xp_upsert_rule", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, user.get("id"), None, json.dumps(req.model_dump())))
    return {"success": True, "data": serialize_val(row or {})}


@router.put("/rules/{rule_id}")
async def update_xp_rule(
    rule_id: str,
    req: XPRulePayload,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.settings.manage")
    if (req.recipient_type_code or "").strip().upper() == "INSTITUTION":
        raise HTTPException(status_code=400, detail="Institution-level XP rules are disabled; use Student or Staff.")
    row = await call_proc("fn_xp_upsert_rule", ["%s::UUID", "%s::UUID", "%s::UUID", "%s::JSONB"], (institute_id, user.get("id"), rule_id, json.dumps(req.model_dump(exclude_unset=True))))
    if not row:
        raise HTTPException(status_code=404, detail="XP rule not found")
    return {"success": True, "data": serialize_val(row)}


@router.delete("/rules/{rule_id}")
async def delete_xp_rule(
    rule_id: str,
    institute_id: str = Depends(require_institute_id),
    user: dict = Depends(get_current_user),
):
    await _require_permission(user, "xp.settings.manage")
    deleted = await call_proc("fn_xp_delete_rule", ["%s::UUID", "%s::UUID"], (institute_id, rule_id))
    if not deleted:
        raise HTTPException(status_code=404, detail="XP rule not found")
    return {"success": True, "message": "XP rule deleted"}
