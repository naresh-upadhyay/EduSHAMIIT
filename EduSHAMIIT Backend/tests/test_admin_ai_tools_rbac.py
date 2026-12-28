"""
Comprehensive Verification Suite for Role- & Permission-Gated Admin AI Tool Calling:
1. Stored Procedures (`fn_ai_admin_*`) execute with real DB rows, zero fabricated numbers, and strict tenant isolation.
2. Dynamic RBAC Filtering (`filter_tools_by_role`):
   - Zero mutating/destructive tools ever bound for any role (`super_admin`, `admin`, `teacher`, `student`, `finance`, `parent`).
   - Users with denied or missing RBAC permissions are excluded from both tool binding and direct tool invocation.
   - `student` and `parent` IDOR protections prevent viewing other students' fees/attendance/results.
3. Navigation Guide (`get_admin_navigation_guide` & `get_my_ai_capabilities`) & `/api/chat/tools` + `/api/chat/suggestions` reflect user permissions accurately.
"""
from __future__ import annotations

import os
import sys
import uuid
from fastapi.testclient import TestClient

sys.path.insert(0, "/app")

from app.main import app
from app.middleware.auth import (
    get_current_user,
    require_institute_id,
    set_current_user_context,
    _current_user_context,
)
from app.services.db_pool import exec_sql_sync, exec_one_sync
from app.services.ai_assistant_service import AISuggestionsService
from app.tools import (
    MUTATING_BLOCKED_TOOLS,
    get_all_tools,
    filter_tools_by_role,
)


def _sample_institute_id() -> str:
    row = exec_one_sync("SELECT id::text AS id FROM public.institutes ORDER BY created_at ASC LIMIT 1;")
    return row["id"] if row else "00000000-0000-0000-0000-000000000001"


def test_zero_mutating_or_destructive_tools_ever_exposed():
    inst_id = _sample_institute_id()
    all_tools = get_all_tools(inst_id)
    for role in ("super_admin", "admin", "principal", "director", "finance", "hr", "teacher", "student", "parent", "librarian", "warden", "transport"):
        user = {
            "id": str(uuid.uuid4()),
            "institute_id": inst_id,
            "role": role,
            "is_system_root": role == "super_admin",
            "permissions": ["*"] if role == "super_admin" else [],
            "denied_permissions": [],
        }
        token = _current_user_context.set(user)
        try:
            bound = filter_tools_by_role(all_tools, role, inst_id, query="fee attendance notice delete refund role vault iot bus exam", user=user)
            names = {t.name for t in bound}
            assert not (names & MUTATING_BLOCKED_TOOLS), f"Role {role} exposed mutating tools: {names & MUTATING_BLOCKED_TOOLS}"
            if role != "guest":
                assert "get_admin_navigation_guide" in names
        finally:
            _current_user_context.reset(token)


def test_dynamic_rbac_filtering_and_explicit_denials():
    inst_id = _sample_institute_id()
    all_tools = get_all_tools(inst_id)

    # Admin user with fee permission explicitly denied should NOT get fee tools
    restricted_admin = {
        "id": str(uuid.uuid4()),
        "institute_id": inst_id,
        "role": "admin",
        "is_system_root": False,
        "permissions": [
            "attendance.screen.main.view",
            "users.screen.main.view",
            "library_catalog.screen.main.view",
        ],
        "denied_permissions": [
            "fee_management.screen.student_fees.view",
            "fee_management.screen.student_fees.read",
            "fee_management.access",
            "fee_management.screen.finance_suite.view",
            "fee_management.screen.fee_defaulters.view",
            "fees.view",
        ],
    }
    tok = _current_user_context.set(restricted_admin)
    try:
        permitted_names = {t.name for t in filter_tools_by_role(all_tools, "admin", inst_id, query="pending fees attendance library", user=restricted_admin)}
        assert "get_fee_collection_report" not in permitted_names
        assert "get_pending_fee_students" not in permitted_names
        assert "correlate_attendance_and_fees" not in permitted_names
        assert "get_institute_attendance_summary" in permitted_names
        assert "get_library_status_summary" in permitted_names

        # Even if a fee tool is invoked directly, defense-in-depth blocks it
        fee_tool = next(t for t in all_tools if t.name == "get_fee_collection_report")
        out = fee_tool.invoke({"date_or_month": "this_month"})
        assert "denied" in out.lower() or "permission" in out.lower()
    finally:
        _current_user_context.reset(tok)


