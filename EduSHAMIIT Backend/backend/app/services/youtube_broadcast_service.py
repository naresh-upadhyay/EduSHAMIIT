"""
YouTube Live OAuth 2.0 & Multi-Platform Simulcast Orchestration Service.

Handles:
  - Resolving Google/YouTube OAuth 2.0 client credentials from Vault/environment
  - Encrypting & decrypting per-account Google OAuth access & refresh tokens
  - Signed CSRF state creation/verification carrying tenant & user context
  - Exchanging Google OAuth authorization codes + discovering all YouTube channels
  - Refreshing expired OAuth tokens seamlessly
  - Creating YouTube Live Streams (RTMP ingestion URL + key), Live Broadcasts,
    and binding them cleanly with enableAutoStart + DVR + privacy + resolution
  - Transitioning YouTube broadcasts through testing -> live -> complete and
    polling real-time concurrent viewer + like counts via YouTube Data API v3.
"""
from __future__ import annotations

import base64
from datetime import datetime, timedelta, timezone
import hashlib
import logging
import os
import secrets
import time
from typing import Any, Dict, List, Optional
from urllib.parse import urlencode

from cryptography.fernet import Fernet, InvalidToken
from fastapi import HTTPException
import httpx
from jose import JWTError, jwt

from app.config import settings
from app.services.db_pool import exec_sql

logger = logging.getLogger("youtube_broadcast_service")

YOUTUBE_OAUTH_SCOPES = (
    "openid email profile "
    "https://www.googleapis.com/auth/youtube "
    "https://www.googleapis.com/auth/youtube.force-ssl"
)

PLATFORM_RTMP_DEFAULTS: Dict[str, str] = {
    "youtube": "rtmp://a.rtmp.youtube.com/live2",
    "facebook": "rtmps://live-api-s.facebook.com:443/rtmp/",
    "twitch": "rtmp://live.twitch.tv/app",
    "linkedin": "rtmps://1-push-rtmp.linkedin.com:443/live/",
    "instagram": "rtmps://live-upload.instagram.com:443/rtmp/",
    "zoom": "rtmp://live.zoom.us/live",
    "teams": "rtmp://ingest.teams.microsoft.com/live",
    "custom_rtmp": "rtmp://live.shamiit.internal/stream",
}


def _signing_secret() -> str:
    try:
        from app.services.vault_crypto import get_vault_encryption_key
        k = get_vault_encryption_key()
        if k:
            return k
    except Exception:
        pass
    return (
        (os.environ.get("SUPABASE_JWT_SECRET") or "").strip()
        or (getattr(settings, "SUPABASE_JWT_SECRET", "") or "").strip()
        or (os.environ.get("JWT_SECRET") or "").strip()
        or (getattr(settings, "JWT_SECRET", "") or "").strip()
        or "shamiit-broadcast-dev-encryption-key"
    )


def _fernet() -> Fernet:
    digest = hashlib.sha256(_signing_secret().encode("utf-8")).digest()
    return Fernet(base64.urlsafe_b64encode(digest))


def encrypt_oauth_token(plaintext: Optional[str]) -> str:
    clean = (plaintext or "").strip()
    if not clean:
        return ""
    return _fernet().encrypt(clean.encode("utf-8")).decode("ascii")


def decrypt_oauth_token(ciphertext: Optional[str]) -> str:
    clean = (ciphertext or "").strip()
    if not clean:
        return ""
    try:
        return _fernet().decrypt(clean.encode("ascii")).decode("utf-8")
    except (InvalidToken, Exception):
        return ""


