"""
Vehicle Live Dashboard & Transport Fleet Management API
Optimized for high-speed connection-pooled PostgreSQL execution, automated audit tracking (created_by/updated_by/modified_by), and single/multi-tenant security.
"""
from fastapi import APIRouter, Depends, HTTPException, Query, Request, UploadFile, File, Body
from pydantic import BaseModel
from typing import Optional, List, Dict, Any, Tuple
from datetime import datetime, date, timedelta, time, timezone
import base64
import hashlib
import hmac
import json
import uuid
import logging
import asyncio
import math
import httpx

from app.middleware.auth import (require_module_rbac, 
    get_current_user,
    require_any_role,
    get_public_supabase_url,
    resolve_institute_id as _auth_resolve_institute_id,
)
from app.services.db_pool import call_sp
from app.services.supabase_client import get_supabase
import psycopg2
from psycopg2.extras import RealDictCursor
from app.config import settings

logger = logging.getLogger(__name__)
router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("bus_tracking.screen.live_dashboard.view", "bus_tracking.screen.vehicles.view", "bus_tracking.screen.routes.view", "bus_tracking.screen.drivers.view", "driver_portal.screen.dashboard.view", "driver_portal.screen.timetable.view", "academic_student_portal.screen.transport.view"),
        create_keys=("bus_tracking.screen.vehicles.create", "bus_tracking.screen.routes.create", "bus_tracking.screen.drivers.create", "driver_portal.screen.dashboard.view"),
        update_keys=("bus_tracking.screen.vehicles.update", "bus_tracking.screen.routes.update", "bus_tracking.screen.drivers.update", "driver_portal.screen.dashboard.view"),
        delete_keys=("bus_tracking.screen.vehicles.delete", "bus_tracking.screen.routes.delete", "bus_tracking.screen.drivers.delete"),
        block_non_staff_writes=True,
    ))])
async def _broadcast_and_notify_route(
    institute_id: Optional[str],
    route_id: Optional[str],
    event_type: str,
    ws_payload: Optional[Dict[str, Any]] = None,
    notif_title: Optional[str] = None,
    notif_body: Optional[str] = None,
    notif_category: str = "trip_updates",
    severity: str = "normal",
    reference_id: Optional[str] = None,
    actor_id: Optional[str] = None,
    target_student_ids: Optional[List[str]] = None,
):
    if route_id:
        try:
            from app.services.transport_ws import transport_ws_manager
            await transport_ws_manager.broadcast_event(str(route_id), event_type, ws_payload or {})
        except Exception as e:
            logger.debug(f"Transport WS broadcast notice: {e}")

    if not notif_title or not institute_id or not route_id:
        return

    try:
        sid = _safe_uuid(institute_id)
        rid = _safe_uuid(route_id)
        if not sid or not rid:
            return
        clean_targets = None
        if target_student_ids:
            clean_targets = [uid for uid in (_safe_uuid(x) for x in target_student_ids) if uid]
            if not clean_targets:
                return
        await call_sp(
            "fn_fanout_transport_route_notifications",
            "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT, %s::UUID, %s::UUID, %s::UUID[]",
            (
                sid,
                rid,
                notif_title,
                notif_body or notif_title,
                notif_category,
                severity,
                _safe_uuid(reference_id),
                _safe_uuid(actor_id),
                clean_targets,
            ),
        )
    except Exception as e:
        logger.debug(f"Transport notification fanout notice: {e}")

class AssignPassengersToStopRequest(BaseModel):
    route_id: str
    stop_id: str
    passenger_ids: List[str] = []
    student_ids: Optional[List[str]] = None

    def get_ids(self) -> List[str]:
        if self.passenger_ids:
            return self.passenger_ids
        return self.student_ids or []

# Backwards compatible alias
AssignStudentsToStopRequest = AssignPassengersToStopRequest

class UnassignPassengersFromStopRequest(BaseModel):
    passenger_ids: List[str] = []
    student_ids: Optional[List[str]] = None
    stop_id: Optional[str] = None

    def get_ids(self) -> List[str]:
        if self.passenger_ids:
            return self.passenger_ids
        return self.student_ids or []

def _safe_uuid(val: Any) -> Optional[str]:
    if not val:
        return None
    s_val = str(val).strip()
    if not s_val or s_val.lower() in ("none", "null", "undefined"):
        return None
    try:
        return str(uuid.UUID(s_val))
    except Exception:
        return None

async def exec_raw_sql(sql: str, params: tuple = (), fetch: bool = True):
    from app.services.db_pool import exec_sql as _pooled_exec_sql
    rows = await _pooled_exec_sql(sql, params, fetch=fetch)
    return [dict(r) for r in rows] if fetch else []

def get_audit_user_identity(user: Any) -> str:
    if not user:
        return "System"
    if isinstance(user, dict):
        return user.get("full_name") or user.get("name") or user.get("email") or user.get("id") or "Transport Manager"
    return getattr(user, "full_name", None) or getattr(user, "name", None) or getattr(user, "email", None) or getattr(user, "id", "Transport Manager")

def get_audit_user_uuid(user: Any) -> Optional[str]:
    if not user:
        return None
    uid = user.get("id") if isinstance(user, dict) else getattr(user, "id", None)
    return _safe_uuid(uid)

# Explicit (table, column) pairs whose audit column is TEXT rather than UUID FK
TEXT_AUDIT_COLUMNS = {
    ("vehicle_categories", "created_by"),
    ("vehicle_categories", "updated_by"),
    ("transport_route_stops", "created_by"),
}

TABLE_COLUMNS = {
    "drivers": {'aadhar_no', 'address', 'assigned_vehicle_id', 'blood_group', 'created_at', 'created_by', 'date_of_birth', 'driver_code', 'email', 'experience_years', 'id', 'issuing_authority', 'joined_date', 'license_expiry_date', 'license_issue_date', 'license_no', 'license_type', 'name', 'phone', 'photo_url', 'profile_id', 'institute_id', 'status', 'updated_at', 'updated_by'},
    "driver_documents": {'created_at', 'created_by', 'document_no', 'document_type', 'driver_id', 'expiry_date', 'file_name', 'file_size', 'file_url', 'id', 'issued_date', 'issuing_authority', 'institute_id', 'status', 'updated_at', 'updated_by'},
    "driver_performance": {'attendance_score', 'created_at', 'created_by', 'driver_id', 'feedback_score', 'id', 'recent_feedback', 'recent_feedback_date', 'route_adherence_score', 'safety_score', 'institute_id', 'trips_completed', 'updated_at', 'updated_by', 'vehicle_care_score', 'vehicle_id'},
    "driver_violations": {'created_at', 'created_by', 'date_time', 'description', 'driver_id', 'fine_amount', 'id', 'location', 'institute_id', 'severity', 'status', 'updated_at', 'updated_by', 'vehicle_id', 'violation_type'},
    "driver_training": {'certificate_url', 'created_at', 'created_by', 'driver_id', 'end_date', 'end_time', 'id', 'next_due_date', 'provider', 'institute_id', 'start_date', 'start_time', 'status', 'training_program', 'training_type', 'updated_at', 'updated_by'},
    "vehicles": {'bus_number', 'category_id', 'chassis_no', 'color', 'created_at', 'created_by', 'current_lat', 'current_lng', 'delay_minutes', 'driver_id', 'driver_license_no', 'driver_name', 'driver_phone', 'engine_no', 'fuel_type', 'heading', 'id', 'is_visible', 'last_ping_at', 'live_status', 'luggage_capacity', 'make_model', 'model', 'notes', 'odometer_km', 'permit_no', 'puc_no', 'registration_no', 'institute_id', 'seating_capacity', 'speed', 'status', 'students_on_board', 'total_capacity', 'transmission', 'updated_at', 'updated_by', 'vehicle_no', 'vehicle_type', 'year', 'year_of_mfg'},
    "vehicle_categories": {'capacity', 'category_code', 'created_at', 'created_by', 'description', 'fuel_type', 'id', 'luggage_capacity', 'name', 'institute_id', 'status', 'transmission', 'updated_at', 'updated_by'},
    "vehicle_documents": {'created_at', 'created_by', 'document_name', 'document_no', 'document_type', 'document_url', 'expiry_date', 'id', 'issued_date', 'policy_no', 'provider', 'remarks', 'institute_id', 'status', 'updated_at', 'updated_by', 'uploaded_by', 'uploaded_on', 'vehicle_id'},
    "vehicle_insurance_fitness": {'certificate_copy_url', 'created_at', 'created_by', 'days_left', 'fitness_cert_no', 'fitness_expiry', 'fitness_status', 'id', 'insurance_expiry', 'insurance_start', 'insurance_status', 'issuing_authority', 'permit_expiry', 'permit_no', 'policy_no', 'policy_type', 'pollution_cert_no', 'pollution_expiry', 'pollution_status', 'premium_amount', 'provider', 'puc_no', 'institute_id', 'updated_at', 'updated_by', 'vehicle_id'},
    "vehicle_maintenance": {'completion_date', 'cost', 'created_at', 'created_by', 'description', 'id', 'odometer_km', 'institute_id', 'service_date', 'service_type', 'status', 'updated_at', 'updated_by', 'vehicle_id', 'vendor_workshop'},
    "vehicle_fuel_logs": {'created_at', 'created_by', 'filled_at', 'fuel_type', 'id', 'notes', 'odometer_km', 'quantity_liters', 'receipt_no', 'institute_id', 'station_name', 'total_cost', 'updated_at', 'updated_by', 'vehicle_id'},
    "vehicle_live_alerts": {'alert_type', 'created_at', 'created_by', 'id', 'is_resolved', 'latitude', 'longitude', 'message', 'resolved_at', 'resolved_by', 'route_id', 'institute_id', 'severity', 'title', 'trip_id', 'updated_at', 'updated_by'},
    "vehicle_trips": {'actual_end', 'actual_start', 'bus_position_ratio', 'cancellation_reason', 'cancelled_dates', 'created_at', 'created_by', 'current_lat', 'current_lng', 'current_stop_index', 'days', 'delay_minutes', 'distance_km', 'elapsed_seconds', 'end_date', 'end_time', 'id', 'incident_count', 'notes', 'route_id', 'schedule_id', 'schedule_instance_date', 'scheduled_start', 'institute_id', 'start_date', 'start_time', 'status', 'students_count', 'trip_type', 'updated_at', 'updated_by', 'vehicle_id'},
    "gps_devices": {'battery_level', 'created_at', 'created_by', 'current_location', 'device_id', 'expiry_date', 'firmware_version', 'id', 'imei_no', 'installation_date', 'installed_by', 'last_seen', 'model', 'operator', 'institute_id', 'signal_strength_pct', 'sim_no', 'status', 'updated_at', 'updated_by', 'vehicle_id'},
    "transport_routes": {'area_zone', 'assistant_name', 'assistant_phone', 'avg_speed_kmh', 'created_at', 'created_by', 'delay_minutes', 'distance_km', 'driver_id', 'end_time', 'id', 'is_visible', 'latitude', 'live_status', 'longitude', 'next_stop', 'next_stop_eta', 'route_code', 'route_name', 'route_type', 'institute_id', 'start_time', 'status', 'students_on_board', 'updated_at', 'updated_by', 'vehicle_id'},
    "transport_route_stops": {'created_at', 'created_by', 'distance_from_prev_km', 'estimated_arrival', 'id', 'landmark', 'latitude', 'longitude', 'radius_meters', 'route_id', 'institute_id', 'status', 'stop_code', 'stop_name', 'stop_order', 'stop_type', 'travel_time_mins', 'updated_at', 'updated_by'},
    "bus_stops": {'estimated_arrival', 'id', 'is_student_stop', 'latitude', 'longitude', 'route_id', 'institute_id', 'stop_name', 'stop_order'},
    "student_transport": {'assigned_at', 'created_by', 'id', 'route_id', 'institute_id', 'seat_no', 'stop_id', 'student_id', 'transport_route_id', 'transport_stop_id', 'updated_at', 'updated_by'},
    "emergency_contacts": {'created_at', 'created_by', 'icon_type', 'id', 'is_primary', 'phone_number', 'role_name', 'institute_id', 'title', 'updated_at', 'updated_by'},
    "emergency_alerts": {'address', 'alert_type', 'created_at', 'created_by', 'description', 'id', 'latitude', 'longitude', 'resolved_at', 'resolved_by', 'institute_id', 'severity', 'status', 'title', 'updated_at', 'updated_by', 'user_id', 'user_name', 'user_phone', 'user_role'},
    "profiles": {'address', 'avatar_url', 'blood_group', 'created_at', 'date_of_birth', 'email', 'full_name', 'id', 'phone', 'role', 'institute_id', 'status', 'updated_at', 'user_id'}
}

def sanitize_table_data(table_name: str, data: dict) -> dict:
    if table_name in TABLE_COLUMNS:
        return {k: v for k, v in data.items() if k in TABLE_COLUMNS[table_name]}
    return data

def apply_audit_fields(data: dict, user: Any, is_create: bool = True, table_name: Optional[str] = None) -> dict:
    now_iso = datetime.now(timezone.utc).isoformat()
    created_val = get_audit_user_identity(user) if (table_name, "created_by") in TEXT_AUDIT_COLUMNS else get_audit_user_uuid(user)
    updated_val = get_audit_user_identity(user) if (table_name, "updated_by") in TEXT_AUDIT_COLUMNS else get_audit_user_uuid(user)

    if table_name and table_name in TABLE_COLUMNS:
        cols = TABLE_COLUMNS[table_name]
        if "created_by" in cols and is_create and not data.get("created_by"):
            if created_val is not None:
                data["created_by"] = created_val
            else:
                data.pop("created_by", None)
        if "updated_by" in cols and not data.get("updated_by"):
            if updated_val is not None:
                data["updated_by"] = updated_val
            else:
                data.pop("updated_by", None)
        if "updated_at" in cols:
            data["updated_at"] = now_iso
        data = sanitize_table_data(table_name, data)
    else:
        if is_create and not data.get("created_by") and created_val is not None:
            data["created_by"] = created_val
        if not data.get("updated_by") and updated_val is not None:
            data["updated_by"] = updated_val
        data["updated_at"] = now_iso

    return data


def _resolve_institute_id(user, payload=None, query_institute_id=None):
    explicit = query_institute_id or (payload.get("institute_id") if isinstance(payload, dict) else None)
    return _auth_resolve_institute_id(user, explicit_institute_id=explicit)


async def _resolve_effective_institute_id(user, payload=None, query_institute_id=None) -> str:
    """Resolve strict single-institute institute_id, falling back ONLY for platform super_admins with no home institute."""
    try:
        return _resolve_institute_id(user, payload=payload, query_institute_id=query_institute_id)
    except HTTPException as exc:
        if exc.status_code == 400 and "Institute (institute_id) is required" in str(exc.detail):
            default_sid = await call_sp("fn_transport_default_institute_id", "", ())
            if default_sid:
                return str(default_sid)
        raise


from app.middleware.auth import require_permission

require_transport_admin = require_permission(
    "bus_tracking.screen.live_dashboard.view",
    "bus_tracking.screen.vehicles.view",
    "bus_tracking.screen.drivers.view",
    "bus_tracking.screen.routes.view",
)
require_driver_or_admin = require_permission(
    "driver_portal.screen.dashboard.view",
    "driver_portal.screen.timetable.view",
    "bus_tracking.screen.live_dashboard.view",
    "bus_tracking.screen.routes.view",
)


def _calculate_duration_mins(start_time_str: Optional[str], end_time_str: Optional[str]) -> int:
    if not start_time_str or not end_time_str:
        return 0
    try:
        def parse_to_mins(t_str):
            t_str = str(t_str).strip()
            if "AM" in t_str.upper() or "PM" in t_str.upper():
                from datetime import datetime
                dt = datetime.strptime(t_str.upper(), "%I:%M:%S %p" if t_str.count(":") > 1 else "%I:%M %p")
                return dt.hour * 60 + dt.minute
            parts = [int(p) for p in t_str.split(":")[:2]]
            return parts[0] * 60 + parts[1]

        start_m = parse_to_mins(start_time_str)
        end_m = parse_to_mins(end_time_str)
        diff = end_m - start_m
        if diff < 0:
            diff += 24 * 60
        return diff
    except Exception:
        return 0


# ──────────────────────────────────────────────
# Dashboard Summary
# ──────────────────────────────────────────────

