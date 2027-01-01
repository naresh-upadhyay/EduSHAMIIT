"""
Platform Owner Authentication, MFA Verification & Institute Admin Invitation Activation
==================================================================================
Uses shared Supabase Auth credentials (no separate password system) while
maintaining isolated platform sessions (`platform_admin_sessions`), login history
(`platform_login_history`), and invite-based institute admin onboarding.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import secrets
import struct
import time
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from jose import jwt
from pydantic import BaseModel

from app.config import settings
from app.core.platform_security import (
    decode_jwt_payload,
    get_platform_user,
    record_platform_audit,
)
from app.services.db_pool import call_sp
from app.services.platform_otp_service import (
    issue_platform_otp,
    reset_platform_password_with_otp,
    verify_platform_otp,
)
from app.services.supabase_client import get_supabase

router = APIRouter(prefix="/auth", tags=["Platform Auth"])

JWT_SECRET = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET


class PlatformLoginRequest(BaseModel):
    email: str
    password: str
    totp_code: Optional[str] = None


class PlatformMfaVerifyRequest(BaseModel):
    mfa_token: str
    totp_code: Optional[str] = None
    code: Optional[str] = None


class AcceptInvitationRequest(BaseModel):
    token: str
    password: str
    full_name: Optional[str] = None
    phone: Optional[str] = None


class PlatformSendOtpRequest(BaseModel):
    identifier: str
    user_name: Optional[str] = None


class PlatformVerifyOtpRequest(BaseModel):
    identifier: str
    otp: str


class PlatformResetPasswordRequest(BaseModel):
    identifier: str
    otp: str
    new_password: str


class PlatformVerifyLoginOtpRequest(BaseModel):
    identifier: str
    otp: str
    role: Optional[str] = None


def _verify_totp(secret: str, code: str, window: Optional[int] = None, step: int = 30) -> bool:
    from app.services.mfa_sync_service import verify_totp_code

    return verify_totp_code(secret, code, window=window, step=step)


def _parse_ua(request: Request) -> tuple[str, str, str]:
    ua = request.headers.get("user-agent", "") or ""
    ip = request.headers.get("x-forwarded-for") or (request.client.host if request.client else "127.0.0.1")
    if "," in ip:
        ip = ip.split(",")[0].strip()
    ua_l = ua.lower()
    device = "Windows" if "windows" in ua_l else ("MacOS" if "mac" in ua_l else ("Linux" if "linux" in ua_l else "Unknown"))
    browser = "Edge" if "edg" in ua_l else ("Chrome" if "chrome" in ua_l else ("Firefox" if "firefox" in ua_l else "Web/App"))
    return ip, ua, f"{device}|{browser}"


def _mint_platform_jwt(
    user_id: str,
    email: str,
    jti: str,
    roles: list,
    mfa_pending: bool = False,
    hours: int = 12,
    partner_id: Optional[str] = None,
) -> tuple[str, datetime]:
    exp = datetime.now(timezone.utc) + timedelta(minutes=10 if mfa_pending else hours * 60)
    is_owner_role = any(
        (isinstance(r, dict) and bool(r.get("is_system_owner")))
        or (isinstance(r, str) and r.strip().upper() in ("PLATFORM_OWNER", "PLATFORM_SUPER_ADMIN", "PARTNER_OWNER"))
        for r in (roles or [])
    )
    claims: Dict[str, Any] = {
        "sub": user_id,
        "email": email,
        "role": "platform_owner" if is_owner_role else "platform_staff",
        "token_domain": "platform",
        "jti": jti,
        "mfa_pending": mfa_pending,
        "exp": exp,
    }
    if partner_id:
        claims["partner_id"] = str(partner_id)
    token = jwt.encode(
        claims,
        JWT_SECRET,
        algorithm="HS256",
    )
    return token, exp


async def _finalize_platform_login_session(
    *,
    identity: Dict[str, Any],
    user_id: str,
    email: str,
    request: Request,
    totp_code: Optional[str] = None,
    refresh_token: Optional[str] = None,
    audit_action: str = "PLATFORM_LOGIN_SUCCESS",
) -> Dict[str, Any]:
    ip, ua, dev_browser = _parse_ua(request)
    device_name, browser_name = dev_browser.split("|", 1)
    jti = str(uuid.uuid4())
    roles = identity.get("roles") or []

    from app.services.mfa_sync_service import (
        resolve_effective_mfa_state,
        verify_effective_mfa_code,
    )
    mfa_state = await resolve_effective_mfa_state(email)
    if identity.get("mfa_enabled") or mfa_state.get("enabled"):
        if totp_code:
            mfa_kind = await verify_effective_mfa_code(email, totp_code)
            if not mfa_kind:
                await record_platform_audit(identity, "PLATFORM_MFA_FAILED", "platform_auth", user_id, status="failed", request=request)
                raise HTTPException(status_code=401, detail="Invalid or expired MFA verification code")
        else:
            mfa_token, _ = _mint_platform_jwt(user_id, email, jti, roles, mfa_pending=True, partner_id=identity.get("partner_id"))
            return {
                "success": True,
                "mfa_required": True,
                "mfa_token": mfa_token,
                "data": {"mfa_required": True, "mfa_token": mfa_token, "email": email},
            }

    token, exp = _mint_platform_jwt(user_id, email, jti, roles, mfa_pending=False, partner_id=identity.get("partner_id"))
    reg = await call_sp(
        "fn_platform_register_login_session",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s::BOOLEAN, %s::TIMESTAMPTZ",
        (user_id, email, jti, ip, ua, device_name, browser_name, bool(identity.get("mfa_enabled")), exp.isoformat()),
    )
    await record_platform_audit(
        identity,
        audit_action,
        "platform_auth",
        user_id,
        request=request,
        metadata={"suspicious": bool((reg or {}).get("is_suspicious")), "device": device_name, "browser": browser_name},
    )
    return {
        "success": True,
        "mfa_required": False,
        "data": {
            "token": token,
            "refresh_token": refresh_token,
            "session_id": (reg or {}).get("session_id"),
            "is_suspicious": bool((reg or {}).get("is_suspicious")),
            "user": identity,
        },
    }


async def _enforce_partner_domain_user(
    request: Request,
    user_id: str,
    identity: Dict[str, Any],
) -> None:
    """Ensure a Partner user logging into a dedicated Partner custom domain belongs to that Partner."""
    from app.services.db_pool import exec_sql
    from app.services.domain_service import extract_request_hostname, resolve_tenant_by_host

    req_host, _ = extract_request_hostname(request)
    tenant = await resolve_tenant_by_host(req_host) if req_host else None
    try:
        p_rows = await exec_sql(
            "SELECT partner_id::text AS partner_id FROM public.federated_partner_users WHERE platform_user_id = %s::uuid;",
            (user_id,),
        )
    except Exception:
        p_rows = []
    allowed_partner_ids = {
        str(r.get("partner_id") or "").strip().lower()
        for r in (p_rows or [])
        if str(r.get("partner_id") or "").strip()
    }
    if tenant and (
        tenant.get("is_partner_domain")
        or str(tenant.get("portal_type") or "").lower() in ("partner", "partners_console")
    ):
        tenant_partner_id = str(tenant.get("partner_id") or tenant.get("institute_id") or "").strip().lower()
        if tenant_partner_id:
            id_pid = str(identity.get("partner_id") or "").strip().lower()
            if tenant_partner_id not in allowed_partner_ids and id_pid != tenant_partner_id:
                raise HTTPException(
                    status_code=403,
                    detail=f"Access denied: Your Partner account is not authorized for '{req_host}'.",
                )
            identity["partner_id"] = tenant_partner_id
            identity["is_root_platform_owner"] = False
            identity["all_institutes_scope"] = False
            all_pids = sorted({*allowed_partner_ids, tenant_partner_id})
            identity["allowed_partner_ids"] = all_pids
    elif identity.get("partner_id"):
        all_pids = sorted({*allowed_partner_ids, str(identity["partner_id"]).strip().lower()})
        identity["allowed_partner_ids"] = all_pids
    elif allowed_partner_ids and not (
        bool(identity.get("is_platform_owner"))
        and not identity.get("partner_id")
        and bool(identity.get("all_institutes_scope", True))
    ):
        identity["partner_id"] = sorted(allowed_partner_ids)[0]
        identity["is_root_platform_owner"] = False
        identity["all_institutes_scope"] = False
        identity["allowed_partner_ids"] = sorted(allowed_partner_ids)

    # Reject Partner-scoped accounts attempting to sign into SHAMIIT Company HQ host
    from app.services.domain_service import is_local_or_ip_host, is_reserved_platform_host
    if req_host and not is_local_or_ip_host(req_host) and is_reserved_platform_host(req_host):
        is_owner = bool(identity.get("is_platform_owner")) or bool(identity.get("is_root_platform_owner"))
        all_scope = bool(identity.get("all_institutes_scope"))
        if (identity.get("partner_id") or allowed_partner_ids or not all_scope) and not is_owner:
            raise HTTPException(
                status_code=403,
                detail="Access denied: Partner accounts cannot sign in to the SHAMIIT Company Portal. Please sign in at your organization's custom domain.",
            )

    eff_pid = str(identity.get("partner_id") or "").strip()
    if eff_pid:
        fp_chk = await exec_sql(
            """
            SELECT deleted_at, LOWER(COALESCE(status, 'active')) AS status
            FROM public.federated_partners
            WHERE id = %s::uuid
            LIMIT 1;
            """,
            (eff_pid,),
        )
        if fp_chk:
            fp_st = str(fp_chk[0].get("status") or "active").lower()
            if fp_chk[0].get("deleted_at") is not None or fp_st in ("archived", "terminated", "cancelled", "suspended"):
                raise HTTPException(
                    status_code=403,
                    detail=f"Partner organization is {fp_st if fp_st != 'active' else 'archived'}. Contact SHAMIIT Support.",
                )


def _is_valid_uuid_str(val: Any) -> bool:
    if not val:
        return False
    try:
        uuid.UUID(str(val).strip())
        return True
    except Exception:
        return False


async def _ensure_local_platform_user_from_central(
    *,
    email: str,
    central_data: Dict[str, Any],
    fallback_full_name: str = "",
) -> Optional[str]:
    """
    Idempotently mirror a verified SHAMIIT Master Central Identity response into local
    EduSHAMIIT tables (federated_partners, auth.users, platform_users,
    federated_partner_users, platform_user_roles).
    Only call AFTER Master has verified credentials/MFA/OTP/Google and domain access.
    """
    from app.services.db_pool import exec_one, exec_sql
    from app.services.domain_service import invalidate_domain_cache, normalize_hostname

    clean_email = (email or "").strip().lower()
    if not clean_email or "@" not in clean_email:
        return None

    c_user = central_data.get("user") if isinstance(central_data.get("user"), dict) else {}
    c_org = central_data.get("organization") if isinstance(central_data.get("organization"), dict) else {}
    if not c_org and isinstance(central_data.get("primary_organization"), dict):
        c_org = central_data["primary_organization"]
    c_domain_org = (
        central_data.get("domain_organization")
        if isinstance(central_data.get("domain_organization"), dict)
        else {}
    )
    c_memberships = central_data.get("memberships") if isinstance(central_data.get("memberships"), list) else []

    raw_orgs: list[Dict[str, Any]] = []
    if c_org:
        raw_orgs.append(c_org)
    if c_domain_org:
        raw_orgs.append(c_domain_org)
    for m in c_memberships:
        if isinstance(m, dict):
            raw_orgs.append(m)

    partner_orgs: Dict[str, Dict[str, Any]] = {}
    is_hq_root = bool(
        c_user.get("is_company_owner")
        or (
            c_user.get("is_platform_owner")
            and str(c_org.get("org_type") or c_user.get("org_type") or "").upper() == "COMPANY_HQ"
        )
    )

    for org in raw_orgs:
        org_type = str(org.get("org_type") or "").strip().upper()
        role_code = str(org.get("role_code") or "").strip().lower()
        oid = str(org.get("org_id") or org.get("id") or "").strip()
        if org_type == "COMPANY_HQ" and role_code in ("company_owner", "platform_owner", "super_admin"):
            is_hq_root = True
        if org_type != "PARTNER" or not _is_valid_uuid_str(oid):
            continue
        prev = partner_orgs.get(oid, {})
        partner_orgs[oid] = {
            "id": oid,
            "name": str(org.get("org_name") or org.get("name") or prev.get("name") or "Partner Portal").strip(),
            "code": str(org.get("org_code") or org.get("code") or prev.get("code") or f"PRT-{oid[:6].upper()}").strip(),
            "domain": normalize_hostname(
                str(org.get("org_domain") or org.get("primary_domain") or org.get("domain") or prev.get("domain") or "")
            ),
            "status": str(org.get("org_status") or org.get("status") or prev.get("status") or "active").strip().lower(),
        }

    # Only provision accounts that actually hold PARTNER or HQ platform/owner access
    if not partner_orgs and not is_hq_root:
        return None

    # 1. Upsert all authorized PARTNER orgs into public.federated_partners
    for pid, pinfo in partner_orgs.items():
        dom = pinfo["domain"]
        if dom:
            await exec_sql(
                """
                UPDATE public.federated_partners
                SET primary_domain = NULL, updated_at = NOW()
                WHERE id <> %s::uuid
                  AND LOWER(TRIM(COALESCE(primary_domain, ''))) = LOWER(%s);
                """,
                (pid, dom),
                fetch=False,
            )
        await exec_sql(
            """
            INSERT INTO public.federated_partners
                (id, company_name, partner_code, status, primary_domain, archived_primary_domain, deleted_at, updated_at)
            VALUES (%s::uuid, %s, %s, %s, %s, %s, NULL, NOW())
            ON CONFLICT (id) DO UPDATE SET
                company_name = COALESCE(NULLIF(EXCLUDED.company_name, ''), public.federated_partners.company_name),
                partner_code = COALESCE(NULLIF(EXCLUDED.partner_code, ''), public.federated_partners.partner_code),
                status = COALESCE(NULLIF(EXCLUDED.status, ''), public.federated_partners.status),
                primary_domain = COALESCE(NULLIF(EXCLUDED.primary_domain, ''), public.federated_partners.primary_domain),
                archived_primary_domain = COALESCE(NULLIF(EXCLUDED.archived_primary_domain, ''), public.federated_partners.archived_primary_domain),
                deleted_at = NULL,
                updated_at = NOW();
            """,
            (pid, pinfo["name"], pinfo["code"], pinfo["status"], dom or None, dom or None),
            fetch=False,
        )
    if partner_orgs:
        invalidate_domain_cache()

    # 2. Ensure local platform_users (+ backing auth.users row) exists without clobbering existing flags
    full_name = str(c_user.get("full_name") or fallback_full_name or clean_email.split("@")[0]).strip()
    existing_pu = await exec_one(
        """
        SELECT id::text AS id, is_platform_owner, partner_id::text AS partner_id, status
        FROM public.platform_users
        WHERE LOWER(email) = LOWER(%s) AND deleted_at IS NULL
        ORDER BY COALESCE(is_platform_owner, FALSE) DESC, created_at ASC
        LIMIT 1;
        """,
        (clean_email,),
    )
    user_id = str(existing_pu["id"]) if existing_pu else ""
    primary_partner_id = None
    if str(c_org.get("org_type") or "").upper() == "PARTNER" and _is_valid_uuid_str(c_org.get("org_id") or c_org.get("id")):
        primary_partner_id = str(c_org.get("org_id") or c_org.get("id")).strip()
    elif partner_orgs:
        primary_partner_id = next(iter(partner_orgs.keys()))

    if not user_id:
        existing_au = await exec_one(
            "SELECT id::text AS id FROM auth.users WHERE LOWER(email) = LOWER(%s) AND deleted_at IS NULL LIMIT 1;",
            (clean_email,),
        )
        if existing_au and existing_au.get("id"):
            user_id = str(existing_au["id"])
        else:
            sb = get_supabase()
            auth_resp = await sb.auth().admin_create_user(
                {
                    "email": clean_email,
                    "password": secrets.token_urlsafe(18) + "A1#",
                    "email_confirm": True,
                    "user_metadata": {
                        "full_name": full_name,
                        "email_verified": True,
                        **({"partner_id": primary_partner_id} if (primary_partner_id and not is_hq_root) else {}),
                    },
                }
            )
            user_id = str(auth_resp.user.id)

        await exec_sql(
            """
            INSERT INTO public.platform_users (
                id, email, full_name, department, designation, status,
                is_platform_owner, all_institutes_scope, partner_id, mfa_enabled, mfa_enforced
            ) VALUES (
                %s::uuid, %s, %s, %s, %s, 'active',
                %s, %s, %s::uuid, FALSE, FALSE
            )
            ON CONFLICT (id) DO UPDATE SET
                email = EXCLUDED.email,
                full_name = COALESCE(NULLIF(public.platform_users.full_name, ''), EXCLUDED.full_name),
                updated_at = NOW();
            """,
            (
                user_id,
                clean_email,
                full_name,
                "Executive Leadership" if is_hq_root else "Partner Operations",
                "Platform Owner" if is_hq_root else "Partner Owner",
                bool(is_hq_root),
                bool(is_hq_root),
                None if is_hq_root else primary_partner_id,
            ),
            fetch=False,
        )

    # 3. Upsert ALL authorized PARTNER memberships into public.federated_partner_users
    for pid, pinfo in partner_orgs.items():
        if pinfo["status"] in ("archived", "terminated", "cancelled"):
            continue
        await exec_sql(
            """
            INSERT INTO public.federated_partner_users (platform_user_id, partner_id, email, updated_at)
            VALUES (%s::uuid, %s::uuid, %s, NOW())
            ON CONFLICT (platform_user_id, partner_id) DO UPDATE SET
                email = EXCLUDED.email,
                updated_at = NOW();
            """,
            (user_id, pid, clean_email),
            fetch=False,
        )

    # 4. Ensure appropriate role assignment without stripping existing roles
    if is_hq_root:
        role_row = await exec_one(
            """
            SELECT id::text AS id FROM public.platform_roles
            WHERE code IN ('PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN') AND is_active = TRUE
            ORDER BY CASE WHEN code = 'PLATFORM_OWNER' THEN 0 ELSE 1 END
            LIMIT 1;
            """
        )
    else:
        role_row = await exec_one(
            """
            SELECT id::text AS id FROM public.platform_roles
            WHERE code IN ('PARTNER_OWNER', 'PLATFORM_SUPER_ADMIN') AND is_active = TRUE
            ORDER BY CASE WHEN code = 'PARTNER_OWNER' THEN 0 ELSE 1 END
            LIMIT 1;
            """
        )
    if role_row and role_row.get("id"):
        await exec_sql(
            """
            INSERT INTO public.platform_user_roles (platform_user_id, role_id, is_active)
            VALUES (%s::uuid, %s::uuid, TRUE)
            ON CONFLICT (platform_user_id, role_id) DO UPDATE SET is_active = TRUE;
            """,
            (user_id, role_row["id"]),
            fetch=False,
        )

    return user_id


@router.post("/login")
async def platform_login(body: PlatformLoginRequest, request: Request):
    from app.services.db_pool import exec_one
    from app.services.domain_service import (
        assert_domain_tenant_match,
        extract_request_hostname,
    )
    from app.services.master_hub_client import proxy_central_identity_post

    assert_domain_tenant_match(request, None, is_platform_login=True)

    email = body.email.strip().lower()
    if not email or not body.password:
        raise HTTPException(status_code=400, detail="Email and password are required")

    ip, ua, _ = _parse_ua(request)
    req_host, _ = extract_request_hostname(request)

    # 1. Authenticate centrally via SHAMIIT Master Identity Hub (shamiit.com/api/identity/login)
    central_res = await proxy_central_identity_post(
        "/login",
        {
            "email": email,
            "password": body.password,
            "host": req_host or "",
            "app_code": "edushamiit_partners",
            **({"totp_code": body.totp_code} if body.totp_code else {}),
        },
    )
    if isinstance(central_res, dict):
        c_status = int(central_res.get("status_code") or 0)
        c_body = central_res.get("body") if isinstance(central_res.get("body"), dict) else {}
        c_detail = str(c_body.get("detail") or "")
        if c_status == 200 and (c_body.get("mfa_required") or (c_body.get("data") or {}).get("mfa_required")):
            mfa_token = str(c_body.get("mfa_token") or (c_body.get("data") or {}).get("mfa_token") or "")
            return {
                "success": True,
                "mfa_required": True,
                "mfa_token": mfa_token,
                "auth_provider": "central_shamiit",
                "data": {"mfa_required": True, "mfa_token": mfa_token, "email": email},
            }
        if c_status == 200 and c_body.get("success"):
            c_data = c_body.get("data") if isinstance(c_body.get("data"), dict) else {}
            user_id = await _ensure_local_platform_user_from_central(
                email=email,
                central_data=c_data,
            )
            if not user_id:
                local_row = await exec_one(
                    "SELECT id::text FROM public.platform_users WHERE LOWER(email) = %s AND deleted_at IS NULL LIMIT 1;",
                    (email,),
                )
                user_id = str(local_row["id"]) if local_row else None
            if not user_id:
                raise HTTPException(
                    status_code=403,
                    detail="This account is not authorized for Platform Owner Administration",
                )
            identity = await call_sp("fn_platform_resolve_identity", "%s::UUID", (user_id,))
            if not isinstance(identity, dict) or not identity.get("is_platform_user"):
                raise HTTPException(
                    status_code=403,
                    detail="This account is not authorized for Platform Owner Administration",
                )
            if str(identity.get("status") or "").lower() != "active":
                raise HTTPException(status_code=403, detail="Platform account is disabled or suspended")
            c_memberships = c_data.get("memberships") if isinstance(c_data.get("memberships"), list) else []
            if c_memberships:
                identity["memberships"] = c_memberships
            await _enforce_partner_domain_user(request, user_id, identity)
            session_resp = await _finalize_platform_login_session(
                identity=identity,
                user_id=user_id,
                email=email,
                request=request,
                totp_code=body.totp_code,
                audit_action="PLATFORM_CENTRAL_LOGIN_SUCCESS",
            )
            if isinstance(session_resp, dict) and isinstance(session_resp.get("data"), dict):
                session_resp["auth_provider"] = "central_shamiit"
                if c_data.get("access_token") or c_data.get("token"):
                    session_resp["data"]["central_token"] = c_data.get("access_token") or c_data.get("token")
            return session_resp
        elif c_status == 403 or (c_status == 401 and "mfa" in c_detail.lower()):
            raise HTTPException(status_code=c_status, detail=c_detail or "Authentication denied by central identity service")

    # 2. Fallback to local Supabase GoTrue auth for accounts not yet synced to central hub
    sb = get_supabase()

    try:
        auth_resp = await sb.auth().sign_in_with_password({"email": email, "password": body.password})
    except Exception:
        await call_sp(
            "fn_platform_record_audit",
            "%s::UUID, %s, %s, %s, %s::UUID, %s::UUID, %s, %s, %s, %s::UUID, %s, %s, %s, %s, %s, %s::JSONB, %s::UUID",
            (None, "platform_user", email, email, None, None, "PLATFORM_LOGIN_FAILED", "platform_auth", email, None, "Invalid credentials", None, ip, ua, "failed", "{}", None),
        )
        raise HTTPException(status_code=401, detail="Invalid platform credentials")

    user_id = str(auth_resp.user.id)
    identity = await call_sp("fn_platform_resolve_identity", "%s::UUID", (user_id,))
    if not isinstance(identity, dict) or not identity.get("is_platform_user"):
        raise HTTPException(status_code=403, detail="This account is not authorized for Platform Owner Administration")

    if str(identity.get("status") or "").lower() != "active":
        raise HTTPException(status_code=403, detail="Platform account is disabled or suspended")

    await _enforce_partner_domain_user(request, user_id, identity)

    return await _finalize_platform_login_session(
        identity=identity,
        user_id=user_id,
        email=email,
        request=request,
        totp_code=body.totp_code,
        refresh_token=auth_resp.session.refresh_token if auth_resp.session else None,
    )


@router.post("/verify-mfa")
async def platform_verify_mfa(body: PlatformMfaVerifyRequest, request: Request):
    from app.services.db_pool import exec_one, exec_sql
    from app.services.domain_service import (
        assert_domain_tenant_match,
        extract_request_hostname,
    )
    from app.services.master_hub_client import proxy_central_identity_post

    assert_domain_tenant_match(request, None, is_platform_login=True)

    import json
    submitted_code = (body.totp_code or body.code or "").strip()
    if not submitted_code:
        raise HTTPException(status_code=400, detail="MFA verification code is required")

    # Try local MFA challenge token first; if not signed by local key, verify via central shamiit.com hub
    payload = None
    try:
        payload = decode_jwt_payload(body.mfa_token)
    except HTTPException:
        payload = None

    if not payload or payload.get("mfa_pending") is not True:
        req_host, _ = extract_request_hostname(request)
        central_res = await proxy_central_identity_post(
            "/mfa/verify",
            {
                "mfa_token": body.mfa_token,
                "totp_code": submitted_code,
                "code": submitted_code,
                "host": req_host or "",
            },
        )
        if not isinstance(central_res, dict):
            raise HTTPException(status_code=401, detail="Invalid or expired MFA challenge token")
        c_status = int(central_res.get("status_code") or 0)
        c_body = central_res.get("body") if isinstance(central_res.get("body"), dict) else {}
        if c_status != 200 or not c_body.get("success"):
            raise HTTPException(
                status_code=c_status if c_status in (400, 401, 403) else 401,
                detail=str(c_body.get("detail") or "Invalid 6-digit MFA code or backup code"),
            )
        c_data = c_body.get("data") if isinstance(c_body.get("data"), dict) else {}
        c_user = c_data.get("user") if isinstance(c_data.get("user"), dict) else {}
        c_email = str(c_user.get("email") or c_data.get("email") or "").strip().lower()
        if not c_email:
            raise HTTPException(status_code=401, detail="Central MFA response missing user email")
        user_id = await _ensure_local_platform_user_from_central(
            email=c_email,
            central_data=c_data,
        )
        if not user_id:
            local_row = await exec_one(
                "SELECT id::text, email FROM public.platform_users WHERE LOWER(email) = %s AND status = 'active' AND deleted_at IS NULL LIMIT 1;",
                (c_email,),
            )
            user_id = str(local_row["id"]) if local_row else None
        if not user_id:
            raise HTTPException(status_code=403, detail="Platform account not active on this portal")
        identity = await call_sp("fn_platform_resolve_identity", "%s::UUID", (user_id,))
        if not isinstance(identity, dict) or not identity.get("is_platform_user"):
            raise HTTPException(status_code=403, detail="Platform account not authorized on this portal")
        if str(identity.get("status") or "").lower() != "active":
            raise HTTPException(status_code=403, detail="Platform account not active on this portal")
        await _enforce_partner_domain_user(request, user_id, identity)
        jti = str(uuid.uuid4())
        ip, ua, dev_browser = _parse_ua(request)
        device_name, browser_name = dev_browser.split("|", 1)
        token, exp = _mint_platform_jwt(
            user_id,
            c_email,
            jti,
            identity.get("roles") or [],
            mfa_pending=False,
            partner_id=identity.get("partner_id"),
        )
        reg = await call_sp(
            "fn_platform_register_login_session",
            "%s::UUID, %s, %s, %s, %s, %s, %s, %s::BOOLEAN, %s::TIMESTAMPTZ",
            (user_id, c_email, jti, ip, ua, device_name, browser_name, True, exp.isoformat()),
        )
        await record_platform_audit(identity, "PLATFORM_CENTRAL_MFA_VERIFIED", "platform_auth", user_id, request=request)
        return {
            "success": True,
            "auth_provider": "central_shamiit",
            "data": {"token": token, "session_id": (reg or {}).get("session_id"), "user": identity},
        }

    user_id = str(payload["sub"])

    rows = await exec_sql(
        "SELECT email, mfa_secret_enc, mfa_backup_codes FROM public.platform_users WHERE id = %s::UUID AND status = 'active' AND deleted_at IS NULL",
        (user_id,),
    )
    if not rows:
        raise HTTPException(status_code=403, detail="Platform account not active")
    from app.services.mfa_sync_service import verify_effective_mfa_code
    verified = bool(await verify_effective_mfa_code(rows[0]["email"], submitted_code))
    if not verified:
        raise HTTPException(status_code=401, detail="Invalid or expired 6-digit MFA code or backup code")

    identity = await call_sp("fn_platform_resolve_identity", "%s::UUID", (user_id,))
    await _enforce_partner_domain_user(request, user_id, identity)
    jti = str(uuid.uuid4())
    ip, ua, dev_browser = _parse_ua(request)
    device_name, browser_name = dev_browser.split("|", 1)
    token, exp = _mint_platform_jwt(
        user_id,
        rows[0]["email"],
        jti,
        identity.get("roles") or [],
        mfa_pending=False,
        partner_id=identity.get("partner_id"),
    )
    reg = await call_sp(
        "fn_platform_register_login_session",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s::BOOLEAN, %s::TIMESTAMPTZ",
        (user_id, rows[0]["email"], jti, ip, ua, device_name, browser_name, True, exp.isoformat()),
    )
    await record_platform_audit(identity, "PLATFORM_MFA_VERIFIED", "platform_auth", user_id, request=request)
    return {
        "success": True,
        "data": {"token": token, "session_id": (reg or {}).get("session_id"), "user": identity},
    }


@router.get("/oauth/providers")
async def platform_list_oauth_providers(request: Request):
    """Report configured external OAuth providers for EduSHAMIIT Partners Portal (federated via shamiit.com)."""
    from app.services.master_hub_client import (
        fetch_master_oauth_providers,
        public_central_auth_base_url,
    )
    from app.services.mfa_sync_service import resolve_google_oauth_config

    cfg = resolve_google_oauth_config()
    central_base = public_central_auth_base_url(request)
    master_providers = await fetch_master_oauth_providers()
    master_google = (master_providers or {}).get("google") if isinstance(master_providers, dict) else {}
    if not isinstance(master_google, dict):
        master_google = {}

    central_enabled = bool(master_google.get("enabled"))
    enabled = bool(central_enabled or cfg["enabled"])
    auth_path = master_google.get("authorize_url") or cfg.get("authorize_url") or ("/api/auth/oauth/google/start" if enabled else None)
    start_url = (
        f"{central_base}/api/auth/oauth/google/start"
        if (central_enabled or (enabled and cfg.get("mode") == "vault_oauth2"))
        else (f"{central_base}{auth_path}" if (enabled and auth_path) else None)
    )
    return {
        "success": True,
        "data": {
            "central_auth_base_url": central_base,
            "google": {
                "enabled": enabled,
                "mode": "central_shamiit" if central_enabled else cfg["mode"],
                "client_id": (master_google.get("client_id") or cfg["client_id"]) if enabled else None,
                "authorize_url": auth_path,
                "central_auth_base_url": central_base,
                "start_url": start_url,
            }
        },
    }


@router.post("/oauth/google/exchange")
async def platform_google_oauth_exchange(request: Request, body: dict):
    """Verify Google OAuth ticket / GoTrue token / id_token, match existing platform user by email, and enforce 2FA."""
    from app.services.domain_service import (
        assert_domain_tenant_match,
        extract_request_hostname,
    )
    from app.services.master_hub_client import (
        proxy_central_identity_post,
        schedule_master_sync,
    )
    from app.services.mfa_sync_service import verify_google_oauth_token
    from app.services.db_pool import exec_one

    assert_domain_tenant_match(request, None, is_platform_login=True)
    verified = await verify_google_oauth_token(
        access_token=body.get("access_token"),
        id_token=body.get("id_token"),
        oauth_ticket=body.get("oauth_ticket"),
        code_verifier=body.get("code_verifier"),
    )
    email = verified["email"]
    req_host, _ = extract_request_hostname(request)
    row = await exec_one(
        "SELECT id::text FROM public.platform_users WHERE LOWER(email) = %s AND deleted_at IS NULL LIMIT 1;",
        (email,),
    )
    user_id = str(row["id"]) if row else None

    # Sync multi-org memberships from Master Central Identity Hub (and auto-provision if missing locally)
    ctx_res = await proxy_central_identity_post(
        "/resolve-context",
        {
            "email": email,
            "host": req_host or "",
            "app_code": "edushamiit_partners",
        },
    )
    if isinstance(ctx_res, dict) and int(ctx_res.get("status_code") or 0) == 200:
        ctx_body = ctx_res.get("body") if isinstance(ctx_res.get("body"), dict) else {}
        ctx_data = ctx_body.get("data") if isinstance(ctx_body.get("data"), dict) else {}
        ctx_memberships = ctx_data.get("memberships") if isinstance(ctx_data.get("memberships"), list) else []
        if ctx_data.get("is_custom_domain") and not ctx_data.get("is_unregistered_domain") and not ctx_memberships:
            raise HTTPException(
                status_code=403,
                detail=f"Access denied: Your Google account does not belong to '{req_host}'.",
            )
        if ctx_memberships:
            synced_uid = await _ensure_local_platform_user_from_central(
                email=email,
                central_data=ctx_data,
                fallback_full_name=str(verified.get("full_name") or ""),
            )
            if synced_uid:
                user_id = synced_uid

    if not user_id:
        raise HTTPException(status_code=403, detail="This Google account is not authorized for Partner/Platform Administration.")
    identity = await call_sp("fn_platform_resolve_identity", "%s::UUID", (user_id,))
    if not isinstance(identity, dict) or not identity.get("is_platform_user"):
        raise HTTPException(status_code=403, detail="This account is not authorized for Platform Administration.")
    if str(identity.get("status") or "").lower() != "active":
        raise HTTPException(status_code=403, detail="Platform account is disabled or suspended")
    await _enforce_partner_domain_user(request, user_id, identity)
    try:
        eff_pid = str(identity.get("partner_id") or "").strip()
        is_root_owner = bool(identity.get("is_platform_owner")) and not eff_pid
        schedule_master_sync(
            identities=[{
                "email": email,
                "org_id": eff_pid or "00000000-0000-0000-0000-000000000001",
                "role_code": "platform_owner" if (is_root_owner or eff_pid) else "platform_staff",
                "portal_scope": "partner" if eff_pid else "platform",
                "app_code": "edushamiit_partners",
                "full_name": str(identity.get("full_name") or verified.get("full_name") or ""),
                "auth_user_id": user_id,
                "external_user_id": user_id,
                "source_stack": "edushamiit",
            }]
        )
    except Exception:
        pass
    return await _finalize_platform_login_session(
        identity=identity,
        user_id=user_id,
        email=email,
        request=request,
        audit_action="PLATFORM_GOOGLE_LOGIN_SUCCESS",
    )


@router.post("/send-otp")
async def platform_send_otp(body: PlatformSendOtpRequest, request: Request):
    from app.services.domain_service import assert_domain_tenant_match
    assert_domain_tenant_match(request, None, is_platform_login=True)
    user, _, expires_in = await issue_platform_otp("password_reset", body.identifier)
    await _enforce_partner_domain_user(request, str(user["id"]), dict(user))
    await record_platform_audit(user, "PLATFORM_OTP_SENT", "platform_auth", user["id"], request=request)
    return {"success": True, "message": "OTP sent successfully", "expires_in": expires_in}


@router.post("/verify-otp")
async def platform_verify_otp(body: PlatformVerifyOtpRequest, request: Request):
    from app.services.domain_service import assert_domain_tenant_match
    assert_domain_tenant_match(request, None, is_platform_login=True)
    user = await verify_platform_otp(
        "password_reset",
        body.identifier,
        body.otp,
        allow_verified=False,
        consume=False,
    )
    await _enforce_partner_domain_user(request, str(user["id"]), dict(user))
    return {"success": True, "message": "OTP verified successfully"}


@router.post("/reset-password")
async def platform_reset_password(body: PlatformResetPasswordRequest, request: Request):
    from app.services.domain_service import assert_domain_tenant_match
    from app.services.master_hub_client import schedule_master_sync
    assert_domain_tenant_match(request, None, is_platform_login=True)
    pre_user = await verify_platform_otp(
        "password_reset",
        body.identifier,
        body.otp,
        allow_verified=True,
        consume=False,
    )
    await _enforce_partner_domain_user(request, str(pre_user["id"]), dict(pre_user))
    user = await reset_platform_password_with_otp(
        body.identifier, body.otp, body.new_password
    )
    try:
        schedule_master_sync(
            identities=[{
                "email": str(user.get("email") or body.identifier).strip().lower(),
                "full_name": str(user.get("full_name") or ""),
                "password": body.new_password,
                "source_stack": "edushamiit",
            }]
        )
    except Exception:
        pass
    await record_platform_audit(
        user, "PLATFORM_PASSWORD_RESET", "platform_auth", user["id"], request=request
    )
    return {"success": True, "message": "Password reset successfully"}


@router.post("/send-login-otp")
async def platform_send_login_otp(body: PlatformSendOtpRequest, request: Request):
    from app.services.domain_service import assert_domain_tenant_match, extract_request_hostname
    from app.services.db_pool import exec_one
    from app.services.master_hub_client import proxy_central_identity_post

    assert_domain_tenant_match(request, None, is_platform_login=True)
    ident_str = body.identifier.strip().lower()
    pu_row = await exec_one(
        "SELECT id::text, email, full_name, status, partner_id::text FROM public.platform_users WHERE (LOWER(email) = %s OR id::text = %s) AND deleted_at IS NULL LIMIT 1;",
        (ident_str, body.identifier.strip()),
    )
    if pu_row:
        await _enforce_partner_domain_user(request, str(pu_row["id"]), dict(pu_row))

    req_host, _ = extract_request_hostname(request)
    central_res = await proxy_central_identity_post(
        "/otp/send",
        {
            "identifier": (pu_row or {}).get("email") or body.identifier.strip(),
            "purpose": "login",
            "app_code": "edushamiit_partners",
            "host": req_host or "",
        },
    )
    if isinstance(central_res, dict) and int(central_res.get("status_code") or 0) == 200:
        c_body = central_res.get("body") if isinstance(central_res.get("body"), dict) else {}
        if c_body.get("success"):
            if pu_row:
                await record_platform_audit(pu_row, "PLATFORM_CENTRAL_LOGIN_OTP_SENT", "platform_auth", pu_row["id"], request=request)
            return {
                "success": True,
                "auth_provider": "central_shamiit",
                "message": str(c_body.get("message") or "OTP sent successfully"),
                "expires_in": int(c_body.get("expires_in") or 600),
            }
    elif isinstance(central_res, dict) and int(central_res.get("status_code") or 0) in (403, 429):
        c_body = central_res.get("body") if isinstance(central_res.get("body"), dict) else {}
        raise HTTPException(status_code=int(central_res["status_code"]), detail=str(c_body.get("detail") or "OTP request denied"))

    user, _, expires_in = await issue_platform_otp("login", body.identifier)
    await _enforce_partner_domain_user(request, str(user["id"]), dict(user))
    await record_platform_audit(user, "PLATFORM_LOGIN_OTP_SENT", "platform_auth", user["id"], request=request)
    return {"success": True, "message": "Login OTP sent successfully", "expires_in": expires_in}


@router.post("/verify-login-otp")
async def platform_verify_login_otp(body: PlatformVerifyLoginOtpRequest, request: Request):
    from app.services.domain_service import assert_domain_tenant_match, extract_request_hostname
    from app.services.db_pool import exec_one
    from app.services.master_hub_client import proxy_central_identity_post, schedule_master_sync

    assert_domain_tenant_match(request, None, is_platform_login=True)
    req_host, _ = extract_request_hostname(request)
    ident_str = body.identifier.strip().lower()
    pu_row = await exec_one(
        "SELECT id::text, email FROM public.platform_users WHERE (LOWER(email) = %s OR id::text = %s) AND deleted_at IS NULL LIMIT 1;",
        (ident_str, body.identifier.strip()),
    )

    central_res = await proxy_central_identity_post(
        "/otp/verify",
        {
            "identifier": (pu_row or {}).get("email") or body.identifier.strip(),
            "otp": body.otp.strip(),
            "purpose": "login",
            "app_code": "edushamiit_partners",
            "host": req_host or "",
        },
    )
    if isinstance(central_res, dict):
        c_status = int(central_res.get("status_code") or 0)
        c_body = central_res.get("body") if isinstance(central_res.get("body"), dict) else {}
        if c_status == 200 and (c_body.get("mfa_required") or (c_body.get("data") or {}).get("mfa_required")):
            mfa_token = str(c_body.get("mfa_token") or (c_body.get("data") or {}).get("mfa_token") or "")
            c_data = c_body.get("data") if isinstance(c_body.get("data"), dict) else {}
            c_email = str(
                (c_data.get("user") or {}).get("email")
                or c_data.get("email")
                or (pu_row or {}).get("email")
                or ident_str
            ).strip().lower()
            return {
                "success": True,
                "mfa_required": True,
                "mfa_token": mfa_token,
                "auth_provider": "central_shamiit",
                "data": {"mfa_required": True, "mfa_token": mfa_token, "email": c_email},
            }
        if c_status == 200 and c_body.get("success"):
            c_data = c_body.get("data") if isinstance(c_body.get("data"), dict) else {}
            c_email = str(
                (c_data.get("user") or {}).get("email")
                or c_data.get("email")
                or (pu_row or {}).get("email")
                or ident_str
            ).strip().lower()
            user_id = await _ensure_local_platform_user_from_central(
                email=c_email,
                central_data=c_data,
            )
            if not user_id:
                local_row = await exec_one(
                    "SELECT id::text, email FROM public.platform_users WHERE LOWER(email) = %s AND deleted_at IS NULL LIMIT 1;",
                    (c_email,),
                )
                user_id = str(local_row["id"]) if local_row else None
            if not user_id:
                raise HTTPException(status_code=403, detail="This account is not authorized for Partner/Platform Administration")
            identity = await call_sp("fn_platform_resolve_identity", "%s::UUID", (user_id,))
            if not isinstance(identity, dict) or not identity.get("is_platform_user"):
                raise HTTPException(status_code=403, detail="This account is not authorized for Platform Owner Administration")
            if str(identity.get("status") or "").lower() != "active":
                raise HTTPException(status_code=403, detail="Platform account is disabled or suspended")
            await _enforce_partner_domain_user(request, user_id, identity)
            return await _finalize_platform_login_session(
                identity=identity,
                user_id=user_id,
                email=c_email,
                request=request,
                audit_action="PLATFORM_CENTRAL_OTP_LOGIN_SUCCESS",
            )
        if c_status in (400, 403, 429):
            raise HTTPException(status_code=c_status, detail=str(c_body.get("detail") or "OTP verification failed"))

    user = await verify_platform_otp(
        "login",
        body.identifier,
        body.otp,
        allow_verified=False,
        consume=True,
    )
    user_id = str(user["id"])
    identity = await call_sp("fn_platform_resolve_identity", "%s::UUID", (user_id,))
    if not isinstance(identity, dict) or not identity.get("is_platform_user"):
        raise HTTPException(
            status_code=403,
            detail="This account is not authorized for Platform Owner Administration",
        )
    if str(identity.get("status") or "").lower() != "active":
        raise HTTPException(status_code=403, detail="Platform account is disabled or suspended")
    await _enforce_partner_domain_user(request, user_id, identity)
    try:
        eff_pid = str(identity.get("partner_id") or "").strip()
        schedule_master_sync(
            identities=[{
                "email": str(user["email"]).strip().lower(),
                "org_id": eff_pid or "00000000-0000-0000-0000-000000000001",
                "role_code": "platform_owner" if eff_pid else "platform_staff",
                "portal_scope": "partner" if eff_pid else "platform",
                "app_code": "edushamiit_partners",
                "full_name": str(identity.get("full_name") or ""),
                "auth_user_id": user_id,
                "external_user_id": user_id,
                "source_stack": "edushamiit",
            }]
        )
    except Exception:
        pass
    return await _finalize_platform_login_session(
        identity=identity,
        user_id=user_id,
        email=str(user["email"]).strip().lower(),
        request=request,
        audit_action="PLATFORM_OTP_LOGIN_SUCCESS",
    )


@router.get("/me")
async def platform_me(platform_user: Dict[str, Any] = Depends(get_platform_user)):
    return {"success": True, "data": platform_user}


@router.post("/refresh")
async def platform_refresh_session(request: Request, body: Optional[Dict[str, Any]] = None):
    """Refresh an active Partner/Platform JWT cleanly without forcing spurious 401 logouts."""
    from app.services.db_pool import exec_sql

    auth_hdr = (request.headers.get("Authorization") or "").strip()
    token_str = auth_hdr[7:].strip() if auth_hdr.startswith("Bearer ") else ""
    if not token_str and isinstance(body, dict):
        token_str = str(body.get("token") or body.get("refresh_token") or "").strip()
    if not token_str:
        raise HTTPException(status_code=401, detail="Not authenticated")

    try:
        platform_user = await get_platform_user(request)
    except HTTPException:
        # Try GoTrue refresh_token fallback when provided
        rtok = str((body or {}).get("refresh_token") or "").strip() if isinstance(body, dict) else ""
        if not rtok:
            raise HTTPException(status_code=401, detail="Session expired. Please sign in again.")
        sb = get_supabase()
        try:
            ref_res = await sb.auth().refresh_session(rtok)
            user_id = str(ref_res.user.id)
            identity = await call_sp("fn_platform_resolve_identity", "%s::UUID", (user_id,))
            if not isinstance(identity, dict) or not identity.get("is_platform_user"):
                raise HTTPException(status_code=403, detail="Platform administration privileges required")
            await _enforce_partner_domain_user(request, user_id, identity)
            return await _finalize_platform_login_session(
                identity=identity,
                user_id=user_id,
                email=str(identity.get("email") or ""),
                request=request,
                refresh_token=ref_res.session.refresh_token if ref_res.session else rtok,
                audit_action="PLATFORM_SESSION_REFRESHED",
            )
        except HTTPException:
            raise
        except Exception:
            raise HTTPException(status_code=401, detail="Session expired. Please sign in again.")

    jti = str(uuid.uuid4())
    is_owner_flag = bool(platform_user.get("is_platform_owner"))
    roles = [
        r if isinstance(r, dict) else {"code": str(r), "is_system_owner": is_owner_flag}
        for r in (platform_user.get("roles") or [])
    ] or ([{"code": "PLATFORM_OWNER", "is_system_owner": True}] if is_owner_flag else [])
    email = str(platform_user.get("email") or "").strip().lower()
    user_id = str(platform_user["id"])
    new_token, exp = _mint_platform_jwt(
        user_id,
        email,
        jti,
        roles,
        mfa_pending=False,
        partner_id=platform_user.get("partner_id"),
    )
    ip, ua, dev_browser = _parse_ua(request)
    device_name, browser_name = dev_browser.split("|", 1)
    await call_sp(
        "fn_platform_register_login_session",
        "%s::UUID, %s, %s, %s, %s, %s, %s, %s::BOOLEAN, %s::TIMESTAMPTZ",
        (user_id, email, jti, ip, ua, device_name, browser_name, bool(platform_user.get("mfa_enabled")), exp.isoformat()),
    )
    return {
        "success": True,
        "data": {
            "token": new_token,
            "user": platform_user,
        },
    }


@router.get("/organizations")
async def platform_list_user_organizations(platform_user: Dict[str, Any] = Depends(get_platform_user)):
    """Return all partner organizations accessible to the currently authenticated platform/partner user."""
    from app.services.db_pool import exec_sql

    uid = str(platform_user["id"])
    rows = await exec_sql(
        """
        SELECT DISTINCT fp.id::text AS org_id,
               fp.company_name AS org_name,
               fp.partner_code AS org_code,
               fp.primary_domain AS org_domain,
               fp.logo_url AS org_logo_url,
               fp.status AS org_status
        FROM public.federated_partners fp
        WHERE fp.deleted_at IS NULL
          AND (
              fp.id IN (SELECT partner_id FROM public.federated_partner_users WHERE platform_user_id = %s::uuid)
              OR fp.id = (SELECT partner_id FROM public.platform_users WHERE id = %s::uuid LIMIT 1)
          )
        ORDER BY fp.company_name ASC;
        """,
        (uid, uid),
    ) or []
    return {"success": True, "data": rows}


@router.post("/logout")
async def platform_logout(request: Request, platform_user: Dict[str, Any] = Depends(get_platform_user)):
    jti = platform_user.get("token_jti")
    if jti:
        from app.services.db_pool import exec_sql

        rows = await exec_sql(
            "SELECT id FROM public.platform_admin_sessions WHERE token_jti = %s AND platform_user_id = %s::UUID LIMIT 1",
            (jti, platform_user["id"]),
        )
        if rows:
            await call_sp(
                "fn_platform_revoke_session",
                "%s::UUID, %s::UUID, %s",
                (str(rows[0]["id"]), platform_user["id"], "User logged out"),
            )
    await record_platform_audit(platform_user, "PLATFORM_LOGOUT", "platform_auth", platform_user["id"], request=request)
    return {"success": True, "message": "Logged out successfully"}


@router.get("/invitation/{token}")
async def get_invitation_info(token: str):
    token_hash = hashlib.sha256(token.strip().encode("utf-8")).hexdigest()
    from app.services.db_pool import exec_sql

    rows = await exec_sql(
        """
        SELECT i.email, i.full_name, i.status, i.expires_at, s.name AS institute_name, s.institute_code
        FROM public.institute_admin_invitations i
        JOIN public.institutes s ON s.id = i.institute_id
        WHERE i.invitation_token_hash = %s
        LIMIT 1
        """,
        (token_hash,),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Invitation token not found")
    return {"success": True, "data": rows[0]}


@router.post("/accept-invitation")
async def accept_institute_admin_invitation(body: AcceptInvitationRequest, request: Request):
    """Invited primary institute admin sets their own password and activates their account."""
    if not body.password or len(body.password) < 8:
        raise HTTPException(status_code=400, detail="Password must be at least 8 characters long")

    token_hash = hashlib.sha256(body.token.strip().encode("utf-8")).hexdigest()
    from app.services.db_pool import exec_sql

    rows = await exec_sql(
        "SELECT id, institute_id, email, full_name, status, expires_at FROM public.institute_admin_invitations WHERE invitation_token_hash = %s LIMIT 1",
        (token_hash,),
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Invalid invitation token")
    inv = rows[0]
    if inv["status"] != "pending":
        raise HTTPException(status_code=400, detail=f"Invitation is already {inv['status']}")
    exp_at = inv.get("expires_at")
    if exp_at is not None:
        if isinstance(exp_at, str):
            exp_dt = datetime.fromisoformat(exp_at.replace("Z", "+00:00"))
        else:
            exp_dt = exp_at
        if exp_dt.tzinfo is None:
            exp_dt = exp_dt.replace(tzinfo=timezone.utc)
        if exp_dt < datetime.now(timezone.utc):
            raise HTTPException(status_code=400, detail="Invitation token has expired. Request a fresh invite.")

    from app.platform.institutes import _assert_owner_email_available_for_institute
    email_conflict = await _assert_owner_email_available_for_institute(
        inv["email"],
        target_institute_id=str(inv["institute_id"]),
    )
    if email_conflict:
        raise HTTPException(status_code=409, detail=email_conflict)

    sb = get_supabase()
    clean_inv_email = str(inv["email"]).strip().lower()
    existing_au = await exec_sql(
        "SELECT id::text AS id, COALESCE(raw_app_meta_data, '{}'::jsonb) AS app_meta "
        "FROM auth.users WHERE LOWER(email) = LOWER(%s) AND deleted_at IS NULL LIMIT 1;",
        (clean_inv_email,),
    )
    try:
        if existing_au:
            auth_uid = str(existing_au[0]["id"])
            app_meta = dict(existing_au[0].get("app_meta") or {})
            app_meta["role"] = "admin"
            app_meta["institute_id"] = str(inv["institute_id"])
            await sb.auth().admin_update_user(
                auth_uid,
                {
                    "password": body.password,
                    "email_confirm": True,
                    "user_metadata": {
                        "full_name": body.full_name or inv["full_name"],
                        "email_verified": True,
                    },
                    "app_metadata": app_meta,
                },
            )
        else:
            auth_resp = await sb.auth().admin_create_user(
                {
                    "email": clean_inv_email,
                    "password": body.password,
                    "email_confirm": True,
                    "user_metadata": {
                        "full_name": body.full_name or inv["full_name"],
                        "email_verified": True,
                    },
                    "app_metadata": {"role": "admin", "institute_id": str(inv["institute_id"])},
                }
            )
            auth_uid = str(auth_resp.user.id)
    except Exception as exc:
        raise HTTPException(status_code=400, detail=f"Failed to provision auth account: {exc}")

    res = await call_sp(
        "fn_platform_accept_institute_invitation",
        "%s, %s::UUID, %s, %s",
        (token_hash, auth_uid, body.full_name or inv["full_name"], body.phone),
    )
    if not isinstance(res, dict) or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Activation failed"))

    try:
        from app.services.master_hub_client import schedule_master_sync
        inst_rows = await exec_sql(
            "SELECT name, institute_code, custom_domain, partner_id::text, subscription_status FROM public.institutes WHERE id = %s::uuid LIMIT 1;",
            (str(inv["institute_id"]),),
        )
        inst_meta = inst_rows[0] if inst_rows else {}
        schedule_master_sync(
            organizations=[{
                "id": str(inv["institute_id"]),
                "name": str(inst_meta.get("name") or "Institute"),
                "code": str(inst_meta.get("institute_code") or ""),
                "org_type": "INSTITUTE",
                "app_code": "edushamiit_admin",
                "parent_org_id": inst_meta.get("partner_id"),
                "root_partner_id": inst_meta.get("partner_id"),
                "primary_domain": str(inst_meta.get("custom_domain") or ""),
                "owner_email": str(inv["email"]).strip().lower(),
                "owner_name": str(body.full_name or inv["full_name"] or ""),
                "status": str(inst_meta.get("subscription_status") or "active"),
            }],
            identities=[{
                "email": str(inv["email"]).strip().lower(),
                "org_id": str(inv["institute_id"]),
                "role_code": "admin",
                "portal_scope": "admin",
                "app_code": "edushamiit_admin",
                "full_name": str(body.full_name or inv["full_name"] or ""),
                "phone": str(body.phone or ""),
                "password": body.password,
                "auth_user_id": auth_uid,
                "external_user_id": auth_uid,
                "source_stack": "edushamiit",
            }],
        )
    except Exception:
        pass

    await record_platform_audit(
        None,
        "INSTITUTE_ADMIN_ACTIVATED",
        "institute_admin_invitations",
        str(inv["id"]),
        target_institute_id=str(inv["institute_id"]),
        target_user_id=auth_uid,
        request=request,
        metadata={"email": inv["email"]},
    )
    return {"success": True, "message": "Institute admin account activated. You may now sign in.", "data": res}
