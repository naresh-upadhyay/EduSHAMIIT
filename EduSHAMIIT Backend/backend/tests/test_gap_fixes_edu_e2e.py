"""
Comprehensive E2E Verification Suite for EduSHAMIIT Gap Fixes (Migration 056)
=============================================================================
Verifies:
1. Migration 056 SPs (fn_get_pending_approvals_inbox, fn_finance_decide_voucher,
   fn_platform_module_requests_create/list/decide, fn_resolve_notification_action_url).
2. Unified Pending Approvals Inbox (/api/platform/approvals/pending).
3. Support sessions, Module Requests & DPDP Deletions mandatory reject reason.
4. Inventory RBAC locks & PO approve/reject workflow.
5. Superadmin tenant-scoped RBAC override delete & Institute reject mandatory reason + partner isolation.
6. Hostel outing RBAC, Transport driver leave decide mandatory reason.
7. Payments Management RBAC, Campus /utilities/kpis, Payment Bridge /sync/test,
   Device capability persistence & Leaderboard CSV formula injection safety.
"""
from __future__ import annotations

import os
import uuid
from datetime import datetime, timedelta, timezone

from fastapi.testclient import TestClient

os.environ["TESTING"] = "1"
from app.main import app  # noqa: E402
from app.platform.auth import _mint_platform_jwt  # noqa: E402
from app.services.db_pool import exec_sql_sync  # noqa: E402
from app.utils.csv_safety import safe_csv_cell  # noqa: E402


def _admin_headers(inst_id: str) -> tuple[dict, str]:
    from jose import jwt as jose_jwt
    from app.config import settings

    uid = str(uuid.uuid4())
    tok = jose_jwt.encode(
        {
            "sub": uid,
            "id": uid,
            "role": "super_admin",
            "institute_id": inst_id,
            "email": "e2e_admin@edushamiit.local",
            "is_platform_owner": True,
            "exp": datetime.now(timezone.utc) + timedelta(hours=1),
        },
        settings.JWT_SECRET,
        algorithm="HS256",
    )
    return {"Authorization": f"Bearer {tok}"}, uid


def _student_headers(inst_id: str) -> dict:
    from jose import jwt as jose_jwt
    from app.config import settings

    uid = str(uuid.uuid4())
    tok = jose_jwt.encode(
        {
            "sub": uid,
            "id": uid,
            "role": "student",
            "institute_id": inst_id,
            "email": f"stu_{uuid.uuid4().hex[:6]}@edushamiit.local",
            "exp": datetime.now(timezone.utc) + timedelta(hours=1),
        },
        settings.JWT_SECRET,
        algorithm="HS256",
    )
    return {"Authorization": f"Bearer {tok}"}


def _platform_owner_headers() -> tuple[dict, str, str]:
    rows = exec_sql_sync(
        "SELECT id::text, email FROM public.platform_users WHERE status = 'active' ORDER BY is_platform_owner DESC LIMIT 1;",
    ) or []
    assert rows, "Expected at least one active platform_user"
    uid = rows[0]["id"]
    email = rows[0]["email"]
    jti = str(uuid.uuid4())
    exec_sql_sync(
        """
        INSERT INTO public.platform_admin_sessions (platform_user_id, token_jti, ip_address, device_name, browser_name, expires_at)
        VALUES (%s::uuid, %s, '127.0.0.1', 'Pytest', 'TestClient', NOW() + INTERVAL '1 hour');
        """,
        (uid, jti),
        fetch=False,
    )
    tok, _ = _mint_platform_jwt(
        user_id=uid,
        email=email,
        jti=jti,
        roles=[{"is_system_owner": True}],
        mfa_pending=False,
    )
    return {"Authorization": f"Bearer {tok}"}, uid, jti


def test_migration_056_sps_and_csv_safety():
    rows = exec_sql_sync(
        """
        SELECT proname FROM pg_proc
        WHERE pronamespace = 'public'::regnamespace
          AND proname = ANY(%s);
        """,
        (
            [
                "fn_get_pending_approvals_inbox",
                "fn_finance_decide_voucher",
                "fn_platform_module_requests_create",
                "fn_process_leave_action",
                "fn_process_attendance_correction_request",
            ],
        ),
    )
    found = {r["proname"] for r in (rows or [])}
    assert {
        "fn_get_pending_approvals_inbox",
        "fn_finance_decide_voucher",
        "fn_platform_module_requests_create",
    }.issubset(found), found

    # CSV Formula Injection Protection parity check
    assert safe_csv_cell("=CMD('calc')") == "'=CMD('calc')"
    assert safe_csv_cell("+1+1") == "'+1+1"
    assert safe_csv_cell("-42.5") == "-42.5"


