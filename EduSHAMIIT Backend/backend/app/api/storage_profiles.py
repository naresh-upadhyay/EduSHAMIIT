"""
Storage Profiles & Background Migration API Router.
Lets Platform Owners & Institute Admins link encrypted Vault Secrets (FTP / FTPS / SFTP / S3 / MinIO / Supabase)
to active document storage profiles, run live handshake tests, switch storage servers without breaking
existing file links, and run background file migrations.
"""
from __future__ import annotations

import asyncio
import json
import uuid
from typing import Any, Dict, Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel

from app.middleware.auth import get_current_user, is_cross_institution_caller, resolve_institute_id
from app.services.db_pool import call_sp, exec_sql
from app.services.rbac_service import has_permission
from app.services.storage_router import (
    get_storage_profile_by_id,
    invalidate_document_cache,
    run_storage_migration_job,
    test_storage_profile_connection,
)

router = APIRouter()


def _require_storage_admin(user: dict, write: bool = False) -> None:
    if not user:
        raise HTTPException(status_code=401, detail="Authentication required")
    role = str(user.get("role") or "").lower()
    if (
        user.get("is_platform_owner")
        or user.get("is_company_owner")
        or user.get("is_system_root")
        or role in ("admin", "super_admin", "superadmin", "principal")
    ):
        return
    perm_keys = (
        ("platform.vault.crud.update", "platform.configuration.manage", "documents.screen.main.update")
        if write
        else ("platform.vault.crud.read", "platform.security.read", "documents.screen.main.view")
    )
    if has_permission(user, *perm_keys):
        return
    raise HTTPException(status_code=403, detail="Insufficient permissions for storage server management")


def _scope_institute(user: dict, req_inst: Optional[str] = None) -> Optional[str]:
    if is_cross_institution_caller(user):
        if req_inst and req_inst.strip().lower() not in ("", "global", "all", "platform"):
            return req_inst.strip()
        return None
    inst = resolve_institute_id(user, req_inst)
    return str(inst).strip() if inst else None


class StorageProfileUpsertRequest(BaseModel):
    profile_name: str
    driver: str = "local"  # local | supabase | s3_minio | ftp | sftp
    vault_secret_name: Optional[str] = None
    vault_secret_id: Optional[str] = None
    base_path: str = ""
    bucket_name: Optional[str] = None
    public_base_url: Optional[str] = None
    options: Dict[str, Any] = {}
    is_active: bool = False
    institute_id: Optional[str] = None


class StorageMigrationRequest(BaseModel):
    source_profile_id: Optional[str] = None
    target_profile_id: str
    institute_id: Optional[str] = None


@router.get("")
async def list_storage_profiles(
    institute_id: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
):
    _require_storage_admin(user, write=False)
    scope_inst = _scope_institute(user, institute_id)
    res = await call_sp("fn_storage_profile_list", "%s", (scope_inst,)) or {"items": []}
    return {"success": True, "data": res}


@router.get("/vault-options")
async def list_vault_secret_options(
    user: dict = Depends(get_current_user),
):
    """Return non-sensitive Vault secret metadata names/IDs so storage profiles can link cleanly."""
    _require_storage_admin(user, write=False)
    items: list[dict] = []
    seen: set[str] = set()
    try:
        p_rows = await exec_sql(
            """
            SELECT id::text AS id, secret_name AS name, secret_type, secret_path AS path, 'platform_vault' AS source
            FROM public.platform_vault_secrets
            WHERE LOWER(COALESCE(status, 'active')) = 'active'
            ORDER BY updated_at DESC
            LIMIT 200;
            """
        )
        for r in p_rows or []:
            key = str(r.get("name") or "").lower()
            if key and key not in seen:
                seen.add(key)
                items.append(r)
    except Exception:
        pass

    try:
        v_rows = await exec_sql(
            """
            SELECT s.id::text AS id, s.name, COALESCE(m.secret_type, 'other') AS secret_type,
                   COALESCE(m.path, 'secret/data/' || LOWER(s.name)) AS path, 'supabase_vault' AS source
            FROM vault.secrets s
            LEFT JOIN public.vault_secret_metadata m ON m.secret_id = s.id
            ORDER BY s.updated_at DESC
            LIMIT 200;
            """
        )
        for r in v_rows or []:
            key = str(r.get("name") or "").lower()
            if key and key not in seen:
                seen.add(key)
                items.append(r)
    except Exception:
        pass

    return {"success": True, "data": {"items": items}}