@router.get("/dashboard/summary")
async def vehicle_dashboard_summary(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    """Returns aggregated KPIs for the Vehicle Live Dashboard using pooled PostgreSQL stored procedure."""
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    summary = await call_sp("get_vehicle_dashboard_summary", "%s::UUID", (target_institute,))
    return {"success": True, "data": summary or {}}


@router.post("/diagnostics")
async def save_diagnostics(payload: dict, user=Depends(require_driver_or_admin)):
    logger.debug("Transport frontend diagnostics from %s: %s", get_audit_user_identity(user), payload)
    return {"success": True}


async def _compute_summary_manually(institute_id: Optional[str]):
    """Superfast pooled SQL aggregation for summary metrics."""
    v_sql = """
        SELECT 
            COUNT(*) as total_vehicles,
            COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'on_route' THEN 1 ELSE 0 END), 0) as on_route,
            COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'at_institute' THEN 1 ELSE 0 END), 0) as at_institute,
            COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'returning' THEN 1 ELSE 0 END), 0) as returning,
            COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'delayed' OR COALESCE(delay_minutes, 0) > 5 THEN 1 ELSE 0 END), 0) as delayed,
            COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) IN ('offline', '') THEN 1 ELSE 0 END), 0) as offline,
            COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) IN ('idle', 'paused', 'maintenance') THEN 1 ELSE 0 END), 0) as idle,
            COALESCE(SUM(COALESCE(students_on_board, 0)), 0) as students_on_board
        FROM vehicles
        WHERE (%s IS NULL OR institute_id::text = %s);
    """
    v_rows = await exec_raw_sql(v_sql, (institute_id, institute_id), fetch=True)
    v_res = v_rows[0] if v_rows else {}

    t_sql = """
        SELECT 
            COALESCE(SUM(CASE WHEN LOWER(status) IN ('in_progress', 'paused') THEN 1 ELSE 0 END), 0) as active_trips,
            COALESCE(SUM(CASE WHEN LOWER(status) = 'completed'
                AND DATE(COALESCE(actual_end, updated_at, created_at) AT TIME ZONE 'Asia/Kolkata') = DATE(NOW() AT TIME ZONE 'Asia/Kolkata')
                THEN 1 ELSE 0 END), 0) as completed_trips_today
        FROM vehicle_trips
        WHERE (%s IS NULL OR institute_id::text = %s);
    """
    t_rows = await exec_raw_sql(t_sql, (institute_id, institute_id), fetch=True)
    t_res = t_rows[0] if t_rows else {}

    a_sql = """
        SELECT 
            COALESCE(SUM(CASE WHEN LOWER(severity) = 'critical' THEN 1 ELSE 0 END), 0) as critical_alerts,
            COALESCE(SUM(CASE WHEN LOWER(severity) = 'warning' THEN 1 ELSE 0 END), 0) as warning_alerts
        FROM vehicle_live_alerts
        WHERE (is_resolved = False OR is_resolved IS NULL) AND (%s IS NULL OR institute_id::text = %s);
    """
    a_rows = await exec_raw_sql(a_sql, (institute_id, institute_id), fetch=True)
    a_res = a_rows[0] if a_rows else {}

    return {
        "total_vehicles": int(v_res.get("total_vehicles") or 0),
        "on_route": int(v_res.get("on_route") or 0),
        "at_institute": int(v_res.get("at_institute") or 0),
        "returning": int(v_res.get("returning") or 0),
        "delayed": int(v_res.get("delayed") or 0),
        "offline": int(v_res.get("offline") or 0),
        "idle": int(v_res.get("idle") or 0),
        "students_on_board": int(v_res.get("students_on_board") or 0),
        "active_trips": int(t_res.get("active_trips") or 0),
        "completed_trips_today": int(t_res.get("completed_trips_today") or 0),
        "critical_alerts": int(a_res.get("critical_alerts") or 0),
        "warning_alerts": int(a_res.get("warning_alerts") or 0),
    }


def _enrich_vehicle_dict(v: dict) -> dict:
    if not isinstance(v, dict):
        return v
    notes = v.get("notes")
    if notes and isinstance(notes, str) and notes.startswith("{"):
        try:
            extra = json.loads(notes)
            if isinstance(extra, dict):
                for k, val in extra.items():
                    if v.get(k) is None:
                        v[k] = val
        except Exception:
            pass
    if v.get("registration_no") is None and v.get("vehicle_no"):
        v["registration_no"] = v["vehicle_no"]
    if v.get("bus_number") is None and v.get("vehicle_no"):
        v["bus_number"] = v["vehicle_no"]
    if v.get("total_capacity") is None and v.get("seating_capacity") is not None:
        v["total_capacity"] = v["seating_capacity"]
    if v.get("model") is None and v.get("make_model"):
        v["model"] = v["make_model"]
    if v.get("year_of_mfg") is None and v.get("year") is not None:
        v["year_of_mfg"] = v["year"]
    if not v.get("live_status"):
        v["live_status"] = "offline"
    return v


def _norm_sort_dir(sort_dir: Optional[str], sort_order: Optional[str], default: str = "ASC") -> str:
    """Normalize client sort direction from either sort_dir or sort_order."""
    raw = (sort_dir or sort_order or default or "ASC").strip().upper()
    return "DESC" if raw == "DESC" else "ASC"


# ──────────────────────────────────────────────
# Vehicles
# ──────────────────────────────────────────────

@router.get("/vehicles")
async def list_vehicles(
    institute_id: Optional[str] = Query(None),
    live_status: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=500),
    sort_by: str = Query("bus_number"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    """List vehicles with category specs, assigned driver/route info, and latest GPS telemetry via SP."""
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    vehicles = await call_sp(
        "fn_transport_list_vehicles",
        "%s::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT",
        (target_institute, live_status, search, sort_by or "bus_number", _norm_sort_dir(sort_dir, sort_order, "ASC")),
    ) or []
    vehicles = [_enrich_vehicle_dict(v) for v in vehicles]

    total = len(vehicles)
    start = (page - 1) * page_size
    end = start + page_size
    paged_vehicles = vehicles[start:end]

    return {
        "success": True,
        "data": paged_vehicles,
        "pagination": {
            "total": total,
            "page": page,
            "page_size": page_size,
            "total_pages": max(1, (total + page_size - 1) // page_size),
        },
    }


@router.get("/vehicles/{vehicle_id}")
async def get_vehicle(vehicle_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    vid = _safe_uuid(vehicle_id)
    if not vid:
        raise HTTPException(status_code=400, detail="Invalid vehicle_id")
    detail = await call_sp("fn_transport_get_vehicle_detail", "%s::UUID, %s::UUID", (target_institute, vid))
    if not detail or not detail.get("vehicle"):
        raise HTTPException(status_code=404, detail="Vehicle not found")
    return {
        "success": True,
        "data": {
            "vehicle": detail.get("vehicle"),
            "location_history": detail.get("locations", []),
            "recent_trips": detail.get("trips", []),
            "active_alerts": detail.get("alerts", []),
        },
    }


@router.put("/vehicles/{vehicle_id}")
async def update_vehicle(vehicle_id: str, payload: dict, user=Depends(require_transport_admin)):
    """Update vehicle metadata and live status via stored procedure."""
    target_institute = await _resolve_effective_institute_id(user, payload)
    vid = _safe_uuid(vehicle_id)
    if not vid:
        raise HTTPException(status_code=400, detail="Invalid vehicle_id")
    actor_id = get_audit_user_uuid(user)
    try:
        updated = await call_sp(
            "fn_transport_update_vehicle",
            "%s::UUID, %s::UUID, %s::UUID, %s::JSONB",
            (target_institute, vid, actor_id, json.dumps(payload)),
        )
        return {"success": True, "message": "Vehicle updated successfully", "data": _enrich_vehicle_dict(updated or {})}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_driver_sp_error(exc)


@router.post("/vehicles")
async def create_vehicle(payload: dict, user=Depends(require_transport_admin)):
    """Create a new vehicle via stored procedure with validation and audit tracking."""
    institute_id = await _resolve_effective_institute_id(user, payload)
    actor_id = get_audit_user_uuid(user)
    try:
        created = await call_sp(
            "fn_transport_create_vehicle",
            "%s::UUID, %s::UUID, %s::JSONB",
            (institute_id, actor_id, json.dumps(payload)),
        )
        return {"success": True, "data": _enrich_vehicle_dict(created or {})}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_driver_sp_error(exc)


@router.delete("/vehicles/{vehicle_id}")
async def delete_vehicle(vehicle_id: str, user=Depends(require_transport_admin)):
    """Delete a vehicle safely via stored procedure after checking active trips and unlinking routes/drivers."""
    target_institute = await _resolve_effective_institute_id(user)
    vid = _safe_uuid(vehicle_id)
    if not vid:
        raise HTTPException(status_code=400, detail="Invalid vehicle_id")
    res = await call_sp("fn_transport_delete_vehicle", "%s::UUID, %s::UUID", (target_institute, vid))
    if isinstance(res, dict) and not res.get("success", True):
        raise HTTPException(status_code=400, detail=res.get("message", "Cannot delete vehicle"))
    return res or {"success": True, "message": "Vehicle deleted successfully"}


@router.post("/vehicles/{vehicle_id}/location")
async def update_vehicle_location(vehicle_id: str, payload: dict, user=Depends(require_driver_or_admin)):
    """Push a new GPS location point for a vehicle into vehicle_location_logs and update live state."""
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    if payload.get("latitude") is None or payload.get("longitude") is None:
        raise HTTPException(status_code=400, detail="latitude and longitude required")

    v_q = sb.table("vehicles").select("institute_id").eq("id", vehicle_id)
    if target_institute:
        v_q = v_q.eq("institute_id", target_institute)
    v_data = (await v_q.maybe_single().aexecute()).data
    if not v_data:
        raise HTTPException(status_code=404, detail="Vehicle not found")

    now_iso = datetime.now(timezone.utc).isoformat()
    log_data = {
        "id": str(uuid.uuid4()),
        "institute_id": v_data["institute_id"],
        "vehicle_id": vehicle_id,
        "route_id": _safe_uuid(payload.get("route_id")),
        "trip_id": _safe_uuid(payload.get("trip_id")),
        "latitude": float(payload["latitude"]),
        "longitude": float(payload["longitude"]),
        "speed": payload.get("speed"),
        "heading": payload.get("heading"),
        "eta_minutes": payload.get("eta_minutes"),
        "accuracy_m": payload.get("accuracy_m"),
        "engine_on": payload.get("engine_on", True),
        "odometer_km": payload.get("odometer_km"),
        "altitude_m": payload.get("altitude_m"),
        "signal_strength": payload.get("signal_strength", "good"),
        "recorded_at": now_iso,
    }
    await sb.table("vehicle_location_logs").insert(log_data).aexecute()

    veh_upd = {
        "current_lat": float(payload["latitude"]),
        "current_lng": float(payload["longitude"]),
        "last_ping_at": now_iso,
        "updated_at": now_iso,
    }
    if payload.get("speed") is not None:
        veh_upd["speed"] = payload.get("speed")
    if payload.get("heading") is not None:
        veh_upd["heading"] = payload.get("heading")
    if payload.get("live_status"):
        veh_upd["live_status"] = payload["live_status"]
    if payload.get("students_on_board") is not None:
        veh_upd["students_on_board"] = payload.get("students_on_board")
    if payload.get("delay_minutes") is not None:
        veh_upd["delay_minutes"] = payload.get("delay_minutes")

    await sb.table("vehicles").update(veh_upd).eq("id", vehicle_id).aexecute()

    return {"success": True, "message": "Location updated", "data": log_data}


# ──────────────────────────────────────────────
# Trips
# ──────────────────────────────────────────────

@router.get("/drivers/leaves")
async def list_driver_leaves(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    """Fetch driver leave applications scoped to the institute."""
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    sb = get_supabase()
    drivers = await exec_sql(
        """
        SELECT d.id::text AS id,
               d.profile_id::text AS profile_id,
               COALESCE(p.full_name, d.driver_code) AS name,
               d.driver_code
        FROM public.drivers d
        LEFT JOIN public.profiles p ON p.id = d.profile_id
        WHERE (%s::uuid IS NULL OR d.institute_id = %s::uuid)
        """,
        (target_institute, target_institute),
    ) or []
    prof_to_driver = {}
    for d in drivers:
        if d.get("id"):
            prof_to_driver[str(d["id"])] = d
        if d.get("profile_id"):
            prof_to_driver[str(d["profile_id"])] = d

    lq = sb.table("leave_applications").select("*").in_("status", ["approved", "pending"])
    if target_institute:
        lq = lq.eq("institute_id", target_institute)
    leaves_res = await lq.aexecute()
    leaves = leaves_res.data or []

    result = []
    for l in leaves:
        app_id = str(l.get("applicant_id"))
        if app_id in prof_to_driver:
            driver_info = prof_to_driver[app_id]
            result.append({
                "id": l.get("id"),
                "driver_id": driver_info["id"],
                "driver_name": driver_info.get("name"),
                "driver_code": driver_info.get("driver_code"),
                "start_date": str(l.get("start_date"))[:10],
                "end_date": str(l.get("end_date"))[:10],
                "leave_type": l.get("leave_type"),
                "reason": l.get("reason"),
                "status": l.get("status")
            })

    return {"success": True, "data": result}


@router.put("/drivers/leaves/{leave_id}/decide")
async def decide_driver_leave(
    leave_id: str,
    body: Optional[Dict[str, Any]] = None,
    institute_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    """Approve or reject a driver leave application via fn_process_leave_action."""
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    action = str((body or {}).get("action") or (body or {}).get("status") or "").strip().lower()
    if action in ("approved", "approve"):
        action = "approve"
    elif action in ("rejected", "reject"):
        action = "reject"
    else:
        raise HTTPException(status_code=400, detail="Valid action ('approve' or 'reject') is required")
    remarks = str((body or {}).get("reason") or (body or {}).get("remarks") or "").strip()
    if action == "reject" and not remarks:
        raise HTTPException(status_code=400, detail="Rejection reason is mandatory")
    allow_self = bool(user.get("is_system_root") or user.get("is_platform_owner") or str(user.get("role") or "").lower() in ("owner", "super_admin"))
    from app.services.db_pool import call_sp
    res = await call_sp(
        "fn_process_leave_action",
        "%s::UUID, %s::UUID, %s, %s::UUID, %s, %s::BOOLEAN",
        (target_institute, leave_id, action, user.get("id"), remarks or "Processed by Transport Admin", allow_self),
    ) or {}
    if isinstance(res, dict) and not res.get("success", True):
        raise HTTPException(status_code=400, detail=res.get("message") or "Failed to decide driver leave")
    return {"success": True, "data": res}


@router.get("/trips")
async def list_trips(
    institute_id: Optional[str] = Query(None),
    route_id: Optional[str] = Query(None),
    trip_date: Optional[str] = Query(None),
    today: bool = Query(False),
    status: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(100, ge=1, le=500),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    parsed_trip_date = None
    if trip_date:
        try:
            parsed_trip_date = str(date.fromisoformat(str(trip_date)[:10]))
        except Exception:
            parsed_trip_date = None
    res = await call_sp(
        "fn_transport_list_trips_filtered",
        "%s::UUID, %s::UUID, %s::TEXT, %s::BOOLEAN, %s::DATE, %s::TEXT, %s::TEXT, %s::INT, %s::INT",
        (
            target_institute,
            _safe_uuid(route_id),
            status,
            bool(today and not parsed_trip_date),
            parsed_trip_date,
            sort_by or "created_at",
            _norm_sort_dir(sort_dir, sort_order, "DESC"),
            page,
            page_size,
        ),
    ) or {}
    if isinstance(res, str):
        res = json.loads(res)
    paginated = res.get("items") or []
    total = int(res.get("total") or 0)
    return {
        "success": True,
        "data": {
            "trips": paginated,
            "total": total,
            "page": page,
            "page_size": page_size,
            "total_pages": max(1, (total + page_size - 1) // page_size),
        },
    }


@router.post("/trips")
async def create_trip(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    route_id = _safe_uuid(payload.get("route_id"))
    driver_id = _safe_uuid(payload.get("driver_id"))
    vehicle_id = _safe_uuid(payload.get("vehicle_id"))
    institute_id = await _resolve_effective_institute_id(user, payload)

    if route_id and not vehicle_id:
        r_res = await sb.table("transport_routes").select("vehicle_id, driver_id").eq("id", route_id).maybe_single().aexecute()
        if r_res and r_res.data:
            vehicle_id = _safe_uuid(r_res.data.get("vehicle_id"))
            driver_id = driver_id or _safe_uuid(r_res.data.get("driver_id"))

    trip_id = str(uuid.uuid4())
    data = {
        "id": trip_id,
        "institute_id": institute_id,
        "route_id": route_id,
        "vehicle_id": vehicle_id,
        "driver_id": driver_id,
        "trip_type": (payload.get("trip_type") or "pickup").lower(),
        "status": (payload.get("status") or "scheduled").lower(),
        "scheduled_start": (payload.get("scheduled_start") or datetime.now(timezone.utc).isoformat())[:19],
        "start_time": payload.get("start_time", "06:30 AM"),
        "end_time": payload.get("end_time", "09:30 AM"),
        "start_date": payload.get("start_date", datetime.now(timezone.utc).isoformat()[:10]),
        "students_count": int(payload.get("students_count") or 0),
        "notes": payload.get("notes", ""),
    }
    data = apply_audit_fields(data, user, is_create=True, table_name="vehicle_trips")

    try:
        res = await sb.table("vehicle_trips").insert(data).aexecute()
        ret_data = res.data[0] if res.data else data
    except Exception as e:
        logger.error(f"[CREATE_TRIP] Error: {e}")
        raise HTTPException(status_code=400, detail=f"Failed to create trip: {str(e)}")

    return {"success": True, "data": ret_data}


@router.put("/trips/{trip_id}")
async def update_trip(trip_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    sb = get_supabase()
    allowed = {
        "route_id", "vehicle_id", "driver_id", "status", "trip_type", "scheduled_start", "actual_start", "actual_end",
        "students_count", "distance_km", "delay_minutes", "incident_count", "notes",
        "start_date", "end_date", "start_time", "end_time", "cancellation_reason"
    }
    data = {k: v for k, v in payload.items() if k in allowed}
    if not data:
        raise HTTPException(status_code=400, detail="No valid fields provided")

    for uuid_field in ["driver_id", "vehicle_id", "route_id"]:
        if uuid_field in data:
            data[uuid_field] = _safe_uuid(data[uuid_field])

    if "status" in data and isinstance(data["status"], str):
        data["status"] = data["status"].lower()
        if data["status"] == "ongoing":
            data["status"] = "in_progress"
    if "trip_type" in data and isinstance(data["trip_type"], str):
        data["trip_type"] = data["trip_type"].lower()

    data = apply_audit_fields(data, user, is_create=False, table_name="vehicle_trips")
    try:
        q = sb.table("vehicle_trips").update(data).eq("id", trip_id)
        if target_institute:
            q = q.eq("institute_id", target_institute)
        await q.aexecute()
    except Exception as e:
        logger.error(f"[UPDATE_TRIP] Error: {e}")
        raise HTTPException(status_code=400, detail=f"Failed to update trip: {str(e)}")

    return {"success": True, "message": "Trip updated"}


# ──────────────────────────────────────────────
# Alerts
# ──────────────────────────────────────────────

@router.get("/alerts")
async def list_alerts(
    institute_id: Optional[str] = Query(None),
    route_id: Optional[str] = Query(None),
    severity: Optional[str] = Query(None),
    is_resolved: Optional[bool] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    alerts = await call_sp(
        "fn_transport_list_alerts",
        "%s::UUID, %s::UUID, %s::TEXT, %s::BOOLEAN, %s::TEXT, %s::TEXT",
        (target_institute, _safe_uuid(route_id), severity, is_resolved, sort_by or "created_at", _norm_sort_dir(sort_dir, sort_order, "DESC")),
    ) or []

    total = len(alerts)
    start = (page - 1) * page_size
    paginated = alerts[start: start + page_size]
    return {
        "success": True,
        "data": {
            "alerts": paginated,
            "total": total,
            "page": page,
            "page_size": page_size,
            "total_pages": max(1, (total + page_size - 1) // page_size),
        },
    }


@router.post("/alerts")
async def create_alert(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    if not payload.get("title") or not payload.get("alert_type"):
        raise HTTPException(status_code=400, detail="title and alert_type required")

    institute_id = await _resolve_effective_institute_id(user, payload)
    data = {
        "id": str(uuid.uuid4()),
        "institute_id": institute_id,
        "route_id": _safe_uuid(payload.get("route_id")),
        "trip_id": _safe_uuid(payload.get("trip_id")),
        "alert_type": payload["alert_type"],
        "severity": payload.get("severity", "info"),
        "title": payload["title"],
        "message": payload.get("message"),
        "latitude": payload.get("latitude"),
        "longitude": payload.get("longitude"),
        "is_resolved": False,
    }
    data = apply_audit_fields(data, user, is_create=True, table_name="vehicle_live_alerts")
    res = await sb.table("vehicle_live_alerts").insert(data).aexecute()
    return {"success": True, "data": res.data[0] if res.data else data}


@router.put("/alerts/{alert_id}/resolve")
async def resolve_alert(alert_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    user_name = get_audit_user_identity(user)
    update_payload = {
        "is_resolved": True,
        "resolved_at": datetime.now(timezone.utc).isoformat(),
        "resolved_by": payload.get("resolved_by") or user_name,
    }
    update_payload = apply_audit_fields(update_payload, user, is_create=False, table_name="vehicle_live_alerts")
    q = sb.table("vehicle_live_alerts").update(update_payload).eq("id", alert_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Alert resolved"}


@router.delete("/alerts/{alert_id}")
async def delete_alert(alert_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    q = sb.table("vehicle_live_alerts").delete().eq("id", alert_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Alert deleted"}


# ──────────────────────────────────────────────
# Live Location History
# ──────────────────────────────────────────────

@router.get("/vehicles/{vehicle_id}/locations")
async def vehicle_location_history(
    vehicle_id: str,
    limit: int = Query(50, ge=1, le=200),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    try:
        q = sb.table("vehicle_location_logs").select("*").eq("vehicle_id", vehicle_id)
        if target_institute:
            q = q.eq("institute_id", target_institute)
        locs = (await q.order("recorded_at", ascending=False).limit(limit).aexecute()).data or []
    except Exception as e:
        logger.warning(f"Error fetching vehicle location history: {e}")
        locs = []
    return {"success": True, "data": locs}


# ──────────────────────────────────────────────
# Top Delayed Vehicles
# ──────────────────────────────────────────────

@router.get("/top-delayed")
async def top_delayed_vehicles(
    institute_id: Optional[str] = Query(None),
    limit: int = Query(5, ge=1, le=20),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    enriched = await call_sp("fn_transport_top_delayed", "%s::UUID, %s::INT", (target_institute, limit)) or []
    return {"success": True, "data": enriched}


# ──────────────────────────────────────────────
# Vehicle Categories
# ──────────────────────────────────────────────

@router.get("/categories")
async def list_categories(
    institute_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    sort_by: str = Query("name"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    cats = await call_sp(
        "fn_transport_list_categories",
        "%s::UUID, %s::TEXT, %s::TEXT, %s::TEXT",
        (target_institute, status, sort_by or "name", _norm_sort_dir(sort_dir, sort_order, "ASC")),
    ) or []
    for c in cats:
        c.setdefault("vehicle_count", c.get("total_vehicles", 0))
    return {"success": True, "data": cats}


@router.post("/categories")
async def create_category(payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    actor = get_audit_user_identity(user)
    res = await call_sp(
        "fn_transport_create_category",
        "%s::UUID, %s::TEXT, %s::JSONB",
        (target_institute, actor, json.dumps(payload)),
    ) or {"success": False, "message": "Failed to create category"}
    if not res.get("success"):
        raise HTTPException(status_code=400, detail=res.get("message") or "Failed to create category")
    return res


@router.put("/categories/{cat_id}")
async def update_category(cat_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    cat_uuid = _safe_uuid(cat_id)
    if not cat_uuid:
        raise HTTPException(status_code=400, detail="Invalid category ID")
    actor = get_audit_user_identity(user)
    res = await call_sp(
        "fn_transport_update_category",
        "%s::UUID, %s::TEXT, %s::UUID, %s::JSONB",
        (target_institute, actor, cat_uuid, json.dumps(payload)),
    ) or {"success": False, "message": "Failed to update category"}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("http_status") or 400), detail=res.get("message") or "Update failed")
    return res


@router.delete("/categories/{cat_id}")
async def delete_category(cat_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    cat_uuid = _safe_uuid(cat_id)
    if not cat_uuid:
        raise HTTPException(status_code=400, detail="Invalid category ID")
    res = await call_sp(
        "fn_transport_delete_category",
        "%s::UUID, %s::UUID",
        (target_institute, cat_uuid),
    ) or {"success": False, "message": "Failed to delete category"}
    if not res.get("success"):
        raise HTTPException(
            status_code=int(res.get("http_status") or 400),
            detail=res.get("message") or "Cannot delete category",
        )
    return res


# ──────────────────────────────────────────────
# Vehicle Maintenance & Fuel Logs
# ──────────────────────────────────────────────

@router.get("/maintenance")
async def list_vehicle_maintenance(
    institute_id: Optional[str] = Query(None),
    vehicle_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    sort_by: str = Query("service_date"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    data = await call_sp(
        "fn_transport_list_maintenance",
        "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT",
        (target_institute, _safe_uuid(vehicle_id), status, sort_by or "service_date", _norm_sort_dir(sort_dir, sort_order, "DESC")),
    ) or []
    return {"success": True, "data": data}


@router.post("/maintenance")
async def create_vehicle_maintenance(payload: dict, user=Depends(require_transport_admin)):
    m_id = str(uuid.uuid4())
    v_id = _safe_uuid(payload.get("vehicle_id"))
    s_id = await _resolve_effective_institute_id(user, payload)
    s_type = payload.get("service_type") or "Routine Maintenance"
    v_vendor = payload.get("vendor_workshop") or payload.get("vendor") or "Authorized Workshop"
    s_date = payload.get("service_date") or datetime.utcnow().strftime("%Y-%m-%d")
    c_date = payload.get("completion_date") or None
    cost = float(payload.get("cost") or 0.0)
    odo = int(payload.get("odometer_km") or 0)
    status = payload.get("status") or "Completed"
    desc = payload.get("description") or payload.get("details")

    data = apply_audit_fields({
        "id": m_id,
        "vehicle_id": v_id,
        "institute_id": s_id,
        "service_type": s_type,
        "vendor_workshop": v_vendor,
        "service_date": s_date,
        "completion_date": c_date,
        "cost": cost,
        "odometer_km": odo,
        "status": status,
        "description": desc,
    }, user, is_create=True, table_name="vehicle_maintenance")

    now_iso = datetime.now(timezone.utc).isoformat()
    sql = """
        INSERT INTO vehicle_maintenance
        (id, vehicle_id, institute_id, service_type, vendor_workshop, service_date, completion_date, cost, odometer_km, status, description, created_by, updated_by, created_at, updated_at)
        VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
        RETURNING *;
    """
    params = (m_id, v_id, s_id, s_type, v_vendor, s_date, c_date, cost, odo, status, desc, data.get("created_by"), data.get("updated_by"), now_iso, now_iso)
    rows = await exec_raw_sql(sql, params, fetch=True)
    return {"success": True, "data": rows[0] if rows else data}


@router.put("/maintenance/{maint_id}")
async def update_vehicle_maintenance(maint_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    clean_data = apply_audit_fields(dict(payload), user, is_create=False, table_name="vehicle_maintenance")
    set_clauses = []
    params = []
    allowed_cols = ["service_type", "vendor_workshop", "service_date", "completion_date", "cost", "odometer_km", "status", "description", "updated_at", "updated_by"]
    for k in allowed_cols:
        if k in clean_data:
            set_clauses.append(f"{k} = %s")
            params.append(clean_data[k])

    if set_clauses:
        params.append(maint_id)
        where_institute = ""
        if target_institute:
            where_institute = " AND institute_id::text = %s"
            params.append(target_institute)
        sql = f"UPDATE vehicle_maintenance SET {', '.join(set_clauses)} WHERE id::text = %s{where_institute} RETURNING *;"
        rows = await exec_raw_sql(sql, tuple(params), fetch=True)
        return {"success": True, "data": rows[0] if rows else {}, "message": "Maintenance record updated"}

    return {"success": True, "message": "Maintenance record updated"}


@router.delete("/maintenance/{maint_id}")
async def delete_vehicle_maintenance(maint_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    if target_institute:
        await exec_raw_sql("DELETE FROM vehicle_maintenance WHERE id::text = %s AND institute_id::text = %s;", (maint_id, target_institute), fetch=False)
    else:
        await exec_raw_sql("DELETE FROM vehicle_maintenance WHERE id::text = %s;", (maint_id,), fetch=False)
    return {"success": True, "message": "Maintenance record deleted"}


@router.get("/fuel-logs")
async def list_fuel_logs(
    institute_id: Optional[str] = Query(None),
    vehicle_id: Optional[str] = Query(None),
    sort_by: str = Query("filled_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    data = await call_sp(
        "fn_transport_list_fuel_logs",
        "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT",
        (target_institute, _safe_uuid(vehicle_id), sort_by or "filled_at", _norm_sort_dir(sort_dir, sort_order, "DESC")),
    ) or []
    return {"success": True, "data": data}


@router.post("/fuel-logs")
async def create_fuel_log(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    v_id = _safe_uuid(payload.get("vehicle_id"))
    if not v_id:
        raise HTTPException(status_code=400, detail="Valid vehicle_id required")
    data = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "institute_id": await _resolve_effective_institute_id(user, payload),
        "vehicle_id": v_id,
        "fuel_type": payload.get("fuel_type") or "Diesel",
        "quantity_liters": float(payload.get("quantity_liters") or 0),
        "total_cost": float(payload.get("total_cost") or 0),
        "odometer_km": int(payload.get("odometer_km") or 0),
        "filled_at": payload.get("filled_at") or date.today().isoformat(),
        "station_name": payload.get("station_name"),
        "receipt_no": payload.get("receipt_no"),
        "notes": payload.get("notes"),
    }, user, is_create=True, table_name="vehicle_fuel_logs")
    res = await sb.table("vehicle_fuel_logs").insert(data).aexecute()
    return {"success": True, "data": res.data[0] if res.data else data}


@router.delete("/fuel-logs/{log_id}")
async def delete_fuel_log(log_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    q = sb.table("vehicle_fuel_logs").delete().eq("id", log_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Fuel log deleted"}


@router.get("/fleet/bootstrap")
async def get_fleet_bootstrap(
    institute_id: Optional[str] = Query(None),
    veh_sort_by: str = Query("bus_number"),
    veh_sort_dir: str = Query("ASC"),
    cat_sort_by: str = Query("name"),
    cat_sort_dir: str = Query("ASC"),
    doc_sort_by: str = Query("expiry_date"),
    doc_sort_dir: str = Query("ASC"),
    user=Depends(require_transport_admin),
):
    """Unified 1-call Fleet Management bootstrap replacing 7+ parallel GET requests on mount."""
    import asyncio
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    ov_r, fuel_r, alert_r, veh_r, cat_r, doc_r, drv_r = await asyncio.gather(
        get_fleet_overview_stats(institute_id=target_institute, user=user),
        list_fuel_logs(institute_id=target_institute, vehicle_id=None, sort_by="filled_at", sort_dir=None, sort_order=None, user=user),
        list_alerts(institute_id=target_institute, route_id=None, severity=None, is_resolved=False, page=1, page_size=10, sort_by="created_at", sort_dir=None, sort_order=None, user=user),
        list_vehicles(institute_id=target_institute, live_status=None, search=None, page=1, page_size=100, sort_by=veh_sort_by, sort_dir=veh_sort_dir, sort_order=None, user=user),
        list_categories(institute_id=target_institute, status=None, sort_by=cat_sort_by, sort_dir=cat_sort_dir, sort_order=None, user=user),
        list_documents(institute_id=target_institute, vehicle_id=None, document_type=None, status=None, sort_by=doc_sort_by, sort_dir=doc_sort_dir, sort_order=None, user=user),
        list_drivers(institute_id=target_institute, status=None, sort_by="name", sort_dir="ASC", sort_order=None, user=user),
        return_exceptions=True,
    )
    return {
        "success": True,
        "data": {
            "overview_stats": ov_r.get("data", {}) if isinstance(ov_r, dict) else {},
            "fuel_logs": fuel_r.get("data", []) if isinstance(fuel_r, dict) else [],
            "alerts": alert_r.get("data", {}) if isinstance(alert_r, dict) else {},
            "vehicles": veh_r.get("data", {}) if isinstance(veh_r, dict) else {},
            "categories": cat_r.get("data", []) if isinstance(cat_r, dict) else [],
            "documents": doc_r.get("data", []) if isinstance(doc_r, dict) else [],
            "drivers": drv_r.get("data", []) if isinstance(drv_r, dict) else [],
        },
    }


@router.get("/routes/bootstrap")
async def get_routes_bootstrap(
    institute_id: Optional[str] = Query(None),
    sort_by: str = Query("route_code"),
    sort_dir: str = Query("ASC"),
    user=Depends(require_transport_admin),
):
    """Unified 1-call Route Management lookup bootstrap (routes + vehicles + drivers)."""
    import asyncio
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    rt_r, veh_r, drv_r = await asyncio.gather(
        list_routes(institute_id=target_institute, status=None, area=None, search=None, sort_by=sort_by, sort_dir=sort_dir, sort_order=None, user=user),
        list_vehicles(institute_id=target_institute, live_status=None, search=None, page=1, page_size=100, sort_by="bus_number", sort_dir="ASC", sort_order=None, user=user),
        list_drivers(institute_id=target_institute, status=None, sort_by="name", sort_dir="ASC", sort_order=None, user=user),
        return_exceptions=True,
    )
    return {
        "success": True,
        "data": {
            "routes": rt_r.get("data", []) if isinstance(rt_r, dict) else [],
            "vehicles": veh_r.get("data", {}) if isinstance(veh_r, dict) else {},
            "drivers": drv_r.get("data", []) if isinstance(drv_r, dict) else [],
        },
    }


@router.get("/driver/bootstrap")
async def get_driver_bootstrap(user=Depends(require_driver_or_admin)):
    """Unified 1-call Driver Dashboard bootstrap (routes + timetable)."""
    import asyncio
    rt_r, tt_r = await asyncio.gather(
        list_driver_routes(user=user),
        get_driver_timetable(schedule_date=None, route_filter=None, view_mode="Day", user=user),
        return_exceptions=True,
    )
    return {
        "success": True,
        "data": {
            "routes": rt_r.get("data", []) if isinstance(rt_r, dict) else [],
            "timetable": tt_r.get("data", {}) if isinstance(tt_r, dict) else {},
        },
    }


@router.get("/fleet/overview-stats")
async def get_fleet_overview_stats(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    """Real aggregated metrics for Fleet Management Overview tab via PostgreSQL stored procedure."""
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    data = await call_sp("fn_transport_get_fleet_overview_stats", "%s::UUID", (target_institute,)) or {}
    return {"success": True, "data": data}


# ──────────────────────────────────────────────
# Vehicle Documents
# ──────────────────────────────────────────────

@router.post("/documents/upload")
async def upload_vehicle_document_file(
    file: UploadFile = File(...),
    user=Depends(require_transport_admin),
):
    """Upload a vehicle document file to Supabase Storage documents bucket."""
    import httpx
    file_bytes = await file.read()
    if len(file_bytes) == 0:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(file_bytes) > 20 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="File too large (max 20 MB)")

    safe_name = file.filename or "document"
    extension = safe_name.rsplit(".", 1)[-1].lower() if "." in safe_name else "bin"
    doc_id = str(uuid.uuid4())

    storage_path = f"vehicle/{doc_id}.{extension}"
    supabase_url = settings.SUPABASE_URL.rstrip("/")
    storage_url = f"{supabase_url}/storage/v1/object/documents/{storage_path}"
    headers = {
        "apikey": settings.SUPABASE_SERVICE_ROLE_KEY,
        "Authorization": f"Bearer {settings.SUPABASE_SERVICE_ROLE_KEY}",
        "Content-Type": file.content_type or "application/octet-stream",
        "x-upsert": "true",
    }

    try:
        async with httpx.AsyncClient(timeout=30.0) as client:
            upload_response = await client.post(storage_url, headers=headers, content=file_bytes)
        if upload_response.status_code not in (200, 201):
            raise HTTPException(status_code=500, detail=f"Storage upload failed: {upload_response.text}")
    except Exception as e:
        if isinstance(e, HTTPException):
            raise e
        raise HTTPException(status_code=500, detail=f"Storage upload request failed: {str(e)}")

    public_url_base = get_public_supabase_url(supabase_url)
    file_url = f"{public_url_base}/storage/v1/object/public/documents/{storage_path}"
    return {"success": True, "data": {"url": file_url}}


@router.get("/documents")
async def list_documents(
    institute_id: Optional[str] = Query(None),
    vehicle_id: Optional[str] = Query(None),
    document_type: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    sort_by: str = Query("expiry_date"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    docs = await call_sp(
        "fn_transport_list_documents",
        "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT",
        (target_institute, _safe_uuid(vehicle_id), document_type, status, sort_by or "expiry_date", _norm_sort_dir(sort_dir, sort_order, "ASC")),
    ) or []
    return {"success": True, "data": docs}


@router.post("/documents")
async def create_document(payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    user_uuid = _safe_uuid(user.get("id"))
    actor = get_audit_user_identity(user)
    res = await call_sp(
        "fn_transport_create_document",
        "%s::UUID, %s::UUID, %s::TEXT, %s::JSONB",
        (target_institute, user_uuid, actor, json.dumps(payload)),
    ) or {"success": False, "message": "Failed to create document"}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("http_status") or 400), detail=res.get("message") or "Failed to create document")
    return res


@router.put("/documents/{doc_id}")
async def update_document(doc_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    doc_uuid = _safe_uuid(doc_id)
    if not doc_uuid:
        raise HTTPException(status_code=400, detail="Invalid document ID")
    user_uuid = _safe_uuid(user.get("id"))
    res = await call_sp(
        "fn_transport_update_document",
        "%s::UUID, %s::UUID, %s::UUID, %s::JSONB",
        (target_institute, user_uuid, doc_uuid, json.dumps(payload)),
    ) or {"success": False, "message": "Failed to update document"}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("http_status") or 400), detail=res.get("message") or "Failed to update document")
    return res


@router.delete("/documents/{doc_id}")
async def delete_document(doc_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    doc_uuid = _safe_uuid(doc_id)
    if not doc_uuid:
        raise HTTPException(status_code=400, detail="Invalid document ID")
    res = await call_sp(
        "fn_transport_delete_document",
        "%s::UUID, %s::UUID",
        (target_institute, doc_uuid),
    ) or {"success": False, "message": "Failed to delete document"}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("http_status") or 400), detail=res.get("message") or "Failed to delete document")
    return res


# ──────────────────────────────────────────────
# Vehicle Insurance & Fitness
# ──────────────────────────────────────────────

@router.get("/insurance-fitness")
async def list_insurance_fitness(
    institute_id: Optional[str] = Query(None),
    vehicle_id: Optional[str] = Query(None),
    sort_by: str = Query("insurance_expiry"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    records = await call_sp(
        "fn_transport_list_insurance_fitness",
        "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT",
        (target_institute, _safe_uuid(vehicle_id), sort_by or "insurance_expiry", _norm_sort_dir(sort_dir, sort_order, "ASC")),
    ) or []
    return {"success": True, "data": records}


@router.post("/insurance-fitness")
async def create_insurance_fitness(payload: dict, user=Depends(require_transport_admin)):
    if not payload.get("vehicle_id"):
        raise HTTPException(status_code=422, detail="vehicle_id is required")
    sb = get_supabase()
    data = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "institute_id": await _resolve_effective_institute_id(user, payload),
        "vehicle_id": payload["vehicle_id"],
        "policy_no": payload.get("policy_no"),
        "provider": payload.get("provider"),
        "insurance_start": payload.get("insurance_start"),
        "insurance_expiry": payload.get("insurance_expiry"),
        "insurance_status": payload.get("insurance_status", "Valid"),
        "fitness_cert_no": payload.get("fitness_cert_no"),
        "fitness_expiry": payload.get("fitness_expiry"),
        "fitness_status": payload.get("fitness_status", "Valid"),
        "pollution_cert_no": payload.get("pollution_cert_no"),
        "pollution_expiry": payload.get("pollution_expiry"),
        "pollution_status": payload.get("pollution_status", "Valid"),
        "puc_no": payload.get("puc_no"),
        "permit_no": payload.get("permit_no"),
        "permit_expiry": payload.get("permit_expiry"),
    }, user, is_create=True, table_name="vehicle_insurance_fitness")
    res = await sb.table("vehicle_insurance_fitness").insert(data).aexecute()
    return {"success": True, "data": res.data[0] if res.data else data}


@router.put("/insurance-fitness/{inf_id}")
async def update_insurance_fitness(inf_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    sb = get_supabase()
    allowed = {
        "policy_no", "provider", "insurance_start", "insurance_expiry", "insurance_status",
        "fitness_cert_no", "fitness_expiry", "fitness_status", "pollution_cert_no",
        "pollution_expiry", "pollution_status", "puc_no", "permit_no", "permit_expiry"
    }
    data = {k: v for k, v in payload.items() if k in allowed}
    data = apply_audit_fields(data, user, is_create=False, table_name="vehicle_insurance_fitness")
    q = sb.table("vehicle_insurance_fitness").update(data).eq("id", inf_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Insurance/Fitness details updated"}


@router.delete("/insurance-fitness/{inf_id}")
async def delete_insurance_fitness(inf_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    q = sb.table("vehicle_insurance_fitness").delete().eq("id", inf_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Insurance/Fitness details deleted"}


# ──────────────────────────────────────────────
# GPS Devices
# ──────────────────────────────────────────────

@router.get("/gps-devices")
async def list_gps_devices(
    institute_id: Optional[str] = Query(None),
    vehicle_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    devices = await call_sp(
        "fn_transport_list_gps_devices",
        "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT",
        (target_institute, _safe_uuid(vehicle_id), status, sort_by or "created_at", _norm_sort_dir(sort_dir, sort_order, "DESC")),
    ) or []
    return {"success": True, "data": devices}


@router.post("/gps-devices")
async def create_gps_device(payload: dict, user=Depends(require_transport_admin)):
    if not payload.get("device_id"):
        raise HTTPException(status_code=422, detail="device_id is required")
    sb = get_supabase()
    data = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "institute_id": await _resolve_effective_institute_id(user, payload),
        "device_id": payload["device_id"],
        "model": payload.get("model"),
        "sim_no": payload.get("sim_no"),
        "operator": payload.get("operator"),
        "status": payload.get("status", "Active"),
        "installation_date": payload.get("installation_date"),
        "vehicle_id": _safe_uuid(payload.get("vehicle_id")),
        "imei_no": payload.get("imei_no"),
        "battery_level": payload.get("battery_level"),
        "signal_strength_pct": payload.get("signal_strength_pct"),
        "firmware_version": payload.get("firmware_version"),
        "expiry_date": payload.get("expiry_date"),
        "installed_by": get_audit_user_identity(user),
        "current_location": payload.get("current_location"),
    }, user, is_create=True, table_name="gps_devices")
    res = await sb.table("gps_devices").insert(data).aexecute()
    return {"success": True, "data": res.data[0] if res.data else data}


@router.put("/gps-devices/{gps_id}")
async def update_gps_device(gps_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    sb = get_supabase()
    allowed = {
        "device_id", "model", "sim_no", "operator", "status", "installation_date", "vehicle_id",
        "imei_no", "battery_level", "signal_strength_pct", "firmware_version", "expiry_date",
        "installed_by", "current_location"
    }
    data = {k: v for k, v in payload.items() if k in allowed}
    if "vehicle_id" in data:
        data["vehicle_id"] = _safe_uuid(data["vehicle_id"])
    data = apply_audit_fields(data, user, is_create=False, table_name="gps_devices")
    q = sb.table("gps_devices").update(data).eq("id", gps_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "GPS Device updated"}


@router.delete("/gps-devices/{gps_id}")
async def delete_gps_device(gps_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    q = sb.table("gps_devices").delete().eq("id", gps_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "GPS Device deleted"}


# ──────────────────────────────────────────────
# Drivers
# ──────────────────────────────────────────────

@router.get("/drivers")
async def list_drivers(
    institute_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    sort_by: str = Query("name"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    drivers = await call_sp(
        "fn_transport_list_drivers",
        "%s::UUID, %s::TEXT, %s::TEXT, %s::TEXT",
        (target_institute, status, sort_by or "name", _norm_sort_dir(sort_dir, sort_order, "ASC")),
    ) or []
    return {"success": True, "data": drivers}


def _raise_driver_sp_error(exc: Exception):
    pgcode = getattr(exc, "pgcode", None)
    diag = getattr(exc, "diag", None)
    primary_msg = getattr(diag, "message_primary", None) if diag else None
    msg = (primary_msg or str(exc).splitlines()[0] or "Invalid driver details").strip()
    if msg.startswith("ERROR:"):
        msg = msg[len("ERROR:"):].strip()
    if pgcode == "P0002" or "not found" in msg.lower():
        raise HTTPException(status_code=404, detail=msg)
    if pgcode in ("22023", "23505", "22P02", "23503", "23514", "P0001") or primary_msg:
        raise HTTPException(status_code=400, detail=msg)
    logger.exception(f"Unexpected driver operation error: {exc}")
    raise HTTPException(status_code=500, detail="Unexpected error while saving driver details")


@router.post("/drivers")
async def create_driver(payload: dict, user=Depends(require_transport_admin)):
    institute_id = await _resolve_effective_institute_id(user, payload)
    actor_id = get_audit_user_uuid(user)
    if not payload.get("name") or not payload.get("phone") or not payload.get("license_no"):
        raise HTTPException(status_code=400, detail="Full Name, Phone Number, and License Number are required")
    try:
        res_driver = await call_sp(
            "fn_transport_create_driver",
            "%s::UUID, %s::UUID, %s::JSONB",
            (institute_id, actor_id, json.dumps(payload)),
        )
        return {"success": True, "data": res_driver}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_driver_sp_error(exc)


@router.put("/drivers/{driver_id}")
async def update_driver(driver_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    driver_uuid = _safe_uuid(driver_id)
    if not driver_uuid:
        raise HTTPException(status_code=400, detail="Invalid driver ID")
    actor_id = get_audit_user_uuid(user)
    try:
        res_driver = await call_sp(
            "fn_transport_update_driver",
            "%s::UUID, %s::UUID, %s::UUID, %s::JSONB",
            (target_institute, driver_uuid, actor_id, json.dumps(payload)),
        )
        return {"success": True, "message": "Driver updated", "data": res_driver}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_driver_sp_error(exc)


@router.delete("/drivers/{driver_id}")
async def delete_driver(driver_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    driver_uuid = _safe_uuid(driver_id)
    if not driver_uuid:
        raise HTTPException(status_code=400, detail="Invalid driver ID")
    actor_id = get_audit_user_uuid(user)
    try:
        await call_sp(
            "fn_transport_delete_driver",
            "%s::UUID, %s::UUID, %s::UUID",
            (target_institute, driver_uuid, actor_id),
        )
        return {"success": True, "message": "Driver deleted"}
    except HTTPException:
        raise
    except Exception as exc:
        _raise_driver_sp_error(exc)


# ──────────────────────────────────────────────
# Driver Documents
# ──────────────────────────────────────────────

@router.get("/drivers/documents")
async def list_driver_documents(
    institute_id: Optional[str] = Query(None),
    driver_id: Optional[str] = Query(None),
    document_type: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    sort_by: str = Query("expiry_date"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    data = await call_sp(
        "fn_transport_list_driver_documents",
        "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT",
        (target_institute, _safe_uuid(driver_id), document_type, status, sort_by or "expiry_date", _norm_sort_dir(sort_dir, sort_order, "ASC")),
    ) or []
    return {"success": True, "data": data}


@router.post("/drivers/documents")
async def create_driver_document(payload: dict, user=Depends(require_transport_admin)):
    missing = [k for k in ("driver_id", "document_type", "document_no") if not payload.get(k)]
    if missing:
        raise HTTPException(status_code=422, detail=f"Missing required fields: {', '.join(missing)}")
    sb = get_supabase()
    data = {
      "id": str(uuid.uuid4()),
      "institute_id": await _resolve_effective_institute_id(user, payload),
      "driver_id": payload["driver_id"],
      "document_type": payload["document_type"],
      "document_no": payload["document_no"],
      "issued_date": payload.get("issued_date"),
      "expiry_date": payload.get("expiry_date"),
      "status": payload.get("status", "Valid"),
      "file_url": payload.get("file_url"),
      "file_name": payload.get("file_name"),
      "file_size": payload.get("file_size"),
      "issuing_authority": payload.get("issuing_authority"),
    }
    data = apply_audit_fields(data, user, is_create=True, table_name="driver_documents")
    res = await sb.table("driver_documents").insert(data).aexecute()
    return {"success": True, "data": res.data[0] if res.data else data}


@router.put("/drivers/documents/{doc_id}")
async def update_driver_document(doc_id: str, payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    allowed = {
      "driver_id", "document_type", "document_no", "issued_date", "expiry_date", 
      "status", "file_url", "file_name", "file_size", "issuing_authority"
    }
    data = {k: v for k, v in payload.items() if k in allowed}
    data = apply_audit_fields(data, user, is_create=False, table_name="driver_documents")
    await sb.table("driver_documents").update(data).eq("id", doc_id).aexecute()
    return {"success": True, "message": "Document updated"}


@router.delete("/drivers/documents/{doc_id}")
async def delete_driver_document(doc_id: str, user=Depends(require_transport_admin)):
    sb = get_supabase()
    await sb.table("driver_documents").delete().eq("id", doc_id).aexecute()
    return {"success": True, "message": "Document deleted"}


# ──────────────────────────────────────────────
# Driver Performance
# ──────────────────────────────────────────────

@router.get("/drivers/performance")
async def list_driver_performance(
    institute_id: Optional[str] = Query(None),
    driver_id: Optional[str] = Query(None),
    sort_by: str = Query("updated_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    records = await call_sp(
        "fn_transport_list_driver_performance",
        "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT",
        (target_institute, _safe_uuid(driver_id), sort_by or "updated_at", _norm_sort_dir(sort_dir, sort_order, "DESC")),
    ) or []
    return {"success": True, "data": records}


@router.post("/drivers/performance")
async def create_driver_performance(payload: dict, user=Depends(require_transport_admin)):
    if not payload.get("driver_id"):
        raise HTTPException(status_code=422, detail="driver_id is required")
    sb = get_supabase()
    driver_id = payload["driver_id"]
    vehicle_id = _safe_uuid(payload.get("vehicle_id"))
    institute_id = await _resolve_effective_institute_id(user, payload)

    existing = await sb.table("driver_performance").select("id").eq("driver_id", driver_id).maybe_single().aexecute()

    data = {
        "institute_id": institute_id,
        "driver_id": driver_id,
        "vehicle_id": vehicle_id,
        "attendance_score": float(payload.get("attendance_score") or 4.5),
        "safety_score": float(payload.get("safety_score") or 4.5),
        "route_adherence_score": float(payload.get("route_adherence_score") or 4.5),
        "vehicle_care_score": float(payload.get("vehicle_care_score") or 4.5),
        "feedback_score": float(payload.get("feedback_score") or 4.5),
        "trips_completed": int(payload.get("trips_completed") or 0),
        "recent_feedback": payload.get("recent_feedback") if payload.get("recent_feedback") is not None else payload.get("remarks"),
        "recent_feedback_date": datetime.utcnow().strftime("%Y-%m-%d"),
    }

    if existing and existing.data and existing.data.get("id"):
        perf_id = existing.data["id"]
        data = apply_audit_fields(data, user, is_create=False, table_name="driver_performance")
        await sb.table("driver_performance").update(data).eq("id", perf_id).aexecute()
        return {"success": True, "data": {"id": perf_id, **data}}
    else:
        data["id"] = str(uuid.uuid4())
        data = apply_audit_fields(data, user, is_create=True, table_name="driver_performance")
        res = await sb.table("driver_performance").insert(data).aexecute()
        return {"success": True, "data": res.data[0] if res.data else data}


@router.put("/drivers/performance/{perf_id}")
async def update_driver_performance(perf_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    sb = get_supabase()
    allowed = {
        "driver_id", "vehicle_id", "attendance_score", "safety_score", "route_adherence_score",
        "vehicle_care_score", "feedback_score", "trips_completed", "recent_feedback",
        "recent_feedback_date"
    }
    data = {k: v for k, v in payload.items() if k in allowed}
    if "remarks" in payload and "recent_feedback" not in data:
        data["recent_feedback"] = payload["remarks"]
    if "vehicle_id" in data:
        data["vehicle_id"] = _safe_uuid(data["vehicle_id"])

    data = apply_audit_fields(data, user, is_create=False, table_name="driver_performance")
    q = sb.table("driver_performance").update(data).eq("id", perf_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Performance record updated"}


@router.delete("/drivers/performance/{perf_id}")
async def delete_driver_performance(perf_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    q = sb.table("driver_performance").delete().eq("id", perf_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Performance record deleted"}


@router.get("/drivers/performance/summary")
async def get_driver_performance_summary(
    institute_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    summary = await call_sp(
        "fn_transport_driver_performance_summary",
        "%s::UUID",
        (target_institute,),
    ) or {
        "average_score": 0.0,
        "excellent_count": 0,
        "good_count": 0,
        "needs_improvement_count": 0,
        "poor_count": 0,
        "total_count": 0,
    }
    return {"success": True, "data": summary}


@router.delete("/trips/{trip_id}")
async def delete_trip(
    trip_id: str,
    target_date: Optional[str] = Query(None),
    reason: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    cancel_reason = reason or "Cancelled by user"

    tq = sb.table("vehicle_trips").select("*").eq("id", trip_id)
    if target_institute:
        tq = tq.eq("institute_id", target_institute)
    trip_res = await tq.maybe_single().aexecute()
    if not trip_res or not trip_res.data:
        raise HTTPException(status_code=404, detail="Trip not found")
    trip = trip_res.data

    existing_notes = trip.get("notes") or ""
    cancellation_note = f"Cancelled ({target_date}): {cancel_reason}" if target_date else f"Cancelled: {cancel_reason}"
    new_notes = f"{existing_notes} | {cancellation_note}".strip(" |") if existing_notes else cancellation_note

    existing_cancelled_dates = trip.get("cancelled_dates") or []
    if isinstance(existing_cancelled_dates, str):
        cleaned = existing_cancelled_dates.replace("{", "").replace("}", "").replace('"', "")
        existing_cancelled_dates = [x.strip() for x in cleaned.split(",") if x.strip()]
    elif not isinstance(existing_cancelled_dates, list):
        existing_cancelled_dates = []

    if target_date and target_date not in existing_cancelled_dates:
        existing_cancelled_dates.append(target_date)

    update_payload = {
        "cancellation_reason": cancel_reason,
        "cancelled_dates": existing_cancelled_dates,
        "notes": new_notes,
    }
    is_single_day = target_date and trip.get("start_date") == target_date and (not trip.get("end_date") or trip.get("end_date") == target_date)
    if not target_date or is_single_day:
        update_payload["status"] = "cancelled"

    update_payload = apply_audit_fields(update_payload, user, is_create=False, table_name="vehicle_trips")
    await sb.table("vehicle_trips").update(update_payload).eq("id", trip_id).aexecute()

    return {"success": True, "message": f"Trip marked as cancelled ({cancel_reason})"}


# ──────────────────────────────────────────────
# Driver Training & Violations
# ──────────────────────────────────────────────

@router.get("/drivers/training")
async def list_driver_training(
    institute_id: Optional[str] = Query(None),
    driver_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    sort_by: str = Query("start_date"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    data = await call_sp(
        "fn_transport_list_driver_training",
        "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT",
        (target_institute, _safe_uuid(driver_id), status, sort_by or "start_date", _norm_sort_dir(sort_dir, sort_order, "DESC")),
    ) or []
    return {"success": True, "data": data}


@router.post("/drivers/training")
async def create_driver_training(payload: dict, user=Depends(require_transport_admin)):
    missing = [k for k in ("driver_id", "training_program", "training_type", "provider", "start_date") if not payload.get(k)]
    if missing:
        raise HTTPException(status_code=422, detail=f"Missing required fields: {', '.join(missing)}")
    sb = get_supabase()
    data = {
      "id": str(uuid.uuid4()),
      "institute_id": await _resolve_effective_institute_id(user, payload),
      "driver_id": payload["driver_id"],
      "training_program": payload["training_program"],
      "training_type": payload["training_type"],
      "provider": payload["provider"],
      "start_date": payload["start_date"],
      "end_date": payload.get("end_date"),
      "status": payload.get("status", "In Progress"),
      "certificate_url": payload.get("certificate_url"),
      "next_due_date": payload.get("next_due_date"),
      "start_time": payload.get("start_time", "09:00 AM"),
      "end_time": payload.get("end_time", "05:00 PM"),
    }
    data = apply_audit_fields(data, user, is_create=True, table_name="driver_training")
    res = await sb.table("driver_training").insert(data).aexecute()
    return {"success": True, "data": res.data[0] if res.data else data}


@router.put("/drivers/training/{training_id}")
async def update_driver_training(training_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    sb = get_supabase()
    allowed = {
      "driver_id", "training_program", "training_type", "provider", "start_date", 
      "end_date", "status", "certificate_url", "next_due_date",
      "start_time", "end_time"
    }
    data = {k: v for k, v in payload.items() if k in allowed}
    data = apply_audit_fields(data, user, is_create=False, table_name="driver_training")
    q = sb.table("driver_training").update(data).eq("id", training_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Training updated"}


@router.delete("/drivers/training/{training_id}")
async def delete_driver_training(training_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    q = sb.table("driver_training").delete().eq("id", training_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Training deleted"}


@router.get("/drivers/violations")
async def list_driver_violations(
    institute_id: Optional[str] = Query(None),
    driver_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    severity: Optional[str] = Query(None),
    sort_by: str = Query("date_time"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    records = await call_sp(
        "fn_transport_list_driver_violations",
        "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT",
        (target_institute, _safe_uuid(driver_id), status, severity, sort_by or "date_time", _norm_sort_dir(sort_dir, sort_order, "DESC")),
    ) or []
    return {"success": True, "data": records}


@router.post("/drivers/violations")
async def create_driver_violation(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    if not payload.get("driver_id") or not payload.get("violation_type"):
        raise HTTPException(status_code=400, detail="driver_id and violation_type are required")
    data = {
      "id": str(uuid.uuid4()),
      "institute_id": await _resolve_effective_institute_id(user, payload),
      "driver_id": payload["driver_id"],
      "violation_type": payload["violation_type"],
      "description": payload.get("description"),
      "date_time": payload.get("date_time") or datetime.now(timezone.utc).isoformat(),
      "location": payload.get("location"),
      "vehicle_id": _safe_uuid(payload.get("vehicle_id")),
      "severity": payload.get("severity", "Medium"),
      "status": payload.get("status", "Pending"),
      "fine_amount": float(payload.get("fine_amount") or 0.0),
    }
    data = apply_audit_fields(data, user, is_create=True, table_name="driver_violations")
    res = await sb.table("driver_violations").insert(data).aexecute()
    return {"success": True, "data": res.data[0] if res.data else data}


@router.put("/drivers/violations/{violation_id}")
async def update_driver_violation(violation_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    sb = get_supabase()
    allowed = {
      "driver_id", "violation_type", "description", "date_time", "location", 
      "vehicle_id", "severity", "status", "fine_amount"
    }
    data = {k: v for k, v in payload.items() if k in allowed}
    if "vehicle_id" in data:
        data["vehicle_id"] = _safe_uuid(data["vehicle_id"])
    data = apply_audit_fields(data, user, is_create=False, table_name="driver_violations")
    q = sb.table("driver_violations").update(data).eq("id", violation_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Violation updated"}


@router.delete("/drivers/violations/{violation_id}")
async def delete_driver_violation(violation_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    q = sb.table("driver_violations").delete().eq("id", violation_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Violation deleted"}
# ──────────────────────────────────────────────
# OSRM Directions Telemetry Helper & Endpoints
# ──────────────────────────────────────────────

def calculate_haversine_distance_km(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Calculate Haversine distance in km between two lat/lon points, multiplied by 1.3 road factor."""
    R = 6371.0
    dlat = math.radians(lat2 - lat1)
    dlon = math.radians(lon2 - lon1)
    a = math.sin(dlat / 2.0)**2 + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(dlon / 2.0)**2
    c = 2.0 * math.atan2(math.sqrt(a), math.sqrt(1.0 - a))
    straight_distance = R * c
    return round(straight_distance * 1.3, 2)


async def fetch_osrm_route_telemetry(stops_coords: List[Tuple[float, float]], avg_speed_kmh: float = 30.0) -> Tuple[List[dict], List[List[float]]]:
    """
    Fetch leg distances, durations, and road geometry coordinates from OSRM driving directions API.
    stops_coords: List of (lat, lon) tuples in sequence order.
    Returns (legs, geometry_points) where geometry_points is a list of [lat, lon] road polyline points.
    """
    num_stops = len(stops_coords)
    if num_stops < 2:
        return [], []

    legs = []
    geometry_points = []
    coords_str = ";".join([f"{lon},{lat}" for lat, lon in stops_coords])
    osrm_url = f"https://router.project-osrm.org/route/v1/driving/{coords_str}?overview=full&geometries=geojson"

    try:
        async with httpx.AsyncClient(timeout=5.0) as client:
            resp = await client.get(osrm_url)
            if resp.status_code == 200:
                data = resp.json()
                if data.get("code") == "Ok" and data.get("routes"):
                    route_obj = data["routes"][0]
                    route_legs = route_obj.get("legs", [])
                    for leg in route_legs:
                        dist_km = round(leg.get("distance", 0) / 1000.0, 2)
                        dur_min = round((dist_km / max(avg_speed_kmh, 5.0)) * 60.0, 1)
                        legs.append({"distance_km": dist_km, "duration_min": dur_min})
                    
                    geo_coords = route_obj.get("geometry", {}).get("coordinates", [])
                    geometry_points = [[float(pt[1]), float(pt[0])] for pt in geo_coords]
                    
                    if len(legs) == num_stops - 1:
                        return legs, geometry_points
    except Exception as e:
        print(f"OSRM API call failed or timed out, using Haversine fallback: {e}", flush=True)

    fallback_legs = []
    for i in range(num_stops - 1):
        lat1, lon1 = stops_coords[i]
        lat2, lon2 = stops_coords[i+1]
        dist_km = calculate_haversine_distance_km(lat1, lon1, lat2, lon2)
        dur_min = round((dist_km / max(avg_speed_kmh, 5.0)) * 60.0, 1)
        fallback_legs.append({"distance_km": dist_km, "duration_min": dur_min})

    fallback_geometry = [[lat, lon] for lat, lon in stops_coords]
    return fallback_legs, fallback_geometry


async def recalculate_route_telemetry(route_id: str, institute_id: Optional[str] = None, start_time_str: Optional[str] = None, avg_speed: Optional[float] = None) -> dict:
    """
    Recalculate route total distance, leg distances between stops, stop arrival times, and route end time.
    """
    sb = get_supabase()
    
    try:
        route_res = await sb.table("transport_routes").select("*").eq("id", route_id).single().aexecute()
        route = route_res.data
    except Exception:
        route = None

    if not route:
        return {}

    start_time_val = start_time_str or route.get("start_time") or "06:30:00"
    speed_val = float(avg_speed or route.get("avg_speed_kmh") or 30.0)

    stops_res = await sb.table("transport_route_stops").select("*").eq("route_id", route_id).neq("status", "Deleted").order("stop_order").aexecute()
    stops = stops_res.data or []

    if not stops:
        return {"route_id": route_id, "distance_km": 0.0, "end_time": start_time_val, "stops": [], "geometry": []}

    coords = []
    for s in stops:
        lat = float(s.get("latitude") or 0.0)
        lon = float(s.get("longitude") or 0.0)
        coords.append((lat, lon))

    legs, geometry_points = await fetch_osrm_route_telemetry(coords, avg_speed_kmh=speed_val)

    def _parse_time_mins(t_str: str) -> int:
        try:
            parts = str(t_str).strip().split(":")
            h = int(parts[0])
            m = int(parts[1])
            return h * 60 + m
        except Exception:
            return 6 * 60 + 30

    def _format_mins_to_time(total_mins: int) -> str:
        h = (total_mins // 60) % 24
        m = total_mins % 60
        return f"{h:02d}:{m:02d}:00"

    current_mins = _parse_time_mins(start_time_val)
    total_dist_km = 0.0

    updated_stops = []
    for idx, s in enumerate(stops):
        if idx == 0:
            arrival_str = _format_mins_to_time(current_mins)
            s["distance_from_prev_km"] = 0.0
            s["travel_time_mins"] = 0.0
            s["estimated_arrival"] = arrival_str
        else:
            leg_info = legs[idx - 1] if (idx - 1) < len(legs) else {"distance_km": 1.0, "duration_min": 2.0}
            leg_dist = leg_info["distance_km"]
            leg_dur = leg_info["duration_min"]
            dwell = 2.0

            total_dist_km += leg_dist
            current_mins += int(round(leg_dur + dwell))
            arrival_str = _format_mins_to_time(current_mins)

            s["distance_from_prev_km"] = leg_dist
            s["travel_time_mins"] = leg_dur
            s["estimated_arrival"] = arrival_str

        try:
            await sb.table("transport_route_stops").update({
                "estimated_arrival": s["estimated_arrival"],
                "distance_from_prev_km": s.get("distance_from_prev_km", 0.0),
                "travel_time_mins": s.get("travel_time_mins", 0.0),
                "updated_at": datetime.now(timezone.utc).isoformat()
            }).eq("id", s["id"]).aexecute()
        except Exception as e:
            print(f"Error updating stop telemetry: {e}", flush=True)

        updated_stops.append(s)

    total_dist_km = round(total_dist_km, 2)
    final_end_time = _format_mins_to_time(current_mins)

    try:
        await sb.table("transport_routes").update({
            "distance_km": total_dist_km,
            "end_time": final_end_time,
            "avg_speed_kmh": speed_val,
            "start_time": start_time_val,
            "updated_at": datetime.now(timezone.utc).isoformat()
        }).eq("id", route_id).aexecute()
    except Exception as e:
        print(f"Error updating route telemetry: {e}", flush=True)

    return {
        "route_id": route_id,
        "distance_km": total_dist_km,
        "start_time": start_time_val,
        "end_time": final_end_time,
        "avg_speed_kmh": speed_val,
        "stops": updated_stops,
        "geometry": geometry_points
    }


@router.post("/routes/{route_id}/recalculate-telemetry")
async def api_recalculate_route_telemetry(route_id: str, payload: Optional[dict] = Body(None), user=Depends(require_transport_admin)):
    start_time = payload.get("start_time") if payload else None
    avg_speed = payload.get("avg_speed_kmh") if payload else None
    telemetry = await recalculate_route_telemetry(route_id, start_time_str=start_time, avg_speed=avg_speed)
    return {"success": True, "data": telemetry}


@router.post("/routes/{route_id}/reorder-stops")
async def reorder_route_stops(route_id: str, payload: dict, user=Depends(require_transport_admin)):
    """Reorder route stops by updating stop_order and automatically recalculating route distance and ETAs."""
    sb = get_supabase()
    stop_ids = payload.get("stop_ids") or []
    
    if stop_ids:
        clean_ids = [s for s in (_safe_uuid(x) for x in stop_ids) if s]
        ords = list(range(1, len(clean_ids) + 1))
        if clean_ids:
            await exec_raw_sql(
                """
                UPDATE public.transport_route_stops AS s
                SET stop_order = t.ord, updated_at = NOW()
                FROM unnest(%s::uuid[], %s::int[]) AS t(id, ord)
                WHERE s.id = t.id AND s.route_id = %s::uuid;
                """,
                (clean_ids, ords, route_id),
                fetch=False,
            )

    telemetry = await recalculate_route_telemetry(
        route_id,
        start_time_str=payload.get("start_time"),
        avg_speed=payload.get("avg_speed_kmh")
    )
    return {"success": True, "data": telemetry}


# ──────────────────────────────────────────────
# Route Management
# ──────────────────────────────────────────────

@router.get("/routes")
async def list_routes(
    institute_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    area: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    sort_by: str = Query("route_code"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    routes = await call_sp(
        "fn_transport_list_routes",
        "%s::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT, %s::TEXT",
        (target_institute, status, area, search, sort_by or "route_code", _norm_sort_dir(sort_dir, sort_order, "ASC")),
    ) or []
    return {"success": True, "data": [_enrich_vehicle_dict(r) for r in routes]}


@router.get("/routes/{route_id}")
async def get_route(route_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    valid_route_id = _safe_uuid(route_id)
    if not valid_route_id:
        raise HTTPException(status_code=400, detail="Invalid route_id")
    res_data = await call_sp(
        "fn_transport_get_route",
        "%s::UUID, %s::UUID",
        (target_institute, valid_route_id),
    )
    if not res_data or not res_data.get("route"):
        raise HTTPException(status_code=404, detail="Route not found")
    return {"success": True, "data": res_data}


@router.post("/routes")
async def create_route(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    institute_id = await _resolve_effective_institute_id(user, payload)
    route_code = (payload.get("route_code") or "").strip()
    route_name = (payload.get("route_name") or "").strip()
    if not route_code or not route_name:
        raise HTTPException(status_code=400, detail="route_code and route_name are required")

    dup_check = await sb.table("transport_routes").select("id").eq("institute_id", institute_id).eq("route_code", route_code).maybe_single().aexecute()
    if dup_check and dup_check.data:
        raise HTTPException(status_code=400, detail=f"Route code '{route_code}' already exists for this institute.")

    route_id = str(uuid.uuid4())
    route_data = apply_audit_fields({
        "id": route_id,
        "institute_id": institute_id,
        "route_code": route_code,
        "route_name": route_name,
        "route_type": payload.get("route_type") or payload.get("type") or "Pickup & Drop",
        "area_zone": payload.get("area_zone"),
        "distance_km": float(payload.get("distance_km") or 0.0),
        "avg_speed_kmh": float(payload.get("avg_speed_kmh") or 30.0),
        "start_time": payload.get("start_time"),
        "end_time": payload.get("end_time"),
        "vehicle_id": _safe_uuid(payload.get("vehicle_id")),
        "driver_id": _safe_uuid(payload.get("driver_id")),
        "status": payload.get("status", "Active"),
    }, user, is_create=True, table_name="transport_routes")

    res = await sb.table("transport_routes").insert(route_data).aexecute()
    inserted_route = res.data[0] if res.data else route_data

    stops = payload.get("stops") or []
    inserted_stops = []
    if stops:
        for idx, stop in enumerate(stops):
            stop_data = apply_audit_fields({
                "id": str(uuid.uuid4()),
                "institute_id": institute_id,
                "route_id": route_id,
                "stop_name": stop["stop_name"],
                "latitude": stop["latitude"],
                "longitude": stop["longitude"],
                "stop_order": stop.get("stop_order") or (idx + 1),
                "estimated_arrival": stop.get("estimated_arrival"),
                "stop_code": stop.get("stop_code") or f"ST-{str(idx + 1).zfill(3)}",
                "stop_type": stop.get("stop_type") or "Pickup",
                "landmark": stop.get("landmark"),
                "radius_meters": int(stop.get("radius_meters") or 200),
                "status": stop.get("status") or "Active",
            }, user, is_create=True, table_name="transport_route_stops")
            inserted_stops.append(stop_data)
        await sb.table("transport_route_stops").insert(inserted_stops).aexecute()

    telemetry = await recalculate_route_telemetry(
        route_id,
        institute_id=institute_id,
        start_time_str=payload.get("start_time"),
        avg_speed=payload.get("avg_speed_kmh")
    )

    return {
        "success": True,
        "data": {
            "route": inserted_route,
            "telemetry": telemetry,
            "stops": telemetry.get("stops", inserted_stops)
        }
    }


@router.put("/routes/{route_id}")
async def update_route(route_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    sb = get_supabase()
    allowed = {
        "route_code", "route_name", "route_type", "area_zone", "distance_km", "avg_speed_kmh",
        "start_time", "end_time", "vehicle_id", "driver_id", "status"
    }
    route_data = {k: v for k, v in payload.items() if k in allowed}
    if "type" in payload and "route_type" not in route_data:
        route_data["route_type"] = payload["type"]
    if "vehicle_id" in route_data:
        route_data["vehicle_id"] = _safe_uuid(route_data["vehicle_id"])
    if "driver_id" in route_data:
        route_data["driver_id"] = _safe_uuid(route_data["driver_id"])
    route_data = apply_audit_fields(route_data, user, is_create=False, table_name="transport_routes")

    uq = sb.table("transport_routes").update(route_data).eq("id", route_id)
    if target_institute:
        uq = uq.eq("institute_id", target_institute)
    await uq.aexecute()

    if route_data.get("driver_id") and route_data.get("vehicle_id"):
        try:
            await sb.table("drivers").update({"assigned_vehicle_id": route_data["vehicle_id"]}).eq("id", route_data["driver_id"]).aexecute()
        except Exception:
            pass

    if "stops" in payload:
        existing_res = await sb.table("transport_route_stops").select("id").eq("route_id", route_id).neq("status", "Deleted").execute() if False else await sb.table("transport_route_stops").select("id").eq("route_id", route_id).neq("status", "Deleted").aexecute()
        existing_ids = {str(s["id"]) for s in (existing_res.data or []) if s.get("id")}
        incoming_stops = payload["stops"] or []
        kept_ids = set()
        new_stops = []

        for idx, stop in enumerate(incoming_stops):
            sid = _safe_uuid(stop.get("id"))
            order_num = stop.get("stop_order") or (idx + 1)
            if sid and sid in existing_ids:
                kept_ids.add(sid)
                upd_stop = apply_audit_fields({
                    "stop_name": stop["stop_name"],
                    "latitude": stop["latitude"],
                    "longitude": stop["longitude"],
                    "stop_order": order_num,
                    "estimated_arrival": stop.get("estimated_arrival"),
                    "stop_type": stop.get("stop_type") or "Pickup",
                    "landmark": stop.get("landmark"),
                    "radius_meters": int(stop.get("radius_meters") or 200),
                    "status": stop.get("status") or "Active",
                }, user, is_create=False, table_name="transport_route_stops")
                await sb.table("transport_route_stops").update(upd_stop).eq("id", sid).eq("route_id", route_id).aexecute()
            else:
                new_id = sid or str(uuid.uuid4())
                kept_ids.add(new_id)
                new_stops.append(apply_audit_fields({
                    "id": new_id,
                    "institute_id": target_institute,
                    "route_id": route_id,
                    "stop_name": stop["stop_name"],
                    "latitude": stop["latitude"],
                    "longitude": stop["longitude"],
                    "stop_order": order_num,
                    "estimated_arrival": stop.get("estimated_arrival"),
                    "stop_code": stop.get("stop_code") or f"ST-{str(order_num).zfill(3)}",
                    "stop_type": stop.get("stop_type") or "Pickup",
                    "landmark": stop.get("landmark"),
                    "radius_meters": int(stop.get("radius_meters") or 200),
                    "status": stop.get("status") or "Active",
                }, user, is_create=True, table_name="transport_route_stops"))

        if new_stops:
            await sb.table("transport_route_stops").insert(new_stops).aexecute()

        removed_ids = list(existing_ids - kept_ids)
        if removed_ids:
            await sb.table("transport_route_stops").update(
                apply_audit_fields({"status": "Deleted"}, user, is_create=False, table_name="transport_route_stops")
            ).in_("id", removed_ids).eq("route_id", route_id).aexecute()

    telemetry = await recalculate_route_telemetry(
        route_id,
        start_time_str=payload.get("start_time"),
        avg_speed=payload.get("avg_speed_kmh")
    )
    return {"success": True, "message": "Route updated successfully", "telemetry": telemetry}


@router.post("/routes/{route_id}/optimize")
async def optimize_route_stops(route_id: str, user=Depends(require_transport_admin)):
    """Optimize stop ordering using nearest-neighbor TSP from the starting stop and recalculate ETAs."""
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    stops_res = await sb.table("transport_route_stops").select("*").eq("route_id", route_id).neq("status", "Deleted").order("stop_order").aexecute()
    stops = stops_res.data or []
    if len(stops) < 3:
        telemetry = await recalculate_route_telemetry(route_id, institute_id=target_institute)
        return {"success": True, "message": "Route has fewer than 3 stops; telemetry refreshed.", "data": telemetry}

    ordered = [stops[0]]
    remaining = stops[1:]
    while remaining:
        curr = ordered[-1]
        c_lat = float(curr.get("latitude") or 0)
        c_lng = float(curr.get("longitude") or 0)
        best_idx = 0
        best_dist = float("inf")
        for idx, cand in enumerate(remaining):
            d = calculate_haversine_distance_km(c_lat, c_lng, float(cand.get("latitude") or 0), float(cand.get("longitude") or 0))
            if d < best_dist:
                best_dist = d
                best_idx = idx
        ordered.append(remaining.pop(best_idx))

    for idx, st in enumerate(ordered, 1):
        await sb.table("transport_route_stops").update({"stop_order": idx}).eq("id", st["id"]).aexecute()

    telemetry = await recalculate_route_telemetry(route_id, institute_id=target_institute)
    return {"success": True, "message": "Route stops optimized by nearest-neighbor distance", "data": telemetry}


@router.post("/routes/{route_id}/clone-reverse")
async def clone_reverse_route(route_id: str, payload: Optional[dict] = Body(None), user=Depends(require_transport_admin)):
    """Clone an existing route in reverse stop order (e.g., Morning Pickup -> Afternoon Drop)."""
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    r_res = await sb.table("transport_routes").select("*").eq("id", route_id).maybe_single().aexecute()
    orig = r_res.data if r_res else None
    if not orig:
        raise HTTPException(status_code=404, detail="Route not found")

    stops_res = await sb.table("transport_route_stops").select("*").eq("route_id", route_id).neq("status", "Deleted").order("stop_order").aexecute()
    orig_stops = stops_res.data or []
    rev_stops = list(reversed(orig_stops))

    orig_type = (orig.get("route_type") or "").lower()
    new_type = "Afternoon Drop" if "pickup" in orig_type or "morning" in (orig.get("route_name") or "").lower() else "Morning Pickup"
    new_id = str(uuid.uuid4())
    new_code = (payload or {}).get("route_code") or f"{orig.get('route_code', 'RT')}-REV-{uuid.uuid4().hex[:3].upper()}"
    new_name = (payload or {}).get("route_name") or f"{orig.get('route_name', 'Route')} (Return)"

    new_route = apply_audit_fields({
        "id": new_id,
        "institute_id": target_institute,
        "route_code": new_code,
        "route_name": new_name,
        "route_type": new_type,
        "area_zone": orig.get("area_zone"),
        "avg_speed_kmh": orig.get("avg_speed_kmh") or 30,
        "start_time": (payload or {}).get("start_time") or "14:00:00",
        "vehicle_id": orig.get("vehicle_id"),
        "driver_id": orig.get("driver_id"),
        "status": "Active",
    }, user, is_create=True, table_name="transport_routes")
    await sb.table("transport_routes").insert(new_route).aexecute()

    if rev_stops:
        cloned_stops = []
        for idx, st in enumerate(rev_stops, 1):
            cloned_stops.append(apply_audit_fields({
                "id": str(uuid.uuid4()),
                "institute_id": target_institute,
                "route_id": new_id,
                "stop_name": st["stop_name"],
                "latitude": st["latitude"],
                "longitude": st["longitude"],
                "stop_order": idx,
                "stop_code": f"ST-{str(idx).zfill(3)}",
                "stop_type": "Drop" if "Drop" in new_type else "Pickup",
                "landmark": st.get("landmark"),
                "radius_meters": st.get("radius_meters") or 200,
                "status": "Active",
            }, user, is_create=True, table_name="transport_route_stops"))
        await sb.table("transport_route_stops").insert(cloned_stops).aexecute()

    telemetry = await recalculate_route_telemetry(new_id, institute_id=target_institute)
    return {"success": True, "data": {"route": new_route, "telemetry": telemetry}}


@router.delete("/routes/{route_id}")
async def delete_route(route_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    active_trips = await exec_raw_sql(
        "SELECT id FROM vehicle_trips WHERE route_id::text = %s AND status IN ('in_progress', 'paused') LIMIT 1;",
        (route_id,),
        fetch=True,
    )
    if active_trips:
        raise HTTPException(status_code=400, detail="Cannot delete route while a trip is active.")

    await exec_raw_sql("DELETE FROM student_transport WHERE transport_route_id::text = %s OR route_id::text = %s;", (route_id, route_id), fetch=False)
    await exec_raw_sql("DELETE FROM transport_route_stops WHERE route_id::text = %s;", (route_id,), fetch=False)
    dq = sb.table("transport_routes").delete().eq("id", route_id)
    if target_institute:
        dq = dq.eq("institute_id", target_institute)
    await dq.aexecute()
    return {"success": True, "message": "Route deleted successfully"}


# ──────────────────────────────────────────────
# Stops CRUD Endpoints
# ──────────────────────────────────────────────

@router.get("/stops")
async def list_stops(
    institute_id: Optional[str] = Query(None),
    route_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    stop_type: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    include_deleted: Optional[bool] = Query(False),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=500),
    sort_by: str = Query("stop_order"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_driver_or_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    res_data = await call_sp(
        "fn_transport_list_stops",
        "%s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT, %s::BOOLEAN, %s::INT, %s::INT, %s::TEXT, %s::TEXT",
        (target_institute, _safe_uuid(route_id), status, stop_type, search, bool(include_deleted), page, page_size, sort_by or "stop_order", _norm_sort_dir(sort_dir, sort_order, "ASC")),
    ) or {"stops": [], "total": 0, "page": page, "page_size": page_size, "total_pages": 1}
    return {"success": True, "data": res_data}


@router.get("/stops/{stop_id}")
async def get_stop(stop_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    q = sb.table("transport_route_stops").select("*, transport_routes(*)").eq("id", stop_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    res = await q.maybe_single().aexecute()
    if not res or not res.data:
        raise HTTPException(status_code=404, detail="Stop not found")
    return {"success": True, "data": res.data}


@router.post("/stops")
async def create_stop(payload: dict, user=Depends(require_transport_admin)):
    missing = [k for k in ("route_id", "stop_name") if not payload.get(k)]
    if payload.get("latitude") is None or payload.get("longitude") is None:
        missing.extend([k for k in ("latitude", "longitude") if payload.get(k) is None])
    if missing:
        raise HTTPException(status_code=422, detail=f"Missing required fields: {', '.join(missing)}")
    sb = get_supabase()
    institute_id = await _resolve_effective_institute_id(user, payload)

    stop_code = payload.get("stop_code")
    if not stop_code:
        try:
            count_res = await sb.table("transport_route_stops").select("id").eq("institute_id", institute_id).aexecute()
            count = len(count_res.data or [])
        except Exception:
            count = 10
        stop_code = f"ST-{str(count + 1).zfill(3)}"

    stop_data = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "institute_id": institute_id,
        "route_id": payload["route_id"],
        "stop_name": payload["stop_name"],
        "latitude": payload["latitude"],
        "longitude": payload["longitude"],
        "stop_order": int(payload.get("stop_order") or 1),
        "estimated_arrival": payload.get("estimated_arrival"),
        "stop_code": stop_code,
        "stop_type": payload.get("stop_type", "Pickup"),
        "landmark": payload.get("landmark"),
        "radius_meters": int(payload.get("radius_meters") or 200),
        "status": payload.get("status", "Active"),
    }, user, is_create=True, table_name="transport_route_stops")

    res = await sb.table("transport_route_stops").insert(stop_data).aexecute()
    return {"success": True, "data": res.data[0] if res.data else stop_data}


@router.put("/stops/{stop_id}")
async def update_stop(stop_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user, payload)
    sb = get_supabase()
    allowed = {
        "route_id", "stop_name", "latitude", "longitude", "stop_order",
        "estimated_arrival", "stop_code", "stop_type",
        "landmark", "radius_meters", "status"
    }
    stop_data = {k: v for k, v in payload.items() if k in allowed}
    stop_data = apply_audit_fields(stop_data, user, is_create=False, table_name="transport_route_stops")
    q = sb.table("transport_route_stops").update(stop_data).eq("id", stop_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Stop updated successfully"}


@router.delete("/stops/{stop_id}")
async def delete_stop(stop_id: str, user=Depends(require_transport_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    update_payload = apply_audit_fields({"status": "Deleted"}, user, is_create=False, table_name="transport_route_stops")
    q = sb.table("transport_route_stops").update(update_payload).eq("id", stop_id)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    await q.aexecute()
    return {"success": True, "message": "Stop deleted successfully"}


@router.get("/reports")
async def get_route_reports(
    institute_id: Optional[str] = Query(None),
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    route_id: Optional[str] = Query(None),
    vehicle_id: Optional[str] = Query(None),
    driver_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    sort_by: str = Query("route_code"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    eff_end = end_date or date.today().isoformat()
    eff_start = start_date or (date.today() - timedelta(days=30)).isoformat()
    data = await call_sp(
        "fn_transport_get_route_reports",
        "%s::UUID, %s::DATE, %s::DATE, %s::UUID, %s::UUID, %s::UUID, %s::TEXT, %s::TEXT, %s::TEXT",
        (
            target_institute,
            eff_start[:10],
            eff_end[:10],
            _safe_uuid(route_id),
            _safe_uuid(vehicle_id),
            _safe_uuid(driver_id),
            status,
            sort_by or "route_code",
            _norm_sort_dir(sort_dir, sort_order, "ASC"),
        ),
    ) or {}
    return {"success": True, "data": data}


# ──────────────────────────────────────────────
# DRIVER DASHBOARD CONSOLE CRUD ENDPOINTS
# ──────────────────────────────────────────────

class StartTripRequest(BaseModel):
    route_id: str
    trip_id: Optional[str] = None
    trip_type: str = "pickup"

class UnifiedTripActionRequest(BaseModel):
    action: str  # 'start', 'pause', 'resume', 'end', 'complete_stop', 'students_status', 'location', 'batch_sync'
    payload: Optional[Dict[str, Any]] = None

class StudentStatusUpdate(BaseModel):
    student_id: str
    status: str
    stop_id: Optional[str] = None
    drop_stop_id: Optional[str] = None

class UpdateStudentsStatusRequest(BaseModel):
    students: List[StudentStatusUpdate]

class UpdateLocationRequest(BaseModel):
    latitude: float
    longitude: float
    speed: Optional[float] = None
    heading: Optional[float] = None
    accuracy_m: Optional[float] = None
    live_status: Optional[str] = None
    students_on_board: Optional[int] = None
    bus_position_ratio: Optional[float] = None
    current_stop_index: Optional[int] = None
    elapsed_seconds: Optional[int] = None
    distance_km: Optional[float] = None

class EmergencyAlertRequest(BaseModel):
    title: str
    message: str
    latitude: float
    longitude: float

class DeviationAlertRequest(BaseModel):
    message: str
    latitude: float
    longitude: float

class ReorderStopsRequest(BaseModel):
    stop_ids: List[str]

class UpdateStopEtaRequest(BaseModel):
    estimated_arrival: str


@router.get("/driver/routes")
async def list_driver_routes(user=Depends(require_driver_or_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    user_id = _safe_uuid(user.get("id") if isinstance(user, dict) else getattr(user, "id", None))
    user_email = user.get("email") if isinstance(user, dict) else getattr(user, "email", None)
    formatted_routes = await call_sp(
        "fn_transport_get_driver_routes",
        "%s::UUID, %s::UUID, %s::TEXT",
        (target_institute, user_id, user_email),
    ) or []
    return {"success": True, "data": [_enrich_vehicle_dict(r) for r in formatted_routes]}


@router.get("/driver/routes/{route_id}/students")
async def get_driver_route_students(route_id: str, user=Depends(require_driver_or_admin)):
    sb = get_supabase()
    st_res = await sb.table("student_transport").select("*, profiles!student_transport_student_id_fkey(*)").or_(f"transport_route_id.eq.{route_id},route_id.eq.{route_id}").aexecute()
    student_assignments = st_res.data or []

    ctx_map = {}
    valid_rid = _safe_uuid(route_id)
    if valid_rid:
        try:
            ctx = await call_sp("fn_get_driver_trip_students_context", "%s::UUID, %s::UUID", (None, valid_rid))
            for item in ((ctx or {}).get("students") or []):
                ctx_map[str(item.get("student_id"))] = item
        except Exception:
            pass

    students = []
    for sa in student_assignments:
        p = sa.get("profiles") or sa.get("profiles!student_transport_student_id_fkey") or {}
        st_id = str(sa.get("student_id") or "")
        st_ctx = ctx_map.get(st_id) or {}
        on_leave = bool(st_ctx.get("on_leave", False))
        avail_status = st_ctx.get("availability_status") or ("not_travelling" if on_leave else "going")
        students.append({
            "id": st_id,
            "full_name": p.get("full_name") or "Student",
            "class_name": p.get("class") or p.get("class_name") or "Grade 9",
            "roll_number": p.get("roll_number") or "01",
            "phone": p.get("phone") or "",
            "avatar_url": p.get("avatar_url"),
            "stop_id": sa.get("transport_stop_id") or sa.get("stop_id"),
            "seat_no": sa.get("seat_no"),
            "status": "absent" if (on_leave or avail_status == "not_travelling") else "yet_to_pick",
            "on_leave": on_leave,
            "leave_type": st_ctx.get("leave_type"),
            "leave_reason": st_ctx.get("leave_reason"),
            "leave_start_date": st_ctx.get("leave_start_date"),
            "leave_end_date": st_ctx.get("leave_end_date"),
            "availability_status": avail_status,
            "availability_note": st_ctx.get("availability_note") or "",
            "share_location": bool(st_ctx.get("share_location", False)),
            "student_latitude": st_ctx.get("student_latitude"),
            "student_longitude": st_ctx.get("student_longitude"),
            "location_updated_at": st_ctx.get("location_updated_at"),
        })
    return {"success": True, "data": students}


# ──────────────────────────────────────────────
# Passenger Stop Assignment Endpoints (All Roles)
# ──────────────────────────────────────────────

@router.get("/passenger-assignment/passengers")
async def list_passengers_for_assignment(
    institute_id: Optional[str] = Query(None),
    class_name: Optional[str] = Query(None),
    section: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    role: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    route_id: Optional[str] = Query(None),
    sort_by: str = Query("full_name"),
    sort_dir: Optional[str] = Query(None),
    sort_order: Optional[str] = Query(None),
    user=Depends(require_driver_or_admin)
):
    sb = get_supabase()
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)

    p_sort_map = {
        "full_name": "full_name",
        "name": "full_name",
        "email": "email",
        "role": "role",
        "class_name": "class",
        "status": "status",
        "phone": "phone",
    }
    p_col = p_sort_map.get((sort_by or "full_name").lower(), "full_name")
    p_asc = _norm_sort_dir(sort_dir, sort_order, "ASC") == "ASC"
    pq = sb.table("profiles").select("*").order(p_col, ascending=p_asc)
    if target_institute:
        pq = pq.eq("institute_id", target_institute)
    profiles = (await pq.aexecute()).data or []

    st_q = sb.table("student_transport").select("*, transport_routes(route_name, route_code), transport_route_stops!student_transport_transport_stop_id_fkey(stop_name, stop_code)")
    if target_institute:
        st_q = st_q.eq("institute_id", target_institute)
    st_res = await st_q.aexecute()
    assignments = {str(a["student_id"]): a for a in (st_res.data or []) if a.get("student_id")}

    passengers = []
    for p in profiles:
        pid = str(p["id"])
        assign = assignments.get(pid) or {}
        r_info = assign.get("transport_routes") or {}
        s_info = assign.get("transport_route_stops") or {}
        assigned_rid = assign.get("transport_route_id") or assign.get("route_id")

        if route_id and str(assigned_rid or "") != str(route_id):
            continue

        email_val = (
            p.get("email") or
            p.get("email_id") or
            p.get("user_email") or
            p.get("contact_email") or
            p.get("work_email") or
            p.get("primary_email") or
            (p.get("username") if p.get("username") and "@" in str(p.get("username")) else None)
        )

        p_dict = {
            "id": pid,
            "passenger_id": pid,
            "student_id": pid,
            "full_name": p.get("full_name") or p.get("name") or "User",
            "email": str(email_val).strip() if email_val else "—",
            "role": (p.get("role") or "Student").capitalize(),
            "roll_number": p.get("roll_number") or p.get("roll_no") or "—",
            "class_name": p.get("class") or p.get("class_name") or "General / Staff",
            "section": p.get("section") or "—",
            "phone": p.get("phone") or p.get("parent_phone") or "—",
            "avatar_url": p.get("avatar_url") or p.get("avatar") or p.get("photo_url") or p.get("profile_photo") or p.get("image_url"),
            "status": (p.get("status") or "Active").capitalize(),
            "assigned_route_id": assigned_rid,
            "assigned_stop_id": assign.get("transport_stop_id") or assign.get("stop_id"),
            "assigned_route_name": r_info.get("route_name") or r_info.get("route_code"),
            "assigned_stop_name": s_info.get("stop_name") or s_info.get("stop_code"),
        }

        if role and role != "All" and role.lower() != p_dict["role"].lower():
            continue
        if class_name and class_name != "All" and class_name.lower() != p_dict["class_name"].lower():
            continue
        if section and section != "All" and section.lower() != p_dict["section"].lower():
            continue
        if status and status != "All" and status.lower() != p_dict["status"].lower():
            continue
        if search:
            s_term = search.lower()
            if not (
                s_term in p_dict["full_name"].lower()
                or s_term in p_dict["email"].lower()
                or s_term in p_dict["role"].lower()
                or s_term in p_dict["roll_number"].lower()
                or s_term in p_dict["class_name"].lower()
                or s_term in p_dict["phone"].lower()
            ):
                continue

        passengers.append(p_dict)

    return {"success": True, "data": passengers}


@router.get("/passenger-assignment/stops/{stop_id}/passengers")
async def get_passengers_assigned_to_stop(stop_id: str, user=Depends(require_driver_or_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    q = sb.table("student_transport").select("*, profiles!student_transport_student_id_fkey(*)").or_(f"transport_stop_id.eq.{stop_id},stop_id.eq.{stop_id}")
    if target_institute:
        q = q.eq("institute_id", target_institute)
    st_res = await q.aexecute()
    raw_assignments = st_res.data or []

    assigned = []
    for a in raw_assignments:
        p = a.get("profiles") or a.get("profiles!student_transport_student_id_fkey") or {}
        assigned.append({
            "id": a.get("student_id"),
            "student_id": a.get("student_id"),
            "full_name": p.get("full_name") or p.get("name") or "User",
            "email": p.get("email") or p.get("email_id") or "—",
            "role": (p.get("role") or "Student").capitalize(),
            "roll_number": p.get("roll_number") or "—",
            "class_name": p.get("class") or p.get("class_name") or "General / Staff",
            "section": p.get("section") or "—",
            "phone": p.get("phone") or "—",
            "avatar_url": p.get("avatar_url"),
            "status": (p.get("status") or "Active").capitalize(),
            "assignment_id": a.get("id"),
            "stop_id": stop_id
        })
    return {"success": True, "data": assigned}


@router.get("/passenger-assignment/routes/{route_id}/summary")
async def get_route_passenger_assignment_summary(route_id: str, user=Depends(require_driver_or_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    q = sb.table("student_transport").select("transport_stop_id, stop_id").or_(f"transport_route_id.eq.{route_id},route_id.eq.{route_id}")
    if target_institute:
        q = q.eq("institute_id", target_institute)
    assignments = (await q.aexecute()).data or []

    counts = {}
    total_assigned = len(assignments)
    for a in assignments:
        sid = a.get("transport_stop_id") or a.get("stop_id")
        if sid:
            counts[sid] = counts.get(sid, 0) + 1

    return {
        "success": True,
        "data": {
            "total_assigned": total_assigned,
            "stop_counts": counts
        }
    }


@router.post("/passenger-assignment/assign")
async def assign_passengers_to_stop(
    payload: AssignPassengersToStopRequest,
    user=Depends(require_transport_admin),
):
    """Assign one or more passengers/students to a route stop with capacity & tenant validation."""
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    ids = [sid for sid in (_safe_uuid(x) for x in payload.get_ids()) if sid]
    route_id = _safe_uuid(payload.route_id)
    stop_id = _safe_uuid(payload.stop_id)
    if not route_id or not stop_id:
        raise HTTPException(status_code=400, detail="Valid route_id and stop_id are required")
    if not ids:
        raise HTTPException(status_code=400, detail="At least one passenger_id is required")

    r_res = await sb.table("transport_routes").select("id, vehicle_id, institute_id").eq("id", route_id).eq("institute_id", target_institute).maybe_single().aexecute()
    if not r_res or not r_res.data:
        raise HTTPException(status_code=404, detail="Route not found for this institute")
    s_res = await sb.table("transport_route_stops").select("id").eq("id", stop_id).eq("route_id", route_id).neq("status", "Deleted").maybe_single().aexecute()
    if not s_res or not s_res.data:
        raise HTTPException(status_code=404, detail="Stop does not belong to the selected route")

    # Enforce vehicle capacity if vehicle is assigned
    vid = r_res.data.get("vehicle_id")
    if vid:
        v_res = await sb.table("vehicles").select("seating_capacity, total_capacity").eq("id", vid).maybe_single().aexecute()
        if v_res and v_res.data:
            cap = int(v_res.data.get("total_capacity") or v_res.data.get("seating_capacity") or 52)
            curr_res = await sb.table("student_transport").select("student_id").or_(f"transport_route_id.eq.{route_id},route_id.eq.{route_id}").eq("institute_id", target_institute).aexecute()
            curr_ids = {str(x["student_id"]) for x in (curr_res.data or []) if x.get("student_id")}
            new_total = len(curr_ids | set(ids))
            if new_total > cap:
                raise HTTPException(status_code=400, detail=f"Vehicle capacity exceeded ({new_total} > {cap} seats)")

    now_iso = datetime.now(timezone.utc).isoformat()
    records = []
    for pid in set(ids):
        records.append(apply_audit_fields({
            "institute_id": target_institute,
            "student_id": pid,
            "route_id": route_id,
            "transport_route_id": route_id,
            "stop_id": stop_id,
            "transport_stop_id": stop_id,
            "assigned_at": now_iso,
        }, user, is_create=True, table_name="student_transport"))

    await sb.table("student_transport").upsert(records, on_conflict="institute_id,student_id").aexecute()
    return {"success": True, "message": f"Assigned {len(records)} passenger(s) to stop", "count": len(records)}


@router.post("/passenger-assignment/unassign")
async def unassign_passengers_from_stop(
    payload: UnassignPassengersFromStopRequest,
    user=Depends(require_transport_admin),
):
    """Unassign one or more passengers/students from their transport stop."""
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    ids = [sid for sid in (_safe_uuid(x) for x in payload.get_ids()) if sid]
    if not ids:
        raise HTTPException(status_code=400, detail="At least one passenger_id is required")

    q = sb.table("student_transport").delete().eq("institute_id", target_institute).in_("student_id", ids)
    if payload.stop_id:
        sid = _safe_uuid(payload.stop_id)
        if sid:
            q = q.or_(f"transport_stop_id.eq.{sid},stop_id.eq.{sid}")
    await q.aexecute()
    return {"success": True, "message": f"Unassigned {len(ids)} passenger(s)"}


async def _verify_trip_access(trip_id: str, user: Any) -> dict:
    """Verify trip exists, belongs to user's institute, and (for non-admin drivers) is assigned to them."""
    institute_id = await _resolve_effective_institute_id(user)
    t_rows = await exec_raw_sql(
        "SELECT * FROM public.vehicle_trips WHERE id::text = %s LIMIT 1;",
        (trip_id,),
        fetch=True,
    )
    if not t_rows:
        raise HTTPException(status_code=404, detail="Trip not found")
    trip = {k: (str(v) if isinstance(v, uuid.UUID) else v) for k, v in t_rows[0].items()}
    if institute_id and trip.get("institute_id") and str(trip["institute_id"]) != str(institute_id):
        raise HTTPException(status_code=403, detail="Access denied for trip from another institute")

    role = (user.get("role") if isinstance(user, dict) else getattr(user, "role", "") or "").lower()
    if role == "driver":
        user_id = str(user.get("id") if isinstance(user, dict) else getattr(user, "id", ""))
        drv_rows = await exec_raw_sql(
            "SELECT id FROM public.drivers WHERE id::text = %s OR profile_id::text = %s LIMIT 1;",
            (user_id, user_id),
            fetch=True,
        )
        drv_id = str(drv_rows[0]["id"]) if drv_rows else user_id
        route_id = trip.get("route_id")
        if route_id:
            rt_rows = await exec_raw_sql(
                "SELECT driver_id FROM public.transport_routes WHERE id::text = %s LIMIT 1;",
                (str(route_id),),
                fetch=True,
            )
            rt_drv = str(rt_rows[0]["driver_id"]) if (rt_rows and rt_rows[0].get("driver_id")) else None
            trip_drv = str(trip.get("driver_id")) if trip.get("driver_id") else None
            # Allow if trip or route is assigned to this driver, or if unassigned
            if (rt_drv and rt_drv not in (drv_id, user_id)) and (trip_drv and trip_drv not in (drv_id, user_id)):
                raise HTTPException(status_code=403, detail="Access denied: Trip is assigned to another driver")
    return trip


@router.post("/driver/trips/start")
async def driver_start_trip(payload: StartTripRequest, user=Depends(require_driver_or_admin)):
    institute_id = await _resolve_effective_institute_id(user)
    user_id = _safe_uuid(user.get("id"))

    if payload.trip_id:
        sb = get_supabase()
        existing_res = await sb.table("vehicle_trips").select("id").or_(f"id.eq.{payload.trip_id},schedule_id.eq.{payload.trip_id}").limit(1).aexecute()
        if not existing_res.data:
            sched_res = await sb.table("schedules").select("*").eq("id", payload.trip_id).maybe_single().aexecute()
            sched = sched_res.data
            if sched:
                from app.api.calendar import sync_vehicle_trips_for_schedule
                await sync_vehicle_trips_for_schedule(
                    s_id=sched["id"],
                    institute_id=sched.get("institute_id"),
                    route_id=sched.get("route_id"),
                    start_time_iso=str(sched["start_time"]),
                    end_time_iso=str(sched["end_time"]),
                    is_recurring=sched.get("is_recurring", False)
                )

    res = await call_sp(
        "fn_driver_start_trip",
        "%s::UUID, %s::UUID, %s::UUID, %s::UUID, %s::VARCHAR",
        (institute_id, _safe_uuid(payload.route_id), user_id, _safe_uuid(payload.trip_id), payload.trip_type or "pickup"),
    )
    if res:
        if not res.get("success"):
            raise HTTPException(status_code=400, detail=res.get("message", "Failed to start trip"))
        trip_data = res.get("data") or {}
        await _broadcast_and_notify_route(
            institute_id=institute_id,
            route_id=payload.route_id,
            event_type="trip_started",
            ws_payload={"trip": trip_data, "trip_type": payload.trip_type or "pickup"},
            notif_title="Institute Bus Trip Started",
            notif_body=f"Your institute bus has started the {payload.trip_type or 'pickup'} trip.",
            notif_category="trip_updates",
            reference_id=trip_data.get("id"),
            actor_id=user_id,
        )
        return res

    raise HTTPException(status_code=500, detail="Error executing driver start trip procedure")


@router.post("/driver/trips/{trip_id}/action")
async def driver_trip_action(trip_id: str, request: UnifiedTripActionRequest, user=Depends(require_driver_or_admin)):
    user_id = _safe_uuid(user.get("id"))
    action = request.action.lower().strip()
    payload = request.payload or {}

    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    trip = await _verify_trip_access(valid_trip_id, user)

    payload_json = json.dumps(payload)
    res = await call_sp(
        "fn_driver_trip_action",
        "%s::UUID, %s::VARCHAR, %s::JSONB, %s::UUID",
        (valid_trip_id, action, payload_json, user_id),
    )
    if res:
        if not res.get("success"):
            raise HTTPException(status_code=400, detail=res.get("message", f"Failed to execute action {action}"))
        evt = {
            "pause": "trip_paused",
            "resume": "trip_resumed",
            "skip_stop": "stop_skipped",
            "end": "trip_completed",
        }.get(action, "trip_action")
        notif_title = None
        notif_body = None
        if action == "end":
            notif_title = "Bus Trip Completed"
            notif_body = "Your institute bus trip has been completed."
        elif action == "pause":
            notif_title = "Bus Temporarily Halted"
            notif_body = "The driver has temporarily paused the trip."
        elif action == "resume":
            notif_title = "Bus Trip Resumed"
            notif_body = "Your institute bus is back on the route."
        await _broadcast_and_notify_route(
            institute_id=trip.get("institute_id"),
            route_id=trip.get("route_id"),
            event_type=evt,
            ws_payload={"trip_id": valid_trip_id, "action": action, "result": res, "payload": payload},
            notif_title=notif_title,
            notif_body=notif_body,
            notif_category="trip_updates",
            reference_id=valid_trip_id,
            actor_id=user_id,
        )
        return res

    return {"success": True, "message": f"Action {action} processed"}


@router.get("/driver/trips/active")
async def get_active_trip(route_id: Optional[str] = None, user=Depends(require_driver_or_admin)):
    sb = get_supabase()
    target_institute = await _resolve_effective_institute_id(user)

    q = sb.table("vehicle_trips").select("*").in_("status", ["in_progress", "paused"]).order("updated_at", ascending=False)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    if route_id:
        q = q.eq("route_id", route_id)

    res = await q.aexecute()
    trips = res.data or []
    if not trips:
        return {"success": True, "data": None}

    trip = trips[0]
    return await get_trip_state(trip["id"], user)


async def exec_sql(sql: str, params: tuple = (), fetch: bool = True):
    """Execute SQL asynchronously using the shared db_pool."""
    from app.services.db_pool import exec_sql as _pooled_exec_sql
    return await _pooled_exec_sql(sql, params, fetch=fetch)


def _parse_time_str(val: Any) -> Optional[time]:
    if not val:
        return None
    val_str = str(val).strip()
    for fmt in ("%H:%M:%S", "%H:%M", "%I:%M %p", "%I:%M:%S %p", "%I:%M%p", "%I:%M:%S%p"):
        try:
            return datetime.strptime(val_str, fmt).time()
        except Exception:
            pass
    try:
        dt = datetime.fromisoformat(val_str.replace("Z", "+00:00"))
        return dt.time()
    except Exception:
        pass
    return None


@router.get("/driver/trips/upcoming")
async def get_upcoming_driver_trip(user=Depends(require_driver_or_admin)):
    """
    Returns the next ONGOING or UPCOMING scheduled calendar trip for the logged-in driver
    by invoking the pooled PostgreSQL stored procedure `fn_get_driver_upcoming_trip`.
    """
    institute_id = await _resolve_effective_institute_id(user)
    user_id = _safe_uuid(user.get("id") if isinstance(user, dict) else getattr(user, "id", None))

    if not user_id:
        return {"success": True, "data": None}

    try:
        trip_data = await call_sp(
            "fn_get_driver_upcoming_trip",
            "%s::UUID, %s::UUID",
            (user_id, _safe_uuid(institute_id)),
        )
        if trip_data:
            return {"success": True, "data": trip_data}
    except Exception as e:
        logger.warning(f"Error calling fn_get_driver_upcoming_trip: {e}")

    # 2. Calendar schedules engine fallback (including recurring instances assigned to current user)
    try:
        from app.api.calendar import get_schedules
        now_dt = datetime.now(timezone.utc)
        start_iso = (now_dt - timedelta(minutes=15)).isoformat()
        end_iso = (now_dt + timedelta(days=14)).isoformat()
        
        effective_user = dict(user) if isinstance(user, dict) else {"id": user_id, "role": getattr(user, "role", "driver")}
        if institute_id and not effective_user.get("institute_id"):
            effective_user["institute_id"] = institute_id
        sched_res = await get_schedules(
            start_date=start_iso,
            end_date=end_iso,
            assigned_to_me=True,
            user=effective_user
        )
        
        schedules_list = []
        if isinstance(sched_res, dict) and sched_res.get("data") is not None:
            schedules_list = sched_res["data"]
        elif isinstance(sched_res, list):
            schedules_list = sched_res

        valid_upcoming = []
        for s in schedules_list:
            st_str = s.get("start_time")
            et_str = s.get("end_time") or st_str
            if not st_str:
                continue
            try:
                st_clean = str(st_str).replace("Z", "+00:00")
                et_clean = str(et_str).replace("Z", "+00:00")
                st = datetime.fromisoformat(st_clean)
                et = datetime.fromisoformat(et_clean)
                if st.tzinfo is None:
                    st = st.replace(tzinfo=timezone.utc)
                if et.tzinfo is None:
                    et = et.replace(tzinfo=timezone.utc)
                
                if et >= (now_dt - timedelta(minutes=15)) or st >= (now_dt - timedelta(minutes=15)):
                    status = (s.get("status") or "").lower()
                    if status not in ("cancelled", "completed"):
                        valid_upcoming.append((st, s))
            except Exception:
                continue

        if valid_upcoming:
            valid_upcoming.sort(key=lambda x: x[0])
            first_sched = valid_upcoming[0][1]
            target_id = first_sched.get("trip_id") or first_sched.get("id")
            if target_id:
                trip_state_res = await get_trip_state(str(target_id), user)
                if trip_state_res and trip_state_res.get("success") and trip_state_res.get("data"):
                    return {"success": True, "data": trip_state_res["data"]}
    except Exception as e:
        logger.warning(f"Error in calendar upcoming trip fallback: {e}")

    return {"success": True, "data": None}


@router.get("/driver/trip/{trip_id}")
@router.get("/driver/trips/{trip_id}")
@router.get("/driver/trip/{trip_id}/state")
@router.get("/driver/trips/{trip_id}/state")
async def get_trip_state(trip_id: str, user=Depends(require_driver_or_admin)):
    target_institute = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    clean_trip_id = trip_id.split("_inst_")[0] if "_inst_" in trip_id else trip_id
    inst_date = trip_id.split("_inst_")[1] if "_inst_" in trip_id else None

    trip = None
    if inst_date:
        t_rows = await exec_sql(
            "SELECT * FROM public.vehicle_trips WHERE schedule_id::text = %s AND (schedule_instance_date = %s::date OR start_date = %s) AND (%s IS NULL OR institute_id::text = %s) ORDER BY created_at DESC LIMIT 1;",
            (clean_trip_id, inst_date, inst_date, target_institute, target_institute)
        )
        if t_rows:
            trip = t_rows[0]

    if not trip:
        t_rows = await exec_sql(
            "SELECT * FROM public.vehicle_trips WHERE (id::text = %s OR schedule_id::text = %s) AND (%s IS NULL OR institute_id::text = %s) ORDER BY CASE WHEN status IN ('in_progress', 'paused') THEN 1 WHEN status = 'completed' THEN 2 ELSE 3 END, updated_at DESC LIMIT 1;",
            (clean_trip_id, clean_trip_id, target_institute, target_institute)
        )
        if t_rows:
            trip = t_rows[0]

    if not trip:
        sched_rows = await exec_sql(
            "SELECT * FROM public.schedules WHERE id::text = %s AND (%s IS NULL OR institute_id::text = %s) LIMIT 1;",
            (clean_trip_id, target_institute, target_institute)
        )
        sched = sched_rows[0] if sched_rows else None
        if sched:
            from app.api.calendar import sync_vehicle_trips_for_schedule
            await sync_vehicle_trips_for_schedule(
                s_id=sched["id"],
                institute_id=sched.get("institute_id"),
                route_id=sched.get("route_id"),
                start_time_iso=str(sched["start_time"]),
                end_time_iso=str(sched["end_time"]),
                is_recurring=sched.get("is_recurring", False)
            )
            if inst_date:
                t_rows = await exec_sql(
                    "SELECT * FROM public.vehicle_trips WHERE schedule_id::text = %s AND (schedule_instance_date = %s::date OR start_date = %s) ORDER BY created_at DESC LIMIT 1;",
                    (clean_trip_id, inst_date, inst_date)
                )
                if t_rows:
                    trip = t_rows[0]
            if not trip:
                t_rows = await exec_sql(
                    "SELECT * FROM public.vehicle_trips WHERE schedule_id::text = %s ORDER BY created_at DESC LIMIT 1;",
                    (clean_trip_id,)
                )
                if t_rows:
                    trip = t_rows[0]

    if not trip:
        raise HTTPException(status_code=404, detail="Trip not found")

    actual_trip_uuid = _safe_uuid(trip.get("id") or trip_id)
    if actual_trip_uuid:
        hydrated = await call_sp(
            "fn_transport_get_trip_state",
            "%s::UUID, %s::UUID",
            (_safe_uuid(target_institute), actual_trip_uuid),
        )
        if hydrated:
            return {"success": True, "data": hydrated}
    raise HTTPException(status_code=404, detail="Trip not found")


@router.post("/driver/trips/{trip_id}/students/status")
async def update_students_status(trip_id: str, payload: UpdateStudentsStatusRequest, user=Depends(require_driver_or_admin)):
    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    trip = await _verify_trip_access(valid_trip_id, user)
    institute_id = str(trip.get("institute_id") or await _resolve_effective_institute_id(user))
    actor_id = get_audit_user_uuid(user)
    students_json = json.dumps([s.dict() for s in payload.students])

    res = await call_sp(
        "fn_transport_update_students_status",
        "%s::UUID, %s::UUID, %s::UUID, %s::JSONB",
        (_safe_uuid(institute_id), valid_trip_id, _safe_uuid(actor_id), students_json),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("message") or "Trip not found")

    picked_or_dropped = [str(x) for x in (res.get("notified_student_ids") or []) if x]
    await _broadcast_and_notify_route(
        institute_id=institute_id,
        route_id=trip.get("route_id"),
        event_type="student_status_updated",
        ws_payload={
            "trip_id": valid_trip_id,
            "students": [s.dict() for s in payload.students],
            "students_on_board": res.get("students_on_board", 0),
        },
        notif_title="Boarding Status Updated" if picked_or_dropped else None,
        notif_body="Your boarding/drop status has been updated by the driver." if picked_or_dropped else None,
        notif_category="trip_updates",
        reference_id=valid_trip_id,
        actor_id=user.get("id"),
        target_student_ids=picked_or_dropped if picked_or_dropped else None,
    )

    return {"success": True, "message": "Student statuses updated", "students_on_board": res.get("students_on_board", 0)}


@router.post("/driver/trips/{trip_id}/stops/{stop_id}/complete")
async def complete_stop(trip_id: str, stop_id: str, user=Depends(require_driver_or_admin)):
    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    real_stop_id = _safe_uuid(stop_id)
    if not real_stop_id:
        raise HTTPException(status_code=400, detail="Invalid stop_id")

    trip = await _verify_trip_access(valid_trip_id, user)
    institute_id = str(trip.get("institute_id") or await _resolve_effective_institute_id(user))
    actor_id = get_audit_user_uuid(user)

    res = await call_sp(
        "fn_transport_complete_stop",
        "%s::UUID, %s::UUID, %s::UUID, %s::UUID",
        (_safe_uuid(institute_id), valid_trip_id, real_stop_id, _safe_uuid(actor_id)),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("message") or "Trip not found")

    completed_stop_name = res.get("stop_name")
    now_str = str(res.get("actual_arrival") or datetime.now(timezone.utc).isoformat())

    await _broadcast_and_notify_route(
        institute_id=institute_id,
        route_id=trip.get("route_id"),
        event_type="stop_completed",
        ws_payload={
            "trip_id": valid_trip_id,
            "stop_id": real_stop_id,
            "stop_name": completed_stop_name,
            "next_stop": res.get("next_stop"),
            "actual_arrival": now_str,
        },
        notif_title=f"Bus Reached {completed_stop_name}" if completed_stop_name else None,
        notif_body=f"Institute bus arrived at {completed_stop_name}." if completed_stop_name else None,
        notif_category="trip_updates",
        reference_id=valid_trip_id,
        actor_id=user.get("id"),
    )

    return {"success": True, "message": "Stop completed", "next_stop": res.get("next_stop")}


@router.post("/driver/trips/{trip_id}/location")
async def update_trip_location(trip_id: str, payload: UpdateLocationRequest, user=Depends(require_driver_or_admin)):
    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    t_data = await _verify_trip_access(valid_trip_id, user)
    if t_data.get("status") == "paused":
        return {"success": True, "message": "Location update skipped while trip is paused"}

    institute_id = str(t_data.get("institute_id") or await _resolve_effective_institute_id(user))
    res = await call_sp(
        "fn_transport_update_trip_location",
        "%s::UUID, %s::UUID, %s::DOUBLE PRECISION, %s::DOUBLE PRECISION, %s::DOUBLE PRECISION, %s::DOUBLE PRECISION, %s::DOUBLE PRECISION, %s::TEXT, %s::INT, %s::DOUBLE PRECISION, %s::INT, %s::INT, %s::DOUBLE PRECISION",
        (
            _safe_uuid(institute_id),
            valid_trip_id,
            payload.latitude,
            payload.longitude,
            payload.speed,
            payload.heading,
            payload.accuracy_m,
            payload.live_status,
            payload.students_on_board,
            payload.bus_position_ratio,
            payload.current_stop_index,
            payload.elapsed_seconds,
            payload.distance_km,
        ),
    ) or {}
    if res.get("skipped"):
        return {"success": True, "message": res.get("message") or "Location update skipped while trip is paused"}

    now_str = str(res.get("recorded_at") or datetime.now(timezone.utc).isoformat())
    await _broadcast_and_notify_route(
        institute_id=institute_id,
        route_id=res.get("route_id") or t_data.get("route_id"),
        event_type="bus_location_updated",
        ws_payload={
            "trip_id": valid_trip_id,
            "latitude": payload.latitude,
            "longitude": payload.longitude,
            "speed": payload.speed,
            "heading": payload.heading,
            "live_status": payload.live_status or "on_route",
            "recorded_at": now_str,
        },
    )

    return {"success": True, "message": "Location and states updated"}


@router.post("/driver/trips/{trip_id}/emergency")
async def raise_emergency(trip_id: str, payload: EmergencyAlertRequest, user=Depends(require_driver_or_admin)):
    sb = get_supabase()
    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    trip = await _verify_trip_access(valid_trip_id, user)

    alert_data = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "institute_id": _safe_uuid(trip.get("institute_id")),
        "route_id": _safe_uuid(trip.get("route_id")),
        "trip_id": valid_trip_id,
        "alert_type": "Emergency",
        "severity": "critical",
        "title": payload.title,
        "message": payload.message,
        "latitude": payload.latitude,
        "longitude": payload.longitude,
        "is_resolved": False
    }, user, is_create=True, table_name="vehicle_live_alerts")
    await sb.table("vehicle_live_alerts").insert(alert_data).aexecute()
    await _broadcast_and_notify_route(
        institute_id=trip.get("institute_id"),
        route_id=trip.get("route_id"),
        event_type="emergency_alert",
        ws_payload=alert_data,
        notif_title=payload.title or "Bus Emergency Alert",
        notif_body=payload.message,
        notif_category="emergency",
        severity="critical",
        reference_id=alert_data["id"],
        actor_id=user.get("id"),
    )
    return {"success": True, "message": "Emergency alert raised", "data": alert_data}


@router.post("/driver/trips/{trip_id}/deviation")
async def raise_deviation_alert(trip_id: str, payload: DeviationAlertRequest, user=Depends(require_driver_or_admin)):
    sb = get_supabase()
    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    trip = await _verify_trip_access(valid_trip_id, user)

    alert_data = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "institute_id": _safe_uuid(trip.get("institute_id")),
        "route_id": _safe_uuid(trip.get("route_id")),
        "trip_id": valid_trip_id,
        "alert_type": "Route Deviation",
        "severity": "warning",
        "title": "Route Deviation Alert",
        "message": payload.message,
        "latitude": payload.latitude,
        "longitude": payload.longitude,
        "is_resolved": False,
    }, user, is_create=True, table_name="vehicle_live_alerts")
    await sb.table("vehicle_live_alerts").insert(alert_data).aexecute()

    try:
        curr_inc = int(trip.get("incident_count") or 0)
        await sb.table("vehicle_trips").update({"incident_count": curr_inc + 1}).eq("id", valid_trip_id).aexecute()
    except Exception:
        pass

    await _broadcast_and_notify_route(
        institute_id=trip.get("institute_id"),
        route_id=trip.get("route_id"),
        event_type="route_deviation",
        ws_payload=alert_data,
        notif_title="Route Deviation Alert",
        notif_body=payload.message,
        notif_category="route_changes",
        severity="warning",
        reference_id=alert_data["id"],
        actor_id=user.get("id"),
    )

    return {"success": True, "message": "Route deviation alert recorded", "data": alert_data}


@router.post("/driver/trips/{trip_id}/reorder")
async def reorder_stops(trip_id: str, payload: ReorderStopsRequest, user=Depends(require_driver_or_admin)):
    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    await _verify_trip_access(valid_trip_id, user)
    sb = get_supabase()
    for idx, sid in enumerate(payload.stop_ids, 1):
        await sb.table("transport_route_stops").update({"stop_order": idx}).eq("id", sid).aexecute()
    return {"success": True, "message": "Stops reordered successfully"}


@router.post("/driver/trips/{trip_id}/stops/{stop_id}/eta")
async def update_stop_eta(trip_id: str, stop_id: str, payload: UpdateStopEtaRequest, user=Depends(require_driver_or_admin)):
    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    await _verify_trip_access(valid_trip_id, user)
    sb = get_supabase()
    await sb.table("transport_route_stops").update({"estimated_arrival": payload.estimated_arrival}).eq("id", stop_id).aexecute()
    return {"success": True, "message": "Stop ETA updated successfully"}


@router.post("/driver/trips/{trip_id}/end")
async def driver_end_trip(trip_id: str, user=Depends(require_driver_or_admin)):
    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    trip = await _verify_trip_access(valid_trip_id, user)
    institute_id = str(trip.get("institute_id") or await _resolve_effective_institute_id(user))
    actor_id = get_audit_user_uuid(user)

    res = await call_sp(
        "fn_transport_driver_end_trip",
        "%s::UUID, %s::UUID, %s::UUID",
        (_safe_uuid(institute_id), valid_trip_id, _safe_uuid(actor_id)),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=404, detail=res.get("message") or "Trip not found")

    now_str = str(res.get("actual_end") or datetime.now(timezone.utc).isoformat())
    await _broadcast_and_notify_route(
        institute_id=institute_id,
        route_id=trip.get("route_id"),
        event_type="trip_completed",
        ws_payload={"trip_id": valid_trip_id, "actual_end": now_str},
        notif_title="Institute Bus Trip Completed",
        notif_body="Your institute bus trip has finished safely.",
        notif_category="trip_updates",
        reference_id=valid_trip_id,
        actor_id=user.get("id"),
    )

    return {"success": True, "message": "Trip ended successfully", "trip_status": "completed"}


@router.get("/driver/timetable")
async def get_driver_timetable(
    schedule_date: Optional[str] = Query(None),
    route_filter: Optional[str] = Query(None),
    view_mode: Optional[str] = Query("Day"),
    user=Depends(require_driver_or_admin)
):
    target_institute = await _resolve_effective_institute_id(user)
    target_date_str = schedule_date or str(date.today())
    user_id = _safe_uuid(user.get("id") if isinstance(user, dict) else getattr(user, "id", ""))
    role = (user.get("role") if isinstance(user, dict) else getattr(user, "role", "") or "").lower()
    try:
        dt_str = datetime.strptime(target_date_str[:10], "%Y-%m-%d").date().isoformat()
    except Exception:
        dt_str = date.today().isoformat()

    res_data = await call_sp(
        "fn_transport_get_driver_timetable",
        "%s::UUID, %s::UUID, %s::TEXT, %s::DATE, %s::TEXT, %s::TEXT",
        (target_institute, user_id, role, dt_str, view_mode or "Day", route_filter),
    ) or {
        "schedule": {
            "routes_assigned": 0, "total_trips": 0, "total_stops": 0,
            "total_students": 0, "total_duty_time": "0h 0m",
            "completed_trips": 0, "upcoming_trips": 0, "pending_trips": 0, "skipped_trips": 0,
        },
        "trips": [],
        "reminders": [],
        "available_routes": [],
    }
    return {"success": True, "data": res_data}


# ──────────────────────────────────────────────
# Emergency Module API Endpoints
# ──────────────────────────────────────────────

class EmergencyTriggerRequest(BaseModel):
    alert_type: Optional[str] = "SOS"
    title: Optional[str] = "SOS Alert Triggered"
    description: Optional[str] = "Emergency SOS button pressed by user"
    address: Optional[str] = None
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    severity: Optional[str] = "Critical"


class CreateEmergencyContactRequest(BaseModel):
    title: str
    role_name: str
    phone_number: str
    is_primary: Optional[bool] = False
    icon_type: Optional[str] = "admin"


class UpdateEmergencyAlertStatusRequest(BaseModel):
    status: str


@router.get("/emergency/contacts")
async def get_emergency_contacts(
    institute_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    sb = get_supabase()
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    q = sb.table("emergency_contacts").select("*").order("created_at", ascending=True)
    if target_institute:
        q = q.eq("institute_id", target_institute)
    res = await q.aexecute()
    return {"success": True, "data": res.data or []}


@router.post("/emergency/contacts")
async def create_emergency_contact(
    payload: CreateEmergencyContactRequest,
    user=Depends(require_transport_admin),
):
    sb = get_supabase()
    sid = await _resolve_effective_institute_id(user)
    contact_data = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "institute_id": sid,
        "title": payload.title,
        "role_name": payload.role_name,
        "phone_number": payload.phone_number,
        "is_primary": payload.is_primary,
        "icon_type": payload.icon_type,
    }, user, is_create=True, table_name="emergency_contacts")
    res = await sb.table("emergency_contacts").insert(contact_data).aexecute()
    return {"success": True, "message": "Emergency contact added successfully", "data": res.data[0] if res.data else contact_data}


@router.delete("/emergency/contacts/{contact_id}")
async def delete_emergency_contact(
    contact_id: str,
    user=Depends(require_transport_admin),
):
    sid = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    q = sb.table("emergency_contacts").delete().eq("id", contact_id)
    if sid:
        q = q.eq("institute_id", sid)
    await q.aexecute()
    return {"success": True, "message": "Contact removed"}


@router.get("/emergency/alerts")
async def get_emergency_alerts_history(
    institute_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    sort_by: str = Query("created_at"),
    sort_dir: Optional[str] = Query(None),
    sort_order: str = Query("DESC"),
    user=Depends(get_current_user),
):
    sb = get_supabase()
    sid = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    ea_sort_map = {
        "created_at": "created_at",
        "alert_type": "alert_type",
        "type": "alert_type",
        "location": "location",
        "address": "location",
        "status": "status",
    }
    sort_col = ea_sort_map.get((sort_by or "created_at").lower(), "created_at")
    is_asc = _norm_sort_dir(sort_dir, sort_order, "DESC") == "ASC"
    query = sb.table("emergency_alerts").select("*").order(sort_col, ascending=is_asc)
    if sid:
        query = query.eq("institute_id", sid)
    if status and status.lower() != 'all':
        query = query.eq("status", status)
    res = await query.aexecute()
    alerts_list = res.data or []

    total = len(alerts_list)
    active = sum(1 for a in alerts_list if a.get("status") == "Active")
    resolved = sum(1 for a in alerts_list if a.get("status") == "Resolved")
    cancelled = sum(1 for a in alerts_list if a.get("status") == "Cancelled")

    return {
        "success": True,
        "summary": {
            "total": total,
            "active": active,
            "resolved": resolved,
            "cancelled": cancelled,
        },
        "data": alerts_list
    }


@router.post("/emergency/sos")
async def trigger_emergency_sos(
    payload: EmergencyTriggerRequest,
    user=Depends(get_current_user),
):
    sb = get_supabase()
    sid = await _resolve_effective_institute_id(user)
    user_name = get_audit_user_identity(user)
    user_role = user.get("role") if isinstance(user, dict) else "user"
    user_phone = user.get("phone") if isinstance(user, dict) else None

    alert_obj = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "institute_id": sid,
        "user_id": get_audit_user_uuid(user),
        "user_name": user_name,
        "user_role": user_role,
        "user_phone": user_phone,
        "alert_type": payload.alert_type or "SOS",
        "title": payload.title or "Emergency SOS Triggered",
        "description": payload.description or f"Emergency alert raised by {user_name} ({user_role})",
        "address": payload.address or "GPS coordinates attached",
        "latitude": payload.latitude,
        "longitude": payload.longitude,
        "status": "Active",
        "severity": payload.severity or "Critical",
    }, user, is_create=True, table_name="emergency_alerts")

    res = await sb.table("emergency_alerts").insert(alert_obj).aexecute()
    created_alert = res.data[0] if res.data else alert_obj

    try:
        al_live = apply_audit_fields({
            "id": str(uuid.uuid4()),
            "institute_id": sid,
            "alert_type": "Emergency",
            "severity": "critical",
            "title": payload.title or "Emergency SOS Triggered",
            "message": f"SOS Alert by {user_name}: {alert_obj['address']}",
            "latitude": payload.latitude,
            "longitude": payload.longitude,
            "is_resolved": False
        }, user, is_create=True, table_name="vehicle_live_alerts")
        await sb.table("vehicle_live_alerts").insert(al_live).aexecute()
    except Exception:
        pass

    return {
        "success": True,
        "message": "Emergency SOS broadcasted successfully to Institute Admin & Control Room",
        "data": created_alert
    }


@router.put("/emergency/alerts/{alert_id}/status")
async def update_emergency_alert_status(
    alert_id: str,
    payload: UpdateEmergencyAlertStatusRequest,
    user=Depends(require_transport_admin),
):
    sid = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    now_str = datetime.now(timezone.utc).isoformat()
    update_data = {"status": payload.status}
    if payload.status == "Resolved":
        update_data["resolved_at"] = now_str
        resolved_uuid = get_audit_user_uuid(user)
        if resolved_uuid:
            update_data["resolved_by"] = resolved_uuid
    update_data = apply_audit_fields(update_data, user, is_create=False, table_name="emergency_alerts")

    q = sb.table("emergency_alerts").update(update_data).eq("id", alert_id)
    if sid:
        q = q.eq("institute_id", sid)
    await q.aexecute()
    return {"success": True, "message": f"Emergency alert status updated to {payload.status}"}


@router.get("/emergency/current-location")
async def get_emergency_current_location(
    user=Depends(get_current_user),
):
    sid = await _resolve_effective_institute_id(user)
    sb = get_supabase()
    try:
        vq = sb.table("vehicles").select("id, bus_number, registration_no, current_lat, current_lng, last_ping_at, live_status").not_.is_("current_lat", "null").order("last_ping_at", ascending=False).limit(1)
        if sid:
            vq = vq.eq("institute_id", sid)
        v_res = await vq.aexecute()
        if v_res.data:
            v = v_res.data[0]
            return {
                "success": True,
                "data": {
                    "address": f"Vehicle {v.get('registration_no') or v.get('bus_number') or 'Active'}",
                    "latitude": v.get("current_lat"),
                    "longitude": v.get("current_lng"),
                    "status": v.get("live_status") or "Live",
                    "last_updated": v.get("last_ping_at"),
                    "auto_refresh_sec": 10
                }
            }
    except Exception:
        pass
    return {"success": True, "data": None}


# ──────────────────────────────────────────────────────────────────────────────
# Student Bus Pass Verification & Route Change Request Review (Driver / Admin)
# ──────────────────────────────────────────────────────────────────────────────

class VerifyBusPassRequest(BaseModel):
    qr_token: str
    route_id: Optional[str] = None


class ReviewChangeRequestBody(BaseModel):
    status: str  # 'under_review' | 'approved' | 'rejected' | 'completed'
    remarks: Optional[str] = None


@router.post("/bus-pass/verify")
async def verify_student_bus_pass(
    payload: VerifyBusPassRequest,
    user=Depends(require_driver_or_admin),
):
    token = (payload.qr_token or "").strip()
    if "." not in token:
        return {"success": False, "valid": False, "detail": "Invalid QR token format"}

    b64_part, sig_part = token.rsplit(".", 1)
    secret = (settings.JWT_SECRET or "edushamiit-bus-pass-secret").encode("utf-8")
    expected_sig = hmac.new(secret, b64_part.encode("ascii"), hashlib.sha256).hexdigest()
    if not hmac.compare_digest(sig_part, expected_sig):
        return {"success": False, "valid": False, "detail": "Invalid or tampered QR signature"}

    try:
        padded = b64_part + "=" * ((4 - len(b64_part) % 4) % 4)
        claims = json.loads(base64.urlsafe_b64decode(padded.encode("ascii")).decode("utf-8"))
    except Exception:
        return {"success": False, "valid": False, "detail": "Malformed QR payload"}

    exp = int(claims.get("exp") or 0)
    if exp < int(datetime.now(timezone.utc).timestamp()):
        return {"success": False, "valid": False, "detail": "Bus pass QR token has expired"}

    institute_id = await _resolve_effective_institute_id(user, query_institute_id=claims.get("institute_id"))
    if institute_id and str(claims.get("institute_id")) != str(institute_id):
        return {"success": False, "valid": False, "detail": "Bus pass belongs to another institution"}

    student_id = _safe_uuid(claims.get("student_id"))
    if not student_id:
        return {"success": False, "valid": False, "detail": "Invalid student_id in pass"}

    ov = await call_sp(
        "fn_get_student_transport_overview",
        "%s::UUID, %s::UUID, %s::TEXT",
        (claims.get("institute_id"), student_id, None),
    )
    if not ov or not ov.get("success") or not ov.get("assigned"):
        return {"success": False, "valid": False, "detail": "Student does not have an active transport assignment"}

    assigned_route_id = (ov.get("assignment") or {}).get("route_id")
    route_matches = True
    if payload.route_id and str(assigned_route_id) != str(payload.route_id):
        route_matches = False

    return {
        "success": True,
        "valid": True,
        "route_matches": route_matches,
        "data": {
            "student": ov.get("student"),
            "assignment": ov.get("assignment"),
            "route": ov.get("route"),
            "my_stop_card": ov.get("my_stop_card"),
            "on_leave_today": ov.get("on_leave_today"),
        },
    }


@router.get("/change-requests")
async def list_transport_change_requests(
    status: Optional[str] = Query(None),
    institute_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    res = await call_sp(
        "fn_list_transport_change_requests",
        "%s::UUID, %s::TEXT",
        (target_institute, status),
    )
    return {"success": True, "data": (res or {}).get("data") or []}


@router.post("/change-requests/{request_id}/review")
async def review_transport_change_request(
    request_id: str,
    payload: ReviewChangeRequestBody,
    institute_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_institute = await _resolve_effective_institute_id(user, query_institute_id=institute_id)
    valid_req_id = _safe_uuid(request_id)
    if not valid_req_id:
        raise HTTPException(status_code=400, detail="Invalid request_id")
    res = await call_sp(
        "fn_review_transport_change_request",
        "%s::UUID, %s::UUID, %s::UUID, %s::TEXT, %s::TEXT",
        (target_institute, valid_req_id, get_audit_user_uuid(user), payload.status, payload.remarks),
    )
    if not res or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to review change request"))

    await _broadcast_and_notify_route(
        institute_id=target_institute,
        route_id=res.get("route_id"),
        event_type="change_request_reviewed",
        ws_payload=res,
    )
    return {"success": True, "data": res}
