from fastapi import FastAPI, Request, WebSocket
from fastapi.middleware.cors import CORSMiddleware
from contextlib import asynccontextmanager
from typing import Any, Dict, Optional
import os
import json
import logging
import re
import time
import asyncio
import uuid as _uuid_mod

from app.api import auth, student, teacher, shared, chat, voice, image, iot, rag, payments, finance, students_admin, teachers_admin, documents, storage_profiles, calls, live_classes, whiteboards, broadcasts, superadmin, audit_logs, tickets, announcements, system_config, insights, contact, alerts, transport, gis, calendar, notices, lookups, classes, attendance, library, recruitment, onboarding, hr_documents, hr_training, hr_overview, hostel, visitors, payments_management, inventory, exams, exam_review, campus, space_booking, maintenance, safety_compliance, device_management, work_management, payment_bridge, departments, sms_gateway, leaderboard_xp, leaderboard_xp_modules, results_assessment, results_assessment_ops, reports_templates, bulk_onboarding, message_queue, lms, live_chat, public_domains, internal_hub_webhooks, institute_public_website, institute_admissions_public, institute_website_cms
from app.platform.router import router as platform_router


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Application lifespan manager."""
    print("EduSHAMIIT API starting up...")
    print("AI Assistant: Shami (Reloaded)")
    
    # Synchronize Supabase Vault secrets into environment variables and start scheduler
    try:
        from app.services.supabase_client import start_vault_sync_scheduler
        import asyncio
        asyncio.create_task(start_vault_sync_scheduler(120))
    except Exception as e:
        print(f"[Lifespan] Failed to start vault sync scheduler: {e}", flush=True)

    from app.services.db_pool import try_acquire_worker_leader, exec_sql_sync
    try:
        exec_sql_sync(
            """
            UPDATE auth.users
            SET confirmation_token = COALESCE(confirmation_token, ''),
                email_change = COALESCE(email_change, ''),
                email_change_token_new = COALESCE(email_change_token_new, ''),
                recovery_token = COALESCE(recovery_token, '')
            WHERE confirmation_token IS NULL
               OR email_change IS NULL
               OR email_change_token_new IS NULL
               OR recovery_token IS NULL;
            """,
            fetch=False,
        )
    except Exception as _auth_fix_err:
        print(f"[Lifespan] auth.users NULL-string check skipped: {_auth_fix_err}", flush=True)
    is_bg_leader = try_acquire_worker_leader("edushamiit_bg_worker")

    if is_bg_leader:
        try:
            from app.services.minio_client import minio_client, cleanup_orphaned_recordings_from_storage
            import asyncio
            asyncio.create_task(asyncio.to_thread(minio_client.ensure_bucket_and_public_policy))

            # Run orphaned recordings cleanup asynchronously in background at startup
            asyncio.create_task(cleanup_orphaned_recordings_from_storage())

            # Run expired exams auto-submit scheduler task
            from app.services.exam_cleanup import start_exam_cleanup_scheduler
            asyncio.create_task(start_exam_cleanup_scheduler(60))
        except Exception as e:
            print(f"[MinIO] Bucket initialization/cleanup/scheduler failed: {e}")

        # Start Enterprise Message Queue Scheduler & Dispatch Workers
        try:
            from app.services.message_queue_worker import start_message_queue_workers
            await start_message_queue_workers()
            print("[MessageQueue] Workers and recurring scheduler started inside lifespan.", flush=True)
        except Exception as e:
            print(f"[MessageQueue] Startup failed: {e}", flush=True)

        # Start Institute Backup & Retention Scheduler
        try:
            from app.services.backup_restore_service import start_backup_scheduler
            asyncio.create_task(start_backup_scheduler(60))
        except Exception as e:
            print(f"[BackupScheduler] Startup failed: {e}", flush=True)

        # Sync custom tenant/partner domain map & start background operational loops inside lifespan
        try:
            from app.services.domain_service import sync_nginx_portal_map
            await sync_nginx_portal_map()
        except Exception as e:
            print(f"[DomainSync] Portal map init skipped: {e}", flush=True)

        try:
            from app.services.contact_sla_worker import start_contact_sla_worker
            await start_contact_sla_worker()
        except Exception as e:
            print(f"[Contact SLA Worker] Startup failed: {e}", flush=True)

        try:
            from app.services.reminder_worker import start_reminder_worker
            await start_reminder_worker(120)
        except Exception as e:
            print(f"[ReminderWorker] Startup skipped: {e}", flush=True)

        try:
            from app.services.notification_hub import start_notification_pg_notify_listener
            start_notification_pg_notify_listener()
        except Exception as e:
            print(f"[NotificationPGNotify] Startup skipped: {e}", flush=True)

        async def _archive_scheduler():
            while True:
                await asyncio.sleep(86400)
                try:
                    from app.services.supabase_client import get_supabase
                    sb = get_supabase()
                    await sb.rpc("archive_old_audit_logs", {"p_retention_days": 90}).aexecute()
                    print("[Auto Archive] Nightly audit log cleanup completed.", flush=True)
                except Exception as e:
                    print(f"[Auto Archive] Log cleanup skipped: {e}", flush=True)
                try:
                    from app.services.seo_disk_cache import cleanup_expired_snapshots, PUBLIC_CACHE_TTL_SECONDS
                    swept = cleanup_expired_snapshots(PUBLIC_CACHE_TTL_SECONDS)
                    if swept:
                        print(f"[SEOCache] Swept {swept} expired public snapshots (>24h).", flush=True)
                except Exception as e:
                    print(f"[SEOCache] Snapshot cleanup skipped: {e}", flush=True)

        async def _optimization_scheduler():
            while True:
                await asyncio.sleep(604800)
                try:
                    from app.services.supabase_client import get_supabase
                    sb = get_supabase()
                    await sb.rpc("optimize_database_bloat_and_stats").aexecute()
                    print("[Auto Optimization] Weekly database stats optimization completed.", flush=True)
                except Exception as e:
                    print(f"[Auto Optimization] Weekly optimization skipped: {e}", flush=True)

        async def _automation_rules_cron_scheduler():
            await asyncio.sleep(15)
            while True:
                try:
                    from app.api.device_management import execute_automation_cron
                    res = await execute_automation_cron()
                    if res.get("rules_triggered", 0) > 0:
                        print(f"[Automation Cron] Triggered {res['rules_triggered']} rules.", flush=True)
                except Exception as e:
                    print(f"[Automation Cron] Scheduler error: {e}", flush=True)
                await asyncio.sleep(60)

        async def _fee_invoices_cron_scheduler():
            await asyncio.sleep(20)
            while True:
                try:
                    from app.api.payments_management import process_due_fee_schedules_internal
                    res = await process_due_fee_schedules_internal()
                    if res.get("rules_processed_count", 0) > 0:
                        print(f"[Fee Invoice Scheduler] Processed {res['rules_processed_count']} due rules.", flush=True)
                except Exception as e:
                    print(f"[Fee Invoice Scheduler] Scheduler error: {e}", flush=True)
                await asyncio.sleep(120)

        async def _subscription_metering_dunning_scheduler():
            await asyncio.sleep(30)
            while True:
                try:
                    from app.services.db_pool import call_sp
                    res = await call_sp("fn_platform_run_subscription_metering_and_dunning", "", ())
                    if isinstance(res, dict) and (res.get("moved_to_grace", 0) > 0 or res.get("moved_to_expired", 0) > 0):
                        print(f"[Subscription Metering & Dunning] {res}", flush=True)
                except Exception as e:
                    print(f"[Subscription Metering & Dunning] Scheduler error: {e}", flush=True)
                await asyncio.sleep(21600)

        async def _documents_expiry_nightly_scheduler():
            from datetime import datetime, timedelta, timezone
            await asyncio.sleep(25)
            while True:
                try:
                    from app.api.documents import sweep_expired_documents_internal
                    res = await sweep_expired_documents_internal(None)
                    if res.get("trashed_count", 0) > 0:
                        print(f"[DocumentsExpiryScheduler] Auto-trashed {res['trashed_count']} expired document(s).", flush=True)
                except Exception as e:
                    print(f"[DocumentsExpiryScheduler] Sweep error: {e}", flush=True)
                ist = timezone(timedelta(hours=5, minutes=30))
                now_ist = datetime.now(ist)
                next_run = (now_ist + timedelta(days=1)).replace(hour=0, minute=5, second=0, microsecond=0)
                await asyncio.sleep(max(60.0, (next_run - now_ist).total_seconds()))

        async def _announcements_lifecycle_scheduler():
            await asyncio.sleep(10)
            while True:
                try:
                    from app.services.db_pool import call_sp
                    res = await call_sp("fn_platform_sync_announcement_lifecycle", "", ()) or {}
                    if isinstance(res, dict) and (res.get("published_count", 0) > 0 or res.get("expired_count", 0) > 0):
                        print(f"[AnnouncementsLifecycle] Synced: {res}", flush=True)
                    if isinstance(res, dict) and res.get("changed_public"):
                        try:
                            from app.services.seo_ssr_service import invalidate_seo_ssr_cache
                            await invalidate_seo_ssr_cache()
                        except Exception:
                            pass
                except Exception as e:
                    print(f"[AnnouncementsLifecycle] Scheduler error: {e}", flush=True)
                await asyncio.sleep(30)

        if os.environ.get("TESTING") != "1":
            asyncio.create_task(_archive_scheduler())
            asyncio.create_task(_optimization_scheduler())
            asyncio.create_task(_automation_rules_cron_scheduler())
            asyncio.create_task(_fee_invoices_cron_scheduler())
            asyncio.create_task(_subscription_metering_dunning_scheduler())
            asyncio.create_task(_documents_expiry_nightly_scheduler())
            asyncio.create_task(_announcements_lifecycle_scheduler())
    else:
        print("[Lifespan] Standby worker: singleton background schedulers handled by leader worker.", flush=True)
    _log_flusher_task = None
    _infra_push_task = None
    _mem_trim_task = None
    if os.environ.get("TESTING") != "1":
        _log_flusher_task = asyncio.create_task(_api_log_flusher_loop())
        _mem_trim_task = asyncio.create_task(_memory_trim_loop())
        try:
            from app.services.realtime_bus import realtime_bus
            realtime_bus.register_cache_invalidator(_on_realtime_cache_invalidate)
            realtime_bus.ensure_listener()
        except Exception as e:
            print(f"[RealtimeBus] Startup skipped: {e}", flush=True)
        try:
            from app.platform.infra_telemetry import start_infra_realtime_publisher
            _infra_push_task = start_infra_realtime_publisher()
        except Exception as e:
            print(f"[InfraRealtime] Publisher skipped: {e}", flush=True)
    yield
    if _infra_push_task is not None:
        _infra_push_task.cancel()
    if _log_flusher_task is not None:
        _log_flusher_task.cancel()
    if _mem_trim_task is not None:
        _mem_trim_task.cancel()
    try:
        from app.services.realtime_bus import realtime_bus
        await realtime_bus.stop_listener()
    except Exception:
        pass
    await _flush_api_log_batch(drain=True)
    print("EduSHAMIIT API shutting down...")


app = FastAPI(
    title="EduSHAMIIT API",
    description="Backend for EduSHAMIIT Academic App - Shami Innovation and Technologies LLP",
    version="1.0.0",
    lifespan=lifespan,
)


_SUPABASE_LOGGING_DISABLED_UNTIL = 0.0
_API_LOG_QUEUE: asyncio.Queue = asyncio.Queue(maxsize=2000)


def _safe_uuid_or_none(val: Optional[str]) -> Optional[str]:
    if not val:
        return None
    try:
        import uuid as _uuid_mod
        return str(_uuid_mod.UUID(str(val).strip()))
    except Exception:
        return None


_API_LOG_REDIS_KEY = "api:log:buffer"
_API_LOG_POP_LUA = """
local items = redis.call('LRANGE', KEYS[1], 0, tonumber(ARGV[1]) - 1)
if #items > 0 then
    redis.call('LTRIM', KEYS[1], tonumber(ARGV[1]), -1)
