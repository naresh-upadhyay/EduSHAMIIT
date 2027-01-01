from fastapi import APIRouter, HTTPException, status, Depends, Request, Query, UploadFile, File, Form
from fastapi.responses import JSONResponse, StreamingResponse
from pydantic import BaseModel, validator
from typing import Optional, Dict, Any, List, Union
from app.services.supabase_client import get_supabase
from app.services.email_service import get_email_service
from app.config import settings
from app.models import (
    LoginRequest, MfaVerifyRequest, RegisterRequest, RefreshRequest, SendOtpRequest,
    VerifyOtpRequest, ResetPasswordRequest, LoginResponse, RegisterResponse,
    RefreshResponse, OtpResponse, VerifyOtpResponse, ResetPasswordResponse,
    ErrorResponse, SendLoginOtpRequest, VerifyLoginOtpRequest, OnboardInstituteRequest
)
from jose import jwt
from datetime import datetime, timedelta, timezone
import httpx
import json
import os
import time
import uuid
import random
import logging
import re
import secrets
import asyncio
import psycopg2
import psycopg2.extras
from app.middleware.auth import get_current_user, require_bulk_admin, resolve_institute_id, is_cross_institution_caller

logger = logging.getLogger(__name__)
from app.services.bulk_spreadsheet import (
    build_csv_bytes,
    build_xlsx_bytes,
    get_field,
    parse_tabular_bytes,
    safe_date_str,
    safe_int,
)

router = APIRouter()

JWT_SECRET = settings.SUPABASE_JWT_SECRET or settings.JWT_SECRET
JWT_ALGORITHM = "HS256"


def validate_email(email: str) -> str:
    """Validate email format"""
    email_regex = r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$'
    if not re.match(email_regex, email):
        raise ValueError("Invalid email format")
    return email


def get_security_settings(institute_id: Optional[str] = None) -> dict:
    from app.services.db_pool import call_sp_tx_sync

    default_settings = {
        "password_policy": "Strong",
        "session_limit": 5,
        "failed_attempts_lockout": 5
    }

    try:
        val = call_sp_tx_sync(
            "fn_system_config_get_security_settings",
            "%s::UUID",
            (institute_id if institute_id else None,),
        )
        if isinstance(val, dict) and val:
            return val
    except Exception as e:
        logging.warning(f"Error fetching security settings synchronously: {e}")
    return default_settings


def validate_password_complexity(password: str, policy: str):
    policy = policy.lower()
    
    if policy == "simple":
        if len(password) < 6:
            raise HTTPException(status_code=400, detail="Password must be at least 6 characters long under Simple policy")
            
    elif policy == "medium":
        if len(password) < 8:
            raise HTTPException(status_code=400, detail="Password must be at least 8 characters long under Medium policy")
        if not re.search(r'[a-zA-Z]', password) or not re.search(r'\d', password):
            raise HTTPException(status_code=400, detail="Password must contain at least one letter and one number under Medium policy")
            
    elif policy == "enterprise":
        if len(password) < 10:
            raise HTTPException(status_code=400, detail="Password must be at least 10 characters long under Enterprise policy")
        if not re.search(r'[A-Z]', password):
            raise HTTPException(status_code=400, detail="Password must contain at least one uppercase letter under Enterprise policy")
        if not re.search(r'[a-z]', password):
            raise HTTPException(status_code=400, detail="Password must contain at least one lowercase letter under Enterprise policy")
        if not re.search(r'\d', password):
            raise HTTPException(status_code=400, detail="Password must contain at least one number under Enterprise policy")
        if not re.search(r'[^a-zA-Z0-9]', password):
            raise HTTPException(status_code=400, detail="Password must contain at least one special character under Enterprise policy")
        for i in range(len(password) - 2):
            if password[i] == password[i+1] == password[i+2]:
                raise HTTPException(status_code=400, detail="Password must not contain repeating patterns (3 or more consecutive identical characters) under Enterprise policy")
                
    else: # Default is "strong"
        if len(password) < 8:
            raise HTTPException(status_code=400, detail="Password must be at least 8 characters long under Strong policy")
        if not re.search(r'[A-Z]', password):
            raise HTTPException(status_code=400, detail="Password must contain at least one uppercase letter under Strong policy")
        if not re.search(r'[a-z]', password):
            raise HTTPException(status_code=400, detail="Password must contain at least one lowercase letter under Strong policy")
        if not re.search(r'\d', password):
            raise HTTPException(status_code=400, detail="Password must contain at least one number under Strong policy")
        if not re.search(r'[^a-zA-Z0-9]', password):
            raise HTTPException(status_code=400, detail="Password must contain at least one special character under Strong policy")


def validate_password(password: str) -> str:
    """Validate password basic length to support dynamic policies in endpoints"""
    if len(password) < 6:
        raise ValueError("Password must be at least 6 characters long")
    return password


class EnhancedSendOtpRequest(SendOtpRequest):
    """Enhanced OTP request with validation"""
    
    @validator('identifier')
    def validate_identifier(cls, v):
        if not v:
            raise ValueError("Identifier is required")
        # Check if it's a UUID or email
        if '@' not in v:
            try:
                uuid.UUID(v)
            except ValueError:
                raise ValueError("Invalid UUID format for identifier")
        else:
            validate_email(v)
        return v


class EnhancedResetPasswordRequest(ResetPasswordRequest):
    """Enhanced password reset request with validation"""
    
    @validator('new_password')
    def validate_new_password(cls, v):
        return validate_password(v)
    
    @validator('otp')
    def validate_otp(cls, v):
        if not v or not v.isdigit():
            raise ValueError("OTP must be a numeric value")
        if len(v) != settings.OTP_LENGTH:
            raise ValueError(f"OTP must be {settings.OTP_LENGTH} digits long")
        return v


_PENDING_MFA_STORE: Dict[str, Dict[str, Any]] = {}


async def _store_pending_mfa_challenge(jti: str, payload: Dict[str, Any], ttl_seconds: int = 600) -> None:
    """Persist short-lived pending tenant MFA challenge in Redis with in-memory fallback."""
    now = time.time()
    _PENDING_MFA_STORE[jti] = {**payload, "_expires_at": now + ttl_seconds}
    stale_keys = [k for k, v in _PENDING_MFA_STORE.items() if float(v.get("_expires_at", 0)) < now]
    for k in stale_keys:
        _PENDING_MFA_STORE.pop(k, None)
    try:
        redis_url = getattr(settings, "REDIS_URL", None)
        if redis_url:
            import redis.asyncio as aioredis
            client = aioredis.from_url(redis_url, decode_responses=True)
            try:
                await client.setex(f"mfa:challenge:{jti}", ttl_seconds, json.dumps(payload))
            finally:
                await client.close()
    except Exception as e:
        logger.debug(f"Redis MFA challenge store skipped (using memory): {e}")


async def _get_pending_mfa_challenge(jti: str, consume: bool = False) -> Optional[Dict[str, Any]]:
    """Fetch (and atomically consume across both memory and Redis) a pending MFA challenge."""
    now = time.time()
    result: Optional[Dict[str, Any]] = None
    mem_val = _PENDING_MFA_STORE.pop(jti, None) if consume else _PENDING_MFA_STORE.get(jti)
    if mem_val:
        if float(mem_val.get("_expires_at", 0)) >= now:
            result = {k: v for k, v in mem_val.items() if k != "_expires_at"}
        elif not consume:
            _PENDING_MFA_STORE.pop(jti, None)

    try:
        redis_url = getattr(settings, "REDIS_URL", None)
        if redis_url:
            import redis.asyncio as aioredis
            client = aioredis.from_url(redis_url, decode_responses=True)
            try:
                key = f"mfa:challenge:{jti}"
                if consume:
                    raw = await client.get(key)
                    await client.delete(key)
                    if raw and result is None:
                        result = json.loads(raw)
                elif result is None:
                    raw = await client.get(key)
                    if raw:
                        result = json.loads(raw)
            finally:
                await client.close()
    except Exception as e:
        logger.debug(f"Redis MFA challenge read skipped: {e}")
    return result


async def _verify_tenant_mfa_code(sb, user_id: str, profile_data: Dict[str, Any], raw_code: str) -> Optional[str]:
    """Validate 6-digit TOTP (strict expiry + anti-replay) or consume single-use backup code."""
    code = (raw_code or "").strip()
    if not code:
        return None
    from app.services.mfa_sync_service import verify_effective_mfa_code
    return await verify_effective_mfa_code(str(profile_data.get("email") or ""), code)


async def _build_mfa_challenge_response(
    user_id: str,
    p: Dict[str, Any],
    auth_method: str = "password",
    supabase_access_token: Optional[str] = None,
    supabase_refresh_token: Optional[str] = None,
) -> LoginResponse:
    """Issue short-lived single-use mfa_token without creating active session yet."""
    jti = str(uuid.uuid4())
    exp = datetime.now(timezone.utc) + timedelta(minutes=10)
    await _store_pending_mfa_challenge(
        jti,
        {
            "user_id": user_id,
            "institute_id": p.get("institute_id"),
            "auth_method": auth_method,
            "supabase_access_token": supabase_access_token,
            "supabase_refresh_token": supabase_refresh_token,
        },
        ttl_seconds=600,
    )
    mfa_token = jwt.encode(
        {
            "sub": user_id,
            "email": p.get("email"),
            "institute_id": p.get("institute_id"),
            "jti": jti,
            "token_domain": "tenant_mfa",
            "mfa_pending": True,
            "exp": exp,
        },
        JWT_SECRET,
        algorithm=JWT_ALGORITHM,
    )
    return LoginResponse(
        success=True,
        institute_id=p.get("institute_id"),
        mfa_required=True,
        mfa_token=mfa_token,
        mfa_method="totp",
        message="Two-factor authentication required",
        data={
            "mfa_required": True,
            "mfa_token": mfa_token,
            "mfa_method": "totp",
            "email": p.get("email"),
            "full_name": p.get("full_name"),
        },
    )


def _resolve_target_institute_from_request(raw_req: Optional[Request]) -> Optional[str]:
    """Resolve target institute_id from explicit header or registered custom institute domain."""
    if raw_req is None:
        return None
    for hdr in ("x-institute-id", "X-Institute-Id", "x-org-id", "X-Org-ID"):
        val = (raw_req.headers.get(hdr) or "").strip()
        if val:
            try:
                uuid.UUID(val)
                return val
            except ValueError:
                pass
    try:
        from app.services.domain_service import (
            extract_request_hostname,
            is_local_or_ip_host,
            is_reserved_platform_host,
            resolve_tenant_by_host_sync,
        )
        host, _ = extract_request_hostname(raw_req)
        if host and not is_local_or_ip_host(host) and not is_reserved_platform_host(host):
            ten = resolve_tenant_by_host_sync(host)
            if (
                ten
                and ten.get("is_tenant_domain")
                and not ten.get("is_partner_domain")
                and ten.get("institute_id")
            ):
                return str(ten["institute_id"])
    except Exception:
        pass
    return None


