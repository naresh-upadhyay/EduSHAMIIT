"""
Universal Calendar, Timetable, and Scheduling Engine API for EduSHAMIIT ERP.
Multi-tenant, enterprise-grade scheduling system supporting all user roles, recurrence rules,
smart conflict detection, resource reservations, participant assignments, RSVP workflows, and audit logging.
"""
from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response
from pydantic import BaseModel, Field
from typing import Optional, List, Dict, Any, Union
from datetime import datetime, date, time, timedelta, timezone
from zoneinfo import ZoneInfo
import json
import uuid
import logging
import asyncio
import psycopg2
from psycopg2.extras import RealDictCursor

from app.config import settings
from app.middleware.auth import get_current_user, require_institute_id, require_any_role, require_module_rbac
from app.api.live_classes import sync_schedule_to_live_class

logger = logging.getLogger(__name__)
router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("calendar.screen.main.view", "calendar.screen.main.read", "academic_teacher_portal.screen.calendar.view", "academic_student_portal.screen.calendar.view"),
        create_keys=("calendar.screen.main.create", "academic_teacher_portal.screen.calendar.create"),
        update_keys=("calendar.screen.main.update", "academic_teacher_portal.screen.calendar.update"),
        delete_keys=("calendar.screen.main.delete", "academic_teacher_portal.screen.calendar.delete"),
        block_non_staff_writes=True,
        student_allowed_post_suffixes=("/rsvp", "/comments"),
    ))])
# ============================================================================
# HELPER FUNCTIONS & RAW SQL EXECUTION
# ============================================================================

async def exec_sql(sql: str, params: tuple = (), fetch: bool = True):
    """Execute SQL asynchronously using the shared db_pool."""
    from app.services.db_pool import exec_sql as _pooled_exec_sql
    return await _pooled_exec_sql(sql, params, fetch=fetch)


_SCHEDULE_SCHEMA_ENSURED = False


async def _ensure_schedule_schema_columns(force: bool = False):
    """Idempotently ensure migration 225/295 columns exist on public.schedules and schedule_participants."""
    global _SCHEDULE_SCHEMA_ENSURED
    if _SCHEDULE_SCHEMA_ENSURED and not force:
        return
    try:
        await exec_sql(
            """
            ALTER TABLE public.schedules
                ADD COLUMN IF NOT EXISTS recurring_parent_id UUID REFERENCES public.schedules(id) ON DELETE CASCADE,
                ADD COLUMN IF NOT EXISTS original_instance_date DATE,
                ADD COLUMN IF NOT EXISTS recurrence_exception_type VARCHAR(30) DEFAULT 'none',
                ADD COLUMN IF NOT EXISTS audience_type TEXT DEFAULT 'individual',
                ADD COLUMN IF NOT EXISTS target_roles JSONB DEFAULT '[]'::jsonb,
                ADD COLUMN IF NOT EXISTS target_classes JSONB DEFAULT '[]'::jsonb,
                ADD COLUMN IF NOT EXISTS target_class_sections JSONB DEFAULT '[]'::jsonb,
                ADD COLUMN IF NOT EXISTS target_user_ids JSONB DEFAULT '[]'::jsonb,
                ADD COLUMN IF NOT EXISTS route_id UUID;
            ALTER TABLE public.schedule_participants
                ADD COLUMN IF NOT EXISTS class_id UUID,
                ADD COLUMN IF NOT EXISTS section_id UUID,
                ADD COLUMN IF NOT EXISTS target_subject_id UUID,
                ADD COLUMN IF NOT EXISTS target_subject TEXT;
            """,
            fetch=False,
        )
        _SCHEDULE_SCHEMA_ENSURED = True
    except Exception as schema_err:
        logger.warning(f"[Calendar Schema Ensure Warning]: {schema_err}")


def _serialize_datetime(val: Any) -> Any:
    """Format dates, datetimes, and UUIDs for clean JSON serialization."""
    if isinstance(val, (datetime, date, time)):
        return val.isoformat()
    if isinstance(val, uuid.UUID):
        return str(val)
    if isinstance(val, dict):
        return {k: _serialize_datetime(v) for k, v in val.items()}
    if isinstance(val, list):
        return [_serialize_datetime(v) for v in val]
    return val


async def dispatch_calendar_notification(
    institute_id: str,
    user_id: str,
    title: str,
    body: str,
    schedule_id: str,
    priority: str = "normal"
):
    """Insert notification for participant assignment or schedule update."""
    try:
        sql = """
            INSERT INTO public.notifications (
                id, institute_id, user_id, title, body, type, reference_id, reference_type, is_read, priority, created_at
            ) VALUES (
                gen_random_uuid(), %s, %s, %s, %s, 'calendar_schedule', %s, 'schedule', FALSE, %s, NOW()
            )
        """
        await exec_sql(sql, (institute_id, user_id, title, body, schedule_id, priority), fetch=False)
    except Exception as e:
        logger.error(f"[Calendar Notification Error]: {e}")


async def record_schedule_audit_log(
    schedule_id: str,
    institute_id: str,
    user_id: str,
    action: str,
    old_data: Optional[Dict[str, Any]] = None,
    new_data: Optional[Dict[str, Any]] = None,
    summary: str = ""
):
    """Save immutable version revision and audit log for compliance."""
    try:
        # 1. Fetch current max version
        rows = await exec_sql(
            "SELECT COALESCE(MAX(version), 0) + 1 AS next_ver FROM public.schedule_revisions WHERE schedule_id = %s",
            (schedule_id,)
        )
        next_version = rows[0]["next_ver"] if rows else 1

        diff_payload = {
            "action": action,
            "old": old_data or {},
            "new": new_data or {},
            "timestamp": datetime.now(timezone.utc).isoformat()
        }

        # 2. Insert revision
        await exec_sql(
            """
            INSERT INTO public.schedule_revisions (
                id, schedule_id, version, changed_by, change_summary, diff_data, created_at
            ) VALUES (
                gen_random_uuid(), %s, %s, %s, %s, %s, NOW()
            )
            """,
            (schedule_id, next_version, user_id, summary or f"{action.capitalize()} schedule", json.dumps(diff_payload, default=str)),
            fetch=False
        )

        # 3. Log to system audit_logs table if available
        try:
            await exec_sql(
                """
                INSERT INTO public.audit_logs (
                    id, institute_id, user_id, action, module, record_id, details, created_at
                ) VALUES (
                    gen_random_uuid(), %s, %s, %s, 'Universal Calendar', %s, %s, NOW()
                )
                """,
                (institute_id, user_id, f"CALENDAR_{action.upper()}", schedule_id, summary),
                fetch=False
            )
        except Exception:
            pass
    except Exception as e:
        logger.error(f"[Schedule Audit Log Error]: {e}")


async def sync_vehicle_trips_for_schedule(
    s_id: str,
    institute_id: Optional[str] = None,
    route_id: Optional[str] = None,
    start_time_iso: Optional[str] = None,
    end_time_iso: Optional[str] = None,
    is_recurring: bool = False,
    recurrence_obj: Optional[Any] = None
):
    """
    Generate or synchronize individual vehicle_trips records for each day of a schedule.
    Every calendar occurrence gets an individual row in vehicle_trips with its own unique trip_id.
    """
    if not s_id:
        return

    try:
        await exec_sql("SELECT public.fn_sync_schedule_vehicle_trips(%s::uuid)", (s_id,), fetch=False)
    except Exception as e:
        logger.error(f"[Vehicle Trips Sync Error]: {e}")


# ============================================================================
# PYDANTIC REQUEST & RESPONSE SCHEMAS
# ============================================================================

class CalendarCreateRequest(BaseModel):
    name: str
    description: Optional[str] = None
    color: Optional[str] = "#4F46E5"
    type: Optional[str] = "custom" # personal, academic, transport, hr, department, institute_events, custom
    visibility: Optional[str] = "shared" # private, shared, institution_wide, department_wide, role_wide, public
    default_view: Optional[str] = "week"

class CalendarUpdateRequest(BaseModel):
    name: Optional[str] = None
    description: Optional[str] = None
    color: Optional[str] = None
    visibility: Optional[str] = None
    default_view: Optional[str] = None
    is_archived: Optional[bool] = None

class CalendarMemberRequest(BaseModel):
    user_id: Optional[str] = None
    role_name: Optional[str] = None
    department: Optional[str] = None
    permission: str = "view_details" # view_only, view_details, create_events, edit_events, delete_events, share_calendar, manage_calendar

class RecurrenceRuleSchema(BaseModel):
    frequency: str # daily, weekly, monthly, yearly, custom
    interval: Optional[int] = 1
    days_of_week: Optional[List[str]] = [] # e.g. ["MO", "WE", "FR"]
    day_of_month: Optional[int] = None
    month_of_year: Optional[int] = None
    end_type: Optional[str] = "never" # never, after_count, until_date
    end_count: Optional[int] = None
    end_date: Optional[str] = None

class ParticipantAssignmentSchema(BaseModel):
    user_id: Optional[str] = None
    target_role: Optional[str] = None
    target_department: Optional[str] = None
    target_class: Optional[str] = None
    target_section: Optional[str] = None
    class_id: Optional[str] = None
    section_id: Optional[str] = None
    target_subject_id: Optional[str] = None
    target_subject: Optional[str] = None
    participant_type: Optional[str] = "individual" # individual, role, department, class_section, institution
    participation_role: Optional[str] = "required" # required, optional, fyi
    permission: Optional[str] = "can_view" # can_view, can_edit, can_invite, can_manage

class ResourceBookingSchema(BaseModel):
    resource_id: str
    start_time: Optional[str] = None
    end_time: Optional[str] = None

class ReminderSchema(BaseModel):
    minutes_before: int # 0, 5, 10, 15, 30, 60, 1440, etc.
    channel: Optional[str] = "in_app" # in_app, email, push, sms_whatsapp

class ScheduleCreateRequest(BaseModel):
    calendar_id: Optional[str] = None
    title: str
    description: Optional[str] = None
    schedule_type: str = "Event" # Meeting, Class, Exam, Task, Reminder, Training, Trip, Bus Route, etc.
    category: Optional[str] = "General"
    color: Optional[str] = "#4F46E5"
    priority: Optional[str] = "normal" # low, normal, high, urgent
    start_time: str # ISO 8601 string
    end_time: str # ISO 8601 string
    is_all_day: Optional[bool] = False
    timezone: Optional[str] = "Asia/Kolkata"
    location_name: Optional[str] = None
    location_address: Optional[str] = None
    building: Optional[str] = None
    room: Optional[str] = None
    landmark: Optional[str] = None
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    virtual_meeting_url: Optional[str] = None
    virtual_meeting_provider: Optional[str] = None # google_meet, zoom, teams, custom
    visibility: Optional[str] = "shared" # private, shared, institution_wide, department_wide, role_wide, public, busy_only
    is_recurring: Optional[bool] = False
    recurrence: Optional[RecurrenceRuleSchema] = None
    participants: Optional[List[ParticipantAssignmentSchema]] = []
    target_roles: Optional[List[str]] = []
    target_classes: Optional[List[str]] = []
    target_class_sections: Optional[List[Dict[str, Any]]] = []
    target_user_ids: Optional[List[str]] = []
    resources: Optional[List[ResourceBookingSchema]] = []
    reminders: Optional[List[ReminderSchema]] = []
    route_id: Optional[str] = None
    metadata: Optional[Dict[str, Any]] = {}
    force_override_conflicts: Optional[bool] = False

class ScheduleUpdateRequest(BaseModel):
    calendar_id: Optional[str] = None
    route_id: Optional[str] = None
    title: Optional[str] = None
    description: Optional[str] = None
    schedule_type: Optional[str] = None
    category: Optional[str] = None
    color: Optional[str] = None
    priority: Optional[str] = None
    status: Optional[str] = None
    approval_status: Optional[str] = None
    start_time: Optional[str] = None
    end_time: Optional[str] = None
    is_all_day: Optional[bool] = None
    timezone: Optional[str] = None
    location_name: Optional[str] = None
    location_address: Optional[str] = None
    building: Optional[str] = None
    room: Optional[str] = None
    landmark: Optional[str] = None
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    virtual_meeting_url: Optional[str] = None
    virtual_meeting_provider: Optional[str] = None
    visibility: Optional[str] = None
    is_recurring: Optional[bool] = None
    recurrence: Optional[RecurrenceRuleSchema] = None
    recurrence_scope: Optional[str] = "entire_series" # this_event, following_events, entire_series
    participants: Optional[List[ParticipantAssignmentSchema]] = None
    target_roles: Optional[List[str]] = None
    target_classes: Optional[List[str]] = None
    target_class_sections: Optional[List[Dict[str, Any]]] = None
    target_user_ids: Optional[List[str]] = None
    resources: Optional[List[ResourceBookingSchema]] = None
    reminders: Optional[List[ReminderSchema]] = None
    metadata: Optional[Dict[str, Any]] = None
    force_override_conflicts: Optional[bool] = False
    cancellation_reason: Optional[str] = None

class ScheduleCancelRequest(BaseModel):
    cancellation_reason: str
    recurrence_scope: Optional[str] = "entire_series"
    target_instance_date: Optional[str] = None

class ScheduleRSVPRequest(BaseModel):
    status: str # accepted, declined, tentative
    decline_reason: Optional[str] = None

class ScheduleCommentRequest(BaseModel):
    comment_text: str

class ResourceCreateRequest(BaseModel):
    name: str
    code: str
    type: str # classroom, lab, auditorium, bus, vehicle, meeting_room, projector, computer_lab, sports_ground
    capacity: Optional[int] = 1
    building: Optional[str] = None
    room_number: Optional[str] = None
    is_exclusive: Optional[bool] = True

class EventTypeCreateRequest(BaseModel):
    name: str
    code: str
    color: Optional[str] = "#4F46E5"
    icon: Optional[str] = "event"
    requires_approval: Optional[bool] = False


# ============================================================================
# AUTOMATED SEED DATA INITIALIZER
# ============================================================================

