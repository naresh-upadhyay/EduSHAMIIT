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

from app.middleware.auth import (
    get_current_user,
    require_any_role,
    get_public_supabase_url,
    resolve_school_id as _auth_resolve_school_id,
)
from app.services.db_pool import call_sp
from app.services.supabase_client import get_supabase
import psycopg2
from psycopg2.extras import RealDictCursor
from app.config import settings

logger = logging.getLogger(__name__)
router = APIRouter()


async def _broadcast_and_notify_route(
    school_id: Optional[str],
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

    if not notif_title or not school_id or not route_id:
        return

    try:
        sid = _safe_uuid(school_id)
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
    def _execute():
        conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=5)
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(sql, params)
                if fetch:
                    rows = cur.fetchall()
                    conn.commit()
                    return [dict(r) for r in rows]
                else:
                    conn.commit()
                    return []
        except Exception as e:
            conn.rollback()
            raise e
        finally:
            conn.close()

    return await asyncio.to_thread(_execute)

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
    "drivers": {'aadhar_no', 'address', 'assigned_vehicle_id', 'blood_group', 'created_at', 'created_by', 'date_of_birth', 'driver_code', 'email', 'experience_years', 'id', 'issuing_authority', 'joined_date', 'license_expiry_date', 'license_issue_date', 'license_no', 'license_type', 'name', 'phone', 'photo_url', 'profile_id', 'school_id', 'status', 'updated_at', 'updated_by'},
    "driver_documents": {'created_at', 'created_by', 'document_no', 'document_type', 'driver_id', 'expiry_date', 'file_name', 'file_size', 'file_url', 'id', 'issued_date', 'issuing_authority', 'school_id', 'status', 'updated_at', 'updated_by'},
    "driver_performance": {'attendance_score', 'created_at', 'created_by', 'driver_id', 'feedback_score', 'id', 'recent_feedback', 'recent_feedback_date', 'route_adherence_score', 'safety_score', 'school_id', 'trips_completed', 'updated_at', 'updated_by', 'vehicle_care_score', 'vehicle_id'},
    "driver_violations": {'created_at', 'created_by', 'date_time', 'description', 'driver_id', 'fine_amount', 'id', 'location', 'school_id', 'severity', 'status', 'updated_at', 'updated_by', 'vehicle_id', 'violation_type'},
    "driver_training": {'certificate_url', 'created_at', 'created_by', 'driver_id', 'end_date', 'end_time', 'id', 'next_due_date', 'provider', 'school_id', 'start_date', 'start_time', 'status', 'training_program', 'training_type', 'updated_at', 'updated_by'},
    "vehicles": {'bus_number', 'category_id', 'chassis_no', 'color', 'created_at', 'created_by', 'current_lat', 'current_lng', 'delay_minutes', 'driver_id', 'driver_license_no', 'driver_name', 'driver_phone', 'engine_no', 'fuel_type', 'heading', 'id', 'is_visible', 'last_ping_at', 'live_status', 'luggage_capacity', 'make_model', 'model', 'notes', 'odometer_km', 'permit_no', 'puc_no', 'registration_no', 'school_id', 'seating_capacity', 'speed', 'status', 'students_on_board', 'total_capacity', 'transmission', 'updated_at', 'updated_by', 'vehicle_no', 'vehicle_type', 'year', 'year_of_mfg'},
    "vehicle_categories": {'capacity', 'category_code', 'created_at', 'created_by', 'description', 'fuel_type', 'id', 'luggage_capacity', 'name', 'school_id', 'status', 'transmission', 'updated_at', 'updated_by'},
    "vehicle_documents": {'created_at', 'created_by', 'document_name', 'document_no', 'document_type', 'document_url', 'expiry_date', 'id', 'issued_date', 'policy_no', 'provider', 'remarks', 'school_id', 'status', 'updated_at', 'updated_by', 'uploaded_by', 'uploaded_on', 'vehicle_id'},
    "vehicle_insurance_fitness": {'certificate_copy_url', 'created_at', 'created_by', 'days_left', 'fitness_cert_no', 'fitness_expiry', 'fitness_status', 'id', 'insurance_expiry', 'insurance_start', 'insurance_status', 'issuing_authority', 'permit_expiry', 'permit_no', 'policy_no', 'policy_type', 'pollution_cert_no', 'pollution_expiry', 'pollution_status', 'premium_amount', 'provider', 'puc_no', 'school_id', 'updated_at', 'updated_by', 'vehicle_id'},
    "vehicle_maintenance": {'completion_date', 'cost', 'created_at', 'created_by', 'description', 'id', 'odometer_km', 'school_id', 'service_date', 'service_type', 'status', 'updated_at', 'updated_by', 'vehicle_id', 'vendor_workshop'},
    "vehicle_fuel_logs": {'created_at', 'created_by', 'filled_at', 'fuel_type', 'id', 'notes', 'odometer_km', 'quantity_liters', 'receipt_no', 'school_id', 'station_name', 'total_cost', 'updated_at', 'updated_by', 'vehicle_id'},
    "vehicle_live_alerts": {'alert_type', 'created_at', 'created_by', 'id', 'is_resolved', 'latitude', 'longitude', 'message', 'resolved_at', 'resolved_by', 'route_id', 'school_id', 'severity', 'title', 'trip_id', 'updated_at', 'updated_by'},
    "vehicle_trips": {'actual_end', 'actual_start', 'bus_position_ratio', 'cancellation_reason', 'cancelled_dates', 'created_at', 'created_by', 'current_lat', 'current_lng', 'current_stop_index', 'days', 'delay_minutes', 'distance_km', 'elapsed_seconds', 'end_date', 'end_time', 'id', 'incident_count', 'notes', 'route_id', 'schedule_id', 'schedule_instance_date', 'scheduled_start', 'school_id', 'start_date', 'start_time', 'status', 'students_count', 'trip_type', 'updated_at', 'updated_by', 'vehicle_id'},
    "gps_devices": {'battery_level', 'created_at', 'created_by', 'current_location', 'device_id', 'expiry_date', 'firmware_version', 'id', 'imei_no', 'installation_date', 'installed_by', 'last_seen', 'model', 'operator', 'school_id', 'signal_strength_pct', 'sim_no', 'status', 'updated_at', 'updated_by', 'vehicle_id'},
    "transport_routes": {'area_zone', 'assistant_name', 'assistant_phone', 'avg_speed_kmh', 'created_at', 'created_by', 'delay_minutes', 'distance_km', 'driver_id', 'end_time', 'id', 'is_visible', 'latitude', 'live_status', 'longitude', 'next_stop', 'next_stop_eta', 'route_code', 'route_name', 'route_type', 'school_id', 'start_time', 'status', 'students_on_board', 'updated_at', 'updated_by', 'vehicle_id'},
    "transport_route_stops": {'created_at', 'created_by', 'distance_from_prev_km', 'estimated_arrival', 'id', 'landmark', 'latitude', 'longitude', 'radius_meters', 'route_id', 'school_id', 'status', 'stop_code', 'stop_name', 'stop_order', 'stop_type', 'travel_time_mins', 'updated_at', 'updated_by'},
    "bus_stops": {'estimated_arrival', 'id', 'is_student_stop', 'latitude', 'longitude', 'route_id', 'school_id', 'stop_name', 'stop_order'},
    "student_transport": {'assigned_at', 'created_by', 'id', 'route_id', 'school_id', 'seat_no', 'stop_id', 'student_id', 'transport_route_id', 'transport_stop_id', 'updated_at', 'updated_by'},
    "emergency_contacts": {'created_at', 'created_by', 'icon_type', 'id', 'is_primary', 'phone_number', 'role_name', 'school_id', 'title', 'updated_at', 'updated_by'},
    "emergency_alerts": {'address', 'alert_type', 'created_at', 'created_by', 'description', 'id', 'latitude', 'longitude', 'resolved_at', 'resolved_by', 'school_id', 'severity', 'status', 'title', 'updated_at', 'updated_by', 'user_id', 'user_name', 'user_phone', 'user_role'},
    "profiles": {'address', 'avatar_url', 'blood_group', 'created_at', 'date_of_birth', 'email', 'full_name', 'id', 'phone', 'role', 'school_id', 'status', 'updated_at', 'user_id'}
}

def sanitize_table_data(table_name: str, data: dict) -> dict:
    if table_name in TABLE_COLUMNS:
        return {k: v for k, v in data.items() if k in TABLE_COLUMNS[table_name]}
    return data

def apply_audit_fields(data: dict, user: Any, is_create: bool = True, table_name: Optional[str] = None) -> dict:
    now_iso = datetime.utcnow().isoformat() + "Z"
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


def _resolve_school_id(user, payload=None, query_school_id=None):
    explicit = query_school_id or (payload.get("school_id") if isinstance(payload, dict) else None)
    return _auth_resolve_school_id(user, explicit_school_id=explicit)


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
    school_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    """Returns aggregated KPIs for the Vehicle Live Dashboard with fast DB pooling."""
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    try:
        res = await sb.rpc("get_vehicle_dashboard_summary", {
            "p_school_id": target_school
        }).aexecute()
        summary = res.data if res.data else {}
        if isinstance(summary, list) and len(summary) > 0:
            summary = summary[0]
    except Exception:
        summary = await _compute_summary_manually(target_school)

    return {"success": True, "data": summary}


@router.post("/diagnostics")
async def save_diagnostics(payload: dict, user=Depends(require_driver_or_admin)):
    logger.debug("Transport frontend diagnostics from %s: %s", get_audit_user_identity(user), payload)
    return {"success": True}


async def _compute_summary_manually(school_id: Optional[str]):
    """Superfast pooled SQL aggregation for summary metrics."""
    v_sql = """
        SELECT 
            COUNT(*) as total_vehicles,
            COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'on_route' THEN 1 ELSE 0 END), 0) as on_route,
            COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'at_school' THEN 1 ELSE 0 END), 0) as at_school,
            COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'returning' THEN 1 ELSE 0 END), 0) as returning,
            COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) = 'delayed' OR COALESCE(delay_minutes, 0) > 5 THEN 1 ELSE 0 END), 0) as delayed,
            COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) IN ('offline', '') THEN 1 ELSE 0 END), 0) as offline,
            COALESCE(SUM(CASE WHEN LOWER(COALESCE(live_status, 'offline')) IN ('idle', 'paused', 'maintenance') THEN 1 ELSE 0 END), 0) as idle,
            COALESCE(SUM(COALESCE(students_on_board, 0)), 0) as students_on_board
        FROM vehicles
        WHERE (%s IS NULL OR school_id::text = %s);
    """
    v_rows = await exec_raw_sql(v_sql, (school_id, school_id), fetch=True)
    v_res = v_rows[0] if v_rows else {}

    t_sql = """
        SELECT 
            COALESCE(SUM(CASE WHEN LOWER(status) IN ('in_progress', 'paused') THEN 1 ELSE 0 END), 0) as active_trips,
            COALESCE(SUM(CASE WHEN LOWER(status) = 'completed'
                AND DATE(COALESCE(actual_end, updated_at, created_at) AT TIME ZONE 'Asia/Kolkata') = DATE(NOW() AT TIME ZONE 'Asia/Kolkata')
                THEN 1 ELSE 0 END), 0) as completed_trips_today
        FROM vehicle_trips
        WHERE (%s IS NULL OR school_id::text = %s);
    """
    t_rows = await exec_raw_sql(t_sql, (school_id, school_id), fetch=True)
    t_res = t_rows[0] if t_rows else {}

    a_sql = """
        SELECT 
            COALESCE(SUM(CASE WHEN LOWER(severity) = 'critical' THEN 1 ELSE 0 END), 0) as critical_alerts,
            COALESCE(SUM(CASE WHEN LOWER(severity) = 'warning' THEN 1 ELSE 0 END), 0) as warning_alerts
        FROM vehicle_live_alerts
        WHERE (is_resolved = False OR is_resolved IS NULL) AND (%s IS NULL OR school_id::text = %s);
    """
    a_rows = await exec_raw_sql(a_sql, (school_id, school_id), fetch=True)
    a_res = a_rows[0] if a_rows else {}

    return {
        "total_vehicles": int(v_res.get("total_vehicles") or 0),
        "on_route": int(v_res.get("on_route") or 0),
        "at_school": int(v_res.get("at_school") or 0),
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


# ──────────────────────────────────────────────
# Vehicles
# ──────────────────────────────────────────────

@router.get("/vehicles")
async def list_vehicles(
    school_id: Optional[str] = Query(None),
    live_status: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=500),
    user=Depends(require_transport_admin),
):
    """List vehicles with category specs, assigned driver/route info, and latest GPS telemetry."""
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()

    q_veh = sb.table("vehicles").select("*")
    if target_school:
        q_veh = q_veh.eq("school_id", target_school)
    if live_status:
        q_veh = q_veh.eq("live_status", live_status)

    veh_res = await q_veh.aexecute()
    vehicles = [_enrich_vehicle_dict(v) for v in (veh_res.data or [])]

    # Join categories scoped to target_school
    try:
        cat_q = sb.table("vehicle_categories").select("*")
        if target_school:
            cat_q = cat_q.eq("school_id", target_school)
        cats_res = await cat_q.aexecute()
        cats_list = cats_res.data or []
        cat_map_by_id = {str(c["id"]): c for c in cats_list if c.get("id")}
        cat_map_by_name = {c["name"].lower().strip(): c for c in cats_list if c.get("name")}
        cat_map_by_code = {c["category_code"].lower().strip(): c for c in cats_list if c.get("category_code")}

        for v in vehicles:
            cid = str(v.get("category_id")) if v.get("category_id") else None
            vtype = (v.get("vehicle_type") or "").lower().strip()
            matched_cat = cat_map_by_id.get(cid) if cid else None
            if not matched_cat and vtype:
                matched_cat = cat_map_by_name.get(vtype) or cat_map_by_code.get(vtype)
            if matched_cat:
                v["category_id"] = matched_cat.get("id")
                v["category_name"] = matched_cat.get("name")
                v["category_code"] = matched_cat.get("category_code")
                v["vehicle_type"] = v.get("vehicle_type") or matched_cat.get("name")
                v["fuel_type"] = v.get("fuel_type") or matched_cat.get("fuel_type") or "Diesel"
                v["total_capacity"] = v.get("total_capacity") or matched_cat.get("capacity") or 52
                v["transmission"] = v.get("transmission") or matched_cat.get("transmission") or "Manual"
                v["luggage_capacity"] = v.get("luggage_capacity") or matched_cat.get("luggage_capacity") or "500 L"
    except Exception as e:
        logger.warning(f"Error joining vehicle categories: {e}")

    # Join route & driver metadata scoped to target_school
    try:
        rt_q = sb.table("transport_routes").select("id, route_name, route_code, vehicle_id, driver_id, next_stop, next_stop_eta, students_on_board, live_status")
        if target_school:
            rt_q = rt_q.eq("school_id", target_school)
        rt_res = await rt_q.aexecute()
        routes_by_vid = {}
        for r in (rt_res.data or []):
            r_vid = str(r.get("vehicle_id")) if r.get("vehicle_id") else None
            if r_vid and r_vid not in routes_by_vid:
                routes_by_vid[r_vid] = r

        drv_q = sb.table("drivers").select("id, name, phone, license_no, assigned_vehicle_id")
        if target_school:
            drv_q = drv_q.eq("school_id", target_school)
        drv_res = await drv_q.aexecute()
        drv_by_vid = {}
        drv_by_id = {}
        for d in (drv_res.data or []):
            drv_by_id[str(d["id"])] = d
            if d.get("assigned_vehicle_id"):
                drv_by_vid[str(d["assigned_vehicle_id"])] = d

        for v in vehicles:
            vid = str(v.get("id"))
            r = routes_by_vid.get(vid)
            if r:
                v["route_id"] = v.get("route_id") or r.get("id")
                v["route_name"] = v.get("route_name") or r.get("route_name")
                v["route_code"] = v.get("route_code") or r.get("route_code")
                if not v.get("next_stop") and r.get("next_stop"):
                    v["next_stop"] = r.get("next_stop")
                if not v.get("next_stop_eta") and r.get("next_stop_eta"):
                    v["next_stop_eta"] = r.get("next_stop_eta")
            d = drv_by_id.get(str(v.get("driver_id"))) if v.get("driver_id") else drv_by_vid.get(vid)
            if not d and r and r.get("driver_id"):
                d = drv_by_id.get(str(r.get("driver_id")))
            if d:
                v["driver_id"] = v.get("driver_id") or d.get("id")
                v["driver_name"] = v.get("driver_name") or d.get("name")
                v["driver_phone"] = v.get("driver_phone") or d.get("phone")
    except Exception as e:
        logger.warning(f"Error joining routes/drivers onto vehicles: {e}")

    if search:
        s = search.lower()
        vehicles = [
            v for v in vehicles
            if s in (v.get("bus_number") or "").lower()
            or s in (v.get("driver_name") or "").lower()
            or s in (v.get("registration_no") or "").lower()
            or s in (v.get("route_name") or "").lower()
        ]

    # Attach latest GPS location from vehicle_location_logs (and fallback to vehicles.current_lat/lng)
    vehicle_ids = [v["id"] for v in vehicles if v.get("id")]
    locations_map = {}
    if vehicle_ids:
        try:
            locs_res = await sb.table("vehicle_location_logs").select("*").in_(
                "vehicle_id", vehicle_ids
            ).order("recorded_at", ascending=False).limit(max(len(vehicle_ids) * 3, 50)).aexecute()
            for loc in (locs_res.data or []):
                vid = loc.get("vehicle_id")
                if vid and vid not in locations_map:
                    locations_map[vid] = loc
        except Exception as e:
            logger.warning(f"Error fetching vehicle_location_logs: {e}")

    for v in vehicles:
        loc = locations_map.get(v.get("id"))
        if not loc and v.get("current_lat") is not None and v.get("current_lng") is not None:
            loc = {
                "vehicle_id": v.get("id"),
                "latitude": v.get("current_lat"),
                "longitude": v.get("current_lng"),
                "speed": v.get("speed") or 0,
                "heading": v.get("heading") or 0,
                "recorded_at": v.get("last_ping_at") or v.get("updated_at"),
            }
        v["current_location"] = loc
        v["latest_location"] = loc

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
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("vehicles").select("*").eq("id", vehicle_id)
    if target_school:
        q = q.eq("school_id", target_school)
    v = (await q.maybe_single().aexecute()).data
    if not v:
        raise HTTPException(status_code=404, detail="Vehicle not found")
    v = _enrich_vehicle_dict(v)

    locs = []
    try:
        locs = (await sb.table("vehicle_location_logs").select("*").eq(
            "vehicle_id", vehicle_id
        ).order("recorded_at", ascending=False).limit(50).aexecute()).data or []
    except Exception as e:
        logger.warning(f"Error fetching location history: {e}")

    trips = []
    try:
        trips = (await sb.table("vehicle_trips").select("*").eq(
            "vehicle_id", vehicle_id
        ).order("created_at", ascending=False).limit(10).aexecute()).data or []
    except Exception as e:
        logger.warning(f"Error fetching vehicle trips: {e}")

    alerts = (await sb.table("vehicle_live_alerts").select("*").eq(
        "route_id", vehicle_id
    ).eq("is_resolved", False).order("created_at", ascending=False).aexecute()).data or []

    return {
        "success": True,
        "data": {
            "vehicle": v,
            "location_history": locs,
            "recent_trips": trips,
            "active_alerts": alerts,
        },
    }