async def _find_best_profile_by_email(
    sb,
    email: str,
    target_institute_id: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    """Multi-org aware lookup for public.profiles by email (never crashes with maybe_single on multi-institute users)."""
    clean_email = (email or "").strip().lower()
    if not clean_email:
        return None
    res = await sb.table("profiles").select("*").ilike("email", clean_email).limit(25).aexecute()
    rows = res.data or []
    if not rows:
        return None
    if target_institute_id:
        t_low = target_institute_id.strip().lower()
        matching = [r for r in rows if str(r.get("institute_id") or "").strip().lower() == t_low]
        if not matching:
            return None
        active = [r for r in matching if str(r.get("status") or "Active").lower() == "active"]
        return active[0] if active else matching[0]
    active = [r for r in rows if str(r.get("status") or "Active").lower() == "active"]
    return active[0] if active else rows[0]


async def _ensure_local_profile_from_central(
    sb,
    email: str,
    central_body: Dict[str, Any],
    *,
    target_institute_id: Optional[str] = None,
    raw_password: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    """Auto-provision a local institute profile when Master Central Identity confirms an active institute membership."""
    from app.services.db_pool import exec_one

    clean_email = (email or "").strip().lower()
    if not clean_email or not isinstance(central_body, dict):
        return None
    c_data = central_body.get("data") if isinstance(central_body.get("data"), dict) else central_body
    c_user = c_data.get("user") if isinstance(c_data.get("user"), dict) else c_data
    memberships = c_user.get("memberships") or c_data.get("memberships") or []
    if not isinstance(memberships, list):
        memberships = []

    is_hq_owner = bool(c_user.get("is_company_owner") or c_user.get("is_hq_root") or c_data.get("is_hq_root"))
    inst_memberships = [
        m for m in memberships
        if isinstance(m, dict)
        and str(m.get("org_type") or "").upper() in ("INSTITUTE", "SCHOOL", "CAMPUS")
        and m.get("org_id")
        and str(m.get("status") or "active").lower() not in ("suspended", "archived", "terminated", "cancelled", "inactive")
    ]

    chosen_inst_id: Optional[str] = None
    matched_membership: Optional[Dict[str, Any]] = None
    if target_institute_id:
        t_low = target_institute_id.strip().lower()
        for m in inst_memberships:
            if str(m.get("org_id")).strip().lower() == t_low:
                chosen_inst_id = str(m["org_id"]).strip()
                matched_membership = m
                break
        if not chosen_inst_id and (
            is_hq_owner
            or (
                str(c_user.get("org_type") or "").upper() in ("INSTITUTE", "SCHOOL", "CAMPUS")
                and str(c_user.get("org_id") or "").strip().lower() == t_low
            )
        ):
            chosen_inst_id = target_institute_id.strip()
        if not chosen_inst_id:
            return None
    else:
        primary_org_id = str(c_user.get("org_id") or "").strip()
        if primary_org_id and str(c_user.get("org_type") or "").upper() in ("INSTITUTE", "SCHOOL", "CAMPUS"):
            chosen_inst_id = primary_org_id
            for m in inst_memberships:
                if str(m.get("org_id")).strip().lower() == primary_org_id.lower():
                    matched_membership = m
                    break
        if not chosen_inst_id and inst_memberships:
            chosen_inst_id = str(inst_memberships[0]["org_id"]).strip()
            matched_membership = inst_memberships[0]

    if not chosen_inst_id:
        return None

    # Confirm chosen institute exists locally
    inst_row = await sb.table("institutes").select("id").eq("id", chosen_inst_id).maybe_single().aexecute()
    if not inst_row.data:
        return None

    existing = await _find_best_profile_by_email(sb, clean_email, target_institute_id=chosen_inst_id)
    if existing:
        return existing

    full_name = str(c_user.get("full_name") or clean_email.split("@")[0]).strip()
    raw_role = str((matched_membership or {}).get("role_code") or c_user.get("role") or "admin").strip().lower()
    if raw_role in ("platform_owner", "partner_owner", "platform_super_admin", "institute_admin", "owner", "super_admin"):
        mapped_role = "super_admin" if is_hq_owner else "admin"
    elif raw_role in ("admin", "principal", "director", "teacher", "student", "parent", "finance", "hr", "staff", "driver"):
        mapped_role = raw_role
    else:
        mapped_role = "admin"

    # Ensure Supabase auth.users exists without duplicating existing email
    auth_uid: Optional[str] = None
    try:
        au = await exec_one("SELECT id::text AS id FROM auth.users WHERE LOWER(email) = LOWER(%s) LIMIT 1;", (clean_email,))
        if au and au.get("id"):
            auth_uid = str(au["id"])
        else:
            auth_resp = await sb.auth().admin_create_user(
                {
                    "email": clean_email,
                    "password": raw_password or (secrets.token_urlsafe(18) + "A1#"),
                    "email_confirm": True,
                    "user_metadata": {
                        "full_name": full_name,
                        "email_verified": True,
                        "institute_id": chosen_inst_id,
                    },
                }
            )
            auth_uid = str(auth_resp.user.id)
    except Exception as au_err:
        logger.debug(f"Auth user ensure fallback for {clean_email}: {au_err}")

    profile_id = str(uuid.uuid4())
    if auth_uid:
        taken = await exec_one("SELECT 1 FROM public.profiles WHERE id = %s::uuid LIMIT 1;", (auth_uid,))
        if not taken:
            profile_id = auth_uid

    generated_user_id = f"ADM-{uuid.uuid4().hex[:6].upper()}"
    await sb.table("profiles").insert(
        {
            "id": profile_id,
            "institute_id": chosen_inst_id,
            "user_id": generated_user_id,
            "full_name": full_name,
            "email": clean_email,
            "role": mapped_role,
            "status": "Active",
        }
    ).aexecute()
    created = await sb.table("profiles").select("*").eq("id", profile_id).maybe_single().aexecute()
    return created.data


async def _issue_tenant_login_session(
    sb,
    raw_req: Request,
    p: Dict[str, Any],
    sec_settings: Dict[str, Any],
    supabase_access_token: Optional[str] = None,
    supabase_refresh_token: Optional[str] = None,
) -> LoginResponse:
    """Mint tenant JWT, enforce session_limit, register session, and return LoginResponse."""
    user_id = str(p["id"])
    token = jwt.encode(
        {
            "sub": user_id,
            "institute_id": p.get("institute_id"),
            "role": p.get("role"),
            "class": p.get("class"),
            "email": p.get("email"),
            "exp": datetime.now(timezone.utc) + timedelta(days=7),
        },
        JWT_SECRET,
        algorithm=JWT_ALGORITHM,
    )

    session_limit = int((sec_settings or {}).get("session_limit") or 5)
    active_sess_res = await sb.table("user_active_sessions").select("*").eq("user_id", user_id).order("created_at").aexecute()
    active_sessions = active_sess_res.data or []
    if len(active_sessions) >= session_limit:
        prune_count = len(active_sessions) - session_limit + 1
        for old_sess in active_sessions[:prune_count]:
            await sb.table("user_active_sessions").delete().eq("id", old_sess["id"]).aexecute()

    expires_at = datetime.now(timezone.utc) + timedelta(days=7)
    user_agent = raw_req.headers.get("user-agent", "")
    ip_address = raw_req.headers.get("x-forwarded-for") or (raw_req.client.host if raw_req.client else "127.0.0.1")
    if "," in ip_address:
        ip_address = ip_address.split(",")[0].strip()

    device_name = "Unknown Device"
    browser_name = "Unknown Browser"
    ua_lower = user_agent.lower()
    if "windows" in ua_lower:
        device_name = "Windows"
    elif "macintosh" in ua_lower or "mac os x" in ua_lower:
        device_name = "MacOS"
    elif "iphone" in ua_lower or "ipad" in ua_lower:
        device_name = "iOS"
    elif "android" in ua_lower:
        device_name = "Android"
    elif "linux" in ua_lower:
        device_name = "Linux"

    if "edg" in ua_lower:
        browser_name = "Edge"
    elif "opr" in ua_lower or "opera" in ua_lower:
        browser_name = "Opera"
    elif "chrome" in ua_lower:
        browser_name = "Chrome"
    elif "safari" in ua_lower:
        browser_name = "Safari"
    elif "firefox" in ua_lower:
        browser_name = "Firefox"

    if ip_address in ("127.0.0.1", "localhost", "::1") or ip_address.startswith("172.") or ip_address.startswith("192.168.") or ip_address.startswith("10."):
        location = "Local Network"
    else:
        location = "Noida, India"

    await sb.table("user_active_sessions").insert({
        "user_id": user_id,
        "token": token,
        "device_name": device_name,
        "browser_name": browser_name,
        "ip_address": ip_address,
        "location": location,
        "expires_at": expires_at.isoformat(),
    }).aexecute()

    institute_name = "Shami Innovation Academy"
    if p.get("institute_id"):
        try:
            sc_res = await sb.table("institutes").select("name").eq("id", p["institute_id"]).maybe_single().aexecute()
            if sc_res.data and sc_res.data.get("name"):
                institute_name = sc_res.data["name"]
        except Exception:
            pass

    data_payload: Dict[str, Any] = {
        "token": token,
        "institute_name": institute_name,
        "user": {
            "id": user_id,
            "email": p.get("email"),
            "full_name": p.get("full_name"),
            "role": p.get("role"),
            "class": p.get("class"),
            "institute_id": p.get("institute_id"),
            "institute_name": institute_name,
            "avatar_url": p.get("avatar_url"),
            "two_factor_enabled": bool(p.get("two_factor_enabled")),
            "preferred_theme": p.get("preferred_theme") or "Light",
            "preferred_primary_color": p.get("preferred_primary_color") or "#10B981",
            "preferred_zoom_scale": float(p.get("preferred_zoom_scale") if p.get("preferred_zoom_scale") is not None else 1.0),
            "preferred_hide_horizontal_scrollbar": (
                True
                if p.get("preferred_hide_horizontal_scrollbar") is None
                else bool(p.get("preferred_hide_horizontal_scrollbar"))
            ),
        },
    }
    if supabase_refresh_token:
        data_payload["refresh_token"] = supabase_refresh_token
    if supabase_access_token:
        data_payload["supabase_access_token"] = supabase_access_token

    return LoginResponse(
        success=True,
        institute_id=p.get("institute_id"),
        institute_name=institute_name,
        data=data_payload,
    )


@router.post("/login", 
    summary="User Login",
    description="Authenticate user with email and password, returns JWT token and user information",
    responses={
        200: {
            "description": "Login successful",
            "model": LoginResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": True,
                        "institute_id": "SCH-12345",
                        "data": {
                            "token": "eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9...",
                            "refresh_token": "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...",
                            "user": {
                                "id": "user-uuid-here",
                                "full_name": "John Doe",
                                "role": "student",
                                "class": "10A",
                                "institute_id": "SCH-12345",
                                "avatar_url": "https://example.com/avatar.jpg"
                            }
                        }
                    }
                }
            }
        },
        400: {
            "description": "Invalid request",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Email and password required"
                    }
                }
            }
        },
        401: {
            "description": "Authentication failed",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Login failed: Invalid credentials"
                    }
                }
            }
        },
        404: {
            "description": "User not found",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Profile not found"
                    }
                }
            }
        }
    }
)
async def login(request: LoginRequest, raw_req: Request):
    """Authenticate user and return JWT token."""
    try:
        sb = get_supabase()
        email = (request.email or "").strip().lower()
        password = request.password
        target_institute_id = _resolve_target_institute_from_request(raw_req)

        # Check lockout status first (multi-org safe)
        p_check = await _find_best_profile_by_email(sb, email, target_institute_id=target_institute_id)
        sec_settings = get_security_settings(
            p_check.get("institute_id") if p_check else target_institute_id
        )
        lockout_limit = int(sec_settings.get("failed_attempts_lockout") or 5)

        if p_check:
            lockout_until_str = p_check.get("lockout_until")
            if lockout_until_str:
                try:
                    lockout_until = datetime.fromisoformat(lockout_until_str.replace("Z", "+00:00"))
                    if lockout_until > datetime.now(timezone.utc):
                        diff = lockout_until - datetime.now(timezone.utc)
                        seconds = int(diff.total_seconds())
                        minutes = seconds // 60
                        remaining = f"{minutes}m {seconds % 60}s" if minutes > 0 else f"{seconds}s"
                        raise HTTPException(
                            status_code=401,
                            detail=f"Account temporarily locked due to too many failed login attempts. Try again in {remaining}."
                        )
                except Exception as ex:
                    if isinstance(ex, HTTPException):
                        raise ex

        from app.services.domain_service import (
            assert_domain_tenant_match,
            extract_request_hostname,
        )
        from app.services.master_hub_client import (
            proxy_central_identity_post,
            schedule_master_sync,
        )

        req_host, _ = extract_request_hostname(raw_req)
        central_res = await proxy_central_identity_post(
            "/login",
            {
                "email": email,
                "password": password,
                "host": req_host or "",
                "app_code": "edushamiit_admin",
                **({"totp_code": request.totp_code} if request.totp_code else {}),
            },
        )
        if isinstance(central_res, dict) and int(central_res.get("status_code") or 0) == 403:
            c_body = central_res.get("body") if isinstance(central_res.get("body"), dict) else {}
            raise HTTPException(status_code=403, detail=str(c_body.get("detail") or "Access denied"))

        central_ok = bool(
            isinstance(central_res, dict)
            and int(central_res.get("status_code") or 0) == 200
            and isinstance(central_res.get("body"), dict)
            and central_res["body"].get("success")
        )

        auth_response = None
        if central_ok:
            p = p_check
            if not p:
                p = await _ensure_local_profile_from_central(
                    sb,
                    email,
                    central_res["body"],
                    target_institute_id=target_institute_id,
                    raw_password=password,
                )
            if not p:
                raise HTTPException(
                    status_code=403,
                    detail="Access denied: You do not have an active profile for this institute.",
                )
            user_id = p["id"]
        else:
            try:
                auth_response = await sb.auth().sign_in_with_password({
                    "email": email,
                    "password": password,
                })
            except Exception:
                if p_check:
                    last_failed_str = p_check.get("last_failed_login")
                    reset_attempts = False
                    if last_failed_str:
                        try:
                            last_failed = datetime.fromisoformat(last_failed_str.replace("Z", "+00:00"))
                            if datetime.now(timezone.utc) - last_failed > timedelta(days=1):
                                reset_attempts = True
                        except Exception:
                            pass

                    curr_attempts = 1 if reset_attempts else int(p_check.get("failed_login_attempts") or 0) + 1
                    updates = {
                        "failed_login_attempts": curr_attempts,
                        "last_failed_login": datetime.now(timezone.utc).isoformat()
                    }
                    if curr_attempts >= lockout_limit:
                        lockout_time = datetime.now(timezone.utc) + timedelta(minutes=15)
                        updates["lockout_until"] = lockout_time.isoformat()
                        updates["failed_login_attempts"] = 0
                    await sb.table("profiles").update(updates).eq("id", p_check["id"]).aexecute()
                raise HTTPException(status_code=401, detail="Invalid email or password")

            user_id = auth_response.user.id
            p = await _find_best_profile_by_email(sb, email, target_institute_id=target_institute_id)
            if not p:
                profile = await sb.table("profiles").select("*").eq("id", user_id).maybe_single().aexecute()
                p = profile.data

            if not p:
                raise HTTPException(status_code=404, detail="Profile not found")

            user_id = p["id"]

        # Enforce strict custom-domain tenant binding at login
        assert_domain_tenant_match(raw_req, p.get("institute_id"))

        # Check institute subscription status (allow active, trial, grace_period; block suspended, expired, cancelled, new)
        role_lower = p.get("role", "").lower()
        institute_id = p.get("institute_id")
        if institute_id and role_lower not in ("super_admin", "superadmin", "platform_owner"):
            institute_res = await sb.table("institutes").select("subscription_status").eq("id", institute_id).maybe_single().aexecute()
            if institute_res.data:
                institute_status = institute_res.data.get("subscription_status")
                if institute_status:
                    status_lower = institute_status.lower()
                    if status_lower in ("new", "expired", "suspended", "cancelled"):
                        raise HTTPException(
                            status_code=403,
                            detail=f"Access denied: Institute subscription is {status_lower}."
                        )

        # Reset failed attempts on success and update last login
        await sb.table("profiles").update({
            "failed_login_attempts": 0,
            "lockout_until": None,
            "last_failed_login": None,
            "last_login": datetime.now(timezone.utc).isoformat()
        }).eq("id", user_id).aexecute()

        # Enforce role matching if role is requested (operational non-admin roles excluded from admin_roles)
        admin_roles = {
            "admin", "teacher_admin", "student_admin", "super_admin", "director",
            "principal", "finance", "hr", "exam_ctrl"
        }
        req_role = request.role.lower() if request.role else None
        profile_role = p["role"].lower() if p.get("role") else ""
        roles_match = True
        if req_role:
            roles_match = (req_role == profile_role) or (req_role in admin_roles and profile_role in admin_roles)

        if request.role and not roles_match:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Access denied: Selected role '{request.role}' does not match user's registered role"
            )

        from app.services.mfa_sync_service import (
            resolve_effective_mfa_state,
            verify_effective_mfa_code,
        )
        mfa_state = await resolve_effective_mfa_state(str(p.get("email") or request.email))
        if (bool(p.get("two_factor_enabled")) and bool(p.get("two_factor_secret"))) or mfa_state.get("enabled"):
            if request.totp_code:
                mfa_kind = await verify_effective_mfa_code(
                    str(p.get("email") or request.email),
                    request.totp_code,
                ) or await _verify_tenant_mfa_code(sb, user_id, p, request.totp_code)
                if not mfa_kind:
                    try:
                        await sb.table("audit_logs").insert({
                            "user_id": user_id,
                            "user_email": p.get("email"),
                            "user_name": p.get("full_name") or p.get("email"),
                            "user_role": p.get("role", "user"),
                            "event_type": "Security",
                            "module": "Authentication",
                            "action": "Failed Two-Factor Login Attempt",
                            "status": "Failed",
                            "ip_address": raw_req.client.host if raw_req.client else "127.0.0.1",
                        }).aexecute()
                    except Exception:
                        pass
                    raise HTTPException(
                        status_code=status.HTTP_401_UNAUTHORIZED,
                        detail="Invalid 6-digit authenticator code or backup code",
                    )
            else:
                return await _build_mfa_challenge_response(
                    user_id=user_id,
                    p=p,
                    auth_method="password",
                    supabase_access_token=auth_response.session.access_token if (auth_response and auth_response.session) else None,
                    supabase_refresh_token=auth_response.session.refresh_token if (auth_response and auth_response.session) else None,
                )

        if auth_response is not None and not central_ok:
            try:
                schedule_master_sync(
                    identities=[{
                        "email": email,
                        "org_id": str(p.get("institute_id") or "00000000-0000-0000-0000-000000000001"),
                        "role_code": str(p.get("role") or "user"),
                        "portal_scope": "admin",
                        "app_code": "edushamiit_admin",
                        "full_name": str(p.get("full_name") or ""),
                        "password": password,
                        "auth_user_id": str(user_id),
                        "external_user_id": str(user_id),
                        "source_stack": "edushamiit",
                    }]
                )
            except Exception:
                pass

        return await _issue_tenant_login_session(
            sb=sb,
            raw_req=raw_req,
            p=p,
            sec_settings=sec_settings,
            supabase_access_token=auth_response.session.access_token if (auth_response and auth_response.session) else None,
            supabase_refresh_token=auth_response.session.refresh_token if (auth_response and auth_response.session) else None,
        )
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=401, detail=f"Login failed: {str(e)}")


