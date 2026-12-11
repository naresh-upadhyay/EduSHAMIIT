import json
import logging
import re
import sys
import uuid
from datetime import date, datetime, timedelta, timezone

from fastapi.routing import APIRoute
from fastapi.testclient import TestClient

logging.getLogger("httpx").setLevel(logging.WARNING)
logging.getLogger("httpcore").setLevel(logging.WARNING)
logging.getLogger("uvicorn").setLevel(logging.WARNING)

import app.middleware.auth as _auth_mod
from app.core import platform_security as _psec
from app.main import app
from app.services.db_pool import exec_sql_sync


def pick_user(roles, fallback_role):
    placeholders = ",".join(f"'{r}'" for r in roles)
    rows = exec_sql_sync(
        f"""
        SELECT p.id::text AS id, p.institute_id::text AS institute_id,
               COALESCE(p.email, '{fallback_role}@edushamiit.local') AS email,
               LOWER(COALESCE(p.role, '{fallback_role}')) AS role,
               COALESCE(p.full_name, 'Test User') AS full_name
        FROM public.profiles p
        WHERE p.institute_id IS NOT NULL
          AND LOWER(COALESCE(p.role, '')) IN ({placeholders})
        ORDER BY p.created_at ASC, p.id ASC
        LIMIT 1
        """
    )
    if rows:
        return dict(rows[0])
    rows = exec_sql_sync(
        """
        SELECT p.id::text AS id, p.institute_id::text AS institute_id,
               COALESCE(p.email, 'user@edushamiit.local') AS email,
               LOWER(COALESCE(p.role, 'admin')) AS role,
               COALESCE(p.full_name, 'Test User') AS full_name
        FROM public.profiles p
        WHERE p.institute_id IS NOT NULL
        LIMIT 1
        """
    )
    r = dict(rows[0])
    r["role"] = fallback_role
    return r


USERS = {
    "super_admin": pick_user(["super_admin", "platform_owner", "admin"], "super_admin"),
    "teacher": pick_user(["teacher", "faculty"], "teacher"),
    "student": pick_user(["student"], "student"),
}
ACTIVE_ROLE = "super_admin"


def active_user():
    u = dict(USERS[ACTIVE_ROLE])
    u["permissions"] = ["*"]
    u["is_platform_admin"] = ACTIVE_ROLE == "super_admin"
    u["is_system_root"] = ACTIVE_ROLE == "super_admin"
    return u


async def fake_current_user_optional(request=None):
    return active_user()


_auth_mod.get_current_user_optional = fake_current_user_optional
try:
    import app.api.payment_bridge as _pb_mod
    _pb_mod.get_current_user_optional = fake_current_user_optional
except Exception:
    pass
try:
    import app.api.sms_gateway as _sms_mod
    _sms_mod.get_current_user_optional = fake_current_user_optional
except Exception:
    pass

app.dependency_overrides[_psec.get_platform_user] = active_user

seen_deps = set()


def override_dependant(dependant):
    for d in getattr(dependant, "dependencies", []):
        fn = getattr(d, "call", None)
        if fn and fn not in seen_deps:
            seen_deps.add(fn)
            name = getattr(fn, "__name__", "")
            qual = f"{getattr(fn, '__module__', '')}.{name}"
            if (
                "get_current_user" in name
                or "get_platform_user" in name
                or "require_platform" in name
                or "require_perm" in name
                or "permission" in name.lower()
                or "current_user" in name
                or "require_admin" in name
                or "require_role" in name
                or "require_student" in name
                or "require_teacher" in name
                or "require_institute_id" in name
                or "_get_institute_id" in name
                or ("platform" in qual and ("_dep" in name or "_checker" in name or "require" in name))
            ):
                if "require_institute_id" in name or "_get_institute_id" in name:
                    app.dependency_overrides[fn] = lambda: USERS[ACTIVE_ROLE]["institute_id"]
                else:
                    app.dependency_overrides[fn] = active_user
        override_dependant(d)


for route in app.routes:
    if hasattr(route, "dependant"):
        override_dependant(route.dependant)

client = TestClient(app, raise_server_exceptions=False)
INSTITUTE_ID = USERS["super_admin"]["institute_id"]
ADMIN_ID = USERS["super_admin"]["id"]
TEACHER_ID = USERS["teacher"]["id"]
STUDENT_ID = USERS["student"]["id"]


def hdrs():
    return {"X-Institute-ID": INSTITUTE_ID}


def qscalar(sql):
    try:
        rows = exec_sql_sync(sql)
        if rows:
            return list(rows[0].values())[0]
    except Exception:
        pass
    return None


CTX = {
    "institute_id": INSTITUTE_ID,
    "admin_id": ADMIN_ID,
    "teacher_id": TEACHER_ID,
    "student_id": STUDENT_ID,
    "class_id": qscalar(f"SELECT id::text FROM public.academic_classes WHERE institute_id = '{INSTITUTE_ID}'::uuid LIMIT 1"),
    "section_id": qscalar(f"SELECT id::text FROM public.academic_sections WHERE institute_id = '{INSTITUTE_ID}'::uuid LIMIT 1"),
    "subject_id": qscalar(f"SELECT id::text FROM public.academic_subjects WHERE institute_id = '{INSTITUTE_ID}'::uuid LIMIT 1"),
    "hostel_room_id": qscalar(f"SELECT id::text FROM public.hostel_rooms WHERE institute_id = '{INSTITUTE_ID}'::uuid LIMIT 1"),
    "campus_room_id": qscalar(f"SELECT id::text FROM public.rooms WHERE institute_id = '{INSTITUTE_ID}'::uuid LIMIT 1"),
    "leave_policy_code": qscalar(f"SELECT COALESCE(leave_code, leave_name) FROM public.leave_policies WHERE institute_id = '{INSTITUTE_ID}'::uuid AND is_active = TRUE LIMIT 1"),
    "work_board_id": qscalar(f"SELECT id::text FROM public.work_boards WHERE institute_id = '{INSTITUTE_ID}'::uuid LIMIT 1"),
    "live_class_id": qscalar(f"SELECT id::text FROM public.live_classes WHERE institute_id = '{INSTITUTE_ID}'::uuid LIMIT 1"),
}
print("CTX resolved:", {k: (v[:8] if isinstance(v, str) else v) for k, v in CTX.items()})

# ---------------------------------------------------------------------------
# SECTION 1: FULL STATIC GET SWEEP
# ---------------------------------------------------------------------------
unique_gets = {}
for r in app.routes:
    if isinstance(r, APIRoute) and "GET" in r.methods:
        p = r.path
        if "{" in p:
            continue
        if any(skip in p for skip in ["/stream", "/ws", "/sse", "/events/stream", "/download-file", "/export/"]):
            continue
        key = f"{r.endpoint.__module__}.{r.endpoint.__name__}"
        if key not in unique_gets or ("/v1/" in p and "/v1/v1/" not in p and "/v1/" not in unique_gets[key].path):
            unique_gets[key] = r

get_ok = 0
get_5xx = []
get_4xx = []
for key, r in sorted(unique_gets.items(), key=lambda kv: kv[1].path):
    p = r.path
    if p.startswith("/api/student") or p.startswith("/api/v1/student"):
        ACTIVE_ROLE = "student"
    elif p.startswith("/api/teacher") or p.startswith("/api/v1/teacher"):
        ACTIVE_ROLE = "teacher"
    else:
        ACTIVE_ROLE = "super_admin"
    resp = client.get(p, headers=hdrs())
    if resp.status_code < 400:
        get_ok += 1
    elif resp.status_code >= 500:
        get_5xx.append((resp.status_code, p, key, resp.text[:220]))
    elif resp.status_code != 422:
        get_4xx.append((resp.status_code, p, key, resp.text[:220]))

ACTIVE_ROLE = "super_admin"
print(f"\n[SECTION 1] Static GET Sweep -> OK={get_ok}, 5xx={len(get_5xx)}, Non-422-4xx={len(get_4xx)}")
for code, p, key, msg in get_5xx:
    print(f"  [5xx:{code}] {p} ({key}) -> {msg}")
for code, p, key, msg in get_4xx:
    print(f"  [{code}] {p} ({key}) -> {msg}")

# ---------------------------------------------------------------------------
# SECTION 2: CLIENT-FLAGGED ENDPOINT PROBE (no 404/405 allowed!)
# ---------------------------------------------------------------------------
sample_course_id = qscalar(f"SELECT id::text FROM public.courses WHERE institute_id = '{INSTITUTE_ID}'::uuid LIMIT 1") or str(uuid.uuid4())
sample_rec_id = qscalar(f"SELECT id::text FROM public.live_class_recordings WHERE institute_id = '{INSTITUTE_ID}'::uuid LIMIT 1") or str(uuid.uuid4())
sample_lc_id = CTX["live_class_id"] or str(uuid.uuid4())