async def ensure_calendar_seed_data(institute_id: str, current_user_id: Optional[str] = None):
    """Seed comprehensive initial calendars, resources, and schedules if empty."""
    try:
        # 0. Ensure tables exist
        await exec_sql("""
            CREATE TABLE IF NOT EXISTS public.calendars (
              id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
              institute_id UUID NOT NULL,
              name TEXT NOT NULL,
              description TEXT,
              color TEXT DEFAULT '#4F46E5',
              type TEXT DEFAULT 'personal',
              is_system BOOLEAN DEFAULT FALSE,
              is_default BOOLEAN DEFAULT FALSE,
              is_archived BOOLEAN DEFAULT FALSE,
              owner_id UUID,
              visibility TEXT DEFAULT 'shared',
              default_view TEXT DEFAULT 'week',
              created_at TIMESTAMPTZ DEFAULT NOW(),
              updated_at TIMESTAMPTZ DEFAULT NOW(),
              deleted_at TIMESTAMPTZ
            );
            CREATE TABLE IF NOT EXISTS public.calendar_members (
              id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
              calendar_id UUID NOT NULL,
              user_id UUID,
              role_name TEXT,
              department TEXT,
              permission TEXT DEFAULT 'view_details',
              created_at TIMESTAMPTZ DEFAULT NOW()
            );
            CREATE TABLE IF NOT EXISTS public.schedule_event_types (
              id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
              institute_id UUID,
              name TEXT NOT NULL,
              code TEXT NOT NULL,
              color TEXT DEFAULT '#4F46E5',
              icon TEXT DEFAULT 'event',
              requires_approval BOOLEAN DEFAULT FALSE,
              is_system BOOLEAN DEFAULT TRUE,
              created_at TIMESTAMPTZ DEFAULT NOW()
            );
            CREATE TABLE IF NOT EXISTS public.schedules (
              id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
              institute_id UUID NOT NULL,
              calendar_id UUID NOT NULL,
              title TEXT NOT NULL,
              description TEXT,
              schedule_type TEXT NOT NULL,
              category TEXT DEFAULT 'General',
              color TEXT DEFAULT '#4F46E5',
              priority TEXT DEFAULT 'normal',
              status TEXT DEFAULT 'scheduled',
              approval_status TEXT DEFAULT 'not_required',
              approved_by UUID,
              approved_at TIMESTAMPTZ,
              start_time TIMESTAMPTZ NOT NULL,
              end_time TIMESTAMPTZ NOT NULL,
              is_all_day BOOLEAN DEFAULT FALSE,
              timezone TEXT DEFAULT 'Asia/Kolkata',
              location_name TEXT,
              location_address TEXT,
              building TEXT,
              room TEXT,
              landmark TEXT,
              latitude DOUBLE PRECISION,
              longitude DOUBLE PRECISION,
              virtual_meeting_url TEXT,
              virtual_meeting_provider TEXT,
              organizer_id UUID,
              created_by UUID,
              visibility TEXT DEFAULT 'shared',
              is_recurring BOOLEAN DEFAULT FALSE,
              parent_schedule_id UUID,
              original_start_time TIMESTAMPTZ,
              metadata JSONB DEFAULT '{}'::jsonb,
              created_at TIMESTAMPTZ DEFAULT NOW(),
              updated_at TIMESTAMPTZ DEFAULT NOW(),
              deleted_at TIMESTAMPTZ
            );
            CREATE TABLE IF NOT EXISTS public.schedule_recurrence (
              id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
              schedule_id UUID NOT NULL,
              frequency TEXT NOT NULL,
              interval INT DEFAULT 1,
              days_of_week JSONB DEFAULT '[]'::jsonb,
              day_of_month INT,
              month_of_year INT,
              end_type TEXT DEFAULT 'never',
              end_count INT,
              end_date DATE,
              exceptions JSONB DEFAULT '[]'::jsonb,
              created_at TIMESTAMPTZ DEFAULT NOW(),
              updated_at TIMESTAMPTZ DEFAULT NOW()
            );
            CREATE TABLE IF NOT EXISTS public.schedule_participants (
              id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
              schedule_id UUID NOT NULL,
              user_id UUID,
              target_role TEXT,
              target_department TEXT,
              target_class TEXT,
              target_section TEXT,
              participant_type TEXT DEFAULT 'individual',
              participation_role TEXT DEFAULT 'required',
              permission TEXT DEFAULT 'can_view',
              rsvp_status TEXT DEFAULT 'pending',
              decline_reason TEXT,
              rsvp_at TIMESTAMPTZ,
              created_at TIMESTAMPTZ DEFAULT NOW(),
              updated_at TIMESTAMPTZ DEFAULT NOW()
            );
            CREATE TABLE IF NOT EXISTS public.calendar_resources (
              id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
              institute_id UUID NOT NULL,
              name TEXT NOT NULL,
              code TEXT NOT NULL,
              type TEXT NOT NULL,
              capacity INT DEFAULT 1,
              building TEXT,
              room_number TEXT,
              is_exclusive BOOLEAN DEFAULT TRUE,
              is_active BOOLEAN DEFAULT TRUE,
              created_at TIMESTAMPTZ DEFAULT NOW()
            );
            CREATE TABLE IF NOT EXISTS public.resource_bookings (
              id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
              schedule_id UUID NOT NULL,
              resource_id UUID NOT NULL,
              start_time TIMESTAMPTZ NOT NULL,
              end_time TIMESTAMPTZ NOT NULL,
              status TEXT DEFAULT 'confirmed',
              created_at TIMESTAMPTZ DEFAULT NOW()
            );
            CREATE TABLE IF NOT EXISTS public.schedule_reminders (
              id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
              schedule_id UUID NOT NULL,
              user_id UUID,
              minutes_before INT NOT NULL,
              channel TEXT DEFAULT 'in_app',
              is_sent BOOLEAN DEFAULT FALSE,
              sent_at TIMESTAMPTZ,
              created_at TIMESTAMPTZ DEFAULT NOW()
            );
            CREATE TABLE IF NOT EXISTS public.schedule_attachments (
              id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
              schedule_id UUID NOT NULL,
              file_name TEXT NOT NULL,
              file_url TEXT NOT NULL,
              file_type TEXT,
              file_size INT DEFAULT 0,
              uploaded_by UUID,
              created_at TIMESTAMPTZ DEFAULT NOW()
            );
            CREATE TABLE IF NOT EXISTS public.schedule_comments (
              id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
              schedule_id UUID NOT NULL,
              user_id UUID NOT NULL,
              comment_text TEXT NOT NULL,
              created_at TIMESTAMPTZ DEFAULT NOW(),
              updated_at TIMESTAMPTZ DEFAULT NOW()
            );
            CREATE TABLE IF NOT EXISTS public.schedule_revisions (
              id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
              schedule_id UUID NOT NULL,
              version INT NOT NULL,
              changed_by UUID,
              change_summary TEXT NOT NULL,
              diff_data JSONB NOT NULL DEFAULT '{}'::jsonb,
              created_at TIMESTAMPTZ DEFAULT NOW()
            );
        """, fetch=False)

        # Check if calendars exist for this institute
        existing_cal = await exec_sql(
            "SELECT id FROM public.calendars WHERE institute_id = %s LIMIT 1",
            (institute_id,)
        )
        if existing_cal:
            return

        # 1. Create Default Core System Calendars
        cal_defs = [
            ("My Calendar", "Personal calendar & assignments", "#4F46E5", "personal", True),
            ("Academic Calendar", "Classes, examinations, and curricula", "#10B981", "academic", True),
            ("Transport & Fleet", "Bus routes, vehicle trips, and pickups", "#3B82F6", "transport", True),
            ("HR & Staff", "Employee training, staff meetings, and leave", "#F59E0B", "hr", True),
            ("Institute Events", "Community, sports, and annual institute events", "#EC4899", "institute_events", True),
            ("Public Holidays", "Official institutional and public holidays", "#EF4444", "institute_events", True),
        ]
        cal_ids = {}
        for name, desc, color, c_type, is_def in cal_defs:
            c_id = str(uuid.uuid4())
            await exec_sql(
                """
                INSERT INTO public.calendars (
                    id, institute_id, name, description, color, type, is_system, is_default, owner_id, visibility, created_at
                ) VALUES (%s, %s, %s, %s, %s, %s, TRUE, %s, %s, 'institution_wide', NOW())
                ON CONFLICT DO NOTHING
                """,
                (c_id, institute_id, name, desc, color, c_type, is_def, current_user_id),
                fetch=False
            )
            cal_ids[name] = c_id

        # 2. Seed Bookable Resources
        resources = [
            ("Conference Room A", "CONF-A", "meeting_room", 20, "Admin Block", "101"),
            ("Meeting Room 1", "MR-1", "meeting_room", 10, "Academic Block", "201"),
            ("Meeting Room 2", "MR-2", "meeting_room", 12, "Design Wing", "202"),
            ("Meeting Room 3", "MR-3", "meeting_room", 8, "Marketing Wing", "203"),
            ("HR Cabin", "HR-CAB", "meeting_room", 6, "HR Wing", "301"),
            ("Room 204 (Math Lab)", "RM-204", "classroom", 45, "Science Block", "204"),
            ("Institute Auditorium", "AUD-01", "auditorium", 500, "Main Campus", "Ground"),
            ("Bus UP16 ET 1234", "BUS-101", "bus", 42, "Fleet Depot", "Bay 1"),
            ("Bus UP16 ET 5678", "BUS-102", "bus", 42, "Fleet Depot", "Bay 2"),
        ]
        res_map = {}
        for r_name, r_code, r_type, cap, bldg, rm in resources:
            r_id = str(uuid.uuid4())
            await exec_sql(
                """
                INSERT INTO public.calendar_resources (
                    id, institute_id, name, code, type, capacity, building, room_number, is_exclusive, is_active, created_at
                ) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, TRUE, TRUE, NOW())
                ON CONFLICT DO NOTHING
                """,
                (r_id, institute_id, r_name, r_code, r_type, cap, bldg, rm),
                fetch=False
            )
            res_map[r_name] = r_id

    except Exception as e:
        logger.error(f"[Calendar Seed Initialization Error]: {e}")


# ============================================================================
# SCHEDULE CATEGORIES & TYPES APIS
# ============================================================================

@router.get("/calendar/categories")
async def list_schedule_categories(type: Optional[str] = "schedule", user=Depends(get_current_user)):
    """
    Retrieve dynamic categories/types from public.categories database table.
    Both Schedule Type dropdown and Schedule Category filter dropdown fetch from this single generic table.
    """
    institute_id = user.get("institute_id")

    sql = """
        SELECT * FROM public.categories 
        WHERE (institute_id = %s OR institute_id IS NULL) 
          AND (%s IS NULL OR type = %s)
        ORDER BY sort_order ASC, name ASC
    """
    rows = await exec_sql(sql, (institute_id, type, type))
    return {"success": True, "data": _serialize_datetime(rows)}



# ============================================================================
# 1. CALENDAR MANAGEMENT APIS
# ============================================================================


@router.get("/calendars")
async def list_calendars(user=Depends(get_current_user)):
    """List all available and shared calendars for the current tenant and user."""
    institute_id = user.get("institute_id")
    user_id = user.get("id")
    role = user.get("role", "").lower()

    if not institute_id:
        raise HTTPException(status_code=400, detail="Tenant institute_id is required")

    await ensure_calendar_seed_data(institute_id, user_id)

    # Fetch calendars owned by user or shared institution-wide
    sql = """
        SELECT c.*,
               COALESCE(cm.permission, CASE WHEN c.owner_id = %s OR %s = 'super_admin' THEN 'manage_calendar' ELSE 'view_details' END) AS user_permission,
               (SELECT COUNT(DISTINCT COALESCE(s.recurring_parent_id, s.id)) FROM public.schedules s WHERE s.calendar_id = c.id AND s.deleted_at IS NULL AND s.status NOT IN ('cancelled', 'declined')) AS event_count
        FROM public.calendars c
        LEFT JOIN public.calendar_members cm ON cm.calendar_id = c.id AND cm.user_id = %s
        WHERE c.institute_id = %s
          AND c.deleted_at IS NULL
          AND (
              c.is_system = TRUE 
              OR c.owner_id = %s 
              OR c.visibility IN ('institution_wide', 'public', 'shared')
              OR cm.user_id IS NOT NULL
              OR %s IN ('super_admin', 'director', 'principal')
          )
        ORDER BY c.is_default DESC, c.is_system DESC, c.name ASC
    """
    rows = await exec_sql(sql, (user_id, role, user_id, institute_id, user_id, role))
    return {"success": True, "data": _serialize_datetime(rows)}


@router.post("/calendars")
async def create_calendar(req: CalendarCreateRequest, user=Depends(get_current_user)):
    """Create a new custom or departmental calendar."""
    institute_id = user.get("institute_id")
    user_id = user.get("id")
    role = user.get("role", "").lower()

    if not institute_id:
        raise HTTPException(status_code=400, detail="Tenant institute_id is required")

    clean_name = (req.name or "").strip()
    if not clean_name:
        raise HTTPException(status_code=400, detail="Calendar name is required")
    dup = await exec_sql(
        "SELECT id FROM public.calendars WHERE institute_id = %s AND deleted_at IS NULL AND LOWER(TRIM(name)) = LOWER(TRIM(%s)) LIMIT 1;",
        (institute_id, clean_name),
    )
    if dup:
        raise HTTPException(status_code=409, detail=f"Calendar '{clean_name}' already exists in your organization")

    cal_id = str(uuid.uuid4())
    sql = """
        INSERT INTO public.calendars (
            id, institute_id, name, description, color, type, is_system, is_default, owner_id, visibility, default_view, created_at
        ) VALUES (
            %s, %s, %s, %s, %s, %s, FALSE, FALSE, %s, %s, %s, NOW()
        ) RETURNING *
    """
    rows = await exec_sql(
        sql,
        (cal_id, institute_id, clean_name, req.description, req.color or "#4F46E5", req.type or "custom", user_id, req.visibility or "shared", req.default_view or "week")
    )
    if not rows:
        raise HTTPException(status_code=500, detail="Failed to create calendar")

    # Add creator as owner in calendar_members
    await exec_sql(
        """
        INSERT INTO public.calendar_members (id, calendar_id, user_id, role_name, permission, created_at)
        VALUES (gen_random_uuid(), %s, %s, %s, 'manage_calendar', NOW())
        """,
        (cal_id, user_id, role),
        fetch=False
    )

    return {"success": True, "data": _serialize_datetime(rows[0]), "message": f"Calendar '{req.name}' created successfully."}


