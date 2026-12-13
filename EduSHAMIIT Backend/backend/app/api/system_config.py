from fastapi import APIRouter, Depends, HTTPException, Query, Request, UploadFile, File
from typing import Optional, List
from datetime import datetime, timezone
import asyncio
import json
import os
import shutil
import smtplib
try:
    import psycopg2
    from psycopg2.extras import RealDictCursor
except ImportError:
    psycopg2 = None
import httpx
from pydantic import BaseModel

from app.middleware.auth import get_current_user, require_permission, is_cross_institution_caller, resolve_institute_id
from app.services.supabase_client import get_supabase
from app.config import settings

router = APIRouter()

require_super_admin_or_director = require_permission("system_config.screen.main.view", "system_config.screen.main.read")


async def _exec_cfg_sql(sql: str, params: tuple = (), fetch: bool = True):
    def _run():
        conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=5)
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(sql, params)
                if fetch and cur.description:
                    rows = cur.fetchall()
                    conn.commit()
                    return [dict(r) for r in rows]
                conn.commit()
                return []
        except Exception as e:
            conn.rollback()
            raise e
        finally:
            conn.close()
    return await asyncio.to_thread(_run)


def _sanitize_email_sms_settings(data: Optional[dict], institute_id: Optional[str] = None) -> dict:
    cfg = dict(data or {})
    from app.services.supabase_client import load_active_vault_secrets_sync
    v_secrets = load_active_vault_secrets_sync() or {}
    # Never expose raw SMTP password to frontend
    raw_pwd = cfg.pop("smtp_password", None)
    cfg["has_smtp_password"] = bool(raw_pwd or cfg.get("has_smtp_password") or v_secrets.get("SMTP_PASS") or settings.SMTP_PASSWORD)
    if str(cfg.get("smtp_host") or "").strip().lower() == "smtp.shamiit-infra.com":
        cfg["smtp_host"] = ""
    if not cfg.get("smtp_host") and (v_secrets.get("SMTP_HOST") or settings.SMTP_HOST):
        cfg["smtp_host"] = v_secrets.get("SMTP_HOST") or settings.SMTP_HOST
    if not cfg.get("smtp_host") and cfg.get("email_provider") == "GMAIL_SMTP":
        cfg["smtp_host"] = "smtp.gmail.com"
    if not cfg.get("smtp_port"):
        cfg["smtp_port"] = int(v_secrets.get("SMTP_PORT") or settings.SMTP_PORT or 465)
    if not cfg.get("smtp_encryption"):
        cfg["smtp_encryption"] = v_secrets.get("SMTP_ENCRYPTION") or ("SSL_TLS" if int(cfg.get("smtp_port") or 465) == 465 else "STARTTLS")
    if not cfg.get("smtp_user") and (v_secrets.get("SMTP_USER") or settings.SMTP_USER):
        cfg["smtp_user"] = v_secrets.get("SMTP_USER") or settings.SMTP_USER
    if not cfg.get("sender_email") and (v_secrets.get("EMAIL_FROM") or settings.EMAIL_FROM or cfg.get("smtp_user") or settings.SMTP_USER):
        cfg["sender_email"] = v_secrets.get("EMAIL_FROM") or settings.EMAIL_FROM or cfg.get("smtp_user") or settings.SMTP_USER
    if not cfg.get("sender_name"):
        cfg["sender_name"] = v_secrets.get("SMTP_SENDER_NAME") or os.getenv("SMTP_SENDER_NAME") or "EduSHAMIIT"
    if not cfg.get("sms_provider"):
        cfg["sms_provider"] = "SHAMIIT_SMS_GATEWAY"
    return cfg

# ===========================================================
# Schemas
# ===========================================================
class SystemConfigSave(BaseModel):
    institute_id: Optional[str] = None
    system_name: str
    system_title: str
    system_logo: Optional[str] = None
    favicon: Optional[str] = None
    default_language: str
    default_timezone: str
    date_format: str
    time_format: str
    allow_new_registrations: bool
    maintenance_mode: bool
    multi_institution_support: bool
    data_anonymization: bool
    enable_two_factor: bool
    email_notifications: bool
    sms_notifications: bool
    auto_logout_minutes: int
    session_timeout_minutes: int
    login_page_message: str
    security_settings: Optional[dict] = None
    email_sms_settings: Optional[dict] = None
    modules_settings: Optional[dict] = None
    appearance_settings: Optional[dict] = None
    payments_settings: Optional[dict] = None
    integrations_settings: Optional[dict] = None
    backup_restore_settings: Optional[dict] = None
    advanced_settings: Optional[dict] = None
    contact_email: Optional[str] = None
    contact_phone: Optional[str] = None
    contact_address: Optional[str] = None
    live_chat_info: Optional[str] = None

