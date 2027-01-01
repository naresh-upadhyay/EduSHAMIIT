"""
Platform Institute Management Endpoints
====================================
Paginated directory, invitation-based institute registration (never creates passwords
manually), 11-tab institute detail, profile/config updates, suspend-with-reason /
activate / reactivate, bulk status transitions, CSV export, and institute user overview.
"""

from __future__ import annotations

import asyncio
import csv
import hashlib
import io
import json
import logging
import secrets
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from fastapi.responses import StreamingResponse
from pydantic import BaseModel

from app.core.platform_security import (
    actor_partner_scope,
    enforce_partner_owns_institute,
    enforce_platform_institute_scope,
    record_platform_audit,
    require_platform_permission,
)
from app.platform.domains import validate_institute_custom_domain
from app.services.db_pool import call_sp, exec_one, exec_sql
from app.services.email_service import get_email_service

router = APIRouter(tags=["Platform Institutes"])


class InstituteRegisterRequest(BaseModel):
    name: str
    institute_code: Optional[str] = None
    address: Optional[str] = None
    phone: Optional[str] = None
    institute_email: Optional[str] = None
    board: Optional[str] = "CBSE"
    admin_name: str
    admin_email: str
    admin_phone: Optional[str] = None
    owner_password: Optional[str] = None
    admin_password: Optional[str] = None
    plan_code: Optional[str] = "premium"
    billing_cycle: Optional[str] = "trial"
    custom_domain: Optional[str] = None
    branding: Optional[Dict[str, Any]] = None
    academic_config: Optional[Dict[str, Any]] = None
    feature_overrides: Optional[List[Dict[str, Any]]] = None
    agreement_ids_accepted: Optional[List[str]] = None


class InstituteProfileUpdateRequest(BaseModel):
    name: Optional[str] = None
    institute_email: Optional[str] = None
    phone: Optional[str] = None
    address: Optional[str] = None
    board: Optional[str] = None
    custom_domain: Optional[str] = None
    owner_name: Optional[str] = None
    owner_email: Optional[str] = None
    owner_password: Optional[str] = None
    branding: Optional[Dict[str, Any]] = None
    academic_config: Optional[Dict[str, Any]] = None
    module_toggles: Optional[Dict[str, Any]] = None


logger = logging.getLogger(__name__)


async def _assert_owner_email_available_for_institute(
    email: Optional[str],
    target_institute_id: Optional[str] = None,
) -> Optional[str]:
    """
    Ensure an institute admin email does not belong to another active non-deleted institution's profile.
    Platform users (`platform_users`) with no conflicting active institute profile may be linked safely.
    """
    clean_email = (email or "").strip().lower()
    if not clean_email or "@" not in clean_email:
        return None
    rows = await exec_sql(
        """
        SELECT p.institute_id::text AS institute_id,
               i.name AS institute_name,
               i.deleted_at
        FROM public.profiles p
        LEFT JOIN public.institutes i ON i.id = p.institute_id
        LEFT JOIN auth.users u ON u.id = p.id
        WHERE (LOWER(TRIM(COALESCE(p.email, ''))) = LOWER(%s)
               OR LOWER(TRIM(COALESCE(u.email, ''))) = LOWER(%s))
          AND p.institute_id IS NOT NULL
        LIMIT 5;
        """,
        (clean_email, clean_email),
    )
    for row in rows or []:
        inst_id = str(row.get("institute_id") or "").strip().lower()
        if row.get("deleted_at") is None and inst_id and inst_id != str(target_institute_id or "").strip().lower():
            return (
                f"Administrator email '{clean_email}' is already assigned to another active institution "
                f"('{row.get('institute_name') or inst_id}'). Use a distinct administrator email per institution."
            )
    # Also ensure email does not belong to an existing platform user
    pu_rows = await exec_sql(
        "SELECT id::text FROM public.platform_users WHERE LOWER(TRIM(email)) = LOWER(%s) AND deleted_at IS NULL LIMIT 1;",
        (clean_email,),
    )
    if pu_rows:
        return f"Administrator email '{clean_email}' is already registered as a platform user. Use a distinct email."
    return None