@router.get("/calendars/{calendar_id}")
async def get_calendar_details(calendar_id: str, user=Depends(get_current_user)):
    """Retrieve details, members, and event statistics for a specific calendar."""
    institute_id = user.get("institute_id")
    user_id = user.get("id")

    rows = await exec_sql(
        "SELECT * FROM public.calendars WHERE id = %s AND institute_id = %s AND deleted_at IS NULL",
        (calendar_id, institute_id)
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Calendar not found or access denied")

    members = await exec_sql(
        """
        SELECT cm.*, p.full_name, p.role, p.email, p.avatar_url
        FROM public.calendar_members cm
        JOIN public.profiles p ON p.id = cm.user_id
        WHERE cm.calendar_id = %s
        """,
        (calendar_id,)
    )

    data = rows[0]
    data["members"] = members
    return {"success": True, "data": _serialize_datetime(data)}


@router.patch("/calendars/{calendar_id}")
async def update_calendar(calendar_id: str, req: CalendarUpdateRequest, user=Depends(get_current_user)):
    """Update calendar metadata, color, visibility, or archive status."""
    institute_id = user.get("institute_id")
    user_id = user.get("id")
    role = user.get("role", "").lower()

    # Verify ownership or management permission
    cal = await exec_sql(
        "SELECT * FROM public.calendars WHERE id = %s AND institute_id = %s AND deleted_at IS NULL",
        (calendar_id, institute_id)
    )
    if not cal:
        raise HTTPException(status_code=404, detail="Calendar not found")

    if cal[0]["owner_id"] != user_id and role not in ("super_admin", "director", "principal"):
        # Check explicit member permission
        perm = await exec_sql(
            "SELECT permission FROM public.calendar_members WHERE calendar_id = %s AND user_id = %s",
            (calendar_id, user_id)
        )
        if not perm or perm[0]["permission"] != "manage_calendar":
            raise HTTPException(status_code=403, detail="Forbidden: You do not have permission to manage this calendar")

    updates = []
    params = []
    if req.name is not None:
        clean_name = req.name.strip()
        if not clean_name:
            raise HTTPException(status_code=400, detail="Calendar name cannot be empty")
        dup = await exec_sql(
            "SELECT id FROM public.calendars WHERE institute_id = %s AND id <> %s::uuid AND deleted_at IS NULL AND LOWER(TRIM(name)) = LOWER(TRIM(%s)) LIMIT 1;",
            (institute_id, calendar_id, clean_name),
        )
        if dup:
            raise HTTPException(status_code=409, detail=f"Calendar '{clean_name}' already exists in your organization")
        updates.append("name = %s")
        params.append(clean_name)
    if req.description is not None:
        updates.append("description = %s")
        params.append(req.description)
    if req.color is not None:
        updates.append("color = %s")
        params.append(req.color)
    if req.visibility is not None:
        updates.append("visibility = %s")
        params.append(req.visibility)
    if req.default_view is not None:
        updates.append("default_view = %s")
        params.append(req.default_view)
    if req.is_archived is not None:
        updates.append("is_archived = %s")
        params.append(req.is_archived)

    if not updates:
        return {"success": True, "data": _serialize_datetime(cal[0])}

    updates.append("updated_at = NOW()")
    params.extend([calendar_id, institute_id])

    sql = f"UPDATE public.calendars SET {', '.join(updates)} WHERE id = %s AND institute_id = %s RETURNING *"
    rows = await exec_sql(sql, tuple(params))
    return {"success": True, "data": _serialize_datetime(rows[0])}


@router.delete("/calendars/{calendar_id}")
async def delete_calendar(calendar_id: str, user=Depends(get_current_user)):
    """Soft delete a custom calendar if no active schedules are assigned to it."""
    institute_id = user.get("institute_id")
    user_id = user.get("id")
    role = str(user.get("role", "")).lower()

    if not institute_id:
        raise HTTPException(status_code=400, detail="Tenant institute_id is required")

    rows = await exec_sql(
        "SELECT public.fn_delete_calendar(%s::uuid, %s::uuid, %s::uuid, %s) as res",
        (calendar_id, institute_id, user_id, role)
    )
    if rows and rows[0].get("res"):
        res = rows[0]["res"]
        if res.get("success") is False:
            err_msg = res.get("error", "Failed to delete calendar")
            err_code = res.get("code", "")
            status_code = 403 if err_code == "PERMISSION_DENIED" else (404 if err_code == "CALENDAR_NOT_FOUND" else 400)
            raise HTTPException(status_code=status_code, detail=str(err_msg))

        return res

    raise HTTPException(status_code=500, detail="Failed to delete calendar")


@router.get("/calendar/assignable-roles")
@router.get("/assignable-roles")
async def get_assignable_roles(user=Depends(get_current_user)):
    """
    Fetch only ACTIVE system roles directly from public.app_roles table with exact display names and codes.
    Excludes inactive roles (e.g. STUDENT_SELF).
    """
    institute_id = user.get("institute_id")
    try:
        rows = await exec_sql(
            "SELECT public.fn_get_schedule_assignable_roles(%s::uuid) as res;",
            (institute_id,)
        )
        if rows and rows[0].get("res") and rows[0]["res"].get("success"):
            return rows[0]["res"]

        # Direct SQL Fallback
        sql = """
            SELECT id, name, code,
                   COALESCE(NULLIF(display_name, ''), initcap(replace(name, '_', ' '))) AS display_name,
                   description, role_type, status
            FROM public.app_roles
            WHERE (institute_id = %s OR institute_id IS NULL)
              AND (UPPER(COALESCE(status, 'ACTIVE')) = 'ACTIVE')
            ORDER BY display_order ASC, name ASC;
        """
        db_roles = await exec_sql(sql, (institute_id,))
        return {"success": True, "data": _serialize_datetime(db_roles)}
    except Exception as e:
        logger.error(f"[Assignable Roles Error]: {e}")
        raise HTTPException(status_code=500, detail=f"Failed to fetch assignable roles: {str(e)}")


@router.get("/calendar/assignable-classes")
@router.get("/assignable-classes")
@router.get("/calendar/assignable-class-sections")
@router.get("/assignable-class-sections")
async def get_assignable_classes(user=Depends(get_current_user)):
    """
    Fetch active Class-Section combinations directly from Sections Tab of Class Management
    along with their assigned subjects and teachers.
    """
    institute_id = user.get("institute_id")
    try:
        rows = await exec_sql(
            "SELECT public.fn_get_schedule_assignable_class_sections(%s::uuid) as res;",
            (institute_id,)
        )
        if rows and rows[0].get("res") and rows[0]["res"].get("success"):
            return rows[0]["res"]

        # Direct SQL Fallback joining academic_sections, academic_classes, and class_subject_assignments
        sql = """
            SELECT 
                c.id AS class_id,
                c.name AS class_name,
                c.code AS class_code,
                s.id AS section_id,
                s.name AS section_name,
                s.code AS section_code,
                (c.name || ' - ' || s.name) AS display_name,
                s.room_number,
                s.capacity,
                (
                    SELECT p.full_name
                    FROM public.class_teacher_assignments cta
                    JOIN public.profiles p ON p.id = cta.teacher_id
                    WHERE cta.section_id = s.id
                    LIMIT 1
                ) AS class_teacher_name,
                (
                    SELECT COUNT(DISTINCT sca.student_id)
                    FROM public.student_class_assignments sca
                    WHERE sca.section_id = s.id
                      AND (sca.status = 'ACTIVE' OR sca.status IS NULL)
                ) AS student_count,
                COALESCE((
                    SELECT jsonb_agg(
                        jsonb_build_object(
                            'id', sub.id,
                            'name', sub.name,
                            'code', sub.code,
                            'color', sub.color,
                            'teacher_id', sst.teacher_id,
                            'teacher_name', tp.full_name
                        ) ORDER BY sub.name ASC
                    )
                    FROM public.class_subject_assignments csa
                    JOIN public.academic_subjects sub ON sub.id = csa.subject_id
                    LEFT JOIN public.section_subject_teachers sst ON sst.section_id = s.id AND sst.subject_id = sub.id
                    LEFT JOIN public.profiles tp ON tp.id = sst.teacher_id
                    WHERE (csa.section_id = s.id OR (csa.class_id = c.id AND csa.section_id IS NULL))
                      AND sub.deleted_at IS NULL
                      AND (UPPER(COALESCE(sub.status, 'ACTIVE')) = 'ACTIVE')
                      AND (UPPER(COALESCE(csa.status, 'ACTIVE')) = 'ACTIVE')
                ), '[]'::jsonb) AS subjects
            FROM public.academic_sections s
            JOIN public.academic_classes c ON c.id = s.class_id
            WHERE (s.institute_id = %s OR s.institute_id IS NULL)
              AND s.deleted_at IS NULL
              AND c.deleted_at IS NULL
              AND (UPPER(COALESCE(s.status, 'ACTIVE')) = 'ACTIVE')
              AND (UPPER(COALESCE(c.status, 'ACTIVE')) = 'ACTIVE')
            ORDER BY c.display_order ASC, c.name ASC, s.name ASC;
        """
        class_sections = await exec_sql(sql, (institute_id,))
        return {"success": True, "data": _serialize_datetime(class_sections)}
    except Exception as e:
        logger.error(f"[Assignable Classes Error]: {e}")
        raise HTTPException(status_code=500, detail=f"Failed to fetch assignable classes: {str(e)}")


@router.get("/calendar/transport-routes")
async def get_calendar_transport_routes(user=Depends(get_current_user)):
    """Fetch active transport routes for assigning to calendar schedules."""
    institute_id = user.get("institute_id")
    if not institute_id:
        raise HTTPException(status_code=400, detail="Tenant institute_id is required")

    try:
        sql = """
            SELECT tr.id, tr.route_code, tr.route_name, tr.area_zone, tr.distance_km,
                   tr.start_time, tr.end_time, tr.vehicle_id, tr.driver_id, tr.status,
                   v.bus_number, v.registration_no,
                   COALESCE(v.seating_capacity, v.total_capacity, 40) AS capacity,
                   COALESCE(dp.full_name, d.driver_code, v.driver_name) AS driver_name,
                   COALESCE(dp.phone, v.driver_phone) AS driver_phone,
                   d.driver_code, d.profile_id AS driver_profile_id,
                   (SELECT COUNT(*) FROM public.transport_route_stops WHERE route_id = tr.id) AS stops_count
            FROM public.transport_routes tr
            LEFT JOIN public.vehicles v ON v.id = tr.vehicle_id
            LEFT JOIN public.drivers d ON d.id = tr.driver_id
            LEFT JOIN public.profiles dp ON dp.id = d.profile_id
            WHERE tr.institute_id = %s AND tr.status != 'Inactive'
            ORDER BY tr.route_name ASC
        """
        rows = await exec_sql(sql, (institute_id,))
        return {"success": True, "count": len(rows), "data": _serialize_datetime(rows)}
    except Exception as e:
        logger.error(f"[Calendar Transport Routes Error]: {e}")
        raise HTTPException(status_code=500, detail=f"Failed to fetch transport routes: {str(e)}")


# ============================================================================
# 2. UNIVERSAL SCHEDULE CRUD & FILTERING APIS
# ============================================================================

@router.get("/schedules")
async def get_schedules(
    start_date: Optional[str] = Query(None, description="Start date/time (ISO 8601)"),
    end_date: Optional[str] = Query(None, description="End date/time (ISO 8601)"),
    calendar_id: Optional[str] = Query(None, description="Filter by calendar ID"),
    schedule_type: Optional[str] = Query(None, description="Filter by schedule type"),
    category: Optional[str] = Query(None, description="Filter by category"),
    status: Optional[str] = Query(None, description="Filter by status"),
    assigned_to_me: Optional[bool] = Query(False, description="Only schedules assigned/invited to current user"),
    created_by_me: Optional[bool] = Query(False, description="Only schedules created by current user"),
    search: Optional[str] = Query(None, description="Search keyword"),
    limit: int = Query(250, ge=1, le=1000),
    user=Depends(get_current_user)
):
    """
    Unified, high-speed schedule querying engine supporting:
    - Date range queries (Day, Week, Month, Agenda, Timeline)
    - Multi-tenant tenant isolation
    - User assignments & invitations
    - Recurrence expansion
    - Full-text search
    """
    institute_id = user.get("institute_id")
    user_id = user.get("id")
    role = user.get("role", "").lower()

    # Normalize parameters
    start_date = str(start_date) if start_date and isinstance(start_date, str) else None
    end_date = str(end_date) if end_date and isinstance(end_date, str) else None
    calendar_id = str(calendar_id) if calendar_id and isinstance(calendar_id, str) and calendar_id not in ("All", "all", "null", "") else None
    schedule_type = str(schedule_type) if schedule_type and isinstance(schedule_type, str) and schedule_type != "All" else None
    category = str(category) if category and isinstance(category, str) and category != "All" else None
    status = str(status) if status and isinstance(status, str) and status != "All" else None
    search = str(search) if search and isinstance(search, str) and search.strip() else None
    assigned_to_me = bool(assigned_to_me) if isinstance(assigned_to_me, bool) else False
    created_by_me = bool(created_by_me) if isinstance(created_by_me, bool) else False
    limit = int(limit) if isinstance(limit, int) else 250

    if not institute_id:
        raise HTTPException(status_code=400, detail="Tenant institute_id is required")

    await ensure_calendar_seed_data(institute_id, user_id)

    def _normalize_range_bound(bound_str: Optional[str], tz_name: str = "Asia/Kolkata") -> Optional[str]:
        if not bound_str or not isinstance(bound_str, str) or not bound_str.strip():
            return None
        clean_str = bound_str.strip()
        if "Z" in clean_str or "+" in clean_str[10:] or "-" in clean_str[10:]:
            try:
                dt = datetime.fromisoformat(clean_str.replace("Z", "+00:00"))
                return dt.astimezone(ZoneInfo("UTC")).isoformat()
            except Exception:
                return clean_str
        else:
            try:
                local_tz = ZoneInfo(tz_name)
                naive_dt = datetime.fromisoformat(clean_str)
                aware_dt = naive_dt.replace(tzinfo=local_tz)
                return aware_dt.astimezone(ZoneInfo("UTC")).isoformat()
            except Exception:
                return clean_str

    norm_start_date = _normalize_range_bound(start_date)
    norm_end_date = _normalize_range_bound(end_date)

    # Base query: fetches non-recurring standalone and override schedule records
    conditions = [
        "s.institute_id = %s",
        "s.deleted_at IS NULL",
        "(s.is_recurring = FALSE OR s.is_recurring IS NULL)",
        "(s.calendar_id IS NULL OR s.calendar_id IN (SELECT id FROM public.calendars WHERE deleted_at IS NULL))"
    ]
    params: List[Any] = [institute_id]

    # Date range filters
    if norm_start_date:
        conditions.append("s.end_time >= %s")
        params.append(norm_start_date)
    if norm_end_date:
        conditions.append("s.start_time <= %s")
        params.append(norm_end_date)

    # Specific calendar filter
    if calendar_id:
        conditions.append("s.calendar_id = %s")
        params.append(calendar_id)

    # Type & Category filters
    if schedule_type and schedule_type != "All":
        conditions.append("s.schedule_type ILIKE %s")
        params.append(f"%{schedule_type}%")
    if category and category != "All":
        conditions.append("s.category ILIKE %s")
        params.append(f"%{category}%")
    if status and status != "All":
        conditions.append("s.status = %s")
        params.append(status)

    # User personalized filters (multi-ID alias + email + target_user_ids aware)
    if assigned_to_me:
        user_email = str(user.get("email") or "").strip().lower()
        conditions.append("""
            (
                s.organizer_id = ANY(public.fn_resolve_work_user_aliases(%s::uuid))
                OR s.created_by = ANY(public.fn_resolve_work_user_aliases(%s::uuid))
                OR EXISTS (
                    SELECT 1 FROM jsonb_array_elements_text(COALESCE(s.target_user_ids, '[]'::jsonb)) t_uid
                    WHERE public.fn_safe_uuid(t_uid) = ANY(public.fn_resolve_work_user_aliases(%s::uuid))
                )
                OR s.id IN (
                    SELECT sp.schedule_id 
                    FROM public.schedule_participants sp
                    LEFT JOIN public.profiles prof ON prof.id = %s
                    WHERE sp.user_id = ANY(public.fn_resolve_work_user_aliases(%s::uuid))
                       OR (%s <> '' AND LOWER(COALESCE(sp.email, '')) = %s)
                       OR (sp.user_id IS NULL AND sp.target_role IS NOT NULL AND sp.target_role ILIKE %s)
                       OR (sp.user_id IS NULL AND sp.target_class IS NOT NULL AND prof.class IS NOT NULL AND (
                           sp.target_class ILIKE prof.class
                           OR prof.class ILIKE sp.target_class
                           OR REPLACE(REPLACE(REPLACE(REPLACE(LOWER(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                              = REPLACE(REPLACE(REPLACE(REPLACE(LOWER(prof.class), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                           OR REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(LOWER(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', ''), 'x', '10'), 'ix', '9')
                              = REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(LOWER(prof.class), 'class', ''), 'grade', ''), ' ', ''), '-', ''), 'x', '10'), 'ix', '9')
                       ))
                )
            )
        """)
        params.extend([user_id, user_id, user_id, user_id, user_id, user_email, user_email, f"%{role}%"])

    if created_by_me:
        conditions.append("s.created_by = ANY(public.fn_resolve_work_user_aliases(%s::uuid))")
        params.append(user_id)

    # Search keyword
    if search and isinstance(search, str) and search.strip():
        kw = f"%{search.strip()}%"
        conditions.append("""
            (s.title ILIKE %s OR s.description ILIKE %s OR s.location_name ILIKE %s OR s.room ILIKE %s OR s.category ILIKE %s)
        """)
        params.extend([kw, kw, kw, kw, kw])

    is_admin = (role or "").lower() in ("super_admin", "admin", "principal", "director")
    if not is_admin:
        user_email = str(user.get("email") or "").strip().lower()
        conditions.append("""
            (
                s.visibility = 'institution_wide'
                OR s.created_by = ANY(public.fn_resolve_work_user_aliases(%s::uuid))
                OR s.organizer_id = ANY(public.fn_resolve_work_user_aliases(%s::uuid))
                OR EXISTS (
                    SELECT 1 FROM jsonb_array_elements_text(COALESCE(s.target_user_ids, '[]'::jsonb)) t_uid
                    WHERE public.fn_safe_uuid(t_uid) = ANY(public.fn_resolve_work_user_aliases(%s::uuid))
                )
                OR s.id IN (
                    SELECT sp.schedule_id 
                    FROM public.schedule_participants sp
                    LEFT JOIN public.profiles prof ON prof.id = %s
                    WHERE sp.user_id = ANY(public.fn_resolve_work_user_aliases(%s::uuid))
                       OR (%s <> '' AND LOWER(COALESCE(sp.email, '')) = %s)
                       OR (sp.user_id IS NULL AND sp.target_role IS NOT NULL AND sp.target_role ILIKE %s)
                       OR (sp.user_id IS NULL AND sp.target_class IS NOT NULL AND prof.class IS NOT NULL AND (
                           sp.target_class ILIKE prof.class
                           OR prof.class ILIKE sp.target_class
                           OR REPLACE(REPLACE(REPLACE(REPLACE(LOWER(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                              = REPLACE(REPLACE(REPLACE(REPLACE(LOWER(prof.class), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                           OR REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(LOWER(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', ''), 'x', '10'), 'ix', '9')
                              = REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(LOWER(prof.class), 'class', ''), 'grade', ''), ' ', ''), '-', ''), 'x', '10'), 'ix', '9')
                       ))
                )
                OR (
                    s.target_classes IS NOT NULL 
                    AND jsonb_typeof(s.target_classes) = 'array' 
                    AND EXISTS (
                        SELECT 1 
                        FROM public.profiles prof2, jsonb_array_elements_text(s.target_classes) tc
                        WHERE prof2.id = %s AND prof2.class IS NOT NULL AND (
                            tc ILIKE prof2.class
                            OR prof2.class ILIKE tc
                            OR REPLACE(REPLACE(REPLACE(REPLACE(LOWER(tc), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                               = REPLACE(REPLACE(REPLACE(REPLACE(LOWER(prof2.class), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                        )
                    )
                )
            )
        """)
        params.extend([user_id, user_id, user_id, user_id, user_id, user_email, user_email, f"%{role}%", user_id])

    where_clause = " AND ".join(conditions)
    sql = f"""
        SELECT s.*,
               c.name AS calendar_name,
               c.color AS calendar_color,
               c.type AS calendar_type,
               p.full_name AS organizer_name,
               p.avatar_url AS organizer_avatar,
               tr.route_name, tr.route_code, tr.start_time AS route_start_time, tr.end_time AS route_end_time,
               v.bus_number, v.registration_no,
               COALESCE(dp.full_name, d.driver_code, v.driver_name) AS driver_name,
               (
                    SELECT vt.id FROM public.vehicle_trips vt
                    WHERE vt.schedule_id = s.id
                       OR (
                           (vt.schedule_id = s.recurring_parent_id OR vt.route_id = s.route_id)
                           AND (
                               vt.schedule_instance_date = COALESCE(s.original_instance_date, (s.start_time AT TIME ZONE COALESCE(NULLIF(s.timezone, ''), 'Asia/Kolkata'))::date)
                               OR vt.start_date = COALESCE(s.original_instance_date, (s.start_time AT TIME ZONE COALESCE(NULLIF(s.timezone, ''), 'Asia/Kolkata'))::date)::text
                           )
                       )
                    ORDER BY CASE WHEN vt.schedule_id = s.id THEN 1 ELSE 2 END, vt.created_at DESC LIMIT 1
               ) AS trip_id,
               (
                    SELECT vt.status FROM public.vehicle_trips vt
                    WHERE vt.schedule_id = s.id
                       OR (
                           (vt.schedule_id = s.recurring_parent_id OR vt.route_id = s.route_id)
                           AND (
                               vt.schedule_instance_date = COALESCE(s.original_instance_date, (s.start_time AT TIME ZONE COALESCE(NULLIF(s.timezone, ''), 'Asia/Kolkata'))::date)
                               OR vt.start_date = COALESCE(s.original_instance_date, (s.start_time AT TIME ZONE COALESCE(NULLIF(s.timezone, ''), 'Asia/Kolkata'))::date)::text
                           )
                       )
                    ORDER BY CASE WHEN vt.schedule_id = s.id THEN 1 ELSE 2 END, vt.created_at DESC LIMIT 1
               ) AS live_trip_status,
               (
                   SELECT json_agg(json_build_object(
                       'id', sp.id,
                       'user_id', sp.user_id,
                       'target_role', sp.target_role,
                       'target_class', sp.target_class,
                       'participant_type', sp.participant_type,
                       'participation_role', sp.participation_role,
                       'permission', sp.permission,
                       'rsvp_status', sp.rsvp_status,
                       'decline_reason', sp.decline_reason,
                       'rsvp_at', sp.rsvp_at,
                       'full_name', COALESCE(prof.full_name, CASE WHEN sp.target_role IS NOT NULL AND sp.target_role != '' AND sp.target_role != 'group' THEN 'All ' || UPPER(SUBSTRING(sp.target_role FROM 1 FOR 1)) || SUBSTRING(sp.target_role FROM 2) || 's' ELSE sp.target_class END),
                       'role', COALESCE(prof.role, sp.target_role),
                       'email', prof.email,
                       'avatar_url', prof.avatar_url
                   ))
                   FROM public.schedule_participants sp
                   LEFT JOIN public.profiles prof ON prof.id = sp.user_id
                   WHERE sp.schedule_id = s.id
               ) AS participants,
               (
                    SELECT json_agg(json_build_object(
                        'id', rb.id,
                        'resource_id', rb.resource_id,
                        'resource_name', cr.name,
                        'resource_type', cr.type,
                        'room_number', cr.room_number,
                        'status', rb.status
                    ))
                    FROM public.resource_bookings rb
                    LEFT JOIN public.calendar_resources cr ON cr.id = rb.resource_id
                    WHERE rb.schedule_id = s.id
                ) AS booked_resources,
                (
                    SELECT json_agg(json_build_object(
                        'id', sc.id,
                        'user_id', sc.user_id,
                        'comment_text', sc.comment_text,
                        'full_name', p2.full_name,
                        'avatar_url', p2.avatar_url,
                        'created_at', sc.created_at
                    ))
                    FROM public.schedule_comments sc
                    LEFT JOIN public.profiles p2 ON p2.id = sc.user_id
                    WHERE sc.schedule_id = s.id
                ) AS comments,
                (
                    SELECT json_agg(json_build_object(
                        'id', rem.id,
                        'minutes_before', rem.minutes_before,
                        'channel', rem.channel
                    ))
                    FROM public.schedule_reminders rem
                    WHERE rem.schedule_id = s.id
                ) AS reminders,
                (
                    SELECT json_build_object(
                        'id', sr.id,
                        'frequency', sr.frequency,
                        'interval', sr.interval,
                        'days_of_week', sr.days_of_week,
                        'day_of_month', sr.day_of_month,
                        'month_of_year', sr.month_of_year,
                        'end_type', sr.end_type,
                        'end_count', sr.end_count,
                        'end_date', sr.end_date
                    )
                    FROM public.schedule_recurrence sr
                    WHERE sr.schedule_id = s.id
                    LIMIT 1
                ) AS recurrence,
                (
                    SELECT vt.id FROM public.vehicle_trips vt
                    WHERE (vt.schedule_id = s.id OR (s.recurring_parent_id IS NOT NULL AND vt.schedule_id = s.recurring_parent_id))
                      AND (
                          vt.schedule_instance_date = COALESCE(s.original_instance_date, (s.start_time AT TIME ZONE COALESCE(s.timezone, 'Asia/Kolkata'))::DATE)
                          OR vt.start_date = COALESCE(s.original_instance_date, (s.start_time AT TIME ZONE COALESCE(s.timezone, 'Asia/Kolkata'))::DATE)::TEXT
                      )
                    ORDER BY CASE WHEN vt.status IN ('in_progress', 'paused') THEN 1 WHEN vt.status = 'completed' THEN 2 ELSE 3 END, vt.updated_at DESC
                    LIMIT 1
                ) AS trip_id,
                (
                    SELECT vt.status FROM public.vehicle_trips vt
                    WHERE (vt.schedule_id = s.id OR (s.recurring_parent_id IS NOT NULL AND vt.schedule_id = s.recurring_parent_id))
                      AND (
                          vt.schedule_instance_date = COALESCE(s.original_instance_date, (s.start_time AT TIME ZONE COALESCE(s.timezone, 'Asia/Kolkata'))::DATE)
                          OR vt.start_date = COALESCE(s.original_instance_date, (s.start_time AT TIME ZONE COALESCE(s.timezone, 'Asia/Kolkata'))::DATE)::TEXT
                      )
                    ORDER BY CASE WHEN vt.status IN ('in_progress', 'paused') THEN 1 WHEN vt.status = 'completed' THEN 2 ELSE 3 END, vt.updated_at DESC
                    LIMIT 1
                ) AS trip_status
        FROM public.schedules s
        LEFT JOIN public.calendars c ON c.id = s.calendar_id
        LEFT JOIN public.profiles p ON p.id = s.organizer_id
        LEFT JOIN public.transport_routes tr ON tr.id = s.route_id
        LEFT JOIN public.vehicles v ON v.id = tr.vehicle_id
        LEFT JOIN public.drivers d ON d.id = tr.driver_id
        LEFT JOIN public.profiles dp ON dp.id = d.profile_id
        WHERE {where_clause}
        ORDER BY s.start_time ASC
        LIMIT %s
    """
    params.append(limit)

    rows = await exec_sql(sql, tuple(params))

    # Recurrence Expansion Engine:
    # Also fetch recurring schedules and expand virtual instances across the window
    if start_date and end_date:
        try:
            def _to_utc_aware(dt_raw: str) -> datetime:
                dt_obj = datetime.fromisoformat(dt_raw.replace("Z", "+00:00"))
                if dt_obj.tzinfo is None:
                    return dt_obj.replace(tzinfo=ZoneInfo("UTC"))
                return dt_obj.astimezone(ZoneInfo("UTC"))

            req_start_utc = _to_utc_aware(norm_start_date or start_date)
            req_end_utc = _to_utc_aware(norm_end_date or end_date)
            req_start = req_start_utc.replace(tzinfo=None)
            req_end = req_end_utc.replace(tzinfo=None)

            rec_conds = [
                "s.institute_id = %s",
                "s.deleted_at IS NULL",
                "(s.is_recurring = TRUE OR s.id IN (SELECT schedule_id FROM public.schedule_recurrence))",
                "(s.recurring_parent_id IS NULL OR (s.is_recurring = TRUE AND COALESCE(s.recurrence_exception_type, '') != 'override'))",
                "(s.calendar_id IS NULL OR s.calendar_id IN (SELECT id FROM public.calendars WHERE deleted_at IS NULL))"
            ]
            rec_params: List[Any] = [institute_id]

            if calendar_id and calendar_id not in ("All", "all", "null", ""):
                rec_conds.append("s.calendar_id = %s")
                rec_params.append(calendar_id)
            if schedule_type and schedule_type != "All":
                rec_conds.append("s.schedule_type ILIKE %s")
                rec_params.append(f"%{schedule_type}%")
            if category and category != "All":
                rec_conds.append("s.category ILIKE %s")
                rec_params.append(f"%{category}%")
            if status and status != "All":
                rec_conds.append("s.status = %s")
                rec_params.append(status)

            if not is_admin:
                rec_conds.append("""
                    (
                        s.visibility = 'institution_wide'
                        OR s.created_by = %s
                        OR s.organizer_id = %s
                        OR s.id IN (
                            SELECT sp.schedule_id 
                            FROM public.schedule_participants sp
                            LEFT JOIN public.profiles prof ON prof.id = %s
                            WHERE sp.user_id = %s 
                               OR (sp.user_id IS NULL AND sp.target_role IS NOT NULL AND sp.target_role ILIKE %s)
                               OR (sp.user_id IS NULL AND sp.target_class IS NOT NULL AND prof.class IS NOT NULL AND (
                                   sp.target_class ILIKE prof.class
                                   OR prof.class ILIKE sp.target_class
                                   OR REPLACE(REPLACE(REPLACE(REPLACE(LOWER(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                                      = REPLACE(REPLACE(REPLACE(REPLACE(LOWER(prof.class), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                                   OR REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(LOWER(sp.target_class), 'class', ''), 'grade', ''), ' ', ''), '-', ''), 'x', '10'), 'ix', '9')
                                      = REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(LOWER(prof.class), 'class', ''), 'grade', ''), ' ', ''), '-', ''), 'x', '10'), 'ix', '9')
                               ))
                        )
                        OR (
                            s.target_classes IS NOT NULL 
                            AND jsonb_typeof(s.target_classes) = 'array' 
                            AND EXISTS (
                                SELECT 1 
                                FROM public.profiles prof2, jsonb_array_elements_text(s.target_classes) tc
                                WHERE prof2.id = %s AND prof2.class IS NOT NULL AND (
                                    tc ILIKE prof2.class
                                    OR prof2.class ILIKE tc
                                    OR REPLACE(REPLACE(REPLACE(REPLACE(LOWER(tc), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                                       = REPLACE(REPLACE(REPLACE(REPLACE(LOWER(prof2.class), 'class', ''), 'grade', ''), ' ', ''), '-', '')
                                )
                            )
                        )
                    )
                """)
                rec_params.extend([user_id, user_id, user_id, user_id, f"%{role}%", user_id])

            rec_where = " AND ".join(rec_conds)

            rec_sql = f"""
                SELECT s.*, sr.frequency, sr.interval, sr.days_of_week, sr.end_type, sr.end_count, sr.end_date as rec_end_date, sr.exceptions,
                       c.name AS calendar_name, c.color AS calendar_color, c.type AS calendar_type,
                       p.full_name AS organizer_name, p.avatar_url AS organizer_avatar,
                       tr.route_name, tr.route_code, tr.start_time AS route_start_time, tr.end_time AS route_end_time,
                       v.bus_number, v.registration_no,
                       COALESCE(dp.full_name, d.driver_code, v.driver_name) AS driver_name,
                       (
                           SELECT json_agg(json_build_object(
                               'id', sp.id,
                               'user_id', sp.user_id,
                               'target_role', sp.target_role,
                               'target_class', sp.target_class,
                               'participant_type', sp.participant_type,
                               'participation_role', sp.participation_role,
                               'permission', sp.permission,
                               'rsvp_status', sp.rsvp_status,
                               'decline_reason', sp.decline_reason,
                               'rsvp_at', sp.rsvp_at,
                               'full_name', COALESCE(prof.full_name, CASE WHEN sp.target_role IS NOT NULL AND sp.target_role != '' AND sp.target_role != 'group' THEN 'All ' || UPPER(SUBSTRING(sp.target_role FROM 1 FOR 1)) || SUBSTRING(sp.target_role FROM 2) || 's' ELSE sp.target_class END),
                               'role', COALESCE(prof.role, sp.target_role),
                               'email', prof.email,
                               'avatar_url', prof.avatar_url
                           ))
                           FROM public.schedule_participants sp
                           LEFT JOIN public.profiles prof ON prof.id = sp.user_id
                           WHERE sp.schedule_id = s.id
                       ) AS participants,
                       (
                           SELECT json_agg(json_build_object(
                               'id', rb.id, 'resource_id', rb.resource_id, 'resource_name', cr.name,
                               'resource_type', cr.type, 'room_number', cr.room_number, 'status', rb.status
                           ))
                           FROM public.resource_bookings rb
                           LEFT JOIN public.calendar_resources cr ON cr.id = rb.resource_id
                           WHERE rb.schedule_id = s.id
                       ) AS booked_resources,
                       (
                           SELECT json_agg(json_build_object(
                               'id', sc.id, 'user_id', sc.user_id, 'comment_text', sc.comment_text,
                               'full_name', p2.full_name, 'avatar_url', p2.avatar_url, 'created_at', sc.created_at
                           ))
                           FROM public.schedule_comments sc
                           LEFT JOIN public.profiles p2 ON p2.id = sc.user_id
                           WHERE sc.schedule_id = s.id
                       ) AS comments,
                       (
                           SELECT json_agg(json_build_object(
                               'id', rem.id, 'minutes_before', rem.minutes_before, 'channel', rem.channel
                           ))
                           FROM public.schedule_reminders rem
                           WHERE rem.schedule_id = s.id
                       ) AS reminders,
                       (
                           SELECT json_build_object(
                               'id', sr2.id,
                               'frequency', sr2.frequency,
                               'interval', sr2.interval,
                               'days_of_week', sr2.days_of_week,
                               'day_of_month', sr2.day_of_month,
                               'month_of_year', sr2.month_of_year,
                               'end_type', sr2.end_type,
                               'end_count', sr2.end_count,
                               'end_date', sr2.end_date
                           )
                           FROM public.schedule_recurrence sr2
                           WHERE sr2.schedule_id = s.id
                           LIMIT 1
                       ) AS recurrence
                FROM public.schedules s
                JOIN public.schedule_recurrence sr ON sr.schedule_id = s.id
                LEFT JOIN public.calendars c ON c.id = s.calendar_id
                LEFT JOIN public.profiles p ON p.id = s.organizer_id
                LEFT JOIN public.transport_routes tr ON tr.id = s.route_id
                LEFT JOIN public.vehicles v ON v.id = tr.vehicle_id
                LEFT JOIN public.drivers d ON d.id = tr.driver_id
                LEFT JOIN public.profiles dp ON dp.id = d.profile_id
                WHERE {rec_where}
            """
            rec_rows = await exec_sql(rec_sql, tuple(rec_params))

            day_name_to_weekday = {
                "MO": 0, "TU": 1, "WE": 2, "TH": 3, "FR": 4, "SA": 5, "SU": 6,
                "MON": 0, "TUE": 1, "WED": 2, "THU": 3, "FRI": 4, "SAT": 5, "SUN": 6,
                "MONDAY": 0, "TUESDAY": 1, "WEDNESDAY": 2, "THURSDAY": 3, "FRIDAY": 4, "SATURDAY": 5, "SUNDAY": 6,
                "0": 0, "1": 0, "2": 1, "3": 2, "4": 3, "5": 4, "6": 5, "7": 6
            }

            def _get_wk_day(d):
                if isinstance(d, int):
                    return (d - 1) if 1 <= d <= 7 else (d if 0 <= d <= 6 else -1)
                s = str(d).strip().upper()
                if s.isdigit():
                    v = int(s)
                    return (v - 1) if 1 <= v <= 7 else (v if 0 <= v <= 6 else -1)
                return day_name_to_weekday.get(s, -1)

            rec_ids = [str(r["id"]) for r in rec_rows if r.get("id")]
            del_dates_map: Dict[str, List[str]] = {}
            route_trips_map: Dict[tuple, Dict[str, Any]] = {}
            if rec_ids:
                all_del_rows = await exec_sql(
                    """
                    SELECT DISTINCT
                        CASE WHEN recurring_parent_id IS NOT NULL THEN recurring_parent_id::text ELSE id::text END AS series_id,
                        COALESCE(original_instance_date, DATE(start_time AT TIME ZONE COALESCE(NULLIF(timezone, ''), 'Asia/Kolkata'))) AS del_d
                    FROM public.schedules
                    WHERE deleted_at IS NOT NULL
                      AND (recurring_parent_id = ANY(%s::uuid[]) OR id = ANY(%s::uuid[]))
                    """,
                    (rec_ids, rec_ids),
                )
                for dr in (all_del_rows or []):
                    if dr.get("del_d"):
                        del_dates_map.setdefault(str(dr["series_id"]), []).append(str(dr["del_d"]))

                route_rec_ids = [str(r["id"]) for r in rec_rows if r.get("route_id")]
                if route_rec_ids:
                    try:
                        min_d = (req_start.date() - timedelta(days=2)).isoformat() if hasattr(req_start, "date") else str(req_start)[:10]
                        max_d = (req_end.date() + timedelta(days=2)).isoformat() if hasattr(req_end, "date") else str(req_end)[:10]
                        rt_rows = await exec_sql(
                            """
                            SELECT vt.id, vt.status,
                                   COALESCE(s.recurring_parent_id, vt.schedule_id)::text AS series_id,
                                   vt.schedule_instance_date::text AS inst_d,
                                   vt.start_date::text AS start_d
                            FROM public.vehicle_trips vt
                            JOIN public.schedules s ON s.id = vt.schedule_id
                            WHERE (vt.schedule_id = ANY(%s::uuid[]) OR s.recurring_parent_id = ANY(%s::uuid[]))
                              AND (
                                  vt.schedule_instance_date BETWEEN %s::date AND %s::date
                                  OR vt.start_date BETWEEN %s AND %s
                              )
                            ORDER BY CASE WHEN vt.status IN ('in_progress', 'paused') THEN 1 WHEN vt.status = 'completed' THEN 2 ELSE 3 END, vt.updated_at DESC
                            """,
                            (route_rec_ids, route_rec_ids, min_d, max_d, min_d, max_d),
                        )
                        for tr in (rt_rows or []):
                            sid = str(tr["series_id"])
                            if tr.get("inst_d"):
                                route_trips_map.setdefault((sid, str(tr["inst_d"])[:10]), tr)
                            if tr.get("start_d"):
                                route_trips_map.setdefault((sid, str(tr["start_d"])[:10]), tr)
                    except Exception:
                        pass

            for rec in rec_rows:
                orig_start = rec["start_time"]
                orig_end = rec["end_time"]
                duration = orig_end - orig_start

                freq = (rec.get("frequency") or "daily").lower()
                interval = max(rec.get("interval") or 1, 1)
                days_of_week = rec.get("days_of_week") or []
                if isinstance(days_of_week, str):
                    try:
                        days_of_week = json.loads(days_of_week)
                    except Exception:
                        days_of_week = []

                exceptions = rec.get("exceptions") or []
                if isinstance(exceptions, str):
                    try:
                        exceptions = json.loads(exceptions)
                    except Exception:
                        exceptions = []
                if not isinstance(exceptions, list):
                    exceptions = []

                tz_str = rec.get("timezone") or "Asia/Kolkata"
                exceptions.extend(del_dates_map.get(str(rec["id"]), []))

                end_type = rec.get("end_type") or "never"
                end_count = rec.get("end_count") or 1000
                rec_end_dt = rec.get("rec_end_date")
                rec_limit = None
                if rec_end_dt:
                    if isinstance(rec_end_dt, (datetime, date)):
                        rec_limit = rec_end_dt.date() if isinstance(rec_end_dt, datetime) else rec_end_dt
                    else:
                        try:
                            clean_dt_str = str(rec_end_dt).replace("Z", "+00:00")
                            rec_limit = datetime.fromisoformat(clean_dt_str).date()
                        except Exception:
                            rec_limit = None

                # Generate occurrences from original local start date using IANA ZoneInfo
                tz_str = rec.get("timezone") or "Asia/Kolkata"
                try:
                    local_tz = ZoneInfo(tz_str)
                except Exception:
                    local_tz = ZoneInfo("Asia/Kolkata")

                orig_start_utc = (
                    orig_start.astimezone(ZoneInfo("UTC"))
                    if getattr(orig_start, "tzinfo", None) is not None
                    else orig_start.replace(tzinfo=ZoneInfo("UTC"))
                )
                orig_local_dt = orig_start_utc.astimezone(local_tz)
                orig_local_date = orig_local_dt.date()
                orig_local_time = orig_local_dt.time()

                cur_day = orig_local_date
                end_projection_day = req_end_utc.astimezone(local_tz).date() + timedelta(days=1)
                occurrence_idx = 0

                # Count prior occurrences if after_count is used
                if end_type == "after_count":
                    count_day = orig_local_date
                    while count_day < cur_day:
                        if freq == "daily":
                            diff_days = (count_day - orig_local_date).days
                            if diff_days >= 0 and diff_days % interval == 0:
                                occurrence_idx += 1
                        elif freq == "weekly":
                            diff_weeks = (count_day - orig_local_date).days // 7
                            if diff_weeks >= 0 and diff_weeks % interval == 0:
                                if days_of_week:
                                    wk_days = [_get_wk_day(d) for d in days_of_week]
                                    if count_day.weekday() in wk_days:
                                        occurrence_idx += 1
                                elif count_day.weekday() == orig_local_date.weekday():
                                    occurrence_idx += 1
                        elif freq == "monthly" and count_day.day == orig_local_date.day:
                            diff_months = (count_day.year - orig_local_date.year) * 12 + (count_day.month - orig_local_date.month)
                            if diff_months >= 0 and diff_months % interval == 0:
                                occurrence_idx += 1
                        count_day += timedelta(days=1)

                while cur_day <= end_projection_day:
                    inst_local_dt = datetime.combine(cur_day, orig_local_time, tzinfo=local_tz)
                    inst_local_date = inst_local_dt.date()
                    inst_local_str = inst_local_date.strftime("%Y-%m-%d")

                    if (end_type in ("until_date", "on_date", "until") or rec_limit) and rec_limit and inst_local_date > rec_limit:
                        break

                    exc_dates = {str(e).strip('"\' ') for e in exceptions}
                    is_excluded = inst_local_str in exc_dates

                    matches_rule = False
                    if freq == "daily":
                        diff_days = (inst_local_date - orig_local_date).days
                        if diff_days >= 0 and diff_days % interval == 0:
                            matches_rule = True
                    elif freq == "weekdays":
                        if inst_local_date >= orig_local_date and inst_local_date.weekday() in (0, 1, 2, 3, 4):
                            matches_rule = True
                    elif freq == "weekly":
                        diff_weeks = (inst_local_date - orig_local_date).days // 7
                        if diff_weeks >= 0 and diff_weeks % interval == 0:
                            if days_of_week:
                                wk_days = [_get_wk_day(d) for d in days_of_week]
                                if inst_local_date.weekday() in wk_days:
                                    matches_rule = True
                            elif inst_local_date.weekday() == orig_local_date.weekday():
                                matches_rule = True
                    elif freq in ("biweekly", "fortnightly"):
                        diff_weeks = (inst_local_date - orig_local_date).days // 7
                        if diff_weeks >= 0 and diff_weeks % 2 == 0 and inst_local_date.weekday() == orig_local_date.weekday():
                            matches_rule = True
                    elif freq == "monthly":
                        if inst_local_date >= orig_local_date and inst_local_date.day == orig_local_date.day:
                            diff_months = (inst_local_date.year - orig_local_date.year) * 12 + (inst_local_date.month - orig_local_date.month)
                            if diff_months >= 0 and diff_months % interval == 0:
                                matches_rule = True
                    elif freq == "yearly":
                        if inst_local_date >= orig_local_date and inst_local_date.month == orig_local_date.month and inst_local_date.day == orig_local_date.day:
                            diff_years = inst_local_date.year - orig_local_date.year
                            if diff_years >= 0 and diff_years % interval == 0:
                                matches_rule = True
                    elif freq == "custom":
                        if days_of_week:
                            diff_weeks = (inst_local_date - orig_local_date).days // 7
                            if diff_weeks >= 0 and diff_weeks % interval == 0:
                                wk_days = [_get_wk_day(d) for d in days_of_week]
                                if inst_local_date.weekday() in wk_days:
                                    matches_rule = True
                        else:
                            diff_days = (inst_local_date - orig_local_date).days
                            if diff_days >= 0 and diff_days % interval == 0:
                                matches_rule = True

                    if matches_rule:
                        occurrence_idx += 1
                        if end_type == "after_count" and occurrence_idx > end_count:
                            break

                    if matches_rule and not is_excluded:

                        inst_start = inst_local_dt.astimezone(ZoneInfo("UTC"))
                        inst_end = inst_start + duration

                        # Check if parent or standalone override for this date is already present in rows
                        parent_rec_id = str(rec["id"])
                        already_present = any(
                            (
                                str(r.get("id")) == parent_rec_id
                                or str(r.get("recurring_parent_id")) == parent_rec_id
                                or str(r.get("parent_schedule_id")) == parent_rec_id
                            )
                            and (
                                (r.get("original_instance_date") and str(r["original_instance_date"]) == inst_local_str)
                                or (
                                    r.get("recurrence_exception_type") == "override"
                                    and (
                                        (isinstance(r.get("start_time"), datetime) and (r["start_time"].astimezone(local_tz).date().isoformat() if r["start_time"].tzinfo else r["start_time"].date().isoformat()) == inst_local_str)
                                        or (isinstance(r.get("start_time"), str) and str(r["start_time"])[:10] == inst_local_str)
                                    )
                                )
                            )
                            for r in rows
                        )
                        inst_start_utc_naive = inst_start.replace(tzinfo=None)
                        if not already_present and inst_start_utc_naive >= req_start and inst_start_utc_naive <= req_end:
                            inst_dict = dict(rec)
                            inst_dict["id"] = f"{rec['id']}_inst_{inst_local_str}"
                            inst_dict["start_time"] = inst_start
                            inst_dict["end_time"] = inst_end
                            inst_dict["is_recurrence_instance"] = True
                            inst_dict["parent_schedule_id"] = str(rec["id"])
                            inst_dict["original_instance_date"] = inst_local_str

                            # If schedule has a transport route, look up this occurrence's specific trip_id
                            if rec.get("route_id"):
                                t_row = route_trips_map.get((str(rec["id"]), str(inst_local_str)[:10]))
                                if t_row:
                                    inst_dict["trip_id"] = str(t_row["id"])
                                    inst_dict["trip_status"] = t_row["status"]

                            rows.append(inst_dict)

                    cur_day += timedelta(days=1)

        except Exception as e:
            logger.error(f"[Recurrence Expansion Error]: {e}")

    # Safety Deduplication: Ensure only 1 item per series/instance date is returned (overrides take priority)
    unique_map = {}
    for r in rows:
        pid = str(r.get("recurring_parent_id") or r.get("parent_schedule_id") or r.get("id"))
        dt_str = None
        if r.get("original_instance_date"):
            dt_str = str(r["original_instance_date"])[:10]
        else:
            st = r.get("start_time")
            if isinstance(st, str):
                try:
                    st = datetime.fromisoformat(st.replace("Z", "+00:00"))
                except Exception:
                    pass
            if isinstance(st, datetime):
                tz_name = r.get("timezone") or "Asia/Kolkata"
                try:
                    local_tz = ZoneInfo(tz_name)
                    if st.tzinfo:
                        dt_str = st.astimezone(local_tz).strftime("%Y-%m-%d")
                    else:
                        dt_str = st.replace(tzinfo=ZoneInfo("UTC")).astimezone(local_tz).strftime("%Y-%m-%d")
                except Exception:
                    dt_str = st.strftime("%Y-%m-%d")
            elif st:
                dt_str = str(st)[:10]

        if not dt_str:
            dt_str = str(r.get("start_time") or "")[:10]

        if dt_str and not r.get("original_instance_date"):
            r["original_instance_date"] = dt_str

        key = f"{pid}_{dt_str}"
        is_ov = (r.get("recurrence_exception_type") == "override") or (r.get("recurring_parent_id") is not None)

        if key not in unique_map:
            unique_map[key] = r
        else:
            # Explicit override row in DB overrides a generated master instance for the same local date
            if is_ov and not (unique_map[key].get("recurrence_exception_type") == "override" or unique_map[key].get("recurring_parent_id") is not None):
                unique_map[key] = r

    unique_items = list(unique_map.values())

    return {"success": True, "count": len(unique_items), "data": _serialize_datetime(unique_items)}


@router.get("/schedules/{schedule_id}")
async def get_schedule_by_id(schedule_id: str, user=Depends(get_current_user)):
    """Fetch single schedule details via PostgreSQL stored procedure fn_get_schedule_details."""
    institute_id = user.get("institute_id")
    clean_id = schedule_id.split("_inst_")[0] if "_inst_" in schedule_id else schedule_id
    inst_date = schedule_id.split("_inst_")[1] if "_inst_" in schedule_id else None

    rows = await exec_sql(
        "SELECT public.fn_get_schedule_details(%s::uuid, %s::uuid, %s::date) as res",
        (institute_id, clean_id, inst_date)
    )
    if rows and rows[0].get("res"):
        res = rows[0]["res"]
        if res.get("success") is False:
            raise HTTPException(status_code=404, detail=res.get("error", "Schedule not found"))
        return res

    raise HTTPException(status_code=404, detail="Schedule not found")


@router.post("/schedules")
async def create_schedule(req: ScheduleCreateRequest, user=Depends(get_current_user)):
    """
    Create a new schedule via PostgreSQL stored procedure fn_create_schedule.
    Atomically handles conflict detection, recurrence setup, participants, resources, and reminders in 1 DB call.
    """
    institute_id = user.get("institute_id")
    user_id = user.get("id")

    if not institute_id:
        raise HTTPException(status_code=400, detail="Tenant institute_id is required")

    req_dict = req.dict()
    if not req_dict.get("calendar_id"):
        cal_rows = await exec_sql(
            "SELECT id FROM public.calendars WHERE institute_id = %s::uuid AND deleted_at IS NULL ORDER BY is_default DESC NULLS LAST, created_at ASC LIMIT 1",
            (institute_id,),
            fetch=True,
        )
        if cal_rows and cal_rows[0].get("id"):
            req_dict["calendar_id"] = str(cal_rows[0]["id"])
    if req_dict.get("schedule_type"):
        req_dict["schedule_type"] = str(req_dict["schedule_type"]).strip().title()
    if req_dict.get("category"):
        req_dict["category"] = str(req_dict["category"]).strip().title()
    if req.recurrence:
        req_dict["frequency"] = req.recurrence.frequency
        req_dict["interval"] = req.recurrence.interval
        req_dict["days_of_week"] = req.recurrence.days_of_week
        req_dict["end_type"] = req.recurrence.end_type
        req_dict["end_count"] = req.recurrence.end_count
        req_dict["end_date"] = req.recurrence.end_date
        if req.is_recurring is not None:
            req_dict["is_recurring"] = req.is_recurring
        else:
            req_dict["is_recurring"] = req.recurrence.frequency != "none"

    if req.participants:
        t_classes = list(req_dict.get("target_classes") or [])
        t_roles = list(req_dict.get("target_roles") or [])
        t_uids = list(req_dict.get("target_user_ids") or [])
        t_cs = list(req_dict.get("target_class_sections") or [])
        for p in req.participants:
            if p.target_class and p.target_class not in t_classes:
                t_classes.append(p.target_class)
            if p.target_role and p.target_role not in t_roles:
                t_roles.append(p.target_role)
            if p.user_id and p.user_id not in t_uids:
                t_uids.append(p.user_id)
            if p.class_id or p.section_id or (p.target_class and p.target_section):
                cs_item = {
                    "class_id": p.class_id,
                    "section_id": p.section_id,
                    "subject_id": p.target_subject_id,
                    "class_name": p.target_class,
                    "section_name": p.target_section,
                    "subject_name": p.target_subject,
                }
                if cs_item not in t_cs:
                    t_cs.append(cs_item)
        req_dict["target_classes"] = t_classes
        req_dict["target_roles"] = t_roles
        req_dict["target_user_ids"] = t_uids
        req_dict["target_class_sections"] = t_cs
    payload_json = json.dumps(req_dict, default=str)

    await _ensure_schedule_schema_columns()

    try:
        rows = await exec_sql(
            "SELECT public.fn_create_schedule(%s::uuid, %s::uuid, %s::jsonb) as res",
            (institute_id, user_id, payload_json)
        )
    except psycopg2.errors.UndefinedColumn as col_err:
        logger.warning(f"[create_schedule UndefinedColumn - auto-healing schema]: {col_err}")
        await _ensure_schedule_schema_columns(force=True)
        try:
            rows = await exec_sql(
                "SELECT public.fn_create_schedule(%s::uuid, %s::uuid, %s::jsonb) as res",
                (institute_id, user_id, payload_json)
            )
        except Exception as retry_err:
            logger.error(f"[create_schedule retry error]: {retry_err}")
            raise HTTPException(status_code=400, detail=f"Failed to create schedule: {str(retry_err)}")
    except HTTPException:
        raise
    except Exception as db_err:
        logger.error(f"[create_schedule error]: {db_err}")
        raise HTTPException(status_code=400, detail=f"Failed to create schedule: {str(db_err)}")

    if rows and rows[0].get("res"):
        res = rows[0]["res"]
        if res.get("success") is False:
            err = res.get("error")
            if isinstance(err, dict) and err.get("code") == "SCHEDULE_CONFLICT":
                return res
            raise HTTPException(status_code=400, detail=str(err))

        s_data = res.get("data", {})
        s_id = s_data.get("id")

        route_id = req.route_id or (req.metadata.get("route_id") if req.metadata else None)
        if route_id and s_id:
            await sync_vehicle_trips_for_schedule(
                s_id=s_id,
                institute_id=institute_id,
                route_id=route_id,
                start_time_iso=req.start_time,
                end_time_iso=req.end_time,
                is_recurring=req.is_recurring or False,
                recurrence_obj=req.recurrence
            )

        if s_id:
            await sync_schedule_to_live_class(s_id, institute_id, user_id)
            try:
                from app.services.calendar_email_service import dispatch_schedule_invitation_emails
                asyncio.create_task(
                    dispatch_schedule_invitation_emails(
                        s_data,
                        req_dict,
                        institute_id=str(institute_id),
                        actor_email=user.get("email"),
                        is_update=False,
                    )
                )
            except Exception:
                pass

        return res

    raise HTTPException(status_code=500, detail="Failed to create schedule")


@router.get("/schedules/{schedule_id}")
async def get_schedule_by_id(schedule_id: str, user=Depends(get_current_user)):
    """Fetch complete schedule detail including real-time trip_status by invoking PostgreSQL stored procedure `fn_get_schedule_details`."""
    target_date_str = None
    if "_inst_" in schedule_id:
        parts = schedule_id.split("_inst_")
        schedule_id = parts[0]
        if len(parts) > 1:
            target_date_str = parts[1]

    institute_id = user.get("institute_id")

    try:
        rows = await exec_sql(
            "SELECT public.fn_get_schedule_details(%s::uuid, %s::uuid, %s::date) as schedule_data;",
            (institute_id if institute_id else None, schedule_id, target_date_str if target_date_str else None),
            fetch=True
        )
        if rows and rows[0].get("schedule_data"):
            data = rows[0]["schedule_data"]
            if isinstance(data, dict):
                if data.get("success") is False:
                    raise HTTPException(status_code=404, detail=data.get("error", "Schedule not found"))
                rec = data.get("data", data)
                return {"success": True, "data": _serialize_datetime(rec)}
    except HTTPException:
        raise
    except Exception as e:
        logger.warning(f"Error calling fn_get_schedule_details: {e}")

    raise HTTPException(status_code=404, detail="Schedule not found")


@router.patch("/schedules/{schedule_id}")
async def update_schedule(
    schedule_id: str,
    req: ScheduleUpdateRequest,
    recurrence_scope: str = Query("entire_series", description="this_event, following_events, entire_series"),
    target_instance_date: Optional[str] = Query(None, description="ISO date YYYY-MM-DD of the target instance"),
    user=Depends(get_current_user)
):
    """
    Update schedule attributes via PostgreSQL stored procedure fn_update_schedule.
    Supports recurrence_scope: 'this_event', 'following_events', and 'entire_series'.
    Guarantees that editing series attributes from an instance view preserves the parent series start date!
    """
    institute_id = user.get("institute_id")
    user_id = user.get("id")
    user_role = str(user.get("role", "")).lower()

    if "_inst_" in schedule_id:
        parent_id, _, inst_date_str = schedule_id.partition("_inst_")
        if not target_instance_date:
            target_instance_date = inst_date_str
        schedule_id = parent_id

    req_dict = req.dict(exclude_unset=True)
    if req_dict.get("schedule_type"):
        req_dict["schedule_type"] = str(req_dict["schedule_type"]).strip().title()
    if req_dict.get("category"):
        req_dict["category"] = str(req_dict["category"]).strip().title()
    if req.recurrence:
        req_dict["frequency"] = req.recurrence.frequency
        req_dict["interval"] = req.recurrence.interval
        req_dict["days_of_week"] = req.recurrence.days_of_week
        req_dict["end_type"] = req.recurrence.end_type
        req_dict["end_count"] = req.recurrence.end_count
        req_dict["end_date"] = req.recurrence.end_date
        if req.is_recurring is not None:
            req_dict["is_recurring"] = req.is_recurring
        else:
            req_dict["is_recurring"] = req.recurrence.frequency != "none"

    if req.participants:
        t_classes = list(req_dict.get("target_classes") or [])
        t_roles = list(req_dict.get("target_roles") or [])
        t_uids = list(req_dict.get("target_user_ids") or [])
        t_cs = list(req_dict.get("target_class_sections") or [])
        for p in req.participants:
            if p.target_class and p.target_class not in t_classes:
                t_classes.append(p.target_class)
            if p.target_role and p.target_role not in t_roles:
                t_roles.append(p.target_role)
            if p.user_id and p.user_id not in t_uids:
                t_uids.append(p.user_id)
            if p.class_id or p.section_id or (p.target_class and p.target_section):
                cs_item = {
                    "class_id": p.class_id,
                    "section_id": p.section_id,
                    "subject_id": p.target_subject_id,
                    "class_name": p.target_class,
                    "section_name": p.target_section,
                    "subject_name": p.target_subject,
                }
                if cs_item not in t_cs:
                    t_cs.append(cs_item)
        req_dict["target_classes"] = t_classes
        req_dict["target_roles"] = t_roles
        req_dict["target_user_ids"] = t_uids
        req_dict["target_class_sections"] = t_cs
    payload_json = json.dumps(req_dict, default=str)

    clean_scope = "entire_series"
    if isinstance(recurrence_scope, str) and recurrence_scope.strip():
        clean_scope = recurrence_scope.strip()
    elif req_dict.get("recurrence_scope") and isinstance(req_dict["recurrence_scope"], str):
        clean_scope = req_dict["recurrence_scope"].strip()

    clean_target_date = None
    if isinstance(target_instance_date, str) and target_instance_date.strip():
        clean_target_date = target_instance_date.strip()
    elif req_dict.get("target_instance_date") and isinstance(req_dict["target_instance_date"], str):
        clean_target_date = req_dict["target_instance_date"].strip()

    await _ensure_schedule_schema_columns()

    try:
        rows = await exec_sql(
            "SELECT public.fn_update_schedule(%s::uuid, %s::uuid, %s::uuid, %s::jsonb, %s, %s::date) as res",
            (
                schedule_id, institute_id, user_id, payload_json, clean_scope,
                clean_target_date
            )
        )
    except psycopg2.errors.UndefinedColumn as col_err:
        logger.warning(f"[update_schedule UndefinedColumn - auto-healing schema]: {col_err}")
        await _ensure_schedule_schema_columns(force=True)
        try:
            rows = await exec_sql(
                "SELECT public.fn_update_schedule(%s::uuid, %s::uuid, %s::uuid, %s::jsonb, %s, %s::date) as res",
                (
                    schedule_id, institute_id, user_id, payload_json, clean_scope,
                    clean_target_date
                )
            )
        except Exception as retry_err:
            raise HTTPException(status_code=400, detail=f"Failed to update schedule: {str(retry_err)}")
    except HTTPException:
        raise
    except Exception as db_err:
        raise HTTPException(status_code=400, detail=f"Failed to update schedule: {str(db_err)}")
    if rows and rows[0].get("res"):
        res = rows[0]["res"]
        if res.get("success") is False:
            err = res.get("error", "Failed to update schedule")
            status_code = 403 if "Permission" in str(err) else (404 if "not found" in str(err) else 400)
            raise HTTPException(status_code=status_code, detail=str(err))

        new_rec = res.get("data", {})
        new_s_id = new_rec.get("id")

        route_id = req.route_id or (req.metadata.get("route_id") if req.metadata else None)
        if route_id and new_s_id:
            await sync_vehicle_trips_for_schedule(
                s_id=new_s_id,
                institute_id=institute_id,
                route_id=route_id,
                start_time_iso=str(new_rec.get("start_time")),
                end_time_iso=str(new_rec.get("end_time")),
                is_recurring=new_rec.get("is_recurring") or False,
                recurrence_obj=req.recurrence
            )

        sync_target_id = new_s_id or schedule_id
        if sync_target_id:
            await sync_schedule_to_live_class(sync_target_id, institute_id, user_id)
            if req_dict.get("notify_attendees", True):
                try:
                    from app.services.calendar_email_service import dispatch_schedule_invitation_emails
                    asyncio.create_task(
                        dispatch_schedule_invitation_emails(
                            new_rec,
                            req_dict,
                            institute_id=str(institute_id),
                            actor_email=user.get("email"),
                            is_update=True,
                        )
                    )
                except Exception:
                    pass

        return res

    raise HTTPException(status_code=500, detail="Failed to update schedule")


@router.delete("/schedules/{schedule_id}")
async def delete_schedule(
    schedule_id: str,
    recurrence_scope: str = Query("entire_series", description="this_event, following_events, entire_series"),
    target_instance_date: Optional[str] = Query(None, description="ISO date YYYY-MM-DD of the target instance"),
    user=Depends(get_current_user)
):
    """
    Soft delete a schedule or recurring occurrence with instant resource release:
    - this_event: excludes target_instance_date from parent recurrence exceptions without deleting parent series.
    - following_events: truncates series before target_instance_date.
    - entire_series: soft deletes the parent schedule series.
    """
    institute_id = user.get("institute_id")
    user_id = user.get("id")

    clean_scope = "entire_series"
    if isinstance(recurrence_scope, str) and recurrence_scope.strip():
        scope_str = recurrence_scope.lower().strip().replace(" ", "_").replace("-", "_")
        if "this" in scope_str and "following" not in scope_str and "series" not in scope_str:
            clean_scope = "this_event"
        elif "following" in scope_str or "future" in scope_str:
            clean_scope = "following_events"
        elif "series" in scope_str or "all" in scope_str:
            clean_scope = "entire_series"

    clean_target_date = None
    if isinstance(target_instance_date, str) and target_instance_date.strip():
        clean_target_date = target_instance_date.strip()

    parent_id = schedule_id
    inst_date_str = None
    if "_inst_" in schedule_id:
        parent_id, _, inst_date_str = schedule_id.partition("_inst_")
        schedule_id = parent_id

    eff_date = clean_target_date or inst_date_str
    from app.services.db_pool import call_sp
    sp_res = await call_sp(
        "fn_calendar_delete_schedule",
        "%s::uuid, %s::uuid, %s, %s::date",
        (institute_id, schedule_id, clean_scope, eff_date if eff_date else None),
    ) or {}
    if isinstance(sp_res, str):
        sp_res = json.loads(sp_res)

    if not sp_res.get("found"):
        raise HTTPException(status_code=404, detail="Schedule not found")

    if sp_res.get("run_post_sync"):
        old_rec = sp_res.get("old_rec") or {}
        target_series_id = sp_res.get("target_series_id") or schedule_id
        asyncio.create_task(
            record_schedule_audit_log(
                schedule_id=schedule_id,
                institute_id=institute_id,
                user_id=user_id,
                action="delete",
                old_data=old_rec,
                new_data={"status": "cancelled", "deleted_at": "NOW()"},
                summary=f"Deleted schedule '{old_rec.get('title')}'"
            )
        )
        await sync_schedule_to_live_class(target_series_id, institute_id, user_id)

    return {"success": True, "message": sp_res.get("message") or "Schedule deleted successfully."}


@router.post("/schedules/{schedule_id}/cancel")
async def cancel_schedule(
    schedule_id: str,
    req: ScheduleCancelRequest,
    recurrence_scope: Optional[str] = None,
    target_instance_date: Optional[str] = None,
    user=Depends(get_current_user)
):
    """
    Cancel a schedule via PostgreSQL stored procedure fn_cancel_schedule.
    Supports recurrence_scope: 'this_event', 'following_events', and 'entire_series'.
    """
    institute_id = user.get("institute_id")
    user_id = user.get("id")
    user_role = str(user.get("role", "")).lower()

    if not req.cancellation_reason or not req.cancellation_reason.strip():
        raise HTTPException(status_code=400, detail="Cancellation reason is required.")

    clean_scope = "entire_series"
    if isinstance(recurrence_scope, str) and recurrence_scope.strip():
        clean_scope = recurrence_scope.strip()
    elif req.recurrence_scope and isinstance(req.recurrence_scope, str):
        clean_scope = req.recurrence_scope.strip()

    clean_target_date = None
    if isinstance(target_instance_date, str) and target_instance_date.strip():
        clean_target_date = target_instance_date.strip()
    elif req.target_instance_date and isinstance(req.target_instance_date, str):
        clean_target_date = req.target_instance_date.strip()

    if "_inst_" in schedule_id:
        parts = schedule_id.split("_inst_")
        schedule_id = parts[0]
        if not clean_target_date and len(parts) > 1:
            clean_target_date = parts[1]

    rows = await exec_sql(
        "SELECT public.fn_cancel_schedule(%s::uuid, %s::uuid, %s, %s::uuid, %s, %s, %s::date) as res",
        (
            institute_id, user_id, user_role, schedule_id, req.cancellation_reason.strip(),
            clean_scope, clean_target_date if clean_target_date else None
        )
    )
    if rows and rows[0].get("res"):
        res = rows[0]["res"]
        if res.get("success") is False:
            err_msg = res.get("error", "Failed to cancel schedule")
            status_code = 403 if "Permission" in err_msg else 400
            raise HTTPException(status_code=status_code, detail=err_msg)
        await sync_schedule_to_live_class(schedule_id, institute_id, user_id)
        return res

    raise HTTPException(status_code=500, detail="Failed to cancel schedule")


@router.post("/schedules/{schedule_id}/restore")
async def restore_schedule(schedule_id: str, user=Depends(get_current_user)):
    """Restore a previously soft-deleted schedule."""
    institute_id = user.get("institute_id")
    user_id = user.get("id")
    if "_inst_" in schedule_id:
        schedule_id = schedule_id.split("_inst_")[0]

    rows = await exec_sql(
        "UPDATE public.schedules SET deleted_at = NULL, status = 'scheduled', updated_at = NOW() WHERE id = %s AND institute_id = %s RETURNING *",
        (schedule_id, institute_id)
    )
    if not rows:
        raise HTTPException(status_code=404, detail="Schedule not found")

    await exec_sql(
        "UPDATE public.resource_bookings SET status = 'confirmed' WHERE schedule_id = %s",
        (schedule_id,),
        fetch=False
    )

    asyncio.create_task(
        record_schedule_audit_log(
            schedule_id=schedule_id,
            institute_id=institute_id,
            user_id=user_id,
            action="restore",
            new_data=rows[0],
            summary=f"Restored schedule '{rows[0].get('title')}'"
        )
    )

    await sync_schedule_to_live_class(schedule_id, institute_id, user_id)

    return {"success": True, "data": _serialize_datetime(rows[0]), "message": "Schedule restored successfully."}


@router.post("/schedules/{schedule_id}/duplicate")
async def duplicate_schedule(schedule_id: str, user=Depends(get_current_user)):
    """Duplicate an existing schedule via PostgreSQL stored procedure fn_duplicate_schedule."""
    institute_id = user.get("institute_id")
    user_id = user.get("id")
    target_date = None
    if "_inst_" in schedule_id:
        parts = schedule_id.split("_inst_")
        schedule_id = parts[0]
        if len(parts) > 1 and parts[1]:
            target_date = parts[1]

    rows = await exec_sql(
        "SELECT public.fn_duplicate_schedule(%s::uuid, %s::uuid, %s::uuid, %s::date) as res",
        (institute_id, user_id, schedule_id, target_date)
    )
    if rows and rows[0].get("res"):
        res = rows[0]["res"]
        if res.get("success") is False:
            raise HTTPException(status_code=404, detail=res.get("error"))
        dup_id = (res.get("data") or {}).get("id") if isinstance(res.get("data"), dict) else None
        if dup_id:
            await sync_schedule_to_live_class(dup_id, institute_id, user_id)
        return res

    raise HTTPException(status_code=500, detail="Failed to duplicate schedule")


@router.post("/schedules/{schedule_id}/rsvp")
async def submit_schedule_rsvp(schedule_id: str, req: ScheduleRSVPRequest, user=Depends(get_current_user)):
    """User response to schedule invitation via PostgreSQL stored procedure fn_submit_schedule_rsvp."""
    user_id = user.get("id")
    institute_id = user.get("institute_id")
    if "_inst_" in schedule_id:
        schedule_id = schedule_id.split("_inst_")[0]

    rows = await exec_sql(
        "SELECT public.fn_submit_schedule_rsvp(%s::uuid, %s::uuid, %s::uuid, %s, %s) as res",
        (institute_id, user_id, schedule_id, req.status, req.decline_reason)
    )
    try:
        from app.services.notification_hub import emit_notification
        ev_rows = await exec_sql("SELECT title, created_by FROM public.schedules WHERE id = %s::uuid LIMIT 1;", (schedule_id,))
        if ev_rows and ev_rows[0].get("created_by") and str(ev_rows[0]["created_by"]) != str(user_id):
            actor_name = user.get("full_name") or user.get("email") or "Participant"
            await emit_notification(
                title=f"Calendar RSVP ({req.status}): {ev_rows[0]['title']}",
                message=f"{actor_name} responded '{req.status}' to '{ev_rows[0]['title']}'.",
                notif_type="calendar_rsvp",
                category="Calendar",
                priority="normal",
                institute_id=institute_id,
                user_id=str(ev_rows[0]["created_by"]),
                reference_id=schedule_id,
                reference_type="schedule",
                action_url=f"/admin/calendar?event_id={schedule_id}",
                portal_scope="admin",
                actor_id=str(user_id or "") or None,
                actor_name=actor_name,
            )
    except Exception:
        pass
    if rows and rows[0].get("res"):
        return rows[0]["res"]

    return {"success": True, "status": req.status, "message": f"Invitation {req.status} successfully."}


@router.post("/schedules/{schedule_id}/comments")
async def add_schedule_comment(
    schedule_id: str,
    req: ScheduleCommentRequest,
    user=Depends(get_current_user)
):
    """Add persistent discussion comment via PostgreSQL stored procedure fn_add_schedule_comment."""
    user_id = user.get("id")
    institute_id = user.get("institute_id")
    if "_inst_" in schedule_id:
        schedule_id = schedule_id.split("_inst_")[0]

    rows = await exec_sql(
        "SELECT public.fn_add_schedule_comment(%s::uuid, %s::uuid, %s::uuid, %s) as res",
        (institute_id, user_id, schedule_id, req.comment_text.strip())
    )
    try:
        from app.services.notification_hub import emit_batch_notifications
        ev_rows = await exec_sql("SELECT title, created_by FROM public.schedules WHERE id = %s::uuid LIMIT 1;", (schedule_id,))
        part_rows = await exec_sql("SELECT user_id FROM public.schedule_participants WHERE schedule_id = %s::uuid AND user_id IS NOT NULL;", (schedule_id,))
        targets = [str(r["user_id"]) for r in (part_rows or []) if r.get("user_id")]
        if ev_rows and ev_rows[0].get("created_by"):
            targets.append(str(ev_rows[0]["created_by"]))
        ev_title = ev_rows[0]["title"] if ev_rows else "Calendar Event"
        actor_name = user.get("full_name") or user.get("email") or "Team Member"
        await emit_batch_notifications(
            user_ids=targets,
            exclude_user_id=str(user_id or ""),
            title=f"Comment on Event: {ev_title}",
            message=f"{actor_name}: {req.comment_text.strip()[:140]}",
            notif_type="calendar_comment",
            category="Calendar",
            priority="normal",
            institute_id=institute_id,
            reference_id=schedule_id,
            reference_type="schedule",
            action_url=f"/admin/calendar?event_id={schedule_id}",
            portal_scope="admin",
            actor_id=str(user_id or "") or None,
            actor_name=actor_name,
        )
    except Exception:
        pass
    if rows and rows[0].get("res"):
        return rows[0]["res"]

    raise HTTPException(status_code=500, detail="Failed to save comment")


# ============================================================================
# 3. INTELLIGENCE, AVAILABILITY & CONFLICT APIS
# ============================================================================

@router.get("/calendar/availability")
async def check_availability(
    target_date: str = Query(..., description="Target date (YYYY-MM-DD)"),
    user_ids: Optional[str] = Query(None, description="Comma-separated user IDs"),
    resource_ids: Optional[str] = Query(None, description="Comma-separated resource IDs"),
    user=Depends(get_current_user)
):
    """Calculate busy/free slots for users and resources across any date."""
    institute_id = user.get("institute_id")
    start_dt = f"{target_date}T00:00:00Z"
    end_dt = f"{target_date}T23:59:59Z"

    u_list: List[str] = []
    if user_ids:
        for u in user_ids.split(","):
            s = u.strip()
            if s:
                try:
                    u_list.append(str(uuid.UUID(s)))
                except ValueError:
                    pass

    r_list: List[str] = []
    if resource_ids:
        for r in resource_ids.split(","):
            s = r.strip()
            if s:
                try:
                    r_list.append(str(uuid.UUID(s)))
                except ValueError:
                    pass

    busy_slots: List[Dict[str, Any]] = []
    if u_list or r_list:
        res_rows = await exec_sql(
            "SELECT public.fn_calendar_availability_batch(%s, %s::timestamptz, %s::timestamptz, %s::uuid[], %s::uuid[]) AS slots;",
            (str(institute_id), start_dt, end_dt, u_list, r_list),
        )
        if res_rows and res_rows[0].get("slots"):
            slots_val = res_rows[0]["slots"]
            if isinstance(slots_val, str):
                slots_val = json.loads(slots_val)
            busy_slots = list(slots_val or [])

    return {"success": True, "target_date": target_date, "busy_slots": _serialize_datetime(busy_slots)}


@router.get("/calendar/summary")
async def get_calendar_summary(user=Depends(get_current_user)):
    """
    Provide aggregated dashboard intelligence counters for desktop sidebar via fn_get_calendar_summary.
    """
    institute_id = user.get("institute_id")
    user_id = user.get("id")

    await ensure_calendar_seed_data(institute_id, user_id)

    rows = await exec_sql(
        "SELECT public.fn_get_calendar_summary(%s::uuid, %s::uuid) as data",
        (institute_id, user_id)
    )
    if rows and rows[0].get("data"):
        return {"success": True, "data": rows[0]["data"]}

    return {
        "success": True,
        "data": {
            "today_count": 0,
            "week_count": 0,
            "categories": {"Meetings": 0, "Tasks": 0, "Events": 0, "Reminders": 0},
            "assigned_to_me": [],
            "pending_invitations": [],
            "timezone": "Asia/Kolkata (IST)"
        }
    }


@router.get("/calendar/resources")
async def list_calendar_resources(user=Depends(get_current_user)):
    """List all available bookable resources across the institution."""
    institute_id = user.get("institute_id")
    await ensure_calendar_seed_data(institute_id, user.get("id"))

    rows = await exec_sql(
        "SELECT * FROM public.calendar_resources WHERE institute_id = %s AND is_active = TRUE ORDER BY type, name ASC",
        (institute_id,)
    )
    return {"success": True, "data": _serialize_datetime(rows)}


@router.post("/calendar/resources")
async def create_calendar_resource(req: ResourceCreateRequest, user=Depends(get_current_user)):
    """Register a new bookable institute resource."""
    institute_id = user.get("institute_id")
    r_id = str(uuid.uuid4())
    sql = """
        INSERT INTO public.calendar_resources (
            id, institute_id, name, code, type, capacity, building, room_number, is_exclusive, is_active, created_at
        ) VALUES (
            %s, %s, %s, %s, %s, %s, %s, %s, %s, TRUE, NOW()
        ) RETURNING *
    """
    rows = await exec_sql(
        sql,
        (r_id, institute_id, req.name, req.code, req.type, req.capacity or 1, req.building, req.room_number, req.is_exclusive or True)
    )
    return {"success": True, "data": _serialize_datetime(rows[0]), "message": f"Resource '{req.name}' created successfully."}


@router.get("/calendar/event-types")
async def list_event_types(user=Depends(get_current_user)):
    """List configured schedule types and badges."""
    rows = await exec_sql("SELECT * FROM public.schedule_event_types ORDER BY name ASC")
    return {"success": True, "data": _serialize_datetime(rows)}


@router.post("/schedules/{schedule_id}/comments")
async def add_schedule_comment(schedule_id: str, req: ScheduleCommentRequest, user=Depends(get_current_user)):
    """Add discussion comment or activity note to schedule via PostgreSQL stored procedure fn_add_schedule_comment."""
    user_id = user.get("id")
    institute_id = user.get("institute_id")
    clean_id = schedule_id.split("_inst_")[0] if "_inst_" in schedule_id else schedule_id

    rows = await exec_sql(
        "SELECT public.fn_add_schedule_comment(%s::uuid, %s::uuid, %s::uuid, %s) as res",
        (institute_id, user_id, clean_id, req.comment_text)
    )
    if rows and rows[0].get("res"):
        res = rows[0]["res"]
        if res.get("success") is True:
            return res
    raise HTTPException(status_code=400, detail="Failed to add comment")


@router.get("/schedules/{schedule_id}/comments")
async def get_schedule_comments(schedule_id: str, user=Depends(get_current_user)):
    """Fetch discussion comments for schedule via PostgreSQL stored procedure fn_get_schedule_comments."""
    institute_id = user.get("institute_id")
    clean_id = schedule_id.split("_inst_")[0] if "_inst_" in schedule_id else schedule_id

    rows = await exec_sql(
        "SELECT public.fn_get_schedule_comments(%s::uuid, %s::uuid) as res",
        (institute_id, clean_id)
    )
    if rows and rows[0].get("res"):
        return rows[0]["res"]
    return {"success": True, "data": []}


@router.get("/schedules/{schedule_id}/history")
async def get_schedule_history(schedule_id: str, user=Depends(get_current_user)):
    """Retrieve schedule revision audit log and field diff history."""
    rows = await exec_sql(
        """
        SELECT sr.*, prof.full_name, prof.email, prof.role
        FROM public.schedule_revisions sr
        LEFT JOIN public.profiles prof ON prof.id = sr.changed_by
        WHERE sr.schedule_id = %s
        ORDER BY sr.version DESC
        """,
        (schedule_id,)
    )
    return {"success": True, "data": _serialize_datetime(rows)}


@router.get("/calendar/export")
async def export_calendar(
    format: str = Query("ics", description="Export format: ics or csv"),
    calendar_id: Optional[str] = Query(None),
    user=Depends(get_current_user)
):
    """Export calendar events to standard iCalendar (.ics) or CSV format."""
    institute_id = user.get("institute_id")
    conditions = ["institute_id = %s", "deleted_at IS NULL"]
    params = [institute_id]
    if calendar_id:
        conditions.append("calendar_id = %s")
        params.append(calendar_id)

    rows = await exec_sql(
        f"SELECT * FROM public.schedules WHERE {' AND '.join(conditions)} ORDER BY start_time ASC",
        tuple(params)
    )

    if format == "csv":
        import csv
        import io
        output = io.StringIO()
        writer = csv.writer(output)
        writer.writerow(["Title", "Type", "Category", "Start Time", "End Time", "Location", "Virtual Link", "Status"])
        for r in rows:
            writer.writerow([
                r.get("title"), r.get("schedule_type"), r.get("category"),
                r.get("start_time"), r.get("end_time"), r.get("location_name") or r.get("room"),
                r.get("virtual_meeting_url"), r.get("status")
            ])
        return Response(
            content=output.getvalue(),
            media_type="text/csv",
            headers={"Content-Disposition": "attachment; filename=edushamiit_calendar.csv"}
        )
    else:
        # Generate iCalendar (.ics)
        lines = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//EduSHAMIIT ERP//Universal Calendar//EN",
            "CALSCALE:GREGORIAN",
            "METHOD:PUBLISH"
        ]
        for r in rows:
            st = str(r.get("start_time")).replace("-", "").replace(":", "").replace(" ", "T")[:15] + "Z"
            et = str(r.get("end_time")).replace("-", "").replace(":", "").replace(" ", "T")[:15] + "Z"
            lines.extend([
                "BEGIN:VEVENT",
                f"UID:{r.get('id')}@edushamiit.com",
                f"DTSTAMP:{datetime.utcnow().strftime('%Y%m%dT%H%M%SZ')}",
                f"DTSTART:{st}",
                f"DTEND:{et}",
                f"SUMMARY:{r.get('title', '')}",
                f"DESCRIPTION:{r.get('description', '')}",
                f"LOCATION:{r.get('location_name', '') or r.get('room', '')}",
                f"STATUS:{str(r.get('status', 'CONFIRMED')).upper()}",
                "END:VEVENT"
            ])
        lines.append("END:VCALENDAR")
        return Response(
            content="\r\n".join(lines),
            media_type="text/calendar",
            headers={"Content-Disposition": "attachment; filename=edushamiit_calendar.ics"}
        )


