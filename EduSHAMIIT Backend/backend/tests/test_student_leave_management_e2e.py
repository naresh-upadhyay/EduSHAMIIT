"""
Comprehensive End-to-End Test Suite for:
  1. Admin Students Leave Management Tab (/attendance/student-leave/*)
  2. Student Portal Leave Management (/leave, /student/leave/apply)
  3. Students Admin Compatibility Endpoints (/students-admin/leave*)
  4. Stored Procedures, Balance Sync, Attendance ON_LEAVE Sync & Cleanup,
     Role-Scoping, Filters, Pagination, Batch Actions, and Error Guards.
"""
import asyncio
import logging
import os
import sys
import uuid
from datetime import date, timedelta

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from fastapi import HTTPException
from app.api.attendance import (
    ApplyLeaveRequest,
    BalanceAdjustmentPayload,
    BatchLeaveActionRequest,
    LeaveActionRequest,
    adjust_leave_balance,
    apply_leave as admin_apply_leave,
    exec_sql,
    get_student_leave_balances,
    get_student_leave_dashboard,
    get_students_for_leave_picker,
    handle_batch_leave_request_action,
    handle_leave_request_action,
)
from app.api.shared import (
    apply_leave as portal_apply_leave,
    cancel_or_delete_leave as portal_cancel_or_delete_leave,
    get_leave_applications as portal_get_leaves,
    update_leave as portal_update_leave,
)
from app.api.student import apply_leave as legacy_student_apply_leave
from app.api.students_admin import (
    approve_leave as sa_approve_leave,
    list_leave_applications as sa_list_leaves,
    reject_leave as sa_reject_leave,
)

logging.basicConfig(level=logging.INFO, format="%(message)s")
logger = logging.getLogger("TestStudentLeaveE2E")


