"""
Platform School Management Endpoints
====================================
Paginated directory, invitation-based school registration (never creates passwords
manually), 11-tab school detail, profile/config updates, suspend-with-reason /
activate / reactivate, bulk status transitions, CSV export, and school user overview.
"""

from __future__ import annotations

import csv
import hashlib
import io
import json
import secrets
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from fastapi.responses import StreamingResponse
from pydantic import BaseModel

from app.core.platform_security import (
    enforce_platform_school_scope,
    record_platform_audit,
    require_platform_permission,
)
from app.services.db_pool import call_sp
from app.services.email_service import get_email_service

router = APIRouter(tags=["Platform Schools"])


class SchoolRegisterRequest(BaseModel):
    name: str
    school_code: Optional[str] = None
    address: Optional[str] = None
    phone: Optional[str] = None
    school_email: Optional[str] = None
    board: Optional[str] = "CBSE"
    admin_name: str
    admin_email: str
    admin_phone: Optional[str] = None
    plan_code: Optional[str] = "premium"
    billing_cycle: Optional[str] = "trial"
    custom_domain: Optional[str] = None
    branding: Optional[Dict[str, Any]] = None
    academic_config: Optional[Dict[str, Any]] = None
    feature_overrides: Optional[List[Dict[str, Any]]] = None
    agreement_ids_accepted: Optional[List[str]] = None


class SchoolProfileUpdateRequest(BaseModel):
    name: Optional[str] = None
    school_email: Optional[str] = None
    phone: Optional[str] = None
    address: Optional[str] = None
    board: Optional[str] = None
    custom_domain: Optional[str] = None
    owner_name: Optional[str] = None
    owner_email: Optional[str] = None
    branding: Optional[Dict[str, Any]] = None
    academic_config: Optional[Dict[str, Any]] = None
    module_toggles: Optional[Dict[str, Any]] = None


class SchoolStatusRequest(BaseModel):
    action: str  # activate | suspend | reactivate
    reason: Optional[str] = None


class BulkSchoolStatusRequest(BaseModel):
    school_ids: List[str]
    action: str
    reason: Optional[str] = None


class SchoolAdminInviteRequest(BaseModel):
    email: str
    full_name: str
    phone: Optional[str] = None
    role_name: str = "admin"


class SchoolConfigurationUpdateRequest(BaseModel):
    system_name: Optional[str] = None
    timezone: Optional[str] = None
    date_format: Optional[str] = None
    enable_two_factor: Optional[bool] = None
    send_renewal_reminders: Optional[bool] = None
    custom_domain: Optional[str] = None
    auto_logout_minutes: Optional[int] = None


class TrialExtendRequest(BaseModel):
    extra_days: int = 14
    reason: Optional[str] = None


@router.get("/schools/availability")
async def check_school_availability(
    name: Optional[str] = Query(None),
    school_code: Optional[str] = Query(None),
    custom_domain: Optional[str] = Query(None),
    _: dict = Depends(require_platform_permission("platform.schools.read")),
):
    data = await call_sp(
        "fn_platform_check_school_availability",
        "%s, %s, %s",
        (name, school_code, custom_domain),
    )
    return {"success": True, "data": data or {}}


@router.get("/schools")
async def list_platform_schools(
    search: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    subscription_status: Optional[str] = Query(None),
    plan_code: Optional[str] = Query(None),
    reg_from: Optional[str] = Query(None),
    reg_to: Optional[str] = Query(None),
    sort_by: str = Query("created_at"),
    sort_dir: str = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=200),
    actor: dict = Depends(require_platform_permission("platform.schools.read")),
):
    data = await call_sp(
        "fn_platform_list_schools",
        "%s, %s, %s, %s, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s, %s, %s::INT, %s::INT, %s::UUID",
        (
            search,
            status,
            subscription_status,
            plan_code,
            reg_from,
            reg_to,
            sort_by,
            sort_dir,
            page,
            page_size,
            actor["id"],
        ),
    )
    return {"success": True, "data": data or {"items": [], "total": 0, "page": page, "page_size": page_size}}