@router.post("/verify-mfa", response_model=LoginResponse, summary="Verify TOTP or backup code to complete login")
async def verify_mfa_login(request: MfaVerifyRequest, raw_req: Request):
    """Verify tenant 2FA challenge using Authenticator TOTP or single-use recovery backup code."""
    from app.services.domain_service import (
        assert_domain_tenant_match,
        extract_request_hostname,
    )
    from app.services.master_hub_client import proxy_central_identity_post

    submitted_code = (request.code or request.totp_code or "").strip()
    if not submitted_code:
        raise HTTPException(status_code=400, detail="Enter a 6-digit authenticator code or backup code")

    payload = None
    try:
        payload = jwt.decode(request.mfa_token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
    except Exception:
        payload = None

    if not payload or payload.get("token_domain") != "tenant_mfa" or not payload.get("mfa_pending"):
        req_host, _ = extract_request_hostname(raw_req)
        central_res = await proxy_central_identity_post(
            "/mfa/verify",
            {
                "mfa_token": request.mfa_token,
                "totp_code": submitted_code,
                "code": submitted_code,
                "host": req_host or "",
            },
        )
        if isinstance(central_res, dict) and int(central_res.get("status_code") or 0) == 200:
            c_body = central_res.get("body") if isinstance(central_res.get("body"), dict) else {}
            if c_body.get("success"):
                c_data = c_body.get("data") if isinstance(c_body.get("data"), dict) else {}
                c_email = str((c_data.get("user") or {}).get("email") or c_data.get("email") or "").strip().lower()
                if c_email:
                    sb = get_supabase()
                    target_institute_id = _resolve_target_institute_from_request(raw_req)
                    p = await _find_best_profile_by_email(sb, c_email, target_institute_id=target_institute_id)
                    if not p:
                        p = await _ensure_local_profile_from_central(
                            sb,
                            c_email,
                            c_body,
                            target_institute_id=target_institute_id,
                        )
                    if p:
                        assert_domain_tenant_match(raw_req, p.get("institute_id"))
                        sec_settings = get_security_settings(p.get("institute_id"))
                        return await _issue_tenant_login_session(sb=sb, raw_req=raw_req, p=p, sec_settings=sec_settings)
        elif isinstance(central_res, dict) and int(central_res.get("status_code") or 0) in (400, 401, 403):
            c_body = central_res.get("body") if isinstance(central_res.get("body"), dict) else {}
            raise HTTPException(
                status_code=int(central_res["status_code"]),
                detail=str(c_body.get("detail") or "Invalid 6-digit authenticator code or backup code"),
            )
        raise HTTPException(status_code=401, detail="MFA session expired or invalid. Please sign in again.")

    jti = str(payload.get("jti") or "")
    user_id = str(payload.get("sub") or "")
    if not jti or not user_id:
        raise HTTPException(status_code=401, detail="Malformed MFA challenge token")

    challenge = await _get_pending_mfa_challenge(jti, consume=False)
    if not challenge:
        raise HTTPException(status_code=401, detail="MFA challenge expired or already used. Please sign in again.")

    sb = get_supabase()
    prof_res = await sb.table("profiles").select("*").eq("id", user_id).maybe_single().aexecute()
    p = prof_res.data
    if not p:
        raise HTTPException(status_code=404, detail="User profile not found")

    assert_domain_tenant_match(raw_req, p.get("institute_id"))

    mfa_kind = await _verify_tenant_mfa_code(sb, user_id, p, submitted_code)
    if not mfa_kind:
        try:
            await sb.table("audit_logs").insert({
                "user_id": user_id,
                "user_email": p.get("email"),
                "user_name": p.get("full_name") or p.get("email"),
                "user_role": p.get("role", "user"),
                "event_type": "Security",
                "module": "Authentication",
                "action": "Failed Two-Factor Verification",
                "status": "Failed",
                "ip_address": raw_req.client.host if raw_req.client else "127.0.0.1",
            }).aexecute()
        except Exception:
            pass
        raise HTTPException(status_code=401, detail="Invalid 6-digit authenticator code or backup code")

    # Single-use consumption after successful verification
    await _get_pending_mfa_challenge(jti, consume=True)

    try:
        await sb.table("audit_logs").insert({
            "user_id": user_id,
            "user_email": p.get("email"),
            "user_name": p.get("full_name") or p.get("email"),
            "user_role": p.get("role", "user"),
            "event_type": "Security",
            "module": "Authentication",
            "action": f"Completed Two-Factor Login ({'Backup Recovery Code' if mfa_kind == 'backup' else 'Authenticator TOTP'})",
            "status": "Success",
            "ip_address": raw_req.client.host if raw_req.client else "127.0.0.1",
        }).aexecute()
    except Exception:
        pass

    sec_settings = get_security_settings(p.get("institute_id"))
    return await _issue_tenant_login_session(
        sb=sb,
        raw_req=raw_req,
        p=p,
        sec_settings=sec_settings,
        supabase_access_token=challenge.get("supabase_access_token"),
        supabase_refresh_token=challenge.get("supabase_refresh_token"),
    )


@router.post("/register",
    summary="User Registration",
    description="Register a new user account with email, password, and profile information",
    responses={
        200: {
            "description": "Registration successful",
            "model": RegisterResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": True,
                        "message": "Registration successful"
                    }
                }
            }
        },
        400: {
            "description": "Registration failed",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Registration failed: Email already exists"
                    }
                }
            }
        }
    }
)
async def register(request: RegisterRequest, http_request: Request, current_user: dict = Depends(get_current_user)):
    """Register new user (restricted to authenticated institute/platform administrators)."""
    try:
        sb = get_supabase()
        caller_role = str(current_user.get("role") or "").lower()
        is_cross = is_cross_institution_caller(current_user)
        allowed_creators = {"admin", "teacher_admin", "student_admin", "principal", "director", "hr", "super_admin", "superadmin", "platform_owner", "platform_super_admin"}
        if caller_role not in allowed_creators and not is_cross:
            raise HTTPException(status_code=403, detail="Only administrators can register new accounts")

        institute_id = request.institute_id
        if not institute_id or institute_id.strip() == "":
            institute_id = None if is_cross else current_user.get("institute_id")

        if not is_cross and institute_id and str(institute_id) != str(current_user.get("institute_id") or ""):
            raise HTTPException(status_code=403, detail="Cannot create users outside your own institute")

        # Validate password complexity
        sec_settings = get_security_settings(institute_id)
        validate_password_complexity(request.password, sec_settings.get("password_policy", "Strong"))

        # Check if email already registered in profiles
        existing = await sb.table("profiles").select("id").eq("email", request.email).maybe_single().aexecute()
        if existing.data:
            raise HTTPException(status_code=409, detail="Email already exists")

        # Prevent privilege escalation to platform roles via institute registration endpoint
        is_superadmin = request.role.lower() in ("super_admin", "superadmin", "platform_owner", "platform_super_admin")
        if is_superadmin:
            raise HTTPException(
                status_code=403,
                detail="Platform roles cannot be created through institute registration.",
            )

        if not institute_id:
            raise HTTPException(status_code=400, detail="Institute/Institution is required for non-superadmin roles")
        institute_res = await sb.table("institutes").select("subscription_status").eq("id", institute_id).maybe_single().aexecute()
        if not institute_res.data:
            raise HTTPException(status_code=404, detail="The specified institute does not exist")
        if (institute_res.data.get("subscription_status") or "").lower() in ("suspended", "expired", "cancelled"):
            raise HTTPException(status_code=403, detail="Cannot create user: The institute subscription is inactive or suspended")

        # Enforce subscription student / teacher / user quotas on backend
        from app.services.subscription_service import ensure_quota_available
        await ensure_quota_available(institute_id, "limit.max_users", 1)
        if request.role.lower() == "student":
            await ensure_quota_available(institute_id, "limit.max_students", 1)
        elif request.role.lower() == "teacher":
            await ensure_quota_available(institute_id, "limit.max_teachers", 1)

        try:
            auth_response = await sb.auth().admin_create_user({
                "email": request.email,
                "password": request.password,
                "app_metadata": {
                    "role": request.role
                }
            })
        except Exception as auth_err:
            err_msg = str(auth_err).lower()
            if "already" in err_msg or "exists" in err_msg:
                raise HTTPException(status_code=409, detail="An authentication account already exists for this email")
            raise HTTPException(status_code=400, detail=f"Auth provisioning failed: {str(auth_err)}")

        # Generate role-specific prefix
        role_lower = request.role.lower()
        if "student" in role_lower:
            prefix = "STU"
        elif "teacher" in role_lower:
            prefix = "TEA"
        elif "super" in role_lower:
            prefix = "SUP"
        elif "admin" in role_lower:
            prefix = "ADM"
        elif role_lower in ["principal", "director"]:
            prefix = "MGT"
        else:
            prefix = role_lower[:3].upper()
        generated_user_id = f"{prefix}-{uuid.uuid4().hex[:6].upper()}"

        await sb.table("profiles").insert({
            "id": auth_response.user.id,
            "institute_id": institute_id if not is_superadmin else None,
            "user_id": generated_user_id,
            "full_name": request.full_name,
            "email": request.email,
            "role": request.role,
            "class": request.class_name,
            "department": request.department,
            "manager_id": request.manager_id,
        }).aexecute()

        try:
            from app.services.master_hub_client import schedule_master_sync
            schedule_master_sync(
                identities=[{
                    "email": request.email,
                    "org_id": institute_id,
                    "role_code": request.role,
                    "portal_scope": "admin",
                    "app_code": "edushamiit_admin",
                    "full_name": request.full_name,
                    "password": request.password,
                    "auth_user_id": str(auth_response.user.id),
                    "external_user_id": str(auth_response.user.id),
                    "department": request.department or "",
                    "source_stack": "edushamiit",
                }]
            )
        except Exception:
            pass

        welcome_sent = False
        try:
            from app.services.email_service import dispatch_dynamic_welcome_email
            welcome_sent = await dispatch_dynamic_welcome_email(
                scope="institute",
                user_id=str(auth_response.user.id),
                email=request.email,
                full_name=request.full_name,
                role_label=request.role,
                user_code=generated_user_id,
                institute_id=institute_id,
                request_host=http_request.headers.get("host"),
            )
        except Exception:
            welcome_sent = False

        return {
            "success": True,
            "message": (
                "Registration successful. Welcome email with password setup link sent."
                if welcome_sent
                else "Registration successful"
            ),
            "welcome_email_sent": welcome_sent,
        }
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=400, detail=f"Registration failed: {str(e)}")


@router.get("/plans",
    summary="Get subscription plans",
    description="List all available subscription plans for onboarding"
)
async def list_public_plans():
    try:
        sb = get_supabase()
        res = await sb.table("subscription_plans").select("*").order("price_per_month").aexecute()
        plans = res.data or []
        return {"success": True, "data": {"plans": plans}}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to fetch plans: {str(e)}")


@router.post("/onboard-institute",
    summary="Onboard a new institute",
    description="Register a new institute, its initial admin, and setup subscription/payment"
)
async def onboard_institute(request: OnboardInstituteRequest, current_user: dict = Depends(get_current_user)):
    try:
        if not is_cross_institution_caller(current_user):
            raise HTTPException(status_code=403, detail="Only authorized platform administrators can onboard institutes")
        sb = get_supabase()
        
        # 1. Check if email already registered
        existing = await sb.table("profiles").select("id").eq("email", request.email).maybe_single().aexecute()
        if existing.data:
            raise HTTPException(status_code=400, detail="Email already exists")
            
        # 2. Validate password complexity
        if len(request.password) < 8:
            raise HTTPException(status_code=400, detail="Password must be at least 8 characters")
            
        # 3. Create a new institute in institutes table with subscription_status = 'new'
        institute_data = {
            "name": request.institute_name,
            "address": request.institute_address,
            "phone": request.institute_phone,
            "board": request.board,
            "subscription_status": "new",
            "subscription_tier": request.plan_code,
            "owner_name": request.full_name,
            "owner_email": request.email,
            "subscription_start_date": datetime.now(timezone.utc).isoformat(),
            "subscription_end_date": (datetime.now(timezone.utc) + timedelta(days=365)).isoformat() if request.billing_cycle == "yearly" else (datetime.now(timezone.utc) + timedelta(days=30)).isoformat()
        }
        
        institute_res = await sb.table("institutes").insert(institute_data).aexecute()
        if not institute_res.data:
            raise Exception("Failed to create institute record")
            
        new_institute = institute_res.data[0]
        institute_id = new_institute["id"]

        # Seed complete default public website pages, sections & CMS content for the new institute
        try:
            from app.services.db_pool import call_sp as _call_sp
            await _call_sp("fn_website_seed_defaults", "%s::UUID", (str(institute_id),))
        except Exception:
            pass
        
        # 4. Create the admin user in Supabase auth
        auth_response = await sb.auth().admin_create_user({
            "email": request.email,
            "password": request.password,
            "app_metadata": {
                "role": "admin"
            }
        })
        user_id = auth_response.user.id
        
        # 5. Insert profile
        generated_user_id = f"ADM-{uuid.uuid4().hex[:6].upper()}"
        await sb.table("profiles").insert({
            "id": user_id,
            "institute_id": institute_id,
            "user_id": generated_user_id,
            "full_name": request.full_name,
            "email": request.email,
            "role": "admin",
        }).aexecute()
        
        # 6. Insert mail subscription
        await sb.table("institute_mail_subscriptions").insert({
            "institute_id": institute_id,
            "enabled": True,
            "pricing_model": "per_email",
            "rate_per_unit": 0.10,
            "monthly_limit": 5000,
            "emails_sent": 0
        }).aexecute()
        
        # 7. Insert payment record in pending state unless verified gateway settlement is recorded separately
        await sb.table("payments").insert({
            "institute_id": institute_id,
            "amount": request.payment_amount,
            "payment_method": request.payment_method,
            "status": "pending",
            "description": f"Subscription onboarding invoice for plan: {request.plan_code} ({request.billing_cycle})",
            "initiated_by": user_id,
            "transaction_id": f"TXN-{uuid.uuid4().hex[:8].upper()}"
        }).aexecute()

        try:
            from app.services.master_hub_client import schedule_master_sync
            schedule_master_sync(
                organizations=[{
                    "id": str(institute_id),
                    "name": getattr(request, "institute_name", None) or new_institute.get("name") or "Institute",
                    "code": new_institute.get("code") or "",
                    "org_type": "INSTITUTE",
                    "app_code": "edushamiit_admin",
                    "owner_email": request.email,
                    "owner_name": request.full_name,
                    "status": "trial",
                }],
                identities=[{
                    "email": request.email,
                    "org_id": str(institute_id),
                    "role_code": "admin",
                    "portal_scope": "admin",
                    "app_code": "edushamiit_admin",
                    "full_name": request.full_name,
                    "password": request.password,
                    "auth_user_id": str(user_id),
                    "external_user_id": str(user_id),
                    "source_stack": "edushamiit",
                }],
            )
        except Exception:
            pass

        return {
            "success": True,
            "message": "Institute registered successfully. Pending superadmin approval.",
            "data": {
                "institute_id": institute_id,
                "user_id": user_id
            }
        }
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Onboarding failed: {str(e)}")


@router.post("/refresh",
    summary="Token Refresh",
    description="Refresh JWT token using refresh token",
    responses={
        200: {
            "description": "Token refreshed successfully",
            "model": RefreshResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": True,
                        "data": {
                            "token": "eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9..."
                        }
                    }
                }
            }
        },
        400: {
            "description": "Invalid request",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Refresh token required"
                    }
                }
            }
        },
        401: {
            "description": "Token refresh failed",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Token refresh failed: Invalid refresh token"
                    }
                }
            }
        }
    }
)
async def refresh_token(request: RefreshRequest):
    """Refresh JWT token."""
    try:
        sb = get_supabase()
        refresh_token = request.refresh_token

        auth_response = await sb.auth().refresh_session(refresh_token)
        profile = await sb.table("profiles").select("*").eq("id", auth_response.user.id).single().aexecute()

        p = profile.data

        # Check institute subscription status (allow active, trial, grace_period; block suspended, expired, cancelled, new)
        role_lower = p.get("role", "").lower()
        institute_id = p.get("institute_id")
        if institute_id and role_lower not in ("super_admin", "superadmin", "platform_owner"):
            institute_res = await sb.table("institutes").select("subscription_status").eq("id", institute_id).maybe_single().aexecute()
            if institute_res.data:
                institute_status = institute_res.data.get("subscription_status")
                if institute_status:
                    status_lower = institute_status.lower()
                    if status_lower in ("new", "expired", "suspended", "cancelled"):
                        raise HTTPException(
                            status_code=403,
                            detail=f"Access denied: Institute subscription is {status_lower}."
                        )

        token = jwt.encode(
            {
                "sub": auth_response.user.id,
                "institute_id": p["institute_id"],
                "role": p["role"],
                "class": p.get("class"),
                "email": p.get("email"),
                "exp": datetime.now(timezone.utc) + timedelta(days=7),
            },
            JWT_SECRET,
            algorithm=JWT_ALGORITHM,
        )

        return RefreshResponse(
            success=True,
            data={"token": token}
        )
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=401, detail=f"Token refresh failed: {str(e)}")


def generate_otp(length: int = 6) -> str:
    """Generate a cryptographically secure random OTP."""
    import secrets as _secrets
    return "".join(str(_secrets.randbelow(10)) for _ in range(length))


async def check_rate_limit(sb, identifier: str) -> bool:
    """Check if user has exceeded rate limit for OTP requests."""
    one_hour_ago = datetime.now(timezone.utc) - timedelta(hours=1)
    
    result = await sb.table("password_resets").select("id").eq("user_id", identifier).gte("created_at", one_hour_ago.isoformat()).aexecute()
    
    return len(result.data) < settings.OTP_RATE_LIMIT_PER_HOUR


async def find_user_by_identifier(sb, identifier: str, target_institute_id: Optional[str] = None) -> dict:
    """Find user by email or user_id (multi-org aware)."""
    clean = (identifier or "").strip()
    if not clean:
        return None
    if "@" in clean:
        found = await _find_best_profile_by_email(sb, clean.lower(), target_institute_id=target_institute_id)
        if found:
            return found

    # Try to find by user_id (UUID or ERP code)
    try:
        uuid.UUID(clean)
        result = await sb.table("profiles").select("*").eq("id", clean).maybe_single().aexecute()
        if result.data:
            return result.data
    except ValueError:
        pass

    q = sb.table("profiles").select("*").eq("user_id", clean)
    if target_institute_id:
        q = q.eq("institute_id", target_institute_id)
    res = await q.limit(1).aexecute()
    return res.data[0] if res.data else None


