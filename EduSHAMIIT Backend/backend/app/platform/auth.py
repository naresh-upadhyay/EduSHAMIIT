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


def _verify_totp(secret: str, code: str, window: int = 1, step: int = 30) -> bool:
    if not secret or not code:
        return False
    clean_code = code.strip().replace(" ", "")
    if not clean_code.isdigit() or len(clean_code) != 6:
        return False
    try:
        padded = secret.strip().upper()
        padded += "=" * ((8 - len(padded) % 8) % 8)
        key = base64.b32decode(padded)
    except Exception:
        return False
    counter = int(time.time() // step)
    for offset in range(-window, window + 1):
        msg = struct.pack(">Q", counter + offset)
        digest = hmac.new(key, msg, hashlib.sha1).digest()
        pos = digest[-1] & 0x0F
        truncated = struct.unpack(">I", digest[pos : pos + 4])[0] & 0x7FFFFFFF
        if f"{truncated % 1000000:06d}" == clean_code:
            return True
    return False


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
    claims: Dict[str, Any] = {
        "sub": user_id,
        "email": email,
        "role": "platform_owner" if any(r.get("is_system_owner") for r in roles) else "platform_staff",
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
                import json
                from app.services.db_pool import exec_sql
                rows = await exec_sql(
                    "SELECT mfa_secret_enc, mfa_backup_codes FROM public.platform_users WHERE id = %s::UUID",
                    (user_id,),
                )
                secret = rows[0].get("mfa_secret_enc") if rows else None
                backup_codes = (rows[0].get("mfa_backup_codes") or []) if rows else []
                totp_ok = _verify_totp(secret or "", totp_code)
                if not totp_ok:
                    norm_code = totp_code.strip().upper()
                    norm_backups = [str(c).strip().upper() for c in backup_codes if str(c).strip()]
                    if norm_code and norm_code in norm_backups:
                        norm_backups.remove(norm_code)
                        await exec_sql(
                            "UPDATE public.platform_users SET mfa_backup_codes = %s::JSONB WHERE id = %s::UUID",
                            (json.dumps(norm_backups), user_id),
                            fetch=False,
                        )
                        totp_ok = True
                if not totp_ok:
                    await record_platform_audit(identity, "PLATFORM_MFA_FAILED", "platform_auth", user_id, status="failed", request=request)
                    raise HTTPException(status_code=401, detail="Invalid MFA verification code")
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
        is_root = bool(user_id == "00000000-0000-0000-0000-000000000001")
        if tenant_partner_id and not is_root:
            id_pid = str(identity.get("partner_id") or "").strip().lower()
            if tenant_partner_id not in allowed_partner_ids and id_pid != tenant_partner_id:
                raise HTTPException(
                    status_code=403,
                    detail=f"Access denied: Your Partner account does not have access to '{req_host}'.",
                )
        if tenant_partner_id:
            identity["partner_id"] = tenant_partner_id
            identity["is_root_platform_owner"] = False
            identity["all_institutes_scope"] = False
    elif identity.get("partner_id"):
        pass
    elif allowed_partner_ids:
        identity["partner_id"] = sorted(allowed_partner_ids)[0]
        identity["is_root_platform_owner"] = False
        identity["all_institutes_scope"] = False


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
            local_row = await exec_one(
                "SELECT id::text FROM public.platform_users WHERE LOWER(email) = %s AND deleted_at IS NULL LIMIT 1;",
                (email,),
            )
            if local_row:
                user_id = str(local_row["id"])
                identity = await call_sp("fn_platform_resolve_identity", "%s::UUID", (user_id,))
                if not isinstance(identity, dict) or not identity.get("is_platform_user"):
                    raise HTTPException(
                        status_code=403,
                        detail="This account is not authorized for Platform Owner Administration",
                    )
                if str(identity.get("status") or "").lower() != "active":
                    raise HTTPException(status_code=403, detail="Platform account is disabled or suspended")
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
                    c_data = c_body.get("data") if isinstance(c_body.get("data"), dict) else {}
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
            "%s::UUID, %s, %s, %s, %s::UUID, %s::UUID, %s, %s, %s, %s::UUID, %s, %s, %s, %s, %s, %s::JSONB",
            (None, "platform_user", email, email, None, None, "PLATFORM_LOGIN_FAILED", "platform_auth", email, None, "Invalid credentials", None, ip, ua, "failed", "{}"),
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
        local_row = await exec_one(
            "SELECT id::text, email FROM public.platform_users WHERE LOWER(email) = %s AND status = 'active' AND deleted_at IS NULL LIMIT 1;",
            (c_email,),
        )
        if not local_row:
            raise HTTPException(status_code=403, detail="Platform account not active on this portal")
        user_id = str(local_row["id"])
        identity = await call_sp("fn_platform_resolve_identity", "%s::UUID", (user_id,))
        await _enforce_partner_domain_user(request, user_id, identity)
        jti = str(uuid.uuid4())
        ip, ua, dev_browser = _parse_ua(request)
        device_name, browser_name = dev_browser.split("|", 1)
        token, exp = _mint_platform_jwt(
            user_id,
            local_row["email"],
            jti,
            identity.get("roles") or [],
            mfa_pending=False,
            partner_id=identity.get("partner_id"),
        )
        reg = await call_sp(
            "fn_platform_register_login_session",
            "%s::UUID, %s, %s, %s, %s, %s, %s, %s::BOOLEAN, %s::TIMESTAMPTZ",
            (user_id, local_row["email"], jti, ip, ua, device_name, browser_name, True, exp.isoformat()),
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
        verified = _verify_totp(rows[0].get("mfa_secret_enc") or "", submitted_code)
    if not verified:
        backup_codes = rows[0].get("mfa_backup_codes") or []
        norm_code = submitted_code.upper()
        norm_backups = [str(c).strip().upper() for c in backup_codes if str(c).strip()]
        if norm_code in norm_backups:
            norm_backups.remove(norm_code)
            await exec_sql(
                "UPDATE public.platform_users SET mfa_backup_codes = %s::JSONB WHERE id = %s::UUID",
                (json.dumps(norm_backups), user_id),
                fetch=False,
            )
            verified = True
    if not verified:
        raise HTTPException(status_code=401, detail="Invalid 6-digit MFA code or backup code")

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


@router.post("/oauth/google/exchange")
async def platform_google_oauth_exchange(request: Request, body: dict):
    """Verify Google OAuth / GoTrue token, match existing platform user by email, and enforce 2FA."""
    from app.services.domain_service import assert_domain_tenant_match
    from app.services.mfa_sync_service import verify_google_oauth_token
    from app.services.db_pool import exec_one

    assert_domain_tenant_match(request, None, is_platform_login=True)
    verified = await verify_google_oauth_token(
        access_token=body.get("access_token"),
        id_token=body.get("id_token"),
    )
    email = verified["email"]
    row = await exec_one(
        "SELECT id::text FROM public.platform_users WHERE LOWER(email) = %s AND deleted_at IS NULL LIMIT 1;",
        (email,),
    )
    if not row:
        raise HTTPException(status_code=403, detail="This Google account is not authorized for Partner/Platform Administration.")
    user_id = str(row["id"])
    identity = await call_sp("fn_platform_resolve_identity", "%s::UUID", (user_id,))
    if not isinstance(identity, dict) or not identity.get("is_platform_user"):
        raise HTTPException(status_code=403, detail="This account is not authorized for Platform Administration.")
    if str(identity.get("status") or "").lower() != "active":
        raise HTTPException(status_code=403, detail="Platform account is disabled or suspended")
    await _enforce_partner_domain_user(request, user_id, identity)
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
    await record_platform_audit(
        user, "PLATFORM_PASSWORD_RESET", "platform_auth", user["id"], request=request
    )
    return {"success": True, "message": "Password reset successfully"}


@router.post("/send-login-otp")
async def platform_send_login_otp(body: PlatformSendOtpRequest, request: Request):
    from app.services.domain_service import assert_domain_tenant_match
    assert_domain_tenant_match(request, None, is_platform_login=True)
    user, _, expires_in = await issue_platform_otp("login", body.identifier)
    await _enforce_partner_domain_user(request, str(user["id"]), dict(user))
    await record_platform_audit(user, "PLATFORM_LOGIN_OTP_SENT", "platform_auth", user["id"], request=request)
    return {"success": True, "message": "Login OTP sent successfully", "expires_in": expires_in}


@router.post("/verify-login-otp")
async def platform_verify_login_otp(body: PlatformVerifyLoginOtpRequest, request: Request):
    from app.services.domain_service import assert_domain_tenant_match
    assert_domain_tenant_match(request, None, is_platform_login=True)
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

    sb = get_supabase()
    try:
        auth_resp = await sb.auth().admin_create_user(
            {
                "email": inv["email"],
                "password": body.password,
                "email_confirm": True,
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