@router.get("/schools/export")
async def export_platform_schools(
    request: Request,
    status: Optional[str] = Query(None),
    plan_code: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.schools.read")),
):
    data = await call_sp(
        "fn_platform_list_schools",
        "%s, %s, %s, %s, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s, %s, %s::INT, %s::INT, %s::UUID",
        (None, status, None, plan_code, None, None, "created_at", "desc", 1, 200, actor["id"]),
    )
    items = (data or {}).get("items") or []
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["School ID", "School Code", "Name", "Board", "Status", "Plan", "Students", "Teachers", "Total Users", "Owner Email", "Created At"])
    for s in items:
        w.writerow([
            s.get("id"), s.get("school_code"), s.get("name"), s.get("board"),
            s.get("status"), s.get("plan_code"), s.get("students_count"),
            s.get("teachers_count"), s.get("total_users_count"), s.get("owner_email"), s.get("created_at"),
        ])
    await record_platform_audit(actor, "SCHOOLS_EXPORT_CSV", "schools", None, request=request)
    buf.seek(0)
    return StreamingResponse(
        iter([buf.getvalue()]),
        media_type="text/csv",
        headers={"Content-Disposition": "attachment; filename=platform_schools_directory.csv"},
    )


@router.post("/schools/register")
async def register_school_and_invite(
    body: SchoolRegisterRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.schools.create")),
):
    if not body.admin_email or "@" not in body.admin_email:
        raise HTTPException(status_code=400, detail="Valid primary administrator email is required")

    raw_token = secrets.token_urlsafe(32)
    token_hash = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()

    res = await call_sp(
        "fn_platform_register_school_and_invite",
        "%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s::JSONB, %s::JSONB, %s::JSONB, %s, %s::UUID",
        (
            body.name,
            body.school_code,
            body.address,
            body.phone,
            body.school_email,
            body.board,
            body.admin_name,
            body.admin_email,
            body.admin_phone,
            body.plan_code,
            body.billing_cycle,
            body.custom_domain,
            json.dumps(body.branding or {}),
            json.dumps(body.academic_config or {}),
            json.dumps(body.feature_overrides or []),
            token_hash,
            actor["id"],
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "School registration failed"))

    school_id = str(res["school_id"])

    # Record initial agreement acceptance if provided (SP resolves current version_id cleanly)
    for ag_id in body.agreement_ids_accepted or []:
        try:
            await call_sp(
                "fn_platform_record_agreement_acceptance",
                "%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s, %s, %s, %s",
                (school_id, ag_id, None, actor["id"], body.admin_name, body.admin_email, "invited_admin", request.client.host if request.client else None),
            )
        except Exception:
            pass

    # Dispatch activation invitation email cleanly (never block if SMTP disabled locally)
    try:
        email_svc = get_email_service()
        email_svc.send_email(
            to_email=body.admin_email.strip().lower(),
            subject=f"Activate your EduSHAMIIT Admin Account — {body.name}",
            html_content=(
                f"<p>Hello {body.admin_name},</p>"
                f"<p>Your school <strong>{body.name}</strong> has been registered on EduSHAMIIT.</p>"
                f"<p>Use activation token <code>{raw_token}</code> on the Account Activation screen (expires in 72 hours).</p>"
            ),
        )
    except Exception:
        pass

    await record_platform_audit(
        actor,
        "SCHOOL_REGISTERED",
        "schools",
        school_id,
        target_school_id=school_id,
        request=request,
        metadata={"school_code": res.get("school_code"), "plan": body.plan_code, "admin_email": body.admin_email},
    )

    domain_probe = None
    try:
        from app.services.domain_service import (
            auto_sync_and_verify_saved_domain,
            invalidate_domain_cache,
            sync_nginx_portal_map,
        )
        invalidate_domain_cache()
        if body.custom_domain and body.custom_domain.strip():
            domain_probe = await auto_sync_and_verify_saved_domain(
                school_id,
                body.custom_domain,
                request=request,
                portal_type="admin",
                actor_id=actor["id"],
            )
        else:
            await sync_nginx_portal_map()
    except Exception:
        pass

    return {
        "success": True,
        "message": f"School '{body.name}' registered and invitation issued to {body.admin_email}.",
        "data": {**res, "activation_token": raw_token, "domain_probe": domain_probe},
    }


@router.get("/schools/{school_id}")
async def get_school_detail(
    school_id: str,
    actor: dict = Depends(require_platform_permission("platform.schools.read")),
):
    enforce_platform_school_scope(actor, school_id)
    data = await call_sp("fn_platform_get_school_detail", "%s::UUID", (school_id,))
    if not isinstance(data, dict) or not data.get("found"):
        raise HTTPException(status_code=404, detail="School not found")
    return {"success": True, "data": data}


