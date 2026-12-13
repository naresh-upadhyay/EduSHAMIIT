"""
Platform User OTP & Password Reset Service (`public.platform_auth_otps`).
Supports Email OTP Login & Forgot Password -> OTP Verification -> Password Reset
for `public.platform_users` without requiring rows in `public.profiles`.
"""
from __future__ import annotations

import asyncio
import logging
import os
import re
import secrets
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Optional, Tuple

import httpx
from fastapi import HTTPException

from app.config import settings
from app.services.db_pool import exec_sql
from app.services.email_service import get_email_service

logger = logging.getLogger(__name__)

_TABLE_READY = False


async def _exec_one(sql: str, params: tuple = ()) -> Optional[Dict[str, Any]]:
    rows = await exec_sql(sql, params)
    return rows[0] if rows else None


async def ensure_otp_table() -> None:
    global _TABLE_READY
    if _TABLE_READY:
        return
    exists = await _exec_one(
        "SELECT to_regclass('public.platform_auth_otps') IS NOT NULL AS ok;"
    )
    if exists and exists.get("ok"):
        _TABLE_READY = True
        return
    await exec_sql(
        """
        CREATE TABLE IF NOT EXISTS public.platform_auth_otps (
            id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
            scope text NOT NULL CHECK (scope = ANY (ARRAY['master'::text, 'platform'::text])),
            purpose text NOT NULL CHECK (purpose = ANY (ARRAY['password_reset'::text, 'login'::text])),
            user_id uuid NOT NULL,
            email text NOT NULL,
            otp_code text NOT NULL,
            status text DEFAULT 'pending'::text NOT NULL CHECK (status = ANY (ARRAY['pending'::text, 'verified'::text, 'used'::text])),
            expires_at timestamp with time zone NOT NULL,
            created_at timestamp with time zone DEFAULT now() NOT NULL,
            updated_at timestamp with time zone DEFAULT now() NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_platform_auth_otps_lookup
            ON public.platform_auth_otps (scope, purpose, lower(email), status, created_at DESC);
        """,
        fetch=False,
    )
    _TABLE_READY = True


def _is_uuid(val: str) -> bool:
    try:
        uuid.UUID(str(val).strip())
        return True
    except Exception:
        return False


def validate_password_complexity(password: str) -> None:
    """Enforce strong password rules matching institute admin defaults."""
    if not password or len(password) < 8:
        raise HTTPException(
            status_code=400,
            detail="Password must be at least 8 characters long",
        )
    if not re.search(r"[A-Z]", password):
        raise HTTPException(
            status_code=400,
            detail="Password must contain at least one uppercase letter",
        )
    if not re.search(r"[a-z]", password):
        raise HTTPException(
            status_code=400,
            detail="Password must contain at least one lowercase letter",
        )
    if not re.search(r"\d", password):
        raise HTTPException(
            status_code=400,
            detail="Password must contain at least one number",
        )
    if not re.search(r"[^a-zA-Z0-9]", password):
        raise HTTPException(
            status_code=400,
            detail="Password must contain at least one special character",
        )


async def resolve_platform_otp_user(identifier: str) -> Optional[Dict[str, Any]]:
    ident = (identifier or "").strip()
    if not ident:
        return None
    if _is_uuid(ident):
        return await _exec_one(
            """
            SELECT id::text, email, full_name, phone, status, is_platform_owner,
                   mfa_enabled, mfa_secret_enc, mfa_backup_codes
            FROM public.platform_users
            WHERE id = %s::uuid AND deleted_at IS NULL
            LIMIT 1;
            """,
            (ident,),
        )
    return await _exec_one(
        """
        SELECT id::text, email, full_name, phone, status, is_platform_owner,
               mfa_enabled, mfa_secret_enc, mfa_backup_codes
        FROM public.platform_users
        WHERE LOWER(email) = %s AND deleted_at IS NULL
        LIMIT 1;
        """,
        (ident.lower(),),
    )


async def issue_platform_otp(
    purpose: str, identifier: str
) -> Tuple[Dict[str, Any], str, int]:
    await ensure_otp_table()
    user = await resolve_platform_otp_user(identifier)
    if not user:
        raise HTTPException(status_code=404, detail="User not found")
    if str(user.get("status") or "").lower() != "active":
        raise HTTPException(
            status_code=403, detail="Platform account is disabled or suspended"
        )

    email = str(user["email"]).strip().lower()
    max_per_hr = max(int(getattr(settings, "OTP_RATE_LIMIT_PER_HOUR", 5) or 5), 1)
    rate_row = await _exec_one(
        """
        SELECT COUNT(*)::int AS cnt
        FROM public.platform_auth_otps
        WHERE scope = 'platform'
          AND LOWER(email) = %s
          AND created_at >= NOW() - INTERVAL '1 hour';
        """,
        (email,),
    )
    if (rate_row or {}).get("cnt", 0) >= max_per_hr:
        raise HTTPException(
            status_code=429,
            detail=f"Rate limit exceeded. Maximum {max_per_hr} OTP requests per hour.",
        )

    await exec_sql(
        """
        UPDATE public.platform_auth_otps
        SET status = 'used', updated_at = NOW()
        WHERE scope = 'platform' AND purpose = %s AND LOWER(email) = %s AND status = 'pending';
        """,
        (purpose, email),
        fetch=False,
    )

    otp_len = max(int(getattr(settings, "OTP_LENGTH", 6) or 6), 6)
    exp_mins = max(int(getattr(settings, "OTP_EXPIRATION_MINUTES", 15) or 15), 1)
    otp = f"{secrets.randbelow(10 ** otp_len):0{otp_len}d}"
    expires_at = datetime.now(timezone.utc) + timedelta(minutes=exp_mins)

    row = await _exec_one(
        """
        INSERT INTO public.platform_auth_otps (scope, purpose, user_id, email, otp_code, expires_at)
        VALUES ('platform', %s, %s::uuid, %s, %s, %s)
        RETURNING id::text;
        """,
        (purpose, user["id"], email, otp, expires_at),
    )

    email_svc = get_email_service()
    sender_fn = (
        email_svc.send_login_otp_email
        if purpose == "login"
        else email_svc.send_otp_email
    )
    from app.services.email_service import smtp_scope_ctx
    token = smtp_scope_ctx.set("platform")
    try:
        sent = await asyncio.to_thread(sender_fn, email, otp, user.get("full_name"))
    finally:
        smtp_scope_ctx.reset(token)
    if not sent:
        if row and row.get("id"):
            await exec_sql(
                "UPDATE public.platform_auth_otps SET status = 'used', updated_at = NOW() WHERE id = %s::uuid;",
                (row["id"],),
                fetch=False,
            )
        raise HTTPException(
            status_code=502,
            detail="Failed to deliver OTP email via SMTP provider. Check SMTP settings or try again.",
        )

    return user, otp, exp_mins * 60


