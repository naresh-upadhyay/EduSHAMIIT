"""
Unified Two-Factor Authentication (TOTP / Backup Codes) & Google OAuth
Account-Linking Service for EduSHAMIIT.

Single Source of Truth rule:
  - Checks 2FA across BOTH `profiles` AND `platform_users` by LOWER(email).
  - If ANY table has 2FA enabled with a valid secret, 2FA is REQUIRED on EVERY
    login path (Password, Email OTP, Google Sign-In, Platform Login).
  - Enabling or disabling 2FA anywhere synchronizes both tables for that email.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import logging
import os
import struct
import time
from typing import Any, Dict, List, Optional, Tuple

import httpx
from fastapi import HTTPException

from app.config import settings
from app.services.db_pool import exec_one, exec_sql

logger = logging.getLogger(__name__)


def verify_totp_code(secret: str, code: str, window: int = 1, step: int = 30) -> bool:
    if not secret or not code:
        return False
    clean = str(code).strip().replace(" ", "")
    if not clean.isdigit() or len(clean) != 6:
        return False
    try:
        padded = str(secret).strip().upper()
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
        if f"{truncated % 1000000:06d}" == clean:
            return True
    return False


def _norm_backups(raw: Any) -> List[str]:
    if not raw:
        return []
    if isinstance(raw, str):
        try:
            raw = json.loads(raw)
        except Exception:
            return []
    if isinstance(raw, list):
        return [str(c).strip().upper() for c in raw if str(c).strip()]
    return []


async def resolve_effective_mfa_state(email: str) -> Dict[str, Any]:
    """Check both `profiles` and `platform_users` for normalized email."""
    clean_email = (email or "").strip().lower()
    if not clean_email:
        return {"enabled": False, "secret": None, "secrets": [], "backup_codes": [], "sources": []}

    enabled_entries: List[Tuple[str, str, List[str]]] = []
    queries = [
        (
            "profiles",
            """
            SELECT two_factor_enabled AS enabled, two_factor_secret AS secret, two_factor_backup_codes AS backups
            FROM public.profiles
            WHERE LOWER(email) = %s
            LIMIT 1;
            """,
        ),
        (
            "platform_users",
            """
            SELECT mfa_enabled AS enabled, mfa_secret_enc AS secret, mfa_backup_codes AS backups
            FROM public.platform_users
            WHERE LOWER(email) = %s AND deleted_at IS NULL
            LIMIT 1;
            """,
        ),
    ]
    for tbl, sql in queries:
        try:
            row = await exec_one(sql, (clean_email,))
            if row and bool(row.get("enabled")):
                sec = str(row.get("secret") or "").strip()
                if sec:
                    enabled_entries.append((tbl, sec, _norm_backups(row.get("backups"))))
        except Exception:
            continue

    if not enabled_entries:
        return {"enabled": False, "secret": None, "secrets": [], "backup_codes": [], "sources": []}

    merged_backups: List[str] = []
    seen = set()
    for _, _, bcodes in enabled_entries:
        for c in bcodes:
            if c not in seen:
                seen.add(c)
                merged_backups.append(c)

    return {
        "enabled": True,
        "secret": enabled_entries[0][1],
        "secrets": list({e[1] for e in enabled_entries}),
        "backup_codes": merged_backups,
        "sources": [e[0] for e in enabled_entries],
    }


async def verify_effective_mfa_code(email: str, submitted_code: str) -> Optional[str]:
    """Verify a 6-digit TOTP code or backup code across all linked tables for `email`."""
    clean_email = (email or "").strip().lower()
    code = (submitted_code or "").strip()
    if not clean_email or not code:
        return None

    state = await resolve_effective_mfa_state(clean_email)
    if not state.get("enabled"):
        return None

    for secret in state.get("secrets") or ([state["secret"]] if state.get("secret") else []):
        if secret and verify_totp_code(secret, code):
            return "totp"

    norm_code = code.upper()
    backups = state.get("backup_codes") or []
    if norm_code in backups:
        remaining_json = json.dumps([c for c in backups if c != norm_code])
        for tbl, col in (
            ("profiles", "two_factor_backup_codes"),
            ("platform_users", "mfa_backup_codes"),
        ):
            try:
                await exec_sql(
                    f"UPDATE public.{tbl} SET {col} = %s::jsonb WHERE LOWER(email) = %s;",
                    (remaining_json, clean_email),
                    fetch=False,
                )
            except Exception:
                continue
        return "backup"

    return None


async def sync_mfa_across_tables(
    email: str,
    *,
    enabled: bool,
    secret: Optional[str] = None,
    backup_codes: Optional[List[str]] = None,
) -> None:
    """Keep 2FA status, secret, and backup codes synchronized across `profiles` and `platform_users`."""
    clean_email = (email or "").strip().lower()
    if not clean_email:
        return

    norm_backups = _norm_backups(backup_codes) if enabled else []
    backups_json = json.dumps(norm_backups)
    eff_secret = str(secret).strip() if (enabled and secret) else None

    updates = [
        (
            "UPDATE public.profiles SET two_factor_enabled = %s, two_factor_secret = %s, two_factor_backup_codes = %s::jsonb, updated_at = NOW() WHERE LOWER(email) = %s;",
            (enabled, eff_secret, backups_json, clean_email),
        ),
        (
            "UPDATE public.platform_users SET mfa_enabled = %s, mfa_secret_enc = %s, mfa_backup_codes = %s::jsonb, updated_at = NOW() WHERE LOWER(email) = %s AND deleted_at IS NULL;",
            (enabled, eff_secret, backups_json, clean_email),
        ),
    ]
    for sql, params in updates:
        try:
            await exec_sql(sql, params, fetch=False)
        except Exception as exc:
            logger.debug("EduSHAMIIT MFA sync skipped: %s", exc)


async def verify_google_oauth_token(
    *,
    access_token: Optional[str] = None,
    id_token: Optional[str] = None,
) -> Dict[str, Any]:
    """Verify a Supabase GoTrue OAuth access_token or Google id_token server-side."""
    sb_token = (access_token or "").strip()
    g_id_token = (id_token or "").strip()
    if not sb_token and not g_id_token:
        raise HTTPException(status_code=400, detail="Google access_token or id_token is required.")

    if sb_token:
        sb_url = (settings.SUPABASE_URL or "").rstrip("/")
        anon_key = settings.SUPABASE_ANON_KEY or settings.SUPABASE_SERVICE_ROLE_KEY or ""
        if sb_url:
            try:
                async with httpx.AsyncClient(timeout=8.0) as client:
                    resp = await client.get(
                        f"{sb_url}/auth/v1/user",
                        headers={
                            "Authorization": f"Bearer {sb_token}",
                            "apikey": anon_key,
                        },
                    )
                if resp.status_code == 200:
                    data = resp.json() or {}
                    email = str(data.get("email") or "").strip().lower()
                    email_confirmed = bool(
                        data.get("email_confirmed_at")
                        or data.get("confirmed_at")
                        or (data.get("user_metadata") or {}).get("email_verified")
                    )
                    if not email:
                        raise HTTPException(status_code=401, detail="Google account did not provide an email address.")
                    if not email_confirmed:
                        raise HTTPException(status_code=403, detail="Google account email is not verified.")
                    meta = data.get("user_metadata") or {}
                    return {
                        "email": email,
                        "auth_user_id": str(data.get("id") or "") or None,
                        "full_name": str(meta.get("full_name") or meta.get("name") or "").strip(),
                        "avatar_url": str(meta.get("avatar_url") or meta.get("picture") or "").strip() or None,
                        "provider": "google",
                    }
            except HTTPException:
                raise
            except Exception as exc:
                logger.warning("GoTrue /auth/v1/user check failed: %s", exc)

    token_to_check = g_id_token or sb_token
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            resp = await client.get(
                "https://oauth2.googleapis.com/tokeninfo",
                params={"id_token": token_to_check},
            )
        if resp.status_code == 200:
            data = resp.json() or {}
            email = str(data.get("email") or "").strip().lower()
            email_verified = str(data.get("email_verified") or "").lower() in ("true", "1")
            expected_cid = (
                os.getenv("GOTRUE_EXTERNAL_GOOGLE_CLIENT_ID")
                or os.getenv("GOOGLE_CLIENT_ID")
                or ""
            ).strip()
            aud = str(data.get("aud") or "").strip()
            if expected_cid and aud and aud != expected_cid:
                raise HTTPException(status_code=401, detail="Google token audience mismatch.")
            if not email or not email_verified:
                raise HTTPException(status_code=403, detail="Verified Google email is required.")
            return {
                "email": email,
                "auth_user_id": None,
                "full_name": str(data.get("name") or "").strip(),
                "avatar_url": str(data.get("picture") or "").strip() or None,
                "provider": "google",
            }
    except HTTPException:
        raise
    except Exception as exc:
        logger.warning("Google tokeninfo check failed: %s", exc)

    raise HTTPException(status_code=401, detail="Invalid or expired Google sign-in token.")
