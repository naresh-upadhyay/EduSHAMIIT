"""
Platform Operations Endpoints
=============================
Global Configuration (+ version history & secret masking), Immutable Audit Logs,
Data & Storage / Backups / Deletion Requests, Support Tickets (+ internal notes),
Legal & DPDP Compliance, Platform Notifications, and Platform Security Center.

All database reads & writes go through PostgreSQL stored procedures.
"""

from __future__ import annotations

import base64
import csv
import io
import json
import secrets
import uuid
from typing import Any, Dict, List, Optional

import httpx
from fastapi import APIRouter, Depends, File, HTTPException, Query, Request, UploadFile
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, field_validator

from app.config import settings
from app.core.platform_security import (
    actor_partner_scope,
    enforce_partner_owns_institute,
    get_platform_user,
    is_root_platform_owner,
    record_platform_audit,
    require_platform_permission,
    require_root_platform_owner,
)
from app.middleware.auth import get_public_supabase_url
from app.platform.auth import _verify_totp
from app.services.db_pool import call_sp, exec_one, exec_sql

router = APIRouter(tags=["Platform Operations"])


# ---- Schemas ----
class SettingSaveRequest(BaseModel):
    value_json: Dict[str, Any]
    change_note: Optional[str] = None


class BackupCreateRequest(BaseModel):
    scope: str = "full_platform"
    institute_id: Optional[str] = None
    backup_type: str = "manual"
    retention_days: int = 30
    notes: Optional[str] = None


class DeletionRequestCreate(BaseModel):
    institute_id: Optional[str] = None
    target_scope: str = "user"
    target_user_id: Optional[str] = None
    target_email: Optional[str] = None
    requester_name: str
    requester_email: str
    reason: str


class DeletionProcessRequest(BaseModel):
    action: str  # check_dependencies | approve | reject | legal_hold | release_hold | execute
    legal_hold: bool = False
    legal_hold_reason: Optional[str] = None


class StorageQuotaUpdateRequest(BaseModel):
    quota_mb: float


class BackupPolicySaveRequest(BaseModel):
    auto_backup_enabled: Optional[bool] = None
    schedule_frequency: Optional[str] = None
    schedule_time_ist: Optional[str] = None
    rpo_target_minutes: Optional[int] = None
    rto_target_minutes: Optional[int] = None
    default_retention_days: Optional[int] = None
    pitr_wal_enabled: Optional[bool] = None


class TicketCreateRequest(BaseModel):
    subject: str
    description: Optional[str] = None
    category: str = "Others"
    priority: str = "Low"
    institute_id: Optional[str] = None
    requested_by_id: Optional[str] = None
    assigned_to_id: Optional[str] = None


class TicketUpdateRequest(BaseModel):
    status: Optional[str] = None
    priority: Optional[str] = None
    category: Optional[str] = None
    assigned_to_id: Optional[str] = None
    escalated_to: Optional[str] = None
    escalation_level: Optional[int] = None
    resolution_summary: Optional[str] = None


class TicketNoteRequest(BaseModel):
    note: str
    is_escalation_note: bool = False


class TicketReplyRequest(BaseModel):
    message: str


class TicketMessagePostRequest(BaseModel):
    sender_id: Optional[str] = None
    message: str
    message_type: str = "conversation"

    @field_validator("message_type")
    @classmethod
    def _validate_msg_type(cls, v: str) -> str:
        norm = (v or "conversation").strip().lower()
        if norm not in ("conversation", "note"):
            raise ValueError("message_type must be 'conversation' or 'note'")
        return norm


class AgreementUpsertRequest(BaseModel):
    agreement_id: Optional[str] = None
    code: str
    agreement_type: str
    title: str
    summary: Optional[str] = None
    is_mandatory: bool = True
    status: str = "active"


class AgreementVersionPublishRequest(BaseModel):
    version_number: str
    content_markdown: str
    jurisdiction: str = "India (DPDP Act 2023)"
    change_summary: Optional[str] = None


class AgreementAcceptRequest(BaseModel):
    institute_id: str
    agreement_id: str
    version_id: str
    accepted_by_name: str
    accepted_by_email: str
    accepted_by_role: str = "institute_admin"


class AgreementRemindRequest(BaseModel):
    institute_id: str
    agreement_id: Optional[str] = None


class DpdpRequestUpsert(BaseModel):
    request_id: Optional[str] = None
    institute_id: Optional[str] = None
    subject_email: str = ""
    subject_type: str = "parent_guardian"
    request_type: str = "access"
    status: str = "submitted"
    description: str = ""
    guardian_verification_status: str = "pending"
    verified_by_method: Optional[str] = None
    resolution_notes: Optional[str] = None


class BreachIncidentUpsert(BaseModel):
    incident_id: Optional[str] = None
    title: str
    severity: str = "medium"
    status: str = "investigating"
    affected_institute_ids: List[str] = []
    affected_records_estimate: int = 0
    includes_children_data: bool = False
    summary: str
    containment_actions: Optional[str] = None
    dpdp_board_notified: bool = False
    principals_notified: bool = False


class RetentionPolicyUpsert(BaseModel):
    policy_id: Optional[str] = None
    policy_code: str
    data_category: str
    retention_days: int
    post_expiry_action: str = "anonymize"
    legal_basis: str
    applies_to_minors: bool = False
    is_active: bool = True


class RetentionExecuteRequest(BaseModel):
    dry_run: bool = True


class SubprocessorUpsert(BaseModel):
    subprocessor_id: Optional[str] = None
    vendor_name: str
    service_purpose: str
    data_categories: str = "Tenant Metadata"
    data_region: str = "Mumbai, India (ap-south-1)"
    transfer_mechanism: str = "India Data Residency"
    certifications: str = "ISO 27001, SOC 2 Type II"
    risk_level: str = "low"
    status: str = "active"
    notice_period_days: int = 30
    contact_email: Optional[str] = None


class RopaUpsert(BaseModel):
    ropa_id: Optional[str] = None
    activity_code: str = ""
    activity_name: str
    platform_role: str = "data_processor"
    purpose_of_processing: str
    lawful_basis: str = "Institute Contract & Explicit Consent (DPDP Sec. 4 & 6)"
    data_subjects: str = "Students (<18), Parents/Guardians, Teachers"
    personal_data_categories: str
    processes_children_data: bool = False
    parental_consent_required: bool = False
    retention_period: str = "As per Retention Schedule"
    security_controls: str = "AES-256, TLS 1.3, Tenant RLS"
    cross_border_transfer: str = "None (India Region)"
    status: str = "active"


class GrievanceOfficerUpsert(BaseModel):
    officer_name: str
    designation: str = "Group Data Protection & Grievance Officer (DPDP Act Sec. 13)"
    email: str
    phone: str
    office_address: str = ""
    breach_sla_hours: int = 72
    dsar_sla_days: int = 30
    minor_age_threshold: int = 18
    subprocessor_notice_days: int = 30
    consent_manager_integrated: bool = True
    child_profiling_blocked: bool = True
    last_dpia_audit_at: Optional[str] = None
    iso27001_certified: bool = True
    soc2_type2_attested: bool = True


class NotificationSendRequest(BaseModel):
    title: str
    message: str
    category: str = "announcement"
    severity: str = "info"
    target_scope: str = "all_institutes"
    target_institute_ids: List[str] = []
    channels: List[str] = ["in_app"]
    template_code: Optional[str] = None
    action_url: Optional[str] = None


class MfaVerifyBody(BaseModel):
    totp_code: str
    backup_codes: Optional[List[str]] = None


# ============================================================================
# GLOBAL CONFIGURATION
# ============================================================================
@router.get("/config")
async def get_global_config(
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp("fn_platform_get_settings", "%s::UUID, %s::BOOLEAN", (pid, is_root))
    return {"success": True, "data": data or {"settings": [], "versions": []}}


@router.put("/config/{setting_key}")
async def save_global_config(
    setting_key: str,
    body: SettingSaveRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_save_setting",
        "%s, %s::JSONB, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (setting_key, json.dumps(body.value_json), body.change_note, actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to save configuration"))

    await record_platform_audit(
        actor,
        "GLOBAL_CONFIG_UPDATED",
        "platform_settings",
        setting_key,
        reason=body.change_note,
        request=request,
        metadata={"version": res.get("version")},
    )
    return {"success": True, "data": res}


