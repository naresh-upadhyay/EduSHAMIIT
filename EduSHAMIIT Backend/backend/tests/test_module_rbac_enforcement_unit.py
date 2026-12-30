import os
from unittest.mock import AsyncMock, patch
import pytest
from fastapi.testclient import TestClient

os.environ.setdefault("TESTING", "1")

from app.main import app
from app.middleware.auth import get_current_user


def _mock_user(*, role: str, perms: list[str], denied: list[str] | None = None, is_root: bool = False):
    return {
        "id": "00000000-0000-0000-0000-000000000101",
        "institute_id": "11111111-1111-1111-1111-111111111111",
        "effective_institute_id": "11111111-1111-1111-1111-111111111111",
        "role": role,
        "email": f"{role}@test.shamiit.edu",
        "is_system_root": is_root,
        "permissions": perms,
        "denied_permissions": denied or [],
        "scopes": {},
        "default_scope": "INSTITUTE",
    }


def _route_dependencies_by_path():
    out = {}
    for r in app.routes:
        p = getattr(r, "path", None)
        if p:
            out.setdefault(p, []).append(r)
    return out


def test_critical_admin_erp_routes_enforce_rbac_denial():
    client = TestClient(app)

    # 1. Anonymous requests fail closed (401) across previously optional/unprotected admin ERP APIs
    for method, url in [
        ("GET", "/api/devices"),
        ("POST", "/api/devices/groups"),
        ("GET", "/api/hostel/rooms"),
        ("POST", "/api/hostel/rooms"),
        ("GET", "/api/admin/website/pages"),
        ("GET", "/api/payment-management/student-fees/summary"),
        ("POST", "/api/payment-management/student-fees/invoices"),
        ("GET", "/api/work/items"),
        ("GET", "/api/exams"),
        ("GET", "/api/campus/kpis"),
    ]:
        resp = client.request(method, url)
        assert resp.status_code in (401, 403), f"{method} {url} unexpectedly returned {resp.status_code}"

    # 2. Student role cannot mutate admin ERP endpoints or read admin-only modules
    student_user = _mock_user(
        role="student",
        perms=[
            "academic_student_portal.screen.dashboard.view",
            "academic_student_portal.screen.exams.view",
            "academic_student_portal.screen.fees.view",
            "academic_student_portal.screen.lms.view",
            "academic_student_portal.screen.library.view",
        ],
    )
    with patch("app.middleware.auth.get_current_user", AsyncMock(return_value=student_user)):
        app.dependency_overrides[get_current_user] = lambda: student_user
        try:
            for method, url in [
                ("GET", "/api/devices"),
                ("POST", "/api/devices/groups"),
                ("GET", "/api/hostel/rooms"),
                ("POST", "/api/hostel/rooms"),
                ("GET", "/api/admin/website/pages"),
                ("POST", "/api/payment-management/student-fees/invoices"),
                ("POST", "/api/exams/create"),
                ("POST", "/api/campus/buildings"),
                ("POST", "/api/visitors/register"),
            ]:
                resp = client.request(method, url)
                assert resp.status_code == 403, f"Student was not blocked on {method} {url}: {resp.status_code}"

            # Student IS still permitted through RBAC on student exam submission endpoint
            sub_client = TestClient(app, raise_server_exceptions=False)
            sub = sub_client.post("/api/exams/00000000-0000-0000-0000-000000000001/session/submit", json={})
            assert sub.status_code not in (401, 403), f"Student unexpectedly blocked from exam submit: {sub.status_code}"
        finally:
            app.dependency_overrides.pop(get_current_user, None)

    # 3. View-only staff with read permission is blocked from CRUD mutations (POST/PUT/DELETE)
    readonly_user = _mock_user(
        role="view_only",
        perms=[
            "hostel_mgmt.screen.main.view",
            "hostel_mgmt.screen.main.read",
            "work_management.screen.main.view",
            "work_management.screen.main.read",
            "fee_management.screen.student_fees.view",
            "fee_management.screen.student_fees.read",
            "website_cms.screen.main.view",
            "website_cms.screen.main.read",
        ],
    )
    with patch("app.middleware.auth.get_current_user", AsyncMock(return_value=readonly_user)):
        app.dependency_overrides[get_current_user] = lambda: readonly_user
        try:
            for method, url in [
                ("POST", "/api/hostel/buildings"),
                ("DELETE", "/api/hostel/buildings/00000000-0000-0000-0000-000000000001"),
                ("POST", "/api/payment-management/student-fees/invoices"),
                ("POST", "/api/work/items"),
                ("DELETE", "/api/work/items/00000000-0000-0000-0000-000000000001"),
            ]:
                resp = client.request(method, url)
                assert resp.status_code == 403, f"Read-only user could mutate {method} {url}: {resp.status_code}"
        finally:
            app.dependency_overrides.pop(get_current_user, None)


def test_public_endpoints_and_device_capability_catalog_stay_accessible():
    client = TestClient(app)
    cap = client.get("/api/devices/capabilities/library")
    assert cap.status_code == 200


def test_health_probe_reports_503_when_db_down_outside_testing(monkeypatch):
    monkeypatch.setenv("TESTING", "0")
    with patch("app.services.db_pool.exec_sql", AsyncMock(side_effect=RuntimeError("db down"))):
        client = TestClient(app)
        resp = client.get("/api/health")
        assert resp.status_code == 503
        body = resp.json()
        assert body["status"] == "unhealthy"
        assert body["checks"]["db"].startswith("error:")
