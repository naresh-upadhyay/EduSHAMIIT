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
import threading
import time
from typing import Any, Dict, List, Optional, Tuple

import httpx
from fastapi import HTTPException
from jose import JWTError, jwt

from app.config import settings
from app.services.db_pool import exec_one, exec_sql

logger = logging.getLogger(__name__)

_USED_TOTP_LOCK = threading.Lock()
_USED_TOTP_STEPS: Dict[str, float] = {}


def _effective_totp_window(window: Optional[int]) -> int:
    if window is not None:
        return max(0, int(window))
    raw = os.getenv("MFA_TOTP_WINDOW", "0").strip()
    try:
        return max(0, int(raw))
    except Exception:
        return 0


def match_totp_step(secret: str, code: str, window: Optional[int] = None, step: int = 30) -> Optional[int]:
    """Return the matched RFC 6238 TOTP counter step, or None if invalid/expired.

    Defaults to strict window=0 (current 30-second slot only) so expired codes
    from the previous slot are immediately rejected.
    """
    if not secret or not code:
        return None
    clean = str(code).strip().replace(" ", "")
    if not clean.isdigit() or len(clean) != 6:
        return None
    try:
        padded = str(secret).strip().upper()
        padded += "=" * ((8 - len(padded) % 8) % 8)
        key = base64.b32decode(padded)
    except Exception:
        return None
    win = _effective_totp_window(window)
    counter = int(time.time() // step)
    for offset in range(-win, win + 1):
        slot = counter + offset
        msg = struct.pack(">Q", slot)
        digest = hmac.new(key, msg, hashlib.sha1).digest()
        pos = digest[-1] & 0x0F
        truncated = struct.unpack(">I", digest[pos : pos + 4])[0] & 0x7FFFFFFF
        if hmac.compare_digest(f"{truncated % 1000000:06d}", clean):
            return slot
    return None


def verify_totp_code(secret: str, code: str, window: Optional[int] = None, step: int = 30) -> bool:
    return match_totp_step(secret, code, window=window, step=step) is not None


async def _claim_totp_step(email: str, step_counter: int, ttl_seconds: int = 120) -> bool:
    """Atomically claim (email, totp_step) to block replay of the same authenticator code."""
    key = f"mfa_totp_used:{email}:{step_counter}"
    try:
        from app.cache.redis_client import get_redis

        rc = get_redis()
        if rc is not None:
            claimed = await rc.set(key, "1", nx=True, ex=ttl_seconds)
            return bool(claimed)
    except Exception:
        pass

    now = time.time()
    with _USED_TOTP_LOCK:
        expired_keys = [k for k, exp in _USED_TOTP_STEPS.items() if exp <= now]
        for ek in expired_keys:
            _USED_TOTP_STEPS.pop(ek, None)
        if key in _USED_TOTP_STEPS:
            return False
        _USED_TOTP_STEPS[key] = now + ttl_seconds
        return True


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
        if not secret:
            continue
        matched_step = match_totp_step(secret, code)
        if matched_step is not None:
            if not await _claim_totp_step(clean_email, matched_step):
                logger.warning("[MFA] Blocked replayed TOTP code for %s (step=%s)", clean_email, matched_step)
                return None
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


def resolve_google_oauth_config() -> Dict[str, Any]:
    """
    Resolve Google OAuth 2.0 credentials dynamically from Vault (`platform_vault_secrets` /
    Supabase Vault) first, falling back to environment variables / GoTrue settings.
    Zero restart or hardcoded secrets required.
    """
    vault_map: Dict[str, str] = {}
    try:
        from app.services.supabase_client import load_active_vault_secrets_sync
        vault_map = load_active_vault_secrets_sync() or {}
    except Exception as exc:
        logger.debug("Vault read skipped during Google OAuth config resolution: %s", exc)

    def _pick(*keys: str) -> str:
        for k in keys:
            v = str(vault_map.get(k) or "").strip()
            if v:
                return v
        for k in keys:
            v = str(os.getenv(k) or "").strip()
            if v:
                return v
        return ""

    client_id = _pick("GOOGLE_CLIENT_ID", "GOTRUE_EXTERNAL_GOOGLE_CLIENT_ID")
    client_secret = _pick(
        "GOOGLE_CLIENT_SECRET",
        "GOTRUE_EXTERNAL_GOOGLE_CLIENT_SECRET",
        "GOOGLE_OAUTH_CLIENT_SECRET",
    )
    redirect_uri = _pick("GOOGLE_OAUTH_REDIRECT_URI")

    if client_id and client_secret:
        return {
            "enabled": True,
            "mode": "vault_oauth2",
            "client_id": client_id,
            "client_secret": client_secret,
            "redirect_uri": redirect_uri,
            "authorize_url": "/api/auth/oauth/google/start",
        }

    gotrue_enabled = (
        os.getenv("GOTRUE_EXTERNAL_GOOGLE_ENABLED", "").strip().lower() in ("true", "1", "yes")
        and bool(client_id)
    )
    if gotrue_enabled:
        return {
            "enabled": True,
            "mode": "gotrue",
            "client_id": client_id,
            "client_secret": "",
            "redirect_uri": redirect_uri,
            "authorize_url": "/auth/v1/authorize?provider=google",
        }

    return {
        "enabled": False,
        "mode": None,
        "client_id": "",
        "client_secret": "",
        "redirect_uri": redirect_uri,
        "authorize_url": None,
    }


def _oauth_signing_secret() -> str:
    return (
        getattr(settings, "SUPABASE_JWT_SECRET", "")
        or getattr(settings, "JWT_SECRET", "")
        or getattr(settings, "APP_SECRET_KEY", "")
    )


def create_google_oauth_state(
    *,
    redirect_to: str,
    callback_url: str,
    app_code: str = "partners",
    code_challenge: str = "",
    code_challenge_method: str = "",
    client_state: str = "",
) -> str:
    """Create a 10-minute HS256 signed state token protecting against CSRF, open redirects & PKCE replay."""
    import secrets
    now = int(time.time())
    payload: Dict[str, Any] = {
        "purpose": "google_oauth_state",
        "nonce": secrets.token_urlsafe(16),
        "redirect_to": redirect_to,
        "callback_url": callback_url,
        "app_code": app_code,
        "iat": now,
        "exp": now + 600,
    }
    if code_challenge.strip():
        payload["cc"] = code_challenge.strip()
        payload["ccm"] = (code_challenge_method or "S256").strip().upper()
    if client_state.strip():
        payload["cs"] = client_state.strip()[:128]
    return jwt.encode(
        payload,
        _oauth_signing_secret(),
        algorithm=getattr(settings, "JWT_ALGORITHM", "HS256") or "HS256",
    )


def verify_google_oauth_state(state_token: str) -> Dict[str, Any]:
    try:
        payload = jwt.decode(
            state_token,
            _oauth_signing_secret(),
            algorithms=[getattr(settings, "JWT_ALGORITHM", "HS256") or "HS256"],
        )
    except JWTError:
        raise HTTPException(status_code=400, detail="Invalid or expired OAuth state parameter.")
    if payload.get("purpose") != "google_oauth_state":
        raise HTTPException(status_code=400, detail="Invalid OAuth state purpose.")
    return payload


def _verify_pkce_challenge(expected_challenge: str, method: str, code_verifier: Optional[str]) -> None:
    """Verify RFC 7636 PKCE verifier against the challenge embedded in the OAuth ticket."""
    exp = (expected_challenge or "").strip()
    if not exp:
        return
    ver = (code_verifier or "").strip()
    if not ver or len(ver) < 43 or len(ver) > 128:
        raise HTTPException(status_code=401, detail="Invalid or missing PKCE code_verifier.")
    if (method or "S256").upper() != "S256":
        raise HTTPException(status_code=401, detail="Unsupported PKCE code_challenge_method.")
    digest = base64.urlsafe_b64encode(hashlib.sha256(ver.encode("ascii")).digest()).rstrip(b"=").decode("ascii")
    if not hmac.compare_digest(digest, exp):
        raise HTTPException(status_code=401, detail="PKCE code_verifier does not match challenge.")


def create_google_oauth_ticket(
    verified: Dict[str, Any],
    *,
    code_challenge: str = "",
    code_challenge_method: str = "",
) -> str:
    """Create a 2-minute signed handoff ticket carrying verified Google identity claims."""
    import secrets
    now = int(time.time())
    payload: Dict[str, Any] = {
        "purpose": "google_oauth_handoff",
        "jti": secrets.token_urlsafe(12),
        "email": str(verified["email"]).strip().lower(),
        "email_verified": True,
        "full_name": str(verified.get("full_name") or "").strip(),
        "avatar_url": verified.get("avatar_url"),
        "google_sub": verified.get("google_sub"),
        "provider": "google",
        "iat": now,
        "exp": now + 120,
    }
    if code_challenge.strip():
        payload["cc"] = code_challenge.strip()
        payload["ccm"] = (code_challenge_method or "S256").strip().upper()
    return jwt.encode(
        payload,
        _oauth_signing_secret(),
        algorithm=getattr(settings, "JWT_ALGORITHM", "HS256") or "HS256",
    )


_USED_OAUTH_TICKETS: Dict[str, float] = {}


def _prune_jti_cache(cache: Dict[str, float], now_ts: float) -> None:
    if len(cache) > 512:
        expired = [k for k, exp in cache.items() if exp <= now_ts]
        for k in expired:
            cache.pop(k, None)


def verify_google_oauth_ticket(ticket: str, *, code_verifier: Optional[str] = None) -> Dict[str, Any]:
    try:
        payload = jwt.decode(
            ticket.strip(),
            _oauth_signing_secret(),
            algorithms=[getattr(settings, "JWT_ALGORITHM", "HS256") or "HS256"],
        )
    except JWTError:
        raise HTTPException(status_code=401, detail="Invalid or expired Google sign-in ticket. Please try again.")
    if payload.get("purpose") != "google_oauth_handoff" or not payload.get("email_verified"):
        raise HTTPException(status_code=401, detail="Invalid Google sign-in ticket.")
    _verify_pkce_challenge(
        str(payload.get("cc") or ""),
        str(payload.get("ccm") or "S256"),
        code_verifier,
    )
    jti = str(payload.get("jti") or "")
    if jti:
        now_ts = time.time()
        _prune_jti_cache(_USED_OAUTH_TICKETS, now_ts)
        if _USED_OAUTH_TICKETS.get(jti, 0) > now_ts:
            raise HTTPException(status_code=401, detail="Google sign-in ticket has already been used.")
        _USED_OAUTH_TICKETS[jti] = float(payload.get("exp") or (now_ts + 120))
    email = str(payload.get("email") or "").strip().lower()
    if not email:
        raise HTTPException(status_code=401, detail="Google sign-in ticket missing email.")
    return {
        "email": email,
        "auth_user_id": None,
        "full_name": str(payload.get("full_name") or "").strip(),
        "avatar_url": payload.get("avatar_url"),
        "google_sub": payload.get("google_sub"),
        "provider": "google",
    }


async def exchange_google_auth_code(
    *,
    code: str,
    redirect_uri: str,
    client_id: str,
    client_secret: str,
) -> Dict[str, Any]:
    """Exchange a Google OAuth 2.0 authorization code server-side and verify the id_token."""
    async with httpx.AsyncClient(timeout=12.0) as client:
        resp = await client.post(
            "https://oauth2.googleapis.com/token",
            data={
                "code": code,
                "client_id": client_id,
                "client_secret": client_secret,
                "redirect_uri": redirect_uri,
                "grant_type": "authorization_code",
            },
            headers={"Accept": "application/json"},
        )
    if resp.status_code != 200:
        logger.warning("Google token exchange failed (%s): %s", resp.status_code, resp.text[:300])
        raise HTTPException(status_code=401, detail="Failed to exchange Google authorization code.")
    data = resp.json() or {}
    id_token = str(data.get("id_token") or "").strip()
    if not id_token:
        raise HTTPException(status_code=401, detail="Google did not return an ID token.")
    return await verify_google_oauth_token(id_token=id_token)


async def verify_google_oauth_token(
    *,
    access_token: Optional[str] = None,
    id_token: Optional[str] = None,
    oauth_ticket: Optional[str] = None,
    code_verifier: Optional[str] = None,
) -> Dict[str, Any]:
    """Verify a server-signed Vault OAuth handoff ticket (central shamiit.com or local), GoTrue access_token, or Google id_token."""
    if (oauth_ticket or "").strip():
        clean_ticket = (oauth_ticket or "").strip()
        try:
            return verify_google_oauth_ticket(clean_ticket, code_verifier=code_verifier)
        except HTTPException as local_exc:
            from app.services.master_hub_client import verify_master_google_oauth_ticket
            central_verified = await verify_master_google_oauth_ticket(
                clean_ticket,
                code_verifier=code_verifier,
            )
            if central_verified and central_verified.get("email"):
                return central_verified
            raise local_exc

    sb_token = (access_token or "").strip()
    g_id_token = (id_token or "").strip()
    if not sb_token and not g_id_token:
        raise HTTPException(status_code=400, detail="Google access_token, id_token, or oauth_ticket is required.")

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
            cfg = resolve_google_oauth_config()
            expected_cid = (
                cfg.get("client_id")
                or os.getenv("GOTRUE_EXTERNAL_GOOGLE_CLIENT_ID")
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
                "google_sub": str(data.get("sub") or "").strip() or None,
                "full_name": str(data.get("name") or "").strip(),
                "avatar_url": str(data.get("picture") or "").strip() or None,
                "provider": "google",
            }
    except HTTPException:
        raise
    except Exception as exc:
        logger.warning("Google tokeninfo check failed: %s", exc)

    raise HTTPException(status_code=401, detail="Invalid or expired Google sign-in token.")
