"""
Platform Lookup Key-Value Endpoints (Database-driven Dropdowns & Filters)
"""

from __future__ import annotations

from typing import Optional
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel

from app.core.platform_security import get_platform_user, require_platform_permission
from app.services.db_pool import call_sp

router = APIRouter(prefix="/lookups", tags=["Platform Lookups"])


class LookupKeyUpsertRequest(BaseModel):
    key_id: Optional[str] = None
    key_code: str
    key_name: str
    description: Optional[str] = None
    status: str = "ACTIVE"


class LookupValueUpsertRequest(BaseModel):
    value_id: Optional[str] = None
    value_code: str
    value_name: str
    description: Optional[str] = None
    sort_order: Optional[int] = 10
    status: Optional[str] = "ACTIVE"


@router.get("")
async def list_all_platform_lookups(
    include_inactive: bool = Query(False),
    sort_by: str = Query("sort_order"),
    sort_order: str = Query("ASC"),
    _: dict = Depends(get_platform_user),
):
    data = await call_sp("fn_platform_get_lookups", "%s, %s::BOOLEAN, %s, %s", (None, include_inactive, sort_by, sort_order))
    return {"success": True, "data": data or {"keys": []}}


@router.post("/keys")
async def upsert_platform_lookup_key(
    body: LookupKeyUpsertRequest,
    _: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    res = await call_sp(
        "fn_platform_upsert_lookup_key",
        "%s::UUID, %s, %s, %s, %s",
        (body.key_id, body.key_code, body.key_name, body.description, body.status),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to save lookup key"))
    return {"success": True, "data": res}


@router.get("/{key_code}")
async def get_platform_lookup_by_code(
    key_code: str,
    include_inactive: bool = Query(False),
    sort_by: str = Query("sort_order"),
    sort_order: str = Query("ASC"),
    _: dict = Depends(get_platform_user),
):
    data = await call_sp("fn_platform_get_lookups", "%s, %s::BOOLEAN, %s, %s", (key_code, include_inactive, sort_by, sort_order))
    return {"success": True, "data": data or {"key_code": key_code, "values": []}}


@router.post("/{key_code}/values")
async def upsert_platform_lookup_value(
    key_code: str,
    body: LookupValueUpsertRequest,
    _: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    res = await call_sp(
        "fn_platform_upsert_lookup_value",
        "%s, %s::UUID, %s, %s, %s, %s::INT, %s",
        (key_code, body.value_id, body.value_code, body.value_name, body.description, body.sort_order, body.status),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to save lookup value"))
    return {"success": True, "data": res}


@router.delete("/values/{value_id}")
async def delete_platform_lookup_value(
    value_id: str,
    _: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    res = await call_sp("fn_platform_delete_lookup_value", "%s::UUID", (value_id,))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Lookup value not found"))
    return {"success": True, "data": res}