@router.post("/send-otp",
    summary="Send OTP",
    description="Send OTP to user's email for password reset. Identifier can be email or user_id.",
    responses={
        200: {
            "description": "OTP sent successfully",
            "model": OtpResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": True,
                        "message": "OTP sent successfully",
                        "expires_in": 900
                    }
                }
            }
        },
        400: {
            "description": "Invalid request",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Identifier (email or user_id) required"
                    }
                }
            }
        },
        404: {
            "description": "User not found",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "User not found"
                    }
                }
            }
        },
        429: {
            "description": "Rate limit exceeded",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Rate limit exceeded. Maximum 3 OTP requests per hour."
                    }
                }
            }
        },
        500: {
            "description": "Server error",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Failed to send OTP: Database error"
                    }
                }
            }
        }
    }
)
async def send_otp(request: EnhancedSendOtpRequest):
    """Send OTP for password reset."""
    try:
        sb = get_supabase()
        email_service = get_email_service()
        
        identifier = request.identifier
        user_name = request.user_name
        
        # Find user
        user = await find_user_by_identifier(sb, identifier)
        if not user:
            raise HTTPException(status_code=404, detail="User not found")
        
        user_id = user["id"]
        user_email = user.get("email") or (identifier if "@" in identifier else None)
        full_name = user.get("full_name", user_name)
        
        # Check rate limit
        if not await check_rate_limit(sb, user_id):
            raise HTTPException(
                status_code=429, 
                detail=f"Rate limit exceeded. Maximum {settings.OTP_RATE_LIMIT_PER_HOUR} OTP requests per hour."
            )
        
        # Invalidate any pending OTPs for this user
        await sb.table("password_resets").update({"status": "used"}).eq("user_id", user_id).eq("status", "pending").aexecute()
        
        # Generate OTP
        otp = generate_otp(settings.OTP_LENGTH)
        expires_at = datetime.now(timezone.utc) + timedelta(minutes=settings.OTP_EXPIRATION_MINUTES)
        
        # Store OTP in database
        await sb.table("password_resets").insert({
            "user_id": user_id,
            "institute_id": user.get("institute_id"),
            "otp": otp,
            "expires_at": expires_at.isoformat(),
            "status": "pending"
        }).aexecute()
        
        # Send email with OTP
        import asyncio
        from app.services.email_service import smtp_scope_ctx
        token = smtp_scope_ctx.set("admin")
        try:
            email_sent = await asyncio.to_thread(email_service.send_otp_email, user_email, otp, full_name)
        finally:
            smtp_scope_ctx.reset(token)
        
        if not email_sent:
            logging.error(f"Failed to send OTP email to {user_email}")
            raise HTTPException(
                status_code=502,
                detail="Failed to deliver OTP email via SMTP provider. Check SMTP settings or try again.",
            )
        
        expires_in = int(settings.OTP_EXPIRATION_MINUTES * 60)
        
        return OtpResponse(
            success=True,
            message="OTP sent successfully",
            expires_in=expires_in
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logging.error(f"Error sending OTP: {str(e)}")
        raise HTTPException(status_code=500, detail=f"Failed to send OTP: {str(e)}")


@router.post("/verify-otp",
    summary="Verify OTP",
    description="Verify OTP for password reset using identifier and OTP code",
    responses={
        200: {
            "description": "OTP verified successfully",
            "model": VerifyOtpResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": True,
                        "message": "OTP verified successfully"
                    }
                }
            }
        },
        400: {
            "description": "Invalid OTP",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Identifier and OTP required"
                    }
                }
            }
        },
        404: {
            "description": "User not found",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "User not found"
                    }
                }
            }
        },
        500: {
            "description": "Server error",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Failed to verify OTP: Database error"
                    }
                }
            }
        }
    }
)
async def verify_otp(request: VerifyOtpRequest):
    """Verify OTP for password reset."""
    try:
        sb = get_supabase()
        
        identifier = request.identifier
        otp = request.otp
        
        # Find user
        user = await find_user_by_identifier(sb, identifier)
        if not user:
            raise HTTPException(status_code=404, detail="User not found")
        
        user_id = user["id"]
        
        # Find valid OTP
        now = datetime.now(timezone.utc).isoformat()
        result = await sb.table("password_resets").select("*").eq("user_id", user_id).eq("otp", otp).eq("status", "pending").gte("expires_at", now).aexecute()
        
        if not result.data:
            try:
                existing = await sb.table("password_resets")\
                    .select("*")\
                    .eq("user_id", user_id)\
                    .eq("status", "pending")\
                    .order("created_at", ascending=False)\
                    .limit(1)\
                    .aexecute()
                if existing.data and len(existing.data) > 0:
                    rec = existing.data[0]
                    now_dt = datetime.now(timezone.utc)
                    exp_raw = rec["expires_at"].replace("Z", "+00:00")
                    exp_dt = datetime.fromisoformat(exp_raw)
                    if now_dt > exp_dt:
                        raise HTTPException(
                            status_code=400,
                            detail="This verification code has expired. Please click 'Resend OTP' to receive a fresh code."
                        )
                    else:
                        raise HTTPException(
                            status_code=400,
                            detail="The 6-digit OTP code entered is incorrect. Please verify the code sent to your email and try again."
                        )
            except HTTPException:
                raise
            except Exception:
                pass

            raise HTTPException(status_code=400, detail="The 6-digit OTP code entered is incorrect or expired. Please check your email and try again.")
        
        # Mark OTP as verified
        otp_record = result.data[0]
        await sb.table("password_resets").update({"status": "verified"}).eq("id", otp_record["id"]).aexecute()
        
        return VerifyOtpResponse(
            success=True,
            message="OTP verified successfully"
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logging.error(f"Error verifying OTP: {str(e)}")
        raise HTTPException(status_code=500, detail=f"Failed to verify OTP: {str(e)}")


@router.post("/reset-password",
    summary="Reset Password",
    description="Reset user password using OTP verification",
    responses={
        200: {
            "description": "Password reset successfully",
            "model": ResetPasswordResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": True,
                        "message": "Password reset successfully"
                    }
                }
            }
        },
        400: {
            "description": "Invalid request",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Identifier, OTP, and new password required"
                    }
                }
            }
        },
        404: {
            "description": "User not found",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "User not found"
                    }
                }
            }
        },
        500: {
            "description": "Server error",
            "model": ErrorResponse,
            "content": {
                "application/json": {
                    "example": {
                        "success": False,
                        "detail": "Failed to reset password: Database error"
                    }
                }
            }
        }
    }
)
async def reset_password(request: EnhancedResetPasswordRequest):
    """Reset password using OTP."""
    try:
        sb = get_supabase()
        email_service = get_email_service()
        
        identifier = request.identifier
        otp = request.otp
        new_password = request.new_password
        
        # Find user
        user = await find_user_by_identifier(sb, identifier)
        if not user:
            raise HTTPException(status_code=404, detail="User not found")
        
        user_id = user["id"]
        user_email = user.get("email", identifier)
        full_name = user.get("full_name")

        # Validate password complexity
        sec_settings = get_security_settings(user.get("institute_id"))
        validate_password_complexity(new_password, sec_settings.get("password_policy", "Strong"))
        
        # Find and verify OTP (accept both pending and verified, as verified means it's been confirmed in the previous step)
        now = datetime.now(timezone.utc).isoformat()
        result = await sb.table("password_resets").select("*").eq("user_id", user_id).eq("otp", otp).in_("status", ["pending", "verified"]).gte("expires_at", now).aexecute()
        
        if not result.data:
            raise HTTPException(status_code=400, detail="Invalid or expired OTP")
        
        otp_record = result.data[0]
        
        # Update password using Supabase Admin API
        try:
            # Use the Supabase REST API to update the user's password
            client = await sb.get_async_client()
            
            admin_url = f"{settings.SUPABASE_URL}/auth/v1/admin/users/{user_id}"
            headers = {
                "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
                "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
                "Content-Type": "application/json"
            }
            
            response = await client.put(
                admin_url,
                headers=headers,
                json={"password": new_password},
                timeout=10.0
            )
            
            if response.status_code != 200:
                error_data = response.json()
                raise Exception(error_data.get("message", "Failed to update password"))
                
        except Exception as e:
            logging.error(f"Failed to update password via Supabase Admin API: {str(e)}")
            raise HTTPException(status_code=500, detail=f"Failed to update password: {str(e)}")
        
        # Mark OTP as used
        await sb.table("password_resets").update({"status": "used"}).eq("id", otp_record["id"]).aexecute()

        try:
            from app.services.master_hub_client import schedule_master_sync
            schedule_master_sync(
                identities=[{
                    "email": user_email,
                    "full_name": full_name,
                    "password": request.new_password,
                    "source_stack": "edushamiit",
                }]
            )
        except Exception:
            pass
        
        # Send confirmation email without blocking event loop
        import asyncio
        email_sent = await asyncio.to_thread(email_service.send_password_reset_confirmation, user_email, full_name)
        if not email_sent:
            logging.warning(f"Failed to send confirmation email to {user_email}")
        
        return ResetPasswordResponse(
            success=True,
            message="Password reset successfully"
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logging.error(f"Error resetting password: {str(e)}")
        raise HTTPException(status_code=500, detail=f"Failed to reset password: {str(e)}")


@router.delete("/users/{identifier}")
@router.delete("/user/{identifier}")
async def delete_user(identifier: str, user=Depends(get_current_user)):
    """Delete a user and their application-level profile.
    Requires admin/super_admin role; non-super_admin callers are restricted to their own institute.
    """
    try:
        from app.services.rbac_service import has_permission
        if not (user.get("is_system_root") or has_permission(user, "users.screen.main.delete")):
            raise HTTPException(status_code=403, detail="Access denied: Missing user delete permission")
        caller_role = str(user.get("role") or "").lower()
        caller_institute_id = user.get("institute_id")
        sb = get_supabase()
        
        # 1. Resolve the Auth UUID and institute_id from the profile record
        auth_uuid = None
        target_institute_id = None
        
        # Check if identifier looks like a UUID
        is_uuid = False
        try:
            uuid.UUID(identifier)
            is_uuid = True
        except ValueError:
            is_uuid = False

        # Query profile to find the actual Auth record UUID
        if is_uuid:
            # Try finding by internal ID first (which is the Auth UUID)
            profile = await sb.table("profiles").select("id, institute_id").eq("id", identifier).maybe_single().aexecute()
            if profile.data:
                auth_uuid = profile.data["id"]
                target_institute_id = profile.data.get("institute_id")
        
        # If not found yet, try finding by custom user_id (STU-XXXX)
        if not auth_uuid:
            profile = await sb.table("profiles").select("id, institute_id").eq("user_id", identifier).maybe_single().aexecute()
            if profile.data:
                auth_uuid = profile.data["id"]
                target_institute_id = profile.data.get("institute_id")

        # If not found yet, try finding by email
        if not auth_uuid:
            profile = await sb.table("profiles").select("id, institute_id").eq("email", identifier).maybe_single().aexecute()
            if profile.data:
                auth_uuid = profile.data["id"]
                target_institute_id = profile.data.get("institute_id")

        if not user.get("is_system_root"):
            if not caller_institute_id or not target_institute_id or str(target_institute_id) != str(caller_institute_id):
                raise HTTPException(status_code=403, detail="Access denied: Cannot delete user from another institute")

        # If still not found and contains '@', try database function first, fallback to GoTrue admin API
        if not auth_uuid and "@" in identifier:
            try:
                res = await sb.rpc("get_auth_user_id_by_email", {"email_addr": identifier}).aexecute()
                if res.data:
                    if isinstance(res.data, list) and res.data[0]:
                        auth_uuid = res.data[0]
                    elif isinstance(res.data, str):
                        auth_uuid = res.data
            except Exception as ex:
                logging.warning(f"Failed to query get_auth_user_id_by_email: {str(ex)}")

            if not auth_uuid:
                try:
                    client = await sb.get_async_client()
                    headers = {
                        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
                        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}"
                    }
                    response = await client.get(
                        f"{settings.SUPABASE_URL}/auth/v1/admin/users",
                        headers=headers,
                        timeout=10.0
                    )
                    if response.status_code == 200:
                        users_data = response.json()
                        users = users_data.get("users", [])
                        for u in users:
                            if u.get("email") == identifier:
                                auth_uuid = u.get("id")
                                break
                except Exception as ex:
                    logging.warning(f"Failed to query auth.users by email: {str(ex)}")

        # If we still don't have a UUID, and the identifier is a UUID, we assume it's a headless Auth user
        if not auth_uuid and is_uuid:
            auth_uuid = identifier

        if not auth_uuid:
            raise HTTPException(status_code=404, detail=f"User {identifier} not found in profile system or auth records.")

        # 2. Delete from Supabase Auth (admin privileges)
        auth_deleted = False
        try:
            await sb.auth().admin_delete_user(auth_uuid)
            auth_deleted = True
        except Exception as e:
            logging.warning(f"Auth record deletion failed for {auth_uuid}: {str(e)}")
            
        # 3. Delete from profiles table and all cascading records using RPC stored procedure
        await sb.rpc("rpc_admin_delete_user_cascade", {"p_user_id": auth_uuid}).aexecute()
        
        return {
            "success": True,
            "message": f"User {identifier} deleted successfully. Auth record removed: {auth_deleted}."
        }
    except HTTPException:
        raise
    except Exception as e:
        logging.error(f"Error deleting user {identifier}: {str(e)}")
        raise HTTPException(status_code=500, detail=f"Failed to delete user: {str(e)}")


# ──────────────────────────────────────────────────────────────
# OTP AUTHENTICATION ENDPOINTS
# ──────────────────────────────────────────────────────────────

@router.post("/send-login-otp")
async def send_login_otp(request: SendLoginOtpRequest, raw_req: Request):
    try:
        sb = get_supabase()
        email_service = get_email_service()
        target_institute_id = _resolve_target_institute_from_request(raw_req)

        user = await find_user_by_identifier(sb, request.identifier, target_institute_id=target_institute_id)
        if not user and "@" not in (request.identifier or ""):
            raise HTTPException(status_code=404, detail="User not found")

        from app.services.domain_service import (
            assert_domain_tenant_match,
            extract_request_hostname,
        )
        from app.services.master_hub_client import proxy_central_identity_post

        if user:
            assert_domain_tenant_match(raw_req, user.get("institute_id"))
            # Check institute subscription status
            role_lower = user.get("role", "").lower()
            institute_id = user.get("institute_id")
            if institute_id and role_lower != "super_admin":
                institute_res = await sb.table("institutes").select("subscription_status").eq("id", institute_id).maybe_single().aexecute()
                if institute_res.data:
                    institute_status = institute_res.data.get("subscription_status")
                    if institute_status:
                        status_lower = institute_status.lower()
                        if status_lower in ("new", "expired"):
                            raise HTTPException(
                                status_code=403,
                                detail=f"Access denied: Institute subscription is {status_lower}."
                            )

        user_id = user["id"] if user else None
        user_email = (user.get("email") if user else None) or (request.identifier.strip().lower() if "@" in request.identifier else None)

        req_host, _ = extract_request_hostname(raw_req)
        central_res = await proxy_central_identity_post(
            "/otp/send",
            {
                "identifier": user_email or request.identifier,
                "purpose": "login",
                "app_code": "edushamiit_admin",
                "host": req_host or "",
            },
        )
        if isinstance(central_res, dict) and int(central_res.get("status_code") or 0) == 200:
            c_body = central_res.get("body") if isinstance(central_res.get("body"), dict) else {}
            if c_body.get("success"):
                return OtpResponse(
                    success=True,
                    message=str(c_body.get("message") or "Login OTP sent successfully"),
                    expires_in=int(c_body.get("expires_in") or int(settings.OTP_EXPIRATION_MINUTES * 60)),
                )
        elif isinstance(central_res, dict) and int(central_res.get("status_code") or 0) in (403, 429):
            c_body = central_res.get("body") if isinstance(central_res.get("body"), dict) else {}
            raise HTTPException(
                status_code=int(central_res["status_code"]),
                detail=str(c_body.get("detail") or "OTP request denied"),
            )

        if not user:
            raise HTTPException(status_code=404, detail="User not found")

        # Generate & store OTP atomically via RPC stored procedure (local fallback)
        otp = generate_otp(settings.OTP_LENGTH)
        try:
            await sb.rpc("rpc_process_send_login_otp", {
                "p_identifier": request.identifier,
                "p_otp_code": otp,
                "p_ip_address": None
            }).aexecute()
        except Exception as rpc_err:
            logging.warning(f"RPC send OTP failed, falling back to direct table write: {rpc_err}")
            expires_at = datetime.now(timezone.utc) + timedelta(minutes=settings.OTP_EXPIRATION_MINUTES)
            await sb.table("password_resets").update({"status": "used"}).eq("user_id", user_id).eq("status", "pending").aexecute()
            await sb.table("password_resets").insert({
                "institute_id": user.get("institute_id"),
                "user_id": user_id,
                "otp": otp,
                "expires_at": expires_at.isoformat(),
                "status": "pending"
            }).aexecute()

        
        # Send mail asynchronously and fail explicitly if SMTP delivery fails
        import asyncio
        from app.services.email_service import smtp_scope_ctx
        token = smtp_scope_ctx.set("admin")
        try:
            sent = await asyncio.to_thread(email_service.send_login_otp_email, user_email, otp, user.get("full_name"))
        finally:
            smtp_scope_ctx.reset(token)
        if not sent:
            logging.error(f"Failed to send login OTP email to {user_email}")
            raise HTTPException(
                status_code=502,
                detail="Failed to deliver login OTP email via SMTP provider. Check Vault SMTP settings or try again.",
            )
            
        return OtpResponse(
            success=True,
            message="Login OTP sent successfully",
            expires_in=int(settings.OTP_EXPIRATION_MINUTES * 60)
        )
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to send login OTP: {str(e)}")