@router.post("")
async def create_storage_profile(
    body: StorageProfileUpsertRequest,
    user: dict = Depends(get_current_user),
):
    _require_storage_admin(user, write=True)
    scope_inst = _scope_institute(user, body.institute_id)
    v_sec_id = None
    if body.vault_secret_id:
        try:
            v_sec_id = str(uuid.UUID(body.vault_secret_id))
        except Exception:
            raise HTTPException(status_code=400, detail="Invalid vault_secret_id UUID")

    actor_id = str(user.get("id") or "") or None
    res = await call_sp(
        "fn_storage_profile_upsert",
        "%s::UUID, %s, %s, %s, %s, %s::UUID, %s, %s, %s, %s::JSONB, %s::BOOLEAN, %s::UUID",
        (
            None,
            scope_inst,
            body.profile_name,
            body.driver,
            body.vault_secret_name,
            v_sec_id,
            body.base_path,
            body.bucket_name,
            body.public_base_url,
            json.dumps(body.options or {}),
            bool(body.is_active),
            actor_id,
        ),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Failed to save storage profile")
    if scope_inst:
        await invalidate_document_cache(scope_inst)
    return {"success": True, "data": res.get("profile")}


@router.put("/{profile_id}")
async def update_storage_profile(
    profile_id: str,
    body: StorageProfileUpsertRequest,
    user: dict = Depends(get_current_user),
):
    _require_storage_admin(user, write=True)
    existing = await get_storage_profile_by_id(profile_id)
    if not existing:
        raise HTTPException(status_code=404, detail="Storage profile not found")
    scope_inst = existing.get("institute_id") if is_cross_institution_caller(user) else _scope_institute(user, body.institute_id)
    if not is_cross_institution_caller(user) and existing.get("institute_id") and existing.get("institute_id") != scope_inst:
        raise HTTPException(status_code=403, detail="Forbidden storage profile")

    v_sec_id = None
    if body.vault_secret_id:
        try:
            v_sec_id = str(uuid.UUID(body.vault_secret_id))
        except Exception:
            raise HTTPException(status_code=400, detail="Invalid vault_secret_id UUID")

    actor_id = str(user.get("id") or "") or None
    res = await call_sp(
        "fn_storage_profile_upsert",
        "%s::UUID, %s, %s, %s, %s, %s::UUID, %s, %s, %s, %s::JSONB, %s::BOOLEAN, %s::UUID",
        (
            profile_id,
            scope_inst,
            body.profile_name,
            body.driver,
            body.vault_secret_name,
            v_sec_id,
            body.base_path,
            body.bucket_name,
            body.public_base_url,
            json.dumps(body.options or {}),
            bool(body.is_active),
            actor_id,
        ),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Failed to update storage profile")
    if scope_inst:
        await invalidate_document_cache(scope_inst)
    return {"success": True, "data": res.get("profile")}


@router.post("/{profile_id}/test")
async def test_storage_profile(
    profile_id: str,
    user: dict = Depends(get_current_user),
):
    _require_storage_admin(user, write=False)
    profile = await get_storage_profile_by_id(profile_id)
    if not profile:
        raise HTTPException(status_code=404, detail="Storage profile not found")
    if not is_cross_institution_caller(user):
        scope_inst = _scope_institute(user)
        if profile.get("institute_id") and profile.get("institute_id") != scope_inst:
            raise HTTPException(status_code=403, detail="Forbidden storage profile")
    result = await test_storage_profile_connection(profile)
    return {"success": bool(result.get("healthy")), "data": result}


@router.post("/{profile_id}/activate")
async def activate_storage_profile(
    profile_id: str,
    verify_first: bool = Query(False),
    institute_id: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
):
    _require_storage_admin(user, write=True)
    profile = await get_storage_profile_by_id(profile_id)
    if not profile:
        raise HTTPException(status_code=404, detail="Storage profile not found")

    if verify_first:
        probe = await test_storage_profile_connection(profile)
        if not probe.get("healthy"):
            raise HTTPException(status_code=400, detail=f"Storage probe failed before activation: {probe.get('error')}")

    scope_inst = _scope_institute(user, institute_id)
    actor_id = str(user.get("id") or "") or None
    res = await call_sp(
        "fn_storage_profile_set_active",
        "%s::UUID, %s, %s::UUID",
        (profile_id, scope_inst, actor_id),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("status_code") or 400), detail=res.get("error") or "Activation failed")
    return {"success": True, "data": res.get("profile")}


@router.delete("/{profile_id}")
async def delete_storage_profile(
    profile_id: str,
    user: dict = Depends(get_current_user),
):
    _require_storage_admin(user, write=True)
    profile = await get_storage_profile_by_id(profile_id)
    if not profile:
        raise HTTPException(status_code=404, detail="Storage profile not found")
    scope_inst = _scope_institute(user)
    if not is_cross_institution_caller(user) and profile.get("institute_id") and profile.get("institute_id") != scope_inst:
        raise HTTPException(status_code=403, detail="Forbidden storage profile")
    res = await call_sp("fn_storage_profile_delete", "%s::UUID, %s", (profile_id, scope_inst)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("status_code") or 400), detail=res.get("error") or "Delete failed")
    return {"success": True}


@router.get("/migrations")
async def list_storage_migrations(
    institute_id: Optional[str] = Query(None),
    user: dict = Depends(get_current_user),
):
    _require_storage_admin(user, write=False)
    scope_inst = _scope_institute(user, institute_id)
    res = await call_sp("fn_storage_migration_list", "%s", (scope_inst,)) or {"items": []}
    return {"success": True, "data": res}


@router.post("/migrations")
async def start_storage_migration(
    body: StorageMigrationRequest,
    user: dict = Depends(get_current_user),
):
    _require_storage_admin(user, write=True)
    target = await get_storage_profile_by_id(body.target_profile_id)
    if not target:
        raise HTTPException(status_code=404, detail="Target storage profile not found")

    scope_inst = _scope_institute(user, body.institute_id)
    src_uuid = None
    if body.source_profile_id:
        try:
            src_uuid = str(uuid.UUID(body.source_profile_id))
        except Exception:
            raise HTTPException(status_code=400, detail="Invalid source_profile_id UUID")

    actor_id = str(user.get("id") or "") or None
    res = await call_sp(
        "fn_storage_migration_create",
        "%s, %s::UUID, %s::UUID, %s::UUID",
        (scope_inst, src_uuid, body.target_profile_id, actor_id),
    ) or {}
    job = res.get("job") or {}
    job_id = str(job.get("id") or "")
    if job_id and job.get("status") == "pending":
        asyncio.create_task(run_storage_migration_job(job_id))
    return {"success": True, "data": job}