def resolve_youtube_oauth_config() -> Dict[str, Any]:
    """
    Resolve Google / YouTube OAuth 2.0 credentials dynamically from Vault or env.
    Prefers dedicated YOUTUBE_CLIENT_ID/SECRET if set, otherwise reuses Vault
    GOOGLE_CLIENT_ID/SECRET so logging in or Vault setup powers YouTube Live too.
    """
    vault_map: Dict[str, str] = {}
    try:
        from app.services.supabase_client import load_active_vault_secrets_sync
        vault_map = load_active_vault_secrets_sync() or {}
    except Exception:
        pass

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

    client_id = _pick("YOUTUBE_CLIENT_ID", "GOOGLE_CLIENT_ID", "GOTRUE_EXTERNAL_GOOGLE_CLIENT_ID")
    client_secret = _pick(
        "YOUTUBE_CLIENT_SECRET",
        "GOOGLE_CLIENT_SECRET",
        "GOTRUE_EXTERNAL_GOOGLE_CLIENT_SECRET",
        "GOOGLE_OAUTH_CLIENT_SECRET",
    )
    redirect_uri = _pick("YOUTUBE_OAUTH_REDIRECT_URI")

    if not (client_id and client_secret):
        try:
            from app.services.mfa_sync_service import resolve_google_oauth_config
            g_cfg = resolve_google_oauth_config()
            if g_cfg.get("client_id") and g_cfg.get("client_secret"):
                client_id = str(g_cfg["client_id"]).strip()
                client_secret = str(g_cfg["client_secret"]).strip()
        except Exception:
            pass

    return {
        "enabled": bool(client_id and client_secret),
        "client_id": client_id,
        "client_secret": client_secret,
        "redirect_uri": redirect_uri,
        "scopes": YOUTUBE_OAUTH_SCOPES,
    }


def create_youtube_oauth_state(
    *,
    institute_id: str,
    user_id: Optional[str],
    redirect_to: str,
    callback_url: str,
    popup: bool = False,
) -> str:
    now = int(time.time())
    payload = {
        "purpose": "youtube_broadcast_oauth",
        "nonce": secrets.token_urlsafe(16),
        "institute_id": str(institute_id),
        "user_id": str(user_id or ""),
        "redirect_to": redirect_to,
        "callback_url": callback_url,
        "popup": bool(popup),
        "iat": now,
        "exp": now + 900,
    }
    return jwt.encode(
        payload,
        _signing_secret(),
        algorithm=getattr(settings, "JWT_ALGORITHM", "HS256") or "HS256",
    )


def verify_youtube_oauth_state(state_token: str) -> Dict[str, Any]:
    try:
        payload = jwt.decode(
            state_token.strip(),
            _signing_secret(),
            algorithms=[getattr(settings, "JWT_ALGORITHM", "HS256") or "HS256"],
        )
    except JWTError:
        raise HTTPException(status_code=400, detail="Invalid or expired YouTube OAuth state.")
    if payload.get("purpose") != "youtube_broadcast_oauth" or not payload.get("institute_id"):
        raise HTTPException(status_code=400, detail="Invalid YouTube OAuth state payload.")
    return payload


def build_youtube_authorize_url(
    *,
    client_id: str,
    callback_url: str,
    state_token: str,
    login_hint: Optional[str] = None,
) -> str:
    params: Dict[str, str] = {
        "client_id": client_id,
        "redirect_uri": callback_url,
        "response_type": "code",
        "scope": YOUTUBE_OAUTH_SCOPES,
        "state": state_token,
        "access_type": "offline",
        "include_granted_scopes": "true",
        "prompt": "consent select_account",
    }
    if login_hint and "@" in login_hint:
        params["login_hint"] = login_hint.strip()
    return f"https://accounts.google.com/o/oauth2/v2/auth?{urlencode(params)}"


def _map_privacy_status(privacy: Optional[str]) -> str:
    p = (privacy or "public").strip().lower()
    if p in ("unlisted", "private", "public"):
        return p
    return "public"


def _map_cdn_resolution(quality: Optional[str]) -> str:
    q = (quality or "").strip().lower()
    if "4k" in q or "2160" in q:
        return "2160p"
    if "1440" in q:
        return "1440p"
    if "720" in q:
        return "720p"
    if "480" in q:
        return "480p"
    return "1080p"


def _extract_google_api_error(resp: httpx.Response, fallback: str) -> str:
    try:
        body = resp.json() or {}
        err = body.get("error")
        if isinstance(err, dict):
            errors = err.get("errors") or []
            reason = str(errors[0].get("reason") or "") if errors and isinstance(errors[0], dict) else ""
            msg = str(err.get("message") or fallback)
            if reason == "liveStreamingNotEnabled":
                return (
                    "Live streaming is not enabled on this YouTube channel yet. "
                    "Visit studio.youtube.com to enable live streaming (first-time activation takes 24h), "
                    "or paste a manual RTMP Stream Key."
                )
            if reason == "insufficientPermissions":
                return "YouTube permission scope missing. Please reconnect your Google account and grant YouTube Live access."
            if reason == "quotaExceeded":
                return "YouTube Data API daily quota reached for this Google Cloud project."
            return f"{msg} ({reason})" if reason else msg
        if isinstance(err, str):
            return f"{err}: {body.get('error_description') or fallback}"
    except Exception:
        pass
    return f"{fallback} (HTTP {resp.status_code})"


