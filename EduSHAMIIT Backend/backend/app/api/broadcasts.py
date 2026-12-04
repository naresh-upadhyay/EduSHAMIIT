"""
EduSHAMIIT – Enterprise Live Streaming & Broadcast REST API
Provides full multi-platform live streaming orchestration, destinations sync
(YouTube, Facebook, Teams, Zoom, Custom RTMP), stream lifecycle control (Go Live,
Pause, Resume, Stop, End & Save), scheduling, stream health telemetry, past streams,
viewer analytics, encoder settings, and LiveKit Egress/FFmpeg relay integration.
"""
import asyncio
import json
import logging
import uuid
from typing import Any, Dict, List, Optional
from datetime import datetime

import psycopg2
from psycopg2.extras import RealDictCursor
from fastapi import APIRouter, Body, Depends, HTTPException, Query, status
from pydantic import BaseModel, Field

from app.config import settings
from app.middleware.auth import get_current_user, require_school_id

logger = logging.getLogger("broadcasts_api")
router = APIRouter()


def _resolve_institute_int(school_id: str, requested_institute_id: Optional[int] = None, user: Optional[dict] = None) -> int:
    role = str((user or {}).get("role") or "").lower()
    if role == "super_admin" and requested_institute_id is not None:
        return requested_institute_id
    try:
        return (uuid.UUID(str(school_id)).int % 2147483646) + 1
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid school_id for broadcast context")


async def _verify_broadcast_ownership(broadcast_id: int, inst_id: int, user: dict):
    if str(user.get("role") or "").lower() == "super_admin":
        return
    rows = await exec_sql("SELECT institute_id FROM live_broadcasts WHERE id = %s;", (broadcast_id,))
    if not rows:
        raise HTTPException(status_code=404, detail="Broadcast not found")
    if rows[0].get("institute_id") is not None and int(rows[0]["institute_id"]) != int(inst_id):
        raise HTTPException(status_code=403, detail="Access denied: Broadcast belongs to another institute")


async def exec_sql(sql: str, params: tuple = (), fetch: bool = True) -> List[Dict[str, Any]]:
    """Execute SQL query using threadpool with psycopg2 for full async non-blocking compatibility."""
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
            logger.error(f"SQL execution error: {e}")
            raise
        finally:
            conn.close()

    return await asyncio.to_thread(_run)


# Pydantic Schemas
class CreateBroadcastRequest(BaseModel):
    title: str = Field(..., example="Class 10 - Mathematics: Quadratic Equations")
    description: Optional[str] = Field(default="", example="Live class on Quadratic Equations")
    category: str = Field(default="Education")
    privacy: str = Field(default="Public")
    streamQuality: str = Field(default="1080p (Full HD)")
    bitrateMode: str = Field(default="Auto (Recommended)")


class ScheduleBroadcastRequest(BaseModel):
    title: str = Field(..., example="Class 10 - Mathematics")
    description: Optional[str] = Field(default="")
    classSubject: str = Field(default="Class 10 - Mathematics")
    scheduledTime: str = Field(..., example="2026-11-20T10:00:00Z")
    platform: str = Field(default="youtube")
    privacy: str = Field(default="Public")
    quality: str = Field(default="1080p (Full HD)")


class AddDestinationRequest(BaseModel):
    platformKey: str = Field(..., example="youtube")
    name: str = Field(..., example="YouTube Live Main")
    rtmpUrl: str = Field(..., example="rtmp://a.rtmp.youtube.com/live2")
    streamKey: str = Field(..., example="yt_live_key_xxx")


class ToggleDestinationRequest(BaseModel):
    isActive: bool = Field(...)


class UpdateSettingsRequest(BaseModel):
    defaultQuality: str = Field(default="1080p (Full HD)")
    defaultBitrateMode: str = Field(default="Auto (Recommended)")
    defaultPrivacy: str = Field(default="Public")
    defaultCategory: str = Field(default="Education")
    autoRecord: bool = Field(default=True)
    lowLatency: bool = Field(default=True)
    dvrEnabled: bool = Field(default=True)
    chatRelay: bool = Field(default=True)
    customRtmpUrl: str = Field(default="rtmp://live.edushamiit.internal/stream")