@router.put("/vehicles/{vehicle_id}")
async def update_vehicle(vehicle_id: str, payload: dict, user=Depends(require_transport_admin)):
    """Update vehicle metadata and live status with automatic UUID audit fields."""
    target_school = _resolve_school_id(user, payload)
    sb = get_supabase()
    data = dict(payload)

    # Verify vehicle exists and belongs to school
    v_rows = await exec_raw_sql(
        "SELECT * FROM vehicles WHERE id::text = %s AND (%s IS NULL OR school_id::text = %s) LIMIT 1;",
        (vehicle_id, target_school, target_school),
        fetch=True,
    )
    if not v_rows:
        raise HTTPException(status_code=404, detail="Vehicle not found")
    v_existing = v_rows[0]

    # 1. Resolve vehicle category if vehicle_type, category_id, or category_name is passed
    vtype_val = data.get("vehicle_type") or data.get("category_name")
    cat_id_val = data.get("category_id")
    try:
        cat_q = sb.table("vehicle_categories").select("*")
        if target_school:
            cat_q = cat_q.eq("school_id", target_school)
        cats_list = (await cat_q.aexecute()).data or []
        matched_cat = None
        if cat_id_val:
            matched_cat = next((c for c in cats_list if str(c.get("id")) == str(cat_id_val)), None)
        if not matched_cat and vtype_val:
            vtype_clean = str(vtype_val).lower().strip()
            matched_cat = next((c for c in cats_list if (c.get("name") or "").lower().strip() == vtype_clean or (c.get("category_code") or "").lower().strip() == vtype_clean), None)
        if matched_cat:
            data["category_id"] = matched_cat.get("id")
            data["vehicle_type"] = matched_cat.get("name")
            data["fuel_type"] = data.get("fuel_type") or matched_cat.get("fuel_type") or "Diesel"
            cap = data.get("total_capacity") or data.get("seating_capacity") or matched_cat.get("capacity") or 52
            data["total_capacity"] = int(cap)
            data["seating_capacity"] = int(cap)
    except Exception as e:
        logger.warning(f"Error matching vehicle category on update: {e}")

    # 2. Driver assignment handling (only when driver_id explicitly passed)
    if "driver_id" in payload:
        drv_id = payload.get("driver_id")
        if not drv_id or str(drv_id).lower() in ("none", "null", ""):
            data["driver_id"] = None
            data["driver_name"] = None
            data["driver_phone"] = None
            data["driver_license_no"] = None
            await exec_raw_sql("UPDATE drivers SET assigned_vehicle_id = NULL WHERE assigned_vehicle_id::text = %s;", (vehicle_id,), fetch=False)
        else:
            drv_rows = await exec_raw_sql(
                "SELECT * FROM drivers WHERE (id::text = %s OR profile_id::text = %s) AND (%s IS NULL OR school_id::text = %s) LIMIT 1;",
                (str(drv_id), str(drv_id), target_school, target_school),
                fetch=True,
            )
            if not drv_rows:
                raise HTTPException(status_code=404, detail="Selected driver not found")
            d = drv_rows[0]
            data["driver_id"] = d.get("id")
            data["driver_name"] = d.get("name")
            data["driver_phone"] = d.get("phone")
            data["driver_license_no"] = d.get("license_no")
            await exec_raw_sql("UPDATE drivers SET assigned_vehicle_id = NULL WHERE assigned_vehicle_id::text = %s AND id::text != %s AND school_id = %s::uuid;", (vehicle_id, str(d.get("id")), school_id), fetch=False)
            await exec_raw_sql("UPDATE drivers SET assigned_vehicle_id = %s::uuid WHERE id::text = %s AND school_id = %s::uuid;", (vehicle_id, str(d.get("id")), school_id), fetch=False)

    # 3. Map friendly/legacy aliases to real schema columns
    if data.get("registration_no") or data.get("bus_number"):
        data["vehicle_no"] = data.get("vehicle_no") or data.get("registration_no") or data.get("bus_number")
    if data.get("model") and not data.get("make_model"):
        data["make_model"] = data["model"]
    if data.get("year_of_mfg") is not None:
        try:
            yr = int(data["year_of_mfg"])
            data["year_of_mfg"] = yr
            data["year"] = yr
        except Exception:
            data.pop("year_of_mfg", None)
    if data.get("total_capacity") is not None:
        try:
            cap = int(data["total_capacity"])
            data["total_capacity"] = cap
            data["seating_capacity"] = cap
        except Exception:
            data.pop("total_capacity", None)

    existing_notes = {}
    if v_existing.get("notes"):
        try:
            parsed_notes = json.loads(v_existing["notes"])
            if isinstance(parsed_notes, dict):
                existing_notes = parsed_notes
        except Exception:
            pass

    veh_columns = TABLE_COLUMNS["vehicles"] - {"id", "school_id", "created_at", "created_by", "notes"}
    veh_update_params = {}
    for k, val in data.items():
        if k in veh_columns and k != "updated_at":
            veh_update_params[k] = val
        elif k not in ("id", "school_id", "created_at", "created_by", "updated_at", "updated_by"):
            existing_notes[k] = val

    audit_uuid = get_audit_user_uuid(user)
    if audit_uuid:
        veh_update_params["updated_by"] = audit_uuid
    veh_update_params["notes"] = json.dumps(existing_notes)

    veh_set_clauses = [f"{k} = %s" for k in veh_update_params.keys()]
    veh_params = list(veh_update_params.values())
    veh_set_clauses.append("updated_at = NOW()")
    veh_params.append(vehicle_id)
    veh_params.append(school_id)

    sql_veh = f"UPDATE vehicles SET {', '.join(veh_set_clauses)} WHERE id::text = %s AND school_id = %s::uuid;"
    try:
        await exec_raw_sql(sql_veh, tuple(veh_params), fetch=False)
    except Exception as e:
        logger.error(f"Error updating vehicle {vehicle_id}: {e}")
        raise HTTPException(status_code=400, detail=f"Failed to update vehicle: {str(e)}")

    return {"success": True, "message": "Vehicle updated successfully"}


@router.post("/vehicles")
async def create_vehicle(payload: dict, user=Depends(require_transport_admin)):
    """Create a new vehicle into vehicles table with proper NOT NULL fields and audit tracking."""
    sb = get_supabase()
    data = dict(payload)
    vehicle_id = str(uuid.uuid4())
    school_id = _resolve_school_id(user, data)

    reg_no = (data.get("registration_no") or data.get("vehicle_no") or data.get("bus_number") or "").strip()
    bus_no = (data.get("bus_number") or reg_no or f"BUS-{vehicle_id[:4].upper()}").strip()
    vehicle_no = reg_no or bus_no

    vtype_val = data.get("vehicle_type") or data.get("category_name")
    cat_id_val = data.get("category_id")
    matched_cat = None
    try:
        cat_q = sb.table("vehicle_categories").select("*")
        if school_id:
            cat_q = cat_q.eq("school_id", school_id)
        cats_list = (await cat_q.aexecute()).data or []
        if cat_id_val:
            matched_cat = next((c for c in cats_list if str(c.get("id")) == str(cat_id_val)), None)
        if not matched_cat and vtype_val:
            vtype_clean = str(vtype_val).lower().strip()
            matched_cat = next((c for c in cats_list if (c.get("name") or "").lower().strip() == vtype_clean or (c.get("category_code") or "").lower().strip() == vtype_clean), None)
    except Exception:
        pass

    cap = int(data.get("total_capacity") or data.get("seating_capacity") or (matched_cat.get("capacity") if matched_cat else 52) or 52)
    yr = None
    if data.get("year_of_mfg") is not None or data.get("year") is not None:
        try:
            yr = int(data.get("year_of_mfg") or data.get("year"))
        except Exception:
            yr = None

    veh_record = {
        "id": vehicle_id,
        "school_id": school_id,
        "vehicle_no": vehicle_no,
        "bus_number": bus_no,
        "registration_no": reg_no or bus_no,
        "vehicle_type": (matched_cat.get("name") if matched_cat else None) or data.get("vehicle_type") or "Standard Bus",
        "category_id": matched_cat.get("id") if matched_cat else _safe_uuid(data.get("category_id")),
        "status": data.get("status") or "Active",
        "live_status": data.get("live_status") or "offline",
        "total_capacity": cap,
        "seating_capacity": cap,
        "fuel_type": data.get("fuel_type") or (matched_cat.get("fuel_type") if matched_cat else None) or "Diesel",
        "transmission": data.get("transmission") or (matched_cat.get("transmission") if matched_cat else None) or "Manual",
        "luggage_capacity": data.get("luggage_capacity") or (matched_cat.get("luggage_capacity") if matched_cat else None) or "500 L",
        "chassis_no": data.get("chassis_no"),
        "engine_no": data.get("engine_no"),
        "model": data.get("model") or data.get("make_model"),
        "make_model": data.get("make_model") or data.get("model"),
        "year": yr,
        "year_of_mfg": yr,
        "color": data.get("color"),
        "puc_no": data.get("puc_no"),
        "permit_no": data.get("permit_no"),
        "odometer_km": int(data.get("odometer_km") or 0),
        "driver_id": _safe_uuid(data.get("driver_id")),
        "driver_name": data.get("driver_name"),
        "driver_phone": data.get("driver_phone"),
        "notes": json.dumps(data),
    }
    veh_record = apply_audit_fields(veh_record, user, is_create=True, table_name="vehicles")

    try:
        res = await sb.table("vehicles").insert(veh_record).aexecute()
        created = res.data[0] if res.data else veh_record
    except Exception as e:
        logger.error(f"Error inserting into vehicles: {e}")
        raise HTTPException(status_code=400, detail=f"Failed to create vehicle: {str(e)}")

    return {"success": True, "data": _enrich_vehicle_dict(created)}


@router.delete("/vehicles/{vehicle_id}")
async def delete_vehicle(vehicle_id: str, user=Depends(require_transport_admin)):
    """Delete a vehicle safely after checking active trips and unlinking routes/drivers."""
    target_school = _resolve_school_id(user)
    active_trips = await exec_raw_sql(
        "SELECT id FROM vehicle_trips WHERE vehicle_id::text = %s AND status IN ('in_progress', 'paused') LIMIT 1;",
        (vehicle_id,),
        fetch=True,
    )
    if active_trips:
        raise HTTPException(status_code=400, detail="Cannot delete vehicle while a trip is in progress or paused.")

    await exec_raw_sql("DELETE FROM vehicle_location_logs WHERE vehicle_id::text = %s;", (vehicle_id,), fetch=False)
    await exec_raw_sql("DELETE FROM vehicle_fuel_logs WHERE vehicle_id::text = %s;", (vehicle_id,), fetch=False)
    await exec_raw_sql("DELETE FROM vehicle_maintenance WHERE vehicle_id::text = %s;", (vehicle_id,), fetch=False)
    await exec_raw_sql("DELETE FROM vehicle_documents WHERE vehicle_id::text = %s;", (vehicle_id,), fetch=False)
    await exec_raw_sql("DELETE FROM vehicle_insurance_fitness WHERE vehicle_id::text = %s;", (vehicle_id,), fetch=False)
    await exec_raw_sql("UPDATE gps_devices SET vehicle_id = NULL WHERE vehicle_id::text = %s;", (vehicle_id,), fetch=False)
    await exec_raw_sql("UPDATE transport_routes SET vehicle_id = NULL WHERE vehicle_id::text = %s;", (vehicle_id,), fetch=False)
    await exec_raw_sql("UPDATE vehicle_trips SET vehicle_id = NULL WHERE vehicle_id::text = %s;", (vehicle_id,), fetch=False)
    await exec_raw_sql("UPDATE drivers SET assigned_vehicle_id = NULL WHERE assigned_vehicle_id::text = %s;", (vehicle_id,), fetch=False)
    await exec_raw_sql(
        "DELETE FROM vehicles WHERE id::text = %s AND (%s IS NULL OR school_id::text = %s);",
        (vehicle_id, target_school, target_school),
        fetch=False,
    )
    return {"success": True, "message": "Vehicle deleted successfully"}