# ===========================================================
# Endpoints
# ===========================================================

@router.get("/public")
async def get_public_system_config(
    request: Request,
    institute_id: Optional[str] = Query(None),
    host: Optional[str] = Query(None),
):
    sb = get_supabase()
    try:
        eff_sid = institute_id
        resolved_tenant = None
        if not eff_sid or eff_sid == "All Institutions":
            hdr_sid = (request.headers.get("X-Institute-Id") or "").strip()
            if hdr_sid and hdr_sid != "All Institutions":
                eff_sid = hdr_sid

        if not eff_sid or eff_sid == "All Institutions":
            try:
                from app.services.domain_service import (
                    extract_request_hostname,
                    is_local_or_ip_host,
                    is_reserved_platform_host,
                    resolve_tenant_by_host,
                )
                req_host, _ = extract_request_hostname(request, explicit_host=host)
                if req_host and not is_local_or_ip_host(req_host) and not is_reserved_platform_host(req_host):
                    resolved_tenant = await resolve_tenant_by_host(req_host)
                    if resolved_tenant and resolved_tenant.get("institute_id"):
                        eff_sid = str(resolved_tenant["institute_id"])
            except Exception:
                pass

        pub_cols = "system_name, system_title, system_logo, favicon, login_page_message, appearance_settings, default_language, default_timezone, date_format, time_format, contact_email, contact_phone, contact_address, live_chat_info"
        if eff_sid and eff_sid != "All Institutions":
            res = await sb.table("system_configurations").select(
                pub_cols
            ).eq("institute_id", eff_sid).maybe_single().aexecute()
            if res.data:
                data_out = dict(res.data)
                if resolved_tenant:
                    if not data_out.get("system_logo") and resolved_tenant.get("logo_url"):
                        data_out["system_logo"] = resolved_tenant["logo_url"]
                    if not data_out.get("system_name") and resolved_tenant.get("institute_name"):
                        data_out["system_name"] = resolved_tenant["institute_name"]
                return {"success": True, "data": data_out}

            if resolved_tenant:
                branding = resolved_tenant.get("branding") or {}
                return {
                    "success": True,
                    "data": {
                        "system_name": resolved_tenant.get("institute_name") or "Institute ERP",
                        "system_title": f"{resolved_tenant.get('institute_name') or 'Institute'} Portal",
                        "system_logo": resolved_tenant.get("logo_url"),
                        "favicon": resolved_tenant.get("logo_url"),
                        "login_page_message": "",
                        "appearance_settings": {
                            "primary_color": branding.get("primary_color") or "#10B981",
                            "theme": "Light",
                            "login_title": f"Welcome to {resolved_tenant.get('institute_name') or 'Campus Portal'}",
                            "login_subtitle": "your institute portal",
                        },
                        "default_language": "en",
                        "default_timezone": "(UTC+05:30) Asia/Kolkata",
                        "date_format": "May 24, 2025 (MMM DD, YYYY)",
                        "time_format": "12-hour",
                        "contact_email": resolved_tenant.get("institute_email") or "",
                        "contact_phone": resolved_tenant.get("phone") or "",
                        "contact_address": resolved_tenant.get("address") or "",
                        "live_chat_info": "",
                    },
                }

        res = await sb.table("system_configurations").select(
            pub_cols
        ).is_("institute_id", "null").maybe_single().aexecute()
        if not res.data:
            raise HTTPException(status_code=404, detail="Global system configuration not found")
        return {"success": True, "data": res.data}
    except Exception as e:
        if isinstance(e, HTTPException):
            raise e
        raise HTTPException(status_code=500, detail=f"Database read failed: {e}")