end
return items
"""


def _row_to_log_dict(item: Any) -> Dict[str, Any]:
    if isinstance(item, dict):
        return item
    if isinstance(item, str):
        try:
            parsed = json.loads(item)
            if isinstance(parsed, dict):
                return parsed
        except Exception:
            pass
    if isinstance(item, (tuple, list)) and len(item) >= 5:
        return {
            "path": item[0],
            "method": item[1],
            "status_code": item[2],
            "response_time_ms": item[3],
            "ip_address": item[4],
            "user_id": item[5] if len(item) > 5 else None,
            "partner_id": item[6] if len(item) > 6 else None,
            "institute_id": item[7] if len(item) > 7 else None,
            "request_host": item[-1] if len(item) > 10 else None,
        }
    return {}


async def _flush_api_log_batch(drain: bool = False) -> None:
    global _SUPABASE_LOGGING_DISABLED_UNTIL
    if os.environ.get("TESTING") == "1" or time.time() < _SUPABASE_LOGGING_DISABLED_UNTIL:
        while drain and not _API_LOG_QUEUE.empty():
            try:
                _API_LOG_QUEUE.get_nowait()
            except asyncio.QueueEmpty:
                break
        return

    batch: list[Dict[str, Any]] = []
    limit = 2000 if drain else 500
    while len(batch) < limit:
        try:
            d = _row_to_log_dict(_API_LOG_QUEUE.get_nowait())
            if d:
                batch.append(d)
        except asyncio.QueueEmpty:
            break

    try:
        from app.cache.redis_client import get_redis
        rc = get_redis()
        if rc is not None and len(batch) < limit:
            raw_items = await rc.eval(_API_LOG_POP_LUA, 1, _API_LOG_REDIS_KEY, limit - len(batch))
            for raw in (raw_items or []):
                d = _row_to_log_dict(raw)
                if d:
                    batch.append(d)
    except Exception:
        pass

    if not batch:
        return
    try:
        from app.services.db_pool import call_sp
        await call_sp("sp_batch_insert_api_request_logs", "%s::JSONB", (json.dumps(batch),))
    except Exception:
        try:
            from app.services.db_pool import exec_many
            tuple_batch = [
                (
                    d.get("path", "/")[:500],
                    d.get("method", "GET")[:16],
                    int(d.get("status_code") or 200),
                    float(d.get("response_time_ms") or 0.0),
                    d.get("ip_address", "unknown")[:128],
                    d.get("user_id"),
                    d.get("partner_id"),
                    d.get("institute_id"),
                    d.get("institute_id"),
                    d.get("user_id"),
                    d.get("institute_id"),
                    d.get("request_host"),
                )
                for d in batch
            ]
            await exec_many(
                """
                INSERT INTO public.api_request_logs (
                    path, method, status_code, response_time_ms, ip_address,
                    user_id, partner_id, institute_id, request_host
                )
                VALUES (
                    %s, %s, %s, %s, %s,
                    %s::uuid,
                    (
                        SELECT fp.id
                        FROM public.federated_partners fp
                        WHERE fp.id = COALESCE(
                            %s::uuid,
                            (SELECT i.partner_id FROM public.institutes i WHERE i.id = %s::uuid LIMIT 1),
                            (SELECT pu.partner_id FROM public.platform_users pu WHERE pu.id = %s::uuid LIMIT 1)
                        )
                        LIMIT 1
                    ),
                    (SELECT i.id FROM public.institutes i WHERE i.id = %s::uuid LIMIT 1),
                    %s
                );
                """,
                [
                    (r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[9], r[8], r[11])
                    for r in tuple_batch
                ],
            )
        except Exception:
            _SUPABASE_LOGGING_DISABLED_UNTIL = time.time() + 60


async def _api_log_flusher_loop() -> None:
    while True:
        try:
            await asyncio.sleep(5.0)
            await _flush_api_log_batch(drain=False)
        except asyncio.CancelledError:
            break
        except Exception:
            await asyncio.sleep(5.0)


def _trim_process_memory_sync() -> None:
    """Evict idle collab rooms, run GC, and return unused glibc heap pages to the OS."""
    try:
        import ctypes
        import gc
        import sys
        if "app.api.collab_editor" in sys.modules:
            sys.modules["app.api.collab_editor"].collab_hub.evict_idle_rooms()
        gc.collect()
        libc = ctypes.CDLL("libc.so.6")
        trim_fn = getattr(libc, "malloc_trim", None)
        if trim_fn is not None:
            trim_fn(0)
    except Exception:
        pass


async def _memory_trim_loop() -> None:
    while True:
        try:
            await asyncio.sleep(300)
            await asyncio.to_thread(_trim_process_memory_sync)
        except asyncio.CancelledError:
            break
        except Exception:
            await asyncio.sleep(300)


def enqueue_api_request_log(
    path: str,
    method: str,
    status_code: int,
    response_time_ms: float,
    ip_address: str,
    user_id: str = None,
    partner_id: str = None,
    institute_id: str = None,
    request_host: str = None,
):
    if os.environ.get("TESTING") == "1" or time.time() < _SUPABASE_LOGGING_DISABLED_UNTIL:
        return
    uid = _safe_uuid_or_none(user_id)
    pid = _safe_uuid_or_none(partner_id)
    iid = _safe_uuid_or_none(institute_id)
    host_clean = (str(request_host or "").strip().lower()[:255]) or None
    item_dict = {
        "path": str(path or "")[:500],
        "method": str(method or "GET")[:16],
        "status_code": int(status_code or 200),
        "response_time_ms": round(float(response_time_ms or 0.0), 2),
        "ip_address": str(ip_address or "unknown")[:128],
        "user_id": uid,
        "partner_id": pid,
        "institute_id": iid,
        "request_host": host_clean,
    }
    try:
        from app.cache.redis_client import get_redis
        rc = get_redis()
        if rc is not None:
            loop = asyncio.get_running_loop()
            loop.create_task(rc.rpush(_API_LOG_REDIS_KEY, json.dumps(item_dict)))
            return
    except Exception:
        pass
    try:
        _API_LOG_QUEUE.put_nowait(item_dict)
    except asyncio.QueueFull:
        pass


async def log_api_request_to_db(
    path: str,
    method: str,
    status_code: int,
    response_time_ms: float,
    ip_address: str,
    user_id: str = None,
    partner_id: str = None,
    institute_id: str = None,
    request_host: str = None,
):
    enqueue_api_request_log(
        path=path,
        method=method,
        status_code=status_code,
        response_time_ms=response_time_ms,
        ip_address=ip_address,
        user_id=user_id,
        partner_id=partner_id,
        institute_id=institute_id,
        request_host=request_host,
    )

_MAINT_CACHE = {"ts": 0.0, "global": False, "institutes": set()}

def invalidate_maintenance_cache():
    _MAINT_CACHE["ts"] = 0.0

async def _fetch_maintenance_flags():
    try:
        from app.services.db_pool import exec_sql
        rows = await exec_sql(
            "SELECT institute_id::text AS institute_id FROM public.system_configurations WHERE maintenance_mode = TRUE;"
        ) or []
        g_flag = False
        s_flags = set()
        for r in rows:
            sid = r.get("institute_id") if isinstance(r, dict) else None
            if sid is None:
                g_flag = True
            else:
                s_flags.add(str(sid))
        return g_flag, s_flags
    except Exception:
        return False, set()

@app.middleware("http")
async def api_gateway_logging_middleware(request: Request, call_next):
    path = request.url.path
    if not path.startswith("/api/"):
        return await call_next(request)

    if (
        path.startswith("/api/health")
        or path.startswith("/api/platform/api-gateway")
        or path.startswith("/api/platform/compat/admin-institutes/gateway")
    ):
        return await call_next(request)

    # Maintenance Mode Enforcement Gate (bypassed for auth, system-config, platform, health, and super_admin/platform_admin)
    if (
        not path.startswith("/api/auth")
        and not path.startswith("/api/admin/system-config")
        and not path.startswith("/api/platform")
        and not path.startswith("/api/public")
        and not path.startswith("/api/health")
    ):
        now_t = time.time()
        if now_t - _MAINT_CACHE["ts"] > 15.0:
            g_flag, s_flags = await _fetch_maintenance_flags()
            _MAINT_CACHE["global"] = g_flag
            _MAINT_CACHE["institutes"] = s_flags
            _MAINT_CACHE["ts"] = now_t
        req_sid = request.headers.get("X-Institute-Id") or ""
        in_maint = _MAINT_CACHE["global"] or (req_sid and req_sid in _MAINT_CACHE["institutes"])
        if in_maint:
            is_privileged = False
            try:
                auth_hdr = request.headers.get("Authorization") or ""
                if auth_hdr.startswith("Bearer "):
                    from jose import jwt as jose_jwt
                    from app.config import settings as _cfg
                    _sec = _cfg.SUPABASE_JWT_SECRET or _cfg.JWT_SECRET
                    claims = jose_jwt.decode(
                        auth_hdr[7:].strip(),
                        _sec,
                        algorithms=[_cfg.JWT_ALGORITHM or "HS256"],
                        options={"verify_aud": False},
                    )
                    role_claim = str((claims.get("app_metadata") or {}).get("role") or claims.get("role") or "").lower()
                    token_domain = str(claims.get("token_domain") or "").lower()
                    if _MAINT_CACHE["global"]:
                        if token_domain == "platform" or role_claim in ("platform_owner", "platform_admin"):
                            is_privileged = True
                    elif role_claim in ("super_admin", "platform_admin", "platform_owner", "director"):
                        is_privileged = True
            except Exception:
                is_privileged = False
            if not is_privileged:
                from starlette.responses import JSONResponse
                return JSONResponse(
                    status_code=503,
                    content={"detail": "Platform is currently undergoing scheduled maintenance. Please try again shortly."},
                )

    start_time = time.time()
    try:
        response = await call_next(request)
        status_code = response.status_code if hasattr(response, "status_code") else 200
        return response
    except Exception as e:
        from app.services.pg_error_mapper import translate_db_exception
        mapped = translate_db_exception(e)
        if mapped:
            status_code, detail = mapped
            from starlette.responses import JSONResponse
            return _with_cors_headers(
                request,
                JSONResponse(status_code=status_code, content={"success": False, "detail": detail}),
            )
        status_code = 500
        raise e
    finally:
        process_time = (time.time() - start_time) * 1000.0
        ip_address = request.client.host if request.client else "unknown"
        user_id = None
        partner_id = None
        institute_id = None
        request_host = None
        try:
            cached_user = getattr(request.state, "_auth_user", None)
            if cached_user:
                user_id = cached_user.get("id")
                partner_id = cached_user.get("partner_id")
                institute_id = cached_user.get("institute_id")
            if not user_id or not partner_id:
                auth_header = request.headers.get("Authorization") or ""
                if auth_header.startswith("Bearer "):
                    from jose import jwt as jose_jwt
                    claims = jose_jwt.get_unverified_claims(auth_header[7:].strip())
                    app_meta = claims.get("app_metadata") or {}
                    user_id = user_id or claims.get("sub")
                    partner_id = partner_id or claims.get("partner_id") or app_meta.get("partner_id")
                    institute_id = institute_id or claims.get("institute_id") or app_meta.get("institute_id")
            if not institute_id:
                hdr_inst = request.headers.get("X-Institute-Id") or ""
                if hdr_inst and hdr_inst.lower() not in ("all", "null", "none"):
                    institute_id = hdr_inst
            try:
                from app.services.domain_service import (
                    extract_request_hostname,
                    is_local_or_ip_host,
                    resolve_tenant_by_host,
                )
                req_host, _ = extract_request_hostname(request)
                request_host = req_host or request.headers.get("host")
                if not partner_id and req_host and not is_local_or_ip_host(req_host):
                    tenant_info = await resolve_tenant_by_host(req_host)
                    if tenant_info and not tenant_info.get("archived"):
                        if tenant_info.get("partner_id"):
                            partner_id = tenant_info.get("partner_id")
                        if not institute_id and tenant_info.get("institute_id"):
                            institute_id = tenant_info.get("institute_id")
            except Exception:
                pass
        except Exception:
            pass

        is_public_static_read = request.method in ("GET", "HEAD") and (
            path.startswith("/api/v1/public/")
            or path.startswith("/api/public/website")
            or path.startswith("/api/admin/system-config/public")
        )
        if not is_public_static_read:
            enqueue_api_request_log(
                path=path,
                method=request.method,
                status_code=status_code,
                response_time_ms=process_time,
                ip_address=ip_address,
                user_id=user_id,
                partner_id=partner_id,
                institute_id=institute_id,
                request_host=request_host,
            )

class AuditLoggingMiddleware:
    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        path = scope.get("path", "")
        if not path.startswith("/api/"):
            await self.app(scope, receive, send)
            return

        method = scope.get("method", "")
        if method == "OPTIONS":
            await self.app(scope, receive, send)
            return

        is_write = method in ("POST", "PUT", "PATCH", "DELETE")
        is_auth = any(p in path for p in ["login", "logout", "send-login-otp"])
        is_audit_action = is_write or is_auth or "export" in path or "backup" in path

        # Skip buffering binary multipart uploads in audit middleware to prevent memory pressure/timeouts
        headers_dict = {k.decode("latin-1").lower(): v.decode("latin-1") for k, v in (scope.get("headers") or [])}
        is_multipart = "multipart/form-data" in headers_dict.get("content-type", "").lower()
        if not is_audit_action or is_multipart:
            await self.app(scope, receive, send)
            return

        body_bytes = b""
        async def wrapped_receive():
            nonlocal body_bytes
            message = await receive()
            if message["type"] == "http.request":
                body = message.get("body", b"")
                if body:
                    body_bytes += body
            return message

        status_code = 200
        async def wrapped_send(message):
            nonlocal status_code
            if message["type"] == "http.response.start":
                status_code = message.get("status", 200)
            await send(message)

        try:
            await self.app(scope, wrapped_receive, wrapped_send)
        except Exception as e:
            status_code = 500
            raise e
        finally:
            request = Request(scope, wrapped_receive)
            
            body_json = {}
            if body_bytes:
                try:
                    body_json = json.loads(body_bytes.decode("utf-8"))
                except Exception:
                    body_json = {}

            from app.api.audit_logs import sanitize_body
            sanitized_body = sanitize_body(body_json) if body_json else {}

            ip_address = request.client.host if request.client else "unknown"
            user_agent = request.headers.get("user-agent", "unknown")

            user_id = None
            institute_id = None
            try:
                from app.middleware.auth import get_current_user_optional
                user = await get_current_user_optional(request)
                if user:
                    user_id = user.get("id")
                    institute_id = user.get("institute_id")
            except Exception:
                pass

            from app.api.audit_logs import log_audit_event_to_db
            asyncio.create_task(log_audit_event_to_db(
                institute_id=institute_id,
                user_id=user_id,
                ip_address=ip_address,
                user_agent=user_agent,
                path=path,
                method=method,
                status_code=status_code,
                body_json=sanitized_body
            ))

@app.middleware("http")
async def add_request_host_middleware(request: Request, call_next):
    proto = request.headers.get("X-Forwarded-Proto", request.url.scheme)
    host = request.headers.get("Host", request.url.netloc)
    host_str = f"{proto}://{host}"
    
    from app.middleware.auth import set_request_host, reset_request_host
    token = set_request_host(host_str)
    try:
        response = await call_next(request)
    finally:
        reset_request_host(token)
    return response

_MODULES_CACHE = {"data": [], "timestamp": 0}
_INSTITUTE_TOGGLES_CACHE = {} # {institute_id: (data, timestamp)}

def _on_realtime_cache_invalidate(scope: dict) -> None:
    """Clear worker-local L1 caches when another worker publishes cache.invalidate."""
    kind = str((scope or {}).get("kind") or "")
    if kind == "modules_all":
        _MODULES_CACHE["timestamp"] = 0
        _INSTITUTE_TOGGLES_CACHE.clear()
    elif kind == "institute_toggles":
        iid = str((scope or {}).get("institute_id") or "")
        if iid:
            _INSTITUTE_TOGGLES_CACHE.pop(iid, None)
    elif kind == "maintenance":
        _MAINT_CACHE["ts"] = 0.0


_APP_START_TS = time.time()
_METRICS = {
    "requests_total": 0,
    "requests_5xx": 0,
    "duration_ms_sum": 0.0,
    "in_flight": 0,
}


def _redact_query_tokens(query: str) -> str:
    if not query:
        return ""
    return re.sub(
        r"(?i)(token|secret|key|password|authorization|guest_secret)=([^&]+)",
        r"\1=REDACTED",
        query,
    )


@app.middleware("http")
async def observability_request_id_and_metrics_middleware(request: Request, call_next):
    request_id = (request.headers.get("X-Request-ID") or "").strip() or _uuid_mod.uuid4().hex[:16]
    start_ns = time.perf_counter_ns()
    _METRICS["in_flight"] += 1
    status_code = 500
    try:
        response = await call_next(request)
        status_code = getattr(response, "status_code", 200)
        response.headers["X-Request-ID"] = request_id
        return response
    finally:
        elapsed_ms = (time.perf_counter_ns() - start_ns) / 1_000_000.0
        _METRICS["in_flight"] = max(0, _METRICS["in_flight"] - 1)
        _METRICS["requests_total"] += 1
        _METRICS["duration_ms_sum"] += elapsed_ms
        if status_code >= 500:
            _METRICS["requests_5xx"] += 1
        if os.getenv("LOG_JSON_ACCESS", "0").strip() == "1":
            logging.getLogger("edushamiit.access").info(
                json.dumps(
                    {
                        "request_id": request_id,
                        "method": request.method,
                        "path": request.url.path,
                        "query": _redact_query_tokens(request.url.query),
                        "status": status_code,
                        "duration_ms": round(elapsed_ms, 2),
                    }
                )
            )

@app.middleware("http")
async def enforce_modules_middleware(request: Request, call_next):
    path = request.url.path
    if not path.startswith("/api/"):
        return await call_next(request)

    # Exclude open/unauthenticated endpoints, platform administration APIs, and modules config endpoints
    if any(
        p in path
        for p in [
            "/api/platform",
            "/api/v1/platform",
            "/api/public",
            "/api/internal",
            "/api/auth/login",
            "/api/auth/verify-mfa",
            "/api/auth/verify-login-otp",
            "/api/auth/logout",
            "/api/auth/refresh",
            "/api/auth/forgot-password",
            "/api/auth/reset-password",
            "/api/auth/send-otp",
            "/api/auth/verify-otp",
            "/health",
            "/api/admin/institutes/modules/all",
            "/api/contact/submit",
            "/api/contact/public",
            "/api/contact/track",
            "/api/contact/attachments",
            "/api/live-chat/public",
            "/api/live-chat/attachments",
            "/api/departments",
            "/api/v1/departments",
            "/api/webhooks/",
            "/api/v1/webhooks/",
        ]
    ):
        return await call_next(request)

    try:
        from app.services.supabase_client import get_supabase
        from fastapi.responses import JSONResponse
        
        now = time.time()
        global _MODULES_CACHE, _INSTITUTE_TOGGLES_CACHE

        # 1. Shared Redis + 30s L1 Cache for Modules Configuration
        if now - _MODULES_CACHE["timestamp"] < 30:
            modules = _MODULES_CACHE["data"]
        else:
            from app.cache.redis_client import get_json_key, set_json_key
            redis_mods = await get_json_key("edu:modules:global_v1")
            if isinstance(redis_mods, list):
                modules = redis_mods
                _MODULES_CACHE = {"data": modules, "timestamp": now}
            else:
                try:
                    sb = get_supabase()
                    modules_res = await sb.table("modules").select("id, endpoints, is_enabled").aexecute()
                    modules = modules_res.data or []
                    _MODULES_CACHE = {"data": modules, "timestamp": now}
                    await set_json_key("edu:modules:global_v1", modules, ttl=60)
                except Exception:
                    modules = []
                    _MODULES_CACHE = {"data": [], "timestamp": now - 25}

        # Find if global module is disabled
        disabled_endpoints = []
        for m in modules:
            if not m.get("is_enabled", True):
                endpoints = m.get("endpoints", [])
                if isinstance(endpoints, list):
                    disabled_endpoints.extend(endpoints)

        for pattern in disabled_endpoints:
            clean_pattern = pattern.rstrip("/")
            if path == clean_pattern or path.startswith(clean_pattern + "/"):
                return JSONResponse(
                    status_code=403,
                    content={"success": False, "detail": "Access Denied: This feature's module is currently disabled globally by Super Admin."}
                )

        # 2. High-Speed TTL In-Memory Cache for Institute Module Toggles (30-second TTL)
        if not hasattr(request.state, "_auth_user"):
            from app.middleware.auth import get_current_user_optional
            request.state._auth_user = await get_current_user_optional(request)
        user = request.state._auth_user
        if user and user.get("institute_id"):
            institute_id = user.get("institute_id")
            if institute_id in _INSTITUTE_TOGGLES_CACHE and (now - _INSTITUTE_TOGGLES_CACHE[institute_id][1] < 30):
                module_toggles = _INSTITUTE_TOGGLES_CACHE[institute_id][0]
            else:
                from app.cache.redis_client import get_json_key, set_json_key
                redis_toggles = await get_json_key(f"edu:inst_toggles_v1:{institute_id}")
                if isinstance(redis_toggles, dict):
                    module_toggles = redis_toggles
                    _INSTITUTE_TOGGLES_CACHE[institute_id] = (module_toggles, now)
                else:
                    try:
                        sb = get_supabase()
                        institute_res = await sb.table("institutes").select("module_toggles").eq("id", institute_id).single().aexecute()
                        institute_data = institute_res.data or {}
                        module_toggles = institute_data.get("module_toggles") or {}
                        _INSTITUTE_TOGGLES_CACHE[institute_id] = (module_toggles, now)
                        await set_json_key(f"edu:inst_toggles_v1:{institute_id}", module_toggles, ttl=60)
                    except Exception:
                        module_toggles = {}
                        _INSTITUTE_TOGGLES_CACHE[institute_id] = (module_toggles, now - 25)

            # Enforce institute subscription status & feature entitlements on backend API calls
            if str(user.get("role") or "").lower() not in ("super_admin", "superadmin", "platform_owner"):
                try:
                    from app.services.subscription_service import get_institute_entitlement
                    ent = await get_institute_entitlement(institute_id)
                    if not ent.get("allowed", True):
                        return JSONResponse(
                            status_code=403,
                            content={
                                "success": False,
                                "detail": f"Access Denied: Institute subscription is {ent.get('status', 'suspended')}.",
                            },
                        )
                    feat_map = ent.get("features") or {}
                    module_to_feature = {
                        "ai_chat": "feature.ai_chat",
                        "live_classes": "feature.live_classes",
                        "lms": "feature.lms",
                        "bus_tracking": "feature.fleet_gps",
                        "hostel_mgmt": "feature.hostel",
                        "hr_suite": "feature.hr_payroll",
                        "campus": "feature.iot_campus",
                        "payment_management": "feature.payment_bridge",
                    }
                    for m in modules:
                        mod_id = m.get("id")
                        fkey = module_to_feature.get(mod_id)
                        if fkey and isinstance(feat_map.get(fkey), dict) and feat_map[fkey].get("enabled") is False:
                            for pattern in (m.get("endpoints") or []):
                                clean_pattern = pattern.rstrip("/")
                                if path == clean_pattern or path.startswith(clean_pattern + "/"):
                                    return JSONResponse(
                                        status_code=403,
                                        content={
                                            "success": False,
                                            "detail": f"Subscription Upgrade Required: Feature '{fkey}' is not included in your plan.",
                                        },
                                    )
                except HTTPException:
                    raise
                except Exception as ent_err:
                    print(f"[EntitlementMiddleware] Entitlement verification error for {institute_id}: {ent_err}", flush=True)
                    if os.environ.get("TESTING") != "1":
                        return JSONResponse(
                            status_code=503,
                            content={"success": False, "detail": "Unable to verify institute subscription entitlements."},
                        )

            for m in modules:
                mod_id = m.get("id")
                if module_toggles.get(mod_id) is False:
                    endpoints = m.get("endpoints", [])
                    if isinstance(endpoints, list):
                        for pattern in endpoints:
                            clean_pattern = pattern.rstrip("/")
                            if path == clean_pattern or path.startswith(clean_pattern + "/"):
                                return JSONResponse(
                                    status_code=403,
                                    content={"success": False, "detail": "Access Denied: This feature is not enabled for your institute."}
                                )
    except Exception as e:
        print(f"Error in enforce_modules_middleware: {e}", flush=True)

    res_mod = await call_next(request)
    return res_mod


import re
import traceback
from fastapi import Request, HTTPException
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

_IS_PROD_ENV = (os.getenv("ENVIRONMENT") or "").strip().lower() == "production"
_CORS_ORIGIN_REGEX = re.compile(
    r"^https://([a-zA-Z0-9-]+\.)?shamiit\.com$"
    if _IS_PROD_ENV
    else r"^https?://(localhost|127\.0\.0\.1|10\.0\.2\.2|192\.168\.\d+\.\d+)(:\d+)?$|^https://([a-zA-Z0-9-]+\.)?shamiit\.com$"
)


def _is_dynamic_origin_allowed(origin: str | None) -> bool:
    if not origin:
        return False
    if _CORS_ORIGIN_REGEX.match(origin) or origin in _cors_origins:
        return True
    try:
        from app.services.domain_service import is_origin_allowed_by_domain_registry_sync
        return is_origin_allowed_by_domain_registry_sync(origin)
    except Exception:
        return False


def _with_cors_headers(request: Request, response: JSONResponse) -> JSONResponse:
    origin = request.headers.get("origin")
    if _is_dynamic_origin_allowed(origin):
        response.headers["Access-Control-Allow-Origin"] = origin
        response.headers["Access-Control-Allow-Credentials"] = "true"
        response.headers["Vary"] = "Origin"
    return response


class DynamicCustomDomainCorsMiddleware:
    """Allow registered custom institute domains in CORS dynamically without API restarts."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        headers_dict = {k.decode("latin1").lower(): v.decode("latin1") for k, v in (scope.get("headers") or [])}
        origin = headers_dict.get("origin")
        is_dynamic = bool(
            origin
            and not _CORS_ORIGIN_REGEX.match(origin)
            and origin not in _cors_origins
            and _is_dynamic_origin_allowed(origin)
        )
        if not is_dynamic:
            await self.app(scope, receive, send)
            return

        if scope.get("method") == "OPTIONS":
            req_headers = (
                headers_dict.get("access-control-request-headers")
                or "Authorization, Content-Type, X-Institute-Id, X-Org-ID, X-Tenant-Host, X-Support-Session-Id, X-Correlation-Id"
            )
            resp_headers = [
                (b"access-control-allow-origin", origin.encode("latin1")),
                (b"access-control-allow-credentials", b"true"),
                (b"access-control-allow-methods", b"GET, POST, PUT, PATCH, DELETE, OPTIONS"),
                (b"access-control-allow-headers", req_headers.encode("latin1")),
                (b"access-control-max-age", b"600"),
                (b"vary", b"Origin"),
                (b"content-length", b"0"),
            ]
            await send({"type": "http.response.start", "status": 204, "headers": resp_headers})
            await send({"type": "http.response.body", "body": b""})
            return

        async def wrapped_send(message):
            if message["type"] == "http.response.start":
                hdrs = list(message.get("headers") or [])
                existing = {k.lower() for k, _ in hdrs}
                if b"access-control-allow-origin" not in existing:
                    hdrs.append((b"access-control-allow-origin", origin.encode("latin1")))
                    hdrs.append((b"access-control-allow-credentials", b"true"))
                    hdrs.append((b"vary", b"Origin"))
                message = {**message, "headers": hdrs}
            await send(message)

        await self.app(scope, receive, wrapped_send)


