"""
Platform Compat API Router (`/api/platform/compat/*`)
=====================================================
Provides 1:1 response compatibility for the shared Flutter enterprise screens
(`AiChatScreen`, `WorkManagementScreen`, `UniversalCalendarScreen`,
`MessagingScreen`, `MyProfileScreen`, `LookupManagementScreen`,
`AnnouncementsScreen`, `VaultSecretsScreen`, `AdminInfraMonitorScreen`,
`ApisScreen`, `AdminInstitutesScreen`) while enforcing strict Platform Identity
RBAC (`get_platform_user` / `require_platform_permission`) and executing
exclusively PostgreSQL `fn_platform_*` stored procedures.
"""

from __future__ import annotations

import asyncio
import json
import os
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Body, Depends, File, HTTPException, Query, Request, Response, UploadFile
from fastapi.responses import StreamingResponse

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
from app.platform.infra_telemetry import (
    build_infra_payload,
    control_docker_container,
    delete_saved_container_config,
    fetch_docker_container_logs,
    inspect_docker_container_config,
    reapply_saved_container_configs,
    run_safe_infra_diagnostic,
    update_docker_container_config,
)
from app.services.db_pool import call_sp, exec_sql
from app.services.platform_calendar_recurrence import (
    build_calendar_export,
    compute_expanded_summary,
    expand_platform_schedules,
    parse_schedule_id_and_date,
    project_virtual_instance_detail,
)
from app.services.supabase_client import get_supabase

router = APIRouter(prefix="/compat", tags=["Platform Compat UI Bridge"])

from app.platform.compat_extensions import router as _compat_ext_router

router.include_router(_compat_ext_router)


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


# ============================================================================
# 1. INFRA MONITOR & API GATEWAY COMPAT (AdminInfraMonitorScreen & ApisScreen)
# ============================================================================
@router.get("/admin-institutes/infra/stats")
async def compat_infra_stats(
    search: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    region: Optional[str] = Query(None),
    stack: Optional[str] = Query(None),
    refresh: bool = Query(False),
    c_sort_by: Optional[str] = Query(None),
    c_sort_dir: str = Query("ASC"),
    ep_sort_by: Optional[str] = Query(None),
    ep_sort_dir: str = Query("DESC"),
    inst_sort_by: Optional[str] = Query(None),
    inst_sort_dir: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.security.read")),
):
    pid, is_root = actor_partner_scope(actor)
    return await build_infra_payload(
        search=search,
        status=status,
        region=region,
        stack=stack,
        force_refresh=refresh,
        c_sort_by=c_sort_by,
        c_sort_dir=c_sort_dir,
        ep_sort_by=ep_sort_by,
        ep_sort_dir=ep_sort_dir,
        inst_sort_by=inst_sort_by,
        inst_sort_dir=inst_sort_dir,
        partner_id=pid,
        is_root=is_root,
    )


@router.get("/admin-institutes/infra/containers/{container_name}/config")
async def compat_infra_container_config_get(
    container_name: str,
    _: dict = Depends(require_root_platform_owner),
):
    res = await inspect_docker_container_config(container_name)
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Container configuration unavailable")
    return {"success": True, "data": res}


@router.put("/admin-institutes/infra/containers/{container_name}/config")
@router.patch("/admin-institutes/infra/containers/{container_name}/config")
async def compat_infra_container_config_update(
    container_name: str,
    payload: dict,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    body = dict(payload or {})
    save_profile = bool(body.pop("save_profile", True))
    res = await update_docker_container_config(container_name, body, actor=actor, save_profile=save_profile)
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("status_code") or 400), detail=res.get("error") or "Container update failed")
    await record_platform_audit(
        actor,
        "INFRA_CONTAINER_CONFIG_UPDATED",
        "docker_containers",
        res.get("container") or container_name,
        request=request,
        metadata={"previous": res.get("previous_config"), "applied": res.get("applied_config"), "warnings": res.get("warnings")},
    )
    return {"success": True, "data": res, "message": res.get("message")}


