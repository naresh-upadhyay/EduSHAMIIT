import time as _sys_time
_SUPABASE_STORAGE_DISABLED_UNTIL = 0.0
"""
Enterprise Documents Management System API for EduSHAMIIT ERP.
Provides full end-to-end capabilities:
1. Institute-wide Centralized Document Repository & Personal Vault
2. Hierarchical Folder Management with Subfolders & Circular Reference Prevention
3. Real Database-Driven KPI Analytics (Total Documents, Storage Usage, Shared, Approvals, Expirations)
4. Multi-Tenant Role-Based Access Control (RBAC) & Institute Isolation
5. Comprehensive Document Sharing (Users, Roles, Departments, Classes, Public)
6. Immutable Version Control & Historical Restoration
7. Document Approval Lifecycle (Draft -> Pending -> Approved -> Rejected -> Published)
8. Document Requests & Fulfillment
9. Compliance Expiry Tracking & Automated Reminders
10. Secure File Streaming, Preview, and In-Memory ZIP Bulk Downloads
11. Full-Text Search, Filtering (Types, Departments, Users), Sorting & Pagination
12. Append-Only Audit Logging & Activity Timelines
13. Backward-compatible integration with Shami AI (/save-ai) and existing mobile/web callers
"""

import os
import io
import json
import uuid
import base64
import hashlib
import mimetypes
import zipfile
import logging
import asyncio
import re
import urllib.parse
from datetime import datetime, date, time, timedelta, timezone
from typing import Optional, List, Dict, Any, Union, Tuple

import httpx
import psycopg2
from psycopg2.extras import RealDictCursor
from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, status, UploadFile, File, Form, WebSocket, WebSocketDisconnect
from fastapi.responses import StreamingResponse, RedirectResponse, JSONResponse, FileResponse, HTMLResponse
from pydantic import BaseModel, Field

from app.config import settings
from app.middleware.auth import get_current_user, get_current_user_optional, require_institute_id, get_public_supabase_url, require_module_rbac
from app.services.subscription_service import consume_storage_quota, ensure_quota_available
from app.services.supabase_client import get_supabase
from app.api.collab_editor import collab_hub, render_collaborative_editor_html, render_access_denied_html, save_sheets_to_disk, resolve_local_file_path, ensure_local_document_file

logger = logging.getLogger(__name__)

router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("documents.screen.main.view", "documents.screen.main.read", "academic_teacher_portal.screen.documents.view", "academic_student_portal.screen.documents.view"),
        create_keys=("documents.screen.main.create", "academic_teacher_portal.screen.documents.create", "academic_student_portal.screen.documents.create"),
        update_keys=("documents.screen.main.update", "academic_teacher_portal.screen.documents.update", "academic_student_portal.screen.documents.update"),
        delete_keys=("documents.screen.main.delete", "academic_teacher_portal.screen.documents.delete", "academic_student_portal.screen.documents.delete"),
        public_path_suffixes=("/live-editor", "/editor", "/collab/data", "/collab/edit", "/collab/save", "/collab/poll", "/collab/collaborators", "/collab/info", "/collab/comments", "/resolve", "/collab/versions", "/restore", "/collab/shares", "/collab/share"),
    ))])
ALLOWED_CATEGORIES = {
    "academic",
    "administration",
    "student_records",
    "finance",
    "library",
    "transport",
    "hostel",
    "policies",
    "general",
    "ai_generated",
    "my_uploads",
    "teacher_shared",
    "chat_shared",
    "institute_notice",
    "others",
}

STORAGE_LOCAL_BASE = os.path.join(os.getcwd(), "assets", "documents")
os.makedirs(STORAGE_LOCAL_BASE, exist_ok=True)


# ============================================================================
# DATABASE EXECUTION & UTILITIES
# ============================================================================

async def exec_sql(sql: str, params: tuple = (), fetch: bool = True):
    """Execute SQL asynchronously using the shared db_pool."""
    from app.services.db_pool import exec_sql as _pooled_exec_sql
    return await _pooled_exec_sql(sql, params, fetch=fetch)


async def call_sp(fn_name: str, arg_casts: str = "", params: tuple = ()):
    """Execute a PostgreSQL stored procedure/function via the shared db_pool."""
    from app.services.db_pool import call_sp as _pooled_call_sp
    return await _pooled_call_sp(fn_name, arg_casts, params)


def _serialize_datetime(val: Any) -> Any:
    """Format dates, datetimes, and UUIDs for JSON serialization."""
    if isinstance(val, (datetime, date, time)):
        return val.isoformat()
    if isinstance(val, uuid.UUID):
        return str(val)
    if isinstance(val, dict):
        return {k: _serialize_datetime(v) for k, v in val.items()}
    if isinstance(val, list):
        return [_serialize_datetime(item) for item in val]
    return val


def _detect_file_type(filename: str, mime_type: Optional[str] = None) -> str:
    """Derive standard file type badge label (PDF, DOCX, XLSX, JPG, PPTX, etc.)."""
    ext = filename.rsplit(".", 1)[-1].upper() if "." in filename else ""
    if ext in ("PDF", "DOC", "DOCX", "XLS", "XLSX", "PPT", "PPTX", "TXT", "CSV", "JPG", "JPEG", "PNG", "ZIP"):
        return ext
    if mime_type:
        if "pdf" in mime_type: return "PDF"
        if "word" in mime_type or "officedocument.word" in mime_type: return "DOCX"
        if "sheet" in mime_type or "excel" in mime_type: return "XLSX"
        if "presentation" in mime_type or "powerpoint" in mime_type: return "PPTX"
        if "image" in mime_type: return "JPG"
        if "text" in mime_type: return "TXT"
        if "zip" in mime_type: return "ZIP"
    return ext or "FILE"


async def log_document_activity(
    institute_id: str,
    document_id: Optional[str],
    user_id: Optional[str],
    action: str,
    action_details: Optional[dict] = None,
    folder_id: Optional[str] = None,
    ip_address: Optional[str] = None,
):
    """Record an immutable audit log entry for document actions."""
    try:
        sql = """
            INSERT INTO document_activity_logs (institute_id, document_id, folder_id, user_id, action, action_details, ip_address)
            VALUES (%s, %s, %s, %s, %s, %s, %s);
        """
        await exec_sql(sql, (
            institute_id,
            document_id,
            folder_id,
            user_id,
            action,
            json.dumps(action_details or {}, default=str),
            ip_address or "127.0.0.1",
        ), fetch=False)
    except Exception as e:
        logger.warning(f"Failed to record document activity log: {e}")


# ============================================================================
# ACCESS CONTROL & PERMISSION HELPERS (ZERO ORG-WIDE LEAKAGE)
# ============================================================================

_PERM_RANKS = {
    "manager": 4,
    "editor": 3,
    "edit": 3,
    "write": 3,
    "commenter": 2,
    "viewer": 1,
    "view": 1,
    "read": 1,
}


def _perm_rank(level: Optional[str]) -> int:
    return _PERM_RANKS.get((level or "").strip().lower(), 0)


def _clean_uuid_or_none(val: Optional[str], field_name: str = "id") -> Optional[str]:
    if val is None:
        return None
    s = str(val).strip()
    if s in ("", "null", "None"):
        return None
    try:
        return str(uuid.UUID(s))
    except (ValueError, TypeError):
        raise HTTPException(status_code=400, detail=f"Invalid {field_name} format")


async def _require_folder_access(
    institute_id: str,
    folder_id: str,
    user_id: str,
    min_rank: int = 1,
) -> Tuple[Dict[str, Any], Dict[str, Any]]:
    """Verify folder exists in institute and caller meets minimum permission rank."""
    clean_fid = _clean_uuid_or_none(folder_id, "folder_id")
    if not clean_fid:
        raise HTTPException(status_code=404, detail="Folder not found")

    f_res = await exec_sql(
        "SELECT * FROM document_folders WHERE id = %s::uuid AND institute_id = %s AND COALESCE(is_deleted, FALSE) = FALSE;",
        (clean_fid, institute_id),
    )
    if not f_res:
        raise HTTPException(status_code=404, detail="Folder not found")

    acc_res = await exec_sql(
        "SELECT * FROM public.fn_folder_user_access(%s, %s::uuid, %s::uuid);",
        (institute_id, clean_fid, user_id),
    )
    acc = acc_res[0] if acc_res else {"can_access": False, "permission_level": None}
    if not acc.get("can_access") or _perm_rank(acc.get("permission_level")) < min_rank:
        raise HTTPException(
            status_code=403,
            detail="You do not have permission to access or modify this folder.",
        )
    return f_res[0], acc


async def _require_document_access(
    institute_id: str,
    doc_id: str,
    user_id: str,
    min_rank: int = 1,
    require_download: bool = False,
    include_deleted: bool = False,
) -> Tuple[Dict[str, Any], Dict[str, Any]]:
    """Verify document exists in institute and caller meets permission & download requirements."""
    try:
        clean_did = str(uuid.UUID(str(doc_id)))
    except (ValueError, TypeError):
        raise HTTPException(status_code=404, detail="Document not found")

    d_res = await exec_sql(
        "SELECT * FROM user_documents WHERE id = %s::uuid AND institute_id = %s;",
        (clean_did, institute_id),
    )
    if not d_res:
        raise HTTPException(status_code=404, detail="Document not found")

    doc = d_res[0]
    if doc.get("is_deleted") and not include_deleted:
        raise HTTPException(status_code=404, detail="Document not found or moved to Trash")

    acc_res = await exec_sql(
        "SELECT * FROM public.fn_document_user_access(%s, %s::uuid, %s::uuid);",
        (institute_id, clean_did, user_id),
    )
    acc = acc_res[0] if acc_res else {"can_access": False, "permission_level": None, "allow_download": False}
    if not acc.get("can_access") or _perm_rank(acc.get("permission_level")) < min_rank:
        raise HTTPException(
            status_code=403,
            detail="You do not have permission to perform this action on this document.",
        )

    if require_download and not acc.get("allow_download", False):
        raise HTTPException(
            status_code=403,
            detail="Download permission has been restricted by the owner of this shared item.",
        )
    return doc, acc


class ShareCreateRequest(BaseModel):
    share_type: str = "user" # user, role, department, class, public
    target_id: Optional[str] = None
    target_name: Optional[str] = None
    permission_level: str = "Viewer" # Viewer, Commenter, Editor, Manager
    allow_download: bool = True
    allow_print: bool = True
    expiry_date: Optional[str] = None
    message: Optional[str] = None


# ============================================================================
# KPI & REPOSITORY ANALYTICS
# ============================================================================

def _build_folder_tree(rows: List[dict]) -> Tuple[List[dict], List[dict]]:
    """Build hierarchical folder tree + rolled-up counts from flat SP rows."""
    folder_map: Dict[str, dict] = {}
    for r in rows or []:
        r_clean = _serialize_datetime(r)
        r_clean["document_count"] = int(r_clean.get("document_count") or 0)
        r_clean["shares_count"] = int(r_clean.get("shares_count") or 0)
        r_clean["children"] = []
        folder_map[str(r_clean["id"])] = r_clean

    root_folders: List[dict] = []
    for f in folder_map.values():
        p_id = f.get("parent_id")
        if p_id and str(p_id) in folder_map:
            folder_map[str(p_id)]["children"].append(f)
        else:
            root_folders.append(f)

    def _rollup(folder: dict) -> int:
        cnt = int(folder.get("document_count") or 0)
        for ch in folder.get("children") or []:
            cnt += _rollup(ch)
        folder["total_tree_count"] = cnt
        return cnt

    for rf in root_folders:
        _rollup(rf)

    return root_folders, list(folder_map.values())


async def _get_cached_meta_options(institute_id: str) -> dict:
    from app.cache.redis_client import get_cached, set_cached
    cached = await get_cached(institute_id, "doc_meta_options", "v1")
    if isinstance(cached, dict) and cached:
        return cached
    out: dict = {}
    try:
        rows = await exec_sql("SELECT public.fn_doc_get_meta_options(%s) AS data;", (institute_id,))
        raw_data = (rows[0] or {}).get("data") if rows else {}
        if isinstance(raw_data, str):
            raw_data = json.loads(raw_data)
        if isinstance(raw_data, dict):
            out = raw_data
    except Exception:
        out = {}
    if out:
        await set_cached(institute_id, "doc_meta_options", out, "v1", ttl=300)
    return out