@app.exception_handler(HTTPException)
async def http_exception_handler(request: Request, exc: HTTPException):
    status_code = exc.status_code
    detail = exc.detail
    if status_code == 500:
        from app.services.pg_error_mapper import translate_wrapped_http_detail
        mapped = translate_wrapped_http_detail(detail)
        if mapped:
            status_code, detail = mapped
    return _with_cors_headers(
        request,
        JSONResponse(
            status_code=status_code,
            content={"success": False, "detail": detail},
        ),
    )

@app.exception_handler(RequestValidationError)
async def validation_exception_handler(request: Request, exc: RequestValidationError):
    from pydantic import BaseModel as PydanticBaseModel, ValidationError as PydanticValidationError
    from fastapi.routing import APIRoute

    errors = exc.errors()

    # Detect if the error is a JSON decode / empty body error (no specific field path)
    is_json_decode = all(
        not [l for l in e.get("loc", []) if l != "body"]
        for e in errors
    ) and errors

    if is_json_decode:
        # Re-validate against the route's body model with an empty dict
        # so we can surface the actual missing required fields
        route = request.scope.get("route")
        if route and isinstance(route, APIRoute):
            for param in route.dependant.body_params:
                model_class = getattr(param.field_info, "annotation", None)
                if model_class is None:
                    model_class = param.annotation
                if isinstance(model_class, type) and issubclass(model_class, PydanticBaseModel):
                    try:
                        if hasattr(model_class, "model_validate"):
                            model_class.model_validate({})
                        else:
                            model_class(**{})
                    except PydanticValidationError as ve:
                        # Replace errors with the ones from empty-dict validation
                        errors = [
                            {
                                "type": e["type"],
                                "loc": ("body",) + tuple(e["loc"]),
                                "msg": e["msg"],
                                "input": e.get("input"),
                            }
                            for e in ve.errors()
                        ]
                break

    # Now format cleaned errors
    missing_fields = []
    other_errors = []

    for error in errors:
        loc_parts = [str(l) for l in error.get("loc", []) if l != "body"]
        field_path = ".".join(loc_parts)
        msg = error.get("msg", "")

        if not field_path:
            other_errors.append(f"Request Body: {msg}")
        elif "required" in msg.lower():
            missing_fields.append(field_path)
        else:
            other_errors.append(f"{field_path}: {msg}")

    detail_parts = []
    if missing_fields:
        detail_parts.append(f"Missing required fields: {', '.join(missing_fields)}")
    if other_errors:
        detail_parts.append("; ".join(other_errors))

    final_detail = " | ".join(detail_parts) if detail_parts else "Validation failed"

    return _with_cors_headers(
        request,
        JSONResponse(
            status_code=422,
            content={"success": False, "detail": final_detail},
        ),
    )

