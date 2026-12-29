"""
Platform Staff Users & Platform RBAC Management Endpoints
=========================================================
Manages internal platform staff (`platform_users`), role assignments,
institute-scope restrictions, platform roles (`platform_roles`), permission matrix,
anti-escalation checks, and role change history.
"""

from __future__ import annotations

import json
import secrets
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel

from app.core.platform_security import (
    actor_partner_scope,
    enforce_partner_owns_platform_user,
    record_platform_audit,
    require_platform_permission,
    require_root_platform_owner,
)
from app.services.db_pool import call_sp, exec_sql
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
    actor: dict = Depends(require_platform_permission("platform.users.read")),
):
    pid, is_root = actor_partner_scope(actor)
    sd = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    items = await call_sp(
        "fn_platform_list_users",
        "%s, %s, %s, %s, %s, %s::UUID, %s::BOOLEAN",
        (search, status, role_code, sort_by or "created_at", sd, pid, is_root),
    )
    return {"success": True, "data": items if isinstance(items, list) else []}


@router.post("/users")
async def create_platform_user(
    body: PlatformUserCreateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.users.screen.main.create", "platform.users.manage")),
):
    email = body.email.strip().lower()
    if not email or "@" not in email:
        raise HTTPException(status_code=400, detail="Valid email is required")
    if not body.role_codes:
        raise HTTPException(status_code=400, detail="At least one platform role is required")
    if "PLATFORM_OWNER" in [r.upper() for r in body.role_codes] and not actor.get("is_root_platform_owner"):
        raise HTTPException(status_code=403, detail="Only a root Platform Owner can assign the PLATFORM_OWNER role")

    pid, is_root = actor_partner_scope(actor)
    sb = get_supabase()
    # Create or locate GoTrue auth user cleanly (block cross-tenant hijack!)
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
        # Only attach existing auth.users row if root OR already belonging to caller's partner
        rows = await exec_sql("SELECT id::text AS id FROM auth.users WHERE LOWER(email) = %s LIMIT 1", (email,))
        if not rows:
            raise HTTPException(status_code=400, detail="Failed to provision platform user in Auth")
        cand_id = str(rows[0]["id"])
        if not is_root:
            existing_pu = await exec_sql(
                "SELECT partner_id::text AS partner_id FROM public.platform_users WHERE id = %s::uuid AND deleted_at IS NULL LIMIT 1;",
                (cand_id,),
            )
            if existing_pu and str(existing_pu[0].get("partner_id") or "").lower() != str(pid or "").lower():
                raise HTTPException(status_code=409, detail="Email is already registered to another organization")
            if not existing_pu:
                raise HTTPException(status_code=409, detail="Email is already registered in authentication")
        user_id = cand_id

    pid, is_root = actor_partner_scope(actor)
    try:
        res = await call_sp(
            "fn_platform_upsert_user",
            "%s::UUID, %s, %s, %s, %s, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::TEXT[], %s::UUID[], %s::UUID, %s::UUID, %s::BOOLEAN",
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
                pid,
                is_root,
            ),
        )
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc))

    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to save platform user"))

    pid, is_root = actor_partner_scope(actor)
    if pid and not is_root:
        await exec_sql(
            """
            UPDATE public.platform_users SET partner_id = %s::uuid, all_institutes_scope = FALSE, updated_at = NOW()
            WHERE id = %s::uuid;
            INSERT INTO public.federated_partner_users (platform_user_id, partner_id, email, updated_at)
            VALUES (%s::uuid, %s::uuid, %s, NOW())
            ON CONFLICT (platform_user_id, partner_id) DO UPDATE SET email = EXCLUDED.email, updated_at = NOW();
            """,
            (pid, user_id, user_id, pid, email),
            fetch=False,
        )

    try:
        from app.services.master_hub_client import schedule_master_sync
        target_org = str(pid) if (pid and not is_root) else "00000000-0000-0000-0000-000000000001"
        role_first = str(body.role_codes[0]) if body.role_codes else "platform_staff"
        schedule_master_sync(
            identities=[{
                "email": email,
                "org_id": target_org,
                "role_code": role_first.lower(),
                "portal_scope": "partner" if (pid and not is_root) else "platform",
                "app_code": "edushamiit_partners",
                "full_name": body.full_name,
                "phone": body.phone or "",
                "password": body.password if (body.password and len(body.password) >= 8) else None,
                "auth_user_id": user_id,
                "external_user_id": user_id,
                "department": body.department or "",
                "designation": body.designation or "",
                "source_stack": "edushamiit",
            }]
        )
    except Exception:
        pass

    await record_platform_audit(
        actor,
        "PLATFORM_USER_CREATED",
        "platform_users",
        user_id,
        target_user_id=user_id,
        request=request,
        metadata={"email": email, "roles": body.role_codes},
    )
    welcome_sent = False
    try:
        from app.services.email_service import dispatch_dynamic_welcome_email
        welcome_sent = await dispatch_dynamic_welcome_email(
            scope="partner" if (pid and not is_root) else "platform",
            user_id=user_id,
            email=email,
            full_name=body.full_name,
            role_label=", ".join(body.role_codes),
            partner_id=pid,
            request_host=request.headers.get("host"),
        )
    except Exception:
        welcome_sent = False
    return {"success": True, "data": {**(res if isinstance(res, dict) else {}), "welcome_email_sent": welcome_sent}}
    return {"success": True, "data": res}