client_probes = [
    ("GET", "/api/admin/institutes/infra/containers/edushamiit-api/logs", "super_admin", None),
    ("GET", "/api/calendars", "super_admin", None),
    ("GET", f"/api/hostel/gate-pass/{uuid.uuid4()}", "super_admin", None),
    ("GET", "/api/documents/users/search?q=a", "super_admin", None),
    ("GET", f"/api/student/courses/{sample_course_id}", "student", None),
    ("GET", f"/api/student/live-classes/recordings/{sample_rec_id}", "student", None),
    ("GET", "/api/teacher/profile", "teacher", None),
    ("PATCH", "/api/teacher/profile", "teacher", {"bio": "Updated by E2E"}),
    ("GET", "/api/v1/devices/import-export/operations", "super_admin", None),
    ("GET", "/api/v1/devices/import-export/overview", "super_admin", None),
    ("POST", f"/api/admin/institutes/infra/alerts/{uuid.uuid4()}/ack", "super_admin", {}),
    ("POST", f"/api/hr/documents/{uuid.uuid4()}/archive", "super_admin", {}),
    ("POST", "/api/platform/data-storage/backups", "super_admin", {"scope": "single_institute", "institute_id": INSTITUTE_ID, "backup_type": "manual"}),
    ("POST", f"/api/student/courses/{sample_course_id}/start", "student", {}),
    ("POST", "/api/v1/devices/health-diagnostics/reboot", "super_admin", {"device_id": str(uuid.uuid4())}),
    ("POST", "/api/v1/devices/health-diagnostics/run-diagnostic", "super_admin", {"device_id": str(uuid.uuid4())}),
    ("POST", "/api/v1/devices/health-diagnostics/update-firmware", "super_admin", {"device_id": str(uuid.uuid4()), "target_version": "v2.5.0"}),
    ("POST", "/api/v1/maintenance/plans/generate-due", "super_admin", {}),
    ("POST", "/api/v1/payment-management/student-fees/schedules/batch-from-cohort", "super_admin", {"target_class": "__E2E_NONE__", "academic_year": "2026-27"}),
]
s2_404 = []
print("\n[SECTION 2] Client-Flagged Endpoint Probes:")
for m, p, role, body in client_probes:
    ACTIVE_ROLE = role
    if m == "GET":
        resp = client.get(p, headers=hdrs())
    elif m == "POST":
        resp = client.post(p, json=body, headers=hdrs())
    elif m == "PATCH":
        resp = client.patch(p, json=body, headers=hdrs())
    # Note: 404 only counts as missing route if FastAPI returned default {"detail":"Not Found"}
    is_missing_route = (resp.status_code == 405) or (resp.status_code == 404 and resp.text.strip() == '{"detail":"Not Found"}') or resp.status_code >= 500
    status_tag = "FAIL" if is_missing_route else "OK"
    if is_missing_route:
        s2_404.append((m, p, resp.status_code, resp.text[:160]))
    print(f"  {status_tag:4s} {m:6s} {p} -> {resp.status_code} {resp.text[:110]}")

# ---------------------------------------------------------------------------
# SECTION 3: FULL DOMAIN CRUD LIFECYCLE TESTS (C -> R -> U -> D -> VERIFY)
# ---------------------------------------------------------------------------
ACTIVE_ROLE = "super_admin"
crud_passed = []
crud_failed = []


def find_id(data):
    if isinstance(data, dict):
        for k in ("id", "structure_id", "visit_id", "sprint_id", "record_id", "item_id", "uuid", "role_id", "secret_id", "category_id", "vehicle_id", "driver_id", "route_id", "stop_id", "doc_id", "book_id", "member_id", "building_id", "room_id", "section_id", "subject_id", "exam_id", "question_id", "job_id", "program_id", "budget_id", "voucher_id", "ticket_id", "notice_id", "team_id", "folder_id", "rule_id", "reward_id", "space_id", "group_id", "plan_id", "scheme_id", "inspection_id", "request_id", "leave_id", "session_id", "whiteboard_id", "theme_id", "parser_id", "department_id", "template_id", "calendar_id", "schedule_id", "lookup_id", "asset_id", "equipment_id", "booking_id"):
            val = data.get(k)
            if isinstance(val, str) and len(val) >= 4:
                return val
        for wrap in ("data", "item", "record", "result", "created", "profile", "category", "vehicle", "driver", "route", "stop", "book", "member", "building", "exam", "job", "program", "ticket", "notice", "folder", "rule", "reward", "space", "group", "sprint", "team", "booking"):
            sub = data.get(wrap)
            if isinstance(sub, dict):
                v = find_id(sub)
                if v:
                    return v
            elif isinstance(sub, list) and sub and isinstance(sub[0], dict):
                v = find_id(sub[0])
                if v:
                    return v
    elif isinstance(data, list) and data and isinstance(data[0], dict):
        return find_id(data[0])
    return None


def test_crud(name, create_path, create_payload, list_path=None, update_method="PUT", update_path_tpl=None, update_payload=None, delete_path_tpl=None, role="super_admin", read_path_tpl=None, allow_no_update=False):
    global ACTIVE_ROLE
    ACTIVE_ROLE = role
    rid = None
    try:
        r_c = client.post(create_path, json=create_payload, headers=hdrs())
        if r_c.status_code >= 400:
            crud_failed.append((name, "CREATE", r_c.status_code, create_path, r_c.text[:220]))
            return None
        try:
            jc = r_c.json()
        except Exception:
            jc = {}
        rid = find_id(jc)
        if not rid and list_path:
            r_l0 = client.get(list_path, headers=hdrs())
            if r_l0.status_code < 400:
                jl0 = r_l0.json()
                marker = create_payload.get("name") or create_payload.get("title") or create_payload.get("code") or create_payload.get("category_code") or create_payload.get("bus_number") or create_payload.get("job_title")
                def scan_marker(obj):
                    if isinstance(obj, dict):
                        s = json.dumps(obj, default=str)
                        if marker and marker in s and ("id" in obj or "category_code" in obj or "name" in obj):
                            return find_id(obj) or obj.get("name")
                        for v in obj.values():
                            res = scan_marker(v)
                            if res:
                                return res
                    elif isinstance(obj, list):
                        for it in obj:
                            res = scan_marker(it)
                            if res:
                                return res
                    return None
                rid = scan_marker(jl0)
        if not rid:
            crud_failed.append((name, "CREATE_ID", r_c.status_code, create_path, f"No ID in response: {r_c.text[:160]}"))
            return None

        if list_path:
            r_r = client.get(list_path, headers=hdrs())
            if r_r.status_code >= 400:
                crud_failed.append((name, "READ_LIST", r_r.status_code, list_path, r_r.text[:200]))
                return rid
        if read_path_tpl:
            rp = read_path_tpl.format(id=rid)
            r_ri = client.get(rp, headers=hdrs())
            if r_ri.status_code >= 400:
                crud_failed.append((name, "READ_ITEM", r_ri.status_code, rp, r_ri.text[:200]))
                return rid

        if not allow_no_update and update_payload is not None:
            up_path = (update_path_tpl or f"{create_path.rstrip('/')}/{{id}}").format(id=rid)
            fn = getattr(client, update_method.lower())
            r_u = fn(up_path, json=update_payload, headers=hdrs())
            if r_u.status_code >= 400:
                crud_failed.append((name, f"UPDATE({update_method})", r_u.status_code, up_path, r_u.text[:220]))
                return rid

        if delete_path_tpl != "NONE":
            dp = (delete_path_tpl or f"{create_path.rstrip('/')}/{{id}}").format(id=rid)
            r_d = client.delete(dp, headers=hdrs())
            if r_d.status_code >= 400:
                crud_failed.append((name, "DELETE", r_d.status_code, dp, r_d.text[:220]))
                return rid

        crud_passed.append((name, rid))
        return rid
    except Exception as ex:
        crud_failed.append((name, "EXCEPTION", 0, create_path, repr(ex)))
        return rid
    finally:
        if rid and delete_path_tpl != "NONE":
            try:
                dp = (delete_path_tpl or f"{create_path.rstrip('/')}/{{id}}").format(id=rid)
                client.delete(dp, headers=hdrs())
            except Exception:
                pass


tag = uuid.uuid4().hex[:6].upper()
today_s = date.today().isoformat()
next_week_s = (date.today() + timedelta(days=7)).isoformat()
next_year_s = (date.today() + timedelta(days=365)).isoformat()
now_iso = datetime.now(timezone.utc).isoformat()
end_iso = (datetime.now(timezone.utc) + timedelta(hours=2)).isoformat()

# --- 1. PLATFORM & SUPERADMIN ---
test_crud("Platform.Announcements", "/api/platform/announcements",
          {"title": f"E2E Plat Ann {tag}", "body": "Announcement Body", "category": "general", "priority": "normal"},
          "/api/platform/announcements", "PUT", None, {"title": f"E2E Plat Ann {tag} U", "body": "Body2"})

test_crud("Platform.Calendar", "/api/platform/calendar",
          {"title": f"E2E Plat Ev {tag}", "event_type": "operations", "start_at": now_iso, "end_at": end_iso, "description": "E2E"},
          "/api/platform/calendar", "PUT", None, {"title": f"E2E Plat Ev {tag} U", "event_type": "operations", "start_at": now_iso, "end_at": end_iso})

test_crud("Platform.VaultSecrets", "/api/platform/vault/secrets",
          {"secret_name": f"E2E_SEC_{tag}", "secret_value": "val123", "environment": "development", "description": "E2E"},
          "/api/platform/vault/secrets", "PUT", None, {"secret_name": f"E2E_SEC_{tag}", "secret_value": "val456", "description": "Updated"})

test_crud("Platform.Work", "/api/platform/work",
          {"title": f"E2E Plat Work {tag}", "category": "task", "priority": "medium", "status": "todo"},
          "/api/platform/work", "PUT", None, {"title": f"E2E Plat Work {tag} U", "status": "in_progress"})

test_crud("Platform.ModuleCategories", "/api/platform/modules/categories",
          {"name": f"E2E_CAT_{tag}", "description": "E2E Cat", "status": "active"},
          "/api/platform/modules/categories", "PUT", None, {"name": f"E2E_CAT_{tag}", "description": "E2E Cat U", "status": "active"})

test_crud("Platform.SubscriptionPlans", "/api/platform/subscriptions/plans",
          {"name": f"E2E Plan {tag}", "code": f"E2E_{tag}", "price_per_month": 999, "price_per_year": 9999, "is_active": True},
          "/api/platform/subscriptions", "PATCH", "/api/platform/subscriptions/plans/{id}/status",
          {"is_active": False})

test_crud("Admin.Announcements", "/api/admin/announcements",
          {"title": f"E2E Adm Ann {tag}", "description": "Body", "audience": ["all"], "institute_id": INSTITUTE_ID, "priority": "normal"},
          "/api/admin/announcements", "PUT", None, {"title": f"E2E Adm Ann {tag} U", "audience": ["all"]})