async def complete_youtube_oauth_callback(
    *,
    code: str,
    callback_url: str,
    institute_id: str,
    user_id: Optional[str],
) -> Dict[str, Any]:
    """
    Exchange authorization code, fetch Google user profile + YouTube channels,
    and persist one connected platform account per YouTube channel via SP.
    """
    cfg = resolve_youtube_oauth_config()
    if not cfg["enabled"]:
        raise HTTPException(
            status_code=503,
            detail="Google/YouTube OAuth credentials (GOOGLE_CLIENT_ID / GOOGLE_CLIENT_SECRET) are not configured in Vault.",
        )

    async with httpx.AsyncClient(timeout=15.0) as client:
        tok_resp = await client.post(
            "https://oauth2.googleapis.com/token",
            data={
                "code": code,
                "client_id": cfg["client_id"],
                "client_secret": cfg["client_secret"],
                "redirect_uri": callback_url,
                "grant_type": "authorization_code",
            },
            headers={"Accept": "application/json"},
        )
        if tok_resp.status_code != 200:
            raise HTTPException(
                status_code=400,
                detail=_extract_google_api_error(tok_resp, "Failed to exchange Google OAuth code"),
            )

        tok_data = tok_resp.json() or {}
        access_token = str(tok_data.get("access_token") or "").strip()
        refresh_token = str(tok_data.get("refresh_token") or "").strip()
        expires_in = int(tok_data.get("expires_in") or 3500)
        scope_str = str(tok_data.get("scope") or cfg["scopes"])
        if not access_token:
            raise HTTPException(status_code=400, detail="Google did not return an OAuth access token.")

        expires_at = datetime.now(timezone.utc) + timedelta(seconds=max(60, expires_in))
        auth_headers = {"Authorization": f"Bearer {access_token}"}

        user_email = ""
        user_name = ""
        user_avatar = ""
        google_sub = ""
        u_resp = await client.get("https://www.googleapis.com/oauth2/v3/userinfo", headers=auth_headers)
        if u_resp.status_code == 200:
            u_json = u_resp.json() or {}
            user_email = str(u_json.get("email") or "").strip().lower()
            user_name = str(u_json.get("name") or "").strip()
            user_avatar = str(u_json.get("picture") or "").strip()
            google_sub = str(u_json.get("sub") or "").strip()

        ch_resp = await client.get(
            "https://www.googleapis.com/youtube/v3/channels",
            params={"part": "snippet,status,statistics", "mine": "true"},
            headers=auth_headers,
        )
        channels: List[Dict[str, Any]] = []
        channel_warn: Optional[str] = None
        if ch_resp.status_code == 200:
            channels = list((ch_resp.json() or {}).get("items") or [])
        else:
            channel_warn = _extract_google_api_error(ch_resp, "Could not query YouTube channels")

    acc_enc = encrypt_oauth_token(access_token)
    ref_enc = encrypt_oauth_token(refresh_token)
    parsed_uid = user_id if (user_id and len(user_id) >= 32) else None
    saved_accounts: List[Dict[str, Any]] = []

    if channels:
        for ch in channels:
            cid = str(ch.get("id") or "").strip()
            snippet = ch.get("snippet") or {}
            status_obj = ch.get("status") or {}
            stats = ch.get("statistics") or {}
            thumbs = snippet.get("thumbnails") or {}
            thumb_url = (
                (thumbs.get("high") or {}).get("url")
                or (thumbs.get("default") or {}).get("url")
                or user_avatar
            )
            ch_title = str(snippet.get("title") or user_name or user_email or "YouTube Channel").strip()
            custom_url = str(snippet.get("customUrl") or "").strip()
            ch_url = (
                f"https://www.youtube.com/{custom_url.lstrip('/')}"
                if custom_url
                else f"https://www.youtube.com/channel/{cid}"
            )
            long_uploads = str(status_obj.get("longUploadsStatus") or "")
            meta = {
                "googleSub": google_sub,
                "customUrl": custom_url,
                "subscriberCount": stats.get("subscriberCount"),
                "privacyStatus": status_obj.get("privacyStatus"),
                "longUploadsStatus": long_uploads,
            }
            rows = await exec_sql(
                "SELECT public.sp_upsert_broadcast_platform_account("
                "%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s, NULL, %s, %s, %s::timestamptz, %s, %s::UUID, %s, %s, %s, %s::jsonb"
                ") AS res;",
                (
                    institute_id,
                    "youtube",
                    "YouTube Live",
                    user_email,
                    ch_title,
                    cid or f"google:{google_sub or user_email}",
                    ch_url,
                    thumb_url,
                    PLATFORM_RTMP_DEFAULTS["youtube"],
                    acc_enc,
                    ref_enc,
                    expires_at,
                    scope_str,
                    parsed_uid,
                    True,
                    True,
                    None,
                    _json_dumps(meta),
                ),
            )
            if rows and rows[0].get("res"):
                saved_accounts.append(rows[0]["res"])
    else:
        status_msg = channel_warn or (
            "Google account connected, but no YouTube channel was found on this account. "
            "Create a channel on youtube.com or reconnect with a Brand Account."
        )
        rows = await exec_sql(
            "SELECT public.sp_upsert_broadcast_platform_account("
            "%s::UUID, %s, %s, %s, %s, %s, %s, %s, %s, NULL, %s, %s, %s::timestamptz, %s, %s::UUID, %s, %s, %s, %s::jsonb"
            ") AS res;",
            (
                institute_id,
                "youtube",
                "YouTube Live",
                user_email,
                user_name or user_email or "Google Account",
                f"google:{google_sub or user_email or secrets.token_hex(6)}",
                "https://studio.youtube.com",
                user_avatar,
                PLATFORM_RTMP_DEFAULTS["youtube"],
                acc_enc,
                ref_enc,
                expires_at,
                scope_str,
                parsed_uid,
                True,
                True,
                status_msg,
                _json_dumps({"googleSub": google_sub, "noChannel": True}),
            ),
        )
        if rows and rows[0].get("res"):
            saved_accounts.append(rows[0]["res"])

    return {
        "success": True,
        "email": user_email,
        "channelsConnected": len(channels),
        "accounts": saved_accounts,
        "warning": channel_warn if not channels else None,
    }


