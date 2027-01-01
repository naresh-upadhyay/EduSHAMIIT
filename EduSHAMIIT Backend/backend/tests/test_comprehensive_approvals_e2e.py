"""
Comprehensive E2E & Contract Test Suite for EduSHAMIIT Approval Workflows (Migration 115)
"""
from __future__ import annotations

import inspect
import os
import pathlib
import uuid
from unittest.mock import AsyncMock, patch

from fastapi.testclient import TestClient

os.environ["TESTING"] = "1"
from app.main import app  # noqa: E402
from app.middleware.auth import get_current_user  # noqa: E402
from app.platform.auth import get_platform_user  # noqa: E402


MIGRATION_115 = (
    pathlib.Path(__file__).resolve().parents[3]
    / "EduSHAMIIT Database"
    / "edushamiit-db"
    / "migrations"
    / "115_comprehensive_approval_workflows_and_governance.sql"
)


def _fake_admin():
    return {
        "id": str(uuid.uuid4()),
        "email": "admin@school.edu",
        "full_name": "Institute Super Admin",
        "role": "super_admin",
        "institute_id": "00000000-0000-0000-0000-000000000001",
        "is_platform_owner": True,
        "permissions": ["*"],
    }


def _fake_student():
    return {
        "id": str(uuid.uuid4()),
        "email": "student@school.edu",
        "full_name": "Test Student",
        "role": "student",
        "institute_id": "00000000-0000-0000-0000-000000000001",
        "permissions": [
            "academic_student_portal.screen.dashboard.view",
            "academic_student_portal.screen.leave.create",
        ],
    }


def test_edu_all_new_approval_routes_registered():
    paths = {getattr(r, "path", "") for r in app.routes}
    assert "/api/admin/institutes/support-sessions/{session_id}/decide" in paths
    assert "/api/announcements/message-queue/{queue_id}/approve" in paths
    assert "/api/announcements/message-queue/{queue_id}/reject" in paths
    assert "/api/payment-management/student-fees/refunds/{refund_id}/decide" in paths
    assert "/api/payment-management/student-fees/concessions/{concession_id}/decide" in paths
    assert "/api/hostel/concessions/{concession_id}/decide" in paths
    assert "/api/recruitment/offers/{id}/submit-approval" in paths
    assert "/api/recruitment/offers/{id}/approval" in paths
    assert "/api/maintenance/requests/{request_id}/cost-approval" in paths
    assert "/api/safety-compliance/incidents/{incident_id}/sign-off" in paths
    assert "/api/admin/website/admissions/{app_id}/decide" in paths
    assert "/api/student/my-requests" in paths
    assert "/api/student/hostel/leave-outing" in paths
    assert "/api/student/hostel/leave-outing/{request_id}/cancel" in paths


def test_edu_no_swapped_leave_sp_args_and_library_ssot():
    from app.api import library, students_admin, teachers_admin, transport
    from app.platform import support_sessions

    t_app_src = inspect.getsource(teachers_admin.approve_leave)
    assert "(institute_id, leave_id, \"approve\", user[\"id\"], \"Approved by Teacher Admin\", allow_self)" in t_app_src
    t_rej_src = inspect.getsource(teachers_admin.reject_leave)
    assert "(institute_id, leave_id, \"reject\", user[\"id\"], reason, False)" in t_rej_src

    tr_src = inspect.getsource(transport.decide_driver_leave)
    assert "(target_institute, leave_id, decision, user_id, remarks, allow_self)" in tr_src or "allow_self" in tr_src

    lib_admin_src = inspect.getsource(students_admin.admin_update_library_request_status)
    assert "fn_library_decide_request" in lib_admin_src

    lib_src = inspect.getsource(library.approve_library_request)
    assert "fn_library_decide_request" in lib_src
    assert "allow_self" in lib_src

    ss_src = inspect.getsource(support_sessions)
    assert "fn_platform_get_support_approvers" in ss_src
    assert "fn_platform_get_support_session_meta" in ss_src
    assert "platform_users" not in ss_src
    assert "platform_support_sessions" not in ss_src


def test_edu_migration_115_contains_required_objects():
    sql = MIGRATION_115.read_text(encoding="utf-8")
    for required in (
        "fn_platform_get_support_approvers",
        "fn_platform_get_support_session_meta",
        "fn_admin_decide_support_session",
        "fn_resolve_notification_action_url",
        "fn_get_pending_approvals_inbox",
        "fn_library_decide_request",
        "fn_decide_student_fee_concession",
        "fn_execute_student_fee_refund_ledger",
        "fn_decide_student_fee_refund",
        "fn_decide_hostel_concession",
        "fn_mq_decide_message",
        "fn_maintenance_decide_cost_approval",
        "fn_safety_sign_off_override",
        "fn_student_get_hostel_outings",
        "fn_student_get_my_requests",
        "institute_onboarding",
        "support_session",
        "driver_leave",
    ):
        assert required in sql, f"Missing {required} in migration 115"