test_crud("Admin.SystemAlerts", "/api/admin/system-alerts",
          {"title": f"E2E Alert {tag}", "description": "Test alert", "category": "system", "priority": "normal", "institute_id": INSTITUTE_ID},
          "/api/admin/system-alerts", "PUT", None, {"title": f"E2E Alert {tag} U", "status": "resolved"})

test_crud("Admin.Roles", "/api/admin/institutes/roles",
          {"name": f"e2e_role_{tag}", "display_name": f"E2E Role {tag}", "code": f"E2E_ROLE_{tag}", "description": "Test role"},
          "/api/admin/institutes/roles", "PUT", None, {"display_name": f"E2E Role {tag} U", "description": "Updated"})

test_crud("Admin.VaultSecrets", "/api/admin/vault/secrets",
          {"name": f"E2E_ADM_SEC_{tag}", "value": "secret1", "description": "Test secret", "institute_id": INSTITUTE_ID},
          "/api/admin/vault/secrets", "PUT", None, {"name": f"E2E_ADM_SEC_{tag}", "value": "secret2", "description": "Updated"})

# --- 2. TRANSPORT & FLEET ---
cat_id = test_crud("Transport.Categories", "/api/transport/categories",
                   {"name": f"E2E Cat {tag}", "category_code": f"EC{tag}", "description": "Test Cat", "fuel_type": "Diesel", "transmission": "Manual", "capacity": 40, "luggage_capacity": "200 L", "status": "active", "institute_id": INSTITUTE_ID},
                   "/api/transport/categories", "PUT", None, {"name": f"E2E Cat {tag} U", "capacity": 45, "status": "active"}, delete_path_tpl="NONE")

veh_id = test_crud("Transport.Vehicles", "/api/transport/vehicles",
                   {"bus_number": f"E2E-{tag}", "registration_no": f"E2E-REG-{tag}", "vehicle_type": "Bus", "category_id": cat_id, "capacity": 40, "fuel_type": "Diesel", "status": "active", "live_status": "offline", "institute_id": INSTITUTE_ID},
                   "/api/transport/vehicles", "PUT", None, {"status": "inactive", "capacity": 42}, delete_path_tpl="NONE")

if veh_id:
    test_crud("Transport.Documents", "/api/transport/documents",
              {"vehicle_id": veh_id, "document_type": "Insurance", "document_name": f"E2E Doc {tag}", "document_no": f"DOC-{tag}", "issued_date": today_s, "expiry_date": next_year_s, "status": "Valid", "institute_id": INSTITUTE_ID},
              "/api/transport/documents", "PUT", None, {"document_name": f"E2E Doc {tag} U", "status": "Valid"})

rand_digits = str(int(tag, 16) % 90000000 + 10000000)
drv_id = test_crud("Transport.Drivers", "/api/transport/drivers",
                   {"driver_code": f"EDRV-{tag}", "name": "Mohan Kumar", "phone": f"98{rand_digits}", "license_no": f"ELIC-{tag}", "license_type": "HMV", "status": "Active", "experience_years": 5, "institute_id": INSTITUTE_ID},
                   "/api/transport/drivers", "PUT", None, {"name": "Mohan Kumar U", "experience_years": 6}, delete_path_tpl="NONE")

if drv_id:
    test_crud("Transport.DriverDocs", "/api/transport/drivers/documents",
              {"driver_id": drv_id, "document_type": "License", "document_no": f"DL-{tag}", "issued_date": today_s, "expiry_date": next_year_s, "issuing_authority": "RTO", "status": "Verified", "institute_id": INSTITUTE_ID},
              "/api/transport/drivers/documents", "PUT", None, {"issuing_authority": "RTO Noida"})
    test_crud("Transport.DriverPerf", "/api/transport/drivers/performance",
              {"driver_id": drv_id, "vehicle_id": veh_id, "attendance_score": 4.5, "safety_score": 4.6, "route_adherence_score": 4.7, "vehicle_care_score": 4.5, "feedback_score": 4.8, "trips_completed": 10, "status": "Excellent", "institute_id": INSTITUTE_ID},
              "/api/transport/drivers/performance", "PUT", None, {"trips_completed": 12, "safety_score": 4.8})
    test_crud("Transport.DriverTraining", "/api/transport/drivers/training",
              {"driver_id": drv_id, "training_program": f"Safety {tag}", "training_type": "Safety", "provider": "Academy", "start_date": today_s, "end_date": next_week_s, "status": "Scheduled", "institute_id": INSTITUTE_ID},
              "/api/transport/drivers/training", "PUT", None, {"status": "Completed"})
    test_crud("Transport.DriverViolations", "/api/transport/drivers/violations",
              {"driver_id": drv_id, "vehicle_id": veh_id, "violation_type": "Speeding", "date_time": now_iso, "location": "Sector 62", "severity": "Low", "status": "Open", "fine_amount": 500, "institute_id": INSTITUTE_ID},
              "/api/transport/drivers/violations", "PUT", None, {"status": "Resolved", "fine_amount": 0})
    client.delete(f"/api/transport/drivers/{drv_id}", headers=hdrs())

route_id = test_crud("Transport.Routes", "/api/transport/routes",
                     {"route_code": f"ERT-{tag}", "route_name": f"E2E Route {tag}", "route_type": "Pickup", "area_zone": "Sector 62", "status": "Active", "distance_km": 12.5, "institute_id": INSTITUTE_ID},
                     "/api/transport/routes", "PUT", None, {"route_name": f"E2E Route {tag} U", "distance_km": 15.0}, delete_path_tpl="NONE")
if route_id:
    test_crud("Transport.Stops", "/api/transport/stops",
              {"route_id": route_id, "stop_name": f"E2E Stop {tag}", "stop_code": f"EST-{tag}", "stop_type": "Pickup", "sequence_order": 1, "latitude": 28.6139, "longitude": 77.2090, "status": "Active", "institute_id": INSTITUTE_ID},
              "/api/transport/stops", "PUT", None, {"stop_name": f"E2E Stop {tag} U"})
    client.delete(f"/api/transport/routes/{route_id}", headers=hdrs())

if veh_id:
    client.delete(f"/api/transport/vehicles/{veh_id}", headers=hdrs())
if cat_id:
    client.delete(f"/api/transport/categories/{cat_id}", headers=hdrs())

# --- 3. CLASSES, ACADEMIC, LEAVE & CALENDAR ---
cls_id = test_crud("Academic.Classes", "/api/classes",
                   {"name": f"E2E Class {tag}", "code": f"EC-{tag}", "stage": "Primary", "academic_year": "2026-27", "status": "Active"},
                   "/api/classes", "PUT", None, {"name": f"E2E Class {tag} U"}, delete_path_tpl="NONE")
if cls_id:
    test_crud("Academic.Sections", "/api/classes/sections",
              {"class_id": cls_id, "name": f"E2E-Sec-{tag}", "code": f"ES-{tag}", "capacity": 35, "status": "Active"},
              "/api/classes/sections/all", "PUT", None, {"capacity": 40})
    client.delete(f"/api/classes/{cls_id}", headers=hdrs())

test_crud("Academic.Rooms", "/api/classes/rooms",
          {"name": f"E2E Room {tag}", "code": f"ERM-{tag}", "type": "Classroom", "capacity": 40, "status": "Active"},
          "/api/classes/rooms", "PUT", None, {"capacity": 45})

test_crud("Academic.Subjects", "/api/classes/subjects",
          {"name": f"E2E Subject {tag}", "code": f"ESUB-{tag}", "type": "Core", "periods_per_week": 5, "status": "Active"},
          "/api/classes/subjects/all", "PUT", None, {"periods_per_week": 6})

cal_id = test_crud("Calendar.Calendars", "/api/calendars",
                   {"name": f"E2E Cal {tag}", "description": "Test Cal", "color": "#6366F1", "type": "academic"},
                   "/api/calendars", "PATCH", None, {"name": f"E2E Cal {tag} U"}, delete_path_tpl="NONE")
if cal_id:
    test_crud("Calendar.Schedules", "/api/schedules",
              {"calendar_id": cal_id, "title": f"E2E Event {tag}", "start_time": now_iso, "end_time": end_iso, "category": "event"},
              "/api/schedules", "PATCH", None, {"title": f"E2E Event {tag} U"})
    client.delete(f"/api/calendars/{cal_id}", headers=hdrs())

test_crud("Lookups.Master", "/api/lookups",
          {"key_code": f"E2E_LKP_{tag}", "key_name": f"E2E Lookup {tag}", "description": "Test lookup"},
          "/api/lookups", "PATCH", None, {"key_name": f"E2E Lookup {tag} U"})

l_pol = CTX["leave_policy_code"] or "Sick Leave"
test_crud("Academic.StudentLeave", "/api/leave",
          {"leave_type": l_pol, "start_date": today_s, "end_date": next_week_s, "reason": f"E2E medical {tag}"},
          "/api/leave", "PATCH", None, {"reason": f"E2E medical {tag} updated"}, role="student")

# --- 4. EXAMS, QUESTION BANK & RESULTS ASSESSMENT ---
test_crud("Exams.QuestionBank", "/api/exams/question-bank",
          {"question_text": f"E2E What is 2+2 ({tag})?", "question_type": "mcq", "subject": "Mathematics", "class_name": "10", "difficulty": "easy", "marks": 1, "options": [{"text": "4", "is_correct": True}, {"text": "5", "is_correct": False}]},
          "/api/exams/question-bank", "PUT", None, {"marks": 2})

test_crud("Exams.Master", "/api/exams",
          {"title": f"E2E Exam {tag}", "subject": "Mathematics", "class": "10A", "exam_type": "offline", "exam_date": today_s, "duration_minutes": 60, "total_marks": 50, "passing_marks": 18, "status": "draft"},
          "/api/exams", "PUT", None, {"title": f"E2E Exam {tag} U", "total_marks": 60})

