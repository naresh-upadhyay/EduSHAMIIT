"""
Platform Staff Users & Platform RBAC Management Endpoints
=========================================================
Manages internal platform staff (`platform_users`), role assignments,
institute-scope restrictions, platform roles (`platform_roles`), permission matrix,
anti-escalation checks, and role change history.
"""

from __future__ import annotations

import secrets
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel

from app.core.platform_security import record_platform_audit, require_platform_permission
from app.services.db_pool import call_sp
from app.services.supabase_client import get_supabase

router = APIRouter(tags=["Platform Users & RBAC"])


class PlatformUserCreateRequest(BaseModel):
    email: str
    full_name: str
    phone: Optional[str] = None
    department: Optional[str] = "Platform Operations"
    designation: Optional[str] = "Platform Staff"
    password: Optional[str] = None
    status: Optional[str] = "active"
    mfa_enforced: bool = True
    all_institutes_scope: bool = True
    role_codes: List[str]
    institute_ids: Optional[List[str]] = None


class PlatformUserUpdateRequest(BaseModel):
    full_name: str
    phone: Optional[str] = None
    department: Optional[str] = "Platform Operations"
    designation: Optional[str] = "Platform Staff"
    status: str = "active"
    mfa_enforced: bool = True
    all_institutes_scope: bool = True
    role_codes: List[str]
    institute_ids: Optional[List[str]] = None


class PlatformRoleUpsertRequest(BaseModel):
    role_id: Optional[str] = None
    code: str
    display_name: str
    description: Optional[str] = None
    hierarchy_level: Optional[int] = 3
    is_active: Optional[bool] = True


class PlatformRoleMatrixSaveRequest(BaseModel):
    permission_keys: List[str]
    reason: Optional[str] = None


@router.get("/users")
async def list_platform_users(
    search: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    role_code: Optional[str] = Query(None),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    _: dict = Depends(require_platform_permission("platform.users.read")),
):
    sd = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    items = await call_sp("fn_platform_list_users", "%s, %s, %s, %s, %s", (search, status, role_code, sort_by or "created_at", sd))
    return {"success": True, "data": items if isinstance(items, list) else []}


@router.post("/users")
async def create_platform_user(
    body: PlatformUserCreateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.users.manage")),
):
    email = body.email.strip().lower()
    if not email or "@" not in email:
        raise HTTPException(status_code=400, detail="Valid email is required")
    if not body.role_codes:
        raise HTTPException(status_code=400, detail="At least one platform role is required")
    if "PLATFORM_OWNER" in [r.upper() for r in body.role_codes] and not actor.get("is_platform_owner"):
        raise HTTPException(status_code=403, detail="Only a Platform Owner can assign the PLATFORM_OWNER role")

    sb = get_supabase()
    # Create or locate GoTrue auth user cleanly
    pwd = body.password if (body.password and len(body.password) >= 8) else (secrets.token_urlsafe(16) + "A1!")
    user_id = None
    try:
        auth_resp = await sb.auth().admin_create_user(
            {
                "email": email,
                "password": pwd,
                "email_confirm": True,
                "app_metadata": {"token_domain": "platform"},
            }
        )
        user_id = str(auth_resp.user.id)
    except Exception:
        # Look up existing auth.users row via pooled helper if user already exists in Auth
        from app.services.db_pool import exec_sql

        rows = await exec_sql("SELECT id FROM auth.users WHERE LOWER(email) = %s LIMIT 1", (email,))
        if rows:
            user_id = str(rows[0]["id"])
        else:
            raise HTTPException(status_code=400, detail="Failed to provision platform user in Auth")

    try:
        res = await call_sp(
            "fn_platform_upsert_user",
            "%s::UUID, %s, %s, %s, %s, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::TEXT[], %s::UUID[], %s::UUID",
            (
                user_id,
                email,
                body.full_name,
                body.phone,
                body.department,
                body.designation,
                body.status,
                body.mfa_enforced,
                body.all_institutes_scope,
                body.role_codes,
                body.institute_ids or [],
                actor["id"],
            ),
        )
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc))

    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to save platform user"))

    await record_platform_audit(
        actor,
        "PLATFORM_USER_CREATED",
        "platform_users",
        user_id,
        target_user_id=user_id,
        request=request,
        metadata={"email": email, "roles": body.role_codes},
    )
    return {"success": True, "data": res}