async def verify_platform_otp(
    purpose: str,
    identifier: str,
    otp: str,
    *,
    allow_verified: bool = False,
    consume: bool = False,
) -> Dict[str, Any]:
    await ensure_otp_table()
    user = await resolve_platform_otp_user(identifier)
    if not user:
        raise HTTPException(status_code=404, detail="User not found")
    if str(user.get("status") or "").lower() != "active":
        raise HTTPException(
            status_code=403, detail="Platform account is disabled or suspended"
        )

    clean_otp = (otp or "").strip()
    if not clean_otp.isdigit() or len(clean_otp) != 6:
        raise HTTPException(status_code=400, detail="OTP must be a 6-digit numeric code")

    email = str(user["email"]).strip().lower()
    allowed_statuses = ("pending", "verified") if allow_verified else ("pending",)

    matched = await _exec_one(
        """
        SELECT id::text, expires_at
        FROM public.platform_auth_otps
        WHERE scope = 'platform'
          AND purpose = %s
          AND LOWER(email) = %s
          AND otp_code = %s
          AND status = ANY(%s)
          AND expires_at >= NOW()
        ORDER BY created_at DESC
        LIMIT 1;
        """,
        (purpose, email, clean_otp, list(allowed_statuses)),
    )
    if not matched:
        latest = await _exec_one(
            """
            SELECT expires_at
            FROM public.platform_auth_otps
            WHERE scope = 'platform'
              AND purpose = %s
              AND LOWER(email) = %s
              AND status = ANY(%s)
            ORDER BY created_at DESC
            LIMIT 1;
            """,
            (purpose, email, list(allowed_statuses)),
        )
        if latest and latest.get("expires_at") is not None:
            exp_dt = latest["expires_at"]
            if exp_dt.tzinfo is None:
                exp_dt = exp_dt.replace(tzinfo=timezone.utc)
            if datetime.now(timezone.utc) > exp_dt:
                raise HTTPException(
                    status_code=400,
                    detail="This verification code has expired. Please click 'Resend OTP' to receive a fresh code.",
                )
        raise HTTPException(
            status_code=400,
            detail="The 6-digit OTP code entered is incorrect. Please check your email and try again.",
        )

    next_status = "used" if consume else "verified"
    await exec_sql(
        "UPDATE public.platform_auth_otps SET status = %s, updated_at = NOW() WHERE id = %s::uuid;",
        (next_status, matched["id"]),
        fetch=False,
    )
    return user


async def reset_platform_password_with_otp(
    identifier: str, otp: str, new_password: str
) -> Dict[str, Any]:
    validate_password_complexity(new_password)
    user = await verify_platform_otp(
        "password_reset",
        identifier,
        otp,
        allow_verified=True,
        consume=True,
    )
    email = str(user["email"]).strip().lower()
    full_name = user.get("full_name") or ""

    auth_row = await _exec_one(
        "SELECT id::text FROM auth.users WHERE LOWER(email) = %s AND deleted_at IS NULL LIMIT 1;",
        (email,),
    )
    gotrue_uid = (auth_row or {}).get("id") or str(user["id"])

    if os.environ.get("TESTING") != "1":
        admin_url = f"{settings.SUPABASE_URL.rstrip('/')}/auth/v1/admin/users/{gotrue_uid}"
        headers = {
            "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
            "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
            "Content-Type": "application/json",
        }
        try:
            async with httpx.AsyncClient(timeout=10.0) as client:
                resp = await client.put(
                    admin_url, headers=headers, json={"password": new_password}
                )
                if resp.status_code not in (200, 201):
                    detail = resp.text[:200]
                    try:
                        detail = resp.json().get("message") or detail
                    except Exception:
                        pass
                    raise HTTPException(
                        status_code=502,
                        detail=f"Failed to update password in auth service: {detail}",
                    )
        except HTTPException:
            raise
        except Exception as exc:
            raise HTTPException(
                status_code=502, detail=f"Failed to update password: {exc}"
            )

    try:
        email_svc = get_email_service()
        await asyncio.to_thread(
            email_svc.send_password_reset_confirmation, email, full_name
        )
    except Exception as exc:
        logger.warning("Confirmation email failed for %s: %s", email, exc)

    return user