@app.exception_handler(Exception)
async def global_exception_handler(request: Request, exc: Exception):
    from app.services.pg_error_mapper import translate_db_exception
    mapped = translate_db_exception(exc)
    if mapped:
        status_code, detail = mapped
        return _with_cors_headers(
            request,
            JSONResponse(status_code=status_code, content={"success": False, "detail": detail}),
        )
    payload: dict = {"success": False, "detail": "Internal Server Error"}
    if os.getenv("DEBUG", "").lower() == "true" and os.getenv("ENVIRONMENT", "development").lower() != "production":
        payload["traceback"] = traceback.format_exc()
    return _with_cors_headers(request, JSONResponse(status_code=500, content=payload))

app.add_middleware(AuditLoggingMiddleware)

from fastapi.middleware.gzip import GZipMiddleware

app.add_middleware(GZipMiddleware, minimum_size=1000)

from starlette.middleware.base import BaseHTTPMiddleware
from app.middleware.ddos_shield import ddos_shield_dispatch

app.add_middleware(BaseHTTPMiddleware, dispatch=ddos_shield_dispatch)

_cors_origins_env = os.getenv("CORS_ALLOW_ORIGINS", "")
_cors_origins = [o.strip() for o in _cors_origins_env.split(",") if o.strip()] if _cors_origins_env else []