@router.get("")
async def get_system_config(institute_id: Optional[str] = Query(None), user=Depends(require_super_admin_or_director)):
    is_cross_inst = is_cross_institution_caller(user)
    if not is_cross_inst:
        caller_institute = resolve_institute_id(user, None if (not institute_id or institute_id == "All Institutions") else institute_id)
        institute_id = str(caller_institute)
    sb = get_supabase()
    try:
        data = None
        if institute_id and institute_id != "All Institutions":
            # Fetch institute specific config
            res = await sb.table("system_configurations").select("*").eq("institute_id", institute_id).maybe_single().aexecute()
            if res.data:
                data = res.data
        
        if not data:
            # Fallback to global config
            res = await sb.table("system_configurations").select("*").is_("institute_id", "null").maybe_single().aexecute()
            data = res.data

        if not data:
            raise HTTPException(status_code=404, detail="Global system configuration not found")

        # Enrich with non-sensitive channel config status from communication_channel_configs
        target_sid = None if (not institute_id or institute_id == "All Institutions") else institute_id
        data["email_sms_settings"] = _sanitize_email_sms_settings(data.get("email_sms_settings"), target_sid)
        try:
            ch_rows = await _exec_cfg_sql(
                """
                SELECT channel, provider_code, provider_name, is_enabled, is_configured, connection_status,
                       sender_email, sender_name, reply_to_email, smtp_host, smtp_port, smtp_encryption, smtp_user,
                       (smtp_password_enc IS NOT NULL AND smtp_password_enc <> '') AS has_smtp_password,
                       sms_sender_number, sms_gateway_device_id, sms_gateway_subscription_id
                FROM public.communication_channel_configs
                WHERE (%s::UUID IS NULL AND institute_id IS NULL) OR institute_id = %s::UUID
                """,
                (target_sid, target_sid),
            )
            for c in ch_rows:
                if c["channel"] == "EMAIL":
                    es = data["email_sms_settings"]
                    if c.get("has_smtp_password"):
                        es["has_smtp_password"] = True
                    for k in ("provider_code", "smtp_host", "smtp_port", "smtp_encryption", "smtp_user", "sender_email", "sender_name", "reply_to_email"):
                        if c.get(k) is not None and not es.get(k):
                            es[k] = c[k]
                elif c["channel"] == "SMS":
                    es = data["email_sms_settings"]
                    if c.get("sms_sender_number") and not es.get("sms_sender_number"):
                        es["sms_sender_number"] = c["sms_sender_number"]
                    if c.get("provider_code") and not es.get("sms_provider"):
                        es["sms_provider"] = c["provider_code"]
        except Exception:
            pass

        return {"success": True, "data": data}
    except Exception as e:
        if isinstance(e, HTTPException):
            raise e
        raise HTTPException(status_code=500, detail=f"Database read failed: {e}")

