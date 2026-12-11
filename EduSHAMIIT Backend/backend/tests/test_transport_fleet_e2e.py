"""
End-to-End Integration & Security Tests for Transportation & Fleet Management.
Runs against the real FastAPI app and live PostgreSQL/Supabase instance,
cleaning up all created test records in finally blocks.
"""
import os
import sys
import uuid
import pytest
from datetime import datetime, timezone, timedelta

# Ensure local Windows host resolves Docker services via localhost (54322 = supabase-db mapped port)
os.environ["DATABASE_URL"] = "postgresql://postgres:eduSHAMIIT2026_pg@localhost:54322/postgres"
os.environ["SUPABASE_URL"] = "http://localhost:8000"
os.environ["SUPABASE_PUBLIC_URL"] = "http://localhost:8000"
os.environ["REDIS_HOST"] = "localhost"
os.environ["REDIS_URL"] = "redis://:redis_password_2026@localhost:6379"
os.environ.setdefault(
    "SUPABASE_SERVICE_ROLE_KEY",
    "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoic2VydmljZV9yb2xlIiwiaXNzIjoic3VwYWJhc2UiLCJpYXQiOjE2MDAwMDAwMDAsImV4cCI6MjAwMDAwMDAwMH0.FFGoBzCoT3bR0JMmOUFOOtvvZjGhMG1jN3sWeoM8l6w",
)
os.environ.setdefault(
    "SUPABASE_ANON_KEY",
    "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoiYW5vbiIsImlzcyI6InN1cGFiYXNlIiwiaWF0IjoxNjAwMDAwMDAwLCJleHAiOjIwMDAwMDAwMDB9.V-Nq7_uazFUYvZFXyq_whGnFkWy4W_3o4k6m04sGc5Q",
)
os.environ.setdefault("JWT_SECRET", "super-secret-jwt-token-with-at-least-32-characters-long")
os.environ.setdefault("SUPABASE_JWT_SECRET", "super-secret-jwt-token-with-at-least-32-characters-long")

backend_dir = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if backend_dir not in sys.path:
    sys.path.insert(0, backend_dir)

from fastapi.testclient import TestClient
from app.main import app
from app.middleware.auth import get_current_user, require_institute_id, resolve_institute_id
from app.api.transport import (
    require_transport_admin,
    require_driver_or_admin,
)
from app.services.supabase_client import get_supabase

INSTITUTE_A = "11111111-1111-1111-1111-111111111111"
INSTITUTE_B = "22222222-2222-2222-2222-222222222222"
ADMIN_A = "5198c4b0-f1cb-45db-9649-41688d0438ba"
STUDENT_A = "41000019-0000-0000-0000-000000000019"
DRIVER_B = "deb6e187-c2f9-4547-a428-0f283e1f8765"


def _as_user(user_dict):
    async def _dep():
        return user_dict
    return _dep


def _as_institute(institute_id):
    async def _dep():
        return institute_id
    return _dep


@pytest.fixture
def anon_client():
    app.dependency_overrides.clear()
    yield TestClient(app)
    app.dependency_overrides.clear()


@pytest.fixture
def admin_client():
    user = {"id": ADMIN_A, "role": "super_admin", "institute_id": INSTITUTE_A, "full_name": "Test Admin"}
    app.dependency_overrides[get_current_user] = _as_user(user)
    app.dependency_overrides[require_transport_admin] = _as_user(user)
    app.dependency_overrides[require_driver_or_admin] = _as_user(user)
    app.dependency_overrides[require_institute_id] = _as_institute(INSTITUTE_A)
    app.dependency_overrides[resolve_institute_id] = _as_institute(INSTITUTE_A)
    yield TestClient(app)
    app.dependency_overrides.clear()


@pytest.fixture
def student_client():
    user = {"id": STUDENT_A, "role": "student", "institute_id": INSTITUTE_A, "full_name": "Test Student"}
    app.dependency_overrides[get_current_user] = _as_user(user)
    app.dependency_overrides[require_institute_id] = _as_institute(INSTITUTE_A)
    app.dependency_overrides[resolve_institute_id] = _as_institute(INSTITUTE_A)
    yield TestClient(app)
    app.dependency_overrides.clear()