@router.post("/verify-login-otp")
async def verify_login_otp(request: VerifyLoginOtpRequest, raw_req: Request):
    try:
        sb = get_supabase()
        target_institute_id = _resolve_target_institute_from_request(raw_req)
        user = await find_user_by_identifier(sb, request.identifier, target_institute_id=target_institute_id)
        if not user and "@" not in (request.identifier or ""):
            raise HTTPException(status_code=404, detail="User not found")

        from app.services.domain_service import (
            assert_domain_tenant_match,
            extract_request_hostname,
        )
        from app.services.master_hub_client import (
            proxy_central_identity_post,
            schedule_master_sync,
        )

        if user:
            assert_domain_tenant_match(raw_req, user.get("institute_id"))
            role_lower = user.get("role", "").lower()
            institute_id = user.get("institute_id")
            if institute_id and role_lower != "super_admin":
                institute_res = await sb.table("institutes").select("subscription_status").eq("id", institute_id).maybe_single().aexecute()
                if institute_res.data:
                    institute_status = institute_res.data.get("subscription_status")
                    if institute_status:
                        status_lower = institute_status.lower()
                        if status_lower in ("new", "expired"):
                            raise HTTPException(
                                status_code=403,
                                detail=f"Access denied: Institute subscription is {status_lower}."
                            )

        req_host, _ = extract_request_hostname(raw_req)
        central_res = await proxy_central_identity_post(
            "/otp/verify",
            {
                "identifier": (user.get("email") if user else None) or request.identifier.strip().lower(),
                "otp": request.otp.strip(),
                "purpose": "login",
                "app_code": "edushamiit_admin",
                "host": req_host or "",
                **({"role": request.role} if request.role else {}),
            },
        )
        otp_valid = False
        if isinstance(central_res, dict):
            c_status = int(central_res.get("status_code") or 0)
            c_body = central_res.get("body") if isinstance(central_res.get("body"), dict) else {}
            if c_status == 200 and (c_body.get("success") or c_body.get("mfa_required")):
                otp_valid = True
                if not user and "@" in (request.identifier or ""):
                    user = await _ensure_local_profile_from_central(
                        sb,
                        request.identifier.strip().lower(),
                        c_body,
                        target_institute_id=target_institute_id,
                    )
            elif c_status in (403, 429):
                raise HTTPException(
                    status_code=c_status,
                    detail=str(c_body.get("detail") or "OTP verification denied"),
                )

        if not user:
            raise HTTPException(status_code=404, detail="User not found")

        assert_domain_tenant_match(raw_req, user.get("institute_id"))
        user_id = user["id"]

        admin_roles = {
            "admin", "teacher_admin", "student_admin", "super_admin", "director", 
            "principal", "finance", "hr", "transport", "library", "security", 
            "sports", "support", "driver", "hostel", "exam_ctrl"
        }
        req_role = request.role.lower() if request.role else ""
        user_role = user["role"].lower()
        roles_match = (req_role == user_role) or (req_role in admin_roles and user_role in admin_roles)
        
        if request.role and not roles_match:
            raise HTTPException(status_code=403, detail="Selected role does not match registered profile")

        # Verify OTP code atomically via RPC stored procedure
        if not otp_valid:
            try:
                otp_res = await sb.rpc("rpc_process_verify_login_otp", {
                    "p_identifier": request.identifier,
                    "p_otp_code": request.otp
                }).aexecute()

                data = otp_res.data[0] if isinstance(otp_res.data, list) and len(otp_res.data) > 0 else otp_res.data
                if isinstance(data, dict) and data.get("success"):
                    otp_valid = True
            except Exception as rpc_err:
                logging.warning(f"RPC verify OTP failed: {rpc_err}")
            
        if not otp_valid:
            # Fallback to direct password_resets lookup
            now = datetime.now(timezone.utc).isoformat()
            direct_check = await sb.table("password_resets")\
                .select("*")\
                .eq("user_id", user_id)\
                .eq("otp", request.otp)\
                .in_("status", ["pending", "verified"])\
                .gte("expires_at", now)\
                .order("created_at", ascending=False)\
                .limit(1)\
                .aexecute()
                
            if direct_check.data and len(direct_check.data) > 0:
                otp_valid = True
                await sb.table("password_resets").update({"status": "used"}).eq("id", direct_check.data[0]["id"]).aexecute()
                await sb.table("profiles").update({
                    "last_failed_login": None,
                    "failed_login_attempts": 0,
                    "lockout_until": None,
                    "updated_at": datetime.now(timezone.utc).isoformat()
                }).eq("id", user_id).aexecute()

        if not otp_valid:
            # Differentiate between incorrect OTP and expired OTP for optimal user feedback
            try:
                existing = await sb.table("password_resets")\
                    .select("*")\
                    .eq("user_id", user_id)\
                    .in_("status", ["pending", "verified"])\
                    .order("created_at", ascending=False)\
                    .limit(1)\
                    .aexecute()
                
                if existing.data and len(existing.data) > 0:
                    rec = existing.data[0]
                    now_dt = datetime.now(timezone.utc)
                    exp_raw = rec["expires_at"].replace("Z", "+00:00")
                    exp_dt = datetime.fromisoformat(exp_raw)
                    if now_dt > exp_dt:
                        raise HTTPException(
                            status_code=400,
                            detail="This verification code has expired. Please click 'Resend OTP' to receive a fresh code."
                        )
                    else:
                        raise HTTPException(
                            status_code=400,
                            detail="The 6-digit OTP code entered is incorrect. Please verify the code sent to your email and try again."
                        )
            except HTTPException:
                raise
            except Exception:
                pass

            raise HTTPException(
                status_code=400,
                detail="The 6-digit OTP code entered is incorrect or expired. Please check your email and try again."
            )

        
        from app.services.mfa_sync_service import resolve_effective_mfa_state
        mfa_state = await resolve_effective_mfa_state(str(user.get("email") or ""))
        if (bool(user.get("two_factor_enabled")) and bool(user.get("two_factor_secret"))) or mfa_state.get("enabled"):
            return await _build_mfa_challenge_response(
                user_id=user_id,
                p=user,
                auth_method="email_otp",
            )

        sec_settings = get_security_settings(user.get("institute_id"))
        return await _issue_tenant_login_session(
            sb=sb,
            raw_req=raw_req,
            p=user,
            sec_settings=sec_settings,
        )
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to verify login OTP: {str(e)}")


@router.get("/oauth/providers")
async def list_tenant_oauth_providers(request: Request):
    """Report configured external OAuth providers for EduSHAMIIT (centralized via shamiit.com with local fallback)."""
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


def _resolve_oauth_request_origin(request: Request) -> str:
    xf_proto = (request.headers.get("x-forwarded-proto") or "").split(",")[0].strip().lower()
    xf_host = (request.headers.get("x-forwarded-host") or "").split(",")[0].strip()
    host = xf_host or (request.headers.get("host") or "").strip()
    if not host:
        return "https://eduapi.shamiit.com"
    is_local = host.startswith(("localhost", "127.0.0.1", "[::1]"))
    scheme = xf_proto if xf_proto in ("http", "https") else ("http" if is_local else "https")
    if not is_local and scheme == "http":
        scheme = "https"
    return f"{scheme}://{host}"


_ALLOWED_NATIVE_OAUTH_REDIRECTS = {
    "shamiit-master://oauth-callback",
    "shamiit-partners://oauth-callback",
    "shamiit-admin://oauth-callback",
    "edushamiit://oauth-callback",
    "shamiit-payment-bridge://oauth-callback",
    "shamiit-sms-gateway://oauth-callback",
}


def _is_native_oauth_redirect(url: str) -> bool:
    cand = (url or "").strip().lower()
    return any(cand == base or cand.startswith(base + "?") for base in _ALLOWED_NATIVE_OAUTH_REDIRECTS)


async def _validate_oauth_redirect_to(raw_url: str, request: Request) -> str:
    from urllib.parse import urlparse
    from app.services.domain_service import get_partner_portal_hosts, resolve_tenant_by_host

    req_origin = _resolve_oauth_request_origin(request)
    default_target = f"{req_origin}/login"
    cand = (raw_url or "").strip()
    if not cand:
        return default_target
    if _is_native_oauth_redirect(cand):
        return cand
    parsed = urlparse(cand)
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        return default_target
    origin = f"{parsed.scheme}://{parsed.netloc}".lower()
    host_only = (parsed.hostname or "").lower()
    allowed_exact = {
        req_origin.lower(),
        "https://eduapi.shamiit.com",
        "https://shamiit.com",
        "https://www.shamiit.com",
        "https://master.shamiit.com",
    }
    if (
        origin in allowed_exact
        or host_only in ("localhost", "127.0.0.1")
        or host_only in set(get_partner_portal_hosts())
    ):
        return cand
    try:
        info = await resolve_tenant_by_host(host_only)
        if info and (info.get("is_tenant_domain") or info.get("is_partner_domain")):
            return cand
    except Exception:
        pass
    return default_target


@router.get("/oauth/google/start")
async def tenant_google_oauth_start(
    request: Request,
    redirect_to: str = "",
    app: str = "admin",
    code_challenge: str = "",
    code_challenge_method: str = "S256",
    client_state: str = "",
):
    """Initiate Google OAuth 2.0 Authorization Code flow using Vault-stored or GoTrue credentials."""
    from urllib.parse import quote, urlencode
    from fastapi.responses import RedirectResponse
    from app.services.master_hub_client import (
        fetch_master_oauth_providers,
        public_central_auth_base_url,
    )
    from app.services.mfa_sync_service import (
        create_google_oauth_state,
        resolve_google_oauth_config,
    )

    safe_redirect = await _validate_oauth_redirect_to(redirect_to, request)
    cfg = resolve_google_oauth_config()
    central_base = public_central_auth_base_url(request)
    master_providers = await fetch_master_oauth_providers()
    master_google = (master_providers or {}).get("google") if isinstance(master_providers, dict) else {}
    central_enabled = isinstance(master_google, dict) and bool(master_google.get("enabled"))

    # Centralize GCP OAuth callback via shamiit.com so dynamic partner/institute custom domains
    # never require per-domain redirect URIs in Google Cloud Console.
    if central_enabled or (not cfg["enabled"] and os.environ.get("TESTING") != "1"):
        q_params: Dict[str, str] = {
            "redirect_to": safe_redirect,
            "app": (app or "admin").strip().lower(),
        }
        if code_challenge.strip():
            q_params["code_challenge"] = code_challenge.strip()
            q_params["code_challenge_method"] = (code_challenge_method or "S256").strip()
        if client_state.strip():
            q_params["client_state"] = client_state.strip()[:128]
        return RedirectResponse(
            url=f"{central_base}/api/auth/oauth/google/start?{urlencode(q_params)}",
            status_code=302,
        )

    if not cfg["enabled"] or cfg["mode"] != "vault_oauth2":
        if cfg["enabled"] and cfg["mode"] == "gotrue":
            target = (
                f"/auth/v1/authorize?provider=google"
                f"&redirect_to={quote(safe_redirect, safe='')}"
            )
            return RedirectResponse(url=target, status_code=302)
        raise HTTPException(
            status_code=503,
            detail="Google Sign-In is not configured. Add GOOGLE_CLIENT_ID and GOOGLE_CLIENT_SECRET in shamiit.com Vault Secrets.",
        )

    req_origin = _resolve_oauth_request_origin(request)
    callback_url = cfg.get("redirect_uri") or f"{req_origin}/api/auth/oauth/google/callback"
    state_token = create_google_oauth_state(
        redirect_to=safe_redirect,
        callback_url=callback_url,
        app_code=(app or "admin").strip().lower(),
        code_challenge=code_challenge,
        code_challenge_method=code_challenge_method,
        client_state=client_state,
    )
    params = urlencode({
        "client_id": cfg["client_id"],
        "redirect_uri": callback_url,
        "response_type": "code",
        "scope": "openid email profile",
        "state": state_token,
        "prompt": "select_account",
        "access_type": "online",
    })
    return RedirectResponse(
        url=f"https://accounts.google.com/o/oauth2/v2/auth?{params}",
        status_code=302,
    )


@router.get("/oauth/google/callback")
async def tenant_google_oauth_callback(
    request: Request,
    code: str = "",
    state: str = "",
    error: str = "",
):
    """Handle Google OAuth 2.0 callback, exchange code server-side, and hand off a signed single-use ticket."""
    from urllib.parse import quote
    from fastapi.responses import RedirectResponse
    from app.services.mfa_sync_service import (
        create_google_oauth_ticket,
        exchange_google_auth_code,
        resolve_google_oauth_config,
        verify_google_oauth_state,
    )

    req_origin = _resolve_oauth_request_origin(request)
    fallback_login = f"{req_origin}/login"

    def _error_redirect(target: str, msg: str) -> RedirectResponse:
        sep = "&" if "?" in target else "?"
        return RedirectResponse(url=f"{target}{sep}oauth_error={quote(msg, safe='')}", status_code=302)

    if not state:
        return _error_redirect(fallback_login, "Missing OAuth state parameter.")
    try:
        state_data = verify_google_oauth_state(state)
    except HTTPException as exc:
        return _error_redirect(fallback_login, str(exc.detail))

    redirect_to = state_data.get("redirect_to") or fallback_login
    callback_url = state_data.get("callback_url") or f"{req_origin}/api/auth/oauth/google/callback"

    if error:
        return _error_redirect(redirect_to, f"Google sign-in cancelled or failed ({error}).")
    if not code:
        return _error_redirect(redirect_to, "Google did not return an authorization code.")

    cfg = resolve_google_oauth_config()
    if not cfg["enabled"] or not cfg.get("client_id") or not cfg.get("client_secret"):
        return _error_redirect(redirect_to, "Google OAuth credentials are missing in Vault Secrets.")

    try:
        verified = await exchange_google_auth_code(
            code=code,
            redirect_uri=callback_url,
            client_id=cfg["client_id"],
            client_secret=cfg["client_secret"],
        )
        ticket = create_google_oauth_ticket(
            verified,
            code_challenge=str(state_data.get("cc") or ""),
            code_challenge_method=str(state_data.get("ccm") or "S256"),
        )
    except HTTPException as exc:
        return _error_redirect(redirect_to, str(exc.detail))
    except Exception as exc:
        logger.exception("Unexpected Google OAuth callback failure: %s", exc)
        return _error_redirect(redirect_to, "Google sign-in verification failed. Please try again.")

    base_redirect = redirect_to.split("#", 1)[0]
    cs = str(state_data.get("cs") or "").strip()
    state_qs = f"&client_state={quote(cs, safe='')}" if cs else ""
    if _is_native_oauth_redirect(base_redirect):
        sep = "&" if "?" in base_redirect else "?"
        return RedirectResponse(
            url=f"{base_redirect}{sep}oauth_ticket={quote(ticket, safe='')}&provider=google{state_qs}",
            status_code=302,
        )
    return RedirectResponse(
        url=f"{base_redirect}#oauth_ticket={quote(ticket, safe='')}&provider=google{state_qs}",
        status_code=302,
    )


@router.post("/oauth/google/exchange")
async def tenant_google_oauth_exchange(request: dict, raw_req: Request):
    """Verify Google OAuth ticket / GoTrue token / Google id_token, enforce tenant isolation & 2FA."""
    from app.services.mfa_sync_service import (
        resolve_effective_mfa_state,
        verify_google_oauth_token,
    )
    verified = await verify_google_oauth_token(
        access_token=request.get("access_token"),
        id_token=request.get("id_token"),
        oauth_ticket=request.get("oauth_ticket"),
        code_verifier=request.get("code_verifier"),
    )
    email = verified["email"]
    sb = get_supabase()
    target_institute_id = _resolve_target_institute_from_request(raw_req)
    p = await _find_best_profile_by_email(sb, email, target_institute_id=target_institute_id)
    if not p:
        try:
            from app.services.domain_service import extract_request_hostname
            from app.services.master_hub_client import proxy_central_identity_post
            req_host, _ = extract_request_hostname(raw_req)
            ctx_res = await proxy_central_identity_post(
                "/resolve-context",
                {"email": email, "app_code": "edushamiit_admin", "host": req_host or ""},
            )
            if isinstance(ctx_res, dict) and int(ctx_res.get("status_code") or 0) == 200:
                p = await _ensure_local_profile_from_central(
                    sb,
                    email,
                    ctx_res.get("body") if isinstance(ctx_res.get("body"), dict) else {},
                    target_institute_id=target_institute_id,
                )
        except Exception:
            pass
    if not p:
        raise HTTPException(
            status_code=403,
            detail=f"No active account is registered for '{email}'. Contact your administrator.",
        )
    if str(p.get("status") or "ACTIVE").upper() in ("INACTIVE", "SUSPENDED", "LOCKED", "DISABLED"):
        raise HTTPException(status_code=403, detail="Account is suspended or inactive")

    # Enforce strict custom-domain tenant binding on Google SSO login
    from app.services.domain_service import assert_domain_tenant_match
    assert_domain_tenant_match(raw_req, p.get("institute_id"))

    # Enforce active institute subscription on Google SSO login
    role_lower = str(p.get("role") or "").lower()
    institute_id = p.get("institute_id")
    if institute_id and role_lower not in ("super_admin", "superadmin", "platform_owner"):
        inst_res = await sb.table("institutes").select("subscription_status").eq("id", institute_id).maybe_single().aexecute()
        if inst_res.data:
            inst_status = str(inst_res.data.get("subscription_status") or "").lower()
            if inst_status in ("new", "expired", "suspended", "cancelled", "archived", "terminated"):
                raise HTTPException(
                    status_code=403,
                    detail=f"Access denied: Institute subscription is {inst_status}.",
                )

    user_id = str(p["id"])
    try:
        from app.services.master_hub_client import schedule_master_sync
        schedule_master_sync(
            identities=[{
                "email": email,
                "org_id": str(institute_id or "00000000-0000-0000-0000-000000000001"),
                "role_code": role_lower or "user",
                "portal_scope": "admin",
                "app_code": "edushamiit_admin",
                "full_name": str(p.get("full_name") or verified.get("full_name") or ""),
                "auth_user_id": user_id,
                "external_user_id": user_id,
                "source_stack": "edushamiit",
            }]
        )
    except Exception:
        pass
    mfa_state = await resolve_effective_mfa_state(email)
    if (bool(p.get("two_factor_enabled")) and bool(p.get("two_factor_secret"))) or mfa_state.get("enabled"):
        return await _build_mfa_challenge_response(
            user_id=user_id,
            p=p,
            auth_method="google_oauth",
            supabase_access_token=request.get("access_token"),
        )

    sec_settings = get_security_settings(p.get("institute_id"))
    return await _issue_tenant_login_session(
        sb=sb,
        raw_req=raw_req,
        p=p,
        sec_settings=sec_settings,
        supabase_access_token=request.get("access_token"),
    )


# ──────────────────────────────────────────────────────────────
# ADMIN USER DIRECTORY CRUD
# ──────────────────────────────────────────────────────────────

class UpdateUserRequest(BaseModel):
    full_name: Optional[str] = None
    email: Optional[str] = None
    role: Optional[str] = None
    institute_id: Optional[str] = None
    class_name: Optional[str] = None
    password: Optional[str] = None
    status: Optional[str] = None
    department: Optional[str] = None
    manager_id: Optional[str] = None


class AssignManagerRequest(BaseModel):
    user_ids: List[str]
    manager_id: Optional[str] = None