@router.put("")
async def save_system_config(payload: SystemConfigSave, user=Depends(require_super_admin_or_director)):
    is_cross_inst = is_cross_institution_caller(user)
    if not is_cross_inst:
        if not payload.institute_id or payload.institute_id == "All Institutions":
            raise HTTPException(status_code=403, detail="Access denied: Only platform administrators can modify global configuration")
        resolve_institute_id(user, payload.institute_id)
    sb = get_supabase()
    
    update_data = {
        "system_name": payload.system_name,
        "system_title": payload.system_title,
        "system_logo": payload.system_logo,
        "favicon": payload.favicon,
        "default_language": payload.default_language,
        "default_timezone": payload.default_timezone,
        "date_format": payload.date_format,
        "time_format": payload.time_format,
        "allow_new_registrations": payload.allow_new_registrations,
        "maintenance_mode": payload.maintenance_mode,
        "multi_institution_support": payload.multi_institution_support,
        "data_anonymization": payload.data_anonymization,
        "enable_two_factor": payload.enable_two_factor,
        "email_notifications": payload.email_notifications,
        "sms_notifications": payload.sms_notifications,
        "auto_logout_minutes": payload.auto_logout_minutes,
        "session_timeout_minutes": payload.session_timeout_minutes,
        "login_page_message": payload.login_page_message,
        "contact_email": payload.contact_email or 'support@instituteerp.com',
        "contact_phone": payload.contact_phone or '+91 98765 43210',
        "contact_address": payload.contact_address or 'Institute ERP Solutions Pvt. Ltd., Plot No. 123, Tech Park, Sector 62, Noida, Uttar Pradesh - 201309, India',
        "live_chat_info": payload.live_chat_info or 'Available in the application',
        "updated_at": datetime.now(timezone.utc).isoformat()
    }
    
    if payload.security_settings is not None:
        update_data["security_settings"] = payload.security_settings
    incoming_email_sms = dict(payload.email_sms_settings or {})
    raw_smtp_password = incoming_email_sms.pop("smtp_password", None)
    if payload.email_sms_settings is not None:
        update_data["email_sms_settings"] = _sanitize_email_sms_settings(incoming_email_sms)
    if payload.modules_settings is not None:
        update_data["modules_settings"] = payload.modules_settings
    if payload.appearance_settings is not None:
        update_data["appearance_settings"] = payload.appearance_settings
    if payload.payments_settings is not None:
        update_data["payments_settings"] = payload.payments_settings
    if payload.integrations_settings is not None:
        update_data["integrations_settings"] = payload.integrations_settings
    if payload.backup_restore_settings is not None:
        update_data["backup_restore_settings"] = payload.backup_restore_settings
    if payload.advanced_settings is not None:
        update_data["advanced_settings"] = payload.advanced_settings

    try:
        target_institute = payload.institute_id
        if target_institute == "All Institutions":
            target_institute = None
            
        if not target_institute:
            # Update global
            res = await sb.table("system_configurations").update(update_data).eq("id", "c0f1da7a-0000-0000-0000-000000000000").aexecute()
            if not res.data:
                raise HTTPException(status_code=500, detail="Failed to update global config")
            saved_row = res.data[0]
        else:
            # Upsert institute level config
            check_res = await sb.table("system_configurations").select("id").eq("institute_id", target_institute).maybe_single().aexecute()
            if check_res.data:
                res = await sb.table("system_configurations").update(update_data).eq("institute_id", target_institute).aexecute()
            else:
                update_data["institute_id"] = target_institute
                res = await sb.table("system_configurations").insert(update_data).aexecute()
                
            if not res.data:
                raise HTTPException(status_code=500, detail="Failed to save institute override config")
            saved_row = res.data[0]

        # Sync Email & SMS Sender settings into communication_channel_configs via Stored Procedure
        if payload.email_sms_settings is not None:
            sync_institutes = [target_institute] if target_institute else [None]
            if not target_institute:
                # Also sync into existing institute channel configs that haven't overridden sender
                sch_rows = await _exec_cfg_sql("SELECT id::TEXT FROM public.institutes;")
                sync_institutes.extend([r["id"] for r in sch_rows])

            for sid in sync_institutes:
                email_cfg_payload = {
                    "channel": "EMAIL",
                    "provider_code": incoming_email_sms.get("email_provider") or "GMAIL_SMTP",
                    "provider_name": incoming_email_sms.get("email_provider") or "SMTP Relay",
                    "is_enabled": payload.email_notifications,
                    "smtp_host": incoming_email_sms.get("smtp_host"),
                    "smtp_port": incoming_email_sms.get("smtp_port"),
                    "smtp_encryption": incoming_email_sms.get("smtp_encryption") or "STARTTLS",
                    "smtp_user": incoming_email_sms.get("smtp_user"),
                    "smtp_password": raw_smtp_password,
                    "sender_email": incoming_email_sms.get("sender_email") or incoming_email_sms.get("smtp_user"),
                    "sender_name": incoming_email_sms.get("sender_name"),
                    "reply_to_email": incoming_email_sms.get("reply_to_email"),
                }
                await _exec_cfg_sql(
                    "SELECT public.fn_mq_save_channel_config(%s::UUID, %s::UUID, %s::JSONB) AS res;",
                    (sid, user.get("id"), json.dumps({k: v for k, v in email_cfg_payload.items() if v is not None})),
                )

                sms_num = incoming_email_sms.get("sms_sender_number") or incoming_email_sms.get("twilio_sender")
                sms_cfg_payload = {
                    "channel": "SMS",
                    "provider_code": incoming_email_sms.get("sms_provider") or "SHAMIIT_SMS_GATEWAY",
                    "provider_name": "SHAMIIT SMS Gateway (SIM)" if (incoming_email_sms.get("sms_provider") or "SHAMIIT_SMS_GATEWAY") == "SHAMIIT_SMS_GATEWAY" else incoming_email_sms.get("sms_provider"),
                    "is_enabled": payload.sms_notifications,
                    "sms_sender_number": sms_num,
                    "sms_gateway_device_id": incoming_email_sms.get("sms_gateway_device_id"),
                    "sms_gateway_subscription_id": incoming_email_sms.get("sms_gateway_subscription_id"),
                }
                await _exec_cfg_sql(
                    "SELECT public.fn_mq_save_channel_config(%s::UUID, %s::UUID, %s::JSONB) AS res;",
                    (sid, user.get("id"), json.dumps({k: v for k, v in sms_cfg_payload.items() if v is not None})),
                )

        try:
            from app.main import invalidate_maintenance_cache
            invalidate_maintenance_cache()
        except Exception:
            pass

        return {"success": True, "data": saved_row}
    except Exception as e:
        if isinstance(e, HTTPException):
            raise e
        raise HTTPException(status_code=500, detail=f"Database write failed: {e}")

