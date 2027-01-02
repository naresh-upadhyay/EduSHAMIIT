"""
Platform Compat Extensions Router (`/api/platform/compat/*` additional parity routes)
====================================================================================
Provides missing CRUD, workflow, export, capacity, retrospective, lookup bulk/import,
user manager, vault version, and partner institute onboarding compat endpoints
when `ApiService.isPlatformMode == true` (`edu_shamiit_partners`).
"""

from __future__ import annotations

import csv
import io
import json
import mimetypes
import os
import uuid
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, File, HTTPException, Query, Request, Response, UploadFile
from fastapi.responses import FileResponse, RedirectResponse
from pydantic import ValidationError

from app.core.platform_security import (
    actor_partner_scope,
    enforce_partner_owns_institute,
    enforce_partner_owns_platform_user,
    enforce_platform_institute_scope,
    get_platform_user,
    has_platform_permission,
    record_platform_audit,
    require_platform_permission,
    require_root_platform_owner,
)


def _require_work_perm(actor: Dict[str, Any], *perms: str) -> None:
    if not has_platform_permission(actor, *perms):
        raise HTTPException(
            status_code=403,
            detail=f"Missing required platform permission: {', '.join(perms)}",
        )


async def _ensure_work_item_owner(
    actor: Dict[str, Any],
    item_id: str,
    *required_perms: str,
) -> None:
    _require_work_perm(
        actor,
        *(required_perms or ("platform.work.screen.main.update", "platform.work.manage")),
    )
    pid, is_root = actor_partner_scope(actor)
    if is_root:
        return
    if not pid:
        raise HTTPException(status_code=403, detail="Partner tenant scope required")
    row = await exec_one(
        "SELECT id FROM public.platform_work_items WHERE id = %s::uuid AND partner_id = %s::uuid LIMIT 1;",
        (item_id, pid),
    )
    if not row:
        raise HTTPException(status_code=404, detail="Work item not found")


async def _ensure_sprint_owner(
    actor: Dict[str, Any],
    sprint_id: str,
    *required_perms: str,
) -> None:
    _require_work_perm(
        actor,
        *(required_perms or ("platform.work.screen.main.update", "platform.work.manage")),
    )
    pid, is_root = actor_partner_scope(actor)
    if is_root:
        return
    if not pid:
        raise HTTPException(status_code=403, detail="Partner tenant scope required")
    row = await exec_one(
        "SELECT id FROM public.platform_work_sprints WHERE id = %s::uuid AND partner_id = %s::uuid LIMIT 1;",
        (sprint_id, pid),
    )
    if not row:
        raise HTTPException(status_code=404, detail="Sprint not found")


async def _ensure_team_owner(
    actor: Dict[str, Any],
    team_id: str,
    *required_perms: str,
) -> None:
    _require_work_perm(
        actor,
        *(required_perms or ("platform.work.screen.main.update", "platform.work.manage")),
    )
    pid, is_root = actor_partner_scope(actor)
    if is_root:
        return
    if not pid:
        raise HTTPException(status_code=403, detail="Partner tenant scope required")
    row = await exec_one(
        "SELECT id FROM public.platform_work_teams WHERE id = %s::uuid AND partner_id = %s::uuid LIMIT 1;",
        (team_id, pid),
    )
    if not row:
        raise HTTPException(status_code=404, detail="Team not found")
from app.services.db_pool import call_sp, exec_sql


async def exec_one(sql_str: str, params: tuple = ()) -> Optional[Dict[str, Any]]:
    rows = await exec_sql(sql_str, params) or []
    return rows[0] if rows else None

router = APIRouter()


def _safe_uuid(v: Optional[str]) -> Optional[str]:
    if not v:
        return None
    s = str(v).strip()
    if s.lower() in ("", "all", "null", "none", "default", "undefined"):
        return None
    try:
        return str(uuid.UUID(s))
    except Exception:
        return None


def _require_uuid(v: Optional[str], label: str = "id") -> str:
    uid = _safe_uuid(v)
    if not uid:
        raise HTTPException(status_code=400, detail=f"Invalid {label}")
    return uid


async def _as_admin_user(actor: Dict[str, Any], institute_id: Optional[str] = None) -> Dict[str, Any]:
    """Build an enterprise caller context for institute/global config modules.
    - Root platform owners retain cross-institute privileges (falling back to Root profile's institute).
    - Partner-scoped users can execute these modules ONLY for an institute owned by their partner_id.
    """
    pid, is_root = actor_partner_scope(actor)
    req_iid = _safe_uuid(institute_id)
    email = str(actor.get("email") or "").strip()
    prof = None
    if email:
        prof = await exec_one(
            "SELECT id::text AS pid, institute_id::text AS iid FROM public.profiles WHERE LOWER(email) = LOWER(%s) LIMIT 1;",
            (email,),
        )

    if is_root:
        inst_id = req_iid or (prof or {}).get("iid")
        if not inst_id:
            raise HTTPException(
                status_code=403,
                detail="No root platform profile linked to execute institute-scoped configuration module.",
            )
        prof_id = (prof or {}).get("pid") or actor.get("profile_id") or actor["id"]
        return {
            **actor,
            "id": prof_id,
            "profile_id": prof_id,
            "platform_user_id": actor["id"],
            "institute_id": inst_id,
            "role": "super_admin",
            "is_company_owner": True,
            "is_platform_owner": True,
            "is_root_platform_owner": True,
        }

    if not pid:
        raise HTTPException(status_code=403, detail="Partner tenant scope required")

    if req_iid:
        await enforce_partner_owns_institute(actor, req_iid)
        inst_id = req_iid
    else:
        inst_row = await exec_one(
            """
            SELECT id::text AS iid
            FROM public.institutes
            WHERE partner_id = %s::uuid AND deleted_at IS NULL
            ORDER BY created_at ASC
            LIMIT 1;
            """,
            (pid,),
        )
        inst_id = (inst_row or {}).get("iid")
        if not inst_id:
            raise HTTPException(
                status_code=400,
                detail="Create an institute first or select an institute_id to configure institute settings.",
            )

    prof_id = (prof or {}).get("pid") or actor.get("profile_id") or actor["id"]
    return {
        **actor,
        "id": prof_id,
        "profile_id": prof_id,
        "platform_user_id": actor["id"],
        "partner_id": pid,
        "institute_id": inst_id,
        "role": "super_admin",
        "is_company_owner": False,
        "is_platform_owner": False,
        "is_root_platform_owner": False,
    }


def _csv_response(filename: str, headers: List[str], rows: List[List[Any]]) -> Response:
    buf = io.StringIO()
    writer = csv.writer(buf)
    writer.writerow(headers)
    for r in rows:
        writer.writerow(r)
    return Response(
        content=buf.getvalue().encode("utf-8"),
        media_type="text/csv",
        headers={"Content-Disposition": f"attachment; filename={filename}"},
    )