@router.get("/users/stats",
    summary="Get User Directory Statistics",
    description="Retrieve dynamic statistics and summaries for the user directory dashboard."
)
async def get_user_stats(
    institute_id: Optional[str] = None,
    user=Depends(get_current_user)
):
    try:
        is_cross_inst = is_cross_institution_caller(user)
        target_institute_id = institute_id
        if not is_cross_inst:
            target_institute_id = resolve_institute_id(user, None if (not institute_id or institute_id in ("All", "All Institutions")) else institute_id)
        elif target_institute_id in ("All", "All Institutions"):
            target_institute_id = None

        try:
            from app.services.db_pool import call_sp
            sp_stats = await call_sp("fn_perf_get_users_stats", "%s::UUID", (target_institute_id,))
            if isinstance(sp_stats, dict) and "total_users" in sp_stats:
                return {"success": True, "data": sp_stats}
        except Exception as sp_err:
            logger.warning(f"[get_user_stats] SP fallback triggered: {sp_err}")

        sb = get_supabase()
        query = sb.table("profiles").select("id, email, role, status, lockout_until, created_at")
        if target_institute_id:
            query = query.eq("institute_id", target_institute_id)

        res = await query.aexecute()
        users = res.data or []
        
        # Deduplicate users by ID and email
        seen_stats_ids = set()
        seen_stats_emails = set()
        unique_users_for_stats = []
        for u in users:
            uid = str(u.get("id") or "")
            uemail = (u.get("email") or "").strip().lower()
            if uid and uid in seen_stats_ids:
                continue
            if uemail and uemail in seen_stats_emails:
                continue
            if uid:
                seen_stats_ids.add(uid)
            if uemail:
                seen_stats_emails.add(uemail)
            unique_users_for_stats.append(u)

        users = unique_users_for_stats
        total_users = len(users)
        active_users = 0
        inactive_users = 0
        locked_users = 0
        
        from datetime import datetime, timezone, date
        now = datetime.now(timezone.utc)
        today = date.today()
        
        new_this_month = 0
        start_of_month = datetime(today.year, today.month, 1, tzinfo=timezone.utc)
        
        # Query audit logs for real logins today
        from datetime import time
        start_of_day = datetime.combine(today, time.min).replace(tzinfo=timezone.utc)
        logins_query = sb.table("audit_logs").select("id").eq("event_type", "Login").gte("created_at", start_of_day.isoformat())
        if target_institute_id:
            logins_query = logins_query.eq("institute_id", target_institute_id)
        logins_res = await logins_query.aexecute()
        logins_today = len(logins_res.data or [])

        # Query profiles for real registrations today
        regs_query = sb.table("profiles").select("id").gte("created_at", start_of_day.isoformat())
        if target_institute_id:
            regs_query = regs_query.eq("institute_id", target_institute_id)
        regs_res = await regs_query.aexecute()
        regs_today = len(regs_res.data or [])
        
        role_breakdown = {}
        
        for u in users:
            lockout_until_str = u.get("lockout_until")
            is_locked = False
            if lockout_until_str:
                try:
                    lockout_until = datetime.fromisoformat(lockout_until_str.replace("Z", "+00:00"))
                    if lockout_until > now:
                        is_locked = True
                except Exception:
                    pass
                    
            db_status = u.get("status") or "Active"
            if is_locked or db_status == "Locked":
                locked_users += 1
            elif db_status == "Inactive":
                inactive_users += 1
            else:
                active_users += 1
                
            created_at_str = u.get("created_at")
            if created_at_str:
                try:
                    created_at = datetime.fromisoformat(created_at_str.replace("Z", "+00:00"))
                    if created_at >= start_of_month:
                        new_this_month += 1
                except Exception:
                    pass
                    
            role = u.get("role", "user")
            role_breakdown[role] = role_breakdown.get(role, 0) + 1
            
        return {
            "success": True,
            "data": {
                "total_users": total_users,
                "active_users": active_users,
                "inactive_users": inactive_users,
                "locked_users": locked_users,
                "new_this_month": new_this_month,
                "role_breakdown": role_breakdown,
                "activity_summary": {
                    "logins_today": logins_today,
                    "new_registrations_today": regs_today
                }
            }
        }
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to fetch user statistics: {str(e)}")


@router.get("/users",
    summary="List All Users",
    description="Retrieve all profiles with optional search and filters. Restricted by institute for non-super_admins."
)
async def list_users(
    q: Optional[str] = None,
    search: Optional[str] = None,
    role: Optional[str] = None,
    institute_id: Optional[str] = None,
    status: Optional[str] = None,
    department: Optional[str] = None,
    limit: Optional[int] = Query(None, ge=1, le=5000),
    offset: int = Query(0, ge=0),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    user=Depends(get_current_user)
):
    try:
        from app.services.rbac_service import has_permission
        if not (user.get("is_system_root") or has_permission(user, "users.screen.main.view", "users.screen.main.read", "staff_payroll.screen.staff_registry.view")):
            raise HTTPException(status_code=403, detail="Access denied: Insufficient permissions to list users")
        is_cross_inst = is_cross_institution_caller(user)
        effective_institute_id = institute_id if (institute_id and institute_id not in ("All", "All Institutions")) else None
        if not is_cross_inst:
            effective_institute_id = resolve_institute_id(user, effective_institute_id)

        eff_role = role if (role and role != "All") else None
        eff_search = (q or search or "").strip() or None
        eff_status = status if (status and status.lower() != "all") else None
        eff_dept = department if (department and department.lower() != "all") else None
        eff_sort_dir = "ASC" if (sort_dir or sort_order or "DESC").upper() == "ASC" else "DESC"

        try:
            from app.services.db_pool import call_sp
            sp_res = await call_sp(
                "fn_perf_get_users_list",
                "%s, %s::UUID, %s, %s, %s, %s::INT, %s::INT, %s::TEXT, %s::TEXT",
                (eff_role, effective_institute_id, eff_search, eff_status, eff_dept, limit, offset, sort_by or "created_at", eff_sort_dir),
            )
            if isinstance(sp_res, dict) and isinstance(sp_res.get("users"), list):
                seen_user_ids = set()
                seen_user_emails = set()
                unique_users = []
                for u in sp_res["users"]:
                    if not is_cross_institution_caller(user):
                        if str(u.get("role") or "").lower() in ("super_admin", "superadmin", "platform_owner"):
                            continue
                    uid = str(u.get("id") or "")
                    uemail = (u.get("email") or "").strip().lower()
                    if uid and uid in seen_user_ids:
                        continue
                    if uemail and uemail in seen_user_emails:
                        continue
                    if uid:
                        seen_user_ids.add(uid)
                    if uemail:
                        seen_user_emails.add(uemail)
                    unique_users.append(u)
                return {"success": True, "data": unique_users, "total": sp_res.get("count", len(unique_users))}
        except Exception as sp_err:
            logger.warning(f"[list_users] SP fallback triggered: {sp_err}")

        sb = get_supabase()
        
        # We start by querying the profiles table and joining the institutes table to fetch institute name and subscription status.
        query = sb.table("profiles").select("*, institutes:institutes!profiles_institute_id_fkey(name, subscription_status)")
        if effective_institute_id:
            query = query.eq("institute_id", effective_institute_id)
        if not is_cross_institution_caller(user):
            query = query.neq("role", "super_admin")
                
        if eff_role:
            query = query.eq("role", eff_role)
            
        if eff_search:
            query = query.or_(f"full_name.ilike.%{eff_search}%,email.ilike.%{eff_search}%,user_id.ilike.%{eff_search}%")
            
        fallback_sort_map = {
            "user": "full_name", "full_name": "full_name", "name": "full_name",
            "email": "email", "role": "role", "department": "department",
            "status": "status", "last_login": "last_login_at", "last_login_at": "last_login_at",
            "created_at": "created_at", "user_id": "user_id",
        }
        fb_col = fallback_sort_map.get((sort_by or "created_at").lower(), "created_at")
        res = await query.order(fb_col, ascending=(eff_sort_dir == "ASC")).aexecute()
        users = res.data or []
        
        # Batch resolve reporting manager info
        manager_ids = list({u.get("manager_id") for u in users if u.get("manager_id")})
        manager_map = {}
        if manager_ids:
            try:
                mgr_res = await sb.table("profiles").select("id, full_name, email, role, avatar_url, department").in_("id", manager_ids).aexecute()
                for m in (mgr_res.data or []):
                    manager_map[m["id"]] = m
            except Exception as e:
                logger.warning(f"Failed to batch resolve manager profiles: {e}")

        # Format the joined institute & manager data
        formatted_users = []
        for u in users:
            institute_obj = u.pop("institutes", None)
            if institute_obj:
                u["institute_name"] = institute_obj.get("name")
                u["institute_status"] = institute_obj.get("subscription_status")
            else:
                u["institute_name"] = "System-wide" if u["role"] == "super_admin" else "Unknown"
                u["institute_status"] = None

            # Attach Manager Info
            mgr_id = u.get("manager_id")
            mgr = manager_map.get(mgr_id)
            if mgr:
                u["manager_name"] = mgr.get("full_name")
                u["manager_email"] = mgr.get("email")
                u["manager_role"] = mgr.get("role")
                u["manager_avatar_url"] = mgr.get("avatar_url")
                u["manager_department"] = mgr.get("department")
            else:
                u["manager_name"] = None
                u["manager_email"] = None
                u["manager_role"] = None
                u["manager_avatar_url"] = None
                u["manager_department"] = None
                
            # Resolve dynamic status
            lockout_until_str = u.get("lockout_until")
            is_locked = False
            if lockout_until_str:
                try:
                    from datetime import datetime, timezone
                    lockout_until = datetime.fromisoformat(lockout_until_str.replace("Z", "+00:00"))
                    if lockout_until > datetime.now(timezone.utc):
                        is_locked = True
                except Exception:
                    pass
            
            db_status = u.get("status") or "Active"
            if is_locked or db_status == "Locked":
                u["status"] = "Locked"
            else:
                u["status"] = db_status
                
            # Filter by status in python
            if status and status != "All" and status.lower() != "all":
                if u["status"].lower() != status.lower():
                    continue
                    
            # Filter by department in python
            if department and department != "All" and department.lower() != "all":
                if (u.get("department") or "").lower() != department.lower():
                    continue
                    
            formatted_users.append(u)
            
        # Deduplicate users by ID and email (case-insensitive) to prevent duplicate display
        seen_user_ids = set()
        seen_user_emails = set()
        unique_users = []
        for u in formatted_users:
            uid = str(u.get("id") or "")
            uemail = (u.get("email") or "").strip().lower()
            if uid and uid in seen_user_ids:
                continue
            if uemail and uemail in seen_user_emails:
                continue
            if uid:
                seen_user_ids.add(uid)
            if uemail:
                seen_user_emails.add(uemail)
            unique_users.append(u)

        return {"success": True, "data": unique_users}
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to fetch users: {str(e)}")


@router.put("/users/{user_id}",
    summary="Update User Profile",
    description="Update user profile fields and optionally their authentication credentials."
)
async def update_user(
    user_id: str,
    request: UpdateUserRequest,
    user=Depends(get_current_user)
):
    try:
        from datetime import datetime, timedelta
        sb = get_supabase()
        
        # Check if profile exists (by id or user_id)
        profile_res = await sb.table("profiles").select("*").or_(f"id.eq.{user_id},user_id.eq.{user_id}").maybe_single().aexecute()
        if not profile_res.data:
            raise HTTPException(status_code=404, detail="User profile not found")
            
        current_profile = profile_res.data
        real_profile_id = current_profile["id"]
        current_email = current_profile.get("email")
        
        # Permission check
        from app.services.rbac_service import has_permission
        caller_id = str(user.get("id") or "")
        is_cross_inst = is_cross_institution_caller(user)
        is_admin_caller = bool(user.get("is_system_root")) or has_permission(user, "users.screen.main.update")
        if not is_admin_caller and str(real_profile_id) != caller_id:
            raise HTTPException(status_code=403, detail="Access denied: Missing permission to update other users")
        if not is_cross_inst:
            if str(current_profile.get("institute_id") or "") != str(user.get("effective_institute_id") or user.get("institute_id") or ""):
                raise HTTPException(status_code=403, detail="Access denied: Cannot update user from another institute")
            if not is_admin_caller:
                if request.role is not None or request.institute_id is not None or request.status is not None or request.manager_id is not None:
                    raise HTTPException(status_code=403, detail="Access denied: Cannot modify privileged account fields")
            if request.role is not None and request.role.lower() == "super_admin" and not user.get("is_system_root"):
                raise HTTPException(status_code=403, detail="Access denied: Only root admins can assign super_admin role")
            if request.institute_id is not None and str(request.institute_id) != str(user.get("effective_institute_id") or user.get("institute_id")):
                raise HTTPException(status_code=403, detail="Access denied: Cannot move user to another institute")
                
        # Prepare profile updates
        update_data = {}
        if request.full_name is not None:
            update_data["full_name"] = request.full_name
        if request.class_name is not None:
            update_data["class"] = request.class_name
        if request.department is not None:
            update_data["department"] = request.department
        if request.manager_id is not None:
            update_data["manager_id"] = None if (request.manager_id == "" or request.manager_id.lower() == "none") else request.manager_id
        if request.status is not None:
            update_data["status"] = request.status
            if request.status == "Locked":
                future_lockout = datetime.utcnow() + timedelta(days=365*100)
                update_data["lockout_until"] = future_lockout.isoformat()
            else:
                update_data["lockout_until"] = None
                update_data["failed_login_attempts"] = 0
            
        new_role = request.role or current_profile.get("role")
        new_institute_id = request.institute_id or current_profile.get("institute_id")
        
        role_changed = False
        if request.role is not None and request.role != current_profile.get("role"):
            update_data["role"] = request.role
            role_changed = True
            
        if request.institute_id is not None:
            update_data["institute_id"] = request.institute_id if new_role.lower() != "super_admin" else None
            new_institute_id = update_data["institute_id"]
            
        # Check institute suspension status if role is not superadmin
        if new_role.lower() != "super_admin":
            if not new_institute_id:
                raise HTTPException(status_code=400, detail="Institute ID is required for non-superadmin roles")
            institute_res = await sb.table("institutes").select("subscription_status").eq("id", new_institute_id).maybe_single().aexecute()
            if not institute_res.data:
                raise HTTPException(status_code=400, detail="The specified institute/institute does not exist")
            if institute_res.data.get("subscription_status") == "suspended":
                raise HTTPException(status_code=400, detail="Cannot update user: The institute/institute is suspended")
                
        # Check if email is changing
        email_changed = False
        if request.email and request.email.lower() != (current_email or "").lower():
            existing = await sb.table("profiles").select("id").eq("email", request.email).neq("id", real_profile_id).maybe_single().aexecute()
            if existing.data:
                raise HTTPException(status_code=400, detail="Email already exists in another profile")
            update_data["email"] = request.email
            email_changed = True
            
        # Update Supabase Auth if role, email or password changes
        if role_changed or email_changed or request.password:
            try:
                client = await sb.get_async_client()
                admin_url = f"{settings.SUPABASE_URL}/auth/v1/admin/users/{real_profile_id}"
                headers = {
                    "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
                    "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
                    "Content-Type": "application/json"
                }
                json_payload = {}
                if email_changed:
                    json_payload["email"] = request.email
                if request.password:
                    json_payload["password"] = request.password
                if role_changed:
                    json_payload["app_metadata"] = {
                        "role": request.role
                    }
                    
                auth_res = await client.put(admin_url, headers=headers, json=json_payload, timeout=10.0)
                
                if auth_res.status_code == 404:
                    # User profile exists in DB but GoTrue auth user record is missing (e.g. seeded user).
                    # Create the missing auth user record in GoTrue so password/credentials update succeeds.
                    target_email = request.email if email_changed else current_email
                    target_role = request.role if role_changed else current_profile.get("role", "student")
                    create_url = f"{settings.SUPABASE_URL}/auth/v1/admin/users"
                    create_payload = {
                        "id": real_profile_id,
                        "email": target_email,
                        "password": request.password or secrets.token_urlsafe(24),
                        "email_confirm": True,
                        "app_metadata": {
                            "role": target_role
                        },
                        "user_metadata": {
                            "full_name": request.full_name or current_profile.get("full_name")
                        }
                    }
                    create_res = await client.post(create_url, headers=headers, json=create_payload, timeout=10.0)
                    if create_res.status_code not in [200, 201]:
                        # If creating with explicit ID failed (e.g. email exists under different auth ID), search by email
                        search_res = await client.get(create_url, headers=headers, timeout=10.0)
                        auth_user_id = None
                        if search_res.status_code == 200:
                            user_list = search_res.json().get("users", [])
                            for u in user_list:
                                if (u.get("email") or "").lower() == (target_email or "").lower():
                                    auth_user_id = u.get("id")
                                    break
                        if auth_user_id:
                            alt_url = f"{settings.SUPABASE_URL}/auth/v1/admin/users/{auth_user_id}"
                            alt_res = await client.put(alt_url, headers=headers, json=json_payload, timeout=10.0)
                            if alt_res.status_code != 200:
                                err_detail = alt_res.text
                                raise Exception(f"Auth update failed for auth user {auth_user_id}: {err_detail}")
                        else:
                            try:
                                err_detail = create_res.json().get("message", create_res.text)
                            except Exception:
                                err_detail = create_res.text
                            raise Exception(f"Auth user creation failed: {err_detail}")
                elif auth_res.status_code != 200:
                    try:
                        err_detail = auth_res.json().get("message", auth_res.text)
                    except Exception:
                        err_detail = auth_res.text
                    raise Exception(f"Auth update failed with status {auth_res.status_code}: {err_detail}")
            except Exception as e:
                raise HTTPException(status_code=500, detail=f"Failed to update authentication details: {str(e)}")
                
        # Save profile update in database
        if update_data:
            update_data["updated_at"] = datetime.now(timezone.utc).isoformat()
            await sb.table("profiles").update(update_data).eq("id", real_profile_id).aexecute()
            
        return {"success": True, "message": "User updated successfully"}
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to update user: {str(e)}")