@router.post("/config/{setting_key}/rollback/{version}")
async def rollback_global_config(
    setting_key: str,
    version: int,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_rollback_setting",
        "%s, %s::INT, %s::UUID, %s::UUID, %s::BOOLEAN",
        (setting_key, version, actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Version rollback failed"))

    await record_platform_audit(
        actor,
        "GLOBAL_CONFIG_ROLLBACK",
        "platform_settings",
        setting_key,
        reason=f"Rolled back to version {version}",
        request=request,
    )
    return {"success": True, "data": res}


@router.post("/config/{setting_key}/test-connection")
async def test_config_provider_connection(
    setting_key: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_test_provider_connection",
        "%s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (setting_key, actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Unknown configuration namespace"))

    await record_platform_audit(
        actor,
        "GLOBAL_CONFIG_PROVIDER_TESTED",
        "platform_settings",
        setting_key,
        request=request,
        metadata={"healthy": res.get("healthy")},
    )
    return {"success": True, "data": res}


@router.get("/config/export")
async def export_global_config_snapshot(
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp("fn_platform_get_settings", "%s::UUID, %s::BOOLEAN", (pid, is_root)) or {}
    buf = json.dumps(
        {
            "exported_by": "EduSHAMIIT Platform Control Plane",
            "summary": data.get("summary") or {},
            "settings": data.get("settings") or [],
        },
        indent=2,
        default=str,
    )
    return StreamingResponse(
        iter([buf]),
        media_type="application/json",
        headers={"Content-Disposition": "attachment; filename=edushamiit_global_config_snapshot.json"},
    )


# ============================================================================
# IMMUTABLE PLATFORM AUDIT LOGS
# ============================================================================
@router.get("/audit-logs")
async def list_platform_audit_logs(
    search: Optional[str] = Query(None),
    institute_id: Optional[str] = Query(None),
    actor_type: Optional[str] = Query(None),
    action: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    support_session_id: Optional[str] = Query(None),
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(25, ge=1, le=200),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.audit.read")),
):
    if institute_id:
        await enforce_partner_owns_institute(actor, institute_id)
    pid, is_root = actor_partner_scope(actor)
    sd = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    data = await call_sp(
        "fn_platform_list_audit_logs",
        "%s, %s::UUID, %s, %s, %s, %s::UUID, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s::INT, %s::INT, %s, %s, %s::UUID, %s::BOOLEAN",
        (search, institute_id, actor_type, action, status, support_session_id, start_date, end_date, page, page_size, sort_by or "created_at", sd, pid, is_root),
    )
    return {"success": True, "data": data or {"items": [], "total": 0, "page": page, "page_size": page_size}}


@router.get("/audit-logs/export")
async def export_platform_audit_logs(
    request: Request,
    institute_id: Optional[str] = Query(None),
    action: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.audit.export")),
):
    if institute_id:
        await enforce_partner_owns_institute(actor, institute_id)
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp(
        "fn_platform_list_audit_logs",
        "%s, %s::UUID, %s, %s, %s, %s::UUID, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s::INT, %s::INT, %s, %s, %s::UUID, %s::BOOLEAN",
        (None, institute_id, None, action, None, None, None, None, 1, 200, "created_at", "DESC", pid, is_root),
    )
    items = (data or {}).get("items") or []
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["Timestamp", "Actor Email", "Actor Type", "Action", "Resource", "Resource ID", "Institute", "Support Session", "Status", "Correlation ID", "Reason"])
    for r in items:
        w.writerow([
            r.get("created_at"), r.get("actor_email"), r.get("actor_type"),
            r.get("action"), r.get("resource"), r.get("resource_id"),
            r.get("target_institute_name") or r.get("target_institute_id"),
            r.get("support_session_id"), r.get("status"), r.get("correlation_id"), r.get("reason"),
        ])
    await record_platform_audit(actor, "AUDIT_LOGS_EXPORTED", "platform_audit_logs", None, request=request)
    buf.seek(0)
    return StreamingResponse(
        iter([buf.getvalue()]),
        media_type="text/csv",
        headers={"Content-Disposition": "attachment; filename=platform_audit_logs.csv"},
    )


# ============================================================================
# DATA, STORAGE, BACKUPS & DELETION WORKFLOWS
# ============================================================================
@router.get("/data-storage")
async def get_data_and_storage(
    actor: dict = Depends(require_platform_permission("platform.data.read")),
):
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp("fn_platform_get_data_storage_overview", "%s::UUID, %s::BOOLEAN", (pid, is_root))
    return {"success": True, "data": data or {}}


@router.post("/data-storage/backups")
async def create_backup_snapshot(
    body: BackupCreateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.data.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    if body.institute_id:
        await enforce_partner_owns_institute(actor, body.institute_id)
    res = await call_sp(
        "fn_platform_create_backup",
        "%s, %s::UUID, %s, %s::INT, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (body.scope, body.institute_id, body.backup_type, body.retention_days, body.notes, actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Backup creation failed"))
    await record_platform_audit(
        actor,
        "BACKUP_TRIGGERED",
        "backup_records",
        str((res or {}).get("backup_id")),
        target_institute_id=body.institute_id,
        request=request,
        metadata=res,
    )
    return {"success": True, "data": res}


@router.post("/data-storage/deletion-requests")
async def create_deletion_request(
    body: DeletionRequestCreate,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.data.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    if body.institute_id:
        await enforce_partner_owns_institute(actor, body.institute_id)
    elif not is_root:
        raise HTTPException(status_code=400, detail="institute_id is required for partner deletion requests")
    res = await call_sp(
        "fn_platform_create_deletion_request",
        "%s::UUID, %s, %s::UUID, %s, %s, %s, %s, %s::UUID",
        (body.institute_id, body.target_scope, body.target_user_id, body.target_email, body.requester_name, body.requester_email, body.reason, pid),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to create deletion request"))
    await record_platform_audit(
        actor,
        "DATA_DELETION_REQUEST_CREATED",
        "data_deletion_requests",
        str((res or {}).get("id")),
        target_institute_id=body.institute_id,
        reason=body.reason,
        request=request,
    )
    return {"success": True, "data": res}


@router.post("/data-storage/deletion-requests/{request_id}/process")
async def process_deletion_request(
    request_id: str,
    body: DeletionProcessRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.data.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    if not is_root:
        owned = await exec_sql(
            "SELECT id FROM public.data_deletion_requests WHERE id = %s::UUID AND partner_id = %s::UUID LIMIT 1;",
            (request_id, pid),
        )
        if not owned:
            raise HTTPException(status_code=404, detail="Deletion request not found")
    act = (body.action or "").strip().lower()
    if act == "reject" and not (body.legal_hold_reason or "").strip():
        raise HTTPException(status_code=400, detail="Rejection reason is required in legal_hold_reason when rejecting a deletion request")
    res = await call_sp(
        "fn_platform_process_deletion_request",
        "%s::UUID, %s, %s::BOOLEAN, %s, %s::UUID",
        (request_id, body.action, body.legal_hold, body.legal_hold_reason, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Deletion workflow failed"))
    try:
        if act in ("approve", "reject", "completed", "execute"):
            drow = await exec_sql("SELECT requester_name, requester_email, request_code FROM public.data_deletion_requests WHERE id = %s::UUID LIMIT 1;", (request_id,)) or []
            if drow and drow[0].get("requester_email") and "@" in str(drow[0]["requester_email"]):
                import asyncio as _asyncio
                from app.services.email_service import get_email_service
                await _asyncio.to_thread(
                    get_email_service().send_email,
                    to_email=str(drow[0]["requester_email"]),
                    subject=f"DPDP Deletion Request {drow[0].get('request_code') or request_id[:8]} — {str(res.get('status') or act).title()}",
                    html_content=f"<p>Hello {drow[0].get('requester_name') or 'Requester'},</p><p>Your deletion request status is now <strong>{res.get('status') or act}</strong>.</p>",
                )
    except Exception:
        pass
    await record_platform_audit(
        actor,
        f"DATA_DELETION_{body.action.upper()}",
        "data_deletion_requests",
        request_id,
        reason=body.legal_hold_reason,
        request=request,
        metadata=res,
    )
    return {"success": True, "data": res}


@router.post("/data-storage/recalculate")
async def recalculate_institute_storage(
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.data.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_recalculate_storage", "%s::UUID, %s::UUID, %s::BOOLEAN", (actor["id"], pid, is_root))
    await record_platform_audit(
        actor,
        "STORAGE_TELEMETRY_RECALCULATED",
        "institute_storage_usage",
        "all",
        request=request,
        metadata=res,
    )
    return {"success": True, "data": res or {}}


@router.put("/data-storage/institutes/{institute_id}/quota")
async def update_institute_storage_quota(
    institute_id: str,
    body: StorageQuotaUpdateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.data.manage")),
):
    await enforce_partner_owns_institute(actor, institute_id)
    res = await call_sp(
        "fn_platform_update_institute_storage_quota",
        "%s::UUID, %s::NUMERIC, %s::UUID",
        (institute_id, body.quota_mb, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to update storage quota"))
    await record_platform_audit(
        actor,
        "INSTITUTE_STORAGE_QUOTA_UPDATED",
        "institute_storage_usage",
        institute_id,
        target_institute_id=institute_id,
        request=request,
        metadata=res,
    )
    return {"success": True, "data": res}


@router.put("/data-storage/policy")
async def save_backup_dr_policy(
    body: BackupPolicySaveRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.data.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_save_backup_policy",
        "%s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN",
        (json.dumps(body.model_dump(exclude_none=True)), actor["id"], pid, is_root),
    )
    await record_platform_audit(
        actor,
        "BACKUP_DR_POLICY_UPDATED",
        "platform_backup_policies",
        "default_platform_dr",
        request=request,
        metadata=res,
    )
    return {"success": True, "data": res or {}}


@router.post("/data-storage/backups/{backup_id}/verify")
async def verify_backup_snapshot(
    backup_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.data.read")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_verify_or_drill_backup",
        "%s::UUID, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (backup_id, "verify", actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Backup not found"))
    await record_platform_audit(
        actor,
        "BACKUP_CHECKSUM_VERIFIED",
        "backup_records",
        backup_id,
        request=request,
        metadata=res,
    )
    return {"success": True, "data": res}


@router.post("/data-storage/backups/{backup_id}/drill")
async def run_backup_restore_drill(
    backup_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.data.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_verify_or_drill_backup",
        "%s::UUID, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (backup_id, "drill", actor["id"], pid, is_root),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Backup not found"))
    await record_platform_audit(
        actor,
        "BACKUP_DR_RESTORE_DRILL",
        "backup_records",
        backup_id,
        request=request,
        metadata=res,
    )
    return {"success": True, "data": res}


@router.delete("/data-storage/backups/{backup_id}")
async def delete_backup_record(
    backup_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.data.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    if is_root:
        await exec_sql("DELETE FROM public.backup_records WHERE id = %s::UUID AND partner_id IS NULL", (backup_id,), fetch=False)
    else:
        rows = await exec_sql(
            "DELETE FROM public.backup_records WHERE id = %s::UUID AND partner_id = %s::UUID RETURNING id;",
            (backup_id, pid),
        )
        if not rows:
            raise HTTPException(status_code=404, detail="Backup record not found")
    await record_platform_audit(actor, "BACKUP_DELETED", "backup_records", backup_id, request=request)
    return {"success": True}


@router.post("/data-storage/bulk-action")
async def bulk_data_storage_action(
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.data.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    action = str(payload.get("action") or "").strip().lower()
    ids = [str(i) for i in (payload.get("ids") or payload.get("institute_ids") or []) if i]
    if not ids:
        raise HTTPException(status_code=400, detail="Select at least one record")
    if action == "backup":
        for sid in ids:
            await enforce_partner_owns_institute(actor, sid)
    sp_res = await call_sp(
        "fn_platform_bulk_data_storage_action",
        "%s, %s::UUID[], %s::UUID, %s::UUID, %s::BOOLEAN",
        (action, ids, actor["id"], pid, is_root),
    ) or {}
    if sp_res.get("unsupported"):
        raise HTTPException(status_code=400, detail="Unsupported data-storage bulk action")
    results = sp_res.get("results") or []

    await record_platform_audit(actor, f"DATA_STORAGE_BULK_{action.upper()}", "data_storage", None, request=request, metadata={"ids": ids})
    return {"success": True, "data": {"results": results, "processed": int(sp_res.get("processed") or len(ids))}}


@router.post("/data-storage/integrity-scan")
async def trigger_tenant_integrity_scan(
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.data.read")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_validate_tenant_integrity", "%s::UUID, %s::BOOLEAN", (pid, is_root))
    await record_platform_audit(
        actor,
        "TENANT_ISOLATION_SCAN_RUN",
        "tenant_integrity",
        "all",
        request=request,
        metadata={"tables_checked": (res or {}).get("tables_checked"), "issues_count": (res or {}).get("issues_count")},
    )
    return {"success": True, "data": res or {}}


@router.get("/data-storage/export")
async def export_data_storage_report(
    actor: dict = Depends(require_platform_permission("platform.data.read")),
):
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp("fn_platform_get_data_storage_overview", "%s::UUID, %s::BOOLEAN", (pid, is_root)) or {}
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["SECTION", "IDENTIFIER", "METRIC_1", "METRIC_2", "METRIC_3", "STATUS", "TIMESTAMP_OR_NOTES"])
    for s in data.get("institute_storage") or []:
        w.writerow([
            "INSTITUTE_STORAGE",
            f"{s.get('institute_name')} ({s.get('institute_code')})",
            f"Used {s.get('used_mb')} MB",
            f"Quota {s.get('quota_mb')} MB",
            f"{s.get('utilization_pct')}%",
            s.get("status"),
            s.get("last_calculated_at") or "",
        ])
    for b in data.get("backups") or []:
        w.writerow([
            "BACKUP_RECORD",
            b.get("backup_code"),
            f"{b.get('scope')} / {b.get('backup_type')}",
            f"{b.get('size_mb')} MB",
            f"SHA256:{str(b.get('checksum_sha256') or '')[:16]}",
            b.get("status"),
            b.get("retention_until") or "",
        ])
    for t in (data.get("tenant_integrity") or {}).get("tables") or []:
        w.writerow([
            "TENANT_ISOLATION",
            t.get("table_name"),
            f"Rows:{t.get('live_rows')}",
            f"RLS:{t.get('rls_enabled')} (Policies:{t.get('policy_count')})",
            f"Null:{t.get('null_institute_id_count')}/Orphan:{t.get('orphaned_institute_id_count')}",
            t.get("status"),
            "",
        ])
    buf.seek(0)
    return StreamingResponse(
        iter([buf.getvalue()]),
        media_type="text/csv",
        headers={"Content-Disposition": "attachment; filename=edushamiit_data_backup_governance.csv"},
    )


# ============================================================================
# SUPPORT TICKETS & INTERNAL NOTES
# ============================================================================
@router.get("/tickets")
async def list_platform_tickets(
    institute_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(50, ge=1, le=200),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.tickets.read")),
):
    sid = None if not institute_id or institute_id == "All Institutions" else institute_id
    if sid:
        await enforce_partner_owns_institute(actor, sid)
    pid, is_root = actor_partner_scope(actor)
    sd = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    data = await call_sp(
        "fn_platform_tickets_dashboard",
        "%s::UUID, %s, %s, %s, %s, %s::INT, %s::INT, %s, %s, %s::UUID, %s::BOOLEAN",
        (sid, status, priority, category, search, page, page_size, sort_by or "created_at", sd, pid, is_root),
    )
    return {"success": True, "data": data or {"tickets": [], "total_records": 0, "stats": {}}}


@router.get("/tickets/assignees")
async def list_platform_ticket_assignees(
    actor: dict = Depends(require_platform_permission("platform.tickets.read")),
):
    pid, is_root = actor_partner_scope(actor)
    items = await call_sp("fn_platform_ticket_assignees_list", "%s::UUID, %s::BOOLEAN", (pid, is_root)) or []
    return {"success": True, "data": items}


@router.post("/tickets")
async def create_platform_ticket(
    body: TicketCreateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.tickets.manage")),
):
    if not (body.subject or "").strip():
        raise HTTPException(status_code=400, detail="Ticket subject is required")
    sid = None if not body.institute_id or body.institute_id == "All Institutions" else _validate_ticket_uuid(body.institute_id, "institute_id")
    if sid:
        await enforce_partner_owns_institute(actor, sid)
    elif not is_root_platform_owner(actor):
        raise HTTPException(status_code=400, detail="institute_id is required for partner support tickets")
    req_by = _validate_ticket_uuid(body.requested_by_id, "requested_by_id") if body.requested_by_id else actor["id"]
    asg_id = _validate_ticket_uuid(body.assigned_to_id, "assigned_to_id") if body.assigned_to_id else None
    res = await call_sp(
        "fn_platform_create_ticket",
        "%s::UUID, %s, %s, %s, %s, %s::UUID, %s::UUID, %s::UUID",
        (sid, body.subject, body.description, body.category, body.priority, req_by, asg_id, actor["id"]),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Failed to create ticket")
    created = res.get("data") or {}
    await record_platform_audit(actor, "TICKET_CREATED", "it_support_tickets", str(created.get("id") or ""), target_institute_id=sid, request=request)
    return {"success": True, "data": created}


@router.get("/tickets/{ticket_id}")
async def get_platform_ticket_detail(
    ticket_id: str,
    actor: dict = Depends(require_platform_permission("platform.tickets.read")),
):
    ticket_id = _validate_ticket_uuid(ticket_id, "ticket_id")
    data = await call_sp("fn_platform_get_ticket_detail", "%s::UUID", (ticket_id,))
    if not isinstance(data, dict) or not data.get("found"):
        raise HTTPException(status_code=404, detail="Support ticket not found")
    t_inst = (data.get("ticket") or {}).get("institute_id") or data.get("institute_id")
    if not is_root_platform_owner(actor):
        if not t_inst:
            raise HTTPException(status_code=403, detail="Access denied")
        await enforce_partner_owns_institute(actor, str(t_inst))
    return {"success": True, "data": data}


def _validate_ticket_uuid(raw_id: str, label: str = "ticket_id") -> str:
    try:
        return str(uuid.UUID(str(raw_id).strip()))
    except Exception:
        raise HTTPException(status_code=400, detail=f"Invalid {label} format")


async def _assert_partner_owns_ticket(actor: dict, ticket_id: str) -> None:
    ticket_id = _validate_ticket_uuid(ticket_id, "ticket_id")
    if is_root_platform_owner(actor):
        return
    rows = await exec_sql(
        "SELECT institute_id::text AS institute_id FROM public.it_support_tickets WHERE id = %s::uuid LIMIT 1;",
        (ticket_id,),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Support ticket not found")
    inst_id = rows[0].get("institute_id")
    if not inst_id:
        raise HTTPException(status_code=403, detail="Access denied")
    await enforce_partner_owns_institute(actor, str(inst_id))


@router.put("/tickets/{ticket_id}")
async def update_platform_ticket(
    ticket_id: str,
    body: TicketUpdateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.tickets.manage")),
):
    await _assert_partner_owns_ticket(actor, ticket_id)
    clear_assignee = body.assigned_to_id == ""
    asg_uuid = None if clear_assignee or not body.assigned_to_id else _validate_ticket_uuid(body.assigned_to_id, "assigned_to_id")
    esc_uuid = _validate_ticket_uuid(body.escalated_to, "escalated_to") if body.escalated_to else None
    res = await call_sp(
        "fn_platform_update_ticket_full",
        "%s::UUID, %s, %s, %s, %s::UUID, %s::BOOLEAN, %s::UUID, %s::INT, %s, %s::UUID",
        (
            ticket_id,
            body.status,
            body.priority,
            body.category,
            asg_uuid,
            clear_assignee,
            esc_uuid,
            body.escalation_level,
            body.resolution_summary,
            actor["id"],
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        err_msg = str((res or {}).get("error", "Ticket update failed"))
        code = 404 if "not found" in err_msg.lower() else 400
        raise HTTPException(status_code=code, detail=err_msg)
    await record_platform_audit(actor, "TICKET_UPDATED", "it_support_tickets", ticket_id, request=request)
    return {"success": True, "data": res.get("data") or res}


@router.delete("/tickets/{ticket_id}")
async def delete_platform_ticket(
    ticket_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.tickets.manage")),
):
    await _assert_partner_owns_ticket(actor, ticket_id)
    res = await call_sp("fn_platform_delete_ticket", "%s::UUID, %s::UUID", (ticket_id, actor["id"])) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Ticket not found")
    await record_platform_audit(actor, "TICKET_DELETED", "it_support_tickets", ticket_id, request=request)
    return {"success": True, "detail": res.get("detail") or "Ticket deleted successfully"}


@router.post("/tickets/bulk-action")
async def bulk_action_platform_tickets(
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.tickets.manage")),
):
    raw_ids = [str(i) for i in (payload.get("ticket_ids") or payload.get("ids") or []) if i]
    action = str(payload.get("action") or "").strip().lower()
    if not raw_ids:
        raise HTTPException(status_code=400, detail="Select at least one ticket")
    if action not in ("delete", "status", "priority", "assign"):
        raise HTTPException(status_code=400, detail="Unsupported ticket bulk action")
    ids = [_validate_ticket_uuid(tid, "ticket_id") for tid in raw_ids]
    target_status = None
    target_priority = None
    target_assignee = None
    if action == "status":
        target_status = str(payload.get("status") or "Closed").strip()
        if target_status not in ("Open", "In Progress", "Pending User", "Escalated", "Resolved", "Closed"):
            raise HTTPException(status_code=400, detail=f"Invalid ticket status: {target_status}")
    elif action == "priority":
        target_priority = str(payload.get("priority") or "High").strip()
        if target_priority not in ("Low", "Medium", "High", "Critical"):
            raise HTTPException(status_code=400, detail=f"Invalid ticket priority: {target_priority}")
    elif action == "assign":
        raw_asg = payload.get("assigned_to_id")
        target_assignee = _validate_ticket_uuid(str(raw_asg), "assigned_to_id") if raw_asg else None
    pid, is_root = actor_partner_scope(actor)
    try:
        bulk_res = await call_sp(
            "fn_platform_bulk_action_tickets",
            "%s::UUID[], %s, %s::UUID, %s::UUID, %s::BOOLEAN, %s, %s, %s::UUID",
            (ids, action, actor["id"], pid, is_root, target_status, target_priority, target_assignee),
        ) or {"results": [], "processed": len(ids)}
    except Exception as e:
        msg = str(e)
        if "NOT_FOUND:" in msg:
            raise HTTPException(status_code=404, detail="Ticket not found")
        if "FORBIDDEN:" in msg:
            raise HTTPException(status_code=403, detail="Access denied: ticket belongs to another partner organization")
        raise
    results = bulk_res.get("results") or []
    await record_platform_audit(actor, f"TICKET_BULK_{action.upper()}", "it_support_tickets", None, request=request, metadata={"ticket_ids": ids})
    return {"success": True, "data": {"results": results, "processed": int(bulk_res.get("processed") or len(ids))}}


@router.get("/tickets/{ticket_id}/messages")
async def list_platform_ticket_messages(
    ticket_id: str,
    actor: dict = Depends(require_platform_permission("platform.tickets.read")),
):
    await _assert_partner_owns_ticket(actor, ticket_id)
    items = await call_sp("fn_platform_ticket_messages_list", "%s::UUID", (ticket_id,)) or []
    return {"success": True, "data": items}


@router.post("/tickets/{ticket_id}/messages")
async def post_platform_ticket_message(
    ticket_id: str,
    body: TicketMessagePostRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.tickets.manage")),
):
    ticket_id = _validate_ticket_uuid(ticket_id, "ticket_id")
    if not (body.message or "").strip():
        raise HTTPException(status_code=400, detail="Message cannot be empty")
    await _assert_partner_owns_ticket(actor, ticket_id)
    sender = _validate_ticket_uuid(body.sender_id, "sender_id") if body.sender_id else actor["id"]
    res = await call_sp(
        "fn_platform_ticket_message_post",
        "%s::UUID, %s::UUID, %s, %s",
        (ticket_id, sender, body.message.strip(), body.message_type),
    ) or {}
    if not res.get("success"):
        err_msg = str(res.get("error") or "Failed to post message")
        code = 404 if "not found" in err_msg.lower() else 400
        raise HTTPException(status_code=code, detail=err_msg)
    try:
        from app.services.notification_hub import emit_notification
        trows = await exec_sql(
            "SELECT ticket_code, subject, institute_id::TEXT AS institute_id, requested_by_id::TEXT AS requested_by_id, assigned_to_id::TEXT AS assigned_to_id FROM public.it_support_tickets WHERE id = %s::UUID LIMIT 1;",
            (ticket_id,),
        ) or []
        if trows:
            t = trows[0]
            for target_uid in {t.get("requested_by_id"), t.get("assigned_to_id")}:
                if target_uid and str(target_uid) != str(sender):
                    await emit_notification(
                        title=f"Ticket Message: {t.get('ticket_code') or 'Support'}",
                        message=body.message.strip()[:160],
                        notif_type="ticket",
                        category="Support",
                        priority="normal",
                        institute_id=t.get("institute_id"),
                        user_id=str(target_uid),
                        reference_id=ticket_id,
                        reference_type="it_support_ticket",
                        portal_scope="platform",
                        actor_id=str(actor["id"]),
                        actor_name=actor.get("full_name"),
                    )
    except Exception:
        pass
    await record_platform_audit(actor, "TICKET_MESSAGE_POSTED", "it_support_ticket_messages", ticket_id, request=request)
    return {"success": True, "data": res.get("data")}


@router.get("/tickets/{ticket_id}/attachments")
async def list_platform_ticket_attachments(
    ticket_id: str,
    actor: dict = Depends(require_platform_permission("platform.tickets.read")),
):
    await _assert_partner_owns_ticket(actor, ticket_id)
    items = await call_sp("fn_platform_ticket_attachments_list", "%s::UUID", (ticket_id,)) or []
    return {"success": True, "data": items}


@router.post("/tickets/{ticket_id}/attachments")
async def upload_platform_ticket_attachment(
    ticket_id: str,
    request: Request,
    file: UploadFile = File(...),
    actor: dict = Depends(require_platform_permission("platform.tickets.manage")),
):
    await _assert_partner_owns_ticket(actor, ticket_id)
    file_bytes = await file.read()
    file_size = len(file_bytes)
    if file_size > 20 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="File too large (max 20 MB)")

    safe_name = file.filename or "attachment"
    extension = safe_name.rsplit(".", 1)[-1].lower() if "." in safe_name else ""
    _ALLOWED_TICKET_EXTS = {"png", "jpg", "jpeg", "webp", "gif", "pdf", "csv", "txt", "doc", "docx", "xls", "xlsx", "zip"}
    _ALLOWED_TICKET_MIMES = {
        "image/png", "image/jpeg", "image/webp", "image/gif", "application/pdf",
        "text/csv", "text/plain", "application/msword",
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "application/vnd.ms-excel",
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "application/zip", "application/octet-stream",
    }
    if extension not in _ALLOWED_TICKET_EXTS:
        raise HTTPException(status_code=400, detail=f"Attachment extension '.{extension}' is not allowed")
    ctype = (file.content_type or "application/octet-stream").split(";", 1)[0].strip().lower()
    if ctype not in _ALLOWED_TICKET_MIMES:
        raise HTTPException(status_code=400, detail=f"Attachment MIME type '{ctype}' is not allowed")
    attachment_id = str(uuid.uuid4())
    storage_path = f"documents/support/{ticket_id}/{attachment_id}.{extension}"
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    storage_url = f"{supabase_url}/storage/v1/object/{storage_path}"
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": ctype,
        "x-upsert": "true",
    }

    try:
        async with httpx.AsyncClient(timeout=30.0) as client:
            upload_response = await client.post(storage_url, headers=headers, content=file_bytes)
        if upload_response.status_code not in (200, 201):
            raise HTTPException(status_code=500, detail=f"Storage upload failed: {upload_response.text}")
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Storage upload request failed: {str(e)}")

    public_url_base = get_public_supabase_url(supabase_url)
    file_url = f"{public_url_base}/storage/v1/object/public/{storage_path}"
    res = await call_sp(
        "fn_platform_ticket_attachment_add",
        "%s::UUID, %s::UUID, %s, %s, %s, %s::INT, %s::UUID",
        (attachment_id, ticket_id, safe_name, file_url, file.content_type or "application/octet-stream", file_size, actor["id"]),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Failed to register attachment")
    await record_platform_audit(actor, "TICKET_ATTACHMENT_UPLOADED", "it_support_ticket_attachments", attachment_id, request=request)
    return {"success": True, "data": res.get("data")}


@router.delete("/tickets/{ticket_id}/attachments/{attachment_id}")
async def delete_platform_ticket_attachment(
    ticket_id: str,
    attachment_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.tickets.manage")),
):
    ticket_id = _validate_ticket_uuid(ticket_id, "ticket_id")
    attachment_id = _validate_ticket_uuid(attachment_id, "attachment_id")
    await _assert_partner_owns_ticket(actor, ticket_id)
    row = await exec_one(
        "DELETE FROM public.it_support_ticket_attachments WHERE id = %s::uuid AND ticket_id = %s::uuid RETURNING id::text, file_url;",
        (attachment_id, ticket_id),
    )
    if not row:
        raise HTTPException(status_code=404, detail="Attachment not found")
    await record_platform_audit(actor, "TICKET_ATTACHMENT_DELETED", "it_support_ticket_attachments", attachment_id, request=request)
    return {"success": True, "detail": "Attachment deleted"}


@router.post("/tickets/{ticket_id}/notes")
async def add_platform_ticket_internal_note(
    ticket_id: str,
    body: TicketNoteRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.tickets.manage")),
):
    if not (body.note or "").strip():
        raise HTTPException(status_code=400, detail="Note cannot be empty")
    await _assert_partner_owns_ticket(actor, ticket_id)
    res = await call_sp(
        "fn_platform_add_ticket_note",
        "%s::UUID, %s::UUID, %s, %s::BOOLEAN",
        (ticket_id, actor["id"], body.note.strip(), body.is_escalation_note),
    )
    await record_platform_audit(actor, "TICKET_INTERNAL_NOTE", "platform_ticket_internal_notes", ticket_id, request=request)
    return {"success": True, "data": res}


@router.post("/tickets/{ticket_id}/reply")
async def reply_platform_ticket(
    ticket_id: str,
    body: TicketReplyRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.tickets.manage")),
):
    if not (body.message or "").strip():
        raise HTTPException(status_code=400, detail="Reply message cannot be empty")
    await _assert_partner_owns_ticket(actor, ticket_id)
    res = await call_sp("fn_platform_reply_ticket", "%s::UUID, %s::UUID, %s", (ticket_id, actor["id"], body.message.strip()))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Failed to reply"))
    try:
        from app.services.notification_hub import emit_notification
        trows = await exec_sql(
            "SELECT ticket_code, subject, institute_id::TEXT AS institute_id, requested_by_id::TEXT AS requested_by_id, assigned_to_id::TEXT AS assigned_to_id FROM public.it_support_tickets WHERE id = %s::UUID LIMIT 1;",
            (ticket_id,),
        ) or []
        if trows:
            t = trows[0]
            for target_uid in {t.get("requested_by_id"), t.get("assigned_to_id")}:
                if target_uid and str(target_uid) != str(actor["id"]):
                    await emit_notification(
                        title=f"Reply on {t.get('ticket_code') or 'Support Ticket'}",
                        message=body.message.strip()[:160],
                        notif_type="ticket",
                        category="Support",
                        priority="normal",
                        institute_id=t.get("institute_id"),
                        user_id=str(target_uid),
                        reference_id=ticket_id,
                        reference_type="it_support_ticket",
                        portal_scope="platform",
                        actor_id=str(actor["id"]),
                        actor_name=actor.get("full_name"),
                    )
    except Exception:
        pass
    await record_platform_audit(actor, "TICKET_REPLY_SENT", "it_support_tickets", ticket_id, request=request)
    return {"success": True, "data": res}


# ============================================================================
# LEGAL & DPDP COMPLIANCE MANAGEMENT
# ============================================================================
@router.get("/compliance")
async def get_compliance_overview(
    actor: dict = Depends(require_platform_permission("platform.compliance.read")),
):
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp("fn_platform_get_compliance_overview", "%s::UUID, %s::BOOLEAN", (pid, is_root))
    return {"success": True, "data": data or {}}


@router.post("/compliance/agreements")
async def upsert_legal_agreement(
    body: AgreementUpsertRequest,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp(
        "fn_platform_upsert_agreement",
        "%s::UUID, %s, %s, %s, %s, %s::BOOLEAN, %s, %s::UUID",
        (body.agreement_id, body.code, body.agreement_type, body.title, body.summary, body.is_mandatory, body.status, actor["id"]),
    )
    await record_platform_audit(actor, "AGREEMENT_SAVED", "institute_agreements", str((res or {}).get("id")), request=request)
    return {"success": True, "data": res}


@router.delete("/compliance/agreements/{agreement_id}")
async def delete_legal_agreement(
    agreement_id: str,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp("fn_platform_delete_agreement", "%s::UUID", (agreement_id,))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Agreement not found"))
    await record_platform_audit(actor, "AGREEMENT_DELETED", "institute_agreements", agreement_id, request=request)
    return {"success": True, "data": res}


@router.post("/compliance/agreements/{agreement_id}/versions")
async def publish_agreement_version(
    agreement_id: str,
    body: AgreementVersionPublishRequest,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp(
        "fn_platform_publish_agreement_version",
        "%s::UUID, %s, %s, %s, %s::UUID, %s",
        (agreement_id, body.version_number, body.content_markdown, body.jurisdiction, actor["id"], body.change_summary),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Failed to publish version"))
    await record_platform_audit(actor, "AGREEMENT_VERSION_PUBLISHED", "agreement_versions", str(res.get("version_id")), request=request)
    return {"success": True, "data": res}


@router.post("/compliance/agreements/accept")
async def record_institute_agreement_acceptance(
    body: AgreementAcceptRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.compliance.manage")),
):
    await enforce_partner_owns_institute(actor, body.institute_id)
    ip = request.headers.get("x-forwarded-for") or (request.client.host if request.client else None)
    res = await call_sp(
        "fn_platform_record_agreement_acceptance",
        "%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s, %s, %s, %s",
        (body.institute_id, body.agreement_id, body.version_id, actor["id"], body.accepted_by_name, body.accepted_by_email, body.accepted_by_role, ip),
    )
    await record_platform_audit(actor, "AGREEMENT_ACCEPTED", "agreement_acceptances", str((res or {}).get("acceptance_id")), target_institute_id=body.institute_id, request=request)
    return {"success": True, "data": res}


@router.post("/compliance/acceptances/remind")
async def remind_institute_agreement_acceptance(
    body: AgreementRemindRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.compliance.manage")),
):
    await enforce_partner_owns_institute(actor, body.institute_id)
    res = await call_sp(
        "fn_platform_remind_institute_acceptance",
        "%s::UUID, %s::UUID, %s::UUID",
        (body.institute_id, body.agreement_id, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Institute not found"))
    await record_platform_audit(
        actor,
        "AGREEMENT_REMINDER_SENT",
        "platform_compliance_reminders",
        str((res or {}).get("reminder_id") or body.institute_id),
        target_institute_id=body.institute_id,
        request=request,
    )
    return {"success": True, "data": res}


@router.post("/compliance/dpdp-requests")
async def upsert_dpdp_data_request(
    body: DpdpRequestUpsert,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.compliance.manage")),
):
    if body.institute_id:
        await enforce_partner_owns_institute(actor, body.institute_id)
    elif not is_root_platform_owner(actor):
        raise HTTPException(status_code=400, detail="institute_id is required for partner DPDP requests")
    if body.request_id and not is_root_platform_owner(actor):
        existing = await exec_sql(
            "SELECT institute_id::text FROM public.data_access_requests WHERE id = %s::uuid LIMIT 1;",
            (body.request_id,),
        )
        if not existing or not existing[0].get("institute_id"):
            raise HTTPException(status_code=403, detail="Access denied")
        await enforce_partner_owns_institute(actor, existing[0]["institute_id"])
    res = await call_sp(
        "fn_platform_upsert_dpdp_request",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s, %s, %s, %s::UUID, %s",
        (
            body.request_id,
            body.institute_id,
            body.subject_email,
            body.subject_type,
            body.request_type,
            body.status,
            body.description,
            body.guardian_verification_status,
            body.resolution_notes,
            actor["id"],
            body.verified_by_method,
        ),
    )
    await record_platform_audit(actor, "DPDP_REQUEST_SAVED", "data_access_requests", str((res or {}).get("id")), target_institute_id=body.institute_id, request=request)
    return {"success": True, "data": res}


@router.delete("/compliance/dpdp-requests/{request_id}")
async def delete_dpdp_data_request(
    request_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.compliance.manage")),
):
    if not is_root_platform_owner(actor):
        existing = await exec_sql(
            "SELECT institute_id::text FROM public.data_access_requests WHERE id = %s::uuid LIMIT 1;",
            (request_id,),
        )
        if not existing or not existing[0].get("institute_id"):
            raise HTTPException(status_code=404, detail="DPDP request not found")
        await enforce_partner_owns_institute(actor, existing[0]["institute_id"])
    res = await call_sp("fn_platform_delete_dpdp_request", "%s::UUID", (request_id,))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "DPDP request not found"))
    await record_platform_audit(actor, "DPDP_REQUEST_DELETED", "data_access_requests", request_id, request=request)
    return {"success": True, "data": res}


@router.post("/compliance/breach-incidents")
async def upsert_breach_incident(
    body: BreachIncidentUpsert,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp(
        "fn_platform_upsert_breach_incident",
        "%s::UUID, %s, %s, %s, %s::UUID[], %s::INT, %s::BOOLEAN, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::UUID",
        (
            body.incident_id,
            body.title,
            body.severity,
            body.status,
            body.affected_institute_ids,
            body.affected_records_estimate,
            body.includes_children_data,
            body.summary,
            body.containment_actions,
            body.dpdp_board_notified,
            body.principals_notified,
            actor["id"],
        ),
    )
    await record_platform_audit(actor, "BREACH_INCIDENT_SAVED", "data_breach_incidents", str((res or {}).get("id")), request=request)
    return {"success": True, "data": res}


@router.delete("/compliance/breach-incidents/{incident_id}")
async def delete_breach_incident(
    incident_id: str,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp("fn_platform_delete_breach_incident", "%s::UUID", (incident_id,))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Breach incident not found"))
    await record_platform_audit(actor, "BREACH_INCIDENT_DELETED", "data_breach_incidents", incident_id, request=request)
    return {"success": True, "data": res}


@router.post("/compliance/retention-policies")
async def upsert_retention_policy(
    body: RetentionPolicyUpsert,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp(
        "fn_platform_upsert_retention_policy",
        "%s::UUID, %s, %s, %s::INT, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::UUID",
        (
            body.policy_id,
            body.policy_code,
            body.data_category,
            body.retention_days,
            body.post_expiry_action,
            body.legal_basis,
            body.applies_to_minors,
            body.is_active,
            actor["id"],
        ),
    )
    await record_platform_audit(actor, "RETENTION_POLICY_SAVED", "data_retention_policies", str((res or {}).get("id")), request=request)
    return {"success": True, "data": res}


@router.delete("/compliance/retention-policies/{policy_id}")
async def delete_retention_policy(
    policy_id: str,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp("fn_platform_delete_retention_policy", "%s::UUID", (policy_id,))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Retention policy not found"))
    await record_platform_audit(actor, "RETENTION_POLICY_DELETED", "data_retention_policies", policy_id, request=request)
    return {"success": True, "data": res}


@router.post("/compliance/retention-policies/{policy_id}/execute")
async def execute_retention_policy(
    policy_id: str,
    body: RetentionExecuteRequest,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp(
        "fn_platform_execute_retention_policy",
        "%s::UUID, %s::BOOLEAN, %s::UUID",
        (policy_id, body.dry_run, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Retention policy not found"))
    await record_platform_audit(
        actor,
        "RETENTION_POLICY_EXECUTED",
        "platform_retention_executions",
        str(res.get("execution_id") or policy_id),
        request=request,
        metadata={"dry_run": body.dry_run},
    )
    return {"success": True, "data": res}


@router.post("/compliance/subprocessors")
async def upsert_subprocessor(
    body: SubprocessorUpsert,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp(
        "fn_platform_upsert_subprocessor",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s, %s::INT, %s, %s::UUID",
        (
            body.subprocessor_id,
            body.vendor_name,
            body.service_purpose,
            body.data_categories,
            body.data_region,
            body.transfer_mechanism,
            body.certifications,
            body.risk_level,
            body.status,
            body.notice_period_days,
            body.contact_email,
            actor["id"],
        ),
    )
    await record_platform_audit(actor, "SUBPROCESSOR_SAVED", "platform_compliance_subprocessors", str((res or {}).get("id")), request=request)
    return {"success": True, "data": res}


@router.delete("/compliance/subprocessors/{subprocessor_id}")
async def delete_subprocessor(
    subprocessor_id: str,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp("fn_platform_delete_subprocessor", "%s::UUID", (subprocessor_id,))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Sub-processor not found"))
    await record_platform_audit(actor, "SUBPROCESSOR_DELETED", "platform_compliance_subprocessors", subprocessor_id, request=request)
    return {"success": True, "data": res}


@router.post("/compliance/subprocessors/{subprocessor_id}/notify-change")
async def notify_subprocessor_change(
    subprocessor_id: str,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp("fn_platform_notify_subprocessor_change", "%s::UUID, %s::UUID", (subprocessor_id, actor["id"]))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Sub-processor not found"))
    await record_platform_audit(actor, "SUBPROCESSOR_NOTICE_SENT", "platform_compliance_subprocessors", subprocessor_id, request=request)
    return {"success": True, "data": res}


@router.post("/compliance/bulk-action")
async def bulk_action_compliance(
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    entity = str(payload.get("entity") or "").strip().lower()
    action = str(payload.get("action") or "").strip().lower()
    ids = [str(i) for i in (payload.get("ids") or []) if i]
    if not ids:
        raise HTTPException(status_code=400, detail="Select at least one record")
    ag_id = payload.get("agreement_id")
    try:
        bulk_res = await call_sp(
            "fn_platform_bulk_action_compliance",
            "%s, %s, %s::UUID[], %s::UUID, %s::UUID",
            (entity, action, ids, actor["id"], ag_id),
        ) or {"results": [], "processed": len(ids)}
    except Exception as e:
        if "UNSUPPORTED_BULK_ACTION:" in str(e):
            raise HTTPException(status_code=400, detail="Unsupported compliance bulk action")
        raise
    results = bulk_res.get("results") or []
    await record_platform_audit(actor, f"COMPLIANCE_BULK_{entity.upper()}_{action.upper()}", "compliance", None, request=request, metadata={"ids": ids})
    return {"success": True, "data": {"results": results, "processed": int(bulk_res.get("processed") or len(ids))}}


@router.post("/compliance/ropa")
async def upsert_ropa_entry(
    body: RopaUpsert,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp(
        "fn_platform_upsert_ropa",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s, %s, %s, %s, %s::UUID",
        (
            body.ropa_id,
            body.activity_code,
            body.activity_name,
            body.platform_role,
            body.purpose_of_processing,
            body.lawful_basis,
            body.data_subjects,
            body.personal_data_categories,
            body.processes_children_data,
            body.parental_consent_required,
            body.retention_period,
            body.security_controls,
            body.cross_border_transfer,
            body.status,
            actor["id"],
        ),
    )
    await record_platform_audit(actor, "ROPA_ENTRY_SAVED", "platform_compliance_ropa", str((res or {}).get("id")), request=request)
    return {"success": True, "data": res}


@router.delete("/compliance/ropa/{ropa_id}")
async def delete_ropa_entry(
    ropa_id: str,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp("fn_platform_delete_ropa", "%s::UUID", (ropa_id,))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "RoPA entry not found"))
    await record_platform_audit(actor, "ROPA_ENTRY_DELETED", "platform_compliance_ropa", ropa_id, request=request)
    return {"success": True, "data": res}


@router.post("/compliance/grievance-officer")
async def save_grievance_officer_config(
    body: GrievanceOfficerUpsert,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp(
        "fn_platform_upsert_grievance_officer",
        "%s::JSONB, %s::UUID",
        (json.dumps(body.model_dump()), actor["id"]),
    )
    await record_platform_audit(actor, "DPO_GOVERNANCE_UPDATED", "platform_compliance_settings", "grievance_dpo", request=request)
    return {"success": True, "data": res}


@router.get("/compliance/export")
async def export_compliance_pack(
    request: Request,
    format: str = Query("csv"),
    section: str = Query("overview"),
    actor: dict = Depends(require_platform_permission("platform.compliance.read")),
):
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp("fn_platform_get_compliance_overview", "%s::UUID, %s::BOOLEAN", (pid, is_root)) or {}
    await record_platform_audit(actor, "COMPLIANCE_PACK_EXPORTED", "platform_compliance", section, request=request, metadata={"format": format})
    if format.lower() == "json":
        return {"success": True, "data": data}

    buf = io.StringIO()
    writer = csv.writer(buf)
    kpis = data.get("kpis") or {}
    writer.writerow(["EduSHAMIIT Platform Legal, DPDP Act 2023 & Governance Compliance Export"])
    writer.writerow(["Metric", "Value"])
    for k, v in kpis.items():
        writer.writerow([k, v])
    writer.writerow([])

    if section in ("overview", "acceptances"):
        writer.writerow(["INSTITUTE COMPLIANCE MATRIX"])
        writer.writerow(["Institute", "Code", "Owner Email", "Status", "Accepted Mandatory", "Total Mandatory", "Pending Count"])
        for row in data.get("institute_compliance_matrix") or []:
            writer.writerow([
                row.get("institute_name"),
                row.get("institute_code"),
                row.get("owner_email"),
                row.get("compliance_status"),
                row.get("accepted_mandatory_count"),
                row.get("total_mandatory_count"),
                row.get("pending_count"),
            ])
        writer.writerow([])

    if section in ("overview", "dpdp"):
        writer.writerow(["DPDP DATA RIGHTS REQUESTS (DSAR)"])
        writer.writerow(["Code", "Institute", "Subject Email", "Subject Type", "Request Type", "Guardian Verification", "Status", "Days Remaining", "Overdue"])
        for r in data.get("data_access_requests") or []:
            writer.writerow([
                r.get("request_code"),
                r.get("institute_name"),
                r.get("subject_email"),
                r.get("subject_type"),
                r.get("request_type"),
                r.get("guardian_verification_status"),
                r.get("status"),
                r.get("days_remaining"),
                r.get("is_overdue"),
            ])
        writer.writerow([])

    if section in ("overview", "breaches"):
        writer.writerow(["BREACH INCIDENTS (72-HOUR DPBI SLA)"])
        writer.writerow(["Code", "Title", "Severity", "Status", "Children Data", "Affected Records", "DPBI Notified At", "Principals Notified At"])
        for b in data.get("breach_incidents") or []:
            writer.writerow([
                b.get("incident_code"),
                b.get("title"),
                b.get("severity"),
                b.get("status"),
                b.get("includes_children_data"),
                b.get("affected_records_estimate"),
                b.get("dpdp_board_notified_at") or "Pending",
                b.get("principals_notified_at") or "Pending",
            ])
        writer.writerow([])

    if section in ("overview", "subprocessors", "ropa"):
        writer.writerow(["AUTHORIZED SUB-PROCESSORS"])
        writer.writerow(["Vendor", "Purpose", "Region", "Certifications", "Risk Level", "Status"])
        for sp in data.get("subprocessors") or []:
            writer.writerow([sp.get("vendor_name"), sp.get("service_purpose"), sp.get("data_region"), sp.get("certifications"), sp.get("risk_level"), sp.get("status")])

    buf.seek(0)
    return StreamingResponse(
        iter([buf.getvalue()]),
        media_type="text/csv",
        headers={"Content-Disposition": f"attachment; filename=edushamiit_dpdp_compliance_{section}.csv"},
    )


# ============================================================================
# PLATFORM NOTIFICATIONS
# ============================================================================
@router.get("/notifications")
async def list_platform_notifications(
    actor: dict = Depends(require_platform_permission("platform.notifications.read")),
):
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp("fn_platform_list_notifications", "%s::UUID, %s::BOOLEAN", (pid, is_root))
    return {"success": True, "data": data or {"notifications": [], "templates": []}}


@router.get("/notifications/inbox")
async def get_platform_notification_inbox(
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    search: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    sort_by: str = Query("created_at"),
    sort_dir: str = Query("desc"),
    actor: dict = Depends(get_platform_user),
):
    from app.services.notification_hub import resolve_action_url
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp(
        "fn_platform_inbox_notifications",
        "%s::UUID, %s::UUID, %s::BOOLEAN, %s::INT, %s::INT, %s, %s, %s, %s, %s, %s",
        (
            actor["id"],
            pid,
            is_root,
            page,
            page_size,
            search,
            category,
            priority,
            status,
            sort_by,
            sort_dir,
        ),
    ) or {}
    alerts = data.get("alerts") or []
    for a in alerts:
        if not a.get("action_url"):
            meta = a.get("metadata") if isinstance(a.get("metadata"), dict) else {}
            a["action_url"] = resolve_action_url(
                reference_type=a.get("reference_type"),
                reference_id=a.get("reference_id"),
                notif_type=a.get("type"),
                category=a.get("category"),
                portal_scope=a.get("portal_scope") or "platform",
                metadata=meta,
            )
    return {"success": True, "data": data}


@router.post("/notifications/inbox")
async def create_platform_inbox_notification(
    body: Dict[str, Any],
    actor: dict = Depends(require_platform_permission("platform.notifications.manage")),
):
    from app.services.notification_hub import resolve_action_url
    pid, _is_root = actor_partner_scope(actor)
    title = str(body.get("title") or "").strip()
    if not title:
        raise HTTPException(status_code=400, detail="Alert title is required")
    desc = str(body.get("description") or body.get("message") or title).strip()
    category = str(body.get("category") or "Platform").strip() or "Platform"
    prio = str(body.get("priority") or "normal").strip().lower()
    if prio not in ("critical", "high", "warning"):
        prio = "normal"
    status_val = str(body.get("status") or "New").strip() or "New"
    is_read_val = status_val.lower() == "resolved"
    explicit_url = str(body.get("action_url") or "").strip() or resolve_action_url(
        notif_type=category,
        category=category,
        portal_scope="platform",
    )
    rows = await exec_sql(
        """
        INSERT INTO public.notifications (
            user_id, partner_id, title, message, body, type, category, priority,
            status, is_read, action_url, portal_scope, created_by, created_at
        )
        VALUES (
            NULL, %s::uuid, %s, %s, %s, %s, %s, %s,
            %s, %s, %s, 'platform', %s::uuid, NOW()
        )
        RETURNING *, id::text AS id;
        """,
        (pid, title, desc, desc, category, category, prio, status_val, is_read_val, explicit_url, actor["id"]),
    )
    try:
        from app.services.realtime_bus import publish_org_event
        await publish_org_event(None, "notification.created", {"title": title, "category": category, "portal_scope": "platform"})
    except Exception:
        pass
    return {"success": True, "data": rows[0] if rows else {}}


@router.put("/notifications/inbox/{notification_id}")
@router.patch("/notifications/inbox/{notification_id}/read")
async def mark_platform_inbox_notification_read(
    notification_id: str,
    body: Optional[Dict[str, Any]] = None,
    actor: dict = Depends(get_platform_user),
):
    from app.services.notification_hub import mark_notification_read_for_user
    payload = body or {}
    has_content_edit = any(
        k in payload and payload.get(k) is not None
        for k in ("title", "description", "priority", "category", "action_url")
    )
    if has_content_edit:
        perms = actor.get("permissions") or []
        is_mgr = bool(actor.get("is_platform_owner") or "platform.notifications.manage" in perms or "*" in perms)
        if not is_mgr:
            raise HTTPException(status_code=403, detail="Platform notification manage permission required")
        pid, is_root = actor_partner_scope(actor)
        sets = ["updated_at = NOW()", "updated_by = %s::uuid"]
        params: List[Any] = [str(actor["id"])]
        if payload.get("title") is not None:
            sets.append("title = %s")
            params.append(str(payload["title"]).strip())
        if payload.get("description") is not None:
            d_val = str(payload["description"]).strip()
            sets.extend(["message = %s", "body = %s"])
            params.extend([d_val, d_val])
        if payload.get("category") is not None:
            sets.append("category = %s")
            params.append(str(payload["category"]).strip())
        if payload.get("priority") is not None:
            pv = str(payload["priority"]).strip().lower()
            sets.append("priority = %s")
            params.append(pv if pv in ("critical", "high", "warning") else "normal")
        if payload.get("action_url") is not None:
            sets.append("action_url = %s")
            params.append(str(payload["action_url"]).strip() or None)
        if payload.get("status") is not None:
            sv = str(payload["status"]).strip()
            sets.append("status = %s")
            params.append(sv)
            if sv.lower() == "resolved":
                sets.append("is_read = TRUE")
            elif sv.lower() == "new":
                sets.append("is_read = FALSE")
        if payload.get("is_read") is not None:
            sets.append("is_read = %s")
            params.append(bool(payload["is_read"]))
        where_sql = "id = %s::uuid"
        params.append(notification_id)
        if not is_root and pid:
            where_sql += " AND partner_id = %s::uuid"
            params.append(pid)
        updated = await exec_sql(
            f"UPDATE public.notifications SET {', '.join(sets)} WHERE {where_sql} RETURNING *, id::text AS id;",
            tuple(params),
        )
        if not updated:
            raise HTTPException(status_code=404, detail="Notification not found")
        try:
            from app.services.realtime_bus import publish_user_event
            await publish_user_event([str(actor["id"])], "notification.updated", {"id": notification_id})
        except Exception:
            pass
        return {"success": True, "data": updated[0]}

    is_read = bool(payload.get("is_read", True))
    status_val = payload.get("status")
    ok = await mark_notification_read_for_user(notification_id, str(actor["id"]), is_read, status_val)
    return {"success": True, "updated": ok}


@router.post("/notifications/inbox/bulk-update")
async def bulk_update_platform_inbox_notifications(
    body: Dict[str, Any],
    actor: dict = Depends(get_platform_user),
):
    ids = [str(x) for x in (body.get("ids") or []) if x]
    action = str(body.get("action") or "read").strip().lower()
    uid = str(actor["id"])
    if not ids:
        return {"success": True}
    if action == "delete":
        await exec_sql(
            "DELETE FROM public.notifications WHERE id = ANY(%s::uuid[]) AND user_id = %s::uuid;",
            (ids, uid),
            fetch=False,
        )
        await exec_sql(
            """
            INSERT INTO public.notification_read_receipts (notification_id, user_id, is_read, is_dismissed, read_at)
            SELECT n.id, %s::UUID, TRUE, TRUE, NOW()
            FROM public.notifications n
            WHERE n.id = ANY(%s::uuid[]) AND n.user_id IS NULL
            ON CONFLICT (notification_id, user_id) DO UPDATE SET is_dismissed = TRUE, is_read = TRUE, updated_at = NOW();
            """,
            (uid, ids),
            fetch=False,
        )
    elif action in ("read", "resolve"):
        status_sql = ", status = 'Resolved'" if action == "resolve" else ""
        receipt_status = "'Resolved'" if action == "resolve" else "NULL"
        await exec_sql(
            f"UPDATE public.notifications SET is_read = TRUE, read_at = COALESCE(read_at, NOW()){status_sql}, updated_at = NOW() WHERE id = ANY(%s::uuid[]) AND user_id = %s::uuid;",
            (ids, uid),
            fetch=False,
        )
        await exec_sql(
            f"""
            INSERT INTO public.notification_read_receipts (notification_id, user_id, is_read, status, read_at)
            SELECT n.id, %s::UUID, TRUE, {receipt_status}, NOW()
            FROM public.notifications n
            WHERE n.id = ANY(%s::uuid[]) AND n.user_id IS NULL
            ON CONFLICT (notification_id, user_id) DO UPDATE SET is_read = TRUE, status = COALESCE(EXCLUDED.status, public.notification_read_receipts.status), read_at = COALESCE(public.notification_read_receipts.read_at, NOW()), updated_at = NOW();
            """,
            (uid, ids),
            fetch=False,
        )
    elif action == "unread":
        await exec_sql(
            "UPDATE public.notifications SET is_read = FALSE, updated_at = NOW() WHERE id = ANY(%s::uuid[]) AND user_id = %s::uuid;",
            (ids, uid),
            fetch=False,
        )
        await exec_sql(
            "DELETE FROM public.notification_read_receipts WHERE notification_id = ANY(%s::uuid[]) AND user_id = %s::uuid;",
            (ids, uid),
            fetch=False,
        )
    try:
        from app.services.realtime_bus import publish_user_event
        await publish_user_event([uid], "notification.updated", {"ids": ids, "action": action})
    except Exception:
        pass
    return {"success": True}


@router.delete("/notifications/inbox/{notification_id}")
async def dismiss_platform_inbox_notification(
    notification_id: str,
    actor: dict = Depends(get_platform_user),
):
    uid = str(actor["id"])
    rows = await exec_sql("SELECT user_id FROM public.notifications WHERE id = %s::uuid LIMIT 1;", (notification_id,))
    if rows and rows[0].get("user_id") is None:
        await exec_sql(
            """
            INSERT INTO public.notification_read_receipts (notification_id, user_id, is_read, is_dismissed, read_at)
            VALUES (%s::UUID, %s::UUID, TRUE, TRUE, NOW())
            ON CONFLICT (notification_id, user_id) DO UPDATE SET is_dismissed = TRUE, is_read = TRUE, updated_at = NOW();
            """,
            (notification_id, uid),
            fetch=False,
        )
    else:
        await exec_sql("DELETE FROM public.notifications WHERE id = %s::uuid AND user_id = %s::uuid;", (notification_id, uid), fetch=False)
    try:
        from app.services.realtime_bus import publish_user_event
        await publish_user_event([uid], "notification.updated", {"id": notification_id, "action": "dismiss"})
    except Exception:
        pass
    return {"success": True}


@router.post("/notifications/mark-all-read")
async def mark_all_platform_notifications_read(
    actor: dict = Depends(get_platform_user),
):
    pid, is_root = actor_partner_scope(actor)
    uid = str(actor.get("id") or "").strip()
    marked = 0
    try:
        if is_root:
            rows = await exec_sql(
                """
                UPDATE public.platform_notification_deliveries
                SET delivery_status = 'read',
                    read_at = COALESCE(read_at, NOW())
                WHERE delivery_status IN ('queued', 'sent', 'delivered')
                RETURNING id::text;
                """
            )
            marked += len(rows or [])
        elif pid:
            rows = await exec_sql(
                """
                UPDATE public.platform_notification_deliveries d
                SET delivery_status = 'read',
                    read_at = COALESCE(read_at, NOW())
                FROM public.platform_notifications n
                WHERE d.notification_id = n.id
                  AND d.delivery_status IN ('queued', 'sent', 'delivered')
                  AND n.partner_id = %s::uuid
                RETURNING d.id::text;
                """,
                (pid,),
            )
            marked += len(rows or [])
    except Exception:
        pass
    try:
        if uid:
            urows = await exec_sql(
                """
                UPDATE public.notifications
                SET is_read = TRUE, read_at = COALESCE(read_at, NOW()), updated_at = NOW()
                WHERE user_id = %s::uuid AND COALESCE(is_read, FALSE) = FALSE
                RETURNING id::text;
                """,
                (uid,),
            )
            marked += len(urows or [])
            rrows = await exec_sql(
                """
                INSERT INTO public.notification_read_receipts (notification_id, user_id, is_read, read_at)
                SELECT n.id, %s::UUID, TRUE, NOW()
                FROM public.notifications n
                WHERE n.user_id IS NULL
                  AND COALESCE(n.portal_scope, 'all') IN ('all', 'platform')
                  AND (%s::BOOLEAN OR n.partner_id IS NULL OR n.partner_id = %s::UUID)
                ON CONFLICT (notification_id, user_id) DO UPDATE SET is_read = TRUE, read_at = COALESCE(public.notification_read_receipts.read_at, NOW()), updated_at = NOW()
                RETURNING notification_id::text;
                """,
                (uid, is_root, pid),
            )
            marked += len(rrows or [])
    except Exception:
        pass
    if uid:
        try:
            from app.services.realtime_bus import publish_user_event
            await publish_user_event([uid], "notification.updated", {"action": "mark_all_read"})
        except Exception:
            pass
    return {"success": True, "marked_read": marked}


@router.post("/notifications")
async def send_platform_notification(
    body: NotificationSendRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.notifications.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    target_ids = [str(i) for i in (body.target_institute_ids or []) if i]
    if not is_root:
        if body.target_scope == "all_institutes" and not target_ids:
            # Partner broadcast is strictly scoped to that partner's own institutes inside the SP
            pass
        for tid in target_ids:
            await enforce_partner_owns_institute(actor, tid)
    res = await call_sp(
        "fn_platform_send_notification",
        "%s, %s, %s, %s, %s, %s::UUID[], %s::TEXT[], %s, %s::UUID, %s::UUID",
        (
            body.title,
            body.message,
            body.category,
            body.severity,
            body.target_scope,
            target_ids,
            body.channels,
            body.template_code,
            actor["id"],
            pid,
        ),
    )
    clean_action_url = (body.action_url or "").strip() or None
    notif_id = (res or {}).get("notification_id")
    if notif_id and clean_action_url:
        await exec_sql(
            "UPDATE public.platform_notifications SET action_url = %s WHERE id = %s::uuid;",
            (clean_action_url, str(notif_id)),
            fetch=False,
        )
    await record_platform_audit(
        actor,
        "PLATFORM_NOTIFICATION_SENT",
        "platform_notifications",
        str(notif_id),
        request=request,
        metadata={"scope": body.target_scope, "channels": body.channels, "action_url": clean_action_url},
    )
    return {"success": True, "data": res}


@router.delete("/notifications/{notification_id}")
async def delete_platform_notification(
    notification_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.notifications.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    if not is_root:
        chk = await exec_sql(
            "SELECT partner_id::text FROM public.platform_notifications WHERE id = %s::uuid LIMIT 1;",
            (notification_id,),
        )
        if not chk or str(chk[0].get("partner_id") or "").lower() != str(pid or "").lower():
            raise HTTPException(status_code=404, detail="Notification not found")
    await exec_sql("DELETE FROM public.platform_notifications WHERE id = %s::uuid;", (notification_id,), fetch=False)
    await record_platform_audit(actor, "PLATFORM_NOTIFICATION_DELETED", "platform_notifications", notification_id, request=request)
    return {"success": True}


# ============================================================================
# PLATFORM SECURITY CENTER & MFA
# ============================================================================
@router.get("/security")
async def get_platform_security_overview(
    _: dict = Depends(require_root_platform_owner),
):
    data = await call_sp("fn_platform_get_security_overview")
    return {"success": True, "data": data or {}}


@router.post("/security/sessions/{session_id}/revoke")
async def revoke_platform_session(
    session_id: str,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp("fn_platform_revoke_session", "%s::UUID, %s::UUID, %s", (session_id, actor["id"], "Revoked via Security Center"))
    await record_platform_audit(actor, "PLATFORM_SESSION_REVOKED", "platform_admin_sessions", session_id, request=request)
    return {"success": True, "data": res}


@router.post("/security/mfa/setup")
async def setup_platform_mfa(
    request: Request,
    actor: dict = Depends(get_platform_user),
):
    from urllib.parse import quote
    secret = base64.b32encode(secrets.token_bytes(20)).decode("ascii").rstrip("=")
    res = await call_sp("fn_platform_mfa_manage", "%s::UUID, %s, %s, %s::BOOLEAN", (actor["id"], "setup", secret, None))
    account_label = f"{quote('EduSHAMIIT Platform')}:{quote(str(actor.get('email') or 'owner'))}"
    otpauth_uri = f"otpauth://totp/{account_label}?secret={secret}&issuer=EduSHAMIIT%20Cloud&algorithm=SHA1&digits=6&period=30"
    backup_codes = [secrets.token_hex(4).upper() for _ in range(8)]
    qr_code_base64 = None
    try:
        from app.api.visitors import generate_qr_base64
        qr_code_base64 = generate_qr_base64(otpauth_uri)
    except Exception:
        qr_code_base64 = None
    await record_platform_audit(actor, "PLATFORM_MFA_SETUP_INITIATED", "platform_users", actor["id"], request=request)
    return {
        "success": True,
        "data": {
            "secret": secret,
            "otpauth_uri": otpauth_uri,
            "otpauth_url": otpauth_uri,
            "qr_code_base64": qr_code_base64,
            "backup_codes": backup_codes,
            "email": (res or {}).get("email"),
        },
    }


@router.post("/security/mfa/verify")
async def verify_and_enable_platform_mfa(
    body: MfaVerifyBody,
    request: Request,
    actor: dict = Depends(get_platform_user),
):
    sec = await call_sp("fn_platform_mfa_manage", "%s::UUID, %s, %s, %s::BOOLEAN", (actor["id"], "get_secret", None, None))
    secret = (sec or {}).get("secret") or ""
    if not _verify_totp(secret, body.totp_code):
        raise HTTPException(status_code=400, detail="Invalid 6-digit authenticator code")
    await call_sp("fn_platform_mfa_manage", "%s::UUID, %s, %s, %s::BOOLEAN", (actor["id"], "enable", None, True))
    if body.backup_codes:
        import json
        from app.services.db_pool import exec_sql
        normalized_codes = [str(c).strip().upper() for c in body.backup_codes if str(c).strip()]
        await exec_sql(
            "UPDATE public.platform_users SET mfa_backup_codes = %s::JSONB WHERE id = %s::UUID",
            (json.dumps(normalized_codes), actor["id"]),
            fetch=False,
        )
    from app.services.mfa_sync_service import sync_mfa_across_tables
    await sync_mfa_across_tables(
        str(actor.get("email") or ""),
        enabled=True,
        secret=secret,
        backup_codes=body.backup_codes or [],
    )
    await record_platform_audit(actor, "PLATFORM_MFA_ENABLED", "platform_users", actor["id"], request=request)
    return {"success": True, "message": "Two-factor authentication enabled for your platform account."}


@router.post("/security/mfa/disable")
async def disable_platform_mfa(
    request: Request,
    actor: dict = Depends(get_platform_user),
):
    await call_sp("fn_platform_mfa_manage", "%s::UUID, %s, %s, %s::BOOLEAN", (actor["id"], "disable", None, False))
    from app.services.mfa_sync_service import sync_mfa_across_tables
    await sync_mfa_across_tables(str(actor.get("email") or ""), enabled=False)
    await record_platform_audit(actor, "PLATFORM_MFA_DISABLED", "platform_users", actor["id"], request=request)
    return {"success": True, "message": "Two-factor authentication disabled."}


# ============================================================================
# REAL-TIME DDOS SHIELD & AUTO-BAN CONTROLS (ROOT PLATFORM OWNER ONLY)
# ============================================================================
class DdosBanRequest(BaseModel):
    ip: str
    duration_sec: int = 3600
    reason: str = "Manual admin block"


class DdosUnbanRequest(BaseModel):
    ip: str


@router.get("/security/ddos-status")
async def edu_ddos_status(actor: dict = Depends(require_platform_permission("platform.security.read"))):
    from app.middleware.ddos_shield import get_ddos_status
    _, is_root = actor_partner_scope(actor)
    status = await get_ddos_status()
    if not is_root and isinstance(status, dict):
        # Hide individual banned IPs of other tenants; return shield posture & partner metrics summary
        return {
            "success": True,
            "data": {
                "enabled": status.get("enabled", True),
                "mode": status.get("mode", "active"),
                "active_bans_count": len(status.get("active_bans") or []),
                "active_bans": [],
                "requests_blocked": status.get("requests_blocked", 0),
                "scope": "partner",
            },
        }
    return {"success": True, "data": status}


@router.post("/security/ddos-ban")
async def edu_ddos_ban(
    body: DdosBanRequest,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    import ipaddress
    from app.middleware.ddos_shield import ban_ip
    try:
        ipaddress.ip_address(body.ip.strip())
    except ValueError:
        raise HTTPException(status_code=400, detail="Invalid IP address")
    dur = max(60, min(int(body.duration_sec or 3600), 86400 * 30))
    res = await ban_ip(body.ip.strip(), dur, body.reason[:180], manual=True)
    if not res.get("banned"):
        raise HTTPException(status_code=400, detail=f"Cannot ban IP: {res.get('reason')}")
    await record_platform_audit(actor, "DDOS_IP_BANNED", "ddos_shield", body.ip.strip(), request=request, metadata=res)
    return {"success": True, "data": res}


@router.post("/security/ddos-unban")
async def edu_ddos_unban(
    body: DdosUnbanRequest,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    import ipaddress
    from app.middleware.ddos_shield import unban_ip
    clean_ip = body.ip.strip()
    try:
        ipaddress.ip_network(clean_ip, strict=False)
    except ValueError:
        raise HTTPException(status_code=400, detail="Invalid IP address or CIDR")
    ok = await unban_ip(clean_ip)
    await record_platform_audit(actor, "DDOS_IP_UNBANNED", "ddos_shield", clean_ip, request=request)
    return {"success": True, "data": {"ip": clean_ip, "unbanned": ok}}


@router.get("/approvals/pending")
async def list_edu_platform_pending_approvals(
    actor: dict = Depends(
        require_platform_permission(
            "platform.approvals.screen.main.view",
            "platform.approvals.screen.main.read",
            "platform.approvals.read",
        )
    ),
):
    """Unified Pending Approvals inbox for EduSHAMIIT Platform/Partner owners."""
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp("fn_get_pending_approvals_inbox", "%s::UUID, %s::UUID, %s", (actor["id"], pid if not is_root else None, "platform")) or {}
    return {"success": True, "data": data}