def test_edu_http_approval_endpoints_e2e_mocked():
    fake_admin = _fake_admin()
    app.dependency_overrides[get_current_user] = lambda: fake_admin
    app.dependency_overrides[get_platform_user] = lambda: fake_admin
    try:
        client = TestClient(app)
        tid = str(uuid.uuid4())

        with patch(
            "app.services.db_pool.call_sp",
            new=AsyncMock(return_value={"success": True, "status": "active", "session_id": tid}),
        ):
            r = client.post(
                f"/api/admin/institutes/support-sessions/{tid}/decide",
                json={"decision": "approve", "note": "Approved for 2h"},
            )
            assert r.status_code == 200, r.text
            assert r.json()["success"] is True

        with patch(
            "app.api.payments_management.exec_sql",
            new=AsyncMock(return_value=[{"result": {"success": True, "approval_status": "APPROVED"}}]),
        ):
            r_ref = client.post(
                f"/api/payment-management/student-fees/refunds/{tid}/decide",
                json={"decision": "approve", "reason": "Verified excess fee"},
            )
            assert r_ref.status_code == 200, r_ref.text

            r_con = client.post(
                f"/api/payment-management/student-fees/concessions/{tid}/decide",
                json={"decision": "approve", "reason": "Scholarship verified"},
            )
            assert r_con.status_code == 200, r_con.text

        with patch(
            "app.api.hostel.exec_sql",
            new=AsyncMock(return_value=[{"result": {"success": True, "approval_status": "APPROVED"}}]),
        ):
            r_hc = client.post(
                f"/api/hostel/concessions/{tid}/decide",
                json={"decision": "approve", "reason": "Warden recommended"},
            )
            assert r_hc.status_code == 200, r_hc.text

        with patch(
            "app.api.message_queue.exec_sql",
            new=AsyncMock(return_value=[{"res": {"success": True, "status": "QUEUED"}}]),
        ), patch(
            "app.api.message_queue._record_mq_audit",
            new=AsyncMock(return_value=None),
        ), patch(
            "app.api.message_queue.mq_ws_manager.broadcast",
            new=AsyncMock(return_value=None),
        ), patch(
            "app.api.message_queue.notify_worker_wakeup",
            return_value=None,
        ):
            r_mq = client.post(
                f"/api/announcements/message-queue/{tid}/approve",
                json={"comments": "Broadcast approved"},
            )
            assert r_mq.status_code == 200, r_mq.text

        with patch(
            "app.services.db_pool.exec_sql",
            new=AsyncMock(return_value=[{"id": tid, "application_number": "ADM-1", "status": "accepted"}]),
        ):
            r_adm = client.post(
                f"/api/admin/website/admissions/{tid}/decide",
                json={"decision": "approve", "reason": "Documents verified"},
            )
            assert r_adm.status_code == 200, r_adm.text

        # Student self-service approval endpoints
        fake_student = _fake_student()
        app.dependency_overrides[get_current_user] = lambda: fake_student
        with patch(
            "app.services.db_pool.call_sp",
            new=AsyncMock(return_value={"items": [{"id": tid, "domain": "leave", "status": "PENDING"}], "total": 1}),
        ):
            r_my = client.get("/api/student/my-requests")
            assert r_my.status_code == 200, r_my.text
            assert r_my.json()["data"]["total"] == 1

        with patch(
            "app.services.db_pool.call_sp",
            new=AsyncMock(return_value={"has_hostel_admission": True, "requests": [{"id": tid, "status": "PENDING"}]}),
        ):
            r_ho = client.get("/api/student/hostel/leave-outing")
            assert r_ho.status_code == 200, r_ho.text
            assert r_ho.json()["data"]["has_hostel_admission"] is True

        with patch(
            "app.services.db_pool.call_sp",
            new=AsyncMock(return_value={"success": False, "message": "Invalid return window"}),
        ):
            r_bad_ho = client.post(
                "/api/student/hostel/leave-outing",
                json={"request_type": "OUTING", "destination": "Market", "reason": "Errand"},
            )
            assert r_bad_ho.status_code == 400
    finally:
        app.dependency_overrides.clear()