@router.get("/transport-routes")
async def get_assignable_transport_routes(user=Depends(get_current_user)):
    """
    Fetch active transport routes that have BOTH a vehicle (bus) and a driver assigned.
    Returns route details, assigned vehicle number, driver profile and stops count.
    """
    institute_id = user.get("institute_id")
    params = []
    where_conds = [
        "tr.vehicle_id IS NOT NULL",
        "tr.driver_id IS NOT NULL"
    ]
    if institute_id:
        where_conds.append("(tr.institute_id = %s OR tr.institute_id IS NULL)")
        params.append(institute_id)

    where_clause = " AND ".join(where_conds)

    sql = f"""
        SELECT tr.id, tr.route_name, tr.route_code, tr.start_time, tr.end_time, tr.status,
               tr.vehicle_id, tr.driver_id, tr.institute_id,
               v.bus_number, v.registration_no,
               COALESCE(dp.full_name, d.driver_code, v.driver_name) AS driver_name,
               COALESCE(dp.phone, v.driver_phone) AS driver_phone,
               d.profile_id AS driver_profile_id,
               (
                   SELECT COUNT(*) 
                   FROM public.transport_route_stops trs 
                   WHERE trs.route_id = tr.id
               ) AS stops_count
        FROM public.transport_routes tr
        INNER JOIN public.vehicles v ON v.id = tr.vehicle_id
        INNER JOIN public.drivers d ON d.id = tr.driver_id
        LEFT JOIN public.profiles dp ON dp.id = d.profile_id
        WHERE {where_clause}
        ORDER BY tr.route_name ASC
    """
    rows = await exec_sql(sql, tuple(params))
    return {"success": True, "count": len(rows), "data": _serialize_datetime(rows)}