app.add_middleware(
    CORSMiddleware,
    allow_origins=_cors_origins,
    allow_origin_regex=_CORS_ORIGIN_REGEX.pattern,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
    expose_headers=["Retry-After", "X-DDoS-Shield"],
)
app.add_middleware(DynamicCustomDomainCorsMiddleware)


app.include_router(public_domains.router, prefix="/api", tags=["Public Tenant Domains"])
app.include_router(internal_hub_webhooks.router, prefix="/api", tags=["SHAMIIT Hub Webhooks"])
app.include_router(auth.router, prefix="/api/auth", tags=["Authentication"])
app.include_router(student.router, prefix="/api/student", tags=["Student"])
app.include_router(teacher.router, prefix="/api/teacher", tags=["Teacher"])
app.include_router(shared.router, prefix="/api", tags=["Shared"])
app.include_router(shared.router, prefix="/api/student", tags=["Student Shared"])
app.include_router(shared.router, prefix="/api/teacher", tags=["Teacher Shared"])
app.include_router(chat.router, prefix="/api/chat", tags=["AI Chat"])
app.include_router(chat.router, prefix="/api/v1/ai", tags=["AI Assistant v1"])
app.include_router(voice.router, prefix="/api/chat", tags=["Voice"])
app.include_router(image.router, prefix="/api/chat", tags=["Image"])
app.include_router(iot.router, prefix="/api/iot", tags=["IoT"])
app.include_router(rag.router, prefix="/api/rag", tags=["RAG"])
app.include_router(payments.router, prefix="/api/payments", tags=["Payments"])
app.include_router(documents.router, prefix="/api/documents", tags=["Documents"])
app.include_router(documents.router, prefix="/api/v1/documents", tags=["Documents v1"])
app.include_router(storage_profiles.router, prefix="/api/storage-profiles", tags=["Storage Profiles"])
app.include_router(storage_profiles.router, prefix="/api/v1/storage-profiles", tags=["Storage Profiles v1"])
app.include_router(storage_profiles.router, prefix="/api/platform/storage-profiles", tags=["Platform Storage Profiles"])
app.include_router(students_admin.router, prefix="/api/admin/students", tags=["Student Admin"])
app.include_router(teachers_admin.router, prefix="/api/admin/teachers", tags=["Teacher Admin"])
app.include_router(bulk_onboarding.onboarding_suite_router, prefix="/api/admin/institutes", tags=["Institute Onboarding Suite"])
app.include_router(superadmin.router, prefix="/api/admin/institutes", tags=["Institutes Admin"])
app.include_router(superadmin.vault_router, prefix="/api/admin", tags=["Vault Admin"])
app.include_router(audit_logs.router, prefix="/api/admin", tags=["Audit Logs"])
app.include_router(tickets.router, prefix="/api/admin", tags=["Tickets"])
app.include_router(announcements.router, prefix="/api/admin/announcements", tags=["Announcements"])
app.include_router(message_queue.router, prefix="/api/announcements/message-queue", tags=["Message Queue"])
app.include_router(message_queue.router, prefix="/api/v1/announcements/message-queue", tags=["Message Queue v1"])
app.include_router(alerts.router, prefix="/api/admin/system-alerts", tags=["System Alerts"])
app.include_router(alerts.router, prefix="/api/alerts-notifications", tags=["Alerts & Notifications"])
app.include_router(system_config.router, prefix="/api/admin/system-config", tags=["System Configuration"])
app.include_router(insights.router, prefix="/api/admin/insights", tags=["AI Smart Insights"])
app.include_router(calls.router, prefix="/api", tags=["Calls"])
app.include_router(live_classes.router, prefix="/api", tags=["Live Classes"])
app.include_router(whiteboards.router, prefix="/api", tags=["Collaborative Whiteboards"])
app.include_router(whiteboards.router, prefix="/api/v1", tags=["Collaborative Whiteboards v1"])
app.include_router(broadcasts.public_router, prefix="/api/broadcasts", tags=["Streaming & Broadcast OAuth"])
app.include_router(broadcasts.public_router, prefix="/api/v1/broadcasts", tags=["Streaming & Broadcast OAuth v1"])
app.include_router(broadcasts.router, prefix="/api/broadcasts", tags=["Streaming & Broadcast"])
app.include_router(broadcasts.router, prefix="/api/v1/broadcasts", tags=["Streaming & Broadcast v1"])
app.include_router(contact.router, prefix="/api/contact", tags=["Contact Us"])
app.include_router(live_chat.router, prefix="/api/live-chat", tags=["Live Chat & AI Support"])
app.include_router(live_chat.ws_router, tags=["Live Chat WebSocket"])
app.include_router(bulk_onboarding.transport_bulk_router, prefix="/api/transport", tags=["Bulk Transport v0"])
app.include_router(bulk_onboarding.transport_bulk_router, prefix="/api/v1/transport", tags=["Bulk Transport v1"])
app.include_router(transport.router, prefix="/api/transport", tags=["Vehicle Live Dashboard"])
app.include_router(gis.router, prefix="/api", tags=["GIS & Maps Microservice"])
app.include_router(calendar.router, prefix="/api", tags=["Universal Calendar"])
app.include_router(calendar.router, prefix="/api/v1", tags=["Universal Calendar v1"])
app.include_router(notices.router, prefix="/api/notices", tags=["Universal Notices & Circulars"])
app.include_router(lookups.router, prefix="/api/lookups", tags=["Universal Lookup Management"])
app.include_router(lookups.router, prefix="/api/v1/lookups", tags=["Universal Lookup Management v1"])
app.include_router(exam_review.router, prefix="/api/v1/exams", tags=["Post-Exam Review & Learning v1"])
app.include_router(exam_review.router, prefix="/api/exams", tags=["Post-Exam Review & Learning"])
app.include_router(exams.router, prefix="/api/v1/exams", tags=["Universal Exams Management v1"])
app.include_router(exams.router, prefix="/api/exams", tags=["Universal Exams Management"])
app.include_router(exams.question_bank_router, prefix="/api/v1/question-bank", tags=["Universal Question Bank v1"])
app.include_router(exams.question_bank_router, prefix="/api/question-bank", tags=["Universal Question Bank"])
app.include_router(bulk_onboarding.academics_bulk_router, prefix="/api/classes", tags=["Bulk Academics v0"])
app.include_router(bulk_onboarding.academics_bulk_router, prefix="/api/v1/classes", tags=["Bulk Academics v1"])
app.include_router(classes.router, prefix="/api/classes", tags=["Academic Class Management"])
app.include_router(classes.router, prefix="/api/v1/classes", tags=["Academic Class Management v1"])
app.include_router(bulk_onboarding.attendance_bulk_router, prefix="/api/attendance", tags=["Bulk Attendance"])
app.include_router(bulk_onboarding.attendance_bulk_router, prefix="/api/v1/attendance", tags=["Bulk Attendance v1"])
app.include_router(attendance.router, prefix="/api/attendance", tags=["Attendance Management"])
app.include_router(attendance.router, prefix="/api/v1/attendance", tags=["Attendance Management v1"])
app.include_router(attendance.router, prefix="/api", tags=["Attendance Management Core"])
app.include_router(bulk_onboarding.library_bulk_router, prefix="/api/library", tags=["Bulk Library"])
app.include_router(bulk_onboarding.library_bulk_router, prefix="/api/v1/library", tags=["Bulk Library v1"])
app.include_router(library.router, prefix="/api/library", tags=["Library Management"])
app.include_router(library.router, prefix="/api/v1/library", tags=["Library Management v1"])
app.include_router(library.router, prefix="/api", tags=["Library Management Core"])
app.include_router(recruitment.public_router, prefix="/api/public/careers", tags=["Public Careers Portal"])
app.include_router(recruitment.public_router, prefix="/api/v1/public/careers", tags=["Public Careers Portal v1"])
app.include_router(recruitment.public_router, prefix="/api/recruitment/public", tags=["Public Careers Resumes Compatibility"])
app.include_router(recruitment.public_router, prefix="/api/v1/recruitment/public", tags=["Public Careers Resumes Compatibility v1"])
app.include_router(recruitment.router, prefix="/api/recruitment", tags=["HR Recruitment Management"])
app.include_router(recruitment.router, prefix="/api/v1/recruitment", tags=["HR Recruitment Management v1"])
app.include_router(onboarding.router, prefix="/api/onboarding", tags=["HR Onboarding Management"])
app.include_router(onboarding.router, prefix="/api/v1/onboarding", tags=["HR Onboarding Management v1"])
app.include_router(hr_documents.router, prefix="/api/hr", tags=["HR Policies & Documents"])
app.include_router(hr_documents.router, prefix="/api/v1/hr", tags=["HR Policies & Documents v1"])
app.include_router(hr_training.router, prefix="/api/training", tags=["HR Training & Learning"])
app.include_router(hr_training.router, prefix="/api/v1/training", tags=["HR Training & Learning v1"])
app.include_router(hr_overview.router, prefix="/api/hr/overview", tags=["HR Overview"])
app.include_router(hr_overview.router, prefix="/api/v1/hr/overview", tags=["HR Overview v1"])
app.include_router(bulk_onboarding.hostel_bulk_router, prefix="/api/hostel", tags=["Bulk Hostel v0"])
app.include_router(bulk_onboarding.hostel_bulk_router, prefix="/api/v1/hostel", tags=["Bulk Hostel v1"])
app.include_router(hostel.router, prefix="/api/hostel", tags=["Hostel Management"])
app.include_router(hostel.router, prefix="/api/v1/hostel", tags=["Hostel Management v1"])
app.include_router(visitors.router, prefix="/api/visitors", tags=["Universal Visitors Management"])
app.include_router(visitors.router, prefix="/api/v1/visitors", tags=["Universal Visitors Management v1"])
app.include_router(visitors.visits_router, prefix="/api/v1/visitor-visits", tags=["Visitor Visits v1"])
app.include_router(visitors.appointments_router, prefix="/api/v1/visitor-appointments", tags=["Visitor Appointments v1"])
app.include_router(visitors.gate_passes_router, prefix="/api/v1/visitor-gate-passes", tags=["Visitor Gate Passes v1"])
app.include_router(visitors.restrictions_router, prefix="/api/v1/visitor-restrictions", tags=["Visitor Restrictions v1"])
app.include_router(bulk_onboarding.fees_bulk_router, prefix="/api/v1/payment-management", tags=["Bulk Student Fees v1"])
app.include_router(bulk_onboarding.fees_bulk_router, prefix="/api/payment-management", tags=["Bulk Student Fees"])
app.include_router(bulk_onboarding.salary_bulk_router, prefix="/api/v1/payment-management", tags=["Bulk Staff Salary v1"])
app.include_router(bulk_onboarding.salary_bulk_router, prefix="/api/payment-management", tags=["Bulk Staff Salary"])
app.include_router(payments_management.router, prefix="/api/v1/payment-management", tags=["Universal Payment Management v1"])
app.include_router(payments_management.router, prefix="/api/payment-management", tags=["Universal Payment Management"])
app.include_router(payments_management.public_router, tags=["Public Student Fee Payment Portal"])
app.include_router(bulk_onboarding.inventory_bulk_router, prefix="/api/v1/inventory", tags=["Bulk Inventory v1"])
app.include_router(bulk_onboarding.inventory_bulk_router, prefix="/api/inventory", tags=["Bulk Inventory"])
app.include_router(inventory.router, prefix="/api/v1/inventory", tags=["Inventory Management v1"])
app.include_router(inventory.router, prefix="/api/inventory", tags=["Inventory Management"])
app.include_router(bulk_onboarding.campus_bulk_router, prefix="/api/v1/campus", tags=["Bulk Campus v1"])
app.include_router(bulk_onboarding.campus_bulk_router, prefix="/api/campus", tags=["Bulk Campus"])
app.include_router(campus.router, prefix="/api/v1/campus", tags=["Campus Management v1"])
app.include_router(campus.router, prefix="/api/campus", tags=["Campus Management"])
app.include_router(space_booking.router, prefix="/api/v1/space-bookings", tags=["Space Booking Management v1"])
app.include_router(space_booking.router, prefix="/api/space-bookings", tags=["Space Booking Management"])
app.include_router(maintenance.router, prefix="/api/v1/maintenance", tags=["Campus Maintenance Management v1"])
app.include_router(maintenance.router, prefix="/api/maintenance", tags=["Campus Maintenance Management"])
app.include_router(safety_compliance.router, prefix="/api/v1/safety-compliance", tags=["Safety & Compliance v1"])
app.include_router(safety_compliance.router, prefix="/api/safety-compliance", tags=["Safety & Compliance"])
app.include_router(device_management.router, prefix="/api/v1/devices", tags=["Device Management & Control v1"])
app.include_router(device_management.router, prefix="/api/devices", tags=["Device Management & Control"])
app.include_router(work_management.router, prefix="/api/v1/work", tags=["Work Management v1"])
app.include_router(work_management.router, prefix="/api/work", tags=["Work Management"])
app.include_router(payment_bridge.router, prefix="/api/v1/payment-bridge", tags=["Payment Bridge v1"])
app.include_router(payment_bridge.router, prefix="/api/payment-bridge", tags=["Payment Bridge"])
app.include_router(payment_bridge.router, prefix="/api/v1/payments", tags=["Payment Bridge Compatibility v1"])
app.include_router(departments.router, prefix="/api/departments", tags=["Departments SSOT"])
app.include_router(departments.router, prefix="/api/v1/departments", tags=["Departments SSOT v1"])
app.include_router(sms_gateway.router, prefix="/api/v1", tags=["SHAMIIT SMS Gateway v1"])
app.include_router(leaderboard_xp.router, prefix="/api/v1/xp", tags=["Leaderboard & XP v1"])
app.include_router(leaderboard_xp.router, prefix="/api/xp", tags=["Leaderboard & XP"])
app.include_router(leaderboard_xp_modules.router, prefix="/api/v1/xp", tags=["Leaderboard & XP Modules v1"])
app.include_router(leaderboard_xp_modules.router, prefix="/api/xp", tags=["Leaderboard & XP Modules"])
app.include_router(leaderboard_xp_modules.router, prefix="/api/v1", tags=["Leaderboard & XP Direct v1"])
app.include_router(results_assessment.router, prefix="/api/v1/results-assessment", tags=["Results & Assessment Core v1"])
app.include_router(results_assessment.router, prefix="/api/results-assessment", tags=["Results & Assessment Core"])
app.include_router(results_assessment_ops.router, prefix="/api/v1/results-assessment", tags=["Results & Assessment Operations v1"])
app.include_router(results_assessment_ops.router, prefix="/api/results-assessment", tags=["Results & Assessment Operations"])
app.include_router(reports_templates.router, prefix="/api/v1/results-assessment/studio", tags=["Reports & Templates Studio v1"])
app.include_router(reports_templates.router, prefix="/api/results-assessment/studio", tags=["Reports & Templates Studio"])
app.include_router(lms.router, prefix="/api/v1/lms", tags=["Enterprise LMS v1"])
app.include_router(lms.router, prefix="/api/lms", tags=["Enterprise LMS"])
app.include_router(finance.router, prefix="/api/v1/finance", tags=["Financial Suite v1"])
app.include_router(finance.router, prefix="/api/finance", tags=["Financial Suite"])
app.include_router(platform_router, prefix="/api/platform", tags=["Platform Owner Administration"])
app.include_router(platform_router, prefix="/api/v1/platform", tags=["Platform Owner Administration v1"])
app.include_router(institute_public_website.router, prefix="/api/v1", tags=["Institute Public Website v1"])
app.include_router(institute_public_website.router, prefix="/api", tags=["Institute Public Website"])
app.include_router(institute_admissions_public.router, prefix="/api/v1", tags=["Institute Public Admissions v1"])
app.include_router(institute_admissions_public.router, prefix="/api", tags=["Institute Public Admissions"])
app.include_router(institute_website_cms.router, prefix="/api/v1", tags=["Institute Website CMS Admin v1"])
app.include_router(institute_website_cms.router, prefix="/api", tags=["Institute Website CMS Admin"])