@router.get("/stats")
async def get_document_stats(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Return single-pass SP repository metrics with institute-scoped Redis caching."""
    from app.services.storage_router import get_document_cache_version
    from app.cache.redis_client import get_cached, set_cached

    user_id = user["id"]
    ver = await get_document_cache_version(institute_id)
    cached = await get_cached(institute_id, f"doc_stats_{ver}", str(user_id))
    if isinstance(cached, dict) and cached:
        return {"success": True, "institute_id": institute_id, "data": cached}

    stats_data = await call_sp("fn_documents_stats_fast", "%s, %s::UUID", (institute_id, user_id))
    if isinstance(stats_data, dict):
        await set_cached(institute_id, f"doc_stats_{ver}", stats_data, str(user_id), ttl=45)
        return {"success": True, "institute_id": institute_id, "data": stats_data}

    return {
        "success": True,
        "institute_id": institute_id,
        "data": {
            "total_documents": 0, "shared_documents": 0, "storage_used_bytes": 0,
            "storage_used_label": "0 KB", "storage_quota_bytes": 5 * 1024 * 1024 * 1024,
            "storage_quota_label": "5 GB", "storage_percentage": 0, "recent_uploads": 0,
            "recent_today": 0, "pending_approvals": 0, "expiring_soon": 0,
        },
    }


# ============================================================================
# FOLDERS MANAGEMENT & HIERARCHY
# ============================================================================

class FolderCreateRequest(BaseModel):
    name: str
    description: Optional[str] = None
    parent_id: Optional[str] = None
    category: Optional[str] = "General"
    color: Optional[str] = "#2563EB"
    icon: Optional[str] = "folder"


class FolderUpdateRequest(BaseModel):
    name: Optional[str] = None
    description: Optional[str] = None
    parent_id: Optional[str] = None
    color: Optional[str] = None
    icon: Optional[str] = None


@router.get("/folders")
async def list_folders(
    tab: Optional[str] = Query(None, description="Optional tab context e.g. my_documents or shared_with_me"),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Return accessible folders tree using single SP call + short-TTL Redis cache."""
    from app.services.storage_router import get_document_cache_version
    from app.cache.redis_client import get_cached, set_cached

    user_id = user["id"]
    tab_norm = (tab or "all").strip().lower()
    ver = await get_document_cache_version(institute_id)
    cached = await get_cached(institute_id, f"doc_folders_{ver}", f"{user_id}:{tab_norm}")
    if isinstance(cached, dict) and cached:
        return {"success": True, "institute_id": institute_id, "data": cached}

    rows = await call_sp("fn_documents_folders_fast", "%s, %s::UUID, %s", (institute_id, user_id, tab_norm))
    if not isinstance(rows, list):
        rows = []
    root_folders, flat_folders = _build_folder_tree(rows)
    payload = {"folders": root_folders, "all_folders_flat": flat_folders}
    await set_cached(institute_id, f"doc_folders_{ver}", payload, f"{user_id}:{tab_norm}", ttl=45)
    return {"success": True, "institute_id": institute_id, "data": payload}


@router.get("/workspace")
async def get_documents_workspace(
    tab: str = Query("all"),
    folder_id: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    file_type: Optional[str] = Query(None),
    department: Optional[str] = Query(None),
    owner_id: Optional[str] = Query(None),
    approval_status: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    sort_by: str = Query("created_at"),
    sort_order: str = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(12, ge=1, le=100),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Unified 1-call workspace bootstrap (meta_options + stats + folders + first page documents + category_counts)."""
    from app.services.storage_router import get_active_storage_profile, get_document_cache_version
    from app.cache.redis_client import get_cached, set_cached

    user_id = user["id"]
    clean_fid = _clean_uuid_or_none(folder_id, "folder_id") if (isinstance(folder_id, str) and folder_id.strip()) else None
    if clean_fid:
        await _require_folder_access(institute_id, clean_fid, user_id, min_rank=1)

    clean_owner = None
    if isinstance(owner_id, str) and owner_id.strip() and owner_id.strip().lower() != "all":
        clean_owner = _clean_uuid_or_none(owner_id, "owner_id")

    ver = await get_document_cache_version(institute_id)
    sig_raw = f"{user_id}|{tab}|{clean_fid}|{category}|{file_type}|{department}|{clean_owner}|{approval_status}|{search}|{sort_by}|{sort_order}|{page}|{page_size}"
    sig_hash = hashlib.sha256(sig_raw.encode("utf-8")).hexdigest()[:24]
    cached = await get_cached(institute_id, f"doc_ws_{ver}", sig_hash)
    if isinstance(cached, dict) and cached:
        return {"success": True, "institute_id": institute_id, "data": cached}

    boot = await call_sp(
        "fn_documents_workspace_bootstrap",
        "%s, %s::UUID, %s, %s::UUID, %s, %s, %s, %s::UUID, %s, %s, %s, %s, %s::INT, %s::INT",
        (
            institute_id, user_id, tab, clean_fid, category, file_type,
            department, clean_owner, approval_status, search, sort_by, sort_order, page, page_size,
        ),
    ) or {}
    meta_options = await _get_cached_meta_options(institute_id)
    active_prof = await get_active_storage_profile(institute_id)

    raw_flat = boot.get("flat_folders") if isinstance(boot.get("flat_folders"), list) else []
    root_folders, flat_folders = _build_folder_tree(raw_flat)
    list_block = boot.get("list") if isinstance(boot.get("list"), dict) else {}
    items = list_block.get("items") if isinstance(list_block.get("items"), list) else []
    for item in items:
        if not item.get("file_type"):
            item["file_type"] = _detect_file_type(item.get("file_name") or "", item.get("mime_type"))
    cat_counts = {c: 0 for c in ALLOWED_CATEGORIES}
    for k, v in (list_block.get("category_counts") or {}).items():
        cat_counts[str(k).lower()] = int(v or 0)

    payload = {
        "meta_options": meta_options,
        "stats": boot.get("stats") or {},
        "folders": root_folders,
        "all_folders_flat": flat_folders,
        "items": items,
        "documents": items,
        "total": int(list_block.get("total") or 0),
        "page": int(list_block.get("page") or page),
        "page_size": int(list_block.get("page_size") or page_size),
        "total_pages": int(list_block.get("total_pages") or 1),
        "category_counts": cat_counts,
        "active_storage_profile": {
            "id": str(active_prof.get("id") or ""),
            "profile_name": active_prof.get("profile_name") or "Primary Local Volume",
            "driver": active_prof.get("driver") or "local",
        },
    }
    await set_cached(institute_id, f"doc_ws_{ver}", payload, sig_hash, ttl=45)
    return {"success": True, "institute_id": institute_id, "data": payload}


@router.post("/folders")
async def create_folder(
    body: FolderCreateRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Create a new folder in user's root or a nested subfolder inside an owned/Editor-shared parent."""
    name = body.name.strip()
    if not name:
        raise HTTPException(status_code=400, detail="Folder name is required")

    user_id = user["id"]
    parent_id = _clean_uuid_or_none(body.parent_id, "parent_id")

    # If creating inside a parent folder, caller must have Editor or Manager permission on parent
    if parent_id:
        await _require_folder_access(institute_id, parent_id, user_id, min_rank=3)

        check_sql = """
            SELECT id FROM document_folders
            WHERE institute_id = %s AND is_deleted = FALSE AND LOWER(name) = LOWER(%s)
              AND parent_id = %s::uuid;
        """
        exists = await exec_sql(check_sql, (institute_id, name, parent_id))
    else:
        # Only block duplicate root folder names owned by this user
        check_sql = """
            SELECT id FROM document_folders
            WHERE institute_id = %s AND is_deleted = FALSE AND LOWER(name) = LOWER(%s)
              AND parent_id IS NULL AND owner_id = %s::uuid;
        """
        exists = await exec_sql(check_sql, (institute_id, name, user_id))

    if exists:
        raise HTTPException(status_code=400, detail=f"A folder named '{name}' already exists in this location.")

    folder_id = str(uuid.uuid4())
    insert_sql = """
        INSERT INTO document_folders (id, institute_id, parent_id, name, description, category, color, icon, owner_id)
        VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s::uuid)
        RETURNING *;
    """
    res = await exec_sql(insert_sql, (
        folder_id,
        institute_id,
        parent_id,
        name,
        body.description or "",
        body.category or "General",
        body.color or "#2563EB",
        body.icon or "folder",
        user_id,
    ))

    await log_document_activity(
        institute_id=institute_id,
        document_id=None,
        folder_id=folder_id,
        user_id=user_id,
        action="folder_create",
        action_details={"folder_name": name, "parent_id": parent_id},
    )
    from app.services.storage_router import invalidate_document_cache
    await invalidate_document_cache(institute_id)

    created = _serialize_datetime(res[0]) if res else {}
    created["current_user_permission"] = "Manager"
    created["is_owner"] = True
    created["is_shared"] = False
    created["is_shared_with_me"] = False
    return {"success": True, "message": "Folder created successfully", "data": {"folder": created}}


@router.patch("/folders/{folder_id}")
async def update_folder(
    folder_id: str,
    body: FolderUpdateRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Update folder metadata, rename or move (requires Editor+ permission)."""
    user_id = user["id"]
    min_req = 4 if body.parent_id is not None else 3
    folder, _ = await _require_folder_access(institute_id, folder_id, user_id, min_rank=min_req)

    # Validate circular reference & target parent permission if parent_id is modified
    if body.parent_id is not None:
        clean_parent = _clean_uuid_or_none(body.parent_id, "parent_id")
        if clean_parent == folder_id:
            raise HTTPException(status_code=400, detail="A folder cannot be its own parent")

        if clean_parent:
            await _require_folder_access(institute_id, clean_parent, user_id, min_rank=3)
            desc_sql = """
                WITH RECURSIVE subordinates AS (
                    SELECT id, parent_id FROM document_folders WHERE parent_id = %s::uuid AND is_deleted = FALSE
                    UNION ALL
                    SELECT f.id, f.parent_id FROM document_folders f
                    JOIN subordinates s ON f.parent_id = s.id
                    WHERE f.is_deleted = FALSE
                )
                SELECT id FROM subordinates WHERE id = %s::uuid;
            """
            is_desc = await exec_sql(desc_sql, (folder_id, clean_parent))
            if is_desc:
                raise HTTPException(status_code=400, detail="Cannot move a folder into one of its own subfolders (circular hierarchy).")
        new_parent = clean_parent
    else:
        new_parent = folder["parent_id"]

    new_name = body.name.strip() if body.name is not None else folder["name"]
    new_desc = body.description if body.description is not None else folder["description"]
    new_color = body.color if body.color is not None else folder["color"]
    new_icon = body.icon if body.icon is not None else folder["icon"]

    update_sql = """
        UPDATE document_folders
        SET name = %s, description = %s, parent_id = %s, color = %s, icon = %s, updated_at = NOW()
        WHERE id = %s::uuid AND institute_id = %s
        RETURNING *;
    """
    up_res = await exec_sql(update_sql, (new_name, new_desc, new_parent, new_color, new_icon, folder_id, institute_id))

    await log_document_activity(
        institute_id=institute_id,
        document_id=None,
        folder_id=folder_id,
        user_id=user_id,
        action="folder_update",
        action_details={"new_name": new_name, "new_parent": new_parent},
    )
    from app.services.storage_router import invalidate_document_cache
    await invalidate_document_cache(institute_id)

    return {"success": True, "message": "Folder updated successfully", "data": {"folder": _serialize_datetime(up_res[0])}}


@router.delete("/folders/{folder_id}")
async def delete_folder(
    folder_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Soft-delete a folder (requires Manager/owner permission). Reassigns child items safely."""
    user_id = user["id"]
    folder, acc = await _require_folder_access(institute_id, folder_id, user_id, min_rank=4)
    if str(folder.get("owner_id") or "") != str(user_id) and not acc.get("is_owner"):
        raise HTTPException(status_code=403, detail="Only the folder owner can delete this folder.")

    parent_id = folder["parent_id"]

    # Reassign child documents to parent folder
    await exec_sql("UPDATE user_documents SET folder_id = %s WHERE folder_id = %s::uuid AND institute_id = %s;", (parent_id, folder_id, institute_id), fetch=False)
    # Reassign child subfolders to parent folder
    await exec_sql("UPDATE document_folders SET parent_id = %s WHERE parent_id = %s::uuid AND institute_id = %s;", (parent_id, folder_id, institute_id), fetch=False)
    # Mark folder deleted
    await exec_sql("UPDATE document_folders SET is_deleted = TRUE, deleted_at = NOW() WHERE id = %s::uuid AND institute_id = %s;", (folder_id, institute_id), fetch=False)

    await log_document_activity(
        institute_id=institute_id,
        document_id=None,
        folder_id=folder_id,
        user_id=user_id,
        action="folder_delete",
        action_details={"folder_name": folder["name"]},
    )
    from app.services.storage_router import invalidate_document_cache
    await invalidate_document_cache(institute_id)

    return {"success": True, "message": f"Folder '{folder['name']}' deleted. Contents moved to parent directory."}


@router.post("/folders/{folder_id}/share")
async def share_folder(
    folder_id: str,
    body: ShareCreateRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """
    Share a folder (and recursively all existing & newly uploaded documents inside it)
    with a user, role, department, or class.
    """
    user_id = user["id"]
    folder, _ = await _require_folder_access(institute_id, folder_id, user_id, min_rank=4)

    norm_share_type = (body.share_type or "user").lower().strip()
    if norm_share_type not in ("user", "role", "department", "class", "public"):
        raise HTTPException(status_code=400, detail="Invalid share_type")
    if _perm_rank(body.permission_level) == 0:
        raise HTTPException(status_code=400, detail="Invalid permission_level")

    share_id = str(uuid.uuid4())
    access_token = str(uuid.uuid4()) if norm_share_type == "public" else None

    sql = """
        INSERT INTO document_shares (
            id, folder_id, institute_id, shared_by_id, share_type, target_id, target_name,
            permission_level, allow_download, allow_print, expiry_date, access_token, message
        ) VALUES (
            %s, %s::uuid, %s, %s::uuid, %s, %s, %s,
            %s, %s, %s, %s, %s, %s
        ) RETURNING *;
    """
    res = await exec_sql(sql, (
        share_id, folder_id, institute_id, user_id, norm_share_type, body.target_id, body.target_name,
        body.permission_level, body.allow_download, body.allow_print, body.expiry_date or None,
        access_token, body.message or ""
    ))

    await log_document_activity(
        institute_id=institute_id,
        document_id=None,
        folder_id=folder_id,
        user_id=user_id,
        action="folder_share",
        action_details={
            "folder_name": folder.get("name"),
            "share_type": norm_share_type,
            "target": body.target_name or body.target_id,
            "level": body.permission_level,
        },
    )
    from app.services.storage_router import invalidate_document_cache
    await invalidate_document_cache(institute_id)

    return {"success": True, "message": "Folder shared successfully", "data": {"share": _serialize_datetime(res[0])}}


@router.get("/folders/{folder_id}/shares")
async def list_folder_shares(
    folder_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """List all current active shares on a folder."""
    user_id = user["id"]
    await _require_folder_access(institute_id, folder_id, user_id, min_rank=1)

    sql = """
        SELECT s.*, p.full_name AS shared_by_name
        FROM document_shares s
        LEFT JOIN profiles p ON p.id = s.shared_by_id
        WHERE s.folder_id = %s::uuid AND s.institute_id = %s
        ORDER BY s.created_at DESC;
    """
    rows = await exec_sql(sql, (folder_id, institute_id))
    return {"success": True, "data": {"shares": [_serialize_datetime(r) for r in rows]}}


@router.delete("/folders/shares/{share_id}")
async def revoke_folder_share(
    share_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Revoke a folder share (only share creator or folder Manager)."""
    return await revoke_share(share_id=share_id, user=user, institute_id=institute_id)



# ============================================================================
# USER SEARCH FOR SHARING
# ============================================================================

@router.get("/users/search")
async def search_document_users(
    q: str = Query("", description="Search user by name or email"),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Search registered users in the institute for document sharing."""
    search_term = f"%{q.strip().lower()}%" if q.strip() else "%"
    sql = """
        SELECT id, full_name, email, role, avatar_url, phone
        FROM profiles
        WHERE institute_id = %s
          AND (LOWER(full_name) LIKE %s OR LOWER(COALESCE(email, '')) LIKE %s)
        ORDER BY full_name ASC
        LIMIT 30;
    """
    rows = await exec_sql(sql, (institute_id, search_term, search_term))
    return {
        "success": True,
        "data": {
            "users": [
                {
                    "id": str(r["id"]),
                    "full_name": r.get("full_name") or "User",
                    "email": r.get("email") or "",
                    "role": r.get("role") or "User",
                    "avatar_url": r.get("avatar_url"),
                    "phone": r.get("phone") or "",
                }
                for r in rows
            ]
        }
    }


@router.get("/{doc_id}/live-editor")
async def get_document_live_editor_url(
    doc_id: str,
    request: Request,
    service: str = Query("google", description="google or office"),
):
    """
    Generate a live collaborative viewing/editing link for Word (.docx) and Excel (.xlsx/.csv) files.
    Returns our self-hosted, enterprise collaborative editor for simultaneous multi-user editing.
    """
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")
    institute_id = str(doc.get("institute_id") or (user.get("institute_id") if user else "") or "")
    if not institute_id:
        raise HTTPException(status_code=403, detail="Institute context required")
    
    file_type = (doc.get("file_type") or "").upper()
    file_name = doc.get("file_name") or doc.get("title") or "document"
    
    # Native self-hosted collaborative editor path
    auth_token = request.query_params.get("token") or request.query_params.get("access_token")
    if not auth_token:
        ah = request.headers.get("Authorization") or ""
        if ah.startswith("Bearer "):
            auth_token = ah[7:].strip()
    if not auth_token:
        auth_token = request.cookies.get("access_token") or request.cookies.get("auth_token")

    editor_path = f"/api/documents/{doc_id}/editor"
    if auth_token:
        editor_path += f"?token={auth_token}"

    public_url = doc.get("file_url") or ""
    if not public_url.startswith("http"):
        public_url = f"/api/documents/{doc_id}/preview"
        
    encoded_url = urllib.parse.quote(public_url, safe="")
    
    if "XLS" in file_type or "CSV" in file_type or "SHEET" in file_type:
        google_url = f"https://docs.google.com/viewer?url={encoded_url}&embedded=true"
        office_url = f"https://view.officeapps.live.com/op/view.aspx?src={encoded_url}"
        direct_edit_url = editor_path
    else:
        google_url = f"https://docs.google.com/viewer?url={encoded_url}&embedded=true"
        office_url = f"https://view.officeapps.live.com/op/view.aspx?src={encoded_url}"
        direct_edit_url = editor_path
        
    return {
        "success": True,
        "data": {
            "live_url": editor_path,
            "editor_url": editor_path,
            "collaborative_url": editor_path,
            "is_native_editor": True,
            "google_viewer_url": google_url,
            "office_viewer_url": office_url,
            "collaborative_create_url": direct_edit_url,
            "file_type": file_type,
            "file_name": file_name,
        }
    }


# ============================================================================
# COLLABORATIVE LIVE EDITOR & MULTI-USER REAL-TIME ENGINE
# ============================================================================

async def _hydrate_restored_version_snapshot(doc_id: str, restored: dict) -> None:
    """Hydrate user_documents.content from compressed external snapshot on version restore."""
    snap_key = restored.get("snapshot_storage_key")
    if not snap_key:
        return
    try:
        from app.services.snapshot_store import load_text_snapshot
        hydrated = await asyncio.to_thread(load_text_snapshot, snap_key)
        if hydrated is not None:
            await call_sp("sp_hydrate_restored_document_content", "%s::UUID, %s", (doc_id, hydrated))
    except Exception as exc:
        logger.warning(f"Failed to hydrate snapshot {snap_key} for doc {doc_id}: {exc}")


async def _save_room_to_database(room, user: dict, force_version: bool = False) -> dict:
    """Commit live room state with SHA-256 dedupe, 60s autosave coalescing & offloaded snapshots."""
    from datetime import timezone as _tz
    from app.services.snapshot_store import compute_payload_sha256, offload_text_snapshot

    doc_id = room.doc_id
    institute_id = room.institute_id
    doc = room.doc_metadata

    ft = (doc.get("file_type") or "").upper()
    ext = "pptx" if "PPT" in ft else ("docx" if "DOC" in ft else ("csv" if "CSV" in ft else ("txt" if "TXT" in ft else "xlsx")))

    # Monotonic version number across restores so historical versions are never overwritten
    curr_ver = doc.get("version_number") or 1
    if isinstance(curr_ver, str):
        try:
            curr_ver = int(curr_ver.lstrip("vV").split(".")[0])
        except Exception:
            curr_ver = 1

    payload_sha256 = compute_payload_sha256(room.data)
    latest_meta = None
    try:
        latest_meta = await call_sp("fn_get_latest_document_version_meta", "%s::UUID", (doc_id,))
    except Exception:
        latest_meta = None

    last_in_mem_sha = doc.get("_last_saved_sha256")
    last_db_sha = latest_meta.get("snapshot_sha256") if isinstance(latest_meta, dict) else None
    if (last_in_mem_sha and last_in_mem_sha == payload_sha256) or (last_db_sha and last_db_sha == payload_sha256):
        room.dirty = False
        doc["_last_saved_sha256"] = payload_sha256
        latest_ver = int((latest_meta or {}).get("version_number") or curr_ver)
        latest_sz = int((latest_meta or {}).get("file_size") or doc.get("file_size") or 0)
        return {
            "success": True,
            "deduplicated": True,
            "version_number": f"v{latest_ver}.0",
            "version": latest_ver,
            "file_size": latest_sz,
        }

    coalesce_version_id = None
    coalesce_ver_num = None
    if not force_version and isinstance(latest_meta, dict) and latest_meta.get("id") and latest_meta.get("created_at"):
        try:
            raw_ts = str(latest_meta["created_at"]).replace("Z", "+00:00")
            created_dt = datetime.fromisoformat(raw_ts)
            if created_dt.tzinfo is None:
                created_dt = created_dt.replace(tzinfo=_tz.utc)
            if (datetime.now(_tz.utc) - created_dt).total_seconds() < 60.0:
                coalesce_version_id = str(latest_meta["id"])
                coalesce_ver_num = int(latest_meta.get("version_number") or curr_ver)
        except Exception:
            coalesce_version_id = None

    if coalesce_version_id and coalesce_ver_num is not None:
        new_ver = coalesce_ver_num
        version_id = coalesce_version_id
        version_display = f"v{new_ver}.0"
        storage_path = (latest_meta.get("storage_path") or f"assets/documents/{institute_id}/{doc_id}_v{new_ver}_{version_id[:8]}.{ext}")
    else:
        ver_res = await call_sp(
            "fn_next_document_version_number",
            "%s::UUID, %s::INTEGER",
            (doc_id, int(curr_ver)),
        ) or {}
        new_ver = int(ver_res.get("next_version") or (int(curr_ver) + 1))
        version_display = f"v{new_ver}.0"
        version_id = str(uuid.uuid4())
        storage_path = f"assets/documents/{institute_id}/{doc_id}_v{new_ver}_{version_id[:8]}.{ext}"

    file_path = os.path.join(os.getcwd(), storage_path)
    os.makedirs(os.path.dirname(file_path), exist_ok=True)

    file_size, checksum = await asyncio.to_thread(
        save_sheets_to_disk,
        file_path,
        ft or "DOCX",
        room.data,
        doc.get("title") or "Document",
    )

    safe_name = doc.get("file_name") or f"{doc.get('title')}.{ext}"
    raw_user_id = user.get("id")
    try:
        uuid.UUID(str(raw_user_id))
        user_id = str(raw_user_id)
    except Exception:
        user_id = str(doc.get("owner_id") or "5198c4b0-f1cb-45db-9649-41688d0438ba")
    user_name = user.get("full_name") or user.get("name") or "User"

    version_file_url = f"/api/documents/{doc_id}/download"
    saved_mime = doc.get("mime_type") or "application/octet-stream"

    global _SUPABASE_STORAGE_DISABLED_UNTIL
    if (
        os.environ.get("TESTING") != "1"
        and _sys_time.time() >= _SUPABASE_STORAGE_DISABLED_UNTIL
        and settings.SUPABASE_URL
        and settings.SUPABASE_SERVICE_ROLE_KEY
    ):
        sb_path = f"documents/{institute_id}/{user_id}/{doc_id}_v{new_ver}_{version_id[:8]}.{ext}"
        sb_url = f"{settings.SUPABASE_URL.rstrip('/')}/storage/v1/object/{sb_path}"

        async def _bg_mirror_version() -> None:
            try:
                def _read_bytes() -> bytes:
                    with open(file_path, "rb") as _vf:
                        return _vf.read()

                _vbytes = await asyncio.to_thread(_read_bytes)
                async with httpx.AsyncClient(timeout=5.0) as _cli:
                    await _cli.post(
                        sb_url,
                        headers={
                            "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
                            "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
                            "Content-Type": saved_mime,
                            "x-upsert": "true",
                        },
                        content=_vbytes,
                    )
            except Exception:
                pass

        try:
            asyncio.create_task(_bg_mirror_version())
        except Exception:
            pass

    saved_content = room.data.get("content") if isinstance(room.data, dict) else None
    saved_content_str = saved_content if isinstance(saved_content, str) else (
        json.dumps(saved_content, ensure_ascii=False) if saved_content is not None else None
    )
    snap_key, _content_sha, snap_gz_bytes = await asyncio.to_thread(
        offload_text_snapshot, "collab", doc_id, version_id, saved_content_str
    )

    if coalesce_version_id and coalesce_ver_num is not None:
        await call_sp(
            "sp_upsert_recent_collab_autosave_version",
            "%s::UUID, %s::UUID, %s::BIGINT, %s, %s, %s, %s::UUID, %s, %s, %s, %s::INTEGER",
            (
                doc_id,
                version_id,
                file_size,
                storage_path,
                checksum,
                f"Collaborative edit saved by {user_name}",
                user_id or None,
                saved_content,
                snap_key,
                payload_sha256,
                snap_gz_bytes,
            ),
        )
    else:
        await call_sp(
            "sp_save_collaborative_document_version",
            "%s::UUID, %s::UUID, %s::INTEGER, %s, %s, %s::BIGINT, %s, %s, %s, %s, %s::UUID, %s, %s, %s, %s::INTEGER",
            (
                doc_id,
                version_id,
                new_ver,
                version_file_url,
                safe_name,
                file_size,
                saved_mime,
                storage_path,
                checksum,
                f"Collaborative edit saved by {user_name}",
                user_id or None,
                saved_content,
                snap_key,
                payload_sha256,
                snap_gz_bytes,
            ),
        )

    doc["_last_saved_sha256"] = payload_sha256

    try:
        asyncio.create_task(
            log_document_activity(
                institute_id=institute_id,
                document_id=doc_id,
                user_id=user_id,
                action="edit_collaborative",
                action_details={"version": new_ver, "saved_by": user_name},
            )
        )
    except Exception:
        pass

    room.doc_metadata["version_number"] = new_ver
    room.doc_metadata["storage_path"] = storage_path
    room.doc_metadata["_loaded_storage_path"] = storage_path
    room.doc_metadata["file_url"] = version_file_url
    room.file_path = file_path
    room.dirty = False
    return {"success": True, "version_number": version_display, "version": new_ver, "file_size": file_size}


_DOC_ACCESS_CACHE: Dict[str, Tuple[float, Tuple[Optional[dict], Optional[dict], bool, str, str]]] = {}


def _doc_access_cache_key(doc_id: str, extracted_token: Optional[str], allow_public_share: bool) -> Optional[str]:
    if not extracted_token:
        return None
    tok_sig = hashlib.sha256(extracted_token.encode("utf-8", errors="ignore")).hexdigest()[:24]
    return f"{doc_id}|{tok_sig}|{1 if allow_public_share else 0}"


async def resolve_document_user_and_access(
    doc_id: str,
    request: Optional[Request] = None,
    token: Optional[str] = None,
    allow_public_share: bool = True
) -> Tuple[Optional[dict], Optional[dict], bool, str, str]:
    """
    Authoritative access resolution for collaborative document viewing and editing.
    Returns: (user, doc, can_edit, access_level, denial_reason)
    access_level is one of:
      - 'owner', 'admin', 'editor' (can_edit = True)
      - 'viewer' (can_edit = False)
      - 'unauthorized', 'forbidden_institute', 'forbidden_no_access', 'not_found' (can_edit = False, access denied)
    """
    extracted_token = token
    if not extracted_token and request:
        extracted_token = request.query_params.get("token") or request.query_params.get("access_token")
        if not extracted_token:
            auth_header = request.headers.get("Authorization") or ""
            if auth_header.startswith("Bearer "):
                extracted_token = auth_header[7:].strip()
        if not extracted_token:
            extracted_token = request.cookies.get("access_token") or request.cookies.get("auth_token")

    has_overrides = bool(request and hasattr(request, "app") and getattr(request.app, "dependency_overrides", None))
    cache_k = None
    if os.environ.get("TESTING") != "1" and not has_overrides:
        cache_k = _doc_access_cache_key(str(doc_id), extracted_token, allow_public_share)
        if cache_k:
            hit = _DOC_ACCESS_CACHE.get(cache_k)
            if hit and (_sys_time.monotonic() - hit[0]) < 8.0:
                u_cached, d_cached, ce_cached, al_cached, dr_cached = hit[1]
                return (
                    dict(u_cached) if u_cached else None,
                    dict(d_cached) if d_cached else None,
                    ce_cached,
                    al_cached,
                    dr_cached,
                )

    user = None
    if request:
        try:
            if hasattr(request, "app") and get_current_user in getattr(request.app, "dependency_overrides", {}):
                override = request.app.dependency_overrides[get_current_user]
                user = override() if callable(override) else override
            else:
                user = await get_current_user_optional(request)
        except Exception:
            user = None

    if not user and extracted_token:
        try:
            payload = None
            try:
                from app.middleware.jwt_cache import get_cached_payload
                payload = await get_cached_payload(extracted_token)
            except Exception:
                payload = None

            if not payload:
                try:
                    from app.services.central_identity_service import decode_central_token
                    payload = decode_central_token(extracted_token)
                except Exception:
                    payload = None
            if payload and payload.get("mfa_pending"):
                payload = None
            if payload:
                user_id = str(payload.get("sub") or payload.get("user_id"))
                sid = payload.get("sid")
                jti = payload.get("jti")
                if sid:
                    s_rows = await exec_sql(
                        "SELECT is_revoked, expires_at FROM public.central_sessions WHERE id = %s::uuid LIMIT 1;",
                        (str(sid),),
                    )
                    if s_rows and (s_rows[0]["is_revoked"] or s_rows[0]["expires_at"] < datetime.now(timezone.utc)):
                        payload = None
                elif jti:
                    s_rows = await exec_sql(
                        "SELECT is_revoked, expires_at FROM public.central_sessions WHERE id = %s::uuid LIMIT 1;",
                        (str(jti),),
                    )
                    if s_rows and (s_rows[0]["is_revoked"] or s_rows[0]["expires_at"] < datetime.now(timezone.utc)):
                        payload = None
            if payload:
                user_id = str(payload.get("sub") or payload.get("user_id"))
                p_rows = await exec_sql("SELECT id, institute_id, role, full_name, email FROM profiles WHERE id = %s;", (user_id,))
                if p_rows:
                    user = dict(p_rows[0])
                    user["id"] = str(user["id"])
                    if payload.get("is_company_owner"):
                        user["is_company_owner"] = True
                    if payload.get("is_platform_owner"):
                        user["is_platform_owner"] = True
                    if payload.get("is_partner_owner"):
                        user["is_partner_owner"] = True
                else:
                    user = {
                        "id": user_id,
                        "full_name": payload.get("user_metadata", {}).get("full_name") or payload.get("full_name") or payload.get("name") or "Collaborator",
                        "role": payload.get("role") or "User",
                        "institute_id": payload.get("institute_id") or payload.get("org_id") or "",
                        "email": payload.get("email") or "",
                        "is_company_owner": bool(payload.get("is_company_owner")),
                        "is_platform_owner": bool(payload.get("is_platform_owner")),
                        "is_partner_owner": bool(payload.get("is_partner_owner")),
                    }
        except Exception as e:
            logger.debug(f"Collab token decode: {e}")

    try:
        doc_id = str(uuid.UUID(str(doc_id)))
    except (ValueError, TypeError):
        return (user, None, False, "not_found", "The requested document was not found or has been moved to trash.")

    # Fetch document
    d_res = await exec_sql("SELECT * FROM user_documents WHERE id = %s::uuid AND (is_deleted IS NULL OR is_deleted = false);", (doc_id,))
    if not d_res:
        return (user, None, False, "not_found", "The requested document was not found or has been moved to trash.")
    doc = dict(d_res[0])
    doc_institute_id = str(doc.get("institute_id") or "")

    # Unauthenticated handling
    if not user:
        if allow_public_share and extracted_token:
            share_res = await exec_sql(
                "SELECT * FROM document_shares WHERE document_id = %s AND access_token = %s AND (expiry_date IS NULL OR expiry_date > NOW());",
                (doc_id, extracted_token)
            )
            if share_res:
                share = share_res[0]
                perm = (share.get("permission_level") or "Viewer").lower()
                is_ed = perm in ("editor", "manager", "edit", "write")
                acc_lvl = "editor" if is_ed else ("commenter" if perm in ("commenter", "comment") else "viewer")
                guest_user = {
                    "id": f"guest_{str(uuid.uuid4())[:8]}",
                    "full_name": "Shared Guest User",
                    "role": "Guest",
                    "institute_id": doc_institute_id
                }
                return (guest_user, doc, is_ed, acc_lvl, "")
        return (None, doc, False, "unauthorized", "You must sign in to your EduSHAMIIT institute account to view or edit this document.")

    from app.middleware.auth import is_cross_institution_caller
    user_institute_id = str(user.get("effective_institute_id") or user.get("institute_id") or "")
    user_id = str(user.get("id") or "")
    is_cross_inst = is_cross_institution_caller(user)

    # Multi-tenant institute isolation
    if not is_cross_inst:
        if doc_institute_id and user_institute_id and doc_institute_id != user_institute_id:
            return (user, doc, False, "forbidden_institute", "This document belongs to another educational institution. Cross-institute access is prohibited under EduSHAMIIT Data Isolation protocols.")

    target_institute = doc_institute_id or user_institute_id
    acc_res = await exec_sql(
        "SELECT * FROM public.fn_document_user_access(%s, %s::uuid, %s::uuid);",
        (target_institute, doc_id, user_id),
    )
    acc = acc_res[0] if acc_res else None
    if acc and acc.get("can_access"):
        perm_level = (acc.get("permission_level") or "Viewer").lower()
        if acc.get("is_owner"):
            res_tuple = (user, doc, True, "owner", "")
        elif perm_level in ("manager", "editor", "edit", "write"):
            res_tuple = (user, doc, True, "editor", "")
        elif perm_level in ("commenter", "comment"):
            res_tuple = (user, doc, False, "commenter", "")
        else:
            res_tuple = (user, doc, False, "viewer", "")
        if cache_k:
            if len(_DOC_ACCESS_CACHE) >= 512:
                _DOC_ACCESS_CACHE.clear()
            _DOC_ACCESS_CACHE[cache_k] = (_sys_time.monotonic(), res_tuple)
        return res_tuple

    return (user, doc, False, "forbidden_no_access", "You do not have permission to access this document. Please request access from the document owner.")


@router.get("/{doc_id}/editor", response_class=HTMLResponse)
async def open_collaborative_editor(
    doc_id: str,
    request: Request,
    token: Optional[str] = Query(None)
):
    """
    Interactive in-browser collaborative spreadsheet, document, and presentation editor.
    Enforces strict Institute Isolation, Role-Based Access Control, and View-Only vs Edit permissions.
    """
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(
        doc_id=doc_id, request=request, token=token
    )

    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        status_code = 401 if access_level == "unauthorized" else 403
        title = "Authentication Required" if access_level == "unauthorized" else "Access Restricted"
        return HTMLResponse(content=render_access_denied_html(title, denial_reason, status_code), status_code=status_code)

    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")

    institute_id = str(doc.get("institute_id") or user.get("institute_id") or "")
    if not institute_id:
        raise HTTPException(status_code=403, detail="Institute context required")
    room = await collab_hub.get_or_create_room(doc_id, institute_id, doc)

    # Log viewing activity
    await log_document_activity(
        institute_id=institute_id,
        document_id=doc_id,
        user_id=user["id"],
        action="open_editor",
        action_details={"title": doc["title"], "access_level": access_level, "can_edit": can_edit},
    )

    effective_token = token or ""
    if not effective_token:
        effective_token = request.query_params.get("token") or request.query_params.get("access_token") or ""
        if not effective_token:
            ah = request.headers.get("Authorization") or ""
            if ah.startswith("Bearer "):
                effective_token = ah[7:].strip()
        if not effective_token:
            effective_token = request.cookies.get("access_token") or request.cookies.get("auth_token") or ""

    html = render_collaborative_editor_html(
        doc=doc,
        initial_data=room.data,
        current_user=user,
        token=effective_token,
        can_edit=can_edit,
        access_level=access_level
    )
    return HTMLResponse(content=html, status_code=200)


@router.get("/{doc_id}/collab/data")
async def get_collab_data(doc_id: str, request: Request):
    """Fetch current structured sheet data, version, and active collaborators."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")

    institute_id = str(doc.get("institute_id") or (user.get("institute_id") if user else "") or "")
    if not institute_id:
        raise HTTPException(status_code=403, detail="Institute context required")
    room = await collab_hub.get_or_create_room(doc_id, institute_id, doc)
    return {
        "success": True,
        "doc": {
            "id": doc_id,
            "title": doc.get("title"),
            "file_name": doc.get("file_name"),
            "file_type": doc.get("file_type"),
            "version_number": room.doc_metadata.get("version_number") or doc.get("version_number"),
            "can_edit": can_edit,
            "access_level": access_level
        },
        "data": room.data,
        "version": room.version,
        "users": list(room.users.values())
    }


@router.post("/{doc_id}/collab/edit")
async def post_collab_edit(doc_id: str, payload: dict, request: Request):
    """Apply a live edit (spreadsheet cell, word content, or presentation slide), increment version, and broadcast."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not can_edit:
        raise HTTPException(
            status_code=403,
            detail="Permission Denied: You have view-only access to this document. Editing is disabled."
        )
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")

    institute_id = str(doc.get("institute_id") or (user.get("institute_id") if user else "") or "")
    if not institute_id:
        raise HTTPException(status_code=403, detail="Institute context required")
    room = await collab_hub.get_or_create_room(doc_id, institute_id, doc)

    edit_type = payload.get("type") or room.data.get("type")
    if edit_type == "document" or "content" in payload:
        content = payload.get("content", "")
        event = room.apply_content_edit(content, user)
    elif edit_type == "presentation" or "action" in payload or "slides" in payload:
        action = payload.get("action", "update_slide")
        event = room.apply_presentation_edit(action, payload, user)
    else:
        sheet_idx = int(payload.get("sheet", 0))
        row = int(payload.get("row", 0))
        col = int(payload.get("col", 0))
        val = str(payload.get("value", ""))
        event = room.apply_cell_edit(sheet_idx, row, col, val, user)

    await room.broadcast(event)
    return {"success": True, "version": room.version, "event": event}


@router.post("/{doc_id}/collab/save")
async def post_collab_save(doc_id: str, request: Request, payload: Optional[dict] = None):
    """Commit document changes to disk and database version history."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not can_edit:
        raise HTTPException(
            status_code=403,
            detail="Permission Denied: You have view-only access to this document. Saving versions is disabled."
        )
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")

    institute_id = str(doc.get("institute_id") or (user.get("institute_id") if user else "") or "")
    if not institute_id:
        raise HTTPException(status_code=403, detail="Institute context required")
    room = await collab_hub.get_or_create_room(doc_id, institute_id, doc)
    
    if payload:
        if payload.get("sheets"):
            room.data["sheets"] = payload["sheets"]
        if payload.get("content") is not None:
            room.data["content"] = payload["content"]
        if payload.get("slides") is not None:
            room.data["slides"] = payload["slides"]
        
    res = await _save_room_to_database(room, user, force_version=True)
    await room.broadcast({
        "type": "saved",
        "version": res["version"],
        "timestamp": datetime.utcnow().strftime("%H:%M:%S"),
        "saved_by": user.get("full_name") or user.get("name") or "User"
    })
    return res


@router.get("/{doc_id}/collab/poll")
async def poll_collab_events(doc_id: str, request: Request, since_version: int = Query(0)):
    """HTTP polling fallback for real-time events and presence updates."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")
    room = collab_hub.get_room(doc_id)
    if not room:
        return {"success": True, "events": [], "version": 0, "users": []}
    new_events = [e for e in room.events_history if e.get("_version", 0) > since_version]
    return {
        "success": True,
        "events": new_events,
        "version": room.version,
        "users": list(room.users.values())
    }


@router.get("/{doc_id}/collab/collaborators")
async def get_collab_collaborators(doc_id: str, request: Request):
    """List currently active collaborators editing this document."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")
    room = collab_hub.get_room(doc_id)
    users = list(room.users.values()) if room else []
    return {"success": True, "count": len(users), "collaborators": users}


@router.get("/{doc_id}/collab/info")
async def get_collab_info(doc_id: str, request: Request, token: Optional[str] = Query(None)):
    """Return file metadata & current user's effective access level inside the workspace."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request, token=token)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")

    owner_id = doc.get("owner_id") or doc.get("created_by")
    author_name = "Organization Member"
    if owner_id:
        try:
            p_rows = await exec_sql("SELECT full_name FROM profiles WHERE id = %s::uuid LIMIT 1;", (str(owner_id),))
            if p_rows and p_rows[0].get("full_name"):
                author_name = p_rows[0]["full_name"]
        except Exception:
            pass

    return {
        "success": True,
        "id": str(doc.get("id")),
        "title": doc.get("title") or doc.get("file_name"),
        "file_name": doc.get("file_name"),
        "file_type": doc.get("file_type"),
        "mime_type": doc.get("mime_type"),
        "file_size_bytes": int(doc.get("file_size") or 0),
        "version_number": doc.get("version_number") or 1,
        "approval_status": doc.get("approval_status") or "approved",
        "access_level": access_level,
        "can_edit": can_edit,
        "author_name": author_name,
        "description": doc.get("description") or "",
        "updated_at": str(doc.get("updated_at") or ""),
    }


def _normalize_comment_row(c: dict) -> dict:
    item = dict(c or {})
    item["comment_text"] = item.get("comment_text") or item.get("content") or ""
    item["quote_text"] = item.get("quote_text") or item.get("anchor_quote") or ""
    return item


@router.get("/{doc_id}/collab/comments")
async def get_collab_comments(doc_id: str, request: Request, token: Optional[str] = Query(None)):
    """List inline review comments for a document using stored procedure."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request, token=token)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")

    target_institute = str(doc.get("institute_id") or (user.get("institute_id") if user else "") or "")
    res = await exec_sql(
        "SELECT public.fn_doc_list_comments(%s::uuid, %s) AS comments;",
        (doc_id, target_institute),
    )
    raw_comments = (res[0].get("comments") if res else None) or []
    if isinstance(raw_comments, str):
        import json as _json
        raw_comments = _json.loads(raw_comments)
    return {"success": True, "comments": [_normalize_comment_row(c) for c in raw_comments]}


@router.post("/{doc_id}/collab/comments")
async def post_collab_comment(doc_id: str, payload: dict, request: Request, token: Optional[str] = Query(None)):
    """Add a review comment to a document (Commenter, Editor, or Owner)."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request, token=token)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not can_edit and access_level not in ("owner", "editor", "commenter"):
        raise HTTPException(status_code=403, detail="View-only access cannot post comments.")
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")

    text = str(payload.get("comment_text") or payload.get("content") or "").strip()
    quote = str(payload.get("quote_text") or payload.get("anchor_quote") or "").strip()
    if not text:
        raise HTTPException(status_code=400, detail="Comment text is required")

    target_institute = str(doc.get("institute_id") or (user.get("institute_id") if user else "") or "")
    raw_uid = str((user or {}).get("id") or "")
    actor_uuid = None
    try:
        actor_uuid = str(uuid.UUID(raw_uid))
    except Exception:
        actor_uuid = None
    author_name = (user or {}).get("full_name") or (user or {}).get("name") or "Collaborator"
    author_role = (user or {}).get("role") or "User"

    res = await exec_sql(
        "SELECT public.fn_doc_add_comment(%s::uuid, %s, %s::uuid, %s, %s, %s, %s) AS result;",
        (doc_id, target_institute, actor_uuid, author_name, author_role, text, quote),
    )
    out = (res[0].get("result") if res else None) or {}
    if isinstance(out, str):
        import json as _json
        out = _json.loads(out)
    if not out.get("success"):
        raise HTTPException(status_code=400, detail=out.get("error") or "Failed to post comment")
    return {"success": True, "comment": _normalize_comment_row(out.get("comment") or {})}


@router.patch("/{doc_id}/collab/comments/{comment_id}/resolve")
async def patch_collab_resolve_comment(doc_id: str, comment_id: str, payload: dict, request: Request, token: Optional[str] = Query(None)):
    """Resolve or reopen a document comment using stored procedure."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request, token=token)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not can_edit and access_level not in ("owner", "editor", "commenter"):
        raise HTTPException(status_code=403, detail="View-only access cannot resolve comments.")
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")

    target_institute = str(doc.get("institute_id") or (user.get("institute_id") if user else "") or "")
    raw_uid = str((user or {}).get("id") or "")
    actor_uuid = None
    try:
        actor_uuid = str(uuid.UUID(raw_uid))
    except Exception:
        actor_uuid = None
    resolved_val = bool(payload.get("resolved", True))

    res = await exec_sql(
        "SELECT public.fn_doc_resolve_comment(%s::uuid, %s::uuid, %s, %s::uuid, %s) AS result;",
        (_clean_uuid_or_none(comment_id, "comment_id"), doc_id, target_institute, actor_uuid, resolved_val),
    )
    out = (res[0].get("result") if res else None) or {}
    if isinstance(out, str):
        import json as _json
        out = _json.loads(out)
    if not out.get("success"):
        raise HTTPException(status_code=404, detail=out.get("error") or "Comment not found")
    return {"success": True, "comment": _normalize_comment_row(out.get("comment") or {})}


@router.get("/{doc_id}/collab/versions")
async def get_collab_versions(doc_id: str, request: Request, token: Optional[str] = Query(None)):
    """List saved versions inside the collaborative studio."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request, token=token)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")

    rows = await exec_sql("""
        SELECT v.id::text AS id, v.version_number, v.file_name, v.file_size, v.change_summary AS change_notes,
               v.created_at, COALESCE(p.full_name, 'Collaborator') AS created_by_name
        FROM document_versions v
        LEFT JOIN profiles p ON p.id = v.uploaded_by_id
        WHERE v.document_id = %s::uuid
        ORDER BY v.version_number DESC;
    """, (doc_id,))
    return {"success": True, "versions": [_serialize_datetime(r) for r in rows]}


@router.post("/{doc_id}/collab/versions/{version_id}/restore")
async def post_collab_restore_version(doc_id: str, version_id: str, request: Request, token: Optional[str] = Query(None)):
    """Restore a historical document version directly from the collaborative studio."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request, token=token)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not can_edit:
        raise HTTPException(status_code=403, detail="Only Editors or Owners can restore document versions.")
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")

    clean_vid = _clean_uuid_or_none(version_id, "version_id")
    target_institute = str(doc.get("institute_id") or "")
    actor_id = str((user or {}).get("id") or "")
    restored = await call_sp(
        "sp_restore_document_version",
        "%s::UUID, %s::UUID, %s::UUID, %s",
        (doc_id, clean_vid, actor_id or None, None),
    ) or {}
    if not restored.get("success"):
        raise HTTPException(status_code=404, detail=restored.get("error") or "Version not found")
    await _hydrate_restored_version_snapshot(doc_id, restored)
    restored_ver_num = restored.get("version_number")
    await collab_hub.invalidate_room(doc_id, restored_version=restored_ver_num)
    await log_document_activity(
        institute_id=target_institute,
        document_id=doc_id,
        user_id=actor_id,
        action="version_restore",
        action_details={"restored_version": restored_ver_num},
    )
    return {"success": True, "version_number": restored_ver_num}


@router.get("/{doc_id}/collab/shares")
async def get_collab_shares(doc_id: str, request: Request, token: Optional[str] = Query(None)):
    """List current shares and public links from inside the collaborative studio."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request, token=token)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")

    target_institute = str(doc.get("institute_id") or "")
    rows = await exec_sql("""
        SELECT s.id::text AS id, s.share_type, s.target_id, s.target_name, s.permission_level,
               s.access_token, s.created_at, p.full_name AS shared_by_name
        FROM document_shares s
        LEFT JOIN profiles p ON p.id = s.shared_by_id
        WHERE s.document_id = %s::uuid AND s.institute_id = %s
        ORDER BY s.created_at DESC;
    """, (doc_id, target_institute))
    base = str(request.base_url).rstrip("/")
    shares_out = []
    for r in rows:
        item = _serialize_datetime(r)
        is_pub = (r.get("share_type") == "public")
        item["is_public"] = is_pub
        if not can_edit and r.get("access_token") and r.get("access_token") != token:
            item.pop("access_token", None)
        elif r.get("access_token"):
            item["share_url"] = f"{base}/api/documents/{doc_id}/editor?token={urllib.parse.quote(str(r['access_token']))}"
        item["shared_with_name"] = r.get("target_name") or ("Anyone with Link" if is_pub else r.get("target_id"))
        item["shared_with_role"] = r.get("share_type")
        shares_out.append(item)
    return {"success": True, "shares": shares_out}


@router.post("/{doc_id}/collab/share")
async def post_collab_share(doc_id: str, payload: dict, request: Request, token: Optional[str] = Query(None)):
    """Create a share invitation or public link directly from the collaborative studio."""
    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, request=request, token=token)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not can_edit and access_level != "owner":
        raise HTTPException(status_code=403, detail="Only Owners or Editors can create share links.")
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")

    target_institute = str(doc.get("institute_id") or "")
    actor_id = str((user or {}).get("id") or "")
    perm_level = str(payload.get("permission_level") or "Viewer").strip().title()
    if _perm_rank(perm_level) == 0:
        raise HTTPException(status_code=400, detail="Invalid permission_level")

    email = str(payload.get("email") or "").strip()
    is_public = bool(payload.get("is_public", not bool(email)))
    share_type = "public" if (is_public or not email) else "user"
    target_id = None
    target_name = "Anyone with Link"

    if share_type == "user" and email:
        u_rows = await exec_sql(
            "SELECT id, full_name FROM profiles WHERE LOWER(email) = LOWER(%s) LIMIT 1;",
            (email,),
        )
        if not u_rows:
            raise HTTPException(status_code=404, detail=f"No registered user found for {email}. Leave email empty to generate a public link instead.")
        target_id = str(u_rows[0]["id"])
        target_name = u_rows[0].get("full_name") or email

    share_id = str(uuid.uuid4())
    access_token = str(uuid.uuid4()) if share_type == "public" else None
    await exec_sql("""
        INSERT INTO document_shares (
            id, document_id, institute_id, shared_by_id, share_type, target_id, target_name,
            permission_level, allow_download, allow_print, access_token, message
        ) VALUES (%s, %s::uuid, %s, %s::uuid, %s, %s, %s, %s, TRUE, TRUE, %s, %s);
    """, (share_id, doc_id, target_institute, actor_id, share_type, target_id, target_name, perm_level, access_token, "Shared from workspace"), fetch=False)

    base = str(request.base_url).rstrip("/")
    share_url = f"{base}/api/documents/{doc_id}/editor?token={urllib.parse.quote(access_token)}" if access_token else f"{base}/api/documents/{doc_id}/editor"
    return {"success": True, "share_id": share_id, "share_url": share_url}


async def handle_collab_websocket(websocket: WebSocket, doc_id: str):
    """Shared WebSocket session handler for live multi-user editing with strict RBAC enforcement."""
    token = websocket.query_params.get("token")
    client_id = websocket.query_params.get("client_id")
    client_name = websocket.query_params.get("name")

    user, doc, can_edit, access_level, denial_reason = await resolve_document_user_and_access(doc_id=doc_id, token=token)
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access") or not doc or not user:
        await websocket.close(code=4403)
        return

    await websocket.accept()

    institute_id = str(doc.get("institute_id") or (user.get("institute_id") if user else "") or "")
    if not institute_id:
        await websocket.close(code=4403)
        return
    room = await collab_hub.get_or_create_room(doc_id, institute_id, doc)

    conn_id = str(uuid.uuid4())[:8]
    user_info = await room.add_connection(conn_id, user, websocket)
    user_info["can_edit"] = can_edit
    user_info["access_level"] = access_level

    # Send initial room state and existing active participants to the client
    await websocket.send_json({
        "type": "init",
        "doc": {
            "id": doc_id,
            "title": doc.get("title"),
            "file_name": doc.get("file_name"),
            "file_type": doc.get("file_type"),
            "version_number": doc.get("version_number"),
            "can_edit": can_edit,
            "access_level": access_level
        },
        "data": room.data,
        "version": room.version,
        "my_user": user_info,
        "users": list(room.users.values())
    })

    try:
        while True:
            msg = await websocket.receive_json()
            mtype = msg.get("type")

            # Check edit permission for mutating message types
            if mtype in ("content_edit", "presentation_edit", "cell_edit", "structure_change", "save") and not can_edit:
                await websocket.send_json({
                    "type": "error",
                    "error": "PERMISSION_DENIED",
                    "message": "Permission Denied: You have view-only access to this document."
                })
                continue

            if mtype == "join":
                client_user = msg.get("user")
                if isinstance(client_user, dict):
                    # Identity (`id`, `role`) is pinned strictly from the verified JWT/user record
                    display_name = client_user.get("name") or client_user.get("full_name")
                    if display_name and not user_info.get("name"):
                        user_info["name"] = str(display_name)[:120]
                await room.broadcast({
                    "type": "user_joined",
                    "user": user_info,
                    "total_users": len(room.users),
                    "users": list(room.users.values())
                })

            elif mtype in ("cursor", "cursor_move"):
                user_info["cursor"] = {
                    "sheet": msg.get("sheet", 0),
                    "row": msg.get("row", 0),
                    "col": msg.get("col", 0),
                    "cursor_pos": msg.get("cursor_pos", 0)
                }
                await room.broadcast({
                    "type": "cursor_update",
                    "conn_id": conn_id,
                    "user": user_info,
                    "cursor": user_info["cursor"]
                }, exclude_conn_id=conn_id)

            elif mtype == "content_edit":
                content = str(msg.get("content", ""))
                event = room.apply_content_edit(content, user_info)
                event["cursor_pos"] = msg.get("cursor_pos")
                event["conn_id"] = conn_id
                event["author_id"] = user_info["id"]
                event["author_name"] = user_info["name"]
                await room.broadcast(event, exclude_conn_id=conn_id)

            elif mtype == "presentation_edit":
                action = msg.get("action", "update_slide")
                params = msg.get("params") or {}
                if "slides" in msg:
                    params["slides"] = msg["slides"]
                if "slide_idx" in msg:
                    params["slide_idx"] = msg["slide_idx"]
                event = room.apply_presentation_edit(action, params, user_info)
                event["conn_id"] = conn_id
                event["author_id"] = user_info["id"]
                event["author_name"] = user_info["name"]
                event["active_slide"] = msg.get("active_slide", 0)
                await room.broadcast(event, exclude_conn_id=conn_id)

            elif mtype == "cell_edit":
                sheet_idx = int(msg.get("sheet", 0))
                row = int(msg.get("row", 0))
                col = int(msg.get("col", 0))
                val = str(msg.get("value", ""))
                event = room.apply_cell_edit(sheet_idx, row, col, val, user_info)
                await room.broadcast(event, exclude_conn_id=conn_id)

            elif mtype == "structure_change":
                change_type = msg.get("change")
                sheet_idx = int(msg.get("sheet", 0))
                params = {"row": msg.get("row")}
                event = room.apply_structure_change(change_type, sheet_idx, params, user_info)
                await room.broadcast(event, exclude_conn_id=conn_id)

            elif mtype == "save":
                res = await _save_room_to_database(room, user, force_version=bool(msg.get("force_version", False)))
                await room.broadcast({
                    "type": "saved",
                    "version": res["version_number"],
                    "timestamp": datetime.utcnow().strftime("%H:%M:%S"),
                    "saved_by": user_info["name"],
                    "content": room.data.get("content"),
                    "slides": room.data.get("slides")
                })

            elif mtype == "ping":
                await websocket.send_json({"type": "pong", "ts": time.time()})

    except WebSocketDisconnect:
        await room.remove_connection(conn_id)
    except Exception as e:
        logger.warning(f"WebSocket session error: {e}")
        await room.remove_connection(conn_id)


@router.websocket("/{doc_id}/collab/ws")
@router.websocket("/ws/{doc_id}")
async def websocket_document_collab_endpoint(websocket: WebSocket, doc_id: str):
    """Direct WebSocket endpoint for collaborative document editing."""
    await handle_collab_websocket(websocket, doc_id)


# ============================================================================
# DOCUMENTS LIST, FILTERING & TABS
# ============================================================================

@router.get("")
async def list_documents(
    tab: str = Query("all", description="all, my_documents, shared_with_me, recent, starred, trash"),
    folder_id: Optional[str] = Query(None, description="Filter by folder UUID"),
    category: Optional[str] = Query(None, description="Category filter"),
    file_type: Optional[str] = Query(None, description="File type (PDF, DOCX, XLSX, etc.)"),
    department: Optional[str] = Query(None, description="Department filter"),
    owner_id: Optional[str] = Query(None, description="Filter by document owner/author UUID"),
    search: Optional[str] = Query(None, description="Keyword search"),
    approval_status: Optional[str] = Query(None, description="Approval status filter"),
    sort_by: str = Query("created_at", description="name, created_at, file_size, updated_at"),
    sort_order: str = Query("desc", description="asc or desc"),
    page: int = Query(1, ge=1, description="1-based page number"),
    page_size: int = Query(12, ge=1, le=100, description="Items per page"),
    limit: Optional[int] = None,
    offset: Optional[int] = None,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """List documents via single-pass PostgreSQL SP (`fn_documents_list_page`) + Redis caching."""
    from app.services.storage_router import get_document_cache_version
    from app.cache.redis_client import get_cached, set_cached

    user_id = user["id"]
    if limit is not None:
        page_size = max(1, min(int(limit), 100))
    if offset is not None:
        page = (max(0, int(offset)) // page_size) + 1

    clean_fid = None
    if isinstance(folder_id, str) and folder_id.strip():
        clean_fid = _clean_uuid_or_none(folder_id, "folder_id")
        if clean_fid:
            await _require_folder_access(institute_id, clean_fid, user_id, min_rank=1)

    clean_owner = None
    if isinstance(owner_id, str) and owner_id.strip() and owner_id.strip().lower() != "all":
        clean_owner = _clean_uuid_or_none(owner_id, "owner_id")

    ver = await get_document_cache_version(institute_id)
    sig_raw = f"{user_id}|{tab}|{clean_fid}|{category}|{file_type}|{department}|{clean_owner}|{approval_status}|{search}|{sort_by}|{sort_order}|{page}|{page_size}"
    sig_hash = hashlib.sha256(sig_raw.encode("utf-8")).hexdigest()[:24]
    cached = await get_cached(institute_id, f"doc_list_{ver}", sig_hash)
    if isinstance(cached, dict) and cached:
        return {"success": True, "institute_id": institute_id, "data": cached}

    list_block = await call_sp(
        "fn_documents_list_page",
        "%s, %s::UUID, %s, %s::UUID, %s, %s, %s, %s::UUID, %s, %s, %s, %s, %s::INT, %s::INT",
        (
            institute_id, user_id, tab, clean_fid, category, file_type,
            department, clean_owner, approval_status, search, sort_by, sort_order, page, page_size,
        ),
    ) or {}
    items = list_block.get("items") if isinstance(list_block.get("items"), list) else []
    for item in items:
        if not item.get("file_type"):
            item["file_type"] = _detect_file_type(item.get("file_name") or "", item.get("mime_type"))
    cat_counts = {c: 0 for c in ALLOWED_CATEGORIES}
    for k, v in (list_block.get("category_counts") or {}).items():
        cat_counts[str(k).lower()] = int(v or 0)

    payload = {
        "documents": items,
        "items": items,
        "total": int(list_block.get("total") or 0),
        "page": int(list_block.get("page") or page),
        "page_size": int(list_block.get("page_size") or page_size),
        "total_pages": int(list_block.get("total_pages") or 1),
        "category_counts": cat_counts,
    }
    await set_cached(institute_id, f"doc_list_{ver}", payload, sig_hash, ttl=30)
    return {"success": True, "institute_id": institute_id, "data": payload}


# ============================================================================
# UPLOAD, DOWNLOAD & PREVIEW
# ============================================================================

@router.post("/upload")
async def upload_document(
    file: UploadFile = File(...),
    title: str = Form(""),
    description: str = Form(""),
    category: str = Form("my_uploads"),
    folder_id: Optional[str] = Form(None),
    department: str = Form("All"),
    tags: str = Form(""),
    approval_required: bool = Form(False),
    expiry_date: Optional[str] = Form(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """
    Upload a document (PDF, DOCX, XLSX, Images, etc.) with metadata,
    into user's root OR into an owned/Editor-shared folder for multi-user collaboration.
    """
    user_id = user["id"]
    clean_folder_id = _clean_uuid_or_none(folder_id, "folder_id")
    if clean_folder_id:
        # Must own the folder OR have Editor/Manager share access to upload into it!
        await _require_folder_access(institute_id, clean_folder_id, user_id, min_rank=3)

    # Chunked stream read bounded at 50 MB to prevent memory exhaustion
    max_upload_bytes = 50 * 1024 * 1024
    chunks = []
    file_size = 0
    while True:
        chunk = await file.read(1024 * 1024)
        if not chunk:
            break
        file_size += len(chunk)
        if file_size > max_upload_bytes:
            raise HTTPException(status_code=413, detail="File too large (maximum size is 50 MB)")
        chunks.append(chunk)
    file_bytes = b"".join(chunks)
    if file_size == 0:
        raise HTTPException(status_code=400, detail="Uploaded file is empty")
    await ensure_quota_available(institute_id, "limit.max_storage_mb", file_size / (1024.0 * 1024.0))

    safe_name = os.path.basename(file.filename or "document")
    extension = safe_name.rsplit(".", 1)[-1].lower() if "." in safe_name else "bin"
    _ALLOWED_DOC_EXTS = {
        "pdf", "doc", "docx", "xls", "xlsx", "csv", "ppt", "pptx", "txt", "md",
        "png", "jpg", "jpeg", "webp", "gif", "zip", "json", "mp3", "wav", "mp4",
    }
    if extension not in _ALLOWED_DOC_EXTS:
        raise HTTPException(status_code=400, detail=f"Unsupported or unsafe file extension '.{extension}'")
    if extension == "pdf" and not file_bytes[:5] == b"%PDF-":
        raise HTTPException(status_code=400, detail="File header does not match PDF signature")
    if extension == "png" and not file_bytes[:8] == b"\x89PNG\r\n\x1a\n":
        raise HTTPException(status_code=400, detail="File header does not match PNG signature")
    if extension in ("jpg", "jpeg") and not file_bytes[:2] == b"\xff\xd8":
        raise HTTPException(status_code=400, detail="File header does not match JPEG signature")
    from app.services.storage_router import invalidate_document_cache, upload_bytes_to_profile

    file_type = _detect_file_type(safe_name, file.content_type)
    doc_id = str(uuid.uuid4())
    mime = file.content_type or mimetypes.guess_type(safe_name)[0] or "application/octet-stream"

    stored = await upload_bytes_to_profile(
        profile=None,
        institute_id=institute_id,
        doc_id=doc_id,
        ext=extension,
        version_num=1,
        data=file_bytes,
        mime_type=mime,
    )
    checksum = stored["checksum_sha256"]
    storage_path = stored["storage_path"]
    file_url = stored["file_url"] or f"/api/documents/{doc_id}/download"
    storage_driver = stored["driver"]
    storage_profile_id = stored["profile_id"]
    storage_bucket = stored["bucket"]
    remote_key = stored["remote_key"]

    doc_title = title.strip() or safe_name

    # Parse tags from comma-separated string
    parsed_tags = [t.strip() for t in tags.split(",") if t.strip()] if tags else []

    approval_status = "Pending" if approval_required else "Approved"

    # Insert into user_documents (recording both owner_id, created_by, and storage provenance)
    insert_sql = """
        INSERT INTO user_documents (
            id, institute_id, owner_id, created_by, folder_id, title, description, category,
            file_url, file_name, file_size, mime_type, storage_path, department,
            tags, file_type, approval_status, version_number, expiry_date,
            storage_driver, storage_profile_id, storage_bucket, remote_key, checksum_sha256,
            created_at, updated_at
        ) VALUES (
            %s, %s, %s::uuid, %s::uuid, %s, %s, %s, %s,
            %s, %s, %s, %s, %s, %s,
            %s, %s, %s, 1, %s,
            %s, %s::uuid, %s, %s, %s,
            NOW(), NOW()
        ) RETURNING *;
    """
    res = await exec_sql(insert_sql, (
        doc_id, institute_id, user_id, user_id, clean_folder_id, doc_title, description, category,
        file_url, safe_name, file_size, mime, storage_path, department,
        parsed_tags, file_type, approval_status, expiry_date or None,
        storage_driver, storage_profile_id, storage_bucket, remote_key, checksum,
    ))

    # Create Version 1 record in document_versions
    v_id = str(uuid.uuid4())
    v_sql = """
        INSERT INTO document_versions (
            id, document_id, version_number, file_url, file_name, file_size, mime_type, storage_path, checksum,
            change_summary, uploaded_by_id, storage_driver, storage_profile_id, storage_bucket, remote_key
        ) VALUES (%s, %s::uuid, 1, %s, %s, %s, %s, %s, %s, 'Initial version upload', %s::uuid, %s, %s::uuid, %s, %s);
    """
    await exec_sql(
        v_sql,
        (
            v_id, doc_id, file_url, safe_name, file_size, mime, storage_path, checksum,
            user_id, storage_driver, storage_profile_id, storage_bucket, remote_key,
        ),
        fetch=False,
    )

    # If approval required, create document_approvals entry
    if approval_required:
        app_sql = """
            INSERT INTO document_approvals (document_id, institute_id, requester_id, status, comments)
            VALUES (%s::uuid, %s, %s::uuid, 'Pending', 'Initial upload submitted for administrative approval.');
        """
        await exec_sql(app_sql, (doc_id, institute_id, user_id), fetch=False)

    await log_document_activity(
        institute_id=institute_id,
        document_id=doc_id,
        folder_id=clean_folder_id,
        user_id=user_id,
        action="upload",
        action_details={"filename": safe_name, "size": file_size, "version": 1, "driver": storage_driver},
    )
    await invalidate_document_cache(institute_id)

    created_doc = _serialize_datetime(res[0]) if res else {}
    await consume_storage_quota(institute_id, file_size / (1024.0 * 1024.0))
    return {
        "success": True,
        "message": "Document uploaded successfully",
        "data": {"document": created_doc}
    }


@router.post("/save-ai")
async def save_ai_document(
    request: dict,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """
    Save an AI-generated document generated by Shami AI directly to the Documents Hub.
    Scoped exclusively to the generating user unless explicitly saved to a shared folder or shared later.
    """
    title = request.get("title", "").strip()
    content = request.get("content", "").strip()
    session_id = request.get("session_id")
    description = request.get("description", "")
    clean_folder_id = _clean_uuid_or_none(request.get("folder_id"), "folder_id")

    if not title:
        raise HTTPException(status_code=400, detail="Title is required")
    if not content:
        raise HTTPException(status_code=400, detail="Content is required")

    user_id = user["id"]
    if clean_folder_id:
        await _require_folder_access(institute_id, clean_folder_id, user_id, min_rank=3)

    doc_id = str(uuid.uuid4())
    file_size = len(content.encode("utf-8"))

    insert_sql = """
        INSERT INTO user_documents (
            id, institute_id, owner_id, created_by, folder_id, title, description, category,
            content, source_chat_session_id, mime_type, file_type, file_size,
            approval_status, version_number, created_at, updated_at
        ) VALUES (
            %s, %s, %s::uuid, %s::uuid, %s, %s, %s, 'ai_generated',
            %s, %s, 'text/plain', 'TXT', %s,
            'Approved', 1, NOW(), NOW()
        ) RETURNING *;
    """
    res = await exec_sql(insert_sql, (
        doc_id, institute_id, user_id, user_id, clean_folder_id, title, description,
        content, session_id, file_size
    ))

    await log_document_activity(
        institute_id=institute_id,
        document_id=doc_id,
        folder_id=clean_folder_id,
        user_id=user_id,
        action="ai_save",
        action_details={"session_id": session_id, "title": title},
    )
    from app.services.storage_router import invalidate_document_cache
    await invalidate_document_cache(institute_id)

    return {"success": True, "data": {"document": _serialize_datetime(res[0])}}


# ============================================================================
# TRASH MANAGEMENT
# ============================================================================

@router.post("/empty-trash")
async def empty_trash(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Permanently delete ONLY the current user's documents in Trash."""
    user_id = user["id"]
    await exec_sql(
        """
        DELETE FROM user_documents
        WHERE institute_id = %s AND is_deleted = TRUE
          AND (owner_id = %s::uuid OR created_by = %s::uuid OR deleted_by_id = %s::uuid);
        """,
        (institute_id, user_id, user_id, user_id),
        fetch=False,
    )
    from app.services.storage_router import invalidate_document_cache
    await invalidate_document_cache(institute_id)
    return {"success": True, "message": "Trash emptied successfully"}


async def sweep_expired_documents_internal(institute_id: Optional[str] = None) -> Dict[str, Any]:
    """Move expired active documents (`expiry_date < CURRENT_DATE` in IST) to Trash cleanly via DB SP."""
    rows = await exec_sql(
        "SELECT public.fn_documents_trash_expired(%s::TEXT) AS result;",
        (institute_id,),
    )
    res = (rows[0].get("result") if rows else None) or {"success": True, "trashed_count": 0, "institute_ids": []}
    from app.services.storage_router import invalidate_document_cache
    for iid in (res.get("institute_ids") or []):
        if iid:
            try:
                await invalidate_document_cache(str(iid))
            except Exception:
                pass
    return res


@router.post("/sweep-expired")
async def sweep_expired_documents(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Move any documents in this institute whose expiry date has passed into Trash."""
    res = await sweep_expired_documents_internal(institute_id)
    return {
        "success": True,
        "trashed_count": res.get("trashed_count", 0),
        "message": f"Moved {res.get('trashed_count', 0)} expired document(s) to Trash.",
    }



@router.get("/approvals/pending")
async def list_pending_approvals(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """List pending approval documents that the logged-in user can access."""
    user_id = user["id"]
    sql = """
        SELECT 
            d.id, d.title, d.file_name, d.file_size, d.file_type, d.category, d.created_at,
            p.full_name AS requester_name, p.role AS requester_role
        FROM public.fn_user_accessible_documents(%s, %s::uuid, FALSE) acc
        JOIN user_documents d ON d.id = acc.document_id
        LEFT JOIN profiles p ON p.id = d.owner_id
        WHERE d.institute_id = %s AND d.is_deleted = FALSE AND d.approval_status = 'Pending'
        ORDER BY d.created_at ASC;
    """
    rows = await exec_sql(sql, (institute_id, user_id, institute_id))
    serialized = [_serialize_datetime(r) for r in rows]
    return {"success": True, "data": {"pending_documents": serialized, "approvals": serialized}}


# ============================================================================
# DOCUMENT REQUESTS
# ============================================================================

class DocumentRequestCreate(BaseModel):
    title: str
    description: Optional[str] = None
    category: str = "General"
    priority: str = "Medium" # Low, Medium, High, Urgent
    required_by_date: Optional[str] = None
    target_type: str = "general" # general, user, role, department
    target_roles: List[str] = []
    target_departments: List[str] = []
    target_user_ids: List[str] = []
    assigned_to_id: Optional[str] = None


async def _grant_fulfilled_document_access(
    institute_id: str,
    doc_id: str,
    requester_id: str,
    shared_by_id: str,
    request_title: str,
) -> None:
    """Ensure the requester automatically receives Viewer + Download access to a fulfilled document."""
    if not doc_id or not requester_id:
        return
    try:
        acc_res = await exec_sql(
            "SELECT * FROM public.fn_document_user_access(%s, %s::uuid, %s::uuid);",
            (institute_id, doc_id, requester_id),
        )
        acc = acc_res[0] if acc_res else {}
        if acc.get("can_access") and acc.get("allow_download", False):
            return
    except Exception:
        pass
    await exec_sql(
        """
        INSERT INTO document_shares (
            id, document_id, institute_id, shared_by_id, share_type, target_id, target_name,
            permission_level, allow_download, allow_print, message
        )
        SELECT %s::uuid, %s::uuid, %s, %s::uuid, 'user', %s, COALESCE(p.full_name, 'Requester'),
               'Viewer', TRUE, TRUE, %s
        FROM profiles p
        WHERE p.id = %s::uuid
          AND NOT EXISTS (
              SELECT 1 FROM document_shares s
              WHERE s.document_id = %s::uuid
                AND LOWER(s.share_type) = 'user'
                AND s.target_id = %s
          );
        """,
        (
            str(uuid.uuid4()),
            doc_id,
            institute_id,
            shared_by_id,
            str(requester_id),
            f"Fulfilled document request: {request_title}",
            str(requester_id),
            doc_id,
            str(requester_id),
        ),
        fetch=False,
    )


async def _enrich_document_request(req_row: Dict[str, Any]) -> Dict[str, Any]:
    rows = await exec_sql(
        """
        SELECT r.*,
               p.full_name AS requester_name,
               p.role AS requester_role,
               fd.title AS fulfilled_document_title,
               fd.file_name AS fulfilled_document_file_name,
               fd.file_type AS fulfilled_document_file_type,
               fd.file_size AS fulfilled_document_file_size
        FROM document_requests r
        LEFT JOIN profiles p ON p.id = r.requester_id
        LEFT JOIN user_documents fd ON fd.id = r.fulfilled_document_id
        WHERE r.id = %s::uuid
        LIMIT 1;
        """,
        (str(req_row["id"]),),
    )
    return _serialize_datetime(rows[0] if rows else req_row)


def _normalize_match_token(val: Any) -> str:
    return re.sub(r"[\s_-]+", "_", str(val or "").strip().lower()).strip("_")


def _is_request_targeted_to_actor(req_row: Dict[str, Any], user: dict, resolved_uid: str) -> bool:
    raw_uid = str((user or {}).get("id") or "").strip().lower()
    res_uid = str(resolved_uid or "").strip().lower()
    if str(req_row.get("requester_id") or "").strip().lower() in (raw_uid, res_uid):
        return True
    assigned = str(req_row.get("assigned_to_id") or "").strip().lower()
    if assigned and assigned in (raw_uid, res_uid):
        return True
    t_users = [str(u).strip().lower() for u in (req_row.get("target_user_ids") or []) if u]
    if any(u in (raw_uid, res_uid) for u in t_users):
        return True
    actor_roles = {
        _normalize_match_token((user or {}).get("role")),
        _normalize_match_token((user or {}).get("platform_role_code")),
    } - {""}
    t_roles = {_normalize_match_token(r) for r in (req_row.get("target_roles") or []) if r} - {""}
    if actor_roles & t_roles:
        return True
    actor_dept = _normalize_match_token((user or {}).get("department"))
    t_depts = {_normalize_match_token(d) for d in (req_row.get("target_departments") or []) if d} - {""}
    if actor_dept and actor_dept in t_depts:
        return True
    return False


@router.post("/requests")
async def create_document_request(
    body: DocumentRequestCreate,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Submit a document request (optionally targeting specific roles, departments, or users)."""
    req_id = str(uuid.uuid4())
    user_id = str(user["id"])
    t_roles = [str(r).strip() for r in (body.target_roles or []) if str(r).strip()]
    t_depts = [str(d).strip() for d in (body.target_departments or []) if str(d).strip()]
    raw_uids = [str(u).strip() for u in (body.target_user_ids or []) if _clean_uuid_or_none(u, "target_user_id")]
    if body.assigned_to_id and _clean_uuid_or_none(body.assigned_to_id, "assigned_to_id"):
        if str(body.assigned_to_id).strip() not in raw_uids:
            raw_uids.append(str(body.assigned_to_id).strip())

    t_type = (body.target_type or "general").strip().lower()
    if t_type not in ("general", "user", "role", "department", "mixed"):
        t_type = "general"
    if t_type == "general":
        if raw_uids and not t_roles and not t_depts:
            t_type = "user"
        elif t_roles and not raw_uids and not t_depts:
            t_type = "role"
        elif t_depts and not raw_uids and not t_roles:
            t_type = "department"
        elif raw_uids or t_roles or t_depts:
            t_type = "mixed"

    first_assigned = None
    if raw_uids:
        prof_check = await exec_sql(
            "SELECT id::text FROM public.profiles WHERE id = %s::uuid LIMIT 1;",
            (raw_uids[0],),
        )
        if prof_check:
            first_assigned = raw_uids[0]

    sql = """
        INSERT INTO document_requests (
            id, institute_id, requester_id, assigned_to_id,
            title, description, category, priority, required_by_date, status,
            target_type, target_roles, target_departments, target_user_ids
        )
        VALUES (
            %s, %s, %s::uuid, %s::uuid,
            %s, %s, %s, %s, %s, 'New',
            %s, %s::text[], %s::text[], %s::uuid[]
        )
        RETURNING *;
    """
    res = await exec_sql(sql, (
        req_id, institute_id, user_id, first_assigned,
        body.title, body.description or "", body.category, body.priority, body.required_by_date or None,
        t_type, t_roles, t_depts, raw_uids
    ))

    return {"success": True, "message": "Document request submitted successfully", "data": {"request": await _enrich_document_request(res[0])}}


@router.get("/requests")
async def list_document_requests(
    status: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """List document requests (users see own + targeted requests; admins/staff see institute queue)."""
    user_id = str(user["id"])
    role = (user.get("role") or "").lower()
    dept = (user.get("department") or "").strip()
    is_manager = role in ("admin", "super_admin", "superadmin", "principal", "staff", "hr", "accountant", "front_office")
    where_sql = "r.institute_id = %s"
    params: list = [institute_id]
    if not is_manager:
        target_clauses = ["r.requester_id = %s::uuid", "r.assigned_to_id = %s::uuid"]
        params.extend([user_id, user_id])
        if _clean_uuid_or_none(user_id, "uid"):
            target_clauses.append("r.target_user_ids && ARRAY[%s::uuid]")
            params.append(user_id)
        norm_role = _normalize_match_token(role)
        if norm_role:
            target_clauses.append(
                "EXISTS (SELECT 1 FROM unnest(r.target_roles) tr WHERE REGEXP_REPLACE(LOWER(BTRIM(tr)), '[\\s_-]+', '_', 'g') = %s)"
            )
            params.append(norm_role)
        norm_dept = _normalize_match_token(dept)
        if norm_dept:
            target_clauses.append(
                "EXISTS (SELECT 1 FROM unnest(r.target_departments) td WHERE REGEXP_REPLACE(LOWER(BTRIM(td)), '[\\s_-]+', '_', 'g') = %s)"
            )
            params.append(norm_dept)
        where_sql += f" AND ({' OR '.join(target_clauses)})"
    if status and status.lower() != "all":
        if status.lower() in ("pending", "new"):
            where_sql += " AND LOWER(r.status) IN ('pending', 'new')"
        else:
            where_sql += " AND LOWER(r.status) = LOWER(%s)"
            params.append(status)

    sql = f"""
        SELECT r.*,
               p.full_name AS requester_name,
               p.role AS requester_role,
               fd.title AS fulfilled_document_title,
               fd.file_name AS fulfilled_document_file_name,
               fd.file_type AS fulfilled_document_file_type,
               fd.file_size AS fulfilled_document_file_size
        FROM document_requests r
        LEFT JOIN profiles p ON p.id = r.requester_id
        LEFT JOIN user_documents fd ON fd.id = r.fulfilled_document_id
        WHERE {where_sql}
        ORDER BY r.created_at DESC;
    """
    rows = await exec_sql(sql, tuple(params))
    return {"success": True, "data": {"requests": [_serialize_datetime(r) for r in rows]}}


@router.post("/requests/{request_id}/fulfill")
async def fulfill_document_request(
    request_id: str,
    document_id: str = Query(...),
    notes: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Fulfill a document request and automatically share the document with the requester."""
    user_id = str(user["id"])
    await _require_document_access(institute_id, document_id, user_id, min_rank=1)
    r_res = await exec_sql("SELECT * FROM document_requests WHERE id = %s AND institute_id = %s;", (request_id, institute_id))
    if not r_res:
        raise HTTPException(status_code=404, detail="Request not found")
    role = (user.get("role") or "").lower()
    if not _is_request_targeted_to_actor(r_res[0], user, user_id) and role not in ("admin", "super_admin", "superadmin", "principal", "staff"):
        raise HTTPException(status_code=403, detail="Not authorized to fulfill this request")

    sql = """
        UPDATE document_requests
        SET status = 'Fulfilled', fulfilled_document_id = %s::uuid, response_notes = %s, updated_at = NOW()
        WHERE id = %s AND institute_id = %s
        RETURNING *;
    """
    res = await exec_sql(sql, (document_id, notes or "Fulfilled", request_id, institute_id))
    await _grant_fulfilled_document_access(
        institute_id=institute_id,
        doc_id=document_id,
        requester_id=str(r_res[0]["requester_id"]),
        shared_by_id=user_id,
        request_title=str(r_res[0].get("title") or "Document Request"),
    )
    return {"success": True, "message": "Request fulfilled successfully", "data": {"request": await _enrich_document_request(res[0])}}


class DocumentRequestUpdate(BaseModel):
    status: Optional[str] = None # Pending, In Progress, Fulfilled, Rejected
    response_notes: Optional[str] = None
    fulfilled_document_id: Optional[str] = None


@router.patch("/requests/{request_id}")
async def update_document_request(
    request_id: str,
    body: DocumentRequestUpdate,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Update status and remarks for a document request."""
    user_id = str(user["id"])
    r_res = await exec_sql("SELECT * FROM document_requests WHERE id = %s AND institute_id = %s;", (request_id, institute_id))
    if not r_res:
        raise HTTPException(status_code=404, detail="Request not found")
    role = (user.get("role") or "").lower()
    if not _is_request_targeted_to_actor(r_res[0], user, user_id) and role not in ("admin", "super_admin", "superadmin", "principal", "staff"):
        raise HTTPException(status_code=403, detail="Not authorized to modify this request")

    updates = []
    params = []
    if body.status:
        st = body.status.strip()
        if st.lower() in ("pending", "new"):
            st = "New"
        elif st.lower() == "in progress":
            st = "In Progress"
        elif st.lower() == "fulfilled":
            st = "Fulfilled"
        elif st.lower() == "rejected":
            st = "Rejected"
        elif st.lower() == "awaiting information":
            st = "Awaiting Information"
        elif st.lower() == "cancelled":
            st = "Cancelled"
        updates.append("status = %s")
        params.append(st)
    if body.response_notes is not None:
        updates.append("response_notes = %s")
        params.append(body.response_notes)
    if body.fulfilled_document_id:
        await _require_document_access(institute_id, body.fulfilled_document_id, user_id, min_rank=1)
        updates.append("fulfilled_document_id = %s::uuid")
        params.append(body.fulfilled_document_id)

    if not updates:
        return {"success": True, "message": "No changes requested", "data": {"request": await _enrich_document_request(r_res[0])}}

    updates.append("updated_at = NOW()")
    params.extend([request_id, institute_id])
    up_sql = f"UPDATE document_requests SET {', '.join(updates)} WHERE id = %s AND institute_id = %s RETURNING *;"
    res = await exec_sql(up_sql, tuple(params))
    if body.fulfilled_document_id:
        await _grant_fulfilled_document_access(
            institute_id=institute_id,
            doc_id=body.fulfilled_document_id,
            requester_id=str(r_res[0]["requester_id"]),
            shared_by_id=user_id,
            request_title=str(r_res[0].get("title") or "Document Request"),
        )
    return {"success": True, "message": "Request updated successfully", "data": {"request": await _enrich_document_request(res[0])}}


@router.delete("/requests/{request_id}")
async def delete_document_request(
    request_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Delete a document request."""
    user_id = user["id"]
    r_res = await exec_sql("SELECT requester_id FROM document_requests WHERE id = %s AND institute_id = %s;", (request_id, institute_id))
    if not r_res:
        raise HTTPException(status_code=404, detail="Request not found")
    role = (user.get("role") or "").lower()
    if str(r_res[0].get("requester_id")) != str(user_id) and role not in ("admin", "super_admin", "superadmin", "principal", "staff"):
        raise HTTPException(status_code=403, detail="Not authorized to delete this request")
    await exec_sql("DELETE FROM document_requests WHERE id = %s AND institute_id = %s;", (request_id, institute_id), fetch=False)
    return {"success": True, "message": "Document request deleted", "data": {"id": request_id}}



# ============================================================================
# BULK OPERATIONS
# ============================================================================

class BulkActionRequest(BaseModel):
    document_ids: List[str]
    target_folder_id: Optional[str] = None
    target_category: Optional[str] = None


@router.post("/bulk/move")
async def bulk_move_documents(
    body: BulkActionRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Move selected documents that the user can edit/manage to an accessible target folder."""
    if not body.document_ids:
        raise HTTPException(status_code=400, detail="No document IDs provided")

    user_id = user["id"]
    target_folder_id = _clean_uuid_or_none(body.target_folder_id, "target_folder_id")
    if target_folder_id:
        await _require_folder_access(institute_id, target_folder_id, user_id, min_rank=3)

    sql = """
        UPDATE user_documents
        SET folder_id = %s, updated_at = NOW()
        WHERE id = ANY(%s::uuid[]) AND institute_id = %s
          AND id IN (
              SELECT acc.document_id
              FROM public.fn_user_accessible_documents(%s, %s::uuid, FALSE) acc
              WHERE acc.is_owner = TRUE OR public.fn_doc_perm_rank(acc.permission_level) >= 3
          )
        RETURNING id;
    """
    moved = await exec_sql(sql, (target_folder_id, body.document_ids, institute_id, institute_id, user_id))
    if not moved:
        raise HTTPException(status_code=403, detail="You do not have permission to move any of the selected documents.")

    return {"success": True, "message": f"Moved {len(moved)} documents successfully"}


@router.post("/bulk/delete")
async def bulk_delete_documents(
    body: BulkActionRequest,
    permanent: bool = Query(False),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Bulk soft-delete (Editor+/owner) or permanent delete (owner/Manager only) scoped documents."""
    if not body.document_ids:
        raise HTTPException(status_code=400, detail="No document IDs provided")

    user_id = user["id"]
    if not permanent:
        sql = """
            UPDATE user_documents
            SET is_deleted = TRUE, deleted_at = NOW(), deleted_by_id = %s::uuid
            WHERE id = ANY(%s::uuid[]) AND institute_id = %s
              AND id IN (
                  SELECT acc.document_id
                  FROM public.fn_user_accessible_documents(%s, %s::uuid, FALSE) acc
                  WHERE acc.is_owner = TRUE OR public.fn_doc_perm_rank(acc.permission_level) >= 4
              )
            RETURNING id;
        """
        deleted = await exec_sql(sql, (user_id, body.document_ids, institute_id, institute_id, user_id))
        if not deleted:
            raise HTTPException(status_code=403, detail="You do not have permission to delete the selected documents.")
        return {"success": True, "message": f"Moved {len(deleted)} documents to Trash"}
    else:
        sql = """
            DELETE FROM user_documents
            WHERE id = ANY(%s::uuid[]) AND institute_id = %s
              AND (
                  owner_id = %s::uuid
                  OR created_by = %s::uuid
                  OR deleted_by_id = %s::uuid
                  OR id IN (
                      SELECT acc.document_id
                      FROM public.fn_user_accessible_documents(%s, %s::uuid, TRUE) acc
                      WHERE acc.is_owner = TRUE OR public.fn_doc_perm_rank(acc.permission_level) >= 4
                  )
              )
            RETURNING id;
        """
        deleted = await exec_sql(sql, (body.document_ids, institute_id, user_id, user_id, user_id, institute_id, user_id))
        if not deleted:
            raise HTTPException(status_code=403, detail="Only owners or managers can permanently delete documents.")
        return {"success": True, "message": f"Permanently deleted {len(deleted)} documents"}


class BulkShareRequest(BaseModel):
    document_ids: List[str]
    share_type: str = "user"
    target_id: Optional[str] = None
    target_name: Optional[str] = None
    permission_level: str = "Viewer"
    allow_download: bool = True
    allow_print: bool = True
    expiry_date: Optional[str] = None
    message: Optional[str] = None


@router.post("/bulk/share")
async def bulk_share_documents(
    body: BulkShareRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Bulk share multiple active documents with a user, role, department, class, or public link."""
    if not body.document_ids:
        raise HTTPException(status_code=400, detail="No document IDs provided")
    norm_share_type = body.share_type.lower().strip() if body.share_type else "user"
    if norm_share_type not in ("user", "role", "department", "class", "public"):
        raise HTTPException(status_code=400, detail="Invalid share_type")
    if _perm_rank(body.permission_level) == 0:
        raise HTTPException(status_code=400, detail="Invalid permission_level")

    user_id = str(user["id"])
    eligible = await exec_sql(
        """
        SELECT d.id::text AS id
        FROM public.user_documents d
        WHERE d.id = ANY(%s::uuid[])
          AND d.institute_id = %s
          AND COALESCE(d.is_deleted, FALSE) = FALSE
          AND d.id IN (
              SELECT acc.document_id
              FROM public.fn_user_accessible_documents(%s, %s::uuid, FALSE) acc
              WHERE acc.is_owner = TRUE OR public.fn_doc_perm_rank(acc.permission_level) >= 4
          );
        """,
        (body.document_ids, institute_id, institute_id, user_id),
    )
    eligible_ids = [r["id"] for r in (eligible or [])]
    if not eligible_ids:
        raise HTTPException(
            status_code=400,
            detail="None of the selected documents are eligible to share (verify Manager/Owner access and that none are in Trash).",
        )

    shared_count = 0
    for did in eligible_ids:
        share_id = str(uuid.uuid4())
        access_token = str(uuid.uuid4()) if norm_share_type == "public" else None
        await exec_sql(
            """
            INSERT INTO document_shares (
                id, document_id, institute_id, shared_by_id, share_type, target_id, target_name,
                permission_level, allow_download, allow_print, expiry_date, access_token, message
            ) VALUES (
                %s, %s::uuid, %s, %s::uuid, %s, %s, %s,
                %s, %s, %s, %s, %s, %s
            );
            """,
            (
                share_id, did, institute_id, user_id, norm_share_type, body.target_id, body.target_name,
                body.permission_level, body.allow_download, body.allow_print, body.expiry_date or None,
                access_token, body.message or "",
            ),
            fetch=False,
        )
        await log_document_activity(
            institute_id=institute_id,
            document_id=did,
            user_id=user_id,
            action="share",
            action_details={"share_type": norm_share_type, "target": body.target_name or body.target_id, "level": body.permission_level, "bulk": True},
        )
        shared_count += 1

    skipped = max(0, len(body.document_ids) - shared_count)
    return {
        "success": True,
        "message": f"Shared {shared_count} document(s) successfully" + (f" ({skipped} skipped)" if skipped else ""),
        "data": {"shared_count": shared_count, "skipped_count": skipped},
    }


@router.post("/bulk/restore")
async def bulk_restore_documents(
    body: BulkActionRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Bulk restore soft-deleted documents owned or deleted by the current user."""
    if not body.document_ids:
        raise HTTPException(status_code=400, detail="No document IDs provided")

    user_id = user["id"]
    sql = """
        UPDATE user_documents
        SET is_deleted = FALSE, deleted_at = NULL, deleted_by_id = NULL, updated_at = NOW()
        WHERE id = ANY(%s::uuid[]) AND institute_id = %s AND is_deleted = TRUE
          AND (owner_id = %s::uuid OR created_by = %s::uuid OR deleted_by_id = %s::uuid)
        RETURNING id;
    """
    restored = await exec_sql(sql, (body.document_ids, institute_id, user_id, user_id, user_id))
    if not restored:
        raise HTTPException(status_code=403, detail="No restorable documents found for your account.")
    return {"success": True, "message": f"Restored {len(restored)} documents from Trash"}


@router.post("/bulk/star")
async def bulk_star_documents(
    body: BulkActionRequest,
    star: bool = Query(True),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Bulk star or unstar accessible documents for the current user."""
    if not body.document_ids:
        raise HTTPException(status_code=400, detail="No document IDs provided")

    user_id = user["id"]
    acc_rows = await exec_sql(
        """
        SELECT document_id
        FROM public.fn_user_accessible_documents(%s, %s::uuid, FALSE)
        WHERE document_id = ANY(%s::uuid[]);
        """,
        (institute_id, user_id, body.document_ids),
    )
    allowed_ids = [str(r["document_id"]) for r in acc_rows]
    if not allowed_ids:
        raise HTTPException(status_code=403, detail="No accessible documents selected")

    await exec_sql(
        "SELECT public.fn_bulk_star_documents(%s, %s::uuid, %s::uuid[], %s::boolean);",
        (str(institute_id), str(user_id), allowed_ids, bool(star)),
    )

    return {"success": True, "message": f"Updated starred state for {len(allowed_ids)} documents"}


@router.post("/bulk/download")
@router.post("/bulk/download-zip")
async def bulk_download_zip(
    body: BulkActionRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """
    Stream a compressed ZIP file containing selected documents the user has permission to download.
    """
    if not body.document_ids:
        raise HTTPException(status_code=400, detail="No document IDs provided")

    user_id = user["id"]
    sql = """
        SELECT d.id, d.title, d.file_name, d.storage_path, d.file_url, d.content,
               d.storage_driver, d.storage_profile_id, d.storage_bucket, d.remote_key, d.checksum_sha256
        FROM public.fn_user_accessible_documents(%s, %s::uuid, FALSE) acc
        JOIN user_documents d ON d.id = acc.document_id
        WHERE d.id = ANY(%s::uuid[])
          AND d.institute_id = %s
          AND acc.allow_download = TRUE;
    """
    docs = await exec_sql(sql, (institute_id, user_id, body.document_ids, institute_id))
    if not docs:
        raise HTTPException(status_code=403, detail="You do not have download permission for the selected documents.")

    zip_buffer = io.BytesIO()
    with zipfile.ZipFile(zip_buffer, "w", zipfile.ZIP_DEFLATED) as zip_file:
        for d in docs:
            fname = d.get("file_name") or f"{d['title']}.pdf"
            fname = "".join(c for c in fname if c.isalnum() or c in "._- ").strip() or f"{d['id']}.pdf"
            storage_path = d.get("storage_path")
            file_url = d.get("file_url")
            added = False

            from app.services.storage_router import read_document_bytes

            d_full = {**d, "institute_id": institute_id}
            raw_bytes = await read_document_bytes(d_full)
            if raw_bytes is not None:
                try:
                    zip_file.writestr(fname, raw_bytes)
                    added = True
                except Exception:
                    pass

            if not added and file_url and file_url.startswith("data:"):
                try:
                    _, encoded = file_url.split(",", 1)
                    zip_file.writestr(fname, base64.b64decode(encoded))
                    added = True
                except Exception:
                    pass

            if not added and file_url and file_url.startswith("http"):
                try:
                    from app.core.ssrf import validate_external_url
                    safe_ext_url = validate_external_url(file_url)
                    async with httpx.AsyncClient(timeout=5.0, follow_redirects=False) as client:
                        resp = await client.get(safe_ext_url)
                        if resp.status_code == 200 and len(resp.content) <= 50 * 1024 * 1024:
                            zip_file.writestr(fname, resp.content)
                            added = True
                except Exception:
                    pass

            if not added:
                content = d.get("content") or f"Document Title: {d['title']}\nUUID: {d['id']}\nFile Reference: {file_url or storage_path or 'Vault'}\n"
                zip_file.writestr(f"{d['title']}.txt", content.encode("utf-8"))

    zip_buffer.seek(0)
    zip_name = f"EduSHAMIIT_Documents_{datetime.now().strftime('%Y%m%d_%H%M%S')}.zip"
    return StreamingResponse(
        zip_buffer,
        media_type="application/zip",
        headers={
            "Content-Disposition": f'attachment; filename="{zip_name}"',
            "Access-Control-Expose-Headers": "Content-Disposition"
        }
    )


@router.post("/sync-cross-module")
async def sync_cross_module(
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Synchronize external module documents (restricted to admins)."""
    role = (user.get("role") or "").lower()
    if role not in ("admin", "super_admin", "superadmin", "principal"):
        return {"success": True, "message": "Repository is up to date", "synced_count": 0}
    try:
        res = await exec_sql("SELECT sync_all_cross_module_documents(%s);", (institute_id,))
        count = res[0]["sync_all_cross_module_documents"] if res else 0
        return {"success": True, "message": f"Successfully synchronized {count} cross-module documents", "synced_count": count}
    except Exception as e:
        logger.warning(f"Cross-module sync error: {e}")
        return {"success": False, "message": str(e), "synced_count": 0}



# ============================================================================
# DOCUMENT DETAIL, UPDATE & CRUD
# ============================================================================

@router.get("/{doc_id}")
async def get_document_detail(
    doc_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """
    Get full metadata, versions, permissions, and recent activity for an accessible document.
    Also tracks recent activity for the user.
    """
    user_id = user["id"]
    _, acc = await _require_document_access(institute_id, doc_id, user_id, min_rank=1, include_deleted=True)

    sql = """
        SELECT 
            d.*, f.name AS folder_name,
            p.full_name AS owner_name, p.role AS owner_role, p.avatar_url AS owner_avatar,
            COALESCE(fav.id IS NOT NULL, FALSE) AS user_has_starred
        FROM user_documents d
        LEFT JOIN document_folders f ON f.id = d.folder_id
        LEFT JOIN profiles p ON p.id = d.owner_id
        LEFT JOIN document_favorites fav ON fav.document_id = d.id AND fav.user_id = %s::uuid
        WHERE d.id = %s::uuid AND d.institute_id = %s;
    """
    res = await exec_sql(sql, (user_id, doc_id, institute_id))
    if not res:
        raise HTTPException(status_code=404, detail="Document not found")

    doc = _serialize_datetime(res[0])
    if doc.get("user_has_starred"):
        doc["is_starred"] = True
    elif not acc.get("is_owner"):
        doc["is_starred"] = False

    doc["current_user_permission"] = acc.get("permission_level") or "Viewer"
    doc["allow_download"] = bool(acc.get("allow_download", True))
    doc["allow_print"] = bool(acc.get("allow_print", True))
    doc["is_owner"] = bool(acc.get("is_owner", False))

    # Record recent access
    try:
        recent_upsert = """
            INSERT INTO document_recent_activity (institute_id, user_id, document_id, activity_type, accessed_at)
            VALUES (%s, %s::uuid, %s::uuid, 'viewed', NOW())
            ON CONFLICT (user_id, document_id) DO UPDATE SET accessed_at = NOW();
        """
        await exec_sql(recent_upsert, (institute_id, user_id, doc_id), fetch=False)
    except Exception as e:
        logger.warning(f"Failed to update document recent activity: {e}")

    # Fetch version metadata without loading multi-MB content_snapshot blobs
    v_sql = """
        SELECT v.id, v.document_id, v.version_number, v.file_url, v.file_name,
               v.file_size, v.mime_type, v.storage_path, v.checksum, v.change_summary,
               v.uploaded_by_id, v.created_at, v.storage_driver, v.storage_profile_id,
               v.storage_bucket, v.remote_key,
               (COALESCE(LENGTH(v.content_snapshot), 0) > 0 OR COALESCE(LENGTH(v.snapshot_storage_key), 0) > 0) AS has_snapshot,
               v.snapshot_storage_key, v.snapshot_compressed_bytes,
               p.full_name AS uploader_name
        FROM document_versions v
        LEFT JOIN profiles p ON p.id = v.uploaded_by_id
        WHERE v.document_id = %s::uuid
        ORDER BY v.version_number DESC;
    """
    v_res = await exec_sql(v_sql, (doc_id,))
    doc["versions"] = [_serialize_datetime(v) for v in v_res]

    # Fetch shares (only Manager/owner sees full share list)
    if _perm_rank(acc.get("permission_level")) >= 4:
        s_sql = "SELECT * FROM document_shares WHERE document_id = %s::uuid ORDER BY created_at DESC;"
        s_res = await exec_sql(s_sql, (doc_id,))
        doc["shares"] = [_serialize_datetime(s) for s in s_res]
    else:
        doc["shares"] = []

    # Fetch activity trail
    a_sql = """
        SELECT a.*, p.full_name AS user_name, p.role AS user_role
        FROM document_activity_logs a
        LEFT JOIN profiles p ON p.id = a.user_id
        WHERE a.document_id = %s::uuid
        ORDER BY a.created_at DESC
        LIMIT 20;
    """
    a_res = await exec_sql(a_sql, (doc_id,))
    doc["activities"] = [_serialize_datetime(a) for a in a_res]

    return {"success": True, "data": {"document": doc}}


class DocumentUpdateRequest(BaseModel):
    title: Optional[str] = None
    description: Optional[str] = None
    folder_id: Optional[str] = None
    category: Optional[str] = None
    department: Optional[str] = None
    tags: Optional[List[str]] = None
    expiry_date: Optional[str] = None
    approval_status: Optional[str] = None


@router.patch("/{doc_id}")
async def update_document_metadata(
    doc_id: str,
    body: DocumentUpdateRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Update metadata for an existing document (requires Editor+ permission)."""
    user_id = user["id"]
    doc, _ = await _require_document_access(institute_id, doc_id, user_id, min_rank=3)

    new_folder = doc["folder_id"]
    if body.folder_id is not None:
        clean_folder = _clean_uuid_or_none(body.folder_id, "folder_id")
        if clean_folder:
            await _require_folder_access(institute_id, clean_folder, user_id, min_rank=3)
        new_folder = clean_folder

    new_title = body.title.strip() if body.title is not None else doc["title"]
    new_desc = body.description if body.description is not None else doc["description"]
    new_cat = body.category if body.category is not None else doc["category"]
    new_dept = body.department if body.department is not None else doc["department"]
    new_tags = body.tags if body.tags is not None else doc["tags"]
    new_expiry = body.expiry_date if body.expiry_date is not None else doc["expiry_date"]
    new_approval = body.approval_status if body.approval_status is not None else doc["approval_status"]

    up_sql = """
        UPDATE user_documents
        SET title = %s, description = %s, folder_id = %s, category = %s, department = %s,
            tags = %s, expiry_date = %s, approval_status = %s, updated_by = %s::uuid, updated_at = NOW()
        WHERE id = %s::uuid AND institute_id = %s
        RETURNING *;
    """
    res = await exec_sql(up_sql, (
        new_title, new_desc, new_folder, new_cat, new_dept,
        new_tags, new_expiry, new_approval, user_id, doc_id, institute_id
    ))

    await collab_hub.invalidate_room(doc_id)

    await log_document_activity(
        institute_id=institute_id,
        document_id=doc_id,
        user_id=user_id,
        action="edit",
        action_details={"title": new_title, "folder_id": new_folder},
    )
    from app.services.storage_router import invalidate_document_cache
    await invalidate_document_cache(institute_id)

    return {"success": True, "message": "Document updated successfully", "data": {"document": _serialize_datetime(res[0])}}


@router.delete("/{doc_id}")
async def delete_document(
    doc_id: str,
    permanent: bool = Query(False, description="Whether to permanently remove from database and storage"),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """
    Soft-delete document (owner/Manager) or permanently delete (owner only).
    """
    user_id = user["id"]
    doc, acc = await _require_document_access(institute_id, doc_id, user_id, min_rank=4, include_deleted=True)

    if not permanent:
        # Soft delete: move to Trash
        await exec_sql("""
            UPDATE user_documents
            SET is_deleted = TRUE, deleted_at = NOW(), deleted_by_id = %s::uuid
            WHERE id = %s::uuid AND institute_id = %s;
        """, (user_id, doc_id, institute_id), fetch=False)

        await log_document_activity(
            institute_id=institute_id,
            document_id=doc_id,
            user_id=user_id,
            action="trash",
            action_details={"title": doc["title"]},
        )
        from app.services.storage_router import invalidate_document_cache
        await invalidate_document_cache(institute_id)
        return {"success": True, "message": f"Document '{doc['title']}' moved to Trash"}

    if not acc.get("is_owner") and str(doc.get("deleted_by_id") or "") != str(user_id):
        raise HTTPException(status_code=403, detail="Only the document owner can permanently delete this file.")

    from app.services.storage_router import delete_document_bytes, invalidate_document_cache

    await delete_document_bytes(doc)
    await exec_sql("DELETE FROM user_documents WHERE id = %s::uuid AND institute_id = %s;", (doc_id, institute_id), fetch=False)
    await invalidate_document_cache(institute_id)

    await log_document_activity(
        institute_id=institute_id,
        document_id=None,
        folder_id=doc.get("folder_id"),
        user_id=user_id,
        action="permanent_delete",
        action_details={"deleted_document_id": doc_id, "title": doc["title"]},
    )

    return {"success": True, "message": f"Document '{doc['title']}' permanently deleted"}


@router.post("/{doc_id}/restore")
async def restore_document(
    doc_id: str,
    target_folder_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Restore a soft-deleted document from Trash (owner/deleter only)."""
    user_id = user["id"]
    doc, _ = await _require_document_access(institute_id, doc_id, user_id, min_rank=4, include_deleted=True)

    folder_id = _clean_uuid_or_none(target_folder_id, "target_folder_id") if target_folder_id else doc.get("folder_id")

    # If original folder was deleted or missing, check if it's active & accessible
    if folder_id:
        f_check = await exec_sql("SELECT id FROM document_folders WHERE id = %s::uuid AND is_deleted = FALSE;", (folder_id,))
        if not f_check:
            folder_id = None # restore to root
        else:
            try:
                await _require_folder_access(institute_id, str(folder_id), user_id, min_rank=3)
            except HTTPException:
                folder_id = None

    await exec_sql("""
        UPDATE user_documents
        SET is_deleted = FALSE, deleted_at = NULL, deleted_by_id = NULL, folder_id = %s, updated_at = NOW()
        WHERE id = %s::uuid AND institute_id = %s;
    """, (folder_id, doc_id, institute_id), fetch=False)

    await log_document_activity(
        institute_id=institute_id,
        document_id=doc_id,
        user_id=user_id,
        action="restore",
        action_details={"title": doc["title"]},
    )
    from app.services.storage_router import invalidate_document_cache
    await invalidate_document_cache(institute_id)

    return {"success": True, "message": f"Document '{doc['title']}' restored successfully"}


@router.post("/{doc_id}/favorite")
async def toggle_favorite(
    doc_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Toggle per-user starred status for an accessible document."""
    user_id = user["id"]
    _, acc = await _require_document_access(institute_id, doc_id, user_id, min_rank=1)

    fav_check = await exec_sql("SELECT id FROM document_favorites WHERE user_id = %s::uuid AND document_id = %s::uuid;", (user_id, doc_id))
    if fav_check:
        await exec_sql("DELETE FROM document_favorites WHERE id = %s;", (fav_check[0]["id"],), fetch=False)
        if acc.get("is_owner"):
            await exec_sql("UPDATE user_documents SET is_starred = FALSE WHERE id = %s::uuid;", (doc_id,), fetch=False)
        is_fav = False
        msg = "Removed from starred"
    else:
        await exec_sql("""
            INSERT INTO document_favorites (institute_id, user_id, document_id)
            VALUES (%s, %s::uuid, %s::uuid);
        """, (institute_id, user_id, doc_id), fetch=False)
        if acc.get("is_owner"):
            await exec_sql("UPDATE user_documents SET is_starred = TRUE WHERE id = %s::uuid;", (doc_id,), fetch=False)
        is_fav = True
        msg = "Added to starred"

    from app.services.storage_router import invalidate_document_cache
    await invalidate_document_cache(institute_id)
    return {"success": True, "is_starred": is_fav, "message": msg}


# ============================================================================
# DOWNLOAD & PREVIEW
# ============================================================================

@router.get("/{doc_id}/download")
async def download_document(
    doc_id: str,
    request: Request,
    token: Optional[str] = Query(None),
):
    """
    Authenticated streaming download (enforces document/folder access + allow_download).
    Supports bearer header, ?token= query param, and cross-institution callers cleanly.
    """
    user, doc, _, access_level, denial_reason = await resolve_document_user_and_access(
        doc_id=doc_id, request=request, token=token
    )
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not doc or not user:
        raise HTTPException(status_code=404, detail="Document not found")

    target_institute = str(doc.get("institute_id") or user.get("effective_institute_id") or user.get("institute_id") or "")
    user_id = str(user.get("id") or "")
    if not str(user_id).startswith("guest_"):
        doc, _ = await _require_document_access(target_institute, doc_id, user_id, min_rank=1, require_download=True)
    else:
        share_res = await exec_sql(
            "SELECT allow_download FROM document_shares WHERE document_id = %s::uuid AND access_token = %s AND (expiry_date IS NULL OR expiry_date > NOW());",
            (doc_id, token or request.query_params.get("token") or ""),
        )
        if share_res and share_res[0].get("allow_download") is False:
            raise HTTPException(status_code=403, detail="Download permission has been restricted by the owner.")

    # Increment download count
    await exec_sql("UPDATE user_documents SET download_count = download_count + 1 WHERE id = %s::uuid;", (doc_id,), fetch=False)

    if not str(user_id).startswith("guest_"):
        await log_document_activity(
            institute_id=target_institute,
            document_id=doc_id,
            user_id=user_id,
            action="download",
            action_details={"title": doc["title"]},
        )

    from app.services.storage_router import stream_document_response

    return await stream_document_response(doc=doc, request=request, disposition="attachment")


@router.get("/{doc_id}/preview")
async def preview_document(
    doc_id: str,
    request: Request,
    token: Optional[str] = Query(None),
):
    """
    Authenticated preview endpoint (enforces document/folder access).
    Serves the document inline with appropriate Content-Disposition: inline headers.
    """
    user, doc, _, access_level, denial_reason = await resolve_document_user_and_access(
        doc_id=doc_id, request=request, token=token
    )
    if access_level in ("unauthorized", "forbidden_institute", "forbidden_no_access"):
        raise HTTPException(status_code=401 if access_level == "unauthorized" else 403, detail=denial_reason)
    if not doc or not user:
        raise HTTPException(status_code=404, detail="Document not found")

    target_institute = str(doc.get("institute_id") or user.get("effective_institute_id") or user.get("institute_id") or "")
    user_id = str(user.get("id") or "")

    await exec_sql("UPDATE user_documents SET preview_count = preview_count + 1 WHERE id = %s::uuid;", (doc_id,), fetch=False)

    if not str(user_id).startswith("guest_"):
        await log_document_activity(
            institute_id=target_institute,
            document_id=doc_id,
            user_id=user_id,
            action="preview",
            action_details={"title": doc["title"]},
        )

    from app.services.storage_router import stream_document_response

    return await stream_document_response(doc=doc, request=request, disposition="inline")


# ============================================================================
# DOCUMENT SHARING
# ============================================================================

@router.post("/{doc_id}/share")
async def share_document(
    doc_id: str,
    body: ShareCreateRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Share document with a user, role, department, or class (requires Manager/owner permission)."""
    user_id = user["id"]
    doc_check, _ = await _require_document_access(institute_id, doc_id, user_id, min_rank=4, include_deleted=True)
    if doc_check.get("is_deleted"):
        raise HTTPException(status_code=400, detail="Cannot share a document that is in Trash. Restore it first.")

    share_id = str(uuid.uuid4())
    norm_share_type = body.share_type.lower().strip() if body.share_type else "user"
    if norm_share_type not in ("user", "role", "department", "class", "public"):
        raise HTTPException(status_code=400, detail="Invalid share_type")
    if _perm_rank(body.permission_level) == 0:
        raise HTTPException(status_code=400, detail="Invalid permission_level")

    access_token = str(uuid.uuid4()) if norm_share_type == "public" else None

    sql = """
        INSERT INTO document_shares (
            id, document_id, institute_id, shared_by_id, share_type, target_id, target_name,
            permission_level, allow_download, allow_print, expiry_date, access_token, message
        ) VALUES (
            %s, %s::uuid, %s, %s::uuid, %s, %s, %s,
            %s, %s, %s, %s, %s, %s
        ) RETURNING *;
    """
    res = await exec_sql(sql, (
        share_id, doc_id, institute_id, user_id, norm_share_type, body.target_id, body.target_name,
        body.permission_level, body.allow_download, body.allow_print, body.expiry_date or None,
        access_token, body.message or ""
    ))

    await log_document_activity(
        institute_id=institute_id,
        document_id=doc_id,
        user_id=user_id,
        action="share",
        action_details={"share_type": norm_share_type, "target": body.target_name or body.target_id, "level": body.permission_level},
    )
    from app.services.storage_router import invalidate_document_cache
    await invalidate_document_cache(institute_id)

    return {"success": True, "message": "Document shared successfully", "data": {"share": _serialize_datetime(res[0])}}


@router.get("/{doc_id}/shares")
async def list_document_shares(
    doc_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """List all current shares for a document (requires Manager/owner permission)."""
    user_id = user["id"]
    doc_check, _ = await _require_document_access(institute_id, doc_id, user_id, min_rank=4, include_deleted=True)
    if doc_check.get("is_deleted"):
        raise HTTPException(status_code=400, detail="Cannot share a document that is in Trash. Restore it first.")

    sql = """
        SELECT s.*, p.full_name AS shared_by_name
        FROM document_shares s
        LEFT JOIN profiles p ON p.id = s.shared_by_id
        WHERE s.document_id = %s::uuid AND s.institute_id = %s
        ORDER BY s.created_at DESC;
    """
    rows = await exec_sql(sql, (doc_id, institute_id))
    return {"success": True, "data": {"shares": [_serialize_datetime(r) for r in rows]}}


@router.delete("/shares/{share_id}")
async def revoke_share(
    share_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Revoke an existing document OR folder share (only creator or Manager)."""
    user_id = user["id"]
    s_res = await exec_sql("SELECT * FROM document_shares WHERE id = %s::uuid AND institute_id = %s;", (share_id, institute_id))
    if not s_res:
        raise HTTPException(status_code=404, detail="Share record not found")

    share = s_res[0]
    is_creator = str(share.get("shared_by_id") or "") == str(user_id)
    if not is_creator:
        if share.get("folder_id"):
            await _require_folder_access(institute_id, str(share["folder_id"]), user_id, min_rank=4)
        elif share.get("document_id"):
            await _require_document_access(institute_id, str(share["document_id"]), user_id, min_rank=4)
        else:
            raise HTTPException(status_code=403, detail="Not authorized to revoke this share")

    await exec_sql("DELETE FROM document_shares WHERE id = %s::uuid;", (share_id,), fetch=False)

    await log_document_activity(
        institute_id=institute_id,
        document_id=str(share["document_id"]) if share.get("document_id") else None,
        folder_id=str(share["folder_id"]) if share.get("folder_id") else None,
        user_id=user_id,
        action="revoke_share",
        action_details={"target": share.get("target_name")},
    )
    from app.services.storage_router import invalidate_document_cache
    await invalidate_document_cache(institute_id)

    return {"success": True, "message": "Share access revoked successfully"}


# ============================================================================
# VERSION CONTROL
# ============================================================================

@router.post("/{doc_id}/versions")
async def create_new_version(
    doc_id: str,
    file: UploadFile = File(...),
    change_summary: str = Form("Updated document version"),
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """
    Upload a replacement file creating a new immutable version (requires Editor+ permission).
    """
    user_id = user["id"]
    doc, _ = await _require_document_access(institute_id, doc_id, user_id, min_rank=3)

    file_bytes = await file.read()
    file_size = len(file_bytes)

    if file_size == 0:
        raise HTTPException(status_code=400, detail="Empty file cannot be uploaded")
    if file_size > 50 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="File size exceeds 50 MB limit")

    new_version_num = (doc.get("version_number") or 1) + 1
    safe_name = os.path.basename(file.filename or doc.get("file_name") or "document").replace("\x00", "")
    ext = safe_name.rsplit(".", 1)[-1].lower() if "." in safe_name else "bin"
    allowed_doc_exts = {
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
        "txt", "csv", "md", "png", "jpg", "jpeg", "webp", "gif", "zip",
    }
    if ext not in allowed_doc_exts:
        raise HTTPException(status_code=400, detail=f"Unsupported file extension: .{ext}")
    mime = (file.content_type or mimetypes.guess_type(safe_name)[0] or "application/octet-stream").lower()
    if "svg" in mime or "html" in mime or "javascript" in mime:
        raise HTTPException(status_code=400, detail="Executable/active document formats are not allowed")
    file_type = _detect_file_type(safe_name, mime)
    checksum = hashlib.sha256(file_bytes).hexdigest()

    from app.services.storage_router import invalidate_document_cache, upload_bytes_to_profile

    version_id = str(uuid.uuid4())
    stored = await upload_bytes_to_profile(
        profile=None,
        institute_id=institute_id,
        doc_id=doc_id,
        ext=ext,
        version_num=new_version_num,
        data=file_bytes,
        mime_type=mime,
    )
    checksum = stored["checksum_sha256"]
    storage_path = stored["storage_path"]
    file_url = stored["file_url"] or f"/api/documents/{doc_id}/download"
    storage_driver = stored["driver"]
    storage_profile_id = stored["profile_id"]
    storage_bucket = stored["bucket"]
    remote_key = stored["remote_key"]

    # Insert into document_versions
    v_sql = """
        INSERT INTO document_versions (
            id, document_id, version_number, file_url, file_name, file_size, mime_type, storage_path, checksum,
            change_summary, uploaded_by_id, storage_driver, storage_profile_id, storage_bucket, remote_key
        ) VALUES (%s, %s::uuid, %s, %s, %s, %s, %s, %s, %s, %s, %s::uuid, %s, %s::uuid, %s, %s)
        RETURNING *;
    """
    v_res = await exec_sql(v_sql, (
        version_id, doc_id, new_version_num, file_url, safe_name, file_size, mime, storage_path, checksum,
        change_summary, user_id, storage_driver, storage_profile_id, storage_bucket, remote_key,
    ))

    # Update current document pointers + storage provenance
    await exec_sql("""
        UPDATE user_documents
        SET version_number = %s, current_version_id = %s::uuid, file_size = %s, file_name = %s,
            file_type = %s, mime_type = %s, storage_path = %s, file_url = %s,
            storage_driver = %s, storage_profile_id = %s::uuid, storage_bucket = %s,
            remote_key = %s, checksum_sha256 = %s,
            updated_by = %s::uuid, updated_at = NOW()
        WHERE id = %s::uuid AND institute_id = %s;
    """, (
        new_version_num, version_id, file_size, safe_name, file_type, mime, storage_path, file_url,
        storage_driver, storage_profile_id, storage_bucket, remote_key, checksum,
        user_id, doc_id, institute_id,
    ), fetch=False)
    await collab_hub.invalidate_room(doc_id)
    await invalidate_document_cache(institute_id)

    await log_document_activity(
        institute_id=institute_id,
        document_id=doc_id,
        user_id=user_id,
        action="version_upload",
        action_details={"version": new_version_num, "change_summary": change_summary},
    )

    return {
        "success": True,
        "message": f"Version {new_version_num} uploaded successfully",
        "data": {"version": _serialize_datetime(v_res[0])}
    }


@router.get("/{doc_id}/versions")
async def list_versions(
    doc_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """List all version history for an accessible document."""
    await _require_document_access(institute_id, doc_id, user["id"], min_rank=1)

    sql = """
        SELECT v.id, v.document_id, v.version_number, v.file_url, v.file_name,
               v.file_size, v.mime_type, v.storage_path, v.checksum, v.change_summary,
               v.uploaded_by_id, v.created_at, v.storage_driver, v.storage_profile_id,
               v.storage_bucket, v.remote_key,
               (COALESCE(LENGTH(v.content_snapshot), 0) > 0 OR COALESCE(LENGTH(v.snapshot_storage_key), 0) > 0) AS has_snapshot,
               v.snapshot_storage_key, v.snapshot_compressed_bytes,
               p.full_name AS uploader_name
        FROM document_versions v
        LEFT JOIN profiles p ON p.id = v.uploaded_by_id
        WHERE v.document_id = %s::uuid
        ORDER BY v.version_number DESC;
    """
    rows = await exec_sql(sql, (doc_id,))
    return {"success": True, "data": {"versions": [_serialize_datetime(r) for r in rows]}}


@router.post("/{doc_id}/versions/{version_id}/restore")
async def restore_version(
    doc_id: str,
    version_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Restore a historical version to become the current document version (requires Editor+ permission)."""
    user_id = user["id"]
    await _require_document_access(institute_id, doc_id, user_id, min_rank=3)

    restored = await call_sp(
        "sp_restore_document_version",
        "%s::UUID, %s::UUID, %s::UUID, %s",
        (doc_id, version_id, user_id or None, institute_id),
    ) or {}
    if not restored.get("success"):
        raise HTTPException(status_code=404, detail=restored.get("error") or "Version not found")
    await _hydrate_restored_version_snapshot(doc_id, restored)
    restored_ver_num = restored.get("version_number")
    await collab_hub.invalidate_room(doc_id, restored_version=restored_ver_num)

    await log_document_activity(
        institute_id=institute_id,
        document_id=doc_id,
        user_id=user_id,
        action="version_restore",
        action_details={"restored_version": restored_ver_num},
    )

    return {"success": True, "message": f"Restored Version {restored_ver_num} as current document"}


# ============================================================================
# APPROVAL WORKFLOW
# ============================================================================

class ApprovalActionRequest(BaseModel):
    comments: Optional[str] = None
    reason: Optional[str] = None


@router.post("/{doc_id}/submit-approval")
async def submit_for_approval(
    doc_id: str,
    body: ApprovalActionRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Submit document for review and approval (requires Editor+ permission)."""
    user_id = user["id"]
    await _require_document_access(institute_id, doc_id, user_id, min_rank=3)

    doc_rows = await exec_sql(
        "SELECT title, approval_status FROM user_documents WHERE id = %s::uuid AND institute_id = %s LIMIT 1;",
        (doc_id, institute_id),
    )
    if not doc_rows:
        raise HTTPException(status_code=404, detail="Document not found")
    doc_title = doc_rows[0].get("title") or "Untitled Document"
    if str(doc_rows[0].get("approval_status") or "").lower() == "pending":
        raise HTTPException(status_code=400, detail="Document is already pending approval")

    await exec_sql("""
        UPDATE user_documents
        SET approval_status = 'Pending', approval_notes = %s, updated_at = NOW()
        WHERE id = %s::uuid AND institute_id = %s;
    """, (body.comments or "Submitted for review", doc_id, institute_id), fetch=False)

    app_id = str(uuid.uuid4())
    await exec_sql("""
        INSERT INTO document_approvals (id, document_id, institute_id, requester_id, status, comments)
        VALUES (%s, %s::uuid, %s, %s::uuid, 'Pending', %s);
    """, (app_id, doc_id, institute_id, user_id, body.comments or "Submitted for review"), fetch=False)

    await log_document_activity(
        institute_id=institute_id,
        document_id=doc_id,
        user_id=user_id,
        action="submit_approval",
        action_details={"notes": body.comments},
    )
    try:
        from app.services.notification_hub import emit_role_notifications
        await emit_role_notifications(
            institute_id=institute_id,
            roles=("admin", "super_admin", "director", "manager"),
            title=f"Document Approval Requested: {doc_title}",
            message=body.comments or f"{user.get('full_name') or user.get('email') or 'User'} submitted '{doc_title}' for approval.",
            notif_type="document_approval",
            category="Documents",
            priority="normal",
            reference_id=doc_id,
            reference_type="document_approval",
            action_url=f"/admin/documents?doc_id={doc_id}",
            portal_scope="admin",
            exclude_user_id=str(user_id),
        )
    except Exception:
        pass

    return {"success": True, "message": "Document submitted for approval"}


@router.post("/{doc_id}/approve")
async def approve_document(
    doc_id: str,
    body: ApprovalActionRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Approve a pending document (requires Manager permission or Platform/Partner Owner)."""
    user_id = user["id"]
    is_owner = bool(user.get("is_company_owner") or user.get("is_partner_owner") or user.get("is_platform_owner"))
    if not is_owner:
        doc_check, _ = await _require_document_access(institute_id, doc_id, user_id, min_rank=4, include_deleted=True)
        if doc_check.get("is_deleted"):
            raise HTTPException(status_code=400, detail="Cannot share a document that is in Trash. Restore it first.")

    res = await call_sp(
        "fn_decide_document_approval",
        "%s, %s::UUID, %s::UUID, %s, %s, %s::BOOLEAN",
        (str(institute_id), doc_id, user_id, "approve", body.comments, is_owner),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("status_code") or 400), detail=res.get("error") or "Document approval failed")

    doc_title = res.get("title") or "Document"
    req_uid = res.get("requester_id")

    await log_document_activity(
        institute_id=institute_id,
        document_id=doc_id,
        user_id=user_id,
        action="approved",
        action_details={"comments": body.comments},
    )
    if req_uid and str(req_uid) != str(user_id):
        try:
            from app.services.notification_hub import emit_notification
            await emit_notification(
                title=f"Document Approved: {doc_title}",
                message=body.comments or f"Your document '{doc_title}' has been approved.",
                notif_type="document_approval",
                category="Documents",
                priority="normal",
                institute_id=institute_id,
                user_id=str(req_uid),
                reference_id=doc_id,
                reference_type="document",
                action_url=f"/admin/documents?doc_id={doc_id}",
                actor_id=user_id,
                actor_name=user.get("full_name"),
            )
        except Exception:
            pass

    return {"success": True, "message": "Document approved successfully"}


@router.post("/{doc_id}/reject")
async def reject_document(
    doc_id: str,
    body: ApprovalActionRequest,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Reject a pending document with mandatory reason (requires Manager permission or Platform/Partner Owner)."""
    user_id = user["id"]
    is_owner = bool(user.get("is_company_owner") or user.get("is_partner_owner") or user.get("is_platform_owner"))
    if not is_owner:
        doc_check, _ = await _require_document_access(institute_id, doc_id, user_id, min_rank=4, include_deleted=True)
        if doc_check.get("is_deleted"):
            raise HTTPException(status_code=400, detail="Cannot share a document that is in Trash. Restore it first.")

    reason = (body.reason or body.comments or "").strip()
    if not reason:
        raise HTTPException(status_code=400, detail="Rejection reason is mandatory")

    res = await call_sp(
        "fn_decide_document_approval",
        "%s, %s::UUID, %s::UUID, %s, %s, %s::BOOLEAN",
        (str(institute_id), doc_id, user_id, "reject", reason, is_owner),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("status_code") or 400), detail=res.get("error") or "Document rejection failed")

    doc_title = res.get("title") or "Document"
    req_uid = res.get("requester_id")

    await log_document_activity(
        institute_id=institute_id,
        document_id=doc_id,
        user_id=user_id,
        action="rejected",
        action_details={"rejection_reason": reason},
    )
    if req_uid and str(req_uid) != str(user_id):
        try:
            from app.services.notification_hub import emit_notification
            await emit_notification(
                title=f"Document Rejected: {doc_title}",
                message=f"'{doc_title}' requires revision: {reason}",
                notif_type="document_approval",
                category="Documents",
                priority="high",
                institute_id=institute_id,
                user_id=str(req_uid),
                reference_id=doc_id,
                reference_type="document",
                action_url=f"/admin/documents?doc_id={doc_id}",
                actor_id=user_id,
                actor_name=user.get("full_name"),
            )
        except Exception:
            pass

    return {"success": True, "message": "Document rejected with reason recorded"}


# ============================================================================
# AUDIT & ACTIVITY TIMELINE
# ============================================================================

@router.get("/{doc_id}/activity")
async def get_document_activity(
    doc_id: str,
    user=Depends(get_current_user),
    institute_id=Depends(require_institute_id),
):
    """Retrieve full chronological activity history for an accessible document."""
    await _require_document_access(institute_id, doc_id, user["id"], min_rank=1)

    sql = """
        SELECT a.*, p.full_name AS user_name, p.role AS user_role, p.avatar_url
        FROM document_activity_logs a
        LEFT JOIN profiles p ON p.id = a.user_id
        WHERE a.document_id = %s::uuid AND a.institute_id = %s
        ORDER BY a.created_at DESC;
    """
    rows = await exec_sql(sql, (doc_id, institute_id))
    return {"success": True, "data": {"activities": [_serialize_datetime(r) for r in rows]}}