class ScheduleDecisionRequest(BaseModel):
    decision: str = Field(..., pattern="^(approve|reject)$")
    reason: Optional[str] = None


@router.post("/schedules/{schedule_id}/decision")
async def decide_schedule_approval(
    schedule_id: str,
    body: ScheduleDecisionRequest,
    user=Depends(get_current_user),
):
    """Approve or reject a calendar schedule requiring administrative approval."""
    from app.services.db_pool import call_sp
    institute_id = user.get("institute_id")
    user_id = user.get("id")
    role = str(user.get("role") or "").lower()
    if not (user.get("is_company_owner") or user.get("is_partner_owner") or role in ("super_admin", "platform_owner", "admin", "director", "principal", "manager", "hr", "hr_manager")):
        raise HTTPException(status_code=403, detail="Administrator privileges required to decide calendar schedule requests.")
    if body.decision == "reject" and not (body.reason or "").strip():
        raise HTTPException(status_code=400, detail="Rejection reason is mandatory when rejecting a schedule.")

    res = await call_sp(
        "fn_calendar_decide_schedule",
        "%s::UUID, %s, %s::UUID, %s, %s::BOOLEAN",
        (schedule_id, body.decision, user_id, body.reason, bool(user.get("is_company_owner"))),
    ) or {}
    if not res.get("success"):
        raise HTTPException(status_code=int(res.get("status_code") or 400), detail=res.get("error") or "Failed to process schedule decision.")

    new_status = str(res.get("status") or ("scheduled" if body.decision == "approve" else "rejected"))
    if res.get("created_by") and str(res["created_by"]) != str(user_id):
        try:
            from app.services.notification_hub import emit_notification
            is_plat = bool(user.get("is_company_owner") or user.get("is_platform_owner") or str(user.get("portal_scope") or "").lower() == "platform")
            scope_prefix = "/platform/calendar" if is_plat else "/admin/calendar"
            await emit_notification(
                title=f"Schedule {'Approved' if body.decision == 'approve' else 'Rejected'}: {res.get('title')}",
                message=body.reason or f"Your schedule request '{res.get('title')}' was {new_status}.",
                notif_type="calendar_schedule",
                category="Calendar",
                priority="high" if body.decision == "reject" else "normal",
                institute_id=str(res.get("institute_id") or institute_id or "") or None,
                user_id=str(res["created_by"]),
                reference_id=schedule_id,
                reference_type="schedule",
                action_url=f"{scope_prefix}?event_id={schedule_id}",
                portal_scope="platform" if is_plat else "admin",
                actor_id=user_id,
                actor_name=user.get("full_name"),
            )
        except Exception:
            pass
    return {"success": True, "schedule_id": schedule_id, "status": new_status}