@router.get("/overview")
async def get_streaming_overview(
    institute_id: Optional[int] = Query(default=None),
    user=Depends(get_current_user),
    school_id=Depends(require_school_id),
):
    """Fetch complete live streaming overview."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, institute_id, user)
        rows = await exec_sql("SELECT sp_get_streaming_overview(%s) as data;", (eff_inst_id,))
        if not rows or not rows[0].get("data"):
            return {
                "activeBroadcast": None,
                "destinations": [],
                "analyticsPoints": [],
                "scheduledBroadcasts": []
            }
        return rows[0]["data"]
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error fetching streaming overview: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/create")
async def create_broadcast(
    payload: CreateBroadcastRequest,
    institute_id: Optional[int] = Query(default=None),
    user=Depends(get_current_user),
    school_id=Depends(require_school_id),
):
    """Create a new broadcast session."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, institute_id, user)
        rows = await exec_sql(
            "SELECT sp_create_broadcast(%s, %s, %s, %s, %s, %s, %s) as res;",
            (
                payload.title,
                payload.description,
                payload.category,
                payload.privacy,
                payload.streamQuality,
                payload.bitrateMode,
                eff_inst_id,
            )
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error creating broadcast: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id}/start")
async def start_broadcast(broadcast_id: int, user=Depends(get_current_user), school_id=Depends(require_school_id)):
    """Start broadcast (Go Live)."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, None, user)
        await _verify_broadcast_ownership(broadcast_id, eff_inst_id, user)
        rows = await exec_sql("SELECT sp_start_broadcast(%s) as res;", (broadcast_id,))
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error starting broadcast: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id}/pause")
async def pause_broadcast(broadcast_id: int, user=Depends(get_current_user), school_id=Depends(require_school_id)):
    """Pause live broadcast."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, None, user)
        await _verify_broadcast_ownership(broadcast_id, eff_inst_id, user)
        rows = await exec_sql("SELECT sp_pause_broadcast(%s) as res;", (broadcast_id,))
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error pausing broadcast: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id}/resume")
async def resume_broadcast(broadcast_id: int, user=Depends(get_current_user), school_id=Depends(require_school_id)):
    """Resume paused broadcast."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, None, user)
        await _verify_broadcast_ownership(broadcast_id, eff_inst_id, user)
        rows = await exec_sql("SELECT sp_resume_broadcast(%s) as res;", (broadcast_id,))
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error resuming broadcast: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id}/stop")
async def stop_broadcast(broadcast_id: int, user=Depends(get_current_user), school_id=Depends(require_school_id)):
    """Stop live broadcast."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, None, user)
        await _verify_broadcast_ownership(broadcast_id, eff_inst_id, user)
        rows = await exec_sql("SELECT sp_stop_broadcast(%s) as res;", (broadcast_id,))
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error stopping broadcast: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id}/end-and-save")
async def end_and_save_broadcast(broadcast_id: int, user=Depends(get_current_user), school_id=Depends(require_school_id)):
    """End broadcast and persist to recordings catalog."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, None, user)
        await _verify_broadcast_ownership(broadcast_id, eff_inst_id, user)
        rows = await exec_sql("SELECT sp_stop_broadcast(%s) as res;", (broadcast_id,))
        res = rows[0]["res"] if rows else {"success": False}

        # Ensure recording entry is synchronized with live_class_recordings within same institute
        lc_rows = await exec_sql("SELECT id FROM live_classes WHERE school_id = %s::uuid ORDER BY created_at DESC LIMIT 1;", (school_id,))
        lc_id = lc_rows[0]["id"] if lc_rows else None

        if lc_id:
            await exec_sql(
                """
                INSERT INTO live_class_recordings (
                    live_class_id, title, duration, file_size, recording_url,
                    processing_status, views_count
                )
                SELECT 
                    %s,
                    title || ' (Broadcast Recording)',
                    ROUND(COALESCE(current_duration_seconds, 0)),
                    0,
                    recording_url,
                    CASE WHEN recording_url IS NOT NULL THEN 'READY' ELSE 'PROCESSING' END,
                    COALESCE(total_views, 0)
                FROM live_broadcasts WHERE id = %s;
                """,
                (lc_id, broadcast_id),
                fetch=False
            )

        res["savedToRecordings"] = bool(lc_id)
        return res
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error ending and saving broadcast: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/destinations/{destination_id}/toggle")
async def toggle_destination(
    destination_id: int,
    payload: ToggleDestinationRequest,
    user=Depends(get_current_user),
    school_id=Depends(require_school_id),
):
    """Enable or disable streaming to a particular destination."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, None, user)
        if str(user.get("role") or "").lower() != "super_admin":
            dest_rows = await exec_sql(
                "SELECT lb.institute_id FROM broadcast_destinations bd JOIN live_broadcasts lb ON lb.id = bd.broadcast_id WHERE bd.id = %s;",
                (destination_id,),
            )
            if dest_rows and dest_rows[0].get("institute_id") is not None and int(dest_rows[0]["institute_id"]) != int(eff_inst_id):
                raise HTTPException(status_code=403, detail="Access denied: Destination belongs to another institute")
        rows = await exec_sql(
            "SELECT sp_toggle_destination_assignment(%s, %s) as res;",
            (destination_id, payload.isActive)
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error toggling destination: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/{broadcast_id}/destinations")
async def add_destination(
    broadcast_id: int,
    payload: AddDestinationRequest,
    user=Depends(get_current_user),
    school_id=Depends(require_school_id),
):
    """Add a new external platform destination for broadcast."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, None, user)
        await _verify_broadcast_ownership(broadcast_id, eff_inst_id, user)
        rows = await exec_sql(
            "SELECT sp_add_broadcast_destination(%s, %s, %s, %s, %s) as res;",
            (broadcast_id, payload.platformKey, payload.name, payload.rtmpUrl, payload.streamKey)
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error adding destination: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/scheduled")
async def get_scheduled_broadcasts(
    institute_id: Optional[int] = Query(default=None),
    user=Depends(get_current_user),
    school_id=Depends(require_school_id),
):
    """Fetch all upcoming scheduled broadcasts."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, institute_id, user)
        rows = await exec_sql("SELECT sp_get_scheduled_broadcasts(%s) as list;", (eff_inst_id,))
        return rows[0]["list"] if rows else []
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error fetching scheduled broadcasts: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.post("/schedule")
async def schedule_broadcast(
    payload: ScheduleBroadcastRequest,
    institute_id: Optional[int] = Query(default=None),
    user=Depends(get_current_user),
    school_id=Depends(require_school_id),
):
    """Schedule a future live stream broadcast."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, institute_id, user)
        rows = await exec_sql(
            "SELECT sp_schedule_broadcast(%s, %s, %s, %s::timestamptz, %s, %s, %s, %s) as res;",
            (
                payload.title,
                payload.description,
                payload.classSubject,
                payload.scheduledTime,
                payload.platform,
                payload.privacy,
                payload.quality,
                eff_inst_id,
            )
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error scheduling broadcast: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/past")
async def get_past_streams(
    institute_id: Optional[int] = Query(default=None),
    user=Depends(get_current_user),
    school_id=Depends(require_school_id),
):
    """Fetch history of completed past live streams."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, institute_id, user)
        rows = await exec_sql("SELECT sp_get_past_streams(%s) as list;", (eff_inst_id,))
        return rows[0]["list"] if rows else []
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error fetching past streams: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/analytics")
async def get_stream_analytics(
    institute_id: Optional[int] = Query(default=None),
    user=Depends(get_current_user),
    school_id=Depends(require_school_id),
):
    """Fetch aggregated stream analytics, metrics, and platform breakdown."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, institute_id, user)
        rows = await exec_sql("SELECT sp_get_stream_analytics(%s) as data;", (eff_inst_id,))
        return rows[0]["data"] if rows else {}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error fetching stream analytics: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.get("/settings")
async def get_broadcast_settings(
    institute_id: Optional[int] = Query(default=None),
    user=Depends(get_current_user),
    school_id=Depends(require_school_id),
):
    """Fetch institute broadcast configuration."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, institute_id, user)
        rows = await exec_sql("SELECT sp_get_broadcast_settings(%s) as settings;", (eff_inst_id,))
        return rows[0]["settings"] if rows else {}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error fetching broadcast settings: {e}")
        raise HTTPException(status_code=500, detail=str(e))


@router.put("/settings")
async def update_broadcast_settings(
    payload: UpdateSettingsRequest,
    institute_id: Optional[int] = Query(default=None),
    user=Depends(get_current_user),
    school_id=Depends(require_school_id),
):
    """Update institute broadcast configuration."""
    try:
        eff_inst_id = _resolve_institute_int(school_id, institute_id, user)
        rows = await exec_sql(
            "SELECT sp_update_broadcast_settings(%s, %s, %s, %s, %s, %s, %s, %s, %s, %s) as res;",
            (
                payload.defaultQuality,
                payload.defaultBitrateMode,
                payload.defaultPrivacy,
                payload.defaultCategory,
                payload.autoRecord,
                payload.lowLatency,
                payload.dvrEnabled,
                payload.chatRelay,
                payload.customRtmpUrl,
                eff_inst_id,
            )
        )
        return rows[0]["res"] if rows else {"success": False}
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error updating broadcast settings: {e}")
        raise HTTPException(status_code=500, detail=str(e))