@router.put("/users/{user_id}")
async def update_platform_user(
    user_id: str,
    body: PlatformUserUpdateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.users.manage")),
):
    from app.services.db_pool import exec_sql

    rows = await exec_sql("SELECT email FROM public.platform_users WHERE id = %s::UUID LIMIT 1", (user_id,))
    if not rows:
        raise HTTPException(status_code=404, detail="Platform user not found")

    try:
        res = await call_sp(
            "fn_platform_upsert_user",
            "%s::UUID, %s, %s, %s, %s, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::TEXT[], %s::UUID[], %s::UUID",
            (
                user_id,
                rows[0]["email"],
                body.full_name,
                body.phone,
                body.department,
                body.designation,
                body.status,
                body.mfa_enforced,
                body.all_institutes_scope,
                body.role_codes,
                body.institute_ids or [],
                actor["id"],
            ),
        )
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc))

    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to update platform user"))

    await record_platform_audit(
        actor,
        "PLATFORM_USER_UPDATED",
        "platform_users",
        user_id,
        target_user_id=user_id,
        request=request,
        metadata={"roles": body.role_codes, "status": body.status},
    )
    return {"success": True, "data": res}


@router.get("/roles")
async def list_platform_roles(
    sort_by: str = Query("hierarchy_level"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("ASC"),
    _: dict = Depends(require_platform_permission("platform.roles.read")),
):
    sd = "DESC" if (sort_dir or sort_order or "ASC").upper() == "DESC" else "ASC"
    data = await call_sp("fn_platform_list_roles", "%s, %s", (sort_by or "hierarchy_level", sd))
    return {"success": True, "data": data or {"roles": [], "catalog": []}}


@router.post("/roles")
async def create_platform_role(
    body: PlatformRoleUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.manage")),
):
    res = await call_sp(
        "fn_platform_upsert_role",
        "%s::UUID, %s, %s, %s, %s::INT, %s::BOOLEAN, %s::UUID",
        (None, body.code, body.display_name, body.description, body.hierarchy_level, body.is_active, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Role creation failed"))
    await record_platform_audit(actor, "PLATFORM_ROLE_CREATED", "platform_roles", str(res.get("role_id")), request=request)
    return {"success": True, "data": res}


@router.put("/roles/{role_id}")
async def update_platform_role(
    role_id: str,
    body: PlatformRoleUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.manage")),
):
    res = await call_sp(
        "fn_platform_upsert_role",
        "%s::UUID, %s, %s, %s, %s::INT, %s::BOOLEAN, %s::UUID",
        (role_id, body.code, body.display_name, body.description, body.hierarchy_level, body.is_active, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Role update failed"))
    await record_platform_audit(actor, "PLATFORM_ROLE_UPDATED", "platform_roles", role_id, request=request)
    return {"success": True, "data": res}


@router.put("/roles/{role_id}/matrix")
async def save_platform_role_matrix(
    role_id: str,
    body: PlatformRoleMatrixSaveRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.manage")),
):
    res = await call_sp(
        "fn_platform_save_role_matrix",
        "%s::UUID, %s::TEXT[], %s::UUID, %s",
        (role_id, body.permission_keys, actor["id"], body.reason),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=403, detail=(res or {}).get("error", "Failed to save role permissions"))

    await record_platform_audit(
        actor,
        "PLATFORM_ROLE_MATRIX_SAVED",
        "platform_role_permissions",
        role_id,
        reason=body.reason,
        request=request,
        metadata={"permissions_count": len(body.permission_keys)},
    )
    return {"success": True, "data": res}


@router.get("/roles/history")
async def get_platform_role_history(
    role_id: Optional[str] = Query(None),
    _: dict = Depends(require_platform_permission("platform.roles.read")),
):
    items = await call_sp("fn_platform_get_role_history", "%s::UUID", (role_id,))
    return {"success": True, "data": items if isinstance(items, list) else []}