async def _sync_institute_owner_credentials(
    *,
    institute_id: str,
    old_owner_email: str,
    new_owner_email: str,
    owner_name: str,
    owner_password: Optional[str],
    institute_name: str,
) -> Dict[str, Any]:
    """
    Update pending institute invitations, `public.profiles`, and Supabase `auth.users`
    email/name/password when an Institute owner's email or credentials are created/updated.
    """
    from app.services.supabase_client import get_supabase

    clean_new = (new_owner_email or "").strip().lower()
    clean_old = (old_owner_email or "").strip().lower()
    clean_name = (owner_name or institute_name or "Institute Owner").strip()
    pw_val = (owner_password or "").strip()
    ROOT_SYS_ADMIN_ID = "00000000-0000-0000-0000-000000000001"
    action = "none"
    owner_uid: Optional[str] = None

    if not clean_new or "@" not in clean_new:
        return {"action": action, "owner_user_id": None}

    conflict_msg = await _assert_owner_email_available_for_institute(clean_new, target_institute_id=institute_id)
    if conflict_msg:
        raise HTTPException(status_code=409, detail=conflict_msg)

    try:
        await exec_sql(
            """
            UPDATE public.institute_admin_invitations
            SET email = %s, full_name = COALESCE(NULLIF(%s, ''), full_name)
            WHERE institute_id = %s::uuid AND status = 'pending';
            """,
            (clean_new, clean_name, institute_id),
            fetch=False,
        )
    except Exception as exc:
        logger.warning("[inst_owner_sync] invite update warning: %s", exc)

    profs = await exec_sql(
        """
        SELECT id::text AS id, email, role
        FROM public.profiles
        WHERE institute_id = %s::uuid
          AND (
              (%s <> '' AND LOWER(email) = LOWER(%s))
              OR LOWER(email) = LOWER(%s)
          )
        ORDER BY (LOWER(email) = LOWER(%s)) DESC, (id <> %s::uuid) DESC, created_at ASC
        LIMIT 1;
        """,
        (institute_id, clean_old, clean_old, clean_new, clean_new, ROOT_SYS_ADMIN_ID),
    )

    sb = get_supabase()
    existing_au_rows = await exec_sql(
        "SELECT id::text AS id, COALESCE(raw_app_meta_data, '{}'::jsonb) AS app_meta FROM auth.users WHERE LOWER(email) = LOWER(%s) AND deleted_at IS NULL LIMIT 1;",
        (clean_new,),
    )
    if existing_au_rows:
        owner_uid = str(existing_au_rows[0]["id"])
        app_meta = dict(existing_au_rows[0].get("app_meta") or {})
        app_meta.setdefault("role", "admin")
        app_meta["institute_id"] = institute_id
        update_attrs: Dict[str, Any] = {
            "email_confirm": True,
            "user_metadata": {"full_name": clean_name, "email_verified": True},
            "app_metadata": app_meta,
        }
        if pw_val:
            update_attrs["password"] = pw_val
        await sb.auth().admin_update_user(owner_uid, update_attrs)
        action = "linked_with_password" if pw_val else "linked_existing_auth"
        user_code = f"ADM-{owner_uid.replace('-', '')[:6].upper()}"
        await exec_sql(
            """
            INSERT INTO public.profiles (
                id, user_id, email, full_name, role, institute_id, status, is_verified, email_verified
            )
            VALUES (%s::uuid, %s, %s, %s, 'admin', %s::uuid, 'Active', TRUE, TRUE)
            ON CONFLICT (id) DO UPDATE SET
                email = EXCLUDED.email,
                full_name = EXCLUDED.full_name,
                institute_id = EXCLUDED.institute_id,
                status = 'Active',
                is_verified = TRUE,
                email_verified = TRUE,
                updated_at = NOW();
            """,
            (owner_uid, user_code, clean_new, clean_name, institute_id),
            fetch=False,
        )
    elif profs:
        owner_uid = str(profs[0]["id"])
        old_prof_email = str(profs[0]["email"] or "").strip().lower()
        target_email = clean_new
        update_attrs = {
            "email": target_email,
            "email_confirm": True,
            "user_metadata": {"full_name": clean_name, "email_verified": True},
        }
        if pw_val:
            update_attrs["password"] = pw_val
        try:
            await sb.auth().admin_update_user(owner_uid, update_attrs)
        except Exception as auth_exc:
            logger.warning("[inst_owner_sync] admin_update_user email fallback for %s: %s", owner_uid, auth_exc)
            target_email = old_prof_email
            fallback_attrs = {k: v for k, v in update_attrs.items() if k != "email"}
            if fallback_attrs:
                await sb.auth().admin_update_user(owner_uid, fallback_attrs)

        await exec_sql(
            """
            UPDATE public.profiles
            SET email = %s,
                full_name = COALESCE(NULLIF(%s, ''), full_name),
                status = 'Active',
                is_verified = TRUE,
                email_verified = TRUE,
                updated_at = NOW()
            WHERE id = %s::uuid;
            """,
            (target_email, clean_name, owner_uid),
            fetch=False,
        )
        if pw_val:
            action = "email_and_password_updated" if target_email != old_prof_email else "password_updated"
        elif target_email != old_prof_email:
            action = "email_updated"
        else:
            action = "profile_synced"
    elif pw_val:
        auth_resp = await sb.auth().admin_create_user(
            {
                "email": clean_new,
                "password": pw_val,
                "email_confirm": True,
                "user_metadata": {"full_name": clean_name, "email_verified": True},
                "app_metadata": {"role": "admin", "institute_id": institute_id},
            }
        )
        owner_uid = str(auth_resp.user.id)
        action = "created_with_password"
        user_code = f"ADM-{owner_uid.replace('-', '')[:6].upper()}"
        await exec_sql(
            """
            INSERT INTO public.profiles (
                id, user_id, email, full_name, role, institute_id, status, is_verified, email_verified
            )
            VALUES (%s::uuid, %s, %s, %s, 'admin', %s::uuid, 'Active', TRUE, TRUE)
            ON CONFLICT (id) DO UPDATE SET
                email = EXCLUDED.email,
                full_name = EXCLUDED.full_name,
                institute_id = EXCLUDED.institute_id,
                status = 'Active',
                is_verified = TRUE,
                email_verified = TRUE,
                updated_at = NOW();
            """,
            (owner_uid, user_code, clean_new, clean_name, institute_id),
            fetch=False,
        )

    if owner_uid and pw_val:
        try:
            await exec_sql(
                """
                UPDATE public.institute_admin_invitations
                SET status = 'accepted', accepted_at = NOW(), activated_user_id = %s::uuid
                WHERE institute_id = %s::uuid AND status = 'pending' AND LOWER(email) = LOWER(%s);
                """,
                (owner_uid, institute_id, clean_new),
                fetch=False,
            )
        except Exception as exc:
            logger.warning("[inst_owner_sync] invite acceptance mark warning: %s", exc)

    return {"action": action, "owner_user_id": owner_uid, "owner_email": clean_new}


class InstituteStatusRequest(BaseModel):
    action: str  # activate | suspend | reactivate
    reason: Optional[str] = None


class BulkInstituteStatusRequest(BaseModel):
    institute_ids: List[str]
    action: str
    reason: Optional[str] = None


class InstituteAdminInviteRequest(BaseModel):
    email: str
    full_name: str
    phone: Optional[str] = None
    role_name: str = "admin"


class InstituteConfigurationUpdateRequest(BaseModel):
    system_name: Optional[str] = None
    timezone: Optional[str] = None
    date_format: Optional[str] = None
    enable_two_factor: Optional[bool] = None
    send_renewal_reminders: Optional[bool] = None
    custom_domain: Optional[str] = None
    auto_logout_minutes: Optional[int] = None


class TrialExtendRequest(BaseModel):
    extra_days: int = 14
    reason: Optional[str] = None


@router.get("/institutes/availability")
async def check_institute_availability(
    name: Optional[str] = Query(None),
    institute_code: Optional[str] = Query(None),
    custom_domain: Optional[str] = Query(None),
    admin_email: Optional[str] = Query(None),
    _: dict = Depends(require_platform_permission("platform.institutes.read")),
):
    data = dict(
        (
            await call_sp(
                "fn_platform_check_institute_availability",
                "%s, %s, %s",
                (name, institute_code, custom_domain),
            )
        )
        or {}
    )
    if custom_domain and custom_domain.strip():
        try:
            from app.platform.domains import validate_institute_custom_domain_strict
            await validate_institute_custom_domain_strict(custom_domain)
        except HTTPException as exc:
            data["domain_available"] = False
            data["domain_conflict_reason"] = str(exc.detail)
    if admin_email and admin_email.strip():
        email_conflict = await _assert_owner_email_available_for_institute(admin_email)
        data["admin_email_available"] = email_conflict is None
        if email_conflict:
            data["admin_email_conflict_reason"] = email_conflict
    return {"success": True, "data": data}