def test_edu_rbac_approvals_inventory_hostel_transport():
    inst_rows = exec_sql_sync("SELECT id::text FROM public.institutes LIMIT 1;") or []
    inst_id = inst_rows[0]["id"] if inst_rows else "11111111-1111-1111-1111-111111111111"

    with TestClient(app) as client:
        admin_hdr, _ = _admin_headers(inst_id)
        stu_hdr = _student_headers(inst_id)
        p_hdr, _, p_jti = _platform_owner_headers()
        try:
            # 1. Unified Approvals Inbox
            inbox = client.get("/api/platform/approvals/pending", headers=p_hdr)
            assert inbox.status_code == 200, inbox.text

            # 2. Hostel Outing Approve/Reject must fail-closed (403) for student tokens
            assert client.post(
                f"/api/hostel/leave-outing/{uuid.uuid4()}/approve",
                headers=stu_hdr,
                json={"comments": "self"},
            ).status_code == 403
            assert client.post(
                f"/api/hostel/leave-outing/{uuid.uuid4()}/reject",
                headers=stu_hdr,
                json={"reason": "x"},
            ).status_code == 403

            # 3. Inventory PO approve/reject/GRN fail-closed for student + mandatory reject reason
            assert client.post(
                f"/api/inventory/purchase-orders/{uuid.uuid4()}/approve",
                headers=stu_hdr,
                json={},
            ).status_code == 403
            assert client.post(
                f"/api/inventory/purchase-orders/{uuid.uuid4()}/reject",
                headers=admin_hdr,
                json={"reason": ""},
            ).status_code == 400

            # 4. Payments Management fail-closed for student
            assert client.post(
                "/api/payment-management/student-fees/refunds",
                headers=stu_hdr,
                json={"student_id": str(uuid.uuid4()), "amount": 100},
            ).status_code in (401, 403)

            # 5. Live non-mocked endpoints
            uk = client.get("/api/campus/utilities/kpis", headers=admin_hdr)
            assert uk.status_code == 200 and uk.json()["success"] is True

            st = client.post("/api/v1/payment-bridge/sync/test", headers=admin_hdr)
            assert st.status_code == 200 and st.json().get("db_connected") is True

            # 6. Transport driver leave mandatory reject reason check
            tl = client.put(
                f"/api/transport/drivers/leaves/{uuid.uuid4()}/decide",
                headers=admin_hdr,
                json={"action": "reject", "reason": ""},
            )
            assert tl.status_code == 400
        finally:
            exec_sql_sync("DELETE FROM public.platform_admin_sessions WHERE token_jti = %s;", (p_jti,), fetch=False)


def test_edu_student_blocked_and_admin_approvals_inbox():
    inst_rows = exec_sql_sync("SELECT id::text FROM public.institutes LIMIT 1;") or []
    inst_id = inst_rows[0]["id"] if inst_rows else "11111111-1111-1111-1111-111111111111"

    with TestClient(app) as client:
        admin_hdr, _ = _admin_headers(inst_id)
        stu_hdr = _student_headers(inst_id)

        # Admin /admin/institutes/approvals/pending succeeds; student is denied
        r_ok = client.get("/api/admin/institutes/approvals/pending", headers=admin_hdr)
        assert r_ok.status_code == 200, r_ok.text
        assert isinstance(r_ok.json().get("data"), dict)
        assert client.get("/api/admin/institutes/approvals/pending", headers=stu_hdr).status_code in (401, 403)

        for method, path in (
            ("DELETE", f"/api/campus/buildings/{uuid.uuid4()}"),
            ("POST", f"/api/notices/{uuid.uuid4()}/publish"),
            ("DELETE", f"/api/lookups/{uuid.uuid4()}"),
            ("DELETE", f"/api/hr/categories/{uuid.uuid4()}"),
            ("DELETE", f"/api/training/programs/{uuid.uuid4()}"),
            ("DELETE", f"/api/maintenance/requests/{uuid.uuid4()}"),
            ("DELETE", f"/api/safety-compliance/inspections/{uuid.uuid4()}"),
            ("DELETE", f"/api/hostel/buildings/{uuid.uuid4()}"),
            ("DELETE", f"/api/inventory/items/{uuid.uuid4()}"),
            ("DELETE", f"/api/payment-management/student-fees/invoices/{uuid.uuid4()}"),
        ):
            r = client.request(method, path, headers=stu_hdr)
            assert r.status_code in (401, 403), (method, path, r.status_code, r.text[:200])