def test_all_admin_ai_stored_procedures_live_and_zero_fake_stubs():
    inst_id = _sample_institute_id()
    root_user = {
        "id": str(uuid.uuid4()),
        "institute_id": inst_id,
        "role": "super_admin",
        "is_system_root": True,
        "permissions": ["*"],
        "denied_permissions": [],
    }
    tok = _current_user_context.set(root_user)
    try:
        all_tools = get_all_tools(inst_id)
        by_name = {t.name: t for t in all_tools}

        fee_out = by_name["get_fee_collection_report"].invoke({"date_or_month": "this_month"})
        assert "/admin/fee-management" not in fee_out
        assert "/admin/student-fees" in fee_out

        # Ensure empty-tenant never fabricates hardcoded ₹12,84,500 fake mock data
        empty_tenant = str(uuid.uuid4())
        empty_tools = {t.name: t for t in get_all_tools(empty_tenant)}
        empty_fee = empty_tools["get_fee_collection_report"].invoke({"date_or_month": "this_month"})
        assert "12,84,500" not in empty_fee
        assert "0 invoices" in empty_fee

        empty_att = empty_tools["get_institute_attendance_summary"].invoke({"date": "today"})
        assert "96.5%" not in empty_att
        assert "Total Student Records Marked: 0" in empty_att

        for tname in (
            "get_student_enrollment_overview",
            "search_institute_students",
            "get_admission_pipeline_summary",
            "get_exam_overview",
            "get_hostel_status_summary",
            "get_library_status_summary",
            "get_transport_fleet_summary",
            "get_hr_staff_summary",
            "correlate_attendance_and_fees",
            "get_my_ai_capabilities",
        ):
            res = by_name[tname].invoke({})
            assert isinstance(res, str) and len(res) > 10, f"Tool {tname} failed: {res}"
            assert "Error retrieving" not in res, f"Tool {tname} hit DB error: {res}"

        guide_res = by_name["get_admin_navigation_guide"].invoke({"topic": "refund fee or delete student"})
        assert "/admin/student-fees" in guide_res or "/admin/students" in guide_res
        assert "manually" in guide_res.lower()
    finally:
        _current_user_context.reset(tok)


def test_student_and_parent_idor_protection():
    inst_id = _sample_institute_id()
    all_tools = {t.name: t for t in get_all_tools(inst_id)}

    student_user = {
        "id": str(uuid.uuid4()),
        "institute_id": inst_id,
        "role": "student",
        "is_system_root": False,
        "permissions": ["academic_student_portal.screen.fees.view", "academic_student_portal.screen.attendance.view"],
        "denied_permissions": [],
    }
    tok = _current_user_context.set(student_user)
    try:
        other_student = str(uuid.uuid4())
        res = all_tools["get_fee_status"].invoke({"student_id": other_student})
        assert isinstance(res, dict) and res.get("success") is False
        assert "denied" in (res.get("error") or "").lower()

        res_att = all_tools["get_child_attendance"].invoke({"child_id": other_student})
        assert "denied" in res_att.lower()
    finally:
        _current_user_context.reset(tok)

    ward_id = str(uuid.uuid4())
    parent_user = {
        "id": str(uuid.uuid4()),
        "institute_id": inst_id,
        "role": "parent",
        "ward_student_id": ward_id,
        "is_system_root": False,
        "permissions": ["academic_student_portal.screen.fees.view", "academic_student_portal.screen.results.view"],
        "denied_permissions": [],
    }
    tok2 = _current_user_context.set(parent_user)
    try:
        other_child = str(uuid.uuid4())
        res_p = all_tools["get_fee_status"].invoke({"student_id": other_child})
        assert res_p.get("success") is False and "ward" in (res_p.get("error") or "").lower() or "denied" in (res_p.get("error") or "").lower()
        res_c = all_tools["get_child_results"].invoke({"child_id": other_child})
        assert "denied" in res_c.lower()
    finally:
        _current_user_context.reset(tok2)


def test_chat_tools_and_suggestions_endpoints_respect_rbac():
    inst_id = _sample_institute_id()
    librarian_user = {
        "id": str(uuid.uuid4()),
        "institute_id": inst_id,
        "role": "librarian",
        "is_system_root": False,
        "permissions": ["library_catalog.screen.main.view", "library_catalog.access"],
        "denied_permissions": [],
    }
    app.dependency_overrides[get_current_user] = lambda: librarian_user
    app.dependency_overrides[require_institute_id] = lambda: inst_id
    try:
        client = TestClient(app, raise_server_exceptions=False)
        r_tools = client.get("/api/chat/tools")
        assert r_tools.status_code == 200, r_tools.text
        tnames = {t["name"] for t in r_tools.json()["data"]["tools"]}
        assert "get_library_status_summary" in tnames
        assert "get_fee_collection_report" not in tnames
        assert not (tnames & MUTATING_BLOCKED_TOOLS)

        r_sug = client.get("/api/chat/suggestions")
        assert r_sug.status_code == 200, r_sug.text
        mod_ids = {m["id"] for m in r_sug.json()["data"]["connected_modules"]}
        assert "library" in mod_ids
        assert "fees" not in mod_ids
        assert "hostel" not in mod_ids
    finally:
        app.dependency_overrides.clear()


if __name__ == "__main__":
    tests = [
        test_zero_mutating_or_destructive_tools_ever_exposed,
        test_dynamic_rbac_filtering_and_explicit_denials,
        test_all_admin_ai_stored_procedures_live_and_zero_fake_stubs,
        test_student_and_parent_idor_protection,
        test_chat_tools_and_suggestions_endpoints_respect_rbac,
    ]
    for fn in tests:
        fn()
        print(f"PASS: {fn.__name__}")
    print(f"\nALL {len(tests)} ADMIN AI RBAC & SP TESTS PASSED!")