@router.get("/users/managers",
    summary="List Eligible Reporting Managers",
    description="Retrieve all eligible managers based on role hierarchy, role rank levels, and direct report counts."
)
async def list_eligible_managers(
    q: Optional[str] = None,
    department: Optional[str] = None,
    institute_id: Optional[str] = None,
    target_user_ids: Optional[str] = None,
    target_role: Optional[str] = None,
    user=Depends(get_current_user)
):
    try:
        sb = get_supabase()
        caller_role = user.get("role", "").lower()
        effective_institute_id = user.get("institute_id") if caller_role != "super_admin" else institute_id

        # 1. Fetch active roles from app_roles for dynamic hierarchy metadata
        roles_res = await sb.table("app_roles").select("id, name, display_name, level, parent_role_id, role_type, is_custom, status").or_("status.eq.Active,status.is.null").aexecute()
        all_app_roles = [r for r in (roles_res.data or []) if (r.get("status") or "Active").lower() == "active"]
        role_map = {}
        for r in all_app_roles:
            rname = (r.get("name") or "").lower()
            role_map[rname] = {
                "id": r.get("id"),
                "name": rname,
                "display_name": r.get("display_name") or rname.replace("_", " ").title(),
                "level": r.get("level") or 3,
                "parent_role_id": r.get("parent_role_id"),
                "role_type": r.get("role_type") or "SYSTEM"
            }

        # 2. Determine target user(s) and their role level
        target_ids_list = [uid.strip() for uid in target_user_ids.split(",") if uid.strip()] if target_user_ids else []
        target_profiles = []
        target_role_level = 99
        target_role_display = "User"

        if target_ids_list:
            t_res = await sb.table("profiles").select("id, full_name, role, institute_id, manager_id").in_("id", target_ids_list).aexecute()
            target_profiles = t_res.data or []
            if target_profiles:
                levels = [role_map.get((p.get("role") or "").lower(), {}).get("level", 3) for p in target_profiles]
                target_role_level = min(levels)
                primary_role = (target_profiles[0].get("role") or "").lower()
                target_role_display = role_map.get(primary_role, {}).get("display_name", primary_role.title())
        elif target_role:
            rname = target_role.lower()
            target_role_level = role_map.get(rname, {}).get("level", 3)
            target_role_display = role_map.get(rname, {}).get("display_name", rname.title())

        # 3. Determine eligible manager roles dynamically based on Role Hierarchy:
        # A candidate manager's role level MUST be <= target_role_level (i.e. numerically lower or equal level = higher/equal authority)
        eligible_roles = []
        for rname, rinfo in role_map.items():
            if rinfo.get("level", 3) <= target_role_level:
                eligible_roles.append(rname)

        if not eligible_roles:
            eligible_roles = ["super_admin", "owner"] if target_role_level <= 1 else ["super_admin", "admin", "director", "principal"]

        # 5. Query active candidate profiles
        query = sb.table("profiles").select("id, user_id, full_name, email, role, department, designation, avatar_url, institute_id, manager_id")
        
        if effective_institute_id and str(effective_institute_id).strip():
            query = query.eq("institute_id", effective_institute_id)
            
        if department and department != "All":
            query = query.eq("department", department)
            
        if q and q.strip():
            search_str = q.strip()
            query = query.or_(f"full_name.ilike.%{search_str}%,email.ilike.%{search_str}%,user_id.ilike.%{search_str}%")
            
        res = await query.order("full_name", ascending=True).aexecute()
        raw_profiles = res.data or []

        # 6. Filter candidates:
        # - Exclude target users themselves (cannot manage self)
        # - Exclude subordinate descendants (prevent circular loops)
        # - Must belong to eligible_roles
        target_ids_set = set(target_ids_list)
        
        subordinate_ids = set()
        if target_ids_set:
            all_profiles_res = await sb.table("profiles").select("id, manager_id").aexecute()
            all_p = all_profiles_res.data or []
            curr_parents = set(target_ids_set)
            while curr_parents:
                next_gen = {p["id"] for p in all_p if p.get("manager_id") in curr_parents and p["id"] not in subordinate_ids}
                if not next_gen:
                    break
                subordinate_ids.update(next_gen)
                curr_parents = next_gen

        # 7. Count direct reports in safe chunks so the PostgREST URL stays bounded
        direct_counts = {}
        if raw_profiles:
            mgr_ids = [m["id"] for m in raw_profiles if m.get("id")]
            for i in range(0, len(mgr_ids), 40):
                chunk = mgr_ids[i:i + 40]
                count_res = await sb.table("profiles").select("manager_id").in_("manager_id", chunk).aexecute()
                for r in (count_res.data or []):
                    m_id = r.get("manager_id")
                    if m_id:
                        direct_counts[m_id] = direct_counts.get(m_id, 0) + 1

        managers_list = []
        eligible_roles_present = set()

        for p in raw_profiles:
            pid = str(p.get("id") or "")
            prole = (p.get("role") or "").lower()

            if pid in target_ids_set or pid in subordinate_ids:
                continue

            if prole not in eligible_roles:
                continue

            rmeta = role_map.get(prole, {})
            p["role_display_name"] = rmeta.get("display_name", prole.replace("_", " ").title())
            p["role_level"] = rmeta.get("level", 3)
            p["direct_reports_count"] = direct_counts.get(pid, 0)
            managers_list.append(p)
            eligible_roles_present.add(p["role_display_name"])

        # Sort: Highest authority (Level 1 -> 2 -> 3) first, then most direct reports, then name
        managers_list.sort(key=lambda x: (x.get("role_level", 99), -x.get("direct_reports_count", 0), x.get("full_name", "")))

        return {
            "success": True,
            "data": managers_list,
            "count": len(managers_list),
            "target_role_level": target_role_level,
            "target_role_display": target_role_display,
            "eligible_role_display_names": sorted(list(eligible_roles_present))
        }
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to fetch managers: {str(e)}")


@router.post("/users/assign-manager",
    summary="Assign or Clear Reporting Manager for Users",
    description="Assign a manager to one or multiple users, or clear their manager if manager_id is null."
)
async def assign_manager(
    payload: AssignManagerRequest,
    user=Depends(get_current_user)
):
    try:
        from datetime import datetime
        sb = get_supabase()
        caller_role = user.get("role", "").lower()
        caller_institute_id = user.get("institute_id")

        if not payload.user_ids:
            raise HTTPException(status_code=400, detail="At least one user ID must be provided")

        user_ids = list(set(payload.user_ids))

        # Check self-assignment / circular validation
        manager_data = None
        if payload.manager_id and payload.manager_id.strip() and payload.manager_id.lower() != "none":
            if payload.manager_id in user_ids:
                raise HTTPException(status_code=400, detail="A user cannot be assigned as their own reporting manager.")
                
            # Verify manager exists
            mgr_res = await sb.table("profiles").select("id, full_name, institute_id, role, department").eq("id", payload.manager_id).maybe_single().aexecute()
            if not mgr_res.data:
                raise HTTPException(status_code=404, detail="Selected manager profile not found")
            manager_data = mgr_res.data

            if caller_role != "super_admin" and manager_data.get("institute_id") != caller_institute_id:
                raise HTTPException(status_code=403, detail="Manager belongs to a different institution")
            update_val = payload.manager_id
        else:
            update_val = None

        # Fetch users to verify permissions
        target_res = await sb.table("profiles").select("id, full_name, institute_id, role").in_("id", user_ids).aexecute()
        targets = target_res.data or []
        if not targets:
            raise HTTPException(status_code=404, detail="No matching user profiles found")

        # Role Hierarchy Validation
        if manager_data and targets:
            roles_res = await sb.table("app_roles").select("name, level, display_name").aexecute()
            role_level_map = { (r.get("name") or "").lower(): r.get("level") or 3 for r in (roles_res.data or []) }
            
            mgr_role = (manager_data.get("role") or "").lower()
            mgr_level = role_level_map.get(mgr_role, 3)
            
            for t in targets:
                t_role = (t.get("role") or "").lower()
                t_level = role_level_map.get(t_role, 3)
                if mgr_level > t_level:
                    raise HTTPException(
                        status_code=400,
                        detail=f"Role Hierarchy Violation: Manager {manager_data.get('full_name')} (Level {mgr_level}) cannot be assigned to {t.get('full_name')} (Level {t_level}). Manager must have higher or equal rank in the role hierarchy."
                    )

        # Verify that all selected users belong to the exact same institute
        target_institutes = set(t.get("institute_id") for t in targets if t.get("institute_id"))
        if len(target_institutes) > 1:
            raise HTTPException(
                status_code=400,
                detail="Cannot assign manager to users from multiple institutes. All selected users must belong to the same institute."
            )

        # If manager is specified, verify manager belongs to the same institute as target users
        if manager_data and target_institutes:
            target_institute_id = list(target_institutes)[0]
            mgr_institute_id = manager_data.get("institute_id")
            if mgr_institute_id and mgr_institute_id != target_institute_id:
                raise HTTPException(
                    status_code=400,
                    detail="The selected reporting manager belongs to a different institute than the selected user(s)."
                )

        if caller_role != "super_admin":
            for t in targets:
                if t.get("institute_id") != caller_institute_id:
                    raise HTTPException(status_code=403, detail=f"Access denied: User {t.get('full_name')} belongs to another institute")

        valid_ids = [t["id"] for t in targets]

        # Update manager_id for all target users
        await sb.table("profiles").update({
            "manager_id": update_val,
            "updated_at": datetime.now(timezone.utc).isoformat()
        }).in_("id", valid_ids).aexecute()

        msg = f"Assigned {manager_data['full_name']} as reporting manager for {len(valid_ids)} user(s)" if manager_data else f"Cleared reporting manager for {len(valid_ids)} user(s)"

        return {
            "success": True,
            "message": msg,
            "updated_count": len(valid_ids),
            "manager": manager_data
        }
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to assign manager: {str(e)}")


# ──────────────────────────────────────────────────────────────
# INSTITUTE CONTEXT, TEMPLATE, EXPORT & BULK IMPORT ENDPOINTS
# ──────────────────────────────────────────────────────────────

USER_TEMPLATE_HEADERS = [
    "Full Name",
    "Email",
    "Phone",
    "Password",
    "Role",
    "Class",
    "Department",
    "Designation",
    "Roll Number",
    "Employee ID",
    "Admission Number",
    "Gender",
    "Date of Birth",
    "Address",
    "Status",
]


async def _exec_proc(sql: str, params: tuple = ()):
    """Execute stored procedure asynchronously using the shared db_pool."""
    from app.services.db_pool import exec_one as _pooled_exec_one
    row = await _pooled_exec_one(sql, params)
    if not row:
        return None
    return next(iter(row.values()))


@router.get("/my-institute", summary="Get currently logged-in user's institute details")
async def get_my_institute(user=Depends(get_current_user)):
    """Return the institute details associated with the currently logged-in user (or active X-Institute-Id)."""
    try:
        institute_id = None
        try:
            institute_id = resolve_institute_id(user, fallback_default=None)
        except HTTPException:
            institute_id = user.get("institute_id")
        if not institute_id:
            return {"success": True, "data": None}
        ctx = await _exec_proc("SELECT public.fn_bulk_get_institute_context(%s::UUID) AS result;", (institute_id,))
        return {"success": True, "data": (ctx or {}).get("data")}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to load institute: {str(e)}")