@router.put("/schools/{school_id}/profile")
async def update_school_profile(
    school_id: str,
    body: SchoolProfileUpdateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.schools.update")),
):
    enforce_platform_school_scope(actor, school_id)
    if body.custom_domain and body.custom_domain.strip():
        from app.services.domain_service import is_reserved_platform_host, normalize_hostname
        clean_dom = normalize_hostname(body.custom_domain)
        if is_reserved_platform_host(clean_dom):
            raise HTTPException(
                status_code=400,
                detail=f"Host '{clean_dom or body.custom_domain}' is reserved for the platform gateway and cannot be bound to a single institution.",
            )

    res = await call_sp(
        "fn_platform_update_school_profile",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s, %s::JSONB, %s::JSONB, %s::JSONB, %s::UUID",
        (
            school_id,
            body.name,
            body.school_email,
            body.phone,
            body.address,
            body.board,
            body.custom_domain,
            body.owner_name,
            body.owner_email,
            json.dumps(body.branding) if body.branding is not None else None,
            json.dumps(body.academic_config) if body.academic_config is not None else None,
            json.dumps(body.module_toggles) if body.module_toggles is not None else None,
            actor["id"],
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error", "School update failed"))

    await record_platform_audit(actor, "SCHOOL_UPDATED", "schools", school_id, target_school_id=school_id, request=request)
    domain_probe = None
    try:
        from app.services.domain_service import (
            auto_sync_and_verify_saved_domain,
            invalidate_domain_cache,
            sync_nginx_portal_map,
        )
        invalidate_domain_cache()
        if body.custom_domain and body.custom_domain.strip():
            domain_probe = await auto_sync_and_verify_saved_domain(
                school_id,
                body.custom_domain,
                request=request,
                portal_type="admin",
                actor_id=actor["id"],
            )
        else:
            await sync_nginx_portal_map()
    except Exception:
        pass
    return {"success": True, "data": {**res, "domain_probe": domain_probe}}


@router.post("/schools/{school_id}/invite-admin")
async def issue_or_resend_school_admin_invite(
    school_id: str,
    body: SchoolAdminInviteRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.schools.update")),
):
    enforce_platform_school_scope(actor, school_id)
    if not body.email or "@" not in body.email:
        raise HTTPException(status_code=400, detail="Valid administrator email is required")

    raw_token = secrets.token_urlsafe(32)
    token_hash = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()
    res = await call_sp(
        "fn_platform_resend_or_issue_school_invite",
        "%s::UUID, %s, %s, %s, %s, %s, %s::UUID",
        (school_id, body.email, body.full_name, body.phone, body.role_name, token_hash, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Failed to issue invite"))

    try:
        email_svc = get_email_service()
        email_svc.send_email(
            to_email=body.email.strip().lower(),
            subject=f"Activate your EduSHAMIIT Admin Account — {res.get('school_name')}",
            html_content=(
                f"<p>Hello {body.full_name},</p>"
                f"<p>You have been invited as an administrator for <strong>{res.get('school_name')}</strong>.</p>"
                f"<p>Use activation token <code>{raw_token}</code> within 72 hours.</p>"
            ),
        )
    except Exception:
        pass

    await record_platform_audit(actor, "SCHOOL_ADMIN_INVITED", "school_admin_invitations", str(res.get("invitation_id")), target_school_id=school_id, request=request)
    return {"success": True, "data": {**res, "activation_token": raw_token}}


@router.post("/schools/{school_id}/invitations/{invitation_id}/revoke")
async def revoke_school_admin_invite(
    school_id: str,
    invitation_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.schools.update")),
):
    enforce_platform_school_scope(actor, school_id)
    res = await call_sp("fn_platform_revoke_school_invite", "%s::UUID, %s::UUID", (school_id, invitation_id))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Invitation not found"))
    await record_platform_audit(actor, "SCHOOL_INVITATION_REVOKED", "school_admin_invitations", invitation_id, target_school_id=school_id, request=request)
    return {"success": True, "data": res}


@router.put("/schools/{school_id}/configuration")
async def update_school_configuration(
    school_id: str,
    body: SchoolConfigurationUpdateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.schools.update")),
):
    enforce_platform_school_scope(actor, school_id)
    if body.custom_domain and body.custom_domain.strip():
        from app.services.domain_service import is_reserved_platform_host, normalize_hostname
        clean_dom = normalize_hostname(body.custom_domain)
        if is_reserved_platform_host(clean_dom):
            raise HTTPException(
                status_code=400,
                detail=f"Host '{clean_dom or body.custom_domain}' is reserved for the platform gateway and cannot be bound to a single institution.",
            )

    res = await call_sp(
        "fn_platform_update_school_configuration",
        "%s::UUID, %s, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s, %s::INT",
        (
            school_id,
            body.system_name,
            body.timezone,
            body.date_format,
            body.enable_two_factor,
            body.send_renewal_reminders,
            body.custom_domain,
            body.auto_logout_minutes,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 404), detail=(res or {}).get("error", "School configuration update failed"))
    domain_probe = None
    try:
        from app.services.domain_service import (
            auto_sync_and_verify_saved_domain,
            invalidate_domain_cache,
            sync_nginx_portal_map,
        )
        invalidate_domain_cache()
        if body.custom_domain and body.custom_domain.strip():
            domain_probe = await auto_sync_and_verify_saved_domain(
                school_id,
                body.custom_domain,
                request=request,
                portal_type="admin",
                actor_id=actor["id"],
            )
        else:
            await sync_nginx_portal_map()
    except Exception:
        pass
    await record_platform_audit(actor, "SCHOOL_CONFIGURATION_UPDATED", "system_configurations", school_id, target_school_id=school_id, request=request)
    return {"success": True, "data": {**res, "domain_probe": domain_probe}}


@router.post("/schools/{school_id}/trial-extend")
async def extend_school_trial_period(
    school_id: str,
    body: TrialExtendRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage")),
):
    enforce_platform_school_scope(actor, school_id)
    res = await call_sp(
        "fn_platform_extend_school_trial",
        "%s::UUID, %s::INT, %s, %s::UUID",
        (school_id, body.extra_days, body.reason, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to extend trial"))
    await record_platform_audit(actor, "SCHOOL_TRIAL_EXTENDED", "school_subscriptions", school_id, target_school_id=school_id, reason=body.reason, request=request, metadata=res)
    return {"success": True, "data": res}


@router.post("/schools/{school_id}/status")
async def transition_school_status(
    school_id: str,
    body: SchoolStatusRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.schools.suspend")),
):
    enforce_platform_school_scope(actor, school_id)
    res = await call_sp(
        "fn_platform_update_school_status",
        "%s::UUID, %s, %s, %s::UUID",
        (school_id, body.action, body.reason, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Status update failed"))

    await record_platform_audit(
        actor,
        f"SCHOOL_{body.action.upper()}",
        "schools",
        school_id,
        target_school_id=school_id,
        reason=body.reason,
        request=request,
        metadata=res,
    )
    return {"success": True, "data": res}


@router.post("/schools/bulk-status")
async def bulk_transition_school_status(
    body: BulkSchoolStatusRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.schools.suspend")),
):
    if not body.school_ids:
        raise HTTPException(status_code=400, detail="Select at least one school")
    results = []
    for sid in body.school_ids:
        enforce_platform_school_scope(actor, sid)
        res = await call_sp(
            "fn_platform_update_school_status",
            "%s::UUID, %s, %s, %s::UUID",
            (sid, body.action, body.reason, actor["id"]),
        )
        results.append({"school_id": sid, **(res or {})})
    await record_platform_audit(
        actor,
        f"SCHOOL_BULK_{body.action.upper()}",
        "schools",
        None,
        reason=body.reason,
        request=request,
        metadata={"school_ids": body.school_ids},
    )
    return {"success": True, "data": {"results": results}}


@router.get("/school-users")
async def list_school_users_overview(
    school_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    role: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(25, ge=1, le=200),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.schools.read")),
):
    if school_id:
        enforce_platform_school_scope(actor, school_id)
    sd = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    data = await call_sp(
        "fn_platform_list_school_users",
        "%s::UUID, %s, %s, %s, %s::INT, %s::INT, %s, %s",
        (school_id, search, role, status, page, page_size, sort_by or "created_at", sd),
    )
    return {"success": True, "data": data or {"items": [], "total": 0, "page": page, "page_size": page_size}}