@router.get("/institutes")
async def list_platform_institutes(
    search: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    subscription_status: Optional[str] = Query(None),
    plan_code: Optional[str] = Query(None),
    reg_from: Optional[str] = Query(None),
    reg_to: Optional[str] = Query(None),
    sort_by: str = Query("created_at"),
    sort_dir: str = Query("desc"),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=200),
    include_archived: bool = Query(False),
    actor: dict = Depends(require_platform_permission("platform.institutes.read")),
):
    pid, _ = actor_partner_scope(actor)
    data = await call_sp(
        "fn_platform_list_institutes",
        "%s, %s, %s, %s, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s, %s, %s::INT, %s::INT, %s::UUID, %s::BOOLEAN",
        (
            search,
            status,
            subscription_status,
            plan_code,
            reg_from,
            reg_to,
            sort_by,
            sort_dir,
            page,
            page_size,
            actor["id"],
            bool(include_archived),
        ),
    )
    return {"success": True, "data": data or {"items": [], "total": 0, "page": page, "page_size": page_size, "summary": {}}}


@router.get("/institutes/export")
async def export_platform_institutes(
    request: Request,
    status: Optional[str] = Query(None),
    plan_code: Optional[str] = Query(None),
    include_archived: bool = Query(False),
    actor: dict = Depends(require_platform_permission("platform.institutes.read")),
):
    pid, _ = actor_partner_scope(actor)
    data = await call_sp(
        "fn_platform_list_institutes",
        "%s, %s, %s, %s, %s::TIMESTAMPTZ, %s::TIMESTAMPTZ, %s, %s, %s::INT, %s::INT, %s::UUID, %s::BOOLEAN",
        (None, status, None, plan_code, None, None, "created_at", "desc", 1, 200, actor["id"], bool(include_archived)),
    )
    items = (data or {}).get("items") or []
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["Institute ID", "Institute Code", "Name", "Board", "Status", "Plan", "Students", "Teachers", "Total Users", "Owner Email", "Created At"])
    for s in items:
        w.writerow([
            s.get("id"), s.get("institute_code"), s.get("name"), s.get("board"),
            s.get("status"), s.get("plan_code"), s.get("students_count"),
            s.get("teachers_count"), s.get("total_users_count"), s.get("owner_email"), s.get("created_at"),
        ])
    await record_platform_audit(actor, "INSTITUTES_EXPORT_CSV", "institutes", None, request=request)
    buf.seek(0)
    return StreamingResponse(
        iter([buf.getvalue()]),
        media_type="text/csv",
        headers={"Content-Disposition": "attachment; filename=platform_institutes_directory.csv"},
    )


async def _resolve_institute_activation_urls(
    institute_id: str,
    explicit_domain: Optional[str],
    raw_token: str,
) -> Dict[str, str]:
    """Build clickable institute-domain activation & login URLs for admin invitation emails."""
    dom = (explicit_domain or "").strip().lower()
    if not dom:
        try:
            row = await exec_one(
                """
                SELECT COALESCE(
                    (SELECT d.domain FROM public.institute_domains d
                     WHERE d.institute_id = %s::uuid AND d.is_active = TRUE
                     ORDER BY d.is_primary DESC, d.created_at ASC LIMIT 1),
                    NULLIF(TRIM(i.custom_domain), '')
                ) AS resolved_domain
                FROM public.institutes i
                WHERE i.id = %s::uuid
                LIMIT 1;
                """,
                (institute_id, institute_id),
            )
            dom = str((row or {}).get("resolved_domain") or "").strip().lower()
        except Exception:
            dom = ""
    dom = dom.removeprefix("https://").removeprefix("http://").split("/", 1)[0].strip()
    if dom:
        scheme = "http" if dom.startswith(("localhost", "127.0.0.1", "10.0.2.2")) else "https"
        base_url = f"{scheme}://{dom}"
    else:
        import os
        base_url = (
            os.environ.get("INSTITUTE_ADMIN_PORTAL_URL")
            or "https://academic.shamiit.com"
        ).strip().rstrip("/")
    from urllib.parse import quote
    tok_q = quote(raw_token, safe="")
    return {
        "domain": dom or base_url.split("://", 1)[-1],
        "base_url": base_url,
        "portal_login_url": f"{base_url}/login",
        "activate_url": f"{base_url}/activate-institute-admin?token={tok_q}",
    }