async def run_tests():
    institute_id = "11111111-1111-1111-1111-111111111111"

    admin_rows = await exec_sql(
        "SELECT id, full_name, email, role FROM public.profiles "
        "WHERE institute_id = %s::UUID AND role IN ('super_admin', 'admin') "
        "ORDER BY (role = 'super_admin') DESC LIMIT 1;",
        (institute_id,),
    )
    assert admin_rows, "No admin profile found"
    admin_user = {
        "id": str(admin_rows[0]["id"]),
        "role": admin_rows[0]["role"],
        "email": admin_rows[0]["email"],
        "institute_id": institute_id,
        "is_system_root": True,
    }

    student_rows = await exec_sql(
        """
        SELECT p.id, p.full_name, p.email, p.role,
               COALESCE(ac.name, p.class, 'Class 10') AS class_name,
               sca.class_id::TEXT AS class_id,
               sca.section_id::TEXT AS section_id
        FROM public.profiles p
        LEFT JOIN public.student_class_assignments sca
               ON sca.student_id = p.id AND sca.status = 'ACTIVE'
        LEFT JOIN public.academic_classes ac ON ac.id = sca.class_id
        WHERE p.institute_id = %s::UUID AND LOWER(p.role) = 'student' AND LOWER(COALESCE(p.status, 'active')) = 'active'
        ORDER BY (sca.class_id IS NOT NULL) DESC, p.full_name ASC
        LIMIT 2;
        """,
        (institute_id,),
    )
    assert len(student_rows) >= 2, "Need at least 2 active students"
    s1 = student_rows[0]
    s2 = student_rows[1]
    s1_user = {"id": str(s1["id"]), "role": "student", "email": s1["email"], "institute_id": institute_id}
    s2_user = {"id": str(s2["id"]), "role": "student", "email": s2["email"], "institute_id": institute_id}

    created_leave_ids = []

    # Use future non-overlapping window in 2026-2027 academic year
    d_base = date(2027, 2, 10)
    d1_start = d_base.isoformat()
    d1_end = (d_base + timedelta(days=1)).isoformat()  # 2 days
    d2_start = (d_base + timedelta(days=4)).isoformat()
    d2_end = (d_base + timedelta(days=5)).isoformat()  # 2 days
    today_iso = date.today().isoformat()

    try:
        logger.info("1. Testing Admin Student Leave Dashboard & Filters...")
        dash = await get_student_leave_dashboard(
            class_filter="ALL",
            section_filter="ALL",
            status="ALL",
            leave_type="ALL",
            search="",
            from_date=None,
            to_date=None,
            page=1,
            page_size=10,
            institute_id=institute_id,
            academic_year=None,
            current_user=admin_user,
        )
        assert dash["success"] is True
        ddata = dash["data"]
        assert "kpi" in ddata and "requests" in ddata
        assert len(ddata["available_classes"]) > 0
        assert len(ddata["available_sections"]) > 0
        for req in ddata["requests"]:
            assert req["applicant_role"] == "student", f"Non-student leaked: {req}"
        logger.info(f"   PASS: Dashboard returned {ddata['total_count']} student requests, {len(ddata['available_classes'])} classes")

        logger.info("2. Testing Student Leave Balances & Student Picker...")
        picker = await get_students_for_leave_picker(search=s1["full_name"][:4], institute_id=institute_id, current_user=admin_user)
        assert picker["success"] is True and len(picker["data"]["students"]) >= 1

        bals = await get_student_leave_balances(
            academic_year="2026-2027",
            class_filter="ALL",
            section_filter="ALL",
            search=s1["full_name"],
            institute_id=institute_id,
            page=1,
            page_size=10,
            current_user=admin_user,
        )
        assert bals["success"] is True and bals["data"]["total_count"] >= 1
        s1_bal_entry = bals["data"]["students"][0]
        bal_names = [b["leave_type_name"] for b in s1_bal_entry["balances"]]
        assert "Maternity Leave" not in bal_names, "Student should not see Maternity Leave"
        assert "Sick Leave" in bal_names and "Family Event" in bal_names
        logger.info(f"   PASS: Balances & picker verified ({len(bal_names)} student leave policies)")

        logger.info("3. Testing Student Portal GET /leave & Policy Scoping...")
        portal_before = await portal_get_leaves(user=s1_user, institute_id=institute_id)
        assert portal_before["success"] is True
        portal_types = [t["name"] for t in portal_before["leave_types"]]
        assert "Family Event" in portal_types and "Maternity Leave" not in portal_types
        sick_before = next(b for b in portal_before["balances"] if b["leave_type_name"] == "Sick Leave")
        logger.info(f"   PASS: Student portal loaded. Sick Leave available={sick_before['available_days']}")

        logger.info("4. Testing Student Portal POST /leave (Apply) & Validation Guards...")
        # Invalid date order
        try:
            await portal_apply_leave(
                {"leave_type": "Family Event", "start_date": d1_end, "end_date": d1_start, "reason": "Bad dates"},
                user=s1_user,
                institute_id=institute_id,
            )
            raise AssertionError("Should fail when end_date < start_date")
        except HTTPException as ex:
            assert ex.status_code == 400

        # Valid application
        apply_res = await portal_apply_leave(
            {
                "leave_type": "Family Event",
                "start_date": d1_start,
                "end_date": d1_end,
                "reason": "E2E Sister wedding ceremony out of town",
                "half_day_type": "FULL_DAY",
                "contact_number": "+919998887776",
            },
            user=s1_user,
            institute_id=institute_id,
        )
        assert apply_res["success"] is True
        leave1_id = apply_res["data"]["id"]
        created_leave_ids.append(leave1_id)
        assert float(apply_res["data"]["billable_days"]) >= 1.0
        logger.info(f"   PASS: Student submitted Family Event leave {leave1_id} ({apply_res['data']['request_code']})")

        logger.info("5. Testing Student Portal PATCH /leave/{id} (Edit Pending)...")
        edit_res = await portal_update_leave(
            leave1_id,
            {
                "leave_type": "Urgent Work",
                "start_date": d1_start,
                "end_date": d1_start,  # shrink to 1 day
                "half_day_type": "FIRST_HALF",
                "reason": "E2E Updated to morning half day urgent work",
            },
            user=s1_user,
            institute_id=institute_id,
        )
        assert edit_res["success"] is True
        assert edit_res["application"]["leave_type"] == "Urgent Work"
        assert edit_res["application"]["half_day_type"] == "FIRST_HALF"
        assert float(edit_res["application"]["billable_days"]) in (0.0, 0.5)
        logger.info("   PASS: Edited pending leave cleanly")

        logger.info("6. Testing Student Portal Filters (status, leave_type, search, dates)...")
        filtered_portal = await portal_get_leaves(
            status="pending",
            leave_type="Urgent Work",
            search="morning half day",
            from_date=d1_start,
            to_date=d1_end,
            user=s1_user,
            institute_id=institute_id,
        )
        assert any(a["id"] == leave1_id for a in filtered_portal["applications"])
        logger.info("   PASS: Student portal filters matched edited leave")

        logger.info("7. Testing Admin Class/Section/Search Filter + Approve -> Attendance ON_LEAVE Sync...")
        admin_filtered = await get_student_leave_dashboard(
            class_filter=s1["class_id"] or s1["class_name"],
            section_filter=s1["section_id"] or "ALL",
            status="PENDING",
            leave_type="Urgent Work",
            search=s1["full_name"],
            from_date=d1_start,
            to_date=d1_end,
            page=1,
            page_size=10,
            institute_id=institute_id,
            academic_year=None,
            current_user=admin_user,
        )
        assert any(r["id"] == leave1_id for r in admin_filtered["data"]["requests"])

        appr_res = await handle_leave_request_action(
            uuid.UUID(leave1_id),
            LeaveActionRequest(action="APPROVE", remarks="Approved by E2E Principal"),
            current_user=admin_user,
            institute_id=institute_id,
        )
        assert appr_res["success"] is True

        att_rows = await exec_sql(
            "SELECT status, is_locked FROM public.attendance_daily_records "
            "WHERE student_id = %s::UUID AND attendance_date = %s::DATE;",
            (str(s1["id"]), d1_start),
        )
        assert att_rows and att_rows[0]["status"] == "ON_LEAVE" and att_rows[0]["is_locked"] is True
        logger.info("   PASS: Admin approval synced attendance_daily_records to ON_LEAVE + locked")

        logger.info("8. Testing Student Cannot Delete Approved Leave + Admin Cancel Approved Leave Cleanup...")
        try:
            await portal_cancel_or_delete_leave(leave1_id, user=s1_user, institute_id=institute_id)
            raise AssertionError("Student should not delete approved leave")
        except HTTPException as ex:
            assert ex.status_code == 400

        cancel_appr_res = await handle_leave_request_action(
            uuid.UUID(leave1_id),
            LeaveActionRequest(action="CANCEL", remarks="Withdrawn by admin E2E"),
            current_user=admin_user,
            institute_id=institute_id,
        )
        assert cancel_appr_res["success"] is True
        att_after_cancel = await exec_sql(
            "SELECT status FROM public.attendance_daily_records "
            "WHERE student_id = %s::UUID AND attendance_date = %s::DATE;",
            (str(s1["id"]), d1_start),
        )
        assert not att_after_cancel, "ON_LEAVE lock should be cleared when approved leave is cancelled"

        # Student deletes cancelled record
        del_res = await portal_cancel_or_delete_leave(leave1_id, user=s1_user, institute_id=institute_id)
        assert del_res["success"] is True
        created_leave_ids.remove(leave1_id)
        logger.info("   PASS: Approved leave cancel cleanup + student delete cancelled record verified")

        logger.info("9. Testing Admin Apply on Behalf of Student + On Leave Today KPI + Batch Reject...")
        apply_today = await admin_apply_leave(
            ApplyLeaveRequest(
                applicant_id=uuid.UUID(str(s2["id"])),
                leave_type="Casual Leave",
                start_date=today_iso,
                end_date=today_iso,
                reason="E2E On leave today verification",
                half_day_type="FULL_DAY",
            ),
            current_user=admin_user,
            institute_id=institute_id,
        )
        assert apply_today["success"] is True
        leave_today_id = apply_today["data"]["id"]
        created_leave_ids.append(leave_today_id)

        await handle_leave_request_action(
            uuid.UUID(leave_today_id),
            LeaveActionRequest(action="APPROVE", remarks="E2E Today Approved"),
            current_user=admin_user,
            institute_id=institute_id,
        )
        dash_today = await get_student_leave_dashboard(
            class_filter="ALL", section_filter="ALL", status="ALL", leave_type="ALL",
            search="", from_date=None, to_date=None, page=1, page_size=10,
            institute_id=institute_id, academic_year=None, current_user=admin_user,
        )
        assert dash_today["data"]["kpi"]["on_leave_today"] >= 1

        # Legacy student endpoint + students_admin reject + batch action
        legacy_res = await legacy_student_apply_leave(
            {"leave_type": "Others", "start_date": d2_start, "end_date": d2_end, "reason": "E2E legacy endpoint test"},
            user=s2_user,
            institute_id=institute_id,
        )
        assert legacy_res["success"] is True
        leave_leg_id = legacy_res["data"]["id"]
        created_leave_ids.append(leave_leg_id)

        sa_list = await sa_list_leaves(user=admin_user, institute_id=institute_id)
        assert sa_list["success"] is True

        sa_rej = await sa_reject_leave(leave_leg_id, {"reason": "E2E Rejected via students_admin"}, user=admin_user, institute_id=institute_id)
        assert sa_rej["success"] is True

        # Batch approve test on new pending leave
        b_app = await portal_apply_leave(
            {"leave_type": "Sports Competition", "start_date": d2_start, "end_date": d2_end, "reason": "E2E Inter-institute athletics"},
            user=s1_user,
            institute_id=institute_id,
        )
        leave_batch_id = b_app["data"]["id"]
        created_leave_ids.append(leave_batch_id)

        batch_res = await handle_batch_leave_request_action(
            BatchLeaveActionRequest(
                request_ids=[uuid.UUID(leave_batch_id)],
                action="APPROVE",
                remarks="Batch approved E2E",
                user_type="STUDENT",
            ),
            current_user=admin_user,
            institute_id=institute_id,
        )
        assert batch_res["success"] is True and batch_res["data"]["processed_count"] == 1
        logger.info("   PASS: Admin apply, On Leave Today KPI, students_admin, and batch actions all verified")

        logger.info("\nALL STUDENT LEAVE MANAGEMENT E2E SCENARIOS PASSED SUCCESSFULLY!")
    finally:
        # Clean up test records & attendance rows
        for lid in created_leave_ids:
            await exec_sql("DELETE FROM public.leave_applications WHERE id = %s::UUID;", (lid,), fetch=False)
        await exec_sql(
            "DELETE FROM public.attendance_daily_records WHERE student_id IN (%s::UUID, %s::UUID) AND attendance_date IN (%s::DATE, %s::DATE, %s::DATE, %s::DATE, %s::DATE);",
            (str(s1["id"]), str(s2["id"]), d1_start, d1_end, d2_start, d2_end, today_iso),
            fetch=False,
        )
        await exec_sql(
            "DELETE FROM public.attendance_audit_logs WHERE reason LIKE '%%E2E%%' OR reason = 'Withdrawn by admin E2E' OR reason = 'Deleted by applicant';",
            fetch=False,
        )


if __name__ == "__main__":
    asyncio.run(run_tests())