@router.get("/calendar/bootstrap")
async def get_calendar_bootstrap(
    start_date: Optional[str] = Query(None),
    end_date: Optional[str] = Query(None),
    calendar_id: Optional[str] = Query(None),
    schedule_type: Optional[str] = Query(None),
    category: Optional[str] = Query(None),
    status: Optional[str] = Query(None),
    assigned_to_me: Optional[bool] = Query(False),
    created_by_me: Optional[bool] = Query(False),
    search: Optional[str] = Query(None),
    limit: int = Query(500, ge=1, le=1000),
    user=Depends(get_current_user),
):
    """Unified 1-call Calendar bootstrap: calendars, categories, schedules, summary & resources."""
    institute_id = user.get("institute_id")
    user_id = user.get("id")
    if not institute_id:
        raise HTTPException(status_code=400, detail="Tenant institute_id is required")

    await ensure_calendar_seed_data(institute_id, user_id)

    cals_t = list_calendars(user=user)
    cats_t = list_schedule_categories(type="schedule", user=user)
    sched_t = get_schedules(
        start_date=start_date,
        end_date=end_date,
        calendar_id=calendar_id,
        schedule_type=schedule_type,
        category=category,
        status=status,
        assigned_to_me=bool(assigned_to_me),
        created_by_me=bool(created_by_me),
        search=search,
        limit=limit,
        user=user,
    )
    sum_t = get_calendar_summary(user=user)
    res_t = list_calendar_resources(user=user)

    cals_r, cats_r, sched_r, sum_r, res_r = await asyncio.gather(
        cals_t, cats_t, sched_t, sum_t, res_t, return_exceptions=True
    )
    return {
        "success": True,
        "data": {
            "calendars": cals_r.get("data", []) if isinstance(cals_r, dict) else [],
            "categories": cats_r.get("data", []) if isinstance(cats_r, dict) else [],
            "schedules": sched_r.get("data", []) if isinstance(sched_r, dict) else [],
            "summary": sum_r.get("data", {}) if isinstance(sum_r, dict) else {},
            "resources": res_r.get("data", []) if isinstance(res_r, dict) else [],
        },
    }