def _json_dumps(obj: Any) -> str:
    import json
    return json.dumps(obj or {})


async def get_valid_google_access_token(institute_id: str, account_id: int) -> Dict[str, Any]:
    """Load account tokens via SP and refresh access token automatically when near expiry."""
    rows = await exec_sql(
        "SELECT public.sp_get_broadcast_platform_account_secret(%s::UUID, %s) AS res;",
        (institute_id, account_id),
    )
    acc = rows[0]["res"] if rows else {"found": False}
    if not acc.get("found"):
        raise HTTPException(status_code=404, detail="Connected streaming account not found.")

    access_token = decrypt_oauth_token(acc.get("accessTokenEnc"))
    refresh_token = decrypt_oauth_token(acc.get("refreshTokenEnc"))
    exp_raw = acc.get("tokenExpiresAt")

    needs_refresh = not access_token
    if exp_raw:
        try:
            exp_dt = (
                datetime.fromisoformat(str(exp_raw).replace("Z", "+00:00"))
                if isinstance(exp_raw, str)
                else exp_raw
            )
            if exp_dt.tzinfo is None:
                exp_dt = exp_dt.replace(tzinfo=timezone.utc)
            if exp_dt <= datetime.now(timezone.utc) + timedelta(seconds=120):
                needs_refresh = True
        except Exception:
            pass

    if needs_refresh and refresh_token:
        cfg = resolve_youtube_oauth_config()
        if not cfg["enabled"]:
            raise HTTPException(status_code=503, detail="Google OAuth config unavailable for token refresh.")
        async with httpx.AsyncClient(timeout=12.0) as client:
            resp = await client.post(
                "https://oauth2.googleapis.com/token",
                data={
                    "client_id": cfg["client_id"],
                    "client_secret": cfg["client_secret"],
                    "refresh_token": refresh_token,
                    "grant_type": "refresh_token",
                },
                headers={"Accept": "application/json"},
            )
        if resp.status_code != 200:
            err = _extract_google_api_error(resp, "Google token refresh failed. Please reconnect your YouTube account.")
            await exec_sql(
                "SELECT public.sp_update_broadcast_account_tokens(%s::UUID, %s, NULL, NULL, NULL, %s);",
                (institute_id, account_id, err),
            )
            raise HTTPException(status_code=401, detail=err)

        data = resp.json() or {}
        access_token = str(data.get("access_token") or "").strip()
        new_refresh = str(data.get("refresh_token") or "").strip()
        expires_in = int(data.get("expires_in") or 3500)
        new_exp = datetime.now(timezone.utc) + timedelta(seconds=max(60, expires_in))
        await exec_sql(
            "SELECT public.sp_update_broadcast_account_tokens(%s::UUID, %s, %s, %s, %s::timestamptz, NULL);",
            (
                institute_id,
                account_id,
                encrypt_oauth_token(access_token),
                encrypt_oauth_token(new_refresh) if new_refresh else None,
                new_exp,
            ),
        )

    if not access_token:
        raise HTTPException(
            status_code=401,
            detail="YouTube OAuth session expired. Please click 'Connect Google / YouTube' to re-authorize.",
        )

    return {"accessToken": access_token, "account": acc}