@app.websocket("/api/ws/events")
@app.websocket("/api/v1/ws/events")
async def ws_realtime_events(websocket: WebSocket):
    """Unified multi-worker Redis Pub/Sub event bus for notifications, messages, recruitment & infra."""
    from app.services.realtime_bus import realtime_bus
    await realtime_bus.handle_ws(websocket)


@app.websocket("/api/ws/lms/{course_id}")
async def ws_lms_course_stream(websocket: WebSocket, course_id: str):
    """Real-time WebSocket stream for course discussions, Q&A and progress sync."""
    await lms.handle_lms_ws(websocket, course_id)


@app.websocket("/api/ws/documents/{doc_id}")
async def ws_documents_proxy(websocket: WebSocket, doc_id: str):
    """Direct WebSocket proxy for document collaborative live editing."""
    from app.api.documents import handle_collab_websocket
    await handle_collab_websocket(websocket, doc_id)


@app.websocket("/ws/whiteboards/{whiteboard_id}")
@app.websocket("/api/ws/whiteboards/{whiteboard_id}")
async def ws_whiteboard_collab(websocket: WebSocket, whiteboard_id: str):
    """Authenticated real-time WebSocket for collaborative classroom whiteboard."""
    from app.services.whiteboard_ws import whiteboard_ws_manager
    await whiteboard_ws_manager.handle_connection(websocket, whiteboard_id)