@router.post("/vehicles/{vehicle_id}/location")
async def update_vehicle_location(vehicle_id: str, payload: dict, user=Depends(require_driver_or_admin)):
    """Push a new GPS location point for a vehicle into vehicle_location_logs and update live state."""
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    if payload.get("latitude") is None or payload.get("longitude") is None:
        raise HTTPException(status_code=400, detail="latitude and longitude required")

    v_q = sb.table("vehicles").select("school_id").eq("id", vehicle_id)
    if target_school:
        v_q = v_q.eq("school_id", target_school)
    v_data = (await v_q.maybe_single().aexecute()).data
    if not v_data:
        raise HTTPException(status_code=404, detail="Vehicle not found")

    now_iso = datetime.utcnow().isoformat() + "Z"
    log_data = {
        "id": str(uuid.uuid4()),
        "school_id": v_data["school_id"],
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
    school_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    """Fetch driver leave applications scoped to the school."""
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    dq = sb.table("drivers").select("id, profile_id, name, driver_code")
    if target_school:
        dq = dq.eq("school_id", target_school)
    drivers_res = await dq.aexecute()
    drivers = drivers_res.data or []
    prof_to_driver = {}
    for d in drivers:
        if d.get("id"):
            prof_to_driver[str(d["id"])] = d
        if d.get("profile_id"):
            prof_to_driver[str(d["profile_id"])] = d

    lq = sb.table("leave_applications").select("*").in_("status", ["approved", "pending"])
    if target_school:
        lq = lq.eq("school_id", target_school)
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


@router.get("/trips")
async def list_trips(
    school_id: Optional[str] = Query(None),
    route_id: Optional[str] = Query(None),
    trip_date: Optional[str] = Query(None),
    today: bool = Query(False),
    status: Optional[str] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(100, ge=1, le=500),
    user=Depends(require_transport_admin),
):
    sb = get_supabase()
    q = sb.table("vehicle_trips").select("*").order("created_at", ascending=False)

    target_school = _resolve_school_id(user, query_school_id=school_id)
    if target_school:
        q = q.eq("school_id", target_school)
    if route_id:
        q = q.eq("route_id", route_id)
    if status:
        q = q.eq("status", status.lower())

    trips = (await q.aexecute()).data or []

    try:
        rq = sb.table("transport_routes").select("*")
        dq = sb.table("drivers").select("id, name, driver_code, phone")
        vq = sb.table("vehicles").select("id, bus_number, registration_no, vehicle_no")
        if target_school:
            rq = rq.eq("school_id", target_school)
            dq = dq.eq("school_id", target_school)
            vq = vq.eq("school_id", target_school)
        r_res, d_res, v_res = await asyncio.gather(rq.aexecute(), dq.aexecute(), vq.aexecute())
        r_map = {str(r["id"]): r for r in (r_res.data or []) if r.get("id")}
        d_map = {str(d["id"]): d for d in (d_res.data or []) if d.get("id")}
        v_map = {str(v["id"]): _enrich_vehicle_dict(v) for v in (v_res.data or []) if v.get("id")}

        for t in trips:
            rid = str(t.get("route_id")) if t.get("route_id") else None
            vid = str(t.get("vehicle_id")) if t.get("vehicle_id") else None
            did = str(t.get("driver_id")) if t.get("driver_id") else None
            r_obj = dict(r_map[rid]) if (rid and rid in r_map) else {}
            if not did and r_obj.get("driver_id"):
                did = str(r_obj["driver_id"])
            if not vid and r_obj.get("vehicle_id"):
                vid = str(r_obj["vehicle_id"])
            if vid and vid in v_map:
                v_obj = v_map[vid]
                r_obj.setdefault("registration_no", v_obj.get("registration_no") or v_obj.get("bus_number"))
                r_obj.setdefault("bus_number", v_obj.get("bus_number") or v_obj.get("registration_no"))
                t["vehicles"] = v_obj
            if did and did in d_map:
                d_obj = d_map[did]
                r_obj.setdefault("driver_name", d_obj.get("name"))
                t["drivers"] = d_obj
            if r_obj:
                t["transport_routes"] = r_obj
                t["bus_routes"] = r_obj
    except Exception as e:
        logger.warning(f"Error enriching trips: {e}")

    effective_date = date.today().isoformat() if today and not trip_date else trip_date
    if effective_date:
        try:
            d = datetime.strptime(effective_date, "%Y-%m-%d").date()
            trips = [
                t for t in trips
                if (t.get("schedule_instance_date") and str(t["schedule_instance_date"])[:10] == str(d))
                or (t.get("start_date") and str(t["start_date"])[:10] == str(d))
                or (t.get("scheduled_start") and datetime.fromisoformat(str(t["scheduled_start"]).replace("Z", "+00:00")).date() == d)
            ]
        except Exception:
            pass

    total = len(trips)
    start = (page - 1) * page_size
    paginated = trips[start: start + page_size]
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
    school_id = _resolve_school_id(user, payload)

    if route_id and not vehicle_id:
        r_res = await sb.table("transport_routes").select("vehicle_id, driver_id").eq("id", route_id).maybe_single().aexecute()
        if r_res and r_res.data:
            vehicle_id = _safe_uuid(r_res.data.get("vehicle_id"))
            driver_id = driver_id or _safe_uuid(r_res.data.get("driver_id"))

    trip_id = str(uuid.uuid4())
    data = {
        "id": trip_id,
        "school_id": school_id,
        "route_id": route_id,
        "vehicle_id": vehicle_id,
        "driver_id": driver_id,
        "trip_type": (payload.get("trip_type") or "pickup").lower(),
        "status": (payload.get("status") or "scheduled").lower(),
        "scheduled_start": (payload.get("scheduled_start") or datetime.utcnow().isoformat())[:19],
        "start_time": payload.get("start_time", "06:30 AM"),
        "end_time": payload.get("end_time", "09:30 AM"),
        "start_date": payload.get("start_date", datetime.utcnow().isoformat()[:10]),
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
    target_school = _resolve_school_id(user, payload)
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
        if target_school:
            q = q.eq("school_id", target_school)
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
    school_id: Optional[str] = Query(None),
    route_id: Optional[str] = Query(None),
    severity: Optional[str] = Query(None),
    is_resolved: Optional[bool] = Query(None),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("vehicle_live_alerts").select("*").order("created_at", ascending=False)

    if target_school:
        q = q.eq("school_id", target_school)
    if route_id:
        q = q.eq("route_id", route_id)
    if severity:
        q = q.eq("severity", severity)
    if is_resolved is not None:
        q = q.eq("is_resolved", is_resolved)

    alerts = (await q.aexecute()).data or []
    try:
        rq = sb.table("transport_routes").select("*")
        if target_school:
            rq = rq.eq("school_id", target_school)
        r_res = await rq.aexecute()
        r_map = {str(r["id"]): _enrich_vehicle_dict(r) for r in (r_res.data or []) if r.get("id")}
        for a in alerts:
            rid = str(a.get("route_id")) if a.get("route_id") else None
            if rid and rid in r_map:
                a["transport_routes"] = r_map[rid]
                a["bus_routes"] = r_map[rid]
    except Exception:
        pass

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

    school_id = _resolve_school_id(user, payload)
    data = {
        "id": str(uuid.uuid4()),
        "school_id": school_id,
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
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    user_name = get_audit_user_identity(user)
    update_payload = {
        "is_resolved": True,
        "resolved_at": datetime.utcnow().isoformat(),
        "resolved_by": payload.get("resolved_by") or user_name,
    }
    update_payload = apply_audit_fields(update_payload, user, is_create=False, table_name="vehicle_live_alerts")
    q = sb.table("vehicle_live_alerts").update(update_payload).eq("id", alert_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Alert resolved"}


@router.delete("/alerts/{alert_id}")
async def delete_alert(alert_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("vehicle_live_alerts").delete().eq("id", alert_id)
    if target_school:
        q = q.eq("school_id", target_school)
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
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    try:
        q = sb.table("vehicle_location_logs").select("*").eq("vehicle_id", vehicle_id)
        if target_school:
            q = q.eq("school_id", target_school)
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
    school_id: Optional[str] = Query(None),
    limit: int = Query(5, ge=1, le=20),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    vq = sb.table("vehicles").select("*").gt("delay_minutes", 0).order("delay_minutes", ascending=False).limit(limit)
    if target_school:
        vq = vq.eq("school_id", target_school)
    delayed_vehicles = (await vq.aexecute()).data or []

    if not delayed_vehicles:
        # Also inspect active/recent trips with delay_minutes > 0
        tq = sb.table("vehicle_trips").select("*").gt("delay_minutes", 0).order("delay_minutes", ascending=False).limit(limit)
        if target_school:
            tq = tq.eq("school_id", target_school)
        delayed_trips = (await tq.aexecute()).data or []
        if delayed_trips:
            rq = sb.table("transport_routes").select("id, route_name, vehicle_id")
            v_all_q = sb.table("vehicles").select("id, registration_no, bus_number, vehicle_no")
            if target_school:
                rq = rq.eq("school_id", target_school)
                v_all_q = v_all_q.eq("school_id", target_school)
            r_map = {str(r["id"]): r for r in ((await rq.aexecute()).data or [])}
            v_map = {str(v["id"]): v for v in ((await v_all_q.aexecute()).data or [])}
            res_list = []
            for t in delayed_trips:
                r = r_map.get(str(t.get("route_id"))) or {}
                v = v_map.get(str(t.get("vehicle_id") or r.get("vehicle_id"))) or {}
                res_list.append({
                    "id": v.get("id") or t.get("vehicle_id") or t.get("id"),
                    "registration_no": v.get("registration_no") or v.get("vehicle_no") or "—",
                    "bus_number": v.get("bus_number") or v.get("vehicle_no") or "—",
                    "route_name": r.get("route_name") or "—",
                    "delay_minutes": t.get("delay_minutes") or 0,
                })
            return {"success": True, "data": res_list}

    rq = sb.table("transport_routes").select("id, route_name, vehicle_id")
    if target_school:
        rq = rq.eq("school_id", target_school)
    routes_by_vid = {str(r["vehicle_id"]): r.get("route_name") for r in ((await rq.aexecute()).data or []) if r.get("vehicle_id")}
    enriched = []
    for v in delayed_vehicles:
        ev = _enrich_vehicle_dict(v)
        ev["route_name"] = ev.get("route_name") or routes_by_vid.get(str(ev.get("id"))) or "—"
        enriched.append(ev)
    return {"success": True, "data": enriched}


# ──────────────────────────────────────────────
# Vehicle Categories
# ──────────────────────────────────────────────

@router.get("/categories")
async def list_categories(
    school_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("vehicle_categories").select("*").order("name")
    if target_school:
        q = q.eq("school_id", target_school)
    res = await q.aexecute()
    cats = res.data or []

    try:
        vq = sb.table("vehicles").select("id, vehicle_type, make_model, category_id")
        if target_school:
            vq = vq.eq("school_id", target_school)
        vehicles = (await vq.aexecute()).data or []
    except Exception:
        vehicles = []

    for c in cats:
        cat_id = str(c.get("id"))
        cat_code = (c.get("category_code") or "").lower().strip()
        cat_name = (c.get("name") or "").lower().strip()

        count = 0
        for v in vehicles:
            v_cat_id = str(v.get("category_id")) if v.get("category_id") else None
            v_type = (v.get("vehicle_type") or "").lower().strip()
            if v_cat_id and v_cat_id == cat_id:
                count += 1
            elif v_type and (v_type == cat_name or v_type == cat_code):
                count += 1

        c["total_vehicles"] = count
        c["vehicle_count"] = count

    return {"success": True, "data": cats}


@router.post("/categories")
async def create_category(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    data = {
        "id": str(uuid.uuid4()),
        "school_id": _resolve_school_id(user, payload),
        "name": payload["name"],
        "description": payload.get("description"),
        "capacity": int(payload.get("capacity") or 52),
        "fuel_type": payload.get("fuel_type", "Diesel"),
        "category_code": payload.get("category_code"),
        "transmission": payload.get("transmission", "Manual"),
        "luggage_capacity": payload.get("luggage_capacity", "500 L"),
        "status": payload.get("status", "Active"),
    }
    data = apply_audit_fields(data, user, is_create=True, table_name="vehicle_categories")
    res = await sb.table("vehicle_categories").insert(data).aexecute()
    return {"success": True, "data": res.data[0] if res.data else data}


@router.put("/categories/{cat_id}")
async def update_category(cat_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user, payload)
    sb = get_supabase()
    allowed = {"name", "description", "capacity", "fuel_type", "category_code", "transmission", "luggage_capacity", "status"}
    data = {k: v for k, v in payload.items() if k in allowed}
    data = apply_audit_fields(data, user, is_create=False, table_name="vehicle_categories")
    q = sb.table("vehicle_categories").update(data).eq("id", cat_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Category updated"}


@router.delete("/categories/{cat_id}")
async def delete_category(cat_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    cat_q = sb.table("vehicle_categories").select("*").eq("id", cat_id)
    if target_school:
        cat_q = cat_q.eq("school_id", target_school)
    cat = (await cat_q.maybe_single().aexecute()).data
    if cat:
        vq = sb.table("vehicles").select("id, vehicle_type, make_model, category_id")
        if target_school:
            vq = vq.eq("school_id", target_school)
        vehicles = (await vq.aexecute()).data or []
        cat_name = (cat.get("name") or "").lower()
        cat_code = (cat.get("category_code") or "").lower()

        assigned = [
            v for v in vehicles
            if (v.get("category_id") and str(v.get("category_id")) == str(cat_id))
            or (v.get("vehicle_type") and str(v.get("vehicle_type")).lower() in (cat_name, cat_code))
        ]
        if len(assigned) > 0:
            raise HTTPException(
                status_code=400,
                detail=f"Cannot delete category '{cat.get('name')}': {len(assigned)} vehicle(s) are assigned to it. Please reassign or remove the vehicles first."
            )

    dq = sb.table("vehicle_categories").delete().eq("id", cat_id)
    if target_school:
        dq = dq.eq("school_id", target_school)
    await dq.aexecute()
    return {"success": True, "message": "Category deleted"}


# ──────────────────────────────────────────────
# Vehicle Maintenance & Fuel Logs
# ──────────────────────────────────────────────

@router.get("/maintenance")
async def list_vehicle_maintenance(
    school_id: Optional[str] = Query(None),
    vehicle_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    where_clauses = []
    params = []
    if vehicle_id:
        where_clauses.append("vehicle_id::text = %s")
        params.append(str(vehicle_id))
    if target_school:
        where_clauses.append("school_id::text = %s")
        params.append(str(target_school))

    where_str = f"WHERE {' AND '.join(where_clauses)}" if where_clauses else ""
    sql = f"SELECT * FROM vehicle_maintenance {where_str} ORDER BY service_date DESC;"
    data = await exec_raw_sql(sql, tuple(params), fetch=True)
    return {"success": True, "data": data}


@router.post("/maintenance")
async def create_vehicle_maintenance(payload: dict, user=Depends(require_transport_admin)):
    m_id = str(uuid.uuid4())
    v_id = _safe_uuid(payload.get("vehicle_id"))
    s_id = _resolve_school_id(user, payload)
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
        "school_id": s_id,
        "service_type": s_type,
        "vendor_workshop": v_vendor,
        "service_date": s_date,
        "completion_date": c_date,
        "cost": cost,
        "odometer_km": odo,
        "status": status,
        "description": desc,
    }, user, is_create=True, table_name="vehicle_maintenance")

    now_iso = datetime.utcnow().isoformat() + "Z"
    sql = """
        INSERT INTO vehicle_maintenance
        (id, vehicle_id, school_id, service_type, vendor_workshop, service_date, completion_date, cost, odometer_km, status, description, created_by, updated_by, created_at, updated_at)
        VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
        RETURNING *;
    """
    params = (m_id, v_id, s_id, s_type, v_vendor, s_date, c_date, cost, odo, status, desc, data.get("created_by"), data.get("updated_by"), now_iso, now_iso)
    rows = await exec_raw_sql(sql, params, fetch=True)
    return {"success": True, "data": rows[0] if rows else data}


@router.put("/maintenance/{maint_id}")
async def update_vehicle_maintenance(maint_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user, payload)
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
        where_school = ""
        if target_school:
            where_school = " AND school_id::text = %s"
            params.append(target_school)
        sql = f"UPDATE vehicle_maintenance SET {', '.join(set_clauses)} WHERE id::text = %s{where_school} RETURNING *;"
        rows = await exec_raw_sql(sql, tuple(params), fetch=True)
        return {"success": True, "data": rows[0] if rows else {}, "message": "Maintenance record updated"}

    return {"success": True, "message": "Maintenance record updated"}


@router.delete("/maintenance/{maint_id}")
async def delete_vehicle_maintenance(maint_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    if target_school:
        await exec_raw_sql("DELETE FROM vehicle_maintenance WHERE id::text = %s AND school_id::text = %s;", (maint_id, target_school), fetch=False)
    else:
        await exec_raw_sql("DELETE FROM vehicle_maintenance WHERE id::text = %s;", (maint_id,), fetch=False)
    return {"success": True, "message": "Maintenance record deleted"}


@router.get("/fuel-logs")
async def list_fuel_logs(
    school_id: Optional[str] = Query(None),
    vehicle_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("vehicle_fuel_logs").select("*").order("filled_at", ascending=False)
    if target_school:
        q = q.eq("school_id", target_school)
    if vehicle_id:
        q = q.eq("vehicle_id", vehicle_id)
    res = await q.aexecute()
    return {"success": True, "data": res.data or []}


@router.post("/fuel-logs")
async def create_fuel_log(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    v_id = _safe_uuid(payload.get("vehicle_id"))
    if not v_id:
        raise HTTPException(status_code=400, detail="Valid vehicle_id required")
    data = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "school_id": _resolve_school_id(user, payload),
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
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("vehicle_fuel_logs").delete().eq("id", log_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Fuel log deleted"}


@router.get("/fleet/overview-stats")
async def get_fleet_overview_stats(
    school_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    """Real aggregated metrics for Fleet Management Overview tab (replaces hardcoded UI mocks)."""
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()

    vq = sb.table("vehicles").select("id, bus_number, registration_no, vehicle_no, status, live_status, fuel_type, odometer_km")
    mq = sb.table("vehicle_maintenance").select("id, vehicle_id, service_type, cost, status, service_date")
    fq = sb.table("vehicle_fuel_logs").select("id, vehicle_id, fuel_type, quantity_liters, total_cost, filled_at")
    dq = sb.table("vehicle_documents").select("id, vehicle_id, document_type, expiry_date, status")
    tq = sb.table("vehicle_trips").select("id, vehicle_id, distance_km, status, created_at")
    gq = sb.table("gps_devices").select("id, status, last_seen")

    if target_school:
        vq = vq.eq("school_id", target_school)
        mq = mq.eq("school_id", target_school)
        fq = fq.eq("school_id", target_school)
        dq = dq.eq("school_id", target_school)
        tq = tq.eq("school_id", target_school)
        gq = gq.eq("school_id", target_school)

    v_res, m_res, f_res, d_res, t_res, g_res = await asyncio.gather(
        vq.aexecute(), mq.aexecute(), fq.aexecute(), dq.aexecute(), tq.aexecute(), gq.aexecute()
    )
    vehicles = v_res.data or []
    maint = m_res.data or []
    fuel = f_res.data or []
    docs = d_res.data or []
    trips = t_res.data or []
    gps = g_res.data or []

    total_v = len(vehicles)
    in_use = sum(1 for v in vehicles if (v.get("live_status") or "").lower() in ("on_route", "returning", "at_school"))
    in_maint = sum(1 for v in vehicles if "maint" in (v.get("status") or "").lower())
    out_of_service = sum(1 for v in vehicles if (v.get("status") or "").lower() in ("inactive", "retired", "out of service"))
    idle = max(0, total_v - in_use - in_maint - out_of_service)

    today_dt = date.today()
    expired_docs = 0
    expiring_soon_docs = 0
    for d in docs:
        exp = d.get("expiry_date")
        if exp:
            try:
                ed = datetime.strptime(str(exp)[:10], "%Y-%m-%d").date()
                if ed < today_dt:
                    expired_docs += 1
                elif (ed - today_dt).days <= 30:
                    expiring_soon_docs += 1
            except Exception:
                pass
        elif (d.get("status") or "").lower() == "expired":
            expired_docs += 1

    fuel_by_type = {}
    total_fuel_liters = 0.0
    total_fuel_cost = 0.0
    for f in fuel:
        ft = f.get("fuel_type") or "Diesel"
        liters = float(f.get("quantity_liters") or 0)
        cost = float(f.get("total_cost") or 0)
        total_fuel_liters += liters
        total_fuel_cost += cost
        fuel_by_type[ft] = round(fuel_by_type.get(ft, 0.0) + liters, 2)

    maint_completed = sum(1 for m in maint if (m.get("status") or "").lower() == "completed")
    maint_in_progress = sum(1 for m in maint if (m.get("status") or "").lower() in ("in progress", "pending"))
    maint_scheduled = sum(1 for m in maint if (m.get("status") or "").lower() == "scheduled")
    total_maint_cost = round(sum(float(m.get("cost") or 0) for m in maint), 2)

    dist_by_veh = {}
    for t in trips:
        vid = str(t.get("vehicle_id") or "")
        if vid:
            dist_by_veh[vid] = dist_by_veh.get(vid, 0.0) + float(t.get("distance_km") or 0)
    v_name_map = {str(v["id"]): (v.get("registration_no") or v.get("bus_number") or v.get("vehicle_no") or "Vehicle") for v in vehicles}
    top_distance = sorted(
        [{"vehicle_id": vid, "label": v_name_map.get(vid, "Vehicle"), "distance_km": round(km, 1)} for vid, km in dist_by_veh.items()],
        key=lambda x: x["distance_km"],
        reverse=True,
    )[:5]

    offline_gps = sum(1 for g in gps if (g.get("status") or "").lower() != "active")

    # Last 7 days trip volume
    daily_counts = []
    for offset in range(6, -1, -1):
        day = (today_dt - timedelta(days=offset)).isoformat()
        cnt = sum(1 for t in trips if str(t.get("created_at") or "")[:10] == day)
        daily_counts.append({"date": day, "count": cnt})

    return {
        "success": True,
        "data": {
            "utilization": {
                "total": total_v,
                "in_use": in_use,
                "idle": idle,
                "maintenance": in_maint,
                "out_of_service": out_of_service,
                "utilization_pct": round((in_use / total_v) * 100, 1) if total_v > 0 else 0.0,
            },
            "fuel": {
                "total_liters": round(total_fuel_liters, 2),
                "total_cost": round(total_fuel_cost, 2),
                "by_type": fuel_by_type,
            },
            "maintenance": {
                "total": len(maint),
                "completed": maint_completed,
                "in_progress": maint_in_progress,
                "scheduled": maint_scheduled,
                "total_cost": total_maint_cost,
            },
            "costs": {
                "total_cost": round(total_fuel_cost + total_maint_cost, 2),
                "fuel_cost": round(total_fuel_cost, 2),
                "maintenance_cost": total_maint_cost,
            },
            "alerts_summary": {
                "expired_docs": expired_docs,
                "expiring_soon_docs": expiring_soon_docs,
                "maintenance_due": maint_scheduled + maint_in_progress,
                "offline_gps": offline_gps,
            },
            "top_distance_vehicles": top_distance,
            "daily_trip_trend": daily_counts,
        },
    }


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
    school_id: Optional[str] = Query(None),
    vehicle_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("vehicle_documents").select("*")
    if target_school:
        q = q.eq("school_id", target_school)
    if vehicle_id:
        q = q.eq("vehicle_id", vehicle_id)
    res = await q.aexecute()
    docs = res.data or []
    try:
        vq = sb.table("vehicles").select("*")
        if target_school:
            vq = vq.eq("school_id", target_school)
        r_res = await vq.aexecute()
        r_map = {str(r["id"]): _enrich_vehicle_dict(r) for r in (r_res.data or []) if r.get("id")}
        for d in docs:
            v_id = str(d.get("vehicle_id")) if d.get("vehicle_id") else None
            if v_id and v_id in r_map:
                v_dict = r_map[v_id]
                d["transport_routes"] = v_dict
                d["bus_routes"] = v_dict
    except Exception:
        pass
    return {"success": True, "data": docs}


@router.post("/documents")
async def create_document(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    data = {
        "id": str(uuid.uuid4()),
        "school_id": _resolve_school_id(user, payload),
        "vehicle_id": payload["vehicle_id"],
        "document_type": payload["document_type"],
        "document_name": payload.get("document_name"),
        "document_no": payload["document_no"],
        "issued_date": payload.get("issued_date"),
        "expiry_date": payload["expiry_date"],
        "status": payload.get("status", "Valid"),
        "document_url": payload.get("document_url"),
        "remarks": payload.get("remarks"),
        "policy_no": payload.get("policy_no"),
        "provider": payload.get("provider"),
        "uploaded_by": get_audit_user_identity(user),
        "uploaded_on": datetime.utcnow().isoformat(),
    }
    data = apply_audit_fields(data, user, is_create=True, table_name="vehicle_documents")
    res = await sb.table("vehicle_documents").insert(data).aexecute()
    return {"success": True, "data": res.data[0] if res.data else data}


@router.put("/documents/{doc_id}")
async def update_document(doc_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user, payload)
    sb = get_supabase()
    allowed = {
        "vehicle_id", "document_type", "document_name", "document_no", "issued_date",
        "expiry_date", "status", "document_url", "remarks",
        "policy_no", "provider", "uploaded_by"
    }
    data = {k: v for k, v in payload.items() if k in allowed}
    data = apply_audit_fields(data, user, is_create=False, table_name="vehicle_documents")
    q = sb.table("vehicle_documents").update(data).eq("id", doc_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Document updated"}


@router.delete("/documents/{doc_id}")
async def delete_document(doc_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("vehicle_documents").delete().eq("id", doc_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Document deleted"}


# ──────────────────────────────────────────────
# Vehicle Insurance & Fitness
# ──────────────────────────────────────────────

@router.get("/insurance-fitness")
async def list_insurance_fitness(
    school_id: Optional[str] = Query(None),
    vehicle_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("vehicle_insurance_fitness").select("*")
    if target_school:
        q = q.eq("school_id", target_school)
    if vehicle_id:
        q = q.eq("vehicle_id", vehicle_id)
    res = await q.aexecute()
    records = res.data or []
    try:
        vq = sb.table("vehicles").select("*")
        if target_school:
            vq = vq.eq("school_id", target_school)
        r_res = await vq.aexecute()
        r_map = {str(r["id"]): _enrich_vehicle_dict(r) for r in (r_res.data or []) if r.get("id")}
        for item in records:
            vid = str(item.get("vehicle_id")) if item.get("vehicle_id") else None
            if vid and vid in r_map:
                item["transport_routes"] = r_map[vid]
    except Exception:
        pass
    return {"success": True, "data": records}


@router.post("/insurance-fitness")
async def create_insurance_fitness(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    data = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "school_id": _resolve_school_id(user, payload),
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
    target_school = _resolve_school_id(user, payload)
    sb = get_supabase()
    allowed = {
        "policy_no", "provider", "insurance_start", "insurance_expiry", "insurance_status",
        "fitness_cert_no", "fitness_expiry", "fitness_status", "pollution_cert_no",
        "pollution_expiry", "pollution_status", "puc_no", "permit_no", "permit_expiry"
    }
    data = {k: v for k, v in payload.items() if k in allowed}
    data = apply_audit_fields(data, user, is_create=False, table_name="vehicle_insurance_fitness")
    q = sb.table("vehicle_insurance_fitness").update(data).eq("id", inf_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Insurance/Fitness details updated"}


@router.delete("/insurance-fitness/{inf_id}")
async def delete_insurance_fitness(inf_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("vehicle_insurance_fitness").delete().eq("id", inf_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Insurance/Fitness details deleted"}


# ──────────────────────────────────────────────
# GPS Devices
# ──────────────────────────────────────────────

@router.get("/gps-devices")
async def list_gps_devices(
    school_id: Optional[str] = Query(None),
    vehicle_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("gps_devices").select("*")
    if target_school:
        q = q.eq("school_id", target_school)
    if vehicle_id:
        q = q.eq("vehicle_id", vehicle_id)
    res = await q.aexecute()
    devices = res.data or []
    try:
        vq = sb.table("vehicles").select("id, bus_number, registration_no, vehicle_no, vehicle_type, current_lat, current_lng, speed, last_ping_at")
        if target_school:
            vq = vq.eq("school_id", target_school)
        r_res = await vq.aexecute()
        r_map = {str(r["id"]): r for r in (r_res.data or []) if r.get("id")}
        for dev in devices:
            v_id = str(dev.get("vehicle_id")) if dev.get("vehicle_id") else None
            if v_id and v_id in r_map:
                dev["transport_routes"] = r_map[v_id]
                dev["bus_routes"] = r_map[v_id]
    except Exception:
        pass
    return {"success": True, "data": devices}


@router.post("/gps-devices")
async def create_gps_device(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    data = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "school_id": _resolve_school_id(user, payload),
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
    target_school = _resolve_school_id(user, payload)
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
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "GPS Device updated"}


@router.delete("/gps-devices/{gps_id}")
async def delete_gps_device(gps_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("gps_devices").delete().eq("id", gps_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "GPS Device deleted"}


# ──────────────────────────────────────────────
# Drivers
# ──────────────────────────────────────────────

@router.get("/drivers")
async def list_drivers(
    school_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()

    q = sb.table("drivers").select("*")
    if target_school:
        q = q.eq("school_id", target_school)
    if status:
        q = q.eq("status", status)
    res = await q.aexecute()
    drivers = res.data or []
    try:
        vq = sb.table("vehicles").select("id, bus_number, registration_no, vehicle_no, vehicle_type")
        if target_school:
            vq = vq.eq("school_id", target_school)
        r_res = await vq.aexecute()
        r_map = {str(r["id"]): _enrich_vehicle_dict(r) for r in (r_res.data or []) if r.get("id")}
        for drv in drivers:
            v_id = str(drv.get("assigned_vehicle_id") or drv.get("vehicle_id")) if (drv.get("assigned_vehicle_id") or drv.get("vehicle_id")) else None
            if v_id and v_id in r_map:
                drv["transport_routes"] = r_map[v_id]
                drv["bus_routes"] = r_map[v_id]
    except Exception:
        pass
    return {"success": True, "data": drivers}


@router.post("/drivers")
async def create_driver(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    school_id = _resolve_school_id(user, payload)

    if not payload.get("name") or not payload.get("phone") or not payload.get("license_no"):
        raise HTTPException(status_code=400, detail="name, phone, and license_no are required")

    profile_id = _safe_uuid(payload.get("profile_id"))
    email = (payload.get("email") or "").strip() or None

    if not profile_id and email:
        p_res = await sb.table("profiles").select("id, school_id").eq("email", email).maybe_single().aexecute()
        if p_res.data:
            profile_id = p_res.data["id"]

    if not profile_id:
        new_prof_id = str(uuid.uuid4())
        gen_user_id = payload.get("driver_code") or f"DRV-{uuid.uuid4().hex[:6].upper()}"
        prof_data = {
            "id": new_prof_id,
            "school_id": school_id,
            "user_id": gen_user_id,
            "full_name": payload.get("name"),
            "email": email,
            "phone": payload.get("phone"),
            "role": "driver",
            "avatar_url": payload.get("photo_url"),
            "date_of_birth": payload.get("date_of_birth") or None,
            "blood_group": payload.get("blood_group") or None,
            "address": payload.get("address") or None,
            "status": "Inactive" if payload.get("status") == "Inactive" else "Active",
        }
        prof_data = apply_audit_fields(prof_data, user, is_create=True, table_name="profiles")
        await sb.table("profiles").insert(prof_data).aexecute()
        profile_id = new_prof_id

    driver_check = await sb.table("drivers").select("*").eq("profile_id", profile_id).maybe_single().aexecute()
    assigned_veh_id = _safe_uuid(payload.get("assigned_vehicle_id"))
    if driver_check and driver_check.data:
        driver_id = driver_check.data["id"]
        update_data = apply_audit_fields({
            "driver_code": payload.get("driver_code", driver_check.data.get("driver_code")),
            "name": payload.get("name", driver_check.data.get("name")),
            "email": email or driver_check.data.get("email"),
            "phone": payload.get("phone", driver_check.data.get("phone")),
            "photo_url": payload.get("photo_url", driver_check.data.get("photo_url")),
            "license_no": payload.get("license_no", driver_check.data.get("license_no")),
            "license_type": payload.get("license_type", driver_check.data.get("license_type", "LMV")),
            "license_issue_date": payload.get("license_issue_date") or driver_check.data.get("license_issue_date"),
            "license_expiry_date": payload.get("license_expiry_date") or driver_check.data.get("license_expiry_date"),
            "issuing_authority": payload.get("issuing_authority", driver_check.data.get("issuing_authority")),
            "experience_years": int(payload.get("experience_years") or driver_check.data.get("experience_years") or 0),
            "status": payload.get("status", driver_check.data.get("status", "Active")),
            "assigned_vehicle_id": assigned_veh_id if "assigned_vehicle_id" in payload else driver_check.data.get("assigned_vehicle_id"),
            "date_of_birth": payload.get("date_of_birth") or driver_check.data.get("date_of_birth"),
            "blood_group": payload.get("blood_group", driver_check.data.get("blood_group")),
            "aadhar_no": payload.get("aadhar_no", driver_check.data.get("aadhar_no")),
            "address": payload.get("address", driver_check.data.get("address")),
            "joined_date": payload.get("joined_date") or driver_check.data.get("joined_date"),
        }, user, is_create=False, table_name="drivers")
        await sb.table("drivers").update(update_data).eq("id", driver_id).aexecute()
        res_driver = {**driver_check.data, **update_data}
    else:
        data = apply_audit_fields({
            "id": str(uuid.uuid4()),
            "school_id": school_id,
            "driver_code": payload.get("driver_code") or f"DRV-{uuid.uuid4().hex[:6].upper()}",
            "name": payload["name"],
            "email": email,
            "phone": payload["phone"],
            "photo_url": payload.get("photo_url"),
            "license_no": payload["license_no"],
            "license_type": payload.get("license_type", "LMV"),
            "license_issue_date": payload.get("license_issue_date") or None,
            "license_expiry_date": payload.get("license_expiry_date") or None,
            "issuing_authority": payload.get("issuing_authority"),
            "experience_years": int(payload.get("experience_years") or 0),
            "status": payload.get("status", "Active"),
            "assigned_vehicle_id": assigned_veh_id,
            "date_of_birth": payload.get("date_of_birth") or None,
            "blood_group": payload.get("blood_group"),
            "aadhar_no": payload.get("aadhar_no"),
            "address": payload.get("address"),
            "joined_date": payload.get("joined_date") or None,
            "profile_id": profile_id,
        }, user, is_create=True, table_name="drivers")
        res = await sb.table("drivers").insert(data).aexecute()
        res_driver = res.data[0] if res.data else data

    if assigned_veh_id:
        try:
            await sb.table("vehicles").update({
                "driver_id": res_driver["id"],
                "driver_name": res_driver.get("name"),
                "driver_phone": res_driver.get("phone"),
                "driver_license_no": res_driver.get("license_no"),
            }).eq("id", assigned_veh_id).eq("school_id", school_id).aexecute()
        except Exception as e:
            logger.warning(f"Sync vehicle driver metadata notice: {e}")

    return {"success": True, "data": res_driver}


@router.put("/drivers/{driver_id}")
async def update_driver(driver_id: str, payload: dict, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user, payload)
    sb = get_supabase()
    allowed = {
        "driver_code", "name", "email", "phone", "photo_url", "license_no",
        "license_type", "license_issue_date", "license_expiry_date", "issuing_authority",
        "experience_years", "status", "assigned_vehicle_id", "date_of_birth",
        "blood_group", "aadhar_no", "address", "joined_date"
    }
    data = {k: v for k, v in payload.items() if k in allowed}
    if "assigned_vehicle_id" in data:
        data["assigned_vehicle_id"] = _safe_uuid(data["assigned_vehicle_id"])

    curr_q = sb.table("drivers").select("profile_id, school_id").eq("id", driver_id)
    if target_school:
        curr_q = curr_q.eq("school_id", target_school)
    curr_res = await curr_q.maybe_single().aexecute()
    if not curr_res or not curr_res.data:
        raise HTTPException(status_code=404, detail="Driver not found")
    prof_id = curr_res.data.get("profile_id")

    if prof_id:
        prof_updates = {}
        if "name" in payload: prof_updates["full_name"] = payload["name"]
        if "email" in payload: prof_updates["email"] = payload["email"]
        if "phone" in payload: prof_updates["phone"] = payload["phone"]
        if "photo_url" in payload: prof_updates["avatar_url"] = payload["photo_url"]
        if "status" in payload:
            prof_updates["status"] = "Inactive" if payload["status"] == "Inactive" else "Active"
        if prof_updates:
            prof_updates = apply_audit_fields(prof_updates, user, is_create=False, table_name="profiles")
            await sb.table("profiles").update(prof_updates).eq("id", prof_id).aexecute()

    veh_id = data.get("assigned_vehicle_id")
    if veh_id:
        try:
            v_upd = {"driver_id": driver_id}
            if payload.get("name"): v_upd["driver_name"] = payload["name"]
            if payload.get("phone"): v_upd["driver_phone"] = payload["phone"]
            if payload.get("license_no"): v_upd["driver_license_no"] = payload["license_no"]
            await sb.table("vehicles").update(v_upd).eq("id", veh_id).aexecute()
        except Exception:
            pass

    data = apply_audit_fields(data, user, is_create=False, table_name="drivers")
    await sb.table("drivers").update(data).eq("id", driver_id).aexecute()
    return {"success": True, "message": "Driver updated"}


@router.delete("/drivers/{driver_id}")
async def delete_driver(driver_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    curr_q = sb.table("drivers").select("profile_id").eq("id", driver_id)
    if target_school:
        curr_q = curr_q.eq("school_id", target_school)
    curr_res = await curr_q.maybe_single().aexecute()
    if not curr_res or not curr_res.data:
        raise HTTPException(status_code=404, detail="Driver not found")
    prof_id = curr_res.data.get("profile_id")

    await exec_raw_sql("UPDATE transport_routes SET driver_id = NULL WHERE driver_id::text = %s;", (driver_id,), fetch=False)
    await exec_raw_sql("UPDATE vehicles SET driver_id = NULL, driver_name = NULL, driver_phone = NULL, driver_license_no = NULL WHERE driver_id::text = %s;", (driver_id,), fetch=False)
    await sb.table("drivers").delete().eq("id", driver_id).aexecute()
    if prof_id:
        try:
            await sb.table("profiles").update({"status": "Inactive"}).eq("id", prof_id).aexecute()
        except Exception:
            pass

    return {"success": True, "message": "Driver deleted"}


# ──────────────────────────────────────────────
# Driver Documents
# ──────────────────────────────────────────────

@router.get("/drivers/documents")
async def list_driver_documents(
    school_id: Optional[str] = Query(None),
    driver_id: Optional[str] = Query(None),
    document_type: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("driver_documents").select("*, drivers(name, driver_code, photo_url, status)")
    if target_school:
        q = q.eq("school_id", target_school)
    if driver_id:
        q = q.eq("driver_id", driver_id)
    if document_type:
        q = q.eq("document_type", document_type)
    if status:
        q = q.eq("status", status)
    
    res = await q.aexecute()
    return {"success": True, "data": res.data or []}


@router.post("/drivers/documents")
async def create_driver_document(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    data = {
      "id": str(uuid.uuid4()),
      "school_id": _resolve_school_id(user, payload),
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
    school_id: Optional[str] = Query(None),
    driver_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("driver_performance").select("*")
    if target_school:
        q = q.eq("school_id", target_school)
    if driver_id:
        q = q.eq("driver_id", driver_id)

    res = await q.aexecute()
    records = res.data or []
    try:
        dq = sb.table("drivers").select("*")
        vq = sb.table("vehicles").select("*")
        if target_school:
            dq = dq.eq("school_id", target_school)
            vq = vq.eq("school_id", target_school)
        d_res, r_res = await asyncio.gather(dq.aexecute(), vq.aexecute())
        d_map = {str(d["id"]): d for d in (d_res.data or []) if d.get("id")}
        r_map = {str(r["id"]): _enrich_vehicle_dict(r) for r in (r_res.data or []) if r.get("id")}
        for rec in records:
            did = str(rec.get("driver_id")) if rec.get("driver_id") else None
            vid = str(rec.get("vehicle_id")) if rec.get("vehicle_id") else None
            if did and did in d_map:
                drv = d_map[did]
                rec["drivers"] = drv
                if not vid:
                    vid = str(drv.get("assigned_vehicle_id")) if drv.get("assigned_vehicle_id") else None
            if vid:
                rec["vehicle_id"] = vid
                if vid in r_map:
                    v_dict = r_map[vid]
                    rec["transport_routes"] = v_dict
                    rec["bus_routes"] = v_dict
                    if "drivers" in rec and isinstance(rec["drivers"], dict):
                        rec["drivers"]["transport_routes"] = v_dict
                        rec["drivers"]["bus_routes"] = v_dict
    except Exception:
        pass
    return {"success": True, "data": records}


@router.post("/drivers/performance")
async def create_driver_performance(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    driver_id = payload["driver_id"]
    vehicle_id = _safe_uuid(payload.get("vehicle_id"))
    school_id = _resolve_school_id(user, payload)

    existing = await sb.table("driver_performance").select("id").eq("driver_id", driver_id).maybe_single().aexecute()

    data = {
        "school_id": school_id,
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
    target_school = _resolve_school_id(user, payload)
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
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Performance record updated"}


@router.delete("/drivers/performance/{perf_id}")
async def delete_driver_performance(perf_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("driver_performance").delete().eq("id", perf_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Performance record deleted"}


@router.get("/drivers/performance/summary")
async def get_driver_performance_summary(
    school_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("driver_performance").select("attendance_score, safety_score, route_adherence_score, vehicle_care_score, feedback_score")
    if target_school:
        q = q.eq("school_id", target_school)
    res = await q.aexecute()
    records = res.data or []
    
    total_records = len(records)
    avg_score = 0.0
    excellent = 0
    good = 0
    needs_improvement = 0
    poor = 0
    
    if total_records > 0:
        total_sum = 0.0
        for r in records:
            score = (
                float(r.get("attendance_score") or 0.0) * 0.20 +
                float(r.get("safety_score") or 0.0) * 0.30 +
                float(r.get("route_adherence_score") or 0.0) * 0.20 +
                float(r.get("vehicle_care_score") or 0.0) * 0.15 +
                float(r.get("feedback_score") or 0.0) * 0.15
            )
            total_sum += score
            
            if score >= 4.5:
                excellent += 1
            elif score >= 3.5:
                good += 1
            elif score >= 2.5:
                needs_improvement += 1
            else:
                poor += 1
        avg_score = round(total_sum / total_records, 1)
        
    return {
        "success": True,
        "data": {
            "average_score": avg_score,
            "excellent_count": excellent,
            "good_count": good,
            "needs_improvement_count": needs_improvement,
            "poor_count": poor,
            "total_count": total_records
        }
    }


@router.delete("/trips/{trip_id}")
async def delete_trip(
    trip_id: str,
    target_date: Optional[str] = Query(None),
    reason: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    cancel_reason = reason or "Cancelled by user"

    tq = sb.table("vehicle_trips").select("*").eq("id", trip_id)
    if target_school:
        tq = tq.eq("school_id", target_school)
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
    school_id: Optional[str] = Query(None),
    driver_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("driver_training").select("*, drivers(*)")
    if target_school:
        q = q.eq("school_id", target_school)
    if driver_id:
        q = q.eq("driver_id", driver_id)
    if status:
        q = q.eq("status", status)
    
    res = await q.aexecute()
    return {"success": True, "data": res.data or []}


@router.post("/drivers/training")
async def create_driver_training(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    data = {
      "id": str(uuid.uuid4()),
      "school_id": _resolve_school_id(user, payload),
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
    target_school = _resolve_school_id(user, payload)
    sb = get_supabase()
    allowed = {
      "driver_id", "training_program", "training_type", "provider", "start_date", 
      "end_date", "status", "certificate_url", "next_due_date",
      "start_time", "end_time"
    }
    data = {k: v for k, v in payload.items() if k in allowed}
    data = apply_audit_fields(data, user, is_create=False, table_name="driver_training")
    q = sb.table("driver_training").update(data).eq("id", training_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Training updated"}


@router.delete("/drivers/training/{training_id}")
async def delete_driver_training(training_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("driver_training").delete().eq("id", training_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Training deleted"}


@router.get("/drivers/violations")
async def list_driver_violations(
    school_id: Optional[str] = Query(None),
    driver_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    severity: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("driver_violations").select("*")
    if target_school:
        q = q.eq("school_id", target_school)
    if driver_id:
        q = q.eq("driver_id", driver_id)
    if status:
        q = q.eq("status", status)
    if severity:
        q = q.eq("severity", severity)
    
    res = await q.aexecute()
    records = res.data or []
    try:
        dq = sb.table("drivers").select("*")
        vq = sb.table("vehicles").select("*")
        rq = sb.table("transport_routes").select("*")
        if target_school:
            dq = dq.eq("school_id", target_school)
            vq = vq.eq("school_id", target_school)
            rq = rq.eq("school_id", target_school)
        d_res, v_res, r_res = await asyncio.gather(dq.aexecute(), vq.aexecute(), rq.aexecute())
        d_map = {str(d["id"]): d for d in (d_res.data or []) if d.get("id")}
        v_map = {str(v["id"]): _enrich_vehicle_dict(v) for v in (v_res.data or []) if v.get("id")}
        r_map = {str(r["id"]): _enrich_vehicle_dict(r) for r in (r_res.data or []) if r.get("id")}
        combined_map = {**r_map, **v_map}
        for rec in records:
            did = str(rec.get("driver_id")) if rec.get("driver_id") else None
            vid = str(rec.get("vehicle_id")) if rec.get("vehicle_id") else None
            if did and did in d_map:
                drv = d_map[did]
                rec["drivers"] = drv
                if not vid or vid not in combined_map:
                    alt_vid = str(drv.get("assigned_vehicle_id")) if drv.get("assigned_vehicle_id") else None
                    if alt_vid and alt_vid in combined_map:
                        vid = alt_vid
            if vid:
                rec["vehicle_id"] = vid
                if vid in combined_map:
                    v_dict = combined_map[vid]
                    rec["transport_routes"] = v_dict
                    rec["bus_routes"] = v_dict
                    if "drivers" in rec and isinstance(rec["drivers"], dict):
                        rec["drivers"]["transport_routes"] = v_dict
                        rec["drivers"]["bus_routes"] = v_dict
    except Exception:
        pass
    return {"success": True, "data": records}


@router.post("/drivers/violations")
async def create_driver_violation(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    if not payload.get("driver_id") or not payload.get("violation_type"):
        raise HTTPException(status_code=400, detail="driver_id and violation_type are required")
    data = {
      "id": str(uuid.uuid4()),
      "school_id": _resolve_school_id(user, payload),
      "driver_id": payload["driver_id"],
      "violation_type": payload["violation_type"],
      "description": payload.get("description"),
      "date_time": payload.get("date_time") or (datetime.utcnow().isoformat() + "Z"),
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
    target_school = _resolve_school_id(user, payload)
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
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Violation updated"}


@router.delete("/drivers/violations/{violation_id}")
async def delete_driver_violation(violation_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("driver_violations").delete().eq("id", violation_id)
    if target_school:
        q = q.eq("school_id", target_school)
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


async def recalculate_route_telemetry(route_id: str, school_id: Optional[str] = None, start_time_str: Optional[str] = None, avg_speed: Optional[float] = None) -> dict:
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
                "updated_at": datetime.utcnow().isoformat() + "Z"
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
            "updated_at": datetime.utcnow().isoformat() + "Z"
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
        for idx, s_id in enumerate(stop_ids, 1):
            await sb.table("transport_route_stops").update({
                "stop_order": idx,
                "updated_at": datetime.utcnow().isoformat() + "Z"
            }).eq("id", s_id).eq("route_id", route_id).aexecute()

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
    school_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    area: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("transport_routes").select("*")
    if target_school:
        q = q.eq("school_id", target_school)
    if status and status != "All":
        q = q.eq("status", status)
    if area and area != "All":
        q = q.ilike("area_zone", f"%{area}%")

    res = await q.aexecute()
    raw_routes = res.data or []

    v_map = {}
    d_map = {}
    try:
        vq = sb.table("vehicles").select("*")
        dq = sb.table("drivers").select("*")
        if target_school:
            vq = vq.eq("school_id", target_school)
            dq = dq.eq("school_id", target_school)
        v_res, d_res = await asyncio.gather(vq.aexecute(), dq.aexecute())
        for v in (v_res.data or []):
            if v.get("id"):
                v_map[str(v["id"])] = _enrich_vehicle_dict(v)
        for d in (d_res.data or []):
            if d.get("id"):
                d_map[str(d["id"])] = d
    except Exception:
        pass

    stops_q = sb.table("transport_route_stops").select("route_id").neq("status", "Deleted")
    if target_school:
        stops_q = stops_q.eq("school_id", target_school)
    stops_res = await stops_q.aexecute()
    stops = stops_res.data or []

    stops_count_map = {}
    for stop in stops:
        rid = stop.get("route_id")
        if rid:
            stops_count_map[rid] = stops_count_map.get(rid, 0) + 1

    routes = []
    for r in raw_routes:
        r_dict = _enrich_vehicle_dict(r)
        rid = str(r_dict.get("id"))
        vid = str(r_dict.get("vehicle_id")) if r_dict.get("vehicle_id") else None
        did = str(r_dict.get("driver_id")) if r_dict.get("driver_id") else None

        if vid and vid in v_map:
            veh = v_map[vid]
            r_dict["bus_routes"] = veh
            r_dict["transport_routes"] = veh
            r_dict["vehicles"] = veh
            r_dict["registration_no"] = veh.get("registration_no") or veh.get("bus_number")
            r_dict["bus_number"] = veh.get("bus_number") or veh.get("registration_no")
            r_dict["vehicle_id"] = vid

        if did and did in d_map:
            drv = d_map[did]
            r_dict["drivers"] = drv
            r_dict["driver_name"] = drv.get("name")
            r_dict["driver_id"] = did
            if not r_dict.get("vehicle_id") and drv.get("assigned_vehicle_id"):
                assigned_v = str(drv.get("assigned_vehicle_id"))
                if assigned_v in v_map:
                    veh = v_map[assigned_v]
                    r_dict["bus_routes"] = veh
                    r_dict["transport_routes"] = veh
                    r_dict["vehicles"] = veh
                    r_dict["registration_no"] = veh.get("registration_no") or veh.get("bus_number")
                    r_dict["bus_number"] = veh.get("bus_number") or veh.get("registration_no")
                    r_dict["vehicle_id"] = assigned_v

        r_dict["stops_count"] = stops_count_map.get(rid, 0)
        r_dict.setdefault("route_type", "Pickup & Drop")
        r_dict["type"] = r_dict.get("route_type") or "Pickup & Drop"
        routes.append(r_dict)

    if search:
        s = search.lower()
        routes = [
            r for r in routes
            if s in (r.get("route_code") or "").lower()
            or s in (r.get("route_name") or "").lower()
            or s in (r.get("area_zone") or "").lower()
            or s in (r.get("bus_number") or "").lower()
            or s in (r.get("driver_name") or "").lower()
        ]

    return {"success": True, "data": routes}


@router.get("/routes/{route_id}")
async def get_route(route_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    rq = sb.table("transport_routes").select("*").eq("id", route_id)
    if target_school:
        rq = rq.eq("school_id", target_school)
    r_res = await rq.maybe_single().aexecute()
    route = r_res.data
    if not route:
        raise HTTPException(status_code=404, detail="Route not found")

    route = _enrich_vehicle_dict(route)
    did = str(route.get("driver_id")) if route.get("driver_id") else None
    if did:
        try:
            d_res = await sb.table("drivers").select("*").eq("id", did).maybe_single().aexecute()
            if d_res.data:
                route["drivers"] = d_res.data
                route["driver_name"] = d_res.data.get("name")
        except Exception:
            pass

    vid = str(route.get("vehicle_id")) if route.get("vehicle_id") else None
    if vid:
        try:
            v_res = await sb.table("vehicles").select("*").eq("id", vid).maybe_single().aexecute()
            if v_res.data:
                veh = _enrich_vehicle_dict(v_res.data)
                route["bus_routes"] = veh
                route["transport_routes"] = veh
                route["vehicles"] = veh
                route["registration_no"] = veh.get("registration_no") or veh.get("bus_number")
                route["bus_number"] = veh.get("bus_number") or veh.get("registration_no")
        except Exception:
            pass

    stops_res = await sb.table("transport_route_stops").select("*").eq("route_id", route_id).neq("status", "Deleted").order("stop_order").aexecute()
    stops = stops_res.data or []
    return {"success": True, "data": {"route": route, "stops": stops}}


@router.post("/routes")
async def create_route(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    school_id = _resolve_school_id(user, payload)
    route_code = (payload.get("route_code") or "").strip()
    route_name = (payload.get("route_name") or "").strip()
    if not route_code or not route_name:
        raise HTTPException(status_code=400, detail="route_code and route_name are required")

    dup_check = await sb.table("transport_routes").select("id").eq("school_id", school_id).eq("route_code", route_code).maybe_single().aexecute()
    if dup_check and dup_check.data:
        raise HTTPException(status_code=400, detail=f"Route code '{route_code}' already exists for this school.")

    route_id = str(uuid.uuid4())
    route_data = apply_audit_fields({
        "id": route_id,
        "school_id": school_id,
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
                "school_id": school_id,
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
        school_id=school_id,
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
    target_school = _resolve_school_id(user, payload)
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
    if target_school:
        uq = uq.eq("school_id", target_school)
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
                    "school_id": target_school,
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
            for rem_id in removed_ids:
                await sb.table("transport_route_stops").update(
                    apply_audit_fields({"status": "Deleted"}, user, is_create=False, table_name="transport_route_stops")
                ).eq("id", rem_id).eq("route_id", route_id).aexecute()

    telemetry = await recalculate_route_telemetry(
        route_id,
        start_time_str=payload.get("start_time"),
        avg_speed=payload.get("avg_speed_kmh")
    )
    return {"success": True, "message": "Route updated successfully", "telemetry": telemetry}


@router.post("/routes/{route_id}/optimize")
async def optimize_route_stops(route_id: str, user=Depends(require_transport_admin)):
    """Optimize stop ordering using nearest-neighbor TSP from the starting stop and recalculate ETAs."""
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    stops_res = await sb.table("transport_route_stops").select("*").eq("route_id", route_id).neq("status", "Deleted").order("stop_order").aexecute()
    stops = stops_res.data or []
    if len(stops) < 3:
        telemetry = await recalculate_route_telemetry(route_id, school_id=target_school)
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

    telemetry = await recalculate_route_telemetry(route_id, school_id=target_school)
    return {"success": True, "message": "Route stops optimized by nearest-neighbor distance", "data": telemetry}


@router.post("/routes/{route_id}/clone-reverse")
async def clone_reverse_route(route_id: str, payload: Optional[dict] = Body(None), user=Depends(require_transport_admin)):
    """Clone an existing route in reverse stop order (e.g., Morning Pickup -> Afternoon Drop)."""
    target_school = _resolve_school_id(user)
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
        "school_id": target_school,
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
                "school_id": target_school,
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

    telemetry = await recalculate_route_telemetry(new_id, school_id=target_school)
    return {"success": True, "data": {"route": new_route, "telemetry": telemetry}}


@router.delete("/routes/{route_id}")
async def delete_route(route_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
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
    if target_school:
        dq = dq.eq("school_id", target_school)
    await dq.aexecute()
    return {"success": True, "message": "Route deleted successfully"}


# ──────────────────────────────────────────────
# Stops CRUD Endpoints
# ──────────────────────────────────────────────

@router.get("/stops")
async def list_stops(
    school_id: Optional[str] = Query(None),
    route_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    stop_type: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    include_deleted: Optional[bool] = Query(False),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=500),
    user=Depends(require_driver_or_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()
    q = sb.table("transport_route_stops").select("*, transport_routes(*)").order("stop_order", ascending=True)

    if target_school:
        q = q.eq("school_id", target_school)
    if route_id:
        q = q.eq("route_id", route_id)
    if status and status != "All":
        q = q.eq("status", status)
    elif not include_deleted:
        q = q.neq("status", "Deleted")
    if stop_type and stop_type != "All":
        q = q.eq("stop_type", stop_type)

    res = await q.aexecute()
    stops = res.data or []

    v_map = {}
    d_map = {}
    try:
        vq = sb.table("vehicles").select("*")
        dq = sb.table("drivers").select("*")
        if target_school:
            vq = vq.eq("school_id", target_school)
            dq = dq.eq("school_id", target_school)
        vehicles_res, drivers_res = await asyncio.gather(vq.aexecute(), dq.aexecute())
        v_map = {str(v["id"]): _enrich_vehicle_dict(v) for v in (vehicles_res.data or []) if v.get("id")}
        d_map = {str(d["id"]): d for d in (drivers_res.data or []) if d.get("id")}
    except Exception:
        pass

    for idx, st in enumerate(stops, 1):
        if not st.get("stop_code"):
            order = st.get("stop_order") or idx
            st["stop_code"] = f"ST-{str(order).zfill(3)}"

        route_obj = st.get("transport_routes") or {}
        v_id = str(route_obj.get("vehicle_id")) if route_obj.get("vehicle_id") else None
        d_id = str(route_obj.get("driver_id")) if route_obj.get("driver_id") else None

        if not v_id and d_id and d_id in d_map:
            drv = d_map[d_id]
            if drv.get("assigned_vehicle_id"):
                v_id = str(drv.get("assigned_vehicle_id"))

        if v_id and v_id in v_map:
            v_data = v_map[v_id]
            bus_label = v_data.get("registration_no") or v_data.get("bus_number") or "Assigned"
            st["assigned_bus"] = bus_label
            if isinstance(st.get("transport_routes"), dict):
                st["transport_routes"]["assigned_bus"] = bus_label
                st["transport_routes"]["bus_number"] = bus_label
                st["transport_routes"]["vehicle_id"] = v_id
        else:
            st["assigned_bus"] = "Unassigned"

    if search:
        s = search.lower()
        stops = [
            st for st in stops
            if s in (st.get("stop_code") or "").lower()
            or s in (st.get("stop_name") or "").lower()
            or s in ((st.get("transport_routes") or {}).get("route_name") or "").lower()
        ]

    total = len(stops)
    start = (page - 1) * page_size
    paginated = stops[start: start + page_size]

    return {
        "success": True,
        "data": {
            "stops": paginated,
            "total": total,
            "page": page,
            "page_size": page_size,
            "total_pages": max(1, (total + page_size - 1) // page_size),
        }
    }


@router.get("/stops/{stop_id}")
async def get_stop(stop_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("transport_route_stops").select("*, transport_routes(*)").eq("id", stop_id)
    if target_school:
        q = q.eq("school_id", target_school)
    res = await q.maybe_single().aexecute()
    if not res or not res.data:
        raise HTTPException(status_code=404, detail="Stop not found")
    return {"success": True, "data": res.data}


@router.post("/stops")
async def create_stop(payload: dict, user=Depends(require_transport_admin)):
    sb = get_supabase()
    school_id = _resolve_school_id(user, payload)

    stop_code = payload.get("stop_code")
    if not stop_code:
        try:
            count_res = await sb.table("transport_route_stops").select("id").eq("school_id", school_id).aexecute()
            count = len(count_res.data or [])
        except Exception:
            count = 10
        stop_code = f"ST-{str(count + 1).zfill(3)}"

    stop_data = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "school_id": school_id,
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
    target_school = _resolve_school_id(user, payload)
    sb = get_supabase()
    allowed = {
        "route_id", "stop_name", "latitude", "longitude", "stop_order",
        "estimated_arrival", "stop_code", "stop_type",
        "landmark", "radius_meters", "status"
    }
    stop_data = {k: v for k, v in payload.items() if k in allowed}
    stop_data = apply_audit_fields(stop_data, user, is_create=False, table_name="transport_route_stops")
    q = sb.table("transport_route_stops").update(stop_data).eq("id", stop_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Stop updated successfully"}


@router.delete("/stops/{stop_id}")
async def delete_stop(stop_id: str, user=Depends(require_transport_admin)):
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    update_payload = apply_audit_fields({"status": "Deleted"}, user, is_create=False, table_name="transport_route_stops")
    q = sb.table("transport_route_stops").update(update_payload).eq("id", stop_id)
    if target_school:
        q = q.eq("school_id", target_school)
    await q.aexecute()
    return {"success": True, "message": "Stop deleted successfully"}


@router.get("/reports")
async def get_route_reports(
    school_id: Optional[str] = Query(None),
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    route_id: Optional[str] = Query(None),
    vehicle_id: Optional[str] = Query(None),
    driver_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    sb = get_supabase()

    if not end_date:
        end_date = date.today().isoformat()
    if not start_date:
        start_date = (date.today() - timedelta(days=30)).isoformat()

    routes_q = sb.table("transport_routes").select("*")
    if target_school:
        routes_q = routes_q.eq("school_id", target_school)
    routes_res = await routes_q.aexecute()
    routes_list = routes_res.data or []
    route_by_id = {str(r["id"]): r for r in routes_list if r.get("id")}

    trips_q = sb.table("vehicle_trips").select("*")
    if target_school:
        trips_q = trips_q.eq("school_id", target_school)
    trips_q = trips_q.gte("created_at", f"{start_date}T00:00:00Z").lte("created_at", f"{end_date}T23:59:59Z")
    trips_list = (await trips_q.aexecute()).data or []

    filtered_trips = []
    for t in trips_list:
        t_rid = str(t.get("route_id") or "")
        t_vid = str(t.get("vehicle_id") or "")
        t_did = str(t.get("driver_id") or "")
        r_obj = route_by_id.get(t_rid) or {}
        if not t_vid and r_obj.get("vehicle_id"):
            t_vid = str(r_obj.get("vehicle_id"))
        if not t_did and r_obj.get("driver_id"):
            t_did = str(r_obj.get("driver_id"))

        if route_id and t_rid != str(route_id):
            continue
        if vehicle_id and t_vid != str(vehicle_id):
            continue
        if driver_id and t_did != str(driver_id):
            continue
        if status and status != 'All':
            t_status = (t.get('status') or '').lower()
            if status.lower() == 'completed' and t_status != 'completed':
                continue
            if status.lower() == 'cancelled' and t_status != 'cancelled':
                continue
            if status.lower() == 'delayed' and (t_status != 'completed' or int(t.get('delay_minutes') or 0) <= 5):
                continue
            if status.lower() == 'on time' and (t_status != 'completed' or int(t.get('delay_minutes') or 0) > 5):
                continue
        filtered_trips.append(t)

    total_trips = len(filtered_trips)
    completed_trips_count = sum(1 for t in filtered_trips if t.get('status') == 'completed')
    cancelled_trips_count = sum(1 for t in filtered_trips if t.get('status') == 'cancelled')
    on_time_trips_count = sum(1 for t in filtered_trips if t.get('status') == 'completed' and int(t.get('delay_minutes') or 0) <= 5)
    delayed_trips_count = sum(1 for t in filtered_trips if t.get('status') == 'completed' and int(t.get('delay_minutes') or 0) > 5)

    total_distance_km = float(sum(float(t.get('distance_km') or 0) for t in filtered_trips))
    total_students = int(sum(int(t.get('students_count') or 0) for t in filtered_trips))

    average_on_time_pct = round((on_time_trips_count / completed_trips_count * 100), 2) if completed_trips_count > 0 else 0.0
    cancellation_rate_pct = round((cancelled_trips_count / total_trips * 100), 2) if total_trips > 0 else 0.0
    total_routes_count = len(routes_list)

    daily_groups = {}
    for t in filtered_trips:
        dt_str = t.get('created_at', '')
        date_part = dt_str.split('T')[0] if dt_str else start_date
        if date_part not in daily_groups:
            daily_groups[date_part] = {
                "date": date_part,
                "total_distance": 0.0,
                "total_trips": 0,
                "on_time_trips": 0,
                "delayed_trips": 0,
                "cancelled_trips": 0,
            }
        daily_groups[date_part]["total_trips"] += 1
        if t.get('status') == 'completed':
            daily_groups[date_part]["total_distance"] += float(t.get('distance_km') or 0)
            if int(t.get('delay_minutes') or 0) <= 5:
                daily_groups[date_part]["on_time_trips"] += 1
            else:
                daily_groups[date_part]["delayed_trips"] += 1
        elif t.get('status') == 'cancelled':
            daily_groups[date_part]["cancelled_trips"] += 1

    daily_trends = sorted(list(daily_groups.values()), key=lambda x: x['date'])
    for trend in daily_trends:
        trend["total_distance"] = round(trend["total_distance"], 2)

    route_details = []
    for r in routes_list:
        r_id_str = str(r.get('id'))
        r_veh_id = str(r.get('vehicle_id') or '')
        r_code = r.get('route_code', '')
        r_name = r.get('route_name', '')

        r_trips = [
            t for t in filtered_trips
            if str(t.get('route_id') or '') == r_id_str
            or (r_veh_id and not t.get('route_id') and str(t.get('vehicle_id') or '') == r_veh_id)
        ]
        r_total_trips = len(r_trips)
        r_completed = sum(1 for t in r_trips if t.get('status') == 'completed')
        r_cancelled = sum(1 for t in r_trips if t.get('status') == 'cancelled')
        r_on_time = sum(1 for t in r_trips if t.get('status') == 'completed' and int(t.get('delay_minutes') or 0) <= 5)
        r_on_time_pct = round((r_on_time / r_completed * 100), 2) if r_completed > 0 else 0.0
        r_avg_delay = round(sum(int(t.get('delay_minutes') or 0) for t in r_trips) / r_completed, 1) if r_completed > 0 else 0.0
        r_dist = round(sum(float(t.get('distance_km') or 0) for t in r_trips), 2)
        r_students = sum(int(t.get('students_count') or 0) for t in r_trips)

        route_details.append({
            "route_id": r_id_str,
            "route_code": r_code,
            "route_name": r_name,
            "total_trips": r_total_trips,
            "completed_trips": r_completed,
            "cancelled_trips": r_cancelled,
            "on_time_pct": r_on_time_pct,
            "avg_delay": r_avg_delay,
            "total_distance": r_dist,
            "students_transported": r_students,
        })

    route_details = sorted(route_details, key=lambda x: x['route_code'])
    routes_with_completed = [r for r in route_details if r['completed_trips'] > 0]

    best_route = max(routes_with_completed, key=lambda x: x['on_time_pct'], default=None)
    worst_route = min(routes_with_completed, key=lambda x: x['on_time_pct'], default=None)
    most_trips = max(route_details, key=lambda x: x['total_trips'], default=None)
    least_trips = min(route_details, key=lambda x: x['total_trips'], default=None)
    longest_route = max(route_details, key=lambda x: x['total_distance'], default=None)
    shortest_route = min(route_details, key=lambda x: x['total_distance'], default=None)

    summary = {
        "best_performing_route": {"name": best_route['route_name'] if best_route else "—", "value": f"{best_route['on_time_pct']}%" if best_route else "0.0%"},
        "worst_performing_route": {"name": worst_route['route_name'] if worst_route else "—", "value": f"{worst_route['on_time_pct']}%" if worst_route else "0.0%"},
        "most_trips_route": {"name": most_trips['route_name'] if most_trips else "—", "value": str(most_trips['total_trips']) if most_trips else "0"},
        "least_trips_route": {"name": least_trips['route_name'] if least_trips else "—", "value": str(least_trips['total_trips']) if least_trips else "0"},
        "longest_route": {"name": longest_route['route_name'] if longest_route else "—", "value": f"{longest_route['total_distance']} km" if longest_route else "0 km"},
        "shortest_route": {"name": shortest_route['route_name'] if shortest_route else "—", "value": f"{shortest_route['total_distance']} km" if shortest_route else "0 km"},
    }

    return {
        "success": True,
        "data": {
            "summary": {
                "total_routes": total_routes_count,
                "total_trips": total_trips,
                "total_distance": round(total_distance_km, 2),
                "total_students": total_students,
                "average_on_time": average_on_time_pct,
                "cancellation_rate": cancellation_rate_pct,
            },
            "status_donut": {
                "completed": completed_trips_count,
                "on_time": on_time_trips_count,
                "delayed": delayed_trips_count,
                "cancelled": cancelled_trips_count,
            },
            "trends": daily_trends,
            "routes_performance": route_details,
            "performance_summary": summary,
        }
    }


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
    sb = get_supabase()
    target_school = _resolve_school_id(user)
    user_id = user.get("id") if isinstance(user, dict) else getattr(user, "id", None)
    user_email = user.get("email") if isinstance(user, dict) else getattr(user, "email", None)
    
    driver_id = None
    if user_id:
        driver_res = await sb.table("drivers").select("id").or_(f"id.eq.{user_id},profile_id.eq.{user_id}").maybe_single().aexecute()
        if driver_res.data:
            driver_id = driver_res.data.get("id")
        elif user_email:
            driver_email_res = await sb.table("drivers").select("id").eq("email", user_email).maybe_single().aexecute()
            if driver_email_res.data:
                driver_id = driver_email_res.data.get("id")
                
    assigned_route_ids = set()
    shift_map = {}
    q = sb.table("transport_routes").select("*")
    if target_school:
        q = q.eq("school_id", target_school)
        
    res = await q.aexecute()
    raw_routes = res.data or []
    raw_routes = [_enrich_vehicle_dict(r) for r in raw_routes]
    
    v_map = {}
    try:
        v_res = await sb.table("vehicles").select("*").aexecute()
        for v in (v_res.data or []):
            if v.get("id"):
                v_map[str(v["id"])] = _enrich_vehicle_dict(v)
    except Exception:
        pass

    formatted_routes = []
    for r in raw_routes:
        r_id = str(r.get("id"))
        r_driver_id = str(r.get("driver_id")) if r.get("driver_id") else None
        
        is_assigned = (r_id in assigned_route_ids) or (driver_id and r_driver_id == str(driver_id)) or (r_driver_id == str(user_id))
        r["is_assigned"] = is_assigned

        vid = str(r.get("vehicle_id")) if r.get("vehicle_id") else None
        if vid and vid in v_map:
            veh = v_map[vid]
            r["bus_routes"] = veh
            r["transport_routes"] = veh
            r["vehicles"] = veh
            bus_label = veh.get("registration_no") or veh.get("bus_number") or "Assigned"
            r["registration_no"] = bus_label
            r["bus_number"] = bus_label
            r["assigned_bus"] = bus_label
            if veh.get("vehicle_type"):
                r["vehicle_type"] = veh.get("vehicle_type")

        dur = _calculate_duration_mins(r.get("start_time"), r.get("end_time"))
        r["travel_time_mins"] = dur
        r["estimated_duration_mins"] = dur
        
        if r_id in shift_map:
            r["shift"] = shift_map[r_id]
        elif not r.get("shift"):
            r["shift"] = "Morning Pickup" if "morning" in r.get("route_name", "").lower() else "Evening Drop"
            
        formatted_routes.append(r)
        
    formatted_routes.sort(key=lambda x: (not x.get("is_assigned", False), x.get("route_name", "")))
    return {"success": True, "data": formatted_routes}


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
    school_id: Optional[str] = Query(None),
    class_name: Optional[str] = Query(None),
    section: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    role: Optional[str] = Query(None),
    search: Optional[str] = Query(None),
    route_id: Optional[str] = Query(None),
    user=Depends(require_driver_or_admin)
):
    sb = get_supabase()
    target_school = _resolve_school_id(user, query_school_id=school_id)

    pq = sb.table("profiles").select("*")
    if target_school:
        pq = pq.eq("school_id", target_school)
    profiles = (await pq.aexecute()).data or []

    st_q = sb.table("student_transport").select("*, transport_routes(route_name, route_code), transport_route_stops(stop_name, stop_code)")
    if target_school:
        st_q = st_q.eq("school_id", target_school)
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
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("student_transport").select("*, profiles!student_transport_student_id_fkey(*)").or_(f"transport_stop_id.eq.{stop_id},stop_id.eq.{stop_id}")
    if target_school:
        q = q.eq("school_id", target_school)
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
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("student_transport").select("transport_stop_id, stop_id").or_(f"transport_route_id.eq.{route_id},route_id.eq.{route_id}")
    if target_school:
        q = q.eq("school_id", target_school)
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
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    ids = [sid for sid in (_safe_uuid(x) for x in payload.get_ids()) if sid]
    route_id = _safe_uuid(payload.route_id)
    stop_id = _safe_uuid(payload.stop_id)
    if not route_id or not stop_id:
        raise HTTPException(status_code=400, detail="Valid route_id and stop_id are required")
    if not ids:
        raise HTTPException(status_code=400, detail="At least one passenger_id is required")

    r_res = await sb.table("transport_routes").select("id, vehicle_id, school_id").eq("id", route_id).eq("school_id", target_school).maybe_single().aexecute()
    if not r_res or not r_res.data:
        raise HTTPException(status_code=404, detail="Route not found for this school")
    s_res = await sb.table("transport_route_stops").select("id").eq("id", stop_id).eq("route_id", route_id).neq("status", "Deleted").maybe_single().aexecute()
    if not s_res or not s_res.data:
        raise HTTPException(status_code=404, detail="Stop does not belong to the selected route")

    # Enforce vehicle capacity if vehicle is assigned
    vid = r_res.data.get("vehicle_id")
    if vid:
        v_res = await sb.table("vehicles").select("seating_capacity, total_capacity").eq("id", vid).maybe_single().aexecute()
        if v_res and v_res.data:
            cap = int(v_res.data.get("total_capacity") or v_res.data.get("seating_capacity") or 52)
            curr_res = await sb.table("student_transport").select("student_id").or_(f"transport_route_id.eq.{route_id},route_id.eq.{route_id}").eq("school_id", target_school).aexecute()
            curr_ids = {str(x["student_id"]) for x in (curr_res.data or []) if x.get("student_id")}
            new_total = len(curr_ids | set(ids))
            if new_total > cap:
                raise HTTPException(status_code=400, detail=f"Vehicle capacity exceeded ({new_total} > {cap} seats)")

    now_iso = datetime.utcnow().isoformat() + "Z"
    records = []
    for pid in set(ids):
        records.append(apply_audit_fields({
            "school_id": target_school,
            "student_id": pid,
            "route_id": route_id,
            "transport_route_id": route_id,
            "stop_id": stop_id,
            "transport_stop_id": stop_id,
            "assigned_at": now_iso,
        }, user, is_create=True, table_name="student_transport"))

    await sb.table("student_transport").upsert(records, on_conflict="school_id,student_id").aexecute()
    return {"success": True, "message": f"Assigned {len(records)} passenger(s) to stop", "count": len(records)}


@router.post("/passenger-assignment/unassign")
async def unassign_passengers_from_stop(
    payload: UnassignPassengersFromStopRequest,
    user=Depends(require_transport_admin),
):
    """Unassign one or more passengers/students from their transport stop."""
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    ids = [sid for sid in (_safe_uuid(x) for x in payload.get_ids()) if sid]
    if not ids:
        raise HTTPException(status_code=400, detail="At least one passenger_id is required")

    q = sb.table("student_transport").delete().eq("school_id", target_school).in_("student_id", ids)
    if payload.stop_id:
        sid = _safe_uuid(payload.stop_id)
        if sid:
            q = q.or_(f"transport_stop_id.eq.{sid},stop_id.eq.{sid}")
    await q.aexecute()
    return {"success": True, "message": f"Unassigned {len(ids)} passenger(s)"}


async def _verify_trip_access(trip_id: str, user: Any) -> dict:
    """Verify trip exists, belongs to user's school, and (for non-admin drivers) is assigned to them."""
    school_id = _resolve_school_id(user)
    t_rows = await exec_raw_sql(
        "SELECT * FROM public.vehicle_trips WHERE id::text = %s LIMIT 1;",
        (trip_id,),
        fetch=True,
    )
    if not t_rows:
        raise HTTPException(status_code=404, detail="Trip not found")
    trip = {k: (str(v) if isinstance(v, uuid.UUID) else v) for k, v in t_rows[0].items()}
    if school_id and trip.get("school_id") and str(trip["school_id"]) != str(school_id):
        raise HTTPException(status_code=403, detail="Access denied for trip from another school")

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
    school_id = _resolve_school_id(user)
    user_id = user.get("id")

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
                    school_id=sched.get("school_id"),
                    route_id=sched.get("route_id"),
                    start_time_iso=str(sched["start_time"]),
                    end_time_iso=str(sched["end_time"]),
                    is_recurring=sched.get("is_recurring", False)
                )

    rows = await exec_raw_sql(
        "SELECT public.fn_driver_start_trip(%s, %s, %s, %s, %s) as res;",
        (school_id, payload.route_id, user_id, payload.trip_id, payload.trip_type or 'pickup')
    )
    if rows and rows[0].get("res"):
        res = rows[0]["res"]
        if not res.get("success"):
            raise HTTPException(status_code=400, detail=res.get("message", "Failed to start trip"))
        trip_data = res.get("data") or {}
        await _broadcast_and_notify_route(
            school_id=school_id,
            route_id=payload.route_id,
            event_type="trip_started",
            ws_payload={"trip": trip_data, "trip_type": payload.trip_type or "pickup"},
            notif_title="School Bus Trip Started",
            notif_body=f"Your school bus has started the {payload.trip_type or 'pickup'} trip.",
            notif_category="trip_updates",
            reference_id=trip_data.get("id"),
            actor_id=user_id,
        )
        return res

    raise HTTPException(status_code=500, detail="Error executing driver start trip procedure")


@router.post("/driver/trips/{trip_id}/action")
async def driver_trip_action(trip_id: str, request: UnifiedTripActionRequest, user=Depends(require_driver_or_admin)):
    user_id = user.get("id")
    action = request.action.lower().strip()
    payload = request.payload or {}

    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    trip = await _verify_trip_access(valid_trip_id, user)

    payload_json = json.dumps(payload)
    rows = await exec_raw_sql(
        "SELECT public.fn_driver_trip_action(%s, %s, %s::jsonb, %s) as res;",
        (valid_trip_id, action, payload_json, user_id)
    )
    if rows and rows[0].get("res"):
        res = rows[0]["res"]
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
            notif_body = "Your school bus trip has been completed."
        elif action == "pause":
            notif_title = "Bus Temporarily Halted"
            notif_body = "The driver has temporarily paused the trip."
        elif action == "resume":
            notif_title = "Bus Trip Resumed"
            notif_body = "Your school bus is back on the route."
        await _broadcast_and_notify_route(
            school_id=trip.get("school_id"),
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
    target_school = _resolve_school_id(user)

    q = sb.table("vehicle_trips").select("*").in_("status", ["in_progress", "paused"]).order("updated_at", ascending=False)
    if target_school:
        q = q.eq("school_id", target_school)
    if route_id:
        q = q.eq("route_id", route_id)

    res = await q.aexecute()
    trips = res.data or []
    if not trips:
        return {"success": True, "data": None}

    trip = trips[0]
    return await get_trip_state(trip["id"], user)


async def exec_sql(sql: str, params: tuple = (), fetch: bool = True) -> List[Dict[str, Any]]:
    """Execute raw parameterized SQL query asynchronously via psycopg2."""
    def _run():
        conn = psycopg2.connect(settings.DATABASE_URL, connect_timeout=5)
        try:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(sql, params)
                if fetch:
                    rows = cur.fetchall()
                    conn.commit()
                    return [dict(r) for r in rows]
                else:
                    conn.commit()
                    return []
        except Exception as e:
            conn.rollback()
            raise e
        finally:
            conn.close()
    return await asyncio.to_thread(_run)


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
    by invoking the high-performance PostgreSQL stored procedure `fn_get_driver_upcoming_trip`.
    Past schedules whose scheduled time has already elapsed are strictly excluded.
    """
    school_id = _resolve_school_id(user)
    user_id = user.get("id") if isinstance(user, dict) else getattr(user, "id", None)
    
    if not user_id:
        return {"success": True, "data": None}

    # 1. Stored Procedure lookup
    try:
        rows = await exec_sql(
            "SELECT public.fn_get_driver_upcoming_trip(%s::uuid, %s::uuid) as trip_data;",
            (user_id, school_id if school_id else None),
            fetch=True
        )
        if rows and rows[0].get("trip_data"):
            return {"success": True, "data": rows[0]["trip_data"]}
    except Exception as e:
        logger.warning(f"Error calling fn_get_driver_upcoming_trip: {e}")

    # 2. Calendar schedules engine fallback (including recurring instances assigned to current user)
    try:
        from app.api.calendar import get_schedules
        now_dt = datetime.now(timezone.utc)
        start_iso = (now_dt - timedelta(minutes=15)).isoformat()
        end_iso = (now_dt + timedelta(days=14)).isoformat()
        
        sched_res = await get_schedules(
            start_date=start_iso,
            end_date=end_iso,
            assigned_to_me=True,
            user=user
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
    target_school = _resolve_school_id(user)
    sb = get_supabase()
    clean_trip_id = trip_id.split("_inst_")[0] if "_inst_" in trip_id else trip_id
    inst_date = trip_id.split("_inst_")[1] if "_inst_" in trip_id else None

    trip = None
    if inst_date:
        t_rows = await exec_sql(
            "SELECT * FROM public.vehicle_trips WHERE schedule_id::text = %s AND (schedule_instance_date = %s::date OR start_date = %s) AND (%s IS NULL OR school_id::text = %s) ORDER BY created_at DESC LIMIT 1;",
            (clean_trip_id, inst_date, inst_date, target_school, target_school)
        )
        if t_rows:
            trip = t_rows[0]

    if not trip:
        t_rows = await exec_sql(
            "SELECT * FROM public.vehicle_trips WHERE (id::text = %s OR schedule_id::text = %s) AND (%s IS NULL OR school_id::text = %s) ORDER BY CASE WHEN status IN ('in_progress', 'paused') THEN 1 WHEN status = 'completed' THEN 2 ELSE 3 END, updated_at DESC LIMIT 1;",
            (clean_trip_id, clean_trip_id, target_school, target_school)
        )
        if t_rows:
            trip = t_rows[0]

    if not trip:
        sched_rows = await exec_sql(
            "SELECT * FROM public.schedules WHERE id::text = %s AND (%s IS NULL OR school_id::text = %s) LIMIT 1;",
            (clean_trip_id, target_school, target_school)
        )
        sched = sched_rows[0] if sched_rows else None
        if sched:
            from app.api.calendar import sync_vehicle_trips_for_schedule
            await sync_vehicle_trips_for_schedule(
                s_id=sched["id"],
                school_id=sched.get("school_id"),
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

    route_id = trip.get("route_id")
    route_res = await sb.table("transport_routes").select("*, drivers(*)").eq("id", route_id).maybe_single().aexecute()
    route = route_res.data or {}
    if not route and route_id:
        route_res2 = await sb.table("transport_routes").select("*, drivers(*)").or_(f"id.eq.{route_id},vehicle_id.eq.{route_id}").maybe_single().aexecute()
        route = route_res2.data or {}

    veh_id = trip.get("vehicle_id") or route.get("vehicle_id")
    if veh_id:
        v_res = await sb.table("vehicles").select("*").eq("id", veh_id).maybe_single().aexecute()
        if v_res.data:
            veh = _enrich_vehicle_dict(v_res.data)
            route["vehicles"] = veh
            bus_label = veh.get("registration_no") or veh.get("bus_number") or "Assigned Bus"
            route["registration_no"] = bus_label
            route["bus_number"] = bus_label
            route["assigned_bus"] = bus_label
            trip["registration_no"] = bus_label
            trip["bus_number"] = bus_label

    dur = _calculate_duration_mins(route.get("start_time"), route.get("end_time"))
    route["travel_time_mins"] = dur
    route["estimated_duration_mins"] = dur

    actual_route_id = route.get("id") or route_id
    actual_trip_id = trip.get("id") or trip_id
    stops = []
    if actual_route_id:
        stops_res = await sb.table("transport_route_stops").select("*").eq("route_id", actual_route_id).neq("status", "Deleted").order("stop_order").aexecute()
        stops = stops_res.data or []

        stop_logs_res = await sb.table("trip_stop_logs").select("*").or_(f"trip_id.eq.{actual_trip_id},trip_id.eq.{trip_id}").aexecute()
        logs_map = {l["stop_id"]: l for l in (stop_logs_res.data or [])}

        for s in stops:
            s_id = str(s.get("id"))
            s_log = logs_map.get(s_id) or logs_map.get(_safe_uuid(s_id)) or {}
            s["status"] = s_log.get("status", "pending")
            s["actual_arrival"] = s_log.get("actual_arrival")

    ctx_students_map = {}
    ctx_stops_map = {}
    try:
        ctx_res = await call_sp(
            "fn_get_driver_trip_students_context",
            "%s::UUID, %s::UUID",
            (_safe_uuid(actual_trip_id), _safe_uuid(actual_route_id)),
        )
        for item in ((ctx_res or {}).get("students") or []):
            ctx_students_map[str(item.get("student_id"))] = item
        for s_item in ((ctx_res or {}).get("stops") or []):
            ctx_stops_map[str(s_item.get("stop_id"))] = s_item
    except Exception:
        pass

    for s in stops:
        s_id = str(s.get("id"))
        s_ctx = ctx_stops_map.get(s_id) or {}
        s["total_students"] = s_ctx.get("total_students", 0)
        s["absent_or_leave_count"] = s_ctx.get("absent_or_leave_count", 0)
        s["all_students_absent"] = bool(s_ctx.get("all_students_absent", False))

    students = []
    if actual_route_id:
        st_res = await sb.table("student_transport").select("*, profiles!student_transport_student_id_fkey(*)").eq("transport_route_id", actual_route_id).aexecute()
        student_assignments = st_res.data or []
        if not student_assignments and route_id:
            st_res2 = await sb.table("student_transport").select("*, profiles!student_transport_student_id_fkey(*)").or_(f"route_id.eq.{route_id},transport_route_id.eq.{route_id}").aexecute()
            student_assignments = st_res2.data or []

        st_logs_res = await sb.table("student_trip_logs").select("*").or_(f"trip_id.eq.{actual_trip_id},trip_id.eq.{trip_id}").aexecute()
        st_logs_map = {l["student_id"]: l for l in (st_logs_res.data or [])}

        for sa in student_assignments:
            p = sa.get("profiles") or sa.get("profiles!student_transport_student_id_fkey") or {}
            st_id = str(sa.get("student_id") or sa.get("id"))
            st_log = st_logs_map.get(st_id) or st_logs_map.get(_safe_uuid(st_id)) or {}
            st_ctx = ctx_students_map.get(st_id) or {}
            on_leave = bool(st_ctx.get("on_leave", False))
            avail_status = st_ctx.get("availability_status") or ("not_travelling" if on_leave else "going")
            raw_status = st_log.get("status", "yet_to_pick")
            if raw_status == "yet_to_pick" and (on_leave or avail_status == "not_travelling"):
                raw_status = "absent"
            students.append({
                "id": st_id,
                "full_name": p.get("full_name") or "Student",
                "class_name": p.get("class") or "N/A",
                "roll_number": p.get("roll_number") or "",
                "phone": p.get("phone") or "",
                "avatar_url": p.get("avatar_url"),
                "stop_id": sa.get("transport_stop_id") or sa.get("stop_id"),
                "seat_no": sa.get("seat_no"),
                "status": raw_status,
                "drop_stop_id": st_log.get("drop_stop_id"),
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

    return {
        "success": True,
        "data": {
            "trip": trip,
            "status": trip.get("status") if trip else "scheduled",
            "trip_id": trip.get("id") if trip else trip_id,
            "route": route,
            "stops": stops,
            "students": students
        }
    }


@router.post("/driver/trips/{trip_id}/students/status")
async def update_students_status(trip_id: str, payload: UpdateStudentsStatusRequest, user=Depends(require_driver_or_admin)):
    sb = get_supabase()
    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    trip = await _verify_trip_access(valid_trip_id, user)
    school_id = str(trip.get("school_id") or _resolve_school_id(user))
    now_str = datetime.utcnow().isoformat()

    for s in payload.students:
        valid_student_id = _safe_uuid(s.student_id)
        if not valid_student_id:
            continue

        if s.status == "dropped":
            drop_sid = _safe_uuid(s.drop_stop_id or s.stop_id)
            existing_log = await sb.table("student_trip_logs").select("id, stop_id").eq("trip_id", valid_trip_id).eq("student_id", valid_student_id).maybe_single().aexecute()
            if existing_log and existing_log.data:
                await sb.table("student_trip_logs").update({
                    "status": "dropped",
                    "drop_stop_id": drop_sid,
                    "updated_at": now_str,
                }).eq("trip_id", valid_trip_id).eq("student_id", valid_student_id).aexecute()
            else:
                st_assign = await sb.table("student_transport").select("transport_stop_id, stop_id").eq("student_id", valid_student_id).maybe_single().aexecute()
                pickup_sid = _safe_uuid(st_assign.data.get("transport_stop_id") or st_assign.data.get("stop_id")) if (st_assign and st_assign.data) else None
                await sb.table("student_trip_logs").insert({
                    "school_id": school_id,
                    "trip_id": valid_trip_id,
                    "student_id": valid_student_id,
                    "stop_id": pickup_sid,
                    "drop_stop_id": drop_sid,
                    "status": "dropped",
                    "updated_at": now_str,
                }).aexecute()
            continue

        update_data = {
            "school_id": school_id,
            "trip_id": valid_trip_id,
            "student_id": valid_student_id,
            "status": s.status,
            "updated_at": now_str
        }
        if s.stop_id:
            update_data["stop_id"] = _safe_uuid(s.stop_id)
        else:
            try:
                st_assign = await sb.table("student_transport").select("transport_stop_id, stop_id").eq("student_id", valid_student_id).maybe_single().aexecute()
                if st_assign and st_assign.data:
                    update_data["stop_id"] = _safe_uuid(st_assign.data.get("transport_stop_id") or st_assign.data.get("stop_id"))
            except Exception:
                pass
        if s.status in ("picked", "yet_to_pick", "absent"):
            update_data["drop_stop_id"] = None

        await sb.table("student_trip_logs").upsert(update_data, on_conflict="trip_id,student_id").aexecute()

    # Sync live onboard count to route & vehicle
    try:
        onboard_res = await sb.table("student_trip_logs").select("id").eq("trip_id", valid_trip_id).eq("status", "picked").aexecute()
        onboard_count = len(onboard_res.data or [])
        if trip.get("route_id"):
            await sb.table("transport_routes").update({"students_on_board": onboard_count}).eq("id", trip["route_id"]).aexecute()
        if trip.get("vehicle_id"):
            await sb.table("vehicles").update({"students_on_board": onboard_count}).eq("id", trip["vehicle_id"]).aexecute()
    except Exception:
        pass

    picked_or_dropped = [
        _safe_uuid(s.student_id)
        for s in payload.students
        if s.status in ("picked", "dropped") and _safe_uuid(s.student_id)
    ]
    await _broadcast_and_notify_route(
        school_id=school_id,
        route_id=trip.get("route_id"),
        event_type="student_status_updated",
        ws_payload={
            "trip_id": valid_trip_id,
            "students": [s.dict() for s in payload.students],
        },
        notif_title="Boarding Status Updated" if picked_or_dropped else None,
        notif_body="Your boarding/drop status has been updated by the driver." if picked_or_dropped else None,
        notif_category="trip_updates",
        reference_id=valid_trip_id,
        actor_id=user.get("id"),
        target_student_ids=picked_or_dropped if picked_or_dropped else None,
    )

    return {"success": True, "message": "Student statuses updated"}


@router.post("/driver/trips/{trip_id}/stops/{stop_id}/complete")
async def complete_stop(trip_id: str, stop_id: str, user=Depends(require_driver_or_admin)):
    sb = get_supabase()
    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    trip = await _verify_trip_access(valid_trip_id, user)
    now_str = datetime.utcnow().isoformat()
    school_id = str(trip.get("school_id") or _resolve_school_id(user))

    real_stop_id = _safe_uuid(stop_id)
    if not real_stop_id:
        raise HTTPException(status_code=400, detail="Invalid stop_id")

    stop_upd = {
        "school_id": school_id,
        "trip_id": valid_trip_id,
        "stop_id": real_stop_id,
        "status": "completed",
        "actual_arrival": now_str,
        "updated_at": now_str,
    }
    await sb.table("trip_stop_logs").upsert(stop_upd, on_conflict="trip_id,stop_id").aexecute()

    completed_stop_name = None
    try:
        stop_res = await sb.table("transport_route_stops").select("route_id, stop_order, stop_name").eq("id", real_stop_id).maybe_single().aexecute()
        if stop_res and stop_res.data:
            completed_stop_name = stop_res.data.get("stop_name")
            route_id = stop_res.data["route_id"]
            order = stop_res.data["stop_order"]
            next_res = await sb.table("transport_route_stops").select("stop_name, estimated_arrival").eq("route_id", route_id).neq("status", "Deleted").gt("stop_order", order).order("stop_order").limit(1).maybe_single().aexecute()
            if next_res and next_res.data:
                v_upd = {
                    "next_stop": next_res.data["stop_name"],
                    "next_stop_eta": next_res.data.get("estimated_arrival"),
                    "updated_at": now_str,
                }
                await sb.table("transport_routes").update(v_upd).eq("id", route_id).aexecute()
    except Exception as ex:
        logger.warning(f"Notice updating next_stop: {ex}")

    await _broadcast_and_notify_route(
        school_id=school_id,
        route_id=trip.get("route_id"),
        event_type="stop_completed",
        ws_payload={
            "trip_id": valid_trip_id,
            "stop_id": real_stop_id,
            "stop_name": completed_stop_name,
            "actual_arrival": now_str,
        },
        notif_title=f"Bus Reached {completed_stop_name}" if completed_stop_name else None,
        notif_body=f"School bus arrived at {completed_stop_name}." if completed_stop_name else None,
        notif_category="trip_updates",
        reference_id=valid_trip_id,
        actor_id=user.get("id"),
    )

    return {"success": True, "message": "Stop completed"}


@router.post("/driver/trips/{trip_id}/location")
async def update_trip_location(trip_id: str, payload: UpdateLocationRequest, user=Depends(require_driver_or_admin)):
    sb = get_supabase()
    valid_trip_id = _safe_uuid(trip_id)
    if not valid_trip_id:
        raise HTTPException(status_code=400, detail="Invalid trip_id")
    t_data = await _verify_trip_access(valid_trip_id, user)
    if t_data.get("status") == "paused":
        return {"success": True, "message": "Location update skipped while trip is paused"}

    now_str = datetime.utcnow().isoformat() + "Z"
    school_id = str(t_data.get("school_id") or _resolve_school_id(user))
    route_id = t_data.get("route_id")
    vehicle_id = t_data.get("vehicle_id")

    if not vehicle_id and route_id:
        r_res = await sb.table("transport_routes").select("vehicle_id").eq("id", route_id).maybe_single().aexecute()
        if r_res and r_res.data:
            vehicle_id = r_res.data.get("vehicle_id")

    loc_upd = {
        "current_lat": payload.latitude,
        "current_lng": payload.longitude,
        "updated_at": now_str,
    }
    if payload.bus_position_ratio is not None:
        loc_upd["bus_position_ratio"] = payload.bus_position_ratio
    if payload.current_stop_index is not None:
        loc_upd["current_stop_index"] = payload.current_stop_index
    if payload.elapsed_seconds is not None:
        loc_upd["elapsed_seconds"] = payload.elapsed_seconds
    if payload.distance_km is not None:
        loc_upd["distance_km"] = payload.distance_km

    await sb.table("vehicle_trips").update(loc_upd).eq("id", valid_trip_id).aexecute()

    # Log GPS breadcrumb to vehicle_location_logs
    if vehicle_id:
        try:
            await sb.table("vehicle_location_logs").insert({
                "id": str(uuid.uuid4()),
                "school_id": school_id,
                "vehicle_id": vehicle_id,
                "route_id": route_id,
                "trip_id": valid_trip_id,
                "latitude": payload.latitude,
                "longitude": payload.longitude,
                "speed": payload.speed,
                "heading": payload.heading,
                "accuracy_m": payload.accuracy_m,
                "recorded_at": now_str,
            }).aexecute()
        except Exception as e:
            logger.warning(f"GPS breadcrumb insert notice: {e}")

    route_upd = {
        "latitude": payload.latitude,
        "longitude": payload.longitude,
        "updated_at": now_str,
    }
    if payload.live_status:
        route_upd["live_status"] = payload.live_status
    if payload.students_on_board is not None:
        route_upd["students_on_board"] = payload.students_on_board
    if route_id:
        try:
            await sb.table("transport_routes").update(route_upd).eq("id", route_id).aexecute()
        except Exception:
            pass

    if vehicle_id:
        veh_upd = {
            "current_lat": payload.latitude,
            "current_lng": payload.longitude,
            "speed": payload.speed,
            "heading": payload.heading,
            "last_ping_at": now_str,
            "updated_at": now_str,
        }
        if payload.live_status:
            veh_upd["live_status"] = payload.live_status
        if payload.students_on_board is not None:
            veh_upd["students_on_board"] = payload.students_on_board
        try:
            await sb.table("vehicles").update(veh_upd).eq("id", vehicle_id).aexecute()
        except Exception:
            pass

    await _broadcast_and_notify_route(
        school_id=school_id,
        route_id=route_id,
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
        "school_id": _safe_uuid(trip.get("school_id")),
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
        school_id=trip.get("school_id"),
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
        "school_id": _safe_uuid(trip.get("school_id")),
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
        school_id=trip.get("school_id"),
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
    sb = get_supabase()
    now_str = datetime.utcnow().isoformat()

    await sb.table("vehicle_trips").update({
        "status": "completed",
        "actual_end": now_str,
        "updated_at": now_str,
    }).eq("id", valid_trip_id).aexecute()

    route_id = trip.get("route_id")
    vehicle_id = trip.get("vehicle_id")
    v_upd = {
        "live_status": "offline",
        "is_visible": False,
        "students_on_board": 0,
        "updated_at": now_str,
    }
    if route_id:
        try:
            await sb.table("transport_routes").update(v_upd).eq("id", route_id).aexecute()
        except Exception:
            pass
    if vehicle_id:
        try:
            await sb.table("vehicles").update(v_upd).eq("id", vehicle_id).aexecute()
        except Exception:
            pass

    await _broadcast_and_notify_route(
        school_id=trip.get("school_id"),
        route_id=route_id,
        event_type="trip_completed",
        ws_payload={"trip_id": valid_trip_id, "actual_end": now_str},
        notif_title="School Bus Trip Completed",
        notif_body="Your school bus trip has finished safely.",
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
    sb = get_supabase()
    target_school = _resolve_school_id(user)
    target_date_str = schedule_date or str(date.today())
    user_id = str(user.get("id") if isinstance(user, dict) else getattr(user, "id", ""))
    role = (user.get("role") if isinstance(user, dict) else getattr(user, "role", "") or "").lower()

    try:
        dt = datetime.strptime(target_date_str, "%Y-%m-%d").date()
    except Exception:
        dt = date.today()

    if view_mode == "Week":
        start_dt = dt - timedelta(days=dt.weekday())
        end_dt = start_dt + timedelta(days=6)
    elif view_mode == "Month":
        start_dt = dt.replace(day=1)
        next_month = (start_dt.replace(day=28) + timedelta(days=4)).replace(day=1)
        end_dt = next_month - timedelta(days=1)
    else:
        start_dt = dt
        end_dt = dt

    # Resolve driver_id for driver users
    driver_ids = set()
    if user_id:
        driver_ids.add(user_id)
        d_rows = await exec_raw_sql(
            "SELECT id FROM public.drivers WHERE (id::text = %s OR profile_id::text = %s) AND (%s IS NULL OR school_id::text = %s);",
            (user_id, user_id, target_school, target_school),
            fetch=True,
        )
        for d in d_rows:
            driver_ids.add(str(d["id"]))

    rq = sb.table("transport_routes").select("*")
    if target_school:
        rq = rq.eq("school_id", target_school)
    all_routes = (await rq.aexecute()).data or []

    if role == "driver":
        assigned_routes = [r for r in all_routes if r.get("driver_id") and str(r["driver_id"]) in driver_ids]
    else:
        assigned_routes = all_routes

    if route_filter and route_filter != "All Routes":
        rf = route_filter.lower()
        assigned_routes = [
            r for r in assigned_routes
            if rf in (r.get("route_code") or "").lower() or rf in (r.get("route_name") or "").lower()
        ]

    route_map = {str(r["id"]): r for r in assigned_routes}
    route_ids = list(route_map.keys())

    # Fetch real trips in range
    tq = sb.table("vehicle_trips").select("*").eq("school_id", target_school)
    raw_trips = (await tq.aexecute()).data or []
    trips_in_range = []
    for t in raw_trips:
        t_rid = str(t.get("route_id") or "")
        if role == "driver" and t_rid not in route_map and str(t.get("driver_id") or "") not in driver_ids:
            continue
        if route_filter and route_filter != "All Routes" and t_rid not in route_map:
            continue
        t_date_str = str(t.get("schedule_instance_date") or t.get("start_date") or (t.get("scheduled_start") or "")[:10])[:10]
        try:
            t_d = datetime.strptime(t_date_str, "%Y-%m-%d").date()
            if start_dt <= t_d <= end_dt:
                trips_in_range.append((t_date_str, t))
        except Exception:
            continue

    # Fetch stops & student counts for assigned routes
    stops_by_route = {}
    student_count_by_stop = {}
    if route_ids:
        stops_res = await sb.table("transport_route_stops").select("*").in_("route_id", route_ids).neq("status", "Deleted").order("stop_order").aexecute()
        for s in (stops_res.data or []):
            stops_by_route.setdefault(str(s["route_id"]), []).append(s)
        st_res = await sb.table("student_transport").select("transport_stop_id, stop_id").in_("transport_route_id", route_ids).aexecute()
        for st in (st_res.data or []):
            sid = str(st.get("transport_stop_id") or st.get("stop_id") or "")
            if sid:
                student_count_by_stop[sid] = student_count_by_stop.get(sid, 0) + 1

    badge_colors = ["purple", "blue", "green", "orange"]
    formatted_trips = []
    total_stops_cnt = 0
    total_students_cnt = 0
    total_duty_mins = 0
    completed_cnt = 0
    upcoming_cnt = 0
    pending_cnt = 0
    skipped_cnt = 0

    for idx, (t_date_str, t) in enumerate(trips_in_range):
        rid = str(t.get("route_id") or "")
        r = route_map.get(rid) or {}
        r_stops = stops_by_route.get(rid, [])
        t_status_raw = (t.get("status") or "scheduled").lower()
        if t_status_raw == "completed":
            t_status = "Completed"
            completed_cnt += 1
        elif t_status_raw in ("in_progress", "paused"):
            t_status = "Ongoing"
            pending_cnt += 1
        elif t_status_raw == "cancelled":
            t_status = "Cancelled"
            skipped_cnt += 1
        else:
            t_status = "Upcoming"
            upcoming_cnt += 1

        st_str = str(t.get("start_time") or r.get("start_time") or "07:00")
        et_str = str(t.get("end_time") or r.get("end_time") or "08:00")
        total_duty_mins += _calculate_duration_mins(st_str, et_str)

        f_stops = []
        trip_students = 0
        for s_idx, s in enumerate(r_stops):
            sid = str(s["id"])
            scnt = student_count_by_stop.get(sid, 0)
            trip_students += scnt
            f_stops.append({
                "id": sid,
                "stop_name": s.get("stop_name") or "Stop",
                "stop_time": str(s.get("estimated_arrival") or "")[:5] or "—",
                "student_count": scnt,
                "is_start": s_idx == 0,
                "is_end": s_idx == len(r_stops) - 1,
                "status": "completed" if t_status_raw == "completed" else "pending",
            })

        total_stops_cnt += len(r_stops)
        total_students_cnt += trip_students
        ttype = (t.get("trip_type") or "pickup").capitalize()
        formatted_trips.append({
            "id": t["id"],
            "trip_id": t["id"],
            "route_id": rid,
            "date": t_date_str,
            "route_code": r.get("route_code") or "—",
            "route_name": r.get("route_name") or "Assigned Route",
            "duty_type": f"{ttype} Duty",
            "trip_title": f"{ttype} Trip",
            "time_window": f"{st_str[:5]} - {et_str[:5]}",
            "status": t_status,
            "badge_color": badge_colors[idx % len(badge_colors)],
            "total_stops": len(r_stops),
            "total_students": trip_students,
            "stops": f_stops,
        })

    reminders = []
    for t in formatted_trips:
        if t["status"] in ("Upcoming", "Ongoing"):
            reminders.append({
                "route_code": t["route_code"],
                "trip_title": t["trip_title"],
                "starts_in": t["time_window"],
            })

    schedule = {
        "routes_assigned": len(assigned_routes),
        "total_trips": len(formatted_trips),
        "total_stops": total_stops_cnt,
        "total_students": total_students_cnt,
        "total_duty_time": f"{total_duty_mins // 60}h {total_duty_mins % 60}m",
        "completed_trips": completed_cnt,
        "upcoming_trips": upcoming_cnt,
        "pending_trips": pending_cnt,
        "skipped_trips": skipped_cnt,
    }

    return {
        "success": True,
        "data": {
            "schedule": schedule,
            "trips": formatted_trips,
            "reminders": reminders[:5],
            "available_routes": [r.get("route_code") or r.get("route_name") for r in assigned_routes if r.get("route_code") or r.get("route_name")],
        }
    }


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
    school_id: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    sb = get_supabase()
    target_school = _resolve_school_id(user, query_school_id=school_id)
    q = sb.table("emergency_contacts").select("*").order("created_at", ascending=True)
    if target_school:
        q = q.eq("school_id", target_school)
    res = await q.aexecute()
    return {"success": True, "data": res.data or []}


@router.post("/emergency/contacts")
async def create_emergency_contact(
    payload: CreateEmergencyContactRequest,
    user=Depends(require_transport_admin),
):
    sb = get_supabase()
    sid = _resolve_school_id(user)
    contact_data = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "school_id": sid,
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
    sid = _resolve_school_id(user)
    sb = get_supabase()
    q = sb.table("emergency_contacts").delete().eq("id", contact_id)
    if sid:
        q = q.eq("school_id", sid)
    await q.aexecute()
    return {"success": True, "message": "Contact removed"}


@router.get("/emergency/alerts")
async def get_emergency_alerts_history(
    school_id: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    user=Depends(get_current_user),
):
    sb = get_supabase()
    sid = _resolve_school_id(user, query_school_id=school_id)
    query = sb.table("emergency_alerts").select("*").order("created_at", ascending=False)
    if sid:
        query = query.eq("school_id", sid)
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
    sid = _resolve_school_id(user)
    user_name = get_audit_user_identity(user)
    user_role = user.get("role") if isinstance(user, dict) else "user"
    user_phone = user.get("phone") if isinstance(user, dict) else None

    alert_obj = apply_audit_fields({
        "id": str(uuid.uuid4()),
        "school_id": sid,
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
            "school_id": sid,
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
        "message": "Emergency SOS broadcasted successfully to School Admin & Control Room",
        "data": created_alert
    }


@router.put("/emergency/alerts/{alert_id}/status")
async def update_emergency_alert_status(
    alert_id: str,
    payload: UpdateEmergencyAlertStatusRequest,
    user=Depends(require_transport_admin),
):
    sid = _resolve_school_id(user)
    sb = get_supabase()
    now_str = datetime.utcnow().isoformat()
    update_data = {"status": payload.status}
    if payload.status == "Resolved":
        update_data["resolved_at"] = now_str
        resolved_uuid = get_audit_user_uuid(user)
        if resolved_uuid:
            update_data["resolved_by"] = resolved_uuid
    update_data = apply_audit_fields(update_data, user, is_create=False, table_name="emergency_alerts")

    q = sb.table("emergency_alerts").update(update_data).eq("id", alert_id)
    if sid:
        q = q.eq("school_id", sid)
    await q.aexecute()
    return {"success": True, "message": f"Emergency alert status updated to {payload.status}"}


@router.get("/emergency/current-location")
async def get_emergency_current_location(
    user=Depends(get_current_user),
):
    sid = _resolve_school_id(user)
    sb = get_supabase()
    try:
        vq = sb.table("vehicles").select("id, bus_number, registration_no, current_lat, current_lng, last_ping_at, live_status").not_.is_("current_lat", "null").order("last_ping_at", ascending=False).limit(1)
        if sid:
            vq = vq.eq("school_id", sid)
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

    school_id = _resolve_school_id(user, query_school_id=claims.get("school_id"))
    if school_id and str(claims.get("school_id")) != str(school_id):
        return {"success": False, "valid": False, "detail": "Bus pass belongs to another institution"}

    student_id = _safe_uuid(claims.get("student_id"))
    if not student_id:
        return {"success": False, "valid": False, "detail": "Invalid student_id in pass"}

    ov = await call_sp(
        "fn_get_student_transport_overview",
        "%s::UUID, %s::UUID, %s::TEXT",
        (claims.get("school_id"), student_id, None),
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
    school_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    res = await call_sp(
        "fn_list_transport_change_requests",
        "%s::UUID, %s::TEXT",
        (target_school, status),
    )
    return {"success": True, "data": (res or {}).get("data") or []}


@router.post("/change-requests/{request_id}/review")
async def review_transport_change_request(
    request_id: str,
    payload: ReviewChangeRequestBody,
    school_id: Optional[str] = Query(None),
    user=Depends(require_transport_admin),
):
    target_school = _resolve_school_id(user, query_school_id=school_id)
    valid_req_id = _safe_uuid(request_id)
    if not valid_req_id:
        raise HTTPException(status_code=400, detail="Invalid request_id")
    res = await call_sp(
        "fn_review_transport_change_request",
        "%s::UUID, %s::UUID, %s::UUID, %s::TEXT, %s::TEXT",
        (target_school, valid_req_id, get_audit_user_uuid(user), payload.status, payload.remarks),
    )
    if not res or not res.get("success"):
        raise HTTPException(status_code=400, detail=(res or {}).get("error", "Failed to review change request"))

    await _broadcast_and_notify_route(
        school_id=target_school,
        route_id=res.get("route_id"),
        event_type="change_request_reviewed",
        ws_payload=res,
    )
    return {"success": True, "data": res}