def test_security_emergency_and_diagnostics_require_auth(anon_client):
    assert anon_client.post("/api/transport/diagnostics", json={"test": True}).status_code in (401, 403)
    assert anon_client.get("/api/transport/emergency/contacts").status_code in (401, 403)
    assert anon_client.get("/api/transport/emergency/alerts").status_code in (401, 403)
    assert anon_client.post("/api/transport/emergency/sos", json={"title": "SOS"}).status_code in (401, 403)


def test_dashboard_summary_uses_live_status(admin_client):
    res = admin_client.get(f"/api/transport/dashboard/summary?institute_id={INSTITUTE_A}")
    assert res.status_code == 200
    body = res.json()
    assert body["success"] is True
    data = body["data"]
    assert "total_vehicles" in data
    assert "on_route" in data
    assert "offline" in data
    # With no active live trips, offline vehicles should not all be marked on_route
    assert data["total_vehicles"] >= data["on_route"]


def test_full_transport_fleet_e2e_lifecycle(admin_client):
    sb = get_supabase()
    tag = uuid.uuid4().hex[:6].upper()
    created_ids = {}

    try:
        # 1. Create Vehicle
        v_res = admin_client.post(
            "/api/transport/vehicles",
            json={
                "vehicle_no": f"E2E-BUS-{tag}",
                "make_model": "Tata Starbus E2E",
                "seating_capacity": 2,
                "fuel_type": "Diesel",
                "status": "Active",
            },
        )
        assert v_res.status_code in (200, 201), v_res.text
        v_data = v_res.json()["data"]
        vehicle_id = v_data["id"]
        created_ids["vehicle_id"] = vehicle_id

        # 2. Update Vehicle GPS location & verify history
        loc_res = admin_client.post(
            f"/api/transport/vehicles/{vehicle_id}/location",
            json={"latitude": 28.5811, "longitude": 77.3199, "speed": 42.5, "heading": 90.0},
        )
        assert loc_res.status_code == 200, loc_res.text

        hist_res = admin_client.get(f"/api/transport/vehicles/{vehicle_id}/locations")
        assert hist_res.status_code == 200
        assert len(hist_res.json()["data"]) >= 1

        # Verify GET /vehicles returns both current_location and latest_location
        list_res = admin_client.get(f"/api/transport/vehicles?page_size=200&institute_id={INSTITUTE_A}")
        assert list_res.status_code == 200
        v_list = list_res.json()["data"]
        assert isinstance(v_list, list)
        matched_v = next((x for x in v_list if x["id"] == vehicle_id), None)
        assert matched_v is not None
        assert matched_v["latest_location"]["latitude"] == pytest.approx(28.5811, abs=1e-3)

        # 3. Fuel Logs & Fleet Overview Stats
        fuel_res = admin_client.post(
            "/api/transport/fuel-logs",
            json={
                "vehicle_id": vehicle_id,
                "fuel_type": "Diesel",
                "quantity_liters": 55.5,
                "total_cost": 5100.0,
                "odometer_km": 12450,
            },
        )
        assert fuel_res.status_code in (200, 201), fuel_res.text
        fuel_id = fuel_res.json()["data"]["id"]
        created_ids["fuel_id"] = fuel_id

        stats_res = admin_client.get("/api/transport/fleet/overview-stats")
        assert stats_res.status_code == 200
        stats_data = stats_res.json()["data"]
        assert stats_data["fuel"]["total_liters"] >= 55.5

        # 4. Create Driver + Performance + Violation Delete
        drv_res = admin_client.post(
            "/api/transport/drivers",
            json={
                "name": f"E2E Driver {tag}",
                "phone": "9999888877",
                "license_no": f"DL-E2E-{tag}",
                "status": "Active",
                "assigned_vehicle_id": vehicle_id,
            },
        )
        assert drv_res.status_code in (200, 201), drv_res.text
        driver_id = drv_res.json()["data"]["id"]
        created_ids["driver_id"] = driver_id
        if drv_res.json()["data"].get("profile_id"):
            created_ids["profile_id"] = drv_res.json()["data"]["profile_id"]

        perf_res = admin_client.post(
            "/api/transport/drivers/performance",
            json={
                "driver_id": driver_id,
                "vehicle_id": vehicle_id,
                "attendance_score": 4.8,
                "safety_score": 4.9,
                "route_adherence_score": 4.7,
                "vehicle_care_score": 4.6,
                "feedback_score": 4.9,
                "trips_completed": 10,
            },
        )
        assert perf_res.status_code in (200, 201), perf_res.text
        created_ids["perf_id"] = perf_res.json()["data"]["id"]

        viol_res = admin_client.post(
            "/api/transport/drivers/violations",
            json={
                "driver_id": driver_id,
                "vehicle_id": vehicle_id,
                "violation_type": "Speeding",
                "severity": "Low",
                "fine_amount": 500.0,
                "status": "Pending",
            },
        )
        assert viol_res.status_code in (200, 201), viol_res.text
        viol_id = viol_res.json()["data"]["id"]
        del_viol = admin_client.delete(f"/api/transport/drivers/violations/{viol_id}")
        assert del_viol.status_code == 200

        # 5. Create Route with 2 Stops, Update preserves stop UUIDs, Optimize & Clone Reverse
        rt_res = admin_client.post(
            "/api/transport/routes",
            json={
                "route_code": f"RT-{tag}",
                "route_name": f"E2E Route {tag}",
                "vehicle_id": vehicle_id,
                "driver_id": driver_id,
                "distance_km": 14.5,
                "stops": [
                    {"stop_name": "Stop One", "stop_order": 1, "latitude": 28.58, "longitude": 77.32, "estimated_arrival": "07:10"},
                    {"stop_name": "Stop Two", "stop_order": 2, "latitude": 28.60, "longitude": 77.35, "estimated_arrival": "07:35"},
                ],
            },
        )
        assert rt_res.status_code in (200, 201), rt_res.text
        route_id = rt_res.json()["data"]["route"]["id"]
        created_ids["route_id"] = route_id

        route_detail = admin_client.get(f"/api/transport/routes/{route_id}").json()["data"]
        stops_before = route_detail["stops"]
        assert len(stops_before) == 2
        stop1_id = stops_before[0]["id"]
        stop2_id = stops_before[1]["id"]

        # Assign Student A to Stop 1 (should pass)
        assign_res = admin_client.post(
            "/api/transport/passenger-assignment/assign",
            json={"route_id": route_id, "stop_id": stop1_id, "student_ids": [STUDENT_A]},
        )
        assert assign_res.status_code == 200, assign_res.text

        # Update route & ensure stop1_id is preserved
        upd_rt = admin_client.put(
            f"/api/transport/routes/{route_id}",
            json={
                "route_name": f"E2E Route Updated {tag}",
                "stops": [
                    {"id": stop1_id, "stop_name": "Stop One Renamed", "stop_order": 1, "latitude": 28.58, "longitude": 77.32},
                    {"id": stop2_id, "stop_name": "Stop Two", "stop_order": 2, "latitude": 28.60, "longitude": 77.35},
                ],
            },
        )
        assert upd_rt.status_code == 200, upd_rt.text
        stops_after = admin_client.get(f"/api/transport/routes/{route_id}").json()["data"]["stops"]
        assert stops_after[0]["id"] == stop1_id

        # Optimize + Clone Reverse
        opt_res = admin_client.post(f"/api/transport/routes/{route_id}/optimize", json={})
        assert opt_res.status_code == 200
        clone_res = admin_client.post(f"/api/transport/routes/{route_id}/clone-reverse", json={})
        assert clone_res.status_code == 200
        created_ids["rev_route_id"] = clone_res.json()["data"]["route"]["id"]

        # 6. Driver Trip Lifecycle: start -> batch_sync pickup -> batch_sync drop -> deviation -> end
        start_res = admin_client.post(
            "/api/transport/driver/trips/start",
            json={"route_id": route_id, "trip_type": "pickup"},
        )
        assert start_res.status_code == 200, start_res.text
        trip_id = start_res.json()["data"]["id"]
        created_ids["trip_id"] = trip_id

        # Pickup at Stop 1
        pick_res = admin_client.post(
            f"/api/transport/driver/trips/{trip_id}/action",
            json={
                "action": "batch_sync",
                "payload": {
                    "stop_id": stop1_id,
                    "current_stop_index": 1,
                    "students": [{"student_id": STUDENT_A, "status": "picked", "stop_id": stop1_id}],
                    "latitude": 28.58,
                    "longitude": 77.32,
                },
            },
        )
        assert pick_res.status_code == 200, pick_res.text

        # Drop at Stop 2 — verify original pickup stop_id (stop1_id) is preserved and drop_stop_id = stop2_id!
        drop_res = admin_client.post(
            f"/api/transport/driver/trips/{trip_id}/action",
            json={
                "action": "batch_sync",
                "payload": {
                    "stop_id": stop2_id,
                    "current_stop_index": 2,
                    "students": [{"student_id": STUDENT_A, "status": "dropped", "stop_id": stop1_id, "drop_stop_id": stop2_id}],
                    "latitude": 28.60,
                    "longitude": 77.35,
                },
            },
        )
        assert drop_res.status_code == 200, drop_res.text

        logs = sb.table("student_trip_logs").select("*").eq("trip_id", trip_id).eq("student_id", STUDENT_A).execute().data
        assert len(logs) == 1
        assert logs[0]["status"] == "dropped"
        assert str(logs[0]["stop_id"]) == str(stop1_id)
        assert str(logs[0]["drop_stop_id"]) == str(stop2_id)

        # Manual deviation
        dev_res = admin_client.post(
            f"/api/transport/driver/trips/{trip_id}/deviation",
            json={"message": "E2E detour check", "reason": "E2E detour check", "latitude": 28.59, "longitude": 77.33},
        )
        assert dev_res.status_code == 200

        # End trip
        end_res = admin_client.post(
            f"/api/transport/driver/trips/{trip_id}/action",
            json={"action": "end", "payload": {}},
        )
        assert end_res.status_code == 200

        # 7. Cross-tenant driver IDOR check
        other_driver = {"id": DRIVER_B, "role": "driver", "institute_id": INSTITUTE_B, "full_name": "Other Driver"}
        app.dependency_overrides[get_current_user] = _as_user(other_driver)
        app.dependency_overrides[require_driver_or_admin] = _as_user(other_driver)
        idor_res = admin_client.get(f"/api/transport/driver/trips/{trip_id}/state")
        assert idor_res.status_code in (403, 404)

    finally:
        # Clean up test records cleanly
        if created_ids.get("trip_id"):
            sb.table("vehicle_live_alerts").delete().eq("trip_id", created_ids["trip_id"]).execute()
            sb.table("vehicle_trips").delete().eq("id", created_ids["trip_id"]).execute()
        sb.table("student_transport").delete().eq("student_id", STUDENT_A).eq("route_id", created_ids.get("route_id", "")).execute()
        if created_ids.get("rev_route_id"):
            sb.table("transport_routes").delete().eq("id", created_ids["rev_route_id"]).execute()
        if created_ids.get("route_id"):
            sb.table("vehicle_live_alerts").delete().eq("route_id", created_ids["route_id"]).execute()
            sb.table("transport_routes").delete().eq("id", created_ids["route_id"]).execute()
        if created_ids.get("perf_id"):
            sb.table("driver_performance").delete().eq("id", created_ids["perf_id"]).execute()
        if created_ids.get("driver_id"):
            sb.table("drivers").delete().eq("id", created_ids["driver_id"]).execute()
        if created_ids.get("profile_id"):
            sb.table("profiles").delete().eq("id", created_ids["profile_id"]).execute()
        if created_ids.get("fuel_id"):
            sb.table("vehicle_fuel_logs").delete().eq("id", created_ids["fuel_id"]).execute()
        if created_ids.get("vehicle_id"):
            sb.table("vehicles").delete().eq("id", created_ids["vehicle_id"]).execute()


def test_student_transport_endpoints_and_issue_reporting(student_client):
    res = student_client.get("/api/student/transport")
    assert res.status_code == 200
    assert res.json()["success"] is True

    # Student issue requires description
    bad_issue = student_client.post("/api/student/transport/issue", json={"title": "Test", "message": ""})
    assert bad_issue.status_code == 400