@app.websocket("/api/ws/exams/{exam_id}/monitoring")
async def ws_exam_monitoring(websocket: WebSocket, exam_id: str):
    """Authenticated real-time WebSocket stream for authorized invigilators/admins."""
    from app.services.exam_monitoring_ws import handle_exam_monitoring_ws
    await handle_exam_monitoring_ws(websocket, exam_id)


@app.websocket("/api/ws/exams/{exam_id}/candidate")
async def ws_exam_candidate(websocket: WebSocket, exam_id: str):
    """Authenticated real-time WebSocket stream for candidates taking an exam."""
    from app.services.exam_monitoring_ws import handle_exam_candidate_ws
    await handle_exam_candidate_ws(websocket, exam_id)


@app.websocket("/api/ws/transport/{route_id}")
async def ws_transport_route(websocket: WebSocket, route_id: str):
    """Authenticated real-time WebSocket for bus live GPS, trip state, and student availability."""
    from app.services.transport_ws import transport_ws_manager
    await transport_ws_manager.handle_connection(websocket, route_id)


@app.api_route("/livez", methods=["GET", "HEAD"])
@app.api_route("/api/livez", methods=["GET", "HEAD"])
async def livez():
    return {"status": "alive", "service": "edushamiit-api", "uptime_seconds": round(time.time() - _APP_START_TS, 2)}