async def provision_youtube_live_for_broadcast(
    *,
    institute_id: str,
    account_id: int,
    title: str,
    description: str,
    privacy: str,
    quality: str,
    low_latency: bool = True,
    dvr_enabled: bool = True,
) -> Dict[str, Any]:
    """
    Create a YouTube Live Stream (RTMP ingestion info), a YouTube Live Broadcast,
    and bind them together using the account's OAuth 2.0 token.
    """
    tok_ctx = await get_valid_google_access_token(institute_id, account_id)
    access_token = tok_ctx["accessToken"]
    acc = tok_ctx["account"]
    headers = {
        "Authorization": f"Bearer {access_token}",
        "Content-Type": "application/json",
    }

    yt_privacy = _map_privacy_status(privacy)
    yt_res = _map_cdn_resolution(quality)
    clean_title = (title or "EduSHAMIIT Live Broadcast").strip()[:100]
    clean_desc = (description or "Live class broadcast powered by EduSHAMIIT").strip()[:4500]
    scheduled_start = (datetime.now(timezone.utc) + timedelta(seconds=3)).strftime("%Y-%m-%dT%H:%M:%SZ")

    async with httpx.AsyncClient(timeout=18.0) as client:
        s_resp = await client.post(
            "https://www.googleapis.com/youtube/v3/liveStreams",
            params={"part": "snippet,cdn,status"},
            headers=headers,
            json={
                "snippet": {
                    "title": f"{clean_title[:75]} Stream",
                    "description": clean_desc[:250],
                },
                "cdn": {
                    "frameRate": "30fps",
                    "ingestionType": "rtmp",
                    "resolution": yt_res,
                },
            },
        )
        if s_resp.status_code not in (200, 201):
            raise HTTPException(
                status_code=400,
                detail=_extract_google_api_error(s_resp, "Failed to create YouTube Live ingestion stream"),
            )
        s_json = s_resp.json() or {}
        stream_id = str(s_json.get("id") or "")
        ingestion = ((s_json.get("cdn") or {}).get("ingestionInfo")) or {}
        rtmp_url = str(ingestion.get("ingestionAddress") or PLATFORM_RTMP_DEFAULTS["youtube"]).strip()
        stream_key = str(ingestion.get("streamName") or "").strip()
        if not stream_id or not stream_key:
            raise HTTPException(status_code=502, detail="YouTube did not return RTMP ingestion credentials.")

        b_resp = await client.post(
            "https://www.googleapis.com/youtube/v3/liveBroadcasts",
            params={"part": "snippet,status,contentDetails"},
            headers=headers,
            json={
                "snippet": {
                    "title": clean_title,
                    "description": clean_desc,
                    "scheduledStartTime": scheduled_start,
                },
                "status": {
                    "privacyStatus": yt_privacy,
                    "selfDeclaredMadeForKids": False,
                },
                "contentDetails": {
                    "enableAutoStart": True,
                    "enableAutoStop": False,
                    "enableDvr": bool(dvr_enabled),
                    "enableEmbed": True,
                    "recordFromStart": True,
                    "latencyPreference": "ultraLow" if low_latency else "normal",
                },
            },
        )
        if b_resp.status_code not in (200, 201):
            raise HTTPException(
                status_code=400,
                detail=_extract_google_api_error(b_resp, "Failed to create YouTube Live broadcast event"),
            )
        b_json = b_resp.json() or {}
        yt_broadcast_id = str(b_json.get("id") or "")
        watch_url = f"https://www.youtube.com/watch?v={yt_broadcast_id}" if yt_broadcast_id else ""

        bind_resp = await client.post(
            "https://www.googleapis.com/youtube/v3/liveBroadcasts/bind",
            params={"id": yt_broadcast_id, "part": "id,contentDetails,status", "streamId": stream_id},
            headers=headers,
        )
        if bind_resp.status_code != 200:
            raise HTTPException(
                status_code=400,
                detail=_extract_google_api_error(bind_resp, "Failed to bind YouTube stream to broadcast"),
            )

    channel_label = str(acc.get("channelName") or acc.get("accountEmail") or "YouTube Live").strip()
    return {
        "platformKey": "youtube",
        "destinationName": f"YouTube · {channel_label}",
        "rtmpUrl": rtmp_url,
        "streamKey": stream_key,
        "externalBroadcastId": yt_broadcast_id,
        "externalStreamId": stream_id,
        "watchUrl": watch_url,
        "lifecycleStatus": "ready",
    }