test_crud("Results.AssessmentTypes", "/api/results-assessment/settings/assessment-types",
          {"type_name": f"E2E Type {tag}", "type_code": f"ETP_{tag}", "default_weightage": 20},
          "/api/results-assessment/filters/options", "POST", "/api/results-assessment/settings/assessment-types", None, allow_no_update=True)

test_crud("Results.GradingSchemes", "/api/results-assessment/settings/grading-schemes",
          {"name": f"E2E Scheme {tag}", "description": "Test grading", "bands": [{"grade": "A", "min_pct": 80, "max_pct": 100}]},
          "/api/results-assessment/settings/grading-schemes", "POST", "/api/results-assessment/settings/grading-schemes",
          {"name": f"E2E Scheme {tag} U", "description": "Updated", "bands": [{"grade": "A", "min_pct": 80, "max_pct": 100}]})

# --- 5. LMS, LIVE CLASSES & WHITEBOARDS ---
lc_id = test_crud("LiveClasses.Sessions", "/api/live-classes/sessions",
                  {"title": f"E2E Live Class {tag}", "subject": "Science", "class_id": CTX["class_id"], "scheduled_start": now_iso, "duration_minutes": 45, "teacher_id": TEACHER_ID},
                  "/api/live-classes/sessions", "PUT", None, {"title": f"E2E Live Class {tag} U"}, role="teacher", delete_path_tpl="NONE")
if lc_id:
    test_crud("Academic.LiveClassComments", f"/api/student/live-classes/{lc_id}/comments",
              {"comment": f"E2E Question {tag}"},
              f"/api/student/live-classes/{lc_id}/comments", "PUT",
              f"/api/student/live-classes/{lc_id}/comments/{{id}}", {"comment": f"E2E Question {tag} U"},
              delete_path_tpl=f"/api/student/live-classes/{lc_id}/comments/{{id}}", role="student")
    ACTIVE_ROLE = "teacher"
    client.delete(f"/api/live-classes/sessions/{lc_id}", headers=hdrs())
    ACTIVE_ROLE = "super_admin"

test_crud("Whiteboards.Master", "/api/whiteboards",
          {"title": f"E2E Board {tag}", "subject": "Physics"},
          "/api/whiteboards", "PATCH", None, {"title": f"E2E Board {tag} U"}, role="teacher")

# --- 6. LIBRARY ---
test_crud("Library.Books", "/api/library/books",
          {"title": f"E2E Book {tag}", "author": "Dr. Tester", "isbn13": f"9780000{tag[:6]}", "total_copies": 2},
          "/api/library/books", "PATCH", None, {"title": f"E2E Book {tag} U"})

_lib_stu_rows = exec_sql_sync(
    """
    SELECT p.id::text AS id
    FROM public.profiles p
    WHERE p.institute_id = %s::uuid
      AND LOWER(COALESCE(p.role, '')) = 'student'
      AND NOT EXISTS (
          SELECT 1 FROM public.library_members lm
          WHERE lm.institute_id = p.institute_id AND lm.profile_id = p.id AND UPPER(COALESCE(lm.status, 'ACTIVE')) = 'ACTIVE'
      )
    ORDER BY p.created_at ASC, p.id ASC
    LIMIT 1;
    """,
    (INSTITUTE_ID,),
)
_lib_profile_id = _lib_stu_rows[0]["id"] if _lib_stu_rows else STUDENT_ID
test_crud("Library.Members", "/api/library/members",
          {"profile_id": _lib_profile_id, "member_code": f"EMEM-{tag}", "membership_type": "student", "max_books_allowed": 5},
          "/api/library/members", "PUT", None, {"max_books_allowed": 7})

# --- 7. HOSTEL & CAMPUS & MAINTENANCE & SAFETY & SPACE & DEVICES ---
test_crud("Hostel.Buildings", "/api/hostel/buildings",
          {"code": f"EHB-{tag}", "name": f"E2E Hostel {tag}", "gender_policy": "boys", "building_type": "dormitory", "total_floors": 3},
          "/api/hostel/structure-tree", "PATCH", None, {"code": f"EHB-{tag}", "name": f"E2E Hostel {tag} U"})

if CTX["hostel_room_id"]:
    test_crud("Hostel.Equipment", "/api/hostel/equipment",
              {"room_id": CTX["hostel_room_id"], "equipment_name": f"E2E Bed Frame {tag}", "equipment_category": "furniture", "quantity": 10, "status": "available"},
              "/api/hostel/structure-tree", "PATCH", None, {"room_id": CTX["hostel_room_id"], "quantity": 12})

test_crud("Hostel.LeaveOuting", "/api/hostel/leave-outing",
          {"student_id": STUDENT_ID, "request_type": "DAY_OUTING", "reason": f"E2E Outing {tag}", "destination": "City Mall", "start_at": now_iso, "expected_return_at": end_iso},
          "/api/hostel/leave-outing", "PATCH", None, None, allow_no_update=True)

test_crud("Campus.Buildings", "/api/campus/buildings",
          {"name": f"E2E Block {tag}", "code": f"ECB-{tag}", "building_type": "academic", "total_floors": 2},
          "/api/campus/buildings", "PUT", None, {"name": f"E2E Block {tag} U"})

test_crud("Maintenance.Requests", "/api/maintenance/requests",
          {"title": f"E2E Repair {tag}", "request_type": "Electrical", "priority": "medium", "location_display": "Room 101", "description": "Light flicker"},
          "/api/maintenance/requests", "POST", "/api/maintenance/requests/{id}/status", {"new_status": "IN_PROGRESS", "notes": "Assigned"})

test_crud("Safety.Inspections", "/api/safety-compliance/inspections",
          {"title": f"E2E Fire Check {tag}", "category": "Fire Safety", "location_display": "Block A", "scheduled_date": today_s, "inspector_name": "Inspector X"},
          "/api/safety-compliance/inspections", "PUT", None, {"title": f"E2E Fire Check {tag} U", "location_display": "Block B"})

if CTX["campus_room_id"]:
    test_crud("SpaceBooking.Bookings", "/api/space-bookings/book",
              {"room_id": CTX["campus_room_id"], "title": f"E2E Meeting {tag}", "booking_date": today_s, "start_time": "10:00", "end_time": "11:00", "organizer_name": "Admin User", "purpose": "E2E Check"},
              "/api/space-bookings/requests", "PUT", "/api/space-bookings/book/{id}", {"title": f"E2E Meeting {tag} U", "booking_date": today_s, "start_time": "10:00", "end_time": "11:30", "organizer_name": "Admin User"},
              delete_path_tpl="/api/space-bookings/{id}")

test_crud("Devices.Groups", "/api/devices/groups",
          {"name": f"E2E DevGroup {tag}", "code": f"EDG-{tag}", "description": "E2E group", "group_type": "classroom"},
          "/api/devices/groups", "PUT", None, {"name": f"E2E DevGroup {tag} U"})

# --- 8. HR, RECRUITMENT, TRAINING, FINANCE, INVENTORY ---
test_crud("HR.Categories", "/api/hr/categories",
          {"name": f"E2E HR Cat {tag}", "code": f"EHRC-{tag}", "description": "Test cat"},
          "/api/hr/categories", "PUT", None, {"name": f"E2E HR Cat {tag} U"})

test_crud("HR.Templates", "/api/hr/templates",
          {"template_code": f"EHT-{tag}", "template_name": f"E2E Offer {tag}", "template_type": "OFFER_LETTER", "content_html": "<p>Hello</p>"},
          "/api/hr/templates", "PATCH", None, {"template_name": f"E2E Offer {tag} U"})

test_crud("Recruitment.Jobs", "/api/recruitment/jobs",
          {"job_title": f"E2E Math Teacher {tag}", "department": "Mathematics", "employment_type": "Full-Time", "vacancies": 2, "status": "Open"},
          "/api/recruitment/jobs", "PUT", None, {"vacancies": 3})

test_crud("Training.Programs", "/api/training/programs",
          {"title": f"E2E Pedagogy {tag}", "category": "teaching", "duration_hours": 10, "status": "UPCOMING"},
          "/api/training/programs", "PUT", None, {"duration_hours": 12})

test_crud("Finance.Budgets", "/api/finance/budgets",
          {"category": f"E2E Lab Budget {tag}", "department": "Science", "allocated_amount": 50000, "academic_year": "2026-27"},
          "/api/finance/overview", "PUT", None, {"department": "Science", "allocated_amount": 60000})

test_crud("Finance.Vouchers", "/api/finance/vouchers",
          {"title": f"E2E Stationery {tag}", "voucher_type": "expense", "category": "Supplies", "amount": 1200, "voucher_date": today_s},
          "/api/finance/overview", "PUT", None, {"title": f"E2E Stationery {tag} U", "category": "Supplies", "amount": 1500})

test_crud("Payments.FeeStructures", "/api/payment-management/student-fees/fee-structures",
          {"fee_name": f"E2E Tuition {tag}", "fee_type": "Tuition Fee", "amount": 2500, "billing_cycle": "Monthly", "academic_year": "2026-27"},
          "/api/payment-management/student-fees/fee-structures", "PUT", None, {"fee_name": f"E2E Tuition {tag} U", "fee_type": "Tuition Fee", "amount": 2800})

test_crud("Inventory.Items", "/api/inventory/items",
          {"name": f"E2E Projector {tag}", "sku": f"ESKU-{tag}", "category": "Electronics", "quantity": 5, "unit_price": 15000},
          "/api/inventory/items", "PUT", None, {"name": f"E2E Projector {tag} U", "quantity": 7})

# --- 9. TICKETS, CONTACT, NOTICES, WORK MGMT, DOCUMENTS, XP, VISITORS, BRIDGE ---
test_crud("Tickets.Admin", "/api/admin/tickets",
          {"subject": f"E2E Issue {tag}", "description": "Test ticket", "category": "System", "priority": "Medium", "requested_by_id": ADMIN_ID, "institute_id": INSTITUTE_ID},
          "/api/admin/tickets", "PUT", None, {"priority": "High"})