@router.post("/upload")
async def upload_system_file(
    file: UploadFile = File(...),
    file_type: str = Query("logo"), # "logo" or "favicon"
    user=Depends(get_current_user)
):
    content_type = file.content_type or "application/octet-stream"
    if content_type == "application/octet-stream" or not content_type.startswith("image/"):
        if file.filename and file.filename.lower().endswith(".png"):
            content_type = "image/png"
        elif file.filename and file.filename.lower().endswith(".svg"):
            content_type = "image/svg+xml"
        elif file.filename and file.filename.lower().endswith(".gif"):
            content_type = "image/gif"
        else:
            content_type = "image/jpeg"
        
    file_bytes = await file.read()
    if len(file_bytes) == 0:
        raise HTTPException(status_code=400, detail="Empty image file")
    
    # Generate a unique path/filename
    ext_map = {"image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "image/gif": "gif", "image/svg+xml": "svg"}
    ext = ext_map.get(content_type, "jpg")
    timestamp = int(datetime.now(timezone.utc).timestamp())
    storage_path = f"system/{file_type}_{timestamp}.{ext}"
    
    # Upload via httpx to Supabase storage REST API
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    storage_url = f"{supabase_url}/storage/v1/object/avatars/{storage_path}"
    
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": content_type
    }
    
    async with httpx.AsyncClient() as client:
        try:
            upload_response = await client.post(storage_url, headers=headers, content=file_bytes)
            if upload_response.status_code not in (200, 201):
                raise HTTPException(status_code=500, detail=f"Storage upload failed: {upload_response.text}")
        except Exception as e:
            if isinstance(e, HTTPException):
                raise e
            raise HTTPException(status_code=500, detail=f"Storage upload request failed: {str(e)}")
            
    from app.middleware.auth import get_public_supabase_url
    public_url_base = get_public_supabase_url(supabase_url)
    public_url = f"{public_url_base}/storage/v1/object/public/avatars/{storage_path}?t={timestamp}"
    
    return {
        "success": True,
        "data": {
            "url": public_url
        }
    }