@router.get("/my-permissions", summary="Get dynamic RBAC effective permissions, screens, tabs, features & scopes")
async def get_my_permissions(
    institute_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    """Return complete resolved effective permissions for the authenticated user (used by Admin/Academic/Driver apps)."""
    from app.services.rbac_service import get_effective_permissions

    target_institute = user.get("effective_institute_id") or user.get("institute_id")
    if institute_id and is_cross_institution_caller(user):
        target_institute = institute_id
    eff = await get_effective_permissions(
        user_id=user.get("id"),
        institute_id=target_institute,
        role_name=user.get("role"),
        role_id=user.get("role_id"),
    )
    return {"success": True, "data": eff}


@router.get("/users/template", summary="Download User Bulk Upload Template (CSV / XLSX)")
async def download_users_template(
    format: str = Query("xlsx", pattern="^(csv|xlsx)$"),
    user=Depends(require_bulk_admin),
):
    """Download editable CSV or Excel template for bulk user onboarding."""
    sample_rows = [
        ["Aarav Mehta", "aarav.mehta@institute.edu", "9876543210", "Welcome@123", "student", "10A", "Science", "Student", "101", "", "ADM-2026-101", "Male", "2010-05-14", "Sector 62, Noida", "Active"],
        ["Priya Nair", "priya.nair@institute.edu", "9876501234", "Welcome@123", "teacher", "", "Teaching", "Senior Lecturer", "", "EMP-2026-011", "", "Female", "1989-11-22", "Indirapuram, Ghaziabad", "Active"],
        ["Rohan Kulkarni", "rohan.k@institute.edu", "9811122233", "Welcome@123", "finance", "", "Finance & Accounts", "Accounts Officer", "", "EMP-2026-012", "", "Male", "1992-03-08", "South Extension, Delhi", "Active"],
    ]
    if format.lower() == "csv":
        content = build_csv_bytes(USER_TEMPLATE_HEADERS, sample_rows)
        return StreamingResponse(
            iter([content]),
            media_type="text/csv; charset=utf-8",
            headers={"Content-Disposition": "attachment; filename=user_bulk_upload_template.csv"},
        )

    instructions = [
        ["Field", "Required", "Accepted Values / Notes"],
        ["Full Name", "Yes", "Full name of the student, teacher, or staff member"],
        ["Email", "Yes", "Unique valid email address (used for login)"],
        ["Phone", "No", "10-15 digit phone number"],
        ["Password", "Yes", "Minimum 8 characters"],
        ["Role", "No (defaults to selected role)", "student, teacher, parent, admin, principal, director, finance, hr, library, transport, hostel, security, support, driver, exam_ctrl"],
        ["Class", "No", "For students, e.g., 10A, Grade 9, B.Tech CSE"],
        ["Department", "No", "e.g., Science, Teaching, Finance, Human Resources"],
        ["Designation", "No", "e.g., Senior Teacher, Accountant, Warden"],
        ["Roll Number", "No", "Numeric roll number (students)"],
        ["Employee ID", "No", "Unique employee code (staff)"],
        ["Admission Number", "No", "Admission reference (students)"],
        ["Gender", "No", "Male, Female, or Other"],
        ["Date of Birth", "No", "YYYY-MM-DD (e.g., 2008-04-15)"],
        ["Address", "No", "Residential address"],
        ["Status", "No (defaults to Active)", "Active, Inactive, or Locked"],
        ["Institute Tagging", "Automatic", "All uploaded users are automatically tagged to your logged-in Institute."],
    ]
    content = build_xlsx_bytes([
        {"name": "Users_Template", "headers": USER_TEMPLATE_HEADERS, "rows": sample_rows},
        {"name": "Instructions", "headers": instructions[0], "rows": instructions[1:]},
    ])
    return StreamingResponse(
        iter([content]),
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": "attachment; filename=user_bulk_upload_template.xlsx"},
    )


@router.get("/users/export", summary="Bulk Download Users (CSV / XLSX)")
async def export_users(
    format: str = Query("csv", pattern="^(csv|xlsx)$"),
    q: Optional[str] = None,
    role: Optional[str] = None,
    institute_id: Optional[str] = None,
    status_filter: Optional[str] = Query(None, alias="status"),
    department: Optional[str] = None,
    ids: Optional[str] = None,
    user=Depends(require_bulk_admin),
):
    """Export filtered or selected users as CSV or XLSX via stored procedure, strictly scoped by institute."""
    try:
        caller_role = str(user.get("role") or "").lower()
        caller_institute_id = resolve_institute_id(user) if caller_role != "super_admin" else None
        filter_sid = institute_id.strip() if (caller_role == "super_admin" and institute_id and institute_id.strip() and institute_id.lower() != "all") else None
        id_list = [x.strip() for x in ids.split(",") if x.strip()] if ids else None

        users = await _exec_proc(
            "SELECT public.fn_bulk_export_users(%s, %s::UUID, %s::UUID, %s, %s, %s, %s, %s::TEXT[]) AS result;",
            (caller_role, caller_institute_id, filter_sid, role, q, status_filter, department, id_list),
        ) or []

        headers = [
            "User ID", "Full Name", "Email", "Phone", "Role", "Institute",
            "Class", "Department", "Designation", "Roll Number", "Employee ID",
            "Admission Number", "Gender", "Status", "Created At"
        ]
        export_rows = [
            [
                u.get("user_id") or "",
                u.get("full_name") or "",
                u.get("email") or "",
                u.get("phone") or "",
                u.get("role") or "",
                u.get("institute_name") or "",
                u.get("class_name") or "",
                u.get("department") or "",
                u.get("designation") or "",
                u.get("roll_number") if u.get("roll_number") is not None else "",
                u.get("employee_id") or "",
                u.get("admission_number") or "",
                u.get("gender") or "",
                u.get("status") or "Active",
                u.get("created_at") or "",
            ]
            for u in users
        ]

        stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
        if format.lower() == "xlsx":
            content = build_xlsx_bytes([{"name": "Users", "headers": headers, "rows": export_rows}])
            return StreamingResponse(
                iter([content]),
                media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                headers={"Content-Disposition": f"attachment; filename=users_export_{stamp}.xlsx"},
            )
        content = build_csv_bytes(headers, export_rows)
        return StreamingResponse(
            iter([content]),
            media_type="text/csv; charset=utf-8",
            headers={"Content-Disposition": f"attachment; filename=users_export_{stamp}.csv"},
        )
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to export users: {str(e)}")


class BulkImportUser(BaseModel):
    full_name: str = ""
    email: str = ""
    phone: Optional[str] = None
    password: str = ""
    role: Optional[str] = None
    class_name: Optional[str] = None
    department: Optional[str] = None
    designation: Optional[str] = None
    roll_number: Optional[Union[int, str]] = None
    employee_id: Optional[str] = None
    admission_number: Optional[str] = None
    gender: Optional[str] = None
    date_of_birth: Optional[str] = None
    address: Optional[str] = None
    status: Optional[str] = "Active"


class BulkImportRequest(BaseModel):
    institute_id: Optional[str] = None
    role: str = "student"
    mode: str = "COMMIT"  # PREVIEW or COMMIT
    users: List[BulkImportUser]


def _normalize_gender(val: Optional[str]) -> Optional[str]:
    if not val or not str(val).strip():
        return None
    s = str(val).strip().lower()
    if s in ("m", "male"):
        return "Male"
    if s in ("f", "female"):
        return "Female"
    if s in ("o", "other"):
        return "Other"
    return "__INVALID__"


def _normalize_user_status(val: Optional[str]) -> str:
    if not val or not str(val).strip():
        return "Active"
    s = str(val).strip().lower()
    if s == "active":
        return "Active"
    if s == "inactive":
        return "Inactive"
    if s == "locked":
        return "Locked"
    return "__INVALID__"


async def _execute_bulk_import_users_logic(
    users_payload: List[Dict[str, Any]],
    default_role: str,
    requested_institute_id: Optional[str],
    mode: str,
    caller_user: dict,
    request_host: Optional[str] = None,
) -> Dict[str, Any]:
    from app.services.rbac_service import has_permission
    if not (caller_user.get("is_system_root") or has_permission(caller_user, "users.feature.bulk_import")):
        raise HTTPException(status_code=403, detail="Access denied: Missing bulk import permission")

    # Tag to logged-in user's institute by default; non-super_admin cannot cross-tag
    target_institute_id = resolve_institute_id(caller_user, explicit_institute_id=requested_institute_id or None)
    sb = get_supabase()

    institute_ctx = await _exec_proc("SELECT public.fn_bulk_get_institute_context(%s::UUID) AS result;", (target_institute_id,)) or {}
    if not institute_ctx.get("exists") or not institute_ctx.get("data"):
        raise HTTPException(status_code=400, detail="The target institute/institute does not exist")
    institute_name = institute_ctx["data"].get("name") or ""
    if institute_ctx.get("suspended"):
        raise HTTPException(status_code=400, detail="Cannot import users: The selected institute/institute is suspended")

    if not users_payload:
        raise HTTPException(status_code=400, detail="No user rows provided for import")

    lookups = await _exec_proc("SELECT public.fn_bulk_get_user_import_lookups() AS result;") or {}
    valid_roles_set = set(lookups.get("valid_roles") or []) or {
        "super_admin", "admin", "teacher", "student", "parent", "director", "principal",
        "finance", "hr", "transport", "library", "security", "sports", "support",
        "driver", "hostel", "exam_ctrl",
    }
    existing_emails = set(lookups.get("existing_emails") or [])

    seen_batch_emails = set()
    caller_role = str(caller_user.get("role") or "").strip().lower()
    valid_rows: List[Dict[str, Any]] = []
    errors: List[Dict[str, Any]] = []
    is_preview = str(mode or "COMMIT").upper() == "PREVIEW"

    for idx, raw_u in enumerate(users_payload, start=1):
        row_num = safe_int(raw_u.get("_row_number"), idx) or idx
        full_name = get_field(raw_u, "full_name", "name", "student_name", "staff_name")
        email = get_field(raw_u, "email", "email_address").lower()
        phone = get_field(raw_u, "phone", "mobile", "contact") or None
        password = get_field(raw_u, "password", "pass")
        row_role = (get_field(raw_u, "role") or default_role or "student").strip().lower().replace(" ", "_")
        class_name = get_field(raw_u, "class_name", "class", "grade") or None
        department = get_field(raw_u, "department", "dept") or None
        designation = get_field(raw_u, "designation", "title") or None
        roll_raw = get_field(raw_u, "roll_number", "roll_no")
        roll_num = safe_int(roll_raw) if roll_raw else None
        employee_id = get_field(raw_u, "employee_id", "emp_id") or None
        admission_number = get_field(raw_u, "admission_number", "adm_no") or None
        gender_raw = get_field(raw_u, "gender")
        gender = _normalize_gender(gender_raw) if gender_raw else None
        dob_raw = get_field(raw_u, "date_of_birth", "dob")
        dob = safe_date_str(dob_raw) if dob_raw else None
        address = get_field(raw_u, "address") or None
        status_norm = _normalize_user_status(get_field(raw_u, "status") or "Active")

        row_errs = []
        if not full_name:
            row_errs.append("Full Name is required")
        if not email or not re.match(r"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$", email):
            row_errs.append("Invalid email address format")
        if not password or len(password) < 8:
            row_errs.append("Password must be at least 8 characters long")
        if valid_roles_set and row_role not in valid_roles_set:
            row_errs.append(f"Unknown role '{row_role}'")
        if row_role == "super_admin" and caller_role != "super_admin":
            row_errs.append("Only Super Admin can import super_admin accounts")
        if roll_raw and roll_num is None:
            row_errs.append(f"Invalid Roll Number '{roll_raw}' (must be numeric)")
        if gender == "__INVALID__":
            row_errs.append(f"Invalid Gender '{gender_raw}' (use Male, Female, or Other)")
        if dob_raw and dob is None:
            row_errs.append(f"Invalid Date of Birth '{dob_raw}' (use YYYY-MM-DD)")
        if status_norm == "__INVALID__":
            row_errs.append(f"Invalid Status (use Active, Inactive, or Locked)")
        if email and email in seen_batch_emails:
            row_errs.append("Duplicate email inside uploaded file")
        if email and email in existing_emails:
            row_errs.append("Email already exists in system")

        if row_errs:
            errors.append({"row": row_num, "email": email or "(blank)", "identifier": email or full_name or f"Row {row_num}", "error": "; ".join(row_errs)})
            continue

        seen_batch_emails.add(email)
        valid_rows.append({
            "row": row_num,
            "full_name": full_name,
            "email": email,
            "phone": phone,
            "password": password,
            "role": row_role,
            "class_name": class_name,
            "department": department,
            "designation": designation,
            "roll_number": roll_num,
            "employee_id": employee_id,
            "admission_number": admission_number,
            "gender": gender,
            "date_of_birth": dob,
            "address": address,
            "status": status_norm,
            "institute_id": target_institute_id,
            "institute_name": institute_name,
        })

    if is_preview:
        return {
            "success": True,
            "mode": "PREVIEW",
            "institute_id": target_institute_id,
            "institute_name": institute_name,
            "imported": len(valid_rows),
            "failed": len(errors),
            "summary": {
                "total_rows": len(users_payload),
                "valid_count": len(valid_rows),
                "imported_count": 0,
                "failed_count": len(errors),
            },
            "preview": [{k: v for k, v in r.items() if k != "password"} for r in valid_rows[:100]],
            "errors": errors,
        }

    success_count = 0
    for u in valid_rows:
        created_auth_id = None
        try:
            auth_response = await sb.auth().admin_create_user({
                "email": u["email"],
                "password": u["password"],
                "email_confirm": True,
                "app_metadata": {"role": u["role"], "institute_id": target_institute_id},
            })
            created_auth_id = auth_response.user.id

            role_lower = u["role"].lower()
            if "student" in role_lower:
                prefix = "STU"
            elif "teacher" in role_lower:
                prefix = "TEA"
            elif "super" in role_lower:
                prefix = "SUP"
            elif "admin" in role_lower:
                prefix = "ADM"
            elif role_lower in ("principal", "director"):
                prefix = "MGT"
            else:
                prefix = (role_lower[:3] or "USR").upper()
            generated_user_id = f"{prefix}-{uuid.uuid4().hex[:6].upper()}"

            await _exec_proc(
                """
                SELECT public.fn_bulk_create_user_profile(
                    %s::UUID, %s::UUID, %s, %s, %s, %s, %s, %s, %s,
                    %s::INTEGER, %s, %s, %s, %s::DATE, %s, %s, %s
                ) AS result;
                """,
                (
                    created_auth_id, target_institute_id, generated_user_id, u["full_name"], u["email"], u["role"],
                    u["class_name"], u["department"], u["designation"], u["roll_number"],
                    u["employee_id"], u["admission_number"], u["gender"], u["date_of_birth"],
                    u["address"], u["phone"], u["status"],
                ),
            )
            success_count += 1
            try:
                from app.services.email_service import dispatch_dynamic_welcome_email
                await dispatch_dynamic_welcome_email(
                    scope="institute",
                    user_id=str(created_auth_id),
                    email=u["email"],
                    full_name=u["full_name"],
                    role_label=u["role"],
                    user_code=generated_user_id,
                    institute_id=target_institute_id,
                    request_host=request_host,
                )
            except Exception:
                pass
        except Exception as e:
            # Rollback GoTrue user if profile insertion failed
            if created_auth_id:
                try:
                    admin_url = f"{settings.SUPABASE_URL}/auth/v1/admin/users/{created_auth_id}"
                    headers = {
                        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
                        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
                    }
                    async with httpx.AsyncClient() as client:
                        await client.delete(admin_url, headers=headers, timeout=5.0)
                except Exception:
                    pass
            errors.append({"row": u["row"], "email": u["email"], "identifier": u["email"], "error": str(e)})

    return {
        "success": True,
        "mode": "COMMIT",
        "institute_id": target_institute_id,
        "institute_name": institute_name,
        "imported": success_count,
        "failed": len(errors),
        "summary": {
            "total_rows": len(users_payload),
            "valid_count": len(valid_rows),
            "imported_count": success_count,
            "failed_count": len(errors),
        },
        "errors": errors,
    }


@router.post("/bulk-import/upload", summary="Bulk Import Users from CSV or Excel (.xlsx) file")
async def bulk_import_users_file(
    request: Request,
    file: UploadFile = File(...),
    mode: str = Form("PREVIEW"),
    role: str = Form("student"),
    institute_id: Optional[str] = Form(None),
    user=Depends(require_bulk_admin),
):
    """Upload a .csv or .xlsx file to validate (PREVIEW) or import (COMMIT) users tagged to logged-in institute."""
    try:
        raw_bytes = await file.read()
        _, parsed_rows = parse_tabular_bytes(raw_bytes, file.filename or "users.csv")
        return await _execute_bulk_import_users_logic(
            users_payload=parsed_rows,
            default_role=role,
            requested_institute_id=institute_id,
            mode=mode,
            caller_user=user,
            request_host=request.headers.get("host"),
        )
    except ValueError as ve:
        raise HTTPException(status_code=400, detail=str(ve))
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to process file upload: {str(e)}")


@router.post("/bulk-import",
    summary="Bulk Import Users",
    description="Import a list of users tagged to the logged-in user's institute (or selected institute for super_admin)."
)
async def bulk_import_users(
    request: BulkImportRequest,
    http_request: Request,
    user=Depends(require_bulk_admin)
):
    try:
        users_dicts = [u.model_dump() if hasattr(u, "model_dump") else u.dict() for u in request.users]
        return await _execute_bulk_import_users_logic(
            users_payload=users_dicts,
            default_role=request.role,
            requested_institute_id=request.institute_id,
            mode=request.mode,
            caller_user=user,
            request_host=http_request.headers.get("host"),
        )
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to process bulk import: {str(e)}")


# ──────────────────────────────────────────────────────────────
# BULK UPDATE AND DELETE ENDPOINTS
# ──────────────────────────────────────────────────────────────

class BulkUpdateRequest(BaseModel):
    user_ids: List[str]
    institute_id: Optional[str] = None
    role: Optional[str] = None


class BulkDeleteRequest(BaseModel):
    user_ids: List[str]


@router.post("/bulk-update",
    summary="Bulk Update Users",
    description="Bulk update users' institutes or roles. Restricts access to super_admin."
)
async def bulk_update_users(
    request: BulkUpdateRequest,
    user=Depends(get_current_user)
):
    try:
        from app.services.rbac_service import has_permission
        from app.middleware.auth import is_cross_institution_caller, resolve_institute_id
        if not (user.get("is_system_root") or has_permission(user, "users.feature.bulk_status_delete", "users.screen.main.update")):
            raise HTTPException(status_code=403, detail="Access denied: Missing permission for bulk updates")
            
        can_cross = is_cross_institution_caller(user)
        caller_inst = None if can_cross else resolve_institute_id(user)
        if request.institute_id and not can_cross and str(request.institute_id) != str(caller_inst):
            raise HTTPException(status_code=403, detail="Cannot reassign users to another institution")
        if request.role and not can_cross and str(request.role).lower() in ("super_admin", "platform_owner", "company_owner", "platform_super_admin"):
            raise HTTPException(status_code=403, detail="Cannot elevate users to platform/super_admin role")

        sb = get_supabase()
        
        # If institute_id is provided, validate institute is not suspended
        if request.institute_id:
            institute_res = await sb.table("institutes").select("subscription_status").eq("id", request.institute_id).maybe_single().aexecute()
            if not institute_res.data:
                raise HTTPException(status_code=400, detail="The specified institute/institute does not exist")
            if institute_res.data.get("subscription_status") == "suspended":
                raise HTTPException(status_code=400, detail="Cannot update users: The selected institute/institute is suspended")
                
        update_data = {}
        if request.institute_id is not None:
            update_data["institute_id"] = request.institute_id if request.institute_id != "" else None
        if request.role is not None:
            update_data["role"] = request.role
            
        if not update_data:
            return {"success": True, "updated": 0, "failed": 0, "errors": []}
            
        success_count = 0
        errors = []
        
        for uid in request.user_ids:
            try:
                if not can_cross:
                    tprof = await sb.table("profiles").select("institute_id, role").eq("id", uid).maybe_single().aexecute()
                    if not tprof.data or str(tprof.data.get("institute_id") or "") != str(caller_inst):
                        errors.append({"user_id": uid, "error": "Access denied: user outside your institution"})
                        continue
                    if str(tprof.data.get("role") or "").lower() in ("super_admin", "platform_owner", "company_owner"):
                        errors.append({"user_id": uid, "error": "Access denied: cannot modify privileged platform account"})
                        continue
                # Update profiles table
                await sb.table("profiles").update(update_data).eq("id", uid).aexecute()
                
                # If role is updated, sync with auth user app_metadata using GoTrue admin endpoint
                if "role" in update_data:
                    admin_url = f"{settings.SUPABASE_URL}/auth/v1/admin/users/{uid}"
                    headers = {
                        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
                        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
                        "Content-Type": "application/json"
                    }
                    json_payload = {
                        "app_metadata": {
                            "role": request.role
                        }
                    }
                    async with httpx.AsyncClient() as client:
                        auth_res = await client.put(admin_url, headers=headers, json=json_payload, timeout=10.0)
                        if auth_res.status_code != 200:
                            logging.warning(f"Could not update app_metadata for user {uid} in auth")
                            
                success_count += 1
            except Exception as e:
                errors.append({"user_id": uid, "error": str(e)})
                
        return {
            "success": True,
            "updated": success_count,
            "failed": len(errors),
            "errors": errors
        }
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to process bulk update: {str(e)}")


@router.post("/bulk-delete",
    summary="Bulk Delete Users",
    description="Bulk delete users from Supabase Auth and profiles. Restricts access to super_admin."
)
async def bulk_delete_users(
    request: BulkDeleteRequest,
    user=Depends(get_current_user)
):
    try:
        from app.services.rbac_service import has_permission
        from app.middleware.auth import is_cross_institution_caller, resolve_institute_id
        if not (user.get("is_system_root") or has_permission(user, "users.feature.bulk_status_delete", "users.screen.main.delete")):
            raise HTTPException(status_code=403, detail="Access denied: Missing permission for bulk delete")
            
        can_cross = is_cross_institution_caller(user)
        caller_inst = None if can_cross else resolve_institute_id(user)
        sb = get_supabase()
        success_count = 0
        errors = []
        
        for uid in request.user_ids:
            try:
                if not can_cross:
                    tprof = await sb.table("profiles").select("institute_id, role").eq("id", uid).maybe_single().aexecute()
                    if not tprof.data or str(tprof.data.get("institute_id") or "") != str(caller_inst):
                        errors.append({"user_id": uid, "error": "Access denied: user outside your institution"})
                        continue
                    if str(tprof.data.get("role") or "").lower() in ("super_admin", "platform_owner", "company_owner"):
                        errors.append({"user_id": uid, "error": "Access denied: cannot delete privileged platform account"})
                        continue
                # Delete from Supabase Auth
                admin_url = f"{settings.SUPABASE_URL}/auth/v1/admin/users/{uid}"
                headers = {
                    "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
                    "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
                }
                async with httpx.AsyncClient() as client:
                    auth_res = await client.delete(admin_url, headers=headers, timeout=10.0)
                    if auth_res.status_code not in [200, 204, 404]:
                        raise Exception(f"Auth deletion failed with status {auth_res.status_code}")
                        
                # Delete from profiles table
                await sb.table("profiles").delete().eq("id", uid).aexecute()
                
                success_count += 1
            except Exception as e:
                errors.append({"user_id": uid, "error": str(e)})
                
        return {
            "success": True,
            "deleted": success_count,
            "failed": len(errors),
            "errors": errors
        }
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to process bulk delete: {str(e)}")