test_crud("Notices.Master", "/api/notices",
          {"title": f"E2E Notice {tag}", "content": "Notice details", "audience": "all", "priority": "normal"},
          "/api/notices", "PUT", None, {"title": f"E2E Notice {tag} U"})

test_crud("Contact.Departments", "/api/contact/admin/departments",
          {"department_code": f"EDP-{tag}", "category_code": f"ECC-{tag}", "subject_label": f"E2E Helpdesk {tag}"},
          "/api/contact/admin/departments", "POST", "/api/contact/admin/departments",
          {"department_code": f"EDP-{tag}", "category_code": f"ECC-{tag}", "subject_label": f"E2E Helpdesk {tag} U"})

test_crud("Contact.Templates", "/api/contact/admin/templates",
          {"template_code": f"ECT-{tag}", "template_name": f"E2E Reply {tag}", "subject": "Re: Query", "body": "Received query."},
          "/api/contact/admin/templates", "PUT", None, {"template_code": f"ECT-{tag}", "template_name": f"E2E Reply {tag} U", "body": "Updated reply."})

test_crud("Work.Teams", "/api/work/teams",
          {"name": f"E2E Squad {tag}", "team_key": f"EQ{tag[:4]}", "department": "IT"},
          "/api/work/teams", "PATCH", None, {"name": f"E2E Squad {tag} U"})

test_crud("Work.Sprints", "/api/work/sprints",
          {"name": f"E2E Sprint {tag}", "goal": "Verify CRUD", "start_date": today_s, "end_date": next_week_s, "board_id": CTX["work_board_id"]},
          "/api/work/sprints", "PATCH", None, {"goal": "Verify CRUD Updated"})

test_crud("Work.Items", "/api/work/items",
          {"title": f"E2E Task {tag}", "description": "Task body", "work_type": "task", "priority": "medium", "status": "todo", "board_id": CTX["work_board_id"]},
          "/api/work/items", "PATCH", None, {"title": f"E2E Task {tag} U", "priority": "high"})

test_crud("Documents.Folders", "/api/documents/folders",
          {"name": f"E2E Folder {tag}", "description": "Temp folder"},
          "/api/documents/folders", "PATCH", None, {"name": f"E2E Folder {tag} U"})

test_crud("XP.Rules", "/api/xp/rules",
          {"rule_code": f"EXR-{tag}", "activity_name": f"E2E Rule {tag}", "xp_amount": 25},
          "/api/xp/rules", "PUT", None, {"activity_name": f"E2E Rule {tag} U", "xp_amount": 35})

test_crud("XP.Rewards", "/api/xp/rewards",
          {"title": f"E2E Badge {tag}", "xp_cost": 100, "description": "Test reward"},
          "/api/xp/rewards", "PUT", None, {"title": f"E2E Badge {tag} U", "xp_cost": 150})

test_crud("Visitors.Visits", "/api/visitors/visits",
          {"full_name": f"E2E Visitor {tag}", "phone": "9876543211", "purpose": "Meeting", "destination": "Admin Office"},
          "/api/visitors/visits", "PATCH", None, {"purpose": "Updated Meeting"}, delete_path_tpl="NONE")

test_crud("PaymentBridge.Parsers", "/api/v1/payment-bridge/custom-parsers",
          {"package_name": f"com.e2e.bank.{tag.lower()}", "app_name": f"E2E Bank {tag}", "rules_json": json.dumps({"pattern": "INR"})},
          "/api/v1/payment-bridge/custom-parsers", "PUT", None, None, allow_no_update=True)

test_crud("Results.StudioThemes", "/api/results-assessment/studio/themes",
          {"name": f"E2E Theme {tag}", "primary_color": "#4F46E5", "accent_color": "#10B981"},
          "/api/results-assessment/studio/themes", "POST", "/api/results-assessment/studio/themes", None, allow_no_update=True)

# --- 10. EXTENDED ERP & ACADEMIC WORKFLOWS ---
test_crud("Payments.ScheduleRules", "/api/payment-management/student-fees/schedules",
          {"rule_name": f"E2E Rule {tag}", "target_type": "CLASS", "target_class": "Class 10", "fee_type": "Tuition Fee", "amount": 1000, "frequency": "MONTHLY", "schedule_day_of_month": 5, "academic_year": "2026-27"},
          "/api/payment-management/student-fees/schedules", "PATCH", "/api/payment-management/student-fees/schedules/{id}/toggle", {})

test_crud("Safety.Incidents", "/api/safety-compliance/incidents",
          {"title": f"E2E Spill {tag}", "category": "Health & First Aid", "severity": "Low", "location_display": "Lab 1", "description": "Minor water spill"},
          "/api/safety-compliance/incidents", "PUT", None, {"title": f"E2E Spill {tag} U", "location_display": "Lab 1", "severity": "Low"})

test_crud("Devices.Profiles", "/api/devices/profiles",
          {"name": f"E2E Profile {tag}", "code": f"EDP-{tag}", "device_type_id": qscalar("SELECT id::text FROM public.device_types LIMIT 1"), "description": "Default config"},
          "/api/devices/profiles", "PUT", None, {"name": f"E2E Profile {tag} U"})

test_crud("Contact.SLAPolicies", "/api/contact/admin/sla-policies",
          {"policy_name": f"E2E SLA {tag}", "priority": "normal", "first_response_minutes": 60, "resolution_minutes": 240},
          "/api/contact/admin/sla-policies", "POST", "/api/contact/admin/sla-policies",
          {"policy_name": f"E2E SLA {tag} U", "priority": "normal", "first_response_minutes": 45, "resolution_minutes": 180})

test_crud("XP.Achievements", "/api/xp/achievements",
          {"name": f"E2E Star {tag}", "description": "Achievement", "category_code": "ACADEMIC"},
          "/api/xp/achievements", "PUT", None, {"name": f"E2E Star {tag} U"})

test_crud("XP.Goals", "/api/xp/goals",
          {"title": f"E2E Goal {tag}", "description": "Learn 10 modules", "category_code": "ACADEMIC"},
          "/api/xp/goals", "PUT", None, {"title": f"E2E Goal {tag} U"})

_hostel_floor_id = qscalar(f"SELECT id::text FROM public.hostel_floors WHERE institute_id = '{INSTITUTE_ID}'::uuid AND deleted_at IS NULL LIMIT 1")
_hostel_bldg_id = qscalar(f"SELECT building_id::text FROM public.hostel_floors WHERE id = '{_hostel_floor_id}'::uuid")
test_crud("Hostel.Rooms", "/api/hostel/rooms",
          {"building_id": _hostel_bldg_id, "floor_id": _hostel_floor_id, "room_number": f"E2ER-{tag}", "room_type": "DOUBLE", "capacity": 2},
          "/api/hostel/structure-tree", "PATCH", None,
          {"building_id": _hostel_bldg_id, "floor_id": _hostel_floor_id, "room_number": f"E2ER-{tag}U", "room_type": "DOUBLE", "capacity": 2})

test_crud("Academic.StudentLibraryReq", "/api/student/library/requests",
          {"title": f"E2E Requested Book {tag}", "author": "Author X", "reason": "Reference"},
          "/api/student/library", "POST", "/api/student/library/requests/{id}/cancel", {}, delete_path_tpl="NONE", role="student")

print(f"\n[SECTION 3] Explicit CRUD Lifecycles -> PASSED={len(crud_passed)}, FAILED={len(crud_failed)}")
for name, phase, status, path, detail in crud_failed:
    print(f"  FAIL [{phase}] {name:30s} ({status}) {path} -> {detail}")

# Teardown any E2E fixtures created without DELETE routes (alerts, announcements, visitor visits, library requests)
exec_sql_sync("DELETE FROM public.notifications WHERE title LIKE %s", ("E2E %",), fetch=False)
exec_sql_sync("DELETE FROM public.visitor_profiles WHERE full_name LIKE %s", ("E2E Visitor%",), fetch=False)
exec_sql_sync("DELETE FROM public.library_requests WHERE title LIKE %s", ("E2E %",), fetch=False)
exec_sql_sync("DELETE FROM public.device_profiles WHERE name LIKE %s", ("E2E %",), fetch=False)
exec_sql_sync("DELETE FROM public.ra_assessment_type_configs WHERE type_code LIKE %s", ("ETP_%",), fetch=False)
exec_sql_sync("DELETE FROM public.ra_assessments WHERE title LIKE %s", ("E2E %",), fetch=False)

# ---------------------------------------------------------------------------
# SECTION 4: SECURITY, AUTH & MOCK-REMOVAL REGRESSION ASSERTIONS
# ---------------------------------------------------------------------------
sec_failed = []
sec_passed = 0

def sec_assert(label, cond, detail=""):
    global sec_passed
    if cond:
        sec_passed += 1
        print(f"  OK   {label}")
    else:
        sec_failed.append((label, detail))
        print(f"  FAIL {label} -> {detail}")

print("\n[SECTION 4] Security, Auth & Anti-Mock Regression Checks:")
import base64
# 1. Forged unsigned JWT (alg=none) rejected on payment-bridge/user-profile
hdr_b64 = base64.urlsafe_b64encode(b'{"alg":"none","typ":"JWT"}').decode().rstrip("=")
pay_b64 = base64.urlsafe_b64encode(b'{"sub":"00000000-0000-0000-0000-000000000001"}').decode().rstrip("=")
forged_jwt = f"{hdr_b64}.{pay_b64}."
# Note: restore real auth dependency temporarily? No - test direct resolve with _auth_mod bypass NOT needed if no token sent
# Test unauthenticated request (even with user_id / X-Institute-Id spoofing) when _auth_mod returns None
_orig_opt = _auth_mod.get_current_user_optional
async def _none_user(request=None):
    return None