async def sync_youtube_broadcast_transition(
    *,
    institute_id: str,
    destination: Dict[str, Any],
    target_status: str,
) -> Optional[str]:
    """
    Check stream ingestion status and transition a bound YouTube broadcast
    (e.g., to 'live' once streamStatus == 'active', or 'complete' when ending).
    Returns updated lifecycleStatus or None if skipped.
    """
    account_id = destination.get("accountId")
    yt_bid = str(destination.get("externalBroadcastId") or "").strip()
    yt_sid = str(destination.get("externalStreamId") or "").strip()
    if not account_id or not yt_bid:
        return None

    try:
        tok_ctx = await get_valid_google_access_token(institute_id, int(account_id))
    except Exception as exc:
        logger.debug("[YouTube] Token load skipped during transition: %s", exc)
        return None

    headers = {"Authorization": f"Bearer {tok_ctx['accessToken']}"}
    dest_id = int(destination["id"])

    async with httpx.AsyncClient(timeout=12.0) as client:
        b_resp = await client.get(
            "https://www.googleapis.com/youtube/v3/liveBroadcasts",
            params={"part": "status", "id": yt_bid},
            headers=headers,
        )
        if b_resp.status_code != 200:
            return None
        items = (b_resp.json() or {}).get("items") or []
        if not items:
            return None
        curr_life = str(((items[0].get("status") or {}).get("lifeCycleStatus")) or "").lower()

        if target_status == "live":
            if curr_life == "live":
                await exec_sql(
                    "SELECT public.sp_update_destination_external_state(%s::UUID, %s, NULL, NULL, NULL, NULL, NULL, %s, %s, TRUE, NULL, NULL, NULL);",
                    (institute_id, dest_id, "live", "streaming"),
                )
                return "live"
            stream_active = True
            if yt_sid:
                s_resp = await client.get(
                    "https://www.googleapis.com/youtube/v3/liveStreams",
                    params={"part": "status", "id": yt_sid},
                    headers=headers,
                )
                if s_resp.status_code == 200:
                    s_items = (s_resp.json() or {}).get("items") or []
                    if s_items:
                        s_stat = str(((s_items[0].get("status") or {}).get("streamStatus")) or "").lower()
                        stream_active = s_stat == "active"

            if not stream_active:
                await exec_sql(
                    "SELECT public.sp_update_destination_external_state(%s::UUID, %s, NULL, NULL, NULL, NULL, NULL, %s, %s, TRUE, NULL, NULL, NULL);",
                    (institute_id, dest_id, curr_life or "ready", "connecting"),
                )
                return curr_life or "ready"

            if curr_life in ("ready", "testing", "liveStarting"):
                tr = await client.post(
                    "https://www.googleapis.com/youtube/v3/liveBroadcasts/transition",
                    params={"broadcastStatus": "live", "id": yt_bid, "part": "id,status"},
                    headers=headers,
                )
                if tr.status_code == 200:
                    new_life = str(((tr.json() or {}).get("status") or {}).get("lifeCycleStatus") or "live")
                    await exec_sql(
                        "SELECT public.sp_update_destination_external_state(%s::UUID, %s, NULL, NULL, NULL, NULL, NULL, %s, %s, TRUE, NULL, NULL, NULL);",
                        (institute_id, dest_id, new_life, "streaming"),
                    )
                    return new_life
                err = _extract_google_api_error(tr, "Waiting for YouTube stream ingestion")
                await exec_sql(
                    "SELECT public.sp_update_destination_external_state(%s::UUID, %s, NULL, NULL, NULL, NULL, NULL, %s, %s, TRUE, NULL, NULL, %s);",
                    (institute_id, dest_id, curr_life or "ready", "streaming", err),
                )
                return curr_life

        elif target_status == "complete" and curr_life in ("live", "testing", "liveStarting", "testStarting"):
            tr = await client.post(
                "https://www.googleapis.com/youtube/v3/liveBroadcasts/transition",
                params={"broadcastStatus": "complete", "id": yt_bid, "part": "id,status"},
                headers=headers,
            )
            if tr.status_code == 200:
                await exec_sql(
                    "SELECT public.sp_update_destination_external_state(%s::UUID, %s, NULL, NULL, NULL, NULL, NULL, %s, %s, TRUE, NULL, NULL, NULL);",
                    (institute_id, dest_id, "complete", "ready"),
                )
                return "complete"

    return None