@router.post("/institutes/register")
async def register_institute_and_invite(
    body: InstituteRegisterRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.create")),
):
    if not body.admin_email or "@" not in body.admin_email:
        raise HTTPException(status_code=400, detail="Valid primary administrator email is required")

    initial_pw = (body.owner_password or body.admin_password or "").strip()
    if initial_pw and len(initial_pw) < 8:
        raise HTTPException(status_code=400, detail="Initial admin password must be at least 8 characters long")

    if body.custom_domain and body.custom_domain.strip():
        from app.platform.domains import validate_institute_custom_domain_strict
        validated_domain = await validate_institute_custom_domain_strict(body.custom_domain)
    else:
        validated_domain = ""

    # Enforce unique institute admin email even when initial password is blank (activation-link flow).
    email_conflict = await _assert_owner_email_available_for_institute(body.admin_email)
    if email_conflict:
        raise HTTPException(status_code=409, detail=email_conflict)

    raw_token = secrets.token_urlsafe(32)
    token_hash = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()

    pid, _ = actor_partner_scope(actor)
    require_activation = not bool(initial_pw)
    res = await call_sp(
        "fn_platform_register_institute_and_invite",
        "%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s::JSONB, %s::JSONB, %s::JSONB, %s, %s::UUID, %s::UUID, %s::BOOLEAN",
        (
            body.name,
            body.institute_code,
            body.address,
            body.phone,
            body.institute_email,
            body.board,
            body.admin_name,
            body.admin_email,
            body.admin_phone,
            body.plan_code,
            body.billing_cycle,
            validated_domain or None,
            json.dumps(body.branding or {}),
            json.dumps(body.academic_config or {}),
            json.dumps(body.feature_overrides or []),
            token_hash,
            actor["id"],
            pid,
            require_activation,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        err_code = int((res or {}).get("status_code") or 400)
        raise HTTPException(status_code=err_code, detail=(res or {}).get("error", "Institute registration failed"))

    institute_id = str(res["institute_id"])

    # Record initial agreement acceptance if provided (SP resolves current version_id cleanly)
    for ag_id in body.agreement_ids_accepted or []:
        try:
            await call_sp(
                "fn_platform_record_agreement_acceptance",
                "%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s, %s, %s, %s",
                (institute_id, ag_id, None, actor["id"], body.admin_name, body.admin_email, "invited_admin", request.client.host if request.client else None),
            )
        except Exception:
            pass

    urls = await _resolve_institute_activation_urls(institute_id, validated_domain, raw_token)
    activate_url = urls["activate_url"]
    portal_login_url = urls["portal_login_url"]

    # Dispatch activation invitation email cleanly (never block if SMTP disabled locally)
    email_sent = False
    try:
        email_svc = get_email_service()
        if initial_pw:
            email_html = (
                f"<p>Hello {body.admin_name},</p>"
                f"<p>Your institute <strong>{body.name}</strong> has been registered and provisioned on EduSHAMIIT.</p>"
                f"<p><strong>Institute Portal Login:</strong> <a href='{portal_login_url}'>{portal_login_url}</a></p>"
                f"<p><strong>Optional Password Setup / Activation Link:</strong> <a href='{activate_url}'>{activate_url}</a></p>"
                f"<p><strong>Activation Token:</strong> <code>{raw_token}</code> (expires in 72 hours)</p>"
            )
        else:
            email_html = (
                f"<p>Hello {body.admin_name},</p>"
                f"<p>Your institute <strong>{body.name}</strong> has been registered on EduSHAMIIT and is currently <strong>pending account activation</strong>.</p>"
                f"<p style='margin:16px 0;'><a href='{activate_url}' style='display:inline-block;padding:10px 18px;background:#2563EB;color:#FFFFFF;text-decoration:none;border-radius:6px;font-weight:600;'>Activate Admin Account</a></p>"
                f"<p><strong>Activation Link:</strong> <a href='{activate_url}'>{activate_url}</a></p>"
                f"<p><strong>Institute Portal URL:</strong> <a href='{portal_login_url}'>{portal_login_url}</a></p>"
                f"<p>Or enter activation token <code>{raw_token}</code> on the Account Activation screen (expires in 72 hours).</p>"
            )
        email_sent = bool(
            await asyncio.to_thread(
                email_svc.send_email,
                to_email=body.admin_email.strip().lower(),
                subject=f"Activate your EduSHAMIIT Admin Account — {body.name}",
                html_content=email_html,
            )
        )
        if not email_sent:
            logger.error("[inst_register] EmailService returned False for %s (institute=%s)", body.admin_email, institute_id)
    except Exception as mail_exc:
        logger.error("[inst_register] Failed to send activation email to %s: %s", body.admin_email, mail_exc, exc_info=True)
        email_sent = False

    await record_platform_audit(
        actor,
        "INSTITUTE_REGISTERED",
        "institutes",
        institute_id,
        target_institute_id=institute_id,
        request=request,
        metadata={"institute_code": res.get("institute_code"), "plan": body.plan_code, "admin_email": body.admin_email},
    )

    domain_probe = None
    try:
        from app.services.domain_service import (
            auto_sync_and_verify_saved_domain,
            invalidate_domain_cache,
            sync_nginx_portal_map,
        )
        invalidate_domain_cache()
        if validated_domain:
            await exec_sql(
                "UPDATE public.institute_domains SET is_active = FALSE, is_primary = FALSE, updated_at = NOW() WHERE institute_id = %s::uuid AND LOWER(TRIM(domain)) <> LOWER(%s);",
                (institute_id, validated_domain),
                fetch=False,
            )
            domain_probe = await auto_sync_and_verify_saved_domain(
                institute_id,
                validated_domain,
                request=request,
                portal_type="admin",
                actor_id=actor["id"],
            )
        else:
            await sync_nginx_portal_map()
    except Exception as dom_exc:
        logger.warning("[inst_register] domain sync warning for %s: %s", institute_id, dom_exc)

    try:
        from app.services.master_hub_client import schedule_master_sync
        schedule_master_sync(
            organizations=[{
                "id": institute_id,
                "name": body.name,
                "code": body.institute_code or res.get("institute_code"),
                "org_type": "INSTITUTE",
                "app_code": "edushamiit_admin",
                "parent_org_id": pid,
                "root_partner_id": pid,
                "partner_id": pid,
                "primary_domain": validated_domain or "",
                "owner_email": body.admin_email,
                "owner_name": body.admin_name,
                "status": str(res.get("status") or ("trial" if initial_pw else "pending_activation")),
            }],
            identities=[{
                "email": body.admin_email,
                "org_id": institute_id,
                "role_code": "super_admin",
                "portal_scope": "admin",
                "app_code": "edushamiit_admin",
                "full_name": body.admin_name,
                "password": initial_pw or None,
                "source_stack": "edushamiit",
            }],
        )
    except Exception:
        pass

    initial_password_configured = False
    if initial_pw:
        try:
            cred_res = await _sync_institute_owner_credentials(
                institute_id=institute_id,
                old_owner_email="",
                new_owner_email=body.admin_email,
                owner_name=body.admin_name,
                owner_password=initial_pw,
                institute_name=body.name,
            )
            initial_password_configured = bool(cred_res.get("owner_user_id"))
        except Exception as pw_exc:
            logger.warning("[inst_register] initial password provisioning warning for %s: %s", institute_id, pw_exc)

    private_workspace = None
    try:
        private_workspace = await call_sp(
            "fn_provision_institute_private_workspace",
            "%s::UUID",
            (institute_id,),
        )
    except Exception as ws_exc:
        logger.warning("[inst_register] private workspace provisioning warning for %s: %s", institute_id, ws_exc)

    return {
        "success": True,
        "message": (
            f"Institute '{body.name}' registered with initial admin credentials for {body.admin_email}."
            if initial_password_configured
            else f"Institute '{body.name}' registered as pending activation and invite sent to {body.admin_email}."
        ),
        "data": {
            **res,
            "activation_token": raw_token,
            "activation_url": activate_url,
            "portal_login_url": portal_login_url,
            "email_dispatched": email_sent,
            "initial_password_configured": initial_password_configured,
            "domain_probe": domain_probe,
            "private_workspace": private_workspace,
        },
    }


@router.get("/institutes/{institute_id}")
async def get_institute_detail(
    institute_id: str,
    actor: dict = Depends(require_platform_permission("platform.institutes.read")),
):
    await enforce_partner_owns_institute(actor, institute_id)
    data = await call_sp("fn_platform_get_institute_detail", "%s::UUID", (institute_id,))
    if not isinstance(data, dict) or not data.get("found"):
        raise HTTPException(status_code=404, detail="Institute not found")
    return {"success": True, "data": data}


@router.put("/institutes/{institute_id}/profile")
async def update_institute_profile(
    institute_id: str,
    body: InstituteProfileUpdateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.update")),
):
    await enforce_partner_owns_institute(actor, institute_id)
    if body.owner_password is not None and body.owner_password.strip() and len(body.owner_password.strip()) < 8:
        raise HTTPException(status_code=400, detail="Owner password must be at least 8 characters")
    if body.custom_domain and body.custom_domain.strip():
        validate_institute_custom_domain(body.custom_domain)
    if body.owner_email and body.owner_email.strip():
        email_conflict = await _assert_owner_email_available_for_institute(body.owner_email, target_institute_id=institute_id)
        if email_conflict:
            raise HTTPException(status_code=409, detail=email_conflict)

    prev_rows = await exec_sql(
        "SELECT name, owner_email, owner_name FROM public.institutes WHERE id = %s::uuid AND deleted_at IS NULL LIMIT 1;",
        (institute_id,),
    )
    prev = prev_rows[0] if prev_rows else {}
    old_owner_email = str(prev.get("owner_email") or "").strip().lower()

    res = await call_sp(
        "fn_platform_update_institute_profile",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s, %s::JSONB, %s::JSONB, %s::JSONB, %s::UUID",
        (
            institute_id,
            body.name,
            body.institute_email,
            body.phone,
            body.address,
            body.board,
            body.custom_domain,
            body.owner_name,
            body.owner_email,
            json.dumps(body.branding) if body.branding is not None else None,
            json.dumps(body.academic_config) if body.academic_config is not None else None,
            json.dumps(body.module_toggles) if body.module_toggles is not None else None,
            actor["id"],
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 400), detail=(res or {}).get("error", "Institute update failed"))

    await record_platform_audit(actor, "INSTITUTE_UPDATED", "institutes", institute_id, target_institute_id=institute_id, request=request)
    owner_credentials_sync = await _sync_institute_owner_credentials(
        institute_id=institute_id,
        old_owner_email=old_owner_email,
        new_owner_email=body.owner_email or old_owner_email,
        owner_name=body.owner_name or str(prev.get("owner_name") or ""),
        owner_password=body.owner_password,
        institute_name=body.name or str(prev.get("name") or ""),
    )
    domain_probe = None
    try:
        from app.services.domain_service import (
            auto_sync_and_verify_saved_domain,
            invalidate_domain_cache,
            normalize_hostname,
            sync_nginx_portal_map,
        )
        invalidate_domain_cache()
        if body.custom_domain is not None:
            clean_dom = normalize_hostname(body.custom_domain)
            if not clean_dom:
                await exec_sql(
                    "UPDATE public.institutes SET custom_domain = NULL, updated_at = NOW() WHERE id = %s::uuid; "
                    "UPDATE public.institute_domains SET is_active = FALSE, is_primary = FALSE, updated_at = NOW() WHERE institute_id = %s::uuid;",
                    (institute_id, institute_id),
                    fetch=False,
                )
            else:
                await exec_sql(
                    "UPDATE public.institute_domains SET is_active = FALSE, is_primary = FALSE, updated_at = NOW() WHERE institute_id = %s::uuid AND LOWER(TRIM(domain)) <> LOWER(%s);",
                    (institute_id, clean_dom),
                    fetch=False,
                )
                domain_probe = await auto_sync_and_verify_saved_domain(
                    institute_id,
                    clean_dom,
                    request=request,
                    portal_type="admin",
                    actor_id=actor["id"],
                )
        await sync_nginx_portal_map()
    except Exception as dom_exc:
        logger.warning("[inst_profile_update] domain sync warning for %s: %s", institute_id, dom_exc)
    try:
        from app.services.master_hub_client import normalize_hostname as _nh  # optional
    except Exception:
        pass
    try:
        from app.services.master_hub_client import schedule_master_sync
        eff_email = (body.owner_email or old_owner_email or "").strip().lower()
        pid_rows = await exec_sql("SELECT partner_id::text AS pid FROM public.institutes WHERE id = %s::uuid LIMIT 1;", (institute_id,))
        resolved_pid = str((pid_rows[0] or {}).get("pid") or "").strip() if pid_rows else ""
        if not resolved_pid:
            scope_pid, _ = actor_partner_scope(actor)
            resolved_pid = str(scope_pid or "").strip()
        schedule_master_sync(
            organizations=[{
                "id": institute_id,
                "name": body.name or str(prev.get("name") or ""),
                "org_type": "INSTITUTE",
                "app_code": "edushamiit_admin",
                **({"parent_org_id": resolved_pid, "root_partner_id": resolved_pid, "partner_id": resolved_pid} if resolved_pid else {}),
                "primary_domain": (body.custom_domain or "").strip(),
                "owner_email": eff_email,
                "owner_name": body.owner_name or str(prev.get("owner_name") or ""),
            }],
            identities=[{
                "email": eff_email,
                "org_id": institute_id,
                "role_code": "super_admin",
                "portal_scope": "admin",
                "app_code": "edushamiit_admin",
                "full_name": body.owner_name or str(prev.get("owner_name") or ""),
                "password": body.owner_password or None,
                "source_stack": "edushamiit",
            }] if eff_email else [],
        )
    except Exception:
        pass
    return {"success": True, "data": {**res, "domain_probe": domain_probe, "owner_credentials_sync": owner_credentials_sync}}


@router.post("/institutes/{institute_id}/invite-admin")
async def issue_or_resend_institute_admin_invite(
    institute_id: str,
    body: InstituteAdminInviteRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.update")),
):
    await enforce_partner_owns_institute(actor, institute_id)
    if not body.email or "@" not in body.email:
        raise HTTPException(status_code=400, detail="Valid administrator email is required")

    raw_token = secrets.token_urlsafe(32)
    token_hash = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()
    res = await call_sp(
        "fn_platform_resend_or_issue_institute_invite",
        "%s::UUID, %s, %s, %s, %s, %s, %s::UUID",
        (institute_id, body.email, body.full_name, body.phone, body.role_name, token_hash, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Failed to issue invite"))

    urls = await _resolve_institute_activation_urls(institute_id, None, raw_token)
    activate_url = urls["activate_url"]
    portal_login_url = urls["portal_login_url"]

    email_sent = False
    try:
        email_svc = get_email_service()
        email_sent = bool(
            await asyncio.to_thread(
                email_svc.send_email,
                to_email=body.email.strip().lower(),
                subject=f"Activate your EduSHAMIIT Admin Account — {res.get('institute_name')}",
                html_content=(
                    f"<p>Hello {body.full_name},</p>"
                    f"<p>You have been invited as an administrator for <strong>{res.get('institute_name')}</strong>.</p>"
                    f"<p style='margin:16px 0;'><a href='{activate_url}' style='display:inline-block;padding:10px 18px;background:#2563EB;color:#FFFFFF;text-decoration:none;border-radius:6px;font-weight:600;'>Activate Admin Account</a></p>"
                    f"<p><strong>Activation Link:</strong> <a href='{activate_url}'>{activate_url}</a></p>"
                    f"<p><strong>Institute Portal URL:</strong> <a href='{portal_login_url}'>{portal_login_url}</a></p>"
                    f"<p>Or enter activation token <code>{raw_token}</code> within 72 hours.</p>"
                ),
            )
        )
        if not email_sent:
            logger.error("[inst_invite] EmailService returned False for %s (institute=%s)", body.email, institute_id)
    except Exception as mail_exc:
        logger.error("[inst_invite] Failed to send invite email to %s: %s", body.email, mail_exc, exc_info=True)
        email_sent = False

    await record_platform_audit(actor, "INSTITUTE_ADMIN_INVITED", "institute_admin_invitations", str(res.get("invitation_id")), target_institute_id=institute_id, request=request, metadata={"email_dispatched": email_sent})
    return {"success": True, "data": {**res, "activation_token": raw_token, "activation_url": activate_url, "portal_login_url": portal_login_url, "email_dispatched": email_sent}}


@router.post("/institutes/{institute_id}/invitations/{invitation_id}/revoke")
async def revoke_institute_admin_invite(
    institute_id: str,
    invitation_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.update")),
):
    await enforce_partner_owns_institute(actor, institute_id)
    res = await call_sp("fn_platform_revoke_institute_invite", "%s::UUID, %s::UUID", (institute_id, invitation_id))
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=404, detail=(res or {}).get("error", "Invitation not found"))
    await record_platform_audit(actor, "INSTITUTE_INVITATION_REVOKED", "institute_admin_invitations", invitation_id, target_institute_id=institute_id, request=request)
    return {"success": True, "data": res}


@router.put("/institutes/{institute_id}/configuration")
async def update_institute_configuration(
    institute_id: str,
    body: InstituteConfigurationUpdateRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.update")),
):
    await enforce_partner_owns_institute(actor, institute_id)
    if body.custom_domain and body.custom_domain.strip():
        from app.platform.domains import validate_institute_custom_domain_strict
        await validate_institute_custom_domain_strict(body.custom_domain, exclude_org_id=institute_id)

    res = await call_sp(
        "fn_platform_update_institute_configuration",
        "%s::UUID, %s, %s, %s, %s::BOOLEAN, %s::BOOLEAN, %s, %s::INT",
        (
            institute_id,
            body.system_name,
            body.timezone,
            body.date_format,
            body.enable_two_factor,
            body.send_renewal_reminders,
            body.custom_domain,
            body.auto_logout_minutes,
        ),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=int((res or {}).get("status_code") or 404), detail=(res or {}).get("error", "Institute configuration update failed"))
    domain_probe = None
    try:
        from app.services.domain_service import (
            auto_sync_and_verify_saved_domain,
            invalidate_domain_cache,
            normalize_hostname,
            sync_nginx_portal_map,
        )
        invalidate_domain_cache()
        if body.custom_domain is not None:
            clean_dom = normalize_hostname(body.custom_domain)
            if not clean_dom:
                await exec_sql(
                    "UPDATE public.institutes SET custom_domain = NULL, updated_at = NOW() WHERE id = %s::uuid; "
                    "UPDATE public.institute_domains SET is_active = FALSE, is_primary = FALSE, updated_at = NOW() WHERE institute_id = %s::uuid;",
                    (institute_id, institute_id),
                    fetch=False,
                )
            else:
                await exec_sql(
                    "UPDATE public.institute_domains SET is_active = FALSE, is_primary = FALSE, updated_at = NOW() WHERE institute_id = %s::uuid AND LOWER(TRIM(domain)) <> LOWER(%s);",
                    (institute_id, clean_dom),
                    fetch=False,
                )
                domain_probe = await auto_sync_and_verify_saved_domain(
                    institute_id,
                    clean_dom,
                    request=request,
                    portal_type="admin",
                    actor_id=actor["id"],
                )
        await sync_nginx_portal_map()
    except Exception as dom_exc:
        logger.warning("[inst_config_update] domain sync warning for %s: %s", institute_id, dom_exc)
    await record_platform_audit(actor, "INSTITUTE_CONFIGURATION_UPDATED", "system_configurations", institute_id, target_institute_id=institute_id, request=request)
    return {"success": True, "data": {**res, "domain_probe": domain_probe}}


@router.post("/institutes/{institute_id}/trial-extend")
async def extend_institute_trial_period(
    institute_id: str,
    body: TrialExtendRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage")),
):
    await enforce_partner_owns_institute(actor, institute_id)
    res = await call_sp(
        "fn_platform_extend_institute_trial",
        "%s::UUID, %s::INT, %s, %s::UUID",
        (institute_id, body.extra_days, body.reason, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to extend trial"))
    await record_platform_audit(actor, "INSTITUTE_TRIAL_EXTENDED", "institute_subscriptions", institute_id, target_institute_id=institute_id, reason=body.reason, request=request, metadata=res)
    return {"success": True, "data": res}


@router.post("/institutes/{institute_id}/status")
async def transition_institute_status(
    institute_id: str,
    body: InstituteStatusRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.suspend")),
):
    await enforce_partner_owns_institute(actor, institute_id)
    res = await call_sp(
        "fn_platform_update_institute_status",
        "%s::UUID, %s, %s, %s::UUID",
        (institute_id, body.action, body.reason, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Status update failed"))

    try:
        from app.services.domain_service import invalidate_domain_cache, sync_nginx_portal_map
        new_status = str(res.get("new_status") or body.action).strip().lower()
        is_arch = bool(res.get("archived")) or new_status in ("archived", "terminated")
        if not is_arch:
            if new_status in ("suspended", "inactive", "expired"):
                await exec_sql(
                    "UPDATE public.institute_domains SET is_active = FALSE, updated_at = NOW() WHERE institute_id = %s::uuid;",
                    (institute_id,),
                    fetch=False,
                )
            else:
                await exec_sql(
                    "UPDATE public.institute_domains SET is_active = TRUE, updated_at = NOW() WHERE institute_id = %s::uuid AND is_primary = TRUE;",
                    (institute_id,),
                    fetch=False,
                )
        invalidate_domain_cache()
        await sync_nginx_portal_map()
    except Exception as dom_exc:
        logger.warning("[inst_status_update] domain sync warning for %s: %s", institute_id, dom_exc)

    await record_platform_audit(
        actor,
        f"INSTITUTE_{body.action.upper()}",
        "institutes",
        institute_id,
        target_institute_id=institute_id,
        reason=body.reason,
        request=request,
        metadata=res,
    )
    return {"success": True, "data": res}


@router.post("/institutes/{institute_id}/approve")
async def approve_platform_institute(
    institute_id: str,
    request: Request,
    body: Optional[Dict[str, Any]] = None,
    actor: dict = Depends(require_platform_permission("platform.institutes.suspend")),
):
    reason = str((body or {}).get("reason") or "Approved via Platform Approvals inbox").strip()
    return await transition_institute_status(
        institute_id=institute_id,
        body=InstituteStatusRequest(action="activate", reason=reason),
        request=request,
        actor=actor,
    )


@router.post("/institutes/{institute_id}/reject")
async def reject_platform_institute(
    institute_id: str,
    request: Request,
    body: Optional[Dict[str, Any]] = None,
    actor: dict = Depends(require_platform_permission("platform.institutes.suspend")),
):
    reason = str((body or {}).get("reason") or "").strip()
    if not reason:
        raise HTTPException(status_code=400, detail="Rejection reason is mandatory")
    await enforce_partner_owns_institute(actor, institute_id)
    rows = await exec_sql(
        """
        UPDATE public.institutes
        SET subscription_status = 'rejected',
            suspension_reason = %s,
            updated_at = NOW()
        WHERE id = %s::uuid
          AND deleted_at IS NULL
        RETURNING id::TEXT AS id, name, subscription_status;
        """,
        (reason, institute_id),
    ) or []
    if not rows:
        raise HTTPException(status_code=404, detail="Institute not found")
    await record_platform_audit(
        actor,
        "INSTITUTE_REJECT",
        "institutes",
        institute_id,
        target_institute_id=institute_id,
        reason=reason,
        request=request,
        metadata=rows[0],
    )
    return {"success": True, "data": rows[0]}


@router.post("/institutes/bulk-status")
async def bulk_transition_institute_status(
    body: BulkInstituteStatusRequest,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.suspend")),
):
    if not body.institute_ids:
        raise HTTPException(status_code=400, detail="Select at least one institute")
    results = []
    for sid in body.institute_ids:
        await enforce_partner_owns_institute(actor, sid)
        res = await call_sp(
            "fn_platform_update_institute_status",
            "%s::UUID, %s, %s, %s::UUID",
            (sid, body.action, body.reason, actor["id"]),
        )
        results.append({"institute_id": sid, **(res or {})})
    try:
        from app.services.domain_service import invalidate_domain_cache, sync_nginx_portal_map
        disable_ids = []
        enable_ids = []
        for r in results:
            if not r.get("success"):
                continue
            sid = str(r["institute_id"])
            st = str(r.get("new_status") or body.action).strip().lower()
            if bool(r.get("archived")) or st in ("archived", "terminated"):
                continue
            if st in ("suspended", "inactive", "expired"):
                disable_ids.append(sid)
            else:
                enable_ids.append(sid)
        if disable_ids:
            await exec_sql(
                "UPDATE public.institute_domains SET is_active = FALSE, updated_at = NOW() WHERE institute_id = ANY(%s::uuid[]);",
                (disable_ids,),
                fetch=False,
            )
        if enable_ids:
            await exec_sql(
                "UPDATE public.institute_domains SET is_active = TRUE, updated_at = NOW() WHERE institute_id = ANY(%s::uuid[]) AND is_primary = TRUE;",
                (enable_ids,),
                fetch=False,
            )
        invalidate_domain_cache()
        await sync_nginx_portal_map()
    except Exception as dom_exc:
        logger.warning("[inst_bulk_status] domain sync warning: %s", dom_exc)
    await record_platform_audit(
        actor,
        f"INSTITUTE_BULK_{body.action.upper()}",
        "institutes",
        None,
        reason=body.reason,
        request=request,
        metadata={"institute_ids": body.institute_ids},
    )
    return {"success": True, "data": {"results": results}}


@router.post("/institutes/bulk-delete")
async def bulk_delete_institutes(
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.suspend")),
):
    institute_ids = [str(s) for s in (payload.get("institute_ids") or []) if s]
    if not institute_ids:
        raise HTTPException(status_code=400, detail="Select at least one institute")
    results = []
    for sid in institute_ids:
        await enforce_partner_owns_institute(actor, sid)
        res = await call_sp("fn_platform_delete_institute", "%s::UUID, %s::UUID", (sid, actor["id"])) or {}
        results.append({"institute_id": sid, **res})
    try:
        from app.services.domain_service import invalidate_domain_cache, sync_nginx_portal_map
        from app.services.master_hub_client import sync_to_master_hub

        invalidate_domain_cache()
        await sync_nginx_portal_map()
        released_all = []
        del_ids = []
        for r in results:
            if r.get("success") and r.get("institute_id"):
                del_ids.append(str(r["institute_id"]))
                released_all.extend(list(r.get("released_domains") or []))
        if del_ids:
            await sync_to_master_hub(deleted_org_ids=del_ids, deleted_domains=released_all)
    except Exception:
        pass
    await record_platform_audit(
        actor,
        "INSTITUTE_BULK_DELETED",
        "institutes",
        None,
        reason=str(payload.get("reason") or "Bulk institute archiving"),
        request=request,
        metadata={"institute_ids": institute_ids},
    )
    return {"success": True, "data": {"results": results, "deleted_count": sum(1 for r in results if r.get("success"))}}


@router.post("/institutes/bulk-restore")
async def bulk_restore_institutes(
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.suspend")),
):
    institute_ids = [str(s) for s in (payload.get("institute_ids") or []) if s]
    if not institute_ids:
        raise HTTPException(status_code=400, detail="Select at least one archived institute")
    pid, _ = actor_partner_scope(actor)
    results = []
    for sid in institute_ids:
        await enforce_partner_owns_institute(actor, sid, include_archived=True)
        res = await call_sp("fn_platform_restore_institute", "%s::UUID, %s::UUID, %s::UUID", (sid, actor["id"], pid)) or {}
        if res.get("success") and res.get("restored_domain"):
            try:
                from app.platform.domains import validate_institute_custom_domain_strict
                await validate_institute_custom_domain_strict(res["restored_domain"], exclude_org_id=sid)
            except HTTPException as exc:
                await exec_sql(
                    "DELETE FROM public.institute_domains WHERE institute_id = %s::uuid; "
                    "UPDATE public.institutes SET custom_domain = NULL WHERE id = %s::uuid;",
                    (sid, sid),
                    fetch=False,
                )
                res["restored_domain"] = None
                res["domain_conflict_skipped"] = True
                res["domain_conflict_reason"] = str(exc.detail)
        results.append({"institute_id": sid, **res})
    try:
        from app.services.domain_service import invalidate_domain_cache, sync_nginx_portal_map
        invalidate_domain_cache()
        await sync_nginx_portal_map()
    except Exception:
        pass
    await record_platform_audit(
        actor,
        "INSTITUTE_BULK_RESTORED",
        "institutes",
        None,
        reason=str(payload.get("reason") or "Bulk institute recovery from archive"),
        request=request,
        metadata={"institute_ids": institute_ids},
    )
    return {"success": True, "data": {"results": results, "restored_count": sum(1 for r in results if r.get("success"))}}


@router.post("/institutes/bulk-plan")
async def bulk_assign_institute_plan(
    payload: Dict[str, Any],
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.subscriptions.manage")),
):
    institute_ids = [str(s) for s in (payload.get("institute_ids") or []) if s]
    plan_code = str(payload.get("plan_code") or "").strip()
    billing_cycle = str(payload.get("billing_cycle") or "monthly").strip()
    reason = str(payload.get("reason") or f"Bulk plan update to {plan_code}")
    if not institute_ids or not plan_code:
        raise HTTPException(status_code=400, detail="institute_ids and plan_code are required")
    results = []
    for sid in institute_ids:
        await enforce_partner_owns_institute(actor, sid)
        res = await call_sp(
            "fn_platform_change_institute_subscription",
            "%s::UUID, %s, %s, %s, %s, %s::UUID",
            (sid, "change_plan", plan_code, billing_cycle, reason, actor["id"]),
        ) or {}
        results.append({"institute_id": sid, **res})
    await record_platform_audit(actor, "INSTITUTE_BULK_PLAN", "institute_subscriptions", None, reason=reason, request=request, metadata={"institute_ids": institute_ids, "plan_code": plan_code})
    return {"success": True, "data": {"results": results}}


async def delete_institute_tenant(
    institute_id: str,
    actor: dict,
    request: Request,
):
    """Soft-delete / archive an institute, release custom domains, preserve data for restore, and revoke sessions."""
    await enforce_partner_owns_institute(actor, institute_id)
    res = await call_sp(
        "fn_platform_delete_institute",
        "%s::UUID, %s::UUID",
        (institute_id, actor["id"]),
    )
    if not isinstance(res, dict) or not res.get("success"):
        status_code = int((res or {}).get("status_code") or 404)
        raise HTTPException(status_code=status_code, detail=(res or {}).get("error", "Institute not found"))
    try:
        from app.services.domain_service import invalidate_domain_cache, sync_nginx_portal_map
        from app.services.master_hub_client import sync_to_master_hub

        invalidate_domain_cache()
        await sync_nginx_portal_map()
        await sync_to_master_hub(
            deleted_org_ids=[str(institute_id)],
            deleted_domains=list(res.get("released_domains") or []),
        )
    except Exception as dom_exc:
        logger.warning("[inst_delete] domain sync warning: %s", dom_exc)
    await record_platform_audit(
        actor,
        "INSTITUTE_ARCHIVED",
        "institutes",
        institute_id,
        request=request,
        metadata={"released_domains": res.get("released_domains") or []},
    )
    return {"success": True, "detail": "Institute archived successfully", "data": res}


@router.delete("/institutes/{institute_id}")
async def delete_institute_endpoint(
    institute_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.delete")),
):
    return await delete_institute_tenant(institute_id, actor, request)


@router.post("/institutes/{institute_id}/restore")
async def restore_archived_institute_endpoint(
    institute_id: str,
    request: Request,
    actor: dict = Depends(require_platform_permission("platform.institutes.suspend")),
):
    """Restore an archived institute cleanly and re-attach its previous domain only if still unclaimed."""
    await enforce_partner_owns_institute(actor, institute_id, include_archived=True)
    pid, _ = actor_partner_scope(actor)
    res = await call_sp(
        "fn_platform_restore_institute",
        "%s::UUID, %s::UUID, %s::UUID",
        (institute_id, actor["id"], pid),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("status_code") or 400), detail=res.get("error") or "Failed to restore institute")

    if res.get("restored_domain"):
        try:
            from app.platform.domains import validate_institute_custom_domain_strict
            await validate_institute_custom_domain_strict(res["restored_domain"], exclude_org_id=institute_id)
        except HTTPException as exc:
            await exec_sql(
                "DELETE FROM public.institute_domains WHERE institute_id = %s::uuid; "
                "UPDATE public.institutes SET custom_domain = NULL WHERE id = %s::uuid;",
                (institute_id, institute_id),
                fetch=False,
            )
            res["restored_domain"] = None
            res["domain_conflict_skipped"] = True
            res["domain_conflict_reason"] = str(exc.detail)

    try:
        from app.services.domain_service import invalidate_domain_cache, sync_nginx_portal_map
        from app.services.master_hub_client import sync_to_master_hub

        invalidate_domain_cache()
        await sync_nginx_portal_map()
        await sync_to_master_hub(
            organizations=[{
                "id": str(institute_id),
                "name": res.get("name") or "Institute",
                "org_type": "INSTITUTE",
                "status": res.get("status") or "active",
                "primary_domain": res.get("restored_domain") or "",
                "parent_org_id": pid,
            }],
            domains=[{
                "org_id": str(institute_id),
                "domain": res["restored_domain"],
                "portal_type": "admin",
                "is_primary": True,
                "is_active": True,
            }] if res.get("restored_domain") else [],
        )
    except Exception:
        pass
    await record_platform_audit(actor, "INSTITUTE_RESTORED", "institutes", institute_id, target_institute_id=institute_id, request=request, metadata=res)
    return {"success": True, "detail": "Institute restored successfully", "data": res}


@router.get("/institute-users")
async def list_institute_users_overview(
    institute_id: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    role: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(25, ge=1, le=200),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    actor: dict = Depends(require_platform_permission("platform.institutes.read")),
):
    if institute_id:
        await enforce_partner_owns_institute(actor, institute_id)
    else:
        _, is_root = actor_partner_scope(actor)
        if not is_root:
            raise HTTPException(status_code=400, detail="institute_id is required for partner accounts")
    sd = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"
    data = await call_sp(
        "fn_platform_list_institute_users",
        "%s::UUID, %s, %s, %s, %s::INT, %s::INT, %s, %s",
        (institute_id, search, role, status, page, page_size, sort_by or "created_at", sd),
    )
    return {"success": True, "data": data or {"items": [], "total": 0, "page": page, "page_size": page_size}}