_auth_mod.get_current_user_optional = _none_user
try:
    import app.api.payment_bridge as _pb_tmp
    import app.api.sms_gateway as _sms_tmp
    _pb_tmp.get_current_user_optional = _none_user
    _sms_tmp.get_current_user_optional = _none_user

    r_pb_prof = client.get("/api/v1/payment-bridge/user-profile?user_id=00000000-0000-0000-0000-000000000001", headers={"Authorization": f"Bearer {forged_jwt}"})
    sec_assert("PaymentBridge blocks unsigned/unauth user-profile", r_pb_prof.status_code == 401, f"got {r_pb_prof.status_code}: {r_pb_prof.text[:120]}")

    r_pb_me = client.get("/api/v1/payment-bridge/devices/me", headers={"X-Institute-ID": INSTITUTE_ID})
    sec_assert("PaymentBridge blocks unauth devices/me spoof", r_pb_me.status_code == 401, f"got {r_pb_me.status_code}: {r_pb_me.text[:120]}")

    r_sms_info = client.get(f"/api/v1/sms-gateway/institute-info?institute_id={INSTITUTE_ID}")
    sec_assert("SMSGateway blocks unauth institute-info spoof", r_sms_info.status_code == 401, f"got {r_sms_info.status_code}: {r_sms_info.text[:120]}")
finally:
    _auth_mod.get_current_user_optional = _orig_opt
    _pb_tmp.get_current_user_optional = _orig_opt
    _sms_tmp.get_current_user_optional = _orig_opt

# 2. DeviceManagement audit dashboard / energy / health reports must NOT return static fake data
ACTIVE_ROLE = "super_admin"
r_aud = client.get("/api/devices/audit-logs/dashboard", headers=hdrs())
sec_assert("AuditDashboard has no fake Vikas/Neha mock users", r_aud.status_code == 200 and "Vikas Singh" not in r_aud.text and "12 Dec" not in r_aud.text, r_aud.text[:180])

r_eng = client.get("/api/devices/energy-usage/overview", headers=hdrs())
_eng_data = (r_eng.json().get("data") or {}) if r_eng.status_code == 200 else {}
_eng_kpis = _eng_data.get("kpis") or {}
sec_assert("EnergyOverview uses live DB telemetry & devices (no 12 Dec 2024 / 136 mock)", r_eng.status_code == 200 and "12 Dec 2024" not in r_eng.text and _eng_kpis.get("total_devices_count") != 136, r_eng.text[:180])

r_hrp = client.get("/api/devices/health-diagnostics/reports", headers=hdrs())
_hrp_rows = (r_hrp.json().get("reports") or []) if r_hrp.status_code == 200 else []
sec_assert("HealthReports queries real DB UUIDs (not hardcoded id='1'..'4')", r_hrp.status_code == 200 and all(len(str(x.get("id", ""))) > 10 for x in _hrp_rows), r_hrp.text[:180])

# 3. Student exams auto-publish endpoint must work with ZERO PostgREST filter error
ACTIVE_ROLE = "student"
r_st_ex = client.get("/api/student/exams", headers=hdrs())
sec_assert("Student exams endpoint returns 200 cleanly", r_st_ex.status_code == 200, f"{r_st_ex.status_code}: {r_st_ex.text[:160]}")

# 4. Dynamic Gemini key readers exist & do not bind placeholder URL at import
from app.services import rag_service as _rag_svc, whisper_service as _wh_svc
sec_assert("RAG & Whisper resolve Gemini key dynamically", callable(getattr(_rag_svc, "_get_embed_url", None)) and callable(getattr(_wh_svc, "_get_gemini_key", None)), "missing dynamic helpers")

# 5. Postgres RLS & SECURITY DEFINER checks
rls_bad = qscalar("SELECT count(*) FROM pg_policies WHERE schemaname = 'public' AND (qual = 'true' OR with_check = 'true') AND NOT ('service_role' = ANY(roles)) AND tablename NOT IN ('agreement_versions','rbac_permission_catalog','subscription_plans');")
sec_def_bad = qscalar("SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.prosecdef AND p.prokind = 'f' AND (p.proconfig IS NULL OR array_to_string(p.proconfig, ',') !~ 'search_path=');")
sec_assert("Postgres has 0 non-catalog USING(true) RLS policies", rls_bad == 0, f"found {rls_bad}")
sec_assert("Postgres has 0 unpinned SECURITY DEFINER functions", sec_def_bad == 0, f"found {sec_def_bad}")

# 6. Round 2 Hardening Checks: System-wide RLS, Payment security, Import/Export RPC, Config & AI guards
rls_off_cnt = qscalar("SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relrowsecurity = false;")
zero_pol_cnt = qscalar("SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relkind = 'r' AND NOT EXISTS (SELECT 1 FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = c.relname);")
anon_leak_cnt = qscalar("SELECT count(*) FROM information_schema.role_table_grants WHERE grantee = 'anon' AND table_schema = 'public' AND table_name <> 'subscription_plans';")
ai_null_cnt = qscalar("SELECT count(*) FROM pg_policies WHERE schemaname = 'public' AND (position('auth.uid() IS NULL' IN COALESCE(qual, '')) > 0 OR position('auth.uid() IS NULL' IN COALESCE(with_check, '')) > 0);")
sec_assert("Postgres 0 tables without RLS enabled", rls_off_cnt == 0, f"rls_off={rls_off_cnt}")
sec_assert("Postgres 0 RLS tables with 0 policies", zero_pol_cnt == 0, f"zero_pol={zero_pol_cnt}")
sec_assert("Postgres 0 unexpected anon table/view grants", anon_leak_cnt == 0, f"anon_grants={anon_leak_cnt}")
sec_assert("Postgres 0 auth.uid() IS NULL policy leaks", ai_null_cnt == 0, f"ai_null={ai_null_cnt}")

ie_empty_total = qscalar("SELECT (public.fn_get_import_export_dashboard('00000000-0000-0000-0000-000000000009'::uuid)->'metrics'->>'total_operations')::int;")
sec_assert("fn_get_import_export_dashboard returns 0 (not 482) for empty institute", ie_empty_total == 0, f"got {ie_empty_total}")

# Payment webhook signature enforcement (missing / invalid -> 401; valid HMAC-SHA256 -> 200)
import hmac as _hmac, hashlib as _hashlib
from app.api import payments as _pay_mod
r_wh_missing = client.post("/api/payments/webhook", json={"transaction_id": "EDU-NONEXISTENT", "status": "success"})
r_wh_bad = client.post("/api/payments/webhook", json={"transaction_id": "EDU-NONEXISTENT", "status": "success"}, headers={"X-Webhook-Signature": "deadbeef"})
_wh_body = '{"transaction_id":"EDU-NONEXISTENT","status":"success"}'
_wh_sig = _hmac.new(_pay_mod.WEBHOOK_SECRET.encode(), _wh_body.encode(), _hashlib.sha256).hexdigest()
r_wh_ok = client.post("/api/payments/webhook", content=_wh_body, headers={"Content-Type": "application/json", "X-Webhook-Signature": _wh_sig})
sec_assert("Payment webhook enforces HMAC-SHA256 signature", r_wh_missing.status_code == 401 and r_wh_bad.status_code == 401 and r_wh_ok.status_code == 200, f"missing={r_wh_missing.status_code}, bad={r_wh_bad.status_code}, ok={r_wh_ok.status_code}")

# Student role cannot self-verify or refund payments
ACTIVE_ROLE = "student"
r_ref_stu = client.post(f"/api/payments/refund?payment_id={uuid.uuid4()}", headers=hdrs())
sec_assert("Student cannot invoke /api/payments/refund (403)", r_ref_stu.status_code == 403, f"got {r_ref_stu.status_code}")
r_pay_dir = client.post("/api/payments/pay-direct", json={"fee_id": str(uuid.uuid4()), "amount": 100.0, "payment_method": "upi", "upi_id": "fake@upi"}, headers=hdrs())
_pd_status = (r_pay_dir.json().get("data") or {}).get("status") if r_pay_dir.status_code == 200 else None
sec_assert("Student pay-direct never self-settles as success without gateway proof", _pd_status != "success", f"status={_pd_status}, code={r_pay_dir.status_code}")

# Production default-secret guard check
from app.config import Settings as _CfgSettings
_prod_guard_blocked = False
try:
    _CfgSettings(ENVIRONMENT="production", JWT_SECRET="eduSHAMIIT-jwt-secret-2026")
except RuntimeError:
    _prod_guard_blocked = True
sec_assert("Settings rejects production boot with default dev secrets", _prod_guard_blocked, "Settings(ENVIRONMENT='production') allowed boot")