async def poll_youtube_metrics_for_broadcast(institute_id: str, broadcast_id: int) -> None:
    """Refresh live concurrent viewer & like telemetry from YouTube for any bound destinations."""
    rows = await exec_sql(
        "SELECT public.sp_get_broadcast_external_destinations(%s::UUID, %s) AS list;",
        (institute_id, broadcast_id),
    )
    dests = (rows[0]["list"] if rows else []) or []
    yt_dests = [
        d for d in dests
        if d.get("isActive") and d.get("accountId") and str(d.get("externalBroadcastId") or "").strip()
    ]
    if not yt_dests:
        return

    for d in yt_dests:
        yt_bid = str(d["externalBroadcastId"]).strip()
        dest_id = int(d["id"])
        account_id = int(d["accountId"])
        try:
            tok_ctx = await get_valid_google_access_token(institute_id, account_id)
            headers = {"Authorization": f"Bearer {tok_ctx['accessToken']}"}
            async with httpx.AsyncClient(timeout=8.0) as client:
                v_resp = await client.get(
                    "https://www.googleapis.com/youtube/v3/videos",
                    params={"part": "liveStreamingDetails,statistics", "id": yt_bid},
                    headers=headers,
                )
                b_resp = await client.get(
                    "https://www.googleapis.com/youtube/v3/liveBroadcasts",
                    params={"part": "status", "id": yt_bid},
                    headers=headers,
                )
            viewers: Optional[int] = None
            likes: Optional[int] = None
            life: Optional[str] = None
            if v_resp.status_code == 200:
                v_items = (v_resp.json() or {}).get("items") or []
                if v_items:
                    lsd = v_items[0].get("liveStreamingDetails") or {}
                    st = v_items[0].get("statistics") or {}
                    if lsd.get("concurrentViewers") is not None:
                        viewers = int(lsd["concurrentViewers"])
                    elif st.get("viewCount") is not None:
                        viewers = int(st["viewCount"])
                    if st.get("likeCount") is not None:
                        likes = int(st["likeCount"])
            if b_resp.status_code == 200:
                b_items = (b_resp.json() or {}).get("items") or []
                if b_items:
                    life = str(((b_items[0].get("status") or {}).get("lifeCycleStatus")) or "")
            if viewers is not None or likes is not None or life:
                sync_st = "streaming" if (life or "").lower() == "live" else None
                await exec_sql(
                    "SELECT public.sp_update_destination_external_state(%s::UUID, %s, NULL, NULL, NULL, NULL, NULL, %s, %s, NULL, %s, %s, NULL);",
                    (institute_id, dest_id, life or None, sync_st, viewers, likes),
                )
        except Exception as exc:
            logger.debug("[YouTube] Metric poll skipped for dest %s: %s", dest_id, exc)