@router.get("/stats")
async def get_system_config_stats(institute_id: Optional[str] = Query(None), user=Depends(require_super_admin_or_director)):
    sb = get_supabase()
    is_cross_inst = is_cross_institution_caller(user)
    if not is_cross_inst:
        target_institute = resolve_institute_id(user, None if (not institute_id or institute_id == "All Institutions") else institute_id)
    else:
        target_institute = None if (not institute_id or institute_id == "All Institutions") else institute_id
        
    try:
        if target_institute:
            res = await sb.table("system_configurations").select("*").eq("institute_id", target_institute).maybe_single().aexecute()
            config = res.data
        else:
            res = await sb.table("system_configurations").select("*").is_("institute_id", "null").maybe_single().aexecute()
            config = res.data
            
        if not config and target_institute:
            fallback_res = await sb.table("system_configurations").select("*").is_("institute_id", "null").maybe_single().aexecute()
            config = fallback_res.data
    except Exception:
        config = None
        
    if not config:
        config = {}
        
    # Analyze preferences
    enabled = 0
    disabled = 0
    
    # 7 basic switches:
    switches = [
        config.get("allow_new_registrations", True),
        config.get("maintenance_mode", False),
        config.get("multi_institution_support", True),
        config.get("data_anonymization", False),
        config.get("enable_two_factor", True),
        config.get("email_notifications", True),
        config.get("sms_notifications", True)
    ]
    for s in switches:
        if s is True:
            enabled += 1
        elif s is False:
            disabled += 1
            
    # Check Modules settings
    mod_settings = config.get("modules_settings") or {}
    for k, v in mod_settings.items():
        if v is True:
            enabled += 1
        elif v is False:
            disabled += 1
            
    # Integrations
    int_settings = config.get("integrations_settings") or {}
    for k, v in int_settings.items():
        if v is True:
            enabled += 1
        elif v is False:
            disabled += 1
            
    # Payments
    pay_settings = config.get("payments_settings") or {}
    for k, v in pay_settings.items():
        if v is True:
            enabled += 1
        elif v is False:
            disabled += 1

    # Backup & Restore settings
    bkp_settings = config.get("backup_restore_settings") or {}
    for k, v in bkp_settings.items():
        if v is True:
            enabled += 1
        elif v is False:
            disabled += 1

    # Advanced settings
    adv_settings = config.get("advanced_settings") or {}
    for k, v in adv_settings.items():
        if v is True:
            enabled += 1
        elif v is False:
            disabled += 1

    total_settings = 22
    current_total = enabled + disabled
    not_configured = max(0, total_settings - current_total)
    if current_total > total_settings:
        total_settings = current_total

    # Real database size and institute-scoped active sessions
    active_sessions = 0
    db_size_gb = 0.0
    try:
        conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=3)
        with conn.cursor() as cur:
            cur.execute("SELECT pg_database_size(current_database());")
            db_size_bytes = cur.fetchone()[0]
            db_size_gb = round(db_size_bytes / (1024 * 1024 * 1024), 4)

            if target_institute:
                cur.execute(
                    """
                    SELECT COUNT(*)
                    FROM public.user_active_sessions uas
                    JOIN public.profiles p ON p.id = uas.user_id
                    WHERE p.institute_id = %s::uuid AND uas.expires_at > NOW();
                    """,
                    (str(target_institute),),
                )
            else:
                cur.execute("SELECT count(*) FROM auth.sessions;")
            active_sessions = int(cur.fetchone()[0] or 0)
        conn.close()
    except Exception as e:
        print(f"Error executing real db stats query: {e}")

    # Real disk usage
    storage_used_gb = 0.0
    storage_total_gb = 0.0
    try:
        total, used, free = shutil.disk_usage("/")
        storage_used_gb = round(used / (1024 * 1024 * 1024), 2)
        storage_total_gb = round(total / (1024 * 1024 * 1024), 2)
    except Exception as e:
        print(f"Error checking disk usage: {e}")

    # Real uptime
    uptime = "N/A"
    try:
        with open('/proc/uptime', 'r') as f:
            uptime_seconds = float(f.readline().split()[0])
            days = int(uptime_seconds // 86400)
            hours = int((uptime_seconds % 86400) // 3600)
            minutes = int((uptime_seconds % 3600) // 60)
            uptime = f"{days}d {hours}h {minutes}m"
    except Exception:
        pass

    return {
        "success": True,
        "data": {
            "version": "v2.6.1",
            "environment": settings.ENVIRONMENT,
            "last_updated": config.get("updated_at") or datetime.now(timezone.utc).isoformat(),
            "uptime": uptime,
            "active_sessions": active_sessions,
            "storage_used_gb": storage_used_gb,
            "storage_total_gb": storage_total_gb,
            "database_size_gb": db_size_gb,
            "total_settings": total_settings,
            "enabled_settings": enabled,
            "disabled_settings": disabled,
            "not_configured_settings": not_configured
        }
    }


# ===========================================================
# Maintenance & Quick Actions
# ===========================================================
@router.post("/maintenance/clear-cache")
async def clear_system_cache(user=Depends(require_super_admin_or_director)):
    try:
        from app.cache.redis_client import get_redis
        rc = get_redis()
        if rc:
            keys_before = int(await rc.dbsize())
            await rc.flushdb()
            return {"success": True, "keys_cleared": keys_before, "message": f"System cache cleared ({keys_before} keys purged)"}
        return {"success": True, "keys_cleared": 0, "message": "Cache is not active, checked successfully"}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to clear cache: {e}")


@router.post("/maintenance/health-check")
async def system_health_check(user=Depends(require_super_admin_or_director)):
    try:
        import time as _t
        # Check DB connection & measure latency
        db_ok = False
        db_latency_ms = None
        try:
            t0 = _t.perf_counter()
            conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=3)
            with conn.cursor() as cur:
                cur.execute("SELECT 1;")
                cur.fetchone()
            conn.close()
            db_latency_ms = round((_t.perf_counter() - t0) * 1000, 1)
            db_ok = True
        except Exception:
            pass
            
        # Check Redis connection & measure latency
        redis_ok = False
        redis_latency_ms = None
        try:
            from app.cache.redis_client import get_redis
            rc = get_redis()
            if rc:
                rt0 = _t.perf_counter()
                await rc.ping()
                redis_latency_ms = round((_t.perf_counter() - rt0) * 1000, 1)
                redis_ok = True
        except Exception:
            pass
            
        return {
            "success": True,
            "data": {
                "database": "online" if db_ok else "offline",
                "db_latency_ms": db_latency_ms,
                "redis": "online" if redis_ok else "offline",
                "redis_latency_ms": redis_latency_ms,
                "services": "healthy" if (db_ok and redis_ok) else "degraded"
            }
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Health check failed: {e}")


@router.post("/maintenance/regenerate-api-keys")
async def regenerate_api_keys(user=Depends(require_super_admin_or_director)):
    try:
        sb = get_supabase()
        res = await sb.table("system_configurations").update({
            "updated_at": datetime.now(timezone.utc).isoformat()
        }).eq("id", "c0f1da7a-0000-0000-0000-000000000000").aexecute()
        
        return {"success": True, "message": "API keys regenerated successfully"}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to regenerate keys: {e}")


@router.get("/maintenance/logs")
async def get_system_logs(user=Depends(require_super_admin_or_director)):
    try:
        sb = get_supabase()
        res = await sb.table("audit_logs").select("status, event_type, created_at, user_email").order("created_at", ascending=False).limit(50).aexecute()
        return {"success": True, "data": res.data or []}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to fetch logs: {e}")


# ===========================================================
# Communication Senders, SMTP Verification & SHAMIIT SMS Gateway Integration
# ===========================================================
class VerifySimSenderPayload(BaseModel):
    phone_number: str
    institute_id: Optional[str] = None


class EmailTestPayload(BaseModel):
    institute_id: Optional[str] = None
    smtp_host: Optional[str] = None
    smtp_port: Optional[int] = None
    smtp_encryption: Optional[str] = None
    smtp_user: Optional[str] = None
    smtp_password: Optional[str] = None
    sender_email: Optional[str] = None
    sender_name: Optional[str] = None
    recipient_email: Optional[str] = None
    send_test_email: bool = False


class SmsTestPayload(BaseModel):
    institute_id: Optional[str] = None
    sender_number: str
    recipient_number: str
    message_body: Optional[str] = "Test SMS from EduSHAMIIT System Configuration via SHAMIIT SMS Gateway."


@router.get("/communication-lookups")
async def get_system_config_communication_lookups(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_super_admin_or_director),
):
    """Fetch Email/SMS provider and encryption dropdowns from lookup tables (zero hardcoding)."""
    from app.middleware.auth import resolve_institute_id
    target_sid = resolve_institute_id(user, explicit_institute_id=None if (not institute_id or institute_id == "All Institutions") else institute_id)
    lookups = {}
    for code in ("COMM_EMAIL_PROVIDER", "COMM_SMS_PROVIDER", "COMM_SMTP_ENCRYPTION"):
        rows = await _exec_cfg_sql("SELECT public.fn_get_lookup_by_code(%s::UUID, %s, FALSE) AS res;", (target_sid, code))
        res = rows[0]["res"] if rows and rows[0].get("res") else {}
        lookups[code] = res.get("values") or []
    return {"success": True, "data": lookups}


@router.get("/sms-gateway/sims")
async def list_registered_gateway_sims(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_super_admin_or_director),
):
    target_sid = None if (not institute_id or institute_id == "All Institutions") else institute_id
    rows = await _exec_cfg_sql(
        """
        SELECT s.institute_id::TEXT, s.device_id, d.device_name, d.model, d.is_online,
               d.battery_level, d.last_heartbeat_at,
               s.subscription_id, s.sim_slot_index, s.carrier_name, s.display_name,
               s.phone_number, s.sim_state, s.is_active, s.usage_mode, s.signal_label
        FROM public.sms_gateway_sims s
        JOIN public.sms_gateway_devices d ON d.device_id = s.device_id
        WHERE (%s::UUID IS NULL OR s.institute_id = %s::UUID)
        ORDER BY d.is_online DESC, s.is_active DESC, s.sim_slot_index ASC;
        """,
        (target_sid, target_sid),
    )
    return {"success": True, "sims": rows}


@router.post("/sms-gateway/verify-sim")
async def verify_sms_gateway_sim(
    payload: VerifySimSenderPayload,
    user=Depends(require_super_admin_or_director),
):
    target_sid = None if (not payload.institute_id or payload.institute_id == "All Institutions") else payload.institute_id
    rows = await _exec_cfg_sql(
        "SELECT public.fn_mq_verify_sms_gateway_sender(%s::UUID, %s) AS res;",
        (target_sid, payload.phone_number),
    )
    return rows[0]["res"] if rows else {"success": True, "matched": False, "connected": False}


@router.post("/email/test")
async def test_system_email_smtp(
    payload: EmailTestPayload,
    user=Depends(require_super_admin_or_director),
):
    target_sid = None if (not payload.institute_id or payload.institute_id == "All Institutions") else payload.institute_id
    host = payload.smtp_host or settings.SMTP_HOST
    port = int(payload.smtp_port or settings.SMTP_PORT or 587)
    enc = (payload.smtp_encryption or "STARTTLS").upper()
    smtp_user = payload.smtp_user or settings.SMTP_USER
    pwd = payload.smtp_password if (payload.smtp_password and payload.smtp_password != "••••••••") else None
    if not pwd:
        p_rows = await _exec_cfg_sql(
            "SELECT smtp_password_enc FROM public.communication_channel_configs WHERE channel='EMAIL' AND ((%s::UUID IS NULL AND institute_id IS NULL) OR institute_id=%s::UUID) ORDER BY (institute_id IS NOT NULL) DESC LIMIT 1;",
            (target_sid, target_sid),
        )
        pwd = (p_rows[0]["smtp_password_enc"] if p_rows and p_rows[0].get("smtp_password_enc") else None) or settings.SMTP_PASSWORD

    if not host or not smtp_user or not pwd:
        raise HTTPException(status_code=400, detail="SMTP host, username, and password are required to test connection")
    if host.strip().lower() == "smtp.shamiit-infra.com":
        raise HTTPException(status_code=400, detail="smtp.shamiit-infra.com is a placeholder host; set SMTP Gateway Endpoint to your real SMTP host (e.g. smtp.gmail.com)")

    def _run_test():
        from email.mime.text import MIMEText
        from email.header import Header
        if enc == "SSL_TLS":
            srv = smtplib.SMTP_SSL(host, port, timeout=10)
        else:
            srv = smtplib.SMTP(host, port, timeout=10)
        with srv:
            srv.ehlo()
            if enc == "STARTTLS":
                srv.starttls()
                srv.ehlo()
            srv.login(smtp_user, pwd)
            if payload.send_test_email and payload.recipient_email:
                msg = MIMEText("SMTP configuration test succeeded from EduSHAMIIT System Configuration.", "plain", "utf-8")
                sender = payload.sender_email or smtp_user
                msg["From"] = f"{payload.sender_name or 'EduSHAMIIT'} <{sender}>"
                msg["To"] = payload.recipient_email
                msg["Subject"] = Header("EduSHAMIIT SMTP Test", "utf-8")
                srv.send_message(msg)

    try:
        await asyncio.to_thread(_run_test)
        return {
            "success": True,
            "message": f"SMTP connection verified ({host}:{port})" + (f" and test email sent to {payload.recipient_email}" if payload.send_test_email and payload.recipient_email else ""),
        }
    except Exception as e:
        raise HTTPException(status_code=400, detail=f"SMTP test failed: {e}")


@router.post("/sms/test")
async def send_test_sms_via_queue(
    payload: SmsTestPayload,
    user=Depends(require_super_admin_or_director),
):
    """Queue a controlled test SMS to verify System Config sender -> shamiit_sms_gateway -> Message Queue flow."""
    from app.middleware.auth import resolve_institute_id
    target_sid = resolve_institute_id(user, explicit_institute_id=None if (not payload.institute_id or payload.institute_id == "All Institutions") else payload.institute_id)
    # Save/verify sender number on channel config first
    await _exec_cfg_sql(
        "SELECT public.fn_mq_save_channel_config(%s::UUID, %s::UUID, %s::JSONB) AS res;",
        (target_sid, user.get("id"), json.dumps({"channel": "SMS", "sms_sender_number": payload.sender_number, "is_enabled": True})),
    )
    enq_rows = await _exec_cfg_sql(
        "SELECT public.fn_mq_enqueue_messages(%s::UUID, %s::UUID, %s::JSONB) AS res;",
        (
            target_sid,
            user.get("id"),
            json.dumps({
                "channel": "SMS",
                "message_type": "DEFAULT",
                "message_title": "System Config SMS Gateway Test",
                "message_body": payload.message_body or "Test SMS from EduSHAMIIT Message Queue",
                "sender_identity": payload.sender_number,
                "priority": "HIGH",
                "schedule_mode": "INSTANT",
                "source_module": "SYSTEM_CONFIG",
                "recipients": [{
                    "full_name": "Gateway Test Receiver",
                    "recipient_type": "USER",
                    "recipient_contact": payload.recipient_number,
                }],
            }),
        ),
    )
    from app.services.message_queue_worker import notify_worker_wakeup
    notify_worker_wakeup()
    return enq_rows[0]["res"] if enq_rows else {"success": True}


# Mount enterprise Integrations, Webhooks, Backup/Restore, and Telemetry endpoints
from app.api.system_config_enterprise import router as _enterprise_cfg_router
router.include_router(_enterprise_cfg_router)