# MFA QR Setup + Login Challenge + Verify MFA (TOTP & single-use Backup Code) + Disable cleanup
ACTIVE_ROLE = "super_admin"
_mfa_user = USERS[ACTIVE_ROLE]
_mfa_uid = _mfa_user["id"]
_mfa_orig = exec_sql_sync(
    "SELECT COALESCE(two_factor_enabled, FALSE) AS en, two_factor_secret AS sec, COALESCE(two_factor_backup_codes, '[]'::jsonb) AS bc FROM public.profiles WHERE id = %s::uuid",
    (_mfa_uid,),
)[0]
_mfa_sess_before = set(
    str(r["id"]) for r in exec_sql_sync("SELECT id::text AS id FROM public.user_active_sessions WHERE user_id = %s::uuid", (_mfa_uid,))
)
_mfa_otp_id = None
try:
    def _gen_totp(secret_b32: str) -> str:
        import base64 as _b64, struct as _st, time as _tm
        pad = secret_b32.strip().upper()
        pad += "=" * ((8 - len(pad) % 8) % 8)
        key = _b64.b32decode(pad)
        msg = _st.pack(">Q", int(_tm.time() // 30))
        dig = _hmac.new(key, msg, _hashlib.sha1).digest()
        pos = dig[-1] & 0x0F
        num = _st.unpack(">I", dig[pos : pos + 4])[0] & 0x7FFFFFFF
        return f"{num % 1000000:06d}"

    # 1. Setup generates secret, otpauth_url, valid PNG qr_code_base64, and 8 backup codes
    r_mfa_setup = client.post("/api/admin/institutes/my-profile/two-factor/setup", json={}, headers=hdrs())
    _setup_j = r_mfa_setup.json() if r_mfa_setup.status_code == 200 else {}
    _mfa_secret = _setup_j.get("secret", "")
    _mfa_uri = _setup_j.get("otpauth_url", "")
    _mfa_qr = _setup_j.get("qr_code_base64", "")
    _mfa_backups = _setup_j.get("backup_codes") or []
    import base64 as _b64chk
    _qr_png_ok = isinstance(_mfa_qr, str) and _mfa_qr.startswith("data:image/png;base64,") and _b64chk.b64decode(_mfa_qr.split(",", 1)[1]).startswith(b"\x89PNG")
    sec_assert(
        "MFA setup returns QR PNG, otpauth_url, secret, and 8 backup codes",
        r_mfa_setup.status_code == 200 and bool(_mfa_secret) and _mfa_uri.startswith("otpauth://totp/EduSHAMIIT:") and _qr_png_ok and len(_mfa_backups) == 8,
        f"code={r_mfa_setup.status_code}, qr={_qr_png_ok}, backups={len(_mfa_backups)}",
    )

    # 2. Verify rejects wrong TOTP and enables with valid TOTP
    r_mfa_bad_v = client.post("/api/admin/institutes/my-profile/two-factor/verify", json={"secret": _mfa_secret, "code": "000000", "backupCodes": _mfa_backups}, headers=hdrs())
    _live_totp = _gen_totp(_mfa_secret)
    if _live_totp == "000000":
        _live_totp = "000001"
    r_mfa_ok_v = client.post("/api/admin/institutes/my-profile/two-factor/verify", json={"secret": _mfa_secret, "code": _gen_totp(_mfa_secret), "backupCodes": _mfa_backups}, headers=hdrs())
    sec_assert(
        "MFA verify enforces TOTP before activating 2FA",
        r_mfa_bad_v.status_code == 400 and r_mfa_ok_v.status_code == 200,
        f"bad={r_mfa_bad_v.status_code}, ok={r_mfa_ok_v.status_code}",
    )

    # 3. Login flow stops at MFA challenge (mfa_required=True) instead of issuing full session JWT
    _mfa_otp_id = str(uuid.uuid4())
    _test_otp_code = "654321"
    exec_sql_sync(
        "INSERT INTO public.password_resets (id, institute_id, user_id, otp, status, expires_at) VALUES (%s::uuid, %s::uuid, %s::uuid, %s, 'pending', now() + interval '5 minutes')",
        (_mfa_otp_id, _mfa_user["institute_id"], _mfa_uid, _test_otp_code),
        fetch=False,
    )
    r_mfa_chal = client.post("/api/auth/verify-login-otp", json={"identifier": _mfa_user["email"], "otp": _test_otp_code})
    _chal_j = r_mfa_chal.json() if r_mfa_chal.status_code == 200 else {}
    _chal_tok = _chal_j.get("mfa_token") or (_chal_j.get("data") or {}).get("mfa_token")
    sec_assert(
        "Login requires second factor when user MFA is active",
        r_mfa_chal.status_code == 200 and _chal_j.get("mfa_required") is True and bool(_chal_tok) and not (_chal_j.get("data") or {}).get("token"),
        f"code={r_mfa_chal.status_code}, mfa_required={_chal_j.get('mfa_required')}",
    )

    # 4. /api/auth/verify-mfa rejects wrong code (401), succeeds with valid TOTP (200), blocks replay (401)
    r_vmfa_bad = client.post("/api/auth/verify-mfa", json={"mfa_token": _chal_tok, "code": "000000"})
    r_vmfa_ok = client.post("/api/auth/verify-mfa", json={"mfa_token": _chal_tok, "code": _gen_totp(_mfa_secret)})
    r_vmfa_replay = client.post("/api/auth/verify-mfa", json={"mfa_token": _chal_tok, "code": _gen_totp(_mfa_secret)})
    _vmfa_jwt = (r_vmfa_ok.json().get("data") or {}).get("token") if r_vmfa_ok.status_code == 200 else None
    sec_assert(
        "/api/auth/verify-mfa completes login once and blocks replay",
        r_vmfa_bad.status_code == 401 and r_vmfa_ok.status_code == 200 and bool(_vmfa_jwt) and r_vmfa_replay.status_code == 401,
        f"bad={r_vmfa_bad.status_code}, ok={r_vmfa_ok.status_code}, replay={r_vmfa_replay.status_code}",
    )

    # 5. Password /api/auth/login path also enforces MFA challenge + backup code single-use consumption
    from app.api import auth as _tenant_auth_mod
    from types import SimpleNamespace as _SNS
    class _FakeSbAuth:
        async def sign_in_with_password(self, _creds):
            return _SNS(user=_SNS(id=_mfa_uid), session=_SNS(access_token="sb-at", refresh_token="sb-rt"))
    class _FakeSbProxy:
        def __init__(self, real_sb):
            self._real = real_sb
        def auth(self):
            return _FakeSbAuth()
        def __getattr__(self, name):
            return getattr(self._real, name)
    _orig_get_sb = _tenant_auth_mod.get_supabase
    try:
        _tenant_auth_mod.get_supabase = lambda: _FakeSbProxy(_orig_get_sb())
        r_pw_chal = client.post("/api/auth/login", json={"email": _mfa_user["email"], "password": "TestPassword@123"})
    finally:
        _tenant_auth_mod.get_supabase = _orig_get_sb
    _pw_chal_tok = (r_pw_chal.json().get("mfa_token") or (r_pw_chal.json().get("data") or {}).get("mfa_token")) if r_pw_chal.status_code == 200 else None
    r_bk_ok = client.post("/api/auth/verify-mfa", json={"mfa_token": _pw_chal_tok, "code": _mfa_backups[0]})
    # Same backup code must now be consumed and rejected on a new challenge
    exec_sql_sync("UPDATE public.password_resets SET status = 'pending', expires_at = now() + interval '5 minutes' WHERE id = %s::uuid", (_mfa_otp_id,), fetch=False)
    _chal2 = client.post("/api/auth/verify-login-otp", json={"identifier": _mfa_user["email"], "otp": _test_otp_code}).json()
    _chal2_tok = _chal2.get("mfa_token") or (_chal2.get("data") or {}).get("mfa_token")
    r_bk_reused = client.post("/api/auth/verify-mfa", json={"mfa_token": _chal2_tok, "code": _mfa_backups[0]})
    sec_assert(
        "Password login enforces MFA & consumes single-use backup codes",
        r_pw_chal.status_code == 200 and r_pw_chal.json().get("mfa_required") is True and r_bk_ok.status_code == 200 and r_bk_reused.status_code == 401,
        f"pw={r_pw_chal.status_code}, bk_ok={r_bk_ok.status_code}, bk_reused={r_bk_reused.status_code}",
    )

    # 6. Disable requires valid code and turns off 2FA cleanly
    r_dis_empty = client.post("/api/admin/institutes/my-profile/two-factor/disable", json={}, headers=hdrs())
    r_dis_ok = client.post("/api/admin/institutes/my-profile/two-factor/disable", json={"code": _gen_totp(_mfa_secret)}, headers=hdrs())
    sec_assert(
        "MFA disable enforces code verification before clearing secret",
        r_dis_empty.status_code == 400 and r_dis_ok.status_code == 200,
        f"empty={r_dis_empty.status_code}, ok={r_dis_ok.status_code}",
    )

    # 7. Live Class Conduct & Join-Conduct endpoints never fabricate an active session when none is live
    _live_cnt_row = exec_sql_sync(
        "SELECT COUNT(*) AS cnt FROM public.live_classes WHERE status = 'live' OR is_live = TRUE"
    )
    _live_cnt = int((_live_cnt_row[0] or {}).get("cnt") or 0) if _live_cnt_row else 0
    if _live_cnt == 0:
        ACTIVE_ROLE = "super_admin"
        _r_conduct = client.get("/api/live-classes/conduct", headers=hdrs())
        _conduct_d = (_r_conduct.json().get("data") or {}) if _r_conduct.status_code == 200 else {}
        _conduct_stats = _conduct_d.get("stats") or {}
        _conduct_eng = _conduct_d.get("engagement") or {}
        sec_assert(
            "Conduct session returns null active_session and 0 KPIs when no class is live",
            _r_conduct.status_code == 200
            and _conduct_d.get("active_session") is None
            and int(_conduct_stats.get("live_now") or 0) == 0
            and int(_conduct_stats.get("total_live_participants") or 0) == 0
            and int(_conduct_eng.get("overall_score") or 0) == 0,
            f"status={_r_conduct.status_code}, active={_conduct_d.get('active_session') is not None}, live_now={_conduct_stats.get('live_now')}, eng={_conduct_eng.get('overall_score')}",
        )
        _r_jc = client.get("/api/live-classes/dashboard/join-conduct", headers=hdrs())
        _jc_d = (_r_jc.json().get("data") or {}) if _r_jc.status_code == 200 else {}
        _jc_kpis = _jc_d.get("kpis") or {}
        sec_assert(
            "Join-Conduct dashboard returns null active_session and 0 live_now when idle",
            _r_jc.status_code == 200
            and _jc_d.get("active_session") is None
            and int(_jc_kpis.get("live_now") or 0) == 0,
            f"status={_r_jc.status_code}, active={_jc_d.get('active_session') is not None}, live_now={_jc_kpis.get('live_now')}",
        )

    # 8. Work Management XP per Work Type + Even Multi-Assignee Split + Completion Disbursement + Leaderboard
    ACTIVE_ROLE = "super_admin"
    _r_xp_def = client.get("/api/work/xp-defaults", headers=hdrs())
    _xp_defs = (_r_xp_def.json().get("defaults") or {}) if _r_xp_def.status_code == 200 else {}
    sec_assert(
        "Work XP defaults expose rewards for all work item types",
        _r_xp_def.status_code == 200
        and all(k in _xp_defs and int((_xp_defs[k] or {}).get("xp_amount") or 0) > 0 for k in ("TASK", "STORY", "BUG", "EPIC", "HOMEWORK", "ASSIGNMENT", "IMPROVEMENT", "ISSUE")),
        f"status={_r_xp_def.status_code}, keys={list(_xp_defs.keys())}",
    )

    _u_rows = exec_sql_sync(
        """
        SELECT p.id::text AS id, COALESCE(w.lifetime_xp, p.xp_points, 0) AS life_xp,
               COALESCE(w.available_xp, p.xp_points, 0) AS avail_xp,
               COALESCE(p.xp_points, 0) AS prof_xp
        FROM public.profiles p
        LEFT JOIN public.recipient_xp_wallets w ON w.recipient_id = p.id AND w.institute_id = p.institute_id
        WHERE p.institute_id = %s::uuid AND p.role IN ('teacher', 'student') AND UPPER(COALESCE(p.status, 'ACTIVE')) = 'ACTIVE'
        ORDER BY p.role ASC, p.created_at ASC LIMIT 3;
        """,
        (CTX["institute_id"],),
    )
    _wb_row = exec_sql_sync("SELECT id::text AS id FROM public.work_boards WHERE institute_id = %s::uuid LIMIT 1;", (CTX["institute_id"],))
    if len(_u_rows) >= 3 and _wb_row:
        _board_id = _wb_row[0]["id"]
        _u_ids = [r["id"] for r in _u_rows[:3]]
        _story_id = None
        _bug_id = None
        try:
            # 8a. Create STORY with 100 XP assigned to 3 members -> transition COMPLETED -> 33 XP each
            _r_story = client.post(
                "/api/work/items",
                json={
                    "title": "E2E Work XP Split Story",
                    "work_type": "STORY",
                    "priority": "HIGH",
                    "status": "NEW",
                    "category": "Administration",
                    "board_id": _board_id,
                    "xp_reward": 100,
                    "assignee_ids": _u_ids,
                },
                headers=hdrs(),
            )
            _story_j = _r_story.json() if _r_story.status_code < 400 else {}
            _story_id = _story_j.get("id") or _story_j.get("item_id")
            _r_trans = client.post(
                f"/api/work/items/{_story_id}/transition",
                json={"new_status": "COMPLETED"},
                headers=hdrs(),
            )
            _disb1 = (_r_trans.json() or {}).get("xp_disbursement") or {}
            # Re-transition / reorder should remain idempotent (newly_awarded=False)
            _r_re = client.post(
                f"/api/work/boards/{_board_id}/reorder",
                json={"item_id": _story_id, "new_status": "COMPLETED", "new_rank": 1000.0},
                headers=hdrs(),
            )
            _disb1_re = (_r_re.json() or {}).get("xp_disbursement") or {}
            _tx_story = exec_sql_sync(
                "SELECT student_id::text AS uid, amount FROM public.xp_transactions WHERE source_type = 'work_item' AND source_id = %s::uuid;",
                (_story_id,),
            )
            sec_assert(
                "Work STORY completion evenly distributes 100 XP as 33 XP to all 3 assignees idempotently",
                _r_story.status_code < 400
                and int(_story_j.get("xp_reward") or 0) == 100
                and _disb1.get("newly_awarded") is True
                and int(_disb1.get("per_member_xp") or 0) == 33
                and int(_disb1.get("awarded_count") or 0) == 3
                and _disb1_re.get("newly_awarded") is False
                and len(_tx_story) == 3
                and all(int(t["amount"]) == 33 for t in _tx_story),
                f"disb1={_disb1}, re={_disb1_re}, txs={_tx_story}",
            )

            # 8b. Check Leaderboard + Recipient Detail reflect Work XP
            _check_uid = _u_ids[0]
            _check_prof_role = exec_sql_sync("SELECT role FROM public.profiles WHERE id = %s::uuid;", (_check_uid,))[0]["role"]
            _lb_rtype = "STUDENT" if _check_prof_role == "student" else "STAFF_ALL"
            _r_lb = client.get(f"/api/xp/leaderboard?recipient_type={_lb_rtype}&page_size=200", headers=hdrs())
            _lb_items = ((_r_lb.json().get("data") or {}).get("items") or []) if _r_lb.status_code == 200 else []
            _lb_match = next((it for it in _lb_items if str(it.get("id")) == str(_check_uid)), None)
            _r_det = client.get(f"/api/xp/leaderboard/{_check_uid}", headers=hdrs())
            _det_work = ((_r_det.json().get("data") or {}).get("work_items_summary") or {}) if _r_det.status_code == 200 else {}
            sec_assert(
                "Leaderboard standings and recipient inspector track distributed Work Item XP",
                _lb_match is not None
                and int(_lb_match.get("work_xp") or 0) >= 33
                and int(_det_work.get("completed_count") or 0) >= 1,
                f"lb_match={bool(_lb_match)}, work_xp={_lb_match.get('work_xp') if _lb_match else None}, det_work={_det_work}",
            )

            # 8c. Create BUG with 60 XP assigned to 2 members -> complete directly via Kanban drag-drop reorder -> 30 XP each
            _r_bug = client.post(
                "/api/work/items",
                json={
                    "title": "E2E Work XP Kanban Bug",
                    "work_type": "BUG",
                    "priority": "HIGH",
                    "status": "ACTIVE",
                    "category": "IT Services",
                    "board_id": _board_id,
                    "xp_reward": 60,
                    "assignee_ids": _u_ids[:2],
                },
                headers=hdrs(),
            )
            _bug_j = _r_bug.json() if _r_bug.status_code < 400 else {}
            _bug_id = _bug_j.get("id") or _bug_j.get("item_id")
            _r_kban = client.post(
                f"/api/work/boards/{_board_id}/reorder",
                json={"item_id": _bug_id, "new_status": "COMPLETED", "new_rank": 1000.0},
                headers=hdrs(),
            )
            _disb2 = (_r_kban.json() or {}).get("xp_disbursement") or {}
            sec_assert(
                "Kanban board completion reorder triggers even 30 XP split across 2 assignees",
                _r_bug.status_code < 400
                and _disb2.get("newly_awarded") is True
                and int(_disb2.get("per_member_xp") or 0) == 30
                and int(_disb2.get("awarded_count") or 0) == 2,
                f"disb2={_disb2}",
            )
        finally:
            for _wid in (_story_id, _bug_id):
                if _wid:
                    _tx_del = exec_sql_sync(
                        "SELECT id::text AS id, student_id::text AS uid, amount FROM public.xp_transactions WHERE source_type = 'work_item' AND source_id = %s::uuid;",
                        (_wid,),
                    )
                    exec_sql_sync(
                        "DELETE FROM public.notifications WHERE reference_type = 'xp_transaction' AND reference_id IN (SELECT id FROM public.xp_transactions WHERE source_type = 'work_item' AND source_id = %s::uuid);",
                        (_wid,),
                        fetch=False,
                    )
                    exec_sql_sync(
                        "DELETE FROM public.xp_transactions WHERE source_type = 'work_item' AND source_id = %s::uuid;",
                        (_wid,),
                        fetch=False,
                    )
                    exec_sql_sync("DELETE FROM public.work_item_activity_logs WHERE work_item_id = %s::uuid;", (_wid,), fetch=False)
                    exec_sql_sync("DELETE FROM public.work_item_assignees WHERE work_item_id = %s::uuid;", (_wid,), fetch=False)
                    exec_sql_sync("DELETE FROM public.work_items WHERE id = %s::uuid;", (_wid,), fetch=False)
            for _orig in _u_rows[:3]:
                exec_sql_sync(
                    "UPDATE public.profiles SET xp_points = %s WHERE id = %s::uuid;",
                    (int(_orig["prof_xp"]), _orig["id"]),
                    fetch=False,
                )
                exec_sql_sync(
                    "UPDATE public.recipient_xp_wallets SET lifetime_xp = %s, available_xp = %s WHERE institute_id = %s::uuid AND recipient_id = %s::uuid;",
                    (int(_orig["life_xp"]), int(_orig["avail_xp"]), CTX["institute_id"], _orig["id"]),
                    fetch=False,
                )
    else:
        sec_assert("Work XP multi-assignee split preconditions met", False, f"u_rows={len(_u_rows)}, wb_row={bool(_wb_row)}")
finally:
    if _mfa_otp_id:
        exec_sql_sync("DELETE FROM public.password_resets WHERE id = %s::uuid", (_mfa_otp_id,), fetch=False)
    exec_sql_sync(
        "UPDATE public.profiles SET two_factor_enabled = %s, two_factor_secret = %s, two_factor_backup_codes = %s::jsonb WHERE id = %s::uuid",
        (bool(_mfa_orig["en"]), _mfa_orig["sec"], json.dumps(_mfa_orig["bc"] or []), _mfa_uid),
        fetch=False,
    )
    _mfa_sess_after = [
        str(r["id"]) for r in exec_sql_sync("SELECT id::text AS id FROM public.user_active_sessions WHERE user_id = %s::uuid", (_mfa_uid,))
    ]
    for _sid in _mfa_sess_after:
        if _sid not in _mfa_sess_before:
            exec_sql_sync("DELETE FROM public.user_active_sessions WHERE id = %s::uuid", (_sid,), fetch=False)

print(f"\n[SECTION 4 SUMMARY] PASSED={sec_passed}, FAILED={len(sec_failed)}")

if get_5xx or s2_404 or crud_failed or sec_failed:
    sys.exit(1)
print("\nALL_CHECKS_PASSED")