@app.api_route("/readyz", methods=["GET", "HEAD"])
@app.api_route("/api/readyz", methods=["GET", "HEAD"])
@app.api_route("/health", methods=["GET", "HEAD"])
@app.api_route("/api/health", methods=["GET", "HEAD"])
async def health_check():
    if os.getenv("TESTING", "").strip() == "1":
        return {"status": "healthy", "service": "EduSHAMIIT API", "ai": "Shami", "mode": "testing"}
    from fastapi.responses import JSONResponse

    checks = {"db": "unknown", "redis": "unknown"}
    db_ok = False
    try:
        from app.services.db_pool import exec_sql

        rows = await asyncio.wait_for(exec_sql("SELECT 1 AS ok;"), timeout=2.5)
        db_ok = bool(rows)
        checks["db"] = "ok" if db_ok else "error"
    except Exception as exc:
        checks["db"] = f"error: {type(exc).__name__}"

    try:
        from app.cache.redis_client import get_redis

        rc = get_redis()
        if rc is not None:
            await asyncio.wait_for(rc.ping(), timeout=1.5)
            checks["redis"] = "ok"
        else:
            checks["redis"] = "disabled"
    except Exception as exc:
        checks["redis"] = f"degraded: {type(exc).__name__}"

    payload = {
        "status": "healthy" if db_ok else "unhealthy",
        "service": "EduSHAMIIT API",
        "ai": "Shami",
        "checks": checks,
    }
    return JSONResponse(status_code=200 if db_ok else 503, content=payload)


@app.get("/metrics")
async def prometheus_metrics():
    from fastapi.responses import PlainTextResponse
    uptime = max(0.0, time.time() - _APP_START_TS)
    lines = [
        "# HELP edushamiit_uptime_seconds Process uptime in seconds",
        "# TYPE edushamiit_uptime_seconds gauge",
        f"edushamiit_uptime_seconds {uptime:.2f}",
        "# HELP edushamiit_http_requests_total Total HTTP requests handled",
        "# TYPE edushamiit_http_requests_total counter",
        f"edushamiit_http_requests_total {_METRICS['requests_total']}",
        "# HELP edushamiit_http_5xx_total Total HTTP 5xx responses",
        "# TYPE edushamiit_http_5xx_total counter",
        f"edushamiit_http_5xx_total {_METRICS['requests_5xx']}",
        "# HELP edushamiit_http_requests_in_flight Current in-flight HTTP requests",
        "# TYPE edushamiit_http_requests_in_flight gauge",
        f"edushamiit_http_requests_in_flight {_METRICS['in_flight']}",
        "# HELP edushamiit_http_request_duration_ms_sum Sum of HTTP request latencies in ms",
        "# TYPE edushamiit_http_request_duration_ms_sum counter",
        f"edushamiit_http_request_duration_ms_sum {_METRICS['duration_ms_sum']:.2f}",
    ]
    return PlainTextResponse("\n".join(lines) + "\n", media_type="text/plain; version=0.0.4")


@app.get("/")
async def root():
    return {
        "message": "Welcome to EduSHAMIIT API",
        "ai_assistant": "Shami",
        "version": "1.0.0",
        "docs": "/docs" if os.getenv("ENVIRONMENT", "development").lower() != "production" else None,
    }