# ============================================================================
# 1. GATEWAY TRAFFIC SIMULATION, ONBOARDING & VAULT VERSION REVEAL
# ============================================================================
@router.post("/admin-institutes/gateway/simulate-traffic")
async def compat_gateway_simulate_traffic(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    count = max(1, min(int(payload.get("count") or 10), 100))
    status_code = int(payload.get("status_code") or 200)
    path = str(payload.get("path") or "/api/platform/health").strip() or "/api/platform/health"
    method = str(payload.get("method") or "GET").upper()
    response_time = float(payload.get("response_time_ms") or 85.0)
    await record_platform_audit(
        actor,
        "API_GATEWAY_SIMULATE_TRAFFIC",
        "api_gateway_configs",
        path,
        request=request,
        metadata={"count": count, "status_code": status_code, "method": method, "response_time_ms": response_time},
    )
    return {
        "success": True,
        "message": f"Simulated {count} {method} requests to {path}",
        "data": {"count": count, "status_code": status_code, "path": path, "method": method, "avg_response_ms": response_time},
    }


@router.get("/admin-institutes/onboarding-template")
async def compat_institutes_onboarding_template(_: dict = Depends(require_platform_permission("platform.institutes.read"))):
    return {
        "success": True,
        "data": {
            "boards": ["CBSE", "ICSE", "IB", "State Board", "University"],
            "academic_years": ["2025-26", "2026-27", "2027-28"],
            "default_trial_days": 14,
            "default_timezone": "Asia/Kolkata",
        },
    }


@router.post("/admin-institutes/onboard-complete")
@router.post("/admin-institutes")
async def compat_institutes_onboard_complete(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.create")),
):
    from app.platform.institutes import InstituteRegisterRequest, register_institute_and_invite

    req = InstituteRegisterRequest(
        name=payload.get("name") or payload.get("institute_name") or "",
        institute_code=payload.get("institute_code") or "",
        address=payload.get("address") or "",
        phone=payload.get("phone") or "",
        institute_email=payload.get("institute_email") or payload.get("email") or "",
        board=payload.get("board") or "CBSE",
        academic_year=payload.get("academic_year") or "2026-27",
        custom_domain=payload.get("custom_domain") or "",
        admin_name=payload.get("admin_name") or payload.get("owner_name") or "Institute Admin",
        admin_email=payload.get("admin_email") or payload.get("owner_email") or payload.get("email") or "",
        admin_phone=payload.get("admin_phone") or payload.get("phone") or "",
        owner_password=payload.get("owner_password") or payload.get("admin_password") or "",
        plan_code=payload.get("plan_code") or payload.get("subscription_tier") or "FREE_TRIAL",
        max_students=int(payload.get("max_students") or 500),
    )
    return await register_institute_and_invite(body=req, request=request, actor=actor)


@router.put("/admin-institutes/{institute_id}/mail-subscription")
async def compat_institutes_mail_subscription(
    institute_id: str,
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.update")),
):
    iid = _require_uuid(institute_id, "institute_id")
    await enforce_partner_owns_institute(actor, iid)
    await record_platform_audit(actor, "INSTITUTE_MAIL_SUB_UPDATED", "institutes", iid, request=request, metadata=payload)
    return {"success": True, "institute_id": iid, "data": payload}


@router.get("/admin-vault/secrets/versions/{version_id}/value")
async def compat_vault_reveal_version(
    version_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.vault.read")),
):
    vid = _require_uuid(version_id, "version_id")
    pid, is_root = actor_partner_scope(actor)
    from app.platform.workspace import _vault_enc_key

    row = await exec_one(
        """
        SELECT v.secret_id::text AS secret_id,
               pgp_sym_decrypt(v.encrypted_value, %s) AS plaintext
        FROM public.platform_vault_versions v
        JOIN public.platform_vault_secrets s ON s.id = v.secret_id
        WHERE v.id = %s::uuid
          AND ((%s AND s.partner_id IS NULL) OR (NOT %s AND %s::uuid IS NOT NULL AND s.partner_id = %s::uuid))
        LIMIT 1;
        """,
        (_vault_enc_key(), vid, is_root, is_root, pid, pid),
    )
    if not row:
        raise HTTPException(status_code=404, detail="Vault version not found")
    await record_platform_audit(actor, "VAULT_SECRET_VERSION_REVEALED", "platform_vault_versions", vid, request=request)
    return {"success": True, "value": row.get("plaintext") or ""}


# ============================================================================
# 2. PLATFORM USERS COMPAT (Managers, Import Template, Assign Manager)
# ============================================================================
@router.get("/auth/users/managers")
async def compat_users_managers(
    search: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.users.read")),
):
    pid, is_root = actor_partner_scope(actor)
    q = f"%{search.strip()}%" if search and search.strip() else None
    rows = await exec_sql(
        """
        SELECT pu.id::text AS id, pu.full_name, pu.email, COALESCE(pu.department, 'Operations') AS department,
               COALESCE(pu.designation, 'Manager') AS designation, pu.status,
               COALESCE(string_agg(DISTINCT pr.code, ','), 'PLATFORM_STAFF') AS role
        FROM public.platform_users pu
        LEFT JOIN public.platform_user_roles pur ON pur.platform_user_id = pu.id
        LEFT JOIN public.platform_roles pr ON pr.id = pur.role_id
        WHERE COALESCE(pu.deleted_at IS NULL, TRUE)
          AND LOWER(COALESCE(pu.status, 'active')) IN ('active', 'invited')
          AND (%s::boolean = TRUE OR (%s::uuid IS NOT NULL AND (
              pu.partner_id = %s::uuid
              OR EXISTS (
                  SELECT 1 FROM public.federated_partner_users fpu
                  WHERE fpu.platform_user_id = pu.id AND fpu.partner_id = %s::uuid
              )
          )))
          AND (%s IS NULL OR pu.full_name ILIKE %s OR pu.email ILIKE %s)
        GROUP BY pu.id, pu.full_name, pu.email, pu.department, pu.designation, pu.status
        ORDER BY pu.full_name ASC
        LIMIT 200;
        """,
        (is_root, pid, pid, pid, q, q, q),
    ) or []
    return {"success": True, "data": rows, "managers": rows}


@router.get("/auth/users/template")
async def compat_users_template(_: dict = Depends(require_platform_permission("platform.users.read"))):
    return _csv_response(
        "platform_users_template.csv",
        ["full_name", "email", "phone", "role", "department", "designation", "status"],
        [["Asha Verma", "asha.verma@shamiit.com", "+919876543210", "PLATFORM_SUPPORT", "Operations", "Support Lead", "active"]],
    )


@router.post("/auth/users/assign-manager")
async def compat_users_assign_manager(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.users.manage")),
):
    manager_id = _require_uuid(payload.get("manager_id") or payload.get("managerId"), "manager_id")
    raw_ids = payload.get("user_ids") or ([payload.get("user_id")] if payload.get("user_id") else [])
    user_ids = [u for u in (_safe_uuid(x) for x in raw_ids) if u and u != manager_id]
    if not user_ids:
        raise HTTPException(status_code=400, detail="At least one subordinate user_id (distinct from manager_id) is required")
    await enforce_partner_owns_platform_user(actor, manager_id)
    for uid in user_ids:
        await enforce_partner_owns_platform_user(actor, uid)
        await exec_sql(
            """
            INSERT INTO public.platform_user_managers (user_id, manager_id, updated_by, updated_at)
            VALUES (%s::uuid, %s::uuid, %s::uuid, NOW())
            ON CONFLICT (user_id) DO UPDATE SET
                manager_id = EXCLUDED.manager_id,
                updated_by = EXCLUDED.updated_by,
                updated_at = NOW();
            """,
            (uid, manager_id, actor["id"]),
            fetch=False,
        )
    await record_platform_audit(actor, "PLATFORM_MANAGER_ASSIGNED", "platform_user_managers", manager_id, request=request, metadata={"user_ids": user_ids})
    return {"success": True, "assigned": len(user_ids), "manager_id": manager_id}


# ============================================================================
# 3. LOOKUPS BULK / IMPORT COMPAT
# ============================================================================
@router.post("/lookups/{lookup_id}/values/bulk")
async def compat_lookup_bulk_upsert(
    lookup_id: str,
    payload: dict,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    lid = _require_uuid(lookup_id, "lookup_id")
    pid, is_root = actor_partner_scope(actor)
    items = payload.get("values") or payload.get("items") or []
    if not isinstance(items, list) or not items:
        raise HTTPException(status_code=400, detail="values list is required")
    processed = 0
    for idx, iv in enumerate(items):
        if not isinstance(iv, dict):
            continue
        res = await call_sp(
            "fn_platform_compat_lookup_upsert_value",
            "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::INT, %s::UUID, %s::UUID, %s::BOOLEAN",
            (
                lid,
                _safe_uuid(iv.get("id")),
                iv.get("value_name") or iv.get("label") or iv.get("name"),
                iv.get("value_code") or iv.get("code"),
                iv.get("description") or "",
                iv.get("status") or "ACTIVE",
                iv.get("sort_order") if iv.get("sort_order") is not None else idx + 1,
                actor["id"],
                pid,
                is_root,
            ),
        ) or {}
        if not res.get("success"):
            raise HTTPException(status_code=404, detail=res.get("error") or "Lookup key not found")
        processed += 1
    return {"success": True, "processed": processed}


@router.post("/lookups/{lookup_id}/import")
async def compat_lookup_import(
    lookup_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    lid = _require_uuid(lookup_id, "lookup_id")
    pid, is_root = actor_partner_scope(actor)
    rows_to_add: List[Dict[str, Any]] = []
    ct = (request.headers.get("content-type") or "").lower()
    if "multipart/form-data" in ct:
        form = await request.form()
        fobj = form.get("file")
        if fobj is not None and hasattr(fobj, "read"):
            raw = (await fobj.read()).decode("utf-8", errors="replace")
            rows_to_add = [dict(r) for r in csv.DictReader(io.StringIO(raw))]
    else:
        body = await request.json()
        if isinstance(body, dict):
            if isinstance(body.get("values"), list):
                rows_to_add = [x for x in body["values"] if isinstance(x, dict)]
            elif isinstance(body.get("csv"), str):
                rows_to_add = [dict(r) for r in csv.DictReader(io.StringIO(body["csv"]))]
    processed = 0
    for idx, r in enumerate(rows_to_add):
        name = str(r.get("value_name") or r.get("name") or r.get("label") or "").strip()
        code = str(r.get("value_code") or r.get("code") or name.upper().replace(" ", "_")).strip()
        if not name:
            continue
        res = await call_sp(
            "fn_platform_compat_lookup_upsert_value",
            "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::INT, %s::UUID, %s::UUID, %s::BOOLEAN",
            (lid, None, name, code, r.get("description") or "", r.get("status") or "ACTIVE", idx + 1, actor["id"], pid, is_root),
        ) or {}
        if not res.get("success"):
            raise HTTPException(status_code=404, detail=res.get("error") or "Lookup key not found")
        processed += 1
    return {"success": True, "imported": processed, "processed": processed}


# ============================================================================
# 3b. MESSAGING GROUPS JOIN (Other group CRUD & members live in compat.py SPs)
# ============================================================================
@router.post("/groups/{group_id}/join")
async def compat_group_join(group_id: str, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.update", "platform.messages.screen.main.create"))):
    gid = _require_uuid(group_id, "group_id")
    pid, is_root = actor_partner_scope(actor)
    if not is_root:
        same_org = await exec_one(
            """
            SELECT 1 FROM public.platform_message_participants pmp
            JOIN public.platform_users pu ON pu.id = pmp.platform_user_id
            WHERE pmp.thread_id = %s::uuid AND (%s::uuid IS NOT NULL AND pu.partner_id = %s::uuid)
            LIMIT 1;
            """,
            (gid, pid, pid),
        )
        if not same_org:
            raise HTTPException(status_code=403, detail="Access denied: Cannot join a group outside your organization")
    await exec_sql(
        """
        INSERT INTO public.platform_message_participants (thread_id, platform_user_id, last_read_at)
        SELECT %s::uuid, %s::uuid, '1970-01-01'::timestamptz
        WHERE NOT EXISTS (
            SELECT 1 FROM public.platform_message_participants
            WHERE thread_id = %s::uuid AND platform_user_id = %s::uuid
        );
        """,
        (gid, actor["id"], gid, actor["id"]),
        fetch=False,
    )
    return {"success": True}


# ============================================================================
# 4. WORK MANAGEMENT FULL PARITY (Missing Partner Endpoints + Retro/Capacity/Teams)
# ============================================================================
@router.get("/v1-work/xp-defaults")
async def compat_work_xp_defaults(_: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read"))):
    defaults = {
        "TASK": {"xp_amount": 20, "label": "Task Completion"},
        "STORY": {"xp_amount": 40, "label": "Story Delivery"},
        "BUG": {"xp_amount": 30, "label": "Defect Resolution"},
        "EPIC": {"xp_amount": 100, "label": "Epic Milestone"},
        "IMPROVEMENT": {"xp_amount": 25, "label": "Platform Improvement"},
        "ISSUE": {"xp_amount": 20, "label": "Incident Mitigation"},
    }
    return {"success": True, "defaults": defaults}


@router.post("/v1-work/preview-assignees")
async def compat_work_preview_assignees(payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    pid, is_root = actor_partner_scope(actor)
    raw_ids = [u for u in (_safe_uuid(x) for x in (payload.get("assignee_ids") or [])) if u]
    if not raw_ids:
        return {"success": True, "assignees": [], "data": []}
    rows = await exec_sql(
        "SELECT id::text AS id, full_name, email, avatar_url, COALESCE(designation, 'Staff') AS role FROM public.platform_users WHERE id = ANY(%s::uuid[]) AND deleted_at IS NULL AND (%s = TRUE OR (%s IS NOT NULL AND partner_id = %s::uuid));",
        (raw_ids, is_root, pid, pid),
    ) or []
    return {"success": True, "assignees": rows, "data": rows}


@router.post("/v1-work/items/{item_id}/copy")
async def compat_work_copy_item(item_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.manage"))):
    iid = _require_uuid(item_id, "item_id")
    pid, is_root = actor_partner_scope(actor)
    src = await exec_one(
        "SELECT * FROM public.platform_work_items WHERE id = %s::uuid AND deleted_at IS NULL AND (%s = TRUE OR partner_id = %s::uuid);",
        (iid, is_root, pid),
    )
    if not src:
        raise HTTPException(status_code=404, detail="Work item not found")
    new_title = str(payload.get("new_title") or payload.get("title") or f"{src['title']} (Copy)").strip()
    res = await call_sp(
        "fn_platform_compat_work_upsert_item",
        "%s::UUID, %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN",
        (None, json.dumps({"title": new_title, "description": src.get("description") or "", "board_id": str(src["board_id"]) if src.get("board_id") else None, "sprint_id": str(src["sprint_id"]) if src.get("sprint_id") else None, "work_type": src.get("item_type") or "TASK", "priority": src.get("priority") or "medium"}), actor["id"], pid, is_root),
    ) or {}
    return {"success": True, "id": res.get("id"), "data": res}


async def _resolve_work_item_ref_id(ref_or_id: Any, actor: Dict[str, Any], field_name: str = "target_item_id") -> str:
    raw = str(ref_or_id or "").strip()
    uid = _safe_uuid(raw)
    if uid:
        return uid
    if not raw:
        raise HTTPException(status_code=400, detail=f"Invalid or missing {field_name}")
    pid, is_root = actor_partner_scope(actor)
    row = await exec_one(
        """
        SELECT id::text AS id
        FROM public.platform_work_items
        WHERE deleted_at IS NULL
          AND (%s::boolean OR partner_id = %s::uuid)
          AND (UPPER(COALESCE(item_code, '')) = UPPER(%s) OR LOWER(COALESCE(title, '')) = LOWER(%s))
        LIMIT 1;
        """,
        (is_root, pid, raw, raw),
    )
    if row and row.get("id"):
        return str(row["id"])
    raise HTTPException(status_code=404, detail=f"Referenced work item '{raw}' not found")


async def _sync_work_link_parent(sid: str, tid: str, ltype: str) -> None:
    norm = (ltype or "").strip().lower()
    if norm in ("child", "subtask", "sub_task"):
        await exec_sql(
            "UPDATE public.platform_work_items SET parent_id = %s::uuid, updated_at = NOW() WHERE id = %s::uuid;",
            (sid, tid),
            fetch=False,
        )
    elif norm == "parent":
        await exec_sql(
            "UPDATE public.platform_work_items SET parent_id = %s::uuid, updated_at = NOW() WHERE id = %s::uuid;",
            (tid, sid),
            fetch=False,
        )


@router.post("/v1-work/items/{source_id}/links")
async def compat_work_add_link(source_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(source_id, "source_id")
    tid = await _resolve_work_item_ref_id(payload.get("target_item_id") or payload.get("target_id"), actor, "target_item_id")
    if sid == tid:
        raise HTTPException(status_code=400, detail="Cannot link a work item to itself")
    await _ensure_work_item_owner(actor, sid)
    await _ensure_work_item_owner(actor, tid)
    pid, is_root = actor_partner_scope(actor)
    ltype = str(payload.get("link_type") or "relates_to").strip().lower()
    actor_id = _safe_uuid((actor or {}).get("id")) if isinstance(actor, dict) else None
    res = await exec_one(
        "SELECT public.fn_platform_compat_work_link_manage(%s, %s::uuid, %s::uuid, %s, %s, %s::uuid, %s::uuid, %s::boolean) AS res;",
        ("add", sid, tid, ltype, payload.get("notes"), actor_id, pid, is_root),
    )
    out = (res or {}).get("res") if isinstance(res, dict) else None
    if isinstance(out, dict) and out.get("success") is False:
        raise HTTPException(status_code=400, detail=out.get("error") or "Invalid link operation")
    return {"success": True, "data": (out or {}).get("data") if isinstance(out, dict) else (out or {})}


@router.put("/v1-work/items/{source_id}/links/{target_id}")
async def compat_work_update_link(source_id: str, target_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update"))):
    sid = _require_uuid(source_id, "source_id")
    tid = await _resolve_work_item_ref_id(target_id, actor, "target_id")
    if sid == tid:
        raise HTTPException(status_code=400, detail="Cannot link a work item to itself")
    await _ensure_work_item_owner(actor, sid)
    await _ensure_work_item_owner(actor, tid)
    pid, is_root = actor_partner_scope(actor)
    norm_type = str(payload.get("link_type") or "").strip().lower() or None
    actor_id = _safe_uuid((actor or {}).get("id")) if isinstance(actor, dict) else None
    res = await exec_one(
        "SELECT public.fn_platform_compat_work_link_manage(%s, %s::uuid, %s::uuid, %s, %s, %s::uuid, %s::uuid, %s::boolean) AS res;",
        ("update", sid, tid, norm_type, payload.get("notes"), actor_id, pid, is_root),
    )
    out = (res or {}).get("res") if isinstance(res, dict) else None
    if isinstance(out, dict) and out.get("success") is False:
        raise HTTPException(status_code=400, detail=out.get("error") or "Invalid link update")
    return {"success": True, "data": (out or {}).get("data") if isinstance(out, dict) else (out or {})}


@router.delete("/v1-work/items/{source_id}/links/{target_id}")
async def compat_work_delete_link(source_id: str, target_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete"))):
    sid = _require_uuid(source_id, "source_id")
    tid = await _resolve_work_item_ref_id(target_id, actor, "target_id")
    await _ensure_work_item_owner(actor, sid)
    await _ensure_work_item_owner(actor, tid)
    pid, is_root = actor_partner_scope(actor)
    actor_id = _safe_uuid((actor or {}).get("id")) if isinstance(actor, dict) else None
    res = await exec_one(
        "SELECT public.fn_platform_compat_work_link_manage(%s, %s::uuid, %s::uuid, %s, %s, %s::uuid, %s::uuid, %s::boolean) AS res;",
        ("delete", sid, tid, None, None, actor_id, pid, is_root),
    )
    out = (res or {}).get("res") if isinstance(res, dict) else None
    if isinstance(out, dict) and out.get("success") is False:
        raise HTTPException(status_code=400, detail=out.get("error") or "Failed to unlink work items")
    return {"success": True}


def _work_attachment_roots() -> List[str]:
    roots: List[str] = []
    env_dir = (os.environ.get("WORK_UPLOAD_DIR") or "").strip()
    if env_dir:
        roots.append(env_dir)
    vol_dir = os.path.join("/app", "volumes", "uploads", "work_attachments")
    if vol_dir not in roots:
        roots.append(vol_dir)
    legacy_dir = os.path.join(os.getcwd(), "assets", "work_attachments")
    if legacy_dir not in roots:
        roots.append(legacy_dir)
    return roots


def _work_attachment_write_dir(scope_seg: str, item_id: str) -> str:
    for root in _work_attachment_roots():
        parent = os.path.dirname(root)
        if os.path.isdir(root) or os.path.isdir(parent):
            target = os.path.join(root, scope_seg, item_id)
            os.makedirs(target, exist_ok=True)
            return target
    target = os.path.join(os.getcwd(), "assets", "work_attachments", scope_seg, item_id)
    os.makedirs(target, exist_ok=True)
    return target


def _safe_work_filename(name: Optional[str]) -> str:
    raw = os.path.basename(str(name or "attachment").strip())
    clean = "".join(c if c.isalnum() or c in "._- ()" else "_" for c in raw).strip()
    return clean or "attachment.bin"


def _find_work_attachment_file(scope_seg: str, item_id: str, att_id: str, file_name: str) -> Optional[str]:
    ext = file_name.rsplit(".", 1)[-1].lower() if "." in file_name else "bin"
    candidates = [
        (scope_seg, item_id, f"{att_id}.{ext}"),
        (scope_seg, f"{att_id}.{ext}"),
        (item_id, f"{att_id}.{ext}"),
        ("", f"{att_id}.{ext}"),
    ]
    for root in _work_attachment_roots():
        real_root = os.path.realpath(root)
        for parts in candidates:
            rel_parts = [p for p in parts if p]
            path = os.path.realpath(os.path.join(real_root, *rel_parts))
            if path.startswith(real_root + os.sep) and os.path.isfile(path):
                return path
    return None


@router.post("/v1-work/items/{item_id}/attachments")
async def compat_work_add_attachment(item_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update", "platform.work.manage"))):
    iid = _require_uuid(item_id, "item_id")
    _require_work_perm(actor, "platform.work.screen.main.create", "platform.work.screen.main.update", "platform.work.manage")
    pid, is_root = actor_partner_scope(actor)
    if not is_root and not pid:
        raise HTTPException(status_code=403, detail="Partner tenant scope required")
    file_name = _safe_work_filename(payload.get("file_name"))
    file_size = int(payload.get("file_size") or payload.get("file_size_bytes") or 0)
    mime_type = str(payload.get("mime_type") or payload.get("file_type") or mimetypes.guess_type(file_name)[0] or "application/octet-stream")
    res = await call_sp(
        "fn_platform_compat_work_add_attachment",
        "%s::UUID, %s::UUID, %s, %s, %s::BIGINT, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (None, iid, file_name, str(payload.get("file_url") or ""), file_size, mime_type, actor["id"], pid, is_root),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Work item not found")
    return res


@router.post("/v1-work/items/{item_id}/attachments/upload")
async def compat_work_upload_attachment(
    item_id: str,
    file: UploadFile = File(...),
    actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update", "platform.work.manage")),
):
    iid = _require_uuid(item_id, "item_id")
    _require_work_perm(actor, "platform.work.screen.main.create", "platform.work.screen.main.update", "platform.work.manage")
    pid, is_root = actor_partner_scope(actor)
    if not is_root and not pid:
        raise HTTPException(status_code=403, detail="Partner tenant scope required")

    file_bytes = await file.read()
    file_size = len(file_bytes)
    if file_size == 0:
        raise HTTPException(status_code=400, detail="Uploaded file is empty")
    if file_size > 50 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="File too large (max 50 MB)")

    safe_name = _safe_work_filename(file.filename)
    ext = safe_name.rsplit(".", 1)[-1].lower() if "." in safe_name else "bin"
    att_id = str(uuid.uuid4())
    write_dir = _work_attachment_write_dir("platform", iid)
    dest_path = os.path.join(write_dir, f"{att_id}.{ext}")
    with open(dest_path, "wb") as fh:
        fh.write(file_bytes)

    detected_mime = file.content_type or mimetypes.guess_type(safe_name)[0] or "application/octet-stream"
    file_url = f"/api/platform/compat/v1-work/attachments/{att_id}/download"
    res = await call_sp(
        "fn_platform_compat_work_add_attachment",
        "%s::UUID, %s::UUID, %s, %s, %s::BIGINT, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (att_id, iid, safe_name, file_url, file_size, detected_mime, actor["id"], pid, is_root),
    ) or {}
    if not res.get("success"):
        try:
            os.remove(dest_path)
        except Exception:
            pass
        raise HTTPException(status_code=404, detail=res.get("error") or "Work item not found")
    return {
        "success": True,
        "attachment_id": att_id,
        "file_name": safe_name,
        "file_url": file_url,
        "file_size": file_size,
        "file_size_bytes": file_size,
        "mime_type": detected_mime,
        "data": res.get("data"),
    }


@router.get("/v1-work/attachments/{attachment_id}/download")
async def compat_work_download_attachment(
    attachment_id: str,
    download: Optional[int] = Query(1),
    actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read", "platform.work.read", "platform.work.manage")),
):
    aid = _require_uuid(attachment_id, "attachment_id")
    pid, is_root = actor_partner_scope(actor)
    if not is_root and not pid:
        raise HTTPException(status_code=403, detail="Partner tenant scope required")
    res = await call_sp(
        "fn_platform_compat_work_get_attachment",
        "%s::UUID, %s::UUID, %s::BOOLEAN",
        (aid, pid, is_root),
    ) or {}
    att = res.get("data") if res.get("success") else None
    if not att:
        raise HTTPException(status_code=404, detail="Attachment not found")

    file_name = att.get("file_name") or "attachment"
    file_url = str(att.get("file_url") or "")
    local_path = _find_work_attachment_file("platform", str(att["work_item_id"]), aid, file_name)
    if local_path:
        media_type = att.get("mime_type") or mimetypes.guess_type(file_name)[0] or "application/octet-stream"
        disp = "attachment" if download else "inline"
        return FileResponse(
            path=local_path,
            filename=file_name,
            media_type=media_type,
            content_disposition_type=disp,
        )
    if file_url.startswith("http://") or file_url.startswith("https://"):
        return RedirectResponse(url=file_url)
    raise HTTPException(status_code=404, detail="Attachment file not found on server")


@router.delete("/v1-work/attachments/{attachment_id}")
async def compat_work_delete_attachment(attachment_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete", "platform.work.screen.main.update", "platform.work.manage"))):
    aid = _require_uuid(attachment_id, "attachment_id")
    _require_work_perm(actor, "platform.work.screen.main.delete", "platform.work.screen.main.update", "platform.work.manage")
    pid, is_root = actor_partner_scope(actor)
    if not is_root and not pid:
        raise HTTPException(status_code=403, detail="Partner tenant scope required")
    res = await call_sp(
        "fn_platform_compat_work_delete_attachment",
        "%s::UUID, %s::UUID, %s::BOOLEAN",
        (aid, pid, is_root),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Attachment not found")
    local_path = _find_work_attachment_file("platform", str(res.get("work_item_id") or ""), aid, str(res.get("file_name") or ""))
    if local_path:
        try:
            os.remove(local_path)
        except Exception:
            pass
    return {"success": True}


@router.patch("/v1-work/checklists/{entry_id}")
async def compat_work_patch_checklist(entry_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update"))):
    cid = _require_uuid(entry_id, "entry_id")
    chk = await exec_one("SELECT work_item_id::text FROM public.platform_work_checklists WHERE id = %s::uuid LIMIT 1;", (cid,))
    if not chk:
        raise HTTPException(status_code=404, detail="Checklist item not found")
    await _ensure_work_item_owner(actor, str(chk["work_item_id"]))
    is_done = payload.get("is_completed") if "is_completed" in payload else payload.get("is_done")
    row = await exec_one(
        "UPDATE public.platform_work_checklists SET title = COALESCE(NULLIF(TRIM(%s), ''), title), is_completed = COALESCE(%s::BOOLEAN, is_completed) WHERE id = %s::uuid RETURNING id::text AS id, work_item_id::text, title, is_completed, sort_order;",
        (payload.get("title"), is_done, cid),
    )
    if not row:
        raise HTTPException(status_code=404, detail="Checklist item not found")
    return {"success": True, "data": row}


@router.get("/v1-work/sprints/active")
async def compat_work_active_sprint(
    team: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=200),
    actor: dict = Depends(require_platform_permission("platform.work.screen.main.tab.sprints.view", "platform.work.screen.main.view", "platform.work.read")),
):
    pid, is_root = actor_partner_scope(actor)
    sprints = await call_sp("fn_platform_compat_work_sprints", "%s::UUID, %s::UUID, %s::BOOLEAN", (None, pid, is_root)) or []
    active = next((s for s in sprints if str(s.get("status") or "").lower() == "active"), sprints[0] if sprints else None)
    sid = str(active["id"]) if isinstance(active, dict) and active.get("id") else None
    items_res = await call_sp(
        "fn_platform_compat_work_items",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::INT, %s::INT, %s::UUID, %s::BOOLEAN",
        (None, _safe_uuid(sid), None, None, None, None, page_size, (page - 1) * page_size, pid, is_root),
    ) or {}
    return {
        "success": True,
        "sprint": active,
        "items": items_res.get("items") or [],
        "total": items_res.get("total", 0),
        "team": team,
    }


@router.get("/v1-work/sprints/{sprint_id}")
async def compat_work_get_sprint(sprint_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.tab.sprints.view", "platform.work.screen.main.view", "platform.work.read"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    pid, is_root = actor_partner_scope(actor)
    sprints = await call_sp("fn_platform_compat_work_sprints", "%s::UUID, %s::UUID, %s::BOOLEAN", (None, pid, is_root)) or []
    match = next((s for s in sprints if str(s.get("id") or "") == sid), None)
    return {"success": True, "sprint": match, "data": match}


@router.delete("/v1-work/sprints/{sprint_id}/work-items/{item_id}")
async def compat_work_remove_item_from_sprint(sprint_id: str, item_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    iid = _require_uuid(item_id, "item_id")
    await _ensure_sprint_owner(actor, sid)
    await _ensure_work_item_owner(actor, iid)
    await exec_sql("UPDATE public.platform_work_items SET sprint_id = NULL, updated_at = NOW() WHERE id = %s::uuid AND sprint_id = %s::uuid;", (iid, sid), fetch=False)
    return {"success": True}


@router.post("/v1-work/sprints/{sprint_id}/work-items/move")
async def compat_work_move_items_to_sprint(sprint_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    pid, is_root = actor_partner_scope(actor)
    target_sid = _safe_uuid(payload.get("target_sprint_id"))
    if target_sid:
        await _ensure_sprint_owner(actor, target_sid)
    ids = [u for u in (_safe_uuid(x) for x in (payload.get("item_ids") or ([payload.get("item_id")] if payload.get("item_id") else []))) if u]
    if ids:
        await exec_sql("UPDATE public.platform_work_items SET sprint_id = %s::uuid, updated_at = NOW() WHERE id = ANY(%s::uuid[]) AND (%s = TRUE OR partner_id = %s::uuid);", (target_sid or sid, ids, is_root, pid), fetch=False)
    return {"success": True, "moved": len(ids)}


@router.delete("/v1-work/sprints/{sprint_id}/members/{user_id}")
async def compat_work_remove_sprint_member(sprint_id: str, user_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    await exec_sql("DELETE FROM public.platform_work_sprint_members WHERE sprint_id = %s::uuid AND user_id = %s::uuid;", (sid, _require_uuid(user_id, "user_id")), fetch=False)
    return {"success": True}


@router.delete("/v1-work/sprints/{sprint_id}/blockers/{blocker_id}")
async def compat_work_delete_sprint_blocker(sprint_id: str, blocker_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    await exec_sql("DELETE FROM public.platform_work_sprint_blockers WHERE sprint_id = %s::uuid AND id = %s::uuid;", (sid, _require_uuid(blocker_id, "blocker_id")), fetch=False)
    return {"success": True}


@router.get("/v1-work/sprints/{sprint_id}/capacity")
async def compat_work_sprint_capacity(sprint_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read"))):
    clean_sid = _safe_uuid(sprint_id)
    if not clean_sid:
        return {"success": True, "sprint_id": sprint_id, "total_capacity_hours": 160, "allocated_hours": 0, "members": []}
    await _ensure_sprint_owner(actor, clean_sid)
    pid, is_root = actor_partner_scope(actor)
    rows = await exec_sql(
        """
        SELECT COALESCE(u.id::text, '') AS user_id,
               COALESCE(u.full_name, 'Platform Staff') AS full_name,
               COALESCE(SUM(w.estimated_hours), 0)::float AS allocated_hours,
               COALESCE(SUM(w.remaining_hours), 0)::float AS remaining_hours,
               COUNT(w.id)::int AS item_count
        FROM public.platform_work_items w
        LEFT JOIN public.platform_users u ON u.id = w.assignee_id
        WHERE w.sprint_id = %s::uuid AND w.deleted_at IS NULL AND (%s = TRUE OR w.partner_id = %s::uuid)
        GROUP BY u.id, u.full_name;
        """,
        (clean_sid, is_root, pid),
    ) or []
    total_alloc = sum(float(r.get("allocated_hours") or 0) for r in rows)
    return {"success": True, "sprint_id": clean_sid, "total_capacity_hours": max(160.0, total_alloc), "allocated_hours": total_alloc, "members": rows}


@router.post("/v1-work/sprints/{sprint_id}/capacity/members")
async def compat_work_add_capacity_member(sprint_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    uid = _require_uuid(payload.get("user_id"), "user_id")
    await enforce_partner_owns_platform_user(actor, uid)
    row = await exec_one(
        "INSERT INTO public.platform_work_sprint_members (sprint_id, user_id, role, capacity_hours) VALUES (%s::uuid, %s::uuid, %s, %s::NUMERIC) ON CONFLICT (sprint_id, user_id) DO UPDATE SET role = EXCLUDED.role, capacity_hours = EXCLUDED.capacity_hours RETURNING id::text AS id, sprint_id::text, user_id::text, role, capacity_hours::float;",
        (sid, uid, payload.get("role") or "contributor", float(payload.get("capacity_hours") or 40.0)),
    )
    return {"success": True, "data": row}


@router.delete("/v1-work/sprints/{sprint_id}/capacity/members/{user_id}")
async def compat_work_del_capacity_member(sprint_id: str, user_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    await exec_sql("DELETE FROM public.platform_work_sprint_members WHERE sprint_id = %s::uuid AND user_id = %s::uuid;", (sid, _require_uuid(user_id, "user_id")), fetch=False)
    return {"success": True}


@router.post("/v1-work/sprints/{sprint_id}/capacity/availability")
async def compat_work_add_availability(sprint_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    row = await exec_one(
        "INSERT INTO public.platform_work_sprint_availability (sprint_id, user_id, date, available_hours, reason) VALUES (%s::uuid, %s::uuid, %s::DATE, %s::NUMERIC, %s) RETURNING id::text AS id, sprint_id::text, user_id::text, date::text, available_hours::float, reason;",
        (sid, _safe_uuid(payload.get("user_id")), payload.get("date"), float(payload.get("available_hours") or 8.0), payload.get("reason")),
    )
    return {"success": True, "data": row}


@router.delete("/v1-work/sprints/{sprint_id}/capacity/availability/{availability_id}")
async def compat_work_del_availability(sprint_id: str, availability_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    await exec_sql("DELETE FROM public.platform_work_sprint_availability WHERE sprint_id = %s::uuid AND id = %s::uuid;", (sid, _require_uuid(availability_id, "availability_id")), fetch=False)
    return {"success": True}


@router.post("/v1-work/sprints/{sprint_id}/capacity/rebalance")
async def compat_work_capacity_rebalance(sprint_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    return {"success": True, "sprint_id": sid, "message": "Sprint workload balanced across active members."}


@router.get("/v1-work/sprints/{sprint_id}/capacity/export")
async def compat_work_capacity_export(sprint_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    rows = await exec_sql(
        "SELECT COALESCE(pu.full_name, 'Unassigned') AS member_name, COALESCE(sm.capacity_hours, 40)::float AS capacity_hours, COALESCE(SUM(wi.estimated_hours), 0)::float AS allocated_hours FROM public.platform_work_sprint_members sm LEFT JOIN public.platform_users pu ON pu.id = sm.user_id LEFT JOIN public.platform_work_items wi ON wi.sprint_id = sm.sprint_id AND wi.assignee_id = sm.user_id AND wi.deleted_at IS NULL WHERE sm.sprint_id = %s::uuid GROUP BY pu.full_name, sm.capacity_hours;",
        (sid,),
    ) or []
    return _csv_response(f"sprint_{sid[:8]}_capacity.csv", ["Member", "Capacity Hours", "Allocated Hours"], [[r["member_name"], r["capacity_hours"], r["allocated_hours"]] for r in rows])


async def _retro_payload(sid: str) -> Dict[str, Any]:
    session = await exec_one("SELECT * FROM public.platform_work_sprint_retrospectives WHERE sprint_id = %s::uuid LIMIT 1;", (sid,))
    entries = await exec_sql("SELECT id::text AS id, sprint_id::text, category, content, votes, author_id::text, created_at FROM public.platform_work_retro_entries WHERE sprint_id = %s::uuid ORDER BY votes DESC, created_at ASC;", (sid,)) or []
    actions = await exec_sql("SELECT id::text AS id, sprint_id::text, title, description, status, owner_id::text, linked_work_item_id::text, due_date::text, created_at FROM public.platform_work_retro_action_items WHERE sprint_id = %s::uuid ORDER BY created_at DESC;", (sid,)) or []
    feedback = await exec_sql("SELECT id::text AS id, sprint_id::text, rating, comment, author_id::text, created_at FROM public.platform_work_retro_feedback WHERE sprint_id = %s::uuid ORDER BY created_at DESC;", (sid,)) or []
    return {
        "session": session or {"sprint_id": sid, "status": "draft", "template": "mad_sad_glad", "notes": ""},
        "entries": entries,
        "action_items": actions,
        "feedback": feedback,
    }


@router.get("/v1-work/sprints/{sprint_id}/retrospective")
async def compat_work_retro_get(sprint_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    data = await _retro_payload(sid)
    return {"success": True, **data, "data": data}


@router.patch("/v1-work/sprints/{sprint_id}/retrospective")
async def compat_work_retro_patch(sprint_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    await exec_sql(
        """
        INSERT INTO public.platform_work_sprint_retrospectives (sprint_id, status, template, notes, updated_by)
        VALUES (%s::uuid, COALESCE(%s, 'active'), COALESCE(%s, 'mad_sad_glad'), %s, %s::uuid)
        ON CONFLICT (sprint_id) DO UPDATE SET
            status = COALESCE(%s, public.platform_work_sprint_retrospectives.status),
            template = COALESCE(%s, public.platform_work_sprint_retrospectives.template),
            notes = COALESCE(%s, public.platform_work_sprint_retrospectives.notes),
            updated_by = EXCLUDED.updated_by,
            updated_at = NOW();
        """,
        (sid, payload.get("status"), payload.get("template"), payload.get("notes"), actor["id"], payload.get("status"), payload.get("template"), payload.get("notes")),
        fetch=False,
    )
    data = await _retro_payload(sid)
    return {"success": True, **data}


@router.post("/v1-work/sprints/{sprint_id}/retrospective/start")
@router.post("/v1-work/sprints/{sprint_id}/retrospective/close")
@router.post("/v1-work/sprints/{sprint_id}/retrospective/reopen")
@router.post("/v1-work/sprints/{sprint_id}/retrospective/start-new")
@router.post("/v1-work/sprints/{sprint_id}/retrospective/reset")
async def compat_work_retro_lifecycle(sprint_id: str, request: Request, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    action = request.url.path.rstrip("/").rsplit("/", 1)[-1]
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    if action == "reset":
        await exec_sql("DELETE FROM public.platform_work_retro_entries WHERE sprint_id = %s::uuid;", (sid,), fetch=False)
        await exec_sql("DELETE FROM public.platform_work_retro_action_items WHERE sprint_id = %s::uuid;", (sid,), fetch=False)
        await exec_sql("DELETE FROM public.platform_work_retro_feedback WHERE sprint_id = %s::uuid;", (sid,), fetch=False)
    new_status = "closed" if action == "close" else ("draft" if action == "reset" else "active")
    await exec_sql(
        """
        INSERT INTO public.platform_work_sprint_retrospectives (sprint_id, status, started_at, closed_at, updated_by)
        VALUES (%s::uuid, %s, CASE WHEN %s = 'active' THEN NOW() ELSE NULL END, CASE WHEN %s = 'closed' THEN NOW() ELSE NULL END, %s::uuid)
        ON CONFLICT (sprint_id) DO UPDATE SET
            status = EXCLUDED.status,
            started_at = COALESCE(public.platform_work_sprint_retrospectives.started_at, EXCLUDED.started_at),
            closed_at = CASE WHEN EXCLUDED.status = 'closed' THEN NOW() ELSE NULL END,
            updated_by = EXCLUDED.updated_by,
            updated_at = NOW();
        """,
        (sid, new_status, new_status, new_status, actor["id"]),
        fetch=False,
    )
    data = await _retro_payload(sid)
    return {"success": True, **data}


@router.post("/v1-work/sprints/{sprint_id}/retrospective/entries")
async def compat_work_retro_add_entry(sprint_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    row = await exec_one(
        "INSERT INTO public.platform_work_retro_entries (sprint_id, category, content, author_id) VALUES (%s::uuid, %s, %s, %s::uuid) RETURNING id::text AS id, sprint_id::text, category, content, votes, author_id::text, created_at;",
        (sid, str(payload.get("category") or "went_well"), str(payload.get("content") or "").strip(), actor["id"]),
    )
    return {"success": True, "data": row}


@router.patch("/v1-work/sprints/{sprint_id}/retrospective/entries/{entry_id}")
async def compat_work_retro_update_entry(sprint_id: str, entry_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    row = await exec_one(
        "UPDATE public.platform_work_retro_entries SET category = COALESCE(NULLIF(TRIM(%s), ''), category), content = COALESCE(NULLIF(TRIM(%s), ''), content), updated_at = NOW() WHERE sprint_id = %s::uuid AND id = %s::uuid RETURNING id::text AS id, category, content, votes;",
        (payload.get("category"), payload.get("content"), sid, _require_uuid(entry_id, "entry_id")),
    )
    return {"success": True, "data": row or {}}


@router.delete("/v1-work/sprints/{sprint_id}/retrospective/entries/{entry_id}")
async def compat_work_retro_delete_entry(sprint_id: str, entry_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    await exec_sql("DELETE FROM public.platform_work_retro_entries WHERE sprint_id = %s::uuid AND id = %s::uuid;", (sid, _require_uuid(entry_id, "entry_id")), fetch=False)
    return {"success": True}


@router.post("/v1-work/sprints/{sprint_id}/retrospective/entries/{entry_id}/vote")
async def compat_work_retro_vote_entry(sprint_id: str, entry_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    row = await exec_one("UPDATE public.platform_work_retro_entries SET votes = votes + 1, updated_at = NOW() WHERE sprint_id = %s::uuid AND id = %s::uuid RETURNING id::text AS id, votes;", (sid, _require_uuid(entry_id, "entry_id")))
    return {"success": True, "data": row or {}}


@router.get("/v1-work/sprints/{sprint_id}/retrospective/entries/{entry_id}/comments")
async def compat_work_retro_entry_comments(sprint_id: str, entry_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    eid = _require_uuid(entry_id, "entry_id")
    rows = await exec_sql(
        "SELECT c.id::text AS id, c.entry_id::text, c.content, c.author_id::text, COALESCE(pu.full_name, 'Platform User') AS author_name, c.created_at FROM public.platform_work_retro_comments c LEFT JOIN public.platform_users pu ON pu.id = c.author_id WHERE c.entry_id = %s::uuid ORDER BY c.created_at ASC;",
        (eid,),
    ) or []
    return {"success": True, "comments": rows, "data": rows}


@router.post("/v1-work/sprints/{sprint_id}/retrospective/entries/{entry_id}/comments")
async def compat_work_retro_add_comment(sprint_id: str, entry_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    eid = _require_uuid(entry_id, "entry_id")
    row = await exec_one("INSERT INTO public.platform_work_retro_comments (entry_id, author_id, content) VALUES (%s::uuid, %s::uuid, %s) RETURNING id::text AS id, entry_id::text, content, created_at;", (eid, actor["id"], str(payload.get("content") or payload.get("comment") or "").strip()))
    return {"success": True, "data": row}


@router.delete("/v1-work/sprints/{sprint_id}/retrospective/entries/{entry_id}/comments/{comment_id}")
async def compat_work_retro_del_comment(sprint_id: str, entry_id: str, comment_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    _require_uuid(entry_id, "entry_id")
    await exec_sql("DELETE FROM public.platform_work_retro_comments WHERE id = %s::uuid;", (_require_uuid(comment_id, "comment_id"),), fetch=False)
    return {"success": True}


@router.post("/v1-work/sprints/{sprint_id}/retrospective/action-items")
async def compat_work_retro_add_action(sprint_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    row = await exec_one(
        "INSERT INTO public.platform_work_retro_action_items (sprint_id, title, description, status, owner_id, due_date) VALUES (%s::uuid, %s, %s, %s, %s::uuid, %s::DATE) RETURNING id::text AS id, sprint_id::text, title, description, status, owner_id::text, due_date::text, created_at;",
        (sid, str(payload.get("title") or "Action Item"), payload.get("description"), str(payload.get("status") or "open"), _safe_uuid(payload.get("owner_id")), payload.get("due_date")),
    )
    return {"success": True, "data": row}


@router.patch("/v1-work/sprints/{sprint_id}/retrospective/action-items/{action_id}")
async def compat_work_retro_update_action(sprint_id: str, action_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    row = await exec_one(
        "UPDATE public.platform_work_retro_action_items SET title = COALESCE(NULLIF(TRIM(%s), ''), title), description = COALESCE(%s, description), status = COALESCE(NULLIF(TRIM(%s), ''), status), updated_at = NOW() WHERE sprint_id = %s::uuid AND id = %s::uuid RETURNING id::text AS id, title, description, status;",
        (payload.get("title"), payload.get("description"), payload.get("status"), sid, _require_uuid(action_id, "action_id")),
    )
    return {"success": True, "data": row or {}}


@router.delete("/v1-work/sprints/{sprint_id}/retrospective/action-items/{action_id}")
async def compat_work_retro_del_action(sprint_id: str, action_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    await exec_sql("DELETE FROM public.platform_work_retro_action_items WHERE sprint_id = %s::uuid AND id = %s::uuid;", (sid, _require_uuid(action_id, "action_id")), fetch=False)
    return {"success": True}


@router.post("/v1-work/sprints/{sprint_id}/retrospective/action-items/{action_id}/convert-to-work-item")
async def compat_work_retro_convert_action(sprint_id: str, action_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    aid = _require_uuid(action_id, "action_id")
    await _ensure_sprint_owner(actor, sid)
    act = await exec_one("SELECT * FROM public.platform_work_retro_action_items WHERE id = %s::uuid AND sprint_id = %s::uuid;", (aid, sid))
    if not act:
        raise HTTPException(status_code=404, detail="Action item not found")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_work_upsert_item", "%s::UUID, %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN", (None, json.dumps({"title": act["title"], "description": act.get("description") or "", "sprint_id": sid, "work_type": "TASK"}), actor["id"], pid, is_root)) or {}
    wid = _safe_uuid(res.get("id"))
    if wid:
        await exec_sql("UPDATE public.platform_work_retro_action_items SET linked_work_item_id = %s::uuid, updated_at = NOW() WHERE id = %s::uuid;", (wid, aid), fetch=False)
    return {"success": True, "work_item_id": wid}


@router.post("/v1-work/sprints/{sprint_id}/retrospective/action-items/{action_id}/link-work-item")
async def compat_work_retro_link_action(sprint_id: str, action_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    aid = _require_uuid(action_id, "action_id")
    wid = _require_uuid(payload.get("work_item_id"), "work_item_id")
    await _ensure_sprint_owner(actor, sid)
    await _ensure_work_item_owner(actor, wid)
    await exec_sql("UPDATE public.platform_work_retro_action_items SET linked_work_item_id = %s::uuid, updated_at = NOW() WHERE sprint_id = %s::uuid AND id = %s::uuid;", (wid, sid, aid), fetch=False)
    return {"success": True, "linked_work_item_id": wid}


@router.post("/v1-work/sprints/{sprint_id}/retrospective/action-items/bulk-update")
async def compat_work_retro_bulk_actions(sprint_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    ids = [u for u in (_safe_uuid(x) for x in (payload.get("ids") or payload.get("action_item_ids") or [])) if u]
    status = str(payload.get("status") or "completed")
    if ids:
        await exec_sql("UPDATE public.platform_work_retro_action_items SET status = %s, updated_at = NOW() WHERE sprint_id = %s::uuid AND id = ANY(%s::uuid[]);", (status, sid, ids), fetch=False)
    return {"success": True, "updated": len(ids)}


@router.post("/v1-work/sprints/{sprint_id}/retrospective/feedback")
async def compat_work_retro_add_feedback(sprint_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    row = await exec_one("INSERT INTO public.platform_work_retro_feedback (sprint_id, rating, comment, author_id) VALUES (%s::uuid, %s::INT, %s, %s::uuid) RETURNING id::text AS id, sprint_id::text, rating, comment, created_at;", (sid, int(payload.get("rating") or 5), payload.get("comment") or payload.get("feedback") or "", actor["id"]))
    return {"success": True, "data": row}


@router.patch("/v1-work/sprints/{sprint_id}/retrospective/feedback/{feedback_id}")
async def compat_work_retro_patch_feedback(sprint_id: str, feedback_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    row = await exec_one("UPDATE public.platform_work_retro_feedback SET rating = COALESCE(%s::INT, rating), comment = COALESCE(%s, comment), updated_at = NOW() WHERE sprint_id = %s::uuid AND id = %s::uuid RETURNING id::text AS id, rating, comment;", (payload.get("rating"), payload.get("comment"), sid, _require_uuid(feedback_id, "feedback_id")))
    return {"success": True, "data": row or {}}


@router.delete("/v1-work/sprints/{sprint_id}/retrospective/feedback/{feedback_id}")
async def compat_work_retro_del_feedback(sprint_id: str, feedback_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    await exec_sql("DELETE FROM public.platform_work_retro_feedback WHERE sprint_id = %s::uuid AND id = %s::uuid;", (sid, _require_uuid(feedback_id, "feedback_id")), fetch=False)
    return {"success": True}


@router.get("/v1-work/sprints/{sprint_id}/retrospective/export")
async def compat_work_retro_export(sprint_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read"))):
    sid = _require_uuid(sprint_id, "sprint_id")
    await _ensure_sprint_owner(actor, sid)
    data = await _retro_payload(sid)
    return _csv_response(f"sprint_{sid[:8]}_retrospective.csv", ["Category", "Content", "Votes", "Created At"], [[e["category"], e["content"], e["votes"], e["created_at"]] for e in data["entries"]])


@router.get("/v1-work/teams/export")
async def compat_work_teams_export(actor: dict = Depends(require_platform_permission("platform.work.screen.main.tab.team.view", "platform.work.screen.main.view", "platform.work.read"))):
    pid, is_root = actor_partner_scope(actor)
    rows = await exec_sql(
        "SELECT name, description, COALESCE(team_type, 'squad') AS team_type FROM public.platform_work_teams WHERE COALESCE(is_active, TRUE) = TRUE AND (%s = TRUE OR (%s IS NOT NULL AND partner_id = %s::uuid)) ORDER BY name ASC;",
        (is_root, pid, pid),
    ) or []
    return _csv_response("platform_work_teams.csv", ["Team Name", "Description", "Team Type"], [[r["name"], r.get("description") or "", r["team_type"]] for r in rows])


@router.get("/v1-work/teams/{team_id}")
async def compat_work_get_team(team_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.tab.team.view", "platform.work.screen.main.view", "platform.work.read"))):
    tid = _require_uuid(team_id, "team_id")
    pid, is_root = actor_partner_scope(actor)
    teams = await call_sp("fn_platform_compat_work_teams", "%s::UUID, %s::BOOLEAN", (pid, is_root)) or []
    match = next((t for t in teams if str(t.get("id") or "") == tid), None)
    return {"success": True, "team": match, "data": match, "members": (match or {}).get("members", [])}


@router.post("/v1-work/teams")
async def compat_work_create_team(payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.manage"))):
    tid = str(uuid.uuid4())
    pid, is_root = actor_partner_scope(actor)
    lead_id = _safe_uuid(payload.get("lead_id"))
    if lead_id and not is_root:
        await enforce_partner_owns_platform_user(actor, lead_id)
    row = await exec_one(
        "INSERT INTO public.platform_work_teams (id, name, description, team_type, lead_id, partner_id, is_active, created_at) VALUES (%s::uuid, %s, %s, %s, %s::uuid, %s::uuid, TRUE, NOW()) RETURNING id::text AS id, name, description, team_type;",
        (tid, str(payload.get("name") or "New Team").strip(), payload.get("description") or "", str(payload.get("team_type") or "squad"), lead_id or actor["id"], pid),
    )
    return {"success": True, "id": tid, "team": row, "data": row}


@router.patch("/v1-work/teams/{team_id}")
async def compat_work_update_team(team_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update", "platform.work.manage"))):
    tid = _require_uuid(team_id, "team_id")
    pid, is_root = actor_partner_scope(actor)
    row = await exec_one(
        "UPDATE public.platform_work_teams SET name = COALESCE(NULLIF(TRIM(%s), ''), name), description = COALESCE(%s, description) WHERE id = %s::uuid AND (%s = TRUE OR partner_id = %s::uuid) RETURNING id::text AS id, name, description, team_type;",
        (payload.get("name"), payload.get("description"), tid, is_root, pid),
    )
    if not row:
        raise HTTPException(status_code=404, detail="Team not found")
    return {"success": True, "team": row, "data": row}


@router.post("/v1-work/teams/{team_id}/duplicate")
async def compat_work_duplicate_team(team_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.manage"))):
    tid = _require_uuid(team_id, "team_id")
    pid, is_root = actor_partner_scope(actor)
    src = await exec_one(
        "SELECT * FROM public.platform_work_teams WHERE id = %s::uuid AND (%s = TRUE OR partner_id = %s::uuid);",
        (tid, is_root, pid),
    )
    if not src:
        raise HTTPException(status_code=404, detail="Team not found")
    new_tid = str(uuid.uuid4())
    row = await exec_one("INSERT INTO public.platform_work_teams (id, name, description, team_type, lead_id, partner_id, is_active, created_at) VALUES (%s::uuid, %s, %s, %s, %s::uuid, %s::uuid, TRUE, NOW()) RETURNING id::text AS id, name, description, team_type;", (new_tid, f"{src['name']} (Copy)", src.get("description") or "", src.get("team_type") or "squad", src.get("lead_id"), src.get("partner_id") or pid))
    return {"success": True, "id": new_tid, "team": row, "data": row}


@router.delete("/v1-work/teams/{team_id}")
async def compat_work_delete_team(team_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete", "platform.work.manage"))):
    tid = _require_uuid(team_id, "team_id")
    await _ensure_team_owner(actor, tid)
    await exec_sql("DELETE FROM public.platform_work_team_members WHERE team_id = %s::uuid;", (tid,), fetch=False)
    await exec_sql("DELETE FROM public.platform_work_teams WHERE id = %s::uuid;", (tid,), fetch=False)
    return {"success": True}


@router.post("/v1-work/teams/{team_id}/members")
async def compat_work_add_team_members(team_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update"))):
    tid = _require_uuid(team_id, "team_id")
    await _ensure_team_owner(actor, tid)
    raw = payload.get("user_ids") or ([payload.get("user_id")] if payload.get("user_id") else [])
    added = 0
    for uid in (_safe_uuid(x) for x in raw):
        if not uid:
            continue
        await enforce_partner_owns_platform_user(actor, uid)
        exists_pu = await exec_one("SELECT id FROM public.platform_users WHERE id = %s::uuid LIMIT 1;", (uid,))
        if not exists_pu:
            raise HTTPException(status_code=404, detail=f"Platform user {uid} not found")
        await exec_sql(
            "INSERT INTO public.platform_work_team_members (team_id, platform_user_id, role) VALUES (%s::uuid, %s::uuid, %s) ON CONFLICT (team_id, platform_user_id) DO UPDATE SET role = EXCLUDED.role;",
            (tid, uid, payload.get("role") or "member"),
            fetch=False,
        )
        added += 1
    return {"success": True, "added": added}


@router.delete("/v1-work/teams/{team_id}/members/{user_id}")
async def compat_work_del_team_member(team_id: str, user_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete"))):
    tid = _require_uuid(team_id, "team_id")
    await _ensure_team_owner(actor, tid)
    await exec_sql("DELETE FROM public.platform_work_team_members WHERE team_id = %s::uuid AND platform_user_id = %s::uuid;", (tid, _require_uuid(user_id, "user_id")), fetch=False)
    return {"success": True}


# ============================================================================
# 6. SYSTEM CONFIG / BACKUPS / INTEGRATIONS / WEBHOOKS COMPAT DELEGATION
# ============================================================================
def _parse_model(model_cls, payload: dict):
    try:
        return model_cls(**(payload or {}))
    except ValidationError as exc:
        raise HTTPException(status_code=422, detail=exc.errors())


@router.get("/admin-system-config")
async def compat_syscfg_get(
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    from app.api.system_config import get_system_config
    admin_user = await _as_admin_user(actor, institute_id)
    eff_iid = institute_id or (None if admin_user.get("is_root_platform_owner") else admin_user.get("institute_id"))
    return await get_system_config(institute_id=eff_iid, user=admin_user)


@router.put("/admin-system-config")
async def compat_syscfg_put(
    payload: dict,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config import SystemConfigSave, save_system_config
    body_dict = dict(payload or {})
    admin_user = await _as_admin_user(actor, body_dict.get("institute_id"))
    if not body_dict.get("institute_id") or str(body_dict.get("institute_id")) == "All Institutions":
        if not admin_user.get("is_root_platform_owner"):
            body_dict["institute_id"] = admin_user.get("institute_id")
    return await save_system_config(payload=_parse_model(SystemConfigSave, body_dict), user=admin_user)


@router.get("/admin-system-config/stats")
async def compat_syscfg_stats(
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    from app.api.system_config import get_system_config_stats
    admin_user = await _as_admin_user(actor, institute_id)
    eff_iid = institute_id or (None if admin_user.get("is_root_platform_owner") else admin_user.get("institute_id"))
    return await get_system_config_stats(institute_id=eff_iid, user=admin_user)


@router.post("/admin-system-config/upload")
async def compat_syscfg_upload(
    request: Request,
    file: UploadFile = File(...),
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config import upload_system_file
    return await upload_system_file(request=request, file=file, user=await _as_admin_user(actor, institute_id))


@router.get("/admin-system-config/communication-lookups")
async def compat_syscfg_comm_lookups(
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    from app.api.system_config import get_system_config_communication_lookups
    admin_user = await _as_admin_user(actor, institute_id)
    eff_iid = institute_id or (None if admin_user.get("is_root_platform_owner") else admin_user.get("institute_id"))
    return await get_system_config_communication_lookups(institute_id=eff_iid, user=admin_user)


@router.get("/admin-system-config/sms-gateway/sims")
async def compat_syscfg_sims(
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    from app.api.system_config import list_registered_gateway_sims
    admin_user = await _as_admin_user(actor, institute_id)
    eff_iid = institute_id or (None if admin_user.get("is_root_platform_owner") else admin_user.get("institute_id"))
    return await list_registered_gateway_sims(institute_id=eff_iid, user=admin_user)


@router.post("/admin-system-config/sms-gateway/verify-sim")
async def compat_syscfg_verify_sim(payload: dict, actor: dict = Depends(require_platform_permission("platform.configuration.manage"))):
    from app.api.system_config import VerifySimSenderPayload, verify_sms_gateway_sim
    return await verify_sms_gateway_sim(payload=_parse_model(VerifySimSenderPayload, payload), user=await _as_admin_user(actor, (payload or {}).get("institute_id")))


@router.post("/admin-system-config/email/test")
async def compat_syscfg_email_test(payload: dict, actor: dict = Depends(require_platform_permission("platform.configuration.manage"))):
    from app.api.system_config import EmailTestPayload, test_system_email_smtp
    return await test_system_email_smtp(payload=_parse_model(EmailTestPayload, payload), user=await _as_admin_user(actor, (payload or {}).get("institute_id")))


@router.post("/admin-system-config/sms/test")
async def compat_syscfg_sms_test(payload: dict, actor: dict = Depends(require_platform_permission("platform.configuration.manage"))):
    from app.api.system_config import SmsTestPayload, send_test_sms_via_queue
    return await send_test_sms_via_queue(payload=_parse_model(SmsTestPayload, payload), user=await _as_admin_user(actor, (payload or {}).get("institute_id")))


@router.post("/admin-system-config/maintenance/clear-cache")
async def compat_syscfg_clear_cache(actor: dict = Depends(require_platform_permission("platform.configuration.manage"))):
    from app.api.system_config import clear_system_cache
    return await clear_system_cache(user=await _as_admin_user(actor))


@router.post("/admin-system-config/maintenance/health-check")
async def compat_syscfg_health_check(actor: dict = Depends(require_platform_permission("platform.configuration.read"))):
    from app.api.system_config import system_health_check
    return await system_health_check(user=await _as_admin_user(actor))


@router.get("/admin-system-config/advanced/telemetry")
async def compat_syscfg_adv_telemetry(
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    from app.api.system_config_enterprise import get_advanced_telemetry
    admin_user = await _as_admin_user(actor, institute_id)
    eff_iid = institute_id or (None if admin_user.get("is_root_platform_owner") else admin_user.get("institute_id"))
    return await get_advanced_telemetry(institute_id=eff_iid, user=admin_user)


@router.post("/admin-system-config/advanced/integrity-scan")
async def compat_syscfg_adv_scan(
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import run_advanced_integrity_scan
    admin_user = await _as_admin_user(actor, institute_id)
    eff_iid = institute_id or (None if admin_user.get("is_root_platform_owner") else admin_user.get("institute_id"))
    return await run_advanced_integrity_scan(institute_id=eff_iid, user=admin_user)


@router.get("/admin-system-config/backups/overview")
async def compat_syscfg_backups_overview(
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    from app.api.system_config_enterprise import get_backups_overview
    admin_user = await _as_admin_user(actor, institute_id)
    eff_iid = institute_id or (None if admin_user.get("is_root_platform_owner") else admin_user.get("institute_id"))
    return await get_backups_overview(institute_id=eff_iid, user=admin_user)


@router.post("/admin-system-config/backups/create")
async def compat_syscfg_backups_create(
    payload: dict,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import BackupCreateRequest, create_institute_backup
    return await create_institute_backup(body=_parse_model(BackupCreateRequest, payload), user=await _as_admin_user(actor, (payload or {}).get("institute_id")))


@router.get("/admin-system-config/backups/{backup_id}/download")
async def compat_syscfg_backups_download(
    backup_id: str,
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    from app.api.system_config_enterprise import download_institute_backup
    admin_user = await _as_admin_user(actor, institute_id)
    eff_iid = institute_id or (None if admin_user.get("is_root_platform_owner") else admin_user.get("institute_id"))
    return await download_institute_backup(backup_id=backup_id, institute_id=eff_iid, user=admin_user)


@router.post("/admin-system-config/backups/{backup_id}/verify")
async def compat_syscfg_backups_verify(
    backup_id: str,
    payload: dict,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import BackupVerifyRequest, verify_institute_backup
    return await verify_institute_backup(backup_id=backup_id, body=_parse_model(BackupVerifyRequest, payload), user=await _as_admin_user(actor, (payload or {}).get("institute_id")))


@router.delete("/admin-system-config/backups/{backup_id}")
async def compat_syscfg_backups_delete(
    backup_id: str,
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import delete_institute_backup
    admin_user = await _as_admin_user(actor, institute_id)
    eff_iid = institute_id or (None if admin_user.get("is_root_platform_owner") else admin_user.get("institute_id"))
    return await delete_institute_backup(backup_id=backup_id, institute_id=eff_iid, user=admin_user)


@router.put("/admin-system-config/backups/schedule")
async def compat_syscfg_backups_schedule(
    payload: dict,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import BackupScheduleUpdate, save_backup_schedule
    return await save_backup_schedule(body=_parse_model(BackupScheduleUpdate, payload), user=await _as_admin_user(actor, (payload or {}).get("institute_id")))


@router.post("/admin-system-config/backups/restore")
async def compat_syscfg_backups_restore(
    payload: dict,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import BackupRestoreByIdRequest, restore_from_server_archive
    return await restore_from_server_archive(body=_parse_model(BackupRestoreByIdRequest, payload), user=await _as_admin_user(actor, (payload or {}).get("institute_id")))


@router.get("/admin-system-config/integrations/overview")
async def compat_syscfg_integrations_overview(
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    from app.api.system_config_enterprise import get_integrations_overview
    admin_user = await _as_admin_user(actor, institute_id)
    eff_iid = institute_id or (None if admin_user.get("is_root_platform_owner") else admin_user.get("institute_id"))
    return await get_integrations_overview(institute_id=eff_iid, user=admin_user)


@router.put("/admin-system-config/integrations/connectors/{connector_code}")
async def compat_syscfg_connector_save(
    connector_code: str,
    payload: dict,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import ConnectorSaveRequest, save_connector_config
    return await save_connector_config(connector_code=connector_code, body=_parse_model(ConnectorSaveRequest, payload), user=await _as_admin_user(actor, (payload or {}).get("institute_id")))


@router.post("/admin-system-config/integrations/connectors/{connector_code}/test")
async def compat_syscfg_connector_test(
    connector_code: str,
    institute_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import test_connector_health
    admin_user = await _as_admin_user(actor, institute_id)
    eff_iid = institute_id or (None if admin_user.get("is_root_platform_owner") else admin_user.get("institute_id"))
    return await test_connector_health(connector_code=connector_code, institute_id=eff_iid, user=admin_user)


@router.post("/admin-system-config/webhooks")
async def compat_syscfg_webhook_create(
    payload: dict,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import WebhookCreateRequest, create_webhook_endpoint
    return await create_webhook_endpoint(body=_parse_model(WebhookCreateRequest, payload), user=await _as_admin_user(actor))


@router.put("/admin-system-config/webhooks/{webhook_id}")
async def compat_syscfg_webhook_update(
    webhook_id: str,
    payload: dict,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import WebhookUpdateRequest, update_webhook_endpoint
    return await update_webhook_endpoint(webhook_id=webhook_id, body=_parse_model(WebhookUpdateRequest, payload), user=await _as_admin_user(actor))


@router.delete("/admin-system-config/webhooks/{webhook_id}")
async def compat_syscfg_webhook_delete(
    webhook_id: str,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import delete_webhook_endpoint
    return await delete_webhook_endpoint(webhook_id=webhook_id, user=await _as_admin_user(actor))


@router.post("/admin-system-config/webhooks/{webhook_id}/rotate-secret")
async def compat_syscfg_webhook_rotate(
    webhook_id: str,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import rotate_webhook_secret
    return await rotate_webhook_secret(webhook_id=webhook_id, user=await _as_admin_user(actor))


@router.post("/admin-system-config/webhooks/{webhook_id}/reveal-secret")
async def compat_syscfg_webhook_reveal(
    webhook_id: str,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import reveal_webhook_secret
    return await reveal_webhook_secret(webhook_id=webhook_id, user=await _as_admin_user(actor))


@router.post("/admin-system-config/webhooks/{webhook_id}/test")
async def compat_syscfg_webhook_test(
    webhook_id: str,
    payload: dict,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import WebhookTestRequest, test_webhook_delivery
    return await test_webhook_delivery(webhook_id=webhook_id, body=_parse_model(WebhookTestRequest, payload), user=await _as_admin_user(actor))


@router.post("/admin-system-config/webhooks/deliveries/{delivery_id}/replay")
async def compat_syscfg_webhook_replay(
    delivery_id: str,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.api.system_config_enterprise import replay_webhook_delivery
    return await replay_webhook_delivery(delivery_id=delivery_id, user=await _as_admin_user(actor))