@router.put("/users/{user_id}")
async def update_platform_user(
    user_id: str,
    body: PlatformUserUpdateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.users.screen.main.update", "platform.users.manage")),
):
    await enforce_partner_owns_platform_user(actor, user_id)
    if not actor.get("is_root_platform_owner") or actor.get("partner_id"):
        if any(str(r or "").strip().upper() in ("PLATFORM_OWNER", "PLATFORM_SUPER_ADMIN") for r in (body.role_codes or [])):
            raise HTTPException(status_code=403, detail="Only root platform owner can assign privileged owner roles")
        if body.all_institutes_scope:
            raise HTTPException(status_code=403, detail="Partners cannot grant all-institutes scope")
    from app.services.db_pool import exec_sql

    rows = await exec_sql("SELECT email FROM public.platform_users WHERE id = %s::UUID LIMIT 1", (user_id,))
    if not rows:
        raise HTTPException(status_code=404, detail="Platform user not found")

    pid, is_root = actor_partner_scope(actor)
    try:
        res = await call_sp(
            "fn_platform_upsert_user",
            "%s::UUID, %s, %s, %s, %s, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::TEXT[], %s::UUID[], %s::UUID, %s::UUID, %s::BOOLEAN",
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
                pid,
                is_root,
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


@router.delete("/users/{user_id}")
async def delete_platform_user(
    user_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.users.screen.main.delete", "platform.users.manage")),
):
    if str(user_id) == str(actor.get("id")):
        raise HTTPException(status_code=400, detail="Cannot delete your own platform account")
    await enforce_partner_owns_platform_user(actor, user_id)

    targets = await exec_sql(
        "SELECT id::text, email, is_platform_owner FROM public.platform_users WHERE id = %s::UUID AND deleted_at IS NULL LIMIT 1;",
        (user_id,),
    )
    if not targets:
        raise HTTPException(status_code=404, detail="Platform user not found")
    target = targets[0]
    if target.get("is_platform_owner"):
        raise HTTPException(status_code=403, detail="Cannot delete Platform Owner account")

    await exec_sql(
        "UPDATE public.platform_admin_sessions SET is_active = FALSE, revoked_at = NOW(), revoke_reason = 'USER_DELETED' WHERE platform_user_id = %s::UUID;",
        (user_id,),
        fetch=False,
    )
    await exec_sql(
        "DELETE FROM public.platform_user_roles WHERE platform_user_id = %s::UUID;",
        (user_id,),
        fetch=False,
    )
    await exec_sql(
        "UPDATE public.platform_users SET deleted_at = NOW(), status = 'inactive', updated_by = %s::UUID, updated_at = NOW() WHERE id = %s::UUID;",
        (actor["id"], user_id),
        fetch=False,
    )
    await record_platform_audit(
        actor,
        "PLATFORM_USER_DELETED",
        "platform_users",
        user_id,
        target_user_id=user_id,
        request=request,
        metadata={"email": target.get("email")},
    )
    return {"success": True, "message": "Platform staff user removed", "data": {"id": user_id}}


@router.get("/roles")
async def list_platform_roles(
    sort_by: str = Query("hierarchy_level"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("ASC"),
    actor: dict = Depends(require_platform_permission("platform.roles.read")),
):
    pid, is_root = actor_partner_scope(actor)
    sd = "DESC" if (sort_dir or sort_order or "ASC").upper() == "DESC" else "ASC"
    data = await call_sp(
        "fn_platform_list_roles",
        "%s, %s, %s::UUID, %s::BOOLEAN",
        (sort_by or "hierarchy_level", sd, pid, is_root),
    )
    return {"success": True, "data": data or {"roles": [], "catalog": []}}


@router.post("/roles")
async def create_platform_role(
    body: PlatformRoleUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.screen.main.create", "platform.roles.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_roles_upsert",
        "%s::UUID, %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN",
        (None, json.dumps({
            "code": body.code,
            "display_name": body.display_name,
            "description": body.description,
            "hierarchy_level": body.hierarchy_level,
            "is_active": body.is_active,
        }), actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        err_msg = (res or {}).get("error", "Role creation failed")
        raise HTTPException(status_code=403 if "reserved global role" in str(err_msg).lower() else 400, detail=err_msg)
    await record_platform_audit(actor, "PLATFORM_ROLE_CREATED", "platform_roles", str(res.get("role_id")), request=request)
    return {"success": True, "data": res}


@router.put("/roles/{role_id}")
async def update_platform_role(
    role_id: str,
    body: PlatformRoleUpsertRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.screen.main.update", "platform.roles.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_roles_upsert",
        "%s::UUID, %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN",
        (role_id, json.dumps({
            "code": body.code,
            "display_name": body.display_name,
            "description": body.description,
            "hierarchy_level": body.hierarchy_level,
            "is_active": body.is_active,
        }), actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        err_msg = (res or {}).get("error", "Role update failed")
        raise HTTPException(status_code=403 if "only edit custom roles" in str(err_msg).lower() else 400, detail=err_msg)
    await record_platform_audit(actor, "PLATFORM_ROLE_UPDATED", "platform_roles", role_id, request=request)
    return {"success": True, "data": res}


@router.delete("/roles/{role_id}")
async def delete_platform_role(
    role_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.screen.main.delete", "platform.roles.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_roles_delete",
        "%s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN",
        (role_id, actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        err_msg = (res or {}).get("error", "Cannot delete role")
        raise HTTPException(status_code=403 if "access denied" in str(err_msg).lower() or "built-in" in str(err_msg).lower() else 400, detail=err_msg)
    await record_platform_audit(actor, "PLATFORM_ROLE_DELETED", "platform_roles", role_id, request=request)
    return {"success": True, "message": "Platform role deleted", "data": {"id": role_id}}


@router.put("/roles/{role_id}/matrix")
async def save_platform_role_matrix(
    role_id: str,
    body: PlatformRoleMatrixSaveRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.screen.main.update", "platform.roles.feature.publish", "platform.roles.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    cur = await call_sp("fn_platform_rbac_get_role_matrix", "%s::UUID", (role_id,))
    r_meta = (cur or {}).get("role") or {}
    if not r_meta:
        raise HTTPException(status_code=404, detail="Platform role not found")
    if not is_root and (not r_meta.get("partner_id") or str(r_meta.get("partner_id")).lower() != str(pid or "").lower()):
        raise HTTPException(status_code=403, detail="Partner admins can only edit custom roles owned by their partner organization")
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
    actor: dict = Depends(require_platform_permission("platform.roles.read")),
):
    pid, is_root = actor_partner_scope(actor)
    items = await call_sp("fn_platform_get_role_history", "%s::UUID, %s::UUID, %s::BOOLEAN", (role_id, pid, is_root))
    return {"success": True, "data": items if isinstance(items, list) else []}