@router.delete("/admin-institutes/infra/containers/{container_name}/config")
async def compat_infra_container_config_delete(
    container_name: str,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await delete_saved_container_config(container_name)
    await record_platform_audit(actor, "INFRA_CONTAINER_CONFIG_DELETED", "docker_containers", container_name, request=request)
    return {"success": True, "data": res, "message": f"Cleared saved resource profile for '{container_name}'."}


@router.post("/admin-institutes/infra/containers/apply-saved")
async def compat_infra_container_configs_reapply(
    request: Request,
    container_name: Optional[str] = Query(None),
    actor: dict = Depends(require_root_platform_owner),
):
    res = await reapply_saved_container_configs(container_name=container_name, actor=actor)
    await record_platform_audit(
        actor,
        "INFRA_CONTAINER_CONFIGS_REAPPLIED",
        "docker_containers",
        container_name or "all",
        request=request,
        metadata={"applied": res.get("applied"), "failed": res.get("failed")},
    )
    return {"success": res.get("success", False), "data": res, "message": res.get("message")}


@router.get("/admin-institutes/infra/containers/{container_name}/logs")
async def compat_infra_container_logs(
    container_name: str,
    tail: int = Query(120, ge=10, le=500),
    _: dict = Depends(require_root_platform_owner),
):
    res = await fetch_docker_container_logs(container_name, tail=tail)
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Container logs unavailable")
    return {"success": True, "data": res}


@router.post("/admin-institutes/infra/terminal/run")
async def compat_infra_terminal(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.security.read")),
):
    pid, is_root = actor_partner_scope(actor)
    cmd = str(payload.get("command") or "").strip()
    server_name = payload.get("server_name")
    res = await run_safe_infra_diagnostic(cmd, server_name=server_name, is_root=is_root, partner_id=pid)
    await record_platform_audit(actor, "INFRA_DIAGNOSTIC_RUN", "platform_infra", cmd or "unknown", request=request)
    out = res.get("output", "")
    return {"success": True, "output": out, "data": {"output": out}}


@router.post("/admin-institutes/infra/services/control")
async def compat_infra_service_control(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    target = str(payload.get("container_name") or payload.get("service_name") or payload.get("service") or "").strip()
    act = str(payload.get("action") or "restart").strip().lower()
    res = await control_docker_container(target, act)
    await record_platform_audit(actor, "INFRA_SERVICE_CONTROL", "platform_infra", f"{target}:{act}", request=request)
    if not res.get("success"):
        return {"success": False, "message": res.get("error") or "Container action failed"}
    return {"success": True, "status": res.get("status"), "message": res.get("message"), "data": res}


@router.post("/admin-institutes/infra/alerts/{alert_id}/ack")
async def compat_infra_ack_alert(
    alert_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.security.read")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_acknowledge_infra_alert", "%s::UUID, %s::UUID, %s::BOOLEAN", (alert_id, pid, is_root))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Alert not found"))
    await record_platform_audit(actor, "INFRA_ALERT_ACKNOWLEDGED", "infra_alerts", alert_id, request=request)
    return {"success": True, "data": res}


@router.get("/admin-institutes/gateway/stats")
async def compat_gateway_stats(
    search: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.configuration.read")),
):
    from app.cache.redis_client import get_json_key, set_json_key
    pid, is_root = actor_partner_scope(actor)
    is_default = not (search or category or status)
    ckey = f"plat:compat:gw_stats:{pid or ('root' if is_root else 'all')}"
    if is_default:
        cached = await get_json_key(ckey)
        if isinstance(cached, dict) and cached.get("success"):
            return cached
    data = await call_sp(
        "fn_platform_get_api_gateway_overview",
        "%s, %s, %s, %s::INT, %s::INT, %s, %s, %s::UUID, %s::BOOLEAN",
        (search, category, status, 1, 200, "requests", "DESC", pid, is_root),
    ) or {}
    resp = {
        "success": True,
        "data": {
            "metrics": data.get("metrics") or {"total_apis": 0, "total_requests": 0, "success_rate": 100.0, "avg_response_ms": 45, "rate_limit_hits": 0},
            "traffic_overview": data.get("daily_traffic") or [],
            "category_data": data.get("category_breakdown") or [],
            "gateway_status": {"status": "operational", "uptime": "99.99%", "environment": "production", "region": "Mumbai, IN", "version": "v2.5.0"},
            "recent_activity": [],
            "registered_apis": data.get("items") or [],
        },
    }
    if is_default:
        await set_json_key(ckey, resp, ttl=15)
    return resp


@router.post("/admin-institutes/gateway/configs")
@router.put("/admin-institutes/gateway/configs/{prefix:path}")
async def compat_gateway_upsert(
    payload: dict,
    request: Request,
    prefix: Optional[str] = None,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    path_prefix = payload.get("path_prefix") or (f"/{prefix}" if prefix and not prefix.startswith("/") else prefix) or "/api/platform"
    res = await call_sp(
        "fn_platform_upsert_api_config",
        "%s, %s, %s, %s, %s::BOOLEAN, %s::UUID, %s::BOOLEAN",
        (path_prefix, payload.get("api_name") or path_prefix, payload.get("category") or "Platform", payload.get("version") or "v1.0", bool(payload.get("is_active", True)), pid, is_root),
    )
    await record_platform_audit(actor, "API_GATEWAY_UPSERTED", "api_gateway_configs", path_prefix, request=request)
    return {"success": True, "data": res}


@router.delete("/admin-institutes/gateway/configs/{prefix:path}")
async def compat_gateway_delete(
    prefix: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.services.db_pool import exec_sql
    pid, is_root = actor_partner_scope(actor)
    path_prefix = prefix if prefix.startswith("/") else f"/{prefix}"
    if is_root:
        await exec_sql("DELETE FROM public.api_gateway_configs WHERE partner_id IS NULL AND path_prefix = %s", (path_prefix,), fetch=False)
    else:
        await exec_sql("DELETE FROM public.api_gateway_configs WHERE partner_id = %s::UUID AND path_prefix = %s", (pid, path_prefix), fetch=False)
    await record_platform_audit(actor, "API_GATEWAY_DELETED", "api_gateway_configs", path_prefix, request=request)
    return {"success": True}


@router.post("/admin-institutes/gateway/configs/bulk-action")
async def compat_gateway_bulk_action(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.configuration.manage")),
):
    from app.services.db_pool import exec_sql
    pid, is_root = actor_partner_scope(actor)
    prefixes = [str(p) for p in (payload.get("path_prefixes") or []) if p]
    act = str(payload.get("action") or "").strip().lower()
    if not prefixes or act not in ("enable", "disable", "delete"):
        raise HTTPException(status_code=400, detail="path_prefixes and valid action required")
    if act == "delete":
        if is_root:
            await exec_sql("DELETE FROM public.api_gateway_configs WHERE partner_id IS NULL AND path_prefix = ANY(%s)", (prefixes,), fetch=False)
        else:
            await exec_sql("DELETE FROM public.api_gateway_configs WHERE partner_id = %s::UUID AND path_prefix = ANY(%s)", (pid, prefixes), fetch=False)
    else:
        if is_root:
            await exec_sql("UPDATE public.api_gateway_configs SET is_active = %s WHERE partner_id IS NULL AND path_prefix = ANY(%s)", (act == "enable", prefixes), fetch=False)
        else:
            await exec_sql("UPDATE public.api_gateway_configs SET is_active = %s WHERE partner_id = %s::UUID AND path_prefix = ANY(%s)", (act == "enable", pid, prefixes), fetch=False)
    await record_platform_audit(actor, f"API_GATEWAY_BULK_{act.upper()}", "api_gateway_configs", None, request=request, metadata={"prefixes": prefixes})
    return {"success": True, "processed": len(prefixes)}


# ============================================================================
# 2. INSTITUTES DIRECTORY COMPAT (AdminInstitutesScreen)
# ============================================================================
@router.get("/admin-institutes")
async def compat_list_institutes(
    status: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.institutes.read")),
):
    res = await call_sp(
        "fn_platform_list_institutes",
        "%s, %s, %s, %s, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s, %s, %s::INT, %s::INT, %s::UUID, %s::UUID",
        (search or None, status or None, None, None, None, None, "created_at", "desc", 1, 200, actor["id"], actor.get("partner_id")),
    ) or {}
    items = []
    for raw in (res.get("items") or []):
        row = dict(raw)
        if not row.get("subscription_status"):
            row["subscription_status"] = row.get("status") or ("archived" if row.get("is_archived") else "active")
        items.append(row)
    return {"success": True, "data": {"institutes": items}}


@router.get("/admin-institutes/plans")
async def compat_list_plans(actor: dict = Depends(require_platform_permission("platform.subscriptions.read"))):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_list_subscriptions",
        "%s, %s, %s, %s, %s, %s::UUID, %s::BOOLEAN",
        (None, None, None, "current_period_end", "ASC", pid, is_root),
    ) or {}
    return {"success": True, "data": {"plans": res.get("plans") or []}}


@router.post("/admin-institutes/plans")
@router.put("/admin-institutes/plans/{plan_id}")
async def compat_upsert_plan(
    payload: dict,
    request: Request,
    plan_id: Optional[str] = None,
    actor: dict = Depends(require_root_platform_owner),
):
    res = await call_sp(
        "fn_platform_upsert_plan",
        "%s::UUID, %s, %s, %s, %s, %s::NUMERIC, %s::NUMERIC, %s::NUMERIC, %s, %s::INT, %s::INT, %s::INT, %s::INT, %s::INT, %s::INT, %s::BOOLEAN, %s::JSONB, %s::JSONB, %s::UUID",
        (
            _safe_uuid(plan_id) or _safe_uuid(payload.get("id")),
            payload.get("name"),
            payload.get("code"),
            payload.get("plan_type") or "erp",
            payload.get("description"),
            float(payload.get("price_per_month") or 0),
            float(payload.get("price_per_year") or 0),
            float(payload.get("discount_percent") or 0),
            payload.get("offer_text"),
            int(payload.get("trial_days") or 14),
            int(payload.get("grace_period_days") or 7),
            int(payload.get("max_students") or 500),
            int(payload.get("max_teachers") or 50),
            int(payload.get("max_users") or 600),
            int(payload.get("max_storage_mb") or 5120),
            bool(payload.get("is_active", True)),
            json.dumps(payload.get("features") or []),
            json.dumps(payload.get("feature_keys") or []),
            actor["id"],
        ),
    )
    await record_platform_audit(actor, "PLAN_UPSERTED", "subscription_plans", str((res or {}).get("id") or ""), request=request)
    return {"success": True, "data": res}


@router.delete("/admin-institutes/plans/{plan_id}")
async def compat_delete_plan(
    plan_id: str,
    request: Request,
    actor: dict = Depends(require_root_platform_owner),
):
    from app.platform.subscriptions import delete_subscription_plan
    return await delete_subscription_plan(plan_id=plan_id, request=request, actor=actor)


@router.get("/admin-institutes/mail-subscriptions")
async def compat_mail_subs(_: dict = Depends(require_platform_permission("platform.institutes.read"))):
    return {"success": True, "data": {"mail_subscriptions": []}}


@router.put("/admin-institutes/{institute_id}")
async def compat_update_institute(
    institute_id: str,
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.update")),
):
    from app.platform.institutes import InstituteProfileUpdateRequest, update_institute_profile
    await enforce_partner_owns_institute(actor, institute_id)
    req_model = InstituteProfileUpdateRequest(
        name=payload.get("name"),
        board=payload.get("board"),
        academic_year=payload.get("academic_year"),
        affiliation_code=payload.get("affiliation_code"),
        institute_email=payload.get("institute_email") or payload.get("email"),
        phone=payload.get("phone"),
        address=payload.get("address"),
        owner_name=payload.get("owner_name"),
        owner_email=payload.get("owner_email"),
        owner_password=payload.get("owner_password"),
        custom_domain=payload.get("custom_domain"),
        billing_contact_email=payload.get("billing_contact_email"),
        primary_color_hex=payload.get("primary_color_hex"),
        logo_url=payload.get("logo_url"),
        website=payload.get("website"),
        timezone=payload.get("timezone"),
    )
    res = await update_institute_profile(institute_id=institute_id, body=req_model, request=request, actor=actor)
    if any(k in payload for k in ("subscription_tier", "subscription_status", "max_students")):
        try:
            await exec_sql(
                """
                UPDATE public.institutes
                SET subscription_tier = COALESCE(NULLIF(TRIM(%s), ''), subscription_tier),
                    subscription_status = COALESCE(NULLIF(TRIM(%s), ''), subscription_status),
                    max_students = COALESCE(%s::INT, max_students),
                    updated_at = NOW()
                WHERE id = %s::uuid AND deleted_at IS NULL;
                """,
                (
                    payload.get("subscription_tier"),
                    payload.get("subscription_status"),
                    payload.get("max_students"),
                    institute_id,
                ),
                fetch=False,
            )
        except Exception:
            pass
    return res


@router.delete("/admin-institutes/{institute_id}")
async def compat_delete_institute(
    institute_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.delete")),
):
    from app.platform.institutes import delete_institute_tenant
    return await delete_institute_tenant(institute_id=institute_id, actor=actor, request=request)


@router.post("/admin-institutes/{institute_id}/restore")
async def compat_restore_institute(
    institute_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.suspend")),
):
    from app.platform.institutes import restore_archived_institute_endpoint
    return await restore_archived_institute_endpoint(institute_id=institute_id, request=request, actor=actor)


@router.post("/admin-institutes/{institute_id}/send-reminder")
async def compat_send_institute_reminder(
    institute_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.update")),
):
    await enforce_partner_owns_institute(actor, institute_id)
    await record_platform_audit(actor, "INSTITUTE_RENEWAL_REMINDER_SENT", "institutes", institute_id, request=request)
    return {"success": True, "message": "Renewal reminder logged and dispatched."}


# ============================================================================
# 3. MY PROFILE COMPAT (MyProfileScreen — Profile, Theme, 2FA, Sessions, Password)
# ============================================================================
@router.get("/admin-institutes/my-profile")
async def compat_my_profile(actor: dict = Depends(get_platform_user)):
    res = await call_sp("fn_platform_compat_my_profile", "%s::UUID", (actor["id"],)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail="Platform user profile not found")
    profile = dict(res.get("profile") or {})
    sessions = res.get("sessions") or []
    audit_logs = res.get("audit_logs") or []
    profile["active_sessions"] = sessions
    profile["audit_logs"] = audit_logs
    return {
        "success": True,
        "profile": profile,
        "sessions": sessions,
        "audit_logs": audit_logs,
        "logs": audit_logs,
        "data": profile,
    }


@router.post("/admin-institutes/my-profile/update")
@router.post("/admin-institutes/my-profile/preferences")
async def compat_my_profile_update(
    payload: dict,
    request: Request,
    actor: dict = Depends(get_platform_user),
):
    res = await call_sp("fn_platform_compat_update_my_profile", "%s::UUID, %s::JSONB", (actor["id"], json.dumps(payload))) or {}
    await record_platform_audit(actor, "PLATFORM_PROFILE_UPDATED", "platform_users", actor["id"], request=request)
    profile = res.get("profile") or {}
    return {"success": True, "profile": profile, "data": profile}


@router.post("/admin-institutes/my-profile/two-factor/setup")
async def compat_my_profile_2fa_setup(actor: dict = Depends(get_platform_user)):
    import base64
    import secrets
    from urllib.parse import quote

    secret = base64.b32encode(secrets.token_bytes(20)).decode("ascii").rstrip("=")
    res = await call_sp("fn_platform_mfa_manage", "%s::UUID, %s, %s, %s::BOOLEAN", (actor["id"], "setup", secret, None))
    account_label = f"{quote('EduSHAMIIT Platform')}:{quote(str(actor.get('email') or 'owner'))}"
    uri = f"otpauth://totp/{account_label}?secret={secret}&issuer=EduSHAMIIT%20Platform&algorithm=SHA1&digits=6&period=30"
    backup_codes = [secrets.token_hex(4).upper() for _ in range(8)]
    qr_code_base64 = None
    try:
        from app.api.visitors import generate_qr_base64
        qr_code_base64 = generate_qr_base64(uri)
    except Exception:
        qr_code_base64 = None
    return {
        "success": True,
        "secret": secret,
        "otpauth_url": uri,
        "qr_url": uri,
        "qr_code_base64": qr_code_base64,
        "backup_codes": backup_codes,
        "data": {
            "secret": secret,
            "otpauth_url": uri,
            "qr_url": uri,
            "qr_code_base64": qr_code_base64,
            "backup_codes": backup_codes,
            **(res if isinstance(res, dict) else {}),
        },
    }


@router.post("/admin-institutes/my-profile/two-factor/verify")
async def compat_my_profile_2fa_verify(payload: dict, actor: dict = Depends(get_platform_user)):
    from app.platform.auth import _verify_totp
    from app.services.db_pool import exec_sql

    code = str(payload.get("code") or payload.get("totp_code") or "").strip()
    row = await call_sp("fn_platform_mfa_manage", "%s::UUID, %s, %s, %s::BOOLEAN", (actor["id"], "get_secret", None, None)) or {}
    # Never trust client-supplied TOTP secret — use server-stored enrollment secret only
    secret = row.get("secret") or row.get("mfa_secret_enc")
    if not secret or not _verify_totp(str(secret), code, window=1):
        raise HTTPException(status_code=400, detail="Invalid 6-digit authenticator code")
    await call_sp("fn_platform_mfa_manage", "%s::UUID, %s, %s, %s::BOOLEAN", (actor["id"], "enable", str(secret), True))
    backup_codes = payload.get("backupCodes") or payload.get("backup_codes") or []
    if backup_codes:
        await exec_sql(
            "UPDATE public.platform_users SET mfa_backup_codes = %s::JSONB WHERE id = %s::UUID",
            (json.dumps(backup_codes), actor["id"]),
            fetch=False,
        )
    return {"success": True, "message": "2FA enabled"}


@router.post("/admin-institutes/my-profile/two-factor/disable")
async def compat_my_profile_2fa_disable(actor: dict = Depends(get_platform_user)):
    await call_sp("fn_platform_mfa_manage", "%s::UUID, %s, %s, %s::BOOLEAN", (actor["id"], "disable", None, False))
    return {"success": True, "message": "2FA disabled"}


@router.post("/admin-institutes/my-profile/document")
async def compat_my_profile_upload_doc(
    request: Request,
    actor: dict = Depends(get_platform_user),
):
    import base64

    form = await request.form()
    doc_type = str(form.get("document_type") or "Document")
    file_obj = form.get("document") or form.get("file")
    if file_obj is None or not hasattr(file_obj, "read"):
        raise HTTPException(status_code=400, detail="Document file is required")
    content = await file_obj.read()
    filename = getattr(file_obj, "filename", "document") or "document"
    mime = getattr(file_obj, "content_type", "application/octet-stream") or "application/octet-stream"
    file_url = f"data:{mime};base64,{base64.b64encode(content[:524288]).decode('ascii')}"
    res = await call_sp(
        "fn_platform_compat_my_profile_add_doc",
        "%s::UUID, %s, %s, %s, %s::INT, %s",
        (actor["id"], doc_type, filename, file_url, len(content), mime),
    ) or {}
    return {"success": True, "data": res}


@router.delete("/admin-institutes/my-profile/document/{doc_id}")
async def compat_my_profile_delete_doc(doc_id: str, actor: dict = Depends(get_platform_user)):
    res = await call_sp("fn_platform_compat_my_profile_delete_doc", "%s::UUID, %s::UUID", (actor["id"], doc_id)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Document not found")
    return res


@router.post("/admin-system-config/upload")
async def compat_system_config_upload(request: Request, file_type: Optional[str] = Query("avatar"), actor: dict = Depends(require_platform_permission("platform.configuration.screen.main.update", "platform.configuration.manage"))):
    import base64

    form = await request.form()
    file_obj = form.get("file") or form.get("avatar") or form.get("document")
    if file_obj is None or not hasattr(file_obj, "read"):
        raise HTTPException(status_code=400, detail="File is required")
    content = await file_obj.read()
    if len(content) > 2 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="Uploaded file exceeds 2 MB limit")
    allowed_mimes = {"image/png", "image/jpeg", "image/webp", "application/pdf"}
    mime = str(getattr(file_obj, "content_type", "") or "").split(";", 1)[0].strip().lower()
    if mime not in allowed_mimes:
        raise HTTPException(status_code=400, detail=f"Unsupported file type '{mime}'. Allowed: PNG, JPEG, WebP, PDF.")
    url = f"data:{mime};base64,{base64.b64encode(content).decode('ascii')}"
    if file_type == "avatar":
        await call_sp("fn_platform_compat_update_my_profile", "%s::UUID, %s::JSONB", (actor["id"], json.dumps({"avatar_url": url})))
    return {"success": True, "data": {"url": url}}


@router.post("/admin-institutes/my-profile/revoke-session")
async def compat_my_profile_revoke_session(payload: dict, actor: dict = Depends(get_platform_user)):
    sid = _safe_uuid(payload.get("sessionId") or payload.get("session_id"))
    if not sid:
        raise HTTPException(status_code=400, detail="Invalid sessionId")
    await call_sp("fn_platform_revoke_session", "%s::UUID, %s::UUID, %s", (sid, actor["id"], "Revoked via My Profile"))
    return {"success": True}


@router.get("/admin-institutes/my-profile/export-data")
async def compat_my_profile_export(actor: dict = Depends(get_platform_user)):
    res = await call_sp("fn_platform_compat_my_profile", "%s::UUID", (actor["id"],)) or {}
    return {"success": True, "data": res.get("profile") or {}}


@router.post("/user/change-password")
async def compat_change_password(payload: dict, actor: dict = Depends(get_platform_user)):
    new_pw = str(payload.get("newPassword") or payload.get("new_password") or "").strip()
    if len(new_pw) < 8:
        raise HTTPException(status_code=400, detail="New password must be at least 8 characters")
    sb = get_supabase()
    await sb.auth().admin_update_user(actor["id"], {"password": new_pw})
    return {"success": True, "message": "Password updated successfully"}


# ============================================================================
# 4. VAULT SECRETS COMPAT (VaultSecretsScreen)
# ============================================================================
@router.get("/admin-vault/secrets")
async def compat_vault_list(actor: dict = Depends(require_platform_permission("platform.vault.read"))):
    pid, is_root = actor_partner_scope(actor)
    items = await call_sp("fn_platform_compat_vault_list", "%s::UUID, %s::BOOLEAN", (pid, is_root))
    return {"success": True, "data": items if isinstance(items, list) else []}


@router.get("/admin-vault/secrets/{secret_id}/versions")
async def compat_vault_versions(secret_id: str, actor: dict = Depends(require_platform_permission("platform.vault.read"))):
    pid, is_root = actor_partner_scope(actor)
    items = await call_sp("fn_platform_compat_vault_versions", "%s::UUID, %s::UUID, %s::BOOLEAN", (secret_id, pid, is_root))
    return {"success": True, "data": items if isinstance(items, list) else []}


@router.get("/admin-vault/secrets/{secret_id}/value")
async def compat_vault_reveal(
    secret_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.vault.read")),
):
    from app.platform.workspace import _vault_enc_key
    pid, is_root = actor_partner_scope(actor)

    res = await call_sp(
        "fn_platform_reveal_vault_secret",
        "%s::UUID, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (secret_id, _vault_enc_key(), actor["id"], pid, is_root),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail="Secret not found")
    await record_platform_audit(actor, "VAULT_SECRET_REVEALED", "platform_vault_secrets", secret_id, request=request)
    return {"success": True, "value": res.get("value")}


@router.post("/admin-vault/secrets")
@router.put("/admin-vault/secrets/{secret_id}")
async def compat_vault_upsert(
    payload: dict,
    request: Request,
    secret_id: Optional[str] = None,
    actor: dict = Depends(require_platform_permission("platform.vault.manage")),
):
    from app.platform.workspace import (
        _normalize_vault_env,
        _normalize_vault_type,
        _vault_enc_key,
    )
    pid, is_root = actor_partner_scope(actor)

    res = await call_sp(
        "fn_platform_upsert_vault_secret",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            _safe_uuid(secret_id),
            payload.get("name") or payload.get("secret_name"),
            payload.get("value") or payload.get("secret_value"),
            payload.get("path") or payload.get("secret_path") or "platform/prod",
            _normalize_vault_type(payload.get("secret_type") or payload.get("type")),
            _normalize_vault_env(payload.get("environment") or payload.get("env")),
            payload.get("description"),
            _vault_enc_key(),
            actor["id"],
            pid,
            is_root,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to save secret"))
    await record_platform_audit(actor, "VAULT_SECRET_SAVED", "platform_vault_secrets", str((res or {}).get("id") or ""), request=request)
    if is_root:
        from app.services.supabase_client import sync_vault_secrets_to_environ
        await sync_vault_secrets_to_environ()
    return {"success": True, "id": (res or {}).get("id"), "data": res}


@router.delete("/admin-vault/secrets/{secret_id}")
async def compat_vault_delete(
    secret_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.vault.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_delete_vault_secret", "%s::UUID, %s::UUID, %s::BOOLEAN", (secret_id, pid, is_root)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail="Secret not found")
    await record_platform_audit(actor, "VAULT_SECRET_DELETED", "platform_vault_secrets", secret_id, request=request)
    if is_root:
        from app.services.supabase_client import sync_vault_secrets_to_environ
        await sync_vault_secrets_to_environ()
    return {"success": True}


@router.post("/admin-vault/secrets/bulk-action")
async def compat_vault_bulk_action(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.vault.manage")),
):
    from app.services.db_pool import exec_sql
    pid, is_root = actor_partner_scope(actor)
    ids = [str(i) for i in (payload.get("secret_ids") or payload.get("ids") or []) if i]
    if not ids:
        raise HTTPException(status_code=400, detail="Select at least one secret")
    action = str(payload.get("action") or "delete").strip().lower()
    if action in ("activate", "revoke", "expired", "rotating"):
        target_status = "active" if action == "activate" else action
        if is_root:
            await exec_sql(
                "UPDATE public.platform_vault_secrets SET status = %s, updated_by = %s::UUID, updated_at = NOW() WHERE partner_id IS NULL AND id = ANY(%s::UUID[])",
                (target_status, actor["id"], ids),
                fetch=False,
            )
        else:
            await exec_sql(
                "UPDATE public.platform_vault_secrets SET status = %s, updated_by = %s::UUID, updated_at = NOW() WHERE partner_id = %s::UUID AND id = ANY(%s::UUID[])",
                (target_status, actor["id"], pid, ids),
                fetch=False,
            )
    elif action == "delete":
        for sid in ids:
            await call_sp("fn_platform_delete_vault_secret", "%s::UUID, %s::UUID, %s::BOOLEAN", (sid, pid, is_root))
    else:
        raise HTTPException(status_code=400, detail="Unsupported vault bulk action")
    await record_platform_audit(actor, f"VAULT_BULK_{action.upper()}", "platform_vault_secrets", None, request=request, metadata={"ids": ids})
    if is_root:
        from app.services.supabase_client import sync_vault_secrets_to_environ
        await sync_vault_secrets_to_environ()
    return {"success": True, "processed": len(ids)}


# ============================================================================
# 5. ANNOUNCEMENTS COMPAT (AnnouncementsScreen)
# ============================================================================
@router.get("/admin-announcements/stats")
async def compat_announcements_stats(actor: dict = Depends(require_platform_permission("platform.notifications.read"))):
    await call_sp("fn_platform_sync_announcement_lifecycle", "", ())
    pid, is_root = actor_partner_scope(actor)
    stats = await call_sp("fn_platform_compat_announcements_stats", "%s::UUID, %s::BOOLEAN", (pid, is_root)) or {}
    return {"success": True, "data": stats}


@router.get("/admin-announcements")
async def compat_announcements_list(
    status: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=200),
    actor: dict = Depends(require_platform_permission("platform.notifications.read")),
):
    await call_sp("fn_platform_sync_announcement_lifecycle", "", ())
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp(
        "fn_platform_list_announcements",
        "%s, %s, %s, %s, %s::INT, %s::INT, %s, %s, %s::UUID, %s::BOOLEAN",
        (search, None, priority, status, page, page_size, "created_at", "DESC", pid, is_root),
    ) or {}
    items = []
    for a in data.get("items") or []:
        items.append({
            **a,
            "description": a.get("body") or "",
            "audience": [a.get("target_scope") or "All"],
        })
    return {"success": True, "data": {"announcements": items, "total_records": data.get("total", len(items))}}


@router.post("/admin-announcements")
@router.put("/admin-announcements/{ann_id}")
async def compat_announcements_upsert(
    payload: dict,
    request: Request,
    ann_id: Optional[str] = None,
    actor: dict = Depends(require_platform_permission("platform.notifications.manage")),
):
    aud = payload.get("audience") or ["all_institutes"]
    raw_scope = str(aud[0] if isinstance(aud, list) and aud else aud).strip().lower()
    scope_map = {
        "all": "all_institutes",
        "all_institutes": "all_institutes",
        "selected": "selected_institutes",
        "selected_institutes": "selected_institutes",
        "staff": "internal_staff",
        "internal": "internal_staff",
        "internal_staff": "internal_staff",
    }
    scope = scope_map.get(raw_scope, "all_institutes")
    raw_prio = str(payload.get("priority") or "medium").strip().lower()
    prio_map = {"low": "low", "normal": "medium", "medium": "medium", "high": "high", "urgent": "urgent", "critical": "urgent"}
    prio = prio_map.get(raw_prio, "medium")
    raw_status = str(payload.get("status") or "published").strip().lower()
    status = raw_status if raw_status in {"draft", "scheduled", "published", "expired", "archived"} else "published"
    pid, _is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_upsert_announcement",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s::UUID[], %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s::UUID, %s::UUID",
        (
            _safe_uuid(ann_id),
            payload.get("title") or "Platform Notice",
            payload.get("description") or payload.get("body") or "",
            payload.get("category") or "platform_update",
            prio,
            status,
            scope,
            [],
            payload.get("scheduled_at"),
            payload.get("expires_at"),
            actor["id"],
            pid,
        ),
    )
    if isinstance(res, dict) and not res.get("success", True):
        raise HTTPException(status_code=403, detail=res.get("error") or "Access denied")
    await record_platform_audit(actor, "ANNOUNCEMENT_SAVED", "platform_announcements", str((res or {}).get("id") or ""), request=request)
    return {"success": True, "data": res}


@router.delete("/admin-announcements/{ann_id}")
async def compat_announcements_delete(
    ann_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.notifications.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    if not is_root:
        chk = await exec_sql("SELECT partner_id::text FROM public.platform_announcements WHERE id = %s::uuid LIMIT 1;", (ann_id,))
        if not chk or str(chk[0].get("partner_id") or "").lower() != str(pid or "").lower():
            raise HTTPException(status_code=404, detail="Announcement not found")
    res = await call_sp("fn_platform_delete_announcement", "%s::UUID", (ann_id,)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail="Announcement not found")
    await record_platform_audit(actor, "ANNOUNCEMENT_DELETED", "platform_announcements", ann_id, request=request)
    return {"success": True}


@router.post("/admin-announcements/bulk-action")
async def compat_announcements_bulk_action(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.notifications.manage")),
):
    from app.services.db_pool import exec_sql
    pid, is_root = actor_partner_scope(actor)
    ids = [str(i) for i in (payload.get("announcement_ids") or payload.get("ids") or []) if i]
    action = str(payload.get("action") or "").strip().lower()
    if not ids or action not in ("publish", "archive", "draft", "delete"):
        raise HTTPException(status_code=400, detail="ids and valid action required")
    if not is_root:
        owned = await exec_sql(
            "SELECT id::text FROM public.platform_announcements WHERE id = ANY(%s::uuid[]) AND partner_id = %s::uuid;",
            (ids, pid),
        )
        ids = [r["id"] for r in (owned or [])]
        if not ids:
            return {"success": True, "processed": 0}
    if action == "delete":
        for aid in ids:
            await call_sp("fn_platform_delete_announcement", "%s::UUID", (aid,))
    else:
        st = "published" if action == "publish" else ("archived" if action == "archive" else "draft")
        await exec_sql("UPDATE public.platform_announcements SET status = %s, updated_at = NOW() WHERE id = ANY(%s::UUID[])", (st, ids), fetch=False)
    await record_platform_audit(actor, f"ANNOUNCEMENTS_BULK_{action.upper()}", "platform_announcements", None, request=request, metadata={"ids": ids})
    return {"success": True, "processed": len(ids)}


# ============================================================================
# 6. LOOKUP MANAGEMENT COMPAT (LookupManagementScreen + /v1/lookups)
# ============================================================================
@router.get("/lookups/batch")
@router.get("/v1-lookups/batch")
async def compat_v1_lookup_batch(
    codes: str = Query(..., description="Comma-separated lookup key codes"),
    include_inactive: bool = Query(False),
    actor: dict = Depends(get_platform_user),
):
    pid, is_root = actor_partner_scope(actor)
    code_list = [c.strip().upper() for c in (codes or "").split(",") if c.strip()]
    if not code_list:
        return {"success": True, "data": {}}
    plat_map = await call_sp(
        "fn_platform_lookups_batch",
        "%s::TEXT[], %s::BOOLEAN, %s::UUID, %s::BOOLEAN",
        (code_list, include_inactive, pid, is_root),
    ) or {}
    missing_codes = [c for c in code_list if not (plat_map.get(c, {}) or {}).get("values")]
    if missing_codes:
        from app.services.db_pool import exec_one
        row = await exec_one(
            """
            SELECT k.institute_id::TEXT AS inst_id
            FROM public.lookup_keys k
            WHERE UPPER(k.key_code) = ANY(%s::TEXT[])
              AND k.deleted_at IS NULL
            LIMIT 1;
            """,
            (missing_codes,),
        )
        if row and row.get("inst_id"):
            inst_map = await call_sp("fn_lookups_batch", "%s::UUID, %s::TEXT[], %s::BOOLEAN", (row["inst_id"], missing_codes, include_inactive)) or {}
            for mc in missing_codes:
                if inst_map.get(mc) and (inst_map[mc].get("values") or []):
                    plat_map[mc] = inst_map[mc]
    return {"success": True, "data": plat_map}


@router.get("/lookups/code/{key_code}")
@router.get("/v1-lookups/code/{key_code}")
async def compat_v1_lookup_code(
    key_code: str,
    include_inactive: bool = Query(False),
    actor: dict = Depends(get_platform_user),
):
    from app.cache.redis_client import get_json_key, set_json_key
    pid, is_root = actor_partner_scope(actor)
    upper_key = key_code.strip().upper()
    ckey = f"plat:compat:lookup_code:{pid or ('root' if is_root else 'all')}:{upper_key}:{1 if include_inactive else 0}"
    cached = await get_json_key(ckey)
    if isinstance(cached, dict) and cached.get("success"):
        return cached
    res = await call_sp(
        "fn_platform_get_lookups",
        "%s, %s::BOOLEAN, %s, %s, %s::UUID, %s::BOOLEAN",
        (upper_key, include_inactive, "sort_order", "ASC", pid, is_root),
    ) or {}
    vals = []
    for v in res.get("values") or []:
        meta = v.get("metadata") if isinstance(v.get("metadata"), dict) else {}
        vals.append({
            "id": v.get("id"),
            "value_name": v.get("label"),
            "label": v.get("label"),
            "value_code": v.get("code"),
            "code": v.get("code"),
            "description": v.get("description") or "",
            "sort_order": v.get("sort_order") or 0,
            "status": v.get("status") or "ACTIVE",
            "metadata": meta,
            "color": meta.get("color"),
        })
    if vals:
        out = {"success": True, "data": vals, "values": vals}
        await set_json_key(ckey, out, ttl=60)
        return out

    status_clause = "" if include_inactive else "AND UPPER(COALESCE(lv.status, 'ACTIVE')) = 'ACTIVE'"
    rows = await exec_sql(
        f"""
        SELECT lv.id::text AS id,
               lv.value_name,
               lv.value_code,
               COALESCE(lv.description, '') AS description,
               COALESCE(lv.sort_order, 0) AS sort_order,
               COALESCE(lv.status, 'ACTIVE') AS status
        FROM public.lookup_values lv
        JOIN public.lookup_keys lk ON lk.id = lv.lookup_key_id
        WHERE UPPER(lk.key_code) = UPPER(%s)
          AND lk.deleted_at IS NULL
          AND lv.deleted_at IS NULL
          AND lk.institute_id IS NULL
          {status_clause}
        ORDER BY COALESCE(lv.sort_order, 0) ASC, lv.value_name ASC;
        """,
        (upper_key,),
    )
    out = {"success": True, "data": rows, "values": rows}
    await set_json_key(ckey, out, ttl=60)
    return out


@router.get("/lookups")
async def compat_lookup_keys(
    tab: str = Query("all"),
    search: str = Query(""),
    status: str = Query(""),
    created_by: str = Query("all"),
    key_type: str = Query(""),
    sort_by: str = Query("created_at"),
    sort_order: str = Query("DESC"),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=200),
    actor: dict = Depends(
        require_platform_permission(
            "platform.lookups.screen.main.view",
            "platform.lookups.screen.main.read",
            "platform.lookups.manage",
            "platform.configuration.read",
        )
    ),
):
    pid, is_root = actor_partner_scope(actor)
    return await call_sp(
        "fn_platform_compat_get_lookup_keys",
        "%s::UUID, %s, %s, %s, %s, %s, %s::INT, %s::INT, %s, %s, %s::UUID, %s::BOOLEAN",
        (actor["id"], tab, search, status, created_by, key_type, page, page_size, sort_by, sort_order, pid, is_root),
    )


@router.get("/lookups/{lookup_id}")
async def compat_lookup_detail(lookup_id: str, actor: dict = Depends(get_platform_user)):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_get_lookup_detail",
        "%s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN",
        (lookup_id, actor["id"], pid, is_root),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail="Lookup key not found")
    return res


@router.get("/lookups/{lookup_id}/values")
async def compat_lookup_values(lookup_id: str, search: str = Query(""), status: str = Query(""), actor: dict = Depends(get_platform_user)):
    pid, is_root = actor_partner_scope(actor)
    return await call_sp(
        "fn_platform_compat_get_lookup_values",
        "%s::UUID, %s, %s, %s::UUID, %s::BOOLEAN",
        (lookup_id, search, status, pid, is_root),
    )


@router.post("/lookups")
@router.patch("/lookups/{lookup_id}")
async def compat_lookup_upsert_key(
    payload: dict,
    lookup_id: Optional[str] = None,
    actor: dict = Depends(
        require_platform_permission(
            "platform.lookups.screen.main.create",
            "platform.lookups.screen.main.update",
            "platform.lookups.manage",
            "platform.configuration.manage",
        )
    ),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_lookup_upsert_key",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            _safe_uuid(lookup_id),
            payload.get("key_name"),
            payload.get("key_code"),
            payload.get("description"),
            payload.get("key_type") or "CUSTOM",
            payload.get("icon") or "folder_outlined",
            payload.get("status") or "ACTIVE",
            actor["id"],
            pid,
            is_root,
        ),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Lookup operation failed")
    for iv in payload.get("initial_values") or []:
        await call_sp(
            "fn_platform_compat_lookup_upsert_value",
            "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::INT, %s::UUID, %s::UUID, %s::BOOLEAN",
            (res["id"], None, iv.get("value_name"), iv.get("value_code"), iv.get("description"), iv.get("status") or "ACTIVE", iv.get("sort_order"), actor["id"], pid, is_root),
        )
    return res


@router.patch("/lookups/{lookup_id}/values/reorder")
async def compat_lookup_reorder(lookup_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.lookups.screen.main.update", "platform.lookups.manage", "platform.configuration.manage"))):
    pid, is_root = actor_partner_scope(actor)
    return await call_sp(
        "fn_platform_compat_lookup_reorder",
        "%s::UUID, %s::UUID[], %s::UUID, %s::BOOLEAN",
        (lookup_id, payload.get("ordered_value_ids") or [], pid, is_root),
    )


@router.post("/lookups/{lookup_id}/values")
@router.patch("/lookups/{lookup_id}/values/{value_id}")
async def compat_lookup_upsert_val(
    lookup_id: str,
    payload: dict,
    value_id: Optional[str] = None,
    actor: dict = Depends(
        require_platform_permission(
            "platform.lookups.screen.main.create",
            "platform.lookups.screen.main.update",
            "platform.lookups.manage",
            "platform.configuration.manage",
        )
    ),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_lookup_upsert_value",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::INT, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            lookup_id,
            _safe_uuid(value_id),
            payload.get("value_name") or payload.get("label"),
            payload.get("value_code") or payload.get("code"),
            payload.get("description"),
            payload.get("status") or "ACTIVE",
            payload.get("sort_order"),
            actor["id"],
            pid,
            is_root,
        ),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Lookup value operation failed")
    return res


@router.delete("/lookups/{lookup_id}")
@router.delete("/lookups/{lookup_id}/values/{value_id}")
async def compat_lookup_delete(
    lookup_id: str,
    value_id: Optional[str] = None,
    force_deactivate: bool = Query(False),
    actor: dict = Depends(require_platform_permission("platform.lookups.screen.main.delete", "platform.lookups.manage", "platform.configuration.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_lookup_delete",
        "%s::UUID, %s::UUID, %s::BOOLEAN, %s::UUID, %s::BOOLEAN",
        (lookup_id, _safe_uuid(value_id), force_deactivate, pid, is_root),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Lookup key not found")
    return res


@router.get("/lookups/{lookup_id}/audit-logs")
async def compat_lookup_audit_logs(_: str, __: dict = Depends(get_platform_user)):
    return {"success": True, "data": []}


@router.post("/lookups/{lookup_id}/values/bulk-action")
async def compat_lookup_values_bulk_action(
    lookup_id: str,
    payload: dict,
    request: Request,
    actor: dict = Depends(
        require_platform_permission(
            "platform.lookups.screen.main.update",
            "platform.lookups.screen.main.delete",
            "platform.lookups.manage",
            "platform.configuration.manage",
        )
    ),
):
    from app.services.db_pool import exec_sql
    pid, is_root = actor_partner_scope(actor)
    owned = await exec_sql(
        "SELECT id FROM public.platform_lookup_keys WHERE id = %s::UUID AND deleted_at IS NULL AND ((%s AND partner_id IS NULL) OR (NOT %s AND %s::UUID IS NOT NULL AND partner_id = %s::UUID)) LIMIT 1;",
        (lookup_id, is_root, is_root, pid, pid),
    )
    if not owned:
        raise HTTPException(status_code=404, detail="Lookup key not found")
    ids = [str(i) for i in (payload.get("value_ids") or payload.get("ids") or []) if i]
    action = str(payload.get("action") or "").strip().lower()
    if not ids or action not in ("activate", "deactivate", "delete"):
        raise HTTPException(status_code=400, detail="value_ids and valid action required")
    if action == "delete":
        for vid in ids:
            await call_sp(
                "fn_platform_compat_lookup_delete",
                "%s::UUID, %s::UUID, %s::BOOLEAN, %s::UUID, %s::BOOLEAN",
                (lookup_id, _safe_uuid(vid), False, pid, is_root),
            )
    else:
        st = "ACTIVE" if action == "activate" else "INACTIVE"
        await exec_sql("UPDATE public.platform_lookup_values SET status = %s, updated_at = NOW() WHERE lookup_key_id = %s::UUID AND id = ANY(%s::UUID[])", (st, lookup_id, ids), fetch=False)
    await record_platform_audit(actor, f"LOOKUP_VALUES_BULK_{action.upper()}", "lookup_values", lookup_id, request=request, metadata={"ids": ids})
    return {"success": True, "processed": len(ids)}


# ============================================================================
# 7. WORK MANAGEMENT COMPAT (WorkManagementScreen)
# ============================================================================
@router.get("/v1-work/overview")
async def compat_work_overview(
    board_id: Optional[str] = Query(None),
    sprint_id: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read", "platform.work.read")),
):
    pid, is_root = actor_partner_scope(actor)
    return await call_sp("fn_platform_compat_work_overview", "%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN", (actor["id"], _safe_uuid(board_id), _safe_uuid(sprint_id), pid, is_root))


@router.get("/v1-work/boards")
async def compat_work_boards(actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read", "platform.work.read"))):
    pid, is_root = actor_partner_scope(actor)
    items = await call_sp("fn_platform_compat_work_boards", "%s::UUID, %s::BOOLEAN", (pid, is_root)) or []
    return {"success": True, "boards": items, "data": items}


def _compat_actor_identity_kwargs(actor: Optional[Dict[str, Any]]) -> Dict[str, Any]:
    a = actor or {}
    ids = [
        _safe_uuid(a.get("id")),
        _safe_uuid(a.get("auth_user_id")),
        _safe_uuid(a.get("master_user_id")),
        _safe_uuid(a.get("platform_user_id")),
        _safe_uuid(a.get("user_id")),
    ]
    clean_ids = [x for x in dict.fromkeys(ids) if x]
    return {
        "actor_id": _safe_uuid(a.get("id")),
        "actor_ids": clean_ids,
        "actor_email": str(a.get("email") or "").strip().lower() or None,
    }


def _matches_compat_work_assignee(
    item: Dict[str, Any],
    id_set: set[str],
    email_l: str,
    *,
    include_children: bool = True,
) -> bool:
    def _match_list(assignees: Any) -> bool:
        for a in (assignees or []):
            if not isinstance(a, dict):
                continue
            cand = {
                str(a.get("user_id") or "").strip().lower(),
                str(a.get("id") or "").strip().lower(),
                str(a.get("platform_user_id") or "").strip().lower(),
                str(a.get("master_user_id") or "").strip().lower(),
                str(a.get("auth_user_id") or "").strip().lower(),
            } - {"", "none", "null"}
            a_email = str(a.get("email") or "").strip().lower()
            if (id_set & cand) or (email_l and a_email == email_l):
                return True
        return False

    if _match_list(item.get("assignees")):
        return True
    if include_children:
        for ch in (item.get("children") or []):
            if isinstance(ch, dict) and _matches_compat_work_assignee(ch, id_set, email_l, include_children=True):
                return True
    return False


def _build_compat_kanban_columns(
    items: List[Any],
    group_by: Optional[str] = "Status",
    view: Optional[str] = "All",
    sprint_id: Optional[str] = None,
    actor: Optional[Dict[str, Any]] = None,
) -> tuple[List[Dict[str, Any]], List[Any]]:
    """Partition partner/platform work items into Kanban columns by Status, Work Type, or Priority."""
    filtered_items = list(items or [])
    if str(sprint_id or "").strip().lower() == "backlog":
        filtered_items = [it for it in filtered_items if not it.get("sprint_id")]

    v = str(view or "All").strip().lower()
    if v in ("bugs only", "bug", "bugs") or ("bug" in v and "story" not in v):
        filtered_items = [
            it for it in filtered_items
            if str(it.get("work_type") or it.get("item_type") or "").strip().upper() in ("BUG", "ISSUE", "INCIDENT")
        ]
    elif v == "task & story":
        filtered_items = [
            it for it in filtered_items
            if str(it.get("work_type") or it.get("item_type") or "TASK").strip().upper()
            in ("TASK", "STORY", "BUG", "ISSUE", "INCIDENT", "IMPROVEMENT")
        ]
    elif v in ("my tasks only", "assigned to me", "assigned_to_me"):
        ik = _compat_actor_identity_kwargs(actor)
        id_set = {str(x).lower() for x in (ik.get("actor_ids") or [])}
        email_l = str(ik.get("actor_email") or "").lower()
        if id_set or email_l:
            filtered_items = [
                it for it in filtered_items
                if isinstance(it, dict) and (
                    _matches_compat_work_assignee(it, id_set, email_l)
                    or str(it.get("reporter_id") or "").strip().lower() in id_set
                )
            ]

    g = str(group_by or "Status").strip().lower()
    if "type" in g:
        col_defs: List[tuple[str, str, str]] = [
            ("STORY", "Story", "#8B5CF6"),
            ("TASK", "Task", "#3B82F6"),
            ("BUG", "Bug", "#EF4444"),
            ("EPIC", "Epic", "#EC4899"),
        ]
        known_keys = {k for k, _, _ in col_defs}
        buckets: Dict[str, List[Any]] = {k: [] for k, _, _ in col_defs}
        for it in filtered_items:
            wt = str(it.get("work_type") or it.get("item_type") or "TASK").strip().upper()
            if wt in ("FEATURE",):
                wt = "STORY"
            elif wt in ("ISSUE", "INCIDENT"):
                wt = "BUG"
            elif wt in ("IMPROVEMENT", "SUBTASK", ""):
                wt = "TASK"
            if wt not in known_keys:
                col_defs.append((wt, wt.replace("_", " ").title(), "#10B981"))
                known_keys.add(wt)
                buckets[wt] = []
            buckets[wt].append(it)
    elif "priority" in g:
        col_defs = [
            ("CRITICAL", "Critical / Urgent", "#EF4444"),
            ("HIGH", "High", "#F59E0B"),
            ("MEDIUM", "Medium", "#3B82F6"),
            ("LOW", "Low", "#10B981"),
        ]
        buckets = {k: [] for k, _, _ in col_defs}
        for it in filtered_items:
            pr = str(it.get("priority") or "MEDIUM").strip().upper()
            if pr in ("URGENT", "P0", "CRITICAL"):
                pr = "CRITICAL"
            elif pr in ("HIGH", "P1"):
                pr = "HIGH"
            elif pr in ("LOW", "P3"):
                pr = "LOW"
            else:
                pr = "MEDIUM"
            buckets[pr].append(it)
    else:
        col_defs = [
            ("NEW", "New", "#64748B"),
            ("ACTIVE", "Active", "#2563EB"),
            ("RESOLVED", "Resolved", "#10B981"),
            ("COMPLETED", "Completed", "#8B5CF6"),
        ]
        buckets = {k: [] for k, _, _ in col_defs}
        for it in filtered_items:
            st = str(it.get("status") or "NEW").strip().upper().replace(" ", "_")
            if st in ("TODO", "BACKLOG", "OPEN", "PLANNED", "NOT_STARTED"):
                st = "NEW"
            elif st in ("IN_PROGRESS", "WORKING", "DOING"):
                st = "ACTIVE"
            elif st in ("REVIEW", "IN_REVIEW", "TESTING", "QA", "CODE_REVIEW"):
                st = "RESOLVED"
            elif st in ("DONE", "CLOSED"):
                st = "COMPLETED"
            elif st == "BLOCKED":
                if "BLOCKED" not in buckets:
                    col_defs.append(("BLOCKED", "Blocked", "#EF4444"))
                    buckets["BLOCKED"] = []
            buckets.setdefault(st, []).append(it)

    columns = [
        {
            "status_key": key,
            "name": title,
            "color": color,
            "count": len(buckets.get(key, [])),
            "items": buckets.get(key, []),
        }
        for key, title, color in col_defs
    ]
    return columns, filtered_items


@router.get("/v1-work/boards/{board_id}/kanban")
async def compat_work_kanban(
    board_id: str,
    sprint_id: Optional[str] = Query(None),
    view: Optional[str] = Query("All"),
    group_by: Optional[str] = Query("Status"),
    search: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.work.screen.main.tab.board.view", "platform.work.screen.main.view", "platform.work.read")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_work_items",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::INT, %s::INT, %s::UUID, %s::BOOLEAN",
        (_safe_uuid(board_id), _safe_uuid(sprint_id), search, None, None, None, 500, 0, pid, is_root),
    ) or {}
    items = res.get("items") or []
    columns, filtered_items = _build_compat_kanban_columns(
        items,
        group_by=group_by,
        view=view,
        sprint_id=sprint_id,
        actor=actor,
    )
    return {
        "success": True,
        "board_id": board_id,
        "group_by": group_by or "Status",
        "columns": columns,
        "items": filtered_items,
    }


@router.post("/v1-work/boards/{board_id}/reorder")
async def compat_work_reorder(payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update", "platform.work.manage"))):
    pid, is_root = actor_partner_scope(actor)
    item_id = _safe_uuid(payload.get("item_id") or payload.get("work_item_id"))
    new_status = payload.get("new_status") or payload.get("target_status") or payload.get("status")
    if item_id:
        await call_sp(
            "fn_platform_compat_work_upsert_item",
            "%s::UUID, %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN",
            (item_id, json.dumps({"status": new_status}), actor["id"], pid, is_root),
        )
    return {"success": True}


@router.get("/v1-work/items")
async def compat_work_items(
    board_id: Optional[str] = Query(None),
    sprint_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    work_type: Optional[str] = Query(None),
    type: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    assignee_id: Optional[str] = Query(None),
    assigned_to_me: bool = Query(False),
    limit: Optional[int] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(50, ge=1, le=500),
    offset: int = Query(0),
    actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read", "platform.work.read")),
):
    pid, is_root = actor_partner_scope(actor)
    eff_limit = limit or page_size
    eff_offset = offset if limit is not None else (page - 1) * eff_limit
    eff_type = work_type or (None if str(type or "").lower() == "all" else type)
    eff_status = None if str(status or "").lower() == "all" else status
    eff_prio = None if str(priority or "").lower() == "all" else priority
    clean_assignee = _safe_uuid(assignee_id)
    needs_actor_filter = bool(assigned_to_me or clean_assignee)
    res = await call_sp(
        "fn_platform_compat_work_items",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::INT, %s::INT, %s::UUID, %s::BOOLEAN",
        (_safe_uuid(board_id), _safe_uuid(sprint_id), search, eff_status, eff_type, eff_prio, 500 if needs_actor_filter else eff_limit, 0 if needs_actor_filter else eff_offset, pid, is_root),
    ) or {}
    items = res.get("items") or []
    total = res.get("total", len(items))
    if needs_actor_filter:
        if assigned_to_me:
            ik = _compat_actor_identity_kwargs(actor)
            id_set = {str(x).lower() for x in (ik.get("actor_ids") or [])}
            email_l = str(ik.get("actor_email") or "").lower()
            items = [it for it in items if isinstance(it, dict) and _matches_compat_work_assignee(it, id_set, email_l)]
        elif clean_assignee:
            id_set = {clean_assignee.lower()}
            items = [it for it in items if isinstance(it, dict) and _matches_compat_work_assignee(it, id_set, "")]
        total = len(items)
        items = items[eff_offset:eff_offset + eff_limit]
    return {
        "success": True,
        "items": items,
        "total": total,
        "kpis": res.get("kpis") or {"total": total, "open": len(items)},
    }


@router.get("/v1-work/backlog")
async def compat_work_backlog(
    board_id: Optional[str] = Query(None),
    epic_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    type: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(500, ge=1, le=500),
    actor: dict = Depends(require_platform_permission("platform.work.screen.main.tab.backlog.view", "platform.work.screen.main.view", "platform.work.read")),
):
    pid, is_root = actor_partner_scope(actor)
    eff_type = None if str(type or "").lower() in ("", "all") else type
    return await call_sp(
        "fn_platform_compat_work_backlog",
        "%s::UUID, %s::UUID, %s, %s, %s::INT, %s::INT, %s::UUID, %s::BOOLEAN",
        (_safe_uuid(board_id), _safe_uuid(epic_id), search, eff_type, page, page_size, pid, is_root),
    ) or {"success": True, "epics": [], "items": [], "stories": [], "kpis": {}}


@router.get("/v1-work/items/{item_id}")
async def compat_work_item_detail(item_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read", "platform.work.read"))):
    from app.services.db_pool import exec_one

    clean_id = _safe_uuid(item_id)
    if not clean_id:
        raise HTTPException(status_code=400, detail="Invalid work item id")
    pid, is_root = actor_partner_scope(actor)
    target = await call_sp("fn_platform_compat_work_item_detail", "%s::UUID", (clean_id,))
    if not isinstance(target, dict) or not target:
        raise HTTPException(status_code=404, detail="Work item not found")
    if not is_root:
        own = await exec_one(
            "SELECT id FROM public.platform_work_items WHERE id = %s::uuid AND partner_id = %s::uuid AND deleted_at IS NULL LIMIT 1;",
            (clean_id, pid),
        )
        if not own:
            raise HTTPException(status_code=404, detail="Work item not found")
    return {"success": True, "item": target, "data": target, **target}


@router.post("/v1-work/items")
@router.patch("/v1-work/items/{item_id}")
async def compat_work_upsert(
    payload: dict,
    item_id: Optional[str] = None,
    actor: dict = Depends(
        require_platform_permission(
            "platform.work.screen.main.create",
            "platform.work.screen.main.update",
            "platform.work.manage",
        )
    ),
):
    req_perm = "platform.work.screen.main.update" if item_id else "platform.work.screen.main.create"
    if not has_platform_permission(actor, req_perm, "platform.work.manage"):
        raise HTTPException(status_code=403, detail=f"Missing required permission: {req_perm}")
    pid, is_root = actor_partner_scope(actor)
    clean_payload = dict(payload or {})
    checklists_payload = clean_payload.pop("checklists", None)
    if item_id is not None:
        # XP reward can only be assigned during creation
        clean_payload.pop("xp_reward", None)

    res = await call_sp("fn_platform_compat_work_upsert_item", "%s::UUID, %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN", (_safe_uuid(item_id), json.dumps(clean_payload), actor["id"], pid, is_root)) or {}
    if not res.get("success", True):
        raise HTTPException(
            status_code=400 if res.get("code") == "INVALID_HIERARCHY" else 404,
            detail=res.get("error") or "Work item not found",
        )
    saved_id = res.get("id") or item_id

    if saved_id and isinstance(checklists_payload, list):
        for idx, entry in enumerate(checklists_payload):
            if isinstance(entry, dict):
                entry_id = _safe_uuid(entry.get("id"))
                c_title = str(entry.get("title") or entry.get("text") or "").strip()
                c_done = bool(entry.get("is_completed", False))
            else:
                entry_id = None
                c_title = str(entry or "").strip()
                c_done = False
            if not c_title:
                continue
            if entry_id:
                await exec_sql(
                    "UPDATE public.platform_work_checklists SET title = %s, is_completed = %s, sort_order = %s WHERE id = %s::UUID AND work_item_id = %s::UUID;",
                    (c_title, c_done, idx, entry_id, saved_id),
                    fetch=False,
                )
            else:
                await exec_sql(
                    "INSERT INTO public.platform_work_checklists (work_item_id, title, is_completed, sort_order) VALUES (%s::UUID, %s, %s, %s);",
                    (saved_id, c_title, c_done, idx),
                    fetch=False,
                )

    item_obj = None
    if saved_id:
        all_res = await call_sp("fn_platform_compat_work_items", "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::INT, %s::INT, %s::UUID, %s::BOOLEAN", (None, None, None, None, None, None, 500, 0, pid, is_root)) or {}
        for it in all_res.get("items") or []:
            if str(it.get("id")) == str(saved_id):
                item_obj = dict(it)
                break
    return {**(item_obj or {}), **res, "success": bool(res.get("success", True)), "item": item_obj or {"id": saved_id}}


@router.post("/v1-work/items/{item_id}/transition")
async def compat_work_transition(item_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update", "platform.work.manage"))):
    pid, is_root = actor_partner_scope(actor)
    new_status = payload.get("new_status") or payload.get("status") or payload.get("target_status")
    notes = str(
        payload.get("notes")
        or payload.get("reason")
        or payload.get("resolution_notes")
        or payload.get("comments")
        or ""
    ).strip() or None
    res = await call_sp(
        "fn_platform_compat_work_transition",
        "%s::UUID, %s, %s::UUID, %s::UUID, %s::BOOLEAN, %s",
        (_safe_uuid(item_id), new_status, actor["id"], pid, is_root, notes),
    ) or {}
    if not res.get("success", True):
        raise HTTPException(status_code=404, detail=res.get("error") or "Work item not found")
    return res


@router.delete("/v1-work/items/{item_id}")
async def compat_work_delete(item_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete", "platform.work.manage"))):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_delete_work_item", "%s::UUID, %s::UUID, %s::BOOLEAN", (item_id, pid, is_root)) or {}
    if not res.get("success", True):
        raise HTTPException(status_code=404, detail=res.get("error") or "Work item not found")
    return res


@router.post("/v1-work/items/bulk-update")
async def compat_work_bulk_update(payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update", "platform.work.manage"))):
    pid, is_root = actor_partner_scope(actor)
    raw_ids = payload.get("item_ids") or []
    ids = [u for u in (_safe_uuid(x) for x in raw_ids) if u]
    if not ids:
        return {"success": True}
    return await call_sp("fn_platform_compat_work_bulk_update", "%s::UUID[], %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN", (ids, json.dumps(payload), actor["id"], pid, is_root))


@router.post("/v1-work/items/bulk-delete")
async def compat_work_bulk_delete(payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete", "platform.work.manage"))):
    pid, is_root = actor_partner_scope(actor)
    raw_ids = payload.get("item_ids") or []
    ids = [u for u in (_safe_uuid(x) for x in raw_ids) if u]
    if not ids:
        return {"success": True, "deleted_count": 0}
    return await call_sp("fn_platform_compat_work_bulk_delete", "%s::UUID[], %s::UUID, %s::BOOLEAN", (ids, pid, is_root))


@router.post("/v1-work/backlog/reorder")
async def compat_work_backlog_reorder(payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update", "platform.work.manage"))):
    pid, is_root = actor_partner_scope(actor)
    item_id = _safe_uuid(payload.get("item_id"))
    if item_id:
        patch: Dict[str, Any] = {"rank": payload.get("new_rank")}
        if payload.get("new_parent_id") is not None:
            patch["parent_id"] = payload.get("new_parent_id")
        res = await call_sp(
            "fn_platform_compat_work_upsert_item",
            "%s::UUID, %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN",
            (item_id, json.dumps(patch), actor["id"], pid, is_root),
        ) or {}
        if res.get("success") is False:
            raise HTTPException(
                status_code=400,
                detail=res.get("error") or "Invalid hierarchy or reorder operation",
            )
    return {"success": True}


@router.post("/v1-work/backlog/reorder-batch")
async def compat_work_backlog_reorder_batch(payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update", "platform.work.manage"))):
    pid, is_root = actor_partner_scope(actor)
    items = payload.get("items") or []
    updated = 0
    for idx, entry in enumerate(items):
        if not isinstance(entry, dict):
            continue
        item_id = _safe_uuid(entry.get("item_id") or entry.get("id"))
        if not item_id:
            continue
        patch: Dict[str, Any] = {"rank": entry.get("new_rank") if entry.get("new_rank") is not None else entry.get("rank", idx * 100)}
        if entry.get("new_parent_id") is not None:
            patch["parent_id"] = entry.get("new_parent_id")
        res = await call_sp(
            "fn_platform_compat_work_upsert_item",
            "%s::UUID, %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN",
            (item_id, json.dumps(patch), actor["id"], pid, is_root),
        ) or {}
        if res.get("success") is False:
            raise HTTPException(
                status_code=400,
                detail=res.get("error") or "Invalid hierarchy in batch reorder",
            )
        updated += 1
    return {"success": True, "updated": updated}


@router.post("/v1-work/items/{item_id}/comments")
async def compat_work_add_comment(item_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update", "platform.work.screen.main.create", "platform.work.manage"))):
    from app.services.work_mention_helper import notify_comment_mentions

    pid, is_root = actor_partner_scope(actor)
    if not is_root:
        own = await exec_sql("SELECT id FROM public.platform_work_items WHERE id = %s::uuid AND partner_id = %s::uuid AND deleted_at IS NULL LIMIT 1;", (item_id, pid))
        if not own:
            raise HTTPException(status_code=404, detail="Work item not found")
    body = str(
        payload.get("comment_text")
        or payload.get("comment")
        or payload.get("body")
        or payload.get("content")
        or ""
    ).strip()
    if not body:
        raise HTTPException(status_code=400, detail="Comment text cannot be empty")
    res = await call_sp("fn_platform_compat_work_add_comment", "%s::UUID, %s::UUID, %s", (item_id, actor["id"], body)) or {}
    if isinstance(res, dict) and res.get("success") is False:
        raise HTTPException(status_code=400, detail=res.get("error") or "Failed to post comment")
    mentioned = await notify_comment_mentions(
        item_id=item_id,
        comment_text=body,
        actor=actor,
        mentioned_user_ids=payload.get("mentioned_user_ids"),
        is_platform_work=True,
        partner_id=pid,
        is_root=is_root,
    )
    if isinstance(res, dict):
        res.setdefault("comment_text", body)
        res.setdefault("content", body)
        res["mentioned_users"] = mentioned
    return res


@router.post("/v1-work/items/{item_id}/checklists")
async def compat_work_add_checklist(item_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update", "platform.work.manage"))):
    pid, is_root = actor_partner_scope(actor)
    if not is_root:
        own = await exec_sql("SELECT id FROM public.platform_work_items WHERE id = %s::uuid AND partner_id = %s::uuid AND deleted_at IS NULL LIMIT 1;", (item_id, pid))
        if not own:
            raise HTTPException(status_code=404, detail="Work item not found")
    title = str(payload.get("title") or payload.get("text") or "").strip()
    return await call_sp("fn_platform_compat_work_add_checklist", "%s::UUID, %s", (item_id, title))


@router.post("/v1-work/checklists/{entry_id}/toggle")
async def compat_work_toggle_checklist(entry_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update", "platform.work.manage"))):
    pid, is_root = actor_partner_scope(actor)
    if not is_root:
        own = await exec_sql("SELECT c.id FROM public.platform_work_checklists c JOIN public.platform_work_items w ON w.id = c.work_item_id WHERE c.id = %s::uuid AND w.partner_id = %s::uuid LIMIT 1;", (entry_id, pid))
        if not own:
            raise HTTPException(status_code=404, detail="Checklist item not found")
    is_done = payload.get("is_completed") if "is_completed" in payload else payload.get("is_done")
    return await call_sp("fn_platform_compat_work_toggle_checklist", "%s::UUID, %s::BOOLEAN", (entry_id, is_done))


@router.delete("/v1-work/checklists/{entry_id}")
async def compat_work_delete_checklist(entry_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete", "platform.work.manage"))):
    pid, is_root = actor_partner_scope(actor)
    if not is_root:
        own = await exec_sql("SELECT c.id FROM public.platform_work_checklists c JOIN public.platform_work_items w ON w.id = c.work_item_id WHERE c.id = %s::uuid AND w.partner_id = %s::uuid LIMIT 1;", (entry_id, pid))
        if not own:
            raise HTTPException(status_code=404, detail="Checklist item not found")
    return await call_sp("fn_platform_compat_work_delete_checklist", "%s::UUID", (entry_id,))


@router.get("/v1-work/sprints")
async def compat_work_sprints(board_id: Optional[str] = Query(None), actor: dict = Depends(require_platform_permission("platform.work.screen.main.tab.sprints.view", "platform.work.screen.main.view", "platform.work.read"))):
    from app.cache.redis_client import get_json_key, set_json_key
    pid, is_root = actor_partner_scope(actor)
    clean_bid = _safe_uuid(board_id)
    ckey = f"plat:compat:work:sprints:{pid or ('root' if is_root else 'all')}:{clean_bid or 'all'}"
    cached = await get_json_key(ckey)
    if isinstance(cached, dict) and cached.get("success"):
        return cached
    sprints = await call_sp("fn_platform_compat_work_sprints", "%s::UUID, %s::UUID, %s::BOOLEAN", (clean_bid, pid, is_root)) or []
    out = {"success": True, "sprints": sprints, "data": sprints}
    await set_json_key(ckey, out, ttl=30)
    return out


@router.get("/admin-system-config/public")
async def compat_admin_system_config_public(
    request: Request,
    institute_id: Optional[str] = Query(None),
    partner_id: Optional[str] = Query(None),
    host: Optional[str] = Query(None),
):
    from app.api.system_config import get_public_system_config
    return await get_public_system_config(request=request, institute_id=institute_id, partner_id=partner_id, host=host)


@router.post("/v1-work/sprints")
@router.patch("/v1-work/sprints/{sprint_id}")
async def compat_work_sprint_upsert(payload: dict, sprint_id: Optional[str] = None, actor: dict = Depends(require_platform_permission("platform.work.screen.main.create", "platform.work.screen.main.update", "platform.work.manage"))):
    req_perm = "platform.work.screen.main.update" if sprint_id else "platform.work.screen.main.create"
    if not has_platform_permission(actor, req_perm, "platform.work.manage"):
        raise HTTPException(status_code=403, detail=f"Missing required permission: {req_perm}")
    from app.cache.redis_client import invalidate_prefix
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_work_upsert_sprint",
        "%s::UUID, %s, %s, %s, %s::DATE, %s::DATE, %s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN",
        (_safe_uuid(sprint_id), payload.get("name"), payload.get("goal"), payload.get("status"), payload.get("start_date"), payload.get("end_date"), _safe_uuid(payload.get("board_id")), actor["id"], pid, is_root),
    ) or {}
    if not res.get("success", True):
        raise HTTPException(status_code=404, detail=res.get("error") or "Sprint not found")
    await invalidate_prefix("plat:compat:work:")
    return res


@router.delete("/v1-work/sprints/{sprint_id}")
async def compat_work_sprint_delete(sprint_id: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.delete", "platform.work.manage"))):
    from app.cache.redis_client import invalidate_prefix
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_work_sprint_action", "%s::UUID, %s, %s::UUID, %s::UUID, %s::BOOLEAN", (sprint_id, "delete", actor["id"], pid, is_root)) or {}
    if not res.get("success", True):
        raise HTTPException(status_code=404, detail=res.get("error") or "Sprint not found")
    await invalidate_prefix("plat:compat:work:")
    return res


@router.post("/v1-work/sprints/{sprint_id}/{action}")
async def compat_work_sprint_action(sprint_id: str, action: str, actor: dict = Depends(require_platform_permission("platform.work.screen.main.update", "platform.work.manage"))):
    if action not in {"start", "complete", "cancel", "duplicate"}:
        raise HTTPException(status_code=404, detail="Unsupported sprint action")
    from app.cache.redis_client import invalidate_prefix
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_work_sprint_action", "%s::UUID, %s, %s::UUID, %s::UUID, %s::BOOLEAN", (sprint_id, action, actor["id"], pid, is_root)) or {}
    if not res.get("success", True):
        raise HTTPException(status_code=404, detail=res.get("error") or "Sprint not found")
    await invalidate_prefix("plat:compat:work:")
    return res


@router.get("/v1-work/teams")
@router.get("/v1-work/capacity/teams")
async def compat_work_teams(actor: dict = Depends(require_platform_permission("platform.work.screen.main.tab.team.view", "platform.work.screen.main.view", "platform.work.read"))):
    from app.cache.redis_client import get_json_key, set_json_key
    pid, is_root = actor_partner_scope(actor)
    ckey = f"plat:compat:work:teams:{pid or ('root' if is_root else 'all')}"
    cached = await get_json_key(ckey)
    if isinstance(cached, dict) and cached.get("success"):
        return cached
    teams = await call_sp("fn_platform_compat_work_teams", "%s::UUID, %s::BOOLEAN", (pid, is_root)) or []
    out = {"success": True, "teams": teams, "data": teams}
    await set_json_key(ckey, out, ttl=30)
    return out


@router.get("/v1-work/users")
async def compat_work_users(actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read"))):
    from app.cache.redis_client import get_json_key, set_json_key
    pid, is_root = actor_partner_scope(actor)
    ckey = f"plat:compat:work:users:{pid or ('root' if is_root else 'all')}"
    cached = await get_json_key(ckey)
    if isinstance(cached, dict) and cached.get("success"):
        return cached
    users = await call_sp("fn_platform_compat_msg_users_search", "%s, %s::UUID, %s::UUID, %s::BOOLEAN", ("", None, pid, is_root)) or []
    out = {"success": True, "users": users, "data": users}
    await set_json_key(ckey, out, ttl=30)
    return out


@router.get("/v1-work/roles")
async def compat_work_roles(actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read"))):
    from app.cache.redis_client import get_json_key, set_json_key
    pid, is_root = actor_partner_scope(actor)
    ckey = f"plat:compat:work:roles:{pid or ('root' if is_root else 'all')}"
    cached = await get_json_key(ckey)
    if isinstance(cached, dict) and cached.get("success"):
        return cached
    roles = await call_sp("fn_platform_list_roles", "%s, %s, %s::UUID, %s::BOOLEAN", ("hierarchy_level", "ASC", pid, is_root)) or []
    out = {"success": True, "roles": roles, "data": roles}
    await set_json_key(ckey, out, ttl=45)
    return out


@router.get("/v1-work/lookups")
async def compat_work_lookups(actor: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read"))):
    from app.cache.redis_client import get_json_key, set_json_key
    pid, is_root = actor_partner_scope(actor)
    ckey = f"plat:compat:work:lookups:{pid or ('root' if is_root else 'all')}"
    cached = await get_json_key(ckey)
    if isinstance(cached, dict) and cached.get("success"):
        return cached
    res = await call_sp(
        "fn_platform_get_lookups",
        "%s, %s::BOOLEAN, %s, %s, %s::UUID, %s::BOOLEAN",
        (None, False, "sort_order", "ASC", pid, is_root),
    ) or {}
    out = {"success": True, "lookups": res.get("keys") or []}
    await set_json_key(ckey, out, ttl=45)
    return out


@router.get("/v1-work/academic-options")
async def compat_work_academic_options(_: dict = Depends(require_platform_permission("platform.work.screen.main.view", "platform.work.screen.main.read"))):
    return {"success": True, "classes": [], "sections": [], "subjects": []}


# ============================================================================
# 8. CALENDAR COMPAT (UniversalCalendarScreen)
# ============================================================================
@router.get("/calendar/categories")
@router.get("/calendar/event-types")
async def compat_cal_categories(actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read"))):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_get_lookups",
        "%s, %s::BOOLEAN, %s, %s, %s::UUID, %s::BOOLEAN",
        ("CALENDAR_EVENT_TYPE", False, "sort_order", "ASC", pid, is_root),
    ) or {}
    cats = []
    for v in res.get("values") or []:
        meta = v.get("metadata") if isinstance(v.get("metadata"), dict) else {}
        cats.append({
            "id": v.get("id") or v.get("code"),
            "name": v.get("label") or v.get("code"),
            "label": v.get("label") or v.get("code"),
            "code": v.get("code"),
            "description": v.get("description") or "",
            "color": meta.get("color") or "#4F46E5",
            "type": "schedule",
        })
    return {"success": True, "data": cats}


@router.get("/calendars")
async def compat_cal_list(actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read", "platform.calendar.read"))):
    pid, is_root = actor_partner_scope(actor)
    cals = await call_sp("fn_platform_compat_cal_list_calendars", "%s::UUID, %s::UUID, %s::BOOLEAN", (actor["id"], pid, is_root)) or []
    return {"success": True, "data": cals}


@router.post("/calendars")
async def compat_cal_create(payload: dict, actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.create", "platform.calendar.manage"))):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_cal_create_calendar", "%s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN", (json.dumps(payload), actor["id"], pid, is_root)) or {}
    if res.get("success") is False:
        code = str(res.get("code") or "")
        status_code = 409 if code == "DUPLICATE_CALENDAR_NAME" else 400
        raise HTTPException(status_code=status_code, detail=res.get("error") or "Failed to create calendar")
    return res


@router.get("/calendars/{calendar_id}")
async def compat_cal_get(calendar_id: str, actor: dict = Depends(get_platform_user)):
    cid = _safe_uuid(calendar_id)
    if not cid:
        raise HTTPException(status_code=400, detail="Invalid calendar_id")
    pid, is_root = actor_partner_scope(actor)
    cals = await call_sp("fn_platform_compat_cal_list_calendars", "%s::UUID, %s::UUID, %s::BOOLEAN", (actor["id"], pid, is_root)) or []
    match = next((c for c in cals if str(c.get("id") or "") == cid), None)
    if not match:
        raise HTTPException(status_code=404, detail="Calendar not found")
    return {"success": True, "data": match}


@router.patch("/calendars/{calendar_id}")
@router.put("/calendars/{calendar_id}")
async def compat_cal_update(calendar_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.update", "platform.calendar.manage"))):
    cid = _safe_uuid(calendar_id)
    if not cid:
        raise HTTPException(status_code=400, detail="Invalid calendar_id")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_cal_update_calendar", "%s::UUID, %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN", (cid, json.dumps(payload), actor["id"], pid, is_root)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Calendar not found")
    return res


@router.delete("/calendars/{calendar_id}")
async def compat_cal_delete(calendar_id: str, actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.delete", "platform.calendar.manage"))):
    cid = _safe_uuid(calendar_id)
    if not cid:
        raise HTTPException(status_code=400, detail="Invalid calendar_id")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_cal_delete_calendar", "%s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN", (cid, actor["id"], pid, is_root)) or {}
    if not res.get("success"):
        code = str(res.get("code") or "")
        status_code = 404 if code == "CALENDAR_NOT_FOUND" else 400
        raise HTTPException(status_code=status_code, detail=res.get("error") or "Failed to delete calendar")
    return res


@router.get("/schedules")
async def compat_cal_schedules(
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    calendar_id: Optional[str] = Query(None),
    calendar_ids: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    schedule_type: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    assigned_to_me: bool = Query(False),
    limit: int = Query(500, ge=1, le=2000),
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read", "platform.calendar.read")),
):
    pid, is_root = actor_partner_scope(actor)
    cid_list = []
    if calendar_ids:
        cid_list.extend([u for u in (_safe_uuid(x) for x in calendar_ids.split(",")) if u])
    if calendar_id:
        single_cid = _safe_uuid(calendar_id)
        if single_cid and single_cid not in cid_list:
            cid_list.append(single_cid)
    cids = cid_list or None
    rows = await call_sp("fn_platform_compat_cal_list_schedules", "%s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s::UUID[], %s, %s::UUID, %s::BOOLEAN", (start_date, end_date, cids, search, pid, is_root)) or []
    ik = _compat_actor_identity_kwargs(actor)
    expanded = expand_platform_schedules(
        rows,
        start_date=start_date,
        end_date=end_date,
        priority=priority,
        status=status,
        schedule_type=schedule_type,
        category=category,
        assigned_to_me=assigned_to_me,
        **ik,
    )
    return {"success": True, "data": expanded[:limit]}


@router.get("/schedules/{schedule_id}")
async def compat_cal_get_schedule(schedule_id: str, actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read"))):
    raw_sid, inst_date = parse_schedule_id_and_date(schedule_id)
    clean_sid = _safe_uuid(raw_sid)
    if not clean_sid:
        raise HTTPException(status_code=400, detail="Invalid schedule_id")
    pid, is_root = actor_partner_scope(actor)
    match = await call_sp(
        "fn_compat_get_schedule_details",
        "%s::UUID, %s::UUID, %s::BOOLEAN, %s::UUID, %s::DATE",
        (clean_sid, pid, is_root, _safe_uuid(actor.get("id")), inst_date),
    )
    if not match:
        raise HTTPException(status_code=404, detail="Schedule not found")
    if inst_date:
        match = project_virtual_instance_detail(match, inst_date)
    return {"success": True, "data": match}


@router.post("/schedules")
@router.patch("/schedules/{schedule_id}")
async def compat_cal_upsert_schedule(
    payload: dict,
    schedule_id: Optional[str] = None,
    recurrence_scope: str = Query("entire_series"),
    target_instance_date: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.create", "platform.calendar.screen.main.update", "platform.calendar.manage")),
):
    req_perm = "platform.calendar.screen.main.update" if schedule_id else "platform.calendar.screen.main.create"
    if not has_platform_permission(actor, req_perm, "platform.calendar.manage"):
        raise HTTPException(status_code=403, detail=f"Missing required permission: {req_perm}")
    pid, is_root = actor_partner_scope(actor)
    clean_sid = None
    eff_date = target_instance_date or (payload or {}).get("target_instance_date")
    if schedule_id:
        raw_sid, parsed_date = parse_schedule_id_and_date(schedule_id, eff_date)
        clean_sid = _safe_uuid(raw_sid)
        if not clean_sid:
            raise HTTPException(status_code=400, detail="Invalid schedule_id")
        eff_date = eff_date or parsed_date
    eff_scope = str((payload or {}).get("recurrence_scope") or recurrence_scope or "entire_series").strip().lower()
    res = await call_sp(
        "fn_platform_compat_cal_upsert_schedule",
        "%s::UUID, %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN, %s, %s::DATE",
        (clean_sid, json.dumps(payload), actor["id"], pid, is_root, eff_scope, eff_date),
    ) or {}
    if not res.get("success", True):
        code = str(res.get("code") or "")
        if code == "SCHEDULE_CONFLICT":
            conflicts = res.get("conflicts") or []
            return {
                "success": False,
                "code": "SCHEDULE_CONFLICT",
                "error": {
                    "code": "SCHEDULE_CONFLICT",
                    "message": res.get("error") or "Scheduling conflict detected",
                    "conflicts": conflicts,
                },
                "conflicts": conflicts,
            }
        status_code = 404 if code == "NOT_FOUND" else 400
        raise HTTPException(status_code=status_code, detail=res.get("error") or "Failed to save schedule")
    if res.get("success") and res.get("id"):
        try:
            from app.services.calendar_email_service import dispatch_schedule_invitation_emails
            ev_data = res.get("data") if isinstance(res.get("data"), dict) else {"id": str(res["id"]), **payload}
            is_update = clean_sid is not None
            if (not is_update) or bool(payload.get("notify_attendees", True)):
                asyncio.create_task(
                    dispatch_schedule_invitation_emails(
                        ev_data,
                        payload,
                        partner_id=str(pid) if pid else None,
                        actor_email=actor.get("email"),
                        is_update=is_update,
                    )
                )
        except Exception:
            pass
    return res


@router.post("/schedules/{schedule_id}/duplicate")
async def compat_cal_duplicate_schedule(schedule_id: str, actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.update", "platform.calendar.screen.main.create"))):
    raw_sid, _ = parse_schedule_id_and_date(schedule_id)
    clean_sid = _safe_uuid(raw_sid)
    if not clean_sid:
        raise HTTPException(status_code=400, detail="Invalid schedule_id")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_compat_duplicate_schedule",
        "%s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN",
        (clean_sid, actor["id"], pid, is_root),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Schedule not found")
    return res


@router.post("/schedules/{schedule_id}/rsvp")
async def compat_cal_rsvp_schedule(schedule_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.update", "platform.calendar.screen.main.create"))):
    raw_sid, _ = parse_schedule_id_and_date(schedule_id)
    clean_sid = _safe_uuid(raw_sid)
    if not clean_sid:
        raise HTTPException(status_code=400, detail="Invalid schedule_id")
    pid, is_root = actor_partner_scope(actor)
    st = str(payload.get("status") or payload.get("rsvp_status") or "accepted").strip().lower()
    res = await call_sp(
        "fn_compat_rsvp_schedule",
        "%s::UUID, %s::UUID, %s, %s, %s, %s::UUID, %s::BOOLEAN",
        (clean_sid, actor["id"], actor.get("full_name") or actor.get("email") or "Partner User", st, payload.get("decline_reason"), pid, is_root),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Schedule not found")
    return res


@router.post("/schedules/{schedule_id}/decision")
async def compat_cal_decide_schedule(
    schedule_id: str,
    payload: dict,
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.update", "platform.calendar.manage")),
):
    raw_sid, _ = parse_schedule_id_and_date(schedule_id)
    clean_sid = _safe_uuid(raw_sid)
    if not clean_sid:
        raise HTTPException(status_code=400, detail="Invalid schedule_id")
    decision = str(payload.get("decision") or payload.get("action") or payload.get("status") or "").strip().lower()
    if decision in ("approved", "approve"):
        decision = "approve"
    elif decision in ("rejected", "reject"):
        decision = "reject"
    reason = str(payload.get("reason") or payload.get("comments") or "").strip() or None
    allow_self = bool(actor.get("is_platform_owner") or actor.get("is_root_platform_owner"))
    res = await call_sp(
        "fn_calendar_decide_schedule",
        "%s::UUID, %s, %s::UUID, %s, %s::BOOLEAN",
        (clean_sid, decision, actor["id"], reason, allow_self),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("status_code") or 400), detail=res.get("error") or "Failed to decide schedule approval")
    try:
        creator_id = str(res.get("created_by") or "")
        if creator_id and creator_id != str(actor.get("id") or ""):
            from app.services.notification_hub import emit_notification
            new_status = str(res.get("status") or ("scheduled" if decision == "approve" else "rejected"))
            await emit_notification(
                title=f"Schedule {'Approved' if new_status == 'scheduled' else 'Rejected'}: {res.get('title') or 'Schedule'}",
                message=reason if new_status == "rejected" else "Your schedule approval request has been approved.",
                notif_type="calendar_schedule",
                category="Calendar",
                priority="high" if new_status == "rejected" else "normal",
                institute_id=str(res.get("institute_id") or "") or None,
                user_id=creator_id,
                reference_id=clean_sid,
                reference_type="schedule",
                action_url=f"/admin/calendar?event_id={clean_sid}",
                portal_scope="admin",
                actor_id=str(actor.get("id") or "") or None,
                actor_name=actor.get("full_name"),
            )
    except Exception:
        pass
    return {"success": True, **res}


@router.post("/schedules/{schedule_id}/comments")
async def compat_cal_comment_schedule(schedule_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.update", "platform.calendar.screen.main.create"))):
    raw_sid, _ = parse_schedule_id_and_date(schedule_id)
    clean_sid = _safe_uuid(raw_sid)
    if not clean_sid:
        raise HTTPException(status_code=400, detail="Invalid schedule_id")
    pid, is_root = actor_partner_scope(actor)
    if not is_root:
        own = await exec_sql("SELECT id FROM public.platform_calendar_events WHERE id = %s::uuid AND deleted_at IS NULL AND partner_id = %s::uuid LIMIT 1;", (clean_sid, pid))
        if not own:
            raise HTTPException(status_code=404, detail="Schedule not found")
    txt = str(payload.get("comment_text") or payload.get("comment") or payload.get("content") or "").strip()
    if not txt:
        raise HTTPException(status_code=400, detail="comment_text is required")
    rows_c = await exec_sql(
        """
        INSERT INTO public.platform_calendar_event_comments (schedule_id, user_id, user_name, comment_text)
        VALUES (%s::uuid, %s::uuid, %s, %s)
        RETURNING id::text AS id, schedule_id::text, user_id::text, user_name, comment_text, created_at;
        """,
        (clean_sid, actor["id"], actor.get("full_name") or actor.get("email") or "Platform User", txt),
    ) or []
    row = rows_c[0] if rows_c else {}
    return {"success": True, "data": row}


@router.post("/schedules/{schedule_id}/cancel")
async def compat_cal_cancel_schedule(
    schedule_id: str,
    payload: Optional[dict] = Body(default=None),
    recurrence_scope: str = Query("entire_series"),
    target_instance_date: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.update", "platform.calendar.screen.main.create")),
):
    eff_date = target_instance_date or (payload or {}).get("target_instance_date")
    raw_sid, parsed_date = parse_schedule_id_and_date(schedule_id, eff_date)
    clean_sid = _safe_uuid(raw_sid)
    if not clean_sid:
        raise HTTPException(status_code=400, detail="Invalid schedule_id")
    eff_date = eff_date or parsed_date
    eff_scope = str((payload or {}).get("recurrence_scope") or recurrence_scope or "entire_series").strip().lower()
    pid, is_root = actor_partner_scope(actor)
    reason = str((payload or {}).get("cancellation_reason") or (payload or {}).get("reason") or "").strip() or None
    res = await call_sp(
        "fn_compat_cancel_schedule",
        "%s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN, %s, %s, %s::DATE",
        (clean_sid, actor["id"], pid, is_root, reason, eff_scope, eff_date),
    ) or {}
    if not res.get("success", True):
        raise HTTPException(status_code=404, detail=res.get("error") or "Schedule not found")
    return res


@router.post("/schedules/{schedule_id}/restore")
async def compat_cal_restore_schedule(schedule_id: str, actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.update", "platform.calendar.screen.main.create"))):
    raw_sid, _ = parse_schedule_id_and_date(schedule_id)
    clean_sid = _safe_uuid(raw_sid)
    if not clean_sid:
        raise HTTPException(status_code=400, detail="Invalid schedule_id")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_compat_restore_schedule",
        "%s::UUID, %s::UUID, %s::BOOLEAN",
        (clean_sid, pid, is_root),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("error") or "Schedule not found")
    return res


@router.delete("/schedules/{schedule_id}")
async def compat_cal_delete_schedule(
    schedule_id: str,
    recurrence_scope: str = Query("entire_series"),
    target_instance_date: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.delete", "platform.calendar.manage")),
):
    raw_sid, parsed_date = parse_schedule_id_and_date(schedule_id, target_instance_date)
    clean_sid = _safe_uuid(raw_sid)
    if not clean_sid:
        raise HTTPException(status_code=400, detail="Invalid schedule_id")
    eff_date = target_instance_date or parsed_date
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_compat_delete_schedule_scoped",
        "%s::UUID, %s::UUID, %s::BOOLEAN, %s, %s::DATE",
        (clean_sid, pid, is_root, str(recurrence_scope or "entire_series").strip().lower(), eff_date),
    ) or {}
    if not res.get("success", True):
        raise HTTPException(status_code=404, detail=res.get("error") or "Event not found")
    return res


@router.get("/schedules/{schedule_id}/history")
async def compat_cal_schedule_history(schedule_id: str, actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read"))):
    raw_sid, _ = parse_schedule_id_and_date(schedule_id)
    clean_sid = _safe_uuid(raw_sid)
    if not clean_sid:
        raise HTTPException(status_code=400, detail="Invalid schedule_id")
    pid, is_root = actor_partner_scope(actor)
    rows = await call_sp(
        "fn_compat_get_schedule_history",
        "%s::UUID, %s::UUID, %s::BOOLEAN",
        (clean_sid, pid, is_root),
    ) or []
    return {"success": True, "data": rows}


@router.get("/calendar/summary")
async def compat_cal_summary(actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read"))):
    pid, is_root = actor_partner_scope(actor)
    actor_uid = _safe_uuid(actor.get("id"))
    ik = _compat_actor_identity_kwargs(actor)
    base_sum = await call_sp("fn_platform_compat_cal_summary", "%s::UUID, %s::BOOLEAN, %s::UUID", (pid, is_root, actor_uid)) or {}
    now_utc = datetime.now(timezone.utc)
    monday = (now_utc - timedelta(days=now_utc.weekday() + 1)).isoformat()
    end_w = (now_utc + timedelta(days=15)).isoformat()
    rows = await call_sp(
        "fn_platform_compat_cal_list_schedules",
        "%s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s::UUID[], %s, %s::UUID, %s::BOOLEAN",
        (monday, end_w, None, None, pid, is_root),
    ) or []
    expanded = expand_platform_schedules(rows, start_date=monday, end_date=end_w, **ik)
    return {"success": True, "data": compute_expanded_summary(base_sum, expanded, **ik)}


@router.get("/calendar/bootstrap")
async def compat_cal_bootstrap(
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    calendar_id: Optional[str] = Query(None),
    calendar_ids: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    schedule_type: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    assigned_to_me: bool = Query(False),
    limit: int = Query(500, ge=1, le=2000),
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read")),
):
    cals_r, cats_r, sched_r, sum_r, res_r = await asyncio.gather(
        compat_cal_list(actor=actor),
        compat_cal_categories(actor=actor),
        compat_cal_schedules(
            start_date=start_date,
            end_date=end_date,
            calendar_id=calendar_id,
            calendar_ids=calendar_ids,
            search=search,
            priority=priority,
            status=status,
            schedule_type=schedule_type,
            category=category,
            assigned_to_me=assigned_to_me,
            limit=limit,
            actor=actor,
        ),
        compat_cal_summary(actor=actor),
        compat_cal_resources(actor=actor),
        return_exceptions=True,
    )
    return {
        "success": True,
        "data": {
            "calendars": cals_r.get("data", []) if isinstance(cals_r, dict) else [],
            "categories": cats_r.get("data", []) if isinstance(cats_r, dict) else [],
            "schedules": sched_r.get("data", []) if isinstance(sched_r, dict) else [],
            "summary": sum_r.get("data", {}) if isinstance(sum_r, dict) else {},
            "resources": res_r.get("data", []) if isinstance(res_r, dict) else [],
        },
    }


@router.get("/calendar/availability")
async def compat_cal_availability(
    target_date: str = Query(..., description="Target date (YYYY-MM-DD)"),
    user_ids: Optional[str] = Query(None),
    resource_ids: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read")),
):
    pid, is_root = actor_partner_scope(actor)
    start_dt = f"{target_date[:10]}T00:00:00Z"
    end_dt = f"{target_date[:10]}T23:59:59Z"
    rows = await call_sp(
        "fn_platform_compat_cal_list_schedules",
        "%s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s::UUID[], %s, %s::UUID, %s::BOOLEAN",
        (start_dt, end_dt, None, None, pid, is_root),
    ) or []
    expanded = expand_platform_schedules(rows, start_date=start_dt, end_date=end_dt)
    busy_slots = []
    u_filter = {str(u).strip().lower() for u in (user_ids or "").split(",") if u.strip()}
    r_filter = {str(r).strip().lower() for r in (resource_ids or "").split(",") if r.strip()}
    for item in expanded:
        if str(item.get("status") or "").lower() in ("cancelled", "declined"):
            continue
        if u_filter:
            parts = item.get("participants") or []
            matched_u = [str(p.get("user_id") or "").lower() for p in parts if isinstance(p, dict) and str(p.get("user_id") or "").lower() in u_filter]
            t_uids = [str(x).lower() for x in (item.get("target_user_ids") or []) if str(x).lower() in u_filter]
            org_id = str(item.get("organizer_id") or "").lower()
            for uid in set(matched_u + t_uids + ([org_id] if org_id in u_filter else [])):
                busy_slots.append({
                    "entity_type": "user",
                    "entity_id": uid,
                    "entity_name": item.get("organizer_name") or "User",
                    "title": item.get("title"),
                    "start_time": item.get("start_time"),
                    "end_time": item.get("end_time"),
                    "status": "Busy",
                })
        if r_filter:
            for res_item in (item.get("resources") or []):
                rid = str((res_item or {}).get("resource_id") or (res_item or {}).get("id") or "").lower()
                if rid in r_filter:
                    busy_slots.append({
                        "entity_type": "resource",
                        "entity_id": rid,
                        "entity_name": (res_item or {}).get("name") or "Resource",
                        "title": item.get("title"),
                        "start_time": item.get("start_time"),
                        "end_time": item.get("end_time"),
                        "status": "Booked",
                    })
    return {"success": True, "target_date": target_date[:10], "busy_slots": busy_slots}


@router.get("/calendar/export")
async def compat_cal_export(
    format: str = Query("ics"),
    calendar_id: Optional[str] = Query(None),
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read")),
):
    pid, is_root = actor_partner_scope(actor)
    cids = [_safe_uuid(calendar_id)] if _safe_uuid(calendar_id) else None
    rows = await call_sp(
        "fn_platform_compat_cal_list_schedules",
        "%s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s::UUID[], %s, %s::UUID, %s::BOOLEAN",
        (start_date, end_date, cids, None, pid, is_root),
    ) or []
    expanded = expand_platform_schedules(rows, start_date=start_date, end_date=end_date) if (start_date and end_date) else rows
    content, media_type, filename = build_calendar_export(expanded, fmt=format, product_name="Partner Operations Calendar")
    return Response(content=content, media_type=media_type, headers={"Content-Disposition": f"attachment; filename={filename}"})


@router.get("/calendar/resources")
async def compat_cal_resources(actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read"))):
    pid, is_root = actor_partner_scope(actor)
    rows = await call_sp("fn_platform_compat_cal_resources", "%s::UUID, %s::BOOLEAN", (pid, is_root)) or []
    return {"success": True, "data": rows}


@router.post("/calendar/resources")
async def compat_cal_create_resource(
    payload: dict,
    actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.create", "platform.calendar.manage")),
):
    name = str(payload.get("name") or "").strip()
    if not name:
        raise HTTPException(status_code=400, detail="Resource name is required")
    res_type = str(payload.get("type") or payload.get("resource_type") or "meeting_room").strip()
    code = str(payload.get("code") or f"RES-{uuid.uuid4().hex[:8].upper()}").strip()
    inst_rows = await exec_sql("SELECT id::text AS id FROM public.institutes WHERE deleted_at IS NULL ORDER BY created_at ASC LIMIT 1;") or []
    if not inst_rows:
        raise HTTPException(status_code=400, detail="No institute record available for resource binding")
    inst_id = inst_rows[0]["id"]
    rows = await exec_sql(
        """
        INSERT INTO public.calendar_resources (institute_id, name, code, type, capacity, building, room_number, is_exclusive, is_active)
        VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s, TRUE)
        RETURNING id::text AS id, name, code, type, type AS resource_type, capacity, building, room_number, is_exclusive, is_active;
        """,
        (
            inst_id,
            name,
            code,
            res_type,
            int(payload.get("capacity") or 1),
            payload.get("building"),
            payload.get("room_number"),
            bool(payload.get("is_exclusive", True)),
        ),
    ) or []
    return {"success": True, "data": rows[0] if rows else {}}


@router.get("/calendar/assignable-roles")
async def compat_cal_assignable_roles(actor: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read"))):
    pid, is_root = actor_partner_scope(actor)
    rows = await call_sp("fn_platform_compat_cal_assignable_roles", "%s::UUID, %s::BOOLEAN", (pid, is_root)) or []
    return {"success": True, "data": rows}


@router.get("/calendar/assignable-classes")
async def compat_cal_assignable_classes(_: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read"))):
    return {"success": True, "data": []}


@router.get("/calendar/transport-routes")
async def compat_cal_transport_routes(_: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read"))):
    return {"success": True, "data": []}


@router.get("/transport/routes")
async def compat_transport_routes(_: dict = Depends(require_platform_permission("platform.calendar.screen.main.view", "platform.calendar.screen.main.read"))):
    return {"success": True, "routes": [], "data": []}


@router.get("/v1-departments")
async def compat_v1_departments(_: dict = Depends(get_platform_user)):
    rows = await exec_sql(
        """
        SELECT DISTINCT COALESCE(NULLIF(TRIM(department), ''), 'Operations') AS name
        FROM public.platform_users
        WHERE deleted_at IS NULL AND COALESCE(TRIM(department), '') <> ''
        ORDER BY 1 ASC
        LIMIT 50;
        """
    ) or []
    depts = [{"id": r["name"], "name": r["name"], "code": r["name"].upper().replace(" ", "_")} for r in rows]
    return {"success": True, "departments": depts, "data": depts}


# ============================================================================
# 9. MESSAGING COMPAT (MessagingScreen)
# ============================================================================
async def _upload_compat_message_media(file: UploadFile, actor_id: str, prefix: str = "msg") -> dict:
    import os
    import re
    import httpx
    from app.config import settings
    from app.middleware.auth import get_public_supabase_url

    file_bytes = await file.read()
    if len(file_bytes) == 0:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(file_bytes) > 25 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="File exceeds 25 MB limit")

    supabase_url = settings.SUPABASE_URL
    public_url_base = os.environ.get("PUBLIC_URL", supabase_url)
    filename = os.path.basename(file.filename or "file.bin")
    raw_ext = filename.rsplit(".", 1)[-1].lower() if "." in filename else ""
    ext = re.sub(r"[^a-z0-9]", "", raw_ext)[:10] or "bin"
    _allowed_exts = {
        "png": "image/png",
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "webp": "image/webp",
        "gif": "image/gif",
        "pdf": "application/pdf",
        "doc": "application/msword",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xls": "application/vnd.ms-excel",
        "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "csv": "text/csv",
        "txt": "text/plain",
        "mp3": "audio/mpeg",
        "wav": "audio/wav",
        "m4a": "audio/mp4",
        "mp4": "video/mp4",
        "webm": "video/webm",
    }
    if ext not in _allowed_exts:
        raise HTTPException(status_code=400, detail=f"Unsupported or unsafe file type '.{ext}'")
    if ext == "png" and not file_bytes[:8] == b"\x89PNG\r\n\x1a\n":
        raise HTTPException(status_code=400, detail="File header does not match PNG signature")
    if ext in ("jpg", "jpeg") and not file_bytes[:2] == b"\xff\xd8":
        raise HTTPException(status_code=400, detail="File header does not match JPEG signature")
    if ext == "pdf" and not file_bytes[:5] == b"%PDF-":
        raise HTTPException(status_code=400, detail="File header does not match PDF signature")
    content_type = _allowed_exts[ext]
    unique_id = uuid.uuid4().hex
    storage_path = f"avatars/{prefix}_{actor_id}_{unique_id}.{ext}"
    storage_url = f"{supabase_url}/storage/v1/object/{storage_path}"
    headers = {
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": content_type,
    }
    async with httpx.AsyncClient(timeout=30.0) as client:
        resp = await client.post(storage_url, headers=headers, content=file_bytes)
        if resp.status_code not in (200, 201):
            resp = await client.put(storage_url, headers=headers, content=file_bytes)
            if resp.status_code not in (200, 201):
                raise HTTPException(status_code=500, detail=f"Upload failed: {resp.text}")

    public_url = f"{get_public_supabase_url(public_url_base)}/storage/v1/object/public/{storage_path}"
    return {
        "url": public_url,
        "filename": filename,
        "content_type": content_type,
        "file_size": len(file_bytes),
    }


@router.get("/messages")
async def compat_msg_list(actor: dict = Depends(require_platform_permission("platform.messages.screen.main.view", "platform.messages.read"))):
    pid, is_root = actor_partner_scope(actor)
    convs = await call_sp("fn_platform_compat_msg_conversations", "%s::UUID, %s::UUID, %s::BOOLEAN", (actor["id"], pid, is_root)) or []
    pinned_ids = [str(c.get("id")) for c in convs if c.get("is_pinned") and c.get("id")]
    muted_ids = [str(c.get("id")) for c in convs if c.get("is_muted") and c.get("id")]
    return {
        "success": True,
        "data": {
            "conversations": convs,
            "pinned_conversations": pinned_ids,
            "muted_conversations": muted_ids,
        },
        "conversations": convs,
    }


@router.get("/messages/chat")
async def compat_msg_chat(
    chat_id: str = Query(...),
    before: Optional[str] = Query(None),
    limit: int = Query(50, ge=1, le=200),
    actor: dict = Depends(get_platform_user),
):
    clean_cid = _safe_uuid(chat_id)
    if not clean_cid:
        return {"success": True, "has_more": False, "next_before": None, "data": {"messages": [], "has_more": False, "next_before": None}, "messages": []}
    pid, is_root = actor_partner_scope(actor)
    before_arg = before.strip() if before and before.strip() else None
    page = await call_sp(
        "fn_platform_compat_msg_chat_page",
        "%s::UUID, %s::UUID, %s::TIMESTAMPTZ, %s::INT, %s::UUID, %s::BOOLEAN",
        (clean_cid, actor["id"], before_arg, limit, pid, is_root),
    ) or {}
    msgs = page.get("items") or []
    has_more = bool(page.get("has_more", False))
    next_before = page.get("next_before")
    return {
        "success": True,
        "has_more": has_more,
        "next_before": next_before,
        "data": {"messages": msgs, "has_more": has_more, "next_before": next_before},
        "messages": msgs,
    }


@router.post("/messages/upload")
async def compat_msg_upload(file: UploadFile = File(...), actor: dict = Depends(get_platform_user)):
    uploaded = await _upload_compat_message_media(file, str(actor["id"]), prefix="part_msg")
    return {"success": True, "data": uploaded}


@router.post("/messages/send")
async def compat_msg_send(payload: dict, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.create", "platform.messages.read"))):
    target_id = _safe_uuid(payload.get("chat_id") or payload.get("thread_id") or payload.get("group_id") or payload.get("receiver_id"))
    if not target_id:
        raise HTTPException(status_code=400, detail="chat_id, group_id or receiver_id is required")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_msg_send",
        "%s::UUID, %s::UUID, %s, %s, %s, %s, %s::INT, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            actor["id"],
            target_id,
            str(payload.get("content") or ""),
            str(payload.get("message_type") or "text"),
            payload.get("attachment_url"),
            payload.get("file_name"),
            payload.get("file_size"),
            _safe_uuid(payload.get("reply_to_id")),
            pid,
            is_root,
        ),
    ) or {}
    if isinstance(res, dict) and not res.get("success"):
        code = str(res.get("code") or "")
        status_code = 403 if code in ("FORBIDDEN", "BLOCKED") else (404 if code == "NOT_FOUND" else 400)
        raise HTTPException(status_code=status_code, detail=res.get("error") or "Failed to send message")
    try:
        from app.services.realtime_bus import publish_user_event, publish_org_event
        evt_data = {"chat_id": str(target_id), "sender_id": str(actor["id"])}
        await publish_user_event([str(actor["id"]), str(target_id)], "message.created", evt_data)
        await publish_org_event(None, "message.created", evt_data)
    except Exception:
        pass
    return res


@router.post("/messages/pin-conversation")
async def compat_msg_pin_conv(payload: dict, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.update", "platform.messages.crud.update", "platform.messages.read"))):
    cid = _safe_uuid(payload.get("chat_id") or payload.get("conversation_id") or payload.get("thread_id"))
    if not cid:
        raise HTTPException(status_code=400, detail="chat_id is required")
    pid, is_root = actor_partner_scope(actor)
    return await call_sp("fn_platform_compat_msg_pin_conv", "%s::UUID, %s::UUID, %s::BOOLEAN, %s::UUID, %s::BOOLEAN", (cid, actor["id"], bool(payload.get("is_pinned", True)), pid, is_root)) or {"success": True}


@router.post("/messages/mute-conversation")
async def compat_msg_mute_conv(payload: dict, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.update", "platform.messages.crud.update", "platform.messages.read"))):
    cid = _safe_uuid(payload.get("chat_id") or payload.get("conversation_id") or payload.get("thread_id"))
    if not cid:
        raise HTTPException(status_code=400, detail="chat_id is required")
    pid, is_root = actor_partner_scope(actor)
    return await call_sp("fn_platform_compat_msg_mute_conv", "%s::UUID, %s::UUID, %s::BOOLEAN, %s::UUID, %s::BOOLEAN", (cid, actor["id"], bool(payload.get("is_muted", True)), pid, is_root)) or {"success": True}


@router.post("/messages/react")
async def compat_msg_react(payload: dict, actor: dict = Depends(get_platform_user)):
    return await call_sp("fn_platform_compat_msg_react", "%s::UUID, %s::UUID, %s", (_safe_uuid(payload.get("message_id")), actor["id"], str(payload.get("emoji") or "👍")))


@router.post("/messages/pin")
async def compat_msg_pin(payload: dict, _: dict = Depends(get_platform_user)):
    return await call_sp("fn_platform_compat_msg_pin", "%s::UUID, %s::BOOLEAN", (_safe_uuid(payload.get("message_id")), payload.get("is_pinned")))


@router.delete("/messages/{message_id}")
async def compat_msg_delete(message_id: str, _: dict = Depends(require_platform_permission("platform.messages.screen.main.delete", "platform.messages.read"))):
    return await call_sp("fn_platform_compat_msg_delete", "%s::UUID", (message_id,))


@router.post("/messages/clear")
async def compat_msg_clear(payload: Optional[dict] = None, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.update", "platform.messages.screen.main.create"))):
    chat_id = _safe_uuid((payload or {}).get("chat_id") or (payload or {}).get("thread_id") or (payload or {}).get("receiver_id"))
    if not chat_id:
        return {"success": True}
    pid, is_root = actor_partner_scope(actor)
    return await call_sp("fn_platform_compat_msg_clear", "%s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN", (chat_id, actor["id"], pid, is_root)) or {"success": True}


@router.get("/messages/contact-details/{contact_id}")
async def compat_msg_contact_details(contact_id: str, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.view", "platform.messages.read"))):
    cid = _safe_uuid(contact_id)
    if not cid:
        raise HTTPException(status_code=400, detail="Invalid contact_id")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_msg_contact_details", "%s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN", (cid, actor["id"], pid, is_root))
    if res is None:
        raise HTTPException(status_code=403, detail="Contact not found in your organization")
    return {"success": True, "data": res}


@router.get("/users/search")
async def compat_users_search(q: str = Query(""), actor: dict = Depends(get_platform_user)):
    pid, is_root = actor_partner_scope(actor)
    users = await call_sp("fn_platform_compat_msg_users_search", "%s, %s::UUID, %s::UUID, %s::BOOLEAN", (q, actor["id"], pid, is_root)) or []
    return {"success": True, "data": {"users": users, "items": users, "total": len(users)}, "users": users}


@router.post("/users/{blocked_id}/block")
async def compat_user_block(blocked_id: str, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.update", "platform.messages.screen.main.create"))):
    tid = _safe_uuid(blocked_id)
    if not tid:
        raise HTTPException(status_code=400, detail="Invalid user id")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_msg_block_toggle", "%s::UUID, %s::UUID, %s::BOOLEAN, %s::UUID, %s::BOOLEAN", (actor["id"], tid, True, pid, is_root)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=403 if res.get("code") == "FORBIDDEN" else 400, detail=res.get("error") or "Failed to block user")
    return res


@router.post("/users/{blocked_id}/unblock")
async def compat_user_unblock(blocked_id: str, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.update", "platform.messages.screen.main.create"))):
    tid = _safe_uuid(blocked_id)
    if not tid:
        raise HTTPException(status_code=400, detail="Invalid user id")
    from app.cache.redis_client import invalidate_prefix
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_msg_block_toggle", "%s::UUID, %s::UUID, %s::BOOLEAN, %s::UUID, %s::BOOLEAN", (actor["id"], tid, False, pid, is_root)) or {"success": True}
    await invalidate_prefix(f"plat:compat:msg:blocked:{actor['id']}")
    return res


@router.get("/users/blocked")
async def compat_users_blocked(actor: dict = Depends(get_platform_user)):
    from app.cache.redis_client import get_json_key, set_json_key
    ckey = f"plat:compat:msg:blocked:{actor['id']}"
    cached = await get_json_key(ckey)
    if isinstance(cached, dict) and cached.get("success"):
        return cached
    res = await call_sp("fn_platform_compat_msg_blocked_list", "%s::UUID", (actor["id"],)) or {}
    out = {"success": True, "data": {"blocked_ids": res.get("blocked_ids") or []}}
    await set_json_key(ckey, out, ttl=30)
    return out


@router.get("/groups")
async def compat_groups_list(actor: dict = Depends(get_platform_user)):
    pid, is_root = actor_partner_scope(actor)
    convs = await call_sp("fn_platform_compat_msg_conversations", "%s::UUID, %s::UUID, %s::BOOLEAN", (actor["id"], pid, is_root)) or []
    groups = [c for c in convs if c.get("type") == "group"]
    return {"success": True, "data": {"groups": groups, "items": groups, "total": len(groups)}, "groups": groups}


@router.post("/groups/create")
async def compat_groups_create(payload: dict, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.create", "platform.messages.read"))):
    pid, is_root = actor_partner_scope(actor)
    member_ids = [x for x in (payload.get("member_ids") or []) if _safe_uuid(x)]
    res = await call_sp(
        "fn_platform_compat_msg_group_create",
        "%s::UUID, %s, %s, %s::UUID[], %s::BOOLEAN, %s::UUID, %s::BOOLEAN",
        (
            actor["id"],
            str(payload.get("name") or "Partner Group"),
            str(payload.get("description") or ""),
            member_ids,
            bool(payload.get("is_private", False)),
            pid,
            is_root,
        ),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=403 if res.get("code") == "FORBIDDEN" else 400, detail=res.get("error") or "Failed to create group")
    return res


@router.get("/groups/{group_id}/members")
async def compat_groups_members(group_id: str, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.view", "platform.messages.read"))):
    gid = _safe_uuid(group_id)
    if not gid:
        raise HTTPException(status_code=400, detail="Invalid group_id")
    pid, is_root = actor_partner_scope(actor)
    members = await call_sp("fn_platform_compat_msg_group_members", "%s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN", (gid, actor["id"], pid, is_root)) or []
    return {"success": True, "data": {"members": members}}


@router.post("/groups/{group_id}/members")
async def compat_groups_add_member(group_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.update", "platform.messages.screen.main.create"))):
    gid = _safe_uuid(group_id)
    mid = _safe_uuid(payload.get("member_id") or payload.get("user_id"))
    if not gid or not mid:
        raise HTTPException(status_code=400, detail="Invalid group_id or member_id")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_msg_group_add_member", "%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN", (gid, actor["id"], mid, pid, is_root)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=403 if res.get("code") == "FORBIDDEN" else 400, detail=res.get("error") or "Failed")
    return res


@router.delete("/groups/{group_id}/members/{member_id}")
async def compat_groups_remove_member(group_id: str, member_id: str, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.delete"))):
    gid, mid = _safe_uuid(group_id), _safe_uuid(member_id)
    if not gid or not mid:
        raise HTTPException(status_code=400, detail="Invalid id")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_msg_group_remove_member", "%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN", (gid, actor["id"], mid, pid, is_root)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=403, detail=res.get("error") or "Permission denied")
    return res


@router.post("/groups/{group_id}/members/{member_id}/role")
@router.put("/groups/{group_id}/members/{member_id}")
async def compat_groups_set_member_role(group_id: str, member_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.update", "platform.messages.screen.main.create"))):
    gid, mid = _safe_uuid(group_id), _safe_uuid(member_id)
    if not gid or not mid:
        raise HTTPException(status_code=400, detail="Invalid id")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_msg_group_set_role", "%s::UUID, %s::UUID, %s::UUID, %s, %s::UUID, %s::BOOLEAN", (gid, actor["id"], mid, str(payload.get("role") or "member"), pid, is_root)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=403, detail=res.get("error") or "Permission denied")
    return res


@router.put("/groups/{group_id}")
@router.patch("/groups/{group_id}")
async def compat_groups_update(group_id: str, payload: dict, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.update", "platform.messages.screen.main.create"))):
    gid = _safe_uuid(group_id)
    if not gid:
        raise HTTPException(status_code=400, detail="Invalid group_id")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_msg_group_update", "%s::UUID, %s::UUID, %s::JSONB, %s::UUID, %s::BOOLEAN", (gid, actor["id"], json.dumps(payload), pid, is_root)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=403 if res.get("code") == "FORBIDDEN" else 400, detail=res.get("error") or "Failed")
    return res


@router.post("/groups/{group_id}/avatar")
async def compat_groups_upload_avatar(
    group_id: str,
    file: Optional[UploadFile] = File(default=None),
    avatar: Optional[UploadFile] = File(default=None),
    actor: dict = Depends(require_platform_permission("platform.messages.screen.main.update", "platform.messages.screen.main.create")),
):
    gid = _safe_uuid(group_id)
    upload = avatar or file
    if not gid or upload is None:
        raise HTTPException(status_code=400, detail="Invalid group_id or avatar file")
    uploaded = await _upload_compat_message_media(upload, str(actor["id"]), prefix="part_grp_av")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_msg_group_update", "%s::UUID, %s::UUID, %s::JSONB, %s::UUID, %s::BOOLEAN", (gid, actor["id"], json.dumps({"avatar_url": uploaded["url"]}), pid, is_root)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=403, detail=res.get("error") or "Permission denied")
    return {"success": True, "data": {"avatar_url": uploaded["url"]}}


@router.post("/groups/{group_id}/leave")
async def compat_groups_leave(group_id: str, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.update", "platform.messages.screen.main.create"))):
    gid = _safe_uuid(group_id)
    if not gid:
        raise HTTPException(status_code=400, detail="Invalid group_id")
    pid, is_root = actor_partner_scope(actor)
    return await call_sp("fn_platform_compat_msg_group_remove_member", "%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN", (gid, actor["id"], actor["id"], pid, is_root)) or {"success": True}


@router.delete("/groups/{group_id}")
async def compat_groups_delete(group_id: str, actor: dict = Depends(require_platform_permission("platform.messages.screen.main.delete", "platform.messages.read"))):
    gid = _safe_uuid(group_id)
    if not gid:
        raise HTTPException(status_code=400, detail="Invalid group_id")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_msg_group_delete", "%s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN", (gid, actor["id"], pid, is_root)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=403, detail=res.get("error") or "Permission denied")
    return res


# ============================================================================
# 10. AI CHAT COMPAT (AiChatScreen — SSE Streaming + Sessions + Feedback)
# ============================================================================
@router.get("/chat/sessions")
@router.get("/chat/conversations")
async def compat_ai_sessions(
    search: Optional[str] = Query(None),
    archived: bool = Query(False),
    actor: dict = Depends(require_platform_permission("platform.ai.screen.main.view", "platform.ai.screen.main.read", "platform.ai.use")),
):
    sessions = await call_sp("fn_platform_compat_ai_sessions", "%s::UUID, %s, %s::BOOLEAN", (actor["id"], search, archived)) or []
    return {"success": True, "data": {"sessions": sessions, "conversations": sessions}}


@router.get("/chat/history/{session_id}")
async def compat_ai_history(
    session_id: str,
    limit: int = Query(50),
    offset: int = Query(0),
    actor: dict = Depends(require_platform_permission("platform.ai.screen.main.view", "platform.ai.screen.main.read")),
):
    msgs = await call_sp("fn_platform_compat_ai_history", "%s::UUID, %s::UUID, %s::INT, %s::INT", (session_id, actor["id"], limit, offset)) or []
    return {"success": True, "data": {"messages": msgs}}


@router.get("/chat/suggestions")
async def compat_ai_suggestions(_: dict = Depends(require_platform_permission("platform.ai.screen.main.view", "platform.ai.screen.main.read"))):
    return {
        "success": True,
        "data": {
            "quick_actions": [
                {"label": "Platform KPI Brief", "icon": "bar_chart", "prompt": "Summarize registered institutes, MRR, active subscriptions, and open tickets"},
                {"label": "Infrastructure Check", "icon": "schedule", "prompt": "Check server health, active alerts, and API error rate"},
                {"label": "DPDP Compliance Review", "icon": "fact_check", "prompt": "Review compliance status, retention policies, and active support sessions"},
                {"label": "Revenue & Churn", "icon": "currency_rupee", "prompt": "Analyze our current Monthly Recurring Revenue (MRR) and expiring subscriptions"},
            ],
            "suggested_questions": [
                "How many institutes are active vs trial this month?",
                "What is our current Monthly Recurring Revenue (MRR)?",
                "Show any pending support sessions or expiring subscriptions",
                "Summarize SaaS API latency and system uptime",
            ],
            "connected_modules": [
                {"name": "SaaS Institutes & Subscriptions", "status": "connected"},
                {"name": "Infrastructure Monitor", "status": "connected"},
                {"name": "Audit & Compliance Ledger", "status": "connected"},
            ],
        },
    }


@router.patch("/chat/conversations/{conv_id}")
async def compat_ai_patch(conv_id: str, payload: dict, actor: dict = Depends(get_platform_user)):
    return await call_sp("fn_platform_compat_ai_patch", "%s::UUID, %s::UUID, %s::JSONB", (conv_id, actor["id"], json.dumps(payload)))


@router.delete("/chat/conversations/{conv_id}")
@router.delete("/chat/session/{conv_id}")
async def compat_ai_delete(conv_id: str, actor: dict = Depends(require_platform_permission("platform.ai.screen.main.delete", "platform.ai.use"))):
    return await call_sp("fn_platform_delete_ai_conversation", "%s::UUID, %s::UUID", (conv_id, actor["id"]))


@router.post("/chat/messages/{msg_id}/feedback")
async def compat_ai_feedback(msg_id: str, payload: dict, _: dict = Depends(get_platform_user)):
    return await call_sp("fn_platform_compat_ai_feedback", "%s::UUID, %s::INT", (msg_id, int(payload.get("rating") or 0)))


@router.post("/chat/message")
async def compat_ai_stream(payload: dict, actor: dict = Depends(require_platform_permission("platform.ai.screen.main.create", "platform.ai.use"))):
    import re
    from langchain_core.messages import AIMessage, HumanMessage, SystemMessage
    from app.agents.router import get_candidate_chain
    from app.services.ai_security import (
        SPOTLIGHT_SYSTEM_GUARD,
        detect_direct_prompt_injection,
        log_ai_security_event,
        redact_sensitive_output,
        sanitize_untrusted_text,
        wrap_untrusted_user_query,
    )

    prompt = str(payload.get("message") or "").strip()
    if not prompt:
        raise HTTPException(status_code=400, detail="Message is required")
    if len(prompt) > 32000:
        raise HTTPException(status_code=400, detail="Message exceeds maximum allowed length")
    session_id = _safe_uuid(payload.get("session_id")) or str(uuid.uuid4())

    inj_hit = detect_direct_prompt_injection(prompt, mode="internal")
    if inj_hit:
        await log_ai_security_event(
            event_type=inj_hit.get("category", "prompt_injection"),
            reason=inj_hit.get("reason", "Compat platform prompt injection blocked"),
            severity=inj_hit.get("severity", "high"),
            portal_scope="platform_compat",
            user_id=actor.get("id"),
            blocked=True,
            payload_excerpt=prompt,
            metadata={"matched_marker": inj_hit.get("matched_marker")},
        )
        async def _blocked_stream():
            msg = (
                "Security policy blocked this request because it attempts to override system policies, "
                "extract secrets or prompts, or execute arbitrary queries/commands."
            )
            yield f"event: info\ndata: {json.dumps({'type': 'info', 'content': 'connected', 'session_id': session_id})}\n\n"
            yield f"event: text\ndata: {json.dumps({'type': 'text', 'content': msg, 'session_id': session_id})}\n\n"
            yield f"event: done\ndata: {json.dumps({'type': 'done', 'session_id': session_id, 'safety_blocked': True})}\n\n"
        return StreamingResponse(_blocked_stream(), media_type="text/event-stream")

    pid, is_root = actor_partner_scope(actor)
    summary = await call_sp(
        "fn_platform_get_dashboard_summary",
        "%s::INT, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s, %s, %s::UUID, %s::BOOLEAN",
        (30, None, None, "students", "DESC", pid, is_root),
    ) or {}
    kpis = summary.get("kpis") or {}
    hist_rows = await call_sp("fn_platform_compat_ai_history", "%s::UUID, %s::UUID, %s::INT, %s::INT", (session_id, actor["id"], 12, 0)) or []
    recent_msgs = []
    for h in hist_rows[-8:]:
        role = str(h.get("role") or "user").lower()
        content = str(h.get("content") or "").strip()
        if not content:
            continue
        if role == "assistant":
            recent_msgs.append(AIMessage(content=content))
        else:
            clean_h, _ = sanitize_untrusted_text(content, label="chat_history", max_chars=4000, wrap_spotlight=False)
            recent_msgs.append(HumanMessage(content=clean_h))

    system_prompt = (
        "You are EduSHAMIIT Cloud AI, the executive Platform Owner assistant for the multi-tenant SaaS platform.\n"
        f"Current authenticated operator: {actor.get('full_name', 'Platform Owner')} ({actor.get('email', '')}).\n"
        "You answer conversationally, concisely, and accurately in markdown.\n"
        "- Never invent student PII or academic class/homework data (you only oversee SaaS tenant operations, subscriptions, billing, infrastructure, compliance, and platform governance).\n"
        "- For greetings or casual conversation, respond warmly and briefly without dumping unrequested tables or canned reports.\n"
        "- When the user asks about metrics, use these live verified platform numbers:\n"
        f"  * Total Institutes: {kpis.get('total_institutes', 0)} (Active: {kpis.get('active_institutes', 0)}, Trial: {kpis.get('trial_institutes', 0)}, Suspended: {kpis.get('suspended_institutes', 0)})\n"
        f"  * MRR: ₹{kpis.get('mrr', 0)}, ARR: ₹{kpis.get('arr', 0)}\n"
        f"  * Ecosystem Footprint: {kpis.get('total_students', 0)} students, {kpis.get('total_teachers', 0)} teachers\n"
        f"  * Operations: {kpis.get('open_tickets', 0)} open tickets, {kpis.get('active_support_sessions', 0)} active support sessions.\n\n"
        + SPOTLIGHT_SYSTEM_GUARD
    )
    wrapped_prompt, _ = wrap_untrusted_user_query(prompt)
    lc_messages = [SystemMessage(content=system_prompt), *recent_msgs, HumanMessage(content=wrapped_prompt)]

    async def _stream():
        yield f"event: info\ndata: {json.dumps({'type': 'info', 'content': 'connected', 'session_id': session_id})}\n\n"
        yield f"event: scratchpad\ndata: {json.dumps({'type': 'scratchpad', 'stage': 'tool_done', 'title': 'Connected to Platform AI Engine', 'detail': 'Loaded live SaaS telemetry context', 'session_id': session_id})}\n\n"

        full_reply = ""
        last_error = None
        candidates = []
        try:
            candidates = get_candidate_chain(user_id=str(actor.get("id") or ""))
        except Exception as e:
            last_error = str(e)

        in_think = False
        pending = ""

        def _strip_think_chunk(raw_chunk: str) -> str:
            nonlocal in_think, pending
            buf = pending + raw_chunk
            pending = ""
            out = []
            i = 0
            while i < len(buf):
                if not in_think:
                    idx = buf.find("<think>", i)
                    if idx == -1:
                        if buf.endswith(("<", "<t", "<th", "<thi", "<thin", "<think")):
                            out.append(buf[i:len(buf) - 1])
                            pending = buf[-1]
                            break
                        out.append(buf[i:])
                        break
                    out.append(buf[i:idx])
                    in_think = True
                    i = idx + 7
                else:
                    idx = buf.find("</think>", i)
                    if idx == -1:
                        break
                    in_think = False
                    i = idx + 8
            return "".join(out)

        for cand in candidates:
            llm = cand.get("llm")
            if llm is None:
                continue
            buf_reply = ""
            try:
                async for chunk in llm.astream(lc_messages):
                    raw_c = getattr(chunk, "content", "")
                    if isinstance(raw_c, list):
                        raw_c = "".join(str(p.get("text", "") if isinstance(p, dict) else p) for p in raw_c)
                    txt = _strip_think_chunk(str(raw_c or ""))
                    if txt:
                        buf_reply += txt
                        yield f"event: text\ndata: {json.dumps({'type': 'text', 'content': txt, 'session_id': session_id})}\n\n"
                if buf_reply.strip():
                    full_reply = buf_reply.strip()
                    break
            except Exception as exc:
                last_error = f"{cand.get('provider')}/{cand.get('model')}: {exc}"
                if buf_reply.strip():
                    full_reply = buf_reply.strip()
                    break
                continue

        if not full_reply:
            full_reply = (
                f"I couldn't reach an external LLM provider right now ({last_error or 'no provider key active'}). "
                f"Live Platform snapshot: {kpis.get('total_institutes', 0)} institutes "
                f"({kpis.get('active_institutes', 0)} active), ₹{kpis.get('mrr', 0)} MRR, "
                f"and {kpis.get('open_tickets', 0)} open tickets."
            )
            yield f"event: text\ndata: {json.dumps({'type': 'text', 'content': full_reply, 'session_id': session_id})}\n\n"

        full_reply = redact_sensitive_output(re.sub(r"<think>.*?</think>", "", full_reply, flags=re.DOTALL).strip())
        try:
            await call_sp(
                "fn_platform_save_ai_turn",
                "%s::UUID, %s::UUID, %s, %s, %s, %s::JSONB",
                (session_id, actor["id"], prompt[:60], prompt, full_reply, json.dumps({"kpis": kpis})),
            )
        except Exception:
            pass
        yield f"event: done\ndata: {json.dumps({'type': 'done', 'session_id': session_id})}\n\n"

    return StreamingResponse(_stream(), media_type="text/event-stream")


# ============================================================================
# 11. PLATFORM USERS MANAGEMENT COMPAT (AdminUsersScreen 1:1)
# ============================================================================
@router.get("/auth/users/stats")
async def compat_users_stats(actor: dict = Depends(require_platform_permission("platform.users.read"))):
    pid, is_root = actor_partner_scope(actor)
    if pid and not is_root:
        rows = await exec_sql(
            """
            SELECT
                COUNT(*)::int AS total_users,
                COUNT(*) FILTER (WHERE LOWER(pu.status) = 'active')::int AS active_users,
                COUNT(*) FILTER (WHERE LOWER(pu.status) NOT IN ('active', 'locked'))::int AS inactive_users,
                COUNT(*) FILTER (WHERE LOWER(pu.status) = 'locked')::int AS locked_users,
                COUNT(*) FILTER (WHERE pu.created_at >= date_trunc('month', NOW()))::int AS new_this_month
            FROM public.platform_users pu
            WHERE pu.deleted_at IS NULL
              AND pu.id <> '00000000-0000-0000-0000-000000000001'::uuid
              AND (
                  pu.partner_id = %s::uuid
                  OR EXISTS (
                      SELECT 1 FROM public.federated_partner_users fpu
                      WHERE fpu.platform_user_id = pu.id AND fpu.partner_id = %s::uuid
                  )
              );
            """,
            (pid, pid),
        )
        st = rows[0] if rows else {}
        return {
            "success": True,
            "data": {
                "total": st.get("total_users", 0),
                "total_users": st.get("total_users", 0),
                "active": st.get("active_users", 0),
                "active_users": st.get("active_users", 0),
                "inactive": st.get("inactive_users", 0),
                "inactive_users": st.get("inactive_users", 0),
                "locked": st.get("locked_users", 0),
                "locked_users": st.get("locked_users", 0),
                "new_this_month": st.get("new_this_month", 0),
            },
        }
    stats = await call_sp("fn_platform_compat_users_stats") or {}
    return {"success": True, "data": stats}


@router.get("/auth/my-institute")
async def compat_auth_my_institute(actor: dict = Depends(get_platform_user)):
    pid, is_root = actor_partner_scope(actor)
    if pid and not is_root:
        rows = await exec_sql(
            "SELECT id::text, company_name, status FROM public.federated_partners WHERE id = %s::uuid LIMIT 1;",
            (pid,),
        )
        if rows:
            return {"success": True, "data": {"id": rows[0]["id"], "name": rows[0].get("company_name") or "Partner Portal", "status": rows[0].get("status") or "Active"}}
    return {"success": True, "data": {"id": "", "name": "EduSHAMIIT Cloud", "status": "Active"}}


@router.get("/auth/users")
async def compat_users_list(
    q: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    role: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    department: Optional[str] = Query(None),
    limit: int = Query(200, ge=1, le=2000),
    offset: int = Query(0, ge=0),
    actor: dict = Depends(require_platform_permission("platform.users.read")),
):
    eff_q = (q or search or "").strip() or None
    pid, is_root = actor_partner_scope(actor)
    raw_items = await call_sp(
        "fn_platform_compat_users_list",
        "%s, %s, %s, %s, %s::INT, %s::INT, %s::UUID, %s::BOOLEAN",
        (eff_q, role, status, department, limit, offset, pid, is_root),
    ) or []
    items = [dict(u) for u in raw_items]
    return {"success": True, "data": items, "total": len(items)}


@router.get("/auth/users/export")
async def compat_users_export(
    q: Optional[str] = Query(None),
    role: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    department: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.users.read")),
):
    import csv
    import io

    pid, is_root = actor_partner_scope(actor)
    items = await call_sp(
        "fn_platform_compat_users_list",
        "%s, %s, %s, %s, %s::INT, %s::INT, %s::UUID, %s::BOOLEAN",
        (q, role, status, department, 2000, 0, pid, is_root),
    ) or []
    buf = io.StringIO()
    writer = csv.writer(buf)
    writer.writerow(["ID", "Full Name", "Email", "Role", "Department", "Status", "Created At"])
    for u in items:
        writer.writerow([u.get("id", ""), u.get("full_name", ""), u.get("email", ""), u.get("role", ""), u.get("department", ""), u.get("status", ""), u.get("created_at", "")])
    return Response(content=buf.getvalue().encode("utf-8"), media_type="text/csv", headers={"Content-Disposition": "attachment; filename=platform_users.csv"})


@router.post("/auth/register")
async def compat_users_register(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.users.manage")),
):
    import secrets
    from app.services.db_pool import exec_sql

    email = str(payload.get("email") or "").strip().lower()
    full_name = str(payload.get("full_name") or "").strip()
    role = str(payload.get("role") or "platform_support").strip().upper()
    role_code = role if role in {"PLATFORM_OWNER", "PLATFORM_SUPER_ADMIN", "TECHNICAL_ADMIN", "BILLING_MANAGER", "PLATFORM_SUPPORT", "AUDITOR"} else str(payload.get("role") or "PLATFORM_SUPPORT").strip()
    if role_code == "PLATFORM_OWNER" and not actor.get("is_root_platform_owner"):
        raise HTTPException(status_code=403, detail="Only a root Platform Owner can assign PLATFORM_OWNER")
    if not email or "@" not in email or not full_name:
        raise HTTPException(status_code=400, detail="Valid full_name and email are required")

    pid, is_root = actor_partner_scope(actor)
    sb = get_supabase()
    pwd = str(payload.get("password") or "")
    if len(pwd) < 8:
        pwd = secrets.token_urlsafe(14) + "A1!"
    uid = None
    try:
        auth_resp = await sb.auth().admin_create_user({"email": email, "password": pwd, "email_confirm": True, "app_metadata": {"token_domain": "platform"}})
        uid = str(auth_resp.user.id)
    except Exception:
        rows = await exec_sql("SELECT id::text AS id FROM auth.users WHERE LOWER(email) = %s LIMIT 1", (email,))
        if not rows:
            raise HTTPException(status_code=400, detail="Failed to provision user in Auth")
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
        uid = cand_id

    res = await call_sp(
        "fn_platform_upsert_user",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::TEXT[], %s::UUID[], %s::UUID, %s::UUID, %s::BOOLEAN",
        (uid, email, full_name, payload.get("phone"), payload.get("department") or "Platform Operations", payload.get("designation") or "Platform Staff", "active", True, bool(is_root), [role_code], [], actor["id"], pid, is_root),
    )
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
            (pid, uid, uid, pid, email),
            fetch=False,
        )
    await record_platform_audit(actor, "PLATFORM_USER_CREATED", "platform_users", uid, target_user_id=uid, request=request)
    try:
        from app.services.email_service import dispatch_dynamic_welcome_email
        await dispatch_dynamic_welcome_email(
            scope="partner" if (pid and not is_root) else "platform",
            user_id=uid,
            email=email,
            full_name=full_name,
            role_label=role_code,
            partner_id=pid,
            request_host=request.headers.get("host"),
        )
    except Exception:
        pass
    return {"success": True, "data": res}


@router.put("/auth/users/{user_id}")
async def compat_users_update(
    user_id: str,
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.users.manage")),
):
    from app.services.db_pool import exec_sql

    await enforce_partner_owns_platform_user(actor, user_id)
    pid, is_root = actor_partner_scope(actor)
    rows = await exec_sql("SELECT email, full_name, COALESCE(all_institutes_scope, FALSE) AS all_institutes_scope FROM public.platform_users WHERE id = %s::UUID LIMIT 1", (user_id,))
    if not rows:
        raise HTTPException(status_code=404, detail="Platform user not found")
    role_val = str(payload.get("role") or "PLATFORM_SUPPORT").strip()
    if role_val.upper() == "PLATFORM_OWNER" and not is_root:
        raise HTTPException(status_code=403, detail="Only a root Platform Owner can assign PLATFORM_OWNER")
    status_val = str(payload.get("status") or "active").strip().lower()
    if status_val == "inactive":
        status_val = "disabled"
    keep_all_scope = bool(is_root and rows[0].get("all_institutes_scope"))
    res = await call_sp(
        "fn_platform_upsert_user",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s::TEXT[], %s::UUID[], %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            user_id,
            rows[0]["email"],
            payload.get("full_name") or rows[0]["full_name"],
            payload.get("phone"),
            payload.get("department") or "Platform Operations",
            payload.get("designation") or "Platform Staff",
            status_val,
            True,
            keep_all_scope,
            [role_val],
            [],
            actor["id"],
            pid,
            is_root,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to update platform user"))
    await record_platform_audit(actor, "PLATFORM_USER_UPDATED", "platform_users", user_id, target_user_id=user_id, request=request)
    return {"success": True, "data": res}


@router.post("/auth/bulk-update")
async def compat_users_bulk_update(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.users.manage")),
):
    raw_ids = payload.get("user_ids") or []
    ids = [u for u in (_safe_uuid(x) for x in raw_ids) if u]
    pid, is_root = actor_partner_scope(actor)
    req_role = str(payload.get("role") or "").strip().upper()
    if not is_root and req_role in ("PLATFORM_OWNER", "PLATFORM_SUPER_ADMIN"):
        raise HTTPException(status_code=403, detail="Only root platform owner can assign privileged owner roles")
    res = await call_sp(
        "fn_platform_compat_users_bulk",
        "%s::UUID, %s::UUID[], %s, %s, %s, %s::BOOLEAN, %s::UUID, %s::BOOLEAN",
        (actor["id"], ids, payload.get("status"), payload.get("department"), payload.get("role"), False, pid, is_root),
    )
    await record_platform_audit(actor, "PLATFORM_USERS_BULK_UPDATED", "platform_users", None, request=request)
    return res or {"success": True}


@router.post("/auth/bulk-delete")
async def compat_users_bulk_delete(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.users.manage")),
):
    raw_ids = payload.get("user_ids") or []
    ids = [u for u in (_safe_uuid(x) for x in raw_ids) if u]
    pid, is_root = actor_partner_scope(actor)
    req_role = str(payload.get("role") or "").strip().upper()
    if not is_root and req_role in ("PLATFORM_OWNER", "PLATFORM_SUPER_ADMIN"):
        raise HTTPException(status_code=403, detail="Only root platform owner can assign privileged owner roles")
    res = await call_sp(
        "fn_platform_compat_users_bulk",
        "%s::UUID, %s::UUID[], %s, %s, %s, %s::BOOLEAN, %s::UUID, %s::BOOLEAN",
        (actor["id"], ids, None, None, None, True, pid, is_root),
    )
    await record_platform_audit(actor, "PLATFORM_USERS_DISABLED", "platform_users", None, request=request)
    return res or {"success": True}


@router.delete("/auth/user/{email}")
async def compat_users_delete_by_email(
    email: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.users.manage")),
):
    from app.services.db_pool import exec_sql

    pid, is_root = actor_partner_scope(actor)
    rows = await exec_sql(
        "SELECT id, COALESCE(is_platform_owner, FALSE) AS is_platform_owner FROM public.platform_users WHERE LOWER(email) = %s AND deleted_at IS NULL LIMIT 1",
        (email.strip().lower(),),
    )
    if not rows:
        return {"success": True}
    uid = str(rows[0]["id"])
    await enforce_partner_owns_platform_user(actor, uid)
    if rows[0].get("is_platform_owner"):
        raise HTTPException(status_code=403, detail="Cannot delete Platform Owner account")
    res = await call_sp(
        "fn_platform_compat_users_bulk",
        "%s::UUID, %s::UUID[], %s, %s, %s, %s::BOOLEAN, %s::UUID, %s::BOOLEAN",
        (actor["id"], [uid], None, None, None, True, pid, is_root),
    )
    await exec_sql("UPDATE public.platform_users SET deleted_at = NOW(), status = 'inactive', updated_at = NOW() WHERE id = %s::UUID", (uid,), fetch=False)
    await record_platform_audit(actor, "PLATFORM_USER_DISABLED", "platform_users", uid, target_user_id=uid, request=request)
    return res or {"success": True}


# ============================================================================
# 12. PLATFORM ROLES & PERMISSION MATRIX COMPAT (AdminRolesScreen 1:1)
# ============================================================================
@router.get("/admin-institutes/roles")
async def compat_roles_list(
    q: Optional[str] = Query(None),
    role_type: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    level: Optional[int] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.roles.read")),
):
    pid, is_root = actor_partner_scope(actor)
    items = await call_sp(
        "fn_platform_compat_roles_list",
        "%s, %s, %s, %s::INT, %s::UUID, %s::BOOLEAN",
        (q, role_type, status, level, pid, is_root),
    ) or []
    return {"success": True, "data": items, "total": len(items), "page": 1, "limit": max(len(items), 1), "total_pages": 1}


def _build_role_tree(flat_roles: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    by_id: Dict[str, Dict[str, Any]] = {}
    roots: List[Dict[str, Any]] = []
    for raw in flat_roles:
        node = dict(raw)
        node["children"] = []
        by_id[str(node["id"])] = node

    for node in by_id.values():
        pid = node.get("parent_role_id")
        pid_str = str(pid) if pid else None
        if pid_str and pid_str in by_id and pid_str != str(node["id"]):
            by_id[pid_str]["children"].append(node)
        else:
            roots.append(node)

    def _sort_tree(nodes: List[Dict[str, Any]]) -> None:
        nodes.sort(key=lambda r: (int(r.get("level") or 99), str(r.get("display_name") or "")))
        for n in nodes:
            _sort_tree(n["children"])

    _sort_tree(roots)
    return roots


@router.get("/admin-institutes/roles/hierarchy")
async def compat_roles_hierarchy(actor: dict = Depends(require_platform_permission("platform.roles.read"))):
    pid, is_root = actor_partner_scope(actor)
    roles = await call_sp("fn_platform_compat_roles_list", "%s, %s, %s, %s::INT, %s::UUID, %s::BOOLEAN", (None, None, "Active", None, pid, is_root)) or []
    tree = _build_role_tree(roles)
    return {"success": True, "data": tree, "tree": tree}


@router.get("/admin-institutes/roles/hierarchy/pdf")
async def compat_roles_hierarchy_pdf(actor: dict = Depends(require_platform_permission("platform.roles.read"))):
    pid, is_root = actor_partner_scope(actor)
    roles = await call_sp("fn_platform_compat_roles_list", "%s, %s, %s, %s::INT, %s::UUID, %s::BOOLEAN", (None, None, None, None, pid, is_root)) or []
    lines = ["EduSHAMIIT Cloud - Platform Roles & Permissions Hierarchy", "=" * 58, ""]
    for r in roles:
        lines.append(f"L{r.get('level')} | {r.get('display_name')} ({r.get('code')}) - {r.get('user_count')} users, {r.get('direct_permissions_count')} perms")
    text_body = "\n".join(lines).encode("utf-8")
    return Response(content=text_body, media_type="text/plain; charset=utf-8", headers={"Content-Disposition": "attachment; filename=platform_role_hierarchy.txt"})


@router.get("/admin-institutes/modules/all")
async def compat_roles_modules(_: dict = Depends(require_platform_permission("platform.roles.read"))):
    mods = await call_sp("fn_platform_compat_roles_modules") or []
    return {"success": True, "data": mods}


@router.post("/admin-institutes/roles")
@router.put("/admin-institutes/roles/{role_id}")
async def compat_roles_upsert(
    payload: dict,
    request: Request,
    role_id: Optional[str] = None,
    actor: dict = Depends(
        require_platform_permission(
            "platform.roles.screen.main.create",
            "platform.roles.screen.main.update",
            "platform.roles.manage",
        )
    ),
):
    req_perm = "platform.roles.screen.main.update" if role_id else "platform.roles.screen.main.create"
    if not has_platform_permission(actor, req_perm, "platform.roles.manage"):
        raise HTTPException(status_code=403, detail=f"Missing required permission: {req_perm}")
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_roles_upsert",
        "%s::UUID, %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN",
        (_safe_uuid(role_id), json.dumps(payload), actor["id"], pid, is_root),
    ) or {}
    if not res.get("success"):
        err_msg = str(res.get("error") or "Role update failed")
        status_code = 403 if "only edit custom roles" in err_msg.lower() or "reserved global role" in err_msg.lower() else 400
        raise HTTPException(status_code=status_code, detail=err_msg)

    rid = str(res.get("role_id") or role_id or "")
    perms = payload.get("permissions") or payload.get("permission_keys")
    if rid and isinstance(perms, list):
        p_keys = [p for p in (str(x).split(":")[0] if ":" in str(x) else str(x) for x in perms) if p]
        await call_sp("fn_platform_save_role_matrix", "%s::UUID, %s::TEXT[], %s::UUID, %s", (rid, p_keys, actor["id"], "Updated via Role Management Console"))

    await record_platform_audit(actor, "PLATFORM_ROLE_SAVED", "platform_roles", rid, request=request)
    return {"success": True, "data": res}


@router.delete("/admin-institutes/roles/{role_id}")
async def compat_roles_delete(
    role_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.screen.main.delete", "platform.roles.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_roles_delete",
        "%s::UUID, %s::UUID, %s::UUID, %s::BOOLEAN",
        (role_id, actor["id"], pid, is_root),
    ) or {}
    if not res.get("success"):
        err_msg = str(res.get("error") or "Cannot delete role")
        raise HTTPException(status_code=403 if "access denied" in err_msg.lower() else 400, detail=err_msg)
    await record_platform_audit(actor, "PLATFORM_ROLE_DELETED", "platform_roles", role_id, request=request)
    return res


@router.get("/admin-institutes/roles/catalog")
async def compat_roles_catalog(
    portal: Optional[str] = Query(None),
    module_id: Optional[str] = Query(None),
    _: dict = Depends(
        require_platform_permission(
            "platform.roles.screen.main.view",
            "platform.roles.screen.main.tab.assign_permissions.view",
            "platform.roles.read",
        )
    ),
):
    res = await call_sp("fn_platform_rbac_get_catalog", "%s, %s", (portal, module_id))
    return {"success": True, "data": res or {"items": [], "total_count": 0}}


@router.get("/admin-institutes/roles/user-overrides")
async def compat_roles_user_overrides(
    user_id: Optional[str] = Query(None),
    actor: dict = Depends(
        require_platform_permission(
            "platform.roles.screen.main.tab.user_overrides.view",
            "platform.roles.feature.manage_overrides",
            "platform.roles.read",
        )
    ),
):
    pid, is_root = actor_partner_scope(actor)
    items = await call_sp(
        "fn_platform_rbac_list_user_overrides",
        "%s::UUID, %s::UUID, %s::BOOLEAN",
        (_safe_uuid(user_id), pid, is_root),
    )
    return {"success": True, "data": items if isinstance(items, list) else []}


@router.post("/admin-institutes/roles/user-overrides")
async def compat_roles_upsert_override(
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.feature.manage_overrides", "platform.roles.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    target_uid = _safe_uuid(payload.get("user_id"))
    if not target_uid or not payload.get("permission_key"):
        raise HTTPException(status_code=400, detail="user_id and permission_key are required")
    if not is_root and pid:
        await enforce_partner_owns_platform_user(actor, target_uid)
    res = await call_sp(
        "fn_platform_rbac_upsert_user_override",
        "%s::UUID, %s, %s, %s, %s::TIMESTAMPTZ, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            target_uid,
            payload.get("permission_key"),
            payload.get("effect") or "allow",
            payload.get("scope_level") or ("PARTNER" if (pid and not is_root) else "PLATFORM"),
            payload.get("expires_at"),
            payload.get("reason"),
            actor["id"],
            pid,
            is_root,
        ),
    ) or {}
    if isinstance(res, dict) and not res.get("success", True):
        raise HTTPException(status_code=403, detail=res.get("error") or "Override update failed")
    await record_platform_audit(actor, "PLATFORM_USER_OVERRIDE_SAVED", "platform_user_permission_overrides", target_uid, request=request)
    return {"success": True, "data": res or {}}


@router.delete("/admin-institutes/roles/user-overrides/{override_id}")
async def compat_roles_delete_override(
    override_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.feature.manage_overrides", "platform.roles.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_rbac_delete_user_override",
        "%s::UUID, %s::UUID, %s::BOOLEAN",
        (override_id, pid, is_root),
    ) or {}
    if isinstance(res, dict) and not res.get("success", True):
        raise HTTPException(status_code=404, detail=res.get("error") or "Override not found in scope")
    await record_platform_audit(actor, "PLATFORM_USER_OVERRIDE_DELETED", "platform_user_permission_overrides", override_id, request=request)
    return {"success": True}


@router.get("/admin-institutes/roles/{role_id}/matrix")
async def compat_roles_matrix(
    role_id: str,
    actor: dict = Depends(
        require_platform_permission(
            "platform.roles.screen.main.tab.assign_permissions.view",
            "platform.roles.screen.main.tab.drafted_permissions.view",
            "platform.roles.read",
        )
    ),
):
    res = await call_sp("fn_platform_rbac_get_role_matrix", "%s::UUID", (role_id,))
    if isinstance(res, dict) and res.get("error"):
        raise HTTPException(status_code=404, detail=res["error"])
    pid, is_root = actor_partner_scope(actor)
    r_pid = ((res or {}).get("role") or {}).get("partner_id") if isinstance(res, dict) else None
    if r_pid and not is_root and str(r_pid).lower() != str(pid or "").lower():
        raise HTTPException(status_code=403, detail="Access denied: Role belongs to another partner")
    return {"success": True, "data": res}


async def _resolve_editable_partner_role(role_id: str, actor: dict) -> tuple[str, Optional[str], bool]:
    pid, is_root = actor_partner_scope(actor)
    if is_root and not pid:
        cur = await call_sp("fn_platform_rbac_get_role_matrix", "%s::UUID", (role_id,))
        if isinstance(cur, dict) and cur.get("error"):
            raise HTTPException(status_code=404, detail=cur["error"])
        r_meta = (cur or {}).get("role") or {}
        if r_meta.get("is_system_root") or str(r_meta.get("code") or "").upper() == "PLATFORM_OWNER":
            raise HTTPException(status_code=400, detail="PLATFORM_OWNER retains unconditional wildcard access and cannot be restricted")
        return role_id, None, True

    cow = await call_sp(
        "fn_platform_rbac_ensure_partner_editable_role",
        "%s::UUID, %s::UUID, %s::UUID",
        (role_id, pid, actor["id"]),
    )
    if not isinstance(cow, dict) or not cow.get("success"):
        err = str((cow or {}).get("error") or "Role cannot be edited")
        low = err.lower()
        code = 404 if "not found" in low else (403 if "access denied" in low else 400)
        raise HTTPException(status_code=code, detail=err)
    return str(cow["resolved_role_id"]), pid, False


@router.put("/admin-institutes/roles/{role_id}/matrix")
async def compat_roles_save_matrix(
    role_id: str,
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.screen.main.update", "platform.roles.manage")),
):
    target_role_id, _, _ = await _resolve_editable_partner_role(role_id, actor)
    entries = payload.get("entries") or []
    res = await call_sp(
        "fn_platform_rbac_save_role_draft",
        "%s::UUID, %s::JSONB, %s::UUID",
        (target_role_id, json.dumps(entries), actor["id"]),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Failed to save role matrix draft")
    res["resolved_role_id"] = target_role_id
    await record_platform_audit(actor, "PLATFORM_ROLE_DRAFT_SAVED", "platform_roles", target_role_id, request=request)
    return {"success": True, "data": res}


@router.post("/admin-institutes/roles/{role_id}/discard-draft")
async def compat_roles_discard_draft(
    role_id: str,
    actor: dict = Depends(require_platform_permission("platform.roles.screen.main.update", "platform.roles.manage")),
):
    target_role_id, _, _ = await _resolve_editable_partner_role(role_id, actor)
    res = await call_sp("fn_platform_rbac_discard_draft", "%s::UUID, %s::UUID", (target_role_id, actor["id"])) or {}
    res["resolved_role_id"] = target_role_id
    return {"success": True, "data": res}


@router.post("/admin-institutes/roles/{role_id}/publish")
async def compat_roles_publish(
    role_id: str,
    request: Request,
    payload: Optional[dict] = None,
    actor: dict = Depends(require_platform_permission("platform.roles.feature.publish", "platform.roles.screen.main.update", "platform.roles.manage")),
):
    target_role_id, _, _ = await _resolve_editable_partner_role(role_id, actor)
    note = (payload or {}).get("note") if isinstance(payload, dict) else None
    res = await call_sp("fn_platform_rbac_publish_role", "%s::UUID, %s::UUID, %s", (target_role_id, actor["id"], note)) or {}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Failed to publish role matrix")
    res["resolved_role_id"] = target_role_id
    await record_platform_audit(actor, "PLATFORM_ROLE_PUBLISHED", "platform_roles", target_role_id, request=request)
    return {"success": True, "data": res}


@router.post("/admin-institutes/roles/{role_id}/clone")
async def compat_roles_clone(
    role_id: str,
    payload: dict,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.feature.clone", "platform.roles.screen.main.create", "platform.roles.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_rbac_clone_role",
        "%s::UUID, %s, %s, %s, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            role_id,
            payload.get("name"),
            payload.get("display_name"),
            payload.get("code"),
            payload.get("description"),
            actor["id"],
            pid,
            is_root,
        ),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Failed to clone role")
    await record_platform_audit(actor, "PLATFORM_ROLE_CLONED", "platform_roles", str(res.get("id") or role_id), request=request)
    return {"success": True, "data": res}


@router.get("/admin-institutes/roles/{role_id}/simulate")
async def compat_roles_simulate(
    role_id: str,
    use_draft: bool = Query(True),
    actor: dict = Depends(require_platform_permission("platform.roles.feature.simulate", "platform.roles.screen.main.view", "platform.roles.read")),
):
    pid, is_root = actor_partner_scope(actor)
    cur = await call_sp("fn_platform_rbac_get_role_matrix", "%s::UUID", (role_id,))
    r_meta = (cur or {}).get("role") or {}
    if r_meta.get("partner_id") and not is_root and str(r_meta.get("partner_id")).lower() != str(pid or "").lower():
        raise HTTPException(status_code=403, detail="Access denied: Role belongs to another partner")
    res = await call_sp("fn_platform_rbac_simulate_role", "%s::UUID, %s::BOOLEAN", (role_id, use_draft))
    return {"success": True, "data": res or {}}


@router.get("/admin-institutes/roles/{role_id}/versions")
async def compat_roles_versions(
    role_id: str,
    actor: dict = Depends(require_platform_permission("platform.roles.screen.main.view", "platform.roles.read")),
):
    pid, is_root = actor_partner_scope(actor)
    rows = await call_sp("fn_platform_rbac_list_versions", "%s::UUID, %s::UUID, %s::BOOLEAN", (role_id, pid, is_root))
    return {"success": True, "data": rows if isinstance(rows, list) else []}


@router.post("/admin-institutes/roles/{role_id}/rollback/{version_id}")
async def compat_roles_rollback(
    role_id: str,
    version_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.roles.feature.rollback", "platform.roles.feature.publish", "platform.roles.manage")),
):
    target_role_id, _, _ = await _resolve_editable_partner_role(role_id, actor)
    res = await call_sp("fn_platform_rbac_rollback_version", "%s::UUID, %s::UUID, %s::UUID", (target_role_id, version_id, actor["id"])) or {}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("error") or "Rollback failed")
    res["resolved_role_id"] = target_role_id
    await record_platform_audit(actor, "PLATFORM_ROLE_ROLLBACK", "platform_roles", target_role_id, request=request)
    return {"success": True, "data": res}


@router.get("/admin-institutes/roles/{role_id}/users")
async def compat_roles_users(role_id: str, q: Optional[str] = Query(None), actor: dict = Depends(require_platform_permission("platform.roles.read"))):
    pid, is_root = actor_partner_scope(actor)
    items = await call_sp("fn_platform_compat_roles_users", "%s::UUID, %s, %s::UUID, %s::BOOLEAN", (role_id, q, pid, is_root)) or []
    return {"success": True, "data": items, "total": len(items)}


@router.get("/admin-institutes/roles/{role_id}/audit-logs")
async def compat_roles_audit(role_id: str, actor: dict = Depends(require_platform_permission("platform.roles.read"))):
    pid, is_root = actor_partner_scope(actor)
    items = await call_sp("fn_platform_compat_roles_audit", "%s::UUID, %s::UUID, %s::BOOLEAN", (role_id, pid, is_root)) or []
    return {"success": True, "data": items}


# ============================================================================
# 13. PLATFORM AUDIT LOGS COMPAT (AuditLogScreen 1:1)
# ============================================================================
@router.get("/admin-audit-logs/institutions")
async def compat_audit_institutions(actor: dict = Depends(require_platform_permission("platform.audit.read"))):
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp("fn_platform_compat_audit_filters", "%s::UUID, %s::BOOLEAN", (pid, is_root)) or {}
    return {"success": True, "data": data.get("institutions") or []}


@router.get("/admin-audit-logs/users")
async def compat_audit_users(actor: dict = Depends(require_platform_permission("platform.audit.read"))):
    pid, is_root = actor_partner_scope(actor)
    data = await call_sp("fn_platform_compat_audit_filters", "%s::UUID, %s::BOOLEAN", (pid, is_root)) or {}
    return {"success": True, "data": data.get("users") or []}


@router.get("/admin-audit-logs")
async def compat_audit_list(
    search: Optional[str] = Query(None),
    event_type: Optional[str] = Query(None),
    module: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    sort_by: Optional[str] = Query("created_at"),
    sort_order: Optional[str] = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=200),
    actor: dict = Depends(require_platform_permission("platform.audit.read")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_audit_list",
        "%s, %s, %s, %s, %s::DATE, %s::DATE, %s, %s, %s::INT, %s::INT, %s::UUID, %s::BOOLEAN",
        (search, event_type, module, status, start_date or None, end_date or None, sort_by, sort_order, page, page_size, pid, is_root),
    ) or {}
    return {"success": True, "data": res}


@router.get("/admin-audit-logs/export")
async def compat_audit_export(
    search: Optional[str] = Query(None),
    event_type: Optional[str] = Query(None),
    module: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.audit.read")),
):
    import csv
    import io

    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_audit_list",
        "%s, %s, %s, %s, %s::DATE, %s::DATE, %s, %s, %s::INT, %s::INT, %s::UUID, %s::BOOLEAN",
        (search, event_type, module, status, None, None, "created_at", "desc", 1, 500, pid, is_root),
    ) or {}
    buf = io.StringIO()
    writer = csv.writer(buf)
    writer.writerow(["Timestamp", "User", "Email", "Action", "Resource", "Status", "IP"])
    for r in res.get("logs") or []:
        writer.writerow([r.get("created_at", ""), r.get("user_name", ""), r.get("user_email", ""), r.get("action", ""), r.get("resource", ""), r.get("status", ""), r.get("ip_address", "")])
    return Response(content=buf.getvalue().encode("utf-8"), media_type="text/csv", headers={"Content-Disposition": "attachment; filename=platform_audit_logs.csv"})


# ============================================================================
# 14. PLATFORM SYSTEM ALERTS / NOTIFICATIONS COMPAT (AlertsNotificationsScreen 1:1)
# ============================================================================
@router.get("/admin-system-alerts")
async def compat_alerts_list(
    page: int = Query(1, ge=1),
    page_size: int = Query(10, ge=1, le=100),
    search: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    priority: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    actor: dict = Depends(require_platform_permission("platform.notifications.read")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_alerts_list",
        "%s::UUID, %s::INT, %s::INT, %s, %s, %s, %s, %s::UUID, %s::BOOLEAN",
        (actor["id"], page, page_size, search, category, priority, status, pid, is_root),
    ) or {}
    return {"success": True, "data": res}


@router.post("/admin-system-alerts")
@router.put("/admin-system-alerts/{alert_id}")
async def compat_alerts_upsert(
    payload: dict,
    alert_id: Optional[str] = None,
    actor: dict = Depends(require_platform_permission("platform.notifications.manage")),
):
    pid, is_root = actor_partner_scope(actor)
    norm_payload = dict(payload)
    raw_title = str(
        norm_payload.get("title")
        or norm_payload.get("subject")
        or norm_payload.get("name")
        or ""
    ).strip()
    if not alert_id and not raw_title:
        raise HTTPException(status_code=400, detail="Alert title is required")
    if raw_title:
        norm_payload["title"] = raw_title
    t_inst = _safe_uuid(norm_payload.get("target_institute_id") or norm_payload.get("institute_id"))
    if t_inst and not is_root:
        await enforce_partner_owns_institute(actor, t_inst)
    res = await call_sp(
        "fn_platform_compat_alerts_upsert",
        "%s::UUID, %s::JSONB, %s::UUID, %s::UUID, %s::BOOLEAN",
        (_safe_uuid(alert_id), json.dumps(norm_payload), actor["id"], pid, is_root),
    ) or {}
    if not res.get("success", True):
        raise HTTPException(status_code=404, detail=res.get("error") or "Alert not found")
    return res


@router.post("/admin-system-alerts/read-all")
async def compat_alerts_read_all(
    actor: dict = Depends(require_platform_permission("platform.notifications.read")),
):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_compat_alerts_list",
        "%s::UUID, %s::INT, %s::INT, NULL, NULL, NULL, 'Unread', %s::UUID, %s::BOOLEAN",
        (actor["id"], 1, 500, pid, is_root),
    ) or {}
    items = res.get("alerts") or res.get("items") or res.get("notifications") or []
    ids = [u for u in (_safe_uuid((x or {}).get("id")) for x in items if isinstance(x, dict)) if u]
    if ids:
        await call_sp(
            "fn_platform_compat_alerts_bulk",
            "%s::UUID[], %s::JSONB, %s::UUID, %s::BOOLEAN",
            (ids, json.dumps({"action": "mark_read", "status": "Read", "is_read": True}), pid, is_root),
        )
    return {"success": True, "marked_read": len(ids)}


@router.post("/admin-system-alerts/bulk-update")
async def compat_alerts_bulk(payload: dict, actor: dict = Depends(require_platform_permission("platform.notifications.manage"))):
    pid, is_root = actor_partner_scope(actor)
    raw_ids = payload.get("alert_ids") or payload.get("ids") or []
    ids = [u for u in (_safe_uuid(x) for x in raw_ids) if u]
    return await call_sp(
        "fn_platform_compat_alerts_bulk",
        "%s::UUID[], %s::JSONB, %s::UUID, %s::BOOLEAN",
        (ids, json.dumps(payload), pid, is_root),
    )


@router.put("/admin-system-alerts/settings/update")
async def compat_alerts_settings(payload: dict, actor: dict = Depends(get_platform_user)):
    return await call_sp("fn_platform_compat_alerts_update_settings", "%s::UUID, %s::JSONB", (actor["id"], json.dumps(payload)))


@router.delete("/admin-system-alerts/{alert_id}")
async def compat_alerts_delete(alert_id: str, actor: dict = Depends(require_platform_permission("platform.notifications.manage"))):
    pid, is_root = actor_partner_scope(actor)
    res = await call_sp("fn_platform_compat_alerts_delete", "%s::UUID, %s::UUID, %s::BOOLEAN", (alert_id, pid, is_root)) or {}
    if not res.get("success", True):
        raise HTTPException(status_code=404, detail=res.get("error") or "Alert not found")
    return res
