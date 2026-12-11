"""
Platform Modules Management Endpoints
=====================================
Migrated cleanly from Institute Admin to Platform Users.
Backed exclusively by PostgreSQL stored procedures & Platform RBAC.
"""

from __future__ import annotations

import json
from typing import Any, Dict, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request

from app.core.platform_security import (
    enforce_platform_institute_scope,
    record_platform_audit,
    require_platform_permission,
)
from app.services.db_pool import call_sp

router = APIRouter(prefix="/modules", tags=["Platform Modules Management"])


@router.get("/institutes")
async def list_module_institutes(
    sort_by: str = Query("name"),
    sort_dir: str = Query("ASC"),
    actor: dict = Depends(require_platform_permission("platform.modules.read")),
):
    sd = "DESC" if (sort_dir or "ASC").upper() == "DESC" else "ASC"
    institutes = await call_sp("fn_platform_modules_institutes_list", "%s::UUID, %s, %s", (actor["id"], sort_by or "name", sd)) or []
    return {"success": True, "data": {"institutes": institutes}}


@router.put("/institutes/{institute_id}/toggles")
async def update_institute_module_toggles(
    institute_id: str,
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.modules.manage")),
):
    enforce_platform_institute_scope(actor, institute_id)
    toggles = payload.get("module_toggles")
    if not isinstance(toggles, dict):
        raise HTTPException(status_code=400, detail="module_toggles object is required")
    res = await call_sp(
        "fn_platform_institute_update_modules",
        "%s::UUID, %s::JSONB, %s::UUID",
        (institute_id, json.dumps(toggles), actor["id"]),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Institute not found")
    await record_platform_audit(
        actor,
        "INSTITUTE_MODULES_UPDATED",
        "institutes",
        institute_id,
        target_institute_id=institute_id,
        request=request,
        metadata={"enabled_count": sum(1 for v in toggles.values() if v is True)},
    )
    return {"success": True, "data": res}


@router.get("/catalog")
async def list_modules_catalog(
    sort_by: str = Query("name"),
    sort_dir: str = Query("ASC"),
    _: dict = Depends(require_platform_permission("platform.modules.read")),
):
    sd = "DESC" if (sort_dir or "ASC").upper() == "DESC" else "ASC"
    items = await call_sp("fn_platform_modules_catalog_list", "%s, %s", (sort_by or "name", sd)) or []
    return {"success": True, "data": items}


@router.post("/catalog")
async def create_catalog_module(
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.modules.manage")),
):
    res = await call_sp(
        "fn_platform_modules_upsert",
        "%s::BOOLEAN, %s, %s::JSONB, %s::UUID",
        (True, payload.get("id"), json.dumps(payload), actor["id"]),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Failed to create module")
    await record_platform_audit(
        actor,
        "PLATFORM_MODULE_CREATED",
        "modules",
        str(payload.get("id") or ""),
        request=request,
    )
    return {"success": True, "data": res.get("data")}


@router.put("/catalog/{module_id}")
async def update_catalog_module(
    module_id: str,
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.modules.manage")),
):
    res = await call_sp(
        "fn_platform_modules_upsert",
        "%s::BOOLEAN, %s, %s::JSONB, %s::UUID",
        (False, module_id, json.dumps(payload), actor["id"]),
    ) or {}
    if not res.get("success"):
        code = int(res.get("status_code") or (404 if "not found" in str(res.get("error", "")).lower() else 400))
        raise HTTPException(status_code=code, detail=res.get("error") or "Failed to update module")
    await record_platform_audit(
        actor,
        "PLATFORM_MODULE_UPDATED",
        "modules",
        module_id,
        request=request,
    )
    return {"success": True, "data": res.get("data")}


@router.delete("/catalog/{module_id}")
async def delete_catalog_module(
    module_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.modules.manage")),
):
    res = await call_sp(
        "fn_platform_modules_delete",
        "%s, %s::UUID",
        (module_id, actor["id"]),
    ) or {}
    if not res.get("success"):
        code = int(res.get("status_code") or 400)
        raise HTTPException(status_code=code, detail=res.get("error") or "Failed to delete module")
    await record_platform_audit(
        actor,
        "PLATFORM_MODULE_DELETED",
        "modules",
        module_id,
        request=request,
    )
    return {"success": True, "message": res.get("message") or "Module deleted successfully"}


@router.get("/categories")
async def list_module_categories(
    sort_by: Optional[str] = Query(None),
    sort_dir: str = Query("ASC"),
    sort_order: Optional[str] = Query(None),
    _: dict = Depends(require_platform_permission("platform.modules.read")),
):
    eff_dir = "DESC" if (sort_order or sort_dir or "ASC").strip().upper() == "DESC" else "ASC"
    eff_sort = (sort_by or "name").strip()
    items = await call_sp(
        "fn_platform_module_categories_list",
        "%s, %s",
        (eff_sort, eff_dir),
    ) or []
    return {"success": True, "data": items}


@router.post("/categories")
async def create_module_category(
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.modules.manage")),
):
    res = await call_sp(
        "fn_platform_module_categories_upsert",
        "%s, %s::JSONB, %s::UUID",
        (None, json.dumps(payload), actor["id"]),
    ) or {}
    if not res.get("success"):
        code = int(res.get("status_code") or 400)
        raise HTTPException(status_code=code, detail=res.get("error") or "Failed to create category")
    await record_platform_audit(
        actor,
        "PLATFORM_MODULE_CATEGORY_CREATED",
        "module_categories",
        str(payload.get("name") or ""),
        request=request,
    )
    return {"success": True, "data": res.get("data")}


@router.put("/categories/{name}")
async def update_module_category(
    name: str,
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.modules.manage")),
):
    res = await call_sp(
        "fn_platform_module_categories_upsert",
        "%s, %s::JSONB, %s::UUID",
        (name, json.dumps(payload), actor["id"]),
    ) or {}
    if not res.get("success"):
        code = int(res.get("status_code") or 400)
        raise HTTPException(status_code=code, detail=res.get("error") or "Failed to update category")
    await record_platform_audit(
        actor,
        "PLATFORM_MODULE_CATEGORY_UPDATED",
        "module_categories",
        name,
        request=request,
    )
    return {"success": True, "data": res.get("data")}


@router.delete("/categories/{name}")
async def delete_module_category(
    name: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.modules.manage")),
):
    res = await call_sp(
        "fn_platform_module_categories_delete",
        "%s, %s::UUID",
        (name, actor["id"]),
    ) or {}
    if not res.get("success"):
        code = int(res.get("status_code") or 404)
        raise HTTPException(status_code=code, detail=res.get("error") or "Category not found")
    await record_platform_audit(
        actor,
        "PLATFORM_MODULE_CATEGORY_DELETED",
        "module_categories",
        name,
        request=request,
    )
    return {"success": True, "message": res.get("message") or "Category deleted successfully"}


@router.get("/requests")
async def list_module_requests(
    sort_by: str = Query("created_at"),
    sort_dir: str = Query("DESC"),
    _: dict = Depends(require_platform_permission("platform.modules.read")),
):
    sd = "ASC" if (sort_dir or "DESC").upper() == "ASC" else "DESC"
    items = await call_sp("fn_platform_module_requests_list", "%s, %s", (sort_by or "created_at", sd)) or []
    return {"success": True, "data": items}


@router.put("/requests/{request_id}")
async def decide_module_request(
    request_id: str,
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.modules.manage")),
):
    status = str(payload.get("status") or "").strip()
    res = await call_sp(
        "fn_platform_module_requests_decide",
        "%s, %s, %s::UUID",
        (request_id, status, actor["id"]),
    ) or {}
    if not res.get("success"):
        code = int(res.get("status_code") or 400)
        raise HTTPException(status_code=code, detail=res.get("error") or "Failed to update request")
    await record_platform_audit(
        actor,
        "PLATFORM_MODULE_REQUEST_DECIDED",
        "module_requests",
        request_id,
        request=request,
        metadata={"status": status},
    )
    return {"success": True, "data": res.get("data")}
